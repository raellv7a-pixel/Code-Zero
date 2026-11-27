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
    readonly property color tint: IrisStyle.identity.purple
    readonly property var vram: Fmt.ratio(root.device?.used, root.device?.total)
    spacing: Math.round(10 * root.d)

    VitalsHeader {
        Layout.fillWidth: true
        title: root.device?.name || Translation.tr("Graphics")
        subtitle: Fmt.valid(root.device?.total) ? Translation.tr("%1 graphics memory").arg(Fmt.bytes(root.device.total)) : ""
        glyph: "developer_board"
        tint: root.tint
        prominent: true
    }
    IrisPopupButton {
        visible: root.devices.length > 1
        maxWidth: root.width
        accessibleName: Translation.tr("Graphics device")
        options: Fmt.options(root.devices)
        current: root.device?.id ?? ""
        onPicked: value => root.picked(value)
    }
    IrisText {
        Layout.fillWidth: true
        role: IrisText.Meta
        visible: root.device === null || !VitalsFeed.monitorGpu
        text: VitalsFeed.monitorGpu ? Translation.tr("No graphics device detected") : Translation.tr("GPU monitoring is disabled")
    }
    IrisText {
        role: IrisText.Metric
        font.pixelSize: IrisStyle.typeDisplay
        text: Fmt.percent(root.device?.usage)
    }
    VitalsGraph {
        Layout.fillWidth: true
        tint: root.tint
        seriesKey: root.device?.id ?? ""
        history: VitalsFeed.monitorGpu ? VitalsFeed.deviceHistory["gpu:" + seriesKey] ?? [] : []
    }
    ColumnLayout {
        Layout.fillWidth: true
        spacing: Math.round(4 * root.d)
        RowLayout {
            Layout.fillWidth: true
            IrisText { role: IrisText.Name; text: "VRAM" }
            Item { Layout.fillWidth: true }
            IrisText { role: IrisText.Value; text: Fmt.percent(root.vram) }
        }
        VitalsBar { Layout.fillWidth: true; tint: root.tint; level: root.vram }
        IrisText {
            Layout.fillWidth: true
            role: IrisText.Meta
            text: Fmt.bytes(root.device?.used) + " / " + Fmt.bytes(root.device?.total)
        }
    }
    VitalsStats {
        Layout.fillWidth: true
        entries: [
            [Translation.tr("Temperature"), Fmt.temperature(root.device?.temp)],
            [Translation.tr("Hotspot"), Fmt.temperature(root.device?.hotspot)],
            [Translation.tr("Power"), Fmt.unit(root.device?.watt, "W", 1)],
            [Translation.tr("Core clock"), Fmt.frequency(root.device?.clock)],
            [Translation.tr("Memory clock"), Fmt.frequency(root.device?.memoryClock)],
            [Translation.tr("Fan speed"), Fmt.valid(root.device?.fanRpm) ? Fmt.unit(root.device.fanRpm, "RPM")
                : Fmt.percent(Fmt.valid(root.device?.fanPercent) ? root.device.fanPercent / 100 : null)]
        ]
    }
    VitalsStats {
        Layout.fillWidth: true
        visible: root.device?.driver || Fmt.valid(root.device?.thermalLimit) ? true : false
        entries: [
            [Translation.tr("Driver"), root.device?.driver || Fmt.missing],
            [Translation.tr("Thermal limit"), Fmt.temperature(root.device?.thermalLimit)]
        ]
    }
}
