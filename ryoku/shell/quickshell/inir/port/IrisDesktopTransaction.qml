import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core

Rectangle {
    id: root
    required property bool active

    visible: root.active && (IrisDesktopSettings.dirty || IrisDesktopSettings.canRevert || IrisDesktopSettings.status.length > 0)
    height: visible ? PrismTheme.dp(54) : 0
    color: PrismTheme.rail

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: PrismTheme.dp(18)
        anchors.rightMargin: PrismTheme.dp(18)
        spacing: PrismTheme.dp(8)

        PrismText {
            Layout.fillWidth: true
            text: IrisDesktopSettings.status
            color: PrismTheme.ink2
            elide: Text.ElideRight
        }
        PrismPill {
            text: Translation.tr("Discard")
            tone: "quiet"
            enabled: IrisDesktopSettings.canRevert
            onClicked: IrisDesktopSettings.revert()
        }
        PrismPill {
            text: Translation.tr("Save desktop changes")
            enabled: IrisDesktopSettings.canSave
            onClicked: IrisDesktopSettings.save()
        }
    }
}
