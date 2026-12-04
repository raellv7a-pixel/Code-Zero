import QtQuick
import QtQuick.Controls.Basic
import QtQml.Models
import QtQuick.Layouts

PrismDialog {
    id: hub
    objectName: "shellIntegrations"
    title: qsTr("Style X sidebar")
    width: Math.min(parent ? parent.width - 30 : 680, Math.round(670 * t.density))
    height: Math.min(parent ? parent.height - 44 : 620, Math.round(610 * t.density))
    property string page: "note"
    property string pending: ""
    property string notice: ""
    property bool editing: false
    property var record: null
    property var removeRecord: null
    property string excerpt: ""
    readonly property string linkableId: writer.managed ? writer.id : ""
    readonly property var taskRows: shell.data?.tasks ?? []
    readonly property var rows: page === "note" ? (shell.data?.notes ?? []) : page === "task" ? taskRows : (shell.data?.events ?? [])
    signal noteRequested(var row)
    signal documentRequested(string documentId)
    signal currentNoteRemoved(var row)

    onOpened: { notice = ""; editing = false; removeRecord = null; shell.refresh() }
    closePolicy: pending.length ? Popup.NoAutoClose : Popup.CloseOnEscape

    function rowTitle(row) { return page === "task" ? (row?.content ?? "") : (row?.title ?? "") }
    function formatDate(value) {
        if (!value) return ""
        const date = new Date(value)
        return Number.isNaN(date.getTime()) ? String(value) : Qt.formatDateTime(date, "yyyy-MM-dd HH:mm")
    }
    function parseDate(value) {
        const input = value.trim()
        if (!input.length) return ""
        const m = /^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})$/.exec(input)
        if (!m || +m[1] < 1900) return null
        const date = new Date(+m[1], +m[2] - 1, +m[3], +m[4], +m[5])
        if (date.getFullYear() !== +m[1] || date.getMonth() !== +m[2] - 1 || date.getDate() !== +m[3]
            || date.getHours() !== +m[4] || date.getMinutes() !== +m[5]) return null
        return date.toISOString()
    }
    function openPage(next) { page = next; open() }
    function begin(row) {
        record = row
        notice = ""
        editing = true
        nameField.text = rowTitle(row)
        dateField.text = formatDate(row?.due ?? row?.dateTime ?? "")
        detail.text = page === "note" ? (row?.text ?? "") : (row?.description ?? "")
        category.text = row?.category ?? ""
        const priorityIndex = priority.find(row?.priority || "normal")
        priority.currentIndex = Math.max(0, priorityIndex)
        const recurrenceIndex = recurrence.find(row?.recurrence || "none")
        recurrence.currentIndex = Math.max(0, recurrenceIndex)
        reminder.value = row?.reminderMinutes ?? 0
        done.checked = row?.done ?? false
        linkDocument.checked = !row ? linkableId.length > 0 : !!row.document
        taskLink.value = row?.task ?? ""
        nameField.forceActiveFocus()
        nameField.selectAll()
    }
    function dispatch(op, fields) {
        pending = op
        notice = ""
        shell.call(op, fields)
    }
    function submit() {
        const name = nameField.text.trim()
        if (!name.length) { notice = qsTr("Enter a title first."); return }
        const scheduled = page === "note" ? "" : parseDate(dateField.text)
        if (scheduled === null || (page === "event" && !scheduled.length)) {
            notice = qsTr("Enter a valid local date and time, for example 2026-12-04 14:30.")
            return
        }
        const fields = record ? { id: record.id, rev: record.rev } : ({})
        const document = linkDocument.checked ? (record?.document || linkableId) : ""
        if (page === "note") {
            fields.title = name
            fields.text = detail.text
        } else if (page === "task") {
            fields.content = name
            fields.done = done.checked
            fields.due = scheduled
            fields.document = document
            fields.excerpt = document ? (record?.excerpt ?? excerpt) : ""
        } else {
            fields.title = name
            fields.dateTime = scheduled
            fields.description = detail.text
            fields.category = category.text.trim()
            fields.priority = priority.currentText
            fields.reminderMinutes = reminder.value
            fields.recurrence = recurrence.currentText
            fields.document = document
            fields.task = taskLink.value
        }
        dispatch(page + (record ? ".update" : ".create"), fields)
    }
    Connections {
        target: shell
        function onFinished(op, payload) {
            if (!hub.pending.length || op !== hub.pending) return
            hub.pending = ""
            if (payload?.ok !== true) {
                hub.notice = payload?.error || qsTr("The sidebar could not save this change.")
                return
            }
            if (op === "note.delete" && hub.removeRecord)
                hub.currentNoteRemoved(hub.removeRecord)
            hub.removeRecord = null
            hub.editing = false
            hub.notice = qsTr("Saved to the Style X sidebar.")
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 9
        RowLayout {
            Layout.fillWidth: true
            enabled: !hub.pending.length && !hub.editing && !hub.removeRecord
            Repeater {
                model: [ { key: "note", label: qsTr("Notes") }, { key: "task", label: qsTr("Tasks") }, { key: "event", label: qsTr("Calendar") } ]
                delegate: PrismButton {
                    required property var modelData
                    objectName: "sidebar-" + modelData.key
                    text: modelData.label
                    Accessible.selectable: true
                    selected: hub.page === modelData.key
                    Layout.fillWidth: true
                    onClicked: { hub.page = modelData.key; hub.notice = "" }
                }
            }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: hub.t.line }
        PrismLabel {
            visible: !shell.available
            text: shell.status || qsTr("Style X sidebar is disconnected. You can still write and save documents.")
            secondary: true
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
        }
        PrismLabel { visible: !!hub.notice; text: hub.notice; Layout.fillWidth: true; wrapMode: Text.WordWrap; color: hub.t.accentInk }
        ListView {
            id: list
            objectName: "sidebarRecords"
            visible: !hub.editing && !hub.removeRecord
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: hub.rows
            spacing: 5
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                id: row
                required property var modelData
                required property int index
                width: ListView.view.width
                height: Math.max(details.implicitHeight + 16, Math.round(66 * hub.t.density))
                color: hub.t.toolbar
                radius: hub.t.radius
                readonly property bool focusWithin: doneBox.activeFocus || writeButton.activeFocus
                    || documentButton.activeFocus || editButton.activeFocus || actionsButton.activeFocus
                onFocusWithinChanged: {
                    if (focusWithin) list.positionViewAtIndex(index, ListView.Contain)
                }
                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 5
                    CheckBox {
                        id: doneBox
                        visible: hub.page === "task"
                        enabled: shell.available && !hub.pending.length
                        checked: row.modelData.done ?? false
                        Accessible.name: qsTr("Done: %1").arg(hub.rowTitle(row.modelData))
                        onToggled: hub.dispatch("task.update", { id: row.modelData.id, rev: row.modelData.rev, done: checked })
                    }
                    ColumnLayout {
                        id: details
                        Layout.fillWidth: true
                        spacing: 3
                        PrismLabel { text: hub.rowTitle(row.modelData); Layout.fillWidth: true; font.weight: Font.DemiBold }
                        PrismLabel {
                            text: hub.page === "note" ? (row.modelData.text || "").split("\n")[0]
                                : [hub.formatDate(row.modelData.due || row.modelData.dateTime), row.modelData.excerpt || row.modelData.category || ""].filter(Boolean).join(" · ")
                            visible: text.length > 0
                            Layout.fillWidth: true; secondary: true; size: 11
                        }
                    }
                    PrismButton {
                        id: writeButton
                        text: qsTr("Write")
                        hint: qsTr("Open note in the editor")
                        Accessible.name: qsTr("Write: %1").arg(hub.rowTitle(row.modelData))
                        visible: hub.page === "note" && shell.available
                        enabled: !hub.pending.length
                        onClicked: { hub.close(); hub.noteRequested(row.modelData) }
                    }
                    PrismButton {
                        id: documentButton
                        text: "↗"
                        hint: qsTr("Open linked document")
                        Accessible.name: qsTr("Open linked document for %1").arg(hub.rowTitle(row.modelData))
                        visible: !!row.modelData.document
                        onClicked: { hub.close(); hub.documentRequested(row.modelData.document) }
                    }
                    PrismButton {
                        id: editButton
                        text: qsTr("Edit…")
                        Accessible.name: qsTr("Edit %1").arg(hub.rowTitle(row.modelData))
                        visible: !row.modelData.readOnly && hub.page !== "note"
                        enabled: shell.available && !hub.pending.length
                        onClicked: hub.begin(row.modelData)
                    }
                    PrismButton {
                        id: actionsButton
                        text: "⋯"
                        hint: qsTr("Actions for %1").arg(hub.rowTitle(row.modelData))
                        visible: !row.modelData.readOnly
                        enabled: shell.available && !hub.pending.length
                        onClicked: rowActions.popup(actionsButton, 0, height)
                        Menu {
                            id: rowActions
                            MenuItem { text: qsTr("Edit…"); onTriggered: hub.begin(row.modelData) }
                            MenuItem { text: qsTr("Delete…"); onTriggered: { hub.removeRecord = row.modelData; hub.notice = "" } }
                        }
                    }
                    PrismLabel { visible: row.modelData.readOnly ?? false; text: qsTr("Read only"); secondary: true; size: 11 }
                }
            }
            PrismLabel {
                anchors.centerIn: parent
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                visible: list.count === 0
                text: hub.page === "note" ? qsTr("No shared notes") : hub.page === "task" ? qsTr("No shared tasks") : qsTr("No calendar events")
                secondary: true
            }
        }
        PrismScrollView {
            id: form
            visible: hub.editing
            Layout.fillWidth: true
            Layout.fillHeight: true
            enabled: !hub.pending.length
            ColumnLayout {
                width: form.availableWidth
                spacing: 8
                PrismField { id: nameField; objectName: "sidebarRecordTitle"; Layout.fillWidth: true; placeholderText: hub.page === "task" ? qsTr("Task description") : qsTr("Title") }
                PrismField {
                    id: dateField
                    objectName: "sidebarRecordDate"
                    Layout.fillWidth: true
                    visible: hub.page !== "note"
                    Accessible.name: hub.page === "task" ? qsTr("Due date") : qsTr("Start date")
                    placeholderText: hub.page === "task" ? qsTr("Due, optional · YYYY-MM-DD HH:mm") : qsTr("Starts · YYYY-MM-DD HH:mm")
                }
                TextArea {
                    id: detail
                    Layout.fillWidth: true
                    Layout.preferredHeight: 94
                    visible: hub.page !== "task"
                    placeholderText: hub.page === "note" ? qsTr("Note text") : qsTr("Event description, optional")
                    Accessible.name: placeholderText
                    Accessible.description: ""
                    Accessible.multiLine: true
                    Keys.onTabPressed: nextItemInFocusChain().forceActiveFocus(Qt.TabFocusReason)
                    wrapMode: TextEdit.Wrap
                    color: hub.t.railInk
                    placeholderTextColor: hub.t.muted
                    font.family: hub.t.fontUi
                    font.pixelSize: Math.round(13 * hub.t.scale)
                    textFormat: TextEdit.PlainText
                    background: Rectangle { color: hub.t.raised; radius: hub.t.radius; border.color: detail.activeFocus ? hub.t.accent : hub.t.line }
                }
                CheckBox { id: done; visible: hub.page === "task"; text: qsTr("Completed") }
                CheckBox {
                    id: linkDocument
                    visible: hub.page !== "note" && (hub.linkableId.length > 0 || !!hub.record?.document)
                    text: hub.record?.document ? qsTr("Keep the linked document") : qsTr("Link the current document")
                }
                PrismLabel {
                    Layout.fillWidth: true
                    visible: hub.page === "task" && linkDocument.checked && !!hub.excerpt && !hub.record?.excerpt
                    text: qsTr("Selected text will be attached as an excerpt.")
                    secondary: true; wrapMode: Text.WordWrap
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    visible: hub.page === "event"
                    PrismField { id: category; Layout.fillWidth: true; placeholderText: qsTr("Category, optional") }
                    RowLayout {
                        Layout.fillWidth: true
                        PrismLabel { text: qsTr("Priority"); Layout.fillWidth: true }
                        ComboBox { id: priority; Accessible.name: qsTr("Priority"); model: ["normal", "low", "high"] }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        PrismLabel { text: qsTr("Repeat"); Layout.fillWidth: true }
                        ComboBox { id: recurrence; Accessible.name: qsTr("Repeat"); model: ["none", "daily", "weekly", "monthly", "yearly"] }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        PrismLabel { text: qsTr("Reminder · minutes before"); Layout.fillWidth: true; wrapMode: Text.WordWrap }
                        SpinBox {
                            id: reminder
                            Accessible.name: qsTr("Reminder minutes before event")
                            from: 0
                            to: 10080
                            editable: true
                            Binding {
                                target: reminder.contentItem.Accessible
                                property: "name"
                                value: reminder.Accessible.name
                            }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        PrismLabel { text: qsTr("Linked task"); Layout.fillWidth: true }
                        PrismButton {
                            id: taskLink
                            property var value: ""
                            readonly property var match: hub.taskRows.find(row => row.id === value)
                            text: match?.content || (value ? qsTr("Unavailable task") : qsTr("None"))
                            Accessible.name: qsTr("Linked task: %1").arg(text)
                            Layout.maximumWidth: 230
                            onClicked: linkedTasks.popup(taskLink, 0, height)
                            Menu {
                                id: linkedTasks
                                MenuItem { text: qsTr("None"); onTriggered: taskLink.value = "" }
                                Instantiator {
                                    onObjectAdded: (index, item) => linkedTasks.insertItem(index + 1, item)
                                    onObjectRemoved: (index, item) => linkedTasks.removeItem(item)
                                    model: hub.taskRows
                                    delegate: MenuItem {
                                        required property var modelData
                                        text: modelData.content
                                        onTriggered: taskLink.value = modelData.id
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        ColumnLayout {
            visible: !!hub.removeRecord
            Layout.fillWidth: true
            Layout.fillHeight: true
            PrismLabel {
                text: qsTr("Delete “%1” from the Style X sidebar? This also removes it from the other sidebar views.").arg(hub.rowTitle(hub.removeRecord))
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
            }
            Item { Layout.fillHeight: true }
        }
        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            PrismButton {
                text: hub.editing || hub.removeRecord ? qsTr("Cancel") : qsTr("Close")
                enabled: !hub.pending.length
                onClicked: {
                    if (hub.editing || hub.removeRecord) { hub.editing = false; hub.removeRecord = null; hub.notice = "" }
                    else hub.close()
                }
            }
            PrismButton { visible: !hub.editing && !hub.removeRecord; text: qsTr("Refresh"); enabled: !hub.pending.length; onClicked: shell.refresh() }
            PrismButton {
                objectName: "sidebarPrimaryAction"
                text: hub.pending.length ? qsTr("Working…") : hub.editing ? qsTr("Save") : hub.removeRecord ? qsTr("Delete")
                    : hub.page === "note" ? qsTr("New note") : hub.page === "task" ? qsTr("New task") : qsTr("New event")
                tone: hub.removeRecord ? "danger" : "solid"
                enabled: shell.available && !hub.pending.length
                onClicked: {
                    if (hub.editing) hub.submit()
                    else if (hub.removeRecord) hub.dispatch(hub.page + ".delete", { id: hub.removeRecord.id, rev: hub.removeRecord.rev })
                    else hub.begin(null)
                }
            }
        }
    }
}
