// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

Flickable {
    id: root
    required property var api
    readonly property var recent: api.games.filter(g => g.lastPlayed).sort((a,b) => b.lastPlayed - a.lastPlayed).slice(0, 6)
    readonly property var favorites: api.games.filter(g => g.favorite).slice(0, 6)
    readonly property var last: recent[0] ?? null
    signal openGame(int id)
    signal createGame()
    signal navigate(string route)
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    contentWidth: width
    contentHeight: sections.height + Appearance.dp(16)
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
    ColumnLayout {
        id: sections
        width: root.width - Appearance.dp(9)
        spacing: Appearance.dp(24)
        UiSurface {
            id: hero
            level: 'hero'
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(lead.implicitHeight + Appearance.dp(38),
                Math.min(Appearance.dp(290), Math.max(Appearance.dp(210), root.height * .5)))
            readonly property real inset: Appearance.dp(12)
            readonly property bool panoramic: root.last !== null && width >= Appearance.dp(520)
            GameArt {
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.margins: hero.inset
                width: Math.floor(hero.width * .49)
                visible: hero.panoramic
                decode: visible
                panoramic: true
                frosted: true
                radius: Math.max(Appearance.radiusChip, hero.radius - hero.inset)
                path: root.last?.banner || root.last?.cover || ''
                name: root.last?.name || ''
            }
            ColumnLayout {
                id: lead
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Appearance.dp(24)
                width: parent.width - Appearance.dp(48) - (hero.panoramic ? hero.width * .44 : 0)
                spacing: Appearance.dp(10)
                UiText { size: 11; text: root.last ? L.t('CONTINUE PLAYING', 'CONTINUE JOGANDO') : L.t('YOUR LIBRARY', 'SUA BIBLIOTECA'); font.letterSpacing: 1.3; color: Appearance.textOn(hero.fill, Appearance.primary) }
                UiText { Layout.fillWidth: true; display: true; size: hero.panoramic ? 36 : 29; maximumLineCount: 2; elide: Text.ElideRight;
                    text: root.last?.name ?? L.t('Your games, in one place', 'Seus jogos em um só lugar') }
                UiText { Layout.fillWidth: true; quiet: true; maximumLineCount: 3;
                    text: root.last ? L.t('Last played: %1', 'Última execução: %1').arg(L.date(root.last.lastPlayed))
                                      + (root.last.playSeconds ? ' · ' + L.time(root.last.playSeconds) : '')
                    : L.t('Find titles installed by Steam or add a game from your computer.', 'Encontre títulos instalados pela Steam ou adicione um jogo do seu computador.') }
                Flow {
                    Layout.fillWidth: true
                    spacing: Appearance.dp(8)
                    UiButton {
                        primary: true
                        pill: true
                        text: root.last ? L.t('Play', 'Jogar') : L.t('Import Steam', 'Importar da Steam')
                        enabled: root.api.ready && (!root.last || (root.last.installed && !root.api.sessions.some(s => s.gameId === root.last.id && ['starting','running','stopping'].includes(s.state))))
                        onClicked: root.last ? root.api.call('game.launch', { id: root.last.id }, null) : root.api.scan(true)
                    }
                    UiButton {
                        pill: true
                        quiet: true
                        text: root.last ? L.t('View details', 'Ver detalhes') : L.t('Add game', 'Adicionar jogo')
                        enabled: root.api.ready
                        onClicked: root.last ? root.openGame(root.last.id) : root.createGame()
                    }
                }
            }
        }
        Repeater {
            model: [
                { title: L.t('Recently played', 'Jogos recentes'), games: root.recent, route: 'library' },
                { title: L.t('Favorites', 'Favoritos'), games: root.favorites, route: 'favorites' }
            ]
            ColumnLayout {
                id: shelf
                required property var modelData
                Layout.fillWidth: true
                spacing: Appearance.dp(8)
                visible: modelData.games.length > 0
                RowLayout {
                    Layout.fillWidth: true
                    UiText { Layout.fillWidth: true; size: 19; display: true; text: shelf.modelData.title }
                    UiButton { quiet: true; pill: true; text: L.t('View all', 'Ver todos'); onClicked: root.navigate(shelf.modelData.route) }
                }
                ListView {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Appearance.dp(267)
                    model: shelf.modelData.games
                    orientation: ListView.Horizontal
                    spacing: Appearance.dp(10)
                    clip: true
                    reuseItems: true
                    ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }
                    delegate: GameCard {
                        required property var modelData
                        width: Appearance.dp(148)
                        height: Appearance.dp(258)
                        api: root.api
                        game: modelData
                        onOpen: root.openGame(modelData.id)
                    }
                }
            }
        }
        UiButton { quiet: true; pill: true; text: L.t('Open full library', 'Abrir biblioteca completa'); onClicked: root.navigate('library') }
    }
}
