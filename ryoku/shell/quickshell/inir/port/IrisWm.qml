pragma Singleton

import QtQuick
import Quickshell
import Ryoku.Ui.Singletons

// The neutral subset of Iris's 2.33.87 window/workspace surface. Keep the
// frame's field names at this boundary, but let provider IDs stay opaque.
// Native Niri IPC and Niri-only features still belong to upstream's services.
Singleton {
    id: root

    readonly property bool ready: Wm.ready
    readonly property string workspaceModel: Wm.workspaceModel
    readonly property var caps: Wm.caps
    readonly property bool workspaceActions: root.ready && root.caps.workspaces
    readonly property bool windowWorkspaceMap: root.ready && root.caps.windowWorkspaceMap
    readonly property bool moveWindowWithoutFollow: root.workspaceActions
        && root.caps.moveWindowWithoutFollow === true
    readonly property bool nativeOverview: root.ready && root.caps.nativeOverview
    readonly property bool windowFloat: root.ready && root.caps.windowFloat
    readonly property bool inOverview: root.ready && root.caps.overviewState && Wm.overviewOpen
    readonly property string currentOutput: Wm.focusedOutput
    readonly property string keyboardLayout: Wm.keyboardLayout

    function workspaceIsEmpty(outputName: string): bool {
        if (!root.windowWorkspaceMap)
            return false;
        const active = root.allWorkspaces.find(ws => ws.output === outputName && ws.is_active);
        return active !== undefined && !root.windows.some(window => window.workspace_id === active.id);
    }
    readonly property string focusedWorkspaceId: String(Wm.focusedWorkspace?.id ?? "")

    readonly property var outputs: {
        const byName = Object.create(null);
        for (const output of Wm.outputs) {
            byName[output.name] = {
                name: output.name,
                logical: {
                    x: output.x,
                    y: output.y,
                    width: output.width,
                    height: output.height,
                    scale: output.scale
                }
            };
        }
        return byName;
    }

    readonly property string _focusedWindowId: String(Wm.focusedWindow?.id ?? "")
    readonly property var windows: {
        const result = [];
        for (const window of Wm.windows) {
            const id = String(window.id ?? "");
            if (!id)
                continue;
            const handle = window.toplevel;
            const focused = id === root._focusedWindowId;
            result.push({
                id: id,
                nativeWindowId: id,
                app_id: window.appId,
                title: window.title,
                workspace_id: String(window.workspace ?? ""),
                output: window.output,
                is_active: focused,
                is_focused: focused,
                is_activated: focused || handle?.activated === true,
                is_urgent: handle?.urgent === true,
                is_floating: window.floating,
                is_fullscreen: handle?.fullscreen === true,
                is_minimized: handle?.minimized === true,
                focusOrder: window.focusOrder,
                x: window.x,
                y: window.y,
                width: window.width,
                height: window.height,
                toplevel: handle
            });
        }
        return result;
    }
    readonly property var activeWindow: root.windows.find(window => window.is_focused) ?? null
    readonly property var mruWindowIds: root.ready && root.caps.focusHistory
        ? root.windows.filter(window => window.focusOrder >= 0)
            .sort((a, b) => a.focusOrder - b.focusOrder).map(window => window.id)
        : []

    readonly property var _activeWindowIdsByWorkspace: {
        const ids = Object.create(null);
        const ranks = Object.create(null);
        if (root.caps.focusHistory) {
            for (const window of root.windows) {
                const id = window.workspace_id;
                const rank = window.focusOrder;
                if (id && rank >= 0 && (ranks[id] === undefined || rank < ranks[id])) {
                    ranks[id] = rank;
                    ids[id] = window.id;
                }
            }
        }
        const focused = root.activeWindow;
        if (focused?.workspace_id)
            ids[focused.workspace_id] = focused.id;
        return ids;
    }
    readonly property var allWorkspaces: {
        const byWorkspace = root._activeWindowIdsByWorkspace;
        const result = [];
        for (const workspace of Wm.workspaces) {
            if (workspace.special)
                continue;
            const id = String(workspace.id ?? "");
            if (!id)
                continue;
            result.push({
                id: id,
                name: workspace.name,
                idx: workspace.index ?? 0,
                output: workspace.output,
                is_active: workspace.active,
                is_focused: id === root.focusedWorkspaceId,
                active_window_id: byWorkspace[id] ?? "",
                is_urgent: workspace.urgent,
                is_occupied: workspace.occupied,
                has_fullscreen: workspace.fullscreen,
                layout: workspace.layout,
                canActivate: workspace.canActivate
            });
        }
        return result;
    }
    readonly property var workspaces: {
        const byId = Object.create(null);
        for (const workspace of root.allWorkspaces)
            byId[workspace.id] = workspace;
        return byId;
    }

    // Provider rows are authoritative. A foreign-toplevel handle adds flags
    // and capture metadata when present; activation/close always round-trip
    // the same provider ID, even without a handle.
    readonly property var sortedToplevels: {
        const outputs = root.outputs;
        const workspaces = root.workspaces;
        const rows = root.windows.map(window => {
            const logical = outputs[window.output]?.logical;
            return {
                window: window,
                outputX: logical?.x ?? Infinity,
                outputY: logical?.y ?? Infinity,
                index: workspaces[window.workspace_id]?.idx || Infinity
            };
        });
        rows.sort((a, b) => (a.outputX - b.outputX) || (a.outputY - b.outputY)
            || (a.index - b.index) || (a.window.x - b.window.x) || (a.window.y - b.window.y));
        return rows.map(row => {
            const window = row.window;
            const id = window.id;
            const handle = window.toplevel;
            return {
                appId: window.app_id,
                title: window.title,
                activated: window.is_activated,
                minimized: window.is_minimized,
                urgent: window.is_urgent,
                fullscreen: window.is_fullscreen,
                maximized: handle?.maximized === true,
                screens: handle?.screens ?? [],
                nativeWindowId: id,
                nativeWorkspaceId: window.workspace_id,
                _sourceKey: "wm:" + id,
                _sourceToplevel: handle,
                activate: () => root.focusWindow(id),
                close: () => root.closeWindow(id)
            };
        });
    }

    signal windowFocusRequested()

    function hasFullscreenOnOutput(outputName: string): bool {
        return root.ready && Wm.outputHasFullscreen(outputName);
    }

    // True means dispatched, not confirmed; the provider frames reflect the
    // result. Never reinterpret an unknown id as a name or a relative selector.
    function focusWindow(windowId: string): bool {
        if (!root.ready || !root.windows.some(window => window.id === windowId))
            return false;
        root.windowFocusRequested();
        Wm.focusWindow(windowId);
        return true;
    }

    function closeWindow(windowId: string): bool {
        if (!root.ready || !root.windows.some(window => window.id === windowId))
            return false;
        Wm.closeWindow(windowId);
        return true;
    }

    function switchToWorkspaceById(workspaceId: string): bool {
        if (!root.workspaceActions || !root.workspaces[workspaceId]?.canActivate)
            return false;
        Wm.focusWorkspace(workspaceId);
        return true;
    }

    function moveWindowToWorkspaceById(windowId: string, workspaceId: string, follow: var): bool {
        const shouldFollow = follow === true;
        if (!root.workspaceActions || (!shouldFollow && !root.moveWindowWithoutFollow)
                || !root.workspaces[workspaceId]
                || !root.windows.some(window => window.id === windowId))
            return false;
        Wm.moveWindowToWorkspace(windowId, workspaceId, shouldFollow);
        return true;
    }

    function focusWorkspaceUp(): bool {
        if (!root.workspaceActions)
            return false;
        Wm.cycleWorkspace(-1);
        return true;
    }

    function focusWorkspaceDown(): bool {
        if (!root.workspaceActions)
            return false;
        Wm.cycleWorkspace(1);
        return true;
    }

    function toggleOverview(): bool {
        if (!root.nativeOverview)
            return false;
        Wm.toggleOverview();
        return true;
    }

    function toggleWindowFloating(windowId: string): bool {
        if (!root.windowFloat || !root.windows.some(window => window.id === windowId))
            return false;
        Wm.floatWindow(windowId);
        return true;
    }
}
