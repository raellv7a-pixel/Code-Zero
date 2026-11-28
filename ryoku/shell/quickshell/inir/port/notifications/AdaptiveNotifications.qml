pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.modules.common
import qs.services
import qs.ryokuPort
import qs.modules.iris.components
import qs.modules.iris.frame
import qs.modules.iris.style
import "Presentation.js" as Presentation

Item {
    id: root

    required property bool enabledHere
    required property bool inHistory
    required property bool expanded
    required property string edge
    required property string design
    required property var islandShapes
    required property var indicatorOrigin
    required property var islandGeometry
    readonly property real d: IrisStyle.density
    readonly property var options: Config.options?.iris?.notifications ?? ({})
    readonly property bool previews: options.preview ?? true
    readonly property bool canPresent: root.enabledHere && !root.inHistory && !Notifications.popupInhibited
    readonly property var popups: root.canPresent ? Notifications.popupList : []
    readonly property var anchor: {
        if (!root.enabledHere) return null
        const s = root.islandShapes
        const page = s.find(body => body.id === "islandPage" && body.width > 36 * d && body.height > 15 * d)
        const resting = s.find(body => body.id === "islandnotch") ?? s.find(body => body.id === "islandheart")
            ?? s.find(body => body.id === "island")
        return page ?? resting ?? null
    }
    // A screen-spanning strip keeps its lanes. Only the section under the
    // notification extends into the output when no separate heart exists.
    readonly property bool spanningStrip: root.anchor?.id === "island"
        && (root.vertical ? root.anchor.height >= root.height * 0.75
            : (root.islandGeometry?.fullWidth ?? false) && root.anchor.width >= root.width * 0.75)
    readonly property bool vertical: edge === "left" || edge === "right"
    readonly property real safeX: IrisFrame.band + Math.round(12 * d)
    readonly property real safeY: IrisFrame.band + Math.round(12 * d)
    readonly property real maxWidth: Math.min(Math.round(Math.max(340, Math.min(560, options.width ?? 380)) * d), width - 2 * safeX)
    readonly property real minHeight: Math.round(74 * d)
    readonly property real desiredHeight: Math.max(root.minHeight, Math.min(Math.round(218 * d), body.implicitHeight + 2 * body.pad))
    readonly property real overlap: Math.round(12 * d)
    function clamp(value: real, lo: real, hi: real): real { return Math.max(lo, Math.min(hi, value)) }
    readonly property var fit: {
        const a = root.anchor
        if (!a || root.maxWidth < 220 * d) return null
        const roomR = width - safeX - (a.x + a.width) + overlap
        const roomL = a.x - safeX + overlap
        const roomT = a.y - safeY + overlap
        const roomB = height - safeY - (a.y + a.height) + overlap
        const preferred = root.vertical ? (root.edge === "left" ? "right" : "left")
            : (root.edge === "top" ? "below" : "above")
        const other = root.vertical ? (roomB >= roomT ? "below" : "above") : (roomR >= roomL ? "right" : "left")
        for (const side of [preferred, other]) {
            const lateral = side === "left" || side === "right"
            const w = lateral ? Math.min(root.maxWidth, side === "right" ? roomR : roomL) : root.maxWidth
            const room = lateral ? height - 2 * safeY : side === "below" ? roomB : roomT
            if (w >= 220 * d && room >= root.minHeight) return {side, w, room, lateral}
        }
        return null
    }
    readonly property var destination: {
        const a = root.anchor, f = root.fit
        if (!a || !f) return null
        const source = !root.expanded && root.spanningStrip ? root.indicatorOrigin : null
        const centreX = source ? source.x + source.width / 2 : a.x + a.width / 2
        const centreY = source ? source.y + source.height / 2 : a.y + a.height / 2
        const h = Math.min(f.room, cardHeight.value)
        const x = f.lateral ? (f.side === "right" ? a.x + a.width - overlap : a.x + overlap - f.w)
            : clamp(centreX - f.w / 2, safeX, width - safeX - f.w)
        const y = f.lateral ? clamp(centreY - h / 2, safeY, height - safeY - h)
            : (f.side === "below" ? a.y + a.height - overlap : a.y + overlap - h)
        return {x: Math.round(x), y: Math.round(y), w: f.w, h, side: f.side}
    }

    property int currentId: -1
    property var card: null
    readonly property bool privateCard: !!root.card && IrisStreamer.privateKey(root.card.streamerKey)
    onPrivateCardChanged: if (privateCard) {
        // A receding card still owns a snapshot; do not animate private content.
        root.open = false
        root.hold(-1)
        root.currentId = -1
        root.card = null
        light.stop()
        bloom.jump()
        Qt.callLater(root.reconcile)
    }
    property bool open: false
    readonly property real progress: Math.min(1, bloom.value)
    readonly property bool interactive: root.open && root.progress >= 0.9
    property int pausedId: -1
    property bool replyActive: false
    onPreviewsChanged: if (!root.previews) root.replyActive = false
    onReplyActiveChanged: {
        if (!root.replyActive) replyInput.text = ""
        root.hold(root.open && (hover.hovered || root.replyActive) ? root.currentId : -1)
    }
    function reply(): void {
        if (!root.replyActive || !Notifications.replyTo(root.currentId, replyInput.text)) return
        Notifications.markIslandSeen(root.currentId)
        root.withdraw()
    }
    function hold(id: int): void {
        if (root.pausedId === id) return
        if (root.pausedId >= 0) Notifications.setIslandPopupPaused(root.pausedId, false)
        root.pausedId = id
        if (id >= 0) Notifications.setIslandPopupPaused(id, true)
    }
    function updateCard(n: var): void {
        const entry = String(n.desktopEntry ?? "")
        root.card = { streamerKey: n.streamerKey, name: String(n.appName ?? ""),
            icon: Presentation.appIcon(String(n.appIcon || (entry ? DesktopEntries.byId(entry)?.icon : "") || "")),
            summary: String(n.summary ?? ""), message: Presentation.plainBody(n.body),
            image: Presentation.avatar(n), time: Number(n.time ?? 0), canReply: Boolean(n.canReply),
            actions: Array.from(n.actions ?? []).map(action => ({ identifier: action.identifier, text: action.text })),
            critical: Presentation.critical(n) }
        if (!root.card.canReply) root.replyActive = false
    }
    onOpenChanged: if (!root.open) root.replyActive = false
    function reconcile(): void {
        if (!(root.canPresent && root.destination)) {
            root.open = false
            root.hold(-1)
            if (!root.enabledHere) bloom.jump()
            return
        }
        const current = root.popups.find(n => n.notificationId === root.currentId)
        // Newest critical preempts a normal preview; the live normal one otherwise
        // stays in place while the service collects the rest in history.
        let critical = null
        for (let i = root.popups.length - 1; i >= 0 && !critical; --i)
            if (Presentation.critical(root.popups[i])) critical = root.popups[i]
        if (root.open && current && (root.card?.critical || !critical)) {
            root.updateCard(current)
            return
        }
        const candidate = critical ?? root.popups[root.popups.length - 1]
        if (!candidate || (!current && root.open && !critical)) {
            root.open = false
            root.hold(-1)
            return
        }
        if (!root.open && root.progress > 0.035) return
        root.replyActive = false
        root.hold(-1)
        root.currentId = candidate.notificationId
        root.updateCard(candidate)
        root.open = true
        if ((root.options.arrivalGlow ?? true) && IrisStyle.duration(220) > 0) light.restart()
    }
    onPopupsChanged: reconcile()
    onCanPresentChanged: reconcile()
    onDestinationChanged: if (!root.destination || !root.open && root.progress <= 0.035) reconcile()
    onProgressChanged: if (progress <= 0.035 && !root.open) Qt.callLater(root.finish)
    function finish(): void {
        if (root.open || root.progress > 0.035) return
        root.currentId = -1
        root.card = null
        root.reconcile()
    }
    Component.onDestruction: root.hold(-1)
    IrisSpring { id: bloom; surface: "notifications"; to: root.open ? 1 : 0; minimum: 0; epsilon: 0.003 }
    IrisSpring {
        id: cardHeight
        surface: "notifications"; intent: "move"; minimum: 0; epsilon: 0.5
        animate: root.progress > 0.7
        to: root.desiredHeight
    }

    // Content travels from and back to the indicator, inside the morphing surface.
    readonly property var animated: {
        const a = root.anchor, t = root.destination
        if (!a || !t || !root.card || root.progress <= 0.008 || !root.enabledHere) return null
        const p = root.progress
        const size = Math.round(26 * d)
        const source = root.expanded ? null : root.indicatorOrigin
        const sx = root.clamp(source ? source.x : t.x + (t.w - size) / 2, a.x + 3, Math.max(a.x + 3, a.x + a.width - size - 3))
        const sy = root.clamp(source ? source.y : t.y + (t.h - size) / 2, a.y + 3, Math.max(a.y + 3, a.y + a.height - size - 3))
        return {x: Math.round(sx + (t.x - sx) * p), y: Math.round(sy + (t.y - sy) * p),
            width: Math.round(size + (t.w - size) * p), height: Math.round(size + (t.h - size) * p)}
    }
    readonly property var hitRect: {
        if (!root.interactive || !root.animated) return null
        const a = root.animated, side = root.destination.side, pad = Math.max(0, root.overlap - Math.round(3 * d))
        return {x: a.x + (side === "right" ? pad : 0), y: a.y + (side === "below" ? pad : 0),
            width: a.width - (side === "right" || side === "left" ? pad : 0),
            height: a.height - (side === "below" || side === "above" ? pad : 0)}
    }
    readonly property var contour: {
        const a = root.anchor, slot = root.animated, target = root.destination
        if (!slot || !a || !target) return null

        if (root.spanningStrip) {
            // Grow from a flat join inside the strip, never from a rounded
            // capsule beyond its edge. The strip's other lanes stay put.
            const side = target.side
            const left = side === "right" ? a.x + a.width - root.overlap : slot.x
            const right = side === "left" ? a.x + root.overlap : slot.x + slot.width
            const top = side === "below" ? a.y + a.height - root.overlap : slot.y
            const bottom = side === "above" ? a.y + root.overlap : slot.y + slot.height
            if (right <= left || bottom <= top) return null
            const radius = Math.max(a.radius ?? 0, IrisStyle.radius) * root.progress
            return {x: left, y: top, width: right - left, height: bottom - top,
                corners: {tl: side === "below" || side === "right" ? 0 : radius,
                    tr: side === "below" || side === "left" ? 0 : radius,
                    bl: side === "above" || side === "right" ? 0 : radius,
                    br: side === "above" || side === "left" ? 0 : radius},
                id: "islandNotificationFootprint", paints: true, joins: a.id,
                fuse: IrisStyle.fuseEdge * root.progress, glass: a.glass}
        }

        // Transform the original chassis (or open page), not a second SDF
        // body. Its corners, material, and existing welds travel with it.
        const p = root.progress
        const l = a.x, r = l + a.width, t = a.y, b = t + a.height
        const x = l + Math.min(0, target.x - l) * p
        const y = t + Math.min(0, target.y - t) * p
        const right = r + Math.max(0, target.x + target.w - r) * p
        const bottom = b + Math.max(0, target.y + target.h - b) * p
        return Object.assign({}, a, {x, y, width: right - x, height: bottom - y})
    }

    function withdraw(): void { if (root.open) Notifications.timeoutNotification(root.currentId) }
    function activate(action: string): void {
        if (!root.open) return
        const id = root.currentId
        Notifications.markIslandSeen(id)
        Notifications.attemptInvokeAction(id, action)
        Notifications.timeoutNotification(id)
    }

    Item {
        id: plate
        visible: root.animated !== null
        x: root.animated?.x ?? 0
        y: root.animated?.y ?? 0
        width: root.animated?.width ?? 0
        height: root.animated?.height ?? 0
        clip: true
        HoverHandler {
            id: hover
            enabled: root.interactive
            onHoveredChanged: root.hold(hovered || root.replyActive ? root.currentId : -1)
        }
        TapHandler {
            enabled: root.interactive && root.previews && !root.replyActive
                && (root.card?.actions ?? []).some(action => action.identifier === "default")
            gesturePolicy: TapHandler.ReleaseWithinBounds
            onTapped: root.activate("default")
        }
        Rectangle {
            z: 2
            width: Math.round((root.design === "glyph" ? 29 : 15) * root.d)
            height: Math.max(2, Math.round((root.design === "glyph" ? 3 : 2) * root.d))
            anchors.horizontalCenter: parent.horizontalCenter
            y: (root.destination?.side === "above") ? parent.height - 2 * height : height
            radius: height / 2
            color: root.card?.critical ? IrisStyle.danger : root.design === "glyph" ? IrisStyle.signalInk : IrisStyle.accent
            opacity: 0
            visible: opacity > 0 && (root.options.arrivalGlow ?? true) && root.progress > 0.4
            SequentialAnimation on opacity {
                id: light
                running: false
                NumberAnimation { to: 0.86; duration: IrisStyle.duration(220); easing.type: Easing.OutQuad }
                NumberAnimation { to: 0; duration: IrisStyle.duration(570); easing.type: Easing.OutCubic }
            }
        }
        IrisNotificationIcon {
            width: size; height: size
            size: Math.round((20 + 17 * root.progress) * root.d)
            x: (plate.width - width) * (1 - root.progress) / 2 + Math.round(15 * root.d) * root.progress
            y: (plate.height - height) * (1 - root.progress) / 2 + Math.round(14 * root.d) * root.progress
            appName: root.card?.name ?? ""; appIcon: root.card?.icon ?? ""
            image: root.previews ? root.card?.image ?? "" : ""
            summary: root.previews ? root.card?.summary ?? "" : ""
            critical: root.card?.critical ?? false
            opacity: IrisStyle.ramp(root.progress, 0.08, 0.38)
        }
        ColumnLayout {
            id: body
            readonly property real pad: Math.round(13 * root.d)
            x: Math.round(65 * root.d)
            y: pad
            width: Math.max(0, (root.fit?.w ?? root.maxWidth) - x - pad)
            spacing: Math.round(4 * root.d)
            opacity: IrisStyle.ramp(root.progress, 0.4, 0.54)
            visible: opacity > 0 || !!root.card
            enabled: root.interactive
            RowLayout {
                Layout.fillWidth: true
                spacing: Math.round(6 * root.d)
                IrisText {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    text: root.card?.name || Translation.tr("Notifications")
                    textFormat: Text.PlainText; elide: Text.ElideRight; role: IrisText.Meta
                    color: root.card?.critical ? IrisStyle.danger : IrisStyle.textSecondary
                }
                IrisText {
                    text: root.card?.time ? Qt.formatTime(new Date(root.card.time), Qt.locale().timeFormat(Locale.ShortFormat)) : ""
                    role: IrisText.Meta; color: IrisStyle.textTertiary
                    visible: text.length > 0
                }
                IrisIconButton {
                    materialIcon: "close"
                    iconSize: Math.round(16 * root.d)
                    Accessible.name: Translation.tr("Hide notification preview")
                    onClicked: root.withdraw()
                }
            }
            IrisText {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: root.previews ? root.card?.summary || Translation.tr("New notification") : Translation.tr("New notification")
                textFormat: Text.PlainText; elide: Text.ElideRight
                font.weight: IrisStyle.weight(Font.DemiBold)
            }
            IrisText {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: root.previews ? root.card?.message ?? "" : ""
                textFormat: Text.PlainText; wrapMode: Text.Wrap; maximumLineCount: 3; elide: Text.ElideRight
                visible: text.length > 0
                role: IrisText.Meta; color: IrisStyle.textSecondary
            }
            Flickable {
                id: actionLane
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? actions.implicitHeight : 0
                visible: root.previews && !root.replyActive
                    && ((root.card?.canReply ?? false) || (root.card?.actions.length ?? 0) > 0)
                contentWidth: actions.implicitWidth
                contentHeight: height
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                Row {
                    id: actions
                    spacing: Math.round(6 * root.d)
                    IrisButton {
                        visible: root.card?.canReply ?? false
                        text: Translation.tr("Reply")
                        implicitHeight: Math.round(28 * root.d)
                        buttonRadius: height / 2
                        onClicked: {
                            root.replyActive = true
                            Qt.callLater(() => {
                                if (root.replyActive) replyInput.forceActiveFocus(Qt.MouseFocusReason)
                            })
                        }
                    }
                    Repeater {
                        model: root.previews ? root.card?.actions ?? [] : []
                        IrisButton {
                            required property var modelData
                            text: modelData.identifier === "default" ? Translation.tr("Open") : String(modelData.text ?? "")
                            implicitHeight: Math.round(28 * root.d)
                            buttonRadius: height / 2
                            buttonRadiusPressed: buttonRadius
                            onClicked: root.activate(modelData.identifier)
                        }
                    }
                }
            }
            RowLayout {
                visible: root.replyActive
                Layout.fillWidth: true
                IrisField {
                    id: replyInput
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: Math.round(30 * root.d)
                    placeholderText: Translation.tr("Reply")
                    Accessible.name: placeholderText
                    onAccepted: root.reply()
                    Keys.onEscapePressed: root.replyActive = false
                }
                IrisIconButton {
                    materialIcon: "send"
                    Accessible.name: Translation.tr("Send")
                    enabled: replyInput.text.trim().length > 0
                    onClicked: root.reply()
                }
                IrisIconButton {
                    materialIcon: "close"
                    Accessible.name: Translation.tr("Cancel")
                    onClicked: root.replyActive = false
                }
            }
        }
    }
}
