// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

FocusScope {
    id: root
    required property var game
    required property var api
    property bool listMode: false
    property bool current: false
    readonly property int inset: Appearance.dp(listMode ? 6 : 8)
    readonly property bool actionsOnTab: !GridView.view || GridView.isCurrentItem
    readonly property var session: api.sessions.find(s => s.gameId === game.id)
    readonly property bool playing: session?.state === 'running'
    readonly property bool launchable: game.installed && !['running','starting','stopping'].includes(session?.state)
    readonly property string details: L.source(game.source) + ' · ' + L.state(game, session)
    signal open()
    signal more(var game)
    activeFocusOnTab: !GridView.view
    Accessible.role: Accessible.Button
    Accessible.name: game.name
    Accessible.description: details
    Accessible.onPressAction: root.open()
    Keys.onReturnPressed: root.open()
    Keys.onEnterPressed: root.open()
    Keys.onSpacePressed: root.open()
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && event.modifiers & Qt.ShiftModifier)) {
            contextMenu.open();
            event.accepted = true;
        }
    }

    UiSurface {
        anchors.fill: parent
        level: tracker.hovered ? 'raised' : 'card'
        outlined: false
        flat: true
        emphasized: opener.pressed
        focusRing: root.current || root.activeFocus
    }

    HoverHandler { id: tracker }
    TapHandler { id: opener; acceptedButtons: Qt.LeftButton; onTapped: root.open() }
    TapHandler { acceptedButtons: Qt.RightButton; onTapped: contextMenu.open() }
    GridLayout {
        id: layout
        anchors.fill: parent
        anchors.margins: root.inset
        columnSpacing: Appearance.dp(8)
        rowSpacing: Appearance.dp(5)
        columns: root.listMode ? 3 : 1
        GameArt {
            readonly property real coverHeight: root.listMode ? layout.height
                : Math.max(0, Math.min(layout.width * 1.5,
                    layout.height - captions.implicitHeight - actions.implicitHeight - layout.rowSpacing * 2))
            Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
            Layout.preferredWidth: coverHeight * 2 / 3
            Layout.preferredHeight: coverHeight
            radius: Math.max(0, Appearance.radiusTile - root.inset)
            path: root.game.cover
            name: root.game.name
            decode: root.visible
        }
        ColumnLayout {
            id: captions
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Appearance.dp(2)
            UiText {
                Layout.fillWidth: true
                size: 14
                font.weight: Font.DemiBold
                text: root.game.name
                elide: Text.ElideRight
                wrapMode: Text.NoWrap
            }
            UiText {
                Layout.fillWidth: true
                size: 11
                color: root.playing ? Appearance.textOn(Appearance.surfaceFill(tracker.hovered ? 'raised' : 'card'), Appearance.success) : Appearance.muted
                elide: Text.ElideRight
                wrapMode: Text.NoWrap
                text: root.details
            }
        }
        RowLayout {
            id: actions
            Layout.fillWidth: !root.listMode
            spacing: Appearance.dp(3)
            UiButton {
                Layout.fillWidth: !root.listMode
                activeFocusOnTab: root.actionsOnTab
                quiet: true
                pill: true
                text: root.listMode && root.width >= Appearance.dp(420) ? L.t('Play', 'Jogar') : ''
                symbol: '▶'
                description: L.t('Play %1', 'Jogar %1').arg(root.game.name)
                enabled: root.launchable
                primary: enabled && (root.current || tracker.hovered || visualFocus)
                onClicked: root.api.call('game.launch', { id: root.game.id }, null)
            }
            UiButton {
                activeFocusOnTab: root.actionsOnTab
                quiet: true
                pill: true
                symbol: root.game.favorite ? '♥' : '♡'
                selected: root.game.favorite
                description: root.game.favorite ? L.t('Remove from favorites', 'Remover dos favoritos') : L.t('Add to favorites', 'Adicionar aos favoritos')
                Accessible.checkable: true
                Accessible.checked: selected
                onClicked: root.api.call('game.favorite', { id: root.game.id, favorite: !root.game.favorite }, null)
            }
            UiButton {
                id: moreButton
                activeFocusOnTab: root.actionsOnTab
                quiet: true
                pill: true
                symbol: '⋯'
                description: L.t('Actions for %1', 'Ações de %1').arg(root.game.name)
                onClicked: contextMenu.open()
                UiMenu {
                    id: contextMenu
                    y: moreButton.height
                    MenuItem { text: L.t('View details', 'Ver detalhes'); onTriggered: root.open() }
                    MenuItem { text: L.t('Play', 'Jogar'); enabled: root.launchable; onTriggered: root.api.call('game.launch', { id: root.game.id }, null) }
                    MenuItem {
                        text: root.game.favorite ? L.t('Remove from favorites', 'Remover dos favoritos') : L.t('Add to favorites', 'Adicionar aos favoritos')
                        onTriggered: root.api.call('game.favorite', { id: root.game.id, favorite: !root.game.favorite }, null)
                    }
                    MenuItem {
                        text: L.t('Open game folder', 'Abrir pasta do jogo')
                        enabled: !!(root.game.installDir || root.game.workdir)
                        onTriggered: root.api.call('fs.open', { path: root.game.installDir || root.game.workdir }, null)
                    }
                }
            }
        }
    }
}
