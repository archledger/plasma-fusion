// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of the scratchpad and sticky-floating KWin script's pure logic (contents/ui/Scratchpad.js),
// and a static check that no file in the script reads a window's deleted outside Scratchpad.alive.
// Run: node packages/kwin/tests/scratchpad.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "scripts", "plasmafusion-scratchpad", "contents", "ui", "Scratchpad.js");
vm.runInThisContext(
    fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (l) => " ".repeat(l.length)),
    { filename: pathToFileURL(file).href }
);

const {
    DEFAULT_WIDTH_PERCENT,
    DEFAULT_HEIGHT_PERCENT,
    MIN_WIDTH_PERCENT,
    MAX_WIDTH_PERCENT,
    MIN_HEIGHT_PERCENT,
    MAX_HEIGHT_PERCENT,
    TOP_MARGIN_PX,
    alive,
    widthPercent,
    heightPercent,
    normalizePosition,
    normalizeBool,
    normalizeConfig,
    eligibleForScratchpad,
    eligibleForSticky,
    isValidRect,
    cloneRect,
    computeScratchpadRect,
    fitsInArea,
    resolveLiveDesktop,
    resolveLiveDesktops,
    resolveLiveOutput,
    captureWindowState,
    captureStickyState,
    toggleScratchpadAction,
    assignScratchpadAction,
    stickyToggleAction,
    shouldAutoHideOnBlur,
} = globalThis;

// Helper to construct a fake KWin window view with safe defaults.
const mkWin = (overrides) => ({
    internalId: "win-1",
    deleted: false,
    normalWindow: true,
    specialWindow: false,
    popupWindow: false,
    modal: false,
    moveable: true,
    resizeable: true,
    minimized: false,
    keepAbove: false,
    onAllDesktops: false,
    skipTaskbar: false,
    skipSwitcher: false,
    skipPager: false,
    desktops: [{ id: "d1", name: "Work" }],
    output: { name: "eDP-1" },
    frameGeometry: { x: 120, y: 140, width: 800, height: 500 },
    ...overrides,
});

// ---- constants match KConfigXT defaults and bounds
assert.strictEqual(DEFAULT_WIDTH_PERCENT, 72);
assert.strictEqual(DEFAULT_HEIGHT_PERCENT, 62);
assert.strictEqual(MIN_WIDTH_PERCENT, 30);
assert.strictEqual(MAX_WIDTH_PERCENT, 95);
assert.strictEqual(MIN_HEIGHT_PERCENT, 25);
assert.strictEqual(MAX_HEIGHT_PERCENT, 95);
assert.strictEqual(TOP_MARGIN_PX, 12);

// ---- alive(): strict boolean false check (destroyed KWin Window proxies read undefined)
const destroyed = new Proxy({}, { get: () => undefined });
assert.strictEqual(alive({ deleted: false }), true, "live window");
assert.strictEqual(alive({ deleted: true }), false, "closing window");
assert.strictEqual(alive(destroyed), false, "destroyed window proxy");
assert.strictEqual(alive({}), false, "object without deleted: false");
assert.strictEqual(alive(null), false);
assert.strictEqual(alive(undefined), false);

// ---- static guard: no file in plasmafusion-scratchpad/contents/ui reads .deleted outside alive()
{
    const dir = path.join(__dirname, "..", "scripts", "plasmafusion-scratchpad", "contents", "ui");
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
    assert.deepStrictEqual(reads, [], "a window's deleted must only be read inside alive()");
}

// ---- config normalization & clamping
assert.strictEqual(widthPercent(undefined), 72);
assert.strictEqual(widthPercent(null), 72);
assert.strictEqual(widthPercent(""), 72);
assert.strictEqual(widthPercent(true), 72);
assert.strictEqual(widthPercent(false), 72);
assert.strictEqual(widthPercent(NaN), 72);
assert.strictEqual(widthPercent(Infinity), 72);
assert.strictEqual(widthPercent(-Infinity), 72);
assert.strictEqual(widthPercent("nonsense"), 72);
assert.strictEqual(widthPercent("80"), 80, "KWin.readConfig may return a string");
assert.strictEqual(widthPercent(10), 30, "clamped to min 30");
assert.strictEqual(widthPercent(-20), 30, "negative clamped to min 30");
assert.strictEqual(widthPercent(100), 95, "clamped to max 95");
assert.strictEqual(widthPercent(72.6), 73);

assert.strictEqual(heightPercent(undefined), 62);
assert.strictEqual(heightPercent(""), 62);
assert.strictEqual(heightPercent("55"), 55);
assert.strictEqual(heightPercent(5), 25, "clamped to min 25");
assert.strictEqual(heightPercent(150), 95, "clamped to max 95");
assert.strictEqual(heightPercent(NaN), 62);

assert.strictEqual(normalizePosition("top"), "top");
assert.strictEqual(normalizePosition("center"), "center");
assert.strictEqual(normalizePosition("  CENTER  "), "center");
assert.strictEqual(normalizePosition(1), "center", "enum index 1 maps to center");
assert.strictEqual(normalizePosition("1"), "center");
assert.strictEqual(normalizePosition(0), "top", "enum index 0 maps to top");
assert.strictEqual(normalizePosition("0"), "top");
assert.strictEqual(normalizePosition("bottom"), "top", "unknown value falls back to top");
assert.strictEqual(normalizePosition(null), "top");
assert.strictEqual(normalizePosition(undefined), "top");

assert.strictEqual(normalizeBool(true, false), true);
assert.strictEqual(normalizeBool(false, true), false);
assert.strictEqual(normalizeBool("true", false), true);
assert.strictEqual(normalizeBool(" TRUE ", false), true);
assert.strictEqual(normalizeBool("false", true), false);
assert.strictEqual(normalizeBool("nonsense", false), false);
assert.strictEqual(normalizeBool(undefined, true), true);

assert.deepStrictEqual(normalizeConfig(null), {
    widthPercent: 72,
    heightPercent: 62,
    position: "top",
    autoHideOnBlur: false,
});
assert.deepStrictEqual(normalizeConfig({
    widthPercent: "120",
    heightPercent: "10",
    position: "center",
    autoHideOnBlur: "true",
}), {
    widthPercent: 95,
    heightPercent: 25,
    position: "center",
    autoHideOnBlur: true,
});

// ---- eligibility predicates
assert.strictEqual(eligibleForScratchpad(mkWin()), true);
assert.strictEqual(eligibleForScratchpad(null), false);
assert.strictEqual(eligibleForScratchpad(destroyed), false);
assert.strictEqual(eligibleForScratchpad(mkWin({ deleted: true })), false);
assert.strictEqual(eligibleForScratchpad(mkWin({ normalWindow: false })), false);
assert.strictEqual(eligibleForScratchpad(mkWin({ specialWindow: true })), false);
assert.strictEqual(eligibleForScratchpad(mkWin({ popupWindow: true })), false);
assert.strictEqual(eligibleForScratchpad(mkWin({ modal: true })), false);
assert.strictEqual(eligibleForScratchpad(mkWin({ moveable: false })), false);
assert.strictEqual(eligibleForScratchpad(mkWin({ resizeable: false })), false);

assert.strictEqual(eligibleForSticky(mkWin(), ""), true);
assert.strictEqual(eligibleForSticky(mkWin({ moveable: false, resizeable: false }), ""), true,
    "sticky toggle does not require moveable/resizeable");
assert.strictEqual(eligibleForSticky(mkWin({ internalId: "sp-1" }), "sp-1"), false,
    "assigned scratchpad window is ignored by sticky toggle");
assert.strictEqual(eligibleForSticky(mkWin({ internalId: "win-2" }), "sp-1"), true);
assert.strictEqual(eligibleForSticky(mkWin({ deleted: true }), ""), false);
assert.strictEqual(eligibleForSticky(destroyed, ""), false);
assert.strictEqual(eligibleForSticky(mkWin({ normalWindow: false }), ""), false);
assert.strictEqual(eligibleForSticky(mkWin({ specialWindow: true }), ""), false);
assert.strictEqual(eligibleForSticky(mkWin({ popupWindow: true }), ""), false);
assert.strictEqual(eligibleForSticky(mkWin({ modal: true }), ""), false);

// ---- rect validation, cloning, scratchpad geometry, fit checking
assert.strictEqual(isValidRect({ x: 0, y: 34, width: 1440, height: 866 }), true);
assert.strictEqual(isValidRect({ x: -1920, y: 0, width: 1920, height: 1080 }), true);
assert.strictEqual(isValidRect({ x: NaN, y: 0, width: 100, height: 100 }), false);
assert.strictEqual(isValidRect({ x: 0, y: Infinity, width: 100, height: 100 }), false);
assert.strictEqual(isValidRect({ x: 0, y: 0, width: 0, height: 100 }), false);
assert.strictEqual(isValidRect({ x: 0, y: 0, width: 100, height: -5 }), false);
assert.strictEqual(isValidRect({ x: "0", y: 0, width: 100, height: 100 }), false);
assert.strictEqual(isValidRect(null), false);

{
    const orig = { x: 10, y: 20, width: 300, height: 200 };
    const copy = cloneRect(orig);
    assert.deepStrictEqual(copy, orig);
    orig.x = 999;
    assert.strictEqual(copy.x, 10, "cloneRect detaches from source object");
    assert.strictEqual(cloneRect({ x: 0, y: 0, width: 0, height: 100 }), null);
}

// Default drop-down ("top") on 1440x866 work area starting at y=34 (top bar)
assert.deepStrictEqual(
    computeScratchpadRect({ x: 0, y: 34, width: 1440, height: 866 }, {}),
    { x: 202, y: 46, width: 1037, height: 537 },
    "default 72%x62% drop-down with 12 px top margin"
);

// Centered position on a secondary monitor at x=1440
assert.deepStrictEqual(
    computeScratchpadRect(
        { x: 1440, y: 0, width: 1920, height: 1080 },
        { widthPercent: 50, heightPercent: 50, position: "center" }
    ),
    { x: 1920, y: 270, width: 960, height: 540 },
    "centered scratchpad on secondary output"
);

// Short screen with 95% height and top drop-down: clamped inside area so bottom does not overflow
{
    const area = { x: 0, y: 20, width: 800, height: 100 };
    const r = computeScratchpadRect(area, { widthPercent: 95, heightPercent: 95, position: "top" });
    assert.ok(r !== null);
    assert.ok(r.x >= area.x && r.x + r.width <= area.x + area.width);
    assert.ok(r.y >= area.y && r.y + r.height <= area.y + area.height,
        "top margin clamped so bottom stays within maximize area");
    assert.strictEqual(r.height, 95);
    assert.strictEqual(r.y, 25);
}

// Invalid / non-positive / NaN / Infinity areas return null
assert.strictEqual(computeScratchpadRect(null, {}), null);
assert.strictEqual(computeScratchpadRect({ x: 0, y: 0, width: 0, height: 800 }, {}), null);
assert.strictEqual(computeScratchpadRect({ x: 0, y: 0, width: 800, height: -10 }, {}), null);
assert.strictEqual(computeScratchpadRect({ x: NaN, y: 0, width: 800, height: 800 }, {}), null);
assert.strictEqual(computeScratchpadRect({ x: 0, y: 0, width: Infinity, height: 800 }, {}), null);
assert.strictEqual(computeScratchpadRect({ x: 0, y: 0, width: 0.4, height: 800 }, {}), null);

// Property test across 1000 seeded random areas and configurations
{
    let seed = 20261218;
    const rand = (n) => { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed % n; };
    for (let i = 0; i < 1000; ++i) {
        const area = {
            x: rand(4000) - 2000,
            y: rand(2000) - 500,
            width: 1 + rand(5120),
            height: 1 + rand(2880),
        };
        const cfg = {
            widthPercent: rand(140) - 10,
            heightPercent: rand(140) - 10,
            position: rand(2) === 0 ? "top" : "center",
        };
        const r = computeScratchpadRect(area, cfg);
        assert.ok(isValidRect(r), `round ${i}: valid rect`);
        assert.ok(r.x >= area.x && r.x + r.width <= area.x + area.width, `round ${i}: x inside area`);
        assert.ok(r.y >= area.y && r.y + r.height <= area.y + area.height, `round ${i}: y inside area`);
    }
}

// fitsInArea()
{
    const area = { x: 0, y: 34, width: 1440, height: 866 };
    assert.strictEqual(fitsInArea({ x: 100, y: 100, width: 800, height: 500 }, area), true);
    assert.strictEqual(fitsInArea({ x: 0, y: 34, width: 1440, height: 866 }, area), true);
    assert.strictEqual(fitsInArea({ x: -1, y: 34, width: 800, height: 500 }, area), false);
    assert.strictEqual(fitsInArea({ x: 0, y: 33, width: 800, height: 500 }, area), false);
    assert.strictEqual(fitsInArea({ x: 700, y: 100, width: 800, height: 500 }, area), false);
    assert.strictEqual(fitsInArea({ x: 100, y: 500, width: 800, height: 500 }, area), false);
    assert.strictEqual(fitsInArea({ x: 0, y: 34, width: 1600, height: 500 }, area), false);
    assert.strictEqual(fitsInArea(null, area), false);
    assert.strictEqual(fitsInArea({ x: 100, y: 100, width: 800, height: 500 }, null), false);
}

// ---- live desktop & output resolution (no stale object handles!)
{
    const live1 = { id: "uuid-1", name: "Work" };
    const live2 = { id: "uuid-2", name: "Design" };
    const stale2 = { id: "uuid-2", name: "Design", _destroyed: true };
    const desktops = [live1, live2];

    assert.strictEqual(resolveLiveDesktop(desktops, "uuid-2", live1), live2, "resolves fresh live desktop by UUID");
    assert.strictEqual(resolveLiveDesktop(desktops, "gone-uuid", live1), live1, "falls back to live current desktop");
    assert.strictEqual(resolveLiveDesktop(desktops, "gone-uuid", stale2), live2, "re-resolves fallback desktop from live list");
    assert.strictEqual(resolveLiveDesktop(desktops, "gone-uuid", { id: "other-gone" }), live1, "falls back to first live desktop");
    assert.strictEqual(resolveLiveDesktop([], "uuid-1", live1), null, "empty desktop list returns null");

    assert.deepStrictEqual(resolveLiveDesktops(desktops, ["uuid-2", "gone", "uuid-1", "uuid-2"], live1),
        [live2, live1], "filters gone desktops and deduplicates");
    assert.deepStrictEqual(resolveLiveDesktops(desktops, ["gone-a", "gone-b"], live2),
        [live2], "all saved desktops gone -> falls back to live current");
    assert.deepStrictEqual(resolveLiveDesktops([], ["uuid-1"], live1), []);

    const out1 = { name: "eDP-1" };
    const out2 = { name: "DP-1" };
    const staleOut2 = { name: "DP-1", _destroyed: true };
    const screens = [out1, out2];
    assert.strictEqual(resolveLiveOutput(screens, "DP-1", out1), out2);
    assert.strictEqual(resolveLiveOutput(screens, "HDMI-1", staleOut2), out2, "re-resolves fallback output from live screens");
    assert.strictEqual(resolveLiveOutput(screens, "HDMI-1", { name: "VGA-1" }), out1);
    assert.strictEqual(resolveLiveOutput([], "eDP-1", out1), null);
}

// ---- snapshots store only plain primitives/UUIDs/cloned rects
{
    const desk = { id: "uuid-work", name: "Work" };
    const frame = { x: 50, y: 60, width: 700, height: 400 };
    const w = mkWin({
        internalId: "w-42",
        keepAbove: true,
        onAllDesktops: false,
        skipTaskbar: false,
        skipSwitcher: true,
        skipPager: false,
        desktops: [desk],
        frameGeometry: frame,
    });
    const snap = captureWindowState(w);
    assert.deepStrictEqual(snap, {
        id: "w-42",
        keepAbove: true,
        onAllDesktops: false,
        skipTaskbar: false,
        skipSwitcher: true,
        skipPager: false,
        desktopIds: ["uuid-work"],
        frameGeometry: { x: 50, y: 60, width: 700, height: 400 },
    });
    frame.x = 9999;
    assert.strictEqual(snap.frameGeometry.x, 50, "snapshot geometry is cloned");
    assert.strictEqual(captureWindowState(destroyed), null);

    const stickySnap = captureStickyState(w);
    assert.deepStrictEqual(stickySnap, {
        keepAbove: true,
        onAllDesktops: false,
        desktopIds: ["uuid-work"],
    });
    assert.strictEqual(captureStickyState(null), null);
}

// ---- toggleScratchpadAction()
{
    const sp = mkWin({ internalId: "sp", output: { name: "eDP-1" }, minimized: true });
    const other = mkWin({ internalId: "app", output: { name: "eDP-1" }, minimized: false });

    assert.deepStrictEqual(toggleScratchpadAction(null, other, "eDP-1"), { action: "noop" });
    assert.deepStrictEqual(toggleScratchpadAction(destroyed, other, "eDP-1"), { action: "noop" });
    assert.deepStrictEqual(toggleScratchpadAction(mkWin({ deleted: true }), other, "eDP-1"), { action: "noop" });

    assert.deepStrictEqual(toggleScratchpadAction(sp, other, "eDP-1"),
        { action: "show", rememberPreviousId: "app" },
        "hidden scratchpad -> show and remember previous active window");

    // Visible on another screen -> move & show on current screen
    const spOtherScreen = mkWin({ internalId: "sp", output: { name: "DP-1" }, minimized: false });
    assert.deepStrictEqual(toggleScratchpadAction(spOtherScreen, other, "eDP-1"),
        { action: "show", rememberPreviousId: "app" },
        "visible on another screen -> pull to current output");
    assert.deepStrictEqual(toggleScratchpadAction(spOtherScreen, spOtherScreen, "eDP-1"),
        { action: "show", rememberPreviousId: "" },
        "active scratchpad pulled to another screen does not remember itself");

    // Visible on current screen, unfocused -> focus (do NOT hide!)
    const spVisible = mkWin({ internalId: "sp", output: { name: "eDP-1" }, minimized: false });
    assert.deepStrictEqual(toggleScratchpadAction(spVisible, other, "eDP-1"),
        { action: "focus", rememberPreviousId: "app" },
        "visible on current screen but unfocused -> raise & activate instead of hiding");
    assert.deepStrictEqual(toggleScratchpadAction(spVisible, null, "eDP-1"),
        { action: "focus", rememberPreviousId: "" },
        "visible on current screen with no active window -> focus");

    // Visible on current screen and currently active -> hide
    assert.deepStrictEqual(toggleScratchpadAction(spVisible, spVisible, "eDP-1"),
        { action: "hide" },
        "visible and active on current screen -> hide");
}

// ---- assignScratchpadAction()
{
    const w1 = mkWin({ internalId: "w1" });
    const w2 = mkWin({ internalId: "w2" });
    const modal = mkWin({ internalId: "m1", modal: true });
    const unresizeable = mkWin({ internalId: "w1", resizeable: false });

    assert.deepStrictEqual(assignScratchpadAction(null, ""), { action: "noop" });
    assert.deepStrictEqual(assignScratchpadAction(destroyed, ""), { action: "noop" });
    assert.deepStrictEqual(assignScratchpadAction(modal, ""), { action: "noop" });
    assert.deepStrictEqual(assignScratchpadAction(w1, ""), { action: "assign" });
    assert.deepStrictEqual(assignScratchpadAction(w1, "w1"), { action: "unassign" });
    assert.deepStrictEqual(assignScratchpadAction(unresizeable, "w1"), { action: "unassign" },
        "already-assigned scratchpad can always be unassigned");
    assert.deepStrictEqual(assignScratchpadAction(w2, "w1"), { action: "replace", releaseId: "w1" });
    assert.deepStrictEqual(assignScratchpadAction(modal, "w1"), { action: "noop" },
        "ineligible window does not replace existing scratchpad");
}

// ---- stickyToggleAction()
{
    assert.deepStrictEqual(stickyToggleAction(null, ""), { action: "noop" });
    assert.deepStrictEqual(stickyToggleAction(destroyed, ""), { action: "noop" });
    assert.deepStrictEqual(stickyToggleAction(mkWin({ specialWindow: true }), ""), { action: "noop" });
    assert.deepStrictEqual(stickyToggleAction(mkWin({ internalId: "sp" }), "sp"), { action: "noop" },
        "scratchpad window is never modified by sticky toggle");
    assert.deepStrictEqual(stickyToggleAction(mkWin({ keepAbove: false, onAllDesktops: false }), ""),
        { action: "on" });
    assert.deepStrictEqual(stickyToggleAction(mkWin({ keepAbove: true, onAllDesktops: false }), ""),
        { action: "on" }, "only keepAbove set -> turns full sticky floating ON");
    assert.deepStrictEqual(stickyToggleAction(mkWin({ keepAbove: false, onAllDesktops: true }), ""),
        { action: "on" }, "only onAllDesktops set -> turns full sticky floating ON");
    assert.deepStrictEqual(stickyToggleAction(mkWin({ keepAbove: true, onAllDesktops: true }), ""),
        { action: "off" }, "both keepAbove and onAllDesktops -> turns sticky floating OFF");
}

// ---- shouldAutoHideOnBlur()
{
    const sp = mkWin({ internalId: "sp", minimized: false });
    const spHidden = mkWin({ internalId: "sp", minimized: true });
    const other = mkWin({ internalId: "other", minimized: false });

    assert.strictEqual(shouldAutoHideOnBlur(false, sp, other), false, "disabled in config");
    assert.strictEqual(shouldAutoHideOnBlur(true, null, other), false, "no scratchpad");
    assert.strictEqual(shouldAutoHideOnBlur(true, destroyed, other), false, "destroyed scratchpad");
    assert.strictEqual(shouldAutoHideOnBlur(true, spHidden, other), false, "already minimized");
    assert.strictEqual(shouldAutoHideOnBlur(true, sp, null), false, "activated window is null");
    assert.strictEqual(shouldAutoHideOnBlur(true, sp, destroyed), false, "activated window is destroyed");
    assert.strictEqual(shouldAutoHideOnBlur(true, sp, sp), false, "scratchpad itself was activated");
    assert.strictEqual(shouldAutoHideOnBlur(true, sp, other), true, "focus moved to another alive window");

    // Dialogs transient for the scratchpad (direct or nested) stay in the same window family.
    const directDialog = mkWin({ internalId: "dlg-1", modal: true, transientFor: sp });
    const nestedDialog = mkWin({ internalId: "dlg-2", modal: true, transientFor: directDialog });
    const otherDialog = mkWin({ internalId: "dlg-other", modal: true, transientFor: other });
    const cycleA = mkWin({ internalId: "cyc-a" });
    const cycleB = mkWin({ internalId: "cyc-b", transientFor: cycleA });
    cycleA.transientFor = cycleB;
    assert.strictEqual(shouldAutoHideOnBlur(true, sp, directDialog), false,
        "direct transient dialog of scratchpad must not trigger auto-hide");
    assert.strictEqual(shouldAutoHideOnBlur(true, sp, nestedDialog), false,
        "nested transient dialog of scratchpad must not trigger auto-hide");
    assert.strictEqual(shouldAutoHideOnBlur(true, sp, otherDialog), true,
        "dialog transient for another window still triggers auto-hide");
    assert.strictEqual(shouldAutoHideOnBlur(true, sp, cycleA), true,
        "cyclic transientFor chain terminates cleanly and triggers auto-hide");
}

console.log("scratchpad.test.js: all checks passed");
