pragma ComponentBehavior: Bound

import QtQuick
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.pieces
import qs.modules.iris.style

Rectangle {
    id: root
    required property var windowRow
    required property OrbitGrid grid
    required property bool captureVisible
    required property int frameInterval
    readonly property string windowId: windowRow.id
    readonly property string label: windowRow.title || windowRow.appId
    readonly property bool selected: grid.windowId === windowId
    readonly property bool dragged: grid.draggedId === windowId
    readonly property bool showTitle: grid.options.titles === "always"
        || (grid.options.titles !== "off" && (hover.hovered || selected || !preview.hasContent))
    readonly property real d: IrisStyle.density
    radius: Math.min(IrisStyle.radiusTile, width / 6, height / 6)
    color: IrisStyle.surfaceHighOpaque
    opacity: dragged ? 0.4 : grid.matches(windowRow) ? 1 : 1 - (grid.options.dimMatches ?? 78) / 100
    z: dragged ? 0 : windowRow.floating ? 2 : 1
    clip: true

    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.onPressAction: grid.go(windowId, windowRow.workspace)

    SmartAppIcon {
        anchors.centerIn: parent
        visible: !preview.hasContent && Math.min(root.width, root.height) >= 14
        icon: IrisPieces.appIcon(root.windowRow.appId)
        fallback: "application-x-executable"
        iconSize: Math.min(48 * root.d, Math.min(root.width, root.height) * 0.44)
    }

    OrbitCapture {
        id: preview
        anchors.fill: parent
        toplevel: root.grid.captureHandles.get(root.windowId) ?? null
        opened: root.captureVisible && root.grid.capturing
        frameInterval: root.frameInterval
        geometryKey: [root.windowRow.workspace, root.windowRow.width, root.windowRow.height].join(":")
    }

    Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: title.implicitHeight + 6 * root.d
        visible: root.showTitle && parent.height >= height * 1.6
        color: IrisStyle.surfaceOpaque
        IrisText {
            id: title
            anchors { fill: parent; leftMargin: 6 * root.d; rightMargin: 6 * root.d }
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            role: IrisText.Meta
            text: root.label
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "transparent"
        radius: root.radius
        border.color: root.selected || hover.hovered ? IrisStyle.accent : IrisStyle.border
        border.width: root.selected ? 2 : 1
    }

    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
    TapHandler {
        onTapped: root.grid.go(root.windowId, root.windowRow.workspace)
    }
    DragHandler {
        id: drag
        target: null
        enabled: root.grid.canMove
        onGrabChanged: (transition, point) => {
            if (transition === PointerDevice.GrabExclusive)
                root.grid.startDrag(root.windowId, root.label, root.mapToItem(root.grid, point.position))
            else if (transition === PointerDevice.UngrabExclusive && root.dragged) root.grid.finishDrag()
            else if (transition === PointerDevice.CancelGrabExclusive) root.grid.cancelDrag(root.windowId)
        }
        onCentroidChanged: if (active && root.dragged)
            root.grid.dragPosition = root.mapToItem(root.grid, centroid.position)
        cursorShape: active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
    }
    Component.onDestruction: root.grid?.cancelDrag(root.windowId)
}
