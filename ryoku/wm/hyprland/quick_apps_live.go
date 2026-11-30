package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"sort"
	"strings"
)

type quickWindow struct {
	Class        string `json:"class"`
	Title        string `json:"title"`
	InitialClass string `json:"initialClass"`
	InitialTitle string `json:"initialTitle"`
}

type quickClient struct {
	quickWindow
	Workspace struct {
		Address string `json:"address"`
	} `json:"workspace"`
}

type quickInspectResult struct {
	Conflict       *quickConflict           `json:"conflict"`
	Windows        []quickWindow            `json:"windows"`
	ExternalRoutes []externalQuickWorkspace `json:"externalRoutes,omitempty"`
}

type quickSavePlan struct {
	Records        []quickApp `json:"records"`
	CheckBinds     []string   `json:"checkBinds"`
	BaselineErrors []string   `json:"baselineErrors"`
	Abandoned      []string   `json:"abandoned"`
}

func quickQuery[T any](name string) (T, error) {
	var result T
	ensureLiveSignature()
	out, err := query(name)
	if err != nil {
		return result, fmt.Errorf("read live %s: %w", name, err)
	}
	if err := json.Unmarshal(out, &result); err != nil {
		return result, fmt.Errorf("decode live %s: %w", name, err)
	}
	return result, nil
}

func runQuickApps(args []string) error {
	enc := json.NewEncoder(stdout)
	switch {
	case len(args) == 3 && args[0] == "inspect":
		result, err := inspectQuickApps(args[1], args[2])
		if err != nil {
			return err
		}
		return enc.Encode(result)
	case len(args) == 2 && args[0] == "prepare":
		result, err := prepareQuickApps([]byte(args[1]))
		if err != nil {
			return err
		}
		return enc.Encode(result)
	case len(args) == 2 && args[0] == "finish":
		var plan quickSavePlan
		if err := json.Unmarshal([]byte(args[1]), &plan); err != nil {
			return err
		}
		return finishQuickApps(plan)
	case len(args) == 1 && args[0] == "reconcile":
		return reconcileQuickApps()
	default:
		return errors.New("quick-apps needs inspect <id> <chord>, prepare <json>, finish <plan>, or reconcile")
	}
}

func inspectQuickApps(id, chord string) (quickInspectResult, error) {
	result := quickInspectResult{Windows: []quickWindow{}}
	if id != "" && !quickIDPattern.MatchString(id) {
		return result, errors.New("invalid Quick App id")
	}
	if chord != "" {
		keys, ok := normalizeQuickChord(chord)
		if !ok {
			return result, errors.New("shortcut must be a supported keyboard key with optional modifiers")
		}
		apps, err := readQuickApps(desktopStorePath())
		if err != nil {
			return result, err
		}
		for _, app := range apps {
			if app.Enabled && app.ID != id && app.Keys == keys {
				result.Conflict = &quickConflict{Label: app.Name}
				break
			}
		}
		if result.Conflict == nil {
			binds, err := registeredQuickBinds()
			if err != nil {
				return result, err
			}
			planned := quickBindings(hyprModulesDir(), loadStore(desktopStorePath()))
			chords := quickChords(keys)
			result.Conflict, _ = findQuickConflict(chords, planned, binds, func(b liveQuickBind) bool {
				return id != "" && b.quickID() == id
			}, alreadyReplaced(id, keys, apps, binds, planned))
		}
	}
	clients, err := quickQuery[[]quickClient]("clients")
	if err != nil {
		return result, err
	}
	if id == "" && chord == "" {
		source, home := activePrivacyConfig()
		result.ExternalRoutes = discoverQuickWorkspaces(source, home)
	}
	for _, c := range clients {
		if c.InitialClass != "" {
			result.Windows = append(result.Windows, c.quickWindow)
		}
	}
	sort.SliceStable(result.Windows, func(i, j int) bool {
		a, b := result.Windows[i], result.Windows[j]
		if a.Class != b.Class {
			return a.Class < b.Class
		}
		return a.Title < b.Title
	})
	return result, nil
}

func alreadyReplaced(id, keys string, old []quickApp, live []liveQuickBind, planned []managedQuickBind) bool {
	for _, app := range old {
		if app.ID != id || !app.Enabled || app.Keys != keys || app.Replace == "" {
			continue
		}
		for _, owner := range planned {
			if owner.token != app.Replace {
				continue
			}
			for _, b := range live {
				if b.quickID() == id && b.matches(keys) {
					return true
				}
			}
		}
	}
	return false
}

func prepareQuickApps(raw []byte) (quickSavePlan, error) {
	var result quickSavePlan
	old, err := readQuickApps(desktopStorePath())
	if err != nil {
		return result, err
	}
	apps, err := decodeQuickApps(raw)
	if err != nil {
		return result, err
	}
	if err := validateQuickApps(apps, old); err != nil {
		return result, err
	}
	if err := checkQuickDesktopIDs(apps, old); err != nil {
		return result, err
	}
	binds, err := registeredQuickBinds()
	if err != nil {
		return result, err
	}
	planned := quickBindings(hyprModulesDir(), loadStore(desktopStorePath()))
	result.CheckBinds, err = checkQuickConflicts(apps, old, planned, binds)
	if err != nil {
		return result, err
	}
	result.Records = apps
	result.BaselineErrors, err = quickQuery[[]string]("configerrors")
	if err != nil {
		return result, err
	}
	for _, app := range old {
		if app.Enabled && !slices.ContainsFunc(apps, func(a quickApp) bool { return a.ID == app.ID && a.Enabled }) {
			result.Abandoned = append(result.Abandoned, app.ID)
		}
	}
	return result, nil
}

func checkQuickConflicts(apps, old []quickApp, planned []managedQuickBind, binds []liveQuickBind) ([]string, error) {
	oldChords := make(map[string][]string, len(old))
	for _, app := range old {
		if app.Enabled {
			oldChords[app.ID] = quickChords(app.Keys)
		}
	}
	var check []string
	for _, a := range apps {
		if !a.Enabled && a.Replace == "" {
			continue
		}
		// An unrelated edit must not fail because a previously configured app
		// is currently suspended by a user's manual binding.
		if a.Enabled && slices.Contains(old, a) {
			if _, healthy := quickBindHealth(a, binds); !healthy {
				continue
			}
		}
		// Disabling does not authorize a replacement. An existing app may
		// always be disabled even when its former consent is now stale.
		if !a.Enabled && slices.ContainsFunc(old, func(b quickApp) bool {
			return a.ID == b.ID && a.Keys == b.Keys && a.Replace == b.Replace
		}) {
			continue
		}
		chords := quickChords(a.Keys)
		conflict, _ := findQuickConflict(chords, planned, binds, func(b liveQuickBind) bool {
			for _, chord := range oldChords[b.quickID()] {
				if b.matches(chord) {
					return true
				}
			}
			return false
		}, alreadyReplaced(a.ID, a.Keys, old, binds, planned))
		if a.Replace != "" && (conflict == nil || conflict.Token != a.Replace) {
			return nil, fmt.Errorf("%s: the original shortcut changed; review %s again", a.Name, a.Keys)
		}
		if a.Enabled && conflict != nil && (conflict.Token == "" || conflict.Token != a.Replace) {
			return nil, fmt.Errorf("%s: %s conflicts with %s", a.Name, a.Keys, conflict.Label)
		}
		if a.Enabled {
			check = append(check, a.ID)
		}
	}
	return check, nil
}

func finishQuickApps(plan quickSavePlan) error {
	stored, err := readQuickApps(desktopStorePath())
	if err != nil {
		return err
	}
	if !slices.Equal(stored, plan.Records) {
		return errors.New("Quick Apps store changed during the save")
	}
	configErrors, err := quickQuery[[]string]("configerrors")
	if err != nil {
		return err
	}
	baseline := make(map[string]int, len(plan.BaselineErrors))
	for _, err := range plan.BaselineErrors {
		baseline[err]++
	}
	for _, line := range configErrors {
		if baseline[line] == 0 {
			return fmt.Errorf("Hyprland could not apply Quick Apps: %s", line)
		}
		baseline[line]--
	}
	binds, err := registeredQuickBinds()
	if err != nil {
		return err
	}
	for _, app := range stored {
		if app.Enabled && slices.Contains(plan.CheckBinds, app.ID) {
			if _, ok := quickBindHealth(app, binds); !ok {
				return fmt.Errorf("Hyprland did not register %s exclusively for %s", app.Keys, app.Name)
			}
		}
	}
	for _, id := range plan.Abandoned {
		if !quickIDPattern.MatchString(id) || slices.ContainsFunc(stored, func(a quickApp) bool { return a.ID == id && a.Enabled }) {
			return errors.New("invalid abandoned Quick App workspace")
		}
	}
	return releaseQuickWorkspaces(plan.Abandoned)
}

// Report whether any owned alias is present, and whether every alias is
// exclusively ours. A later user.lua override may remove just one alias.
func quickBindHealth(app quickApp, binds []liveQuickBind) (present, healthy bool) {
	healthy = true
	for _, chord := range quickChords(app.Keys) {
		own, total := 0, 0
		for _, bind := range binds {
			if bind.matches(chord) {
				total++
				if bind.quickID() == app.ID {
					own++
				}
			}
		}
		present = present || own != 0
		healthy = healthy && total == 1 && own == 1
	}
	return present, healthy
}

func reconcileQuickApps() error {
	apps, err := readQuickApps(desktopStorePath())
	if err != nil || len(apps) == 0 {
		return err
	}
	binds, err := registeredQuickBinds()
	if err != nil {
		return err
	}
	var lua strings.Builder
	for _, app := range apps {
		if !app.Enabled {
			continue
		}
		present, healthy := quickBindHealth(app, binds)
		if present && !healthy {
			fmt.Fprintf(&lua, "require(\"modules.quick_apps\").suspend(%s);", luaStr(app.ID))
		}
	}
	if lua.Len() != 0 {
		return evalLua(lua.String())
	}
	return nil
}

func releaseQuickWorkspaces(ids []string) error {
	if len(ids) == 0 {
		return nil
	}
	workspaces := make(map[string]bool, len(ids))
	for _, id := range ids {
		workspaces[quickWorkspacePrefix+id] = true
	}
	// Use current workspace objects, not snapshot addresses: a window moved
	// into another workspace between the query and eval must be left alone.
	if err := evalLua(releaseQuickLua(ids)); err != nil {
		return err
	}
	clients, err := quickQuery[[]quickClient]("clients")
	if err != nil {
		return err
	}
	if slices.ContainsFunc(clients, func(c quickClient) bool { return workspaces[c.Workspace.Address] }) {
		return errors.New("Hyprland left windows in an abandoned Quick App workspace")
	}
	return nil
}

func releaseQuickLua(ids []string) string {
	var lua strings.Builder
	lua.WriteString("local sources = {")
	for _, id := range ids {
		fmt.Fprintf(&lua, "%s,", luaStr(quickWorkspacePrefix+id))
	}
	lua.WriteString(`}
local function visible_normal(ws)
    return ws and ws.visible and not ws.special
end
local fallback = hl.get_active_workspace()
if not visible_normal(fallback) then
    for _, mon in ipairs(hl.get_monitors()) do
        if mon.enabled and not mon.is_mirror and visible_normal(mon.active_workspace) then
            fallback = mon.active_workspace
            break
        end
    end
end
local moves = {}
for _, name in ipairs(sources) do
    local source = hl.get_workspace(name)
    if source and source.special then
        for _, win in ipairs(hl.get_workspace_windows(source)) do
            local mon = win.monitor
            local dest = mon and mon.enabled and not mon.is_mirror and mon.active_workspace
            if not visible_normal(dest) then dest = fallback end
            if not visible_normal(dest) then error("no visible normal workspace for a Quick App window") end
            moves[#moves + 1] = { workspace = dest, window = win, follow = false }
        end
    end
end
for _, move in ipairs(moves) do
    hl.dispatch(hl.dsp.window.move(move))
end
for _, mon in ipairs(hl.get_monitors()) do
    local overlay = mon.active_special_workspace
    if overlay then
        for _, name in ipairs(sources) do
            if overlay.addressable_name == name then
                mon:set_special_workspace(nil)
                break
            end
        end
    end
end`)
	return lua.String()
}
