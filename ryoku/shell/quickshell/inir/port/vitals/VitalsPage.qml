pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.services
import qs.modules.iris.components
import qs.modules.iris.style
import "Format.js" as Fmt

Item {
    id: root

    required property bool monitoring
    required property real plateRadius
    required property real availableHeight
    property string page: "overview"
    property string gpuId: ""
    property string diskId: ""
    property string networkId: ""
    readonly property var gpus: VitalsFeed.gpus
    readonly property var disks: VitalsFeed.packet.disks ?? []
    readonly property var interfaces: VitalsFeed.packet.interfaces ?? []
    readonly property var gpu: Fmt.first(root.gpus, root.gpuId, entry => entry.path === VitalsFeed.primaryGpu)
    readonly property var disk: Fmt.first(root.disks, root.diskId, entry => entry.mounts?.some(mount => mount.path === "/"))
    readonly property var nic: Fmt.first(root.interfaces, root.networkId, entry => entry.primary)
    readonly property real d: IrisStyle.density

    readonly property bool wide: width >= 595 * d
    implicitHeight: Math.round(Math.min(475 * root.d, root.availableHeight))

    function updateInterest(): void { VitalsFeed.observe(root, root.monitoring, root.page === "memory") }
    onPageChanged: root.updateInterest()
    onMonitoringChanged: {
        if (root.monitoring) root.page = "overview"
        root.updateInterest()
    }
    Component.onCompleted: root.updateInterest()
    Component.onDestruction: VitalsFeed.observe(root, false, false)

    ColumnLayout {
        anchors.fill: parent
        spacing: Math.round(10 * root.d)

        GridLayout {
            Layout.fillWidth: true
            columns: root.wide ? 2 : 1
            columnSpacing: Math.round(12 * root.d)
            rowSpacing: Math.round(8 * root.d)
            VitalsHeader {
                Layout.fillWidth: true
                Layout.preferredWidth: root.wide ? root.width * 0.38 : 1
                Layout.minimumWidth: 0
                glyph: "monitoring"
                title: Translation.tr("Vitals")
                subtitle: [Fmt.shortCpu(VitalsFeed.packet.cpu?.name), Fmt.shortGpu(root.gpu?.name),
                    Fmt.valid(VitalsFeed.memory?.total) ? Fmt.bytes(VitalsFeed.memory.total) + " RAM" : ""].filter(Boolean).join(" · ") || " "
                subtitleLines: 2
                prominent: true
                tint: IrisStyle.identity.teal
            }
            IrisSegmented {
                Layout.fillWidth: true
                Layout.preferredWidth: root.wide ? root.width * 0.62 : 1
                Layout.minimumWidth: 0
                accessibleName: Translation.tr("Vitals")
                pictured: width >= 332 * root.d
                glyphOnly: !pictured
                options: [
                    { value: "overview", label: "Overview", glyph: "monitor_heart" },
                    { value: "cpu", label: "CPU", glyph: "memory" },
                    { value: "gpu", label: "GPU", glyph: "developer_board" },
                    { value: "memory", label: "Memory", glyph: "memory_alt" },
                    { value: "disk", label: "Disk", glyph: "hard_drive" },
                    { value: "network", label: "Network", glyph: "wifi" }
                ]
                current: root.page
                onPicked: value => root.page = value
            }
        }
        Flickable {
            id: scroll
            Layout.fillHeight: true
            Layout.fillWidth: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: 1
            clip: true
            contentWidth: width
            contentHeight: pageLoader.item?.implicitHeight ?? 0
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            ScrollBar.vertical: IrisScrollBar { id: scrollBar }

            Loader {
                id: pageLoader
                width: Math.max(0, scroll.width - (root.page === "overview" && root.wide ? 0 : scrollBar.implicitWidth))
                sourceComponent: {
                    switch (root.page) {
                    case "cpu": return cpuPage
                    case "gpu": return gpuPage
                    case "memory": return memoryPage
                    case "disk": return diskPage
                    case "network": return networkPage
                    default: return overviewPage
                    }
                }
                onLoaded: {
                    scroll.cancelFlick()
                    scroll.contentY = 0
                    if (IrisStyle.motionEnabled && root.monitoring) reveal.restart()
                    else pageLoader.opacity = 1
                }
                NumberAnimation on opacity {
                    id: reveal
                    running: false
                    from: 0; to: 1
                    duration: IrisStyle.duration(170)
                    easing.type: IrisStyle.feedbackEasing
                }
            }
        }
    }
    Component {
        id: overviewPage
        VitalsOverview {
            plateRadius: root.plateRadius
            gpu: root.gpu
            disks: root.disks
            nic: root.nic
            onPicked: (page, deviceId) => {
                if (page === "disk" && deviceId) root.diskId = deviceId
                root.page = page
            }
        }
    }
    Component { id: cpuPage; VitalsCpu {} }
    Component {
        id: gpuPage
        VitalsGpu {
            device: root.gpu
            devices: root.gpus
            onPicked: id => root.gpuId = id
        }
    }
    Component { id: memoryPage; VitalsMemory {} }
    Component {
        id: diskPage
        VitalsDisk {
            device: root.disk
            devices: root.disks
            onPicked: id => root.diskId = id
        }
    }
    Component {
        id: networkPage
        VitalsNetwork {
            device: root.nic
            devices: root.interfaces
            onPicked: id => root.networkId = id
        }
    }
}
