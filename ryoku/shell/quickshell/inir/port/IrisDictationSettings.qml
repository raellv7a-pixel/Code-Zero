// SPDX-License-Identifier: GPL-3.0-only
pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.services

Singleton {
    id: root

    readonly property var page: ({ id: "dictation", title: "Voice transcription", icon: "mic" })
    readonly property var audioPage: ({ id: "dictation-audio", title: "Audio and text", icon: "graphic_eq" })
    readonly property var servicePage: ({ id: "dictation-service", title: "Service and diagnostics", icon: "monitor_heart" })
    readonly property var voice: IrisVoxtype
    property string catalogueEngine: ""
    property string downloadModel: ""
    readonly property var downloadChoices: voice.catalog.filter(m => m.downloadable && !m.installed
        && (!root.catalogueEngine || m.engine === root.catalogueEngine))
    readonly property var downloadEntry: root.downloadChoices.find(m => m.value === root.downloadModel)
    readonly property bool serviceLocked: voice.active || voice.meeting || voice.busy

    function refresh(): void { voice.refresh(); }
    function row(section, group, id, label, kind, fields) {
        return Object.assign({ section, group, path: "ryoku.dictation." + id, label, kind }, fields);
    }
    function setting(section, group, key, label, description, when) {
        const spec = voice.spec(key);
        const kind = ({bool: "switch", enum: spec.open ? "text" : "choice", dynamic_enum: "choice",
            string: "text", int: "range", float: "range"})[spec.type] ?? "text";
        return row(section, group, key, label, kind, {
            description,
            showIf: () => voice.has(key) && (!when || when()),
            get choices() { return voice.choices(key); },
            min: spec.min ?? 0, max: spec.max ?? 100, step: spec.type === "float" ? 0.1 : 1,
            state: () => voice.value(key) ?? (kind === "range" ? spec.min ?? 0 : ""),
            set: next => voice.set(key, next),
            locked: () => voice.busy
        });
    }
    function action(section, group, id, label, button, run, fields) {
        return row(section, group, id, label, "action", Object.assign({
            button, run, showIf: () => voice.available, locked: () => voice.busy
        }, fields));
    }
    function info(section, group, id, label, state, fields) {
        return row(section, group, id, label, "info", Object.assign({ state }, fields));
    }

    readonly property var rows: {
        const main = root.page.id, audio = root.audioPage.id, service = root.servicePage.id;
        const models = "Models and engines", activation = "Activation", compute = "Hardware acceleration";
        const capture = "Microphone and silence", output = "Text delivery", processing = "Text processing";
        const feedback = "Visual feedback", privacy = "Voice privacy", diagnostics = "Diagnostics";
        const serviceGroup = "VoxType service";
        const language = voice.languageKey || "whisper.language";
        return [
            row(main, models, "model", "Installed model", "choice", {
                description: "Selecting a model also selects its transcription engine. Only engines supported by this VoxType binary are listed.",
                showIf: () => voice.available,
                get choices() { return voice.modelChoices; },
                locked: () => voice.busy, state: () => voice.model, set: value => voice.selectModel(value)
            }),
            row(main, models, "catalogueEngine", "Download catalogue", "choice", {
                showIf: () => voice.available,
                get choices() { return [{ value: "", label: "All engines" }].concat((voice.snapshot.engines ?? []).map(e => ({ value: e, label: e }))); },
                state: () => root.catalogueEngine, set: value => { root.catalogueEngine = value; root.downloadModel = ""; }
            }),
            row(main, models, "downloadModel", "Model to download", "choice", {
                showIf: () => voice.available && root.downloadChoices.length > 0, locked: () => voice.downloading,
                get choices() { return root.downloadChoices.map(m => ({ value: m.value, label: `${m.name} · ${m.engine}` })); },
                state: () => root.downloadModel, set: value => root.downloadModel = value,
                note: () => root.downloadEntry?.license ?? ""
            }),
            action(main, models, "download", "Download the selected model", "Download", () => voice.startDownload(root.downloadModel), {
                showIf: () => voice.available && root.downloadChoices.length > 0 && !voice.downloading,
                locked: () => !root.downloadEntry || voice.busy
            }),
            action(main, models, "cancel", "Downloading model", "Cancel", () => voice.cancelDownload(), {
                showIf: () => voice.downloading,
                note: () => voice.downloadName + (voice.downloadProgress < 0 ? "" : ` · ${Math.round(voice.downloadProgress)}%`)
            }),
            setting(main, activation, "hotkey.mode", "Activation mode", "Hold the shortcut to speak, or press it again to stop."),
            setting(main, activation, "hotkey.enabled", "VoxType keyboard listener", "Turn off direct keyboard access before assigning a Hyprland shortcut."),
            row(main, activation, "shortcut", "Hyprland shortcut", "list", {
                view: Qt.resolvedUrl("IrisVoxtypeShortcut.qml"), showIf: () => voice.available, fullWidth: true, summary: false
            }),
            info(main, compute, "acceleration", "Observed acceleration", () => voice.snapshot.runtime?.backend || voice.snapshot.accel || "—",
                { showIf: () => voice.available }),
            info(main, compute, "variants", "Installed runtime variants", () => (voice.snapshot.variants ?? []).join(" · ") || "—",
                { showIf: () => (voice.snapshot.variants ?? []).length > 0 }),
            setting(main, compute, voice.engine + ".gguf_backend", "Compute backend", "Select a backend for this engine's GGUF worker."),
            setting(main, compute, voice.engine + ".device", "Inference device", "Choose the device used by this engine."),
            setting(main, compute, voice.engine + ".gpu_device", "GPU device index", "Choose a GPU when multiple devices are present."),
            setting(main, compute, voice.engine + ".gpu_isolation", "Release GPU memory", "Run inference in an isolated process."),
            action(main, compute, "advanced", "VoxType configuration", "Open terminal", () => voice.advanced(), {
                description: "Use the official VoxType configurator for binary variants, custom models and advanced engine settings.",
                locked: () => root.serviceLocked
            }),
            setting(audio, capture, "audio.device", "Microphone"),
            setting(audio, capture, "audio.max_duration_secs", "Maximum recording time (s)"),
            setting(audio, capture, "audio.dead_input.enabled", "Stop on silent input"),
            setting(audio, capture, "audio.external_trigger_silence_timeout_secs", "Stop after silence (s)", "Zero or unset leaves the recording running."),
            setting(audio, capture, "vad.enabled", "Filter silence before transcription"),
            setting(audio, capture, "vad.backend", "Voice activity detector", "", () => voice.value("vad.enabled")),
            setting(audio, capture, "vad.threshold", "Voice activity threshold", "", () => voice.value("vad.enabled")),
            setting(audio, output, "output.mode", "Output mode"),
            setting(audio, output, "output.file_path", "Output file", "", () => voice.value("output.mode") === "file"),
            setting(audio, output, "output.file_mode", "File write mode", "", () => voice.value("output.mode") === "file"),
            setting(audio, output, "output.fallback_to_clipboard", "Fall back to clipboard"),
            setting(audio, output, "output.restore_clipboard", "Restore clipboard after paste", "", () => voice.value("output.mode") === "paste"),
            setting(audio, output, "output.auto_submit", "Press Enter after delivery"),
            setting(audio, processing, language, "Transcription language", "Enter a language code such as pt, en or auto.", () => Boolean(voice.languageKey)),
            setting(audio, processing, voice.engine + ".translate", "Translate to English"),
            setting(audio, processing, "text.spoken_punctuation", "Spoken punctuation"),
            setting(audio, processing, "text.filter_filler_words", "Filter filler words"),
            setting(audio, processing, "text.punctuation_casing", "Restore punctuation and casing"),
            row(service, feedback, "showIsland", "Show dictation in the Island", "switch", {
                state: () => voice.showIsland, set: next => voice.preference("showIsland", next), locked: () => voice.busy
            }),
            row(service, feedback, "showWaveform", "Show live microphone level", "switch", {
                state: () => voice.showWaveform, set: next => voice.preference("showWaveform", next), locked: () => voice.busy,
                description: "Read levels from VoxType's current capture. Style-X does not open the microphone."
            }),
            setting(service, feedback, "osd.enabled", "VoxType floating indicator", "Turn off the original indicator to use only the Island."),
            setting(service, feedback, "tray.enabled", "VoxType tray icon"),
            setting(service, feedback, "audio.feedback.enabled", "Recording sounds"),
            setting(service, feedback, "output.notification.on_recording_start", "Notify when recording starts"),
            setting(service, feedback, "output.notification.on_recording_stop", "Notify when recording stops"),
            setting(service, privacy, "output.notification.on_transcription", "Notify with transcribed text", "Turn this off to keep text out of VoxType notifications."),
            setting(service, privacy, "history.enabled", "Keep dictation history", "Style-X never reads or displays transcribed text."),
            setting(service, privacy, "history.paused", "Pause dictation history", "", () => voice.value("history.enabled")),
            setting(service, privacy, "history.retention_days", "History retention (days)", "", () => voice.value("history.enabled")),
            setting(service, privacy, "audio.keep_failed_recordings", "Keep audio from failed recordings"),
            setting(service, privacy, "output.keep_undelivered_text", "Keep undelivered text"),
            info(service, serviceGroup, "runtime", "Daemon status", () => {
                if (!voice.installed) return Translation.tr("VoxType is not installed.");
                if (!voice.available) return Translation.tr("This VoxType version does not expose the required configuration interface.");
                if (voice.recording) return Translation.tr("Recording…");
                if (voice.transcribing) return Translation.tr("Transcribing…");
                return Translation.tr(voice.ready ? "Ready to dictate" : "Dictation is not ready");
            }),
            action(service, serviceGroup, "setup", "Install user service", "Install", () => voice.operate("setup-service"), {
                showIf: () => voice.available && !voice.snapshot.unit && !voice.snapshot.pid
            }),
            action(service, serviceGroup, "start", "Start user service", "Start", () => voice.operate("start"), {
                showIf: () => voice.available && voice.snapshot.unit && !voice.snapshot.pid
            }),
            action(service, serviceGroup, "stop", "Stop user service", "Stop", () => voice.operate("stop"), {
                showIf: () => voice.snapshot.managed, locked: () => root.serviceLocked
            }),
            row(service, serviceGroup, "autostart", "Start VoxType when logging in", "switch", {
                showIf: () => voice.snapshot.unit && (!voice.snapshot.pid || voice.snapshot.managed),
                state: () => voice.snapshot.autostart === true,
                set: enabled => voice.operate(enabled ? "enable" : "disable"), locked: () => voice.busy
            }),
            action(service, serviceGroup, "apply", "Apply saved changes", "Apply", () => voice.operate("apply"), {
                showIf: () => voice.pending && voice.snapshot.managed, locked: () => root.serviceLocked,
                description: "Style-X waits until recording, transcription and meetings finish before restarting VoxType."
            }),
            info(service, serviceGroup, "external", "Externally managed daemon", () => Translation.tr(
                voice.pending ? "Restart VoxType to apply the saved configuration." : "VoxType is running outside its systemd user service."),
                { showIf: () => voice.available && voice.snapshot.pid > 0 && !voice.snapshot.managed }),
            action(service, diagnostics, "check", "Validate VoxType setup", "Check", () => voice.operate("diagnose"), {
                note: () => voice.diagnosis === null ? "" : Translation.tr(voice.diagnosis ? "Model and backend validated." : "Check the selected model and backend.")
            }),
            action(service, diagnostics, "refresh", "VoxType status", "Refresh", () => { voice.report = ""; voice.refresh(); }, {
                showIf: () => true, note: () => voice.report || voice.error
            }),
            info(service, diagnostics, "version", "VoxType version", () => voice.snapshot.version || "—", { showIf: () => voice.installed }),
            info(service, diagnostics, "stateFile", "State reporting", () => Translation.tr(voice.snapshot.statePath ? "Enabled" : "Disabled in VoxType"), {
                showIf: () => voice.available
            }),
            info(service, diagnostics, "audioBridge", "Audio level bridge", () => Translation.tr(voice.snapshot.bridge ? "Available" : "Not installed"), {
                showIf: () => voice.available
            })
        ];
    }
}
