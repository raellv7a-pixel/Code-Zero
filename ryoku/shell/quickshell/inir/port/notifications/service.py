"""Apply the Style-X Island lifecycle to the pinned iNiR notification service."""


def apply(payload, patch):
    patch(
        "services/Notifications.qml",
        [
            (
                "        property Timer timer\n",
                """        property Timer timer
        property double _popupDeadline: 0
        property int _popupRemaining: 0
        property bool _liveJobOnly: false

        onIsTransientChanged: {
            if (wrapper.isTransient) root._becameTransient(wrapper)
        }
""",
            ),
            (
                """    component NotifTimer: Timer {
        required property int notificationId
        interval: 7000
        running: true
        onTriggered: () => {
            const index = root.list.findIndex((notif) => notif.notificationId === notificationId);
            if (index === -1) {
                console.warn("[Notifications] Timer triggered for non-existent notification ID: " + notificationId);
                destroy()
                return
            }
            const notifObject = root.list[index];
            root._log("[Notifications] Timer triggered for ID: " + notificationId + ", transient: " + notifObject.isTransient);
            if (notifObject.isTransient) root.discardNotification(notificationId);
            else root.timeoutNotification(notificationId);
            destroy()
        }
    }
""",
                """    component NotifTimer: Timer {
        id: popupTimer
        required property int notificationId
        interval: 7000
        onTriggered: {
            const notif = root.list.find(n => n.timer === popupTimer)
            if (!notif) {
                destroy()
                return
            }
            root._log("[Notifications] Timer triggered for ID: " + notificationId + ", transient: " + notif.isTransient);
            if (notif.isTransient) root.discardNotification(notificationId)
            else root.timeoutNotification(notificationId)
        }
    }
""",
            ),
            (
                "    property var popupList: []\n",
                """    property var popupList: []

    // Ingress order, oldest first. A popup timing out is not a read; the
    // wrappers stay pending until acknowledged or removed from the live list.
    property var _islandPending: []
    readonly property var islandPending: root._islandPending

    function _retainIslandPending(keep): void {
        const next = root._islandPending.filter(keep)
        if (next.length !== root._islandPending.length) root._islandPending = next
    }

    function markIslandSeen(id): void {
        if (root._islandPending.length === 0) return
        if (id === undefined) root._islandPending = []
        else root._retainIslandPending(notif => notif.notificationId !== id)
    }
""",
            ),
            (
                "        notificationSurfaceOpen || notificationPolicyActive\n",
                """        notificationSurfaceOpen || notificationPolicyActive || root._islandHistoryViews.length > 0
    property var _islandHistoryViews: []

    function setIslandHistoryVisible(view: Item, showing: bool): void {
        const views = root._islandHistoryViews
        if (views.includes(view) === showing) return
        root._islandHistoryViews = showing ? [...views, view] : views.filter(item => item !== view)
        if (showing && views.length === 0) {
            root.markIslandSeen()
            root.timeoutAll()
        }
    }
""",
            ),
            (
                "            list.map((notif) => notifToJSON(notif)).filter(json => json !== null),",
                "            list.map(notif => notif?.isTransient ? null : notifToJSON(notif)).filter(json => json !== null),",
            ),
            (
                """    function markReadForApp(identifiers) {
        const keys = (identifiers ?? []).map(root._normalizeAppKey).filter(k => k.length > 0)
        if (keys.length === 0) return
        let changed = false
        root.list.forEach((notif) => {
            if (notif.popup && keys.indexOf(root._normalizeAppKey(notif.appName)) !== -1) {
                cancelTimeout(notif.notificationId)
                notif.popup = false
                changed = true
            }
        })
        if (changed) triggerListChange()
    }
""",
                """    function markReadForApp(identifiers) {
        const keys = (identifiers ?? []).map(root._normalizeAppKey).filter(k => k.length > 0)
        if (keys.length === 0) return
        root._retainIslandPending(notif => !keys.includes(root._normalizeAppKey(notif.appName))
            && !keys.includes(root.appKey(notif)))
        // Keep the legacy popup/dock match separate from Island app identity.
        const popups = root.list.filter(notif => notif.popup && keys.includes(root._normalizeAppKey(notif.appName)))
        for (const notif of popups) root._retirePopup(notif)
        if (popups.length > 0) triggerListChange()
    }
""",
            ),
            (
                """                if (job && Plugins.flag(Plugins.active, "liveJobs")) {
                    notifFileView.setText(stringifyList(root.list));
                    return
                }

                if (root._notificationQuiet(notification)) {
""",
                """                if (job && Plugins.flag(Plugins.active, "liveJobs")) {
                    newNotifObject._liveJobOnly = true;
                    notifFileView.setText(stringifyList(root.list));
                    return
                }

                const deliveredQuietly = root._notificationQuiet(notification);
                if (newNotifObject.isTransient && (deliveredQuietly || root.popupInhibited))
                    root._dropUnshownTransient(newNotifObject);
                if (deliveredQuietly) {
""",
            ),
            (
                """                    const timeout = _timeoutForNotification(notification);
                    if (timeout !== 0) {
                        newNotifObject.timer = notifTimerComponent.createObject(root, {
                            "notificationId": newNotifObject.notificationId,
                            "interval": timeout,
                        });
                    }
""",
                """                    root._startPopupTimer(newNotifObject, _timeoutForNotification(notification));
""",
            ),
            (
                "                root.notify(newNotifObject);\n",
                """                if (!newNotifObject.isTransient && !root.popupInhibited)
                    root._islandPending = [...root._islandPending, newNotifObject];
                root.notify(newNotifObject);
""",
            ),
            (
                "    function markAllRead() {\n",
                "    function markAllRead() {\n        root.markIslandSeen();\n",
            ),
            (
                """            root.list.forEach((notif) => {
                if (notif.popup) {
                    notif.popup = false;
                }
            });
""",
                """            for (const notif of root.list.filter(n => n.popup)) root._retirePopup(notif);
""",
            ),
            (
                "        root._discardingIds.add(id);\n\n",
                "        root._discardingIds.add(id);\n        root.markIslandSeen(id);\n\n",
            ),
            (
                """            // Cancel and destroy the timer to prevent orphaned timer fires
            if (notif.timer) {
                notif.timer.stop();
                notif.timer.destroy();
                notif.timer = null;
            }
""",
                """            root._cancelPopupTimer(notif);
""",
            ),
            (
                """        for (const notif of doomed) {
            if (notif.timer) {
                notif.timer.stop();
                notif.timer.destroy();
                notif.timer = null;
            }
        }
""",
                """        root._retainIslandPending(notif => notif.appName !== appName)
        for (const notif of doomed) root._cancelPopupTimer(notif)
""",
            ),
            (
                """        root.lastCleared = root.list.map(notif => notifToJSON(notif)).filter(json => json !== null)
        // Cancel and destroy all active timers before clearing the list
        for (const notif of root.list) {
            if (notif.timer) {
                notif.timer.stop();
                notif.timer.destroy();
                notif.timer = null;
            }
            notif.destroy();
        }
""",
                """        root.markIslandSeen()
        root.lastCleared = root.list.filter(notif => !notif.isTransient).map(notif => notifToJSON(notif))
        // Cancel and destroy all active timers before clearing the list
        for (const notif of root.list) {
            root._cancelPopupTimer(notif);
            notif.destroy();
        }
""",
            ),
            (
                """    function cancelTimeout(id) {
        const index = root.list.findIndex((notif) => notif.notificationId === id);
        if (index !== -1 && root.list[index] != null && root.list[index].timer != null) {
            root.list[index].timer.stop();
            root.list[index].timer.destroy();
            root.list[index].timer = null;
        }
    }

    function timeoutNotification(id) {
        const index = root.list.findIndex((notif) => notif.notificationId === id);
        if (root.list[index] != null)
            root.list[index].popup = false;
        triggerListChange();
        root.timeout(id);
    }

    function timeoutAll() {
        root.popupList.forEach((notif) => {
            root.timeout(notif.notificationId);
        })
        root.popupList.forEach((notif) => {
            notif.popup = false;
        });
        triggerListChange();
    }
""",
                """    function _startPopupTimer(notif, duration): void {
        // A transient has no history surface to dismiss it from later.
        const interval = duration === 0 && notif.isTransient ? 7000 : duration
        if (interval === 0) return
        notif.timer = notifTimerComponent.createObject(notif, {
            "notificationId": notif.notificationId,
            "interval": interval,
        });
        if (notif.timer) {
            notif._popupDeadline = Date.now() + interval
            notif.timer.start()
        }
    }

    function _dropUnshownTransient(notif): void {
        // Immediately after Notify, the server has not inserted the tracked ID yet.
        Qt.callLater(() => {
            if (notif?.isTransient && !notif.popup && root.list.includes(notif))
                root.discardNotification(notif.notificationId)
        })
    }

    function _becameTransient(notif): void {
        // A freedesktop replacement updates the existing wrapper in place.
        // Ignore the initial property evaluation before ingress adds the wrapper.
        if (!root.list.includes(notif)) return
        root.markIslandSeen(notif.notificationId)
        if (notif.popup && !notif.timer)
            root._startPopupTimer(notif, root._timeoutForNotification(notif.notification))
        if (!notif.popup && !notif._liveJobOnly)
            root._dropUnshownTransient(notif)
        notifFileView.setText(stringifyList(root.list))
    }

    function setIslandPopupPaused(id, paused: bool): void {
        const notif = root.list.find(n => n.notificationId === id)
        const timer = notif?.timer
        if (!notif?.popup || !timer) return
        if (paused && timer.running) {
            notif._popupRemaining = Math.max(1, notif._popupDeadline - Date.now())
            timer.stop()
        } else if (!paused && notif._popupRemaining > 0) {
            timer.interval = notif._popupRemaining
            notif._popupRemaining = 0
            notif._popupDeadline = Date.now() + timer.interval
            timer.start()
        }
    }

    function _cancelPopupTimer(notif): void {
        const timer = notif?.timer
        if (!timer) return
        notif._popupRemaining = 0
        timer.stop()
        notif.timer = null
        timer.destroy()
    }

    function cancelTimeout(id) {
        root._cancelPopupTimer(root.list.find(notif => notif.notificationId === id))
    }

    function _retirePopup(notif): void {
        if (notif.isTransient) root.discardNotification(notif.notificationId)
        else {
            root._cancelPopupTimer(notif)
            notif.popup = false
        }
    }

    function timeoutNotification(id) {
        const notif = root.list.find(n => n.notificationId === id)
        if (notif) root._retirePopup(notif)
        triggerListChange();
        root.timeout(id);
    }

    function timeoutAll() {
        // The cached popupList is debounced; policy must also retire fresh popups.
        const popups = root.list.filter(notif => notif.popup)
        for (const notif of popups) root.timeout(notif.notificationId)
        for (const notif of popups) root._retirePopup(notif)
        triggerListChange();
    }
""",
            ),
            (
                "        notif.sendInlineReply(reply)\n",
                "        notif.sendInlineReply(reply)\n        root.markIslandSeen(id)\n",
            ),
            (
                "            root.list = JSON.parse(fileContents).map((notif) => {\n",
                "            root.markIslandSeen()\n            root.list = JSON.parse(fileContents).map((notif) => {\n",
            ),
            (
                "                root.list = []\n                // later: stock Quickshell",
                "                root.markIslandSeen()\n                root.list = []\n                // later: stock Quickshell",
            ),
        ],
        root=payload,
        port_import=False,
    )
