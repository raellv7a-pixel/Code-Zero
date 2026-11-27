pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import qs.services
import qs.modules.iris.components
import qs.modules.iris.style
import "Format.js" as Fmt

ColumnLayout {
    id: root

    property var history: []
    property string seriesKey: ""
    property int seconds: 60
    property bool compact: false
    property int plotHeight: compact ? 26 : 86
    property bool fractional: true
    property color tint: IrisStyle.accent
    property color secondary: IrisStyle.secondaryAccent
    property string firstLabel: Translation.tr("Usage")
    property string secondLabel: ""
    property var held: null
    readonly property var points: root.held ?? root.history
    readonly property real d: IrisStyle.density
    readonly property real end: root.points.length ? root.points[root.points.length - 1].at : 0
    readonly property real start: root.end - root.seconds * 1000
    readonly property real ceiling: {
        if (root.fractional) return 1
        let peak = 1
        for (const p of root.points) peak = Math.max(peak, p.a ?? 0, p.b ?? 0)
        return peak
    }
    readonly property bool hasData: root.points.some(p => p.at >= root.start && (p.a !== null || p.b !== null))
    readonly property var focused: {
        if (root.compact || !hover.hovered || !root.hasData || plot.width <= 0) return null
        const wanted = root.start + (root.end - root.start) * hover.point.position.x / plot.width
        let nearest = null, distance = Infinity
        for (const p of root.points) {
            if (p.at < root.start || (p.a === null && p.b === null)) continue
            const delta = Math.abs(p.at - wanted)
            if (delta < distance) { nearest = p; distance = delta }
        }
        return distance <= 6000 ? nearest : null
    }

    onSeriesKeyChanged: root.held = null
    spacing: Math.round(4 * root.d)

    function reading(value: var): string {
        return root.fractional ? Fmt.percent(value) : Fmt.rate(value)
    }
    function formatPoint(point: var): string {
        return Qt.formatTime(new Date(point.at), "hh:mm:ss") + "  ·  " + root.reading(point.a)
            + (root.secondLabel.length ? "  /  " + root.reading(point.b) : "")
    }
    function trace(key: string, area: bool): string {
        let path = "", open = false, beginX = 0, lastX = 0, lastTime = 0
        for (const p of root.points) {
            const value = p[key]
            if (p.at < root.start || value === null || (open && p.at - lastTime > 8000)) {
                if (open && area) path += " L " + lastX + " " + plot.height + " H " + beginX + " Z"
                open = false
                if (p.at < root.start || value === null) continue
            }
            const x = plot.px(p.at), y = plot.py(value)
            if (!open) { beginX = x; path += " M " + x + " " + y + " h 0.01" }
            else path += " L " + x + " " + y
            open = true
            lastX = x
            lastTime = p.at
        }
        if (open && area) path += " L " + lastX + " " + plot.height + " H " + beginX + " Z"
        return path
    }

    RowLayout {
        Layout.fillWidth: true
        visible: !root.compact
        spacing: Math.round(5 * root.d)
        IrisText {
            role: IrisText.Meta
            text: root.firstLabel
            color: root.tint
        }
        IrisText {
            role: IrisText.Meta
            visible: root.secondLabel.length > 0
            text: root.secondLabel
            color: root.secondary
        }
        Item { Layout.fillWidth: true }
        IrisText {
            role: IrisText.Meta
            text: Translation.tr("Last %1 s").arg(root.seconds)
        }
        IrisIconButton {
            implicitWidth: Math.round(26 * root.d)
            implicitHeight: implicitWidth
            iconSize: Math.round(16 * root.d)
            materialIcon: root.held === null ? "pause" : "play_arrow"
            selected: root.held !== null
            enabled: root.hasData
            Accessible.name: root.held === null ? Translation.tr("Pause graph") : Translation.tr("Resume graph")
            onClicked: root.held = root.held === null ? root.history : null
        }
    }
    Item {
        id: plot
        Layout.fillWidth: true
        implicitHeight: Math.round(root.plotHeight * root.d)
        clip: true

        function px(time: real): real { return Math.max(0, width - 2) * (time - root.start) / (root.seconds * 1000) + 1 }
        function py(value: real): real { return 2 + Math.max(0, height - 4) * (1 - Math.min(1, value / root.ceiling)) }

        Repeater {
            model: root.compact ? 1 : 3
            Rectangle {
                required property int index
                width: plot.width
                height: 1
                y: (plot.height - height) * (root.compact ? 1 : index / 2)
                color: IrisStyle.fill
            }
        }
        Shape {
            anchors.fill: parent
            visible: root.hasData
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeWidth: -1
                fillColor: IrisStyle.tintFill(root.tint)
                PathSvg { path: root.trace("a", true) }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: root.tint
                strokeWidth: Math.max(1, (root.compact ? 1 : 1.7) * root.d)
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.trace("a", false) }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: root.secondary
                strokeWidth: Math.max(1, (root.compact ? 1 : 1.7) * root.d)
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.secondLabel.length ? root.trace("b", false) : "" }
            }
        }
        HoverHandler { id: hover; enabled: !root.compact }
        Rectangle {
            visible: root.focused !== null
            x: plot.px(root.focused?.at ?? root.end)
            width: 1
            height: plot.height
            color: IrisStyle.textTertiary
        }
        Repeater {
            model: root.compact ? [] : ["a", "b"]
            Rectangle {
                required property string modelData
                readonly property var value: root.focused?.[modelData] ?? null
                visible: value !== null
                width: Math.round(6 * root.d)
                height: width
                radius: width / 2
                color: modelData === "a" ? root.tint : root.secondary
                x: plot.px(root.focused?.at ?? root.end) - width / 2
                y: plot.py(value ?? 0) - height / 2
            }
        }
        IrisText {
            anchors.centerIn: parent
            visible: !root.compact && !root.hasData
            role: IrisText.Meta
            text: Translation.tr("No samples yet")
        }
    }
    IrisText {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: !root.compact
        role: IrisText.Value
        elide: Text.ElideRight
        text: root.focused ? root.formatPoint(root.focused)
            : root.held !== null ? Translation.tr("Graph paused · collection continues")
            : root.fractional ? Translation.tr("Scale: 0–100%") : Translation.tr("Scale: 0–%1").arg(Fmt.rate(root.ceiling))
    }
}
