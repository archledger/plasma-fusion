// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Templates as T

// An action tile of the pen menu (PEN.md 3.3): 96 px tall, radius 16, a 36 px icon well at 12/12,
// the label (14 px, 800) at 12/53 and the subtitle (12 px, 70 %) at 12/72. The primary tile is
// filled with the accent.
T.AbstractButton {
    id: tile

    required property FusionMetrics metrics
    required property FusionAccent tint
    required property color ink
    Motion {
        id: fallbackMotion
    }
    property Motion motion: fallbackMotion
    property string iconPath: ""
    property string subtitle: ""
    property bool primary: false

    readonly property color fg: primary ? tint.fillText : ink
    readonly property bool _defaultSapphire: Math.abs(tint.fill.r - 47 / 255) < 0.02
                                          && Math.abs(tint.fill.g - 111 / 255) < 0.02
                                          && Math.abs(tint.fill.b - 223 / 255) < 0.02
    readonly property color primaryTop: _defaultSapphire && tint.luminance(fg) >= 0.5
                                        ? "#3271df"
                                        : clampContrastBg(Qt.tint(tint.fill, Qt.rgba(1, 1, 1, 0.06)), fg, 4.55)
    readonly property color primaryBottom: _defaultSapphire && tint.luminance(fg) >= 0.5
                                           ? "#2864cc"
                                           : clampContrastBg(Qt.darker(tint.fill, 1.12), fg, 4.55)

    function clampContrastBg(bg: color, textColor: color, minRatio: real): color {
        if (tint.contrast(bg, textColor) >= minRatio) {
            return bg;
        }
        const target = tint.luminance(textColor) >= 0.5
                     ? Qt.rgba(11 / 255, 14 / 255, 24 / 255, 1)
                     : Qt.rgba(1, 1, 1, 1);
        let lo = 0.0;
        let hi = 1.0;
        for (let i = 0; i < 16; ++i) {
            const mid = (lo + hi) * 0.5;
            const cand = Qt.rgba(
                bg.r * (1.0 - mid) + target.r * mid,
                bg.g * (1.0 - mid) + target.g * mid,
                bg.b * (1.0 - mid) + target.b * mid,
                bg.a
            );
            if (tint.contrast(cand, textColor) >= minRatio) {
                hi = mid;
            } else {
                lo = mid;
            }
        }
        return Qt.rgba(
            bg.r * (1.0 - hi) + target.r * hi,
            bg.g * (1.0 - hi) + target.g * hi,
            bg.b * (1.0 - hi) + target.b * hi,
            bg.a
        );
    }

    implicitHeight: metrics.px(96)
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus

    Accessible.name: text
    Accessible.description: subtitle

    background: Rectangle {
        radius: tile.metrics.px(16)
        border.width: !tile.primary && !tile.tint.dark ? tile.metrics.hairline : 0
        border.color: Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.09)
        opacity: tile.primary && tile.down ? 0.88 : 1
        scale: tile.down ? 0.95 : 1
        Behavior on scale {
            enabled: tile.motion.animate
            NumberAnimation {
                duration: tile.motion.pressScale
                easing.type: tile.motion.bezierEasing
                easing.bezierCurve: tile.motion.tactileCurve
            }
        }
        gradient: Gradient {
            GradientStop {
                position: 0.0
                color: tile.primary ? tile.primaryTop
                     : (tile.tint.dark ? Qt.rgba(1, 1, 1, tile.down ? 0.17 : tile.hovered ? 0.14 : 0.10)
                                       : (tile.down ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.94)
                                                    : tile.hovered ? Qt.rgba(1, 1, 1, 0.98) : Qt.rgba(1, 1, 1, 0.92)))
            }
            GradientStop {
                position: 1.0
                color: tile.primary ? tile.primaryBottom
                     : (tile.tint.dark ? Qt.rgba(1, 1, 1, tile.down ? 0.13 : tile.hovered ? 0.10 : 0.07)
                                       : (tile.down ? Qt.rgba(224 / 255, 231 / 255, 245 / 255, 0.90)
                                                    : tile.hovered ? Qt.rgba(237 / 255, 241 / 255, 250 / 255, 0.94) : Qt.rgba(244 / 255, 246 / 255, 252 / 255, 0.88)))
            }
        }

        FusionSpecularRim {
            objectName: "penTileRim"
            anchors.fill: parent
            radius: parent.radius
            inset: parent.border.width
            color: tile.primary ? Qt.rgba(1, 1, 1, 0.24)
                 : (tile.tint.dark ? Qt.rgba(1, 1, 1, 0.15) : Qt.rgba(1, 1, 1, 0.95))
            visible: !tile.down
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -3
            radius: parent.radius + 3
            color: "transparent"
            border.width: 2
            border.color: tile.tint.focusRing
            visible: tile.visualFocus
        }
    }

    contentItem: Item {
        Rectangle {
            x: tile.metrics.px(12)
            y: tile.metrics.px(12)
            width: tile.metrics.px(36)
            height: width
            radius: tile.metrics.px(10)
            color: tile.primary ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(tile.ink.r, tile.ink.g, tile.ink.b, 0.10)

            LineIcon {
                anchors.centerIn: parent
                size: tile.metrics.px(20)
                path: tile.iconPath
                color: tile.fg
            }
        }
        Text {
            x: tile.metrics.px(12)
            y: tile.metrics.px(53)
            width: parent.width - 2 * tile.metrics.px(12)
            text: tile.text
            color: tile.fg
            font.pixelSize: tile.metrics.font(14)
            font.weight: Font.ExtraBold
            // A long label or translation shrinks a little before it is cut.
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Math.round(tile.metrics.font(12))
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }
        Text {
            x: tile.metrics.px(12)
            y: tile.metrics.px(72)
            width: parent.width - 2 * tile.metrics.px(12)
            text: tile.subtitle
            color: tile.fg
            opacity: 0.7
            font.pixelSize: tile.metrics.font(12)
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Math.round(tile.metrics.font(10.5))
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }
    }

    Keys.onReturnPressed: clicked()
    Keys.onEnterPressed: clicked()
}
