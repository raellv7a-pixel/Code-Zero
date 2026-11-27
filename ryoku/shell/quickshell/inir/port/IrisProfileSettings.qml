pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Ryoku.Ui.Singletons as Ryoku
import qs.services

Singleton {
    id: root

    readonly property var page: ({ id: "profile", cluster: 4, title: "Profile", icon: "badge" })
    readonly property bool busy: worker.running
    property string result: ""

    function field(key: string, label: string, description: string): var {
        return {
            section: "profile", group: "Identity", path: "ryoku.profile.text." + key,
            label, description, kind: "text", state: () => Ryoku.ProfileStore.get("text." + key, ""),
            set: value => {
                const text = {};
                text[key] = String(value);
                Ryoku.ProfileStore.put({ text });
            },
            locked: () => root.busy
        };
    }

    function transferRow(operation: string, label: string, description: string): var {
        return {
            section: "profile", group: "Sharing", path: "ryoku.profile." + operation, label, description,
            kind: "list", view: Qt.resolvedUrl("IrisProfileTransfer.qml"), operation,
            locked: () => root.busy, note: () => root.result
        };
    }

    readonly property var rows: [
        root.field("name", "Profile name", "Override the name shown on your Code-Zero profile. Clear to use the default."),
        root.field("tagline", "Profile tagline", "Override the tagline shown on your Code-Zero profile. Clear to use the default."),
        root.transferRow("import", "Import a Code-Zero profile", "Replace the current profile and its artwork from a .ryoprofile file."),
        root.transferRow("export", "Export your Code-Zero profile", "Save your profile and its artwork together in a .ryoprofile file.")
    ]

    function transfer(operation: string, selection: url): void {
        const url = String(selection);
        if (root.busy || !url.startsWith("file://")) return;
        const path = decodeURIComponent(url.slice(7));
        const user = (Quickshell.env("USER") || "profile").replace(/[^a-zA-Z0-9_-]/g, "_");
        root.result = "";
        worker.exec(["ryoku-hub", "profile", operation, operation === "export" ? `${path}/ryoku-${user}.ryoprofile` : path]);
    }

    Process {
        id: worker
        stderr: StdioCollector { id: failure }
        onExited: code => {
            root.result = code === 0 ? Translation.tr("Profile transfer complete.")
                : (failure.text.trim() || Translation.tr("Profile transfer failed."));
        }
    }
}
