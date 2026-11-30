// SPDX-License-Identifier: GPL-3.0-or-later

use std::collections::BTreeMap;
use std::ffi::{OsStr, OsString};
use std::fs;
use std::io::{self, Read};
use std::os::fd::{FromRawFd, OwnedFd};
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::process::{ExitStatus, Stdio};
use std::sync::Arc;
use std::time::Duration;

use tokio::io::unix::AsyncFd;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWriteExt};
use tokio::process::{Child, Command};
use tokio::sync::{Mutex, mpsc};
use tokio::task::JoinHandle;
use tokio::time::{Instant, sleep, sleep_until, timeout};

const LOG_LIMIT: usize = 1024 * 1024;
const LOG_TRUNCATED: &[u8] = b"\n[X Games] Log output truncated\n";
const TERM_GRACE: Duration = Duration::from_secs(2);
const PROC_INTERVAL: Duration = Duration::from_millis(150);

#[derive(Debug)]
pub(super) struct CommandSpec {
    pub program: PathBuf,
    pub args: Vec<OsString>,
    pub env: BTreeMap<OsString, Option<OsString>>,
    pub workdir: Option<PathBuf>,
}

impl CommandSpec {
    pub fn new(program: PathBuf) -> Self {
        Self {
            program,
            args: Vec::new(),
            env: BTreeMap::new(),
            workdir: None,
        }
    }

    pub fn set_env(&mut self, key: impl Into<OsString>, value: impl Into<OsString>) {
        self.env.insert(key.into(), Some(value.into()));
    }

    pub fn remove_env(&mut self, key: &str) {
        self.env.insert(key.into(), None);
    }

    pub fn command(&self) -> Command {
        let mut command = Command::new(&self.program);
        command.args(&self.args).stdin(Stdio::null());
        if let Some(workdir) = &self.workdir {
            command.current_dir(workdir);
        }
        for (key, value) in &self.env {
            if let Some(value) = value {
                command.env(key, value);
            } else {
                command.env_remove(key);
            }
        }
        command
    }
}

pub(super) type SharedLog = Arc<Mutex<Log>>;

pub(super) struct Log {
    file: tokio::fs::File,
    remaining: usize,
    truncated: bool,
}

impl Log {
    pub fn new(file: fs::File) -> SharedLog {
        Arc::new(Mutex::new(Self {
            file: tokio::fs::File::from_std(file),
            remaining: LOG_LIMIT - LOG_TRUNCATED.len(),
            truncated: false,
        }))
    }

    async fn write(&mut self, data: &[u8]) {
        if self.truncated {
            return;
        }
        let count = self.remaining.min(data.len());
        if count != 0 && self.file.write_all(&data[..count]).await.is_err() {
            self.truncated = true;
            return;
        }
        self.remaining -= count;
        if count < data.len() {
            self.truncated = true;
            let _ = self.file.write_all(LOG_TRUNCATED).await;
        }
    }

    pub async fn note(log: &SharedLog, text: &str) {
        let mut log = log.lock().await;
        log.write(b"\n[X Games] ").await;
        log.write(text.as_bytes()).await;
        log.write(b"\n").await;
        let _ = log.file.flush().await;
    }
}

async fn copy_output(mut reader: impl AsyncRead + Unpin, log: SharedLog) {
    let mut buf = [0; 8192];
    while let Ok(n) = reader.read(&mut buf).await {
        if n == 0 {
            break;
        }
        log.lock().await.write(&buf[..n]).await;
    }
}

#[derive(Debug)]
pub(super) enum Exit {
    Done(ExitStatus),
    Stopped,
    TimedOut,
}

pub(super) struct Process {
    child: Child,
    pid: libc::pid_t,
    death: Option<AsyncFd<OwnedFd>>,
    readers: [JoinHandle<()>; 2],
}

impl Process {
    pub fn spawn(spec: &CommandSpec, log: &SharedLog) -> io::Result<Self> {
        let mut child = spec
            .command()
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .process_group(0)
            .kill_on_drop(true)
            .spawn()?;
        let pid = child.id().expect("spawned child has a PID") as libc::pid_t;
        let death = open_pidfd(pid);
        let stdout = child.stdout.take().expect("piped stdout");
        let stderr = child.stderr.take().expect("piped stderr");
        Ok(Self {
            child,
            pid,
            death,
            readers: [
                tokio::spawn(copy_output(stdout, Arc::clone(log))),
                tokio::spawn(copy_output(stderr, Arc::clone(log))),
            ],
        })
    }

    pub async fn wait_for_image(&self, target: &Path, stop: &mpsc::Receiver<()>) -> bool {
        let Some(name) = target.file_name() else {
            return false;
        };
        let name = name.as_bytes();
        // Linux truncates comm to 15 bytes. Scope even a matching name to the
        // dedicated launch group: other games, installers and clients are not evidence.
        let mut image = [0; 15];
        let length = name.len().min(image.len());
        image[..length].copy_from_slice(&name[..length]);
        let leader = self.pid;
        let deadline = Instant::now() + Duration::from_secs(60);
        let finished = self.finished();
        tokio::pin!(finished);
        while Instant::now() < deadline && stop.is_empty() {
            let observed =
                tokio::task::spawn_blocking(move || group_matches(leader, Some(&image[..length])));
            tokio::select! {
                biased;
                result = observed => {
                    if result.is_ok_and(|found| found.is_ok_and(|found| found)) { return true; }
                }
                _ = &mut finished => return false,
            }
            tokio::select! {
                _ = sleep(PROC_INTERVAL) => (),
                _ = &mut finished => return false,
            }
        }
        false
    }

    pub async fn wait(
        mut self,
        stop: &mut mpsc::Receiver<()>,
        limit: Option<Duration>,
    ) -> io::Result<Exit> {
        let deadline = limit.map(|limit| Instant::now() + limit);
        let reason = tokio::select! {
            biased;
            Some(()) = stop.recv() => Ok(Some(Exit::Stopped)),
            result = self.finished() => result.map(|()| None),
            () = wait_deadline(deadline) => Ok(Some(Exit::TimedOut)),
        };
        let result = match reason {
            Ok(None) => self.child.wait().await.map(Exit::Done),
            Ok(Some(reason)) => self.terminate().await.map(|()| reason),
            Err(error) => {
                let _ = self.signal_group(libc::SIGKILL);
                let _ = self.child.wait().await;
                Err(error)
            }
        };
        // Descendants that leave the group could still hold a pipe. Never let a
        // detached pipe prevent the supervised process from completing.
        let _ = timeout(Duration::from_millis(500), async {
            let [stdout, stderr] = &mut self.readers;
            let _ = tokio::join!(stdout, stderr);
        })
        .await;
        result
    }

    async fn terminate(&mut self) -> io::Result<()> {
        self.signal_group(libc::SIGTERM)?;
        let result = match timeout(TERM_GRACE, self.finished()).await {
            Ok(Ok(())) => Ok(()),
            Ok(Err(error)) => {
                let _ = self.signal_group(libc::SIGKILL);
                Err(error)
            }
            Err(_) => {
                self.signal_group(libc::SIGKILL)?;
                self.finished().await
            }
        };
        self.child.wait().await?;
        result
    }

    fn signal_group(&self, signal: libc::c_int) -> io::Result<()> {
        // We do not reap the direct child until after closing out its group. Even
        // if it has exited already, its unreaped PID anchors both signal targets.
        let group = send_signal(-self.pid, signal);
        // If the direct child moved to a different group, signal only that child,
        // never its new group's other members.
        // SAFETY: getpgid uses the same still-pinned child PID.
        if unsafe { libc::getpgid(self.pid) } != self.pid {
            send_signal(self.pid, signal)?;
        }
        group
    }

    async fn finished(&self) -> io::Result<()> {
        if let Some(death) = &self.death {
            let _ready = death.readable().await?;
        } else {
            while !leader_exited(self.pid)? {
                sleep(PROC_INTERVAL).await;
            }
        }
        let pid = self.pid;
        while tokio::task::spawn_blocking(move || group_has_members(pid))
            .await
            .map_err(io::Error::other)??
        {
            sleep(PROC_INTERVAL).await;
        }
        Ok(())
    }
}

fn send_signal(target: libc::pid_t, signal: libc::c_int) -> io::Result<()> {
    // SAFETY: callers only pass our pinned child PID or its dedicated PGID.
    if unsafe { libc::kill(target, signal) } == 0 {
        return Ok(());
    }
    let error = io::Error::last_os_error();
    if error.raw_os_error() == Some(libc::ESRCH) {
        Ok(())
    } else {
        Err(error)
    }
}

impl Drop for Process {
    fn drop(&mut self) {
        for reader in &self.readers {
            reader.abort();
        }
    }
}

async fn wait_deadline(deadline: Option<Instant>) {
    if let Some(deadline) = deadline {
        sleep_until(deadline).await;
    } else {
        std::future::pending().await
    }
}

fn open_pidfd(pid: libc::pid_t) -> Option<AsyncFd<OwnedFd>> {
    // SAFETY: pidfd_open accepts an integer child PID and no pointers.
    let fd = unsafe { libc::syscall(libc::SYS_pidfd_open, pid, 0) };
    if fd < 0 {
        return None;
    }
    // SAFETY: the syscall returned a new descriptor; OwnedFd holds it for the
    // whole registration. Readiness is only used for observing the PID's exit.
    unsafe {
        AsyncFd::register_with_interest(
            OwnedFd::from_raw_fd(fd as _),
            tokio::io::Interest::READABLE,
        )
    }
    .ok()
}

fn leader_exited(pid: libc::pid_t) -> io::Result<bool> {
    // SAFETY: zeroed siginfo_t is valid here; waitid initializes it in place.
    let mut info: libc::siginfo_t = unsafe { std::mem::zeroed() };
    if unsafe {
        libc::waitid(
            libc::P_PID,
            pid as _,
            &mut info,
            libc::WEXITED | libc::WNOWAIT | libc::WNOHANG,
        )
    } == 0
    {
        // SAFETY: with WEXITED the initialized signal variant exposes si_pid;
        // a non-ready WNOHANG leaves it zero.
        return Ok(unsafe { info.si_pid() } != 0);
    }
    let error = io::Error::last_os_error();
    if error.kind() == io::ErrorKind::Interrupted {
        Ok(false)
    } else {
        Err(error)
    }
}

fn group_has_members(leader: libc::pid_t) -> io::Result<bool> {
    group_matches(leader, None)
}

fn group_matches(leader: libc::pid_t, image: Option<&[u8]>) -> io::Result<bool> {
    let mut path = PathBuf::from("/proc");
    let mut stat = [0; 256];
    for entry in fs::read_dir(&path)?.flatten() {
        let name = entry.file_name();
        let Some(pid) = OsStr::to_str(&name).and_then(|name| name.parse::<libc::pid_t>().ok())
        else {
            continue;
        };
        if image.is_none() && pid == leader {
            continue;
        }
        path.push(name);
        path.push("stat");
        let read = fs::File::open(&path).and_then(|mut file| file.read(&mut stat));
        path.pop();
        path.pop();
        // Only fields near the beginning of /proc/PID/stat are needed.
        if read.is_ok_and(|n| member_of(&stat[..n], leader, image)) {
            return Ok(true);
        }
    }
    Ok(false)
}

fn member_of(stat: &[u8], leader: libc::pid_t, image: Option<&[u8]>) -> bool {
    // comm is parenthesized but can itself contain a ')' or non-UTF-8 bytes.
    let Some(end) = stat.iter().rposition(|&b| b == b')') else {
        return false;
    };
    if let Some(name) = image {
        let Some(start) = stat[..end].iter().position(|&b| b == b'(') else {
            return false;
        };
        if !stat[start + 1..end].eq_ignore_ascii_case(name) {
            return false;
        }
    }
    let mut fields = stat[(end + 1)..]
        .split(|b| b.is_ascii_whitespace())
        .filter(|s| !s.is_empty());
    match fields.next() {
        Some(b"Z" | b"X" | b"x") | None => return false,
        _ => {}
    }
    fields
        .nth(1)
        .and_then(|s| std::str::from_utf8(s).ok())
        .and_then(|s| s.parse().ok())
        == Some(leader)
}
