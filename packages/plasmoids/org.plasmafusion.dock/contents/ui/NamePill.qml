/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick

import org.kde.plasma.core as PlasmaCore

import "../code/placement.js" as Placement

// The name pill above the hovered dock item (Main board: padding 5/10, radius 8,
// rgba(12,15,28,.92) fill, 1 px edge, 12 px bold text). It is a separate tooltip
// window so it can sit above the panel; it never takes focus or input. The text, its padding
// and the maximum text width follow the user's text size; the radius and the edge do not.
PlasmaCore.Dialog {
    id: pill

    required property DockPalette pal
    property string text
    // The item whose top edge the pill sits on (horizontally centred on it), or on a dock on
    // the left or right the item beside which it sits (vertically centred on it).
    property Item anchorItem
    property string edge: "bottom"

    type: PlasmaCore.Dialog.Tooltip
    flags: Qt.WindowDoesNotAcceptFocus | Qt.WindowStaysOnTopHint | Qt.WindowTransparentForInput
    // Plasma's Dialog places itself again (popupPosition) when it is shown or resized: above
    // its visual parent for Floating, beside it, centred on it, for a left or right edge.
    location: edge === "left" ? PlasmaCore.Types.LeftEdge : edge === "right" ? PlasmaCore.Types.RightEdge : PlasmaCore.Types.Floating
    backgroundHints: PlasmaCore.Dialog.NoBackground
    visualParent: anchorItem

    // Place the pill; Dialog only positions itself when shown or resized.
    function reposition(): void {
        if (!anchorItem || !anchorItem.Window.window) {
            return;
        }
        const p = anchorItem.mapToGlobal(0, 0);
        const at = Placement.popupPosition({ x: p.x, y: p.y, width: anchorItem.width, height: anchorItem.height },
                                           { width: width, height: height }, edge, null);
        x = at.x;
        y = at.y;
    }

    onWidthChanged: if (visible) Qt.callLater(reposition)
    onVisibleChanged: if (visible) Qt.callLater(reposition)

    mainItem: Rectangle {
        // Text scale and pixel grid of the pill window (docs/parts/shell-dock.md, "Text scale").
        FusionMetrics {
            id: m
        }
        // Very long names are elided so the pill never runs off the screen.
        readonly property real maxTextWidth: m.px(320)
        implicitWidth: Math.round(Math.min(label.implicitWidth, maxTextWidth)) + 2 * m.px(10) + 2
        // CSS line box of Manrope at 12 px (1.366 em) + 5 px padding + 1 px edge, top and bottom.
        implicitHeight: Math.round(label.font.pixelSize * 1.366) + 2 * m.px(5) + 2
        width: implicitWidth
        height: implicitHeight
        radius: 8
        color: pill.pal.tipFill
        antialiasing: true

        // CSS draws the border over the background (background-clip: border-box), so the
        // edge is the fill lightened by the border colour, not the wallpaper behind it.
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: "transparent"
            border.width: m.hairline
            border.color: pill.pal.tipBorder
            antialiasing: true
        }

        FusionSpecularRim {
            objectName: "namePillRim"
            anchors.fill: parent
            radius: parent.radius
            inset: m.hairline
            color: pill.pal.tipRim
        }

        Text {
            id: label
            anchors.centerIn: parent
            width: Math.min(implicitWidth, parent.maxTextWidth)
            elide: Text.ElideRight
            text: pill.text
            color: pill.pal.tipText
            font.family: m.family
            font.pixelSize: m.font(12)
            font.weight: Font.Bold
            renderType: Text.QtRendering
        }
    }
}
