pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.modules.iris.components
import qs.modules.iris.style
import "Format.js" as Fmt

RowLayout {
    id: root

    required property string firstLabel
    required property string secondLabel
    property var first: null
    property var second: null

    spacing: Math.round(8 * IrisStyle.density)
    Repeater {
        model: 2
        ColumnLayout {
            id: metric
            required property int index
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.minimumWidth: 0
            spacing: Math.round(2 * IrisStyle.density)
            IrisText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                role: IrisText.Meta
                text: metric.index === 0 ? root.firstLabel : root.secondLabel
                elide: Text.ElideRight
            }
            IrisText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                role: IrisText.Metric
                font.pixelSize: Math.max(IrisStyle.typeBody, Math.min(IrisStyle.typeDisplay, Math.floor(width / 8)))
                text: Fmt.rate(metric.index === 0 ? root.first : root.second)
                elide: Text.ElideRight
            }
        }
    }
}
