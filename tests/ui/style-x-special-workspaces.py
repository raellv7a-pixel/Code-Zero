#!/usr/bin/env python3
"""Run in a fresh Style-X --desktop-lab --dual-output via style-x-preview.py exec.

Tests actual Wayland clicks and rendered dock pixels, not QML internals.
Screenshots and client input traces are kept under /preview/special-workspaces.
"""
import json
import os
from pathlib import Path
import re
import socket
import struct
import subprocess
import time

OUTPUTS = ("WAYLAND-1", "STYLE-X-HEADLESS")
SCRATCH = "special:scratch"
ARTIFACTS = Path("/preview/special-workspaces")


def run(*args):
    return subprocess.run(args, text=True, capture_output=True, check=True, timeout=6).stdout.strip()


def data(command):
    return json.loads(run("hyprctl", "-j", command))


def dispatch(lua):
    assert run("hyprctl", "dispatch", lua) == "ok", lua


def eventually(predicate, description):
    deadline = time.monotonic() + 3
    while time.monotonic() < deadline:
        if value := predicate():
            return value
        time.sleep(0.05)
    raise AssertionError(description)


def click():
    # Minimal Wayland v1 virtual pointer client. Send only BTN_LEFT, with no
    # motion event that could mask the bug. The socket exists only in the Lab.
    interface = b"zwlr_virtual_pointer_manager_v1\0"
    wire_name = struct.pack("=I", len(interface)) + interface + b"\0" * (-len(interface) % 4)
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(2)
        conn.connect("/run/p/style-x-display")
        with conn.makefile("rb") as incoming:
            def send(obj, opcode, payload=b""):
                conn.sendall(struct.pack("=II", obj, ((8 + len(payload)) << 16) | opcode) + payload)

            def ints(obj, opcode, *args):
                send(obj, opcode, struct.pack(f"={len(args)}I", *args))

            def sync(callback):
                ints(1, 0, callback)
                found = False
                while True:
                    obj, meta = struct.unpack("=II", incoming.read(8))
                    opcode = meta & 0xffff
                    payload = incoming.read((meta >> 16) - 8)
                    assert (obj, opcode) != (1, 0), payload
                    if (obj, opcode) == (callback, 0):
                        return found
                    if (obj, opcode) == (2, 0) and payload[8:].startswith(interface):
                        send(2, 0, payload[:4] + wire_name + struct.pack("=II", 1, 4))
                        ints(4, 0, 0, 5)  # create_virtual_pointer(null seat, id)
                        found = True

            ints(1, 1, 2)  # get_registry
            assert sync(3), "Lab compositor does not expose a virtual pointer"
            now = int(time.monotonic() * 1000) & 0xffffffff
            for state in (1, 0):
                ints(5, 2, now, 272, state)
                ints(5, 4)  # frame
            sync(6)


def client(app):
    return next((w for w in data("clients") if w["initialClass"] == app), None)


def focus(window):
    dispatch(f'hl.dsp.focus({{window="address:{window["address"]}"}})')


def cursor(x, y):
    dispatch(f"hl.dsp.cursor.move({{x={x}, y={y}}})")


def focus_output(monitor):
    dispatch(f'hl.dsp.focus({{monitor="{monitor["name"]}"}})')
    cursor(monitor["x"] + monitor["width"] // 2, monitor["y"] + monitor["height"] // 2)
    assert next(m["name"] for m in data("monitors") if m["focused"]) == monitor["name"]



def prism_open(output):
    return any(surface["namespace"] == "quickshell:iris-prism"
               for group in data("layers").get(output, {}).get("levels", {}).values()
               for surface in group)


def overlay():
    return {m["name"]: m["specialWorkspace"]["name"] for m in data("monitors")}


def stash(action):
    run(str(Path.home() / ".config/hypr/scripts/ryoku-workspace"), action)


def dock_pixels(monitor, name):
    # The default Lab uses a dark desktop, fixed-size dock icons and a bottom
    # dock. Count light icon pixels away from the reservation/border strip.
    shot = ARTIFACTS / (name + "-" + monitor["name"] + ".png")
    run("grim", "-o", monitor["name"], str(shot))
    crop = f"420x48+{monitor['width'] // 2 - 210}+{monitor['height'] - 79}"
    return float(run("magick", str(shot), "-crop", crop, "+repage", "-colorspace", "gray",
                     "-threshold", "64%", "-format", "%[fx:mean*w*h]", "info:"))


def check_docks(monitors, hidden, name):
    time.sleep(0.65)  # provider debounce + dock dwell/hide transition
    for monitor in monitors:
        output = monitor["name"]
        pixels = dock_pixels(monitor, name)
        assert (pixels < 70 if output == hidden else pixels >= 70), (name, output, pixels, hidden)


def input_events(log):
    return len(re.findall(r"wl_(?:pointer.*\.button|keyboard.*\.key)\(", log.read_text()))


def main():
    assert os.environ.get("HOME") == "/home/preview" and os.environ.get("XDG_RUNTIME_DIR") == "/run/p"
    assert os.environ.get("WAYLAND_DISPLAY") == "style-x-display" and not data("clients")
    monitors = sorted(data("monitors"), key=lambda m: m["x"])
    assert tuple(m["name"] for m in monitors) == OUTPUTS
    ARTIFACTS.mkdir(exist_ok=True)
    processes = []

    def launch(app):
        log = ARTIFACTS / (app + ".log")
        with log.open("w") as output:
            process = subprocess.Popen(["kitty", "--config", "NONE", "-o", "confirm_os_window_close=0",
                                        "-o", "background=#000000", "--class", app, "sleep", "90"],
                                       env=os.environ | {"WAYLAND_DEBUG": "client"}, stdout=output, stderr=output)
        processes.append(process)
        eventually(lambda: client(app), f"{app} did not map")
        return process, log

    follow = json.loads(run("hyprctl", "-j", "getoption", "input:follow_mouse"))["int"]
    try:
        # Empty -> normal window -> hidden scratchpad -> visible overlay ->
        # elsewhere on the second output -> restored normal window.
        left, right = monitors
        focus_output(left)
        check_docks(monitors, None, "empty")
        app = "czqa.special.dock"
        process, _ = launch(app)
        check_docks(monitors, OUTPUTS[0], "ordinary")
        stash("hide")
        assert client(app)["workspace"]["name"] == SCRATCH and not any(overlay().values())
        check_docks(monitors, None, "stashed")
        stash("scratch")
        assert overlay()[OUTPUTS[0]] == SCRATCH
        check_docks(monitors, OUTPUTS[0], "special-visible")
        cursor(left["width"] // 2, left["height"] - 2)
        check_docks(monitors, None, "special-edge-hover")
        focus_output(right)
        stash("scratch")
        assert overlay() == {OUTPUTS[0]: "", OUTPUTS[1]: SCRATCH}
        check_docks(monitors, OUTPUTS[1], "special-transferred")
        stash("hide")
        assert client(app)["monitor"] == right["id"] and not client(app)["workspace"]["name"].startswith("special:")
        check_docks(monitors, OUTPUTS[1], "ordinary-restored")
        process.terminate()
        process.wait(timeout=3)
        eventually(lambda: not client(app), "dock fixture still mapped")

        cycles = 0
        for follow_mouse in (0, 1):
            assert run("hyprctl", "eval", f"hl.config({{input={{follow_mouse={follow_mouse}}}}})") == "ok"
            for monitor in monitors:
                focus_output(monitor)
                app = "czqa.special.focus"
                process, log = launch(app)
                for cycle in range(3):
                    if cycle == 2:
                        anchor, _ = launch("czqa.special.anchor")
                        focus(client(app))
                        assert data("activewindow")["initialClass"] == app
                    p = data("cursorpos")
                    stash("hide")
                    assert data("cursorpos") == p, "parking moved the cursor"
                    assert client(app)["workspace"]["name"] == SCRATCH and not any(overlay().values())
                    active = data("activewindow")
                    assert active.get("initialClass") == ("czqa.special.anchor" if cycle == 2 else None), active
                    before = input_events(log)
                    click()
                    run("wtype", "a")
                    time.sleep(0.08)
                    assert input_events(log) == before, "hidden window received input"
                    assert not any(overlay().values()), "input reopened the scratchpad"
                    if cycle == 0 and monitor["name"] == OUTPUTS[0]:
                        run("ryoku-shell", "hub", "open", "global")
                        eventually(lambda: prism_open(OUTPUTS[0]), "Prism did not open")
                        run("wtype", "-k", "Escape")
                        eventually(lambda: not prism_open(OUTPUTS[0]), "Prism did not close")
                        assert not any(overlay().values()), "closing Prism reopened the scratchpad"
                    stash("scratch")
                    assert overlay()[monitor["name"]] == SCRATCH
                    stash("hide")  # pull the focused scratchpad app back to this output
                    assert client(app)["workspace"]["name"] == monitor["activeWorkspace"]["name"]
                    assert data("activewindow")["initialClass"] == app and not any(overlay().values())
                    cycles += 1
                for proc in (process, anchor):
                    proc.terminate()
                    proc.wait(timeout=3)
                eventually(lambda: not data("clients"), "focus fixtures still mapped")
        print(f"Style-X: dock pixels, edge reveal and output isolation passed; {cycles} stash/restore cycles passed")
    finally:
        for process in processes:
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=3)
        run("hyprctl", "eval", f"hl.config({{input={{follow_mouse={follow}}}}})")


if __name__ == "__main__":
    main()
