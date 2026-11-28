pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Mpris
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.iris.style
import qs.services
import "root:modules/common/functions/LyricsMath.js" as LyricsMath

Singleton {
    id: root

    readonly property bool enabled: Config.options?.iris?.player?.islandCenter ?? true
    readonly property bool motion: (Config.options?.iris?.player?.islandMotion ?? true) && IrisStyle.motionEnabled
    readonly property bool dynamicColors: Config.options?.iris?.player?.islandColors ?? true
    readonly property bool compactProgress: Config.options?.iris?.player?.islandProgress ?? true
    readonly property bool compactLyrics: Config.options?.iris?.player?.islandLyrics ?? false

    readonly property MprisPlayer player: MprisController.activePlayer
    readonly property bool hasSession: root.player !== null && root.player !== undefined
    readonly property bool ytMusic: root.hasSession && MprisController.isYtMusicActive
    readonly property bool playing: root.hasSession && (root.ytMusic ? YtMusic.isPlaying : root.player.isPlaying)
    readonly property bool engaged: root.hasSession && (root.playing || root.player.playbackState === MprisPlaybackState.Paused)
    readonly property bool positionKnown: root.hasSession && (root.ytMusic ? root.length > 0 : root.player.positionSupported)
    readonly property real length: root.ytMusic ? YtMusic.currentDuration : MprisController.lengthOf(root.player)
    readonly property real position: root.ytMusic ? YtMusic.currentPosition : MprisController.positionOf(root.player)
    readonly property real progress: root.positionKnown && root.length > 0 ? Math.max(0, Math.min(1, root.position / root.length)) : -1

    property var _positionConsumers: []
    function watchPosition(consumer: QtObject, wanted: bool): void {
        const present = root._positionConsumers.includes(consumer)
        if (wanted && !present)
            root._positionConsumers = root._positionConsumers.concat([consumer])
        else if (!wanted && present)
            root._positionConsumers = root._positionConsumers.filter(item => item !== consumer)
    }
    function watchLyrics(consumer: QtObject, wanted: bool): void {
        if (wanted) LyricsService.subscribe(consumer)
        else LyricsService.unsubscribe(consumer)
    }
    readonly property var _timed: LyricsService.active && LyricsService.matchesActiveTrack
        && LyricsService.status === "ok" ? LyricsService.lyricsLines : []
    readonly property bool _instrumental: root._timed.length > 0 && LyricsMath.isNotice(root._timed)
    readonly property var lines: root._instrumental ? [] : root._timed
    readonly property string lyricsStatus: root._instrumental ? "instrumental"
        : LyricsService.status === "ok" && !LyricsService.matchesActiveTrack ? "loading" : LyricsService.status
    readonly property int lineIndex: root.positionKnown && root.lines.length ? LyricsMath.indexAt(root.lines, root.position) : -1
    readonly property string line: root.lines[root.lineIndex]?.text ?? ""

    Timer {
        interval: 300
        repeat: true
        triggeredOnStart: true
        // The shared lyrics clock already refreshes MPRIS while it has timed lines.
        running: root.playing && root.positionKnown && !root.ytMusic && root._positionConsumers.length > 0
            && !(root._timed.length > 0 && LyricsService.playing)
        onTriggered: root.player?.positionChanged()
    }

    readonly property string _cover: root.enabled && root.dynamicColors && root.hasSession ? MediaArtwork.displaySource : ""
    property var _paletteCache: new Map()
    property var _cachedSwatches: []
    on_CoverChanged: root._cachedSwatches = root._paletteCache.get(root._cover) ?? []
    readonly property color artTint: {
        if (!root._cachedSwatches.length) return IrisStyle.accent
        const ink = IrisStyle.artTintOf(root._cachedSwatches)
        return IrisStyle.light && ink.hslLightness > 0.42
            ? Qt.hsla(ink.hslHue, ink.hslSaturation, 0.34, ink.a) : ink
    }
    ColorQuantizer {
        id: palette
        source: root._cachedSwatches.length ? "" : root._cover
        depth: 2
        rescaleSize: 48
        onColorsChanged: {
            if (!root._cover || !colors.length || root._cachedSwatches.length) return
            if (root._paletteCache.size >= 24) root._paletteCache.delete(root._paletteCache.keys().next().value)
            const swatches = Array.from(colors)
            root._paletteCache.set(root._cover, swatches)
            root._cachedSwatches = swatches
        }
    }
}
