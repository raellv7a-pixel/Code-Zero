// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

Flickable {
    id: root
    required property var game
    required property var api
    readonly property var session: game ? api.sessions.find(s => s.gameId === game.id) : null
    readonly property string sessionState: session?.state || ''
    readonly property bool playing: ['running', 'starting', 'stopping'].includes(sessionState)
    readonly property bool artBlur: artwork.visible && artwork.frostedArt
    readonly property var prefix: game ? api.prefixes.find(p => p.id === game.prefixId) : null
    readonly property var runner: {
        if (!game) return null;
        const configured = game.runner || prefix?.runner || api.settings.defaultRunner;
        return api.runners.find(r => r.id === configured && r.kind === game.method);
    }
    signal edit(var selected)
    signal back()
    contentHeight: sections.height + Appearance.dp(16)
    contentWidth: width
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
    onGameChanged: if (contentY > 0 && game && game.id !== lastViewed) contentY = 0
    property int lastViewed: -1
    onVisibleChanged: if (visible && game) { if (lastViewed !== game.id) contentY = 0; lastViewed = game.id; }

    ColumnLayout {
        id: sections
        width: root.width - Appearance.dp(9)
        spacing: Appearance.dp(16)
        UiSurface {
            id: feature
            level: 'hero'
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(Appearance.dp(240), hero.implicitHeight + Appearance.dp(42))
            readonly property real inset: Appearance.dp(12)
            readonly property bool panoramic: width >= Appearance.dp(580)
            GameArt {
                id: artwork
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: feature.inset
                width: feature.panoramic ? parent.width * .48 : 0
                visible: width > 0 && !!root.game
                radius: Math.max(Appearance.radiusChip, feature.radius - feature.inset)
                panoramic: true
                frosted: true
                decode: visible
                name: root.game?.name ?? ''
                path: root.game?.banner || root.game?.cover || ''
            }
            ColumnLayout {
                id: hero
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Appearance.dp(24)
                width: parent.width * (feature.panoramic ? .55 : 1) - Appearance.dp(48)
                spacing: Appearance.dp(14)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Appearance.dp(12)
                    GameArt {
                        visible: !!root.game?.cover && hero.width >= Appearance.dp(215)
                        decode: visible && root.visible
                        Layout.preferredWidth: Appearance.dp(62)
                        Layout.preferredHeight: Appearance.dp(93)
                        path: root.game?.cover ?? ''
                        name: root.game?.name ?? ''
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: Appearance.dp(6)
                        UiText { Layout.fillWidth: true; text: L.source(root.game?.source ?? '') + ' · ' + L.platform(root.game?.platform ?? 'unknown'); size: 12; color: Appearance.textOn(feature.fill, Appearance.primary) }
                        UiText { Layout.fillWidth: true; display: true; size: feature.panoramic ? 38 : 28; maximumLineCount: 3; elide: Text.ElideRight; text: root.game?.name ?? '' }
                        UiText { Layout.fillWidth: true; text: L.state(root.game, root.session); color: root.sessionState === 'running' ? Appearance.textOn(feature.fill, Appearance.success) : root.sessionState === 'error' ? Appearance.textOn(feature.fill, Appearance.error) : Appearance.muted; size: 13 }
                    }
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: Appearance.dp(8)
                    UiButton {
                        symbol: root.playing ? '■' : '▶'
                        primary: !root.playing
                        pill: true
                        text: root.playing ? L.t('Stop', 'Encerrar') : L.t('Play', 'Jogar')
                        enabled: (root.game?.installed ?? false) && (root.playing ? root.sessionState !== 'stopping' && root.game.method !== 'steam' : true)
                        onClicked: root.api.call(root.playing ? 'game.stop' : 'game.launch', { id: root.game.id }, null)
                    }
                    UiButton {
                        quiet: true; pill: true
                        text: L.t('Settings', 'Configurações'); enabled: !!root.game
                        onClicked: root.edit(root.game)
                    }
                    UiButton {
                        id: actions
                        quiet: true; pill: true
                        symbol: '⋯'; description: L.t('More actions', 'Mais ações'); enabled: !!root.game
                        onClicked: gameMenu.open()
                        UiMenu {
                            id: gameMenu
                            y: actions.height
                            MenuItem {
                                text: L.t('Edit information and artwork', 'Editar informações e artes')
                                onTriggered: root.edit(root.game)
                            }
                            MenuItem {
                                text: root.game?.favorite ? L.t('Remove from favorites', 'Remover dos favoritos') : L.t('Add to favorites', 'Adicionar aos favoritos')
                                onTriggered: root.api.call('game.favorite', { id: root.game.id, favorite: !root.game.favorite }, null)
                            }
                            MenuItem { text: L.t('Organize in collections', 'Organizar em coleções'); onTriggered: membership.open() }
                            MenuItem {
                                text: L.t('Open game folder', 'Abrir pasta do jogo')
                                enabled: !!(root.game?.installDir || root.game?.workdir)
                                onTriggered: root.api.call('fs.open', { path: root.game.installDir || root.game.workdir }, null)
                            }
                            MenuItem {
                                text: L.t('View last log', 'Ver último registro')
                                onTriggered: root.api.call('game.logs', { id: root.game.id }, (result, error) => {
                                    if (error) root.api.showError(error);
                                    else { logs.entry = result[0] ?? ({}); logs.open(); }
                                })
                            }
                            MenuSeparator {}
                            MenuItem { text: L.t('Remove from library', 'Remover da biblioteca'); enabled: !root.playing; onTriggered: remove.open() }
                        }
                    }
                }
            }
        }
        UiText { size: 21; display: true; text: L.t('About this game', 'Sobre este jogo') }
        UiSurface {
            level: 'bar'
            Layout.fillWidth: true
            Layout.preferredHeight: facts.implicitHeight + Appearance.dp(28)
            GridLayout {
                id: facts
                width: parent.width - Appearance.dp(28)
                x: Appearance.dp(14)
                y: x
                columns: width >= Appearance.dp(650) ? 3 : width >= Appearance.dp(410) ? 2 : 1
                columnSpacing: Appearance.dp(10)
                rowSpacing: Appearance.dp(10)
                Repeater {
                    model: [
                        { title: L.t('Platform', 'Plataforma'), value: L.platform(root.game?.platform ?? 'unknown') },
                        { title: L.t('Launch method', 'Método de execução'), value: L.method(root.game?.method ?? 'native') },
                        { title: L.t('Last played', 'Última execução'), value: L.date(root.game?.lastPlayed || 0) },
                        { title: L.t('Playtime', 'Tempo de jogo'), value: L.time(root.game?.playSeconds || 0) },
                        { title: L.t('Runner', 'Runner'), value: root.runner?.name || root.game?.runner || (['wine','umu'].includes(root.game?.method) ? L.t('System default', 'Padrão do sistema') : '—') },
                        { title: L.t('Prefix', 'Prefixo'), value: root.prefix?.path || (['wine','umu'].includes(root.game?.method) ? L.t('Created on launch', 'Criado ao iniciar') : '—') }
                    ]
                    Item {
                        id: spec
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredWidth: Appearance.dp(200)
                        Layout.minimumWidth: 0
                        Layout.preferredHeight: specBody.height + Appearance.dp(22)
                        Rectangle {
                            width: parent.width
                            height: 1
                            anchors.top: parent.top
                            color: Appearance.line
                        }
                        ColumnLayout {
                            id: specBody
                            x: Appearance.dp(11); y: x
                            width: parent.width - 2 * x
                            spacing: Appearance.dp(4)
                            UiText { Layout.fillWidth: true; quiet: true; size: 12; text: spec.modelData.title }
                            UiText { Layout.fillWidth: true; size: 15; text: spec.modelData.value; wrapMode: Text.WrapAnywhere; maximumLineCount: 2; elide: Text.ElideRight }
                        }
                    }
                }
            }
        }
        UiText { Layout.fillWidth: true; size: 13; quiet: true; wrapMode: Text.WrapAnywhere;
            text: L.t('Files: %1', 'Arquivos: %1').arg(root.game?.installDir || root.game?.executable || '—') }
        UiText { Layout.fillWidth: true; size: 13; visible: root.playing && root.game?.method === 'steam'; quiet: true;
            text: L.t('The Steam client manages this session. To stop it, use the Steam library.', 'A Steam gerencia esta sessão. Para encerrá-la, use a biblioteca da Steam.') }
    }
    UiDialog {
        id: membership
        title: L.t('Organize in collections', 'Organizar em coleções')
        modal: true
        anchors.centerIn: parent
        width: Math.min(root.width - Appearance.dp(16), Appearance.dp(410))
        standardButtons: Dialog.Close
        contentItem: ScrollView {
            implicitHeight: Math.min(Appearance.dp(275), collectionRows.implicitHeight)
            contentWidth: availableWidth
            ColumnLayout {
                id: collectionRows
                width: parent.width
                UiText { Layout.fillWidth: true; visible: root.api.collections.length === 0; quiet: true;
                    text: L.t('Create a collection from the navigation sidebar first.', 'Primeiro, crie uma coleção pela barra lateral.') }
                Repeater {
                    model: root.api.collections
                    UiButton {
                        required property var modelData
                        Layout.fillWidth: true
                        selected: root.game ? modelData.gameIds.includes(root.game.id) : false
                        Accessible.checkable: true; Accessible.checked: selected
                        symbol: selected ? '✓' : '○'
                        text: modelData.name
                        onClicked: root.api.call('collections.membership', { id: modelData.id, gameId: root.game.id, member: !selected }, null)
                    }
                }
            }
        }
    }
    UiDialog {
        id: logs
        property var entry: ({})
        title: L.t('Last launch log', 'Registro da última execução')
        modal: true
        anchors.centerIn: parent
        width: Math.min(root.width - Appearance.dp(16), Appearance.dp(570))
        standardButtons: Dialog.Close
        contentItem: ColumnLayout {
            ScrollView {
                Layout.fillWidth: true
                Layout.preferredHeight: Appearance.dp(210)
                TextArea {
                    id: logText
                    readOnly: true; selectByMouse: true
                    wrapMode: TextEdit.WrapAnywhere
                    color: Appearance.ink
                    font.family: Appearance.fontMono
                    font.pixelSize: Appearance.sp(12)
                    text: logs.entry.text || L.t('No log for this game yet.', 'Ainda não há registro para este jogo.')
                }
            }
            RowLayout {
                UiButton { text: L.t('Copy', 'Copiar'); enabled: !!logs.entry.text; onClicked: { logText.selectAll(); logText.copy(); logText.deselect(); } }
                UiButton { text: L.t('Open log folder', 'Abrir pasta dos registros'); enabled: !!logs.entry.logPath;
                    onClicked: root.api.call('fs.open', { path: logs.entry.logPath.slice(0, logs.entry.logPath.lastIndexOf('/')) }, null) }
            }
        }
    }
    UiDialog {
        id: remove
        title: L.t('Remove from library?', 'Remover da biblioteca?')
        modal: true
        anchors.centerIn: parent
        width: Math.min(root.width - Appearance.dp(16), Appearance.dp(420))
        contentItem: ColumnLayout {
            UiText { Layout.fillWidth: true; text: L.t('Game files and prefixes are kept.', 'Os arquivos do jogo e os prefixos serão preservados.') }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                UiButton { text: L.t('Cancel', 'Cancelar'); onClicked: remove.close() }
                UiButton { text: L.t('Remove', 'Remover'); destructive: true;
                    onClicked: root.api.call('game.remove', { id: root.game.id }, (_, error) => {
                        if (error) root.api.showError(error); else { remove.close(); root.back(); }
                    }) }
            }
        }
    }
}
