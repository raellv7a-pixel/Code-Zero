pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.iris.components
import qs.modules.iris.style
import "Format.js" as Fmt

Column {
    id: root

    required property real plateRadius
    required property var gpu
    required property var disks
    required property var nic
    signal picked(string page, string deviceId)
    readonly property real d: IrisStyle.density
    readonly property bool narrow: width < 310 * root.d
    readonly property bool wide: width >= 460 * root.d
    readonly property var cpu: VitalsFeed.cpu
    readonly property var memory: VitalsFeed.memory
    readonly property var hardware: VitalsFeed.packet.cpu
    readonly property var capacityRows: root.disks
        .map(disk => ({ disk, mount: Fmt.mountOf(disk) })).filter(row => row.mount).slice(0, 2)

    spacing: Math.round(8 * root.d)

    GridLayout {
        width: parent.width
        columns: root.narrow ? 1 : 2
        rowSpacing: root.spacing
        columnSpacing: root.spacing
        VitalsTile {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: 1
            Layout.fillHeight: !root.narrow
            plateRadius: root.plateRadius
            title: Translation.tr("Processor")
            onPicked: root.picked("cpu", "")
            VitalsHeader { width: parent.width; title: Translation.tr("Processor"); glyph: "memory"; tint: IrisStyle.identity.teal }
            RowLayout {
                height: Math.max(implicitHeight, Math.round((root.narrow ? 72 : 108) * root.d))
                width: parent.width
                spacing: Math.round(10 * root.d)
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: Math.round(3 * root.d)
                    IrisText {
                        role: IrisText.Metric
                        font.pixelSize: IrisStyle.typeHero
                        text: Fmt.percent(root.cpu?.usage)
                    }
                    IrisText {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        elide: Text.ElideRight; role: IrisText.Meta
                        text: Fmt.shortCpu(root.hardware?.name) || Fmt.missing
                    }
                }
                VitalsGraph {
                    Layout.fillWidth: true
                    Layout.preferredWidth: parent.width * 0.38
                    compact: true
                    plotHeight: 58
                    tint: IrisStyle.identity.teal
                    history: VitalsFeed.cpuHistory
                }
            }
            VitalsStats {
                width: parent.width
                maxColumns: 3
                minimumCell: 80 * root.d
                entries: [
                    [Translation.tr("Cores / threads"), Fmt.number(root.hardware?.physical) + " / " + Fmt.number(root.hardware?.threads)],
                    [Translation.tr("Frequency"), Fmt.frequency(ResourceUsage.cpuFrequencyMhz)],
                    [Translation.tr("Temperature"), Fmt.temperature(ResourceUsage.cpuTemp > 0 ? ResourceUsage.cpuTemp : null)]
                ]
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: 1
            spacing: root.spacing
            VitalsTile {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                plateRadius: root.plateRadius
                title: Translation.tr("Memory")
                onPicked: root.picked("memory", "")
                VitalsHeader { width: parent.width; title: Translation.tr("Memory"); glyph: "memory_alt"; tint: IrisStyle.identity.yellow }
                RowLayout {
                    width: parent.width
                    spacing: Math.round(6 * root.d)
                    IrisText { role: IrisText.Metric; text: Fmt.percent(Fmt.ratio(root.memory?.used, root.memory?.total)) }
                    VitalsGraph { Layout.fillWidth: true; compact: true; tint: IrisStyle.identity.yellow; history: VitalsFeed.memoryHistory; seconds: 180 }
                }
                IrisText {
                    width: parent.width; elide: Text.ElideRight; role: IrisText.Meta
                    text: Fmt.bytes(root.memory?.used) + " / " + Fmt.bytes(root.memory?.total)
                        + (root.memory?.swapTotal > 0 ? "  ·  " + Translation.tr("Swap") + " " + Fmt.bytes(Fmt.diff(root.memory.swapTotal, root.memory.swapFree)) : "")
                }
                VitalsBar { width: parent.width; level: Fmt.ratio(root.memory?.used, root.memory?.total); tint: IrisStyle.identity.yellow }
            }
            VitalsTile {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                plateRadius: root.plateRadius
                title: Translation.tr("Graphics")
                onPicked: root.picked("gpu", "")
                VitalsHeader {
                    width: parent.width; title: Translation.tr("Graphics"); glyph: "developer_board"; tint: IrisStyle.identity.purple
                    subtitle: root.gpu?.name ?? ""
                }
                RowLayout {
                    width: parent.width
                    spacing: Math.round(6 * root.d)
                    IrisText { role: IrisText.Metric; text: Fmt.percent(root.gpu?.usage) }
                    VitalsGraph {
                        Layout.fillWidth: true; compact: true; tint: IrisStyle.identity.purple
                        history: VitalsFeed.deviceHistory["gpu:" + root.gpu?.id] ?? []
                    }
                }
                IrisText {
                    width: parent.width; elide: Text.ElideRight; role: IrisText.Meta
                    text: Fmt.temperature(root.gpu?.temp) + (Fmt.valid(root.gpu?.total)
                        ? "  ·  VRAM " + Fmt.bytes(root.gpu?.used) + " / " + Fmt.bytes(root.gpu.total) : "")
                }
                VitalsBar { width: parent.width; level: Fmt.ratio(root.gpu?.used, root.gpu?.total); tint: IrisStyle.identity.purple }
            }
        }
    }
    GridLayout {
        width: parent.width
        columns: root.wide ? 3 : 1
        rowSpacing: root.spacing
        columnSpacing: root.spacing
        VitalsTile {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: 2
            Layout.fillHeight: root.wide
            plateRadius: root.plateRadius
            title: Translation.tr("Storage")
            onPicked: root.picked("disk", root.capacityRows[0]?.disk.id ?? "")
            VitalsHeader { width: parent.width; title: Translation.tr("Storage"); glyph: "hard_drive"; tint: IrisStyle.identity.blue }
            IrisText {
                width: parent.width; elide: Text.ElideRight; role: IrisText.Meta
                visible: root.capacityRows.length === 0
                text: Translation.tr("No mounted volumes found")
            }
            Repeater {
                model: root.capacityRows.length
                Column {
                    id: volume
                    required property int index
                    readonly property var entry: root.capacityRows[index]
                    readonly property var level: Fmt.ratio(entry.mount.used, entry.mount.total)
                    width: parent.width
                    spacing: Math.round(3 * root.d)
                    IrisText {
                        width: parent.width; elide: Text.ElideRight; role: IrisText.Meta
                        text: volume.entry.mount.path + "  ·  " + (volume.entry.disk.name || volume.entry.disk.id)
                    }
                    IrisText {
                        width: parent.width; elide: Text.ElideRight; role: IrisText.Value
                        text: Fmt.percent(volume.level) + "  ·  " + Fmt.bytes(volume.entry.mount.available) + " " + Translation.tr("free")
                    }
                    VitalsBar { width: parent.width; level: volume.level; tint: IrisStyle.identity.blue }
                }
            }
        }
        VitalsTile {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: 1
            Layout.fillHeight: root.wide
            plateRadius: root.plateRadius
            title: Translation.tr("Network")
            onPicked: root.picked("network", "")
            VitalsHeader { width: parent.width; title: Translation.tr("Network"); glyph: root.nic?.kind === "ethernet" ? "lan" : "wifi"; tint: IrisStyle.identity.green }
            IrisText { width: parent.width; elide: Text.ElideRight; role: IrisText.Value; text: "↓  " + Fmt.rate(root.nic?.rx) }
            IrisText { width: parent.width; elide: Text.ElideRight; role: IrisText.Value; text: "↑  " + Fmt.rate(root.nic?.tx) }
            VitalsGraph {
                width: parent.width; compact: true; fractional: false; tint: IrisStyle.identity.green
                secondary: IrisStyle.identity.blue; secondLabel: "↑"
                history: VitalsFeed.deviceHistory["net:" + root.nic?.id] ?? []
            }
        }
        VitalsTile {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: 1
            Layout.fillHeight: root.wide
            plateRadius: root.plateRadius
            title: Translation.tr("System")
            navigates: false
            VitalsHeader { width: parent.width; title: Translation.tr("System"); glyph: "schedule"; tint: IrisStyle.textSecondary }
            VitalsStats {
                width: parent.width
                maxColumns: 1
                entries: [
                    [Translation.tr("Uptime"), Fmt.uptime(VitalsFeed.packet.uptime)],
                    [Translation.tr("Processes"), Fmt.number(root.hardware?.processes)]
                ]
            }
        }
    }
}
