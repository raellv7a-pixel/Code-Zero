import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core

Rectangle {
    id: root
    required property bool active
    required property bool displayPage

    readonly property bool reviewing: IrisDisplaySettings.reviewing
    visible: root.active && (root.reviewing || (root.displayPage && IrisDisplaySettings.dirty))
    height: visible ? Math.max(PrismTheme.dp(54), actions.implicitHeight + PrismTheme.dp(14)) : 0

    function focusAction(path: string): void {
        if (!root.visible) return;
        const button = /\.(discard|revert)$/.test(path) ? secondary : primary;
        if (button.enabled_) button.forceActiveFocus(Qt.TabFocusReason);
    }
    color: PrismTheme.rail

    Rectangle {
        width: parent.width
        height: 1
        color: PrismTheme.line
    }

    RowLayout {
        id: actions
        anchors.fill: parent
        anchors.leftMargin: PrismTheme.dp(18)
        anchors.rightMargin: PrismTheme.dp(18)
        spacing: PrismTheme.dp(8)

        PrismText {
            Layout.fillWidth: true
            text: root.reviewing ? Translation.tr("Keep the new display layout") + " · "
                + Translation.tr("Reverting in %1 seconds.").arg(IrisDisplaySettings.reviewSeconds)
                : Translation.tr("Unapplied display changes")
            color: PrismTheme.ink
            wrapMode: Text.Wrap
        }
        PrismPill {
            id: secondary
            text: Translation.tr(root.reviewing ? "Revert now" : "Discard")
            maxWidth: root.width * 0.29
            tone: "quiet"
            enabled_: root.reviewing || IrisDisplaySettings.editable
            onClicked: root.reviewing ? IrisDisplaySettings.revert() : IrisDisplaySettings.discard()
        }
        PrismPill {
            id: primary
            text: Translation.tr(root.reviewing ? "Keep changes" : "Apply")
            maxWidth: root.width * 0.29
            enabled_: root.reviewing || (IrisDisplaySettings.editable && IrisDisplaySettings.activeOutputs.length > 0)
            onClicked: root.reviewing ? IrisDisplaySettings.keep() : IrisDisplaySettings.apply()
        }
    }
}
