/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick

// Colours of the Launcher boards (dark: Launcher.dc.html, light: LauncherLight.dc.html).
// The surface itself comes from the Plasma style; these are the tints drawn on top of it.
QtObject {
    id: pal

    property bool dark: true
    property color accent: "#2f6fdf"
    readonly property Motion motion: Motion {}

    // Overlay ink: white on the dark card, the light scheme's text colour (20,24,39) on the light card.
    readonly property color ink: dark ? "#ffffff" : "#141827"

    function tint(alpha: real): color {
        return Qt.rgba(ink.r, ink.g, ink.b, alpha);
    }

    function _lin(channel: real): real {
        return channel <= 0.03928 ? channel / 12.92 : Math.pow((channel + 0.055) / 1.055, 2.4);
    }
    function relativeLuminance(c: color): real {
        return 0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b);
    }
    function contrastRatio(a: color, b: color): real {
        const la = relativeLuminance(a);
        const lb = relativeLuminance(b);
        return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
    }
    function clampContrastBg(bg: color, fg: color, minRatio: real): color {
        if (contrastRatio(bg, fg) >= minRatio) {
            return bg;
        }
        let lo = 0.0;
        let hi = 1.0;
        for (let i = 0; i < 16; ++i) {
            const mid = (lo + hi) * 0.5;
            const cand = Qt.rgba(
                bg.r * (1.0 - mid) + (11 / 255) * mid,
                bg.g * (1.0 - mid) + (14 / 255) * mid,
                bg.b * (1.0 - mid) + (24 / 255) * mid,
                bg.a
            );
            if (contrastRatio(cand, fg) >= minRatio) {
                hi = mid;
            } else {
                lo = mid;
            }
        }
        return Qt.rgba(
            bg.r * (1.0 - hi) + (11 / 255) * hi,
            bg.g * (1.0 - hi) + (14 / 255) * hi,
            bg.b * (1.0 - hi) + (24 / 255) * hi,
            bg.a
        );
    }
    readonly property bool _defaultSapphire: Math.abs(accent.r - 47 / 255) < 0.02
                                          && Math.abs(accent.g - 111 / 255) < 0.02
                                          && Math.abs(accent.b - 223 / 255) < 0.02

    readonly property color text: dark ? "#e8ebf4" : "#141827"
    readonly property color textSecondary: dark ? "#cdd3e4" : "#3a4157"
    readonly property color tileText: dark ? "#dfe3ee" : "#2a3044"
    readonly property color muted: dark ? "#a3abc2" : "#454d63"
    readonly property color placeholder: dark ? "#8f98b3" : "#454d63"

    readonly property color fieldBorder: "#5b9dff"
    readonly property color fieldBorderIdle: dark ? tint(0.14) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.14)
    readonly property color focusRing: dark ? "#8ab8ff" : "#2f6fdf"
    readonly property color danger: "#d9434b"
    readonly property color dangerHover: "#e2555d"
    readonly property color avatar: "#7b5cd6"

    readonly property color accentFill: _defaultSapphire ? "#2f6fdf" : clampContrastBg(accent, "#ffffff", 4.55)
    readonly property color accentTop: _defaultSapphire ? "#3271df" : clampContrastBg(Qt.tint(accent, Qt.rgba(1, 1, 1, 0.06)), "#ffffff", 4.55)
    readonly property color accentBottom: _defaultSapphire ? "#2864cc" : clampContrastBg(Qt.darker(accent, 1.12), "#ffffff", 4.55)
    readonly property color dangerTop: "#d3424a"
    readonly property color dangerBottom: "#ba3038"
    readonly property color dangerHoverTop: "#c73840"
    readonly property color dangerHoverBottom: "#ad2931"

    readonly property color field: dark ? tint(0.07) : Qt.rgba(1, 1, 1, 0.82)
    readonly property color badge: dark ? tint(0.08) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.07)
    readonly property color chip: tint(0.06)
    readonly property color chipHover: tint(0.10)
    readonly property color chipTop: dark ? Qt.rgba(1, 1, 1, 0.10) : "#ffffff"
    readonly property color chipBottom: dark ? Qt.rgba(1, 1, 1, 0.06) : "#f4f6fc"
    readonly property color chipHoverTop: dark ? Qt.rgba(1, 1, 1, 0.14) : "#ffffff"
    readonly property color chipHoverBottom: dark ? Qt.rgba(1, 1, 1, 0.09) : "#edf1fa"
    readonly property color chipRim: dark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.95)
    readonly property color chipBorder: dark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.10)

    readonly property color pill: tint(0.06)
    readonly property color pillHover: tint(0.10)
    readonly property color pillTop: dark ? Qt.rgba(1, 1, 1, 0.09) : "#ffffff"
    readonly property color pillBottom: dark ? Qt.rgba(1, 1, 1, 0.05) : "#f4f6fc"
    readonly property color pillHoverTop: dark ? Qt.rgba(1, 1, 1, 0.14) : "#ffffff"
    readonly property color pillHoverBottom: dark ? Qt.rgba(1, 1, 1, 0.09) : "#edf1fa"

    readonly property color tileHover: tint(0.09)
    readonly property color tileHoverTop: dark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(1, 1, 1, 0.94)
    readonly property color tileHoverBottom: dark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(244 / 255, 246 / 255, 252 / 255, 0.88)
    readonly property color tileHoverBorder: dark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.09)
    readonly property color rowHover: tint(0.06)
    readonly property color round: tint(0.07)
    readonly property color roundHover: tint(0.12)
    readonly property color roundTop: dark ? Qt.rgba(1, 1, 1, 0.10) : "#ffffff"
    readonly property color roundBottom: dark ? Qt.rgba(1, 1, 1, 0.06) : "#f4f6fc"
    readonly property color roundHoverTop: dark ? Qt.rgba(1, 1, 1, 0.15) : "#ffffff"
    readonly property color roundHoverBottom: dark ? Qt.rgba(1, 1, 1, 0.10) : "#edf1fa"
    readonly property color roundBorder: dark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.09)

    readonly property color footer: dark ? Qt.rgba(0, 0, 0, 0.18) : tint(0.04)
    readonly property color footerEdge: tint(0.07)
    readonly property color iconShadow: dark ? Qt.rgba(0, 0, 0, 0.30) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.16)
    readonly property color iconContactShadow: dark ? Qt.rgba(0, 0, 0, 0.22) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.10)
}
