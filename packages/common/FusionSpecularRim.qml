// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Shapes

// Clipped top-edge specular crescent that hugs rounded corners cleanly without horizontal protrusion.
Item {
    id: rim

    objectName: "specular-rim"
    // Window's device pixel ratio, matching FusionMetrics (Screen.devicePixelRatio is rounded up
    // on Wayland fractional scales).
    readonly property real dpr: {
        const w = Window.window;
        const r = w && w.devicePixelRatio > 0 ? w.devicePixelRatio : Screen.devicePixelRatio;
        return r > 0 ? r : 1;
    }
    property real radius: 0
    property real thickness: Math.max(1, Math.floor(dpr + 0.25)) / dpr
    property real inset: 0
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
        const flatTop = w - 2 * corner > 0.01;
        let path = "M 0 " + fmt(corner)
                 + " A " + fmt(corner) + " " + fmt(corner) + " 0 0 1 " + fmt(corner) + " 0"
                 + (flatTop ? " L " + fmt(w - corner) + " 0" : "")
                 + " A " + fmt(corner) + " " + fmt(corner) + " 0 0 1 " + fmt(w) + " " + fmt(corner);
        if (innerRy > 0.1) {
            path += " A " + fmt(corner) + " " + fmt(innerRy) + " 0 0 0 " + fmt(w - corner) + " " + fmt(thick)
                  + (flatTop ? " L " + fmt(corner) + " " + fmt(thick) : "")
                  + " A " + fmt(corner) + " " + fmt(innerRy) + " 0 0 0 0 " + fmt(corner) + " Z";
        } else {
            path += " L " + fmt(w - corner) + " " + fmt(thick)
                  + (flatTop ? " L " + fmt(corner) + " " + fmt(thick) : "")
                  + " L 0 " + fmt(corner) + " Z";
        }
        return path;
    }

    Shape {
        id: rimShape
        anchors.fill: parent
        anchors.margins: rim.inset
        visible: width > 2 && height > 2 && rim.opacity > 0.01 && rim.color.a > 0.005
        preferredRendererType: Shape.CurveRenderer
        antialiasing: true

        ShapePath {
            strokeColor: "transparent"
            strokeWidth: 0
            fillColor: rim.color
            PathSvg {
                path: rim.buildPath(rimShape.width, rimShape.height, Math.max(0, rim.radius - rim.inset), rim.thickness)
            }
        }
    }
}
