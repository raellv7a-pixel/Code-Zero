package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"syscall"
	"time"

	"golang.org/x/sys/unix"

	wm "ryoku-wm"
)

func shimaStateHome() string {
	if path := os.Getenv("XDG_STATE_HOME"); path != "" {
		return path
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".local", "state")
}

var activeShimaRoot atomic.Value

const styleXDevSelectionPrefix = "style-x-dev:"
const styleXPilotRoot = "/opt/ryoku/style-x"
const styleXPilotKey = "style-x-pilot"
const desktopReadinessTimeout = 30 * time.Second
const shimaReadyPrefix = "ryoku-shima-ready-"

func isStyleXRun(key string) bool {
	return key == styleXPilotKey || strings.HasPrefix(key, styleXDevSelectionPrefix)
}

func (d *daemon) styleXSession() bool {
	// The pilot ships a launcher bound to this provider's layer protocol.
	return d.wmc != nil && d.wmc.Detection().Name == wm.ProviderHyprland
}

func activeStyleXRuntime() string {
	root, _ := activeShimaRoot.Load().(string)
	if root == styleXPilotRoot {
		return "pilot"
	}
	if root != "" && os.Getenv("XDG_RUNTIME_DIR") == "/run/p" &&
		root == os.Getenv("RYOKU_IRIS_DEV_ROOT") {
		return "preview"
	}
	return "embedded"
}

func (d *daemon) styleXRuntime(args []string) string {
	if len(args) == 0 {
		if style, runtime := d.desktopPreferences(); style == "iris" && runtime == "pilot" {
			if d.reloadReadyPID("shell") != 0 && activeStyleXRuntime() == "pilot" {
				return "pilot"
			}
			why := d.surfaceFailure("shell")
			if why == "" {
				why = "waiting for the managed desktop"
			}
			return "err bar runtime: Style-X pilot unavailable: " + why
		}
		return activeStyleXRuntime()
	}
	if len(args) != 1 || (args[0] != "pilot" && args[0] != "embedded") {
		return "err bar runtime: expected pilot or embedded"
	}
	if args[0] == "pilot" {
		if !d.styleXSession() {
			return "err bar runtime: the Style-X pilot requires Hyprland"
		}
		if _, err := os.Stat(filepath.Join(styleXPilotRoot, "launch")); err != nil {
			return "err bar runtime: install the ryoku-style-x-pilot package first"
		}
	}
	if d.settings == nil {
		return "err bar runtime: shell settings are unavailable"
	}
	value, _ := json.Marshal(args[0])
	if err := d.settings.patch("styleXRuntime", value); err != nil {
		return "err bar runtime: " + err.Error()
	}
	d.mu.Lock()
	d.shimaBlocked = false
	d.mu.Unlock()
	d.wakeDesktopRetry()
	return "ok"
}

type desktopRun struct {
	root        string
	shima       bool
	key         string
	ready       string
	coverToken  string
	exited      <-chan struct{}
	readySeen   atomic.Bool
	intentional atomic.Bool
	failed      atomic.Bool
}

func (d *daemon) desktopPreferences() (style, runtime string) {
	if d.settings != nil {
		d.settings.mu.Lock()
		style, _ = d.settings.raw["barStyle"].(string)
		runtime, _ = d.settings.raw["styleXRuntime"].(string)
		d.settings.mu.Unlock()
	}
	return style, runtime
}

func (d *daemon) desktopSelection() (string, string) {
	style, runtime := d.desktopPreferences()
	if style != "iris" {
		d.mu.Lock()
		d.shimaBlocked = false
		d.mu.Unlock()
		if validBarStyleID(style) && style != "" {
			d.mu.Lock()
			d.shimaPrevious = style
			d.mu.Unlock()
		}
		return "native", ""
	}
	// Do not launch the embedded desktop when the pilot is unavailable.
	// Deliberate recovery stays available even if the pilot package is gone.
	switch runtime {
	case "pilot":
		return styleXPilotKey, filepath.Join(styleXPilotRoot, "launch")
	case "embedded":
		return "native", ""
	}
	d.mu.Lock()
	blocked := d.shimaBlocked
	d.mu.Unlock()
	if blocked {
		return "native", ""
	}
	// This checkout-only path belongs to the nested preview, not a login
	// session. Keep legacy Shima selection and the installed default intact.
	if os.Getenv("XDG_RUNTIME_DIR") == "/run/p" && d.styleXSession() &&
		filepath.IsAbs(os.Getenv("RYOKU_IRIS_DEV_ROOT")) {
		if path := os.Getenv("RYOKU_IRIS_DEV_LAUNCHER"); filepath.IsAbs(path) {
			if launcher, err := filepath.EvalSymlinks(path); err == nil {
				return styleXDevSelectionPrefix + launcher, launcher
			}
		}
	}
	// Keep the vendored iRiS scene as the default until native Arch sessions
	// validate the standalone upstream shell. No existing installation changes.
	if os.Getenv("RYOKU_SHIMA_UPSTREAM") != "1" || os.Getenv("NIRI_SOCKET") == "" {
		return "native", ""
	}
	path := os.Getenv("RYOKU_SHIMA_LAUNCHER")
	if path == "" {
		path, _ = exec.LookPath("ryoku-shima")
	}
	if path == "" {
		return "native", ""
	}
	path, err := filepath.EvalSymlinks(path)
	if err != nil {
		return "native", ""
	}
	return path, path
}

func (d *daemon) desktopCommand(key, launcher string) (*exec.Cmd, *desktopRun, error) {
	run := &desktopRun{key: key, shima: launcher != ""}
	if !run.shima {
		cmd := exec.Command("qs", qsSelect("shell")...)
		cmd.Env = qsEnv()
		return cmd, run, nil
	}
	if key == styleXPilotKey && !d.styleXSession() {
		return nil, run, fmt.Errorf("the Style-X pilot requires Hyprland")
	}
	out, err := exec.Command(launcher, "--root").Output()
	if err != nil {
		if key == styleXPilotKey {
			if exit, ok := err.(*exec.ExitError); ok && len(exit.Stderr) > 0 {
				return nil, run, fmt.Errorf("pilot runtime discovery: %s", strings.TrimSpace(string(exit.Stderr)))
			}
			return nil, run, fmt.Errorf("pilot runtime discovery: %w", err)
		}
		return nil, run, fmt.Errorf("Shima runtime discovery: %w", err)
	}
	root := strings.TrimSpace(string(out))
	if !filepath.IsAbs(root) {
		return nil, run, fmt.Errorf("Shima runtime path must be absolute")
	}
	if _, err := os.Stat(filepath.Join(root, "shell.qml")); err != nil {
		return nil, run, err
	}
	dir := os.Getenv("XDG_RUNTIME_DIR")
	if dir == "" {
		return nil, run, fmt.Errorf("Shima requires XDG_RUNTIME_DIR")
	}
	file, err := os.CreateTemp(dir, shimaReadyPrefix)
	if err != nil {
		return nil, run, err
	}
	run.ready = file.Name()
	file.Close()
	cmd := exec.Command(launcher)
	cmd.Env = append(qsEnv(), "RYOKU_SHIMA_MANAGED=1", "RYOKU_SHIMA_READY_FILE="+run.ready)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	run.root = root
	if isStyleXRun(key) {
		// Only the replacement started under this cover may release it.
		// The embedded shell snapshots the same token in QML at load.
		var cover struct{ Token string }
		if b, err := os.ReadFile(filepath.Join(dir, "ryoku-reload-cover.json")); err == nil {
			if json.Unmarshal(b, &cover) == nil {
				run.coverToken = cover.Token
			}
		}
	}
	return cmd, run, nil
}

func shimaReady(path string, pid int) bool {
	b, err := os.ReadFile(path)
	return err == nil && strings.TrimSpace(string(b)) == strconv.Itoa(pid)
}

func terminateDesktop(cmd *exec.Cmd, group bool, exited <-chan struct{}) {
	signal := func(sig syscall.Signal) {
		if group {
			_ = syscall.Kill(-cmd.Process.Pid, sig)
		} else {
			_ = cmd.Process.Signal(sig)
		}
	}
	signal(syscall.SIGTERM)
	go func() {
		select {
		case <-exited:
		case <-time.After(2 * time.Second):
			signal(syscall.SIGKILL)
		}
	}()
}

func stopDesktop(cmd *exec.Cmd, run *desktopRun, exited <-chan struct{}) {
	select {
	case <-exited:
		return
	default:
	}
	if run.intentional.CompareAndSwap(false, true) {
		terminateDesktop(cmd, run.shima, exited)
	}
}

func (d *daemon) watchDesktop(cmd *exec.Cmd, run *desktopRun, exited <-chan struct{}, timeout time.Duration) {
	tick := time.NewTicker(100 * time.Millisecond)
	defer tick.Stop()
	deadline := time.Now().Add(timeout)
	ready := !run.shima
	for {
		select {
		case <-exited:
			return
		case <-d.quit:
			stopDesktop(cmd, run, exited)
			return
		case <-tick.C:
			if run.intentional.Load() {
				return
			}
			wanted, _ := d.desktopSelection()
			if wanted != run.key {
				stopDesktop(cmd, run, exited)
				return
			}
			if !ready {
				ready = shimaReady(run.ready, cmd.Process.Pid)
				if ready {
					d.recordSurfaceFailure("shell", "")
					run.readySeen.Store(true)
					go recordBootOK(exited)
					if run.coverToken != "" {
						go finishManagedReloadCover(run.coverToken, exited)
					}
				}
				if !ready && time.Now().After(deadline) {
					run.failed.Store(true)
					terminateDesktop(cmd, true, exited)
					return
				}
			}
		}
	}
}

func finishManagedReloadCover(token string, exited <-chan struct{}) {
	// Give the first frame time to settle, as the embedded shell does.
	hold := time.NewTimer(1500 * time.Millisecond)
	defer hold.Stop()
	select {
	case <-exited:
		return
	case <-hold.C:
	}
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	if err := exec.CommandContext(ctx, reloadCoverPath(), "finish", token).Run(); err != nil {
		fmt.Fprintf(os.Stderr, "Style-X reload cover: %v\n", err)
	}
}

func (d *daemon) restoreAfterShima(run *desktopRun, cmd *exec.Cmd, logPath string) {
	if !run.shima {
		return
	}
	activeShimaRoot.Store("")
	defer os.Remove(run.ready)
	cleanupShimaWindows(run.root, run.ready)
	// Process children used for shell watchers must not survive the root.
	_ = syscall.Kill(-cmd.Process.Pid, syscall.SIGTERM)
	select {
	case <-d.quit:
		return
	default:
	}
	if run.intentional.Load() {
		return
	}
	// A managed process can cleanly exit on SIGTERM. Only the requested
	// stop above classifies the installed pilot as intentional.
	if run.key == styleXPilotKey {
		reason := cmd.ProcessState.String()
		if run.failed.Load() {
			reason = "timed out waiting for readiness"
		}
		if line := tailLine(logPath); line != "" {
			reason += ": " + line
		}
		d.fallbackDesktop(run, reason)
		return
	}
	if status, ok := cmd.ProcessState.Sys().(syscall.WaitStatus); ok &&
		status.Signaled() && status.Signal() == syscall.SIGTERM && !run.failed.Load() {
		return
	}
	d.fallbackDesktop(run, "Managed desktop exited or failed readiness")
}

func (d *daemon) fallbackDesktop(run *desktopRun, reason string) {
	if run.key == styleXPilotKey {
		d.recordSurfaceFailure("shell", reason)
		fmt.Fprintf(os.Stderr, "Style-X pilot failed: %s; retrying (select `bar runtime embedded` to recover)\n", reason)
		return
	}
	if !isStyleXRun(run.key) {
		d.fallbackShima(reason)
		return
	}
	activeShimaRoot.Store("")
	d.mu.Lock()
	d.shimaBlocked = true
	d.mu.Unlock()
	fmt.Fprintf(os.Stderr, "%s; restoring embedded Style-X without changing settings\n", reason)
}

func (d *daemon) fallbackShima(reason string) {
	if d.settings != nil {
		d.settings.mu.Lock()
		style, _ := d.settings.raw["barStyle"].(string)
		d.settings.mu.Unlock()
		if style != "iris" {
			return
		}
	}
	activeShimaRoot.Store("")
	d.mu.Lock()
	d.shimaBlocked = true
	previous := d.shimaPrevious
	d.mu.Unlock()
	if previous == "" || previous == "iris" {
		previous = "qsbar"
	}
	if d.settings != nil {
		value, _ := json.Marshal(previous)
		if err := d.settings.patch("barStyle", value); err != nil {
			fmt.Fprintf(os.Stderr, "Shima fallback could not persist: %v\n", err)
		}
	}
	fmt.Fprintf(os.Stderr, "%s; restoring %s\n", reason, previous)
}

func writeShimaFamily(path, family string, panels []string) error {
	if family != "iris" && family != "ii" && family != "waffle" {
		return fmt.Errorf("unknown Shima panel family")
	}
	info, err := os.Lstat(path)
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() {
		return fmt.Errorf("Shima config must be a regular writable file")
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	var config map[string]any
	if err := json.Unmarshal(data, &config); err != nil || config == nil {
		return fmt.Errorf("invalid Shima configuration")
	}
	merge := func(key string) {
		values, _ := config[key].([]any)
		seen := map[string]bool{}
		for _, value := range values {
			if name, ok := value.(string); ok {
				seen[name] = true
			}
		}
		for _, panel := range panels {
			if !seen[panel] {
				values = append(values, panel)
				seen[panel] = true
			}
		}
		config[key] = values
	}
	config["panelFamily"] = family
	merge("enabledPanels")
	merge("knownPanels")
	file, err := os.CreateTemp(filepath.Dir(path), ".shima-family-")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	if err := file.Chmod(info.Mode().Perm()); err != nil {
		file.Close()
		return err
	}
	err = json.NewEncoder(file).Encode(config)
	if err == nil {
		err = file.Sync()
	}
	closeErr := file.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(file.Name(), path)
}

func (d *daemon) changeShimaFamily(family string, panels []string) error {
	d.desktopChangeMu.Lock()
	defer d.desktopChangeMu.Unlock()
	if key, launcher := d.desktopSelection(); launcher == "" || isStyleXRun(key) {
		return fmt.Errorf("managed Shima is not selected")
	}
	if family != "iris" && family != "ii" && family != "waffle" {
		return fmt.Errorf("unknown Shima panel family")
	}
	d.mu.Lock()
	cmd := d.proc["shell"]
	d.mu.Unlock()
	if cmd == nil || cmd.Process == nil {
		return fmt.Errorf("Shima is not running")
	}
	d.setGate("shell", false)
	defer d.setGate("shell", true)
	deadline := time.Now().Add(5 * time.Second)
	stopped := false
	for time.Now().Before(deadline) {
		d.mu.Lock()
		stopped = d.proc["shell"] != cmd
		d.mu.Unlock()
		if stopped {
			break
		}
		if time.Until(deadline) < 3*time.Second {
			_ = syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL)
		}
		time.Sleep(30 * time.Millisecond)
	}
	if !stopped {
		return fmt.Errorf("Shima did not stop; configuration preserved")
	}
	path := filepath.Join(ryokuConfigDir(), "shima", "config.json")
	return writeShimaFamily(path, family, panels)
}

// styleXRoot selects only the desktop config, never a helper in the tree or
// an IPC client. Until checked against /proc/PID/exe, argv is only a prefilter.
func styleXRoot(argv []string, previewRoot string) string {
	if len(argv) < 3 {
		return ""
	}
	switch filepath.Base(argv[0]) {
	case "qs", "quickshell", "inir-shell":
	default:
		return ""
	}
	for i := 1; i < len(argv)-1; i++ {
		if argv[i] != "-p" && argv[i] != "--path" {
			continue
		}
		if instanceTail(argv[1:i]) && instanceTail(argv[i+2:]) {
			path := filepath.Clean(argv[i+1])
			for _, root := range [...]string{styleXPilotRoot, previewRoot} {
				if root != "" && (path == root || path == filepath.Join(root, "shell.qml")) {
					return root
				}
			}
		}
		break
	}
	return ""
}

func managedStyleXEnv(environ, runtime, display, sessionKey, signature string) bool {
	if !filepath.IsAbs(runtime) || display == "" || sessionKey == "" || signature == "" {
		return false
	}
	var managed, marker, sameRuntime, sameDisplay, sameSignature bool
	for kv := range strings.SplitSeq(environ, "\x00") {
		key, value, _ := strings.Cut(kv, "=")
		switch key {
		case "RYOKU_SHIMA_MANAGED":
			managed = value == "1"
		case "RYOKU_SHIMA_READY_FILE":
			// The old owner deletes this file even if a detached shell inherited
			// it. Check provenance in the environment, not on disk.
			suffix, ok := strings.CutPrefix(value, filepath.Join(runtime, shimaReadyPrefix))
			_, err := strconv.ParseUint(suffix, 10, 32)
			marker = ok && err == nil
		case "XDG_RUNTIME_DIR":
			sameRuntime = value == runtime
		case "WAYLAND_DISPLAY":
			sameDisplay = value == display
		case sessionKey:
			sameSignature = value == signature
		}
	}
	return managed && marker && sameRuntime && sameDisplay && sameSignature
}

// reapStyleXStrays is deliberately separate from the generic component sweep:
// user-launched apps can be descendants of an orphan; only stop its root.
func (d *daemon) reapStyleXStrays() error {
	runtime, display := os.Getenv("XDG_RUNTIME_DIR"), os.Getenv("WAYLAND_DISPLAY")
	if !filepath.IsAbs(runtime) || display == "" {
		return nil
	}
	var sessionKey, signature string
	for _, key := range wm.SessionHandles() {
		if value := os.Getenv(key); value != "" {
			if sessionKey != "" {
				return nil // Ambiguous session: do not signal a process.
			}
			sessionKey, signature = key, value
		}
	}
	if sessionKey == "" {
		return nil
	}
	previewRoot := ""
	if path := os.Getenv("RYOKU_IRIS_DEV_ROOT"); runtime == "/run/p" && filepath.IsAbs(path) {
		previewRoot = filepath.Clean(path)
	}
	var binary os.FileInfo
	if qs, err := exec.LookPath("qs"); err == nil {
		binary, _ = os.Stat(qs)
	}
	entries, err := os.ReadDir("/proc")
	if err != nil {
		return err
	}
	mine := d.ownedPids()
	home := os.Getenv("HOME")
	config := os.Getenv("XDG_CONFIG_HOME")
	if config == "" {
		config = filepath.Join(home, ".config")
	}
	for _, entry := range entries {
		pid, err := strconv.Atoi(entry.Name())
		if err != nil || pid == os.Getpid() || mine[pid] {
			continue
		}
		dir := filepath.Join("/proc", entry.Name())
		args, err := os.ReadFile(filepath.Join(dir, "cmdline"))
		if err != nil || styleXRoot(strings.Split(strings.TrimRight(string(args), "\x00"), "\x00"), previewRoot) == "" {
			continue
		}
		// Pin the PID before collecting evidence again. Even if the PID is
		// recycled during the /proc reads, signaling cannot reach its successor.
		fd, pinErr := unix.PidfdOpen(pid, 0)
		if pinErr == unix.ESRCH {
			continue
		}
		args, err = os.ReadFile(filepath.Join(dir, "cmdline"))
		if err == nil && styleXRoot(strings.Split(strings.TrimRight(string(args), "\x00"), "\x00"), previewRoot) != "" {
			status, _ := os.ReadFile(filepath.Join(dir, "status"))
			uid, ok := processEffectiveUID(status)
			env, _ := os.ReadFile(filepath.Join(dir, "environ"))
			if ok && uid == os.Geteuid() && managedStyleXEnv(string(env), runtime, display, sessionKey, signature) &&
				sameSessionEnv(string(env), home, config) && styleXExecutable(filepath.Join(dir, "exe"), binary) {
				if pinErr != nil {
					return fmt.Errorf("pin managed Style-X orphan %d: %w", pid, pinErr)
				}
				err = stopStyleXStray(fd, pid)
			}
		} else {
			err = nil // the candidate exited or changed before validation
		}
		if pinErr == nil {
			_ = unix.Close(fd)
		}
		if err != nil {
			return err
		}
	}
	return nil
}

func styleXExecutable(procExe string, current os.FileInfo) bool {
	exe, err := os.Stat(procExe)
	if err != nil {
		return false
	}
	if current != nil && os.SameFile(exe, current) {
		return true
	}
	// Package replacement changes the inode and may even leave `qs` dangling.
	// Trust only the kernel's executable path at the packaged Arch locations,
	// never argv[0] or a same-named copy in a writable directory.
	path, err := os.Readlink(procExe)
	st, _ := exe.Sys().(*syscall.Stat_t)
	return err == nil && trustedStyleXExecutable(path, st)
}

func trustedStyleXExecutable(path string, st *syscall.Stat_t) bool {
	if st == nil || st.Uid != 0 || st.Mode&syscall.S_IFMT != syscall.S_IFREG || st.Mode&0022 != 0 {
		return false
	}
	switch strings.TrimSuffix(path, " (deleted)") {
	case "/usr/bin/qs", "/usr/bin/quickshell":
		return true
	}
	return false
}

func stopStyleXStray(fd, pid int) error {
	for _, step := range [...]struct {
		signal unix.Signal
		wait   time.Duration
	}{{unix.SIGTERM, 2 * time.Second}, {unix.SIGKILL, time.Second}} {
		err := unix.PidfdSendSignal(fd, step.signal, nil, 0)
		if err == unix.ESRCH {
			return nil
		}
		if err != nil {
			return fmt.Errorf("stop managed Style-X orphan %d: %w", pid, err)
		}
		deadline := time.Now().Add(step.wait)
		fds := [1]unix.PollFd{{Fd: int32(fd), Events: unix.POLLIN}}
		for {
			n, err := unix.Poll(fds[:], int(max(0, time.Until(deadline).Milliseconds())))
			if err == unix.EINTR {
				if time.Now().Before(deadline) {
					continue
				}
				break
			}
			if err != nil {
				return fmt.Errorf("wait for managed Style-X orphan %d: %w", pid, err)
			}
			if n == 0 {
				break
			}
			if fds[0].Revents&(unix.POLLIN|unix.POLLHUP) != 0 {
				return nil
			}
			return fmt.Errorf("unexpected pidfd event for managed Style-X orphan %d: %d", pid, fds[0].Revents)
		}
	}
	return fmt.Errorf("managed Style-X orphan %d is still running", pid)
}

func ownedShimaWindow(argv []string, environ, root, token string) bool {
	if len(argv) < 3 || root == "" || token == "" {
		return false
	}
	exe := strings.TrimSuffix(strings.TrimPrefix(filepath.Base(argv[0]), "."), "-wrapped")
	if exe != "qs" && exe != "quickshell" {
		return false
	}
	marked := false
	for _, kv := range strings.Split(environ, "\x00") {
		if kv == "RYOKU_SHIMA_READY_FILE="+token {
			marked = true
			break
		}
	}
	if !marked {
		return false
	}
	for i := 1; i < len(argv)-1; i++ {
		if argv[i] == "-p" || argv[i] == "--path" {
			path := filepath.Clean(argv[i+1])
			return (path == root || strings.HasPrefix(path, root+string(os.PathSeparator))) && instanceTail(argv[i+2:])
		}
	}
	return false
}

func cleanupShimaWindows(root, token string) {
	entries, err := os.ReadDir("/proc")
	if err != nil {
		return
	}
	for _, entry := range entries {
		pid, err := strconv.Atoi(entry.Name())
		if err != nil || pid == os.Getpid() {
			continue
		}
		dir := filepath.Join("/proc", entry.Name())
		args, err := os.ReadFile(filepath.Join(dir, "cmdline"))
		if err != nil {
			continue
		}
		env, err := os.ReadFile(filepath.Join(dir, "environ"))
		if err != nil {
			continue
		}
		argv := strings.Split(strings.TrimRight(string(args), "\x00"), "\x00")
		if ownedShimaWindow(argv, string(env), root, token) {
			_ = syscall.Kill(pid, syscall.SIGTERM)
		}
	}
}
