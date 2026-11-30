# SPDX-License-Identifier: GPL-3.0-or-later
"""Style-X adapter for the VoxType CLI. Never opens an audio device."""

import fcntl
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from style_x_voice import ShortcutError, bind


HOME = Path.home()
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config")
RUNTIME = Path(os.environ["XDG_RUNTIME_DIR"]) / "voxtype"
PREFERENCES = CONFIG / "ryoku/style-x-voice.json"
UNIT = ("systemctl", "--user", "voxtype.service")
# Curated surface. In particular, don't send secrets, replacement rules,
# shell commands, endpoints, history or transcribed text to QML.
KEYS = frozenset("""
    engine state_file hotkey.enabled hotkey.mode hotkey.key tray.enabled osd.enabled
    audio.device audio.max_duration_secs audio.feedback.enabled audio.pause_media
    audio.keep_failed_recordings audio.dead_input.enabled
    audio.external_trigger_silence_timeout_secs audio.external_trigger_speech_threshold_dbfs
    vad.enabled vad.backend vad.threshold vad.min_speech_duration_ms
    output.mode output.file_path output.file_mode output.auto_submit
    output.fallback_to_clipboard output.keep_undelivered_text output.restore_clipboard
    output.notification.on_recording_start output.notification.on_recording_stop
    output.notification.on_transcription output.notification.on_no_speech
    text.language text.spoken_punctuation text.filter_filler_words text.punctuation_casing
    text.collapse_restarts text.repair_sentence_breaks text.format_numbers
    history.enabled history.paused history.retention_days history.record_app history.record_window_title
""".split())
ENGINE_FIELDS = frozenset("model language translate threads gpu_isolation gpu_device gguf_backend device on_demand_loading mode".split())
ENGINES = frozenset("whisper parakeet moonshine sensevoice paraformer dolphin omnilingual cohere gguf openvino".split())
SETTINGS = {"shortcut": "", "showIsland": True, "showWaveform": True}


class Refused(Exception):
    """A frontend-safe error identifier, never command output."""


def run(args, *, timeout=8):
    try:
        return subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, text=True,
                              timeout=timeout, check=False)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise Refused("command") from exc


def query(args, fallback):
    try:
        result = run(args)
        return json.loads(result.stdout) if result.returncode == 0 else fallback
    except (Refused, ValueError):
        return fallback


def writable_cli(command, config_path):
    """Shadow a distro config on first edit without changing its values or comments."""
    user_path = CONFIG / "voxtype/config.toml"
    if len(command) > 1 or not config_path or Path(config_path) == user_path or user_path.exists():
        return command
    inherited = Path(config_path)
    if not inherited.is_file():
        return command
    user_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=user_path.parent, delete=False) as tmp:
        try:
            with inherited.open("rb") as source:
                shutil.copyfileobj(source, tmp)
            tmp.close()
            try:
                os.link(tmp.name, user_path)
            except FileExistsError:
                pass  # An external editor created the user config first.
        finally:
            Path(tmp.name).unlink(missing_ok=True)
    return ["voxtype", "--config", str(user_path)]


def manager(*args):
    return (*UNIT[:2], *args, UNIT[-1])


def unit_info():
    try:
        result = run(manager("show", "-p", "LoadState", "-p", "UnitFileState", "-p", "MainPID"))
        if result.returncode == 0:
            return dict(line.split("=", 1) for line in result.stdout.splitlines() if "=" in line)
    except Refused:
        pass
    return {}


def preferences():
    try:
        saved = json.loads(PREFERENCES.read_text())
        if not isinstance(saved, dict):
            return SETTINGS.copy()
        return {key: saved.get(key, default) if type(saved.get(key)) is type(default) else default
                for key, default in SETTINGS.items()}
    except (ValueError, OSError, TypeError):
        return SETTINGS.copy()


def store(prefs):
    PREFERENCES.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=PREFERENCES.parent, delete=False) as tmp:
        try:
            json.dump(prefs, tmp)
            tmp.close()
            os.replace(tmp.name, PREFERENCES)
        finally:
            Path(tmp.name).unlink(missing_ok=True)


def active_pid():
    try:
        pid = int((RUNTIME / "pid").read_text().strip())
        # Validate stale PID files without signalling anything.
        exe = Path(os.readlink(f"/proc/{pid}/exe")).name
        return pid if pid > 0 and exe.startswith("voxtype") else 0
    except (OSError, ValueError):
        return 0


def cli(pid):
    # CLI and status must follow a daemon explicitly started against a custom
    # config. Leave all other command-line/environment overrides to VoxType.
    try:
        args = Path(f"/proc/{pid}/cmdline").read_bytes().decode(errors="replace").split("\0")[1:]
        for i, arg in enumerate(args):
            if arg.startswith("--config=") or arg.startswith("-c="):
                path = arg.split("=", 1)[1]
            elif arg in ("--config", "-c") and i + 1 < len(args):
                path = args[i + 1]
            else:
                continue
            candidate = Path(path)
            if not candidate.is_absolute():
                candidate = Path(f"/proc/{pid}/cwd") / candidate
            return ["voxtype", "--config", str(candidate.resolve())]
    except OSError:
        pass
    return ["voxtype"]


def status(command):
    return query([*command, "status", "--format", "json", "--extended"], {})


def state_path(value):
    if value == "disabled":
        return ""
    if value in ("auto", None):
        return str(RUNTIME / "state")
    return str(Path(value).expanduser().absolute())


def exposed_schema(document):
    return {entry["key"]: {k: entry[k] for k in ("value", "type", "choices", "min", "max", "restart_required", "open") if k in entry}
            for entry in document.get("keys", []) if entry.get("compiled") and (
                entry["key"] in KEYS or (entry.get("engine") in ENGINES and entry["key"].split(".")[-1] in ENGINE_FIELDS))}


def snapshot():
    installed = shutil.which("voxtype") is not None
    pid = active_pid() if installed else 0
    command = cli(pid)
    document = query([*command, "config", "schema", "--json"], {}) if installed else {}
    schema = exposed_schema(document)
    engines = query([*command, "info", "engines", "--json"], []) if schema else []
    supported = {entry["name"] for entry in engines if entry.get("compiled")}
    catalogue = query([*command, "info", "models", "--json"], {}).get("engines", {}) if schema else {}
    models = [{"engine": engine, **{k: model[k] for k in ("name", "installed", "downloadable", "download_arg", "license", "languages") if k in model}}
              for engine, entry in catalogue.items() if engine in supported and engine in ENGINES
              for model in entry.get("models", [])]
    state = status(command) if installed else {}
    unit = unit_info() if installed else {}
    return dict(installed=installed, pid=pid, bridge=bool(shutil.which("voxtype-audio-bridge")),
                config=str(document.get("config_path") or CONFIG / "voxtype/config.toml"),
                version=document.get("voxtype_version", ""), schema=schema, models=models,
                engines=sorted(supported & ENGINES),
                devices=query([*command, "info", "devices", "--json"], []) if schema else [],
                variants=[entry["variant"] for entry in query([*command, "info", "variants", "--json"], {}).get("variants", [])
                          if entry.get("installed") and entry.get("runs_on_this_cpu")] if schema else [],
                accel=query([*command, "info", "accel", "--json"], {}).get("state", "") if pid and schema else "",
                statePath=state_path(schema.get("state_file", {}).get("value")),
                runtime={k: state[k] for k in ("class", "model", "backend", "device", "meeting_active") if k in state},
                unit=unit.get("LoadState") == "loaded", managed=pid != 0 and str(pid) == unit.get("MainPID"),
                autostart=unit.get("UnitFileState") in ("enabled", "enabled-runtime"),
                pending=pending_pid() == pid and pid != 0,
                preferences=preferences())


def pending_pid():
    try:
        return int((RUNTIME / "style-x-pending").read_text())
    except (OSError, ValueError):
        return 0


def mark_pending(pid):
    if pid:
        (RUNTIME / "style-x-pending").write_text(str(pid))


def idle(pid, command):
    if not pid:
        return True
    state = status(command)
    return state.get("class") == "idle" and not state.get("meeting_active", False)


def checked(args, error, *, timeout=8):
    if run(args, timeout=timeout).returncode:
        raise Refused(error)


def change(args):
    verb, *values = args
    pid = active_pid()
    command = cli(pid)
    if verb == "unbind":
        bind("", "")
        return {}
    if verb == "record":
        if values not in (["start"], ["stop"], ["toggle"], ["cancel"]):
            raise Refused("command")
        checked([*command, "record", values[0]], "record")
        return {}
    if verb == "diagnose":
        result = run([*command, "config", "validate-selection"])
        # Validation can name a local model path. Report only its result.
        return {"valid": result.returncode == 0}
    prefs = preferences()
    if verb == "preference":
        key, value = values
        if key not in ("showIsland", "showWaveform"):
            raise Refused("command")
        prefs[key] = value == "true"
        store(prefs)
        return {}
    document = query([*command, "config", "schema", "--json"], {})
    schema = exposed_schema(document)
    mode = schema.get("hotkey.mode", {}).get("value", "push_to_talk")
    if verb == "bind":
        desired = prefs["shortcut"] if (not schema.get("hotkey.enabled", {}).get("value", True)
                                       and schema.get("state_file", {}).get("value") != "disabled"
                                       and not (pid and pending_pid() == pid)) else ""
        bind(desired, mode)
        return {"bound": desired}
    if verb == "shortcut":
        chord, = values
        if chord:
            if schema.get("hotkey.enabled", {}).get("value", True) or (pid and pending_pid() == pid):
                raise Refused("shortcut-hotkey")
            if not schema or schema.get("state_file", {}).get("value") == "disabled":
                raise Refused("shortcut-state")
        bind(chord, mode)
        prefs["shortcut"] = chord
        store(prefs)
        return {"bound": chord}
    if verb in ("start", "stop", "apply", "enable", "disable"):
        unit = unit_info()
        if unit.get("LoadState") != "loaded" or (pid and str(pid) != unit.get("MainPID")):
            raise Refused("service-external")
        if verb in ("enable", "disable"):
            checked(manager(verb), "service")
            return {}
        if verb == "apply" and not pid:
            return {}
        action = {"apply": "restart", "start": "start", "stop": "stop"}[verb]
        if action != "stop":
            validate = [*command, "config", "validate-selection"]
            if pid:
                if not idle(pid, command):
                    raise Refused("busy")
                validate.append("--require-idle")
            checked(validate, "selection")
        if not idle(pid, command):
            raise Refused("busy")
        checked(manager(action), "service", timeout=25)
        return {}
    if verb == "setup-service":
        if pid or unit_info().get("LoadState") == "loaded":
            raise Refused("service-external")
        checked([*command, "setup", "systemd"], "service", timeout=15)
        return {}
    if verb == "advanced":
        # GPU package/binary selection stays in VoxType's official TUI and
        # authentication flow. No privileged operation is dispatched by QML.
        os.execvp("ryoku-app", ["ryoku-app", "terminal", "--", *command, "configure"])
    if verb == "select":
        engine, model = values
        if engine not in ENGINES or not model or model.startswith("-"):
            raise Refused("selection")
        command = writable_cli(command, document.get("config_path"))
        checked([*command, "config", "select-model", engine, model], "selection")
        mark_pending(pid)
        return {}
    if verb in ("set", "unset"):
        key = values[0]
        if key not in schema or key == "engine" or key.endswith(".model") or key == "state_file":
            raise Refused("setting")
        if key == "hotkey.enabled" and prefs["shortcut"] and (verb == "unset" or values[1] == "true"):
            raise Refused("shortcut-enabled")
        if verb == "set" and str(schema[key].get("value")).lower() == values[1].lower() and schema[key].get("type") in ("bool", "enum"):
            return {}
        command = writable_cli(command, document.get("config_path"))
        checked([*command, "config", verb, *values], "setting")
        native_mode = key == "hotkey.mode" and schema.get("hotkey.enabled", {}).get("value") is False
        if schema[key].get("restart_required") and not native_mode:
            # Do not let a release binding vanish while a recording is active.
            mark_pending(pid)
        return {}
    raise Refused("command")


def main(args):
    try:
        if args == ["snapshot"]:
            result = snapshot()
        else:
            RUNTIME.mkdir(mode=0o700, parents=True, exist_ok=True)
            with (RUNTIME / "style-x-control.lock").open("a") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                result = change(args)
        print(json.dumps(result))
        return 0
    except (Refused, ShortcutError, OSError, ValueError) as exc:
        print(json.dumps({"error": str(exc) if isinstance(exc, (Refused, ShortcutError)) else "command"}))
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
