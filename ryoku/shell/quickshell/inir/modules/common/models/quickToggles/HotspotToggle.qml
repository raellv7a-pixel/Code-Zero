pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import inir
import inir.services
import Ryoku.Ui.Singletons as Ui

QuickToggleModel {
    id: root

    name: Translation.tr("Hotspot")
    icon: "wifi_tethering"
    toggled: Ui.Hotspot.on
    available: Ui.Hotspot.canToggle
    hasMenu: true
    statusText: toggled ? (Ui.Hotspot.status.ssid ?? "") : Translation.tr("Off")
    tooltipText: Translation.tr("Personal Wi-Fi Hotspot")

    mainAction: () => Ui.Hotspot.toggle(ok => {
        if (!ok) Quickshell.execDetached(["notify-send", root.name, Ui.Hotspot.error, "-a", "Ryoku"]);
    })
    altAction: () => Quickshell.execDetached(["ryoku-shell", "hub", "open", "hotspot"])

    Timer {
        interval: 4000
        repeat: true
        triggeredOnStart: true
        running: GlobalStates.sidebarRightOpen || GlobalStates.waffleActionCenterOpen
          || (GlobalStates.familyQuickSettingsOpen ?? false)
        onTriggered: Ui.Hotspot.refresh(false)
    }

    Component.onCompleted: Ui.Hotspot.refresh(false)
}
