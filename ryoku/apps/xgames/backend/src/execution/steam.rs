// SPDX-License-Identifier: GPL-3.0-or-later

use std::collections::BTreeSet;
use std::fs;
use std::io::{self, Read, Seek, SeekFrom};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use anyhow::{Context, Result, bail};
use tokio::process::Child;
use tokio::time::{Instant, sleep};

use super::process::CommandSpec;

const START_WINDOW: Duration = Duration::from_secs(90);
const LOG_TICK: Duration = Duration::from_millis(600);
const READ_LIMIT: u64 = 64 * 1024;
const LINE_LIMIT: usize = 16 * 1024;
const PROCESS_LIMIT: usize = 1024;

const UNOBSERVED: &str = "Launch was sent to Steam, but Steam did not report this game starting. Check Steam for its status.";
const LOST: &str =
    "Steam stopped reporting this game's lifecycle. Check or stop the game in Steam.";
pub(super) const STOP_IN_STEAM: &str = "Stop this game in the Steam library. X Games cannot safely stop it without affecting the Steam client.";

pub(super) enum Event {
    Started,
    Exited,
    HandedOff(&'static str),
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Record {
    Added(u32),
    Updated(u32),
    Removed(u32),
    ChildAdded(u32),
    ChildRemoved(u32),
    AppExited,
}

#[derive(Default)]
struct AppProcesses {
    launcher: Option<u32>,
    children: BTreeSet<u32>,
    style: Option<bool>,
}

impl AppProcesses {
    fn active(&self) -> bool {
        self.launcher.is_some() || !self.children.is_empty()
    }

    fn update(&mut self, record: Record) -> bool {
        if matches!(record, Record::AppExited) {
            self.launcher = None;
            self.children.clear();
            return true;
        }
        let child_event = matches!(record, Record::ChildAdded(_) | Record::ChildRemoved(_));
        if self.style.is_some_and(|style| style != child_event) {
            return true;
        }
        if matches!(record, Record::Added(_) | Record::ChildAdded(_)) {
            self.style = Some(child_event);
        }
        match record {
            Record::Added(pid) => self.launcher = Some(pid),
            Record::Updated(pid) if self.launcher.is_some() => self.launcher = Some(pid),
            Record::Removed(pid) if self.launcher == Some(pid) => self.launcher = None,
            Record::ChildAdded(pid) => {
                if self.children.len() == PROCESS_LIMIT && !self.children.contains(&pid) {
                    return false;
                }
                self.children.insert(pid);
            }
            Record::ChildRemoved(pid) => {
                self.children.remove(&pid);
            }
            _ => {}
        }
        true
    }
}

struct Stream {
    path: PathBuf,
    cursor: u64,
    identity: Option<(u64, u64)>,
    discontinuous: bool,
    pending: Vec<u8>,
    discard_line: bool,
}

impl Stream {
    fn baseline(path: PathBuf) -> Self {
        let info = fs::metadata(&path).ok().filter(|meta| meta.is_file());
        Self {
            cursor: info.as_ref().map_or(0, |meta| meta.len()),
            identity: info.map(|meta| (meta.dev(), meta.ino())),
            path,
            discontinuous: false,
            pending: Vec::new(),
            discard_line: false,
        }
    }

    fn read(&mut self, mut consume: impl FnMut(&[u8])) -> io::Result<()> {
        if self.discontinuous {
            return Ok(());
        }
        let mut file = match fs::OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NONBLOCK)
            .open(&self.path)
        {
            Ok(file) => file,
            Err(e) if self.identity.is_none() && e.kind() == io::ErrorKind::NotFound => {
                return Ok(());
            }
            Err(e) => return Err(e),
        };
        let meta = file.metadata()?;
        if !meta.is_file() {
            return Err(io::Error::other("Steam log is not a regular file"));
        }
        let identity = (meta.dev(), meta.ino());
        if self.identity.is_some_and(|current| current != identity)
            || meta.len() < self.cursor
            || meta.len() - self.cursor > READ_LIMIT
        {
            // Do not guess across rotation, truncation, or a lost record window.
            self.discontinuous = true;
            return Err(io::Error::other("Steam log continuity was lost"));
        }
        self.identity = Some(identity);
        let remaining = meta.len() - self.cursor;
        if remaining == 0 {
            return Ok(());
        }
        file.seek(SeekFrom::Start(self.cursor))?;
        let mut buf = [0; 8192];
        let mut reader = Read::take(&mut file, remaining);
        loop {
            let n = reader.read(&mut buf)?;
            if n == 0 {
                break;
            }
            self.cursor += n as u64;
            for fragment in buf[..n].split_inclusive(|&b| b == b'\n') {
                let complete = fragment.ends_with(b"\n");
                if self.pending.len() + fragment.len() > LINE_LIMIT {
                    self.pending.clear();
                    self.discard_line = true;
                }
                if !self.discard_line {
                    if complete && self.pending.is_empty() {
                        consume(fragment);
                    } else {
                        self.pending.extend_from_slice(fragment);
                        if complete {
                            consume(&self.pending);
                            self.pending.clear();
                        }
                    }
                }
                if complete {
                    self.discard_line = false;
                }
            }
        }
        Ok(())
    }
}

struct Tail {
    streams: [Stream; 2],
    selected: Option<usize>,
    processes: AppProcesses,
    events: std::collections::VecDeque<Event>,
    app_id: u32,
}

impl Tail {
    fn new(root: &Path, app_id: u32) -> Self {
        // The client log format is private and varies between Steam versions.
        // Use one source for each observed run, never mix PID sets across logs.
        Self {
            streams: [
                Stream::baseline(root.join("logs/gameprocess_log.txt")),
                Stream::baseline(root.join("logs/console_log.txt")),
            ],
            selected: None,
            processes: AppProcesses::default(),
            events: Default::default(),
            app_id,
        }
    }

    fn sample(&mut self) {
        for (index, stream) in self.streams.iter_mut().enumerate() {
            if self.selected.is_some_and(|selected| selected != index) {
                continue;
            }
            let result = stream.read(|line| {
                if matches!(
                    self.events.back(),
                    Some(Event::Exited | Event::HandedOff(_))
                ) {
                    return;
                }
                let Some(record) = record(line, self.app_id) else {
                    return;
                };
                let before = self.processes.active();
                if !self.processes.update(record) {
                    self.events.push_back(Event::HandedOff(LOST));
                    return;
                }
                match (before, self.processes.active()) {
                    (false, true) => {
                        self.selected = Some(index);
                        self.events.push_back(Event::Started);
                    }
                    (true, false) => self.events.push_back(Event::Exited),
                    _ => {}
                }
            });
            if result.is_err() {
                stream.discontinuous = true;
                if self.selected == Some(index)
                    && !matches!(
                        self.events.back(),
                        Some(Event::Exited | Event::HandedOff(_))
                    )
                {
                    self.events.push_back(Event::HandedOff(LOST));
                }
            }
        }
        if self.selected.is_none() && self.streams.iter().all(|stream| stream.discontinuous) {
            self.events.push_back(Event::HandedOff(UNOBSERVED));
        }
    }
}

pub(super) struct Observer {
    tail: Option<Tail>,
    launcher: Child,
    launcher_exited: bool,
    deadline: Instant,
}

impl Observer {
    pub fn launch(spec: &CommandSpec, root: &Path, app_id: u32) -> Result<Self> {
        let tail = Tail::new(root, app_id);
        // This process may become a new Steam client. It is neither the game nor
        // owned by the session: never signal it or pipe its potentially private log.
        let launcher = spec
            .command()
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .context("Could not open Steam")?;
        Ok(Self {
            tail: Some(tail),
            launcher,
            launcher_exited: false,
            deadline: Instant::now() + START_WINDOW,
        })
    }

    pub async fn next(&mut self) -> Result<Event> {
        loop {
            let mut tail = self.tail.take().expect("observer has a log cursor");
            let (next, event) = tokio::task::spawn_blocking(move || {
                if tail.events.is_empty() {
                    tail.sample();
                }
                let event = tail.events.pop_front();
                (tail, event)
            })
            .await
            .context("Could not read Steam lifecycle events")?;
            let started = next.selected.is_some();
            self.tail = Some(next);
            if let Some(event) = event {
                return Ok(event);
            }
            if !self.launcher_exited {
                if let Some(status) = self
                    .launcher
                    .try_wait()
                    .context("Could not check the Steam launcher")?
                {
                    self.launcher_exited = true;
                    if !started && !status.success() {
                        bail!("Steam rejected the launch request ({status})");
                    }
                }
            }
            if !started && Instant::now() >= self.deadline {
                return Ok(Event::HandedOff(UNOBSERVED));
            }
            sleep(LOG_TICK).await;
        }
    }
}

fn decimal(token: &str) -> Option<u32> {
    (!token.is_empty() && token.bytes().all(|b| b.is_ascii_digit()))
        .then(|| token.parse::<u32>().ok().filter(|&value| value != 0))
        .flatten()
}

fn record(line: &[u8], app_id: u32) -> Option<Record> {
    // Do not copy the log or command line to X Games logs. Only the event kind
    // and numeric application/process identities are used.
    let line = String::from_utf8_lossy(line);
    let line = if line.starts_with('[') {
        line.split_once("] ")?.1
    } else {
        &line
    };
    for (verb, event) in [
        ("added", Record::Added as fn(u32) -> Record),
        ("updated", Record::Updated),
        ("removed", Record::Removed),
    ] {
        if let Some(line) = line
            .strip_prefix("Game process ")
            .and_then(|line| line.strip_prefix(verb))
        {
            let line = line.trim_start().strip_prefix(": AppID ")?;
            let (app, line) = line.split_once(' ')?;
            if decimal(app) != Some(app_id) {
                return None;
            }
            let pid = line
                .rsplit_once(", ProcID ")?
                .1
                .split([',', ' ', '\r', '\n'])
                .next()?;
            return Some(event(decimal(pid)?));
        }
    }
    if let Some(line) = line.strip_prefix("AppID ") {
        let (app, line) = line.split_once(' ')?;
        if decimal(app) != Some(app_id) {
            return None;
        }
        let (event, line) = if let Some(line) = line.strip_prefix("adding PID ") {
            (Record::ChildAdded as fn(u32) -> Record, line)
        } else {
            (
                Record::ChildRemoved as fn(u32) -> Record,
                line.strip_prefix("no longer tracking PID ")?,
            )
        };
        let pid = line.split([',', ' ', '\r', '\n']).next()?;
        return Some(event(decimal(pid)?));
    }
    if let Some(app) = line
        .trim_end()
        .strip_prefix("Remove ")
        .and_then(|line| line.strip_suffix(" from running list"))
    {
        return (decimal(app) == Some(app_id)).then_some(Record::AppExited);
    }
    let (event, line) = if let Some(line) = line.strip_prefix("Adding process ") {
        (Record::ChildAdded as fn(u32) -> Record, line)
    } else {
        (
            Record::ChildRemoved as fn(u32) -> Record,
            line.strip_prefix("Removing process ")?,
        )
    };
    let (pid, app) = line.split_once(" for gameID ")?;
    (decimal(app.trim()) == Some(app_id))
        .then(|| decimal(pid).map(event))
        .flatten()
}

#[cfg(test)]
mod tests {
    use super::super::tests::TestDir;
    use super::*;
    use std::io::Write;

    #[test]
    fn identifies_exact_app_and_replacement_process() {
        let mut processes = AppProcesses::default();
        assert!(record(b"[2026-01-01 00:00:00] Game process added : AppID 1230 \"game\", ProcID 912, IP 0.0.0.0:0\n", 123).is_none());
        assert!(
            record(
                b"game output: Game process added : AppID 123 \"game\", ProcID 912\n",
                123
            )
            .is_none()
        );
        for line in [
            b"[2026-01-01 00:00:00] Game process added : AppID 123 \"game\", ProcID 912, IP 0.0.0.0:0\n".as_slice(),
            b"[2026-01-01 00:00:01] Game process updated : AppID 123 \"game\", ProcID 915, IP 0.0.0.0:0\n",
            b"[2026-01-01 00:00:02] Game process removed: AppID 123 \"game\", ProcID 912 \n",
        ] {
            processes.update(record(line, 123).unwrap());
            assert!(processes.active());
        }
        processes.update(
            record(
                b"Game process removed: AppID 123 \"game\", ProcID 915 \n",
                123,
            )
            .unwrap(),
        );
        assert!(!processes.active());
    }

    #[test]
    fn tails_only_new_matching_records_and_detects_rotation() {
        let dir = TestDir::new();
        let logs = dir.0.join("logs");
        fs::create_dir(&logs).unwrap();
        let path = logs.join("gameprocess_log.txt");
        fs::write(
            &path,
            b"[2026-01-01 00:00:00] AppID 123 adding PID 88 as a tracked process\n",
        )
        .unwrap();
        let mut tail = Tail::new(&dir.0, 123);
        tail.sample();
        assert!(
            tail.events.is_empty(),
            "records from before launch are stale"
        );
        let mut file = fs::OpenOptions::new().append(true).open(&path).unwrap();
        file.write_all(b"[2026-01-01 00:00:01] AppID 123 adding ")
            .unwrap();
        tail.sample();
        assert!(tail.events.is_empty(), "incomplete records are not events");
        file.write_all(b"PID 91 as a tracked process\n[2026-01-01 00:00:02] AppID 1234 no longer tracking PID 91\n").unwrap();
        tail.sample();
        assert!(matches!(tail.events.pop_front(), Some(Event::Started)));
        assert!(
            tail.events.is_empty(),
            "another AppID cannot end this session"
        );
        fs::rename(&path, logs.join("gameprocess_log.previous.txt")).unwrap();
        fs::write(
            &path,
            b"[2026-01-01 00:00:02] AppID 123 no longer tracking PID 91\n",
        )
        .unwrap();
        tail.sample();
        assert!(matches!(tail.events.pop_front(), Some(Event::HandedOff(_))));
    }

    #[test]
    fn handles_current_steam_pid_retirement_and_app_exit() {
        let mut processes = AppProcesses::default();
        for line in [
            b"[2026-01-01 00:00:00] AppID 123 adding PID 88 as a tracked process\n".as_slice(),
            b"[2026-01-01 00:00:00] AppID 123 adding PID 89 as a tracked process\n",
            b"[2026-01-01 00:00:01] AppID 123 no longer tracking PID 88, exit code 0\n",
        ] {
            assert!(processes.update(record(line, 123).unwrap()));
            assert!(processes.active());
        }
        assert!(!processes.children.contains(&88));
        assert!(
            processes.update(
                record(b"[2026-01-01 00:00:02] Remove 123 from running list\n", 123).unwrap()
            )
        );
        assert!(!processes.active());
    }
}
