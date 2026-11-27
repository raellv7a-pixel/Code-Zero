package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"regexp"
	"strconv"
	"strings"

	wm "ryoku-wm"
)

const (
	quickAppDescription     = "Quick Apps: "
	quickBuiltinDescription = "Ryoku built-in exec: "
	quickCustomDescription  = "Ryoku custom exec: "
)

var quickModNames = map[string]string{
	"SUPER": "SUPER", "MOD4": "SUPER", "META": "SUPER", "WIN": "SUPER", "LOGO": "SUPER",
	"CTRL": "CTRL", "CONTROL": "CTRL", "ALT": "ALT", "MOD1": "ALT", "SHIFT": "SHIFT",
}

// Wayland modifier bits exported by `hyprctl -j binds`.
var quickModBits = map[string]uint32{"SHIFT": 1, "CTRL": 4, "ALT": 8, "SUPER": 64}
var quickModOrder = [...]string{"SUPER", "CTRL", "ALT", "SHIFT"}

var quickKeypadBase = func() map[string]string {
	m := map[string]string{"KP_Delete": "KP_Decimal"}
	for n := 0; n <= 9; n++ {
		digit := "KP_" + strconv.Itoa(n)
		for _, alias := range wm.NumpadAliases(digit) {
			m[alias] = digit
		}
	}
	return m
}()

var quickSymbolNames = func() map[string]string {
	m := make(map[string]string)
	for _, key := range strings.Fields(`Return Space Tab Escape Left Right Up Down BackSpace Delete Home End Prior Next Insert Print Pause Menu Scroll_Lock
		minus equal comma period slash backslash semicolon apostrophe bracketleft bracketright grave plus asterisk colon less greater ccedilla
		KP_Decimal KP_Delete KP_Enter KP_Add KP_Subtract KP_Multiply KP_Divide KP_Equal KP_Separator
		XF86AudioRaiseVolume XF86AudioLowerVolume XF86AudioMute XF86AudioMicMute XF86AudioPlay XF86AudioPause XF86AudioNext XF86AudioPrev
		XF86MonBrightnessUp XF86MonBrightnessDown XF86TouchpadToggle XF86TouchpadOn XF86TouchpadOff`) {
		m[strings.ToLower(key)] = key
	}
	for key := 'A'; key <= 'Z'; key++ {
		m[strings.ToLower(string(key))] = string(key)
	}
	for n := 1; n <= 35; n++ {
		k := "F" + strconv.Itoa(n)
		m[strings.ToLower(k)] = k
	}
	for n := 0; n <= 9; n++ {
		k := strconv.Itoa(n)
		m[k] = k
		k = "KP_" + k
		m[strings.ToLower(k)] = k
		for _, alias := range wm.NumpadAliases(k) {
			m[strings.ToLower(alias)] = alias
		}
	}
	return m
}()

var quickSymbolAliases = map[string]string{
	"page_up": "prior", "page_down": "next", "kp_page_up": "kp_prior", "kp_page_down": "kp_next",
	"ç": "ccedilla",
	",": "comma", ".": "period", "/": "slash", `\`: "backslash", ";": "semicolon",
	"'": "apostrophe", "[": "bracketleft", "]": "bracketright", "`": "grave", "-": "minus", "=": "equal",
}

func quickKeyName(key string) string {
	key = strings.ToLower(key)
	if alias := quickSymbolAliases[key]; alias != "" {
		return alias
	}
	return key
}

// quickChordParts accepts the same modifier spellings as Hyprland and exactly
// one keyboard key. Unrecognised key names are left for the caller: live binds
// can include symbols outside the Hub recorder's supported keyboard keys.
func quickChordParts(chord string) (mask uint32, key string, ok bool) {
	for {
		part, rest, more := strings.Cut(chord, "+")
		part = strings.TrimSpace(part)
		if part == "" {
			return 0, "", false
		}
		if mod := quickModNames[strings.ToUpper(part)]; mod != "" {
			bit := quickModBits[mod]
			if mask&bit != 0 {
				return 0, "", false
			}
			mask |= bit
		} else {
			if key != "" {
				return 0, "", false
			}
			key = quickKeyName(part)
		}
		if !more {
			return mask, key, key != ""
		}
		chord = rest
	}
}

func normalizeQuickChord(chord string) (string, bool) {
	mask, key, ok := quickChordParts(chord)
	if !ok || quickSymbolNames[key] == "" {
		return "", false
	}
	canonical := quickSymbolNames[key]
	if digit := quickKeypadBase[canonical]; digit != "" {
		canonical = digit
	}
	var parts [5]string
	n := 0
	for _, mod := range quickModOrder {
		if mask&quickModBits[mod] != 0 {
			parts[n] = mod
			n++
		}
	}
	parts[n] = canonical
	return strings.Join(parts[:n+1], " + "), true
}

func quickChords(keys string) []string {
	if strings.HasSuffix(keys, "KP_Decimal") {
		return []string{keys, strings.TrimSuffix(keys, "KP_Decimal") + "KP_Delete"}
	}
	return append([]string{keys}, wm.NumpadAliases(keys)...)
}

func exactQuickChord(a, b string) bool {
	amods, ak, aok := quickChordParts(a)
	bmods, bk, bok := quickChordParts(b)
	return aok && bok && amods == bmods && ak == bk
}

type liveQuickBind struct {
	Key            string `json:"key"`
	Keycode        uint32 `json:"keycode"`
	Modmask        uint32 `json:"modmask"`
	Submap         string `json:"submap"`
	Universal      string `json:"submap_universal"`
	CatchAll       bool   `json:"catch_all"`
	Dispatcher     string `json:"dispatcher"`
	Description    string `json:"description"`
	Release        bool   `json:"release"`
	Locked         bool   `json:"locked"`
	Mouse          bool   `json:"mouse"`
	Repeat         bool   `json:"repeat"`
	LongPress      bool   `json:"longPress"`
	NonConsuming   bool   `json:"non_consuming"`
	AutoConsuming  bool   `json:"auto_consuming"`
}

func registeredQuickBinds() ([]liveQuickBind, error) {
	return quickQuery[[]liveQuickBind]("binds")
}

func (b liveQuickBind) matches(chord string) bool {
	if b.CatchAll || b.Mouse || (b.Submap != "" && b.Submap != "reset" && b.Universal != "true") {
		return false
	}
	mods, key, ok := quickChordParts(chord)
	// IPC exposes a raw code but not the keymap for each input device. A
	// same-modifier physical binding is therefore conservatively unsafe.
	return ok && b.Modmask == mods && (b.Keycode != 0 || quickKeyName(b.Key) == key)
}

func (b liveQuickBind) plain(release bool) bool {
	return b.Keycode == 0 && b.Release == release && !b.Locked && !b.Mouse && !b.Repeat &&
		!b.LongPress && !b.NonConsuming && !b.AutoConsuming && b.Universal != "true"
}

func (b liveQuickBind) quickID() string {
	id, ok := strings.CutPrefix(b.Description, quickAppDescription)
	if ok && quickIDPattern.MatchString(id) && b.plain(false) && strings.HasPrefix(b.Dispatcher, "function: 0x") {
		return id
	}
	return ""
}

type managedQuickBind struct {
	chords      []string
	label       string
	description string
	token       string
	builtin     string
	custom      int
	release     bool
}

func quickFingerprint(parts ...string) string {
	// An unambiguous tuple of the original binding, with no process-local
	// Lua callback address that could change what a token consents to.
	raw, _ := json.Marshal(parts)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func customQuickDescription(k Keybind) string {
	if (k.Action != "" && k.Action != "exec") || strings.TrimSpace(k.Value) == "" {
		return ""
	}
	return quickCustomDescription + quickFingerprint("custom", wm.NormChord(k.Keys), k.Action, k.Value, strconv.FormatBool(k.Release))
}

var quickOwnedExec = regexp.MustCompile(`^owned_exec\(("[^"\\]*")\)\)\s*(?:--.*)?$`)

func quickBindings(modulesDir string, o Overrides) []managedQuickBind {
	var out []managedQuickBind
	entries := rebindEntries(o)
	unbound := o.Unbinds
	labels := make(map[string]string)
	for _, row := range append(wm.ShippedBinds(), hyprShellBinds...) {
		for _, chord := range row.Expand() {
			labels[wm.NormChord(chord)] = row.Label
			for _, alias := range wm.NumpadAliases(chord) {
				labels[wm.NormChord(alias)] = row.Label
			}
		}
	}
	for _, p := range parseBindsDir(modulesDir) {
		chord := p.combo
		if effective, has := entries[chord]; has {
			chord = effective
		}
		if chord == "" {
			continue
		}
		if removed := anyExactQuickChord(chord, unbound); removed {
			continue
		}
		label, inCatalog := labels[wm.NormChord(p.combo)]
		if !inCatalog {
			label = exclusiveRow(p, nil).Label
		}
		bind := managedQuickBind{chords: []string{chord}, label: label, builtin: p.combo, custom: -1}
		if m := quickOwnedExec.FindStringSubmatch(p.dispatcher); m != nil && inCatalog && p.module == "binds.lua" {
			bind.description = quickBuiltinDescription + unquoteLua(m[1])
			bind.token = quickFingerprint("builtin", p.combo, chord, bind.description)
		}
		out = append(out, bind)
	}
	for i, k := range o.Keybinds {
		if strings.TrimSpace(k.Keys) == "" || ((k.Action == "exec" || k.Action == "") && strings.TrimSpace(k.Value) == "") {
			continue
		}
		if _, notSupported := customUnhonored(k); notSupported {
			continue
		}
		bind := managedQuickBind{chords: append([]string{k.Keys}, wm.NumpadAliases(k.Keys)...), label: customLabel(k), custom: i, release: k.Release}
		if bind.description = customQuickDescription(k); bind.description != "" {
			bind.token = strings.TrimPrefix(bind.description, quickCustomDescription)
		}
		out = append(out, bind)
	}
	return out
}

func anyExactQuickChord(chord string, chords []string) bool {
	for _, other := range chords {
		if exactQuickChord(chord, other) {
			return true
		}
	}
	return false
}

type quickConflict struct {
	Label string `json:"label"`
	Token string `json:"token"`
}

// Resolve against both the model that will be rendered and the actual live
// registry. A manual same-type dispatcher is not proof of ownership; it must
// also carry the exact marker from the current, uniquely identified source.
func findQuickConflict(chords []string, planned []managedQuickBind, live []liveQuickBind, ignoreQuick func(liveQuickBind) bool, allowAbsent bool) (*quickConflict, *managedQuickBind) {
	var owner *managedQuickBind
	for i := range planned {
		p := &planned[i]
		for _, chord := range chords {
			if anyExactQuickChord(chord, p.chords) {
				if owner != nil {
					return &quickConflict{Label: "Multiple existing shortcuts"}, nil
				}
				owner = p
				break
			}
		}
	}
	seen := make(map[string]bool)
	for _, b := range live {
		for _, chord := range chords {
			if !b.matches(chord) || ignoreQuick(b) {
				continue
			}
			if owner != nil && owner.token != "" && b.Dispatcher == "HL.Dispatcher(exec_cmd)" && b.Description == owner.description &&
				b.plain(owner.release) && anyExactQuickChord(chord, owner.chords) && !seen[chord] {
				seen[chord] = true
				continue
			}
			label := "Manual or unsupported Hyprland binding"
			if b.Description != "" {
				label = b.Description
			} else if owner != nil && owner.token == "" {
				label = owner.label
			}
			return &quickConflict{Label: label}, nil
		}
	}
	if owner == nil {
		return nil, nil
	}
	if owner.token == "" || (len(seen) == 0 && !allowAbsent) {
		return &quickConflict{Label: owner.label}, nil
	}
	return &quickConflict{Label: owner.label, Token: owner.token}, owner
}

type quickAppRender struct {
	quickApp
	chords []string
}

type quickAppPlan struct {
	apps    []quickAppRender
	builtin []string
	custom  map[int]bool
}

func planQuickApps(apps []quickApp, bindings []managedQuickBind, live []liveQuickBind) quickAppPlan {
	var plan quickAppPlan
	for _, app := range apps {
		if !app.Enabled {
			continue
		}
		chords := quickChords(app.Keys)
		conflict, bind := findQuickConflict(chords, bindings, live, func(b liveQuickBind) bool { return b.quickID() != "" }, true)
		if conflict != nil {
			if bind == nil || app.Replace != bind.token {
				// A newer desktop bind wins; the Quick App's rule and start
				// policies remain, but the obsolete consent suppresses nothing.
				chords = nil
			} else if bind.builtin != "" {
				plan.builtin = append(plan.builtin, bind.builtin)
			} else {
				if plan.custom == nil {
					plan.custom = make(map[int]bool)
				}
				plan.custom[bind.custom] = true
			}
		}
		plan.apps = append(plan.apps, quickAppRender{quickApp: app, chords: chords})
	}
	return plan
}

func genQuickApps(apps []quickAppRender) string {
	if len(apps) == 0 {
		return ""
	}
	var b strings.Builder
	b.WriteString("require(\"modules.quick_apps\").configure({\n")
	for _, app := range apps {
		classRE := "^" + regexp.QuoteMeta(app.WindowClass) + "$"
		titleRE := ""
		if app.WindowTitle != "" {
			titleRE = "^" + regexp.QuoteMeta(app.WindowTitle) + "$"
		}
		fmt.Fprintf(&b, "  { id = %s, desktopId = %s, name = %s, icon = %s, chords = {", luaStr(app.ID), luaStr(app.DesktopID), luaStr(app.Name), luaStr(app.Icon))
		for _, chord := range app.chords {
			fmt.Fprintf(&b, " %s,", luaStr(chord))
		}
		fmt.Fprintf(&b, " }, windowClass = %s, windowTitle = %s, matchClass = %s, matchTitle = %s, route = %t, autostart = %t, floating = %t, width = %d, height = %d },\n",
			luaStr(app.WindowClass), luaStr(app.WindowTitle), luaStr(classRE), luaStr(titleRE), app.Route, app.Autostart, app.Floating, app.Width, app.Height)
	}
	b.WriteString("})\n")
	return b.String()
}
