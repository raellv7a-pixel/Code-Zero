package main

import (
	"bytes"
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"strings"
	"testing"
)

func TestWindowPrivacyExactLiterals(t *testing.T) {
	cases := []struct {
		literal string
		other   string
	}{
		{`negative:org.Example.App(1)+`, `negative:orgXExampleXApp1`},
		{`a|b`, `b`},
		{`apps.[1]*`, `apps.1`},
		{`Document "α" \ (draft)`, `Document "α" \ draft`},
		{"line one\nline two", "line one"},
	}
	for _, c := range cases {
		pattern := privacyLiteral(c.literal)
		re := regexp.MustCompile(pattern)
		if strings.HasPrefix(pattern, "negative:") || !re.MatchString(c.literal) {
			t.Fatalf("%q does not match its literal %q", pattern, c.literal)
		}
		for _, nonmatch := range []string{c.other, "prefix" + c.literal, c.literal + "suffix", c.literal + "\n", strings.ToUpper(c.literal)} {
			if re.MatchString(nonmatch) {
				t.Errorf("%q also matched unrelated %q", pattern, nonmatch)
			}
		}
	}
}

func TestWindowPrivacyRendersOnlyEnabledTargets(t *testing.T) {
	app := newPrivacyRule(`org.Example.App`, "", "org.Example.App.desktop")
	window := newPrivacyRule(`org.Example.App`, "α \"draft\" [1]\\\nnext", "")
	untitled := newPrivacyRule(`org.Example.App`, "", "")
	disabled := newPrivacyRule(`org.Example.App_2`, "", "org.Example.App_2.desktop")
	disabled.Enabled = false
	body, revision := renderWindowPrivacy([]privacyRule{app, window, untitled, disabled})
	parts := strings.Split(string(body), "\n")
	if want := `hl.window_rule({ name = "ryoku-window-privacy-` + app.ID + `", match = { initial_class = "^org\\.Example\\.App$" }, no_screen_share = true })`; parts[1] != want {
		t.Errorf("app rule:\n got %s\nwant %s", parts[1], want)
	}
	if want := `hl.window_rule({ name = "ryoku-window-privacy-` + window.ID + `", match = { initial_class = "^org\\.Example\\.App$", initial_title = "^α \"draft\" \\[1\\]\\\\\nnext$" }, no_screen_share = true })`; parts[2] != want {
		t.Errorf("window rule:\n got %s\nwant %s", parts[2], want)
	}
	if app.ID == untitled.ID || !strings.Contains(parts[3], `initial_title = "^$"`) {
		t.Fatalf("untitled window rule must not become app-wide: %s", parts[3])
	}
	if strings.Count(string(body), "no_screen_share") != 3 || parts[4] != `return "`+revision+`"` {
		t.Fatalf("unexpected additional rule or bad revision in %q", body)
	}
}

func TestWindowPrivacyPersistsDisabledStateAndProtectsUserEdits(t *testing.T) {
	path := filepath.Join(t.TempDir(), privacyFile)
	base, err := readWindowPrivacy(path)
	if err != nil || base.rules == nil || len(base.rules) != 0 {
		t.Fatalf("missing config read = %#v, %v", base, err)
	}
	rules, err := changePrivacyRules(base.rules, []string{"add-app", "org.App", "org.App.desktop"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	id := rules[0].ID
	if _, err := changePrivacyRules(rules, []string{"add-app", "org.App", "different-entry.desktop"}, nil); err == nil {
		t.Fatal("duplicate exact selector accepted")
	}
	rules, err = changePrivacyRules(rules, []string{"disable", id}, nil)
	if err != nil {
		t.Fatal(err)
	}
	body, revision := renderWindowPrivacy(rules)
	if bytes.Contains(body, []byte("hl.window_rule")) || rules[0].Enabled {
		t.Fatalf("disabled rule still applies: %s", body)
	}
	if err := os.WriteFile(path, body, 0o600); err != nil {
		t.Fatal(err)
	}
	got, err := readWindowPrivacy(path)
	if err != nil || got.revision != revision || !reflect.DeepEqual(got.rules, rules) {
		t.Fatalf("persisted state = %#v, %v", got, err)
	}
	withOverride := append(body, []byte("-- local user changes\n")...)
	if err := os.WriteFile(path, withOverride, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := readWindowPrivacy(path); err == nil || !strings.Contains(err.Error(), "refusing to replace edited") {
		t.Fatalf("managed file with user changes should be refused, got %v", err)
	}
	rules, err = changePrivacyRules(rules, []string{"enable", id}, nil)
	if err != nil || !rules[0].Enabled {
		t.Fatalf("enable after reload = %v, %v", rules, err)
	}
	rules, err = changePrivacyRules(rules, []string{"remove", id}, nil)
	if err != nil || len(rules) != 0 {
		t.Fatalf("remove after reload = %v, %v", rules, err)
	}
}

func TestWindowPrivacyVersionGate(t *testing.T) {
	for _, v := range []string{"0.57.2", "v0.57.2", "v0.58.0", "v1.0.0", "0.57.2+build"} {
		if !privacyVersionSupported(v) {
			t.Errorf("version %q should qualify", v)
		}
	}
	for _, v := range []string{"", "0.57.1", "v0.56.100", "0.57", "0.57.2-rc1", "0.57.2bad", "0.57.-2"} {
		if privacyVersionSupported(v) {
			t.Errorf("version %q should not qualify", v)
		}
	}
}

func TestWindowPrivacyDiscoversExternalLuaWithoutExecutingIt(t *testing.T) {
	dir := t.TempDir()
	entry := filepath.Join(dir, "hyprland.lua")
	for path, content := range map[string]string{
		entry: `
local function optional(name) require(name) end
local example = 'hl.window_rule({ no_screen_share = true })'
-- hl.window_rule({no_screen_share = true})
--[=[ hl.window_rule({no_screen_share = true}) ]=]
require("rules")
optional("user")
require("modules.window_privacy")
require("privacy." .. computed)
`,
		filepath.Join(dir, "rules.lua"): `
require("user")  -- discover once
hl.window_rule({name = "enabled-later", enabled = false})
hl.window_rule({match = {initial_class = "org.Broad.*"}, no_screen_share = true})
`,
		filepath.Join(dir, "user.lua"): `
hl.window_rule({name = "enabled-later", match = {initial_class = "Dup"}, no_screen_share = true})
if false then
    hl.window_rule({match = {initial_class = "Conditional"}, no_screen_share = true})
end
hl.window_rule { match = { class = "Current" }, no_screen_share = true }
hl.window_rule({match = {class = "org.Example.App"}, no_screen_share = true})
hl.window_rule({match = {initial_class = [[^org\.Example\.App$]]}, no_screen_share = true})
hl.window_rule({match = {initial_class = "Exact", initial_title = "^$"}, no_screen_share = true})
hl.window_rule({match = {initial_class = "Except", floating = true}, no_screen_share = true})
hl.window_rule({match = {title = "negative:Untitled"}, no_screen_share = false})
hl.window_rule({match = {initial_class = "Off"}, no_screen_share = true, enabled = false})
hl.window_rule({match = {initial_class = "Computed"}, no_screen_share = setting})
`,
		filepath.Join(dir, "privacy", "unused.lua"): `
hl.window_rule({match = {initial_class = "NotLoaded"}, no_screen_share = true})
`,
		filepath.Join(dir, "modules", "window_privacy.lua"): `
error("not executed")
`,
	} {
		if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	discovery := discoverExternalPrivacy(entry, "")
	if !discovery.readable || !discovery.managed {
		t.Fatalf("discovery = %#v", discovery)
	}
	var rows []externalPrivacyRule
	for _, rule := range discovery.rules {
		if rule.file != "" {
			rows = append(rows, rule)
		}
	}
	if len(rows) != 11 {
		t.Fatalf("expected eleven declarations, got %#v", rows)
	}
	for _, tc := range []struct {
		app, title string
		window     bool
		want       bool
	}{
		{"org.Example.App", "", false, true},
		{"org.ExampleXApp", "", false, false},
		{"org.BroadApp", "", false, false},
		{"Current", "", false, false},
		{"Dup", "", false, false},
		{"Conditional", "", false, false},
		{"NotLoaded", "", false, false},
		{"Exact", "", false, false},
		{"Exact", "", true, true},
		{"Exact", "Other", true, false},
		{"Except", "", false, false},
		{"Off", "", false, false},
		{"Computed", "", false, false},
	} {
		candidate := newPrivacyRule(tc.app, tc.title, "app.desktop")
		if tc.window {
			candidate = newPrivacyRule(tc.app, tc.title, "")
		}
		if got := externalPrivacyCovers(discovery.rules, candidate); got != tc.want {
			t.Errorf("covers %#v = %t", tc, got)
		}
	}
	if rows[3].target != "currentApp" || rows[4].appID != "org.Example.App" || rows[4].target != "matcher" ||
		rows[7].matches != nil || rows[8].matches != nil || rows[8].policy != "allow" {
		t.Fatalf("unexpected current-class, regex or unsupported matcher rows: %#v", rows)
	}
}

func TestWindowPrivacyReportsEffectiveObservationsIndependentlyOfRules(t *testing.T) {
	windows := []privacyWindow{
		{ID: "1", AppID: "org.Example.App", Effective: privacyUnknown},
		{ID: "2", AppID: "org.Example.App", Effective: privacyUnknown},
		{ID: "3", AppID: "org.Example.App", Effective: privacyUnknown},
	}
	decodePrivacyEffects(windows, []byte("{\"no_screen_share\": true}\n\n\n{\"no_screen_share\": false}\n\n\nwindow not found\n"))
	rule := newPrivacyRule("org.Example.App", "", "app.desktop")
	got := observePrivacyWindows(windows, rule.matches)
	if want := (privacyObserved{Excluded: 1, NotExcluded: 1, Unknown: 1}); *got != want {
		t.Fatalf("effective observations = %#v, want %#v", got, want)
	}
	decodePrivacyEffects(windows[2:], []byte(`{"no_screen_share":"true"}`))
	if windows[2].Effective != privacyUnknown {
		t.Fatalf("unverified property became %s", windows[2].Effective)
	}
}

func TestWindowPrivacyRejectsDuplicateExternalButNotPartialMatchers(t *testing.T) {
	rules, _ := parsePrivacyLua(`
hl.window_rule({match = {initial_class = "Exact"}, no_screen_share = true})
hl.window_rule({match = {initial_class = "Partial", initial_title = "Project"}, no_screen_share = true})
hl.window_rule({match = {class = "Current"}, no_screen_share = true})
`, "rules.lua")
	if _, err := changePrivacyRules(nil, []string{"add-app", "Exact", "app.desktop"}, rules); err == nil {
		t.Fatal("duplicate external app rule accepted")
	}
	for _, app := range []string{"Partial", "Current"} {
		if _, err := changePrivacyRules(nil, []string{"add-app", app, "app.desktop"}, rules); err != nil {
			t.Errorf("non-equivalent rule for %s was rejected: %v", app, err)
		}
	}
}

func TestWindowPrivacyReadOnlyStateWithoutManagedModule(t *testing.T) {
	oldQuery, oldCtl := query, ctl
	t.Cleanup(func() {
		query, ctl = oldQuery, oldCtl
	})
	query = func(args ...string) ([]byte, error) {
		if !reflect.DeepEqual(args, []string{"clients"}) {
			t.Fatalf("unexpected query %q", args)
		}
		return []byte(`[
			{"mapped": true, "stableId": "abc", "initialClass": "Before", "class": "After"},
			{"mapped": true, "stableId": "invalid;dispatch", "initialClass": "Ignored"},
			{"mapped": false, "stableId": "def", "initialClass": "Ignored"}
		]`), nil
	}
	ctl = func(args ...string) ([]byte, error) {
		if !reflect.DeepEqual(args, []string{"--batch", "j/getprop stableid:abc no_screen_share"}) {
			t.Fatalf("unexpected command %q", args)
		}
		return []byte(`{"no_screen_share":false}`), nil
	}
	external, _ := parsePrivacyLua(`hl.window_rule({match = {class = "After"}, no_screen_share = true})`, "user.lua")
	owned := newPrivacyRule("Before", "", "app.desktop")
	state := collectPrivacyState(privacyConfig{rules: []privacyRule{owned}}, true, privacyDiscovery{rules: external, readable: true})
	if state.CanEdit || !state.DiscoveryReadable || !state.WindowsAvailable || len(state.Rules) != 2 || len(state.Windows) != 1 {
		t.Fatalf("read-only evidence = %#v", state)
	}
	for i, row := range state.Rules {
		if row.Observed == nil || row.Observed.NotExcluded != 1 || row.Observed.Excluded != 0 {
			t.Errorf("row %d reported declaration as effective protection: %#v", i, row)
		}
	}
}
