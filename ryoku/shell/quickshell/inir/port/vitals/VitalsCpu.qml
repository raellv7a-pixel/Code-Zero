pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.iris.components
import qs.modules.iris.style
import "Format.js" as Fmt

ColumnLayout {
    id: root

    readonly property real d: IrisStyle.density
    readonly property color tint: IrisStyle.identity.teal
    readonly property var details: VitalsFeed.packet.cpu ?? ({})
    readonly property var cores: VitalsFeed.cpu?.cores ?? []
    readonly property var load: details.load ?? []
    readonly property string frequency: Fmt.frequency(ResourceUsage.cpuFrequencyMhz)
    spacing: Math.round(10 * root.d)

    VitalsHeader {
        Layout.fillWidth: true
        glyph: "memory"
        title: root.details.name || Translation.tr("Processor")
        subtitle: Translation.tr("%1 cores · %2 threads").arg(Fmt.number(root.details.physical)).arg(Fmt.number(root.details.threads))
            + "  ·  " + root.frequency
        tint: root.tint
        prominent: true
    }
    IrisText {
        role: IrisText.Metric
        font.pixelSize: IrisStyle.typeDisplay
        text: Fmt.percent(VitalsFeed.cpu?.usage)
    }
    VitalsGraph { Layout.fillWidth: true; tint: root.tint; history: VitalsFeed.cpuHistory }
    VitalsStats {
        Layout.fillWidth: true
        entries: [
            [Translation.tr("Temperature"), Fmt.temperature(ResourceUsage.cpuTemp > 0 ? ResourceUsage.cpuTemp : null)],
            [Translation.tr("CPU package power"), Fmt.unit(root.details.watt, "W", 1)],
            [Translation.tr("Processes"), Fmt.number(root.details.processes)],
            [Translation.tr("Runnable tasks"), Fmt.number(root.details.running)],
            [Translation.tr("Load · 1 / 5 / 15 min"), root.load.length === 3 ? root.load.map(value => Fmt.number(value, 2)).join(" / ") : Fmt.missing]
        ]
    }
    IrisText {
        Layout.fillWidth: true
        role: IrisText.Name
        text: Translation.tr("Logical processors")
    }
    GridLayout {
        id: threads
        Layout.fillWidth: true
        columns: Math.max(1, Math.min(12, Math.floor((width + columnSpacing) / (54 * root.d))))
        columnSpacing: Math.round(7 * root.d)
        rowSpacing: Math.round(6 * root.d)
        Repeater {
            model: root.cores.length
            ColumnLayout {
                id: thread
                required property int index
                readonly property var reading: root.cores[thread.index]
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.minimumWidth: 0
                spacing: Math.round(3 * root.d)
                Accessible.name: "CPU " + thread.reading.index + ": " + Fmt.percent(thread.reading.usage)
                IrisText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    font.pixelSize: IrisStyle.typeCaption
                    role: IrisText.Value
                    text: thread.reading.index + " · " + Fmt.percent(thread.reading.usage)
                    elide: Text.ElideRight
                }
                VitalsBar {
                    Layout.fillWidth: true
                    level: thread.reading.usage
                    tint: thread.reading.usage >= 0.85 ? IrisStyle.danger : root.tint
                }
            }
        }
    }
    IrisText {
        Layout.fillWidth: true
        role: IrisText.Meta
        visible: root.cores.length === 0
        text: Translation.tr("Unavailable")
    }
    VitalsStats {
        Layout.fillWidth: true
        visible: Fmt.valid(root.details.base) || Fmt.valid(root.details.max)
        entries: [
            [Translation.tr("Base frequency"), Fmt.frequency(root.details.base)],
            [Translation.tr("Maximum frequency"), Fmt.frequency(root.details.max)]
        ]
    }
}
