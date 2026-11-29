#!/usr/bin/env python3
"""Run in the isolated Style-X desktop Lab, beside style-x-media.py."""
import argparse
import importlib.util
import json
import subprocess
import sys
import time
from pathlib import Path


spec = importlib.util.spec_from_file_location("style_x_media", Path(__file__).with_name("style-x-media.py"))
media = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = media
spec.loader.exec_module(media)

VISIBLE = "WAYLAND-1"
SECOND = "STYLE-X-HEADLESS"
ASSETS = Path("/preview/style-x-app-menu")


def command(*args, timeout=6):
    return subprocess.run(args, check=True, capture_output=True, text=True, timeout=timeout).stdout.strip()


def ipc(*args):
    payload = next(path for path in (Path("/preview/upstream"), Path("/opt/ryoku/style-x")) if (path / "shell.qml").exists())
    return command("qs", "-p", str(payload), "ipc", "call", *args)


def state():
    return json.loads(ipc("iris", "status"))


def body(status, output):
    shapes = status["dockBodies"].get(output) or []
    bodies = [item for item in shapes if item["id"] == "dock"]
    assert len(bodies) <= 1, (output, shapes)
    return bodies[0] if bodies else None


def wait_for(probe, description):
    deadline = time.monotonic() + 3
    while time.monotonic() < deadline:
        result = probe()
        if result:
            return result
        time.sleep(0.04)
    raise AssertionError(description)


def capture(name, output=VISIBLE):
    ASSETS.mkdir(mode=0o700, exist_ok=True)
    png = subprocess.run(["grim", "-o", output, "-"], capture_output=True, check=True, timeout=3).stdout
    with (ASSETS / (name + ".png")).open("xb") as dest:
        dest.write(png)


def focus(output):
    assert command("hyprctl", "dispatch", f'hl.dsp.focus({{ monitor = "{output}" }})') == "ok"
    wait_for(lambda: any(mon["name"] == output and mon["focused"] for mon in
                         json.loads(command("hyprctl", "-j", "monitors"))), "output did not get focus")


def opening(output, rest):
    baseline = rest or {"width": 0, "height": 0}

    def expanded():
        current = state()
        shape = body(current, output)
        if not shape or not current["spotlight"]:
            return None
        if shape["width"] > baseline["width"] + 180 or shape["height"] > baseline["height"] + 180:
            return shape
    return wait_for(expanded, f"Dock did not expand on {output}")

def withdrawn():
    current = state()
    shape = body(current, VISIBLE)
    # Auto-hide can change independently (focus, pointer, an empty workspace).
    return not current["spotlight"] and (shape is None or min(shape["width"], shape["height"]) < 180)



def settle():
    time.sleep(0.55)


def geometry(output):
    focus(output)
    ipc("search", "close")
    settle()
    rest_state = state()
    rest = body(rest_state, output)
    assert rest, f"resting Dock not visible on {output}"
    command("ryoku-shell", "launcher")
    opening(output, rest)
    settle()
    expanded = body(state(), output)
    if output == VISIBLE:
        assert expanded["width"] > rest["width"] and expanded["height"] > rest["height"], (rest, expanded)
        assert expanded["joins"] in ("frame", "dockEdge"), expanded
    other = SECOND if output == VISIBLE else VISIBLE
    assert body(state(), other) == body(rest_state, other), "opening expanded the other output too"
    capture(f"open-{output}", output)
    command("ryoku-shell", "launcher")
    wait_for(lambda: not state()["spotlight"], "second launcher request did not close the menu")
    wait_for(lambda: body(state(), output) == rest, "Dock did not return to its original geometry")


def keys(*names):
    command("wtype", *[part for name in names for part in ("-k", name)])


def fixture():
    path = Path.home() / ".local/share/applications/code-zero-app-menu-lab.desktop"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("[Desktop Entry]\nType=Application\nName=000 Code-Zero Lab\n"
                    "Exec=/usr/bin/touch /preview/style-x-app-menu-launched\nIcon=utilities-terminal\nCategories=Utility;\n")
    return path


def launch_probe():
    marker = Path("/preview/style-x-app-menu-launched")
    path = fixture()
    try:
        time.sleep(1.2)  # The packaged catalog debounces DesktopEntries changes.
        focus(VISIBLE)
        ipc("search", "open")
        settle()
        keys("Down", "Return")
        wait_for(marker.exists, "first installed app did not launch from the catalog with no search")
        marker.unlink()
        ipc("search", "open")
        settle()
        command("wtype", "000 Code-Zero Lab")
        settle()
        keys("Return")
        wait_for(marker.exists, "shared search did not launch the desktop entry")
        marker.unlink()
    finally:
        path.unlink()


def organization():
    path = fixture()
    config = Path.home() / ".config"
    directory = "illogical-impulse" if Path("/preview/upstream/shell.qml").is_file() else "ryoku/style-x"
    profile = config / directory / "config.json"
    desktop_id = path.stem

    def saved():
        if not profile.exists():
            return {}
        try:
            return json.loads(profile.read_text())["iris"].get("appMenu", {})
        except (json.JSONDecodeError, KeyError):
            return {}

    try:
        time.sleep(1.2)
        focus(VISIBLE)
        ipc("search", "open")
        # The profile starts empty; the first catalog entry is the fixture.
        settle()
        command("wtype", "-M", "shift", "-k", "F10", "-m", "shift")
        settle()
        capture("context-app")
        keys("Down", "Return")
        def pinned():
            return saved().get("favorites") in ([f"app:{desktop_id}"], [f"app:{path.name}"])
        wait_for(pinned, "favorite was not written to the profile")
        command("wtype", "-M", "shift", "-k", "F10", "-m", "shift")
        settle()
        keys("Down", "Down", "Down", "Return")
        settle()
        keys("Return")
        settle()
        command("wtype", "Code-Zero Lab Folder")
        keys("Return")
        folder = wait_for(lambda: next((row for row in saved().get("folders", [])
                                       if row["name"] == "Code-Zero Lab Folder"), None),
                          "folder was not written to the profile")
        assert folder["apps"] in ([desktop_id], [path.name]), folder
        capture("folder")
        ipc("search", "close")
        stored = saved()
        command("ryoku-shell", "reload", timeout=18)
        wait_for(lambda: pinned() and saved() == stored, "menu organization changed after reloading the shell")
        ipc("search", "close")
        ipc("search", "open")
        settle()
        capture("organization-reloaded")
    finally:
        path.unlink()


def themes():
    focus(VISIBLE)
    entries = [line.split("\t", 1) for line in ipc("iris", "theme", "list").splitlines()]
    assert entries, "no themes to exercise"
    for theme, _ in entries:
        ipc("search", "close")
        ipc("iris", "theme", "apply:" + theme)
        settle()
        rest = body(state(), VISIBLE)
        ipc("search", "open")
        opening(VISIBLE, rest)
        settle()
        capture("theme-" + theme)
        command("wtype", "-M", "shift", "-k", "F10", "-m", "shift")
        settle()
        keys("Escape")
        assert state()["spotlight"], f"{theme}: closing context options closed the menu"
        ipc("iris", "spotlight", "terminal")
        settle()
        if theme in ("iris", "liquid-glass", "terminal", "daybreak"):
            capture("search-" + theme)
        keys("Escape", "Escape")
        wait_for(withdrawn, f"{theme}: Dock did not retract after clearing search")
        print(f"PASS {theme}", flush=True)
    ipc("iris", "theme", "apply:iris")
    ipc("search", "open")
    for theme in ("liquid-glass", "daybreak", "iris"):
        ipc("iris", "theme", "apply:" + theme)
        settle()
        assert state()["spotlight"], f"{theme}: changing the theme closed the menu"
        capture("live-" + theme)
    ipc("search", "close")
    for look in ("apple", "nothing", "synth", "gel", "prism"):
        assert json.loads(ipc("iris", "set", "iris.appearance.look", look)) == look
        assert json.loads(ipc("iris", "set", "iris.appearance.scheme", "dark")) == "dark"
        settle()
        rest = body(state(), VISIBLE)
        ipc("search", "open")
        opening(VISIBLE, rest)
        settle()
        capture("look-" + look + "-dark")
        assert json.loads(ipc("iris", "set", "iris.appearance.scheme", "light")) == "light"
        settle()
        assert state()["spotlight"]
        capture("look-" + look + "-light")
        keys("Escape")
        wait_for(withdrawn, f"{look}: Dock did not retract after a live light/dark switch")
        print(f"PASS {look} dark/light", flush=True)
    ipc("iris", "theme", "apply:iris")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scenario", choices=("geometry", "launch", "organization", "themes"))
    args = parser.parse_args()
    media.require_lab()
    if args.scenario == "geometry":
        for output in (VISIBLE, SECOND):
            geometry(output)
    elif args.scenario == "launch":
        launch_probe()
    elif args.scenario == "organization":
        organization()
    else:
        themes()
    print(f"PASS {args.scenario}")


if __name__ == "__main__":
    main()
