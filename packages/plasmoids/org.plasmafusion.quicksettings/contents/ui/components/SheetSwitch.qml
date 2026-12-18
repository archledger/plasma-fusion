// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Templates as T

// "Notifications | Controls": the switch between the tablet posture's two sheets (TABLET2 S1;
// research E-phone 4.2: move between the two without closing). Shown on top of the Notification
// Centre and of the controls sheet while the notifications have their own sheet; `current` is the
// sheet it sits on, a tap on the other one emits its request.
Rectangle {
    id: sheetSwitch

    required property FusionPalette pal
    required property var metrics
    // 0 = Notifications, 1 = Controls
    property int current: 0
    property color edge: pal.dark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.10)
    property bool anyDown: false

    signal notificationsRequested()
    signal controlsRequested()

    width: 2 * 132 + 8
    height: 44
    radius: 22
    color: pal.dark ? Qt.rgba(12 / 255, 15 / 255, 28 / 255, 0.72) : Qt.rgba(1, 1, 1, 0.84)
    border.width: metrics.hairline
    border.color: edge
    scale: anyDown ? 0.97 : 1
    Behavior on scale {
        enabled: sheetSwitch.pal.motion.animate
        NumberAnimation {
            duration: sheetSwitch.pal.motion.pressScale
            easing.type: sheetSwitch.pal.motion.bezierEasing
            easing.bezierCurve: sheetSwitch.pal.motion.tactileCurve
        }
    }

    FusionSpecularRim {
        objectName: "sheet-switch-rim"
        anchors.fill: parent
        radius: parent.radius
        inset: parent.border.color.a > 0 ? parent.border.width : 0
        color: sheetSwitch.pal.rimColor(sheetSwitch.pal.surfaceRimAlpha)
        opacity: sheetSwitch.anyDown ? 0 : 1
        Behavior on opacity {
            enabled: sheetSwitch.pal.motion.animate
            NumberAnimation { duration: sheetSwitch.pal.motion.pressScale }
        }
    }

    Rectangle {
        x: 4 + sheetSwitch.current * 132
        y: 4
        width: 132
        height: 36
        radius: 18
        border.width: sheetSwitch.pal.dark ? 0 : sheetSwitch.metrics.hairline
        border.color: sheetSwitch.pal.borderSubtle
        gradient: Gradient {
            GradientStop { position: 0.0; color: sheetSwitch.pal.activePillTop }
            GradientStop { position: 1.0; color: sheetSwitch.pal.activePillBottom }
        }
        Behavior on x {
            enabled: sheetSwitch.pal.motion.animate
            NumberAnimation {
                duration: sheetSwitch.pal.motion.toggle
                easing.type: sheetSwitch.pal.motion.bezierEasing
                easing.bezierCurve: sheetSwitch.pal.motion.standardCurve
            }
        }
        FusionSpecularRim {
            objectName: "sheet-switch-pill-rim"
            anchors.fill: parent
            radius: 18
            inset: parent.border.width
            color: sheetSwitch.pal.rimColor(sheetSwitch.pal.controlRimAlpha)
        }
    }
    Row {
        x: 4
        y: 4
        Repeater {
            id: segmentsRepeater
            model: [i18nc("@action:button tablet sheet switch", "Notifications"),
                    i18nc("@action:button tablet sheet switch", "Controls")]
            delegate: T.AbstractButton {
                id: segmentButton
                required property int index
                required property string modelData
                width: 132
                height: 36
                hoverEnabled: true
                focusPolicy: Qt.TabFocus
                text: modelData
                Accessible.role: Accessible.PageTab
                Accessible.name: modelData
                Accessible.selected: index === sheetSwitch.current
                onDownChanged: sheetSwitch.anyDown = !!((segmentsRepeater.itemAt(0) as T.AbstractButton)?.down
                                                     || (segmentsRepeater.itemAt(1) as T.AbstractButton)?.down)
                background: Rectangle {
                    radius: 18
                    color: (segmentButton.index !== sheetSwitch.current && segmentButton.hovered)
                         ? sheetSwitch.pal.overlay(0.06) : "transparent"
                    Behavior on color {
                        enabled: sheetSwitch.pal.motion.animate
                        ColorAnimation { duration: sheetSwitch.pal.motion.hover }
                    }
                    FocusRing {
                        baseRadius: 18
                        ringColor: sheetSwitch.pal.focus
                        shown: segmentButton.visualFocus
                    }
                }
                contentItem: Text {
                    text: segmentButton.modelData
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    color: segmentButton.index === sheetSwitch.current ? sheetSwitch.pal.text : sheetSwitch.pal.secondary
                    font.pixelSize: sheetSwitch.metrics.font(14)
                    font.weight: Font.DemiBold
                }
                onClicked: {
                    if (segmentButton.index === sheetSwitch.current) {
                        return;
                    }
                    if (segmentButton.index === 0) {
                        sheetSwitch.notificationsRequested();
                    } else {
                        sheetSwitch.controlsRequested();
                    }
                }
            }
        }
    }
}
