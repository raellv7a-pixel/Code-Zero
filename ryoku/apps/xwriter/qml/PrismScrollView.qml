import QtQuick
import QtQuick.Controls.Basic

ScrollView {
    id: control
    readonly property Item focusedItem: Window.window?.activeFocusItem ?? null
    clip: true
    contentWidth: availableWidth
    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

    onFocusedItemChanged: {
        const flick = control.contentItem
        const item = control.focusedItem
        if (!item || !flick) return

        const content = flick.contentItem
        let ancestor = item.parent
        while (ancestor && ancestor !== content)
            ancestor = ancestor.parent
        if (!ancestor) return

        const bounds = item.mapToItem(content, 0, 0, item.width, item.height)
        const top = flick.contentY
        const bottom = top + flick.height
        if (bounds.y >= top && bounds.y + bounds.height <= bottom) return

        const target = bounds.y < top || bounds.height > flick.height ? bounds.y
            : bounds.y + bounds.height - flick.height
        flick.contentY = Math.max(flick.originY, Math.min(target, flick.originY + flick.contentHeight - flick.height))
    }
}
