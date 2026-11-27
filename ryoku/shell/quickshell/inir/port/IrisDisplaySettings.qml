pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Ryoku.Ui.Singletons as RyokuUi
import "ryokuSettings/Singletons" as Ryoku
import "ryokuSettings/lib/arrange.js" as Arrange

Singleton {
    id: root

    property var liveOutputs: []
    property var draft: []
    property string selection: ""
    property string mainOutput: ""
    property var profiles: []
    property var presets: []
    property string profileName: ""
    property string profilePick: ""
    property string presetName: ""
    property string presetPick: ""
    property string message: ""
    property bool listed: false
    property bool listFailed: false
    property string rollbackLayout: ""
    property bool readbackPending: false
    property bool reviewProfile: false
    property double reviewUntil: 0
    property int reviewSeconds: 0
    property var night: ({})

    readonly property bool configurable: Ryoku.Settings.supports("monitorConfig")
    readonly property bool canMirror: Ryoku.Settings.supports("outputMirror")
    readonly property bool canColour: Ryoku.Settings.supports("outputHdr")
    readonly property bool hasNight: Ryoku.Settings.supports("nightLight")
    readonly property bool reviewing: reviewUntil > 0
    readonly property bool busy: outputQuery.running || writer.running || settle.running || (rollbackLayout !== "" && !reviewing)
    readonly property bool editable: configurable && listed && !listFailed && !busy && !reviewing
    readonly property bool dirty: draft.length > 0 && layoutOf(draft) !== layoutOf(liveOutputs)
    readonly property var selectedOutput: draft.find(output => output.name === selection) ?? null
    readonly property var activeOutputs: draft.filter(output => !output.disabled && !output.mirror)
    readonly property var selectedProfile: profiles.find(profile => profile.name === profilePick) ?? null
    readonly property var selectedPreset: presets.find(preset => preset.name === presetPick) ?? null
    readonly property string connectedScreens: Quickshell.screens.map(screen => screen.name).sort().join("\n")

    onConnectedScreensChanged: if (listed && !busy && !reviewing) settle.restart()
    Component.onCompleted: {
        nightFeed.connected = root.hasNight;
        root.refresh();
    }

    function choice(label: string, value: var): var { return { label, value } }
    function modeOf(raw: string): var {
        const match = /^(\d+)x(\d+)@(\d+(?:\.\d+)?)(?:\s*Hz)?$/i.exec(raw.trim());
        if (!match || Number(match[1]) <= 0 || Number(match[2]) <= 0 || Number(match[3]) <= 0)
            return null;
        return { value: match[1] + "x" + match[2] + "@" + match[3], w: Number(match[1]), h: Number(match[2]), hz: Number(match[3]) };
    }

    function modeLabel(mode: var): string {
        return mode.w + " × " + mode.h + " · " + mode.hz + " Hz";
    }

    function modes(output: var): var {
        const result = new Map();
        for (const raw of output?.modes ?? []) {
            const mode = modeOf(raw);
            if (mode) result.set(mode.value, mode);
        }
        return Array.from(result.values()).sort((a, b) => b.w * b.h - a.w * a.h || b.hz - a.hz);
    }

    function modeChoices(output: var): var {
        const result = [choice("Automatic", ""), ...modes(output).map(mode => choice(modeLabel(mode), mode.value))];
        if (output?.mode && !result.some(entry => entry.value === output.mode)) {
            const mode = modeOf(output.mode);
            result.push(choice(mode ? modeLabel(mode) : output.mode, output.mode));
        }
        return result;
    }

    function dimensions(output: var): var {
        return modeOf(output.mode) ?? (output.width > 0 && output.height > 0 ? { w: output.width, h: output.height } : modes(output)[0]) ?? { w: 16, h: 9 };
    }

    function scales(output: var): var {
        const mode = dimensions(output);
        const rotated = (output.transform & 1) !== 0;
        const logicalW = rotated ? mode.h : mode.w;
        const logicalH = rotated ? mode.w : mode.h;
        const result = [];
        // Only offer fractions that leave a whole logical pixel grid.
        for (let k = 120; k <= 360; k++) {
            const scale = k / 120;
            if ((mode.w * 120) % k === 0 && (mode.h * 120) % k === 0 && logicalW / scale >= 640 && logicalH / scale >= 360)
                result.push(Number(scale.toFixed(4)));
        }
        return result.length ? result : [1];
    }

    function nearestScale(output: var, target: real): real {
        return scales(output).reduce((best, scale) => Math.abs(scale - target) < Math.abs(best - target) ? scale : best);
    }

    function scaleChoices(output: var): var {
        if (!output) return [];
        const values = scales(output);
        if (output.scale > 0 && !values.includes(output.scale)) values.push(output.scale);
        const options = values.sort((a, b) => a - b).map(scale => choice(Number((scale * 100).toFixed(2)) + "%", scale));
        if (!(output.scale > 0)) options.unshift(choice("Automatic", 0));
        return options;
    }

    function outputLabel(output: var): string {
        const model = [output.make, output.model].filter(Boolean).join(" ");
        return model.length ? output.name + " · " + model : output.name;
    }

    function geometry(output: var): var {
        const size = dimensions(output);
        const rotated = (output.transform & 1) !== 0;
        const scale = output.scale > 0 ? output.scale : 1;
        return { name: output.name, x: output.x, y: output.y,
            w: Math.round((rotated ? size.h : size.w) / scale),
            h: Math.round((rotated ? size.w : size.h) / scale), disabled: output.disabled || !!output.mirror };
    }

    function arranged(outputs: var, requestedMain: string, tidy: bool): var {
        const boxes = outputs.map(geometry);
        if (tidy) Arrange.tidyGaps(boxes);
        mainOutput = boxes.some(box => box.name === requestedMain && !box.disabled) ? requestedMain : Arrange.deriveMain(boxes);
        Arrange.rebaseToMain(boxes, mainOutput);
        return outputs.map((output, i) => Object.assign({}, output, { x: boxes[i].x, y: boxes[i].y }));
    }

    function layoutOf(outputs: var): string {
        return JSON.stringify(outputs.map(output => ({
            name: output.name, enabled: !output.disabled, mode: output.mode, scale: output.scale,
            x: output.x, y: output.y, transform: output.transform, vrr: output.vrr,
            mirror: output.mirror, colorMode: output.colorMode, sdrBrightness: output.sdrBrightness
        })));
    }

    function readOutputs(items: var): void {
        const outputs = items.map(output => Object.assign({}, output, {
            mode: modeOf(output.mode ?? "")?.value ?? output.mode ?? "",
            disabled: output.disabled === true, scale: output.scale ?? 0, x: output.x ?? 0, y: output.y ?? 0,
            transform: output.transform ?? 0, vrr: output.vrr === true,
            mirror: output.mirror && output.mirror !== "none" ? output.mirror : "",
            colorMode: output.colorMode ?? "", sdrBrightness: output.sdrBrightness ?? 0
        })).sort((a, b) => a.name.localeCompare(b.name));
        const changed = layoutOf(outputs) !== layoutOf(liveOutputs);
        if (!dirty || changed || readbackPending) {
            if (dirty && changed && !readbackPending && message === "")
                message = RyokuUi.I18n.tr("Displays changed outside Settings. The staged layout was discarded.");
            draft = outputs;
            mainOutput = Arrange.deriveMain(outputs.map(geometry));
        }
        liveOutputs = outputs;
        readbackPending = false;
        if (!outputs.some(output => output.name === selection))
            selection = outputs.find(output => output.focused)?.name || mainOutput || outputs[0]?.name || "";
        listed = true;
        listFailed = false;
    }

    function refresh(): void {
        if (writer.running || outputQuery.running) return;
        outputQuery.running = true;
        if (!profileQuery.running) profileQuery.running = true;
        if (!presetQuery.running) presetQuery.running = true;
    }

    function select(name: string): void {
        if (draft.some(output => output.name === name)) selection = name;
    }

    function setField(key: string, value: var): void {
        if (editable && selectedOutput)
            draft = draft.map(output => output.name === selection ? Object.assign({}, output, { [key]: value }) : output);
    }

    function chooseMain(): void {
        if (editable && selectedOutput && !selectedOutput.disabled && !selectedOutput.mirror)
            draft = arranged(draft, selection, false);
    }

    function setEnabled(enabled: bool): void {
        if (!editable || !selectedOutput || (!enabled && !draft.some(output => !output.disabled && !output.mirror && output.name !== selection)))
            return;
        draft = draft.map(output => output.name === selection ? Object.assign({}, output, { disabled: !enabled })
            : !enabled && output.mirror === selection ? Object.assign({}, output, { mirror: "" }) : output);
    }

    function setMode(value: string, scale: real): void {
        if (!editable || !selectedOutput) return;
        const mode = modeOf(value);
        if (value.length > 0 && !mode) return;
        const updated = Object.assign({}, selectedOutput, { mode: mode?.value ?? "", width: mode?.w ?? 0, height: mode?.h ?? 0, refresh: mode?.hz ?? 0 });
        updated.scale = scale > 0 ? nearestScale(updated, scale) : 0;
        draft = draft.map(output => output.name === selection ? updated : output);
    }

    function customMode(value: string): void {
        const mode = modeOf(value.replace(/\s*[×x]\s*/i, "x").replace(/\s*@\s*/, "@"));
        if (!mode || mode.w < 320 || mode.h < 200 || mode.hz < 20 || mode.w > 16384 || mode.h > 16384 || mode.hz > 480) {
            message = RyokuUi.I18n.tr("Enter a mode as WIDTHxHEIGHT@HZ, for example 1920x1080@60.");
            return;
        }
        setMode(mode.value, selectedOutput?.scale ?? 0);
        message = "";
    }

    function setPosition(axis: string, value: string): void {
        if (!/^[+-]?\d+$/.test(value.trim()) || !Number.isSafeInteger(Number(value))) return;
        setField(axis, Number(value));
    }

    // One snap calculation for the landing hint and the staged layout.
    function movePreview(name: string, x: real, y: real, snap: real): var {
        const boxes = activeOutputs.map(geometry);
        const index = boxes.findIndex(box => box.name === name);
        if (index < 0) return null;
        const box = boxes[index];
        const near = (target, choices) => choices.reduce((best, next) => Math.abs(next - target) < Math.abs(best - target) ? next : best, target + snap);
        const xs = [0], ys = [0];
        for (const other of boxes) {
            if (other === box) continue;
            xs.push(other.x, other.x + other.w, other.x - box.w);
            ys.push(other.y, other.y + other.h, other.y - box.h);
        }
        const sx = near(x, xs), sy = near(y, ys);
        box.x = Math.round(Math.abs(sx - x) < snap ? sx : x);
        box.y = Math.round(Math.abs(sy - y) < snap ? sy : y);
        if (!Arrange.touchesAny(boxes, index)) Arrange.attachFlush(boxes, index);
        return box;
    }

    function stageMove(box: var): void {
        if (!editable || !activeOutputs.some(output => output.name === box.name)) return;
        draft = arranged(draft.map(output => output.name === box.name ? Object.assign({}, output, { x: box.x, y: box.y }) : output), mainOutput, false);
    }

    function setMirror(source: string): void {
        if (!canMirror || !editable || !selectedOutput || selectedOutput.disabled) return;
        if (source && (!activeOutputs.some(output => output.name === source && output.name !== selection))) return;
        draft = draft.map(output => output.name === selection || (source && output.mirror === selection)
            ? Object.assign({}, output, { mirror: source }) : output);
    }

    function extend(): void {
        if (!editable) return;
        let x = 0;
        const outputs = draft.slice().sort((a, b) => a.x - b.x || a.y - b.y).map(output => {
            if (output.disabled) return Object.assign({}, output, { mirror: "" });
            const next = Object.assign({}, output, { x, y: 0, mirror: "" });
            x += geometry(next).w;
            return next;
        });
        draft = arranged(draft.map(output => outputs.find(next => next.name === output.name)), mainOutput, false);
    }

    function mirrorAll(): void {
        if (!canMirror || !editable || !activeOutputs.length) return;
        const source = activeOutputs.find(output => output.name === mainOutput) ?? activeOutputs[0];
        draft = draft.map(output => Object.assign({}, output, { mirror: !output.disabled && output.name !== source.name ? source.name : "" }));
    }

    function autoScale(): void {
        if (!editable) return;
        draft = arranged(draft.map(output => {
            if (output.disabled) return output;
            const dpi = dimensions(output).w * 25.4 / (output.physicalWidth || 0);
            const target = dpi <= 120 || dpi > 700 ? 1 : dpi <= 150 ? 1.25 : dpi <= 230 ? 1.5 : dpi <= 290 ? 1.75 : 2;
            return Object.assign({}, output, { scale: nearestScale(output, target) });
        }), mainOutput, true);
    }

    function discard(): void {
        if (!editable) return;
        draft = liveOutputs;
        mainOutput = Arrange.deriveMain(draft.map(geometry));
        message = "";
    }

    function showError(error: string): void { message = error }

    function startWrite(verb: string, args: var): void {
        if (writer.running) return;
        writer.command = ["ryoku-hub", "outputs", verb, ...args];
        writer.verb = verb;
        writer.running = true;
    }

    function startLayout(verb: string, args: var): void {
        rollbackLayout = liveOutputs.some(output => !output.disabled) ? layoutOf(liveOutputs) : "";
        reviewProfile = verb === "load";
        message = "";
        startWrite(verb, args);
    }

    function apply(): void {
        if (!editable || !dirty || !activeOutputs.length) return;
        draft = arranged(draft, mainOutput, true);
        startLayout("apply", [layoutOf(draft)]);
    }

    function keep(): void {
        if (!reviewing) return;
        reviewUntil = 0;
        reviewSeconds = 0;
        rollbackLayout = "";
    }

    function revert(): void {
        if (rollbackLayout === "" || writer.running) return;
        settle.stop();
        reviewUntil = 0;
        reviewSeconds = 0;
        writer.command = ["ryoku-hub", "outputs", "apply", rollbackLayout];
        writer.verb = "revert";
        rollbackLayout = "";
        writer.running = true;
    }

    function saveProfile(): void {
        if (!editable || dirty || !activeOutputs.length || profileName.trim() === "") return;
        message = "";
        // The backend's save operation also applies. Save only a confirmed live layout.
        startWrite("save", [profileName.trim(), layoutOf(liveOutputs)]);
    }

    function loadProfile(): void {
        if (!editable || dirty || profileQuery.running || !selectedProfile?.matches || !activeOutputs.length) return;
        startLayout("load", [profilePick]);
    }

    function deleteProfile(): void {
        if (!editable || !selectedProfile) return;
        message = "";
        startWrite("rm", [profilePick]);
    }

    function savePreset(): void {
        if (!editable || !(selectedOutput?.scale > 0) || !modeOf(selectedOutput.mode) || !presetName.trim()) return;
        message = "";
        startWrite("preset-save", [presetName.trim(), selectedOutput.mode, String(selectedOutput.scale)]);
    }

    function deletePreset(): void {
        if (!editable || !selectedPreset) return;
        message = "";
        startWrite("preset-rm", [presetPick]);
    }

    function finishedWrite(verb: string, code: int, output: string, error: string): void {
        const changedLayout = verb === "apply" || verb === "load";
        if (changedLayout || verb === "revert" || verb === "save")
            readbackPending = true;
        if (code !== 0) {
            const failure = error.trim() || RyokuUi.I18n.tr("Could not change display settings.");
            message = verb === "revert" && message ? message + "\n" + failure : failure;
            if (changedLayout && rollbackLayout !== "") {
                Qt.callLater(root.revert);
                return;
            }
        } else {
            try {
                const report = JSON.parse(output);
                const skipped = report?.unhonored ?? [];
                if (skipped.length > 0) message = skipped.map(entry => entry.reason).join("\n");
            } catch (error) {
                // Some store commands have no report.
            }
            if (verb === "save") profileName = "";
            if (verb === "preset-save") presetName = "";
            if (verb === "revert")
                message = [message, RyokuUi.I18n.tr("The previous display layout was reapplied.")].filter(Boolean).join("\n");
            if (changedLayout && rollbackLayout !== "") {
                reviewUntil = Date.now() + 15000;
                reviewSeconds = 15;
            }
        }
        // The compositor may watch its configuration asynchronously. Read its actual result.
        settle.restart();
    }

    function shellSetting(key: string, fallback: var): var {
        return Ryoku.Settings.data.displays?.[key]?.[selection] ?? fallback;
    }

    function patchDisplay(key: string, value: var): void {
        if (!selection || !Ryoku.Settings.ready) return;
        Ryoku.Settings.patch("displays." + key + "." + selection, value, (ok, error) => {
            if (!ok) root.showError(error);
        });
    }

    function nightSet(args: var): void {
        Ryoku.Settings.send("nightlight.set", args, (ok, error) => {
            if (!ok) root.showError(error);
        });
    }

    function clockLabel(minutes: int): string {
        return String(Math.floor(minutes / 60)).padStart(2, "0") + ":" + String(minutes % 60).padStart(2, "0");
    }

    function clockEdit(key: string, value: string): void {
        const time = /^(\d{1,2}):(\d{2})$/.exec(value.trim());
        if (!time || Number(time[1]) > 23 || Number(time[2]) > 59) {
            message = RyokuUi.I18n.tr("Enter a time in 24-hour format, for example 22:00.");
            return;
        }
        nightSet({ [key]: Number(time[1]) * 60 + Number(time[2]) });
        message = "";
    }

    component OutputProcess: Process {
        environment: RyokuUi.Spawn.env
    }

    OutputProcess {
        id: writer
        property string verb: ""
        stdout: StdioCollector { id: writeOut }
        stderr: StdioCollector { id: writeError }
        onExited: code => root.finishedWrite(verb, code, writeOut.text, writeError.text)
    }

    OutputProcess {
        id: outputQuery
        command: ["ryoku-hub", "outputs", "list"]
        stdout: StdioCollector { id: outputText }
        stderr: StdioCollector { id: outputError }
        onExited: code => {
            if (writer.running) return;
            try {
                if (code !== 0) throw outputError.text.trim();
                const outputs = JSON.parse(outputText.text);
                if (!Array.isArray(outputs)) throw "";
                root.readOutputs(outputs);
            } catch (error) {
                root.listFailed = true;
                root.listed = true;
                root.showError(typeof error === "string" && error.length ? error : RyokuUi.I18n.tr("Could not read connected displays."));
            }
        }
    }

    OutputProcess {
        id: profileQuery
        command: ["ryoku-hub", "outputs", "profiles"]
        stdout: StdioCollector { id: profileText }
        onExited: code => {
            try {
                const items = code === 0 ? JSON.parse(profileText.text) : null;
                if (!Array.isArray(items)) throw "profiles";
                root.profiles = items;
                if (!root.selectedProfile) root.profilePick = "";
            } catch (error) {
                root.profiles = [];
                root.profilePick = "";
                root.showError(RyokuUi.I18n.tr("Could not read display profiles."));
            }
        }
    }

    OutputProcess {
        id: presetQuery
        command: ["ryoku-hub", "outputs", "presets"]
        stdout: StdioCollector { id: presetText }
        onExited: code => {
            try {
                const items = code === 0 ? JSON.parse(presetText.text) : null;
                if (!Array.isArray(items)) throw "presets";
                root.presets = items;
                if (!root.selectedPreset) root.presetPick = "";
            } catch (error) {
                root.presets = [];
                root.presetPick = "";
                root.showError(RyokuUi.I18n.tr("Could not read resolution presets."));
            }
        }
    }

    Timer { id: settle; interval: 500; onTriggered: root.refresh() }

    Timer {
        interval: 250
        running: root.reviewing
        repeat: true
        onTriggered: {
            root.reviewSeconds = Math.max(0, Math.ceil((root.reviewUntil - Date.now()) / 1000));
            if (root.reviewSeconds === 0) root.revert();
        }
    }

    Socket {
        id: nightFeed
        path: Ryoku.Settings.sockPath
        onConnectionStateChanged: {
            if (connected) {
                write("subscribe nightlight\n");
                flush();
            } else {
                root.night = {};
                if (root.hasNight) nightRetry.restart();
            }
        }
        parser: SplitParser {
            onRead: line => {
                try {
                    const frame = JSON.parse(line);
                    if (typeof frame.on === "boolean") root.night = frame;
                } catch (error) {}
            }
        }
    }
    onHasNightChanged: nightFeed.connected = hasNight
    Timer { id: nightRetry; interval: 2000; onTriggered: if (root.hasNight) nightFeed.connected = true }

    function withOptions(row: var, options: var): var {
        for (const key of Object.keys(options))
            Object.defineProperty(row, key, Object.getOwnPropertyDescriptor(options, key));
        return row;
    }

    function displayRow(group: string, id: string, label: string, kind: string): var {
        return { section: "display", group, path: "ryoku.display." + id, label, kind };
    }

    function editingRow(group: string, id: string, label: string, kind: string, field: string): var {
        return Object.assign(displayRow(group, id, label, kind), { showIf: () => root.configurable && !!root.selectedOutput,
            locked: () => !root.editable, state: () => root.selectedOutput?.[field], set: value => root.setField(field, value) });
    }

    function reviewRows(group: string, prefix: string, profile: bool): var {
        const visible = () => root.reviewing && root.reviewProfile === profile;
        return [
            root.withOptions(displayRow(group, prefix + "keep", "Keep the new display layout", "action"), { button: "Keep changes", footerOwned: true,
                showIf: visible, run: () => root.keep(), note: () => RyokuUi.I18n.tr("Reverting in %1 seconds.").arg(root.reviewSeconds),
                get description() { return root.message }, keywords: ["apply", "load", "confirm", "resolution", "profile", "countdown"] }),
            root.withOptions(displayRow(group, prefix + "revert", "Revert to the previous layout", "action"), { button: "Revert now", footerOwned: true,
                showIf: visible, run: () => root.revert(), keywords: ["apply", "load", "cancel", "undo", "resolution", "profile"] })
        ];
    }

    readonly property var rows: [
        root.withOptions(displayRow("Screen", "arrange", "Arrange displays", "list"), { view: Qt.resolvedUrl("IrisDisplayLayout.qml"),
            fullWidth: true, viewOnly: true, showIf: () => root.draft.length > 0,
            description: "Drag displays together so the pointer can cross between them.", keywords: ["monitor", "position", "layout", "drag", "left", "right", "above", "below", "identify"] }),
        root.withOptions(displayRow("Screen", "refresh", "Connected displays", "action"), { button: "Refresh",
            get description() { return root.message || (root.listed ? (root.listFailed ? "Could not read connected displays." : (root.liveOutputs.length === 0 ? "No displays detected." : "")) : "Detecting displays…") },
            note: () => root.message, locked: () => root.busy || root.reviewing, run: () => { root.message = ""; root.refresh(); }, keywords: ["monitor", "detect", "rescan", "error"] }),
        root.withOptions(displayRow("Screen", "select", "Display to configure", "choice"), {
            showIf: () => root.draft.length > 0, state: () => root.selection, set: value => root.select(value),
            get choices() { return root.draft.map(output => root.choice(root.outputLabel(output), output.name)) }, keywords: ["monitor", "screen", "connector"] }),
        root.withOptions(displayRow("Screen", "apply", "Apply display layout", "action"), { button: "Apply", footerOwned: true,
            showIf: () => root.configurable && root.dirty && !root.reviewing,
            locked: () => !root.editable || !root.activeOutputs.length, run: () => root.apply(),
            description: "Display changes are staged. Keep the new layout after applying or it will be reverted.", keywords: ["resolution", "monitor", "confirm", "save"] }),
        ...reviewRows("Screen", "", false),
        root.withOptions(displayRow("Screen", "discard", "Discard staged display changes", "action"), { button: "Discard", footerOwned: true,
            showIf: () => root.configurable && root.dirty && !root.reviewing, locked: () => !root.editable, run: () => root.discard() }),
        root.withOptions(editingRow("Screen", "enabled", "Display enabled", "switch", "disabled"), {
            state: () => root.selectedOutput?.disabled === false, set: value => root.setEnabled(value),
            locked: () => !root.editable || (root.activeOutputs.length === 1 && root.activeOutputs[0].name === root.selection),
            note: () => root.activeOutputs.length === 1 && root.activeOutputs[0].name === root.selection ? "At least one display must stay on." : "", keywords: ["enable", "disable", "turn off", "monitor"] }),
        root.withOptions(displayRow("Screen", "main", "Make this the main display", "action"), { button: "Set as main",
            showIf: () => root.configurable && root.activeOutputs.length > 1 && !!root.selectedOutput && !root.selectedOutput.disabled && !root.selectedOutput.mirror,
            locked: () => !root.editable || root.mainOutput === root.selection, run: () => root.chooseMain(),
            description: "Sets the compositor's layout origin; it does not change the shell's preferred screen for panels.",
            note: () => root.mainOutput === root.selection ? "This is the main display." : "", keywords: ["primary", "origin", "monitor"] }),
        root.withOptions(editingRow("Screen", "mode", "Resolution and refresh rate", "choice", "mode"), {
            get choices() { return root.modeChoices(root.selectedOutput) }, set: value => root.setMode(value, root.selectedOutput?.scale ?? 0), keywords: ["resolution", "mode", "refresh", "Hz"] }),
        root.withOptions(editingRow("Screen", "customMode", "Custom display mode", "text", "mode"), { placeholder: "1920x1080@60",
            set: value => root.customMode(value), description: "Enter width × height at a refresh rate. The compositor may reject unsupported modes.", keywords: ["resolution", "modeline", "custom", "refresh", "Hz"] }),
        root.withOptions(editingRow("Screen", "scale", "Display scale", "choice", "scale"), {
            get choices() { return root.scaleChoices(root.selectedOutput) }, description: "Changes the size of apps and the desktop on this display.", keywords: ["dpi", "hidpi", "fractional", "zoom"] }),
        root.withOptions(editingRow("Screen", "rotation", "Rotation", "choice", "transform"), {
            choices: [choice("0°", 0), choice("90°", 1), choice("180°", 2), choice("270°", 3), choice("Flipped", 4), choice("Flipped 90°", 5), choice("Flipped 180°", 6), choice("Flipped 270°", 7)], keywords: ["rotate", "portrait", "orientation"] }),
        root.withOptions(editingRow("Screen", "vrr", "Adaptive sync", "switch", "vrr"), { keywords: ["variable refresh", "VRR", "FreeSync", "G-SYNC"] }),
        root.withOptions(editingRow("Screen", "mirror", "Mirror another display", "choice", "mirror"), {
            showIf: () => root.canMirror && root.draft.length > 1 && root.selectedOutput?.disabled === false,
            get choices() { return [root.choice("None", ""), ...root.activeOutputs.filter(output => output.name !== root.selection).map(output => root.choice(root.outputLabel(output), output.name))] },
            set: value => root.setMirror(value), keywords: ["duplicate", "clone"] }),
        root.withOptions(editingRow("Screen", "position.x", "Horizontal position", "text", "x"), {
            showIf: () => root.configurable && root.activeOutputs.length > 1 && root.selectedOutput?.disabled === false && !root.selectedOutput?.mirror,
            state: () => String(root.selectedOutput?.x ?? 0), set: value => root.setPosition("x", value), keywords: ["X", "left", "right", "position", "coordinate"] }),
        root.withOptions(editingRow("Screen", "position.y", "Vertical position", "text", "y"), {
            showIf: () => root.configurable && root.activeOutputs.length > 1 && root.selectedOutput?.disabled === false && !root.selectedOutput?.mirror,
            state: () => String(root.selectedOutput?.y ?? 0), set: value => root.setPosition("y", value), keywords: ["Y", "above", "below", "position", "coordinate"] }),
        root.withOptions(displayRow("Screen", "extend", "Extend desktop", "action"), { button: "Stage extended layout",
            showIf: () => root.configurable && root.draft.filter(output => !output.disabled).length > 1,
            locked: () => !root.editable, run: () => root.extend(), description: "Places the enabled displays side by side without mirroring." }),
        root.withOptions(displayRow("Screen", "mirrorAll", "Mirror all displays", "action"), { button: "Stage mirrored layout",
            showIf: () => root.canMirror && root.draft.filter(output => !output.disabled).length > 1,
            locked: () => !root.editable, run: () => root.mirrorAll(), description: "Shows the main display on every other enabled display." }),
        root.withOptions(displayRow("Screen", "autoScale", "Scale displays by pixel density", "action"), { button: "Stage automatic scaling",
            showIf: () => root.configurable && root.draft.some(output => !output.disabled), locked: () => !root.editable, run: () => root.autoScale(), keywords: ["DPI", "autoscale", "HiDPI"] }),
        root.withOptions(editingRow("Colour", "colour", "Colour mode", "choice", "colorMode"), {
            showIf: () => root.canColour && !!root.selectedOutput, state: () => root.selectedOutput?.colorMode || "srgb",
            choices: [choice("sRGB", "srgb"), choice("Wide gamut", "wide"), choice("HDR", "hdr")], keywords: ["HDR", "wide gamut", "color"] }),
        root.withOptions(editingRow("Colour", "sdrBrightness", "SDR brightness in HDR", "range", "sdrBrightness"), {
            showIf: () => root.canColour && root.selectedOutput?.colorMode === "hdr", state: () => root.selectedOutput?.sdrBrightness || 1,
            min: 1, max: 6, step: 0.1, unit: "×", keywords: ["HDR", "SDR", "brightness"] }),
        root.withOptions(displayRow("Style-X", "shell.uiScale", "Interface scale on this display", "range"), {
            showIf: () => !!root.selectedOutput, locked: () => !Ryoku.Settings.ready,
            state: () => Math.round(root.shellSetting("ui_scale", 1) * 100), set: value => root.patchDisplay("ui_scale", Number(value) / 100),
            min: 50, max: 200, step: 5, unit: "%", description: "Scales Style-X without changing how apps draw.", keywords: ["HiDPI", "UI scale", "shell", "bar"] }),
        root.withOptions(displayRow("Style-X", "shell.bar", "Show the Style-X bar on this display", "switch"), {
            showIf: () => !!root.selectedOutput, locked: () => !Ryoku.Settings.ready,
            state: () => root.shellSetting("bar", true), set: value => root.patchDisplay("bar", Boolean(value)), keywords: ["bar", "panel", "monitor"] }),
        root.withOptions(displayRow("Style-X", "shell.widgets", "Show desktop widgets on this display", "switch"), {
            showIf: () => !!root.selectedOutput, locked: () => !Ryoku.Settings.ready,
            state: () => root.shellSetting("widgets", true), set: value => root.patchDisplay("widgets", Boolean(value)), keywords: ["widgets", "desktop", "monitor"] }),
        root.withOptions(displayRow("Layout profiles", "profile.pick", "Saved display layout", "choice"), {
            showIf: () => root.configurable, state: () => root.profilePick, set: value => root.profilePick = value,
            get choices() { return [root.choice("Choose a profile", ""), ...root.profiles.map(profile => root.choice(profile.name, profile.name))] },
            note: () => root.selectedProfile ? (root.selectedProfile.matches ? "The profile’s displays are connected." : "Some displays in this profile are not connected.") : "", keywords: ["profile", "monitor", "layout", "saved"] }),
        root.withOptions(displayRow("Layout profiles", "profile.load", "Load the selected profile", "action"), { button: "Load profile",
            showIf: () => root.configurable && !(root.reviewing && root.reviewProfile),
            locked: () => !root.editable || root.dirty || profileQuery.running || !root.selectedProfile?.matches || !root.activeOutputs.length,
            run: () => root.loadProfile(), description: "Loads a matching layout with the same timed confirmation as Apply." }),
        ...reviewRows("Layout profiles", "profile.", true),
        root.withOptions(displayRow("Layout profiles", "profile.name", "Name the current layout", "text"), { placeholder: "Office",
            showIf: () => root.configurable, state: () => root.profileName, set: value => root.profileName = value }),
        root.withOptions(displayRow("Layout profiles", "profile.save", "Save current layout as a profile", "action"), { button: "Save profile",
            showIf: () => root.configurable, locked: () => !root.editable || root.dirty || !root.profileName.trim() || !root.activeOutputs.length,
            run: () => root.saveProfile(), description: "Apply and keep staged changes before saving them in a profile." }),
        root.withOptions(displayRow("Layout profiles", "profile.remove", "Delete the selected profile", "action"), { button: "Delete profile",
            showIf: () => root.configurable && !!root.selectedProfile, locked: () => !root.editable, run: () => root.deleteProfile() }),
        root.withOptions(displayRow("Resolution presets", "preset.pick", "Saved resolution preset", "choice"), {
            showIf: () => root.configurable, state: () => root.presetPick, set: value => root.presetPick = value,
            get choices() { return [root.choice("Choose a preset", ""), ...root.presets.map(preset => root.choice(preset.name + " · " + preset.mode + " · " + preset.scale + "×", preset.name))] },
            keywords: ["preset", "resolution", "scale", "custom", "Hz"] }),
        root.withOptions(displayRow("Resolution presets", "preset.stage", "Use preset on this display", "action"), { button: "Stage preset",
            showIf: () => root.configurable && !!root.selectedOutput, locked: () => !root.editable || !root.selectedPreset,
            run: () => { if (root.selectedPreset) root.setMode(root.selectedPreset.mode, root.selectedPreset.scale); }, description: "Stages the preset's resolution and scale for the selected display." }),
        root.withOptions(displayRow("Resolution presets", "preset.name", "Name the resolution preset", "text"), { placeholder: "Presentation",
            showIf: () => root.configurable && !!root.selectedOutput, state: () => root.presetName, set: value => root.presetName = value }),
        root.withOptions(displayRow("Resolution presets", "preset.save", "Save this resolution and scale", "action"), { button: "Save preset",
            showIf: () => root.configurable && !!root.selectedOutput,
            locked: () => !root.editable || !root.presetName.trim() || !(root.selectedOutput?.scale > 0) || !root.modeOf(root.selectedOutput?.mode ?? ""),
            run: () => root.savePreset(), description: "Stores the selected display's explicit mode and scale without applying the layout." }),
        root.withOptions(displayRow("Resolution presets", "preset.remove", "Delete the selected preset", "action"), { button: "Delete preset",
            showIf: () => root.configurable && !!root.selectedPreset, locked: () => !root.editable, run: () => root.deletePreset() }),
        root.withOptions(displayRow("Night Light", "night.enabled", "Night Light now", "switch"), {
            showIf: () => root.hasNight, locked: () => root.night.on === undefined,
            state: () => root.night.on ?? false, set: value => root.nightSet({ on: Boolean(value) }), keywords: ["blue light", "warm", "tint"] }),
        root.withOptions(displayRow("Night Light", "night.temperature", "Night Light temperature", "range"), {
            showIf: () => root.hasNight, locked: () => root.night.on !== true,
            state: () => root.night.temperature ?? 4000, set: value => root.nightSet({ on: true, temperature: Number(value) }),
            min: 1000, max: 6500, step: 100, unit: " K", description: "Lower is warmer." }),
        root.withOptions(displayRow("Night Light", "night.schedule", "Night Light schedule", "choice"), {
            showIf: () => root.hasNight, locked: () => root.night.on === undefined,
            choices: [choice("Off", "off"), choice("Sunset to sunrise", "sun"), choice("Fixed hours", "clock")],
            state: () => root.night.schedule ?? "off", set: value => root.nightSet({ schedule: value }), keywords: ["sunset", "sunrise", "schedule", "clock"] }),
        root.withOptions(displayRow("Night Light", "night.start", "Warm the screen at", "text"), { placeholder: "22:00",
            showIf: () => root.hasNight && root.night.schedule === "clock", state: () => root.clockLabel(root.night.startAt ?? 1320), set: value => root.clockEdit("startAt", value) }),
        root.withOptions(displayRow("Night Light", "night.stop", "Restore normal colours at", "text"), { placeholder: "07:00",
            showIf: () => root.hasNight && root.night.schedule === "clock", state: () => root.clockLabel(root.night.stopAt ?? 420), set: value => root.clockEdit("stopAt", value) }),
        root.withOptions(displayRow("Night Light", "night.margin", "Sunrise and sunset margin", "range"), {
            showIf: () => root.hasNight && root.night.schedule === "sun", state: () => root.night.marginMin ?? 60,
            set: value => root.nightSet({ schedule: "sun", marginMin: Number(value) }), min: 0, max: 180, step: 15, unit: " min" })
    ]
}
