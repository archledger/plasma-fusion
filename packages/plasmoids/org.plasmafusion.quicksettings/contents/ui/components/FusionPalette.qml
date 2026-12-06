// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick

// Colours of the Quick Settings and Popups boards, dark and light. The accent
// colours come from the colour scheme so a user accent colour still applies.
QtObject {
    id: pal

    // Set from the colour scheme: true when the background is dark.
    property bool dark: true
    // Accent fill (Selection background, #2F6FDF in both Fusion schemes).
    property color accent: "#2f6fdf"
    // Lighter accent used for slider fills (DecorationHover, #5B9DFF).
    property color accentSoft: "#5b9dff"
    // Focus ring (DecorationFocus).
    property color focus: dark ? "#8ab8ff" : "#2f6fdf"
    property color link: dark ? "#8ab8ff" : "#2359c4"
    property string fontFamily: ""
    // Touch sizes (ADAPTIVE 5.3, TABLET 4.6): `touch` in tablet posture or after a touch
    // (FusionMetrics.touch), `tablet` in tablet posture only (the sheet's own layout).
    property bool touch: false
    property bool tablet: false
    // Glass fidelity setting synced from Plasmoid.configuration.glass ("full", "reduced", "solid").
    property string glass: "full"
    // Animation durations (EFFECTS.md 6.2): the system's animation speed and reduced motion.
    readonly property Motion motion: Motion {}

    // Base of all translucent overlays: white on dark, #141827 on light.
    readonly property color overlayBase: dark ? "#ffffff" : "#141827"
    function overlay(alpha) {
        return Qt.rgba(overlayBase.r, overlayBase.g, overlayBase.b, alpha);
    }
    function alpha(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a);
    }
    function rimColor(a: real): color {
        return Qt.rgba(1, 1, 1, a);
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
        // Blend toward deep obsidian slate rather than pure black to preserve hue clarity.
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
    readonly property color controlText: dark ? "#dfe3ee" : "#2a3044"
    readonly property color secondary: dark ? "#a3abc2" : "#454d63"
    readonly property color mutedText: secondary
    readonly property color tertiary: dark ? "#8f98b3" : "#454d63"
    readonly property color body: dark ? "#cdd3e4" : "#3a4157"
    readonly property color accentText: "#ffffff"
    readonly property color accentTextSecondary: dark ? Qt.rgba(1, 1, 1, 0.85) : Qt.rgba(1, 1, 1, 0.92)

    readonly property real surfaceRimAlpha: dark ? 0.14 : 0.88
    readonly property real controlRimAlpha: dark ? 0.12 : 0.85
    readonly property color borderSubtle: dark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(16 / 255, 22 / 255, 42 / 255, 0.10)
    readonly property color contactShadow: dark ? Qt.rgba(4 / 255, 6 / 255, 16 / 255, 0.34) : Qt.rgba(20 / 255, 26 / 255, 46 / 255, 0.08)
    readonly property color innerPressShadow: dark ? Qt.rgba(0, 0, 0, 0.32) : Qt.rgba(16 / 255, 22 / 255, 42 / 255, 0.12)

    readonly property color primaryTop: _defaultSapphire ? "#3271df" : clampContrastBg(Qt.tint(accent, Qt.rgba(1, 1, 1, 0.06)), accentText, 4.55)
    readonly property color primaryBottom: _defaultSapphire ? "#2864cc" : clampContrastBg(Qt.darker(accent, 1.12), accentText, 4.55)
    readonly property color primaryHoverTop: _defaultSapphire ? "#2c6ad4" : clampContrastBg(Qt.darker(accent, 1.05), accentText, 4.55)
    readonly property color primaryHoverBottom: _defaultSapphire ? "#245abf" : clampContrastBg(Qt.darker(accent, 1.18), accentText, 4.55)
    readonly property color primaryPress: _defaultSapphire ? "#2253b2" : clampContrastBg(Qt.darker(accent, 1.24), accentText, 4.55)

    readonly property color dangerTop: "#d3424a"
    readonly property color dangerBottom: "#ba3038"
    readonly property color dangerHoverTop: "#c73840"
    readonly property color dangerHoverBottom: "#ad2931"
    readonly property color dangerPress: "#9c222a"

    readonly property color tileRestTop: dark ? Qt.rgba(1, 1, 1, 0.09) : "#ffffff"
    readonly property color tileRestBottom: dark ? Qt.rgba(1, 1, 1, 0.06) : "#f4f6fc"
    readonly property color tileHoverTop: dark ? Qt.rgba(1, 1, 1, 0.13) : "#ffffff"
    readonly property color tileHoverBottom: dark ? Qt.rgba(1, 1, 1, 0.09) : "#edf1fa"
    readonly property color tilePressFill: dark ? Qt.rgba(1, 1, 1, 0.15) : "#e8edf7"

    readonly property color buttonRestTop: dark ? Qt.rgba(1, 1, 1, 0.10) : "#ffffff"
    readonly property color buttonRestBottom: dark ? Qt.rgba(1, 1, 1, 0.07) : "#f1f4f9"
    readonly property color buttonHoverTop: dark ? Qt.rgba(1, 1, 1, 0.15) : "#ffffff"
    readonly property color buttonHoverBottom: dark ? Qt.rgba(1, 1, 1, 0.11) : "#e9eef8"
    readonly property color buttonPressFill: dark ? Qt.rgba(1, 1, 1, 0.17) : "#e4e9f5"

    readonly property color activePillTop: dark ? "#2e3658" : "#ffffff"
    readonly property color activePillBottom: dark ? "#252c48" : "#eef2fa"
    readonly property color cardSurfaceTop: dark ? Qt.rgba(1, 1, 1, 0.07) : "#ffffff"
    readonly property color cardSurfaceBottom: dark ? Qt.rgba(1, 1, 1, 0.05) : "#f4f6fc"

    readonly property color playFill: dark ? "#e8ebf4" : "#141827"
    readonly property color playGlyph: dark ? "#1b2031" : "#ffffff"

    readonly property color knob: "#ffffff"
    readonly property color knobShadow: dark ? Qt.rgba(0, 0, 0, 0.35) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.14)

    readonly property color dimIcon: dark ? Qt.rgba(232 / 255, 235 / 255, 244 / 255, 0.28) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.22)
    readonly property color danger: dark ? "#ff8a8f" : "#b3262e"
    readonly property color warning: dark ? "#f2c38a" : "#8f4f12"
    readonly property color charging: dark ? "#f7c948" : "#b7791f"
    readonly property color unreadDot: "#f2a65a"

    // Status pill while its pop-up is open (same in both boards).
    readonly property color pillOpen: Qt.rgba(91 / 255, 157 / 255, 1, 0.35)
    readonly property color pillOpenEdge: Qt.rgba(138 / 255, 184 / 255, 1, 0.5)

    // Wi-Fi panel: the connected network card.
    readonly property color activeCard: Qt.rgba(91 / 255, 157 / 255, 1, 0.16)
    readonly property color activeCardText: dark ? "#cfe0ff" : "#1d4fb0"
    readonly property color activeCardTitle: dark ? "#ffffff" : "#141827"
    readonly property color activeCardStats: dark ? "#b8cdf0" : "#1d4fb0"

    // "Clear all" pill of the notification list.
    readonly property color clearAllFill: dark ? Qt.rgba(14 / 255, 18 / 255, 34 / 255, 0.7) : "#f4f6fc"
}
