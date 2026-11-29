pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.modules.common

Singleton {
    readonly property var page: ({ id: "appMenu", title: "App Menu", icon: "apps" })
    // Keep Prism's index about the controls, not the user's apps or folders.
    readonly property var rows: [
        { section: "appMenu", group: "Browsing", path: "ryoku.app-menu.view", kind: "choice",
            label: "App layout", glyph: "grid_view",
            description: "Show installed apps in a grid or a list.",
            choices: [{ label: "Grid", value: "grid" }, { label: "List", value: "list" }],
            state: () => IrisAppMenuStore.view, set: value => IrisAppMenuStore.setView(value), locked: () => !Config.ready },
        { section: "appMenu", group: "Browsing", path: "ryoku.app-menu.order", kind: "choice",
            label: "App sort order", glyph: "sort_by_alpha",
            description: "Choose the alphabetical order of the app list. Favorites and folders keep their own order.",
            choices: [{ label: "A–Z", value: "asc" }, { label: "Z–A", value: "desc" }],
            state: () => IrisAppMenuStore.order, set: value => IrisAppMenuStore.setOrder(value), locked: () => !Config.ready },
        { section: "appMenu", group: "Organization", path: "ryoku.app-menu.organize", kind: "list", fullWidth: true,
            label: "Favorites & folders", glyph: "folder_special", summary: false,
            description: "Pin apps and folders to Favorites, and arrange them in the order you want.",
            keywords: ["pin", "unpin", "reorder", "favorite", "favourite", "pastas", "favoritos", "fixar"],
            view: Qt.resolvedUrl("IrisAppMenuSettingsPage.qml"), mode: "organize", locked: () => !Config.ready },
        { section: "appMenu", group: "App visibility", path: "ryoku.app-menu.hidden", kind: "list", fullWidth: true,
            label: "Hidden apps", glyph: "visibility_off", summary: false,
            description: "Bring individual apps back to the App Menu and its search results.",
            keywords: ["restore", "unhide", "show", "restaurar", "ocultos"],
            view: Qt.resolvedUrl("IrisAppMenuSettingsPage.qml"), mode: "hidden", locked: () => !Config.ready }
    ]
}
