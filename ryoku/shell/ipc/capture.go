package main

import (
	"context"
	"encoding/json"
	"io"
	"os/exec"
	"strings"
	"time"

	wm "ryoku-wm"
)

const (
	capturePortalBackend = wm.ProviderHyprland
	captureNodeType      = "PipeWire:Interface:Node"
	captureNodePrefix    = "xdph-streaming-"
)

type captureFrame struct {
	Active    bool `json:"active"`
	Supported bool `json:"supported"`
}

// The Hyprland portal creates a Video/Source node per selected ScreenCast
// stream and destroys it on close. Keep it active for the node's whole lifetime:
// compositor screencast edges are based on copied frames, including screenshots,
// and go idle between frames. The PipeWire registry also replays existing nodes
// when we attach. This does not detect native, non-portal capture or KMS readers.
// See xdg-desktop-portal-hyprland's CPipewireConnection::createStream.
type captureNode struct {
	ID   uint32 `json:"id"`
	Type string `json:"type"`
	Info *struct {
		Props struct {
			// pw-dump represents numeric-looking property values as numbers.
			Name  any `json:"media.name"`
			Class any `json:"media.class"`
		} `json:"props"`
	} `json:"info"`
}

func applyCaptureBatch(active map[uint32]struct{}, nodes []captureNode) {
	for _, node := range nodes {
		if node.ID == 0 {
			continue
		}
		if node.Type == "" && node.Info == nil {
			// Registry removal is {"id": N, "info": null} for a node.
			delete(active, node.ID)
			continue
		}
		if node.Type != captureNodeType || node.Info == nil {
			continue
		}
		name, _ := node.Info.Props.Name.(string)
		class, _ := node.Info.Props.Class.(string)
		if class == "Video/Source" && strings.HasPrefix(name, captureNodePrefix) {
			active[node.ID] = struct{}{}
		} else {
			delete(active, node.ID)
		}
	}
}

// consumeCaptureRegistry reads the initial registry and then the change batches
// from the same connection. A separate snapshot command would leave a gap.
func consumeCaptureRegistry(r io.Reader, publish func(captureFrame)) {
	decoder := json.NewDecoder(r)
	active := make(map[uint32]struct{})
	last := captureFrame{}
	for {
		var batch []captureNode
		if err := decoder.Decode(&batch); err != nil {
			return
		}
		applyCaptureBatch(active, batch)
		frame := captureFrame{Active: len(active) != 0, Supported: true}
		if frame != last {
			publish(frame)
			last = frame
		}
	}
}

func (d *daemon) startCapture() {
	topic := d.registerTopic("capture")
	publish := func(frame captureFrame) {
		body, _ := json.Marshal(frame)
		topic.publish(body)
	}
	publish(captureFrame{})

	path, err := exec.LookPath("pw-dump")
	if d.wmc == nil || err != nil {
		return
	}
	go func() {
		ctx, cancel := context.WithCancel(context.Background())
		defer cancel()
		go func() {
			select {
			case <-d.quit:
				cancel()
			case <-ctx.Done():
			}
		}()
		caps, err := d.wmc.CapsContext(ctx)
		if err == nil && caps.PortalBackend == capturePortalBackend && caps.Instance != "" {
			watchCapture(ctx, path, publish)
		}
	}()
}

func watchCapture(ctx context.Context, path string, publish func(captureFrame)) {
	const minBackoff = 500 * time.Millisecond
	const maxBackoff = 5 * time.Second
	backoff := minBackoff
	var active bool
	for ctx.Err() == nil {
		cmd := exec.CommandContext(ctx, path, "--monitor", "--no-colors")
		if stdout, err := cmd.StdoutPipe(); err == nil {
			if err := cmd.Start(); err == nil {
				consumeCaptureRegistry(stdout, func(frame captureFrame) {
					backoff = minBackoff
					active = frame.Active
					publish(frame)
				})
				// A decode failure can leave the monitor alive with no reader.
				_ = cmd.Process.Kill()
				_ = cmd.Wait()
				publish(captureFrame{Active: active})
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(backoff):
			backoff = min(backoff*2, maxBackoff)
		}
	}
}
