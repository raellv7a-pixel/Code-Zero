"""Adapt the pinned Style-X scene without modifying either upstream checkout."""


def apply(payload, patch):
    patch("bar/IrisBar.qml", [
        ('import qs.ryokuPort\n', 'import qs.ryokuPort\nimport qs.ryokuPort.notifications\n'),
        ('["media", "activity", "desktop", "shelf", "weather", "calendar", "vitals", "tray", "tools", "next", "prev"]',
         '["media", "notifications", "activity", "desktop", "shelf", "weather", "calendar", "vitals", "tray", "tools", "next", "prev"]'),
        ('["media", "activity", "desktop", "shelf", "weather", "calendar", "vitals", "tray", "tools"].includes(name)',
         '["media", "notifications", "activity", "desktop", "shelf", "weather", "calendar", "vitals", "tray", "tools"].includes(name)'),
        ('&& !(islandLoader.item?.morphing ?? false) && (banners.fieldShapes ?? []).length === 0',
         '&& !(islandLoader.item?.morphing ?? false) && banners.fieldShapes.length === 0 && !adaptive.contour'),
        ('WlrLayershell.keyboardFocus: barWindow.takesKeys ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None',
         '''WlrLayershell.keyboardFocus: barWindow.takesKeys || adaptive.replyActive
                    || (islandLoader.item?.notificationReplyActive ?? false)
                        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None'''),
        ('''                    Region {
                        x: banners.hitRect?.x ?? 0''', '''                    Region {
                        x: adaptive.hitRect?.x ?? 0
                        y: adaptive.hitRect?.y ?? 0
                        width: adaptive.hitRect?.width ?? 0
                        height: adaptive.hitRect?.height ?? 0
                    }
                    Region {
                        x: banners.hitRect?.x ?? 0'''),
        ('''                    const island = barWindow.islandTucked ? [] : (islandLoader.item?.fieldShapes ?? []).map(shape => {
                        if (!shape.satellite) return shape''', '''                    const contour = adaptive.contour
                    const island = barWindow.islandTucked ? [] : (islandLoader.item?.fieldShapes ?? []).map(shape => {
                        if (contour?.id === shape.id) return contour
                        if (!shape.satellite) return shape'''),
        ('const joined = island.concat(hung)',
         'const joined = adaptive.spanningStrip && contour ? island.concat(hung, contour) : island.concat(hung)'),
        ('''                IrisBanners {
                    id: banners''', '''                readonly property bool adaptiveSelected: Config.options?.iris?.notifications?.integrated ?? true
                readonly property bool noticeOutput: barWindow.screen?.name === (IrisWm.currentOutput || GlobalStates.focusedScreen?.name)
                readonly property bool noticeAnchorReady: !!islandLoader.item && !barWindow.islandTucked
                    && !barWindow.canvasSuppressed && !barWindow.fullscreenHere
                readonly property bool noticeBusy: barWindow.editHere || barWindow.carded || stage.cardPresent
                    || GlobalStates.wallpaperSelectorOpen || (controlCentreLoader.item?.present ?? false)
                    || (dockLoader.item?.applicationsPresent ?? false) || (galleryLoader.item?.present ?? false)
                    || (orbitLoader.item?.present ?? false)

                AdaptiveNotifications {
                    id: adaptive
                    anchors.fill: parent
                    z: 2
                    enabledHere: barWindow.noticeOutput && barWindow.adaptiveSelected && barWindow.noticeAnchorReady
                        && !barWindow.noticeBusy && (Config.options?.iris?.modules?.notificationPopup ?? true)
                    inHistory: (islandLoader.item?.visualExpanded ?? false) && islandLoader.item?.effectivePage === "notifications"
                    expanded: islandLoader.item?.visualExpanded ?? false
                    edge: windowLoader.loadedEdge
                    design: String(Config.options?.iris?.bar?.design ?? "halo")
                    islandShapes: enabledHere ? islandLoader.item?.fieldShapes ?? [] : []
                    islandGeometry: enabledHere ? islandLoader.item?.islandGeometry ?? null : null
                    indicatorOrigin: enabledHere ? islandLoader.item?.notificationOrigin ?? null : null
                }

                IrisBanners {
                    id: banners
                    allowed: barWindow.noticeOutput && !barWindow.noticeBusy && GlobalStates.barOpen
                        && root.islandAllowed(barWindow.screen) && !barWindow.canvasSuppressed
                        && (!barWindow.adaptiveSelected || !barWindow.noticeAnchorReady || !adaptive.fit)
                        && (Config.options?.iris?.modules?.notificationPopup ?? true)'''),
    ], port_import=False)
    patch("bar/IrisIsland.qml", [
        ('import qs.ryokuPort.media\n', 'import qs.ryokuPort.media\nimport qs.ryokuPort.notifications\n'),
        ('''                || requested === "controls" && !root.controlsAvailable) return root.openingPage''',
         '''                || requested === "controls" && !root.controlsAvailable
                || requested === "notifications" && !root.notificationCenterAvailable) return root.openingPage'''),
        ('''        { page: "media", label: "Media Center", glyph: "music_note", optional: true, enabled: IslandMediaState.enabled }''',
         '''        { page: "media", label: "Media Center", glyph: "music_note", optional: true, enabled: IslandMediaState.enabled },
        { page: "notifications", label: "Notification Center", glyph: "notifications", optional: true, enabled: root.notificationOptions.islandPage ?? true }'''),
        ('readonly property bool widgetNavVisible: root.destinations[root.destinationIndex].widgets === true',
         'readonly property bool widgetNavVisible: root.effectivePage !== "notifications" && root.destinations[root.destinationIndex].widgets === true'),
        ('''    readonly property bool mediaAtRest: IslandMediaState.enabled''', '''    readonly property var notificationOptions: Config.options?.iris?.notifications ?? ({})
    readonly property bool notificationCenterAvailable: (notificationOptions.islandPage ?? true) || (notificationOptions.indicator ?? true)
    readonly property bool notificationReplyActive: root.visualExpanded && root.effectivePage === "notifications" && root.notificationEditing
    property bool notificationEditing: false
    readonly property var notificationOrigin: {
        void (root.x + root.y + (root.parent?.x ?? 0) + (root.parent?.y ?? 0) + chassis.x + chassis.y)
        return notificationBadge.origin
    }
    readonly property real compactExtrasRoom: Math.max(0, root.availableWidth - Math.max(root.compactFloor,
        Math.min(root.compactCeiling, root.compactContentWidth + Math.round(29 * root.d * root.breathing))) - root.barPieceReserve)
    readonly property real mediaMinimum: root.vertical ? mediaBadge.implicitHeight : mediaBadge.lead + mediaBadge.badgeWidth + mediaBadge.gap
    readonly property bool notificationAtRest: (notificationOptions.indicator ?? true) && Notifications.islandPending.length > 0
        && !root.compactSizeClass && root.compactExtrasRoom >= notificationBadge.reserve
            + (IslandMediaState.enabled && IslandMediaState.engaged && root.compactExtrasRoom >= root.mediaMinimum ? root.mediaMinimum : 0)
    readonly property real notificationSlot: notificationInset.value
    IrisSpring {
        id: notificationInset
        surface: "island"; intent: "move"; minimum: 0; epsilon: 0.5
        to: root.notificationAtRest ? notificationBadge.reserve : 0
    }
    readonly property real compactExtras: root.mediaSlot + root.notificationSlot
    readonly property bool mediaAtRest: IslandMediaState.enabled'''),
        ('''        && root.mediaRoom >= (root.vertical ? mediaBadge.implicitHeight : mediaBadge.lead + mediaBadge.badgeWidth + mediaBadge.gap)
    readonly property real mediaRoom: Math.max(0, root.availableWidth - Math.max(root.compactFloor,
        Math.min(root.compactCeiling, root.compactContentWidth + Math.round(29 * root.d * root.breathing)))
        - root.barPieceReserve)''', '''        && root.mediaRoom >= root.mediaMinimum
    // The bell and the playback mark receive slots first. The lyric uses only residue.
    readonly property real mediaRoom: Math.max(0, root.compactExtrasRoom - (root.notificationAtRest ? notificationBadge.reserve : 0))'''),
        ('|| root.mediaSlot > 0.5', '|| root.compactExtras > 0.5'),
        ('))) + root.mediaSlot)', '))) + root.compactExtras)'),
        (' + root.barPieceReserve + root.mediaSlot))', ' + root.barPieceReserve + root.compactExtras))'),
        ('''                    + root.mediaSlot
                width: Math.max(0, compactRow.laidWidth - compactRow.leadMargin - 15 * root.d - root.barPieceReserve - 2 * compactRow.wing - root.mediaSlot)''',
         '''                    + root.compactExtras
                width: Math.max(0, compactRow.laidWidth - compactRow.leadMargin - 15 * root.d - root.barPieceReserve - 2 * compactRow.wing - root.compactExtras)'''),
        ('''                    + root.mediaSlot
                readonly property real boxWidth: Math.max(0, designFace.laidWidth - root.barPieceReserve - root.mediaSlot)''',
         '''                    + root.compactExtras
                readonly property real boxWidth: Math.max(0, designFace.laidWidth - root.barPieceReserve - root.compactExtras)'''),
        ('''            IslandMediaBadge {
                id: mediaBadge''', '''            IslandNotificationBadge {
                id: notificationBadge
                vertical: root.vertical
                grouped: IrisStyle.cluster
                scene: root.QsWindow.window?.contentItem ?? root
                presented: root.visible && root.notificationAtRest && !root.visualExpanded && root.heartShown
                    && root.heartUncovered > 0.1 && !IrisState.edit
                opacity: (presented ? 1 : 0) * root.heartUncovered
                visible: opacity > 0 && root.notificationSlot > 0.5
                z: 2
                width: root.vertical ? parent.width : root.notificationSlot
                height: root.vertical ? root.notificationSlot : root.compactHeight
                x: root.vertical ? 0 : (root.zoned ? barZones.heartAlong : Math.max(0, (parent.width - chassis.restW) / 2))
                    + (root.piecesAtStart ? root.barPieceReserve : 0)
                y: root.vertical ? (root.zoned ? barZones.heartAlong : root.piecesAtStart ? root.barPieceReserve : 0)
                    : Math.round((parent.height - height) / 2) + designFace.swellShift
                onActivated: if (presented) root.openPage("notifications", true, notificationBadge)
                Behavior on opacity { NumberAnimation { duration: IrisStyle.duration(160); easing.type: IrisStyle.feedbackEasing } }
            }

            IslandMediaBadge {
                id: mediaBadge'''),
        ('''                    + (root.piecesAtStart ? root.barPieceReserve : 0)
                y: root.vertical ? (root.piecesAtStart ? root.barPieceReserve : 0)
                    : Math.round((parent.height - height) / 2) + designFace.swellShift
                onActivated: if (presented && !IrisState.edit) root.openPage("media", true, null)''',
         '''                    + (root.piecesAtStart ? root.barPieceReserve : 0) + root.notificationSlot
                y: root.vertical ? (root.zoned ? barZones.heartAlong : root.piecesAtStart ? root.barPieceReserve : 0) + root.notificationSlot
                    : Math.round((parent.height - height) / 2) + designFace.swellShift
                onActivated: if (presented && !IrisState.edit) root.openPage("media", true, null)'''),
        (''') - root.mediaSlot)
                y: (root.zoned ? Math.round(barZones.heartAlong) : root.piecesAtStart ? root.barPieceReserve : 0) + root.mediaSlot''',
         ''') - root.compactExtras)
                y: (root.zoned ? Math.round(barZones.heartAlong) : root.piecesAtStart ? root.barPieceReserve : 0) + root.compactExtras'''),
        ('''                        if (mediaBadge.presented && root.hitMark(mediaBadge, mouse.x, mouse.y)) {''',
         '''                        if (notificationBadge.presented && root.hitMark(notificationBadge, mouse.x, mouse.y)) {
                            notificationBadge.activated()
                            return
                        }
                        if (mediaBadge.presented && root.hitMark(mediaBadge, mouse.x, mouse.y)) {'''),
        ('''            if ((Notifications.popupList?.length ?? 0) > 0 && !root.pinned) root.expanded = false''',
         '''            if (!(root.notificationOptions.integrated ?? true) && Notifications.popupList.length > 0 && !root.pinned) root.expanded = false'''),
        ('''                : root.effectivePage === "media" && IslandMediaState.enabled ? Math.max(680, root.pageWidth)''',
         '''                : root.effectivePage === "notifications" ? Math.max(560, root.pageWidth)
                : root.effectivePage === "media" && IslandMediaState.enabled ? Math.max(680, root.pageWidth)'''),
        ('''                        : root.effectivePage === "media" ? mediaPage.implicitHeight''',
         '''                        : root.effectivePage === "media" ? mediaPage.implicitHeight
                        : root.effectivePage === "notifications" ? notificationPage.implicitHeight'''),
        ('''                    Page {
                        id: mediaPage''', '''                    Page {
                        id: notificationPage
                        name: "notifications"
                        Loader {
                            active: notificationPage.resident && root.notificationCenterAvailable
                            Layout.fillWidth: true
                            Layout.preferredHeight: item?.implicitHeight ?? 0
                            sourceComponent: NotificationCenter {
                                availableHeight: Math.max(0, (root.targetScreen?.height ?? 720)
                                    - IrisFrame.safeInset("top", root.targetScreen?.name ?? "")
                                    - IrisFrame.safeInset("bottom", root.targetScreen?.name ?? "") - 3 * root.padding - root.compactHeight)
                                plateRadius: IrisStyle.concentric(chassis.openRadius, root.padding, IrisStyle.radiusRow)
                                pageActive: notificationPage.current && root.visualExpanded
                                onReplyActiveChanged: root.notificationEditing = replyActive
                                Component.onDestruction: root.notificationEditing = false
                            }
                        }
                    }

                    Page {
                        id: mediaPage'''),
    ], port_import=False)

    panel = "ShellIrisPanelsImpl.qml"
    text = (payload / "modules/iris" / panel).read_text()
    prefix = "        extraCondition: (Config.options?.iris?.modules?.notificationPopup ?? true)\n"
    suffix = "        component: IrisNotificationPopup {}\n"
    if text.count(prefix) != 1 or text.count(suffix) != 1:
        raise SystemExit(f"{panel}: expected unique notification popup condition")
    start = text.index(prefix)
    condition = text[start:text.index(suffix, start + len(prefix))]
    if not all(line.startswith("            ") for line in condition.splitlines()[1:]):
        raise SystemExit(f"{panel}: unexpected property inside notification popup condition")
    patch(panel, [
        (condition, '''        extraCondition: {
            if (!(Config.options?.iris?.modules?.notificationPopup ?? true)) return false
            const output = IrisWm.currentOutput || (GlobalStates.focusedScreen?.name ?? "")
            if (IrisWm.hasFullscreenOnOutput(output) && !IrisWm.inOverview)
                return Config.options?.iris?.notifications?.fullscreen ?? true
            const outputs = Config.options?.iris?.bar?.screenList ?? []
            return !(Config.options?.enabledPanels ?? []).includes("irisBar") || !GlobalStates.barOpen
                || !RyokuUi.Tokens.barEnabledFor(output)
                || outputs.length > 0 && Quickshell.screens.some(screen => outputs.includes(screen.name)) && !outputs.includes(output)
        }
'''),
    ], port_import=False)
    preview_only = (
        'readonly property var notification: banner.modelData',
        '''readonly property var notification: {
                const n = banner.modelData
                if (!n || (root.options?.preview ?? true)) return n
                return { notificationId: n.notificationId, appName: n.appName, appIcon: n.appIcon,
                    summary: Translation.tr("New notification"), time: n.time, urgency: n.urgency }
            }''',
    )
    acknowledge_tap = (
        'function activate(notification): void {',
        '''function activate(notification): void {
        if (!notification) return
        Notifications.markIslandSeen(notification.notificationId)''',
    )
    patch("notificationPopup/IrisBanners.qml", [
        ('property var screenData: null', 'property var screenData: null\n    property bool allowed: true'),
        ('root.screenName === (GlobalStates.focusedScreen?.name ?? "") && !root.fullscreenHere',
         'root.allowed && !root.fullscreenHere'),
        ('readonly property var popups: (Notifications.popupList ?? []).slice(-3).reverse()',
         'readonly property var popups: root.allowed && !Notifications.popupInhibited ? Notifications.popupList.slice(-3).reverse() : []'),
        preview_only,
        acknowledge_tap,
        ('onHoveredChanged: if (banner.hovered) Notifications.cancelTimeout(banner.notification.notificationId)',
         'onHoveredChanged: if (banner.bodyKey) Notifications.setIslandPopupPaused(Number(banner.bodyKey), banner.hovered)'),
        ('Component.onDestruction: if (banner.bodyKey) root.publish(banner.bodyKey, null)',
         '''Component.onDestruction: if (banner.bodyKey) {
                Notifications.setIslandPopupPaused(Number(banner.bodyKey), false)
                root.publish(banner.bodyKey, null)
            }'''),
    ], port_import=False)
    patch("notificationPopup/IrisNotificationPopup.qml", [
        preview_only,
        acknowledge_tap,
        (
            'onHoveredChanged: if (banner.hovered || banner.replying) Notifications.cancelTimeout(banner.notification.notificationId)',
            '''readonly property bool holdPopup: banner.hovered || banner.replying
            onHoldPopupChanged: if (banner.blurKey) Notifications.setIslandPopupPaused(Number(banner.blurKey), banner.holdPopup)'''),
        ('                                Notifications.cancelTimeout(banner.notification.notificationId)\n', ''),
        ('Component.onDestruction: {\n                root.publishBlur(banner.blurKey, null)',
         '''Component.onDestruction: {
                if (banner.blurKey) Notifications.setIslandPopupPaused(Number(banner.blurKey), false)
                root.publishBlur(banner.blurKey, null)'''),
    ], port_import=False)
    patch("stage/IrisCardContent.qml", [
        ('''        SectionCard { kind: "notifications" }''', '''        SectionCard {
            id: notificationHistory
            kind: "notifications"
            Component.onCompleted: Notifications.setIslandHistoryVisible(notificationHistory, root.contentActive)
            Component.onDestruction: Notifications.setIslandHistoryVisible(notificationHistory, false)
            Connections {
                target: root
                function onContentActiveChanged(): void {
                    Notifications.setIslandHistoryVisible(notificationHistory, root.contentActive)
                }
            }
        }'''),
    ], port_import=False)
    patch("bar/island/designs/glyph/Face.qml", [
        ('root.options.notifications === false ? 0 : Notifications.unread',
         '''root.options.notifications === false || !(Config.options?.iris?.notifications?.arrivalGlow ?? true) ? 0
        : (Config.options?.iris?.notifications?.integrated ?? true) ? Notifications.islandPending.length : Notifications.unread'''),
    ], port_import=False)

    # One width, duration and fullscreen policy for both integrated and legacy
    # banners. The standalone card uses its existing saved bubble switch/place.
    patch("IrisConfigSchema.qml", [
        ('''    property JsonObject notifications: JsonObject {
        property int width: 380''', '''    property JsonObject notifications: JsonObject {
        property bool integrated: true
        property bool islandPage: true
        property bool indicator: true
        property bool cycleIcons: true
        property int cycleInterval: 3200
        property bool arrivalGlow: true
        property bool preview: true
        property bool counter: true
        property int width: 380'''),
    ], port_import=False)
    patch("settings/IrisOptions.qml", [
        ('''        { section: "notifications", group: "Banners", label: "Notification banners",''', '''        { section: "notifications", group: "Adaptive Notifications", label: "Notifications integrated with the Island", description: "Grow a preview from the Island instead of showing a floating banner.", path: "iris.notifications.integrated", kind: "switch", fallback: true, visibleWhen: "iris.modules.notificationPopup" },
        { section: "notifications", group: "Adaptive Notifications", label: "Notification Center in side navigation", path: "iris.notifications.islandPage", kind: "switch", fallback: true },
        { section: "notifications", group: "Adaptive Notifications", label: "Independent notification bubble", path: "iris.bubbles.extras.notifications.enable", kind: "switch", fallback: false },
        { section: "notifications", group: "Adaptive Notifications", label: "Pending notifications indicator", path: "iris.notifications.indicator", kind: "switch", fallback: true },
        { section: "notifications", group: "Adaptive Notifications", label: "Cycle application icons", path: "iris.notifications.cycleIcons", kind: "switch", fallback: true, visibleWhen: "iris.notifications.indicator" },
        { section: "notifications", group: "Adaptive Notifications", label: "Icon change interval", path: "iris.notifications.cycleInterval", kind: "range", fallback: 3200, min: 1200, max: 10000, step: 200, scale: 0.001, unit: " s", visibleWhen: "iris.notifications.cycleIcons", showIf: () => Config.options?.iris?.notifications?.indicator ?? true },
        { section: "notifications", group: "Adaptive Notifications", label: "Show pending count", path: "iris.notifications.counter", kind: "switch", fallback: true, visibleWhen: "iris.notifications.indicator" },
        { section: "notifications", group: "Adaptive Notifications", label: "Light on arrival", path: "iris.notifications.arrivalGlow", kind: "switch", fallback: true },
        { section: "notifications", group: "Banners", label: "Show message previews", description: "When off, banners show the origin but hide the title, message, image and action labels.", path: "iris.notifications.preview", kind: "switch", fallback: true, visibleWhen: "iris.modules.notificationPopup" },
        { section: "notifications", group: "Banners", label: "Notification banners",'''),
        ('''"At a glance": "visibility", "At rest": "schedule", "Badges": "notifications_unread", "Banners": "notifications",''',
         '''"At a glance": "visibility", "At rest": "schedule", "Badges": "notifications_unread", "Banners": "notifications", "Adaptive Notifications": "notifications_active",'''),
    ], port_import=False)
