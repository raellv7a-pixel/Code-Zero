pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import "ryokuSettings/Singletons" as Ryoku
import "ryokuSettings/lib/Combos.js" as Combos

Singleton {
    id: root

    property var categories: []
    property bool catalogReady: false
    property string error: ""
    readonly property var document: IrisDesktopSettings.store
    readonly property var rebinds: document.value("desktop.keybindRebinds") ?? {}
    readonly property var disabled: document.value("desktop.keybindDisabled") ?? []

    property string editing: ""
    readonly property var presets: [
        { value: "close", label: "Close window", description: "Close the focused window." },
        { value: "fullscreen", label: "Fullscreen", description: "Toggle fullscreen for the focused window." },
        { value: "togglefloating", label: "Toggle floating", description: "Switch the focused window between tiled and floating." },
        { value: "settings", label: "Settings", description: "Open Style-X settings.", command: "ryoku-shell settings" },
        { value: "launcher", label: "Spotlight", description: "Find and open an app.", command: "ryoku-shell launcher" },
        { value: "clipboard", label: "Clipboard history", description: "Find something you copied earlier.", command: "ryoku-shell clipboard" },
        { value: "quicksettings", label: "Quick settings", description: "Open the quick controls for this screen.", command: "ryoku-shell quicksettings" },
        { value: "wallpaper", label: "Wallpaper picker", description: "Browse and apply wallpapers with Ryogami.", command: "ryogami wallpaper ui" },
        { value: "screenshot", label: "Screenshot", description: "Select a region of the screen to capture.", command: "ryoku-shell screenshot" },
        { value: "exec", label: "Run a custom command", description: "Advanced: run a command you provide." }
    ]

    function presetOf(record: var): var {
        return root.presets.find(item => item.command ? record.action === "exec" && record.value === item.command
            : item.value === (record.action || "exec"));
    }

    function activeBuiltIn(bind: var): bool {
        return bind.kind !== "custom" && !bind.unhonored && !root.disabled.includes(bind.combo);
    }

    function conflict(chord: string, except: string, customIndex: int): string {
        if (!chord) return "";
        const requested = new Set(Combos.expandFamily(chord).map(Combos.normKeys));
        for (const category of root.categories) {
            for (const bind of category.binds ?? []) {
                if (!root.activeBuiltIn(bind) || bind.combo === except) continue;
                if (Combos.expandFamily(Combos.effectiveCombo(root.rebinds, bind.combo))
                    .some(key => requested.has(Combos.normKeys(key))))
                    return Translation.trLabel(bind.label || bind.desc || bind.combo);
            }
        }
        if (IrisQuickAppsSettings.supported) {
            const quickApp = (document.value("wm.hyprland.quickApps") ?? [])
                .find(record => record.enabled && requested.has(Combos.normKeys(record.keys)));
            if (quickApp) return quickApp.name;
        }
        const custom = document.value("desktop.keybinds") ?? [];
        const at = custom.findIndex((record, i) => i !== customIndex && requested.has(Combos.normKeys(record.keys)));
        return at < 0 ? "" : Translation.tr(root.presetOf(custom[at])?.label ?? "Custom shortcuts");
    }

    function suggestion(except: string, customIndex: int, family: bool): string {
        if (!root.catalogReady) return "";
        const candidates = family ? ["SUPER + CTRL + SHIFT + {n}", "CTRL + ALT + {n}", "SUPER + CTRL + ALT + {n}"]
            : ["SUPER + SHIFT + F9", "SUPER + SHIFT + F10", "SUPER + SHIFT + F11", "SUPER + SHIFT + F12", "CTRL + ALT + F9"];
        return candidates.find(chord => !root.conflict(chord, except, customIndex)) ?? "";
    }

    function setChord(bind: var, chord: string): void {
        if (!document.editable || !chord || root.conflict(chord, bind.combo, -1)) return;
        const rebinds = Object.assign({}, root.rebinds);
        if (Combos.normKeys(chord) === Combos.normKeys(bind.combo)) delete rebinds[bind.combo];
        else rebinds[bind.combo] = chord;
        document.stage({
            "desktop.keybindRebinds": rebinds,
            "desktop.keybindDisabled": root.disabled.filter(combo => combo !== bind.combo)
        });
        root.editing = "";
    }

    function disable(bind: var): void {
        if (!document.editable || root.disabled.includes(bind.combo)) return;
        document.stage({ "desktop.keybindDisabled": root.disabled.concat([bind.combo]) });
        root.editing = "";
    }

    function displayChord(bind: var): string {
        if (root.disabled.includes(bind.combo)) return Translation.tr("Disabled");
        return Combos.effectiveCombo(root.rebinds, bind.combo) || bind.chord || Translation.tr("No shortcut");
    }

    function refresh(): void {
        if (!reader.running) reader.running = true;
    }

    readonly property var rows: [{
        section: "shortcuts", group: "Keyboard shortcuts", path: "ryoku.shortcuts.refresh",
        label: "Effective shortcuts", description: "Read the bindings reported by the active window manager.",
        kind: "action", button: "Refresh", run: () => root.refresh(),
        locked: () => reader.running, note: () => root.error
    }].concat(root.categories.reduce((rows, category, i) => {
        (category.binds ?? []).forEach((bind, j) => {
            if (bind.kind === "custom") return;
            const base = {
                section: "shortcuts", group: category.name, path: "ryoku.shortcuts." + (bind.id || `${i}.${j}`),
                label: bind.label || bind.desc || bind.id, glyph: "keyboard",
                description: bind.hint ?? "", keywords: [...(bind.keys ?? []), bind.chord ?? ""]
            };
            if (bind.rebindable && !bind.locked && !bind.unhonored && bind.combo) {
                rows.push(Object.assign(base, {
                    kind: "action", bind,
                    view: Qt.resolvedUrl("IrisShortcutBinding.qml"),
                    expanded: () => root.editing === bind.combo,
                    buttonLabel: () => root.displayChord(bind),
                    buttonGlyph: "edit",
                    run: () => root.editing = root.editing === bind.combo ? "" : bind.combo,
                    locked: () => !document.editable || !Ryoku.Settings.modelsKey("desktop.keybindRebinds")
                        || !Ryoku.Settings.modelsKey("desktop.keybindDisabled"),
                    note: () => ""
                }));
            } else {
                rows.push(Object.assign(base, {
                    kind: "info", state: () => bind.disabled ? Translation.tr("Disabled")
                        : bind.unhonored ? Translation.tr("Unavailable") : (bind.keys ?? []).join(" + ") || bind.chord || "",
                    note: () => bind.unhonored ?? ""
                }));
            }
        });
        return rows;
    }, []))

    Process {
        id: reader
        command: ["ryoku-hub", "keybinds"]
        stdout: StdioCollector { id: result }
        stderr: StdioCollector { id: failure }
        onExited: code => {
            if (code !== 0) {
                root.error = failure.text.trim() || Translation.tr("Could not read keyboard shortcuts.");
                return;
            }
            try {
                const categories = JSON.parse(result.text).categories;
                if (!Array.isArray(categories)) throw new Error("Invalid shortcut catalogue");
                root.categories = categories;
                root.catalogReady = true;
                root.error = root.categories.length ? "" : Translation.tr("No shortcuts reported by the window manager.");
            } catch (_) {
                root.error = Translation.tr("Could not read keyboard shortcuts.");
            }
        }
    }
}
