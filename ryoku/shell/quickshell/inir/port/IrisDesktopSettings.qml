pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "ryokuSettings/Singletons" as Ryoku
import "ryokuSettings/schema/WindowSettings.js" as WindowSchema
import "ryokuSettings/schema/InputPage.js" as InputSchema

Singleton {
    id: root

    readonly property bool dirty: document.dirty
    readonly property bool busy: document.busy
    readonly property bool canSave: document.editable && Ryoku.Settings.ready && document.provider !== "" && root.dirty
    readonly property bool canRevert: document.editable && (root.dirty || document.needsRestore)
    readonly property bool canReset: document.editable && Ryoku.Settings.ready
    readonly property string status: document.error || root.inputError || (root.busy ? qsTr("Working…")
        : !Ryoku.Settings.ready ? qsTr("Waiting for compositor capabilities…")
        : root.dirty ? (document.livePreview ? qsTr("Unsaved changes. Close settings to discard the live preview.") : qsTr("Unsaved changes. Save to apply them.")) : "")
    property string inputError: ""
    property string loadedProvider: ""

    readonly property IrisDesktopDocument store: IrisDesktopDocument {
        id: document
        livePreview: Ryoku.Settings.supports("liveConfigEval")
        provider: Ryoku.Settings.provider
    }
    IrisDesktopInputChoices { id: input; document: root.store }

    function open(): void {
        if (document.opened) return
        root.inputError = ""
        document.open()
        input.refresh()
    }
    function discard(): void { document.close() }
    function save(): void { if (root.canSave) document.save() }
    function revert(): void { root.inputError = ""; document.revert() }
    function retry(): void { root.inputError = ""; document.reload(); input.refresh() }

    Connections {
        target: Ryoku.Settings
        function onProviderChanged(): void {
            const previous = root.loadedProvider
            root.loadedProvider = Ryoku.Settings.provider
            Ryoku.ProviderSchema.reload()
            if (previous !== "" && previous !== root.loadedProvider && document.opened) {
                root.discard()
                root.open()
            }
        }
    }

    function replaces(spec: var): bool {
        if (spec.comp && spec.comp !== "display" && spec.section !== "display") return true
        return (spec.section === "windows" || spec.section === "keyboard") && (spec.notice || spec.kind === "niriMotion"
            || ["New windows open", "What the compositor draws", "What each corner does"].includes(spec.label))
    }

    readonly property var choiceLabels: ({
        "": "Default", dwindle: "Binary splits", master: "Master and stack", scrolling: "Scrolling", gnomed: "GNOME",
        pop: "Pop", slide: "Slide", flat: "Flat", adaptive: "Adaptive"
    })

    readonly property var gates: ({
        dimStrength: "dimInactive", windowStyle: "animations", wobblyWindows: "animations", borderAngleSpeed: "animatedBorder",
        extendBorderGrab: "resizeOnBorder", hoverIconOnBorder: "resizeOnBorder", resizeCorner: "resizeOnBorder"
    })

    readonly property var inputSelectors: [input.layoutKey, input.variantKey, input.optionsKey, "desktop.cursor.theme"]

    function route(row: var, page: string): var {
        if (page === "animations") return ["windows", "Movement"]
        if (page === "plugins") {
            if (row.group === "FOCUS FLASH") return ["windows", "Movement"]
            if (row.group === "GLASS") return ["windows", "Glass behind apps"]
            if (row.tab === "Cursor motion") return ["keyboard", "Pointer"]
            if (row.group === "KEY SOUNDS") return ["keyboard", "Keyboard"]
            if (row.group === "TOUCH GESTURES") return ["keyboard", "Touch gestures"]
            return ["windows", "Effects"]
        }
        if (page === "input") {
            if (row.group === "TOUCHPAD") return ["keyboard", "Trackpad"]
            if (row.group === "CURSOR" || row.key === "desktop.input.followMouse") return ["keyboard", "Pointer"]
            if (row.group === "POINTER" || row.group === "MOUSE") return ["keyboard", "Mouse"]
            return ["keyboard", "Keyboard"]
        }
        if (row.key.endsWith(".hotCorners")) return ["keyboard", "Hot corners"]
        if (row.group === "POINTER" || row.group === "CLICK TO FOCUS") return ["keyboard", "Pointer"]
        if (row.group === "MODIFIER KEY" || row.group === "KEY SOUNDS") return ["keyboard", "Keyboard"]
        if (row.group === "DRAG GESTURES") return ["keyboard", "Trackpad"]
        if (row.tab === "Display") return ["display", "Colour"]
        if (row.group === "BLUR" || row.group === "OPACITY") return ["windows", "Glass behind apps"]
        if (row.tab === "Motion" || row.group === "MOTION" || row.group === "OVERVIEW" || row.group === "WINDOW SWITCHER")
            return ["windows", "Movement"]
        if (row.tab === "Layout") return ["windows", "Layout"]
        if (row.tab === "Borders") return ["windows", "Borders"]
        return ["windows", "Effects"]
    }

    function permitted(row: var): bool {
        return Ryoku.Settings.supports(row.caps, row.hostCaps) && Ryoku.Settings.modelsKey(row.key)
    }

    function show(row: var, page: string): bool {
        if (!document.loaded || !Ryoku.Settings.ready || !root.permitted(row)) return false
        const value = document.value(row.key)
        if (value !== null && typeof value === "object") return false
        if (row.when) {
            for (const key of Object.keys(row.when))
                if (!row.when[key].includes(document.value(key))) return false
        }
        if (page === "animations" && document.value("desktop.appearance.animations") === false) return false
        if (row.key.startsWith("desktop.appearance.")) {
            const leaf = row.key.split(".").pop()
            const gate = root.gates[leaf] ?? (leaf.startsWith("blur") && leaf !== "blurEnabled" ? "blurEnabled"
                : leaf.startsWith("shadow") && leaf !== "shadowEnabled" ? "shadowEnabled"
                : leaf.startsWith("glow") && leaf !== "glowEnabled" ? "glowEnabled" : "")
            if (gate && document.value("desktop.appearance." + gate) !== true) return false
        }
        if (row.key.startsWith("desktop.input.swipe") && document.value("desktop.input.workspaceSwipe") !== true) return false
        return true
    }

    function headline(value: string): string {
        if (!value || value !== value.toUpperCase()) return value
        return value.charAt(0) + value.slice(1).toLowerCase()
    }

    function choicesFor(row: var): var {
        if (row.key === "desktop.input.followMouse") return [
            { label: "Ignore pointer movement", value: 0 }, { label: "Focus under pointer", value: 1 }, { label: "Click to focus", value: 2 }
        ]
        if (row.key === "desktop.input.swipeFingers") return [{ label: "3", value: 3 }, { label: "4", value: 4 }]
        const stored = document.value(row.key) ?? document.valueIn(document.defaults, row.key)
        return (row.opts ?? []).map(option => ({
            label: row.optLabels?.[option] ?? root.choiceLabels[option] ?? String(option),
            value: typeof stored === "number" ? Number(option) : typeof stored === "boolean" ? String(option) === "true" : option
        }))
    }

    function withCurrent(choices: var, current: var): var {
        if (current === undefined || current === null || choices.some(choice => choice.value === current)) return choices
        return choices.concat([{ label: current === "" ? "Default" : String(current), value: current }])
    }

    readonly property var rangeSteps: ({
        "desktop.appearance.roundingPower": 0.1, "desktop.appearance.blurVibrancy": 0.01, "desktop.appearance.blurNoise": 0.01,
        "desktop.input.mouseScrollFactor": 0.1, "desktop.input.touchScrollFactor": 0.1, "desktop.input.repeatDelay": 50,
        "desktop.cursor.size": 2
    })

    function scalar(row: var, page: string): var {
        if (row.src !== "desktop.json" || !/^(desktop|wm)(\.[a-zA-Z0-9_-]+)+$/.test(row.key ?? "")) return null
        const nativeKinds = { sw: "switch", seg: "choice", chips: "choice", pick: "choice", step: "range", slid: "range", text: "text", color: "text" }
        const nativeKind = nativeKinds[row.ctl]
        if (!nativeKind) return null
        const [section, group] = root.route(row, page)
        const key = row.key
        const kind = nativeKind === "range" && Number(row.lo) > 0 && Number(row.lo) < 0.01 && !row.pct ? "text" : nativeKind
        const range = nativeKind === "range"
        const minimum = Number(row.lo ?? 0)
        const maximum = Number(row.hi ?? (row.pct ? 1 : 100))
        const step = root.rangeSteps[key] ?? (row.ctl === "step" ? 1 : Math.min(1, maximum - minimum < 5 ? 0.01 : (maximum <= 20 ? 0.1 : 1)))
        const part = root.headline(row.group ?? "")
        return {
            section, group, part, kind,
            path: "ryoku." + key, desktopKey: key, desktopAllowed: () => root.permitted(row),
            label: row.label, description: row.desc,
            keywords: [row.tab, part, ...(row.key.split(".").slice(2)), ...(row.keywords ?? [])].filter(Boolean),
            tune: row.adv === true || kind === "range",
            min: minimum, max: maximum, step,
            unit: row.pct ? " %" : row.unit ? (row.unit === "×" || row.unit === "/s" ? row.unit : " " + row.unit) : "",
            scale: row.pct ? 100 : 1,
            placeholder: row.eg ?? (row.ctl === "color" ? "#RRGGBB" : ""),
            get choices() { return kind === "choice" ? root.withCurrent(root.choicesFor(row), document.value(key)) : [] },
            showIf: () => root.show(row, page),
            locked: () => !document.editable,
            state: () => document.value(key) ?? document.valueIn(document.defaults, key) ?? (kind === "switch" ? false : kind === "range" ? minimum : ""),
            set: value => root.setScalar(row, value, range, minimum, maximum)
        }
    }

    function setScalar(row: var, value: var, range: bool, minimum: real, maximum: real): void {
        const key = row.key
        const current = document.value(key) ?? document.valueIn(document.defaults, key)
        if (row.ctl === "color") {
            value = String(value).trim()
            if ((!value && current !== "" && document.valueIn(document.defaults, key) !== "") || (value && !/^#?(?:[0-9a-f]{6}|[0-9a-f]{8})$/i.test(value))) {
                root.inputError = qsTr("Enter a hexadecimal colour such as #336699.")
                return
            }
            if (value && !value.startsWith("#")) value = "#" + value
        } else if (range || (row.ctl === "text" && typeof current === "number")) {
            const text = String(value).trim().replace(",", ".")
            value = Number(text)
            if (!text || !Number.isFinite(value) || (range && (value < minimum || value > maximum))) {
                root.inputError = qsTr("Enter a number within the setting's range.")
                return
            }
        }
        root.inputError = ""
        document.stage({ [key]: value })
    }

    function inputRow(key: string, id: string, label: string, kind: string, state: var, set: var, extras: var): var {
        return Object.assign({
            section: "keyboard", group: "Keyboard", part: "Keyboard", kind, label,
            path: "ryoku." + key + "." + id, desktopKey: key, state, set,
            locked: () => !document.editable
        }, extras)
    }

    function layoutRow(index: int, variant: bool): var {
        const key = variant ? input.variantKey : input.layoutKey
        const id = index === 0 ? "primary" : "secondary"
        const label = variant ? (index === 0 ? "Layout style" : "Second layout style") : (index === 0 ? "Keyboard layout" : "Second layout")
        const state = () => (variant ? input.variantCodes : input.layoutCodes)[index] ?? ""
        const spec = root.inputRow(key, id, label, "choice", state,
            code => { if (variant) input.setVariant(index, code); else input.setLayout(index, code) }, {
                showIf: () => document.loaded && Ryoku.Settings.ready && Ryoku.Settings.modelsKey(key)
                    && (index === 0 || (Ryoku.Settings.supports("keyboardLayoutSwitch") && (!variant || input.secondary !== ""))),
                description: variant ? "Choose a variant for this layout." : "Choose what your keys type.",
                keywords: ["xkb", "language", "qwerty", "azerty"]
            })
        Object.defineProperty(spec, "choices", { enumerable: true, get: () => root.withCurrent(variant
            ? (index === 0 ? input.primaryVariants : input.secondaryVariants)
            : (index === 0 ? input.layoutChoices : input.noLayout.concat(input.layoutChoices)), state()) })
        return spec
    }

    function optionRow(id: string, label: string, choices: var, matches: var, extras: var): var {
        const key = input.optionsKey
        const state = () => input.option(matches)
        const spec = root.inputRow(key, id, label, "choice", state, value => input.setOption(matches, value), Object.assign({
            part: "Key remaps", showIf: () => root.keyOptionsShown(), keywords: ["xkb", "remap"]
        }, extras))
        Object.defineProperty(spec, "choices", { enumerable: true, get: () => root.withCurrent(choices, state()) })
        return spec
    }

    function keyOptionsShown(): bool {
        return document.loaded && Ryoku.Settings.ready && Ryoku.Settings.modelsKey(input.optionsKey)
    }

    readonly property var keyboardRows: [
        root.layoutRow(0, false), root.layoutRow(0, true), root.layoutRow(1, false), root.layoutRow(1, true),
        root.optionRow("switch", "Switch layouts", input.switchKeys, option => input.isLayoutSwitch(option), {
            part: "Keyboard", showIf: () => root.keyOptionsShown() && Ryoku.Settings.supports("keyboardLayoutSwitch") && input.secondary !== "",
            description: "The chord that switches between keyboard layouts.",
            note: () => input.option(option => input.isLayoutSwitch(option)) === "grp:win_space_toggle"
                ? qsTr("Super+Space takes over the Space key. Alt+Shift leaves Shift+Space and AltGr+Space alone.") : ""
        }),
        root.optionRow("caps", "Caps Lock", input.caps, option => input.caps.some(choice => choice.value === option), { description: "Remap Caps Lock to Escape or Ctrl, or switch it off." }),
        root.inputRow(input.optionsKey, "swap", "Swap Alt and Super", "switch", () => input.optionTokens.includes(input.swap),
            on => input.setOption(option => option === input.swap, on ? input.swap : ""), { part: "Key remaps", showIf: () => root.keyOptionsShown() }),
        root.optionRow("compose", "Compose key", input.compose, option => input.compose.some(choice => choice.value === option), { description: "Starts a sequence for accented characters." }),
        root.inputRow(input.optionsKey, "extra", "Extra XKB options", "text", () => input.extraOptions(), value => input.setExtraOptions(value), {
            part: "Key remaps", showIf: () => root.keyOptionsShown(), placeholder: "Comma-separated XKB options", tune: true
        }),
        {
            section: "keyboard", group: "Pointer", part: "Cursor", path: "ryoku.desktop.cursor.theme", desktopKey: "desktop.cursor.theme",
            kind: "choice", label: "Cursor theme", description: "The installed pointer set used in the desktop and new apps.",
            get choices() { return root.withCurrent(input.cursorChoices, document.value("desktop.cursor.theme")) },
            showIf: () => document.loaded && Ryoku.Settings.ready && Ryoku.Settings.modelsKey("desktop.cursor.theme"),
            locked: () => !document.editable,
            state: () => document.value("desktop.cursor.theme") || "DYNAMIC",
            set: value => document.stage({ "desktop.cursor.theme": value })
        }
    ]

    readonly property var scalarRows: {
        const out = []
        const known = new Set()
        const add = (row, page) => {
            if (known.has(row.key)) return
            const spec = root.scalar(row, page)
            if (!spec) return
            known.add(row.key)
            out.push(spec)
        }
        for (const row of WindowSchema.rows) add(row, "windowmanager")
        for (const row of InputSchema.rows) if (!root.inputSelectors.includes(row.key)) add(row, "input")
        for (const row of Ryoku.ProviderSchema.rows) {
            const page = row.page || "windowmanager"
            if (["windowmanager", "animations", "input", "plugins"].includes(page)) add(row, page)
        }
        return out
    }

    readonly property var modelRows: root.scalarRows.concat(root.keyboardRows)
    function reset(section: string, group: string): void {
        if (!root.canReset) return
        const updates = {}
        for (const spec of root.modelRows) {
            if (spec.section !== section || spec.group !== group || !Ryoku.Settings.modelsKey(spec.desktopKey)) continue
            if (spec.desktopAllowed && !spec.desktopAllowed()) continue
            const value = document.valueIn(document.defaults, spec.desktopKey)
            if (value !== undefined && (value === null || typeof value !== "object")) updates[spec.desktopKey] = value
        }
        root.inputError = ""
        document.stage(updates)
    }

    function actions(section: string, group: string): var {
        const key = "ryoku.desktop.transaction." + section + "." + group.toLowerCase().replace(/\s+/g, "-")
        const base = { section, group, kind: "action", part: "Desktop changes", searchable: false }
        const available = () => document.opened && ((section === "windows" && group === "Layout")
            || (section === "keyboard" && group === "Keyboard")
            || root.modelRows.some(spec => spec.section === section && spec.group === group && spec.showIf()))
        return [
            Object.assign({}, base, {
                path: key + ".reset", label: "Stage provider defaults", button: "Reset",
                description: "Reset this group. Nothing is kept until you save.", tune: true,
                showIf: () => available() && root.canReset && root.modelRows.some(spec => spec.section === section && spec.group === group && spec.showIf()),
                run: () => root.reset(section, group)
            }),
            Object.assign({}, base, {
                path: key + ".retry", label: "Reload desktop settings", button: "Retry",
                showIf: () => available() && !root.dirty && !root.busy && ((!document.loaded && document.error) || input.error),
                run: () => root.retry()
            })
        ]
    }

    readonly property var rows: root.modelRows.concat([
        ...root.actions("windows", "Layout"), ...root.actions("windows", "Glass behind apps"),
        ...root.actions("windows", "Effects"), ...root.actions("windows", "Movement"),
        ...root.actions("windows", "Borders"),
        ...root.actions("keyboard", "Keyboard"), ...root.actions("keyboard", "Mouse"),
        ...root.actions("keyboard", "Trackpad"), ...root.actions("keyboard", "Pointer"),
        ...root.actions("keyboard", "Touch gestures"), ...root.actions("keyboard", "Hot corners"),
        ...root.actions("display", "Colour")
    ])
}
