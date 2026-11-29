pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core

Loader {
    id: root

    property var spec: null
    readonly property bool editable: spec !== null && !spec.locked()
    sourceComponent: spec?.mode === "organize" ? organizer : spec?.mode === "hidden" ? hiddenApps : null

    function appName(entry: var): string {
        return entry?.name || Translation.tr("Unavailable app");
    }

    function restoreReorderFocus(rows: Repeater, position: int, step: int): void {
        rows?.itemAt(position)?.reorderButtons.focusDirection(step);
    }

    component MenuLabel: RowLayout {
        id: label
        required property string title
        property var entry: null
        property string glyph: "apps"
        property string detail: ""
        spacing: PrismTheme.dp(8)

        Item {
            Layout.preferredWidth: PrismTheme.dp(24)
            Layout.preferredHeight: Layout.preferredWidth
            Image {
                id: icon
                anchors.fill: parent
                source: label.entry ? IrisAppMenuStore.icon(label.entry) : ""
                sourceSize.width: width
                sourceSize.height: height
                fillMode: Image.PreserveAspectFit
            }
            PrismGlyph {
                visible: icon.status !== Image.Ready
                anchors.centerIn: parent
                text: label.glyph
                color: PrismTheme.ink2
                iconSize: PrismTheme.dp(22)
            }
        }
        Column {
            Layout.fillWidth: true
            PrismText {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: label.title
                font.weight: Font.DemiBold
            }
            PrismText {
                visible: !!label.detail
                width: parent.width
                elide: Text.ElideRight
                text: label.detail
                font.pixelSize: PrismTheme.small
                color: PrismTheme.ink2
            }
        }
    }

    component MiniAction: PrismRound {
        id: action
        required property string label
        enabled_: root.editable
        activeFocusOnTab: enabled_
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: if (enabled_) clicked()
        Keys.onReturnPressed: if (enabled_) clicked()
        Keys.onSpacePressed: if (enabled_) clicked()
        Controls.ToolTip.visible: hovered
        Controls.ToolTip.delay: 550
        Controls.ToolTip.text: label
        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: "transparent"
            border.color: PrismTheme.accent
            visible: action.activeFocus
        }
    }

    component ReorderButtons: RowLayout {
        id: reorder
        required property string itemName
        required property int position
        required property var values
        required property var moveBefore
        required property Repeater rows
        spacing: PrismTheme.dp(4)

        function move(step: int, keepFocus: bool): void {
            const target = position + step;
            if (target < 0 || target >= values.length) return;
            if (keepFocus) Qt.callLater(root.restoreReorderFocus, rows, target, step);
            // Moving down means inserting before the item after the destination.
            moveBefore(values[position], values[step < 0 ? target : target + 1] ?? null);
        }

        function focusDirection(step: int): void {
            if ((step < 0 && up.enabled_) || !down.enabled_) up.forceActiveFocus();
            else down.forceActiveFocus();
        }

        MiniAction {
            id: up
            glyph: "arrow_upward"
            label: Translation.tr("Move %1 up").arg(reorder.itemName)
            enabled_: root.editable && reorder.position > 0
            onClicked: reorder.move(-1, activeFocus)
        }
        MiniAction {
            id: down
            glyph: "arrow_downward"
            label: Translation.tr("Move %1 down").arg(reorder.itemName)
            enabled_: root.editable && reorder.position + 1 < reorder.values.length
            onClicked: reorder.move(1, activeFocus)
        }
    }

    component EmptyNote: PrismText {
        width: parent.width
        color: PrismTheme.ink2
        wrapMode: Text.Wrap
    }

    Component {
        id: organizer
        Column {
            id: org
            spacing: PrismTheme.dp(10)

            property string folderId: ""
            readonly property var folder: IrisAppMenuStore.folders.find(folder => folder.id === org.folderId) ?? null
            readonly property string folderKey: org.folder ? "folder:" + org.folder.id : ""
            readonly property bool folderPinned: org.folderKey !== "" && IrisAppMenuStore.isFavorite(org.folderKey)
            property bool naming: false
            property bool confirmingDelete: false
            property bool picking: false
            property string draftName: ""

            readonly property var pickable: {
                if (!org.picking) return [];
                const folder = org.folder;
                const excluded = new Set(folder ? folder.apps : IrisAppMenuStore.favorites);
                const apps = [];
                for (const entry of IrisAppMenuStore.entries) {
                    if (!excluded.has(folder ? entry.id : "app:" + entry.id))
                        apps.push({ desktopId: entry.id, name: root.appName(entry), iconSource: IrisAppMenuStore.icon(entry) });
                }
                return apps;
            }

            function pickApp(desktopId: string): void {
                if (!root.editable) return;
                picking = false;
                if (folder) IrisAppMenuStore.addToFolder(folder.id, desktopId);
                else if (!IrisAppMenuStore.isFavorite("app:" + desktopId)) IrisAppMenuStore.toggleFavorite("app:" + desktopId);
            }

            function showFolder(id: string): void {
                naming = false;
                confirmingDelete = false;
                picking = false;
                folderId = id;
            }

            function startName(): void {
                draftName = folder?.name ?? "";
                naming = true;
                Qt.callLater(org.focusName);
            }

            function focusName(): void {
                if (!naming) return;
                nameField.input.forceActiveFocus();
                nameField.input.selectAll();
            }

            function saveName(value: string): void {
                const name = value.trim();
                if (!root.editable || !naming || !name) return;
                if (folder) {
                    IrisAppMenuStore.renameFolder(folder.id, name);
                    naming = false;
                } else {
                    const id = IrisAppMenuStore.createFolder(name, []);
                    if (id) showFolder(id);
                }
            }

            Flow {
                width: org.width
                spacing: PrismTheme.dp(6)
                visible: !org.naming && !org.confirmingDelete && !org.picking

                PrismPill {
                    visible: !!org.folder
                    tone: "quiet"
                    glyph: "arrow_back"
                    text: Translation.tr("Back to favorites & folders")
                    onClicked: org.showFolder("")
                }
                PrismPill {
                    visible: !org.folder
                    glyph: "keep"
                    text: Translation.tr("Pin an app")
                    enabled_: root.editable
                    onClicked: org.picking = true
                }
                PrismPill {
                    visible: !org.folder
                    tone: "quiet"
                    glyph: "create_new_folder"
                    text: Translation.tr("New folder")
                    enabled_: root.editable
                    onClicked: org.startName()
                }
            }

            Column {
                width: org.width
                visible: org.naming
                spacing: PrismTheme.dp(6)
                PrismField {
                    id: nameField
                    width: org.width
                    text: org.draftName
                    placeholder: Translation.tr("Folder name")
                    Component.onCompleted: input.Accessible.name = Qt.binding(() => nameField.placeholder)
                    enabled: root.editable
                    onEdited: value => org.draftName = value
                    onEntered: value => org.saveName(value)
                }
                Flow {
                    width: org.width
                    spacing: PrismTheme.dp(6)
                    PrismPill {
                        glyph: "check"
                        text: org.folder ? Translation.tr("Save name") : Translation.tr("Create folder")
                        enabled_: root.editable && !!org.draftName.trim()
                        onClicked: org.saveName(org.draftName)
                    }
                    PrismPill {
                        tone: "quiet"
                        text: Translation.tr("Cancel")
                        onClicked: org.naming = false
                    }
                }
            }

            Column {
                width: org.width
                visible: org.picking
                spacing: PrismTheme.dp(6)
                Loader {
                    id: appPicker
                    width: org.width
                    active: org.picking && org.pickable.length > 0
                    visible: active
                    height: active ? PrismTheme.dp(290) : 0
                    onLoaded: Qt.callLater(() => appPicker.item?.open())
                    sourceComponent: IrisAppPicker {
                        desktopMode: true
                        showDesktopId: false
                        title: org.folder ? Translation.tr("Add an app to the folder") : Translation.tr("Choose an app to pin")
                        filterPlaceholder: Translation.tr("Filter apps…")
                        motionEnabled: PrismTheme.motion
                        apps: org.pickable
                        onPicked: desktopId => org.pickApp(desktopId)
                        onDismissed: org.picking = false
                    }
                }
                EmptyNote {
                    visible: !org.pickable.length
                    text: org.folder ? Translation.tr("No more apps to add to this folder.") : Translation.tr("No more apps to pin.")
                }
                PrismPill {
                    tone: "quiet"
                    text: Translation.tr("Cancel")
                    onClicked: org.picking = false
                }
            }

            Column {
                width: org.width
                visible: !org.folder && !org.naming && !org.picking
                spacing: PrismTheme.dp(6)

                PrismText { text: Translation.tr("Pinned favorites"); font.weight: Font.DemiBold }
                EmptyNote {
                    visible: !IrisAppMenuStore.favorites.length
                    text: Translation.tr("Pin apps or folders to keep them at the top of the App Menu.")
                }
                Repeater {
                    id: favoriteRows
                    model: parent.visible ? IrisAppMenuStore.favorites : []
                    delegate: RowLayout {
                        id: favorite
                        required property string modelData
                        required property int index
                        readonly property bool isFolder: modelData.startsWith("folder:")
                        readonly property var folder: isFolder ? IrisAppMenuStore.folders.find(folder => folder.id === modelData.slice(7)) : null
                        readonly property string appId: isFolder ? "" : modelData.slice(4)
                        property alias reorderButtons: favoriteOrder
                        width: org.width
                        spacing: PrismTheme.dp(4)

                        MenuLabel {
                            id: favoriteLabel
                            Layout.fillWidth: true
                            entry: favorite.appId ? IrisAppMenuStore.byId[favorite.appId] : null
                            title: favorite.isFolder ? (favorite.folder?.name ?? Translation.tr("Unavailable folder")) : root.appName(entry)
                            glyph: favorite.isFolder ? "folder" : "apps"
                            detail: favorite.appId && IrisAppMenuStore.isHidden(favorite.appId) ? Translation.tr("Hidden in App Menu") : ""
                        }
                        ReorderButtons {
                            id: favoriteOrder
                            itemName: favoriteLabel.title
                            position: favorite.index
                            values: IrisAppMenuStore.favorites
                            moveBefore: (key, beforeKey) => IrisAppMenuStore.moveFavorite(key, beforeKey)
                            rows: favoriteRows
                        }
                        MiniAction {
                            glyph: "keep_off"
                            label: Translation.tr("Unpin %1").arg(favoriteLabel.title)
                            onClicked: IrisAppMenuStore.toggleFavorite(favorite.modelData)
                        }
                    }
                }

                PrismText {
                    topPadding: PrismTheme.dp(6)
                    text: Translation.tr("Folders")
                    font.weight: Font.DemiBold
                }
                EmptyNote {
                    visible: !IrisAppMenuStore.folders.length
                    text: Translation.tr("Create a folder to group apps together.")
                }
                Repeater {
                    id: folderRows
                    readonly property var folderIds: IrisAppMenuStore.folders.map(folder => folder.id)
                    model: parent.visible ? IrisAppMenuStore.folders : []
                    delegate: RowLayout {
                        id: folderRow
                        required property var modelData
                        required property int index
                        readonly property string key: "folder:" + modelData.id
                        readonly property bool pinned: IrisAppMenuStore.isFavorite(key)
                        property alias reorderButtons: folderOrder
                        width: org.width
                        spacing: PrismTheme.dp(4)

                        MenuLabel {
                            Layout.fillWidth: true
                            title: folderRow.modelData.name
                            glyph: "folder"
                        }
                        ReorderButtons {
                            id: folderOrder
                            itemName: folderRow.modelData.name
                            position: folderRow.index
                            values: folderRows.folderIds
                            moveBefore: (id, beforeId) => IrisAppMenuStore.moveFolder(id, beforeId)
                            rows: folderRows
                        }
                        MiniAction {
                            glyph: folderRow.pinned ? "keep_off" : "keep"
                            label: folderRow.pinned ? Translation.tr("Unpin %1").arg(folderRow.modelData.name)
                                : Translation.tr("Pin %1").arg(folderRow.modelData.name)
                            onClicked: IrisAppMenuStore.toggleFavorite(folderRow.key)
                        }
                        MiniAction {
                            glyph: "edit"
                            label: Translation.tr("Edit folder %1").arg(folderRow.modelData.name)
                            onClicked: org.showFolder(folderRow.modelData.id)
                        }
                    }
                }
            }

            Column {
                width: org.width
                visible: !!org.folder && !org.naming && !org.picking && !org.confirmingDelete
                spacing: PrismTheme.dp(6)
                MenuLabel {
                    width: org.width
                    title: org.folder?.name ?? ""
                    glyph: "folder_open"
                }
                Flow {
                    width: org.width
                    spacing: PrismTheme.dp(6)
                    PrismPill {
                        glyph: "add"
                        text: Translation.tr("Add app")
                        enabled_: root.editable
                        onClicked: org.picking = true
                    }
                    PrismPill {
                        tone: "quiet"
                        glyph: org.folderPinned ? "keep_off" : "keep"
                        text: org.folderPinned ? Translation.tr("Unpin folder") : Translation.tr("Pin folder")
                        enabled_: root.editable
                        onClicked: IrisAppMenuStore.toggleFavorite(org.folderKey)
                    }
                    PrismPill {
                        tone: "quiet"
                        glyph: "edit"
                        text: Translation.tr("Rename folder")
                        enabled_: root.editable
                        onClicked: org.startName()
                    }
                    PrismPill {
                        tone: "quiet"
                        glyph: "delete"
                        text: Translation.tr("Delete folder")
                        enabled_: root.editable
                        onClicked: org.confirmingDelete = true
                    }
                }
                EmptyNote {
                    visible: !org.folder?.apps.length
                    text: Translation.tr("No apps in this folder yet.")
                }
                Repeater {
                    id: memberRows
                    model: parent.visible ? (org.folder?.apps ?? []) : []
                    delegate: RowLayout {
                        id: member
                        required property string modelData
                        required property int index
                        property alias reorderButtons: memberOrder
                        width: org.width
                        spacing: PrismTheme.dp(4)

                        MenuLabel {
                            id: memberLabel
                            Layout.fillWidth: true
                            entry: IrisAppMenuStore.byId[member.modelData]
                            title: root.appName(entry)
                            detail: IrisAppMenuStore.isHidden(member.modelData) ? Translation.tr("Hidden in App Menu") : ""
                        }
                        ReorderButtons {
                            id: memberOrder
                            itemName: memberLabel.title
                            position: member.index
                            values: org.folder?.apps ?? []
                            moveBefore: (id, beforeId) => IrisAppMenuStore.moveInFolder(org.folderId, id, beforeId)
                            rows: memberRows
                        }
                        MiniAction {
                            glyph: "remove_circle_outline"
                            label: Translation.tr("Remove %1 from folder").arg(memberLabel.title)
                            onClicked: IrisAppMenuStore.removeFromFolder(org.folderId, member.modelData)
                        }
                    }
                }
            }

            Column {
                width: org.width
                visible: org.confirmingDelete && !!org.folder
                spacing: PrismTheme.dp(6)
                PrismText {
                    width: org.width
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    text: Translation.tr("Delete the folder %1? Its apps will stay installed.").arg(org.folder?.name ?? "")
                }
                Flow {
                    width: org.width
                    spacing: PrismTheme.dp(6)
                    PrismPill {
                        glyph: "delete"
                        text: Translation.tr("Delete folder")
                        enabled_: root.editable
                        onClicked: {
                            const id = org.folderId;
                            org.showFolder("");
                            IrisAppMenuStore.deleteFolder(id);
                        }
                    }
                    PrismPill {
                        tone: "quiet"
                        text: Translation.tr("Cancel")
                        onClicked: org.confirmingDelete = false
                    }
                }
            }
        }
    }

    Component {
        id: hiddenApps
        Column {
            id: hiddenList
            spacing: PrismTheme.dp(6)

            EmptyNote {
                visible: !IrisAppMenuStore.hidden.length
                text: Translation.tr("No hidden apps.")
            }
            Repeater {
                model: IrisAppMenuStore.hidden
                delegate: RowLayout {
                    id: hiddenRow
                    required property string modelData
                    width: hiddenList.width
                    spacing: PrismTheme.dp(8)
                    MenuLabel {
                        id: hiddenLabel
                        Layout.fillWidth: true
                        entry: IrisAppMenuStore.byId[hiddenRow.modelData]
                        title: root.appName(entry)
                    }
                    PrismPill {
                        tone: "quiet"
                        glyph: "visibility"
                        text: Translation.tr("Restore")
                        Accessible.name: Translation.tr("Restore %1").arg(hiddenLabel.title)
                        enabled_: root.editable
                        onClicked: IrisAppMenuStore.setHidden(hiddenRow.modelData, false)
                    }
                }
            }
        }
    }
}
