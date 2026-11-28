pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.services
import qs.modules.iris.prism.core
import qs.modules.iris.prism.controls

ColumnLayout {
    id: root

    spacing: PrismTheme.dp(6)
    readonly property string helper: "/usr/lib/ryoku/iris-hotspot-firewall"
    property bool available: false
    property bool checked: false
    property string result: ""
    property string detail: ""
    property string operation: ""
    readonly property bool busy: authorization.running

    function request(action: string): void {
        if (!root.available || root.busy) return;
        root.operation = action;
        root.detail = "";
        authorization.running = true;
    }

    PrismPill {
        text: Translation.tr("Fix Wi-Fi Hotspot on CachyOS")
        glyph: "build"
        enabled: root.available && !root.busy
        opacity: enabled ? 1 : 0.6
        onClicked: root.request("diagnose")
    }
    PrismText {
        Layout.fillWidth: true
        text: Translation.tr("Diagnose and fix connection problems related to network permissions and the firewall.")
        wrapMode: Text.WordWrap
        color: PrismTheme.ink2
    }

    PrismText {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        color: PrismTheme.ink2
        text: !root.checked ? Translation.tr("Checking for the firewall helper…")
            : !root.available ? Translation.tr("The firewall helper or its authorization policy is unavailable. In an isolated preview, use a CachyOS Lab VM with the Style-X pilot installed.")
            : Translation.tr("For the default UFW setup only. Diagnose does not change anything. The correction opens only IPv4 hotspot DHCP, DNS and forwarding to the detected uplink. It does not change address translation or firewall defaults.")
    }

    PrismText {
        visible: root.available
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        color: PrismTheme.ink2
        text: Translation.tr("Rules are live only. Remove them before stopping the hotspot or changing networks. Removal does not terminate established connections. A UFW reload or reboot can clear the rules. Each action needs administrator approval.")
    }

    Flow {
        visible: root.available
        Layout.fillWidth: true
        Layout.preferredHeight: childrenRect.height
        spacing: PrismTheme.dp(6)

        PrismPill {
            text: Translation.tr("Apply temporary correction")
            enabled: !root.busy && root.result === "ready"
            onClicked: root.request("apply")
        }
        PrismPill {
            text: Translation.tr("Remove Style-X rules")
            tone: "quiet"
            enabled: !root.busy
            onClicked: root.request("revert")
        }
    }

    PrismText {
        visible: root.busy || root.detail.length > 0
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        color: PrismTheme.ink2
        textFormat: Text.PlainText
        text: root.busy ? Translation.tr("Waiting for authorization or firewall inspection…") : root.detail
    }

    Process {
        running: true
        command: ["/usr/bin/sh", "-c", 'test -x /usr/bin/pkexec && test -x "$1" && test -r /usr/share/polkit-1/actions/org.ryoku.iris.hotspot-firewall.policy', "sh", root.helper]
        onExited: (code, status) => {
            root.available = code === 0 && status === 0;
            root.checked = true;
        }
    }

    Process {
        id: authorization
        command: ["/usr/bin/pkexec", "--disable-internal-agent", root.helper, root.operation]
        stdout: StdioCollector { id: report }
        onExited: (code, status) => {
            root.result = "";
            if (code !== 0 || status !== 0) {
                root.detail = code === 126 && status === 0
                    ? Translation.tr("Firewall authorization was cancelled. No correction was confirmed.")
                    : Translation.tr("The firewall request did not complete. Authorization may have been cancelled or unavailable. Diagnose again before retrying.");
                return;
            }
            try {
                const response = JSON.parse(report.text);
                root.detail = Translation.tr(response.message);
                root.result = response.status;
            } catch (_) {
                root.detail = Translation.tr("The helper returned an unreadable result. Diagnose again to check the live rules.");
            }
        }
    }
}
