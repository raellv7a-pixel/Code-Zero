pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io
import Quickshell.Networking
import Ryoku.Ui.Singletons as Ui

QtObject {
    id: root

    property bool active: false
    readonly property var device: Networking.devices.values.find(d => d && d.type === DeviceType.Wifi) ?? null
    readonly property bool enabled: Networking.wifiEnabled
    readonly property var networks: device?.networks?.values ?? []
    readonly property var sorted: networks.filter(n => n && n.name).sort((a, b) =>
        Number(b.connected) - Number(a.connected) || Number(!!root.profiles[b.name]) - Number(!!root.profiles[a.name])
        || b.signalStrength - a.signalStrength)
    property string picked: ""
    readonly property var network: sorted.find(n => n.name === picked) ?? sorted[0] ?? null
    readonly property string ssid: network?.name ?? ""
    readonly property var saved: profiles[ssid] ?? null
    readonly property var accessPoints: bands[ssid] ?? []
    property var profiles: Object.create(null)
    property var bands: Object.create(null)
    property var security: Object.create(null)
    property var bandPicks: Object.create(null)
    property bool details: false
    property string passwordFor: ""
    property string error: ""
    property string forgetFor: ""
    property string backend: ""
    readonly property bool connecting: join.running || fallbackPending
    readonly property bool scanning: scan.running
    readonly property bool changing: forget.running || autoConnect.running || cleanup.running || tune.running
    readonly property bool backendBusy: writeBackend.running || settleBackend.running || readBackend.running

    property string attempt: ""
    property string attemptBand: ""
    property bool attemptKnown: false
    property bool attemptAutoOff: false
    property bool daemonJoin: false
    property bool fallbackPending: false
    property string password: ""

    function refresh(): void {
        if (!root.active || !root.device) return;
        if (!readBackend.running) readBackend.running = true;
        root.readNetworks();
    }
    function readNetworks(): void {
        if (root.active && root.device) {
            readAps.running = true;
            readProfiles.running = true;
        }
    }
    onActiveChanged: {
        if (active) refresh();
        else { passwordFor = ""; forgetFor = ""; }
    }
    onDeviceChanged: refresh()
    onNetworksChanged: if (active) refreshDelay.restart()
    onSsidChanged: {
        if (passwordFor !== ssid) passwordFor = "";
        if (forgetFor !== ssid) forgetFor = "";
    }

    function setBackend(value: string): void {
        if (root.backendBusy || value === root.backend) return;
        root.error = "";
        writeBackend.exec(["ryoku-host", "network", "wifi-backend", "set", value]);
    }
    function startScan(): void {
        if (root.enabled && !scan.running) scan.running = true;
    }
    function selectBand(band: string): void {
        const next = Object.assign(Object.create(null), root.bandPicks);
        next[root.ssid] = band;
        root.bandPicks = next;
    }
    function bandLabel(band: string): string { return band + " GHz"; }
    function chooseNetwork(value: string): void {
        root.error = "";
        root.picked = value;
    }
    function activate(): void {
        if (!root.network || root.connecting || root.changing) return;
        root.error = "";
        if (root.network.connected) {
            root.network.disconnect();
        } else if (root.saved || root.security[root.ssid] === "" || root.security[root.ssid] === "--") {
            root.beginJoin("");
        } else {
            root.passwordFor = root.ssid;
        }
    }
    function beginJoin(passphrase: string): void {
        if (!root.ssid || root.connecting || root.changing || (!passphrase && root.passwordFor === root.ssid)) return;
        root.error = "";
        root.attempt = root.ssid;
        const band = root.bandPicks[root.ssid];
        root.attemptBand = band === "5" ? "a" : band === "2.4" ? "bg" : "";
        root.attemptKnown = !passphrase && !!root.saved;
        root.attemptAutoOff = !!passphrase && root.saved?.auto === false;
        root.daemonJoin = !!passphrase;
        root.password = passphrase;
        if (passphrase) {
            join.command = ["ryoku-hub", "wifi", "connect", root.attempt];
        } else if (root.attemptKnown && !root.attemptBand) {
            join.command = ["nmcli", "connection", "up", "uuid", root.saved.uuids[0]];
        } else {
            join.command = ["nmcli", "device", "wifi", "connect", root.attempt];
        }
        join.stdinEnabled = true;
        join.running = true;
    }
    function fallbackJoin(): void {
        root.daemonJoin = false;
        join.command = ["sh", "-c", 's=$1; shift; for u; do nmcli connection delete uuid "$u" </dev/null >/dev/null 2>&1; done; exec nmcli --ask dev wifi connect "$s"',
            "sh", root.attempt].concat(root.profiles[root.attempt]?.uuids ?? []);
        join.stdinEnabled = true;
        join.running = true;
        root.fallbackPending = false;
    }
    function joined(code: int): void {
        if (root.daemonJoin && code === 3 && root.password) {
            root.fallbackPending = true;
            Qt.callLater(root.fallbackJoin);
            return;
        }
        root.password = "";
        if (code !== 0) {
            const auth = root.attemptKnown && root.security[root.attempt] !== "--" && /secret|supplicant|password/i.test(joinError.text);
            if (auth && root.active && root.ssid === root.attempt) root.passwordFor = root.attempt;
            root.error = auth ? Ui.I18n.tr("Wrong password, or a different network with the same name?") : Ui.I18n.tr("Connection failed");
            if (!root.attemptKnown && !root.daemonJoin) {
                cleanup.exec(["sh", "-c", 'nmcli -t -f UUID,TYPE connection show | while IFS=: read -r u t; do '
                    + '[ "$t" = 802-11-wireless ] && [ "$(nmcli -e no -g 802-11-wireless.ssid connection show uuid "$u")" = "$1" ] '
                    + '&& [ "$(nmcli -g 802-11-wireless.mode connection show uuid "$u")" != ap ] '
                    + '&& nmcli connection delete uuid "$u"; done; exit 0', "sh", root.attempt]);
            } else root.readNetworks();
            return;
        }
        root.passwordFor = "";
        const mods = [];
        if (root.attemptBand) mods.push("802-11-wireless.band", root.attemptBand);
        if (root.attemptAutoOff) mods.push("connection.autoconnect", "no");
        if (mods.length) {
            tune.exec(["sh", "-c", 's=$1; shift; for u in $(nmcli -t -f UUID,TYPE connection show --active | awk -F: \'$2 == "802-11-wireless" { print $1 }\'); do '
                + '[ "$(nmcli -e no -g 802-11-wireless.ssid connection show uuid "$u")" = "$s" ] && exec nmcli connection modify uuid "$u" "$@"; done',
                "sh", root.attempt].concat(mods));
        } else root.readNetworks();
    }
    function reconnect(value: bool): void {
        if (!root.saved || root.changing || root.connecting) return;
        root.error = "";
        autoConnect.exec(["sh", "-c", 'v=$1; shift; r=0; for u; do nmcli connection modify uuid "$u" connection.autoconnect "$v" || r=1; done; exit $r',
            "sh", value ? "yes" : "no"].concat(root.saved.uuids));
    }
    function forgetNetwork(): void {
        if (!root.saved || root.changing || root.connecting) return;
        if (root.forgetFor !== root.ssid) {
            root.forgetFor = root.ssid;
            forgetDelay.restart();
            return;
        }
        root.forgetFor = "";
        root.error = "";
        const cmd = ["nmcli", "connection", "delete"];
        for (const uuid of root.saved.uuids) cmd.push("uuid", uuid);
        forget.exec(cmd);
    }

    function fields(line: string): var {
        const out = [];
        let value = "";
        for (let i = 0; i < line.length; ++i) {
            const c = line[i];
            if (c === "\\" && (line[i + 1] === ":" || line[i + 1] === "\\")) value += line[++i];
            else if (c === ":") { out.push(value); value = ""; }
            else value += c;
        }
        out.push(value);
        return out;
    }
    function applyAps(data: string): void {
        const nextSecurity = Object.create(null);
        const nextBands = Object.create(null);
        for (const line of data.split("\n")) {
            const f = root.fields(line);
            if (!f[0] || f.length < 6) continue;
            nextSecurity[f[0]] = f[1];
            const mhz = parseInt(f[2], 10);
            if (!(mhz > 0)) continue;
            const band = mhz < 2500 ? "2.4" : mhz < 5925 ? "5" : "6";
            const ap = { band: band, bssid: f[3], strength: Number(f[4]), active: f[5] === "yes" };
            const list = nextBands[f[0]] ?? (nextBands[f[0]] = []);
            const at = list.findIndex(entry => entry.band === band);
            if (at < 0) list.push(ap);
            else if (ap.active || (!list[at].active && ap.strength > list[at].strength)) list[at] = ap;
        }
        for (const key of Object.keys(nextBands)) nextBands[key].sort((a, b) => Number(a.band) - Number(b.band));
        root.security = nextSecurity;
        root.bands = nextBands;
    }
    function applyProfiles(data: string): void {
        const rows = [];
        for (const line of data.split("\n")) {
            const f = line.split("\t");
            const name = f.slice(3).join("\t");
            if (f[0] && name) rows.push({ name: name, uuid: f[0], auto: f[1] === "yes", ts: Number(f[2]) || 0 });
        }
        rows.sort((a, b) => b.ts - a.ts);
        const next = Object.create(null);
        for (const row of rows) {
            const entry = next[row.name] ?? (next[row.name] = { auto: false, uuids: [] });
            entry.auto = entry.auto || row.auto;
            entry.uuids.push(row.uuid);
        }
        root.profiles = next;
    }

    property Binding scanner: Binding {
        target: root.device
        property: "scannerEnabled"
        when: root.active && root.device !== null && root.enabled
        value: true
    }
    property Timer refreshDelay: Timer { id: refreshDelay; interval: 1200; onTriggered: root.readNetworks() }
    property Timer forgetDelay: Timer { id: forgetDelay; interval: 3000; onTriggered: root.forgetFor = "" }
    property Timer settleBackend: Timer { id: settleBackend; interval: 1500; onTriggered: { root.refresh(); if (root.active) root.startScan(); } }
    property Process radio: Process { id: radio }
    function setEnabled(value: bool): void { if (!radio.running) radio.exec(["nmcli", "radio", "wifi", value ? "on" : "off"]); }
    property Process scan: Process {
        id: scan
        command: ["nmcli", "dev", "wifi", "rescan"]
        onExited: root.readNetworks()
    }
    property Process readBackend: Process {
        id: readBackend
        command: ["ryoku-host", "network", "wifi-backend", "get"]
        stdout: StdioCollector { onStreamFinished: {
            const value = text.trim();
            if (value === "iwd" || value === "wpa_supplicant") root.backend = value;
        } }
    }
    property Process writeBackend: Process {
        id: writeBackend
        onExited: code => {
            if (code !== 0) root.error = Ui.I18n.tr("Could not change the Wi-Fi backend.");
            settleBackend.restart();
        }
    }
    property Process readAps: Process {
        id: readAps
        environment: ({ LC_ALL: "C" })
        command: ["nmcli", "-t", "-f", "SSID,SECURITY,FREQ,BSSID,SIGNAL,ACTIVE", "dev", "wifi", "list", "--rescan", "no"]
        stdout: StdioCollector { onStreamFinished: root.applyAps(text) }
    }
    property Process readProfiles: Process {
        id: readProfiles
        environment: ({ LC_ALL: "C" })
        // Read the actual SSID, not the profile's display name. AP profiles are not joinable saved networks.
        command: ["sh", "-c", 'nmcli -t -f UUID,TYPE connection show | while IFS=: read -r u t; do '
            + '[ "$t" = 802-11-wireless ] || continue; '
            + 'nmcli -e no -g connection.autoconnect,connection.timestamp,802-11-wireless.mode,802-11-wireless.ssid connection show uuid "$u" '
            + '| { read -r a; read -r ts; read -r m; IFS= read -r s; [ "$m" = ap ] || printf "%s\\t%s\\t%s\\t%s\\n" "$u" "$a" "$ts" "$s"; }; done']
        stdout: StdioCollector { onStreamFinished: root.applyProfiles(text) }
    }
    property Process join: Process {
        id: join
        environment: ({ LC_ALL: "C" })
        stderr: StdioCollector { id: joinError }
        // Passing the secret over stdin keeps it out of the process list and nmcli history.
        onStarted: {
            if (root.password) write(root.password + "\n");
            if (!root.daemonJoin) root.password = "";
            stdinEnabled = false;
        }
        onExited: code => root.joined(code)
    }
    property Process cleanup: Process { id: cleanup; onExited: root.readNetworks() }
    property Process tune: Process { id: tune; onExited: root.readNetworks() }
    property Process forget: Process {
        id: forget
        onExited: code => { if (code !== 0) root.error = Ui.I18n.tr("Could not forget this network."); root.readNetworks(); }
    }
    property Process autoConnect: Process {
        id: autoConnect
        onExited: code => { if (code !== 0) root.error = Ui.I18n.tr("Could not change auto-connect."); root.readNetworks(); }
    }
}
