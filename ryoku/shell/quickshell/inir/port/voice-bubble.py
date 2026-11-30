# SPDX-License-Identifier: GPL-3.0-only


def apply(payload, patch):
    patch("IrisConfigSchema.qml", [
        ('''            property JsonObject tools: JsonObject {
                property bool enable: false''', '''            property JsonObject voxtype: JsonObject {
                property bool enable: false
                property string place: "right"
                property real fx: 0.5
                property real fy: 0.5
            }
            property JsonObject tools: JsonObject {
                property bool enable: false'''),
    ], port_import=False)

    patch("pieces/IrisPieces.qml", [
        ('''        { id: "tools", label: "Timers",''', '''        { id: "voxtype", label: "Dictation", description: "Record speech and change your VoxType settings.", card: true,
            keywords: ["voice typing", "voxtype", "speech to text", "microphone", "dictation", "ditado", "voz"] },
        { id: "tools", label: "Timers",'''),
        ('''        if (id === "watching") return AnimeWatch.available''', '''        if (id === "voxtype") return IrisVoxtype.available
        if (id === "watching") return AnimeWatch.available'''),
        ('''    readonly property var dependencyHints: ({ watching: "Install ani-cli to search and watch anime from here." })''', '''    readonly property var dependencyHints: ({
        voxtype: "Install VoxType to use the Dictation bubble.",
        watching: "Install ani-cli to search and watch anime from here."
    })'''),
        ('''        case "workspaces": case "focus": return id.purple''',
         '''        case "workspaces": case "focus": case "voxtype": return id.purple'''),
        ('''        "awake", "nightLight", "capture", "power"]''', '''        "awake", "nightLight", "capture", "power", "voxtype"]'''),
        ('''        if (kind === "power") return "power_settings_new"''', '''        if (kind === "power") return "power_settings_new"
        if (kind === "voxtype") return "keyboard_voice"'''),
    ], port_import=False)

    patch("settings/IrisOptions.qml", [
        ('''        watching: { description: "The mark on the Continue bubble and its card.",''', '''        voxtype: { description: "The mark on the Dictation bubble when idle and its card.",
            glyphs: ["keyboard_voice", "mic", "graphic_eq", "voice_chat", "record_voice_over", "hearing"] },
        watching: { description: "The mark on the Continue bubble and its card.",'''),
    ], port_import=False)

    patch("edit/IrisPieceLibrary.qml", [
        ('''        return Config.options?.iris?.bubbles?.extras?.[id]?.enable ?? false''',
         '''        return IrisPieces.extraEnabled(id)'''),
        ('''        Config.setNestedValue("iris.bubbles.extras." + id + ".enable", !root.isOn(id))''',
         '''        IrisPieces.writeExtraPlacement(id, !root.isOn(id), IrisPieces.extraPlace(id), {})'''),
        ('''        if (chosen.length > 0) return chosen''', '''        if (chosen.length > 0) return chosen
        if (kind === "voxtype") return IrisPieces.defaultGlyph(kind)'''),
    ], port_import=False)

    patch("components/IrisBubbleFace.qml", [
        ('''                keyboard: keyboardBody, wallpaper: wallpaperBody''',
         '''                keyboard: keyboardBody, wallpaper: wallpaperBody, voxtype: voxtypeBody'''),
        ('''        Component {
            id: keyboardBody''', '''        Component {
            id: voxtypeBody
            Item {
                Glyph {
                    anchors.centerIn: parent
                    text: IrisPieces.glyphOf("voxtype", "")
                    iconSize: 18 * root.d
                    color: root.design === "outline" ? root.kindTint : root.ink
                }
            }
        }
        Component {
            id: keyboardBody'''),
        ('''        : root.kind === "mic" ? Translation.tr("Microphone")''', '''        : root.kind === "mic" ? Translation.tr("Microphone")
        : root.kind === "voxtype" ? Translation.tr("Dictation")'''),
    ], port_import=False)

    patch("bar/IrisIsland.qml", [
        ('''        if (root.opensCards && root.cardKinds.includes(kind) && part) {''',
         '''        if ((kind === "voxtype" || root.opensCards) && root.cardKinds.includes(kind) && part) {'''),
    ], port_import=False)

    patch("stage/IrisStage.qml", [
        ('''        if ((workspaceCard || (kind !== "workspaces" && root.opensCards && IrisPieces.cardIds.includes(kind)))''',
         '''        if ((kind === "voxtype" || workspaceCard || (kind !== "workspaces" && root.opensCards && IrisPieces.cardIds.includes(kind)))'''),
        ('''        updates: "deployed_code_update" })''',
         '''        updates: "deployed_code_update", voxtype: IrisPieces.glyphOf("voxtype", "") })'''),
    ], port_import=False)

    patch("stage/IrisCardContent.qml", [
        ('''        case "mic": return IrisStyle.identity.orange''', '''        case "mic": return IrisStyle.identity.orange
        case "voxtype": return IrisPieces.tintOf("voxtype")'''),
        ('''            case "mic": return micCard''', '''            case "mic": return micCard
            case "voxtype": return voxtypeCard'''),
        ('''    Component {
        id: micCard''', '''    Component {
        id: voxtypeCard
        IrisVoxtypeBubble {
            contentActive: root.contentActive
            plateRadius: root.plateRadius
            onNavigate: root.close()
        }
    }
    Component {
        id: micCard'''),
    ], port_import=False)
