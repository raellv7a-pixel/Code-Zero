pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core
import "ryokuSettings/Singletons" as Ryoku

ColumnLayout {
    id: root

    property var spec: null
    readonly property string uuid: spec?.ipUuid?.() ?? ""
    readonly property bool tunnel: spec?.tunnel === true
    property string method: "auto"
    property string address: ""
    property string gateway: ""
    property string dns: ""
    property string error: ""
    property bool busy: false
    property bool loaded: false
    property int seconds: 0
    property double deadline: 0
    readonly property bool locked: !root.loaded || root.busy || root.seconds > 0 || !Ryoku.NetworkTopic.ready
    spacing: PrismTheme.dp(8)
    onUuidChanged: if (uuid) root.open();

    function open(): void {
        root.error = "";
        root.busy = false;
        root.loaded = false;
        root.deadline = Ryoku.NetworkTopic.ipStashed(root.uuid)?.revertUntil ?? 0;
        root.tick();
        if (root.seconds === 0) Ryoku.NetworkTopic.ipStash(root.uuid, null);
        root.load();
    }
    function load(): void {
        const uuid = root.uuid;
        if (!uuid) return;
        root.loaded = false;
        Ryoku.NetworkTopic.ipGet(uuid, (ok, why, data) => {
            if (root.uuid !== uuid) return;
            if (!ok || !data) { root.error = why || Translation.tr("Could not read this network's IP settings."); return; }
            root.method = root.tunnel || data.method === "manual" ? "manual" : "auto";
            root.address = data.address || "";
            root.gateway = data.gateway || "";
            root.dns = (data.dns ?? []).join(", ");
            root.loaded = true;
        });
    }
    function apply(): void {
        if (root.locked || (root.method === "manual" && !root.address.trim())) return;
        const uuid = root.uuid;
        root.busy = true;
        root.error = "";
        Ryoku.NetworkTopic.ipSet(uuid, { method: root.method, address: root.method === "manual" ? root.address.trim() : "",
            gateway: root.method === "manual" && !root.tunnel ? root.gateway.trim() : "", dns: root.dns.split(/[\s,]+/).filter(s => s) },
            (ok, why, result) => {
                const until = result?.revertSeconds > 0 ? Date.now() + result.revertSeconds * 1000 : 0;
                if (ok && until) Ryoku.NetworkTopic.ipStash(uuid, { revertUntil: until });
                if (root.uuid !== uuid) return;
                root.busy = false;
                if (!ok) { root.error = why || Translation.tr("Could not apply these settings."); return; }
                root.deadline = until;
                root.tick();
            });
    }
    function tick(): void { root.seconds = Math.max(0, Math.ceil((root.deadline - Date.now()) / 1000)); }
    function settle(keep: bool): void {
        const uuid = root.uuid;
        const done = (ok, why) => {
            if (ok) Ryoku.NetworkTopic.ipStash(uuid, null);
            if (root.uuid !== uuid) return;
            root.busy = false;
            if (!ok) { root.error = why || Translation.tr("The settings were already undone."); return; }
            root.deadline = 0;
            root.tick();
            root.load();
        };
        if (root.busy || root.seconds === 0 || !Ryoku.NetworkTopic.ready) return;
        root.busy = true;
        root.error = "";
        if (keep) Ryoku.NetworkTopic.ipConfirm(uuid, done);
        else Ryoku.NetworkTopic.ipRevert(uuid, done);
    }
    Timer {
        interval: 1000
        repeat: true
        running: root.seconds > 0 && root.visible
        onTriggered: {
            root.tick();
            if (root.seconds === 0) {
                Ryoku.NetworkTopic.ipStash(root.uuid, null);
                reload.restart();
            }
        }
    }
    Timer { id: reload; interval: 1500; onTriggered: root.load() }
    onVisibleChanged: if (visible && deadline > 0 && deadline <= Date.now()) open()

    PrismChoice {
        visible: !root.tunnel
        enabled: !root.locked
        room: root.width
        choices: [{ label: "Automatic (DHCP)", value: "auto" }, { label: "Manual", value: "manual" }]
        current: root.method
        onPicked: value => root.method = value
    }
    PrismText { visible: root.method === "manual"; text: Translation.tr("Address (CIDR)") }
    PrismField {
        visible: root.method === "manual"
        enabled: !root.locked
        Layout.fillWidth: true
        placeholder: root.tunnel ? "10.0.0.2/32" : "192.168.1.50/24"
        text: root.address
        onEdited: value => root.address = value
    }
    PrismText { visible: root.method === "manual" && !root.tunnel; text: Translation.tr("Gateway") }
    PrismField {
        visible: root.method === "manual" && !root.tunnel
        enabled: !root.locked
        Layout.fillWidth: true
        placeholder: "192.168.1.1"
        text: root.gateway
        onEdited: value => root.gateway = value
    }
    PrismText { text: Translation.tr("DNS") }
    RowLayout {
        Layout.fillWidth: true
        spacing: PrismTheme.dp(8)
        PrismField {
            enabled: !root.locked
            Layout.fillWidth: true
            placeholder: Translation.tr(root.tunnel ? "none" : "from the network")
            text: root.dns
            onEdited: value => root.dns = value
        }
        PrismPill {
            visible: root.seconds === 0
            enabled: !root.locked && (root.method === "auto" || !!root.address.trim())
            text: Translation.tr(root.busy ? "Applying..." : "Apply")
            onClicked: root.apply()
        }
    }
    RowLayout {
        visible: root.seconds > 0
        Layout.fillWidth: true
        spacing: PrismTheme.dp(8)
        PrismText { Layout.fillWidth: true; wrapMode: Text.WordWrap; text: Translation.tr("Keep these settings? Reverting in %1 s").arg(root.seconds) }
        PrismPill { enabled: !root.busy; text: Translation.tr("Keep"); onClicked: root.settle(true) }
        PrismPill { enabled: !root.busy; text: Translation.tr("Revert now"); onClicked: root.settle(false) }
    }
    PrismText { visible: !!root.error; Layout.fillWidth: true; wrapMode: Text.WordWrap; text: root.error }
}
