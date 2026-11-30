// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

UiSurface {
    id: root
    required property var api
    required property string route
    required property bool compact
    signal navigate(string target)
    signal openGame(int id)
    signal toggleCompact()
    level: 'rail'
    readonly property var recent: api.games.filter(g => g.lastPlayed).sort((a,b) => b.lastPlayed - a.lastPlayed).slice(0, 4)
    readonly property var mainRoutes: [
        { id: 'overview', symbol: '⌂', label: L.t('Overview', 'Visão geral') },
        { id: 'library', symbol: '▦', label: L.t('Library', 'Biblioteca') },
        { id: 'favorites', symbol: '♡', label: L.t('Favorites', 'Favoritos') },
        { id: 'collections', symbol: '⊞', label: L.t('Collections', 'Coleções') }
    ]
    readonly property var managementRoutes: [
        { id: 'downloads', symbol: '↓', label: 'Downloads' },
        { id: 'runners', symbol: '▷', label: 'Runners' },
        { id: 'prefixes', symbol: '◫', label: L.t('Prefixes', 'Prefixos') }
    ]
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Appearance.dp(root.compact ? 8 : 14)
        spacing: Appearance.dp(10)
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: Appearance.dp(55)
            spacing: Appearance.dp(8)
            Image {
                Layout.alignment: root.compact ? Qt.AlignHCenter : Qt.AlignVCenter
                source: 'xgames.svg'
                sourceSize: Qt.size(48, 48)
                Layout.preferredWidth: Appearance.dp(36)
                Layout.preferredHeight: width
                Accessible.name: 'X Games'
                Accessible.role: Accessible.Graphic
            }
            UiText { text: 'X Games'; size: 21; display: true; Layout.fillWidth: true; visible: !root.compact; wrapMode: Text.NoWrap }
            UiButton {
                symbol: '‹'; quiet: true; description: L.t('Collapse sidebar', 'Recolher barra lateral')
                visible: !root.compact
                onClicked: root.toggleCompact()
            }
        }
        ScrollView {
            id: scroller
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth
            clip: true
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ColumnLayout {
                width: scroller.availableWidth
                spacing: Appearance.dp(3)
                UiButton {
                    Layout.fillWidth: true
                    symbol: '›'
                    quiet: true
                    description: L.t('Expand sidebar', 'Expandir barra lateral')
                    visible: root.compact
                    onClicked: root.toggleCompact()
                }
                UiText { size: 11; quiet: true; visible: !root.compact; text: L.t('COLLECTION', 'ACERVO'); font.letterSpacing: 1.1; Layout.bottomMargin: Appearance.dp(4) }
                Repeater {
                    model: root.mainRoutes
                    UiButton {
                        required property var modelData
                        Layout.fillWidth: true
                        quiet: true
                        rail: true
                        symbol: modelData.symbol
                        text: root.compact ? '' : modelData.label
                        description: root.compact ? modelData.label : ''
                        selected: root.route === modelData.id || root.route === 'collection' && modelData.id === 'collections'
                        Accessible.checkable: true
                        Accessible.checked: selected
                        onClicked: root.navigate(modelData.id)
                    }
                }
                Item { Layout.preferredHeight: Appearance.dp(9) }
                UiText { size: 11; quiet: true; visible: !root.compact; text: L.t('MANAGE', 'GERENCIAMENTO'); font.letterSpacing: 1.1; Layout.bottomMargin: Appearance.dp(4) }
                Repeater {
                    model: root.managementRoutes
                    UiButton {
                        required property var modelData
                        Layout.fillWidth: true
                        quiet: true
                        rail: true
                        symbol: modelData.symbol
                        text: root.compact ? '' : modelData.label
                        description: root.compact ? modelData.label : ''
                        selected: root.route === modelData.id
                        Accessible.checkable: true
                        Accessible.checked: selected
                        onClicked: root.navigate(modelData.id)
                    }
                }
                Item { Layout.preferredHeight: Appearance.dp(9); visible: root.recent.length > 0 }
                UiText { size: 11; quiet: true; visible: !root.compact && root.recent.length > 0; text: L.t('RECENT GAMES', 'JOGOS RECENTES'); font.letterSpacing: 1.1; Layout.bottomMargin: Appearance.dp(4) }
                Repeater {
                    model: root.recent
                    Button {
                        id: row
                        required property var modelData
                        readonly property bool playing: root.api.sessions.some(s => s.gameId === modelData.id && s.state === 'running')
                        Layout.fillWidth: true
                        implicitHeight: Appearance.dp(36)
                        hoverEnabled: true
                        padding: Appearance.dp(5)
                        Accessible.name: modelData.name
                        Accessible.description: playing ? L.t('Running', 'Em execução') : ''
                        ToolTip.visible: root.compact && hovered
                        ToolTip.text: modelData.name
                        background: Rectangle {
                            radius: Appearance.radiusControl
                            color: row.down ? Appearance.pressed : row.hovered ? Appearance.hover : 'transparent'
                            border.color: row.visualFocus ? Appearance.focus : 'transparent'
                            border.width: 2
                        }
                        contentItem: RowLayout {
                            spacing: Appearance.dp(7)
                            GameArt {
                                path: row.modelData.cover; name: row.modelData.name
                                Layout.preferredHeight: Appearance.dp(25); Layout.preferredWidth: height
                                radius: Appearance.radiusControl / 2
                                Layout.alignment: root.compact ? Qt.AlignHCenter : Qt.AlignVCenter
                            }
                            UiText {
                                Layout.fillWidth: true; size: 12
                                visible: !root.compact
                                text: row.modelData.name
                                wrapMode: Text.NoWrap; elide: Text.ElideRight
                            }
                            UiText { size: 12; color: Appearance.textOn(Appearance.surfaceFill('rail'), Appearance.success); visible: row.playing && !root.compact; text: '●' }
                        }
                        onClicked: root.openGame(modelData.id)
                    }
                }
            }
        }
        UiButton {
            Layout.fillWidth: true
            symbol: '⚙'
            quiet: true
            rail: true
            text: root.compact ? '' : L.t('Settings', 'Configurações')
            description: root.compact ? L.t('Settings', 'Configurações') : ''
            selected: root.route === 'settings'
            onClicked: root.navigate('settings')
        }
    }
}
