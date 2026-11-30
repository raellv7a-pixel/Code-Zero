pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core
import Ryoku.Ui as Ui

Column {
    id: root

    property var spec: null
    readonly property var document: IrisDesktopSettings.store
    readonly property var records: root.document.value(IrisQuickAppsSettings.storeKey) ?? []
    property var externalRoutes: []
    readonly property bool editable: root.document.editable && !(root.spec?.locked?.() ?? false)
    property var draft: null
    property bool choosingApp: false
    property bool showWindows: false
    property bool advancedMatch: false
    property bool showOptions: false
    property var removing: null
    property var windows: []
    property var conflict: null
    property bool replacementConfirmed: false
    property string suggestedClass: ""
    property string selectedInitialTitle: ""
    property string error: ""
    property string inspectError: ""
    property var wantedInspection: null
    property var activeInspection: null
    readonly property bool saving: IrisQuickAppsSettings.saving
    readonly property bool inspecting: root.wantedInspection !== null
    readonly property bool editing: root.choosingApp || root.draft !== null || root.removing !== null
    readonly property var installed: root.choosingApp ? Array.from(DesktopEntries.applications.values)
        .filter(entry => !entry.noDisplay && entry.id)
        .map(entry => ({
            desktopId: entry.id.endsWith(".desktop") ? entry.id : entry.id + ".desktop",
            name: entry.name || entry.id,
            icon: entry.icon || "",
            iconSource: AppSearch.resolveIcon(entry.icon, "application-x-executable"),
            startupClass: entry.startupClass || ""
        })).sort((a, b) => a.name.localeCompare(b.name)) : []
    readonly property bool canSave: root.editable && !root.saving && !capture.item?.recording && root.draft !== null
        && !!root.draft.keys && !!root.draft.windowClass.trim()
        && (!root.draft.floating || (root.validSize(root.draft.width) && root.validSize(root.draft.height)))
        && (!root.draft.enabled || (!root.inspecting && !root.inspectError
            && (!root.conflict || (!!root.conflict.token && root.replacementConfirmed))))

    spacing: PrismTheme.dp(10)

    function validSize(value: var): bool {
        const text = String(value ?? "").trim();
        return text === "" || (/^[0-9]+$/.test(text) && Number(text) <= 16384);
    }

    function cancel(): void {
        capture.item?.endRecording();
        root.draft = null;
        root.choosingApp = false;
        root.showWindows = false;
        root.advancedMatch = false;
        root.showOptions = false;
        root.removing = null;
        root.suggestedClass = "";
        root.selectedInitialTitle = "";
        root.wantedInspection = null;
        root.windows = [];
        root.conflict = null;
        root.replacementConfirmed = false;
        root.inspectError = "";
        root.error = "";
        IrisQuickAppsSettings.error = "";
    }

    function edit(record: var): void {
        root.cancel();
        root.draft = Object.assign({}, record, { width: record.width || "", height: record.height || "" });
        root.suggestedClass = root.entryFor(record.desktopId)?.startupClass || record.desktopId.replace(/\.desktop$/, "");
        root.inspect(false);
    }

    function field(key: string, value: var): void {
        if (root.draft !== null)
            root.draft = Object.assign({}, root.draft, { [key]: value });
    }

    function entryFor(desktopId: string): var {
        if (!desktopId) return null;
        return DesktopEntries.byId(desktopId.replace(/\.desktop$/, "")) ?? DesktopEntries.byId(desktopId);
    }

    function chooseApp(desktopId: string): void {
        const app = root.installed.find(record => record.desktopId === desktopId);
        if (!app) return;
        root.choosingApp = false;
        root.suggestedClass = app.startupClass || app.desktopId.replace(/\.desktop$/, "");
        root.draft = {
            id: "", desktopId: app.desktopId, name: app.name, icon: app.icon, keys: "", windowClass: app.startupClass,
            windowTitle: "", enabled: true, route: true, autostart: false, floating: false, width: "", height: "", replace: ""
        };
        root.inspect(true);
    }

    function setKeys(keys: string): void {
        if (!root.draft || keys === root.draft.keys) return;
        root.field("keys", keys);
        root.field("replace", "");
        root.inspect(false);
    }

    function inspect(suggest: bool): void {
        if (!root.draft) return;
        const wanted = root.wantedInspection;
        root.wantedInspection = {
            id: root.draft.id, keys: root.draft.keys,
            suggest: suggest || (wanted?.suggest === true && wanted.id === root.draft.id)
        };
        root.conflict = null;
        root.inspectError = "";
        root.replacementConfirmed = false;
        root.startInspection();
    }

    function startInspection(): void {
        if (inspector.running || root.activeInspection || !root.wantedInspection) return;
        root.activeInspection = root.wantedInspection;
        inspector.exec(["ryoku-hub", "desktop", "quick-apps", "inspect", root.activeInspection.id, root.activeInspection.keys]);
    }

    function finishInspection(code: int, status: var): void {
        const request = root.activeInspection;
        root.activeInspection = null;
        if (request !== root.wantedInspection) {
            Qt.callLater(root.startInspection);
            return;
        }
        root.wantedInspection = null;
        if (code !== 0 || status !== 0) {
            root.inspectError = Translation.tr("Could not inspect shortcuts and windows: %1")
                .arg(inspectErr.text.trim() || Translation.tr("The desktop backend did not complete the request."));
            return;
        }
        try {
            const result = JSON.parse(inspectOut.text);
            root.windows = (result.windows ?? []).filter(window => !!window.initialClass);
            root.conflict = result.conflict ?? null;
            root.replacementConfirmed = !!root.conflict?.token && root.draft?.replace === root.conflict.token;
            if (request.suggest && root.draft && (!root.draft.windowClass || root.draft.windowClass === root.suggestedClass)) {
                const candidates = [root.suggestedClass, root.draft.desktopId.replace(/\.desktop$/, "")];
                const match = root.windows.find(window => candidates.includes(window.initialClass))
                    ?? root.windows.find(window => candidates.some(candidate =>
                        window.initialClass.toLowerCase() === candidate.toLowerCase() || window.class?.toLowerCase() === candidate.toLowerCase()));
                if (match) root.field("windowClass", match.initialClass);
            }
        } catch (e) {
            root.inspectError = Translation.tr("The desktop backend returned an invalid Quick Apps response.");
        }
    }

    function pickWindow(window: var): void {
        root.field("windowClass", window.initialClass);
        root.selectedInitialTitle = window.initialTitle ?? "";
        root.field("windowTitle", "");
        root.showWindows = false;
    }

    function saveDraft(): void {
        if (!root.canSave) return;
        const updated = Object.assign({}, root.draft, {
            width: root.draft.floating ? Number(root.draft.width || 0) : 0,
            height: root.draft.floating ? Number(root.draft.height || 0) : 0,
            replace: root.conflict?.token && root.replacementConfirmed ? root.conflict.token : root.draft.replace
        });
        const next = root.records.slice();
        if (!updated.id) next.push(updated);
        else {
            const index = next.findIndex(record => record.id === updated.id);
            if (index < 0) {
                root.error = Translation.tr("This Quick App no longer exists.");
                return;
            }
            next[index] = updated;
        }
        root.persist(next);
    }

    function persist(next: var): void {
        if (!root.editable || root.saving) return;
        root.error = "";
        IrisQuickAppsSettings.save(next);
    }

    function changeEnabled(record: var, enabled: bool): void {
        if (enabled) {
            // Re-enabling checks conflicts again before taking the shortcut.
            root.edit(record);
            root.field("enabled", true);
        } else {
            root.persist(root.records.map(current => current.id === record.id
                ? Object.assign({}, current, { enabled: false }) : current));
        }
    }

    Process {
        id: routeReader
        command: ["ryoku-hub", "desktop", "quick-apps", "inspect", "", ""]
        stdout: StdioCollector { id: routeOutput }
        onExited: code => {
            if (code !== 0) return;
            try {
                root.externalRoutes = JSON.parse(routeOutput.text).externalRoutes ?? [];
            } catch (_) {
                root.externalRoutes = [];
            }
        }
    }
    Component.onCompleted: routeReader.running = true
    onVisibleChanged: if (visible) routeReader.running = true

    Process {
        id: inspector
        stdout: StdioCollector { id: inspectOut }
        stderr: StdioCollector { id: inspectErr }
        onExited: (code, status) => root.finishInspection(code, status)
        onRunningChanged: if (!running && root.activeInspection) Qt.callLater(() => {
            if (!inspector.running && root.activeInspection) root.finishInspection(-1, -1);
        })
    }
    Connections {
        target: IrisQuickAppsSettings
        function onSaved(): void { root.cancel(); }
        function onFailed(): void { if (root.draft) root.inspect(false); }
    }

    PrismText {
        visible: !root.records.length && !root.externalRoutes.length && !root.editing
        width: root.width
        wrapMode: Text.Wrap
        text: Translation.tr("No Quick Apps yet. Add an installed app to summon or hide it with a shortcut.")
        color: PrismTheme.ink2
    }

    Repeater {
        model: root.editing ? [] : root.records
        delegate: Column {
            id: record
            required property var modelData
            width: root.width
            spacing: PrismTheme.dp(5)
            RowLayout {
                width: record.width
                spacing: PrismTheme.dp(8)
                Image {
                    Layout.preferredWidth: PrismTheme.dp(24)
                    Layout.preferredHeight: PrismTheme.dp(24)
                    sourceSize.width: width
                    sourceSize.height: height
                    source: AppSearch.resolveIcon(record.modelData.icon, "application-x-executable")
                    fillMode: Image.PreserveAspectFit
                }
                Column {
                    Layout.fillWidth: true
                    PrismText {
                        width: parent.width
                        elide: Text.ElideRight
                        text: record.modelData.name || record.modelData.desktopId
                        font.weight: Font.DemiBold
                    }
                    PrismText {
                        width: parent.width
                        elide: Text.ElideRight
                        color: PrismTheme.ink2
                        text: Translation.tr(record.modelData.enabled ? "Enabled" : "Disabled")
                    }
                }
                PrismSwitch {
                    checked: record.modelData.enabled
                    enabled: root.editable && !root.saving
                    Accessible.name: Translation.tr("Enable Quick App")
                    onToggled: enabled => root.changeEnabled(record.modelData, enabled)
                }
                PrismPill {
                    tone: "quiet"
                    glyph: "keyboard"
                    text: Translation.tr("Change shortcut")
                    enabled_: root.editable && !root.saving
                    onClicked: {
                        root.edit(record.modelData);
                        Qt.callLater(() => capture.item?.startRecording());
                    }
                }
                PrismPill {
                    tone: "quiet"
                    glyph: "edit"
                    text: Translation.tr("Edit")
                    enabled_: root.editable && !root.editing && !root.saving
                    onClicked: {
                        root.edit(record.modelData);
                        root.showOptions = true;
                    }
                }
                PrismPill {
                    tone: "quiet"
                    glyph: "delete"
                    text: Translation.tr("Remove")
                    enabled_: root.editable && !root.editing && !root.saving
                    onClicked: root.removing = record.modelData
                }
            }
            Ui.KeyChord {
                keys: record.modelData.keys.split("+").map(key => key.trim()).filter(Boolean)
                visible: keys.length > 0
                dark: PrismTheme.light
                us: PrismTheme.dp(22) / 50
                motionEnabled: false
                opacity: record.modelData.enabled ? 1 : 0.6
            }
        }
    }

    PrismText {
        visible: !root.editing && root.externalRoutes.length > 0
        width: root.width
        wrapMode: Text.Wrap
        font.weight: Font.DemiBold
        text: Translation.tr("External special-workspace rules")
    }
    PrismText {
        visible: !root.editing && root.externalRoutes.length > 0
        width: root.width
        wrapMode: Text.Wrap
        color: PrismTheme.ink2
        text: Translation.tr("These routes come from the Hyprland configuration and are read-only here.")
    }
    Repeater {
        model: root.editing ? [] : root.externalRoutes
        delegate: Column {
            id: external
            required property var modelData
            width: root.width
            PrismText {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                font.weight: Font.DemiBold
                text: external.modelData.app
            }
            PrismText {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                color: PrismTheme.ink2
                text: external.modelData.workspace + " · " + external.modelData.location
            }
        }
    }

    PrismPill {
        visible: !root.editing
        enabled_: root.editable && !root.saving
        glyph: "add"
        text: Translation.tr("Add app")
        onClicked: root.choosingApp = true
    }

    Loader {
        id: appPicker
        width: root.width
        height: active ? PrismTheme.dp(290) : 0
        visible: active
        active: root.choosingApp
        onLoaded: Qt.callLater(() => appPicker.item?.open())
        sourceComponent: IrisAppPicker {
            desktopMode: true
            title: Translation.tr("Choose an installed app")
            filterPlaceholder: Translation.tr("Filter apps…")
            motionEnabled: PrismTheme.motion
            apps: root.installed
            onPicked: desktopId => root.chooseApp(desktopId)
            onDismissed: root.cancel()
        }
    }
    PrismPill {
        visible: root.choosingApp
        text: Translation.tr("Cancel")
        tone: "quiet"
        onClicked: root.cancel()
    }

    Column {
        width: root.width
        visible: root.draft !== null
        spacing: PrismTheme.dp(9)
        enabled: !root.saving

        PrismText {
            width: root.width
            elide: Text.ElideRight
            font.weight: Font.DemiBold
            text: root.draft?.name ?? ""
        }
        PrismText {
            visible: !root.draft?.keys
            width: root.width
            wrapMode: Text.Wrap
            color: PrismTheme.ink2
            text: Translation.tr("Choose a shortcut to show or hide this app.")
        }
        Loader {
            id: capture
            width: root.width
            active: root.draft !== null
            height: item?.implicitHeight ?? 0
            sourceComponent: IrisShortcutCapture {
                chord: root.draft?.keys ?? ""
                onPicked: value => root.setKeys(value)
            }
        }
        PrismText {
            visible: root.inspecting || !!root.inspectError
            width: root.width
            wrapMode: Text.Wrap
            text: root.inspecting ? Translation.tr("Checking shortcuts and open windows…") : root.inspectError
            color: PrismTheme.ink2
        }
        PrismPill {
            visible: !!root.inspectError
            glyph: "refresh"
            tone: "quiet"
            text: Translation.tr("Retry inspection")
            onClicked: root.inspect(false)
        }
        PrismText {
            visible: !!root.conflict && root.draft?.enabled === true
            width: root.width
            wrapMode: Text.Wrap
            text: root.conflict?.token
                ? Translation.tr("%1 already uses this shortcut. You can replace that managed binding.").arg(Translation.tr(root.conflict.label))
                : Translation.tr("%1 already uses this shortcut and cannot be replaced here. Choose another shortcut.").arg(Translation.tr(root.conflict?.label ?? ""))
        }
        PrismPill {
            visible: !!root.conflict?.token && root.draft?.enabled === true
            glyph: root.replacementConfirmed ? "check" : "swap_horiz"
            text: Translation.tr(root.replacementConfirmed ? "Replacement confirmed" : "Confirm shortcut replacement")
            tone: root.replacementConfirmed ? "quiet" : "solid"
            onClicked: {
                root.replacementConfirmed = !root.replacementConfirmed;
                root.field("replace", root.replacementConfirmed ? root.conflict.token : "");
            }
        }

        PrismText {
            visible: root.advancedMatch || !root.draft?.windowClass
            width: root.width
            wrapMode: Text.Wrap
            text: root.draft?.windowClass ? Translation.tr("Initial class: %1").arg(root.draft.windowClass) : Translation.tr("Choose a window or enter its initial class.")
            color: PrismTheme.ink2
        }
        Flow {
            width: root.width
            spacing: PrismTheme.dp(6)
            PrismPill {
                glyph: "select_window"
                text: Translation.tr(root.showWindows ? "Hide open windows" : "Choose an open window")
                tone: "quiet"
                onClicked: {
                    root.showWindows = !root.showWindows;
                    if (root.showWindows) root.inspect(false);
                }
            }
            PrismPill {
                glyph: "tune"
                text: Translation.tr(root.advancedMatch ? "Hide exact match fields" : "Edit exact match")
                tone: "quiet"
                onClicked: root.advancedMatch = !root.advancedMatch
            }
            PrismPill {
                glyph: "settings"
                text: Translation.tr(root.showOptions ? "Hide app options" : "App options")
                tone: "quiet"
                onClicked: root.showOptions = !root.showOptions
            }
        }
        Column {
            visible: root.showWindows
            width: root.width
            spacing: PrismTheme.dp(5)
            Flow {
                width: root.width
                spacing: PrismTheme.dp(6)
                PrismPill {
                    text: Translation.tr("Refresh windows")
                    glyph: "refresh"
                    tone: "quiet"
                    enabled_: !root.inspecting
                    onClicked: root.inspect(false)
                }
                PrismPill {
                    text: Translation.tr("Open app to detect its window")
                    glyph: "open_in_new"
                    tone: "quiet"
                    enabled_: !!root.entryFor(root.draft?.desktopId ?? "")
                    onClicked: Quickshell.execDetached(["gtk-launch", "--", root.draft.desktopId])
                }
            }
            PrismText {
                visible: !root.windows.length && !root.inspecting && !root.inspectError
                width: root.width
                wrapMode: Text.Wrap
                text: Translation.tr("No open windows found. Open the app, then refresh this list.")
                color: PrismTheme.ink2
            }
            ListView {
                visible: count > 0
                width: root.width
                height: Math.min(count, 4) * PrismTheme.dp(38)
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                spacing: PrismTheme.dp(4)
                model: root.windows
                delegate: PrismPill {
                    required property var modelData
                    maxWidth: root.width
                    tone: modelData.initialClass === root.draft?.windowClass ? "solid" : "quiet"
                    glyph: "desktop_windows"
                    text: (modelData.title || modelData.initialTitle) ? `${modelData.title || modelData.initialTitle} · ${modelData.initialClass}` : modelData.initialClass
                    onClicked: root.pickWindow(modelData)
                }
            }
        }
        Column {
            visible: root.advancedMatch
            width: root.width
            spacing: PrismTheme.dp(5)
            PrismText { text: Translation.tr("Exact initial class or app ID") }
            PrismField {
                width: root.width
                text: root.draft?.windowClass ?? ""
                placeholder: root.suggestedClass
                onEdited: value => {
                    root.selectedInitialTitle = "";
                    root.field("windowClass", value);
                }
            }
            PrismText { text: Translation.tr("Exact initial title (optional)") }
            PrismField {
                width: root.width
                text: root.draft?.windowTitle ?? ""
                onEdited: value => root.field("windowTitle", value)
            }
            PrismPill {
                visible: !!root.selectedInitialTitle && root.draft?.windowTitle !== root.selectedInitialTitle
                tone: "quiet"
                text: Translation.tr("Use the selected window’s initial title")
                onClicked: root.field("windowTitle", root.selectedInitialTitle)
            }
        }

        Repeater {
            model: [
                { key: "enabled", label: "Enable Quick App" },
                { key: "route", label: "Route matching windows automatically" },
                { key: "autostart", label: "Start hidden at login" },
                { key: "floating", label: "Float Quick App windows" }
            ]
            delegate: RowLayout {
                id: option
                required property var modelData
                visible: root.showOptions
                opacity: visible ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: PrismTheme.ms(160) } }
                width: root.width
                spacing: PrismTheme.dp(8)
                PrismText {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: Translation.tr(option.modelData.label)
                }
                PrismSwitch {
                    checked: root.draft?.[option.modelData.key] === true
                    onToggled: value => root.field(option.modelData.key, value)
                }
            }
        }
        RowLayout {
            visible: root.showOptions && root.draft?.floating === true
            width: root.width
            spacing: PrismTheme.dp(8)
            Repeater {
                model: [{ key: "width", label: "Width (px)" }, { key: "height", label: "Height (px)" }]
                delegate: Column {
                    id: dimension
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.preferredWidth: root.width / 2
                    spacing: PrismTheme.dp(4)
                    PrismText { text: Translation.tr(dimension.modelData.label) }
                    PrismField {
                        width: dimension.width
                        text: String(root.draft?.[dimension.modelData.key] ?? "")
                        placeholder: Translation.tr("Automatic")
                        onEdited: value => root.field(dimension.modelData.key, value)
                    }
                }
            }
        }
        PrismText {
            visible: root.showOptions && root.draft?.floating === true
                && (!root.validSize(root.draft.width) || !root.validSize(root.draft.height))
            width: root.width
            wrapMode: Text.Wrap
            text: Translation.tr("Use whole pixels up to 16384, or leave either size blank for automatic sizing.")
        }
        Flow {
            width: root.width
            spacing: PrismTheme.dp(6)
            PrismPill {
                glyph: "check"
                text: Translation.tr(root.saving ? "Saving…" : root.draft?.id ? "Save changes" : "Create Quick App")
                enabled_: root.canSave
                onClicked: root.saveDraft()
            }
            PrismPill {
                text: Translation.tr("Cancel")
                tone: "quiet"
                onClicked: root.cancel()
            }
        }
    }

    Column {
        visible: root.removing !== null
        width: root.width
        enabled: !root.saving
        spacing: PrismTheme.dp(6)
        PrismText {
            width: root.width
            wrapMode: Text.Wrap
            text: Translation.tr("Remove %1 and free its shortcut?").arg(root.removing?.name ?? "")
        }
        Flow {
            width: root.width
            spacing: PrismTheme.dp(6)
            PrismPill {
                glyph: "delete"
                text: Translation.tr(root.saving ? "Saving…" : "Confirm removal")
                enabled_: root.editable && !root.saving
                onClicked: root.persist(root.records.filter(record => record.id !== root.removing?.id))
            }
            PrismPill {
                text: Translation.tr("Cancel")
                tone: "quiet"
                onClicked: root.cancel()
            }
        }
    }

    PrismText {
        visible: text.length > 0
        width: root.width
        wrapMode: Text.Wrap
        text: root.error || IrisQuickAppsSettings.error
    }
}
