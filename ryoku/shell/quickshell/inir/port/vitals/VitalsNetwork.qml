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
    readonly property color tint: IrisStyle.identity.green
    readonly property bool wifi: root.device?.kind === "wifi"
    readonly property bool live: root.device?.state === "up"
    readonly property string state: {
        switch (root.device?.state) {
        case "up": return Translation.tr("Link up")
        case "down": return Translation.tr("Link down")
        case "lowerlayerdown": return Translation.tr("No carrier")
        case "dormant": return Translation.tr("Dormant")
        case "notpresent": return Translation.tr("Not present")
        case "testing": return Translation.tr("Testing")
        default: return Translation.tr("Unavailable")
        }
    }
    spacing: Math.round(10 * root.d)

    VitalsHeader {
        Layout.fillWidth: true
        title: root.device?.name || Translation.tr("Network")
        subtitle: root.device ? root.state : Translation.tr("No network interface detected")
        glyph: root.wifi ? "wifi" : "lan"
        tint: root.live ? root.tint : IrisStyle.textSecondary
        prominent: true
    }
    IrisPopupButton {
        visible: root.devices.length > 1
        maxWidth: root.width
        accessibleName: Translation.tr("Network interface")
        options: Fmt.options(root.devices)
        current: root.device?.id ?? ""
        onPicked: value => root.picked(value)
    }
    VitalsRates {
        Layout.fillWidth: true
        firstLabel: Translation.tr("Download")
        secondLabel: Translation.tr("Upload")
        first: root.device?.rx
        second: root.device?.tx
    }
    VitalsGraph {
        Layout.fillWidth: true
        tint: root.tint
        secondary: IrisStyle.identity.blue
        fractional: false
        firstLabel: Translation.tr("Download")
        secondLabel: Translation.tr("Upload")
        seriesKey: root.device?.id ?? ""
        history: VitalsFeed.deviceHistory["net:" + seriesKey] ?? []
    }
    VitalsStats {
        Layout.fillWidth: true
        entries: [
            [Translation.tr("Received"), Fmt.bytes(root.device?.received, false, true)],
            [Translation.tr("Sent"), Fmt.bytes(root.device?.sent, false, true)],
            [Translation.tr("Link speed"), Fmt.unit(root.device?.speed, "Mb/s", 1)]
        ].concat(root.wifi ? [
            [Translation.tr("Wi-Fi network"), root.device?.ssid || Fmt.missing],
            [Translation.tr("Signal"), typeof root.device?.signal === "number"
                ? root.device.signal.toLocaleString(Qt.locale(), "f", 0) + " dBm" : Fmt.missing]
        ] : [])
    }
    VitalsStats {
        Layout.fillWidth: true
        maxColumns: 1
        entries: [
            [Translation.tr("Local IP"), root.device?.ip?.join("  ·  ") || Fmt.missing],
            ["DNS", root.device?.dns?.join("  ·  ") || Fmt.missing]
        ]
    }
}
