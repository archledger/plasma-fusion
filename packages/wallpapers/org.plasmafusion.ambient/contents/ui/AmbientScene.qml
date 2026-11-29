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
import QtCore
import QtQuick
import org.kde.kirigami as Kirigami

Item {
    id: scene

    clip: true

    // The user's picture (empty: nothing above the scene).
    property url picture
    // The package's own directory, the one holding contents/images/ and contents/images_dark/.
    property string packageDir
    // The Plasma style decides light or dark, the way the static image wallpaper follows it. The
    // stock resolver lives in C++ and exposes nothing to QML, and Kirigami reports the application
    // palette, which in a plasmashell wallpaper is not the Plasma style: it said light on a dark
    // desktop. The style's own name is the source the Fusion styles are installed under.
    property bool dark: styleIsDark()
    // True only while the settle runs.
    property bool animating: false
    // Whether the session wants animation at all. main.qml leaves it bound to Motion.animate
    // (Plasma's animation speed / Reduce Motion); the tests set it to exercise both paths,
    // because the offscreen harness has no KDE platform theme to read the session setting from.
    property bool animate: motion.animate

    readonly property string aspect: aspectName(width, height)

    Component {
        id: iniFile
        Settings {}
    }
    function readIni(location: string, key: string): string {
        const file = iniFile.createObject(scene, { location: location });
        if (!file) {
            return "";
        }
        const value = file.value(key, "");
        file.destroy();
        return value !== undefined && value !== null ? String(value) : "";
    }
    function styleIsDark(): bool {
        const config = String(StandardPaths.writableLocation(StandardPaths.GenericConfigLocation));
        const name = readIni(config + "/plasmarc", "Theme/name");
        if (name !== "") {
            return /dark/i.test(name);
        }
        return Kirigami.Theme.colorSet === Kirigami.Theme.Dark;
    }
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
        objectName: "sceneImage"
        anchors.fill: parent
        source: scene.sceneUrl()
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
        sourceSize.width: Math.ceil(width * Screen.devicePixelRatio)
        sourceSize.height: Math.ceil(height * Screen.devicePixelRatio)
    }

    Image {
        objectName: "pictureImage"
        anchors.fill: parent
        // Shown only once it is really there: a missing or unsupported file stays invisible and the
        // scene underneath is what the user sees.
        visible: status === Image.Ready
        source: scene.picture
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
        sourceSize.width: Math.ceil(width * Screen.devicePixelRatio)
        sourceSize.height: Math.ceil(height * Screen.devicePixelRatio)
    }
}
