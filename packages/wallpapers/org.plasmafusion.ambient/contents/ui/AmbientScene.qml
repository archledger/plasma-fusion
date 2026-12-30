/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    The picture, the settle and the ambient drift of the wallpaper. This item holds every decision
    and imports nothing from Plasma, so tests load it directly (tests/ambient_test.py); main.qml is
    the thin WallpaperItem that feeds it the configuration and the session.

    Two pictures are stacked on one canvas: the packaged Dusk Ridge scene underneath (the variant the
    Plasma style asks for, the aspect the screen has), and the user's own picture above it, shown only
    once it has actually loaded. A picture that is missing or unreadable therefore draws nothing and
    the scene shows through.

    Motion comes in two layers:
      - the settle: one bounded push-in and fade-up when the desktop appears (`play()`);
      - the drift: a very slow pan and breath while the wallpaper is on screen (`motion: "always"`),
        driven by a 10 Hz timer, so the scene is alive without a decoder and without a 60 Hz shader.
    Both stop for Reduce Motion. The drift also pauses on battery power, while the session is locked
    and while a maximized or full-screen window covers the desktop; it eases out to the static
    wallpaper's exact pixels when it pauses and ramps back in when it resumes (with Reduce Motion
    it is at rest at once, no easing).
*/
import QtQuick
import org.kde.kirigami as Kirigami

Item {
    id: scene

    clip: true

    // The user's picture (empty: nothing above the scene).
    property url picture
    // A silent looping video; when set and allowed it plays over the scene, under the picture.
    property url video
    property real videoRate: 1
    // Set by main.qml: the session is locked (the video must not decode behind the lock screen).
    property bool locked: false
    // Set by main.qml: a maximized or full-screen window covers this screen's desktop, so nobody
    // sees the wallpaper and neither the drift nor the video should cost a frame.
    property bool covered: false
    // A video that failed to load or decode stays off; the scene underneath is shown.
    property bool videoFailed: false
    // Whether the video layer may be created at all. main.qml leaves it on; the offscreen test turns
    // it off, because a MediaPlayer created inside a software QQuickView blocks (there is no video
    // sink), and the gates and the fallback are what that harness can prove.
    property bool videoLayerAllowed: true
    // Whether the layer is currently created. Each new clip recreates it: switching the source on a
    // live MediaPlayer left every other clip undecoded (no picture, no CPU) until a restart, and a
    // fresh player per file is the reliable answer, at the cost of one reload when the file changes.
    property bool videoLayerLive: false
    // The package's own directory, the one holding contents/images/ and contents/images_dark/.
    property string packageDir
    // Light or dark follows the colour the Plasma style paints, which is the signal the stock image
    // wallpaper itself picks images_dark from. Kirigami.Theme has no Dark enum member (it is
    // undefined, so `colorSet === Kirigami.Theme.Dark` is always false): compare the background's
    // brightness instead, which also follows a style change while the desktop is up.
    property bool dark: Kirigami.ColorUtils.brightnessForColor(Kirigami.Theme.backgroundColor)
                        === Kirigami.ColorUtils.Dark
    // "always": drift continuously; "appearance": settle only; "off": still.
    property string motion: "always"
    // Set by main.qml from UPower: the drift stops while the machine runs on battery.
    property bool onBattery: false
    // True only while the settle runs.
    property bool animating: false
    // Set by the picture image when its file has loaded. A plain property, not a binding that reads
    // the sibling: a sibling's id is not yet defined while its own bindings are first evaluated.
    property bool pictureReady: false
    // Whether the session wants animation at all. main.qml leaves it bound to Motion.animate
    // (Plasma's animation speed / Reduce Motion); the tests set it to exercise both paths,
    // because the offscreen harness has no KDE platform theme to read the session setting from.
    property bool animate: motion_.animate
    // The drift runs while the setting asks for it, the session allows animation, the machine is on
    // mains power and the desktop can be seen (not locked, not covered).
    readonly property bool drifting: motion === "always" && animate && !onBattery && !locked && !covered
    // Set by the video layer: a frame of the video is on screen, playing or paused, so the scene
    // underneath steps aside. A gate pauses the video on its frame; it does not bring the scene back
    // (with Reduce Motion at login the scene used to replace the user's video for the whole session).
    property bool videoShown: false
    // The video plays under the same gates as the drift, and only while the desktop can show it;
    // when a gate closes, the layer holds its frame instead.
    readonly property bool videoAllowed: String(video) !== "" && animate && !onBattery && !locked
                         && !covered && !videoFailed
    // While drifting the canvas is larger than the screen so the pan never uncovers an edge; while
    // still it returns to 1.0, which keeps the at-rest pixels identical to the static wallpaper.
    readonly property real restScale: 1.05
    // Seconds since the drift started, and the pan it produces (a translate: setting x/y on an
    // anchored item would be undone by the anchor layout on the next pass).
    property real driftTime: 0
    property real panX: 0
    property real panY: 0
    // How much of the drift is applied: 1 while drifting, 0 at rest. It eases between the two, so a
    // pause (charger unplugged, a window maximized, the lock) glides back to the static wallpaper
    // instead of jumping from up to 1.07x and ~38 px of pan, and a resume ramps up from rest instead
    // of jumping to 1.05x. With Reduce Motion it is set, not animated.
    property real driftAmount: 0

    readonly property string aspect: aspectName(width, height)
    // Window's device pixel ratio, matching FusionMetrics (Screen.devicePixelRatio is rounded up on
    // Wayland fractional scales, e.g. 2 instead of 1.5).
    readonly property real dpr: {
        const w = Window.window;
        const r = w && w.devicePixelRatio > 0 ? w.devicePixelRatio : Screen.devicePixelRatio;
        return r > 0 ? r : 1;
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

    // The canvas: both pictures, panned and breathed by the drift. Kept in one item so the pan moves
    // the user's picture too, and so the settle's scale on the root composes with it.
    function applyDrift(): void {
        if (driftAmount <= 0) {
            // Exactly the static wallpaper's pixels: the margin is only needed while panning.
            panX = 0;
            panY = 0;
            canvas.scale = 1.0;
            return;
        }
        // The first version moved 4 px/s, which the owner read as "it is the stock wallpaper". This
        // is meant to be seen: the pan is about 12 px/s at 1920 over a 16 s period, and the breath
        // adds a little over 2 % over 14 s. The canvas margin covers the pan; both scale with
        // driftAmount, so the margin is always at least what the pan needs.
        const t = driftTime;
        const a = driftAmount;
        panX = a * 0.02 * Math.sin(t * 0.39) * width;
        panY = a * 0.012 * Math.sin(t * 0.31 + 1.3) * height;
        canvas.scale = 1.0 + a * (restScale - 1.0 + 0.02 * (0.5 - 0.5 * Math.cos(t * 0.45)));
    }
    // Moves driftAmount towards the gate: eased with the motion tokens, or at once with Reduce Motion.
    function updateDrift(): void {
        driftEase.stop();
        if (!animate) {
            driftAmount = 0;
            driftStart = 0;
            applyDrift();
            return;
        }
        const target = drifting ? 1.0 : 0.0;
        if (driftAmount === target) {
            return;
        }
        driftEase.to = target;
        driftEase.start();
    }
    onDriftingChanged: updateDrift()
    // Still chosen while a settle runs: it ends at rest now rather than finishing the push-in.
    onMotionChanged: {
        if (motion === "off" && animating) {
            play();
        }
    }
    onAnimateChanged: updateDrift()
    onDriftAmountChanged: applyDrift()
    Component.onCompleted: updateDrift()
    NumberAnimation {
        id: driftEase
        target: scene
        property: "driftAmount"
        // Resuming is a little slower than pausing: the movement should arrive, not start.
        duration: scene.drifting ? motion_.surface * 12 : motion_.surface * 8
        easing.type: motion_.standardEasing
        onFinished: {
            if (scene.driftAmount <= 0) {
                // At rest: the next drift starts its pan from the centre.
                scene.driftStart = 0;
            }
            scene.applyDrift();
        }
    }
    onWidthChanged: applyDrift()
    onHeightChanged: applyDrift()
    // A new video is a new chance: clear the failure the previous one reported, and never leave the
    // scene hidden by a frame the old video reported (removing a playing video used to leave the
    // desktop black until plasmashell restarted).
    onVideoChanged: {
        videoFailed = false;
        videoShown = false;
        videoLayerLive = false;
        Qt.callLater(() => {
            if (String(video) !== "") {
                videoLayerLive = true;
            }
        });
    }

    // Driven by the render loop, not a timer: a slow pan stepped at five frames a second is visible
    // as stepping, and the owner asked for movement that reads as continuous. FrameAnimation ticks
    // once per composited frame, so the drift moves with the screen. It keeps ticking while the drift
    // eases out, so the movement slows into rest rather than freezing, then stops with everything else.
    // Cost: a full-screen repaint per frame while drifting; measured in RESULTS-DEEP.md.
    property double driftStart: 0
    FrameAnimation {
        running: scene.drifting || scene.driftAmount > 0
        onTriggered: {
            if (scene.driftStart === 0) {
                scene.driftStart = Date.now();
            }
            scene.driftTime = (Date.now() - scene.driftStart) / 1000;
            scene.applyDrift();
        }
    }

    Motion {
        id: motion_
    }

    // The settle (one bounded cycle, tokens only). The scene arrives pushed in slightly and fades
    // up, then stops; while it rests this does nothing at all. Still ("off") plays no settle either,
    // as its settings page and the docs say: neither the settle nor the drift.
    function play(): void {
        settle.stop();
        if (!animate || motion === "off") {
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

    ParallelAnimation {
        id: settle
        NumberAnimation {
            target: scene
            property: "scale"
            to: 1.0
            duration: motion_.surface * 8
            easing.type: Easing.Bezier
            easing.bezierCurve: motion_.decelerate
        }
        NumberAnimation {
            target: scene
            property: "opacity"
            to: 1.0
            duration: motion_.surface * 8
            easing.type: Easing.Bezier
            easing.bezierCurve: motion_.decelerate
        }
        onFinished: {
            scene.scale = 1.0;
            scene.opacity = 1.0;
            scene.animating = false;
        }
    }

    Item {
        id: canvas
        objectName: "canvas"
        anchors.fill: parent
        scale: 1.0
        transform: Translate {
            x: scene.panX
            y: scene.panY
        }

        Image {
            objectName: "sceneImage"
            anchors.fill: parent
            // Nothing to draw while the user's picture is up: the settle's opacity would otherwise
            // let the scene ghost through it, and its texture would sit in memory for nothing.
            visible: !scene.pictureReady && !scene.videoShown
            source: scene.sceneUrl()
            fillMode: Image.PreserveAspectCrop
            asynchronous: false
            sourceSize.width: Math.ceil(width * scene.dpr)
            sourceSize.height: Math.ceil(height * scene.dpr)
        }
        // Separate file, separate compilation unit: if Qt Multimedia is not installed, this Loader
        // fails and the scene stays; the wallpaper does not.
        Loader {
            objectName: "videoLayer"
            anchors.fill: parent
            active: String(scene.video) !== "" && scene.videoLayerAllowed && scene.videoLayerLive
            source: "VideoLayer.qml"
            onStatusChanged: {
                if (status === Loader.Error) {
                    scene.videoFailed = true;
                }
            }
            onActiveChanged: {
                if (!active) {
                    scene.videoShown = false;
                }
            }
            onLoaded: {
                item.source = Qt.binding(() => scene.video);
                item.playbackRate = Qt.binding(() => scene.videoRate);
                item.running = Qt.binding(() => scene.videoAllowed);
                item.failed.connect(() => {
                    scene.videoFailed = true;
                });
                item.shownChanged.connect(() => {
                    scene.videoShown = item.shown;
                });
            }
        }

        Image {
            objectName: "pictureImage"
            anchors.fill: parent
            // On the image itself: a property on the root that reads a sibling's status is evaluated
            // before the sibling exists, and its binding dies with a ReferenceError.
            readonly property bool ready: status === Image.Ready
            readonly property bool failed: status === Image.Error
            // Shown once it is really there: a missing or unsupported file paints nothing, so the
            // scene underneath is what the user sees. Invisible images never load, hence visible.
            visible: ready
            source: scene.picture
            fillMode: Image.PreserveAspectCrop
            asynchronous: false
            sourceSize.width: Math.ceil(width * scene.dpr)
            sourceSize.height: Math.ceil(height * scene.dpr)
            onReadyChanged: scene.pictureReady = ready
        }

    }
}
