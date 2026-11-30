// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound

import QtQml
import Quickshell.Hyprland

QtObject {
    id: reloadBridge
    signal reloaded()

    readonly property Connections listener: Connections {
        target: Hyprland
        function onRawEvent(event): void {
            if (event.name === "configreloaded") reloadBridge.reloaded();
        }
    }
}
