pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.services

Singleton {
    id: root

    property string kernel: ""
    property bool active: false
    property string availability: ""
    property bool confirming: false
    readonly property bool busy: root.confirming || reboot.running
    readonly property bool available: root.availability === "ready" && !root.active

    function refresh(): void {
        if (!probe.running) probe.running = true
    }

    function request(): void {
        if (root.busy) return
        root.confirming = true
        root.refresh()
    }

    function notify(title: string, message: string, urgent: bool): void {
        Quickshell.execDetached(["/usr/bin/notify-send", "-a", "Style X",
            "-i", "system-reboot", "-u", urgent ? "critical" : "normal",
            "--hint=int:transient:1", title, message])
    }

    Connections {
        target: GlobalStates
        function onSessionOpenChanged(): void {
            if (GlobalStates.sessionOpen) root.refresh()
        }
    }
    Component.onCompleted: if (GlobalStates.sessionOpen) root.refresh()

    Process {
        id: probe
        command: ["/usr/bin/python3", Quickshell.shellPath("ryokuPort/gaming-boot-status.py")]
        stdout: StdioCollector { id: report }
        onExited: (code, status) => {
            if (code === 0 && status === 0) {
                const state = JSON.parse(report.text)
                root.kernel = state.kernel
                root.active = state.active
                root.availability = state.availability
            } else {
                root.availability = "unavailable"
            }
            if (!root.confirming) return
            root.confirming = false
            if (root.available) reboot.running = true
            else root.notify(Translation.tr("Gaming restart unavailable"),
                Translation.tr("The CachyOS EAC kernel or its boot entry is no longer available."), false)
        }
    }

    Process {
        id: reboot
        // Use the session's PolicyKit agent (the Island in Style X), never a terminal prompt.
        command: ["/usr/bin/sh", "-c", "exec /usr/bin/pkexec --disable-internal-agent /usr/bin/eac-setup boot"]
        stderr: StdioCollector { id: errors }
        onExited: (code, status) => {
            if (code === 0 && status === 0) return
            if (code === 126 && status === 0) {
                root.notify(Translation.tr("Gaming restart cancelled"),
                    Translation.tr("No Gaming restart was requested."), false)
                return
            }
            console.warn("Style X: eac-setup boot failed:", errors.text.trim())
            root.notify(Translation.tr("Could not restart in Gaming mode"),
                Translation.tr("Check the CachyOS EAC boot entry and administrator authorization before trying again."), true)
        }
    }
}
