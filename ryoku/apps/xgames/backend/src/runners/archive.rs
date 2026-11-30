// SPDX-License-Identifier: GPL-3.0-or-later

use anyhow::{Context, Result, bail, ensure};
use flate2::read::MultiGzDecoder;
use std::{
    collections::{BTreeMap, VecDeque},
    ffi::{OsStr, OsString},
    fs::{self, File, OpenOptions, Permissions},
    io::{self, Read},
    os::unix::{
        ffi::OsStrExt,
        fs::{OpenOptionsExt, PermissionsExt, symlink},
    },
    path::{Component, Path, PathBuf},
};

const MAX_EXPANDED: u64 = 12 * 1024 * 1024 * 1024;
const MAX_ENTRIES: usize = 100_000;
const MAX_PATH: usize = 4096;
const MAX_DEPTH: usize = 128;

pub(super) fn unpack(
    archive: &Path,
    stage: &Path,
    tag: &str,
    alternate_root: &str,
    cancelled: impl Fn() -> bool,
) -> Result<PathBuf> {
    let input = File::open(archive).context("Cannot open the downloaded archive")?;
    unpack_tar(
        MultiGzDecoder::new(input),
        stage,
        tag,
        alternate_root,
        cancelled,
    )
    .context("Could not extract a safe GE-Proton archive")
}

struct Limited<R, F> {
    reader: R,
    remaining: u64,
    cancelled: F,
}

impl<R: Read, F: Fn() -> bool> Read for Limited<R, F> {
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        if (self.cancelled)() {
            // Interrupted would cause std::io::copy and read_exact to retry indefinitely.
            return Err(io::Error::other("Download cancelled"));
        }
        let max = self.remaining.saturating_add(1).min(buffer.len() as u64) as usize;
        let n = self.reader.read(&mut buffer[..max])?;
        self.remaining = self
            .remaining
            .checked_sub(n as u64)
            .ok_or_else(|| io::Error::other("Archive is too large"))?;
        Ok(n)
    }
}

fn unpack_tar(
    reader: impl Read,
    stage: &Path,
    tag: &str,
    alternate_root: &str,
    cancelled: impl Fn() -> bool,
) -> Result<PathBuf> {
    let root = stage.join("unpacked");
    fs::create_dir(&root)?;
    let mut archive = tar::Archive::new(Limited {
        reader,
        remaining: MAX_EXPANDED,
        cancelled: &cancelled,
    });
    let mut archive_root = None::<OsString>;
    let mut long_path = None;
    let mut long_link = None;
    let mut symlinks = BTreeMap::new();
    let mut hardlinks = Vec::new();

    // Raw iteration lets us bound GNU name extensions before reading them. GE-Proton
    // publishes GNU tar archives; sparse files, PAX overrides and special files aren't needed.
    for (index, entry) in archive.entries()?.raw(true).enumerate() {
        ensure!(index < MAX_ENTRIES, "Archive contains too many entries");
        let mut entry = entry?;
        let kind = entry.header().entry_type();
        if kind.is_gnu_longname() || kind.is_gnu_longlink() {
            let slot = if kind.is_gnu_longname() {
                &mut long_path
            } else {
                &mut long_link
            };
            ensure!(
                slot.is_none() && entry.size() <= MAX_PATH as u64,
                "Invalid GNU name extension"
            );
            let mut name = Vec::new();
            entry.read_to_end(&mut name)?;
            ensure!(name.last() == Some(&0), "Unterminated GNU name extension");
            name.pop();
            *slot = Some(name);
            continue;
        }

        let path_override = long_path.take();
        let name = entry.path_bytes();
        let path = archive_path(path_override.as_deref().unwrap_or(&name))?;
        let first = path.iter().next().context("Missing archive root")?;
        ensure!(
            first == tag || first == alternate_root,
            "Unexpected archive root"
        );
        ensure!(
            archive_root
                .get_or_insert_with(|| first.to_os_string())
                .as_os_str()
                == first,
            "Archive has multiple roots"
        );
        let relative = path.strip_prefix(first)?;
        let full = root.join(relative);
        ensure!(
            relative != Path::new("") || kind.is_dir(),
            "Archive root is not a directory"
        );

        if kind.is_symlink() || kind.is_hard_link() {
            ensure!(entry.size() == 0, "Archive link unexpectedly has data");
            let link_override = long_link.take();
            let link = entry.link_name_bytes();
            let target = link_override
                .as_deref()
                .or(link.as_deref())
                .context("Missing archive link target")?;
            if kind.is_symlink() {
                let target = checked_path(target)?;
                ensure!(
                    symlinks
                        .insert(relative.to_owned(), target.to_owned())
                        .is_none(),
                    "Duplicate archive link"
                );
            } else {
                let target = archive_path(target)?;
                let target = target
                    .strip_prefix(first)
                    .context("Hard link escapes the archive root")?;
                hardlinks.push((relative.to_owned(), target.to_owned()));
            }
        } else {
            ensure!(long_link.is_none(), "Unexpected GNU link extension");
            if kind.is_dir() {
                ensure!(entry.size() == 0, "Archive directory unexpectedly has data");
                fs::create_dir_all(full)?;
            } else if kind.is_file() {
                ensure!(entry.size() <= MAX_EXPANDED, "Archive entry is too large");
                fs::create_dir_all(full.parent().context("Missing archive file parent")?)?;
                let mut file = OpenOptions::new()
                    .write(true)
                    .create_new(true)
                    .mode(0o600)
                    .open(full)?;
                let size = io::copy(&mut entry, &mut file)?;
                ensure!(size == entry.size(), "Truncated archive entry");
                file.set_permissions(Permissions::from_mode(
                    (entry.header().mode()? & 0o755) | 0o600,
                ))?;
            } else {
                bail!("Unsupported archive entry type");
            }
        }
    }
    ensure!(
        archive_root.is_some() && long_path.is_none() && long_link.is_none(),
        "Incomplete release archive"
    );

    // Read to the end to validate the gzip footer and reject additional archive members.
    let mut source = archive.into_inner();
    let mut tail = [0; 8192];
    loop {
        let n = source.read(&mut tail)?;
        if n == 0 {
            break;
        }
        ensure!(
            tail[..n].iter().all(|&byte| byte == 0),
            "Trailing archive data"
        );
    }

    // No archive link has been added yet, so these filesystem lookups never follow one.
    for (relative, target) in hardlinks {
        ensure!(!cancelled(), "Download cancelled");
        let target = root.join(target);
        ensure!(
            fs::symlink_metadata(&target)?.is_file(),
            "Hard link target is not a regular archive file"
        );
        let link = root.join(relative);
        fs::create_dir_all(link.parent().context("Missing hard link parent")?)?;
        fs::hard_link(target, link)?;
    }
    for link in symlinks.keys() {
        ensure!(!cancelled(), "Download cancelled");
        validate_symlink(link, &symlinks)?;
        let path = root.join(link);
        fs::create_dir_all(path.parent().context("Missing symlink parent")?)?;
        ensure!(
            !path.exists(),
            "Archive symlink would replace an existing entry"
        );
    }
    // Materialize after validating every link and creating/checking every parent. This
    // also rejects a link that would act as a parent for any other archive entry.
    for (link, target) in symlinks {
        ensure!(!cancelled(), "Download cancelled");
        symlink(target, root.join(link))?;
    }
    Ok(root)
}

fn checked_path(bytes: &[u8]) -> Result<&Path> {
    ensure!(
        !bytes.is_empty() && bytes.len() <= MAX_PATH && !bytes.contains(&0),
        "Invalid archive path length"
    );
    let path = Path::new(OsStr::from_bytes(bytes));
    ensure!(
        !path.is_absolute() && path.components().count() <= MAX_DEPTH,
        "Unsafe archive path"
    );
    Ok(path)
}

fn archive_path(bytes: &[u8]) -> Result<PathBuf> {
    let mut clean = PathBuf::new();
    for part in checked_path(bytes)?.components() {
        match part {
            Component::Normal(part) => clean.push(part),
            Component::CurDir => {}
            _ => bail!("Archive path escapes its root"),
        }
    }
    Ok(clean)
}

// Purely lexical resolution is insufficient: a symlink can change the meaning of
// a subsequent '..'. Simulate the lookup, expanding archive links as Linux would.
fn validate_symlink(link: &Path, links: &BTreeMap<PathBuf, PathBuf>) -> Result<()> {
    fn queue<'a>(pending: &mut VecDeque<Component<'a>>, path: &'a Path) {
        for part in path.components().rev() {
            pending.push_front(part);
        }
    }
    let mut pending = VecDeque::new();
    let mut resolved = link.parent().context("Missing symlink parent")?.to_owned();
    queue(&mut pending, &links[link]);
    let mut traversals = 1;
    while let Some(part) = pending.pop_front() {
        match part {
            Component::CurDir => {}
            Component::ParentDir => ensure!(resolved.pop(), "Symlink escapes the archive root"),
            Component::Normal(name) => {
                resolved.push(name);
                if let Some(target) = links.get(&resolved) {
                    ensure!(traversals < 40, "Circular archive link");
                    traversals += 1;
                    resolved.pop();
                    queue(&mut pending, target);
                }
            }
            _ => bail!("Absolute archive symlink"),
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::runners::storage::Stage;

    fn archive(symlinks: &[(&str, &str)]) -> Vec<u8> {
        let mut tar = tar::Builder::new(Vec::new());
        let mut file = tar::Header::new_gnu();
        file.set_mode(0o755);
        file.set_size(2);
        tar.append_data(&mut file, "GE-Proton10-1/bin/wine", &b"ok"[..])
            .unwrap();
        for (name, target) in symlinks {
            let mut link = tar::Header::new_gnu();
            link.set_entry_type(tar::EntryType::Symlink);
            link.set_size(0);
            tar.append_link(&mut link, name, target).unwrap();
        }
        tar.into_inner().unwrap()
    }

    #[test]
    fn permits_internal_relative_links_and_preserves_execution_bit() {
        let stage = Stage::new(&std::env::temp_dir()).unwrap();
        let bytes = archive(&[("GE-Proton10-1/other/wine", "../bin/wine")]);
        let path = unpack_tar(&bytes[..], stage.path(), "GE-Proton10-1", "", || false).unwrap();
        assert_eq!(fs::read(path.join("other/wine")).unwrap(), b"ok");
        assert_ne!(
            fs::metadata(path.join("bin/wine"))
                .unwrap()
                .permissions()
                .mode()
                & 0o111,
            0
        );
    }

    #[test]
    fn refuses_escape_after_symlink_expansion() {
        let stage = Stage::new(&std::env::temp_dir()).unwrap();
        let bytes = archive(&[
            ("GE-Proton10-1/bin/up", ".."),
            ("GE-Proton10-1/out", "bin/up/../outside"),
        ]);
        assert!(unpack_tar(&bytes[..], stage.path(), "GE-Proton10-1", "", || false).is_err());
    }

    #[test]
    fn refuses_link_as_parent_of_another_entry_and_absolute_links() {
        for (name, target) in [
            ("GE-Proton10-1/bin", "elsewhere"),
            ("GE-Proton10-1/out", "/etc"),
        ] {
            let stage = Stage::new(&std::env::temp_dir()).unwrap();
            let bytes = archive(&[(name, target)]);
            assert!(unpack_tar(&bytes[..], stage.path(), "GE-Proton10-1", "", || false).is_err());
        }
    }
}
