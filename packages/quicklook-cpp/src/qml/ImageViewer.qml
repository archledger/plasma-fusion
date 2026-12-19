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
    readonly property Item picture: frames.item ? frames.item.picture : null
    readonly property bool ready: picture !== null && (picture.status === Image.Ready || picture.status === Image.Error)
    readonly property var report: picture ? ({
        status: picture.status === Image.Ready ? "ready" : "error",
        width: picture.implicitWidth,
        height: picture.implicitHeight,
        paintedWidth: Math.round(picture.paintedWidth),
        paintedHeight: Math.round(picture.paintedHeight),
        boxWidth: Math.round(frames.width),
        boxHeight: Math.round(frames.height),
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
        Item {
            id: box
            property alias picture: img
            readonly property real dpr: {
                const w = Window.window;
                if (w && w.devicePixelRatio > 0) {
                    return w.devicePixelRatio;
                }
                return Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1;
            }
            readonly property bool isSvg: viewer.item.mimeType.startsWith("image/svg")
            readonly property real imgW: viewer.item.imageSize.width
            readonly property real imgH: viewer.item.imageSize.height
            readonly property real physBoxW: Math.max(1, box.width * dpr)
            readonly property real physBoxH: Math.max(1, box.height * dpr)
            // Compare physical image dimensions against physical viewport pixels so small and
            // medium rasters render at crisp 1:1 native pixels (imageSize / dpr logical) rather
            // than being upscaled in Image.Pad. SVGs always fit the viewport at physical DPR.
            readonly property bool shrink: isSvg || imgW > physBoxW || imgH > physBoxH

            Image {
                id: img
                source: viewer.item.url
                asynchronous: true
                autoTransform: true
                cache: false
                smooth: true
                mipmap: box.shrink
                width: box.shrink ? box.width : Math.min(box.width, box.imgW > 0 ? box.imgW / box.dpr : box.width)
                height: box.shrink ? box.height : Math.min(box.height, box.imgH > 0 ? box.imgH / box.dpr : box.height)
                x: Math.round(((box.width - width) / 2) * box.dpr) / box.dpr
                y: Math.round(((box.height - height) / 2) * box.dpr) / box.dpr
                // Cap raster decode size to min(imageSize, ceil(displaySize * dpr)) along the
                // constraining axis (leaving the other axis 0 so Qt preserves exact aspect ratio
                // without rounding amplification or upscaling). Vector SVGs rasterize directly at
                // full physical viewport resolution.
                sourceSize: {
                    if (box.isSvg) {
                        if (box.imgW > 0 && box.imgH > 0) {
                            if (box.physBoxW / box.imgW <= box.physBoxH / box.imgH) {
                                return Qt.size(Math.max(1, Math.ceil(box.physBoxW)), 0);
                            }
                            return Qt.size(0, Math.max(1, Math.ceil(box.physBoxH)));
                        }
                        return Qt.size(Math.max(1, Math.ceil(box.physBoxW)), Math.max(1, Math.ceil(box.physBoxH)));
                    }
                    if (!box.shrink || box.imgW <= 0 || box.imgH <= 0) {
                        return undefined;
                    }
                    if (box.physBoxW / box.imgW <= box.physBoxH / box.imgH) {
                        return Qt.size(Math.max(1, Math.min(box.imgW, Math.ceil(box.physBoxW))), 0);
                    }
                    return Qt.size(0, Math.max(1, Math.min(box.imgH, Math.ceil(box.physBoxH))));
                }
                fillMode: Image.PreserveAspectFit
            }
        }
    }
    Component {
        id: moving
        Item {
            id: animBox
            property alias picture: anim
            readonly property real dpr: {
                const w = Window.window;
                if (w && w.devicePixelRatio > 0) {
                    return w.devicePixelRatio;
                }
                return Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1;
            }
            readonly property real imgW: viewer.item.imageSize.width
            readonly property real imgH: viewer.item.imageSize.height
            readonly property real physBoxW: Math.max(1, animBox.width * dpr)
            readonly property real physBoxH: Math.max(1, animBox.height * dpr)
            readonly property bool shrink: imgW > physBoxW || imgH > physBoxH

            AnimatedImage {
                id: anim
                source: viewer.item.url
                asynchronous: true
                cache: false
                smooth: true
                playing: true
                width: animBox.shrink ? animBox.width : Math.min(animBox.width, animBox.imgW > 0 ? animBox.imgW / animBox.dpr : animBox.width)
                height: animBox.shrink ? animBox.height : Math.min(animBox.height, animBox.imgH > 0 ? animBox.imgH / animBox.dpr : animBox.height)
                x: Math.round(((animBox.width - width) / 2) * animBox.dpr) / animBox.dpr
                y: Math.round(((animBox.height - height) / 2) * animBox.dpr) / animBox.dpr
                fillMode: Image.PreserveAspectFit
            }
        }
    }
}
