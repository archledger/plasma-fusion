// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Templates as T

// Rounded text button ("Clear all", "Disconnect", notification actions). Height, paddings and
// text follow the user's text size (`metrics`); callers pass board values.
T.AbstractButton {
    id: button

    required property FusionPalette pal
    required property FusionMetrics metrics
    property bool primary: false
    property bool destructive: false
    // The drawn shape keeps the text size's height while the target may be 44 px tall in touch
    // mode; the radius follows the shape, so an enlarged target does not turn a button into a pill
    // (IconButton keeps its circle the same way).
    readonly property real drawnHeight: metrics.px(26)
    // The caller's target height (the drawn shape keeps `drawnHeight`): callers pass their board
    // value here instead of overriding `implicitHeight`, so the touch floor below always applies.
    property real targetHeight: drawnHeight
    property real radius: drawnHeight / 2
    property real sidePadding: metrics.px(12)
    property real fontSize: 12
    property int fontWeight: Font.Bold
    property color fill: primary ? pal.primaryBottom : (destructive ? pal.dangerBottom : pal.buttonRestBottom)
    property color textColor: (primary || destructive) ? pal.accentText : pal.text
    property string iconPath: ""
    // The ring also when an owner moves a keyboard selection over the button without focusing it
    // (the clipboard sheet's row actions, chosen with the arrow keys on the list).
    property bool highlighted: false

    // In touch mode the target is at least 44 px (ADAPTIVE 5.3), the drawn shape keeps the text
    // size's height: IconButton and the sheet's other controls grow the same way.
    implicitHeight: Math.max(targetHeight, pal.touch ? 44 : 0)
    implicitWidth: label.implicitWidth + 2 * sidePadding + (iconPath.length > 0 ? metrics.px(20) : 0)
    focusPolicy: Qt.TabFocus
    hoverEnabled: true
    Accessible.name: text
    Accessible.role: Accessible.Button
    opacity: enabled ? 1 : 0.5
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
        readonly property bool isDefaultRest: !button.primary && !button.destructive && Qt.colorEqual(button.fill, button.pal.buttonRestBottom)
        readonly property bool isClearAllLight: !button.primary && !button.destructive && !button.pal.dark && Qt.colorEqual(button.fill, button.pal.clearAllFill)

        Rectangle {
            x: 0
            y: (button.height - button.drawnHeight) / 2 + 1
            width: parent.width
            height: button.drawnHeight
            radius: button.radius
            color: button.pal.contactShadow
            visible: !button.pal.dark && !button.down && button.fill.a > 0.01
        }

        Rectangle {
            id: pillSurface
            // The drawing, not the target: touch mode's 44 px box keeps a text-height pill inside.
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: button.drawnHeight
            radius: button.radius
            border.width: (button.primary || button.destructive || button.fill.a <= 0.01) ? 0 : button.metrics.hairline
            border.color: button.pal.borderSubtle
            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: {
                        if (button.primary) {
                            return button.down ? button.pal.primaryPress : (button.hovered ? button.pal.primaryHoverTop : button.pal.primaryTop);
                        }
                        if (button.destructive) {
                            return button.down ? button.pal.dangerPress : (button.hovered ? button.pal.dangerHoverTop : button.pal.dangerTop);
                        }
                        if (bgItem.isDefaultRest) {
                            return button.down ? button.pal.buttonPressFill : (button.hovered ? button.pal.buttonHoverTop : button.pal.buttonRestTop);
                        }
                        if (bgItem.isClearAllLight) {
                            return button.down ? "#e8edf7" : "#ffffff";
                        }
                        if (button.down) {
                            return Qt.rgba(button.fill.r, button.fill.g, button.fill.b, Math.min(1, button.fill.a + 0.08));
                        }
                        const hoverAlpha = button.hovered ? Math.min(1, button.fill.a + 0.05) : button.fill.a;
                        return Qt.tint(Qt.rgba(button.fill.r, button.fill.g, button.fill.b, hoverAlpha),
                                       Qt.rgba(1, 1, 1, button.pal.dark ? 0.04 : 0.14));
                    }
                    Behavior on color {
                        enabled: button.pal.motion.animate
                        ColorAnimation { duration: button.pal.motion.hover }
                    }
                }
                GradientStop {
                    position: 1.0
                    color: {
                        if (button.primary) {
                            return button.down ? button.pal.primaryPress : (button.hovered ? button.pal.primaryHoverBottom : button.pal.primaryBottom);
                        }
                        if (button.destructive) {
                            return button.down ? button.pal.dangerPress : (button.hovered ? button.pal.dangerHoverBottom : button.pal.dangerBottom);
                        }
                        if (bgItem.isDefaultRest) {
                            return button.down ? button.pal.buttonPressFill : (button.hovered ? button.pal.buttonHoverBottom : button.pal.buttonRestBottom);
                        }
                        if (bgItem.isClearAllLight) {
                            return button.down ? "#e8edf7" : (button.hovered ? "#edf1fa" : "#f4f6fc");
                        }
                        if (button.down) {
                            return Qt.rgba(button.fill.r, button.fill.g, button.fill.b, Math.min(1, button.fill.a + 0.08));
                        }
                        return button.hovered ? Qt.rgba(button.fill.r, button.fill.g, button.fill.b, Math.min(1, button.fill.a + 0.05)) : button.fill;
                    }
                    Behavior on color {
                        enabled: button.pal.motion.animate
                        ColorAnimation { duration: button.pal.motion.hover }
                    }
                }
            }
        }

        FusionSpecularRim {
            objectName: "button-rim"
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: button.drawnHeight
            radius: button.radius
            inset: pillSurface.border.width
            color: button.pal.rimColor((button.primary || button.destructive) ? 0.28 : button.pal.controlRimAlpha)
            opacity: (!button.down && button.fill.a > 0.01) ? 1 : 0
            Behavior on opacity {
                enabled: button.pal.motion.animate
                NumberAnimation { duration: button.pal.motion.pressScale }
            }
        }

        FusionSpecularRim {
            objectName: "button-press-inset"
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: button.drawnHeight
            radius: button.radius
            inset: pillSurface.border.width
            thickness: 1.5
            color: button.pal.innerPressShadow
            opacity: (button.down && button.fill.a > 0.01) ? 1 : 0
            Behavior on opacity {
                enabled: button.pal.motion.animate
                NumberAnimation { duration: button.pal.motion.pressScale }
            }
        }

        FocusRing {
            y: (button.height - button.drawnHeight) / 2
            width: parent.width
            height: button.drawnHeight
            baseRadius: button.radius
            ringColor: button.pal.focus
            shown: button.visualFocus || button.highlighted
        }
    }

    contentItem: Item {
        implicitWidth: row.implicitWidth
        implicitHeight: row.implicitHeight
        Row {
            id: row
            anchors.centerIn: parent
            spacing: button.metrics.px(6)
            LineIcon {
                anchors.verticalCenter: parent.verticalCenter
                visible: button.iconPath.length > 0
                size: button.metrics.px(14)
                path: button.iconPath
                color: button.textColor
            }
            FText {
                id: label
                pal: button.pal
                metrics: button.metrics
                anchors.verticalCenter: parent.verticalCenter
                text: button.text
                color: button.textColor
                px: button.fontSize
                font.weight: button.fontWeight
                width: Math.max(0, Math.min(implicitWidth, button.width - 2 * button.sidePadding
                                            - (button.iconPath.length > 0 ? button.metrics.px(20) : 0)))
            }
        }
    }
}
