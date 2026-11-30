pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.services

Singleton {
    readonly property var page: ({ id: "updates", cluster: 3, title: "Updates", icon: "system_update" })
    readonly property var rows: [
        { section: "updates", group: "Status", path: "ryoku.updates.status", label: "Style-X update status",
            kind: "list", glyph: "system_update", fullWidth: true, viewOnly: true, summary: false, searchable: false,
            view: Qt.resolvedUrl("IrisReleaseNotes.qml"), updateView: "status" },
        { section: "updates", group: "Status", path: "ryoku.updates.plan", label: "Package changes",
            description: "Review what will change in the platform before installing.",
            kind: "list", glyph: "inventory_2", fullWidth: true, summary: false,
            view: Qt.resolvedUrl("IrisReleaseNotes.qml"), updateView: "packages",
            showIf: () => IrisCodeZeroUpdates.v2 && IrisCodeZeroUpdates.available && IrisCodeZeroUpdates.platformOperations.length > 0 },
        { section: "updates", group: "Status", path: "ryoku.updates.nativeApps", label: "Native apps",
            description: "Choose the Code-Zero apps you want. None are selected by default.",
            kind: "list", glyph: "apps", fullWidth: true, summary: false,
            view: Qt.resolvedUrl("IrisReleaseNotes.qml"), updateView: "native-apps",
            showIf: () => IrisCodeZeroUpdates.v2 && IrisCodeZeroUpdates.available && IrisCodeZeroUpdates.nativeAppOperations.length > 0 },
        { section: "updates", group: "Status", path: "ryoku.updates.install", label: "Install selected packages",
            description: "Review the list above. Installation requires administrator authorization.",
            kind: "action", button: "Install", buttonGlyph: "system_update",
            note: () => IrisCodeZeroUpdates.v2 ? IrisCodeZeroUpdates.installNote : IrisCodeZeroUpdates.installError,
            plainNote: true, showIf: () => IrisCodeZeroUpdates.available,
            locked: () => !IrisCodeZeroUpdates.canInstall, run: () => IrisCodeZeroUpdates.install() },
        { section: "updates", group: "Configuration changes", path: "ryoku.updates.configuration", label: "Review personal settings",
            kind: "list", glyph: "settings", fullWidth: true, summary: false,
            view: Qt.resolvedUrl("IrisReleaseNotes.qml"), updateView: "configuration",
            showIf: () => Boolean(IrisCodeZeroUpdates.configuration.length || IrisCodeZeroUpdates.release?.configurationError
                || IrisCodeZeroUpdates.configurationResult || IrisCodeZeroUpdates.configError) },
        { section: "updates", group: "Release notes", path: "ryoku.updates.notes", label: "Release notes",
            kind: "list", glyph: "description", searchable: false, fullWidth: true, viewOnly: true, summary: false,
            view: Qt.resolvedUrl("IrisReleaseNotes.qml"), summary: false,
            showIf: () => Boolean(IrisCodeZeroUpdates.release?.notes || IrisCodeZeroUpdates.installedNotes) },
        { section: "updates", group: "Local packages and recovery", path: "ryoku.updates.local", label: "Offline update tools",
            kind: "list", glyph: "folder_open", fullWidth: true, viewOnly: true, summary: false,
            view: Qt.resolvedUrl("IrisReleaseNotes.qml"), updateView: "local" },
        { section: "updates", group: "Update preferences", path: "codeZeroUpdates.interval", kind: "choice",
            label: "Automatic checks", description: "Choose how often to check. Updates are never installed automatically.",
            fallback: "hourly", choices: [
                { value: "off", label: "Off" },
                { value: "hourly", label: "Hourly" },
                { value: "daily", label: "Daily" },
                { value: "weekly", label: "Weekly" }
            ] },
        { section: "updates", group: "Update preferences", path: "codeZeroUpdates.notify", kind: "switch",
            label: "Notify about signed updates", description: "Show a desktop notification when a new signed Style-X release is available.",
            fallback: true }
    ]
}
