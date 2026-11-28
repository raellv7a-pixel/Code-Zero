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
    readonly property bool editable: root.supported && root.initialized && !root.busy && !(root.spec?.locked?.() ?? false)
    property bool initialized: false
    property bool busy: false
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
                root.error = Translation.tr("Could not update window privacy: %1").arg(error);
                return;
            }
            try {
                const rows = JSON.parse(result);
                if (!Array.isArray(rows))
                    throw new Error();
                if (args[0] === "windows") {
                    root.windows = rows;
                } else {
                    root.rules = rows;
                    root.initialized = true;
                    if (args[0] === "add-app" || args[0] === "add-window")
                        root.dismissPicker();
                }
            } catch (_) {
                root.error = Translation.tr("The window manager returned an invalid privacy response.");
            }
        });
    }

    function dismissPicker(): void {
        root.picker = "";
        root.chosenApp = null;
    }

    function sameTarget(appId: string, initialTitle: string, window: bool): bool {
        return root.rules.some(rule => rule.appId === appId && (rule.window === true) === window
            && (rule.initialTitle ?? "") === initialTitle);
    }

    function desktopEntry(appId: string, desktopId: string): var {
        return (desktopId ? (DesktopEntries.byId(desktopId.replace(/\.desktop$/, "")) ?? DesktopEntries.byId(desktopId)) : null)
            ?? DesktopEntries.heuristicLookup(appId);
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

    PrismPill {
        visible: !root.initialized && !!root.error
        glyph: "refresh"
        tone: "quiet"
        text: Translation.tr("Retry")
        enabled_: !root.busy
        onClicked: root.request(["list"])
    }

    Repeater {
        model: root.rules
        delegate: RowLayout {
            id: ruleRow
            required property var modelData
            readonly property var entry: root.desktopEntry(modelData.appId, modelData.desktopId ?? "")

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
                        || (ruleRow.modelData.window ? Translation.tr("Untitled window") : ruleRow.modelData.appId)
                }
                PrismText {
                    width: parent.width
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: PrismTheme.ink2
                    text: ruleRow.modelData.window
                        ? (ruleRow.modelData.initialTitle && ruleRow.entry?.name ? ruleRow.entry.name : Translation.tr("Selected window"))
                        : Translation.tr("All windows of this app")
                }
            }
            PrismPill {
                tone: "quiet"
                text: ruleRow.modelData.enabled ? Translation.tr("Disable") : Translation.tr("Enable")
                enabled_: root.editable
                onClicked: root.request([ruleRow.modelData.enabled ? "disable" : "enable", ruleRow.modelData.id])
            }
            PrismPill {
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
        visible: root.picker === "" && root.chosenApp === null
        spacing: PrismTheme.dp(6)
        PrismPill {
            glyph: "apps"
            text: Translation.tr("Add installed app")
            enabled_: root.editable
            onClicked: root.picker = "apps"
        }
        PrismPill {
            glyph: "select_window"
            text: Translation.tr("Add open window")
            enabled_: root.editable
            onClicked: {
                root.picker = "windows";
                root.windows = [];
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
        text: root.chosenApp && root.sameTarget(root.chosenApp.appId, "", false)
            ? Translation.tr("A rule already covers this app.")
            : Translation.tr("Add a rule for every window of this app.")
    }
    PrismPill {
        visible: root.chosenApp !== null
        text: Translation.tr("Add rule")
        glyph: "add"
        enabled_: root.editable && !!root.chosenApp && !root.sameTarget(root.chosenApp.appId, "", false)
        onClicked: root.request(["add-app", root.chosenApp.appId, root.chosenApp.desktopId])
    }

    Column {
        width: root.width
        visible: root.picker === "windows"
        spacing: PrismTheme.dp(5)
        PrismText {
            width: parent.width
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
            text: Translation.tr("No open windows are available.")
        }
        ListView {
            width: parent.width
            height: Math.min(count, 5) * PrismTheme.dp(51)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.windows
            delegate: RowLayout {
                id: windowRow
                required property var modelData
                readonly property var entry: root.desktopEntry(modelData.appId, "")
                readonly property bool added: root.sameTarget(modelData.appId, modelData.initialTitle, true)
                width: ListView.view.width
                height: PrismTheme.dp(51)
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
                }
                PrismPill {
                    glyph: windowRow.added ? "check" : "add"
                    tone: "quiet"
                    text: windowRow.added ? Translation.tr("Added") : Translation.tr("Add rule")
                    enabled_: root.editable && !windowRow.added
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
