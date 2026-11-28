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

    required property bool pageActive
    required property real availableHeight
    required property real plateRadius
    readonly property real d: IrisStyle.density
    readonly property int gap: Math.round(10 * d)
    readonly property int inset: Math.round(6 * d)
    readonly property bool wide: width - 2 * inset >= 580 * Math.max(d, IrisStyle.typeScale)
    readonly property var conditions: Weather.data
    readonly property var forecast: conditions?.island
    readonly property var days: forecast?.days ?? []
    readonly property var hours: forecast?.hours ?? []
    readonly property bool ready: Weather.enabled && Weather.hasData && Number.isFinite(parseFloat(conditions?.temp))
    readonly property bool offline: Network.effectiveConnectivity === "none" || Network.effectiveConnectivity === "portal"
    readonly property string attribution: [
        forecast?.provider ? Translation.tr("Weather data: %1").arg(forecast.provider) : "",
        Weather.airQuality.available ? Translation.tr("Air quality: %1").arg("CAMS / Open-Meteo") : ""
    ].filter(Boolean).join(" · ")
    property string section: "overview"
    readonly property var notices: root.weatherNotices()
    readonly property string status: {
        if (!Weather.enabled) return Translation.tr("Weather is off")
        if (!root.ready) {
            if (Weather.loading) return Translation.tr("Fetching the forecast…")
            if (root.offline) return Translation.tr("No connection · forecast unavailable")
            return Translation.tr("Forecast unavailable. Try refreshing.")
        }
        if (Weather.refreshFailed && !Weather.loading)
            return Translation.tr("Refresh failed · last updated %1").arg(Weather.updatedLabel)
        if (root.offline) return Translation.tr("Offline · %1").arg(Weather.updatedLabel)
        if (Weather.stale) return Translation.tr("Saved forecast · %1").arg(Weather.updatedLabel)
        return Translation.tr("Updated %1").arg(Weather.updatedLabel)
    }

    implicitHeight: Math.max(0, Math.min(root.availableHeight, 535 * d,
        header.implicitHeight + body.implicitHeight + footer.implicitHeight + 2 * root.spacing))
    spacing: gap
    onPageActiveChanged: if (pageActive) section = "overview"

    function weatherNotices(): var {
        if (!root.ready || Weather.stale || Weather.refreshFailed || root.offline || !root.forecast) return []
        const result = []
        const start = Date.parse(String(root.hours[0]?.key ?? "").slice(0, 16) + "Z")
        const delta = String(root.conditions?.temp ?? "").endsWith("°F") ? 14 : 8
        let rain = null, warmer = false, coldNight = false
        for (const slot of root.hours) {
            const step = (Date.parse(String(slot.key).slice(0, 16) + "Z") - start) / 3600000
            if (!(step >= 0 && step <= 12)) continue
            if (step <= 3 && Number.isFinite(slot.chance) && (rain === null || slot.chance > rain)) rain = slot.chance
            if (!Number.isFinite(slot.temp) || !Number.isFinite(root.forecast.temp)) continue
            warmer = warmer || (slot.isNight === false && slot.temp - root.forecast.temp >= delta)
            coldNight = coldNight || (slot.isNight === true && root.forecast.temp - slot.temp >= delta)
        }
        if (rain !== null && rain >= 60)
            result.push({ glyph: "rainy", label: (root.forecast.rainOnly ? Translation.tr("Rain possible in the next few hours · %1%")
                : Translation.tr("Precipitation possible in the next few hours · %1%")).arg(rain) })
        if (root.forecast.windKmh >= 50)
            result.push({ glyph: "air", label: Translation.tr("Strong winds now") })
        if (root.forecast.uv >= 6)
            result.push({ glyph: "wb_sunny", label: Translation.tr("UV is high now · %1").arg(root.forecast.uv) })
        if (warmer) result.push({ glyph: "thermostat", label: Translation.tr("Significantly warmer in the next 12 hours") })
        if (coldNight) result.push({ glyph: "bedtime", label: Translation.tr("Significantly cooler tonight") })
        return result.slice(0, 2)
    }

    GridLayout {
        id: header
        Layout.fillWidth: true
        Layout.leftMargin: root.inset
        Layout.rightMargin: root.inset
        columns: root.wide ? 2 : 1
        columnSpacing: root.gap
        rowSpacing: Math.round(6 * root.d)

        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: root.wide ? 4 : 1
            spacing: Math.round(4 * root.d)
            VitalsHeader {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Weather")
                subtitle: root.ready ? Weather.visibleCity : ""
                subtitleLines: 2
                glyph: "partly_cloudy_day"
                prominent: true
                ToolTip.visible: subtitle.length > 0 && placeHover.hovered
                ToolTip.text: subtitle
                HoverHandler { id: placeHover }
            }
            IrisIconButton {
                materialIcon: "refresh"
                enabled: Weather.enabled && !Weather.loading
                Accessible.name: Translation.tr("Refresh forecast")
                ToolTip.visible: hovered
                ToolTip.text: Accessible.name
                onClicked: Weather.forceRefresh()
            }
        }
        IrisSegmented {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: root.wide ? 6 : 1
            accessibleName: Translation.tr("Weather")
            pictured: root.wide && width >= Math.round(285 * Math.max(root.d, IrisStyle.typeScale))
            glyphOnly: width < Math.round(220 * Math.max(root.d, IrisStyle.typeScale))
            options: [
                { value: "overview", label: "Overview", glyph: "dashboard" },
                { value: "hourly", label: "Hourly", glyph: "schedule" },
                { value: "daily", label: "Next days", glyph: "calendar_month" },
                { value: "details", label: "Details", glyph: "tune" }
            ]
            current: root.section
            onPicked: value => root.section = value
        }
    }

    Flickable {
        id: body
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        implicitHeight: contentHeight
        contentWidth: width
        contentHeight: page.item?.implicitHeight ?? 0
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height + 1
        clip: true
        ScrollBar.vertical: IrisScrollBar {}

        Loader {
            id: page
            x: root.inset
            width: Math.max(0, body.width - 2 * root.inset)
            sourceComponent: {
                if (!root.ready) return unavailable
                switch (root.section) {
                case "hourly": return root.hours.length ? hourlyPage : unavailable
                case "daily": return root.days.length ? dailyPage : unavailable
                case "details": return detailsPage
                default: return overviewPage
                }
            }
            onLoaded: {
                body.cancelFlick()
                body.contentY = 0
                if (root.pageActive && IrisStyle.motionEnabled) enter.restart()
                else {
                    enter.stop()
                    page.opacity = 1
                }
            }
            NumberAnimation on opacity {
                id: enter
                running: false
                from: 0; to: 1
                duration: IrisStyle.duration(170)
                easing.type: IrisStyle.feedbackEasing
            }
        }
    }

    GridLayout {
        id: footer
        Layout.fillWidth: true
        Layout.leftMargin: root.inset
        Layout.rightMargin: root.inset
        columns: root.wide ? 2 : 1
        columnSpacing: root.gap
        rowSpacing: 0
        IrisText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            role: IrisText.Meta
            text: root.ready && Weather.loading ? Translation.tr("Updating forecast…") : root.status
            wrapMode: Text.Wrap
        }
        IrisText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: root.ready && root.attribution.length > 0
            role: IrisText.Detail
            text: root.attribution
            horizontalAlignment: root.wide ? Text.AlignRight : Text.AlignLeft
            wrapMode: Text.Wrap
        }
    }

    Component {
        id: unavailable
        VitalsTile {
            id: empty
            navigates: false
            plateRadius: root.plateRadius
            title: root.ready ? Translation.tr("No forecast available for this period") : Translation.tr("Current conditions")
            VitalsHeader {
                width: parent.width
                title: empty.title
                glyph: "cloud_off"
            }
        }
    }

    Component {
        id: overviewPage
        ColumnLayout {
            spacing: root.gap
            GridLayout {
                Layout.fillWidth: true
                columns: root.wide ? 2 : 1
                columnSpacing: root.gap
                rowSpacing: root.gap

                WeatherCurrent {
                    Layout.fillWidth: true
                    Layout.fillHeight: root.wide
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 46
                    plateRadius: root.plateRadius
                    conditions: root.conditions
                    today: root.forecast?.today
                    compact: !root.wide || root.availableHeight < 380 * root.d
                    active: root.pageActive
                }
                VitalsTile {
                    Layout.fillWidth: true
                    Layout.fillHeight: root.wide
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 54
                    visible: root.hours.length > 0
                    plateRadius: root.plateRadius
                    title: Translation.tr("Next hours")
                    onPicked: root.section = "hourly"
                    CardTitle { title: Translation.tr("Next hours"); glyph: "schedule"; shortcut: true }
                    WeatherHourly {
                        width: parent.width
                        compact: true
                        forecast: root.hours
                        rainOnly: root.forecast?.rainOnly === true
                        active: root.pageActive
                    }
                }
            }
            GridLayout {
                Layout.fillWidth: true
                columns: root.wide ? 2 : 1
                columnSpacing: root.gap
                rowSpacing: root.gap
                VitalsTile {
                    Layout.fillWidth: true
                    Layout.fillHeight: root.wide
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 46
                    visible: root.days.length > 0
                    plateRadius: root.plateRadius
                    title: Translation.tr("Next days")
                    onPicked: root.section = "daily"
                    CardTitle { title: Translation.tr("Next days"); glyph: "calendar_month"; shortcut: true }
                    WeatherDaily {
                        width: parent.width
                        compact: true
                        forecast: root.days
                        active: root.pageActive
                    }
                }
                VitalsTile {
                    Layout.fillWidth: true
                    Layout.fillHeight: root.wide
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 54
                    visible: summaryMetrics.entries.length > 0
                    plateRadius: root.plateRadius
                    title: Translation.tr("Weather indicators")
                    onPicked: root.section = "details"
                    CardTitle { title: Translation.tr("Weather indicators"); glyph: "air"; shortcut: true }
                    WeatherDetails {
                        id: summaryMetrics
                        width: parent.width
                        conditions: root.conditions
                        forecast: root.forecast
                        air: Weather.airQuality
                        active: root.pageActive
                    }
                }
            }
            GridLayout {
                Layout.fillWidth: true
                visible: root.notices.length > 0
                columns: root.wide ? Math.max(1, root.notices.length) : 1
                columnSpacing: root.gap
                rowSpacing: Math.round(3 * root.d)
                Repeater {
                    model: root.notices
                    RowLayout {
                        id: notice
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: Math.round(6 * root.d)
                        MaterialSymbol { text: notice.modelData.glyph; iconSize: 16 * root.d; color: IrisStyle.accent }
                        IrisText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            role: IrisText.Detail
                            text: notice.modelData.label
                            wrapMode: Text.Wrap
                        }
                    }
                }
            }
        }
    }

    Component {
        id: hourlyPage
        WeatherHourly {
            forecast: root.hours
            rainOnly: root.forecast?.rainOnly === true
            active: root.pageActive
        }
    }

    Component {
        id: dailyPage
        WeatherDaily { forecast: root.days; plateRadius: root.plateRadius; active: root.pageActive }
    }

    Component {
        id: detailsPage
        GridLayout {
            columns: root.wide ? 2 : 1
            rowSpacing: root.gap
            columnSpacing: root.gap

            VitalsTile {
                Layout.fillWidth: true
                Layout.fillHeight: root.wide
                Layout.minimumWidth: 0
                Layout.preferredWidth: 5
                Layout.columnSpan: root.wide && essentials.entries.length === 0 ? 2 : 1
                visible: solar.valid
                title: Translation.tr("Sun path")
                plateRadius: root.plateRadius
                navigates: false
                WeatherSolar {
                    id: solar
                    width: parent.width
                    cycle: root.forecast?.time
                    active: root.pageActive
                }
            }
            VitalsTile {
                Layout.fillWidth: true
                Layout.fillHeight: root.wide
                Layout.minimumWidth: 0
                Layout.columnSpan: root.wide && !solar.valid ? 2 : 1
                Layout.preferredWidth: 4
                visible: essentials.entries.length > 0
                title: Translation.tr("Weather indicators")
                plateRadius: root.plateRadius
                navigates: false
                CardTitle { title: Translation.tr("Weather indicators"); glyph: "air" }
                WeatherDetails {
                    id: essentials
                    width: parent.width
                    conditions: root.conditions
                    forecast: root.forecast
                    air: Weather.airQuality
                    active: root.pageActive
                }
            }
            VitalsTile {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.columnSpan: root.wide ? 2 : 1
                visible: atmosphere.entries.length > 0
                title: Translation.tr("Atmosphere")
                plateRadius: root.plateRadius
                navigates: false
                CardTitle { title: Translation.tr("Atmosphere"); glyph: "airwave" }
                WeatherDetails {
                    id: atmosphere
                    width: parent.width
                    atmosphere: true
                    conditions: root.conditions
                    forecast: root.forecast
                    air: Weather.airQuality
                    active: root.pageActive
                }
            }
            VitalsTile {
                Layout.fillWidth: true
                Layout.columnSpan: root.wide ? 2 : 1
                visible: !solar.valid && essentials.entries.length === 0 && atmosphere.entries.length === 0
                title: Translation.tr("No weather details available")
                plateRadius: root.plateRadius
                navigates: false
                CardTitle { title: Translation.tr("No weather details available"); glyph: "cloud_off" }
            }
        }
    }

    component CardTitle: RowLayout {
        id: caption
        required property string title
        required property string glyph
        property bool shortcut: false
        width: parent.width
        VitalsHeader {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            title: caption.title
            glyph: caption.glyph
        }
        MaterialSymbol {
            visible: caption.shortcut
            text: "chevron_right"
            color: IrisStyle.textSecondary
            iconSize: 15 * root.d
        }
    }
}
