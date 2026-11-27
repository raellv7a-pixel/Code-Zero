.pragma library

const missing = "—"
function valid(value) { return typeof value === "number" && Number.isFinite(value) && value >= 0 }
function number(value, digits = 0) { return valid(value) ? value.toLocaleString(Qt.locale(), "f", digits) : missing }
function unit(value, suffix, digits = 0) { return valid(value) ? number(value, digits) + " " + suffix : missing }
function percent(value) { return valid(value) ? number(value * 100) + "%" : missing }
function frequency(value) {
    if (!valid(value) || value <= 0) return missing
    return value >= 1000 ? unit(value / 1000, "GHz", 2) : unit(value, "MHz")
}
function temperature(value) {
    return typeof value === "number" && Number.isFinite(value) ? value.toLocaleString(Qt.locale(), "f", 0) + " °C" : missing
}
function bytes(value, rate = false, decimal = false) {
    if (!valid(value)) return missing
    const base = decimal ? 1000 : 1024
    const units = decimal ? ["B", "kB", "MB", "GB", "TB", "PB"] : ["B", "KiB", "MiB", "GiB", "TiB", "PiB"]
    let i = 0
    while (value >= base && i < units.length - 1) { value /= base; i++ }
    return unit(value, units[i] + (rate ? "/s" : ""), i > 0 ? 1 : 0)
}
function rate(value) { return bytes(value, true, true) }
function ratio(part, total) { return valid(part) && valid(total) && total > 0 ? part / total : null }
function diff(total, free) { return valid(total) && valid(free) && total >= free ? total - free : null }
function first(entries, requested, preferred) {
    return entries.find(entry => entry.id === requested) ?? entries.find(preferred) ?? entries[0] ?? null
}
function options(entries) { return entries.map(entry => ({ value: entry.id, label: entry.name || entry.id })) }
function uptime(seconds) {
    if (!valid(seconds)) return missing
    const days = Math.floor(seconds / 86400), hours = Math.floor(seconds / 3600) % 24
    const minutes = Math.floor(seconds / 60) % 60
    return (days ? days + " d " : "") + (days || hours ? hours + " h " : "") + minutes + " min"
}
function mountOf(disk) { return disk?.mounts?.find(m => m.path === "/") ?? disk?.mounts?.[0] ?? null }
function shortCpu(name) { return (name ?? "").replace(/^\s*(AMD|Intel\(R\))\s+/, "").replace(/\s+\d+-Core Processor$/, "") }
function shortGpu(name) { return (name ?? "").replace(/^\s*(AMD|NVIDIA)\s+/, "") }
