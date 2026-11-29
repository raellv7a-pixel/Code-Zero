pragma Singleton

import QtQuick
import Quickshell
import qs.modules.common
import qs.services

Singleton {
    id: root

    readonly property var _options: Config.options?.iris?.appMenu
    readonly property var hidden: _uniqueIds(_options?.hidden)
    readonly property var favorites: _uniqueIds(_options?.favorites).filter(key =>
        (key.startsWith("app:") && key.length > 4) || (key.startsWith("folder:") && key.length > 7))
    readonly property var folders: _readFolders(_options?.folders)
    readonly property string view: _options?.view === "list" ? "list" : "grid"
    readonly property string order: _options?.order === "desc" ? "desc" : "asc"

    // Keep exact desktop IDs: distinct launchers can share a name, icon or executable.
    // Menu-hidden apps remain addressable so Prism can show and restore them.
    readonly property var byId: {
        const index = Object.create(null)
        for (const entry of AppSearch.list ?? []) {
            if (entry?.id && entry.name?.trim() && !entry.noDisplay && !index[entry.id])
                index[entry.id] = entry
        }
        return index
    }
    readonly property var entries: {
        const hiddenIds = new Set(root.hidden)
        const direction = root.order === "desc" ? -1 : 1
        const entries = []
        const names = Object.create(null)
        for (const entry of Object.values(root.byId)) {
            if (hiddenIds.has(entry.id)) continue
            // Qt's C locale sorts lowercase after uppercase; keep A–Z useful in every profile.
            names[entry.id] = entry.name.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLocaleLowerCase()
            entries.push(entry)
        }
        return entries.sort((a, b) => {
            const order = names[a.id].localeCompare(names[b.id])
            const tie = a.id < b.id ? -1 : a.id > b.id ? 1 : 0
            return direction * (order || tie)
        })
    }

    // freedesktop.org Desktop Menu Specification, Main Categories + catch-all.
    readonly property var categoryIds: ["AudioVideo", "Audio", "Video", "Development",
        "Education", "HealthFitness", "Game", "Graphics", "Network", "Office", "Science",
        "Settings", "System", "Utility", "Other"]

    function categoriesFor(entry): var {
        if (!entry)
            return []
        const categories = new Set(Array.from(entry.categories ?? []))
        const major = root.categoryIds.filter(id => id !== "Other" && categories.has(id))
        return major.length ? major : ["Other"]
    }

    function isHidden(id): bool {
        return root.hidden.includes(id)
    }

    function isFavorite(key): bool {
        return root.favorites.includes(key)
    }

    function toggleFavorite(key): void {
        const index = root.favorites.indexOf(key)
        if (index >= 0) {
            const next = root.favorites.slice()
            next.splice(index, 1)
            root._save("favorites", next)
        } else if (typeof key === "string" && ((key.startsWith("app:") && root.byId[key.slice(4)])
                || (key.startsWith("folder:") && root._folderIndex(key.slice(7)) >= 0))) {
            root._save("favorites", root.favorites.concat(key))
        }
    }

    function moveFavorite(key, beforeKey): void {
        const next = root._move(root.favorites, key, beforeKey, false)
        if (next)
            root._save("favorites", next)
    }

    function setHidden(id, hidden): void {
        if (root.isHidden(id) === hidden)
            return
        if (hidden) {
            if (root.byId[id])
                root._save("hidden", root.hidden.concat(id))
        } else {
            root._save("hidden", root.hidden.filter(item => item !== id))
        }
    }

    function createFolder(name, ids): string {
        const title = typeof name === "string" ? name.trim() : ""
        if (!title || !Config.ready || !root._options)
            return ""
        let id
        do {
            id = Date.now().toString(36) + "-" + Math.floor(Math.random() * 0x100000000).toString(36)
        } while (root._folderIndex(id) >= 0)
        const apps = root._uniqueIds(ids).filter(appId => !!root.byId[appId])
        root._save("folders", root.folders.concat({ id: id, name: title, apps: apps }))
        return id
    }

    function renameFolder(id, name): void {
        const index = root._folderIndex(id)
        const title = typeof name === "string" ? name.trim() : ""
        if (index < 0 || !title || root.folders[index].name === title)
            return
        const folder = root.folders[index]
        root._replaceFolder(index, title, folder.apps)
    }

    function deleteFolder(id): void {
        const index = root._folderIndex(id)
        if (index < 0 || !Config.ready || !root._options)
            return
        const next = root.folders.slice()
        next.splice(index, 1)
        const key = "folder:" + id
        if (root.isFavorite(key)) {
            Config.setNestedValues({
                "iris.appMenu.folders": next,
                "iris.appMenu.favorites": root.favorites.filter(item => item !== key)
            })
        } else {
            root._save("folders", next)
        }
    }

    function addToFolder(folder, id): void {
        const index = root._folderIndex(folder)
        if (index < 0 || !root.byId[id])
            return
        const current = root.folders[index]
        if (!current.apps.includes(id))
            root._replaceFolder(index, current.name, current.apps.concat(id))
    }

    function removeFromFolder(folder, id): void {
        const index = root._folderIndex(folder)
        if (index < 0)
            return
        const current = root.folders[index]
        if (current.apps.includes(id))
            root._replaceFolder(index, current.name, current.apps.filter(item => item !== id))
    }

    function moveFolder(id, beforeId): void {
        const next = root._move(root.folders, id, beforeId, true)
        if (next)
            root._save("folders", next)
    }

    function moveInFolder(folder, id, beforeId): void {
        const index = root._folderIndex(folder)
        if (index < 0)
            return
        const current = root.folders[index]
        const next = root._move(current.apps, id, beforeId, false)
        if (next)
            root._replaceFolder(index, current.name, next)
    }

    function setView(view): void {
        if (view !== root.view && (view === "grid" || view === "list"))
            root._save("view", view)
    }

    function setOrder(order): void {
        if (order !== root.order && (order === "asc" || order === "desc"))
            root._save("order", order)
    }

    function icon(entry): string {
        return AppSearch.resolveIcon(entry?.icon ?? "")
    }

    function launch(entry): bool {
        const installed = root.byId[entry?.id]
        return !!installed && !root.isHidden(installed.id) && AppSearch.launchEntry(installed)
    }

    function _save(field, value): void {
        if (Config.ready && root._options)
            Config.setNestedValue("iris.appMenu." + field, value)
    }

    function _uniqueIds(values): var {
        const seen = new Set()
        const ids = []
        for (const id of Array.from(values ?? [])) {
            if (typeof id === "string" && id.length && !seen.has(id)) {
                seen.add(id)
                ids.push(id)
            }
        }
        return ids
    }

    function _readFolders(values): var {
        const result = []
        const seen = new Set()
        for (const folder of Array.from(values ?? [])) {
            const id = folder?.id
            const name = typeof folder?.name === "string" ? folder.name.trim() : ""
            if (typeof id !== "string" || !id || !name || seen.has(id))
                continue
            seen.add(id)
            result.push({ id: id, name: name, apps: root._uniqueIds(folder.apps) })
        }
        return result
    }

    function _folderIndex(id): int {
        return root.folders.findIndex(folder => folder.id === id)
    }

    function _replaceFolder(index, name, apps): void {
        const next = root.folders.slice()
        next[index] = { id: next[index].id, name: name, apps: apps }
        root._save("folders", next)
    }

    function _move(items, id, beforeId, folderItems): var {
        const indexOf = folderItems ? key => items.findIndex(item => item.id === key)
                                    : key => items.indexOf(key)
        const from = indexOf(id)
        const before = beforeId === null ? items.length : indexOf(beforeId)
        if (from < 0 || before < 0 || from === before || from + 1 === before)
            return null
        const next = items.slice()
        const item = next.splice(from, 1)[0]
        next.splice(before > from ? before - 1 : before, 0, item)
        return next
    }
}
