pragma ComponentBehavior: Bound

import QtQuick
import qs.modules.iris.style
import "Format.js" as Fmt

Rectangle {
    id: root

    property var level: null
    property color tint: IrisStyle.accent
    property var segments: null

    implicitHeight: Math.max(3, Math.round(5 * IrisStyle.density))
    radius: IrisStyle.capsule(height)
    color: IrisStyle.fill
    Rectangle {
        height: root.height
        radius: root.radius
        color: root.tint
        width: root.segments === null && Fmt.valid(root.level) ? Math.min(1, root.level) * root.width : 0
        Behavior on width {
            enabled: IrisStyle.motionEnabled && root.visible
            NumberAnimation { duration: IrisStyle.morphDuration; easing.type: Easing.BezierSpline; easing.bezierCurve: IrisStyle.moveCurve }
        }
    }
    Row {
        anchors.fill: parent
        Repeater {
            model: root.segments === null ? 0 : root.segments.length
            Rectangle {
                required property int index
                readonly property var segment: root.segments[index]
                width: root.width * (Fmt.valid(segment.level) ? Math.min(1, segment.level) : 0)
                height: root.height
                radius: root.radius
                color: segment.tint
            }
        }
    }
}
