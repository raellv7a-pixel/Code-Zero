pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Widgets
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style
import qs.ryokuPort.vitals
import qs.services
import "Presentation.js" as Presentation

ColumnLayout {
    id: root
    objectName: "notification-center"

    required property real availableHeight
    required property real plateRadius
    required property bool pageActive

    readonly property real d: IrisStyle.density
    readonly property int inset: Math.round(6 * root.d)
    readonly property int pad: Math.round(10 * root.d)
    readonly property real heightLimit: Math.min(root.availableHeight, Math.round(530 * root.d))
    readonly property int historyCount: Notifications.list.filter(notice => notice && !notice.isTransient).length
    readonly property string today: root.pageActive ? DateTime.clock.date.toDateString() : ""
    readonly property string policyLabel: Notifications.manualDndActive ? Translation.tr("Do not disturb")
        : Notifications.quietHoursActive ? Translation.tr("Quiet hours")
        : Notifications.gameModeSuppressionActive ? Translation.tr("Game mode") : ""
    readonly property bool replyActive: root.pageActive && (root.replyingTo?.canReply ?? false)
    property var replyingTo: null
    Connections {
        target: Notifications
        function onListChanged(): void {
            if (root.replyingTo && !Notifications.list.includes(root.replyingTo)) root.replyingTo = null
        }
    }
    property var expandedGroups: new Set()

    spacing: root.pad

    function syncHistoryView(): void {
        if (root.pageActive) Notifications.ensureInitialized()
        Notifications.setIslandHistoryVisible(root, root.pageActive)
    }

    Component.onCompleted: root.syncHistoryView()
    Component.onDestruction: Notifications.setIslandHistoryVisible(root, false)
    onPageActiveChanged: {
        root.syncHistoryView()
        if (!root.pageActive) {
            root.replyingTo = null
            scroll?.cancelFlick()
        }
    }
    onReplyActiveChanged: if (!root.replyActive && replyInput) replyInput.text = ""

    function toggleGroup(appName: string): void {
        const next = new Set(root.expandedGroups)
        if (!next.delete(appName)) next.add(appName)
        root.expandedGroups = next
    }

    function clearHistory(appName: var): void {
        // Clear only the receipts visible here, not transient bubbles owned by the popup surface.
        const ids = []
        let hasTransient = false
        for (const notice of Notifications.list) {
            if (!notice || (appName !== null && notice.appName !== appName)) continue
            if (notice.isTransient) hasTransient = true
            else ids.push(notice.notificationId)
        }
        if (ids.length === 0) return
        if (appName === null) root.expandedGroups = new Set()
        else if (root.expandedGroups.has(appName)) root.toggleGroup(appName)
        if (hasTransient) {
            for (const id of ids) Notifications.discardNotification(id)
        } else if (appName === null) {
            Notifications.discardAllNotifications()
        } else {
            Notifications.discardNotificationsForApp(appName)
        }
    }

    function timestamp(value: var): string {
        const time = Number(value)
        if (!Number.isFinite(time) || time <= 0) return ""
        const date = new Date(time)
        return Translation.locale.toString(date, date.toDateString() === root.today ? "hh:mm" : "MMM d")
    }

    function beginReply(notice: var): void {
        if (!notice?.canReply) return
        if (root.replyingTo !== notice) replyInput.text = ""
        root.replyingTo = notice
        Qt.callLater(() => {
            if (root.replyActive) replyInput.forceActiveFocus(Qt.MouseFocusReason)
        })
    }

    function sendReply(): void {
        const id = root.replyingTo?.notificationId
        if (root.replyActive && id !== undefined && Notifications.replyTo(id, replyInput.text))
            root.replyingTo = null
    }

    component HistoryTool: IrisIconButton {
        id: tool
        ToolTip.visible: tool.hovered && tool.Accessible.name.length > 0
        ToolTip.delay: 550
        ToolTip.text: tool.Accessible.name
    }

    RowLayout {
        id: header
        Layout.fillWidth: true
        Layout.leftMargin: root.inset
        Layout.rightMargin: root.inset
        spacing: root.inset

        VitalsHeader {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            title: Translation.tr("Notification Center")
            subtitle: {
                const count = root.historyCount === 1 ? Translation.tr("1 notification")
                    : Translation.tr("%1 notifications").arg(root.historyCount)
                return root.policyLabel.length > 0 ? count + " · " + root.policyLabel : count
            }
            glyph: Notifications.notificationPolicyActive ? "notifications_off" : "notifications"
            prominent: true
        }
        HistoryTool {
            objectName: "notification-center-dnd"
            materialIcon: Notifications.manualDndActive ? "notifications_off" : "notifications_active"
            selected: Notifications.manualDndActive
            Accessible.name: Translation.tr("Do not disturb")
            Accessible.checkable: true
            onClicked: Notifications.toggleSilent()
        }
        HistoryTool {
            objectName: "notification-center-clear-all"
            visible: root.historyCount > 0
            materialIcon: "clear_all"
            Accessible.name: Translation.tr("Clear all")
            onClicked: root.clearHistory(null)
        }
    }

    Flickable {
        id: scroll
        objectName: "notification-history-scroll"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        readonly property real capacity: Math.max(0, root.heightLimit - header.implicitHeight - root.spacing
            - (root.replyActive ? replyBar.implicitHeight + root.spacing : 0))
        Layout.preferredHeight: Math.min(contentHeight, scroll.capacity)
        Layout.maximumHeight: scroll.capacity
        contentWidth: width
        contentHeight: feed.implicitHeight
        clip: true
        interactive: root.pageActive && contentHeight > height + 1
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        ScrollBar.vertical: IrisScrollBar {}

        ColumnLayout {
            id: feed
            x: root.inset
            width: Math.max(0, scroll.width - 2 * root.inset)
            spacing: root.inset

            VitalsTile {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: root.historyCount === 0
                title: Translation.tr("You're all caught up.")
                plateRadius: root.plateRadius
                navigates: false

                ColumnLayout {
                    width: parent.width
                    height: implicitHeight
                    spacing: Math.round(4 * root.d)

                    MaterialSymbol {
                        Layout.topMargin: root.inset
                        Layout.alignment: Qt.AlignHCenter
                        text: "notifications_none"
                        color: IrisStyle.muted
                        iconSize: Math.round(24 * root.d)
                    }
                    IrisText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        role: IrisText.Name
                        text: Translation.tr("You're all caught up.")
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                    }
                    IrisText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.bottomMargin: root.inset
                        role: IrisText.Meta
                        text: Translation.tr("New notifications will appear here.")
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                    }
                }
            }

            Repeater {
                model: Notifications.appNameList
                HistoryGroup {
                    required property string modelData
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    appName: modelData
                }
            }
        }
    }

    // The reply field stays mounted while the shared history reorders under incoming notices.
    RowLayout {
        id: replyBar
        visible: root.replyActive
        Layout.fillWidth: true
        Layout.leftMargin: root.inset
        Layout.rightMargin: root.inset
        spacing: root.inset

        IrisField {
            id: replyInput
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            implicitHeight: Math.round(34 * root.d)
            font.pixelSize: IrisStyle.typeBody
            placeholderText: Translation.tr("Reply")
            Accessible.name: placeholderText
            onAccepted: root.sendReply()
            Keys.onEscapePressed: root.replyingTo = null
        }
        HistoryTool {
            materialIcon: "send"
            enabled: replyInput.text.trim().length > 0
            Accessible.name: Translation.tr("Send")
            onClicked: root.sendReply()
        }
        HistoryTool {
            materialIcon: "close"
            Accessible.name: Translation.tr("Cancel")
            onClicked: root.replyingTo = null
        }
    }

    component HistoryGroup: Item {
        id: group
        objectName: "notification-group"
        required property string appName
        readonly property string label: group.appName || Translation.tr("Unknown application")
        readonly property var receipts: (Notifications.groupsByAppName[group.appName]?.notifications ?? [])
            .filter(notice => notice && !notice.isTransient).reverse()
        readonly property var latest: group.receipts[0] ?? null
        readonly property int count: group.receipts.length
        readonly property bool expanded: group.count > 1 && root.expandedGroups.has(group.appName)
        readonly property int edge: Math.round(5 * root.d)
        visible: group.count > 0
        implicitHeight: contents.implicitHeight + 2 * group.edge

        IrisPlate {
            anchors.fill: parent
            radius: root.plateRadius
            color: IrisStyle.fillQuiet
        }
        ColumnLayout {
            id: contents
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: group.edge
            spacing: group.edge

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: group.edge
                Layout.rightMargin: group.edge
                spacing: root.inset

                IrisNotificationIcon {
                    size: Math.round(24 * root.d)
                    showImage: false
                    appName: group.appName
                    appIcon: Presentation.appIcon(String(group.latest?.appIcon ?? ""))
                    image: /^image:\/\/icon\/[\w.+-]+$/.test(String(group.latest?.image ?? "")) ? group.latest.image : ""
                    summary: String(group.latest?.summary ?? "")
                    critical: Presentation.critical(group.latest)
                }
                IrisText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    role: IrisText.Name
                    text: group.label
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                }
                Rectangle {
                    implicitHeight: countLabel.implicitHeight + group.edge
                    implicitWidth: Math.max(implicitHeight, countLabel.implicitWidth + 2 * group.edge)
                    radius: IrisStyle.capsule(height)
                    color: IrisStyle.fill
                    IrisText {
                        id: countLabel
                        anchors.centerIn: parent
                        role: IrisText.Group
                        text: String(group.count)
                        color: IrisStyle.subtext
                        font.family: IrisStyle.fontNumbers
                    }
                }
                HistoryTool {
                    objectName: "notification-group-toggle"
                    visible: group.count > 1
                    materialIcon: group.expanded ? "expand_less" : "expand_more"
                    Accessible.name: group.expanded ? Translation.tr("Show less") : Translation.tr("Show more")
                    Accessible.description: group.label
                    onClicked: root.toggleGroup(group.appName)
                }
                HistoryTool {
                    objectName: "notification-group-clear"
                    visible: group.count > 1
                    materialIcon: "clear_all"
                    Accessible.name: Translation.tr("Clear %1").arg(group.label)
                    onClicked: root.clearHistory(group.appName)
                }
            }

            Repeater {
                model: group.expanded ? group.count : Math.min(group.count, 1)
                HistoryCard {
                    required property int index
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    notification: group.receipts[index] ?? null
                }
            }
        }
    }

    component HistoryAction: IrisButton {
        id: actionButton
        required property string label
        implicitWidth: Math.ceil(actionText.implicitWidth + 2 * root.pad)
        implicitHeight: Math.max(Math.round(28 * root.d), actionText.implicitHeight + root.inset)
        Accessible.name: actionButton.label
        IrisText {
            id: actionText
            width: Math.max(0, parent.width - 2 * root.inset)
            anchors.centerIn: parent
            role: IrisText.Meta
            color: actionButton.foreground
            text: actionButton.label
            textFormat: Text.PlainText
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }
    }

    component HistoryCard: Item {
        id: card
        objectName: "notification-receipt"
        required property var notification
        readonly property string imageSource: Presentation.avatar(card.notification)
        readonly property string summary: String(card.notification?.summary ?? "").trim()
        readonly property string bodyText: Presentation.plainBody(card.notification?.body)
        readonly property real corner: IrisStyle.concentric(root.plateRadius, Math.round(5 * root.d), IrisStyle.radiusSmall)
        readonly property int avatarSize: Math.round(42 * root.d)
        readonly property var actions: card.notification?.actions ?? []
        readonly property bool canReply: card.notification?.canReply ?? false
        implicitHeight: receipt.implicitHeight + 2 * root.inset

        IrisPlate {
            anchors.fill: parent
            radius: card.corner
            color: IrisStyle.fill
        }
        RowLayout {
            id: receipt
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: root.inset
            spacing: root.inset

            Loader {
                id: thumbnail
                active: card.imageSource.length > 0
                visible: item?.ready ?? false
                Layout.alignment: Qt.AlignTop
                Layout.preferredWidth: card.avatarSize
                Layout.preferredHeight: Layout.preferredWidth
                sourceComponent: ClippingRectangle {
                    readonly property bool ready: avatar.status === Image.Ready
                    radius: IrisStyle.iconRadius(width)
                    color: IrisStyle.fillQuiet
                    IrisImage {
                        id: avatar
                        anchors.fill: parent
                        source: card.imageSource
                        decodeWidth: card.avatarSize
                        decodeHeight: card.avatarSize
                        cache: false
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignTop
                Layout.leftMargin: thumbnail.visible ? 0 : Math.round(3 * root.d)
                Layout.topMargin: Math.round(2 * root.d)
                spacing: Math.round(3 * root.d)

                IrisText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: text.length > 0
                    role: IrisText.Meta
                    text: root.timestamp(card.notification?.time)
                    font.family: IrisStyle.fontNumbers
                    color: IrisStyle.textTertiary
                }
                IrisText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: text.length > 0
                    role: IrisText.Name
                    text: card.summary
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
                IrisText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: text.length > 0
                    role: IrisText.Meta
                    text: card.bodyText
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                }
                Flow {
                    id: actionFlow
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.topMargin: root.inset
                    visible: card.actions.length > 0 || card.canReply
                    spacing: Math.round(4 * root.d)
                    Repeater {
                        model: card.actions
                        HistoryAction {
                            required property var modelData
                            readonly property string identifier: String(modelData.identifier ?? "")
                            width: Math.min(actionFlow.width, implicitWidth)
                            label: String(modelData.text ?? "") || (identifier === "default" ? Translation.tr("Open") : identifier)
                            onClicked: if (card.notification) Notifications.attemptInvokeAction(card.notification.notificationId, identifier)
                        }
                    }
                    HistoryAction {
                        visible: card.canReply
                        width: Math.min(actionFlow.width, implicitWidth)
                        label: Translation.tr("Reply")
                        onClicked: root.beginReply(card.notification)
                    }
                }
            }

            HistoryTool {
                objectName: "notification-dismiss"
                Layout.alignment: Qt.AlignTop
                materialIcon: "close"
                Accessible.name: Translation.tr("Dismiss notification")
                onClicked: if (card.notification) Notifications.discardNotification(card.notification.notificationId)
            }
        }
    }
}
