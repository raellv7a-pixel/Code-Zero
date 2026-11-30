// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls.Basic

Button {
    id: control
    property bool primary: false
    property bool selected: false
    property bool destructive: false
    property bool quiet: false
    property bool pill: false
    property bool rail: false
    property string symbol: ''
    property string description: ''
    readonly property color fill: primary ? Appearance.primary : destructive ? Appearance.error
        : down ? Appearance.pressed : selected ? Appearance.mix(Appearance.low, Appearance.primary, .18)
        : hovered ? Appearance.hover : quiet ? 'transparent' : Appearance.low
    readonly property color textInk: primary ? Appearance.primaryInk : destructive ? Appearance.errorInk
        : fill.a === 0 ? Appearance.ink : Appearance.textOn(fill, Appearance.ink)
    font.family: Appearance.fontUi
    font.pixelSize: Appearance.sp(13)
    font.weight: primary || selected ? Font.DemiBold : Font.Medium
    leftPadding: Appearance.dp(12)
    rightPadding: leftPadding
    topPadding: Appearance.dp(7)
    bottomPadding: topPadding
    implicitHeight: Math.max(Appearance.dp(36), implicitContentHeight + topPadding + bottomPadding)
    hoverEnabled: true
    opacity: enabled ? 1 : .6
    Accessible.name: description || text
    Accessible.description: description && text !== description ? text : ''
    ToolTip.visible: hovered && description !== ''
    ToolTip.text: description
    ToolTip.delay: 430
    contentItem: Text {
        text: control.symbol ? (control.text ? control.symbol + '   ' + control.text : control.symbol) : control.text
        font: control.font
        color: control.textInk
        elide: Text.ElideRight
        horizontalAlignment: control.symbol && !control.text ? Text.AlignHCenter : Text.AlignLeft
        verticalAlignment: Text.AlignVCenter
    }
    background: Rectangle {
        radius: control.pill && Appearance.pills ? height / 2 : Appearance.radiusControl
        color: control.fill
        border.width: control.visualFocus ? 2 : (control.primary || control.destructive || (!control.selected && control.quiet)) ? 0
            : control.selected || Appearance.edge !== 'none' ? 1 : 0
        border.color: control.visualFocus ? Appearance.focus : control.selected && !control.rail
            ? Appearance.primary : Appearance.line
        Rectangle {
            visible: control.rail && control.selected
            anchors.left: parent.left
            anchors.leftMargin: Appearance.dp(3)
            anchors.verticalCenter: parent.verticalCenter
            width: Appearance.dp(3)
            height: Math.min(parent.height / 2, Appearance.dp(18))
            radius: width / 2
            color: Appearance.primary
        }
    }
    scale: down && Appearance.feedbackMs > 0 ? .975 : 1
    Behavior on scale {
        enabled: Appearance.feedbackMs > 0 && control.visible
        NumberAnimation {
            duration: Appearance.feedbackMs
            easing.type: Easing.Bezier
            easing.bezierCurve: Appearance.feedbackCurve
        }
    }
}
