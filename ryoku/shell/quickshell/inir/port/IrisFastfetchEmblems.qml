pragma ComponentBehavior: Bound

import QtQuick
import Ryoku.Ui as Ui
import qs
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core

Column {
    id: root
    property var spec: null
    readonly property var settings: IrisFastfetchSettings
    readonly property bool editable: !settings.blocked && settings.fileLogo
    readonly property bool imageMode: settings.imageLogo
    readonly property var art: imageMode ? settings.brandArt.concat(settings.installedArt) : []
    spacing: PrismTheme.dp(8)

    DropArea {
        id: dropTarget
        width: root.width
        height: dropBox.implicitHeight
        enabled: root.editable
        onDropped: event => {
            if (!event.hasUrls || !event.urls.length) return;
            const path = root.settings.filePath(event.urls[0]);
            if (!path) return;
            root.settings.importLogo(path, root.imageMode ? "image" : "ascii");
            event.acceptProposedAction();
        }

        Column {
            id: dropBox
            width: dropTarget.width
            spacing: PrismTheme.dp(5)

            PrismPill {
                tone: "quiet"
                glyph: "upload_file"
                enabled_: root.editable
                text: Translation.tr(root.imageMode ? "Import an image" : "Import ASCII art")
                onClicked: picker.open()
            }
            PrismText {
                width: dropBox.width
                font.pixelSize: PrismTheme.small
                color: dropTarget.containsDrag ? PrismTheme.ink : PrismTheme.ink2
                text: Translation.tr(root.imageMode ? "Or drop a PNG, JPEG, WebP or SVG here. SVG is converted to PNG."
                    : "Or drop a text file containing ASCII art here.")
                wrapMode: Text.Wrap
            }
        }
    }

    Flow {
        width: root.width
        spacing: PrismTheme.dp(8)
        visible: root.imageMode

        Repeater {
            model: root.art
            delegate: Column {
                id: emblem
                required property var modelData
                readonly property bool selected: root.settings.expand(root.settings.logo.source) === root.settings.expand(modelData.path)
                width: Math.min(root.width, PrismTheme.dp(120))
                spacing: PrismTheme.dp(4)

                Rectangle {
                    id: tile
                    width: emblem.width
                    height: PrismTheme.dp(73)
                    radius: PrismTheme.dp(10)
                    color: "transparent"
                    border.color: emblem.selected ? PrismTheme.ink : PrismTheme.line
                    border.width: 1

                    Image {
                        id: artwork
                        anchors.centerIn: tile
                        width: tile.width - PrismTheme.dp(12)
                        height: tile.height - PrismTheme.dp(12)
                        source: root.settings.fileUrl(emblem.modelData.path)
                        sourceSize.width: 144
                        sourceSize.height: 144
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                    }
                    PrismText {
                        anchors.centerIn: tile
                        visible: artwork.status === Image.Error
                        text: Translation.tr("Unavailable")
                        font.pixelSize: PrismTheme.small
                        color: PrismTheme.ink2
                    }
                    HoverHandler {
                        enabled: root.editable && artwork.status === Image.Ready
                        cursorShape: Qt.PointingHandCursor
                    }
                    TapHandler {
                        enabled: root.editable && artwork.status === Image.Ready
                        onTapped: root.settings.pickArt(emblem.modelData.path)
                    }
                }
                PrismText {
                    width: emblem.width
                    horizontalAlignment: Text.AlignHCenter
                    font.pixelSize: PrismTheme.small
                    text: Translation.tr(emblem.modelData.name)
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: emblem.selected ? PrismTheme.ink : PrismTheme.ink2
                }
                PrismPill {
                    anchors.horizontalCenter: emblem.horizontalCenter
                    tone: "quiet"
                    text: Translation.tr("Use emblem")
                    visible: !emblem.selected
                    enabled_: root.editable && artwork.status === Image.Ready
                    onClicked: root.settings.pickArt(emblem.modelData.path)
                }
                PrismPill {
                    anchors.horizontalCenter: emblem.horizontalCenter
                    tone: "quiet"
                    glyph: "delete"
                    visible: !!emblem.modelData.id
                    enabled_: root.editable && !root.settings.dirty
                    text: Translation.tr(root.settings.confirmation === "emblem:" + emblem.modelData.id ? "Confirm" : "Remove")
                    onClicked: root.settings.removeEmblem(emblem.modelData.id, emblem.modelData.path)
                }
            }
        }
    }

    Ui.FileDialogHost {
        id: picker
        title: Translation.tr(root.imageMode ? "Choose a logo image" : "Choose an ASCII art file")
        nameFilters: root.imageMode ? [Translation.tr("Images") + " (*.svg *.png *.jpg *.jpeg *.webp)"]
            : [Translation.tr("Text files") + " (*.txt *.ascii *.art)", Translation.tr("All files") + " (*)"]
        onShowingChanged: GlobalStates.setSettingsNativeDialogVisible("fastfetch-emblem-import", showing)
        Component.onDestruction: {
            if (showing) GlobalStates.setSettingsNativeDialogVisible("fastfetch-emblem-import", false);
        }
        onAccepted: root.settings.importLogo(root.settings.filePath(selectedFile), root.imageMode ? "image" : "ascii")
    }
}
