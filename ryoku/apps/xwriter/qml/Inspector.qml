import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

Rectangle {
    id: pane
    readonly property var t: theme.tokens
    property string page: "stats"
    readonly property int gap: Math.round(13 * t.density)
    readonly property bool hasSelection: (writer.selectionStats?.characters ?? 0) > 0
    readonly property var counts: hasSelection ? writer.selectionStats : writer.stats
    signal versionRequested(var revision)
    signal metadataRequested()
    signal findRequested()
    color: t.rail
    Rectangle { height: parent.height; width: 1; color: pane.t.line }

    function duration(seconds) {
        const s = Math.max(0, Math.floor(seconds || 0))
        if (s >= 3600) return qsTr("%1h %2m").arg(Math.floor(s / 3600)).arg(Math.floor(s / 60) % 60)
        if (s >= 60) return qsTr("%1m %2s").arg(Math.floor(s / 60)).arg(s % 60)
        return qsTr("%1s").arg(s)
    }
    function localDate(value) {
        if (!value) return ""
        const day = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value)
        if (day) return Qt.formatDate(new Date(+day[1], +day[2] - 1, +day[3]), "dd/MM/yyyy")
        const date = new Date(value)
        return Number.isNaN(date.getTime()) ? String(value) : Qt.formatDateTime(date, "dd/MM/yyyy HH:mm")
    }
    function goal(value, target) {
        return target > 0 ? qsTr("%1 / %2").arg(value).arg(target) : String(value)
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: pane.gap
        spacing: Math.round(10 * pane.t.density)
        PrismLabel { text: qsTr("Writing tools"); size: 18; font.weight: Font.DemiBold; Layout.topMargin: 8; Layout.fillWidth: true }
        RowLayout {
            Layout.fillWidth: true
            spacing: 2
            PrismButton { text: qsTr("Stats"); horizontalInset: 5; Accessible.selectable: true; selected: pane.page === "stats"; Layout.fillWidth: true; onClicked: pane.page = "stats" }
            PrismButton { text: qsTr("History"); horizontalInset: 5; Accessible.selectable: true; selected: pane.page === "history"; Layout.fillWidth: true; onClicked: pane.page = "history" }
            PrismButton { text: qsTr("Tools"); horizontalInset: 5; Accessible.selectable: true; selected: pane.page === "tools"; Layout.fillWidth: true; onClicked: pane.page = "tools" }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: pane.t.line }
        PrismScrollView {
            id: inspectorScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            ColumnLayout {
                width: inspectorScroll.availableWidth
                spacing: Math.round(10 * pane.t.density)
                ColumnLayout {
                    visible: pane.page === "stats"
                    Layout.fillWidth: true
                    spacing: Math.round(8 * pane.t.density)
                    PrismLabel { text: pane.hasSelection ? qsTr("SELECTION") : qsTr("DOCUMENT"); size: 10; secondary: true; font.letterSpacing: 1.2 }
                    PrismLabel {
                        visible: writer.settings.stats ?? true
                        text: qsTr("%1 words").arg(pane.counts?.words ?? 0)
                        size: 23; font.weight: Font.DemiBold; Layout.fillWidth: true
                    }
                    Repeater {
                        model: [ { key: "letters", label: qsTr("Letters") }, { key: "characters", label: qsTr("Characters") },
                            { key: "nonspace", label: qsTr("Without spaces") }, { key: "paragraphs", label: qsTr("Paragraphs") },
                            { key: "sentences", label: qsTr("Sentences") }, { key: "lines", label: qsTr("Lines") },
                            { key: "unique", label: qsTr("Unique words") }, { key: "quietSeconds", label: qsTr("Reading time"), time: true },
                            { key: "aloudSeconds", label: qsTr("Reading aloud"), time: true } ]
                        delegate: RowLayout {
                            required property var modelData
                            visible: writer.settings.stats ?? true
                            Layout.fillWidth: true
                            PrismLabel { text: modelData.label; secondary: true; Layout.fillWidth: true }
                            PrismLabel { text: modelData.time ? pane.duration(pane.counts?.[modelData.key]) : String(pane.counts?.[modelData.key] ?? 0); numeric: true; size: 12 }
                        }
                    }
                    PrismLabel {
                        visible: !(writer.settings.stats ?? true)
                        text: qsTr("Text statistics are hidden. Enable them in Settings.")
                        secondary: true; Layout.fillWidth: true; wrapMode: Text.WordWrap
                    }
                    PrismLabel {
                        visible: !pane.hasSelection && writer.settings.stats && !!writer.stats.created
                        text: qsTr("Created · %1").arg(pane.localDate(writer.stats.created))
                        secondary: true; Layout.fillWidth: true; wrapMode: Text.WordWrap
                    }
                    PrismLabel {
                        visible: !pane.hasSelection && writer.settings.stats && !!writer.stats.modified
                        text: qsTr("Edited · %1").arg(pane.localDate(writer.stats.modified))
                        secondary: true; Layout.fillWidth: true; wrapMode: Text.WordWrap
                    }
                    Rectangle { Layout.fillWidth: true; Layout.topMargin: 4; implicitHeight: 1; color: pane.t.line }
                    PrismLabel { text: qsTr("WRITING SESSION"); size: 10; secondary: true; font.letterSpacing: 1.2 }
                    ColumnLayout {
                        id: session
                        visible: writer.settings.track ?? false
                        Layout.fillWidth: true
                        readonly property var info: writer.productivity ?? ({})
                        PrismLabel { text: qsTr("Today · %1").arg(pane.duration(session.info.todaySeconds)); Layout.fillWidth: true }
                        PrismLabel { text: qsTr("Current session · %1").arg(pane.duration(session.info.activeSeconds)); Layout.fillWidth: true }
                        PrismLabel { text: qsTr("Total for this document · %1").arg(pane.duration(session.info.accumulatedSeconds)); Layout.fillWidth: true; wrapMode: Text.WordWrap }
                        PrismLabel { text: qsTr("%1 typed words/min").arg(Number(session.info.wordsPerMinute ?? 0).toLocaleString(Qt.locale(), "f", 1)); secondary: true; Layout.fillWidth: true }
                        PrismLabel { text: qsTr("Words added today: %1").arg(pane.goal(session.info.todayWords ?? 0, writer.settings.goalDaily)); Layout.fillWidth: true; wrapMode: Text.WordWrap }
                        PrismLabel {
                            visible: (writer.settings.goalWords ?? 0) > 0
                            text: qsTr("Document goal · %1").arg(pane.goal(writer.stats?.words ?? 0, writer.settings.goalWords))
                            secondary: true; Layout.fillWidth: true; wrapMode: Text.WordWrap
                        }
                        PrismLabel {
                            visible: (writer.settings.goalMinutes ?? 0) > 0
                            text: qsTr("Daily time goal · %1 min").arg(pane.goal(Math.floor((session.info.todaySeconds ?? 0) / 60), writer.settings.goalMinutes))
                            secondary: true; Layout.fillWidth: true; wrapMode: Text.WordWrap
                        }
                        PrismButton {
                            text: session.info.paused ? qsTr("Resume tracking") : qsTr("Pause tracking")
                            onClicked: writer.setting("paused", !session.info.paused)
                        }
                    }
                    PrismLabel {
                        visible: !session.visible
                        text: qsTr("Enable writing activity in Settings to see sessions and daily goals.")
                        secondary: true; Layout.fillWidth: true; wrapMode: Text.WordWrap
                    }
                }
                ColumnLayout {
                    visible: pane.page === "history"
                    Layout.fillWidth: true
                    spacing: 4
                    PrismLabel { text: qsTr("DOCUMENT VERSIONS"); size: 10; secondary: true; font.letterSpacing: 1.2 }
                    PrismLabel {
                        visible: !(writer.versions?.length ?? 0)
                        text: qsTr("Saved versions will appear here. Restoring a version opens it as an edit, without overwriting the current file.")
                        secondary: true; Layout.fillWidth: true; wrapMode: Text.WordWrap
                    }
                    Repeater {
                        model: writer.versions
                        delegate: PrismButton {
                            required property var modelData
                            Layout.fillWidth: true
                            text: qsTr("%1 · %2 words").arg(pane.localDate(modelData.date)).arg(modelData.words)
                            tone: "nav"
                            onClicked: pane.versionRequested(modelData)
                        }
                    }
                    PrismLabel { text: qsTr("RECENT ACTIVITY"); size: 10; secondary: true; font.letterSpacing: 1.2; Layout.topMargin: 12 }
                    PrismLabel {
                        visible: !(writer.productivity?.history?.length ?? 0)
                        text: qsTr("No recorded writing activity."); secondary: true; Layout.fillWidth: true; wrapMode: Text.WordWrap
                    }
                    Repeater {
                        model: writer.productivity?.history ?? []
                        delegate: PrismLabel {
                            required property var modelData
                            text: qsTr("%1 · %2 · %3 new words").arg(pane.localDate(modelData.date)).arg(pane.duration(modelData.activeSeconds)).arg(modelData.typedWords ?? 0)
                            secondary: true; Layout.fillWidth: true; wrapMode: Text.WordWrap
                        }
                    }
                }
                ColumnLayout {
                    visible: pane.page === "tools"
                    Layout.fillWidth: true
                    spacing: 6
                    PrismButton { text: qsTr("Find and replace…"); tone: "nav"; Layout.fillWidth: true; onClicked: pane.findRequested() }
                    PrismButton { text: qsTr("Title, collection and tags…"); tone: "nav"; Layout.fillWidth: true; enabled: writer.id.length > 0 && !writer.noteId; onClicked: pane.metadataRequested() }
                    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: pane.t.line }
                    PrismLabel { text: qsTr("LOCAL PROOFREADING"); size: 10; secondary: true; font.letterSpacing: 1.2 }
                    PrismLabel {
                        text: !writer.settings.spell ? qsTr("Enable spelling in Settings to review text with a local dictionary.")
                            : !writer.spellAvailable ? qsTr("No local dictionary is installed for the selected language.")
                            : qsTr("Right-click a word for suggestions or to add it to your dictionary.")
                        secondary: true; Layout.fillWidth: true; wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }
}
