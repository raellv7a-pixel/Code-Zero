pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.iris.components
import qs.modules.iris.style

Singleton {
    id: root

    property string feedback: ""
    readonly property bool active: RyokuPolkit.active && !GlobalStates.screenLocked
    readonly property bool open: !GlobalStates.screenLocked && (active || feedback.length > 0)
    readonly property real progress: Math.min(1, bloom.value)
    readonly property bool presented: root.open || root.progress > 0.003
    readonly property alias outputName: output.outputName

    IrisOutputHold {
        id: output
        live: root.presented
        wanted: Quickshell.screens.find(screen => screen.name === IrisWm.currentOutput)
            ?? GlobalStates.focusedScreen ?? Quickshell.screens[0] ?? null
    }

    IrisSpring {
        id: bloom
        surface: "island"
        animate: !GlobalStates.screenLocked && IrisStyle.motionEnabled
        minimum: 0
        epsilon: 0.003
        to: root.open ? 1 : 0
    }

    Timer {
        id: feedbackHold
        interval: 520
        onTriggered: root.feedback = ""
    }

    Connections {
        target: RyokuPolkit
        function onRequestStarted(): void {
            feedbackHold.stop();
            root.feedback = "";
            if (!GlobalStates.screenLocked && (Config.options?.sounds?.notifications ?? true) && !Notifications.silent)
                Audio.playEvent("notification");
        }
        function onFinished(result: string): void {
            if (!root.active || (result !== "success" && result !== "failed")) return;
            root.feedback = result;
            feedbackHold.restart();
        }
    }
}
