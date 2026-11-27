// SPDX-License-Identifier: GPL-3.0-only
// Based on iNiR by snowarch (https://github.com/snowarch/inir), Copyright (C) 2025-2026 snowarch.
// Modified for Style-X from services/deferred/Shelf.qml at 8b5f92a763f02a39f9081675cca7abef5f6832f8.
// The pinned upstream LICENSE and NOTICE accompany the assembled payload.
pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.ryokuPort

Singleton {
    id: root

    readonly property var prefs: Config.options?.shelf
    readonly property bool enabled: root.prefs?.enable ?? true
    readonly property int length: Math.max(6, Math.min(96, Number(root.prefs?.length ?? 24)))
    readonly property bool images: root.prefs?.images ?? true
    readonly property string home: Quickshell.env("HOME")
    readonly property string keptDir: (Quickshell.env("XDG_STATE_HOME") || root.home + "/.local/state") + "/ryoku/style-x-shelf"
    readonly property string defaultShotsDir: (Quickshell.env("XDG_PICTURES_DIR") || root.home + "/Pictures") + "/Screenshots"
    readonly property string shotsDir: root.configuredShotsDir || root.defaultShotsDir
    readonly property var imageMimes: ({ png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", webp: "image/webp",
        gif: "image/gif", bmp: "image/bmp", avif: "image/avif" })

    property string filter: "all"
    property bool draggingOut: false
    property bool loaded: false
    property var kept: []
    property real clipFloor: -1
    property real shotFloor: -1
    property var hiddenShots: []
    property string session: ""
    property int serial: 0
    property var pending: []
    property string configuredShotsDir: ""
    property string watchedShotsDir: ""
    property var shots: []

    readonly property var latestShot: root.enabled && root.loaded
        ? root.shots.find(shot => shot.at > root.shotFloor && !root.hiddenShots.includes(shot.key)) ?? null : null
    readonly property var items: {
        if (!root.enabled || !root.loaded) return []
        const result = root.kept.slice()
        const keptClips = new Set(root.kept.filter(item => item.clip !== undefined).map(item => item.clip))
        const keptShots = new Set(root.kept.filter(item => item.origin === "shot").map(item => item.source))
        const hidden = new Set(root.hiddenShots)
        for (const shot of root.shots) {
            if (shot.at > root.shotFloor && !keptShots.has(shot.path) && !hidden.has(shot.key)) result.push(shot)
        }
        for (const clip of RyokuClipboard.entries) {
            const at = Number(clip.at ?? 0)
            if (at <= root.clipFloor || keptClips.has(clip.id) || (clip.kind === "image" && !root.images)) continue
            result.push({ key: `clip:${clip.id}`, clip: clip.id, kind: clip.kind === "binary" ? "file" : clip.kind,
                origin: "copied", path: String(clip.payloadPath ?? ""), thumb: String(clip.thumb ?? ""),
                mime: clip.mime, name: clip.mime, preview: clip.preview ?? "", at: at, pinned: false })
        }
        result.sort((a, b) => (b.pinned - a.pinned) || (b.at - a.at))
        let loose = 0
        return result.filter(item => item.pinned || loose++ < root.length)
    }

    function itemsFor(filter: string): var {
        if (filter === "all") return root.items
        const origin = ({ shots: "shot", copied: "copied", files: "dropped" })[filter]
        return root.items.filter(item => item.origin === origin)
    }

    function uriOf(path: string): string {
        return "file://" + path.split("/").map(part => encodeURIComponent(part)).join("/")
    }

    function localPath(url): string {
        const match = /^file:\/\/(?:localhost)?(\/[^?#]*)$/.exec(String(url))
        if (!match) return ""
        try {
            const path = decodeURIComponent(match[1]).replace(/\/+$/, "")
            const name = path.split("/").pop()
            return path.includes("\0") || !name || name === "." || name === ".." ? "" : path
        } catch (error) {
            return ""
        }
    }

    function mimeForImage(path: string): string {
        return root.imageMimes[path.split(".").pop().toLowerCase()] ?? ""
    }

    function thumbOf(item): string {
        if (item.kind !== "image") return ""
        const path = item.thumb || item.path
        return path ? root.uriOf(path) : ""
    }

    function liveClip(item): bool {
        return item.origin === "copied" && !item.pinned
    }

    function copy(item): void {
        if (root.liveClip(item)) {
            RyokuClipboard.copy(item.clip)
        } else if (item.origin === "dropped" && item.kind === "file") {
            Quickshell.execDetached(["wl-copy", "--type", "text/uri-list", "--", root.uriOf(item.path) + "\r\n"])
        } else {
            Quickshell.execDetached(["ryoku-shell", "clip-copy", item.mime, item.path])
        }
    }

    function remove(item): void {
        if (item.origin === "copied") RyokuClipboard.del(item.clip)
        if (item.origin === "shot") root.hiddenShots = root.hiddenShots.concat([`shot:${item.source ?? item.path}`])
        root.forget(item.key)
        root.save()
    }

    function keptDirectory(key: string): string {
        return `${root.keptDir}/${key}`
    }

    function deleteKept(key: string): void {
        if (/^kept:\d+-\d+$/.test(key))
            Quickshell.execDetached(["rm", "-rf", "--", root.keptDirectory(key)])
    }

    function forget(key: string): void {
        const item = root.kept.find(record => record.key === key)
        if (!item) return
        root.deleteKept(item.key)
        root.kept = root.kept.filter(record => record.key !== key)
    }

    function newKey(): string { return `kept:${Date.now()}-${++root.serial}` }

    function togglePin(item): void {
        if (item.origin === "dropped") {
            root.kept = root.kept.map(record => record.key === item.key
                ? Object.assign({}, record, { pinned: !item.pinned }) : record)
            root.trimDropped()
            root.save()
        } else if (item.pinned) {
            root.forget(item.key)
            root.save()
        } else if (item.path && !root.pending.some(job => job.pinOf === item.key)) {
            const key = root.newKey()
            // Keep a snapshot, not the daemon's temporary clipboard entry or someone else's screenshot.
            const path = `${root.keptDirectory(key)}/${item.origin === "shot" ? item.name : "clip"}`
            root.queue([{ record: { key: key, clip: item.clip, kind: item.kind, origin: item.origin, path: path,
                source: item.origin === "shot" ? item.path : undefined, mime: item.mime, name: item.name,
                preview: item.preview, at: item.at, pinned: true }, source: item.path, pinOf: item.key }])
        }
    }

    function clear(): void {
        if (!root.loaded) return
        const now = Date.now()
        root.clipFloor = now
        root.shotFloor = now
        for (const item of root.kept) if (!item.pinned) root.deleteKept(item.key)
        root.kept = root.kept.filter(item => item.pinned)
        root.hiddenShots = []
        root.save()
    }

    // Preserve the upstream file and text drop semantics: store private copies, and only publish a tile
    // after the copy has succeeded. Pins and drops share the queue so consecutive operations don't race.
    function keepUrls(urls): int {
        if (!root.loaded) return 0
        const jobs = []
        const at = Date.now()
        for (const url of urls) {
            const source = root.localPath(url)
            if (!source) continue
            const key = root.newKey()
            const name = source.split("/").pop()
            const mime = root.mimeForImage(name)
            jobs.push({ record: { key: key, kind: mime ? "image" : "file", origin: "dropped",
                path: `${root.keptDirectory(key)}/${name}`, mime: mime, name: name, at: at, pinned: false }, source: source })
        }
        if (jobs.length > 0) root.queue(jobs)
        return jobs.length
    }

    function keepText(text: string): bool {
        if (!root.loaded || !text.trim()) return false
        const key = root.newKey()
        root.queue([{ record: { key: key, kind: "text", origin: "dropped", path: `${root.keptDirectory(key)}/text.txt`,
            mime: "text/plain", name: "", preview: text.slice(0, 240), at: Date.now(), pinned: false }, text: text }])
        return true
    }

    function trimDropped(): void {
        const loose = root.kept.filter(item => item.origin === "dropped" && !item.pinned)
        for (const item of loose.slice(root.length)) root.forget(item.key)
    }

    function queue(jobs): void {
        const idle = root.pending.length === 0
        root.pending = root.pending.concat(jobs)
        if (idle) root.writeNext()
    }

    function writeNext(): void {
        const job = root.pending[0]
        if (!job) return
        // The unique directory avoids collisions without leaking an internal ID as the exported basename.
        const dir = root.keptDirectory(job.record.key)
        writeJob.stdinEnabled = job.text !== undefined
        writeJob.command = writeJob.stdinEnabled
            ? ["sh", "-c", 'umask 077; mkdir -- "$1" && cat > "$2"', "sh", dir, job.record.path]
            : ["sh", "-c", 'umask 077; mkdir -- "$1" && cp -R --reflink=auto -- "$2" "$3"', "sh", dir, job.source, job.record.path]
        writeJob.running = true
    }

    Process {
        id: writeJob
        onStarted: {
            if (writeJob.stdinEnabled) {
                writeJob.write(root.pending[0].text)
                writeJob.stdinEnabled = false
            }
        }
        onExited: code => {
            const item = root.pending[0].record
            root.pending = root.pending.slice(1)
            if (code === 0 && (item.pinned || item.at > root.shotFloor)) {
                root.kept = [item].concat(root.kept)
                root.trimDropped()
                root.save()
            } else {
                root.deleteKept(item.key)
            }
            if (root.pending.length > 0) Qt.callLater(root.writeNext)
        }
    }

    // Follow Ryoshot's saved destination, including its native Settings override. A custom shared
    // folder may contain unrelated photos, so in that case only list Ryoshot's automatic filenames.
    FileView {
        id: shotConfig
        path: (Quickshell.env("XDG_CONFIG_HOME") || root.home + "/.config") + "/ryoku/ryoshot.json"
        watchChanges: true
        printErrors: false
        onFileChanged: shotConfig.reload()
        onLoadFailed: root.configuredShotsDir = ""
        onLoaded: {
            try { root.configuredShotsDir = JSON.parse(shotConfig.text()).saveDir || "" }
            catch (error) { root.configuredShotsDir = "" }
        }
    }

    function prepareShots(): void {
        if (!root.enabled || prepareShotsDir.running || root.watchedShotsDir === root.shotsDir) return
        prepareShotsDir.dir = root.shotsDir
        prepareShotsDir.running = true
    }
    onShotsDirChanged: Qt.callLater(root.prepareShots)
    onEnabledChanged: Qt.callLater(root.prepareShots)
    Component.onCompleted: root.prepareShots()

    Process {
        id: prepareShotsDir
        property string dir: ""
        command: ["mkdir", "-p", "--", prepareShotsDir.dir]
        onExited: code => {
            if (code === 0) root.watchedShotsDir = prepareShotsDir.dir
            if (prepareShotsDir.dir !== root.shotsDir) Qt.callLater(root.prepareShots)
        }
    }

    FolderListModel {
        id: shotsModel
        folder: root.enabled && root.watchedShotsDir === root.shotsDir ? root.uriOf(root.watchedShotsDir) : ""
        nameFilters: root.shotsDir === root.defaultShotsDir ? ["*.png", "*.jpg", "*.jpeg", "*.webp"] : ["*_screenshot.png"]
        showDirs: false
        sortField: FolderListModel.Time
        sortReversed: true
        onCountChanged: Qt.callLater(root.readShots)
        onStatusChanged: Qt.callLater(root.readShots)
    }

    Connections {
        target: shotsModel
        function onDataChanged(): void { Qt.callLater(root.readShots) }
        function onModelReset(): void { Qt.callLater(root.readShots) }
    }

    function readShots(): void {
        const result = []
        if (root.enabled && root.watchedShotsDir === root.shotsDir && shotsModel.status === FolderListModel.Ready) {
            for (let i = 0; i < shotsModel.count; ++i) {
                const path = String(shotsModel.get(i, "filePath"))
                result.push({ key: `shot:${path}`, kind: "image", origin: "shot", path: path,
                    name: String(shotsModel.get(i, "fileName")), mime: root.mimeForImage(path),
                    at: shotsModel.get(i, "fileModified")?.getTime?.() ?? 0, pinned: false })
            }
        }
        result.sort((a, b) => b.at - a.at)
        root.shots = result
    }

    // Like iNiR, clear and clear-on-logout hide loose clips and screen captures without wiping their sources.
    function save(): void { if (root.loaded) saveTimer.restart() }
    Timer {
        id: saveTimer
        interval: 400
        onTriggered: stateFile.setText(JSON.stringify({ kept: root.kept, clipFloor: root.clipFloor, shotFloor: root.shotFloor,
            hiddenShots: root.hiddenShots, session: root.session }))
    }

    Process {
        running: true
        command: ["sh", "-c", 'umask 077; mkdir -p "$1" && chmod 700 "$1" && { [ -e "$1/state.json" ] || printf "{}" > "$1/state.json"; }', "sh", root.keptDir]
        onExited: code => { if (code === 0) stateFile.path = root.keptDir + "/state.json" }
    }

    FileView {
        id: stateFile
        onLoaded: {
            let state
            try { state = JSON.parse(stateFile.text()) } catch (error) { return }
            root.kept = Array.isArray(state.kept) ? state.kept : []
            root.clipFloor = Number(state.clipFloor ?? -1)
            root.shotFloor = Number(state.shotFloor ?? -1)
            root.hiddenShots = Array.isArray(state.hiddenShots) ? state.hiddenShots : []
            root.session = String(state.session ?? "")
            root.loaded = true
            root.syncSession()
        }
    }

    FileView {
        id: bootId
        path: "/proc/sys/kernel/random/boot_id"
        onLoaded: root.syncSession()
    }

    function syncSession(): void {
        if (!root.loaded || !bootId.loaded) return
        const current = `${bootId.text().trim()}:${Quickshell.env("XDG_SESSION_ID")}`
        if (root.session === current) return
        const newSession = root.session.length > 0
        root.session = current
        if (newSession && root.prefs?.clearOnLogout) root.clear()
        else root.save()
    }
}
