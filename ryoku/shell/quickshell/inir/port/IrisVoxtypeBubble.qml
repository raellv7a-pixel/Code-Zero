// SPDX-License-Identifier: GPL-3.0-only
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.iris.components
import qs.modules.iris.pieces
import qs.modules.iris.stage
import qs.modules.iris.style
import qs.ryokuPort

ColumnLayout {
    id: root

    property bool contentActive: true
    property real plateRadius: IrisStyle.radiusRow
    signal navigate()

    readonly property real d: IrisStyle.density
    readonly property bool canChange: IrisVoxtype.available && !IrisVoxtype.busy
        && !IrisVoxtype.recording && !IrisVoxtype.transcribing

    enabled: root.contentActive
    spacing: Math.round(10 * root.d)

    // The stage keeps the last card loaded through its close morph and the next open.
    Timer {
        interval: 0
        running: root.contentActive
        onTriggered: IrisVoxtype.refresh()
    }

    CardHeader {
        glyph: IrisPieces.glyphOf("voxtype", "")
        tint: IrisVoxtype.recording ? IrisStyle.danger : IrisPieces.tintOf("voxtype")
        title: Translation.tr("Dictation")
        detail: IrisVoxtype.recording ? Translation.tr("Recording…")
            : IrisVoxtype.transcribing ? Translation.tr("Transcribing…")
            : !IrisVoxtype.available ? Translation.tr("VoxType is not installed.")
            : IrisVoxtype.ready ? Translation.tr("Ready to dictate") : Translation.tr("Dictation is not ready")

        IrisIconButton {
            materialIcon: "refresh"
            enabled: !IrisVoxtype.busy
            Accessible.name: Translation.tr("Refresh dictation status")
            onClicked: IrisVoxtype.refresh()
        }
    }

    ColumnLayout {
        Layout.fillWidth: true
        visible: IrisVoxtype.available
        spacing: Math.round(5 * root.d)

        ChoiceRow {
            label: Translation.tr("Model")
            choices: IrisVoxtype.modelChoices
            current: IrisVoxtype.model
            otherText: IrisVoxtype.model ? IrisVoxtype.model.slice(IrisVoxtype.model.indexOf(":") + 1)
                : Translation.tr("No model selected")
            onPicked: value => IrisVoxtype.selectModel(value)
        }
        SettingRow {
            label: Translation.tr("Shortcut mode")
            settingKey: "hotkey.mode"
        }
        SettingRow {
            label: Translation.tr("Language")
            settingKey: IrisVoxtype.languageKey
        }
        SettingRow {
            label: Translation.tr("Microphone")
            settingKey: "audio.device"
        }
        SettingRow {
            label: Translation.tr("Output")
            settingKey: "output.mode"
        }
        IrisVoxtypeShortcut {
            Layout.fillWidth: true
            enabled: root.canChange
        }
    }

    IrisActionRow {
        Layout.fillWidth: true
        IrisButton {
            Layout.fillWidth: true
            emphasized: IrisVoxtype.recording
            danger: IrisVoxtype.recording
            buttonRadius: root.plateRadius
            enabled: IrisVoxtype.available && !IrisVoxtype.busy && !IrisVoxtype.transcribing
                && (IrisVoxtype.ready || IrisVoxtype.recording)
            text: IrisVoxtype.recording ? Translation.tr("Stop recording") : Translation.tr("Start recording")
            onClicked: {
                // Release the card's exclusive keyboard focus before VoxType sends text.
                root.navigate()
                IrisVoxtype.toggleRecording()
            }
        }
        IrisButton {
            Layout.fillWidth: true
            quiet: true
            buttonRadius: root.plateRadius
            text: Translation.tr("Open in Prism")
            onClicked: {
                root.navigate()
                IrisVoxtype.openSettings()
            }
        }
    }

    component ChoiceRow: RowLayout {
        id: row

        required property string label
        required property var choices
        required property var current
        property string otherText: String(row.current ?? "") || Translation.tr("Not set")
        signal picked(var value)

        Layout.fillWidth: true
        spacing: Math.round(8 * root.d)

        IrisText {
            Layout.preferredWidth: Math.round(106 * root.d)
            text: row.label
            role: IrisText.Label
            elide: Text.ElideRight
        }
        IrisPopupButton {
            Layout.fillWidth: true
            enabled: root.canChange && row.choices.length > 0
            accessibleName: row.label
            options: row.choices
            current: row.current
            otherText: row.otherText
            onPicked: value => row.picked(value)
        }
    }

    component SettingRow: ChoiceRow {
        id: setting
        required property string settingKey
        choices: IrisVoxtype.choices(setting.settingKey)
        current: IrisVoxtype.value(setting.settingKey)
        onPicked: value => IrisVoxtype.set(setting.settingKey, value)
    }
}
