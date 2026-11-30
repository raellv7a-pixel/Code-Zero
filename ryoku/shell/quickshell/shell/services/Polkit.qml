pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// QML view of the daemon `polkit` topic. The daemon is the PolicyKit1
// authentication agent: it takes BeginAuthentication from polkitd, runs the PAM
// conversation through polkit-agent-helper-1, and streams the live prompt here.
// This only renders and collects input, so the secret never becomes a process
// argument and the D-Bus and PAM plumbing stays in the daemon.
//
// `prompt` is PAM's own text ("Password: ", or a fingerprint nudge), `echo` says
// whether it may be shown as typed, and `error` carries a failed attempt so the
// island can retry in place rather than closing and reopening.
Singleton {
    id: root

    property bool active: false
    property real requestId: 0
    property real promptId: 0
    property string actionId: ""
    property string program: ""
    property string message: ""     // the action's description, from polkitd
    property string info: ""        // PAM_TEXT_INFO
    property string error: ""       // PAM_ERROR_MSG, e.g. a wrong password
    property string prompt: ""      // PAM_PROMPT_ECHO_OFF/ON text
    property bool echo: false       // true when the answer may be shown
    property bool awaiting: false
    property bool busy: false       // an answer is with PAM, awaiting the verdict
    property string fingerprint: "" // "" none, "scanning", "fail" (pam_fprintd)
    readonly property bool canAnswer: active && awaiting && !busy

    readonly property string sockPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/ryoku-shell.sock"

    signal requestStarted()
    signal finished(result: string)
    // Clear input on a new PAM question, not on status from the same question.
    signal refreshed()

    function apply(line) {
        try {
            const f = JSON.parse(line);
            const active = f.active === true;
            const requestId = f.requestId || 0;
            const promptId = f.promptId || 0;
            const newRequest = active && (!root.active || root.requestId !== requestId);
            const newPrompt = active && (newRequest || (requestId
                ? root.promptId !== promptId
                : root.prompt !== (f.prompt || "") || root.error !== (f.error || "")));
            if (!active && root.active && requestId && requestId === root.requestId && f.result)
                root.finished(f.result);
            root.requestId = requestId;
            root.promptId = promptId;
            root.actionId = f.actionId || "";
            root.program = f.program || "";
            root.message = f.message || "";
            root.info = f.info || "";
            root.error = f.error || "";
            root.prompt = f.prompt || "";
            root.echo = f.echo === true;
            root.fingerprint = f.fingerprint || "";
            root.awaiting = f.awaiting ?? (root.prompt.length > 0);
            if (!active || newPrompt)
                root.busy = false;
            root.active = active;
            if (newRequest)
                root.requestStarted();
            if (newPrompt)
                root.refreshed();
        } catch (e) {
            // A malformed frame must never wedge the island open over the desktop.
            root.active = false;
            root.busy = false;
        }
    }

    function submit(secret) {
        if (!root.canAnswer)
            return;
        root.busy = true;
        root.send("polkit.submit", { password: secret, requestId: root.requestId, promptId: root.promptId });
    }

    function cancel() {
        if (!root.active)
            return;
        root.busy = true;
        root.send("polkit.cancel", { requestId: root.requestId });
    }

    function send(method, args) {
        ctl.queued += "call " + method + " " + JSON.stringify(args) + "\n";
        if (ctl.connected)
            ctl.flushQueued();
        else
            ctl.connected = true;
    }

    // Subscription: connect, ask once, then stream. A second write to this
    // connection would half-close the stream (daemon rule), so calls use ctl.
    Socket {
        id: sub
        path: root.sockPath
        parser: SplitParser { onRead: line => root.apply(line) }
        Component.onCompleted: connected = true
        onConnectionStateChanged: {
            if (connected) {
                write("subscribe polkit\n");
                flush();
            } else {
                root.active = false;
                root.busy = false;
                retry.restart();
            }
        }
    }

    Socket {
        id: ctl
        path: root.sockPath
        property string queued: ""
        function flushQueued() {
            if (queued.length === 0)
                return;
            write(queued);
            flush();
            queued = "";
        }
        onConnectionStateChanged: if (connected) flushQueued()
    }

    // The daemon may be down when the shell loads, or restart under it; retry
    // quietly so an authentication prompt still lands once it returns.
    Timer {
        id: retry
        interval: 2000
        onTriggered: if (!sub.connected) sub.connected = true
    }
}
