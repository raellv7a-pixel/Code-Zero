pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root
    property var pending: []
    property var displayed: ({})

    function update(output: string, path: string): void {
        if (!output || root.displayed[output] === path)
            return;
        const next = Object.assign({}, root.displayed);
        next[output] = path;
        root.displayed = next;
    }

    function currentPath(output: string): string {
        return root.displayed[output || IrisWm.currentOutput] ?? "";
    }

    function drain(): void {
        if (runner.running || !pending.length)
            return;
        runner.exec(pending.shift());
    }

    function request(verb: string, value: string, monitor: string): void {
        const command = ["ryogami", "wallpaper", verb];
        if (value.length)
            command.push(value);
        if (verb === "ui" || verb === "settings")
            command.push("--style", "style-x");
        if (monitor.length)
            command.push("--screen", monitor);
        pending.push(command);
        root.drain();
    }

    Process {
        id: runner
        onExited: Qt.callLater(root.drain)
        stderr: SplitParser {
            onRead: line => console.warn("[Style-X wallpaper]", line)
        }
    }
}
