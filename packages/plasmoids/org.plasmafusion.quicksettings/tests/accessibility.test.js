// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/accessibility.js (not installed). Run: node tests/accessibility.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "accessibility.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });

const {
    GRAYSCALE_MODE,
    GRAYSCALE_INTENSITY,
    HIGH_CONTRAST_SCHEME,
    LARGE_TEXT_DELTA_PT,
    MIN_FONT_PT,
    MAX_FONT_PT,
    INHERITED_FONT_SENTINEL,
    parseKWinGrayscaleState,
    planGrayscaleToggle,
    parseFontPointSize,
    scaleFontString,
    planLargeTextToggle,
    isLargeTextActive,
    planReduceMotionToggle,
    isReduceMotionActive,
    planHighContrastToggle,
    isDarkLookAndFeel,
    parseProbeOutput,
} = globalThis;

// 1. Exported constants match KWin 6.8 and Plasma Fusion contracts.
assert.strictEqual(GRAYSCALE_MODE, 3, "KWin 6.8 Monochrome enum value is 3");
assert.strictEqual(GRAYSCALE_INTENSITY, 1.0, "default grayscale intensity is 1.0");
assert.strictEqual(HIGH_CONTRAST_SCHEME, "PlasmaFusionHighContrast");
assert.strictEqual(LARGE_TEXT_DELTA_PT, 3.0);
assert.strictEqual(MIN_FONT_PT, 6.0);
assert.strictEqual(MAX_FONT_PT, 24.0);
assert.strictEqual(INHERITED_FONT_SENTINEL, "__inherited__");

// 2. parseKWinGrayscaleState
assert.deepStrictEqual(
    parseKWinGrayscaleState(true, "3", "1.0"),
    { grayscaleActive: true, mode: 3, intensity: 1.0 },
    "loaded + Monochrome mode -> grayscaleActive true",
);
assert.deepStrictEqual(
    parseKWinGrayscaleState(true, 3, 0.8),
    { grayscaleActive: true, mode: 3, intensity: 0.8 },
    "numeric mode and intensity",
);
assert.deepStrictEqual(
    parseKWinGrayscaleState(true, "0", "0.75"),
    { grayscaleActive: false, mode: 0, intensity: 0.75 },
    "loaded Protanopia is not grayscale",
);
assert.deepStrictEqual(
    parseKWinGrayscaleState(true, "1", "0.9"),
    { grayscaleActive: false, mode: 1, intensity: 0.9 },
    "loaded Deuteranopia is not grayscale",
);
assert.deepStrictEqual(
    parseKWinGrayscaleState(true, "2", "1"),
    { grayscaleActive: false, mode: 2, intensity: 1.0 },
    "loaded Tritanopia is not grayscale",
);
assert.deepStrictEqual(
    parseKWinGrayscaleState(false, "3", "1.0"),
    { grayscaleActive: false, mode: 3, intensity: 1.0 },
    "unloaded effect with Mode=3 is not grayscaleActive",
);
assert.strictEqual(
    parseKWinGrayscaleState("true", "3", "1.0").grayscaleActive,
    false,
    "effectLoaded must strictly equal boolean true",
);
assert.deepStrictEqual(
    parseKWinGrayscaleState(true, "", ""),
    { grayscaleActive: false, mode: 0, intensity: 1.0 },
    "empty raw values fall back to mode 0 and intensity 1.0",
);
assert.deepStrictEqual(
    parseKWinGrayscaleState(true, "invalid", "2.5"),
    { grayscaleActive: false, mode: 0, intensity: 1.0 },
    "malformed mode falls back to 0 and intensity clamps to 1.0",
);
assert.deepStrictEqual(
    parseKWinGrayscaleState(false, "-1", "-0.4"),
    { grayscaleActive: false, mode: 0, intensity: 0.0 },
    "negative mode falls back to 0 and negative intensity clamps to 0.0",
);

// 3. planGrayscaleToggle
{
    const plan = planGrayscaleToggle(
        true,
        { loaded: false, mode: 0, intensity: 1.0 },
        { hadSaved: false, prevLoaded: false, prevMode: 0, prevIntensity: 1.0 },
    );
    assert.strictEqual(plan.action, "enable");
    assert.strictEqual(plan.pluginEnabled, true);
    assert.strictEqual(plan.targetMode, 3);
    assert.strictEqual(plan.targetIntensity, 1.0);
    assert.deepStrictEqual(plan.save, { prevLoaded: false, prevMode: 0, prevIntensity: 1.0 });
    assert.strictEqual(plan.clearSaved, false);
    assert.deepStrictEqual(plan.dbusCalls, ["loadEffect", "reconfigureEffect"]);
    assert.deepStrictEqual(plan.kwinWrites, [
        ["--file", "kwinrc", "--group", "Plugins", "--key", "colorblindnesscorrectionEnabled", "true"],
        ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Mode", "3"],
        ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Intensity", "1.0"],
    ]);
}

// Enabling grayscale while user already has Deuteranopia active preserves their filter!
{
    const plan = planGrayscaleToggle(
        true,
        { loaded: true, mode: 1, intensity: 0.75 },
        { hadSaved: false, prevLoaded: false, prevMode: 0, prevIntensity: 1.0 },
    );
    assert.deepStrictEqual(plan.save, { prevLoaded: true, prevMode: 1, prevIntensity: 0.75 });
    assert.deepStrictEqual(plan.dbusCalls, ["loadEffect", "reconfigureEffect"]);
}

// Re-enabling while already grayscale must NOT overwrite saved colorblindness snapshot.
{
    const plan = planGrayscaleToggle(
        true,
        { loaded: true, mode: 3, intensity: 1.0 },
        { hadSaved: true, prevLoaded: true, prevMode: 2, prevIntensity: 0.6 },
    );
    assert.strictEqual(plan.save, null, "already grayscale -> do not clobber saved filter");
    assert.strictEqual(plan.clearSaved, false);
    assert.deepStrictEqual(plan.dbusCalls, ["loadEffect", "reconfigureEffect"]);
}

// Disabling grayscale when user had Protanopia/Deuteranopia/Tritanopia loaded restores filter WITHOUT unloading!
for (const prevMode of [0, 1, 2]) {
    const plan = planGrayscaleToggle(
        false,
        { loaded: true, mode: 3, intensity: 1.0 },
        { hadSaved: true, prevLoaded: true, prevMode: prevMode, prevIntensity: 0.75 },
    );
    assert.strictEqual(plan.action, "disable");
    assert.strictEqual(plan.pluginEnabled, true, "keep plugin enabled for restored mode " + prevMode);
    assert.strictEqual(plan.targetMode, prevMode);
    assert.strictEqual(plan.targetIntensity, 0.75);
    assert.strictEqual(plan.clearSaved, true);
    assert.deepStrictEqual(plan.dbusCalls, ["reconfigureEffect"], "do not unload active colorblindness filter");
    assert.deepStrictEqual(plan.kwinWrites, [
        ["--file", "kwinrc", "--group", "Plugins", "--key", "colorblindnesscorrectionEnabled", "true"],
        ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Mode", String(prevMode)],
        ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Intensity", "0.75"],
    ]);
}

// Disabling grayscale when effect was previously off restores saved Mode/Intensity and unloads.
{
    const plan = planGrayscaleToggle(
        false,
        { loaded: true, mode: 3, intensity: 1.0 },
        { hadSaved: true, prevLoaded: false, prevMode: 2, prevIntensity: 0.6 },
    );
    assert.strictEqual(plan.action, "disable");
    assert.strictEqual(plan.pluginEnabled, false);
    assert.strictEqual(plan.clearSaved, true);
    assert.deepStrictEqual(plan.dbusCalls, ["unloadEffect"]);
    assert.deepStrictEqual(plan.kwinWrites, [
        ["--file", "kwinrc", "--group", "Plugins", "--key", "colorblindnesscorrectionEnabled", "false"],
        ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Mode", "2"],
        ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Intensity", "0.6"],
    ]);
}

// Disabling grayscale with no saved snapshot disables plugin, unloads, and clears saved keys.
{
    const plan = planGrayscaleToggle(
        false,
        { loaded: true, mode: 3, intensity: 1.0 },
        { hadSaved: false, prevLoaded: false, prevMode: 0, prevIntensity: 1.0 },
    );
    assert.strictEqual(plan.action, "disable");
    assert.strictEqual(plan.pluginEnabled, false);
    assert.strictEqual(plan.clearSaved, true);
    assert.deepStrictEqual(plan.dbusCalls, ["unloadEffect"]);
    assert.deepStrictEqual(plan.kwinWrites, [
        ["--file", "kwinrc", "--group", "Plugins", "--key", "colorblindnesscorrectionEnabled", "false"],
    ]);
}

// Disabling grayscale when corrupt saved snapshot recorded prevMode=3 still unloads cleanly.
{
    const plan = planGrayscaleToggle(
        false,
        { loaded: true, mode: 3, intensity: 1.0 },
        { hadSaved: true, prevLoaded: true, prevMode: 3, prevIntensity: 1.0 },
    );
    assert.strictEqual(plan.pluginEnabled, false);
    assert.deepStrictEqual(plan.dbusCalls, ["unloadEffect"]);
    assert.strictEqual(plan.clearSaved, true);
}

// 4. parseFontPointSize & scaleFontString
const MANROPE_975 = "Manrope,9.75,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0";
const MANROPE_1275 = "Manrope,12.75,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0";
const NOTO_10 = "Noto Sans,10,-1,5,50,0,0,0,0,0";
const NOTO_13 = "Noto Sans,13,-1,5,50,0,0,0,0,0";

assert.strictEqual(parseFontPointSize(MANROPE_975), 9.75);
assert.strictEqual(parseFontPointSize(NOTO_10), 10);
assert.strictEqual(parseFontPointSize("Manrope,-1,13,5,400,0,0,0,0,0"), -1, "pixel-sized font returns -1");
assert.strictEqual(parseFontPointSize("Manrope,10,13,5,400,0,0,0,0,0"), -1, "positive pixelSize returns -1");
for (const bad of ["", "   ", null, undefined, 42, "Manrope", "Manrope,10", ",10,-1,5", "Manrope,0,-1,5", "Manrope,-5,-1,5", "Manrope,abc,-1,5", "Manrope,10px,-1,5", "Manrope,10,bad,5"]) {
    assert.strictEqual(parseFontPointSize(bad), -1, "expected -1 for malformed font: " + String(bad));
    assert.strictEqual(scaleFontString(bad, 3.0), "", "scaleFontString never corrupts: " + String(bad));
}

assert.strictEqual(scaleFontString(MANROPE_975, 3.0), MANROPE_1275, "Manrope 9.75 + 3 -> 12.75");
assert.strictEqual(scaleFontString(MANROPE_1275, -3.0), MANROPE_975, "Manrope 12.75 - 3 -> 9.75");
assert.strictEqual(scaleFontString(NOTO_10, 3.0), NOTO_13, "integer point size formats cleanly without .0");
assert.strictEqual(
    scaleFontString("Inter,10.1,-1,5,400,0,0,0,0,0", 0.2),
    "Inter,10.3,-1,5,400,0,0,0,0,0",
    "no IEEE-754 trailing garbage decimals",
);
assert.strictEqual(
    scaleFontString("Manrope,22.5,-1,5,400,0,0,0,0,0", 3.0),
    "Manrope,24,-1,5,400,0,0,0,0,0",
    "upper clamp at MAX_FONT_PT (24)",
);
assert.strictEqual(
    scaleFontString("Manrope,26,-1,5,400,0,0,0,0,0", 3.0),
    "Manrope,26,-1,5,400,0,0,0,0,0",
    "positive delta preserves font already above MAX_FONT_PT instead of shrinking it",
);
assert.strictEqual(
    scaleFontString("Manrope,7.5,-1,5,400,0,0,0,0,0", -3.0),
    "Manrope,6,-1,5,400,0,0,0,0,0",
    "lower clamp at MIN_FONT_PT (6)",
);
assert.strictEqual(
    scaleFontString("Manrope,5,-1,5,400,0,0,0,0,0", -3.0),
    "Manrope,5,-1,5,400,0,0,0,0,0",
    "negative delta preserves font already below MIN_FONT_PT instead of enlarging it",
);
assert.strictEqual(scaleFontString(MANROPE_975, NaN), "", "NaN delta returns empty");
assert.strictEqual(scaleFontString(MANROPE_975, Infinity), "", "Infinity delta returns empty");

// 5. planLargeTextToggle & isLargeTextActive
{
    const cur = { font: MANROPE_975, menuFont: MANROPE_975, toolBarFont: MANROPE_975 };
    const plan = planLargeTextToggle(true, cur, { font: "", menuFont: "", toolBarFont: "" });
    assert.strictEqual(plan.action, "enable");
    assert.strictEqual(plan.clearSaved, false);
    assert.deepStrictEqual(plan.save, cur);
    assert.deepStrictEqual(plan.write, { font: MANROPE_1275, menuFont: MANROPE_1275, toolBarFont: MANROPE_1275 });
    assert.deepStrictEqual(plan.deleteKeys, []);
}
{
    // Enabling when General/font is absent (inherited) scales from default UI font but saves
    // INHERITED_FONT_SENTINEL so disabling deletes the key instead of pinning an explicit font.
    const cur = { font: "", menuFont: "", toolBarFont: "" };
    const enablePlan = planLargeTextToggle(true, cur, { font: "", menuFont: "", toolBarFont: "" });
    assert.strictEqual(enablePlan.action, "enable");
    assert.deepStrictEqual(enablePlan.save, { font: INHERITED_FONT_SENTINEL, menuFont: "", toolBarFont: "" });
    assert.deepStrictEqual(enablePlan.write, { font: MANROPE_1275, menuFont: "", toolBarFont: "" });
    assert.deepStrictEqual(enablePlan.deleteKeys, []);
    assert.strictEqual(
        isLargeTextActive(enablePlan.write.font, enablePlan.save.font),
        true,
        "enlarged inherited font reports active via sentinel",
    );

    const disablePlan = planLargeTextToggle(
        false,
        { font: MANROPE_1275, menuFont: "", toolBarFont: "" },
        { font: INHERITED_FONT_SENTINEL, menuFont: "", toolBarFont: "" },
    );
    assert.strictEqual(disablePlan.action, "disable");
    assert.strictEqual(disablePlan.clearSaved, true);
    assert.deepStrictEqual(disablePlan.write, { font: "", menuFont: "", toolBarFont: "" });
    assert.deepStrictEqual(disablePlan.deleteKeys, ["font"], "inherited font is restored by deleting the override");
    assert.strictEqual(isLargeTextActive("", ""), false, "after fresh probe with deleted key, Large text is off");
}
{
    // If savedFonts.font is already set, do not clobber saved snapshot.
    const cur = { font: MANROPE_1275, menuFont: MANROPE_1275, toolBarFont: MANROPE_1275 };
    const sav = { font: MANROPE_975, menuFont: MANROPE_975, toolBarFont: MANROPE_975 };
    const plan = planLargeTextToggle(true, cur, sav);
    assert.strictEqual(plan.action, "enable");
    assert.strictEqual(plan.save, null);
    assert.strictEqual(parseFontPointSize(plan.write.font), 15.75);
}
{
    // Malformed font returns noop and never corrupts config.
    const plan = planLargeTextToggle(true, { font: "broken", menuFont: "", toolBarFont: "" }, {});
    assert.strictEqual(plan.action, "noop");
    assert.strictEqual(plan.save, null);
    assert.deepStrictEqual(plan.deleteKeys, []);
}
{
    // Disable restores savedFonts verbatim and clears saved keys.
    const cur = { font: MANROPE_1275, menuFont: MANROPE_1275, toolBarFont: MANROPE_1275 };
    const sav = { font: MANROPE_975, menuFont: MANROPE_975, toolBarFont: MANROPE_975 };
    const plan = planLargeTextToggle(false, cur, sav);
    assert.strictEqual(plan.action, "disable");
    assert.strictEqual(plan.clearSaved, true);
    assert.strictEqual(plan.save, null);
    assert.deepStrictEqual(plan.write, sav);
    assert.deepStrictEqual(plan.deleteKeys, []);
}
{
    // Disable without savedFonts scales down by -3.0 pt, clamped >= 9.75, and stays OFF on a fresh probe.
    const plan15 = planLargeTextToggle(
        false,
        { font: "Manrope,15,-1,5,400,0,0,0,0,0", menuFont: "Manrope,12,-1,5,400,0,0,0,0,0", toolBarFont: "" },
        { font: "", menuFont: "", toolBarFont: "" },
    );
    assert.strictEqual(plan15.action, "disable");
    assert.strictEqual(plan15.clearSaved, true);
    assert.strictEqual(plan15.write.font, "Manrope,12,-1,5,400,0,0,0,0,0");
    assert.strictEqual(plan15.write.menuFont, "Manrope,9.75,-1,5,400,0,0,0,0,0", "12 - 3 = 9 clamped >= 9.75");
    assert.strictEqual(plan15.write.toolBarFont, "");
    assert.deepStrictEqual(plan15.deleteKeys, []);
    assert.strictEqual(
        isLargeTextActive(plan15.write.font, ""),
        false,
        "after disabling 15 pt -> 12 pt and clearing saved font, a fresh probe must report Large text OFF",
    );
}
{
    // User-selected 12 pt baseline is NOT treated as active until Quick Settings enlarges it.
    const user12 = "Manrope,12,-1,5,400,0,0,0,0,0";
    assert.strictEqual(isLargeTextActive(user12, ""), false, "user-chosen 12 pt baseline without saved font is OFF");
    assert.strictEqual(isLargeTextActive(MANROPE_1275, ""), false, "unowned 12.75 pt font without saved font is OFF");
    const en = planLargeTextToggle(true, { font: user12, menuFont: "", toolBarFont: "" }, { font: "", menuFont: "", toolBarFont: "" });
    assert.strictEqual(en.write.font, "Manrope,15,-1,5,400,0,0,0,0,0");
    assert.strictEqual(en.save.font, user12);
    assert.strictEqual(isLargeTextActive(en.write.font, en.save.font), true, "enlarged 15 pt over 12 pt baseline is ON");
    const dis = planLargeTextToggle(false, { font: en.write.font, menuFont: "", toolBarFont: "" }, { font: en.save.font, menuFont: "", toolBarFont: "" });
    assert.strictEqual(dis.write.font, user12, "disabling restores user's 12 pt baseline");
    assert.strictEqual(isLargeTextActive(dis.write.font, ""), false, "fresh probe after restoring 12 pt baseline is OFF");
}
assert.strictEqual(isLargeTextActive(MANROPE_975, ""), false);
assert.strictEqual(isLargeTextActive(MANROPE_1275, MANROPE_975), true);
assert.strictEqual(isLargeTextActive("Manrope,11.5,-1,5,400,0,0,0,0,0", "Manrope,8.5,-1,5,400,0,0,0,0,0"), true);
assert.strictEqual(isLargeTextActive("Manrope,8.5,-1,5,400,0,0,0,0,0", "Manrope,8.5,-1,5,400,0,0,0,0,0"), false);
assert.strictEqual(isLargeTextActive(MANROPE_975, INHERITED_FONT_SENTINEL), false, "manually shrunk font with sentinel is OFF");
{
    // Fonts already at or above MAX_FONT_PT (24 pt) are preserved as a noop (never shrunk).
    const font26 = "Manrope,26,-1,5,400,0,0,0,0,0";
    const font24 = "Manrope,24,-1,5,400,0,0,0,0,0";
    const plan26 = planLargeTextToggle(true, { font: font26, menuFont: font26, toolBarFont: "" }, {});
    assert.strictEqual(plan26.action, "noop", "26 pt font above ceiling must not be shrunk");
    assert.strictEqual(plan26.save, null);
    assert.deepStrictEqual(plan26.write, { font: "", menuFont: "", toolBarFont: "" });
    const plan24 = planLargeTextToggle(true, { font: font24, menuFont: "", toolBarFont: "" }, {});
    assert.strictEqual(plan24.action, "noop", "24 pt font already at ceiling is a noop");
    assert.strictEqual(isLargeTextActive(font24, font26), false);

    // Capped increase (< 1.0 pt gain, e.g. 23.5 pt -> 24 pt) reports active on fresh probe and restores cleanly.
    const font235 = "Manrope,23.5,-1,5,400,0,0,0,0,0";
    const capEn = planLargeTextToggle(true, { font: font235, menuFont: font26, toolBarFont: "" }, {});
    assert.strictEqual(capEn.action, "enable");
    assert.strictEqual(capEn.write.font, font24, "23.5 pt clamps to 24 pt");
    assert.strictEqual(capEn.write.menuFont, "", "26 pt menuFont above ceiling is left untouched");
    assert.strictEqual(capEn.save.font, font235);
    assert.strictEqual(capEn.save.menuFont, "", "untouched 26 pt menuFont is not saved for overwrite");
    assert.strictEqual(
        isLargeTextActive(capEn.write.font, capEn.save.font),
        true,
        "capped +0.5 pt increase (23.5 -> 24 pt) reports Large text active on fresh probe",
    );
    assert.strictEqual(isLargeTextActive(font235, font235), false, "un-enlarged 23.5 pt baseline reports inactive");
    const capDis = planLargeTextToggle(false, { font: font24, menuFont: font26, toolBarFont: "" }, capEn.save);
    assert.strictEqual(capDis.write.font, font235, "disable restores 23.5 pt baseline");
    assert.strictEqual(capDis.write.menuFont, "", "disable leaves untouched 26 pt menuFont alone");
    assert.strictEqual(isLargeTextActive(capDis.write.font, ""), false);
}

// 6. planReduceMotionToggle & isReduceMotionActive
assert.deepStrictEqual(
    planReduceMotionToggle(true, "", ""),
    { action: "enable", factor: "0", deleteFactor: false, savePrevious: "1", clearPrevious: false },
    "enable from default unset saves 1 and writes 0",
);
assert.deepStrictEqual(
    planReduceMotionToggle(true, "0.5", ""),
    { action: "enable", factor: "0", deleteFactor: false, savePrevious: "0.5", clearPrevious: false },
    "enable preserves non-zero custom AnimationDurationFactor",
);
assert.deepStrictEqual(
    planReduceMotionToggle(true, "0.004", ""),
    { action: "enable", factor: "0", deleteFactor: false, savePrevious: "0.004", clearPrevious: false },
    "enable preserves small positive factor 0.004 without rounding to 0",
);
assert.deepStrictEqual(
    planReduceMotionToggle(true, "0", "0.5"),
    { action: "enable", factor: "0", deleteFactor: false, savePrevious: "0.5", clearPrevious: false },
    "re-enabling while factor is 0 preserves saved previous factor",
);
assert.deepStrictEqual(
    planReduceMotionToggle(true, "0", "0.004"),
    { action: "enable", factor: "0", deleteFactor: false, savePrevious: "0.004", clearPrevious: false },
    "re-enabling while factor is 0 preserves saved 0.004 without rounding",
);
assert.deepStrictEqual(
    planReduceMotionToggle(false, "0", "0.5"),
    { action: "disable", factor: "0.5", deleteFactor: false, savePrevious: null, clearPrevious: true },
    "disable restores saved positive factor and clears PreviousAnimationDurationFactor",
);
assert.deepStrictEqual(
    planReduceMotionToggle(false, "0", "0.004"),
    { action: "disable", factor: "0.004", deleteFactor: false, savePrevious: null, clearPrevious: true },
    "disable restores saved 0.004 without rounding to 0",
);
assert.deepStrictEqual(
    planReduceMotionToggle(true, ".250", ""),
    { action: "enable", factor: "0", deleteFactor: false, savePrevious: "0.25", clearPrevious: false },
    "normalizes leading dot and trailing zeros without precision loss",
);
assert.deepStrictEqual(
    planReduceMotionToggle(false, "0", ""),
    { action: "disable", factor: "1", deleteFactor: true, savePrevious: null, clearPrevious: true },
    "disable without saved factor deletes key (default 1) and clears saved key",
);
assert.deepStrictEqual(
    planReduceMotionToggle(false, "0", "0"),
    { action: "disable", factor: "1", deleteFactor: true, savePrevious: null, clearPrevious: true },
    "disable with non-positive saved factor falls back to delete/default 1",
);
assert.strictEqual(isReduceMotionActive("0"), true);
assert.strictEqual(isReduceMotionActive("0.0"), true);
assert.strictEqual(isReduceMotionActive(""), false);
assert.strictEqual(isReduceMotionActive("1"), false);
assert.strictEqual(isReduceMotionActive("0.5"), false);
assert.strictEqual(isReduceMotionActive("invalid"), false);

// 7. planHighContrastToggle & isDarkLookAndFeel
assert.deepStrictEqual(
    planHighContrastToggle(true, "PlasmaFusionDark", "", true),
    {
        action: "enable",
        targetScheme: "PlasmaFusionHighContrast",
        gsettingsValue: "true",
        savePrevious: "PlasmaFusionDark",
        clearPrevious: false,
    },
);
assert.deepStrictEqual(
    planHighContrastToggle(true, "PlasmaFusionHighContrast", "BreezeLight", false),
    {
        action: "enable",
        targetScheme: "PlasmaFusionHighContrast",
        gsettingsValue: "true",
        savePrevious: null,
        clearPrevious: false,
    },
    "enabling while already HighContrast never overwrites saved scheme",
);
assert.strictEqual(
    planHighContrastToggle(true, "Bad;Scheme", "", true).savePrevious,
    null,
    "unsafe current scheme is not saved",
);
assert.deepStrictEqual(
    planHighContrastToggle(false, "PlasmaFusionHighContrast", "Breeze_Dark.v1-custom", true),
    {
        action: "disable",
        targetScheme: "Breeze_Dark.v1-custom",
        gsettingsValue: "false",
        savePrevious: null,
        clearPrevious: true,
    },
    "restores valid saved scheme",
);
for (const unsafe of ["", null, undefined, "foo bar", "a;rm -rf /", "$(id)", "../etc/passwd", "..", ".", "a'b", "PlasmaFusionHighContrast"]) {
    assert.strictEqual(
        planHighContrastToggle(false, "PlasmaFusionHighContrast", unsafe, true).targetScheme,
        "PlasmaFusionDark",
        "dark fallback on invalid/unsafe saved scheme: " + String(unsafe),
    );
    assert.strictEqual(
        planHighContrastToggle(false, "PlasmaFusionHighContrast", unsafe, false).targetScheme,
        "PlasmaFusionLight",
        "light fallback on invalid/unsafe saved scheme: " + String(unsafe),
    );
}

assert.strictEqual(isDarkLookAndFeel("org.plasmafusion.dark.desktop"), true);
assert.strictEqual(isDarkLookAndFeel("org.plasmafusion.light.desktop"), false);
assert.strictEqual(isDarkLookAndFeel("org.kde.breezedark.desktop"), true);
assert.strictEqual(isDarkLookAndFeel("org.kde.breeze.desktop"), false);
assert.strictEqual(isDarkLookAndFeel(""), true);

// 8. parseProbeOutput (batched kreadconfig6 key=value output)
{
    const sample = [
        "mode=3",
        "intensity=0.85",
        "prevLoaded=true",
        "prevMode=1",
        "prevIntensity=0.75",
        "colorScheme=PlasmaFusionHighContrast",
        "prevColorScheme=PlasmaFusionDark",
        "lookAndFeel=org.plasmafusion.dark.desktop",
        "animFactor=0",
        "prevAnimFactor=0.5",
        "font=" + MANROPE_1275,
        "menuFont=" + MANROPE_1275,
        "toolBarFont=",
        "prevFont=" + MANROPE_975,
        "prevMenuFont=" + MANROPE_975,
        "prevToolBarFont=",
    ].join("\n") + "\n";
    const parsed = parseProbeOutput(sample);
    assert.strictEqual(parsed.mode, "3");
    assert.strictEqual(parsed.intensity, "0.85");
    assert.deepStrictEqual(parsed.savedGrayscale, {
        hadSaved: true,
        prevLoaded: true,
        prevMode: 1,
        prevIntensity: 0.75,
    });
    assert.strictEqual(parsed.colorScheme, "PlasmaFusionHighContrast");
    assert.strictEqual(parsed.prevColorScheme, "PlasmaFusionDark");
    assert.strictEqual(parsed.lookAndFeel, "org.plasmafusion.dark.desktop");
    assert.strictEqual(parsed.animFactor, "0");
    assert.strictEqual(parsed.prevAnimFactor, "0.5");
    assert.deepStrictEqual(parsed.currentFonts, {
        font: MANROPE_1275,
        menuFont: MANROPE_1275,
        toolBarFont: "",
    });
    assert.deepStrictEqual(parsed.savedFonts, {
        font: MANROPE_975,
        menuFont: MANROPE_975,
        toolBarFont: "",
    });
}
{
    const emptyParsed = parseProbeOutput("");
    assert.strictEqual(emptyParsed.savedGrayscale.hadSaved, false);
    assert.strictEqual(emptyParsed.colorScheme, "");
}

console.log("accessibility: all checks passed");
