.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Pure state-parsing and toggle-planning helpers for the Accessibility & Bedside Grayscale
    service (contents/ui/services/Accessibility.qml). Tested by tests/accessibility.test.js (node).
*/

// Verified KWin 6.8 ColorBlindnessCorrectionEffect::Monochrome enum value.
var GRAYSCALE_MODE = 3;
var GRAYSCALE_INTENSITY = 1.0;
var COLORBLIND_EFFECT = "colorblindnesscorrection";

var HIGH_CONTRAST_SCHEME = "PlasmaFusionHighContrast";
var DEFAULT_DARK_SCHEME = "PlasmaFusionDark";
var DEFAULT_LIGHT_SCHEME = "PlasmaFusionLight";

var LARGE_TEXT_DELTA_PT = 3.0;
var MIN_FONT_PT = 6.0;
var MAX_FONT_PT = 24.0;
var LARGE_TEXT_THRESHOLD_PT = 12.0;
var DEFAULT_BASE_FONT_PT = 9.75;
var DEFAULT_UI_FONT = "Manrope,9.75,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0";

var SAFE_SCHEME_RE = /^[A-Za-z0-9._-]+$/;
var NUMBER_RE = /^[+-]?(?:\d+(?:\.\d+)?|\.\d+)$/;
var INT_RE = /^-?\d+$/;

function parseNonNegativeInt(raw, fallback) {
    if (raw === null || raw === undefined) {
        return fallback;
    }
    const text = String(raw).trim();
    if (!INT_RE.test(text)) {
        return fallback;
    }
    const n = parseInt(text, 10);
    return n >= 0 ? n : fallback;
}

function parseClampedIntensity(raw, fallback) {
    if (raw === null || raw === undefined) {
        return fallback;
    }
    const text = String(raw).trim();
    if (text === "" || !NUMBER_RE.test(text)) {
        return fallback;
    }
    const n = Number(text);
    if (!isFinite(n)) {
        return fallback;
    }
    return Math.max(0.0, Math.min(1.0, n));
}

function formatCleanNumber(value) {
    const rounded = Math.round(value * 100) / 100;
    return String(rounded === 0 ? 0 : rounded);
}

function formatIntensity(value) {
    const clamped = Math.max(0.0, Math.min(1.0, Number(value)));
    const rounded = Math.round(clamped * 100) / 100;
    if (rounded === 1) {
        return "1.0";
    }
    if (rounded === 0) {
        return "0.0";
    }
    return String(rounded);
}

function parseKWinGrayscaleState(effectLoaded, modeRaw, intensityRaw) {
    const loaded = effectLoaded === true;
    const mode = parseNonNegativeInt(modeRaw, 0);
    const intensity = parseClampedIntensity(intensityRaw, GRAYSCALE_INTENSITY);
    return {
        grayscaleActive: loaded && mode === GRAYSCALE_MODE,
        mode: mode,
        intensity: intensity,
    };
}

function planGrayscaleToggle(enable, current, saved) {
    const cur = current || {};
    const sav = saved || {};
    const curLoaded = cur.loaded === true;
    const curMode = parseNonNegativeInt(cur.mode, 0);
    const curIntensity = parseClampedIntensity(cur.intensity, GRAYSCALE_INTENSITY);

    const hadSaved = sav.hadSaved === true;
    const prevLoaded = sav.prevLoaded === true;
    const prevMode = parseNonNegativeInt(sav.prevMode, -1);
    const prevIntensity = parseClampedIntensity(sav.prevIntensity, GRAYSCALE_INTENSITY);

    if (enable) {
        const alreadyGrayscale = curLoaded && curMode === GRAYSCALE_MODE;
        const save = alreadyGrayscale ? null : {
            prevLoaded: curLoaded,
            prevMode: curMode,
            prevIntensity: curIntensity,
        };
        const stateWrites = save ? [
            ["--file", "plasmafusionrc", "--group", "Accessibility", "--key", "PreviousColorBlindnessLoaded",
                save.prevLoaded ? "true" : "false"],
            ["--file", "plasmafusionrc", "--group", "Accessibility", "--key", "PreviousColorBlindnessMode",
                String(save.prevMode)],
            ["--file", "plasmafusionrc", "--group", "Accessibility", "--key", "PreviousColorBlindnessIntensity",
                formatIntensity(save.prevIntensity)],
        ] : [];
        const kwinWrites = [
            ["--file", "kwinrc", "--group", "Plugins", "--key", "colorblindnesscorrectionEnabled", "true"],
            ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Mode",
                String(GRAYSCALE_MODE)],
            ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Intensity",
                formatIntensity(GRAYSCALE_INTENSITY)],
        ];
        return {
            action: "enable",
            pluginEnabled: true,
            targetMode: GRAYSCALE_MODE,
            targetIntensity: GRAYSCALE_INTENSITY,
            save: save,
            clearSaved: false,
            stateWrites: stateWrites,
            kwinWrites: kwinWrites,
            dbusCalls: ["loadEffect", "reconfigureEffect"],
        };
    }

    const validPrevColorFilter = hadSaved && prevMode >= 0 && prevMode <= 2;
    const restoreActiveFilter = validPrevColorFilter && prevLoaded;
    const stateWrites = [
        ["--file", "plasmafusionrc", "--group", "Accessibility", "--key", "PreviousColorBlindnessLoaded", "--delete"],
        ["--file", "plasmafusionrc", "--group", "Accessibility", "--key", "PreviousColorBlindnessMode", "--delete"],
        ["--file", "plasmafusionrc", "--group", "Accessibility", "--key", "PreviousColorBlindnessIntensity", "--delete"],
    ];

    if (restoreActiveFilter) {
        return {
            action: "disable",
            pluginEnabled: true,
            targetMode: prevMode,
            targetIntensity: prevIntensity,
            save: null,
            clearSaved: true,
            stateWrites: stateWrites,
            kwinWrites: [
                ["--file", "kwinrc", "--group", "Plugins", "--key", "colorblindnesscorrectionEnabled", "true"],
                ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Mode",
                    String(prevMode)],
                ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Intensity",
                    formatIntensity(prevIntensity)],
            ],
            dbusCalls: ["reconfigureEffect"],
        };
    }

    const kwinWrites = [
        ["--file", "kwinrc", "--group", "Plugins", "--key", "colorblindnesscorrectionEnabled", "false"],
    ];
    if (validPrevColorFilter) {
        kwinWrites.push(
            ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Mode",
                String(prevMode)],
            ["--file", "kwinrc", "--group", "Effect-colorblindnesscorrection", "--key", "Intensity",
                formatIntensity(prevIntensity)],
        );
    }
    return {
        action: "disable",
        pluginEnabled: false,
        targetMode: validPrevColorFilter ? prevMode : -1,
        targetIntensity: validPrevColorFilter ? prevIntensity : GRAYSCALE_INTENSITY,
        save: null,
        clearSaved: true,
        stateWrites: stateWrites,
        kwinWrites: kwinWrites,
        dbusCalls: ["unloadEffect"],
    };
}

// Parses Qt QFont::toString() CSV ("Family,pointSize,pixelSize,..."). Returns a positive point
// size or -1 when malformed or pixel-sized.
function parseFontPointSize(fontSpec) {
    if (typeof fontSpec !== "string") {
        return -1;
    }
    const trimmed = fontSpec.trim();
    if (trimmed.length === 0) {
        return -1;
    }
    const parts = trimmed.split(",");
    if (parts.length < 3 || parts[0].trim().length === 0) {
        return -1;
    }
    const ptRaw = parts[1].trim();
    if (!NUMBER_RE.test(ptRaw)) {
        return -1;
    }
    const pt = Number(ptRaw);
    if (!isFinite(pt) || pt <= 0) {
        return -1;
    }
    const pxRaw = parts[2].trim();
    if (!INT_RE.test(pxRaw)) {
        return -1;
    }
    const px = parseInt(pxRaw, 10);
    if (px > 0) {
        return -1;
    }
    return pt;
}

function scaleFontWithBounds(fontSpec, deltaPt, minPt, maxPt) {
    if (typeof deltaPt !== "number" || !isFinite(deltaPt)) {
        return "";
    }
    const pt = parseFontPointSize(fontSpec);
    if (pt <= 0) {
        return "";
    }
    const parts = fontSpec.trim().split(",");
    const next = Math.max(minPt, Math.min(maxPt, pt + deltaPt));
    parts[1] = formatCleanNumber(next);
    return parts.join(",");
}

function scaleFontString(fontSpec, deltaPt) {
    return scaleFontWithBounds(fontSpec, deltaPt, MIN_FONT_PT, MAX_FONT_PT);
}

function isLargeTextActive(currentFont, savedFont) {
    const curPt = parseFontPointSize(currentFont);
    if (curPt <= 0) {
        return false;
    }
    if (curPt >= LARGE_TEXT_THRESHOLD_PT) {
        return true;
    }
    const savedPt = parseFontPointSize(savedFont);
    return savedPt > 0 && curPt >= savedPt + 1.0;
}

function planLargeTextToggle(enable, currentFonts, savedFonts) {
    const cur = currentFonts || {};
    const sav = savedFonts || {};
    const keys = ["font", "menuFont", "toolBarFont"];

    if (enable) {
        const write = { font: "", menuFont: "", toolBarFont: "" };
        for (let i = 0; i < keys.length; ++i) {
            const k = keys[i];
            write[k] = scaleFontString(cur[k], LARGE_TEXT_DELTA_PT);
        }
        if (write.font === "") {
            return {
                action: "noop",
                save: null,
                write: write,
                clearSaved: false,
            };
        }
        const hasSaved = typeof sav.font === "string" && sav.font.trim().length > 0;
        const save = hasSaved ? null : {
            font: typeof cur.font === "string" ? cur.font.trim() : "",
            menuFont: typeof cur.menuFont === "string" ? cur.menuFont.trim() : "",
            toolBarFont: typeof cur.toolBarFont === "string" ? cur.toolBarFont.trim() : "",
        };
        return {
            action: "enable",
            save: save,
            write: write,
            clearSaved: false,
        };
    }

    const hasSaved = typeof sav.font === "string" && parseFontPointSize(sav.font) > 0;
    const write = { font: "", menuFont: "", toolBarFont: "" };
    for (let i = 0; i < keys.length; ++i) {
        const k = keys[i];
        if (hasSaved) {
            write[k] = typeof sav[k] === "string" && parseFontPointSize(sav[k]) > 0 ? sav[k].trim() : "";
        } else {
            write[k] = scaleFontWithBounds(cur[k], -LARGE_TEXT_DELTA_PT, DEFAULT_BASE_FONT_PT, MAX_FONT_PT);
        }
    }
    return {
        action: "disable",
        save: null,
        write: write,
        clearSaved: true,
    };
}

function parsePositiveFactor(raw) {
    if (raw === null || raw === undefined) {
        return -1;
    }
    const text = String(raw).trim();
    if (text === "" || !NUMBER_RE.test(text)) {
        return -1;
    }
    const n = Number(text);
    return isFinite(n) && n > 0 ? n : -1;
}

function isReduceMotionActive(factorRaw) {
    if (factorRaw === null || factorRaw === undefined) {
        return false;
    }
    const text = String(factorRaw).trim();
    if (text === "" || !NUMBER_RE.test(text)) {
        return false;
    }
    const n = Number(text);
    return isFinite(n) && n === 0;
}

function planReduceMotionToggle(enable, currentFactor, savedFactor) {
    if (enable) {
        const curPos = parsePositiveFactor(currentFactor);
        const savedPos = parsePositiveFactor(savedFactor);
        let prevText = "1";
        if (curPos > 0) {
            prevText = formatCleanNumber(curPos);
        } else if (isReduceMotionActive(currentFactor) && savedPos > 0) {
            prevText = formatCleanNumber(savedPos);
        }
        return {
            action: "enable",
            factor: "0",
            deleteFactor: false,
            savePrevious: prevText,
            clearPrevious: false,
        };
    }

    const savedPos = parsePositiveFactor(savedFactor);
    if (savedPos > 0) {
        return {
            action: "disable",
            factor: formatCleanNumber(savedPos),
            deleteFactor: false,
            savePrevious: null,
            clearPrevious: true,
        };
    }
    return {
        action: "disable",
        factor: "1",
        deleteFactor: true,
        savePrevious: null,
        clearPrevious: true,
    };
}

function isSafeSchemeName(scheme) {
    if (typeof scheme !== "string" || scheme.length === 0) {
        return false;
    }
    if (scheme === "." || scheme === ".." || scheme.indexOf("..") >= 0) {
        return false;
    }
    return SAFE_SCHEME_RE.test(scheme);
}

function planHighContrastToggle(enable, currentScheme, savedScheme, darkLookAndFeel) {
    const cur = typeof currentScheme === "string" ? currentScheme.trim() : "";
    const sav = typeof savedScheme === "string" ? savedScheme.trim() : "";

    if (enable) {
        const shouldSave = isSafeSchemeName(cur) && cur !== HIGH_CONTRAST_SCHEME;
        return {
            action: "enable",
            targetScheme: HIGH_CONTRAST_SCHEME,
            gsettingsValue: "true",
            savePrevious: shouldSave ? cur : null,
            clearPrevious: false,
        };
    }

    const fallback = darkLookAndFeel ? DEFAULT_DARK_SCHEME : DEFAULT_LIGHT_SCHEME;
    const target = isSafeSchemeName(sav) && sav !== HIGH_CONTRAST_SCHEME ? sav : fallback;
    return {
        action: "disable",
        targetScheme: target,
        gsettingsValue: "false",
        savePrevious: null,
        clearPrevious: true,
    };
}

function isDarkLookAndFeel(lookAndFeelPackage) {
    const pkg = typeof lookAndFeelPackage === "string" ? lookAndFeelPackage.trim().toLowerCase() : "";
    if (pkg === "" || pkg === "org.plasmafusion.dark.desktop") {
        return true;
    }
    if (pkg === "org.plasmafusion.light.desktop" || pkg === "org.kde.breeze.desktop") {
        return false;
    }
    if (pkg.indexOf("light") >= 0) {
        return false;
    }
    return pkg.indexOf("dark") >= 0;
}

// Parses the single batched `key=value` output produced by Accessibility.qml's probe command.
function parseProbeOutput(stdout) {
    const map = {};
    const lines = String(stdout || "").split("\n");
    for (let i = 0; i < lines.length; ++i) {
        const line = lines[i].replace(/\r$/, "");
        const eq = line.indexOf("=");
        if (eq > 0) {
            map[line.slice(0, eq)] = line.slice(eq + 1).trim();
        }
    }
    const prevLoadedRaw = map.prevLoaded || "";
    const prevModeRaw = map.prevMode || "";
    const prevIntensityRaw = map.prevIntensity || "";
    const hadSaved = prevLoadedRaw !== "" || prevModeRaw !== "" || prevIntensityRaw !== "";
    return {
        mode: map.mode || "",
        intensity: map.intensity || "",
        savedGrayscale: {
            hadSaved: hadSaved,
            prevLoaded: prevLoadedRaw === "true",
            prevMode: parseNonNegativeInt(prevModeRaw, -1),
            prevIntensity: parseClampedIntensity(prevIntensityRaw, GRAYSCALE_INTENSITY),
        },
        colorScheme: map.colorScheme || "",
        prevColorScheme: map.prevColorScheme || "",
        lookAndFeel: map.lookAndFeel || "",
        animFactor: map.animFactor || "",
        prevAnimFactor: map.prevAnimFactor || "",
        currentFonts: {
            font: map.font || "",
            menuFont: map.menuFont || "",
            toolBarFont: map.toolBarFont || "",
        },
        savedFonts: {
            font: map.prevFont || "",
            menuFont: map.prevMenuFont || "",
            toolBarFont: map.prevToolBarFont || "",
        },
    };
}
