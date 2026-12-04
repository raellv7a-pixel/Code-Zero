import QtQuick

Text {
    id: label
    readonly property var t: theme.tokens
    property real size: 13
    property bool secondary: false
    property bool numeric: false
    property bool display: false
    color: secondary ? t.muted : t.railInk
    font.family: display ? t.fontDisplay : numeric ? t.fontMono : t.fontUi
    font.pixelSize: Math.round(size * t.scale)
    textFormat: Text.PlainText
    elide: wrapMode === Text.NoWrap ? Text.ElideRight : Text.ElideNone
}
