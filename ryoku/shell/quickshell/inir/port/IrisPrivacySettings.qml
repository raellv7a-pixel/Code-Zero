pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.modules.common

Singleton {
    readonly property var page: ({ id: "privacy", title: "Privacy", icon: "shield" })
    readonly property var rows: [
        { section: "privacy", group: "Streamer Mode", path: "ryoku.privacy.streamer.manual", kind: "switch",
            label: "Enable Streamer Mode manually", glyph: "shield",
            description: "Keep notifications from selected apps out of the shell. They remain in your history.",
            state: () => IrisStreamer.manual, set: value => IrisStreamer.setManual(value), locked: () => !Config.ready },
        { section: "privacy", group: "Streamer Mode", path: "ryoku.privacy.streamer.auto", kind: "switch",
            label: "Enable during detected screen sharing", glyph: "screen_share",
            description: "Works with supported recording and sharing sessions. Some capture methods cannot be detected.",
            state: () => IrisStreamer.automatic, set: value => IrisStreamer.setAutomatic(value), locked: () => !Config.ready,
            keywords: ["autorecord", "OBS", "transmission", "gravação", "compartilhamento"] },
        { section: "privacy", group: "Streamer Mode", path: "ryoku.privacy.streamer.apps", kind: "list", fullWidth: true,
            label: "Private notification apps", glyph: "notifications_off", summary: false,
            view: Qt.resolvedUrl("IrisStreamerApps.qml") },
        { section: "privacy", group: "Window protection", path: "ryoku.privacy.windows", kind: "list", fullWidth: true,
            label: "Protected windows", glyph: "visibility_off", summary: false,
            showIf: () => IrisWm.ready && IrisWm.caps.windowPrivacy === true,
            view: Qt.resolvedUrl("IrisWindowPrivacy.qml") }
    ]
}
