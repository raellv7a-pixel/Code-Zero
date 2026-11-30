pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.services
import qs.ryokuPort
import qs.modules.iris.style
import qs.modules.iris.components

Column {
    id: root
    required property OrbitGrid grid
    required property var workspace
    required property var output
    required property bool inViewport
    readonly property real d: IrisStyle.density
    readonly property bool activeWorkspace: workspace.special
        ? output.activeSpecialWorkspace === workspace.id : workspace.active
    readonly property bool selected: grid.workspaceId === workspace.id
    readonly property var windows: grid.windowsByWorkspace.get(workspace.id) ?? []
    readonly property string name: {
        if (workspace.special) return workspace.name === "special"
            ? Translation.tr("Special workspace") : workspace.name.replace(/^special:/, "")
        if (workspace.index > 0 && (grid.options.labels === "number" || workspace.name === String(workspace.index)))
            return Translation.tr("Workspace %1").arg(workspace.index)
        return workspace.name
    }
    readonly property var layout: {
        const placed = [], overflow = []
        for (const window of root.windows) {
            const x = window.x - root.output.x, y = window.y - root.output.y
            if (window.width > 0 && window.height > 0 && x < root.output.width && y < root.output.height
                && x + window.width > 0 && y + window.height > 0) placed.push(window)
            else overflow.push(window)
        }
        return { placed, overflow }
    }
    spacing: Math.round(6 * d)
    onSelectedChanged: if (selected) Qt.callLater(() => { if (root.selected) root.grid.reveal(root) })

    Item {
        width: parent.width
        height: caption.implicitHeight + 4 * root.d
        IrisText {
            id: caption
            width: Math.max(0, parent.width - stateLabel.implicitWidth - 8 * root.d)
            anchors.verticalCenter: parent.verticalCenter
            text: root.name
            elide: Text.ElideRight
            color: root.selected ? IrisStyle.accent : IrisStyle.text
            font.weight: IrisStyle.weight(Font.DemiBold)
        }
        IrisText {
            id: stateLabel
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            role: IrisText.Meta
            text: [root.workspace.special ? Translation.tr("Special") : "",
                root.activeWorkspace ? Translation.tr("Active") : ""].filter(Boolean).join(" · ")
            color: IrisStyle.textSecondary
        }
    }

    Rectangle {
        id: canvas
        readonly property real ratio: Math.max(1, root.output.width) / Math.max(1, root.output.height)
        readonly property real factor: width / Math.max(1, root.output.width)
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(root.width, (root.grid.options.cardHeight ?? 440) * root.d * ratio)
        height: width / ratio
        color: IrisStyle.surfaceHighestOpaque
        radius: IrisStyle.radiusCard
        clip: true

        Accessible.role: Accessible.Button
        Accessible.name: root.name
        Accessible.onPressAction: root.grid.go("", root.workspace.id)

        Image {
            anchors.fill: parent
            source: (root.grid.options.wallpaper ?? true) && root.grid.opened
                ? IrisWallpaper.currentPath(root.output.name) : ""
            asynchronous: true
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(Math.ceil(canvas.width / 32) * 32, Math.ceil(canvas.height / 32) * 32)
            opacity: 0.65
        }
        IrisText {
            anchors.centerIn: parent
            visible: root.windows.length === 0
            text: Translation.tr("Empty")
            color: IrisStyle.textSecondary
            role: IrisText.Meta
        }
        TapHandler { onTapped: root.grid.go("", root.workspace.id) }
        HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }

        Repeater {
            model: ScriptModel { values: root.layout.placed; objectProp: "id" }
            OrbitWindow {
                required property var modelData
                grid: root.grid
                windowRow: modelData
                x: (windowRow.x - root.output.x) * canvas.factor
                y: (windowRow.y - root.output.y) * canvas.factor
                width: Math.max(1, windowRow.width * canvas.factor)
                height: Math.max(1, windowRow.height * canvas.factor)
                captureVisible: root.inViewport && width >= 24 && height >= 16
                frameInterval: root.activeWorkspace ? root.grid.frameInterval : 0
            }
        }
        DropArea {
            id: drop
            anchors.fill: parent
            keys: ["style-x-orbit-window"]
            enabled: root.grid.canDrop(root.workspace.id)
            onDropped: event => { if (root.grid.move(root.workspace.id)) event.accept(Qt.MoveAction) }
        }
        Rectangle {
            z: 4
            anchors.fill: parent
            color: drop.containsDrag ? IrisStyle.fillHover : "transparent"
            opacity: drop.containsDrag ? 0.7 : 1
            border.width: root.selected || drop.containsDrag ? 2 : 1
            border.color: root.selected || drop.containsDrag ? IrisStyle.accent
                : root.activeWorkspace || hover.hovered ? IrisStyle.borderStrong : IrisStyle.border
            radius: canvas.radius
        }
    }

    Flow {
        visible: root.layout.overflow.length > 0
        width: parent.width
        spacing: 4 * root.d
        Repeater {
            model: ScriptModel { values: root.layout.overflow; objectProp: "id" }
            OrbitWindow {
                required property var modelData
                grid: root.grid
                windowRow: modelData
                width: Math.min(root.width, 100 * root.d)
                height: 56 * root.d
                captureVisible: root.inViewport
                frameInterval: 0
            }
        }
    }
}
