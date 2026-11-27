import QtQuick
import QtQuick.Controls
import qs.services
import qs.modules.iris.prism.core
import qs.modules.iris.prism.controls

Flow {
    id: root
    required property var sections
    required property string current
    signal picked(string title)

    spacing: PrismTheme.dp(6)

    Repeater {
        model: root.sections
        delegate: AbstractButton {
            id: chip
            required property var modelData
            readonly property bool selected: root.current === modelData.title
            text: Translation.tr(modelData.title)
            width: Math.min(root.width, implicitWidth)
            implicitWidth: caption.implicitWidth + PrismTheme.dp(24)
            implicitHeight: Math.max(PrismTheme.dp(32), caption.implicitHeight + PrismTheme.dp(10))
            hoverEnabled: true
            focusPolicy: Qt.StrongFocus
            Accessible.name: text
            Accessible.selected: selected
            onClicked: root.picked(modelData.title)

            background: Rectangle {
                radius: height / 2
                color: chip.selected ? PrismTheme.accentPlate : chip.down ? PrismTheme.fillPress
                    : chip.hovered ? PrismTheme.fillHover : PrismTheme.fill
                border.width: 1
                border.color: chip.visualFocus ? PrismTheme.accentInk : chip.selected ? PrismTheme.accentPlate : PrismTheme.line
                Behavior on color { ColorAnimation { duration: PrismTheme.ms(160) } }
            }
            contentItem: PrismText {
                id: caption
                text: chip.text
                font.pixelSize: PrismTheme.small
                font.weight: chip.selected ? Font.DemiBold : Font.Normal
                color: chip.selected ? PrismTheme.accentInk : PrismTheme.ink
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
            }
            leftPadding: PrismTheme.dp(12)
            rightPadding: PrismTheme.dp(12)
        }
    }
}
