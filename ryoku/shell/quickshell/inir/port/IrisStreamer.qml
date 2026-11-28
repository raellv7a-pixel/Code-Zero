pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.services

Singleton {
    id: root

    readonly property bool manual: Config.options?.iris?.notifications?.streamerManual ?? false
    readonly property bool automatic: Config.options?.iris?.notifications?.streamerAuto ?? false
    readonly property var capture: watcher.frame
    readonly property bool sharing: capture?.active === true
    readonly property bool active: manual || (automatic && sharing)
    readonly property var apps: Config.options?.iris?.notifications?.streamerApps ?? []
    readonly property var appKeys: new Set(Array.from(apps, app => app.key))

    function setManual(value: bool): void {
        Config.setNestedValue("iris.notifications.streamerManual", value);
    }

    function setAutomatic(value: bool): void {
        Config.setNestedValue("iris.notifications.streamerAuto", value);
    }

    function setApp(app: var, selected: bool): void {
        if (!Config.ready || !app?.key || root.appKeys.has(app.key) === selected) return;
        const next = Array.from(root.apps).filter(item => item.key !== app.key);
        if (selected) next.push({ key: app.key, name: app.name, icon: app.icon || "" });
        Config.setNestedValue("iris.notifications.streamerApps", next);
    }

    function nameKey(value: var): string { return String(value ?? "").trim().toLowerCase(); }
    function desktopKey(value: var): string {
        const id = root.nameKey(value).replace(/\.desktop$/, "");
        return id ? "desktop:" + id : "";
    }

    function entryFor(source: var): var {
        const hint = String(source?.desktopEntry ?? "").trim();
        if (hint) return DesktopEntries.byId(hint.replace(/\.desktop$/i, "")) ?? DesktopEntries.byId(hint);
        const name = String(source?.appName ?? "").trim();
        if (!name) return null;
        const found = DesktopEntries.byId(name) ?? DesktopEntries.heuristicLookup(name);
        const key = root.nameKey(name);
        return found && [found.id, found.name, found.startupClass].some(value => root.nameKey(value) === key) ? found : null;
    }

    function keyFor(source: var): string {
        const entry = root.entryFor(source);
        const desktop = root.desktopKey(entry?.id || source?.desktopEntry);
        if (desktop) return desktop;
        const name = root.nameKey(source?.appName);
        return name ? "app:" + name : "";
    }

    function privateKey(key: string): bool {
        // While settings or the first auto-detection snapshot are loading, do
        // not send a selected notice through a presentation that cannot retract it.
        return !Config.ready || (root.appKeys.has(key) && (root.active || (root.automatic && root.capture === null)));
    }

    property Socket watcher: Socket {
        id: watcher
        property var frame: null
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/ryoku-shell.sock"
        Component.onCompleted: connected = true
        onConnectionStateChanged: {
            if (connected) {
                write("subscribe capture\n");
                flush();
            } else {
                // A transport restart is not evidence that a known share ended.
                reconnect.restart();
            }
        }
        parser: SplitParser {
            onRead: line => {
                try {
                    const value = JSON.parse(line);
                    if (typeof value.active === "boolean" && typeof value.supported === "boolean") watcher.frame = value;
                } catch (_) {}
            }
        }
    }

    Timer {
        id: reconnect
        interval: 2000
        onTriggered: if (!watcher.connected) watcher.connected = true
    }
}
