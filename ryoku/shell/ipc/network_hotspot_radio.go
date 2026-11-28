package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/godbus/dbus/v5"
)

const hotspotSupplicant = "fi.w1.wpa_supplicant1"

type hotspotChannel struct {
	Number uint32  `json:"number"`
	Widths []int32 `json:"widths"`
}

type hotspotDevice struct {
	Name       string                      `json:"name"`
	Idle       bool                        `json:"idle"`
	Supplicant bool                        `json:"supplicant"`
	SAE        bool                        `json:"sae"`
	Hidden     bool                        `json:"hidden"`
	Isolation  bool                        `json:"isolation"`
	Bands      []string                    `json:"bands"`
	Channels   map[string][]hotspotChannel  `json:"channels"`
	path       dbus.ObjectPath
	state      uint32
}

func (n *networkState) hotspotDevices(ctx context.Context, details bool) []hotspotDevice {
	const capAP, capFreqValid, cap2, cap5, cap6 = 0x40, 0x100, 0x200, 0x400, 0x800
	var paths []dbus.ObjectPath
	_ = n.obj(nmPath).CallWithContext(ctx, nmIface+".GetAllDevices", 0).Store(&paths)
	devices := make([]hotspotDevice, 0, 2)
	var version string
	if details {
		version = hotspotProp[string](ctx, n.obj(nmPath), nmIface, "Version")
	}
	for _, path := range paths {
		o := n.obj(path)
		if hotspotProp[uint32](ctx, o, nmDeviceIface, "DeviceType") != nmDeviceWifi {
			continue
		}
		state := hotspotProp[uint32](ctx, o, nmDeviceIface, "State")
		caps := hotspotProp[uint32](ctx, o, nmWirelessIface, "WirelessCapabilities")
		name := hotspotProp[string](ctx, o, nmDeviceIface, "Interface")
		if caps&capAP == 0 || state < 20 || !hotspotInterfaceName(name) {
			continue
		}
		dev := hotspotDevice{Name: name, Idle: state == 30, path: path, state: state}
		if details {
			// Detect the backend on this interface, not just whether a daemon
			// is installed: iwd silently ignores the channel/AP isolation
			// settings and does not implement hidden or WPA3 APs in NM.
			var wpaPath dbus.ObjectPath
			wpa := n.conn.Object(hotspotSupplicant, "/fi/w1/wpa_supplicant1")
			if wpa.CallWithContext(ctx, hotspotSupplicant+".GetInterface", dbus.FlagNoAutoStart, name).Store(&wpaPath) == nil {
				props := hotspotProp[map[string]dbus.Variant](ctx, n.conn.Object(hotspotSupplicant, wpaPath), hotspotSupplicant+".Interface", "Capabilities")
				keyMgmt, _ := props["KeyMgmt"].Value().([]string)
				dev.Supplicant = true
				dev.SAE = slices.Contains(keyMgmt, "sae")
				dev.Hidden = true
				dev.Isolation = hotspotVersionAtLeast(version, 1, 28)
				dev.Channels = hotspotDriverChannels(ctx, name, hotspotVersionAtLeast(version, 1, 50))
				if caps&capFreqValid != 0 && caps&cap2 != 0 && (len(dev.Channels) == 0 || len(dev.Channels["bg"]) != 0) {
					dev.Bands = append(dev.Bands, "bg")
				}
				if caps&capFreqValid != 0 && caps&cap5 != 0 && (len(dev.Channels) == 0 || len(dev.Channels["a"]) != 0) {
					dev.Bands = append(dev.Bands, "a")
				}
				if caps&capFreqValid != 0 && caps&cap6 != 0 && dev.SAE && hotspotVersionAtLeast(version, 1, 48) && len(dev.Channels["6GHz"]) > 0 {
					dev.Bands = append(dev.Bands, "6GHz")
				}
			}
		}
		devices = append(devices, dev)
	}
	return devices
}

func hotspotVersionAtLeast(version string, major, minor int) bool {
	var a, b int
	_, err := fmt.Sscanf(version, "%d.%d", &a, &b)
	return err == nil && (a > major || a == major && b >= minor)
}

func hotspotInterfaceName(name string) bool {
	return name != "" && name != "." && name != ".." && !strings.ContainsAny(name, "/\x00")
}

func chooseHotspotDevice(devices []hotspotDevice, name string) *hotspotDevice {
	var best *hotspotDevice
	for i := range devices {
		d := &devices[i]
		if name != "" {
			if d.Name == name {
				return d
			}
			continue
		}
		if best == nil || hotspotDeviceRank(d.state) > hotspotDeviceRank(best.state) {
			best = d
		}
	}
	return best
}

func hotspotDeviceRank(state uint32) int {
	if state == 30 {
		return 2 // choose an idle radio ahead of interrupting an uplink
	}
	if state > 30 && state <= 100 {
		return 1
	}
	return 0
}

func hotspotRadioChoice(dev *hotspotDevice, c hotspotConfig) bool {
	if c.Band == "" {
		return c.Channel == 0 && c.Width == 0
	}
	if dev == nil || !slices.Contains(dev.Bands, c.Band) {
		return false
	}
	if c.Channel == 0 {
		return c.Width == 0
	}
	for _, ch := range dev.Channels[c.Band] {
		if ch.Number == c.Channel {
			return c.Width == 0 || slices.Contains(ch.Widths, c.Width)
		}
	}
	return false
}

var hotspotWiphyLine = regexp.MustCompile(`(?m)^\s*wiphy ([0-9]+)\s*$`)
var hotspotChannelLine = regexp.MustCompile(`^\*\s+([0-9]+) MHz \[([0-9]+)\](.*)$`)

func hotspotDriverChannels(ctx context.Context, device string, width bool) map[string][]hotspotChannel {
	info, err := exec.CommandContext(ctx, "iw", "dev", device, "info").Output()
	if err != nil {
		return nil
	}
	match := hotspotWiphyLine.FindSubmatch(info)
	if match == nil {
		return nil
	}
	data, err := exec.CommandContext(ctx, "iw", "phy", "phy"+string(match[1]), "info").Output()
	if err != nil {
		return nil
	}
	return parseHotspotChannels(string(data), width)
}

type hotspotRawChannel struct {
	band  string
	num   uint32
	mhz   int
	flags string
	w40   bool
	w80   bool
}

// Only channels that permit initiating radiation are selectable here. DFS is
// intentionally left to automatic selection because AP readiness then depends
// on radar detection/CAC support in both the firmware and the supplicant.
func parseHotspotChannels(data string, width bool) map[string][]hotspotChannel {
	channels := make([]hotspotRawChannel, 0, 32)
	var w40, w80, heAP bool
	for line := range strings.SplitSeq(data, "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "Band ") {
			w40, w80, heAP = false, false, false
		}
		if strings.Contains(line, "HT20/HT40") {
			w40 = true
		}
		if strings.HasPrefix(line, "VHT Capabilities (") {
			w80 = true
		}
		if strings.HasPrefix(line, "HE Iftypes:") && strings.Contains(line, "AP") {
			heAP = true
		}
		m := hotspotChannelLine.FindStringSubmatch(line)
		if m == nil {
			continue
		}
		flags := strings.ToLower(m[3])
		if strings.Contains(flags, "disabled") || strings.Contains(flags, "no ir") || strings.Contains(flags, "radar detection") || strings.Contains(flags, "no 20mhz") {
			continue
		}
		mhz, _ := strconv.Atoi(m[1])
		num, _ := strconv.ParseUint(m[2], 10, 32)
		var band string
		switch {
		case mhz >= 2400 && mhz < 2500:
			band = "bg"
		case mhz >= 5000 && mhz < 5900:
			band = "a"
		case mhz >= 5925 && mhz <= 7125 && heAP:
			band = "6GHz"
		}
		if band != "" {
			channels = append(channels, hotspotRawChannel{band, uint32(num), mhz, flags, w40, w80})
		}
	}
	frequencies := make(map[int]string, len(channels))
	for _, ch := range channels {
		frequencies[ch.mhz] = ch.flags
	}
	result := make(map[string][]hotspotChannel, 3)
	for _, ch := range channels {
		o := hotspotChannel{Number: ch.num}
		if width {
			o.Widths = []int32{20}
			if ch.w40 {
				_, upper := frequencies[ch.mhz+20]
				_, lower := frequencies[ch.mhz-20]
				if (upper && !strings.Contains(ch.flags, "no ht40+")) || (lower && !strings.Contains(ch.flags, "no ht40-")) {
					o.Widths = append(o.Widths, 40)
				}
			}
			if ch.band == "a" && ch.w80 && hasHotspot80MHz(ch, frequencies) {
				o.Widths = append(o.Widths, 80)
			}
		}
		result[ch.band] = append(result[ch.band], o)
	}
	return result
}

func hasHotspot80MHz(ch hotspotRawChannel, frequencies map[int]string) bool {
	for _, first := range [...]uint32{36, 52, 100, 116, 132, 149, 165} {
		if ch.num < first || ch.num > first+12 {
			continue
		}
		start := 5000 + int(first)*5
		for i := range 4 {
			flags, ok := frequencies[start+i*20]
			if !ok || strings.Contains(flags, "no 80mhz") {
				return false
			}
		}
		return true
	}
	return false
}

type hotspotClient struct {
	MAC  string `json:"mac"`
	IP   string `json:"ip"`
	Name string `json:"name"`
}

func hotspotMAC(addr string) string {
	hw, err := net.ParseMAC(addr)
	if err != nil || len(hw) != 6 {
		return ""
	}
	return hw.String()
}

func parseHotspotStations(out string) ([]hotspotClient, bool) {
	stations := []hotspotClient{}
	mac := ""
	associated, authorized := "", ""
	commit := func() bool {
		if mac == "" || associated == "no" || authorized == "no" && associated == "" {
			return true
		}
		if associated != "yes" && authorized != "yes" {
			return false // the driver did not say whether this peer joined
		}
		stations = append(stations, hotspotClient{MAC: mac})
		return true
	}
	for line := range strings.SplitSeq(out, "\n") {
		fields := strings.Fields(line)
		if len(fields) < 2 {
			continue
		}
		switch fields[0] {
		case "Station":
			if !commit() {
				return nil, false
			}
			mac, associated, authorized = hotspotMAC(fields[1]), "", ""
			if mac == "" {
				return nil, false
			}
		case "associated:":
			associated = fields[1]
		case "authorized:":
			authorized = fields[1]
		}
	}
	if !commit() {
		return nil, false
	}
	return stations, true
}

func (n *networkState) hotspotClients(ctx context.Context, iface string) ([]hotspotClient, bool) {
	if !hotspotInterfaceName(iface) {
		return nil, false
	}
	out, err := exec.CommandContext(ctx, "iw", "dev", iface, "station", "dump").Output()
	if err != nil {
		return nil, false
	}
	clients, known := parseHotspotStations(string(out))
	if len(clients) == 0 {
		return clients, known
	}
	// DHCP/neighbor records enrich confirmed stations only. They never
	// create clients, because both tables outlive a Wi-Fi association.
	byMAC := make(map[string]*hotspotClient, len(clients))
	for i := range clients {
		byMAC[clients[i].MAC] = &clients[i]
	}
	leases, _ := os.ReadFile("/var/lib/NetworkManager/dnsmasq-" + iface + ".leases")
	addHotspotLeases(byMAC, string(leases), time.Now().Unix())
	neighbors, err := exec.CommandContext(ctx, "ip", "-j", "neigh", "show", "dev", iface).Output()
	if err == nil {
		var entries []struct {
			MAC   string   `json:"lladdr"`
			IP    string   `json:"dst"`
			State []string `json:"state"`
		}
		if json.Unmarshal(neighbors, &entries) == nil {
			for _, entry := range entries {
				client := byMAC[hotspotMAC(entry.MAC)]
				if client != nil && client.IP == "" && !slices.Contains(entry.State, "FAILED") && !slices.Contains(entry.State, "INCOMPLETE") {
					if ip, err := netip.ParseAddr(entry.IP); err == nil {
						client.IP = ip.String()
					}
				}
			}
		}
	}
	return clients, known
}

func addHotspotLeases(byMAC map[string]*hotspotClient, leases string, now int64) {
	for line := range strings.SplitSeq(leases, "\n") {
		fields := strings.Fields(line)
		if len(fields) < 4 {
			continue
		}
		client := byMAC[hotspotMAC(fields[1])]
		expires, err := strconv.ParseInt(fields[0], 10, 64)
		if client == nil || err != nil || (expires != 0 && expires <= now) {
			continue
		}
		if ip, err := netip.ParseAddr(fields[2]); err == nil {
			client.IP = ip.String()
			if fields[3] != "*" {
				client.Name = fields[3]
			}
		}
	}
}
