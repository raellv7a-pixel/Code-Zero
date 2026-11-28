pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Services.Mpris
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.pieces
import qs.modules.iris.state
import qs.modules.iris.style
import qs.ryokuPort.vitals
import qs.services
import qs.services.deferred

VitalsTile {
    id: root
    objectName: "media-now-playing"

    required property Item island
    required property var blocks
    required property bool active

    readonly property real d: IrisStyle.density
    readonly property var player: root.island.player
    readonly property bool hasSession: IslandMediaState.hasSession
    readonly property bool youtube: IslandMediaState.ytMusic
    readonly property bool anime: AnimeWatch.ownsPlayer(root.player)
    readonly property string track: root.youtube ? YtMusic.currentTitle : String(MprisController.titleOf(root.player) ?? "")
    readonly property string artist: root.youtube ? YtMusic.currentArtist : String(MprisController.artistOf(root.player) ?? "")
    readonly property string album: root.player?.trackAlbum ?? ""
    readonly property string appName: root.player ? MprisController.playerDisplayName(root.player) : ""
    readonly property bool live: root.hasSession && !root.youtube && MprisController.isLive(root.player)
    readonly property bool known: root.hasSession && IslandMediaState.positionKnown
    readonly property real duration: root.hasSession ? IslandMediaState.length : 0
    readonly property real position: root.known ? IslandMediaState.position : 0
    readonly property bool playing: root.hasSession && IslandMediaState.playing
    readonly property bool canSeek: root.known && !root.live && root.duration > 0
        && (root.youtube ? YtMusic.canSeek : (root.player?.canSeek ?? false))
    readonly property bool canShuffle: !root.anime && (root.player?.shuffleSupported ?? false) && (root.player?.canControl ?? false)
    readonly property bool canLoop: !root.anime && (root.player?.loopSupported ?? false) && (root.player?.canControl ?? false)
    readonly property int loopState: root.player?.loopState ?? MprisLoopState.None
    readonly property bool canToggle: root.hasSession && (root.playing
        ? (root.youtube ? YtMusic.canPause : (root.player?.canPause ?? false)) : (root.player?.canPlay ?? false))
    readonly property real coverSize: Math.round(Math.max(42 * root.d, Math.min(100 * root.d, root.width * 0.31)))

    title: Translation.tr("Now playing")
    navigates: false

    function seek(seconds: real): void {
        if (!root.canSeek) return
        const next = Math.max(0, Math.min(root.duration, seconds))
        if (root.youtube) YtMusic.seek(next)
        else MprisController.seek(root.player, next)
    }

    function stepPlayer(step: int): void {
        const players = MprisController.displayPlayers ?? []
        const at = players.indexOf(root.player)
        if (players.length > 1 && at >= 0)
            MprisController.setActivePlayer(players[(at + step + players.length) % players.length])
    }

    VitalsHeader {
        width: parent.width
        title: root.title
        glyph: "play_circle"
        tint: root.island.artTint
    }

    GridLayout {
        width: parent.width
        columns: 1
        rowSpacing: Math.round(12 * root.d)

        RowLayout {
            Layout.row: Math.max(0, root.blocks.indexOf("player"))
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: root.hasSession && root.blocks.includes("player")
            spacing: Math.round(12 * root.d)

            IrisArtwork {
                id: cover
                Layout.preferredWidth: root.coverSize
                Layout.preferredHeight: root.coverSize
                source: root.hasSession ? MediaArtwork.displaySource : ""
                circular: Config.options?.iris?.player?.roundCover ?? false
                opacity: root.island.coverFlightItem?.hides(cover) ? 0 : 1
                Binding {
                    target: root.island
                    property: "pageCover"
                    value: cover
                    when: root.hasSession && root.blocks.includes("player")
                }
                TapHandler {
                    enabled: root.player?.canRaise ?? false
                    cursorShape: Qt.PointingHandCursor
                    onTapped: root.player.raise()
                }
                DragHandler {
                    target: null
                    yAxis.enabled: false
                    onActiveChanged: if (!active && Math.abs(translation.x) > 24 * root.d) root.stepPlayer(translation.x < 0 ? 1 : -1)
                }
                WheelHandler {
                    orientation: Qt.Horizontal
                    onWheel: event => {
                        if (Math.abs(event.angleDelta.x) >= 60)
                            root.stepPlayer(event.angleDelta.x < 0 ? 1 : -1)
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Math.round(3 * root.d)
                IrisText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: root.appName.length > 0
                    text: root.appName
                    role: IrisText.Eyebrow
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
                IrisText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.track || Translation.tr("Untitled track")
                    role: IrisText.Title
                    textFormat: Text.PlainText
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                    elide: Text.ElideRight
                }
                IrisText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: root.artist.length > 0
                    text: root.artist
                    color: IrisStyle.textSecondary
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                }
                IrisText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: root.album.length > 0
                    text: root.album
                    role: IrisText.Meta
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                }
                IrisVisualizer {
                    visible: root.playing
                    Layout.topMargin: Math.round(3 * root.d)
                    running: root.active && root.playing && IrisStyle.motionEnabled
                    tint: IrisStyle.visualizerTint(root.island.artTint)
                    barHeight: 12 * root.d
                }
            }
        }

        RowLayout {
            Layout.row: Math.max(0, root.blocks.indexOf("timeline"))
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: root.hasSession && root.blocks.includes("timeline")
            spacing: Math.round(8 * root.d)

            IrisText {
                role: IrisText.Value
                text: root.live ? Translation.tr("Live") : root.known ? root.island.clockText(root.position) : Translation.tr("Playback position unavailable")
                color: root.live ? root.island.artTint : IrisStyle.textSecondary
                Layout.fillWidth: !progress.visible
                Layout.minimumWidth: 0
                wrapMode: Text.Wrap
            }
            IrisScrubber {
                id: progress
                objectName: "media-timeline"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: root.known && root.duration > 0 && !root.live
                value: visible ? root.position / root.duration : 0
                seekable: root.canSeek
                live: root.playing
                knob: seekable
                fillColor: root.island.artTint
                trackColor: IrisStyle.fillHover
                stepSize: root.duration > 0 ? Math.min(1, 5 / root.duration) : 0.05
                Accessible.name: Translation.tr("Playback position")
                onSeekRequested: ratio => root.seek(ratio * root.duration)
            }
            IrisText {
                visible: root.duration > 0 || root.live && root.known
                role: IrisText.Value
                text: root.island.clockText(root.live ? root.position : root.duration)
            }
        }

        ColumnLayout {
            Layout.row: Math.max(0, root.blocks.indexOf("transport"))
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: root.hasSession && root.blocks.includes("transport")
            spacing: Math.round(10 * root.d)

            IrisControlPlate {
                id: transport
                Layout.alignment: Qt.AlignHCenter
                material: root.island.pagePlate
                controlHeight: Math.round(42 * root.d)

                RowLayout {
                    spacing: Math.round((transport.framed ? 3 : 5) * root.d)
                    TransportButton {
                        side: true
                        visible: root.canShuffle || (!root.anime && root.canSeek)
                        selected: root.canShuffle && (root.player?.shuffle ?? false)
                        materialIcon: root.canShuffle ? "shuffle" : "replay_10"
                        Accessible.name: root.canShuffle ? Translation.tr("Shuffle") : Translation.tr("Back 10 seconds")
                        onClicked: {
                            if (root.canShuffle) root.player.shuffle = !selected
                            else root.seek(root.position - 10)
                        }
                    }
                    TransportButton {
                        materialIcon: "skip_previous"
                        enabled: root.anime || MprisController.canGoPreviousForPlayer(root.player)
                        Accessible.name: root.anime ? Translation.tr("Previous episode") : Translation.tr("Previous track")
                        onClicked: root.anime ? AnimeWatch.skip("previous") : MprisController.previousForPlayer(root.player)
                    }
                    TransportButton {
                        lead: true
                        materialIcon: root.playing ? "pause" : "play_arrow"
                        enabled: root.canToggle
                        Accessible.name: root.playing ? Translation.tr("Pause") : Translation.tr("Play")
                        onClicked: {
                            if (root.youtube) YtMusic.togglePlaying()
                            else root.player?.togglePlaying()
                        }
                    }
                    TransportButton {
                        materialIcon: "skip_next"
                        enabled: root.anime || MprisController.canGoNextForPlayer(root.player)
                        Accessible.name: root.anime ? Translation.tr("Next episode") : Translation.tr("Next track")
                        onClicked: root.anime ? AnimeWatch.skip("next") : MprisController.nextForPlayer(root.player)
                    }
                    TransportButton {
                        side: true
                        visible: root.canLoop || (!root.anime && root.canSeek)
                        selected: root.canLoop && root.loopState !== MprisLoopState.None
                        materialIcon: !root.canLoop ? "forward_10" : root.loopState === MprisLoopState.Track ? "repeat_one" : "repeat"
                        Accessible.name: root.canLoop ? Translation.tr("Repeat") : Translation.tr("Ahead 10 seconds")
                        onClicked: {
                            if (!root.canLoop) root.seek(root.position + 10)
                            else root.player.loopState = root.loopState === MprisLoopState.None ? MprisLoopState.Playlist
                                : root.loopState === MprisLoopState.Playlist ? MprisLoopState.Track : MprisLoopState.None
                        }
                    }
                }
            }

            Loader {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                active: root.active && root.anime && parent.visible
                sourceComponent: MediaAnimeControls {}
            }
        }
    }

    IrisText {
        width: parent.width
        visible: !root.hasSession
        role: IrisText.Meta
        text: Translation.tr("Nothing playing")
        wrapMode: Text.Wrap
    }
    IrisButton {
        visible: !root.hasSession && IrisPieces.musicAppName.length > 0
        width: Math.min(parent.width, implicitWidth)
        text: Translation.tr("Open %1").arg(IrisPieces.musicAppName)
        enabled: IrisPieces.musicLaunch !== "opening"
        onClicked: IrisPieces.openMusic()
    }
    IrisText {
        width: parent.width
        visible: !root.hasSession && IrisPieces.musicLaunch === "failed"
        role: IrisText.Meta
        color: IrisStyle.danger
        text: IrisPieces.musicDetail
        wrapMode: Text.Wrap
    }

    component TransportButton: IrisIconButton {
        property bool side: false
        property bool lead: false
        Layout.alignment: Qt.AlignVCenter
        implicitWidth: Math.round((lead ? 42 : side ? 30 : 35) * root.d)
        implicitHeight: implicitWidth
        buttonRadius: transport.framed ? IrisStyle.pieceRadius(height) : height / 2
        buttonRadiusPressed: buttonRadius
        iconSize: Math.round((lead ? 26 : side ? 19 : 23) * root.d)
        colBackground: side ? "transparent" : lead ? IrisStyle.tintFill(root.island.artTint) : IrisStyle.fillQuiet
        colBackgroundToggled: IrisStyle.tintFill(root.island.artTint)
        foreground: selected || lead ? root.island.artTint : side ? IrisStyle.textSecondary : IrisStyle.text
        ToolTip.visible: hovered
        ToolTip.text: Accessible.name
    }
}
