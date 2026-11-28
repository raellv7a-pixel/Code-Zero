package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"syscall"
	"unicode/utf8"
)

const (
	privacyFile           = "hypr-window-privacy.lua"
	privacyHeader         = "-- Ryoku window privacy v1: "
	privacyRevisionPrefix = "ryoku-window-privacy-v1:"
)

type privacyRule struct {
	ID           string `json:"id"`
	AppID        string `json:"appId"`
	Window       bool   `json:"window,omitempty"`
	InitialTitle string `json:"initialTitle,omitempty"`
	DesktopID    string `json:"desktopId,omitempty"`
	Enabled      bool   `json:"enabled"`
}

type privacyWindow struct {
	ID           string `json:"id"`
	AppID        string `json:"appId"`
	InitialTitle string `json:"initialTitle"`
	Title        string `json:"title"`
}

type privacyConfig struct {
	rules    []privacyRule
	raw      []byte
	revision string
}

// 0.57.2's Lua rule API and capture renderer implement no_screen_share for
// capture sessions while leaving the local scene alone. Older versions are
// not part of this contract, even if they had a similarly named rule.
func privacyVersionSupported(version string) bool {
	core, _, _ := strings.Cut(strings.TrimPrefix(version, "v"), "+")
	parts := strings.Split(core, ".")
	if len(parts) != 3 {
		return false
	}
	var n [3]uint64
	for i, part := range parts {
		v, err := strconv.ParseUint(part, 10, 64)
		if err != nil {
			return false
		}
		n[i] = v
	}
	return n[0] != 0 || n[1] > 57 || n[1] == 57 && n[2] >= 2
}

func windowPrivacySupported(version string) bool {
	if !privacyVersionSupported(version) {
		return false
	}
	revision, err := loadedPrivacyRevision()
	return err == nil && strings.HasPrefix(revision, privacyRevisionPrefix)
}

// Do not require the module here: a session with an overriding config that
// never loads it cannot consume or order these rules correctly.
func loadedPrivacyRevision() (string, error) {
	out, err := ctl("repl", `local m = package.loaded["modules.window_privacy"]; return type(m) == "table" and m.revision or ""`)
	return strings.TrimSpace(string(out)), err
}

func privacyText(s string, max int) bool {
	return len(s) <= max && utf8.ValidString(s) && !strings.ContainsRune(s, 0)
}

func newPrivacyRule(appID, initialTitle, desktopID string) privacyRule {
	window := desktopID == ""
	selector := appID
	if window {
		selector += "\x00" + initialTitle
	}
	id := sha256.Sum256([]byte(selector))
	return privacyRule{ID: fmt.Sprintf("%x", id[:16]), AppID: appID, Window: window, InitialTitle: initialTitle, DesktopID: desktopID, Enabled: true}
}

func renderWindowPrivacy(rules []privacyRule) (body []byte, revision string) {
	records, _ := json.Marshal(rules)
	revision = fmt.Sprintf("%s%x", privacyRevisionPrefix, sha256.Sum256(records))
	var b bytes.Buffer
	b.WriteString(privacyHeader)
	b.Write(records)
	b.WriteByte('\n')
	for _, rule := range rules {
		if !rule.Enabled {
			continue
		}
		fmt.Fprintf(&b, `hl.window_rule({ name = "ryoku-window-privacy-%s", match = { initial_class = %s`, rule.ID, luaStr(privacyLiteral(rule.AppID)))
		if rule.Window {
			fmt.Fprintf(&b, ", initial_title = %s", luaStr(privacyLiteral(rule.InitialTitle)))
		}
		b.WriteString(" }, no_screen_share = true })\n")
	}
	fmt.Fprintf(&b, "return %s\n", luaStr(revision))
	return b.Bytes(), revision
}

// Hyprland uses RE2 FullMatch. The anchors make the intended equality explicit
// and keep a literal starting with "negative:" from becoming a negation.
func privacyLiteral(s string) string {
	return "^" + regexp.QuoteMeta(s) + "$"
}

func readWindowPrivacy(path string) (privacyConfig, error) {
	raw, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return privacyConfig{rules: []privacyRule{}, revision: privacyRevisionPrefix + "empty"}, nil
	}
	if err != nil {
		return privacyConfig{}, err
	}
	header, _, _ := bytes.Cut(raw, []byte{'\n'})
	data, ok := bytes.CutPrefix(header, []byte(privacyHeader))
	var rules []privacyRule
	if !ok || json.Unmarshal(data, &rules) != nil || rules == nil {
		return privacyConfig{}, fmt.Errorf("not a managed window privacy file: %s", path)
	}
	seen := make(map[string]struct{}, len(rules))
	for _, rule := range rules {
		if rule.AppID == "" || !privacyText(rule.AppID, 512) || !privacyText(rule.InitialTitle, 4096) ||
			!privacyText(rule.DesktopID, 512) || rule.Window != (rule.DesktopID == "") ||
			!rule.Window && rule.InitialTitle != "" || rule.ID != newPrivacyRule(rule.AppID, rule.InitialTitle, rule.DesktopID).ID {
			return privacyConfig{}, fmt.Errorf("invalid managed rule in %s", path)
		}
		if _, duplicate := seen[rule.ID]; duplicate {
			return privacyConfig{}, fmt.Errorf("duplicate managed rule in %s", path)
		}
		seen[rule.ID] = struct{}{}
	}
	canonical, revision := renderWindowPrivacy(rules)
	if !bytes.Equal(raw, canonical) {
		return privacyConfig{}, fmt.Errorf("refusing to replace edited window privacy file: %s", path)
	}
	return privacyConfig{rules: rules, raw: raw, revision: revision}, nil
}

func readPrivacyWindows() ([]privacyWindow, error) {
	out, err := query("clients")
	if err != nil {
		return nil, err
	}
	var clients []struct {
		ID           string `json:"stableId"`
		AppID        string `json:"initialClass"`
		InitialTitle string `json:"initialTitle"`
		Title        string `json:"title"`
	}
	if err := json.Unmarshal(out, &clients); err != nil {
		return nil, err
	}
	windows := make([]privacyWindow, 0, len(clients))
	for _, c := range clients {
		if c.ID != "" && c.AppID != "" && privacyText(c.AppID, 512) && privacyText(c.InitialTitle, 4096) {
			windows = append(windows, privacyWindow{ID: c.ID, AppID: c.AppID, InitialTitle: c.InitialTitle, Title: c.Title})
		}
	}
	return windows, nil
}

func runWindowPrivacy(args []string) error {
	if !windowPrivacySupported(probeVersion()) {
		return errors.New("window privacy requires the active Hyprland 0.57.2+ Lua integration")
	}
	if len(args) == 0 {
		return errors.New("window.privacy needs list, windows, add-app, add-window, enable, disable, or remove")
	}
	switch args[0] {
	case "list":
		if len(args) != 1 {
			return errors.New("window.privacy list takes no arguments")
		}
		cfg, err := readWindowPrivacy(filepath.Join(ryokuConfigDir(), privacyFile))
		if err != nil {
			return err
		}
		return json.NewEncoder(stdout).Encode(cfg.rules)
	case "windows":
		if len(args) != 1 {
			return errors.New("window.privacy windows takes no arguments")
		}
		windows, err := readPrivacyWindows()
		if err != nil {
			return err
		}
		return json.NewEncoder(stdout).Encode(windows)
	}

	// Only held for the provider's read/modify/publish transaction, including
	// the reload acknowledgement, so concurrent panels cannot lose changes.
	if err := os.MkdirAll(ryokuConfigDir(), 0o755); err != nil {
		return err
	}
	path := filepath.Join(ryokuConfigDir(), privacyFile)
	lock, err := os.OpenFile(path+".lock", os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return err
	}
	defer lock.Close()
	if err := syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		return fmt.Errorf("lock window privacy settings: %w", err)
	}
	previous, err := readWindowPrivacy(path)
	if err != nil {
		return err
	}
	rules, err := changePrivacyRules(previous.rules, args)
	if err != nil {
		return err
	}
	body, revision := renderWindowPrivacy(rules)
	if !bytes.Equal(body, previous.raw) {
		if err := atomicWrite(path, body, 0o600); err != nil {
			return err
		}
		if err := reloadWindowPrivacy(revision); err != nil {
			if previous.raw == nil {
				if restore := os.Remove(path); restore != nil {
					return errors.Join(err, restore)
				}
			} else {
				if restore := atomicWrite(path, previous.raw, 0o600); restore != nil {
					return errors.Join(err, restore)
				}
			}
			return errors.Join(err, reloadWindowPrivacy(previous.revision))
		}
	}
	return json.NewEncoder(stdout).Encode(rules)
}

func changePrivacyRules(rules []privacyRule, args []string) ([]privacyRule, error) {
	var add privacyRule
	switch args[0] {
	case "add-app":
		if len(args) != 3 || args[1] == "" || args[2] == "" || !privacyText(args[1], 512) || !privacyText(args[2], 512) {
			return nil, errors.New("add-app requires an exact app ID and desktop entry ID")
		}
		add = newPrivacyRule(args[1], "", args[2])
	case "add-window":
		if len(args) != 2 || args[1] == "" {
			return nil, errors.New("add-window requires one open-window ID")
		}
		windows, err := readPrivacyWindows()
		if err != nil {
			return nil, err
		}
		idx := slices.IndexFunc(windows, func(w privacyWindow) bool { return w.ID == args[1] })
		if idx < 0 {
			return nil, errors.New("the selected window is no longer available; refresh the window list")
		}
		add = newPrivacyRule(windows[idx].AppID, windows[idx].InitialTitle, "")
	case "enable", "disable", "remove":
		if len(args) != 2 {
			return nil, fmt.Errorf("%s requires one rule ID", args[0])
		}
		idx := slices.IndexFunc(rules, func(r privacyRule) bool { return r.ID == args[1] })
		if idx < 0 {
			return nil, errors.New("window privacy rule no longer exists")
		}
		if args[0] == "remove" {
			return slices.Delete(rules, idx, idx+1), nil
		}
		rules[idx].Enabled = args[0] == "enable"
		return rules, nil
	default:
		return nil, fmt.Errorf("unknown window.privacy operation %q", args[0])
	}
	if slices.ContainsFunc(rules, func(r privacyRule) bool { return r.ID == add.ID }) {
		return nil, errors.New("a rule already matches that exact identity")
	}
	return append(rules, add), nil
}

func reloadWindowPrivacy(expected string) error {
	out, err := ctl("reload")
	if err != nil {
		return err
	}
	if msg := strings.TrimSpace(string(out)); msg != "ok" {
		return fmt.Errorf("reload window privacy: %s", msg)
	}
	// Read diagnostics before the Lua REPL, which resets the parser's errors.
	out, err = ctl("configerrors")
	if err != nil {
		return err
	}
	for _, line := range strings.Split(string(out), "\n") {
		if strings.Contains(line, privacyFile) {
			return fmt.Errorf("window privacy rule rejected: %s", line)
		}
	}
	loaded, err := loadedPrivacyRevision()
	if err != nil {
		return err
	}
	if loaded != expected {
		return errors.New("the compositor did not load the new window privacy rules")
	}
	return nil
}
