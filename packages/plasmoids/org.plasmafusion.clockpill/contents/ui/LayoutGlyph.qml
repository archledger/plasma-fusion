/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes

// Symbolic line glyph for a workspace layout mode on a 24 x 24 grid, stroked 1.8 with round caps
// and joins (shared by the pill's layout control and the layout menu's rows). Each mode has a
// distinct path so compact glyph-only pill mode and menu rows remain immediately legible:
//   floating     overlapping offset window panes
//   master-stack left master column with two right stack cells
//   dwindle      master/stack split with an extra bottom-right vertical subdivision
//   columns      three equal vertical columns across the workspace
//   tiled        two-column split for legacy or temporary tiling sessions
Item {
    id: glyph

    required property string mode
    required property color color
    property real size: 14

    readonly property string path: mode === "master-stack" ? "M4 5h16v14H4zM12 5v14M12 12h8"
        : mode === "dwindle" ? "M4 5h16v14H4zM12 5v14M12 12h8M16 12v7"
        : mode === "columns" ? "M4 5h16v14H4zM9 5v14M15 5v14"
        : mode === "tiled" ? "M4 5h16v14H4zM12 5v14"
        : "M4 9h11v10H4zM9 9V5h11v10h-5"

    width: size
    height: size
    implicitWidth: size
    implicitHeight: size

    Shape {
        width: 24
        height: 24
        scale: glyph.size / 24
        transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            strokeColor: glyph.color
            strokeWidth: 1.8
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: glyph.path }
        }
    }
}
