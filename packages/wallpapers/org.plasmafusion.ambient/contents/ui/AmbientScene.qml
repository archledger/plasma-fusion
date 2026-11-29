/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    The picture and the settle of the ambient wallpaper. This item holds every decision and imports
    nothing from Plasma, so tests load it directly (tests/ambient_test.py); main.qml is the thin
    WallpaperItem that feeds it configuration.Image and the session's screen.

    Two pictures are stacked: the packaged Dusk Ridge scene (the variant the Plasma style asks for,
    the aspect the screen has) underneath, and the user's own picture above it, shown only once it
    has actually loaded. A picture that is missing or unreadable therefore draws nothing and the
    scene shows through — no fallback logic, and nothing writes a source from an image's own status,
    which is what made Qt report a binding loop on the device.
*/
import QtQuick
import org.kde.kirigami as Kirigami

Item {
    id: scene

    clip: true

    // The user's picture (empty: nothing above the scene).
    property url picture
    // The package's own directory, the one holding contents/images/ and contents/images_dark/.
    property string packageDir
    // Light or dark follows the colour the Plasma style paints, which is the signal the stock image
    // wallpaper itself picks images_dark from. Kirigami.Theme has no Dark enum member (it is
    // undefined, so `colorSet === Kirigami.Theme.Dark` is always false): compare the background's
    // brightness instead, which also follows a style change while the desktop is up.
    property bool dark: Kirigami.ColorUtils.brightnessForColor(Kirigami.Theme.backgroundColor)
                        === Kirigami.ColorUtils.Dark
    // True only while the settle runs.
    property bool animating: false
    // Set by the picture image when its file has loaded. A plain property, not a binding that reads
    // the sibling: a sibling's id is not yet defined while its own bindings are first evaluated.
    property bool pictureReady: false

    // Whether the session wants animation at all. main.qml leaves it bound to Motion.animate
    // (Plasma's animation speed / Reduce Motion); the tests set it to exercise both paths,
    // because the offscreen harness has no KDE platform theme to read the session setting from.
    property bool animate: motion.animate

    readonly property string aspect: aspectName(width, height)

    function aspectName(w, h): string {
        if (w <= 0 || h <= 0) {
            return "16x9";
        }
        if (h > w) {
            return "portrait";
        }
        return w / h < 1.7 ? "16x10" : "16x9";
    }
    function toUrl(value): string {
        const s = String(value || "");
        return s.startsWith("/") ? "file://" + s : s;
    }
    function sceneUrl(): url {
        const dir = String(packageDir || "").replace(/\/+$/, "");
        if (dir === "") {
            return "";
        }
        const variant = dark ? "dark" : "light";
        const folder = dark ? "images_dark" : "images";
        return toUrl(dir) + "/contents/" + folder + "/PlasmaFusion-" + variant + "-" + aspect + ".svg";
    }

    // The settle (one bounded cycle, tokens only). The scene arrives pushed in slightly and fades
    // up, then stops; while it rests this does nothing at all.
    function play(): void {
        settle.stop();
        if (!animate) {
            scale = 1.0;
            opacity = 1.0;
            animating = false;
            return;
        }
        scale = 1.04;
        opacity = 0.92;
        animating = true;
        settle.restart();
    }

    Motion {
        id: motion
    }

    ParallelAnimation {
        id: settle
        NumberAnimation {
            target: scene
            property: "scale"
            to: 1.0
            duration: motion.surface * 8
            easing.type: Easing.Bezier
            easing.bezierCurve: motion.decelerate
        }
        NumberAnimation {
            target: scene
            property: "opacity"
            to: 1.0
            duration: motion.surface * 8
            easing.type: Easing.Bezier
            easing.bezierCurve: motion.decelerate
        }
        onFinished: {
            scene.scale = 1.0;
            scene.opacity = 1.0;
            scene.animating = false;
        }
    }

    Image {
        objectName: "pictureImage"
        // Above the scene; declared first so the scene's visibility can name it.
        z: 1
        anchors.fill: parent
        // On the image itself: a property on the root that reads a sibling's status is evaluated
        // before the sibling exists, and its binding dies with a ReferenceError.
        readonly property bool ready: status === Image.Ready
        readonly property bool failed: status === Image.Error
        onReadyChanged: scene.pictureReady = ready
        // Shown once it is really there: a missing or unsupported file paints nothing, so the scene
        // underneath is what the user sees. Invisible images never load, hence visible, not a fade.
        visible: ready
        source: scene.picture
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
        sourceSize.width: Math.ceil(width * Screen.devicePixelRatio)
        sourceSize.height: Math.ceil(height * Screen.devicePixelRatio)
    }

    Image {
        objectName: "sceneImage"
        anchors.fill: parent
        // Nothing to draw while the user's picture is up: the settle's opacity would otherwise let
        // the scene ghost through it, and its texture would sit in memory for nothing.
        visible: !scene.pictureReady
        source: scene.sceneUrl()
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
        sourceSize.width: Math.ceil(width * Screen.devicePixelRatio)
        sourceSize.height: Math.ceil(height * Screen.devicePixelRatio)
    }
}
