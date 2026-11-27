pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.services

Singleton {
    readonly property var page: ({ id: "updates", cluster: 3, title: "Updates", icon: "system_update" })
    readonly property var rows: [
        { section: "updates", group: "Status", path: "ryoku.updates.status", label: "Style-X update status",
            kind: "info", glyph: "info", searchable: false, plainNote: true,
            note: () => IrisCodeZeroUpdates.statusText },
        { section: "updates", group: "Status", path: "ryoku.updates.check", label: "Check for Style-X updates",
            description: "Check the signed Code-Zero release channel.", kind: "action", button: "Check",
            run: () => IrisCodeZeroUpdates.check(),
            showIf: () => IrisCodeZeroUpdates.helperPresent && !IrisCodeZeroUpdates.appliedVersion,
            locked: () => IrisCodeZeroUpdates.busy },
        { section: "updates", group: "Status", path: "ryoku.updates.notes", label: "Release notes",
            kind: "list", glyph: "description", searchable: false, fullWidth: true,
            view: Qt.resolvedUrl("IrisReleaseNotes.qml"), summary: false,
            showIf: () => IrisCodeZeroUpdates.available },
        { section: "updates", group: "Status", path: "ryoku.updates.install", label: "Install signed updates",
            description: "Install the signed updates listed above. Administrator authorization is required.",
            kind: "action", button: "Install", buttonGlyph: "system_update",
            note: () => IrisCodeZeroUpdates.installError, plainNote: true,
            showIf: () => IrisCodeZeroUpdates.available,
            locked: () => IrisCodeZeroUpdates.busy, run: () => IrisCodeZeroUpdates.install() },
        { section: "updates", group: "Status", path: "ryoku.updates.restart", label: "Restart the shell",
            description: "Start using the installed version without restarting the compositor.",
            kind: "action", button: "Restart shell", buttonGlyph: "restart_alt",
            showIf: () => Boolean(IrisCodeZeroUpdates.appliedVersion),
            run: () => IrisCodeZeroUpdates.restartShell() },
        { section: "updates", group: "Automatic checks", path: "codeZeroUpdates.interval", kind: "choice",
            label: "Automatic checks", description: "How often Style-X checks for signed updates. Off allows manual checks.",
            fallback: "hourly", choices: [
                { value: "off", label: "Off" },
                { value: "hourly", label: "Hourly" },
                { value: "daily", label: "Daily" },
                { value: "weekly", label: "Weekly" }
            ] },
        { section: "updates", group: "Update notifications", path: "codeZeroUpdates.notify", kind: "switch",
            label: "Notify about signed updates", description: "Show a desktop notification when a new signed Style-X release is available.",
            fallback: true }
    ]
}
