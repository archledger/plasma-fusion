// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// The Login board's palette and type (design/boards/Login.dc.html), shared by the theme's files.
// QML colours are #AARRGGBB (Qt's order - the board's CSS rgba() values map to it).
.pragma library

var ink = "#e8ebf4"
var inkSoft = "#cdd3e4"
var inkMuted = "#8f98b3"
var link = "#8ab8ff"
var linkHover = "#b9d4ff"
var accent = "#5b9dff"
var accentDeep = "#2f6fdf"
var accentRing = "#335b9dff"   // rgba(91,157,255,0.2)
var warnInk = "#f2c38a"
var danger = "#d9434b"
var fill = "#14ffffff"         // rgba(255,255,255,0.08)
var fillField = "#1affffff"    // rgba(255,255,255,0.1)
var stroke = "#1fffffff"       // rgba(255,255,255,0.12)
var avatarFill = "#7b5cd6"
var avatarRing = "#24ffffff"   // rgba(255,255,255,0.14)
var dashed = "#59ffffff"       // rgba(255,255,255,0.35)

var clockFont = "Space Grotesk"
var bodyFont = "Manrope"

// Effective device pixel ratio: prefer the window's own ratio over Screen.devicePixelRatio
// (Wayland fractional scales report whole-number buffer scale on Screen), falling back to 1.
function effectiveDpr(windowDpr, screenDpr) {
    var r = windowDpr > 0 ? windowDpr : screenDpr;
    return r > 0 ? r : 1;
}

// Design 1 px hairline snapped to device pixels: 1 dpx up to 1.5x, 2 dpx from 1.75x
// (matches FusionMetrics.hairline).
function hairline(dpr) {
    var r = dpr > 0 ? dpr : 1;
    return Math.max(1, Math.floor(r + 0.25)) / r;
}
