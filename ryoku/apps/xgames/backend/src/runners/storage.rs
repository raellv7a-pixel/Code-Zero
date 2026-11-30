// SPDX-License-Identifier: GPL-3.0-or-later

use crate::runtime::Paths;
use anyhow::{Context, Result, bail, ensure};
use serde_json::Value;
use std::{
    ffi::{CString, OsStr},
    fs::{self, DirBuilder, File, OpenOptions},
    io::{self, BufRead, BufReader, ErrorKind, Read, Write},
    os::unix::{
        ffi::OsStrExt,
        fs::{DirBuilderExt, OpenOptionsExt},
    },
    path::{Component, Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
};

const OWNER_FILE: &str = ".xgames-ge-proton";
const PREFIX_OWNER_FILE: &str = ".xgames-prefix";
static NEXT_STAGE: AtomicU64 = AtomicU64::new(1);

pub(super) fn clean_path(path: &Path) -> bool {
    path.to_str()
        .is_some_and(|s| s.len() < 4096 && !s.chars().any(char::is_control))
        && path.is_absolute()
        && path
            .components()
            .all(|c| matches!(c, Component::Normal(_) | Component::RootDir))
}

pub(super) fn real_dir(path: &Path) -> bool {
    fs::symlink_metadata(path).is_ok_and(|metadata| metadata.is_dir())
}

fn app_root(path: &Path) -> Result<PathBuf> {
    ensure!(
        real_dir(path),
        "Application storage is missing or is a symbolic link"
    );
    let resolved = fs::canonicalize(path).context("Cannot resolve application storage")?;
    ensure!(
        clean_path(&resolved),
        "Application storage must be an absolute UTF-8 path"
    );
    Ok(resolved)
}

// Start from the application root, not from a possibly redirected user path.
// Never follow a symbolic link below that root, even when creating directories.
fn child_dirs(mut root: PathBuf, tail: &Path, create: bool) -> Result<PathBuf> {
    for c in tail.components() {
        let Component::Normal(part) = c else {
            bail!("Invalid application storage path")
        };
        root.push(part);
        match fs::symlink_metadata(&root) {
            Ok(metadata) => ensure!(
                metadata.is_dir(),
                "Managed storage cannot contain symbolic links or files"
            ),
            Err(error) if error.kind() == ErrorKind::NotFound => {
                if create {
                    match DirBuilder::new().mode(0o700).create(&root) {
                        Ok(()) => {}
                        Err(error)
                            if error.kind() == ErrorKind::AlreadyExists && real_dir(&root) => {}
                        Err(error) => {
                            return Err(error).context("Cannot create application storage");
                        }
                    }
                }
            }
            Err(error) => return Err(error).context("Cannot inspect application storage"),
        }
    }
    Ok(root)
}

pub(super) fn runner_root(paths: &Paths, create: bool) -> Result<PathBuf> {
    child_dirs(app_root(&paths.data)?, Path::new("runners"), create)
}

fn prefix_tail<'a>(path: &'a Path, raw: &Path, canonical: &Path) -> Option<&'a Path> {
    let tail = path
        .strip_prefix(raw)
        .or_else(|_| path.strip_prefix(canonical))
        .ok()?;
    if tail.as_os_str().is_empty() || tail.starts_with("runners") {
        return None;
    }
    Some(tail)
}

pub(crate) fn managed_prefix_root(paths: &Paths, settings: &Value) -> Result<PathBuf> {
    let configured = settings["prefixDir"].as_str().unwrap_or_default();
    if configured.is_empty() {
        return child_dirs(app_root(&paths.data)?, Path::new("prefixes"), true);
    }
    let configured = Path::new(configured);
    ensure!(
        clean_path(configured),
        "The default prefix directory must be an absolute path"
    );
    for raw in [&paths.data, &paths.state] {
        let root = app_root(raw)?;
        if let Some(tail) = prefix_tail(configured, raw, &root) {
            return child_dirs(root, tail, true);
        }
    }
    bail!(
        "Choose a default prefix directory inside X Games data or state; add existing external prefixes separately"
    )
}

pub(super) fn managed_prefix_path(paths: &Paths, path: &Path) -> Result<PathBuf> {
    ensure!(clean_path(path), "Invalid managed prefix path");
    for raw in [&paths.data, &paths.state] {
        let root = app_root(raw)?;
        if let Some(tail) = prefix_tail(path, raw, &root) {
            return child_dirs(root, tail, false);
        }
    }
    bail!("Refusing to remove a prefix outside X Games storage")
}

pub(crate) fn prepare_managed_prefix(paths: &Paths, path: &Path) -> Result<PathBuf> {
    let path = managed_prefix_path(paths, path)?;
    match DirBuilder::new().mode(0o700).create(&path) {
        Ok(()) => {
            if let Err(error) = mark_prefix(&path, &path) {
                let _ = fs::remove_file(path.join(PREFIX_OWNER_FILE));
                let _ = fs::remove_dir(&path);
                return Err(error).context("Cannot mark the game prefix as managed");
            }
        }
        Err(error) if error.kind() == ErrorKind::AlreadyExists => {
            ensure!(
                is_owned_prefix(&path),
                "An unmanaged directory already occupies this prefix path"
            );
        }
        Err(error) => return Err(error).context("Cannot create the managed game prefix"),
    }
    Ok(path)
}

pub(super) fn is_owned_prefix(path: &Path) -> bool {
    real_dir(path)
        && path.to_str().is_some_and(|text| {
            read_small(&path.join(PREFIX_OWNER_FILE), 4096).as_deref() == Some(text)
        })
}

pub(super) fn mark_prefix(directory: &Path, owned_path: &Path) -> Result<()> {
    File::create_new(directory.join(PREFIX_OWNER_FILE))?
        .write_all(owned_path.as_os_str().as_bytes())?;
    Ok(())
}

pub(super) fn ensure_no_mounts(path: &Path) -> Result<()> {
    // remove_dir_all doesn't follow symlinks, but it can cross a mounted
    // directory. Refuse deletion even for a bind mount on the same device.
    const LIMIT: u64 = 8 * 1024 * 1024;
    let info =
        File::open("/proc/self/mountinfo").context("Cannot check for mounted directories")?;
    let mut reader = BufReader::new(info.take(LIMIT + 1));
    let mut line = Vec::new();
    let mut bytes = 0;
    loop {
        line.clear();
        let count = reader
            .read_until(b'\n', &mut line)
            .context("Cannot read mounted directories")?;
        if count == 0 {
            break;
        }
        bytes += count as u64;
        ensure!(bytes <= LIMIT, "Cannot verify mounted directories");
        let point = line
            .split(|&b| b == b' ')
            .nth(4)
            .context("Cannot parse mounted directories")?;
        let mut decoded = Vec::new();
        let point = if point.contains(&b'\\') {
            let mut tail = point;
            while let Some((&byte, rest)) = tail.split_first() {
                tail = rest;
                if byte != b'\\' {
                    decoded.push(byte);
                    continue;
                }
                let (escape, rest) = tail
                    .split_at_checked(3)
                    .context("Invalid mounted path escape")?;
                tail = rest;
                decoded.push(match escape {
                    b"040" => b' ',
                    b"011" => b'\t',
                    b"012" => b'\n',
                    b"134" => b'\\',
                    _ => bail!("Invalid mounted path escape"),
                });
            }
            &decoded
        } else {
            point
        };
        ensure!(
            !Path::new(OsStr::from_bytes(point)).starts_with(path),
            "Unmount directories inside this item before removing it"
        );
    }
    Ok(())
}

pub(super) struct Stage {
    path: PathBuf,
    preserve: bool,
}

impl Stage {
    pub(super) fn new(parent: &Path) -> Result<Self> {
        for _ in 0..100 {
            let counter = NEXT_STAGE.fetch_add(1, Ordering::Relaxed);
            let path = parent.join(format!(".xgames-stage-{}-{counter}", std::process::id()));
            match DirBuilder::new().mode(0o700).create(&path) {
                Ok(()) => {
                    return Ok(Self {
                        path,
                        preserve: false,
                    });
                }
                Err(error) if error.kind() == ErrorKind::AlreadyExists => continue,
                Err(error) => return Err(error).context("Cannot create private staging storage"),
            }
        }
        bail!("Cannot find a new private staging directory")
    }

    pub(super) fn path(&self) -> &Path {
        &self.path
    }

    pub(super) fn preserve(&mut self) {
        self.preserve = true;
    }

    pub(super) fn remove(mut self) -> Result<()> {
        self.preserve();
        fs::remove_dir_all(&self.path)
            .context("The item was removed, but some files remain in private staging storage")
    }
}

impl Drop for Stage {
    fn drop(&mut self) {
        if !self.preserve {
            let _ = fs::remove_dir_all(&self.path);
        }
    }
}

pub(super) fn rename_new(from: &Path, to: &Path) -> io::Result<()> {
    let from = CString::new(from.as_os_str().as_bytes())?;
    let to = CString::new(to.as_os_str().as_bytes())?;
    // Both NUL-terminated arguments remain valid during the Linux syscall.
    let result = unsafe {
        libc::syscall(
            libc::SYS_renameat2,
            libc::AT_FDCWD,
            from.as_ptr(),
            libc::AT_FDCWD,
            to.as_ptr(),
            libc::RENAME_NOREPLACE,
        )
    };
    if result == 0 {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}

pub(super) fn read_small(path: &Path, max: usize) -> Option<String> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(path)
        .ok()?;
    let metadata = file.metadata().ok()?;
    if !metadata.is_file() || metadata.len() > max as u64 {
        return None;
    }
    let mut text = String::new();
    file.take((max + 1) as u64).read_to_string(&mut text).ok()?;
    (text.len() <= max).then_some(text)
}

pub(super) fn owner_tag(path: &Path) -> Option<String> {
    if !real_dir(path) {
        return None;
    }
    let tag = path.file_name()?.to_str()?;
    let stored = read_small(&path.join(OWNER_FILE), 128)?;
    (stored == tag).then_some(stored)
}

pub(super) fn mark_runner(path: &Path, tag: &str) -> Result<()> {
    File::create_new(path.join(OWNER_FILE))?.write_all(tag.as_bytes())?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    #[test]
    fn rejects_symlinked_storage_and_does_not_create_outside() {
        let stage = Stage::new(&std::env::temp_dir()).unwrap();
        let root = stage.path().join("root");
        let outside = stage.path().join("outside");
        fs::create_dir(&root).unwrap();
        fs::create_dir(&outside).unwrap();
        symlink(&outside, root.join("link")).unwrap();
        assert!(child_dirs(root, Path::new("link/prefix"), true).is_err());
        assert!(!outside.join("prefix").exists());
    }

    #[test]
    fn atomic_install_does_not_replace_even_an_empty_directory() {
        let stage = Stage::new(&std::env::temp_dir()).unwrap();
        let from = stage.path().join("from");
        let to = stage.path().join("to");
        fs::create_dir(&from).unwrap();
        fs::create_dir(&to).unwrap();
        assert_eq!(
            rename_new(&from, &to).unwrap_err().kind(),
            ErrorKind::AlreadyExists
        );
        assert!(from.is_dir() && to.is_dir());
    }
}
