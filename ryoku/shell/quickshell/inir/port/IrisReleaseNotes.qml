pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC
import Ryoku.Ui as Ui
import qs
import qs.services
import qs.modules.iris.components
import qs.modules.iris.style
import qs.modules.iris.prism.core
import qs.modules.iris.prism.controls

Loader {
    id: root
    property var spec: null
    readonly property var updates: IrisCodeZeroUpdates

    sourceComponent: spec?.updateView === "status" ? statusView
        : spec?.updateView === "packages" || spec?.updateView === "native-apps" ? packagesView
        : spec?.updateView === "configuration" ? configurationView
        : spec?.updateView === "local" ? localView : notesView

    readonly property string issue: updates.transactionError || updates.planError || updates.installError || updates.checkError
    function headline(): string {
        const u = root.updates;
        if (u.busy) {
            if (!u.packageTask) return u.statusText;
            if (u.progress?.stage === "download" || u.progress?.stage === "verified")
                return Translation.tr("Downloading and verifying packages…");
            return u.statusText;
        }
        if (u.recoveryRequired || u.localRecoveryRequired) return Translation.tr("An interrupted update needs recovery.");
        if (u.appliedVersion || u.restartPending) return Translation.tr("Restart the shell to finish");
        if (u.checkError || u.planError) return Translation.tr("Could not verify the update plan");
        if (u.transactionError || u.installError) return Translation.tr("Installation did not complete");
        if (!u.supported) return Translation.tr("Updates unavailable");
        if (u.installChoicesOnly) return Translation.tr("Native apps available");
        if (u.available) return Translation.tr("Updates available");
        if (u.release?.state === "current") return Translation.tr("Code-Zero is up to date.");
        return Translation.tr("Check for updates");
    }

    function guidance(): string {
        const u = root.updates;
        if (u.busy) return u.verifiedFraction >= 0 ? u.progressText() : "";
        if (u.recoveryRequired || u.localRecoveryRequired)
            return u.release?.recovery || Translation.tr("Retry the exact recorded package transaction. Administrator authorization is required.");
        if (u.appliedVersion || u.restartPending) return u.statusText;
        if (u.checkError || u.planError) return Translation.tr("Check again before installing any packages.");
        if (u.transactionError || u.installError) return root.issue.split("\n", 1)[0];
        if (u.officialNeedsCheck && u.available) return Translation.tr("Check again before installing any packages.");
        if (!u.supported) return u.statusText;
        if (u.installChoicesOnly) return Translation.tr("Style-X is up to date. Choose any apps you want below.");
        if (u.available) return Translation.tr("Review the changes below before installing.");
        if (u.appsApplied || u.componentsApplied) return u.statusText;
        return "";
    }

    function packageAction(action: string): string {
        switch (action) {
        case "install": return Translation.tr("Install");
        case "update": return Translation.tr("Update");
        case "remove": return Translation.tr("Remove");
        case "replace": return Translation.tr("Replace");
        case "blocked": return Translation.tr("Blocked");
        default: return action;
        }
    }

    function configState(state: string): string {
        switch (state) {
        case "ready": return Translation.tr("Ready");
        case "manual": return Translation.tr("Manual action required");
        case "waiting": return Translation.tr("Pending package installation");
        case "conflict": return Translation.tr("Conflict");
        case "applied": return Translation.tr("Applied");
        case "kept": return Translation.tr("Kept");
        case "acknowledged": return Translation.tr("Acknowledged");
        default: return state;
        }
    }

    function configChoice(choice: string): string {
        switch (choice) {
        case "apply": return Translation.tr("Apply");
        case "keep": return Translation.tr("Keep unchanged");
        case "acknowledge": return Translation.tr("Acknowledge");
        default: return choice;
        }
    }

    function bundleMode(mode: string): string {
        return mode === "development" ? Translation.tr("Development bundle") : Translation.tr("Local bundle");
    }

    function localFilePath(url: url): string {
        const value = String(url);
        return value.startsWith("file:///") ? decodeURIComponent(value.slice(7)) : "";
    }

    component UpdatePicker: Ui.FileDialogHost {
        id: picker
        required property string dialogKey
        onShowingChanged: GlobalStates.setSettingsNativeDialogVisible(dialogKey, showing)
        Component.onDestruction: {
            if (showing) GlobalStates.setSettingsNativeDialogVisible(dialogKey, false);
        }
    }

    component Detail: PrismText {
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: PrismTheme.ink2
        visible: text.length > 0
    }

    component ReviewCard: Rectangle {
        id: card
        default property alias entries: content.data
        property int inset: PrismTheme.dp(14)
        readonly property real innerWidth: content.width
        color: PrismTheme.fill
        radius: IrisStyle.radiusTile
        implicitHeight: content.implicitHeight + 2 * inset

        Column {
            id: content
            anchors.fill: parent
            anchors.margins: card.inset
            spacing: PrismTheme.dp(12)
        }
    }

    component LocalOperations: Column {
        id: rows
        required property var operations
        spacing: PrismTheme.dp(8)

        Repeater {
            model: rows.operations
            delegate: Column {
                id: row
                required property var modelData
                width: rows.width
                spacing: PrismTheme.dp(3)

                Detail {
                    width: row.width
                    color: PrismTheme.ink
                    font.weight: Font.DemiBold
                    text: Translation.tr("%1: %2").arg(root.packageAction(row.modelData.action)).arg(root.updates.packageTitle(row.modelData))
                }
                Detail {
                    width: row.width
                    text: Translation.tr("%1 → %2").arg(row.modelData.from || "—").arg(row.modelData.to || "—")
                }
                Detail {
                    width: row.width
                    text: row.modelData.description ?? ""
                }
            }
        }
    }

    Component {
        id: statusView
        ReviewCard {
            id: hero
            inset: PrismTheme.dp(20)
            color: PrismTheme.raised
            radius: IrisStyle.radiusCard
            property bool showDetails: false
            readonly property bool restart: root.updates.appliedVersion !== "" || root.updates.restartPending
            readonly property bool recovery: root.updates.recoveryRequired || root.updates.localRecoveryRequired
            readonly property bool indeterminate: root.updates.verifiedFraction < 0
            readonly property string packet: root.updates.packageTask && !indeterminate
                ? String(root.updates.progress?.package ?? "") : ""
            onVisibleChanged: if (!visible) showDetails = false

            RowLayout {
                width: hero.innerWidth
                spacing: PrismTheme.dp(12)
                Rectangle {
                    Layout.alignment: Qt.AlignTop
                    implicitWidth: PrismTheme.dp(46)
                    implicitHeight: implicitWidth
                    radius: IrisStyle.radiusTile
                    color: PrismTheme.accentPlate
                    PrismGlyph {
                        anchors.centerIn: parent
                        text: root.updates.busy ? "sync" : hero.recovery || root.issue ? "info"
                            : hero.restart ? "restart_alt" : root.updates.installChoicesOnly ? "apps"
                            : root.updates.release?.state === "current" ? "check_circle" : "system_update"
                        color: PrismTheme.accentInk
                        iconSize: PrismTheme.dp(24)
                    }
                }
                Column {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: PrismTheme.dp(5)
                    Detail {
                        width: parent.width
                        text: root.headline()
                        font.pixelSize: PrismTheme.head
                        font.weight: Font.DemiBold
                        color: PrismTheme.ink
                        Accessible.role: Accessible.Heading
                    }
                    Detail {
                        width: parent.width
                        text: root.guidance()
                        font.pixelSize: PrismTheme.body
                    }
                }
            }
            IrisDotStrip {
                width: hero.innerWidth
                dotSize: PrismTheme.dp(5)
                gap: PrismTheme.dp(4)
                count: Math.max(2, Math.min(36, Math.floor(width / (dotSize + gap))))
                visible: root.updates.busy && (!hero.indeterminate || PrismTheme.motion)
                indeterminate: hero.indeterminate
                value: hero.indeterminate ? 0 : root.updates.verifiedFraction
                fillColor: PrismTheme.accentInk
                emptyColor: PrismTheme.fillPress
                Accessible.role: Accessible.ProgressBar
                Accessible.name: hero.indeterminate ? root.headline() : root.guidance()
            }
            Detail {
                width: hero.innerWidth
                text: hero.packet ? root.updates.packageTitle({ id: hero.packet, name: hero.packet }) : ""
                font.pixelSize: PrismTheme.small
            }
            Flow {
                width: hero.innerWidth
                spacing: PrismTheme.dp(8)
                PrismPill {
                    visible: hero.recovery
                    glyph: "restart_alt"
                    text: Translation.tr("Recover")
                    enabled_: root.updates.recoveryRequired ? !root.updates.busy && !root.updates.localRequest : root.updates.canRecoverLocal
                    onClicked: root.updates.recoveryRequired ? root.updates.recover() : root.updates.recoverLocal()
                    maxWidth: parent.width
                }
                PrismPill {
                    visible: hero.restart && !hero.recovery
                    glyph: "restart_alt"
                    text: Translation.tr("Restart shell")
                    enabled_: !root.updates.busy
                    onClicked: root.updates.restartShell()
                    maxWidth: parent.width
                }
                PrismPill {
                    visible: root.updates.helperPresent
                    glyph: "refresh"
                    text: Translation.tr("Check for updates")
                    tone: root.updates.available || hero.restart || hero.recovery || root.updates.busy ? "quiet" : "solid"
                    enabled_: root.updates.canCheck
                    onClicked: root.updates.check()
                    maxWidth: parent.width
                }
            }
            Flow {
                width: hero.innerWidth
                spacing: PrismTheme.dp(8)
                Detail {
                    width: Math.min(implicitWidth, hero.innerWidth)
                    text: root.updates.release?.installed
                        ? Translation.tr("Installed Style-X: %1").arg(root.updates.release.installed) : ""
                }
                Detail {
                    width: Math.min(implicitWidth, hero.innerWidth)
                    text: root.updates.updateAvailable && root.updates.v2
                        ? Translation.tr("Available Code-Zero: %1").arg(root.updates.release.version) : ""
                }
                Detail {
                    width: Math.min(implicitWidth, hero.innerWidth)
                    text: root.updates.lastVerifiedAt > 0
                        ? Translation.tr("Last verified: %1").arg(new Date(root.updates.lastVerifiedAt).toLocaleString(Translation.locale, Locale.ShortFormat)) : ""
                }
            }
            Detail {
                width: hero.innerWidth
                text: root.updates.busy ? "" : root.updates.transactionResult
            }
            PrismPill {
                visible: !root.updates.busy && root.issue !== ""
                glyph: hero.showDetails ? "expand_less" : "expand_more"
                text: hero.showDetails ? Translation.tr("Hide technical details") : Translation.tr("Show technical details")
                tone: "quiet"
                onClicked: hero.showDetails = !hero.showDetails
                maxWidth: hero.innerWidth
            }
            Detail {
                width: hero.innerWidth
                text: hero.showDetails && !root.updates.busy ? root.issue : ""
                wrapMode: Text.WrapAnywhere
            }
        }
    }

    Component {
        id: notesView
        ReviewCard {
            Detail {
                width: parent.width
                text: root.updates.available ? (root.updates.release.notes ?? "")
                    : root.updates.installedNotes || (root.updates.release?.notes ?? "")
                font.pixelSize: PrismTheme.row
                lineHeight: 1.18
            }
        }
    }

    Component {
        id: packagesView
        ReviewCard {
            id: review
            readonly property bool nativeApps: root.spec?.updateView === "native-apps"
            Repeater {
                model: review.nativeApps ? root.updates.nativeAppOperations : root.updates.platformOperations
                delegate: Column {
                    id: pkg
                    required property var modelData
                    width: parent.width
                    spacing: PrismTheme.dp(6)

                    RowLayout {
                        width: pkg.width
                        spacing: PrismTheme.dp(8)

                        Detail {
                            Layout.fillWidth: true
                            color: PrismTheme.ink
                            font.weight: Font.DemiBold
                            text: Translation.tr("%1: %2").arg(root.packageAction(pkg.modelData.action)).arg(root.updates.packageTitle(pkg.modelData))
                        }
                        PrismSwitch {
                            visible: !pkg.modelData.required
                            checked: pkg.modelData.selected
                            enabled: !root.updates.busy && root.updates.planReviewed && (pkg.modelData.action !== "blocked" || checked)
                            Accessible.name: Translation.tr("Include %1").arg(root.updates.packageTitle(pkg.modelData))
                            onToggled: selected => root.updates.selectPackage(pkg.modelData.id, selected)
                        }
                    }
                    Detail {
                        width: pkg.width
                        text: (pkg.modelData.required ? Translation.tr("Required") : Translation.tr("Optional"))
                            + (pkg.modelData.from || pkg.modelData.to
                                ? " · " + Translation.tr("%1 → %2").arg(pkg.modelData.from || "—").arg(pkg.modelData.to || "—") : "")
                    }
                    Detail {
                        width: pkg.width
                        text: pkg.modelData.replaces?.length
                            ? Translation.tr("Replaces: %1").arg(pkg.modelData.replaces.join(", ")) : ""
                    }
                    Detail {
                        width: pkg.width
                        text: pkg.modelData.description ?? ""
                    }
                }
            }
        }
    }

    Component {
        id: configurationView
        ReviewCard {
            Detail {
                width: parent.width
                text: !root.updates.configuration.length || !root.updates.release?.configurationPending ? ""
                    : !root.updates.configurationAvailable
                        ? Translation.tr("Configuration choices are available after the package transaction succeeds.")
                        : root.updates.configurationBlocked
                            ? Translation.tr("Resolve required conflicts before applying configuration changes.")
                            : Translation.tr("Choose how to handle each required change. Optional changes are skipped unless you select a choice.")
            }
            Repeater {
                model: root.updates.configuration
                delegate: Column {
                    id: change
                    required property var modelData
                    width: parent.width
                    spacing: PrismTheme.dp(4)

                    Detail {
                        width: change.width
                        color: PrismTheme.ink
                        font.weight: Font.DemiBold
                        text: change.modelData.title
                    }
                    Detail {
                        width: change.width
                        text: (change.modelData.required ? Translation.tr("Required") : Translation.tr("Optional"))
                            + (change.modelData.state ? " · " + root.configState(change.modelData.state) : "")
                    }
                    Detail {
                        width: change.width
                        text: change.modelData.description ?? ""
                    }
                    Detail {
                        width: change.width
                        text: change.modelData.detail ?? ""
                    }
                    Flow {
                        width: change.width
                        spacing: PrismTheme.dp(6)
                        visible: root.updates.configurationAvailable && root.updates.release.configurationPending
                        Repeater {
                            model: change.modelData.choices
                            delegate: PrismPill {
                                required property string modelData
                                text: root.configChoice(modelData)
                                tone: root.updates.choiceValue(change.modelData.id) === modelData ? "solid" : "quiet"
                                enabled_: root.updates.canReviewConfiguration
                                onClicked: root.updates.selectConfiguration(change.modelData.id, modelData)
                            }
                        }
                    }
                }
            }
            PrismPill {
                visible: root.updates.configurationAvailable && root.updates.release.configurationPending
                text: root.updates.canSkipConfiguration ? Translation.tr("Skip optional changes for now")
                    : Translation.tr("Apply configuration choices")
                glyph: root.updates.canSkipConfiguration ? "skip_next" : "check"
                enabled_: root.updates.canConfigure
                onClicked: root.updates.applyConfiguration()
            }
            Detail {
                width: parent.width
                text: root.updates.release?.configurationError
                    ? Translation.tr("Could not review personal configuration.") + "\n" + root.updates.release.configurationError
                    : root.updates.configError || (root.updates.configurationResult ? Translation.tr("Configuration choices saved.") : "")
            }
            Detail {
                width: parent.width
                text: root.updates.configurationResult?.applied?.length
                    ? Translation.tr("Applied: %1").arg(root.updates.configurationResult.applied.join(", ")) : ""
            }
            Detail {
                width: parent.width
                text: root.updates.configurationResult?.skipped?.length
                    ? Translation.tr("Skipped: %1").arg(root.updates.configurationResult.skipped.join(", ")) : ""
            }
            Detail {
                width: parent.width
                text: root.updates.configurationResult?.backups?.length
                    ? Translation.tr("Backups: %1").arg(root.updates.configurationResult.backups.join("\n")) : ""
            }
        }
    }

    Component {
        id: localView

        Column {
            id: local
            readonly property var status: root.updates.localStatus
            readonly property var plan: root.updates.localPlan
            property string rollbackDigest: ""
            readonly property var checkpoint: status?.rollback?.digest === rollbackDigest ? status.rollback : null
            property bool showPack: false
            property var archives: []
            property string outputFolder: ""
            property string outputName: ""
            readonly property string filename: outputName.trim()
            readonly property string destination: outputFolder && filename && !/[/\\]/.test(filename)
                && ![".", "..", ".czupdate"].includes(filename)
                ? outputFolder + (outputFolder.endsWith("/") ? "" : "/")
                    + filename + (filename.endsWith(".czupdate") ? "" : ".czupdate")
                : ""
            spacing: PrismTheme.dp(12)

            Component.onCompleted: root.updates.refreshLocalStatus()

            function resetPack(): void {
                local.showPack = false;
                local.archives = [];
                local.outputFolder = "";
                local.outputName = "";
                notesEditor.clear();
                root.updates.clearPackFeedback();
            }

            ReviewCard {
                width: local.width

                Detail {
                    width: parent.width
                    text: Translation.tr("Import a signed update bundle or create one from built Code-Zero packages. These tools do not contact GitHub.")
                }
                Detail {
                    width: parent.width
                    text: !root.updates.probeDone || root.updates.localRequest === "local-status"
                        ? Translation.tr("Reading offline update status…")
                        : !root.updates.helperPresent ? Translation.tr("The Style-X update helper is not installed.")
                        : root.updates.localStatusError
                    wrapMode: Text.WrapAnywhere
                }
                Detail {
                    width: parent.width
                    text: !local.status ? "" : [
                        local.status.localTrusted ? Translation.tr("Local signer trusted") : Translation.tr("No local signer trusted"),
                        local.status.developmentTrusted ? Translation.tr("Development signer trusted") : Translation.tr("No development signer trusted")
                    ].join(" · ")
                }
                Detail {
                    width: parent.width
                    text: local.status && (!local.status.localTrusted || !local.status.developmentTrusted)
                        ? Translation.tr("Each offline channel requires its own administrator-enrolled signer. Creating a local bundle also requires the enrolled private key in your GnuPG keyring. See %1.")
                            .arg("/usr/share/doc/code-zero/platform-updates.md") : ""
                }
                Repeater {
                    model: local.status?.installedLocal ?? []
                    delegate: Detail {
                        required property var modelData
                        width: parent.width
                        text: Translation.tr("%1 · %2 · Build %3").arg(modelData.package).arg(root.bundleMode(modelData.mode)).arg(modelData.build)
                    }
                }
                Flow {
                    width: parent.width
                    spacing: PrismTheme.dp(8)
                    PrismPill {
                        glyph: "folder_open"
                        text: Translation.tr("Choose update bundle")
                        enabled_: root.updates.canReviewLocal
                        onClicked: bundlePicker.open()
                        maxWidth: parent.width
                    }
                    PrismPill {
                        glyph: "inventory_2"
                        text: Translation.tr("Create update bundle")
                        tone: "quiet"
                        visible: !local.showPack
                        enabled_: root.updates.canPackLocal
                        onClicked: local.showPack = true
                        maxWidth: parent.width
                    }
                    PrismPill {
                        glyph: "refresh"
                        text: Translation.tr("Refresh offline status")
                        tone: "quiet"
                        enabled_: root.updates.helperPresent && !root.updates.localBusy
                        onClicked: root.updates.refreshLocalStatus()
                        maxWidth: parent.width
                    }
                }
                IrisDotStrip {
                    width: parent.width
                    dotSize: PrismTheme.dp(5)
                    gap: PrismTheme.dp(4)
                    count: Math.max(2, Math.min(36, Math.floor(width / (dotSize + gap))))
                    visible: root.updates.localTransaction && (root.updates.verifiedFraction >= 0 || PrismTheme.motion)
                    indeterminate: root.updates.verifiedFraction < 0
                    value: indeterminate ? 0 : root.updates.verifiedFraction
                    fillColor: PrismTheme.accentInk
                    emptyColor: PrismTheme.fillPress
                    Accessible.role: Accessible.ProgressBar
                    Accessible.name: root.updates.progressText()
                }
                Detail {
                    width: parent.width
                    text: root.updates.localTransaction ? root.updates.progressText()
                        : root.updates.localRequest === "local-plan" ? ""
                        : root.updates.localError || root.updates.localResult
                    wrapMode: Text.WrapAnywhere
                }
                Detail {
                    width: parent.width
                    text: root.updates.restartPending ? Translation.tr("Restart the shell to use the installed update.") : ""
                }
                PrismPill {
                    visible: root.updates.restartPending && !root.updates.localRecoveryRequired
                    glyph: "restart_alt"
                    text: Translation.tr("Restart shell")
                    enabled_: !root.updates.localBusy
                    onClicked: root.updates.restartShell()
                    maxWidth: parent.width
                }
            }

            ReviewCard {
                width: local.width
                visible: root.updates.localPath !== ""

                Detail {
                    width: parent.width
                    color: PrismTheme.ink
                    font.weight: Font.DemiBold
                    text: local.plan ? root.bundleMode(local.plan.mode)
                        : root.updates.localRequest === "local-plan" ? Translation.tr("Verifying the signed update bundle…")
                        : Translation.tr("Update bundle")
                }
                Detail {
                    width: parent.width
                    text: root.updates.localPath
                    wrapMode: Text.WrapAnywhere
                }
                Detail {
                    width: parent.width
                    text: local.plan ? Translation.tr("Build %1 · Architecture %2").arg(local.plan.build).arg(local.plan.arch) : ""
                }
                Detail {
                    width: parent.width
                    text: local.plan ? Translation.tr("Signer fingerprint: %1").arg(local.plan.fingerprint) : ""
                    wrapMode: Text.WrapAnywhere
                }
                Detail {
                    width: parent.width
                    text: local.plan ? Translation.tr("Signature and package integrity verified.") : ""
                }
                Detail {
                    width: parent.width
                    text: !local.plan ? "" : root.updates.localRecoveryRequired
                        ? Translation.tr("Recover the interrupted update before installing packages.")
                        : !local.plan.compatible ? Translation.tr("This bundle is not compatible with the installed packages.")
                        : Translation.tr("Compatible with the installed packages. Installation requires administrator authorization.")
                }
                LocalOperations {
                    width: parent.width
                    operations: local.plan?.operations ?? []
                }
                Detail {
                    width: parent.width
                    color: PrismTheme.ink
                    font.weight: Font.DemiBold
                    text: local.plan?.notes ? Translation.tr("Release notes") : ""
                }
                Detail {
                    width: parent.width
                    text: local.plan?.notes ?? ""
                }
                Flow {
                    width: parent.width
                    spacing: PrismTheme.dp(8)
                    PrismPill {
                        visible: local.plan !== null
                        glyph: "system_update"
                        text: Translation.tr("Install update bundle")
                        enabled_: root.updates.canInstallLocal
                        onClicked: root.updates.installLocal()
                        maxWidth: parent.width
                    }
                    PrismPill {
                        glyph: "close"
                        text: Translation.tr("Clear bundle review")
                        tone: "quiet"
                        enabled_: !root.updates.localBusy
                        onClicked: root.updates.clearLocalReview()
                        maxWidth: parent.width
                    }
                }
            }

            ReviewCard {
                width: local.width
                visible: local.showPack

                Detail {
                    width: parent.width
                    color: PrismTheme.ink
                    font.weight: Font.DemiBold
                    text: Translation.tr("Create update bundle")
                }
                Repeater {
                    model: local.archives
                    delegate: RowLayout {
                        id: archive
                        required property string modelData
                        width: parent.width
                        spacing: PrismTheme.dp(8)
                        Detail {
                            Layout.fillWidth: true
                            text: archive.modelData
                            wrapMode: Text.WrapAnywhere
                        }
                        PrismPill {
                            glyph: "remove_circle_outline"
                            text: Translation.tr("Remove archive")
                            tone: "quiet"
                            enabled_: !root.updates.localBusy
                            onClicked: local.archives = local.archives.filter(path => path !== archive.modelData)
                        }
                    }
                }
                Flow {
                    width: parent.width
                    spacing: PrismTheme.dp(8)
                    PrismPill {
                        glyph: "add"
                        text: Translation.tr("Add package archive")
                        tone: "quiet"
                        enabled_: !root.updates.localBusy
                        onClicked: archivePicker.open()
                        maxWidth: parent.width
                    }
                    PrismPill {
                        glyph: "folder_open"
                        text: Translation.tr("Choose output folder")
                        tone: "quiet"
                        enabled_: !root.updates.localBusy
                        onClicked: folderPicker.open()
                        maxWidth: parent.width
                    }
                }
                Detail {
                    width: parent.width
                    text: local.destination || local.outputFolder
                    wrapMode: Text.WrapAnywhere
                }
                PrismField {
                    id: filenameField
                    width: parent.width
                    enabled: !root.updates.localBusy
                    text: local.outputName
                    placeholder: Translation.tr("Bundle file name")
                    Component.onCompleted: input.Accessible.name = Qt.binding(() => filenameField.placeholder)
                    onEdited: value => local.outputName = value
                }
                QQC.ScrollView {
                    width: parent.width
                    height: PrismTheme.dp(96)
                    contentWidth: availableWidth
                    clip: true
                    QQC.TextArea {
                        id: notesEditor
                        enabled: !root.updates.localBusy
                        placeholderText: Translation.tr("Bundle release notes")
                        Accessible.name: placeholderText
                        placeholderTextColor: PrismTheme.ink2
                        color: PrismTheme.ink
                        selectionColor: PrismTheme.accentPlate
                        selectedTextColor: PrismTheme.accentInk
                        font.family: IrisStyle.fontMain
                        font.pixelSize: PrismTheme.body
                        padding: PrismTheme.dp(9)
                        wrapMode: TextEdit.Wrap
                        textFormat: TextEdit.PlainText
                        background: Rectangle {
                            radius: IrisStyle.radiusTile
                            color: PrismTheme.raised
                        }
                    }
                }
                Flow {
                    width: parent.width
                    spacing: PrismTheme.dp(8)
                    PrismPill {
                        glyph: "save"
                        text: Translation.tr("Save signed bundle")
                        enabled_: root.updates.canPackLocal && !!local.destination && local.archives.length > 0
                        onClicked: root.updates.packLocal(local.destination, notesEditor.text, local.archives)
                        maxWidth: parent.width
                    }
                    PrismPill {
                        glyph: "close"
                        text: Translation.tr("Cancel")
                        tone: "quiet"
                        enabled_: !root.updates.localBusy
                        onClicked: local.resetPack()
                        maxWidth: parent.width
                    }
                }
                Detail {
                    width: parent.width
                    text: root.updates.localRequest === "local-pack" ? Translation.tr("Creating the signed update bundle…")
                        : root.updates.packError || root.updates.packResult
                    wrapMode: Text.WrapAnywhere
                }
            }

            ReviewCard {
                width: local.width
                visible: local.status !== null

                Detail {
                    width: parent.width
                    color: PrismTheme.ink
                    font.weight: Font.DemiBold
                    text: Translation.tr("Recovery and rollback")
                }
                Detail {
                    width: parent.width
                    text: root.updates.localRecoveryRequired ? Translation.tr("An interrupted update needs recovery.")
                        : !local.status?.rollback ? Translation.tr("No rollback checkpoint is available.") : ""
                }
                Detail {
                    width: parent.width
                    text: root.updates.localRecoveryRequired
                        ? Translation.tr("Retry the exact recorded package transaction. Administrator authorization is required.") : ""
                }
                PrismPill {
                    visible: root.updates.localRecoveryRequired
                    glyph: "restart_alt"
                    text: Translation.tr("Recover interrupted update")
                    enabled_: root.updates.canRecoverLocal
                    onClicked: root.updates.recoverLocal()
                    maxWidth: parent.width
                }
                Detail {
                    width: parent.width
                    text: local.status?.rollback
                        ? Translation.tr("Rollback checkpoint: %1").arg(local.status.rollback.label) : ""
                }
                PrismPill {
                    visible: !local.checkpoint && !!local.status?.rollback
                    glyph: "history"
                    text: Translation.tr("Review rollback")
                    enabled_: root.updates.canRollbackLocal
                    onClicked: local.rollbackDigest = local.status.rollback.digest
                    maxWidth: parent.width
                }
                Detail {
                    width: parent.width
                    text: local.checkpoint ? Translation.tr("Review these package changes before restoring the checkpoint. Administrator authorization is required.") : ""
                }
                Detail {
                    width: parent.width
                    text: local.checkpoint ? Translation.tr("Checkpoint digest: %1").arg(local.checkpoint.digest) : ""
                    wrapMode: Text.WrapAnywhere
                }
                LocalOperations {
                    width: parent.width
                    operations: local.checkpoint?.operations ?? []
                }
                Flow {
                    width: parent.width
                    spacing: PrismTheme.dp(8)
                    visible: local.checkpoint !== null
                    PrismPill {
                        glyph: "history"
                        text: Translation.tr("Confirm rollback")
                        enabled_: root.updates.canRollbackLocal
                        onClicked: {
                            root.updates.rollbackLocal(local.rollbackDigest);
                            local.rollbackDigest = "";
                        }
                        maxWidth: parent.width
                    }
                    PrismPill {
                        glyph: "close"
                        text: Translation.tr("Cancel")
                        tone: "quiet"
                        onClicked: local.rollbackDigest = ""
                        maxWidth: parent.width
                    }
                }
            }

            UpdatePicker {
                id: bundlePicker
                dialogKey: "code-zero-update-bundle"
                title: Translation.tr("Choose update bundle")
                nameFilters: [Translation.tr("Code-Zero update bundles") + " (*.czupdate)"]
                onAccepted: root.updates.reviewLocal(root.localFilePath(selectedFile))
            }
            UpdatePicker {
                id: archivePicker
                dialogKey: "code-zero-update-archive"
                title: Translation.tr("Add package archive")
                nameFilters: [Translation.tr("Pacman package archives") + " (*.pkg.tar *.pkg.tar.*)"]
                onAccepted: {
                    const archive = root.localFilePath(selectedFile);
                    if (archive && !local.archives.includes(archive)) local.archives = local.archives.concat(archive);
                }
            }
            UpdatePicker {
                id: folderPicker
                dialogKey: "code-zero-update-output"
                title: Translation.tr("Choose output folder")
                folders: true
                onAccepted: local.outputFolder = root.localFilePath(selectedFolder)
            }
        }
    }
}
