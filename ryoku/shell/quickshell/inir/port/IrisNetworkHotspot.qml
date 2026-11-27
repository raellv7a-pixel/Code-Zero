pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io
import Ryoku.Ui.Singletons as Ui

QtObject {
    id: root

    property string device: ""
    readonly property string profile: "RyokuHotspot"
    property string name: "Ryoku"
    property string password: ""
    property bool enabled: false
    property string error: ""
    readonly property bool busy: readCredentials.running || readState.running || start.running || stop.running

    function refresh(): void {
        if (!root.device) return;
        readCredentials.running = true;
        readState.running = true;
    }
    function setName(value: string): void {
        if (!value || root.busy) return;
        root.name = value;
        if (root.enabled) root.apply();
    }
    function setPassword(value: string): void {
        if (value.length < 8 || root.busy) return;
        root.password = value;
        if (root.enabled) root.apply();
    }
    function setEnabled(value: bool): void {
        if (!root.device || root.busy || value === root.enabled) return;
        root.error = "";
        if (!value) { stop.running = true; return; }
        if (root.password.length < 8) {
            const alphabet = "abcdefghijkmnpqrstuvwxyz23456789";
            let generated = "";
            for (let i = 0; i < 8; ++i) generated += alphabet.charAt(Math.floor(Math.random() * alphabet.length));
            root.password = generated;
        }
        root.apply();
    }
    function apply(): void {
        if (!root.device || root.busy || root.password.length < 8) return;
        root.error = "";
        start.stdinEnabled = true;
        start.running = true;
    }
    function settled(code: int): void {
        if (code !== 0) root.error = Ui.I18n.tr("Could not change the hotspot.");
        root.refresh();
    }

    property Process start: Process {
        id: start
        // Keep the existing NetworkManager profile and permission path. Don't put the secret in the shell command line.
        command: ["sh", "-c", 'IFS= read -r p || exit 1; c=$1; s=$2; i=$3; '
            + 'if nmcli -t connection show id "$c" >/dev/null 2>&1; then '
            + 'nmcli connection modify id "$c" 802-11-wireless.ssid "$s" 802-11-wireless-security.key-mgmt wpa-psk 802-11-wireless-security.psk "$p" || exit; '
            + 'else nmcli connection add type wifi ifname "$i" con-name "$c" autoconnect no 802-11-wireless.ssid "$s" 802-11-wireless.mode ap '
            + '802-11-wireless-security.key-mgmt wpa-psk 802-11-wireless-security.psk "$p" ipv4.method shared || exit; fi; '
            + 'exec nmcli connection up id "$c"', "sh", root.profile, root.name, root.device]
        onStarted: { write(root.password + "\n"); stdinEnabled = false; }
        onExited: code => root.settled(code)
    }
    property Process stop: Process {
        id: stop
        command: ["nmcli", "connection", "down", "id", root.profile]
        onExited: code => root.settled(code)
    }
    property Process readState: Process {
        id: readState
        command: ["nmcli", "-e", "no", "-g", "NAME", "connection", "show", "--active"]
        stdout: StdioCollector { onStreamFinished: root.enabled = text.split("\n").includes(root.profile) }
    }
    property Process readCredentials: Process {
        id: readCredentials
        command: ["nmcli", "-e", "no", "-s", "-g", "802-11-wireless.ssid,802-11-wireless-security.psk", "connection", "show", "id", root.profile]
        stdout: StdioCollector { onStreamFinished: {
            const lines = text.split("\n");
            if (lines[0]) root.name = lines[0];
            if (lines[1]) root.password = lines[1];
        } }
    }
}
