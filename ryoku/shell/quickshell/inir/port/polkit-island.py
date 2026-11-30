"""Install the authentication contents into the pinned Style-X chassis."""


def apply(payload, patch):
    patch("critical/ShellIrisCriticalPanels.qml", [
        ("import Quickshell\n", "import Quickshell\nimport qs.ryokuPort\n"),
        ('''    CriticalPanelLoader {
        identifier: "irisBar"
        component: IrisBar {}
    }''', '''    LazyLoader {
        active: Config.ready && IrisGate.official && ((Config.options?.enabledPanels ?? []).includes("irisBar")
            || IrisPolkitPresentation.presented)
        component: IrisBar {}
    }'''),
    ], port_import=False)

    patch("bar/IrisBar.qml", [
        ('''                readonly property bool presenting: barWindow.pinned''',
         '''                readonly property bool polkitHere: IrisPolkitPresentation.presented
                    && IrisPolkitPresentation.outputName === barWindow.hostedOutput
                readonly property bool polkitKeys: polkitLoader.item?.takingKeys ?? false
                readonly property bool presenting: barWindow.polkitHere || barWindow.pinned'''),
        ('''                readonly property bool carded: barWindow.editCard.p > 0''',
         '''                readonly property bool carded: !barWindow.polkitHere && barWindow.editCard.p > 0'''),
        ('''                readonly property int transformKind: IrisStyle.arriving ? 1 : barWindow.carded ? 2 : 0''',
         '''                readonly property int transformKind: !barWindow.polkitHere && IrisStyle.arriving ? 1 : barWindow.carded ? 2 : 0'''),
        ('''                Binding { target: barWindow.contentItem; property: "opacity"; value: Math.min(1, IrisStyle.arrival * 1.6) }''',
         '''                Binding { target: barWindow.contentItem; property: "opacity"; value: barWindow.polkitHere ? 1 : Math.min(1, IrisStyle.arrival * 1.6) }'''),
        ('''                readonly property bool overlaid: ((islandLoader.item?.fullscreenCovered''',
         '''                readonly property bool overlaid: barWindow.polkitHere || ((islandLoader.item?.fullscreenCovered'''),
        ('''                WlrLayershell.keyboardFocus: barWindow.takesKeys || adaptive.replyActive
                    || (islandLoader.item?.notificationReplyActive ?? false)
                        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None''',
         '''                WlrLayershell.keyboardFocus: (IrisPolkitPresentation.active ? barWindow.polkitKeys && polkitLease.ready
                    : barWindow.takesKeys || adaptive.replyActive || (islandLoader.item?.notificationReplyActive ?? false))
                        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
                // Hyprland can keep the old focus if Prism drops its exclusive
                // lease in the same surface commit that the chassis asks for it.
                onPolkitKeysChanged: {
                    polkitLease.ready = false
                    if (barWindow.polkitKeys) polkitLease.restart()
                    else polkitLease.stop()
                }
                Timer {
                    id: polkitLease
                    property bool ready: false
                    interval: 32
                    onTriggered: ready = true
                }'''),
        ('''                readonly property bool islandWants: barWindow.expanded''',
         '''                readonly property bool islandWants: barWindow.polkitHere || barWindow.expanded'''),
        ('''                mask: Shelf.draggingOut || barWindow.canvasSuppressed || barWindow.carded ? emptyRegion''',
         '''                mask: barWindow.polkitHere && IrisPolkitPresentation.active ? polkitRegion
                    : Shelf.draggingOut || barWindow.canvasSuppressed || barWindow.carded ? emptyRegion'''),
        ('''                Region { id: emptyRegion }''', '''                Region { id: emptyRegion }
                Region { id: polkitRegion; item: polkitLoader.item?.hitItem ?? null }'''),
        ('''                    enabled: barWindow.expanded && !(controlCentreLoader.item?.morphOpen ?? false)''',
         '''                    enabled: !barWindow.polkitKeys && barWindow.expanded && !(controlCentreLoader.item?.morphOpen ?? false)'''),
        ('''                    enabled: barWindow.editHere
                    onActivated:''', '''                    enabled: !barWindow.polkitKeys && barWindow.editHere
                    onActivated:'''),
        ('''                    const contour = adaptive.contour
                    const island''', '''                    const authContour = polkitLoader.item?.contour ?? null
                    const contour = authContour ?? adaptive.contour
                    const island'''),
        ('''                    const joined = adaptive.spanningStrip && contour ? island.concat(hung, contour) : island.concat(hung)''',
         '''                    const footprint = authContour ? polkitLoader.item.footing : adaptive.spanningStrip
                    const joined = footprint && contour ? island.concat(contour, hung) : island.concat(hung)'''),
        ('''                    return all.filter(shape => !shape.paints)
                        .concat(all.filter(shape => shape.paints))''',
         '''                    return all.filter(shape => !shape.paints || shape.id === authContour?.id)
                        .concat(all.filter(shape => shape.paints && shape.id !== authContour?.id))'''),
        ('''                    active: GlobalStates.barOpen && root.islandAllowed(barWindow.screen)
                    readonly property string layout''',
         '''                    active: barWindow.polkitHere || GlobalStates.barOpen && root.islandAllowed(barWindow.screen)
                    opacity: 1 - (polkitLoader.item?.coveredContent ?? 0)
                    readonly property string layout'''),
        ('''                        targetScreen: barWindow.screen
                        voiceAllowed:''',
         '''                        targetScreen: barWindow.screen
                        polkitPresent: barWindow.polkitHere
                        voiceAllowed:'''),
        ('''                readonly property bool adaptiveSelected:''', '''                Loader {
                    id: polkitLoader
                    anchors.fill: parent
                    z: 100
                    active: barWindow.polkitHere
                    sourceComponent: IrisPolkitIsland {
                        edge: windowLoader.loadedEdge
                        shapes: barWindow.islandTucked ? [] : islandLoader.item?.fieldShapes ?? []
                    }
                }

                readonly property bool adaptiveSelected:'''),
        ('''                readonly property bool noticeBusy: barWindow.editHere''',
         '''                readonly property bool noticeBusy: barWindow.polkitHere || barWindow.editHere'''),
    ], port_import=False)

    patch("bar/IrisIsland.qml", [
        ('''    readonly property bool heartShown: !root.zoned''', '''    property bool polkitPresent: false
    readonly property bool heartShown: root.polkitPresent || !root.zoned'''),
        ('''    readonly property bool suppressed: root.fullscreenCovered''',
         '''    readonly property bool suppressed: !root.polkitPresent && root.fullscreenCovered'''),
    ], port_import=False)

    # The chassis is above Prism only for the request. QML/state stay alive;
    # the layer's input lease goes back before the contour finishes receding.
    patch("prism/PrismWindow.qml", [
        ("import qs\n", "import qs\nimport qs.ryokuPort\n"),
        ('''    WlrLayershell.layer: GlobalStates.settingsNativeDialogOpen ? WlrLayer.Bottom : WlrLayer.Overlay
    WlrLayershell.keyboardFocus: GlobalStates.settingsNativeDialogOpen || !GlobalStates.settingsOverlayOpen ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive''',
         '''    readonly property bool yielding: IrisPolkitPresentation.presented && IrisPolkitPresentation.outputName === outputHold.outputName
    WlrLayershell.layer: GlobalStates.settingsNativeDialogOpen ? WlrLayer.Bottom : root.yielding ? WlrLayer.Top : WlrLayer.Overlay
    WlrLayershell.keyboardFocus: GlobalStates.settingsNativeDialogOpen || !GlobalStates.settingsOverlayOpen
        || (root.yielding && IrisPolkitPresentation.active) ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive'''),
    ], port_import=False)
