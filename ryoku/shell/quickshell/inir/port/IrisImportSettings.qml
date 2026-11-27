pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import "ryokuSettings/Singletons" as Ryoku
import "ryokuSettings/lib/Combos.js" as Combos

Singleton {
    id: root

    readonly property var page: ({ id: "import", cluster: 3, title: "Import configuration", icon: "move_to_inbox" })
    property var detection: null
    property var scan: null
    property var included: ({})
    property var conflictChoices: ({})
    property var remapped: ({})
    property var applied: null
    property var restored: null
    property string source: ""
    property string error: ""
    property bool confirmed: false
    readonly property bool busy: worker.running
    readonly property bool desktopBusy: IrisDesktopSettings.busy || IrisDesktopSettings.canRevert
    readonly property var appList: (root.scan?.apps ?? []).filter(app => app.present && !app.error)
    readonly property var selected: root.appList.filter(app => root.included[app.id] !== false)
    readonly property var conflicts: root.selected.reduce((all, app) => all.concat(app.conflicts ?? []), [])
    readonly property bool remapInvalid: root.conflicts.some(conflict => {
        if (root.conflictChoices[conflict.norm] !== "remap") return false;
        const chord = Combos.normKeys(root.remapped[conflict.norm] ?? "");
        return !chord || root.conflicts.some(other => other.norm === chord)
            || root.conflicts.some(other => other.norm !== conflict.norm && root.conflictChoices[other.norm] === "remap"
                && Combos.normKeys(root.remapped[other.norm] ?? "") === chord);
    })

    function refresh(): void {
        if (!root.detection && !root.busy) root.run("detect", []);
    }

    function editSource(value: string): void {
        root.source = value.trim();
        root.scan = null;
        root.confirmed = false;
        root.error = "";
    }

    function option(map: var, key: string, value: var): var {
        root.confirmed = false;
        const copy = Object.assign({}, map);
        copy[key] = value;
        return copy;
    }

    function run(verb: string, args: var, input: var): void {
        if (root.busy) return;
        root.error = "";
        worker.verb = verb;
        worker.input = input ?? "";
        worker.stdinEnabled = worker.input !== "";
        worker.exec(["ryoku-hub", "import", verb].concat(args));
    }

    function apply(): void {
        if (root.busy || root.desktopBusy || !root.confirmed || root.remapInvalid || !root.selected.length) return;
        const apps = Object.create(null);
        const conflicts = Object.create(null);
        for (const app of root.selected) apps[app.id] = { include: true };
        for (const conflict of root.conflicts) {
            const choice = root.conflictChoices[conflict.norm] ?? "ryoku";
            conflicts[conflict.norm] = choice === "remap" ? { remap: root.remapped[conflict.norm] } : choice;
        }
        root.confirmed = false;
        root.run("apply", ["-"], JSON.stringify({ source: root.scan.source, apps, conflicts }));
    }

    function row(id: string, group: string, label: string, kind: string, extra: var): var {
        return Object.assign({ section: "import", group, path: "ryoku.import." + id, label, kind }, extra);
    }

    readonly property var rows: [
        root.row("source", "Source", "Configuration folder or Git URL", "text", {
            description: "Scan first to review the files and resolve any shortcut conflicts before applying.",
            state: () => root.source, set: value => root.editSource(value), locked: () => root.busy
        }),
        root.row("detect", "Source", "Use detected configuration", "action", {
            button: "Use detected path", showIf: () => !!root.detection?.found,
            note: () => root.detection?.path ?? "", locked: () => root.busy,
            run: () => root.editSource(root.detection.path)
        }),
        root.row("scan", "Source", "Scan source", "action", {
            button: "Analyze", locked: () => root.busy || !root.source,
            run: () => root.run("scan", [root.source]), note: () => root.error
        })
    ].concat((root.scan?.apps ?? []).filter(app => app.present || app.error).map(app => root.row("app." + app.id, "Review", app.name,
        app.error ? "info" : "switch", {
            description: [Translation.tr(app.summary), Translation.tr(app.error), ...(app.losses ?? []).map(loss => loss.raw || Translation.tr(loss.detail)),
                ...(app.items ?? []).map(item => item.raw)].filter(Boolean).join("\n"),
            state: () => app.error ? Translation.tr("Unavailable") : root.included[app.id] !== false,
            set: value => { if (!app.error) root.included = root.option(root.included, app.id, value); }, locked: () => root.busy
        })), root.conflicts.reduce((rows, conflict, index) => rows.concat([
        root.row("conflict." + index, "Shortcut conflicts", conflict.combo, "choice", {
            description: Translation.tr(conflict.ryoku?.desc || conflict.ryoku?.action || "") + " ↔ " + (conflict.mine?.desc ? Translation.tr(conflict.mine.desc) : (conflict.mine?.raw ?? "")),
            choices: [{ label: "Keep Code-Zero’s", value: "ryoku" }, { label: "Use imported", value: "mine" }, { label: "Remap imported", value: "remap" }],
            state: () => root.conflictChoices[conflict.norm] ?? "ryoku",
            set: value => { root.conflictChoices = root.option(root.conflictChoices, conflict.norm, value); }, locked: () => root.busy
        }),
        root.row("remap." + index, "Shortcut conflicts", Translation.tr("New shortcut for %1").arg(conflict.combo), "text", {
            description: "Enter a distinct chord, for example Super+Shift+F.", showIf: () => root.conflictChoices[conflict.norm] === "remap",
            state: () => root.remapped[conflict.norm] ?? "",
            set: value => { root.remapped = root.option(root.remapped, conflict.norm, String(value).trim()); }, locked: () => root.busy
        })
    ]), []), [
        root.row("confirm", "Apply", "Confirm reviewed changes", "switch", {
            description: "Import layers the selected configuration over Code-Zero and keeps a restorable backup.",
            showIf: () => !!root.scan, state: () => root.confirmed, set: value => { root.confirmed = value; },
            locked: () => root.busy || root.desktopBusy || root.remapInvalid || !root.selected.length,
            note: () => root.desktopBusy ? Translation.tr("Save or discard pending desktop changes first.")
                : root.remapInvalid ? Translation.tr("Resolve empty or overlapping shortcut remaps first.") : root.error
        }),
        root.row("apply", "Apply", "Apply import", "action", {
            button: "Apply", showIf: () => !!root.scan, locked: () => root.busy || root.desktopBusy || !root.confirmed,
            run: () => root.apply()
        }),
        root.row("result", "Results", "Files changed", "info", {
            showIf: () => !!root.applied || !!root.restored,
            description: root.restored ? (root.restored.restored ?? []).join("\n")
                : (root.applied?.filesWritten ?? []).concat(root.applied?.unresolved ?? []).join("\n"),
            state: () => root.restored ? Translation.tr("Restored") : Translation.tr("Backup: %1").arg(root.applied?.backupDir ?? "")
        }),
        root.row("undo", "Results", "Restore the last import backup", "action", {
            button: "Undo last import", locked: () => root.busy || root.desktopBusy,
            run: () => root.run("undo", []), note: () => root.error
        }),
        root.row("reload", "Results", "Reload the compositor", "action", {
            button: "Reload", showIf: () => !!root.applied || !!root.restored,
            locked: () => root.busy || root.desktopBusy,
            run: () => Ryoku.Settings.send("wm.act", { action: "config.reload", args: [] })
        })
    ])

    Process {
        id: worker
        property string verb: ""
        property string input: ""
        stdout: StdioCollector { id: output }
        stderr: StdioCollector { id: failure }
        onStarted: {
            if (!input) return;
            write(input);
            stdinEnabled = false;
        }
        onExited: code => {
            if (code !== 0) {
                root.error = failure.text.trim() || Translation.tr("Could not complete the configuration import operation.");
                return;
            }
            let value;
            try { value = JSON.parse(output.text); }
            catch (error) { root.error = Translation.tr("Could not read the import backend’s result."); return; }
            switch (verb) {
            case "detect":
                root.detection = value;
                break;
            case "scan":
                root.included = ({});
                root.conflictChoices = ({});
                root.remapped = ({});
                root.confirmed = false;
                root.scan = value;
                break;
            case "apply":
                root.applied = value;
                root.restored = null;
                root.scan = null;
                IrisDesktopSettings.retry();
                break;
            case "undo":
                root.restored = value;
                root.applied = null;
                root.scan = null;
                IrisDesktopSettings.retry();
                break;
            }
        }
    }
}
