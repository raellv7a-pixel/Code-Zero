pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io
import Ryoku.Ui.Singletons as Ui
import "ryokuSettings/Singletons" as Ryoku

QtObject {
    id: root

    property var status: ({})
    property string error: ""
    property bool writing: false
    property string operation: ""
    readonly property bool available: status.supported === true || status.installed === true
    readonly property bool enabled: root.value("phone.enabled", false) === true && status.installed === true
    readonly property bool busy: operation !== "" || deviceAction.running || writing
    readonly property var paired: (status.devices ?? []).filter(device => device.paired === true)
    readonly property var primary: status.primaryDevice ?? paired[0] ?? null
    readonly property string statusLine: {
        if (root.operation) return Ui.I18n.tr(root.operation);
        if (!root.enabled) return Ui.I18n.tr("Not set up");
        if (!root.primary) return Ui.I18n.tr("No phone paired yet");
        const name = root.primary.name || root.primary.id;
        if (!root.primary.reachable) return Ui.I18n.tr("Paired with %1 · not connected").arg(name);
        return root.primary.battery >= 0 ? Ui.I18n.tr("Connected to %1 · %2%").arg(name).arg(root.primary.battery)
            : Ui.I18n.tr("Connected to %1").arg(name);
    }
    readonly property var qualityPresets: ({ saver: [1024, 30, "4M"], balanced: [1600, 60, "8M"], sharp: [0, 60, "16M"] })
    readonly property string qualityMode: {
        const size = Number(root.value("phone.scrcpy.maxSize", 0));
        const fps = Number(root.value("phone.scrcpy.maxFps", 60));
        const rate = root.value("phone.scrcpy.videoBitRate", "8M");
        return Object.keys(root.qualityPresets).find(key => {
            const preset = root.qualityPresets[key];
            return preset[0] === size && preset[1] === fps && preset[2] === rate;
        }) ?? "custom";
    }
    readonly property string resolution: {
        const width = Number(root.value("phone.webcam.width", 1280));
        const height = Number(root.value("phone.webcam.height", 720));
        return width === 1280 && height === 720 ? "720p" : width === 1920 && height === 1080 ? "1080p" : "";
    }

    function value(key: string, fallback: var): var { return Ryoku.Settings.get(key) ?? fallback; }
    function refresh(): void { if (!readStatus.running) readStatus.running = true; }
    function patch(changes: var, index: int): void {
        if (index === changes.length) { root.writing = false; return; }
        const change = changes[index];
        Ryoku.Settings.patch(change[0], change[1], (ok, reason) => {
            if (ok) root.patch(changes, index + 1);
            else {
                root.writing = false;
                root.error = reason || Ui.I18n.tr("Could not save this phone setting.");
            }
        });
    }
    function save(changes: var): void {
        if (!Ryoku.Settings.ready || root.busy) return;
        root.error = "";
        root.writing = true;
        root.patch(changes, 0);
    }
    function quality(value: string): void {
        const preset = root.qualityPresets[value];
        if (preset) root.save([["phone.scrcpy.maxSize", preset[0]], ["phone.scrcpy.maxFps", preset[1]], ["phone.scrcpy.videoBitRate", preset[2]]]);
    }
    function resolutionPick(value: string): void {
        if (value === "720p" || value === "1080p") root.save([["phone.webcam.width", value === "720p" ? 1280 : 1920],
            ["phone.webcam.height", value === "720p" ? 720 : 1080]]);
    }
    function setEnabled(on: bool): void {
        if (!root.status.supported || !Ryoku.Settings.ready || root.busy) return;
        root.error = "";
        root.operation = on ? "Installing..." : "Removing...";
        setup.turningOn = on;
        if (on) setup.running = true;
        else Ryoku.Settings.patch("phone.enabled", false, (ok, reason) => {
            if (ok) setup.running = true;
            else {
                root.operation = "";
                root.error = reason || Ui.I18n.tr("Could not save this phone setting.");
            }
        });
    }
    function unpair(device: string): void {
        if (root.busy || !device) return;
        root.error = "";
        deviceAction.exec(["ryoku-hub", "phone", "unpair", device]);
    }
    function row(id: string, label: string, kind: string, options: var): var {
        const spec = { section: "connections", group: "Phone", path: "ryoku." + id, label, kind,
            showIf: () => root.available && root.enabled, locked: () => root.busy || !Ryoku.Settings.ready };
        for (const key of Object.keys(options)) Object.defineProperty(spec, key, Object.getOwnPropertyDescriptor(options, key));
        return spec;
    }
    function setting(part: string, key: string, label: string, description: string, kind: string, fallback: var, options: var): var {
        const path = "phone." + key;
        const setting = { part, description,
            state: () => kind === "packages" ? Array.from(root.value(path, fallback)).join(", ") : root.value(path, fallback),
            set: value => {
                if (kind === "integer") {
                    const number = Number(value);
                    if (!/^\d+$/.test(value) || number < options.min || number > options.max) {
                        root.error = Ui.I18n.tr("Enter a whole number from %1 to %2.").arg(options.min).arg(options.max);
                        return;
                    }
                    value = number;
                } else if (kind === "packages") value = value.split(",").map(entry => entry.trim()).filter(entry => entry);
                root.save([[path, value]]);
            }
        };
        if (kind === "integer") setting.note = () => root.error;
        return root.row(path, label, kind === "packages" || kind === "integer" ? "text" : kind, Object.assign(setting, options));
    }
    function choices(values: var): var { return values.map(pair => ({ value: pair[0], label: pair[1] })); }

    readonly property var rows: [
        root.row("phone.enabled", "Enable Phone", "switch", { showIf: () => root.available,
            locked: () => !root.status.supported || !Ryoku.Settings.ready || root.busy, state: () => root.enabled,
            set: value => root.setEnabled(value), note: () => root.statusLine, keywords: ["android", "install", "remove"] }),
        root.row("phone.kit", "Phone pairing and tools", "action", { showIf: () => root.available, locked: () => root.busy,
            get button() { return root.primary ? "Open Phone" : "Set up your phone"; },
            description: "Pair, mirror and share with your phone in Kit.", run: () => Ui.Spawn.runApp(["ryoku-kit", "phone"], { label: "ryoku-kit" }) }),
        root.row("phone.refresh", "Phone status", "action", { showIf: () => root.available, locked: () => readStatus.running || root.busy,
            button: "Refresh", run: () => root.refresh(), note: () => root.error || root.statusLine }),
        root.setting("Notifications", "desktopNotifications", "Show phone notifications", "Show phone alerts on this PC.", "switch", true, {}),
        root.setting("Notifications", "contacts.enabled", "Load contacts", "Use names for calls, messages and search.", "switch", true, {}),
        root.row("phone.quality", "Quality", "choice", { part: "Screen mirroring", description: "Choose detail and network use together.",
            state: () => root.qualityMode, set: value => root.quality(value),
            get choices() { const options = root.choices([["saver", "Saver"], ["balanced", "Balanced"], ["sharp", "Sharp"]]);
                if (root.qualityMode === "custom") options.push({ value: "custom", label: "Custom" }); return options; } }),
        root.setting("Screen mirroring", "scrcpy.turnScreenOff", "Phone screen off", "Keep the phone display dark while mirroring.", "switch", false, {}),
        root.setting("Screen mirroring", "scrcpy.audio", "Phone audio here", "Play phone audio through this PC.", "switch", true, {}),
        root.setting("Screen mirroring", "scrcpy.clipboardSync", "Shared clipboard", "Copy and paste between both devices.", "switch", true, {}),
        root.setting("Screen mirroring", "scrcpy.stayAwake", "Keep phone awake", "Prevent sleep while the phone is connected.", "switch", true, {}),
        root.row("phone.webcam.setup", "Webcam setup incomplete", "action", { part: "Webcam", button: "Finish setup", description: "Restore the camera module used by video apps.",
            showIf: () => root.enabled && !root.status.configured, locked: () => root.busy || !root.status.supported, run: () => root.setEnabled(true) }),
        root.setting("Webcam", "webcam.cameraFacing", "Camera", "Choose the lens used as a webcam.", "choice", "back", { choices: root.choices([["back", "Back"], ["front", "Front"]]) }),
        root.row("phone.webcam.resolution", "Resolution", "choice", { part: "Webcam", description: "Set the webcam picture size.",
            state: () => root.resolution, set: value => root.resolutionPick(value), choices: root.choices([["720p", "720p"], ["1080p", "1080p"]]) }),
        root.setting("Webcam", "webcam.fps", "Frame rate", "Choose smoothness for video calls.", "choice", 30, { choices: root.choices([[30, "30"], [60, "60"]]) }),
        root.setting("Microphone", "microphone.micGain", "Gain", "Adjust the phone microphone level.", "range", 100, { min: 0, max: 200, unit: "%" }),
        root.setting("Microphone", "microphone.monitor", "Hear yourself", "Play the phone microphone locally.", "switch", false, {}),
        root.setting("Microphone", "microphone.setDefault", "Use as default", "Make the phone this PC's default microphone.", "switch", false, {}),
        root.row("phone.devices", "Paired devices", "info", { part: "Paired devices", state: () => root.paired.length || Ui.I18n.tr("No phone paired yet") }),
        root.setting("Wireless debugging", "scrcpy.useWireless", "Wireless debugging", "Use Android debugging over the local network.", "switch", false, {}),
        root.setting("Wireless debugging", "scrcpy.autoWirelessIp", "Find address automatically", "Use the phone's discovered network address.", "switch", true, {}),
        root.setting("Wireless debugging", "scrcpy.wirelessIp", "Wireless address", "Manual address when discovery is off.", "text", "", { placeholder: "192.168.1.20" }),
        root.setting("Wireless debugging", "scrcpy.wirelessPort", "Wireless port", "Android's wireless debugging port.", "integer", 5555, { min: 1, max: 65535 }),
        root.setting("Wireless debugging", "scrcpy.pinAdbPort", "Keep this port", "Ignore ports found automatically.", "switch", false, {}),
        root.setting("Sessions", "scrcpy.keyboardMode", "Keyboard mode", "Hardware mode supports layouts and shortcuts.", "choice", "uhid", { choices: root.choices([["uhid", "Hardware"], ["sdk", "Compatible"]]) }),
        root.setting("Sessions", "scrcpy.autoResume", "Resume sessions", "Reconnect interrupted phone windows.", "switch", true, {}),
        root.setting("Sessions", "scrcpy.showTouches", "Show touches", "Draw touch points on the mirrored screen.", "switch", false, {}),
        root.setting("Sessions", "scrcpy.recording.folder", "Recording folder", "Leave empty to use Videos.", "text", "", { placeholder: "~/Videos" }),
        root.setting("App windows", "scrcpy.appMode.showAppIcons", "App icons", "Load icons for Android app windows.", "switch", true, {}),
        root.setting("App windows", "scrcpy.appMode.autoUnlock", "Unlock before launch", "Open a trusted lock screen before an app.", "switch", true, {}),
        root.setting("App windows", "scrcpy.appMode.flexDisplay", "Flexible display", "Use a dedicated Android display for apps.", "switch", false, {}),
        root.setting("App windows", "scrcpy.appMode.displayWidth", "Display width", "Virtual display width in pixels.", "integer", 1280, { min: 320, max: 7680 }),
        root.setting("App windows", "scrcpy.appMode.displayHeight", "Display height", "Virtual display height in pixels.", "integer", 960, { min: 320, max: 7680 }),
        root.setting("App windows", "scrcpy.appMode.displayDpi", "Display density", "Virtual display density in DPI.", "integer", 240, { min: 72, max: 640 }),
        root.setting("App windows", "scrcpy.appMode.onSessionEnd", "After closing", "Choose what the phone does when an app closes.", "choice", "home",
            { choices: root.choices([["home", "Home"], ["continue", "Continue"], ["lock", "Lock"]]) }),
        root.setting("Devices", "contacts.hideUnnamed", "Hide unnamed contacts", "Leave unsaved numbers out of contacts.", "switch", true, {}),
        root.setting("Devices", "webcam.videoDevice", "Webcam device", "Leave empty to use the managed device.", "text", "", { placeholder: "/dev/video10" }),
        root.setting("Devices", "microphone.enabled", "Phone microphone source", "Expose the phone as a PipeWire input.", "switch", false, {}),
        root.setting("Alarms", "alarm.enabled", "Phone alarms", "Show the next alarm and alert when it rings.", "switch", true, {}),
        root.setting("Alarms", "alarm.pollMinutes", "Check every", "Minutes between alarm checks.", "integer", 10, { min: 1, max: 1440 }),
        root.setting("Alarms", "alarm.clockApps", "Clock apps", "Comma-separated Android clock packages.", "packages", [], { placeholder: "com.google.android.deskclock" }),
        root.setting("Alarms", "alarm.ignorePackages", "Ignored packages", "Comma-separated packages that never count as alarms.", "packages", [], { placeholder: "com.example.timer" })
    ].concat(root.paired.map(device => root.row("phone.device." + device.id, device.name || device.id, "action", {
        part: "Paired devices", button: "Unpair", run: () => root.unpair(device.id), note: () => Ui.I18n.tr(device.reachable ? "Connected" : "Not connected")
    })))

    property Process readStatus: Process {
        id: readStatus
        command: ["ryoku-hub", "phone", "status"]
        environment: Ui.Spawn.env
        stdout: StdioCollector { id: statusOut }
        stderr: StdioCollector { id: statusError }
        onExited: code => {
            if (code === 0) {
                try { root.status = JSON.parse(statusOut.text || "{}"); }
                catch (_) { root.error = Ui.I18n.tr("Phone status returned invalid data."); }
            } else root.error = statusError.text.trim() || Ui.I18n.tr("Could not read phone support on this system.");
        }
    }
    property Process setup: Process {
        id: setup
        property bool turningOn: false
        environment: Ui.Spawn.env
        command: ["ryoku-hub", "phone", turningOn ? "on" : "off"]
        stderr: StdioCollector { id: setupError }
        onExited: code => {
            if (code === 0 && turningOn) {
                Ryoku.Settings.patch("phone.enabled", true, (ok, reason) => {
                    root.operation = "";
                    if (!ok) root.error = reason || Ui.I18n.tr("Phone tools installed, but Phone could not be enabled.");
                    root.refresh();
                });
            } else {
                root.operation = "";
                if (code !== 0) root.error = setupError.text.trim() || Ui.I18n.tr(turningOn ? "Phone tools could not be installed." : "Phone tools could not be removed.");
                root.refresh();
            }
        }
    }
    property Process deviceAction: Process {
        id: deviceAction
        environment: Ui.Spawn.env
        stderr: StdioCollector { id: deviceError }
        onExited: code => {
            if (code !== 0) root.error = deviceError.text.trim() || Ui.I18n.tr("The phone could not be unpaired.");
            root.refresh();
        }
    }
}
