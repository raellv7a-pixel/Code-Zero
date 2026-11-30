// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Effects
import Quickshell.Widgets

ClippingRectangle {
    id: root
    property string path: ''
    property string name: ''
    property bool panoramic: false
    property bool decode: true
    property bool frosted: false
    readonly property bool frostedArt: frosted && available && Appearance.glass && Appearance.glassBlur > 0
        && GraphicsInfo.api !== GraphicsInfo.Software && GraphicsInfo.api !== GraphicsInfo.Unknown
    readonly property bool available: art.status === Image.Ready
    radius: Appearance.radiusControl
    color: Appearance.panel
    Image {
        id: art
        anchors.fill: parent
        asynchronous: true
        // Managed files are already bounded; leave large buffers to the active delegates.
        cache: false
        fillMode: Image.PreserveAspectCrop
        source: root.decode && root.path ? L.fileUrl(root.path) : ''
        sourceSize.width: root.panoramic ? 1120 : 320
        sourceSize.height: root.panoramic ? 580 : 480
        visible: status === Image.Ready
    }
    // One bounded local image, only for the visible overview/detail banner.
    // Never capture the desktop or instantiate a blur for a grid delegate.
    Loader {
        anchors.fill: parent
        active: root.visible && root.frostedArt
        sourceComponent: MultiEffect {
            source: art
            autoPaddingEnabled: false
            blurEnabled: true
            blurMax: 40
            blur: .2 + .56 * Appearance.glassBlur
            opacity: .4 + .4 * (1 - Appearance.glassTint)
        }
    }
    Rectangle {
        anchors.fill: parent
        visible: root.frosted && root.available
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Appearance.surfaceFill('hero') }
            GradientStop { position: .3; color: Qt.alpha(Appearance.surfaceFill('hero'), Appearance.glass ? Appearance.glassTint * .54 : .23) }
            GradientStop { position: 1; color: Qt.alpha(Appearance.surfaceFill('hero'), Appearance.glass ? Appearance.glassTint * .3 : 0) }
        }
    }
    Text {
        anchors.centerIn: parent
        visible: !art.visible
        text: root.name.trim().split(/\s+/).slice(0, 2).map(word => word.slice(0, 1).toUpperCase()).join('') || '×'
        color: Appearance.muted
        font.family: Appearance.fontDisplay
        font.pixelSize: Math.max(Appearance.sp(12), Math.min(root.width, root.height, Appearance.dp(200)) / 3.5)
        font.weight: Font.Medium
    }
}
