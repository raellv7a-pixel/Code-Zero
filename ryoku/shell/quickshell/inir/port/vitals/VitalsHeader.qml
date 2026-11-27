pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.style

RowLayout {
    id: root

    required property string glyph
    required property string title
    property string subtitle: ""
    property color tint: IrisStyle.accent
    property bool prominent: false
    property int subtitleLines: 1

    spacing: Math.round(8 * IrisStyle.density)
    IrisPlate {
        Layout.preferredWidth: Math.round(34 * IrisStyle.density)
        Layout.preferredHeight: Layout.preferredWidth
        visible: root.prominent
        color: IrisStyle.tintFill(root.tint)
        radius: IrisStyle.radiusSmall
        MaterialSymbol {
            anchors.centerIn: parent
            text: root.glyph
            color: root.tint
            iconSize: Math.round(20 * IrisStyle.density)
        }
    }
    MaterialSymbol {
        visible: !root.prominent
        text: root.glyph
        color: root.tint
        iconSize: Math.round(16 * IrisStyle.density)
    }
    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: Math.round(2 * IrisStyle.density)
        IrisText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            role: root.prominent ? IrisText.Title : IrisText.Name
            text: root.title
            elide: Text.ElideRight
        }
        IrisText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            role: IrisText.Meta
            text: root.subtitle
            visible: text.length > 0
            maximumLineCount: root.subtitleLines
            wrapMode: root.subtitleLines > 1 ? Text.Wrap : Text.NoWrap
            elide: Text.ElideRight
        }
    }
}
