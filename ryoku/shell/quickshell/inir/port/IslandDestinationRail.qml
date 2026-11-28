pragma ComponentBehavior: Bound

import QtQuick
import qs.services
import qs.modules.iris.components
import qs.modules.iris.style

Item {
    id: root

    required property var destinations
    required property bool mirrored
    required property int currentIndex
    signal activated(string page)

    readonly property real d: IrisStyle.density
    readonly property int step: Math.round(34 * d)
    readonly property int inset: Math.round(7 * d)
    readonly property int overlap: Math.round(19 * d)
    readonly property int optionalStart: destinations.findIndex(destination => destination.optional === true)
    readonly property int breakSpace: optionalStart > 0 ? Math.round(11 * d) : 0
    function slotY(index: real): real {
        return inset + index * step + breakSpace * Math.max(0, Math.min(1, index - optionalStart + 1))
    }
    property int hinted: -1
    implicitWidth: step + inset + overlap
    implicitHeight: destinations.length * step + 2 * inset + breakSpace
    onEnabledChanged: if (!enabled) hinted = -1
    Rectangle {
        y: root.slotY(selection.value) + (root.step - height) / 2
        width: Math.round(29 * root.d)
        height: width
        radius: width / 2
        color: IrisStyle.selectionFill
        anchors.horizontalCenter: parent.horizontalCenter
        IrisSpring {
            id: selection
            surface: "island"
            intent: "move"
            to: root.currentIndex
            minimum: 0
            animate: root.enabled
            epsilon: 0.004
        }
    }

    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.inset + root.optionalStart * root.step + Math.round((root.breakSpace - height) / 2)
        width: Math.round(17 * root.d)
        height: 1
        color: IrisStyle.textTertiary
        opacity: 0.38
        visible: root.breakSpace > 0
    }

    Item {
        anchors.fill: parent
        Repeater {
            id: buttons
            model: root.destinations
            delegate: IrisButton {
                id: destination
                required property int index
                required property var modelData
                readonly property bool current: index === root.currentIndex
                readonly property string title: Translation.tr(modelData.label)
                anchors.horizontalCenter: parent.horizontalCenter
                y: root.slotY(index)
                width: root.step
                height: root.step
                focusPolicy: Qt.StrongFocus
                quiet: true
                buttonRadius: width / 2
                buttonRadiusPressed: buttonRadius
                colBackgroundHover: current ? "transparent" : IrisStyle.fillHover
                Accessible.role: Accessible.PageTab
                Accessible.name: title
                Accessible.selectable: true
                Accessible.selected: current
                onClicked: {
                    if (!activeFocus) forceActiveFocus(Qt.MouseFocusReason)
                    root.activated(modelData.page)
                }
                onButtonHoveredChanged: {
                    if (buttonHovered) root.hinted = index
                    else if (root.hinted === index) root.hinted = -1
                }
                Keys.onReturnPressed: click()
                Keys.onEnterPressed: click()
                Keys.onUpPressed: buttons.itemAt((index + buttons.count - 1) % buttons.count)?.forceActiveFocus(Qt.TabFocusReason)
                Keys.onDownPressed: buttons.itemAt((index + 1) % buttons.count)?.forceActiveFocus(Qt.TabFocusReason)

                Glyph {
                    anchors.centerIn: parent
                    text: destination.modelData.glyph
                    iconSize: Math.round(18 * root.d)
                    fill: destination.current ? 1 : 0
                    color: destination.current ? IrisStyle.selectionLabel
                        : destination.buttonHovered || destination.visualFocus ? IrisStyle.text : IrisStyle.textSecondary
                    Behavior on color { ColorAnimation { duration: IrisStyle.duration(150) } }
                }
            }
        }
    }

    Timer {
        id: hintDelay
        interval: 430
        onTriggered: hint.shown = true
    }
    onHintedChanged: {
        hint.shown = false
        if (hinted >= 0) {
            hint.label = buttons.itemAt(hinted)?.title ?? ""
            hint.slot = hinted
            hintDelay.restart()
        } else hintDelay.stop()
    }
    Rectangle {
        id: hint
        property bool shown: false
        property string label: ""
        property int slot: 0
        z: 2
        x: root.mirrored ? root.width + root.inset : -width - root.inset
        y: root.slotY(slot) + (root.step - height) / 2
        width: hintText.implicitWidth + 2 * Math.round(10 * root.d)
        height: hintText.implicitHeight + 2 * Math.round(5 * root.d)
        radius: IrisStyle.capsule(height)
        color: IrisStyle.surfaceHighestOpaque
        opacity: shown && root.enabled ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: IrisStyle.duration(125); easing.type: IrisStyle.feedbackEasing } }
        IrisText {
            id: hintText
            anchors.centerIn: parent
            text: hint.label
            role: IrisText.Label
        }
    }
}
