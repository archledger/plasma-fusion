/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    The picture and the settle of the ambient wallpaper. This item holds every decision and imports
    nothing from Plasma, so tests load it directly (tests/ambient_test.py); main.qml is the thin
    WallpaperItem that feeds it configuration.Image and the session's screen.

    The picture is the user's own image when one is set, and otherwise the packaged Dusk Ridge scene
    in the variant the Plasma style asks for (light or dark) and the aspect the screen has. A chosen
    image that cannot be loaded falls back to the scene, never to an empty desktop.
*/
import QtQuick

Item {
    id: scene

    clip: true

    // The user's picture (empty: the packaged scene).
    property url picture
    // The package's own directory, the one holding contents/images/ and contents/images_dark/.
    property string packageDir
    property bool dark: true
    // What the wallpaper asked for: the user's picture, or the packaged scene.
    property url resolved
    // The file on screen: the packaged scene while the requested picture cannot be loaded.
    // A plain property set by refresh(), not a binding: the status handler below writes
    // pictureBroken, and a binding on it would be re-entered from inside the image's own signal.
    property url shown
    // Set once when a requested picture fails; cleared when the request or the screen changes.
    // It is not cleared when the scene becomes ready, or the two would take turns forever.
    property bool pictureBroken: false
    // True only while the settle runs.
    property bool animating: false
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
    function refresh(): void {
        shown = pictureBroken && String(picture) !== "" ? sceneUrl() : resolved;
    }
    function resolve(): void {
        pictureBroken = false;
        const chosen = String(picture || "");
        resolved = chosen !== "" ? chosen : sceneUrl();
        refresh();
    }

    onPictureChanged: resolve()
    onDarkChanged: resolve()
    onPackageDirChanged: resolve()
    onWidthChanged: resolve()
    onHeightChanged: resolve()
    Component.onCompleted: resolve()

    // The settle (TABLET.md/EFFECTS.md style: one bounded cycle, tokens only). The scene arrives
    // pushed in slightly and fades up, then stops; while it rests this does nothing at all.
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
        anchors.fill: parent
        source: scene.shown
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
        sourceSize.width: Math.ceil(width * Screen.devicePixelRatio)
        sourceSize.height: Math.ceil(height * Screen.devicePixelRatio)
        onStatusChanged: {
            // A picture that cannot be read puts the scene back on screen. The flag only turns on
            // here and off in resolve(), so the scene loading cannot turn it off again: that would
            // switch the picture back on, fail, and repeat on every status change.
            if (status === Image.Error && String(scene.resolved) !== String(scene.sceneUrl())
                    && String(scene.resolved) !== "" && String(scene.sceneUrl()) !== "") {
                scene.pictureBroken = true;
                // Deferred: the error arrives while Image is still evaluating the new source, and
                // writing the source from there is what the binding loop warning is about.
                Qt.callLater(scene.refresh);
            }
        }
    }
}
