// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

Pane {
    id: surface
    default property alias regions: stages.data
    property real toolbarHeight: 0
    property bool concentration: false
    readonly property real paperRadius: paper.radius
    padding: 0

    // The toolbar and rails stay on the surrounding surface. Only the paper
    // meets all four of those junctions, so it owns their shared contour.
    background: Rectangle {
        id: paper
        objectName: "writingPaper"
        y: surface.toolbarHeight
        width: surface.width
        height: Math.max(0, surface.height - y)
        color: theme.tokens.canvas
        radius: surface.concentration ? 0 : Math.min(theme.tokens.writingRadius, width / 2, height / 2)
        antialiasing: radius > 0
        Behavior on radius {
            NumberAnimation { duration: Math.min(220, theme.tokens.motion); easing.type: Easing.OutCubic }
        }
    }
    contentItem: ColumnLayout {
        id: stages
        spacing: 0
    }
}
