pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.services

Singleton {
    id: root

    readonly property string helper: "/usr/bin/code-zero-update"
    property bool started: false
    property bool probeDone: false
    property bool helperPresent: false
    property string operation: ""
    property var release: null
    property string checkError: ""
    property string installError: ""
    property string appliedVersion: ""
    property bool shellDaemonApplied: false
    property bool appsApplied: false
    property bool componentsApplied: false
    property string lastNotifiedTag: ""
    property real lastCheckedAt: 0

    readonly property bool supported: helperPresent && release?.state !== "unsupported"
    readonly property bool available: release?.state === "available"
    readonly property bool busy: !probeDone || operation.length > 0
    readonly property int checkEvery: Config.ready
        ? (({ hourly: 3600000, daily: 86400000, weekly: 604800000 })[Config.options?.codeZeroUpdates?.interval ?? "hourly"] ?? 0)
        : 0
    readonly property bool notifyEnabled: Config.ready && (Config.options?.codeZeroUpdates?.notify ?? true)
    readonly property string statusText: {
        if (operation === "install") return Translation.tr("Installing Style-X…");
        if (operation === "check" || !probeDone) return Translation.tr("Checking for Style-X updates…");
        if (componentsApplied) {
            const instruction = Translation.tr("Components installed. Apply the desktop configuration: %1")
                .arg("ryoku materialize && ryoku wm act config.reload && ryoku-shell reload");
            const restart = appliedVersion ? Translation.tr("Style-X %1 was installed. Restart the shell to use it.").arg(appliedVersion) + "\n" : "";
            return restart + (appsApplied ? instruction + "\n" + Translation.tr("See the release notes to restart updated apps.") : instruction);
        }
        if (appliedVersion) return Translation.tr("Style-X %1 was installed. Restart the shell to use it.").arg(appliedVersion);
        if (appsApplied) return Translation.tr("Apps updated. Reopen X-Music and restart the X-IA service before reopening X-IA.");
        if (installError) return installError;
        if (checkError) return checkError;
        if (!helperPresent) return Translation.tr("The Style-X update helper is not installed.");
        if (release?.state === "unsupported") return Translation.tr("The signed release channel does not support this installation.");
        if (available && release.pilotPending === false && (release.apps?.length || release.components?.length))
            return root.extraUpdatesText();
        if (available) return Translation.tr("Installed: %1 · Available: %2").arg(release.installed).arg(release.version);
        if (release?.state === "current") return Translation.tr("Style-X %1 is up to date.").arg(release.installed);
        return Translation.tr("No update check yet.");
    }

    function extraUpdatesText(): string {
        if (root.release?.components?.length)
            return Translation.tr("Component updates available: %1").arg(root.release.components.concat(root.release.apps ?? []).join(" · "));
        return Translation.tr("App updates available: %1").arg((root.release?.apps ?? []).join(" · "));
    }

    onCheckEveryChanged: Qt.callLater(root.schedule)
    onAvailableChanged: Qt.callLater(root.maybeNotify)
    onNotifyEnabledChanged: Qt.callLater(root.maybeNotify)

    function start(): void {
        if (root.started) return;
        root.started = true;
        probe.running = true;
    }

    function schedule(): void {
        periodic.stop();
        if (!root.started || !root.helperPresent || root.busy || root.appliedVersion || !root.checkEvery) return;
        const remaining = root.lastCheckedAt ? root.lastCheckedAt + root.checkEvery - Date.now() : 4000;
        periodic.interval = Math.max(1, Math.min(root.checkEvery, remaining));
        periodic.start();
    }

    function check(): void {
        root.beginCheck(true);
    }

    function beginCheck(manual: bool): void {
        if (root.busy || !root.helperPresent || root.appliedVersion) return;
        if (manual) {
            root.installError = "";
            root.appsApplied = false;
            root.componentsApplied = false;
        }
        root.checkError = "";
        periodic.stop();
        root.operation = "check";
        worker.exec(["code-zero-update", "check"]);
    }

    function install(): void {
        if (root.busy || !root.available || root.appliedVersion) return;
        // Display and authorize the same verified manifest; the helper rechecks it as root.
        const shown = root.release;
        periodic.stop();
        root.installError = "";
        root.operation = "install";
        worker.exec(["/usr/bin/pkexec", root.helper, "install", shown.tag, shown.digest]);
    }

    function decode(text: string): var {
        try {
            const data = JSON.parse(text);
            if (data?.state === "unsupported") return data;
            if (typeof data?.installed !== "string" || !data.installed) return null;
            if (data.state === "current") return data;
            if (data.state === "available" && typeof data.version === "string"
                && /^\d+(?:\.\d+)*-\d+$/.test(data.version) && data.tag === "style-x-" + data.version
                && typeof data.digest === "string" && /^[a-f0-9]{64}$/.test(data.digest)
                && typeof data.notes === "string") return data;
        } catch (e) {}
        return null;
    }

    function finish(code: int, normal: bool, output: string, error: string): void {
        if (root.operation === "check") {
            root.lastCheckedAt = Date.now();
            root.release = normal && code === 0 ? root.decode(output) : null;
            if (!root.release)
                root.checkError = Translation.tr("Could not check for Style-X updates.") + (error ? "\n" + error : "");
        } else if (root.operation === "install") {
            if (normal && code === 0) {
                root.shellDaemonApplied = root.release.shellDaemonPending === true;
                root.componentsApplied = Boolean(root.release.components?.length);
                root.appsApplied = Boolean(root.release.apps?.length);
                if (root.release.pilotPending !== false)
                    root.appliedVersion = root.release.version;
                else if (!root.componentsApplied)
                    root.appsApplied = true;
                root.release = null;
            } else if (normal && code === 126) {
                root.installError = Translation.tr("Update authorization was cancelled.");
            } else {
                root.installError = Translation.tr("Could not install the Style-X update.") + (error ? "\n" + error : "");
            }
        }
        root.operation = "";
        root.maybeNotify();
        root.schedule();
    }

    function openSettings(): void {
        IrisRyokuSettingsState.open("updates");
    }

    function restartShell(): void {
        if (!root.appliedVersion || root.busy) return;
        // Both commands must outlive this surface. A replaced daemon binary
        // needs systemd to start it; the old binary can only reload its child.
        Quickshell.execDetached(root.shellDaemonApplied
            ? ["systemctl", "--user", "--no-block", "restart", "ryoku-shell.service"]
            : ["ryoku-shell", "reload"]);
    }

    function maybeNotify(): void {
        if (!root.notifyEnabled || root.busy || !root.available || root.release.tag === root.lastNotifiedTag) return;
        if (!noticeDelay.running) noticeDelay.start();
    }

    function notify(): void {
        if (!root.notifyEnabled || root.busy || !root.available || root.release.tag === root.lastNotifiedTag) return;
        // Keep the full notes as plain text in Prism. Banners only need a short excerpt.
        const notes = root.release.notes.trim().replace(/</g, "‹").replace(/>/g, "›").replace(/&/g, "＆");
        const chars = Array.from(notes);
        const excerpt = chars.length > 320 ? chars.slice(0, 320).join("") + "…" : notes;
        const title = root.release.pilotPending === false && (root.release.apps?.length || root.release.components?.length)
            ? root.extraUpdatesText()
            : Translation.tr("Style-X %1 is available").arg(root.release.version);
        const action = Translation.tr("Open Prism Updates");
        root.lastNotifiedTag = root.release.tag;
        notifier.exec(["notify-send", "--app-name=Code-Zero", "--icon=system-software-update",
            "--action=default=" + action, "--action=code-zero-updates=" + action, "--", title, excerpt]);
    }

    Timer {
        id: periodic
        onTriggered: root.beginCheck(false)
    }

    // The family restores notification history and loads translations asynchronously at startup.
    Timer {
        id: noticeDelay
        interval: 1500
        onTriggered: root.notify()
    }

    Process {
        id: probe
        command: ["/bin/sh", "-c", "command -v code-zero-update >/dev/null 2>&1"]
        onExited: (code, status) => {
            root.helperPresent = status === 0 && code === 0;
            root.probeDone = true;
            root.schedule();
        }
        onRunningChanged: if (!running && !root.probeDone) Qt.callLater(() => { root.probeDone = true; })
    }

    Process {
        id: worker
        stdout: StdioCollector { id: result }
        stderr: StdioCollector { id: failure }
        onExited: (code, status) => root.finish(code, status === 0, result.text, failure.text.trim())
        // FailedToStart has no exited signal in Quickshell.
        onRunningChanged: if (!running && root.operation) Qt.callLater(() => {
            if (!worker.running && root.operation) root.finish(-1, false, "", "");
        })
    }

    Process {
        id: notifier
        stdout: StdioCollector { id: action }
        onExited: (code, status) => {
            if (status === 0 && code === 0 && ["default", "code-zero-updates"].includes(action.text.trim())) root.openSettings();
        }
    }
}
