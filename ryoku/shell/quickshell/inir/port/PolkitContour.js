// Coordinates are in the chassis, not global desktop coordinates. Keep the
// anchor's ID and paint inputs; only its bounds change. A long, bare strip
// needs a full-width weld at the footprint, not a second outlined panel.
function clamp(value, lo, hi) {
    return Math.max(lo, Math.min(hi, value));
}

function anchorOf(shapes) {
    for (const id of ["islandPage", "islandnotch", "islandheart", "island"]) {
        const shape = shapes.find(s => s.id === id && s.width > 1 && s.height > 1);
        if (shape) return shape;
    }
    return null;
}

function place(a, edge, width, height, w, h, safe, gutter) {
    if (!a || w <= 0 || h <= 0 || w > width - 2 * safe || h > height - 2 * safe) return null;
    const vertical = edge === "left" || edge === "right";
    const strip = a.id === "island" && (vertical ? a.height > height * 0.75 : a.width > width * 0.75);
    let x = clamp(a.x + (a.width - w) / 2, safe, width - safe - w);
    let y = clamp(a.y + (a.height - h) / 2, safe, height - safe - h);
    // An existing page can already contain the form. Keep its geometry and
    // put the previous contents back at the end, without resetting navigation.
    let inside = a.id === "islandPage";
    if (!inside) {
        if (edge === "top") { y = a.y + a.height + gutter; inside = y + h > height - safe; }
        if (edge === "bottom") { y = a.y - h - gutter; inside = y < safe; }
        if (edge === "left") { x = a.x + a.width + gutter; inside = x + w > width - safe; }
        if (edge === "right") { x = a.x - w - gutter; inside = x < safe; }
    }
    if (inside) {
        x = clamp(a.x + (a.width - w) / 2, safe, width - safe - w);
        y = clamp(a.y + (a.height - h) / 2, safe, height - safe - h);
    }
    return {x: Math.round(x), y: Math.round(y), w, h, strip, inside};
}

function morph(a, box, edge, progress, overlap, radius, fuse) {
    if (!a || !box || progress <= 0) return null;
    const p = Math.min(1, progress);
    if (!box.strip) {
        const x = a.x + Math.min(0, box.x - a.x) * p;
        const y = a.y + Math.min(0, box.y - a.y) * p;
        const r = a.x + a.width + Math.max(0, box.x + box.w - a.x - a.width) * p;
        const b = a.y + a.height + Math.max(0, box.y + box.h - a.y - a.height) * p;
        return Object.assign({}, a, {x, y, width: r - x, height: b - y});
    }
    const vertical = edge === "left" || edge === "right";
    const before = edge === "bottom" || edge === "right";
    const contact = vertical ? a.x + (before ? overlap : a.width - overlap)
        : a.y + (before ? overlap : a.height - overlap);
    const far = vertical ? box.x + (before ? 0 : box.w) : box.y + (before ? 0 : box.h);
    const depth = (far - contact) * p;
    const inner = Math.min(contact, contact + depth);
    const corner = radius * p;
    return Object.assign({}, a, {
        x: vertical ? inner : box.x, y: vertical ? box.y : inner,
        width: vertical ? Math.abs(depth) : box.w, height: vertical ? box.h : Math.abs(depth),
        id: "islandPolkitFootprint", joins: a.id, radius: corner, fuse: fuse * p,
        corners: {tl: before ? corner : 0, tr: edge === "bottom" || edge === "left" ? corner : 0,
            bl: edge === "top" || edge === "right" ? corner : 0, br: before ? 0 : corner}
    });
}
