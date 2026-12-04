import QtQuick
import QtQuick.Controls.Basic

Dialog {
    id: dialog
    readonly property var t: theme.tokens
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(parent ? parent.width - 32 : 460, Math.round(470 * t.density))
    modal: true
    focus: true
    padding: Math.round(20 * t.density)
    closePolicy: Popup.CloseOnEscape
    background: Rectangle {
        color: dialog.t.rail
        border.color: dialog.t.line
        radius: dialog.t.panelRadius
    }
    header: PrismLabel {
        text: dialog.title
        size: 19
        font.weight: Font.DemiBold
        leftPadding: dialog.padding
        rightPadding: dialog.padding
        topPadding: dialog.padding
        bottomPadding: Math.round(4 * dialog.t.density)
    }
    Overlay.modal: Rectangle { color: "#72000000" }
}
