// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick

Text {
    property int size: 14
    property bool quiet: false
    property bool display: false
    color: quiet ? Appearance.muted : Appearance.ink
    font.family: display ? Appearance.fontDisplay : Appearance.fontUi
    font.pixelSize: Appearance.sp(size)
    font.weight: display ? Font.DemiBold : Font.Normal
    wrapMode: Text.Wrap
}
