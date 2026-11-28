package main

import (
	"bufio"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"

	"golang.org/x/sys/unix"

	wm "ryoku-wm"
)

func shimaTestDaemon(t *testing.T, style string) *daemon {
	t.Helper()
	path := filepath.Join(t.TempDir(), "shell.json")
	if err := os.WriteFile(path, []byte(`{"barStyle":"`+style+`","keep":{"value":42}}`), 0600); err != nil {
		t.Fatal(err)
	}
	return &daemon{settings: newSettingsStore(path), quit: make(chan struct{})}
}

func shimaTestLauncher(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	root := filepath.Join(dir, "runtime")
	os.Mkdir(root, 0700)
	os.WriteFile(filepath.Join(root, "shell.qml"), []byte("ShellRoot {}"), 0600)
	path := filepath.Join(dir, "ryoku-shima")
	os.WriteFile(path, []byte("#!/bin/sh\nprintf '%s\\n' '"+root+"'\n"), 0700)
	t.Setenv("PATH", dir+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("NIRI_SOCKET", "/test/niri.sock")
	t.Setenv("XDG_RUNTIME_DIR", t.TempDir())
	return path
}

func TestShimaSelectionUsesInstalledRuntime(t *testing.T) {
	d := shimaTestDaemon(t, "iris")
	shimaTestLauncher(t)
	t.Setenv("RYOKU_SHIMA_UPSTREAM", "0")
	if key, _ := d.desktopSelection(); key != "native" {
		t.Fatal(key)
	}
	t.Setenv("RYOKU_SHIMA_UPSTREAM", "1")
	if key, _ := d.desktopSelection(); key == "native" {
		t.Fatal("enabled runtime not selected")
	}
	t.Setenv("NIRI_SOCKET", "")
	if key, _ := d.desktopSelection(); key != "native" {
		t.Fatal("non-Niri session selected Shima")
	}
}

func TestStyleXPreviewRequiresIsolatedRuntimeAndPreservesSettings(t *testing.T) {
	d := shimaTestDaemon(t, "iris")
	launcher := shimaTestLauncher(t)
	t.Setenv("RYOKU_SHIMA_UPSTREAM", "0")
	d.wmc = wm.OpenNamed(wm.ProviderHyprland)
	t.Setenv("RYOKU_IRIS_DEV_ROOT", "/preview/upstream")
	t.Setenv("RYOKU_IRIS_DEV_LAUNCHER", launcher)
	if key, _ := d.desktopSelection(); key != "native" {
		t.Fatalf("ordinary runtime selected %q", key)
	}
	t.Setenv("XDG_RUNTIME_DIR", "/run/p")
	key, path := d.desktopSelection()
	if key != styleXDevSelectionPrefix+launcher || path != launcher {
		t.Fatalf("isolated runtime selected %q, %q", key, path)
	}
	d.fallbackDesktop(&desktopRun{key: key}, "preview failure")
	if selected, _ := d.desktopSelection(); selected != "native" {
		t.Fatalf("failed preview restarted: %q", selected)
	}
	raw, err := os.ReadFile(d.settings.path)
	if err != nil || string(raw) != `{"barStyle":"iris","keep":{"value":42}}` {
		t.Fatalf("fallback changed settings: %s (%v)", raw, err)
	}
}

func TestStyleXPilotFailureKeepsSelectionAndPreferences(t *testing.T) {
	d := shimaTestDaemon(t, "iris")
	if err := d.settings.patch("styleXRuntime", json.RawMessage(`"pilot"`)); err != nil {
		t.Fatal(err)
	}
	before, err := os.ReadFile(d.settings.path)
	if err != nil {
		t.Fatal(err)
	}
	d.fallbackDesktop(&desktopRun{key: styleXPilotKey}, "pilot failure")
	if got := d.dispatch("bar runtime"); !strings.Contains(got, "pilot unavailable: pilot failure") || d.shimaBlocked {
		t.Fatalf("runtime = %q, blocked = %t", got, d.shimaBlocked)
	}
	if key, launcher := d.desktopSelection(); key != styleXPilotKey || launcher != filepath.Join(styleXPilotRoot, "launch") {
		t.Fatalf("failed pilot changed selection to %q, %q", key, launcher)
	}
	after, err := os.ReadFile(d.settings.path)
	if err != nil || string(before) != string(after) {
		t.Fatalf("fallback rewrote preferences: %s (%v)", after, err)
	}
}

func TestStyleXPilotUnexpectedCleanExitAndReadinessFailure(t *testing.T) {
	for _, tc := range []struct {
		name   string
		failed bool
		want   string
	}{
		{"clean exit is unexpected", false, "exit status 0"},
		{"readiness timeout", true, "timed out waiting for readiness"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			d := shimaTestDaemon(t, "iris")
			if err := d.settings.patch("styleXRuntime", json.RawMessage(`"pilot"`)); err != nil {
				t.Fatal(err)
			}
			run := &desktopRun{shima: true, key: styleXPilotKey}
			run.failed.Store(tc.failed)
			cmd := exec.Command("true")
			cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
			if err := cmd.Run(); err != nil {
				t.Fatal(err)
			}
			d.restoreAfterShima(run, cmd, "")
			if got := d.dispatch("bar runtime"); !strings.Contains(got, tc.want) {
				t.Fatalf("expected %q diagnostic, got %q", tc.want, got)
			}
			if key, _ := d.desktopSelection(); key != styleXPilotKey {
				t.Fatalf("failed pilot changed selection to %q", key)
			}
		})
	}
}

func TestMissingStyleXPilotLauncherRequiresExplicitEmbeddedRecovery(t *testing.T) {
	d := shimaTestDaemon(t, "iris")
	d.wmc = wm.OpenNamed(wm.ProviderHyprland)
	shimaTestLauncher(t)
	t.Setenv("RYOKU_SHIMA_UPSTREAM", "1")
	d.shimaBlocked = true
	if err := d.settings.patch("styleXRuntime", json.RawMessage(`"pilot"`)); err != nil {
		t.Fatal(err)
	}
	cmd, run, err := d.desktopCommand(styleXPilotKey, filepath.Join(t.TempDir(), "missing-launch"))
	if cmd != nil || err == nil || !strings.Contains(err.Error(), "missing-launch") {
		t.Fatalf("missing launcher: cmd = %v, err = %v", cmd, err)
	}
	d.fallbackDesktop(run, err.Error())
	if key, _ := d.desktopSelection(); key != styleXPilotKey {
		t.Fatalf("missing pilot selected %q", key)
	}
	if got := d.dispatch("bar runtime embedded"); got != "ok" {
		t.Fatal(got)
	}
	if key, path := d.desktopSelection(); key != "native" || path != "" {
		t.Fatalf("deliberate recovery selected %q, %q instead of embedded", key, path)
	}
	if got := d.dispatch("bar runtime"); got != "embedded" {
		t.Fatal(got)
	}
}

func TestShimaCommandHasPrivateReadinessAndManagedEnvironment(t *testing.T) {
	d := shimaTestDaemon(t, "iris")
	shimaTestLauncher(t)
	t.Setenv("RYOKU_SHIMA_UPSTREAM", "1")
	key, launcher := d.desktopSelection()
	cmd, run, err := d.desktopCommand(key, launcher)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.Remove(run.ready); activeShimaRoot.Store("") })
	if !run.shima || cmd.SysProcAttr == nil || !cmd.SysProcAttr.Setpgid {
		t.Fatal("not supervised as an owned group")
	}
	if !strings.Contains(strings.Join(cmd.Env, "\n"), "RYOKU_SHIMA_MANAGED=1") {
		t.Fatal("missing ownership")
	}
	if shimaReady(run.ready, 123) {
		t.Fatal("empty marker accepted")
	}
	os.WriteFile(run.ready, []byte("124"), 0600)
	if shimaReady(run.ready, 123) {
		t.Fatal("wrong process accepted")
	}
	os.WriteFile(run.ready, []byte("123"), 0600)
	if !shimaReady(run.ready, 123) {
		t.Fatal("matching process rejected")
	}
}

func TestShimaFallbackPreservesSettingsAndPreviousStyle(t *testing.T) {
	d := shimaTestDaemon(t, "iris")
	d.shimaPrevious = "python"
	d.fallbackShima("test")
	raw, err := os.ReadFile(d.settings.path)
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]any
	json.Unmarshal(raw, &m)
	if m["barStyle"] != "python" || m["keep"].(map[string]any)["value"] != float64(42) {
		t.Fatal(string(raw))
	}
}

func TestShimaReadinessTimeoutStopsOwnedProcess(t *testing.T) {
	d := shimaTestDaemon(t, "iris")
	launcher := shimaTestLauncher(t)
	t.Setenv("RYOKU_SHIMA_UPSTREAM", "1")
	cmd := exec.Command("sleep", "30")
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer cmd.Process.Kill()
	run := &desktopRun{shima: true, key: launcher, ready: filepath.Join(t.TempDir(), "not-ready")}
	exited := make(chan struct{})
	done := make(chan error, 1)
	go func() { done <- cmd.Wait(); close(exited) }()
	go d.watchDesktop(cmd, run, exited, 10*time.Millisecond)
	select {
	case <-done:
	case <-time.After(4 * time.Second):
		t.Fatal("unready root left running")
	}
	if !run.failed.Load() || run.intentional.Load() {
		t.Fatal("readiness failure not recorded")
	}
}

func TestShimaSelectionChangeStopsOldRootBeforeReplacement(t *testing.T) {
	d := shimaTestDaemon(t, "python")
	t.Setenv("RYOKU_SHIMA_UPSTREAM", "0")
	cmd := exec.Command("sleep", "30")
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer cmd.Process.Kill()
	run := &desktopRun{shima: true, key: "old-shima", ready: ""}
	exited := make(chan struct{})
	done := make(chan error, 1)
	go func() { done <- cmd.Wait(); close(exited) }()
	go d.watchDesktop(cmd, run, exited, time.Second)
	select {
	case <-done:
	case <-time.After(4 * time.Second):
		t.Fatal("old root left running after switch")
	}
	if !run.intentional.Load() || run.failed.Load() {
		t.Fatal("selection change classified as crash")
	}
}

func TestShimaFamilyWritePreservesSettings(t *testing.T) {
	path := filepath.Join(t.TempDir(), "config.json")
	os.WriteFile(path, []byte(`{"panelFamily":"iris","enabledPanels":["irisBar"],"keep":42}`), 0600)
	if err := writeShimaFamily(path, "waffle", []string{"wBar", "wBackground"}); err != nil {
		t.Fatal(err)
	}
	b, _ := os.ReadFile(path)
	var v map[string]any
	json.Unmarshal(b, &v)
	if v["panelFamily"] != "waffle" || v["keep"] != float64(42) {
		t.Fatal(string(b))
	}
	if len(v["enabledPanels"].([]any)) != 3 {
		t.Fatal(string(b))
	}
	info, _ := os.Stat(path)
	if info.Mode().Perm() != 0600 {
		t.Fatal("file mode changed")
	}
}

func TestShimaFamilyWriteRejectsInvalidAndManagedFiles(t *testing.T) {
	path := filepath.Join(t.TempDir(), "config.json")
	original := []byte(`{"panelFamily":"iris"}`)
	os.WriteFile(path, original, 0600)
	if err := writeShimaFamily(path, "invalid", nil); err == nil {
		t.Fatal("accepted invalid family")
	}
	b, _ := os.ReadFile(path)
	if string(b) != string(original) {
		t.Fatal("changed config after rejection")
	}
	link := path + ".link"
	os.Symlink(path, link)
	if err := writeShimaFamily(link, "ii", nil); err == nil {
		t.Fatal("replaced managed config")
	}
	b, _ = os.ReadFile(path)
	if string(b) != string(original) {
		t.Fatal("changed symlink target")
	}
}

func TestShimaWindowCleanupIsScopedToRuntimeAndToken(t *testing.T) {
	token := "/run/user/1000/owned-ready"
	root := "/nix/store/example-inir/share/quickshell/inir"
	env := "HOME=/home/user\x00RYOKU_SHIMA_READY_FILE=" + token + "\x00"
	cases := []struct {
		argv []string
		env  string
		want bool
	}{
		{[]string{"qs", "-p", root + "/settings.qml"}, env, true},
		{[]string{".quickshell-wrapped", "-p", root + "/waffle-settings.qml"}, env, true},
		{[]string{"qs", "-p", root + "/settings.qml"}, "RYOKU_SHIMA_READY_FILE=/other", false},
		{[]string{"qs", "-p", "/other/hub.qml"}, env, false},
		{[]string{"qs", "-p", root + "/settings.qml", "ipc", "call", "settings", "open"}, env, false},
		{[]string{"firefox", "-p", root}, env, false},
	}
	for _, c := range cases {
		if got := ownedShimaWindow(c.argv, c.env, root, token); got != c.want {
			t.Fatalf("%v: got %v", c.argv, got)
		}
	}
}

func TestShimaStaleFailureDoesNotOverwriteNewSelection(t *testing.T) {
	d := shimaTestDaemon(t, "python")
	d.shimaPrevious = "qsbar"
	d.fallbackShima("late exit")
	if d.settings.raw["barStyle"] != "python" {
		t.Fatal("stale failure replaced the newer selection")
	}
}

func TestShimaBrokenFallbackCannotRestartLoop(t *testing.T) {
	d := shimaTestDaemon(t, "iris")
	shimaTestLauncher(t)
	t.Setenv("RYOKU_SHIMA_UPSTREAM", "")
	d.settings.path = "/proc/ryoku-shima-no-config/shell.json"
	d.fallbackShima("test failure")
	if key, _ := d.desktopSelection(); key != "native" {
		t.Fatal("failed persistence permits a restart loop")
	}
}

func TestShimaUpstreamRemainsOptIn(t *testing.T) {
	d := shimaTestDaemon(t, "iris")
	shimaTestLauncher(t)
	t.Setenv("RYOKU_SHIMA_UPSTREAM", "")
	if key, launcher := d.desktopSelection(); key != "native" || launcher != "" {
		t.Fatalf("legacy Shima is not the safe default: %q %q", key, launcher)
	}
	t.Setenv("RYOKU_SHIMA_UPSTREAM", "1")
	t.Setenv("NIRI_SOCKET", "")
	if key, launcher := d.desktopSelection(); key != "native" || launcher != "" {
		t.Fatalf("non-Niri environment must retain legacy Shima: %q %q", key, launcher)
	}
}

func TestStyleXStrayRootIdentity(t *testing.T) {
	const preview = "/preview/upstream"
	for _, tc := range []struct {
		name string
		argv []string
		want string
	}{
		{"managed pilot", []string{"qs", "-p", styleXPilotRoot}, styleXPilotRoot},
		{"legacy detached alias", []string{"/run/user/1000/inir/bin/inir-shell", "-n", "-d", "-p", styleXPilotRoot}, styleXPilotRoot},
		{"isolated preview", []string{"quickshell", "--path", preview + "/shell.qml"}, preview},
		{"other root", []string{"qs", "-p", styleXPilotRoot + "-other"}, ""},
		{"helper", []string{"qs", "-p", styleXPilotRoot + "/ryoshot/shell.qml"}, ""},
		{"IPC subcommand", []string{"qs", "-p", styleXPilotRoot, "ipc", "call", "iris", "status"}, ""},
		{"IPC global selector", []string{"qs", "ipc", "-p", styleXPilotRoot}, ""},
		{"incomplete global option", []string{"qs", "--manifest", "-p", styleXPilotRoot}, ""},
		{"valued global option", []string{"qs", "--log-rules", "qt.*=false", "-p", styleXPilotRoot}, styleXPilotRoot},
		{"native scene", []string{"qs", "-c", "shell"}, ""},
		{"unrelated executable", []string{"qml6", "-p", styleXPilotRoot}, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			if got := styleXRoot(tc.argv, preview); got != tc.want {
				t.Fatalf("root = %q, want %q", got, tc.want)
			}
		})
	}
}

func TestStyleXStrayEnvironmentUsesSessionAndOldMarker(t *testing.T) {
	const runtime, display, signature = "/run/user/1000", "wayland-1", "host-instance"
	const sessionKey = "COMPOSITOR_SESSION_HANDLE"
	const home, config = "/home/test", "/home/test/.config"
	const marker = "RYOKU_SHIMA_READY_FILE=" + runtime + "/ryoku-shima-ready-2758367173"
	env := strings.Join([]string{"RYOKU_SHIMA_MANAGED=1", marker, "XDG_RUNTIME_DIR=" + runtime,
		"WAYLAND_DISPLAY=" + display, sessionKey + "=" + signature}, "\x00")
	if !managedStyleXEnv(env, runtime, display, sessionKey, signature) {
		t.Fatal("legacy detached process with a stale marker was not recognized")
	}
	if !sameSessionEnv(env+"\x00HOME="+home, home, config) ||
		sameSessionEnv(env, home, config) ||
		sameSessionEnv(env+"\x00HOME="+home+"\x00XDG_CONFIG_HOME=/unrelated", home, config) {
		t.Fatal("managed candidate must match HOME and the effective config directory")
	}
	for _, tc := range []struct{ from, to string }{
		{"RYOKU_SHIMA_MANAGED=1", "RYOKU_SHIMA_MANAGED=0"},
		{marker, "HOME=/home/test"},
		{marker, "RYOKU_SHIMA_READY_FILE=/tmp/ryoku-shima-ready-1234"},
		{marker, "RYOKU_SHIMA_READY_FILE=" + runtime + "/ryoku-shima-ready-not-a-token"},
		{"XDG_RUNTIME_DIR=" + runtime, "XDG_RUNTIME_DIR=/run/p"},
		{"WAYLAND_DISPLAY=" + display, "WAYLAND_DISPLAY=wayland-2"},
		{sessionKey + "=" + signature, sessionKey + "=other-instance"},
	} {
		if managedStyleXEnv(strings.Replace(env, tc.from, tc.to, 1), runtime, display, sessionKey, signature) {
			t.Errorf("accepted %q instead of %q", tc.to, tc.from)
		}
	}
}

func TestStyleXStrayExecutableIdentity(t *testing.T) {
	trusted := syscall.Stat_t{Uid: 0, Mode: syscall.S_IFREG | 0755}
	for _, tc := range []struct {
		path string
		stat syscall.Stat_t
		want bool
	}{
		{"/usr/bin/quickshell", trusted, true},
		{"/usr/bin/quickshell (deleted)", trusted, true},
		{"/usr/bin/qs (deleted)", trusted, true},
		{"/usr/bin/quickshell.backup", trusted, false},
		{"/tmp/quickshell (deleted)", trusted, false},
		{"/usr/bin/quickshell (deleted)", syscall.Stat_t{Uid: 1000, Mode: trusted.Mode}, false},
		{"/usr/bin/quickshell (deleted)", syscall.Stat_t{Mode: trusted.Mode | 0020}, false},
		{"/usr/bin/quickshell", syscall.Stat_t{Mode: syscall.S_IFDIR | 0755}, false},
	} {
		if got := trustedStyleXExecutable(tc.path, &tc.stat); got != tc.want {
			t.Errorf("%q, uid %d, mode %#o: got %v; want %v", tc.path, tc.stat.Uid, tc.stat.Mode, got, tc.want)
		}
	}
}

func TestStyleXStrayStopEscalatesOnRootOnly(t *testing.T) {
	cmd := exec.Command("sh", "-c", `trap '' TERM; sleep 60 & printf '%s\n' "$!"; wait`)
	out, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		if cmd.ProcessState == nil {
			_ = cmd.Process.Kill()
			_ = cmd.Wait()
		}
	}()
	line, err := bufio.NewReader(out).ReadString('\n')
	if err != nil {
		t.Fatal(err)
	}
	child, err := strconv.Atoi(strings.TrimSpace(line))
	if err != nil {
		t.Fatal(err)
	}
	childFD, err := unix.PidfdOpen(child, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer unix.Close(childFD)
	defer unix.PidfdSendSignal(childFD, unix.SIGKILL, nil, 0)
	fd, err := unix.PidfdOpen(cmd.Process.Pid, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer unix.Close(fd)
	if err := stopStyleXStray(fd, cmd.Process.Pid); err != nil {
		t.Fatal(err)
	}
	childPoll := [1]unix.PollFd{{Fd: int32(childFD), Events: unix.POLLIN}}
	if n, err := unix.Poll(childPoll[:], 0); err != nil || n != 0 {
		t.Fatalf("orphan's descendant was not left running: events=%d error=%v", n, err)
	}
	if err := cmd.Wait(); err == nil {
		t.Fatal("TERM-ignoring orphan exited without a signal")
	}
	status, ok := cmd.ProcessState.Sys().(syscall.WaitStatus)
	if !ok || status.Signal() != syscall.SIGKILL {
		t.Fatalf("orphan was not killed after ignoring SIGTERM: %v", cmd.ProcessState)
	}
}
