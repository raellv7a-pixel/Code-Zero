pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.iris.style

// Standalone clients cannot import the running shell's QML singletons. Export
// only resolved presentation tokens, never the user's whole shell config.
Item {
    id: root
    visible: false
    required property bool active

    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    property string published: ""

    function rgb(color: color, background: color): string {
        const part = channel => Math.round(255 * (color[channel] * color.a + background[channel] * (1 - color.a)))
            .toString(16).padStart(2, "0")
        return "#" + part("r") + part("g") + part("b")
    }

    readonly property string snapshot: {
        if (!root.active || !root.runtime) return ""
        const s = IrisStyle
        const paper = s.appsSurface
        const raised = s.tinted(s.surfaceHighOpaque, 0.16)
        const highest = s.tinted(s.surfaceHighestOpaque, 0.2)
        const secondary = s.secondaryAccent
        const tertiary = s.success
        const toHex = value => root.rgb(value, paper)
        return JSON.stringify({
            schema: 1,
            roles: {
                primary: toHex(s.accent), onPrimary: toHex(s.inkOnAccent),
                secondary: toHex(secondary), onSecondary: toHex(s.onTintFor(secondary)),
                tertiary: toHex(tertiary), onTertiary: toHex(s.onTintFor(tertiary)),
                background: toHex(paper), onBackground: toHex(s.text),
                surface: toHex(paper), onSurface: toHex(s.text),
                surfaceContainerLow: toHex(raised), surfaceContainer: toHex(highest),
                surfaceContainerHigh: toHex(s.raised), onSurfaceVariant: toHex(s.textSecondary),
                outline: toHex(s.borderStrong), outlineVariant: toHex(s.border),
                inverseSurface: toHex(s.text), inverseOnSurface: toHex(paper),
                error: toHex(s.danger), onError: toHex(s.inkOnDanger)
            },
            appearance: {
                preset: s.presetName, design: IrisDesign.current, look: s.look, scheme: s.scheme,
                fontUi: s.fontMain, fontDisplay: s.fontTitle, fontMono: s.fontMono,
                radiusControl: s.radiusRow, radiusPanel: s.radiusPanel,
                radiusTile: s.radiusTile, radiusChip: s.radiusChip,
                spacing: s.density, scale: s.typeScale, motionMs: s.revealDuration
            },
            // Optional v1 extension: painting hints for an app's own surfaces. No
            // wallpaper path, compositor protocol or private preference tree.
            material: {
                glass: s.glassy, tint: s.glassTint, blur: s.glassBlurAmount,
                edge: s.edgeStyle, plate: s.controlPlate
            },
            reduceMotion: !s.motionEnabled
        })
    }

    onSnapshotChanged: settle.restart()
    Component.onCompleted: if (root.snapshot) settle.start()
    Component.onDestruction: if (root.published) output.setText("{}\n")

    Timer {
        id: settle
        interval: 120
        onTriggered: {
            if (root.snapshot === root.published) return
            output.setText((root.snapshot || "{}") + "\n")
            root.published = root.snapshot
        }
    }

    FileView {
        id: output
        path: root.runtime ? root.runtime + "/code-zero-style-x-theme.json" : ""
        atomicWrites: true
        blockWrites: true
        printErrors: false
    }
}
