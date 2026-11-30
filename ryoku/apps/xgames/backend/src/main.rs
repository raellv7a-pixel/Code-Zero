// SPDX-License-Identifier: GPL-3.0-or-later
mod catalog;
mod execution;
mod runners;
mod runtime;
mod steam;

use anyhow::{Context, Result};
use catalog::Catalog;
use execution::Execution;
use runners::Manager;
use runtime::Paths;
use serde::Deserialize;
use serde_json::{Value, json};
use std::env;
use std::fs;
use std::io::{self, BufRead, Write};
use std::os::unix::fs::{FileTypeExt, PermissionsExt};
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::{UnixListener, UnixStream};
use tokio::sync::{Mutex, Semaphore, watch};

const FRAME_LIMIT: usize = 512 * 1024;
const WRITE_TIMEOUT: Duration = Duration::from_secs(10);
const IDLE: Duration = Duration::from_secs(25);
const MAX_CLIENTS: usize = 12;

#[derive(Deserialize)]
struct Request<'a> {
    jsonrpc: &'a str,
    id: Value,
    method: &'a str,
    #[serde(default)]
    params: Value,
}

struct Service {
    paths: Paths,
    catalog: Arc<Catalog>,
    execution: Arc<Execution>,
    runners: Arc<Manager>,
    mutations: Mutex<()>,
    changes: watch::Sender<u64>,
    clients: AtomicUsize,
}

impl Service {
    fn open(paths: Paths) -> Result<Self> {
        let catalog = Arc::new(Catalog::open(&paths)?);
        Ok(Self {
            execution: Arc::new(Execution::new(paths.clone(), Arc::clone(&catalog))),
            runners: Arc::new(Manager::new(paths.clone(), Arc::clone(&catalog))),
            paths,
            catalog,
            mutations: Mutex::new(()),
            changes: watch::channel(0).0,
            clients: AtomicUsize::new(0),
        })
    }

    fn changed(&self) {
        self.changes.send_modify(|n| *n = n.wrapping_add(1));
    }

    fn busy(&self) -> bool {
        self.execution.busy() || self.runners.busy()
    }

    async fn catalog_call(&self, method: &str, params: Value) -> Result<Value> {
        let catalog = Arc::clone(&self.catalog);
        let method = method.to_owned();
        tokio::task::spawn_blocking(move || catalog.dispatch(&method, &params)).await?
    }

    async fn state(&self) -> Result<Value> {
        let catalog = Arc::clone(&self.catalog);
        let data = tokio::task::spawn_blocking(move || -> Result<[_; 4]> {
            Ok([
                catalog.dispatch("library.list", &Value::Null)?,
                catalog.dispatch("collections.list", &Value::Null)?,
                catalog.dispatch("prefix.list", &Value::Null)?,
                catalog.settings()?,
            ])
        })
        .await??;
        let [games, collections, prefixes, settings] = data;
        let tools = ToolAvailability::current();
        let runners = self.runners.dispatch("runners.list", &Value::Null).await?;
        Ok(json!({
            "games": games, "collections": collections, "prefixes": prefixes, "settings": settings,
            "paths": self.paths, "runners": runners, "jobs": self.runners.jobs(),
            "sessions": self.execution.list(), "tools": tools, "version": env!("CARGO_PKG_VERSION"), "protocol": 1,
        }))
    }

    async fn dispatch(&self, method: &str, params: Value) -> Result<Value> {
        match method {
            "app.info" => return Ok(json!({"version": env!("CARGO_PKG_VERSION"), "protocol": 1})),
            "app.state" => return self.state().await,
            "sessions.list" => return Ok(self.execution.list()),
            "jobs.list" => return Ok(self.runners.jobs()),
            "fs.open" => {
                return tokio::task::spawn_blocking(move || runtime::open_directory(&params))
                    .await?;
            }
            "cache.clear" => {
                let paths = self.paths.clone();
                return tokio::task::spawn_blocking(move || runtime::clear_cache(&paths)).await?;
            }
            "runners.releases" | "runners.list" | "runners.cancel" => {
                return self.runners.dispatch(method, &params).await;
            }
            "library.list" | "library.removed" | "settings.get" | "collections.list"
            | "prefix.list" | "game.logs" => return self.catalog_call(method, params).await,
            _ => {}
        }
        // Guarantees that checking usage and mutating a runner/prefix cannot race
        // with the launch that acquires it. Never hold this on the read-only path.
        let _guard = self.mutations.lock().await;
        let id = || {
            params["id"]
                .as_i64()
                .filter(|id| *id > 0)
                .context("A game ID is required")
        };
        let result = match method {
            "game.launch" => self.execution.launch(id()?).await,
            "game.stop" => self.execution.stop(id()?).await,
            "game.remove" | "game.save"
                if self.execution.list().as_array().is_some_and(|sessions| {
                    let id = params["id"]
                        .as_i64()
                        .or_else(|| params["game"]["id"].as_i64());
                    sessions.iter().any(|s| {
                        id.is_some()
                            && s["gameId"].as_i64() == id
                            && matches!(
                                s["state"].as_str(),
                                Some("starting" | "running" | "stopping")
                            )
                    })
                }) =>
            {
                anyhow::bail!("This operation is unavailable while a game is running")
            }
            "runners.remove" | "prefix.delete" | "prefix.remove" | "prefix.configure"
                if self.execution.busy() =>
            {
                anyhow::bail!("This operation is unavailable while a game is running")
            }
            "runners.download" | "runners.remove" | "prefix.create" | "prefix.delete"
            | "prefix.configure" => self.runners.dispatch(method, &params).await,
            "game.save"
            | "game.remove"
            | "game.favorite"
            | "game.restore"
            | "library.scan"
            | "collections.save"
            | "collections.remove"
            | "collections.membership"
            | "prefix.save"
            | "prefix.remove"
            | "settings.patch" => self.catalog_call(method, params).await,
            _ => return Err(UnknownMethod.into()),
        }?;
        self.changed();
        Ok(result)
    }
}

#[derive(serde::Serialize)]
struct ToolAvailability {
    steam: bool,
    flatpak: bool,
    wine: bool,
    umu: bool,
    mangohud: bool,
    gamemode: bool,
    gamescope: bool,
}
impl ToolAvailability {
    fn current() -> Self {
        use runtime::has_program as has;
        Self {
            steam: has("steam"),
            flatpak: has("flatpak"),
            wine: has("wine"),
            umu: has("umu-run"),
            mangohud: has("mangohud"),
            gamemode: has("gamemoderun"),
            gamescope: has("gamescope"),
        }
    }
}

#[derive(Debug)]
struct UnknownMethod;
impl std::fmt::Display for UnknownMethod {
    fn fmt(&self, fmt: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        fmt.write_str("Method not found")
    }
}
impl std::error::Error for UnknownMethod {}

fn failure(id: Value, code: i32, message: &str) -> Value {
    json!({"jsonrpc":"2.0", "id":id, "error":{"code":code, "message":message}})
}

async fn respond(service: &Service, frame: &[u8]) -> Value {
    let Ok(req) = serde_json::from_slice::<Request>(frame) else {
        return if serde_json::from_slice::<Value>(frame).is_ok() {
            failure(Value::Null, -32600, "Invalid request")
        } else {
            failure(Value::Null, -32700, "Invalid JSON")
        };
    };
    if req.jsonrpc != "2.0"
        || !(req.id.is_string() || req.id.is_i64())
        || !(req.params.is_null() || req.params.is_object())
    {
        return failure(Value::Null, -32600, "Invalid request");
    }
    match service.dispatch(req.method, req.params).await {
        Ok(result) => json!({"jsonrpc": "2.0", "id": req.id, "result": result}),
        Err(error) if error.is::<UnknownMethod>() => failure(req.id, -32601, "Method not found"),
        // Only the outer, user-facing message. Never send chained diagnostics with args/env.
        Err(error) => failure(
            req.id,
            -32000,
            &error
                .to_string()
                .chars()
                .filter(|c| !c.is_control())
                .take(320)
                .collect::<String>(),
        ),
    }
}

// Read an untrusted frame incrementally; read_line can grow before a size check.
async fn read_frame(
    reader: &mut BufReader<tokio::net::unix::OwnedReadHalf>,
    frame: &mut Vec<u8>,
) -> io::Result<bool> {
    let chunk = reader.fill_buf().await?;
    if chunk.is_empty() {
        return Ok(true);
    }
    let end = chunk.iter().position(|b| *b == b'\n');
    let length = end.unwrap_or(chunk.len());
    if frame.len() + length > FRAME_LIMIT {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "frame too large",
        ));
    }
    frame.extend_from_slice(&chunk[..length]);
    reader.consume(length + usize::from(end.is_some()));
    Ok(end.is_some())
}

async fn send(writer: &mut tokio::net::unix::OwnedWriteHalf, value: Value) -> Result<()> {
    let mut line = serde_json::to_vec(&value)?;
    line.push(b'\n');
    tokio::time::timeout(WRITE_TIMEOUT, writer.write_all(&line)).await??;
    Ok(())
}

fn event(method: &str, params: Value) -> Value {
    json!({"jsonrpc":"2.0", "method": method, "params": params})
}

async fn connection(stream: UnixStream, service: &Service) -> Result<()> {
    let (input, mut output) = stream.into_split();
    let mut reader = BufReader::new(input);
    let mut frame = Vec::new();
    let mut revisions = service.changes.subscribe();
    let mut sessions = service.execution.subscribe();
    let mut downloads = service.runners.subscribe();
    let mut sessions_were_busy = service.execution.busy();
    let mut jobs_were_busy = service.runners.busy();
    loop {
        tokio::select! {
            complete = read_frame(&mut reader, &mut frame) => {
                if !complete? { continue; }
                if frame.is_empty() { return Ok(()); }
                send(&mut output, respond(service, &frame).await).await?;
                frame.clear();
            }
            Some(()) = async { revisions.changed().await.ok() } => {
                send(&mut output, event("app.changed", json!({}))).await?;
            }
            Some(()) = async { sessions.changed().await.ok() } => {
                let busy = service.execution.busy();
                send(&mut output, event("sessions.changed", json!({"items": service.execution.list()}))).await?;
                if busy != sessions_were_busy || !busy { send(&mut output, event("app.changed", json!({}))).await?; }
                sessions_were_busy = busy;
            }
            Some(()) = async { downloads.changed().await.ok() } => {
                let busy = service.runners.busy();
                send(&mut output, event("jobs.changed", json!({"items": service.runners.jobs()}))).await?;
                if !busy && jobs_were_busy { send(&mut output, event("app.changed", json!({}))).await?; }
                jobs_were_busy = busy;
            }
        }
    }
}

struct UnlinkSocket(PathBuf);
impl Drop for UnlinkSocket {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

async fn serve(paths: Paths) -> Result<()> {
    let Some(_guard) = paths.lock()? else {
        return Ok(());
    };
    let path = paths.socket();
    match fs::symlink_metadata(&path) {
        Ok(metadata) if metadata.file_type().is_socket() => fs::remove_file(&path)?,
        Ok(_) => anyhow::bail!("The service socket path is occupied by a non-socket"),
        Err(err) if err.kind() == io::ErrorKind::NotFound => {}
        Err(err) => return Err(err.into()),
    }
    let service = Arc::new(Service::open(paths)?);
    let listener = UnixListener::bind(&path)?;
    let _unlink = UnlinkSocket(path.clone());
    fs::set_permissions(path, fs::Permissions::from_mode(0o600))?;
    let capacity = Arc::new(Semaphore::new(MAX_CLIENTS));
    // SAFETY: the effective uid is the Unix peer identity for this process.
    let uid = unsafe { libc::geteuid() };
    let mut idle_since = tokio::time::Instant::now();
    loop {
        if service.busy() || service.clients.load(Ordering::Acquire) != 0 {
            idle_since = tokio::time::Instant::now();
        }
        let check_after = if service.busy() || service.clients.load(Ordering::Acquire) != 0 {
            IDLE
        } else {
            IDLE.saturating_sub(idle_since.elapsed())
        };
        match tokio::time::timeout(check_after, listener.accept()).await {
            Err(_)
                if !service.busy()
                    && service.clients.load(Ordering::Acquire) == 0
                    && idle_since.elapsed() >= IDLE =>
            {
                break;
            }
            Err(_) => {}
            Ok(accepted) => {
                let (stream, _) = accepted?;
                if !stream.peer_cred().is_ok_and(|id| id.uid() == uid) {
                    continue;
                }
                let Ok(permit) = Arc::clone(&capacity).try_acquire_owned() else {
                    continue;
                };
                let state = Arc::clone(&service);
                state.clients.fetch_add(1, Ordering::Release);
                tokio::spawn(async move {
                    let _permit = permit;
                    let _ = connection(stream, &state).await;
                    state.clients.fetch_sub(1, Ordering::Release);
                });
            }
        }
    }
    Ok(())
}

fn request(paths: &Paths, method: &str, params: Option<String>) -> Result<()> {
    let params = params
        .as_deref()
        .map(serde_json::from_str)
        .transpose()?
        .unwrap_or_else(|| json!({}));
    runtime::start(paths)?;
    let mut stream = std::os::unix::net::UnixStream::connect(paths.socket())?;
    stream.set_read_timeout(Some(Duration::from_secs(120)))?;
    writeln!(
        stream,
        "{}",
        json!({"jsonrpc":"2.0", "id":1, "method":method, "params":params})
    )?;
    for line in io::BufReader::new(stream).lines() {
        let response: Value = serde_json::from_str(&line?)?;
        if response["id"] != 1 {
            continue;
        }
        if let Some(message) = response["error"]["message"].as_str() {
            anyhow::bail!("{message}");
        }
        println!("{}", response["result"]);
        return Ok(());
    }
    anyhow::bail!("X Games closed the connection before responding")
}

fn main() -> Result<()> {
    let mut args = env::args().skip(1);
    let command = args.next();
    match command.as_deref() {
        Some("--version" | "-V") => {
            println!("xgamesd {}", env!("CARGO_PKG_VERSION"));
            Ok(())
        }
        Some("start") => runtime::start(&Paths::from_env()?),
        Some("serve") => tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .worker_threads(2)
            .build()?
            .block_on(serve(Paths::from_env()?)),
        Some("call") => request(
            &Paths::from_env()?,
            &args.next().context("Supply a JSON-RPC method")?,
            args.next(),
        ),
        _ => {
            println!("xgamesd [start | serve | call METHOD [JSON] | --version]");
            Ok(())
        }
    }
}
