// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: root
    visible: false
    readonly property string runtime: Quickshell.env('XDG_RUNTIME_DIR')
    readonly property string executable: Quickshell.env('XGAMES_BACKEND') || '/usr/bin/xgamesd'
    readonly property bool connected: pipe.connected
    property bool ready: false
    property bool loading: false
    property bool refreshAgain: false
    property int serial: 0
    property var pending: ({})
    property var games: []
    property var collections: []
    property var prefixes: []
    property var runners: []
    property var jobs: []
    property var settings: ({})
    property var sessions: []
    property var paths: ({})
    property var tools: ({})
    property string version: ''
    property bool autoImported: false
    property string errorMessage: ''
    property string notice: ''

    function showError(error: var): void {
        if (error) root.errorMessage = L.error(String(error.message ?? error));
    }

    function call(method: string, params: var, callback: var): void {
        if (!connected) {
            const outcome = { message: 'Connection to X Games was lost', code: -32000 };
            if (callback) callback(null, outcome); else showError(outcome);
            return;
        }
        const id = ++serial;
        if (callback) pending[id] = callback;
        pipe.write(JSON.stringify({ jsonrpc: '2.0', id: id, method: method, params: params || {} }) + '\n');
        pipe.flush();
    }

    function refresh(): void {
        if (!connected) return;
        if (loading) { refreshAgain = true; return; }
        loading = true;
        call('app.state', {}, (result, error) => {
            loading = false;
            if (error) { showError(error); return; }
            games = result.games;
            collections = result.collections;
            prefixes = result.prefixes;
            runners = result.runners;
            settings = result.settings;
            sessions = result.sessions;
            jobs = result.jobs;
            paths = result.paths;
            tools = result.tools;
            version = result.version;
            ready = true;
            if (refreshAgain) { refreshAgain = false; Qt.callLater(refresh); }
            if (!autoImported && settings.autoImport) {
                autoImported = true;
                scan(false);
            }
        });
    }

    function scan(announce: bool): void {
        call('library.scan', {}, (result, error) => {
            if (error) { showError(error); return; }
            if (announce) notice = L.t('Scan complete: %1 found, %2 new', 'Verificação concluída: %1 encontrados, %2 novos')
                .arg(result.discovered).arg(result.imported);
        });
    }

    function receive(line: string): void {
        let packet;
        try { packet = JSON.parse(line); } catch (_) { return; }
        if (packet.jsonrpc !== '2.0') return;
        if (packet.id !== undefined) {
            const callback = pending[packet.id];
            delete pending[packet.id];
            if (callback) callback(packet.result, packet.error ?? null);
            else if (packet.error) showError(packet.error);
            return;
        }
        switch (packet.method) {
        case 'app.changed': refresh(); break;
        case 'jobs.changed': jobs = packet.params.items; break;
        case 'sessions.changed': sessions = packet.params.items; break;
        }
    }

    function reconnect(): void {
        if (connected || launch.running || !runtime.startsWith('/')) return;
        launch.running = true;
    }

    Process {
        id: launch
        command: [root.executable, 'start']
        onExited: (code, status) => {
            if (code === 0) pipe.connected = true;
            else {
                root.showError({ message: 'The X Games service could not be started' });
                retry.restart();
            }
        }
    }
    Socket {
        id: pipe
        path: root.runtime + '/xgames/service.sock'
        parser: SplitParser { onRead: line => root.receive(line) }
        onError: retry.restart()
        onConnectionStateChanged: {
            if (connected) {
                retry.stop();
                Qt.callLater(root.refresh);
            } else {
                const callbacks = root.pending;
                root.pending = ({});
                root.loading = false;
                root.ready = false;
                root.refreshAgain = false;
                for (const id in callbacks) callbacks[id](null, { message: 'Connection to X Games was lost', code: -32000 });
                retry.restart();
            }
        }
    }
    Timer { id: retry; interval: 1500; onTriggered: root.reconnect() }
    Component.onCompleted: {
        if (!runtime.startsWith('/')) showError({ message: 'The X Games service could not be started' });
        else reconnect();
    }
}
