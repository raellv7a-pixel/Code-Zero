pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs
import qs.services
import qs.ryokuPort
import qs.modules.common
import qs.modules.iris.components
import qs.modules.iris.frame
import qs.modules.iris.state
import qs.modules.iris.style

Item {
    id: root
    required property var screen
    readonly property string irisPlace: "orbit"
    readonly property string outputName: screen?.name ?? ""
    readonly property var options: Config.options?.iris?.orbit ?? ({})
    readonly property string target: Quickshell.screens.some(screen => screen.name === IrisState.orbitOutput)
        ? IrisState.orbitOutput : IrisWm.currentOutput || Quickshell.screens[0]?.name || ""
    readonly property bool wanted: IrisState.orbitOpen && outputName === target && target !== ""
        && IrisWm.windowWorkspaceMap && !GlobalStates.screenLocked
    readonly property bool present: wanted || body.progress > 0
    readonly property bool armed: wanted && body.armed
    readonly property real d: IrisStyle.density
    readonly property var island: IrisState.islandGeometry?.[outputName] ?? null
    readonly property bool fromIsland: (options.opens ?? "island") === "island" && (island?.width ?? 0) > 0

    visible: present

    TapHandler {
        enabled: root.armed
        onTapped: (point, button) => {
            if (!body.contains(root.mapToItem(body, point.position))) IrisState.orbitOpen = false
        }
    }

    IrisMorphSurface {
        id: body
        open: root.wanted
        settles: true
        motionSurface: "orbit"
        chassisKey: "orbit"
        fieldBacked: true
        compositorBlurred: true
        origin: root.fromIsland ? { x: root.island.x - IrisFrame.band, y: root.island.y - IrisFrame.band,
            width: root.island.width, height: root.island.height, radius: Math.min(root.island.width, root.island.height) / 2 } : null
        originShare: root.fromIsland ? 1 : IrisStyle.absorbShare
        light: IrisStyle.surfaceLight("orbit", IrisStyle.wallpaperLight)
        radius: IrisStyle.surfaceRadius("orbit", IrisStyle.radiusPanel)
        width: Math.max(1, Math.min(root.width - 40 * root.d, (root.options.width ?? 1100) * root.d))
        height: Math.max(1, Math.min(root.height - 64 * root.d, root.height * 0.84))
        x: Math.round((root.width - width) / 2)
        y: Math.round((root.height - height) / 2)
        color: IrisStyle.surface

        Loader {
            id: grid
            anchors.fill: parent
            active: root.present
            focus: true
            sourceComponent: OrbitGrid {
                outputName: root.outputName
                opened: root.wanted
                armed: root.armed
            }
        }
    }
}
