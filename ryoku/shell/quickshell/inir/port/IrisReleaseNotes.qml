pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.iris.prism.core
import qs.modules.iris.prism.controls

Loader {
    id: root
    property var spec: null
    readonly property var updates: IrisCodeZeroUpdates

    sourceComponent: spec?.updateView === "packages" ? packagesView
        : spec?.updateView === "configuration" ? configurationView : notesView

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
        default property alias entries: content.data
        color: PrismTheme.fill
        radius: PrismTheme.dp(14)
        implicitHeight: content.implicitHeight + PrismTheme.dp(28)

        Column {
            id: content
            anchors.fill: parent
            anchors.margins: PrismTheme.dp(14)
            spacing: PrismTheme.dp(12)
        }
    }

    Component {
        id: notesView
        ReviewCard {
            Detail {
                width: parent.width
                text: root.updates.available ? (root.updates.release.notes ?? "") : root.updates.installedNotes
                font.pixelSize: PrismTheme.row
                lineHeight: 1.18
            }
        }
    }

    Component {
        id: packagesView
        ReviewCard {
            Repeater {
                model: root.updates.packageOperations
                delegate: Column {
                    id: pkg
                    required property var modelData
                    width: parent.width
                    spacing: PrismTheme.dp(4)

                    RowLayout {
                        width: pkg.width
                        spacing: PrismTheme.dp(8)

                        Detail {
                            Layout.fillWidth: true
                            color: PrismTheme.ink
                            font.weight: Font.DemiBold
                            text: Translation.tr("%1: %2").arg(root.packageAction(pkg.modelData.action)).arg(pkg.modelData.name)
                        }
                        PrismSwitch {
                            visible: !pkg.modelData.required
                            checked: pkg.modelData.selected
                            enabled: !root.updates.busy && root.updates.planReviewed
                            Accessible.name: Translation.tr("Include %1").arg(pkg.modelData.name)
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
            Detail {
                width: parent.width
                text: root.updates.packageOperations.length ? "" : Translation.tr("No package changes are listed.")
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
