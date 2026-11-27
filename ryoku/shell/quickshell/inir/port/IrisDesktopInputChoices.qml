pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io

QtObject {
    id: root

    required property IrisDesktopDocument document
    readonly property string layoutKey: "desktop.input.kbLayout"
    readonly property string variantKey: "desktop.input.kbVariant"
    readonly property string optionsKey: "desktop.input.kbOptions"
    readonly property var layoutCodes: String(document.value(layoutKey) ?? "").split(",")
    readonly property var variantCodes: String(document.value(variantKey) ?? "").split(",")
    readonly property var optionTokens: root.tokens(document.value(optionsKey))
    readonly property string primary: root.layoutCodes[0]
    readonly property string secondary: root.layoutCodes[1] ?? ""
    readonly property var defaultVariant: [{ label: "Default", value: "" }]
    readonly property var noLayout: [{ label: "None", value: "" }]
    readonly property var layoutChoices: layouts.values
    readonly property var primaryVariants: root.defaultVariant.concat(firstVariants.values)
    readonly property var secondaryVariants: root.defaultVariant.concat(secondVariants.values)
    readonly property var cursorChoices: [{ label: "Follow the wallpaper", value: "DYNAMIC" }].concat(cursors.values)
    readonly property string error: [layouts.error, firstVariants.error, secondVariants.error, cursors.error].filter(value => value !== "").join("\n")

    readonly property string swap: "altwin:swap_alt_win"
    readonly property var caps: [
        { label: "Default", value: "" }, { label: "Escape", value: "caps:escape" },
        { label: "Ctrl", value: "ctrl:nocaps" }, { label: "Swap Esc", value: "caps:swapescape" }, { label: "Off", value: "caps:none" }
    ]
    readonly property var compose: [
        { label: "Off", value: "" }, { label: "Right Alt", value: "compose:ralt" }, { label: "Menu", value: "compose:menu" }
    ]
    readonly property var switchKeys: [
        { label: "Off", value: "" }, { label: "Alt+Shift", value: "grp:alt_shift_toggle" },
        { label: "Super+Space", value: "grp:win_space_toggle" }
    ]

    function tokens(value: var): var {
        return String(value ?? "").split(",").map(token => token.trim()).filter(token => token !== "")
    }

    function isLayoutSwitch(option: string): bool {
        return option.startsWith("grp:") && /(?:toggle|switch)$/.test(option)
    }

    function knownOptions(option: string): bool {
        return option === root.swap || root.isLayoutSwitch(option) || root.caps.some(choice => choice.value === option)
            || root.compose.some(choice => choice.value === option)
    }

    function extraOptions(): string { return root.optionTokens.filter(option => !root.knownOptions(option)).join(",") }
    function setExtraOptions(value: var): void {
        const kept = root.optionTokens.filter(option => root.knownOptions(option))
        root.document.stage({ [root.optionsKey]: kept.concat(root.tokens(value)).join(",") })
    }

    function option(matches: var): string { return root.optionTokens.find(matches) ?? "" }
    function setOption(matches: var, choice: string): void {
        const next = root.optionTokens.filter(option => !matches(option))
        if (choice !== "") next.push(choice)
        root.document.stage({ [root.optionsKey]: next.join(",") })
    }

    function joinVariants(variants: var): string {
        while (variants.length > 0 && !variants[variants.length - 1]) variants.pop()
        return variants.join(",")
    }

    function setLayout(index: int, code: string): void {
        if ((root.layoutCodes[index] ?? "") === code) return
        const keys = root.layoutCodes.slice()
        const variants = root.variantCodes.slice()
        if (code === "") {
            keys.splice(index, 1)
            variants.splice(index, 1)
        } else {
            keys[index] = code
            variants[index] = ""
        }
        const updates = { [root.layoutKey]: keys.join(","), [root.variantKey]: root.joinVariants(variants) }
        if (index === 1 && code !== "" && root.secondary === "" && !root.optionTokens.some(option => root.isLayoutSwitch(option)))
            updates[root.optionsKey] = root.optionTokens.concat(["grp:alt_shift_toggle"]).join(",")
        root.document.stage(updates)
    }

    function setVariant(index: int, code: string): void {
        const variants = root.variantCodes.slice()
        variants[index] = code
        root.document.stage({ [root.variantKey]: root.joinVariants(variants) })
    }

    component Catalogue: Process {
        id: job
        required property string topic
        property string desired: ""
        property string fetched: ""
        property string inFlight: ""
        property string error: ""
        property var values: []

        function request(key: string): void {
            if (key !== job.desired) {
                job.desired = key
                job.fetched = ""
                job.values = []
                job.error = ""
            }
            if (job.running || !key || job.fetched === key) return
            job.inFlight = key
            job.command = ["ryoku-hub", "desktop", job.topic]
            if (job.topic === "variants") job.command = job.command.concat([key])
            job.running = true
        }

        stdout: StdioCollector { id: catalogueOutput }
        stderr: StdioCollector { id: catalogueError }
        onExited: (code, status) => {
            const key = job.inFlight
            if (key !== job.desired) {
                Qt.callLater(job.request, job.desired)
                return
            }
            try {
                if (code !== 0 || status !== 0) throw new Error(catalogueError.text.trim() || qsTr("The catalogue backend did not answer."))
                const items = JSON.parse(catalogueOutput.text)
                if (items !== null && !Array.isArray(items)) throw new Error(qsTr("Invalid catalogue response."))
                job.values = (items ?? []).map(item => {
                    if (typeof item === "string") return { label: item, value: item }
                    const name = String(item.name || item.code)
                    const shortName = job.topic === "variants" ? name.match(/^[^(]+\((.+)\)$/)?.[1] : undefined
                    return { label: shortName ?? name, value: String(item.code) }
                })
                job.fetched = key
                job.error = ""
            } catch (e) {
                const title = job.topic === "cursors" ? qsTr("Could not load cursor themes")
                    : job.topic === "layouts" ? qsTr("Could not load keyboard layouts") : qsTr("Could not load keyboard layout styles")
                job.error = title + ": " + String(e.message || e)
            }
        }
    }

    readonly property Catalogue layouts: Catalogue { topic: "layouts" }
    readonly property Catalogue cursors: Catalogue { topic: "cursors" }
    readonly property Catalogue firstVariants: Catalogue { topic: "variants" }
    readonly property Catalogue secondVariants: Catalogue { topic: "variants" }
    onPrimaryChanged: if (root.document.opened) firstVariants.request(root.primary)
    onSecondaryChanged: if (root.document.opened) secondVariants.request(root.secondary)

    function refresh(): void {
        layouts.fetched = ""
        cursors.fetched = ""
        layouts.request("layouts")
        cursors.request("cursors")
        firstVariants.request(root.primary)
        secondVariants.request(root.secondary)
    }
}
