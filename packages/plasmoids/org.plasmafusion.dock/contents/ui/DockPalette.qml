/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick

// Colours of the dock content, taken from the Main and MainLight boards
// (<nav aria-label="Dock">) and the Launcher/Overview boards for the pressed state.
QtObject {
    property bool dark: true
    // The user's accent (decision 3), bound by the dock to its FusionAccent; the board's blues
    // until then.
    property color accent: "#5b9dff"
    property color accentRing: dark ? "#8ab8ff" : "#2f6fdf"
    property color accentFill: "#2f6fdf"
    property color accentText: "#ffffff"

    readonly property color ink: dark ? "#e8ebf4" : "#141827"
    readonly property color buttonFill: dark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(1, 1, 1, 0.90)
    readonly property color buttonHover: dark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(237 / 255, 241 / 255, 250 / 255, 0.96)
    readonly property color buttonPressed: dark ? Qt.rgba(1, 1, 1, 0.05) : Qt.rgba(224 / 255, 231 / 255, 245 / 255, 0.92)
    readonly property color buttonGradientTop: dark ? Qt.rgba(1, 1, 1, 0.11) : Qt.rgba(1, 1, 1, 0.94)
    readonly property color buttonGradientBottom: dark ? Qt.rgba(1, 1, 1, 0.06) : Qt.rgba(244 / 255, 246 / 255, 252 / 255, 0.88)
    readonly property color buttonHoverTop: dark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.98)
    readonly property color buttonHoverBottom: dark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(237 / 255, 241 / 255, 250 / 255, 0.94)
    readonly property color buttonPressedTop: dark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.92)
    readonly property color buttonPressedBottom: dark ? Qt.rgba(1, 1, 1, 0.04) : Qt.rgba(224 / 255, 231 / 255, 245 / 255, 0.88)
    readonly property color buttonRim: dark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.96)
    readonly property color buttonBorder: dark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.09)
    // aria-pressed="true" (launcher open, Overview active)
    readonly property color activeFill: Qt.rgba(accent.r, accent.g, accent.b, 0.3)
    // The Launcher and LauncherLight boards (Start pressed, the only pressed state the dock
    // shows) use the same ring in both variants; OverviewLight's would be rgba(47,111,223,.5).
    readonly property color activeRing: Qt.rgba(accentRing.r, accentRing.g, accentRing.b, 0.5)
    readonly property color activeInk: dark ? "#ffffff" : "#1d4fb0"
    readonly property color separator: dark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.16)
    readonly property color runningDot: dark ? Qt.rgba(1, 1, 1, 0.6) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.6)
    readonly property color activePill: accentRing
    readonly property color attention: "#f2a65a"
    // drop-shadow colour. MultiEffect blends shadowColor as a premultiplied colour, so the
    // tinted light-mode colour is premultiplied here (rgb * alpha).
    readonly property color iconShadow: dark ? Qt.rgba(0, 0, 0, 0.35)
                                             : Qt.rgba(0.14 * 20 / 255, 0.14 * 24 / 255, 0.14 * 39 / 255, 0.14)
    readonly property color iconContactShadow: dark ? Qt.rgba(0, 0, 0, 0.24)
                                                    : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.10)
    // Name pill above the hovered item: dark in both variants.
    readonly property color tipFill: Qt.rgba(12 / 255, 15 / 255, 28 / 255, 0.94)
    readonly property color tipBorder: dark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.12)
    readonly property color tipRim: Qt.rgba(1, 1, 1, 0.22)
    readonly property color tipText: dark ? "#e8ebf4" : "#ffffff"
    // Downloads stack
    readonly property color cardBack: "#f2a65a"
    readonly property color cardMiddle: "#5b9dff"
    readonly property color cardFront: dark ? "#e8ebf4" : "#ffffff"
    readonly property color cardArrow: dark ? "#1b2031" : "#2f6fdf"
    // Keyboard focus ring (Controls board: 2 px accent ring with a 2 px gap)
    readonly property color focusRing: accentRing
    // The disc behind a progress ring.
    readonly property color progressDisc: dark ? Qt.rgba(12 / 255, 15 / 255, 28 / 255, 0.85) : Qt.rgba(1, 1, 1, 0.92)
    // The home indicator over full-screen apps (TABLET 4.4).
    readonly property color homeIndicator: dark ? Qt.rgba(1, 1, 1, 0.55) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.40)
}
