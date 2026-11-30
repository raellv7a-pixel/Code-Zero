// SPDX-License-Identifier: GPL-3.0-or-later

use crate::{runtime::Paths, steam};
use anyhow::{Context, Result, anyhow, bail, ensure};
use rusqlite::{Connection, OptionalExtension, Row, TransactionBehavior, named_params, params};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::{Map, Value, json};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::ffi::CString;
use std::fs::{self, File, Metadata, OpenOptions};
use std::io::{Cursor, Read, Seek, SeekFrom};
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::{
    ffi::OsStrExt,
    fs::{MetadataExt, OpenOptionsExt, PermissionsExt},
};
use std::path::{Component, Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, MutexGuard};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const SCHEMA: &str = r#"
    CREATE TABLE prefixes (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, path TEXT NOT NULL UNIQUE,
        runner TEXT NOT NULL DEFAULT '', managed INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE games (
        id INTEGER PRIMARY KEY, name TEXT NOT NULL, source TEXT NOT NULL DEFAULT 'manual',
        steam_id TEXT UNIQUE, platform TEXT NOT NULL DEFAULT 'unknown', method TEXT NOT NULL,
        executable TEXT NOT NULL DEFAULT '', workdir TEXT NOT NULL DEFAULT '',
        install_dir TEXT NOT NULL DEFAULT '', installed INTEGER NOT NULL DEFAULT 1,
        cover TEXT NOT NULL DEFAULT '', banner TEXT NOT NULL DEFAULT '',
        steam_cover TEXT NOT NULL DEFAULT '', steam_banner TEXT NOT NULL DEFAULT '',
        favorite INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, last_played INTEGER,
        play_seconds INTEGER NOT NULL DEFAULT 0, runner TEXT NOT NULL DEFAULT '',
        prefix_id INTEGER REFERENCES prefixes(id) ON DELETE SET NULL,
        args TEXT NOT NULL DEFAULT '[]', env TEXT NOT NULL DEFAULT '{}',
        pre_script TEXT NOT NULL DEFAULT '', post_script TEXT NOT NULL DEFAULT '',
        mangohud INTEGER NOT NULL DEFAULT 0, gamemode INTEGER NOT NULL DEFAULT 0,
        gamescope INTEGER NOT NULL DEFAULT 0, steam_root TEXT NOT NULL DEFAULT '',
        steam_client TEXT NOT NULL DEFAULT '', removed INTEGER NOT NULL DEFAULT 0,
        CHECK ((source = 'steam' AND steam_id IS NOT NULL AND method = 'steam') OR
               (source = 'manual' AND steam_id IS NULL AND method IN ('native','wine','umu')))
    );
    CREATE INDEX game_prefix ON games(prefix_id);
    CREATE INDEX game_runner ON games(runner) WHERE removed = 0;
    CREATE INDEX prefix_runner ON prefixes(runner);
    CREATE TABLE collections (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL COLLATE NOCASE UNIQUE
    );
    CREATE TABLE collection_games (
        collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
        game_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
        PRIMARY KEY (collection_id, game_id)
    );
    CREATE TABLE preferences (
        id INTEGER PRIMARY KEY CHECK (id = 1), document TEXT NOT NULL
    );
    CREATE TABLE sessions (
        id INTEGER PRIMARY KEY, game_id INTEGER NOT NULL REFERENCES games(id),
        started_at INTEGER NOT NULL, ended_at INTEGER, elapsed_seconds INTEGER NOT NULL DEFAULT 0,
        state TEXT NOT NULL DEFAULT 'starting', detail TEXT NOT NULL DEFAULT '',
        log_path TEXT NOT NULL, confirmed INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX sessions_game ON sessions(game_id, id DESC);
    PRAGMA user_version = 1;
"#;

const GAME_FIELDS: &str = "id,name,source,steam_id,platform,method,executable,workdir,install_dir,
    installed,COALESCE(NULLIF(cover,''),steam_cover),COALESCE(NULLIF(banner,''),steam_banner),
    favorite,created_at,last_played,play_seconds,runner,prefix_id,args,env,pre_script,post_script,
    mangohud,gamemode,gamescope,steam_root,steam_client";

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Game {
    pub id: i64,
    pub name: String,
    pub source: String,
    pub steam_id: Option<String>,
    pub platform: String,
    pub method: String,
    pub executable: String,
    pub workdir: String,
    pub install_dir: String,
    pub installed: bool,
    pub cover: String,
    pub banner: String,
    pub favorite: bool,
    pub created_at: i64,
    pub last_played: Option<i64>,
    pub play_seconds: i64,
    pub runner: String,
    pub prefix_id: Option<i64>,
    pub args: Vec<String>,
    pub env: BTreeMap<String, String>,
    pub pre_script: String,
    pub post_script: String,
    pub mangohud: bool,
    pub gamemode: bool,
    pub gamescope: bool,
    pub steam_root: String,
    pub steam_client: String,
}

impl Game {
    fn manual() -> Self {
        Self {
            id: 0,
            name: String::new(),
            source: "manual".into(),
            steam_id: None,
            platform: "unknown".into(),
            method: "native".into(),
            executable: String::new(),
            workdir: String::new(),
            install_dir: String::new(),
            installed: true,
            cover: String::new(),
            banner: String::new(),
            favorite: false,
            created_at: now(),
            last_played: None,
            play_seconds: 0,
            runner: String::new(),
            prefix_id: None,
            args: Vec::new(),
            env: BTreeMap::new(),
            pre_script: String::new(),
            post_script: String::new(),
            mangohud: false,
            gamemode: false,
            gamescope: false,
            steam_root: String::new(),
            steam_client: String::new(),
        }
    }
}

#[derive(Serialize)]
pub struct Prefix {
    pub id: i64,
    pub name: String,
    pub path: String,
    pub runner: String,
    pub managed: bool,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Collection {
    id: i64,
    name: String,
    game_ids: Vec<i64>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct SessionLog {
    id: i64,
    started_at: i64,
    ended_at: Option<i64>,
    elapsed_seconds: i64,
    state: String,
    detail: String,
    log_path: String,
    text: String,
}

pub struct Catalog {
    db: Mutex<Connection>,
    scan: Mutex<()>,
    art: PathBuf,
    images: PathBuf,
    state: PathBuf,
    default_prefix_dir: String,
}

impl Catalog {
    pub fn open(paths: &Paths) -> Result<Self> {
        let art = paths.data.join("art");
        fs::create_dir_all(&art).context("Could not create the artwork directory")?;
        ensure!(
            art.symlink_metadata()?.is_dir(),
            "Artwork directory is not a regular directory"
        );
        let default_prefix_dir = paths
            .data
            .join("prefixes")
            .into_os_string()
            .into_string()
            .map_err(|_| anyhow!("The prefix directory must use UTF-8"))?;
        let mut db = Connection::open(paths.data.join("catalog.sqlite3"))?;
        db.busy_timeout(Duration::from_secs(3))?;
        db.execute_batch("PRAGMA foreign_keys = ON; PRAGMA journal_mode = WAL;")?;
        let txn = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let version: i64 = txn.pragma_query_value(None, "user_version", |row| row.get(0))?;
        match version {
            0 => txn.execute_batch(SCHEMA)?,
            1 => (),
            _ => bail!("The catalog was created by a newer X Games version"),
        }
        txn.commit()?;
        db.execute_batch("CREATE TEMP TABLE scan_seen (steam_id TEXT PRIMARY KEY) WITHOUT ROWID;")?;
        Ok(Self {
            db: Mutex::new(db),
            scan: Mutex::new(()),
            art,
            images: paths.cache.join("images"),
            state: paths.state.clone(),
            default_prefix_dir,
        })
    }

    fn db(&self) -> Result<MutexGuard<'_, Connection>> {
        self.db
            .lock()
            .map_err(|_| anyhow!("The catalog is unavailable"))
    }

    pub fn game(&self, id: i64) -> Result<Game> {
        let mut game = read_game(&*self.db()?, id)?;
        mark_missing_manual(&mut game);
        self.resolve_game_art(&mut game);
        Ok(game)
    }

    pub fn settings(&self) -> Result<Value> {
        self.read_settings(&*self.db()?)
    }

    pub fn prefix(&self, id: i64) -> Result<Prefix> {
        read_prefix(&*self.db()?, id)
    }

    pub fn runner_users(&self, path: &str) -> Result<u64> {
        self.count_runner_users(&*self.db()?, path)
    }

    pub fn ensure_game_prefix(&self, game: i64, root: &Path, runner: &str) -> Result<Prefix> {
        let mut db = self.db()?;
        let txn = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let game = read_game(&txn, game)?;
        if let Some(prefix) = game.prefix_id {
            return read_prefix(&txn, prefix);
        }
        let path = root.join(format!("game-{}", game.id));
        let path = clean_path(
            path.to_str().context("The prefix path must use UTF-8")?,
            false,
        )?;
        ensure!(
            matches!(fs::symlink_metadata(&path), Err(error) if error.kind() == std::io::ErrorKind::NotFound),
            "The default game prefix path already exists or cannot be checked; choose an existing prefix or another directory"
        );
        let prefix = insert_prefix(&txn, &game.name, &path, &clean_path(runner, true)?, true)?;
        txn.execute(
            "UPDATE games SET prefix_id=?1 WHERE id=?2",
            params![prefix.id, game.id],
        )?;
        txn.commit()?;
        Ok(prefix)
    }

    pub fn register_prefix(&self, name: &str, path: &str, runner: &str) -> Result<Prefix> {
        insert_prefix(
            &*self.db()?,
            &valid_name(name)?,
            &clean_path(path, false)?,
            &clean_path(runner, true)?,
            true,
        )
    }

    pub fn remove_managed_prefix(
        &self,
        id: i64,
        remove: impl FnOnce(&Prefix) -> Result<()>,
    ) -> Result<()> {
        let mut db = self.db()?;
        let txn = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let prefix = read_prefix(&txn, id)?;
        ensure!(
            prefix.managed,
            "Only a managed prefix can be deleted from disk"
        );
        ensure!(
            count_prefix_users(&txn, id)? == 0,
            "The prefix is used by a game"
        );
        remove(&prefix)?;
        txn.execute("DELETE FROM prefixes WHERE id=?1", [id])?;
        txn.commit()?;
        Ok(())
    }

    pub fn with_unused_runner(
        &self,
        path: &str,
        remove: impl FnOnce() -> Result<()>,
    ) -> Result<()> {
        let db = self.db()?;
        ensure!(
            self.count_runner_users(&db, path)? == 0,
            "The runner is used by a game, a prefix, or the default runner preference"
        );
        remove()
    }

    pub fn begin_session(&self, game: i64, started: i64, log: &str) -> Result<i64> {
        let log = clean_path(log, false)?;
        let relative = Path::new(&log).strip_prefix(&self.state).ok();
        ensure!(
            relative.is_some_and(|path| !path.as_os_str().is_empty()),
            "Session logs must be stored in app state"
        );
        let db = self.db()?;
        let session = db
            .query_row(
                "INSERT INTO sessions(game_id,started_at,log_path) SELECT id,?2,?3 FROM games
             WHERE id=?1 AND removed=0 RETURNING id",
                params![game, started, log],
                |row| row.get(0),
            )
            .optional()?;
        session.context("Game not found")
    }

    pub fn confirm_session(&self, session: i64) -> Result<()> {
        let mut db = self.db()?;
        let txn = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let (game, started, confirmed, elapsed): (i64, i64, bool, i64) = txn
            .query_row(
                "SELECT game_id,started_at,confirmed,elapsed_seconds FROM sessions WHERE id=?1",
                [session],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?)),
            )
            .optional()?
            .context("Session not found")?;
        if !confirmed {
            txn.execute("UPDATE sessions SET confirmed=1 WHERE id=?1", [session])?;
            txn.execute(
                "UPDATE games SET last_played=MAX(COALESCE(last_played,?2),?2),
                play_seconds=play_seconds+?3 WHERE id=?1",
                params![game, started, elapsed],
            )?;
        }
        txn.commit()?;
        Ok(())
    }

    pub fn finish_session(
        &self,
        session: i64,
        ended: i64,
        elapsed: i64,
        state: &str,
        detail: &str,
    ) -> Result<()> {
        ensure!(
            !state.is_empty() && state.len() <= 64 && !state.chars().any(char::is_control),
            "Invalid session state"
        );
        let detail: String = detail
            .chars()
            .take(1024)
            .map(|c| if c.is_control() { ' ' } else { c })
            .collect();
        let elapsed = elapsed.max(0);
        let mut db = self.db()?;
        let txn = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let (game, finished, confirmed): (i64, Option<i64>, bool) = txn
            .query_row(
                "SELECT game_id,ended_at,confirmed FROM sessions WHERE id=?1",
                [session],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
            )
            .optional()?
            .context("Session not found")?;
        if finished.is_none() {
            txn.execute("UPDATE sessions SET ended_at=MAX(?2,started_at),elapsed_seconds=?3,state=?4,detail=?5
                WHERE id=?1", params![session, ended, elapsed, state, detail])?;
            if confirmed {
                txn.execute(
                    "UPDATE games SET play_seconds=play_seconds+?2 WHERE id=?1",
                    params![game, elapsed],
                )?;
            }
        }
        txn.commit()?;
        Ok(())
    }

    pub fn dispatch(&self, method: &str, params: &Value) -> Result<Value> {
        match method {
            "library.list" => self.list_games(),
            "library.scan" => self.scan_library(params),
            "library.removed" => self.removed_games(),
            "game.save" => self.save_game(object(&params["game"], "game")?),
            "game.remove" => self.remove_game(required_id(params, "id")?),
            "game.restore" => self.restore_game(&params["steamId"]),
            "game.favorite" => self.set_favorite(
                required_id(params, "id")?,
                bool_value(&params["favorite"], "favorite")?,
            ),
            "game.logs" => self.logs(required_id(params, "id")?),
            "collections.list" => Ok(serde_json::to_value(list_collections(&*self.db()?, None)?)?),
            "collections.save" => self.save_collection(params),
            "collections.remove" => self.remove_collection(required_id(params, "id")?),
            "collections.membership" => self.membership(params),
            "prefix.list" => self.list_prefixes(),
            "prefix.save" => self.save_prefix(params),
            "prefix.remove" => {
                let id = required_id(params, "id")?;
                let db = self.db()?;
                ensure!(
                    count_prefix_users(&db, id)? == 0,
                    "The prefix is used by a game"
                );
                ensure!(
                    db.execute("DELETE FROM prefixes WHERE id=?1", [id])? == 1,
                    "Prefix not found"
                );
                Ok(json!({"id": id}))
            }
            "settings.get" => self.settings(),
            "settings.patch" => self.patch_settings(object(&params["settings"], "settings")?),
            _ => bail!("Unknown catalog method"),
        }
    }

    fn list_games(&self) -> Result<Value> {
        let mut games = {
            let db = self.db()?;
            let mut stmt = db.prepare(&format!(
                "SELECT {GAME_FIELDS} FROM games WHERE removed=0 ORDER BY name COLLATE NOCASE,id"
            ))?;
            let games = stmt
                .query_map([], game_row)?
                .collect::<rusqlite::Result<Vec<_>>>()?;
            games
        };
        for game in &mut games {
            mark_missing_manual(game);
            self.resolve_game_art(game);
        }
        Ok(serde_json::to_value(games)?)
    }

    fn scan_library(&self, params: &Value) -> Result<Value> {
        let _scan = self
            .scan
            .lock()
            .map_err(|_| anyhow!("The Steam scanner is unavailable"))?;
        let extra = params
            .get("dirs")
            .map(|value| paths_value(value, "dirs"))
            .transpose()?
            .unwrap_or_default();
        let mut dirs: Vec<String> = serde_json::from_value(self.settings()?["steamDirs"].clone())?;
        for dir in extra {
            if !dirs.contains(&dir) {
                dirs.push(dir);
            }
        }
        self.import(steam::discover(&dirs))
    }

    fn import(&self, discovery: steam::Discovery) -> Result<Value> {
        let discovered = discovery.games.len();
        let mut db = self.db()?;
        let txn = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
        txn.execute("DELETE FROM scan_seen", [])?;
        let mut imported = 0;
        let mut updated = 0;
        let mut suppressed = 0;
        let created = now();
        {
            let mut seen = txn.prepare("INSERT INTO scan_seen(steam_id) VALUES (?1)")?;
            let mut existing = txn.prepare("SELECT removed FROM games WHERE steam_id=?1")?;
            let mut add = txn.prepare(
                "INSERT INTO games(name,source,steam_id,method,install_dir,installed,
                steam_cover,steam_banner,created_at,steam_root,steam_client)
                VALUES (?1,'steam',?2,'steam',?3,?4,COALESCE(?5,''),COALESCE(?6,''),?7,?8,?9)",
            )?;
            let mut update = txn.prepare("UPDATE games SET name=?1,install_dir=?3,installed=?4,
                steam_cover=COALESCE(?5,steam_cover),steam_banner=COALESCE(?6,steam_banner),steam_root=?7,steam_client=?8
                WHERE steam_id=?2 AND (name IS NOT ?1 OR install_dir IS NOT ?3 OR installed IS NOT ?4 OR
                    steam_cover IS NOT COALESCE(?5,steam_cover) OR steam_banner IS NOT COALESCE(?6,steam_banner)
                    OR steam_root IS NOT ?7 OR steam_client IS NOT ?8)")?;
            for game in discovery.games {
                let cover = game.cover.as_deref().and_then(Path::to_str);
                let banner = game.banner.as_deref().and_then(Path::to_str);
                match existing
                    .query_row([&game.id], |row| row.get::<_, bool>(0))
                    .optional()?
                {
                    Some(true) => {
                        suppressed += 1;
                    }
                    Some(false) => {
                        seen.execute([&game.id])?;
                        updated += update.execute(params![
                            game.name,
                            game.id,
                            game.install_dir,
                            game.installed,
                            cover,
                            banner,
                            game.root,
                            game.client
                        ])?;
                    }
                    None => {
                        seen.execute([&game.id])?;
                        imported += add.execute(params![
                            game.name,
                            game.id,
                            game.install_dir,
                            game.installed,
                            cover,
                            banner,
                            created,
                            game.root,
                            game.client
                        ])?;
                    }
                }
            }
        }
        txn.execute(
            "UPDATE games SET installed=0 WHERE source='steam' AND removed=0 AND installed=1
            AND NOT EXISTS (SELECT 1 FROM scan_seen WHERE scan_seen.steam_id=games.steam_id)",
            [],
        )?;
        let offline: u64 = txn.query_row(
            "SELECT COUNT(*) FROM games WHERE source='steam' AND removed=0 AND installed=0",
            [],
            |row| row.get(0),
        )?;
        txn.commit()?;
        Ok(
            json!({"discovered":discovered,"imported":imported,"updated":updated,
            "offline":offline,"skipped":discovery.skipped,"suppressed":suppressed}),
        )
    }

    fn save_game(&self, patch: &Map<String, Value>) -> Result<Value> {
        let id = optional_id(patch.get("id"), "id")?;
        let db = self.db()?;
        let mut game = match id {
            Some(id) => read_game(&db, id)?,
            None => Game::manual(),
        };
        if id.is_none() {
            ensure!(
                text_field(patch, "source")?.is_none_or(|source| source == "manual"),
                "Steam games must be imported from a Steam library"
            );
        }
        if game.source == "manual" {
            if let Some(name) = text_field(patch, "name")? {
                game.name = valid_name(name)?;
            }
            ensure!(!game.name.is_empty(), "Enter a game name");
            if let Some(platform) = text_field(patch, "platform")? {
                game.platform =
                    enum_value(platform, "platform", &["linux", "windows", "unknown"])?.into();
            }
            if let Some(method) = text_field(patch, "method")? {
                game.method =
                    enum_value(method, "launch method", &["native", "wine", "umu"])?.into();
            }
            if let Some(path) = text_field(patch, "executable")? {
                game.executable = clean_path(path, false)?;
            }
            ensure!(!game.executable.is_empty(), "Choose a game executable");
            patch_path(patch, "installDir", &mut game.install_dir)?;
            patch_bool(patch, "installed", &mut game.installed)?;
            patch_path(patch, "runner", &mut game.runner)?;
            patch_bool(patch, "mangohud", &mut game.mangohud)?;
            patch_bool(patch, "gamemode", &mut game.gamemode)?;
            patch_bool(patch, "gamescope", &mut game.gamescope)?;
            if let Some(value) = patch.get("prefixId") {
                game.prefix_id = optional_id(Some(value), "prefixId")?;
                if let Some(prefix) = game.prefix_id {
                    read_prefix(&db, prefix)?;
                }
            }
            if let Some(args) = patch.get("args") {
                game.args = arguments(args)?;
            }
            if let Some(env) = patch.get("env") {
                game.env = environment(env)?;
            }
        }
        patch_path(patch, "workdir", &mut game.workdir)?;
        patch_path(patch, "preScript", &mut game.pre_script)?;
        patch_path(patch, "postScript", &mut game.post_script)?;
        if game.source == "manual"
            && (id.is_none() || patch.contains_key("executable") || patch.contains_key("method"))
        {
            ensure!(
                is_game_file(&game),
                "The selected file is missing or does not have the required permissions"
            );
        }
        if patch.contains_key("workdir") && !game.workdir.is_empty() {
            ensure!(
                Path::new(&game.workdir).is_dir(),
                "The working directory is missing or is not an absolute directory"
            );
        }
        for (key, script, message) in [
            (
                "preScript",
                &game.pre_script,
                "Pre-launch script must be an executable absolute file",
            ),
            (
                "postScript",
                &game.post_script,
                "Post-exit script must be an executable absolute file",
            ),
        ] {
            if patch.contains_key(key) && !script.is_empty() {
                ensure!(
                    is_file_with_permissions(Path::new(script), true),
                    "{message}"
                );
            }
        }
        patch_bool(patch, "favorite", &mut game.favorite)?;
        let steam = game.source == "steam";
        let cover = self.patch_art(patch, "cover", &game.cover, steam, true)?;
        let banner = self.patch_art(patch, "banner", &game.banner, steam, false)?;
        let args = serde_json::to_string(&game.args)?;
        let env = serde_json::to_string(&game.env)?;
        let id: i64 = db.query_row(r#"
            INSERT INTO games(id,name,source,steam_id,platform,method,executable,workdir,install_dir,installed,
                cover,banner,favorite,created_at,runner,prefix_id,args,env,pre_script,post_script,mangohud,gamemode,gamescope)
            VALUES (:id,:name,:source,:steam_id,:platform,:method,:executable,:workdir,:install_dir,:installed,
                COALESCE(:cover,''),COALESCE(:banner,''),:favorite,:created_at,:runner,:prefix_id,:args,:env,
                :pre_script,:post_script,:mangohud,:gamemode,:gamescope)
            ON CONFLICT(id) DO UPDATE SET name=:name,platform=:platform,
                executable=:executable,workdir=:workdir,method=:method,install_dir=:install_dir,installed=:installed,
                cover=COALESCE(:cover,games.cover),banner=COALESCE(:banner,games.banner),favorite=:favorite,
                runner=:runner,prefix_id=:prefix_id,args=:args,env=:env,pre_script=:pre_script,post_script=:post_script,
                mangohud=:mangohud,gamemode=:gamemode,gamescope=:gamescope
            RETURNING id
        "#, named_params! {
            ":id": id, ":name": game.name, ":source": game.source, ":steam_id": game.steam_id,
            ":platform": game.platform, ":method": game.method,
            ":executable": game.executable, ":workdir": game.workdir, ":install_dir": game.install_dir,
            ":installed": game.installed, ":cover": cover, ":banner": banner, ":favorite": game.favorite,
            ":created_at": game.created_at, ":runner": game.runner, ":prefix_id": game.prefix_id, ":args": args,
            ":env": env, ":pre_script": game.pre_script, ":post_script": game.post_script,
            ":mangohud": game.mangohud, ":gamemode": game.gamemode, ":gamescope": game.gamescope
        }, |row| row.get(0))?;
        let mut game = read_game(&db, id)?;
        drop(db);
        self.resolve_game_art(&mut game);
        Ok(serde_json::to_value(game)?)
    }

    fn remove_game(&self, id: i64) -> Result<Value> {
        // Keep IDs, history and metadata for active sessions and explicit Steam restoration.
        let db = self.db()?;
        ensure!(
            db.execute("UPDATE games SET removed=1 WHERE id=?1 AND removed=0", [id])? == 1,
            "Game not found"
        );
        Ok(json!({"id":id}))
    }

    fn removed_games(&self) -> Result<Value> {
        let db = self.db()?;
        let mut stmt = db.prepare("SELECT steam_id,name FROM games WHERE source='steam' AND removed=1 ORDER BY name COLLATE NOCASE,id")?;
        let games = stmt
            .query_map([], |row| {
                Ok(json!({"steamId":row.get::<_,String>(0)?,"name":row.get::<_,String>(1)?}))
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(Value::Array(games))
    }

    fn restore_game(&self, steam_id: &Value) -> Result<Value> {
        let steam_id = steam_id
            .as_str()
            .and_then(steam::app_id)
            .context("Invalid Steam app ID")?
            .to_string();
        let mut db = self.db()?;
        let txn = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let (id, install_dir): (i64, String) = txn
            .query_row(
                "SELECT id,install_dir FROM games WHERE steam_id=?1 AND removed=1",
                [&steam_id],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .optional()?
            .context("Removed Steam game not found")?;
        txn.execute(
            "UPDATE games SET removed=0,installed=installed AND ?2 WHERE id=?1",
            params![id, Path::new(&install_dir).is_dir()],
        )?;
        let mut game = read_game(&txn, id)?;
        txn.commit()?;
        drop(db);
        self.resolve_game_art(&mut game);
        Ok(serde_json::to_value(game)?)
    }

    fn set_favorite(&self, id: i64, favorite: bool) -> Result<Value> {
        let db = self.db()?;
        ensure!(
            db.execute(
                "UPDATE games SET favorite=?2 WHERE id=?1 AND removed=0",
                params![id, favorite]
            )? == 1,
            "Game not found"
        );
        let mut game = read_game(&db, id)?;
        drop(db);
        self.resolve_game_art(&mut game);
        Ok(serde_json::to_value(game)?)
    }

    fn save_collection(&self, params: &Value) -> Result<Value> {
        let id = optional_id(params.get("id"), "id")?;
        let name = valid_name(params["name"].as_str().context("Enter a collection name")?)?;
        let db = self.db()?;
        let existing = db
            .query_row("SELECT id FROM collections WHERE name=?1", [&name], |row| {
                row.get::<_, i64>(0)
            })
            .optional()?;
        ensure!(
            existing.is_none() || existing == id,
            "A collection with that name already exists"
        );
        let id = match id {
            None => db.query_row(
                "INSERT INTO collections(name) VALUES (?1) RETURNING id",
                [&name],
                |row| row.get(0),
            )?,
            Some(id) => {
                ensure!(
                    db.execute(
                        "UPDATE collections SET name=?2 WHERE id=?1",
                        params![id, name]
                    )? == 1,
                    "Collection not found"
                );
                id
            }
        };
        Ok(serde_json::to_value(
            list_collections(&db, Some(id))?
                .pop()
                .context("Collection not found")?,
        )?)
    }

    fn remove_collection(&self, id: i64) -> Result<Value> {
        let db = self.db()?;
        ensure!(
            db.execute("DELETE FROM collections WHERE id=?1", [id])? == 1,
            "Collection not found"
        );
        Ok(json!({"id":id}))
    }

    fn membership(&self, params: &Value) -> Result<Value> {
        let id = required_id(params, "id")?;
        let game = required_id(params, "gameId")?;
        let member = bool_value(&params["member"], "member")?;
        let db = self.db()?;
        let exists: bool = db.query_row(
            "SELECT EXISTS(SELECT 1 FROM games WHERE id=?1 AND removed=0)",
            [game],
            |row| row.get(0),
        )?;
        ensure!(exists, "Game not found");
        let exists: bool = db.query_row(
            "SELECT EXISTS(SELECT 1 FROM collections WHERE id=?1)",
            [id],
            |row| row.get(0),
        )?;
        ensure!(exists, "Collection not found");
        if member {
            db.execute("INSERT INTO collection_games(collection_id,game_id) VALUES (?1,?2) ON CONFLICT DO NOTHING", params![id, game])?;
        } else {
            db.execute(
                "DELETE FROM collection_games WHERE collection_id=?1 AND game_id=?2",
                params![id, game],
            )?;
        }
        Ok(serde_json::to_value(
            list_collections(&db, Some(id))?
                .pop()
                .context("Collection not found")?,
        )?)
    }

    fn list_prefixes(&self) -> Result<Value> {
        let db = self.db()?;
        let mut stmt = db.prepare(
            "SELECT id,name,path,runner,managed FROM prefixes ORDER BY name COLLATE NOCASE,id",
        )?;
        let prefixes = stmt
            .query_map([], prefix_row)?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(serde_json::to_value(prefixes)?)
    }

    fn save_prefix(&self, params: &Value) -> Result<Value> {
        let patch = object(params, "prefix")?;
        let id = optional_id(patch.get("id"), "id")?;
        let db = self.db()?;
        let mut prefix = match id {
            Some(id) => read_prefix(&db, id)?,
            None => Prefix {
                id: 0,
                name: String::new(),
                path: String::new(),
                runner: String::new(),
                managed: false,
            },
        };
        if let Some(managed) = patch.get("managed") {
            ensure!(
                !bool_value(managed, "managed")? || prefix.managed,
                "Use the managed prefix creation action"
            );
        }
        if let Some(name) = text_field(patch, "name")? {
            prefix.name = valid_name(name)?;
        }
        ensure!(!prefix.name.is_empty(), "Enter a prefix name");
        if let Some(path) = text_field(patch, "path")? {
            let path = clean_path(path, false)?;
            ensure!(
                !prefix.managed || prefix.path == path,
                "A managed prefix path cannot be changed"
            );
            prefix.path = path;
        }
        ensure!(!prefix.path.is_empty(), "Choose a prefix directory");
        patch_path(patch, "runner", &mut prefix.runner)?;
        if let Some(id) = id {
            ensure!(
                prefix_path_available(&db, &prefix.path, Some(id))?,
                "That prefix directory is already registered"
            );
            db.execute(
                "UPDATE prefixes SET name=?2,path=?3,runner=?4 WHERE id=?1",
                params![id, prefix.name, prefix.path, prefix.runner],
            )?;
        } else {
            prefix = insert_prefix(&db, &prefix.name, &prefix.path, &prefix.runner, false)?;
        }
        Ok(serde_json::to_value(prefix)?)
    }

    fn read_settings(&self, db: &Connection) -> Result<Value> {
        let saved = db
            .query_row("SELECT document FROM preferences WHERE id=1", [], |row| {
                row.get::<_, String>(0)
            })
            .optional()?;
        let mut settings = json!({
            "initialPage":"overview","view":"grid","sort":"name","startMaximized":false,
            "collapsedRail":false,"coverSize":166,"steamDirs":[],"autoImport":true,
            "runnerDirs":[],"prefixDir":self.default_prefix_dir,"defaultRunner":""
        });
        if let Some(saved) = saved {
            let saved: Map<String, Value> = serde_json::from_str(&saved)?;
            if let Some(doc) = settings.as_object_mut() {
                doc.extend(saved);
            }
        }
        Ok(settings)
    }

    fn patch_settings(&self, patch: &Map<String, Value>) -> Result<Value> {
        let db = self.db()?;
        let mut settings = self.read_settings(&db)?;
        for (name, value) in patch {
            settings[name] = match name.as_str() {
                "initialPage" => json!(enum_value(
                    value.as_str().context("Invalid initial page")?,
                    "initial page",
                    &["overview", "library", "favorites", "collections"]
                )?),
                "view" => json!(enum_value(
                    value.as_str().context("Invalid view")?,
                    "view",
                    &["grid", "list"]
                )?),
                "sort" => json!(enum_value(
                    value.as_str().context("Invalid sort")?,
                    "sort",
                    &["name", "recent", "added", "playtime"]
                )?),
                "coverSize" => {
                    let size = value
                        .as_u64()
                        .filter(|n| (132..=240).contains(n))
                        .context("Cover size must be between 132 and 240")?;
                    json!(size)
                }
                "startMaximized" | "collapsedRail" | "autoImport" => {
                    json!(bool_value(value, name)?)
                }
                "steamDirs" | "runnerDirs" => json!(paths_value(value, name)?),
                "prefixDir" => {
                    let directory =
                        clean_path(value.as_str().context("Invalid prefix directory")?, false)?;
                    ensure!(directory != "/", "Choose a dedicated prefix directory");
                    json!(directory)
                }
                "defaultRunner" => json!(clean_path(
                    value.as_str().context("Invalid default runner")?,
                    true
                )?),
                _ => bail!("Unknown preference"),
            };
        }
        db.execute("INSERT INTO preferences(id,document) VALUES (1,?1) ON CONFLICT(id) DO UPDATE SET document=excluded.document",
            [serde_json::to_string(&settings)?])?;
        Ok(settings)
    }

    fn count_runner_users(&self, db: &Connection, path: &str) -> Result<u64> {
        let path = clean_path(path, false)?;
        let target = fs::canonicalize(&path).ok();
        let matches = |reference: &str| {
            reference == path
                || (!reference.is_empty()
                    && target.as_ref().is_some_and(|target| {
                        fs::canonicalize(reference).is_ok_and(|path| path == *target)
                    }))
        };
        let mut stmt = db.prepare(
            "SELECT runner,COUNT(*) FROM (
            SELECT runner FROM games WHERE removed=0 AND runner <> ''
            UNION ALL SELECT runner FROM prefixes WHERE runner <> ''
        ) GROUP BY runner",
        )?;
        let mut rows = stmt.query([])?;
        let settings = self.read_settings(db)?;
        let mut count = u64::from(settings["defaultRunner"].as_str().is_some_and(matches));
        while let Some(row) = rows.next()? {
            if matches(
                row.get_ref(0)?
                    .as_str()
                    .map_err(|_| anyhow!("Invalid runner record"))?,
            ) {
                count += row.get::<_, u64>(1)?;
            }
        }
        Ok(count)
    }

    fn logs(&self, id: i64) -> Result<Value> {
        let mut logs = {
            let db = self.db()?;
            let exists: bool = db.query_row(
                "SELECT EXISTS(SELECT 1 FROM games WHERE id=?1 AND removed=0)",
                [id],
                |row| row.get(0),
            )?;
            ensure!(exists, "Game not found");
            let mut stmt = db.prepare(
                "SELECT id,started_at,ended_at,elapsed_seconds,state,detail,log_path
                FROM sessions WHERE game_id=?1 ORDER BY id DESC LIMIT 20",
            )?;
            let logs = stmt
                .query_map([id], |row| {
                    Ok(SessionLog {
                        id: row.get(0)?,
                        started_at: row.get(1)?,
                        ended_at: row.get(2)?,
                        elapsed_seconds: row.get(3)?,
                        state: row.get(4)?,
                        detail: row.get(5)?,
                        log_path: row.get(6)?,
                        text: String::new(),
                    })
                })?
                .collect::<rusqlite::Result<Vec<_>>>()?;
            logs
        };
        for log in &mut logs {
            if let Ok(relative) = Path::new(&log.log_path).strip_prefix(&self.state) {
                log.text = read_log_tail(&self.state, relative).unwrap_or_default();
            }
        }
        Ok(serde_json::to_value(logs)?)
    }

    fn patch_art(
        &self,
        patch: &Map<String, Value>,
        key: &str,
        current: &str,
        steam: bool,
        cover: bool,
    ) -> Result<Option<String>> {
        let Some(path) = text_field(patch, key)? else {
            return Ok(None);
        };
        if path == current
            || (steam
                && self
                    .steam_image(current, cover)
                    .is_some_and(|cached| cached == Path::new(path)))
        {
            return Ok(None);
        }
        if path.is_empty() {
            return Ok(Some(String::new()));
        }
        let path = clean_path(path, false)?;
        self.thumbnail(Path::new(&path), cover)
            .map(Some)
            .context("Choose a readable JPEG, PNG, or WebP image within the artwork size limit")
    }

    fn resolve_game_art(&self, game: &mut Game) {
        if game.source == "steam" {
            self.resolve_steam_art(&mut game.cover, true);
            self.resolve_steam_art(&mut game.banner, false);
        }
    }

    fn steam_image(&self, source: &str, cover: bool) -> Option<PathBuf> {
        if source.is_empty() || Path::new(source).starts_with(&self.art) {
            return None;
        }
        Some(self.images.join(format!(
            "{}-{:x}.png",
            art_kind(cover),
            Sha256::digest(source.as_bytes())
        )))
    }

    fn resolve_steam_art(&self, source: &mut String, cover: bool) {
        let Some(destination) = self.steam_image(source, cover) else {
            return;
        };
        let cached = destination
            .symlink_metadata()
            .ok()
            .filter(Metadata::is_file);
        let usable = match open_art(Path::new(source)) {
            Ok((file, metadata)) => {
                cached.as_ref().is_some_and(|cached| {
                    (cached.ctime(), cached.ctime_nsec())
                        >= (metadata.ctime(), metadata.ctime_nsec())
                }) || write_thumbnail(file, &metadata, &destination, cover).is_ok()
                    || cached.is_some()
            }
            Err(_) => cached.is_some(),
        };
        if usable {
            if let Ok(path) = destination.into_os_string().into_string() {
                *source = path;
            }
        }
    }

    fn thumbnail(&self, path: &Path, cover: bool) -> Result<String> {
        let (file, metadata) = open_art(path)?;
        let mut stamp = Sha256::new();
        for field in [
            metadata.dev(),
            metadata.ino(),
            metadata.len(),
            metadata.mtime() as u64,
            metadata.mtime_nsec() as u64,
            metadata.ctime() as u64,
            metadata.ctime_nsec() as u64,
        ] {
            stamp.update(field.to_le_bytes());
        }
        let destination = self
            .art
            .join(format!("{}-{:x}.png", art_kind(cover), stamp.finalize()));
        if !destination
            .symlink_metadata()
            .is_ok_and(|meta| meta.is_file())
        {
            write_thumbnail(file, &metadata, &destination, cover)?;
        }
        destination
            .into_os_string()
            .into_string()
            .map_err(|_| anyhow!("The artwork directory must use UTF-8"))
    }
}

const MAX_ART_BYTES: u64 = 32 * 1024 * 1024;

fn art_kind(cover: bool) -> &'static str {
    if cover { "cover" } else { "banner" }
}

fn open_art(path: &Path) -> Result<(File, Metadata)> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK)
        .open(path)?;
    let metadata = file.metadata()?;
    ensure!(
        metadata.is_file() && metadata.len() <= MAX_ART_BYTES,
        "Invalid artwork file"
    );
    Ok((file, metadata))
}

fn write_thumbnail(file: File, metadata: &Metadata, destination: &Path, cover: bool) -> Result<()> {
    use image::{ImageFormat, ImageReader};

    const MAX_PIXELS: u64 = 16_000_000;
    static TEMP_COUNTER: AtomicU64 = AtomicU64::new(0);

    let mut bytes = Vec::with_capacity(metadata.len() as usize);
    file.take(MAX_ART_BYTES + 1).read_to_end(&mut bytes)?;
    ensure!(
        bytes.len() as u64 <= MAX_ART_BYTES,
        "Artwork file is too large"
    );
    let format = image::guess_format(&bytes)?;
    ensure!(
        matches!(
            format,
            ImageFormat::Jpeg | ImageFormat::Png | ImageFormat::WebP
        ),
        "Unsupported artwork format"
    );
    let reader = || {
        let mut reader = ImageReader::with_format(Cursor::new(&bytes), format);
        let mut limits = image::Limits::default();
        limits.max_image_width = Some(8192);
        limits.max_image_height = Some(8192);
        limits.max_alloc = Some(128 * 1024 * 1024);
        reader.limits(limits);
        reader
    };
    let (width, height) = reader().into_dimensions()?;
    ensure!(
        u64::from(width) * u64::from(height) <= MAX_PIXELS,
        "Artwork dimensions are too large"
    );
    let mut image = reader().decode()?;
    let (max_width, max_height) = if cover { (480, 720) } else { (960, 540) };
    if width > max_width || height > max_height {
        image = image.thumbnail(max_width, max_height);
    }
    let dir = destination
        .parent()
        .context("Invalid artwork destination")?;
    fs::create_dir_all(dir)?;
    ensure!(
        dir.symlink_metadata()?.is_dir(),
        "Artwork directory is not a regular directory"
    );
    let temp = dir.join(format!(
        ".art-{}-{}",
        std::process::id(),
        TEMP_COUNTER.fetch_add(1, Ordering::Relaxed)
    ));
    let file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&temp)?;
    let result = (|| -> Result<()> {
        image.write_to(&mut std::io::BufWriter::new(file), ImageFormat::Png)?;
        fs::rename(&temp, destination)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temp);
    }
    result
}

fn read_log_tail(state: &Path, relative: &Path) -> std::io::Result<String> {
    // Walk from the state directory by descriptor: neither the log nor an inner
    // directory can be swapped for a symlink to read a file outside app state.
    let mut current = File::open(state)?;
    let mut parts = relative.components().peekable();
    while let Some(part) = parts.next() {
        let Component::Normal(part) = part else {
            return Err(std::io::ErrorKind::InvalidInput.into());
        };
        let part = CString::new(part.as_bytes())?;
        let flags = libc::O_RDONLY
            | libc::O_CLOEXEC
            | libc::O_NOFOLLOW
            | libc::O_NONBLOCK
            | if parts.peek().is_some() {
                libc::O_DIRECTORY
            } else {
                0
            };
        // The parent descriptor and NUL-terminated name are live for this call.
        let fd = unsafe { libc::openat(current.as_raw_fd(), part.as_ptr(), flags) };
        if fd == -1 {
            return Err(std::io::Error::last_os_error());
        }
        // openat returned a new owned descriptor.
        current = unsafe { File::from_raw_fd(fd) };
    }
    let metadata = current.metadata()?;
    if !metadata.is_file() {
        return Err(std::io::ErrorKind::InvalidInput.into());
    }
    const LIMIT: u64 = 16 * 1024;
    current.seek(SeekFrom::Start(metadata.len().saturating_sub(LIMIT)))?;
    let mut bytes = Vec::new();
    current.take(LIMIT).read_to_end(&mut bytes)?;
    Ok(String::from_utf8_lossy(&bytes).into_owned())
}

fn is_file_with_permissions(path: &Path, execute: bool) -> bool {
    path.metadata().is_ok_and(|m| {
        m.is_file() && m.permissions().mode() & if execute { 0o111 } else { 0o444 } != 0
    })
}

fn is_game_file(game: &Game) -> bool {
    is_file_with_permissions(Path::new(&game.executable), game.method == "native")
}

fn mark_missing_manual(game: &mut Game) {
    if game.source == "manual" && game.installed {
        game.installed = is_game_file(game);
    }
}

fn read_game(db: &Connection, id: i64) -> Result<Game> {
    Ok(db
        .query_row(
            &format!("SELECT {GAME_FIELDS} FROM games WHERE id=?1 AND removed=0"),
            [id],
            game_row,
        )
        .optional()?
        .context("Game not found")?)
}

fn game_row(row: &Row<'_>) -> rusqlite::Result<Game> {
    Ok(Game {
        id: row.get(0)?,
        name: row.get(1)?,
        source: row.get(2)?,
        steam_id: row.get(3)?,
        platform: row.get(4)?,
        method: row.get(5)?,
        executable: row.get(6)?,
        workdir: row.get(7)?,
        install_dir: row.get(8)?,
        installed: row.get(9)?,
        cover: row.get(10)?,
        banner: row.get(11)?,
        favorite: row.get(12)?,
        created_at: row.get(13)?,
        last_played: row.get(14)?,
        play_seconds: row.get(15)?,
        runner: row.get(16)?,
        prefix_id: row.get(17)?,
        args: json_column(row, 18)?,
        env: json_column(row, 19)?,
        pre_script: row.get(20)?,
        post_script: row.get(21)?,
        mangohud: row.get(22)?,
        gamemode: row.get(23)?,
        gamescope: row.get(24)?,
        steam_root: row.get(25)?,
        steam_client: row.get(26)?,
    })
}

fn json_column<T: DeserializeOwned>(row: &Row<'_>, index: usize) -> rusqlite::Result<T> {
    let value = row.get_ref(index)?.as_str().map_err(|error| {
        rusqlite::Error::FromSqlConversionFailure(
            index,
            rusqlite::types::Type::Text,
            Box::new(error),
        )
    })?;
    serde_json::from_str(value).map_err(|error| {
        rusqlite::Error::FromSqlConversionFailure(
            index,
            rusqlite::types::Type::Text,
            Box::new(error),
        )
    })
}

fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |time| time.as_secs() as i64)
}

fn prefix_row(row: &Row<'_>) -> rusqlite::Result<Prefix> {
    Ok(Prefix {
        id: row.get(0)?,
        name: row.get(1)?,
        path: row.get(2)?,
        runner: row.get(3)?,
        managed: row.get(4)?,
    })
}

fn read_prefix(db: &Connection, id: i64) -> Result<Prefix> {
    Ok(db
        .query_row(
            "SELECT id,name,path,runner,managed FROM prefixes WHERE id=?1",
            [id],
            prefix_row,
        )
        .optional()?
        .context("Prefix not found")?)
}

fn prefix_path_available(db: &Connection, path: &str, id: Option<i64>) -> Result<bool> {
    Ok(db.query_row(
        "SELECT NOT EXISTS(SELECT 1 FROM prefixes WHERE path=?1 AND id IS NOT ?2)",
        params![path, id],
        |row| row.get(0),
    )?)
}

fn insert_prefix(
    db: &Connection,
    name: &str,
    path: &str,
    runner: &str,
    managed: bool,
) -> Result<Prefix> {
    ensure!(
        prefix_path_available(db, path, None)?,
        "That prefix directory is already registered"
    );
    Ok(db.query_row(
        "INSERT INTO prefixes(name,path,runner,managed) VALUES (?1,?2,?3,?4)
        RETURNING id,name,path,runner,managed",
        params![name, path, runner, managed],
        prefix_row,
    )?)
}

fn count_prefix_users(db: &Connection, id: i64) -> Result<u64> {
    Ok(db.query_row(
        "SELECT COUNT(*) FROM games WHERE prefix_id=?1 AND removed=0",
        [id],
        |row| row.get(0),
    )?)
}

fn list_collections(db: &Connection, id: Option<i64>) -> Result<Vec<Collection>> {
    let mut stmt = db.prepare(
        "SELECT c.id,c.name,g.id FROM collections c
        LEFT JOIN collection_games m ON m.collection_id=c.id
        LEFT JOIN games g ON g.id=m.game_id AND g.removed=0
        WHERE ?1 IS NULL OR c.id=?1 ORDER BY c.name COLLATE NOCASE,c.id,g.id",
    )?;
    let mut rows = stmt.query([id])?;
    let mut collections = Vec::<Collection>::new();
    while let Some(row) = rows.next()? {
        let id: i64 = row.get(0)?;
        if collections.last().is_none_or(|last| last.id != id) {
            collections.push(Collection {
                id,
                name: row.get(1)?,
                game_ids: Vec::new(),
            });
        }
        if let Some(game_id) = row.get(2)? {
            if let Some(collection) = collections.last_mut() {
                collection.game_ids.push(game_id);
            }
        }
    }
    Ok(collections)
}

fn object<'a>(value: &'a Value, key: &str) -> Result<&'a Map<String, Value>> {
    value
        .as_object()
        .with_context(|| format!("{key} must be an object"))
}

fn text_field<'a>(patch: &'a Map<String, Value>, key: &str) -> Result<Option<&'a str>> {
    patch
        .get(key)
        .map(|value| {
            value
                .as_str()
                .with_context(|| format!("{key} must be text"))
        })
        .transpose()
}

fn bool_value(value: &Value, key: &str) -> Result<bool> {
    value
        .as_bool()
        .with_context(|| format!("{key} must be a boolean"))
}

fn optional_id(value: Option<&Value>, key: &str) -> Result<Option<i64>> {
    match value {
        None | Some(Value::Null) => Ok(None),
        Some(value) => Ok(Some(
            value
                .as_i64()
                .filter(|id| *id > 0)
                .with_context(|| format!("Invalid {key}"))?,
        )),
    }
}

fn required_id(params: &Value, key: &str) -> Result<i64> {
    optional_id(params.get(key), key)?.with_context(|| format!("Missing {key}"))
}

fn valid_name(name: &str) -> Result<String> {
    let name = name.trim();
    ensure!(
        !name.is_empty() && name.len() <= 1024 && !name.chars().any(char::is_control),
        "Enter a valid name"
    );
    Ok(name.into())
}

fn enum_value<'a>(value: &'a str, key: &str, choices: &[&str]) -> Result<&'a str> {
    ensure!(choices.contains(&value), "Invalid {key}");
    Ok(value)
}

fn clean_path(path: &str, allow_empty: bool) -> Result<String> {
    if allow_empty && path.is_empty() {
        return Ok(String::new());
    }
    ensure!(
        path.starts_with('/') && path.len() <= 4096 && !path.chars().any(char::is_control),
        "Choose an absolute filesystem path"
    );
    if path == "/" {
        return Ok(path.into());
    }
    let path = path.trim_end_matches('/');
    ensure!(
        !path.is_empty()
            && !path[1..]
                .split('/')
                .any(|part| part.is_empty() || part == "." || part == ".."),
        "Choose an absolute filesystem path without relative components"
    );
    Ok(path.into())
}

fn paths_value(value: &Value, key: &str) -> Result<Vec<String>> {
    let entries = value
        .as_array()
        .with_context(|| format!("{key} must be an array of paths"))?;
    ensure!(entries.len() <= 256, "Too many directories");
    let mut paths = Vec::with_capacity(entries.len());
    for entry in entries {
        let path = clean_path(
            entry
                .as_str()
                .context("Each directory must be an absolute path")?,
            false,
        )?;
        if !paths.contains(&path) {
            paths.push(path);
        }
    }
    Ok(paths)
}

fn patch_path(patch: &Map<String, Value>, key: &str, target: &mut String) -> Result<()> {
    if let Some(path) = text_field(patch, key)? {
        *target = clean_path(path, true)?;
    }
    Ok(())
}

fn patch_bool(patch: &Map<String, Value>, key: &str, target: &mut bool) -> Result<()> {
    if let Some(value) = patch.get(key) {
        *target = bool_value(value, key)?;
    }
    Ok(())
}

fn arguments(value: &Value) -> Result<Vec<String>> {
    let args = value
        .as_array()
        .context("Arguments must be an array of strings")?;
    ensure!(args.len() <= 256, "Too many launch arguments");
    args.iter()
        .map(|value| {
            let arg = value.as_str().context("Each argument must be text")?;
            ensure!(
                arg.len() <= 32768 && !arg.contains('\0'),
                "Invalid launch argument"
            );
            Ok(arg.into())
        })
        .collect()
}

fn environment(value: &Value) -> Result<BTreeMap<String, String>> {
    let entries = object(value, "Environment")?;
    ensure!(entries.len() <= 256, "Too many environment variables");
    entries
        .iter()
        .map(|(key, value)| {
            ensure!(
                !key.is_empty()
                    && key.len() <= 256
                    && key.bytes().enumerate().all(|(i, b)| {
                        b == b'_' || b.is_ascii_alphabetic() || (i > 0 && b.is_ascii_digit())
                    }),
                "Invalid environment variable name"
            );
            let value = value.as_str().context("Environment values must be text")?;
            ensure!(
                value.len() <= 32768 && !value.contains('\0'),
                "Invalid environment variable value"
            );
            Ok((key.clone(), value.into()))
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    struct Fixture(PathBuf);

    impl Fixture {
        fn new() -> Self {
            static NEXT: AtomicU64 = AtomicU64::new(0);
            let instant = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos();
            let temp = std::env::temp_dir().join(format!(
                "xgames-catalog-{}-{instant}-{}",
                std::process::id(),
                NEXT.fetch_add(1, Ordering::Relaxed)
            ));
            fs::create_dir(&temp).unwrap();
            Self(temp)
        }

        fn paths(&self) -> Paths {
            Paths {
                data: self.0.join("data"),
                config: self.0.join("config"),
                cache: self.0.join("cache"),
                state: self.0.join("state"),
                runtime: self.0.join("runtime"),
            }
        }
    }

    impl Drop for Fixture {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn call(catalog: &Catalog, method: &str, params: Value) -> Value {
        catalog.dispatch(method, &params).unwrap()
    }

    #[test]
    fn a_missing_manual_executable_is_not_presented_as_installed() {
        let fixture = Fixture::new();
        let catalog = Catalog::open(&fixture.paths()).unwrap();
        let missing = fixture.0.join("missing");
        let rejected = catalog.dispatch(
            "game.save",
            &json!({"game":{"name":"Missing","executable":missing,"method":"native"}}),
        );
        assert!(rejected.is_err());
        let entry = manual(&catalog, &fixture);
        fs::remove_file(fixture.0.join("local game")).unwrap();
        let games = call(&catalog, "library.list", json!({}));
        assert_eq!(games[0]["id"], entry["id"]);
        assert_eq!(games[0]["installed"], false);
    }

    fn manual(catalog: &Catalog, fixture: &Fixture) -> Value {
        let local = fixture.0.join("local game");
        fs::write(&local, "#!/bin/sh\nexit 0\n").unwrap();
        fs::set_permissions(&local, fs::Permissions::from_mode(0o700)).unwrap();
        call(
            catalog,
            "game.save",
            json!({"game":{
                "name":"A real local entry","executable":fixture.0.join("local game"),"method":"native",
                "platform":"linux","args":["--separate","an argument with spaces"],"env":{"LANG":"en_US.UTF-8"}
            }}),
        )
    }

    #[test]
    fn reopens_games_collections_preferences_and_confirmed_play_history() {
        let fixture = Fixture::new();
        let paths = fixture.paths();
        let catalog = Catalog::open(&paths).unwrap();
        let game = manual(&catalog, &fixture);
        let game_id = game["id"].as_i64().unwrap();
        let first = call(&catalog, "collections.save", json!({"name":"First"}))["id"]
            .as_i64()
            .unwrap();
        let second = call(&catalog, "collections.save", json!({"name":"Second"}))["id"]
            .as_i64()
            .unwrap();
        for id in [first, second] {
            for _ in 0..2 {
                call(
                    &catalog,
                    "collections.membership",
                    json!({"id":id,"gameId":game_id,"member":true}),
                );
            }
        }
        call(
            &catalog,
            "game.favorite",
            json!({"id":game_id,"favorite":true}),
        );
        call(
            &catalog,
            "settings.patch",
            json!({"settings":{"view":"list","coverSize":210,"startMaximized":true}}),
        );
        assert!(
            catalog
                .dispatch(
                    "settings.patch",
                    &json!({"settings":{"view":"grid","coverSize":1}})
                )
                .is_err()
        );
        let log_dir = paths.state.join("logs");
        fs::create_dir_all(&log_dir).unwrap();
        let log_path = log_dir.join("ran.log");
        fs::write(&log_path, "Game output\n".repeat(2000)).unwrap();
        let failed = catalog
            .begin_session(game_id, 10, log_path.to_str().unwrap())
            .unwrap();
        catalog
            .finish_session(failed, 25, 15, "failed", "Unconfirmed launch")
            .unwrap();
        assert!(catalog.game(game_id).unwrap().last_played.is_none());
        let played = catalog
            .begin_session(game_id, 40, log_path.to_str().unwrap())
            .unwrap();
        catalog.confirm_session(played).unwrap();
        catalog.confirm_session(played).unwrap();
        catalog
            .finish_session(played, 57, 17, "exited", "Done")
            .unwrap();
        catalog
            .finish_session(played, 99, 59, "exited", "Not applied twice")
            .unwrap();
        drop(catalog);

        let catalog = Catalog::open(&paths).unwrap();
        let game = &call(&catalog, "library.list", Value::Null)[0];
        assert_eq!(game["favorite"], true);
        assert_eq!(game["lastPlayed"], 40);
        assert_eq!(game["playSeconds"], 17);
        assert_eq!(
            game["args"],
            json!(["--separate", "an argument with spaces"])
        );
        assert_eq!(game["env"]["LANG"], "en_US.UTF-8");
        let settings = catalog.settings().unwrap();
        assert_eq!(settings["view"], "list");
        assert_eq!(settings["coverSize"], 210);
        assert_eq!(settings["startMaximized"], true);
        let collections = call(&catalog, "collections.list", Value::Null);
        assert_eq!(collections[0]["gameIds"], json!([game_id]));
        assert_eq!(collections[1]["gameIds"], json!([game_id]));
        let logs = call(&catalog, "game.logs", json!({"id":game_id}));
        let text = logs[0]["text"].as_str().unwrap();
        assert_eq!(logs[0]["startedAt"], 40);
        assert_eq!(logs[0]["elapsedSeconds"], 17);
        assert_eq!(text.len(), 16 * 1024);
        assert!(text.ends_with("Game output\n"));
        let outside = fixture.0.join("private");
        fs::write(&outside, "Never a game log").unwrap();
        fs::remove_file(&log_path).unwrap();
        symlink(&outside, &log_path).unwrap();
        let logs = call(&catalog, "game.logs", json!({"id":game_id}));
        assert_eq!(logs[0]["text"], "");
        assert!(
            catalog
                .begin_session(game_id, 60, outside.to_str().unwrap())
                .is_err()
        );
    }

    #[test]
    fn steam_scan_is_stable_across_offline_mounts_and_explicit_removal() {
        let fixture = Fixture::new();
        let catalog = Catalog::open(&fixture.paths()).unwrap();
        let home = fixture.0.join("home");
        let client = home.join(".var/app/com.valvesoftware.Steam/data/Steam");
        let apps = fixture.0.join("Pluggable Library/steamapps");
        let installed = apps.join("common/Actual Game");
        fs::create_dir_all(&installed).unwrap();
        fs::create_dir_all(client.join("steamapps")).unwrap();
        fs::write(
            client.join("steamapps/libraryfolders.vdf"),
            format!(
                "\"LibraryFolders\" {{ \"1\" {{ \"path\" \"{}\" \"apps\" {{ \"9\" \"1\" }} }} }}",
                apps.parent().unwrap().display(),
            ),
        )
        .unwrap();
        let manifest = "\"AppState\" { \"appid\" \"9\" \"name\" \"Real Steam Game\" \"installdir\" \"Actual Game\" \"StateFlags\" \"4\" }";
        fs::write(apps.join("appmanifest_9.acf"), manifest).unwrap();
        fs::write(client.join("steamapps/appmanifest_9.acf"), manifest).unwrap();
        fs::write(
            apps.join("appmanifest_11.acf"),
            "\"AppState\" { \"appid\" \"11\" \"name\" \"Bad\" \"installdir\" \"../escape\" }",
        )
        .unwrap();
        let cache = client.join("appcache/librarycache/9/hash");
        fs::create_dir_all(&cache).unwrap();
        image::RgbImage::new(8, 12)
            .save(cache.join("library_600x900.png"))
            .unwrap();
        let dirs = [apps.to_str().unwrap().to_owned()];
        let scan = || {
            catalog
                .import(steam::discover_at(Some(&home), &dirs))
                .unwrap()
        };
        let report = scan();
        assert_eq!(report["imported"], 1);
        assert_eq!(report["skipped"], 1);
        let games = call(&catalog, "library.list", Value::Null);
        let first = &games[0];
        let id = first["id"].as_i64().unwrap();
        assert_eq!(first["steamClient"], "flatpak");
        assert_eq!(first["steamRoot"], json!(client));
        assert_eq!(first["installDir"], json!(installed));
        assert_eq!(first["installed"], true);
        let thumbnail = Path::new(first["cover"].as_str().unwrap()).to_owned();
        assert!(thumbnail.starts_with(fixture.paths().cache.join("images")));
        assert!(thumbnail.is_file());
        fs::remove_dir_all(fixture.paths().cache.join("images")).unwrap();
        assert!(!thumbnail.exists());
        let resolved = call(&catalog, "library.list", Value::Null);
        assert_eq!(resolved[0]["cover"], json!(thumbnail));
        assert!(thumbnail.is_file());
        assert_eq!(scan()["updated"], 0);
        let edited = call(
            &catalog,
            "game.save",
            json!({"game":{
                "id":id,"method":"native","name":"Cannot replace manifest data","steamId":"10","favorite":true,
                "args":["--flag"],"cover":thumbnail
            }}),
        );
        assert_eq!(edited["method"], "steam");
        assert_eq!(edited["name"], "Real Steam Game");
        assert_eq!(edited["steamId"], "9");
        fs::remove_file(cache.join("library_600x900.png")).unwrap();
        assert_eq!(catalog.game(id).unwrap().cover, thumbnail.to_str().unwrap());
        let offline = fixture.0.join("Unmounted");
        fs::rename(apps.parent().unwrap(), &offline).unwrap();
        assert_eq!(scan()["offline"], 1);
        let game = catalog.game(id).unwrap();
        assert!(!game.installed);
        assert!(game.favorite);
        assert!(game.args.is_empty());
        assert!(thumbnail.is_file());
        call(&catalog, "game.remove", json!({"id":id}));
        fs::rename(&offline, apps.parent().unwrap()).unwrap();
        assert_eq!(scan()["suppressed"], 1);
        assert_eq!(call(&catalog, "library.list", Value::Null), json!([]));
        assert_eq!(
            call(&catalog, "library.removed", Value::Null)[0]["steamId"],
            "9"
        );
        assert!(installed.is_dir());
        assert!(apps.join("appmanifest_9.acf").is_file());
        assert_eq!(
            call(&catalog, "game.restore", json!({"steamId":"9"}))["id"],
            id
        );
        assert_eq!(scan()["imported"], 0);
        assert!(catalog.game(id).unwrap().installed);
    }

    #[test]
    fn external_prefixes_and_runner_aliases_cannot_be_deleted_while_used() {
        let fixture = Fixture::new();
        let paths = fixture.paths();
        let catalog = Catalog::open(&paths).unwrap();
        let game = manual(&catalog, &fixture)["id"].as_i64().unwrap();
        let runner = fixture.0.join("runner");
        let alias = fixture.0.join("alias");
        fs::write(&runner, "").unwrap();
        symlink(&runner, &alias).unwrap();
        let external = fixture.0.join("external-prefix");
        fs::create_dir(&external).unwrap();
        assert!(
            catalog
                .dispatch(
                    "prefix.save",
                    &json!({"name":"External","path":external,"managed":true})
                )
                .is_err()
        );
        let prefix = call(
            &catalog,
            "prefix.save",
            json!({"name":"External","path":external,"runner":alias}),
        );
        let prefix = prefix["id"].as_i64().unwrap();
        assert_eq!(catalog.runner_users(runner.to_str().unwrap()).unwrap(), 1);
        assert!(
            catalog
                .with_unused_runner(runner.to_str().unwrap(), || panic!("referenced"))
                .is_err()
        );
        let linked = call(
            &catalog,
            "game.save",
            json!({"game":{"id":game,"prefixId":prefix}}),
        );
        assert_eq!(linked["prefixId"], prefix);
        assert!(
            catalog
                .dispatch("prefix.remove", &json!({"id":prefix}))
                .is_err()
        );
        assert!(
            catalog
                .remove_managed_prefix(prefix, |_| panic!("external"))
                .is_err()
        );
        call(
            &catalog,
            "game.save",
            json!({"game":{"id":game,"prefixId":null}}),
        );
        call(&catalog, "prefix.remove", json!({"id":prefix}));
        assert!(external.is_dir());
        let prefix = catalog
            .ensure_game_prefix(game, &paths.data.join("prefixes"), runner.to_str().unwrap())
            .unwrap();
        assert!(prefix.managed);
        assert!(!Path::new(&prefix.path).exists()); // The execution service creates it.
        assert_eq!(catalog.game(game).unwrap().prefix_id, Some(prefix.id));
    }
}
