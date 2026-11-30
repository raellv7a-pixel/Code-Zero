// SPDX-License-Identifier: GPL-3.0-or-later
import QtQml
import Quickshell.Hyprland

Connections {
    id: root
    signal reloaded()
    target: Hyprland
    function onRawEvent(event): void {
        if (event.name === "configreloaded") root.reloaded();
    }
}
