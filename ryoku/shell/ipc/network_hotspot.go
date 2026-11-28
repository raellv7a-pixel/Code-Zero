package main

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"slices"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/godbus/dbus/v5"
)

const (
	hotspotID       = "RyokuHotspot"
	hotspotOwnerKey = "ryoku.hotspot.owner"
	hotspotBootKey  = "ryoku.hotspot.boot"
	hotspotWiFi     = "802-11-wireless"
	hotspotSecurity = "802-11-wireless-security"
	hotspotAuth     = dbus.FlagAllowInteractiveAuthorization
	hotspotUnitLink = "/usr/lib/systemd/system/NetworkManager.service.wants/ryoku-hotspot-boot.service"
)

type hotspotSettings = map[string]map[string]dbus.Variant

type hotspotProfile struct {
	path     dbus.ObjectPath
	settings hotspotSettings
	version  uint64
}

type hotspotConfig struct {
	SSID      string `json:"ssid"`
	Interface string `json:"interface"`
	Band      string `json:"band"`
	Channel   uint32 `json:"channel"`
	Width     int32  `json:"width"`
	Security  string `json:"security"`
	Hidden    bool   `json:"hidden"`
	Isolation int32  `json:"isolation"`
	Boot      bool   `json:"boot"`
}

type hotspotChange struct {
	Action    string  `json:"action"`
	UUID      string  `json:"uuid"`
	Revision  string  `json:"revision"`
	Password  string  `json:"password"`
	SSID      *string `json:"ssid"`
	Interface *string `json:"interface"`
	Band      *string `json:"band"`
	Channel   *uint32 `json:"channel"`
	Width     *int32  `json:"width"`
	Security  *string `json:"security"`
	Hidden    *bool   `json:"hidden"`
	Isolation *int32  `json:"isolation"`
	Boot      *bool   `json:"boot"`
}

type hotspotCandidate struct {
	UUID string `json:"uuid"`
	ID   string `json:"id"`
	SSID string `json:"ssid"`
}

type hotspotStatus struct {
	hotspotConfig
	UUID          string             `json:"uuid"`
	Revision      string             `json:"revision"`
	State         string             `json:"state"`
	ActiveDevice  string             `json:"activeDevice"`
	Issue         string             `json:"issue"`
	Radio         bool               `json:"radio"`
	SystemBoot    bool               `json:"systemBoot"`
	QRAvailable   bool               `json:"qrAvailable"`
	Candidates    []hotspotCandidate `json:"candidates"`
	Devices       []hotspotDevice    `json:"devices"`
	ClientsKnown  bool               `json:"clientsKnown"`
	Clients       []hotspotClient    `json:"clients"`
}

func (n *networkState) registerHotspotCalls(d *daemon) {
	// Styles use the same writer. In particular, concurrent first starts must
	// not create a pair of profiles with the same fixed connection ID.
	var writer sync.Mutex
	d.registerCall("network.hotspotGet", func(raw json.RawMessage) (any, error) {
		var args struct {
			Details bool `json:"details"`
		}
		if err := json.Unmarshal(raw, &args); err != nil {
			return nil, err
		}
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		return n.hotspotStatus(ctx, args.Details)
	})
	d.registerCall("network.hotspotChange", func(raw json.RawMessage) (any, error) {
		var change hotspotChange
		if err := json.Unmarshal(raw, &change); err != nil {
			return nil, errors.New("Invalid hotspot settings.")
		}
		writer.Lock()
		defer writer.Unlock()
		ctx, cancel := context.WithTimeout(context.Background(), 42*time.Second)
		defer cancel()
		return nil, n.changeHotspot(ctx, change)
	})
	d.registerCall("network.hotspotShare", func(raw json.RawMessage) (any, error) {
		var args struct {
			UUID string `json:"uuid"`
			QR   bool   `json:"qr"`
		}
		if err := json.Unmarshal(raw, &args); err != nil {
			return nil, err
		}
		ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
		defer cancel()
		return n.hotspotShare(ctx, args.UUID, args.QR)
	})
}

func hotspotValue[T any](s hotspotSettings, group, key string) (result T) {
	result, _ = s[group][key].Value().(T)
	return result
}

func (p hotspotProfile) uuid() string { return hotspotValue[string](p.settings, "connection", "uuid") }
func (p hotspotProfile) id() string { return hotspotValue[string](p.settings, "connection", "id") }
func (p hotspotProfile) owned() bool {
	return hotspotValue[map[string]string](p.settings, "user", "data")[hotspotOwnerKey] == "1"
}

func (p hotspotProfile) config() hotspotConfig {
	s := p.settings
	c := hotspotConfig{
		SSID:      string(hotspotValue[[]byte](s, hotspotWiFi, "ssid")),
		Interface: hotspotValue[string](s, "connection", "interface-name"),
		Band:      hotspotValue[string](s, hotspotWiFi, "band"),
		Channel:   hotspotValue[uint32](s, hotspotWiFi, "channel"),
		Width:     hotspotValue[int32](s, hotspotWiFi, "channel-width"),
		Security:  hotspotValue[string](s, hotspotSecurity, "key-mgmt"),
		Hidden:    hotspotValue[bool](s, hotspotWiFi, "hidden"),
		Isolation: -1,
		Boot:      hotspotBootOptedIn(s),
	}
	if v, ok := s[hotspotWiFi]["ap-isolation"]; ok {
		c.Isolation, _ = v.Value().(int32)
	}
	return c
}

// We recognize the two historical names only as adoption candidates. Even a
// same-name client profile must never be activated, rewritten, or deleted here.
func (p hotspotProfile) compatible() bool {
	s := p.settings
	security := hotspotValue[string](s, hotspotSecurity, "key-mgmt")
	return p.uuid() != "" && hotspotValue[string](s, "connection", "type") == hotspotWiFi &&
		hotspotValue[string](s, hotspotWiFi, "mode") == "ap" &&
		hotspotValue[string](s, "ipv4", "method") == "shared" &&
		(security == "wpa-psk" || security == "sae")
}

func hotspotBootOptedIn(s hotspotSettings) bool {
	auto := true // NetworkManager defaults to autoconnect when absent.
	if v, ok := s["connection"]["autoconnect"]; ok {
		auto, _ = v.Value().(bool)
	}
	return auto && hotspotValue[map[string]string](s, "user", "data")[hotspotBootKey] == "1" &&
		len(hotspotValue[[]string](s, "connection", "permissions")) == 0 &&
		hotspotValue[uint32](s, hotspotSecurity, "psk-flags") == 0
}

func classifyHotspotProfiles(profiles []hotspotProfile) (*hotspotProfile, []hotspotCandidate, string) {
	var canonical *hotspotProfile
	candidates := []hotspotCandidate{}
	for i := range profiles {
		p := &profiles[i]
		if p.id() != hotspotID {
			continue
		}
		if canonical != nil {
			return nil, nil, "Multiple NetworkManager profiles use the name RyokuHotspot. No profile was changed."
		}
		canonical = p
	}
	if canonical != nil {
		if !canonical.compatible() {
			return nil, nil, "The name RyokuHotspot is already used by an incompatible profile. No profile was changed."
		}
		if canonical.owned() {
			return canonical, nil, ""
		}
		profiles = []hotspotProfile{*canonical}
	}
	for _, p := range profiles {
		if p.compatible() && (p.id() == hotspotID || p.id() == "Hotspot") && !p.owned() {
			candidates = append(candidates, hotspotCandidate{p.uuid(), p.id(), p.config().SSID})
		}
	}
	return nil, candidates, ""
}

func (n *networkState) hotspotProfiles(ctx context.Context) ([]hotspotProfile, error) {
	var paths []dbus.ObjectPath
	if err := n.obj(nmSettingsPath).CallWithContext(ctx, nmSettingsIface+".ListConnections", 0).Store(&paths); err != nil {
		return nil, errors.New("NetworkManager hotspot profiles are unavailable.")
	}
	profiles := make([]hotspotProfile, 0, 2)
	for _, path := range paths {
		o := n.obj(path)
		// Read a version before the settings when NetworkManager exposes it,
		// so a concurrent edit fails Update2 instead of overwriting it.
		version := hotspotProp[uint64](ctx, o, nmSettConnIface, "VersionId")
		var settings hotspotSettings
		if err := o.CallWithContext(ctx, nmSettConnIface+".GetSettings", 0).Store(&settings); err != nil {
			return nil, errors.New("Could not read the current NetworkManager profiles. Try again.")
		}
		p := hotspotProfile{path: path, settings: settings}
		if p.id() == hotspotID || p.id() == "Hotspot" {
			p.version = version
			profiles = append(profiles, p)
		}
	}
	return profiles, nil
}

func hotspotProp[T any](ctx context.Context, obj dbus.BusObject, iface, key string) (res T) {
	var v dbus.Variant
	if obj.CallWithContext(ctx, nmPropsIface+".Get", dbus.FlagNoAutoStart, iface, key).Store(&v) == nil {
		res, _ = v.Value().(T)
	}
	return res
}

func (n *networkState) hotspotLive(ctx context.Context, profile *hotspotProfile) (path, device dbus.ObjectPath, state string) {
	state = "off"
	if profile == nil {
		return
	}
	for _, active := range hotspotProp[[]dbus.ObjectPath](ctx, n.obj(nmPath), nmIface, "ActiveConnections") {
		o := n.obj(active)
		if hotspotProp[dbus.ObjectPath](ctx, o, nmActiveIface, "Connection") != profile.path {
			continue
		}
		devices := hotspotProp[[]dbus.ObjectPath](ctx, o, nmActiveIface, "Devices")
		if len(devices) != 1 {
			continue
		}
		switch hotspotProp[uint32](ctx, o, nmActiveIface, "State") {
		case 1:
			return active, devices[0], "starting"
		case 2:
			if hotspotProp[uint32](ctx, n.obj(devices[0]), nmWirelessIface, "Mode") == 3 {
				return active, devices[0], "on"
			}
			return active, devices[0], "starting"
		case 3:
			return active, devices[0], "stopping"
		}
	}
	return
}

func hotspotSystemBoot() bool {
	if _, err := os.Stat("/run/systemd/system"); err != nil {
		return false
	}
	_, err := os.Stat(hotspotUnitLink)
	return err == nil
}

func (n *networkState) hotspotStatus(ctx context.Context, details bool) (hotspotStatus, error) {
	status := hotspotStatus{hotspotConfig: hotspotConfig{SSID: "Ryoku", Security: "wpa-psk", Isolation: -1}, State: "off"}
	profiles, err := n.hotspotProfiles(ctx)
	if err != nil {
		return status, err
	}
	p, candidates, issue := classifyHotspotProfiles(profiles)
	status.Candidates, status.Issue = candidates, issue
	status.Radio = hotspotProp[bool](ctx, n.obj(nmPath), nmIface, "WirelessEnabled")
	status.SystemBoot = hotspotSystemBoot()
	if p != nil {
		status.UUID, status.Revision, status.hotspotConfig = p.uuid(), fmt.Sprint(p.version), p.config()
	}
	active, device, state := n.hotspotLive(ctx, p)
	status.State = state
	if device != "" {
		status.ActiveDevice = hotspotProp[string](ctx, n.obj(device), nmDeviceIface, "Interface")
	}
	status.Devices = n.hotspotDevices(ctx, details)
	if details {
		_, err := exec.LookPath("qrencode")
		status.QRAvailable = err == nil
		if status.State == "on" && status.ActiveDevice != "" {
			status.Clients, status.ClientsKnown = n.hotspotClients(ctx, status.ActiveDevice)
			// Never return a station list after the AP stopped or changed device.
			if hotspotProp[uint32](ctx, n.obj(active), nmActiveIface, "State") != 2 ||
				hotspotProp[uint32](ctx, n.obj(device), nmWirelessIface, "Mode") != 3 {
				status.State, status.Clients, status.ClientsKnown = "off", nil, false
			}
		}
	}
	return status, nil
}

func (n *networkState) hotspotSecret(ctx context.Context, p hotspotProfile) (string, error) {
	var secrets hotspotSettings
	err := n.obj(p.path).CallWithContext(ctx, nmSettConnIface+".GetSecrets", hotspotAuth, hotspotSecurity).Store(&secrets)
	psk := hotspotValue[string](secrets, hotspotSecurity, "psk")
	if err != nil || psk == "" {
		return "", errors.New("NetworkManager did not provide the saved hotspot password.")
	}
	return psk, nil
}

func hotspotValidPassword(password, security string) bool {
	if len(password) == 64 && security == "wpa-psk" {
		_, err := hex.DecodeString(password)
		return err == nil
	}
	if len(password) < 8 || len(password) > 63 {
		return false
	}
	for _, r := range password {
		if r < ' ' || r > '~' {
			return false
		}
	}
	return true
}

func wifiQRPayload(ssid, password, security string, hidden bool) string {
	escape := strings.NewReplacer(`\`, `\\`, `;`, `\;`, `,`, `\,`, `:`, `\:`, `"`, `\"`)
	kind := "WPA"
	if security == "sae" {
		kind = "SAE"
	}
	payload := "WIFI:T:" + kind + ";S:" + escape.Replace(ssid) + ";P:" + escape.Replace(password) + ";"
	if hidden {
		payload += "H:true;"
	}
	return payload + ";"
}

func (n *networkState) hotspotShare(ctx context.Context, uuid string, qr bool) (any, error) {
	profiles, err := n.hotspotProfiles(ctx)
	if err != nil {
		return nil, err
	}
	p, _, _ := classifyHotspotProfiles(profiles)
	if p == nil || p.uuid() != uuid {
		return nil, errors.New("The hotspot profile changed. Open the saved credentials again.")
	}
	password, err := n.hotspotSecret(ctx, *p)
	if err != nil {
		return nil, err
	}
	if !qr {
		return password, nil
	}
	c := p.config()
	if !utf8.ValidString(c.SSID) {
		return nil, errors.New("This network name cannot be represented in a Wi-Fi QR code.")
	}
	// qrencode reads its payload on stdin; argv, temporary files and topic
	// frames never contain the passphrase or its encoded image.
	command := exec.CommandContext(ctx, "qrencode", "-t", "PNG", "-l", "M", "-s", "6", "-o", "-")
	command.Stdin = strings.NewReader(wifiQRPayload(c.SSID, password, c.Security, c.Hidden))
	png, err := command.Output()
	if err != nil {
		return nil, errors.New("Could not create a Wi-Fi QR code. Check that qrencode is installed.")
	}
	return "data:image/png;base64," + base64.StdEncoding.EncodeToString(png), nil
}

func hotspotPut(s hotspotSettings, group, key string, value any) {
	if s[group] == nil {
		s[group] = make(map[string]dbus.Variant)
	}
	s[group][key] = dbus.MakeVariant(value)
}

func newHotspotProfile() hotspotProfile {
	var id [16]byte
	_, _ = rand.Read(id[:])
	id[6] = (id[6] & 0xf) | 0x40
	id[8] = (id[8] & 0x3f) | 0x80
	uuid := fmt.Sprintf("%x-%x-%x-%x-%x", id[:4], id[4:6], id[6:8], id[8:10], id[10:])
	return hotspotProfile{settings: hotspotSettings{
		"connection": {
			"id": dbus.MakeVariant(hotspotID), "uuid": dbus.MakeVariant(uuid),
			"type": dbus.MakeVariant(hotspotWiFi), "autoconnect": dbus.MakeVariant(false),
		},
		hotspotWiFi: {"mode": dbus.MakeVariant("ap"), "ssid": dbus.MakeVariant([]byte("Ryoku"))},
		hotspotSecurity: {"key-mgmt": dbus.MakeVariant("wpa-psk"), "proto": dbus.MakeVariant([]string{"rsn"})},
		"ipv4": {"method": dbus.MakeVariant("shared")},
		"ipv6": {"method": dbus.MakeVariant("disabled")},
	}}
}

func (n *networkState) changeHotspot(ctx context.Context, c hotspotChange) error {
	profiles, err := n.hotspotProfiles(ctx)
	if err != nil {
		return err
	}
	p, candidates, issue := classifyHotspotProfiles(profiles)
	if issue != "" {
		return errors.New(issue)
	}
	if c.Action == "adopt" {
		if p != nil || !slices.ContainsFunc(candidates, func(candidate hotspotCandidate) bool { return candidate.UUID == c.UUID }) {
			return errors.New("The hotspot profile changed. Select the existing profile again.")
		}
		for i := range profiles {
			if profiles[i].uuid() == c.UUID {
				p = &profiles[i]
				break
			}
		}
		password, err := n.hotspotSecret(ctx, *p)
		if err != nil {
			return err
		}
		// Adoption takes ownership of this exact UUID. Do not silently opt an
		// old profile into boot or replace any of its other settings.
		hotspotPut(p.settings, "connection", "id", hotspotID)
		hotspotPut(p.settings, "connection", "autoconnect", false)
		hotspotPut(p.settings, hotspotSecurity, "psk", password)
		return n.persistHotspot(ctx, p)
	}
	if c.Action != "start" && c.Action != "stop" && c.Action != "save" && c.Action != "restart" {
		return errors.New("Unknown hotspot action.")
	}
	if p == nil && (c.UUID != "" || len(candidates) > 0) || p != nil && p.uuid() != c.UUID {
		return errors.New("The hotspot profile changed. Review the current profile before continuing.")
	}
	active, liveDevice, state := n.hotspotLive(ctx, p)
	if c.Action == "stop" {
		if active == "" || state == "stopping" {
			return nil
		}
		return n.stopHotspot(ctx, active)
	}
	if c.Action == "start" && state != "off" {
		return nil
	}
	if c.Action == "restart" && (p == nil || state != "on") {
		return errors.New("The hotspot is not running.")
	}
	if p != nil && c.Action == "save" && fmt.Sprint(p.version) != c.Revision {
		return errors.New("The hotspot profile was edited elsewhere. Review the saved settings and try again.")
	}
	creating := p == nil
	if creating {
		fresh := newHotspotProfile()
		p = &fresh
	}
	config := p.config()
	if c.Interface != nil {
		config.Interface = *c.Interface
	} else if config.Interface == "" && liveDevice != "" {
		config.Interface = hotspotProp[string](ctx, n.obj(liveDevice), nmDeviceIface, "Interface")
	}
	devices := n.hotspotDevices(ctx, c.Action == "save")
	dev := chooseHotspotDevice(devices, config.Interface)
	if c.Action == "save" {
		if err := applyHotspotChange(p.settings, c, dev, hotspotSystemBoot()); err != nil {
			return err
		}
	}
	if c.Action != "save" && (dev == nil || !hotspotProp[bool](ctx, n.obj(nmPath), nmIface, "WirelessEnabled")) {
		return errors.New("Turn on Wi-Fi and select an available adapter that supports hotspot mode.")
	}
	if creating || c.Action == "save" {
		password := c.Password
		if password == "" {
			if creating {
				password = rand.Text()
			} else {
				password, err = n.hotspotSecret(ctx, *p)
				if err != nil {
					return err
				}
			}
		}
		if !hotspotValidPassword(password, p.config().Security) {
			return errors.New("Use 8–63 printable ASCII characters, or a 64-digit hexadecimal key for WPA2.")
		}
		hotspotPut(p.settings, hotspotSecurity, "psk", password)
		if creating || c.Password != "" || c.Boot != nil && *c.Boot {
			hotspotPut(p.settings, hotspotSecurity, "psk-flags", uint32(0))
		}
		if err := n.persistHotspot(ctx, p); err != nil {
			return err
		}
	}
	if c.Action == "save" {
		return nil
	}
	if c.Action == "restart" {
		if err := n.stopHotspot(ctx, active); err != nil {
			return err
		}
	}
	return n.startHotspot(ctx, p.path, dev.path)
}

func applyHotspotChange(s hotspotSettings, c hotspotChange, dev *hotspotDevice, systemBoot bool) error {
	cfg := (hotspotProfile{settings: s}).config()
	if c.SSID != nil {
		if len(*c.SSID) == 0 || len(*c.SSID) > 32 || !utf8.ValidString(*c.SSID) || strings.IndexFunc(*c.SSID, unicode.IsControl) >= 0 {
			return errors.New("Use a network name of 1–32 UTF-8 bytes without control characters.")
		}
		hotspotPut(s, hotspotWiFi, "ssid", []byte(*c.SSID))
	}
	if c.Interface != nil {
		if *c.Interface != cfg.Interface && cfg.Boot && (c.Boot == nil || *c.Boot) {
			return errors.New("Turn off system startup before switching adapters.")
		}
		if *c.Interface != "" && dev == nil {
			return errors.New("The selected adapter does not support hotspot mode or is no longer available.")
		}
		if *c.Interface != cfg.Interface && len(hotspotValue[[]byte](s, hotspotWiFi, "mac-address")) != 0 {
			return errors.New("This existing profile is locked to a specific adapter by NetworkManager.")
		}
		hotspotPut(s, "connection", "interface-name", *c.Interface)
	}
	if c.Security != nil {
		if *c.Security != "wpa-psk" && (*c.Security != "sae" || dev == nil || !dev.SAE) {
			return errors.New("The selected adapter and Wi-Fi backend do not support that security mode.")
		}
		cfg.Security = *c.Security
		hotspotPut(s, hotspotSecurity, "key-mgmt", cfg.Security)
		hotspotPut(s, hotspotSecurity, "proto", []string{"rsn"})
		delete(s[hotspotSecurity], "pmf") // NM requires PMF for SAE and negotiates it for WPA2.
	}
	if c.Hidden != nil {
		if *c.Hidden && (dev == nil || !dev.Hidden) {
			return errors.New("The selected Wi-Fi backend does not support a hidden hotspot.")
		}
		hotspotPut(s, hotspotWiFi, "hidden", *c.Hidden)
	}
	if c.Isolation != nil {
		if *c.Isolation < -1 || *c.Isolation > 1 || (*c.Isolation != -1 && (dev == nil || !dev.Isolation)) {
			return errors.New("Client isolation is unavailable on the selected Wi-Fi backend.")
		}
		if *c.Isolation == -1 {
			delete(s[hotspotWiFi], "ap-isolation")
		} else {
			hotspotPut(s, hotspotWiFi, "ap-isolation", *c.Isolation)
		}
	}
	if c.Band != nil || c.Channel != nil || c.Width != nil {
		if c.Band != nil {
			cfg.Band = *c.Band
			cfg.Channel, cfg.Width = 0, 0
		}
		if c.Channel != nil {
			cfg.Channel, cfg.Width = *c.Channel, 0
		}
		if c.Width != nil {
			cfg.Width = *c.Width
		}
		if !hotspotRadioChoice(dev, cfg) {
			return errors.New("This frequency, channel or width is not available on the selected adapter.")
		}
		hotspotPut(s, hotspotWiFi, "band", cfg.Band)
		hotspotPut(s, hotspotWiFi, "channel", cfg.Channel)
		if cfg.Width == 0 {
			delete(s[hotspotWiFi], "channel-width")
		} else {
			hotspotPut(s, hotspotWiFi, "channel-width", cfg.Width)
		}
	}
	if cfg.Band == "6GHz" && cfg.Security != "sae" {
		return errors.New("Select WPA3 before using the 6 GHz band.")
	}
	if c.Boot != nil {
		if *c.Boot {
			if dev == nil || (!systemBoot && !dev.Supplicant) {
				return errors.New("System startup is unavailable with this adapter and boot configuration.")
			}
			if len(hotspotValue[[]string](s, "connection", "permissions")) != 0 {
				return errors.New("System startup requires a system-wide profile. This profile is restricted to a user.")
			}
			hotspotPut(s, "connection", "interface-name", dev.Name)
			priority := max(int32(100), hotspotValue[int32](s, "connection", "autoconnect-priority"))
			hotspotPut(s, "connection", "autoconnect-priority", priority)
		}
		hotspotPut(s, "connection", "autoconnect", *c.Boot)
		data := hotspotValue[map[string]string](s, "user", "data")
		if data == nil {
			data = make(map[string]string)
		}
		if *c.Boot {
			data[hotspotBootKey] = "1"
		} else {
			delete(data, hotspotBootKey)
		}
		hotspotPut(s, "user", "data", data)
	}
	return nil
}

func (n *networkState) persistHotspot(ctx context.Context, p *hotspotProfile) error {
	s := p.settings
	data := hotspotValue[map[string]string](s, "user", "data")
	if data == nil {
		data = make(map[string]string)
	}
	data[hotspotOwnerKey] = "1"
	hotspotPut(s, "user", "data", data)
	if p.path == "" {
		if err := n.obj(nmSettingsPath).CallWithContext(ctx, nmSettingsIface+".AddConnection", hotspotAuth, s).Store(&p.path); err != nil {
			return errors.New("NetworkManager could not save the hotspot. Check permissions and Wi-Fi settings.")
		}
		return nil
	}
	args := map[string]dbus.Variant{}
	if p.version != 0 {
		args["version-id"] = dbus.MakeVariant(p.version)
	}
	if err := n.obj(p.path).CallWithContext(ctx, nmSettConnIface+".Update2", hotspotAuth, s, uint32(1), args).Err; err != nil {
		return errors.New("NetworkManager could not update the hotspot. Check permissions and reload the profile.")
	}
	return nil
}

func (n *networkState) startHotspot(ctx context.Context, profile, device dbus.ObjectPath) error {
	var active dbus.ObjectPath
	if err := n.obj(nmPath).CallWithContext(ctx, nmIface+".ActivateConnection", hotspotAuth, profile, device, dbus.ObjectPath("/")).Store(&active); err != nil {
		return errors.New("NetworkManager could not start the hotspot. Check permissions, adapter and Wi-Fi settings.")
	}
	ticker := time.NewTicker(250 * time.Millisecond)
	defer ticker.Stop()
	for {
		switch hotspotProp[uint32](ctx, n.obj(active), nmActiveIface, "State") {
		case 2:
			if hotspotProp[uint32](ctx, n.obj(device), nmWirelessIface, "Mode") == 3 {
				return nil
			}
		case 0, 4:
			return errors.New("The hotspot could not start. Check the adapter and Wi-Fi settings.")
		}
		select {
		case <-ticker.C:
		case <-ctx.Done():
			return errors.New("The hotspot did not become ready in time.")
		}
	}
}

func (n *networkState) stopHotspot(ctx context.Context, active dbus.ObjectPath) error {
	if err := n.obj(nmPath).CallWithContext(ctx, nmIface+".DeactivateConnection", hotspotAuth, active).Err; err != nil {
		return errors.New("NetworkManager could not stop the hotspot. Check permissions.")
	}
	ticker := time.NewTicker(250 * time.Millisecond)
	defer ticker.Stop()
	for {
		state := hotspotProp[uint32](ctx, n.obj(active), nmActiveIface, "State")
		if state == 0 || state == 4 {
			return nil
		}
		select {
		case <-ticker.C:
		case <-ctx.Done():
			return errors.New("The hotspot did not stop in time.")
		}
	}
}

// The iwd backend deliberately rejects NM's own AP autoconnect. The system
// unit is started by NetworkManager, independently of any login or QML process.
func runHotspotBoot() error {
	if os.Geteuid() != 0 {
		return errors.New("hotspot-boot is a system service")
	}
	conn, err := dbus.ConnectSystemBus()
	if err != nil {
		return err
	}
	defer conn.Close()
	n := networkState{conn: conn}
	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()
	profiles, err := n.hotspotProfiles(ctx)
	if err != nil {
		return err
	}
	p, _, issue := classifyHotspotProfiles(profiles)
	if issue != "" {
		return errors.New(issue)
	}
	if p == nil || !p.config().Boot || p.config().Interface == "" {
		return nil
	}
	for range 15 {
		// Refresh the live state every time. If native autoconnect already
		// activated the same profile, do not interfere or create another AP.
		if _, _, state := n.hotspotLive(ctx, p); state != "off" {
			return nil
		}
		dev := chooseHotspotDevice(n.hotspotDevices(ctx, false), p.config().Interface)
		if dev != nil && dev.state >= 30 && dev.state < 110 && hotspotProp[bool](ctx, n.obj(nmPath), nmIface, "WirelessEnabled") {
			// Re-read ownership and opt-in immediately before activation, so a
			// profile changed while waiting for the adapter is left alone.
			latest, err := n.hotspotProfiles(ctx)
			if err != nil {
				return err
			}
			current, _, _ := classifyHotspotProfiles(latest)
			if current == nil || current.path != p.path || current.version != p.version || !current.config().Boot || current.config().Interface != dev.Name {
				return nil
			}
			return n.startHotspot(ctx, current.path, dev.path)
		}
		select {
		case <-time.After(time.Second):
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	return errors.New("the configured hotspot adapter was not available at startup")
}
