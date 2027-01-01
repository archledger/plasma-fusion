/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PC3

import "../code/launcher.js" as Launcher
import "FusionDateTimer.js" as DateTimer

// App tile of the launcher grids: 84 px tall, radius 14, 52 px icon with a soft drop shadow, 12 px name.
// The height, the name and its gap follow the user's text size; the icon keeps its size. The icon
// is a FusionIconTile (apps outside the Fusion icon theme get the neutral tile, ADAPTIVE fix 27)
// over one FusionShadow (no per-tile shader layer, BACKLOG S2). Dragging a tile (mouse, touchpad
// or pen) starts a system drag of its desktop file: onto the desktop it becomes a link (M3), onto
// the pinned grid it reorders the pins (GAPS C7).
Item {
    id: tile

    required property int index
    required property var model

    readonly property NavGrid grid: GridView.view as NavGrid
    readonly property bool isCurrent: GridView.isCurrentItem
    readonly property bool keyboardCurrent: isCurrent && grid !== null && grid.activeFocus
    readonly property string label: grid ? grid.labelFor(model) : (model.display || "")
    readonly property real nameGap: grid && grid.metrics ? grid.metrics.px(7) : 7

    // Today's date over the Calendar tile's fixed "SEP" / "28" (AppIcon board), as the dock's
    // TaskItem: the same apps, the same overlay, the same capped midnight timer (suspend-safe).
    readonly property bool calendarApp: ["korganizer", "org.kde.korganizer", "office-calendar", "gnome-calendar",
                                         "org.kde.merkuro.calendar", "org.kde.kalendar",
                                         "kalendar"].indexOf(Launcher.iconNameFor(tile.model)) !== -1
    readonly property bool calendarTile: calendarApp && !icon.foreign && !icon.familiar

    width: grid ? grid.cellWidth - grid.gap : 102
    height: grid ? grid.cellHeight - grid.gap : 84
    property real pressScale: mouse.pressed ? 0.95 : 1
    scale: pressScale
    Behavior on pressScale {
        enabled: tile.grid !== null && tile.grid.pal !== null && tile.grid.pal.motion.animate
        NumberAnimation {
            duration: tile.grid && tile.grid.pal ? tile.grid.pal.motion.pressScale : Kirigami.Units.veryShortDuration
            easing.type: tile.grid && tile.grid.pal ? tile.grid.pal.motion.bezierEasing : Easing.OutCubic
            easing.bezierCurve: tile.grid && tile.grid.pal ? tile.grid.pal.motion.tactileCurve : [0.25, 0.9, 0.35, 1.0, 1, 1]
        }
    }

    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.description: model.description || ""

    // Pointer hover counts only once the pointer moved (see NavGrid.pointerMovedTo).
    readonly property bool hovered: mouse.containsMouse && grid !== null && grid.pointerActive

    // The full app name when the tile shows a short design name or an elided one.
    PC3.ToolTip.text: model.display || ""
    PC3.ToolTip.visible: hovered && (label !== (model.display || "") || name.truncated)
    PC3.ToolTip.delay: 700

    Rectangle {
        id: tileHoverBg
        readonly property bool shown: (tile.hovered || tile.keyboardCurrent) && tile.grid !== null
        anchors.fill: parent
        radius: 14
        antialiasing: true
        color: "transparent"
        border.width: shown ? (tile.grid && tile.grid.metrics ? tile.grid.metrics.hairline : 1) : 0
        border.color: shown ? tile.grid.pal.tileHoverBorder : "transparent"
        gradient: Gradient {
            GradientStop { position: 0.0; color: tileHoverBg.shown ? tile.grid.pal.tileHoverTop : "transparent" }
            GradientStop { position: 1.0; color: tileHoverBg.shown ? tile.grid.pal.tileHoverBottom : "transparent" }
        }

        FusionSpecularRim {
            objectName: "appTileRim"
            visible: tileHoverBg.shown
            anchors.fill: parent
            radius: parent.radius
            inset: parent.border.width
            color: tile.grid && tile.grid.pal ? tile.grid.pal.chipRim : "transparent"
            opacity: tile.grid && tile.grid.pal && !tile.grid.pal.dark ? 0.85 : 0.75
        }

        FocusRing {
            anchors.margins: 0
            visible: tile.keyboardCurrent && tile.grid.keyboardNavigation
            baseRadius: 14
            radius: 14
            ringColor: tile.grid ? tile.grid.pal.focusRing : "transparent"
        }
    }

    // Dual-layer ambient + contact drop shadow under the tile shape (radius 0.234 x size, as the dock).
    FusionShadow {
        anchors.fill: icon
        offset.y: 3
        blur: 6
        radius: 0.234 * icon.size
        color: tile.grid ? tile.grid.pal.iconShadow : "transparent"
        contactOffset: Qt.point(0, 1)
        contactBlur: 2
        contactColor: tile.grid ? tile.grid.pal.iconContactShadow : "transparent"
    }
    FusionIconTile {
        id: icon
        // Tiles sit at fractional x (board columns are 101.67 px); keep the icon on whole pixels.
        x: Math.round(tile.x + (tile.width - width) / 2) - tile.x
        y: Math.round((tile.height - (52 + tile.nameGap + name.height)) / 2)
        size: 52
        source: tile.model.decoration || "application-x-executable"
        iconName: Launcher.iconNameFor(tile.model)
    }

    // Calendar apps: today's month and day over the tile's fixed "SEP" / "28" (AppIcon board,
    // 64-unit tile: red band 0-21 with the month, the day in 21-60). The app list is names.py
    // APPS['calendar'] (the names that draw this art) and the patch paints the art's own colours,
    // so it hides the labels without a seam; tools/checks/calendar-tile.py keeps both in step.
    Loader {
        anchors.fill: icon
        active: tile.calendarTile
        sourceComponent: Item {
            id: calOverlay
            readonly property real u: width / 64
            property var today: new Date()
            readonly property string monthText: Qt.locale().toString(today, "MMM").toUpperCase().replace(".", "")
            readonly property string dayText: String(today.getDate())

            Timer {
                running: true
                repeat: true
                interval: DateTimer.intervalTo(new Date(), DateTimer.CAP_MS)
                onTriggered: {
                    const now = new Date();
                    if (DateTimer.changed(calOverlay.today, now))
                        calOverlay.today = now;
                    interval = DateTimer.intervalTo(now, DateTimer.CAP_MS);
                }
            }

            Rectangle {
                x: 14 * calOverlay.u
                y: 3 * calOverlay.u
                width: 36 * calOverlay.u
                height: 16 * calOverlay.u
                color: "#e5484d"
                Text {
                    anchors.centerIn: parent
                    text: calOverlay.monthText
                    color: "#ffffff"
                    font.pixelSize: 9 * calOverlay.u
                    font.weight: Font.ExtraBold
                    textFormat: Text.PlainText
                }
            }
            Rectangle {
                x: 10 * calOverlay.u
                y: 23 * calOverlay.u
                width: 44 * calOverlay.u
                height: 35 * calOverlay.u
                color: "#f6f4ef"
                Text {
                    anchors.centerIn: parent
                    text: calOverlay.dayText
                    color: "#1b2031"
                    font.pixelSize: 26 * calOverlay.u
                    font.weight: Font.ExtraBold
                    font.features: { "tnum": 1 }
                    textFormat: Text.PlainText
                }
            }
        }
    }

    FusionText {
        id: name
        anchors.top: icon.bottom
        anchors.topMargin: tile.nameGap
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width - 8
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        maximumLineCount: 1
        text: tile.label
        color: tile.grid ? tile.grid.pal.tileText : "white"
        metrics: tile.grid ? tile.grid.metrics : null
        px: 12
        weight: 600
    }

    // A drag of the tile (not by touch: a finger scrolls the grid).
    DragHandler {
        id: dragHandler
        target: null
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
        onActiveChanged: {
            if (active && tile.grid) {
                tile.grid.startDrag(tile);
            }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onPositionChanged: mouseEvent => {
            if (tile.grid && tile.grid.pointerMovedTo(mouse, mouseEvent.x, mouseEvent.y)) {
                tile.grid.keyboardNavigation = false;
                tile.grid.currentIndex = tile.index;
            }
        }
        onClicked: mouseEvent => {
            if (!tile.grid) {
                return;
            }
            if (mouseEvent.button === Qt.RightButton) {
                tile.grid.currentIndex = tile.index;
                tile.grid.openMenu(tile.index, tile, mouseEvent.x, mouseEvent.y);
            } else {
                tile.grid.launch(tile.index);
            }
        }
    }
}
