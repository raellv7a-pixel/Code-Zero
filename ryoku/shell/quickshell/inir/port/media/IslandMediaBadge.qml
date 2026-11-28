pragma ComponentBehavior: Bound

import QtQuick
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style
import qs.services

Item {
    id: root

    required property bool vertical
    required property bool presented
    required property bool settled
    required property real lyricRoom
    readonly property real d: IrisStyle.density
    readonly property real markSize: Math.round(25 * d)
    property bool coverHidden: false
    readonly property Item artworkItem: cover
    readonly property bool coverReady: !cover.bare
    readonly property real lead: Math.round(10 * d)
    readonly property real gap: Math.round(7 * d)
    readonly property real badgeWidth: root.vertical ? root.markSize : root.markSize + root.gap + signalBox.width
    readonly property string line: !root.vertical && root.presented && IslandMediaState.compactLyrics ? IslandMediaState.line : ""
    readonly property bool watchLine: !root.vertical && root.presented && IslandMediaState.engaged
        && IslandMediaState.compactLyrics && root.lyricRoom >= 72 * d
    readonly property bool watchProgress: root.presented && IslandMediaState.engaged && IslandMediaState.compactProgress
        && IslandMediaState.length > 0
    readonly property bool moving: root.presented && IslandMediaState.playing && IslandMediaState.motion
    readonly property color tint: IslandMediaState.dynamicColors ? IslandMediaState.artTint : IrisStyle.accent
    readonly property real lyricWidth: Math.max(0, Math.min(root.lyricRoom, Math.round(192 * d)))
    readonly property real reserve: root.vertical ? root.markSize + 2 * root.lead : root.implicitWidth
    signal activated()

    implicitWidth: root.lead + root.badgeWidth + root.gap + lyricSpace.value
    implicitHeight: root.markSize + 2 * root.lead
    Accessible.ignored: !root.presented
    clip: true
    Accessible.role: Accessible.Button
    Accessible.name: Translation.tr("Open Media Center")
    Accessible.description: MediaArtwork.title
    Accessible.onPressAction: root.activated()

    onWatchLineChanged: IslandMediaState.watchLyrics(root, root.watchLine)
    onWatchProgressChanged: IslandMediaState.watchPosition(root, root.watchProgress)
    Component.onCompleted: {
        IslandMediaState.watchLyrics(root, root.watchLine)
        IslandMediaState.watchPosition(root, root.watchProgress)
    }
    Component.onDestruction: {
        IslandMediaState.watchLyrics(root, false)
        IslandMediaState.watchPosition(root, false)
    }

    IrisSpring {
        id: lyricSpace
        surface: "island"
        intent: "move"
        minimum: 0
        to: root.watchLine && IslandMediaState.lines.length > 0 ? root.lyricWidth + root.gap : 0
        epsilon: 0.5
    }

    Item {
        id: badge
        width: root.badgeWidth
        height: root.markSize
        x: root.vertical ? Math.round((root.width - width) / 2) : root.lead
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: root.vertical ? 0 : -Math.round(2 * root.d)

        Rectangle {
            width: root.markSize
            height: width
            radius: (Config.options?.iris?.player?.roundCover ?? false) ? width / 2 : Math.round(6 * root.d)
            color: IrisStyle.fillQuiet
            IrisArtwork {
                id: cover
                anchors.fill: parent
                radius: parent.radius
                circular: Config.options?.iris?.player?.roundCover ?? false
                source: IslandMediaState.enabled && root.width > 0 && IslandMediaState.engaged
                    ? MediaArtwork.displaySource : ""
                opacity: root.coverHidden ? 0 : IslandMediaState.playing ? 1 : 0.67
                Behavior on opacity { enabled: !root.coverHidden; NumberAnimation { duration: IrisStyle.duration(160) } }
            }
        }
        Item {
            id: signalBox
            x: root.vertical ? badge.width - width * 0.7 : root.markSize + root.gap
            y: root.vertical ? badge.height - height * 0.8 : 0
            width: Math.max(Math.round(16 * root.d), visualizer.implicitWidth)
            height: root.vertical ? Math.round(15 * root.d) : parent.height
            Rectangle {
                anchors.fill: parent
                visible: root.vertical
                radius: height / 2
                color: IrisStyle.surfaceOpaque
            }
            MaterialSymbol {
                anchors.centerIn: parent
                visible: !visualizer.visible
                text: IslandMediaState.playing ? "graphic_eq" : "pause"
                iconSize: Math.round((root.vertical ? 10 : 13) * root.d)
                color: IslandMediaState.playing ? root.tint : IrisStyle.textSecondary
            }
            IrisVisualizer {
                id: visualizer
                anchors.centerIn: parent
                visible: root.moving && root.settled
                running: visible
                bars: 3
                width: implicitWidth
                height: implicitHeight
                scale: root.vertical ? 0.65 : 1
                barHeight: Math.round(12 * root.d)
                tint: IslandMediaState.dynamicColors ? IrisStyle.visualizerTint(root.tint) : root.tint
            }
        }
    }

    Item {
        x: badge.x + badge.width + root.gap
        width: Math.min(root.lyricWidth, Math.max(0, root.width - x - root.gap))
        height: badge.height
        anchors.verticalCenter: badge.verticalCenter
        visible: !root.vertical && width > 1 && (root.watchLine || lyricSpace.value > 0.5)
        clip: true

        IrisMarquee {
            id: currentLine
            property string shown: ""
            width: parent.width
            height: implicitHeight
            anchors.verticalCenter: parent.verticalCenter
            text: shown
            pixelSize: IrisStyle.typeMeta
            weight: Font.Medium
            running: root.moving && root.line === shown && opacity === 1
            Component.onCompleted: shown = root.line

            Connections {
                target: root
                function onLineChanged(): void {
                    if (root.motionAllowed && currentLine.visible && currentLine.shown.length && root.line.length) swap.restart()
                    else {
                        swap.stop()
                        currentLine.shown = root.line
                        currentLine.opacity = 1
                    }
                }
            }
            SequentialAnimation {
                id: swap
                NumberAnimation { target: currentLine; property: "opacity"; to: 0; duration: IrisStyle.duration(70) }
                ScriptAction { script: currentLine.shown = root.line }
                NumberAnimation { target: currentLine; property: "opacity"; to: 1; duration: IrisStyle.duration(150) }
            }
        }
    }
    readonly property bool motionAllowed: IslandMediaState.motion && root.presented

    Rectangle {
        id: timeline
        visible: opacity > 0
        opacity: root.watchProgress && IslandMediaState.progress >= 0 ? 1 : 0
        x: badge.x
        y: badge.y + badge.height + Math.round(3 * root.d)
        width: root.vertical ? badge.width : Math.max(0, root.width - x - root.gap)
        height: Math.max(1, Math.round(2 * root.d))
        radius: height / 2
        color: IrisStyle.fillHover
        Behavior on opacity { NumberAnimation { duration: IrisStyle.duration(130) } }
        Rectangle {
            width: parent.width * Math.max(0, IslandMediaState.progress)
            height: parent.height
            radius: parent.radius
            color: root.tint
            Behavior on color { ColorAnimation { duration: IrisStyle.duration(190) } }
        }
    }
}
