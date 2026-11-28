pragma ComponentBehavior: Bound

import QtQuick
import qs.modules.common.widgets
import qs.modules.iris.style

Item {
    id: root

    required property string glyph
    required property bool active
    readonly property real d: IrisStyle.density
    readonly property color tint: IrisStyle.skyLight(root.glyph)
    readonly property bool partly: root.glyph.startsWith("partly_cloudy")
    readonly property bool night: root.glyph === "bedtime" || root.glyph === "partly_cloudy_night"
    readonly property bool sun: root.glyph === "clear_day" || root.glyph === "partly_cloudy_day"
    readonly property bool fog: root.glyph === "foggy"
    readonly property bool storm: root.glyph === "thunderstorm"
    readonly property bool snow: root.glyph.includes("snow") || root.glyph === "weather_hail"
    readonly property bool wet: root.storm || root.snow || root.glyph === "rainy"
    readonly property bool cloudy: root.partly || root.wet || root.fog || root.glyph === "cloud"
    readonly property real wave: Math.sin(root.phase * 2 * Math.PI)
    property real phase: 0

    implicitWidth: Math.round(96 * root.d)
    implicitHeight: Math.round(86 * root.d)
    clip: true

    NumberAnimation on phase {
        running: root.active && root.visible && IrisStyle.motionEnabled && root.glyph.length > 0
        loops: Animation.Infinite
        duration: IrisStyle.duration(7200)
        from: 0; to: 1
        onStopped: root.phase = 0
    }

    component SkyMark: MaterialSymbol {
        property real dx: 0
        property real dy: 0
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: dx * root.d
        anchors.verticalCenterOffset: dy * root.d
        color: root.tint
    }

    SkyMark {
        visible: root.sun || root.night
        dx: root.partly ? -14 : 0
        dy: root.partly ? -10 : 0
        text: root.night ? "bedtime" : "clear_day"
        iconSize: Math.min(widthLimit, (root.partly ? 40 : 57) * root.d)
        readonly property real widthLimit: root.width * 0.72
        fill: 1
        rotation: root.sun ? root.wave * 9 : root.wave * 3
        opacity: root.partly ? 0.82 : 1
    }
    Repeater {
        model: root.night ? 3 : 0
        SkyMark {
            required property int index
            text: "star"
            iconSize: (index === 1 ? 10 : 7) * root.d
            dx: [20, 28, 32][index] - (root.partly ? 10 : 0)
            dy: [-21, -13, -23][index]
            fill: 1
            opacity: 0.65 + 0.24 * Math.sin((root.phase + index / 3) * Math.PI * 2)
        }
    }
    SkyMark {
        visible: root.cloudy
        dx: (root.partly ? 9 : 0) + 3 * root.wave
        dy: root.partly ? 7 : root.wet || root.fog ? -9 : 0
        text: "cloud"
        iconSize: (root.partly ? 46 : 54) * root.d
        fill: 1
        color: root.partly ? IrisStyle.text : root.tint
    }
    Repeater {
        model: root.wet && !root.storm ? 4 : 0
        Rectangle {
            required property int index
            readonly property real progress: (root.phase * 2 + index / 4) % 1
            width: (root.snow ? 3.4 : 2) * root.d
            height: (root.snow ? 3.4 : 8) * root.d
            radius: width / 2
            x: parent.width / 2 + ((index - 1.5) * 8 - progress * 3) * root.d
            y: parent.height / 2 + (8 + 19 * progress) * root.d
            rotation: root.snow ? 0 : 21
            color: root.tint
            opacity: 0.65 * Math.sin(Math.PI * progress)
        }
    }
    SkyMark {
        visible: root.storm
        text: "bolt"
        dx: 8
        dy: 17
        iconSize: 27 * root.d
        fill: 1
        opacity: 0.70 + 0.30 * Math.pow(Math.max(0, root.wave), 3)
    }
    Repeater {
        model: root.fog ? 3 : 0
        Rectangle {
            required property int index
            width: (32 - index * 5) * root.d
            height: Math.max(1, 2 * root.d)
            radius: height / 2
            x: (parent.width - width) / 2 + Math.sin((root.phase + index / 3) * 2 * Math.PI) * 6 * root.d
            y: parent.height / 2 + (12 + index * 6) * root.d
            color: root.tint
            opacity: 0.8 - 0.12 * index
        }
    }
    SkyMark {
        visible: root.glyph.length > 0 && !root.cloudy && !root.sun && !root.night
        text: root.glyph
        iconSize: 54 * root.d
    }
}
