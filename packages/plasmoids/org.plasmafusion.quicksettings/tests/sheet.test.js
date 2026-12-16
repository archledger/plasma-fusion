// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/sheet.js (not installed). Run: node tests/sheet.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "sheet.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });
const { DEFAULT_WIDTH, MIN_WIDTH, MAX_WIDTH, clampWidth, outerWidth } = globalThis;

assert.strictEqual(DEFAULT_WIDTH, 356, "default desktop width is 356 px");
assert.strictEqual(MIN_WIDTH, 356, "minimum desktop width is 356 px");
assert.strictEqual(MAX_WIDTH, 560, "maximum desktop width is 560 px");

// Valid configured widths
assert.strictEqual(clampWidth(356), 356, "default width stays 356");
assert.strictEqual(clampWidth(420), 420, "mid-range custom width kept");
assert.strictEqual(clampWidth(560), 560, "maximum width kept");
assert.strictEqual(clampWidth("440"), 440, "numeric string parsed");
assert.strictEqual(clampWidth(419.6), 420, "fractional width rounded");

// Out-of-range and invalid configured widths
assert.strictEqual(clampWidth(200), 356, "below minimum clamps to 356");
assert.strictEqual(clampWidth(355), 356, "1 px below minimum clamps to 356");
assert.strictEqual(clampWidth(561), 560, "1 px above maximum clamps to 560");
assert.strictEqual(clampWidth(999), 560, "far above maximum clamps to 560");
assert.strictEqual(clampWidth(0), 356, "zero falls back to default");
assert.strictEqual(clampWidth(-100), 356, "negative falls back to default");
assert.strictEqual(clampWidth(NaN), 356, "NaN falls back to default");
assert.strictEqual(clampWidth(Infinity), 356, "Infinity falls back to default");
assert.strictEqual(clampWidth(undefined), 356, "undefined falls back to default");
assert.strictEqual(clampWidth(null), 356, "null falls back to default");
assert.strictEqual(clampWidth(""), 356, "empty string falls back to default");
assert.strictEqual(clampWidth("wide"), 356, "non-numeric string falls back to default");

// Desktop posture: uses configured width, scaled by text scale, capped to screen
const id = (v) => v;
assert.strictEqual(outerWidth(356, false, false, 1440, id, 16), 356, "desktop default at 1x scale");
assert.strictEqual(outerWidth(440, false, false, 1440, id, 16), 440, "desktop custom 440 px at 1x scale");
assert.strictEqual(outerWidth(560, false, false, 1440, id, 16), 560, "desktop maximum 560 px at 1x scale");
assert.strictEqual(outerWidth(800, false, false, 1440, id, 16), 560, "desktop clamps above 560 before scaling");
assert.strictEqual(outerWidth(200, false, false, 1440, id, 16), 356, "desktop clamps below 356 before scaling");
assert.strictEqual(outerWidth(400, false, false, 1440, (v) => Math.round(v * 1.25), 16), 500,
    "desktop width scales with text scale");
assert.strictEqual(outerWidth(560, false, false, 500, id, 16), 468,
    "desktop width caps at screenWidth - 32 on narrow screens");
assert.strictEqual(outerWidth(560, false, false, 600, id, 64), 472,
    "desktop width caps at screenWidth - 2 * margin when margin > 16");
assert.strictEqual(outerWidth(440, false, true, 1080, id, 16), 440,
    "portrait desktop monitor still uses desktop popupWidth (not portrait tablet rule)");

// Tablet posture ignores popupWidth
assert.strictEqual(outerWidth(520, true, false, 1440, id, 12), 400,
    "landscape tablet keeps 400 px regardless of popupWidth");
assert.strictEqual(outerWidth(520, true, false, 1440, (v) => Math.round(v * 1.2), 12), 480,
    "landscape tablet scales 400 px with text scale");
assert.strictEqual(outerWidth(520, true, true, 800, id, 12), 560,
    "portrait tablet keeps min(W - 32, 560) regardless of popupWidth");
assert.strictEqual(outerWidth(356, true, true, 500, id, 12), 468,
    "narrow portrait tablet keeps W - 32");

// Screen width <= 0 fallback (before containment geometry settles)
assert.strictEqual(outerWidth(440, false, false, 0, id, 16), 440,
    "zero screen width returns scaled desktop width instead of collapsing");

console.log("sheet: all checks passed");
