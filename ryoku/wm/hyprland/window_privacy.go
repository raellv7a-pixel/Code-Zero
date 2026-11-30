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
	ID           string        `json:"id"`
	AppID        string        `json:"appId"`
	InitialTitle string        `json:"initialTitle"`
	Title        string        `json:"title"`
	Effective    privacyEffect `json:"effective"`
	class        string
}

type privacyEffect string

const (
	privacyUnknown  privacyEffect = "unknown"
	privacyExcluded privacyEffect = "excluded"
	privacyIncluded privacyEffect = "notExcluded"
)

type privacyObserved struct {
	Excluded    int `json:"excluded"`
	NotExcluded int `json:"notExcluded"`
	Unknown     int `json:"unknown"`
}

type privacyRuleState struct {
	ID           string           `json:"id"`
	AppID        string           `json:"appId,omitempty"`
	InitialTitle string           `json:"initialTitle,omitempty"`
	DesktopID    string           `json:"desktopId,omitempty"`
	Source       string           `json:"source"`
	Target       string           `json:"target"`
	Name         string           `json:"name,omitempty"`
	Location     string           `json:"location,omitempty"`
	Policy       string           `json:"policy"`
	Observed     *privacyObserved `json:"observed,omitempty"`
}

type privacyState struct {
	Rules             []privacyRuleState `json:"rules"`
	Windows           []privacyWindow    `json:"windows"`
	CanEdit           bool               `json:"canEdit"`
	ManagedReadable   bool               `json:"managedReadable"`
	DiscoveryReadable bool               `json:"discoveryReadable"`
	WindowsAvailable  bool               `json:"windowsAvailable"`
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

// Read-only discovery and observations are available without Ryoku's module.
// Editing still requires its live revision, independently of the capability.
func windowPrivacySupported(version string) bool {
	return privacyVersionSupported(version)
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
		Class        string `json:"class"`
		Mapped       bool   `json:"mapped"`
	}
	if err := json.Unmarshal(out, &clients); err != nil {
		return nil, err
	}
	windows := make([]privacyWindow, 0, len(clients))
	for _, c := range clients {
		if c.Mapped && privacyWindowID.MatchString(c.ID) && privacyText(c.AppID, 512) && privacyText(c.InitialTitle, 4096) {
			windows = append(windows, privacyWindow{
				ID: c.ID, AppID: c.AppID, InitialTitle: c.InitialTitle, Title: c.Title,
				class: c.Class, Effective: privacyUnknown,
			})
		}
	}
	return windows, nil
}

var privacyWindowID = regexp.MustCompile(`\A[0-9a-fA-F]{1,32}\z`)

func readPrivacyEffects(windows []privacyWindow) {
	// The stable compositor-issued hexadecimal selector prevents address reuse
	// and cannot inject another command into the read-only batch.
	for start := 0; start < len(windows); start += 64 {
		batch := windows[start:min(start+64, len(windows))]
		var request strings.Builder
		for i, window := range batch {
			if i > 0 {
				request.WriteByte(';')
			}
			request.WriteString("j/getprop stableid:")
			request.WriteString(window.ID)
			request.WriteString(" no_screen_share")
		}
		out, err := ctl("--batch", request.String())
		if err == nil {
			decodePrivacyEffects(batch, out)
		}
	}
}

func decodePrivacyEffects(windows []privacyWindow, out []byte) {
	// Socket1 separates responses with three newlines. An individual window
	// can close between inventory and getprop; its result remains unknown.
	replies := bytes.Split(bytes.TrimSpace(out), []byte("\n\n\n"))
	if len(replies) != len(windows) {
		return
	}
	for i, reply := range replies {
		var prop struct {
			Excluded *bool `json:"no_screen_share"`
		}
		if json.Unmarshal(reply, &prop) == nil && prop.Excluded != nil {
			windows[i].Effective = privacyIncluded
			if *prop.Excluded {
				windows[i].Effective = privacyExcluded
			}
		}
	}
}

func (rule privacyRule) matches(window privacyWindow) bool {
	return rule.AppID == window.AppID && (!rule.Window || rule.InitialTitle == window.InitialTitle)
}

func (rule externalPrivacyRule) matchesWindow(window privacyWindow) bool {
	for key, expr := range rule.matches {
		var value string
		switch key {
		case "initial_class":
			value = window.AppID
		case "class":
			value = window.class
		case "initial_title":
			value = window.InitialTitle
		case "title":
			value = window.Title
		}
		if !expr.MatchString(value) {
			return false
		}
	}
	return true
}

func observePrivacyWindows(windows []privacyWindow, match func(privacyWindow) bool) *privacyObserved {
	var observed privacyObserved
	for _, window := range windows {
		if !match(window) {
			continue
		}
		switch window.Effective {
		case privacyExcluded:
			observed.Excluded++
		case privacyIncluded:
			observed.NotExcluded++
		default:
			observed.Unknown++
		}
	}
	return &observed
}

func collectPrivacyState(cfg privacyConfig, managedReadable bool, discovered privacyDiscovery) privacyState {
	windows, err := readPrivacyWindows()
	state := privacyState{
		Rules:             make([]privacyRuleState, 0, len(cfg.rules)+len(discovered.rules)),
		Windows:           windows,
		CanEdit:           managedReadable && discovered.managed,
		ManagedReadable:   managedReadable,
		DiscoveryReadable: discovered.readable,
		WindowsAvailable:  err == nil,
	}
	if state.Windows == nil {
		state.Windows = []privacyWindow{}
	}
	readPrivacyEffects(state.Windows)
	for _, rule := range cfg.rules {
		row := privacyRuleState{
			ID: rule.ID, AppID: rule.AppID, InitialTitle: rule.InitialTitle, DesktopID: rule.DesktopID,
			Source: "managed", Target: "app", Policy: "exclude",
		}
		if rule.Window {
			row.Target = "window"
		}
		if !rule.Enabled {
			row.Policy = "disabled"
		}
		if state.WindowsAvailable {
			row.Observed = observePrivacyWindows(state.Windows, rule.matches)
		}
		state.Rules = append(state.Rules, row)
	}
	for _, rule := range discovered.rules {
		if rule.file == "" { // Same-name updates with no literal capture effect.
			continue
		}
		location := rule.location()
		row := privacyRuleState{
			ID: location, AppID: rule.appID, InitialTitle: rule.initialTitle,
			Source: "external", Target: rule.target, Name: rule.name, Location: location, Policy: rule.policy,
		}
		if state.WindowsAvailable && rule.matches != nil {
			row.Observed = observePrivacyWindows(state.Windows, rule.matchesWindow)
		}
		state.Rules = append(state.Rules, row)
	}
	return state
}

func externalPrivacyCovers(rules []externalPrivacyRule, target privacyRule) bool {
	return slices.ContainsFunc(rules, func(rule externalPrivacyRule) bool {
		return rule.policy == "exclude" && rule.appID == target.AppID &&
			(rule.target == "app" || rule.target == "window" && target.Window && rule.initialTitle == target.InitialTitle)
	})
}

func managedAppPrivacyCovers(rules []privacyRule, target privacyRule) bool {
	return target.Window && slices.ContainsFunc(rules, func(rule privacyRule) bool {
		return rule.Enabled && !rule.Window && rule.AppID == target.AppID
	})
}

func runWindowPrivacy(args []string) error {
	if !windowPrivacySupported(probeVersion()) {
		return errors.New("window privacy requires the active Hyprland 0.57.2+ capture property")
	}
	if len(args) == 0 {
		return errors.New("window.privacy needs list, windows, add-app, add-window, enable, disable, or remove")
	}
	path := filepath.Join(ryokuConfigDir(), privacyFile)
	source, home := activePrivacyConfig()
	discovered := discoverExternalPrivacy(source, home)
	if args[0] == "list" || args[0] == "windows" {
		if len(args) != 1 {
			return fmt.Errorf("window.privacy %s takes no arguments", args[0])
		}
		cfg, err := readWindowPrivacy(path)
		return json.NewEncoder(stdout).Encode(collectPrivacyState(cfg, err == nil, discovered))
	}

	// Only held for the provider's read/modify/publish transaction, including
	// the reload acknowledgement, so concurrent panels cannot lose changes.
	if !discovered.managed {
		return errors.New("the active configuration does not declare the Ryoku window privacy module")
	}
	if err := os.MkdirAll(ryokuConfigDir(), 0o755); err != nil {
		return err
	}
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
	loaded, err := loadedPrivacyRevision()
	if err != nil || loaded != previous.revision {
		return errors.New("the compositor did not load the current managed window privacy configuration")
	}
	rules, err := changePrivacyRules(previous.rules, args, discovered.rules)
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
	return json.NewEncoder(stdout).Encode(collectPrivacyState(privacyConfig{rules: rules}, true, discovered))
}

func changePrivacyRules(rules []privacyRule, args []string, external []externalPrivacyRule) ([]privacyRule, error) {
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
		if windows[idx].AppID == "" {
			return nil, errors.New("the selected window has no application identity")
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
		if args[0] == "enable" && !rules[idx].Enabled {
			if externalPrivacyCovers(external, rules[idx]) {
				return nil, errors.New("the same exclusion is already declared in external configuration")
			}
			if managedAppPrivacyCovers(rules, rules[idx]) {
				return nil, errors.New("an enabled managed app rule already covers that window identity")
			}
		}
		rules[idx].Enabled = args[0] == "enable"
		return rules, nil
	default:
		return nil, fmt.Errorf("unknown window.privacy operation %q", args[0])
	}
	if slices.ContainsFunc(rules, func(r privacyRule) bool { return r.ID == add.ID }) {
		return nil, errors.New("a rule already matches that exact identity")
	}
	if externalPrivacyCovers(external, add) {
		return nil, errors.New("the same exclusion is already declared in external configuration")
	}
	if managedAppPrivacyCovers(rules, add) {
		return nil, errors.New("an enabled managed app rule already covers that window identity")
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
