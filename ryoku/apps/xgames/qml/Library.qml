// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell

Item {
    id: root
    required property var api
    property string scope: 'library'
    property int collectionId: -1
    property string query: ''
    property string filter: 'all'
    property int selectedId: -1
    property bool populated: false
    property real gridOffset: 0
    property real listOffset: 0
    readonly property bool listMode: api.settings.view === 'list'
    readonly property string sort: api.settings.sort || 'name'
    readonly property var rows: root.select(api.games, query, filter, sort, scope, api.collections, collectionId)
    readonly property var filters: [
        { key: 'all', text: L.t('All games', 'Todos os jogos') },
        { key: 'installed', text: L.t('Installed', 'Instalados') },
        { key: 'steam', text: 'Steam' },
        { key: 'windows', text: 'Windows' },
        { key: 'linux', text: 'Linux' },
        { key: 'favorites', text: L.t('Favorites', 'Favoritos') }
    ]
    readonly property var sorts: [
        { key: 'name', text: L.t('Name', 'Nome') },
        { key: 'recent', text: L.t('Last played', 'Última execução') },
        { key: 'added', text: L.t('Date added', 'Data de adição') },
        { key: 'playtime', text: L.t('Playtime', 'Tempo de jogo') }
    ]
    signal openGame(int id)
    signal createGame()

    function normalize(value: string): string {
        return value.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLocaleLowerCase();
    }
    function select(games: var, search: string, filterKey: string, sortKey: string, page: string, groups: var, id: int): var {
        const text = normalize(search.trim());
        const collection = page === 'collection' ? new Set(groups.find(c => c.id === id)?.gameIds ?? []) : null;
        const result = [];
        for (const game of games) {
            if ((page === 'favorites' && !game.favorite) || (collection && !collection.has(game.id))) continue;
            if (text && !normalize(game.name).includes(text)) continue;
            if (filterKey === 'installed' && !game.installed || filterKey === 'steam' && game.source !== 'steam'
                || filterKey === 'windows' && game.platform !== 'windows' || filterKey === 'linux' && game.platform !== 'linux'
                || filterKey === 'favorites' && !game.favorite) continue;
            result.push(game);
        }
        const numberKey = { recent: 'lastPlayed', added: 'createdAt', playtime: 'playSeconds' }[sortKey];
        return result.sort((a, b) => (numberKey ? (b[numberKey] || 0) - (a[numberKey] || 0) : 0) || a.name.localeCompare(b.name) || a.id - b.id);
    }
    function focusSearch(): void { searchBox.forceActiveFocus(); searchBox.selectAll(); }
    function restoreFocus(): void { if (view.count) view.forceActiveFocus(); else searchBox.forceActiveFocus(); }
    function changeView(list: bool): void {
        if (list === listMode) return;
        if (listMode) listOffset = view.contentY; else gridOffset = view.contentY;
        api.call('settings.patch', { settings: { view: list ? 'list' : 'grid' } }, null);
    }
    function moveToStart(): void { view.positionViewAtBeginning(); }
    onScopeChanged: { gridOffset = 0; listOffset = 0; if (populated) Qt.callLater(moveToStart); }
    onFilterChanged: if (populated) Qt.callLater(moveToStart)
    onQueryChanged: if (populated) Qt.callLater(moveToStart)
    onListModeChanged: if (populated) Qt.callLater(() => { view.contentY = listMode ? listOffset : gridOffset; view.returnToBounds(); })
    Component.onCompleted: populated = true

    ColumnLayout {
        anchors.fill: parent
        spacing: Appearance.dp(12)
        UiSurface {
            id: tools
            Layout.fillWidth: true
            level: 'bar'
            readonly property int inset: Appearance.dp(10)
            implicitHeight: toolRows.implicitHeight + inset * 2

            ColumnLayout {
                id: toolRows
                anchors.fill: parent
                anchors.margins: tools.inset
                spacing: Appearance.dp(7)

                Flow {
                    id: browseActions
                    Layout.fillWidth: true
                    spacing: Appearance.dp(6)
                    readonly property real actionWidth: addButton.width + steamButton.width + restoreButton.width + spacing * 3
                    UiField {
                        id: searchBox
                        width: browseActions.width - browseActions.actionWidth >= Appearance.dp(200)
                            ? browseActions.width - browseActions.actionWidth : browseActions.width
                        height: Math.max(implicitHeight, addButton.height)
                        search: true
                        placeholderText: L.t('Search your library', 'Buscar na sua biblioteca')
                        onTextChanged: searchDelay.restart()
                        Keys.onEscapePressed: { clear(); root.query = ''; }
                    }
                    UiButton {
                        id: addButton
                        width: Math.min(implicitWidth, browseActions.width)
                        primary: true
                        pill: true
                        symbol: '+'
                        text: L.t('Add game', 'Adicionar jogo')
                        enabled: root.api.ready
                        onClicked: root.createGame()
                    }
                    UiButton {
                        id: steamButton
                        width: Math.min(implicitWidth, browseActions.width)
                        quiet: true
                        pill: true
                        text: L.t('Import Steam', 'Importar da Steam')
                        enabled: root.api.ready
                        onClicked: root.api.scan(true)
                    }
                    UiButton {
                        id: restoreButton
                        width: Math.min(implicitWidth, browseActions.width)
                        quiet: true
                        pill: true
                        symbol: '⋯'
                        description: L.t('Restore games removed from Steam imports', 'Restaurar jogos removidos da importação Steam')
                        enabled: root.api.ready
                        onClicked: root.api.call('library.removed', {}, (items, error) => {
                            if (error) root.api.showError(error);
                            else { removed.items = items; removed.open(); }
                        })
                    }
                }

                GridLayout {
                    id: toolGroups
                    Layout.fillWidth: true
                    columns: width >= Appearance.dp(420) + viewOptions.preferredWidth + columnSpacing ? 2 : 1
                    columnSpacing: Appearance.dp(8)
                    rowSpacing: Appearance.dp(5)

                    Flow {
                        id: filterChips
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignTop
                        spacing: Appearance.dp(4)
                        Repeater {
                            model: root.filters
                            UiButton {
                                required property var modelData
                                width: Math.min(implicitWidth, filterChips.width)
                                quiet: true
                                pill: true
                                text: modelData.text
                                selected: root.filter === modelData.key
                                Accessible.checkable: true
                                Accessible.checked: selected
                                onClicked: root.filter = modelData.key
                            }
                        }
                    }

                    Flow {
                        id: viewOptions
                        readonly property real controlsWidth: orderButton.width + gridButton.width + listButton.width + spacing * 3
                        readonly property real preferredWidth: countLabel.implicitWidth + orderButton.implicitWidth
                            + gridButton.implicitWidth + listButton.implicitWidth + spacing * 3
                        Layout.fillWidth: toolGroups.columns === 1
                        Layout.preferredWidth: preferredWidth
                        Layout.alignment: Qt.AlignTop
                        spacing: Appearance.dp(4)
                        UiText {
                            id: countLabel
                            width: viewOptions.width - viewOptions.controlsWidth >= implicitWidth
                                ? viewOptions.width - viewOptions.controlsWidth : viewOptions.width
                            height: Math.max(implicitHeight, orderButton.height)
                            verticalAlignment: Text.AlignVCenter
                            size: 13
                            quiet: true
                            text: root.rows.length === 1 ? L.t('1 game', '1 jogo') : L.t('%1 games', '%1 jogos').arg(root.rows.length)
                        }
                        UiButton {
                            id: orderButton
                            width: Math.min(implicitWidth, viewOptions.width)
                            quiet: true
                            pill: true
                            text: (root.sorts.find(item => item.key === root.sort) ?? root.sorts[0]).text + '  ▾'
                            description: L.t('Sort games', 'Ordenar jogos')
                            onClicked: orderMenu.open()
                            UiMenu {
                                id: orderMenu
                                y: orderButton.height
                                Repeater {
                                    model: root.sorts
                                    MenuItem {
                                        required property var modelData
                                        text: modelData.text
                                        checkable: true
                                        checked: root.sort === modelData.key
                                        onTriggered: root.api.call('settings.patch', { settings: { sort: modelData.key } }, null)
                                    }
                                }
                            }
                        }
                        UiButton {
                            id: gridButton
                            width: Math.min(implicitWidth, viewOptions.width)
                            quiet: true
                            pill: true
                            symbol: '▦'
                            description: L.t('Grid view', 'Ver em grade')
                            selected: !root.listMode
                            Accessible.checkable: true
                            Accessible.checked: selected
                            onClicked: root.changeView(false)
                        }
                        UiButton {
                            id: listButton
                            width: Math.min(implicitWidth, viewOptions.width)
                            quiet: true
                            pill: true
                            symbol: '☰'
                            description: L.t('List view', 'Ver em lista')
                            selected: root.listMode
                            Accessible.checkable: true
                            Accessible.checked: selected
                            onClicked: root.changeView(true)
                        }
                    }
                }
            }
        }
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            GridView {
                id: view
                anchors.fill: parent
                clip: true
                reuseItems: true
                visible: count > 0
                boundsBehavior: Flickable.StopAtBounds
                readonly property real gap: Appearance.dp(12)
                readonly property int columns: root.listMode ? 1 : Math.max(1, Math.floor((width + gap) / (Appearance.dp(root.api.settings.coverSize || 166) + gap)))
                cellWidth: Math.floor(width / columns)
                cellHeight: root.listMode ? Appearance.dp(78) + Math.max(0, Appearance.sp(32) - Appearance.dp(32))
                    : Math.round(Math.max(0, cellWidth - gap - Appearance.dp(16)) * 1.5 + Appearance.dp(112)
                        + Math.max(0, Appearance.sp(42) - Appearance.dp(42)))
                cacheBuffer: cellHeight
                model: ScriptModel { values: root.rows; objectProp: 'id' }
                keyNavigationEnabled: true
                activeFocusOnTab: count > 0
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                onCountChanged: {
                    const found = root.rows.findIndex(g => g.id === root.selectedId);
                    if (found >= 0) currentIndex = found;
                }
                onCurrentIndexChanged: if (currentIndex >= 0 && currentIndex < count) root.selectedId = root.rows[currentIndex].id
                Keys.onReturnPressed: if (currentIndex >= 0) root.openGame(root.rows[currentIndex].id)
                Keys.onEnterPressed: if (currentIndex >= 0) root.openGame(root.rows[currentIndex].id)
                delegate: GameCard {
                    required property var modelData
                    required property int index
                    width: view.cellWidth - view.gap
                    height: view.cellHeight - view.gap
                    game: root.rows[index] ?? modelData
                    api: root.api
                    listMode: root.listMode
                    current: view.currentIndex === index && view.activeFocus
                    onOpen: { view.currentIndex = index; root.openGame(game.id); }
                }
            }
            Flickable {
                id: emptyView
                anchors.fill: parent
                visible: root.rows.length === 0
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                contentWidth: width
                contentHeight: Math.max(height, emptyPanel.height)
                interactive: contentHeight > height
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                UiSurface {
                    id: emptyPanel
                    readonly property bool hasGames: root.api.games.length > 0
                    readonly property bool narrowed: root.query.trim() !== '' || root.filter !== 'all'
                    readonly property int inset: Appearance.dp(20)
                    level: 'card'
                    outlined: false
                    x: (emptyView.width - width) / 2
                    y: (emptyView.contentHeight - height) / 2
                    width: Math.min(emptyView.width, Appearance.dp(420))
                    height: emptyCopy.implicitHeight + inset * 2

                    ColumnLayout {
                        id: emptyCopy
                        anchors.fill: parent
                        anchors.margins: emptyPanel.inset
                        spacing: Appearance.dp(8)
                        UiText {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            size: 22
                            display: true
                            text: !root.api.ready ? L.t('Connecting to X Games…', 'Conectando ao X Games…')
                                : !emptyPanel.hasGames ? L.t('Your library is empty', 'Sua biblioteca está vazia')
                                : !emptyPanel.narrowed && root.scope === 'favorites' ? L.t('No favorites yet', 'Nenhum favorito ainda')
                                : !emptyPanel.narrowed && root.scope === 'collection' ? L.t('This collection is empty', 'Esta coleção está vazia')
                                : L.t('No games here', 'Nenhum jogo aqui')
                        }
                        UiText {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            quiet: true
                            visible: root.api.ready
                            text: !emptyPanel.hasGames
                                ? L.t('Import your installed Steam games or choose a game on your computer.', 'Importe os jogos instalados da Steam ou escolha um jogo do seu computador.')
                                : !emptyPanel.narrowed && root.scope === 'favorites'
                                ? L.t('Games marked as favorites appear here.', 'Os jogos marcados como favoritos aparecem aqui.')
                                : !emptyPanel.narrowed && root.scope === 'collection'
                                ? L.t('Games added to this collection appear here.', 'Os jogos adicionados a esta coleção aparecem aqui.')
                                : L.t('Try another search or filter.', 'Tente outra busca ou outro filtro.')
                        }
                        UiButton {
                            Layout.alignment: Qt.AlignHCenter
                            visible: root.api.ready && !emptyPanel.hasGames
                            primary: true
                            pill: true
                            text: L.t('Add a game', 'Adicionar um jogo')
                            onClicked: root.createGame()
                        }
                    }
                }
            }
        }
    }
    UiDialog {
        id: removed
        property var items: []
        title: L.t('Removed Steam games', 'Jogos removidos da Steam')
        anchors.centerIn: parent
        width: Math.min(root.width - Appearance.dp(16), Appearance.dp(420))
        modal: true
        standardButtons: Dialog.Close
        contentItem: ScrollView {
            implicitHeight: Math.min(Appearance.dp(280), restoreRows.implicitHeight)
            contentWidth: availableWidth
            ColumnLayout {
                id: restoreRows
                width: parent.width
                UiText {
                    Layout.fillWidth: true
                    visible: !removed.items.length
                    text: L.t('No Steam games were removed.', 'Nenhum jogo da Steam foi removido.')
                }
                Repeater {
                    model: removed.items
                    UiButton {
                        required property var modelData
                        Layout.fillWidth: true
                        quiet: true
                        text: L.t('Restore %1', 'Restaurar %1').arg(modelData.name)
                        onClicked: {
                            const id = modelData.steamId;
                            root.api.call('game.restore', { steamId: id }, (_, error) => {
                                if (error) root.api.showError(error);
                                else removed.items = removed.items.filter(game => game.steamId !== id);
                            });
                        }
                    }
                }
            }
        }
    }
    Timer { id: searchDelay; interval: 100; onTriggered: root.query = searchBox.text }
}
