import QtQuick
import QtQuick.Controls
import qs.services
import qs.modules.iris.prism.controls
import qs.modules.iris.prism.core
import qs.modules.iris.prism.model

Column {
    id: root
    required property string category
    signal reveal(Item item)

    readonly property var pages: PrismModel.inGroup(category)
    readonly property bool current: pages.some(page => page.pageId === PrismState.page)
    property bool pinnedOpen: false
    property bool currentCollapsed: false
    readonly property bool expanded: current ? !currentCollapsed : pinnedOpen
    onCurrentChanged: currentCollapsed = false
    spacing: PrismTheme.dp(3)

    AbstractButton {
        id: categoryButton
        width: root.width - PrismTheme.dp(12)
        text: Translation.tr(root.category)
        implicitHeight: Math.max(PrismTheme.dp(34), caption.implicitHeight + PrismTheme.dp(10))
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        Accessible.name: text
        Accessible.expandable: true
        Accessible.expanded: root.expanded
        onClicked: {
            if (root.current) root.currentCollapsed = !root.currentCollapsed
            else root.pinnedOpen = !root.pinnedOpen
        }
        onActiveFocusChanged: if (activeFocus) root.reveal(categoryButton)

        background: Rectangle {
            radius: PrismTheme.dp(9)
            color: categoryButton.down ? PrismTheme.fillPress
                : categoryButton.hovered || categoryButton.visualFocus ? PrismTheme.fillHover : PrismTheme.fill
            border.width: categoryButton.visualFocus ? 1 : 0
            border.color: PrismTheme.accent
            Behavior on color { ColorAnimation { duration: PrismTheme.ms(160) } }
        }
        contentItem: Item {
            PrismGlyph {
                id: arrow
                anchors.left: parent.left
                anchors.leftMargin: PrismTheme.dp(7)
                anchors.verticalCenter: parent.verticalCenter
                text: "chevron_right"
                rotation: root.expanded ? 90 : 0
                iconSize: PrismTheme.dp(16)
                color: root.current ? PrismTheme.accentInk : PrismTheme.ink2
                Behavior on rotation { NumberAnimation { duration: PrismTheme.ms(180); easing.type: Easing.OutCubic } }
            }
            PrismText {
                id: caption
                anchors.left: arrow.right
                anchors.leftMargin: PrismTheme.dp(6)
                anchors.right: parent.right
                anchors.rightMargin: PrismTheme.dp(8)
                anchors.verticalCenter: parent.verticalCenter
                text: categoryButton.text
                wrapMode: Text.Wrap
                color: root.current ? PrismTheme.accentInk : PrismTheme.ink
                font.pixelSize: PrismTheme.small
                font.weight: Font.DemiBold
            }
        }
    }

    Repeater {
        model: root.expanded ? root.pages : []
        delegate: PrismNavItem {
            id: link
            required property var modelData
            width: root.width
            glyph: modelData.glyph
            text: Translation.tr(modelData.name)
            current: !PrismState.searching && PrismState.page === modelData.pageId
            onClicked: PrismState.go(modelData.pageId)
            onActiveFocusChanged: if (activeFocus) root.reveal(link)
            onCurrentChanged: if (current) root.reveal(link)
            Component.onCompleted: if (current) root.reveal(link)
        }
    }
    Item { width: 1; height: PrismTheme.dp(5) }
}
