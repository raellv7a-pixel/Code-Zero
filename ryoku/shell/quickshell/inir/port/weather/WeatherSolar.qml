pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Ryoku.Ui.Singletons as RyokuUi
import qs.modules.common.widgets
import qs.modules.iris.style
import qs.services

ColumnLayout {
    id: root

    required property var cycle
    required property bool active
    readonly property real d: IrisStyle.density
    readonly property real rise: Number.isFinite(cycle?.sunrise) ? cycle.sunrise : -1
    readonly property real set: Number.isFinite(cycle?.sunset) ? cycle.sunset : -1
    readonly property bool valid: rise >= 0 && set > rise && set < 1440
    readonly property bool canLocateSun: valid && Number.isFinite(cycle?.offset)
    readonly property int minute: {
        if (!root.active || !root.canLocateSun) return -1
        root.tick
        const local = new Date(Date.now() + root.cycle.offset * 1000)
        return local.toISOString().slice(0, 10) === root.cycle.date ? local.getUTCHours() * 60 + local.getUTCMinutes() : -1
    }
    readonly property bool daylight: minute >= rise && minute < set
    readonly property real progress: daylight ? (minute - rise) / (set - rise) : 0
    property int tick: 0

    spacing: Math.round(6 * d)
    visible: valid

    function clock(minute): string {
        return RyokuUi.TimeFormat.format(new Date(2000, 0, 1, Math.floor(minute / 60), minute % 60))
    }

    Timer {
        running: root.visible && root.active && root.canLocateSun
        interval: 60000
        repeat: true
        onTriggered: root.tick++
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: 6 * root.d
        Text {
            Layout.fillWidth: true
            text: Translation.tr("Sun path")
            font.family: IrisStyle.fontMain
            font.pixelSize: IrisStyle.typeHeadline
            font.weight: IrisStyle.weight(Font.DemiBold)
            color: IrisStyle.textStrong
        }
        Text {
            text: root.minute >= 0 && !root.daylight ? Translation.tr("Night") : ""
            visible: text.length > 0
            font.family: IrisStyle.fontMain
            font.pixelSize: IrisStyle.typeMeta
            color: IrisStyle.textSecondary
        }
    }

    Item {
        id: arc
        Layout.fillWidth: true
        implicitHeight: Math.round(56 * root.d)
        readonly property real inset: 12 * root.d
        readonly property real baseY: height - 8 * root.d
        readonly property real topY: -height * 0.5
        property real marker: root.progress

        Behavior on marker {
            enabled: root.active && IrisStyle.motionEnabled
            NumberAnimation { duration: IrisStyle.morphDuration; easing.type: IrisStyle.feedbackEasing }
        }

        Rectangle {
            x: arc.inset
            y: arc.baseY
            width: Math.max(0, arc.width - 2 * arc.inset)
            height: 1
            color: IrisStyle.fillHover
        }
        Shape {
            anchors.fill: parent
            ShapePath {
                fillColor: "transparent"
                strokeColor: root.daylight ? IrisStyle.accent : IrisStyle.textTertiary
                strokeWidth: Math.max(1, 1.4 * root.d)
                strokeStyle: ShapePath.DashLine
                dashPattern: [2, 3]
                startX: arc.inset
                startY: arc.baseY
                PathQuad { x: arc.width - arc.inset; y: arc.baseY; controlX: arc.width / 2; controlY: arc.topY }
            }
        }
        MaterialSymbol {
            visible: root.daylight
            text: "clear_day"
            iconSize: 18 * root.d
            fill: 1
            color: IrisStyle.accent
            x: arc.inset + (arc.width - 2 * arc.inset) * arc.marker - width / 2
            y: arc.baseY + 2 * (arc.topY - arc.baseY) * arc.marker * (1 - arc.marker) - height / 2
        }
        MaterialSymbol {
            visible: root.minute >= 0 && !root.daylight
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 12 * root.d
            text: "bedtime"
            iconSize: 16 * root.d
            color: IrisStyle.textSecondary
        }
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: 6 * root.d
        TimeLabel { label: Translation.tr("Sunrise"); minute: root.rise }
        Item { Layout.fillWidth: true }
        TimeLabel { label: Translation.tr("Sunset"); minute: root.set; end: true }
    }
    Text {
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignHCenter
        text: Translation.tr("%1 h %2 min of daylight").arg(Math.floor((root.set - root.rise) / 60)).arg((root.set - root.rise) % 60)
        font.family: IrisStyle.fontMain
        font.pixelSize: IrisStyle.typeMeta
        color: IrisStyle.textSecondary
    }

    component TimeLabel: ColumnLayout {
        required property string label
        required property int minute
        property bool end: false
        spacing: 0
        Text {
            Layout.alignment: parent.end ? Qt.AlignRight : Qt.AlignLeft
            text: parent.label
            font.family: IrisStyle.fontMain
            font.pixelSize: IrisStyle.typeCaption
            color: IrisStyle.textSecondary
        }
        Text {
            Layout.alignment: parent.end ? Qt.AlignRight : Qt.AlignLeft
            text: parent.minute >= 0 ? root.clock(parent.minute) : ""
            font.family: IrisStyle.fontMain
            font.pixelSize: IrisStyle.typeLabel
            font.features: ({ tnum: 1 })
            color: IrisStyle.textStrong
        }
    }
}
