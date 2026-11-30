// SPDX-License-Identifier: GPL-3.0-or-later

use std::ffi::OsString;
use std::fs;
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail, ensure};

use super::process::CommandSpec;
use crate::catalog::{Catalog, Game};
use crate::runners::{
    managed_prefix_root, path_program, prepare_managed_prefix, proton_root, wine_program,
};
use crate::runtime::Paths;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) struct PrefixIdentity(u64, u64);

pub(super) enum Kind {
    Manual {
        wineserver: Option<CommandSpec>,
        wine: bool,
        image: Option<PathBuf>,
    },
    Steam {
        root: PathBuf,
        app_id: u32,
    },
}

pub(super) struct Plan {
    pub command: CommandSpec,
    pub pre: Option<CommandSpec>,
    pub post: Option<CommandSpec>,
    pub kind: Kind,
    pub prefix: Option<PrefixIdentity>,
}

impl Plan {
    pub fn resolve(game: &Game, paths: &Paths, catalog: &Catalog) -> Result<Self> {
        match game.method.as_str() {
            "steam" => Self::steam(game),
            "native" => local(
                game,
                PathBuf::from(&game.executable),
                None,
                None,
                path_program,
            ),
            "wine" | "umu" => {
                let selected = game.prefix_id.map(|id| catalog.prefix(id)).transpose()?;
                let settings = catalog.settings()?;
                let runner = if game.runner.is_empty() {
                    selected
                        .as_ref()
                        .map_or("", |prefix| prefix.runner.as_str())
                } else {
                    &game.runner
                };
                let wine = game.method == "wine";
                let default = Path::new(settings["defaultRunner"].as_str().unwrap_or_default());
                let program = if wine {
                    if runner.is_empty() {
                        wine_program(default)
                            .or_else(|| path_program("wine"))
                            .or_else(|| path_program("wine64"))
                            .context("Wine was not found; choose an installed Wine runner")?
                    } else {
                        wine_program(Path::new(runner))
                            .context("The selected Wine runner has no executable Wine program")?
                    }
                } else {
                    path_program("umu-run").context(
                        "umu-run was not found; install UMU or choose a different launch method",
                    )?
                };
                let proton = if wine {
                    None
                } else if runner.is_empty() {
                    proton_root(default).then(|| default.to_path_buf())
                } else {
                    let root = Path::new(runner);
                    ensure!(
                        proton_root(root),
                        "The selected Proton runner has no executable proton entry point"
                    );
                    Some(root.to_path_buf())
                };
                let prefix = match selected {
                    Some(prefix) => prefix,
                    None => {
                        let root = managed_prefix_root(paths, &settings)?;
                        catalog.ensure_game_prefix(game.id, &root, &game.runner)?
                    }
                };
                let location = Path::new(&prefix.path);
                let prefix = if prefix.managed {
                    prepare_managed_prefix(paths, location)?
                } else {
                    ensure!(
                        location.is_absolute(),
                        "The selected compatibility prefix must be an absolute directory"
                    );
                    location
                        .canonicalize()
                        .context("The selected compatibility prefix is not accessible")?
                };
                local(game, program, Some(prefix), proton, path_program)
            }
            _ => bail!("The game has an unsupported launch method"),
        }
    }

    fn steam(game: &Game) -> Result<Self> {
        ensure!(
            game.installed,
            "Install this game in Steam before launching it"
        );
        ensure!(
            game.args.is_empty()
                && game.env.is_empty()
                && !game.mangohud
                && !game.gamemode
                && !game.gamescope,
            "Steam owns launch arguments, environment variables, and wrappers; configure them in Steam and clear them in X Games"
        );
        let id = game
            .steam_id
            .as_deref()
            .context("This Steam game has no app ID")?;
        let app_id = id
            .parse::<u32>()
            .ok()
            .filter(|id| *id != 0)
            .filter(|_| id.bytes().all(|b| b.is_ascii_digit()))
            .context("This Steam game has an invalid app ID")?;
        let root = PathBuf::from(&game.steam_root);
        ensure!(
            root.is_absolute(),
            "Import this game from its Steam library before launching it"
        );
        let mut command = match game.steam_client.as_str() {
            "native" => CommandSpec::new(
                path_program("steam").context("The native Steam client was not found")?,
            ),
            "flatpak" => {
                let mut command =
                    CommandSpec::new(path_program("flatpak").context(
                        "Flatpak was not found; the Flatpak Steam client cannot be opened",
                    )?);
                command
                    .args
                    .extend(["run".into(), "com.valvesoftware.Steam".into()]);
                command
            }
            _ => bail!("This game does not identify its Steam client"),
        };
        command
            .args
            .push(format!("steam://rungameid/{app_id}").into());
        let script_directory = if game.workdir.is_empty() {
            &game.install_dir
        } else {
            &game.workdir
        };
        let workdir = if (game.pre_script.is_empty() && game.post_script.is_empty())
            || script_directory.is_empty()
        {
            None
        } else {
            Some(directory(PathBuf::from(script_directory))?)
        };
        Ok(Self {
            pre: script(
                &game.pre_script,
                "Pre-launch script must be an executable absolute file",
                workdir.as_ref(),
                &command,
            )?,
            post: script(
                &game.post_script,
                "Post-exit script must be an executable absolute file",
                workdir.as_ref(),
                &command,
            )?,
            command,
            kind: Kind::Steam { root, app_id },
            prefix: None,
        })
    }
}

fn directory(path: PathBuf) -> Result<PathBuf> {
    ensure!(
        path.is_absolute() && path.is_dir(),
        "The working directory is missing or is not an absolute directory"
    );
    Ok(path)
}

fn executable(path: &Path) -> bool {
    path.is_absolute()
        && path
            .metadata()
            .is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
}

fn paired_server(wine: &Path) -> Option<PathBuf> {
    // The server must belong to this runner, never whichever wineserver is on PATH.
    let server = wine.with_file_name("wineserver");
    if executable(&server) {
        return Some(server);
    }
    let server = wine.canonicalize().ok()?.with_file_name("wineserver");
    executable(&server).then_some(server)
}

fn script(
    path: &str,
    diagnostic: &'static str,
    workdir: Option<&PathBuf>,
    game: &CommandSpec,
) -> Result<Option<CommandSpec>> {
    if path.is_empty() {
        return Ok(None);
    }
    let path = PathBuf::from(path);
    ensure!(executable(&path), diagnostic);
    let mut spec = CommandSpec::new(path);
    spec.workdir = workdir.cloned();
    spec.env = game.env.clone();
    Ok(Some(spec))
}

pub(super) fn local(
    game: &Game,
    program: PathBuf,
    prefix: Option<PathBuf>,
    proton: Option<PathBuf>,
    resolve: impl Fn(&str) -> Option<PathBuf>,
) -> Result<Plan> {
    let target = Path::new(&game.executable);
    let wine = game.method == "wine";
    let umu = game.method == "umu";
    if wine || umu {
        ensure!(
            target.is_absolute() && target.is_file(),
            "The Windows game executable is missing or is not an absolute file"
        );
    } else {
        ensure!(
            executable(target),
            "The game executable is missing or is not an executable absolute file"
        );
    }
    let workdir = directory(if game.workdir.is_empty() {
        target
            .parent()
            .expect("absolute game path has a parent")
            .to_path_buf()
    } else {
        PathBuf::from(&game.workdir)
    })?;
    let paired = if wine { paired_server(&program) } else { None };
    let wrappers = [
        (
            game.gamescope,
            "gamescope",
            Some("--"),
            "Gamescope is enabled, but gamescope was not found",
        ),
        (
            game.mangohud,
            "mangohud",
            None,
            "MangoHud is enabled, but mangohud was not found",
        ),
        (
            game.gamemode,
            "gamemoderun",
            None,
            "GameMode is enabled, but gamemoderun was not found",
        ),
    ];
    let mut args = Vec::with_capacity(
        game.args.len()
            + (wine || umu) as usize
            + game.gamescope as usize * 2
            + game.mangohud as usize
            + game.gamemode as usize,
    );
    let mut outer = None;
    for (enabled, name, flag, diagnostic) in wrappers {
        if !enabled {
            continue;
        }
        let wrapper = resolve(name)
            .with_context(|| format!("{diagnostic}; install it or turn it off for this game"))?;
        if outer.is_some() {
            args.push(wrapper.into_os_string());
        } else {
            outer = Some(wrapper);
        }
        if let Some(flag) = flag {
            args.push(flag.into());
        }
    }
    let program = if let Some(outer) = outer {
        args.push(program.into_os_string());
        outer
    } else {
        program
    };
    if wine || umu {
        args.push(target.into());
    }
    args.extend(game.args.iter().map(OsString::from));
    let mut command = CommandSpec::new(program);
    command.args = args;
    command.workdir = Some(workdir);
    for (key, value) in &game.env {
        command.set_env(key, value);
    }
    let prefix_identity = if let Some(prefix) = prefix.as_ref() {
        let meta =
            fs::metadata(prefix).context("The selected compatibility prefix is not accessible")?;
        ensure!(
            meta.is_dir(),
            "The selected compatibility prefix is not a directory"
        );
        command.set_env("WINEPREFIX", prefix);
        Some(PrefixIdentity(meta.dev(), meta.ino()))
    } else {
        None
    };
    let mut wineserver = None;
    if wine {
        command.remove_env("WINESERVER");
        command.remove_env("WINELOADER");
        if let Some(server) = paired {
            command.set_env("WINESERVER", &server);
            let mut spec = CommandSpec::new(server);
            spec.args.push("-w".into());
            spec.set_env("WINEPREFIX", prefix.expect("Wine launch has a prefix"));
            wineserver = Some(spec);
        }
    }
    if umu {
        if let Some(root) = proton {
            command.set_env("PROTONPATH", root);
        } else {
            command.remove_env("PROTONPATH");
        }
        if !game
            .env
            .get("GAMEID")
            .is_some_and(|value| !value.is_empty())
        {
            command.set_env("GAMEID", "umu-default");
        }
    }
    let pre = script(
        &game.pre_script,
        "Pre-launch script must be an executable absolute file",
        command.workdir.as_ref(),
        &command,
    )?;
    let post = script(
        &game.post_script,
        "Post-exit script must be an executable absolute file",
        command.workdir.as_ref(),
        &command,
    )?;
    Ok(Plan {
        command,
        pre,
        post,
        kind: Kind::Manual {
            wineserver,
            wine,
            image: (wine || umu || game.mangohud || game.gamemode || game.gamescope)
                .then(|| target.to_path_buf()),
        },
        prefix: prefix_identity,
    })
}
