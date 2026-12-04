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
    property string planError: ""
    property string configError: ""
    property string transactionResult: ""
    property string transactionError: ""
    property string installedNotes: ""
    property var configurationResult: null
    property var configurationChoices: ({})
    property var progress: null
    property bool planReviewed: false
    property bool restartPending: false
    property string appliedVersion: ""
    property bool shellDaemonApplied: false
    property bool appsApplied: false
    property bool componentsApplied: false
    property string lastNotifiedTag: ""
    property real lastCheckedAt: 0
    property real lastVerifiedAt: 0

    property bool automaticCheckDeferred: false
    property bool officialNeedsCheck: false
    property var localStatus: null
    property string localStatusError: ""
    property string localRequest: ""
    property bool localRefreshPending: false
    property var localPlan: null
    property string localPath: ""
    property string localError: ""
    property string localResult: ""
    property string packError: ""
    property string packResult: ""

    readonly property bool supported: helperPresent && release?.state !== "unsupported"
    readonly property bool available: release?.state === "available"
    readonly property bool busy: !probeDone || operation.length > 0
    readonly property bool localTransaction: ["local-install", "rollback", "local-recover"].includes(operation)
    readonly property bool packageTask: localTransaction || operation === "transaction" || operation === "recover" || operation === "install"
    readonly property bool localBusy: !probeDone || packageTask || localRequest !== ""
    readonly property bool localRecoveryRequired: localStatus?.recovery === true
    readonly property bool canReviewLocal: !localBusy && localStatus?.supported === true
    readonly property bool canPackLocal: canReviewLocal && localStatus.localTrusted
    readonly property bool canInstallLocal: canReviewLocal && !busy && !localRecoveryRequired
        && localPlan?.compatible === true && localPlan.operations.length > 0
    readonly property bool canRollbackLocal: canReviewLocal && !busy && localStatus?.rollback != null
    readonly property bool canRecoverLocal: canReviewLocal && !busy && localRecoveryRequired
    readonly property real verifiedFraction: {
        const step = root.progress;
        return root.packageTask && ["download", "verified"].includes(step?.stage)
            && Number.isInteger(step.completed) && Number.isInteger(step.total)
            && step.total > 0 && step.completed >= 0 && step.completed <= step.total
            ? step.completed / step.total : -1;
    }
    readonly property bool v2: release?.schema === 2
    readonly property bool recoveryRequired: v2 && release.state === "recovery"
    readonly property var packageOperations: v2 ? (release.operations ?? []) : []
    readonly property var nativeAppOperations: packageOperations.filter(entry => root.isNativeApp(entry.id))
    readonly property var platformOperations: packageOperations.filter(entry => !root.isNativeApp(entry.id))
    readonly property bool installChoicesOnly: v2 && nativeAppOperations.some(entry => entry.action === "install")
        && packageOperations.every(entry => (!entry.required && entry.action === "blocked")
            || (root.isNativeApp(entry.id) && !entry.required && entry.action === "install"))
    readonly property bool updateAvailable: available && !installChoicesOnly
    readonly property var configuration: v2 ? (release.configuration ?? []) : []
    readonly property bool configurationAvailable: v2 && release.configurationAvailable === true
    readonly property bool canCheck: helperPresent && !busy && (!appliedVersion || restartPending)
    readonly property bool packageBlocked: packageOperations.some(entry => entry.selected && entry.action === "blocked")
    readonly property bool packageSelected: packageOperations.some(entry => entry.selected && entry.action !== "blocked")
    readonly property bool canInstall: !busy && !localRequest && !localRecoveryRequired && !officialNeedsCheck && available && (v2
        ? planReviewed && packageSelected && !packageBlocked : !appliedVersion)
    readonly property string installNote: {
        if (officialNeedsCheck) return Translation.tr("Check again before installing any packages.");
        if (!planReviewed) return "";
        if (packageBlocked) return Translation.tr("A selected package change is blocked.");
        if (!packageSelected) return installChoicesOnly
            ? Translation.tr("Select the apps you want to install.")
            : Translation.tr("No package changes selected.");
        return "";
    }
    readonly property bool configurationBlocked: configuration.some(entry => entry.required && entry.state === "conflict")
    readonly property bool canReviewConfiguration: !busy && !localRecoveryRequired && !officialNeedsCheck
        && !checkError && configurationAvailable && release.configurationPending === true && !configurationBlocked
    readonly property bool configurationHasSelection: configuration.some(entry => root.choiceValue(entry.id))
    readonly property bool configurationChoicesReady: configuration.every(entry =>
        !entry.required || (entry.choices.length ? root.choiceValue(entry.id) : entry.state !== "manual"))
    readonly property bool canConfigure: canReviewConfiguration && configurationChoicesReady
    readonly property bool canSkipConfiguration: configurationChoicesReady && !configurationHasSelection
    readonly property int checkEvery: Config.ready
        ? (({ hourly: 3600000, daily: 86400000, weekly: 604800000 })[Config.options?.codeZeroUpdates?.interval ?? "hourly"] ?? 0)
        : 0
    readonly property bool notifyEnabled: Config.ready && (Config.options?.codeZeroUpdates?.notify ?? true)
    readonly property string statusText: {
        if (operation === "plan") return Translation.tr("Refreshing the signed update plan…");
        if (operation === "config") return Translation.tr("Applying configuration choices…");
        if (operation === "transaction" || operation === "recover" || localTransaction) return root.progressText();
        if (operation === "install") return Translation.tr("Installing Style-X…");
        if (operation === "check" || operation === "recheck" || !probeDone)
            return Translation.tr("Checking for Style-X updates…");
        if (recoveryRequired)
            return root.errorText(Translation.tr("An interrupted update needs recovery."), checkError);
        if (checkError && (v2 || restartPending)) return checkError;
        if (restartPending) {
            const restart = appliedVersion
                ? Translation.tr("Style-X %1 was installed. Restart the shell to use it.").arg(appliedVersion)
                : Translation.tr("Restart the shell to use the installed update.");
            return appsApplied ? restart + "\n" + Translation.tr("See the release notes to restart updated apps.") : restart;
        }
        if (v2 && appsApplied) return Translation.tr("See the release notes to restart updated apps.");
        if (componentsApplied) {
            const instruction = Translation.tr("Components installed. Apply the desktop configuration: %1")
                .arg("ryoku materialize && ryoku wm act config.reload && ryoku-shell reload");
            const restart = appliedVersion ? Translation.tr("Style-X %1 was installed. Restart the shell to use it.").arg(appliedVersion) + "\n" : "";
            return restart + (appsApplied ? instruction + "\n" + Translation.tr("See the release notes to restart updated apps.") : instruction);
        }
        if (appliedVersion) return Translation.tr("Style-X %1 was installed. Restart the shell to use it.").arg(appliedVersion);
        if (appsApplied) return Translation.tr("Apps updated. Reopen X Music and restart the X IA service before reopening X IA.");
        if (installError) return installError;
        if (checkError) return checkError;
        if (!helperPresent) return Translation.tr("The Style-X update helper is not installed.");
        if (release?.state === "unsupported") return Translation.tr("The signed release channel does not support this installation.");
        if (available && installChoicesOnly)
            return Translation.tr("Native apps are available to install. No system update is required.");
        if (v2 && available)
            return Translation.tr("Style-X installed: %1 · Code-Zero update: %2").arg(release.installed).arg(release.version);
        if (v2 && release.state === "current")
            return Translation.tr("Code-Zero is up to date.");
        if (available && release.pilotPending === false && (release.apps?.length || release.components?.length))
            return root.extraUpdatesText();
        if (available) return Translation.tr("Installed: %1 · Available: %2").arg(release.installed).arg(release.version);
        if (release?.state === "current") return Translation.tr("Style-X %1 is up to date.").arg(release.installed);
        return Translation.tr("No update check yet.");
    }

    function progressText(): string {
        const step = root.progress;
        switch (step?.stage) {
        case "download":
        case "verified":
            return root.verifiedFraction >= 0
                ? Translation.tr("%1 of %2 packages verified").arg(step.completed).arg(step.total)
                : Translation.tr("Downloading packages…");
        case "prepare": return Translation.tr("Preparing the package transaction…");
        case "transaction": return Translation.tr("Applying package changes. Do not interrupt the update.");
        case "done": return Translation.tr("Package transaction finished.");
        default: return Translation.tr("Waiting for administrator authorization…");
        }
    }

    function readProgress(line: string): void {
        try {
            const step = JSON.parse(line);
            if (["download", "verified", "prepare", "transaction", "done"].includes(step?.stage))
                root.progress = step;
        } catch (e) {}
    }

    function isNativeApp(id: string): bool {
        return /^code-zero-app-[a-z0-9]+(?:-[a-z0-9]+)*$/.test(id);
    }

    function packageTitle(entry: var): string {
        if (!root.isNativeApp(entry.id)) return entry.name;
        // Match the package naming convention without a second list of apps.
        return entry.id.slice("code-zero-app-".length).split("-")
            .map(word => word.charAt(0).toUpperCase() + word.slice(1)).join(" ");
    }

    function optionalIds(): var {
        return root.packageOperations.filter(entry => entry.selected && !entry.required).map(entry => entry.id);
    }

    function selectPackage(id: string, selected: bool): void {
        if (root.officialNeedsCheck || root.localRecoveryRequired) return;
        if (root.busy || !root.v2 || !root.available || !root.planReviewed) return;
        const entry = root.packageOperations.find(entry => entry.id === id);
        if (!entry || entry.required || entry.selected === selected) return;
        const ids = root.optionalIds().filter(value => value !== id);
        if (selected) ids.push(id);
        periodic.stop();
        root.planError = "";
        root.planReviewed = false;
        root.operation = "plan";
        worker.exec([root.helper, "plan", root.release.tag, root.release.digest].concat(ids));
    }

    function choiceValue(id: string): string {
        const choice = root.configurationChoices[id];
        return typeof choice === "string" ? choice : "";
    }

    function selectConfiguration(id: string, choice: string): void {
        if (!root.canReviewConfiguration) return;
        const entry = root.configuration.find(entry => entry.id === id);
        if (!entry?.choices.includes(choice)) return;
        const next = Object.assign(Object.create(null), root.configurationChoices);
        next[id] = root.choiceValue(id) === choice ? "" : choice;
        root.configurationChoices = next;
    }

    function applyConfiguration(): void {
        if (!root.canConfigure) return;
        const args = root.configuration.filter(entry => root.choiceValue(entry.id))
            .map(entry => entry.id + "=" + root.choiceValue(entry.id));
        periodic.stop();
        root.configError = "";
        root.configurationResult = null;
        root.operation = "config";
        worker.exec([root.helper, "config", root.release.tag, root.release.digest, root.release.configDigest].concat(args));
    }

    function setRelease(data: var): void {
        const retained = Object.create(null);
        if (root.release?.tag === data?.tag && root.release?.configDigest === data?.configDigest) {
            for (const entry of (data?.configuration ?? [])) {
                const choice = root.choiceValue(entry.id);
                if (entry.choices.includes(choice)) retained[entry.id] = choice;
            }
        }
        root.configurationChoices = retained;
        root.release = data;
        root.planReviewed = data?.schema === 2 && data.state === "available";
    }

    function extraUpdatesText(): string {
        if (root.release?.components?.length)
            return Translation.tr("Component updates available: %1").arg(root.release.components.concat(root.release.apps ?? []).join(" · "));
        return Translation.tr("App updates available: %1").arg((root.release?.apps ?? []).join(" · "));
    }

    onCheckEveryChanged: Qt.callLater(root.schedule)
    onAvailableChanged: Qt.callLater(root.maybeNotify)
    onNotifyEnabledChanged: Qt.callLater(root.maybeNotify)
    onProbeDoneChanged: if (probeDone && localRefreshPending) Qt.callLater(root.runLocalStatus)

    function start(): void {
        if (root.started) return;
        root.started = true;
        probe.running = true;
    }

    function schedule(): void {
        periodic.stop();
        if (root.localTransaction) {
            root.automaticCheckDeferred = true;
            return;
        }
        root.automaticCheckDeferred = false;
        if (!root.started || !root.canCheck || !root.checkEvery) return;
        const remaining = root.lastCheckedAt ? root.lastCheckedAt + root.checkEvery - Date.now() : 4000;
        periodic.interval = Math.max(1, Math.min(root.checkEvery, remaining));
        periodic.start();
    }

    function check(): void {
        root.beginCheck(true);
    }

    function beginCheck(manual: bool): void {
        if (!root.canCheck) return;
        if (manual && !root.v2) {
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
        if (!root.canInstall) return;
        // Root independently checks the signed manifest and, for v2, the exact reviewed package plan.
        const shown = root.release;
        if (root.v2) {
            root.beginTransaction("transaction",
                ["install", shown.tag, shown.digest, shown.planDigest].concat(root.optionalIds()));
        } else {
            if (root.localPlan) root.clearLocalReview();
            periodic.stop();
            root.installError = "";
            root.operation = "install";
            worker.exec(["/usr/bin/pkexec", root.helper, "install", shown.tag, shown.digest]);
        }
    }

    function recover(): void {
        if (!root.busy && !root.localRequest && root.recoveryRequired)
            root.beginTransaction("recover", ["recover"]);
    }

    function refreshLocalStatus(): void {
        root.localRefreshPending = true;
        root.runLocalStatus();
    }

    function runLocalStatus(): void {
        if (!root.localRefreshPending || !root.probeDone || root.packageTask || root.localRequest) return;
        root.localRefreshPending = false;
        if (!root.helperPresent) return;
        root.localStatusError = "";
        root.localRequest = "local-status";
        localWorker.exec([root.helper, root.localRequest]);
    }

    function clearLocalReview(): void {
        root.localPlan = null;
        root.localPath = "";
        root.localError = "";
        root.localResult = "";
    }

    function reviewLocal(path: string): void {
        if (!root.canReviewLocal || !path) return;
        root.clearLocalReview();
        root.localPath = path;
        root.localRequest = "local-plan";
        localWorker.exec([root.helper, root.localRequest, path]);
    }

    function clearPackFeedback(): void {
        root.packError = "";
        root.packResult = "";
    }

    function packLocal(destination: string, notes: string, archives: var): void {
        if (!root.canPackLocal || !destination || !archives.length) return;
        root.clearPackFeedback();
        root.localRequest = "local-pack";
        localWorker.exec([root.helper, root.localRequest, "--", destination, notes].concat(archives));
    }

    function installLocal(): void {
        if (!root.canInstallLocal) return;
        const plan = root.localPlan;
        root.beginTransaction("local-install", ["local-install", root.localPath, plan.digest, plan.planDigest]);
    }

    function rollbackLocal(digest: string): void {
        if (root.canRollbackLocal && root.localStatus.rollback.digest === digest)
            root.beginTransaction("rollback", ["rollback", digest]);
    }

    function recoverLocal(): void {
        if (root.canRecoverLocal)
            root.beginTransaction("local-recover", ["recover"]);
    }

    function decodeLocal(request: string, text: string): var {
        const digest = /^[a-f0-9]{64}$/;
        const operations = rows => Array.isArray(rows)
            && rows.every(row => typeof row?.id === "string" && typeof row.name === "string" && typeof row.action === "string");
        try {
            const data = JSON.parse(text);
            if (request === "local-pack")
                return data?.mode === "local" && typeof data.path === "string" && data.path.startsWith("/") ? data : null;
            if (request === "local-status") {
                if (data?.supported === true && typeof data.recovery === "boolean"
                    && typeof data.localTrusted === "boolean" && typeof data.developmentTrusted === "boolean"
                    && Array.isArray(data.installedLocal)
                    && data.installedLocal.every(row => typeof row?.package === "string"
                        && ["local", "development"].includes(row.mode) && typeof row.build === "string")
                    && (data.rollback === null || (digest.test(data.rollback?.digest)
                        && typeof data.rollback.label === "string" && operations(data.rollback.operations))))
                    return data;
            } else if (["local", "development"].includes(data?.mode)
                && ["build", "fingerprint", "arch", "notes"].every(key => typeof data[key] === "string")
                && digest.test(data.digest) && digest.test(data.planDigest)
                && data.integrity === "verified" && typeof data.compatible === "boolean" && operations(data.operations)) {
                return data;
            }
        } catch (e) {}
        return null;
    }

    function finishLocal(code: int, normal: bool, output: string, error: string): void {
        const request = root.localRequest;
        const data = normal && code === 0 ? root.decodeLocal(request, output) : null;
        if (request === "local-status") {
            root.localStatus = data;
            if (!data) root.localStatusError = root.errorText(Translation.tr("Could not read offline update status."), error);
        } else if (request === "local-plan") {
            root.localPlan = data;
            if (!data) root.localError = root.errorText(Translation.tr("Could not verify the update bundle."), error);
        } else if (request === "local-pack") {
            if (data) root.packResult = Translation.tr("Update bundle saved to %1.").arg(data.path);
            else root.packError = root.errorText(Translation.tr("Could not create the update bundle."), error);
        }
        root.localRequest = "";
        if (root.localRefreshPending) Qt.callLater(root.runLocalStatus);
    }

    function finishLocalTransaction(code: int, normal: bool, error: string): void {
        const installing = root.operation === "local-install";
        const rollingBack = root.operation === "rollback";
        const cancelled = normal && code === 126;
        if (normal && code === 0) {
            const operations = installing ? root.localPlan?.operations : rollingBack ? root.localStatus?.rollback?.operations : [];
            if (installing && root.localPlan?.notes) root.installedNotes = root.localPlan.notes;
            root.appsApplied = root.appsApplied || Boolean(operations?.some(entry => root.isNativeApp(entry.id)));
            const daemon = root.progress?.shellDaemonPending === true;
            const pilot = root.progress?.pilotPending === true;
            if (pilot) root.appliedVersion = "";
            root.shellDaemonApplied = root.shellDaemonApplied || daemon;
            root.restartPending = root.restartPending || daemon || pilot;
            root.localResult = rollingBack ? Translation.tr("The rollback completed.")
                : installing ? Translation.tr("The local package transaction completed.")
                    : Translation.tr("The interrupted package transaction was recovered.");
            if (error) root.localResult += "\n" + error;
            if (root.recoveryRequired) root.setRelease(null);
        } else {
            root.localError = cancelled ? Translation.tr("Package authorization was cancelled.")
                : root.errorText(rollingBack ? Translation.tr("Could not roll back the package transaction.")
                    : installing ? Translation.tr("Could not install the selected packages.")
                        : Translation.tr("Could not recover the package transaction."), error);
        }
        if (!cancelled) {
            root.localPlan = null;
            root.localPath = "";
            root.planReviewed = false;
            root.officialNeedsCheck = true;
        }
        root.operation = "";
        root.refreshLocalStatus();
        if (root.automaticCheckDeferred) root.schedule();
        root.maybeNotify();
    }

    function beginTransaction(kind: string, args: var): void {
        if (["local-install", "rollback", "local-recover"].includes(kind)) {
            root.localError = "";
            root.localResult = "";
        } else {
            if (root.localPlan) root.clearLocalReview();
            periodic.stop();
            root.transactionError = "";
            root.transactionResult = "";
        }
        root.progress = null;
        root.operation = kind;
        transactionWorker.exec(["/usr/bin/pkexec", root.helper].concat(args));
    }

    function finishTransaction(code: int, normal: bool, error: string): void {
        if (root.localTransaction) {
            root.finishLocalTransaction(code, normal, error);
            return;
        }
        const recovering = root.operation === "recover";
        if (normal && code === 0) {
            root.installedNotes = root.release.notes || root.installedNotes;
            root.appsApplied = root.appsApplied || Boolean(root.release.apps?.length);
            root.shellDaemonApplied = root.shellDaemonApplied || root.release.shellDaemonPending === true;
            if (root.release.pilotPending === true) {
                const pilot = root.packageOperations.find(entry => entry.name === "ryoku-style-x-pilot");
                root.appliedVersion = pilot?.to ?? root.release.installed;
            }
            if (root.release.pilotPending === true || root.release.shellDaemonPending === true) root.restartPending = true;
            root.transactionResult = recovering
                ? Translation.tr("The interrupted package transaction was recovered.")
                : Translation.tr("The package transaction completed.");
            if (error) root.transactionResult += "\n" + error;
            if (recovering) root.setRelease(null);
        } else {
            root.transactionError = normal && code === 126
                ? Translation.tr("Package authorization was cancelled.")
                : root.errorText(recovering ? Translation.tr("Could not recover the package transaction.")
                    : Translation.tr("Could not install the selected packages."), error);
        }
        root.planReviewed = false;
        root.beginRecheck();
        if (root.localStatus || root.localStatusError) root.refreshLocalStatus();
    }

    function errorText(message: string, error: string): string {
        return message + (error ? "\n" + error : "");
    }

    function beginRecheck(): void {
        root.operation = "recheck";
        Qt.callLater(() => {
            // Leave the old process' exit handlers before reusing the query worker.
            root.operation = "";
            root.beginCheck(false);
        });
    }

    function decode(text: string): var {
        try {
            const data = JSON.parse(text);
            if (data?.state === "unsupported") return data;
            if (data?.schema === 2) {
                if (!["available", "current", "recovery"].includes(data.state) || typeof data.installed !== "string"
                    || !Array.isArray(data.operations) || !data.operations.every(entry => typeof entry?.id === "string")
                    || !Array.isArray(data.configuration)
                    || !data.configuration.every(entry => typeof entry?.id === "string"
                        && Array.isArray(entry.choices) && entry.choices.every(choice => typeof choice === "string")))
                    return null;
                if (data.state === "recovery") return data;
                if (data.state === "current" && !data.configurationAvailable) return data;
                const digest = /^[a-f0-9]{64}$/;
                if (typeof data.version !== "string" || !/^\d+(?:\.\d+)*(?:-\d+)?$/.test(data.version)
                    || data.tag !== "code-zero-" + data.version || !digest.test(data.digest)
                    || (data.state === "available" && (!digest.test(data.planDigest) || typeof data.notes !== "string"))
                    || (data.configurationAvailable && !digest.test(data.configDigest))) return null;
                return data;
            }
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
            const checked = normal && code === 0 ? root.decode(output) : null;
            if (checked) {
                if (checked.state !== "unsupported") root.lastVerifiedAt = root.lastCheckedAt;
                root.officialNeedsCheck = false;
                root.setRelease(checked);
                root.planError = "";
            } else {
                // A failed check cannot authorize the old plan or report a new journal state.
                if (!root.v2) root.setRelease(null);
                root.planReviewed = false;
                root.checkError = root.errorText(Translation.tr("Could not check for Style-X updates."), error);
            }
        } else if (root.operation === "plan") {
            const planned = normal && code === 0 ? root.decode(output) : null;
            if (planned?.schema === 2 && planned.tag === root.release.tag && planned.digest === root.release.digest) {
                root.setRelease(planned);
            } else {
                root.planError = root.errorText(Translation.tr("Could not refresh the plan. Check for updates before installing."), error);
            }
        } else if (root.operation === "config") {
            let applied = null;
            try {
                const data = JSON.parse(output);
                if (data && ["applied", "skipped", "backups"].every(key => Array.isArray(data[key])))
                    applied = data;
            } catch (e) {}
            if (applied) root.configurationResult = applied;
            if (!normal || code !== 0 || !applied)
                root.configError = root.errorText(Translation.tr("Could not apply configuration choices."), error);
            root.beginRecheck();
            return;
        } else if (root.operation === "install") {
            if (normal && code === 0) {
                root.shellDaemonApplied = root.release.shellDaemonPending === true;
                root.componentsApplied = Boolean(root.release.components?.length);
                root.appsApplied = Boolean(root.release.apps?.length);
                if (root.release.pilotPending !== false)
                    root.appliedVersion = root.release.version;
                else if (!root.componentsApplied)
                    root.appsApplied = true;
                root.setRelease(null);
            } else if (normal && code === 126) {
                root.installError = Translation.tr("Update authorization was cancelled.");
            } else {
                root.installError = Translation.tr("Could not install the Style-X update.") + (error ? "\n" + error : "");
            }
        }
        root.operation = "";
        root.maybeNotify();
        root.schedule();
        if (root.localRefreshPending) Qt.callLater(root.runLocalStatus);
    }

    function openSettings(): void {
        IrisRyokuSettingsState.open("updates");
    }

    function restartShell(): void {
        if ((!root.appliedVersion && !root.restartPending) || root.busy) return;
        // Both commands must outlive this surface. A replaced daemon binary
        // needs systemd to start it; the old binary can only reload its child.
        Quickshell.execDetached(root.shellDaemonApplied
            ? ["systemctl", "--user", "--no-block", "restart", "ryoku-shell.service"]
            : ["ryoku-shell", "reload"]);
    }

    function maybeNotify(): void {
        if (!root.notifyEnabled || root.busy || root.officialNeedsCheck || !root.updateAvailable || root.release.tag === root.lastNotifiedTag) return;
        if (!noticeDelay.running) noticeDelay.start();
    }

    function notify(): void {
        if (!root.notifyEnabled || root.busy || root.officialNeedsCheck || !root.updateAvailable || root.release.tag === root.lastNotifiedTag) return;
        // Keep the full notes as plain text in Prism. Banners only need a short excerpt.
        const notes = root.release.notes.trim().replace(/</g, "‹").replace(/>/g, "›").replace(/&/g, "＆");
        const chars = Array.from(notes);
        const excerpt = chars.length > 320 ? chars.slice(0, 320).join("") + "…" : notes;
        const title = root.v2 ? Translation.tr("Code-Zero %1 is available").arg(root.release.version)
            : root.release.pilotPending === false && (root.release.apps?.length || root.release.components?.length)
                ? root.extraUpdatesText()
                : Translation.tr("Style-X %1 is available").arg(root.release.version);
        const action = Translation.tr("Open Prism Updates");
        root.lastNotifiedTag = root.release.tag;
        notifier.exec(["notify-send", "--app-name=Code-Zero", "--icon=system-software-update",
            "--action=default=" + action, "--action=code-zero-updates=" + action, "--", title, excerpt]);
    }

    Timer {
        id: periodic
        onTriggered: {
            if (root.localTransaction) root.automaticCheckDeferred = true;
            else root.beginCheck(false);
        }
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
        onRunningChanged: if (!running && ["check", "plan", "config", "install"].includes(root.operation)) {
            const finished = root.operation;
            Qt.callLater(() => {
                if (!worker.running && root.operation === finished) root.finish(-1, false, "", "");
            });
        }
    }

    Process {
        id: localWorker
        stdout: StdioCollector { id: localOutput }
        stderr: StdioCollector { id: localFailure }
        onExited: (code, status) => root.finishLocal(code, status === 0, localOutput.text, localFailure.text.trim())
        onRunningChanged: if (!running && root.localRequest) {
            const finished = root.localRequest;
            Qt.callLater(() => {
                if (!localWorker.running && root.localRequest === finished) root.finishLocal(-1, false, "", "");
            });
        }
    }

    Process {
        id: transactionWorker
        stdout: SplitParser { onRead: line => root.readProgress(line) }
        stderr: StdioCollector { id: transactionFailure }
        onExited: (code, status) => root.finishTransaction(code, status === 0, transactionFailure.text.trim())
        onRunningChanged: if (!running && (root.localTransaction || ["transaction", "recover"].includes(root.operation))) {
            const finished = root.operation;
            Qt.callLater(() => {
                if (!transactionWorker.running && root.operation === finished) root.finishTransaction(-1, false, "");
            });
        }
    }

    Process {
        id: notifier
        stdout: StdioCollector { id: action }
        onExited: (code, status) => {
            if (status === 0 && code === 0 && ["default", "code-zero-updates"].includes(action.text.trim())) root.openSettings();
        }
    }
}
