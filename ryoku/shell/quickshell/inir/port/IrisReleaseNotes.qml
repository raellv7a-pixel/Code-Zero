import QtQuick
import qs.modules.iris.prism.core
import qs.modules.iris.prism.controls

Rectangle {
    color: PrismTheme.fill
    radius: PrismTheme.dp(14)
    implicitHeight: notes.implicitHeight + PrismTheme.dp(28)

    PrismText {
        id: notes
        anchors.fill: parent
        anchors.margins: PrismTheme.dp(14)
        text: IrisCodeZeroUpdates.release?.notes ?? ""
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: PrismTheme.ink2
        font.pixelSize: PrismTheme.row
        lineHeight: 1.18
    }
}
