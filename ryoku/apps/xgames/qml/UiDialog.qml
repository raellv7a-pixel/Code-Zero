// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic

Dialog {
    id: popup
    popupType: Popup.Item
    padding: Appearance.dp(16)
    spacing: Appearance.dp(12)
    font.family: Appearance.fontUi
    font.pixelSize: Appearance.sp(14)
    palette.window: Appearance.panel
    palette.windowText: Appearance.ink
    palette.text: Appearance.ink
    palette.button: Appearance.high
    palette.buttonText: Appearance.ink
    palette.highlight: Appearance.primary
    palette.highlightedText: Appearance.primaryInk
    background: UiSurface { level: 'popup' }
    header: Label {
        visible: text !== ''
        text: popup.title
        font.family: Appearance.fontDisplay
        font.pixelSize: Appearance.sp(20)
        font.weight: Font.DemiBold
        color: Appearance.ink
        wrapMode: Text.WordWrap
        leftPadding: popup.padding
        rightPadding: popup.padding
        topPadding: popup.padding
        Accessible.role: Accessible.Heading
    }
    enter: Transition {
        NumberAnimation { property: 'opacity'; from: 0; to: 1; duration: Appearance.motionMs; easing.type: Easing.Bezier; easing.bezierCurve: Appearance.revealCurve }
        NumberAnimation { property: 'scale'; from: Appearance.reduceMotion ? 1 : .985; to: 1; duration: Appearance.spatialMs; easing.type: Easing.Bezier; easing.bezierCurve: Appearance.spatialCurve }
    }
    exit: Transition {
        NumberAnimation { property: 'opacity'; to: 0; duration: Appearance.feedbackMs; easing.type: Easing.Bezier; easing.bezierCurve: Appearance.feedbackCurve }
    }
}
