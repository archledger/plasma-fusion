// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Shapes
import QtQuick.Window

// Floating Pin-to-Screen screenshot window on LayerTop: drag to move, scroll or +/- to zoom,
// Shift+scroll or toolbar button for opacity, Ctrl+C copy, Ctrl+S save, Esc or double-click close.
Window {
    id: pinWindow

    required property int pinId
    required property url picture
    property real pinOpacity: 1.0
    property real zoom: 1.0

    signal moveRequested(int pinId, real dx, real dy)
    signal dragEnded(int pinId)
    signal zoomRequested(int pinId, real factor)
    signal resetZoomRequested(int pinId)
    signal opacityDeltaRequested(int pinId, real delta)
    signal opacityCycleRequested(int pinId)
    signal copyRequested(int pinId)
    signal saveRequested(int pinId)
    signal closeRequested(int pinId)

    property bool dragging: false
    property point dragOrigin: Qt.point(0, 0)
    readonly property bool hovered: surfaceHover.hovered || toolbarHover.hovered
    readonly property real dpr: pinWindow.devicePixelRatio > 0
        ? pinWindow.devicePixelRatio
        : (Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1.0)
    readonly property real hairline: Math.max(1, Math.floor(dpr + 0.25)) / dpr

    color: "transparent"
    flags: Qt.FramelessWindowHint

    Item {
        id: root
        anchors.fill: parent
        opacity: pinWindow.pinOpacity

        HoverHandler {
            id: surfaceHover
        }

        Rectangle {
            anchors.fill: parent
            radius: 6
            color: "#101218"
            clip: true

            Image {
                objectName: "pinImage"
                anchors.fill: parent
                source: pinWindow.picture
                fillMode: Image.PreserveAspectFit
                cache: false
                smooth: Math.abs(pinWindow.zoom - 1.0) > 0.001
            }

            // Drawn over the outer edge without shrinking the 1:1 capture rect.
            Rectangle {
                objectName: "pinBorder"
                anchors.fill: parent
                radius: 6
                color: "transparent"
                border.width: pinWindow.hairline
                border.color: pinWindow.hovered ? "#5b9dff" : Qt.rgba(1, 1, 1, 0.28)
                z: 5
            }
        }

        MouseArea {
            id: dragArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: pinWindow.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            Accessible.role: Accessible.Pane
            Accessible.name: i18nc("@info:whatsthis", "Pinned screenshot; drag to move, scroll to zoom, Shift+scroll for opacity, double-click or Esc to close")

            onPressed: mouse => {
                pinWindow.dragOrigin = Qt.point(mouse.x, mouse.y);
                pinWindow.dragging = true;
            }
            onPositionChanged: mouse => {
                if (pinWindow.dragging) {
                    pinWindow.moveRequested(pinWindow.pinId, mouse.x - pinWindow.dragOrigin.x, mouse.y - pinWindow.dragOrigin.y);
                }
            }
            onReleased: {
                if (pinWindow.dragging) {
                    pinWindow.dragging = false;
                    pinWindow.dragEnded(pinWindow.pinId);
                }
            }
            onDoubleClicked: pinWindow.closeRequested(pinWindow.pinId)
            onWheel: wheel => {
                if (wheel.angleDelta.y === 0) {
                    return;
                }
                if (wheel.modifiers & Qt.ShiftModifier) {
                    pinWindow.opacityDeltaRequested(pinWindow.pinId, wheel.angleDelta.y > 0 ? 0.10 : -0.10);
                } else {
                    pinWindow.zoomRequested(pinWindow.pinId, wheel.angleDelta.y > 0 ? 1.10 : (1.0 / 1.10));
                }
            }
        }

        // Top-right hover toolbar pill (auto-hides when pointer leaves window).
        Rectangle {
            id: toolbar
            objectName: "pinToolbar"
            visible: pinWindow.hovered && pinWindow.width >= 108 && pinWindow.height >= 40
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: 8
            height: 28
            width: toolbarRow.implicitWidth + 12
            radius: 14
            color: Qt.rgba(0, 0, 0, 0.84)
            border.width: pinWindow.hairline
            border.color: Qt.rgba(1, 1, 1, 0.16)
            z: 10

            HoverHandler {
                id: toolbarHover
            }

            Row {
                id: toolbarRow
                anchors.centerIn: parent
                spacing: 4

                // Copy image button
                Rectangle {
                    objectName: "pinCopyButton"
                    width: 22
                    height: 22
                    radius: 11
                    color: copyMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.18) : "transparent"
                    Accessible.role: Accessible.Button
                    Accessible.name: i18nc("@action:button", "Copy pinned screenshot")
                    Shape {
                        anchors.centerIn: parent
                        width: 14
                        height: 14
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            scale: Qt.size(14 / 24, 14 / 24)
                            strokeColor: "#ffffff"
                            strokeWidth: 2
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            joinStyle: ShapePath.RoundJoin
                            PathSvg {
                                path: "M9 9h10v11H9zM5 15H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1h10a1 1 0 0 1 1 1v1"
                            }
                        }
                    }
                    MouseArea {
                        id: copyMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        Accessible.role: Accessible.Button
                        Accessible.name: i18nc("@action:button", "Copy pinned screenshot")
                        onClicked: pinWindow.copyRequested(pinWindow.pinId)
                    }
                }

                // Save PNG button
                Rectangle {
                    objectName: "pinSaveButton"
                    width: 22
                    height: 22
                    radius: 11
                    color: saveMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.18) : "transparent"
                    Accessible.role: Accessible.Button
                    Accessible.name: i18nc("@action:button", "Save pinned screenshot")
                    Shape {
                        anchors.centerIn: parent
                        width: 14
                        height: 14
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            scale: Qt.size(14 / 24, 14 / 24)
                            strokeColor: "#ffffff"
                            strokeWidth: 2
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            joinStyle: ShapePath.RoundJoin
                            PathSvg {
                                path: "M5 4h11l3 3v13H5zM8 4v5h7V4M8 20v-6h8v6"
                            }
                        }
                    }
                    MouseArea {
                        id: saveMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        Accessible.role: Accessible.Button
                        Accessible.name: i18nc("@action:button", "Save pinned screenshot")
                        onClicked: pinWindow.saveRequested(pinWindow.pinId)
                    }
                }

                // Opacity cycle button
                Rectangle {
                    objectName: "pinOpacityButton"
                    width: 22
                    height: 22
                    radius: 11
                    color: opacityMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.18) : "transparent"
                    Accessible.role: Accessible.Button
                    Accessible.name: i18nc("@action:button", "Adjust pinned screenshot opacity")
                    Shape {
                        anchors.centerIn: parent
                        width: 14
                        height: 14
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            scale: Qt.size(14 / 24, 14 / 24)
                            strokeColor: "#ffffff"
                            strokeWidth: 2
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            joinStyle: ShapePath.RoundJoin
                            PathSvg {
                                path: "M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18M12 3v18"
                            }
                        }
                    }
                    MouseArea {
                        id: opacityMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        Accessible.role: Accessible.Button
                        Accessible.name: i18nc("@action:button", "Adjust pinned screenshot opacity")
                        onClicked: pinWindow.opacityCycleRequested(pinWindow.pinId)
                    }
                }

                // Close button
                Rectangle {
                    objectName: "pinCloseButton"
                    width: 22
                    height: 22
                    radius: 11
                    color: closeMouse.containsMouse ? Qt.rgba(0.92, 0.28, 0.28, 0.85) : "transparent"
                    Accessible.role: Accessible.Button
                    Accessible.name: i18nc("@action:button", "Close pinned screenshot")
                    Shape {
                        anchors.centerIn: parent
                        width: 14
                        height: 14
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            scale: Qt.size(14 / 24, 14 / 24)
                            strokeColor: "#ffffff"
                            strokeWidth: 2.2
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            joinStyle: ShapePath.RoundJoin
                            PathSvg {
                                path: "M6 6l12 12M18 6L6 18"
                            }
                        }
                    }
                    MouseArea {
                        id: closeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        Accessible.role: Accessible.Button
                        Accessible.name: i18nc("@action:button", "Close pinned screenshot")
                        onClicked: pinWindow.closeRequested(pinWindow.pinId)
                    }
                }
            }
        }
    }

    Shortcut {
        sequence: "Escape"
        onActivated: pinWindow.closeRequested(pinWindow.pinId)
    }
    Shortcut {
        sequences: [StandardKey.Copy]
        onActivated: pinWindow.copyRequested(pinWindow.pinId)
    }
    Shortcut {
        sequences: [StandardKey.Save]
        onActivated: pinWindow.saveRequested(pinWindow.pinId)
    }
    Shortcut {
        sequence: "+"
        onActivated: pinWindow.zoomRequested(pinWindow.pinId, 1.10)
    }
    Shortcut {
        sequence: "="
        onActivated: pinWindow.zoomRequested(pinWindow.pinId, 1.10)
    }
    Shortcut {
        sequence: "-"
        onActivated: pinWindow.zoomRequested(pinWindow.pinId, 1.0 / 1.10)
    }
    Shortcut {
        sequence: "0"
        onActivated: pinWindow.resetZoomRequested(pinWindow.pinId)
    }
}
