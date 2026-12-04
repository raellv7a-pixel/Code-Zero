import QtQuick
import QtQuick.Controls.Basic
import QtQml.Models
import QtQuick.Layouts
import "XLiquid" as Brand

Rectangle {
    id: rail
    readonly property var t: theme.tokens
    property string scope: "all"
    property string order: "edited"
    property var selectedRow: null
    readonly property int gap: Math.round(12 * t.density)
    signal newRequested()
    signal openRequested()
    signal openDocument(var document)
    signal manageDocument(var document)
    signal trashDocument(var document)
    signal recoverRequested()
    color: t.rail
    clip: true

    function refresh() { writer.search(query.text, scope, order) }
    function setScope(next) { scope = next; refresh() }
    function showSearch() { query.forceActiveFocus(); query.selectAll() }
    function rowMenu(item, x, y, row) { selectedRow = row; actions.popup(item, x, y) }
    Component.onCompleted: refresh()

    PrismGlow { railWidth: rail.width; railHeight: rail.height }
    Rectangle { anchors.right: parent.right; height: parent.height; width: 1; color: rail.t.line }
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: rail.gap
        spacing: Math.round(8 * rail.t.density)
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: rail.gap
            Layout.bottomMargin: Math.round(9 * rail.t.density)
            spacing: Math.round(9 * rail.t.density)
            Brand.XLiquidIcon {
                Layout.preferredWidth: Math.round(32 * rail.t.density)
                Layout.preferredHeight: Layout.preferredWidth
                accent: rail.t.accent
                liquid: rail.t.iconLiquid
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                PrismLabel { text: qsTr("X Writer"); size: 19; font.weight: Font.Bold; Layout.fillWidth: true }
                PrismLabel { text: qsTr("WRITING STUDIO"); secondary: true; size: 9; font.letterSpacing: 1.5; Layout.fillWidth: true }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: Math.round(4 * rail.t.density)
            PrismButton { objectName: "newDocument"; text: qsTr("＋ New"); tone: "solid"; Layout.fillWidth: true; onClicked: rail.newRequested() }
            PrismButton { objectName: "openFile"; text: qsTr("Open…"); onClicked: rail.openRequested() }
        }
        PrismField {
            id: query
            objectName: "librarySearch"
            Layout.fillWidth: true
            Layout.topMargin: 2
            placeholderText: qsTr("Search library")
            onTextEdited: searchDelay.restart()
            onAccepted: rail.refresh()
        }
        Timer { id: searchDelay; repeat: false; interval: 125; onTriggered: rail.refresh() }
        PrismLabel {
            text: qsTr("LIBRARY")
            size: 10
            secondary: true
            font.letterSpacing: 1.4
            Layout.topMargin: rail.gap
            Layout.leftMargin: 6
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0
            Repeater {
                model: [ { key: "all", label: qsTr("All documents"), icon: "▤" },
                    { key: "recent", label: qsTr("Recent"), icon: "◷" },
                    { key: "favorites", label: qsTr("Favorites"), icon: "☆" },
                    { key: "external", label: qsTr("External files"), icon: "↗" },
                    { key: "trash", label: qsTr("Trash"), icon: "⊘" } ]
                delegate: PrismButton {
                    required property var modelData
                    objectName: "library-" + modelData.key
                    Layout.fillWidth: true
                    text: modelData.icon + "   " + modelData.label
                    hint: modelData.label
                    tone: "nav"
                    controlHeight: Math.round(30 * rail.t.density)
                    Accessible.selectable: true
                    selected: rail.scope === modelData.key
                    onClicked: rail.setScope(modelData.key)
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            PrismButton {
                id: collections
                text: rail.scope.startsWith("collection:") ? rail.scope.slice(11) : qsTr("Collections")
                hint: qsTr("Browse collections")
                Accessible.name: selected ? qsTr("Collection: %1").arg(text) : hint
                Layout.fillWidth: true
                tone: "nav"
                controlHeight: Math.round(29 * rail.t.density)
                selected: rail.scope.startsWith("collection:")
                onClicked: collectionMenu.popup(collections, 0, collections.height)
                Menu {
                    id: collectionMenu
                    MenuItem { text: qsTr("All collections"); onTriggered: rail.setScope("all") }
                    Instantiator {
                        onObjectAdded: (index, item) => collectionMenu.insertItem(index + 1, item)
                        onObjectRemoved: (index, item) => collectionMenu.removeItem(item)
                        model: writer.collections ?? []
                        delegate: MenuItem {
                            required property string modelData
                            text: modelData
                            onTriggered: rail.setScope("collection:" + modelData)
                        }
                    }
                }
            }
            PrismButton {
                id: sorting
                text: "⇅"
                hint: qsTr("Sort documents")
                onClicked: sortMenu.popup(sorting, 0, sorting.height)
                Menu {
                    id: sortMenu
                    Instantiator {
                        onObjectAdded: (index, item) => sortMenu.insertItem(index, item)
                        onObjectRemoved: (index, item) => sortMenu.removeItem(item)
                        model: [ { key: "edited", label: qsTr("Recently edited") }, { key: "created", label: qsTr("Recently created") }, { key: "title", label: qsTr("Title") } ]
                        delegate: MenuItem {
                            required property var modelData
                            text: modelData.label
                            checkable: true
                            checked: rail.order === modelData.key
                            onTriggered: { rail.order = modelData.key; rail.refresh() }
                        }
                    }
                }
            }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: rail.t.line }
        ListView {
            id: results
            objectName: "libraryDocuments"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 45
            clip: true
            spacing: 2
            model: writer.documents
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { }
            delegate: RowLayout {
                id: doc
                required property var modelData
                required property int index
                width: ListView.view.width
                spacing: 0
                readonly property bool current: modelData.id === writer.id
                readonly property bool focusWithin: docButton.activeFocus || docActions.activeFocus
                onFocusWithinChanged: {
                    if (focusWithin) results.positionViewAtIndex(index, ListView.Contain)
                }
                PrismButton {
                    id: docButton
                    objectName: "libraryDocument"
                    Layout.fillWidth: true
                    tone: "nav"
                    Accessible.selectable: true
                    selected: doc.current
                    controlHeight: Math.round(47 * rail.t.density)
                    text: doc.modelData.title
                    hint: doc.modelData.title
                    onClicked: doc.modelData.trashed ? rail.rowMenu(docButton, 0, height, doc.modelData) : rail.openDocument(doc.modelData)
                    contentItem: ColumnLayout {
                        spacing: 2
                        PrismLabel {
                            Layout.fillWidth: true
                            text: (doc.modelData.favorite ? "★  " : "") + doc.modelData.title
                            color: doc.current ? rail.t.accentInk : rail.t.railInk
                            font.weight: doc.current ? Font.DemiBold : Font.Medium
                        }
                        PrismLabel {
                            Layout.fillWidth: true
                            text: doc.modelData.collection || (doc.modelData.external ? qsTr("External file") : qsTr("Document"))
                            secondary: true
                            size: 10
                        }
                    }
                    TapHandler { acceptedButtons: Qt.RightButton; onTapped: point => rail.rowMenu(docButton, point.position.x, point.position.y, doc.modelData) }
                }
                PrismButton {
                    id: docActions
                    text: "⋯"
                    hint: qsTr("Actions for %1").arg(doc.modelData.title)
                    horizontalInset: 0
                    controlHeight: Math.round(25 * rail.t.density)
                    onClicked: rail.rowMenu(doc, width, doc.height, doc.modelData)
                }
            }
            PrismLabel {
                anchors.centerIn: parent
                width: parent.width - 10
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: results.count === 0
                text: query.text ? qsTr("No matching documents") : rail.scope === "trash" ? qsTr("Trash is empty") : qsTr("No documents here yet")
                secondary: true
            }
        }
        PrismButton {
            objectName: "recoverDrafts"
            visible: (writer.recoveries?.length ?? 0) > 0
            Layout.fillWidth: true
            text: qsTr("Recover drafts (%1)").arg(writer.recoveries?.length ?? 0)
            tone: "nav"
            onClicked: rail.recoverRequested()
        }
    }
    Menu {
        id: actions
        MenuItem {
            text: qsTr("Open document")
            visible: rail.selectedRow && !rail.selectedRow.trashed
            height: visible ? implicitHeight : 0
            onTriggered: rail.openDocument(rail.selectedRow)
        }
        MenuItem {
            text: qsTr("Title, collection and tags…")
            visible: rail.selectedRow && !rail.selectedRow.trashed
            height: visible ? implicitHeight : 0
            onTriggered: rail.manageDocument(rail.selectedRow)
        }
        MenuItem {
            text: rail.selectedRow?.trashed ? qsTr("Restore to library") : qsTr("Move to Trash…")
            onTriggered: { if (rail.selectedRow) rail.trashDocument(rail.selectedRow) }
        }
    }
}
