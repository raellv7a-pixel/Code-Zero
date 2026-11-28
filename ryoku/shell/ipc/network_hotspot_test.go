package main

import (
	"reflect"
	"strings"
	"testing"
)

func TestHotspotProfileOwnership(t *testing.T) {
	profile := newHotspotProfile()
	p, candidates, issue := classifyHotspotProfiles([]hotspotProfile{profile})
	if p != nil || len(candidates) != 1 || candidates[0].UUID != profile.uuid() || issue != "" {
		t.Fatalf("an unmarked compatible profile must require explicit adoption: %v %v %q", p, candidates, issue)
	}
	hotspotPut(profile.settings, "user", "data", map[string]string{hotspotOwnerKey: "1"})
	p, candidates, issue = classifyHotspotProfiles([]hotspotProfile{profile})
	if p == nil || p.uuid() != profile.uuid() || len(candidates) != 0 || issue != "" {
		t.Fatal("the marked AP profile was not selected")
	}
	other := newHotspotProfile()
	hotspotPut(other.settings, hotspotWiFi, "mode", "infrastructure")
	if p, _, issue := classifyHotspotProfiles([]hotspotProfile{profile, other}); p != nil || issue == "" {
		t.Fatal("ambiguous canonical ID did not fail closed")
	}
	if p, candidates, issue := classifyHotspotProfiles([]hotspotProfile{other}); p != nil || len(candidates) != 0 || issue == "" {
		t.Fatal("a client profile must never be used as an AP")
	}
	hotspotPut(other.settings, "connection", "id", "Hotspot")
	if p, candidates, issue := classifyHotspotProfiles([]hotspotProfile{other}); p != nil || len(candidates) != 0 || issue != "" {
		t.Fatal("an unrelated generic legacy name should be ignored")
	}
}

func TestHotspotBootRequiresExplicitSystemProfile(t *testing.T) {
	p := newHotspotProfile()
	if p.config().Boot {
		t.Fatal("new profiles must not start at boot")
	}
	enabled := true
	dev := &hotspotDevice{Name: "wlan2"}
	if applyHotspotChange(p.settings, hotspotChange{Boot: &enabled}, dev, false) == nil {
		t.Fatal("iwd must not offer boot without the system startup helper")
	}
	if err := applyHotspotChange(p.settings, hotspotChange{Boot: &enabled}, dev, true); err != nil {
		t.Fatal(err)
	}
	if c := p.config(); !c.Boot || c.Interface != "wlan2" {
		t.Fatalf("startup must be opt-in and bound to the selected adapter: %+v", c)
	}
	hotspotPut(p.settings, hotspotSecurity, "psk-flags", uint32(1))
	if p.config().Boot {
		t.Fatal("an agent-owned secret is not available at boot")
	}
	hotspotPut(p.settings, hotspotSecurity, "psk-flags", uint32(0))
	hotspotPut(p.settings, "connection", "permissions", []string{"user:someone:"})
	if p.config().Boot {
		t.Fatal("a session-restricted profile was considered bootable")
	}
	enabled = false
	if err := applyHotspotChange(p.settings, hotspotChange{Boot: &enabled}, nil, true); err != nil {
		t.Fatal(err)
	}
	if _, marked := hotspotValue[map[string]string](p.settings, "user", "data")[hotspotBootKey]; marked {
		t.Fatal("disabling startup must remove the opt-in marker")
	}
}

func TestHotspotCredentialsAndQR(t *testing.T) {
	for _, test := range []struct {
		password string
		security string
		valid    bool
	}{
		{"sevenab", "wpa-psk", false}, {"a secret", "sae", true},
		{strings.Repeat("a", 64), "wpa-psk", true}, {strings.Repeat("a", 64), "sae", false},
		{"non-ascii-é", "wpa-psk", false}, {"contains\nnewline", "wpa-psk", false},
	} {
		if got := hotspotValidPassword(test.password, test.security); got != test.valid {
			t.Errorf("validity for length %d and %s: got %v, want %v", len(test.password), test.security, got, test.valid)
		}
	}
	if got := wifiQRPayload(`a;b:c,d"e\f`, `join;me`, "sae", true); got != `WIFI:T:SAE;S:a\;b\:c\,d\"e\\f;P:join\;me;H:true;;` {
		t.Fatalf("unexpected escaped QR payload: %s", got)
	}
	p := newHotspotProfile()
	tooLong := strings.Repeat("é", 17)
	if applyHotspotChange(p.settings, hotspotChange{SSID: &tooLong}, nil, false) == nil {
		t.Fatal("SSID limits are measured in bytes")
	}
}

func TestHotspotChannelsRespectRegulationAndWidth(t *testing.T) {
	channels := parseHotspotChannels(`
		Band 2:
			HT20/HT40
			VHT Capabilities (0x00):
			Frequencies:
				* 5180 MHz [36] (23.0 dBm)
				* 5200 MHz [40] (23.0 dBm)
				* 5220 MHz [44] (23.0 dBm) (no IR)
				* 5240 MHz [48] (disabled)
				* 5260 MHz [52] (23.0 dBm) (radar detection)
	`, true)
	if got := channels["a"]; !reflect.DeepEqual(got, []hotspotChannel{{36, []int32{20, 40}}, {40, []int32{20, 40}}}) {
		t.Fatalf("unexpected channels and widths: %+v", got)
	}
	dev := &hotspotDevice{Bands: []string{"a"}, Channels: channels}
	if !hotspotRadioChoice(dev, hotspotConfig{Band: "a", Channel: 36, Width: 40}) ||
		hotspotRadioChoice(dev, hotspotConfig{Band: "a", Channel: 36, Width: 80}) ||
		hotspotRadioChoice(dev, hotspotConfig{Band: "a", Channel: 44}) {
		t.Fatal("regulatory/channel-width filter did not constrain profile settings")
	}
}

func TestHotspotClientsRequireAssociation(t *testing.T) {
	stations, known := parseHotspotStations(`Station 11:22:33:44:55:66 (on wlan3)
	associated: yes
	Station 22:33:44:55:66:77 (on wlan3)
	associated: no
	Station 33:44:55:66:77:88 (on wlan3)
	authorized: yes`)
	if !known || len(stations) != 2 || stations[0].MAC != "11:22:33:44:55:66" || stations[1].MAC != "33:44:55:66:77:88" {
		t.Fatalf("unassociated station was not filtered: %+v (known=%v)", stations, known)
	}
	byMAC := map[string]*hotspotClient{stations[0].MAC: &stations[0], stations[1].MAC: &stations[1]}
	addHotspotLeases(byMAC, "60 11:22:33:44:55:66 10.42.0.2 phone *\n30 33:44:55:66:77:88 10.42.0.3 stale *\n60 22:33:44:55:66:77 10.42.0.4 not-associated *\n", 31)
	if stations[0].Name != "phone" || stations[0].IP != "10.42.0.2" || stations[1].IP != "" || len(byMAC) != 2 {
		t.Fatalf("leases must enrich only associated stations, ignoring stale records: %+v", stations)
	}
	if _, known := parseHotspotStations("Station 11:22:33:44:55:66 (on wlan3)\n"); known {
		t.Fatal("a driver without association flags did not report unavailable")
	}
}
