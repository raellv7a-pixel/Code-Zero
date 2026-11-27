#!/usr/bin/env python3
"""Run in a fresh `style-x-preview.py run --upstream --desktop-lab --dual-output` lab only.

Copy this file into the run's scratch directory and execute it with
`style-x-preview.py exec python3 /preview/style-x-quick-apps.py`.
"""
import json
import os
from pathlib import Path
import subprocess
import time

VISIBLE = "WAYLAND-1"
SECOND = "STYLE-X-HEADLESS"
A, B, ANCHOR, SCRATCH = ("czqa.quick." + leaf for leaf in ("alpha", "beta", "anchor", "scratch"))
FIRST = "SUPER + CTRL + SHIFT + F9"
SECOND_KEY = "SUPER + CTRL + SHIFT + F10"
NEW_KEY = "SUPER + CTRL + SHIFT + F11"


def run(*args, check=True):
    result = subprocess.run(args, capture_output=True, text=True, timeout=6)
    if check and result.returncode:
        raise RuntimeError(f"{' '.join(args[:3])}: {result.stderr.strip() or result.stdout.strip()}")
    return result


def hypr(*args):
    return run("hyprctl", *args).stdout


def dispatch(lua):
    assert hypr("dispatch", lua).strip() == "ok", lua


def data(command):
    return json.loads(hypr("-j", command))


def hub(*args, check=True):
    result = run("ryoku-hub", "desktop", "quick-apps", *args, check=check)
    return json.loads(result.stdout) if check else result


def wait_for(test, description):
    stop = time.monotonic() + 4
    while time.monotonic() < stop:
        current = test()
        if current:
            return current
        time.sleep(.04)
    raise AssertionError(description)


def toggle(record, count=1):
    # Exercise the exact production hotkey callback in the live compositor VM.
    # Wayland virtual keyboards in the lab deliver to Qt but may not fire binds.
    call = f'require("modules.quick_apps").toggle("{record["id"]}");'
    assert hypr("eval", call * count).strip() == "ok"


def launch(cls):
    subprocess.run(["gtk-launch", cls + ".desktop"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, timeout=6, check=True)


def clients(cls):
    return [entry for entry in data("clients") if entry["initialClass"] == cls]


def overlay(output=VISIBLE):
    return next(m["specialWorkspace"]["name"] for m in data("monitors") if m["name"] == output)


def app(cls, keys):
    return dict(desktopId=cls + ".desktop", name=cls.rsplit(".", 1)[1].title(), icon="utilities-terminal",
                keys=keys, windowClass=cls, windowTitle="", enabled=True, route=True, autostart=False,
                floating=False, width=0, height=0, replace="")


def space(record):
    return "special:ryoku-quick-" + record["id"]


def main():
    assert os.environ.get("HOME") == "/home/preview" and os.environ.get("XDG_RUNTIME_DIR") == "/run/p"
    assert os.environ.get("WAYLAND_DISPLAY") == "style-x-display" and Path("/preview").is_dir()
    assert {m["name"] for m in data("monitors")} == {VISIBLE, SECOND}, "requires isolated --dual-output preview"
    caps = json.loads(run("ryoku-wm-hyprland", "caps").stdout)
    assert "quickApps" in caps["supports"], caps
    home = Path.home()
    user = home / ".config/hypr/user.lua"
    assert not user.exists(), "requires a fresh lab without user.lua"
    config = home / ".config/ryoku/desktop.json"
    starting = json.loads(config.read_text()) if config.is_file() else {}
    assert not starting.get("wm", {}).get("hyprland", {}).get("quickApps"), "requires a fresh lab"
    apps = home / ".local/share/applications"
    apps.mkdir(parents=True, exist_ok=True)
    entries = [apps / (cls + ".desktop") for cls in (A, B, ANCHOR, SCRATCH)]
    assert not any(entry.exists() for entry in entries), "fixture desktop entries already exist"
    try:
        for entry in entries:
            cls = entry.stem
            entry.write_text(f"[Desktop Entry]\nType=Application\nName=Quick Apps QA {cls}\n"
                             f"Exec=/usr/bin/kitty --config NONE -o confirm_os_window_close=0 --class {cls} --title {cls} /usr/bin/sleep 90\n"
                             "Icon=utilities-terminal\n" f"StartupWMClass={cls}\n")
        dispatch(f'hl.dsp.focus({{ monitor = "{VISIBLE}" }})')
        launch(ANCHOR)
        anchor = wait_for(lambda: clients(ANCHOR), "normal focus anchor did not open")[0]["address"]
        default = hub("inspect", "", "SUPER + D")["conflict"]
        assert default and default["label"], default

        # The manual binding is not a safe replacement, even if its dispatcher is familiar.
        manual = 'hl.bind("' + FIRST + '", hl.dsp.exec_cmd("true"), { description = "QA manual" })\n'
        user.write_text(manual)
        hypr("reload")
        wait_for(lambda: hub("inspect", "", FIRST)["conflict"], "manual conflict not reported")
        assert not hub("inspect", "", FIRST)["conflict"]["token"]
        user.unlink()
        hypr("reload")
        wait_for(lambda: hub("inspect", "", FIRST)["conflict"] is None, "old manual binding survived reload")

        aa, bb = hub("save", json.dumps([app(A, FIRST), app(B, SECOND_KEY)]))
        assert space(aa) != space(bb)
        registered = [b for b in data("binds") if b.get("description", "").startswith("Quick Apps: ")]
        assert {b["key"] for b in registered} == {"F9", "F10"}
        assert not hub("inspect", "", FIRST)["conflict"]["token"], "an app may not replace another app"
        assert not hypr("configerrors").strip(), hypr("configerrors")
        assert not clients(A)
        toggle(aa, count=2)
        wait_for(lambda: overlay() == space(aa) and len(clients(A)) == 1, "cold launch did not show exactly one window")
        assert data("activewindow")["initialClass"] == A
        toggle(aa)
        wait_for(lambda: not overlay() and data("activewindow").get("address") == anchor, "hide lost previous normal focus")
        launch(B)
        beta = wait_for(lambda: clients(B), "conventional launcher did not open Beta")[0]
        assert beta["workspace"]["name"] == space(bb) and not overlay(), beta
        toggle(aa)
        wait_for(lambda: overlay() == space(aa), "could not reopen Alpha")
        toggle(bb)
        wait_for(lambda: overlay() == space(bb), "switching quick apps left the wrong workspace visible")
        toggle(bb)
        wait_for(lambda: not overlay(), "Beta did not hide")

        # Switch output while the app still owns the same special workspace.
        dispatch(f'hl.dsp.focus({{ monitor = "{SECOND}" }})')
        toggle(aa)
        wait_for(lambda: overlay(SECOND) == space(aa) and not overlay(), "toggle did not follow the focused output")
        toggle(aa)
        wait_for(lambda: not overlay(SECOND), "second monitor did not hide")
        dispatch(f'hl.dsp.focus({{ monitor = "{VISIBLE}" }})')
        # The legacy scratchpad remains independent and survives Quick App teardown.
        launch(SCRATCH)
        scratch = wait_for(lambda: clients(SCRATCH), "scratch fixture did not open")[0]
        dispatch('hl.dsp.window.move({ workspace = "special:scratch", window = "address:' + scratch["address"] + '", follow = false })')
        if overlay() == "special:scratch":
            dispatch('hl.dsp.workspace.toggle_special("scratch")')
        aa, bb = hub("save", json.dumps([dict(aa, keys=NEW_KEY), bb]))
        assert space(aa) == clients(A)[0]["workspace"]["name"], "changing the shortcut lost the workspace"
        assert hub("inspect", "", FIRST)["conflict"] is None
        toggle(aa)
        wait_for(lambda: overlay() == space(aa), "edited shortcut does not show Alpha")
        toggle(aa)
        wait_for(lambda: not overlay(), "Alpha did not hide on edited shortcut")
        user.write_text(manual.replace(FIRST, NEW_KEY))
        hypr("reload")
        wait_for(lambda: not any(bind.get("description") == "Quick Apps: " + aa["id"] for bind in data("binds")),
                 "manual binding did not supersede the Quick App on reload")
        assert not hub("inspect", aa["id"], NEW_KEY)["conflict"]["token"]
        user.unlink()
        hypr("reload")
        wait_for(lambda: any(bind.get("description") == "Quick Apps: " + aa["id"] for bind in data("binds")),
                 "Quick App binding did not return after deleting the manual conflict")

        browser = hub("inspect", aa["id"], "SUPER + B")["conflict"]
        assert browser and browser["token"], "managed browser binding must offer reversible replacement"
        aa, bb = hub("save", json.dumps([dict(aa, keys="SUPER + B", replace=browser["token"]), bb]))
        assert hub("inspect", aa["id"], "SUPER + B")["conflict"] == browser
        assert {b["description"] for b in data("binds") if b["key"].lower() == "b" and b["modmask"] == 64} == {
            "Quick Apps: " + aa["id"]
        }
        toggle(aa)
        wait_for(lambda: overlay() == space(aa), "failed to show app before disabling it")

        aa, = hub("save", json.dumps([dict(aa, enabled=False)]))
        assert overlay() != space(aa), "disabled app left a visible special workspace"
        for cls in (A, B):
            assert clients(cls) and all(w["workspace"]["type"] == "normal" for w in clients(cls)), "app was lost on teardown"
        assert clients(SCRATCH)[0]["workspace"]["name"] == "special:scratch"
        assert hub("inspect", "", NEW_KEY)["conflict"] is None
        assert hub("inspect", "", "SUPER + B")["conflict"] == browser

        # A normal launcher respects the routing switch; the explicit shortcut
        # reuses the existing window and applies the chosen floating geometry.
        beta, = hub("save", json.dumps([dict(app(B, SECOND_KEY), route=False, floating=True, width=720, height=440)]))
        b = clients(B)[0]
        assert b["workspace"]["type"] == "normal" and not b["floating"]
        toggle(beta)
        wait_for(lambda: overlay() == space(beta), "route-off shortcut did not reuse the existing window")
        b = clients(B)[0]
        assert len(clients(B)) == 1 and b["floating"] and b["workspace"]["name"] == space(beta), b
        assert abs(b["size"][0] - 720) <= 12 and abs(b["size"][1] - 440) <= 16, b
        assert not hub("save", "[]")
        assert not hypr("configerrors").strip()
        print("Quick Apps: launcher routing, cold launch, focus restore, independent toggles, two outputs, conflicts, rebind, disable/removal and scratchpad passed")
    finally:
        user.unlink(missing_ok=True)
        hub("save", "[]", check=False)
        for cls in (A, B, ANCHOR, SCRATCH):
            for w in clients(cls):
                hypr("dispatch", 'hl.dsp.window.close({ window = "address:' + w["address"] + '" })')
        for entry in entries:
            entry.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
