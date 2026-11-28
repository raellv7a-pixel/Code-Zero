package main

import (
	"slices"
	"strings"
	"testing"
)

func TestCaptureRegistryReplaysAndTracksConcurrentSessions(t *testing.T) {
	// An existing stream is already idle when we attach. It still counts until
	// the portal removes its node. A later stream must survive its removal.
	input := `
		[{"id":21,"type":"PipeWire:Interface:Node","info":{"state":"idle","props":{"media.class":"Video/Source","media.name":"xdph-streaming-first"}}}]
		[{"id":22,"type":"PipeWire:Interface:Node","info":{"state":"running","props":{"media.class":"Video/Source","media.name":"xdph-streaming-second"}}}]
		[{"id":21,"info":null}]
		[{"id":22,"type":"PipeWire:Interface:Node","info":{"state":"suspended","props":{"media.class":"Video/Source","media.name":"xdph-streaming-second"}}}]
		[{"id":22,"info":null}]
	`
	var got []captureFrame
	consumeCaptureRegistry(strings.NewReader(input), func(frame captureFrame) { got = append(got, frame) })
	want := []captureFrame{{Active: true, Supported: true}, {Supported: true}}
	if !slices.Equal(got, want) {
		t.Fatalf("frames = %+v, want %+v", got, want)
	}
}

func TestCaptureRegistryIgnoresUnrelatedNodes(t *testing.T) {
	input := `
		[{"id":23,"type":"PipeWire:Interface:Node","info":{"props":{"media.class":"Video/Source","media.name":"camera"}}},
		 {"id":24,"type":"PipeWire:Interface:Node","info":{"props":{"media.class":"Audio/Source","media.name":"xdph-streaming-microphone"}}},
		 {"id":25,"type":"PipeWire:Interface:Node","info":{"props":{"media.class":"Video/Source","media.name":1234}}}]
		[{"id":23,"info":null}]
		[{"id":23,"type":"PipeWire:Interface:Node","info":{"props":{"media.class":"Video/Source","media.name":"xdph-streaming-shared"}}}]
		[{"id":25,"info":null}]
		[{"id":23,"info":null}]
	`
	var got []captureFrame
	consumeCaptureRegistry(strings.NewReader(input), func(frame captureFrame) { got = append(got, frame) })
	want := []captureFrame{{Supported: true}, {Active: true, Supported: true}, {Supported: true}}
	if !slices.Equal(got, want) {
		t.Fatalf("frames = %+v, want %+v", got, want)
	}
}
