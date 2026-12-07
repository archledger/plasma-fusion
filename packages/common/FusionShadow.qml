// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick

/*
    FusionShadow: the soft drop shadow of a rounded box, one small shader (shaders/fusionshadow.frag).
    It replaces QtQuick.Effects' RectangularShadow, which in Qt 6.11.2 keeps about 6 KiB of memory
    for every instance that is destroyed (STRESS-1, 2026-10-01: 300 rounds of 200 shadows grew a
    plain Qt window from 168 to 335 MiB; Rectangle, ShaderEffect and MultiEffect stay flat). Tiles
    in the launcher, the tablet home screen and the dock are created and destroyed all the time
    (opening the launcher, scrolling, rotating), so plasmashell grew with every use.

    Same use as RectangularShadow: fill the shadowed item, then set what differs:

      FusionShadow {
          anchors.fill: icon
          offset.y: 3
          blur: 6
          radius: 0.234 * icon.size
          color: pal.iconShadow
      }

    offset moves the shadow, blur is the falloff width outside the box (px), spread grows the box
    on every side (px; negative shrinks it), radius is the box's corner radius. Optional
    contact* properties add a tight second contact pass (same shader, only drawn when
    contactColor.a > 0) for dual-layer ambient + contact depth.
*/
Item {
    id: shadow

    property point offset: Qt.point(0, 0)
    property real blur: 10
    property real spread: 0
    property real radius: 0
    property color color: "black"

    // Optional tight contact shadow layer for dual-layer ambient + contact elevation.
    property point contactOffset: Qt.point(0, 0)
    property real contactBlur: 0
    property real contactSpread: 0
    property color contactColor: "transparent"

    component ShadowPass: ShaderEffect {
        required property point passOffset
        required property real passBlur
        required property real passSpread
        required property color passColor

        readonly property real grow: passSpread + passBlur
        x: passOffset.x - grow
        y: passOffset.y - grow
        width: Math.max(0, shadow.width + 2 * grow)
        height: Math.max(0, shadow.height + 2 * grow)
        visible: shadow.width > 0 && shadow.height > 0 && passColor.a > 0

        readonly property vector2d itemSize: Qt.vector2d(width, height)
        readonly property vector2d halfBox: Qt.vector2d(Math.max(0, shadow.width / 2 + passSpread),
                                                        Math.max(0, shadow.height / 2 + passSpread))
        readonly property real radius: Math.max(0, Math.min(shadow.radius + passSpread, halfBox.x, halfBox.y))
        readonly property real blur: Math.max(0, passBlur)
        readonly property color color: passColor
        fragmentShader: Qt.resolvedUrl("shaders/fusionshadow.frag.qsb")
    }

    ShadowPass {
        passOffset: shadow.offset
        passBlur: shadow.blur
        passSpread: shadow.spread
        passColor: shadow.color
    }

    ShadowPass {
        passOffset: shadow.contactOffset
        passBlur: shadow.contactBlur
        passSpread: shadow.contactSpread
        passColor: shadow.contactColor
    }
}
