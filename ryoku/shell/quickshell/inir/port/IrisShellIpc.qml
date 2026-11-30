import QtQml
import Quickshell
import Quickshell.Io
import Ryoku.Wm.Hyprland
import qs
import qs.services
import qs.services.deferred
import qs.modules.iris.state

IpcHandler {
    id: root
    target: "shell"
    readonly property QtObject settings: IrisRyokuSettingsState

    // The pilot replaces the shell that normally registers this Hyprland bind.
    readonly property QtObject overviewShortcut: GlobalShortcutBridge {
        name: "overview"
        description: Translation.tr("Toggle the workspace overview on the active monitor")
        onShortcutPressed: root.runFamilyVerb("taskview")
    }

    Component.onCompleted: {
        IrisCodeZeroUpdates.start();
        IrisVoxtype.refresh();
    }

    function openSurface(mon: string, id: string): string {
        const output = mon || IrisWm.currentOutput;
        if (mon && mon !== IrisWm.currentOutput && id !== "wallpaper" && id !== "sidebar-left")
            return "err style-x: " + id + " can only open on the focused output";
        switch (id) {
        case "barToggle": GlobalStates.barOpen = !GlobalStates.barOpen; break;
        case "launcher": GlobalStates.searchOpen = !GlobalStates.searchOpen; break;
        case "overview": return root.runFamilyVerb("taskview");
        case "clipboard":
            if (!Shelf.enabled)
                return "err style-x: Shelf is disabled";
            GlobalStates.barOpen = true;
            Shelf.filter = "copied";
            IrisState.islandPageRequest = IrisState.islandExpanded && IrisState.islandPage === "shelf" ? "collapse" : "shelf";
            break;
        case "sidebar-left": GlobalStates.toggleSidebarLeft(output); break;
        case "settings": GlobalStates.toggleSettings(); break;
        case "wallpaper": IrisWallpaper.request("ui", "", output); break;
        case "cheatsheet": GlobalStates.cheatsheetOpen = !GlobalStates.cheatsheetOpen; break;
        case "tools": GlobalStates.overlayOpen = !GlobalStates.overlayOpen; break;
        case "screenshot": Quickshell.execDetached(["ryoku-cmd-ryoshot"]); break;
        case "session": GlobalStates.sessionOpen = !GlobalStates.sessionOpen; break;
        case "voice":
            // A Prism-managed binding replaces the legacy Ryoku toggle.
            if (IrisVoxtype.boundShortcut) return "ok";
            if (!IrisVoxtype.ready) return "err style-x: VoxType is not ready";
            IrisVoxtype.toggleRecording();
            break;
        default: return "err style-x: unsupported surface " + id;
        }
        return "ok";
    }

    function openRyokuSettings(section: string): string {
        return root.settings.open(section);
    }

    function closeRyokuSettings(): void {
        root.settings.close();
    }

    function runFamilyVerb(family: string): string {
        const verb = GlobalStates.familyVerb(family, "toggle");
        if (!verb)
            return "err style-x: " + family + " is not available";
        verb();
        return "ok";
    }
}
