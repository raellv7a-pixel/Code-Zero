pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core
import qs.modules.iris.style

// The iRiS desk preview, using the staged Ryoku output geometry and its snap rules.
Column {
    id: root

    readonly property var boxes: IrisDisplaySettings.activeOutputs.map(output => IrisDisplaySettings.geometry(output))
    readonly property var names: boxes.map(box => box.name)
    readonly property var waiting: IrisDisplaySettings.draft.filter(output => output.disabled || output.mirror)
    readonly property var selected: IrisDisplaySettings.selectedOutput
    readonly property bool draggable: IrisDisplaySettings.editable && boxes.length > 1
    readonly property var screenIds: Quickshell.screens.filter(screen => root.names.includes(screen.name))
    readonly property var baseFit: root.fitBoxes(root.boxes)
    readonly property var fit: {
        const target = root.landing;
        const base = root.baseFit;
        if (!target) return base;
        const x = base.x + target.x * base.scale, y = base.y + target.y * base.scale;
        const pad = PrismTheme.dp(12);
        if (x >= pad && y >= pad && x + target.w * base.scale <= desk.width - pad
                && y + target.h * base.scale <= desk.height - pad) return base;
        // Reframe the proposed layout before its target would disappear outside the desk.
        return root.fitBoxes(root.boxes.map(box => box.name === root.heldName ? target : box));
    }

    property string heldName: ""
    property var landing: null
    onNamesChanged: if (heldName && !names.includes(heldName)) clearDrag()
    spacing: PrismTheme.dp(10)

    function fitBoxes(boxes: var): var {
        if (!boxes.length) return { scale: 1, x: 0, y: 0 };
        const left = Math.min(...boxes.map(box => box.x));
        const top = Math.min(...boxes.map(box => box.y));
        const wide = Math.max(...boxes.map(box => box.x + box.w)) - left;
        const tall = Math.max(...boxes.map(box => box.y + box.h)) - top;
        const pad = PrismTheme.dp(22);
        const headroom = boxes.length > 1 && wide / tall > 1.65 ? 1.48 : 1.16;
        const scale = Math.max(0.001, Math.min((desk.width - 2 * pad) / (wide * 1.18),
            (desk.height - 2 * pad) / (tall * headroom)));
        return { scale, x: (desk.width - wide * scale) / 2 - left * scale, y: (desk.height - tall * scale) / 2 - top * scale };
    }

    function clearDrag(): void {
        root.heldName = "";
        root.landing = null;
    }

    function numberFor(name: string): int {
        return IrisDisplaySettings.draft.findIndex(output => output.name === name) + 1;
    }

    function selectedFacts(output: var): string {
        if (!output) return "";
        if (output.disabled) return Translation.tr("Display is off");
        if (output.mirror) return Translation.tr("Mirrors %1").arg(output.mirror);
        const mode = IrisDisplaySettings.modeOf(output.mode);
        const size = mode ? `${mode.w} × ${mode.h}` : output.width > 0 && output.height > 0 ? `${output.width} × ${output.height}` : "";
        const hz = mode?.hz ?? output.refresh ?? 0;
        return [size, hz > 0 ? `${Translation.locale.toString(hz, "f", hz % 1 ? 2 : 0)} Hz` : "",
            output.scale > 0 ? `${Math.round(output.scale * 100)}%` : ""].filter(Boolean).join(" · ");
    }

    RowLayout {
        width: root.width
        spacing: PrismTheme.dp(10)

        PrismGlyph {
            text: "desktop_windows"
            color: PrismTheme.accentInk
            iconSize: PrismTheme.dp(19)
        }
        PrismText {
            Layout.fillWidth: true
            text: root.boxes.length === 1 ? Translation.tr("1 active display") : Translation.tr("%1 active displays").arg(root.boxes.length)
            color: PrismTheme.ink2
            font.pixelSize: PrismTheme.body
            font.weight: Font.DemiBold
            wrapMode: Text.Wrap
        }
        PrismPill {
            text: Translation.tr("Identify displays")
            maxWidth: root.width * 0.55
            glyph: "visibility"
            tone: "quiet"
            enabled_: root.screenIds.length > 0
            onClicked: identifyTimer.restart()
        }
    }

    Rectangle {
        id: desk
        width: root.width
        height: Math.max(PrismTheme.dp(204), Math.min(PrismTheme.dp(304), width * 0.39))
        radius: IrisStyle.radiusTile
        color: PrismTheme.canvas
        border.width: 1
        border.color: PrismTheme.line
        clip: true

        Canvas {
            id: grid
            anchors.fill: parent
            anchors.margins: PrismTheme.dp(12)
            readonly property color ink: PrismTheme.ink3
            onInkChanged: requestPaint()
            onPaint: {
                const c = getContext("2d");
                c.clearRect(0, 0, width, height);
                c.globalAlpha = 0.3;
                c.fillStyle = ink;
                const step = Math.max(1, PrismTheme.dp(16));
                for (let y = height % step / 2; y < height; y += step)
                    for (let x = width % step / 2; x < width; x += step)
                        c.fillRect(x, y, 1, 1);
            }
        }

        // The target never changes the draft until release.
        Rectangle {
            visible: root.landing !== null
            x: root.fit.x + (root.landing?.x ?? 0) * root.fit.scale
            y: root.fit.y + (root.landing?.y ?? 0) * root.fit.scale
            width: (root.landing?.w ?? 0) * root.fit.scale
            height: (root.landing?.h ?? 0) * root.fit.scale
            z: 5
            radius: PrismTheme.dp(8)
            color: PrismTheme.accentPlate
            border.color: PrismTheme.accent
            border.width: PrismTheme.dp(2)
            PrismText {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: PrismTheme.dp(5)
                width: Math.max(0, parent.width - PrismTheme.dp(12))
                visible: parent.width >= PrismTheme.dp(80) && parent.height >= PrismTheme.dp(40)
                horizontalAlignment: Text.AlignHCenter
                text: Translation.tr("Drop here")
                font.pixelSize: PrismTheme.caption
                font.weight: Font.DemiBold
            }
        }

        Repeater {
            model: ScriptModel { values: root.names }

            delegate: Rectangle {
                id: tile
                required property string modelData
                readonly property var box: root.boxes.find(entry => entry.name === modelData)
                readonly property bool selected: IrisDisplaySettings.selection === modelData
                readonly property bool main: IrisDisplaySettings.mainOutput === modelData
                readonly property bool held: root.heldName === modelData
                readonly property int number: root.numberFor(modelData)
                property real carryX: 0
                property real carryY: 0

                visible: !!box
                x: held ? pointer.originX + carryX : root.fit.x + (box?.x ?? 0) * root.fit.scale
                y: held ? pointer.originY + carryY : root.fit.y + (box?.y ?? 0) * root.fit.scale
                width: (box?.w ?? 0) * (held ? pointer.grabScale : root.fit.scale)
                height: (box?.h ?? 0) * (held ? pointer.grabScale : root.fit.scale)
                z: held ? 4 : selected ? 2 : 1
                opacity: held ? 0.62 : 1
                radius: PrismTheme.dp(8)
                color: PrismTheme.night
                border.width: PrismTheme.dp(selected || activeFocus ? 2 : 1)
                border.color: selected || activeFocus ? PrismTheme.accent : PrismTheme.ink3
                Behavior on border.color { ColorAnimation { duration: PrismTheme.ms(160) } }
                activeFocusOnTab: visible

                Accessible.role: Accessible.RadioButton
                Accessible.name: Translation.tr("Display %1").arg(number) + " · " + modelData
                Accessible.checkable: true
                Accessible.checked: selected
                Accessible.onPressAction: IrisDisplaySettings.select(modelData)
                Keys.onReturnPressed: IrisDisplaySettings.select(modelData)
                Keys.onSpacePressed: IrisDisplaySettings.select(modelData)

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: tile.border.width + PrismTheme.dp(2)
                    radius: PrismTheme.dp(4)
                    color: Qt.tint(PrismTheme.night, Qt.alpha(PrismTheme.accent, tile.selected ? 0.26 : 0.13))
                    clip: true
                    Image {
                        anchors.fill: parent
                        source: Wallpapers.stillUrlFor(IrisWallpaper.currentPath(tile.modelData))
                        sourceSize: Qt.size(320, 240)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        opacity: tile.selected || pointer.containsMouse ? 0.78 : 0.50
                        Behavior on opacity { NumberAnimation { duration: PrismTheme.ms(140) } }
                    }
                    Rectangle {
                        anchors.fill: connector
                        visible: connector.visible
                        color: Qt.alpha(PrismTheme.night, 0.78)
                        radius: PrismTheme.dp(4)
                    }
                    PrismText {
                        id: connector
                        visible: tile.width >= PrismTheme.dp(52) && tile.height >= PrismTheme.dp(56)
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Math.min(implicitWidth, parent.width)
                        padding: PrismTheme.dp(4)
                        text: tile.modelData
                        color: PrismTheme.paper
                        font.pixelSize: PrismTheme.caption
                        horizontalAlignment: Text.AlignHCenter
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        width: Math.min(parent.width, height)
                        height: Math.min(parent.height, PrismTheme.dp(50))
                        radius: PrismTheme.dp(10)
                        color: Qt.alpha(PrismTheme.night, 0.82)
                        PrismText {
                            anchors.centerIn: parent
                            text: String(tile.number)
                            color: PrismTheme.paper
                            figures: true
                            font.pixelSize: Math.min(PrismTheme.display, parent.height * 0.66)
                            font.weight: Font.Bold
                            visible: parent.width >= PrismTheme.dp(15)
                        }
                    }
                    PrismGlyph {
                        visible: tile.main && tile.width >= PrismTheme.dp(55) && tile.height >= PrismTheme.dp(40)
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.margins: PrismTheme.dp(6)
                        text: "star"
                        filled: true
                        iconSize: PrismTheme.dp(16)
                        color: PrismTheme.paper
                    }
                }

                MouseArea {
                    id: pointer
                    property point down: Qt.point(0, 0)
                    property real originX: 0
                    property real originY: 0
                    property real grabScale: 1
                    anchors.fill: parent
                    hoverEnabled: true
                    preventStealing: true
                    cursorShape: !root.draggable ? Qt.PointingHandCursor : pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    onPressed: mouse => {
                        down = mapToItem(desk, mouse.x, mouse.y);
                        originX = tile.x;
                        originY = tile.y;
                        grabScale = root.fit.scale;
                        tile.forceActiveFocus(Qt.MouseFocusReason);
                        IrisDisplaySettings.select(tile.modelData);
                    }
                    onPositionChanged: mouse => {
                        if (!pressed || !root.draggable || !tile.box) return;
                        const at = mapToItem(desk, mouse.x, mouse.y);
                        const dx = at.x - down.x, dy = at.y - down.y;
                        if (!tile.held && Math.hypot(dx, dy) < PrismTheme.dp(6)) return;
                        root.heldName = tile.modelData;
                        tile.carryX = dx;
                        tile.carryY = dy;
                        // Pointer deltas stay in the press-time coordinates even if the desk reframes.
                        root.landing = IrisDisplaySettings.movePreview(tile.modelData, tile.box.x + dx / grabScale,
                            tile.box.y + dy / grabScale, PrismTheme.dp(18) / grabScale);
                    }
                    onReleased: {
                        if (tile.held && root.landing && root.draggable)
                            IrisDisplaySettings.stageMove(root.landing);
                        root.clearDrag();
                        tile.carryX = 0;
                        tile.carryY = 0;
                    }
                    onCanceled: {
                        root.clearDrag();
                        tile.carryX = 0;
                        tile.carryY = 0;
                    }
                }
            }
        }

        PrismText {
            anchors.centerIn: parent
            visible: root.names.length === 0
            text: Translation.tr("No active displays")
            color: PrismTheme.ink2
        }
    }

    Column {
        width: root.width
        visible: root.selected !== null
        spacing: PrismTheme.dp(3)
        PrismText {
            width: parent.width
            text: !root.selected ? "" : `${root.numberFor(root.selected.name)} · ${IrisDisplaySettings.outputLabel(root.selected)}`
                + (root.selected.name === IrisDisplaySettings.mainOutput ? " · " + Translation.tr("Main display") : "")
            color: PrismTheme.ink
            font.weight: Font.DemiBold
            wrapMode: Text.Wrap
        }
        PrismText {
            width: parent.width
            text: root.selectedFacts(root.selected)
            visible: text.length > 0
            color: PrismTheme.ink2
            font.pixelSize: PrismTheme.small
            wrapMode: Text.Wrap
        }
        PrismText {
            width: parent.width
            text: root.boxes.length > 1 ? Translation.tr("Drag a display to move it. Its edges snap to the neighbouring displays.")
                : Translation.tr("Select a display to see its settings below.")
            color: PrismTheme.ink2
            font.pixelSize: PrismTheme.small
            wrapMode: Text.Wrap
        }
    }

    Flow {
        width: root.width
        visible: root.waiting.length > 0
        spacing: PrismTheme.dp(6)
        Repeater {
            model: root.waiting
            delegate: PrismPill {
                required property var modelData
                text: `${root.numberFor(modelData.name)} · ${modelData.name} · ${root.selectedFacts(modelData)}`
                maxWidth: root.width
                tone: modelData.name === root.selected?.name ? "solid" : "quiet"
                onClicked: IrisDisplaySettings.select(modelData.name)
            }
        }
    }

    Timer { id: identifyTimer; interval: 3000 }
    Variants {
        model: identifyTimer.running ? root.screenIds : []
        delegate: PanelWindow {
            id: badge
            required property ShellScreen modelData
            screen: modelData
            anchors.top: true
            margins.top: PrismTheme.dp(72)
            implicitWidth: PrismTheme.dp(144)
            implicitHeight: PrismTheme.dp(100)
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            WlrLayershell.namespace: "quickshell:iris-display-identify"
            mask: Region {}

            Rectangle {
                anchors.fill: parent
                radius: IrisStyle.radiusTile
                color: PrismTheme.night
                border.color: PrismTheme.accent
                border.width: PrismTheme.dp(2)
                Column {
                    anchors.centerIn: parent
                    PrismText {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: String(root.numberFor(badge.modelData.name))
                        color: PrismTheme.paper
                        font.pixelSize: PrismTheme.display
                        font.weight: Font.Bold
                        figures: true
                    }
                    PrismText {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: badge.modelData.name
                        color: PrismTheme.paper
                        font.pixelSize: PrismTheme.small
                    }
                }
            }
        }
    }
}
