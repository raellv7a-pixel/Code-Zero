package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func quickTestApp() quickApp {
	return quickApp{ID: "a0123456789bcdef", DesktopID: "org.example.Test.desktop", Name: "Test", Keys: "SUPER + F11",
		WindowClass: `org.example[app]`, WindowTitle: `Document (draft) + \home`, Enabled: true}
}

func TestQuickAppsDiscoversExternalSpecialWorkspaces(t *testing.T) {
	dir := t.TempDir()
	entry, rules := filepath.Join(dir, "hyprland.lua"), filepath.Join(dir, "rules.lua")
	if err := os.WriteFile(entry, []byte(`optional("rules")`), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(rules, []byte(`hl.window_rule({match = {class = "^org[.]Lab$"}, workspace = "special:lab silent"})
hl.window_rule({match = {initial_class = "Firefox.*"}, workspace = "special:web"})
hl.window_rule({match = {class = "Disabled"}, enabled = false, workspace = "special:ignored"})
hl.window_rule({match = {class = "Numbered"}, workspace = "2"})
hl.window_rule({match = {class = "^$", title = "Internal overlay"}, workspace = "special:internal"})
hl.window_rule({match = {title = "Different app"}, workspace = "special:ignored"})
hl.window_rule({match = {class = "Computed"}, workspace = "special:" .. suffix})
if false then hl.window_rule({match = {class = "Unreachable"}, workspace = "special:ignored"}) end
`), 0o600); err != nil {
		t.Fatal(err)
	}
	want := []externalQuickWorkspace{
		{App: "org.Lab", Workspace: "special:lab", Location: "rules.lua:1"},
		{App: "Firefox.*", Workspace: "special:web", Location: "rules.lua:2"},
	}
	if got := discoverQuickWorkspaces(entry, dir); !slices.Equal(got, want) {
		t.Fatalf("special workspace routes = %#v, want %#v", got, want)
	}
}

func TestQuickAppsAuthoritativeValidation(t *testing.T) {
	for _, raw := range []string{`null`, `{}`, `[null]`, `[{"command":"touch /tmp/not-an-app"}]`, `[{"width":1.5}]`, `[{"height":null}]`} {
		if _, err := decodeQuickApps([]byte(raw)); err == nil {
			t.Errorf("accepted malformed or out-of-contract JSON: %s", raw)
		}
	}
	for name, bad := range map[string]func(*quickApp){
		"arbitrary launch": func(a *quickApp) { a.DesktopID = "sh -c 'echo hi'" },
		"relative path":    func(a *quickApp) { a.DesktopID = "../my.desktop" },
		"empty class":      func(a *quickApp) { a.WindowClass = " " },
		"control title":    func(a *quickApp) { a.WindowTitle = "line1\x00line2" },
		"bad chord":        func(a *quickApp) { a.Keys = "SUPER + CTRL +" },
		"not a keysym":     func(a *quickApp) { a.Keys = "SUPER + invalid_key" },
		"negative size":    func(a *quickApp) { a.Width = -1 },
		"oversized":        func(a *quickApp) { a.Height = 16385 },
		"unguarded token":  func(a *quickApp) { a.Replace = "sure" },
		"forged workspace": func(a *quickApp) { a.ID = "special:scratch" },
	} {
		t.Run(name, func(t *testing.T) {
			a := quickTestApp()
			bad(&a)
			if err := validateQuickApps([]quickApp{a}, nil); err == nil {
				t.Fatal("accepted invalid saved record")
			}
		})
	}
	a := quickTestApp()
	if err := validateQuickApps([]quickApp{a}, []quickApp{}); err == nil {
		t.Fatal("accepted a caller-supplied new ID")
	}
	a.ID, a.Keys, a.Autostart = "", "control+meta+f11", true
	apps := []quickApp{a}
	if err := validateQuickApps(apps, []quickApp{}); err != nil {
		t.Fatal(err)
	}
	if !quickIDPattern.MatchString(apps[0].ID) || !apps[0].Autostart || apps[0].Route || apps[0].Keys != "SUPER + CTRL + F11" {
		t.Fatalf("unexpected canonical proposal: %+v", apps[0])
	}
	edit := []quickApp{apps[0]}
	edit[0].Name, edit[0].Route, edit[0].Autostart = "Renamed", true, false
	if err := validateQuickApps(edit, apps); err != nil || edit[0].ID != apps[0].ID || !edit[0].Route || edit[0].Autostart {
		t.Fatalf("editing changed ID or the independent flags: %+v, %v", edit, err)
	}
}

func TestQuickAppsOnlyReadsItsNamespaceAndRejectsDuplicates(t *testing.T) {
	path := filepath.Join(t.TempDir(), "desktop.json")
	a, b := quickTestApp(), quickTestApp()
	b.ID, b.Name, b.Keys = "1111222233334444", "Another", "SUPER + F12"
	write := func(body string) {
		t.Helper()
		if err := os.WriteFile(path, []byte(body), 0600); err != nil {
			t.Fatal(err)
		}
	}
	write(`{"desktop":{"quickApps":[{"id":"invalid"}]}}`)
	if got, err := readQuickApps(path); len(got) != 0 || err != nil {
		t.Fatalf("provider accepted a neutral Quick Apps store: %+v, %v", got, err)
	}
	assertRejected := func(a, b quickApp, reason string) {
		t.Helper()
		raw, err := json.Marshal([]quickApp{a, b})
		if err != nil {
			t.Fatal(err)
		}
		write(`{"wm":{"hyprland":{"quickApps":` + string(raw) + `}}}`)
		if _, err := readQuickApps(path); err == nil || !strings.Contains(err.Error(), reason) {
			t.Fatalf("persisted duplicates were not rejected as %q: %v", reason, err)
		}
	}
	assertRejected(a, b, "window match overlaps")
	b.WindowTitle, a.WindowTitle = "Another document", ""
	assertRejected(a, b, "window match overlaps")
	b.WindowClass = "other"
	a.Keys, b.Keys = "super + KP_1", "WIN+KP_End"
	assertRejected(a, b, "shortcut is already used")
	b.Enabled = false
	if err := validateQuickApps([]quickApp{a, b}, nil); err != nil {
		t.Fatalf("a disabled record reserved the normalised shortcut: %v", err)
	}
}

func TestQuickAppsDesktopIDRespectsHiddenPrecedence(t *testing.T) {
	home, system := t.TempDir(), t.TempDir()
	t.Setenv("XDG_DATA_HOME", home)
	t.Setenv("XDG_DATA_DIRS", system)
	app := quickTestApp()
	app.DesktopID = "org-tools.desktop"
	write := func(base, rel, body string) {
		t.Helper()
		p := filepath.Join(base, "applications", rel)
		if err := os.MkdirAll(filepath.Dir(p), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(body), 0600); err != nil {
			t.Fatal(err)
		}
	}
	write(system, "org/tools.desktop", "[Desktop Entry]\nType=Application\nExec=example\n")
	if err := checkQuickDesktopIDs([]quickApp{app}, nil); err != nil {
		t.Fatal(err)
	}
	write(home, app.DesktopID, "[Desktop Entry]\nHidden=true\n")
	if err := checkQuickDesktopIDs([]quickApp{app}, nil); err == nil {
		t.Fatal("a hidden desktop ID did not shadow the system desktop")
	}
}

func TestQuickAppsReplacesOnlyExactOwnedBuiltIn(t *testing.T) {
	modules := filepath.Join("..", "..", "hyprland", "modules")
	o := defaultOverrides()
	planned := quickBindings(modules, o)
	owned := liveQuickBind{Key: "b", Modmask: 64, Dispatcher: "HL.Dispatcher(exec_cmd)", Description: quickBuiltinDescription + "ryoku-app browser"}
	ignore := func(liveQuickBind) bool { return false }
	conflict, owner := findQuickConflict([]string{"SUPER + B"}, planned, []liveQuickBind{owned}, ignore, false)
	if conflict == nil || conflict.Label != "Browser" || owner == nil || !quickReplacePattern.MatchString(conflict.Token) {
		t.Fatalf("expected verified Browser binding, got %+v / %+v", conflict, owner)
	}
	a := quickTestApp()
	a.Keys, a.Replace = "SUPER + B", conflict.Token
	o.quickPlan = planQuickApps([]quickApp{a}, planned, []liveQuickBind{owned})
	if !strings.Contains(string(renderRebinds(o)), `["SUPER + B"] = false`) || len(o.quickPlan.custom) != 0 {
		t.Fatal("temporary suppression did not target the original built-in lookup")
	}
	if len(o.KeybindDisabled) != 0 || len(o.KeybindRebinds) != 0 {
		t.Fatal("applying temporary consent mutated the original managed keybind store")
	}
	owned.Description = "a manual browser binding"
	if conflict, _ := findQuickConflict([]string{a.Keys}, planned, []liveQuickBind{owned}, ignore, false); conflict == nil || conflict.Token != "" {
		t.Fatalf("same dispatcher type unverified manual bind was marked replaceable: %+v", conflict)
	}
	if _, err := checkQuickConflicts([]quickApp{a}, nil, planned, []liveQuickBind{owned}); err == nil {
		t.Fatal("stale consent authorized a manual binding")
	}
	if check, err := checkQuickConflicts([]quickApp{a}, []quickApp{a}, planned, []liveQuickBind{owned}); err != nil || len(check) != 0 {
		t.Fatalf("an unchanged suspended app blocked unrelated edits: %v, %v", check, err)
	}
	if out := planQuickApps([]quickApp{a}, planned, []liveQuickBind{owned}); len(out.builtin) != 0 || len(out.apps[0].chords) != 0 {
		t.Fatal("render suppressed or doubled a manual bind")
	}
	o.quickPlan = planQuickApps(nil, planned, nil)
	if strings.Contains(string(renderRebinds(o)), `["SUPER + B"]`) {
		t.Fatal("removing the Quick App did not restore the original bind")
	}
}

func TestQuickAppsCustomFingerprintAndGeneratedSettings(t *testing.T) {
	o := defaultOverrides()
	o.Keybinds = []Keybind{{Keys: "SUPER + KP_1", Action: "exec", Value: "original-command"}, {Keys: "SUPER + F4", Action: "exec", Value: "untouched-command"}}
	bindings := quickBindings(t.TempDir(), o)
	a := quickTestApp()
	a.Keys, a.Replace, a.Route = "SUPER + KP_1", bindings[0].token, true
	live := []liveQuickBind{{Key: "KP_End", Modmask: 64, Dispatcher: "HL.Dispatcher(exec_cmd)", Description: bindings[0].description}}
	if check, err := checkQuickConflicts([]quickApp{a}, nil, bindings, live); err != nil || !slices.Equal(check, []string{a.ID}) {
		t.Fatalf("a new replacement must be verified after reload: %v, %v", check, err)
	}
	o.quickPlan = planQuickApps([]quickApp{a}, bindings, live)
	lua := genLua(o, true)
	if strings.Contains(lua, "original-command") || strings.Contains(lua, a.Replace) || strings.Contains(lua, "hl.unbind") || !strings.Contains(lua, "untouched-command") {
		t.Fatalf("generation changed state outside the owned binding:\n%s", lua)
	}
	for _, frag := range []string{`require("modules.quick_apps").configure`, `"SUPER + KP_1"`, `"SUPER + KP_End"`,
		`matchClass = "^org\\.example\\[app\\]$"`, `matchTitle = "^Document \\(draft\\) \\+ \\\\home$"`, `route = true, autostart = false`} {
		if !strings.Contains(lua, frag) {
			t.Errorf("missing %q from generated settings:\n%s", frag, lua)
		}
	}
	if !slices.Equal(o.quickPlan.apps[0].chords, []string{"SUPER + KP_1", "SUPER + KP_End"}) || len(o.quickPlan.builtin) != 0 {
		t.Fatal("custom replacement changed a shipped mapping or dropped an alias")
	}
	live = []liveQuickBind{{Key: "KP_1", Modmask: 64, Dispatcher: "function: 0x123", Description: quickAppDescription + a.ID}}
	o.Keybinds[0].Value = "changed-command"
	bindings = quickBindings(t.TempDir(), o)
	o.quickPlan = planQuickApps([]quickApp{a}, bindings, live)
	if bindings[0].token == a.Replace || len(o.quickPlan.apps[0].chords) != 0 || !strings.Contains(genLua(o, true), "changed-command") {
		t.Fatal("old consent suppressed a changed command")
	}
}

func TestQuickAppsUnusualRegisteredChords(t *testing.T) {
	keys, ok := normalizeQuickChord("KP_Page_Up + meta + CONTROL")
	if !ok || keys != "SUPER + CTRL + KP_9" {
		t.Fatalf("keypad/modifier alias normalized to %q, %t", keys, ok)
	}
	if keys, ok := normalizeQuickChord("SUPER + Ç"); !ok || keys != "SUPER + ccedilla" {
		t.Fatalf("Brazilian shortcut normalized to %q, %t", keys, ok)
	}
	chords := quickChords(keys)
	for _, b := range []liveQuickBind{
		{Key: "kp_page_up", Modmask: 68},
		{Keycode: 87, Modmask: 68},
		{Key: "KP_9", Modmask: 68, Submap: "resize", Universal: "true"},
	} {
		if conflict, _ := findQuickConflict(chords, nil, []liveQuickBind{b}, func(liveQuickBind) bool { return false }, false); conflict == nil || conflict.Token != "" {
			t.Errorf("did not safely report conflict with %+v", b)
		}
	}
	a := quickTestApp()
	a.Keys = keys
	live := []liveQuickBind{{Key: "KP_9", Modmask: 68, Dispatcher: "function: 0x123", Description: quickAppDescription + a.ID},
		{Key: "KP_Prior", Modmask: 68, Dispatcher: "function: 0x125", Description: quickAppDescription + a.ID}}
	if present, healthy := quickBindHealth(a, live); !present || !healthy {
		t.Fatal("owned aliases not recognized")
	}
	live = append(live, liveQuickBind{Key: "kp_prior", Modmask: 68, Dispatcher: "HL.Dispatcher(exec_cmd)"})
	if present, healthy := quickBindHealth(a, live); !present || healthy {
		t.Fatal("later additive manual bind did not suppress ownership health")
	}
}
