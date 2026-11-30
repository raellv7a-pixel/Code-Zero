// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs as Native
import QtQuick.Layouts

Item {
    id: page

    required property var api
    required property string route
    signal openGame(int id)
    signal openCollection(int id)

    property string problem: ""
    property var pending: ({})
    property var releases: []
    property bool checkedReleases: false
    property var form: ({})
    property string selectedRunner: ""
    property var confirmation: ({})

    function invoke(method, params, key, refresh, done) {
        if (pending[key])
            return;
        const startedOn = route;
        pending = Object.assign({}, pending, {[key]: true});
        problem = "";
        api.call(method, params, (result, error) => {
            const remaining = Object.assign({}, pending);
            delete remaining[key];
            pending = remaining;
            if (error) {
                if (formDialog.visible && key === "form")
                    formDialog.problem = L.error(error.message);
                else if (confirmDialog.visible && key === "confirm")
                    confirmDialog.problem = L.error(error.message);
                else if (route === startedOn)
                    problem = L.error(error.message);
                else
                    api.showError(error);
                return;
            }
            if (refresh)
                api.refresh();
            if (done)
                done(result);
        });
    }

    function choose(method, params, key) {
        invoke(method, params, key, true);
    }

    function settingsPatch(key, value, callback) {
        invoke("settings.patch", {settings: {[key]: value}}, "settings", true, result => {
            api.settings = result;
            if (callback)
                callback();
        });
    }

    function openFolder(path) {
        invoke("fs.open", {path}, "open:" + path, false);
    }

    function loadReleases() {
        invoke("runners.releases", {}, "releases", false, result => {
            releases = result;
            checkedReleases = true;
        });
    }

    function terminal(state) {
        return state === "complete" || state === "cancelled" || state === "error";
    }

    function downloadLabel(state) {
        switch (state) {
        case "downloading": return L.t("Downloading", "Baixando");
        case "verifying": return L.t("Verifying", "Verificando");
        case "extracting": return L.t("Extracting", "Extraindo");
        case "installing": return L.t("Installing", "Instalando");
        case "complete": return L.t("Complete", "Concluído");
        case "cancelled": return L.t("Cancelled", "Cancelado");
        case "error": return L.t("Failed", "Falhou");
        default: return state;
        }
    }

    function downloading(tag) {
        return (api.jobs ?? []).some(job => job.tag === tag && !terminal(job.state));
    }

    function releaseInstalled(release) {
        if (!api.ready)
            return release.installed === true;
        return (api.runners ?? []).some(item => item.managed && item.name === release.tag);
    }

    function byteSize(value) {
        if (value >= 1048576)
            return (value / 1048576).toFixed(1) + " MiB";
        return (value / 1024).toFixed(0) + " KiB";
    }

    function isAbsolute(path) {
        return path.startsWith("/") && !/[\u0000\r\n]/.test(path);
    }

    function openForm(kind, item) {
        form = {kind, item};
        formDialog.problem = "";
        formName.text = item?.name ?? "";
        formPath.text = "";
        selectedRunner = "";
        formDialog.open();
    }

    function submitForm() {
        formDialog.problem = "";
        const name = formName.text.trim();
        if (!name) {
            formDialog.problem = L.t("Enter a name.", "Informe um nome.");
            formName.forceActiveFocus();
            return;
        }
        if (form.kind === "collection") {
            const params = form.item ? {id: form.item.id, name} : {name};
            invoke("collections.save", params, "form", true, () => formDialog.close());
            return;
        }
        const path = formPath.text;
        if ((path && !isAbsolute(path)) || (form.kind === "link" && !path)) {
            formDialog.problem = L.t("Choose an absolute folder path.", "Escolha um caminho absoluto para a pasta.");
            formPath.forceActiveFocus();
            return;
        }
        const params = {name, runner: selectedRunner};
        if (path)
            params.path = path;
        invoke(form.kind === "link" ? "prefix.save" : "prefix.create", params, "form", true, () => formDialog.close());
    }

    function ask(title, description, action, method, params) {
        confirmation = {title, description, action, method, params};
        confirmDialog.problem = "";
        confirmDialog.open();
    }

    onRouteChanged: {
        problem = "";
        if (scroll?.contentItem)
            scroll.contentItem.contentY = 0;
    }

    component Caption: Label {
        Layout.fillWidth: true
        color: Appearance.ink
        font.family: Appearance.fontUi
        font.pixelSize: Appearance.sp(14)
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
    }

    component Hint: Caption {
        color: Appearance.muted
        font.pixelSize: Appearance.sp(12)
        wrapMode: Text.WrapAnywhere
    }

    component Heading: Caption {
        font.family: Appearance.fontDisplay
        font.weight: Font.DemiBold
        font.pixelSize: Appearance.sp(18)
        Accessible.role: Accessible.Heading
    }

    component EntryTitle: Caption {
        font.weight: Font.DemiBold
    }

    component MicroTitle: Hint {
        font.weight: Font.DemiBold
        font.letterSpacing: Appearance.dp(1)
        font.capitalization: Font.AllUppercase
        Accessible.role: Accessible.Heading
    }

    component Rule: Rectangle {
        Layout.fillWidth: true
        implicitHeight: 1
        color: Appearance.line
        opacity: 0.55
    }

    component Group: Pane {
        Layout.fillWidth: true
        padding: Appearance.dp(16)
        palette.windowText: Appearance.ink
        palette.text: Appearance.ink
        contentHeight: contentItem.implicitHeight
        palette.buttonText: Appearance.ink
        palette.button: Appearance.panel
        palette.base: Appearance.low
        palette.highlight: Appearance.primary
        palette.highlightedText: Appearance.primaryInk
        background: UiSurface { level: "card" }
    }

    component QuietAction: UiButton {
        quiet: true
        pill: true
    }

    component Actions: Flow {
        Layout.fillWidth: true
        spacing: Appearance.dp(6)
    }

    component Choice: UiChoice {}

    component DialogFrame: UiDialog {
        id: frame
        property string problem: ""
        property bool busy: false
        property string action: ""
        property bool destructive: false
        signal submitted()

        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(parent ? parent.width - Appearance.dp(24) : Appearance.dp(520), Appearance.dp(530))
        padding: Appearance.dp(15)
        spacing: Appearance.dp(12)
        modal: true
        closePolicy: busy ? Popup.NoAutoClose : Popup.CloseOnEscape
        palette.text: Appearance.ink
        palette.windowText: Appearance.ink
        palette.buttonText: Appearance.ink
        palette.button: Appearance.panel
        palette.base: Appearance.low
        palette.highlight: Appearance.primary
        palette.highlightedText: Appearance.primaryInk
        header: Heading {
            text: frame.title
            topPadding: Appearance.dp(14)
            leftPadding: Appearance.dp(15)
            rightPadding: Appearance.dp(15)
        }
        footer: UiSurface {
            level: "bar"
            implicitHeight: dialogButtons.implicitHeight + Appearance.dp(14)
            RowLayout {
                id: dialogButtons
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.rightMargin: Appearance.dp(15)
                spacing: Appearance.dp(8)
                QuietAction {
                    text: L.t("Cancel", "Cancelar")
                    enabled: !frame.busy
                    onClicked: frame.reject()
                }
                UiButton {
                    text: frame.action
                    pill: true
                    primary: !frame.destructive
                    destructive: frame.destructive
                    enabled: !frame.busy
                    onClicked: frame.submitted()
                }
            }
        }
    }

    component PreferenceChoice: GridLayout {
        id: pref
        required property string label
        required property string key
        required property var options
        property var fallback
        Layout.fillWidth: true
        columns: width >= Appearance.dp(560) ? 2 : 1
        columnSpacing: Appearance.dp(18)
        rowSpacing: Appearance.dp(5)
        Caption {
            text: pref.label
            Layout.minimumWidth: 0
            Layout.preferredWidth: Appearance.dp(290)
            Layout.maximumWidth: pref.columns === 2 ? Layout.preferredWidth : Infinity
        }
        Choice {
            Layout.preferredWidth: Appearance.dp(250)
            model: pref.options
            Accessible.name: pref.label
            enabled: !page.pending.settings
            currentIndex: {
                const value = page.api.settings?.[pref.key] ?? pref.fallback;
                return pref.options.findIndex(option => option.value === value);
            }
            onActivated: page.settingsPatch(pref.key, currentValue)
        }
    }

    component PreferenceToggle: UiCheck {
        id: toggle
        required property string key
        enabled: !page.pending.settings
        checked: Boolean(page.api.settings?.[key])
        nextCheckState: function() {
            page.settingsPatch(toggle.key, !toggle.checked);
            return toggle.checkState;
        }
    }

    component PreferencePaths: ColumnLayout {
        id: paths
        required property string label
        required property string key
        property bool multiple: false
        property string hint: ""
        property string localError: ""
        readonly property var saved: page.api.settings?.[key] ?? (multiple ? [] : "")
        Layout.fillWidth: true
        spacing: Appearance.dp(5)

        function apply() {
            localError = "";
            const path = chooser.text;
            if (!page.isAbsolute(path)) {
                localError = L.t("Enter an absolute folder path.", "Informe um caminho absoluto para a pasta.");
                return;
            }
            if (multiple && (!path || saved.includes(path)))
                return;
            page.settingsPatch(key, multiple ? [...saved, path] : path, () => {
                if (paths.multiple)
                    chooser.text = "";
            });
        }

        EntryTitle { text: paths.label }
        Hint { visible: !!paths.hint; text: paths.hint }
        Repeater {
            model: paths.multiple ? paths.saved : []
            RowLayout {
                id: pathRow
                required property string modelData
                Layout.fillWidth: true
                Hint { text: pathRow.modelData }
                QuietAction {
                    enabled: !page.pending.settings
                    text: L.t("Remove", "Remover")
                    Accessible.name: L.t("Remove folder %1", "Remover a pasta %1").arg(pathRow.modelData)
                    onClicked: page.settingsPatch(paths.key, paths.saved.filter(path => path !== pathRow.modelData))
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            UiField {
                id: chooser
                Layout.fillWidth: true
                text: paths.multiple ? "" : paths.saved
                selectByMouse: true
                Accessible.name: paths.label
                placeholderText: L.t("Absolute folder path", "Caminho absoluto da pasta")
                onAccepted: if (!page.pending.settings) paths.apply()
            }
            QuietAction {
                text: L.t("Browse…", "Procurar…")
                Accessible.name: L.t("Browse for %1", "Procurar: %1").arg(paths.label)
                enabled: !page.pending.settings
                onClicked: directoryPicker.open()
            }
            UiButton {
                text: paths.multiple ? L.t("Add", "Adicionar") : L.t("Apply", "Aplicar")
                pill: true
                enabled: !page.pending.settings && (paths.multiple ? !!chooser.text : chooser.text !== paths.saved)
                onClicked: paths.apply()
            }
        }
        Hint { color: Appearance.error; visible: !!paths.localError; text: paths.localError }
        Native.FolderDialog {
            id: directoryPicker
            title: paths.label
            onAccepted: {
                const path = page.localPath(selectedFolder);
                if (path)
                    chooser.text = path;
            }
        }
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

    ColumnLayout {
        anchors.fill: parent
        spacing: Appearance.dp(12)

        Caption { visible: !!page.problem; text: page.problem; color: Appearance.error }

        ScrollView {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth
            contentHeight: routeContent.height
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            clip: true
            Loader {
                id: routeContent
                width: Math.min(scroll.availableWidth, Appearance.dp(1060))
                height: item ? item.implicitHeight : 0
                sourceComponent: {
                    switch (page.route) {
                    case "downloads": return downloadsView;
                    case "runners": return runnersView;
                    case "prefixes": return prefixesView;
                    case "collections": return collectionsView;
                    case "settings": return settingsView;
                    default: return null;
                    }
                }
            }
        }
    }

    Component {
        id: downloadsView
        ColumnLayout {
            spacing: Appearance.dp(14)
            Group {
                contentItem: ColumnLayout {
                    spacing: Appearance.dp(10)
                    Heading { text: L.t("Download queue", "Fila de downloads") }
                    Hint {
                        text: page.api.jobs?.length
                            ? L.t("Track compatibility runner downloads and installations.", "Acompanhe os downloads e as instalações de executores de compatibilidade.")
                            : L.t("No downloads yet. Choose a release on the Runners page to start one.", "Ainda não há downloads. Escolha uma versão na página Executores para iniciar um.")
                    }
                    Repeater {
                        model: page.api.jobs ?? []
                        delegate: ColumnLayout {
                            id: jobRow
                            required property int index
                            required property var modelData
                            readonly property string jobState: modelData.state
                            Layout.fillWidth: true
                            spacing: Appearance.dp(6)

                            Rule { visible: jobRow.index > 0 }
                            EntryTitle { text: jobRow.modelData.tag }
                            Hint {
                                text: page.downloadLabel(jobRow.jobState)
                                font.weight: Font.DemiBold
                                color: jobRow.jobState === "error" ? Appearance.error
                                    : jobRow.jobState === "complete" ? Appearance.textOn(Appearance.low, Appearance.success)
                                    : page.terminal(jobRow.jobState) ? Appearance.muted : Appearance.textOn(Appearance.low, Appearance.primary)
                            }
                            ProgressBar {
                                Layout.fillWidth: true
                                visible: !page.terminal(jobRow.jobState)
                                    && (jobRow.modelData.total > 0 || !Appearance.reduceMotion)
                                from: 0
                                to: Math.max(1, jobRow.modelData.total || 0)
                                value: jobRow.modelData.done || 0
                                indeterminate: !Appearance.reduceMotion && (jobRow.jobState !== "downloading" || !(jobRow.modelData.total > 0))
                                Accessible.name: L.t("Download progress for %1", "Progresso do download de %1").arg(jobRow.modelData.tag)
                            }
                            Hint {
                                visible: jobRow.jobState === "downloading" && jobRow.modelData.done > 0
                                text: jobRow.modelData.total > 0
                                    ? L.t("%1 of %2", "%1 de %2").arg(page.byteSize(jobRow.modelData.done)).arg(page.byteSize(jobRow.modelData.total))
                                    : page.byteSize(jobRow.modelData.done)
                            }
                            Hint {
                                visible: !!jobRow.modelData.detail
                                text: jobRow.modelData.detail ? L.error(jobRow.modelData.detail) : ""
                                color: jobRow.jobState === "error" ? Appearance.error : Appearance.muted
                            }
                            QuietAction {
                                visible: !page.terminal(jobRow.jobState)
                                enabled: !page.pending["cancel:" + jobRow.modelData.id]
                                text: L.t("Cancel download", "Cancelar download")
                                onClicked: page.choose("runners.cancel", {id: jobRow.modelData.id}, "cancel:" + jobRow.modelData.id)
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: runnersView
        ColumnLayout {
            spacing: Appearance.dp(14)
            Group {
                contentItem: ColumnLayout {
                    spacing: Appearance.dp(10)
                    Heading { text: L.t("Installed runners", "Executores instalados") }
                    Hint {
                        visible: !(page.api.runners?.length)
                        text: L.t("No runners have been found. Check the runner folders in Settings or look for downloadable releases below.", "Nenhum executor encontrado. Confira as pastas de executores em Configurações ou procure versões para baixar abaixo.")
                    }
                    Repeater {
                        model: page.api.runners ?? []
                        delegate: ColumnLayout {
                            id: runnerRow
                            required property int index
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Appearance.dp(5)
                            Rule { visible: runnerRow.index > 0 }
                            EntryTitle { text: runnerRow.modelData.name }
                            Hint {
                                text: [L.method(runnerRow.modelData.kind), runnerRow.modelData.version,
                                       runnerRow.modelData.managed ? L.t("Managed by X Games", "Gerenciado pelo X Games") : L.t("External runner", "Executor externo")].filter(Boolean).join(" · ")
                            }
                            Hint { text: runnerRow.modelData.path ?? runnerRow.modelData.id }
                            Hint {
                                text: runnerRow.modelData.games === 1 ? L.t("Used by 1 game", "Usado por 1 jogo")
                                    : L.t("Used by %1 games", "Usado por %1 jogos").arg(runnerRow.modelData.games ?? 0)
                            }
                            QuietAction {
                                visible: runnerRow.modelData.managed === true
                                enabled: !(runnerRow.modelData.games > 0)
                                text: L.t("Uninstall runner…", "Desinstalar executor…")
                                onClicked: page.ask(L.t("Uninstall runner?", "Desinstalar executor?"),
                                    L.t("Remove the X Games installation of %1 from disk?", "Remover do disco a instalação de %1 feita pelo X Games?").arg(runnerRow.modelData.name),
                                    L.t("Uninstall", "Desinstalar"), "runners.remove", {id: runnerRow.modelData.id})
                            }
                        }
                    }
                }
            }
            Group {
                contentItem: ColumnLayout {
                    spacing: Appearance.dp(10)
                    Heading { text: L.t("Downloadable releases", "Versões para download") }
                    Hint {
                        text: L.t("Look for published compatibility runner releases. Download and installation progress appears under Downloads.", "Consulte as versões publicadas de executores de compatibilidade. Acompanhe o download e a instalação na página Downloads.")
                    }
                    UiButton {
                        pill: true
                        enabled: !page.pending.releases
                        text: page.pending.releases ? L.t("Checking…", "Verificando…")
                            : page.checkedReleases ? L.t("Check again", "Verificar novamente") : L.t("Check for releases", "Buscar versões")
                        onClicked: page.loadReleases()
                    }
                    Hint {
                        visible: page.checkedReleases && !page.releases.length && !page.pending.releases
                        text: L.t("No downloadable releases were found.", "Nenhuma versão para download foi encontrada.")
                    }
                    Repeater {
                        model: page.releases
                        delegate: ColumnLayout {
                            id: releaseRow
                            required property int index
                            required property var modelData
                            readonly property bool installed: page.releaseInstalled(modelData)
                            readonly property bool inProgress: page.downloading(modelData.tag)
                            Layout.fillWidth: true
                            spacing: Appearance.dp(4)
                            Rule { visible: releaseRow.index > 0 }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Appearance.dp(8)
                                EntryTitle { text: releaseRow.modelData.tag; wrapMode: Text.WrapAnywhere }
                                QuietAction {
                                    visible: !releaseRow.installed && !releaseRow.inProgress
                                    enabled: !page.pending["download:" + releaseRow.modelData.tag]
                                    text: L.t("Download", "Baixar")
                                    Accessible.name: L.t("Download %1", "Baixar %1").arg(releaseRow.modelData.tag)
                                    onClicked: page.choose("runners.download", {tag: releaseRow.modelData.tag}, "download:" + releaseRow.modelData.tag)
                                }
                                Hint {
                                    Layout.fillWidth: false
                                    visible: releaseRow.installed || releaseRow.inProgress
                                    text: releaseRow.installed ? L.t("Installed", "Instalado") : L.t("Download in progress", "Download em andamento")
                                    color: Appearance.textOn(Appearance.low, releaseRow.installed ? Appearance.success : Appearance.primary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: prefixesView
        ColumnLayout {
            spacing: Appearance.dp(14)
            Group {
                contentItem: ColumnLayout {
                    spacing: Appearance.dp(10)
                    Heading { text: L.t("Wine environments", "Ambientes Wine") }
                    Hint { text: L.t("Create Wine environments managed by X Games or link existing folders without taking ownership of their files.", "Crie ambientes Wine gerenciados pelo X Games ou vincule pastas existentes sem assumir o controle dos arquivos.") }
                    Actions {
                        UiButton {
                            text: L.t("Create prefix…", "Criar prefixo…")
                            primary: true
                            pill: true
                            onClicked: page.openForm("create", null)
                        }
                        QuietAction {
                            text: L.t("Link existing prefix…", "Vincular prefixo existente…")
                            onClicked: page.openForm("link", null)
                        }
                    }
                    Hint {
                        visible: !(page.api.prefixes?.length)
                        text: L.t("No prefixes yet.", "Ainda não há prefixos.")
                    }
                    Repeater {
                        model: page.api.prefixes ?? []
                        delegate: ColumnLayout {
                            id: prefixRow
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Appearance.dp(5)
                            Rule {}
                            EntryTitle { text: prefixRow.modelData.name }
                            Hint { text: prefixRow.modelData.path }
                            Hint {
                                text: prefixRow.modelData.managed ? L.t("Managed by X Games", "Gerenciado pelo X Games")
                                    : L.t("Linked external folder", "Pasta externa vinculada")
                            }
                            Hint { visible: !!prefixRow.modelData.runner; text: prefixRow.modelData.runner ?? "" }
                            Hint {
                                visible: !prefixRow.modelData.runner
                                text: L.t("Wine configuration needs a runner linked to this prefix.", "A configuração do Wine exige um executor vinculado a este prefixo.")
                            }
                            Actions {
                                QuietAction {
                                    text: L.t("Open folder", "Abrir pasta")
                                    enabled: !page.pending["open:" + prefixRow.modelData.path]
                                    onClicked: page.openFolder(prefixRow.modelData.path)
                                }
                                QuietAction {
                                    text: L.t("Wine configuration", "Configuração do Wine")
                                    enabled: !!prefixRow.modelData.runner && !page.pending["configure:" + prefixRow.modelData.id]
                                    onClicked: page.invoke("prefix.configure", {id: prefixRow.modelData.id, utility: "winecfg"}, "configure:" + prefixRow.modelData.id, false)
                                }
                                QuietAction {
                                    text: L.t("Forget…", "Desvincular…")
                                    onClicked: page.ask(L.t("Forget prefix?", "Desvincular prefixo?"),
                                        L.t("Remove %1 from X Games? Files will remain on disk.", "Remover %1 do X Games? Os arquivos permanecerão no disco.").arg(prefixRow.modelData.name),
                                        L.t("Forget", "Desvincular"), "prefix.remove", {id: prefixRow.modelData.id})
                                }
                                QuietAction {
                                    visible: prefixRow.modelData.managed === true
                                    text: L.t("Delete files…", "Excluir arquivos…")
                                    onClicked: page.ask(L.t("Delete managed prefix?", "Excluir prefixo gerenciado?"),
                                        L.t("Permanently delete %1 and all files in its prefix folder?", "Excluir permanentemente %1 e todos os arquivos da pasta do prefixo?").arg(prefixRow.modelData.name),
                                        L.t("Delete files", "Excluir arquivos"), "prefix.delete", {id: prefixRow.modelData.id})
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: collectionsView
        ColumnLayout {
            Group {
                contentItem: ColumnLayout {
                    spacing: Appearance.dp(10)
                    UiButton {
                        text: L.t("New collection…", "Nova coleção…")
                        primary: true
                        pill: true
                        onClicked: page.openForm("collection", null)
                    }
                    Hint {
                        visible: !(page.api.collections?.length)
                        text: L.t("Create a collection to group games from your library.", "Crie uma coleção para agrupar jogos da biblioteca.")
                    }
                    Repeater {
                        model: page.api.collections ?? []
                        delegate: ColumnLayout {
                            id: collectionRow
                            required property var modelData
                            readonly property int count: modelData.gameIds?.length ?? 0
                            Layout.fillWidth: true
                            spacing: Appearance.dp(5)
                            Rule {}
                            EntryTitle { text: collectionRow.modelData.name }
                            Hint {
                                text: collectionRow.count === 1 ? L.t("1 game", "1 jogo")
                                    : L.t("%1 games", "%1 jogos").arg(collectionRow.count)
                            }
                            Actions {
                                QuietAction {
                                    text: L.t("Open collection", "Abrir coleção")
                                    onClicked: page.openCollection(collectionRow.modelData.id)
                                }
                                QuietAction {
                                    text: L.t("Rename…", "Renomear…")
                                    onClicked: page.openForm("collection", collectionRow.modelData)
                                }
                                QuietAction {
                                    text: L.t("Delete collection…", "Excluir coleção…")
                                    onClicked: page.ask(L.t("Delete collection?", "Excluir coleção?"),
                                        L.t("Delete %1? Its games stay in your library.", "Excluir %1? Os jogos continuarão na sua biblioteca.").arg(collectionRow.modelData.name),
                                        L.t("Delete collection", "Excluir coleção"), "collections.remove", {id: collectionRow.modelData.id})
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: settingsView
        ColumnLayout {
            spacing: Appearance.dp(14)

            Group {
                contentItem: ColumnLayout {
                    spacing: Appearance.dp(10)
                    Heading { text: L.t("Library and startup", "Biblioteca e inicialização") }
                    PreferenceChoice {
                        label: L.t("Initial page", "Página inicial")
                        key: "initialPage"
                        fallback: "overview"
                        options: [
                            {value: "overview", label: L.t("Overview", "Visão geral")},
                            {value: "library", label: L.t("Library", "Biblioteca")},
                            {value: "favorites", label: L.t("Favorites", "Favoritos")},
                            {value: "collections", label: L.t("Collections", "Coleções")}
                        ]
                    }
                    PreferenceChoice {
                        label: L.t("Library view", "Visualização da biblioteca")
                        key: "view"
                        fallback: "grid"
                        options: [{value: "grid", label: L.t("Grid", "Grade")}, {value: "list", label: L.t("List", "Lista")}]
                    }
                    PreferenceChoice {
                        label: L.t("Library sort order", "Ordenação da biblioteca")
                        key: "sort"
                        fallback: "name"
                        options: [
                            {value: "name", label: L.t("Name", "Nome")},
                            {value: "recent", label: L.t("Recently played", "Jogados recentemente")},
                            {value: "added", label: L.t("Recently added", "Adicionados recentemente")},
                            {value: "playtime", label: L.t("Play time", "Tempo de jogo")}
                        ]
                    }
                    EntryTitle { text: L.t("Cover width", "Largura da capa") }
                    RowLayout {
                        Layout.fillWidth: true
                        Slider {
                            id: coverWidth
                            readonly property int savedValue: page.api.settings?.coverSize ?? 166
                            Layout.fillWidth: true
                            from: 132
                            to: 240
                            stepSize: 1
                            value: savedValue
                            enabled: !page.pending.settings
                            Accessible.name: L.t("Cover width", "Largura da capa")
                            background: Rectangle {
                                x: coverWidth.leftPadding
                                width: coverWidth.availableWidth
                                height: Appearance.dp(5)
                                y: (coverWidth.height - height) / 2
                                radius: height / 2
                                color: Appearance.mix(Appearance.high, Appearance.focus, .60)
                                Rectangle {
                                    anchors.left: coverWidth.mirrored ? undefined : parent.left
                                    anchors.right: coverWidth.mirrored ? parent.right : undefined
                                    width: parent.width * coverWidth.position
                                    height: parent.height
                                    radius: parent.radius
                                    color: Appearance.primary
                                }
                            }
                            handle: Rectangle {
                                width: Appearance.dp(18)
                                height: width
                                x: coverWidth.leftPadding + coverWidth.visualPosition * (coverWidth.availableWidth - width)
                                y: (coverWidth.height - height) / 2
                                radius: width / 2
                                color: coverWidth.pressed ? Appearance.primary : Appearance.high
                                border.width: coverWidth.visualFocus ? 2 : 1
                                border.color: coverWidth.visualFocus ? Appearance.focus : Appearance.primary
                            }
                        }
                        Hint { Layout.fillWidth: false; text: L.t("%1 px", "%1 px").arg(Math.round(coverWidth.value)) }
                        UiButton {
                            text: L.t("Apply", "Aplicar")
                            pill: true
                            enabled: !page.pending.settings && Math.round(coverWidth.value) !== coverWidth.savedValue
                            onClicked: page.settingsPatch("coverSize", Math.round(coverWidth.value))
                        }
                    }
                    Rule {}
                    MicroTitle { text: L.t("Window", "Janela") }
                    PreferenceToggle { key: "startMaximized"; text: L.t("Start maximized", "Iniciar maximizado") }
                    PreferenceToggle { key: "collapsedRail"; text: L.t("Collapse the navigation sidebar", "Recolher a barra lateral de navegação") }
                }
            }
            Group {
                contentItem: ColumnLayout {
                    spacing: Appearance.dp(10)
                    Heading { text: L.t("Steam import", "Importação da Steam") }
                    PreferenceToggle { key: "autoImport"; text: L.t("Automatically import Steam games", "Importar jogos da Steam automaticamente") }
                    PreferencePaths {
                        key: "steamDirs"
                        label: L.t("Additional Steam folders", "Pastas adicionais da Steam")
                        hint: L.t("Add Steam installation or library folders that are not detected automatically.", "Adicione pastas de instalação ou bibliotecas da Steam que não foram detectadas automaticamente.")
                        multiple: true
                    }
                }
            }
            Group {
                contentItem: ColumnLayout {
                    spacing: Appearance.dp(10)
                    Heading { text: L.t("Compatibility", "Compatibilidade") }
                    MicroTitle { text: L.t("Folders", "Pastas") }
                    PreferencePaths { key: "runnerDirs"; label: L.t("Additional runner folders", "Pastas adicionais de executores"); multiple: true }
                    PreferencePaths {
                        key: "prefixDir"
                        label: L.t("Managed prefix folder", "Pasta de prefixos gerenciados")
                        hint: L.t("New managed prefixes are created here. Existing prefixes are not moved.", "Os novos prefixos gerenciados serão criados aqui. Os prefixos existentes não serão movidos.")
                    }
                    Rule {}
                    PreferenceChoice {
                        key: "defaultRunner"
                        label: L.t("Default runner", "Executor padrão")
                        fallback: ""
                        options: {
                            const items = [{value: "", label: L.t("Choose automatically", "Escolher automaticamente")}];
                            for (const runner of page.api.runners ?? [])
                                items.push({value: runner.id, label: runner.name ?? runner.id});
                            const current = page.api.settings?.defaultRunner;
                            if (current && !items.some(item => item.value === current))
                                items.push({value: current, label: L.t("Unavailable: %1", "Indisponível: %1").arg(current)});
                            return items;
                        }
                    }
                }
            }
            Group {
                contentItem: ColumnLayout {
                    spacing: Appearance.dp(10)
                    Heading { text: L.t("Storage", "Armazenamento") }
                    Repeater {
                        model: [
                            {path: page.api.paths?.data, label: L.t("Data folder", "Pasta de dados")},
                            {path: page.api.paths?.config, label: L.t("Configuration folder", "Pasta de configuração")},
                            {path: page.api.paths?.cache, label: L.t("Cache folder", "Pasta de cache")},
                            {path: page.api.paths?.state, label: L.t("State folder", "Pasta de estado")}
                        ].filter(item => !!item.path)
                        RowLayout {
                            id: storageRow
                            required property var modelData
                            Layout.fillWidth: true
                            ColumnLayout {
                                Layout.fillWidth: true
                                EntryTitle { text: storageRow.modelData.label }
                                Hint { text: storageRow.modelData.path }
                            }
                            QuietAction {
                                text: L.t("Open", "Abrir")
                                Accessible.name: L.t("Open %1", "Abrir: %1").arg(storageRow.modelData.label)
                                enabled: !page.pending["open:" + storageRow.modelData.path]
                                onClicked: page.openFolder(storageRow.modelData.path)
                            }
                        }
                    }
                    Rule {}
                    QuietAction {
                        text: L.t("Clear cache…", "Limpar cache…")
                        onClicked: page.ask(L.t("Clear X Games cache?", "Limpar o cache do X Games?"),
                            L.t("This removes cached files, not installed games, game settings or Wine prefixes.", "Isso remove arquivos em cache, não os jogos instalados, as configurações dos jogos nem os prefixos do Wine."),
                            L.t("Clear cache", "Limpar cache"), "cache.clear", {})
                    }
                }
            }
            Group {
                contentItem: ColumnLayout {
                    spacing: Appearance.dp(6)
                    Heading { text: L.t("Diagnostics", "Diagnóstico") }
                    Hint { visible: !!page.api.version; text: L.t("X Games %1", "X Games %1").arg(page.api.version ?? "") }
                    MicroTitle { text: L.t("Detected tools", "Ferramentas detectadas") }
                    Repeater {
                        model: [
                            {key: "steam", label: "Steam"}, {key: "flatpak", label: "Flatpak"}, {key: "wine", label: "Wine"},
                            {key: "umu", label: "umu"}, {key: "mangohud", label: "MangoHud"}, {key: "gamemode", label: "GameMode"},
                            {key: "gamescope", label: "Gamescope"}
                        ].filter(item => page.api.tools?.[item.key] !== undefined)
                        RowLayout {
                            id: toolRow
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Appearance.dp(8)
                            Caption { text: toolRow.modelData.label }
                            Hint {
                                Layout.fillWidth: false
                                text: page.api.tools[toolRow.modelData.key] ? L.t("Available", "Disponível") : L.t("Not found", "Não encontrada")
                                color: page.api.tools[toolRow.modelData.key] ? Appearance.textOn(Appearance.low, Appearance.success) : Appearance.muted
                            }
                        }
                    }
                }
            }
        }
    }

    DialogFrame {
        id: formDialog
        readonly property bool prefix: page.form.kind !== "collection"
        title: page.form.kind === "collection"
            ? (page.form.item ? L.t("Rename collection", "Renomear coleção") : L.t("New collection", "Nova coleção"))
            : page.form.kind === "link" ? L.t("Link existing prefix", "Vincular prefixo existente") : L.t("Create Wine prefix", "Criar prefixo do Wine")
        action: busy ? L.t("Saving…", "Salvando…") : page.form.kind === "link" ? L.t("Link prefix", "Vincular prefixo") : L.t("Save", "Salvar")
        busy: !!page.pending.form
        onOpened: formName.forceActiveFocus()
        onSubmitted: page.submitForm()

        contentItem: ColumnLayout {
            spacing: Appearance.dp(8)
            enabled: !formDialog.busy
            Caption { text: L.t("Name", "Nome") }
            UiField {
                id: formName
                Layout.fillWidth: true
                Accessible.name: L.t("Name", "Nome")
                onAccepted: if (!formDialog.busy) page.submitForm()
            }
            Caption { visible: formDialog.prefix; text: L.t("Compatibility runner", "Executor de compatibilidade") }
            Choice {
                visible: formDialog.prefix
                Accessible.name: L.t("Compatibility runner", "Executor de compatibilidade")
                model: {
                    const items = [{
                        value: "",
                        label: page.form.kind === "create"
                            ? L.t("Use the default runner", "Usar o executor padrão")
                            : L.t("No linked runner", "Nenhum executor vinculado")
                    }];
                    for (const runner of page.api.runners ?? [])
                        items.push({value: runner.id, label: runner.name ?? runner.id});
                    return items;
                }
                currentIndex: model.findIndex(item => item.value === page.selectedRunner)
                onActivated: index => page.selectedRunner = model[index].value
            }
            Hint {
                visible: page.form.kind === "link" && !page.selectedRunner
                text: L.t("Link a runner to use Wine configuration from X Games.", "Vincule um executor para usar a configuração do Wine no X Games.")
            }
            Caption { visible: formDialog.prefix; text: L.t("Prefix folder", "Pasta do prefixo") }
            Hint {
                visible: page.form.kind === "create"
                text: L.t("Leave blank to choose a folder automatically, or enter a new folder directly inside your managed prefix folder.", "Deixe em branco para escolher uma pasta automaticamente ou informe uma nova pasta diretamente dentro da pasta de prefixos gerenciados.")
            }
            RowLayout {
                visible: formDialog.prefix
                Layout.fillWidth: true
                UiField {
                    id: formPath
                    Layout.fillWidth: true
                    selectByMouse: true
                    Accessible.name: L.t("Prefix folder", "Pasta do prefixo")
                    placeholderText: page.form.kind === "link" ? L.t("Existing folder", "Pasta existente")
                        : L.t("Optional: use the managed folder", "Opcional: usar a pasta gerenciada")
                }
                QuietAction {
                    visible: page.form.kind === "link"
                    text: L.t("Browse…", "Procurar…")
                    Accessible.name: L.t("Browse for prefix folder", "Procurar pasta do prefixo")
                    onClicked: prefixPicker.open()
                }
            }
            Caption { visible: !!formDialog.problem; text: formDialog.problem; color: Appearance.error }
        }
    }

    Native.FolderDialog {
        id: prefixPicker
        title: L.t("Choose a prefix folder", "Escolher uma pasta para o prefixo")
        onAccepted: {
            const path = page.localPath(selectedFolder);
            if (path)
                formPath.text = path;
        }
    }

    DialogFrame {
        id: confirmDialog
        title: page.confirmation.title ?? ""
        action: busy ? L.t("Working…", "Processando…") : (page.confirmation.action ?? "")
        destructive: true
        busy: !!page.pending.confirm
        onSubmitted: page.invoke(page.confirmation.method, page.confirmation.params, "confirm", true, () => confirmDialog.close())
        contentItem: ColumnLayout {
            spacing: Appearance.dp(8)
            Caption { text: page.confirmation.description ?? "" }
            Caption { visible: !!confirmDialog.problem; text: confirmDialog.problem; color: Appearance.error }
        }
    }
}
