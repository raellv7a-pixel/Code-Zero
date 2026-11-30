//@ pragma AppId dev.codezero.XGames
//@ pragma ShellId dev.codezero.XGames
// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Ryoku.Ui.Singletons

ShellRoot {
    Component.onCompleted: Quickshell.watchFiles = false

    ApplicationWindow {
        id: window
        visible: true
        title: 'X Games'
        color: Appearance.bg
        width: Math.min(1200, Math.max(660, Screen.desktopAvailableWidth - 56))
        height: Math.min(840, Math.max(490, Screen.desktopAvailableHeight - 74))
        minimumWidth: 560
        minimumHeight: 450
        LayoutMirroring.enabled: I18n.rtl
        LayoutMirroring.childrenInherit: true
        palette.window: Appearance.bg
        palette.windowText: Appearance.backdropInk
        palette.base: Appearance.low
        palette.alternateBase: Appearance.panel
        palette.text: Appearance.ink
        palette.button: Appearance.low
        palette.buttonText: Appearance.ink
        palette.highlight: Appearance.primary
        palette.highlightedText: Appearance.primaryInk
        palette.link: Appearance.focus
        font.family: Appearance.fontUi
        font.pixelSize: Appearance.sp(14)
        onClosing: Qt.quit()
        Component.onCompleted: Appearance.outputScale = Tokens.uiScaleFor(Screen.name)
        Connections {
            target: Tokens
            function onUiScalesChanged() { Appearance.outputScale = Tokens.uiScaleFor(window.screen?.name ?? ''); }
        }
        onScreenChanged: Appearance.outputScale = Tokens.uiScaleFor(screen?.name ?? '')
        readonly property bool constrained: width < Appearance.dp(760)
        readonly property bool compact: constrained || backend.settings.collapsedRail === true
        property bool configured: false
        property string destination: 'overview'
        property int selected: -1
        property int collectionId: -1
        readonly property var game: backend.games.find(g => g.id === selected) ?? null
        readonly property bool inLibrary: ['library','favorites','collection'].includes(destination)
        readonly property bool inManagement: ['collections','downloads','runners','prefixes','settings'].includes(destination)
        readonly property string heading: {
            if (game) return L.t('Game details', 'Detalhes do jogo');
            if (destination === 'collection') return backend.collections.find(c => c.id === collectionId)?.name ?? L.t('Collection', 'Coleção');
            if (destination === 'settings') return L.t('Settings', 'Configurações');
            return [...sidebar.mainRoutes, ...sidebar.managementRoutes].find(r => r.id === destination)?.label ?? 'X Games';
        }
        readonly property string subtitle: {
            if (game) return game.name;
            switch (destination) {
            case 'overview': return L.t('Pick up where you left off.', 'Volte ao jogo de onde parou.');
            case 'library': return L.t('Find, organize and launch your games.', 'Encontre, organize e inicie seus jogos.');
            case 'favorites': return L.t('The games you want close at hand.', 'Deixe seus jogos preferidos sempre à mão.');
            case 'collections': return L.t('Group games without moving your files.', 'Organize seus jogos sem mover arquivos.');
            case 'downloads': return L.t('Track runner acquisition and installation.', 'Acompanhe a aquisição e a instalação de runners.');
            case 'runners': return L.t('Manage the tools that run Windows games.', 'Gerencie as ferramentas para executar jogos de Windows.');
            case 'prefixes': return L.t('Manage Windows environments for your games.', 'Gerencie os ambientes Windows dos seus jogos.');
            case 'settings': return L.t('Make your library work the way you want.', 'Ajuste a biblioteca ao seu jeito de jogar.');
            default: return '';
            }
        }
        function navigate(target: string): void {
            if (![...sidebar.mainRoutes, ...sidebar.managementRoutes].some(row => row.id === target) && target !== 'settings' && target !== 'collection') return;
            if (selected < 0 && destination === target) return;
            selected = -1;
            destination = target;
            if (target !== 'collection') collectionId = -1;
            reveal();
        }
        function settleReveal(): void {
            pageAnimation.stop();
            body.opacity = 1;
            bodyLift.y = 0;
        }
        function reveal(): void {
            settleReveal();
            if (Appearance.motionMs > 0 && visible && visibility !== Window.Minimized) pageAnimation.start();
        }
        function selectGame(id: int): void {
            if (!backend.games.some(g => g.id === id)) return;
            selected = id;
            reveal();
            backButton.forceActiveFocus();
        }
        function back(): void {
            if (selected >= 0) {
                selected = -1;
                reveal();
                if (inLibrary) library.restoreFocus();
                else pageTitle.forceActiveFocus();
            } else if (destination === 'collection') navigate('collections');
        }
        function edit(game: var): void {
            editor.game = game;
            editor.open();
        }

        Backend {
            id: backend
            onReadyChanged: if (ready && !window.configured) {
                window.configured = true;
                if (settings.startMaximized === true) window.showMaximized();
                window.navigate(settings.initialPage || 'overview');
            }
        }
        ParallelAnimation {
            id: pageAnimation
            NumberAnimation {
                target: body; property: 'opacity'; from: .74; to: 1
                duration: Appearance.motionMs
                easing.type: Easing.Bezier; easing.bezierCurve: Appearance.revealCurve
            }
            NumberAnimation {
                target: bodyLift; property: 'y'; from: Appearance.dp(9); to: 0
                duration: Appearance.spatialMs
                easing.type: Easing.Bezier; easing.bezierCurve: Appearance.spatialCurve
            }
        }
        onVisibilityChanged: if (!window.visible || window.visibility === Window.Minimized) window.settleReveal()
        Connections {
            target: Appearance
            function onMotionMsChanged() { if (Appearance.motionMs === 0) window.settleReveal(); }
        }
        Shortcut { sequences: [StandardKey.Find]; onActivated: { if (!window.inLibrary || window.game) window.navigate('library'); library.focusSearch(); } }
        Shortcut { sequence: 'Ctrl+K'; onActivated: { if (!window.inLibrary || window.game) window.navigate('library'); library.focusSearch(); } }
        Shortcut { sequence: 'Ctrl+N'; enabled: backend.ready && !editor.visible; onActivated: window.edit(null) }
        Shortcut { sequence: 'Ctrl+E'; enabled: !!window.game && !editor.visible; onActivated: window.edit(window.game) }
        Shortcut { sequence: 'Alt+Left'; onActivated: window.back() }

        RowLayout {
            anchors.fill: parent
            anchors.margins: Appearance.dp(window.compact ? 7 : 12)
            spacing: Appearance.dp(window.compact ? 6 : 10)
            Sidebar {
                id: sidebar
                api: backend
                route: window.destination
                compact: window.compact
                Layout.preferredWidth: Appearance.dp(window.compact ? 58 : 216)
                Layout.fillHeight: true
                onNavigate: target => window.navigate(target)
                onOpenGame: id => window.selectGame(id)
                onToggleCompact: {
                    if (window.constrained) return;
                    backend.call('settings.patch', { settings: { collapsedRail: !window.compact } }, null);
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: headingRow.implicitHeight + Appearance.dp(window.compact ? 24 : 34)
                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: Appearance.dp(18)
                        anchors.rightMargin: Appearance.dp(18)
                        height: 1
                        color: Appearance.line
                    }
                    RowLayout {
                        id: headingRow
                        anchors.fill: parent
                        anchors.margins: Appearance.dp(12)
                        anchors.leftMargin: Appearance.dp(window.compact ? 14 : 24)
                        spacing: Appearance.dp(12)
                        UiButton {
                            id: backButton
                            quiet: true
                            pill: true
                            visible: !!window.game || window.destination === 'collection'
                            symbol: I18n.rtl ? '→' : '←'
                            description: L.t('Back', 'Voltar')
                            onClicked: window.back()
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: Appearance.dp(2)
                            UiText {
                                id: pageTitle
                                Layout.fillWidth: true
                                Accessible.role: Accessible.Heading
                                display: true; size: window.compact ? 24 : 30; text: window.heading
                                wrapMode: Text.NoWrap; elide: Text.ElideRight
                            }
                            UiText {
                                Layout.fillWidth: true; text: window.subtitle; size: 13; quiet: true
                                visible: text !== ''; wrapMode: Text.NoWrap; elide: Text.ElideRight
                            }
                        }
                        UiButton {
                            visible: backend.sessions.some(s => s.state === 'running') && !window.game
                            symbol: '●'
                            text: L.t('%1 running', '%1 em execução').arg(backend.sessions.filter(s => s.state === 'running').length)
                            onClicked: window.selectGame(backend.sessions.find(s => s.state === 'running').gameId)
                        }
                    }
                }
                UiSurface {
                    level: 'bar'
                    flat: true
                    emphasized: backend.errorMessage !== ''
                    Layout.leftMargin: Appearance.dp(16)
                    Layout.rightMargin: Appearance.dp(16)
                    Layout.topMargin: visible ? Appearance.dp(8) : 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: visible ? statusRow.implicitHeight + Appearance.dp(14) : 0
                    visible: backend.errorMessage !== '' || backend.notice !== ''
                    RowLayout {
                        id: statusRow
                        anchors.fill: parent
                        anchors.margins: Appearance.dp(7)
                        anchors.leftMargin: Appearance.dp(20)
                        UiText {
                            Layout.fillWidth: true
                            text: backend.errorMessage || backend.notice
                        }
                        UiButton { symbol: '×'; description: L.t('Dismiss message', 'Dispensar mensagem'); onClicked: { backend.errorMessage = ''; backend.notice = ''; } }
                    }
                }
                Item {
                    id: body
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.margins: Appearance.dp(window.compact ? 11 : 22)
                    transform: Translate { id: bodyLift }
                    Overview {
                        anchors.fill: parent
                        visible: window.destination === 'overview' && !window.game
                        api: backend
                        onOpenGame: id => window.selectGame(id)
                        onCreateGame: window.edit(null)
                        onNavigate: route => window.navigate(route)
                    }
                    Library {
                        id: library
                        anchors.fill: parent
                        visible: window.inLibrary && !window.game
                        scope: window.inLibrary ? window.destination : 'library'
                        collectionId: window.collectionId
                        api: backend
                        onOpenGame: id => window.selectGame(id)
                        onCreateGame: window.edit(null)
                    }
                    GameDetail {
                        id: detail
                        anchors.fill: parent
                        visible: !!window.game
                        game: window.game
                        api: backend
                        onEdit: game => window.edit(game)
                        onBack: window.back()
                    }
                    Management {
                        anchors.fill: parent
                        visible: window.inManagement && !window.game
                        api: backend
                        route: window.inManagement ? window.destination : ''
                        onOpenGame: id => window.selectGame(id)
                        onOpenCollection: id => { window.collectionId = id; window.navigate('collection'); }
                    }
                }
            }
        }
        GameEditor {
            id: editor
            api: backend
            onSaved: id => {
                // The notification refreshes the model; select by stable ID, not row.
                window.selected = id;
                window.reveal();
            }
        }
    }
    IpcHandler {
        target: 'xgames'
        function show(): void { window.show(); window.raise(); window.requestActivate(); }
        function open(route: string): void { window.navigate(route); }
        function game(id: int): void { window.selectGame(id); }
        function current(): string {
            return JSON.stringify({ route: window.destination, game: window.selected, ready: backend.ready,
                theme: Appearance.snapshotActive, paper: Appearance.paper.toString(), preset: Appearance.preset,
                scheme: Appearance.scheme, look: Appearance.look, reduced: Appearance.reduceMotion,
                contrast: Ink.ratio(Appearance.primary, Appearance.primaryInk),
                primary: Appearance.primary.toString(), onPrimary: Appearance.primaryInk.toString(),
                width: window.width, height: window.height, compact: window.compact,
                draft: editor.visible, chooser: editor.chooserOpen, glass: Appearance.glass, tint: Appearance.glassTint,
                blur: Appearance.glassBlur, edge: Appearance.edge, animating: pageAnimation.running,
                artBlur: detail.artBlur, lift: bodyLift.y });
        }
    }
}
