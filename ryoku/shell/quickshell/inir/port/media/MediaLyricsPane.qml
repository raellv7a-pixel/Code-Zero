pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style
import qs.ryokuPort.vitals
import qs.services

Item {
    id: root
    objectName: "media-lyrics"

    required property Item island
    required property real plateRadius

    readonly property real d: IrisStyle.density
    readonly property int padding: Math.round(10 * root.d)
    readonly property var lines: IslandMediaState.lines
    readonly property bool hasLyrics: IslandMediaState.hasSession && IslandMediaState.lyricsStatus === "ok" && root.lines.length > 0
    readonly property int lineIndex: root.hasLyrics && IslandMediaState.positionKnown ? IslandMediaState.lineIndex : -1
    readonly property string statusText: {
        if (!IslandMediaState.hasSession) return Translation.tr("Play something with words")
        switch (IslandMediaState.lyricsStatus) {
        case "instrumental": return Translation.tr("Instrumental")
        case "offline": return Translation.tr("Lyrics need an internet connection")
        case "no_info": return Translation.tr("Track details are needed to find lyrics")
        case "not_found": return Translation.tr("No lyrics for this song")
        case "error": return Translation.tr("Lyrics unavailable")
        default: return Translation.tr("Looking for lyrics")
        }
    }
    property bool following: true

    implicitHeight: root.hasLyrics ? Math.round(405 * root.d) : header.implicitHeight + empty.implicitHeight + 3 * root.padding

    onLineIndexChanged: {
        if (root.following && root.lineIndex < 0) lyricsList.positionViewAtBeginning()
    }
    onLinesChanged: root.following = true

    IrisPlate {
        anchors.fill: parent
        radius: root.plateRadius
        color: IrisStyle.fillQuiet
    }
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.padding
        spacing: root.padding

        RowLayout {
            id: header
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            VitalsHeader {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Lyrics")
                glyph: "lyrics"
                subtitle: root.hasLyrics && !IslandMediaState.positionKnown ? Translation.tr("Playback position unavailable") : ""
                tint: root.island.artTint
            }
            IrisIconButton {
                visible: root.hasLyrics && root.lineIndex >= 0
                selected: root.following
                materialIcon: "my_location"
                Accessible.name: Translation.tr("Follow lyrics")
                ToolTip.visible: hovered
                ToolTip.text: Accessible.name
                onClicked: root.following = !root.following
            }
        }

        IrisText {
            id: empty
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: !root.hasLyrics
            role: IrisText.Meta
            text: root.statusText
            wrapMode: Text.Wrap
        }
        ListView {
            id: lyricsList
            objectName: "media-lyrics-lines"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: 1
            visible: root.hasLyrics
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            spacing: Math.round(3 * root.d)
            model: root.hasLyrics ? root.lines : []
            currentIndex: root.following ? root.lineIndex : -1
            highlight: Item {}
            highlightMoveDuration: IrisStyle.duration(220)
            highlightMoveVelocity: -1
            highlightRangeMode: ListView.ApplyRange
            preferredHighlightBegin: height * 0.40
            preferredHighlightEnd: height * 0.60
            onMovementStarted: if (dragging || flicking) root.following = false
            ScrollBar.vertical: IrisScrollBar {
                id: lyricScroll
                onPressedChanged: if (pressed) root.following = false
            }

            delegate: Item {
                id: line
                required property var modelData
                required property int index
                readonly property bool current: index === root.lineIndex
                readonly property real inset: Math.round(8 * root.d)
                width: Math.max(0, lyricsList.width - lyricScroll.implicitWidth)
                height: lineText.implicitHeight + 2 * line.inset

                Rectangle {
                    anchors.fill: parent
                    radius: Math.min(root.plateRadius, IrisStyle.radiusSmall)
                    color: line.current ? IrisStyle.tintFill(root.island.artTint) : "transparent"
                }
                IrisText {
                    id: lineText
                    x: line.inset
                    y: line.inset
                    width: Math.max(0, parent.width - 2 * line.inset)
                    text: line.modelData.text || "♪"
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: line.current ? IrisStyle.text : line.index < root.lineIndex ? IrisStyle.textTertiary : IrisStyle.textSecondary
                    Behavior on color { ColorAnimation { duration: IrisStyle.duration(160) } }
                    font.weight: IrisStyle.weight(line.current ? Font.Bold : Font.Normal)
                }
            }
        }
    }
}
