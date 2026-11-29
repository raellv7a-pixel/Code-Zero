pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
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
        : spec?.updateView === "configuration" ? configurationView : notesView

    readonly property string issue: updates.transactionError || updates.planError || updates.installError || updates.checkError
    function headline(): string {
        const u = root.updates;
        if (u.busy) {
            if (!u.packageTask) return u.statusText;
            if (u.progress?.stage === "download" || u.progress?.stage === "verified")
                return Translation.tr("Downloading and verifying packages…");
            return u.statusText;
        }
        if (u.recoveryRequired) return Translation.tr("An interrupted update needs recovery.");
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
        if (u.recoveryRequired) return u.release?.recovery ?? "";
        if (u.appliedVersion || u.restartPending) return u.statusText;
        if (u.checkError || u.planError) return Translation.tr("Check again before installing any packages.");
        if (u.transactionError || u.installError) return root.issue.split("\n", 1)[0];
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

    Component {
        id: statusView
        ReviewCard {
            id: hero
            inset: PrismTheme.dp(20)
            color: PrismTheme.raised
            radius: IrisStyle.radiusCard
            property bool showDetails: false
            readonly property bool restart: root.updates.appliedVersion !== "" || root.updates.restartPending
            readonly property bool recovery: root.updates.recoveryRequired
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
                    enabled_: !root.updates.busy
                    onClicked: root.updates.recover()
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
}
