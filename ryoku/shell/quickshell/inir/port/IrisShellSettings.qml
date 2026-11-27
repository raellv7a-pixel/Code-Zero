pragma Singleton

import QtQuick
import Quickshell
import Ryoku.Ui.Singletons as RyokuUi
import "ryokuSettings/Singletons" as Ryoku
import "ryokuSettings/schema/GlobalPage.js" as GlobalSchema

Singleton {
    id: root

    property var pending: ({})
    property var errors: ({})
    readonly property string clockFormat:
        Ryoku.Settings.get("general.clock_format_24_h") === true ? "HH:mm" : "h:mm AP"
    readonly property string formatLocale: String(Ryoku.Settings.get("formatLocale") ?? "")
    readonly property var batteryAlerts: Ryoku.Settings.get("batteryAlerts") ?? ({})

    function update(field: string, key: string, value: var): void {
        const next = Object.assign({}, root[field]);
        if (value === undefined) delete next[key];
        else next[key] = value;
        root[field] = next;
    }

    function patch(key: string, value: var): void {
        if (!Ryoku.Settings.ready || root.pending[key]) return;
        root.update("pending", key, true);
        root.update("errors", key, undefined);
        Ryoku.Settings.patch(key, value, (ok, error) => {
            root.update("pending", key, undefined);
            if (!ok) root.update("errors", key, error);
        });
    }

    function row(section: string, group: string, schema: var, options: var): var {
        const key = schema.key;
        return Object.assign({
            section, group, path: "ryoku." + key, label: schema.label, description: schema.desc,
            state: () => Ryoku.Settings.get(key) ?? options.fallback,
            set: value => root.patch(key, value),
            locked: () => !Ryoku.Settings.ready || root.pending[key] === true,
            note: () => root.errors[key] ?? ""
        }, options);
    }

    function global(key: string, section: string, group: string, options: var): var {
        return root.row(section, group, GlobalSchema.rows.find(spec => spec.key === key), options);
    }

    readonly property var rows: [
        root.global("language", "general", "Language & time", {
            kind: "choice", fallback: "auto",
            state: () => {
                const saved = String(Ryoku.Settings.get("language") ?? "auto");
                return RyokuUi.I18n.names[saved] ?? saved;
            },
            get choices() { return RyokuUi.I18n.pickerOptions.map(value => ({
                value, label: RyokuUi.I18n.langs.find(language => language.code === value)?.native ?? RyokuUi.I18n.pickerLabels[value]
            })); }
        }),
        root.global("formatLocale", "general", "Language & time", {
            kind: "choice", fallback: "",
            get choices() { return RyokuUi.I18n.localeOptions.map(value => ({ value, label: value || "System" })); }
        }),
        root.global("general.clock_format_24_h", "general", "Language & time", {
            kind: "switch", fallback: false, keywords: ["clock", "12-hour", "AM/PM"]
        }),
        root.global("showJapaneseGloss", "typeIcons", "Text", { kind: "switch", fallback: true }),
        root.row("spotlight", "Clipboard", {
            key: "clipboard.pruneWeekly", label: "Clean clipboard weekly",
            desc: "Automatically remove unstarred entries from clipboard history."
        }, { kind: "switch", fallback: false }),
        root.row("battery", "Warnings", { key: "batteryAlerts.enabled", label: "Battery notifications" },
            { kind: "switch", fallback: true }),
        root.row("battery", "Warnings", { key: "batteryAlerts.warningEnabled", label: "Low battery notification" },
            { kind: "switch", fallback: true }),
        root.row("battery", "Warnings", { key: "batteryAlerts.warningPercent", label: "Low battery threshold" },
            { kind: "range", fallback: 25, min: 5, max: 50, step: 1, unit: " %" }),
        root.row("battery", "Warnings", { key: "batteryAlerts.criticalEnabled", label: "Critical battery notification" },
            { kind: "switch", fallback: true }),
        root.row("battery", "Warnings", { key: "batteryAlerts.criticalPercent", label: "Critical battery threshold" },
            { kind: "range", fallback: 10, min: 1, max: 49, step: 1, unit: " %" })
    ]
}
