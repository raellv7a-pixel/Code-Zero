// SPDX-License-Identifier: GPL-3.0-or-later

use super::storage::{clean_path, owner_tag, read_small, runner_root};
use crate::{catalog::Catalog, runtime::Paths};
use anyhow::{Context, Result};
use serde::Serialize;
use serde_json::Value;
use std::{
    collections::HashSet,
    env, fs,
    os::unix::fs::PermissionsExt,
    path::{Path, PathBuf},
    process::Stdio,
    sync::Arc,
    time::Duration,
};
use tokio::{io::AsyncReadExt, process::Command};

#[derive(Serialize)]
struct Runner {
    id: String,
    path: String,
    name: String,
    kind: &'static str,
    version: String,
    origin: &'static str,
    managed: bool,
    games: u64,
}

pub(super) fn executable(path: &Path) -> bool {
    fs::metadata(path).is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
}

pub(crate) fn path_program(name: &str) -> Option<PathBuf> {
    let paths = env::var_os("PATH")?;
    env::split_paths(&paths)
        .filter(|path| clean_path(path))
        .map(|dir| dir.join(name))
        .find(|path| executable(path))
}

pub(crate) fn proton_root(path: &Path) -> bool {
    clean_path(path) && path.is_dir() && executable(&path.join("proton"))
}

pub(crate) fn wine_program(path: &Path) -> Option<PathBuf> {
    if !clean_path(path) {
        return None;
    }
    if path.is_dir() {
        if proton_root(path) {
            return None;
        }
        return ["bin/wine", "bin/wine64", "wine", "wine64"]
            .into_iter()
            .map(|name| path.join(name))
            .find(|candidate| executable(candidate));
    }
    let name = path.file_name()?.to_str()?;
    if (matches!(
        name,
        "wine" | "wine64" | "wine-staging" | "wine-devel" | "wine-stable" | "wine-tkg"
    ) || name
        .strip_prefix("wine-")
        .is_some_and(|suffix| suffix.starts_with(|c: char| c.is_ascii_digit())))
        && executable(path)
    {
        return Some(path.to_owned());
    }
    None
}

pub(super) fn system_wine() -> Option<PathBuf> {
    path_program("wine").or_else(|| path_program("wine64"))
}

fn one_line(text: &str) -> String {
    text.lines()
        .next()
        .unwrap_or_default()
        .trim()
        .chars()
        .filter(|c| !c.is_control())
        .take(160)
        .collect()
}

async fn wine_version(program: &Path) -> String {
    tokio::time::timeout(Duration::from_millis(750), async {
        let mut child = Command::new(program)
            .arg("--version")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .spawn()
            .ok()?;
        let mut bytes = Vec::new();
        child
            .stdout
            .take()?
            .take(1024)
            .read_to_end(&mut bytes)
            .await
            .ok()?;
        child
            .wait()
            .await
            .ok()?
            .success()
            .then(|| one_line(&String::from_utf8_lossy(&bytes)))
    })
    .await
    .ok()
    .flatten()
    .unwrap_or_default()
}

struct Inventory<'a> {
    catalog: &'a Catalog,
    managed_root: Option<PathBuf>,
    seen: HashSet<PathBuf>,
    rows: Vec<Runner>,
}

impl Inventory<'_> {
    fn add(&mut self, path: PathBuf, origin: &'static str) -> Result<()> {
        let (kind, key) = if proton_root(&path) {
            ("umu", path.canonicalize())
        } else if let Some(wine) = wine_program(&path) {
            ("wine", wine.canonicalize())
        } else {
            return Ok(());
        };
        if !self.seen.insert(key.unwrap_or_else(|_| path.clone())) {
            return Ok(());
        }
        let Some(id) = path.to_str() else {
            return Ok(());
        };
        let name = if origin == "system" {
            "Wine".into()
        } else {
            one_line(path.file_name().and_then(|v| v.to_str()).unwrap_or(id))
        };
        let version = if kind == "umu" {
            read_small(&path.join("version"), 4096).map_or_else(|| name.clone(), |v| one_line(&v))
        } else {
            String::new()
        };
        let managed = path.parent() == self.managed_root.as_deref() && owner_tag(&path).is_some();
        self.rows.push(Runner {
            id: id.to_owned(),
            path: id.to_owned(),
            name,
            kind,
            version,
            origin: if managed { "xgames" } else { origin },
            managed,
            games: self.catalog.runner_users(id)?,
        });
        Ok(())
    }

    fn scan(&mut self, dir: &Path, origin: &'static str) -> Result<()> {
        // Don't surface private staging folders or incomplete runner installations.
        if let Ok(entries) = fs::read_dir(dir) {
            let mut paths: Vec<_> = entries
                .flatten()
                .filter(|entry| !entry.file_name().as_encoded_bytes().starts_with(b"."))
                .map(|entry| entry.path())
                .collect();
            paths.sort_unstable();
            for path in paths {
                self.add(path, origin)?;
            }
        }
        Ok(())
    }
}

pub(super) async fn list(paths: &Paths, catalog: &Arc<Catalog>) -> Result<Value> {
    let paths = paths.clone();
    let catalog = Arc::clone(catalog);
    let mut rows = tokio::task::spawn_blocking(move || inventory(&paths, &catalog))
        .await
        .context("Runner discovery did not finish")??;
    if let Some(row) = rows.iter_mut().find(|row| row.origin == "system") {
        row.version = wine_version(Path::new(&row.path)).await;
    }
    Ok(serde_json::to_value(rows)?)
}

fn inventory(paths: &Paths, catalog: &Catalog) -> Result<Vec<Runner>> {
    let settings = catalog.settings()?;
    let managed_root = runner_root(paths, false).ok();
    let mut inventory = Inventory {
        catalog,
        managed_root: managed_root.clone(),
        seen: HashSet::new(),
        rows: Vec::new(),
    };
    if let Some(path) = system_wine() {
        inventory.add(path, "system")?;
    }
    if let Some(root) = managed_root {
        inventory.scan(&root, "custom")?;
    }

    let home = env_path("HOME");
    let data = env_path("XDG_DATA_HOME").or_else(|| home.as_ref().map(|p| p.join(".local/share")));
    let mut steam = Vec::new();
    if let Some(data) = &data {
        steam.push(data.join("Steam"));
        for (dir, origin) in [
            ("umu/compatibilitytools", "umu"),
            ("lutris/runners/wine", "lutris"),
            ("bottles/runners", "bottles"),
        ] {
            inventory.scan(&data.join(dir), origin)?;
        }
    }
    if let Some(path) = env_path("UMU_FOLDERS_PATH") {
        inventory.scan(&path.join("umu/compatibilitytools"), "umu")?;
        steam.push(path.join("Steam"));
    }
    if let Some(home) = &home {
        for root in [
            ".local/share/Steam",
            ".steam/steam",
            ".steam/root",
            ".steam/debian-installation",
            ".var/app/com.valvesoftware.Steam/data/Steam",
            ".var/app/com.valvesoftware.Steam/.local/share/Steam",
            ".var/app/com.valvesoftware.Steam/.steam/steam",
        ] {
            steam.push(home.join(root));
        }
        for (dir, origin) in [
            (".config/heroic/tools/proton", "heroic"),
            (".config/heroic/tools/wine", "heroic"),
            (
                ".var/app/com.heroicgameslauncher.hgl/config/heroic/tools/proton",
                "heroic",
            ),
            (
                ".var/app/com.heroicgameslauncher.hgl/config/heroic/tools/wine",
                "heroic",
            ),
            (
                ".var/app/net.lutris.Lutris/data/lutris/runners/wine",
                "lutris",
            ),
            (
                ".var/app/com.usebottles.bottles/data/bottles/runners",
                "bottles",
            ),
        ] {
            inventory.scan(&home.join(dir), origin)?;
        }
    }
    if let Some(config) = env_path("XDG_CONFIG_HOME") {
        inventory.scan(&config.join("heroic/tools/proton"), "heroic")?;
        inventory.scan(&config.join("heroic/tools/wine"), "heroic")?;
    }
    if let Some(dirs) = settings["steamDirs"].as_array() {
        steam.extend(
            dirs.iter()
                .filter_map(Value::as_str)
                .map(Path::new)
                .filter(|p| clean_path(p))
                .map(|p| {
                    if p.file_name().is_some_and(|name| name == "steamapps") {
                        p.parent().unwrap_or(p).to_owned()
                    } else {
                        p.to_owned()
                    }
                }),
        );
    }
    let mut seen_roots = HashSet::new();
    for root in steam {
        let Ok(canonical) = root.canonicalize() else {
            continue;
        };
        if seen_roots.insert(canonical) {
            inventory.scan(&root.join("compatibilitytools.d"), "steam")?;
            inventory.scan(&root.join("steamapps/common"), "steam")?;
            let mut skipped = 0;
            for library in crate::steam::library_folders(&root, &mut skipped)
                .into_iter()
                .filter(|p| clean_path(p))
                .take(64)
            {
                let Ok(canonical) = library.canonicalize() else {
                    continue;
                };
                if seen_roots.insert(canonical) {
                    inventory.scan(&library.join("compatibilitytools.d"), "steam")?;
                    inventory.scan(&library.join("steamapps/common"), "steam")?;
                }
            }
        }
    }
    if let Some(custom) = settings["runnerDirs"].as_array() {
        for dir in custom
            .iter()
            .filter_map(Value::as_str)
            .map(Path::new)
            .filter(|path| clean_path(path))
        {
            inventory.add(dir.to_owned(), "custom")?;
            inventory.scan(dir, "custom")?;
        }
    }
    if let Some(dir) = settings["defaultRunner"].as_str().filter(|s| !s.is_empty()) {
        inventory.add(PathBuf::from(dir), "custom")?;
    }
    inventory.rows.sort_by(|a, b| {
        a.kind
            .cmp(b.kind)
            .then_with(|| a.name.cmp(&b.name))
            .then_with(|| a.id.cmp(&b.id))
    });
    Ok(inventory.rows)
}

fn env_path(name: &str) -> Option<PathBuf> {
    env::var_os(name)
        .map(PathBuf::from)
        .filter(|path| clean_path(path))
}
