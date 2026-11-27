pragma Singleton

import QtQuick
import Quickshell
import qs.services
import "ryokuSettings/Singletons" as Ryoku
import "ryokuSettings/lib/Combos.js" as Combos

Singleton {
    id: root

    readonly property var document: IrisDesktopSettings.store
    readonly property var page: ({ id: "session", cluster: 3, title: "Session", icon: "login" })
    readonly property string layerKey: "wm.hyprland.layerRules"
    readonly property var match: [textField("class", "Application class"), textField("title", "Window title")]
    readonly property var values: ({
        idleinhibit: choices(["always", "focus", "fullscreen"], ["Always", "Focus", "Fullscreen"]),
        suppressevent: choices(["maximize", "fullscreen", "activate", "activatefocus"], ["Maximize", "Fullscreen", "Activate", "Activate focus"])
    })
    readonly property var textActions: ["opacity", "size", "move", "workspace", "columnwidth", "minsize", "maxsize", "scrollfactor"]
    readonly property var effectFields: [choiceField("blur", "Blur", choices(["inherit", "off"], ["Inherit", "Off"])),
        choiceField("shadow", "Shadow", choices(["inherit", "off"], ["Inherit", "Off"])),
        choiceField("dim", "Dimming", choices(["inherit", "off"], ["Inherit", "Off"])),
        choiceField("anim", "Animations", choices(["inherit", "off"], ["Inherit", "Off"])),
        choiceField("opaque", "Force opaque", choices(["inherit", "on"], ["Inherit", "On"]))]

    function choices(values: var, labels: var): var {
        return values.map((value, i) => ({ value, label: labels?.[i] ?? value }));
    }

    function textField(key, label, placeholder, when) {
        return { kind: "text", key, label, placeholder: placeholder ?? "", when };
    }

    function choiceField(key, label, options, when) {
        return { kind: "choice", key, label, choices: options, when };
    }

    function row(key: string, section: string, group: string, label: string, description: string, config: var): var {
        return Object.assign({
            section, group, path: "ryoku." + key, label, description, kind: "list", fullWidth: true,
            view: Qt.resolvedUrl("IrisDesktopList.qml"),
            showIf: () => document.loaded && Ryoku.Settings.modelsKey(key)
                && (document.value(key) !== undefined || document.valueIn(document.defaults, key) !== undefined),
            locked: () => !document.editable,
            state: () => document.value(key) ?? [], set: next => document.stage({ [key]: next })
        }, config);
    }

    function validateMatch(record: var): string {
        return record.class.trim() || record.title.trim() ? "" : "Enter an application class or window title.";
    }

    function prepareRule(record: var): var {
        record.value = root.values[record.action]?.some(choice => choice.value === record.value)
            ? record.value : root.values[record.action]?.[0]?.value ?? (root.textActions.includes(record.action) ? record.value : "");
        return record;
    }

    function validateShortcut(record: var, index: int): string {
        if (!IrisShortcutSettings.catalogReady) return "Wait for shortcuts to load.";
        if (!IrisShortcutSettings.presets.some(action => action.value === record.action)) return "Choose an action.";
        if (!Combos.normKeys(record.keys)) return "Enter a shortcut.";
        if (record.action === "exec" && !record.value.trim()) return "Enter a command to launch.";
        const conflict = IrisShortcutSettings.conflict(record.keys, "", index);
        return conflict ? Translation.tr("%1 already uses this shortcut.").arg(conflict) : "";
    }

    readonly property var rows: [
        row("desktop.autostart", "session", "Autostart", "Autostart commands", "Run these commands at the next login.", {
            fields: [textField("command", "Command")], fresh: () => ({ command: "" }), readout: record => record.command,
            validate: record => record.command.trim() ? "" : "Enter a command."
        }),
        row("desktop.env", "session", "Environment", "Session variables", "Export these environment variables at the next login.", {
            fields: [textField("key", "Variable name"), textField("value", "Value")],
            fresh: () => ({ key: "", value: "" }), readout: record => record.key,
            validate: record => /^[A-Za-z_][A-Za-z0-9_]*$/.test(record.key) ? "" : "Enter a valid variable name."
        }),
        row("desktop.windowRules", "windows", "Window rules", "Window rules", "Apply one action to windows matching a class or title.", {
            fields: root.match.concat([
                choiceField("action", "Action", () => root.choices(Ryoku.Settings.windowRuleActions)),
                textField("value", "Value", "", record => root.textActions.includes(record.action)),
                choiceField("value", "Value", record => root.values[record.action] ?? [], record => Boolean(root.values[record.action]))
            ]),
            showIf: () => document.loaded && Ryoku.Settings.modelsKey("desktop.windowRules") && Ryoku.Settings.windowRuleActions.length > 0,
            fresh: () => ({ class: "", title: "", action: Ryoku.Settings.windowRuleActions[0], value: "" }),
            readout: record => `${record.class || record.title} · ${record.action}`,
            validate: record => root.validateMatch(record) || (root.textActions.includes(record.action) && !record.value.trim() ? "Enter a value for this action." : ""),
            prepare: record => root.prepareRule(record)
        }),
        row(root.layerKey, "windows", "Layer rules", "Layer rules", "Apply effects to layer-shell surfaces matched by namespace.", {
            fields: [textField("namespace", "Namespace"), choiceField("action", "Action",
                choices(["blur", "blurpopups", "ignorealpha", "noanim", "dimaround", "xray", "abovelock"],
                    ["Blur", "Blur popups", "Ignore alpha", "No animations", "Dim around", "Blur X-ray", "Show above lock"])),
                textField("value", "Alpha threshold", "0.2", record => record.action === "ignorealpha")],
            fresh: () => ({ namespace: "", action: "blur", value: "" }), readout: record => `${record.namespace} · ${record.action}`,
            validate: record => !record.namespace.trim() ? "Enter a namespace."
                : record.action === "ignorealpha" && (!record.value.trim() || !(Number(record.value) >= 0 && Number(record.value) <= 1))
                    ? "Enter an alpha threshold from 0 to 1." : "",
            prepare: record => Object.assign(record, { value: record.action === "ignorealpha" ? record.value : "" })
        }),
        row("desktop.appOverrides", "windows", "App overrides", "App overrides", "Set appearance for one app without changing the desktop defaults.", {
            fields: root.match.concat([textField("opacity", "Opacity (0–1; −1 inherits)"), textField("rounding", "Rounding (−1 inherits)"),
                textField("borderSize", "Border width (−1 inherits)")], root.effectFields),
            fresh: () => ({ class: "", title: "", opacity: -1, rounding: -1, borderSize: -1,
                blur: "inherit", shadow: "inherit", dim: "inherit", anim: "inherit", opaque: "inherit" }),
            readout: record => record.class || record.title,
            validate: record => root.validateMatch(record) || (![record.opacity, record.rounding, record.borderSize]
                .every(value => String(value).trim() && Number.isFinite(Number(value))) ? "Enter a number or −1 to inherit." : ""
                ), prepare: record => Object.assign(record, { opacity: Number(record.opacity), rounding: Math.round(Number(record.rounding)),
                    borderSize: Math.round(Number(record.borderSize)) })
        }),
        row("desktop.keybinds", "shortcuts", "Custom shortcuts", "Custom shortcuts", "Add bindings on top of the desktop shortcut catalogue.", {
            fields: [
                choiceField("action", "Action", IrisShortcutSettings.presets),
                { key: "keys", label: "Shortcut", kind: "shortcut" },
                textField("value", "Command", "", record => record.action === "exec"),
                { kind: "switch", key: "release", label: "Trigger on release", when: record => record.action === "exec" || record.release === true }
            ],
            fresh: () => ({ keys: "", action: "", value: "", release: false }),
            editRecord: record => Object.assign({}, record, { action: IrisShortcutSettings.presetOf(record)?.value ?? record.action }),
            readout: record => {
                const action = IrisShortcutSettings.presetOf(record);
                const label = Translation.tr(action?.label ?? "Unavailable");
                return `${label} · ${record.keys}${action?.value === "exec" ? " · " + record.value : ""}`;
            },
            validate: (record, index) => root.validateShortcut(record, index),
            suggest: index => IrisShortcutSettings.suggestion("", index, false),
            prepare: record => {
                const preset = IrisShortcutSettings.presets.find(action => action.value === record.action);
                return Object.assign(record, { keys: record.keys.trim(), action: preset.command ? "exec" : preset.value,
                    value: preset.command ?? (preset.value === "exec" ? record.value : "") });
            }
        })
    ]
}
