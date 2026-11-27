pragma ComponentBehavior: Bound

import QtQuick
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core
import Ryoku.Ui as Ui
import Ryoku.Ui.Singletons as RyokuUi
import "ryokuSettings/lib/Combos.js" as Combos

Column {
    id: root

    property string chord: ""
    property bool family: false
    property string suggested: ""
    property bool expanded: false
    property bool recording: false
    property string status: ""
    property var modifiers: []
    readonly property var modifierOrder: ["SUPER", "CTRL", "ALT", "SHIFT"]
    readonly property var tokens: root.chord.split("+").map(key => key.trim()).filter(Boolean)
    readonly property var inputSettings: IrisDesktopSettings.store.value("desktop.input") ?? ({})
    readonly property int layoutIndex: Math.max(0, RyokuUi.Wm.keyboardLayouts.indexOf(RyokuUi.Wm.keyboardLayout))
    readonly property var keyLabels: ({ Left: "←", Up: "↑", Down: "↓", Right: "→", Escape: "Esc", Print: "PrtSc" })
    signal picked(string chord)

    spacing: PrismTheme.dp(8)

    function endRecording(): void {
        if (!root.recording) return;
        root.recording = false;
        RyokuUi.Wm.resetSubmap();
        recorder.focus = false;
    }

    function accept(candidate: string): void {
        const finalChord = root.family ? Combos.familyFrom(candidate) : candidate;
        if (!finalChord) {
            root.status = Translation.tr("Choose a number key for this workspace shortcut.");
            return;
        }
        root.status = "";
        root.modifiers = finalChord.split("+").map(key => key.trim()).filter(key => root.modifierOrder.includes(key));
        root.endRecording();
        root.picked(finalChord);
    }

    function pickKey(key: string): void {
        if (root.modifierOrder.includes(key)) {
            root.modifiers = root.modifierOrder.filter(mod => mod === key ? !root.modifiers.includes(mod) : root.modifiers.includes(mod));
            const main = root.tokens.find(token => !root.modifierOrder.includes(token));
            if (main) root.picked(root.modifiers.concat([main]).join(" + "));
        } else {
            root.accept(root.modifiers.concat([key]).join(" + "));
        }
    }

    Component.onDestruction: root.endRecording()

    Flow {
        width: root.width
        spacing: PrismTheme.dp(6)

        PrismPill {
            text: root.recording ? Translation.tr("Press a shortcut…") : Translation.tr("Record keys")
            glyph: "keyboard"
            maxWidth: root.width
            enabled_: RyokuUi.Wm.caps.submap === true
            onClicked: {
                if (root.recording) { root.endRecording(); return; }
                root.status = "";
                recorder.forceActiveFocus();
                root.recording = true;
                RyokuUi.Wm.enterSubmap("record");
            }
        }
        PrismPill {
            text: Translation.tr(root.expanded ? "Hide keyboard" : "Show keyboard")
            tone: "quiet"
            maxWidth: root.width
            onClicked: {
                root.endRecording();
                root.modifiers = root.tokens.filter(key => root.modifierOrder.includes(key));
                root.expanded = !root.expanded;
            }
        }
        PrismPill {
            visible: root.suggested.length > 0
            text: Translation.tr("Suggest a shortcut")
            tone: "quiet"
            maxWidth: root.width
            onClicked: {
                root.endRecording();
                root.status = "";
                root.modifiers = root.suggested.split(" + ").filter(key => root.modifierOrder.includes(key));
                root.picked(root.suggested);
            }
        }
    }

    Item {
        id: recorder
        Keys.priority: Keys.BeforeItem
        onActiveFocusChanged: if (!activeFocus) root.endRecording()
        Keys.onPressed: event => {
            if (!root.recording) return;
            event.accepted = true;
            if (event.isAutoRepeat) return;
            if (event.key === Qt.Key_Escape) { root.endRecording(); return; }
            const chord = Combos.chordFrom(event);
            const held = Combos.formingChord(event);
            if (chord) root.accept(chord);
            else if (event.key === Qt.Key_Ccedilla) root.accept((held ? held + " + " : "") + "ccedilla");
            else root.status = held || Translation.tr("Press the keys together or use the on-screen keyboard.");
        }
    }

    Timer { interval: 15000; running: root.recording; onTriggered: root.endRecording() }

    PrismText {
        width: root.width
        wrapMode: Text.Wrap
        visible: text.length > 0
        text: root.status || (root.recording ? Translation.tr("Press the keys together. Esc cancels recording.") : root.chord)
        font.weight: Font.DemiBold
    }

    Column {
        width: root.width
        visible: root.expanded
        spacing: PrismTheme.dp(8)
        PrismText {
            width: parent.width
            wrapMode: Text.Wrap
            text: Translation.tr("Choose any modifiers, then the main key.")
        }
        Ui.KeyboardMap {
            width: parent.width
            height: implicitHeight
            compact: false
            interactive: true
            layoutCode: String(root.inputSettings.kbLayout ?? "us").split(",")[root.layoutIndex]?.trim() || "us"
            layoutName: Translation.tr(IrisWm.keyboardLayout || layoutCode)
            heading: Translation.tr("Keyboard layout").toUpperCase()
            styleName: String(root.inputSettings.kbVariant ?? "").split(",")[root.layoutIndex]?.trim() ?? ""
            swapAltSuper: String(root.inputSettings.kbOptions ?? "").includes("altwin:swap_alt_win")
            selectedKeys: root.modifiers.concat(root.tokens.filter(key => !root.modifierOrder.includes(key)))
            onKeyPicked: key => root.pickKey(key)
        }
        Flow {
            width: parent.width
            spacing: PrismTheme.dp(4)
            Repeater {
                model: ["F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12", "Escape", "Left", "Up", "Down", "Right", "Print"]
                delegate: PrismPill {
                    required property string modelData
                    text: root.keyLabels[modelData] ?? modelData
                    width: Math.max(implicitWidth, PrismTheme.dp(54))
                    tone: root.tokens.includes(modelData) ? "solid" : "quiet"
                    onClicked: root.pickKey(modelData)
                }
            }
        }
    }
}
