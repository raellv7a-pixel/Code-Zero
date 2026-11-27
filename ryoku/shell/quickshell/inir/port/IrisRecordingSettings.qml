pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import "ryokuSettings/Singletons" as Ryoku
import "ryokuSettings/schema/RecordingPage.js" as RecordingSchema

Singleton {
    id: root

    readonly property var bounds: ({ fps: [1, 360, 1], bitrate: [500, 200000, 500], keyint: [1, 600, 1], audioBitrate: [0, 1024, 1] })
    readonly property var groups: ({ QUALITY: "System recorder quality", FILE: "Recording files", ENCODER: "Recorder encoding", AUDIO: "Recording audio" })
    readonly property var choiceLabels: ({
        cfr: "Constant", vfr: "Variable", medium: "Medium quality", high: "High quality", very_high: "Very high", ultra: "Ultra",
        quality: "Quality", cbr: "Fixed bitrate", native: "Native resolution", mp4: "MP4", mkv: "MKV", webm: "WebM",
        h264: "H.264", hevc: "HEVC", av1: "AV1", cpu: "CPU", gpu: "GPU", limited: "Limited", full: "Full",
        opus: "Opus", aac: "AAC"
    })
    property var values: ({})
    property bool busy: false
    property string error: ""

    function refresh(): void {
        if (busy) return;
        root.error = "";
        root.busy = true;
        reader.running = true;
    }

    function set(key: string, value: var): void {
        if (busy) return;
        busy = true;
        error = "";
        Ryoku.Settings.send("record.settings", { settings: { [key]: value } }, (ok, error) => {
            root.busy = false;
            if (ok) root.refresh();
            else root.error = error || Translation.tr("Could not save the recording preference.");
        });
    }

    Process {
        id: reader
        command: ["ryoku-shell", "record", "settings"]
        stdout: StdioCollector { id: report }
        stderr: StdioCollector { id: failure }
        onExited: code => {
            root.busy = false;
            if (code === 0) {
                try { root.values = JSON.parse(report.text); return; } catch (_) {}
            }
            root.error = failure.text.trim() || Translation.tr("Could not read recording preferences.");
        }
    }
    readonly property var rows: [{ section: "capture", group: root.groups.QUALITY, path: "ryoku.record.refresh",
        label: "System recorder preferences", kind: "action", button: "Refresh", run: () => root.refresh(),
        locked: () => root.busy, note: () => root.error
    }].concat(RecordingSchema.rows.filter(spec => spec.src === "recording.json").map(spec => ({
        section: "capture", group: root.groups[spec.group], path: "ryoku.record." + spec.key,
        label: spec.label, description: spec.desc, kind: ({ seg: "choice", step: "range", sw: "switch", text: "text" })[spec.ctl],
        choices: (spec.opts ?? []).map(value => ({ value, label: root.choiceLabels[value] ?? value })), unit: spec.unit ? " " + spec.unit : "",
        min: root.bounds[spec.key]?.[0], max: root.bounds[spec.key]?.[1], step: root.bounds[spec.key]?.[2],
        showIf: () => spec.key !== "bitrate" || root.values.bitrateMode === "cbr",
        locked: () => root.busy || root.values[spec.key] === undefined,
        state: () => root.values[spec.key], set: value => root.set(spec.key, value),
        note: () => root.error
    })))
}
