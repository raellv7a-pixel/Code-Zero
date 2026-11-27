pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root

    readonly property string storeKey: "wm.hyprland.quickApps"
    property bool saving: false
    property string error: ""
    signal saved()
    signal failed()

    property bool backendReady: false
    readonly property bool supported: IrisWm.caps.specialWorkspace === true && backendReady
    readonly property var page: ({ id: "quickApps", title: "Quick Apps", icon: "apps", available: supported })
    readonly property var rows: [{
        section: "quickApps", group: "Your quick apps", path: "ryoku.quick-apps", label: "Quick Apps",
        description: "Use custom shortcuts to show and hide your favourite apps.",
        keywords: ["special workspace", "scratchpad", "apps rápidos", "atalhos de aplicativos"],
        glyph: "apps", kind: "list", fullWidth: true, summary: false,
        view: Qt.resolvedUrl("IrisQuickAppsPage.qml"), showIf: () => supported
    }]

    function refresh(): void {
        if (!probe.running) probe.running = true;
    }

    Component.onCompleted: root.refresh()

    Process {
        id: probe
        command: ["ryoku-hub", "desktop", "quick-apps", "supported"]
        stdout: StdioCollector { id: support }
        onExited: (code, status) => {
            root.backendReady = code === 0 && status === 0 && support.text.trim() === "true";
        }
    }

    function save(records: var): void {
        if (!root.supported || root.saving) return;
        root.error = "";
        root.saving = true;
        writer.exec(["ryoku-hub", "desktop", "quick-apps", "save", JSON.stringify(records)]);
    }

    function finish(code: int, status: int): void {
        if (!root.saving) return;
        root.saving = false;
        if (code !== 0 || status !== 0) {
            root.error = Translation.tr("Could not save Quick Apps: %1")
                .arg(failure.text.trim() || Translation.tr("The desktop backend did not complete the request."));
        } else {
            try {
                const records = JSON.parse(result.text);
                if (!Array.isArray(records)) throw new Error();
                // This operation outlives the page and only updates its own desktop leaf.
                const document = IrisDesktopSettings.store;
                document.committed = document.patched(JSON.parse(JSON.stringify(document.committed)), { [root.storeKey]: records });
            } catch (e) {
                root.error = Translation.tr("The desktop backend returned an invalid Quick Apps response.");
            }
        }
        if (root.error) root.failed();
        else root.saved();
    }

    Process {
        id: writer
        stdout: StdioCollector { id: result }
        stderr: StdioCollector { id: failure }
        onExited: (code, status) => root.finish(code, status)
        onRunningChanged: if (!running && root.saving) Qt.callLater(() => {
            if (!writer.running && root.saving) root.finish(-1, -1);
        })
    }
}
