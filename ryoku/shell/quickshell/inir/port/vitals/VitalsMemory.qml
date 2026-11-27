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
    readonly property color tint: IrisStyle.identity.yellow
    readonly property var memory: VitalsFeed.memory
    readonly property var swapUsed: Fmt.diff(root.memory?.swapTotal, root.memory?.swapFree)
    readonly property var zram: VitalsFeed.packet.zram
    readonly property var distribution: [
        { label: Translation.tr("Other occupied RAM"), bytes: root.memory?.occupied, tint: root.tint },
        { label: Translation.tr("Recoverable cache"), bytes: root.memory?.cache, tint: IrisStyle.secondaryAccent },
        { label: Translation.tr("Free RAM"), bytes: root.memory?.free, tint: IrisStyle.textTertiary }
    ]
    spacing: Math.round(10 * root.d)

    VitalsHeader {
        Layout.fillWidth: true
        title: Translation.tr("Memory")
        subtitle: Translation.tr("Physical RAM")
        glyph: "memory_alt"
        tint: root.tint
        prominent: true
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: Math.round(6 * root.d)
        IrisText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            role: IrisText.Metric
            text: Fmt.bytes(root.memory?.used) + " / " + Fmt.bytes(root.memory?.total)
            font.pixelSize: Math.min(IrisStyle.typeDisplay, Math.max(IrisStyle.typeBody, Math.round(root.width / 14)))
            elide: Text.ElideRight
        }
        IrisText { role: IrisText.Value; text: Fmt.percent(Fmt.ratio(root.memory?.used, root.memory?.total)) }
    }
    VitalsGraph {
        Layout.fillWidth: true
        history: VitalsFeed.memoryHistory
        firstLabel: Translation.tr("RAM in use")
        tint: root.tint
        seconds: 180
    }
    IrisText { Layout.fillWidth: true; role: IrisText.Name; text: Translation.tr("RAM distribution") }
    VitalsBar {
        Layout.fillWidth: true
        segments: Fmt.valid(root.memory?.occupied) ? root.distribution.map(entry => ({
            tint: entry.tint, level: Fmt.ratio(entry.bytes, root.memory?.total)
        })) : []
    }
    VitalsStats {
        Layout.fillWidth: true
        entries: root.distribution.map(entry => [entry.label, Fmt.bytes(entry.bytes)]).concat([
            [Translation.tr("Available to applications"), Fmt.bytes(root.memory?.available)],
            [Translation.tr("Swap used"), root.memory?.swapTotal > 0 ? Fmt.bytes(root.swapUsed) + " / " + Fmt.bytes(root.memory.swapTotal) : Fmt.missing],
            ["zram", root.zram?.total > 0 ? Fmt.bytes(root.zram.used) + " / " + Fmt.bytes(root.zram.total) : Fmt.missing]
        ])
    }
    IrisText {
        Layout.fillWidth: true
        role: IrisText.Meta
        text: Translation.tr("Available RAM includes free RAM and reclaimable memory. zram is part of swap.")
        wrapMode: Text.WordWrap
    }
    IrisText {
        Layout.fillWidth: true
        role: IrisText.Name
        text: Translation.tr("Largest resident sets")
        visible: (VitalsFeed.topMemory?.length ?? 0) > 0
    }
    Repeater {
        model: VitalsFeed.topMemory?.length ?? 0
        RowLayout {
            id: process
            required property int index
            readonly property var row: VitalsFeed.topMemory[process.index]
            Layout.fillWidth: true
            IrisText {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                role: IrisText.Meta; elide: Text.ElideRight
                text: process.row.name
            }
            IrisText { role: IrisText.Value; text: Fmt.bytes(process.row.rss) }
        }
    }
    IrisText {
        Layout.fillWidth: true
        role: IrisText.Meta
        visible: (VitalsFeed.topMemory?.length ?? 0) > 0
        text: Translation.tr("Resident memory can include pages shared with other processes.")
        wrapMode: Text.WordWrap
    }
}
