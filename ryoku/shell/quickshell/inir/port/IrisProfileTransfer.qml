pragma ComponentBehavior: Bound
import QtQuick
import Ryoku.Ui as Ui
import qs
import qs.services
import qs.modules.iris.prism.controls
import qs.ryokuPort

PrismPill {
    id: root
    property var spec: null
    readonly property bool exporting: spec?.operation === "export"
    readonly property string dialogKey: "profile-picker-" + (exporting ? "export" : "import")
    text: exporting ? Translation.tr("Choose folder") : Translation.tr("Choose profile")
    tone: "quiet"
    enabled: !!spec && !(spec.locked?.() ?? false)
    onClicked: picker.open()

    Ui.FileDialogHost {
        id: picker
        title: root.exporting ? Translation.tr("Export profile to a folder") : Translation.tr("Import a Code-Zero profile")
        folders: root.exporting
        nameFilters: [Translation.tr("Code-Zero profiles") + " (*.ryoprofile)"]
        onShowingChanged: GlobalStates.setSettingsNativeDialogVisible(root.dialogKey, showing)
        Component.onDestruction: {
            if (showing) GlobalStates.setSettingsNativeDialogVisible(root.dialogKey, false);
        }
        onAccepted: IrisProfileSettings.transfer(root.exporting ? "export" : "import",
            root.exporting ? selectedFolder : selectedFile)
    }
}
