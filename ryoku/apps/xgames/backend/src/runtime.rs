// SPDX-License-Identifier: GPL-3.0-or-later
use anyhow::{Context, Result, ensure};
use serde::Serialize;
use std::env;
use std::fs::{self, DirBuilder, File, OpenOptions};
use std::io;
use std::os::fd::AsRawFd;
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt};
use std::os::unix::net::UnixStream;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

#[derive(Clone, Serialize)]
pub struct Paths {
    pub data: PathBuf,
    pub config: PathBuf,
    pub cache: PathBuf,
    pub state: PathBuf,
    pub runtime: PathBuf,
}

fn xdg(key: &str, fallback: PathBuf) -> PathBuf {
    env::var_os(key)
        .map(PathBuf::from)
        .filter(|dir| dir.is_absolute())
        .unwrap_or(fallback)
}

impl Paths {
    pub fn from_env() -> Result<Self> {
        let home = env::var_os("HOME")
            .map(PathBuf::from)
            .filter(|dir| dir.is_absolute())
            .context("HOME must be absolute")?;
        let session = env::var_os("XDG_RUNTIME_DIR")
            .map(PathBuf::from)
            .filter(|dir| dir.is_absolute())
            .context("XDG_RUNTIME_DIR must be absolute")?;
        private_dir(&session, false)?;
        let paths = Self {
            data: xdg("XDG_DATA_HOME", home.join(".local/share")).join("xgames"),
            config: xdg("XDG_CONFIG_HOME", home.join(".config")).join("xgames"),
            cache: xdg("XDG_CACHE_HOME", home.join(".cache")).join("xgames"),
            state: xdg("XDG_STATE_HOME", home.join(".local/state")).join("xgames"),
            runtime: session.join("xgames"),
        };
        for dir in [
            &paths.data,
            &paths.config,
            &paths.cache,
            &paths.state,
            &paths.runtime,
        ] {
            private_dir(dir, true)?;
        }
        Ok(paths)
    }

    pub fn socket(&self) -> PathBuf {
        self.runtime.join("service.sock")
    }

    pub fn lock(&self) -> Result<Option<File>> {
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .mode(0o600)
            .custom_flags(libc::O_NOFOLLOW)
            .open(self.runtime.join("service.lock"))?;
        // SAFETY: the open descriptor stays owned by File for the entire lock lifetime.
        if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } == 0 {
            return Ok(Some(file));
        }
        let err = io::Error::last_os_error();
        if err.kind() == io::ErrorKind::WouldBlock {
            Ok(None)
        } else {
            Err(err.into())
        }
    }
}

fn private_dir(path: &Path, create: bool) -> Result<()> {
    if create {
        DirBuilder::new().recursive(true).mode(0o700).create(path)?;
    }
    let meta = fs::symlink_metadata(path)?;
    // SAFETY: no arguments, borrows or mutable memory cross the call.
    let uid = unsafe { libc::geteuid() };
    ensure!(
        meta.is_dir() && meta.uid() == uid && meta.mode() & 0o077 == 0,
        "X Games requires private owner-only XDG directories"
    );
    Ok(())
}

pub fn start(paths: &Paths) -> Result<()> {
    if UnixStream::connect(paths.socket()).is_ok() {
        return Ok(());
    }
    let diagnostics = OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(paths.state.join("service.log"))?;
    let mut service = Command::new(env::current_exe()?);
    service
        .arg("serve")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(diagnostics);
    // SAFETY: only the async-signal-safe setsid is called after fork.
    unsafe {
        service.pre_exec(|| {
            if libc::setsid() < 0 {
                Err(io::Error::last_os_error())
            } else {
                Ok(())
            }
        });
    }
    let mut child = service.spawn().context("Could not start X Games service")?;
    let deadline = Instant::now() + Duration::from_secs(4);
    loop {
        if UnixStream::connect(paths.socket()).is_ok() {
            return Ok(());
        }
        if child.try_wait()?.is_some_and(|status| !status.success()) {
            anyhow::bail!("X Games service startup failed; see service.log");
        }
        ensure!(
            Instant::now() < deadline,
            "X Games service startup timed out"
        );
        std::thread::sleep(Duration::from_millis(35));
    }
}

pub fn open_directory(params: &serde_json::Value) -> Result<serde_json::Value> {
    let path = params["path"]
        .as_str()
        .map(Path::new)
        .context("A local directory is required")?;
    ensure!(
        path.is_absolute() && path.is_dir(),
        "The folder is not available"
    );
    let path = path.canonicalize()?;
    let status = Command::new("xdg-open")
        .arg(&path)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()?;
    ensure!(
        status.success(),
        "The file manager could not open this folder"
    );
    Ok(serde_json::json!({"opened": true}))
}

pub fn clear_cache(paths: &Paths) -> Result<serde_json::Value> {
    let images = paths.cache.join("images");
    match fs::symlink_metadata(&images) {
        Ok(metadata) if metadata.is_dir() => fs::remove_dir_all(images)?,
        Ok(_) => anyhow::bail!("The image cache is not an X Games directory"),
        Err(err) if err.kind() == io::ErrorKind::NotFound => {}
        Err(err) => return Err(err.into()),
    }
    Ok(serde_json::json!({"cleared": true}))
}

pub fn has_program(name: &str) -> bool {
    use std::os::unix::fs::PermissionsExt;
    env::var_os("PATH").is_some_and(|path| {
        env::split_paths(&path).any(|dir| {
            let file = dir.join(name);
            file.metadata()
                .is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
        })
    })
}
