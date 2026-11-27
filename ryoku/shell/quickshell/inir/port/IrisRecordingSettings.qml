pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import "ryokuSettings/Singletons" as Ryoku
import "ryokuSettings/schema/RecordingPage.js" as RecordingSchema

Singleton {
    id: root

    readonly property var groups: ({
        QUALITY: "System recorder quality", FILE: "Recording files", ENCODER: "Recorder encoding",
        AUDIO: "Recording audio", DISCORD: "Discord copies", CONTROLS: "Recording controls"
    })
    readonly property var choiceLabels: ({
        cfr: "Constant", vfr: "Variable", medium: "Medium quality", high: "High quality", very_high: "Very high", ultra: "Ultra",
        quality: "Quality", cbr: "Fixed bitrate", native: "Native resolution", mp4: "MP4", mkv: "MKV", webm: "WebM",
        h264: "H.264", hevc: "HEVC", av1: "AV1", cpu: "CPU", gpu: "GPU", limited: "Limited", full: "Full",
        opus: "Opus", aac: "AAC", none: "No audio", system: "System audio", microphone: "Microphone",
        both: "System audio and microphone", veryfast: "Very fast", slow: "Slow", veryslow: "Very slow"
    })
    property var values: ({})
    property var audioSources: []
    property string audioSourceError: ""
    property bool busy: false
    property string error: ""

    function refresh(): void {
        if (!sourceReader.running) sourceReader.running = true;
        root.readSettings();
    }

    function readSettings(): void {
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
            if (ok) root.readSettings();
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
    Process {
        id: sourceReader
        command: ["pactl", "--format=json", "list", "sources"]
        stdout: StdioCollector { id: sourceReport }
        onExited: code => {
            if (code === 0) {
                try {
                    root.audioSources = JSON.parse(sourceReport.text).filter(source => typeof source.name === "string" && source.name !== "");
                    root.audioSourceError = "";
                    return;
                } catch (_) {}
            }
            root.audioSources = [];
            root.audioSourceError = Translation.tr("Could not list audio devices.");
        }
    }

    function choices(spec: var): var {
        if (spec.ctl !== "pick") {
            return (spec.opts ?? []).map(value => ({
                value, label: spec.key === "discordPreset" && value === "medium"
                    ? "Medium speed" : root.choiceLabels[value] ?? value
            }));
        }

        const choices = [{ value: "", label: "System default" }];
        const system = spec.key === "systemAudioSource";
        for (const source of root.audioSources) {
            const isMonitor = source.name.endsWith(".monitor");
            if (isMonitor !== system) continue;
            choices.push({ value: source.name, label: source.description || source.name });
        }
        const selected = root.values[spec.key];
        if (selected && !choices.some(choice => choice.value === selected)) {
            choices.push({ value: selected, label: Translation.tr("Unavailable device: %1").arg(selected) });
        }
        return choices;
    }

    readonly property var rows: [{ section: "capture", group: root.groups.QUALITY, path: "ryoku.record.refresh",
        label: "System recorder preferences", kind: "action", button: "Refresh", run: () => root.refresh(),
        locked: () => root.busy, note: () => root.error
    }].concat(RecordingSchema.rows.filter(spec => spec.src === "recording.json").map(spec => ({
        section: "capture", group: root.groups[spec.group], path: "ryoku.record." + spec.key,
        label: spec.label, description: spec.desc,
        kind: ({ seg: "choice", pick: "choice", step: "range", sw: "switch", text: "text" })[spec.ctl],
        get choices() { return root.choices(spec); },
        unit: spec.unit ? " " + spec.unit : "", placeholder: spec.eg ?? "",
        min: spec.lo, max: spec.hi, step: spec.step ?? 1,
        showIf: () => {
            if (spec.key === "bitrate") return root.values.bitrateMode === "cbr";
            if (spec.group === "DISCORD" && spec.key !== "discord") return root.values.discord === true;
            return true;
        },
        locked: () => root.busy || root.values[spec.key] === undefined,
        state: () => root.values[spec.key], set: value => root.set(spec.key, value),
        note: () => root.error || (spec.ctl === "pick" ? root.audioSourceError : "")
    })), [
        {
            section: "capture", group: root.groups.CONTROLS, path: "screenRecord.recordingOsd.autoHide",
            label: "Auto-hide floating recording controls",
            description: "Hide the floating controls automatically during a recording.", kind: "switch", fallback: false
        },
        {
            section: "capture", group: root.groups.CONTROLS, path: "screenRecord.recordingOsd.alwaysShow",
            label: "Show floating controls with Island",
            description: "Also show the floating recording controls when Island is active.", kind: "switch",
            fallback: false, state: () => Config.options.screenRecord?.recordingOsd?.alwaysShow ?? false,
            set: value => Config.setNestedValue("screenRecord.recordingOsd.alwaysShow", value)
        }
    ])
}
