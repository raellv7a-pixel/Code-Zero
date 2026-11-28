pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style
import qs.ryokuPort.vitals
import qs.services

ColumnLayout {
    id: root
    objectName: "media-center"

    required property Item island
    required property bool pageActive
    required property real availableHeight
    required property real plateRadius

    property string section: "now"
    readonly property real d: IrisStyle.density
    readonly property real scaleForLayout: Math.max(root.d, IrisStyle.typeScale)
    readonly property int gap: Math.round(10 * root.d)
    readonly property int inset: Math.round(6 * root.d)
    readonly property bool wide: width - 2 * inset >= 540 * root.scaleForLayout
    readonly property var blocks: Array.from(Config.options?.iris?.bar?.mediaBlocks ?? ["player", "timeline", "transport", "players", "levels"])
    readonly property bool showSessions: root.blocks.includes("players")
    readonly property bool showLevels: root.blocks.includes("levels")
    readonly property bool showPlayer: root.blocks.some(block => block === "player" || block === "timeline" || block === "transport")
    readonly property bool wantsLyrics: root.pageActive && root.section === "lyrics" && IslandMediaState.hasSession
    readonly property bool wantsPosition: root.pageActive && root.section === "now" && IslandMediaState.hasSession
        && (root.blocks.includes("timeline") || root.blocks.includes("transport"))

    spacing: root.gap
    readonly property real heightLimit: Math.min(root.availableHeight, Math.round(530 * root.d))

    onWantsPositionChanged: IslandMediaState.watchPosition(root, root.wantsPosition)
    onWantsLyricsChanged: IslandMediaState.watchLyrics(root, root.wantsLyrics)
    onPageActiveChanged: {
        if (root.pageActive)
            root.section = "now"
    }
    onSectionChanged: {
        scroll.cancelFlick()
        scroll.contentY = 0
    }
    Component.onCompleted: {
        IslandMediaState.watchPosition(root, root.wantsPosition)
        IslandMediaState.watchLyrics(root, root.wantsLyrics)
    }
    Component.onDestruction: {
        IslandMediaState.watchPosition(root, false)
        IslandMediaState.watchLyrics(root, false)
    }

    GridLayout {
        id: header
        Layout.fillWidth: true
        Layout.leftMargin: root.inset
        Layout.rightMargin: root.inset
        columns: root.wide ? 2 : 1
        columnSpacing: root.gap
        rowSpacing: Math.round(6 * root.d)

        VitalsHeader {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: root.wide ? 4 : 1
            title: Translation.tr("Media Center")
            glyph: "music_note"
            tint: root.island.artTint
            prominent: true
        }
        IrisSegmented {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: root.wide ? 6 : 1
            accessibleName: Translation.tr("Media Center")
            glyphOnly: width < 220 * root.scaleForLayout
            pictured: root.wide && width >= 275 * root.scaleForLayout
            // IrisSegmented translates option labels itself.
            options: [
                { value: "now", label: "Now playing", glyph: "play_circle" },
                { value: "lyrics", label: "Lyrics", glyph: "lyrics" },
                { value: "mixer", label: "Mixer", glyph: "tune" }
            ]
            current: root.section
            onPicked: value => root.section = value
        }
    }

    Item {
        id: body
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        Layout.preferredHeight: Math.max(0, Math.min(implicitHeight, root.heightLimit - header.implicitHeight - root.spacing))
        implicitHeight: root.section === "lyrics" ? lyrics.item?.implicitHeight ?? 0 : scroll.contentHeight

        Flickable {
            id: scroll
            anchors.fill: parent
            visible: root.section !== "lyrics"
            contentWidth: width
            contentHeight: root.section === "now" ? overview.implicitHeight : mixer.item?.implicitHeight ?? 0
            clip: true
            interactive: contentHeight > height + 1
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            ScrollBar.vertical: IrisScrollBar {}

            GridLayout {
                id: overview
                x: root.inset
                width: Math.max(0, scroll.width - 2 * root.inset)
                visible: root.section === "now"
                columns: root.wide && root.showPlayer && (root.showSessions || root.showLevels) ? 2 : 1
                columnSpacing: root.gap
                rowSpacing: root.gap

                MediaPlayerPane {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: overview.columns === 2 ? 62 : 1
                    Layout.alignment: Qt.AlignTop
                    visible: root.showPlayer
                    island: root.island
                    plateRadius: root.plateRadius
                    blocks: root.blocks
                    active: root.pageActive && root.section === "now"
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: overview.columns === 2 ? 38 : 1
                    Layout.alignment: Qt.AlignTop
                    visible: root.showSessions || root.showLevels
                    columns: 1
                    rowSpacing: root.gap

                    VitalsTile {
                        objectName: "media-sessions"
                        Layout.row: Math.max(0, root.blocks.indexOf("players"))
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: root.showSessions
                        title: Translation.tr("Sessions")
                        plateRadius: root.plateRadius
                        navigates: false

                        VitalsHeader {
                            width: parent.width
                            title: Translation.tr("Sessions")
                            glyph: "devices"
                        }
                        IrisText {
                            width: parent.width
                            visible: sessions.count === 0
                            role: IrisText.Meta
                            text: Translation.tr("No media sessions")
                            wrapMode: Text.Wrap
                        }
                        Repeater {
                            id: sessions
                            model: root.section === "now" && root.showSessions
                                ? MprisController.displayPlayers : []
                            IrisButton {
                                id: session
                                required property var modelData
                                readonly property string appName: MprisController.playerDisplayName(modelData)
                                readonly property string track: String(MprisController.titleOf(modelData) ?? "")
                                readonly property string appIcon: {
                                    const desktopId = String(modelData?.desktopEntry ?? "").replace(/\.desktop$/, "")
                                    const bus = String(modelData?.dbusName ?? "").replace("org.mpris.MediaPlayer2.", "")
                                    return AppSearch.appIdentity([desktopId, appName, bus], "audio-x-generic").icon
                                }
                                width: parent.width
                                implicitHeight: sessionLabel.implicitHeight + Math.round(12 * root.d)
                                quiet: true
                                selected: modelData === root.island.player
                                Accessible.name: Translation.tr("Control %1").arg(appName)
                                onClicked: if (modelData) MprisController.setActivePlayer(modelData)

                                RowLayout {
                                    id: sessionLabel
                                    anchors.fill: parent
                                    anchors.leftMargin: Math.round(6 * root.d)
                                    anchors.rightMargin: Math.round(6 * root.d)
                                    spacing: Math.round(8 * root.d)

                                    Item {
                                        Layout.preferredWidth: Math.round(20 * root.d)
                                        Layout.preferredHeight: Layout.preferredWidth
                                        IrisImage {
                                            id: appImage
                                            anchors.fill: parent
                                            visible: status === Image.Ready
                                            source: session.appIcon
                                            decodeWidth: Math.round(20 * root.d)
                                            decodeHeight: decodeWidth
                                        }
                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            visible: !appImage.visible
                                            text: "apps"
                                            color: IrisStyle.textSecondary
                                            iconSize: Math.round(17 * root.d)
                                        }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: Math.round(2 * root.d)
                                        IrisText {
                                            Layout.fillWidth: true
                                            role: IrisText.Name
                                            text: session.appName
                                            elide: Text.ElideRight
                                            textFormat: Text.PlainText
                                        }
                                        IrisText {
                                            Layout.fillWidth: true
                                            visible: session.track.length > 0 && session.track !== session.appName
                                            role: IrisText.Meta
                                            text: session.track
                                            elide: Text.ElideRight
                                            textFormat: Text.PlainText
                                        }
                                    }
                                    MaterialSymbol {
                                        text: session.modelData?.isPlaying ? "graphic_eq" : session.selected ? "check" : "pause"
                                        color: session.selected ? root.island.artTint : IrisStyle.subtext
                                        iconSize: Math.round(16 * root.d)
                                    }
                                }
                            }
                        }
                    }

                    VitalsTile {
                        Layout.row: Math.max(0, root.blocks.indexOf("levels"))
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: root.showLevels
                        title: Translation.tr("Sound output")
                        plateRadius: root.plateRadius
                        onPicked: root.section = "mixer"
                        RowLayout {
                            width: parent.width
                            VitalsHeader {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                glyph: "tune"
                                title: Translation.tr("Sound output")
                                subtitle: Audio.sink ? Audio.friendlyDeviceName(Audio.sink) : Translation.tr("No audio output available")
                            }
                            MaterialSymbol {
                                text: "chevron_right"
                                color: IrisStyle.subtext
                                iconSize: Math.round(16 * root.d)
                            }
                        }
                    }
                }

                VitalsTile {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: !root.showPlayer && !root.showSessions && !root.showLevels
                    title: Translation.tr("No playback blocks enabled")
                    plateRadius: root.plateRadius
                    navigates: false
                    VitalsHeader {
                        width: parent.width
                        glyph: "music_off"
                        title: Translation.tr("No playback blocks enabled")
                    }
                }
            }

            Loader {
                id: mixer
                x: root.inset
                width: Math.max(0, scroll.width - 2 * root.inset)
                active: root.section === "mixer"
                sourceComponent: MediaMixerPane {
                    island: root.island
                    plateRadius: root.plateRadius
                    active: root.pageActive
                }
            }
        }

        Loader {
            id: lyrics
            anchors.fill: parent
            anchors.leftMargin: root.inset
            anchors.rightMargin: root.inset
            active: root.section === "lyrics"
            sourceComponent: MediaLyricsPane {
                island: root.island
                plateRadius: root.plateRadius
            }
        }
    }
}
