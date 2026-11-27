pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core

RowLayout {
    id: root

    property var spec: null
    property bool reveal: false
    readonly property bool blocked: !spec || (spec.locked?.() ?? false)
    readonly property int minimum: spec?.minimum ?? 1
    readonly property string saved: spec?.secret?.() ?? ""
    spacing: PrismTheme.dp(8)
    onSavedChanged: { if (field) field.input.text = saved; reveal = false; }
    onVisibleChanged: if (!visible) { if (field) field.input.text = saved; reveal = false; }

    function submit(): void {
        if (root.blocked || field.input.text.length < root.minimum) return;
        root.spec.submit(field.input.text);
        if (!root.spec.secret) field.input.text = "";
        root.reveal = false;
    }

    PrismField {
        id: field
        Layout.fillWidth: true
        enabled: !root.blocked
        Accessible.name: Translation.tr("Password")
        placeholder: Translation.tr(String(root.spec?.placeholder ?? "Password"))
        onEntered: root.submit()
        Component.onCompleted: input.text = root.saved
    }
    Binding { target: field.input; property: "echoMode"; value: root.reveal ? TextInput.Normal : TextInput.Password }
    Binding { target: field.input; property: "inputMethodHints"; value: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhHiddenText }
    Binding { target: field.input; property: "maximumLength"; value: root.spec?.maximum ?? 32767 }
    PrismPill {
        visible: root.spec?.secret !== undefined
        text: Translation.tr(root.reveal ? "Hide" : "Show")
        tone: "quiet"
        onClicked: root.reveal = !root.reveal
    }
    PrismPill {
        visible: root.spec?.cancel !== undefined
        text: Translation.tr("Cancel")
        tone: "quiet"
        enabled: !root.blocked
        onClicked: { field.input.text = ""; root.spec.cancel(); }
    }
    PrismPill {
        text: Translation.tr(String(root.spec?.button ?? "Connect"))
        enabled: !root.blocked && field.input.text.length >= root.minimum
        onClicked: root.submit()
    }
}
