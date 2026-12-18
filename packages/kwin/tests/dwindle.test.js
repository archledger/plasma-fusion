// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const file = path.join(__dirname, "..", "scripts", "plasmafusion-placement", "contents", "ui", "Dwindle.js");
const source = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, "");
const { insert, remove, arrange, planInsertion, planEntry, planRemoval, resizeCells, overflowDesktop,
        swapIds, siblingIds } = vm.runInThisContext(`(() => {
    ${source}
    return {
        insert, remove, arrange, planInsertion, planEntry, planRemoval, resizeCells, overflowDesktop,
        swapIds: typeof swapIds === "function" ? swapIds : undefined,
        siblingIds: typeof siblingIds === "function" ? siblingIds : undefined,
    };
})()`, { filename: file });

const rect = (x, y, width, height) => ({ x, y, width, height });
const area = rect(0, 0, 1000, 800);
const gap = 8;
const first = insert(null, null, "a");
const two = insert(first, "a", "b");
const left = insert(two, "a", "c");
const right = insert(two, "b", "c");
const cells = [
    { id: "a", rect: rect(0, 0, 496, 800) },
    { id: "b", rect: rect(504, 0, 496, 800) },
];

assert.deepEqual(arrange(first, area, gap), [{ id: "a", rect: area }]);
assert.deepEqual(arrange(left, area, gap), [
    { id: "a", rect: rect(0, 0, 496, 396) },
    { id: "c", rect: rect(0, 404, 496, 396) },
    cells[1],
]);
assert.deepEqual(arrange(right, area, gap), [
    cells[0],
    { id: "b", rect: rect(504, 0, 496, 396) },
    { id: "c", rect: rect(504, 404, 496, 396) },
]);
assert.deepEqual(arrange(two, area, gap), cells, "both insertions leave the prior tree usable");
assert.deepEqual(arrange(remove(left, "a"), area, gap), [{ id: "c", rect: cells[0].rect }, cells[1]]);
assert.deepEqual(arrange(remove(left, "b"), area, gap), [
    { id: "a", rect: cells[0].rect },
    { id: "c", rect: cells[1].rect },
], "the surviving split expands and recomputes its orientation");
assert.deepEqual(arrange(two, rect(10, 20, 800, 1001), gap), [
    { id: "a", rect: rect(10, 20, 800, 496) },
    { id: "b", rect: rect(10, 524, 800, 497) },
]);
assert.deepEqual(arrange(remove(first, "a"), area, gap), []);
assert.equal(insert(two, "missing", "c"), null);
assert.equal(insert(two, "a", "b"), null);
assert.equal(arrange(two, rect(0, 0, 8, 6), gap), null, "no zero-area tile");

const work = rect(962, 34, 958, 1166);
const minimums = {
    firefox: { width: 501, height: 121 },
    kate: { width: 553, height: 307 },
    monitor: { width: 612, height: 536 },
    impossible: { width: 959, height: 100 },
};
const old = insert(insert(null, null, "firefox"), "firefox", "kate");
const oldCells = arrange(old, work, gap);
const saved = JSON.stringify({ tree: old, cells: oldCells });
const rebalance = planInsertion(old, oldCells, "kate", "monitor", work, gap, id => minimums[id]);
assert.deepEqual(rebalance.cells, [
    { id: "firefox", rect: rect(962, 34, 958, 307) },
    { id: "kate", rect: rect(962, 349, 958, 307) },
    { id: "monitor", rect: rect(962, 664, 958, 536) },
]);
assert.deepEqual(planRemoval(rebalance.tree, rebalance.cells, "monitor", work, gap, id => minimums[id])?.cells, [
    { id: "firefox", rect: rect(962, 34, 958, 307) },
    { id: "kate", rect: rect(962, 349, 958, 851) },
], "closing the large app expands its sibling without moving the unrelated tile");
assert.equal(planInsertion(old, oldCells, "kate", "impossible", work, gap, id => minimums[id]), null);
assert.equal(JSON.stringify({ tree: old, cells: oldCells }), saved, "no admission modifies its input");

const uneven = planInsertion(first, arrange(first, area, gap), "a", "b", area, gap, id =>
    id === "a" ? { width: 601, height: 300 } : { width: 301, height: 300 });
assert.deepEqual(uneven.cells, [
    { id: "a", rect: rect(0, 0, 601, 800) },
    { id: "b", rect: rect(609, 0, 391, 800) },
]);
const rotated = planInsertion(first, arrange(first, area, gap), "a", "b", area, gap,
    () => ({ width: 501, height: 300 }));
assert.deepEqual(rotated.cells, [
    { id: "a", rect: rect(0, 0, 1000, 396) },
    { id: "b", rect: rect(0, 404, 1000, 396) },
]);
assert.equal(planInsertion(old, oldCells, "kate", "monitor", rect(962, 34, 958, 1000), gap,
    id => minimums[id]), null, "reject placements measured against the previous work area");
assert.equal(planInsertion(old, oldCells.slice(0, 1), "kate", "monitor", work, gap,
    id => minimums[id]), null, "a missing current frame cannot authorize a split");
assert.equal(planInsertion(old, oldCells.slice().reverse(), "kate", "monitor", work, gap,
    id => minimums[id]), null, "frames must match the current tree's order");

assert.deepEqual(planEntry(["a", "b", "c"], "b", area, gap, () => ({ width: 1, height: 1 })).cells, [
    { id: "b", rect: rect(0, 0, 496, 800) },
    { id: "a", rect: rect(504, 0, 496, 396) },
    { id: "c", rect: rect(504, 404, 496, 396) },
]);
assert.equal(planEntry(["firefox", "kate", "impossible"], "firefox", work, gap, id => minimums[id]),
    null, "a refused entry cannot expose a partial layout");
assert.deepEqual(planEntry([], null, work, gap, id => minimums[id]), { tree: null, cells: [] });

const desktops = [
    { id: "before", mode: "dwindle", output: "panel", empty: true, area },
    { id: "current", mode: "dwindle", output: "panel", empty: false, area },
    { id: "floating", mode: "floating", output: "panel", empty: true, area },
    { id: "other-output", mode: "dwindle", output: "external", empty: true, area },
    { id: "taken", mode: "dwindle", output: "panel", empty: false, area },
    { id: "narrow", mode: "dwindle", output: "panel", empty: true, area: rect(0, 0, 500, 800) },
    { id: "after", mode: "dwindle", output: "panel", empty: true, area },
];
assert.equal(overflowDesktop(desktops, "current", "panel", { width: 600, height: 700 }), "after");
assert.equal(overflowDesktop(desktops.slice(0, -1), "current", "panel", { width: 600, height: 700 }), "before");
assert.equal(overflowDesktop(desktops, "current", "panel", { width: 1001, height: 700 }), null);
assert.equal(overflowDesktop(desktops, "gone", "panel", { width: 600, height: 700 }), null);

const randomArea = rect(0, 0, 1920, 1166);
let root = null;
let members = [];
let seed = 0xd11d1e;
function random(limit) {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return (seed >>> 12) % limit;
}
function intersects(a, b) {
    return a.x < b.x + b.width && b.x < a.x + a.width
        && a.y < b.y + b.height && b.y < a.y + a.height;
}
for (let i = 0; i < 1200; i++) {
    if (members.length === 0 || (members.length < 12 && random(2) === 0)) {
        const id = `window-${i}`;
        const next = insert(root, members[random(members.length || 1)], id);
        assert.ok(next);
        if (arrange(next, randomArea, gap)) {
            root = next;
            members.push(id);
        }
    } else {
        const [id] = members.splice(random(members.length), 1);
        root = remove(root, id);
    }
    const layout = arrange(root, randomArea, gap);
    assert.deepEqual(layout.map(cell => cell.id).sort(), members.slice().sort(), `step ${i} membership`);
    layout.forEach(({ rect: a }, j) => {
        assert.ok(a.width > 0 && a.height > 0 && a.x >= 0 && a.y >= 0);
        assert.ok(a.x + a.width <= randomArea.width && a.y + a.height <= randomArea.height);
        assert.ok(layout.slice(0, j).every(({ rect: b }) => !intersects(a, b)), `step ${i} overlap`);
    });
}

let accepted = 0;
let rejected = 0;
for (let burst = 0; burst < 80; burst++) {
    const bounds = burst % 2 ? rect(5, 34, 1912, 1166) : rect(8, 29, 1100.5, 1470.25);
    const limits = new Map();
    let layout = { tree: null, cells: [] };
    for (let i = 0; i < 18; i++) {
        const id = `burst-${burst}-${i}`;
        limits.set(id, { width: 140 + random(650), height: 100 + random(530) });
        const focus = layout.cells[random(layout.cells.length || 1)]?.id ?? null;
        const snapshot = JSON.stringify(layout);
        const next = planInsertion(layout.tree, layout.cells, focus, id, bounds, gap, name => limits.get(name));
        assert.equal(JSON.stringify(layout), snapshot, `${id}: admission must not write back into prior state`);
        if (!next) {
            rejected++;
            continue;
        }
        accepted++;
        assert.deepEqual(next.cells.map(cell => cell.id).filter(name => name !== id), layout.cells.map(cell => cell.id));
        assert.equal(new Set(next.cells.map(cell => cell.id)).size, layout.cells.length + 1);
        next.cells.forEach(({ id: name, rect: a }, j) => {
            const min = limits.get(name);
            assert.ok(a.width >= min.width && a.height >= min.height, `${name}: minimum frame`);
            assert.ok(a.x >= bounds.x && a.y >= bounds.y);
            assert.ok(a.x + a.width <= bounds.x + bounds.width && a.y + a.height <= bounds.y + bounds.height);
            assert.ok(next.cells.slice(0, j).every(({ rect: b }) => !intersects(a, b)), `${name}: overlap`);
        });
        layout = next;
    }
}
assert.equal(accepted + rejected, 1440);
assert.ok(accepted && rejected, "stress run exercises both admission outcomes");
console.log(`Dwindle admission stress: ${accepted} accepted, ${rejected} rejected`);

// Fractional outputs: parent reconstruction stays inside tolerance after a clamped split.
{
    const fracArea = rect(1920, 0, 1000.8, 1000);
    const fracMin = { a: { width: 900, height: 100 }, b: { width: 50, height: 100 }, c: { width: 40, height: 100 } };
    const firstFrac = planEntry(["a", "b"], "a", fracArea, gap, id => fracMin[id]);
    assert.ok(firstFrac, "fractional entry must fit");
    const secondFrac = planInsertion(firstFrac.tree, firstFrac.cells, "b", "c", fracArea, gap, id => fracMin[id]);
    assert.ok(secondFrac, "fractional insertion must still recognize snapshot and split second leaf");
}

// Resizing from landscape to portrait flips split orientation while preserving leaf order.
{
    const land = rect(0, 0, 1000, 800);
    const port = rect(0, 0, 800, 1000);
    const minSame = () => ({ width: 200, height: 200 });
    const initial = planEntry(["a", "b"], "a", land, gap, minSame);
    assert.ok(initial.cells[1].rect.x > initial.cells[0].rect.x, "landscape starts side-by-side");
    const resized = resizeCells(initial.tree, initial.cells, land, port, gap, minSame);
    assert.ok(resized && resized.length === 2);
    assert.deepEqual(resized.map(c => c.id), ["a", "b"]);
    assert.ok(resized[1].rect.y > resized[0].rect.y, "portrait refit flips to stacked top/bottom");
}

// BE-5: planRemoval scales nested cuts proportionally instead of pinning raw pixel offsets.
{
    const screen = rect(0, 34, 1440, 866);
    const smallMin = () => ({ width: 100, height: 100 });
    // Build 4-window Dwindle: a (left half 716x866), right half split into b (top 716x429) and
    // bottom pair c + d (354x429 each). Removing outer 'a' expands right subtree to 1440 wide;
    // c and d must scale proportionally (~716 each), not stay skewed 354 vs 1078.
    const four = planEntry(["a", "b", "c", "d"], "a", screen, gap, smallMin);
    assert.ok(four && four.cells.length === 4);
    const three = planRemoval(four.tree, four.cells, "a", screen, gap, smallMin);
    assert.ok(three && three.cells.length === 3);
    const cCell = three.cells.find(cell => cell.id === "c");
    const dCell = three.cells.find(cell => cell.id === "d");
    assert.ok(cCell && dCell);
    assert.ok(Math.abs(cCell.rect.width - dCell.rect.width) <= 2,
        `expected balanced proportional removal split, got c=${cCell.rect.width}, d=${dCell.rect.width}`);
    assert.equal(cCell.rect.width + gap + dCell.rect.width, screen.width);

    // Temporary minSize clamping in a cramped 4th cell must NOT skew the split once space opens up
    // (mirrors live T3: 1440x866 with KWrite 508px minWidth on bottom-left of right subtree:
    // clamped 508/200 in 716px, then recovers balanced 716/716 when expanding to 1440px).
    const wideMin = id => id === "c" ? { width: 508, height: 100 } : { width: 100, height: 100 };
    const fourMin = planEntry(["a", "b", "c", "d"], "a", screen, gap, wideMin);
    assert.ok(fourMin);
    const cCramped = fourMin.cells.find(cell => cell.id === "c");
    const dCramped = fourMin.cells.find(cell => cell.id === "d");
    assert.equal(cCramped.rect.width, 508, "c is temporarily minSize-clamped to 508px while cramped");
    assert.equal(dCramped.rect.width, 200, "d takes remaining 200px while cramped");
    const threeMin = planRemoval(fourMin.tree, fourMin.cells, "a", screen, gap, wideMin);
    assert.ok(threeMin);
    const cMin = threeMin.cells.find(cell => cell.id === "c");
    const dMin = threeMin.cells.find(cell => cell.id === "d");
    assert.equal(cMin.rect.width, 716, `expected unclamped 50/50 recovery (716px), got c=${cMin.rect.width}, d=${dMin.rect.width}`);
    assert.equal(dMin.rect.width, 716, `expected unclamped 50/50 recovery (716px), got c=${cMin.rect.width}, d=${dMin.rect.width}`);

    // Minimum clamping still holds when a window's minWidth exceeds half of the expanded area (900px > 716px).
    const hugeMin = id => id === "c" ? { width: 900, height: 100 } : { width: 100, height: 100 };
    const threeHuge = planRemoval(fourMin.tree, fourMin.cells, "a", screen, gap, hugeMin);
    assert.ok(threeHuge);
    const cHuge = threeHuge.cells.find(cell => cell.id === "c");
    const dHuge = threeHuge.cells.find(cell => cell.id === "d");
    assert.equal(cHuge.rect.width, 900);
    assert.equal(cHuge.rect.width + gap + dHuge.rect.width, screen.width);

    // Explicit non-0.5 user split ratio stored on a node IS preserved across expansion.
    const customTree = JSON.parse(JSON.stringify(four.tree));
    customTree.second.second.ratio = 0.65;
    const threeCustom = planRemoval(customTree, four.cells, "a", screen, gap, smallMin);
    assert.ok(threeCustom);
    const cCustom = threeCustom.cells.find(cell => cell.id === "c");
    const dCustom = threeCustom.cells.find(cell => cell.id === "d");
    assert.equal(cCustom.rect.width, Math.floor((screen.width - gap) * 0.65));
    assert.equal(cCustom.rect.width + gap + dCustom.rect.width, screen.width);
}

// P1: swapIds swaps two leaves without mutating input tree; siblingIds returns immediate sibling leaves.
{
    assert.equal(typeof swapIds, "function", "Dwindle.swapIds must be exported");
    assert.equal(typeof siblingIds, "function", "Dwindle.siblingIds must be exported");
    const tree4 = insert(insert(insert(insert(null, null, "a"), "a", "b"), "b", "c"), "c", "d");
    const before = JSON.stringify(tree4);
    const swapped = swapIds(tree4, "a", "d");
    assert.equal(JSON.stringify(tree4), before, "swapIds must not mutate its input tree");
    assert.deepEqual(arrange(swapped, area, gap).map(c => c.id), ["d", "b", "c", "a"]);
    assert.equal(swapIds(tree4, "a", "a"), null);
    assert.equal(swapIds(tree4, "a", "missing"), null);
    assert.deepEqual(siblingIds(tree4, "d"), ["c"], "immediate sibling of leaf d is c");
    assert.deepEqual(siblingIds(tree4, "c"), ["d"], "immediate sibling of leaf c is d");
    assert.deepEqual(siblingIds(tree4, "a"), ["b", "c", "d"], "immediate sibling subtree of a");
    assert.deepEqual(siblingIds(insert(null, null, "only"), "only"), []);
}

console.log("dwindle.test.js: ok");
