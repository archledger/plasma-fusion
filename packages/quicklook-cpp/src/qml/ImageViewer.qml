// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Window
import org.kde.kirigami as Kirigami

// A picture, whole and centred: scaled down to fit, never up (a small icon stays sharp). Moving
// pictures (GIF, WebP with several frames) play.
Item {
    id: viewer
    objectName: "imageViewer"

    // QuickLookItem (quicklook.h).
    required property var item
    readonly property Item picture: frames.item
    readonly property bool ready: picture !== null && (picture.status === Image.Ready || picture.status === Image.Error)
    readonly property var report: picture ? ({
        status: picture.status === Image.Ready ? "ready" : "error",
        width: picture.implicitWidth,
        height: picture.implicitHeight,
        paintedWidth: Math.round(picture.paintedWidth),
        paintedHeight: Math.round(picture.paintedHeight),
        boxWidth: Math.round(picture.width),
        boxHeight: Math.round(picture.height),
        animated: item.kind === "animation"
    }) : ({})
    readonly property string extra: ""

    Loader {
        id: frames
        anchors.fill: parent
        anchors.margins: Kirigami.Units.largeSpacing
        sourceComponent: viewer.item.kind === "animation" ? moving : still
    }

    Component {
        id: still
        Image {
            source: viewer.item.url
            asynchronous: true
            autoTransform: true
            cache: false
            smooth: true
            mipmap: true
            // Whether to scale down, from the picture's own size as the file gives it: the decoded
            // size (implicitWidth) follows sourceSize and fillMode, so a choice made from it fed
            // back into itself ("Binding loop detected for property fillMode") and left a drawing
            // decoded out of proportion. A drawing (SVG) loses nothing when scaled up: it is fitted.
            readonly property bool shrink: viewer.item.mimeType.startsWith("image/svg")
                || viewer.item.imageSize.width > width || viewer.item.imageSize.height > height
            // A picture that is scaled down is decoded at the size it is shown (a large photo does
            // not need all its pixels); one that is not keeps its own.
            sourceSize: shrink ? Qt.size(Math.max(1, width * Screen.devicePixelRatio), Math.max(1, height * Screen.devicePixelRatio))
                               : undefined
            fillMode: shrink ? Image.PreserveAspectFit : Image.Pad
        }
    }
    Component {
        id: moving
        AnimatedImage {
            source: viewer.item.url
            asynchronous: true
            cache: false
            smooth: true
            playing: true
            fillMode: implicitWidth > width || implicitHeight > height ? Image.PreserveAspectFit : Image.Pad
        }
    }
}
