.pragma library

// RecordingPage as data. Generated from the page it replaces.
// Descriptions are written by hand; the inventory carries engineering
// notes, which are not user copy. The recording.json rows name the store the
// recorder daemon owns and writes; the page edits them over the shell socket.

var rows = [
    {
        "tab": "",
        "group": "KEY PRESSES",
        "key": "keypressTheme",
        "label": "Keycap style",
        "desc": "Dark keycaps use white type; Light keycaps use black type",
        "ctl": "seg",
        "src": "keypresses.json",
        "opts": [
            "dark",
            "light"
        ]
    },
    {
        "tab": "",
        "group": "KEY PRESSES",
        "key": "keypressMode",
        "label": "Visible keys",
        "desc": "Show every key, or hide ordinary typing and keep shortcuts.",
        "ctl": "seg",
        "src": "keypresses.json",
        "opts": [
            "all",
            "shortcuts"
        ]
    },
    {
        "tab": "",
        "group": "QUALITY",
        "key": "fps",
        "label": "Framerate",
        "desc": "Frames per second; higher is smoother but larger.",
        "ctl": "step",
        "src": "recording.json",
        "unit": "fps",
        "lo": 1,
        "hi": 360
    },
    {
        "tab": "",
        "group": "QUALITY",
        "key": "framerateMode",
        "label": "Framerate mode",
        "desc": "Constant plays everywhere; variable is smaller but choppier.",
        "ctl": "seg",
        "src": "recording.json",
        "opts": [
            "cfr",
            "vfr"
        ]
    },
    {
        "tab": "",
        "group": "QUALITY",
        "key": "quality",
        "label": "Quality",
        "desc": "Higher settings look crisper but make larger files.",
        "ctl": "seg",
        "src": "recording.json",
        "opts": [
            "medium",
            "high",
            "very_high",
            "ultra"
        ]
    },
    {
        "tab": "",
        "group": "QUALITY",
        "key": "bitrateMode",
        "label": "Rate control",
        "desc": "Quality targets a look; Constant pins a fixed bitrate.",
        "ctl": "seg",
        "src": "recording.json",
        "opts": [
            "quality",
            "cbr"
        ]
    },
    {
        "tab": "",
        "group": "QUALITY",
        "key": "bitrate",
        "label": "Bitrate",
        "desc": "The fixed data rate used in Constant mode.",
        "ctl": "step",
        "src": "recording.json",
        "unit": "kbps",
        "lo": 500,
        "hi": 200000,
        "step": 500
    },
    {
        "tab": "",
        "group": "QUALITY",
        "key": "maxResolution",
        "label": "Maximum resolution",
        "desc": "Scale the capture down to save space; Native keeps full size.",
        "ctl": "seg",
        "src": "recording.json",
        "opts": [
            "native",
            "1080p",
            "1440p",
            "2160p"
        ]
    },
    {
        "tab": "",
        "group": "FILE",
        "key": "container",
        "label": "Container",
        "desc": "MP4 with H.264 plays in browsers and Discord; MKV and WebM are pickier.",
        "ctl": "seg",
        "src": "recording.json",
        "opts": [
            "mp4",
            "mkv",
            "webm"
        ]
    },
    {
        "tab": "",
        "group": "FILE",
        "key": "directory",
        "label": "Save recordings to",
        "desc": "Leave empty to follow your Videos folder.",
        "ctl": "text",
        "src": "recording.json"
    },
    {
        "tab": "",
        "group": "FILE",
        "key": "nameFormat",
        "label": "Recording filename format",
        "desc": "Use date and time placeholders such as %Y, %m, %d, %H, %M and %S. The file extension is added automatically.",
        "ctl": "text",
        "src": "recording.json",
        "eg": "recording_%Y-%m-%d_%H.%M.%S"
    },
    {
        "tab": "",
        "group": "FILE",
        "key": "showNotifications",
        "label": "Notify when recordings are saved",
        "desc": "Show a notification with the saved recording. Errors are always reported.",
        "ctl": "sw",
        "src": "recording.json"
    },
    {
        "tab": "",
        "group": "ENCODER",
        "key": "codec",
        "label": "Codec",
        "desc": "H.264 plays anywhere; HEVC and AV1 are smaller but need a newer GPU.",
        "ctl": "seg",
        "src": "recording.json",
        "opts": [
            "h264",
            "hevc",
            "av1"
        ]
    },
    {
        "tab": "",
        "group": "ENCODER",
        "key": "encoder",
        "label": "Encoder",
        "desc": "GPU barely loads the CPU; pick CPU if GPU encoding fails.",
        "ctl": "seg",
        "src": "recording.json",
        "opts": [
            "gpu",
            "cpu"
        ]
    },
    {
        "tab": "",
        "group": "ENCODER",
        "key": "fallbackCpu",
        "label": "Fall back to CPU encoding",
        "desc": "Try CPU encoding if GPU encoding fails to start.",
        "ctl": "sw",
        "src": "recording.json"
    },
    {
        "tab": "",
        "group": "ENCODER",
        "key": "cursor",
        "label": "Show the cursor",
        "desc": "Draws the mouse pointer into the video.",
        "ctl": "sw",
        "src": "recording.json"
    },
    {
        "tab": "",
        "group": "ENCODER",
        "key": "colorRange",
        "label": "Color range",
        "desc": "Limited matches most players; Full is richer but can look washed out.",
        "ctl": "seg",
        "src": "recording.json",
        "opts": [
            "limited",
            "full"
        ]
    },
    {
        "tab": "",
        "group": "ENCODER",
        "key": "keyint",
        "label": "Keyframe interval",
        "desc": "Seconds between keyframes; lower seeks smoother but grows the file.",
        "ctl": "step",
        "src": "recording.json",
        "unit": "s",
        "lo": 1,
        "hi": 600
    },
    {
        "tab": "",
        "group": "AUDIO",
        "key": "audioMode",
        "label": "Default recording audio",
        "desc": "Choose which audio Style-X records by default. Explicit audio choices in other recorder controls take priority.",
        "ctl": "seg",
        "src": "recording.json",
        "opts": ["none", "system", "microphone", "both"]
    },
    {
        "tab": "",
        "group": "AUDIO",
        "key": "systemAudioSource",
        "label": "System audio device",
        "desc": "Choose which playback device to record. System default follows the current default output.",
        "ctl": "pick",
        "src": "recording.json"
    },
    {
        "tab": "",
        "group": "AUDIO",
        "key": "microphoneSource",
        "label": "Microphone device",
        "desc": "Choose which microphone to record. System default follows the current default input.",
        "ctl": "pick",
        "src": "recording.json"
    },
    {
        "tab": "",
        "group": "AUDIO",
        "key": "audioCodec",
        "label": "Audio codec",
        "desc": "Opus sounds better at low bitrates; AAC plays in more editors.",
        "ctl": "seg",
        "src": "recording.json",
        "opts": [
            "opus",
            "aac"
        ]
    },
    {
        "tab": "",
        "group": "AUDIO",
        "key": "audioBitrate",
        "label": "Audio bitrate",
        "desc": "Leave at 0 to let the codec choose.",
        "ctl": "step",
        "src": "recording.json",
        "unit": "kbps",
        "lo": 0,
        "hi": 1024
    },
    {
        "tab": "",
        "group": "DISCORD",
        "key": "discord",
        "label": "Export a Discord copy",
        "desc": "Create a shareable copy after recording. The original is kept.",
        "ctl": "sw",
        "src": "recording.json"
    },
    {
        "tab": "",
        "group": "DISCORD",
        "key": "discordTargetMb",
        "label": "Discord size limit",
        "desc": "Target the upload size limit that applies to your Discord account or server.",
        "ctl": "step",
        "src": "recording.json",
        "unit": "MB",
        "lo": 1,
        "hi": 100
    },
    {
        "tab": "",
        "group": "DISCORD",
        "key": "discordOnlyIfNeeded",
        "label": "Export only when the original is too large",
        "desc": "Skip the extra copy when the original already fits the size limit.",
        "ctl": "sw",
        "src": "recording.json"
    },
    {
        "tab": "",
        "group": "DISCORD",
        "key": "discordMaxDimension",
        "label": "Longest side of Discord copy",
        "desc": "Limit the longest side of the exported video. Smaller videos are easier to compress.",
        "ctl": "step",
        "src": "recording.json",
        "unit": "px",
        "lo": 320,
        "hi": 3840
    },
    {
        "tab": "",
        "group": "DISCORD",
        "key": "discordAudioKbps",
        "label": "Discord copy audio bitrate",
        "desc": "Higher audio bitrates leave less space for video.",
        "ctl": "step",
        "src": "recording.json",
        "unit": "kbps",
        "lo": 32,
        "hi": 320
    },
    {
        "tab": "",
        "group": "DISCORD",
        "key": "discordPreset",
        "label": "Discord encoding speed",
        "desc": "Slower presets usually give better quality at the same size.",
        "ctl": "seg",
        "src": "recording.json",
        "opts": ["veryfast", "medium", "slow", "veryslow"]
    }
];
