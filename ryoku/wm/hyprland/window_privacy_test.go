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
	rules, err := changePrivacyRules(base.rules, []string{"add-app", "org.App", "org.App.desktop"})
	if err != nil {
		t.Fatal(err)
	}
	id := rules[0].ID
	if _, err := changePrivacyRules(rules, []string{"add-app", "org.App", "different-entry.desktop"}); err == nil {
		t.Fatal("duplicate exact selector accepted")
	}
	rules, err = changePrivacyRules(rules, []string{"disable", id})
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
	rules, err = changePrivacyRules(rules, []string{"enable", id})
	if err != nil || !rules[0].Enabled {
		t.Fatalf("enable after reload = %v, %v", rules, err)
	}
	rules, err = changePrivacyRules(rules, []string{"remove", id})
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
