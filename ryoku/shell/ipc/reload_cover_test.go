package main

import (
	"bufio"
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"testing"
	"time"
)

func TestBeginReloadCoverUsesLauncherToken(t *testing.T) {
	old := reloadCoverBegin
	t.Cleanup(func() { reloadCoverBegin = old })
	reloadCoverBegin = func() string { return "token-123" }
	if got := beginReloadCover(); got != "token-123" {
		t.Fatalf("beginReloadCover() = %q, want token", got)
	}
}

func TestBeginReloadCoverFallsBackOnFailure(t *testing.T) {
	old := reloadCoverBegin
	t.Cleanup(func() { reloadCoverBegin = old })
	reloadCoverBegin = func() string { return "" }
	if got := beginReloadCover(); got != "" {
		t.Fatalf("beginReloadCover() = %q, want empty fallback token", got)
	}
}

func TestReloadCoverBeginHasDeadline(t *testing.T) {
	old := reloadCoverOutput
	t.Cleanup(func() { reloadCoverOutput = old })
	reloadCoverOutput = func(ctx context.Context) ([]byte, error) {
		if _, ok := ctx.Deadline(); !ok {
			t.Fatal("reload cover launcher has no deadline")
		}
		return []byte("token-456\n"), nil
	}
	if got := reloadCoverBegin(); got != "token-456" {
		t.Fatalf("reloadCoverBegin() = %q, want token", got)
	}
}

func TestReloadJoinsExistingPass(t *testing.T) {
	old := reloadCoverBegin
	t.Cleanup(func() { reloadCoverBegin = old })
	reloadCoverBegin = func() string {
		t.Fatal("joined reload raised a second cover")
		return ""
	}
	pass := &reloadPass{done: make(chan struct{}), reply: "err reload: original failure"}
	d := &daemon{reloading: pass}
	close(pass.done)
	if got := d.reload(); got != pass.reply {
		t.Fatalf("joined reload returned %q, want %q", got, pass.reply)
	}
}

func TestReloadReadyPIDRejectsUnreadyAndExitedManagedDesktop(t *testing.T) {
	exited := make(chan struct{})
	run := &desktopRun{shima: true, key: styleXPilotKey, exited: exited}
	cmd := &exec.Cmd{Process: &os.Process{Pid: 12345}}
	d := &daemon{proc: map[string]*exec.Cmd{"shell": cmd}, desktop: run}
	if got := d.reloadReadyPID("shell"); got != 0 {
		t.Fatalf("accepted unready PID %d", got)
	}
	run.readySeen.Store(true)
	if got := d.reloadReadyPID("shell"); got != cmd.Process.Pid {
		t.Fatalf("ready PID = %d, want %d", got, cmd.Process.Pid)
	}
	close(exited)
	if got := d.reloadReadyPID("shell"); got != 0 {
		t.Fatalf("accepted exited PID %d", got)
	}
}

func TestReloadStopIsIntentionalWhenManagedDesktopExitsCleanly(t *testing.T) {
	d := shimaTestDaemon(t, "iris")
	exited := make(chan struct{})
	run := &desktopRun{shima: true, key: styleXDevSelectionPrefix + "/test", exited: exited}
	cmd := exec.Command("sh", "-c", `trap 'exit 0' TERM; echo ready; while :; do sleep 1; done`)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	out, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = cmd.Process.Kill() })
	if line, err := bufio.NewReader(out).ReadString('\n'); line != "ready\n" || err != nil {
		t.Fatalf("process did not install SIGTERM handler: %q, %v", line, err)
	}
	d.desktop = run
	d.proc = map[string]*exec.Cmd{"shell": cmd}
	done := make(chan error, 1)
	go func() {
		err := cmd.Wait()
		close(exited)
		done <- err
	}()
	d.mu.Lock()
	d.stopSurfaceLocked("shell", cmd)
	d.mu.Unlock()
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("expected a clean exit, not a signal exit: %v", err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("managed desktop did not stop")
	}
	d.restoreAfterShima(run, cmd, filepath.Join(t.TempDir(), "log"))
	if !run.intentional.Load() || d.shimaBlocked {
		t.Fatalf("intentional = %t, fallback = %t", run.intentional.Load(), d.shimaBlocked)
	}
}
