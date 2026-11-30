// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic

Menu {
    id: popup
    popupType: Popup.Item
    padding: Appearance.dp(5)
    spacing: Appearance.dp(2)
    font.family: Appearance.fontUi
    font.pixelSize: Appearance.sp(13)
    palette.window: Appearance.panel
    palette.windowText: Appearance.ink
    palette.text: Appearance.ink
    palette.highlight: Appearance.primary
    palette.highlightedText: Appearance.primaryInk
    transformOrigin: Popup.TopLeft
    background: UiSurface { level: 'popup'; radius: Appearance.radiusTile }
    enter: Transition {
        NumberAnimation { property: 'opacity'; from: 0; to: 1; duration: Appearance.feedbackMs; easing.type: Easing.Bezier; easing.bezierCurve: Appearance.revealCurve }
        NumberAnimation { property: 'scale'; from: Appearance.reduceMotion ? 1 : .97; to: 1; duration: Appearance.motionMs; easing.type: Easing.Bezier; easing.bezierCurve: Appearance.spatialCurve }
    }
    exit: Transition {
        NumberAnimation { property: 'opacity'; to: 0; duration: Appearance.feedbackMs; easing.type: Easing.Bezier; easing.bezierCurve: Appearance.feedbackCurve }
    }
}
