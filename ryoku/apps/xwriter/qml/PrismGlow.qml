import QtQuick
import QtQuick.Shapes

// Prism Settings' corner haze. Draw only the part of the light inside the rail.
Shape {
    id: glow
    required property real railWidth
    required property real railHeight
    readonly property var t: theme.tokens
    x: -width * .45
    y: -height * .42
    width: railWidth * 2.2
    height: railWidth * 2.2
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
        strokeWidth: -1
        fillGradient: RadialGradient {
            centerX: glow.width / 2
            centerY: glow.height / 2
            focalX: centerX
            focalY: centerY
            centerRadius: glow.width / 2
            GradientStop { position: 0; color: Qt.alpha(glow.t.accent, glow.t.glow) }
            GradientStop { position: .45; color: Qt.alpha(glow.t.accent, glow.t.glow * .4) }
            GradientStop { position: 1; color: Qt.alpha(glow.t.accent, 0) }
        }
        PathRectangle {
            x: -glow.x
            y: -glow.y
            width: glow.width + glow.x
            height: Math.min(glow.railHeight, glow.height + glow.y)
        }
    }
}
