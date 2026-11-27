pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import "ryokuSettings/Singletons" as Ryoku
import "ryokuSettings/lib/Subshells.js" as Subshells

Singleton {
    id: root

    readonly property var page: ({ id: "addons", cluster: 4, title: "Code-Zero Add-ons", icon: "extension" })
    readonly property var stylePage: ({ id: "shellStyles", cluster: 1, title: "Shell styles", icon: "dashboard_customize" })
    property var items: ({})
    property var errors: ({})
    property var queue: []
    property string confirmation: ""
    property string action: ""
    property string actionMessage: ""
    readonly property bool busy: reader.running || root.queue.length > 0 || writer.running
    readonly property string activeStyle: Ryoku.Settings.get("barStyle") || "iris"

    function refresh(page: string): void {
        if (root.busy) return;
        root.queue = page === "addons" ? ["plugins", "bundles"] : ["barstyles"];
        root.next();
    }

    function next(): void {
        if (!root.queue.length) return;
        reader.category = root.queue[0];
        root.queue = root.queue.slice(1);
        reader.exec(["sh", "-c", 'exec ryostore catalog --category "$1"', "sh", reader.category]);
    }

    function change(category: string, item: var, remove: bool): void {
        if (root.busy || (!remove && item.unavailable)) return;
        const key = category + "/" + item.id;
        if (remove && root.confirmation !== key) {
            root.action = key;
            root.confirmation = key;
            root.actionMessage = Translation.tr("Click Remove again to confirm.");
            return;
        }
        root.confirmation = "";
        root.action = key;
        root.actionMessage = Translation.tr("Working…");
        writer.category = category;
        let command;
        if (category === "plugins") {
            command = ["ryostore", "internal", remove ? "remove-guest" : "install-guest", category, item.id];
        } else if (remove) {
            command = ["ryoku-host", "app", "--label", "ryostore", "--", "kitty", "--class", "ryostore", "-e",
                "ryostore-install", "remove", "bundle", item.id];
        } else {
            command = ["ryostore", "install", category, item.id];
        }
        writer.exec(["sh", "-c", 'exec "$@"', "sh"].concat(command));
    }

    function itemRows(category: string, group: string): var {
        return (root.items[category] ?? []).reduce((rows, item) => {
            const key = category + "/" + item.id;
            const info = [item.summary || item.description, item.unavailableReason].filter(Boolean).join(" · ");
            const present = item.installed || item.installedCount > 0;
            const install = !item.installed || item.updateAvailable || (category === "bundles" && item.installedCount < item.totalCount);
            if (install || !present) {
                rows.push({ section: "addons", group, path: "ryoku.addons." + key, label: item.name || item.id,
                    kind: "action", button: item.updateAvailable ? "Update" : "Install", description: info,
                    locked: () => root.busy || item.unavailable,
                    run: () => root.change(category, item, false), note: () => root.action === key ? root.actionMessage : "" });
            }
            if (present) {
                rows.push({ section: "addons", group, path: "ryoku.addons.remove." + key,
                    label: item.name || item.id, kind: "action", button: "Remove", description: info,
                    locked: () => root.busy, run: () => root.change(category, item, true),
                    note: () => root.action === key && root.actionMessage ? root.actionMessage
                        : item.totalCount > 1 ? `${item.installedCount}/${item.totalCount}` : Translation.tr("Installed") });
            }
            return rows;
        }, []);
    }

    function styleRows(group: string, subshell: bool): var {
        const styles = (root.items.barstyles ?? []).filter(item => Subshells.isStyle(item.id) === subshell
            && (item.installed || item.id === root.activeStyle) && !item.unavailable);
        return styles.map(item => ({
            section: "shellStyles", group, path: "ryoku.styles." + item.id,
            label: item.name || item.id, description: "Select this style for the next shell load.",
            kind: "action", button: "Activate",
            locked: () => !Ryoku.Settings.ready || root.activeStyle === item.id,
            note: () => root.activeStyle === item.id ? Translation.tr("Active") : "",
            run: () => Ryoku.Settings.patch("barStyle", item.id)
        }));
    }

    readonly property var rows: [{ section: "addons", group: "Catalogue", path: "ryoku.addons.refresh",
        label: "Ryostore add-ons", description: "Read the Ryostore catalogues for plugins and bundles.",
        kind: "action", button: "Refresh", locked: () => root.busy, run: () => root.refresh("addons"),
        note: () => [root.errors.plugins, root.errors.bundles, root.actionMessage].filter(Boolean).join(" · ") },
        { section: "shellStyles", group: "Catalogue", path: "ryoku.styles.refresh", label: "Installed shell styles",
            kind: "action", button: "Refresh", locked: () => root.busy, run: () => root.refresh("shellStyles"),
            note: () => root.errors.barstyles || root.activeStyle }
    ].concat(root.itemRows("plugins", "Plugins"), root.itemRows("bundles", "Bundles"),
        root.styleRows("Bar styles", false), root.styleRows("Subshells", true))

    Process {
        id: reader
        property string category: ""
        stdout: StdioCollector { id: catalogue }
        stderr: StdioCollector { id: readFailure }
        onExited: code => {
            const nextErrors = Object.assign({}, root.errors);
            const categoryName = Translation.tr(({ plugins: "plugins", bundles: "bundles", barstyles: "bar styles" })[category]);
            let reply = null;
            if (code === 0) {
                try { reply = JSON.parse(catalogue.text); } catch (_) {}
            }
            if (Array.isArray(reply?.items)) {
                const nextItems = Object.assign({}, root.items);
                nextItems[category] = reply.items;
                root.items = nextItems;
                const error = reply.categories?.find(entry => entry.id === category)?.error;
                if (error)
                    nextErrors[category] = reply.offline
                        ? Translation.tr("Ryostore is offline; the %1 catalogue could not be refreshed.").arg(categoryName)
                        : String(error);
                else
                    delete nextErrors[category];
            } else {
                nextErrors[category] = readFailure.text.trim() || Translation.tr("Could not load the %1 catalogue.").arg(categoryName);
            }
            root.errors = nextErrors;
            Qt.callLater(root.next);
        }
    }

    Process {
        id: writer
        property string category: ""
        stderr: StdioCollector { id: writeFailure }
        onExited: code => {
            root.actionMessage = code === 0 ? Translation.tr("Request completed.")
                : (writeFailure.text.trim() || Translation.tr("Ryostore could not complete the request."));
            root.queue = [category];
            Qt.callLater(root.next);
        }
    }
}
