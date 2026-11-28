pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Ryoku.Ui.Singletons as RyokuUi
import qs.modules.common
import qs.modules.iris.components
import qs.modules.iris.style
import qs.ryokuPort.vitals
import qs.services

VitalsTile {
    id: root

    required property var conditions
    required property var today
    required property bool active
    property bool compact: false
    readonly property real d: IrisStyle.density
    readonly property bool knownDaylight: typeof conditions.island?.daylight === "boolean"
    readonly property string code: String(conditions.wCode ?? "")
    readonly property string glyph: knownDaylight ? Icons.getWeatherIcon(code, !conditions.island.daylight) ?? ""
        : code === "113" ? "" : code === "116" ? "cloud" : Icons.getWeatherIcon(code, false) ?? ""
    readonly property color tint: glyph ? IrisStyle.skyLight(glyph) : IrisStyle.accent
    readonly property real current: parseFloat(conditions.temp)
    readonly property real markerPosition: {
        const low = today?.loVal ?? parseFloat(conditions.tempMin)
        const high = today?.hiVal ?? parseFloat(conditions.tempMax)
        const value = conditions.island?.temp ?? current
        if (![low, high, value].every(Number.isFinite) || high < low) return -1
        return high === low ? 0.5 : Math.max(0, Math.min(1, (value - low) / (high - low)))
    }

    title: Translation.tr("Current conditions")
    navigates: false

    function clock(minute): string {
        return RyokuUi.TimeFormat.format(new Date(2000, 0, 1, Math.floor(minute / 60), minute % 60))
    }

    VitalsHeader {
        width: parent.width
        title: root.title
        glyph: "thermostat"
        tint: root.tint
    }
    RowLayout {
        width: parent.width
        spacing: Math.round(8 * root.d)
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Math.round(2 * root.d)
            IrisNumber {
                text: Number.isFinite(root.current) ? Math.round(root.current) + String(root.conditions.temp).slice(-2) : ""
                pixelSize: !root.compact && parent.width >= IrisStyle.typeHero * 3.6 ? IrisStyle.typeDotXL : IrisStyle.typeHero
                weight: IrisStyle.figureWeight
                color: IrisStyle.textStrong
                Accessible.name: root.conditions.temp ?? ""
            }
            IrisText {
                Layout.fillWidth: true
                role: IrisText.Name
                text: root.code === "113" && !root.knownDaylight ? Translation.tr("Clear skies")
                    : root.code ? Weather.describeWeather(root.code, root.conditions.island?.daylight === false) : ""
                textFormat: Text.PlainText
                visible: text.length > 0
                wrapMode: Text.Wrap
            }
            IrisText {
                Layout.fillWidth: true
                role: IrisText.Meta
                text: root.conditions.tempFeelsLike ? Translation.tr("Feels like %1").arg(root.conditions.tempFeelsLike) : ""
                visible: text.length > 0
                wrapMode: Text.Wrap
            }
        }
        WeatherSky {
            Layout.alignment: Qt.AlignVCenter | Qt.AlignRight
            Layout.preferredWidth: Math.min(implicitWidth, parent.width * 0.34)
            glyph: root.glyph
            active: root.active
            visible: glyph.length > 0
        }
    }

    RowLayout {
        id: range
        width: parent.width
        visible: root.markerPosition >= 0
        spacing: Math.round(8 * root.d)
        readonly property var times: [Number.isFinite(root.today?.lowAt) ? Translation.tr("Low near %1").arg(root.clock(root.today.lowAt)) : "",
            Number.isFinite(root.today?.highAt) ? Translation.tr("High near %1").arg(root.clock(root.today.highAt)) : ""].filter(Boolean)
        Accessible.name: Translation.tr("Today’s temperature range: %1 to %2").arg(root.conditions.tempMin ?? "").arg(root.conditions.tempMax ?? "")
        ToolTip.visible: rangeHover.hovered && range.times.length > 0
        ToolTip.text: range.times.join(" · ")
        HoverHandler { id: rangeHover }
        IrisText { role: IrisText.Value; text: root.conditions.tempMin ?? "" }
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Math.max(3, Math.round(5 * root.d))
            radius: height / 2
            color: IrisStyle.tintFill(root.tint)
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.round(9 * root.d)
                height: width
                radius: width / 2
                x: Math.max(0, parent.width - width) * Math.max(0, root.markerPosition)
                color: root.tint
                Behavior on x {
                    enabled: root.active && IrisStyle.motionEnabled
                    NumberAnimation { duration: IrisStyle.morphDuration; easing.type: Easing.BezierSpline; easing.bezierCurve: IrisStyle.morphCurve }
                }
            }
        }
        IrisText { role: IrisText.Value; tone: IrisStyle.textStrong; text: root.conditions.tempMax ?? "" }
    }
}
