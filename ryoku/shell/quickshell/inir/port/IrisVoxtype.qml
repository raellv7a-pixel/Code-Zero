// SPDX-License-Identifier: GPL-3.0-or-later
// See VoxType v1.3.2: src/app/status.rs, src/osd/session.rs and
// quickshell/voxtype-shared/{StateReader,AudioBridge}.qml (MIT).
pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.iris.style

Singleton {
    id: root

    readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") + "/voxtype"
    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config"
    readonly property string userConfigPath: configHome + "/voxtype/config.toml"
    readonly property string preferencesPath: configHome + "/ryoku/style-x-voice.json"
    readonly property string program: decodeURIComponent(Qt.resolvedUrl("voxtype/control.py").toString().replace(/^file:\/\//, ""))
    property var snapshot: ({})
    readonly property bool installed: snapshot.installed === true
    readonly property bool available: installed && Object.keys(snapshot.schema ?? {}).length > 0
    readonly property bool ready: _seenState && Number(snapshot.pid ?? 0) > 0
    readonly property bool busy: operation.running
    readonly property bool active: recording || transcribing
    readonly property bool meeting: _meeting
    readonly property bool recording: _daemonState === "recording" || _daemonState === "streaming"
    readonly property bool transcribing: _daemonState === "transcribing"
    readonly property string phase: suppressed ? "idle" : recording ? "recording" : transcribing ? "transcribing" : _result
    readonly property bool showIsland: snapshot.preferences?.showIsland ?? true
    readonly property bool showWaveform: snapshot.preferences?.showWaveform ?? true
    readonly property string shortcut: snapshot.preferences?.shortcut ?? ""
    property string boundShortcut: ""
    property string shortcutError: ""
    property string report: ""
    property var diagnosis: null
    property string error: ""
    property bool downloading: false
    property string downloadName: ""
    property real downloadProgress: -1
    property var waveform: []
    property int elapsed: 0
    readonly property string engine: String(value("engine") ?? "")
    readonly property string model: engine && value(engine + ".model") ? `${engine}:${value(engine + ".model")}` : ""
    readonly property string languageKey: has(engine + ".language") ? engine + ".language" : ""
    readonly property bool pending: snapshot.pending === true || _editedWhileRunning
    readonly property var catalog: (snapshot.models ?? []).map(m => Object.assign({value: `${m.engine}:${m.name}`}, m))
    readonly property var modelChoices: catalog.filter(m => m.installed).map(m => ({value: m.value, label: m.name}))

    property bool _seenState: false
    property bool _meeting: false
    property string _daemonState: "stopped"
    property string _result: "idle"
    property bool suppressed: false
    property double _startMs: 0
    property double _lastOutcome: Date.now()
    property double _lastFrame: 0
    property bool _applyRequested: true
    property bool _bindRequested: true
    property string _monitorKey: ""
    property string _bindSignature: ""
    property string _operation: ""
    property bool _heldShortcut: false
    property bool _editedWhileRunning: false
    property var _recordQueue: []

    function pumpRecording() {
        if (busy || !_recordQueue.length) return;
        const edge = _recordQueue.shift();
        operate("record", [edge]);
    }
    function shortcutEdge(edge) {
        if (!boundShortcut || !ready || meeting || _operation === "apply" || _operation === "stop") return;
        if (edge === "start") {
            if (active || _heldShortcut) return;
            _heldShortcut = true;
        } else if (edge === "stop") {
            if (!_heldShortcut) return;
            _heldShortcut = false;
        } else if (edge !== "toggle" || transcribing) {
            return;
        }
        if (_recordQueue.length >= 2) return;
        _recordQueue.push(edge);
        pumpRecording();
    }

    function has(key) { return Object.prototype.hasOwnProperty.call(snapshot.schema ?? {}, key); }
    function spec(key) { return snapshot.schema?.[key] ?? ({}); }
    function value(key) { return spec(key).value; }
    function choices(key) {
        if (key === "audio.device") {
            const devices = (snapshot.devices ?? []).map(d => ({value: d.name, label: d.default ? Translation.tr("System default") : d.name}));
            const saved = String(value(key) ?? "default");
            if (!devices.some(d => d.value === saved)) devices.push({value: saved, label: saved});
            return devices;
        }
        const names = {
            push_to_talk: "Hold to talk", toggle: "Press to toggle", auto: "Automatic", type: "Type at cursor",
            clipboard: "Clipboard", paste: "Paste at cursor", file: "File", default: "System default",
            append: "Append", overwrite: "Overwrite"
        };
        const languages = key && key === languageKey ? catalog.find(m => m.value === model)?.languages : null;
        const values = (languages || spec(key).choices || []).slice();
        if ((spec(key).open || languages) && value(key) && !values.includes(value(key))) values.push(value(key));
        return values.map(v => ({value: v, label: names[v] ? Translation.tr(names[v]) : v}));
    }

    function reason(code) {
        switch (code) {
        case "shortcut-invalid": return Translation.tr("Choose a key with optional Super, Ctrl, Alt or Shift modifiers.");
        case "shortcut-conflict": return Translation.tr("Another Hyprland shortcut already uses those keys.");
        case "shortcut-unavailable": return Translation.tr("Hyprland could not register the shortcut.");
        case "shortcut-hotkey": return Translation.tr("Turn off the VoxType keyboard listener and apply the change before assigning a native shortcut.");
        case "shortcut-state": return Translation.tr("VoxType needs its state file to use a native shortcut.");
        case "shortcut-enabled": return Translation.tr("Remove the native shortcut before enabling the VoxType keyboard listener.");
        case "service-external": return Translation.tr("This daemon is not managed by the VoxType systemd user service.");
        case "service": return Translation.tr("The VoxType user service did not complete the request.");
        case "busy": return Translation.tr("Finish the recording, transcription or meeting before applying this change.");
        case "selection": return Translation.tr("VoxType could not validate the selected model or backend.");
        case "setting": return Translation.tr("VoxType rejected this setting. The previous value was kept.");
        case "record": return Translation.tr("VoxType could not control the recording. Check the daemon and microphone.");
        default: return Translation.tr("VoxType did not complete the request.");
        }
    }

    function refresh() { refreshDelay.restart(); }
    function operate(verb, args) {
        if (busy) return;
        _operation = verb;
        if (verb !== "bind") report = "";
        operation.exec(["python3", program, verb, ...(args ?? [])]);
    }
    function set(key, next) {
        if (!has(key) || value(key) === next) return;
        operate(next === "" && spec(key).type !== "string" ? "unset" : "set",
            next === "" && spec(key).type !== "string" ? [key] : [key, String(next)]);
    }
    function preference(key, next) { operate("preference", [key, String(next)]); }
    function selectModel(next) {
        const entry = catalog.find(item => item.value === next && item.installed);
        if (entry && next !== model) operate("select", [entry.engine, entry.name]);
    }
    function setShortcut(chord) { operate("shortcut", [chord]); }
    function toggleRecording() {
        if (!ready || transcribing || meeting || busy) return;
        operate("record", [recording ? "stop" : "start"]);
    }
    function startDownload(next) {
        const entry = catalog.find(item => item.value === next && item.downloadable && !item.installed);
        if (!entry || downloading) return;
        report = "";
        downloadName = entry.name;
        downloadProgress = -1;
        downloading = true;
        const argv = snapshot.config ? ["voxtype", "--config", snapshot.config] : ["voxtype"];
        downloader.exec(["setsid", ...argv, "setup", "--download", "--model", entry.download_arg || entry.name,
            "--no-post-install", "--progress-format", "json"]);
    }
    function cancelDownload() {
        if (downloading && downloader.processId > 0)
            Quickshell.execDetached(["kill", "-TERM", "--", `-${downloader.processId}`]);
    }
    function openSettings(diagnostics) {
        IrisRyokuSettingsState.open(diagnostics ? "dictation-service/Diagnostics" : "dictation");
        if (diagnostics) operate("diagnose", []);
        refresh();
    }
    function advanced() { Quickshell.execDetached(["python3", program, "advanced"]); }

    function observe(next) {
        if (!["idle", "recording", "streaming", "transcribing", "stopped"].includes(next)) return;
        const wasActive = active;
        const wasRecording = recording;
        _seenState = next !== "stopped";
        _daemonState = next;
        if (next === "stopped") _heldShortcut = false;
        if (recording && !wasRecording) {
            _startMs = Date.now();
            elapsed = 0;
            waveform = [];
            _lastFrame = 0;
        }
        if (active) {
            resultTimer.stop();
            _result = "idle";
            error = "";
        } else if (wasActive) {
            // The result and word state are independent atomic/in-place files.
            // Re-read the metadata; never infer success from the idle edge.
            outcomeView.reload();
            if (next === "stopped") finish("error", Translation.tr("The VoxType daemon stopped during dictation."), 6500);
        }
        if (next === "stopped" || next === "idle" && !ready) refresh();
        if (next === "idle") scheduleWork.restart();
    }
    function updateElapsed() { elapsed = Math.max(0, Math.floor((Date.now() - _startMs) / 1000)); }
    function finish(next, message, interval) {
        _result = next;
        error = message;
        resultTimer.interval = interval;
        resultTimer.restart();
    }
    function acceptOutcome(text) {
        try {
            const result = JSON.parse(text);
            if (!(result.at_ms > _lastOutcome)) return;
            _lastOutcome = result.at_ms;
            if (result.suppressed || Date.now() - result.at_ms > 7000 || result.session_started_at_ms < _startMs - 1500) return;
            switch (result.outcome) {
            case "ok": finish("success", "", 1900); break;
            case "no_speech": case "empty": finish("error", Translation.tr("No speech was recognized."), 5000); break;
            case "no_input": finish("error", Translation.tr("No audio reached VoxType. Check the microphone."), 6500); break;
            case "too_short": finish("error", Translation.tr("Recording was too short."), 3200); break;
            case "output_failed": finish("error", Translation.tr("VoxType could not deliver the text."), 6500); break;
            case "error": finish("error", Translation.tr("VoxType could not transcribe this recording."), 6500); break;
            }
        } catch (_) {}
    }
    function frame(line) {
        try {
            const data = JSON.parse(line);
            if (typeof data.peak !== "number" || typeof data.rms !== "number") return;
            const now = Date.now();
            if (now - _lastFrame < 32) return;
            _lastFrame = now;
            // Same amplitude shaping as Ryoku's dictation meter, fed only by
            // the daemon's sample stream (not a separate mic capture).
            const signal = Math.max(0, Math.min(1, Math.max(data.rms, data.peak * 0.6)));
            const level = Math.min(1, Math.pow(signal, 0.55) * 1.4);
            waveform = waveform.slice(-23).concat(level);
        } catch (_) {}
    }

    Component.onCompleted: refresh()
    Component.onDestruction: if (boundShortcut) Quickshell.execDetached(["python3", program, "unbind"])
    IrisVoxtypeReloadBridge {
        onReloaded: {
            if (root._heldShortcut) {
                root._heldShortcut = false;
                root._recordQueue.push("stop");
                root.pumpRecording();
            }
            root.boundShortcut = "";
            root._bindRequested = true;
            scheduleWork.restart();
        }
    }
    FileView {
        path: root.snapshot.config ?? root.userConfigPath
        watchChanges: true; printErrors: false
        onFileChanged: { reload(); root.refresh(); }
    }
    FileView {
        path: root.snapshot.config && root.snapshot.config !== root.userConfigPath ? root.userConfigPath : ""
        watchChanges: true; printErrors: false
        onFileChanged: { reload(); root.refresh(); }
    }
    FileView {
        path: root.preferencesPath
        watchChanges: true; printErrors: false
        onFileChanged: { reload(); root.refresh(); }
    }
    FileView {
        path: root.runtimeDir + "/meeting_state"
        watchChanges: true; printErrors: false
        onLoaded: {
            const state = text().split("\n")[0].trim();
            root._meeting = state && state !== "idle" && state !== "stopped";
            if (!root._meeting) { root.refresh(); scheduleWork.restart(); }
        }
        onLoadFailed: {
            root._meeting = false;
            scheduleWork.restart();
        }
        onFileChanged: reload()
    }
    FileView {
        path: root.runtimeDir + "/osd_suppressed"
        watchChanges: true; printErrors: false
        onLoaded: root.suppressed = true
        onLoadFailed: root.suppressed = false
        onFileChanged: reload()
    }
    FileView {
        path: root.runtimeDir + "/recording.json"
        watchChanges: true; printErrors: false
        onLoaded: {
            try {
                const data = JSON.parse(text());
                if (data.started_at_ms > 0) {
                    root._startMs = data.started_at_ms;
                    root.updateElapsed();
                }
            } catch (_) {}
        }
        onFileChanged: reload()
    }
    FileView {
        id: outcomeView
        path: root.runtimeDir + "/outcome.json"
        watchChanges: true; printErrors: false
        onLoaded: root.acceptOutcome(text())
        onFileChanged: reload()
    }
    Timer { running: root.recording; repeat: true; interval: 250; onTriggered: root.updateElapsed() }
    Timer { id: resultTimer; onTriggered: { root._result = "idle"; root.error = ""; } }
    Timer {
        id: refreshDelay
        interval: 140
        onTriggered: {
            if (inspector.running || operation.running) { restart(); return; }
            inspector.running = true;
        }
    }
    Timer {
        id: scheduleWork
        interval: 160
        onTriggered: {
            if (!root.available || root.active || root.meeting || root.busy || inspector.running) return;
            if (root.snapshot.pending === true) {
                if (root._applyRequested && root.ready && root.snapshot.managed) {
                    root._applyRequested = false;
                    root.operate("apply", []);
                }
                return;
            }
            if (root._bindRequested) {
                root._bindRequested = false;
                if (root.shortcut || root.boundShortcut) root.operate("bind", []);
            }
        }
    }
    // Linux VoxType follows the backend with inotify and verifies liveness;
    // a stale state word after a crash cannot look like an active recording.
    Process {
        id: monitor
        stdout: SplitParser { onRead: line => root.observe(line.trim()) }
        onExited: {
            root._monitorKey = "";
            monitorRetry.restart();
            if (root.active) root.finish("error", Translation.tr("Lost the VoxType status connection."), 6500);
            root._seenState = false;
            root._daemonState = "stopped";
        }
    }
    Timer { id: monitorRetry; interval: 2000; onTriggered: root.refresh() }
    Process {
        id: inspector
        command: ["python3", root.program, "snapshot"]
        stdout: StdioCollector { id: sampled }
        onExited: code => {
            if (code !== 0) return;
            try {
                const next = JSON.parse(sampled.text);
                const previous = root.snapshot;
                if (!next.pid || previous.pid !== next.pid) {
                    root._editedWhileRunning = false;
                } else if (!next.pending && next.schema && previous.schema) {
                    // Do not race an external editor's own restart. Offer Apply
                    // while its saved settings and the active daemon differ.
                    root._editedWhileRunning = root._editedWhileRunning || Object.keys(next.schema).some(key =>
                        next.schema[key].restart_required && key in previous.schema
                        && !(key === "hotkey.mode" && next.schema["hotkey.enabled"]?.value === false)
                        && JSON.stringify(next.schema[key].value) !== JSON.stringify(previous.schema[key].value));
                }
                root.snapshot = next;
                const monitorKey = root.available ? root.snapshot.statePath ?? "" : "";
                if (monitorKey !== root._monitorKey && !monitor.running && !monitorRetry.running && monitorKey) {
                    root._monitorKey = monitorKey;
                    monitor.exec(["voxtype", "--config", root.snapshot.config, "status", "--follow"]);
                } else if (monitor.running && monitorKey !== root._monitorKey && !root.active) {
                    monitor.running = false;
                }
                if (root.snapshot.runtime?.class === "stopped" && root.active) root.observe("stopped");
                const signature = JSON.stringify([root.shortcut, root.value("hotkey.enabled"), root.value("hotkey.mode"), root.snapshot.pid]);
                if (root._bindSignature !== signature) {
                    root._bindSignature = signature;
                    root._bindRequested = true;
                }
                scheduleWork.restart();
            } catch (_) { root.report = Translation.tr("Could not read VoxType status."); }
        }
    }
    Process {
        id: operation
        stdout: StdioCollector { id: reply }
        onExited: code => {
            const verb = root._operation;
            root._operation = "";
            let data = {};
            try { data = JSON.parse(reply.text); } catch (_) {}
            if (code !== 0) {
                const message = root.reason(data.error);
                if (verb === "bind" || verb === "shortcut") root.shortcutError = message;
                else root.report = message;
                if (data.error === "busy" && verb === "apply" && (root.active || root.meeting)) root._applyRequested = true;
                if (verb === "record") root.finish("error", message, 6000);
            } else if (verb === "bind" || verb === "shortcut") {
                root.boundShortcut = data.bound ?? "";
                root.shortcutError = "";
            } else if (verb === "diagnose") {
                root.diagnosis = data.valid === true;
            } else if (verb === "set" || verb === "unset" || verb === "select") {
                root._applyRequested = true;
            }
            if (verb !== "bind" && verb !== "record") root.refresh();
            Qt.callLater(root.pumpRecording);
        }
    }
    Process {
        id: bridge
        command: ["voxtype-audio-bridge"]
        running: root.snapshot.bridge === true && root.recording && !root.suppressed
            && root.showIsland && root.showWaveform && IrisStyle.motionEnabled
        stdout: SplitParser { onRead: line => root.frame(line) }
    }
    Process {
        id: downloader
        stdout: SplitParser {
            onRead: line => {
                try {
                    const data = JSON.parse(line);
                    if (typeof data.pct === "number") root.downloadProgress = data.pct;
                } catch (_) {}
            }
        }
        onExited: (code, status) => {
            if (code !== 0 || status !== 0) root.report = Translation.tr("Model download did not finish.");
            root.downloading = false;
            root.downloadName = "";
            root.refresh();
        }
    }
    IpcHandler {
        target: "styleXVoxtype"
        function toggle(): void { root.toggleRecording(); }
        function key(edge: string): void { root.shortcutEdge(edge); }
        function status(): string {
            return JSON.stringify({phase: root.phase, ready: root.ready, elapsed: root.elapsed,
                model: root.model, shortcut: root.shortcut, bound: root.boundShortcut,
                level: Math.max(0, ...root.waveform), error: root.error});
        }
    }
}
