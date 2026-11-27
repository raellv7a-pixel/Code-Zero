pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io
import Quickshell.Bluetooth
import Ryoku.Ui.Singletons as Ui

QtObject {
    id: root

    property bool active: false
    readonly property var adapter: Bluetooth.defaultAdapter ?? null
    readonly property bool enabled: adapter?.enabled === true
    readonly property bool discovering: adapter?.discovering === true
    readonly property bool blocked: hardBlocked || softBlocked || adapter?.state === BluetoothAdapterState.Blocked
    readonly property bool available: !!adapter || hardwarePresent
    property bool hardwarePresent: false
    property bool softBlocked: false
    property bool hardBlocked: false
    property bool ownsDiscovery: false
    property string picked: ""
    property string error: ""
    property bool micKnown: false
    property bool micEnabled: true
    readonly property bool micBusy: micWrite.running || micRead.running
    readonly property bool serviceBusy: service.running
    readonly property bool pairBusy: pair.running
    readonly property bool powerBusy: power.running
    readonly property var devices: Bluetooth.devices.values.filter(d => d && d.address).sort((a, b) =>
        root.rank(a) - root.rank(b) || String(a.name || a.address).localeCompare(String(b.name || b.address)))
    readonly property var selected: devices.find(d => d.address === picked) ?? devices[0] ?? null

    function rank(d: var): int { return d.connected ? 0 : d.paired ? 1 : d.name ? 2 : 3; }
    function deviceStatus(d: var): string {
        if (!d) return "";
        const state = d.connected ? Ui.I18n.tr("Connected") : d.paired ? Ui.I18n.tr("Paired") : Ui.I18n.tr("Not paired");
        const battery = Number(d.battery) || 0;
        return d.connected && battery > 0 ? state + " · " + Math.round(battery <= 1 ? battery * 100 : battery) + "%" : state;
    }
    function refresh(): void {
        if (!root.active) return;
        rfkill.running = true;
        micRead.running = true;
    }
    onActiveChanged: {
        if (active) root.refresh();
        else if (ownsDiscovery) root.endDiscovery();
    }
    onAdapterChanged: if (active) rfkill.running = true
    onDiscoveringChanged: {
        if (discovering && ownsDiscovery) discoverTimeout.restart();
        else if (!discovering && discoverTimeout.running) {
            discoverTimeout.stop();
            ownsDiscovery = false;
        }
    }
    function endDiscovery(): void {
        if (root.adapter) root.adapter.discovering = false;
        root.ownsDiscovery = false;
    }
    function toggleScan(): void {
        if (!root.adapter || !root.enabled) return;
        if (root.discovering) { root.endDiscovery(); return; }
        root.ownsDiscovery = true;
        root.adapter.discovering = true;
    }
    function setEnabled(on: bool): void {
        if (root.hardBlocked || power.running) return;
        root.error = "";
        power.exec(["ryoku-bluetooth-power", on ? "on" : "off"]);
    }
    function activate(): void {
        const d = root.selected;
        if (!d || !root.enabled || pair.running) return;
        root.error = "";
        if (d.connected) { d.disconnect(); return; }
        if (root.discovering) root.endDiscovery();
        pair.exec(["ryoku-bluetooth-link", d.address]);
    }
    function setMic(on: bool): void {
        if (!root.micKnown || root.micBusy) return;
        root.error = "";
        micWrite.exec(["ryoku-bt-audio", "mic", on ? "on" : "off"]);
    }
    function startService(): void {
        if (!service.running) { root.error = ""; service.running = true; }
    }

    property Timer discoverTimeout: Timer { id: discoverTimeout; interval: 25000; onTriggered: root.endDiscovery() }
    property Process rfkill: Process {
        id: rfkill
        environment: ({ LC_ALL: "C" })
        command: ["rfkill", "-n", "-o", "TYPE,SOFT,HARD", "list", "bluetooth"]
        stdout: StdioCollector { onStreamFinished: {
            const rows = text.trim().split("\n").map(line => line.trim().split(/\s+/)).filter(fields => fields[0] === "bluetooth");
            root.hardwarePresent = rows.length > 0;
            root.softBlocked = rows.some(fields => fields[1] === "blocked");
            root.hardBlocked = rows.some(fields => fields[2] === "blocked");
        } }
    }
    property Process power: Process {
        id: power
        onExited: code => { if (code !== 0) root.error = Ui.I18n.tr("Could not change Bluetooth power."); rfkill.running = true; }
    }
    property Process pair: Process {
        id: pair
        onExited: code => { if (code !== 0) root.error = Ui.I18n.tr("Pairing failed"); }
    }
    property Process service: Process {
        id: service
        command: ["pkexec", "ryoku-host", "svc", "--system", "enable", "--now", "bluetooth"]
        onExited: code => { if (code !== 0) root.error = Ui.I18n.tr("Could not start the bluetooth service."); rfkill.running = true; }
    }
    property Process micRead: Process {
        id: micRead
        command: ["ryoku-bt-audio", "mic"]
        stdout: StdioCollector { id: micResult }
        onExited: code => {
            const value = micResult.text.trim();
            root.micKnown = code === 0 && (value === "on" || value === "off");
            if (root.micKnown) root.micEnabled = value === "on";
        }
    }
    property Process micWrite: Process {
        id: micWrite
        onExited: code => { if (code !== 0) root.error = Ui.I18n.tr("Could not change the Bluetooth microphone setting."); micRead.running = true; }
    }
}
