import QtQuick
import QtQuick.Controls.Basic
import QtQml.Models
import QtQuick.Layouts
import QtQuick.Dialogs as Native

PrismDialog {
    id: prefs
    objectName: "writerSettings"
    title: qsTr("Settings")
    width: Math.min(parent ? parent.width - 32 : 560, Math.round(560 * t.density))
    height: Math.min(parent ? parent.height - 44 : 680, Math.round(680 * t.density))
    readonly property int gap: Math.round(12 * t.density)

    component Section: PrismLabel {
        Layout.fillWidth: true
        Layout.topMargin: 9
        size: 11
        font.letterSpacing: 1.3
        font.weight: Font.DemiBold
        secondary: true
    }
    component PreferenceSwitch: CheckBox {
        id: toggle
        required property string key
        property bool initial: false
        checked: writer.settings[key] ?? initial
        onToggled: writer.setting(key, checked)
        Layout.fillWidth: true
        font.family: prefs.t.fontUi
        font.pixelSize: Math.round(13 * prefs.t.scale)
        contentItem: PrismLabel {
            text: toggle.text
            leftPadding: toggle.indicator.width + toggle.spacing
            verticalAlignment: Text.AlignVCenter
        }
    }
    component PreferenceNumber: RowLayout {
        id: option
        required property string label
        required property string key
        property int minimum: 0
        property int maximum: 10000
        property int initial: 0
        property string suffix: ""
        property int step: 1
        Layout.fillWidth: true
        PrismLabel { text: option.label; Layout.fillWidth: true; wrapMode: Text.WordWrap }
        SpinBox {
            id: integer
            objectName: option.key + "Setting"
            Accessible.name: option.label
            Binding { target: integer.contentItem.Accessible; property: "name"; value: option.label }
            editable: true
            from: option.minimum
            to: option.maximum
            stepSize: option.step
            value: writer.settings[option.key] ?? option.initial
            onValueModified: writer.setting(option.key, value)
            font.family: prefs.t.fontUi
            font.pixelSize: Math.round(13 * prefs.t.scale)
            Layout.preferredWidth: Math.round(112 * prefs.t.density)
        }
        PrismLabel { text: option.suffix; visible: text.length > 0; secondary: true; size: 11; Layout.minimumWidth: visible ? 30 : 0 }
    }

    ScrollView {
        id: scrolling
        anchors.fill: parent
        clip: true
        contentWidth: availableWidth
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ColumnLayout {
            width: scrolling.availableWidth - 5
            spacing: Math.round(7 * prefs.t.density)
            Section { text: qsTr("APPEARANCE") }
            PreferenceSwitch { objectName: "followStyleX"; key: "followTheme"; text: qsTr("Follow the Style X theme"); initial: true }
            PrismLabel {
                Layout.fillWidth: true
                text: theme.tokens.active ? qsTr("Using the live Style X snapshot.") : qsTr("Using the built-in Writer palette.")
                secondary: true
                size: 12
                wrapMode: Text.WordWrap
            }
            RowLayout {
                Layout.fillWidth: true
                PrismField {
                    id: fontName
                    objectName: "writingFont"
                    Layout.fillWidth: true
                    Accessible.name: placeholderText
                    placeholderText: qsTr("Writing font (theme default)")
                    text: writer.settings.font ?? ""
                    onEditingFinished: writer.setting("font", text.trim())
                }
                PrismButton { text: qsTr("Choose…"); onClicked: fonts.open() }
                PrismButton { text: qsTr("Reset"); onClicked: { writer.setting("font", ""); fontName.text = "" } }
            }
            PreferenceNumber { key: "size"; label: qsTr("Writing font size"); initial: 17; minimum: 10; maximum: 40; suffix: qsTr("px") }
            PreferenceNumber { key: "width"; label: qsTr("Writing column width"); initial: 690; minimum: 320; maximum: 1200; step: 10; suffix: qsTr("px") }
            PreferenceSwitch { key: "wrap"; text: qsTr("Wrap long lines"); initial: true }
            PreferenceSwitch { key: "focusTypewriter"; text: qsTr("Center the caret vertically in focus mode") }

            Section { text: qsTr("FILES AND RECOVERY") }
            PrismLabel { text: qsTr("Folder for new library documents"); Layout.fillWidth: true }
            RowLayout {
                Layout.fillWidth: true
                PrismField {
                    objectName: "documentsDirectory"
                    Layout.fillWidth: true
                    Accessible.name: qsTr("Folder for new library documents")
                    text: writer.settings.directory ?? ""
                    placeholderText: qsTr("Default documents folder")
                    onEditingFinished: writer.setting("directory", text.trim())
                }
                PrismButton { text: qsTr("Choose…"); onClicked: directoryDialog.open() }
            }
            PreferenceSwitch { key: "autosave"; text: qsTr("Save managed documents automatically"); initial: true }
            PreferenceNumber { key: "saveInterval"; label: qsTr("Automatic save interval"); minimum: 5; maximum: 600; initial: 20; suffix: qsTr("s") }
            PreferenceSwitch { key: "history"; text: qsTr("Keep local document versions"); initial: true }
            PreferenceNumber { key: "retention"; label: qsTr("Maximum versions per document"); minimum: 1; maximum: 100; initial: 20 }

            Section { text: qsTr("PROOFREADING") }
            PreferenceSwitch { key: "spell"; text: qsTr("Check spelling with local dictionaries"); initial: true }
            RowLayout {
                Layout.fillWidth: true
                PrismField {
                    id: languageCode
                    objectName: "proofreadingLanguage"
                    Layout.fillWidth: true
                    text: writer.settings.language ?? ""
                    placeholderText: qsTr("Dictionary language (for example en_US)")
                    onEditingFinished: writer.setting("language", text.trim())
                }
                PrismButton {
                    id: languages
                    text: qsTr("Installed")
                    visible: writer.languages.length > 0
                    onClicked: languageMenu.popup(languages, 0, languages.height)
                    Menu {
                        id: languageMenu
                        Instantiator {
                            onObjectAdded: (index, item) => languageMenu.insertItem(index, item)
                            onObjectRemoved: (index, item) => languageMenu.removeItem(item)
                            model: writer.languages
                            delegate: MenuItem {
                                required property string modelData
                                text: modelData
                                onTriggered: { writer.setting("language", modelData); languageCode.text = modelData }
                            }
                        }
                    }
                }
            }
            PrismLabel {
                Layout.fillWidth: true
                visible: writer.settings.spell && !writer.spellAvailable
                text: qsTr("No local dictionary is available for this language.")
                secondary: true
                wrapMode: Text.WordWrap
            }

            Section { text: qsTr("STATISTICS AND GOALS") }
            PreferenceSwitch { key: "stats"; text: qsTr("Show document and selection counts"); initial: true }
            PreferenceSwitch { key: "track"; text: qsTr("Track writing activity on this device"); initial: true }
            PreferenceNumber { key: "idle"; label: qsTr("Pause activity after inactivity"); minimum: 5; maximum: 600; initial: 30; suffix: qsTr("s") }
            PreferenceNumber { key: "goalWords"; label: qsTr("Document goal in words (0 turns it off)"); maximum: 1000000; step: 100 }
            PreferenceNumber { key: "goalDaily"; label: qsTr("Daily new-word goal (0 turns it off)"); maximum: 100000; step: 100 }
            PreferenceNumber { key: "goalMinutes"; label: qsTr("Daily time goal (0 turns it off)"); maximum: 1440; suffix: qsTr("min") }
        }
    }
    footer: Item {
        implicitHeight: closeSettings.implicitHeight + 2 * prefs.gap
        PrismButton {
            id: closeSettings
            text: qsTr("Done")
            tone: "solid"
            anchors.right: parent.right
            anchors.rightMargin: prefs.padding
            anchors.verticalCenter: parent.verticalCenter
            onClicked: prefs.close()
        }
    }
    Native.FontDialog {
        id: fonts
        onAccepted: { writer.setting("font", selectedFont.family); fontName.text = selectedFont.family }
    }
    Native.FolderDialog {
        id: directoryDialog
        onAccepted: writer.setting("directory", selectedFolder)
    }
}
