package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func writeThemeFile(t *testing.T, path, body string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
}

func themeEnv(t *testing.T) (cfg, cache, state string) {
	t.Helper()
	root := t.TempDir()
	cfg, cache, state = filepath.Join(root, "config"), filepath.Join(root, "cache"), filepath.Join(root, "state")
	t.Setenv("XDG_CONFIG_HOME", cfg)
	t.Setenv("XDG_CACHE_HOME", cache)
	t.Setenv("XDG_STATE_HOME", state)
	t.Setenv("XDG_RUNTIME_DIR", filepath.Join(root, "runtime"))
	return
}

func TestThemeResolvesLikeTheDesktop(t *testing.T) {
	cases := []struct {
		name       string
		shell      string
		themeJSON  string
		colors     string
		wantSource string
		want       map[string]string
	}{
		{
			name:       "nothing on disk paints the signature defaults",
			wantSource: "default",
			want:       map[string]string{"surface": "#000000", "onSurface": "#cdc4ba", "primary": "#e2342a"},
		},
		{
			name:       "the wallpaper palette follows by default",
			colors:     `{"surface":"#1a1111","onSurface":"#f0dedd","primary":"#ffb3b1"}`,
			wantSource: "wallpaper",
			want:       map[string]string{"surface": "#1a1111", "onSurface": "#f0dedd", "primary": "#ffb3b1", "inverseSurface": "#cdc4ba"},
		},
		{
			name:       "a named scheme beats the wallpaper",
			shell:      `{"themePalette":{"surface":"#101010","primary":"#88c0d0"}}`,
			colors:     `{"surface":"#1a1111","primary":"#ffb3b1","onSurface":"#f0dedd"}`,
			wantSource: "scheme",
			want:       map[string]string{"surface": "#101010", "primary": "#88c0d0", "onSurface": "#f0dedd"},
		},
		{
			name:       "follow wallpaper off ignores colors.json",
			themeJSON:  `{"followWallpaper":false}`,
			colors:     `{"surface":"#1a1111"}`,
			wantSource: "default",
			want:       map[string]string{"surface": "#000000"},
		},
		{
			name:       "a half-written role falls through instead of painting black",
			colors:     `{"surface":"","onSurface":null,"primary":"#ffb3b1"}`,
			wantSource: "wallpaper",
			want:       map[string]string{"surface": "#000000", "onSurface": "#cdc4ba", "primary": "#ffb3b1"},
		},
		{
			name:       "an unreadable colors.json falls back to defaults",
			colors:     `{"surface":`,
			wantSource: "default",
			want:       map[string]string{"surface": "#000000"},
		},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			cfg, cache, _ := themeEnv(t)
			if c.shell != "" {
				writeThemeFile(t, filepath.Join(cfg, "ryoku", "shell.json"), c.shell)
			}
			if c.themeJSON != "" {
				writeThemeFile(t, filepath.Join(cfg, "ryoku", "theme.json"), c.themeJSON)
			}
			if c.colors != "" {
				writeThemeFile(t, filepath.Join(cache, "ryoku", "colors.json"), c.colors)
			}
			th := ThemeNow()
			if th.Source != c.wantSource {
				t.Errorf("source = %q, want %q", th.Source, c.wantSource)
			}
			for k, v := range c.want {
				if th.Roles[k] != v {
					t.Errorf("%s = %q, want %q", k, th.Roles[k], v)
				}
			}
		})
	}
}

func TestThemeUsesLiveStyleXSnapshot(t *testing.T) {
	cfg, _, _ := themeEnv(t)
	path := filepath.Join(os.Getenv("XDG_RUNTIME_DIR"), "code-zero-style-x-theme.json")
	writeThemeFile(t, filepath.Join(cfg, "ryoku", "shell.json"), `{"themePalette":{"primary":"#88c0d0"}}`)
	roles := make(map[string]string, len(styleXRoles))
	for _, role := range styleXRoles {
		roles[role] = "#123456"
	}
	writeSnapshot := func(schema int, material json.RawMessage) {
		t.Helper()
		body, err := json.Marshal(struct {
			Schema   int             `json:"schema"`
			Material json.RawMessage `json:"material,omitempty"`
			Theme
		}{
			Schema:   schema,
			Material: material,
			Theme: Theme{
				Roles: roles, ReduceMotion: true,
				Appearance: &styleXAppearance{Preset: "editorial", FontUI: "Test UI", RadiusControl: 0, Spacing: 1, Scale: 1.2},
			},
		})
		if err != nil {
			t.Fatal(err)
		}
		writeThemeFile(t, path, string(body))
	}
	check := func(source, primary string) {
		t.Helper()
		th := ThemeNow()
		if th.Source != source || th.Roles["primary"] != primary {
			t.Fatalf("ThemeNow() source=%q primary=%q, want %q %q", th.Source, th.Roles["primary"], source, primary)
		}
		if source == "style-x" {
			if !th.ReduceMotion || th.Appearance == nil || th.Appearance.FontUI != "Test UI" || th.Appearance.Scale != 1.2 || th.Appearance.RadiusControl != 0 {
				t.Fatalf("snapshot appearance was not retained: %+v", th)
			}
		} else if th.Appearance != nil || th.Material != nil || th.ReduceMotion {
			t.Fatalf("snapshot appearance survived fallback: %+v", th)
		}
	}

	check("scheme", "#88c0d0")
	writeSnapshot(1, nil)
	check("style-x", "#123456")
	if th := ThemeNow(); th.Material != nil {
		t.Fatalf("old snapshot unexpectedly supplies material: %+v", th.Material)
	}
	roles["primary"] = "#abcdef"
	writeSnapshot(1, json.RawMessage(`{"glass":true}`))
	check("style-x", "#abcdef")
	if th := ThemeNow(); th.Material == nil || !th.Material.Glass {
		t.Fatalf("live glass toggle was not retained: %+v", th.Material)
	}
	writeSnapshot(1, json.RawMessage(`{"glass":false}`))
	if th := ThemeNow(); th.Material == nil || th.Material.Glass {
		t.Fatalf("live glass toggle did not turn off: %+v", th.Material)
	}
	writeSnapshot(2, json.RawMessage(`{"glass":true}`))
	check("scheme", "#88c0d0")
	roles["primary"] = "#gggggg"
	writeSnapshot(1, json.RawMessage(`{"glass":true}`))
	check("scheme", "#88c0d0")
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	check("scheme", "#88c0d0")
}

func TestCurrentWallpaperOnlyServesKnownFiles(t *testing.T) {
	_, _, state := themeEnv(t)
	dir := t.TempDir()
	img := filepath.Join(dir, "wall.JPG")
	clip := filepath.Join(dir, "live.mp4")
	secret := filepath.Join(dir, "id_ed25519")
	for _, p := range []string{img, clip, secret} {
		writeThemeFile(t, p, "x")
	}
	cases := []struct {
		name, record, wantKind string
		wantOK                 bool
	}{
		{"an image is served as an image", img + "\n", "image", true},
		{"a live wallpaper is served as video", clip, "video", true},
		{"a file that is not a wallpaper is refused", secret, "", false},
		{"a missing file is refused", filepath.Join(dir, "gone.png"), "", false},
		{"a directory is refused", dir + "/", "", false},
		{"an empty record is refused", "\n", "", false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			writeThemeFile(t, filepath.Join(state, "ryoku-wallpaper"), c.record)
			_, kind, ok := CurrentWallpaper()
			if ok != c.wantOK || kind != c.wantKind {
				t.Errorf("got (%q, %v), want (%q, %v)", kind, ok, c.wantKind, c.wantOK)
			}
		})
	}
}
