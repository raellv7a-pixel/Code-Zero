package main

import (
	"encoding/json"
	"testing"
)

func TestRecordingSettingsPersistAndRejectPartialWrite(t *testing.T) {
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())
	update := json.RawMessage(`{"settings":{"audioMode":"both","microphoneSource":"alsa_input.usb-Mic","showNotifications":false,"fallbackCpu":false,"discord":true,"discordTargetMb":8}}`)
	if _, err := recordSettingsCall(update); err != nil {
		t.Fatal(err)
	}
	invalid := json.RawMessage(`{"settings":{"audioMode":"none","discordTargetMb":0}}`)
	if _, err := recordSettingsCall(invalid); err == nil {
		t.Fatal("accepted invalid size limit")
	}
	result, err := recordSettingsCall(nil)
	if err != nil {
		t.Fatal(err)
	}
	got := result.(map[string]any)
	for key, want := range map[string]any{
		"audioMode": "both", "microphoneSource": "alsa_input.usb-Mic",
		"showNotifications": false, "fallbackCpu": false, "discord": true, "discordTargetMb": 8,
	} {
		if got[key] != want {
			t.Errorf("%s: got %v, want %v", key, got[key], want)
		}
	}
}
