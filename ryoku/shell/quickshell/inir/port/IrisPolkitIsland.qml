pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Ryoku.Ui.Singletons as RyokuUi
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.frame
import qs.modules.iris.state
import qs.modules.iris.style

Scope {
    id: root

    readonly property bool showing: RyokuPolkit.active || reveal.value > 0.001
    readonly property real d: IrisStyle.density
    readonly property var wanted: Quickshell.screens.find(screen => screen.name === IrisWm.currentOutput)
        ?? GlobalStates.focusedScreen ?? Quickshell.screens[0] ?? null

    IrisOutputHold {
        id: output
        live: root.showing
        wanted: root.wanted
    }

    IrisSpring {
        id: reveal
        to: RyokuPolkit.active ? 1 : 0
        surface: "island"
    }

    Connections {
        target: RyokuPolkit
        function onRequestStarted(): void {
            if ((Config.options?.sounds?.notifications ?? true) && !Notifications.silent)
                Audio.playEvent("notification");
        }
    }

    // Prism and fullscreen windows may cover the normal chassis. The prompt
    // follows the same Island geometry but owns a separate, exclusive layer.
    PanelWindow {
        id: panel
        screen: output.output
        visible: root.showing && !!output.output
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "quickshell:polkit"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: RyokuPolkit.active ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        mask: Region { item: RyokuPolkit.active ? plate : null }

        readonly property var island: GlobalStates.barOpen && RyokuUi.Tokens.barEnabledFor(output.outputName)
            ? IrisState.islandGeometry[output.outputName] : null
        readonly property bool attached: !!island && island.edge === IrisFrame.islandEdge
            && island.x < width && island.x + island.width > 0 && island.y < height && island.y + island.height > 0
        readonly property string edge: {
            const requested = attached ? island.edge : IrisFrame.islandEdge;
            return requested === "bottom" || requested === "left" || requested === "right" ? requested : "top";
        }
        readonly property bool vertical: edge === "left" || edge === "right"
        readonly property bool welded: attached && island.joins === edge
        readonly property real edgeGap: Math.max(0, attached ? (edge === "right" ? width - island.x - island.width
            : edge === "bottom" ? height - island.y - island.height : vertical ? island.x : island.y) : IrisFrame.band)
        readonly property real center: vertical ? (attached ? island.y + island.height / 2 : height / 2)
            : (attached ? island.x + island.width / 2 : width / 2)
        readonly property real progress: Math.max(0, Math.min(1, reveal.value))
        readonly property real targetWidth: Math.max(0, Math.min(width - (vertical ? edgeGap : 0), Math.round(380 * root.d)))
        readonly property real restWidth: attached ? Math.min(targetWidth, island.width)
            : Math.min(targetWidth, (vertical ? 40 : 236) * root.d)
        readonly property real restHeight: attached ? Math.min(island.height, (vertical ? 236 : 54) * root.d)
            : (vertical ? 160 : 40) * root.d

        function place(center: real, length: real, extent: real): real {
            return Math.round(Math.max(0, Math.min(extent - length, center - length / 2)));
        }

        Rectangle {
            id: plate
            width: Math.round(panel.restWidth + (panel.targetWidth - panel.restWidth) * panel.progress)
            height: Math.round(panel.restHeight + (Math.min(panel.height - (panel.vertical ? 0 : panel.edgeGap), form.implicitHeight)
                - panel.restHeight) * panel.progress)
            x: panel.edge === "left" ? panel.edgeGap : panel.edge === "right" ? panel.width - panel.edgeGap - width
                : panel.place(panel.center, width, panel.width)
            y: panel.edge === "top" ? panel.edgeGap : panel.edge === "bottom" ? panel.height - panel.edgeGap - height
                : panel.place(panel.center, height, panel.height)
            clip: true
            opacity: Math.min(1, panel.progress * 7)
            radius: IrisStyle.radius
            topLeftRadius: panel.welded && (panel.edge === "top" || panel.edge === "left") ? 0 : radius
            topRightRadius: panel.welded && (panel.edge === "top" || panel.edge === "right") ? 0 : radius
            bottomLeftRadius: panel.welded && (panel.edge === "bottom" || panel.edge === "left") ? 0 : radius
            bottomRightRadius: panel.welded && (panel.edge === "bottom" || panel.edge === "right") ? 0 : radius
            color: IrisStyle.surfaceOpaque
            border.color: IrisStyle.border
            border.width: 1

            FocusScope {
                id: form
                width: plate.width
                height: implicitHeight
                implicitHeight: content.implicitHeight + 2 * padding
                anchors.bottom: panel.edge === "bottom" ? parent.bottom : undefined
                focus: true
                enabled: RyokuPolkit.active
                opacity: enabled ? Math.max(0, Math.min(1, (panel.progress - 0.24) / 0.56)) : 0

                readonly property int padding: Math.round(12 * root.d)
                readonly property string requester: RyokuPolkit.actionId === "org.codezero.stylex.update" ? "Code-Zero"
                    : RyokuPolkit.program ? AppSearch.appName(RyokuPolkit.program) : RyokuPolkit.actionId

                function submit(): void {
                    if (!RyokuPolkit.canAnswer)
                        return;
                    const answer = input.text;
                    input.clear();
                    RyokuPolkit.submit(answer);
                }

                function cancel(): void {
                    input.clear();
                    RyokuPolkit.cancel();
                }

                Keys.onEscapePressed: form.cancel()

                Connections {
                    target: RyokuPolkit
                    function onActiveChanged(): void {
                        if (!RyokuPolkit.active)
                            input.clear();
                    }
                    function onRefreshed(): void {
                        input.clear();
                        if (RyokuPolkit.active)
                            input.forceActiveFocus();
                    }
                }

                ColumnLayout {
                    id: content
                    x: form.padding
                    y: form.padding
                    width: Math.max(0, panel.targetWidth - 2 * form.padding)
                    spacing: Math.round(7 * root.d)

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Math.round(9 * root.d)
                        MaterialSymbol {
                            text: "lock"
                            fill: 1
                            iconSize: Math.round(21 * root.d)
                            color: IrisStyle.accent
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            IrisText {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: form.requester || Translation.tr("Authentication required")
                                elide: Text.ElideRight
                                font.family: IrisStyle.fontTitle
                                font.pixelSize: IrisStyle.typeHeadline
                                font.weight: IrisStyle.weight(Font.DemiBold)
                            }
                            IrisText {
                                Layout.fillWidth: true
                                visible: !!text
                                textFormat: Text.PlainText
                                text: RyokuPolkit.message
                                wrapMode: Text.Wrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                color: IrisStyle.textSecondary
                                font.pixelSize: IrisStyle.typeMeta
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Math.round(6 * root.d)

                        Controls.TextField {
                            id: input
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            implicitHeight: Math.round(34 * root.d)
                            focus: true
                            readOnly: !RyokuPolkit.canAnswer
                            selectByMouse: true
                            echoMode: RyokuPolkit.echo ? TextInput.Normal : TextInput.Password
                            passwordCharacter: "✦"
                            passwordMaskDelay: 0
                            inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                                | (RyokuPolkit.echo ? Qt.ImhNone : Qt.ImhHiddenText)
                            placeholderText: RyokuPolkit.prompt || (RyokuPolkit.awaiting ? Translation.tr("Password") : "…")
                            leftPadding: Math.round(11 * root.d)
                            rightPadding: leftPadding
                            font.family: IrisStyle.fontMain
                            font.pixelSize: IrisStyle.typeBody
                            property real maskFlash: 0
                            color: Qt.tint(IrisStyle.textStrong, Qt.alpha(IrisStyle.accent, maskFlash))
                            placeholderTextColor: IrisStyle.textSecondary
                            selectionColor: IrisStyle.selectionFill
                            selectedTextColor: IrisStyle.selectionLabel
                            onAccepted: form.submit()
                            onTextEdited: if (!RyokuPolkit.echo) maskPulse.restart()
                            NumberAnimation {
                                id: maskPulse
                                target: input
                                property: "maskFlash"
                                from: 0.8
                                to: 0
                                duration: IrisStyle.duration(140)
                            }
                            background: Rectangle {
                                radius: IrisStyle.capsule(height)
                                color: IrisStyle.fill
                                border.width: input.activeFocus && !input.readOnly ? 1 : 0
                                border.color: IrisStyle.tintBorder(IrisStyle.accent)
                            }
                        }
                        IrisButton {
                            text: Translation.tr("Cancel")
                            implicitHeight: input.implicitHeight
                            buttonRadius: IrisStyle.capsule(height)
                            buttonRadiusPressed: buttonRadius
                            onClicked: form.cancel()
                        }
                        IrisButton {
                            emphasized: true
                            enabled: RyokuPolkit.canAnswer
                            text: Translation.tr("Authenticate")
                            implicitHeight: input.implicitHeight
                            buttonRadius: IrisStyle.capsule(height)
                            buttonRadiusPressed: buttonRadius
                            onClicked: form.submit()
                        }
                    }

                    IrisText {
                        Layout.fillWidth: true
                        visible: !!text
                        textFormat: Text.PlainText
                        text: RyokuPolkit.error ? Translation.tr(RyokuPolkit.error) : RyokuPolkit.info
                        color: RyokuPolkit.error ? IrisStyle.identity.pink : IrisStyle.textSecondary
                        font.pixelSize: IrisStyle.typeMeta
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }
}
