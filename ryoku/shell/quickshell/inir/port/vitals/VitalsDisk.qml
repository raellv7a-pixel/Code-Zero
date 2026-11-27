pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.iris.components
import qs.modules.iris.style
import "Format.js" as Fmt

ColumnLayout {
    id: root

    required property var device
    required property var devices
    signal picked(string id)
    readonly property real d: IrisStyle.density
    readonly property color tint: IrisStyle.identity.blue
    readonly property var mounts: root.device?.mounts ?? []
    spacing: Math.round(10 * root.d)

    VitalsHeader {
        Layout.fillWidth: true
        title: root.device?.name || Translation.tr("Storage")
        subtitle: root.device ? [root.device.id, root.device.kind === "ssd" ? "SSD" : root.device.kind === "hdd" ? "HDD"
            : root.device.kind === "nvme" ? "NVMe" : "", Fmt.valid(root.device.capacity) ? Fmt.bytes(root.device.capacity, false, true) : ""].filter(Boolean).join(" · ") : ""
        glyph: "hard_drive"
        tint: root.tint
        prominent: true
    }
    IrisPopupButton {
        visible: root.devices.length > 1
        maxWidth: root.width
        accessibleName: Translation.tr("Storage device")
        options: Fmt.options(root.devices)
        current: root.device?.id ?? ""
        onPicked: value => root.picked(value)
    }
    IrisText {
        Layout.fillWidth: true
        visible: root.device === null
        role: IrisText.Meta
        text: Translation.tr("No storage device detected")
    }
    VitalsRates {
        Layout.fillWidth: true
        firstLabel: Translation.tr("Read")
        secondLabel: Translation.tr("Write")
        first: root.device?.read
        second: root.device?.write
    }
    VitalsGraph {
        Layout.fillWidth: true
        tint: root.tint
        secondary: IrisStyle.identity.purple
        fractional: false
        firstLabel: Translation.tr("Read")
        secondLabel: Translation.tr("Write")
        seriesKey: root.device?.id ?? ""
        history: VitalsFeed.deviceHistory["disk:" + seriesKey] ?? []
    }
    VitalsStats {
        Layout.fillWidth: true
        maxColumns: 4
        entries: [
            [Translation.tr("Temperature"), Fmt.temperature(root.device?.temp)],
            [Translation.tr("Device activity"), Fmt.percent(root.device?.busy)],
            [Translation.tr("Health"), root.device?.health === "ok" ? Translation.tr("Passed")
                : root.device?.health === "warning" ? Translation.tr("Warning")
                : root.device?.health === "failing" ? Translation.tr("Failed") : Fmt.missing],
            [Translation.tr("Wear used"), Fmt.percent(root.device?.wear)]
        ]
    }
    IrisText { Layout.fillWidth: true; role: IrisText.Name; text: Translation.tr("Mounted file systems") }
    IrisText {
        Layout.fillWidth: true
        visible: root.mounts.length === 0
        role: IrisText.Meta
        text: Translation.tr("No mounted volumes found")
    }
    Repeater {
        model: root.mounts.length
        ColumnLayout {
            id: volume
            required property int index
            readonly property var reading: root.mounts[volume.index]
            readonly property var used: Fmt.ratio(reading.used, reading.total)
            Layout.fillWidth: true
            spacing: Math.round(4 * root.d)
            RowLayout {
                Layout.fillWidth: true
                IrisText {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    role: IrisText.Value; text: volume.reading.path
                    elide: Text.ElideMiddle
                }
                IrisText { role: IrisText.Meta; text: volume.reading.fs || Fmt.missing }
                IrisText { role: IrisText.Value; text: Fmt.percent(volume.used) }
            }
            VitalsBar { Layout.fillWidth: true; tint: root.tint; level: volume.used }
            IrisText {
                Layout.fillWidth: true
                role: IrisText.Meta
                wrapMode: Text.WordWrap
                text: Translation.tr("%1 used · %2 available · %3 total")
                    .arg(Fmt.bytes(volume.reading.used)).arg(Fmt.bytes(volume.reading.available)).arg(Fmt.bytes(volume.reading.total))
            }
        }
    }
}
