pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.modules.iris.prism.core
import Ryoku.Ui.Singletons as Ui
import "ryokuSettings/Singletons" as Ryoku

Singleton {
    id: root

    readonly property var page: ({ id: "connections", cluster: 3, title: "Connections", icon: "network_check" })
    readonly property bool active: GlobalStates.settingsOverlayOpen && PrismState.page === root.page.id
    readonly property var topic: Ryoku.NetworkTopic
    readonly property IrisNetworkWifi wifi: IrisNetworkWifi { active: root.active }
    readonly property IrisNetworkBluetooth bluetooth: IrisNetworkBluetooth { active: root.active }
    readonly property IrisNetworkHotspot hotspot: IrisNetworkHotspot { device: wifi.device?.name ?? ""; onDeviceChanged: if (root.active) refresh() }
    readonly property IrisNetworkPhone phone: IrisNetworkPhone {}
    readonly property IrisNetworkVpn vpn: IrisNetworkVpn { active: root.active }

    property bool wifiIpOpen: false
    property bool ethernetIpOpen: false
    property string ethernetChoice: ""
    property var ethernetProfiles: Object.create(null)
    property bool ethernetBusy: false
    property string ethernetError: ""
    readonly property var ethernet: topic.ethernet.find(d => d.device === ethernetChoice) ?? topic.ethernet[0] ?? null
    readonly property var usableProfiles: !ethernet ? [] : topic.ethernetProfiles.filter(p => !p.device || p.device === ethernet.device)
    readonly property var ethernetProfile: {
        const preferred = ethernet?.activeUuid || ethernetProfiles[ethernet?.device] || "";
        return usableProfiles.find(p => p.uuid === preferred) ?? usableProfiles[0] ?? null;
    }
    readonly property bool ethernetLinked: ethernet?.state === "connected" || ethernet?.state === "connecting"
    readonly property bool ethernetUsable: !!ethernet && ethernet.state !== "unplugged" && ethernet.state !== "unmanaged"
    property bool dnsBusy: false
    property bool customDns: false
    property var dnsDraft: undefined
    readonly property bool showCustomDns: topic.ready && (customDns || topic.dnsProvider === "custom")
    readonly property string dnsText: dnsDraft ?? (topic.dnsProvider === "custom" ? topic.dnsServers.join(", ") : "")
    property string dnsError: ""
    property string isolation: "checking"
    property string isolationError: ""
    readonly property bool isolated: isolation === "on" || isolation === "armed" || isolation === "blocked"

    onActiveChanged: {
        if (active) root.refresh();
        else {
            root.wifiIpOpen = false;
            root.ethernetIpOpen = false;
            root.customDns = false;
            root.dnsDraft = undefined;
        }
    }
    property Connections wifiSelection: Connections {
        target: root.wifi
        function onSsidChanged(): void { root.wifiIpOpen = false; }
    }

    function refresh(): void {
        if (!root.active) return;
        root.hotspot.refresh();
        root.phone.refresh();
        if (!readIsolation.running && !changeIsolation.running) readIsolation.running = true;
    }
    function chooseEthernet(value: string): void {
        root.ethernetChoice = value;
        root.ethernetIpOpen = false;
        root.ethernetError = "";
    }
    function ethernetStatus(): string {
        const d = root.ethernet;
        switch (d?.state ?? "") {
        case "connected": return [d.activeName, d.speed ? (d.speed >= 1000 ? d.speed / 1000 + " Gb/s" : d.speed + " Mb/s") : "", d.ip4].filter(s => s).join(" · ");
        case "connecting": return Ui.I18n.tr("Connecting...");
        case "unplugged": return Ui.I18n.tr("No cable");
        case "unmanaged": return Ui.I18n.tr("Not managed by NetworkManager");
        default: return Ui.I18n.tr("Cable in, not connected");
        }
    }
    function ethernetAction(disconnect: bool, uuid: string): void {
        if (!root.ethernetUsable || root.ethernetBusy || !root.topic.ready) return;
        root.ethernetBusy = true;
        root.ethernetError = "";
        const done = (ok, why) => {
            root.ethernetBusy = false;
            if (!ok) root.ethernetError = why || Ui.I18n.tr("The Ethernet change failed.");
        };
        if (disconnect) root.topic.ethernetDisconnect(root.ethernet.device, done);
        else root.topic.ethernetConnect(root.ethernet.device, uuid, done);
    }
    function selectEthernetProfile(uuid: string): void {
        if (root.ethernetLinked) {
            if (uuid !== root.ethernet.activeUuid) root.ethernetAction(false, uuid);
            return;
        }
        const next = Object.assign(Object.create(null), root.ethernetProfiles);
        next[root.ethernet.device] = uuid;
        root.ethernetProfiles = next;
    }
    function ethernetAuto(value: bool): void {
        if (!root.topic.ready || root.ethernetBusy || !root.ethernetProfile) return;
        root.ethernetBusy = true;
        root.ethernetError = "";
        root.topic.ethernetSetAutoconnect(root.ethernetProfile.uuid, value, (ok, why) => {
            root.ethernetBusy = false;
            if (!ok) root.ethernetError = why || Ui.I18n.tr("Could not change auto-connect.");
        });
    }
    function applyDns(provider: string, servers: var): void {
        if (!root.topic.ready || root.dnsBusy) return;
        root.dnsError = "";
        root.dnsBusy = true;
        root.topic.setDns(provider, servers, (ok, why) => {
            root.dnsBusy = false;
            if (ok) { root.customDns = false; root.dnsDraft = undefined; }
            else root.dnsError = why || Ui.I18n.tr("Could not change the DNS servers.");
        });
    }
    function chooseDns(value: string): void {
        root.customDns = value === "custom";
        root.dnsError = "";
        if (!root.customDns) root.dnsDraft = undefined;
        if (!root.customDns && value !== root.topic.dnsProvider) root.applyDns(value, []);
    }
    function isolationAction(): void {
        if (readIsolation.running || changeIsolation.running) return;
        if (root.isolation === "unknown") { readIsolation.running = true; return; }
        root.isolationError = "";
        changeIsolation.exec(["ryoku-host", "network", "kill", root.isolated ? "off" : "on"]);
    }
    property Process readIsolation: Process {
        id: readIsolation
        command: ["ryoku-host", "network", "kill", "status"]
        stdout: StdioCollector { id: isolationStatus }
        onExited: code => {
            const value = isolationStatus.text.trim();
            if (code === 0 && ["on", "off", "armed", "blocked"].includes(value)) root.isolation = value;
            else {
                root.isolation = "unknown";
                root.isolationError = Ui.I18n.tr("Could not read the network kill switch.");
            }
        }
    }
    property Process changeIsolation: Process {
        id: changeIsolation
        onExited: code => {
            if (code !== 0) root.isolationError = Ui.I18n.tr("Could not change the network kill switch.");
            readIsolation.running = true;
        }
    }

    function row(group: string, key: string, label: string, kind: string, options: var): var {
        const glyphs = { "Wi-Fi": "wifi", "Bluetooth": "bluetooth", "Ethernet": "lan", "VPN": "vpn_lock", "DNS": "dns" };
        // Preserve getters for values that change without rebuilding the page's row model.
        const spec = { section: root.page.id, group: group, path: "ryoku.connections." + key, label: label, kind: kind, glyph: glyphs[group] };
        for (const key of Object.keys(options)) Object.defineProperty(spec, key, Object.getOwnPropertyDescriptor(options, key));
        return spec;
    }
    function wifiRow(key: string, label: string, kind: string, options: var): var {
        const spec = root.row("Wi-Fi", "wifi." + key, label, kind, options);
        if (!spec.showIf) spec.showIf = () => !!root.wifi.device;
        return spec;
    }
    function btRow(key: string, label: string, kind: string, options: var): var {
        const spec = root.row("Bluetooth", "bluetooth." + key, label, kind, options);
        if (!spec.showIf) spec.showIf = () => root.bluetooth.available;
        return spec;
    }
    function ethRow(key: string, label: string, kind: string, options: var): var {
        const spec = root.row("Ethernet", "ethernet." + key, label, kind, options);
        if (!spec.showIf) spec.showIf = () => root.topic.ready && !!root.ethernet;
        if (!spec.locked) spec.locked = () => root.ethernetBusy;
        return spec;
    }
    function vpnRow(key: string, label: string, kind: string, options: var): var {
        const spec = root.row("VPN", "vpn." + key, label, kind, options);
        if (!spec.showIf) spec.showIf = () => root.topic.ready;
        if (!spec.locked) spec.locked = () => root.vpn.busy;
        return spec;
    }
    function dnsRow(key: string, label: string, kind: string, options: var): var {
        const spec = root.row("DNS", "dns." + key, label, kind, options);
        if (!spec.showIf) spec.showIf = () => root.topic.ready;
        if (!spec.locked) spec.locked = () => root.dnsBusy;
        return spec;
    }
    function ipEditor(uuid: var, tunnel: bool): var {
        return { fullWidth: true, searchable: false, view: Qt.resolvedUrl("IrisNetworkIpEditor.qml"), ipUuid: uuid, tunnel: tunnel };
    }
    function peerRow(key: string, label: string, placeholder: string): var {
        return root.vpnRow("peer." + key, label, "text", { part: "WireGuard peer", placeholder: placeholder,
            showIf: () => root.topic.ready && !!root.vpn.peer, state: () => root.vpn[key], set: value => root.vpn[key] = value });
    }
    function serverWords(text: string): var { return text.split(/[\s,]+/).filter(s => s); }

    readonly property var coreRows: [
        root.wifiRow("power", "Wi-Fi radio", "switch", { state: () => wifi.enabled, set: value => wifi.setEnabled(value) }),
        root.wifiRow("scan", "Nearby networks", "action", { button: "Scan", run: () => wifi.startScan(), locked: () => !wifi.enabled || wifi.scanning,
            note: () => !wifi.enabled ? Ui.I18n.tr("Wi-Fi is off") : wifi.scanning ? Ui.I18n.tr("Scanning…") : wifi.sorted.length ? "" : Ui.I18n.tr("No networks in range"), keywords: ["rescan", "wireless", "ssid"] }),
        root.wifiRow("network", "Network", "choice", { showIf: () => wifi.enabled && wifi.sorted.length > 0, state: () => wifi.ssid,
            set: value => wifi.chooseNetwork(value), locked: () => wifi.connecting || wifi.changing,
            get choices() { return wifi.sorted.map(n => ({ value: n.name,
                label: [n.name, n.connected ? Ui.I18n.tr("Connected") : wifi.profiles[n.name] ? Ui.I18n.tr("Saved") : "",
                        Math.round((n.signalStrength ?? 0) * 100) + "%"].filter(s => s).join(" · ") })); } }),
        root.wifiRow("activate", "Network connection", "action", { showIf: () => wifi.enabled && !!wifi.network,
            locked: () => wifi.connecting || wifi.changing || !!wifi.passwordFor, run: () => wifi.activate(),
            get button() { return wifi.connecting ? "Connecting…" : wifi.network?.connected ? "Disconnect" : "Connect"; },
            note: () => wifi.error, get description() { return wifi.ssid; } }),
        root.wifiRow("password", "Join a secured network", "list", { fullWidth: true, searchable: false, view: Qt.resolvedUrl("IrisNetworkSecret.qml"),
            showIf: () => wifi.enabled && !!wifi.ssid && wifi.passwordFor === wifi.ssid, locked: () => wifi.connecting || wifi.changing,
            get placeholder() { return wifi.saved ? "New password" : "Password"; },
            get description() { return wifi.saved ? "A new password replaces the saved one." : ""; },
            submit: value => wifi.beginJoin(value), cancel: () => { wifi.passwordFor = ""; wifi.error = ""; } }),
        root.wifiRow("details", "Access point details", "switch", { showIf: () => wifi.enabled && !!wifi.network, state: () => wifi.details,
            set: value => wifi.details = value, note: () => wifi.details ? wifi.accessPoints.map(ap => wifi.bandLabel(ap.band) + " · " + ap.bssid + (ap.active ? " · " + Ui.I18n.tr("Connected") : "")).join("  /  ") : "" }),
        root.wifiRow("band", "Preferred band", "choice", { showIf: () => wifi.enabled && wifi.accessPoints.length > 1,
            locked: () => wifi.connecting || wifi.changing, state: () => wifi.bandPicks[wifi.ssid] ?? "", set: value => wifi.selectBand(value),
            get choices() { return [{ value: "", label: "Automatic" }].concat(wifi.accessPoints.map(ap => ({ value: ap.band, label: wifi.bandLabel(ap.band) }))); },
            description: "NetworkManager can pin 2.4 GHz and 5 GHz while still roaming between access points." }),
        root.wifiRow("autoconnect", "Auto-reconnect", "switch", { showIf: () => wifi.enabled && !!wifi.saved, locked: () => wifi.changing || wifi.connecting,
            state: () => wifi.saved?.auto === true, set: value => wifi.reconnect(value) }),
        root.wifiRow("ip", "Saved network IP settings", "action", { showIf: () => wifi.enabled && !!wifi.saved,
            get button() { return root.wifiIpOpen ? "Close" : "Edit"; }, run: () => root.wifiIpOpen = !root.wifiIpOpen }),
        root.wifiRow("ip.editor", "IPv4 configuration", "list", Object.assign(root.ipEditor(() => wifi.saved?.uuids?.[0] ?? "", false),
            { showIf: () => wifi.enabled && !!wifi.saved && root.wifiIpOpen })),
        root.wifiRow("forget", "Forget saved network", "action", { showIf: () => wifi.enabled && !!wifi.saved, locked: () => wifi.changing || wifi.connecting,
            get button() { return wifi.forgetFor === wifi.ssid ? "Confirm · Forget" : "Forget"; }, run: () => wifi.forgetNetwork() }),
        root.wifiRow("backend", "Wi-Fi backend", "choice", { showIf: () => !!wifi.device && !!wifi.backend,
            state: () => wifi.backend, set: value => wifi.setBackend(value), locked: () => wifi.backendBusy || wifi.connecting || wifi.changing,
            choices: [{ value: "iwd", label: "iwd" }, { value: "wpa_supplicant", label: "wpa_supplicant" }],
            description: "The networking service restarts when the backend changes.", note: () => wifi.error, keywords: ["NetworkManager", "WPA3"] }),
        root.wifiRow("hotspot.enabled", "Wi-Fi hotspot", "switch", { part: "Hotspot", state: () => hotspot.enabled, set: value => hotspot.setEnabled(value),
            locked: () => hotspot.busy, note: () => hotspot.error, keywords: ["tether", "access point", "share internet"] }),
        root.wifiRow("hotspot.name", "Network name", "text", { part: "Hotspot", state: () => hotspot.name,
            set: value => hotspot.setName(value), locked: () => hotspot.busy }),
        root.wifiRow("hotspot.password", "Hotspot password", "list", { part: "Hotspot", fullWidth: true, view: Qt.resolvedUrl("IrisNetworkSecret.qml"),
            minimum: 8, maximum: 64, button: "Save", description: "Use at least 8 characters. Starting a hotspot without a password generates one.",
            secret: () => hotspot.password, submit: value => hotspot.setPassword(value), locked: () => hotspot.busy }),
        root.btRow("power", "Bluetooth radio", "switch", { showIf: () => !!bluetooth.adapter || bluetooth.softBlocked,
            state: () => bluetooth.enabled, set: value => bluetooth.setEnabled(value), locked: () => bluetooth.hardBlocked || bluetooth.powerBusy,
            note: () => bluetooth.error || (bluetooth.softBlocked ? Ui.I18n.tr("The radio is software blocked; the toggle unblocks it.") : "") }),
        root.btRow("blocked", "Bluetooth radio", "info", { showIf: () => bluetooth.hardBlocked, state: () => Ui.I18n.tr("Blocked"),
            description: "The radio is off at the hardware level." }),
        root.btRow("service", "Bluetooth service", "action", { showIf: () => bluetooth.available && !bluetooth.adapter && !bluetooth.blocked,
            button: "Start service", run: () => bluetooth.startService(), locked: () => bluetooth.serviceBusy, note: () => bluetooth.error,
            description: "Start the system Bluetooth service to use the adapter." }),
        root.btRow("scan", "Discover nearby devices", "action", { showIf: () => bluetooth.enabled,
            get button() { return bluetooth.discovering ? "Stop scan" : "Scan"; }, run: () => bluetooth.toggleScan(), locked: () => bluetooth.pairBusy,
            note: () => bluetooth.discovering ? Ui.I18n.tr("Scanning…") : bluetooth.devices.length ? "" : Ui.I18n.tr("No devices yet") }),
        root.btRow("device", "Bluetooth device", "choice", { showIf: () => bluetooth.enabled && bluetooth.devices.length > 0,
            state: () => bluetooth.selected?.address ?? "", set: value => { bluetooth.picked = value; bluetooth.error = ""; },
            locked: () => bluetooth.pairBusy, get choices() { return bluetooth.devices.map(d => ({ value: d.address, label: d.name || d.address })); } }),
        root.btRow("pair", "Device connection", "action", { showIf: () => bluetooth.enabled && !!bluetooth.selected,
            get button() { return bluetooth.pairBusy ? "Working..." : bluetooth.selected?.connected ? "Disconnect" : bluetooth.selected?.paired ? "Connect" : "Pair"; },
            run: () => bluetooth.activate(), locked: () => bluetooth.pairBusy, note: () => bluetooth.error || bluetooth.deviceStatus(bluetooth.selected),
            keywords: ["pair", "connect", "battery"] }),
        root.btRow("mic", "Bluetooth microphone", "switch", { state: () => bluetooth.micEnabled, set: value => bluetooth.setMic(value),
            locked: () => !bluetooth.micKnown || bluetooth.micBusy, note: () => !bluetooth.micKnown ? Ui.I18n.tr("WirePlumber microphone setting unavailable") : bluetooth.error,
            description: "Allow Bluetooth headsets to switch into microphone mode." }),
        root.ethRow("adapter", "Wired adapter", "choice", { state: () => root.ethernet?.device ?? "", set: value => root.chooseEthernet(value),
            get choices() { return root.topic.ethernet.map(d => ({ value: d.device, label: d.device })); } }),
        root.ethRow("connection", "Wired connection", "action", { locked: () => root.ethernetBusy || !root.ethernetUsable,
            get button() { return root.ethernetBusy ? "Working..." : root.ethernetLinked ? "Disconnect" : "Connect"; },
            get description() { return root.ethernetStatus(); }, note: () => root.ethernetError,
            run: () => root.ethernetAction(root.ethernetLinked, root.ethernetProfile?.uuid ?? "") }),
        root.ethRow("profile", "Profile", "choice", { showIf: () => root.topic.ready && !!root.ethernet && root.usableProfiles.length > 1,
            state: () => root.ethernetProfile?.uuid ?? "", set: value => root.selectEthernetProfile(value),
            get choices() { return root.usableProfiles.map(p => ({ value: p.uuid, label: p.name })); },
            get description() { return root.ethernetLinked ? "Picking another switches the adapter to it." : "The saved profile Connect uses."; } }),
        root.ethRow("autoconnect", "Auto-connect", "switch", { showIf: () => root.topic.ready && !!root.ethernetProfile,
            state: () => root.ethernetProfile?.autoconnect === true, set: value => root.ethernetAuto(value) }),
        root.ethRow("ip", "Profile IP settings", "action", { showIf: () => root.topic.ready && !!root.ethernetProfile,
            get button() { return root.ethernetIpOpen ? "Close" : "Edit"; }, run: () => root.ethernetIpOpen = !root.ethernetIpOpen }),
        root.ethRow("ip.editor", "IPv4 configuration", "list", Object.assign(root.ipEditor(() => root.ethernetProfile?.uuid ?? "", false),
            { showIf: () => root.topic.ready && !!root.ethernetProfile && root.ethernetIpOpen })),
        root.vpnRow("import", "Add a WireGuard tunnel", "list", { view: Qt.resolvedUrl("IrisNetworkImport.qml"), fullWidth: true,
            description: "Import the .conf file your VPN provider gives you. It starts switched off.", importFile: path => vpn.importFile(path), note: () => vpn.error }),
        root.vpnRow("profile", "VPN profile", "choice", { showIf: () => root.topic.ready && !!vpn.selected,
            state: () => vpn.uuid, set: value => { vpn.chosen = value; vpn.error = ""; vpn.notice = ""; },
            get choices() { return vpn.profiles.map(p => ({ value: p.uuid, label: vpn.label(p) })); } }),
        root.vpnRow("connection", "VPN connection", "switch", { showIf: () => root.topic.ready && !!vpn.selected,
            state: () => vpn.selected?.active === true, set: value => vpn.connect(value),
            note: () => vpn.error || vpn.state(vpn.selected) }),
        root.vpnRow("details", "Profile settings", "action", { showIf: () => root.topic.ready && !!vpn.selected,
            get button() { return vpn.opened ? "Close" : "Edit"; }, run: () => vpn.toggleDetails(), note: () => vpn.error || vpn.notice }),
        root.vpnRow("autoconnect", "Auto-connect", "switch", { showIf: () => root.topic.ready && vpn.hasDetails,
            state: () => vpn.info?.autoconnect === true, set: value => vpn.setAutoconnect(value), description: "Connect on its own whenever the network is up." }),
        root.vpnRow("plugin", "VPN plugin", "info", { showIf: () => root.topic.ready && vpn.hasDetails && !vpn.wireguard,
            state: () => vpn.info?.service ?? "", note: () => [vpn.info?.data?.remote || vpn.info?.data?.gateway, vpn.info?.data?.username || vpn.info?.data?.user].filter(s => s).join(" · ") }),
        root.vpnRow("interface", "WireGuard interface", "info", { showIf: () => root.topic.ready && vpn.wireguard,
            state: () => vpn.info?.interface ?? "", note: () => vpn.traffic || (vpn.info?.listenPort ? Ui.I18n.tr("port %1").arg(vpn.info.listenPort) : "") }),
        root.peerRow("name", "Tunnel name", ""), root.peerRow("endpoint", "Endpoint", "vpn.example.com:51820"),
        root.peerRow("allowed", "Allowed IPs", "0.0.0.0/0, ::/0"), root.peerRow("keepalive", "Keepalive (seconds)", "off"),
        root.vpnRow("peer.save", "Save peer changes", "action", { part: "WireGuard peer", showIf: () => root.topic.ready && !!vpn.peer,
            locked: () => vpn.busy || !vpn.name.trim(), button: "Save", run: () => vpn.save(), note: () => vpn.error || vpn.notice,
            get description() { const count = vpn.info?.peers?.length ?? 0; return count > 1 ? Ui.I18n.tr("This tunnel has %1 peers; the first is shown. Open the .conf to change the others.").arg(count) : ""; } }),
        root.vpnRow("ip", "Tunnel address and DNS", "list", Object.assign(root.ipEditor(() => vpn.uuid, true), { showIf: () => root.topic.ready && vpn.wireguard })),
        root.vpnRow("export", "WireGuard configuration", "action", { showIf: () => root.topic.ready && vpn.wireguard,
            button: "Open .conf", run: () => vpn.openConf(), description: "The configuration contains the private key and is exported to a private folder." }),
        root.vpnRow("replace", "Reload configuration", "action", { showIf: () => root.topic.ready && vpn.wireguard && !!vpn.exportPath,
            button: "Load changes", run: () => vpn.replace(), note: () => vpn.exportPath }),
        root.vpnRow("delete", "Remove tunnel", "action", { showIf: () => root.topic.ready && vpn.wireguard,
            get button() { return vpn.removeArmed ? "Confirm · Remove" : "Remove"; }, run: () => vpn.remove(), description: "Deletes it from this machine." }),
        root.dnsRow("provider", "DNS provider", "choice", { state: () => root.customDns ? "custom" : root.topic.dnsProvider, set: value => root.chooseDns(value),
            choices: [{ value: "dhcp", label: "DHCP" }, { value: "cloudflare", label: "Cloudflare" }, { value: "google", label: "Google" }, { value: "custom", label: "Custom" }],
            description: "DHCP uses the servers the network hands out.", note: () => root.dnsError, keywords: ["resolver", "name server"] }),
        root.dnsRow("servers", "Custom servers", "text", { showIf: () => root.showCustomDns,
            state: () => root.dnsText, placeholder: "1.1.1.1, 9.9.9.9", set: value => root.dnsDraft = value,
            description: "IPv4 or IPv6 addresses separated by spaces or commas." }),
        root.dnsRow("apply", "Apply custom servers", "action", { showIf: () => root.showCustomDns,
            locked: () => root.dnsBusy || !root.serverWords(root.dnsText).length, button: "Apply",
            run: () => root.applyDns("custom", root.serverWords(root.dnsText)) }),
        root.dnsRow("status", "DNS servers in use", "info", { state: () => root.dnsBusy ? Ui.I18n.tr("Applying...") : root.topic.dnsServers.length ? "" : Ui.I18n.tr("DHCP"),
            note: () => root.topic.dnsServers.join("  ·  ") }),
        root.dnsRow("isolation", "Internet kill switch", "action", { part: "Network isolation", searchable: false,
            showIf: () => root.topic.ready || root.isolated || root.isolation === "off", locked: () => readIsolation.running || changeIsolation.running || root.isolation === "checking",
            get button() { return changeIsolation.running ? "Working..." : root.isolated ? "Restore" : root.isolation === "off" ? "Isolate" : "Refresh"; },
            get description() { return root.isolation === "armed" ? "Firewall repair required before this machine is safe."
                : root.isolation === "blocked" ? "Traffic is blocked but the boot guard is not armed."
                : "Blocks Wi-Fi, Ethernet, VPN, LAN and IPv4/IPv6. It also severs SSH."; },
            note: () => root.isolationError || (root.isolation === "off" ? Ui.I18n.tr("Use ISOLATE from the physical machine; every remote connection is cut immediately.") : ""),
            run: () => root.isolationAction(), keywords: ["firewall", "disconnect", "offline"] })
    ]
    readonly property var rows: root.coreRows.concat(root.phone.rows)
}
