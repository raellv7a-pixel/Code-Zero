pragma ComponentBehavior: Bound

import QtQuick
import qs.modules.iris.components
import qs.modules.iris.style

Item {
    id: root

    required property string title
    required property real plateRadius
    default property alias content: face.data
    readonly property real padding: Math.round(10 * IrisStyle.density)
    property bool navigates: true
    signal picked()

    implicitHeight: face.implicitHeight + 2 * root.padding
    IrisPlate {
        anchors.fill: parent
        radius: root.plateRadius
        color: hit.hovered || hit.activeFocus ? IrisStyle.fillHover : IrisStyle.fillQuiet
        Behavior on color {
            enabled: IrisStyle.motionEnabled
            ColorAnimation { duration: IrisStyle.duration(120); easing.type: IrisStyle.feedbackEasing }
        }
    }
    Column {
        id: face
        x: root.padding
        y: root.padding
        width: Math.max(0, root.width - 2 * root.padding)
        spacing: Math.round(5 * IrisStyle.density)
    }
    IrisButton {
        id: hit
        anchors.fill: parent
        quiet: true
        visible: root.navigates
        colBackgroundHover: "transparent"
        Accessible.name: root.title
        onClicked: root.picked()
    }
}
