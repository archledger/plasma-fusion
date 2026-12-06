// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/ui/code/backdrop.js (not installed): which wallpapers are Plasma Fusion's own
// art, and that the card underlay keeps every card text colour at 4.5:1 or more over the worst
// wallpaper (white behind a dark card, black behind a light one), with the card values read from
// the Plasma style generator and CardPalette.qml so a change there is checked here too.
// Run: node tests/backdrop.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");
const root = path.join(__dirname, "..", "..", "..", "..");
const file = path.join(__dirname, "..", "contents", "ui", "code", "backdrop.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code + "\nglobalThis.__backdrop = { CARD_RADIUS, DARK_FILL, LIGHT_FILL, DARK_FLOOR, LIGHT_FLOOR };",
                    { filename: pathToFileURL(file).href });
const { isFusionArt, isFusionPackage, underlay } = globalThis;
const K = globalThis.__backdrop;

// --- Which wallpapers are Plasma Fusion art -----------------------------------------------------
const ambient = "org.plasmafusion.ambient";
assert.strictEqual(isFusionArt(ambient, { Image: "", Video: "" }), true, "ambient scene");
assert.strictEqual(isFusionArt(ambient, {}), true, "ambient with no keys yet");
assert.strictEqual(isFusionArt(ambient, null), true, "ambient before its configuration exists");
assert.strictEqual(isFusionArt(ambient, { Image: "/home/u/Pictures/snow.jpg", Video: "" }), false, "ambient picture");
assert.strictEqual(isFusionArt(ambient, { Image: "", Video: "/home/u/.cache/plasmafusion/wallpapers/x.mp4" }), false,
                   "ambient video");
assert.strictEqual(isFusionArt(ambient, { Image: "file:///home/u/a.png", Video: "/v.mp4" }), false, "picture and video");
assert.strictEqual(isFusionArt(ambient, { Image: "  ", Video: "" }), true, "blank is empty");
const image = "org.kde.image";
assert.strictEqual(isFusionArt(image, { Image: "" }), true, "stock image wallpaper, Global Theme default");
assert.strictEqual(isFusionArt(image, { Image: "PlasmaFusion" }), true, "package by name");
assert.strictEqual(isFusionArt(image, { Image: "/usr/share/wallpapers/PlasmaFusion-Glacier/" }), true, "package path");
assert.strictEqual(isFusionArt(image, { Image: "file:///usr/share/wallpapers/PlasmaFusion/contents/images/1920x1200.png" }),
                   true, "file inside the package");
assert.strictEqual(isFusionArt(image, { Image: "file:///home/u/Pictures/beach.jpg" }), false, "user picture");
assert.strictEqual(isFusionArt(image, { Image: "/usr/share/wallpapers/Next/" }), false, "another package");
assert.strictEqual(isFusionArt(image, { Image: "/home/u/PlasmaFusionFanArt.png" }), false, "a name that only starts alike");
assert.strictEqual(isFusionArt("org.kde.slideshow", {}), false, "slideshow");
assert.strictEqual(isFusionArt("org.kde.color", { Color: "255,255,255" }), false, "plain colour");
assert.strictEqual(isFusionArt("", {}), false, "no wallpaper item yet: the safe side");
assert.strictEqual(isFusionPackage("PlasmaFusion-NightGrid"), true);
// Only an installed wallpaper package counts: a user's own folder that happens to be called
// PlasmaFusion holds the user's pictures, which may be white.
assert.strictEqual(isFusionArt(image, { Image: "/home/u/Pictures/PlasmaFusion/white.png" }), false,
                   "a picture in a user folder named PlasmaFusion");
assert.strictEqual(isFusionArt(image, { Image: "file:///home/u/PlasmaFusion-Shots/white.png" }), false,
                   "a picture in a user folder named like a package");
assert.strictEqual(isFusionArt(image, { Image: "file:///home/u/.local/share/wallpapers/PlasmaFusion-Glacier/contents/images/1920x1200.png" }),
                   true, "a per-user package's image");
assert.strictEqual(isFusionPackage("/home/u/Pictures/PlasmaFusion"), false, "a folder outside wallpapers/");

// --- The style and palette values the floor is computed for --------------------------------------
const style = fs.readFileSync(path.join(root, "generators", "plasma-style", "gen_plasma_style.py"), "utf8");
const widgets = [...style.matchAll(/^\s*widget=dict\(fill=([^,]+(?:, \d+, \d+\))?|WHITE), a=([\d.]+), edge=[^)]*\), radius=(\d+)[,)]/gm)];
assert.strictEqual(widgets.length, 2, "gen_plasma_style.py: expected the dark and the light `widget` entries");
const parseFill = (s) => (s.trim() === "WHITE" ? [255, 255, 255] : s.replace(/[()\s]/g, "").split(",").map(Number));
const [darkStyle, lightStyle] = widgets.map((m) => ({ fill: parseFill(m[1]), a: Number(m[2]), radius: Number(m[3]) }));
assert.deepStrictEqual(K.DARK_FILL, darkStyle.fill, "backdrop.js DARK_FILL follows the style's dark card fill");
assert.deepStrictEqual(K.LIGHT_FILL, lightStyle.fill, "backdrop.js LIGHT_FILL follows the style's light card fill");
assert.strictEqual(K.CARD_RADIUS, darkStyle.radius, "backdrop.js CARD_RADIUS follows the style's card radius");
assert.strictEqual(K.CARD_RADIUS, lightStyle.radius);

const paletteFile = path.join(root, "packages", "plasmoids", "org.plasmafusion.weathercard", "contents", "ui", "CardPalette.qml");
const palette = fs.readFileSync(paletteFile, "utf8");
const roles = [...palette.matchAll(/readonly property color (\w+): dark \? "(#[0-9a-f]{6})" : "(#[0-9a-f]{6})"/g)]
    .map((m) => ({ name: m[1], dark: m[2], light: m[3] }))
    // The glyph accents and the meter bars are not text.
    .filter((r) => ["text", "label", "body", "day", "tertiary"].includes(r.name));
assert.strictEqual(roles.length, 5, "CardPalette.qml: expected the five text colours");

// WCAG 2 relative luminance and contrast ratio.
const hex = (s) => [1, 3, 5].map((i) => parseInt(s.slice(i, i + 2), 16));
const lum = (rgb) => {
    const [r, g, b] = rgb.map((c) => { c /= 255; return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4; });
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};
const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };
const over = (rgb, a, bg) => rgb.map((c, i) => a * c + (1 - a) * bg[i]);
// The card as drawn: the wallpaper, then the underlay, then the frame's own fill.
const surface = (st, floor, bg) => over(st.fill, st.a, over(st.fill, floor, bg));

const cases = [
    { name: "dark card over white", dark: true, st: darkStyle, bg: [255, 255, 255] },
    { name: "light card over black", dark: false, st: lightStyle, bg: [0, 0, 0] },
];
for (const c of cases) {
    const u = underlay(false, c.dark);
    assert.deepStrictEqual(u.slice(0, 3), c.st.fill, `${c.name}: the underlay is the card's own colour`);
    const withFloor = surface(c.st, u[3], c.bg);
    const without = surface(c.st, 0, c.bg);
    let failedWithout = 0;
    for (const r of roles) {
        const fg = hex(c.dark ? r.dark : r.light);
        const got = ratio(fg, withFloor);
        assert.ok(got >= 4.5, `${c.name}: ${r.name} ${c.dark ? r.dark : r.light} is ${got.toFixed(2)}:1 with the floor`);
        if (ratio(fg, without) < 4.5) {
            failedWithout += 1;
        }
    }
    // The reason the floor exists: without it these cards are illegible over such a wallpaper.
    assert.ok(failedWithout >= 2, `${c.name}: expected the bare frame to fail (got ${failedWithout} failing roles)`);
}
// On Plasma Fusion's own art nothing is drawn: the frosted card stays as designed.
assert.deepStrictEqual(underlay(true, true), [0, 0, 0, 0]);
assert.deepStrictEqual(underlay(true, false), [0, 0, 0, 0]);

console.log("backdrop: all checks passed");
