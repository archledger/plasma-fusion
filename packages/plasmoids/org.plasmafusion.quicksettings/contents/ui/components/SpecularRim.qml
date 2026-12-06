// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Shapes

// Clipped top-edge specular crescent that hugs rounded corners cleanly without side or bottom bleed.
Item {
    id: rim

    objectName: "specular-rim"
    property real radius: 0
    property real thickness: 1
    property color color: Qt.rgba(1, 1, 1, 0.8)

    enabled: false
    visible: width > 2 && height > 2 && opacity > 0.01 && color.a > 0.005

    function buildPath(w: real, h: real, r: real, t: real): string {
        if (w <= 2 || h <= 2 || t <= 0) {
            return "";
        }
        const thick = Math.min(t, h / 2);
        const corner = Math.max(0, Math.min(r, w / 2, h / 2));
        const fmt = n => Math.round(n * 100) / 100;
        if (corner < 0.5) {
            return "M 0 0 L " + fmt(w) + " 0 L " + fmt(w) + " " + fmt(thick) + " L 0 " + fmt(thick) + " Z";
        }
        const innerRy = corner - thick;
        let path = "M 0 " + fmt(corner)
                 + " A " + fmt(corner) + " " + fmt(corner) + " 0 0 1 " + fmt(corner) + " 0"
                 + " L " + fmt(w - corner) + " 0"
                 + " A " + fmt(corner) + " " + fmt(corner) + " 0 0 1 " + fmt(w) + " " + fmt(corner);
        if (innerRy > 0.1) {
            path += " A " + fmt(corner) + " " + fmt(innerRy) + " 0 0 0 " + fmt(w - corner) + " " + fmt(thick)
                  + " L " + fmt(corner) + " " + fmt(thick)
                  + " A " + fmt(corner) + " " + fmt(innerRy) + " 0 0 0 0 " + fmt(corner) + " Z";
        } else {
            path += " L " + fmt(w - corner) + " " + fmt(thick)
                  + " L " + fmt(corner) + " " + fmt(thick) + " L 0 " + fmt(corner) + " Z";
        }
        return path;
    }

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        antialiasing: true

        ShapePath {
            strokeColor: "transparent"
            strokeWidth: 0
            fillColor: rim.color
            PathSvg {
                path: rim.buildPath(rim.width, rim.height, rim.radius, rim.thickness)
            }
        }
    }
}
