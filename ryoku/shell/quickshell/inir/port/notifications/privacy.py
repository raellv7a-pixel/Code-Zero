"""Keep private notifications in storage, not in Style-X presentation models."""


def apply(payload, patch):
    patch("IrisConfigSchema.qml", [
        ('        property bool integrated: true\n', '''        property bool integrated: true
        property bool streamerManual: false
        property bool streamerAuto: false
        property list<var> streamerApps: []
'''),
    ], port_import=False)

    patch("services/Notifications.qml", [
        ('        property bool popup: false\n', '''        property bool popup: false
        property bool legacyUnread: false
        readonly property string streamerKey: IrisStreamer.keyFor(wrapper)
        readonly property bool streamerPrivate: IrisStreamer.privateKey(streamerKey)
        onStreamerPrivateChanged: {
            if (!wrapper.streamerPrivate) return
            wrapper.legacyUnread = false
            root._cancelPopupTimer(wrapper)
            wrapper.popup = false
            if (!root._history.includes(wrapper)) return
            root.markIslandSeen(wrapper.notificationId)
            if (wrapper.isTransient) root._dropUnshownTransient(wrapper)
            root.triggerListChange()
        }
'''),
        ('''    property int _manualUnreadCounter: 0
    readonly property int unread: (Config.options?.notifications?.useLegacyCounter ?? false)
                                    ? _manualUnreadCounter
                                    : popupList.length''', '''    readonly property int unread: (Config.options?.notifications?.useLegacyCounter ?? false)
                                    ? root.list.filter(notif => notif.legacyUnread).length
                                    : popupList.length'''),
        ('    property list<QtObject> list: []', '''    property list<QtObject> _history: []
    readonly property var list: root._history.filter(notif => !IrisStreamer.privateKey(notif.streamerKey))'''),
        ('''    readonly property var islandPending: root._islandPending''', '''    readonly property var islandPending: root._islandPending.filter(notif => !IrisStreamer.privateKey(notif.streamerKey))
    Connections {
        target: IrisStreamer
        function onActiveChanged(): void { root._prunePrivatePending() }
        function onAppKeysChanged(): void { root._prunePrivatePending() }
    }
    function _prunePrivatePending(): void {
        root._retainIslandPending(notif => !IrisStreamer.privateKey(notif.streamerKey))
        root.triggerListChange()
    }'''),
        ('                const job = LiveActivities.follow(notification, newNotifObject.notificationId)\n', ''),
        ('for (const old of root.list.filter(n => n.notification && n.notification !== notification',
         'for (const old of root._history.filter(n => n.notification && n.notification !== notification'),
        ('            if (notif?.isTransient && !notif.popup && root.list.includes(notif))',
         '            if (notif?.isTransient && !notif.popup && root._history.includes(notif))'),
        ('        if (!root.list.includes(notif)) return',
         '        if (!root._history.includes(notif)) return'),
        ('                root.list = [...root.list, newNotifObject];', '''                root._history = [...root._history, newNotifObject];
                if (newNotifObject.streamerPrivate) {
                    if (newNotifObject.isTransient) root._dropUnshownTransient(newNotifObject);
                    notifFileView.setText(stringifyList(root._history));
                    return;
                }
                const job = LiveActivities.follow(notification, newNotifObject.notificationId)'''),
        ('                        root._manualUnreadCounter++;', '                        newNotifObject.legacyUnread = true;'),
        ('            root._manualUnreadCounter = 0;', '            for (const notif of root.list) notif.legacyUnread = false;'),
        ('''        const index = root.list.findIndex((notif) => notif.notificationId === id);
        if (index !== -1) {
            const notif = root.list[index];''', '''        const index = root._history.findIndex((notif) => notif.notificationId === id);
        if (index !== -1) {
            const notif = root._history[index];'''),
        ('    root.list.splice(index, 1);', '    root._history = root._history.filter(item => item !== notif);'),
        ('        root.list = root.list.filter(notif => notif.appName !== appName)',
         '        root._history = root._history.filter(notif => !doomed.includes(notif))'),
        ('root._retainIslandPending(notif => notif.appName !== appName)',
         'root._retainIslandPending(notif => !doomed.includes(notif))'),
        ('        root.list = [...back, ...root.list].sort((a, b) => a.time - b.time)',
         '        root._history = [...back, ...root._history].sort((a, b) => a.time - b.time)'),
        ('''        root.lastCleared = root.list.filter(notif => !notif.isTransient).map(notif => notifToJSON(notif))
        // Cancel and destroy all active timers before clearing the list
        for (const notif of root.list) {
            root._cancelPopupTimer(notif);
            notif.destroy();
        }
        root.list = []
        triggerListChange()
        notifFileView.setText(stringifyList(root.list));
        (root.notifServer?.trackedNotifications.values ?? []).forEach((notif) => {
            notif.dismiss()
        })''', '''        const visible = root.list;
        root._lastCleared = visible.filter(notif => !notif.isTransient).map(notif => notifToJSON(notif));
        const kept = root._history.filter(notif => IrisStreamer.privateKey(notif.streamerKey));
        const hidden = new Set(kept.map(notif => notif.notificationId));
        for (const notif of visible) {
            root._cancelPopupTimer(notif);
            notif.destroy();
        }
        root._history = kept;
        triggerListChange();
        notifFileView.setText(stringifyList(root._history));
        for (const notif of (root.notifServer?.trackedNotifications.values ?? [])) {
            if (!hidden.has(notif.id + root.idOffset)) notif.dismiss();
        }'''),
        ('    property var lastCleared: []', '''    property var _lastCleared: []
    readonly property var lastCleared: root._lastCleared.filter(notif => !IrisStreamer.privateKey(IrisStreamer.keyFor(notif)))'''),
        ('        root.lastCleared = []', '        root._lastCleared = root._lastCleared.filter(n => !root.lastCleared.includes(n))'),
        ('        if (!notif?.hasInlineReply) return false',
         '        if (!notif?.hasInlineReply || IrisStreamer.privateKey(IrisStreamer.keyFor(notif))) return false'),
        ('            const action = notifServerNotif?.actions?.find',
         '            if (IrisStreamer.privateKey(IrisStreamer.keyFor(notifServerNotif))) return;\n            const action = notifServerNotif?.actions?.find'),
        ('            root.list = JSON.parse(fileContents)', '            root._history = JSON.parse(fileContents)'),
        ('            root.list.forEach((notif) => {\n                maxId', '            root._history.forEach((notif) => {\n                maxId'),
        ('                root.list = []\n                // later: stock Quickshell',
         '                root._history = []\n                // later: stock Quickshell'),
    ], root=payload)
    # All persistence reads the backing list, including on private receipt,
    # replacement, expiration and clear. Display readers only see `list`.
    service = payload / "services/Notifications.qml"
    source = service.read_text()
    service.write_text(source.replace("stringifyList(root.list)", "stringifyList(root._history)"))

    patch("services/LiveActivities.qml", [
        ('import Quickshell\n', 'import Quickshell\nimport qs.ryokuPort\n'),
        ('    property var list: []', '''    property var _list: []
    readonly property var list: root._list.filter(activity => !activity.streamerKey || !IrisStreamer.privateKey(activity.streamerKey))'''),
        ('return root.list.find(activity', 'return root._list.find(activity'),
        ('root.list = root.list.filter(activity => activity.id !== key)', 'root._list = root._list.filter(activity => activity.id !== key)'),
        ('root.list = root.list.filter(activity => activity.id !== id)', 'root._list = root._list.filter(activity => activity.id !== id)'),
        ('function clear(): void { root.list = [] }', 'function clear(): void { root._list = [] }'),
        ('        root.finished(done)', '        if (!done.streamerKey || !IrisStreamer.privateKey(done.streamerKey)) root.finished(done)'),
        ('        const run = root.isRun(notification)', '''        const streamerKey = IrisStreamer.keyFor(notification)
        if (IrisStreamer.privateKey(streamerKey)) {
            root.dismiss(key)
            return
        }
        const run = root.isRun(notification)'''),
        ('            notificationId: wrapperId, glyph:', '            streamerKey, notificationId: wrapperId, glyph:'),
        ('            root.list = root.list.filter(activity => !activity.ended || activity.updated > cutoff)',
         '            root._list = root._list.filter(activity => !activity.ended || activity.updated > cutoff)'),
        ('if (root.list.some(activity => activity.ended))', 'if (root._list.some(activity => activity.ended))'),
        ('running: root.list.length > 0', 'running: root._list.length > 0'),
        ('            root.list = root.list.filter(activity => activity.updated > cutoff)',
         '            root._list = root._list.filter(activity => activity.updated > cutoff)'),
    ], root=payload, port_import=False)

    # Native fallback banners retain leaving delegates for their exit animation.
    # Invalidate the surface immediately for privacy; leave normal exits alone.
    for view in ("IrisBanners", "IrisNotificationPopup"):
        imports = [] if view == "IrisBanners" else [
            ('import qs.services\n', 'import qs.services\nimport qs.ryokuPort\n'),
        ]
        patch(f"notificationPopup/{view}.qml", [
            *imports,
            ('            id: banner\n            required property var modelData', '''            id: banner
            required property var modelData
            property string lastStreamerKey: ""
            readonly property string streamerKey: banner.modelData?.streamerKey ?? ""
            onStreamerKeyChanged: if (streamerKey) lastStreamerKey = streamerKey
            readonly property bool hiddenByStreamer: IrisStreamer.privateKey(banner.streamerKey || banner.lastStreamerKey)
            visible: !banner.hiddenByStreamer
            enabled: !banner.hiddenByStreamer'''),
            ('            width: popupColumn.width\n            height: plate.height\n',
             '            width: popupColumn.width\n            height: banner.hiddenByStreamer ? 0 : plate.height\n'),
        ], port_import=False)
    patch("notificationPopup/IrisBanners.qml", [
        ('if (banner.bloom <= 0.01 || banner.fade <= 0.01)',
         'if (banner.hiddenByStreamer || banner.bloom <= 0.01 || banner.fade <= 0.01)'),
    ], port_import=False)
    patch("notificationPopup/IrisNotificationPopup.qml", [
        ('if (!root.visible || !IrisStyle.glassCompositor || plate.opacity < 0.999)',
         'if (banner.hiddenByStreamer || !root.visible || !IrisStyle.glassCompositor || plate.opacity < 0.999)'),
        ('            readonly property string avatar: String(banner.notification?.image ?? "")',
         '''            onHiddenByStreamerChanged: if (hiddenByStreamer && banner.replying) {
                replyInput.text = ""
                root.replyingTo = ""
            }
            readonly property string avatar: String(banner.notification?.image ?? "")'''),
    ], port_import=False)

    patch("components/IrisSystemList.qml", [
        ('import qs.services\n', 'import qs.services\nimport qs.ryokuPort\n'),
        ('        onToggled: focus.mainAction()\n    }', '''        onToggled: focus.mainAction()
    }
    IrisControlRow {
        plateRadius: root.rowRadius
        glyph: "shield"
        label: Translation.tr("Streamer Mode")
        detail: IrisStreamer.automatic && IrisStreamer.sharing ? Translation.tr("Screen sharing detected")
            : Translation.tr("Hide notifications from selected apps")
        on: IrisStreamer.manual
        available: Config.ready
        tint: IrisStyle.identity.indigo
        onToggled: IrisStreamer.setManual(!IrisStreamer.manual)
    }'''),
    ], port_import=False)

    patch("control/IrisControlOptions.qml", [
        ('        { id: "gameMode",', '''        { id: "streamer", label: "Streamer Mode", glyph: "shield", category: "system", description: "Hide notifications from selected apps", kind: "toggle", shapes: ["1x1", "2x1"] },
        { id: "gameMode",'''),
        ('        focus: "indigo",', '        focus: "indigo", streamer: "indigo",'),
    ], port_import=False)
    patch("control/IrisControlGrid.qml", [
        ('import qs.services\n', 'import qs.services\nimport qs.ryokuPort\n'),
        ('                : ctl.moduleId === "focus" ? focusModel', '''                : ctl.moduleId === "streamer" ? streamerModel
                : ctl.moduleId === "focus" ? focusModel'''),
        ('    Component { id: focusModel; NotificationToggle {} }', '''    Component {
        id: streamerModel
        QuickToggleModel {
            name: Translation.tr("Streamer Mode")
            icon: "shield"
            available: Config.ready
            toggled: IrisStreamer.active
            statusText: IrisStreamer.automatic && IrisStreamer.sharing ? Translation.tr("Screen sharing detected")
                : toggled ? Translation.tr("On") : Translation.tr("Off")
            mainAction: () => IrisStreamer.setManual(!IrisStreamer.manual)
        }
    }
    Component { id: focusModel; NotificationToggle {} }'''),
    ], port_import=False)

    patch("bar/IrisIsland.qml", [
        ('            Rectangle {\n                id: quietMark', '''            Glyph {
                x: designFace.boxX + designFace.boxWidth - width - Math.round(5 * root.d)
                y: Math.max(0, Math.round((parent.height - root.compactHeight) / 2))
                z: 7
                width: Math.round(12 * root.d)
                height: width
                visible: IrisStreamer.active && !root.visualExpanded && root.heartShown && root.heartUncovered > 0
                text: "shield"
                iconSize: width
                color: IrisStyle.text
                Accessible.name: Translation.tr("Streamer Mode is on.")
            }
            Rectangle {
                id: quietMark'''),
        ('    readonly property Item destinationHitItem:', '''    Glyph {
        x: Math.max(0, extension.x) + Math.round(6 * root.d)
        y: Math.max(0, extension.y) + Math.round(5 * root.d)
        z: 3
        width: Math.round(12 * root.d)
        height: width
        visible: IrisStreamer.active && root.visualExpanded && details.opacity > 0.9
        text: "shield"
        iconSize: width
        color: IrisStyle.text
        Accessible.name: Translation.tr("Streamer Mode is on.")
    }

    readonly property Item destinationHitItem:'''),
        ('    function showDone(activity): void {', '''    readonly property bool privateActivityEvent: !!root.event.streamerKey && IrisStreamer.privateKey(root.event.streamerKey)
    onPrivateActivityEventChanged: if (privateActivityEvent) {
        eventTimer.stop()
        root.event = { icon: "", tint: IrisStyle.text, title: "", detail: "", kind: "", value: -1, failed: false, image: "" }
    }
    function showDone(activity): void {'''),
        ('title: String(activity?.title ?? ""), kind: "done", failed:',
         'title: String(activity?.title ?? ""), kind: "done", streamerKey: activity?.streamerKey ?? "", failed:'),
    ], port_import=False)
