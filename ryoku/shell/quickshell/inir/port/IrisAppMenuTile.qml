pragma ComponentBehavior: Bound

import QtQuick
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style
import qs.ryokuPort
import qs.services

Item {
    id: root

    required property var entry
    required property bool listMode
    property bool current: false
    property bool dragging: false
    property bool acceptsDrop: false
    property bool acceptsReorder: false
    property bool dropAfter: false
    property bool dropInto: false
    property bool horizontal: !listMode
    property bool compact: false
    signal activated()
    signal optionsRequested()
    signal dragStarted(point scenePosition)
    signal dragMoved(point scenePosition)
    signal dragFinished(bool canceled)
    signal dropped(bool after, bool into)

    readonly property real d: IrisStyle.density
    readonly property bool folder: entry.kind === "folder"
    readonly property bool category: entry.kind === "category"
    readonly property real iconSize: Math.round((compact ? 26 : listMode ? 32 : 48) * d)
    readonly property var members: folder ? entry.folder.apps.filter(id =>
        IrisAppMenuStore.byId[id] && !IrisAppMenuStore.isHidden(id)) : []
    readonly property string detail: folder ? String(members.length) : category ? String(entry.count) : ""

    Accessible.role: Accessible.Button
    Accessible.name: entry?.title ?? ""
    Accessible.description: folder || category ? Translation.tr("Apps: %1").arg(detail) : ""
    Accessible.selectable: true
    Accessible.selected: current
    Accessible.onPressAction: root.activated()

    Rectangle {
        anchors.fill: parent
        anchors.margins: 2 * root.d
        radius: IrisStyle.radiusRow
        color: target.containsDrag && root.dropInto ? IrisStyle.tintFillHover(IrisStyle.accent)
            : root.current ? IrisStyle.rowSelectionFill
            : pointer.hovered && !root.dragging ? IrisStyle.fillHover : "transparent"
        border.color: IrisStyle.accent
        border.width: target.containsDrag && root.dropInto ? 1 : 0
    }

    Item {
        id: artwork
        width: root.iconSize
        height: width
        x: root.listMode ? Math.round(10 * root.d) : Math.round((root.width - width) / 2)
        y: root.listMode ? Math.round((root.height - height) / 2) : Math.round(10 * root.d)

        Rectangle {
            anchors.fill: parent
            visible: root.folder || root.category
            radius: IrisStyle.radiusSmall
            color: IrisStyle.tintFill(IrisStyle.accent)
        }
        AppIcon {
            anchors.fill: parent
            entry: root.entry.app ?? null
            visible: !!entry
        }
        MaterialSymbol {
            anchors.centerIn: parent
            visible: root.category || (root.folder && root.members.length === 0)
            text: root.folder ? "folder_open" : root.entry.glyph ?? "apps"
            color: IrisStyle.accent
            iconSize: Math.round(artwork.width * 0.53)
        }
        Grid {
            anchors.centerIn: parent
            columns: 2
            spacing: Math.round(2 * root.d)
            Repeater {
                model: Math.min(4, root.members.length)
                delegate: AppIcon {
                    required property int index
                    entry: IrisAppMenuStore.byId[root.members[index]] ?? null
                    width: Math.round(artwork.width * 0.33)
                    height: width
                }
            }
        }
    }

    IrisText {
        anchors.left: root.listMode ? artwork.right : parent.left
        anchors.leftMargin: Math.round((root.listMode ? 12 : 7) * root.d)
        anchors.right: parent.right
        anchors.rightMargin: root.listMode && count.visible ? count.width + 25 * root.d : 7 * root.d
        anchors.top: root.listMode ? undefined : artwork.bottom
        anchors.topMargin: Math.round(6 * root.d)
        anchors.verticalCenter: root.listMode ? parent.verticalCenter : undefined
        role: root.listMode ? IrisText.Name : IrisText.Meta
        color: IrisStyle.text
        text: root.entry?.title ?? ""
        textFormat: Text.PlainText
        elide: Text.ElideRight
        horizontalAlignment: root.listMode ? Text.AlignLeft : Text.AlignHCenter
        wrapMode: root.listMode ? Text.NoWrap : Text.Wrap
        maximumLineCount: root.listMode ? 1 : 2
    }
    IrisText {
        id: count
        visible: root.listMode && !root.compact && root.detail.length > 0
        anchors.right: parent.right
        anchors.rightMargin: Math.round(12 * root.d)
        anchors.verticalCenter: parent.verticalCenter
        role: IrisText.Value
        text: root.detail
    }

    Rectangle {
        visible: target.containsDrag && root.acceptsReorder && !root.dropInto
        x: root.horizontal ? (root.dropAfter ? root.width - width : 0) : 4 * root.d
        y: root.horizontal ? 4 * root.d : (root.dropAfter ? root.height - height : 0)
        width: root.horizontal ? 2 : root.width - x * 2
        height: root.horizontal ? root.height - y * 2 : 2
        radius: 1
        color: IrisStyle.accent
    }

    HoverHandler {
        id: pointer
        cursorShape: Qt.PointingHandCursor
    }
    TapHandler {
        property bool held: false
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onPressedChanged: if (pressed) held = false
        onTapped: (_, button) => {
            if (held) return
            if (button === Qt.RightButton) {
                if (!root.category) root.optionsRequested()
            } else root.activated()
        }
        onLongPressed: if (!root.category) {
            held = true
            root.optionsRequested()
        }
    }
    DragHandler {
        target: null
        enabled: !root.category
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
        onActiveChanged: if (active) root.dragStarted(centroid.scenePosition)
        onCentroidChanged: if (active) root.dragMoved(centroid.scenePosition)
        onGrabChanged: transition => {
            if (transition === PointerDevice.UngrabExclusive) root.dragFinished(false)
            else if (transition === PointerDevice.CancelGrabExclusive) root.dragFinished(true)
        }
    }
    DropArea {
        id: target
        anchors.fill: parent
        enabled: root.acceptsDrop || root.acceptsReorder
        keys: ["iris-app-menu"]
        function place(drag: var): void {
            const fraction = root.horizontal ? drag.x / width : drag.y / height
            root.dropAfter = fraction > 0.5
            root.dropInto = root.acceptsDrop && (!root.acceptsReorder || (fraction > 0.26 && fraction < 0.74))
        }
        onEntered: drag => place(drag)
        onPositionChanged: drag => place(drag)
        onDropped: drop => {
            drop.acceptProposedAction()
            root.dropped(root.dropAfter, root.dropInto)
        }
    }

    component AppIcon: Item {
        id: icon
        required property var entry
        Image {
            id: glyph
            anchors.fill: parent
            source: icon.entry ? IrisAppMenuStore.icon(icon.entry) : ""
            sourceSize.width: Math.round(width)
            sourceSize.height: Math.round(height)
            fillMode: Image.PreserveAspectFit
            asynchronous: true
        }
        MaterialSymbol {
            anchors.centerIn: parent
            visible: glyph.status !== Image.Ready
            text: "apps"
            iconSize: Math.round(icon.width * 0.65)
            color: IrisStyle.textSecondary
        }
    }
}
