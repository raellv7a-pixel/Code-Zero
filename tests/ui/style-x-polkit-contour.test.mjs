import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';

const source = new URL('../../ryoku/shell/quickshell/inir/port/PolkitContour.js', import.meta.url);
const { anchorOf, place, morph } = runInNewContext(`${readFileSync(source, 'utf8')}\n({anchorOf, place, morph});`);
const contents = (box, shape) => shape.x <= box.x && shape.y <= box.y
    && shape.x + shape.width >= box.x + box.w && shape.y + shape.height >= box.y + box.h;

for (const [edge, x, y, width, height] of [
    ['top', 465, 1, 350, 41], ['bottom', 465, 758, 350, 41],
    ['left', 1, 250, 45, 300], ['right', 1234, 250, 45, 300],
    ['top', -8, 1, 246, 42],
]) {
    test(`same chassis and weld from ${edge} at ${x},${y}`, () => {
        const joins = ['edge', 'edgeSide'];
        const corners = {tl: 0, tr: 11, bl: 16, br: 16};
        const a = { id: 'island', x, y, width, height, glass: 2, corners, joins, radius: 16, fuse: 25 };
        const dest = place(a, edge, 1280, 800, 400, 116, 16, 3);
        assert.ok(dest && !dest.strip);
        const halfway = morph(a, dest, edge, 0.5, 10, 16, 25);
        const end = morph(a, dest, edge, 1, 10, 16, 25);
        assert.equal(end.id, a.id);
        assert.equal(end.joins, joins);
        assert.equal(end.corners, corners);
        assert.equal(end.glass, 2);
        assert.equal(end.fuse, a.fuse);
        assert.ok(contents(dest, end));
        assert.ok(contents({x, y, w: width, h: height}, halfway));
        assert.equal(morph(a, dest, edge, 0, 10, 16, 25), null);
    });
}

test('open page keeps its shape and takes precedence over the resting heart', () => {
    const page = {id: 'islandPage', x: 355, y: 75, width: 570, height: 435, art: {}, joins: 'islandheart'};
    const heart = {id: 'islandheart', x: 465, y: 10, width: 350, height: 56};
    const a = anchorOf([heart, page]);
    const box = place(a, 'top', 1280, 800, 400, 116, 16, 3);
    assert.equal(a, page);
    assert.ok(box.inside && contents(box, page));
    const transformed = morph(a, box, 'top', 1, 10, 20, 22);
    assert.equal(transformed.height, page.height);
    assert.equal(transformed.art, page.art);
});

for (const [edge, x, y, width, height] of [
    ['top', 8, 8, 1264, 41], ['bottom', 8, 751, 1264, 41],
    ['left', 8, 8, 44, 784], ['right', 1228, 8, 44, 784],
]) {
    test(`spanning ${edge} strip keeps lanes and joins the entire form edge`, () => {
        const a = {id: 'island', x, y, width, height, glass: 1};
        const dest = place(a, edge, 1280, 800, 400, 116, 16, 3);
        assert.ok(dest.strip);
        const transformed = morph(a, dest, edge, 1, 10, 20, 22);
        assert.ok(contents(dest, transformed));
        assert.equal(transformed.joins, a.id);
        assert.equal(transformed.glass, 1);
        const vertical = edge === 'left' || edge === 'right';
        assert.equal(vertical ? transformed.height : transformed.width, vertical ? dest.h : dest.w);
        const contact = vertical ? Math.min(a.x + a.width, transformed.x + transformed.width) - Math.max(a.x, transformed.x)
            : Math.min(a.y + a.height, transformed.y + transformed.height) - Math.max(a.y, transformed.y);
        assert.equal(contact, 10);
    });
}

test('no phantom contour before the real Island shape exists', () => {
    assert.equal(anchorOf([{id: 'edge', x: 0, y: 0, width: 800, height: 1}]), null);
    assert.equal(place(null, 'top', 800, 600, 400, 120, 16, 3), null);
});
