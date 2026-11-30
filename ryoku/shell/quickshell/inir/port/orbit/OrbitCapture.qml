pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Wayland

Loader {
    id: root
    required property QtObject toplevel
    required property bool opened
    required property int frameInterval
    required property string geometryKey
    readonly property bool hasContent: item?.hasContent ?? false
    readonly property bool requested: opened && toplevel !== null && !resizeSettle.running
    active: requested

    // A move/resize can invalidate an in-flight native buffer. Request a new
    // first frame once the source geometry stops changing, not on capture errors.
    onGeometryKeyChanged: if (root.opened && root.toplevel) resizeSettle.restart()
    onOpenedChanged: if (!root.opened) resizeSettle.stop()
    Timer { id: resizeSettle; interval: 180 }

    sourceComponent: Item {
        ScreencopyView {
            id: shot
            captureSource: root.requested ? root.toplevel : null
            live: false
            visible: hasContent
            // constraintSize scales the displayed image, not the compositor's buffer.
            constraintSize: Qt.size(parent.width, parent.height)
            width: implicitWidth
            height: implicitHeight
            anchors.centerIn: parent

            // Opening the source already requests the first frame. Subsequent
            // requests wait for damage; the backend will not queue two frames.
            Timer {
                interval: Math.max(1, root.frameInterval)
                repeat: true
                running: root.requested && shot.hasContent && root.frameInterval > 0
                onTriggered: shot.captureFrame()
            }
        }
        readonly property alias hasContent: shot.hasContent
    }
}
