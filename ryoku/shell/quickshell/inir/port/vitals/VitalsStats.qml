pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.modules.iris.components
import qs.modules.iris.style

GridLayout {
    id: root

    property var entries: []
    property real minimumCell: 94 * IrisStyle.density
    property int maxColumns: 3
    columns: Math.max(1, Math.min(root.maxColumns, Math.floor((width + columnSpacing) / (minimumCell + columnSpacing))))
    columnSpacing: Math.round(8 * IrisStyle.density)
    rowSpacing: Math.round(8 * IrisStyle.density)

    Repeater {
        model: root.entries.length
        ColumnLayout {
            id: cell
            required property int index
            readonly property var entry: root.entries[cell.index]
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.minimumWidth: 0
            spacing: Math.round(2 * IrisStyle.density)
            IrisText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                role: IrisText.Meta
                text: cell.entry[0]
                elide: Text.ElideRight
            }
            IrisText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                role: IrisText.Value
                tone: IrisStyle.text
                text: cell.entry[1]
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
        }
    }
}
