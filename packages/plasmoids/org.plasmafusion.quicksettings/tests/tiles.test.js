// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/tiles.js (not installed). Run: node tests/tiles.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "tiles.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });
const {
    DEFAULT_ORDER, DEFAULT_HIDDEN, DYNAMIC_DEFAULT_HIDDEN, list, same, known, merge, isHidden, shown, addable,
    arrange, rebase, moveTo, moveBy, slotAt, setHidden, setTileVisibility, isDefault
} = globalThis;

// ---- The settings' lists
assert.deepStrictEqual(list(undefined), [], "no value: an empty list");
assert.deepStrictEqual(list(""), [], "an empty StringList read as an empty string");
assert.deepStrictEqual(list("wifi"), ["wifi"], "one entry read as a string");
assert.deepStrictEqual(list({ length: 2, 0: "dnd", 1: "power" }), ["dnd", "power"], "a sequence (array-like) as an array");
assert.ok(same(["a", "b"], ["a", "b"]) && !same(["a", "b"], ["b", "a"]) && !same(["a"], ["a", "b"]), "same entries in the same order");
assert.deepStrictEqual(known(["wifi", "nosuchtile", "wifi", "dnd"]), ["wifi", "dnd"], "unknown ids and repeats dropped");
assert.deepStrictEqual(DEFAULT_ORDER, [
    "wifi", "bluetooth", "nightlight", "dnd", "power", "darkstyle", "keepawake", "airplane",
    "vpn", "devices", "hotspot", "chargelimit", "tabletmode", "accessibility", "osk",
    "presentation", "precall"
], "default order places airplane after keepawake and includes vpn, accessibility, osk, presentation and precall");
assert.deepStrictEqual(DEFAULT_HIDDEN, ["accessibility", "osk", "presentation", "precall"],
                       "accessibility, osk, presentation and precall are default-hidden opt-in tiles");

// ---- The order: the default for a new user, the user's own kept, new tiles placed
assert.deepStrictEqual(merge([]), DEFAULT_ORDER, "no stored order: the default order");
assert.deepStrictEqual(merge(undefined), DEFAULT_ORDER, "no key at all: the default order");
const custom = [
    "darkstyle", "wifi", "keepawake", "airplane", "vpn", "bluetooth", "nightlight", "dnd",
    "power", "devices", "hotspot", "chargelimit", "tabletmode", "accessibility", "osk",
    "presentation", "precall"
];
assert.deepStrictEqual(merge(custom), custom, "a full stored order is kept as it is");
assert.deepStrictEqual(merge(["power", "wifi", "power", "bogus"]),
                       ["power", "darkstyle", "keepawake", "airplane", "vpn", "devices", "hotspot", "chargelimit", "tabletmode", "accessibility", "osk", "presentation", "precall", "wifi", "bluetooth", "nightlight", "dnd"],
                       "a partial order: every missing tile after the one before it in the default order, wherever that one is");
// Upgrading from a pre-0.11 custom order places airplane and vpn after keepawake, and opt-in tiles after tabletmode.
const prevCustom = ["darkstyle", "wifi", "keepawake", "bluetooth", "nightlight", "dnd", "power", "devices", "hotspot", "chargelimit", "tabletmode"];
assert.deepStrictEqual(merge(prevCustom), custom,
                       "upgrading a pre-0.11 order inserts airplane and vpn after keepawake and opt-in tiles after tabletmode");
// A release adds a tile: the user who customised finds it after its default predecessor, wherever
// that one is now; one first in the default order goes first; two new neighbours stay together.
const next = ["wifi", "focus", "bluetooth", "nightlight", "dnd", "power", "darkstyle", "keepawake", "airplane", "vpn", "devices", "hotspot", "chargelimit", "tabletmode", "accessibility", "osk", "presentation", "precall"];
assert.deepStrictEqual(merge(custom, next),
                       ["darkstyle", "wifi", "focus", "keepawake", "airplane", "vpn", "bluetooth", "nightlight", "dnd", "power", "devices", "hotspot", "chargelimit", "tabletmode", "accessibility", "osk", "presentation", "precall"],
                       "a new tile after its default predecessor (Focus after Wi-Fi, which the user moved)");
assert.deepStrictEqual(merge(["dnd", "wifi"], ["focus", "wifi", "dnd"]), ["focus", "dnd", "wifi"], "a new first tile goes first");
assert.deepStrictEqual(merge(["dnd", "wifi"], ["wifi", "mic", "camera", "dnd"]), ["dnd", "wifi", "mic", "camera"], "two new neighbours stay in their order");
assert.deepStrictEqual(merge(["tabletmode", "wifi"], ["wifi", "dnd", "tabletmode"]), ["tabletmode", "wifi", "dnd"], "a new tile follows its predecessor, not the end");

// ---- The grid: hidden tiles never, conditional ones only when they apply, default-hidden stay in tray until added
const conditions = { airplane: false, vpn: false, devices: false, hotspot: true, chargelimit: false, tabletmode: false, accessibility: true, osk: false, presentation: true, precall: true };
assert.deepStrictEqual(shown(DEFAULT_ORDER, [], conditions, [], DEFAULT_HIDDEN),
                       ["wifi", "bluetooth", "nightlight", "dnd", "power", "darkstyle", "keepawake", "hotspot"],
                       "the seven base tiles and the conditional ones that apply; default-hidden tiles stay out of grid");
assert.deepStrictEqual(shown(DEFAULT_ORDER, [], Object.assign({}, conditions, { airplane: true, vpn: true }), [], DEFAULT_HIDDEN),
                       ["wifi", "bluetooth", "nightlight", "dnd", "power", "darkstyle", "keepawake", "airplane", "vpn", "hotspot"],
                       "airplane and vpn show automatically when their conditions hold");
assert.deepStrictEqual(shown(DEFAULT_ORDER, ["nightlight", "devices"], { devices: true }),
                       ["wifi", "bluetooth", "dnd", "power", "darkstyle", "keepawake", "airplane", "vpn", "hotspot", "chargelimit", "tabletmode", "accessibility", "osk", "presentation", "precall"],
                       "a hidden tile is left out, also a hidden conditional one whose condition holds");
assert.deepStrictEqual(shown(DEFAULT_ORDER, [], null), DEFAULT_ORDER, "no conditions or defaultHidden: every tile applies");
assert.deepStrictEqual(addable(DEFAULT_ORDER, ["devices", "nightlight", "chargelimit"], conditions, [], DEFAULT_HIDDEN),
                       ["nightlight", "accessibility", "presentation", "precall"],
                       "the tray: hidden tiles and default-hidden opt-in tiles whose conditions hold");
assert.deepStrictEqual(addable(DEFAULT_ORDER, [], { airplane: false, vpn: false, devices: false, hotspot: false, chargelimit: false, tabletmode: true, accessibility: true, osk: true, presentation: true, precall: true }, [], ["accessibility", "osk", "presentation", "precall", "tabletmode"]),
                       ["tabletmode", "accessibility", "osk", "presentation", "precall"],
                       "on non-convertibles, tabletmode and opt-in tiles all appear in the edit-mode tray");
assert.deepStrictEqual(addable(DEFAULT_ORDER, ["devices", "nightlight"], { devices: true }), ["nightlight", "devices"],
                       "the tray in the grid's order");

// ---- Opt-in default-hidden visibility transitions (no empty-list sentinel ambiguity)
assert.strictEqual(isHidden("accessibility", [], [], DEFAULT_HIDDEN), true, "default-hidden tile is hidden initially");
assert.strictEqual(isHidden("presentation", [], [], DEFAULT_HIDDEN), true, "presentation tile is hidden initially");
assert.strictEqual(isHidden("precall", [], [], DEFAULT_HIDDEN), true, "precall tile is hidden initially");
assert.strictEqual(isHidden("accessibility", [], ["accessibility"], DEFAULT_HIDDEN), false, "default-hidden tile shows once added");
assert.strictEqual(isHidden("presentation", [], ["presentation"], DEFAULT_HIDDEN), false, "presentation tile shows once added");
assert.strictEqual(isHidden("precall", [], ["precall"], DEFAULT_HIDDEN), false, "precall tile shows once added");
assert.strictEqual(isHidden("accessibility", ["accessibility"], ["accessibility"], DEFAULT_HIDDEN), true, "explicit hidden overrides added");
const afterAddA11y = setTileVisibility([], [], "accessibility", true, DEFAULT_HIDDEN);
assert.deepStrictEqual(afterAddA11y, { hidden: [], added: ["accessibility"] }, "adding a default-hidden tile records it in addedTiles");
const afterAddBoth = setTileVisibility(afterAddA11y.hidden, afterAddA11y.added, "osk", true, DEFAULT_HIDDEN);
assert.deepStrictEqual(afterAddBoth, { hidden: [], added: ["accessibility", "osk"] }, "adding opt-in tiles keeps hiddenTiles empty without losing state");
const afterAddPres = setTileVisibility(afterAddBoth.hidden, afterAddBoth.added, "presentation", true, DEFAULT_HIDDEN);
const afterAddAllOptIn = setTileVisibility(afterAddPres.hidden, afterAddPres.added, "precall", true, DEFAULT_HIDDEN);
assert.deepStrictEqual(afterAddAllOptIn, { hidden: [], added: ["accessibility", "osk", "presentation", "precall"] }, "adding all default-hidden tiles keeps hiddenTiles empty");
assert.deepStrictEqual(shown(DEFAULT_ORDER, afterAddAllOptIn.hidden, { airplane: false, vpn: false, devices: false, hotspot: false, chargelimit: false, tabletmode: false, accessibility: true, osk: true, presentation: true, precall: true }, afterAddAllOptIn.added, DEFAULT_HIDDEN),
                       ["wifi", "bluetooth", "nightlight", "dnd", "power", "darkstyle", "keepawake", "accessibility", "osk", "presentation", "precall"],
                       "all added opt-in tiles appear in grid");
const afterRemoveA11y = setTileVisibility(afterAddBoth.hidden, afterAddBoth.added, "accessibility", false, DEFAULT_HIDDEN);
assert.deepStrictEqual(afterRemoveA11y, { hidden: [], added: ["osk"] }, "removing a default-hidden tile simply drops it from addedTiles");
const afterRemoveOsk = setTileVisibility(afterRemoveA11y.hidden, afterRemoveA11y.added, "osk", false, DEFAULT_HIDDEN);
assert.deepStrictEqual(afterRemoveOsk, { hidden: [], added: [] }, "removing all added opt-in tiles restores clean defaults");
assert.ok(isDefault([], afterRemoveOsk.hidden, afterRemoveOsk.added), "back to default state after removing opt-in tiles");
// Removing a normal tile puts it in hiddenTiles; adding it back removes it from hiddenTiles without touching addedTiles.
const afterHideNight = setTileVisibility([], [], "nightlight", false, DEFAULT_HIDDEN);
assert.deepStrictEqual(afterHideNight, { hidden: ["nightlight"], added: [] }, "hiding a normal tile adds to hiddenTiles");
const afterShowNight = setTileVisibility(afterHideNight.hidden, afterHideNight.added, "nightlight", true, DEFAULT_HIDDEN);
assert.deepStrictEqual(afterShowNight, { hidden: [], added: [] }, "restoring a normal tile removes it from hiddenTiles");

// Dynamic default-hidden tile (tabletmode on non-convertibles): preserve explicit show/hide across policy changes.
assert.deepStrictEqual(DYNAMIC_DEFAULT_HIDDEN, ["tabletmode"], "tabletmode is classified as dynamic default-hidden");
const autoDefaultHidden = ["accessibility", "osk", "presentation", "precall", "tabletmode"];
const forcedDefaultHidden = DEFAULT_HIDDEN;
const tmAdded = setTileVisibility([], [], "tabletmode", true, autoDefaultHidden);
assert.deepStrictEqual(tmAdded, { hidden: [], added: ["tabletmode"] }, "adding tabletmode in Automatic records added");
const tmRemovedForced = setTileVisibility(tmAdded.hidden, tmAdded.added, "tabletmode", false, forcedDefaultHidden);
assert.deepStrictEqual(tmRemovedForced, { hidden: ["tabletmode"], added: [] }, "removing tabletmode in Forced records hidden");
const tmRestoredForced = setTileVisibility(tmRemovedForced.hidden, tmRemovedForced.added, "tabletmode", true, forcedDefaultHidden);
assert.deepStrictEqual(tmRestoredForced, { hidden: [], added: ["tabletmode"] }, "restoring tabletmode in Forced records added so Automatic keeps it shown");
assert.strictEqual(isHidden("tabletmode", tmRestoredForced.hidden, tmRestoredForced.added, autoDefaultHidden), false,
                   "tabletmode stays visible when returning to Automatic after restore in Forced mode");
const tmRemovedAuto = setTileVisibility(tmAdded.hidden, tmAdded.added, "tabletmode", false, autoDefaultHidden);
assert.deepStrictEqual(tmRemovedAuto, { hidden: ["tabletmode"], added: [] }, "removing tabletmode in Automatic records hidden so Forced keeps it hidden");
assert.strictEqual(isHidden("tabletmode", tmRemovedAuto.hidden, tmRemovedAuto.added, forcedDefaultHidden), true,
                   "tabletmode stays hidden when switching to Forced mode after explicit removal in Automatic");

// ---- Reordering the shown tiles keeps the others' places
const before = shown(DEFAULT_ORDER, ["nightlight"], conditions, [], DEFAULT_HIDDEN);
const moved = moveTo(before, "hotspot", 0);
assert.deepStrictEqual(moved, ["hotspot", "wifi", "bluetooth", "dnd", "power", "darkstyle", "keepawake"], "a shown tile moved first");
assert.deepStrictEqual(arrange(DEFAULT_ORDER, before, moved),
                       ["hotspot", "wifi", "nightlight", "bluetooth", "dnd", "power", "darkstyle", "airplane", "vpn", "devices", "keepawake", "chargelimit", "tabletmode", "accessibility", "osk", "presentation", "precall"],
                       "the full order: the shown tiles take their places in the new order, hidden and absent ones keep theirs");
assert.deepStrictEqual(shown(arrange(DEFAULT_ORDER, before, moved), ["nightlight"], conditions, [], DEFAULT_HIDDEN), moved, "the grid shows the new order");
// A tile that comes or goes during a drag (a USB stick plugged in, the Wi-Fi radio gone): the order
// stays whole, each tile once, and that tile keeps its place.
const userOrder = merge(["devices", "wifi", "bluetooth", "nightlight", "dnd", "power", "darkstyle", "keepawake", "hotspot"]);
const dragCond = { airplane: false, vpn: false, devices: false, chargelimit: false, tabletmode: false, accessibility: false, osk: false, presentation: false, precall: false };
const atStart = shown(userOrder, [], dragCond);
const dragged = moveTo(atStart, "keepawake", 0);
const plugged = shown(userOrder, [], Object.assign({}, dragCond, { devices: true }));
assert.deepStrictEqual(arrange(userOrder, plugged, dragged),
                       ["devices", "keepawake", "wifi", "bluetooth", "nightlight", "dnd", "power", "darkstyle", "airplane", "vpn", "hotspot", "chargelimit", "tabletmode", "accessibility", "osk", "presentation", "precall"],
                       "a tile that came in during the drag keeps its place, none is written twice");
assert.deepStrictEqual(arrange(userOrder, atStart.filter(id => id !== "hotspot"), dragged),
                       ["devices", "keepawake", "wifi", "bluetooth", "nightlight", "dnd", "power", "darkstyle", "airplane", "vpn", "hotspot", "chargelimit", "tabletmode", "accessibility", "osk", "presentation", "precall"],
                       "a tile that went away during the drag keeps its place");
assert.deepStrictEqual(rebase(dragged, plugged), ["devices", "keepawake", "wifi", "bluetooth", "nightlight", "dnd", "power", "darkstyle", "hotspot"],
                       "the drag's order: a tile that came in at its place in the grid");
assert.deepStrictEqual(rebase(dragged, atStart.filter(id => id !== "wifi")), ["keepawake", "bluetooth", "nightlight", "dnd", "power", "darkstyle", "hotspot"],
                       "the drag's order: a tile that went away taken out");
assert.deepStrictEqual(moveBy(["a", "b", "c", "d"], "b", 1), ["a", "c", "b", "d"], "one place later");
assert.deepStrictEqual(moveBy(["a", "b", "c", "d"], "b", -1), ["b", "a", "c", "d"], "one place earlier");
assert.deepStrictEqual(moveBy(["a", "b", "c", "d"], "a", 2), ["b", "c", "a", "d"], "a row down in two columns");
assert.deepStrictEqual(moveBy(["a", "b", "c", "d"], "a", -2), ["a", "b", "c", "d"], "clamped at the start");
assert.deepStrictEqual(moveBy(["a", "b", "c", "d"], "c", 9), ["a", "b", "d", "c"], "clamped at the end");
assert.deepStrictEqual(moveBy(["a", "b"], "x", 1), ["a", "b"], "an id not in the list: unchanged");

// ---- Where a dragged tile lands: two columns of 157 x 60 with 10 px gaps
const slot = (x, y) => slotAt(x, y, 9, 2, 157, 60, 10, 10);
assert.strictEqual(slot(78, 30), 0, "first cell");
assert.strictEqual(slot(240, 30), 1, "second column");
assert.strictEqual(slot(78, 100), 2, "second row");
assert.strictEqual(slot(240, 245), 7, "fourth row, second column");
assert.strictEqual(slot(240, 400), 8, "below the last row: the last slot");
assert.strictEqual(slot(-50, -50), 0, "above and left of the grid: the first slot");
assert.strictEqual(slot(900, 30), 1, "right of the grid: the last column");
assert.strictEqual(slotAt(10, 10, 0, 2, 157, 60, 10, 10), -1, "no tiles: no slot");

// ---- Hide, show again, reset
assert.deepStrictEqual(setHidden([], "dnd", true), ["dnd"], "hide");
assert.deepStrictEqual(setHidden(["dnd"], "dnd", true), ["dnd"], "hide twice: once in the list");
assert.deepStrictEqual(setHidden(["dnd", "power"], "dnd", false), ["power"], "show again");
assert.ok(isDefault([], []) && isDefault(DEFAULT_ORDER, [], []) && isDefault(undefined, ["bogus"], ["bogus"]), "the defaults");
assert.ok(!isDefault(custom, []) && !isDefault([], ["dnd"]) && !isDefault([], [], ["accessibility"]), "a custom order, hidden tile, or added tile is not the default");
console.log("tiles: all checks passed");
