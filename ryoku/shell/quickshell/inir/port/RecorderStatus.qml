pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import qs.ryokuPort

// Keep the native iRiS consumers; the recorder's lifetime, timer and settings
// are the same Ryoku service used by the other shell styles.
Singleton {
    id: root

    readonly property bool isRecording: RyokuRecorder.active && RyokuRecorder.statusPresent && RyokuRecorder.recorderPid > 0
    readonly property int elapsedSeconds: isRecording ? RyokuRecorder.elapsedSec : 0
    readonly property string configuredAudioMode: RyokuRecorder.configuredAudioMode
    readonly property string effectiveAudioMode: isRecording ? RyokuRecorder.activeAudioMode : configuredAudioMode
    readonly property string recordingsDirectory: {
        const override = Quickshell.env("RYOKU_SHELL_RECORDINGS_DIR")
        if (override) return override
        const configured = RyokuRecorder.configuredDirectory
        const home = Quickshell.env("HOME")
        if (configured) return configured.startsWith("~") ? home + configured.slice(1) : configured
        return (Quickshell.env("XDG_VIDEOS_DIR") || home + "/Videos") + "/Recordings"
    }

    function setConfiguredAudioMode(mode: string): void { RyokuRecorder.setSetting("audioMode", mode) }
    function setRecordingsDirectory(directory: string): void { RyokuRecorder.setSetting("directory", directory) }
    function startCommand(geometry: string, configuredAudio: bool): var {
        const args = ["ryoku-shell", "record", "start"]
        if (geometry) args.push("--region", "--geometry", geometry)
        else args.push("--fullscreen")
        if (configuredAudio) args.push("--configured-audio")
        return args
    }
    function start(geometry: string, configuredAudio: bool): void {
        Quickshell.execDetached(root.startCommand(geometry, configuredAudio))
    }
    function stop(): void { Quickshell.execDetached(["ryoku-shell", "record", "stop"]) }
    function toggle(): void {
        if (root.isRecording) root.stop()
        else root.start("", true)
    }
}
