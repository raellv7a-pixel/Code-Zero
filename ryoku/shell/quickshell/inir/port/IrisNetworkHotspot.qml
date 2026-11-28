pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.modules.iris.prism.core
import Ryoku.Ui as Ui

ColumnLayout {
    property var spec: null
    spacing: PrismTheme.dp(12)

    Ui.HotspotPanel { Layout.fillWidth: true }
    IrisHotspotFirewall { Layout.fillWidth: true }
}
