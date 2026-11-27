pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Ryoku.Ui.Singletons as Ui
import qs.services

Singleton {
    id: root

    readonly property var page: ({ id: "fastfetch", title: "Fastfetch", icon: "terminal", cluster: 2 })
    readonly property string configPath: (Quickshell.env("XDG_CONFIG_HOME") || (Ui.Paths.home + "/.config")) + "/fastfetch/config.jsonc"
    readonly property string assetDir: (Quickshell.env("XDG_DATA_HOME") || (Ui.Paths.home + "/.local/share")) + "/ryoku/assets/brand"
    readonly property string emblemDir: Ui.Paths.picturesDir + "/ryoemblems"
    readonly property string bakedSuffix: ".1bit.png"
    readonly property string defaultEmblem: portable(assetDir + "/fastfetch-emblem.png")
    readonly property var brandArt: [
        { name: "Default emblem", path: defaultEmblem },
        { name: "Mark", path: portable(assetDir + "/logo-mark.png") }
    ].concat([
        ["Laocoon", "laocoon"], ["David", "david"], ["Aurelius", "aurelius"], ["Hawk", "hawk"],
        ["Katana", "katana"], ["Moon", "moon"], ["Needle", "needle"], ["Mic", "mic"],
        ["Camera", "camera"], ["Rashin", "rashin-hero"]
    ].map(art => ({ name: art[0], path: portable(Ui.Paths.picturesDir + "/ryodecors/" + art[1] + ".png") })))
    readonly property var catalog: [
        ["__header", "Section header"], ["__break", "Spacer"], ["__colors", "Colour swatches"],
        ["cpu", "CPU"], ["gpu", "GPU"], ["memory", "Memory"], ["disk", "Disk"],
        ["kernel", "Kernel"], ["os", "OS"], ["host", "Host"], ["uptime", "Uptime"],
        ["packages", "Packages"], ["shell", "Shell"], ["terminal", "Terminal"], ["wm", "WM"],
        ["de", "Desktop"], ["battery", "Battery"], ["localip", "Local IP"], ["board", "Board"]
    ]

    property var draft: null
    property var committed: null
    property var styles: []
    property var installedArt: []
    property string chosenStyle: ""
    property string confirmation: ""
    property string request: ""
    property string error: ""
    property string storeError: ""
    property string previewError: ""
    property string previewOutput: ""
    property int previewRevision: 0
    property int emblemRevision: 0
    readonly property bool ready: draft !== null
    readonly property bool busy: request.length > 0
    readonly property bool dirty: ready && draft !== committed && JSON.stringify(draft) !== JSON.stringify(committed)
    readonly property var logo: draft?.logo ?? ({})
    readonly property bool imageLogo: logo.kind === "image"
    readonly property bool fileLogo: imageLogo || logo.kind === "ascii"
    readonly property bool importedLogo: fileLogo && expand(logo.source).startsWith(configPath.slice(0, -"config.jsonc".length) + "ryoku-logo.")
    readonly property bool compositionLocked: !!draft?.renderer
    readonly property string selectedStyle: styles.some(style => style.id === chosenStyle) ? chosenStyle : (styles[0]?.id ?? "")
    readonly property bool blocked: !ready || busy

    function portable(path: string): string {
        return Ui.Paths.home && path.startsWith(Ui.Paths.home + "/") ? "~" + path.slice(Ui.Paths.home.length) : path;
    }

    function expand(path: string): string {
        if (!path) return "";
        return path.startsWith("~/") ? Ui.Paths.home + path.slice(1) : path;
    }

    function filePath(url: var): string {
        const text = String(url);
        return text.startsWith("file:///") ? decodeURIComponent(text.slice(7)) : "";
    }

    function fileUrl(path: string): url {
        const absolute = expand(path);
        return absolute.startsWith("/") ? "file://" + absolute.split("/").map(encodeURIComponent).join("/") : "";
    }

    function refresh(): void {
        if (!stylesReader.running) stylesReader.running = true;
        if (!emblemReader.running) emblemReader.running = true;
        // Returning to the page must never replace an unsaved composition.
        if (!dirty) loadCurrent();
    }

    function fastfetch(args: var): var {
        return ["ryoku-hub", "fastfetch"].concat(args);
    }

    function run(action: string, command: var, context: var): void {
        if (busy) return;
        confirmation = "";
        error = "";
        request = action;
        worker.context = context;
        worker.exec(command);
    }

    function stage(next: var): void {
        confirmation = "";
        error = "";
        draft = next;
        previewRevision++;
        previewDelay.restart();
    }

    function setLogo(fields: var): void {
        if (!blocked) stage(Object.assign({}, draft, { logo: Object.assign({}, logo, fields) }));
    }

    function pickArt(path: string): void {
        setLogo({ kind: "image", source: path, dither: false });
    }

    function setLogoKind(kind: string): void {
        if (kind === logo.kind) return;
        setLogo({ kind, source: kind === "image" ? defaultEmblem : "", dither: false });
    }

    function importLogo(path: string, kind: string): void {
        if (blocked || !path) return;
        run("import", fastfetch(["import-logo", path]), kind);
    }

    function setDither(value: bool): void {
        if (blocked || !imageLogo || !logo.source || value === logo.dither) return;
        run("dither", fastfetch(["dither-logo", value ? "on" : "off", logo.source]), value);
    }

    function autoFit(aspect: real, cellRatio: real): void {
        if (!imageLogo || aspect <= 0 || cellRatio <= 0) return;
        const width = logo.width > 0 ? logo.width : 28;
        setLogo({ width, height: Math.min(60, Math.max(1, Math.round(width * cellRatio / aspect))) });
    }

    function editModule(index: int, field: string, value: var): void {
        if (blocked || compositionLocked || !draft.rows[index]) return;
        const modules = draft.rows.slice();
        const edit = Object.assign({}, modules[index]);
        if (edit[field] === value) return;
        edit[field] = value;
        if (field === "text") {
            if (edit.kind === "tagline") edit.textEdited = true;
            // Wallpaper preview recolours Raw in place when present. Edited text
            // must render from the new text, not the original formatted string.
            delete edit.raw;
        } else if (field === "key" && !value && edit.raw && typeof edit.raw === "object") {
            edit.raw = Object.assign({}, edit.raw);
            delete edit.raw.key;
        }
        modules[index] = edit;
        stage(Object.assign({}, draft, { rows: modules }));
    }

    function moveModule(index: int, delta: int): void {
        if (blocked || compositionLocked || !draft.rows[index] || !draft.rows[index + delta]) return;
        const modules = draft.rows.slice();
        [modules[index], modules[index + delta]] = [modules[index + delta], modules[index]];
        stage(Object.assign({}, draft, { rows: modules }));
    }

    function removeModule(index: int): void {
        if (blocked || compositionLocked || !draft.rows[index]) return;
        const modules = draft.rows.slice();
        modules.splice(index, 1);
        stage(Object.assign({}, draft, { rows: modules }));
    }

    function addModule(key: string): void {
        if (blocked || compositionLocked) return;
        const option = catalog.find(entry => entry[0] === key);
        if (!option) return;
        let module = { kind: "module", enabled: true, module: key, key: option[1].toUpperCase(), label: option[1] };
        if (key === "__header") module = { kind: "header", enabled: true, text: "SECTION", label: option[1] };
        else if (key === "__break") module = { kind: "break", enabled: true, label: option[1] };
        else if (key === "__colors") module = { kind: "colors", enabled: true, label: option[1], raw: { type: "colors", symbol: "circle" } };
        stage(Object.assign({}, draft, { rows: draft.rows.concat([module]) }));
    }

    function accentHex(): string {
        return "#" + (draft?.accent || "226;52;42").split(";").map(part => Number(part).toString(16).padStart(2, "0")).join("");
    }

    function setAccent(value: string): void {
        if (blocked || draft.palette === "wallpaper") return;
        const digits = value.trim().replace(/^#/, "");
        if (!/^[\da-f]{6}$/i.test(digits)) {
            error = Translation.tr("Enter a six-digit colour such as #e2342a.");
            return;
        }
        stage(Object.assign({}, draft, { accent: digits.match(/../g).map(part => parseInt(part, 16)).join(";") }));
    }

    function save(): void {
        if (blocked || !dirty) return;
        run("save", fastfetch(["save", JSON.stringify(draft)]), draft);
    }

    function revert(): void {
        if (!blocked && dirty) stage(committed);
    }

    function confirm(action: string): bool {
        if (confirmation === action) return true;
        confirmation = action;
        return false;
    }

    function removeEmblem(id: string, path: string): void {
        if (blocked || dirty || !installedArt.some(art => art.id === id && art.path === path) || !confirm("emblem:" + id)) return;
        const current = expand(logo.source);
        const target = expand(path);
        const remove = ["ryostore", "remove", "fastfetch-emblems", id];
        if (current !== target && current !== target + bakedSuffix) {
            run("remove-emblem", remove, null);
            return;
        }
        // Repoint the saved config before removing its backing file.
        const next = Object.assign({}, draft, { logo: Object.assign({}, logo, { kind: "image", source: defaultEmblem, dither: false }) });
        run("repoint", fastfetch(["save", JSON.stringify(next)]), { next, remove });
    }

    function loadCurrent(): void {
        if (!busy) run("get", fastfetch(["get"]), null);
    }

    function preview(): void {
        if (!ready || previewWorker.running) return;
        previewWorker.revision = previewRevision;
        previewWorker.exec(fastfetch(["preview", JSON.stringify(draft)]));
    }

    function finished(action: string, data: string, context: var): void {
        switch (action) {
        case "get": {
            try {
                const next = JSON.parse(data);
                if (!next?.logo || (next.rows !== null && !Array.isArray(next.rows))) throw new Error("Invalid Fastfetch model");
                next.rows = next.rows ?? [];
                committed = next;
                stage(next);
            } catch (_) {
                error = Translation.tr("Could not read the Fastfetch configuration.");
            }
            break;
        }
        case "save":
            committed = context;
            break;
        case "import":
        case "dither":
            if (!data) {
                error = Translation.tr("The Fastfetch backend did not return an emblem path.");
                break;
            }
            if (action === "import") setLogo({ source: data, kind: context, dither: false });
            else setLogo({ source: data, dither: context });
            emblemRevision++;
            break;
        case "repoint":
            committed = context.next;
            stage(context.next);
            Qt.callLater(() => root.run("remove-emblem", context.remove, null));
            break;
        case "reset":
        case "remove-import":
            Qt.callLater(root.loadCurrent);
            break;
        case "apply-style":
            Qt.callLater(root.refresh);
            break;
        case "remove-style":
            stylesReader.running = true;
            break;
        case "remove-emblem":
            emblemReader.running = true;
            break;
        }
    }

    function row(group: string, key: string, label: string, kind: string, options: var): var {
        const spec = { section: root.page.id, group, path: "ryoku.fastfetch." + key, label, kind, locked: () => root.blocked };
        for (const name of Object.keys(options)) Object.defineProperty(spec, name, Object.getOwnPropertyDescriptor(options, name));
        return spec;
    }

    function logoNumber(key: string, label: string, description: string, max: int, unit: string, fallback: int): var {
        return row("Emblem", "logo." + key, label, "range", { description, min: 0, max, step: 1, unit, fallback,
            showIf: () => root.fileLogo, state: () => root.logo[key] ?? fallback,
            set: value => root.setLogo({ [key]: value }) });
    }

    readonly property var rows: [
        row("Preview", "preview", "Live readout", "list", {
            glyph: "terminal", fullWidth: true, view: Qt.resolvedUrl("IrisFastfetchPreview.qml"),
            description: "Preview your draft without saving the configuration.", keywords: ["terminal", "logo", "auto fit"] }),
        row("Preview", "save", "Fastfetch configuration", "action", {
            button: "Save", buttonGlyph: "save", locked: () => root.blocked || !root.dirty, run: () => root.save(),
            note: () => root.error || Translation.tr(root.busy ? "Working…" : !root.ready ? "Configuration not loaded" : root.dirty ? "Unsaved changes" : "Saved · config.jsonc") }),
        row("Preview", "revert", "Discard unsaved changes", "action", {
            button: "Revert", locked: () => root.blocked || !root.dirty, run: () => root.revert() }),
        row("Preview", "terminal", "Preview in terminal", "action", {
            button: "Open terminal", description: "Shows the saved config, including the terminal’s actual logo and any style renderer.",
            locked: () => false, run: () => Ui.Spawn.runApp(["kitty", "-e", "sh", "-c", "ryoku-fastfetch; read -r _"], { label: "kitty" }) }),
        row("Emblem", "logo.kind", "Emblem kind", "choice", {
            description: "Art beside the readout.", choices: [["image", "Image"], ["ascii", "ASCII"], ["builtin", "Built-in"], ["none", "None"]]
                .map(option => ({ value: option[0], label: option[1] })),
            state: () => root.logo.kind ?? "none", set: value => root.setLogoKind(value) }),
        row("Emblem", "logo.art", "Emblem catalog and files", "list", {
            glyph: "image", fullWidth: true, view: Qt.resolvedUrl("IrisFastfetchEmblems.qml"), showIf: () => root.fileLogo,
            description: "Choose a ready emblem or import your own. Importing and dithering can create files before you save.",
            note: () => root.error, keywords: ["image", "ASCII", "SVG", "import", "gallery", "logo"] }),
        row("Emblem", "logo.source", "Emblem file", "action", {
            button: "Open file", showIf: () => root.fileLogo && !!root.logo.source, note: () => root.logo.source,
            run: () => Ui.Spawn.runApp(["xdg-open", root.expand(root.logo.source)], { label: "Fastfetch emblem" }) }),
        row("Emblem", "logo.remove", "Remove imported emblem", "action", {
            description: "Delete the imported files and fall back to the shipped emblem or built-in logo.",
            showIf: () => root.importedLogo, locked: () => root.blocked || root.dirty,
            get button() { return root.confirmation === "remove-import" ? "Confirm removal" : "Remove"; },
            run: () => { if (root.confirm("remove-import")) root.run("remove-import", root.fastfetch(["remove-logo"]), null); } }),
        logoNumber("width", "Width", "Character columns spanned by the emblem.", 80, " col", 28),
        logoNumber("height", "Height", "Text lines spanned by the emblem.", 60, " lines", 14),
        logoNumber("padding", "Left padding", "Blank columns between the terminal edge and the emblem.", 20, " col", 3),
        logoNumber("paddingRight", "Right padding", "Blank columns between the emblem and the readout.", 20, " col", 5),
        logoNumber("paddingTop", "Top padding", "Blank lines above the emblem.", 20, " lines", 5),
        row("Emblem", "logo.dither", "Dither", "switch", {
            description: "Bake the emblem to a one-bit stipple. Turn off to use the original file.",
            showIf: () => root.imageLogo && !!root.logo.source, state: () => root.logo.dither === true,
            set: value => root.setDither(value), note: () => root.error }),
        row("Accent", "palette", "Readout palette", "choice", {
            description: "Use a fixed accent or follow the wallpaper’s Material palette.",
            choices: [{ value: "fixed", label: "Fixed" }, { value: "wallpaper", label: "Follow wallpaper" }],
            state: () => root.draft?.palette ?? "fixed", set: value => root.stage(Object.assign({}, root.draft, { palette: value })) }),
        row("Accent", "accent", "Readout accent", "text", {
            description: "The fixed accent in #RRGGBB format. It stays saved when following the wallpaper.", placeholder: "#e2342a",
            locked: () => root.blocked || root.draft.palette === "wallpaper", state: () => root.accentHex(),
            set: value => root.setAccent(value), note: () => root.error }),
        row("Info rows", "modules", "Readout rows", "list", {
            glyph: "view_list", fullWidth: true, view: Qt.resolvedUrl("IrisFastfetchModules.qml"),
            description: "Add, reorder, rename, disable or remove lines of the readout.",
            keywords: ["modules", "tagline", "section header", "CPU", "GPU", "memory", "spacer"] }),
        row("Styles", "store.browse", "Browse Fastfetch styles", "action", {
            button: "Open Ryostore", locked: () => false,
            run: () => Ui.Spawn.runApp(["ryostore", "open", "fastfetch"], { label: "ryostore" }),
            note: () => root.storeError || (root.styles.length || stylesReader.running ? "" : Translation.tr("No installed styles.")) }),
        row("Styles", "store.style", "Installed style", "choice", {
            showIf: () => root.styles.length > 0, locked: () => root.busy,
            get choices() { return root.styles.map(style => ({ value: style.id, label: style.name })); },
            state: () => root.selectedStyle, set: value => { root.chosenStyle = value; root.confirmation = ""; } }),
        row("Styles", "store.apply", "Apply installed style", "action", {
            showIf: () => root.styles.length > 0, locked: () => root.blocked || root.dirty,
            description: "Replace the saved Fastfetch configuration with the selected style.",
            get button() { return root.confirmation === "apply-style" ? "Confirm apply" : "Apply"; },
            run: () => { if (root.confirm("apply-style")) root.run("apply-style", ["ryostore", "internal", "apply-fastfetch", root.selectedStyle], null); },
            note: () => root.error || (root.dirty ? Translation.tr("Save or revert your changes first.") : "") }),
        row("Styles", "store.remove", "Remove installed style", "action", {
            showIf: () => root.styles.length > 0, locked: () => root.busy,
            description: "Remove the Store copy. The applied configuration stays in place.",
            get button() { return root.confirmation === "remove-style" ? "Confirm removal" : "Remove"; },
            run: () => { if (root.confirm("remove-style")) root.run("remove-style", ["ryostore", "remove", "fastfetch", root.selectedStyle], null); },
            note: () => root.error }),
        row("Configuration", "config.refresh", "Reload Fastfetch configuration", "action", {
            button: "Refresh", locked: () => root.busy || root.dirty, run: () => root.refresh(), note: () => root.error }),
        row("Configuration", "config.edit", "Edit config.jsonc", "action", {
            description: "Open Fastfetch’s config file directly in the terminal editor.", button: "Open editor", locked: () => false,
            run: () => Ui.Spawn.runApp(["kitty", "-e", "nvim", "--", root.configPath], { label: "kitty" }) }),
        row("Configuration", "config.reset", "Reset to default", "action", {
            description: "Replace the saved Fastfetch configuration with the default readout.", locked: () => root.blocked || root.dirty,
            get button() { return root.confirmation === "reset" ? "Confirm reset" : "Reset"; },
            run: () => { if (root.confirm("reset")) root.run("reset", root.fastfetch(["reset"]), null); }, note: () => root.error })
    ]

    Timer {
        id: previewDelay
        interval: 150
        onTriggered: root.preview()
    }

    Process {
        id: worker
        property var context: null
        environment: Ui.Spawn.env
        stdout: StdioCollector { id: report }
        stderr: StdioCollector { id: failure }
        onExited: code => {
            const action = root.request;
            const payload = worker.context;
            root.request = "";
            worker.context = null;
            if (code === 0) root.finished(action, report.text.trim(), payload);
            else root.error = failure.text.trim() || Translation.tr("The Fastfetch operation failed.");
        }
    }

    Process {
        id: previewWorker
        property int revision: -1
        stdout: StdioCollector { id: previewReport }
        stderr: StdioCollector { id: previewFailure }
        onExited: code => {
            if (previewWorker.revision !== root.previewRevision) {
                if (!previewDelay.running) previewDelay.restart();
                return;
            }
            root.previewOutput = code === 0 ? previewReport.text.replace(/\r/g, "") : "";
            root.previewError = code !== 0 ? (previewFailure.text.trim() || Translation.tr("Could not preview Fastfetch."))
                : !root.previewOutput.trim() ? Translation.tr("No readout returned. Check that Fastfetch is installed and the readout contains enabled rows.") : "";
        }
    }

    Process {
        id: stylesReader
        environment: Ui.Spawn.env
        command: ["ryostore", "catalog", "--category", "fastfetch"]
        stdout: StdioCollector { id: stylesReport }
        stderr: StdioCollector { id: stylesFailure }
        onExited: code => {
            root.storeError = "";
            if (code === 0) {
                try {
                    root.styles = JSON.parse(stylesReport.text).items.filter(item => item.installed);
                    return;
                } catch (_) {}
            }
            root.storeError = stylesFailure.text.trim() || Translation.tr("Could not read installed Fastfetch styles.");
        }
    }

    Process {
        id: emblemReader
        command: ["find", root.emblemDir, "-maxdepth", "1", "-type", "f", "-iname", "*.png", "!", "-iname", "*.1bit.png", "-printf", "%f\\n"]
        stdout: StdioCollector { id: emblemsReport }
        onExited: code => {
            root.installedArt = code !== 0 ? [] : emblemsReport.text.split("\n").filter(file => file).sort().map(file => {
                const id = file.replace(/\.png$/i, "");
                return { id, name: id.replace(/-/g, " "), path: root.portable(root.emblemDir + "/" + file) };
            });
        }
    }
}
