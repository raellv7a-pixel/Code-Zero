// SPDX-License-Identifier: GPL-3.0-or-later

use std::borrow::Cow;
use std::collections::{BTreeMap, HashSet};
use std::fs::{self, OpenOptions};
use std::io::{self, Read};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Component, Path, PathBuf};

pub(crate) struct Discovery {
    pub games: Vec<SteamGame>,
    pub skipped: usize,
}

pub(crate) struct SteamGame {
    pub id: String,
    pub name: String,
    pub install_dir: String,
    pub root: String,
    pub client: &'static str,
    pub installed: bool,
    pub cover: Option<PathBuf>,
    pub banner: Option<PathBuf>,
}

struct Client {
    root: PathBuf,
    kind: &'static str,
    grids: Vec<PathBuf>,
}

const NATIVE: &str = "native";
const FLATPAK: &str = "flatpak";
const MANIFEST_LIMIT: u64 = 16 * 1024 * 1024;

pub(crate) fn discover(dirs: &[String]) -> Discovery {
    discover_at(std::env::var_os("HOME").as_deref().map(Path::new), dirs)
}

pub(crate) fn discover_at(home: Option<&Path>, dirs: &[String]) -> Discovery {
    let mut skipped = 0;
    let mut clients = Vec::new();
    let mut custom = Vec::new();
    let mut roots = HashSet::new();
    if let Some(home) = home {
        for (relative, kind) in [
            (".local/share/Steam", NATIVE),
            (".steam/root", NATIVE),
            (".steam/steam", NATIVE),
            (".var/app/com.valvesoftware.Steam/data/Steam", FLATPAK),
            (
                ".var/app/com.valvesoftware.Steam/.local/share/Steam",
                FLATPAK,
            ),
            (".var/app/com.valvesoftware.Steam/.steam/steam", FLATPAK),
        ] {
            if let Some(root) = steam_root(&home.join(relative)) {
                add_client(&mut clients, &mut roots, root, kind);
            }
        }
    }
    for dir in dirs {
        let path = Path::new(dir);
        let Some(root) = steam_root(path) else {
            skipped += 1;
            continue;
        };
        let kind = if [path, root.as_path()].iter().any(|p| {
            p.components()
                .any(|part| part.as_os_str() == "com.valvesoftware.Steam")
        }) {
            FLATPAK
        } else {
            NATIVE
        };
        if ["appcache", "config", "userdata"]
            .iter()
            .any(|name| root.join(name).is_dir())
            || root.join("steamapps/libraryfolders.vdf").is_file()
        {
            add_client(&mut clients, &mut roots, root.clone(), kind);
        }
        custom.push((root, kind));
    }

    let mut libraries = Vec::new();
    let mut seen = HashSet::new();
    for (index, client) in clients.iter().enumerate() {
        add_library(&mut libraries, &mut seen, client.root.clone(), index);
        for path in library_folders(&client.root, &mut skipped) {
            // An external disk that is not mounted is normal, not a malformed record.
            if let Some(path) = steam_root(&path) {
                add_library(&mut libraries, &mut seen, path, index);
            }
        }
    }
    let primary_count = clients.len();
    for (root, kind) in custom {
        if seen.contains(&root) {
            continue;
        }
        let index = clients[..primary_count]
            .iter()
            .position(|client| client.kind == kind)
            .unwrap_or_else(|| {
                add_client(&mut clients, &mut roots, root.clone(), kind);
                clients.len() - 1
            });
        add_library(&mut libraries, &mut seen, root, index);
    }

    let mut games = BTreeMap::new();
    for (library, index) in libraries {
        let apps = library.join("steamapps");
        let Ok(entries) = fs::read_dir(&apps) else {
            skipped += 1;
            continue;
        };
        for entry in entries {
            let Ok(entry) = entry else {
                skipped += 1;
                continue;
            };
            let name = entry.file_name();
            let Some(file_id) = name
                .to_str()
                .and_then(|name| name.strip_prefix("appmanifest_")?.strip_suffix(".acf"))
            else {
                continue;
            };
            let Some(id) = app_id(file_id) else {
                skipped += 1;
                continue;
            };
            let Some(game) = read_manifest(id, &entry.path(), &apps, &clients[index]) else {
                skipped += 1;
                continue;
            };
            use std::collections::btree_map::Entry;
            match games.entry(id) {
                Entry::Vacant(entry) => {
                    entry.insert((game, index));
                }
                Entry::Occupied(mut entry) if game.installed && !entry.get().0.installed => {
                    entry.insert((game, index));
                }
                Entry::Occupied(_) => {}
            }
        }
    }
    let games = games
        .into_values()
        .map(|(mut game, index)| {
            let client = &clients[index];
            let cache = client.root.join("appcache/librarycache");
            game.cover = find_art(&game.id, client, &cache, true);
            game.banner = find_art(&game.id, client, &cache, false);
            game
        })
        .collect();
    Discovery { games, skipped }
}

fn steam_root(path: &Path) -> Option<PathBuf> {
    if !path.is_absolute() || path.components().any(|part| part == Component::ParentDir) {
        return None;
    }
    let root = if path.file_name().is_some_and(|name| name == "steamapps") {
        path.parent()?
    } else {
        path
    };
    let root = root.canonicalize().ok()?;
    (root.to_str().is_some() && root.join("steamapps").is_dir()).then_some(root)
}

fn add_client(
    clients: &mut Vec<Client>,
    roots: &mut HashSet<PathBuf>,
    root: PathBuf,
    kind: &'static str,
) {
    if !roots.insert(root.clone()) {
        return;
    }
    let grids = child_dirs(&root.join("userdata"))
        .into_iter()
        .filter(|path| {
            path.file_name()
                .and_then(|id| id.to_str()?.parse::<u64>().ok())
                .is_some()
        })
        .map(|path| path.join("config/grid"))
        .filter(|path| path.is_dir())
        .collect();
    clients.push(Client { root, kind, grids });
}

fn add_library(
    libraries: &mut Vec<(PathBuf, usize)>,
    seen: &mut HashSet<PathBuf>,
    root: PathBuf,
    index: usize,
) {
    if seen.insert(root.clone()) {
        libraries.push((root, index));
    }
}

pub(crate) fn library_folders(root: &Path, skipped: &mut usize) -> Vec<PathBuf> {
    let mut malformed = false;
    for relative in ["steamapps/libraryfolders.vdf", "config/libraryfolders.vdf"] {
        let text = match read_vdf(&root.join(relative)) {
            Ok(text) => text,
            Err(error) if error.kind() == io::ErrorKind::NotFound => continue,
            Err(_) => {
                malformed = true;
                continue;
            }
        };
        if let Some(doc) = parse(&text) {
            // Older Steam installs stored a numbered key -> path directly.
            let folders = object(&doc, "libraryfolders").unwrap_or(&doc);
            let mut paths: Vec<_> = folders
                .iter()
                .filter_map(|(number, value)| {
                    let number = number.parse::<u32>().ok()?;
                    let path = match value {
                        Value::Text(path) => path.as_ref(),
                        Value::Object(folder) => text_value(folder, "path")?,
                    };
                    Some((number, PathBuf::from(path)))
                })
                .collect();
            paths.sort_by_key(|(key, _)| *key);
            return paths.into_iter().map(|(_, path)| path).collect();
        }
        malformed = true;
    }
    *skipped += usize::from(malformed);
    Vec::new()
}

pub(crate) fn app_id(raw: &str) -> Option<u32> {
    if raw.is_empty() || !raw.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    raw.parse::<u32>().ok().filter(|id| *id > 0)
}

fn read_manifest(id: u32, file: &Path, apps: &Path, client: &Client) -> Option<SteamGame> {
    let text = read_vdf(file).ok()?;
    let doc = parse(&text)?;
    let app = object(&doc, "AppState")?;
    if app_id(text_value(app, "appid")?)? != id {
        return None;
    }
    let name = text_value(app, "name")?.trim();
    if name.is_empty() || name.len() > 1024 || name.chars().any(char::is_control) {
        return None;
    }
    let leaf = text_value(app, "installdir")?;
    if leaf.contains(['/', '\0'])
        || !matches!(
            Path::new(leaf).components().next(),
            Some(Component::Normal(_))
        )
    {
        return None;
    }
    let install_dir = apps.join("common").join(leaf);
    let flags = text_value(app, "StateFlags")
        .map(str::parse::<u32>)
        .transpose()
        .ok()?;
    Some(SteamGame {
        id: id.to_string(),
        name: name.to_owned(),
        installed: flags.is_none_or(|flags| flags & 4 != 0) && install_dir.is_dir(),
        install_dir: install_dir.into_os_string().into_string().ok()?,
        root: client.root.to_str()?.to_owned(),
        client: client.kind,
        cover: None,
        banner: None,
    })
}

fn child_dirs(path: &Path) -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    if let Ok(entries) = fs::read_dir(path) {
        dirs.extend(
            entries
                .flatten()
                .filter(|entry| entry.file_type().is_ok_and(|ty| ty.is_dir()))
                .map(|entry| entry.path()),
        );
    }
    dirs.sort_unstable();
    dirs
}

fn art_file(dir: &Path, names: &[&str]) -> Option<PathBuf> {
    for stem in names {
        for ext in ["jpg", "jpeg", "png", "webp"] {
            let file = dir.join(format!("{stem}.{ext}"));
            if file.is_file() {
                return Some(file);
            }
        }
    }
    None
}

fn find_art(id: &str, client: &Client, cache: &Path, cover: bool) -> Option<PathBuf> {
    let custom = if cover {
        format!("{id}p")
    } else {
        format!("{id}_hero")
    };
    let custom_names = [custom.as_str(), id];
    let custom_names = if cover {
        &custom_names[..1]
    } else {
        &custom_names[..]
    };
    for grid in &client.grids {
        if let Some(path) = art_file(grid, custom_names) {
            return Some(path);
        }
    }
    let names: &[&str] = if cover {
        &["library_600x900", "library_600x900_2x"]
    } else {
        &[
            "library_hero",
            "library_hero_2x",
            "header",
            "capsule_616x353",
        ]
    };
    let app = cache.join(id);
    if app.is_dir() {
        let modern = art_file(&app, names)
            .or_else(|| child_dirs(&app).iter().find_map(|dir| art_file(dir, names)));
        if modern.is_some() {
            return modern;
        }
    }
    if cache.is_dir() {
        return names.iter().find_map(|name| {
            let prefixed = format!("{id}_{name}");
            art_file(cache, &[&prefixed])
        });
    }
    None
}

fn read_vdf(path: &Path) -> io::Result<String> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK)
        .open(path)?;
    let meta = file.metadata()?;
    if !meta.is_file() || meta.len() > MANIFEST_LIMIT {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let mut text = String::new();
    file.take(MANIFEST_LIMIT + 1).read_to_string(&mut text)?;
    if text.len() as u64 > MANIFEST_LIMIT {
        return Err(io::ErrorKind::InvalidData.into());
    }
    Ok(text)
}

type Object<'a> = Vec<(Cow<'a, str>, Value<'a>)>;

enum Value<'a> {
    Text(Cow<'a, str>),
    Object(Object<'a>),
}

fn object<'doc, 'text>(doc: &'doc Object<'text>, key: &str) -> Option<&'doc Object<'text>> {
    match lookup(doc, key)? {
        Value::Object(child) => Some(child),
        Value::Text(_) => None,
    }
}

fn text_value<'doc>(doc: &'doc Object<'_>, key: &str) -> Option<&'doc str> {
    match lookup(doc, key)? {
        Value::Text(text) => Some(text),
        Value::Object(_) => None,
    }
}

fn lookup<'doc, 'text>(doc: &'doc Object<'text>, key: &str) -> Option<&'doc Value<'text>> {
    doc.iter()
        .find(|(k, _)| k.eq_ignore_ascii_case(key))
        .map(|(_, value)| value)
}

fn parse(text: &str) -> Option<Object<'_>> {
    Parser {
        text: text.strip_prefix('\u{feff}').unwrap_or(text),
        pos: 0,
        entries_left: 250_000,
    }
    .object(0)
}

struct Parser<'a> {
    text: &'a str,
    pos: usize,
    entries_left: usize,
}

impl<'a> Parser<'a> {
    fn byte(&self) -> Option<u8> {
        self.text.as_bytes().get(self.pos).copied()
    }

    fn space(&mut self) {
        loop {
            while self.byte().is_some_and(|byte| byte.is_ascii_whitespace()) {
                self.pos += 1;
            }
            if !self.text.as_bytes()[self.pos..].starts_with(b"//") {
                return;
            }
            while self.byte().is_some_and(|byte| byte != b'\n') {
                self.pos += 1;
            }
        }
    }

    fn object(&mut self, depth: usize) -> Option<Object<'a>> {
        if depth > 64 {
            return None;
        }
        let mut pairs = Vec::new();
        loop {
            self.space();
            match self.byte() {
                None => return (depth == 0).then_some(pairs),
                Some(b'}') => {
                    self.pos += 1;
                    return (depth != 0).then_some(pairs);
                }
                _ => {}
            }
            self.entries_left = self.entries_left.checked_sub(1)?;
            let key = self.token()?;
            self.space();
            let value = if self.byte() == Some(b'{') {
                self.pos += 1;
                Value::Object(self.object(depth + 1)?)
            } else {
                Value::Text(self.token()?)
            };
            pairs.push((key, value));
        }
    }

    fn token(&mut self) -> Option<Cow<'a, str>> {
        if self.byte() != Some(b'"') {
            let start = self.pos;
            while self.byte().is_some_and(|byte| {
                !byte.is_ascii_whitespace() && !matches!(byte, b'{' | b'}' | b'"' | 0)
            }) {
                self.pos += 1;
            }
            return (start < self.pos).then(|| Cow::Borrowed(&self.text[start..self.pos]));
        }
        self.pos += 1;
        let mut start = self.pos;
        let mut decoded = None::<String>;
        loop {
            match self.byte()? {
                b'"' => {
                    let rest = &self.text[start..self.pos];
                    self.pos += 1;
                    return Some(match decoded {
                        Some(mut value) => {
                            value.push_str(rest);
                            Cow::Owned(value)
                        }
                        None => Cow::Borrowed(rest),
                    });
                }
                b'\\' => match self.text.as_bytes().get(self.pos + 1).copied() {
                    Some(escaped @ (b'"' | b'\\')) => {
                        let value = decoded.get_or_insert_with(String::new);
                        value.push_str(&self.text[start..self.pos]);
                        value.push(char::from(escaped));
                        self.pos += 2;
                        start = self.pos;
                    }
                    _ => self.pos += 1,
                },
                0 => return None,
                _ => self.pos += 1,
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn key_values_handles_bom_quoted_values_comments_and_nested_nodes() {
        let source = "\u{feff}// steam\n".to_owned()
            + r#"
            "LibraryFolders" {
                0 "/store/Steam Old"
                "1" { "path" "/games/🕹 \\" "apps" { "55" "" } }
                "2" { "path" "/games/\"quote\"" }
                "3" { "path" "/games/\literal" } // unchanged unknown escape
            }
        "#;
        let doc = parse(&source).unwrap();
        let folders = object(&doc, "libraryfolders").unwrap();
        assert_eq!(text_value(folders, "0"), Some("/store/Steam Old"));
        assert_eq!(
            text_value(object(folders, "1").unwrap(), "path"),
            Some("/games/🕹 \\")
        );
        assert_eq!(
            text_value(object(folders, "2").unwrap(), "path"),
            Some("/games/\"quote\"")
        );
        assert_eq!(
            text_value(object(folders, "3").unwrap(), "path"),
            Some("/games/\\literal")
        );
        assert!(parse("root { key").is_none());
        assert!(parse("root \"unfinished").is_none());
        assert!(parse("root value }").is_none());
    }
}
