pragma ComponentBehavior: Bound

import QtQuick
import Ryoku.Ui as Ui
import qs
import qs.services
import qs.modules.iris.prism.controls

PrismPill {
    id: root
    property var spec: null
    text: Translation.tr("Import .conf")
    tone: "quiet"
    enabled: !!spec && !(spec.locked?.() ?? false)
    onClicked: picker.open()

    Ui.FileDialogHost {
        id: picker
        title: Translation.tr("Import a WireGuard tunnel")
        nameFilters: [Translation.tr("WireGuard configuration") + " (*.conf)", Translation.tr("All files") + " (*)"]
        onShowingChanged: GlobalStates.setSettingsNativeDialogVisible("connections-wireguard-import", showing)
        Component.onDestruction: {
            if (showing) GlobalStates.setSettingsNativeDialogVisible("connections-wireguard-import", false);
        }
        onAccepted: {
            const url = String(selectedFile);
            if (url.startsWith("file://")) root.spec?.importFile?.(decodeURIComponent(url.slice(7)));
        }
    }
}
