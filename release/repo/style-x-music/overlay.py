#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Apply Code-Zero's X Music presentation to a staging root of Ryotunes v1.2.7."""

from pathlib import Path
import shutil
import subprocess
import sys


def overlay(root):
    share = root / "usr/share"
    client = share / "ryotunes/client"
    changes = {}

    def replace(path, old, new, count=1):
        text = changes[path] if path in changes else path.read_text(encoding="utf-8")
        matches = text.count(old)
        if matches != count:
            raise ValueError(f"{path.relative_to(root)}: expected {count}, found {matches} matches for {old!r}")
        changes[path] = text.replace(old, new)

    def qml(file, *replacements):
        for replacement in replacements:
            replace(client / file, *replacement)

    qml("qmldir", ("App 1.0 App.qml",
                   "singleton StyleXTheme 1.0 StyleXTheme.qml\nXLiquidIcon 1.0 XLiquidIcon.qml\nApp 1.0 App.qml"))
    qml("Daemon.qml",
        ("ryotunesd is not connected", "X Music’s playback service is not connected", 3))
    qml("Skin.qml",
        ("        if (root.unpinned) {\n            return { paper: Tokens.paper",
         "        if (StyleXTheme.active || root.unpinned) {\n            return { paper: Tokens.paper"),
        ("alert: root.fallback.modes.dark.alert };",
         'alert: StyleXTheme.role("error", root.fallback.modes.dark.alert) };'),
        ('readonly property var type: ({ display: root.pick("type", "display"), ui: root.pick("type", "ui"), mono: root.pick("type", "mono") })',
         '''readonly property var type: ({
        display: StyleXTheme.font("fontDisplay", root.pick("type", "display")),
        ui: StyleXTheme.font("fontUi", root.pick("type", "ui")),
        mono: StyleXTheme.font("fontMono", root.pick("type", "mono"))
    })'''),
        ('readonly property var shape: ({ radius: root.pick("shape", "radius"), radiusCard: root.pick("shape", "radiusCard") })',
         '''readonly property var shape: ({
        radius: StyleXTheme.metric("radiusControl", root.pick("shape", "radius"), 0, 48),
        radiusCard: StyleXTheme.metric("radiusPanel", root.pick("shape", "radiusCard"), 0, 64)
    })'''),
        ("        var r = Tokens.reduceMotion, s = Tokens.motionScale;  // bind",
         '''        if (StyleXTheme.active) {
            const ms = StyleXTheme.snapshot.reduceMotion ? 0 : StyleXTheme.metric("motionMs", 200, 0, 1000);
            return { snap: Math.round(ms * 0.45), move: Math.round(ms * 0.85), swap: ms, slow: ms };
        }
        var r = Tokens.reduceMotion, s = Tokens.motionScale;  // bind'''),
        ('root.followSystem ? Tokens.decor : (root.manifest.decor || root.fallback.decor)',
         'root.followSystem ? (Tokens.decor || root.fallback.decor) : (root.manifest.decor || root.fallback.decor)'),
        ("    function apply() {\n        if (root.unpinned) {\n            if (Tokens.namedScheme && Tokens.namedScheme.__skin)",
         '''    function apply() {
        const snapshot = StyleXTheme.snapshot;
        if (snapshot) {
            if (Tokens.namedScheme !== snapshot.roles)
                Tokens.namedScheme = snapshot.roles;
            return;
        }
        if (root.unpinned) {
            if (Tokens.namedScheme && (Tokens.namedScheme.__skin || Tokens.namedScheme.__styleX))'''),
        ("        function onNamedSchemeChanged(): void { if (!root.unpinned) root.apply(); }",
         '''        function onNamedSchemeChanged(): void {
            if (StyleXTheme.snapshot) {
                if (!Tokens.namedScheme || !Tokens.namedScheme.__styleX)
                    root.apply();
            } else if (!root.unpinned) {
                root.apply();
            }
        }
    }
    Connections {
        target: StyleXTheme
        function onSnapshotChanged(): void { root.apply(); }'''),
        ('var modeKey = root.unpinned ? (Tokens.light ? "light" : "dark") : root.mode;',
         'var modeKey = (StyleXTheme.active || root.unpinned) ? (Tokens.light ? "light" : "dark") : root.mode;'))

    qml("Style.qml",
        ("    function sp(n) { return Math.round(n * 4 * root.uiScale); }",
         '''    readonly property real density: StyleXTheme.metric("spacing", 1, 0.75, 1.35)
    readonly property real fontScale: root.uiScale * StyleXTheme.metric("scale", 1, 0.75, 1.5)
    function sp(n) { return Math.round(n * 4 * root.uiScale * root.density); }

    // Keep the upstream surfaces when no local Style-X runtime publishes a snapshot.
    readonly property color field: StyleXTheme.role("surfaceContainerHigh", Tokens.paperLift)
    readonly property color outline: StyleXTheme.role("outlineVariant", Tokens.line)
    readonly property color focusLine: StyleXTheme.role("primary", Tokens.lineStrong)
    readonly property color action: StyleXTheme.role("primary", Tokens.bone)
    readonly property color onAction: StyleXTheme.role("onPrimary", Tokens.inkOnBone)
    readonly property int frameGap: StyleXTheme.active ? root.sp(2) : 0
    readonly property int frameRadius: StyleXTheme.active ? Skin.shape.radiusCard : 0
    readonly property int frameLine: StyleXTheme.active ? 1 : 0
    readonly property bool reduceMotion: StyleXTheme.active ? StyleXTheme.snapshot.reduceMotion : Tokens.reduceMotion'''),
        ('* root.uiScale),\n', '* root.fontScale),\n', 7),
        ('hero: Math.round(44 * root.uiScale)', 'hero: Math.round(44 * root.fontScale)'),
        ("!Tokens.reduceMotion && !root.powerSaver", "!root.reduceMotion && !root.powerSaver"),
        ("        var policy = Skin.accent;", "        if (StyleXTheme.active) return Tokens.sun;\n        var policy = Skin.accent;"))
    qml("lib/playback.js", ("and Ryotunes will connect", "and X Music will connect"),
        ("Ryotunes picks the session up automatically", "X Music picks the session up automatically"))

    qml("shell.qml",
        ('title: shellRoot.devTitle || "Ryotunes"', 'title: shellRoot.devTitle || "X Music"'),
        ('        color: Tokens.paper\n', '        color: StyleXTheme.role("background", Tokens.paper)\n'))
    qml("App.qml",
        ("        id: frame\n        anchors.fill: parent\n        spacing: 0",
         "        id: frame\n        anchors.fill: parent\n        anchors.margins: Style.frameGap\n        spacing: Style.frameGap"),
        ("            Layout.fillHeight: true\n            spacing: 0\n\n            Sidebar {",
         "            Layout.fillHeight: true\n            spacing: Style.frameGap\n\n            Sidebar {"),
        ("color: Qt.rgba(Tokens.paper.r, Tokens.paper.g, Tokens.paper.b, 0.88)",
         'color: StyleXTheme.role("surface", Qt.rgba(Tokens.paper.r, Tokens.paper.g, Tokens.paper.b, 0.88))'),
        ("Tokens.durFastEffects", "(StyleXTheme.active ? Style.motion.swap : Tokens.durFastEffects)", 3),
        ("        color: Tokens.paperLift\n", '        color: StyleXTheme.role("surfaceContainerHigh", Tokens.paperLift)\n'))
    qml("chrome/TitleBar.qml",
        ("    Hairline { anchors.bottom: parent.bottom; width: parent.width; height: 1 }",
         '''    radius: Style.frameRadius
    border.width: Style.frameLine
    border.color: Style.outline
    Hairline { visible: !StyleXTheme.active; anchors.bottom: parent.bottom; width: parent.width; height: 1 }'''),
        ("    color: Tokens.paper\n", '    color: StyleXTheme.role("surfaceContainerLow", Tokens.paper)\n'),
        ("        // --- rail toggle + history",
         '''        XLiquidIcon {
            visible: !root.sidebarOpen
            Layout.preferredWidth: Style.sp(7)
            Layout.preferredHeight: Layout.preferredWidth
            accent: Style.accent
            liquid: StyleXTheme.glass
        }

        // --- rail toggle + history'''),
        ("        Item { Layout.fillWidth: true }\n\n        // --- provider switch",
         '''        Text {
            visible: !root.sidebarOpen && root.width > Style.sp(280)
            text: "X Music"
            color: Style.accent
            font.family: Style.fontDisplay
            font.pixelSize: Style.fs.md
            font.weight: Font.DemiBold
        }
        Item { Layout.fillWidth: true }

        // --- provider switch'''),
        ("            color: Tokens.paperLift\n", "            color: Style.field\n", 2),
        ("searchInput.activeFocus ? Tokens.lineStrong : Tokens.line", "searchInput.activeFocus ? Style.focusLine : Style.outline"))
    qml("chrome/PlayerBar.qml",
        ("color: Qt.rgba(Tokens.paper.r, Tokens.paper.g, Tokens.paper.b, 0.9)",
         'color: StyleXTheme.role("surfaceContainerHigh", Qt.rgba(Tokens.paper.r, Tokens.paper.g, Tokens.paper.b, 0.9))'),
        ("    Hairline { anchors.top: parent.top; width: parent.width; height: 1 }",
         '''    radius: Style.frameRadius
    border.width: Style.frameLine
    border.color: Style.outline
    Hairline { visible: !StyleXTheme.active; anchors.top: parent.top; width: parent.width; height: 1 }'''))
    qml("chrome/Sidebar.qml",
        ("        Hairline { anchors.right: parent.right; width: 1; height: parent.height }",
         '''        radius: Style.frameRadius
        border.width: Style.frameLine
        border.color: Style.outline
        Hairline { visible: !StyleXTheme.active; anchors.right: parent.right; width: 1; height: parent.height }'''),
        ("color: Qt.rgba(Tokens.paper.r, Tokens.paper.g, Tokens.paper.b, 0.9)",
         'color: StyleXTheme.role("surfaceContainerLow", Qt.rgba(Tokens.paper.r, Tokens.paper.g, Tokens.paper.b, 0.9))'),
        ('                color: "transparent"\n                border.width: 1\n                border.color: Tokens.lineSoft',
         '                color: StyleXTheme.role("surfaceContainer", "transparent")\n                border.width: 1\n                border.color: StyleXTheme.role("outlineVariant", Tokens.lineSoft)'),
        ('''                        color: Tokens.paperLift
                        border.width: 1
                        border.color: Tokens.lineSoft
                        Text {
                            anchors.centerIn: parent
                            text: "力"
                            color: Tokens.ink
                            font.family: Tokens.jp
                            font.pixelSize: Style.fs.xl
                        }''',
         '''                        color: StyleXTheme.role("surfaceContainerLow", Tokens.paperLift)
                        border.width: 1
                        border.color: StyleXTheme.role("outlineVariant", Tokens.lineSoft)
                        XLiquidIcon {
                            anchors.centerIn: parent
                            width: Style.sp(8)
                            height: width
                            accent: Style.accent
                            liquid: StyleXTheme.glass
                        }'''),
        ('text: "RYOTUNES"', 'text: "X Music"'),
        ('text: "RYOKU // MUSIC"', 'text: "STYLE-X // MUSIC"', 2))
    qml("chrome/RightPanel.qml",
        ("color: Qt.rgba(Tokens.paper.r, Tokens.paper.g, Tokens.paper.b, 0.9)",
         'color: StyleXTheme.role("surfaceContainer", Qt.rgba(Tokens.paper.r, Tokens.paper.g, Tokens.paper.b, 0.9))'),
        ("        Hairline { anchors.left: parent.left; width: 1; height: parent.height }",
         '''        radius: Style.frameRadius
        border.width: Style.frameLine
        border.color: Style.outline
        Hairline { visible: !StyleXTheme.active; anchors.left: parent.left; width: 1; height: parent.height }'''),
        ("                            color: Tokens.bone", "                            color: Style.action"),
        ("tabBtn.selected ? Tokens.inkOnBone", "tabBtn.selected ? Style.onAction", 2))
    qml("chrome/SearchSuggest.qml",
        ("color: Tokens.paperLift", "color: Style.field", 2),
        ("input.activeFocus ? Tokens.lineStrong : Tokens.line", "input.activeFocus ? Style.focusLine : Style.outline"))
    qml("chrome/ListenTogether.qml",
        ('Text { text: "力"; color: Tokens.inkMuted; font.family: Tokens.jp; font.pixelSize: Style.fs.sm }',
         'Icon { name: "music"; color: Style.accent; size: Style.fs.sm }'))
    qml("components/Btn.qml",
        ("root.primary ? Tokens.bone", "root.primary ? Style.action"),
        ("root.primary ? Tokens.inkOnBone", "root.primary ? Style.onAction", 2),
        ("root.primary && root.activeFocus ? Tokens.inkOnBone", "root.primary && root.activeFocus ? Style.onAction"),
        ("root.activeFocus || hover.hovered ? Tokens.lineStrong : Tokens.line",
         "root.activeFocus || hover.hovered ? Style.focusLine : Style.outline"))
    qml("components/IconButton.qml",
        ("root.primary ? Tokens.bone", "root.primary ? Style.action"),
        ("root.primary ? Tokens.inkOnBone", "root.primary ? Style.onAction"),
        ("!Tokens.reduceMotion", "!Style.reduceMotion"))
    qml("components/Toggle.qml", ("root.checked ? Tokens.inkOnBone", 'root.checked ? StyleXTheme.role("onPrimary", Tokens.inkOnBone)'))
    qml("components/Backdrop.qml", ("Tokens.durSlowEffects", "StyleXTheme.active ? Style.motion.slow : Tokens.durSlowEffects"))
    qml("components/ProviderGlow.qml",
        ("property color glowColor: Style.providerColor", 'property color glowColor: StyleXTheme.role("tertiary", Style.providerColor)'),
        ("Tokens.durSlowEffects", "StyleXTheme.active ? Style.motion.slow : Tokens.durSlowEffects"))
    qml("components/DownloadButton.qml", ("!Tokens.reduceMotion", "!Style.reduceMotion"))
    qml("mini/MiniPlayer.qml",
        ("readonly property real radius: 16", 'readonly property real radius: StyleXTheme.metric("radiusPanel", 16, 0, 64)'),
        ("color: root.mix(Tokens.paper, Style.accent, 0.03)",
         'color: StyleXTheme.role("surfaceContainer", root.mix(Tokens.paper, Style.accent, 0.03))'),
        ("Tokens.durDefaultEffects", "StyleXTheme.active ? Style.motion.slow : Tokens.durDefaultEffects"),
        ("Ryotunes is ready", "X Music is ready", 2),
        ("力 RYOTUNES", "X Music"), ("Open full Ryotunes", "Open X Music"))
    qml("pages/HomePage.qml",
        ('Text { text: "力"; color: Tokens.ink; font.family: Tokens.jp; font.pixelSize: Style.fs.sm }',
         'Icon { name: "music"; color: Style.accent; size: Style.fs.sm }'),
        ('text: "HOME / LISTEN"', 'text: "X Music / Home"'))
    qml("pages/DiagnosticsPage.qml", ("Everything Ryotunes and its background service", "Everything X Music and its background service"))
    qml("pages/DownloadSettings.qml", ("Reconnect to Ryotunes", "Reconnect to X Music"))
    qml("pages/DownloadsPage.qml", ("Ryotunes", "X Music", 2), ("!Tokens.reduceMotion", "!Style.reduceMotion", 2))
    qml("pages/SettingsPage.qml",
        ('text: "力 // SETTINGS"', 'text: "X Music"'),
        ('text: "RYOTUNES // 設定"', 'text: "STYLE-X // SETTINGS"'),
        ('text: "The palette, type, motion and decor Ryotunes wears. System follows your Ryoku desktop; install more from RyoStore, or drop a folder in ~/.config/ryotunes/skins to add your own."',
         '''text: StyleXTheme.active
                                ? "X Music is following the active Style-X theme. The selected skin is used when Style-X is not running."
                                : "Choose the X Music palette, type, motion and decor. System follows the desktop. Install more from RyoStore or add your own to ~/.config/ryotunes/skins."'''),
        ('text: "Follow the desktop automatically, or pin Ryotunes to the skin\'s light or dark mode."',
         'text: "Follow the desktop automatically, or pin the fallback skin to its light or dark mode."'),
        ("color: Tokens.paperLift", "color: Style.field", 4),
        ("activeFocus ? Tokens.lineStrong : Tokens.line", "activeFocus ? Style.focusLine : Style.outline", 3),
        ("Launch Ryotunes automatically", "Launch X Music automatically"),
        ("every Ryotunes client", "every X Music client"),
        ('"Ryotunes"', '"X Music"', 7),
        ("Folders Ryotunes watches", "Folders X Music watches"),
        ('"Ryotunes Queue"', '"X Music Queue"'),
        ("Choose a Ryotunes playlist file", "Choose an X Music playlist file"),
        (". Ryotunes checks GitHub only when you ask — nothing runs in the background.",
         ". Upstream updates are checked only when you ask. Installing one replaces this Style-X build."),
        ("Keep Ryotunes open", "Keep X Music open"),
        ('return "Ryotunes " + page.installedVersion + " installed — restarting Ryotunes to finish.',
         'return "Version " + page.installedVersion + " installed — restarting the client to finish.'),
        ('return "Ryotunes " + info.latestVersion + " is already installed. Restart Ryotunes to start using it."',
         'return "Version " + info.latestVersion + " is already installed. Restart the client to start using it."'),
        ("A focused Ryoku desktop music instrument:", "The Style-X music player:"),
        ("Ryotunes is built by two developers. Open their GitHub profiles:", "Meet the upstream music player developers:"),
        ("Ryotunes is a fork of LiMusic, released under the GNU General Public License v3.0 or later.",
         "X Music is built on Ryotunes, a fork of LiMusic, under the GNU General Public License v3.0 or later."))

    desktop = share / "applications/ryotunes.desktop"
    replace(desktop, "Name=Ryotunes\n", "Name=X Music\n")
    replace(desktop, "Comment=Ryoku's main music app — discover, stream, and enjoy your music collection",
            "Comment=Discover, stream, and play music with Style-X")
    replace(desktop, "Icon=ryotunes\n", "Icon=x-music\n")
    appstream = share / "metainfo/dev.ryoku.ryotunes.metainfo.xml"
    replace(appstream, "<name>Ryotunes</name>", "<name>X Music</name>")
    replace(appstream, "<summary>Ryoku's main music app</summary>", "<summary>Native Style-X music player</summary>")
    replace(appstream, "with Ryotunes, Ryoku's main music app.", "with X Music.")
    replace(appstream, "and Ryoku's colours", "and the active Style-X theme")

    for path, text in changes.items():
        path.write_text(text, encoding="utf-8")
    assets = Path(__file__).resolve().parent
    for name in ("StyleXTheme.qml", "XLiquidIcon.qml", "x-mark.svg", "x-glass.svg"):
        shutil.copyfile(assets / name, client / name)

    icons = share / "icons/hicolor"
    icon = assets / "x-music.svg"
    scalable = icons / "scalable/apps"
    scalable.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(icon, scalable / icon.name)
    # The desktop entry uses x-music; the upstream client/tray can still use ryotunes.
    for png in icons.glob("*/apps/ryotunes.png"):
        width, height = png.parent.parent.name.split("x")
        subprocess.run(["rsvg-convert", "-w", width, "-h", height, "-o", str(png), str(icon)], check=True)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(f"Usage: {sys.argv[0]} PACKAGE_ROOT")
    try:
        overlay(Path(sys.argv[1]))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"X Music overlay: {error}")
