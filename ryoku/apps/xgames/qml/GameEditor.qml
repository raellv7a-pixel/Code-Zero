// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic
import Ryoku.Ui as Ryoku
import QtQuick.Layouts

UiDialog {
    id: editor

    required property var api
    property var game: null
    signal saved(int id)
    readonly property bool chooserOpen: filePicker.showing || folderPicker.showing

    readonly property bool steam: game !== null && game.source === "steam"
    property string section: "general"
    property string problem: ""
    property bool saving: false
    property int revision: 0
    property string method: "native"
    property string platform: "linux"
    property string runner: ""
    property var prefixId: null
    property string originalArgsText: ""
    property string originalEnvText: ""
    property string browseTarget: ""
    property string diagnostics: ""
    property string logProblem: ""
    property bool readingLog: false

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(parent ? parent.width - Appearance.dp(24) : Appearance.dp(680), Appearance.dp(740))
    height: Math.min(parent ? parent.height - Appearance.dp(24) : Appearance.dp(660), Appearance.dp(720))
    padding: Appearance.dp(16)
    spacing: Appearance.dp(12)
    modal: true
    closePolicy: saving ? Popup.NoAutoClose : Popup.CloseOnEscape
    title: game === null ? L.t("Add a game", "Adicionar um jogo") : L.t("Edit game", "Editar jogo")
    palette.window: Appearance.paper
    palette.windowText: Appearance.ink
    palette.base: Appearance.low
    palette.text: Appearance.ink
    palette.button: Appearance.panel
    palette.buttonText: Appearance.ink
    palette.highlight: Appearance.primary
    palette.highlightedText: Appearance.primaryInk

    header: Label {
        text: editor.title
        color: Appearance.ink
        font.family: Appearance.fontDisplay
        font.pixelSize: Appearance.sp(22)
        font.weight: Font.DemiBold
        topPadding: Appearance.dp(15)
        leftPadding: Appearance.dp(16)
        rightPadding: Appearance.dp(16)
        Accessible.role: Accessible.Heading
    }

    function absolute(path) {
        return path.startsWith("/") && !/[\u0000\r\n]/.test(path);
    }

    function localPath(url) {
        const value = url.toString();
        if (!value.startsWith("file:///"))
            return "";
        try {
            return decodeURIComponent(value.slice(7));
        } catch (_) {
            return "";
        }
    }

    function fieldFor(key) {
        switch (key) {
        case "executable": return executableField;
        case "workdir": return workdirField;
        case "installDir": return installDirField;
        case "cover": return coverField;
        case "banner": return bannerField;
        case "preScript": return preField;
        case "postScript": return postField;
        default: return null;
        }
    }

    function browse(key, folder, caption) {
        browseTarget = key;
        if (folder) {
            folderPicker.title = caption;
            folderPicker.open();
        } else {
            filePicker.title = caption;
            filePicker.nameFilters = key === "cover" || key === "banner"
                ? [L.t("Images (*.png *.jpg *.jpeg *.webp)", "Imagens (*.png *.jpg *.jpeg *.webp)"), L.t("All files (*)", "Todos os arquivos (*)")]
                : [L.t("All files (*)", "Todos os arquivos (*)")];
            filePicker.open();
        }
    }

    function picked(url) {
        const target = fieldFor(browseTarget);
        const path = localPath(url);
        if (target && path !== "")
            target.text = path;
    }

    function indexOfChoice(choices, value) {
        return choices.findIndex(choice => choice.value === value);
    }

    function resetDraft() {
        const data = game ?? {};
        ++revision;
        section = "general";
        problem = "";
        diagnostics = "";
        logProblem = "";
        readingLog = false;
        saving = false;
        nameField.text = data.name ?? "";
        executableField.text = data.executable ?? "";
        workdirField.text = data.workdir ?? "";
        installDirField.text = data.installDir ?? "";
        coverField.text = data.cover ?? "";
        bannerField.text = data.banner ?? "";
        installedSwitch.checked = data.installed ?? true;
        favoriteSwitch.checked = data.favorite ?? false;
        method = data.method ?? "native";
        platform = data.platform ?? "linux";
        runner = data.runner ?? "";
        prefixId = data.prefixId ?? null;
        argsField.text = (data.args ?? []).join("\n");
        originalArgsText = argsField.text;
        const env = data.env ?? {};
        envField.text = Object.keys(env).sort().map(key => key + "=" + env[key]).join("\n");
        originalEnvText = envField.text;
        preField.text = data.preScript ?? "";
        postField.text = data.postScript ?? "";
        mangohudSwitch.checked = data.mangohud ?? false;
        gamemodeSwitch.checked = data.gamemode ?? false;
        gamescopeSwitch.checked = data.gamescope ?? false;
        scroll.contentItem.contentY = 0;
    }

    function changeSection(next) {
        section = next;
        scroll.contentItem.contentY = 0;
        if (next === "diagnostics" && game !== null)
            loadLog();
    }

    function loadLog() {
        if (readingLog)
            return;
        const request = revision;
        readingLog = true;
        logProblem = "";
        api.call("game.logs", {id: game.id}, (result, error) => {
            if (revision !== request || !visible)
                return;
            readingLog = false;
            if (error) {
                logProblem = L.error(error.message);
                return;
            }
            const last = result[0];
            diagnostics = last?.text || last?.detail || "";
        });
    }

    function invalidate(tab, message) {
        changeSection(tab);
        problem = message;
    }

    function submit() {
        if (saving)
            return;
        problem = "";
        const name = nameField.text.trim();
        if (!steam && !name) {
            invalidate("general", L.t("Enter the game's name.", "Informe o nome do jogo."));
            nameField.forceActiveFocus();
            return;
        }
        const paths = [[coverInput, "general"], [bannerInput, "general"], [preInput, "launch"], [postInput, "launch"]];
        if (!steam)
            paths.push([executableInput, "general"], [workdirInput, "general"], [installDirInput, "general"]);
        if (!steam && !executableField.text) {
            invalidate("general", L.t("Choose a game executable.", "Escolha o executável do jogo."));
            executableField.forceActiveFocus();
            return;
        }
        for (const [input, tab] of paths) {
            const field = input.field;
            if (field.text && !absolute(field.text)) {
                invalidate(tab, L.t("%1 must be an absolute path.", "%1 deve ser um caminho absoluto.").arg(input.caption));
                field.forceActiveFocus();
                return;
            }
        }
        const record = {
            cover: coverField.text, banner: bannerField.text, favorite: favoriteSwitch.checked,
            preScript: preField.text, postScript: postField.text
        };
        if (game !== null)
            record.id = game.id;
        if (!steam) {
            if (envField.text !== originalEnvText) {
                const env = Object.create(null);
                for (const line of envField.text.split("\n")) {
                    if (!line.length)
                        continue;
                    const split = line.indexOf("=");
                    const key = line.slice(0, split);
                    if (split < 1 || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(key) || /\u0000/.test(line)) {
                        invalidate("launch", L.t("Use NAME=value for each environment variable.", "Use NOME=valor para cada variável de ambiente."));
                        envField.forceActiveFocus();
                        return;
                    }
                    if (Object.prototype.hasOwnProperty.call(env, key)) {
                        invalidate("launch", L.t("Environment variable %1 appears more than once.", "A variável de ambiente %1 aparece mais de uma vez.").arg(key));
                        envField.forceActiveFocus();
                        return;
                    }
                    env[key] = line.slice(split + 1);
                }
                record.env = env;
            }
            if (/\u0000/.test(argsField.text)) {
                invalidate("launch", L.t("Launch arguments cannot contain a NUL character.", "Os argumentos de inicialização não podem conter um caractere NUL."));
                return;
            }
            if (argsField.text !== originalArgsText)
                record.args = argsField.text ? argsField.text.split("\n") : [];
            Object.assign(record, {
                name, source: "manual", executable: executableField.text, workdir: workdirField.text,
                installDir: installDirField.text, installed: installedSwitch.checked, method, platform,
                runner: method === "wine" || method === "umu" ? runner : "",
                prefixId: method === "wine" || method === "umu" ? prefixId : null,
                mangohud: mangohudSwitch.checked, gamemode: gamemodeSwitch.checked, gamescope: gamescopeSwitch.checked
            });
        }
        saving = true;
        api.call("game.save", {game: record}, (result, error) => {
            saving = false;
            if (error) {
                problem = L.error(error.message);
                return;
            }
            const id = result.id;
            api.refresh();
            editor.close();
            editor.saved(id);
        });
    }

    onAboutToShow: resetDraft()
    onOpened: nameField.forceActiveFocus()

    Ryoku.FileDialogHost { id: filePicker; onAccepted: editor.picked(selectedFile) }
    Ryoku.FileDialogHost { id: folderPicker; folders: true; onAccepted: editor.picked(selectedFolder) }

    component Caption: Label {
        Layout.fillWidth: true
        color: Appearance.ink
        font.family: Appearance.fontUi
        font.pixelSize: Appearance.sp(13)
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
    }

    component Hint: Caption {
        color: Appearance.muted
        font.pixelSize: Appearance.sp(12)
    }

    component SectionHeading: Hint {
        font.weight: Font.DemiBold
        font.letterSpacing: Appearance.dp(1)
        font.capitalization: Font.AllUppercase
        Accessible.role: Accessible.Heading
    }

    component FormGroup: Pane {
        Layout.fillWidth: true
        padding: Appearance.dp(14)
        contentHeight: contentItem.implicitHeight
        background: UiSurface { level: "card" }
    }

    component QuietAction: UiButton {
        quiet: true
        pill: true
    }

    component PathInput: ColumnLayout {
        id: row
        required property string caption
        required property string key
        property bool folder: false
        property alias field: input
        Layout.fillWidth: true
        spacing: Appearance.dp(4)
        Caption { text: row.caption }
        RowLayout {
            Layout.fillWidth: true
            spacing: Appearance.dp(8)
            UiField {
                id: input
                Layout.fillWidth: true
                placeholderText: row.enabled ? L.t("Absolute path", "Caminho absoluto") : ""
                Accessible.name: row.caption
                selectByMouse: true
            }
            QuietAction {
                text: L.t("Browse…", "Procurar…")
                Accessible.name: L.t("Browse for %1", "Procurar: %1").arg(row.caption)
                onClicked: editor.browse(row.key, row.folder, row.caption)
            }
        }
    }

    component Choice: UiChoice {}

    component Toggle: UiCheck {}

    component MultiInput: TextArea {
        Layout.fillWidth: true
        implicitHeight: Appearance.dp(100)
        Layout.minimumHeight: implicitHeight
        Layout.preferredHeight: Math.max(implicitHeight, contentHeight + topPadding + bottomPadding)
        font.family: Appearance.fontMono
        font.pixelSize: Appearance.sp(12)
        color: Appearance.ink
        selectByMouse: true
        textFormat: TextEdit.PlainText
        wrapMode: TextEdit.WrapAnywhere
        background: UiSurface {
            level: "raised"
            radius: Appearance.radiusControl
            outlined: true
            focusRing: parent.activeFocus
            flat: true
        }
    }

    contentItem: ColumnLayout {
        spacing: Appearance.dp(10)

        Pane {
            Layout.fillWidth: true
            padding: Appearance.dp(4)
            contentHeight: tabs.implicitHeight
            background: UiSurface { level: "bar"; radius: Appearance.radiusTile }
            contentItem: Flow {
                id: tabs
                spacing: Appearance.dp(4)
                Accessible.role: Accessible.PageTabList
                Repeater {
                    model: [
                        {key: "general", label: L.t("General", "Geral")},
                        {key: "compatibility", label: L.t("Compatibility", "Compatibilidade")},
                        {key: "launch", label: L.t("Launch", "Inicialização")},
                        {key: "performance", label: L.t("Performance", "Desempenho")},
                        {key: "diagnostics", label: L.t("Diagnostics", "Diagnóstico")}
                    ]
                    QuietAction {
                        required property var modelData
                        text: modelData.label
                        selected: editor.section === modelData.key
                        Accessible.role: Accessible.PageTab
                        Accessible.selectable: true
                        Accessible.selected: selected
                        onClicked: editor.changeSection(modelData.key)
                    }
                }
            }
        }

        ScrollView {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            clip: true

            ColumnLayout {
                width: scroll.availableWidth
                spacing: Appearance.dp(12)
                enabled: !editor.saving

                FormGroup {
                    visible: editor.section === "general"
                    contentItem: ColumnLayout {
                        spacing: Appearance.dp(8)
                        SectionHeading { text: L.t("Game details", "Dados do jogo") }
                        Hint {
                            visible: editor.steam
                            text: L.t("Steam manages the title, installation and launch options. You can change local artwork and favorite status here.", "A Steam gerencia o título, a instalação e as opções de inicialização. Aqui você pode alterar as imagens locais e marcar o jogo como favorito.")
                        }
                        Caption { text: L.t("Name", "Nome") }
                        UiField {
                            id: nameField
                            Layout.fillWidth: true
                            readOnly: editor.steam
                            Accessible.name: L.t("Game name", "Nome do jogo")
                            selectByMouse: true
                        }
                        Toggle { id: favoriteSwitch; text: L.t("Favorite", "Favorito") }
                    }
                }
                FormGroup {
                    visible: editor.section === "general"
                    contentItem: ColumnLayout {
                        spacing: Appearance.dp(8)
                        SectionHeading { text: L.t("Installation", "Instalação") }
                        PathInput {
                            id: executableInput
                            visible: !editor.steam
                            caption: L.t("Executable", "Executável")
                            key: "executable"
                        }
                        PathInput {
                            id: workdirInput
                            visible: !editor.steam
                            caption: L.t("Working directory", "Diretório de trabalho")
                            key: "workdir"
                            folder: true
                        }
                        PathInput {
                            id: installDirInput
                            enabled: !editor.steam
                            visible: !editor.steam || editor.installDirField.text !== ""
                            caption: L.t("Installation directory", "Diretório de instalação")
                            key: "installDir"
                            folder: true
                        }
                        Toggle { id: installedSwitch; text: L.t("Installed", "Instalado"); enabled: !editor.steam }
                    }
                }
                FormGroup {
                    visible: editor.section === "general"
                    contentItem: ColumnLayout {
                        spacing: Appearance.dp(8)
                        SectionHeading { text: L.t("Artwork", "Imagens") }
                        PathInput { id: coverInput; caption: L.t("Cover image", "Imagem de capa"); key: "cover" }
                        PathInput { id: bannerInput; caption: L.t("Banner image", "Imagem do banner"); key: "banner" }
                    }
                }

                FormGroup {
                    visible: editor.section === "compatibility"
                    contentItem: ColumnLayout {
                        spacing: Appearance.dp(8)
                        SectionHeading { text: L.t("Platform and launch method", "Plataforma e método de inicialização") }
                        Caption { text: L.t("Platform", "Plataforma") }
                        Choice {
                            Accessible.name: L.t("Platform", "Plataforma")
                            enabled: !editor.steam
                            model: ["linux", "windows", "unknown"].map(value => ({value, label: L.platform(value)}))
                            currentIndex: editor.indexOfChoice(model, editor.platform)
                            onActivated: editor.platform = currentValue
                        }
                        Caption { text: L.t("Launch method", "Método de inicialização") }
                        Choice {
                            Accessible.name: L.t("Launch method", "Método de inicialização")
                            enabled: !editor.steam
                            model: (editor.steam ? ["steam"] : ["native", "wine", "umu"]).map(value => ({value, label: L.method(value)}))
                            currentIndex: editor.indexOfChoice(model, editor.method)
                            onActivated: index => {
                                const next = model[index].value;
                                if (editor.method !== next) {
                                    editor.runner = "";
                                    editor.method = next;
                                }
                            }
                        }
                    }
                }
                FormGroup {
                    visible: editor.section === "compatibility" && !editor.steam && (editor.method === "wine" || editor.method === "umu")
                    contentItem: ColumnLayout {
                        spacing: Appearance.dp(8)
                        SectionHeading { text: L.t("Wine environment", "Ambiente Wine") }
                        Caption { text: L.t("Runner", "Executor") }
                        Choice {
                            Accessible.name: L.t("Runner", "Executor")
                            model: {
                                const rows = [{value: "", label: L.t("Use the default runner", "Usar o executor padrão")}];
                                for (const item of editor.api.runners ?? []) {
                                    if (item.kind === editor.method)
                                        rows.push({value: item.id, label: item.name ?? item.id});
                                }
                                if (editor.runner && editor.indexOfChoice(rows, editor.runner) < 0)
                                    rows.push({value: editor.runner, label: L.t("Unavailable: %1", "Indisponível: %1").arg(editor.runner)});
                                return rows;
                            }
                            currentIndex: editor.indexOfChoice(model, editor.runner)
                            onActivated: editor.runner = currentValue
                        }
                        Caption { text: L.t("Wine prefix", "Prefixo do Wine") }
                        Choice {
                            Accessible.name: L.t("Wine prefix", "Prefixo do Wine")
                            model: {
                                const rows = [{value: null, label: L.t("No explicit prefix", "Nenhum prefixo explícito")}];
                                for (const item of editor.api.prefixes ?? [])
                                    rows.push({value: item.id, label: item.name});
                                if (editor.prefixId !== null && editor.indexOfChoice(rows, editor.prefixId) < 0)
                                    rows.push({value: editor.prefixId, label: L.t("Unavailable prefix #%1", "Prefixo indisponível nº %1").arg(editor.prefixId)});
                                return rows;
                            }
                            currentIndex: editor.indexOfChoice(model, editor.prefixId)
                            onActivated: index => editor.prefixId = model[index].value
                        }
                    }
                }

                FormGroup {
                    visible: editor.section === "launch" && !editor.steam
                    contentItem: ColumnLayout {
                        spacing: Appearance.dp(8)
                        SectionHeading { text: L.t("Arguments and environment", "Argumentos e ambiente") }
                        Caption { text: L.t("Arguments", "Argumentos") }
                        Hint {
                            text: L.t("Enter one argument per line. Quotes and spaces are passed literally; no shell parses these lines.", "Informe um argumento por linha. Aspas e espaços são passados literalmente; nenhum shell interpreta essas linhas.")
                        }
                        MultiInput { id: argsField; Accessible.name: L.t("Launch arguments", "Argumentos de inicialização") }
                        Caption { text: L.t("Environment variables", "Variáveis de ambiente") }
                        Hint { text: L.t("One NAME=value entry per line.", "Uma entrada NOME=valor por linha.") }
                        MultiInput { id: envField; Accessible.name: L.t("Environment variables", "Variáveis de ambiente") }
                    }
                }
                FormGroup {
                    visible: editor.section === "launch"
                    contentItem: ColumnLayout {
                        spacing: Appearance.dp(8)
                        SectionHeading { text: L.t("Launch scripts", "Scripts de inicialização") }
                        Hint {
                            visible: editor.steam
                            text: L.t("Change launch options for this game in Steam.", "Altere as opções de inicialização deste jogo na Steam.")
                        }
                        PathInput { id: preInput; caption: L.t("Before launch: executable script", "Antes de iniciar: script executável"); key: "preScript" }
                        PathInput { id: postInput; caption: L.t("After exit: executable script", "Após sair: script executável"); key: "postScript" }
                        Hint {
                            text: L.t("Scripts are optional. Choose files you trust and have made executable; do not enter shell commands here.", "Os scripts são opcionais. Escolha arquivos confiáveis e com permissão de execução; não digite comandos de shell aqui.")
                        }
                        Hint {
                            visible: editor.steam
                            text: L.t("The after-exit script runs only if X Games detects the game start and exit in Steam.", "O script de pós-execução só será executado se o X Games detectar o início e o encerramento do jogo na Steam.")
                        }
                    }
                }

                FormGroup {
                    visible: editor.section === "performance"
                    contentItem: ColumnLayout {
                        spacing: Appearance.dp(4)
                        SectionHeading { text: L.t("Performance tools", "Ferramentas de desempenho") }
                        Hint {
                            visible: editor.steam
                            text: L.t("Steam controls performance options for this game.", "A Steam controla as opções de desempenho deste jogo.")
                        }
                        Toggle { id: mangohudSwitch; visible: !editor.steam; text: L.t("Enable MangoHud", "Ativar o MangoHud") }
                        Toggle { id: gamemodeSwitch; visible: !editor.steam; text: L.t("Enable GameMode", "Ativar o GameMode") }
                        Toggle { id: gamescopeSwitch; visible: !editor.steam; text: L.t("Run with Gamescope", "Executar com o Gamescope") }
                    }
                }

                FormGroup {
                    visible: editor.section === "diagnostics"
                    contentItem: ColumnLayout {
                        spacing: Appearance.dp(8)
                        SectionHeading { text: L.t("Last launch log", "Registro da última execução") }
                        QuietAction {
                            visible: editor.game !== null
                            enabled: !editor.readingLog
                            text: L.t("Reload log", "Recarregar registro")
                            onClicked: editor.loadLog()
                        }
                        Hint {
                            visible: editor.readingLog || (!editor.diagnostics && !editor.logProblem)
                            text: editor.readingLog ? L.t("Reading log…", "Lendo registro…")
                                : editor.game === null ? L.t("Save and launch the game before checking its log.", "Salve e inicie o jogo antes de consultar o registro.")
                                : L.t("No launch log yet.", "Ainda não há registro de execução.")
                        }
                        Caption {
                            visible: !!editor.logProblem
                            text: editor.logProblem
                            color: Appearance.error
                        }
                        MultiInput {
                            visible: !!editor.diagnostics && !editor.readingLog
                            readOnly: true
                            implicitHeight: Appearance.dp(200)
                            text: editor.diagnostics
                            Accessible.name: L.t("Last launch log", "Registro da última execução")
                        }
                    }
                }
            }
        }

        Caption {
            visible: !!editor.problem
            text: editor.problem
            color: Appearance.error
        }
    }

    footer: UiSurface {
        level: "bar"
        implicitHeight: buttons.implicitHeight + Appearance.dp(14)
        RowLayout {
            id: buttons
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.rightMargin: Appearance.dp(16)
            spacing: Appearance.dp(8)
            QuietAction {
                text: L.t("Cancel", "Cancelar")
                enabled: !editor.saving
                onClicked: editor.reject()
            }
            UiButton {
                text: editor.saving ? L.t("Saving…", "Salvando…") : L.t("Save game", "Salvar jogo")
                pill: true
                primary: true
                enabled: !editor.saving
                onClicked: editor.submit()
            }
        }
    }

    property alias executableField: executableInput.field
    property alias workdirField: workdirInput.field
    property alias installDirField: installDirInput.field
    property alias coverField: coverInput.field
    property alias bannerField: bannerInput.field
    property alias preField: preInput.field
    property alias postField: postInput.field
}
