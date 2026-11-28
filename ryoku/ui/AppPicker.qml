import QtQuick
import QtQuick.Controls
import Ryoku.Ui.Singletons

// Caller-supplied application list. Command mode also accepts free text;
// desktop mode emits the selected desktop ID and never offers command entry.
Rectangle {
    id: pick

    property string title: I18n.tr("App")
    property string filterPlaceholder: I18n.tr("Filter apps\u2026")
    property bool motionEnabled: true
    property var apps: []          // [{ name, cmd }] or [{ name, desktopId, iconSource }]
    property string current: ""    // current command or desktop ID
    property bool desktopMode: false
    property bool showDesktopId: true
    signal picked(string cmd)
    signal dismissed()

    width: 380
    height: 460
    radius: Tokens.radius
    color: Tokens.paperLift
    border.width: Tokens.border
    border.color: Tokens.lineStrong

    function open() { q.text = ""; listF.currentIndex = 0; q.forceActiveFocus(); }

    function appValue(app): string { return String((pick.desktopMode ? app.desktopId : app.cmd) ?? "") }

    readonly property var shown: {
        var f = ("" + q.text).toLowerCase().trim();
        if (f === "")
            return pick.apps || [];
        return (pick.apps || []).filter(function (a) {
            return ("" + a.name).toLowerCase().indexOf(f) >= 0
                || pick.appValue(a).toLowerCase().indexOf(f) >= 0;
        });
    }

    // header: title + match count.
    Item {
        id: hdr
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Tokens.s3 }
        height: Math.max(headerLabel.implicitHeight, headerCount.implicitHeight)
        Text {
            id: headerLabel
            anchors { left: parent.left; right: headerCount.left; rightMargin: Tokens.s2; verticalCenter: parent.verticalCenter }
            elide: Text.ElideRight
            text: pick.title.toUpperCase(); color: Tokens.ink
            font.family: Tokens.ui; font.pixelSize: 10; font.weight: Font.Medium
            font.letterSpacing: Tokens.trackLabel
        }
        Text {
            id: headerCount
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            text: pick.shown.length + " / " + (pick.apps ? pick.apps.length : 0)
            color: Tokens.inkFaint; font.family: Tokens.mono; font.pixelSize: 9
        }
    }

    // filter: the interface for a long app list; Enter takes the top match.
    Rectangle {
        id: filt
        anchors { left: parent.left; right: parent.right; top: hdr.bottom }
        anchors.leftMargin: Tokens.s3; anchors.rightMargin: Tokens.s3; anchors.topMargin: Tokens.s2
        height: 30; color: "transparent"; radius: Tokens.radius
        border.width: q.activeFocus ? 2 : Tokens.border
        border.color: q.activeFocus ? Tokens.ink : Tokens.line
        TextInput {
            id: q
            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
            verticalAlignment: Text.AlignVCenter
            color: Tokens.ink; font.family: Tokens.ui; font.pixelSize: 12
            selectByMouse: true
            onTextChanged: listF.currentIndex = 0
            Keys.onUpPressed: event => {
                event.accepted = pick.desktopMode;
                if (event.accepted) listF.currentIndex = Math.max(0, listF.currentIndex - 1);
            }
            Keys.onDownPressed: event => {
                event.accepted = pick.desktopMode;
                if (event.accepted) listF.currentIndex = Math.min(listF.count - 1, listF.currentIndex + 1);
            }
            Keys.onReturnPressed: {
                const entries = pick.shown;
                if (!entries.length) return;
                const index = pick.desktopMode ? Math.max(0, Math.min(listF.currentIndex, entries.length - 1)) : 0;
                pick.picked(pick.appValue(entries[index]));
            }
            Keys.onEscapePressed: pick.dismissed()
            Text {
                anchors.fill: parent; visible: q.text === ""
                text: pick.filterPlaceholder; color: Tokens.inkMuted; font: q.font
                verticalAlignment: Text.AlignVCenter
            }
        }
    }

    // custom command: pinned to the bottom for anything the list does not offer.
    Rectangle {
        id: custom
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        anchors.leftMargin: Tokens.s3; anchors.rightMargin: Tokens.s3; anchors.bottomMargin: Tokens.s3
        visible: !pick.desktopMode
        height: 30; color: "transparent"; radius: Tokens.radius
        border.width: cq.activeFocus ? 2 : Tokens.border
        border.color: cq.activeFocus ? Tokens.ink : Tokens.line
        TextInput {
            id: cq
            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
            verticalAlignment: Text.AlignVCenter
            color: Tokens.ink; font.family: Tokens.mono; font.pixelSize: 12
            selectByMouse: true
            Keys.onReturnPressed: if (("" + cq.text).trim()) pick.picked(("" + cq.text).trim())
            Keys.onEscapePressed: pick.dismissed()
            Text {
                anchors.fill: parent; visible: cq.text === ""
                text: I18n.tr("or type any command\u2026"); color: Tokens.inkMuted; font: cq.font
                verticalAlignment: Text.AlignVCenter
            }
        }
    }

    // Keep the picker responsive for long desktop-entry catalogs.
    ListView {
        id: listF
        anchors { left: parent.left; right: parent.right; top: filt.bottom }
        anchors.bottom: pick.desktopMode ? parent.bottom : custom.top
        anchors.leftMargin: Tokens.s3; anchors.rightMargin: Tokens.s3
        anchors.topMargin: Tokens.s2; anchors.bottomMargin: Tokens.s2
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { contentItem: Rectangle { implicitWidth: 3; color: Tokens.line } }
        model: pick.shown
        delegate: Rectangle {
            id: appRow
            required property var modelData
            readonly property bool sel: pick.current === pick.appValue(appRow.modelData)
            readonly property bool highlighted: arh.hovered || (pick.desktopMode && appRow.ListView.isCurrentItem)
            width: listF.width; height: 34
            color: highlighted ? Tokens.bone : "transparent"
            Behavior on color { ColorAnimation { duration: pick.motionEnabled ? 70 : 0 } }
            Image {
                id: appIcon
                anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                width: visible ? 22 : 0
                height: width
                visible: pick.desktopMode
                source: pick.desktopMode ? appRow.modelData.iconSource : ""
                sourceSize.width: 22
                sourceSize.height: 22
                fillMode: Image.PreserveAspectFit
            }
            Column {
                anchors { left: appIcon.right; leftMargin: appIcon.visible ? 8 : 0; right: selMark.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                spacing: 1
                Text {
                    width: parent.width
                    text: appRow.modelData.name
                    color: appRow.highlighted ? Tokens.inkOnBone : (appRow.sel ? Tokens.ink : Tokens.inkDim)
                    font.family: Tokens.ui; font.pixelSize: 12; elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    visible: !pick.desktopMode || pick.showDesktopId
                    text: pick.appValue(appRow.modelData)
                    color: appRow.highlighted ? Tokens.inkOnBone : Tokens.inkFaint
                    font.family: Tokens.mono; font.pixelSize: 9; elide: Text.ElideRight
                }
            }
            Text {
                id: selMark
                anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                visible: appRow.sel
                text: "\u25CF"; color: appRow.highlighted ? Tokens.inkOnBone : Tokens.ink; font.pixelSize: 7
            }
            HoverHandler { id: arh; cursorShape: Qt.PointingHandCursor }
            TapHandler { onTapped: pick.picked(pick.appValue(appRow.modelData)) }
        }
    }
}
