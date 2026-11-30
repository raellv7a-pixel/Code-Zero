// SPDX-License-Identifier: GPL-3.0-or-later

use super::*;
use crate::catalog::Game;
use std::ffi::{OsStr, OsString};
use std::os::unix::fs::PermissionsExt;
use std::process::Stdio;
use tokio::process::Command;
use tokio::time::{sleep, timeout};

pub(super) struct TestDir(pub PathBuf);

impl TestDir {
    pub fn new() -> Self {
        static SERIAL: AtomicU64 = AtomicU64::new(0);
        loop {
            let serial = SERIAL.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir()
                .join(format!("xgames-execution-{}-{serial}", std::process::id()));
            match DirBuilder::new().mode(0o700).create(&path) {
                Ok(()) => return Self(path),
                Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {}
                Err(e) => panic!("could not create execution fixture: {e}"),
            }
        }
    }

    fn file(&self, name: &str) -> PathBuf {
        let file = self.0.join(name);
        fs::write(&file, b"fixture").unwrap();
        file
    }
}

impl Drop for TestDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn fixture(executable: &Path) -> Game {
    Game {
        id: 7,
        name: "Fixture".into(),
        source: "manual".into(),
        steam_id: None,
        platform: "windows".into(),
        method: "umu".into(),
        executable: executable.to_str().unwrap().into(),
        workdir: String::new(),
        install_dir: String::new(),
        installed: true,
        cover: String::new(),
        banner: String::new(),
        favorite: false,
        created_at: 0,
        last_played: None,
        play_seconds: 0,
        runner: String::new(),
        prefix_id: None,
        args: vec!["one argument with spaces; $(literal)".into(), "".into()],
        env: BTreeMap::from([
            ("WINEPREFIX".into(), "/wrong".into()),
            ("PROTONPATH".into(), "/wrong".into()),
            ("FIXTURE".into(), "value with spaces".into()),
        ]),
        pre_script: String::new(),
        post_script: String::new(),
        mangohud: true,
        gamemode: true,
        gamescope: true,
        steam_root: String::new(),
        steam_client: String::new(),
    }
}

#[test]
fn umu_plan_passes_exact_runner_prefix_and_arguments() {
    let dir = TestDir::new();
    let executable = dir.file("game with spaces.exe");
    let game = fixture(&executable);
    let prefix = dir.0.join("wine prefix");
    fs::create_dir(&prefix).unwrap();
    let proton = dir.0.join("selected Proton");
    let plan = plan::local(
        &game,
        "/test/umu-run".into(),
        Some(prefix.clone()),
        Some(proton.clone()),
        |name| Some(Path::new("/test").join(name)),
    )
    .unwrap();
    let command = &plan.command;
    assert_eq!(command.program, Path::new("/test/gamescope"));
    assert_eq!(
        command.args,
        [
            "--".into(),
            "/test/mangohud".into(),
            "/test/gamemoderun".into(),
            "/test/umu-run".into(),
            executable.into_os_string(),
            OsString::from(&game.args[0]),
            "".into(),
        ]
    );
    assert_eq!(command.workdir.as_deref(), Some(dir.0.as_path()));
    for (key, value) in [
        ("WINEPREFIX", prefix.as_os_str()),
        ("PROTONPATH", proton.as_os_str()),
        ("GAMEID", OsStr::new("umu-default")),
        ("FIXTURE", OsStr::new("value with spaces")),
    ] {
        assert_eq!(command.env[OsStr::new(key)].as_deref(), Some(value));
    }
}

#[test]
fn wine_plan_uses_matching_wineserver_and_reports_missing_wrapper() {
    let dir = TestDir::new();
    let executable = dir.file("game.exe");
    let wine = dir.file("wine");
    let server = dir.file("wineserver");
    fs::set_permissions(&server, fs::Permissions::from_mode(0o700)).unwrap();
    let mut game = fixture(&executable);
    game.method = "wine".into();
    game.mangohud = false;
    game.gamemode = false;
    let missing = plan::local(&game, wine.clone(), Some(dir.0.clone()), None, |_| None)
        .err()
        .unwrap();
    assert!(missing.to_string().contains("Gamescope"));
    game.gamescope = false;
    let plan = plan::local(&game, wine, Some(dir.0.clone()), None, |_| None).unwrap();
    let Kind::Manual {
        wineserver: Some(wait),
        wine: true,
        ..
    } = plan.kind
    else {
        panic!("Wine plan must have a paired wineserver");
    };
    assert_eq!(wait.program, server);
    assert_eq!(wait.args, [OsString::from("-w")]);
    assert_eq!(
        wait.env[OsStr::new("WINEPREFIX")].as_deref(),
        Some(dir.0.as_os_str())
    );
    assert_eq!(
        plan.command.env[OsStr::new("WINESERVER")].as_deref(),
        Some(server.as_os_str())
    );
}

#[tokio::test]
async fn stops_native_descendants_without_signalling_another_group() {
    let dir = TestDir::new();
    let (path, file) = new_log(&dir.0, 7, 1).unwrap();
    assert_eq!(file.metadata().unwrap().permissions().mode() & 0o777, 0o600);
    let log = Log::new(file);
    let mut command = CommandSpec::new("/bin/sh".into());
    command.args = [
        "-c",
        "/bin/sleep 10 & printf '%s\\n' \"$1\" \"$FIXTURE\" \"$!\"",
        "fixture",
        "arg; $(literal)",
    ]
    .into_iter()
    .map(OsString::from)
    .collect();
    command.set_env("FIXTURE", "value with spaces");
    let mut unrelated = Command::new("/bin/sleep")
        .arg("10")
        .stdin(Stdio::null())
        .process_group(0)
        .kill_on_drop(true)
        .spawn()
        .unwrap();
    let (stop, mut recv) = mpsc::channel(1);
    let process = Process::spawn(&command, &log).unwrap();
    let wait = tokio::spawn(async move { process.wait(&mut recv, None).await });
    let contents = timeout(Duration::from_secs(2), async {
        loop {
            let text = fs::read_to_string(&path).unwrap();
            if text.lines().count() == 3 && text.ends_with('\n') {
                break text;
            }
            sleep(Duration::from_millis(10)).await;
        }
    })
    .await
    .unwrap();
    assert!(contents.starts_with("arg; $(literal)\nvalue with spaces\n"));
    assert!(
        !wait.is_finished(),
        "the supervised group still contains the background child"
    );
    stop.send(()).await.unwrap();
    assert!(matches!(
        timeout(Duration::from_secs(3), wait)
            .await
            .unwrap()
            .unwrap()
            .unwrap(),
        Exit::Stopped
    ));
    assert!(unrelated.try_wait().unwrap().is_none());
    unrelated.kill().await.unwrap();
}

#[tokio::test]
async fn a_wrapper_is_not_evidence_that_the_game_started() {
    let dir = TestDir::new();
    let (_, file) = new_log(&dir.0, 7, 1).unwrap();
    let log = Log::new(file);
    let target = dir.0.join("selected-game");
    fs::copy("/bin/sleep", &target).unwrap();
    let mut command = CommandSpec::new("/bin/sh".into());
    command.args = vec![
        "-c".into(),
        "sleep .05; exec \"$1\" .4".into(),
        "sh".into(),
        target.clone().into(),
    ];
    let (_sender, mut stop) = mpsc::channel(1);
    let process = Process::spawn(&command, &log).unwrap();
    assert!(process.wait_for_image(&target, &stop).await);
    assert!(
        !process
            .wait_for_image(Path::new("/not-the-game"), &stop)
            .await
    );
    assert!(
        matches!(process.wait(&mut stop, None).await.unwrap(), Exit::Done(status) if status.success())
    );
}

#[tokio::test]
async fn records_launch_hooks_and_runs_post_on_nonzero_game_exit() {
    let dir = TestDir::new();
    let paths = Paths {
        data: dir.0.join("data"),
        config: dir.0.join("config"),
        cache: dir.0.join("cache"),
        state: dir.0.join("state"),
        runtime: dir.0.join("runtime"),
    };
    fs::create_dir(&paths.state).unwrap();
    let catalog = Arc::new(Catalog::open(&paths).unwrap());
    let execution = Arc::new(Execution::new(paths, Arc::clone(&catalog)));
    let pre = dir.file("pre.sh");
    let post = dir.file("post.sh");
    for (path, script) in [
        (&pre, "#!/bin/sh\nprintf 'PRE-FIXTURE\\n'\n"),
        (&post, "#!/bin/sh\nprintf 'POST-FIXTURE\\n'\n"),
    ] {
        fs::write(path, script).unwrap();
        fs::set_permissions(path, fs::Permissions::from_mode(0o700)).unwrap();
    }

    let id = catalog
        .dispatch(
            "game.save",
            &json!({"game": {
                "name": "Execution fixture",
                "method": "native",
                "executable": "/bin/sh",
                "workdir": dir.0,
                "args": ["-c", "printf 'GAME-FIXTURE\\n'; exit 3"],
                "preScript": pre,
                "postScript": post,
            }}),
        )
        .unwrap()["id"]
        .as_i64()
        .unwrap();
    let mut events = execution.subscribe();
    for pre_fails in [false, true] {
        if pre_fails {
            fs::write(&pre, "#!/bin/sh\nprintf 'ABORT-FIXTURE\\n'\nexit 7\n").unwrap();
        }
        let launched = execution.launch(id).await.unwrap();
        assert_eq!(launched["state"], "starting");
        timeout(Duration::from_secs(2), async {
            while execution.busy() {
                events.changed().await.unwrap();
            }
        })
        .await
        .unwrap();
        let row = &execution.list()[0];
        assert_eq!(row["state"], "error");
        let logs = catalog.dispatch("game.logs", &json!({"id": id})).unwrap();
        let text = logs[0]["text"].as_str().unwrap();
        if pre_fails {
            assert!(text.contains("ABORT-FIXTURE"));
            assert!(!text.contains("GAME-FIXTURE") && !text.contains("POST-FIXTURE"));
            assert!(
                row["detail"]
                    .as_str()
                    .unwrap()
                    .contains("Pre-launch script")
            );
        } else {
            let pre = text.find("PRE-FIXTURE").unwrap();
            let game = text.find("GAME-FIXTURE").unwrap();
            let post = text.find("POST-FIXTURE").unwrap();
            assert!(pre < game && game < post);
            assert!(row["detail"].as_str().unwrap().contains("exit status: 3"));
        }
    }
    assert!(catalog.game(id).unwrap().last_played.is_some());
}
