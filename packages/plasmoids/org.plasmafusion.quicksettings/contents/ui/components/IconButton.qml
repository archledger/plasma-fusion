// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Templates as T
import org.kde.plasma.core as PlasmaCore

// Round button with a line icon (header buttons, chevrons, media controls). In touch mode the
// target is at least 44 x 44 (ADAPTIVE 5.3); the drawn circle keeps `size`.
T.AbstractButton {
    id: button

    required property FusionPalette pal
    // Window-DPR hairline, matching FusionMetrics.
    readonly property real hairline: {
        const w = Window.window;
        const r = w && w.devicePixelRatio > 0 ? w.devicePixelRatio : Screen.devicePixelRatio;
        const d = r > 0 ? r : 1;
        return Math.max(1, Math.floor(d + 0.25)) / d;
    }
    property string iconPath: ""
    property string iconFillPath: ""
    property real iconSize: 17
    property real size: 34
    property color fill: pal.buttonRestBottom
    property color hoverFill: pal.buttonHoverBottom
    property color pressFill: pal.buttonPressFill
    property color iconColor: pal.controlText
    property string toolTip: text
    // A toggle drawn with the accent fill while on (the tablet row).
    property bool toggleOn: false
    // Smallest target (44 in touch mode).
    property real hitSize: pal.touch ? 44 : 0

    implicitWidth: Math.max(size, hitSize)
    implicitHeight: Math.max(size, hitSize)
    focusPolicy: Qt.TabFocus
    hoverEnabled: true
    Accessible.name: text
    Accessible.role: Accessible.Button
    opacity: enabled ? 1 : 0.45
    scale: button.down ? 0.97 : 1
    Behavior on scale {
        enabled: button.pal.motion.animate
        NumberAnimation {
            duration: button.pal.motion.pressScale
            easing.type: button.pal.motion.bezierEasing
            easing.bezierCurve: button.pal.motion.tactileCurve
        }
    }

    Keys.onReturnPressed: button.clicked()
    Keys.onEnterPressed: button.clicked()

    background: Item {
        id: bgItem
        readonly property real circleWidth: Math.min(button.width, button.size)
        readonly property real circleHeight: Math.min(button.height, button.size)
        readonly property real circleX: (button.width - circleWidth) / 2
        readonly property real circleY: (button.height - circleHeight) / 2
        readonly property bool isDefaultRest: Qt.colorEqual(button.fill, button.pal.buttonRestBottom)
        readonly property bool hasSurface: button.toggleOn || (button.down ? button.pressFill.a : (button.hovered ? button.hoverFill.a : button.fill.a)) > 0.01

        Rectangle {
            x: bgItem.circleX
            y: bgItem.circleY + 1
            width: bgItem.circleWidth
            height: bgItem.circleHeight
            radius: height / 2
            color: button.pal.contactShadow
            visible: !button.pal.dark && !button.down && !button.toggleOn && bgItem.hasSurface
        }

        Rectangle {
            id: circleSurface
            x: bgItem.circleX
            y: bgItem.circleY
            width: bgItem.circleWidth
            height: bgItem.circleHeight
            radius: height / 2
            border.width: (!button.toggleOn && bgItem.hasSurface) ? button.hairline : 0
            border.color: button.pal.borderSubtle
            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: {
                        if (button.toggleOn) {
                            return button.down ? button.pal.primaryPress : (button.hovered ? button.pal.primaryHoverTop : button.pal.primaryTop);
                        }
                        if (button.down) {
                            return button.pressFill;
                        }
                        if (button.hovered) {
                            return bgItem.isDefaultRest ? button.pal.buttonHoverTop : button.hoverFill;
                        }
                        return bgItem.isDefaultRest ? button.pal.buttonRestTop : button.fill;
                    }
                    Behavior on color {
                        enabled: button.pal.motion.animate
                        ColorAnimation { duration: button.pal.motion.hover }
                    }
                }
                GradientStop {
                    position: 1.0
                    color: {
                        if (button.toggleOn) {
                            return button.down ? button.pal.primaryPress : (button.hovered ? button.pal.primaryHoverBottom : button.pal.primaryBottom);
                        }
                        return button.down ? button.pressFill : (button.hovered ? button.hoverFill : button.fill);
                    }
                    Behavior on color {
                        enabled: button.pal.motion.animate
                        ColorAnimation { duration: button.pal.motion.hover }
                    }
                }
            }
        }

        FusionSpecularRim {
            objectName: "icon-button-rim"
            x: bgItem.circleX
            y: bgItem.circleY
            width: bgItem.circleWidth
            height: bgItem.circleHeight
            radius: height / 2
            inset: circleSurface.border.width
            color: button.pal.rimColor(button.toggleOn ? 0.28 : button.pal.controlRimAlpha)
            opacity: (!button.down && bgItem.hasSurface) ? 1 : 0
            Behavior on opacity {
                enabled: button.pal.motion.animate
                NumberAnimation { duration: button.pal.motion.pressScale }
            }
        }

        FocusRing {
            x: bgItem.circleX
            y: bgItem.circleY
            width: bgItem.circleWidth
            height: bgItem.circleHeight
            baseRadius: height / 2
            ringColor: button.pal.focus
            shown: button.visualFocus
        }
    }

    contentItem: Item {
        LineIcon {
            anchors.centerIn: parent
            size: button.iconSize
            path: button.iconPath
            fillPath: button.iconFillPath
            fillStroked: true
            color: button.toggleOn ? button.pal.accentText : button.iconColor
        }
    }

    // Touch: the label on a long press (there is no hover).
    onPressAndHold: buttonToolTip.showToolTip()

    PlasmaCore.ToolTipArea {
        id: buttonToolTip
        anchors.fill: parent
        mainText: button.toolTip
        active: button.toolTip.length > 0
        location: PlasmaCore.Types.Floating
    }
}
