// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls.Basic

TextField {
    property bool search: false
    id: control
    color: Appearance.ink
    placeholderTextColor: Appearance.muted
    selectionColor: Appearance.primary
    selectedTextColor: Appearance.primaryInk
    font.family: Appearance.fontUi
    font.pixelSize: Appearance.sp(14)
    padding: Appearance.dp(10)
    leftPadding: Appearance.dp(search ? 33 : 10)
    selectByMouse: true
    Accessible.name: placeholderText
    background: UiSurface {
        level: 'raised'
        flat: true
        radius: control.search && Appearance.pills ? height / 2 : Appearance.radiusControl
        focusRing: control.activeFocus
        Text {
            visible: control.search
            anchors.left: parent.left
            anchors.leftMargin: Appearance.dp(11)
            anchors.verticalCenter: parent.verticalCenter
            text: '⌕'
            color: Appearance.muted
            font.family: Appearance.fontUi
            font.pixelSize: Appearance.sp(18)
        }
    }
}
