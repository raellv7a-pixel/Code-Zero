#!/usr/bin/env python3
"""Run the checkout Style-X shell in an isolated, DP-2-only Hyprland preview."""

import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import select
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import tarfile
import tempfile
import time

REPO = Path(__file__).resolve().parents[3]
WORK = REPO / "local/iris-preview"
BUILD = WORK / "build"
CURRENT = WORK / "current"
HOST_OUTPUT = "DP-2"
NESTED_OUTPUT = "WAYLAND-1"
HEADLESS_OUTPUT = "STYLE-X-HEADLESS"
HEADLESS_MODE = (1920, 1080, 60)
NESTED_SOCKET = "style-x-display"
NESTED_RUNTIME = "/run/p"
SYSTEM_ENV = {"PATH": "/usr/bin", "LANG": "C.UTF-8"}
SIGNATURE = re.compile(r"[A-Za-z0-9_-]+")
WORKSPACE = re.compile(r"[a-z][a-z0-9-]{0,31}")
ADDRESS = re.compile(r"0x[0-9a-fA-F]+")


def select_workspace(name):
    global WORK, BUILD, CURRENT
    if name is not None and not WORKSPACE.fullmatch(name):
        raise PreviewError("invalid preview workspace name")
    WORK = REPO / "local/iris-preview"
    if name:
        WORK = WORK / "spaces" / name
    BUILD, CURRENT = WORK / "build", WORK / "current"


def internal_run(path):
    run = Path(path).resolve()
    default = REPO / "local/iris-preview"
    if run.parent.parent == default / "spaces":
        select_workspace(run.parent.name)
    if run.parent != WORK or not re.fullmatch(r"run-[a-z0-9_]+", run.name):
        raise PreviewError("invalid preview run directory")
    return run

HYPR_CONFIG = '''hl.monitor({ output = "WAYLAND-1", mode = "preferred", position = "0x0", scale = 1 })
hl.config({
    xwayland = { enabled = false },
    misc = { disable_hyprland_logo = true, disable_splash_rendering = true, force_default_wallpaper = 0 },
    decoration = { blur = { enabled = true, size = 8, passes = 2 } },
})
-- Load only the isolated provider's persisted overrides, after the preview defaults.
for _, name in ipairs({ "monitors", "settings", "modules.window_privacy" }) do
    if package.searchpath(name, package.path) then
        require(name)
    end
end
require("modules.binds")
require("modules.record")
'''

# Load actual visual/input modules, not login hooks for physical devices,
# host services or updates. Private services are started by the controller.
LAB_HYPR_CONFIG = '''require("modules.quirks")
require("modules.render")
require("modules.input")
require("modules.touchpad")
require("modules.misc")
require("modules.decoration")
require("modules.animations")
require("modules.binds")
require("modules.resize")
require("modules.record")
require("modules.ryoshot")
require("modules.window_rules")
hl.monitor({ output = "WAYLAND-1", mode = "preferred", position = "0x0", scale = 1 })
hl.config({ xwayland = { enabled = false } })
for _, name in ipairs({ "monitors", "settings", "modules.window_privacy", "user" }) do
    if package.searchpath(name, package.path) then
        require(name)
    end
end
'''

BUS_CONFIG = '''<busconfig>
  <type>session</type>
  <listen>unix:path=/run/p/bus</listen>
  <auth>EXTERNAL</auth>
  <standard_session_servicedirs/>
  <policy context="default">
    <allow send_destination="*"/>
    <allow receive_sender="*"/>
    <allow own="*"/>
  </policy>
</busconfig>
'''

# The private socket is shared only by this lab's clients. Legacy access
# classifies some sandboxed clients as untrusted before WirePlumber can start.
LAB_PIPEWIRE_CONFIG = '''context.properties = { module.access = false }
context.modules = [
    { name = libpipewire-module-access
      args = { access.socket = { pipewire-0 = "unrestricted", pipewire-0-manager = "unrestricted" } } }
]
context.objects = [
    { factory = adapter
      args = {
        factory.name = support.null-audio-sink
        node.name = code-zero-lab-output
        node.description = "Saída virtual do laboratório"
        media.class = Audio/Sink
        audio.position = [ FL FR ]
      } }
]
'''


class PreviewError(Exception):
    pass


def save_json(path, value):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(value, indent=2) + "\n")
    tmp.replace(path)


def load_json(path):
    return json.loads(path.read_text())


def socket_exists(path):
    try:
        return stat.S_ISSOCK(path.stat().st_mode)
    except FileNotFoundError:
        return False


def query(argv, env=SYSTEM_ENV):
    result = subprocess.run(argv, env=env, capture_output=True, text=True, timeout=4)
    if result.returncode:
        raise PreviewError(result.stderr.strip() or result.stdout.strip() or f"{argv[0]} failed")
    return result.stdout.strip()


def await_value(message, getter, seconds=12):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        value = getter()
        if value:
            return value
        time.sleep(0.08)
    raise PreviewError(message)


def build_checkout(log, upstream):
    home = BUILD / "home"
    (BUILD / "bin").mkdir(parents=True, exist_ok=True)
    home.mkdir(exist_ok=True)
    env = SYSTEM_ENV | {
        "HOME": str(home), "XDG_CACHE_HOME": str(BUILD / "cache"),
        "GOCACHE": str(BUILD / "go-cache"), "GOMODCACHE": str(BUILD / "go-mod"),
        "GOWORK": "off",
        "GOTOOLCHAIN": "local", "GOPROXY": "off", "GOSUMDB": "off", "GOENV": "off",
        "CMAKE_BUILD_PARALLEL_LEVEL": str(min(os.cpu_count() or 1, 8)),
        "RYOKU_BLOBS_BUILD": str(BUILD / "blobs"),
    }
    builds = [
        (REPO / "ryoku/shell/ipc", ".", "ryoku-shell"),
        (REPO / "ryoku/wm", "./hyprland", "ryoku-wm-hyprland"),
    ]
    if upstream:
        builds += [
            (REPO / "ryoku/shell/ryogami/daemon", ".", "ryogami"),
            (REPO / "ryoku/hub/backend", ".", "ryoku-hub"),
            (REPO / "ryoku/apps/ryostore/backend", ".", "ryostore"),
        ]
    for cwd, package, binary in builds:
        subprocess.run(["go", "build", "-mod=vendor", "-o", BUILD / "bin" / binary, package],
                       cwd=cwd, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
    qml = BUILD / "qml"
    for script in ("shell/plugin/build.sh", "ui/install.sh", "shell/framebars/install.sh",
                   "shell/quickshell/plugins/kit/install.sh"):
        subprocess.run(["bash", REPO / "ryoku" / script, qml],
                       env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
    subprocess.run(["bash", REPO / "ryoku/i18n/tools/install.sh", BUILD / "data"],
                   env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
    shutil.copytree(REPO / "ryoku/wm/hyprland/qml", qml / "Ryoku/Wm/Hyprland", dirs_exist_ok=True)
    if upstream:
        env["RYOGAMI_PICKER_BUILD"] = str(BUILD / "ryogami-picker")
        headers = BUILD / "build-deps/usr/include"
        if (headers / "vulkan/vulkan.h").is_file():
            env.update(CPLUS_INCLUDE_PATH=str(headers), CMAKE_INCLUDE_PATH=str(headers))
        subprocess.run(["bash", REPO / "ryoku/shell/ryogami/picker/build.sh", qml],
                       env=env, stdout=log, stderr=subprocess.STDOUT, check=True)


def sandbox(run, *, signature=None, host_wayland=None):
    # Separate mount/PID/net namespaces stop the daemon's /proc stray cleanup,
    # runtime sockets, helpers and D-Bus clients from reaching the live desktop.
    argv = ["bwrap", "--unshare-user", "--disable-userns", "--unshare-ipc", "--unshare-pid",
            "--unshare-net", "--unshare-uts", "--new-session", "--die-with-parent", "--clearenv",
            "--ro-bind", "/usr", "/usr", "--ro-bind", "/etc", "/etc", "--ro-bind", "/sys", "/sys",
            "--symlink", "usr/bin", "/bin", "--symlink", "usr/lib", "/lib", "--symlink", "usr/lib", "/lib64",
            "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp", "--tmpfs", "/run",
            "--bind", run / "runtime", NESTED_RUNTIME, "--bind", run / "home", "/home/preview",
            "--bind", run / "scratch", "/preview",
            "--ro-bind", REPO / "ryoku", "/checkout/ryoku", "--ro-bind", BUILD, "/build",
            "--chdir", "/home/preview"]
    installed = run / "scratch/installed"
    if installed.is_symlink():
        argv += ["--ro-bind", installed / "opt/ryoku", "/opt/ryoku",
                 "--ro-bind", installed / "usr/bin", "/installed/bin"]
        for source, target in (
            ("usr/lib/qt6/qml", "/installed/qml"),
            ("usr/lib/code-zero", "/installed/lib/code-zero"),
            ("usr/share/ryoku/config", "/installed/config"),
        ):
            if (installed / source).is_dir():
                argv += ["--ro-bind", installed / source, target]
        offline = run / "scratch/release-assets"
        if offline.is_symlink() and signature:
            argv += ["--ro-bind", installed, "/target", "--ro-bind", offline, "/assets",
                     "--ro-bind", REPO / "release/repo/qa/style-x-pacman-lab.py", "/preview/pacman-lab.py",
                     "--ro-bind", run / "home/.local/bin/code-zero-update", "/usr/bin/code-zero-update"]
    if (run / "lab").is_file():
        argv += ["--ro-bind", REPO / "system/hardware/audio", "/checkout/system/hardware/audio"]
    if (run / "scratch/pilot/launch").is_file():
        argv += ["--ro-bind", run / "scratch/pilot", "/opt/ryoku/style-x"]
    # Only render devices, never card/seat devices. The preview cannot take KMS.
    for node in sorted(Path("/dev/dri").glob("renderD*")):
        argv += ["--dev-bind", node, node]
    path = "/home/preview/.local/bin:/build/bin:/usr/bin" if (run / "lab").is_file() else "/build/bin:/usr/bin"
    if installed.is_symlink():
        path = "/installed/bin:" + path
    if (run / "scratch/release-assets").is_symlink():
        path = "/home/preview/.local/bin:" + path
    env = {
        "PATH": path, "LANG": "C.UTF-8", "HOME": "/home/preview",
        "XDG_CONFIG_HOME": "/home/preview/.config", "XDG_DATA_HOME": "/home/preview/.local/share",
        "XDG_CACHE_HOME": "/home/preview/.cache", "XDG_STATE_HOME": "/home/preview/.local/state",
        "XDG_CONFIG_DIRS": "/etc/xdg", "XDG_DATA_DIRS": "/usr/share", "XDG_RUNTIME_DIR": NESTED_RUNTIME,
        "XDG_SESSION_TYPE": "wayland", "XDG_CURRENT_DESKTOP": "Hyprland", "XDG_SESSION_DESKTOP": "Hyprland",
        "DBUS_SESSION_BUS_ADDRESS": f"unix:path={NESTED_RUNTIME}/bus",
        "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={NESTED_RUNTIME}/no-system-bus",
        "WAYLAND_DISPLAY": NESTED_SOCKET, "QT_QPA_PLATFORM": "wayland", "QML_IMPORT_PATH": "/build/qml",
        "RYOKU_SHELL_DIR": "/checkout/ryoku/shell", "RYOKU_WM": "hyprland",
        "RYOKU_I18N_DIR": "/build/data/ryoku/i18n",
        "HYPRLAND_NO_SD_VARS": "1", "HYPRLAND_NO_SD_NOTIFY": "1", "HYPRLAND_NO_SD_TARGET": "1",
        "RYOGAMI_SHELL_QML": "/checkout/ryoku/shell/ryogami/picker/shell.qml",
    }
    if installed.is_symlink() and (installed / "usr/lib/qt6/qml").is_dir():
        env["QML_IMPORT_PATH"] = "/installed/qml:/build/qml"
    if installed.is_symlink() and (installed / "usr/share/ryoku/config").is_dir():
        env["RYOKU_CONFIG_BASE"] = "/installed/config"
    if (run / "lab").is_file():
        env["PULSE_SERVER"] = f"unix:{NESTED_RUNTIME}/pulse/native"
        env["GSK_RENDERER"] = "gl"
    if signature and (run / "scratch/upstream/shell.qml").is_file():
        env.update(RYOKU_IRIS_DEV_ROOT="/preview/upstream",
                   RYOKU_IRIS_DEV_LAUNCHER="/checkout/ryoku/wm/hyprland/style-x-launch.py")
    if signature and any((run / "scratch" / root).is_dir() for root in ("upstream", "pilot", "installed")):
        env["QML_IMPORT_PATH"] += ":/checkout/ryoku/shell/quickshell"
    if signature:
        env["HYPRLAND_INSTANCE_SIGNATURE"] = signature
    if host_wayland:
        # Only the compositor gets the parent Wayland socket, not the shell.
        argv += ["--ro-bind", host_wayland, "/run/parent-wayland"]
        env["WAYLAND_DISPLAY"] = "/run/parent-wayland"
        if token := os.environ.get("HL_EXEC_RULE_TOKEN"):
            env["HL_EXEC_RULE_TOKEN"] = token
    for name, value in env.items():
        argv += ["--setenv", name, value]
    if signature and (run / "lab").is_file() and not host_wayland:
        return [sys.executable, str(Path(__file__).resolve()), "_lab_client", str(run), *argv]
    return argv


def launch_logged(argv, logfile, **kwargs):
    with logfile.open("ab") as log:
        return subprocess.Popen(argv, env=SYSTEM_ENV, stdin=subprocess.DEVNULL,
                                stdout=log, stderr=subprocess.STDOUT, **kwargs)


def end_process(process):
    # Killing the bwrap monitor tears down its PID namespace, including helpers.
    if process and process.poll() is None:
        process.kill()
        process.wait()


def pid_exited(pidfd, timeout=0):
    poll = select.poll()
    poll.register(pidfd, select.POLLIN)
    return bool(poll.poll(timeout))


def process_start(pid):
    # /proc/PID/stat comm can contain whitespace or parentheses.
    return Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[19]


def launch_lab_bus(run, command):
    rd, wr = os.pipe()
    with os.fdopen(rd) as info:
        try:
            bus = launch_logged(sandbox(run) + ["--info-fd", str(wr), *command],
                                run / "dbus.log", pass_fds=(wr,))
        finally:
            os.close(wr)
        try:
            pid = json.load(info)["child-pid"]
            save_json(run / "lab-bus.json", {"pid": pid, "start": process_start(pid)})
        except BaseException:
            end_process(bus)
            raise
    return bus


def lab_client(run, argv):
    # D-Bus and PipeWire need real peer PIDs. Only the private desktop
    # clients join the bus namespace; Hyprland keeps the host display mount.
    if run.parent != WORK or not (run / "lab").is_file():
        raise PreviewError("invalid desktop lab")
    bus = load_json(run / "lab-bus.json")
    pid = bus["pid"]
    with os.fdopen(os.pidfd_open(pid), "rb") as peer:
        if pid_exited(peer.fileno()) or process_start(pid) != bus["start"]:
            raise PreviewError("desktop lab bus is no longer running")
        namespace = os.open(f"/proc/{pid}/ns/pid", os.O_RDONLY)
        owner = fcntl.ioctl(namespace, 0xB701)  # NS_GET_USERNS
        restricted = os.open(f"/proc/{pid}/ns/user", os.O_RDONLY)
        for fd in (owner, restricted, namespace):
            os.set_inheritable(fd, True)
        if pid_exited(peer.fileno()):
            raise PreviewError("desktop lab bus exited")
        for option in ("--unshare-user", "--unshare-pid", "--disable-userns"):
            argv.remove(option)
        os.execv("/usr/bin/bwrap", ["bwrap", "--userns", str(owner),
                 "--userns2", str(restricted), "--pidns", str(namespace),
                 "--assert-userns-disabled", *argv[1:]])


def compositor(run):
    """Spawn only Hyprland as namespace PID 1; bwrap gives us its exact host PID."""
    meta = load_json(run / "meta.json")
    with os.fdopen(os.pidfd_open(meta["controller"]), "rb") as owner:
        if process_start(meta["controller"]) != meta["controllerStart"] or pid_exited(owner.fileno()):
            raise PreviewError("preview controller has already exited")
        rd, wr = os.pipe()
        proc = None
        try:
            with os.fdopen(rd) as info:
                try:
                    proc = launch_logged(sandbox(run, host_wayland=meta["hostWayland"]) + [
                        "--as-pid-1", "--info-fd", str(wr), "--", "Hyprland",
                        "--config", "/home/preview/.config/hypr/hyprland.lua",
                    ], run / "compositor.log", pass_fds=(wr,))
                finally:
                    os.close(wr)
                pid = json.load(info)["child-pid"]
            save_json(run / "compositor.json", {"pid": pid, "start": process_start(pid)})
            while proc.poll() is None and not pid_exited(owner.fileno(), 150):
                pass
            return proc.returncode or 0
        finally:
            end_process(proc)


def hostctl(meta, *args):
    return query(["hyprctl", "-i", meta["hostSignature"], *args],
                 SYSTEM_ENV | {"XDG_RUNTIME_DIR": meta["hostRuntime"]})


def host_json(meta, *command):
    return json.loads(hostctl(meta, "-j", *command))


def host_monitor(meta):
    monitors = host_json(meta, "monitors", "all")
    target = [m for m in monitors if m["name"] == HOST_OUTPUT and not m.get("disabled") and m.get("dpmsStatus", True)]
    if (len(target) != 1 or target[0].get("mirrorOf", "none") not in ("none", "")
            or any(m.get("mirrorOf") == str(target[0]["id"]) for m in monitors)):
        raise PreviewError(f"{HOST_OUTPUT} must be an active host output with no mirroring")
    return target[0]


def preview_client(meta, pid):
    matches = [w for w in host_json(meta, "clients") if w.get("pid") == pid and w.get("mapped") and not w.get("hidden")]
    if len(matches) > 1:
        raise PreviewError("preview PID owns more than one mapped host window; refusing to move it")
    return matches[0] if matches else None


def lua_str(value):
    return json.dumps(str(value), ensure_ascii=False)


def move_to_dp2(meta, pid, original, original_monitor):
    if not preview_client(meta, pid):
        raise PreviewError("preview PID no longer owns a mapped window")
    host_monitor(meta)
    # The move and possible focus restoration run in one IPC evaluation: the
    # user cannot change focus between checking the preview and restoring it.
    # The dispatcher gets a PID-matched Window object, never an active selector.
    addr = original.get("address", "")
    restore = (
        f'local original = hl.get_window({lua_str(f"address:{addr}")}); '
        f'if original and original.pid == {int(original["pid"])} then '
        'return hl.dispatch(hl.dsp.focus({ window = original })) end; '
        if ADDRESS.fullmatch(addr) and original.get("pid") else ""
    )
    result = hostctl(meta, "eval", f'''
        local preview = hl.get_window("pid:{pid}")
        if not preview or preview.pid ~= {pid} then error("preview PID no longer owns the window") end
        local active = hl.get_active_window()
        local move = hl.dispatch(hl.dsp.window.move({{ monitor = "{HOST_OUTPUT}", window = preview, follow = false }}))
        if active and active == preview then
            {restore}
            local monitor = hl.get_monitor({lua_str(original_monitor)})
            if monitor then return hl.dispatch(hl.dsp.focus({{ monitor = monitor }})) end
        end
        return move
    '''.strip())
    if result != "ok":
        raise PreviewError(f"exact-PID placement or focus restoration failed: {result}")


def nestedctl(run, signature, *args):
    return query(sandbox(run, signature=signature) + ["--", "hyprctl", "-i", signature, *args])


def nested_signature(run):
    sockets = list((run / "runtime/hypr").glob("*/.socket.sock"))
    if len(sockets) > 1:
        raise PreviewError("multiple compositor IPC sockets in the preview runtime")
    if sockets and socket_exists(sockets[0]):
        sig = sockets[0].parent.name
        if not SIGNATURE.fullmatch(sig):
            return None
        runtime = run / "runtime"
        if not socket_exists(runtime / NESTED_SOCKET):
            displays = [p for p in runtime.glob("wayland-*") if socket_exists(p)]
            if len(displays) != 1:
                return None
            (runtime / NESTED_SOCKET).symlink_to(displays[0].name)
        return sig
    return None


def nested_outputs(run, signature, *, dual_output=False):
    expected = (NESTED_OUTPUT, HEADLESS_OUTPUT) if dual_output else (NESTED_OUTPUT,)
    monitors = json.loads(nestedctl(run, signature, "-j", "monitors", "all"))
    names = [m["name"] for m in monitors]
    if len(names) != len(expected) or set(names) != set(expected):
        raise PreviewError(f"refusing to use unexpected nested outputs: {names}; expected {list(expected)}")
    by_name = {m["name"]: m for m in monitors}
    for m in monitors:
        if m.get("disabled") or m.get("mirrorOf", "none") not in ("none", ""):
            raise PreviewError(f"{m['name']} must be an active, nonmirrored nested output")
    if dual_output:
        for name, backend in zip(expected, ("wayland", "headless")):
            if by_name[name].get("hardwareDetails", {}).get("backend") != backend:
                raise PreviewError(f"{name} must use the nested {backend} backend")
    return [by_name[name] for name in expected]


def right_edge(output):
    pixels = output["height"] if output["transform"] % 2 else output["width"]
    return output["x"] + round(pixels / output["scale"])


def start_headless_output(run, signature, primary):
    width, height, refresh = HEADLESS_MODE
    # Install the rule before Aquamarine connects the output. Use the supplied
    # headless mode rather than asking the non-DRM backend for a custom mode.
    position = f"{right_edge(primary)}x{primary['y']}"
    rule = (f'hl.monitor({{ output = "{HEADLESS_OUTPUT}", mode = "{width}x{height}@{refresh}", '
            f'position = "{position}", scale = 1, transform = 0, disabled = false, mirror = "" }})')
    result = nestedctl(run, signature, "eval", rule)
    if result != "ok":
        raise PreviewError(f"could not configure {HEADLESS_OUTPUT}: {result}")
    result = nestedctl(run, signature, "output", "create", "headless", HEADLESS_OUTPUT)
    if result != "ok":
        raise PreviewError(f"could not create {HEADLESS_OUTPUT}: {result}")

    primary, headless = nested_outputs(run, signature, dual_output=True)
    if ((headless["width"], headless["height"], headless["refreshRate"]) != HEADLESS_MODE
            or headless["scale"] != 1 or headless["transform"] != 0
            or (headless["x"], headless["y"]) != (right_edge(primary), primary["y"])):
        raise PreviewError(f"{HEADLESS_OUTPUT} did not start at {position} in {width}x{height}@{refresh} mode")


def check_placement(meta, pid):
    monitor = host_monitor(meta)
    window = preview_client(meta, pid)
    if not window or window["monitor"] != monitor["id"]:
        raise PreviewError(f"preview window is no longer on {HOST_OUTPUT}; refusing to continue")
    return monitor, window


def shellctl(run, signature, *args):
    return query(sandbox(run, signature=signature) + ["--", "ryoku-shell", *args])


def shell_ready(run, signature, upstream):
    if not socket_exists(run / "runtime/ryoku-shell.sock"):
        return None
    status = shellctl(run, signature, "status")
    if "shell: running" not in status.splitlines():
        return None
    if shellctl(run, signature, "signature") != signature:
        raise PreviewError("preview shell did not bind to the nested Hyprland provider")
    if upstream:
        try:
            if not any(p.read_text().strip().isdigit() for p in (run / "runtime").glob("ryoku-shima-ready-*")):
                return None
        except FileNotFoundError:
            return None
    # Wait for the actual scene, not just a running Quickshell process.
    layers = json.loads(nestedctl(run, signature, "-j", "layers"))
    namespaces = sorted({surface["namespace"] for group in layers.values()
                         for level in group["levels"].values() for surface in level})
    if "quickshell:iris-chassis" not in namespaces:
        return None
    return namespaces


def assemble_upstream(payload, log=None):
    subprocess.run(["bash", REPO / "release/repo/assemble-style-x.sh", payload],
                   env=SYSTEM_ENV, stdout=log, stderr=subprocess.STDOUT, check=True)


def pack_artifact(destination):
    WORK.mkdir(parents=True, exist_ok=True)
    destination = destination.resolve()
    with tempfile.TemporaryDirectory(prefix="package-", dir=WORK) as work:
        payload = Path(work) / "style-x"
        assemble_upstream(payload)
        with destination.open("xb") as output, tarfile.open(fileobj=output, mode="w:gz") as archive:
            archive.add(payload, arcname="style-x")
    print(destination)


def unpack_artifact(artifact, scratch, *, pilot=False):
    with tempfile.TemporaryDirectory(dir=scratch) as work:
        with tarfile.open(artifact, "r:*") as archive:
            archive.extractall(work, filter="data")
        payload = Path(work) / ("opt/ryoku/style-x" if pilot else "style-x")
        if (not (payload / "shell.qml").is_file() or not (payload / "modules/iris/prism").is_dir()
                or (pilot and not (payload / "launch").is_file())):
            raise PreviewError("archive does not contain the expected Style-X payload")
        payload.rename(scratch / ("pilot" if pilot else "upstream"))


def run_preview(compositor_only, upstream, language, resume, artifact, pilot, installed, lab, *, dual_output, release_assets):
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", ""))
    wayland = runtime / os.environ.get("WAYLAND_DISPLAY", "")
    host_sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    if (runtime != Path(f"/run/user/{os.getuid()}") or wayland.parent != runtime
            or not SIGNATURE.fullmatch(host_sig) or not socket_exists(wayland)):
        raise PreviewError("start the preview from the outer Hyprland session")
    meta = {"hostRuntime": str(runtime), "hostWayland": str(wayland), "hostSignature": host_sig,
            "controller": os.getpid(), "controllerStart": process_start(os.getpid()), "dualOutput": dual_output}
    host_monitor(meta)
    if not any(i["instance"] == host_sig and i["wl_socket"] == wayland.name for i in host_json(meta, "instances")):
        raise PreviewError("outer Wayland socket does not belong to the selected Hyprland instance")
    WORK.mkdir(parents=True, exist_ok=True)
    with (WORK / "lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as err:
            raise PreviewError("a preview is already running") from err
        previous = None
        if resume:
            if not re.fullmatch(r"run-[a-z0-9_]+", resume):
                raise PreviewError("resume requires the name of an isolated run (run-…)")
            previous = WORK / resume
            if not (previous / "report.json").is_file() or not (previous / "home/.config/ryoku/shell.json").is_file():
                raise PreviewError("resume requires a completed preview with an isolated settings store")
        run = Path(tempfile.mkdtemp(prefix="run-", dir=WORK))
        print(f"Preview logs and report: {run}", flush=True)
        (run / "runtime").mkdir(mode=0o700)
        (run / "scratch").mkdir(mode=0o700)
        if lab:
            (run / "lab").touch()
        if installed:
            root = installed.resolve(strict=True)
            if (not root.is_relative_to(REPO / "local") or
                not all((root / relative).is_file() for relative in (
                    "opt/ryoku/style-x/launch", "usr/bin/ryoku-shell", "usr/bin/code-zero-update",
                    "var/log/pacman.log"))):
                raise PreviewError("--installed-root requires a Pacman fixture below the checkout's local/")
            (run / "scratch/installed").symlink_to(root, target_is_directory=True)
        if release_assets:
            offline = release_assets.resolve(strict=True)
            if not offline.is_relative_to(REPO / "local") or not (offline / "releases-1.json").is_file():
                raise PreviewError("--release-assets requires an offline release tree below the checkout's local/")
            (run / "scratch/release-assets").symlink_to(offline, target_is_directory=True)
        for folder in (".config/hypr", ".config/ryoku", ".local/share", ".local/state", ".cache"):
            (run / "home" / folder).mkdir(parents=True)
        if upstream:
            libs = run / "home/.local/lib/qt6"
            libs.mkdir(parents=True)
            (libs / "qml").symlink_to("/build/qml")
        save_json(run / "meta.json", meta)
        hypr = run / "home/.config/hypr"
        settings = {"barStyle": "iris"}
        if installed:
            settings["styleXRuntime"] = "pilot"
        if language:
            settings["language"] = language
        if previous:
            shutil.copytree(previous / "home/.config", run / "home/.config", dirs_exist_ok=True, symlinks=True)
            if release_assets:
                state = Path("home/.local/state/ryoku/materialized")
                record = previous / state
                if record.exists() or record.is_symlink():
                    (run / state).parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(record, run / state, follow_symlinks=False)
        else:
            save_json(run / "home/.config/ryoku/shell.json", settings)
        (hypr / "hyprland.lua").write_text(LAB_HYPR_CONFIG if lab else HYPR_CONFIG)
        installed_hypr = root / "usr/share/ryoku/config/hypr" if installed else None
        hypr_source = installed_hypr if installed_hypr and installed_hypr.is_dir() else REPO / "ryoku/hyprland"
        modules = hypr_source / "modules"
        if lab:
            # A release review must see the user's old managed files until
            # they actually materialize the candidate. Fresh behavior tests
            # still run against the scripts and modules in the chosen package.
            if not (previous and release_assets):
                shutil.copytree(modules, hypr / "modules", dirs_exist_ok=True)
                shutil.copytree(hypr_source / "scripts", hypr / "scripts", dirs_exist_ok=True)
            bins = run / "home/.local/bin"
            bins.mkdir()
            if release_assets:
                replay = bins / "code-zero-update"
                replay.write_text("#!/usr/bin/sh\nexec /usr/bin/python3 -IB /preview/pacman-lab.py _graphical \"$@\"\n")
                replay.chmod(0o755)
            for name in ("ryoku-app", "ryoku-cmd-ryoshot", "ryoku-cmd-record"):
                (bins / name).symlink_to(f"/checkout/ryoku/shell/scripts/{name}")
            configs = run / "home/.config/quickshell"
            configs.mkdir(exist_ok=True)
            if not (configs / "ryoshot").is_symlink():
                (configs / "ryoshot").symlink_to("/checkout/ryoku/shell/quickshell/ryoshot", target_is_directory=True)
            for name in ("ryoku-volume", "ryoku-media"):
                (bins / name).symlink_to(f"/checkout/system/hardware/audio/{name}")
            pipewire = run / "home/.config/pipewire/pipewire.conf.d"
            pipewire.mkdir(parents=True, exist_ok=True)
            (pipewire / "90-desktop-lab.conf").write_text(LAB_PIPEWIRE_CONFIG)
        else:
            (hypr / "modules").mkdir(exist_ok=True)
            for name in ("binds.lua", "rebind.lua", "record.lua", "quick_apps.lua"):
                shutil.copyfile(modules / name, hypr / "modules" / name)
            privacy = modules / "window_privacy.lua"
            if privacy.is_file():
                shutil.copyfile(privacy, hypr / "modules/window_privacy.lua")
        (run / "home/bus.conf").write_text(BUS_CONFIG)
        CURRENT.write_text(run.name + "\n")
        bus = daemon = fallback = ryogami = None
        lab_processes = []
        signature = None
        try:
            if compositor_only:
                BUILD.mkdir(parents=True, exist_ok=True)
            else:
                try:
                    with (run / "build.log").open("ab") as log:
                        build_checkout(log, upstream)
                        if artifact or pilot:
                            unpack_artifact(artifact or pilot, run / "scratch", pilot=pilot is not None)
                        elif upstream and not installed:
                            assemble_upstream(run / "scratch/upstream", log)
                        subprocess.run(["bash", REPO / "ryoku/i18n/tools/install.sh", run / "home/.local/share"],
                                       env=SYSTEM_ENV, stdout=log, stderr=subprocess.STDOUT, check=True)
                except subprocess.CalledProcessError as err:
                    raise PreviewError(f"checkout build failed (see {run / 'build.log'})") from err
            bus_command = ["--", "dbus-daemon", "--nofork", "--config-file=/home/preview/bus.conf"]
            bus = launch_lab_bus(run, bus_command) if lab else launch_logged(sandbox(run) + bus_command, run / "dbus.log")
            await_value("private D-Bus failed to start (see dbus.log)", lambda: socket_exists(run / "runtime/bus"), 4)
            command = ["/usr/bin/python3", str(Path(__file__).resolve()), "_compositor", str(run)]
            host_monitor(meta)
            original_monitor = next((m["name"] for m in host_json(meta, "monitors") if m.get("focused")), None)
            if not original_monitor:
                raise PreviewError("could not identify the originally focused host monitor")
            original = host_json(meta, "activewindow")
            rule = (f'{{ monitor = "{HOST_OUTPUT}", no_initial_focus = true, float = true, center = true, '
                    'size = { "monitor_w * 0.92", "monitor_h * 0.92" } }')
            result = hostctl(meta, "dispatch", f'hl.dsp.exec_cmd({lua_str("exec " + shlex.join(command))}, {rule})')
            placement = "process-scoped initial window rule"
            if result != "ok":
                print(f"Initial rule unavailable ({result}); using exact-PID placement.", file=sys.stderr)
                fallback = launch_logged(command, run / "launcher.log", start_new_session=True)
                placement = "exact-PID silent move"
            compositor_id = await_value("nested compositor did not start (see launcher.log and compositor.log)",
                                        lambda: load_json(run / "compositor.json") if (run / "compositor.json").exists() else None)
            pid = compositor_id["pid"]
            signature = await_value("nested Hyprland sockets did not appear (see compositor.log)", lambda: nested_signature(run))
            if process_start(pid) != compositor_id["start"]:
                raise PreviewError("nested compositor no longer owns its startup PID")
            monitor = host_monitor(meta)
            win = await_value("no mapped preview window with the exact compositor PID", lambda: preview_client(meta, pid))
            if win["monitor"] != monitor["id"] or host_json(meta, "activewindow").get("pid") == pid:
                move_to_dp2(meta, pid, original, original_monitor)
                placement = "exact-PID silent move"
            monitor, win = check_placement(meta, pid)
            outputs = nested_outputs(run, signature)
            if dual_output:
                start_headless_output(run, signature, outputs[0])
            layers = []
            if lab:
                argv = sandbox(run, signature=signature) + ["--"]
                subprocess.run(argv + ["dbus-update-activation-environment", "WAYLAND_DISPLAY",
                                       "XDG_CURRENT_DESKTOP", "HYPRLAND_INSTANCE_SIGNATURE",
                                       "XDG_RUNTIME_DIR", "XDG_CONFIG_HOME", "HOME", "GSK_RENDERER"],
                               env=SYSTEM_ENV, check=True)
                for service, socket in (("pipewire", "pipewire-0"), ("pipewire-pulse", "pulse/native"),
                                        ("wireplumber", None)):
                    lab_processes.append(launch_logged(argv + [service], run / f"{service}.log"))
                    if socket:
                        await_value(f"private {service} socket did not appear",
                                    lambda: socket_exists(run / "runtime" / socket), 5)
            if upstream:
                ryogami = launch_logged(sandbox(run, signature=signature) + ["--", "ryogami", "daemon"], run / "ryogami.log")
                await_value("Ryogami did not start (see ryogami.log)",
                            lambda: socket_exists(run / "runtime/ryogami.sock"), 6)
            if not compositor_only:
                daemon = launch_logged(sandbox(run, signature=signature) + ["--", "ryoku-shell", "daemon"], run / "shell.log")
                layers = await_value("iRiS chassis did not map (see shell.log and home/.local/state/ryoku/surfaces/shell.log)",
                                     lambda: shell_ready(run, signature, upstream and not (pilot or installed)), 18)
            monitor, win = check_placement(meta, pid)
            outputs = nested_outputs(run, signature, dual_output=dual_output)
            output = outputs[0]
            report = {
                "checkout": str(REPO), "irisVersion": "2.33.87" if upstream and (
                    not (pilot or installed) or shellctl(run, signature, "bar", "runtime") == "pilot") else
                (REPO / "ryoku/shell/quickshell/inir/VERSION").read_text().strip(),
                "run": str(run), "placement": placement, "hostOutput": HOST_OUTPUT,
                "hostRefreshHz": monitor["refreshRate"], "hostWindow": win["address"], "compositorPid": pid,
                "nestedSignature": signature, "nestedOutput": output["name"],
                "nestedDimensions": [output["width"], output["height"]], "nestedLayers": layers,
                "nestedOutputs": [
                    {key: m[key] for key in ("name", "width", "height", "refreshRate", "x", "y", "scale", "transform", "mirrorOf")}
                    | {"backend": m.get("hardwareDetails", {}).get("backend")}
                    for m in outputs
                ],
                "provider": None if compositor_only else (
                    "installed ryoku-wm-hyprland" if installed and (root / "usr/bin/ryoku-wm-hyprland").is_file()
                    else "checkout ryoku-wm-hyprland"),
                "qmlBase": "installed" if installed and (root / "usr/lib/qt6/qml/Ryoku/Ui/Singletons/Wm.qml").is_file()
                    else "checkout",
                "hyprlandIntegration": "installed" if installed and hypr_source == installed_hypr else "checkout",
                "scratch": str(run / "scratch"), "capture": "only by explicit capture command",
                "resumedFrom": resume, "artifact": str(artifact.resolve()) if artifact else None,
                "pilotPackage": str(pilot.resolve()) if pilot else None,
                "installedRoot": str(installed.resolve()) if installed else None,
                "desktopLab": lab,
            }
            save_json(run / "report.json", report)
            print(json.dumps(report, indent=2), flush=True)
            with os.fdopen(os.pidfd_open(pid), "rb") as child:
                while not pid_exited(child.fileno(), 750):
                    check_placement(meta, pid)
                    nested_outputs(run, signature, dual_output=dual_output)
                    if daemon and daemon.poll() is not None:
                        if not installed or not (run / "scratch/restart-installed").is_file():
                            raise PreviewError("preview shell exited (see shell.log)")
                        (run / "scratch/restart-installed").unlink()
                        daemon = launch_logged(sandbox(run, signature=signature) + ["--", "ryoku-shell", "daemon"],
                                               run / "shell.log")
        finally:
            for process in reversed(lab_processes):
                end_process(process)
            end_process(daemon)
            end_process(ryogami)
            if signature:
                try:
                    nestedctl(run, signature, "dispatch", "hl.dsp.exit()")
                except (PreviewError, OSError, subprocess.TimeoutExpired):
                    pass
            end_process(bus)
            end_process(fallback)


def current_run():
    name = CURRENT.read_text().strip() if CURRENT.exists() else ""
    if not re.fullmatch(r"run-[a-z0-9_]+", name):
        raise PreviewError("no preview session; run the harness first")
    return WORK / name


def capture(run, report, name):
    if name is None:
        name = f"iris-{time.strftime('%Y%m%d-%H%M%S')}.png"
    if not re.fullmatch(r"[A-Za-z0-9_-][A-Za-z0-9._-]*\.png", name):
        raise PreviewError("capture name must be a plain .png filename")
    meta = load_json(run / "meta.json")
    sig = report["nestedSignature"]
    check_placement(meta, report["compositorPid"])
    nested_outputs(run, sig, dual_output=meta.get("dualOutput", False))
    # This sandbox has no host Wayland socket, and grim receives an explicit
    # nested output name. Never pass a host monitor or capture a host geometry.
    result = subprocess.run(sandbox(run, signature=sig) + ["--", "grim", "-o", NESTED_OUTPUT, "-"],
                            env=SYSTEM_ENV, capture_output=True, check=True, timeout=8)
    check_placement(meta, report["compositorPid"])
    nested_outputs(run, sig, dual_output=meta.get("dualOutput", False))
    dest = run / name
    with dest.open("xb") as file:
        file.write(result.stdout)
    print(dest)


def stop(run):
    meta = load_json(run / "meta.json")
    pid = meta["controller"]
    try:
        with os.fdopen(os.pidfd_open(pid), "rb") as proc:
            if process_start(pid) != meta["controllerStart"] or pid_exited(proc.fileno()):
                raise PreviewError("preview is no longer running")
            signal.pidfd_send_signal(proc.fileno(), signal.SIGTERM)
    except FileNotFoundError as err:
        raise PreviewError("preview is no longer running") from err
    except ProcessLookupError as err:
        raise PreviewError("preview is no longer running") from err


def main():
    if len(sys.argv) > 3 and sys.argv[1] == "_lab_client":
        return lab_client(internal_run(sys.argv[2]), sys.argv[3:])
    if len(sys.argv) == 3 and sys.argv[1] == "_compositor":
        run = internal_run(sys.argv[2])
        with (run / "launcher.log").open("a") as log:
            os.dup2(log.fileno(), sys.stderr.fileno())
        return compositor(run)
    parser = argparse.ArgumentParser(description=__doc__, epilog="From Code-Zero: python3 release/repo/qa/style-x-preview.py run --upstream")
    parser.add_argument("--workspace", help="keep the preview and its build in a separate named Lab")
    commands = parser.add_subparsers(dest="mode", required=True)
    launch = commands.add_parser("run", help="build and open the preview; Ctrl-C closes it")
    runtime = launch.add_mutually_exclusive_group()
    runtime.add_argument("--compositor-only", action="store_true", help="open an isolated Wayland session without building or starting the shell")
    runtime.add_argument("--upstream", action="store_true", help="assemble and run the upstream Style-X port in place of the embedded shell, inside the sandbox only")
    runtime.add_argument("--artifact", type=Path, help="run a local test archive produced by pack instead of assembling")
    runtime.add_argument("--pilot", type=Path, help="mount the optional Arch package inside the lab; use ctl bar runtime pilot to activate")
    runtime.add_argument("--installed-root", type=Path, help="mount Pacman fixture paths and supervise its installed binary in the Lab")
    launch.add_argument("--desktop-lab", action="store_true", help="load desktop compositor modules and run private audio and portal services")
    launch.add_argument("--dual-output", action="store_true", help="add a headless display to the isolated nested session")
    launch.add_argument("--release-assets", type=Path, help="review signed offline releases in an --installed-root Lab")
    seed = launch.add_mutually_exclusive_group()
    seed.add_argument("--language", help="seed the preview's isolated shell language (for example, pt_BR)")
    seed.add_argument("--resume", help="copy configuration from a stopped isolated run (run-…)")
    pack = commands.add_parser("pack", help="build a standalone Style-X preview archive without installing it")
    pack.add_argument("destination", type=Path)
    commands.add_parser("report", help="print the last startup report and log directory")
    commands.add_parser("stop", help="stop the current preview controller")
    commands.add_parser("restart-installed", help="restart only the daemon in an --installed-root lab")
    shot = commands.add_parser("capture", help="explicitly capture only nested WAYLAND-1 to the run directory")
    shot.add_argument("name", nargs="?", help="plain PNG filename")
    ctl = commands.add_parser("ctl", help="send a command to the isolated checkout shell daemon")
    ctl.add_argument("args", nargs=argparse.REMAINDER)
    execute = commands.add_parser("exec", help="run a command inside the nested session (run scratch maps to /preview)")
    execute.add_argument("args", nargs=argparse.REMAINDER)
    opts = parser.parse_args()
    select_workspace(opts.workspace)
    os.umask(0o077)
    if opts.mode == "run":
        upstream = opts.upstream or any((opts.artifact, opts.pilot, opts.installed_root))
        if opts.desktop_lab and not upstream:
            parser.error("--desktop-lab requires --upstream, --artifact, --pilot or --installed-root")
        if opts.release_assets and not opts.installed_root:
            parser.error("--release-assets requires --installed-root")
        signal.signal(signal.SIGTERM, lambda *_: signal.raise_signal(signal.SIGINT))
        run_preview(opts.compositor_only, upstream, opts.language, opts.resume, opts.artifact, opts.pilot,
                    opts.installed_root, opts.desktop_lab or bool(opts.pilot or opts.installed_root),
                    dual_output=opts.dual_output, release_assets=opts.release_assets)
        return 0
    if opts.mode == "pack":
        pack_artifact(opts.destination)
        return 0
    run = current_run()
    if opts.mode == "stop":
        stop(run)
        return 0
    if not (run / "report.json").is_file():
        raise PreviewError(f"preview not ready; see logs in {run}")
    report = load_json(run / "report.json")
    if opts.mode == "report":
        print(json.dumps(report, indent=2))
    elif opts.mode == "capture":
        capture(run, report, opts.name)
    elif opts.mode == "restart-installed":
        if not report.get("installedRoot"):
            raise PreviewError("restart-installed requires an --installed-root lab")
        check_placement(load_json(run / "meta.json"), report["compositorPid"])
        request = run / "scratch/restart-installed"
        with request.open("x"):
            pass
        try:
            shellctl(run, report["nestedSignature"], "quit")
        except BaseException:
            request.unlink(missing_ok=True)
            raise
    elif opts.mode == "exec":
        if not opts.args:
            execute.error("a command is required")
        sig = report["nestedSignature"]
        meta = load_json(run / "meta.json")
        check_placement(meta, report["compositorPid"])
        nested_outputs(run, sig, dual_output=meta.get("dualOutput", False))
        return subprocess.run(sandbox(run, signature=sig) + ["--", *opts.args], env=SYSTEM_ENV).returncode
    else:
        if not opts.args:
            ctl.error("a shell command is required")
        print(shellctl(run, report["nestedSignature"], *opts.args))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        pass
    except (PreviewError, OSError, ValueError, subprocess.SubprocessError) as err:
        if isinstance(err, subprocess.CalledProcessError) and err.stderr:
            err = err.stderr.decode(errors="replace").strip() if isinstance(err.stderr, bytes) else err.stderr.strip()
        sys.exit(f"iris-preview: {err}")
