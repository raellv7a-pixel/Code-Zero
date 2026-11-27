package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"

	wm "ryoku-wm"
)

func quickAppsDesktop(args []string) error {
	const usage = "desktop quick-apps needs supported, inspect <id> <chord>, or save <json>"
	if len(args) == 0 {
		return errors.New(usage)
	}
	switch {
	case args[0] == "supported" && len(args) == 1:
		return printJSON(desktopClient().Can(wm.CapQuickApps))
	case args[0] == "inspect" && len(args) == 3:
		b, err := desktopClient().QuickApps("inspect", args[1], args[2])
		if err != nil {
			return err
		}
		return printJSON(json.RawMessage(b))
	case args[0] == "save" && len(args) == 2:
		return saveQuickApps(args[1])
	default:
		return errors.New(usage)
	}
}

// Ordinary desktop drafts can outlive an independent Quick Apps save. This
// leaf has one writer even while a different compositor is active.
func preserveQuickApps(draft, saved map[string]any) {
	savedWM, _ := saved["wm"].(map[string]any)
	savedProvider, _ := savedWM[wm.ProviderHyprland].(map[string]any)
	if value, ok := savedProvider["quickApps"]; ok {
		childMap(childMap(draft, "wm"), wm.ProviderHyprland)["quickApps"] = value
	} else if draftWM, ok := draft["wm"].(map[string]any); ok {
		if provider, ok := draftWM[wm.ProviderHyprland].(map[string]any); ok {
			delete(provider, "quickApps")
		}
	}
}

func saveQuickApps(raw string) error {
	return withDesktopLock(func() error {
		c := desktopClient()
		prepared, err := c.QuickApps("prepare", raw)
		if err != nil {
			return err
		}
		var result struct {
			Records json.RawMessage `json:"records"`
		}
		if err := json.Unmarshal(prepared, &result); err != nil {
			return fmt.Errorf("decode Quick Apps preparation: %w", err)
		}
		if len(result.Records) == 0 || result.Records[0] != '[' {
			return errors.New("provider did not prepare a Quick Apps array")
		}
		caps, err := c.Caps()
		if err != nil {
			return err
		}
		paths := []string{desktopStorePath()}
		for _, rel := range caps.GeneratedFiles {
			paths = append(paths, filepath.Join(configHome(), rel))
		}
		before := make([]quickFileSnapshot, len(paths))
		for i, path := range paths {
			before[i], err = snapshotQuickFile(path)
			if err != nil {
				return err
			}
		}
		store := make(map[string]any)
		if raw := before[0].data; raw != nil {
			if err := json.Unmarshal(raw, &store); err != nil || store == nil {
				return errors.New("desktop store is not a JSON object")
			}
		}
		childMap(childMap(store, "wm"), caps.Name)["quickApps"] = result.Records
		if err := atomicWrite(desktopStorePath(), mustJSON(store), 0o644); err != nil {
			return err
		}
		rollback := func(cause error) error {
			for _, file := range before {
				if err := file.restore(); err != nil {
					cause = errors.Join(cause, fmt.Errorf("restore %s: %w", file.path, err))
				}
			}
			if err := c.Act(wm.ActionConfigReload); err != nil {
				cause = errors.Join(cause, fmt.Errorf("reload restored config: %w", err))
			}
			return cause
		}
		if err := applyLive(); err != nil {
			return rollback(err)
		}
		if _, err := c.QuickApps("finish", string(prepared)); err != nil {
			return rollback(err)
		}
		_ = os.Remove(desktopPreviewPath())
		return printJSON(result.Records)
	})
}

type quickFileSnapshot struct {
	path string
	mode os.FileMode
	data []byte
	link string
}

func snapshotQuickFile(path string) (quickFileSnapshot, error) {
	snapshot := quickFileSnapshot{path: path}
	info, err := os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		return snapshot, nil
	}
	if err != nil {
		return snapshot, err
	}
	snapshot.mode = info.Mode()
	switch {
	case info.Mode().IsRegular():
		snapshot.data, err = os.ReadFile(path)
	case info.Mode()&os.ModeSymlink != 0:
		snapshot.link, err = os.Readlink(path)
		if err == nil {
			snapshot.data, err = os.ReadFile(path)
			if errors.Is(err, os.ErrNotExist) {
				err = nil // A dangling generated symlink can be restored as-is.
			}
		}
	default:
		err = fmt.Errorf("not a regular file or symlink: %s", path)
	}
	return snapshot, err
}

func (s quickFileSnapshot) restore() error {
	if s.link != "" || s.data == nil {
		if err := os.Remove(s.path); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
		if s.link != "" {
			return os.Symlink(s.link, s.path)
		}
		return nil
	}
	return atomicWrite(s.path, s.data, s.mode.Perm())
}
