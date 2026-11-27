pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root

    readonly property var page: ({ id: "power", title: "Graphics & Power", cluster: 3, icon: "power_settings_new" })
    readonly property var reads: [["profiles", "cpu", "active"], ["cpu", "cpu", "caps"], ["gpu", "gpu", "tune", "caps"]]
    readonly property var optionLabels: ({
        "power-saver": "Power saver", powersave: "Power saver", balanced: "Balanced", performance: "Performance",
        default: "Default", balance_performance: "Prefer performance", balance_power: "Prefer power saving",
        power: "Maximum power saving", dynamic: "Dynamic", powersupersave: "Maximum power saving",
        auto: "Auto", low: "Low", high: "High"
    })
    property var caps: ({ profiles: {}, cpu: [], gpu: [] })
    property var queue: []
    property string error: ""
    readonly property bool busy: worker.running || root.queue.length > 0

    function next(): void {
        if (worker.running || !queue.length) return;
        const job = queue[0];
        queue = queue.slice(1);
        worker.job = job;
        worker.exec(["ryoku-hub"].concat(job.slice(1)));
    }

    function refresh(): void {
        if (busy) return;
        error = "";
        queue = reads.slice();
        next();
    }

    function write(args: var): void {
        if (busy) return;
        error = "";
        queue = [["", ...args]].concat(reads);
        next();
    }

    function tunable(entry: var, gpu: bool): var {
        const group = gpu ? "Graphics tuning" : entry.gpu === "idle" ? (entry.id.startsWith("battery.") ? "Idle on battery"
            : entry.id.startsWith("ac.") ? "Idle on AC" : "Idle") : entry.gpu === "battery" ? "Battery" : "Power profile";
        const value = () => {
            const live = root.caps[gpu ? "gpu" : "cpu"].find(row => row.gpu === entry.gpu && row.id === entry.id) ?? entry;
            return entry.kind === "toggle" ? live.value === "on" : entry.kind === "segment" ? live.value ?? "" : live.current ?? 0;
        };
        return {
            section: "power", group, path: "ryoku.power." + entry.gpu + "." + entry.id,
            kind: ({ toggle: "switch", stepper: "range", slider: "range", segment: "choice" })[entry.kind],
            label: entry.label, description: entry.desc, state: value, locked: () => root.busy,
            choices: (entry.options ?? []).map(value => ({ value, label: root.optionLabels[value] ?? value })),
            min: entry.min ?? 0, max: entry.max ?? 100, step: entry.stepBy ?? 1, unit: entry.unit ? " " + entry.unit : "",
            set: selected => root.write((gpu ? ["gpu", "tune", "set", entry.gpu] : ["cpu", "set",
                entry.gpu === "cpu" ? root.caps.profiles.activeProfile : entry.gpu]).concat(entry.id,
                entry.kind === "toggle" ? (selected ? "on" : "off") : String(selected)))
        };
    }

    readonly property var rows: [
        { section: "power", group: "Status", path: "ryoku.power.refresh", label: "Graphics and power capabilities",
            kind: "action", button: "Refresh", run: () => root.refresh(), locked: () => root.busy, note: () => root.error },
        { section: "power", group: "Power profile", path: "ryoku.power.profile", label: "Active power profile", kind: "choice",
            showIf: () => (root.caps.profiles.profiles ?? []).length > 0, locked: () => root.busy,
            get choices() { return (root.caps.profiles.profiles ?? []).map(value => ({ value, label: root.optionLabels[value] ?? value })); },
            state: () => root.caps.profiles.activeProfile ?? "", set: value => root.write(["cpu", "switch", value]) }
    ].concat(root.caps.cpu.filter(entry => entry.gpu !== "cpu" || root.caps.profiles.activeProfile).map(entry => root.tunable(entry, false)),
        root.caps.gpu.filter(entry => entry.risk === "safe").map(entry => root.tunable(entry, true)))

    Process {
        id: worker
        property var job
        stdout: StdioCollector { id: response }
        stderr: StdioCollector { id: failure }
        onExited: code => {
            if (code !== 0) {
                const message = failure.text.trim() || Translation.tr("Power settings are unavailable.");
                if (!root.error.includes(message)) root.error = root.error ? root.error + "\n" + message : message;
            } else if (job[0]) {
                try {
                    const updated = Object.assign({}, root.caps);
                    updated[job[0]] = JSON.parse(response.text) ?? (job[0] === "profiles" ? {} : []);
                    root.caps = updated;
                } catch (_) {
                    root.error = Translation.tr("Could not read power capabilities.");
                }
            }
            Qt.callLater(root.next);
        }
    }
}
