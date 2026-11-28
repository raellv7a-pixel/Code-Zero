pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property var status: ({})
    property bool ready: false
    property string error: ""
    property string operation: ""
    property double detailsUntil: 0
    property bool reading: false
    property bool rescan: false
    property bool waitingUpdate: false
    property string query: ""
    property int epoch: 0
    property int readEpoch: 0
    property int readRequestId: 0
    property bool statusFailed: false
    readonly property string path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/ryoku-shell.sock"
    readonly property bool busy: operation !== "" || waitingUpdate
    readonly property bool on: status.state === "on"
    readonly property bool transitioning: status.state === "starting" || status.state === "stopping"
    readonly property bool locked: !ready || busy || !!status.issue || (status.candidates?.length ?? 0) > 0
    readonly property var adapters: status.devices ?? []
    readonly property bool canToggle: !locked && !transitioning && (on || (status.radio && !!root.adapter))
    readonly property var adapter: root.adapters.find(d => d.name === (status.interface || status.activeDevice))
        ?? (status.interface ? null : root.adapters.find(d => d.idle) ?? root.adapters[0] ?? null)

    property string request: ""
    property var completion: null
    property int nextId: 0
    property int requestId: 0

    function call(method, args, kind, done): bool {
        if (root.operation !== "") return false;
        root.operation = kind;
        root.completion = done;
        root.requestId = ++root.nextId;
        root.request = "call network.hotspot" + method + " " + JSON.stringify(Object.assign({ id: root.requestId }, args)) + "\n";
        deadline.interval = kind === "change" ? 46000 : 13000;
        deadline.restart();
        if (ctl.connected) root.send();
        else ctl.connected = true;
        return true;
    }

    function send(): void {
        if (root.request === "") return;
        ctl.write(root.request);
        ctl.flush();
        root.request = "";
    }

    function finish(ok, reason, result): void {
        if (root.operation === "") return;
        deadline.stop();
        const kind = root.operation;
        const done = root.completion;
        root.request = "";
        root.completion = null;
        if (kind === "change") root.waitingUpdate = true;
        root.operation = "";
        if (!ok) root.error = I18n.tr(reason || "The hotspot request failed.");
        try {
            if (done) done(ok, result);
        } finally {
            if (kind === "change") root.refresh(false);
        }
    }

    function reply(line): void {
        try {
            const response = JSON.parse(line);
            if (response.id === root.requestId)
                root.finish(response.ok === true, response.error ?? "", response.result);
        } catch (_) { }
    }

    function refresh(details: bool): void {
        if (details) root.detailsUntil = Date.now() + 5500;
        if (root.operation === "change") return;
        if (root.reading) { root.rescan = true; return; }
        root.reading = true;
        root.readEpoch = root.epoch;
        root.readRequestId = ++root.nextId;
        root.query = "call network.hotspotGet " + JSON.stringify({ id: root.readRequestId, details: Date.now() < root.detailsUntil }) + "\n";
        readDeadline.restart();
        if (reader.connected) root.sendQuery();
        else reader.connected = true;
    }

    function sendQuery(): void {
        if (root.query === "") return;
        reader.write(root.query);
        reader.flush();
        root.query = "";
    }

    function receiveStatus(response): void {
        if (!root.reading) return;
        readDeadline.stop();
        root.query = "";
        root.reading = false;
        if (root.readEpoch === root.epoch) {
            root.ready = response?.ok === true;
            root.waitingUpdate = false;
            root.statusFailed = !root.ready;
            if (root.ready) {
                const result = response.result;
                if (JSON.stringify(root.status) !== JSON.stringify(result)) root.status = result;
            } else {
                root.status = ({});
            }
        }
        if (root.rescan) {
            root.rescan = false;
            root.refresh(false);
        }
    }

    function command(action, changes, done): bool {
        if (!ready || busy || (locked && action !== "adopt")) return false;
        ++root.epoch; // any status read already in flight may describe the old profile
        root.error = "";
        return root.call("Change", Object.assign({ action: action, uuid: status.uuid ?? "", revision: status.revision ?? "" }, changes), "change", done);
    }

    function toggle(done): void {
        if (root.canToggle) root.command(root.on ? "stop" : "start", {}, done);
    }

    function share(qr, done): bool {
        if (root.locked || !root.status.uuid) return false;
        const started = root.call("Share", { uuid: root.status.uuid, qr: qr }, "share", done);
        if (started) root.error = "";
        return started;
    }

    Timer {
        id: readDeadline
        interval: 9000
        onTriggered: {
            root.receiveStatus(null);
            if (!root.reading) reader.connected = false;
        }
    }

    Socket {
        id: reader
        path: root.path
        parser: SplitParser { onRead: line => {
            let reply;
            try { reply = JSON.parse(line); } catch (_) {}
            if (reply?.id === root.readRequestId) root.receiveStatus(reply);
        } }
        onConnectionStateChanged: {
            if (connected) root.sendQuery();
            else root.receiveStatus(null);
        }
    }

    Timer {
        id: deadline
        onTriggered: {
            ctl.connected = false;
            root.finish(false, I18n.tr("The shell daemon did not answer."), null);
        }
    }

    Socket {
        id: ctl
        path: root.path
        parser: SplitParser { onRead: line => root.reply(line) }
        onConnectionStateChanged: {
            if (connected) root.send();
            else if (root.operation !== "") root.finish(false, I18n.tr("The shell daemon is unavailable."), null);
        }
    }
}
