#!/usr/bin/env bash
# Behaviour of ryoku-cmd-record around GPU Screen Recorder (GSR), run against a
# stand-in gpu-screen-recorder so no GPU or display is needed. It pins what users
# hit: a machine without a hardware encoder must still record (CPU, or another
# hardware codec), a failed GSR probe must never block a capture, region boxes go
# straight to -w, and a capture that dies explains itself (an NVIDIA update that
# needs a restart, a session with no GPU driver, or GSR's own words).
set -euo pipefail

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

bin="$tmp/bin"
mkdir -p "$bin" "$tmp/under-test" "$tmp/lib"
# A copy, so the post-save hook resolves to the stand-in below, not its sibling.
cp "$repo/ryoku/shell/scripts/ryoku-cmd-record" "$tmp/under-test/ryoku-cmd-record"
recorder="$tmp/under-test/ryoku-cmd-record"
events="$tmp/events"
argv_file="$tmp/gsr-argv"

cat >"$bin/gpu-screen-recorder" <<'EOF'
#!/usr/bin/env bash
if [[ ${1:-} == --info ]]; then
  [[ -f $GSR_INFO ]] && cat "$GSR_INFO"
  exit "${GSR_INFO_RC:-0}"
fi
printf '%s\n' "$*" >"$GSR_ARGV"
if [[ $GSR_MODE == fail ]]; then
  printf '%s\n' "$GSR_STDERR" >&2
  exit 1
fi
out=""
while (($# > 0)); do
  [[ $1 == -o ]] && out="$2"
  shift
done
printf 'video' >"$out"
for ((attempt=0; attempt<100; attempt++)); do
  if [[ -s $RYOKU_STATE_PATH/recorder-status.json ]]; then
    cp "$RYOKU_STATE_PATH/recorder-status.json" "$GSR_STATUS"
    break
  fi
  sleep 0.01
done
if [[ $GSR_MODE == contend ]]; then
  GSR_MODE=record bash "$RECORDER_PATH" start --monitor DP-2
fi
EOF
cat >"$bin/gsr-cli" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
cat >"$bin/notify-send" <<'EOF'
#!/usr/bin/env bash
printf 'notify %s\n' "$*" >>"$EVENTS"
EOF
cat >"$bin/logger" <<'EOF'
#!/usr/bin/env bash
printf 'logger %s\n' "$*" >>"$EVENTS"
EOF
cat >"$bin/ryoku-cmd-recording-saved" <<'EOF'
#!/usr/bin/env bash
printf 'saved %s\n' "$1" >>"$EVENTS"
EOF
cat >"$bin/ryoku-hub" <<'EOF'
#!/usr/bin/env bash
[[ ${1:-} == outputs ]] && printf '[{"name":"DP-1","focused":true}]\n'
EOF
cat >"$bin/pactl" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  'list short sources') printf '1\tmix.monitor\tPipeWire\n2\tstudio_mic\tPipeWire\n' ;;
  get-default-sink) echo mix ;;
  get-default-source) echo studio_mic ;;
  *) exit 1 ;;
esac
EOF
cat >"$bin/ryoku-cmd-discord-compress" <<'EOF'
#!/usr/bin/env python3
import os
import subprocess
import sys

subprocess.run(["flock", "-n", os.path.join(os.environ["RYOKU_STATE_PATH"], "recorder.lock"), "true"], check=True)
with open(os.environ["EVENTS"], "a") as events:
    events.write("compress " + " ".join(sys.argv[1:]) + "\n")
print('{"status":"skipped"}')
EOF
for dep in ffmpeg ffprobe; do
  printf '#!/bin/bash\nexit 0\n' >"$bin/$dep"
done
chmod +x "$bin"/*

# --info as GSR prints it, with only the given encoders in video_codecs.
info_with() {
  {
    printf 'section=system_info\ndisplay_server|wayland\nsection=gpu_info\nvendor|amd\n'
    printf 'section=video_codecs\n'
    local codec
    for codec in "$@"; do printf '%s\n' "$codec"; done
    printf 'section=image_formats\njpeg\npng\nsection=capture_options\nDP-1|2560x1440\nregion\n'
  } >"$tmp/info"
}

# Runs one capture; GSR_MODE, GSR_STDERR, GSR_INFO_RC and RYOKU_RECORD_* pass through.
record() {
  rm -rf "$tmp/state" "$tmp/out" "$events" "$argv_file" "$tmp/status"
  env -i PATH="$bin:/usr/bin:/bin" HOME="$tmp/home" \
    XDG_CONFIG_HOME="$tmp/config" XDG_RUNTIME_DIR="$tmp/run" \
    XDG_CACHE_HOME="$tmp/cache" \
    RYOKU_STATE_PATH="$tmp/state" RYOKU_SHELL_RECORDINGS_DIR="$tmp/out" \
    RYOKU_RECORD_NVIDIA_MODULE_VERSION="$tmp/nvidia-version" \
    RYOKU_RECORD_NVIDIA_LIB_DIRS="$tmp/lib" \
    EVENTS="$events" GSR_ARGV="$argv_file" GSR_INFO="$tmp/info" GSR_STATUS="$tmp/status" \
    RECORDER_PATH="$recorder" \
    GSR_MODE="${GSR_MODE:-record}" GSR_STDERR="${GSR_STDERR:-}" GSR_INFO_RC="${GSR_INFO_RC:-0}" \
    ${RYOKU_RECORD_ENCODER:+RYOKU_RECORD_ENCODER="$RYOKU_RECORD_ENCODER"} \
    ${RYOKU_RECORD_CODEC:+RYOKU_RECORD_CODEC="$RYOKU_RECORD_CODEC"} \
    bash "$recorder" start "$@" >/dev/null 2>"$tmp/stderr" || true
}

argv() { cat "$argv_file" 2>/dev/null || true; }
# Every given "flag value" pair appears in GSR's argv.
has_args() {
  local pair
  for pair in "$@"; do
    [[ " $(argv) " == *" $pair "* ]] || return 1
  done
}
notified() { grep -qF -- "$1" "$events" 2>/dev/null; }
recorded() {
  local clip
  for clip in "$tmp/out"/*."$1"; do
    [[ -s $clip ]] && return 0
  done
  return 1
}

# 1. A GPU that encodes the configured codec records exactly as configured.
info_with h264 h264_software hevc av1
record --fullscreen
has_args "-w DP-1" || fail "fullscreen did not target the focused output: $(argv)"
has_args "-k h264" "-encoder gpu" || fail "configured hardware H.264 was not used: $(argv)"
recorded mp4 || fail "no clip was written"
! notified fallback || fail "a fallback was announced with the configured codec available"
jq -e '.output == "DP-1" and (has("geometry") | not)' "$tmp/status" >/dev/null \
  || fail "fullscreen status did not identify its named capture target"

# 2. No hardware encoder, libx264 present (Intel without VA-API, nouveau, VMs):
# record on the CPU instead of refusing.
info_with h264_software
record --fullscreen
has_args "-k h264" "-encoder cpu" || fail "no hardware encoder did not fall back to CPU H.264: $(argv)"
recorded mp4 || fail "the CPU fallback wrote no clip"
notified "Recording with the CPU" || fail "the CPU fallback was not announced"

# 3. Stock Fedora: no H.264 and no libx264, but AV1 in hardware.
info_with av1
record --fullscreen
has_args "-k av1" "-c mp4" || fail "H.264-less GPU did not fall back to AV1 in mp4: $(argv)"

# 4. Only VP9 in hardware: VP9 needs webm, and the clip is named for it.
info_with vp9
record --fullscreen
has_args "-k vp9" "-c webm" || fail "VP9 fallback did not switch to webm: $(argv)"
recorded webm || fail "the VP9 clip is not a .webm"

# 5. A probe that fails (GSR cannot reach the GPU) never blocks the capture:
# GSR runs as configured and speaks for itself.
info_with h264
GSR_INFO_RC=22 record --fullscreen
has_args "-k h264" "-encoder gpu" || fail "a failed probe stopped or changed the capture: $(argv)"

# 6. Nothing encodable at all refuses up front with a reason, and GSR never starts.
info_with
record --fullscreen
[[ ! -e $argv_file ]] || fail "GSR was started with no encoder available: $(argv)"
notified "No video encoder is available" || fail "the missing encoder was not explained"

# 7. CPU encoding is H.264 only, whatever codec the settings name.
info_with h264_software hevc
RYOKU_RECORD_ENCODER=cpu RYOKU_RECORD_CODEC=hevc record --fullscreen
has_args "-encoder cpu" "-k h264" || fail "CPU encoding was not given H.264: $(argv)"

# 8. A region box goes straight to -w (GSR 6 deprecated -region).
info_with h264
record --region --geometry 960x600+480+300
has_args "-w 960x600+480+300" || fail "region box did not reach -w: $(argv)"
[[ " $(argv) " != *" -region "* ]] || fail "the deprecated -region option is still passed: $(argv)"

# 8b. An output left of or above the primary one has negative layout offsets.
info_with h264
record --region --geometry 1440x900+0+-900
has_args "-w 1440x900+0+-900" || fail "region on a negative offset was refused: $(argv)"
jq -e '.geometry == "1440x900+0+-900" and (has("output") | not)' "$tmp/status" >/dev/null \
  || fail "region status did not preserve its validated geometry"

# 9. GSR dies after an NVIDIA update that has not been restarted into: the
# loaded module is older than the installed libraries. Say restart, and journal it.
llvmpipe="gsr error: your opengl environment is not properly setup. It's using llvmpipe (software rendering) for opengl instead of your graphics card."
printf '615.71.09\n' >"$tmp/nvidia-version"
: >"$tmp/lib/libEGL_nvidia.so.615.78.08"
ln -sf libEGL_nvidia.so.615.78.08 "$tmp/lib/libEGL_nvidia.so.0"
info_with h264
GSR_MODE=fail GSR_STDERR="$llvmpipe" record --fullscreen
notified "The NVIDIA driver was updated. Restart the computer to record again." \
  || fail "a pending NVIDIA restart was not named: $(cat "$events" 2>/dev/null)"
grep -q '^logger -t ryoku-cmd-record ' "$events" || fail "the failure was not journalled"
grep -qF "$llvmpipe" "$tmp/state/recorder.log" || fail "GSR's own error was not kept in recorder.log"

# 10. The same failure with matching NVIDIA versions is no restart: the session
# has no GPU driver at all.
printf '615.78.08\n' >"$tmp/nvidia-version"
GSR_MODE=fail GSR_STDERR="$llvmpipe" record --fullscreen
notified "no working GPU driver" || fail "software rendering was not explained: $(cat "$events" 2>/dev/null)"
! notified "Restart the computer" || fail "matching NVIDIA versions still asked for a restart"

# 11. Anything else GSR reports reaches the user in GSR's own words.
GSR_MODE=fail GSR_STDERR="gsr error: failed to find monitor DP-1" record --fullscreen
notified "failed to find monitor DP-1" || fail "GSR's error did not reach the notification"

# Opt-in audio and legacy flags share source selectors, not mode defaults.
mkdir -p "$tmp/config/ryoku"
config="$tmp/config/ryoku/recording.json"
cat >"$config" <<'EOF'
{"audioMode":"both","systemAudioSource":"mix.monitor","microphoneSource":"studio_mic",
 "cursor":false,"showNotifications":false,"nameFormat":"custom-clip","fallbackCpu":false,
 "discord":true,"discordTargetMb":8,"discordOnlyIfNeeded":false,
 "discordMaxDimension":960,"discordAudioKbps":64,"discordPreset":"veryfast"}
EOF
info_with h264 h264_software
record --configured-audio
has_args '-a device:mix.monitor|device:studio_mic' '-cursor no' '-fallback-cpu-encoding no' \
  || fail "configured audio or disabled settings did not reach GSR: $(argv)"
jq -e '.requestedAudioMode == "both" and .activeAudioMode == "both" and .audioFallback == false' "$tmp/status" >/dev/null \
  || fail "status did not report the available configured audio sources"
[[ -s "$tmp/out/custom-clip.mp4" ]] || fail "custom clip name was not used"
! notified 'saved ' || fail "the disabled saved notification was delivered"
notified '--target-mb 8 --audio-kbps 64 --safety-margin-mb 0.5 --preset veryfast --max-dimension 960 --quiet --json --force' \
  || fail "Discord parameters were not passed, or compression inherited the recording lock"

record --configured-audio --with-microphone-audio
has_args '-a device:studio_mic' || fail "explicit microphone flag did not override configured audio mode: $(argv)"
record --monitor screen
[[ " $(argv) " != *" -a "* ]] || fail "legacy start without audio flags used configured audio"
jq -e '(has("output") or has("geometry")) | not' "$tmp/status" >/dev/null \
  || fail "generic screen capture was advertised as a named output"

# IPC may still be unavailable when a different entry point attempts a start.
GSR_MODE=contend record --monitor DP-1
has_args '-w DP-1' || fail "a simultaneous start replaced the active recorder"
notified "A recording is already starting or running" || fail "a simultaneous start was not rejected"

printf '%s\n' '{"audioMode":"both","systemAudioSource":"missing.monitor","microphoneSource":"studio_mic","discord":false,"showNotifications":false}' >"$config"
record --configured-audio
has_args '-a default_output|device:studio_mic' || fail "missing explicit source did not fall back to default: $(argv)"
jq -e '.activeAudioMode == "both" and .audioFallback == true' "$tmp/status" >/dev/null \
  || fail "status hid the fallback from a missing custom source"
! notified 'compress ' || fail "disabled Discord preset still compressed"
record --discord
notified 'compress ' || fail "--discord did not override disabled compression"

printf '%s\n' '{"fallbackCpu":false,"showNotifications":false}' >"$config"
info_with h264_software
record --fullscreen
[[ ! -e $argv_file ]] || fail "disabled CPU fallback still launched GSR on the CPU: $(argv)"
notified "CPU fallback is disabled" || fail "CPU fallback failure was hidden by the saved notification setting"

echo "screen-recorder: settings, capture targets, encoder fallback and failure reasons hold"
