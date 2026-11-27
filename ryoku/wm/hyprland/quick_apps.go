package main

import (
	"bufio"
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"
)

const quickWorkspacePrefix = "special:ryoku-quick-"

var (
	quickIDPattern      = regexp.MustCompile(`^[0-9a-f]{16}$`)
	quickReplacePattern = regexp.MustCompile(`^[0-9a-f]{64}$`)
	quickDesktopPattern = regexp.MustCompile(`^[A-Za-z0-9_][A-Za-z0-9_.-]*\.desktop$`)
)

type quickApp struct {
	ID          string `json:"id"`
	DesktopID   string `json:"desktopId"`
	Name        string `json:"name"`
	Icon        string `json:"icon"`
	Keys        string `json:"keys"`
	WindowClass string `json:"windowClass"`
	WindowTitle string `json:"windowTitle"`
	Enabled     bool   `json:"enabled"`
	Route       bool   `json:"route"`
	Autostart   bool   `json:"autostart"`
	Floating    bool   `json:"floating"`
	Width       int    `json:"width"`
	Height      int    `json:"height"`
	Replace     string `json:"replace"`
}

func decodeQuickApps(raw []byte) ([]quickApp, error) {
	if !utf8.Valid(raw) {
		return nil, errors.New("Quick Apps must be valid UTF-8")
	}
	var rows []json.RawMessage
	if err := json.Unmarshal(raw, &rows); err != nil || rows == nil {
		return nil, errors.New("Quick Apps must be a JSON array")
	}
	if len(rows) > 128 {
		return nil, errors.New("Quick Apps accepts at most 128 records")
	}
	apps := make([]quickApp, len(rows))
	for i, row := range rows {
		var fields map[string]json.RawMessage
		if err := json.Unmarshal(row, &fields); err != nil || fields == nil {
			return nil, fmt.Errorf("Quick App %d must be an object", i+1)
		}
		for field, value := range fields {
			if bytes.Equal(value, []byte("null")) {
				return nil, fmt.Errorf("Quick App %d: %s cannot be null", i+1, field)
			}
		}
		dec := json.NewDecoder(bytes.NewReader(row))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&apps[i]); err != nil {
			return nil, fmt.Errorf("Quick App %d: %w", i+1, err)
		}
	}
	return apps, nil
}

// A nil previous list means validating the authoritative store: IDs are already
// assigned. A nonnil list is a save proposal: only existing IDs may be supplied.
func validateQuickApps(apps, previous []quickApp) error {
	ids := make(map[string]bool, len(apps))
	old := make(map[string]bool, len(previous))
	for _, app := range previous {
		old[app.ID] = true
	}
	for i := range apps {
		a := &apps[i]
		fail := func(reason string) error { return fmt.Errorf("Quick App %d: %s", i+1, reason) }
		switch {
		case a.ID == "" && previous != nil:
			for a.ID == "" || old[a.ID] || ids[a.ID] {
				var id [8]byte
				if _, err := rand.Read(id[:]); err != nil {
					return err
				}
				a.ID = hex.EncodeToString(id[:])
			}
		case !quickIDPattern.MatchString(a.ID) || (previous != nil && !old[a.ID]):
			return fail("invalid or unknown id")
		}
		if ids[a.ID] {
			return fail("duplicate id")
		}
		ids[a.ID] = true
		if len(a.DesktopID) > 255 || !quickDesktopPattern.MatchString(a.DesktopID) {
			return fail("choose an application by its .desktop ID")
		}
		a.Name = strings.TrimSpace(a.Name)
		if a.Name == "" || !quickText(a.Name, 256) {
			return fail("enter a valid application name")
		}
		if !quickText(a.Icon, 1024) {
			return fail("invalid icon name or path")
		}
		if strings.TrimSpace(a.WindowClass) == "" || !quickText(a.WindowClass, 512) || !quickText(a.WindowTitle, 4096) {
			return fail("enter an exact initial window class and optional title")
		}
		keys, ok := normalizeQuickChord(a.Keys)
		if !ok {
			return fail("shortcut must be a supported keyboard key with optional modifiers")
		}
		a.Keys = keys
		if a.Width < 0 || a.Width > 16384 || a.Height < 0 || a.Height > 16384 {
			return fail("width and height must be between 1 and 16384 pixels, or 0 for automatic")
		}
		if a.Replace != "" && !quickReplacePattern.MatchString(a.Replace) {
			return fail("invalid shortcut replacement token")
		}
		for _, b := range apps[:i] {
			if !a.Enabled || !b.Enabled {
				continue
			}
			if a.Keys == b.Keys {
				return fail("shortcut is already used by " + b.Name)
			}
			if a.WindowClass == b.WindowClass && (a.WindowTitle == b.WindowTitle || a.WindowTitle == "" || b.WindowTitle == "") {
				return fail("window match overlaps " + b.Name)
			}
		}
	}
	return nil
}

func quickText(s string, max int) bool {
	return len(s) <= max && !strings.ContainsFunc(s, unicode.IsControl)
}

func readQuickApps(path string) ([]quickApp, error) {
	raw, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return []quickApp{}, nil
	}
	if err != nil {
		return nil, err
	}
	var ns neutralStore
	if err := json.Unmarshal(raw, &ns); err != nil {
		return nil, fmt.Errorf("read desktop store: %w", err)
	}
	raw, ok := ns.WM.Hyprland["quickApps"]
	if !ok {
		return []quickApp{}, nil
	}
	apps, err := decodeQuickApps(raw)
	if err == nil {
		err = validateQuickApps(apps, nil)
	}
	return apps, err
}

// The XDG ID is the path relative to applications/, with separators replaced
// by dashes. Earlier data directories win, including Hidden tombstones.
func checkQuickDesktopIDs(apps, previous []quickApp) error {
	known := make(map[string]string, len(previous))
	for _, app := range previous {
		known[app.ID] = app.DesktopID
	}
	wanted := make(map[string]bool)
	for _, app := range apps {
		if known[app.ID] != app.DesktopID {
			wanted[app.DesktopID] = true
		}
	}
	if len(wanted) == 0 {
		return nil
	}
	dataHome := os.Getenv("XDG_DATA_HOME")
	if !filepath.IsAbs(dataHome) {
		home, _ := os.UserHomeDir()
		dataHome = filepath.Join(home, ".local", "share")
	}
	dataDirs := os.Getenv("XDG_DATA_DIRS")
	if dataDirs == "" {
		dataDirs = "/usr/local/share:/usr/share"
	}
	for _, dir := range append([]string{dataHome}, filepath.SplitList(dataDirs)...) {
		if !filepath.IsAbs(dir) {
			continue
		}
		root := filepath.Join(dir, "applications")
		if err := filepath.WalkDir(root, func(path string, entry fs.DirEntry, err error) error {
			if err != nil || entry.IsDir() || !strings.HasSuffix(entry.Name(), ".desktop") {
				return nil
			}
			rel, _ := filepath.Rel(root, path)
			id := strings.ReplaceAll(filepath.ToSlash(rel), "/", "-")
			if !wanted[id] {
				return nil
			}
			if !quickDesktopApplication(path) {
				return fmt.Errorf("%s does not identify an installed application", id)
			}
			delete(wanted, id)
			if len(wanted) == 0 {
				return fs.SkipAll
			}
			return nil
		}); err != nil {
			return err // An invalid entry shadows lower XDG roots.
		}
		if len(wanted) == 0 {
			return nil
		}
	}
	for _, app := range apps {
		if wanted[app.DesktopID] {
			return fmt.Errorf("%s does not identify an installed application", app.DesktopID)
		}
	}
	return nil
}

func quickDesktopApplication(path string) bool {
	info, err := os.Stat(path)
	if err != nil || !info.Mode().IsRegular() {
		return false
	}
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	defer f.Close()
	var inEntry, app, launcher, hidden bool
	s := bufio.NewScanner(io.LimitReader(f, 1<<20))
	for s.Scan() {
		line := strings.TrimSpace(s.Text())
		if strings.HasPrefix(line, "[") {
			if inEntry {
				break
			}
			inEntry = line == "[Desktop Entry]"
			continue
		}
		if !inEntry {
			continue
		}
		key, value, _ := strings.Cut(line, "=")
		switch key {
		case "Type":
			app = value == "Application"
		case "Exec":
			launcher = launcher || value != ""
		case "DBusActivatable":
			launcher = launcher || value == "true"
		case "Hidden":
			hidden = value == "true"
		}
	}
	return s.Err() == nil && app && launcher && !hidden
}
