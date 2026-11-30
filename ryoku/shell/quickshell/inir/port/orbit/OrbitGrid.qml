pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as Controls
import Quickshell
import Ryoku.Ui.Singletons as Ui
import qs
import qs.services
import qs.ryokuPort
import qs.modules.common
import qs.modules.iris.components
import qs.modules.iris.state
import qs.modules.iris.style

FocusScope {
    id: root
    required property string outputName
    required property bool opened
    required property bool armed
    readonly property var options: Config.options?.iris?.orbit ?? ({})
    readonly property real d: IrisStyle.density
    readonly property real gap: Math.round(16 * d)
    readonly property bool capturing: opened && (options.previews ?? true) && !GameMode.active
    readonly property bool canMove: armed && IrisWm.moveWindowWithoutFollow
    readonly property int frameInterval: options.previewMode === "live" ? 34 : options.previewMode === "static" ? 0 : 84
    property string workspaceId: ""
    property string windowId: ""
    property string draggedId: ""
    property string dragLabel: ""
    property point dragPosition
    readonly property string query: search.text.trim().toLowerCase()

    readonly property var outputs: Ui.Wm.outputs.filter(output => !output.disabled && !output.mirror
        && output.width > 0 && output.height > 0)
        .sort((a, b) => Number(b.name === root.outputName) - Number(a.name === root.outputName) || a.x - b.x || a.y - b.y)
    readonly property var workspaces: {
        const order = new Map(root.outputs.map((output, i) => [output.name, i]))
        return Ui.Wm.workspaces.filter(ws => order.has(ws.output)).sort((a, b) => order.get(a.output) - order.get(b.output)
            || Number(a.special) - Number(b.special) || Number(b.active) - Number(a.active) || a.index - b.index
            || a.name.localeCompare(b.name))
    }
    readonly property var windowIndex: {
        const byWorkspace = new Map(), byId = new Map()
        for (const w of Ui.Wm.windows) {
            let windows = byWorkspace.get(w.workspace)
            if (!windows) byWorkspace.set(w.workspace, windows = [])
            windows.push(w)
            byId.set(w.id, w)
        }
        return { byWorkspace, byId }
    }
    readonly property var windowsByWorkspace: windowIndex.byWorkspace
    readonly property var captureHandles: {
        const result = new Map()
        if (!root.capturing) return result
        const key = (app, title) => JSON.stringify([app, title])
        const handles = new Map(), counts = new Map()
        for (const t of Ui.Wm.toplevels) {
            const k = key(t.appId || "", t.title || "")
            const list = handles.get(k)
            if (list) list.push(t)
            else handles.set(k, [t])
        }
        for (const w of root.windowIndex.byId.values()) {
            const k = key(w.appId, w.title)
            counts.set(k, (counts.get(k) ?? 0) + 1)
        }
        // A foreign handle does not contain the provider's window ID. Only
        // accept a one-to-one association, never choose by creation order.
        for (const w of root.windowIndex.byId.values()) {
            const k = key(w.appId, w.title), list = handles.get(k)
            if (counts.get(k) !== 1 || list?.length !== 1) continue
            const t = list[0]
            if (!t.screens.length || t.screens.some(screen => screen.name === w.output)) result.set(w.id, t)
        }
        return result
    }

    function matches(window): bool {
        return !root.query || window.title.toLowerCase().includes(root.query) || window.appId.toLowerCase().includes(root.query)
    }
    function select(id, window): void {
        root.workspaceId = id
        root.windowId = window ?? ""
    }
    function initialise(): void {
        const output = root.outputs.find(row => row.name === root.outputName)
        const ws = output?.activeSpecialWorkspace || output?.activeWorkspace
            || root.workspaces.find(row => row.output === root.outputName && row.active)?.id || root.workspaces[0]?.id || ""
        root.select(ws, Ui.Wm.focusedWindow?.workspace === ws ? Ui.Wm.focusedWindow.id : "")
        root.takeQuery()
    }
    function takeQuery(): void {
        if (IrisState.orbitQuery) {
            search.text = IrisState.orbitQuery
            IrisState.orbitQuery = ""
        }
        search.forceActiveFocus()
    }
    function stepWorkspace(delta, moving): void {
        const index = root.workspaces.findIndex(ws => ws.id === root.workspaceId)
        const target = root.workspaces[index + delta]
        if (!target) return
        if (!moving) root.select(target.id)
        else if (root.canMove && root.windowIndex.byId.has(root.windowId)) {
            Ui.Wm.moveWindowToWorkspace(root.windowId, target.id, false)
            root.select(target.id, root.windowId)
        }
    }
    function navigationWindows(all): var {
        const candidates = []
        for (const workspace of root.workspaces) {
            if (!all && workspace.id !== root.workspaceId) continue
            for (const row of root.windowsByWorkspace.get(workspace.id) ?? [])
                if (root.matches(row)) candidates.push(row)
        }
        return candidates
    }
    readonly property var searchResults: root.query ? root.navigationWindows(true) : []
    function stepWindow(delta, all): void {
        const candidates = root.query ? root.searchResults : root.navigationWindows(all)
        if (!candidates.length) return
        const index = candidates.findIndex(row => row.id === root.windowId)
        const next = candidates[index < 0 ? (delta > 0 ? 0 : candidates.length - 1)
            : (index + delta + candidates.length) % candidates.length]
        root.select(next.workspace, next.id)
    }
    function go(id, workspace): void {
        // These IDs came from the provider; the foreign workspace protocol
        // can omit activation even when the provider can dispatch it.
        if (!root.opened || !root.workspaces.some(ws => ws.id === workspace)) return
        if (id) {
            if (!IrisWm.focusWindow(id)) return
        } else Ui.Wm.focusWorkspace(workspace)
        if (root.options.closeOnGo ?? true) IrisState.orbitOpen = false
    }
    function activate(): void {
        if (root.query) {
            const match = root.searchResults.find(row => row.id === root.windowId) ?? root.searchResults[0]
            if (match) {
                root.go(match.id, match.workspace)
                return
            }
            if (!(root.options.askSpotlight ?? true)) return
            IrisState.spotlightQuery = search.text.trim()
            IrisState.orbitOpen = false
            GlobalStates.searchOpen = true
            return
        }
        root.go(root.windowId, root.workspaceId)
    }
    function reveal(card): void {
        const top = card.mapToItem(view.contentItem, 0, 0).y
        if (top < view.contentY) view.contentY = Math.max(0, top)
        else if (top + card.height > view.contentY + view.height)
            view.contentY = Math.max(0, Math.min(top, top + card.height - view.height, view.contentHeight - view.height))
    }
    function startDrag(id, label, position): void {
        root.dragPosition = position
        root.dragLabel = label
        root.draggedId = id
    }
    function finishDrag(): void {
        ghost.Drag.drop()
        root.draggedId = ""
    }
    function cancelDrag(id): void {
        if (root.draggedId && (!id || id === root.draggedId)) {
            ghost.Drag.cancel()
            root.draggedId = ""
        }
    }
    function canDrop(id): bool {
        const window = root.windowIndex.byId.get(root.draggedId)
        return root.canMove && !!window && window.workspace !== id
    }
    function move(id): bool {
        if (!root.canDrop(id)) return false
        Ui.Wm.moveWindowToWorkspace(root.draggedId, id, false)
        root.select(id)
        return true
    }

    Component.onCompleted: root.initialise()
    onOpenedChanged: {
        if (opened) root.initialise()
        else {
            search.clear()
            root.cancelDrag("")
        }
    }
    onWorkspacesChanged: if (opened && !workspaces.some(ws => ws.id === workspaceId)) root.initialise()
    onWindowIndexChanged: if (!root.query && windowId && !windowIndex.byId.has(windowId)) root.windowId = ""
    onSearchResultsChanged: if (opened && root.query && !searchResults.some(row => row.id === windowId)) {
        const first = searchResults[0]
        if (first) root.select(first.workspace, first.id)
        else root.windowId = ""
    }
    Connections {
        target: IrisState
        function onOrbitQueryChanged(): void {
            if (root.opened && IrisState.orbitQuery) root.takeQuery()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.gap
        spacing: root.gap
        RowLayout {
            Layout.fillWidth: true
            spacing: root.gap
            IrisText { text: Translation.tr("Orbit"); role: IrisText.Title }
            IrisControlPlate {
                id: plate
                Layout.fillWidth: true
                implicitHeight: Math.round(36 * root.d)
                TextInput {
                    id: search
                    width: plate.width - 2 * plate.inset
                    height: plate.height - 2 * plate.inset
                    leftPadding: root.gap
                    rightPadding: root.gap
                    verticalAlignment: TextInput.AlignVCenter
                    clip: true
                    color: IrisStyle.text
                    selectionColor: IrisStyle.accent
                    selectedTextColor: IrisStyle.inkOnAccent
                    font.family: IrisStyle.fontMain
                    font.pixelSize: IrisStyle.typeBody
                    Accessible.name: Translation.tr("Find a window")
                    IrisText {
                        x: search.leftPadding
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !search.text.length
                        text: search.Accessible.name
                        color: IrisStyle.textSecondary
                    }
                    Keys.onPressed: event => {
                        const key = event.key
                        if (key === Qt.Key_Escape) {
                            if (root.draggedId) root.cancelDrag("")
                            else IrisState.orbitOpen = false
                        } else if (key === Qt.Key_Return || key === Qt.Key_Enter) root.activate()
                        else if (key === Qt.Key_Tab || key === Qt.Key_Backtab) root.stepWindow(key === Qt.Key_Tab ? 1 : -1, true)
                        else if (key === Qt.Key_Up || key === Qt.Key_Down)
                            root.stepWorkspace(key === Qt.Key_Up ? -1 : 1, !!(event.modifiers & Qt.ControlModifier))
                        else if (!search.text.length && (key === Qt.Key_Left || key === Qt.Key_Right))
                            root.stepWindow(key === Qt.Key_Left ? -1 : 1, false)
                        else if (!search.text.length && key === Qt.Key_Delete && root.windowId) IrisWm.closeWindow(root.windowId)
                        else return
                        event.accepted = true
                    }
                }
            }
            IrisIconButton {
                materialIcon: "close"
                Accessible.name: Translation.tr("Close Orbit")
                onClicked: IrisState.orbitOpen = false
            }
        }

        Flickable {
            id: view
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentHeight: groups.implicitHeight
            contentWidth: width
            clip: true
            // A mouse drag belongs to the thumbnail. Touch can still scroll.
            acceptedButtons: Qt.NoButton
            boundsBehavior: Flickable.StopAtBounds
            Controls.ScrollBar.vertical: IrisScrollBar {}
            Flow {
                id: groups
                width: view.width
                spacing: root.gap
                readonly property int columns: Math.max(1, Math.min(root.outputs.length, Math.floor((width + spacing) / (260 * root.d + spacing))))
                Repeater {
                    model: ScriptModel { values: root.outputs; objectProp: "name" }
                    Column {
                        id: group
                        required property var modelData
                        width: (groups.width - (groups.columns - 1) * groups.spacing) / groups.columns
                        spacing: root.gap
                        IrisText {
                            width: parent.width
                            role: IrisText.Eyebrow
                            text: group.modelData.name
                            elide: Text.ElideRight
                            color: IrisStyle.textSecondary
                        }
                        Repeater {
                            model: ScriptModel { values: root.workspaces.filter(ws => ws.output === group.modelData.name); objectProp: "id" }
                            OrbitWorkspace {
                                id: card
                                required property var modelData
                                width: group.width
                                grid: root
                                output: group.modelData
                                workspace: modelData
                                inViewport: group.y + card.y < view.contentY + view.height
                                    && group.y + card.y + card.height > view.contentY
                            }
                        }
                    }
                }
            }
            IrisText {
                anchors.centerIn: parent
                visible: root.workspaces.length === 0
                text: Translation.tr("No workspaces available")
                color: IrisStyle.textSecondary
            }
        }
        IrisText {
            Layout.fillWidth: true
            visible: root.options.hints ?? true
            role: IrisText.Meta
            elide: Text.ElideRight
            text: Translation.tr("↑ ↓ workspaces · Tab windows · ↵ open · Esc close")
                + (root.canMove ? "  /  " + Translation.tr("Drag a window to another workspace") : "")
            color: IrisStyle.textSecondary
        }
    }

    Rectangle {
        id: ghost
        visible: root.draggedId !== ""
        width: Math.min(200 * root.d, glyph.implicitWidth + 20 * root.d)
        height: 30 * root.d
        x: root.dragPosition.x + 12 * root.d
        y: root.dragPosition.y + 12 * root.d
        z: 20
        color: IrisStyle.accentFill
        radius: IrisStyle.radiusTile
        Drag.active: visible
        Drag.keys: ["style-x-orbit-window"]
        Drag.hotSpot: Qt.point(-12 * root.d, -12 * root.d)
        Drag.supportedActions: Qt.MoveAction
        IrisText {
            id: glyph
            anchors { fill: parent; leftMargin: 10 * root.d; rightMargin: 10 * root.d }
            role: IrisText.Meta
            verticalAlignment: Text.AlignVCenter
            text: root.dragLabel
            elide: Text.ElideRight
            color: IrisStyle.inkOnAccentFill
        }
    }
}
