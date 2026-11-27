pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Ryoku.Ui.Singletons

Singleton {
    id: root

    property var _pins: null
    readonly property bool ready: _pins !== null
    readonly property var pins: _pins ?? []

    function normalize(values: var): var {
        const next = [];
        const seen = new Set();
        for (const value of values) {
            const id = String(value ?? "").trim().replace(/\.desktop$/i, "");
            if (id && !seen.has(id.toLowerCase())) {
                seen.add(id.toLowerCase());
                next.push(id);
            }
        }
        return next;
    }

    function setPins(values: var): void {
        if (!root.ready)
            return;
        const next = root.normalize(values);
        writer.pending += "call settings.patch " + JSON.stringify({
            path: "dock", value: { pinned: next, pinnedConfigured: true }
        }) + "\n";
        if (writer.connected)
            writer.send();
        else
            writer.connected = true;
    }

    Socket {
        id: subscriber
        path: Wm.sockPath
        Component.onCompleted: connected = true
        parser: SplitParser {
            onRead: line => {
                try {
                    const dock = JSON.parse(line)?.dock;
                    const saved = Array.isArray(dock?.pinned) ? root.normalize(dock.pinned) : [];
                    const next = saved.length || dock?.pinnedConfigured === true ? saved
                        : ["kitty", "chromium", "nautilus"].filter(id => DesktopEntries.heuristicLookup(id));
                    if (root._pins === null || JSON.stringify(root._pins) !== JSON.stringify(next))
                        root._pins = next;
                } catch (error) {
                    console.warn("Style-X dock: invalid settings frame:", error);
                }
            }
        }
        onConnectionStateChanged: {
            if (connected) {
                write("subscribe settings\n");
                flush();
            } else {
                root._pins = null;
                reconnect.restart();
            }
        }
    }

    Timer {
        id: reconnect
        interval: 2000
        onTriggered: subscriber.connected = true
    }

    Socket {
        id: writer
        path: Wm.sockPath
        property string pending: ""
        function send(): void {
            if (!pending)
                return;
            write(pending);
            flush();
            pending = "";
        }
        onConnectionStateChanged: {
            if (connected)
                send();
            else
                pending = "";
        }
        parser: SplitParser {
            onRead: line => {
                try {
                    const reply = JSON.parse(line);
                    if (reply.error)
                        console.warn("Style-X dock: could not save pins:", reply.error);
                } catch (error) {
                    console.warn("Style-X dock: invalid settings reply:", error);
                }
            }
        }
    }
}
