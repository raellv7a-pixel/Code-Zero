pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Ryoku.Ui.Singletons

// Compatibility shapes used by the copied dock services, derived entirely
// from the neutral window-manager state.
Singleton {
    id: root

    readonly property var outputs: {
        const nativeOutputs = Wm.outputs || [];
        const result = [];
        for (let i = 0; i < nativeOutputs.length; i++) {
            const output = nativeOutputs[i];
            result.push({
                "name": output.name,
                "model": output.model ?? "",
                "make": output.make ?? "",
                "activeWorkspace": { "id": output.activeWorkspace ?? "" },
                "specialWorkspace": { "name": Wm.activeSpecialWorkspace(output.name) }
            });
        }
        return result;
    }

    readonly property var windows: Wm.windows || []
    readonly property var focusedWorkspace: Wm.focusedWorkspace

    function toplevelOnScreen(toplevel) {
        if (!toplevel)
            return false;
        for (const window of root.windows) {
            if (window.toplevel === toplevel)
                return window.output !== "";
        }
        return true;
    }

    function outputHasFullscreen(name) {
        return Wm.outputHasFullscreen(name);
    }

    function clientsForWorkspace(workspaceId) {
        return Wm.windowsOnWorkspace(workspaceId);
    }
}
