pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core

Column {
    id: root
    property var spec: null
    readonly property var records: spec?.state?.() ?? []
    readonly property bool editable: spec !== null && !spec.locked()
    property int selected: -1
    property var draft: null
    readonly property string validation: draft === null ? "" : (spec.validate?.(draft, selected) ?? "")
    onSpecChanged: cancel()
    spacing: PrismTheme.dp(10)

    function cancel(): void {
        selected = -1;
        draft = null;
    }

    function edit(index: int): void {
        if (!editable) return;
        selected = index;
        draft = index < 0 ? spec.fresh() : (spec.editRecord?.(records[index]) ?? Object.assign({}, records[index]));
    }

    function field(key: string, value: var): void {
        const updated = Object.assign({}, draft);
        if (key === "action" && updated.action !== value) updated.value = "";
        updated[key] = value;
        draft = updated;
    }

    function done(): void {
        if (!editable || !draft || validation) return;
        const next = records.slice();
        const record = spec.prepare?.(Object.assign({}, draft)) ?? draft;
        if (selected < 0) next.push(record);
        else next[selected] = record;
        spec.set(next);
        cancel();
    }

    function remove(index: int): void {
        if (!editable || draft) return;
        const next = records.slice();
        next.splice(index, 1);
        spec.set(next);
    }

    Repeater {
        model: root.records
        delegate: RowLayout {
            id: record
            required property var modelData
            required property int index
            width: root.width
            spacing: PrismTheme.dp(8)

            PrismText {
                Layout.fillWidth: true
                text: root.spec?.readout(record.modelData) ?? ""
                elide: Text.ElideRight
            }
            PrismPill {
                tone: "quiet"
                glyph: "edit"
                text: Translation.tr("Edit")
                enabled: root.editable && root.draft === null
                onClicked: root.edit(record.index)
            }
            PrismPill {
                tone: "quiet"
                glyph: "delete"
                text: Translation.tr("Remove")
                enabled: root.editable && root.draft === null
                onClicked: root.remove(record.index)
            }
        }
    }

    Column {
        width: root.width
        spacing: PrismTheme.dp(8)
        visible: root.draft !== null

        Repeater {
            model: root.spec?.fields ?? []
            delegate: Column {
                id: control
                required property var modelData
                width: root.width
                spacing: PrismTheme.dp(5)
                visible: root.draft !== null && (!modelData.when || modelData.when(root.draft))
                property bool open: false
                readonly property var choices: root.draft === null ? [] : (modelData.choices instanceof Function
                    ? modelData.choices(root.draft) : (modelData.choices ?? []))
                readonly property var value: root.draft?.[modelData.key]
                readonly property bool guided: root.spec?.suggest !== undefined
                readonly property string help: choices.find(option => option.value === value)?.description ?? ""

                PrismText { text: Translation.tr(control.modelData.label) }
                PrismField {
                    visible: control.modelData.kind === "text"
                    width: control.width
                    text: String(control.value ?? "")
                    placeholder: Translation.tr(control.modelData.placeholder ?? "")
                    onEdited: value => root.field(control.modelData.key, value)
                }
                Loader {
                    active: control.modelData.kind === "shortcut" && root.draft !== null
                    width: control.width
                    height: item?.implicitHeight ?? 0
                    sourceComponent: IrisShortcutCapture {
                        chord: String(control.value ?? "")
                        suggested: root.spec.suggest(root.selected)
                        onPicked: value => root.field(control.modelData.key, value)
                    }
                }
                PrismSwitch {
                    visible: control.modelData.kind === "switch"
                    checked: control.value === true
                    onToggled: value => root.field(control.modelData.key, value)
                }
                PrismChoice {
                    visible: control.modelData.kind === "choice"
                    choices: control.choices
                    current: control.guided && !control.value ? Translation.tr("Choose an action.") : control.value
                    room: control.width
                    open: control.open
                    onToggleOpen: control.open = !control.open
                    onPicked: value => root.field(control.modelData.key, value)
                }
                PrismChips {
                    visible: control.modelData.kind === "choice" && control.open
                    width: control.width
                    choices: control.choices
                    current: control.value
                    onPicked: value => {
                        root.field(control.modelData.key, value);
                        control.open = false;
                    }
                }
                PrismText {
                    visible: control.help.length > 0
                    width: control.width
                    wrapMode: Text.Wrap
                    text: Translation.tr(control.help)
                    color: PrismTheme.ink2
                }
            }
        }

        PrismText {
            text: Translation.tr(root.validation)
            visible: text.length > 0 && (!root.spec?.suggest || !!root.draft?.action)
            width: parent.width
            wrapMode: Text.Wrap
        }
    }

    Flow {
        width: root.width
        spacing: PrismTheme.dp(8)
        PrismPill {
            text: Translation.tr(root.spec?.suggest
                ? root.draft === null ? "New shortcut" : root.selected < 0 ? "Add shortcut to draft" : "Update shortcut"
                : root.draft === null ? "Add entry" : "Stage entry")
            enabled_: root.editable && (root.draft === null || !root.validation)
            onClicked: root.draft === null ? root.edit(-1) : root.done()
        }
        PrismPill {
            text: Translation.tr("Cancel")
            tone: "quiet"
            visible: root.draft !== null
            onClicked: root.cancel()
        }
    }
}
