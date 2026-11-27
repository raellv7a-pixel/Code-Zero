pragma ComponentBehavior: Bound

import QtQuick
import Ryoku.Ui.Singletons as Ui
import "ryokuSettings/Singletons" as Ryoku

QtObject {
    id: root

    property bool active: false
    property string chosen: ""
    readonly property var profiles: Ryoku.NetworkTopic.wireguard.map(t => Object.assign({ wireguard: true }, t)).concat(Ryoku.NetworkTopic.vpn)
    readonly property var selected: profiles.find(p => p.uuid === chosen) ?? profiles[0] ?? null
    readonly property string uuid: selected?.uuid ?? ""
    readonly property bool hasDetails: !!info && opened && !!uuid
    readonly property bool wireguard: hasDetails && info.type === "wireguard"
    readonly property var peer: wireguard ? (info.peers?.[0] ?? null) : null
    property bool opened: false
    property bool busy: false
    property bool reading: false
    property var info: null
    property string error: ""
    property string notice: ""
    property string exportPath: ""
    property bool removeArmed: false
    property string name: ""
    property string endpoint: ""
    property string allowed: ""
    property string keepalive: ""

    onUuidChanged: {
        info = null;
        exportPath = "";
        removeArmed = false;
        if (active && opened) root.load(true);
    }
    onActiveChanged: if (!active) opened = false
    function toggleDetails(): void {
        root.opened = !root.opened;
        if (root.opened) root.load(true);
    }
    function load(fill: bool): void {
        if (!root.uuid || (!fill && (root.busy || root.reading))) return;
        const uuid = root.uuid;
        root.reading = true;
        Ryoku.NetworkTopic.vpnGet(uuid, (ok, why, data) => {
            if (root.uuid !== uuid) return;
            root.reading = false;
            if (!ok || !data) { root.error = why || Ui.I18n.tr("Could not read this connection."); return; }
            root.info = data;
            if (fill) {
                root.name = data.name || "";
                root.endpoint = root.peer?.endpoint ?? "";
                root.allowed = (root.peer?.allowedIps ?? []).join(", ");
                root.keepalive = root.peer?.keepalive ? String(root.peer.keepalive) : "";
            }
        });
    }
    function begin(): void { root.busy = true; root.error = ""; root.notice = ""; }
    function done(ok: bool, why: string): void {
        root.busy = false;
        if (!ok) root.error = why || Ui.I18n.tr("The VPN change failed.");
    }
    function importFile(path: string): void {
        if (!Ryoku.NetworkTopic.ready || root.busy || !path) return;
        root.begin();
        Ryoku.NetworkTopic.wireguardImport(path, root.done);
    }
    function connect(value: bool): void {
        if (!root.uuid || !Ryoku.NetworkTopic.ready || root.busy) return;
        root.begin();
        const done = (ok, why) => {
            root.done(ok, why);
            if (ok && root.opened) root.load(false);
        };
        if (root.selected.wireguard) Ryoku.NetworkTopic.wireguardSet(root.uuid, value, done);
        else Ryoku.NetworkTopic.vpnSet(root.uuid, value, done);
    }
    function setAutoconnect(value: bool): void {
        if (!root.hasDetails || root.busy) return;
        root.begin();
        Ryoku.NetworkTopic.vpnSetAutoconnect(root.uuid, value, (ok, why) => { root.done(ok, why); if (ok) root.load(false); });
    }
    function save(): void {
        if (!root.peer || !root.name.trim() || root.busy) return;
        const keepalive = root.keepalive.trim();
        const seconds = Number(keepalive || "0");
        if ((keepalive && !/^\d+$/.test(keepalive)) || seconds > 65535) {
            root.error = Ui.I18n.tr("Keepalive is a number of seconds, 0 to turn it off.");
            return;
        }
        root.begin();
        Ryoku.NetworkTopic.wgEdit(root.uuid, { name: root.name, publicKey: root.peer.publicKey,
            endpoint: root.endpoint.trim(), allowedIps: root.allowed.split(/[\s,]+/).filter(s => s), keepalive: seconds },
            (ok, why, result) => {
                root.done(ok, why);
                if (!ok) return;
                root.notice = Ui.I18n.tr(result?.applied === false ? "Saved. Reconnect the tunnel to use it." : "Saved.");
                root.load(true);
            });
    }
    function openConf(): void {
        if (!root.wireguard || root.busy) return;
        root.begin();
        Ryoku.NetworkTopic.wgExport(root.uuid, (ok, why, result) => {
            root.done(ok, why);
            if (!ok || !result?.path) return;
            root.exportPath = result.path;
            Ui.Spawn.runApp(["xdg-open", result.path], { label: "editor" });
        });
    }
    function replace(): void {
        if (!root.wireguard || !root.exportPath || root.busy) return;
        root.begin();
        Ryoku.NetworkTopic.wgReplace(root.uuid, root.exportPath, (ok, why, result) => {
            root.done(ok, why);
            if (ok && result?.uuid) {
                root.exportPath = "";
                root.chosen = result.uuid;
            }
        });
    }
    function remove(): void {
        if (!root.wireguard || root.busy) return;
        if (!root.removeArmed) { root.removeArmed = true; confirmTimeout.restart(); return; }
        confirmTimeout.stop();
        root.removeArmed = false;
        root.begin();
        Ryoku.NetworkTopic.wireguardDelete(root.uuid, root.done);
    }
    function label(p: var): string { return p.name || p.uuid; }
    function state(p: var): string {
        if (!p) return "";
        return [p.wireguard ? "WireGuard" : p.service || "VPN",
            p.connecting ? Ui.I18n.tr("Connecting...") : p.active ? p.ip4 || Ui.I18n.tr("Connected") : Ui.I18n.tr("Off")].join(" · ");
    }
    function bytes(value: real): string {
        const units = ["B", "kB", "MB", "GB", "TB"];
        let unit = 0;
        while (value >= 1000 && unit + 1 < units.length) { value /= 1000; ++unit; }
        return (unit ? value.toFixed(1) : value) + " " + units[unit];
    }
    readonly property string traffic: wireguard && info.active ? Ui.I18n.tr("%1 received  ·  %2 sent")
        .arg(root.bytes(info.rxBytes ?? 0)).arg(root.bytes(info.txBytes ?? 0)) : ""
    property Timer poll: Timer { interval: 2000; repeat: true; running: root.active && root.wireguard && root.selected?.active === true; onTriggered: root.load(false) }
    property Timer confirmTimeout: Timer { id: confirmTimeout; interval: 3000; onTriggered: root.removeArmed = false }
}
