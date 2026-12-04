// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls.impl as ControlsImpl

Item {
    id: icon

    required property color accent
    property bool liquid: false

    implicitWidth: 32
    implicitHeight: implicitWidth

    // ColorImage tints the SVG's alpha mask on both Qt Quick renderers.
    ControlsImpl.ColorImage {
        anchors.fill: parent
        source: "x-mark.svg"
        sourceSize.width: Math.max(1, Math.ceil(width))
        sourceSize.height: Math.max(1, Math.ceil(height))
        color: icon.accent
        fillMode: Image.PreserveAspectFit
    }

    Image {
        anchors.fill: parent
        visible: icon.liquid
        sourceSize.width: Math.max(1, Math.ceil(width))
        sourceSize.height: Math.max(1, Math.ceil(height))
        source: icon.liquid ? "x-glass.svg" : ""
        fillMode: Image.PreserveAspectFit
    }
}
