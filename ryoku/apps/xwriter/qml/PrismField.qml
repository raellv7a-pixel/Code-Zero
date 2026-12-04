import QtQuick
import QtQuick.Controls.Basic

TextField {
    id: control
    readonly property var t: theme.tokens
    selectByMouse: true
    color: t.railInk
    placeholderTextColor: t.muted
    selectionColor: t.accent
    selectedTextColor: t.onAccent
    font.family: t.fontUi
    font.pixelSize: Math.round(13 * t.scale)
    leftPadding: Math.round(11 * t.density)
    rightPadding: leftPadding
    implicitHeight: Math.round(34 * t.density)
    Accessible.name: placeholderText
    Accessible.description: control.Accessible.name === placeholderText ? "" : placeholderText
    Accessible.editable: !readOnly
    background: Rectangle {
        color: control.t.raised
        border.color: control.activeFocus ? control.t.accent : control.t.line
        radius: control.t.radius
    }
}
