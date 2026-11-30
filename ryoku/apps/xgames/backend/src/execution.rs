// SPDX-License-Identifier: GPL-3.0-or-later

mod plan;
mod process;
mod steam;
#[cfg(test)]
mod tests;

use std::collections::BTreeMap;
use std::fs::{self, DirBuilder, File, OpenOptions};
use std::io;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::process::ExitStatus;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, bail, ensure};
use serde_json::{Value, json};
use tokio::sync::{mpsc, watch};

use crate::catalog::Catalog;
use crate::runtime::Paths;
use plan::{Kind, Plan, PrefixIdentity};
use process::{CommandSpec, Exit, Log, Process, SharedLog};

const POST_LIMIT: Duration = Duration::from_secs(30);
const WINE_PROBE: Duration = Duration::from_millis(250);
const WINE_STOP_WAIT: Duration = Duration::from_secs(5);
const WINE_HANDOFF: &str = "Wine processes are still using this prefix. Close them manually; X Games does not terminate an entire Wine prefix.";

pub struct Execution {
    paths: Paths,
    catalog: Arc<Catalog>,
    sessions: Mutex<BTreeMap<i64, Entry>>,
    changes: watch::Sender<u64>,
}

#[derive(Clone, Copy)]
enum State {
    Starting,
    Running,
    Stopping,
    Stopped,
    Error,
    HandedOff,
}

impl State {
    fn key(self) -> &'static str {
        match self {
            Self::Starting => "starting",
            Self::Running => "running",
            Self::Stopping => "stopping",
            Self::Stopped => "stopped",
            Self::Error => "error",
            Self::HandedOff => "handedOff",
        }
    }
}

struct Entry {
    started_at: i64,
    timer: Option<Instant>,
    elapsed: i64,
    state: State,
    detail: String,
    stop: Option<mpsc::Sender<()>>,
    stop_sent: bool,
    external: bool,
    prefix: Option<PrefixIdentity>,
}

impl Entry {
    fn snapshot(&self, id: i64) -> Value {
        json!({
            "gameId": id,
            "state": self.state.key(),
            "startedAt": self.started_at,
            "elapsedSeconds": self.timer.map_or(self.elapsed, |start| start.elapsed().as_secs() as i64),
            "detail": self.detail,
        })
    }
}

impl Execution {
    pub fn new(paths: Paths, catalog: Arc<Catalog>) -> Self {
        let (changes, _) = watch::channel(0);
        Self {
            paths,
            catalog,
            sessions: Mutex::new(BTreeMap::new()),
            changes,
        }
    }

    pub fn subscribe(&self) -> watch::Receiver<u64> {
        self.changes.subscribe()
    }

    pub fn list(&self) -> Value {
        Value::Array(
            self.sessions
                .lock()
                .unwrap()
                .iter()
                .map(|(&id, row)| row.snapshot(id))
                .collect(),
        )
    }

    pub fn busy(&self) -> bool {
        self.sessions
            .lock()
            .unwrap()
            .values()
            .any(|row| row.stop.is_some())
    }

    pub async fn launch(self: &Arc<Self>, id: i64) -> Result<Value> {
        let mut rows = self.sessions.lock().unwrap();
        ensure!(
            !rows.get(&id).is_some_and(|row| row.stop.is_some()),
            "This game already has an active session"
        );
        let game = self.catalog.game(id)?;
        let plan = Plan::resolve(&game, &self.paths, &self.catalog)?;
        if let Some(prefix) = plan.prefix {
            ensure!(
                !rows
                    .values()
                    .any(|row| row.stop.is_some() && row.prefix == Some(prefix)),
                "Another active game uses this compatibility prefix; wait or choose a different prefix"
            );
        }
        let started_at = now();
        let (log_path, file) = new_log(&self.paths.state, id, started_at)?;
        let history_id = self
            .catalog
            .begin_session(
                id,
                started_at,
                log_path.to_str().context("Session log path is not UTF-8")?,
            )
            .inspect_err(|_| {
                let _ = fs::remove_file(&log_path);
            })?;
        let (send, stop) = mpsc::channel(1);
        let row = Entry {
            started_at,
            timer: None,
            elapsed: 0,
            detail: "Preparing game launch".into(),
            state: State::Starting,
            stop: Some(send),
            stop_sent: false,
            external: false,
            prefix: plan.prefix,
        };
        let snapshot = row.snapshot(id);
        rows.insert(id, row);
        drop(rows);
        self.changed();
        let session = Session {
            execution: Arc::clone(self),
            id,
            history_id,
            log: Log::new(file),
            stop,
            history_error: false,
        };
        tokio::spawn(session.run(plan));
        Ok(snapshot)
    }

    pub async fn stop(&self, id: i64) -> Result<Value> {
        let mut rows = self.sessions.lock().unwrap();
        let row = rows
            .get_mut(&id)
            .context("This game has no active session")?;
        if row.external && (row.stop.is_some() || matches!(row.state, State::HandedOff)) {
            bail!(steam::STOP_IN_STEAM);
        }
        if matches!(row.state, State::HandedOff) {
            bail!(WINE_HANDOFF);
        }
        let sender = row
            .stop
            .as_ref()
            .context("This game has no active session")?;
        let changed = !row.stop_sent;
        if changed {
            sender
                .try_send(())
                .context("The game is already finishing")?;
            row.stop_sent = true;
            row.state = State::Stopping;
            row.detail = "Stopping this game's processes".into();
        }
        let snapshot = row.snapshot(id);
        drop(rows);
        if changed {
            self.changed();
        }
        Ok(snapshot)
    }

    fn edit(&self, id: i64, update: impl FnOnce(&mut Entry)) {
        update(
            self.sessions
                .lock()
                .unwrap()
                .get_mut(&id)
                .expect("task has a registered session"),
        );
        self.changed();
    }

    fn changed(&self) {
        self.changes
            .send_modify(|revision| *revision = revision.wrapping_add(1));
    }
}

fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs() as i64
}

fn new_log(state: &Path, id: i64, start: i64) -> Result<(PathBuf, File)> {
    static NEXT: AtomicU64 = AtomicU64::new(0);
    let dir = state.join("logs");
    match DirBuilder::new().mode(0o700).create(&dir) {
        Ok(()) => {}
        Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {}
        Err(e) => return Err(e).context("Could not create the private session log directory"),
    }
    ensure!(
        dir.symlink_metadata().is_ok_and(|meta| meta.is_dir()),
        "Session log directory is not a real directory"
    );
    loop {
        let serial = NEXT.fetch_add(1, Ordering::Relaxed);
        let path = dir.join(format!("{id}-{start}-{}-{serial}.log", std::process::id()));
        match OpenOptions::new()
            .mode(0o600)
            .write(true)
            .create_new(true)
            .open(&path)
        {
            Ok(file) => return Ok((path, file)),
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {}
            Err(e) => return Err(e).context("Could not create the private game log"),
        }
    }
}

struct Outcome {
    state: State,
    detail: String,
}

impl Outcome {
    fn new(state: State, detail: impl Into<String>) -> Self {
        Self {
            state,
            detail: detail.into(),
        }
    }
    fn error(detail: impl Into<String>) -> Self {
        Self::new(State::Error, detail)
    }
    fn stopped() -> Self {
        Self::new(State::Stopped, "Game stopped")
    }
    fn handoff(detail: &'static str) -> Self {
        Self::new(State::HandedOff, detail)
    }
}

struct Session {
    execution: Arc<Execution>,
    id: i64,
    history_id: i64,
    log: SharedLog,
    stop: mpsc::Receiver<()>,
    history_error: bool,
}

impl Session {
    async fn run(mut self, plan: Plan) {
        let Plan {
            command,
            pre,
            post,
            kind,
            ..
        } = plan;
        let server = match &kind {
            Kind::Manual { wineserver, .. } => wineserver.as_ref(),
            Kind::Steam { .. } => None,
        };
        let mut outcome = match self.prepare(pre.as_ref(), server).await {
            Some(outcome) => outcome,
            None => match kind {
                Kind::Manual {
                    wineserver,
                    wine,
                    image,
                } => {
                    self.manual(
                        &command,
                        wineserver.as_ref(),
                        wine,
                        image.as_deref(),
                        post.as_ref(),
                    )
                    .await
                }
                Kind::Steam { root, app_id } => {
                    self.steam(&command, &root, app_id, post.as_ref()).await
                }
            },
        };
        let elapsed = self.freeze_timer();
        if self
            .execution
            .catalog
            .finish_session(
                self.history_id,
                now(),
                elapsed,
                outcome.state.key(),
                &outcome.detail,
            )
            .is_err()
        {
            self.history_error = true;
        }
        if self.history_error {
            outcome
                .detail
                .push_str("; session history could not be saved");
        }
        Log::note(&self.log, &outcome.detail).await;
        self.execution.edit(self.id, |row| {
            row.stop = None;
            row.state = outcome.state;
            row.detail = outcome.detail;
        });
    }

    fn phase(&self, state: State, detail: &str) {
        self.execution.edit(self.id, |row| {
            if !row.stop_sent || matches!(state, State::Stopping) {
                row.state = state;
                row.detail = detail.into();
            }
        });
    }

    async fn running(&mut self, detail: &str) {
        let started = Instant::now();
        let started_at = now();
        if self
            .execution
            .catalog
            .confirm_session(self.history_id)
            .is_err()
        {
            self.history_error = true;
        }
        self.execution.edit(self.id, |row| {
            row.started_at = started_at;
            row.timer = Some(started);
            if !row.stop_sent {
                row.state = State::Running;
                row.detail = detail.into();
            }
        });
        Log::note(&self.log, detail).await;
    }

    fn freeze_timer(&self) -> i64 {
        let mut rows = self.execution.sessions.lock().unwrap();
        let row = rows
            .get_mut(&self.id)
            .expect("task has a registered session");
        let started = row.timer.take();
        if let Some(started) = started {
            row.elapsed = started.elapsed().as_secs() as i64;
        }
        let elapsed = row.elapsed;
        drop(rows);
        if started.is_some() {
            self.execution.changed();
        }
        elapsed
    }

    async fn prepare(
        &mut self,
        script: Option<&CommandSpec>,
        wineserver: Option<&CommandSpec>,
    ) -> Option<Outcome> {
        if self.stop.try_recv().is_ok() {
            return Some(Outcome::new(State::Stopped, "Launch cancelled"));
        }
        if let Some(server) = wineserver {
            // -w can only identify a prefix, not one game inside it. Avoid taking
            // credit for Wine processes that existed before the launch or its hook.
            self.phase(State::Starting, "Checking this game's Wine prefix");
            match self.stage(server, Some(WINE_PROBE)).await {
                Ok(Exit::Done(status)) if status.success() => {}
                Ok(Exit::Done(status)) => {
                    return Some(Outcome::error(exit_detail("Wine prefix check", status)));
                }
                Ok(Exit::Stopped) => return Some(Outcome::new(State::Stopped, "Launch cancelled")),
                Ok(Exit::TimedOut) => {
                    return Some(Outcome::error(
                        "This Wine prefix is already in use. Close the other Wine programs or choose a separate prefix.",
                    ));
                }
                Err(error) => {
                    return Some(Outcome::error(format!(
                        "Could not check the Wine prefix ({error})"
                    )));
                }
            }
        }
        let script = script?;
        self.phase(State::Starting, "Running pre-launch script");
        Log::note(&self.log, "Running pre-launch script").await;
        match self.stage(script, None).await {
            Ok(Exit::Done(status)) if status.success() => None,
            Ok(Exit::Done(status)) => {
                Some(Outcome::error(exit_detail("Pre-launch script", status)))
            }
            Ok(Exit::Stopped) => Some(Outcome::new(
                State::Stopped,
                "Launch cancelled during the pre-launch script",
            )),
            Ok(Exit::TimedOut) => unreachable!("pre-launch scripts have no time limit"),
            Err(error) => Some(Outcome::error(format!(
                "Could not run the pre-launch script ({error})"
            ))),
        }
    }

    async fn manual(
        &mut self,
        command: &CommandSpec,
        wineserver: Option<&CommandSpec>,
        wine: bool,
        image: Option<&Path>,
        post: Option<&CommandSpec>,
    ) -> Outcome {
        if self.stop.try_recv().is_ok() {
            return Outcome::new(State::Stopped, "Launch cancelled");
        }
        self.phase(State::Starting, "Starting game process");
        let process = match Process::spawn(command, &self.log) {
            Ok(process) => process,
            Err(error) => {
                return Outcome::error(format!("Could not start the game process ({error})"));
            }
        };
        let observed = match image {
            Some(path) => process.wait_for_image(path, &self.stop).await,
            None => true, // Rust spawn confirms exec of the selected native file.
        };
        if observed {
            self.running(if wine && wineserver.is_none() {
                "Game process running; this Wine runner has no paired wineserver for detached Wine processes"
            } else {
                "Game process running"
            }).await;
        } else if self.stop.is_empty() {
            Log::note(
                &self.log,
                "The game executable was not observed; runtime will not be counted as playtime",
            )
            .await;
        }
        let (mut outcome, mut stopped) = match process.wait(&mut self.stop, None).await {
            Ok(Exit::Done(status)) if status.success() => {
                (Outcome::new(State::Stopped, "Game exited"), false)
            }
            Ok(Exit::Done(status)) => (Outcome::error(exit_detail("Game", status)), false),
            Ok(Exit::Stopped) => (Outcome::stopped(), true),
            Ok(Exit::TimedOut) => unreachable!("game has no time limit"),
            Err(error) => (
                Outcome::error(format!("Could not supervise the game process ({error})")),
                false,
            ),
        };
        if let Some(server) = wineserver {
            self.phase(
                if stopped {
                    State::Stopping
                } else if !observed {
                    State::Starting
                } else {
                    State::Running
                },
                "Waiting for this game's Wine prefix to close",
            );
            let wait = self.stage(server, stopped.then_some(WINE_STOP_WAIT)).await;
            let wait = if matches!(wait, Ok(Exit::Stopped)) {
                stopped = true;
                self.stage(server, Some(WINE_STOP_WAIT)).await
            } else {
                wait
            };
            match wait {
                Ok(Exit::Done(status)) if status.success() => {
                    if stopped {
                        outcome = Outcome::stopped();
                    }
                }
                Ok(Exit::Done(status)) => {
                    outcome = Outcome::error(exit_detail("Wine prefix wait", status))
                }
                Ok(Exit::TimedOut | Exit::Stopped) => return Outcome::handoff(WINE_HANDOFF),
                Err(error) => {
                    outcome =
                        Outcome::error(format!("Could not wait for the Wine prefix ({error})"))
                }
            }
        }
        self.after_game(outcome, post).await
    }

    async fn steam(
        &mut self,
        command: &CommandSpec,
        root: &Path,
        app_id: u32,
        post: Option<&CommandSpec>,
    ) -> Outcome {
        {
            let mut rows = self.execution.sessions.lock().unwrap();
            let row = rows
                .get_mut(&self.id)
                .expect("task has a registered session");
            if row.stop_sent {
                return Outcome::new(State::Stopped, "Launch cancelled");
            }
            row.external = true;
        }
        self.phase(State::Starting, "Waiting for Steam to report game startup");
        Log::note(
            &self.log,
            "Sending launch request to Steam; Steam owns game output and launch options",
        )
        .await;
        let mut observer = match steam::Observer::launch(command, root, app_id) {
            Ok(observer) => observer,
            Err(error) => return Outcome::error(error.to_string()),
        };
        loop {
            match observer.next().await {
                Ok(steam::Event::Started) => {
                    self.running("Steam reports this game is running").await
                }
                Ok(steam::Event::Exited) => {
                    self.execution.edit(self.id, |row| row.external = false);
                    return self
                        .after_game(
                            Outcome::new(State::Stopped, "Steam reports this game exited"),
                            post,
                        )
                        .await;
                }
                Ok(steam::Event::HandedOff(detail)) => return Outcome::handoff(detail),
                Err(error) => return Outcome::error(error.to_string()),
            }
        }
    }

    async fn after_game(&mut self, mut outcome: Outcome, post: Option<&CommandSpec>) -> Outcome {
        self.freeze_timer();
        let Some(script) = post else {
            return outcome;
        };
        self.phase(State::Stopping, "Running post-exit script");
        Log::note(&self.log, "Running post-exit script").await;
        let problem = match self.stage(script, Some(POST_LIMIT)).await {
            Ok(Exit::Done(status)) if status.success() => return outcome,
            Ok(Exit::Done(status)) => exit_detail("Post-exit script", status),
            Ok(Exit::Stopped) => {
                outcome.detail.push_str("; post-exit script cancelled");
                return outcome;
            }
            Ok(Exit::TimedOut) => "Post-exit script timed out".into(),
            Err(error) => format!("Could not run the post-exit script ({error})"),
        };
        outcome.state = State::Error;
        outcome.detail.push_str("; ");
        outcome.detail.push_str(&problem);
        outcome
    }

    async fn stage(&mut self, command: &CommandSpec, limit: Option<Duration>) -> io::Result<Exit> {
        Process::spawn(command, &self.log)?
            .wait(&mut self.stop, limit)
            .await
    }
}

fn exit_detail(stage: &str, status: ExitStatus) -> String {
    format!("{stage} exited unsuccessfully ({status})")
}
