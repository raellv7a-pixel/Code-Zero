pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core

Column {
    id: root
    property var spec: null
    property bool choosing: false
    onChoosingChanged: if (choosing) Notifications.ensureInitialized()
    spacing: PrismTheme.dp(9)

    readonly property var candidates: {
        if (!root.choosing) return [];
        const apps = new Map();
        for (const entry of DesktopEntries.applications.values) {
            if (entry.noDisplay || !entry.id) continue;
            const key = IrisStreamer.desktopKey(entry.id);
            apps.set(key, { key, name: entry.name || entry.id, icon: entry.icon || "" });
        }
        for (const notice of Notifications.list) {
            const key = notice.streamerKey;
            if (!key || !notice.appName || apps.has(key)) continue;
            apps.set(key, { key, name: notice.appName, icon: notice.appIcon || "" });
        }
        return Array.from(apps.values()).filter(app => !IrisStreamer.appKeys.has(app.key))
            .sort((a, b) => a.name.localeCompare(b.name))
            .map(app => Object.assign(app, { desktopId: app.key, iconSource: root.iconFor(app.icon) }));
    }

    function iconFor(icon: string): string { return AppSearch.resolveIcon(icon, "application-x-executable"); }

    PrismText {
        width: root.width
        text: IrisStreamer.active ? (IrisStreamer.automatic && IrisStreamer.sharing
                ? Translation.tr("Streamer Mode is on: screen sharing detected.") : Translation.tr("Streamer Mode is on."))
            : Translation.tr("Streamer Mode is off.")
        wrapMode: Text.Wrap
        color: PrismTheme.ink2
    }
    PrismText {
        visible: IrisStreamer.automatic && IrisStreamer.capture?.supported !== true
        width: root.width
        text: Translation.tr("Automatic detection is not available right now. You can still turn it on manually.")
        wrapMode: Text.Wrap
        color: PrismTheme.ink2
    }

    Repeater {
        model: IrisStreamer.apps
        delegate: RowLayout {
            required property var modelData
            width: root.width
            spacing: PrismTheme.dp(9)
            Item {
                Layout.preferredWidth: PrismTheme.dp(24)
                Layout.preferredHeight: Layout.preferredWidth
                Image {
                    id: appIcon
                    anchors.fill: parent
                    source: root.iconFor(modelData.icon || "")
                    fillMode: Image.PreserveAspectFit
                }
                PrismGlyph {
                    anchors.centerIn: parent
                    visible: appIcon.status !== Image.Ready
                    text: "apps"
                    color: PrismTheme.ink2
                }
            }
            PrismText {
                Layout.fillWidth: true
                text: modelData.name
                textFormat: Text.PlainText
                elide: Text.ElideRight
            }
            PrismPill {
                text: Translation.tr("Remove")
                glyph: "remove_circle_outline"
                tone: "quiet"
                onClicked: IrisStreamer.setApp(modelData, false)
            }
        }
    }
    PrismText {
        width: root.width
        visible: IrisStreamer.apps.length === 0
        text: Translation.tr("No apps selected. Other apps continue to notify you normally.")
        wrapMode: Text.Wrap
        color: PrismTheme.ink2
    }
    PrismPill {
        text: root.choosing ? Translation.tr("Cancel") : Translation.tr("Add app")
        glyph: root.choosing ? "close" : "add"
        tone: "quiet"
        enabled: Config.ready
        onClicked: root.choosing = !root.choosing
    }
    Loader {
        id: picker
        width: root.width
        height: active ? PrismTheme.dp(280) : 0
        active: root.choosing
        visible: active
        onLoaded: Qt.callLater(() => picker.item?.open())
        sourceComponent: IrisAppPicker {
            desktopMode: true
            showDesktopId: false
            title: Translation.tr("Choose an app")
            filterPlaceholder: Translation.tr("Filter apps…")
            motionEnabled: PrismTheme.motion
            apps: root.candidates
            onDismissed: root.choosing = false
            onPicked: key => {
                const app = root.candidates.find(candidate => candidate.key === key);
                if (app) IrisStreamer.setApp(app, true);
                root.choosing = false;
            }
        }
    }
}
