#!/usr/bin/env python3
"""With a fresh --pilot --dual-output lab, run via style-x-preview.py exec.

Copy this file to the run's scratch directory and execute
`style-x-preview.py exec python3 /preview/style-x-lifecycle.py`.
Use --migrated after a real package upgrade in an --installed-root lab.
"""
import concurrent.futures
import json
import os
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path("/opt/ryoku/style-x")
PROFILE = Path("/home/preview/.config/ryoku/style-x/config.json")
OUTPUTS = {"WAYLAND-1", "STYLE-X-HEADLESS"}


def run(*argv, check=True):
    job = subprocess.run(argv, text=True, capture_output=True, timeout=45)
    if check and job.returncode:
        raise RuntimeError(f"{argv}: {job.stderr or job.stdout}")
    return job


def ipc(*args):
    return run("qs", "-p", str(ROOT), "ipc", "call", "iris", *args).stdout.strip()


def shell(*args):
    return run("ryoku-shell", *args).stdout.strip()


def wait_for(probe, description):
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        value = probe()
        if value:
            return value
        time.sleep(.1)
    raise AssertionError(description)


def topology():
    layers = json.loads(run("hyprctl", "-j", "layers").stdout)
    assert OUTPUTS <= layers.keys(), layers.keys()
    return {name: sum(layer["namespace"] == "quickshell:iris-chassis"
                      for level in layers[name]["levels"].values() for layer in level)
            for name in OUTPUTS}


def single_chassis(previous=None):
    counts = topology()
    assert all(count <= 1 for count in counts.values()), counts
    if not all(counts.values()):
        return None
    for marker in Path("/run/p").glob("ryoku-shima-ready-*"):
        try:
            text = marker.read_text().strip()
            if not text.isdecimal() or int(text) == previous:
                continue
            cmdline = Path(f"/proc/{text}/cmdline").read_bytes().split(b"\0")
        except FileNotFoundError:
            continue
        if os.fsencode(ROOT) in cmdline:
            return int(text)
    return None


def current_option(field):
    path = ["iris.bubbles.extras.controls." + field]
    for page in range(4):
        for row in json.loads(ipc("options", f"bubbles@{page}")):
            if row["paths"] == path:
                return row
    raise AssertionError(f"no Controls option for {field}")


def check_preferences(*, enabled, island, place):
    def matches():
        iris = json.loads(PROFILE.read_text())["iris"]
        extra = iris["bubbles"]["extras"]["controls"]
        return (("controls" in iris["bar"]["pieces"]) == island
                and extra["enable"] == (enabled and not island) and extra["place"] == place)

    wait_for(matches, "control bubble preferences did not persist")
    assert current_option("enable")["current"] is enabled
    row = current_option("place")
    assert row["shown"] is enabled and row["current"] == place, row


def main():
    assert (os.environ.get("HOME"), os.environ.get("XDG_RUNTIME_DIR"), os.environ.get("WAYLAND_DISPLAY")) == (
        "/home/preview", "/run/p", "style-x-display")
    migrated = sys.argv[1:] == ["--migrated"]
    assert not sys.argv[1:] or migrated, "unexpected argument"
    assert migrated or Path("/preview/pilot/launch").is_file(), "requires isolated --pilot lab"
    assert PROFILE.exists() == migrated, "unexpected starting profile"
    helper = str(ROOT / "scripts/inir")
    assert not (ROOT / "setup").exists() and not (ROOT / "assets/systemd/inir.service").exists()
    assert run(helper, "path").stdout.strip() == str(ROOT)
    assert run(helper, "path", "-c", str(Path.home()), check=False).returncode != 0
    for args in (("start",), ("stop",), ("run",), ("restart",), ("repair",), ("service", "restart"), ("logs", "--debug")):
        assert run(helper, *args, check=False).returncode != 0, args
    if not migrated:
        offline = run(helper, "ipc", "iris", "status", check=False)
        assert offline.returncode != 0 and "Style-X is not running here" in offline.stderr, offline
        shell("bar", "runtime", "pilot")
    before = wait_for(single_chassis, "pilot did not start on both outputs")
    assert isinstance(json.loads(ipc("status"))["islandExpanded"], bool)

    assert ipc("bubble", "controls", "island") == "island"
    check_preferences(enabled=True, island=True, place="island")
    assert ipc("bubble", "controls", "top-left") == "top-left"
    check_preferences(enabled=True, island=False, place="top-left")
    assert ipc("bubble", "controls", "island") == "island"
    assert ipc("bubble", "controls", "off") == "off"
    check_preferences(enabled=False, island=False, place="island")
    assert ipc("bubble", "controls", "top-left") == "top-left"
    check_preferences(enabled=True, island=False, place="top-left")

    assert ipc("desktopAction", "restart") == "restart"  # Same callback as the desktop menu.
    wait_for(lambda: single_chassis(before), "desktop action did not replace the chassis")
    shell("reload")  # Join the menu's in-flight reload; mapped is earlier than the daemon's reply.
    after = single_chassis()
    assert after and after != before
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(lambda _: shell("reload"), range(4)))
    newest = wait_for(lambda: single_chassis(after), "reload burst did not replace the chassis")
    check_preferences(enabled=True, island=False, place="top-left")

    run("qs", "-p", str(ROOT), "kill")  # Unexpected clean exit, not a daemon-requested reload.
    recovered = wait_for(lambda: single_chassis(newest), "daemon did not recover the pilot")
    wait_for(lambda: run("qs", "-p", str(ROOT), "ipc", "call", "iris", "status", check=False).returncode == 0,
             "replacement pilot did not expose the Iris IPC handler")
    assert shell("bar", "runtime") == "pilot"
    check_preferences(enabled=True, island=False, place="top-left")
    print(f"Style-X pilot: chassis {before} → {after} → {newest} → {recovered}; one per output. "
          "Legacy launch, menu reload, concurrent reloads, clean-exit recovery and bubble persistence passed.")


if __name__ == "__main__":
    main()
