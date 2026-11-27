pragma Singleton

import QtQuick
import Quickshell
import "ryokuSettings/Singletons" as Ryoku

Singleton {
    id: root

    readonly property var document: IrisDesktopSettings.store
    readonly property string itemsKey: "wm.hyprland.anim.items"
    readonly property string curvesKey: "wm.hyprland.anim.curves"
    readonly property var items: document.value(itemsKey) ?? []
    readonly property var curves: document.value(curvesKey) ?? []
    readonly property var defaultItems: document.valueIn(document.defaults, itemsKey) ?? []
    readonly property var defaultCurves: document.valueIn(document.defaults, curvesKey) ?? []
    readonly property bool available: document.loaded && Ryoku.Settings.supports("animations") && Ryoku.Settings.modelsKey(itemsKey)
    property string selectedCurve: ""
    readonly property var curveNames: Array.from(new Set(defaultCurves.concat(curves).map(curve => curve.name)))
    readonly property string currentCurve: curveNames.includes(selectedCurve) ? selectedCurve : (curveNames[0] ?? "")

    function item(leaf: string): var {
        return items.find(row => row.leaf === leaf) ?? defaultItems.find(row => row.leaf === leaf)
            ?? { leaf, enabled: true, speed: 1, bezier: "", style: "" };
    }

    function upsert(key: string, records: var, identity: string, row: var): void {
        if (!document.editable) return;
        const next = records.slice();
        const index = next.findIndex(it => it[identity] === row[identity]);
        if (index < 0) next.push(row);
        else next[index] = row;
        document.stage({ [key]: next });
    }

    function setCurve(name: string, points: var): void {
        if (!name) return;
        upsert(curvesKey, curves, "name", { name, x0: points[0], y0: points[1], x1: points[2], y1: points[3] });
    }

    function addCurve(): void {
        let name = "custom";
        for (let i = 1; curveNames.includes(name); i++) name = "custom" + i;
        setCurve(name, [0.25, 0.1, 0.25, 1]);
        selectedCurve = name;
    }

    function nativeRow(group: string, key: string, label: string, kind: string, spec: var): var {
        return Object.assign({ section: "windows", group, path: "ryoku.animation." + key, label, kind,
            showIf: () => root.available, locked: () => !document.editable }, spec);
    }

    readonly property var rows: {
        const out = [
            nativeRow("Animation curves", "curve.select", "Curve to edit", "choice", {
                get choices() { return root.curveNames.map(value => ({ value, label: value })); },
                state: () => root.currentCurve, set: value => root.selectedCurve = value
            }),
            nativeRow("Animation curves", "curve.shape", "Bézier curve", "curve", {
                description: "Drag the control points and save to keep the shape.",
                showIf: () => root.available && root.currentCurve !== "",
                state: () => {
                    const curve = root.curves.find(it => it.name === root.currentCurve) ?? root.defaultCurves.find(it => it.name === root.currentCurve);
                    return curve ? [curve.x0, curve.y0, curve.x1, curve.y1] : [0.25, 0.1, 0.25, 1];
                }, set: value => root.setCurve(root.currentCurve, value)
            }),
            nativeRow("Animation curves", "curve.add", "New custom curve", "action", { button: "Add curve", run: () => root.addCurve() }),
            nativeRow("Animation curves", "curve.reset", "Reset curve", "action", {
                button: "Reset", run: () => document.stage({ [root.curvesKey]: root.curves.filter(it => it.name !== root.currentCurve) }),
                showIf: () => root.available && root.curves.some(it => it.name === root.currentCurve)
            })
        ];
        for (const row of Ryoku.ProviderSchema.rowsFor("animations")) {
            const match = /^wm\.hyprland\.anim\.items\[leaf=([^\]]+)\]\.(enabled|speed|bezier|style)$/.exec(row.key ?? "");
            if (!match) continue;
            const leaf = match[1], field = match[2];
            out.push(nativeRow("Animation overrides", row.key, row.label, field === "enabled" ? "switch" : field === "speed" ? "range" : "choice", {
                description: row.desc,
                min: row.lo ?? 0.1, max: row.hi ?? 10, step: 0.1,
                get choices() {
                    const names = field === "bezier" ? Array.from(new Set((row.opts ?? []).concat(root.curveNames, [root.item(leaf)[field]])))
                        : Array.from(new Set((row.opts ?? []).map(value => value === "popin" ? "popin 80%" : value).concat([root.item(leaf)[field]])));
                    return names.map(value => ({ value, label: value || "Default" }));
                },
                state: () => root.item(leaf)[field],
                set: value => root.upsert(root.itemsKey, root.items, "leaf", Object.assign({}, root.item(leaf), { [field]: value }))
            }));
        }
        return out;
    }
}
