import QtQuick
import QtQuick.Controls.Basic
import QtQml.Models
import QtQuick.Layouts
import QtQuick.Dialogs as Native

ApplicationWindow {
    id: window
    objectName: "xWriterWindow"
    width: 1260
    height: 810
    minimumWidth: 680
    minimumHeight: 470
    visible: true
    title: (writer.dirty ? "• " : "") + (writer.title || qsTr("Untitled")) + " — X Writer"
    color: t.rail
    readonly property var t: theme.tokens
    readonly property int unit: Math.round(12 * t.density)
    property bool focusMode: false
    property bool libraryOpen: true
    property bool inspectorOpen: true
    property string compactPanel: "library"
    property bool mayClose: false
    property var pendingLeave: null
    property var confirmation: null
    property string noteNotice: ""
    property string saveNotice: ""
    property bool savingNote: false
    property var noteSaved: null
    readonly property bool noteMode: !!writer.noteId
    readonly property bool hasModal: guards.visible || confirm.visible || templates.visible || settings.visible || integrations.visible
        || metadata.visible || linkDialog.visible || drafts.visible || versionDialog.visible || shortcuts.visible
        || openFile.visible || exportFile.visible
    readonly property bool compact: width < 980 * t.density
    readonly property bool leftVisible: libraryOpen && !focusMode && (!compact || compactPanel === "library" || !inspectorOpen)
    readonly property bool rightVisible: inspectorOpen && !focusMode && (!compact || compactPanel === "inspector" || !libraryOpen)
    readonly property real zoomPercent: writer.settings.zoom ?? 100
    readonly property int editorCharacterCount: (writer.selectionStats?.characters ?? 0) || (writer.stats?.characters ?? 0)
    readonly property string displayFormat: noteMode ? qsTr("SIDEBAR NOTE") : writer.fileFormat === "markdown" ? qsTr("MARKDOWN")
        : writer.fileFormat === "text" ? qsTr("PLAIN TEXT") : qsTr("RICH TEXT")

    palette.window: t.rail
    palette.windowText: t.railInk
    palette.base: t.raised
    palette.text: t.railInk
    palette.button: t.raised
    palette.buttonText: t.railInk
    palette.highlight: t.accent
    palette.highlightedText: t.onAccent
    palette.placeholderText: t.muted
    font.family: t.fontUi
    font.pixelSize: Math.round(13 * t.scale)

    Binding { target: theme; property: "follow"; value: writer.settings.followTheme ?? true }
    onHasModalChanged: Qt.callLater(syncActivity)
    onActiveChanged: {
        syncActivity()
        if (active && noteMode) shell.refresh()
    }
    onClosing: closeEvent => {
        if (mayClose || (!writer.dirty && !savingNote)) return
        closeEvent.accepted = false
        guard(function (discard) {
            if (discard) writer.abandon()
            window.mayClose = true
            Qt.callLater(function () { window.close() })
            return true
        })
    }
    Component.onCompleted: Qt.callLater(function () { editor.focusEditor(); window.syncActivity() })

    function d(n) { return Math.round(n * t.density) }
    function toggleRail(panel) {
        if (panel === "library") {
            libraryOpen = !leftVisible
            compactPanel = libraryOpen ? "library" : ""
            if (compact && !libraryOpen) inspectorOpen = false
        } else {
            inspectorOpen = !rightVisible
            compactPanel = inspectorOpen ? "inspector" : ""
            if (compact && !inspectorOpen) libraryOpen = false
        }
    }
    function syncActivity() { writer.startActivity(active && editor.edit.activeFocus && !hasModal) }
    function setFocusMode(next) {
        focusMode = next
        if (next) editor.hideFind()
        else editor.focusEditor()
    }
    function zoom(step) { writer.setting("zoom", Math.min(200, Math.max(60, zoomPercent + step))); editor.focusEditor() }
    function currentRow() { return writer.currentMetadata }
    function finishSwitch(callback, discard) {
        let ok
        writer.setDiscardOnSwitch(discard === true)
        try { ok = callback(discard === true) }
        finally { writer.setDiscardOnSwitch(false) }
        if (ok !== false && !mayClose) {
            noteNotice = ""
            saveNotice = ""
            if (!hasModal) editor.focusEditor()
        }
        return ok
    }
    function guard(callback) {
        if (savingNote) { saveNotice = qsTr("Wait for the sidebar save to finish."); return }
        if (!writer.dirty) { finishSwitch(callback); return }
        pendingLeave = callback
        guards.open()
    }
    function confirmAction(titleText, description, acceptText, callback, onCancel) {
        confirmation = { title: titleText, detail: description, label: acceptText, action: callback, cancel: onCancel }
        confirm.open()
    }
    function runConfirmation(accepted) {
        const info = confirmation
        confirmation = null
        if (!info) return
        if (accepted) info.action()
        else if (info.cancel) info.cancel()
    }
    function save(after) {
        saveNotice = ""
        if (noteMode) {
            if (!shell.available || savingNote) {
                saveNotice = qsTr("Connect to the Style X sidebar to save this note, or export a copy.")
                return
            }
            savingNote = true
            noteSaved = after || null
            shell.call("note.update", { id: writer.noteId, rev: Number(writer.noteRevision), title: writer.title,
                           text: editor.edit.getText(0, editor.edit.length) })
            return
        }
        const write = function (allowConversion) {
            if (writer.save(allowConversion === true)) {
                if (after) finishSwitch(after)
                else editor.focusEditor()
            } else {
                saveNotice = writer.status || qsTr("The document could not be saved. Your edits are still open.")
            }
        }
        if (writer.requiresSaveConsent) {
            const markdown = writer.fileFormat === "markdown"
            confirmAction(markdown ? qsTr("Save as Markdown?") : qsTr("Replace original HTML?"),
                markdown
                    ? qsTr("Visual formatting is converted to Markdown. Some formatting and features of the original Markdown may change. You can export a separate copy instead.")
                    : qsTr("Only text and supported formatting are kept. The original HTML may contain images or styles that will be lost. You can export a separate copy instead."),
                markdown ? qsTr("Save Markdown") : qsTr("Replace HTML"), function () { write(true) })
        } else {
            write(false)
        }
    }
    function exportTo(url, adopt) {
        const path = url.toString().split(/[?#]/)[0].toLowerCase()
        const txt = path.endsWith(".txt")
        const md = path.endsWith(".md") || path.endsWith(".markdown")
        const write = function () {
            if (writer.saveAs(url, adopt)) { saveNotice = ""; editor.focusEditor() }
            else saveNotice = writer.status || qsTr("The copy could not be exported.")
        }
        if ((txt && writer.rich) || md) {
            confirmAction(txt ? qsTr("Export plain text?") : qsTr("Export Markdown?"),
                txt ? qsTr("Plain text keeps the words but drops visual formatting and links. The original is not overwritten.")
                    : qsTr("Some formatting may not survive conversion to Markdown. The original is not overwritten."),
                adopt ? qsTr("Save as…") : qsTr("Export copy"), write)
        } else {
            write()
        }
    }
    function selectManaged(id) {
        if (!id || (id === writer.id && !noteMode)) { editor.focusEditor(); return }
        guard(function () { return writer.openManaged(id) })
    }
    function selectNote(row) {
        if (row.id === writer.noteId) { editor.focusEditor(); return }
        guard(function () { return writer.note(row.title, row.text, row.id, String(row.rev)) })
    }
    function details(row) {
        if (noteMode || !writer.id) return
        const current = row ?? currentRow()
        metadata.name = writer.title
        metadata.collection = current?.collection ?? ""
        const tags = current?.tags
        metadata.tags = typeof tags === "string" ? tags : (tags ?? []).join(", ")
        metadata.favorite = current?.favorite ?? false
        metadata.open()
    }
    function trashRow(row) {
        if (row.trashed) { writer.trash(row.id, false); return }
        confirmAction(qsTr("Move to Trash?"), qsTr("Move “%1” to the library’s Trash? You can restore it later. External files are not deleted.").arg(row.title),
            qsTr("Move to Trash"), function () { writer.trash(row.id, true) })
    }
    function showLink() {
        if (!writer.rich) return
        linkField.text = writer.format?.link ?? ""
        linkDialog.open()
    }
    function showIntegrations(page) {
        integrations.excerpt = editor.edit.selectedText
        integrations.openPage(page)
    }
    function showSidebarSearch() {
        compactPanel = "library"
        focusMode = false
        libraryOpen = true
        Qt.callLater(library.showSearch)
    }
    function refreshNote() {
        if (!noteMode || !shell.available || savingNote || !shell.data?.notes) return
        const row = shell.data.notes.find(item => item.id === writer.noteId)
        if (!row) {
            noteNotice = qsTr("This note no longer exists in the sidebar. Export a copy to keep this text.")
        } else if (String(row.rev) !== writer.noteRevision) {
            if (writer.dirty) noteNotice = qsTr("This note changed in the sidebar. Your edits are still open; export a copy before reloading.")
            else if (writer.note(row.title, row.text, row.id, String(row.rev))) noteNotice = ""
        } else {
            noteNotice = ""
        }
    }
    function reloadNote() {
        const row = (shell.data?.notes ?? []).find(item => item.id === writer.noteId)
        if (row) guard(function () { return writer.note(row.title, row.text, row.id, String(row.rev)) })
    }
    Connections {
        target: shell
        function onDataChanged() { window.refreshNote() }
        function onFinished(op, payload) {
            if (op !== "note.update" || !window.savingNote) return
            const after = window.noteSaved
            window.noteSaved = null
            window.savingNote = false
            if (payload?.ok === true && payload.item) {
                writer.confirmNote(payload.item)
                window.noteNotice = ""
                if (after && !writer.dirty) window.finishSwitch(after)
            } else {
                window.saveNotice = payload?.error || qsTr("The sidebar did not confirm the save. Your edits are still open.")
                window.refreshNote()
            }
        }
    }
    Connections { target: editor.edit; function onActiveFocusChanged() { window.syncActivity() } }

    Shortcut { sequence: StandardKey.New; enabled: !window.hasModal; onActivated: templates.open() }
    Shortcut { sequence: StandardKey.Open; enabled: !window.hasModal; onActivated: openFile.open() }
    Shortcut { sequence: StandardKey.Save; enabled: !window.hasModal; onActivated: window.save(null) }
    Shortcut { sequence: StandardKey.SaveAs; enabled: !window.hasModal; onActivated: exportFile.begin(!window.noteMode) }
    Shortcut { sequence: StandardKey.Find; enabled: !window.hasModal; onActivated: editor.showFind(false) }
    Shortcut { sequence: StandardKey.Replace; enabled: !window.hasModal; onActivated: editor.showFind(true) }
    Shortcut { sequence: "F3"; enabled: !window.hasModal && editor.finding; onActivated: editor.seek(false) }
    Shortcut { sequence: "Shift+F3"; enabled: !window.hasModal && editor.finding; onActivated: editor.seek(true) }
    Shortcut { sequence: "Ctrl+Shift+F"; enabled: !window.hasModal; onActivated: window.showSidebarSearch() }
    Shortcut { sequence: "F11"; enabled: !window.hasModal; onActivated: window.setFocusMode(!window.focusMode) }
    Shortcut { sequence: "Ctrl+,"; enabled: !window.hasModal; onActivated: settings.open() }
    Shortcut { sequence: "F6"; enabled: !window.hasModal && !window.focusMode; onActivated: fileButton.forceActiveFocus(Qt.ShortcutFocusReason) }
    Shortcut { sequence: "Shift+F6"; enabled: !window.hasModal; onActivated: editor.focusEditor() }
    Shortcut { sequence: "Ctrl+B"; enabled: !window.hasModal && writer.rich && editor.edit.activeFocus; onActivated: writer.apply("bold", "") }
    Shortcut { sequence: "Ctrl+I"; enabled: !window.hasModal && writer.rich && editor.edit.activeFocus; onActivated: writer.apply("italic", "") }
    Shortcut { sequence: "Ctrl+U"; enabled: !window.hasModal && writer.rich && editor.edit.activeFocus; onActivated: writer.apply("underline", "") }
    Shortcut { sequence: "Ctrl+K"; enabled: !window.hasModal && writer.rich && editor.edit.activeFocus; onActivated: window.showLink() }
    Shortcut { sequences: ["Ctrl++", "Ctrl+="]; enabled: !window.hasModal; onActivated: window.zoom(10) }
    Shortcut { sequence: "Ctrl+-"; enabled: !window.hasModal; onActivated: window.zoom(-10) }
    Shortcut { sequence: "Ctrl+0"; enabled: !window.hasModal; onActivated: window.zoom(100 - window.zoomPercent) }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0
            LibraryRail {
                id: library
                objectName: "libraryRail"
                visible: window.leftVisible
                Layout.preferredWidth: Math.min(window.width * .32, window.d(222))
                Layout.fillHeight: true
                onNewRequested: templates.open()
                onOpenRequested: openFile.open()
                onOpenDocument: row => window.selectManaged(row.id)
                onManageDocument: row => {
                    if (row.id === writer.id && !window.noteMode) window.details(row)
                    else window.guard(function () {
                        if (!writer.openManaged(row.id)) return false
                        window.details(row)
                        return true
                    })
                }
                onTrashDocument: row => window.trashRow(row)
                onRecoverRequested: drafts.open()
            }
            WritingSurface {
                id: writingPaper
                Layout.fillWidth: true
                Layout.fillHeight: true
                toolbarHeight: writerToolbar.visible ? writerToolbar.height + toolbarSeparator.height : 0
                concentration: window.focusMode
                Rectangle {
                    id: writerToolbar
                    objectName: "writerToolbar"
                    visible: !window.focusMode
                    Layout.fillWidth: true
                    implicitHeight: chrome.implicitHeight + window.d(15)
                    color: window.t.toolbar
                    RowLayout {
                        id: chrome
                        anchors.fill: parent
                        anchors.leftMargin: window.unit
                        anchors.rightMargin: window.unit
                        spacing: window.d(3)
                        PrismButton {
                            objectName: "toggleLibrary"
                            text: "▥"
                            hint: qsTr("Toggle library")
                            selected: window.leftVisible
                            onClicked: window.toggleRail("library")
                        }
                        PrismButton {
                            id: fileButton
                            objectName: "fileActions"
                            text: qsTr("File")
                            onClicked: fileMenu.popup(fileButton, 0, height)
                            Menu {
                                id: fileMenu
                                MenuItem { text: qsTr("New document…"); onTriggered: templates.open() }
                                MenuItem { text: qsTr("Open file…"); onTriggered: openFile.open() }
                                MenuSeparator { }
                                MenuItem { text: qsTr("Save"); onTriggered: window.save(null) }
                                MenuItem { text: qsTr("Save as…"); enabled: !window.noteMode; onTriggered: exportFile.begin(true) }
                                MenuItem { text: qsTr("Export copy…"); onTriggered: exportFile.begin(false) }
                                MenuItem { text: qsTr("Duplicate into library"); enabled: !window.noteMode; onTriggered: writer.duplicate() }
                                MenuItem { text: qsTr("Title, collection and tags…"); enabled: !window.noteMode && !!writer.id; onTriggered: window.details() }
                                MenuSeparator { }
                                MenuItem { text: qsTr("Recover drafts…"); onTriggered: drafts.open() }
                                MenuItem { text: qsTr("Settings…"); onTriggered: settings.open() }
                                MenuItem { text: qsTr("Keyboard shortcuts…"); onTriggered: shortcuts.open() }
                            }
                        }
                        Item { Layout.fillWidth: true }
                        PrismButton { objectName: "saveDocument"; text: window.savingNote ? qsTr("Saving…") : qsTr("Save"); tone: "solid"; enabled: !window.savingNote; onClicked: window.save(null) }
                        PrismButton { text: "⌕"; hint: qsTr("Find and replace"); onClicked: editor.showFind(false) }
                        PrismButton { objectName: "enterFocusMode"; text: "⤢"; hint: qsTr("Enter focus mode (F11)"); onClicked: window.setFocusMode(true) }
                        PrismButton {
                            id: sidebarButton
                            objectName: "sidebarActions"
                            text: qsTr("Sidebar")
                            onClicked: sidebarMenu.popup(sidebarButton, 0, height)
                            Menu {
                                id: sidebarMenu
                                MenuItem { text: qsTr("Notes"); onTriggered: window.showIntegrations("note") }
                                MenuItem { text: qsTr("Tasks"); onTriggered: window.showIntegrations("task") }
                                MenuItem { text: qsTr("Calendar"); onTriggered: window.showIntegrations("event") }
                            }
                        }
                        PrismButton { objectName: "settingsButton"; text: "⚙"; hint: qsTr("Settings"); onClicked: settings.open() }
                        PrismButton {
                            objectName: "toggleInspector"
                            text: "▤"
                            hint: qsTr("Toggle writing tools")
                            selected: window.rightVisible
                            onClicked: window.toggleRail("inspector")
                        }
                    }
                }
                Rectangle { id: toolbarSeparator; Layout.fillWidth: true; implicitHeight: 1; visible: !window.focusMode; color: window.t.line }
                ColumnLayout {
                    id: documentHead
                    visible: !window.focusMode
                    Layout.fillWidth: true
                    Layout.leftMargin: window.d(25)
                    Layout.rightMargin: window.d(18)
                    Layout.topMargin: window.d(20)
                    Layout.bottomMargin: window.d(12)
                    spacing: window.d(4)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: window.d(9)
                        PrismLabel { text: window.displayFormat; size: 10; secondary: true; font.letterSpacing: 1.7 }
                        Rectangle { visible: writer.dirty; implicitWidth: 6; implicitHeight: 6; radius: 3; color: window.t.accent }
                        PrismLabel { visible: writer.dirty; text: qsTr("Unsaved"); size: 11; secondary: true }
                        Item { Layout.fillWidth: true }
                        PrismButton {
                            text: qsTr("Details")
                            enabled: !!writer.id && !window.noteMode
                            visible: !window.noteMode
                            controlHeight: window.d(25)
                            onClicked: window.details()
                        }
                    }
                    PrismLabel {
                        objectName: "documentTitle"
                        text: writer.title || qsTr("Untitled")
                        display: true
                        size: 30
                        font.weight: Font.DemiBold
                        font.letterSpacing: -.55
                        Layout.fillWidth: true
                    }
                }
                Rectangle {
                    Layout.fillWidth: true
                    Layout.leftMargin: window.d(16)
                    Layout.rightMargin: window.d(16)
                    visible: !window.focusMode
                    implicitHeight: formatter.implicitHeight + window.d(6)
                    radius: window.t.radius
                    color: window.t.toolbar
                    border.color: window.t.line
                    Flow {
                        enabled: !window.savingNote
                        id: formatter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 4
                        anchors.rightMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1
                        component FormatKey: PrismButton {
                            id: button
                            required property string kind
                            property string value: ""
                            controlHeight: window.d(29)
                            horizontalInset: window.d(6)
                            enabled: writer.rich
                            onClicked: { writer.apply(kind, value); editor.focusEditor() }
                        }
                        PrismButton { text: "↶"; hint: qsTr("Undo"); controlHeight: window.d(29); horizontalInset: 4; enabled: editor.edit.canUndo; onClicked: { editor.edit.undo(); editor.focusEditor() } }
                        PrismButton { text: "↷"; hint: qsTr("Redo"); controlHeight: window.d(29); horizontalInset: 4; enabled: editor.edit.canRedo; onClicked: { editor.edit.redo(); editor.focusEditor() } }
                        PrismButton {
                            id: headingButton
                            text: writer.format?.heading ? "H" + writer.format.heading : qsTr("Body")
                            hint: qsTr("Paragraph style")
                            controlHeight: window.d(29)
                            enabled: writer.rich
                            onClicked: headingMenu.popup(headingButton, 0, height)
                            Menu {
                                id: headingMenu
                                Instantiator {
                                    onObjectAdded: (index, item) => headingMenu.insertItem(index, item)
                                    onObjectRemoved: (index, item) => headingMenu.removeItem(item)
                                    model: [qsTr("Body text"), qsTr("Heading 1"), qsTr("Heading 2"), qsTr("Heading 3")]
                                    delegate: MenuItem {
                                        required property string modelData
                                        required property int index
                                        text: modelData
                                        checkable: true
                                        checked: (writer.format?.heading ?? 0) === index
                                        onTriggered: { writer.apply("heading", String(index)); editor.focusEditor() }
                                    }
                                }
                            }
                        }
                        FormatKey { objectName: "boldFormat"; text: "B"; hint: qsTr("Bold (Ctrl+B)"); kind: "bold"; selected: writer.format?.bold ?? false; font.weight: Font.Bold }
                        FormatKey { text: "I"; hint: qsTr("Italic (Ctrl+I)"); kind: "italic"; selected: writer.format?.italic ?? false; font.italic: true }
                        FormatKey { text: "U"; hint: qsTr("Underline (Ctrl+U)"); kind: "underline"; selected: writer.format?.underline ?? false; font.underline: true }
                        FormatKey { text: "S"; hint: qsTr("Strikethrough"); kind: "strike"; selected: writer.format?.strike ?? false; font.strikeout: true }
                        FormatKey { text: "•≡"; hint: qsTr("Bulleted list"); kind: "list"; selected: writer.format?.list === "bullet"; value: selected ? "none" : "bullet" }
                        FormatKey { text: "1≡"; hint: qsTr("Numbered list"); kind: "list"; selected: writer.format?.list === "number"; value: selected ? "none" : "number" }
                        FormatKey { text: "❝"; hint: qsTr("Block quote"); kind: "quote"; selected: writer.format?.quote ?? false }
                        FormatKey { text: "⇤"; hint: qsTr("Decrease indent"); kind: "indent"; value: "-1" }
                        FormatKey { text: "⇥"; hint: qsTr("Increase indent"); kind: "indent"; value: "1" }
                        PrismButton {
                            id: alignButton
                            text: "≡"
                            hint: qsTr("Paragraph alignment")
                            controlHeight: window.d(29)
                            horizontalInset: 5
                            enabled: writer.rich
                            onClicked: alignMenu.popup(alignButton, 0, height)
                            Menu {
                                id: alignMenu
                                Instantiator {
                                    onObjectAdded: (index, item) => alignMenu.insertItem(index, item)
                                    onObjectRemoved: (index, item) => alignMenu.removeItem(item)
                                    model: [{ key: "left", label: qsTr("Left") }, { key: "center", label: qsTr("Centered") }, { key: "right", label: qsTr("Right") }, { key: "justify", label: qsTr("Justified") }]
                                    delegate: MenuItem {
                                        required property var modelData
                                        text: modelData.label
                                        checkable: true
                                        checked: writer.format?.align === modelData.key
                                        onTriggered: { writer.apply("align", modelData.key); editor.focusEditor() }
                                    }
                                }
                            }
                        }
                        PrismButton { text: qsTr("Link"); hint: qsTr("Insert or edit link (Ctrl+K)"); selected: !!writer.format?.link; enabled: writer.rich; controlHeight: window.d(29); onClicked: window.showLink() }
                    }
                }
                RowLayout {
                    visible: (window.noteNotice || window.saveNotice).length > 0
                    Layout.fillWidth: true
                    Layout.leftMargin: window.d(20)
                    Layout.rightMargin: window.d(12)
                    Layout.topMargin: window.d(8)
                    PrismLabel { text: window.saveNotice || window.noteNotice; color: window.t.danger; wrapMode: Text.WordWrap; Layout.fillWidth: true }
                    PrismButton { text: qsTr("Export copy…"); onClicked: exportFile.begin(false) }
                    PrismButton { text: qsTr("Reload note"); visible: !!window.noteNotice && shell.available && (shell.data?.notes ?? []).some(row => row.id === writer.noteId); onClicked: window.reloadNote() }
                }
                EditorPane {
                    id: editor
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.bottomMargin: Math.round(writingPaper.paperRadius / 3)
                    concentration: window.focusMode
                    zoom: window.zoomPercent / 100
                    inputLocked: window.savingNote
                    onInsertLinkRequested: window.showLink()
                    onFocusExited: window.setFocusMode(false)
                }
            }
            Inspector {
                id: inspector
                objectName: "writerInspector"
                Layout.preferredWidth: Math.min(window.width * .34, window.d(244))
                Layout.fillHeight: true
                visible: window.rightVisible
                onVersionRequested: row => { versionDialog.model = row; versionDialog.open() }
                onMetadataRequested: window.details()
                onFindRequested: editor.showFind(false)
            }
        }
        Rectangle {
            objectName: "writerStatusStrip"
            Layout.fillWidth: true
            implicitHeight: window.d(32)
            color: window.focusMode ? window.t.canvas : window.t.toolbar
            Rectangle { anchors.top: parent.top; width: parent.width; height: 1; color: window.focusMode ? "transparent" : window.t.line }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: window.d(11)
                anchors.rightMargin: window.d(11)
                spacing: window.d(5)
                PrismButton {
                    objectName: "leaveFocusMode"
                    visible: window.focusMode
                    text: qsTr("Exit focus · F11")
                    controlHeight: window.d(26)
                    onClicked: window.setFocusMode(false)
                }
                PrismLabel {
                    visible: !window.focusMode || writer.dirty
                    text: writer.status || (writer.dirty ? qsTr("Unsaved changes") : writer.path || qsTr("Ready"))
                    Layout.fillWidth: true
                    secondary: true
                    size: 11
                }
                Item { Layout.fillWidth: true; visible: window.focusMode && !writer.dirty }
                PrismLabel {
                    visible: (writer.settings.stats ?? true) && !window.focusMode
                    text: (writer.selectionStats?.characters ?? 0) > 0 ? qsTr("%1 selected words").arg(writer.selectionStats.words)
                        : qsTr("%1 words").arg(writer.stats?.words ?? 0)
                    secondary: true
                    size: 11
                }
                PrismLabel {
                    visible: (writer.settings.stats ?? true) && !window.focusMode && window.width >= window.d(760)
                    text: qsTr("%1 characters").arg(window.editorCharacterCount)
                    secondary: true
                    size: 11
                }
                PrismLabel {
                    visible: !window.focusMode && writer.settings.spell && !!writer.settings.language
                    text: writer.settings.language.replace("_", "-")
                    Accessible.name: qsTr("Proofreading language: %1").arg(text)
                    secondary: true
                    size: 11
                }
                PrismButton { visible: !window.focusMode; text: "−"; hint: qsTr("Zoom out"); controlHeight: window.d(25); horizontalInset: 0; onClicked: window.zoom(-10) }
                PrismButton { visible: !window.focusMode; text: window.zoomPercent + "%"; hint: qsTr("Reset zoom"); controlHeight: window.d(25); horizontalInset: 4; onClicked: window.zoom(100 - window.zoomPercent) }
                PrismButton { visible: !window.focusMode; text: "+"; hint: qsTr("Zoom in"); controlHeight: window.d(25); horizontalInset: 0; onClicked: window.zoom(10) }
            }
        }
    }

    Native.FileDialog {
        id: openFile
        objectName: "openDocumentDialog"
        title: qsTr("Open a document")
        fileMode: Native.FileDialog.OpenFile
        nameFilters: [qsTr("Documents (*.txt *.md *.markdown *.html *.htm)"), qsTr("All files (*)")]
        onAccepted: { const file = selectedFile; window.guard(function () { return writer.open(file) }) }
    }
    Native.FileDialog {
        id: exportFile
        objectName: "exportDocumentDialog"
        property bool adopt: false
        title: adopt ? qsTr("Save as…") : qsTr("Export a separate copy")
        function begin(openCopy) { adopt = openCopy; open() }
        fileMode: Native.FileDialog.SaveFile
        nameFilters: [qsTr("Rich text (*.html)"), qsTr("Markdown (*.md)"), qsTr("Plain text (*.txt)")]
        defaultSuffix: selectedNameFilter.extensions[0] || "html"
        onAccepted: window.exportTo(selectedFile, adopt)
    }
    WriterSettings { id: settings }
    ShellPanel {
        id: integrations
        onNoteRequested: row => window.selectNote(row)
        onDocumentRequested: id => window.selectManaged(id)
        onCurrentNoteRemoved: row => { if (row.id === writer.noteId) window.refreshNote() }
    }
    PrismDialog {
        id: confirm
        objectName: "writerConfirmation"
        title: window.confirmation?.title ?? ""
        onAccepted: window.runConfirmation(true)
        onRejected: window.runConfirmation(false)
        onClosed: {
            const info = window.confirmation
            Qt.callLater(function () {
                if (window.confirmation === info) window.runConfirmation(false)
            })
        }
        contentItem: ColumnLayout {
            spacing: window.unit
            PrismLabel { text: window.confirmation?.detail ?? ""; wrapMode: Text.WordWrap; Layout.fillWidth: true }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                PrismButton { text: qsTr("Cancel"); onClicked: confirm.reject() }
                PrismButton { text: window.confirmation?.label ?? ""; tone: "solid"; onClicked: confirm.accept() }
            }
        }
    }
    PrismDialog {
        id: guards
        objectName: "unsavedChangesDialog"
        title: qsTr("Unsaved changes")
        property string issue: ""
        onOpened: issue = ""
        onClosed: window.pendingLeave = null
        contentItem: ColumnLayout {
            spacing: window.unit
            PrismLabel {
                text: qsTr("Save your changes to “%1” before leaving it?").arg(writer.title || qsTr("Untitled"))
                Layout.fillWidth: true; wrapMode: Text.WordWrap
            }
            PrismLabel { visible: !!guards.issue; text: guards.issue; color: window.t.danger; wrapMode: Text.WordWrap; Layout.fillWidth: true }
            Flow {
                Layout.fillWidth: true
                spacing: 4
                PrismButton { text: qsTr("Cancel"); onClicked: { window.pendingLeave = null; guards.close() } }
                PrismButton {
                    text: qsTr("Keep draft")
                    onClicked: {
                        if (!writer.preserveDraft()) { guards.issue = writer.status; return }
                        const callback = window.pendingLeave
                        window.pendingLeave = null
                        guards.close()
                        if (callback) window.finishSwitch(callback)
                    }
                }
                PrismButton {
                    text: qsTr("Discard")
                    tone: "danger"
                    onClicked: {
                        const callback = window.pendingLeave
                        window.pendingLeave = null
                        guards.close()
                        if (callback) window.finishSwitch(callback, true)
                    }
                }
                PrismButton {
                    objectName: "saveBeforeLeaving"
                    text: qsTr("Save")
                    tone: "solid"
                    onClicked: {
                        const callback = window.pendingLeave
                        window.pendingLeave = null
                        guards.close()
                        window.save(callback)
                    }
                }
            }
        }
    }
    PrismDialog {
        id: templates
        objectName: "documentTemplates"
        title: qsTr("New document")
        contentItem: ColumnLayout {
            spacing: window.d(4)
            PrismLabel { text: qsTr("Choose a starting point. All template text is editable."); secondary: true; Layout.fillWidth: true; wrapMode: Text.WordWrap }
            Repeater {
                model: [ { key: "blank", name: qsTr("Blank document"), description: qsTr("An empty page") },
                    { key: "story", name: qsTr("Story"), description: qsTr("Scenes and characters") },
                    { key: "article", name: qsTr("Article"), description: qsTr("Title, introduction and sections") },
                    { key: "script", name: qsTr("Script"), description: qsTr("Scene headings and dialogue") },
                    { key: "diary", name: qsTr("Diary"), description: qsTr("A dated journal entry") },
                    { key: "project", name: qsTr("Project"), description: qsTr("Goals, decisions and next steps") },
                    { key: "ideas", name: qsTr("Ideas"), description: qsTr("A page to collect ideas") } ]
                delegate: PrismButton {
                    required property var modelData
                    objectName: "template-" + modelData.key
                    text: modelData.name + "  ·  " + modelData.description
                    hint: modelData.name
                    Layout.fillWidth: true
                    tone: "nav"
                    onClicked: { const key = modelData.key; templates.close(); window.guard(function () { return writer.create(key) }) }
                }
            }
            PrismButton { text: qsTr("Cancel"); Layout.alignment: Qt.AlignRight; onClicked: templates.close() }
        }
    }
    PrismDialog {
        id: metadata
        objectName: "documentDetailsDialog"
        title: qsTr("Document details")
        property alias name: titleField.text
        property alias collection: collectionField.text
        property alias tags: tagField.text
        property alias favorite: favoriteField.checked
        property string issue: ""
        onOpened: { issue = ""; titleField.forceActiveFocus(); titleField.selectAll() }
        function applyDetails() {
            const next = name.trim()
            if (!next) return
            if ((next !== writer.title && !writer.rename(next)) || !writer.metadata(collection.trim(), tags.trim(), favorite)) {
                issue = writer.status
                return
            }
            close()
            editor.focusEditor()
        }
        contentItem: ColumnLayout {
            spacing: window.d(8)
            PrismLabel { text: writer.managed ? qsTr("Manage how this document appears in the library.") : qsTr("Library details do not move or rename the external file."); Layout.fillWidth: true; wrapMode: Text.WordWrap; secondary: true }
            PrismField { id: titleField; objectName: "documentName"; placeholderText: qsTr("Title"); Layout.fillWidth: true; onAccepted: metadata.applyDetails() }
            PrismField { id: collectionField; objectName: "documentCollection"; placeholderText: qsTr("Collection"); Layout.fillWidth: true; onAccepted: metadata.applyDetails() }
            PrismField { id: tagField; objectName: "documentTags"; placeholderText: qsTr("Tags, separated by commas"); Layout.fillWidth: true; onAccepted: metadata.applyDetails() }
            CheckBox { id: favoriteField; text: qsTr("Favorite") }
            PrismLabel { text: metadata.issue; visible: !!text; color: window.t.danger; wrapMode: Text.WordWrap; Layout.fillWidth: true }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                PrismButton { text: qsTr("Cancel"); onClicked: metadata.close() }
                PrismButton { text: qsTr("Save details"); enabled: !!titleField.text.trim(); tone: "solid"; onClicked: metadata.applyDetails() }
            }
        }
    }
    PrismDialog {
        id: linkDialog
        objectName: "editorLinkDialog"
        title: qsTr("Link")
        onOpened: { linkField.forceActiveFocus(); linkField.selectAll() }
        function applyLink(value) { close(); writer.apply("link", value.trim()); editor.focusEditor() }
        contentItem: ColumnLayout {
            spacing: window.unit
            PrismLabel { text: qsTr("Apply a URL to the selection. Links are stored as text and are not loaded by the editor."); Layout.fillWidth: true; wrapMode: Text.WordWrap; secondary: true }
            PrismField { id: linkField; Accessible.name: qsTr("Link URL"); placeholderText: "https://"; Layout.fillWidth: true; onAccepted: linkDialog.applyLink(text) }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                PrismButton { text: qsTr("Cancel"); onClicked: linkDialog.close() }
                PrismButton { text: qsTr("Remove link"); enabled: !!writer.format?.link; onClicked: linkDialog.applyLink("") }
                PrismButton { text: qsTr("Apply"); tone: "solid"; enabled: !!linkField.text.trim(); onClicked: linkDialog.applyLink(linkField.text) }
            }
        }
    }
    PrismDialog {
        id: drafts
        objectName: "recoverDraftDialog"
        title: qsTr("Recover drafts")
        height: Math.min(parent ? parent.height - 44 : 420, window.d(420))
        contentItem: ColumnLayout {
            spacing: window.d(8)
            PrismLabel { text: qsTr("Drafts are private copies. Recovering one opens it for review; it does not overwrite a saved file."); Layout.fillWidth: true; wrapMode: Text.WordWrap; secondary: true }
            ListView {
                id: recoveryList
                Layout.fillHeight: true
                Layout.fillWidth: true
                model: writer.recoveries
                clip: true
                spacing: 4
                ScrollBar.vertical: ScrollBar {}
                delegate: RowLayout {
                    required property var modelData
                    width: ListView.view.width
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        PrismLabel { text: modelData.title; Layout.fillWidth: true }
                        PrismLabel { text: inspector.localDate(modelData.date); secondary: true; size: 11; Layout.fillWidth: true }
                    }
                    PrismButton {
                        text: qsTr("Discard…"); tone: "danger"
                        onClicked: {
                            const row = modelData
                            drafts.close()
                            window.confirmAction(qsTr("Discard recovery draft?"), qsTr("Permanently delete the private draft for “%1”? The saved file will not change.").arg(row.title),
                                qsTr("Discard draft"), function () { writer.discardDraft(row.key); drafts.open() }, function () { drafts.open() })
                        }
                    }
                    PrismButton {
                        objectName: "restoreRecoveryDraft"
                        text: qsTr("Recover")
                        tone: "solid"
                        onClicked: { const key = modelData.key; drafts.close(); window.guard(function () { return writer.restoreDraft(key) }) }
                    }
                }
                PrismLabel { anchors.centerIn: parent; visible: recoveryList.count === 0; text: qsTr("No recoverable drafts"); secondary: true }
            }
            PrismButton { text: qsTr("Done"); Layout.alignment: Qt.AlignRight; onClicked: drafts.close() }
        }
    }
    PrismDialog {
        id: versionDialog
        objectName: "versionPreviewDialog"
        property var model: null
        title: qsTr("Version preview")
        height: Math.min(parent ? parent.height - 44 : 460, window.d(460))
        onOpened: versionText.text = model ? writer.revision(model.key) : ""
        contentItem: ColumnLayout {
            spacing: window.d(8)
            PrismLabel { text: inspector.localDate(versionDialog.model?.date); secondary: true; Layout.fillWidth: true }
            ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                TextArea {
                    id: versionText
                    readOnly: true
                    selectByMouse: true
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    Accessible.name: qsTr("Saved version text")
                }
            }
            PrismLabel { text: qsTr("Restoring makes an unsaved edit. Your saved document is unchanged until you save."); wrapMode: Text.WordWrap; Layout.fillWidth: true; secondary: true }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                PrismButton { text: qsTr("Close"); onClicked: versionDialog.close() }
                PrismButton { text: qsTr("Restore as edit"); tone: "solid"; onClicked: { const key = versionDialog.model.key; versionDialog.close(); window.guard(function () { return writer.restoreRevision(key) }) } }
            }
        }
    }
    PrismDialog {
        id: shortcuts
        title: qsTr("Keyboard shortcuts")
        contentItem: ColumnLayout {
            spacing: window.d(7)
            Repeater {
                model: [ [qsTr("New / Open / Save"), "Ctrl+N / O / S"], [qsTr("Save as / export a note"), "Ctrl+Shift+S"],
                    [qsTr("Find / Replace"), "Ctrl+F / H"], [qsTr("Find next / previous"), "F3 / Shift+F3"],
                    [qsTr("Search library"), "Ctrl+Shift+F"], [qsTr("Bold / Italic / Underline"), "Ctrl+B / I / U"],
                    [qsTr("Insert link"), "Ctrl+K"], [qsTr("Zoom in / out / reset"), "Ctrl++ / − / 0"],
                    [qsTr("Focus mode"), "F11 / Esc"], [qsTr("Toolbar / editor focus"), "F6 / Shift+F6"],
                    [qsTr("Settings"), "Ctrl+,"], [qsTr("Editor context menu"), "Shift+F10"] ]
                delegate: RowLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    PrismLabel { Layout.fillWidth: true; text: modelData[0] }
                    PrismLabel { text: modelData[1]; numeric: true; secondary: true; size: 12 }
                }
            }
            PrismButton { text: qsTr("Done"); Layout.alignment: Qt.AlignRight; onClicked: shortcuts.close() }
        }
    }
}
