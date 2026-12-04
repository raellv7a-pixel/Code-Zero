import QtQuick
import QtQuick.Controls.Basic

Button {
    id: control
    readonly property var t: theme.tokens
    property string tone: "quiet"
    property string hint: ""
    property bool selected: checked
    property real textSize: 13
    property int horizontalInset: Math.round(12 * t.density)
    property int controlHeight: Math.round(34 * t.density)
    focusPolicy: Qt.TabFocus
    hoverEnabled: true
    leftPadding: horizontalInset
    rightPadding: horizontalInset
    topPadding: 0
    bottomPadding: 0
    implicitHeight: controlHeight
    implicitWidth: Math.max(controlHeight, contentItem.implicitWidth + leftPadding + rightPadding)
    font.family: t.fontUi
    font.pixelSize: Math.round(textSize * t.scale)
    font.weight: tone === "solid" || selected ? Font.DemiBold : Font.Medium
    Accessible.name: hint || text
    Accessible.selected: !checkable && selected
    ToolTip.visible: hovered && hint.length > 0 && hint !== text
    ToolTip.delay: 650
    ToolTip.text: hint
    contentItem: Text {
        text: control.text
        font: control.font
        color: !control.enabled ? control.t.muted : control.tone === "solid" ? control.t.onSolid
            : control.tone === "danger" ? control.t.danger : control.selected ? control.t.accentInk : control.t.railInk
        opacity: control.enabled ? 1 : .64
        horizontalAlignment: control.tone === "nav" ? Text.AlignLeft : Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
    background: Rectangle {
        radius: control.tone === "solid" ? Math.min(control.t.radius, height / 2) : control.t.radius
        color: !control.enabled ? "transparent" : control.tone === "solid" ? control.t.solid
            : control.down ? control.t.pressed : control.selected ? control.t.selection : control.hovered ? control.t.hover : "transparent"
        border.color: control.visualFocus ? control.t.accent : "transparent"
    }
}
