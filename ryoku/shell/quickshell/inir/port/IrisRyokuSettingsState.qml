pragma Singleton

import QtQuick
import Quickshell
import qs
import qs.modules.iris.prism.core
import qs.modules.iris.prism.model

Singleton {
    id: root

    readonly property var routes: ({
        global: ["general"],
        "language-time": ["general", "Language & time"],
        displays: ["display"],
        input: ["keyboard"],
        cursor: ["pointer"],
        animations: ["movement"],
        windowmanager: ["windows"],
        plugins: ["glass"],
        windowrules: ["windows", "Window rules"],
        layerrules: ["windows", "Layer rules"],
        appoverrides: ["windows", "App overrides"],
        autostart: ["session", "Autostart"],
        environment: ["session", "Environment"],
        gpu: ["power"],
        wifi: ["connections", "Wi-Fi"],
        hotspot: ["connections", "Hotspot"],
        bluetooth: ["connections", "Bluetooth"],
        ethernet: ["connections", "Ethernet"],
        vpn: ["connections", "VPN"],
        dns: ["connections", "DNS"],
        phone: ["connections", "Phone"],
        lockscreen: ["lock"],
        keybinds: ["shortcuts"],
        "quick-apps": ["quickApps"],
        "custom-shortcuts": ["shortcuts", "Custom shortcuts"],
        "bar-studio": ["bar"],
        subshells: ["shellStyles", "Subshells"],
        performance: ["general", "Shell"],
        controls: ["controlCenter"],
        overlays: ["notifications"],
        sidebar: ["sidebars"],
        "sidebars-left": ["sidebars"],
        "sidebars-right": ["sidebars"],
        launcher: ["spotlight"],
        stage: ["desktop"],
        "desktop-scene": ["desktop"],
        visualizer: ["desktop"],
        "desktop-scene-visualizer": ["desktop"],
        "desktop-scene-widgets": ["widgets"],
        recording: ["capture", IrisRecordingSettings.groups.QUALITY],
        gamebar: ["gaming"],
        credits: ["about"]
    })

    function open(section: string): string {
        const parts = section.split("/");
        const route = root.routes[parts[0]] ?? [parts[0]];
        const group = parts[1] ?? route[1] ?? "";
        const page = group ? PrismModel.pageOf(route[0], group) : route[0];
        if (section && !PrismModel.ids.includes(page))
            return "err style-x: no Prism page for " + section;
        if (page) {
            PrismState.go(page);
            if (group) PrismState.pickGroup(page, PrismModel.groupAlias(page, group));
        }
        if (GlobalStates.settingsOverlayOpen) GlobalStates.settingsRaiseRequest++;
        GlobalStates.settingsOverlayOpen = true;
        return "ok";
    }

    function close(): void {
        GlobalStates.settingsOverlayOpen = false;
    }

    function refreshPage(): void {
        if (!GlobalStates.settingsOverlayOpen) return;
        switch (PrismState.page) {
        case "display": IrisDisplaySettings.refresh(); break;
        case "wallpaper": IrisWallpaperSettings.refresh(); break;
        case "shortcuts": IrisShortcutSettings.refresh(); break;
        case "lock": IrisLockSettings.load(); break;
        case "power": IrisPowerSettings.refresh(); break;
        case "capture": IrisRecordingSettings.refresh(); break;
        case "connections": IrisNetworkSettings.refresh(); break;
        case "dictation": case "dictation-audio": case "dictation-service":
            IrisDictationSettings.refresh();
            break;
        case "fastfetch": IrisFastfetchSettings.refresh(); break;
        case "import": IrisImportSettings.refresh(); break;
        case "rashin": IrisRashinSettings.refresh(); break;
        case "addons":
        case "shellStyles": IrisStoreSettings.refresh(PrismState.page); break;
        }
    }

    readonly property Connections settings: Connections {
        target: GlobalStates
        function onSettingsOverlayOpenChanged(): void {
            if (GlobalStates.settingsOverlayOpen) {
                IrisDesktopSettings.open();
                IrisDisplaySettings.refresh();
                IrisWallpaperSettings.refresh();
                IrisShortcutSettings.refresh();
                IrisQuickAppsSettings.refresh();
                root.refreshPage();
            } else {
                IrisShortcutSettings.editing = "";
                IrisDesktopSettings.discard();
            }
        }
    }

    readonly property Connections navigation: Connections {
        target: PrismState
        function onPageChanged(): void { root.refreshPage(); }
    }
}
