// SPDX-License-Identifier: GPL-3.0-or-later
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Ryoku.Ui.Singletons

Singleton {
    id: root
    readonly property string runtime: Quickshell.env('XDG_RUNTIME_DIR')
    readonly property var roles: ['primary', 'onPrimary', 'secondary', 'onSecondary', 'tertiary', 'onTertiary',
        'background', 'onBackground', 'surface', 'onSurface', 'surfaceContainerLow', 'surfaceContainer',
        'surfaceContainerHigh', 'onSurfaceVariant', 'outline', 'outlineVariant', 'inverseSurface',
        'inverseOnSurface', 'error', 'onError']
    property var snapshot: null
    property string signature: ''
    property real outputScale: 1
    readonly property string raw: snapshotFile.text()
    readonly property bool snapshotActive: snapshot !== null
    readonly property var info: snapshot?.appearance ?? ({})
    readonly property string preset: info.preset ?? ''
    readonly property string design: info.design ?? ''
    readonly property string look: info.look ?? ''
    readonly property string scheme: info.scheme ?? (Ink.relLum(paper) > 0.42 ? 'light' : 'dark')
    readonly property color bg: role('background', Tokens.paper)
    readonly property color paper: role('surface', Tokens.paper)
    readonly property color low: role('surfaceContainerLow', Tokens.paperLift)
    readonly property color panel: role('surfaceContainer', mix(Tokens.paperLift, Tokens.ink, .06))
    readonly property color high: role('surfaceContainerHigh', mix(Tokens.paperLift, Tokens.ink, .12))
    readonly property color ink: Ink.legible(paper, role('onSurface', Tokens.ink), 4.5)
    readonly property color backdropInk: root.textOn(root.bg, root.role('onBackground', Tokens.ink))
    readonly property color muted: Ink.legible(low, role('onSurfaceVariant', Tokens.inkDim), 4.5)
    readonly property color line: role('outlineVariant', Tokens.line)
    readonly property color outline: role('outline', Tokens.lineStrong)
    readonly property color primary: role('primary', Tokens.sun)
    readonly property color primaryInk: root.actionText.primary
    readonly property color secondary: role('secondary', Tokens.bone)
    readonly property color success: role('tertiary', Tokens.bone)
    readonly property color error: role('error', Tokens.alert)
    readonly property color errorInk: root.actionText.error
    readonly property color inverse: role('inverseSurface', Tokens.bone)
    readonly property var actionText: {
        const roles = root.snapshot?.roles;
        return {
            primary: root.textOn(root.primary, roles ? Qt.color(roles.onPrimary) : Tokens.paper),
            secondary: root.textOn(root.secondary, roles ? Qt.color(roles.onSecondary) : Tokens.inkOnBone),
            success: root.textOn(root.success, roles ? Qt.color(roles.onTertiary) : Tokens.inkOnBone),
            error: root.textOn(root.error, roles ? Qt.color(roles.onError) : Tokens.paper),
            inverse: root.textOn(root.inverse, roles ? Qt.color(roles.inverseOnSurface) : Tokens.inkOnBone)
        };
    }
    readonly property color hover: mix(low, ink, .08)
    readonly property color pressed: mix(low, ink, .14)
    readonly property color focus: Ink.legible(paper, outline, 3)
    readonly property string fontUi: info.fontUi || Tokens.ui
    readonly property string fontDisplay: info.fontDisplay || Tokens.display
    readonly property string fontMono: info.fontMono || Tokens.mono
    readonly property real density: metric('spacing', 1, 0.8, 1.35) * outputScale
    readonly property real scale: metric('scale', 1, 0.75, 1.6) * outputScale
    readonly property int radiusControl: Math.round(metric('radiusControl', Tokens.radius, 0, 48) * outputScale)
    readonly property int radiusPanel: Math.round(metric('radiusPanel', Tokens.s4, 0, 64) * outputScale)
    readonly property int radiusTile: Math.round(metric('radiusTile', radiusPanel / outputScale * .72, 0, 64) * outputScale)
    readonly property int radiusChip: Math.round(metric('radiusChip', radiusControl / outputScale * .72, 0, 48) * outputScale)
    // Old publishers still supply valid v1 colors. Do not infer translucency
    // from a preset name: Prism lets the user independently turn glass off.
    readonly property bool glass: snapshot?.material?.glass === true
    readonly property real glassTint: snapshot?.material?.tint ?? 1
    readonly property real glassBlur: snapshot?.material?.blur ?? 0
    readonly property string edge: snapshot?.material?.edge ?? 'line'
    readonly property string plate: snapshot?.material?.plate ?? 'none'
    readonly property bool pills: glass || ['apple', 'gel'].includes(look)
    readonly property bool reduceMotion: Tokens.reduceMotion || snapshot?.reduceMotion === true
    function mix(base: color, top: color, opacity: real): color {
        return Ink.blend(Qt.rgba(top.r, top.g, top.b, opacity), base);
    }
    readonly property int motionMs: reduceMotion ? 0 : Math.round(metric('motionMs', Tokens.move, 0, 1000))
    readonly property var revealCurve: Tokens.curveDefaultEffects
    readonly property int feedbackMs: reduceMotion ? 0 : Math.min(Tokens.durFastEffects, Math.round(motionMs * .68))
    readonly property int spatialMs: reduceMotion ? 0 : Math.min(Tokens.durFastSpatial, Math.round(motionMs * 1.35))
    readonly property var feedbackCurve: Tokens.curveFastEffects
    readonly property var spatialCurve: Tokens.curveDefaultSpatial

    function surfaceFill(level: string): color {
        switch (level) {
        case 'canvas': return paper;
        case 'rail': return safeShade(paper, panel, glass && look === 'gel' ? .7 : .45);
        case 'bar': return plate === 'solid' ? panel : safeShade(paper, high, plate === 'veil' ? .27 : .47);
        case 'hero': return panel;
        case 'popup': case 'raised': return high;
        default: return low;
        }
    }
    function safeShade(base: color, top: color, amount: real): color {
        const shaded = mix(base, top, amount);
        return Ink.ratio(shaded, ink) >= 4.5 && Ink.ratio(shaded, muted) >= 4.5 ? shaded : base;
    }
    function materialLight(base: color, weight: real): color {
        const strength = glass ? .12 + .24 * (1 - glassTint) : .08;
        return safeShade(base, look === 'prism' || look === 'gel' ? secondary : ink, strength * weight);
    }
    function materialShade(base: color): color {
        return safeShade(base, bg, glass ? .22 + .24 * (1 - glassTint) : .18);
    }

    function dp(n: real): int { return Math.round(n * density); }
    function sp(n: real): int { return Math.round(n * scale); }
    function role(key: string, fallback: color): color {
        return snapshot ? Qt.color(snapshot.roles[key]) : fallback;
    }
    function textOn(base: color, preferred: color): color {
        if (Ink.ratio(base, preferred) >= 4.5) return preferred;
        // Check the computed result: the adjustment can land just below the
        // target after Qt quantizes the channels.
        const adjusted = Ink.legible(base, preferred, 4.5);
        if (Ink.ratio(base, adjusted) >= 4.5) return adjusted;
        const white = Qt.rgba(1, 1, 1, 1);
        const black = Qt.rgba(0, 0, 0, 1);
        return Ink.ratio(base, white) >= Ink.ratio(base, black) ? white : black;
    }
    function metric(key: string, fallback: real, min: real, max: real): real {
        const v = info[key];
        return typeof v === 'number' && Number.isFinite(v) ? Math.max(min, Math.min(max, v)) : fallback;
    }
    function decode(text: string): var {
        try {
            const s = JSON.parse(text);
            if (s?.schema !== 1 || !s.roles || !s.appearance || Array.isArray(s.appearance) || typeof s.appearance !== 'object') return null;
            for (const roleName of roles) if (!/^#[a-f0-9]{6}$/i.test(s.roles[roleName] ?? '')) return null;
            const clean = {};
            for (const key of ['preset', 'design', 'look', 'scheme', 'fontUi', 'fontDisplay', 'fontMono']) {
                const value = s.appearance[key];
                if (typeof value === 'string' && value.length <= 128 && value.trim()) clean[key] = value.trim();
            }
            for (const key of ['radiusControl', 'radiusPanel', 'radiusTile', 'radiusChip', 'spacing', 'scale', 'motionMs']) {
                const value = s.appearance[key];
                if (typeof value === 'number' && Number.isFinite(value) && value >= 0) clean[key] = value;
            }
            const material = {};
            const m = s.material;
            if (m && typeof m === 'object' && !Array.isArray(m)) {
                const unit = value => typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= 1;
                if (typeof m.glass === 'boolean' && unit(m.tint) && unit(m.blur)) {
                    material.glass = m.glass;
                    material.tint = m.tint;
                    material.blur = m.blur;
                }
                if (['none', 'line', 'light'].includes(m.edge)) material.edge = m.edge;
                if (['none', 'veil', 'glass', 'solid'].includes(m.plate)) material.plate = m.plate;
            }
            return { roles: s.roles, appearance: clean, material: material, reduceMotion: s.reduceMotion === true };
        } catch (_) { return null; }
    }
    onRawChanged: {
        const resolved = decode(raw);
        if (!resolved) { if (snapshot) fallbackGrace.restart(); return; }
        fallbackGrace.stop();
        const next = JSON.stringify(resolved);
        if (next === signature) return;
        signature = next;
        snapshot = resolved;
    }

    Timer {
        id: fallbackGrace
        interval: 900
        onTriggered: { root.signature = ''; root.snapshot = null; }
    }
    FileView {
        id: snapshotFile
        path: root.runtime.startsWith('/') ? root.runtime + '/code-zero-style-x-theme.json' : ''
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
    }
}