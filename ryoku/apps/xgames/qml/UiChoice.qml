// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

ComboBox {
    id: choice
    Layout.fillWidth: true
    textRole: 'label'
    valueRole: 'value'
    font.family: Appearance.fontUi
    font.pixelSize: Appearance.sp(13)
    hoverEnabled: true
    leftPadding: Appearance.dp(mirrored ? 28 : 12)
    rightPadding: Appearance.dp(mirrored ? 12 : 28)
    implicitHeight: Math.max(Appearance.dp(36), implicitContentHeight + topPadding + bottomPadding)

    contentItem: Text {
        text: choice.displayText
        textFormat: Text.PlainText
        font: choice.font
        color: choice.enabled ? Appearance.ink : Appearance.muted
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
    indicator: Text {
        x: choice.mirrored ? Appearance.dp(10) : choice.width - width - Appearance.dp(10)
        y: (choice.height - height) / 2
        text: choice.down ? '▴' : '▾'
        font.pixelSize: Appearance.sp(14)
        color: Appearance.muted
    }
    background: UiSurface {
        level: 'raised'
        radius: Appearance.radiusControl
        emphasized: choice.hovered || choice.down
        focusRing: choice.activeFocus
        flat: true
    }
    delegate: ItemDelegate {
        id: option
        required property int index
        width: ListView.view?.width ?? choice.width
        text: choice.textAt(index)
        font: choice.font
        highlighted: choice.highlightedIndex === index
        palette.text: Appearance.ink
        palette.highlightedText: Appearance.primaryInk
        background: Rectangle {
            radius: Appearance.radiusControl
            color: option.highlighted ? Appearance.primary : option.hovered ? Appearance.hover : 'transparent'
        }
    }
    popup: Popup {
        y: choice.height + Appearance.dp(3)
        width: choice.width
        padding: Appearance.dp(5)
        implicitHeight: Math.min(contentItem.implicitHeight + verticalPadding, Appearance.dp(270))
        contentItem: ListView {
            clip: true
            implicitHeight: contentHeight
            model: choice.popup.visible ? choice.delegateModel : null
            currentIndex: choice.highlightedIndex
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        }
        background: UiSurface { level: 'popup'; radius: Appearance.radiusTile }
        enter: Transition {
            NumberAnimation { property: 'opacity'; from: 0; to: 1; duration: Appearance.feedbackMs; easing.type: Easing.Bezier; easing.bezierCurve: Appearance.revealCurve }
        }
    }
}
