// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

CheckBox {
    id: box
    Layout.fillWidth: true
    font.family: Appearance.fontUi
    font.pixelSize: Appearance.sp(13)
    Accessible.name: text
    hoverEnabled: true
    padding: Appearance.dp(6)
    spacing: Appearance.dp(8)
    implicitHeight: Math.max(Appearance.dp(34), implicitContentHeight + topPadding + bottomPadding)

    indicator: Rectangle {
        x: box.mirrored ? box.width - box.rightPadding - width : box.leftPadding
        y: (box.height - height) / 2
        implicitWidth: Appearance.dp(19)
        implicitHeight: implicitWidth
        radius: Math.min(width / 2, Appearance.radiusChip)
        color: box.checked ? Appearance.primary : Appearance.low
        border.width: box.checked ? 0 : 1
        border.color: Appearance.focus
        opacity: box.enabled ? 1 : .65
        Text {
            anchors.centerIn: parent
            visible: box.checked
            text: '✓'
            font.pixelSize: Appearance.sp(13)
            font.weight: Font.Bold
            color: Appearance.primaryInk
        }
    }
    contentItem: Text {
        leftPadding: box.mirrored ? 0 : box.indicator.width + box.spacing
        rightPadding: box.mirrored ? box.indicator.width + box.spacing : 0
        text: box.text
        textFormat: Text.PlainText
        font: box.font
        color: box.enabled ? Appearance.ink : Appearance.muted
        wrapMode: Text.Wrap
        verticalAlignment: Text.AlignVCenter
    }
    background: UiSurface {
        visible: box.visualFocus || box.hovered || box.down
        level: 'raised'
        radius: Appearance.radiusControl
        emphasized: box.down
        focusRing: box.visualFocus
        flat: true
    }
}
