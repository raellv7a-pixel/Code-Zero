pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import qs.ryokuPort
import qs.modules.iris.components
import qs.modules.iris.style
import "Presentation.js" as Presentation

Item {
    id: root

    required property bool presented
    required property bool vertical
    required property bool grouped
    required property Item scene
    signal activated()

    readonly property real d: IrisStyle.density
    readonly property var options: Config.options?.iris?.notifications ?? ({})
    readonly property int count: Notifications.islandPending.length
    readonly property bool showCount: options.counter ?? true
    readonly property real markSize: Math.round(24 * d)
    readonly property real gap: Math.round(5 * d)
    readonly property real countSpace: Math.round(21 * d)
    readonly property real reserve: root.vertical ? implicitHeight : implicitWidth
    readonly property var origin: {
        if (!root.presented || root.width < 1 || root.height < 1) return null
        void (root.x + root.y + mark.x + mark.y)
        const p = mark.mapToItem(root.scene, 0, 0)
        return Qt.rect(p.x, p.y, mark.width, mark.height)
    }
    implicitWidth: markSize + 2 * gap + (showCount ? countSpace : 0)
    implicitHeight: markSize + 2 * gap + (vertical && showCount ? Math.round(11 * d) : 0)
    clip: true

    readonly property var sources: {
        if (!root.presented || !(root.options.cycleIcons ?? true) || !IrisStyle.duration(160)) return []
        const seen = new Set()
        const apps = []
        for (const n of Notifications.islandPending) {
            const key = Notifications.appKey(n)
            if (!key || seen.has(key)) continue
            seen.add(key)
            apps.push({key, streamerKey: n.streamerKey, name: String(n.appName ?? ""), icon: String(n.appIcon ?? ""), entry: String(n.desktopEntry ?? "")})
        }
        return apps
    }
    property int nextApp: 0
    property var targetApp: null
    property var displayedApp: null
    readonly property bool privateIcon: !!root.displayedApp && IrisStreamer.privateKey(root.displayedApp.streamerKey)
    onPrivateIconChanged: if (privateIcon) {
        swap.stop()
        root.targetApp = null
        root.displayedApp = null
        mark.opacity = 1
        mark.scale = 1
    }
    function select(app: var): void {
        root.targetApp = app
        if (root.presented && IrisStyle.duration(160) > 0) swap.restart()
        else {
            swap.stop()
            root.displayedApp = app
            mark.opacity = 1
            mark.scale = 1
        }
    }
    onSourcesChanged: {
        if (root.targetApp && !root.sources.some(app => app.key === root.targetApp.key)) root.select(null)
        if (root.nextApp >= root.sources.length) root.nextApp = 0
    }
    Timer {
        interval: Math.max(1200, Math.min(10000, root.options.cycleInterval ?? 3200))
        running: root.presented && root.sources.length > 0
        repeat: true
        onTriggered: {
            if (root.targetApp) root.select(null)
            else {
                root.select(root.sources[root.nextApp])
                root.nextApp = (root.nextApp + 1) % root.sources.length
            }
        }
    }
    SequentialAnimation {
        id: swap
        ParallelAnimation {
            NumberAnimation { target: mark; property: "opacity"; to: 0; duration: IrisStyle.duration(100) }
            NumberAnimation { target: mark; property: "scale"; to: 0.8; duration: IrisStyle.duration(100); easing.type: Easing.InQuad }
        }
        ScriptAction { script: root.displayedApp = root.targetApp }
        ParallelAnimation {
            NumberAnimation { target: mark; property: "opacity"; to: 1; duration: IrisStyle.duration(160) }
            NumberAnimation { target: mark; property: "scale"; to: 1; duration: IrisStyle.duration(190); easing.type: Easing.OutCubic }
        }
    }

    Rectangle {
        x: root.vertical ? Math.round((root.width - width) / 2) : root.gap
        y: Math.round((root.height - height) / 2)
        width: root.vertical ? root.markSize + root.gap : Math.max(0, root.width - 2 * root.gap)
        height: root.vertical ? Math.max(0, root.height - root.gap) : root.markSize + root.gap
        radius: Math.min(width, height) / 2
        color: root.grouped ? IrisStyle.fillHover : IrisStyle.fillQuiet
        border.width: root.grouped ? 1 : 0
        border.color: IrisStyle.hairlineStrong
    }
    Item {
        id: mark
        x: root.vertical ? Math.round((root.width - width) / 2) : root.gap
        y: Math.round((root.height - height - (root.vertical && root.showCount ? 11 * root.d : 0)) / 2)
        width: root.markSize
        height: width
        MaterialSymbol {
            anchors.centerIn: parent
            visible: !root.displayedApp
            text: "notifications"
            iconSize: Math.round(17 * root.d)
            color: IrisStyle.text
        }
        IrisNotificationIcon {
            anchors.centerIn: parent
            width: size
            height: size
            size: Math.round(16 * root.d)
            visible: root.displayedApp !== null
            showImage: false
            appName: root.displayedApp?.name ?? ""
            appIcon: Presentation.appIcon(String(root.displayedApp?.icon
                || (root.displayedApp?.entry ? DesktopEntries.byId(root.displayedApp.entry)?.icon : "") || ""))
        }
    }
    IrisText {
        visible: root.showCount
        x: root.vertical ? 0 : mark.x + mark.width
        y: root.vertical ? mark.y + mark.height - Math.round(3 * root.d) : 0
        width: root.vertical ? root.width : root.countSpace
        height: root.vertical ? Math.round(13 * root.d) : root.height
        horizontalAlignment: root.vertical ? Text.AlignHCenter : Text.AlignLeft
        verticalAlignment: Text.AlignVCenter
        text: root.count > 99 ? "99+" : String(root.count)
        font.family: IrisStyle.fontNumbers
        font.pixelSize: Math.round(11 * root.d)
        font.weight: IrisStyle.weight(Font.DemiBold)
        color: IrisStyle.text
    }
    Accessible.ignored: !root.presented
    Accessible.role: Accessible.Button
    Accessible.name: Translation.tr("Open Notification Center")
    Accessible.description: root.showCount ? Translation.tr("Pending notifications: %1").arg(root.count) : ""
    Accessible.onPressAction: if (root.presented) root.activated()
}
