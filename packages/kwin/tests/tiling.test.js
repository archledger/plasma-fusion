// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Plasma Fusion dynamic tiling: the node tests for Tiling.js, and a check that no file of the
// placement script reads a window's deleted outside Tiling.alive.
// Run with: node packages/kwin/tests/tiling.test.js
// The assertions run inline (the placement suite's pattern): node exits non-zero on the
// first failure, and 80-kwin.sh runs this file with the other KWin node suites.

"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "scripts", "plasmafusion-placement", "contents", "ui", "Tiling.js");
vm.runInThisContext(fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (l) => " ".repeat(l.length)), { filename: pathToFileURL(file).href });
const { masterFraction, masterTileRect, stackRects, feasibleInCell, createSession,
        eligibleForMaster, eligibleForStack, stackCandidates, dormantCandidates, eligibleDormant, layoutStack, layoutDwindle,
        layoutForSession, setSessionPolicy, minimumFrameSize,
        focusOrder, nextInCycle, previousInCycle, saveFloats, onWorkspace, desktopMatches,
        sameView, floatRestores, isOwnCell, cellSlack, onMasterTile, tileFitShort, settleAgain,
        admitAgain, touchesScreen, sameRect, alive, staleCellLanding,
        isDesktopLayout, planWorkspaceMasterStack, planWorkspaceColumns, findDragSwapTarget,
        isX11Window, isPictureInPicture, matchesAppList,
        effectiveGap, findNeighbor, nextInList, previousInList } = globalThis;

const rect = (x, y, width, height) => ({ x, y, width, height });
const windowWith = (over) => Object.assign({
    deleted: false, normalWindow: true, transient: false, modal: false,
    moveable: true, resizeable: true, fullScreen: false, tile: null,
    minimized: false, maximizeMode: 0, keepAbove: false, onAllDesktops: false,
    desktops: ["1"], activities: [], minSize: { width: 1, height: 1 }
}, over);

// ---------------------------------------------------------------- the layout

assert.strictEqual(masterFraction({ masterFraction: 0.5 }), 0.5);
assert.strictEqual(masterFraction({ masterFraction: 0.1 }), 0.25, "below the floor");
assert.strictEqual(masterFraction({ masterFraction: 0.9 }), 0.75, "above the ceiling");

const tile = masterTileRect(0.5);
assert.strictEqual(tile.x, 0);
assert.strictEqual(tile.y, 0);
assert.strictEqual(tile.width, 0.5);
assert.strictEqual(tile.height, 1);

{
    const area = rect(0, 0, 1000, 901);
    const rects = stackRects(area, 500, 8, 3);
    assert.strictEqual(rects.length, 3);
    // The cells fill the column (endpoint-rounded, last flush).
    assert.strictEqual(rects[0].y, 0);
    assert.strictEqual(rects[2].y + rects[2].height, 901);
    // Each cell is at least 1px.
    for (const r of rects) {
        assert.ok(r.height >= 1, "cell height >= 1");
        assert.ok(r.width >= 1, "cell width >= 1");
    }
}
assert.strictEqual(stackRects(rect(0, 0, 100, 100), 50, 8, 0).length, 0);
{
    const rects = stackRects(rect(0, 0, 1000, 800), 500, 8, 1);
    assert.strictEqual(rects.length, 1);
    assert.strictEqual(rects[0].height, 800);
}

// ---------------------------------------------------------------- feasibility

assert.ok(feasibleInCell({ width: 100, height: 50 }, { width: 200, height: 100 }));
assert.ok(!feasibleInCell({ width: 300, height: 50 }, { width: 200, height: 100 }));
assert.ok(!feasibleInCell({ width: 100, height: 150 }, { width: 200, height: 100 }));

// ---------------------------------------------------------------- the session

{
    const s = createSession();
    assert.strictEqual(s.active, false);
    assert.strictEqual(s.generation, 0);
    assert.strictEqual(s.master, null);
    assert.strictEqual(s.stack.length, 0);
    assert.strictEqual(s.activity, "", "the session records its activity");
    assert.strictEqual(s.policy, "master-stack", "the existing layout is the default");
}

// One coordinator dispatches both pure layouts without changing the native anchor,
// membership or generation. A legacy session has the old master/stack policy.
{
    const area = rect(0, 34, 1440, 866);
    const master = windowWith({ internalId: "master" });
    const output = { name: "Virtual-1" };
    const session = createSession();
    session.active = true;
    session.master = master;
    session.generation = 7;
    session.output = output;
    session.stack = ["a", "b", "c"].map(id => windowWith({ internalId: id }));
    delete session.policy;
    assert.deepStrictEqual(layoutForSession(session, area, 700, 8), layoutStack(session.stack, area, 700, 8));
    assert.strictEqual(setSessionPolicy(session, "dwindle"), "changed");
    assert.deepStrictEqual(layoutForSession(session, area, 700, 8), layoutDwindle(session.stack, area, 700, 8));
    assert.strictEqual(session.master, master);
    assert.strictEqual(session.generation, 7);
    assert.strictEqual(session.output, output);
    assert.deepStrictEqual(session.stack.map(w => w.internalId), ["a", "b", "c"]);
    assert.strictEqual(setSessionPolicy(session, "dwindle"), "unchanged");
    assert.strictEqual(setSessionPolicy(session, "master-stack"), "changed");
    assert.strictEqual(setSessionPolicy(session, "unknown"), "refused");
    const inactive = createSession();
    assert.strictEqual(setSessionPolicy(inactive, "dwindle"), "refused");
    assert.strictEqual(inactive.policy, "master-stack");
}

assert.ok(eligibleForMaster(windowWith()));
assert.ok(!eligibleForMaster(windowWith({ fullScreen: true })), "fullscreen refused");
assert.ok(!eligibleForMaster(windowWith({ tile: { some: "tile" } })), "tiled refused");
assert.ok(!eligibleForMaster(windowWith({ resizeable: false })), "not resizable refused");
assert.ok(!eligibleForMaster(windowWith({ skipTaskbar: true })), "a window out of the taskbar is not the user's to tile");
assert.ok(!eligibleForMaster(windowWith({ skipSwitcher: true })), "nor one out of the window switcher");
assert.ok(!eligibleForMaster(windowWith({ keepAbove: true })), "an always-on-top window stays floating and is not tiled as master");
assert.ok(!eligibleForStack(windowWith({ keepAbove: true })), "an always-on-top window stays floating and is not tiled in the stack");
// The layout provider leans on these (LayoutProvider.qml, P5): a shell surface - an applet popup,
// a dock, the desktop - is no normal window, so it is never the app a bar's menu acts on, and a
// remembered app that closed, or none at all, is no target either.
assert.ok(!eligibleForMaster(windowWith({ normalWindow: false })), "a window that is not normal refused");
assert.ok(!eligibleForMaster(windowWith({ deleted: true })), "a closing window refused");
assert.ok(!eligibleForMaster(null), "no window refused");
{
    // The XWayland Video Bridge keeps an invisible normal window mapped on the desktop: on
    // the ThinkPad it took a stack cell, and the whole column once the others had left.
    const master = windowWith({});
    const dolphin = windowWith({});
    const bridge = windowWith({ skipTaskbar: true, skipSwitcher: true });
    const pinned = windowWith({ keepAbove: true });
    assert.deepStrictEqual(stackCandidates([pinned, bridge, dolphin, master], master, "1", ""), [dolphin],
        "neither the bridge nor an always-on-top window is a stack candidate");
    const minimizedBridge = windowWith({ skipTaskbar: true, skipSwitcher: true, minimized: true });
    const minimizedPinned = windowWith({ keepAbove: true, minimized: true });
    assert.deepStrictEqual(dormantCandidates([minimizedPinned, minimizedBridge, master], master, "1", ""), [],
        "nor a member-to-be when minimized");
}

// ---------------------------------------------------------------- the candidates

{
    const master = windowWith({});
    const same = windowWith({});
    const otherDesktop = windowWith({ desktops: ["2"] });
    const allDesktops = windowWith({ onAllDesktops: true });
    const otherActivity = windowWith({ activities: ["act-b"] });
    const thisActivity = windowWith({ activities: ["act-a"] });
    const candidates = stackCandidates([master, same, otherDesktop, allDesktops,
                                        otherActivity, thisActivity], master, "1", "act-a");
    assert.ok(candidates.indexOf(same) >= 0, "the same desktop and activity");
    assert.ok(candidates.indexOf(thisActivity) >= 0, "the window's own activity");
    assert.ok(candidates.indexOf(otherDesktop) < 0, "another desktop is not a candidate");
    assert.ok(candidates.indexOf(allDesktops) < 0, "an all-desktops window is not a candidate");
    assert.ok(candidates.indexOf(otherActivity) < 0,
        "a window of another activity is not on this workspace's view");
    assert.strictEqual(candidates.length, 2);
}

{
    // An empty activity (no activity constraint recorded) takes every desktop match.
    const w = windowWith({ activities: ["act-z"] });
    const candidates = stackCandidates([w], null, "1", "");
    assert.strictEqual(candidates.length, 1);
}

// ---------------------------------------------------------------- the layout stack

{
    const candidates = [
        windowWith({ minSize: { width: 100, height: 50 } }),
        windowWith({ minSize: { width: 5000, height: 50 } }),  // too wide
        windowWith({ minSize: { width: 100, height: 50 } }),
    ];
    const area = rect(0, 0, 1000, 800);
    const result = layoutStack(candidates, area, 500, 8);
    assert.strictEqual(result.placed.length, 2, "two feasible");
    assert.strictEqual(result.floated.length, 1, "one floated");
    // The floated window is reported so the caller can unmanage it.
    assert.strictEqual(result.floated[0], candidates[1]);
    // The placed cells fill the column between just the feasible two.
    assert.strictEqual(result.placed[0].rect.height + result.placed[1].rect.height + 8, 800,
        "two cells + gap = area height");
}

// Feasibility is against the cells as they would be for the set being placed: the worst fit
// goes first and the rest are re-tried in the larger cells. A 300 px column with minimum
// heights 100, 100 and 200 has no three-way cells (92-96 px each), but removing the 200 px
// window gives the two that fit ~146 px cells: they place, and only the tall one floats -
// where a single pass against the three-way cells would float all three.
{
    const tall = windowWith({ internalId: "tall", minSize: { width: 1, height: 200 } });
    const two = [
        windowWith({ internalId: "a", minSize: { width: 1, height: 100 } }),
        windowWith({ internalId: "b", minSize: { width: 1, height: 100 } }),
    ];
    const area = rect(0, 0, 1000, 300);
    const result = layoutStack([two[0], tall, two[1]], area, 500, 8);
    assert.strictEqual(result.placed.length, 2, "the two that fit place");
    assert.strictEqual(result.floated.length, 1, "only the tall window floats");
    assert.strictEqual(result.floated[0], tall);
    assert.ok(result.placed[0].rect.height >= 100 && result.placed[1].rect.height >= 100,
        "in cells enlarged by the removal");
    // A window too wide for the column can never fit at any count: it floats first.
    const wide = windowWith({ internalId: "wide", minSize: { width: 900, height: 50 } });
    const r2 = layoutStack([wide, two[0]], area, 500, 8);
    assert.strictEqual(r2.placed.length, 1, "the other one still places");
    assert.strictEqual(r2.floated[0], wide, "the hopeless one floats");
}

// ---------------------------------------------------------------- the dwindle layout

{
    const candidates = ["a", "b", "c", "d"].map(id => windowWith({ internalId: id, focus: id === "a" }));
    const area = rect(0, 34, 1440, 866);
    const expected = [
        [rect(704, 34, 736, 866)],
        [rect(704, 34, 736, 429), rect(704, 471, 736, 429)],
        [rect(704, 34, 736, 429), rect(704, 471, 364, 429), rect(1076, 471, 364, 429)],
        [rect(704, 34, 736, 429), rect(704, 471, 364, 429),
         rect(1076, 471, 364, 210), rect(1076, 689, 364, 211)],
    ];
    for (let count = 1; count <= expected.length; ++count) {
        const result = layoutDwindle(candidates.slice(0, count), area, 700, 8);
        assert.deepStrictEqual(result.floated, [], "all default fixtures fit");
        assert.deepStrictEqual(result.placed.map(p => p.window.internalId), candidates.slice(0, count).map(w => w.internalId));
        assert.deepStrictEqual(result.placed.map(p => p.rect), expected[count - 1], "deterministic cells for " + count);
        for (const cell of result.placed) {
            assert.ok(cell.rect.width > 0 && cell.rect.height > 0, "positive cells");
        }
        for (let i = 0; i < result.placed.length; ++i) {
            for (let j = i + 1; j < result.placed.length; ++j) {
                const a = result.placed[i].rect;
                const b = result.placed[j].rect;
                assert.ok(a.x + a.width <= b.x || b.x + b.width <= a.x
                          || a.y + a.height <= b.y || b.y + b.height <= a.y, "no overlapping cells");
            }
        }
    }
    assert.deepStrictEqual(layoutDwindle([], area, 700, 8), { placed: [], floated: [] });
    const geometry = result => JSON.stringify(result.placed.map(p => ({ id: p.window.internalId, rect: p.rect })));
    const before = geometry(layoutDwindle(candidates, area, 700, 8));
    candidates[0].focus = false;
    candidates[1].focus = true;
    assert.strictEqual(geometry(layoutDwindle(candidates, area, 700, 8)), before,
        "focus-like metadata never changes geometry or order");
}

// Dwindle refuses a cell the client cannot take, then retries the others in the
// larger cells left by the worst fit. There is no corrective geometry loop.
{
    const area = rect(0, 34, 1440, 866);
    const tooWide = windowWith({ internalId: "wide", minSize: { width: 737, height: 1 } });
    const refused = layoutDwindle([tooWide], area, 700, 8);
    assert.deepStrictEqual(refused.placed, []);
    assert.deepStrictEqual(refused.floated, [tooWide]);

    const candidates = [
        windowWith({ internalId: "a", minSize: { width: 700, height: 100 } }),
        windowWith({ internalId: "b", minSize: { width: 500, height: 100 } }),
        windowWith({ internalId: "c", minSize: { width: 500, height: 100 } }),
    ];
    const result = layoutDwindle(candidates, area, 700, 8);
    assert.deepStrictEqual(result.placed.map(p => p.window.internalId), ["a", "c"],
        "the earliest worst fit floats, and the other two fit on retry");
    assert.deepStrictEqual(result.floated.map(w => w.internalId), ["b"]);

    const exact = [windowWith({ internalId: "a" }), windowWith({ internalId: "b" })];
    assert.deepStrictEqual(layoutDwindle(exact, rect(0, 0, 1200, 1000), 0, 0).placed.map(p => p.rect),
        [rect(0, 0, 600, 1000), rect(600, 0, 600, 1000)], "exactly 1.2 splits vertically");
    assert.deepStrictEqual(layoutDwindle(exact, rect(0, 0, 1199, 1000), 0, 0).placed.map(p => p.rect),
        [rect(0, 0, 1199, 500), rect(0, 500, 1199, 500)], "a near-square splits horizontally");

    assert.deepStrictEqual(layoutDwindle([windowWith({})], rect(0, 0, 1, 1), 0, 0).placed.length, 1,
        "a minimum-size window still fits its tiny whole cell without a gap");
    const tiny = layoutDwindle(exact, rect(0, 0, 1, 1), 0, 8);
    assert.deepStrictEqual(tiny.placed, [], "two minimum-size windows never get negative or overlapping cells");
    assert.deepStrictEqual(tiny.floated, exact);

    // A client with no minimum (an X11 window without size hints reports 0x0) still gets no cell
    // without area. Dwindle halves the newest leaf on both axes: at 14 members the fixture's
    // last split leaves two 4x0 cells.
    const hintless = Array.from({ length: 14 }, (_, i) => windowWith({ internalId: "h" + i, minSize: { width: 0, height: 0 } }));
    const deep = layoutDwindle(hintless, area, 700, 8);
    assert.strictEqual(deep.placed.length + deep.floated.length, hintless.length, "every member is placed or floats");
    assert.ok(deep.placed.length > 0, "the members that have room are placed");
    for (const p of deep.placed) {
        assert.ok(p.rect.width > 0 && p.rect.height > 0, "no cell without area is handed out (" + JSON.stringify(p.rect) + ")");
    }
    for (let i = 0; i < deep.placed.length; ++i) {
        for (let j = i + 1; j < deep.placed.length; ++j) {
            const a = deep.placed[i].rect;
            const b = deep.placed[j].rect;
            assert.ok(a.x + a.width <= b.x || b.x + b.width <= a.x
                      || a.y + a.height <= b.y || b.y + b.height <= a.y, "no overlapping cells");
        }
    }
}

// Feasibility is the smallest frame KWin allows: the client minimum plus the decoration, since KWin
// constrains a frame through its client size. A cell between the two would be clamped larger,
// land off its cell and read as the user's hand. Both layouts read the same rule.
{
    const area = rect(0, 34, 1440, 866);
    const decorated = (id, minHeight) => windowWith({ internalId: id, minSize: { width: 200, height: minHeight },
        frameGeometry: rect(100, 100, 420, 350), clientGeometry: rect(100, 150, 420, 300) });
    for (const layout of [layoutStack, layoutDwindle]) {
        const result = layout([decorated("tall", 400), decorated("plain", 150)], area, 700, 8);
        assert.deepStrictEqual(result.floated.map(w => w.internalId), ["tall"],
            layout.name + ": a 400 client minimum under a 50 title bar does not fit a 429 cell");
        assert.deepStrictEqual(result.placed.map(p => p.window.internalId), ["plain"]);
    }
    // Without a client geometry the decoration is unknown and the client minimum stands.
    const bare = windowWith({ internalId: "bare", minSize: { width: 200, height: 400 } });
    assert.deepStrictEqual(layoutDwindle([bare, windowWith({ internalId: "x" })], area, 700, 8).floated, [],
        "a window with no client geometry keeps the client minimum");
    assert.deepStrictEqual(minimumFrameSize(decorated("m", 150)), { width: 200, height: 200 }, "the title bar is added");
    assert.deepStrictEqual(minimumFrameSize(bare), { width: 200, height: 400 }, "nothing is added without a client geometry");
}

// ---------------------------------------------------------------- the focus cycle

assert.deepStrictEqual(focusOrder({ master: "M", stack: ["S1", "S2"] }), ["M", "S1", "S2"]);
{
    const session = { master: "M", stack: ["S1", "S2"] };
    assert.strictEqual(nextInCycle(session, "M"), "S1");
    assert.strictEqual(nextInCycle(session, "S1"), "S2");
    assert.strictEqual(nextInCycle(session, "S2"), "M", "wraps to master");
    assert.strictEqual(previousInCycle(session, "M"), "S2", "wraps to last");
    assert.strictEqual(previousInCycle(session, "S1"), "M");
}

// ---------------------------------------------------------------- the untoggle

{
    const floats = saveFloats([
        { internalId: "a", frameGeometry: rect(10, 20, 100, 50) },
        { internalId: "b", frameGeometry: rect(30, 40, 200, 100) },
    ]);
    assert.strictEqual(floats.a.x, 10);
    assert.strictEqual(floats.a.width, 100);
    assert.strictEqual(floats.b.y, 40);
}

// ---------------------------------------------------------------- the membership decisions

// The workspace filter: one place decides what "on this session's workspace" means for the
// candidates, the managed windows and the leavers (a member that moves away is nobody's).
{
    const on = (desktops, activities, output) => ({ onAllDesktops: false, desktops: desktops, activities: activities, output: output });
    assert.ok(onWorkspace(on(["2"], []), "2", ""), "the session's desktop");
    assert.ok(!onWorkspace(on(["2"], []), "3", ""), "another desktop");
    assert.ok(onWorkspace(on(["2"], []), 2, ""), "a desktop given as a number still matches its string form");
    assert.ok(onWorkspace(on(["2"], []), "2", "a"), "an empty activity list is on every activity");
    assert.ok(onWorkspace(on(["2"], ["a"]), "2", "a"), "the session's activity");
    assert.ok(!onWorkspace(on(["2"], ["a"]), "2", "b"), "another activity");
    assert.ok(!onWorkspace({ onAllDesktops: true, desktops: [], activities: [] }, "2", ""), "all desktops is no single desktop");
    assert.ok(onWorkspace(on(["2"], ["a"]), "2", ""), "a window of every activity is on the session's");
    // VirtualDesktop objects, not strings: KWin hands the scripting API wrappers, and two
    // wrappers of one desktop must compare as one desktop (identity or their id), or tiling
    // on one desktop pulls another one's windows in
    const desk1a = { id: "d-1" };
    const desk1b = { id: "d-1" };
    const desk2 = { id: "d-2" };
    assert.ok(desktopMatches(desk1a, desk1a), "the same wrapper");
    assert.ok(desktopMatches(desk1a, desk1b), "two wrappers of one desktop, by id");
    assert.ok(!desktopMatches(desk1a, desk2), "another desktop's wrapper");
    assert.ok(onWorkspace(on([desk1b], []), desk1a, ""), "the workspace rule reads the wrappers");
    assert.ok(!onWorkspace(on([desk2], []), desk1a, ""), "another desktop's window is not on the session's");
    // the session's output scopes the workspace: the session tiles its own screen
    const outA = { name: "eDP" };
    assert.ok(onWorkspace(on(["2"], [], outA), "2", "", outA), "the session's output");
    assert.ok(!onWorkspace(on(["2"], [], outA), "2", "", { name: "HDMI" }), "another output's window");
    assert.ok(onWorkspace(on(["2"], [], outA), "2", ""), "no output given: every screen's windows");
}

// The stack candidates: stacking order TOP FIRST (KWin's stackingOrder lists the bottom-most
// first, and the stack's first cell and the focus cycle are the top-most window's), this
// output only - a same-desktop window on another screen is not this session's to place.
{
    const out = { name: "eDP" };
    const win = (id, over) => Object.assign({ internalId: id, normalWindow: true, deleted: false, transient: false, modal: false,
        minimized: false, maximizeMode: 0, moveable: true, resizeable: true, onAllDesktops: false,
        desktops: ["2"], activities: [], output: out }, over);
    const master = win("M");
    const top = win("top");
    const bottom = win("bottom");
    const otherScreen = win("hdmi", { output: { name: "HDMI" } });
    const thisScreen = win("edp");
    const c = stackCandidates([bottom, otherScreen, master, top, thisScreen], master, "2", "", out);
    assert.deepStrictEqual(c.map(w => w.internalId), ["edp", "top", "bottom"],
        "top first, this output only: not the master, not the other screen's, down to the bottom-most");
    assert.deepStrictEqual(stackCandidates([bottom, top], master, "2", "").map(w => w.internalId),
        ["top", "bottom"], "without an output, every screen's windows");
}

// The dormant candidates: this workspace's minimized windows at session start. They are not
// stack candidates (they are out of the view), but each rejoins the layout when it is restored
// during the session - so its float is saved and it is watched from the start, not first when
// a restore finds no listener (windowAdded does not fire for it: it was there all along).
{
    const win = (over) => Object.assign({ internalId: "x", normalWindow: true, deleted: false, transient: false, modal: false,
        minimized: false, maximizeMode: 0, moveable: true, resizeable: true, onAllDesktops: false,
        desktops: ["2"], activities: [] }, over);
    const minimized = win({ internalId: "m1", minimized: true, caption: "m1" });
    const otherDesk = win({ internalId: "m2", minimized: true, desktops: ["3"] });
    const visible = win({ internalId: "v1" });
    const master = win({ internalId: "M" });
    const dormant = dormantCandidates([minimized, otherDesk, visible, master], master, "2", "");
    assert.deepStrictEqual(dormant.map(w => w.internalId), ["m1"],
        "this workspace's minimized windows only: not the visible ones, not the master, not another desktop's");
    // a full-screen or manually tiled window keeps that state through a restore: the layout
    // must never overwrite it
    const fullscreen = win({ internalId: "fs", minimized: true, fullScreen: true });
    const tiled = win({ internalId: "tiled", minimized: true, tile: {} });
    assert.deepStrictEqual(dormantCandidates([fullscreen, tiled, minimized], master, "2", "").map(w => w.internalId),
        ["m1"], "full-screen and manually tiled minimized windows are strangers");
}

// A window that arrives already minimized while the session is live is the same member-to-be
// the toggle-on scan watches: for it too, a later restore emits no windowAdded (it was there
// all along), so the live add path must recognize it by the same rule and watch it on arrival
// - or its restore floats over the managed column with no relayout ever coming for it.
{
    assert.ok(eligibleDormant(windowWith({ minimized: true })),
        "a minimized normal window is a member-to-be");
    assert.ok(!eligibleDormant(windowWith({})),
        "a visible window is a stack candidate, not a dormant one");
    assert.ok(!eligibleDormant(windowWith({ minimized: true, fullScreen: true })),
        "full-screen keeps its state through a restore: a relayout must never overwrite it");
    assert.ok(!eligibleDormant(windowWith({ minimized: true, tile: {} })),
        "a manual tile keeps its state through a restore too");
    assert.ok(!eligibleDormant(windowWith({ minimized: true, transient: true })),
        "a transient is a stranger");
    assert.ok(!eligibleDormant(windowWith({ minimized: true, resizeable: false })),
        "not resizable: no cell could hold it");
    assert.ok(!eligibleDormant(windowWith({ minimized: true, deleted: true })),
        "a deleted window is not admitted");
    assert.ok(!eligibleDormant(windowWith({ minimized: true, keepAbove: true })),
        "a minimized always-on-top window is not admitted as dormant");
    // the toggle-on scan and the live add read one rule: with the workspace matched, the
    // scan admits a window exactly when the predicate says member-to-be (the workspace
    // filter itself is the scan's own, on top of the shared rule)
    const ref = (over) => windowWith(Object.assign({ desktops: ["2"] }, over));
    const refs = [ref({ internalId: "r1", minimized: true }),
                  ref({ internalId: "r2", minimized: true, desktops: ["3"] }),
                  ref({ internalId: "r3" })];
    for (const w of refs) {
        assert.strictEqual(eligibleDormant(w),
            dormantCandidates([w], null, w.desktops[0], "").length === 1,
            "dormantCandidates and eligibleDormant agree on " + w.internalId);
    }
}

// What a reflow takes away: a member the layout had placed gets its saved float back before it
// is detached, because it sits at a cell no untoggle can undo; one the layout never placed
// already sits at its own float, and restoring it to itself is a no-op either way.
{
    const placed = { internalId: "p" };
    const neverPlaced = { internalId: "n" };
    const floats = { p: rect(10, 20, 300, 200), n: rect(40, 60, 320, 240) };
    const cells = { p: rect(600, 0, 400, 300) };
    const restores = floatRestores([placed, neverPlaced], floats, cells);
    assert.deepStrictEqual(restores, [{ window: placed, rect: rect(10, 20, 300, 200) }],
        "the placed member's float, and nothing for the never-placed one");
    assert.deepStrictEqual(floatRestores([neverPlaced], floats, {}), [],
        "no cell, no restore: the window keeps its own geometry");
    assert.deepStrictEqual(floatRestores([placed], {}, cells), [],
        "no float saved (a window that joined and was never placed is not drifted either)");
}

// Whether a frame is the tiler's own placement: a member's geometry change that lands exactly
// on its assigned cell is the tiler's own write arriving (the synchronous one or the client's
// late commit of it); anything else is the user's hand.
assert.ok(isOwnCell(rect(600, 0, 400, 300), rect(600, 0, 400, 300)), "the assigned cell");
assert.ok(!isOwnCell(rect(600, 0, 400, 300), rect(601, 0, 400, 300)), "a moved frame");
assert.ok(!isOwnCell(rect(600, 0, 400, 300), rect(600, 0, 399, 300)), "a resized frame");
assert.ok(!isOwnCell(null, rect(600, 0, 400, 300)), "no cell assigned");
// On a fractional scale the frame that lands is the cell as KWin snaps it, not the cell. The
// ThinkPad's 133% output: a 718 px cell landed 717.75 px wide and a 280 px one 280.5 px high
// under a 50.25 px title bar, an X11 window's position moved to the device pixel too, and the
// tiler read each as the user's hand at every session start.
assert.ok(isOwnCell(rect(722, 327, 718, 280), rect(722, 327, 717.75, 280.5), cellSlack(4 / 3)), "the cell as a 133% output lands it");
assert.ok(isOwnCell(rect(722, 34, 718, 866), rect(722.25, 33.75, 717.75, 866.25), cellSlack(4 / 3)), "an X11 window's snapped position too");
assert.ok(!isOwnCell(rect(722, 327, 718, 280), rect(722, 327, 716, 280), cellSlack(4 / 3)), "two pixels narrower is the user's resize");
assert.ok(!isOwnCell(rect(722, 327, 718, 280), rect(724, 327, 718, 280), cellSlack(4 / 3)), "two pixels aside is the user's move");
assert.ok(isOwnCell(rect(600, 0, 400, 300), rect(600, 0, 400, 300.5), cellSlack(2)), "half a pixel under a fractional title bar at 200%");
assert.ok(isOwnCell(rect(722, 34, 718, 866), rect(722, 34, 718 + 2 / 3, 866), cellSlack(0.75)), "a 75% output snaps too");
assert.ok(!isOwnCell(rect(600, 0, 400, 300), rect(600.5, 0, 400, 300), cellSlack(1)), "no slack on a scale of 1");
assert.ok(!isOwnCell(rect(600, 0, 400, 300), rect(600.5, 0, 400, 300)), "nor without one given");
assert.strictEqual(cellSlack(1), 0);
assert.strictEqual(cellSlack(2), 1);
assert.ok(Math.abs(cellSlack(4 / 3) - 1.25) < 1e-9);
assert.ok(Math.abs(cellSlack(0.75) - (0.5 + 4 / 3)) < 1e-9, "a scale below 1 has a coarser grid, not none");
assert.strictEqual(cellSlack(undefined), 0, "an output without a scale is a scale of 1");
assert.strictEqual(cellSlack(0), 0);

// Whether a released master still stands on its tile: the tile's corner, at the tile's size or
// the fit the native layer gave it inside the tile. The tiler then returns it at once, without
// waiting for the client to answer the release's configure.
{
    const masterTile = rect(4, 38, 714, 858);
    assert.ok(onMasterTile(masterTile, rect(4, 38, 714, 858), 1), "the tile's rectangle");
    assert.ok(onMasterTile(masterTile, rect(4, 38, 714, 858), 4 / 3), "a tile on the output's pixels at 133%");
    assert.ok(!onMasterTile(masterTile, rect(4, 38, 713, 858), 1), "no fit on a scale of 1: a pixel narrower was resized");
    // The fork's fit at a fractional scale: a 654x892 tile at 133% holds a 654x891.75 frame,
    // or 654x891 under a title bar; at 125% a 652.8x891.2 one.
    assert.ok(onMasterTile(rect(4, 4, 654, 892), rect(4, 4, 654, 891.75), 4 / 3), "the fit at 133%");
    assert.ok(onMasterTile(rect(4, 4, 654, 892), rect(4, 4, 654, 891), 4 / 3), "the fit under a title bar");
    assert.ok(onMasterTile(rect(4, 4, 654, 892), rect(4, 4, 652.8, 891.2), 1.25), "the fit at 125%");
    assert.ok(!onMasterTile(rect(4, 4, 654, 892), rect(4, 4, 654, 889), 4 / 3), "three pixels short is not a fit");
    assert.ok(!onMasterTile(rect(4, 4, 654, 892), rect(4, 4, 654.75, 892), 4 / 3), "larger than the tile is not one either");
    assert.ok(!onMasterTile(rect(4, 4, 654, 892), rect(4.75, 4, 654, 891.75), 4 / 3), "the fit keeps the tile's corner");
    assert.ok(!onMasterTile(masterTile, rect(300, 200, 600, 400), 4 / 3), "a master the user moved");
    assert.ok(!onMasterTile(masterTile, rect(0, 34, 1440, 866), 4 / 3), "a maximized master");
    assert.ok(!onMasterTile(null, rect(4, 38, 714, 858), 1), "no tile known");
    assert.ok(!onMasterTile(masterTile, null, 1));
    assert.strictEqual(tileFitShort(1), 0);
    assert.strictEqual(tileFitShort(undefined), 0);
    assert.strictEqual(tileFitShort(2), 0, "every whole pixel is on a whole scale's grid: no fit there");
    assert.ok(!onMasterTile(masterTile, rect(4, 38, 713, 858), 2), "a pixel narrower at 200% was resized");
    assert.ok(Math.abs(tileFitShort(4 / 3) - 2.5) < 1e-9);
    assert.ok(Math.abs(tileFitShort(1.5) - (1 + 2 / 1.5)) < 1e-9);
}

// Where a released master may be returned to: a frame that shows on a live screen, half off an
// edge included (it floated there), never one on a display that is gone.
{
    const screens = [rect(0, 0, 1440, 900)];
    assert.ok(touchesScreen(rect(100, 100, 600, 400), screens));
    assert.ok(touchesScreen(rect(1100, 100, 600, 400), screens), "more than half off the right edge");
    assert.ok(touchesScreen(rect(-500, -300, 600, 400), screens), "off the top-left corner");
    assert.ok(!touchesScreen(rect(1500, 60, 620, 520), screens), "on a display that is gone");
    assert.ok(!touchesScreen(rect(1440, 0, 600, 400), screens), "touching the edge from outside shows nothing");
    assert.ok(touchesScreen(rect(1500, 60, 620, 520), screens.concat([rect(1440, 0, 1280, 800)])));
    assert.ok(!touchesScreen(null, screens));
    assert.ok(!touchesScreen(rect(100, 100, 600, 400), []));
    assert.ok(sameRect(rect(40, 80, 620, 420), rect(40, 80, 620, 420)));
    assert.ok(sameRect(rect(102, 102, 200.8, 100.8), rect(102, 102, 200.79999999999995, 100.80000000000001)), "the last bits of a frame");
    assert.ok(!sameRect(rect(40, 80, 620, 420), rect(40, 80, 620, 420.25)), "a quarter pixel is another frame");
    assert.ok(!sameRect(null, rect(40, 80, 620, 420)));
}

// A window reference the tiler may still use. KWin's closing window has deleted === true; a
// reference to a destroyed window is a truthy object whose every property reads undefined, so
// "not deleted" would be true of it.
assert.ok(alive(windowWith({})), "an open window");
assert.ok(!alive(windowWith({ deleted: true })), "a closing window");
assert.ok(!alive({}), "a destroyed window: every property undefined");
assert.ok(!alive(null));
assert.ok(!alive(undefined));

// Every read of a window's deleted in the placement script (main.qml, Tiling.js, Placement.js) goes through alive(): KWin marks a closing
// window deleted and destroys it a moment later, and every property of the destroyed one reads
// undefined - deleted too, so a bare "not deleted" is true of it (#182; snap groups' race, #181).
// Comments aside, alive() itself is the one place that reads it.
{
    const dir = path.join(__dirname, "..", "scripts", "plasmafusion-placement", "contents", "ui");
    const blank = (text) => text.replace(/[^\n]/g, " ");
    const reads = [];
    for (const name of fs.readdirSync(dir).filter((n) => /\.(qml|js)$/.test(n)).sort()) {
        const text = fs.readFileSync(path.join(dir, name), "utf8")
            .replace(/\/\*[\s\S]*?\*\//g, blank)
            .replace(/function alive\(\w*\) \{[^}]*\}/, blank);
        text.split("\n").forEach((line, i) => {
            if (/\.deleted\b/.test(line.replace(/\/\/.*$/, ""))) {
                reads.push(name + ":" + (i + 1));
            }
        });
    }
    assert.deepStrictEqual(reads, [], "a window's deleted read outside alive()");
}

// A float given back while the cell's configure was in flight: the client's answer to the cell
// lands afterwards. It is that when the frame is the cell and KWin is not (any longer) asking
// for the float; a window whose request is still the float is on its way there.
{
    const pending = { float: rect(660, 120, 560.25, 521.25), cell: rect(722, 34, 718, 866) };
    const landed = rect(722, 34, 717.75, 866.25); // the cell on a 133% output's pixels
    const slack = cellSlack(4 / 3);
    assert.ok(staleCellLanding(pending, landed, rect(722, 34, 717.75, 866.25), slack), "the cell landed and is KWin's request now");
    assert.ok(staleCellLanding(pending, landed, null, slack), "the cell landed, no request to read");
    assert.ok(!staleCellLanding(pending, landed, rect(660, 120, 560.25, 521.25), slack), "KWin still asks for the float");
    assert.ok(!staleCellLanding(pending, rect(660, 120, 560.25, 521.25), rect(660, 120, 560.25, 521.25), slack), "the float landed");
    assert.ok(!staleCellLanding(pending, rect(300, 200, 500, 400), rect(300, 200, 500, 400), slack), "another frame: the user's or the app's own");
    assert.ok(!staleCellLanding(null, landed, null, slack), "nothing pending");
    assert.ok(!staleCellLanding({ float: pending.float }, landed, null, slack), "no cell remembered");
}

// The native layer's answers the tiler asks again about, and no others: an unsettled window
// or one still on its tile (settleWindow), a busy or not-yet-eligible one (admitTile).
assert.deepStrictEqual([0, 1, 2, 3, 4, 5, -1].filter(settleAgain), [3, 4]);
assert.deepStrictEqual([0, 1, 2, 3, 4, 5, 6, 7, 8, -1].filter(admitAgain), [3, 7]);
{
    const s = createSession();
    assert.strictEqual(s.masterFloat, null, "no master float before a session");
    assert.strictEqual(s.masterTile, null, "no master tile before a layout");
}

// The toggle's view comparison: the desktop AND the activity AND the output. The session is
// per-workspace and per-screen everywhere else (onWorkspace); the toggle must read the same
// scoping - a shortcut invoked while another output is the active screen ends that session
// there and tiles the current screen, it does not silently untoggle the old one and return.
{
    const outA = { name: "A" };
    const outB = { name: "B" };
    const view = (over) => {
        const s = createSession();
        s.active = true;
        return Object.assign(s, { desktop: "2", activity: "act1", output: outA }, over);
    };
    assert.ok(sameView(view({}), "2", "act1", outA), "the session's own view");
    assert.ok(!sameView(view({}), "2", "act1", outB),
        "another output is another workspace: the toggle there tiles it, not untoggles this");
    assert.ok(!sameView(view({}), "3", "act1", outA), "another desktop");
    assert.ok(!sameView(view({}), "2", "act2", outA), "another activity");
    assert.ok(sameView(view({ activity: "" }), "2", "any", outA),
        "an empty activity matches every activity, as the toggle always did");
    assert.ok(!sameView(view({ activity: "" }), "2", "any", outB),
        "but not another output");
    // desktop wrappers compare by id (desktopMatches), the output by identity - the one rule
    // onWorkspace reads for both
    assert.ok(sameView(view({ desktop: { id: 7 } }), { id: 7 }, "act1", outA),
        "two wrappers of one desktop are one view");
    assert.ok(!sameView(view({}), "2", "act1", { name: "A" }),
        "a look-alike output object is not the session's output");
}

{
    assert.strictEqual(planWorkspaceMasterStack(["a", "b", "c"], "a", { x: 0, y: 0, width: 1000, height: 5 }, 8, 0.4, () => ({ width: 1, height: 1 })), null,
        "workspace Master/Stack rejects short work areas whose stack rows would go non-positive or out of bounds");
    assert.strictEqual(planWorkspaceMasterStack(["a", "b"], "a", { x: 0, y: 0, width: 4, height: 800 }, 8, 0.5, () => ({ width: 1, height: 1 })), null,
        "workspace Master/Stack rejects narrow work areas with non-positive master/stack width");
    assert.strictEqual(planWorkspaceMasterStack(["a"], "a", { x: 0, y: 0, width: 0, height: 800 }, 8, 0.4, () => ({ width: 1, height: 1 })), null,
        "workspace Master/Stack rejects zero-sized work area");
    const valid = planWorkspaceMasterStack(["a", "b", "c"], "b", { x: 10, y: 34, width: 1000, height: 600 }, 8, 0.4, () => ({ width: 50, height: 40 }));
    assert.ok(valid && valid.cells.length === 3 && valid.cells[0].id === "b", "workspace Master/Stack plans valid focused master + stack");
    for (const cell of valid.cells) {
        const r = cell.rect;
        assert.ok(r.width > 0 && r.height > 0 && r.x >= 10 && r.y >= 34 && r.x + r.width <= 1010 && r.y + r.height <= 634,
            "every planned cell stays strictly inside the work area");
    }

    // BE-10: Master/Stack flexes master width upward when master minWidth exceeds rigid MasterFraction
    // (e.g. System Settings 907x634 + Konsole/Dolphin/KWrite 508px max stack minWidth on 1440x866).
    const mins = {
        settings: { width: 907, height: 634 },
        konsole: { width: 320, height: 200 },
        dolphin: { width: 420, height: 200 },
        kwrite: { width: 508, height: 200 },
    };
    const flexed = planWorkspaceMasterStack(["settings", "konsole", "dolphin", "kwrite"], "settings",
        rect(0, 34, 1440, 866), 8, 0.55, id => mins[id]);
    assert.ok(flexed && flexed.cells.length === 4, "System Settings must fit Master/Stack on 1440x866 by flexing master width");
    assert.ok(flexed.cells[0].rect.width >= 907, "master cell honors 907px minimum width");
    assert.ok(flexed.cells[1].rect.width >= 508, "stack column honors 508px maximum stack minimum width");
    assert.strictEqual(flexed.cells[0].rect.width + 8 + flexed.cells[1].rect.width, 1440);

    // Master/Stack also flexes master width downward when a stack window requires more width.
    const wideStack = planWorkspaceMasterStack(["small", "wide"], "small",
        rect(0, 34, 1440, 866), 8, 0.55, id => id === "wide" ? { width: 900, height: 200 } : { width: 200, height: 200 });
    assert.ok(wideStack && wideStack.cells.length === 2, "Master/Stack flexes master downward for a wide stack window");
    assert.ok(wideStack.cells[0].rect.width >= 200 && wideStack.cells[1].rect.width >= 900);
    assert.strictEqual(wideStack.cells[0].rect.width + 8 + wideStack.cells[1].rect.width, 1440);

    // Still refuses cleanly when masterMinW + gap + stackMaxMinW > area.width.
    const tooWideTotal = planWorkspaceMasterStack(["settings", "huge"], "settings",
        rect(0, 34, 1440, 866), 8, 0.55, id => id === "settings" ? { width: 907, height: 200 } : { width: 600, height: 200 });
    assert.strictEqual(tooWideTotal, null, "refuses cleanly when combined minimums exceed work area width");

    // Arch full profile: Alt-Tab leaves Dolphin focused and System Settings in the stack.
    const archMinimum = id => ({
        dolphin: { width: 150, height: 200 },
        settings: { width: 907, height: 684 },
        konsole: { width: 175, height: 200 }
    })[id];
    const rows = (stack, height) => planWorkspaceMasterStack(["dolphin", ...stack], "dolphin",
        rect(0, 34, 1920, height), 8, 0.5, archMinimum);
    const tallFirst = rows(["settings", "konsole"], 1166);
    assert.ok(tallFirst, "a tall stack window fits by moving the divider");
    assert.deepStrictEqual(tallFirst.cells.map(c => c.rect), [
        rect(0, 34, 956, 1166), rect(964, 34, 956, 684), rect(964, 726, 956, 474)
    ]);
    const tallLast = rows(["konsole", "settings"], 892);
    assert.deepStrictEqual(tallLast.cells.slice(1).map(c => c.rect), [
        rect(964, 34, 956, 200), rect(964, 242, 956, 684)
    ], "reserve the last row's minimum and the gap at an exact fit");
    assert.strictEqual(rows(["konsole", "settings"], 891), null, "one pixel too short must still fail");
    const roomy = rows(["settings", "konsole"], 1401);
    assert.deepStrictEqual(roomy.cells.map(c => c.rect.height), [1401, 697, 696],
        "preserve endpoint rounding when equal rows fit");
}

// BE-6: X11/XWayland detection supports both explicit x11Client flag and KWin's QObject class string.
{
    assert.strictEqual(typeof isX11Window, "function", "Tiling.isX11Window must exist");
    assert.strictEqual(isX11Window(windowWith({ x11Client: true })), true);
    assert.strictEqual(isX11Window({ toString: () => "KWin::X11Window(0x55ab1234)" }), true);
    assert.strictEqual(isX11Window({ toString: () => "KWin::XdgToplevelWindow(0x55ab5678)" }), false);
    assert.strictEqual(isX11Window(windowWith({})), false);
    assert.strictEqual(isX11Window(null), false);
}

// P1: Picture-in-Picture heuristic, AutoFloatApps list matching, and SmartGaps effectiveGap.
{
    assert.strictEqual(typeof isPictureInPicture, "function", "Tiling.isPictureInPicture must exist");
    assert.strictEqual(isPictureInPicture({ caption: "Picture-in-Picture" }), true);
    assert.strictEqual(isPictureInPicture({ caption: "Picture in picture" }), true);
    assert.strictEqual(isPictureInPicture({ captionNormal: "Picture-in-Picture", caption: "Picture-in-Picture" }), true);
    assert.strictEqual(isPictureInPicture({ windowRole: "PictureInPicture", caption: "Video" }), true);
    assert.strictEqual(isPictureInPicture({ caption: "CSS Picture-in-Picture Guide — Mozilla Firefox" }), false,
        "normal browser window mentioning PiP in page title must not auto-float");
    assert.strictEqual(isPictureInPicture({ caption: "Konsole" }), false);

    assert.strictEqual(typeof matchesAppList, "function", "Tiling.matchesAppList must exist");
    assert.strictEqual(matchesAppList(["org.kde.kcalc", "kcalc"], "kcalc, org.kde.spectacle"), true);
    assert.strictEqual(matchesAppList(["org.kde.spectacle"], "kcalc, org.kde.spectacle"), true);
    assert.strictEqual(matchesAppList(["org.kde.konsole"], "kcalc, org.kde.spectacle"), false);
    assert.strictEqual(matchesAppList(["org.kde.konsole"], ""), false);

    assert.strictEqual(typeof effectiveGap, "function", "Tiling.effectiveGap must exist");
    assert.strictEqual(effectiveGap(12, 1, true), 0, "SmartGaps removes gap for single window");
    assert.strictEqual(effectiveGap(12, 0, true), 0, "SmartGaps removes gap for empty view");
    assert.strictEqual(effectiveGap(12, 2, true), 12, "SmartGaps restores configured gap at 2+ windows");
    assert.strictEqual(effectiveGap(12, 1, false), 12, "SmartGaps off keeps configured gap");
    assert.strictEqual(effectiveGap(99, 2, false), 48, "effectiveGap clamps to 48px ceiling");
    assert.strictEqual(effectiveGap(-4, 2, false), 0, "effectiveGap clamps to 0px floor");
}

// P1: 2D spatial neighbor lookup and cyclic list helpers.
{
    assert.strictEqual(typeof findNeighbor, "function", "Tiling.findNeighbor must exist");
    assert.strictEqual(typeof nextInList, "function", "Tiling.nextInList must exist");
    assert.strictEqual(typeof previousInList, "function", "Tiling.previousInList must exist");

    // 4-window Dwindle: A left [0,34,716,866], B top-right [724,34,716,429],
    // C bottom-mid [724,471,354,429], D bottom-right [1086,471,354,429].
    const cells = [
        { id: "a", rect: rect(0, 34, 716, 866) },
        { id: "b", rect: rect(724, 34, 716, 429) },
        { id: "c", rect: rect(724, 471, 354, 429) },
        { id: "d", rect: rect(1086, 471, 354, 429) },
    ];
    assert.strictEqual(findNeighbor(cells, "a", "right"), "b", "from full-height left, right picks top-right neighbor");
    assert.strictEqual(findNeighbor(cells, "a", "left"), null);
    assert.strictEqual(findNeighbor(cells, "a", "up"), null);
    assert.strictEqual(findNeighbor(cells, "a", "down"), null);
    assert.strictEqual(findNeighbor(cells, "b", "left"), "a");
    assert.strictEqual(findNeighbor(cells, "b", "down"), "c");
    assert.strictEqual(findNeighbor(cells, "b", "right"), null);
    assert.strictEqual(findNeighbor(cells, "c", "right"), "d");
    assert.strictEqual(findNeighbor(cells, "c", "left"), "a");
    assert.strictEqual(findNeighbor(cells, "c", "up"), "b");
    assert.strictEqual(findNeighbor(cells, "c", "down"), null);
    assert.strictEqual(findNeighbor(cells, "d", "left"), "c");
    assert.strictEqual(findNeighbor(cells, "d", "up"), "b");
    assert.strictEqual(findNeighbor(cells, "d", "right"), null);

    // Master/Stack 3-row stack: middle stack window left -> master, up -> top, down -> bottom.
    const msCells = [
        { id: "m", rect: rect(0, 34, 716, 866) },
        { id: "s1", rect: rect(724, 34, 716, 283) },
        { id: "s2", rect: rect(724, 325, 716, 284) },
        { id: "s3", rect: rect(724, 617, 716, 283) },
    ];
    assert.strictEqual(findNeighbor(msCells, "m", "right"), "s2", "center-aligned right picks middle stack cell");
    assert.strictEqual(findNeighbor(msCells, "s2", "up"), "s1");
    assert.strictEqual(findNeighbor(msCells, "s2", "down"), "s3");
    assert.strictEqual(findNeighbor(msCells, "s2", "left"), "m");
    assert.strictEqual(findNeighbor(msCells, "s3", "left"), "m");

    assert.strictEqual(nextInList(["a", "b", "c"], "a"), "b");
    assert.strictEqual(nextInList(["a", "b", "c"], "c"), "a");
    assert.strictEqual(nextInList(["a", "b", "c"], "other"), "a");
    assert.strictEqual(previousInList(["a", "b", "c"], "a"), "c");
    assert.strictEqual(previousInList(["a", "b", "c"], "b"), "a");
    assert.strictEqual(previousInList(["a", "b", "c"], "other"), "c");
    assert.strictEqual(nextInList([], "a"), null);
    assert.strictEqual(previousInList([], "a"), null);
}

// P2/P3: isDesktopLayout includes "columns", planWorkspaceColumns water-filling & rounding,
// and findDragSwapTarget center-60% + 24px edge-margin hit-testing.
{
    assert.strictEqual(typeof isDesktopLayout, "function", "Tiling.isDesktopLayout must exist");
    assert.strictEqual(isDesktopLayout("floating"), true);
    assert.strictEqual(isDesktopLayout("master-stack"), true);
    assert.strictEqual(isDesktopLayout("dwindle"), true);
    assert.strictEqual(isDesktopLayout("columns"), true, "columns is a valid 4th desktop layout");
    assert.strictEqual(isDesktopLayout("grid"), false);
    assert.strictEqual(isDesktopLayout(""), false);
    assert.strictEqual(isDesktopLayout(null), false);

    assert.strictEqual(typeof planWorkspaceColumns, "function", "Tiling.planWorkspaceColumns must exist");
    const area = rect(0, 34, 1440, 866);
    const defaultMin = () => ({ width: 100, height: 100 });

    // Empty & invalid area handling.
    assert.deepStrictEqual(planWorkspaceColumns([], "", area, 8, 0, defaultMin), { tree: null, cells: [] });
    assert.strictEqual(planWorkspaceColumns(["a"], "a", rect(0, 34, 0, 866), 8, 0, defaultMin), null);
    assert.strictEqual(planWorkspaceColumns(["a"], "a", rect(0, 34, 1440, 0), 8, 0, defaultMin), null);
    assert.strictEqual(planWorkspaceColumns(["a"], "a", null, 8, 0, defaultMin), null);

    // 1 window fills the entire work area (SmartGaps gap=0 or non-zero gap still fills 100%).
    const single = planWorkspaceColumns(["a"], "a", area, 0, 0, defaultMin);
    assert.ok(single && single.tree === null && single.cells.length === 1);
    assert.deepStrictEqual(single.cells[0], { id: "a", rect: rect(0, 34, 1440, 866) });
    assert.strictEqual(planWorkspaceColumns(["a"], "a", area, 0, 0, () => ({ width: 1500, height: 100 })), null,
        "single window wider than area rejected");
    assert.strictEqual(planWorkspaceColumns(["a"], "a", area, 0, 0, () => ({ width: 100, height: 900 })), null,
        "single window taller than area rejected");

    // Equal mode (focusFraction <= 0): 2, 3, and 4 columns with flush right edge and exact gaps.
    const eq2 = planWorkspaceColumns(["a", "b"], "b", area, 8, 0, defaultMin);
    assert.ok(eq2 && eq2.cells.length === 2);
    assert.deepStrictEqual(eq2.cells.map(c => c.id), ["a", "b"], "preserves left-to-right column order regardless of focusedId");
    assert.deepStrictEqual(eq2.cells[0].rect, rect(0, 34, 716, 866));
    assert.deepStrictEqual(eq2.cells[1].rect, rect(724, 34, 716, 866));

    const eq3 = planWorkspaceColumns(["a", "b", "c"], "", area, 8, 0, defaultMin);
    assert.ok(eq3 && eq3.cells.length === 3);
    assert.strictEqual(eq3.cells[0].rect.x, 0);
    assert.strictEqual(eq3.cells[1].rect.x, eq3.cells[0].rect.x + eq3.cells[0].rect.width + 8);
    assert.strictEqual(eq3.cells[2].rect.x, eq3.cells[1].rect.x + eq3.cells[1].rect.width + 8);
    assert.strictEqual(eq3.cells[2].rect.x + eq3.cells[2].rect.width, 1440, "3-column flush right edge");
    assert.ok(Math.max(...eq3.cells.map(c => c.rect.width)) - Math.min(...eq3.cells.map(c => c.rect.width)) <= 1,
        "equal columns differ by at most 1px");

    const eq4 = planWorkspaceColumns(["a", "b", "c", "d"], "", rect(10, 34, 1441, 866), 8, 0, defaultMin);
    assert.ok(eq4 && eq4.cells.length === 4);
    assert.strictEqual(eq4.cells[0].rect.x, 10);
    assert.strictEqual(eq4.cells[3].rect.x + eq4.cells[3].rect.width, 1451, "4-column odd-width flush right edge");
    for (let i = 1; i < eq4.cells.length; ++i) {
        assert.strictEqual(eq4.cells[i].rect.x - (eq4.cells[i - 1].rect.x + eq4.cells[i - 1].rect.width), 8, "exact gap");
        assert.strictEqual(eq4.cells[i].rect.y, 34);
        assert.strictEqual(eq4.cells[i].rect.height, 866);
    }

    // Equal mode water-filling: wide minimum column (e.g. System Settings 900px) clamps to 900px
    // while peers split remaining 524px evenly (262px each).
    const eqWater = planWorkspaceColumns(["a", "b", "c"], "", area, 8, 0,
        id => id === "b" ? { width: 900, height: 200 } : { width: 200, height: 200 });
    assert.ok(eqWater && eqWater.cells.length === 3);
    assert.deepStrictEqual(eqWater.cells.map(c => c.rect.width), [262, 900, 262],
        "equal mode water-filling honors 900px minW on middle column and splits remainder evenly");
    assert.strictEqual(eqWater.cells[2].rect.x + eqWater.cells[2].rect.width, 1440);

    // Focused-Wide mode (focusFraction = 0.6): emphasized column gets 60%, peers split 40% equally.
    const fw3 = planWorkspaceColumns(["a", "b", "c"], "b", area, 8, 0.6, defaultMin);
    assert.ok(fw3 && fw3.cells.length === 3);
    assert.deepStrictEqual(fw3.cells.map(c => c.id), ["a", "b", "c"], "focused-wide keeps column order");
    assert.deepStrictEqual(fw3.cells.map(c => c.rect.width), [285, 854, 285],
        "focused-wide 0.6 on 1424px avail gives 854px to focused column and 285px to each peer");
    assert.strictEqual(fw3.cells[2].rect.x + fw3.cells[2].rect.width, 1440);

    // Focused-Wide water-filling: peer with large minW (400px > 284.8px) clamps to 400px and
    // remaining 1024px splits 0.6:0.2 (3:1 -> 768px and 256px).
    const fwWater = planWorkspaceColumns(["a", "b", "c"], "a", area, 8, 0.6,
        id => id === "b" ? { width: 400, height: 200 } : { width: 200, height: 200 });
    assert.ok(fwWater && fwWater.cells.length === 3);
    assert.deepStrictEqual(fwWater.cells.map(c => c.rect.width), [768, 400, 256],
        "focused-wide water-filling clamps wide peer and preserves proportional split on remaining columns");
    assert.strictEqual(fwWater.cells[2].rect.x + fwWater.cells[2].rect.width, 1440);

    // Focused-Wide water-filling when focused column itself needs MORE than focusFraction (900px).
    const fwWideFocus = planWorkspaceColumns(["a", "b", "c"], "a", area, 8, 0.6,
        id => id === "a" ? { width: 900, height: 200 } : { width: 200, height: 200 });
    assert.ok(fwWideFocus && fwWideFocus.cells.length === 3);
    assert.deepStrictEqual(fwWideFocus.cells.map(c => c.rect.width), [900, 262, 262]);

    // Fractional minW uses Math.ceil(minW) and exact fit (sum(ceil(minW)) + totalGap === area.width) succeeds.
    const exactFit = planWorkspaceColumns(["a", "b", "c"], "a", area, 8, 0.6,
        id => id === "a" ? { width: 600.2, height: 200 } : { width: 411.1, height: 200 });
    // ceil(600.2)=601, ceil(411.1)=412, 412 -> 601 + 412 + 412 = 1425 > 1424 -> must refuse!
    assert.strictEqual(exactFit, null, "sum(Math.ceil(minW)) + totalGap > area.width refuses cleanly");
    const exactFitOk = planWorkspaceColumns(["a", "b", "c"], "a", area, 8, 0.6,
        id => id === "a" ? { width: 599.2, height: 200 } : { width: 411.1, height: 200 });
    // 600 + 412 + 412 = 1424 === avail!
    assert.ok(exactFitOk && exactFitOk.cells.length === 3);
    assert.deepStrictEqual(exactFitOk.cells.map(c => c.rect.width), [600, 412, 412]);
    assert.strictEqual(exactFitOk.cells[2].rect.x + exactFitOk.cells[2].rect.width, 1440);

    // Fractional work-area width (e.g. 100.5, gap 0, 60% first column, minWidths [1, 50]):
    // must not round up the first column to 51 and starve the last column below its 50px minimum.
    const fracFit = planWorkspaceColumns(["a", "b"], "a", rect(0, 0, 100.5, 100), 0, 0.6,
        id => id === "a" ? { width: 1, height: 1 } : { width: 50, height: 1 });
    assert.ok(fracFit && fracFit.cells.length === 2,
        "fractional available width fits without rounding up past the last column's minimum");
    assert.deepStrictEqual(fracFit.cells.map(c => c.rect.width), [50, 50.5]);
    assert.strictEqual(fracFit.cells[1].rect.x + fracFit.cells[1].rect.width, 100.5);

    const frac3 = planWorkspaceColumns(["a", "b", "c"], "", rect(0, 0, 100.8, 100), 0, 0,
        () => ({ width: 1, height: 1 }));
    assert.ok(frac3 && frac3.cells.length === 3, "fractional 3-column equal fit leaves fractional remainder on last column");
    assert.deepStrictEqual(frac3.cells.map(c => c.rect.width), [34, 33, 33.8]);
    assert.strictEqual(frac3.cells[2].rect.x + frac3.cells[2].rect.width, 100.8);

    // Height overflow in multi-column refuses cleanly.
    assert.strictEqual(planWorkspaceColumns(["a", "b"], "a", area, 8, 0,
        id => id === "b" ? { width: 200, height: 867 } : { width: 200, height: 200 }), null,
        "any column with minH > area.height refuses cleanly");

    // Missing/non-finite minimumFor rejects cleanly.
    assert.strictEqual(planWorkspaceColumns(["a", "b"], "a", area, 8, 0, () => null), null);
    assert.strictEqual(planWorkspaceColumns(["a", "b"], "a", area, 8, 0, () => ({ width: NaN, height: 100 })), null);

    // ---------------------------------------------------------------- findDragSwapTarget
    assert.strictEqual(typeof findDragSwapTarget, "function", "Tiling.findDragSwapTarget must exist");
    const dragCells = [
        { id: "left", rect: rect(0, 34, 716, 866) },
        { id: "topRight", rect: rect(724, 34, 716, 429) },
        { id: "botRight", rect: rect(724, 471, 716, 429) },
    ];
    // Center of peer topRight [724, 34, 716, 429] -> center (1082, 248.5), inner 60% is x:[867.2, 1296.8], y:[119.8, 377.2].
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 1082, y: 248 }, area), "topRight",
        "drop in peer center 60% returns peer id");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 868, y: 120 }, area), "topRight",
        "drop just inside top-left corner of peer center 60% matches");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 1296, y: 377 }, area), "topRight",
        "drop just inside bottom-right corner of peer center 60% matches");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 800, y: 248 }, area), null,
        "drop in peer outer 20% left border returns null (falls through to float)");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 1350, y: 248 }, area), null,
        "drop in peer outer 20% right border returns null");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 1082, y: 80 }, area), null,
        "drop in peer outer 20% top border returns null");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 1082, y: 410 }, area), null,
        "drop in peer outer 20% bottom border returns null");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 720, y: 248 }, area), null,
        "drop in inter-tile gap returns null");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 358, y: 467 }, area), null,
        "drop on dragged window's own cell returns null");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 1082, y: 685 }, area), "botRight",
        "drop in bottom-right peer center 60% returns botRight");

    // Outer edge margin (24px): even with innerRatio=1.0, drops within 24px of any outer edge of area return null!
    assert.strictEqual(findDragSwapTarget(dragCells, "topRight", { x: 12, y: 467 }, area, 1.0, 24), null,
        "left edge within 24px rejected so KWin edge-snap wins");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 1425, y: 248 }, area, 1.0, 24), null,
        "right edge within 24px rejected so KWin edge-snap wins");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 1082, y: 50 }, area, 1.0, 24), null,
        "top edge within 24px (area.y=34 + 24 = 58) rejected so KWin top-edge maximize wins");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 1082, y: 885 }, area, 1.0, 24), null,
        "bottom edge within 24px (900 - 24 = 876) rejected");
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 1082, y: 59 }, area, 1.0, 24), "topRight",
        "just outside 24px top edge margin with innerRatio=1.0 matches");

    // Single cell / invalid inputs return null.
    assert.strictEqual(findDragSwapTarget([{ id: "only", rect: area }], "only", { x: 720, y: 467 }, area), null);
    assert.strictEqual(findDragSwapTarget(dragCells, "left", null, area), null);
    assert.strictEqual(findDragSwapTarget(dragCells, "left", { x: 1082, y: 248 }, null), null);
}

console.log("tiling.test.js: ok");
