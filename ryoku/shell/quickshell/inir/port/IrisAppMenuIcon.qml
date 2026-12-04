// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound

import QtQuick
import qs.modules.iris.style
import "XLiquid" as Brand

Item {
    id: icon
    property var entry: null
    property string desktopId: entry?.id ?? ""
    property Component fallback: standardIcon
    readonly property bool ready: branded ? artwork.status === Loader.Ready : artwork.item?.status === Image.Ready

    // Match desktop IDs, not names or icon aliases, so other launchers stay unchanged.
    readonly property bool branded: {
        const id = desktopId.replace(/\.desktop$/, "")
        return id === "dev.codezero.XWriter" || id === "dev.codezero.XGames"
            || id === "rashin-app" || id === "ryotunes"
    }

    Loader {
        id: artwork
        anchors.fill: parent
        sourceComponent: icon.branded ? brandIcon : icon.fallback
    }

    Component {
        id: brandIcon
        Brand.XLiquidIcon {
            accent: IrisStyle.accent
            liquid: IrisStyle.glassy
        }
    }

    Component {
        id: standardIcon
        Image {
            source: icon.entry ? IrisAppMenuStore.icon(icon.entry) : ""
            sourceSize.width: Math.round(width)
            sourceSize.height: Math.round(height)
            fillMode: Image.PreserveAspectFit
            asynchronous: true
        }
    }
}
