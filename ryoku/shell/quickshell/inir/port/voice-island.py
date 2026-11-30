# SPDX-License-Identifier: GPL-3.0-only
"""Put VoxType into the pinned Island's existing compact and expanded bodies."""


def apply(payload, patch):
    patch("bar/IrisBar.qml", [
        ('''                    || (islandLoader.item?.feedback ?? false) || (islandLoader.item?.eventShown ?? false)
''', '''                    || (islandLoader.item?.feedback ?? false) || (islandLoader.item?.eventShown ?? false)
                    || (islandLoader.item?.voicePresented ?? false)
'''),
        ('''                        targetScreen: barWindow.screen
                        onPieceActivated:''', '''                        targetScreen: barWindow.screen
                        voiceAllowed: barWindow.noticeOutput && !barWindow.noticeBusy && !barWindow.fullscreenHere
                        onPieceActivated:'''),
        ('''                    id: adaptive
                    anchors.fill: parent
                    z: 2''', '''                    id: adaptive
                    anchors.fill: parent
                    deferOrdinary: (islandLoader.item?.voicePresented ?? false) && !barWindow.islandTucked
                    z: deferOrdinary && card?.critical ? 4 : 2'''),
        ('''                    id: banners
                    allowed: barWindow.noticeOutput''', '''                    id: banners
                    eligiblePopups: adaptive.eligiblePopups
                    allowed: barWindow.noticeOutput'''),
    ], port_import=False)

    patch("ryokuPort/notifications/AdaptiveNotifications.qml", [
        ('''    readonly property var popups: root.canPresent ? Notifications.popupList : []''', '''    property bool deferOrdinary: false
    // Leave arrivals in the service; a critical alert or an ongoing reply still owns its card.
    readonly property var eligiblePopups: root.deferOrdinary ? Notifications.popupList.filter(notice =>
        Presentation.critical(notice) || root.replyActive && notice.notificationId === root.currentId)
        : Notifications.popupList
    readonly property var popups: root.canPresent ? root.eligiblePopups : []'''),
    ], root=payload, port_import=False)
    patch("notificationPopup/IrisBanners.qml", [
        ('''    readonly property var popups: root.allowed && !Notifications.popupInhibited ? Notifications.popupList.slice(-3).reverse() : []''',
         '''    property var eligiblePopups: Notifications.popupList
    readonly property var popups: root.allowed && !Notifications.popupInhibited ? root.eligiblePopups.slice(-3).reverse() : []'''),
    ], port_import=False)

    patch("bar/IrisIsland.qml", [
        ('''    property bool expanded: false
''', '''    property bool voiceAllowed: false
    readonly property bool voicePresented: root.voiceAllowed && IrisVoxtype.showIsland && IrisVoxtype.phase !== "idle"
        && !root.fullscreenCovered && !GlobalStates.screenLocked && !IrisState.edit && !root.editingDesktop
        && root.spotlightYield < 0.01
    readonly property bool voiceCompact: root.compactMode === "voice"

    property bool expanded: false
'''),
        ('''    readonly property bool faceTakes: root.faceUrl.length > 0''',
         '''    // A custom face may not understand the voice phase; the native row owns this mode.
    readonly property bool faceTakes: !root.voiceCompact && root.faceUrl.length > 0'''),
        ('''    readonly property bool feedback: (feedbackTimer.running''',
         '''    readonly property bool feedback: !root.voicePresented && (feedbackTimer.running'''),
        ('''    readonly property bool eventShown: eventTimer.running''',
         '''    readonly property bool eventShown: !root.voicePresented && eventTimer.running'''),
        ('''    readonly property bool notificationAtRest: (notificationOptions.indicator ?? true)''',
         '''    readonly property bool notificationAtRest: !root.voicePresented && (notificationOptions.indicator ?? true)'''),
        ('''    readonly property bool mediaAtRest: IslandMediaState.enabled''',
         '''    readonly property bool mediaAtRest: !root.voicePresented && IslandMediaState.enabled'''),
        ('''["drop", "feedback", "event", "notice"].includes(root.compactMode)''',
         '''["drop", "feedback", "event", "notice", "voice"].includes(root.compactMode)'''),
        ('''    readonly property string compactMode: root.dropHover && !root.anchored && !root.expanded ? "drop"
        : root.feedback''', '''    readonly property string compactMode: root.dropHover && !root.anchored && !root.expanded ? "drop"
        : root.voicePresented && !root.expanded ? "voice"
        : root.feedback'''),
        ('''        drop: dropRow })''', '''        drop: dropRow, voice: voiceRow })'''),
        ('''        readonly property bool shown: badgeTimer.running''',
         '''        readonly property bool shown: !root.voicePresented && badgeTimer.running'''),
        ('''            CompactRow {
                id: recordRow''', '''            CompactRow {
                id: voiceRow
                mode: "voice"
                // Only the diagnostics action takes a pointer press from the stock compact face.
                z: voiceFace.canDiagnose ? 1 : 0
                IrisVoxtypeActivity {
                    id: voiceFace
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    presented: root.voiceCompact && root.heartUncovered > 0.1
                    interactive: presented && compactPress.enabled && !root.expanded
                }
            }

            CompactRow {
                id: recordRow'''),
        ('''                id: compactColumn
                opacity:''', '''                id: compactColumn
                z: root.voiceCompact && IrisVoxtype.phase === "error" ? 1 : 0
                voiceInteractive: compactPress.enabled && !root.expanded && root.heartUncovered > 0.1
                opacity:'''),
        ('''                rowSpacing: 14 * root.d

                component Page:''', '''                rowSpacing: 14 * root.d
                readonly property real voiceReserve: voiceStrip.visible ? voiceStrip.implicitHeight + rowSpacing : 0

                // Add a status row inward of the current page; never select or pin a page for voice.
                IrisVoxtypeActivity {
                    id: voiceStrip
                    Layout.row: root.bottomEdge ? 0 : 2
                    Layout.fillWidth: true
                    Layout.maximumWidth: Math.round(380 * root.d)
                    Layout.alignment: Qt.AlignHCenter
                    presented: root.voicePresented && root.visualExpanded
                    interactive: presented && details.opacity > 0.85
                    visible: presented
                }

                component Page:'''),
        ('''                    Layout.row: root.bottomEdge ? 0 : 1''', '''                    Layout.row: 1'''),
        ('''                    id: designNav
                    Layout.row: root.bottomEdge ? 1 : 0''', '''                    id: designNav
                    Layout.row: root.bottomEdge ? 2 : 0'''),
        ('''                    id: navFrame
                    Layout.row: root.bottomEdge ? 1 : 0''', '''                    id: navFrame
                    Layout.row: root.bottomEdge ? 2 : 0'''),
        ('''                                - root.compactHeight))
                            contentHeight: controlsLoader''', '''                                - root.compactHeight - expandedContent.voiceReserve))
                            contentHeight: controlsLoader'''),
        ('''availableHeight: Math.max(0, (root.targetScreen?.height ?? 720) - 160 * root.d)''',
         '''availableHeight: Math.max(0, (root.targetScreen?.height ?? 720) - 160 * root.d - expandedContent.voiceReserve)'''),
        ('''availableHeight: Math.max(0, (root.targetScreen?.height ?? 720) - 150 * root.d)''',
         '''availableHeight: Math.max(0, (root.targetScreen?.height ?? 720) - 150 * root.d - expandedContent.voiceReserve)'''),
        ('''                                    pageActive: mediaPage.current && root.visualExpanded
                                    availableHeight: Math.max(0, (root.targetScreen?.height ?? 720)
                                        - IrisFrame.safeInset("top", root.targetScreen?.name ?? "")
                                        - IrisFrame.safeInset("bottom", root.targetScreen?.name ?? "") - 3 * root.padding - root.compactHeight)''',
         '''                                    pageActive: mediaPage.current && root.visualExpanded
                                    availableHeight: Math.max(0, (root.targetScreen?.height ?? 720)
                                        - IrisFrame.safeInset("top", root.targetScreen?.name ?? "")
                                        - IrisFrame.safeInset("bottom", root.targetScreen?.name ?? "") - 3 * root.padding
                                        - root.compactHeight - expandedContent.voiceReserve)'''),
        ('''                            sourceComponent: NotificationCenter {
                                availableHeight: Math.max(0, (root.targetScreen?.height ?? 720)
                                    - IrisFrame.safeInset("top", root.targetScreen?.name ?? "")
                                    - IrisFrame.safeInset("bottom", root.targetScreen?.name ?? "") - 3 * root.padding - root.compactHeight)''',
         '''                            sourceComponent: NotificationCenter {
                                availableHeight: Math.max(0, (root.targetScreen?.height ?? 720)
                                    - IrisFrame.safeInset("top", root.targetScreen?.name ?? "")
                                    - IrisFrame.safeInset("bottom", root.targetScreen?.name ?? "") - 3 * root.padding
                                    - root.compactHeight - expandedContent.voiceReserve)'''),
    ], port_import=False)

    patch("bar/island/IslandCompactColumn.qml", [
        ('''    property string mode: "idle"''', '''    property bool voiceInteractive: false
    property string mode: "idle"'''),
        ('''timer: timerStack, task: taskStack, mic: privacyStack, camera: privacyStack, edit: editStack''',
         '''timer: timerStack, task: taskStack, mic: privacyStack, camera: privacyStack, voice: voiceStack, edit: editStack'''),
        ('''    Stack {
        id: recordStack''', '''    Stack {
        id: voiceStack
        modes: "voice"
        IrisVoxtypeActivity {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(column.width, implicitWidth)
            height: implicitHeight
            presented: column.visible && voiceStack.shown && column.opacity > 0.1
            interactive: presented && column.voiceInteractive
            vertical: true
            rightEdge: column.island.rightEdge
        }
    }

    Stack {
        id: recordStack'''),
    ])
