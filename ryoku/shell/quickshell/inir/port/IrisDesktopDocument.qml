pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io

QtObject {
    id: root

    required property bool livePreview
    required property string provider
    property bool opened: false
    property bool loaded: false
    property string error: ""
    property var defaults: ({})
    property var committed: ({})
    property var changes: ({})
    readonly property bool dirty: Object.keys(root.changes).length > 0
    readonly property bool busy: loadPending || restorePending || saveChanges !== null
        || (verb !== "" && verb !== "preview")
    readonly property bool editable: root.opened && root.loaded && !root.busy
    property bool needsRestore: false

    property bool loadPending: false
    property bool restorePending: false
    property bool previewPending: false
    property var saveChanges: null
    property string saveProvider: ""
    property string verb: ""

    function open(): void {
        if (root.opened) return
        root.opened = true
        root.reload()
    }

    function reload(): void {
        if (!root.opened || root.dirty) return
        root.loaded = false
        root.error = ""
        root.loadPending = true
        root.restorePending = root.needsRestore
        root.advance()
    }

    function close(): void {
        root.opened = false
        root.loaded = false
        root.loadPending = false
        root.discardChanges()
    }

    function save(): void {
        if (!root.editable || !root.dirty) return
        root.error = ""
        root.cancelPreview()
        root.saveProvider = root.provider
        root.saveChanges = root.changes
        root.advance()
    }

    function revert(): void {
        if (!root.editable || (!root.dirty && !root.needsRestore)) return
        root.error = ""
        root.loadPending = true
        root.discardChanges()
    }

    function discardChanges(): void {
        root.changes = ({})
        root.cancelPreview()
        root.restorePending = root.needsRestore
        root.advance()
    }

    function cancelPreview(): void {
        previewDelay.stop()
        root.previewPending = false
    }

    function valueIn(data: var, key: string): var {
        let node = data
        for (const segment of key.split(".")) {
            if (!node || typeof node !== "object" || !Object.prototype.hasOwnProperty.call(node, segment)) return undefined
            node = node[segment]
        }
        return node
    }

    function value(key: string): var {
        return Object.prototype.hasOwnProperty.call(root.changes, key) ? root.changes[key] : root.valueIn(root.committed, key)
    }

    function stage(updates: var): void {
        if (!root.editable) return
        const next = Object.assign({}, root.changes)
        let changed = false
        for (const key of Object.keys(updates)) {
            const value = updates[key]
            if (value === undefined || Object.is(root.value(key), value)) continue
            if (Object.is(root.valueIn(root.committed, key), value)) delete next[key]
            else next[key] = value
            changed = true
        }
        if (!changed) return
        root.changes = next
        root.cancelPreview()
        if (!root.dirty) {
            root.restorePending = root.needsRestore
            root.advance()
        } else if (root.livePreview) {
            previewDelay.restart()
        }
    }

    function patched(data: var, edits: var): var {
        for (const key of Object.keys(edits)) {
            const parts = key.split(".")
            let node = data
            for (let i = 0; i + 1 < parts.length; ++i) {
                const part = parts[i]
                const child = Object.prototype.hasOwnProperty.call(node, part) ? node[part] : undefined
                if (!child || typeof child !== "object" || Array.isArray(child)) node[part] = ({})
                node = node[part]
            }
            node[parts[parts.length - 1]] = edits[key]
        }
        return data
    }

    function start(operation: string, command: var): void {
        root.verb = operation
        Qt.callLater(() => desktop.exec(["ryoku-hub", "desktop"].concat(command)))
    }

    function advance(): void {
        if (root.verb !== "" || desktop.running) return
        if (root.saveChanges !== null) {
            // The backend saves a full document. Keep edits made by other
            // clients since this draft opened unless we staged the same leaf.
            root.start("save-base", ["get"])
        } else if (root.restorePending) {
            root.restorePending = false
            root.start("restore", ["restore"])
        } else if (root.loadPending) {
            root.loadPending = false
            root.start("defaults", ["defaults"])
        } else if (root.previewPending && root.opened && root.dirty && root.livePreview) {
            root.previewPending = false
            root.needsRestore = true
            const draft = root.patched(JSON.parse(JSON.stringify(root.committed)), root.changes)
            root.start("preview", ["preview", JSON.stringify(draft)])
        }
    }

    function objectOutput(): var {
        const value = JSON.parse(out.text)
        if (!value || !value.desktop || typeof value.desktop !== "object" || Array.isArray(value.desktop))
            throw new Error(qsTr("The desktop backend returned an incomplete settings document."))
        return value
    }

    property var savedDocument: null
    function finished(code: int, exitStatus: var): void {
        const operation = root.verb
        let failure = code === 0 && exitStatus === 0 ? "" : (err.text.trim() || qsTr("The desktop backend did not complete the request."))
        if (!failure) {
            try {
                switch (operation) {
                case "defaults":
                    if (root.opened && !root.loadPending) {
                        root.defaults = root.objectOutput()
                        root.verb = ""
                        root.start("get", ["get"])
                        return
                    }
                    break
                case "get":
                    if (root.opened && !root.loadPending) {
                        root.committed = root.objectOutput()
                        root.loaded = true
                    }
                    break
                case "save-base":
                    if (root.provider !== root.saveProvider)
                        throw new Error(qsTr("The active compositor changed before the draft could be saved."))
                    root.savedDocument = root.patched(root.objectOutput(), root.saveChanges)
                    root.verb = ""
                    root.start("save", ["save", JSON.stringify(root.savedDocument)])
                    return
                case "save":
                    root.committed = root.savedDocument
                    root.changes = ({})
                    root.needsRestore = false
                    root.restorePending = false
                    root.error = ""
                    break
                case "restore":
                    root.needsRestore = false
                    root.restorePending = false
                    break
                }
            } catch (e) {
                failure = String(e.message || e)
            }
        }
        if (failure) {
            // The backend can persist the document before a live apply fails.
            // Re-read the saved document on Revert and clean up any live state.
            if (operation === "save") {
                root.needsRestore = true
                if (!root.opened || root.loadPending) root.restorePending = true
            }
            const label = operation === "save" || operation === "save-base" ? qsTr("Could not save desktop settings")
                : operation === "preview" ? qsTr("Could not preview desktop settings")
                : operation === "restore" ? qsTr("Could not restore desktop settings") : qsTr("Could not read desktop settings")
            root.error = label + ": " + failure
        } else if (operation === "preview" && !root.busy) {
            root.error = ""
        }
        if (operation === "save" || operation === "save-base") {
            root.savedDocument = null
            root.saveChanges = null
            root.saveProvider = ""
        }
        root.verb = ""
        Qt.callLater(root.advance)
    }

    readonly property Timer previewTimer: Timer {
        id: previewDelay
        interval: 140
        onTriggered: {
            root.previewPending = true
            root.advance()
        }
    }

    readonly property Process runner: Process {
        id: desktop
        stdout: StdioCollector { id: out }
        stderr: StdioCollector { id: err }
        onExited: (code, status) => root.finished(code, status)
    }
}
