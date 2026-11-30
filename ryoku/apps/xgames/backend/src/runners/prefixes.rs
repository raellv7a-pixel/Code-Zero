// SPDX-License-Identifier: GPL-3.0-or-later

use super::{Manager, discovery, storage};
use anyhow::{Context, Result, bail, ensure};
use serde_json::{Value, json};
use std::{
    fs::{self, DirBuilder},
    io::ErrorKind,
    os::unix::fs::DirBuilderExt,
    path::{Path, PathBuf},
    process::Stdio,
    sync::Arc,
    time::Duration,
};
use tokio::process::Command;

impl Manager {
    pub(super) async fn create_prefix(&self, params: &Value) -> Result<Value> {
        let name = params["name"]
            .as_str()
            .context("Enter a prefix name")?
            .trim();
        ensure!(
            !name.is_empty() && name.chars().count() <= 160 && !name.chars().any(char::is_control),
            "Invalid prefix name"
        );
        let settings = self.catalog.settings()?;
        let selected = optional_path(params, "runner")?;
        let default = settings["defaultRunner"].as_str().unwrap_or_default();
        let runner = if let Some(selected) = selected {
            selected.to_owned()
        } else if !default.is_empty() {
            PathBuf::from(default)
        } else {
            discovery::system_wine()
                .context("Wine is unavailable; install Wine or choose a Proton runner")?
        };
        let runner_id = runner.to_str().context("Invalid prefix runner")?;
        let root = storage::managed_prefix_root(&self.paths, &settings)?;
        let destination = if let Some(requested) = optional_path(params, "path")? {
            let path = storage::managed_prefix_path(&self.paths, requested)?;
            ensure!(
                path.parent() == Some(root.as_path())
                    && path
                        .file_name()
                        .is_some_and(|name| !name.as_encoded_bytes().starts_with(b".")),
                "A new managed prefix must be a direct child of the managed prefix directory"
            );
            ensure!(
                available(&path)?,
                "The prefix directory already exists; add it as an external prefix instead"
            );
            path
        } else {
            unused_path(&root, name)?
        };
        let stage = storage::Stage::new(&root)?;
        let temporary = stage.path().join("prefix");
        DirBuilder::new()
            .mode(0o700)
            .create(&temporary)
            .context("Cannot create the Wine prefix directory")?;
        let launcher = Launcher::resolve(&runner)?;
        launcher.initialize(&temporary).await?;
        storage::mark_prefix(&temporary, &destination)
            .context("Cannot mark the prefix as managed")?;
        let path = destination.to_str().context("Invalid prefix directory")?;
        storage::rename_new(&temporary, &destination)
            .context("Cannot place the initialized prefix without replacing existing files")?;
        let prefix = match self.catalog.register_prefix(name, path, runner_id) {
            Ok(prefix) => prefix,
            Err(error) => {
                storage::rename_new(&destination, &temporary)
                    .context("The prefix could not be registered or rolled back safely")?;
                return Err(error);
            }
        };
        self.changed();
        Ok(serde_json::to_value(prefix)?)
    }

    pub(super) fn delete_prefix(&self, id: i64) -> Result<Value> {
        ensure!(
            !self
                .utilities
                .lock()
                .expect("prefix utility lock")
                .contains_key(&id),
            "Wine configuration is open for this prefix"
        );
        let mut quarantined = None;
        let result = self.catalog.remove_managed_prefix(id, |prefix| {
            let path = storage::managed_prefix_path(&self.paths, Path::new(&prefix.path))?;
            if available(&path)? {
                return Ok(());
            }
            ensure!(
                storage::is_owned_prefix(&path),
                "Refusing to remove an unrecognized prefix directory"
            );
            storage::ensure_no_mounts(&path)?;
            let parent = path.parent().context("Invalid managed prefix path")?;
            let stage = storage::Stage::new(parent)?;
            let quarantined_path = stage.path().join("removed");
            storage::rename_new(&path, &quarantined_path)
                .context("Cannot move the prefix into private storage")?;
            quarantined = Some((stage, path, quarantined_path));
            Ok(())
        });
        if result.is_err() {
            if let Some((mut stage, path, quarantined_path)) = quarantined.take() {
                if storage::rename_new(&quarantined_path, &path).is_err() {
                    stage.preserve();
                    bail!(
                        "Could not restore the prefix after removal failed; its files remain in private staging storage"
                    );
                }
            }
        }
        result?;
        self.changed();
        if let Some((stage, _, _)) = quarantined {
            stage.remove()?;
        }
        Ok(json!({ "removed": true }))
    }

    pub(super) async fn configure_prefix(
        self: &Arc<Self>,
        id: i64,
        params: &Value,
    ) -> Result<Value> {
        ensure!(
            params["utility"].as_str() == Some("winecfg"),
            "Unsupported prefix utility"
        );
        let prefix = self.catalog.prefix(id)?;
        ensure!(
            !prefix.runner.is_empty(),
            "Choose the Wine or Proton runner used by this prefix before opening Wine configuration"
        );
        let path = if prefix.managed {
            let path = storage::managed_prefix_path(&self.paths, Path::new(&prefix.path))?;
            ensure!(
                storage::is_owned_prefix(&path),
                "This managed prefix is missing or no longer recognized"
            );
            path
        } else {
            PathBuf::from(&prefix.path)
        };
        ensure!(
            storage::clean_path(&path) && path.is_dir(),
            "The prefix directory is not available"
        );
        let launcher = Launcher::resolve(Path::new(&prefix.runner))?;
        let mut command = launcher.command(&path);
        command.arg(if matches!(launcher, Launcher::Wine { .. }) {
            "winecfg"
        } else {
            "winecfg.exe"
        });
        let mut child = {
            let mut utilities = self.utilities.lock().expect("prefix utility lock");
            ensure!(
                !utilities.contains_key(&id),
                "Wine configuration is already open for this prefix"
            );
            let child = command
                .spawn()
                .context("Could not start Wine configuration with the selected runner")?;
            utilities.insert(id, prefix.runner);
            child
        };
        self.changed();
        let manager = Arc::clone(self);
        let mut monitor = tokio::spawn(async move {
            let status = child.wait().await;
            manager.utility_done(id);
            status
        });
        if let Ok(status) = tokio::time::timeout(Duration::from_millis(300), &mut monitor).await {
            let status = status
                .context("Wine configuration did not start")?
                .context("Could not wait for the selected Wine utility")?;
            ensure!(
                status.success(),
                "The selected runner could not open Wine configuration"
            );
        }
        Ok(json!({ "started": true }))
    }

    fn utility_done(&self, id: i64) {
        self.utilities
            .lock()
            .expect("prefix utility lock")
            .remove(&id);
        self.changed();
    }
}

fn available(path: &Path) -> Result<bool> {
    match fs::symlink_metadata(path) {
        Ok(_) => Ok(false),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(true),
        Err(error) => Err(error).context("Cannot inspect the prefix directory"),
    }
}

fn optional_path<'a>(params: &'a Value, key: &str) -> Result<Option<&'a Path>> {
    match params.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(value)) if value.is_empty() => Ok(None),
        Some(Value::String(value)) if storage::clean_path(Path::new(value)) => {
            Ok(Some(Path::new(value)))
        }
        _ => bail!("Prefix paths and runner IDs must be absolute paths"),
    }
}

fn unused_path(root: &Path, name: &str) -> Result<PathBuf> {
    let mut slug = String::new();
    for c in name.chars() {
        if slug.len() >= 72 {
            break;
        }
        if c.is_ascii_alphanumeric() {
            slug.push(c.to_ascii_lowercase());
        } else if !slug.is_empty() && !slug.ends_with('-') {
            slug.push('-');
        }
    }
    let mut slug = slug.trim_end_matches('-');
    if slug.is_empty() {
        slug = "prefix";
    }
    for n in 1..=1000 {
        let path = if n == 1 {
            root.join(slug)
        } else {
            root.join(format!("{slug}-{n}"))
        };
        if available(&path)? {
            return Ok(path);
        }
    }
    bail!("Too many prefix directories use this name; choose a different name or path")
}

enum Launcher {
    Wine { program: PathBuf, server: PathBuf },
    Umu { program: PathBuf, proton: PathBuf },
}

impl Launcher {
    fn resolve(runner: &Path) -> Result<Self> {
        if discovery::proton_root(runner) {
            let program = discovery::path_program("umu-run")
                .context("Install umu-launcher to use the selected Proton runner")?;
            return Ok(Self::Umu {
                program,
                proton: runner.to_owned(),
            });
        }
        let program = discovery::wine_program(runner)
            .context("The selected Wine or Proton runner is not available")?;
        let sibling = |path: &Path| {
            let server = path.parent()?.join("wineserver");
            discovery::executable(&server).then_some(server)
        };
        let server = sibling(&program)
            .or_else(|| sibling(&program.canonicalize().ok()?))
            .context("The selected Wine runner does not provide a matching wineserver")?;
        Ok(Self::Wine { program, server })
    }

    fn command(&self, path: &Path) -> Command {
        let mut command = match self {
            Self::Wine { program, server } => {
                let mut command = Command::new(program);
                command.env("WINELOADER", program).env("WINESERVER", server);
                command
            }
            Self::Umu { program, proton } => {
                let mut command = Command::new(program);
                command
                    .env("PROTONPATH", proton)
                    .env("GAMEID", "umu-default")
                    .env("PROTON_VERB", "waitforexitandrun")
                    .env_remove("WINESERVER")
                    .env_remove("WINELOADER")
                    .env_remove("UMU_NO_PROTON")
                    .env_remove("STORE");
                command
            }
        };
        command
            .env("WINEPREFIX", path)
            .env_remove("WINEARCH")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .kill_on_drop(true);
        command
    }

    async fn initialize(&self, path: &Path) -> Result<()> {
        let mut command = self.command(path);
        match self {
            Self::Wine { .. } => {
                command
                    .args(["wineboot", "--init"])
                    .env("WINEDLLOVERRIDES", "mscoree,mshtml=");
            }
            Self::Umu { .. } => {
                command.args(["cmd.exe", "/C", "exit", "0"]);
            }
        }
        let status = tokio::time::timeout(Duration::from_secs(75), command.status())
            .await
            .context(
                "Prefix initialization timed out; if using UMU, install its runtime and try again",
            )?
            .context("Could not start the selected prefix runner")?;
        ensure!(
            status.success(),
            "The selected runner failed to initialize the prefix; check its dependencies"
        );
        if let Self::Wine { server, .. } = self {
            let stopped = tokio::time::timeout(
                Duration::from_secs(20),
                Command::new(server)
                    .arg("-w")
                    .env("WINEPREFIX", path)
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .kill_on_drop(true)
                    .status(),
            )
            .await
            .context("The Wine prefix is still initializing")?
            .context("Could not wait for the selected wineserver")?;
            ensure!(
                stopped.success(),
                "The selected wineserver did not finish initializing the prefix"
            );
        }
        let initialized =
            |path: &Path| path.join("system.reg").is_file() && path.join("drive_c").is_dir();
        ensure!(
            initialized(path) || matches!(self, Self::Umu { .. }) && initialized(&path.join("pfx")),
            "The selected runner did not create a usable prefix"
        );
        Ok(())
    }
}
