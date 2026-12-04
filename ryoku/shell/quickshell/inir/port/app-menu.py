# SPDX-License-Identifier: GPL-3.0-only


def apply(payload, patch):
    patch("IrisConfigSchema.qml", [("    property JsonObject palette: JsonObject {", '''    property JsonObject appMenu: JsonObject {
        property list<string> favorites: []
        property list<var> folders: []
        property list<string> hidden: []
        property string view: "grid"
        property string order: "asc"
    }
    property JsonObject palette: JsonObject {''')], port_import=False)

    patch("dock/IrisDock.qml", [
        ("import qs.services\n", "import qs.services\nimport qs.services.deferred\nimport qs.modules.iris.palette\n"),
        ("    readonly property alias menuOpen: window.menuOpen\n", '''    readonly property alias menuOpen: window.menuOpen
    readonly property alias applicationsOpen: window.applicationsOpen
    readonly property alias applicationsPresent: window.applicationsPresent
    readonly property alias applicationsRail: window.applicationsRail
    readonly property real applicationsTint: applications.opacity
'''),
        ("            readonly property bool spotlightHere: GlobalStates.searchOpen && window.focusedOutput", '''            readonly property bool applicationsOpen: GlobalStates.searchOpen && window.focusedOutput
                && !IrisState.edit && !GlobalStates.widgetEditMode && !GlobalStates.screenLocked
                && (Config.options?.iris?.modules?.palette ?? true)
                && (Config.options?.enabledPanels ?? []).includes("irisPalette")
            readonly property bool applicationsPresent: window.applicationsOpen || menuExpansion.value > 0
            readonly property real spread: Math.min(1, menuExpansion.value)
            readonly property bool dockEnabled: root.options?.enable ?? true
            readonly property real appsWidth: Math.max(0, Math.min(window.width - 2 * IrisFrame.band - 32 * root.d, 1000 * root.d))
            readonly property real appsHeight: Math.max(0, Math.min(root.height - 2 * IrisFrame.band - 32 * root.d, 550 * root.d))
            readonly property bool joinsDockEdge: root.notch || window.spread > 0
            readonly property vector4d applicationsRail: {
                const navigation = applications.item
                if (!navigation || applications.opacity <= 0) return Qt.vector4d(0, 0, 0, 0)
                const x = dock.x
                const y = dock.y + window.screenOffsetY
                const band = IrisFrame.band
                return Qt.vector4d(x - (root.atLeft ? band : 0), y - (root.atTop ? band : 0),
                    x + navigation.navigationWidth, y + dock.height + (root.atBottom ? band : 0))
            }
            function morph(rest: real, expanded: real): real {
                return rest + (expanded - rest) * window.spread
            }
            IrisSpring {
                id: menuExpansion
                surface: "dock"
                minimum: 0
                to: window.applicationsOpen ? 1 : 0
            }
            onApplicationsOpenChanged: if (window.applicationsOpen) {
                window.menuApp = null
                if (applications.item) applications.item.focusSearch()
            }'''),
        ("(window.askedShown || window.menuOpen || window.editingDock)",
         "(window.askedShown || window.menuOpen || window.editingDock || window.applicationsPresent)"),
        ("|| window.askedShown || window.spotlightHere || window.workspaceEmpty || IrisState.edit)",
         "|| window.askedShown || window.applicationsPresent || window.workspaceEmpty || IrisState.edit)"),
        ("            implicitHeight: window.dockHeight + window.edgeGap + window.headroom + window.menuReserve",
         '''            implicitHeight: Math.max(window.appsHeight + window.edgeGap,
                window.dockHeight + window.edgeGap + window.headroom + window.menuReserve)'''),
        ("readonly property bool inputOff: window.fullscreenIdle || GlobalStates.widgetEditMode",
         "readonly property bool inputOff: window.fullscreenIdle || GlobalStates.widgetEditMode || (!window.dockEnabled && !window.applicationsPresent)"),
        ("property real edgeOffset: window.revealed ? window.edgeGap : -(window.dockHeight + 6 * root.d)",
         '''property real restOffset: window.revealed ? window.edgeGap : -(window.dockHeight + 6 * root.d)
            readonly property real edgeOffset: window.morph(window.restOffset, IrisFrame.band)'''),
        ("Behavior on edgeOffset", "Behavior on restOffset"),
        ("Math.max(2, window.dockHeight + window.edgeOffset", "Math.max(2, (root.vertical ? dock.width : dock.height) + window.edgeOffset"),
        ("                if (window.menuOpen) return window.frozenSlotX", '''                if (window.applicationsPresent) return null
                if (window.menuOpen) return window.frozenSlotX'''),
        ("                const attached = root.notch && IrisFrame.band > 0 ? IrisFrame.band : 0", '''                // Follow the Island's one-body join. Extend its closing edge
                // under the band by the corner radius, not through a second body.
                const attached = window.morph(root.notch ? IrisFrame.band : 0,
                    IrisFrame.band + dock.radius)'''),
        ("                if (root.notch && !IrisFrame.framed)", "                if (window.joinsDockEdge && !IrisFrame.framed)"),
        ('''                    fuse: root.rail ? IrisFrame.railFuse
                        : root.notch ? Math.round(IrisStyle.fuseEdge * window.notchReveal) : IrisStyle.fuse,
                    id: "dock", joins: !root.notch ? "" : IrisFrame.framed ? "frame" : "dockEdge", glass: window.bodyGlass''',
         '''                    fuse: root.rail ? IrisFrame.railFuse : Math.round(window.morph(
                        root.notch ? IrisStyle.fuseEdge * window.notchReveal : IrisStyle.fuse, IrisStyle.fuseEdge)),
                    id: "dock", joins: !window.joinsDockEdge ? "" : IrisFrame.framed ? "frame" : "dockEdge", glass: window.bodyGlass'''),
        ('''                    dock.radius - IrisStyle.tileRadius(root.plateSize) - (root.slotWidth - root.plateSize) / 2)''',
         '''                    dock.restRadius - IrisStyle.tileRadius(root.plateSize) - (root.slotWidth - root.plateSize) / 2)'''),
        ('''                width: root.vertical ? window.dockHeight : Math.min(window.width - 32, appRow.implicitWidth + dock.padding * 2)
                height: root.rail ? window.height
                    : root.vertical ? Math.min(window.height - 32, appRow.implicitHeight + dock.padding * 2) : window.dockHeight''',
         '''                readonly property real restWidth: root.vertical ? window.dockHeight
                    : Math.min(window.width - 32, appRow.implicitWidth + dock.padding * 2)
                readonly property real restHeight: root.rail ? window.height : root.vertical
                    ? Math.min(window.height - 32, appRow.implicitHeight + dock.padding * 2) : window.dockHeight
                width: Math.round(window.morph(dock.restWidth, Math.max(window.appsWidth, Math.min(dock.restWidth, window.width))))
                height: Math.round(window.morph(dock.restHeight, root.rail ? dock.restHeight : window.appsHeight))'''),
        ("enabled: window.reflowing && !root.vertical", "enabled: window.reflowing && !root.vertical && !window.applicationsPresent"),
        ("enabled: window.reflowing && root.vertical && !root.rail", "enabled: window.reflowing && root.vertical && !root.rail && !window.applicationsPresent"),
        ('''                radius: root.rail ? 0 : IrisStyle.profileRadius(IrisStyle.bodyProfile(IrisStyle.dockShape, root.notch), dock.thickness)
                quiet: true
                opacity: window.revealed || window.edgeOffset > -window.dockHeight ? 1 : 0''',
         '''                readonly property real restRadius: root.rail ? 0 : IrisStyle.profileRadius(IrisStyle.bodyProfile(IrisStyle.dockShape, root.notch), dock.thickness)
                radius: window.morph(dock.restRadius, IrisStyle.surfaceRadius("dock", IrisStyle.radiusPanel))
                quiet: true
                opacity: window.applicationsPresent || (window.dockEnabled && (window.revealed || window.edgeOffset > -window.dockHeight)) ? 1 : 0

                MouseArea {
                    anchors.fill: parent
                    z: 24
                    enabled: window.applicationsOpen
                    acceptedButtons: Qt.AllButtons
                }

                ClippingRectangle {
                    anchors.fill: parent
                    z: 25
                    visible: window.applicationsPresent
                    color: "transparent"
                    topLeftRadius: root.atLeft || root.atTop ? 0 : dock.radius
                    topRightRadius: root.atRight || root.atTop ? 0 : dock.radius
                    bottomLeftRadius: root.atLeft || root.atBottom ? 0 : dock.radius
                    bottomRightRadius: root.atRight || root.atBottom ? 0 : dock.radius

                    Loader {
                        id: applications
                        anchors.fill: parent
                        active: window.applicationsPresent
                        enabled: window.applicationsOpen
                        opacity: window.spread >= 1 ? 1 : IrisStyle.contentAt(window.spread)
                        onLoaded: if (window.applicationsOpen) item.focusSearch()
                        sourceComponent: IrisAppMenu {
                            id: appMenu
                            searching: LauncherSearch.query.length > 0
                            onDismissed: GlobalStates.searchOpen = false
                            onToolRequested: key => {
                                const prefix = Config.options?.search?.prefix ?? ({})
                                const defaults = { action: "/", shellCommand: "$", math: "=", clipboard: ";", emojis: ":", webSearch: "?" }
                                LauncherSearch.query = prefix[key] || defaults[key]
                                appMenu.focusSearch()
                            }
                            searchComponent: Component {
                                IrisPalette {
                                    screen: root.screen
                                    embedded: true
                                    hostActive: window.applicationsOpen
                                    browseHost: appMenu
                                }
                            }
                        }
                    }
                }'''),
        ('''                    id: appRow
''', '''                    id: appRow
                    opacity: 1 - IrisStyle.ramp(window.spread, 0, IrisStyle.contentRise)
                    enabled: !window.applicationsOpen
'''),
        ("visible: !window.spotlightHere && IrisDesign.has", "visible: !window.applicationsOpen && IrisDesign.has"),
        ("visible: !window.spotlightHere && !IrisDesign.has", "visible: !window.applicationsOpen && !IrisDesign.has"),
        ("visible: window.spotlightHere", "visible: window.applicationsOpen"),
    ], port_import=False)

    patch("bar/IrisBar.qml", [
        ('''                dockShown: IrisState.dockShown,
''', '''                dockShown: IrisState.dockShown,
                dockBodies: IrisState.dockBody,
'''),
        ('''                    || (spotlightLoader.item?.present ?? false) || (galleryLoader.item?.present ?? false)''',
         '''                    || (dockLoader.item?.applicationsPresent ?? false) || (galleryLoader.item?.present ?? false)'''),
        ('''|| (dockLoader.item?.menuOpen ?? false) || (spotlightLoader.item?.here && GlobalStates.searchOpen)''',
         '''|| (dockLoader.item?.menuOpen ?? false) || (dockLoader.item?.applicationsOpen ?? false)'''),
        ('''|| (dockLoader.item?.menuOpen ?? false) || (spotlightLoader.item?.armed ?? false)''',
         '''|| (dockLoader.item?.menuOpen ?? false) || (dockLoader.item?.applicationsOpen ?? false)'''),
        ('''                    || barWindow.overviewKeysOverFullscreen''',
         '''                    || barWindow.overviewKeysOverFullscreen
                    || (barWindow.fullscreenHere && (dockLoader.item?.applicationsPresent ?? false))'''),
        ('''                    enabled: dockLoader.item?.menuOpen ?? false
                    acceptedButtons: Qt.AllButtons
                    onPressed: dockLoader.item.closeMenu()''', '''                    enabled: (dockLoader.item?.menuOpen ?? false) || (dockLoader.item?.applicationsOpen ?? false)
                    acceptedButtons: Qt.AllButtons
                    onPressed: {
                        if (dockLoader.item.applicationsOpen) GlobalStates.searchOpen = false
                        else dockLoader.item.closeMenu()
                    }'''),
        ('''                // Above the banners and the Dock, under the Island it grows out of.
                Loader {
                    id: spotlightLoader
                    z: 2.5
                    anchors.fill: parent
                    anchors.margins: IrisFrame.band
                    active: Config.ready && GlobalStates.deferredPanelsReady
                        && (Config.options?.enabledPanels ?? []).includes("irisPalette")
                        && (Config.options?.iris?.modules?.palette ?? true)
                    asynchronous: true
                    sourceComponent: IrisPalette { screen: barWindow.screen }
                }

''', ""),
        ('''                    active: (Config.options?.iris?.dock?.enable ?? true) && GlobalStates.deferredPanelsReady''',
         '''                    active: GlobalStates.deferredPanelsReady && ((Config.options?.iris?.dock?.enable ?? true)
                        || GlobalStates.searchOpen || (item?.applicationsPresent ?? false))'''),
        ('''                    z: 2
                    anchors.fill: parent
                    active: GlobalStates.deferredPanelsReady && ((Config.options?.iris?.dock?.enable ?? true)''',
         '''                    z: item?.applicationsPresent ? 6 : 2
                    anchors.fill: parent
                    active: GlobalStates.deferredPanelsReady && ((Config.options?.iris?.dock?.enable ?? true)'''),
        ('''                    frameMusicLevel: framePulse.visibleLevel
                    shapes: barWindow.fieldShapes''', '''                    frameMusicLevel: framePulse.visibleLevel
                    shapes: barWindow.fieldShapes
                    menuRail: dockLoader.item?.applicationsRail ?? Qt.vector4d(0, 0, 0, 0)
                    menuRailStrength: dockLoader.item?.applicationsTint ?? 0'''),
    ], port_import=False)

    patch("field/IrisField.qml", [
        ("    property var shapes: []\n", '''    property var shapes: []
    property vector4d menuRail: Qt.vector4d(0, 0, 0, 0)
    property real menuRailStrength: 0
'''),
        ("        readonly property color tint: root.tint\n", '''        readonly property color tint: root.tint
        readonly property vector4d menuRail: root.menuRail
        readonly property real menuRailFeather: Math.max(IrisStyle.fuseEdge, IrisStyle.radiusPanel)
        readonly property vector4d menuRailInk: {
            const ink = IrisStyle.fillQuiet
            return Qt.vector4d(ink.r, ink.g, ink.b, ink.a * root.menuRailStrength)
        }
'''),
    ], port_import=False)
    patch("field/IrisField.frag", [
        ("    vec4 tint;\n", '''    vec4 tint;
    vec4 menuRail; // sidebar bounds in field coordinates
    vec4 menuRailInk;
    float menuRailFeather;
'''),
        ('''    // Glass has a cut edge that catches the light from above''',
         '''    // The App Menu rail tints the same silhouette as the Dock and its frame.
    // The tint crosses the weld and tapers along the frame instead of ending on a rectangle.
    if (u.menuRailInk.a > 0.0 && coverage > 0.0) {
        vec2 outside = max(max(u.menuRail.xy - p, p - u.menuRail.zw), vec2(0.0));
        float feather = 1.0 - smoothstep(0.0, max(1.0, u.menuRailFeather), length(outside));
        float ink = u.menuRailInk.a * feather * coverage * u.qt_Opacity;
        colour = u.menuRailInk.rgb * ink + colour * (1.0 - ink);
        alpha = ink + alpha * (1.0 - ink);
    }
    // Glass has a cut edge that catches the light from above'''),
    ], port_import=False)

    # Keep the existing result presentation, prefixes and actions, but put only
    # their content inside the Dock: no Spotlight field, shadow or island origin.
    patch("palette/IrisPalette.qml", [
        ("""                                                            sourceComponent: SmartAppIcon {
                                                                icon: result.modelData?.iconName ?? "application-x-executable"
                                                                fallback: "application-x-executable"
                                                                iconSize: lead.size
                                                            }""", """                                                            sourceComponent: IrisAppMenuIcon {
                                                                desktopId: result.modelData?.id ?? ""
                                                                fallback: SmartAppIcon {
                                                                    icon: result.modelData?.iconName ?? "application-x-executable"
                                                                    fallback: "application-x-executable"
                                                                    iconSize: lead.size
                                                                }
                                                            }"""),
        ("    property var screen: null\n", '''    property var screen: null
    property bool embedded: false
    property bool hostActive: false
    property Item browseHost: null
'''),
        ("readonly property bool here: (root.screen?.name ?? \"\")", "readonly property bool here: root.embedded ? root.hostActive : (root.screen?.name ?? \"\")"),
        ("readonly property bool present: root.here &&", "readonly property bool present: root.embedded || root.here &&"),
        ("readonly property bool fromIsland: String", "readonly property bool fromIsland: !root.embedded && String"),
        ("readonly property var suggestions: {\n", "readonly property var suggestions: {\n        if (root.embedded) return []\n"),
        ("    onVisibleChanged: if (!visible) LauncherSearch.query = \"\"", '''    onVisibleChanged: if (!root.embedded && !visible) LauncherSearch.query = ""
    onHereChanged: if (root.embedded && root.here) { root.takeRequestedQuery(); root.focusInput() }'''),
        ("            if (!GlobalStates.searchOpen || !root.here) return", '''            if (root.embedded && !GlobalStates.searchOpen) LauncherSearch.query = ""
            if (!GlobalStates.searchOpen || !root.here) return'''),
        ("    function handleKey(event): void {\n", '''    function handleKey(event): void {
        if (root.embedded && LauncherSearch.query.length === 0) {
            root.browseHost?.handleBrowseKey(event)
            return
        }
'''),
        ("            else GlobalStates.searchOpen = false\n", "            else if (!root.browseHost?.back()) GlobalStates.searchOpen = false\n"),
        ("        enabled: root.armed\n", "        enabled: !root.embedded && root.armed\n"),
        ("sourceComponent: content.scene.length > 0 ? designSpotlight : spotlightComponent", "sourceComponent: !root.embedded && content.scene.length > 0 ? designSpotlight : spotlightComponent"),
        ("                visible: !root.fromIsland", "                visible: !root.embedded && !root.fromIsland"),
        ('''                open: root.here && GlobalStates.searchOpen
                settles: true''', '''                open: root.embedded || (root.here && GlobalStates.searchOpen)
                instant: root.embedded
                contentTravels: root.embedded
                settles: !root.embedded'''),
        ('''                chassisKey: "spotlight"''', '''                chassisKey: root.embedded ? "" : "spotlight"'''),
        ("                fieldBacked: true\n", '''                fieldBacked: !root.embedded
                glass: !root.embedded
                hazed: !root.embedded && surface.height >= 160 * stage.d
'''),
        ("                color: root.fromIsland ?", "                color: root.embedded ? \"transparent\" : root.fromIsland ?"),
        ("                light: root.fromIsland ?", "                light: root.embedded || root.fromIsland ?"),
        ("                width: Math.max(320,", "                width: root.embedded ? root.width : Math.max(320,"),
        ("                x: !root.fromIsland ?", "                x: root.embedded ? 0 : !root.fromIsland ?"),
        ("                y: !root.fromIsland ?", "                y: root.embedded ? 0 : !root.fromIsland ?"),
        ("                height: Math.min(body.implicitHeight,", "                height: root.embedded ? root.height : Math.min(body.implicitHeight,"),
        ("                onClosed: LauncherSearch.query = \"\"", "                onClosed: if (!root.embedded) LauncherSearch.query = \"\""),
        ("enabled: surface.settled\n", "enabled: !root.embedded && surface.settled\n"),
        ("                MouseArea { anchors.fill: parent }", "                MouseArea { anchors.fill: parent; enabled: !root.embedded || LauncherSearch.query.length > 0 }"),
        ("implicitHeight: headSkin.active ?", "implicitHeight: root.embedded ? Math.round(52 * stage.d) : headSkin.active ?"),
        ("                        id: head\n", "                        id: head\n                        Layout.alignment: Qt.AlignTop\n"),
        ("font.pixelSize: head.look?.inputSize ?? IrisStyle.typeTitleLarge", "font.pixelSize: root.embedded ? IrisStyle.typeBody : (head.look?.inputSize ?? IrisStyle.typeTitleLarge)"),
        ("visible: root.browsing && (root.suggestions.length > 0 || hints.visible)", "visible: !root.embedded && root.browsing && (root.suggestions.length > 0 || hints.visible)"),
        ("visible: !root.browsing\n", "visible: root.embedded ? LauncherSearch.query.length > 0 : !root.browsing\n"),
        ("visible: root.visibleResults.length === 0", "visible: root.settled === LauncherSearch.query && root.visibleResults.length === 0"),
    ])

    patch("services/deferred/LauncherSearch.qml", [
        ("            const entry = appEntries[i]\n", "            const entry = appEntries[i]\n            if (IrisAppMenuStore.isHidden(String(entry?.id ?? \"\"))) continue\n"),
    ], root=payload)

    # The search section still owns search preferences, not menu geometry.
    options = payload / "modules/iris/settings/IrisOptions.qml"
    old = options.read_text()
    retired = ("iris.palette.opens", "iris.palette.width", "iris.palette.showHints")
    options.write_text("".join(line for line in old.splitlines(keepends=True)
        if not any(f'path: "{key}"' in line for key in retired)))
