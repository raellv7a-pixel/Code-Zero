// SPDX-License-Identifier: GPL-3.0-only
pragma ComponentBehavior: Bound

import QtQuick
import qs.services
import qs.modules.iris.components
import qs.modules.iris.style

Column {
    id: root
    property bool editing: false
    spacing: Math.round(6 * IrisStyle.density)

    IrisText {
        width: root.width
        wrapMode: Text.Wrap
        role: IrisText.Label
        text: Translation.tr("Global shortcut") + " · " + (IrisVoxtype.shortcut || Translation.tr("Not assigned"))
    }
    Flow {
        width: root.width
        spacing: root.spacing
        IrisButton {
            quiet: true
            enabled: IrisVoxtype.available && !IrisVoxtype.busy && !IrisVoxtype.active
                && !IrisVoxtype.value("hotkey.enabled") && !IrisVoxtype.pending
            text: Translation.tr(root.editing ? "Close shortcut editor" : "Edit shortcut")
            onClicked: root.editing = !root.editing
        }
        IrisButton {
            quiet: true
            visible: IrisVoxtype.shortcut.length > 0
            enabled: !IrisVoxtype.busy && !IrisVoxtype.active
            text: Translation.tr("Remove shortcut")
            onClicked: { IrisVoxtype.setShortcut(""); root.editing = false; }
        }
    }
    Loader {
        width: root.width
        active: root.editing && root.visible
        sourceComponent: IrisShortcutCapture {
            width: root.width
            chord: IrisVoxtype.shortcut
            suggested: "SUPER + SHIFT + F9"
            onPicked: chord => IrisVoxtype.setShortcut(chord)
        }
    }
    IrisText {
        width: root.width
        wrapMode: Text.Wrap
        role: IrisText.Meta
        visible: text.length > 0
        text: IrisVoxtype.shortcutError || (IrisVoxtype.value("hotkey.enabled")
            ? Translation.tr("Turn off the VoxType keyboard listener in Prism to use a native shortcut.")
            : IrisVoxtype.pending ? Translation.tr("Waiting for VoxType to apply settings.")
            : IrisVoxtype.shortcut && !IrisVoxtype.boundShortcut ? Translation.tr("Shortcut is not active.") : "")
    }
}
