pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Singleton {
    id: root

    readonly property var page: ({ id: "rashin", cluster: 3, title: "Rashin", icon: "smart_toy" })
    property var installed: null
    property var service: null
    property var manifest: null
    property string readError: ""
    property string job: ""
    property string actionKey: ""
    property string actionError: ""
    property var setupProgress: null
    property string setupError: ""
    readonly property bool busy: root.job !== ""
    readonly property var hermes: root.service?.hermes ?? null
    readonly property var agents: root.manifest?.agents ?? []
    readonly property var backends: root.manifest?.chatBackends ?? []
    readonly property bool canManage: root.installed === true && !root.busy && !setup.running

    function refresh(): void {
        if (root.busy) return;
        root.readError = "";
        root.probe("package", ["ryoku-hub", "rashin", "status"]);
    }

    function probe(step: string, argv: var): void {
        root.job = step;
        // Launch through sh so a missing optional binary has an exit status.
        worker.exec(["sh", "-c", 'exec "$@"', "sh"].concat(argv));
    }

    function dispatch(key: string, argv: var): void {
        root.actionKey = key;
        root.actionError = "";
        root.probe("action", argv);
    }

    function setEnabled(on: bool): void {
        if (root.busy || setup.running || root.installed === null || (root.installed && !root.service)) return;
        // The Hub command owns package changes and the polkit prompt.
        root.dispatch("enabled", ["ryoku-hub", "rashin", on ? "on" : "off"]);
    }

    function wire(id: string): void {
        if (!root.canManage || !root.agents.some(agent => agent.present && (!id || agent.id === id))) return;
        root.dispatch(id ? "wire." + id : "wire", ["ryoku-rashin", "wire"].concat(id ? [id] : []));
    }

    function chooseBackend(id: string): void {
        if (!root.canManage || !root.backends.some(backend => backend.id === id && backend.available && !backend.active)) return;
        root.dispatch("chat", ["ryoku-rashin", "agent", "use", id]);
    }

    function copySnippet(): void {
        if (!root.canManage || !root.manifest) return;
        root.dispatch("snippet", ["sh", "-c", 'snippet=$(ryoku-rashin paths --snippet) || exit; printf "%s" "$snippet" | wl-copy']);
    }

    function runSetup(): void {
        if (!root.canManage) return;
        root.setupError = "";
        root.setupProgress = null;
        // The backend requires a real terminal for the installer and onboarding.
        setup.exec(["sh", "-c", "exec kitty --class ryoku-rashin-setup -e ryoku-rashin setup"]);
    }

    function actionNote(key: string): string {
        if (root.actionKey !== key) return "";
        return root.job === "action" ? Translation.tr("Working…") : root.actionError;
    }

    function serviceState(): string {
        if (root.installed === null) return root.busy ? Translation.tr("Checking…") : Translation.tr("Unknown");
        if (!root.installed) return Translation.tr("Not installed");
        if (!root.service) return Translation.tr("Unknown");
        if (root.service.running) return Translation.tr("Running · 127.0.0.1:%1").arg(root.service.port);
        return root.service.enabled ? Translation.tr("Enabled · not running") : Translation.tr("Off");
    }

    function setupNote(): string {
        const progress = root.setupProgress;
        if (root.setupError) return root.setupError;
        if (progress?.phase) {
            const phase = progress.ok === false ? Translation.tr("Setup reported a problem") : progress.phase;
            return progress.detail ? phase + ": " + progress.detail : phase;
        }
        return setup.running ? Translation.tr("Setup is running in the terminal…") : "";
    }

    function row(group: string, key: string, label: string, kind: string, options: var): var {
        return Object.assign({ section: root.page.id, group, path: "ryoku.rashin." + key, label, kind }, options);
    }

    readonly property var serviceRows: [
        root.row("Service", "enabled", "Enable Rashin", "switch", {
            description: "Install and start Rashin with the desktop. Turning it off stops and removes it. Package changes require authorization.",
            state: () => root.installed === true && root.service?.enabled === true,
            set: value => root.setEnabled(value),
            locked: () => root.busy || setup.running || root.installed === null || (root.installed && !root.service),
            note: () => root.actionNote("enabled")
        }),
        root.row("Service", "status", "Rashin status", "action", {
            button: "Refresh", run: () => root.refresh(), locked: () => root.busy,
            note: () => [root.serviceState(), root.readError].filter(Boolean).join(" · ")
        }),
        root.row("Service", "prowl", "Prowl gateway", "info", {
            showIf: () => !!root.service?.prowl,
            state: () => {
                const p = root.service?.prowl;
                if (!p) return "";
                if (!p.installed) return Translation.tr("Not installed");
                return p.running ? [Translation.tr("Running"), p.url].filter(Boolean).join(" · ") : Translation.tr("Offline");
            },
            note: () => root.service?.prowl?.error ?? ""
        }),
        root.row("Service", "vault", "Local vault", "info", {
            showIf: () => !!root.service?.vault,
            state: () => root.service?.vault?.exists ? Translation.tr("%1 files").arg(root.service.vault.files) : Translation.tr("Not indexed"),
            note: () => root.service?.vault?.path ?? ""
        }),
        root.row("Hermes", "hermes", "Hermes agent", "info", {
            showIf: () => !!root.hermes,
            state: () => !root.hermes?.installed ? Translation.tr("Not installed")
                : root.hermes.configured ? Translation.tr("Configured") : Translation.tr("Not configured"),
            note: () => [root.hermes?.version, root.hermes?.provider, root.hermes?.model].filter(Boolean).join(" · ")
        }),
        root.row("Hermes", "setup", "Hermes setup", "action", {
            description: "Run interactive setup to install Hermes if needed and connect it to the vault.",
            button: "Run setup", run: () => root.runSetup(), locked: () => !root.canManage,
            note: () => root.installed ? root.setupNote() : ""
        }),
        root.row("Agents", "wire", "Wire all installed agents", "action", {
            description: "Connect detected agents to the vault and add the desktop and Prowl skills without changing their selected model.",
            button: "Wire all", run: () => root.wire(""),
            locked: () => !root.canManage || !root.agents.some(agent => agent.present),
            note: () => root.actionNote("wire")
        })
    ]

    readonly property var agentRows: root.agents.map(agent => {
        const key = "wire." + agent.id;
        const state = !agent.present ? Translation.tr("Not installed") : agent.wired
            ? Translation.tr("Wired to the vault") : Translation.tr("Not wired yet");
        if (!agent.present) return root.row("Agents", key, agent.name || agent.id, "info", { state: () => state });
        return root.row("Agents", key, agent.name || agent.id, "action", {
            button: agent.wired ? "Re-wire" : "Wire", run: () => root.wire(agent.id),
            locked: () => !root.canManage, note: () => root.actionNote(key) || state
        });
    })

    readonly property var connectionRows: [
        root.row("Chat backend", "chat", "Chat agent", "choice", {
            description: "Choose which available agent answers in the desktop chat. Some agents require an ACP adapter.",
            showIf: () => root.backends.length > 0,
            choices: root.backends.filter(backend => backend.available || backend.active).map(backend => ({
                value: backend.id, label: (backend.name || backend.id) + (!backend.available ? " · " + Translation.tr("Unavailable") : "")
            })),
            state: () => root.backends.find(backend => backend.active)?.id ?? "",
            set: id => root.chooseBackend(id), locked: () => !root.canManage || !root.backends.some(backend => backend.available),
            note: () => root.actionNote("chat") || (!root.backends.some(backend => backend.available) ? Translation.tr("No chat adapters available") : "")
        }),
        root.row("Resources", "snippet", "Agent instructions", "action", {
            description: "Copy the paths and instructions for an agent that Rashin does not wire directly.",
            button: "Copy", run: () => root.copySnippet(), locked: () => !root.canManage || !root.manifest,
            note: () => root.actionNote("snippet")
        })
    ]

    readonly property var resourceRows: !root.manifest ? [] : [root.manifest.skill, root.manifest.wiki, root.manifest.prowl]
        .concat(root.manifest.vault ?? []).filter(resource => resource && resource.path).map((resource, i) =>
            root.row("Resources", "path." + i, resource.label, "info", {
                description: resource.desc, state: () => resource.path,
                note: () => resource.exists ? resource.owner : Translation.tr("Not created yet")
            }))

    readonly property var rows: root.serviceRows.concat(root.agentRows, root.connectionRows, root.resourceRows)

    Process {
        id: worker
        stdout: StdioCollector { id: result }
        stderr: StdioCollector { id: failure }
        onExited: code => {
            const step = root.job;
            if (step === "action") {
                if (code !== 0) root.actionError = failure.text.trim().split("\n").pop() || Translation.tr("Rashin could not complete the action.");
                root.job = "";
                root.refresh();
                return;
            }

            let data = null;
            if (code === 0) {
                try { data = JSON.parse(result.text); } catch (e) {}
            }
            switch (step) {
            case "package":
                root.installed = typeof data?.installed === "boolean" ? data.installed : null;
                if (root.installed) {
                    root.probe("status", ["ryoku-rashin", "status", "--json"]);
                    return;
                }
                root.service = null;
                root.manifest = null;
                if (root.installed === null) root.readError = Translation.tr("Could not read Rashin installation status.");
                break;
            case "status":
                root.service = typeof data?.enabled === "boolean" ? data : null;
                if (!root.service) root.readError = Translation.tr("Could not read the Rashin service status.");
                root.probe("manifest", ["ryoku-rashin", "paths", "--json"]);
                return;
            case "manifest":
                root.manifest = data;
                if (!data && !root.readError) root.readError = Translation.tr("Could not read the Rashin agent manifest.");
                break;
            }
            root.job = "";
        }
    }

    Process {
        id: setup
        stderr: StdioCollector { id: setupFailure }
        onExited: code => {
            if (code !== 0 && root.setupProgress?.ok !== false)
                root.setupError = setupFailure.text.trim().split("\n").pop() || Translation.tr("Hermes setup did not complete.");
            root.refresh();
        }
    }

    FileView {
        id: setupFile
        path: root.installed ? (Quickshell.env("XDG_RUNTIME_DIR") || Quickshell.env("TMPDIR") || "/tmp") + "/ryoku-rashin/setup.json" : ""
        watchChanges: true
        printErrors: false
        onLoaded: {
            try { root.setupProgress = JSON.parse(setupFile.text()); } catch (e) { root.setupProgress = null; }
            if (root.setupProgress?.phase === "done" || root.setupProgress?.phase === "error") root.refresh();
        }
        onLoadFailed: root.setupProgress = null
        onFileChanged: setupFile.reload()
    }
}
