package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
)

// A running Style-X shell publishes its resolved appearance. Without that
// snapshot, keep the existing Ryoku palette precedence: named scheme, live
// wallpaper, then signature defaults, with missing roles falling through.

// themeRoles are the Material roles the dashboard paints with, and the
// signature default each one falls back to (Tokens.qml's defaults).
var themeRoles = []struct{ key, base string }{
	{"surface", "#000000"},
	{"surfaceContainerLow", "#0a0a0a"},
	{"onSurface", "#cdc4ba"},
	{"onSurfaceVariant", "#b0a9a0"},
	{"inverseSurface", "#cdc4ba"},
	{"inverseOnSurface", "#000000"},
	{"primary", "#e2342a"},
}

var styleXRoles = [...]string{
	"primary", "onPrimary", "secondary", "onSecondary", "tertiary", "onTertiary",
	"background", "onBackground", "surface", "onSurface", "surfaceContainerLow",
	"surfaceContainer", "surfaceContainerHigh", "onSurfaceVariant", "outline",
	"outlineVariant", "inverseSurface", "inverseOnSurface", "error", "onError",
}

type styleXAppearance struct {
	Preset        string  `json:"preset"`
	FontUI        string  `json:"fontUi"`
	FontDisplay   string  `json:"fontDisplay"`
	FontMono      string  `json:"fontMono"`
	RadiusControl float64 `json:"radiusControl"`
	RadiusPanel   float64 `json:"radiusPanel"`
	Spacing       float64 `json:"spacing"`
	MotionMS      float64 `json:"motionMs"`
	Scale         float64 `json:"scale"`
}

type styleXMaterial struct {
	Glass bool `json:"glass"`
}

// Theme is what the dashboard needs to wear the desktop's look.
type Theme struct {
	Roles        map[string]string `json:"roles"`
	Source       string            `json:"source"` // "style-x", "scheme", "wallpaper", or "default"
	Appearance   *styleXAppearance `json:"appearance,omitempty"`
	Material     *styleXMaterial   `json:"material,omitempty"`
	ReduceMotion bool              `json:"reduceMotion"`
}

func cacheHome() string {
	if d := os.Getenv("XDG_CACHE_HOME"); d != "" {
		return d
	}
	return filepath.Join(home(), ".cache")
}

func stateHome() string {
	if d := os.Getenv("XDG_STATE_HOME"); d != "" {
		return d
	}
	return filepath.Join(home(), ".local", "state")
}

func readJSONObject(path string) map[string]any {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	var m map[string]any
	if json.Unmarshal(b, &m) != nil {
		return nil
	}
	return m
}

func usableHex(v any) (string, bool) {
	s, ok := v.(string)
	return s, ok && strings.HasPrefix(s, "#") && (len(s) == 7 || len(s) == 9)
}

func styleXTheme() (Theme, bool) {
	runtime := os.Getenv("XDG_RUNTIME_DIR")
	if runtime == "" {
		return Theme{}, false
	}
	b, err := os.ReadFile(filepath.Join(runtime, "code-zero-style-x-theme.json"))
	if err != nil {
		return Theme{}, false
	}
	var snapshot struct {
		Schema int `json:"schema"`
		Theme
	}
	if json.Unmarshal(b, &snapshot) != nil || snapshot.Schema != 1 || snapshot.Appearance == nil {
		return Theme{}, false
	}
	if a := snapshot.Appearance; a.Spacing <= 0 || a.Scale <= 0 || a.RadiusControl < 0 || a.RadiusPanel < 0 || a.MotionMS < 0 {
		return Theme{}, false
	}
	for _, role := range styleXRoles {
		v := snapshot.Roles[role]
		if len(v) != 7 || v[0] != '#' || strings.Trim(v[1:], "0123456789abcdefABCDEF") != "" {
			return Theme{}, false
		}
	}
	snapshot.Source = "style-x"
	return snapshot.Theme, true
}

// ThemeNow prefers the shell's resolved appearance over the legacy palette files.
func ThemeNow() Theme {
	if th, ok := styleXTheme(); ok {
		return th
	}
	shell := readJSONObject(filepath.Join(configHome(), "ryoku", "shell.json"))
	named, _ := shell["themePalette"].(map[string]any)

	follow := true
	if t := readJSONObject(filepath.Join(configHome(), "ryoku", "theme.json")); t != nil {
		if f, ok := t["followWallpaper"].(bool); ok {
			follow = f
		}
	}
	var wall map[string]any
	if follow {
		wall = readJSONObject(filepath.Join(cacheHome(), "ryoku", "colors.json"))
	}

	th := Theme{Roles: make(map[string]string, len(themeRoles)), Source: "default"}
	for _, r := range themeRoles {
		if v, ok := usableHex(named[r.key]); ok {
			th.Roles[r.key] = v
			th.Source = "scheme"
			continue
		}
		if v, ok := usableHex(wall[r.key]); ok {
			th.Roles[r.key] = v
			if th.Source == "default" {
				th.Source = "wallpaper"
			}
			continue
		}
		th.Roles[r.key] = r.base
	}
	if theme, ok := shell["theme"].(map[string]any); ok {
		if m, ok := theme["motion"].(map[string]any); ok {
			th.ReduceMotion, _ = m["reduce"].(bool)
		}
	}
	return th
}

// wallpaperKinds are the files the wallpaper endpoint will hand the page; the
// state file names whatever ryogami painted, and anything else is refused.
var wallpaperKinds = map[string]string{
	".jpg": "image", ".jpeg": "image", ".png": "image", ".webp": "image", ".gif": "image",
	".mp4": "video", ".webm": "video", ".mkv": "video", ".mov": "video",
}

// CurrentWallpaper reads the wallpaper ryogami reports as on screen
// (~/.local/state/ryoku-wallpaper, the file the overview backdrop and rice
// capture also read) and reports its path and kind, or ok=false when there is
// none or it is not a file the page can show.
func CurrentWallpaper() (path, kind string, ok bool) {
	b, err := os.ReadFile(filepath.Join(stateHome(), "ryoku-wallpaper"))
	if err != nil {
		return "", "", false
	}
	path = strings.TrimSpace(string(b))
	kind, known := wallpaperKinds[strings.ToLower(filepath.Ext(path))]
	if path == "" || !known {
		return "", "", false
	}
	if st, err := os.Stat(path); err != nil || !st.Mode().IsRegular() {
		return "", "", false
	}
	return path, kind, true
}
