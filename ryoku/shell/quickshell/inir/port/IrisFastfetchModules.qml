pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core

Column {
    id: root
    property var spec: null
    readonly property var settings: IrisFastfetchSettings
    readonly property var entries: settings.draft?.rows ?? []
    readonly property bool editable: !settings.blocked && !settings.compositionLocked
    readonly property var choices: settings.catalog.map(entry => ({ value: entry[0], label: entry[1] }))
    property bool adding: false
    spacing: PrismTheme.dp(8)

    PrismText {
        visible: root.settings.compositionLocked || (root.settings.ready && root.entries.length === 0)
        width: root.width
        color: PrismTheme.ink2
        wrapMode: Text.Wrap
        text: Translation.tr(root.settings.compositionLocked
            ? "This style draws its own composition in the terminal, so its rows cannot be edited here."
            : "No rows. Add an information module, section header, spacer or swatches.")
    }

    Repeater {
        model: root.entries.length
        delegate: ColumnLayout {
            id: record
            required property int index
            width: root.width
            spacing: PrismTheme.dp(5)
            readonly property var entry: root.entries[index]
            readonly property string field: entry?.kind === "module" ? "key" : ["tagline", "header"].includes(entry?.kind) ? "text" : ""

            RowLayout {
                Layout.fillWidth: true
                spacing: PrismTheme.dp(7)

                PrismText {
                    Layout.fillWidth: true
                    text: Translation.tr(record.entry?.label || record.entry?.kind || "")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: record.entry?.enabled === true ? PrismTheme.ink : PrismTheme.ink2
                }
                PrismSwitch {
                    checked: record.entry?.enabled === true
                    enabled: root.editable
                    Accessible.name: Translation.tr("Enable readout row")
                    onToggled: value => root.settings.editModule(record.index, "enabled", value)
                }
                PrismPill {
                    glyph: "arrow_upward"
                    tone: "quiet"
                    enabled_: root.editable && record.index > 0
                    Accessible.name: Translation.tr("Move row up")
                    onClicked: root.settings.moveModule(record.index, -1)
                }
                PrismPill {
                    glyph: "arrow_downward"
                    tone: "quiet"
                    enabled_: root.editable && record.index < root.entries.length - 1
                    Accessible.name: Translation.tr("Move row down")
                    onClicked: root.settings.moveModule(record.index, 1)
                }
                PrismPill {
                    glyph: "delete"
                    tone: "quiet"
                    enabled_: root.editable
                    Accessible.name: Translation.tr("Remove row")
                    onClicked: root.settings.removeModule(record.index)
                }
            }

            PrismField {
                Layout.fillWidth: true
                visible: record.field.length > 0
                enabled: root.editable
                text: record.entry?.[record.field] ?? ""
                placeholder: Translation.tr(record.field === "key" ? "Module label" : "Row text")
                onCommitted: value => root.settings.editModule(record.index, record.field, value)
            }
        }
    }

    PrismPill {
        visible: root.settings.ready && !root.settings.compositionLocked
        text: Translation.tr(root.adding ? "Close catalog" : "Add a row")
        glyph: root.adding ? "close" : "add"
        enabled_: root.editable
        onClicked: root.adding = !root.adding
    }

    PrismChips {
        width: root.width
        visible: root.adding && root.editable
        choices: root.choices
        current: ""
        onPicked: value => {
            root.settings.addModule(value);
            root.adding = false;
        }
    }
}
