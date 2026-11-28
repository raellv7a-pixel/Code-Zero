pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.iris.components
import qs.modules.iris.state
import qs.modules.iris.style
import qs.services
import qs.services.deferred

ColumnLayout {
    id: root
    readonly property real d: IrisStyle.density
    spacing: Math.round(6 * root.d)

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 1
        color: IrisStyle.hairline
    }
    IrisText {
        Layout.fillWidth: true
        role: IrisText.Group
        text: Translation.tr("Subtitles")
    }
    Flow {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: Math.round(4 * root.d)

        AnimeButton {
            text: Translation.tr("Off")
            selected: AnimeWatch.subtitleId <= 0
            onClicked: AnimeWatch.selectSubtitle(0)
        }
        Repeater {
            model: AnimeWatch.subtitles
            AnimeButton {
                required property var modelData
                required property int index
                width: Math.min(parent.width, implicitWidth)
                text: AnimeWatch.subtitleLabel(modelData, index)
                selected: AnimeWatch.subtitleId === Number(modelData.id)
                onClicked: AnimeWatch.selectSubtitle(Number(modelData.id))
            }
        }
        AnimeIcon {
            materialIcon: "add"
            Accessible.name: Translation.tr("Load a subtitle file")
            onClicked: subtitleDialog.open()
        }
    }
    Flow {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: Math.round(5 * root.d)

        Stepper {
            label: Translation.tr("Size")
            value: Translation.tr("%1%").arg(AnimeWatch.subtitleScale)
            onLess: AnimeWatch.setSubtitleScale(AnimeWatch.subtitleScale - 10)
            onMore: AnimeWatch.setSubtitleScale(AnimeWatch.subtitleScale + 10)
        }
        Stepper {
            label: Translation.tr("Sync")
            value: Translation.tr("%1 s").arg((AnimeWatch.subtitleDelay > 0 ? "+" : "") + AnimeWatch.subtitleDelay.toFixed(1))
            resettable: true
            onLess: AnimeWatch.nudgeSubtitleDelay(-0.1)
            onMore: AnimeWatch.nudgeSubtitleDelay(0.1)
            onReset: AnimeWatch.resetSubtitleDelay()
        }
        AnimeIcon {
            materialIcon: "replay_10"
            Accessible.name: Translation.tr("Back 10 seconds")
            onClicked: AnimeWatch.seekBy(-10)
        }
        AnimeButton {
            text: Translation.tr("Skip OP")
            Accessible.name: Translation.tr("Skip 85 seconds")
            onClicked: AnimeWatch.seekBy(85)
        }
    }

    FilePickerDialog {
        id: subtitleDialog
        title: Translation.tr("Load subtitles")
        currentFolder: "file://" + Directories.homePath
        nameFilters: [Translation.tr("Subtitles") + " (*.srt *.ass *.ssa *.vtt *.sub)", Translation.tr("All files") + " (*)"]
        onAccepted: AnimeWatch.addSubtitle(String(selectedFile))
    }

    component AnimeButton: IrisButton {
        quiet: true
        implicitHeight: Math.round(28 * root.d)
        ToolTip.visible: hovered && Accessible.name.length > 0 && Accessible.name !== text
        ToolTip.text: Accessible.name
    }
    component AnimeIcon: IrisIconButton {
        implicitWidth: Math.round(28 * root.d)
        iconSize: Math.round(16 * root.d)
        ToolTip.visible: hovered
        ToolTip.text: Accessible.name
    }
    component Stepper: RowLayout {
        id: stepper
        required property string label
        required property string value
        property bool resettable: false
        signal less()
        signal more()
        signal reset()
        spacing: Math.round(2 * root.d)

        IrisText {
            role: IrisText.Meta
            text: stepper.label
        }
        AnimeIcon {
            materialIcon: "remove"
            Accessible.name: Translation.tr("Less %1").arg(stepper.label)
            onClicked: stepper.less()
        }
        IrisText {
            visible: !stepper.resettable
            role: IrisText.Value
            text: stepper.value
        }
        AnimeButton {
            visible: stepper.resettable
            text: stepper.value
            Accessible.name: Translation.tr("Reset subtitle sync")
            onClicked: stepper.reset()
        }
        AnimeIcon {
            materialIcon: "add"
            Accessible.name: Translation.tr("More %1").arg(stepper.label)
            onClicked: stepper.more()
        }
    }
}
