pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style
import qs.services

GridLayout {
    id: root

    required property var conditions
    required property var forecast
    required property var air
    required property bool active
    property bool atmosphere: false
    readonly property real d: IrisStyle.density
    readonly property var entries: {
        if (root.atmosphere) {
            return [
                { glyph: "speed", label: Translation.tr("Pressure"), value: root.conditions?.press,
                    detail: root.forecast?.pressureTrend === "rising" ? Translation.tr("Rising")
                        : root.forecast?.pressureTrend === "falling" ? Translation.tr("Falling") : "" },
                { glyph: "visibility", label: Translation.tr("Visibility"), value: root.conditions?.visib },
                { glyph: "rainy", label: Translation.tr("Daily precipitation"), value: root.forecast?.today?.precip },
                { glyph: "airwave", label: Translation.tr("Air quality"), value: root.air?.available ? root.air.aqi + " " + root.air.scale : "",
                    detail: root.air?.label }
            ].filter(metric => metric.value)
        }
        const metrics = [
            { glyph: "humidity_percentage", label: Translation.tr("Humidity"), value: root.conditions?.humidity,
                level: Number.isFinite(root.forecast?.humidity) ? root.forecast.humidity / 100 : null },
            { glyph: "air", label: Translation.tr("Wind"), value: root.conditions?.wind,
                detail: root.conditions?.windDir, direction: root.forecast?.windDegrees },
            { glyph: "wb_sunny", label: Translation.tr("UV index"), value: root.conditions?.uv,
                detail: Number.isFinite(root.forecast?.uv) ? root.uvLabel(root.forecast.uv) : "",
                level: Number.isFinite(root.forecast?.uv) ? root.forecast.uv / 11 : null }
        ]
        const chance = root.forecast?.today?.chance
        if (Number.isFinite(chance))
            metrics.unshift({ glyph: "water_drop", label: root.forecast.rainOnly ? Translation.tr("Rain today") : Translation.tr("Precipitation today"),
                value: Translation.tr("%1%").arg(chance), level: chance / 100 })
        return metrics.filter(metric => metric.value)
    }
    readonly property int maxColumns: root.atmosphere ? 4 : 2

    columns: Math.max(1, Math.min(root.maxColumns, Math.floor(width / (140 * Math.max(root.d, IrisStyle.typeScale)))))
    columnSpacing: Math.round(12 * d)
    rowSpacing: Math.round(10 * d)

    function uvLabel(value): string {
        return Translation.tr(value < 3 ? "Low" : value < 6 ? "Moderate" : value < 8 ? "High" : value < 11 ? "Very high" : "Extreme")
    }

    Repeater {
        model: root.entries.length
        RowLayout {
            id: metric
            required property int index
            readonly property var modelData: root.entries[metric.index] ?? {}
            readonly property bool dial: Number.isFinite(metric.modelData.direction)
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: 1
            spacing: Math.round(6 * root.d)
            Rectangle {
                Layout.preferredWidth: Math.round(26 * root.d)
                Layout.preferredHeight: Layout.preferredWidth
                Layout.alignment: Qt.AlignTop
                color: IrisStyle.fillQuiet
                radius: IrisStyle.capsule(height)
                border.width: metric.dial ? 1 : 0
                border.color: IrisStyle.fillHover
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: metric.dial ? "navigation" : (metric.modelData.glyph ?? "")
                    iconSize: 14 * root.d
                    color: IrisStyle.accent
                    fill: metric.dial ? 1 : 0
                    rotation: metric.dial ? metric.modelData.direction : 0
                    Behavior on rotation {
                        enabled: root.active && IrisStyle.motionEnabled
                        RotationAnimation { direction: RotationAnimation.Shortest; duration: IrisStyle.morphDuration }
                    }
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 0
                IrisText {
                    Layout.fillWidth: true
                    role: IrisText.Detail
                    text: metric.modelData.label ?? ""
                    wrapMode: Text.Wrap
                }
                IrisText {
                    Layout.fillWidth: true
                    role: IrisText.Value
                    tone: IrisStyle.textStrong
                    text: [metric.modelData.value, metric.modelData.detail].filter(Boolean).join(" · ")
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                }
                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: Math.round(3 * root.d)
                    implicitHeight: Math.max(2, Math.round(3 * root.d))
                    visible: Number.isFinite(metric.modelData.level)
                    radius: height / 2
                    color: IrisStyle.fillHover
                    Rectangle {
                        width: parent.width * (Number.isFinite(metric.modelData.level) ? Math.max(0, Math.min(1, metric.modelData.level)) : 0)
                        height: parent.height
                        radius: parent.radius
                        color: IrisStyle.accent
                        Behavior on width {
                            enabled: root.active && IrisStyle.motionEnabled
                            NumberAnimation { duration: IrisStyle.morphDuration; easing.type: IrisStyle.feedbackEasing }
                        }
                    }
                }
            }
        }
    }
}
