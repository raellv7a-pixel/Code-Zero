# SPDX-License-Identifier: GPL-3.0-or-later
"""Native Hyprland shortcut registration for the mounted Style-X runtime."""

import json
import os
from pathlib import Path
import re
import shlex
import subprocess


LABEL = "Style-X: VoxType"
MODS = {"SUPER": 64, "CTRL": 4, "ALT": 8, "SHIFT": 1}


class ShortcutError(Exception):
    """A frontend-safe registration error identifier."""


def compositor(*args):
    try:
        return subprocess.run(["hyprctl", *args], stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, timeout=8, check=False)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise ShortcutError("shortcut-unavailable") from exc


def native_chord(chord):
    parts = [part.strip() for part in chord.split("+")]
    if (not re.fullmatch(r"[a-zA-Z0-9_]{1,48}", parts[-1]) or parts[-1].upper() in MODS
            or any(mod not in MODS for mod in parts[:-1]) or len(set(parts[:-1])) != len(parts) - 1):
        raise ShortcutError("shortcut-invalid")
    return sum(MODS[mod] for mod in parts[:-1]), parts[-1]


def bind(chord, mode):
    if chord:
        mask, key = native_chord(chord)
        result = compositor("-j", "binds")
        try:
            binds = json.loads(result.stdout) if result.returncode == 0 else None
        except ValueError as exc:
            raise ShortcutError("shortcut-unavailable") from exc
        if not isinstance(binds, list):
            raise ShortcutError("shortcut-unavailable")
        for entry in binds:
            if (entry.get("key", "").casefold() == key.casefold() and entry.get("modmask") == mask
                    and entry.get("description") != LABEL and not entry.get("submap")):
                raise ShortcutError("shortcut-conflict")
    # The compositor routes edges; the Shell serializes operations in its
    # session. Hyprland may inherit a different display when nested.
    base = shlex.join(["env", f"WAYLAND_DISPLAY={os.environ.get('WAYLAND_DISPLAY', '')}",
                       "qs", "-p", str(Path(__file__).resolve().parents[2]),
                       "ipc", "call", "styleXVoxtype", "key"])
    # Keep exact registration handles: chord-wide unbind would remove the
    # user's own bindings. Hyprland resets handles on compositor reload.
    lua = ["local old = _G.style_x_voxtype_binds or {}", "local new = {}"]
    if chord:
        def add(action, opts=""):
            cmd = json.dumps(f"{base} {action}")
            lua.append(f"table.insert(new, assert(hl.bind({json.dumps(chord)}, hl.dsp.exec_cmd({cmd}), "
                       f"{{description={json.dumps(LABEL)}{opts}}})))")
        add("start" if mode == "push_to_talk" else "toggle")
        if mode == "push_to_talk":
            add("stop", ", release=true")
    lua = [lua[0], lua[1], "local ok, err = pcall(function()", *lua[2:], "end)",
           "if not ok then for _, b in ipairs(new) do b:remove() end; error(err) end",
           "for _, b in ipairs(old) do b:remove() end", "_G.style_x_voxtype_binds = new"]
    result = compositor("eval", "\n".join(lua))
    if result.returncode or result.stdout.strip() != "ok":
        raise ShortcutError("shortcut-unavailable")
