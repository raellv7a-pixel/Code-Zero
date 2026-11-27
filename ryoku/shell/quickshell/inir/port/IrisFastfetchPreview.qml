pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import Quickshell.Io
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core

Column {
    id: root
    property var spec: null
    readonly property var settings: IrisFastfetchSettings
    readonly property var logo: settings.logo
    readonly property bool asciiLogo: logo.kind === "ascii"
    readonly property bool builtinLogo: logo.kind === "builtin"
    property string asciiArt: ""
    property bool reloadImage: false
    readonly property var lines: runs(settings.previewOutput)
    readonly property var asciiLines: runs(asciiArt)
    spacing: PrismTheme.dp(8)

    Connections {
        target: root.settings
        function onEmblemRevisionChanged(): void {
            root.reloadImage = true;
            Qt.callLater(() => root.reloadImage = false);
        }
    }

    // Keep only printable text and supported SGR; process output is never rich text.
    function runs(output: string): var {
        if (!output) return [];
        const text = output.replace(/\n$/, "");
        const controls = /\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b\[([0-?]*)([ -/]*)([@-~])|[\x00-\x08\x0b-\x1f\x7f]/g;
        const colors = ["#1d1d1d", "#cc4444", "#26a269", "#bb8e00", "#3574d4", "#9141ac", "#16868d", "#cccccc",
            "#797979", "#ff6666", "#57e389", "#f6d32d", "#62a0ea", "#dc8add", "#5bc8cb", "#ffffff"];
        let bold = false;
        let foreground = null;
        return text.split("\n").map(line => {
            const result = [];
            let offset = 0;
            controls.lastIndex = 0;
            let match;
            while ((match = controls.exec(line)) !== null) {
                if (match.index > offset) result.push({ text: line.slice(offset, match.index), foreground, bold });
                offset = controls.lastIndex;
                if (match[3] !== "m") continue;
                const codes = match[1].split(";").map(Number);
                for (let i = 0; i < codes.length; i++) {
                    const code = codes[i];
                    if (code === 0) { foreground = null; bold = false; }
                    else if (code === 1) bold = true;
                    else if (code === 22) bold = false;
                    else if (code === 39) foreground = null;
                    else if (code >= 30 && code <= 37) foreground = colors[code - 30];
                    else if (code >= 90 && code <= 97) foreground = colors[code - 82];
                    else if (code === 38 || code === 48 || code === 58) {
                        const mode = codes[i + 1];
                        if (mode === 2 && i + 4 < codes.length) {
                            if (code === 38) foreground = Qt.rgba(codes[i + 2] / 255, codes[i + 3] / 255, codes[i + 4] / 255, 1);
                            i += 4;
                        } else if (mode === 5 && i + 2 < codes.length) {
                            const index = codes[i + 2];
                            if (code === 38 && index >= 0 && index < 256) {
                                if (index < 16) foreground = colors[index];
                                else if (index < 232) {
                                    const levels = [0, 95, 135, 175, 215, 255];
                                    const q = index - 16;
                                    foreground = Qt.rgba(levels[Math.floor(q / 36)] / 255,
                                        levels[Math.floor(q / 6) % 6] / 255, levels[q % 6] / 255, 1);
                                } else {
                                    const grey = (8 + (index - 232) * 10) / 255;
                                    foreground = Qt.rgba(grey, grey, grey, 1);
                                }
                            }
                            i += 2;
                        }
                    }
                }
            }
            if (offset < line.length) result.push({ text: line.slice(offset), foreground, bold });
            return result;
        });
    }

    FontMetrics {
        id: metrics
        font.family: PrismTheme.fontMono
        font.pixelSize: PrismTheme.small
    }

    FileView {
        id: asciiFile
        path: root.asciiLogo ? root.settings.expand(root.logo.source) : ""
        printErrors: false
        onPathChanged: root.asciiArt = ""
        onLoaded: root.asciiArt = path ? text().replace(/\r/g, "") : ""
        onFileChanged: reload()
        watchChanges: true
    }

    component TerminalLines: Column {
        id: terminalLines
        required property var lines
        Repeater {
            model: terminalLines.lines
            delegate: Row {
                id: line
                required property var modelData
                height: metrics.height
                Repeater {
                    model: line.modelData
                    delegate: PrismText {
                        required property var modelData
                        mono: true
                        font.pixelSize: metrics.font.pixelSize
                        font.bold: modelData.bold
                        color: modelData.foreground ?? PrismTheme.ink
                        textFormat: Text.PlainText
                        text: modelData.text
                    }
                }
            }
        }
    }

    Rectangle {
        width: root.width
        height: viewport.height + PrismTheme.dp(24)
        visible: root.settings.ready
        radius: PrismTheme.dp(12)
        color: "transparent"
        border.width: 1
        border.color: PrismTheme.line

        Flickable {
            id: viewport
            x: PrismTheme.dp(12)
            y: PrismTheme.dp(12)
            width: parent.width - 2 * x
            height: Math.min(PrismTheme.dp(320), Math.max(PrismTheme.dp(42), specimen.height))
            contentWidth: specimen.width
            contentHeight: specimen.height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            Controls.ScrollBar.horizontal: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }
            Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }

            Row {
                id: specimen
                width: implicitWidth
                height: implicitHeight
                spacing: root.logo.kind === "none" ? 0 : Math.max(0, root.logo.paddingRight ?? 5) * metrics.averageCharacterWidth

                Item {
                    id: emblem
                    visible: root.settings.fileLogo || root.builtinLogo
                    readonly property real leftPad: Math.max(0, root.logo.padding ?? 3) * metrics.averageCharacterWidth
                    readonly property real topPad: Math.max(0, root.logo.paddingTop ?? 5) * metrics.height
                    readonly property real boxWidth: (root.logo.width > 0 ? root.logo.width : 28) * metrics.averageCharacterWidth
                    readonly property real boxHeight: (root.logo.height > 0 ? root.logo.height : 14) * metrics.height
                    width: root.settings.imageLogo ? leftPad + boxWidth
                        : root.asciiLogo ? leftPad + Math.max(asciiSpecimen.width, asciiLabel.visible ? asciiLabel.implicitWidth : 0)
                        : builtinLabel.implicitWidth
                    height: root.settings.imageLogo ? topPad + boxHeight
                        : root.asciiLogo ? topPad + Math.max(asciiSpecimen.height, asciiLabel.visible ? asciiLabel.implicitHeight : 0)
                        : builtinLabel.implicitHeight

                    Image {
                        id: image
                        x: emblem.leftPad
                        y: emblem.topPad
                        width: emblem.boxWidth
                        height: emblem.boxHeight
                        source: root.settings.imageLogo && !root.reloadImage ? root.settings.fileUrl(root.logo.source) : ""
                        cache: false
                        sourceSize.width: 640
                        sourceSize.height: 640
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                    }
                    TerminalLines {
                        id: asciiSpecimen
                        x: emblem.leftPad
                        y: emblem.topPad
                        lines: root.asciiLines
                        visible: root.asciiLogo
                    }
                    PrismText {
                        anchors.centerIn: image
                        visible: root.settings.imageLogo && image.status !== Image.Ready && image.status !== Image.Loading
                        text: Translation.tr("Image unavailable")
                        color: PrismTheme.ink2
                    }
                    PrismText {
                        id: asciiLabel
                        x: emblem.leftPad
                        y: emblem.topPad
                        visible: root.asciiLogo && !root.asciiArt.length
                        text: Translation.tr(root.logo.source ? "ASCII art unavailable" : "No ASCII file selected")
                        color: PrismTheme.ink2
                    }
                    PrismText {
                        id: builtinLabel
                        visible: root.builtinLogo
                        text: Translation.tr("Built-in logo")
                        color: PrismTheme.ink2
                    }
                }

                TerminalLines {
                    lines: root.lines
                }
            }
        }
    }

    PrismText {
        width: root.width
        visible: text.length > 0
        text: root.settings.previewError || (root.settings.compositionLocked
            ? Translation.tr("The terminal preview shows the style’s full composition.") : "")
        textFormat: Text.PlainText
        color: PrismTheme.ink2
        wrapMode: Text.Wrap
    }

    PrismPill {
        visible: root.settings.imageLogo && image.status === Image.Ready
        text: Translation.tr("Auto-fit emblem")
        glyph: "fit_screen"
        tone: "quiet"
        enabled_: !root.settings.blocked
        onClicked: root.settings.autoFit(image.sourceSize.width / image.sourceSize.height, metrics.averageCharacterWidth / metrics.height)
    }
}
