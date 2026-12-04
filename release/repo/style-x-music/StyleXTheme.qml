// SPDX-License-Identifier: GPL-3.0-or-later
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    readonly property var snapshot: root.decode(source.text())
    readonly property bool active: !!root.snapshot
    readonly property var appearance: root.active ? root.snapshot.appearance : ({})
    readonly property bool glass: root.snapshot?.glass === true

    function decode(text: string): var {
        if (!text) return null;
        try {
            const value = JSON.parse(text);
            if (!value || value.schema !== 1 || !value.roles || !value.appearance) return null;
            const keys = ["primary", "onPrimary", "secondary", "onSecondary", "tertiary", "onTertiary",
                "background", "onBackground", "surface", "onSurface", "surfaceContainerLow",
                "surfaceContainer", "surfaceContainerHigh", "onSurfaceVariant", "outline", "outlineVariant",
                "inverseSurface", "inverseOnSurface", "error", "onError"];
            const roles = { __styleX: true };
            for (const key of keys) {
                const color = value.roles[key];
                if (typeof color !== "string" || !/^#[0-9a-f]{6}$/i.test(color)) return null;
                roles[key] = color;
            }
            return { roles: roles, appearance: value.appearance, reduceMotion: value.reduceMotion === true,
                glass: value.material?.glass === true };
        } catch (_) {
            return null;
        }
    }

    function font(key: string, fallback: string): string {
        const value = root.appearance[key];
        return typeof value === "string" && value.trim() ? value : fallback;
    }

    function metric(key: string, fallback: real, low: real, high: real): real {
        const value = root.appearance[key];
        return typeof value === "number" && Number.isFinite(value) ? Math.max(low, Math.min(high, value)) : fallback;
    }

    function role(key: string, fallback: color): color {
        return root.active ? Qt.color(root.snapshot.roles[key]) : fallback;
    }

    FileView {
        id: source
        path: root.runtime.startsWith("/") ? root.runtime + "/code-zero-style-x-theme.json" : ""
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
    }
}
