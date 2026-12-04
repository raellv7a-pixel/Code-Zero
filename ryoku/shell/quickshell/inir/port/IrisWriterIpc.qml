pragma ComponentBehavior: Bound
import QtQml
import Quickshell
import Quickshell.Io
import qs.services
import "WriterRecords.js" as WriterRecords

Scope {
    id: root

    IpcHandler {
        id: ipc
        target: "xwriter"
        signal changed(string reason)

        function request(operation: string, json: string): string {
            return root.request(operation, json)
        }
    }
    readonly property bool ready: Notepad.writerReady && Todo.writerReady && Events.writerReady && CalendarSync.ready
    onReadyChanged: {
        queueChange()
        if (ready) Qt.callLater(() => Events.checkDueEvents())
    }

    function queueChange() { Qt.callLater(announceChange) }
    function announceChange() { ipc.changed("sidebar") }

    function view(): var {
        const notes = Notepad.tabs.map(row => ({ id: row.id, rev: row.rev, title: row.title, text: row.text }))
        const tasks = Todo.list.map(row => ({
            id: row.id, rev: row.rev, content: row.content, done: !!row.done,
            due: row.due ?? "", document: row.document ?? "", excerpt: row.excerpt ?? ""
        }))
        const events = Events.list.map(row => Object.assign({}, row, { document: row.document ?? "", task: row.task ?? "" }))
        if (CalendarSync.enabled) {
            for (const row of CalendarSync.events) {
                events.push(Object.assign({}, row, { id: "ics:" + JSON.stringify([row.sourceId, row.uid || row.title, row.startDate]),
                              rev: 1, dateTime: row.startDate, document: "", task: "", readOnly: true }))
            }
        }
        return { notes, tasks, events }
    }

    // All writes delegate to the sidebar service that owns the canonical file.
    function request(operation: string, json: string): string {
        if (!ready) return JSON.stringify({ version: 1, ok: false, error: "Sidebar data is not ready" })
        try {
            if (operation === "snapshot") return JSON.stringify({ version: 1, ok: true, data: view() })
            const match = /^(note|task|event)\.(create|update|delete)$/.exec(operation)
            if (!match) throw new Error("Unknown sidebar operation")
            const fields = JSON.parse(json)
            const kind = match[1], action = match[2]
            let item
            switch (kind) {
            case "note":
                item = WriterRecords.mutate(kind, action, fields, Notepad.tabs,
                    values => Notepad.writerNew(values), rows => Notepad.writerCommit(rows))
                break
            case "task":
                item = WriterRecords.mutate(kind, action, fields, Todo.list,
                    values => Todo.writerNew(values), rows => Todo.writerCommit(rows))
                break
            case "event":
                item = WriterRecords.mutate(kind, action, fields, Events.list,
                    values => Events.writerNew(values), (rows, verb, row) => {
                        if (verb !== "delete" && row.task && !Todo.list.some(task => task.id === row.task)
                            && (verb === "create" || row.task !== Events.list.find(event => event.id === row.id)?.task))
                            throw new Error("Linked task no longer exists")
                        return Events.writerCommit(rows, verb, row)
                    })
                break
            }
            return JSON.stringify({ version: 1, ok: true, item, data: view() })
        } catch (error) {
            return JSON.stringify({ version: 1, ok: false, error: error.message, data: view() })
        }
    }

    Connections {
        target: Notepad
        function onTabsChanged() { root.queueChange() }
    }
    Connections {
        target: Todo
        function onListChanged() { root.queueChange() }
    }
    Connections {
        target: CalendarSync
        function onEventsChanged() { root.queueChange() }
        function onEnabledChanged() { root.queueChange() }
    }
    Connections {
        target: Events
        function onListChanged() { root.queueChange() }
        function onEventTriggered(event) { root.deliver(event, 0) }
        function onReminderTriggered(event, minutesBefore) { root.deliver(event, minutesBefore) }
    }

    function linkedDocument(event) {
        return event.document || (event.task ? Todo.list.find(row => row.id === event.task)?.document : "")
    }

    function deliver(event, minutesBefore) {
        const document = linkedDocument(event)
        const title = event.title || qsTr("Calendar reminder")
        const body = minutesBefore ? qsTr("Starts in %1 min").arg(minutesBefore) : (event.description || "")
        const args = ["notify-send", "--app-name=Style X", "--icon=x-office-calendar"]
        if (!WriterRecords.documentId(document)) {
            Quickshell.execDetached([...args, "--", title, body])
            return
        }
        const process = notificationAction.createObject(root, {
            document, eventId: event.id, scheduledAt: Date.parse(event.dateTime),
            command: [...args, "--action=open=" + qsTr("Open document"), "--", title, body]
        })
        process.running = true
    }

    Component {
        id: notificationAction
        Process {
            id: notifier
            required property string document
            required property int eventId
            required property double scheduledAt
            stdout: StdioCollector { id: action }
            onExited: (code, status) => {
                if (code === 0 && action.text.trim() === "open") {
                    const current = Events.list.find(event => event.id === notifier.eventId)
                    if (current && Date.parse(current.dateTime) === notifier.scheduledAt
                        && root.linkedDocument(current) === notifier.document)
                        Quickshell.execDetached(["xwriter", "--document", notifier.document])
                }
                destroy()
            }
        }
    }
}
