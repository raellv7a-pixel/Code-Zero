pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Services.Pipewire
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.pieces
import qs.modules.iris.state
import qs.modules.iris.style
import qs.ryokuPort.vitals
import qs.services

ColumnLayout {
    id: root
    objectName: "media-mixer"

    required property Item island
    required property real plateRadius
    required property bool active

    readonly property real d: IrisStyle.density
    readonly property var sink: Audio.sink
    readonly property var streamNodes: Audio.outputAppNodes
    readonly property var streams: {
        const groups = new Map()
        for (const node of root.streamNodes) {
            if (!node?.ready || !node.audio) continue
            const props = node.properties ?? {}
            const id = String(props["application.id"] ?? "").trim().replace(/\.desktop$/i, "").toLowerCase()
            const name = String(props["application.name"] ?? "").trim().toLowerCase()
            const binary = String(props["application.process.binary"] ?? "").trim().toLowerCase()
            const key = id ? "app:" + id : name ? "name:" + name + "\n" + binary
                : binary ? "binary:" + binary : "node:" + node.id
            const group = groups.get(key)
            if (group) group.push(node)
            else groups.set(key, [node])
        }
        return Array.from(groups.values())
    }

    spacing: Math.round(10 * root.d)

    PwObjectTracker {
        objects: root.active ? (root.sink ? [root.sink, ...root.streamNodes] : root.streamNodes) : []
    }

    VitalsTile {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        title: Translation.tr("Sound output")
        plateRadius: root.plateRadius
        navigates: false

        RowLayout {
            width: parent.width
            VitalsHeader {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Sound output")
                glyph: root.sink ? IrisStyle.soundDeviceGlyph(root.sink, false) : "speaker"
                subtitle: root.sink ? Audio.friendlyDeviceName(root.sink) : ""
                tint: root.island.artTint
            }
            IrisIconButton {
                visible: !!root.sink && IrisPieces.cardIds.includes("sound")
                materialIcon: "speaker_group"
                Accessible.name: Translation.tr("Choose sound output")
                ToolTip.visible: hovered
                ToolTip.text: Accessible.name
                onClicked: {
                    root.island.expanded = false
                    IrisState.bubbleCardRequest = ""
                    IrisState.bubbleCardRequest = "sound"
                }
            }
        }

        VolumeRow {
            readonly property real reported: Number(root.sink?.audio?.volume)
            width: parent.width
            visible: !!root.sink?.ready && Number.isFinite(reported)
            volume: visible ? reported : 0
            ceiling: Math.max(0.01, Audio.ceiling)
            muted: root.sink?.audio?.muted ?? false
            levelName: Translation.tr("Output volume")
            levelObjectName: "media-output-volume"
            onSetVolume: level => {
                if (root.sink?.ready) Audio.setSinkVolume(level)
            }
            onToggleMuted: if (root.sink?.ready) Audio.toggleMute()
        }
        IrisText {
            width: parent.width
            visible: !root.sink?.ready || !Number.isFinite(Number(root.sink?.audio?.volume))
            role: IrisText.Meta
            text: root.sink ? Translation.tr("Output volume unavailable") : Translation.tr("No audio output available")
            wrapMode: Text.Wrap
        }
    }

    VitalsTile {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        title: Translation.tr("Applications")
        plateRadius: root.plateRadius
        navigates: false

        VitalsHeader {
            width: parent.width
            title: Translation.tr("Applications")
            glyph: "apps"
        }
        IrisText {
            width: parent.width
            visible: root.streams.length === 0
            role: IrisText.Meta
            text: Translation.tr("No applications playing audio")
            wrapMode: Text.Wrap
        }
        Repeater {
            model: root.streams
            ColumnLayout {
                id: stream
                required property var modelData
                required property int index
                readonly property var nodes: stream.modelData ?? []
                readonly property var firstNode: stream.nodes[0] ?? null
                readonly property string appName: Audio.appNodeDisplayName(stream.firstNode)
                // The upstream resolver uses the stream's application icon/id/binary and AppSearch's desktop entries.
                readonly property string icon: MprisController.streamIconSource(stream.nodes.find(node =>
                    node?.properties?.["application.icon-name"]) ?? stream.firstNode, "audio-x-generic")
                width: parent.width
                spacing: Math.round(3 * root.d)

                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: Math.round(3 * root.d)
                    Layout.bottomMargin: Math.round(4 * root.d)
                    visible: stream.index > 0
                    implicitHeight: 1
                    color: IrisStyle.hairline
                }
                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: Math.round(6 * root.d)
                    IrisImage {
                        id: streamImage
                        visible: status === Image.Ready
                        source: stream.icon
                        Layout.preferredWidth: Math.round(19 * root.d)
                        Layout.preferredHeight: Layout.preferredWidth
                        decodeWidth: Math.round(19 * root.d)
                        decodeHeight: decodeWidth
                    }
                    MaterialSymbol {
                        visible: !streamImage.visible
                        text: "apps"
                        iconSize: Math.round(16 * root.d)
                        color: IrisStyle.textSecondary
                    }
                    IrisText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        role: IrisText.Name
                        text: stream.nodes.length > 1 ? Translation.tr("%1 · %2 streams").arg(stream.appName).arg(stream.nodes.length) : stream.appName
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                    }
                }
                VolumeRow {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    volume: {
                        let peak = 0
                        for (const node of stream.nodes) peak = Math.max(peak, Number(node?.audio?.volume ?? 0))
                        return peak
                    }
                    muted: stream.nodes.every(node => node?.audio?.muted)
                    levelName: Translation.tr("Volume for %1").arg(stream.appName)
                    levelObjectName: "media-stream-volume"
                    onSetVolume: level => {
                        for (const node of stream.nodes) {
                            if (node?.ready && node.audio) node.audio.volume = level
                        }
                    }
                    onToggleMuted: {
                        const mute = !muted
                        for (const node of stream.nodes) {
                            if (node?.ready && node.audio) node.audio.muted = mute
                        }
                    }
                }
            }
        }
    }

    component VolumeRow: RowLayout {
        id: row
        required property real volume
        required property bool muted
        required property string levelName
        required property string levelObjectName
        property real ceiling: 1
        signal setVolume(real level)
        signal toggleMuted()

        spacing: Math.round(8 * root.d)
        IrisScrubber {
            objectName: row.levelObjectName
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            value: row.volume / row.ceiling
            knob: true
            fillColor: row.muted ? IrisStyle.muted : root.island.artTint
            trackColor: IrisStyle.fillHover
            stepSize: 0.01 / row.ceiling
            Accessible.name: row.levelName
            onMoved: next => row.setVolume(next * row.ceiling)
        }
        IrisText {
            Layout.minimumWidth: Math.round(40 * root.d)
            horizontalAlignment: Text.AlignRight
            role: IrisText.Value
            text: Translation.tr("%1%").arg(Math.round(row.volume * 100))
        }
        IrisIconButton {
            materialIcon: row.muted ? "volume_off" : "volume_up"
            selected: row.muted
            Accessible.name: row.muted ? Translation.tr("Unmute") : Translation.tr("Mute")
            ToolTip.visible: hovered
            ToolTip.text: Accessible.name
            onClicked: row.toggleMuted()
        }
    }
}
