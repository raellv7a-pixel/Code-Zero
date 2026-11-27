pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root
    readonly property var page: ({ id: "dictation", title: "Dictation", icon: "mic", cluster: 2 })
    property var status: ({})
    property string error: ""
    property string model: ""
    property string downloading: ""
    readonly property bool busy: worker.running
    readonly property var selected: (status.presets ?? []).find(preset => preset.key === status.selected)
    readonly property bool usable: !selected || (selected.cloud ? status.openaiKeySet : selected.present)

    function refresh(): void {
        if (!busy) worker.exec(["ryoku-hub", "voxtype", "get"]);
    }

    function run(verb: string, arg: string): void {
        if (busy) return;
        error = "";
        worker.exec(["ryoku-hub", "voxtype", verb, arg]);
    }

    function select(preset: string, enabled: bool): void {
        run("set", JSON.stringify({ preset, enabled }));
    }

    readonly property var rows: [
        { section: "dictation", group: "Voice typing", path: "ryoku.dictation.status", label: "Voxtype status",
            kind: "action", button: "Refresh", locked: () => root.busy, run: () => { root.error = ""; root.refresh(); },
            note: () => root.error || (root.status.installed === false ? "Voxtype is not installed." : "") },
        { section: "dictation", group: "Voice typing", path: "ryoku.dictation.enabled", label: "Enable voice typing", kind: "switch",
            showIf: () => root.status.installed === true, locked: () => root.busy || (!root.usable && !root.status.enabled),
            state: () => root.status.enabled === true, set: enabled => root.select(root.status.selected, enabled) },
        { section: "dictation", group: "Voice typing", path: "ryoku.dictation.engine", label: "Speech engine", kind: "choice",
            showIf: () => root.status.installed === true, locked: () => root.busy,
            get choices() { return (root.status.presets ?? []).filter(preset => preset.cloud ? root.status.openaiKeySet : preset.present)
                .map(preset => ({ value: preset.key, label: preset.label })); },
            state: () => root.status.selected ?? "", set: preset => root.select(preset, root.status.enabled === true) },
        { section: "dictation", group: "Models", path: "ryoku.dictation.downloadModel", label: "Local model to download", kind: "choice",
            showIf: () => root.status.installed === true, locked: () => root.busy,
            get choices() { return (root.status.presets ?? []).filter(preset => !preset.cloud && !preset.present)
                .map(preset => ({ value: preset.key, label: `${preset.label} · ${preset.size}` })); },
            state: () => root.model, set: name => root.model = name },
        { section: "dictation", group: "Models", path: "ryoku.dictation.download", label: "Download the selected model", kind: "action",
            button: "Download", showIf: () => root.status.installed === true,
            locked: () => root.busy || !(root.status.presets ?? []).some(preset => preset.key === root.model && !preset.present && !preset.cloud),
            run: () => { root.downloading = root.model; root.run("download", root.model); } },
        { section: "dictation", group: "Models", path: "ryoku.dictation.cancel", label: "Cancel this download", kind: "action",
            button: "Cancel", showIf: () => Boolean(root.downloading), run: () => worker.signal(15) }
    ]

    Process {
        id: worker
        stdout: StdioCollector { id: report }
        stderr: StdioCollector { id: failure }
        onExited: code => {
            const read = command[2] === "get";
            root.downloading = "";
            if (code !== 0) root.error = failure.text.trim() || Translation.tr("The dictation backend did not complete the request.");
            else if (read) {
                try { root.status = JSON.parse(report.text); }
                catch (_) { root.error = Translation.tr("Could not read Voxtype status."); }
            }
            if (!read) Qt.callLater(root.refresh);
        }
    }
}
