.pragma library

function localImage(source) {
    if (/^\/(?!\/)/.test(source)) return "file://" + source
    return /^file:(?:\/{3}(?!\/)|\/[^/])/.test(source) ? source : ""
}

function avatar(notice) {
    const source = String(notice?.image ?? "")
    // Only a live wrapper owns the server image handle. A restored receipt
    // cannot use it because another notification may now have the same ID.
    if (notice?.notification && /^image:\/\/qs(?:image|pixmap)\/\d+(?:\/\d+)?$/.test(source)) return source
    return localImage(source)
}

function appIcon(source) {
    return localImage(source) || (/^[\w.+-]+$/.test(source) ? source : "")
}

function critical(notice) {
    return /^(?:2|critical)$/i.test(String(notice?.urgency ?? ""))
}

function plainBody(body) {
    return String(body ?? "").replace(/<br\s*\/?>/gi, "\n")
        .replace(/<\/?(?:a|b|i|img|u)(?:\s[^>]*)?\/?>/gi, "").trim()
}
