pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style
import qs.ryokuPort
import qs.services
import qs.services.deferred

FocusScope {
    id: root

    property Component searchComponent
    property bool searching: false
    signal toolRequested(string key)
    signal dismissed()

    readonly property real d: IrisStyle.density
    readonly property real headHeight: Math.round(52 * d)
    readonly property real inset: Math.round(12 * d)
    readonly property alias navigationWidth: rail.width
    readonly property var store: IrisAppMenuStore
    property string section: "apps"
    property string categoryId: ""
    property string folderId: ""
    property string focusKey: ""
    property Item returnFocus: null
    property var dragged: null
    property point dragPoint: Qt.point(0, 0)
    property var pendingDrop: null
    property bool searchFocusPending: false

    readonly property var sections: [
        { id: "apps", title: Translation.tr("All Apps"), glyph: "apps" },
        { id: "favorites", title: Translation.tr("Favorites"), glyph: "star" },
        { id: "folders", title: Translation.tr("Folders"), glyph: "folder" },
        { id: "categories", title: Translation.tr("Categories"), glyph: "category" }
    ]
    readonly property var tools: [
        { id: "action", title: Translation.tr("Actions"), glyph: "bolt" },
        { id: "shellCommand", title: Translation.tr("Command"), glyph: "terminal" },
        { id: "math", title: Translation.tr("Calculator"), glyph: "calculate" },
        { id: "clipboard", title: Translation.tr("Clipboard"), glyph: "content_paste" },
        { id: "emojis", title: Translation.tr("Emoji"), glyph: "mood" },
        { id: "webSearch", title: Translation.tr("Web Search"), glyph: "travel_explore" }
    ]
    readonly property var categoryMeta: ({
        AudioVideo: [Translation.tr("Multimedia"), "subscriptions"],
        Audio: [Translation.tr("Audio"), "music_note"],
        Video: [Translation.tr("Video"), "movie"],
        Development: [Translation.tr("Development"), "code"],
        Education: [Translation.tr("Education"), "school"],
        HealthFitness: [Translation.tr("Health & Fitness"), "fitness_center"],
        Game: [Translation.tr("Games"), "sports_esports"],
        Graphics: [Translation.tr("Graphics"), "palette"],
        Network: [Translation.tr("Internet"), "language"],
        Office: [Translation.tr("Office"), "description"],
        Science: [Translation.tr("Science"), "science"],
        Settings: [Translation.tr("Settings"), "settings"],
        System: [Translation.tr("System"), "memory"],
        Utility: [Translation.tr("Utilities"), "construction"],
        Other: [Translation.tr("Other"), "category"]
    })
    readonly property var currentFolder: folderId ? store.folders.find(folder => folder.id === folderId) ?? null : null
    readonly property string scope: currentFolder ? "members" : categoryId ? "category" : section
    readonly property bool sortable: scope === "apps" || scope === "category"
    readonly property bool reorderable: scope === "favorites" || scope === "folders" || scope === "members"
    readonly property bool listMode: store.view === "list"
    readonly property string title: currentFolder?.name ?? (categoryId ? categoryMeta[categoryId]?.[0] :
        sections.find(page => page.id === section)?.title) ?? ""
    readonly property var folderRows: store.folders.map(folder => root.folderRow(folder))
    readonly property var favoriteRows: {
        const favorites = []
        const folders = new Map(root.folderRows.map(row => [row.key, row]))
        for (const key of store.favorites) {
            const row = key.startsWith("app:") ? root.appRow(key.slice(4)) : folders.get(key)
            if (row) favorites.push(row)
        }
        return favorites
    }
    readonly property var rows: {
        if (root.scope === "members") {
            const rows = []
            for (const id of root.currentFolder.apps) {
                const row = root.appRow(id)
                if (row) rows.push(row)
            }
            return rows
        }
        if (root.scope === "folders") return root.folderRows
        if (root.scope === "favorites") return root.favoriteRows
        if (root.scope === "categories") {
            const counts = ({})
            for (const entry of store.entries) {
                for (const id of store.categoriesFor(entry)) counts[id] = (counts[id] ?? 0) + 1
            }
            return store.categoryIds.filter(id => counts[id] && root.categoryMeta[id]).map(id => ({
                key: "category:" + id, kind: "category", id: id, count: counts[id],
                title: root.categoryMeta[id][0], glyph: root.categoryMeta[id][1]
            }))
        }
        return (root.categoryId ? store.entries.filter(entry => store.categoriesFor(entry).includes(root.categoryId))
            : store.entries).map(entry => ({ key: "app:" + entry.id, kind: "app", id: entry.id, title: entry.name || entry.id, app: entry }))
    }
    readonly property int selectedIndex: focusKey ? rows.findIndex(row => row.key === focusKey) : -1
    readonly property var selected: rows[selectedIndex] ?? null
    readonly property string emptyTitle: ({
        apps: Translation.tr("No apps to show"), category: Translation.tr("No apps in this category"),
        categories: Translation.tr("No categories to show"), favorites: Translation.tr("No favorites yet"),
        folders: Translation.tr("No folders yet"), members: Translation.tr("This folder is empty")
    })[scope]
    readonly property string emptyDetail: ({
        apps: Translation.tr("Manage hidden apps in App Menu settings."),
        favorites: Translation.tr("Drag apps or folders to Favorites, or add them from their options."),
        folders: Translation.tr("Create a folder to organize apps without moving or copying them."),
        members: Translation.tr("Add apps from their options or drop an app on Folders.")
    })[scope] ?? ""

    function appRow(id: string): var {
        const entry = store.byId[id]
        if (!entry || store.isHidden(id)) return null
        return { key: "app:" + id, kind: "app", id: id, title: entry.name || entry.id, app: entry }
    }

    function folderRow(folder: var): var {
        return folder ? { key: "folder:" + folder.id, kind: "folder", id: folder.id, title: folder.name, folder: folder } : null
    }

    function focusSearch(): void {
        if (searchLoader.item) {
            searchFocusPending = false
            searchLoader.item.focusInput()
        } else searchFocusPending = true
    }

    function chooseSection(id: string): void {
        LauncherSearch.query = ""
        root.section = id
        root.categoryId = ""
        root.folderId = ""
        root.focusKey = ""
        catalog.positionViewAtBeginning()
    }

    function select(index: int): void {
        if (!root.rows.length) return
        const next = Math.max(0, Math.min(root.rows.length - 1, index))
        root.focusKey = root.rows[next].key
        catalog.forceLayout()
        catalog.positionViewAtIndex(next, GridView.Contain)
    }

    function focusGrid(end: bool): bool {
        if (!root.rows.length) return false
        root.select(root.selectedIndex >= 0 ? root.selectedIndex : end ? root.rows.length - 1 : 0)
        catalog.forceActiveFocus(Qt.TabFocusReason)
        return true
    }

    function stepGrid(delta: int): void {
        root.select(root.selectedIndex < 0 ? 0 : root.selectedIndex + delta)
    }

    function showRow(row: var): void {
        if (!row) return
        root.focusKey = row.key
        if (row.kind === "app") {
            if (!store.isHidden(row.id) && store.launch(row.app)) root.dismissed()
            return
        }
        if (row.kind === "folder") root.folderId = row.id
        else root.categoryId = row.id
        root.focusKey = ""
        catalog.positionViewAtBeginning()
        if (!root.focusGrid(false)) focusSearch()
    }

    function showShelfRow(row: var, location: string): void {
        if (!row) return
        if (row.kind === "folder") root.chooseSection(location)
        root.showRow(row)
    }

    function back(): bool {
        if (actions.close()) return true
        if (root.dragged) {
            root.finishDrag(true)
            return true
        }
        if (root.searching) return false
        if (root.folderId || root.categoryId) {
            const key = root.folderId ? "folder:" + root.folderId : "category:" + root.categoryId
            root.folderId = ""
            root.categoryId = ""
            root.focusKey = key
            if (!root.focusGrid(false)) root.focusSearch()
            return true
        }
        if (root.section !== "apps") {
            root.chooseSection("apps")
            root.focusSearch()
            return true
        }
        return false
    }

    function handleBrowseKey(event: var): bool {
        if (root.searching) return false
        if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
            if (!root.focusGrid(event.key === Qt.Key_Up)) root.focusHeader()
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.showRow(root.selected ?? root.rows[0])
        } else if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
            root.selectedOptions()
        } else if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
            closeButton.forceActiveFocus(Qt.BacktabFocusReason)
        } else if (event.key === Qt.Key_Tab) {
            if (shelves.visible) favoriteShelf.focusLabel()
            else root.focusHeader()
        } else if (event.key !== Qt.Key_Escape || !root.back()) return false
        event.accepted = true
        return true
    }

    function focusHeader(): void {
        const first = [backButton, optionsButton, newButton, addButton, sortButton, viewButton].find(button => button.visible)
        first?.forceActiveFocus(Qt.TabFocusReason)
    }

    function closeOrBack(): void {
        if (root.back()) return
        if (root.searching) {
            LauncherSearch.query = ""
            root.focusSearch()
        } else root.dismissed()
    }

    function openSettings(): void {
        root.dismissed()
        GlobalStates.openSettingsAt("appMenu", "")
    }

    function choice(label: string, icon: string, run: var, enabled = true, submenu = false, danger = false): var {
        return { label: label, icon: icon, run: run, enabled: enabled, submenu: submenu, danger: danger }
    }

    function menuLocation(item: Item): point {
        return item.mapToItem(root, Math.min(item.width * 0.55, 126 * root.d), item.height - 3 * root.d)
    }

    function selectedOptions(): void {
        if (!root.selected && !root.focusGrid(false)) return
        root.showOptions(root.selected, catalog.currentItem ?? optionsButton)
    }

    function showOptions(row: var, item: Item, location = root.scope, focusTarget = catalog): void {
        if (!row) return
        if (focusTarget === catalog) root.focusKey = row.key
        if (row.kind === "category") return
        root.returnFocus = focusTarget
        const at = root.menuLocation(item)
        const id = row.id
        const folder = root.currentFolder
        const options = []
        options.push(root.choice(Translation.tr("Open"), row.kind === "folder" ? "folder_open" : "open_in_new",
            () => focusTarget === catalog ? root.showRow(row) : root.showShelfRow(row, location)))
        const favorite = store.isFavorite(row.key)
        options.push(root.choice(favorite ? Translation.tr("Remove from Favorites") : Translation.tr("Add to Favorites"),
            favorite ? "star_half" : "star", () => store.toggleFavorite(row.key)))
        if (row.kind === "app") {
            const dockId = id.replace(/\.desktop$/i, "")
            const pinned = IrisDockPins.pins.some(pin => pin.toLowerCase() === dockId.toLowerCase())
            options.push(root.choice(pinned ? Translation.tr("Unpin from Dock") : Translation.tr("Pin to Dock"),
                "keep", () => { if (IrisDockPins.ready) TaskbarApps.togglePin(dockId) }, IrisDockPins.ready))
            options.push(root.choice(Translation.tr("Add to Folder…"), "create_new_folder", () => root.chooseFolderFor(id, at), true, true))
            if (folder) options.push(root.choice(Translation.tr("Remove from Folder"), "folder_off", () => store.removeFromFolder(folder.id, id)))
        } else {
            options.push(root.choice(Translation.tr("Rename Folder…"), "edit", () => root.askFolderName(row.folder, []), true, true))
            options.push(root.choice(Translation.tr("Add Apps…"), "playlist_add", () => root.chooseAppsFor(row.folder, at), true, true))
        }
        if (location === "favorites" || location === "folders" || location === "members") {
            const siblings = root.rowsIn(location)
            const index = siblings.findIndex(item => item.key === row.key)
            if (index > 0) {
                const previous = siblings[index - 1]
                options.push(root.choice(Translation.tr("Move Earlier"), "arrow_upward", () => root.reorder(row, previous, location)))
            }
            if (index >= 0 && index + 1 < siblings.length) {
                const afterNext = siblings[index + 2] ?? null
                options.push(root.choice(Translation.tr("Move Later"), "arrow_downward", () => root.reorder(row, afterNext, location)))
            }
        }
        if (row.kind === "app") {
            options.push(root.choice(Translation.tr("Hide from App Menu"), "visibility_off", () => store.setHidden(id, true)))
        } else {
            options.push(root.choice(Translation.tr("Delete Folder…"), "delete", () => {
                actions.ask(Translation.tr("Delete Folder"), Translation.tr("Delete “%1”? Its apps will stay installed.").arg(row.title),
                    "", Translation.tr("Delete"), false, () => store.deleteFolder(id))
            }, true, true, true))
        }
        actions.showChoices(row.title, options, at)
    }

    function chooseFolderFor(id: string, at: point): void {
        const options = store.folders.map(folder => root.choice(folder.name, "folder", () => store.addToFolder(folder.id, id),
            !folder.apps.includes(id)))
        options.unshift(root.choice(Translation.tr("New Folder…"), "create_new_folder", () => root.askFolderName(null, [id]), true, true))
        actions.showChoices(Translation.tr("Add to Folder"), options, at)
    }

    function chooseAppsFor(folder: var, at: point): void {
        if (!folder) return
        const members = new Set(folder.apps)
        const options = store.entries.filter(entry => !members.has(entry.id))
            .map(entry => root.choice(entry.name || entry.id, "apps", () => store.addToFolder(folder.id, entry.id)))
        if (!options.length) options.push(root.choice(Translation.tr("No apps to add"), "info", null, false))
        actions.showChoices(Translation.tr("Add Apps"), options, at)
    }

    function chooseAppsInCurrentFolder(item: Item): void {
        root.returnFocus = item
        root.chooseAppsFor(root.currentFolder, root.menuLocation(item))
    }

    function askFolderName(folder: var, ids: var): void {
        actions.ask(folder ? Translation.tr("Rename Folder") : Translation.tr("New Folder"), "", folder?.name ?? "",
            folder ? Translation.tr("Rename") : Translation.tr("Create"), true, name => {
                if (folder) store.renameFolder(folder.id, name)
                else {
                    const id = store.createFolder(name, ids)
                    if (!id) return
                    root.chooseSection("folders")
                    root.showRow(root.folderRow(store.folders.find(folder => folder.id === id)))
                }
            })
    }

    function rowsIn(location: string): var {
        return location === "favorites" ? root.favoriteRows : location === "folders" ? root.folderRows : root.rows
    }

    function reorder(row: var, before: var, location: string): void {
        if (before?.key === row.key) return
        if (location === "favorites") {
            if (!store.isFavorite(row.key)) store.toggleFavorite(row.key)
            store.moveFavorite(row.key, before?.key ?? null)
        } else if (location === "folders") store.moveFolder(row.id, before?.id ?? null)
        else if (location === "members") store.moveInFolder(root.folderId, row.id, before?.id ?? null)
        if (location === root.scope) root.focusKey = row.key
    }

    function startDrag(row: var, scenePosition: point): void {
        root.dragPoint = root.mapFromItem(null, scenePosition.x, scenePosition.y)
        root.focusKey = row.key
        root.pendingDrop = null
        root.dragged = row
    }

    function moveDrag(scenePosition: point): void {
        if (root.dragged) root.dragPoint = root.mapFromItem(null, scenePosition.x, scenePosition.y)
    }

    function finishDrag(canceled: bool): void {
        if (!root.dragged) return
        if (canceled) dragGhost.Drag.cancel()
        else dragGhost.Drag.drop()
        const row = root.dragged
        const drop = root.pendingDrop
        root.dragged = null
        root.pendingDrop = null
        if (!drop || canceled) return
        if (drop.target === "favorites") {
            if (!store.isFavorite(row.key)) store.toggleFavorite(row.key)
            else store.moveFavorite(row.key, null)
        } else if (drop.target === "folders") {
            root.returnFocus = catalog
            root.chooseFolderFor(row.id, root.dragPoint)
        } else if (drop.target === "apps") {
            store.removeFromFolder(root.folderId, row.id)
        } else if (drop.target === "reorder") {
            const location = drop.location ?? root.scope
            const siblings = root.rowsIn(location)
            const index = drop.row ? siblings.findIndex(target => target.key === drop.row.key) : -1
            root.reorder(row, index >= 0 ? siblings[index + (drop.after ? 1 : 0)] ?? null : null, location)
        } else if (drop.target === "folder") store.addToFolder(drop.row.id, row.id)
        else if (drop.target === "group") {
            root.returnFocus = catalog
            root.askFolderName(null, [drop.row.id, row.id])
        }
    }

    function canDropOnSection(id: string): bool {
        if (!root.dragged) return false
        if (id === "favorites") return true
        if (id === "folders") return root.dragged.kind === "app"
        return id === "apps" && root.scope === "members"
    }

    function requestSectionDrop(id: string, drop: var): void {
        drop.acceptProposedAction()
        root.pendingDrop = { target: id }
    }

    onSearchingChanged: if (searching) {
        actions.close()
        root.finishDrag(true)
    }
    onCurrentFolderChanged: if (folderId && !currentFolder) folderId = ""

    Keys.onEscapePressed: root.closeOrBack()

    Item {
        id: rail
        width: Math.round(Math.min(root.width * 0.4, (root.width < 570 * root.d ? 168 : 210) * root.d))
        anchors.top: parent.top
        anchors.bottom: parent.bottom

        RowLayout {
            id: railHead
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: root.inset
            anchors.rightMargin: Math.round(7 * root.d)
            height: root.headHeight
            spacing: Math.round(4 * root.d)
            IrisText {
                Layout.fillWidth: true
                text: Translation.tr("App Menu")
                role: IrisText.Name
                font.weight: IrisStyle.weight(Font.DemiBold)
                elide: Text.ElideRight
            }
            IconButton {
                id: closeButton
                label: Translation.tr("Close App Menu")
                glyph: "close"
                onClicked: root.dismissed()
                KeyNavigation.tab: appLinks.itemAt(0)
            }
        }
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: railHead.bottom
            anchors.leftMargin: root.inset
            anchors.rightMargin: root.inset
            height: 1
            color: IrisStyle.hairline
        }

        Flickable {
            id: railScroll
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: railHead.bottom
            anchors.bottom: settingsButton.top
            anchors.topMargin: Math.round(7 * root.d)
            anchors.bottomMargin: Math.round(6 * root.d)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            contentWidth: width
            contentHeight: destinations.height
            ScrollBar.vertical: StyledScrollBar {}

            Column {
                id: destinations
                x: Math.round(6 * root.d)
                width: railScroll.width - x * 2
                spacing: Math.round(2 * root.d)
                Repeater {
                    id: appLinks
                    model: root.sections
                    delegate: RailButton {
                        id: sectionButton
                        required property var modelData
                        label: modelData.title
                        glyph: modelData.glyph
                        selected: !root.searching && root.section === modelData.id
                        onClicked: root.chooseSection(modelData.id)
                        Rectangle {
                            anchors.fill: parent
                            radius: IrisStyle.radiusSmall
                            color: IrisStyle.tintFill(IrisStyle.accent)
                            border.width: 1
                            border.color: IrisStyle.accent
                            visible: sectionDrop.containsDrag
                        }
                        DropArea {
                            id: sectionDrop
                            anchors.fill: parent
                            keys: ["iris-app-menu"]
                            enabled: root.canDropOnSection(sectionButton.modelData.id)
                            onDropped: drop => root.requestSectionDrop(sectionButton.modelData.id, drop)
                        }
                    }
                }
                IrisText {
                    text: Translation.tr("Tools")
                    role: IrisText.Group
                    leftPadding: Math.round(10 * root.d)
                    topPadding: Math.round(10 * root.d)
                    bottomPadding: Math.round(3 * root.d)
                    height: implicitHeight
                }
                Repeater {
                    model: root.tools
                    delegate: RailButton {
                        required property var modelData
                        label: modelData.title
                        glyph: modelData.glyph
                        selected: false
                        onClicked: root.toolRequested(modelData.id)
                    }
                }
            }
        }
        RailButton {
            id: settingsButton
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: Math.round(6 * root.d)
            label: Translation.tr("App Menu Settings")
            glyph: "settings"
            onClicked: root.openSettings()
            Keys.onTabPressed: event => {
                root.focusSearch()
                event.accepted = true
            }
        }
        Rectangle {
            id: railRule
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            readonly property real fade: Math.min(0.25, IrisStyle.radiusPanel / Math.max(1, height))
            gradient: Gradient {
                GradientStop { position: 0; color: "transparent" }
                GradientStop { position: railRule.fade; color: IrisStyle.hairline }
                GradientStop { position: 1 - railRule.fade; color: IrisStyle.hairline }
                GradientStop { position: 1; color: "transparent" }
            }
        }
    }

    Item {
        id: rightPane
        anchors.left: rail.right
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom

        Item {
            anchors.fill: parent
            anchors.topMargin: root.headHeight
            visible: !root.searching

            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: root.inset
                anchors.topMargin: 0
                height: 1
                color: IrisStyle.hairline
            }
            Column {
                id: shelves
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.topMargin: 1
                anchors.leftMargin: root.inset
                anchors.rightMargin: root.inset
                visible: root.scope === "apps"
                height: visible ? implicitHeight : 0
                Shelf {
                    id: favoriteShelf
                    destination: root.sections[1]
                    items: root.favoriteRows
                    emptyLabel: Translation.tr("No favorites yet")
                    onNext: folderShelf.focusLabel()
                    onPrevious: root.focusSearch()
                }
                Shelf {
                    id: folderShelf
                    destination: root.sections[2]
                    items: root.folderRows
                    emptyLabel: Translation.tr("No folders yet")
                    onNext: root.focusHeader()
                    onPrevious: favoriteShelf.focusTail()
                }
            }
            RowLayout {
                id: toolbar
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: shelves.bottom
                anchors.leftMargin: root.inset
                anchors.rightMargin: root.inset
                height: Math.round(46 * root.d)
                spacing: Math.round(3 * root.d)
                IconButton {
                    id: backButton
                    visible: root.scope === "members" || root.scope === "category"
                    label: Translation.tr("Back")
                    glyph: "arrow_back"
                    onClicked: root.back()
                }
                IrisText {
                    Layout.fillWidth: true
                    text: root.title
                    role: IrisText.Title
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    Accessible.role: Accessible.Heading
                }
                IconButton {
                    id: optionsButton
                    // Keep the affordance available before a keyboard selection exists.
                    visible: root.rows.length > 0 && root.scope !== "categories"
                    label: Translation.tr("Item options")
                    glyph: "more_horiz"
                    onClicked: root.selectedOptions()
                }
                IconButton {
                    id: newButton
                    visible: root.scope === "folders"
                    label: Translation.tr("New Folder")
                    glyph: "create_new_folder"
                    onClicked: {
                        root.returnFocus = newButton
                        root.askFolderName(null, [])
                    }
                }
                IconButton {
                    id: addButton
                    visible: root.scope === "members"
                    label: Translation.tr("Add Apps")
                    glyph: "playlist_add"
                    onClicked: root.chooseAppsInCurrentFolder(addButton)
                }
                IconButton {
                    id: sortButton
                    visible: root.sortable
                    label: root.store.order === "asc" ? Translation.tr("Sort Z to A") : Translation.tr("Sort A to Z")
                    glyph: root.store.order === "asc" ? "south" : "north"
                    onClicked: root.store.setOrder(root.store.order === "asc" ? "desc" : "asc")
                }
                IconButton {
                    id: viewButton
                    label: root.listMode ? Translation.tr("Grid View") : Translation.tr("List View")
                    glyph: root.listMode ? "grid_view" : "view_list"
                    onClicked: root.store.setView(root.listMode ? "grid" : "list")
                    Keys.onDownPressed: root.focusGrid(false)
                    Keys.onTabPressed: event => {
                        if (!root.focusGrid(false)) closeButton.forceActiveFocus(Qt.TabFocusReason)
                        event.accepted = true
                    }
                }
            }

            GridView {
                id: catalog
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: toolbar.bottom
                anchors.bottom: reorderWell.top
                anchors.leftMargin: root.inset
                anchors.rightMargin: root.inset
                clip: true
                activeFocusOnTab: count > 0
                interactive: !root.dragged
                keyNavigationEnabled: false
                boundsBehavior: Flickable.StopAtBounds
                readonly property int columns: root.listMode ? 1 : Math.max(1, Math.floor(width / (94 * root.d)))
                cellWidth: Math.max(1, Math.floor(width / columns))
                cellHeight: Math.round((root.listMode ? 43 : 100) * root.d)
                currentIndex: root.selectedIndex
                model: ScriptModel { values: root.rows; objectProp: "key" }
                ScrollBar.vertical: StyledScrollBar {}
                Accessible.role: Accessible.List
                Accessible.name: root.title
                Keys.onTabPressed: closeButton.forceActiveFocus(Qt.TabFocusReason)
                Keys.onBacktabPressed: viewButton.forceActiveFocus(Qt.BacktabFocusReason)
                onActiveFocusChanged: if (activeFocus && root.selectedIndex < 0) root.select(0)
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Down) root.stepGrid(columns)
                    else if (event.key === Qt.Key_Up) {
                        if (root.selectedIndex >= columns) root.stepGrid(-columns)
                        else root.focusSearch()
                    } else if (event.key === Qt.Key_Left && !root.listMode) root.stepGrid(-1)
                    else if (event.key === Qt.Key_Right && !root.listMode) root.stepGrid(1)
                    else if (event.key === Qt.Key_Home) root.select(0)
                    else if (event.key === Qt.Key_End) root.select(root.rows.length - 1)
                    else if (event.key === Qt.Key_PageDown) root.stepGrid(columns * Math.max(1, Math.floor(height / cellHeight)))
                    else if (event.key === Qt.Key_PageUp) root.stepGrid(-columns * Math.max(1, Math.floor(height / cellHeight)))
                    else if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) root.showRow(root.selected)
                    else if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) root.selectedOptions()
                    else if (event.text.length > 0 && event.text.charCodeAt(0) >= 32
                        && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
                        LauncherSearch.query = event.text
                        root.focusSearch()
                    } else return
                    event.accepted = true
                }
                delegate: IrisAppMenuTile {
                    id: tile
                    required property int index
                    required property var modelData
                    readonly property bool otherDrag: !!root.dragged && root.dragged.key !== entry.key
                    entry: root.rows[index] ?? modelData
                    listMode: root.listMode
                    width: catalog.cellWidth
                    height: catalog.cellHeight
                    current: root.focusKey === entry.key && (catalog.activeFocus || actions.opened || !!root.dragged)
                    dragging: !!root.dragged
                    acceptsReorder: otherDrag && root.reorderable
                    acceptsDrop: otherDrag && root.dragged.kind === "app"
                        && ((root.sortable && entry.kind === "app") || (root.scope === "favorites" && entry.kind === "folder"))
                    onActivated: root.showRow(entry)
                    onOptionsRequested: root.showOptions(entry, tile)
                    onDragStarted: scenePosition => root.startDrag(entry, scenePosition)
                    onDragMoved: scenePosition => root.moveDrag(scenePosition)
                    onDragFinished: canceled => root.finishDrag(canceled)
                    onDropped: (after, into) => root.pendingDrop = {
                        target: into ? (entry.kind === "folder" ? "folder" : "group") : "reorder",
                        row: entry, after: after
                    }
                }
            }
            ColumnLayout {
                anchors.centerIn: catalog
                width: Math.min(catalog.width - 16 * root.d, 320 * root.d)
                spacing: 8 * root.d
                visible: root.rows.length === 0
                MaterialSymbol {
                    Layout.alignment: Qt.AlignHCenter
                    text: root.scope === "favorites" ? "star" : root.scope === "members" || root.scope === "folders" ? "folder_open" : "apps"
                    iconSize: Math.round(34 * root.d)
                    color: IrisStyle.muted
                }
                IrisText {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    role: IrisText.Name
                    text: root.emptyTitle
                    wrapMode: Text.WordWrap
                }
                IrisText {
                    visible: text.length > 0
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    role: IrisText.Meta
                    text: root.emptyDetail
                    wrapMode: Text.WordWrap
                }
                IrisButton {
                    visible: root.scope === "folders"
                    Layout.alignment: Qt.AlignHCenter
                    text: Translation.tr("New Folder")
                    onClicked: {
                        root.returnFocus = newButton
                        root.askFolderName(null, [])
                    }
                    Keys.onReturnPressed: click()
                    Keys.onEnterPressed: click()
                }
                IrisButton {
                    id: emptyFolderAdd
                    visible: root.scope === "members"
                    Layout.alignment: Qt.AlignHCenter
                    text: Translation.tr("Add Apps")
                    onClicked: root.chooseAppsInCurrentFolder(emptyFolderAdd)
                    Keys.onReturnPressed: click()
                    Keys.onEnterPressed: click()
                }
            }
            Rectangle {
                id: reorderWell
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: root.inset
                anchors.rightMargin: root.inset
                height: Math.round((visible ? 37 : 6) * root.d)
                visible: !!root.dragged && root.reorderable && root.rows.length > 1
                radius: IrisStyle.radiusSmall
                color: endDrop.containsDrag ? IrisStyle.tintFillHover(IrisStyle.accent) : IrisStyle.fill
                border.width: 1
                border.color: endDrop.containsDrag ? IrisStyle.accent : IrisStyle.hairline
                IrisText {
                    anchors.centerIn: parent
                    text: Translation.tr("Drop to move to the end")
                    role: IrisText.Meta
                }
                DropArea {
                    id: endDrop
                    anchors.fill: parent
                    keys: ["iris-app-menu"]
                    enabled: reorderWell.visible
                    onDropped: drop => {
                        drop.acceptProposedAction()
                        root.pendingDrop = { target: "reorder", row: null }
                    }
                }
            }
        }

        Loader {
            id: searchLoader
            anchors.fill: parent
            z: 2
            sourceComponent: root.searchComponent
            onLoaded: if (root.searchFocusPending) root.focusSearch()
        }
    }

    Rectangle {
        id: dragGhost
        z: 4
        x: Math.round(root.dragPoint.x - width / 2)
        y: Math.round(root.dragPoint.y - height / 2)
        width: Math.min(label.implicitWidth + 22 * root.d, 188 * root.d)
        height: Math.round(30 * root.d)
        radius: IrisStyle.capsule(height)
        color: IrisStyle.surfaceHighestOpaque
        border.width: 1
        border.color: IrisStyle.accent
        visible: !!root.dragged
        Drag.active: visible
        Drag.hotSpot: Qt.point(width / 2, height / 2)
        Drag.keys: ["iris-app-menu"]
        Drag.supportedActions: Qt.MoveAction
        Drag.proposedAction: Qt.MoveAction
        IrisText {
            id: label
            anchors.centerIn: parent
            width: Math.min(implicitWidth, dragGhost.width - 12 * root.d)
            text: root.dragged?.title ?? ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            role: IrisText.Meta
        }
    }

    IrisAppMenuActions {
        id: actions
        anchors.fill: parent
        z: 5
        onClosed: {
            const target = root.returnFocus
            root.returnFocus = null
            if (target === catalog) {
                if (!root.focusGrid(false)) root.focusSearch()
            } else if (target?.visible && target.enabled) target.forceActiveFocus(Qt.PopupFocusReason)
            else root.focusSearch()
        }
    }

    component Shelf: Item {
        id: shelf
        required property var destination
        required property var items
        required property string emptyLabel
        readonly property bool expanded: root.height >= 264 * root.d
        signal next()
        signal previous()

        width: parent.width
        height: Math.round((expanded ? 42 : 29) * root.d)

        function focusLabel(): void { heading.forceActiveFocus(Qt.TabFocusReason) }
        function focusTail(): void {
            if (tiles.visible) tiles.forceActiveFocus(Qt.BacktabFocusReason)
            else heading.forceActiveFocus(Qt.BacktabFocusReason)
        }

        RailButton {
            id: heading
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(106 * root.d)
            height: Math.min(shelf.height, Math.round(31 * root.d))
            label: shelf.destination.title
            glyph: shelf.destination.glyph
            onClicked: {
                root.chooseSection(shelf.destination.id)
                root.focusHeader()
            }
            Keys.onTabPressed: {
                if (tiles.visible) tiles.forceActiveFocus(Qt.TabFocusReason)
                else shelf.next()
            }
            Keys.onBacktabPressed: shelf.previous()
            Rectangle {
                anchors.fill: parent
                radius: IrisStyle.radiusSmall
                color: IrisStyle.tintFill(IrisStyle.accent)
                border.width: 1
                border.color: IrisStyle.accent
                visible: shelfDrop.containsDrag
            }
            DropArea {
                id: shelfDrop
                anchors.fill: parent
                keys: ["iris-app-menu"]
                enabled: root.canDropOnSection(shelf.destination.id)
                onDropped: drop => root.requestSectionDrop(shelf.destination.id, drop)
            }
        }
        IrisText {
            anchors.left: heading.right
            anchors.leftMargin: 8 * root.d
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: shelf.expanded && shelf.items.length === 0
            text: shelf.emptyLabel
            role: IrisText.Meta
            elide: Text.ElideRight
        }
        ListView {
            id: tiles
            anchors.left: heading.right
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            clip: true
            visible: shelf.expanded && shelf.items.length > 0
            orientation: ListView.Horizontal
            boundsBehavior: Flickable.StopAtBounds
            interactive: !root.dragged
            keyNavigationEnabled: true
            Accessible.role: Accessible.List
            Accessible.name: shelf.destination.title
            model: ScriptModel { values: tiles.visible ? shelf.items : []; objectProp: "key" }
            ScrollBar.horizontal: StyledScrollBar {}
            Keys.onReturnPressed: root.showShelfRow(shelf.items[currentIndex], shelf.destination.id)
            Keys.onEnterPressed: root.showShelfRow(shelf.items[currentIndex], shelf.destination.id)
            Keys.onSpacePressed: root.showShelfRow(shelf.items[currentIndex], shelf.destination.id)
            Keys.onTabPressed: shelf.next()
            Keys.onBacktabPressed: shelf.focusLabel()
            Keys.onPressed: event => {
                if (event.key !== Qt.Key_Menu && !(event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) return
                root.showOptions(shelf.items[currentIndex], tiles.currentItem ?? heading, shelf.destination.id, tiles)
                event.accepted = true
            }
            delegate: IrisAppMenuTile {
                id: preview
                required property var modelData
                required property int index
                readonly property bool otherDrag: !!root.dragged && root.dragged.key !== entry.key
                entry: shelf.items[index] ?? modelData
                listMode: true
                compact: true
                horizontal: true
                width: Math.min(tiles.width, Math.round(126 * root.d))
                height: tiles.height
                current: tiles.activeFocus && tiles.currentIndex === index
                dragging: !!root.dragged
                acceptsReorder: otherDrag && (shelf.destination.id === "favorites" || root.dragged.kind === "folder")
                acceptsDrop: otherDrag && root.dragged.kind === "app" && entry.kind === "folder"
                onActivated: root.showShelfRow(entry, shelf.destination.id)
                onOptionsRequested: {
                    tiles.currentIndex = index
                    root.showOptions(entry, preview, shelf.destination.id, tiles)
                }
                onDragStarted: scenePosition => root.startDrag(entry, scenePosition)
                onDragMoved: scenePosition => root.moveDrag(scenePosition)
                onDragFinished: canceled => root.finishDrag(canceled)
                onDropped: (after, into) => root.pendingDrop = {
                    target: into ? "folder" : "reorder", row: entry, after: after, location: shelf.destination.id
                }
            }
        }
    }

    component IconButton: IrisButton {
        id: button
        required property string label
        required property string glyph
        implicitWidth: Math.round(31 * root.d)
        implicitHeight: implicitWidth
        quiet: true
        focusPolicy: Qt.StrongFocus
        Accessible.name: button.label
        Keys.onReturnPressed: click()
        Keys.onEnterPressed: click()
        ToolTip.visible: button.buttonHovered
        ToolTip.delay: 500
        ToolTip.text: button.label
        MaterialSymbol {
            anchors.centerIn: parent
            text: button.glyph
            color: button.foreground
            iconSize: Math.round(18 * root.d)
        }
    }

    component RailButton: IrisButton {
        id: button
        required property string label
        required property string glyph
        width: parent.width
        height: Math.round(31 * root.d)
        quiet: true
        focusPolicy: Qt.StrongFocus
        Accessible.name: button.label
        Accessible.selectable: true
        Accessible.selected: selected
        Keys.onReturnPressed: click()
        Keys.onEnterPressed: click()
        onActiveFocusChanged: {
            if (activeFocus && button.parent === destinations) {
                const top = button.y
                const bottom = top + button.height
                if (top < railScroll.contentY) railScroll.contentY = top
                else if (bottom > railScroll.contentY + railScroll.height) railScroll.contentY = bottom - railScroll.height
            }
        }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Math.round(9 * root.d)
            anchors.rightMargin: Math.round(7 * root.d)
            spacing: Math.round(8 * root.d)
            MaterialSymbol {
                text: button.glyph
                color: button.foreground
                iconSize: Math.round(17 * root.d)
                fill: button.selected ? 1 : 0
            }
            IrisText {
                Layout.fillWidth: true
                text: button.label
                color: button.foreground
                role: IrisText.Meta
                elide: Text.ElideRight
            }
        }
    }
}
