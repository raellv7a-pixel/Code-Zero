pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Ryoku.Ui.Singletons as RyokuUi
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style

ColumnLayout {
    id: root

    required property var forecast
    required property bool active
    required property bool rainOnly
    property bool compact: false

    readonly property var hours: {
        const forecast = root.forecast ?? []
        if (!root.compact) return forecast.slice(0, 24)
        // Skip leading empty slots, but keep gaps between actual readings.
        const start = Math.max(0, forecast.findIndex(hour => Number.isFinite(hour.temp) || hour.code))
        return forecast.slice(start, start + 5)
    }
    readonly property real density: IrisStyle.density
    readonly property bool animated: root.active && IrisStyle.motionEnabled
    readonly property real pad: Math.round((root.compact ? 6 : 8) * root.density)
    readonly property real rowGap: Math.round(3 * root.density)
    readonly property real glyphSize: Math.round(20 * root.density)
    readonly property real timeHeight: Math.ceil(timeMetrics.height)
    readonly property real valueHeight: Math.ceil(valueMetrics.height)
    readonly property var times: root.hours.map(hour => RyokuUi.TimeFormat.format(
        new Date(2000, 0, 15, Math.floor(hour.minuteOfDay / 60), hour.minuteOfDay % 60)))
    readonly property real minimumSlotWidth: {
        let width = (root.compact ? 60 : 88) * root.density
        for (const time of root.times)
            width = Math.max(width, timeMetrics.advanceWidth(time) + 2 * root.pad)
        return Math.ceil(width)
    }
    readonly property string temperatureUnit: {
        const cached = String(Weather.data?.temp ?? "")
        if (cached.endsWith("°F")) return "F"
        if (cached.endsWith("°C")) return "C"
        return Weather.useUSCS ? "F" : "C"
    }

    property string selectedKey: ""
    readonly property int selectedIndex: {
        if (root.compact) return -1
        const index = root.hours.findIndex(hour => hour.key === root.selectedKey)
        return index >= 0 ? index : root.firstHourWithData()
    }
    readonly property var selectedHour: root.hours[root.selectedIndex] ?? null
    readonly property var details: {
        const hour = root.selectedHour
        if (!hour) return []
        return [
            { label: Translation.tr("Feels like"), value: root.temperatureLabel(hour.feels, true) },
            { label: root.rainOnly ? Translation.tr("Rain chance") : Translation.tr("Precipitation chance"), value: root.chanceLabel(hour.chance) },
            { label: Translation.tr("Wind"), value: hour.wind },
            { label: Translation.tr("Humidity"), value: hour.humidity }
        ].filter(field => field.value)
    }

    property string requestedMetric: "temp"
    readonly property var metricOptions: [
        { value: "temp", label: "Temperature" },
        { value: "feels", label: "Feels like" },
        { value: "chance", label: root.rainOnly ? "Rain chance" : "Precipitation chance" }
    ].filter(option => !root.compact && root.hours.some(hour => Number.isFinite(hour[option.value])))
    readonly property string metric: root.compact ? "temp" : root.metricOptions.some(option => option.value === root.requestedMetric)
        ? root.requestedMetric : (root.metricOptions[0]?.value ?? "")
    readonly property var samples: root.metric
        ? root.hours.slice(0, timeline.renderedSlots).map(hour => hour[root.metric])
        : []
    readonly property var plotDomain: {
        if (root.metric === "chance") return { low: 0, high: 100 }
        // Both temperature curves share a scale so switching modes preserves the comparison.
        let low = Infinity
        let high = -Infinity
        if (root.compact) {
            for (const value of root.samples) {
                if (!Number.isFinite(value)) continue
                low = Math.min(low, value)
                high = Math.max(high, value)
            }
            return { low, high }
        }
        for (const hour of root.hours) {
            if (Number.isFinite(hour.temp)) {
                low = Math.min(low, hour.temp)
                high = Math.max(high, hour.temp)
            }
            if (Number.isFinite(hour.feels)) {
                low = Math.min(low, hour.feels)
                high = Math.max(high, hour.feels)
            }
        }
        return { low, high }
    }

    Layout.fillWidth: true
    visible: root.hours.length > 0
    spacing: 4 * root.density

    FontMetrics {
        id: timeMetrics
        font.family: IrisStyle.fontRead
        font.pixelSize: IrisStyle.typeMeta
    }
    FontMetrics {
        id: valueMetrics
        font.family: IrisStyle.fontRead
        font.pixelSize: IrisStyle.typeBody
        font.weight: IrisStyle.weight(Font.Medium)
    }

    function firstHourWithData(): int {
        const index = root.hours.findIndex(hour => Number.isFinite(hour.temp) || Number.isFinite(hour.feels)
            || Number.isFinite(hour.chance) || hour.code || hour.wind || hour.humidity)
        return index >= 0 ? index : root.hours.length > 0 ? 0 : -1
    }
    function retainSelection(): void {
        if (!root.compact && root.hours.length > 0 && !root.hours.some(hour => hour.key === root.selectedKey))
            root.selectedKey = root.hours[root.firstHourWithData()].key
    }
    onHoursChanged: root.retainSelection()
    Component.onCompleted: root.retainSelection()

    function temperatureLabel(value: var, withUnit: bool): string {
        if (!Number.isFinite(value)) return ""
        const rounded = Math.round(value * 10) / 10
        return rounded.toLocaleString(Translation.locale, "f", Number.isInteger(rounded) ? 0 : 1)
            + "°" + (withUnit ? root.temperatureUnit : "")
    }
    function chanceLabel(value: var): string {
        return Number.isFinite(value) ? Translation.tr("%1%").arg(value) : ""
    }
    function conditionOf(hour: var): string {
        if (!hour?.code) return ""
        if (String(hour.code) === "113" && hour.isNight === null) return Translation.tr("Clear skies")
        return Weather.describeWeather(hour.code, hour.isNight === true)
    }
    function revealHour(index: int): void {
        if (root.compact || index < 0) return
        const left = index * timeline.slotWidth
        const right = left + timeline.slotWidth
        if (left >= timeline.contentX && right <= timeline.contentX + timeline.width) return
        timeline.cancelFlick()
        const target = left < timeline.contentX ? left : right - timeline.width
        timeline.contentX = Math.max(0, Math.min(timeline.contentWidth - timeline.width, target))
    }
    function selectHour(index: int): void {
        if (root.compact || !root.active || index < 0 || index >= root.hours.length) return
        root.selectedKey = root.hours[index].key
        root.revealHour(index)
    }

    RowLayout {
        Layout.fillWidth: true
        visible: !root.compact
        spacing: root.rowGap

        IrisText {
            Layout.fillWidth: true
            role: IrisText.Title
            text: Translation.tr("Hourly forecast")
            wrapMode: Text.Wrap
        }
        IrisIconButton {
            visible: root.hours.length > 1
            enabled: root.active && root.selectedIndex > 0
            materialIcon: "chevron_left"
            Accessible.name: Translation.tr("Previous hour")
            onClicked: root.selectHour(root.selectedIndex - 1)
        }
        IrisIconButton {
            visible: root.hours.length > 1
            enabled: root.active && root.selectedIndex < root.hours.length - 1
            materialIcon: "chevron_right"
            Accessible.name: Translation.tr("Next hour")
            onClicked: root.selectHour(root.selectedIndex + 1)
        }
    }

    IrisSegmented {
        Layout.fillWidth: true
        visible: !root.compact && (root.metricOptions.length > 1 || (root.metric !== "" && root.metric !== "temp"))
        enabled: root.active
        accessibleName: Translation.tr("Forecast metric")
        options: root.metricOptions
        current: root.metric
        onPicked: value => root.requestedMetric = String(value)
    }

    Flickable {
        id: timeline

        readonly property int visibleSlots: Math.max(1, Math.min(root.hours.length, Math.floor(width / root.minimumSlotWidth)))
        readonly property int renderedSlots: root.compact ? Math.min(visibleSlots, root.hours.length) : root.hours.length
        readonly property real slotWidth: width / visibleSlots
        readonly property bool showChance: !root.compact || root.hours.slice(0, renderedSlots).some(hour => Number.isFinite(hour.chance))
        readonly property real chartHeight: root.samples.some(Number.isFinite)
            ? Math.round(root.compact ? 38 * root.density
                : Math.max(60 * root.density, Math.min(104 * root.density, width * 0.13)))
            : 0
        readonly property real chartTop: root.pad + root.timeHeight + root.glyphSize + 2 * root.rowGap
        readonly property real labelsTop: chartTop + chartHeight + root.rowGap

        Layout.fillWidth: true
        implicitHeight: labelsTop + root.valueHeight + root.pad
            + (showChance ? root.rowGap + root.timeHeight : 0)
        contentWidth: slotWidth * renderedSlots
        contentHeight: height
        clip: true
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        acceptedButtons: Qt.LeftButton
        interactive: !root.compact && root.active && renderedSlots > visibleSlots
        activeFocusOnTab: !root.compact && root.active && renderedSlots > 0

        // Native horizontal flicks leave vertical wheel and touchpad input to the Island page.
        Keys.enabled: !root.compact && root.active
        Keys.onLeftPressed: root.selectHour(root.selectedIndex - 1)
        Keys.onRightPressed: root.selectHour(root.selectedIndex + 1)
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Home) root.selectHour(0)
            else if (event.key === Qt.Key_End) root.selectHour(root.hours.length - 1)
            else return
            event.accepted = true
        }
        onActiveFocusChanged: if (activeFocus) root.revealHour(root.selectedIndex)

        Repeater {
            model: timeline.renderedSlots

            Item {
                id: slot
                required property int index

                readonly property var hour: root.hours[slot.index]
                readonly property bool selected: root.selectedIndex === slot.index
                readonly property string weatherIcon: slot.hour?.isNight === null && String(slot.hour.code) === "113" ? ""
                    : slot.hour?.isNight === null && String(slot.hour.code) === "116" ? "cloud"
                    : Icons.getWeatherIcon(slot.hour?.code, slot.hour?.isNight === true) ?? ""
                readonly property string temperature: root.temperatureLabel(slot.hour?.temp, false)
                readonly property string chance: root.chanceLabel(slot.hour?.chance)

                x: slot.index * timeline.slotWidth
                width: timeline.slotWidth
                height: timeline.height

                Accessible.role: root.compact ? Accessible.StaticText : Accessible.RadioButton
                Accessible.name: [slot.hour?.dayName, root.times[slot.index], root.conditionOf(slot.hour), slot.temperature, slot.chance]
                    .filter(Boolean).join(", ")
                Accessible.checkable: !root.compact
                Accessible.checked: slot.selected
                Accessible.onPressAction: root.selectHour(slot.index)

                Rectangle {
                    anchors.fill: parent
                    anchors.leftMargin: root.rowGap / 2
                    anchors.rightMargin: root.rowGap / 2
                    radius: IrisStyle.radiusRow
                    color: slot.selected ? IrisStyle.tintFill(IrisStyle.accent) : (hover.hovered ? IrisStyle.fillHover : IrisStyle.fillQuiet)
                    border.width: slot.selected && timeline.activeFocus ? 1 : 0
                    border.color: IrisStyle.accent
                    Behavior on color {
                        enabled: root.animated
                        ColorAnimation { duration: IrisStyle.feedbackDuration; easing.type: IrisStyle.feedbackEasing }
                    }
                }
                HoverHandler {
                    id: hover
                    enabled: !root.compact && root.active
                    cursorShape: Qt.PointingHandCursor
                }
                TapHandler {
                    enabled: !root.compact && root.active
                    // DragThreshold takes a passive grab, so the inner or outer Flickable can still drag.
                    gesturePolicy: TapHandler.DragThreshold
                    onTapped: {
                        root.selectHour(slot.index)
                        timeline.forceActiveFocus(Qt.MouseFocusReason)
                    }
                }
                IrisText {
                    x: root.rowGap
                    y: root.pad
                    width: Math.max(0, slot.width - 2 * x)
                    height: root.timeHeight
                    role: IrisText.Meta
                    text: root.times[slot.index] ?? ""
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                }
                MaterialSymbol {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: root.pad + root.timeHeight + root.rowGap
                    text: slot.weatherIcon || "remove"
                    iconSize: root.glyphSize
                    color: slot.weatherIcon ? IrisStyle.text : IrisStyle.textTertiary
                }
                IrisText {
                    x: root.rowGap
                    y: timeline.labelsTop
                    width: Math.max(0, slot.width - 2 * x)
                    height: root.valueHeight
                    role: IrisText.Name
                    text: slot.temperature || "—"
                    color: slot.temperature ? IrisStyle.text : IrisStyle.textTertiary
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                }
                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: timeline.showChance && (!root.compact || Boolean(slot.chance))
                    y: timeline.labelsTop + root.valueHeight + root.rowGap
                    height: root.timeHeight
                    spacing: root.rowGap
                    MaterialSymbol {
                        id: rainGlyph
                        visible: slot.width >= root.minimumSlotWidth
                        anchors.verticalCenter: parent.verticalCenter
                        text: "water_drop"
                        iconSize: IrisStyle.typeFootnote
                        color: IrisStyle.textTertiary
                    }
                    IrisText {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, Math.min(Math.ceil(implicitWidth),
                            slot.width - 2 * root.rowGap - (rainGlyph.visible ? rainGlyph.width + root.rowGap : 0)))
                        elide: Text.ElideRight
                        role: IrisText.Meta
                        text: slot.chance || "—"
                        color: slot.chance ? IrisStyle.subtext : IrisStyle.textTertiary
                    }
                }
            }
        }

        Canvas {
            id: chart
            z: 1
            y: timeline.chartTop
            width: timeline.contentWidth
            height: timeline.chartHeight
            visible: height > 0

            readonly property real slotWidth: timeline.slotWidth
            readonly property var samples: root.samples
            readonly property var plotDomain: root.plotDomain
            readonly property color ink: root.metric === "chance" ? IrisStyle.secondaryAccent : IrisStyle.accent
            readonly property real dotRadius: 2 * root.density

            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onSlotWidthChanged: requestPaint()
            onSamplesChanged: requestPaint()
            onPlotDomainChanged: requestPaint()
            onInkChanged: requestPaint()
            onDotRadiusChanged: requestPaint()
            onAvailableChanged: if (available) requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                ctx.clearRect(0, 0, chart.width, chart.height)
                const low = chart.plotDomain.low
                const span = chart.plotDomain.high - low
                const inset = chart.dotRadius * 2
                const points = chart.samples.map((value, index) => Number.isFinite(value)
                    ? { x: (index + 0.5) * chart.slotWidth, y: span > 0
                        ? chart.height - inset - (value - low) / span * (chart.height - 2 * inset)
                        : chart.height / 2 }
                    : null)

                ctx.lineWidth = chart.dotRadius
                ctx.strokeStyle = chart.ink
                ctx.beginPath()
                let previous = null
                for (const point of points) {
                    if (point && previous) {
                        const middle = (previous.x + point.x) / 2
                        ctx.bezierCurveTo(middle, previous.y, middle, point.y, point.x, point.y)
                    } else if (point) {
                        ctx.moveTo(point.x, point.y)
                    }
                    previous = point
                }
                ctx.stroke()

                ctx.fillStyle = chart.ink
                ctx.beginPath()
                for (const point of points) {
                    if (!point) continue
                    ctx.moveTo(point.x + chart.dotRadius, point.y)
                    ctx.arc(point.x, point.y, chart.dotRadius, 0, 2 * Math.PI)
                }
                ctx.fill()
            }
        }
    }

    Rectangle {
        Layout.fillWidth: true
        visible: !root.compact && root.selectedHour !== null
        implicitHeight: detail.implicitHeight + 2 * root.pad
        radius: IrisStyle.radiusRow
        color: IrisStyle.fillQuiet

        ColumnLayout {
            id: detail
            x: root.pad
            y: root.pad
            width: Math.max(0, parent.width - 2 * root.pad)
            spacing: root.rowGap

            IrisText {
                Layout.fillWidth: true
                role: IrisText.Name
                text: [root.selectedHour?.dayName, root.times[root.selectedIndex], root.conditionOf(root.selectedHour),
                    root.temperatureLabel(root.selectedHour?.temp, true)].filter(Boolean).join(" · ")
                wrapMode: Text.Wrap
            }
            Flow {
                id: detailFlow
                Layout.fillWidth: true
                visible: root.details.length > 0
                spacing: root.pad
                Repeater {
                    model: root.details
                    IrisText {
                        required property var modelData
                        width: Math.min(Math.ceil(implicitWidth), detailFlow.width)
                        role: IrisText.Meta
                        text: modelData.label + ": " + modelData.value
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }
}
