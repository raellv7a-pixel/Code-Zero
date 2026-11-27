#!/usr/bin/env python3
"""Launch the supervised Style-X runtime from its package or the isolated preview."""

import json
import os
from pathlib import Path
import pwd
import re
import select
import shutil
import stat
import subprocess
import sys
import tempfile
import time


PILOT_ROOT = Path("/opt/ryoku/style-x")


class LaunchError(Exception):
    pass


def absolute_env(name):
    path = Path(os.environ.get(name, ""))
    if not path.is_absolute():
        raise LaunchError(f"{name} must be an explicit absolute path")
    return path


def read_object(path):
    data = json.loads(path.read_bytes())
    if not isinstance(data, dict):
        raise LaunchError(f"{path} must contain a JSON object")
    return data


def staged_payload(root):
    root = root.resolve(strict=True)

    def payload_file(relative):
        path = root / relative
        if not path.is_file() or not path.resolve().is_relative_to(root):
            raise LaunchError(f"missing staged payload file: {path}")
        return path

    if payload_file("VERSION").read_text().strip() != "3.1.2":
        raise LaunchError("expected the staged iNiR 3.1.2 runtime")
    family = read_object(payload_file("modules/iris/plugin.json"))
    if any(family.get(k) != v for k, v in {
        "id": "iris", "kind": "family", "version": "2.33.87", "provides": "modules/iris",
    }.items()):
        raise LaunchError("expected the staged iRiS 2.33.87 family")
    panels = family.get("enabledPanels")
    if not isinstance(panels, list) or "irisBar" not in panels or not all(
        isinstance(panel, str) and panel for panel in panels
    ):
        raise LaunchError("invalid staged iRiS panel manifest")
    for relative, markers in {
        "shell.qml": ("ShellRoot {", "//@ pragma ShellId inir"),
        "qmldir": ("module qs",),
        "ryokuPort/qmldir": ("module qs.ryokuPort", "singleton IrisWm", "singleton IrisDockPins"),
        "modules/iris/bar/IrisBar.qml": ("import qs.ryokuPort", 'target: "iris"',
                                       'WlrLayershell.namespace: "quickshell:iris-chassis"'),
        "services/TaskbarApps.qml": ("import qs.ryokuPort", "IrisDockPins.setPins(next)"),
    }.items():
        text = payload_file(relative).read_text()
        if not all(marker in text for marker in markers):
            raise LaunchError(f"not the assembled Ryoku port: {relative}")
    for relative in ("ryokuPort/IrisWm.qml", "ryokuPort/IrisDockPins.qml",
                     "modules/iris/critical/ShellIrisCriticalPanels.qml",
                     "modules/iris/ShellIrisPanelsImpl.qml"):
        payload_file(relative)
    return root, read_object(payload_file("defaults/config.json")), panels


def owned_dir(path):
    info = path.stat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o022:
        raise LaunchError(f"not a private preview directory: {path}")
    return path


def preview_layout():
    # bwrap is PID 1 with the preview's private /proc. Do not run unattended
    # upstream services in the caller's live process/session environment.
    if Path("/proc/1/exe").resolve(strict=True).name != "bwrap":
        raise LaunchError("managed launch requires the isolated bubblewrap preview")
    home = owned_dir(absolute_env("HOME").resolve(strict=True))
    if home == Path(pwd.getpwuid(os.getuid()).pw_dir).resolve():
        raise LaunchError("HOME must be the preview home, not the login home")
    dirs = {}
    for name in ("CONFIG", "DATA", "CACHE", "STATE"):
        path = absolute_env(f"XDG_{name}_HOME").resolve(strict=True)
        if path == home or not path.is_relative_to(home):
            raise LaunchError(f"XDG_{name}_HOME must be inside the preview HOME")
        dirs[name] = owned_dir(path)
    runtime = owned_dir(absolute_env("XDG_RUNTIME_DIR").resolve(strict=True))
    if stat.S_IMODE(runtime.stat().st_mode) != 0o700 or runtime.is_relative_to("/run/user"):
        raise LaunchError("XDG_RUNTIME_DIR must be the private preview runtime")

    def runtime_socket(path):
        path = path.resolve(strict=True)
        if not path.is_relative_to(runtime) or not path.is_socket() or path.stat().st_uid != os.getuid():
            raise LaunchError(f"not a preview runtime socket: {path}")
        return path

    display = os.environ.get("WAYLAND_DISPLAY", "")
    if not re.fullmatch(r"[A-Za-z0-9_-]+", display):
        raise LaunchError("WAYLAND_DISPLAY must name the nested Wayland socket")
    runtime_socket(runtime / display)
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    if not re.fullmatch(r"[A-Za-z0-9_-]+", signature):
        raise LaunchError("HYPRLAND_INSTANCE_SIGNATURE must name the nested instance")
    runtime_socket(runtime / "hypr" / signature / ".socket.sock")
    for name in ("DBUS_SESSION_BUS_ADDRESS", "DBUS_SYSTEM_BUS_ADDRESS"):
        address = os.environ.get(name, "")
        prefix = f"unix:path={runtime}/"
        if not address.startswith(prefix) or not re.fullmatch(r"[A-Za-z0-9_-]+", address[len(prefix):]):
            raise LaunchError(f"{name} must name a socket in the preview runtime")
        socket = runtime / address[len(prefix):]
        if name == "DBUS_SESSION_BUS_ADDRESS":
            runtime_socket(socket)
        elif os.path.lexists(socket):
            raise LaunchError("preview must not expose a system D-Bus socket")
    return dirs, runtime, signature


def installed_layout():
    runtime = absolute_env("XDG_RUNTIME_DIR")
    if runtime == Path("/run/p"):
        return preview_layout()
    if runtime != Path(f"/run/user/{os.getuid()}") or runtime.resolve(strict=True) != runtime:
        raise LaunchError("pilot requires the local graphical session runtime")
    runtime = owned_dir(runtime)
    if stat.S_IMODE(runtime.stat().st_mode) != 0o700:
        raise LaunchError("pilot requires a private graphical session runtime")
    display = os.environ.get("WAYLAND_DISPLAY", "")
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    for name in (display, signature):
        if not re.fullmatch(r"[A-Za-z0-9_-]+", name):
            raise LaunchError("pilot requires a Wayland display and Hyprland instance")
    for path in (runtime / display, runtime / "hypr" / signature / ".socket.sock"):
        if path.resolve(strict=True) != path or not path.is_socket() or path.stat().st_uid != os.getuid():
            raise LaunchError(f"not an owned graphical session socket: {path}")
    home = absolute_env("HOME")
    config = Path(os.environ.get("XDG_CONFIG_HOME") or home / ".config")
    if not config.is_absolute():
        raise LaunchError("XDG_CONFIG_HOME must be absolute")
    config.mkdir(parents=True, exist_ok=True)
    return {"CONFIG": owned_dir(config.resolve(strict=True))}, runtime, signature


def create_once(path, text):
    """Publish a complete private file without replacing an existing file."""
    if os.path.lexists(path):
        return
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as stream:
            stream.write(text)
        try:
            os.link(tmp, path)
        except FileExistsError:
            pass
    finally:
        os.unlink(tmp)


def overlay(base, prefs):
    for key, value in prefs.items():
        previous = base.get(key)
        if isinstance(previous, dict) and isinstance(value, dict):
            overlay(previous, value)
        else:
            base[key] = value


def prepare_xdg(dirs, defaults, panels, *, installed):
    config = dirs["CONFIG"] / ("ryoku/style-x" if installed else "illogical-impulse") / "config.json"
    first_run = None if installed else dirs["STATE"] / "quickshell/user/first_run.txt"
    paths = [(config, "CONFIG")]
    if first_run is not None:
        paths.append((first_run, "STATE"))
    for path, kind in paths:
        if path.resolve() != path or not path.is_relative_to(dirs[kind]):
            raise LaunchError(f"not a canonical Style-X profile path: {path}")
    if not os.path.lexists(config):
        settings = dirs["CONFIG"] / "ryoku/shell.json"
        if settings.exists():
            if settings.resolve() != settings:
                raise LaunchError(f"not a canonical preview settings file: {settings}")
            prefs = read_object(settings).get("inir", {})
            if not isinstance(prefs, dict) or not isinstance(prefs.get("iris", {}), dict):
                raise LaunchError("preview shell.json inir.iris must be an object")
            overlay(defaults.setdefault("iris", {}), prefs.get("iris", {}))
        defaults.update(panelFamily="iris", enabledPanels=panels, knownPanels=panels)
        defaults.setdefault("bootGreeting", {})["enable"] = False
        defaults.setdefault("conflictKiller", {}).update(autoKillTrays=False, autoKillNotificationDaemons=False)
        create_once(config, json.dumps(defaults, indent=2) + "\n")
    config_value = read_object(config)
    enabled = config_value.get("enabledPanels")
    if config_value.get("panelFamily") != "iris" or not isinstance(enabled, list) or "irisBar" not in enabled:
        raise LaunchError(f"{config} does not enable the iRiS chassis; leaving it unchanged")
    conflicts = config_value.get("conflictKiller", {})
    if not isinstance(conflicts, dict) or any(conflicts.get(k) for k in ("autoKillTrays", "autoKillNotificationDaemons")):
        raise LaunchError(f"{config} enables killing other services; leaving it unchanged")
    if first_run is not None:
        create_once(first_run, "Isolated preview; skip upstream onboarding.\n")
    return config.parent


def readiness_fd(runtime):
    path = absolute_env("RYOKU_SHIMA_READY_FILE")
    if path.parent.resolve(strict=True) != runtime or not path.name.startswith("ryoku-shima-ready-"):
        raise LaunchError("expected a daemon readiness file directly in the preview runtime")
    fd = os.open(path, os.O_WRONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    info = os.fstat(fd)
    if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o600
            or info.st_nlink != 1 or info.st_size != 0):
        os.close(fd)
        raise LaunchError("expected a private empty daemon readiness file")
    return fd


def query(argv, env):
    result = subprocess.run(argv, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, check=True, timeout=1)
    return json.loads(result.stdout)


def chassis_present(hyprctl, env):
    layers = query(hyprctl, env)
    return any(surface["namespace"] == "quickshell:iris-chassis" and surface["w"] > 0 and surface["h"] > 0
               for output in layers.values() for level in output["levels"].values() for surface in level)


def await_chassis(pid, pidfd, ready, qs, hyprctl, env):
    poll = select.poll()
    poll.register(pidfd, select.POLLIN)
    deadline = time.monotonic() + 25  # The daemon owns the 30s startup deadline and fallback.
    while not poll.poll(0) and time.monotonic() < deadline:
        try:
            # Hyprland and the shell have sibling PID namespaces. Match the
            # actual shell PID through QS IPC, and require a new chassis on the
            # same dedicated display, not just a successful family handler.
            status = query([qs, "ipc", "--pid", str(pid), "call", "iris", "status"], env)
            if (isinstance(status, dict) and isinstance(status.get("islandExpanded"), bool)
                    and chassis_present(hyprctl, env) and not poll.poll(0)):
                os.write(ready, f"{pid}\n".encode())
                return
        except (subprocess.SubprocessError, ValueError):
            pass  # The instance, handler or layer can still be coming up.
        if poll.poll(150):
            return
    if not poll.poll(0):
        print("iris-dev: managed Quickshell did not answer with a mapped iRiS chassis", file=sys.stderr)


def exec_managed(root, ready, qs, hyprctl, env):
    pid = os.getpid()
    pidfd = os.pidfd_open(pid)
    child = os.fork()
    if child == 0:
        try:
            # The private PID 1 reaps the observer; it never leaves the
            # daemon's process group and stops when the exact qs process exits.
            if os.fork() != 0:
                os._exit(0)
            await_chassis(pid, pidfd, ready, qs, hyprctl, env)
        except (OSError, AttributeError, KeyError, TypeError) as err:
            print(f"iris-dev: readiness observer: {err}", file=sys.stderr)
            os._exit(1)
        os._exit(0)
    _, status = os.waitpid(child, 0)
    os.close(pidfd)
    os.close(ready)
    if status != 0:
        raise LaunchError("could not start readiness observer")
    # Preserve the daemon's child PID and group. The daemon can reap this qs
    # directly and keeps ownership of the readiness file and its cleanup.
    os.execve(qs, [qs, "-p", str(root)], env)


def main():
    args = sys.argv[1:]
    if args == ["--help"]:
        print(__doc__)
        return
    if args not in ([], ["--root"]):
        raise LaunchError("usage: iris-dev.py [--root]")
    installed = Path(__file__).resolve().parent == PILOT_ROOT
    root, defaults, panels = staged_payload(PILOT_ROOT if installed else absolute_env("RYOKU_IRIS_DEV_ROOT"))
    if args:
        print(root)
        return
    if os.environ.get("RYOKU_SHIMA_MANAGED") != "1":
        raise LaunchError("only the Code-Zero shell daemon may launch this runtime")
    dirs, runtime, signature = installed_layout() if installed else preview_layout()
    ready = readiness_fd(runtime)
    qs = shutil.which("qs")
    hyprctl = shutil.which("hyprctl")
    if not qs or not hyprctl:
        raise LaunchError("Style-X requires qs and hyprctl")
    env = os.environ.copy()
    for name in ("DISPLAY", "WAYLAND_SOCKET", "QS_CONFIG_PATH", "QS_CONFIG_NAME", "QS_MANIFEST", "NIRI_SOCKET"):
        env.pop(name, None)
    env.update(INIR_RUNTIME_DIR=str(root), INIR_SYSTEM_RUNTIME_DIR=str(root), INIR_NO_CLI="1",
               INIR_DISABLE_HOT_RELOAD="1", QS_DISABLE_POLKIT="1", QT_QPA_PLATFORM="wayland")
    hyprctl = [hyprctl, "-i", signature, "-j", "layers"]
    if chassis_present(hyprctl, env):
        raise LaunchError("this display already has a mapped Style-X chassis")
    config_dir = prepare_xdg(dirs, defaults, panels, installed=installed)
    env["RYOKU_STYLE_X_CONFIG_DIR"] = str(config_dir)
    exec_managed(root, ready, qs, hyprctl, env)


if __name__ == "__main__":
    try:
        main()
    except (LaunchError, OSError, ValueError, subprocess.SubprocessError) as err:
        sys.exit(f"iris-dev: {err}")
