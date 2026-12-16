.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Pop-up sheet width (main.qml outerWidth): desktop width comes from the widget's popupWidth
    setting (356..560 px, default 356), scaled with the user's text size and capped to the
    available screen width; tablet posture keeps 400 px (landscape) and min(W - 32, 560)
    (portrait). Tests: tests/sheet.test.js (not installed).
*/

var DEFAULT_WIDTH = 356;
var MIN_WIDTH = 356;
var MAX_WIDTH = 560;
var TABLET_WIDTH = 400;
var PORTRAIT_MAX_WIDTH = 560;
var SCREEN_INSET = 32;

// Clamps a configured desktop pop-up width to [MIN_WIDTH, MAX_WIDTH], falling back to
// DEFAULT_WIDTH for missing, non-numeric, non-positive or non-finite values.
function clampWidth(configured) {
    const n = Number(configured);
    if (!Number.isFinite(n) || n <= 0) {
        return DEFAULT_WIDTH;
    }
    return Math.max(MIN_WIDTH, Math.min(MAX_WIDTH, Math.round(n)));
}

// Logical card width before FusionMetrics.windowSize() rounding:
//   - portrait tablet: min(screenWidth - 32, 560)
//   - landscape tablet: min(scalePx(400), screenWidth - 32)
//   - desktop: min(scalePx(clampWidth(configuredWidth)), screenWidth - max(32, 2 * screenMargin))
function outerWidth(configuredWidth, tablet, portrait, screenWidth, scalePx, screenMargin) {
    const scale = typeof scalePx === "function" ? scalePx : (v => v);
    const sw = Number(screenWidth);
    const margin = Number(screenMargin);
    const inset = tablet ? SCREEN_INSET
        : Math.max(SCREEN_INSET, 2 * (Number.isFinite(margin) && margin > 0 ? margin : 0));
    const wanted = (tablet && portrait) ? PORTRAIT_MAX_WIDTH
        : scale(tablet ? TABLET_WIDTH : clampWidth(configuredWidth));
    if (!Number.isFinite(sw) || sw <= 0) {
        return wanted;
    }
    const maxForScreen = Math.max(0, sw - inset);
    return Math.min(wanted, maxForScreen);
}
