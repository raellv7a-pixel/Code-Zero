package wm

import (
	"context"
	"errors"
	"fmt"
	"os/exec"
	"strings"
)

// QuickApps delegates shortcut inspection and the prepare/finish halves of a
// Quick Apps save. The provider owns binding and workspace semantics; the Hub
// owns the locked desktop store transaction between those halves.
func (c *Client) QuickApps(verb string, args ...string) ([]byte, error) {
	if c.bin == "" {
		return nil, ErrNoProvider
	}
	if !c.Can(CapQuickApps) {
		return nil, fmt.Errorf("%w: quick apps", ErrUnsupported)
	}
	cmd := providerCommandContext(context.Background(), c.bin, append([]string{"quick-apps", verb}, args...)...)
	out, err := cmd.Output()
	var exit *exec.ExitError
	if errors.As(err, &exit) && len(exit.Stderr) != 0 {
		// Do not add the full save payload to the user's error notification.
		return nil, fmt.Errorf("quick apps %s: %s", verb, strings.TrimSpace(string(exit.Stderr)))
	}
	return out, err
}
