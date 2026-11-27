pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.services
import "Format.js" as Fmt

Singleton {
    id: root

    property var owners: new Set()
    property var memoryOwners: new Set()
    property bool sampling: false
    property bool awaiting: false
    property var packet: ({})
    property var topMemory: null
    property var cpuHistory: []
    property var memoryHistory: []
    property var deviceHistory: ({})
    readonly property bool monitorGpu: Config.options?.resources?.monitorGpu ?? true
    readonly property var cpu: ResourceUsage.vitalsCpu
    readonly property var memory: ResourceUsage.vitalsMemory
    readonly property string primaryGpu: ResourceUsage.gpuDevicePath
    readonly property bool primaryReady: ResourceUsage.gpuPollingAllowed
    readonly property var gpus: (root.packet.gpus ?? []).map(gpu => {
        if (!root.monitorGpu) return { id: gpu.id, path: gpu.path, name: gpu.name, driver: gpu.driver }
        if (!root.primaryGpu || gpu.path !== root.primaryGpu) return gpu
        if (!root.primaryReady) return { id: gpu.id, path: gpu.path, name: gpu.name, driver: gpu.driver }
        return Object.assign({}, gpu, {
            usage: ResourceUsage.gpuUsageAvailable ? ResourceUsage.gpuUsage : null,
            temp: ResourceUsage.gpuTemp > 0 ? ResourceUsage.gpuTemp : null,
            clock: gpu.clock ?? (ResourceUsage.gpuCoreClockMhz > 0 ? ResourceUsage.gpuCoreClockMhz : null),
            memoryClock: gpu.memoryClock ?? (ResourceUsage.gpuMemoryClockMhz > 0 ? ResourceUsage.gpuMemoryClockMhz : null),
            watt: ResourceUsage.gpuPower >= 0 ? ResourceUsage.gpuPower : gpu.watt,
            used: ResourceUsage.gpuMemoryUsedGb >= 0 ? ResourceUsage.gpuMemoryUsedGb * 1073741824 : null,
            total: ResourceUsage.gpuMemoryTotalGb > 0 ? ResourceUsage.gpuMemoryTotalGb * 1073741824 : gpu.total
        })
    })

    function observe(owner: Item, open: bool, memoryOpen: bool): void {
        if (open) root.owners.add(owner)
        else root.owners.delete(owner)
        if (open && memoryOpen) root.memoryOwners.add(owner)
        else root.memoryOwners.delete(owner)
        root.sampling = root.owners.size > 0
        if (memoryOpen && open && collector.running) root.requestSample()
    }

    onSamplingChanged: {
        if (root.sampling) {
            ResourceUsage.vitalsWatching = true
            ResourceUsage.keepAlive(root)
            collector.running = true
        } else {
            collector.running = false
            root.awaiting = false
            root.packet = ({})
            root.topMemory = null
            ResourceUsage.vitalsWatching = false
            ResourceUsage.vitalsCpu = null
            ResourceUsage.vitalsMemory = null
            ResourceUsage.releaseKeepAlive(root)
        }
    }

    function append(history: var, at: real, a: var, b: var, window: int): var {
        if (history.length > 0 && at < history[history.length - 1].at) history = []
        const cutoff = at - window * 1000
        let first = Math.max(0, history.length - window)
        while (first < history.length && history[first].at < cutoff) first++
        const recent = history.slice(first)
        recent.push({ at, a: Fmt.valid(a) ? a : null, b: Fmt.valid(b) ? b : null })
        return recent
    }

    onCpuChanged: if (root.cpu && root.sampling)
        root.cpuHistory = root.append(root.cpuHistory, Date.now(), root.cpu.usage, null, 60)
    onMemoryChanged: if (root.memory && root.sampling)
        root.memoryHistory = root.append(root.memoryHistory, Date.now(), Fmt.ratio(root.memory.used, root.memory.total), null, 180)

    function track(snapshot: var): void {
        root.packet = snapshot
        if (snapshot.processMemory !== undefined) root.topMemory = snapshot.processMemory
        const at = Date.now()
        const old = root.deviceHistory, next = ({})
        for (const gpu of root.gpus) next["gpu:" + gpu.id] = root.append(old["gpu:" + gpu.id] ?? [], at, gpu.usage, null, 60)
        for (const disk of snapshot.disks ?? []) next["disk:" + disk.id] = root.append(old["disk:" + disk.id] ?? [], at, disk.read, disk.write, 60)
        for (const nic of snapshot.interfaces ?? []) next["net:" + nic.id] = root.append(old["net:" + nic.id] ?? [], at, nic.rx, nic.tx, 60)
        root.deviceHistory = next
    }

    function requestSample(): void {
        if (root.awaiting || !collector.running || collector.processId <= 0) return
        root.awaiting = true
        collector.write(JSON.stringify({ primary: root.primaryGpu, gpu: root.monitorGpu, memory: root.memoryOwners.size > 0 }) + "\n")
    }

    Timer {
        interval: 2000
        repeat: true
        running: root.sampling
        onTriggered: {
            if (!collector.running) collector.running = true
            else root.requestSample()
        }
    }

    Process {
        id: collector
        command: ["python3", "-B", Quickshell.shellPath("scripts/style-x-vitals/sample.py")]
        stdinEnabled: true
        onStarted: root.requestSample()
        onExited: {
            root.awaiting = false
            if (root.sampling) { root.packet = ({}); root.topMemory = null }
        }
        stdout: SplitParser {
            onRead: line => {
                root.awaiting = false
                if (!root.sampling) return
                try { root.track(JSON.parse(line)) }
                catch (error) { console.warn("Style-X Vitals: invalid sampler response", error) }
            }
        }
    }
}
