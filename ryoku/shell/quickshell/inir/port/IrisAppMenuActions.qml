pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style
import qs.services

FocusScope {
    id: root

    readonly property bool opened: mode.length > 0
    property string mode: ""
    property string heading: ""
    property string message: ""
    property string acceptLabel: ""
    property point location: Qt.point(0, 0)
    property var choices: []
    property var perform: null
    signal closed()

    readonly property real d: IrisStyle.density
    readonly property real inset: Math.round(8 * d)
    readonly property real step: Math.round(35 * d)

    visible: opened
    enabled: opened
    Accessible.role: Accessible.Dialog
    Accessible.name: heading

    function showChoices(title: string, actions: var, at: point): void {
        root.heading = title
        root.message = ""
        root.choices = actions
        root.location = at
        root.mode = "choices"
        choicesView.currentIndex = actions.findIndex(action => action.enabled !== false)
        choicesView.positionViewAtBeginning()
        choicesView.forceActiveFocus(Qt.PopupFocusReason)
    }

    function ask(title: string, description: string, initial: string, label: string, withInput: bool, action: var): void {
        root.heading = title
        root.message = description
        root.acceptLabel = label
        root.perform = action
        root.mode = withInput ? "name" : "confirm"
        if (withInput) {
            nameField.text = initial
            nameField.forceActiveFocus(Qt.PopupFocusReason)
            nameField.selectAll()
        } else cancel.forceActiveFocus(Qt.PopupFocusReason)
    }

    function close(): bool {
        if (!root.opened) return false
        root.mode = ""
        root.choices = []
        root.perform = null
        root.closed()
        return true
    }

    function activate(index: int): void {
        const choice = root.choices[index]
        if (!choice || choice.enabled === false) return
        if (!choice.submenu) root.close()
        choice.run()
    }

    function accept(): void {
        if (!confirm.enabled || !root.perform) return
        const action = root.perform
        const nextName = root.mode === "name" ? nameField.text.trim() : ""
        root.close()
        action(nextName)
    }

    function nextChoice(direction: int): void {
        for (let step = 1; step <= root.choices.length; ++step) {
            const index = (choicesView.currentIndex + root.choices.length + direction * step) % root.choices.length
            if (root.choices[index]?.enabled !== false) {
                choicesView.currentIndex = index
                choicesView.positionViewAtIndex(index, ListView.Contain)
                return
            }
        }
    }

    function jumpChoice(index: int, direction: int): void {
        for (let i = index; i >= 0 && i < root.choices.length; i += direction) {
            if (root.choices[i].enabled === false) continue
            choicesView.currentIndex = i
            choicesView.positionViewAtIndex(i, ListView.Contain)
            return
        }
    }

    Keys.onEscapePressed: event => event.accepted = root.close()

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: root.close()
        onWheel: wheel => wheel.accepted = true
    }
    Rectangle {
        anchors.fill: parent
        color: IrisStyle.scrim
        opacity: 0.24
        visible: root.mode !== "choices"
    }
    IrisMorphSurface {
        id: surface
        open: root.opened
        settles: true
        glass: false
        motionSurface: "menus"
        color: IrisStyle.surfaceHighestOpaque
        radius: IrisStyle.radiusCard
        width: Math.min(root.width - root.inset * 2, Math.round((root.mode === "choices" ? 252 : 326) * root.d))
        height: body.implicitHeight + 2 * root.inset
        x: root.mode === "choices" ? Math.round(Math.max(root.inset, Math.min(root.width - width - root.inset, root.location.x)))
            : Math.round((root.width - width) / 2)
        y: root.mode === "choices" ? Math.round(Math.max(root.inset, Math.min(root.height - height - root.inset, root.location.y)))
            : Math.round((root.height - height) / 2)

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
        }
        ColumnLayout {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: root.inset
            spacing: root.inset

            IrisText {
                Layout.fillWidth: true
                Layout.margins: Math.round(5 * root.d)
                role: root.mode === "choices" ? IrisText.Name : IrisText.Title
                text: root.heading
                textFormat: Text.PlainText
                elide: Text.ElideRight
            }
            ListView {
                id: choicesView
                visible: root.mode === "choices"
                Layout.fillWidth: true
                Layout.preferredHeight: Math.max(0, Math.min(root.choices.length * root.step, root.height - 64 * root.d))
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                keyNavigationEnabled: false
                model: root.choices
                ScrollBar.vertical: StyledScrollBar {}
                Keys.onUpPressed: root.nextChoice(-1)
                Keys.onDownPressed: root.nextChoice(1)
                Keys.onPressed: event => {
                    const step = Math.max(1, Math.floor(height / root.step))
                    if (event.key === Qt.Key_Home) root.jumpChoice(0, 1)
                    else if (event.key === Qt.Key_End) root.jumpChoice(count - 1, -1)
                    else if (event.key === Qt.Key_PageUp) root.jumpChoice(Math.max(0, currentIndex - step), 1)
                    else if (event.key === Qt.Key_PageDown) root.jumpChoice(Math.min(count - 1, currentIndex + step), -1)
                    else return
                    event.accepted = true
                }
                Keys.onTabPressed: root.nextChoice(1)
                Keys.onBacktabPressed: root.nextChoice(-1)
                Keys.onReturnPressed: root.activate(currentIndex)
                Keys.onEnterPressed: root.activate(currentIndex)
                Keys.onSpacePressed: root.activate(currentIndex)

                delegate: IrisButton {
                    id: option
                    required property var modelData
                    required property int index
                    width: choicesView.width - 6 * root.d
                    height: root.step
                    quiet: true
                    focusPolicy: Qt.NoFocus
                    selected: choicesView.activeFocus && choicesView.currentIndex === index
                    enabled: modelData.enabled !== false
                    danger: modelData.danger === true
                    Accessible.role: Accessible.MenuItem
                    Accessible.name: modelData.label
                    onClicked: root.activate(index)
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8 * root.d
                        anchors.rightMargin: 8 * root.d
                        spacing: 9 * root.d
                        MaterialSymbol {
                            text: option.modelData.icon
                            iconSize: Math.round(17 * root.d)
                            color: option.foreground
                        }
                        IrisText {
                            Layout.fillWidth: true
                            role: IrisText.Meta
                            text: option.modelData.label
                            textFormat: Text.PlainText
                            color: option.foreground
                            elide: Text.ElideRight
                        }
                        MaterialSymbol {
                            visible: option.modelData.submenu === true
                            text: "chevron_right"
                            iconSize: Math.round(15 * root.d)
                            color: option.foreground
                        }
                    }
                }
            }
            IrisText {
                visible: root.message.length > 0
                Layout.fillWidth: true
                Layout.leftMargin: Math.round(5 * root.d)
                Layout.rightMargin: Layout.leftMargin
                text: root.message
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                role: IrisText.Meta
            }
            TextField {
                id: nameField
                visible: root.mode === "name"
                Layout.fillWidth: true
                Layout.preferredHeight: 38 * root.d
                leftPadding: 10 * root.d
                rightPadding: 10 * root.d
                color: IrisStyle.text
                selectionColor: IrisStyle.selectionFill
                selectedTextColor: IrisStyle.selectionLabel
                font.family: IrisStyle.fontMain
                font.pixelSize: IrisStyle.typeBody
                placeholderText: Translation.tr("Folder name")
                placeholderTextColor: IrisStyle.muted
                Accessible.name: placeholderText
                maximumLength: 80
                background: Rectangle {
                    radius: IrisStyle.radiusSmall
                    color: IrisStyle.fill
                    border.width: 1
                    border.color: nameField.activeFocus ? IrisStyle.accent : IrisStyle.hairline
                }
                onAccepted: root.accept()
                KeyNavigation.tab: cancel
                KeyNavigation.backtab: confirm.enabled ? confirm : cancel
            }
            RowLayout {
                visible: root.mode !== "choices"
                Layout.alignment: Qt.AlignRight
                IrisButton {
                    id: cancel
                    text: Translation.tr("Cancel")
                    onClicked: root.close()
                    Keys.onReturnPressed: click()
                    Keys.onEnterPressed: click()
                    KeyNavigation.tab: confirm.enabled ? confirm : nameField
                    KeyNavigation.backtab: nameField.visible ? nameField : confirm
                }
                IrisButton {
                    id: confirm
                    text: root.acceptLabel
                    emphasized: true
                    danger: root.mode === "confirm"
                    enabled: root.mode === "confirm" || nameField.text.trim().length > 0
                    onClicked: root.accept()
                    Keys.onReturnPressed: click()
                    Keys.onEnterPressed: click()
                    KeyNavigation.tab: nameField.visible ? nameField : cancel
                    KeyNavigation.backtab: cancel
                }
            }
        }
    }
}
