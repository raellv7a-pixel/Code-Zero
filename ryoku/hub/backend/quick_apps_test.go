package main

import (
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

func TestQuickAppsSurvivesStaleDesktopDraft(t *testing.T) {
	saved := map[string]any{"wm": map[string]any{"hyprland": map[string]any{"quickApps": []any{"new authoritative list"}}}}
	draft := map[string]any{"wm": map[string]any{"hyprland": map[string]any{"quickApps": []any{"stale list"}, "other": true}, "niri": map[string]any{"other": false}}}
	preserveQuickApps(draft, saved)
	want := map[string]any{"wm": map[string]any{"hyprland": map[string]any{"quickApps": []any{"new authoritative list"}, "other": true}, "niri": map[string]any{"other": false}}}
	if !reflect.DeepEqual(draft, want) {
		t.Fatalf("stale draft preservation: got %+v; want %+v", draft, want)
	}
	preserveQuickApps(draft, map[string]any{})
	delete(want["wm"].(map[string]any)["hyprland"].(map[string]any), "quickApps")
	if !reflect.DeepEqual(draft, want) {
		t.Fatalf("ordinary save can author Quick Apps: %+v", draft)
	}
}

func TestQuickAppsRollbackFileSnapshots(t *testing.T) {
	root := t.TempDir()
	store := filepath.Join(root, "desktop.json")
	missing := filepath.Join(root, "settings.lua")
	link := filepath.Join(root, "rebinds.lua")
	if err := os.WriteFile(store, []byte("old bytes\n"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("target.lua", link); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{store, missing, link} {
		snap, err := snapshotQuickFile(path)
		if err != nil {
			t.Fatal(err)
		}
		if err := atomicWrite(path, []byte("replacement"), 0644); err != nil {
			t.Fatal(err)
		}
		if err := snap.restore(); err != nil {
			t.Fatal(err)
		}
	}
	if b, err := os.ReadFile(store); err != nil || string(b) != "old bytes\n" {
		t.Fatalf("store contents were not restored exactly: %q; %v", b, err)
	}
	if info, err := os.Stat(store); err != nil || info.Mode().Perm() != 0600 {
		t.Fatalf("store mode was not restored: %v; %v", info, err)
	}
	if _, err := os.Lstat(missing); !os.IsNotExist(err) {
		t.Fatalf("generated file that was absent did not get removed: %v", err)
	}
	if name, err := os.Readlink(link); err != nil || name != "target.lua" {
		t.Fatalf("generated symlink was not restored: %q; %v", name, err)
	}
}
