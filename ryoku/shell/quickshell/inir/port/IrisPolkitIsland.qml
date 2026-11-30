pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.frame
import qs.modules.iris.style
import "PolkitContour.js" as Contour

Item {
    id: root

    required property string edge
    required property var shapes

    readonly property real d: IrisStyle.density
    readonly property real safe: IrisFrame.band + Math.round(10 * d)
    readonly property real progress: IrisPolkitPresentation.progress
    readonly property bool takingKeys: IrisPolkitPresentation.active && !!target
    readonly property int padding: Math.round(14 * d)
    readonly property int controlWidth: Math.max(0, Math.min(width - 2 * safe, Math.round(400 * Math.max(d, IrisStyle.typeScale))))
    readonly property var anchor: Contour.anchorOf(shapes)
    readonly property var target: Contour.place(anchor, edge, width, height, controlWidth, Math.round(depth.value),
        safe, Math.round(3 * d))
    readonly property var contour: Contour.morph(anchor, target, edge, progress, Math.round(10 * d), IrisStyle.radius, IrisStyle.fuseEdge)
    readonly property bool footing: !!target?.strip
    readonly property real coveredContent: target?.inside ? IrisStyle.ramp(progress, 0.05, 0.35) : 0
    readonly property Item hitItem: root.takingKeys ? aperture : null
    property Item previousFocus: null

    function takeFocus(): void {
        if (!takingKeys)
            return;
        const item = root.Window.window?.activeFocusItem ?? null;
        if (item && item !== input && item !== form)
            previousFocus = item;
        input.forceActiveFocus();
    }

    IrisSpring {
        id: depth
        surface: "island"
        intent: "move"
        animate: root.progress > 0.7 && IrisStyle.motionEnabled
        minimum: 0
        epsilon: 0.5
        to: form.implicitHeight
    }

    onTakingKeysChanged: {
        if (takingKeys) {
            takeFocus();
        } else {
            input.clear();
            if (previousFocus?.visible && previousFocus.enabled)
                previousFocus.forceActiveFocus();
            previousFocus = null;
        }
    }

    Item {
        id: aperture
        readonly property var box: root.target
        readonly property var painted: root.contour
        x: painted && box ? Math.max(painted.x, box.x) : 0
        y: painted && box ? Math.max(painted.y, box.y) : 0
        width: painted && box ? Math.max(0, Math.min(painted.x + painted.width, box.x + box.w) - x) : 0
        height: painted && box ? Math.max(0, Math.min(painted.y + painted.height, box.y + box.h) - y) : 0
        clip: true
        opacity: IrisStyle.ramp(root.progress, 0.42, 0.45)
        enabled: root.takingKeys
        // The form is plain content. Only IrisField paints the growing body.

        FocusScope {
            id: form
            x: (root.target?.x ?? 0) - aperture.x
            y: (root.target?.y ?? 0) - aperture.y
            width: root.controlWidth
            height: implicitHeight
            implicitHeight: content.implicitHeight + 2 * root.padding
            property string who: ""
            property string reason: ""
            readonly property string result: IrisPolkitPresentation.feedback
            readonly property bool checking: RyokuPolkit.active && RyokuPolkit.busy
            readonly property color ink: result === "success" ? IrisStyle.success
                : result === "failed" || RyokuPolkit.error ? IrisStyle.danger : IrisStyle.accent
            function remember(): void {
                who = RyokuPolkit.actionId === "org.codezero.stylex.update" ? "Code-Zero"
                    : RyokuPolkit.program ? AppSearch.appName(RyokuPolkit.program) : RyokuPolkit.actionId;
                reason = RyokuPolkit.message;
            }
            Component.onCompleted: {
                remember();
                root.takeFocus();
            }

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
            Keys.onShortcutOverride: event => { if (event.key === Qt.Key_Escape) event.accepted = true; }

            Connections {
                target: RyokuPolkit
                function onRequestStarted(): void { form.remember(); }
                function onActiveChanged(): void {
                    if (!RyokuPolkit.active)
                        input.clear();
                }
                function onRefreshed(): void {
                    input.clear();
                    if (root.takingKeys)
                        input.forceActiveFocus();
                }
            }

            ColumnLayout {
                id: content
                x: root.padding
                y: root.padding
                width: Math.max(0, form.width - 2 * root.padding)
                spacing: Math.round(7 * root.d)

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Math.round(9 * root.d)
                    Item {
                        implicitWidth: Math.round(22 * root.d)
                        implicitHeight: implicitWidth
                        MaterialSymbol {
                            anchors.centerIn: parent
                            visible: !form.checking || !IrisStyle.motionEnabled
                            text: form.result === "success" ? "check_circle"
                                : form.result === "failed" || RyokuPolkit.error ? "error"
                                : form.checking ? "hourglass_top" : "lock"
                            fill: 1
                            iconSize: parent.implicitWidth
                            color: form.ink
                        }
                        IrisDotRing {
                            anchors.fill: parent
                            visible: form.checking && IrisStyle.motionEnabled
                            indeterminate: visible
                            count: 9
                            fillColor: form.ink
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        IrisText {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: form.who || Translation.tr("Authentication required")
                            elide: Text.ElideRight
                            font.family: IrisStyle.fontTitle
                            font.pixelSize: IrisStyle.typeHeadline
                            font.weight: IrisStyle.weight(Font.DemiBold)
                        }
                        IrisText {
                            Layout.fillWidth: true
                            visible: !!text
                            textFormat: Text.PlainText
                            text: form.result === "success" ? Translation.tr("Authenticated")
                                : form.result === "failed" ? Translation.tr("Authentication failed") : form.reason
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
                    opacity: form.result ? 0 : 1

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
                        placeholderText: form.checking ? Translation.tr("Checking authentication…")
                            : RyokuPolkit.prompt || Translation.tr("Password")
                        leftPadding: Math.round(11 * root.d)
                        rightPadding: leftPadding
                        font.family: IrisStyle.fontMain
                        font.pixelSize: IrisStyle.typeBody
                        property real maskFlash: 0
                        color: IrisStyle.textStrong
                        placeholderTextColor: IrisStyle.textSecondary
                        selectionColor: IrisStyle.selectionFill
                        selectedTextColor: IrisStyle.selectionLabel
                        onAccepted: form.submit()
                        onTextEdited: {
                            if (!RyokuPolkit.echo && IrisStyle.motionEnabled && length > 0)
                                maskPulse.restart();
                        }
                        // A transient accent at the end of the masked run;
                        // the real value is only in Qt's password control.
                        Text {
                            x: Math.max(0, Math.min(input.width - width, input.cursorRectangle.x - width / 2))
                            anchors.verticalCenter: parent.verticalCenter
                            text: input.passwordCharacter
                            font.pixelSize: input.font.pixelSize
                            color: IrisStyle.accent
                            opacity: input.maskFlash * 0.55
                            scale: 1.34 - input.maskFlash * 0.34
                            visible: IrisStyle.motionEnabled && !RyokuPolkit.echo && opacity > 0
                                && input.length > 0 && !input.readOnly
                        }
                        NumberAnimation {
                            id: maskPulse
                            target: input
                            property: "maskFlash"
                            from: 0.95
                            to: 0
                            duration: IrisStyle.duration(210)
                            easing.type: Easing.OutCubic
                        }
                        background: Rectangle {
                            radius: IrisStyle.capsule(height)
                            color: IrisStyle.fill
                            border.width: input.activeFocus && !input.readOnly ? 1 : 0
                            border.color: IrisStyle.tintBorder(form.ink)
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
                    color: RyokuPolkit.error ? IrisStyle.danger : IrisStyle.textSecondary
                    font.pixelSize: IrisStyle.typeMeta
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
            }
        }
    }
}
