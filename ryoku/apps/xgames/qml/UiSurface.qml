// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick

Item {
    id: root
    property string level: 'card'
    property bool emphasized: false
    property bool outlined: true
    property bool focusRing: false
    property bool flat: false
    property real radius: level === 'card' || level === 'raised' ? Appearance.radiusTile : Appearance.radiusPanel
    readonly property color fill: Appearance.surfaceFill(level)
    readonly property bool luminous: !flat && (Appearance.glass || Appearance.edge === 'light')
    readonly property bool rim: outlined && (Appearance.edge !== 'none' || luminous)

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        antialiasing: true
        color: root.fill
        gradient: root.luminous ? finish : null
        border.width: root.focusRing ? 2 : root.rim || root.emphasized ? 1 : 0
        border.color: root.focusRing ? Appearance.focus : root.emphasized ? Appearance.primary
            : Appearance.mix(root.fill, Appearance.outline, root.luminous ? .55 : .35)
    }

    Gradient {
        id: finish
        GradientStop { position: 0; color: Appearance.materialLight(root.fill, root.level === 'hero' ? 1 : .65) }
        GradientStop { position: .46; color: root.fill }
        GradientStop { position: 1; color: Appearance.materialShade(root.fill) }
    }
}
