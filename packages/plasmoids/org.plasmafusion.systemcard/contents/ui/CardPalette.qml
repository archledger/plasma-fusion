/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import org.kde.kirigami as Kirigami

// Colours of the desktop cards (Main.dc.html / MainLight.dc.html, "Plasma desktop
// widgets"); the fonts come from FusionMetrics. The card itself is the Plasma style's widget background (StandardBackground, the
// "blurred" frame over the wallpaper blur); this item only picks the dark or light text set for
// it. Shared by the three card widgets: the same file is in each package (the build checks that
// the copies are identical).
Item {
    visible: false

    // The card follows the Window colour set of the colour scheme (BasicAppletContainer).
    readonly property bool dark: Kirigami.ColorUtils.brightnessForColor(Kirigami.Theme.backgroundColor) === Kirigami.ColorUtils.Dark
    property string glass: "full"
    readonly property string _glass: glass === "solid" || glass === "reduced" ? glass : "full"
    readonly property real tintScale: _glass === "solid" ? 1.6 : _glass === "reduced" ? 1.25 : 1.0
    readonly property real rimScale: _glass === "solid" ? 0.64 : _glass === "reduced" ? 0.82 : 1.0
    readonly property real surfaceRimAlpha: dark
        ? (_glass === "solid" ? 0.14 : _glass === "reduced" ? 0.18 : 0.22)
        : (_glass === "solid" ? 0.75 : _glass === "reduced" ? 0.84 : 0.92)
    readonly property Motion motion: Motion {}

    readonly property color text: dark ? "#e8ebf4" : "#141827"
    readonly property color label: dark ? "#a3abc2" : "#454d63"
    readonly property color body: dark ? "#cdd3e4" : "#3a4157"
    readonly property color day: dark ? "#dfe3ee" : "#2a3044"
    readonly property color tertiary: dark ? "#8f98b3" : "#454d63"
    readonly property color mutedText: label
    readonly property color weatherIcon: dark ? "#f2c38a" : "#c77a1e"
    readonly property color accent: Kirigami.Theme.highlightColor
    readonly property color accentText: "#ffffff"
    readonly property color focusRing: Kirigami.Theme.focusColor
    readonly property color cpu: "#3cc4b0"
    readonly property color memory: "#5b9dff"
    readonly property color borderSubtle: dark
        ? Qt.rgba(1, 1, 1, Math.min(1, 0.08 * tintScale))
        : Qt.rgba(16 / 255, 22 / 255, 42 / 255, Math.min(1, 0.10 * tintScale))
    readonly property color innerPressShadow: dark ? Qt.rgba(0, 0, 0, 0.30) : Qt.rgba(16 / 255, 22 / 255, 42 / 255, 0.12)
    readonly property color meterTrack: dark
        ? Qt.rgba(1, 1, 1, Math.min(1, 0.10 * tintScale))
        : Qt.rgba(20 / 255, 24 / 255, 39 / 255, Math.min(1, 0.10 * tintScale))
    readonly property color barRim: Qt.rgba(1, 1, 1, Math.min(1, 0.24 * rimScale))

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
    readonly property color accentTop: _defaultSapphire ? "#3271df" : clampContrastBg(Qt.tint(accent, Qt.rgba(1, 1, 1, 0.06)), accentText, 4.55)
    readonly property color accentBottom: _defaultSapphire ? "#2864cc" : clampContrastBg(Qt.darker(accent, 1.12), accentText, 4.55)
    readonly property color accentHoverTop: _defaultSapphire ? "#2c6ad4" : clampContrastBg(Qt.darker(accent, 1.05), accentText, 4.55)
    readonly property color accentHoverBottom: _defaultSapphire ? "#245abf" : clampContrastBg(Qt.darker(accent, 1.18), accentText, 4.55)
    readonly property color accentPress: _defaultSapphire ? "#2253b2" : clampContrastBg(Qt.darker(accent, 1.24), accentText, 4.55)

    // Hover, track and focus tints inside a card: white on dark, slate on light, scaled by glass tier.
    function tint(alpha: real): color {
        const a = Math.min(1, alpha * tintScale);
        return dark ? Qt.rgba(1, 1, 1, a) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, a);
    }
    function rimColor(alpha: real): color {
        return Qt.rgba(1, 1, 1, Math.min(1, alpha * rimScale));
    }
}
