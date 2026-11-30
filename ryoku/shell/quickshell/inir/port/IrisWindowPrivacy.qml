pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core
import Ryoku.Ui.Singletons as RyokuUi

Column {
    id: root

    property var spec: null
    readonly property bool supported: IrisWm.ready && IrisWm.caps.windowPrivacy === true
    readonly property bool editable: root.supported && root.canEdit && root.initialized && !root.busy && !(root.spec?.locked?.() ?? false)
    property bool initialized: false
    property bool busy: false
    property bool canEdit: false
    property bool managedReadable: true
    property bool discoveryReadable: false
    property bool windowsAvailable: false
    property string error: ""
    property var rules: []
    property var windows: []
    property string picker: ""
    property var chosenApp: null
    readonly property var installed: root.picker !== "apps" ? [] : Array.from(DesktopEntries.applications.values)
        .filter(entry => !entry.noDisplay && entry.id && !entry.runInTerminal)
        .map(entry => ({
            desktopId: entry.id.endsWith(".desktop") ? entry.id : entry.id + ".desktop",
            appId: entry.startupClass || entry.id.replace(/\.desktop$/, ""),
            name: entry.name || entry.id,
            icon: entry.icon || "",
            iconSource: AppSearch.resolveIcon(entry.icon, "application-x-executable")
        })).sort((a, b) => a.name.localeCompare(b.name))

    visible: root.supported
    spacing: PrismTheme.dp(9)

    onSupportedChanged: if (root.supported) root.request(["list"])
    Component.onCompleted: if (root.supported) root.request(["list"])

    function request(args: var): void {
        if (!root.supported || root.busy)
            return;
        root.busy = true;
        root.error = "";
        RyokuUi.Wm.windowPrivacy(args, (ok, error, result) => {
            root.busy = false;
            if (!ok) {
                root.error = Translation.tr("Could not update window privacy: %1").arg(Translation.tr(error));
                return;
            }
            try {
                const state = JSON.parse(result);
                if (!Array.isArray(state.rules) || !Array.isArray(state.windows))
                    throw new Error();
                root.rules = state.rules;
                root.windows = state.windows;
                root.canEdit = state.canEdit === true;
                root.managedReadable = state.managedReadable === true;
                root.discoveryReadable = state.discoveryReadable === true;
                root.windowsAvailable = state.windowsAvailable === true;
                root.initialized = true;
                if (args[0] === "add-app" || args[0] === "add-window")
                    root.dismissPicker();
            } catch (_) {
                root.error = Translation.tr("The window manager returned an invalid privacy response.");
            }
        });
    }

    function dismissPicker(): void {
        root.picker = "";
        root.chosenApp = null;
    }

    function duplicate(appId: string, initialTitle: string, window: bool): string {
        if (root.rules.some(rule => rule.source === "managed" && rule.appId === appId
            && ((rule.target === "window") === window && (rule.initialTitle ?? "") === initialTitle
                || window && rule.target === "app" && rule.policy === "exclude")))
            return "managed";
        if (root.rules.some(rule => rule.source === "external" && rule.policy === "exclude"
            && rule.appId === appId && (rule.target === "app"
                || window && rule.target === "window" && (rule.initialTitle ?? "") === initialTitle)))
            return "external";
        return "";
    }

    function observedStatus(counts: var): string {
        if (!counts)
            return Translation.tr("Effective status not verified");
        if (!counts.excluded && !counts.notExcluded && !counts.unknown)
            return Translation.tr("No matching open windows");
        return Translation.tr("Open matches: %1 excluded, %2 not excluded, %3 unknown")
            .arg(counts.excluded).arg(counts.notExcluded).arg(counts.unknown);
    }

    function windowStatus(effective: string): string {
        if (effective === "excluded")
            return Translation.tr("Excluded from capture now");
        if (effective === "notExcluded")
            return Translation.tr("Not excluded from capture now");
        return Translation.tr("Effective status not verified");
    }

    function policyLabel(rule: var): string {
        if (rule.source === "managed")
            return rule.policy === "exclude" ? Translation.tr("Managed by Style X · Enabled") : Translation.tr("Managed by Style X · Disabled");
        if (rule.policy === "exclude")
            return Translation.tr("External · Declares exclusion");
        if (rule.policy === "allow")
            return Translation.tr("External · Declares no exclusion");
        if (rule.policy === "disabled")
            return Translation.tr("External · Declared disabled");
        return Translation.tr("External · Declaration not verified");
    }

    function targetLabel(rule: var): string {
        switch (rule.target) {
        case "app": return Translation.tr("All windows of this app");
        case "window": return Translation.tr("Selected window");
        case "currentApp": return Translation.tr("Matches the app's current window class");
        default: return Translation.tr("Custom window matcher");
        }
    }

    function canEnable(rule: var): bool {
        // A disabled exact rule can be enabled unless another full exclusion
        // already owns the same scope. Effective Open Windows state is separate.
        return !root.rules.some(other => other.appId === rule.appId
            && (other.source === "managed" && other.policy === "exclude" && other.target === "app" && rule.target === "window"
                || other.source === "external" && other.policy === "exclude"
                    && (other.target === "app" || other.target === "window" && rule.target === "window"
                        && (other.initialTitle ?? "") === (rule.initialTitle ?? ""))));
    }

    function desktopEntry(appId: string, desktopId: string): var {
        return (desktopId ? (DesktopEntries.byId(desktopId.replace(/\.desktop$/, "")) ?? DesktopEntries.byId(desktopId)) : null)
            ?? (appId ? DesktopEntries.heuristicLookup(appId) : null);
    }

    function iconSource(entry: var): string {
        return AppSearch.resolveIcon(entry?.icon ?? "", "application-x-executable");
    }

    PrismText {
        width: root.width
        wrapMode: Text.Wrap
        color: PrismTheme.ink2
        text: Translation.tr("Exclude matching windows from captures handled by the compositor. They stay visible to you. Captures may show what is underneath them.")
    }

    PrismText {
        width: root.width
        visible: root.busy || !!root.error || (root.initialized && root.rules.length === 0)
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: PrismTheme.ink2
        text: root.busy ? Translation.tr("Updating window privacy…")
            : root.error || Translation.tr("No window privacy rules.")
    }

    PrismText {
        width: root.width
        visible: root.initialized
        wrapMode: Text.Wrap
        color: PrismTheme.ink2
        text: root.discoveryReadable
            ? Translation.tr("External rules are read-only declarations found in configuration files. Computed rules and some matchers cannot be listed or verified. Open-window status is read from the compositor and may differ from the rules.")
            : Translation.tr("External configuration could not be read. Open-window status is read from the compositor.")
    }

    PrismText {
        width: root.width
        visible: root.initialized && !root.canEdit
        wrapMode: Text.Wrap
        color: PrismTheme.ink2
        text: root.managedReadable
            ? Translation.tr("Managed editing is unavailable in this session.")
            : Translation.tr("The managed rule file could not be read safely. No rules will be changed.")
    }

    PrismPill {
        visible: root.initialized || !!root.error
        glyph: "refresh"
        tone: "quiet"
        text: root.initialized ? Translation.tr("Refresh protection status") : Translation.tr("Retry")
        enabled_: !root.busy
        onClicked: root.request(["list"])
    }

    Repeater {
        model: root.rules
        delegate: RowLayout {
            id: ruleRow
            required property var modelData
            readonly property bool enabledRule: modelData.policy === "exclude"
            readonly property var entry: root.desktopEntry(modelData.appId ?? "", modelData.desktopId ?? "")

            width: root.width
            spacing: PrismTheme.dp(8)

            Image {
                source: root.iconSource(ruleRow.entry)
                Layout.preferredWidth: PrismTheme.dp(28)
                Layout.preferredHeight: PrismTheme.dp(28)
                sourceSize.width: PrismTheme.dp(32)
                sourceSize.height: PrismTheme.dp(32)
                fillMode: Image.PreserveAspectFit
            }
            Column {
                Layout.fillWidth: true
                PrismText {
                    width: parent.width
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.weight: Font.DemiBold
                    text: ruleRow.modelData.initialTitle || ruleRow.entry?.name
                        || (ruleRow.modelData.target === "window" ? Translation.tr("Untitled window")
                            : (ruleRow.modelData.appId || ruleRow.modelData.name || Translation.tr("External window rule")))
                }
                PrismText {
                    width: parent.width
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: PrismTheme.ink2
                    text: root.targetLabel(ruleRow.modelData)
                }
                PrismText {
                    width: parent.width
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: PrismTheme.ink2
                    text: root.policyLabel(ruleRow.modelData) + (ruleRow.modelData.location ? " · " + ruleRow.modelData.location : "")
                }
                PrismText {
                    width: parent.width
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: PrismTheme.ink2
                    text: root.observedStatus(ruleRow.modelData.observed)
                }
            }
            PrismPill {
                visible: ruleRow.modelData.source === "managed"
                tone: "quiet"
                text: ruleRow.enabledRule ? Translation.tr("Disable") : Translation.tr("Enable")
                enabled_: root.editable && (ruleRow.enabledRule || root.canEnable(ruleRow.modelData))
                onClicked: root.request([ruleRow.enabledRule ? "disable" : "enable", ruleRow.modelData.id])
            }
            PrismPill {
                visible: ruleRow.modelData.source === "managed"
                tone: "quiet"
                glyph: "delete"
                text: Translation.tr("Remove")
                enabled_: root.editable
                onClicked: root.request(["remove", ruleRow.modelData.id])
            }
        }
    }

    Flow {
        width: root.width
        visible: root.picker === "" && root.chosenApp === null && root.initialized
        spacing: PrismTheme.dp(6)
        PrismPill {
            glyph: "apps"
            text: Translation.tr("Add installed app")
            enabled_: root.editable
            onClicked: root.picker = "apps"
        }
        PrismPill {
            glyph: "select_window"
            text: root.canEdit ? Translation.tr("Add open window") : Translation.tr("View open windows")
            enabled_: root.initialized && !root.busy
            onClicked: {
                root.picker = "windows";
                root.request(["windows"]);
            }
        }
    }

    Loader {
        id: appPicker
        width: root.width
        height: active ? PrismTheme.dp(290) : 0
        visible: active
        active: root.picker === "apps"
        onLoaded: Qt.callLater(() => appPicker.item?.open())
        sourceComponent: IrisAppPicker {
            desktopMode: true
            showDesktopId: false
            title: Translation.tr("Choose an installed app")
            filterPlaceholder: Translation.tr("Filter apps…")
            motionEnabled: PrismTheme.motion
            apps: root.installed
            onPicked: desktopId => {
                root.chosenApp = root.installed.find(app => app.desktopId === desktopId) ?? null;
                root.picker = "";
            }
            onDismissed: root.picker = ""
        }
    }

    PrismText {
        visible: root.chosenApp !== null
        width: root.width
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        text: root.chosenApp?.name ?? ""
    }
    PrismText {
        visible: root.chosenApp !== null
        width: root.width
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: PrismTheme.ink2
        text: !root.chosenApp ? "" : root.duplicate(root.chosenApp.appId, "", false) === "external"
            ? Translation.tr("An external rule already declares this exact exclusion.")
            : root.duplicate(root.chosenApp.appId, "", false) === "managed"
                ? Translation.tr("This app already has a managed rule.")
                : Translation.tr("Add a rule for every window of this app.")
    }
    PrismPill {
        visible: root.chosenApp !== null
        text: Translation.tr("Add rule")
        glyph: "add"
        enabled_: root.editable && !!root.chosenApp && !root.duplicate(root.chosenApp.appId, "", false)
        onClicked: root.request(["add-app", root.chosenApp.appId, root.chosenApp.desktopId])
    }

    Column {
        width: root.width
        visible: root.picker === "windows"
        spacing: PrismTheme.dp(5)
        PrismText {
            width: parent.width
            visible: root.canEdit
            wrapMode: Text.Wrap
            color: PrismTheme.ink2
            text: Translation.tr("A window rule also covers future windows from the same app that open with the same title.")
        }
        PrismPill {
            glyph: "refresh"
            tone: "quiet"
            text: Translation.tr("Refresh windows")
            enabled_: !root.busy
            onClicked: root.request(["windows"])
        }
        PrismText {
            width: parent.width
            visible: !root.busy && !root.error && root.windows.length === 0
            wrapMode: Text.Wrap
            color: PrismTheme.ink2
            text: root.windowsAvailable ? Translation.tr("No open windows are available.") : Translation.tr("Open-window status could not be read.")
        }
        ListView {
            width: parent.width
            height: Math.min(count, 5) * PrismTheme.dp(62)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.windows
            delegate: RowLayout {
                id: windowRow
                required property var modelData
                readonly property var entry: root.desktopEntry(modelData.appId, "")
                readonly property string duplicate: root.duplicate(modelData.appId, modelData.initialTitle, true)
                width: ListView.view.width
                height: PrismTheme.dp(62)
                spacing: PrismTheme.dp(8)

                Image {
                    source: root.iconSource(windowRow.entry)
                    Layout.preferredWidth: PrismTheme.dp(28)
                    Layout.preferredHeight: PrismTheme.dp(28)
                    sourceSize.width: PrismTheme.dp(32)
                    sourceSize.height: PrismTheme.dp(32)
                    fillMode: Image.PreserveAspectFit
                }
                Column {
                    Layout.fillWidth: true
                    PrismText {
                        width: parent.width
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.weight: Font.DemiBold
                        text: windowRow.modelData.title || windowRow.modelData.initialTitle || Translation.tr("Untitled window")
                    }
                    PrismText {
                        width: parent.width
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: PrismTheme.ink2
                        visible: !!windowRow.entry?.name
                        text: windowRow.entry?.name ?? ""
                    }
                    PrismText {
                        width: parent.width
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: PrismTheme.ink2
                        text: root.windowStatus(windowRow.modelData.effective)
                    }
                }
                PrismPill {
                    visible: root.canEdit
                    glyph: windowRow.duplicate ? "check" : "add"
                    tone: "quiet"
                    text: windowRow.duplicate === "external" ? Translation.tr("External rule")
                        : windowRow.duplicate === "managed" ? Translation.tr("Managed rule") : Translation.tr("Add rule")
                    enabled_: root.editable && !!windowRow.modelData.appId && !windowRow.duplicate
                    onClicked: root.request(["add-window", windowRow.modelData.id])
                }
            }
        }
    }

    PrismPill {
        visible: root.picker !== "" || root.chosenApp !== null
        tone: "quiet"
        text: Translation.tr("Cancel")
        enabled_: !root.busy
        onClicked: root.dismissPicker()
    }
}
