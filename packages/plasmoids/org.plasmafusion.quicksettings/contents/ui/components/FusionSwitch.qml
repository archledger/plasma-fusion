// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Templates as T

// 40 x 22 switch with an 18 px white knob (accent track when on); 48 x 28 with a 24 px knob in
// touch mode (ADAPTIVE 5.3).
T.Switch {
    id: control

    required property FusionPalette pal
    // Window-DPR hairline, matching FusionMetrics.
    readonly property real hairline: {
        const w = Window.window;
        const r = w && w.devicePixelRatio > 0 ? w.devicePixelRatio : Screen.devicePixelRatio;
        const d = r > 0 ? r : 1;
        return Math.max(1, Math.floor(d + 0.25)) / d;
    }

    readonly property real trackWidth: pal.touch ? 48 : 40
    readonly property real trackHeight: pal.touch ? 28 : 22
    implicitWidth: pal.touch ? 48 : 40
    implicitHeight: pal.touch ? 44 : 22
    focusPolicy: Qt.TabFocus
    hoverEnabled: true
    Accessible.name: text

    Keys.onReturnPressed: {
        control.toggle();
        control.toggled();
    }
    Keys.onEnterPressed: {
        control.toggle();
        control.toggled();
    }

    indicator: Rectangle {
        // Centred in a 44 px tall control in touch mode (the hit area).
        y: (control.height - height) / 2
        width: control.trackWidth
        height: control.trackHeight
        radius: height / 2
        border.width: control.checked ? 0 : control.hairline
        border.color: control.pal.borderSubtle
        gradient: Gradient {
            GradientStop {
                position: 0.0
                color: control.checked
                     ? (control.hovered ? control.pal.primaryHoverTop : control.pal.primaryTop)
                     : control.pal.overlay(control.hovered ? 0.26 : 0.2)
                Behavior on color {
                    enabled: control.pal.motion.animate
                    ColorAnimation { duration: control.pal.motion.hover }
                }
            }
            GradientStop {
                position: 1.0
                color: control.checked
                     ? (control.hovered ? control.pal.primaryHoverBottom : control.pal.primaryBottom)
                     : control.pal.overlay(control.hovered ? 0.26 : 0.2)
                Behavior on color {
                    enabled: control.pal.motion.animate
                    ColorAnimation { duration: control.pal.motion.hover }
                }
            }
        }

        FusionSpecularRim {
            objectName: "switch-rim"
            anchors.fill: parent
            radius: parent.radius
            inset: parent.border.width
            color: control.pal.rimColor(control.checked ? 0.26 : control.pal.controlRimAlpha * 0.65)
        }

        readonly property real baseThumb: height - 4

        FusionShadow {
            anchors.fill: thumb
            offset.y: 1.5
            blur: 4
            radius: thumb.radius
            color: control.pal.knobShadow
        }

        Rectangle {
            id: thumb
            objectName: "switch-thumb"
            x: control.checked ? parent.width - width - 2 : 2
            y: 2
            width: parent.baseThumb + (control.down ? 4 : 0)
            height: parent.baseThumb
            radius: height / 2
            color: "#ffffff"
            Behavior on width {
                enabled: control.pal.motion.animate
                NumberAnimation {
                    duration: control.pal.motion.pressScale
                    easing.type: control.pal.motion.bezierEasing
                    easing.bezierCurve: control.pal.motion.tactileCurve
                }
            }
            Behavior on x {
                enabled: control.pal.motion.animate
                NumberAnimation {
                    duration: control.pal.motion.toggle
                    easing.type: control.pal.motion.bezierEasing
                    easing.bezierCurve: control.pal.motion.standardCurve
                }
            }
        }

        FocusRing {
            baseRadius: parent.radius
            ringColor: control.pal.focus
            shown: control.visualFocus
        }
    }
    contentItem: Item {}
}
