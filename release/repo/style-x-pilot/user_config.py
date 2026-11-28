"""Unprivileged, declarative changes to an existing Ryoku configuration."""

from contextlib import ExitStack, contextmanager
from decimal import Decimal, InvalidOperation
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import re
import secrets
import stat
from typing import NamedTuple


SHELL = "ryoku/shell.json"
DESKTOP = "ryoku/desktop.json"

# A path allowlist alone is not sufficient: these stores also control updates,
# launch commands, plugins, generated keybinds and the Style-X runtime. Only
# the reviewed preference leaves below can be changed. New leaves need review.
IRIS_PREFERENCES = {
    "iris.bar.layout": ("island", "left", "right", "full", "menubar"),
    "iris.bar.position": ("top", "bottom", "left", "right"),
    "iris.bar.strip": ("clear", "band"),
    "iris.bar.notch": bool,
    "iris.bar.height": int,
    "iris.surround.enable": bool,
    "iris.appearance.accent": ("blue", "mint", "rose", "lilac", "wallpaper"),
}
PREFERENCES = {
    SHELL: {
        "general.clock_format_24_h": bool,
        "general.temperature_unit": ("Metric", "Imperial"),
        "theme.motion.reduce": bool,
        "notifications.popup_window_margins": int,
        "notifications.show_images": bool,
        **{f"inir.{key}": domain for key, domain in IRIS_PREFERENCES.items()},
    },
    DESKTOP: {
        "desktop.appearance.gapsIn": int,
        "desktop.appearance.gapsOut": int,
        "desktop.appearance.borderSize": int,
        "desktop.appearance.rounding": int,
        "desktop.appearance.animations": bool,
        "desktop.appearance.blurEnabled": bool,
        "desktop.input.naturalScroll": bool,
        "desktop.input.tapToClick": bool,
        "desktop.cursor.size": int,
    },
}
# Match the existing desktop writers. The standalone Style-X QML preference
# file has no shared lock, so changes to it must be presented as manual.
PREFERENCE_LOCKS = {SHELL: "ryoku/shell.json.lock", DESKTOP: "ryoku/.desktop.lock"}
MATERIALIZE_TREES = ("hypr/modules/", "hypr/scripts/")
MATERIALIZED = "ryoku/materialized"
FILE_LIMIT = 2 * 1024 * 1024
RULE_ID = re.compile(r"[a-z0-9][a-z0-9-]{0,63}")
COMPONENT = re.compile(r"[A-Za-z0-9_.-]{1,100}")
KEY = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_-]{0,63}")
SHA256 = re.compile(r"[a-f0-9]{64}")
BASE_FIELDS = frozenset({"id", "title", "description", "required", "kind"})
FIELDS = {"json": {"path", "key", "before", "after"}, "materialize": {"paths"}, "manual": {"paths"}}


def _sha(data):
    return hashlib.sha256(data).hexdigest()


def _encoded(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("ascii")


def _plain(value, limit):
    return isinstance(value, str) and len(value) <= limit and value.strip() and value.isprintable()


def _safe_relative(path):
    return (isinstance(path, str) and len(path) <= 256
            and all(part not in (".", "..") and COMPONENT.fullmatch(part) for part in path.split("/")))


def _validate_value(value, depth=0):
    if depth > 16:
        raise ValueError("config selector is too deeply nested")
    if type(value) is dict:
        for key, child in value.items():
            if type(key) is not str:
                raise ValueError("config selector must be JSON")
            _validate_value(child, depth + 1)
    elif type(value) is list:
        for child in value:
            _validate_value(child, depth + 1)
    elif type(value) not in (str, bool, int, float, type(None)):
        raise ValueError("config selector must be JSON")


def _validate_selector(selector):
    if not isinstance(selector, dict) or type(selector.get("present")) is not bool:
        raise ValueError("config selector must explicitly declare presence")
    present = selector["present"]
    if selector.keys() != ({"present", "value"} if present else {"present"}):
        raise ValueError("config selector value must be supplied only when present")
    if present:
        _validate_value(selector["value"])
    if len(_encoded(selector)) > 4096:
        raise ValueError("config selector is too large")


def validate(rules):
    """Raise ValueError unless rules are bounded and strictly declarative."""
    if not isinstance(rules, list) or len(rules) > 64:
        raise ValueError("expected a list of at most 64 config migrations")
    ids = set()
    targets = {}
    for rule in rules:
        if not isinstance(rule, dict):
            raise ValueError("config migration must be an object")
        kind, rid = rule.get("kind"), rule.get("id")
        if not isinstance(rid, str) or not RULE_ID.fullmatch(rid) or rid in ids:
            raise ValueError("invalid or duplicate config migration ID")
        ids.add(rid)
        if not isinstance(kind, str) or kind not in FIELDS or rule.keys() != BASE_FIELDS | FIELDS[kind]:
            raise ValueError(f"unknown config migration kind or fields: {rid}")
        if not _plain(rule["title"], 160) or not _plain(rule["description"], 1000) or type(rule["required"]) is not bool:
            raise ValueError(f"invalid text or required flag for config migration: {rid}")
        if kind != "json":
            paths = rule["paths"]
            if (not isinstance(paths, list) or not 1 <= len(paths) <= 16
                    or not all(_safe_relative(path) for path in paths) or len(set(paths)) != len(paths)):
                raise ValueError(f"invalid paths for config migration: {rid}")
            if kind == "materialize" and not all(path.startswith(MATERIALIZE_TREES) for path in paths):
                raise ValueError(f"not a managed materialize target: {rid}")
            continue
        path, key = rule["path"], rule["key"]
        if (not isinstance(path, str) or path not in PREFERENCES or not isinstance(key, list)
                or not 1 <= len(key) <= 8 or not all(isinstance(k, str) and KEY.fullmatch(k) for k in key)):
            raise ValueError(f"invalid JSON target for config migration: {rid}")
        domain = PREFERENCES[path].get(".".join(key))
        if domain is None:
            raise ValueError(f"not a reviewed preference leaf: {rid}")
        for selector in (rule["before"], rule["after"]):
            _validate_selector(selector)
        if _encoded(rule["before"]) == _encoded(rule["after"]):
            raise ValueError(f"config migration would not change anything: {rid}")
        if rule["after"]["present"]:
            value = rule["after"]["value"]
            if value is not None and not (type(value) is domain if isinstance(domain, type) else value in domain):
                raise ValueError(f"invalid replacement for reviewed preference: {rid}")
        for other in targets.setdefault(path, []):
            common = min(len(key), len(other))
            if key[:common] == other[:common]:
                raise ValueError(f"overlapping config migration target: {rid}")
        targets[path].append(key)


def _root(value):
    path = Path(value)
    if path.anchor != "/" or len(path.parts) < 2 or ".." in path.parts or "\x00" in str(path):
        raise ValueError("config, state and shipped base roots must be absolute paths without traversal")
    return path


def _xdg(override, variable, fallback):
    return _root(override if override is not None else os.environ.get(variable) or Path.home() / fallback)


@contextmanager
def _parent(path, *, create=False):
    """Open each ancestor without following symlinks and pin the parent fd."""
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open("/", flags)
    try:
        for part in path.parts[1:-1]:
            try:
                child = os.open(part, flags, dir_fd=fd)
            except FileNotFoundError:
                if not create:
                    raise
                try:
                    os.mkdir(part, 0o700, dir_fd=fd)
                except FileExistsError:
                    pass
                else:
                    os.fsync(fd)
                child = os.open(part, flags, dir_fd=fd)
            os.close(fd)
            fd = child
        yield fd
    finally:
        os.close(fd)


@contextmanager
def _preference_lock(path):
    with _parent(path, create=True) as parent:
        fd = os.open(path.name, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600, dir_fd=parent)
        try:
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_uid != os.getuid():
                raise ValueError(f"unsafe preference lock: {path}")
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError as error:
                raise ValueError(f"preferences are being saved; review again: {path}") from error
            yield
        finally:
            os.close(fd)


class _Image(NamedTuple):
    body: bytes
    stamp: tuple
    mode: int


def _stamp(info):
    return (info.st_dev, info.st_ino, info.st_mode, info.st_nlink, info.st_uid, info.st_gid,
            info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def _read_at(parent, name):
    try:
        before = os.stat(name, dir_fd=parent, follow_symlinks=False)
    except FileNotFoundError:
        return None
    if not stat.S_ISREG(before.st_mode) or before.st_nlink != 1:
        raise ValueError("expected a regular file without hard links")
    if before.st_size > FILE_LIMIT:
        raise ValueError("file exceeds the config size limit")
    stamp = _stamp(before)
    try:
        fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
    except FileNotFoundError as exc:
        raise ValueError("file changed during inspection") from exc
    with os.fdopen(fd, "rb") as stream:
        if _stamp(os.fstat(stream.fileno())) != stamp:
            raise ValueError("file changed during inspection")
        body = stream.read(FILE_LIMIT + 1)
        if _stamp(os.fstat(stream.fileno())) != stamp or len(body) != before.st_size:
            raise ValueError("file changed during inspection")
    return _Image(body, stamp, before.st_mode & 0o777)


def _read(path):
    try:
        with _parent(path) as parent:
            return _read_at(parent, path.name)
    except FileNotFoundError:
        return None


def _snapshot(path):
    try:
        image = _read(path)
    except (OSError, ValueError) as exc:
        return None, exc.strerror if isinstance(exc, OSError) else str(exc)
    return image, ""


def _evidence(image, problem=""):
    return (_sha(image.body), image.stamp) if image is not None else problem or None


def _pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate JSON key")
        result[key] = value
    return result


def _finite_float(token):
    value = float(token)
    # Rewriting a store may not silently round unrelated JSON preferences.
    try:
        if math.isfinite(value) and Decimal(str(value)) == Decimal(token):
            return value
    except InvalidOperation:
        pass
    raise ValueError("JSON number cannot be preserved without rounding")


def _decode_object(image):
    def invalid_constant(_):
        raise ValueError("invalid JSON number")

    data = json.loads(image.body.decode("utf-8"), object_pairs_hook=_pairs,
                      parse_float=_finite_float, parse_constant=invalid_constant)
    if not isinstance(data, dict):
        raise ValueError("expected a JSON object")
    return data


def _store(path):
    image, problem = _snapshot(path)
    if image is None:
        return image, None, problem or "store has not been initialized"
    try:
        return image, _decode_object(image), ""
    except (ValueError, RecursionError):
        return image, None, "malformed JSON; no write"


def _current(data, key):
    for part in key[:-1]:
        if part not in data:
            return {"present": False}
        data = data[part]
        if not isinstance(data, dict):
            raise ValueError("preference parent is not a JSON object")
    leaf = key[-1]
    return {"present": True, "value": data[leaf]} if leaf in data else {"present": False}


def _change(data, key, selector):
    for part in key[:-1]:
        data = data.setdefault(part, {})
    if selector["present"]:
        data[key[-1]] = selector["value"]
    else:
        del data[key[-1]]


def _json_status(rule, snapshot):
    _, data, problem = snapshot
    label = f"{rule['path']}: {'.'.join(rule['key'])}"
    if problem:
        return "conflict", f"{label} — {problem}."
    try:
        current = _encoded(_current(data, rule["key"]))
    except (ValueError, RecursionError):
        return "conflict", f"{label} — unexpected preference layout; no write."
    if current == _encoded(rule["after"]):
        return "applied", f"{label} already matches the requested value."
    if current != _encoded(rule["before"]):
        return "conflict", f"{label} does not match the expected old value; your setting was not changed."

    def display(selector):
        return _encoded(selector["value"]).decode("ascii") if selector["present"] else "(absent)"

    return "ready", f"{label}: {display(rule['before'])} → {display(rule['after'])}."


def _ledger(image):
    if image is None:
        return {}
    try:
        entries = _decode_object(image)
        if all(SHA256.fullmatch(key) and value in ("keep", "acknowledge") for key, value in entries.items()):
            return entries
    except (ValueError, RecursionError):
        pass
    raise ValueError("invalid saved config migration decisions")


def _laid_hashes(image):
    result = {}
    if image is not None:
        for line in image.body.splitlines():
            path, sep, digest = line.partition(b"\t")
            if sep:
                result[path] = digest
    return result


def _materialize_status(rule, config, base, laid, manifest_problem):
    outcomes, evidence = [], []
    for rel in rule["paths"]:
        shipped, live, overlay = (_snapshot(path) for path in
                                  (base / rel, config / rel, config / "ryoku/user_edits" / rel))
        evidence.append([_evidence(*snapshot) for snapshot in (shipped, live, overlay)])
        if any(problem for _, problem in (shipped, live, overlay)):
            outcomes.append(("conflict", f"{rel}: unsafe or unreadable path"))
        elif overlay[0] is not None:
            outcomes.append(("conflict", f"{rel}: user override under ryoku/user_edits already owns this path"))
        elif shipped[0] is None:
            outcomes.append(("conflict", f"{rel}: not shipped by the installed Ryoku base"))
        elif live[0] is not None and live[0].body == shipped[0].body:
            outcomes.append(("applied", f"{rel}: already matches shipped content"))
        elif manifest_problem:
            outcomes.append(("conflict", f"{rel}: the existing materialize record is unsafe or unreadable"))
        elif live[0] is None:
            outcomes.append(("manual", f"{rel}: shipped but missing from live config"))
        elif _sha(live[0].body).encode("ascii") == laid.get(rel.encode("ascii")):
            outcomes.append(("manual", f"{rel}: live copy still matches the previous materialize record"))
        else:
            outcomes.append(("conflict", f"{rel}: live copy is modified or ownership is unknown"))
    states = {state for state, _ in outcomes}
    detail = "; ".join(detail for _, detail in outcomes) + "."
    if "conflict" in states:
        return ("conflict", detail + " Review and preserve local changes in Ryoku's user overlay before any materialization.", evidence)
    if "manual" in states:
        if "hypr/scripts/ryoku-workspace" in rule["paths"]:
            detail += " Hyprland binds use the config-tree copy of ryoku-workspace, not the executable on PATH."
        return ("manual", detail + " Run `ryoku materialize` as your user only after reviewing other Ryoku-managed files."
                " It refreshes the whole tree, not just these paths; keep your seeds and put whole-file forks under ryoku/user_edits."
                " Acknowledging does not run the command or change any files.", evidence)
    return "applied", detail, evidence


def _inspect(rules, config, state, base):
    decision_path = state / "code-zero/config-decisions" / f"{_sha(os.fsencode(config))}.json"
    receipt = _read(decision_path) if rules else None
    decisions = _ledger(receipt)
    materialized = _snapshot(state / MATERIALIZED) if any(r["kind"] == "materialize" for r in rules) else (None, "")
    laid = _laid_hashes(materialized[0])
    stores = {}
    rows, observations = [], []
    for rule in rules:
        kind, rid = rule["kind"], rule["id"]
        if kind == "json":
            rel = rule["path"]
            if rel not in stores:
                stores[rel] = _store(config / rel)
            status, detail = _json_status(rule, stores[rel])
            image, _, problem = stores[rel]
            evidence = _evidence(image, problem)
        elif kind == "materialize":
            status, detail, evidence = _materialize_status(rule, config, base, laid, materialized[1])
        else:
            status = "manual"
            detail = "Manual action for " + ", ".join(rule["paths"]) + ". Acknowledging does not change any files."
            evidence = None
        past = decisions.get(_sha(_encoded(rule)))
        if past == "keep" and status in ("ready", "conflict") and not rule["required"]:
            status, detail = "kept", "Kept by your earlier choice. " + detail
        elif past == "acknowledge" and status == "manual" and not (rule["required"] and kind == "materialize"):
            status, detail = "acknowledged", "Acknowledged previously; no changes were made by the updater. " + detail
        options = {
            "ready": ["apply"] if rule["required"] else ["apply", "keep"],
            "conflict": [] if rule["required"] else ["keep"],
            "manual": [] if rule["required"] and kind == "materialize" else ["acknowledge"],
        }
        rows.append({"id": rid, "title": rule["title"], "description": rule["description"], "required": rule["required"],
                     "state": status, "detail": detail, "choices": options.get(status, [])})
        observations.append(evidence)
    digest = _sha(_encoded({
        "roots": [str(config), str(state), str(base)], "rules": rules, "rows": rows, "observations": observations,
        "decisions": _evidence(receipt), "materialized": _evidence(*materialized),
    }))
    return {"digest": digest, "rows": rows}, stores, decision_path, receipt, decisions


def _roots(config_home, state_home, base):
    return (_xdg(config_home, "XDG_CONFIG_HOME", ".config"), _xdg(state_home, "XDG_STATE_HOME", ".local/state"),
            _root(base if base is not None else os.environ.get("RYOKU_CONFIG_BASE") or "/usr/share/ryoku/config"))


def preview(rules, config_home=None, state_home=None, base=None):
    """Describe exact signed changes and bind review to the observed file state."""
    validate(rules)
    try:
        plan, *_ = _inspect(rules, *_roots(config_home, state_home, base))
    except OSError as exc:
        raise ValueError(f"cannot inspect config migration state: {exc}") from exc
    return plan


def _publish(path, expected, body, mode, *, create=False):
    if len(body) > FILE_LIMIT:
        raise ValueError(f"config migration output is too large: {path}")
    with _parent(path, create=create) as parent:
        tmp = f".code-zero-{secrets.token_hex(16)}"
        flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW
        fd = os.open(tmp, flags, 0o600, dir_fd=parent)
        try:
            with os.fdopen(fd, "wb") as stream:
                stream.write(body)
                stream.flush()
                os.fchmod(stream.fileno(), mode)
                os.fsync(stream.fileno())
            if _read_at(parent, path.name) != expected:
                raise ValueError(f"config changed since review: {path}")
            if expected is None:
                # Do not replace any object that appeared since the read.
                os.link(tmp, path.name, src_dir_fd=parent, dst_dir_fd=parent, follow_symlinks=False)
            else:
                os.replace(tmp, path.name, src_dir_fd=parent, dst_dir_fd=parent)
        finally:
            try:
                os.unlink(tmp, dir_fd=parent)
            except FileNotFoundError:
                pass
        os.fsync(parent)


def apply(rules, digest, choices, config_home=None, state_home=None, base=None):
    """Apply only current, explicitly accepted choices; make a backup before each changed file."""
    if os.geteuid() == 0:
        raise ValueError("config migrations must run as the desktop user, never as root")
    validate(rules)
    config, state, base = _roots(config_home, state_home, base)
    if not isinstance(choices, dict) or not choices.keys() <= {rule["id"] for rule in rules}:
        raise ValueError("config migration choices must be an object keyed by migration ID")
    locks = ExitStack()
    try:
        plan, stores, receipt_path, receipt, decisions = _inspect(rules, config, state, base)
        if not isinstance(digest, str) or digest != plan["digest"]:
            raise ValueError("config migration preview changed; review it again")
        applied, skipped, backups = [], [], []
        updated = {}
        new_decisions = decisions.copy()
        for rule, row in zip(rules, plan["rows"]):
            rid = rule["id"]
            if row["required"]:
                if row["state"] == "conflict":
                    raise ValueError(f"required config migration conflicts: {rid}")
                if row["state"] == "manual" and rule["kind"] == "materialize":
                    raise ValueError(f"required config migration needs materialization: {rid}")
            if rid in choices:
                choice = choices[rid]
                if choice not in row["choices"]:
                    raise ValueError(f"invalid config migration choice: {rid}")
            elif row["required"] and row["choices"]:
                raise ValueError(f"explicit choice required for config migration: {rid}")
            else:
                choice = None
            if choice == "apply":
                rel = rule["path"]
                _, data, _ = stores[rel]
                _change(data, rule["key"], rule["after"])
                updated[rel] = data
                applied.append(rid)
            else:
                skipped.append(rid)
                if choice in ("keep", "acknowledge"):
                    new_decisions[_sha(_encoded(rule))] = choice

        writes = {rel: (json.dumps(data, indent=2, allow_nan=False) + "\n").encode("ascii")
                  for rel, data in updated.items()}
        ledger_body = _encoded(new_decisions) + b"\n" if decisions != new_decisions else None
        if any(len(body) > FILE_LIMIT for body in writes.values()) or (ledger_body and len(ledger_body) > FILE_LIMIT):
            raise ValueError("config migration output is too large")

        for rel in sorted(updated):
            locks.enter_context(_preference_lock(config / PREFERENCE_LOCKS[rel]))
        for rel in updated:
            if _read(config / rel) != stores[rel][0]:
                raise ValueError(f"config changed since review: {config / rel}")

        backup_root = state / "code-zero/config-backups" / secrets.token_hex(16) if updated else None
        for rel in updated:
            original = stores[rel][0]
            backup = backup_root / rel
            _publish(backup, None, original.body, 0o600, create=True)
            backups.append(str(backup))
        for rel, body in writes.items():
            original = stores[rel][0]
            _publish(config / rel, original, body, original.mode)
        if ledger_body is not None:
            _publish(receipt_path, receipt, ledger_body, 0o600, create=True)
        return {"applied": applied, "skipped": skipped, "backups": backups}
    except OSError as exc:
        raise ValueError(f"could not write config migration or backup: {exc}") from exc
    finally:
        locks.close()
