/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtQuick.Templates as T
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PC3

// Footer session button: 38 px circle with an 18 px glyph (`size`: 44 in the tablet sheet); the
// power button is red.
T.AbstractButton {
    id: button

    property FusionColors pal
    property string glyph
    property bool danger: false
    property real size: 38
    // Window-DPR hairline, matching FusionMetrics.
    readonly property real hairline: {
        const w = Window.window;
        const r = w && w.devicePixelRatio > 0 ? w.devicePixelRatio : Screen.devicePixelRatio;
        const d = r > 0 ? r : 1;
        return Math.max(1, Math.floor(d + 0.25)) / d;
    }

    implicitWidth: size
    implicitHeight: size
    hoverEnabled: true
    focusPolicy: Qt.TabFocus

    Accessible.role: Accessible.Button
    Accessible.name: text

    Keys.onReturnPressed: clicked()
    Keys.onEnterPressed: clicked()

    PC3.ToolTip.text: text
    PC3.ToolTip.visible: hovered && text.length > 0
    PC3.ToolTip.delay: 600

    background: Rectangle {
        radius: button.size / 2
        antialiasing: true
        opacity: button.enabled ? 1 : 0.45
        border.width: !button.danger && !button.pal.dark ? button.hairline : 0
        border.color: button.pal.roundBorder
        scale: button.down ? 0.94 : 1
        Behavior on scale {
            enabled: button.pal !== null && button.pal.motion.animate
            NumberAnimation {
                duration: button.pal ? button.pal.motion.pressScale : Kirigami.Units.veryShortDuration
                easing.type: button.pal ? button.pal.motion.bezierEasing : Easing.OutCubic
                easing.bezierCurve: button.pal ? button.pal.motion.tactileCurve : [0.25, 0.9, 0.35, 1.0, 1, 1]
            }
        }
        gradient: Gradient {
            GradientStop {
                position: 0.0
                color: button.danger ? (button.hovered || button.down ? button.pal.dangerHoverTop : button.pal.dangerTop)
                                     : (button.hovered || button.down ? button.pal.roundHoverTop : button.pal.roundTop)
            }
            GradientStop {
                position: 1.0
                color: button.danger ? (button.hovered || button.down ? button.pal.dangerHoverBottom : button.pal.dangerBottom)
                                     : (button.hovered || button.down ? button.pal.roundHoverBottom : button.pal.roundBottom)
            }
        }

        FusionSpecularRim {
            objectName: "roundButtonRim"
            anchors.fill: parent
            radius: parent.radius
            inset: parent.border.width
            color: button.danger ? Qt.rgba(1, 1, 1, 0.24) : (button.pal ? button.pal.chipRim : "transparent")
            visible: !button.down
        }

        FocusRing {
            visible: button.visualFocus
            baseRadius: button.size / 2
            ringColor: button.pal.focusRing
        }
    }

    contentItem: Item {
        opacity: button.enabled ? 1 : 0.45

        Glyph {
            anchors.centerIn: parent
            name: button.glyph
            size: 18
            color: button.danger ? "#ffffff" : button.pal.tileText
        }
    }
}
