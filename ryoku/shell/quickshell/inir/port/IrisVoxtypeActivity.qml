// SPDX-License-Identifier: GPL-3.0-only
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.ryokuPort
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style

Item {
    id: root

    required property bool presented
    property bool vertical: false
    property bool rightEdge: false
    property bool interactive: presented

    readonly property real d: IrisStyle.density
    readonly property string phase: IrisVoxtype.phase
    readonly property bool listening: phase === "recording"
    readonly property bool processing: phase === "transcribing"
    readonly property bool failed: phase === "error"
    readonly property bool canDiagnose: root.interactive && root.failed
    readonly property string status: {
        switch (root.phase) {
        case "recording": return Translation.tr("Listening…")
        case "transcribing": return Translation.tr("Transcribing…")
        case "success": return Translation.tr("Voice typing complete")
        case "error": return IrisVoxtype.error || Translation.tr("Voice typing failed")
        default: return ""
        }
    }
    readonly property string elapsedText: {
        if (!root.presented || !root.listening) return ""
        const seconds = Math.max(0, Math.floor(IrisVoxtype.elapsed))
        return String(Math.floor(seconds / 60)).padStart(2, "0") + ":" + String(seconds % 60).padStart(2, "0")
    }
    readonly property color ink: root.failed || root.listening ? IrisStyle.danger
        : root.phase === "success" ? IrisStyle.success : IrisStyle.accent

    implicitWidth: contents.implicitWidth
    implicitHeight: contents.implicitHeight
    Accessible.role: root.canDiagnose ? Accessible.Button : Accessible.StaticText
    Accessible.name: root.canDiagnose ? Translation.tr("Open voice typing diagnostics") : root.status
    Accessible.description: root.canDiagnose ? root.status : root.elapsedText
    Accessible.onPressAction: if (root.canDiagnose) IrisVoxtype.openSettings(true)

    TapHandler {
        enabled: root.canDiagnose
        gesturePolicy: TapHandler.ReleaseWithinBounds
        onTapped: IrisVoxtype.openSettings(true)
    }
    HoverHandler {
        enabled: root.canDiagnose
        cursorShape: Qt.PointingHandCursor
    }

    GridLayout {
        id: contents
        anchors.fill: parent
        columns: root.vertical ? 1 : 4
        columnSpacing: Math.round(7 * root.d)
        rowSpacing: Math.round(5 * root.d)

        MaterialSymbol {
            id: stateGlyph
            Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
            text: root.listening ? "mic" : root.processing ? "progress_activity"
                : root.failed ? "error" : "check_circle"
            iconSize: Math.round(17 * root.d)
            fill: 1
            color: root.ink
            RotationAnimation on rotation {
                running: root.visible && root.presented && root.processing && IrisStyle.duration(1000) > 0
                from: 0
                to: 360
                duration: Math.max(1, IrisStyle.duration(1000))
                loops: Animation.Infinite
                onStopped: stateGlyph.rotation = 0
            }
        }

        Item {
            // Keep the icons upright on a side bar; only the error copy reads along its edge.
            visible: !root.vertical || root.failed
            Layout.fillWidth: !root.vertical
            Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
            implicitWidth: root.vertical ? statusText.implicitHeight : textLength
            implicitHeight: root.vertical ? textLength : statusText.implicitHeight
            readonly property real textLength: Math.min(statusText.implicitWidth, Math.round(208 * root.d))

            IrisText {
                id: statusText
                anchors.centerIn: parent
                width: root.vertical ? parent.height : parent.width
                rotation: root.vertical ? (root.rightEdge ? 90 : -90) : 0
                text: root.status
                textFormat: Text.PlainText
                role: IrisText.Meta
                font.weight: IrisStyle.weight(Font.Medium)
                elide: Text.ElideRight
                color: root.failed ? root.ink : IrisStyle.text
            }
        }

        Item {
            id: wave
            readonly property int bars: 16
            readonly property real cross: Math.round(16 * root.d)
            readonly property real pitch: Math.max(3, Math.round(4 * root.d))
            readonly property bool shown: root.listening && IrisVoxtype.showWaveform && IrisStyle.motionEnabled
            readonly property var samples: root.presented && shown ? IrisVoxtype.waveform : null
            visible: shown
            Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
            implicitWidth: root.vertical ? cross : bars * pitch
            implicitHeight: root.vertical ? bars * pitch : cross

            Repeater {
                model: wave.samples ? wave.bars : 0
                Rectangle {
                    required property int index
                    // The newest samples end at the right (or bottom); the unfilled history stays silent.
                    readonly property real level: wave.samples?.[wave.samples.length - wave.bars + index] ?? 0
                    readonly property real stroke: Math.max(2, wave.pitch - 2)
                    readonly property real amplitude: Math.max(stroke, Math.round(level * wave.cross))
                    width: root.vertical ? amplitude : stroke
                    height: root.vertical ? stroke : amplitude
                    x: root.vertical ? Math.round((wave.width - width) / 2) : index * wave.pitch
                    y: root.vertical ? index * wave.pitch : Math.round((wave.height - height) / 2)
                    radius: stroke / 2
                    color: root.ink
                    opacity: 0.42 + 0.58 * index / (wave.bars - 1)
                }
            }
        }

        IrisNumber {
            visible: root.listening
            Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
            text: root.elapsedText
            pixelSize: root.vertical ? Math.min(IrisStyle.typeMeta, 10 * root.d) : IrisStyle.typeMeta
            weight: IrisStyle.figureWeight
            color: IrisStyle.textSecondary
        }

        MaterialSymbol {
            visible: root.failed
            Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
            text: "troubleshoot"
            iconSize: Math.round(15 * root.d)
            color: IrisStyle.textSecondary
        }
    }
}
