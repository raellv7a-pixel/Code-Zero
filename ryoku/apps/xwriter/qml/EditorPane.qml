import QtQuick
import QtQuick.Controls.Basic
import QtQml.Models
import QtQuick.Layouts

Rectangle {
    id: pane
    readonly property var t: theme.tokens
    property bool concentration: false
    property bool finding: false
    property bool inputLocked: false
    property real zoom: 1
    readonly property alias edit: editing
    readonly property bool typewriter: concentration && (writer.settings.focusTypewriter ?? false)
    property int spellingPosition: -1
    property var suggestions: []
    property string findStatus: ""
    signal insertLinkRequested()
    signal saveRequested()
    signal focusExited()
    color: "transparent"

    function focusEditor() { editing.forceActiveFocus() }
    function showFind(replace) {
        finding = true
        if (editing.selectedText && !editing.selectedText.includes("\n")) search.text = editing.selectedText
        Qt.callLater(function () {
            const target = replace && search.text.length ? replacement : search
            target.forceActiveFocus()
            target.selectAll()
        })
    }
    function hideFind() {
        finding = false
        findStatus = ""
        focusEditor()
    }
    function seek(backward) {
        if (!search.text.length) return
        const edge = backward ? editing.selectionStart : editing.selectionEnd
        const result = writer.find(search.text, edge, backward)
        if (result && result.start >= 0) {
            editing.select(result.start, result.end)
            findStatus = ""
        } else {
            findStatus = qsTr("No matches")
        }
    }
    function replaceMatches(all) {
        if (inputLocked || !search.text.length) return
        const from = all ? 0 : editing.selectionStart
        const replaced = writer.replace(search.text, replacement.text, from, all)
        findStatus = replaced ? (all ? qsTr("Replaced all matches") : qsTr("Replaced")) : qsTr("No matches")
    }
    function updateSelection() {
        const anchor = editing.cursorPosition === editing.selectionStart ? editing.selectionEnd : editing.selectionStart
        writer.selection(anchor, editing.cursorPosition)
        revealCaret()
    }
    function revealCaret() {
        const cursor = editing.cursorRectangle
        const y = editing.y + cursor.y * zoom
        const x = editing.x + cursor.x * zoom
        const h = cursor.height * zoom
        const w = cursor.width * zoom
        const lead = Math.round(14 * t.density)
        if (typewriter)
            flick.contentY = Math.min(Math.max(0, y + h / 2 - flick.height / 2), Math.max(0, flick.contentHeight - flick.height))
        else if (y < flick.contentY + lead)
            flick.contentY = Math.max(0, y - lead)
        else if (y + h + lead > flick.contentY + flick.height)
            flick.contentY = Math.min(Math.max(0, flick.contentHeight - flick.height), y + h + lead - flick.height)
        if (x < flick.contentX + lead)
            flick.contentX = Math.max(0, x - lead)
        else if (x + w + lead > flick.contentX + flick.width)
            flick.contentX = Math.min(Math.max(0, flick.contentWidth - flick.width), x + w + lead - flick.width)
    }
    Component.onCompleted: writer.attach(editing.textDocument)

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        Rectangle {
            visible: pane.finding
            Layout.fillWidth: true
            implicitHeight: findStrip.implicitHeight + 20 * pane.t.density
            color: pane.t.toolbar
            RowLayout {
                id: findStrip
                anchors.fill: parent
                anchors.margins: Math.round(10 * pane.t.density)
                spacing: Math.round(5 * pane.t.density)
                PrismField {
                    id: search
                    objectName: "findText"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 63
                    placeholderText: qsTr("Find")
                    onTextEdited: pane.findStatus = ""
                    onAccepted: pane.seek(false)
                    Keys.onEscapePressed: pane.hideFind()
                }
                PrismButton { text: "↑"; hint: qsTr("Previous match"); onClicked: pane.seek(true) }
                PrismButton { text: "↓"; hint: qsTr("Next match"); onClicked: pane.seek(false) }
                PrismField {
                    id: replacement
                    objectName: "replaceText"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 67
                    placeholderText: qsTr("Replace with")
                    onAccepted: pane.replaceMatches(false)
                    Keys.onEscapePressed: pane.hideFind()
                }
                PrismButton { text: qsTr("Replace"); enabled: !pane.inputLocked && search.text.length > 0; onClicked: pane.replaceMatches(false) }
                PrismButton { text: qsTr("All"); hint: qsTr("Replace all matches"); enabled: !pane.inputLocked && search.text.length > 0; onClicked: pane.replaceMatches(true) }
                PrismButton { text: "×"; hint: qsTr("Close find and replace"); onClicked: pane.hideFind() }
            }
        }
        PrismLabel {
            visible: pane.finding && text.length > 0
            text: pane.findStatus
            secondary: true
            Layout.leftMargin: Math.round(12 * pane.t.density)
            Layout.topMargin: 5
            Accessible.role: Accessible.StaticText
        }
        Flickable {
            id: flick
            objectName: "writingViewport"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            readonly property real gutter: Math.min(width * .085, 46 * pane.t.density)
            readonly property real measure: Math.max(160, Math.min(width - 2 * gutter, (writer.settings.width || 720) * pane.t.density))
            readonly property real verticalGutter: pane.typewriter ? Math.round(height / 2) : Math.round(31 * pane.t.density)
            contentWidth: Math.max(width, editing.x + editing.width * pane.zoom + gutter)
            contentHeight: Math.max(height, editing.y + editing.height * pane.zoom + verticalGutter)
            flickableDirection: contentWidth > width ? Flickable.HorizontalAndVerticalFlick : Flickable.VerticalFlick
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
            ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }

            TextArea {
                id: editing
                objectName: "writerEditor"
                Accessible.name: qsTr("Document editor")
                focus: true
                x: Math.max(flick.gutter, (flick.width - flick.measure) / 2)
                y: flick.verticalGutter
                readonly property real lineWidth: flick.measure / pane.zoom
                width: wrapMode === TextEdit.NoWrap ? Math.max(lineWidth, contentWidth + 4) : lineWidth
                height: Math.max((flick.height - y - flick.verticalGutter) / pane.zoom, contentHeight + 4)
                scale: pane.zoom
                transformOrigin: Item.TopLeft
                padding: 0
                background: null
                textFormat: TextEdit.RichText
                wrapMode: (writer.settings.wrap ?? true) ? TextEdit.Wrap : TextEdit.NoWrap
                persistentSelection: true
                selectByMouse: true
                mouseSelectionMode: TextEdit.SelectCharacters
                activeFocusOnTab: true
                readOnly: pane.inputLocked
                color: pane.t.ink
                selectionColor: pane.t.accent
                selectedTextColor: pane.t.onAccent
                font.family: writer.settings.font || pane.t.fontUi
                font.pixelSize: Math.round((writer.settings.size || 18) * pane.t.scale)
                topPadding: 0
                bottomPadding: 0

                onCursorPositionChanged: Qt.callLater(pane.updateSelection)
                onSelectionStartChanged: Qt.callLater(pane.updateSelection)
                onSelectionEndChanged: Qt.callLater(pane.updateSelection)
                Keys.onShortcutOverride: event => {
                    if (event.matches(StandardKey.Paste)) event.accepted = true
                }
                Keys.onPressed: event => {
                    if (event.matches(StandardKey.Paste)) {
                        if (!pane.inputLocked) writer.paste()
                        event.accepted = true
                    } else if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
                        pane.showContext(cursorPosition, cursorRectangle.x, cursorRectangle.y + cursorRectangle.height)
                        event.accepted = true
                    } else if (event.key === Qt.Key_Escape && (pane.finding || pane.concentration)) {
                        if (pane.finding) pane.hideFind(); else pane.focusExited()
                        event.accepted = true
                    }
                }
                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: eventPoint => {
                        const p = eventPoint.position
                        pane.showContext(editing.positionAt(p.x, p.y), p.x, p.y)
                    }
                }
                Menu {
                    id: context
                    title: qsTr("Editing actions")
                    Instantiator {
                        onObjectAdded: (index, item) => context.insertItem(index, item)
                        onObjectRemoved: (index, item) => context.removeItem(item)
                        model: pane.suggestions
                        delegate: MenuItem {
                            required property string modelData
                            text: modelData
                            onTriggered: writer.spellReplace(pane.spellingPosition, modelData)
                        }
                    }
                    MenuItem { text: qsTr("Ignore in this session"); visible: pane.spellingPosition >= 0; height: visible ? implicitHeight : 0; onTriggered: writer.spellIgnore(pane.spellingPosition) }
                    MenuItem { text: qsTr("Add to dictionary"); visible: pane.spellingPosition >= 0; height: visible ? implicitHeight : 0; onTriggered: writer.spellAdd(pane.spellingPosition) }
                    MenuSeparator { visible: pane.spellingPosition >= 0; height: visible ? implicitHeight : 0 }
                    MenuItem { text: qsTr("Undo"); enabled: !pane.inputLocked && editing.canUndo; onTriggered: editing.undo() }
                    MenuItem { text: qsTr("Redo"); enabled: !pane.inputLocked && editing.canRedo; onTriggered: editing.redo() }
                    MenuSeparator { }
                    MenuItem { text: qsTr("Cut"); enabled: !pane.inputLocked && editing.selectedText.length > 0; onTriggered: editing.cut() }
                    MenuItem { text: qsTr("Copy"); enabled: editing.selectedText.length > 0; onTriggered: editing.copy() }
                    MenuItem { text: qsTr("Paste as text"); enabled: !pane.inputLocked; onTriggered: writer.paste() }
                    MenuItem { text: qsTr("Select all"); onTriggered: editing.selectAll() }
                    MenuSeparator { }
                    MenuItem { text: qsTr("Add or edit link…"); enabled: !pane.inputLocked && writer.rich; onTriggered: pane.insertLinkRequested() }
                    MenuItem { text: qsTr("Find and replace…"); onTriggered: pane.showFind(false) }
                }
            }
        }
    }
    function showContext(position, x, y) {
        const spell = !inputLocked && writer.spellAvailable && writer.spellMisspelled(position)
        pane.suggestions = spell ? writer.spellSuggestions(position) : []
        pane.spellingPosition = spell ? position : -1
        context.popup(editing, x, y)
    }
}
