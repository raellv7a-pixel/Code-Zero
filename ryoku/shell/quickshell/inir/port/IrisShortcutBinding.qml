pragma ComponentBehavior: Bound

import QtQuick
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core
import "ryokuSettings/lib/Combos.js" as Combos

Column {
    id: root

    property var spec: null
    property string proposed: ""
    readonly property var bind: spec?.bind ?? null
    readonly property bool family: Combos.isFamilyChord(bind?.combo)
    readonly property string conflict: bind ? IrisShortcutSettings.conflict(proposed, bind.combo, -1) : ""
    readonly property string defaultConflict: bind ? IrisShortcutSettings.conflict(bind.combo, bind.combo, -1) : ""
    spacing: PrismTheme.dp(8)

    IrisShortcutCapture {
        width: root.width
        family: root.family
        chord: root.proposed
        suggested: root.bind ? IrisShortcutSettings.suggestion(root.bind.combo, -1, root.family) : ""
        onPicked: chord => root.proposed = chord
    }
    PrismText {
        width: root.width
        wrapMode: Text.Wrap
        visible: text.length > 0
        text: root.conflict ? Translation.tr("%1 already uses this shortcut.").arg(root.conflict)
            : root.defaultConflict ? Translation.tr("%1 already uses the default shortcut.").arg(root.defaultConflict)
            : root.family ? Translation.tr("Choose a number key for this workspace shortcut.") : ""
    }
    Flow {
        width: root.width
        spacing: PrismTheme.dp(6)
        PrismPill {
            text: Translation.tr("Use this shortcut")
            enabled_: root.bind !== null && root.proposed.length > 0 && !root.conflict
            onClicked: IrisShortcutSettings.setChord(root.bind, root.proposed)
        }
        PrismPill {
            text: Translation.tr("Restore default shortcut")
            tone: "quiet"
            enabled_: root.bind !== null && !root.defaultConflict
            onClicked: IrisShortcutSettings.setChord(root.bind, root.bind.combo)
        }
        PrismPill {
            text: Translation.tr("Disable shortcut")
            tone: "quiet"
            enabled_: root.bind !== null && !IrisShortcutSettings.disabled.includes(root.bind.combo)
            onClicked: IrisShortcutSettings.disable(root.bind)
        }
        PrismPill {
            text: Translation.tr("Cancel")
            tone: "quiet"
            onClicked: IrisShortcutSettings.editing = ""
        }
    }
}
