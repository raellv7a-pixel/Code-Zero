pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root

    readonly property var fields: [
        ["display.fillMode", "Scaling", "Image fit", "How the image fills a screen."],
        ["transition.enabled", "Transition", "Animate the change", "Animate when a wallpaper is applied."],
        ["transition.family", "Transition", "Transition style", "Choose the effect family used for the change."],
        ["transition.durationMs", "Transition", "Duration", "Length of the wallpaper transition.", " ms"],
        ["videoPreview.enabled", "Live wallpapers", "Video previews", "Preview video wallpapers in the library."],
        ["wallpaper.video_enabled", "Live wallpapers", "Play video wallpapers", "Turn off to show still frames instead."],
        ["features.videoAutoScale", "Live wallpapers", "Scale video automatically", "Fit live wallpaper videos to the output."],
        ["playback.fullscreen", "Live wallpapers", "Pause on fullscreen", "Pause when a fullscreen window is visible."],
        ["playback.gameMode", "Live wallpapers", "Pause in Game Mode", "Pause on all displays while Game Mode is active."],
        ["wallpaperMute", "Wallpaper audio", "Mute wallpaper audio", "Silence video and Workshop wallpaper audio."],
        ["wallpaperVolume", "Wallpaper audio", "Wallpaper volume", "Playback volume for animated wallpapers.", " %"]
    ]
    property var schema: ({})
    property var values: ({})
    property string error: ""
    property string pending: ""
    property int serial: 0
    property string outbound: ""

    function request(method: string, params: var): void {
        if (root.pending) return;
        root.pending = method;
        root.outbound = JSON.stringify({ id: ++root.serial, method, params }) + "\n";
        deadline.restart();
        if (rpc.connected) root.send();
        else rpc.connected = true;
    }

    function send(): void {
        if (!root.outbound) return;
        rpc.write(root.outbound);
        rpc.flush();
        root.outbound = "";
    }

    function readValues(): void {
        root.request("settings.get", { keys: root.fields.map(field => field[0]) });
    }

    function refresh(): void {
        if (root.pending) return;
        root.error = "";
        if (Object.keys(root.schema).length) root.readValues();
        else root.request("settings.schema", {});
    }

    function set(key: string, value: var): void {
        if (root.pending) return;
        root.error = "";
        root.request("settings.set", { values: { [key]: value } });
    }

    function finish(line: string): void {
        let reply;
        try { reply = JSON.parse(line); } catch (_) { return; }
        if (reply.id !== root.serial || !root.pending) return;
        const method = root.pending;
        deadline.stop();
        root.pending = "";
        if (reply.error) {
            root.error = reply.error.message;
            return;
        }
        if (method === "settings.schema") {
            const keys = new Set(root.fields.map(field => field[0]));
            const selected = {};
            for (const spec of (reply.result?.keys ?? []))
                if (keys.has(spec.key)) selected[spec.key] = spec;
            root.schema = selected;
            root.readValues();
        } else if (method === "settings.get") {
            root.values = reply.result?.values ?? {};
        } else {
            root.readValues();
        }
    }

    readonly property var rows: [{
        section: "wallpaper", group: "Library", path: "ryoku.wallpaper.refresh", label: "Wallpaper preferences",
        kind: "action", button: "Refresh", locked: () => Boolean(root.pending),
        run: () => root.refresh(), note: () => root.error
    }].concat(root.fields.filter(field => root.schema[field[0]]).map(field => {
        const [key, group, label, description, unit] = field;
        const spec = root.schema[key];
        return {
            section: "wallpaper", group, path: "ryoku.wallpaper." + key, label, description,
            kind: ({ bool: "switch", enum: "choice", number: "range" })[spec.type],
            choices: (spec.options ?? []).map(value => ({ value, label: value.charAt(0).toUpperCase() + value.slice(1) })),
            min: spec.min, max: spec.max, step: spec.step, unit, fallback: spec.default,
            state: () => root.values[key] ?? spec.default, set: value => root.set(key, value),
            locked: () => Boolean(root.pending), note: () => root.error,
            showIf: () => !["transition.family", "transition.durationMs"].includes(key)
                || (root.values["transition.enabled"] ?? root.schema["transition.enabled"]?.default) === true
        };
    }))

    Socket {
        id: rpc
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/ryogami.sock"
        onConnectionStateChanged: if (connected) root.send()
        parser: SplitParser { onRead: line => root.finish(line) }
    }

    Timer {
        id: deadline
        interval: 4000
        onTriggered: {
            root.pending = "";
            root.outbound = "";
            rpc.connected = false;
            root.error = Translation.tr("Ryogami did not answer.");
        }
    }
}
