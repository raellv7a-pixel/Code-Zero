pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style

ColumnLayout {
    id: root

    required property var forecast
    required property bool active

    property bool compact: false
    property real plateRadius: IrisStyle.radiusTile

    readonly property var days: (root.forecast ?? []).slice(0, root.compact ? 3 : 7)
    readonly property real density: IrisStyle.density
    readonly property bool animated: root.active && IrisStyle.motionEnabled
    readonly property bool split: !root.compact && root.width >= Math.max(630 * root.density, 40 * IrisStyle.typeBody)
    readonly property real readoutWidth: Math.round(IrisStyle.typeMeta * 3.4)
    property string expandedKey: ""
    readonly property var selectedDay: root.split
        ? root.days.find(day => day.key === root.expandedKey) ?? root.days[0] ?? null
        : null

    // Use one scale for the displayed period, including any single reported endpoint.
    readonly property var extent: {
        let low = Infinity
        let high = -Infinity
        for (const day of root.days) {
            for (const value of [day.loVal, day.hiVal]) {
                if (!Number.isFinite(value)) continue
                low = Math.min(low, value)
                high = Math.max(high, value)
            }
        }
        return { low, high }
    }
    function position(value: real): real {
        const span = root.extent.high - root.extent.low
        return span > 0 ? (value - root.extent.low) / span : 0.5
    }

    function condition(report: var): string {
        const code = String(report?.code ?? "")
        return code ? Weather.describeWeather(code, false) : ""
    }

    function fullDayName(report: var): string {
        const date = new Date((report?.key ?? "") + "T12:00:00")
        return Number.isFinite(date.getTime()) ? Translation.locale.toString(date, "dddd") : (report?.dayName ?? "")
    }

    function hasValue(value: var): bool {
        return value !== undefined && value !== null && value !== ""
    }

    Layout.fillWidth: true
    Layout.minimumWidth: 0
    visible: root.days.length > 0
    spacing: root.compact ? 0 : Math.round(6 * root.density)

    component DayFacts: ColumnLayout {
        id: facts
        required property var report
        property bool showTemperatures: false
        readonly property string description: root.condition(facts.report)

        spacing: Math.round(3 * root.density)

        IrisText {
            Layout.fillWidth: true
            visible: text.length > 0
            role: IrisText.Name
            text: facts.description
            wrapMode: Text.Wrap
        }
        Repeater {
            model: {
                const report = facts.report
                if (!report) return []
                const values = [
                    { label: Translation.tr("Precipitation"), value: report.precip },
                    { label: Translation.tr("Wind"), value: report.wind },
                    { label: Translation.tr("Humidity"), value: report.humidity },
                    { label: Translation.tr("UV index"), value: report.uv }
                ]
                if (facts.showTemperatures) {
                    values.unshift({ label: Translation.tr("Minimum temperature"), value: report.lo },
                        { label: Translation.tr("Maximum temperature"), value: report.hi })
                }
                return values.filter(field => root.hasValue(field.value))
            }
            RowLayout {
                id: fact
                required property var modelData
                Layout.fillWidth: true
                spacing: Math.round(8 * root.density)
                IrisText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    role: IrisText.Meta
                    text: fact.modelData.label
                    wrapMode: Text.Wrap
                }
                IrisText {
                    role: IrisText.Meta
                    color: IrisStyle.text
                    text: fact.modelData.value
                }
            }
        }
    }

    IrisText {
        Layout.fillWidth: true
        visible: !root.compact
        role: IrisText.Title
        text: Translation.tr("Daily forecast")
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: Math.round(12 * root.density)

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignTop
            spacing: 0

            Repeater {
                model: root.days.length

                ColumnLayout {
                    id: day
                    required property int index
                    readonly property var modelData: root.days[day.index] ?? {}
                    readonly property string code: String(day.modelData.code ?? "")
                    readonly property string condition: root.condition(day.modelData)
                    readonly property string chance: Number.isFinite(day.modelData.chance)
                        ? Translation.tr("%1%").arg(day.modelData.chance) : ""
                    readonly property bool hasRange: Number.isFinite(day.modelData.loVal)
                        && Number.isFinite(day.modelData.hiVal) && day.modelData.loVal <= day.modelData.hiVal
                    readonly property bool hasDetails: day.condition.length > 0
                        || root.hasValue(day.modelData.precip) || root.hasValue(day.modelData.wind)
                        || root.hasValue(day.modelData.humidity) || root.hasValue(day.modelData.uv)
                    readonly property bool interactive: !root.compact && (root.split || day.hasDetails)
                    readonly property bool selected: root.split && root.selectedDay?.key === day.modelData.key
                    readonly property bool expanded: day.interactive && !root.split && root.expandedKey === day.modelData.key
                    readonly property string spokenSummary: [day.modelData.dayName, day.condition, day.modelData.lo,
                        day.modelData.hi, day.chance].filter(Boolean).join(", ")
                    property real reveal: day.expanded ? 1 : 0
                    readonly property real shownReveal: root.animated ? day.reveal : (day.expanded ? 1 : 0)

                    Behavior on reveal {
                        enabled: root.animated && !root.split && !root.compact
                        NumberAnimation {
                            duration: IrisStyle.duration(180)
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: IrisStyle.emergeCurve
                        }
                    }

                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    Item {
                        Layout.fillWidth: true
                        implicitHeight: Math.max(Math.round((root.compact ? 28 : 34) * root.density),
                            summary.implicitHeight + Math.round(8 * root.density))

                        Rectangle {
                            anchors.fill: parent
                            visible: day.interactive
                            color: hit.item?.containsMouse && hit.item.enabled ? IrisStyle.fillHover
                                : day.selected ? IrisStyle.fillQuiet : "transparent"
                            radius: IrisStyle.radiusRow
                            border.width: hit.item?.activeFocus ? 1 : 0
                            border.color: IrisStyle.accent
                            Behavior on color {
                                enabled: root.animated
                                ColorAnimation { duration: IrisStyle.duration(120); easing.type: IrisStyle.feedbackEasing }
                            }
                        }

                        RowLayout {
                            id: summary
                            readonly property bool showChevron: !root.compact && !root.split
                            readonly property real nameWidth: Math.min(IrisStyle.typeBody * 7, width * 0.30)
                            readonly property bool showTrack: width >= nameWidth + conditionIcon.iconSize
                                + 3 * root.readoutWidth + 5 * spacing + 20 * root.density
                                + (showChevron ? chevron.iconSize + spacing : 0)
                            anchors.fill: parent
                            anchors.leftMargin: root.compact ? 0 : Math.round(8 * root.density)
                            anchors.rightMargin: anchors.leftMargin
                            spacing: Math.round(6 * root.density)
                            Accessible.ignored: day.interactive
                            Accessible.role: Accessible.StaticText
                            Accessible.name: day.spokenSummary

                            IrisText {
                                Layout.fillWidth: !summary.showTrack
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: summary.showTrack ? summary.nameWidth : implicitWidth
                                role: IrisText.Name
                                text: day.modelData.dayName ?? ""
                                elide: Text.ElideRight
                            }
                            MaterialSymbol {
                                id: conditionIcon
                                Layout.preferredWidth: iconSize
                                iconSize: Math.max(16, IrisStyle.typeHeadline)
                                fill: 1
                                color: IrisStyle.text
                                text: day.code ? Icons.getWeatherIcon(day.code, false) ?? "" : ""
                            }
                            IrisText {
                                Layout.preferredWidth: root.readoutWidth
                                role: IrisText.Value
                                text: day.chance
                                horizontalAlignment: Text.AlignHCenter
                            }
                            IrisText {
                                Layout.preferredWidth: root.readoutWidth
                                role: IrisText.Value
                                text: day.modelData.lo ?? ""
                                horizontalAlignment: Text.AlignRight
                            }
                            Item {
                                visible: summary.showTrack
                                Layout.fillWidth: true
                                implicitWidth: Math.round(42 * root.density)
                                implicitHeight: Math.max(3, Math.round(4 * root.density))

                                Rectangle {
                                    id: track
                                    anchors.fill: parent
                                    visible: day.hasRange
                                    radius: height / 2
                                    color: IrisStyle.fillQuiet

                                    // Keep the endcaps within the track; a flat day is a dot at its true position.
                                    Rectangle {
                                        readonly property real span: Math.max(0, track.width - track.height)
                                        x: span * (day.hasRange ? root.position(day.modelData.loVal) : 0)
                                        width: Math.min(track.width, track.height + span * (day.hasRange
                                            ? root.position(day.modelData.hiVal) - root.position(day.modelData.loVal) : 0))
                                        height: track.height
                                        radius: track.radius
                                        color: IrisStyle.accent
                                    }
                                }
                            }
                            IrisText {
                                Layout.preferredWidth: root.readoutWidth
                                role: IrisText.Value
                                tone: IrisStyle.text
                                text: day.modelData.hi ?? ""
                            }
                            MaterialSymbol {
                                id: chevron
                                visible: summary.showChevron
                                Layout.preferredWidth: iconSize
                                iconSize: Math.max(14, IrisStyle.typeMeta)
                                text: day.hasDetails ? (day.expanded ? "expand_less" : "expand_more") : ""
                                color: IrisStyle.muted
                            }
                        }

                        Loader {
                            id: hit
                            anchors.fill: parent
                            active: day.interactive
                            sourceComponent: MouseArea {
                                id: hitArea
                                hoverEnabled: true
                                enabled: root.active
                                cursorShape: Qt.PointingHandCursor
                                activeFocusOnTab: enabled

                                Accessible.role: Accessible.Button
                                Accessible.name: day.spokenSummary
                                Accessible.checkable: true
                                Accessible.checked: day.selected || day.expanded
                                Accessible.onPressAction: if (hitArea.enabled) hitArea.choose()

                                function choose(): void {
                                    root.expandedKey = day.expanded ? "" : day.modelData.key
                                }
                                onClicked: () => {
                                    hitArea.forceActiveFocus(Qt.MouseFocusReason)
                                    hitArea.choose()
                                }
                                Keys.onReturnPressed: event => { if (!event.isAutoRepeat) hitArea.choose() }
                                Keys.onEnterPressed: event => { if (!event.isAutoRepeat) hitArea.choose() }
                                Keys.onSpacePressed: event => { if (!event.isAutoRepeat) hitArea.choose() }
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        implicitHeight: body.item ? (body.item.implicitHeight + 6 * root.density) * day.shownReveal : 0
                        visible: !root.split && !root.compact && implicitHeight > 0
                        opacity: day.shownReveal
                        clip: true

                        Loader {
                            id: body
                            active: !root.split && !root.compact && (day.expanded || day.shownReveal > 0)
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: Math.round(8 * root.density)
                            anchors.rightMargin: anchors.leftMargin
                            sourceComponent: DayFacts { report: day.modelData }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        visible: day.index < root.days.length - 1
                        color: IrisStyle.fillQuiet
                    }
                }
            }
        }

        IrisPlate {
            id: detail
            readonly property real inset: Math.round(12 * root.density)
            readonly property string shownKey: root.selectedDay?.key ?? ""
            Layout.preferredWidth: Math.round(root.width * 0.38)
            Layout.alignment: Qt.AlignTop
            implicitHeight: detailBody.implicitHeight + 2 * detail.inset
            visible: root.selectedDay !== null
            radius: root.plateRadius
            color: IrisStyle.fillQuiet

            onShownKeyChanged: {
                detailEnter.stop()
                if (root.animated && detail.shownKey)
                    detailEnter.restart()
                else
                    detailBody.opacity = 1
            }
            NumberAnimation {
                id: detailEnter
                target: detailBody
                property: "opacity"
                from: 0.55
                to: 1
                duration: IrisStyle.duration(180)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: IrisStyle.emergeCurve
            }

            ColumnLayout {
                id: detailBody
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: detail.inset
                spacing: Math.round(6 * root.density)

                IrisText {
                    Layout.fillWidth: true
                    role: IrisText.Title
                    text: root.fullDayName(root.selectedDay)
                    wrapMode: Text.Wrap
                }
                DayFacts {
                    Layout.fillWidth: true
                    report: root.selectedDay
                    showTemperatures: true
                }
            }
        }
    }
}
