pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root

    property var choices: []
    property string selected: ""
    property string error: ""
    readonly property bool busy: reader.running || writer.running

    function load(): void {
        if (!root.busy) reader.running = true;
    }

    function set(slug: string): void {
        if (root.busy || slug === root.selected) return;
        root.error = "";
        writer.exec(["ryoku-hub", "lock", "set", slug]);
    }

    readonly property var rows: [
        { section: "lock", group: "Session lock and greeter", path: "ryoku.lock.theme", kind: "choice",
            label: "Installed lock screen theme", description: "Select the theme for the Code-Zero lock screen and sign-in screen.",
            state: () => root.selected, set: slug => root.set(slug), get choices() { return root.choices; },
            locked: () => root.busy || !root.choices.length, note: () => root.error },
        { section: "lock", group: "Session lock and greeter", path: "ryoku.lock.refresh", kind: "action",
            label: "Installed themes", button: "Refresh", run: () => root.load(), locked: () => root.busy }
    ]

    Process {
        id: reader
        command: ["ryoku-hub", "lock", "list"]
        stdout: StdioCollector { id: result }
        stderr: StdioCollector { id: readError }
        onExited: code => {
            if (code !== 0) {
                root.error = readError.text.trim() || Translation.tr("Could not read lock screen themes.");
                return;
            }
            try {
                const response = JSON.parse(result.text);
                root.choices = (response.skins ?? []).map(skin => ({ value: skin.slug, label: skin.name || skin.slug }));
                root.selected = response.active ?? "";
                if (response.error) root.error = response.error;
                else if (!root.choices.length) root.error = Translation.tr("No installed lock screen themes.");
            } catch (_) {
                root.error = Translation.tr("Could not read lock screen themes.");
            }
        }
    }

    Process {
        id: writer
        stderr: StdioCollector { id: writeError }
        onExited: code => {
            if (code !== 0) root.error = writeError.text.trim() || Translation.tr("Could not apply the lock screen theme.");
            // The session choice can be written even if the privileged greeter step failed.
            Qt.callLater(root.load);
        }
    }
}
