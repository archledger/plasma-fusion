#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""AmbientScene picks the picture and settles once: the packaged scene, or the user's image.

  QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \\
      python3 packages/wallpapers/org.plasmafusion.ambient/tests/ambient_test.py

Builds a throw-away package from the package's own QML plus the shared Motion block (the build
copies that in; a source checkout does not have it) and the six Dusk Ridge SVGs the build part
installs, then checks:

  0. a dark background colour selects the dark scene and a light one the light scene (each in its
     own process, because Kirigami reads the theme once per process);
  1. the scene image takes the variant and the aspect the screen has (16:9, 16:10, portrait);
  2. a picture the user chose is drawn above the scene, and the scene is out of the way;
  3. a picture that cannot be loaded stays invisible, so the scene underneath is what is shown,
     and no binding loop is reported;
  4. play() runs one bounded settle, never stacks, and with animations off starts nothing;
  5. the package's own main.qml loads, resolves the scene and starts the settle;
  3c. the drift's gates (battery, lock, a covering window, Reduce Motion), its ease out to the
      static wallpaper's exact pixels and its ramp back in, and the cover watch's window count;
  3e. the video's gates, and that a closed gate keeps the video's paused frame instead of the scene;
  4b. Still plays no settle, and choosing Still during one ends it at rest;
  5c. the settings page keeps its choices in cfg_Image, cfg_Video and cfg_Motion, which Plasma's
      dialog applies to the wallpaper being configured, and never writes the running wallpaper's
      configuration (after a switch from another wallpaper that is the other plugin's);
  6b. main.qml reads the lock state when it starts (a shell restarted while the session is locked
      kept playing behind the lock screen), and a later ActiveChanged still wins. This runs on a
      private session bus the test starts, with a stand-in org.freedesktop.ScreenSaver;
  6c. a screen saver that gives up the name and answers late does not overwrite the state its
      replacement gave (a second process plays the old owner);
  7. the Reduce Motion session check's instrumentation (tests/vsession/instrument.py) still
     applies to this package, and the instrumented scene loads and logs.
"""
import atexit
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
PKG = ROOT / "packages" / "wallpapers" / "org.plasmafusion.ambient"
SVG = ROOT / "generators" / "wallpapers" / "svg"
PALETTE = os.environ.get("PF_AMBIENT_PALETTE")

checks = 0
failures = []


def check(ok, message):
    global checks
    checks += 1
    print(("PASS " if ok else "FAIL ") + message)
    if not ok:
        failures.append(message)


def done():
    print(f"ambient_test: {checks - len(failures)}/{checks} checks passed")
    sys.exit(1 if failures else 0)


TMP = Path(tempfile.mkdtemp(prefix="pf-ambient-"))
HOME = TMP / "home"
(HOME / ".config").mkdir(parents=True, exist_ok=True)
os.environ["HOME"] = str(HOME)
os.environ["XDG_CONFIG_HOME"] = str(HOME / ".config")
for sub in ("contents/ui", "contents/images", "contents/images_dark"):
    (TMP / sub).mkdir(parents=True, exist_ok=True)
for name in ("main.qml", "AmbientScene.qml", "VideoLayer.qml", "CoverWatch.qml", "config.qml"):
    src = PKG / "contents/ui" / name
    if src.exists():
        shutil.copy2(src, TMP / "contents/ui" / name)
motion = ROOT / "packages/common/Motion.qml"
if motion.exists():
    shutil.copy2(motion, TMP / "contents/ui/Motion.qml")
for aspect in ("16x9", "16x10", "portrait"):
    shutil.copy2(SVG / f"PlasmaFusion-light-{aspect}.svg", TMP / "contents/images")
    shutil.copy2(SVG / f"PlasmaFusion-dark-{aspect}.svg", TMP / "contents/images_dark")

# A private session bus with nothing activated on it (the repository's test bus configuration), so
# the stand-in screen saver below is the only one, whatever session runs the test.
BUS_CONF = ROOT / "packages/kwin/tests/offscreen/session-bus.conf"
bus = subprocess.Popen(["dbus-daemon", f"--config-file={BUS_CONF}", "--nofork", "--print-address=1"],
                       stdout=subprocess.PIPE, text=True)
os.environ["DBUS_SESSION_BUS_ADDRESS"] = bus.stdout.readline().strip()
atexit.register(bus.terminate)

import PySide6.QtCore as QtCore  # noqa: E402
from PySide6.QtCore import ClassInfo, QMetaObject, QObject, QUrl, Slot  # noqa: E402
from PySide6.QtDBus import QDBusConnection, QDBusMessage  # noqa: E402
from PySide6.QtGui import QColor, QGuiApplication, QImage, QPalette  # noqa: E402
from PySide6.QtQuick import QQuickView  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402

qml_messages = []
QtCore.qInstallMessageHandler(lambda mode, context, message: qml_messages.append(message))

app = QGuiApplication(sys.argv)
if PALETTE:
    # Kirigami reads the theme from the application palette; set it before any QML loads.
    palette = app.palette()
    dark = PALETTE == "dark"
    for role in (QPalette.Window, QPalette.Base, QPalette.Button, QPalette.AlternateBase):
        palette.setColor(role, QColor("#0b0e13" if dark else "#efefef"))
    for role in (QPalette.WindowText, QPalette.Text, QPalette.ButtonText):
        palette.setColor(role, QColor("#f2f2f2" if dark else "#101318"))
    app.setPalette(palette)

view = QQuickView()
view.setResizeMode(QQuickView.SizeRootObjectToView)
view.setSource(QUrl.fromLocalFile(str(TMP / "contents/ui/AmbientScene.qml")))
if view.status() != QQuickView.Ready:
    print("FAIL AmbientScene.qml did not load: " + "; ".join(e.toString() for e in view.errors()))
    sys.exit(1)
scene = view.rootObject()
scene.setProperty("packageDir", str(TMP))
scene.setProperty("videoLayerAllowed", False)   # a MediaPlayer blocks inside a software QQuickView
canvas = scene.findChild(QObject, "canvas")
scene_image = scene.findChild(QObject, "sceneImage")
picture_image = scene.findChild(QObject, "pictureImage")
check(canvas is not None, "the canvas exists")
check(scene_image is not None, "the scene image exists")
check(picture_image is not None, "the picture image exists")


def show(width, height):
    view.resize(width, height)
    view.show()
    QTest.qWait(50)


def url_of(item):
    value = item.property("source")
    return value.toString() if hasattr(value, "toString") else str(value or "")


def resolved(width, height, dark, picture=""):
    """Show the scene at this size and return the scene file it picked."""
    show(width, height)
    scene.setProperty("dark", dark)
    scene.setProperty("picture", picture)
    QTest.qWait(80)
    return url_of(scene_image)


def play():
    QMetaObject.invokeMethod(scene, "play")


def wait_picture():
    """The picture loads off the main thread now; wait until it is ready or has failed."""
    for _ in range(40):
        if scene.property("pictureReady") or picture_image.property("failed"):
            return
        QTest.qWait(50)


# 0: the theme's background colour decides, in a process of its own
if PALETTE:
    show(1920, 1080)
    QTest.qWait(120)
    want = ("/images_dark/PlasmaFusion-dark-16x9.svg" if PALETTE == "dark"
            else "/images/PlasmaFusion-light-16x9.svg")
    got = url_of(scene_image)
    if got.endswith(want):
        print(f"PALETTE-{PALETTE.upper()}-OK {got.rsplit('/', 1)[-1]}")
        done()
    check(False, f"a {PALETTE} background selects {want.rsplit('/', 1)[-1]} (got {got.rsplit('/', 1)[-1]})")
    done()

for want, label in (("dark", "a dark background selects the dark scene"),
                    ("light", "a light background selects the light scene")):
    child = subprocess.run([sys.executable, str(Path(__file__).resolve())],
                           env=dict(os.environ, PF_AMBIENT_PALETTE=want),
                           capture_output=True, text=True, timeout=180)
    check(child.returncode == 0 and f"PALETTE-{want.upper()}-OK" in child.stdout,
          label + ("" if child.returncode == 0 else ": " + (child.stdout or child.stderr)[-300:]))

# 1: the packaged scene, variant and aspect
cases = [
    (1920, 1080, False, "PlasmaFusion-light-16x9.svg"),
    (1920, 1080, True, "PlasmaFusion-dark-16x9.svg"),
    (1920, 1200, False, "PlasmaFusion-light-16x10.svg"),
    (1920, 1200, True, "PlasmaFusion-dark-16x10.svg"),
    (1200, 1920, False, "PlasmaFusion-light-portrait.svg"),
    (1200, 1920, True, "PlasmaFusion-dark-portrait.svg"),
    (1600, 1200, False, "PlasmaFusion-light-16x10.svg"),
    (3840, 1080, False, "PlasmaFusion-light-16x9.svg"),
    (1080, 3840, False, "PlasmaFusion-light-portrait.svg"),
    (2560, 1080, False, "PlasmaFusion-light-16x9.svg"),    # 21:9 -> nearest is 16:9
    (5120, 1440, False, "PlasmaFusion-light-16x9.svg"),    # 32:9
    (1600, 1600, False, "PlasmaFusion-light-16x10.svg"),   # 1:1 -> 16:10 by the ratio rule
    (1280, 1024, False, "PlasmaFusion-light-16x10.svg"),   # 5:4
    (1024, 768, False, "PlasmaFusion-light-16x10.svg"),    # 4:3
]
for width, height, dark, want in cases:
    got = resolved(width, height, dark)
    check(got.endswith("/contents/images" + ("_dark" if dark else "") + "/" + want),
          f"{width}x{height} dark={dark} -> {want} (got {got.rsplit('/', 1)[-1]})")

# 1b: the aspect rule itself, including the zero guard a real window can reach while resizing
for w, h, want in [(0, 0, "16x9"), (-5, 10, "16x9"), (1600, 1600, "16x10"),
                   (3840, 1080, "16x9"), (1080, 3840, "portrait"), (1920, 1199, "16x10")]:
    check(scene.aspectName(w, h) == want, f"aspectName({w},{h}) -> {want} (got {scene.aspectName(w, h)})")

# 2: a picture the user chose is drawn above the scene, and the scene steps out of the way
picture = TMP / "chosen.png"
QImage(64, 64, QImage.Format_RGB32).save(str(picture))
resolved(1920, 1080, False, QUrl.fromLocalFile(str(picture)).toString())
wait_picture()
check(url_of(picture_image).endswith("/chosen.png"), "the chosen picture is the one asked for")
check(scene.property("pictureReady") is True, "a loaded picture is ready")
check(scene_image.property("visible") is False, "the scene is hidden under a loaded picture")

# 3: a picture that cannot load stays invisible; the scene underneath is what is shown
resolved(1920, 1080, False, QUrl.fromLocalFile(str(TMP / "gone.png")).toString())
wait_picture()
check(url_of(picture_image).endswith("/gone.png"), "the missing picture is still the request")
check(picture_image.property("failed") is True, "a picture that cannot load has failed")
check(scene_image.property("visible") is True, "the scene is shown instead")
check(not any("Binding loop" in m for m in qml_messages),
      "no binding loop" + ("" if not qml_messages else f": {qml_messages[-1][:140]}"))
check(not any("TypeError" in m or "ReferenceError" in m for m in qml_messages),
      "no dead bindings or references" + ("" if not qml_messages else f": {qml_messages[-1][:140]}"))

# 3b: A -> B -> missing -> A again: every request starts clean, so the last good picture comes back
a_pic = TMP / "first.png"
b_pic = TMP / "second.png"
QImage(32, 32, QImage.Format_RGB32).save(str(a_pic))
QImage(32, 32, QImage.Format_RGB32).fill(0xff336699)
QImage(32, 32, QImage.Format_RGB32).save(str(b_pic))
resolved(1920, 1080, False, QUrl.fromLocalFile(str(a_pic)).toString())
wait_picture()
check(scene.property("pictureReady") is True and url_of(picture_image).endswith("/first.png"),
      "the first picture loads")
resolved(1920, 1080, False, QUrl.fromLocalFile(str(b_pic)).toString())
wait_picture()
check(scene.property("pictureReady") is True and url_of(picture_image).endswith("/second.png"),
      "a second picture replaces it")
resolved(1920, 1080, False, QUrl.fromLocalFile(str(TMP / "gone.png")).toString())
wait_picture()
check(picture_image.property("failed") is True and scene_image.property("visible") is True,
      "a missing picture falls back")
resolved(1920, 1080, False, QUrl.fromLocalFile(str(a_pic)).toString())
wait_picture()
check(scene.property("pictureReady") is True and scene_image.property("visible") is False,
      "returning to a good picture clears the failed state")

# 3c: the drift — the gate, and the motion the gate produces. The drift itself is driven by the
# render loop, which the offscreen harness does not run, so the motion is checked by giving the
# component a time and asking it to place the canvas: that is the same function the loop calls.
check(scene.property("motion") == "always", "motion defaults to always")
check(scene.property("drifting") is True, "the drift runs by default")
def drift_at_rest():
    return (scene.property("panX") == 0 and scene.property("panY") == 0
            and float(canvas.property("scale")) == 1.0)


def wait_for(predicate, ms):
    for _ in range(ms // 50):
        if predicate():
            return True
        QTest.qWait(50)
    return predicate()


wait_for(lambda: float(scene.property("driftAmount")) == 1.0, 5000)
scene.setProperty("driftTime", 1.0)
QMetaObject.invokeMethod(scene, "applyDrift")
check(abs(float(scene.property("panX")) - 0.02 * 0.3802 * 1920) < 2,
      f"at one second the canvas has panned (panX={scene.property('panX')})")
check(float(scene.property("panY")) != 0 or float(scene.property("panX")) != 0,
      "the canvas is off centre while drifting")
check(abs(float(canvas.property("scale")) - (1.05 + 0.02 * (0.5 - 0.5 * 0.898))) < 0.003,
      "the breath has started")

check(abs(float(scene.property("driftAmount")) - 1.0) < 1e-9, "a running drift is fully applied")
scene.setProperty("onBattery", True)
QTest.qWait(80)
check(scene.property("drifting") is False, "the drift stops on battery power")
check(float(canvas.property("scale")) > 1.03 and 0 < float(scene.property("driftAmount")) < 1,
      f"it eases out instead of snapping (scale {float(canvas.property('scale')):.4f} after 80 ms)")
check(wait_for(drift_at_rest, 3000), "it returns to the centre once the ease ends")
check(float(canvas.property("scale")) == 1.0,
      "stopped, the canvas is exactly the static wallpaper's size")
scene.setProperty("onBattery", False)
QTest.qWait(80)
check(scene.property("drifting") is True, "mains power drifts again")
check(float(canvas.property("scale")) < 1.03,
      f"the drift ramps in instead of jumping to 1.05x (scale {float(canvas.property('scale')):.4f})")
check(wait_for(lambda: float(scene.property("driftAmount")) == 1.0, 4000), "the ramp reaches the full drift")
check(float(canvas.property("scale")) >= 1.05, "fully ramped, the canvas has its pan margin back")
# a pause interrupted half way resumes from where it is, without a jump in either direction
scene.setProperty("onBattery", True)
QTest.qWait(500)
half = float(scene.property("driftAmount"))
scene.setProperty("onBattery", False)
QTest.qWait(60)
check(0 < half < 1 and abs(float(scene.property("driftAmount")) - half) < 0.15,
      f"a resume mid-pause continues from {half:.2f} (now {float(scene.property('driftAmount')):.2f})")
wait_for(lambda: float(scene.property("driftAmount")) == 1.0, 4000)
# the desktop cannot be seen: locked, or covered by a maximized / full-screen window
for gate in ("locked", "covered"):
    scene.setProperty(gate, True)
    check(scene.property("drifting") is False, f"the drift pauses while {gate}")
    check(wait_for(drift_at_rest, 3000), f"{gate}, it comes to the exact rest")
    scene.setProperty(gate, False)
    check(scene.property("drifting") is True, f"no longer {gate}, it drifts again")
    wait_for(lambda: float(scene.property("driftAmount")) == 1.0, 4000)
# Reduce Motion while drifting: at rest at once, not eased
scene.setProperty("animate", False)
check(drift_at_rest() and float(scene.property("driftAmount")) == 0,
      "Reduce Motion puts the drift at the exact rest immediately")
QTest.qWait(300)
check(drift_at_rest(), "and it stays there")
scene.setProperty("animate", True)
wait_for(lambda: float(scene.property("driftAmount")) == 1.0, 4000)
scene.setProperty("onBattery", False)
for setting in ("appearance", "off"):
    scene.setProperty("motion", setting)
    QTest.qWait(80)
    check(scene.property("drifting") is False, f"motion '{setting}' does not drift")
scene.setProperty("motion", "always")
QTest.qWait(80)
check(scene.property("drifting") is True, "motion 'always' drifts again")

# 3d: the picker and FusionBackdrop must accept the same picture types, or a picture shows on the
# desktop while the glass surfaces silently fall back to the theme's wallpaper
picker = (PKG / "contents/ui/config.qml").read_text()
backdrop = (ROOT / "packages/common/FusionBackdrop.qml").read_text()
canonical = ["png", "jpg", "jpeg", "webp", "avif", "jxl", "svg", "svgz", "bmp"]
missing_picker = [e for e in canonical if "*." + e not in picker]
check(not missing_picker, f"the picker offers the documented set (missing {missing_picker})")
# the regex in FusionBackdrop lists the same extensions, with jpe?g and svgz? covering two spellings
regex_line = next((l for l in backdrop.splitlines() if "jpe?g" in l), "")
inner = regex_line.split("(", 1)[1].split(")", 1)[0] if "(" in regex_line else ""
covered = set()
for alt in inner.split("|"):
    covered.add(alt.replace("?", ""))
    if alt == "jpe?g":
        covered.update({"jpg", "jpeg"})
    if alt == "svgz?":
        covered.add("svg")
missing_backdrop = [e for e in canonical if e not in covered]
check(not missing_backdrop,
      f"FusionBackdrop accepts every type the picker offers (missing {missing_backdrop})")

# 3e: the video gate and its fallback. A decoder's own error cannot be provoked reliably offscreen
# (and a missing Qt Multimedia module fails at import instead), so the failure is fed in as the layer
# would report it; the real decode error is checked on the device.
scene.setProperty("picture", "")
QTest.qWait(100)
check(scene.property("videoAllowed") is False, "no video means nothing to play")
clip = TMP / "clip.webm"
clip.write_bytes(b"not a video")
scene.setProperty("video", QUrl.fromLocalFile(str(clip)).toString())
scene.setProperty("videoFailed", False)
check(scene.property("videoAllowed") is True, "a video with every gate open may play")
scene.setProperty("locked", True)
check(scene.property("videoAllowed") is False, "a locked session never plays the video")
scene.setProperty("locked", False)
scene.setProperty("covered", True)
check(scene.property("videoAllowed") is False, "a covered desktop never plays the video")
scene.setProperty("covered", False)
scene.setProperty("onBattery", True)
check(scene.property("videoAllowed") is False, "battery power stops the video")
scene.setProperty("onBattery", False)
scene.setProperty("animate", False)
check(scene.property("videoAllowed") is False, "Reduce Motion stops the video")
scene.setProperty("animate", True)
scene.setProperty("videoFailed", True)
check(scene.property("videoAllowed") is False, "a failed video stays off")
check(scene_image.property("visible") is True, "the scene is what is shown instead")
scene.setProperty("video", QUrl())
QTest.qWait(100)
check(scene.property("videoFailed") is False, "clearing the video clears the failure")
# A gate pauses the video on its frame; it never swaps the user's video for the packaged scene.
# Reduce Motion at login (Kirigami's duration factor 0 when plasmashell starts) used to show Dusk
# Ridge for the whole session, and so did battery power. The layer reports a frame as it would.
scene.setProperty("video", QUrl.fromLocalFile(str(clip)).toString())
QTest.qWait(80)
scene.setProperty("videoShown", True)
QTest.qWait(50)
check(scene_image.property("visible") is False, "a video frame on screen hides the scene")
for gate, closed, opened in (("animate", False, True), ("onBattery", True, False),
                             ("covered", True, False), ("locked", True, False)):
    scene.setProperty(gate, closed)
    QTest.qWait(50)
    check(scene.property("videoAllowed") is False and scene.property("videoShown") is True
          and scene_image.property("visible") is False,
          f"{gate}={closed} pauses the video on its frame, the scene stays hidden")
    scene.setProperty(gate, opened)
    QTest.qWait(50)
# the flag that hides the scene while a frame is on screen must not outlive the video: removing a
# playing video used to leave the desktop black until a restart
scene.setProperty("video", QUrl())
QTest.qWait(120)
check(scene.property("videoShown") is False, "removing a shown video un-hides the scene")
check(scene_image.property("visible") is True, "the scene is back")

# 4: the settle — at rest on load, one bounded cycle, never stacked
scene.setProperty("picture", "")
show(1920, 1080)
QTest.qWait(2600)   # let the settle started above finish first
check(scene.property("animating") is False, "at load nothing animates")
check(abs(float(scene.property("scale")) - 1.0) < 0.001, "at load the scene is at rest")
play()
QTest.qWait(60)
check(scene.property("animating") is True, "play() starts the settle")
check(float(scene.property("scale")) > 1.0, "the settle starts pushed in, not at rest")
QTest.qWait(2400)
check(scene.property("animating") is False, "the settle ends after one cycle")
check(abs(float(scene.property("scale")) - 1.0) < 0.001, "the settle ends at rest")
check(abs(float(scene.property("opacity")) - 1.0) < 0.001, "the settle ends fully opaque")
play()
play()
play()
play()
play()
QTest.qWait(2600)
check(scene.property("animating") is False, "five play() calls do not stack or loop")
# a picture change in the middle of a settle restarts it and still ends at rest
play()
QTest.qWait(200)
scene.setProperty("picture", QUrl.fromLocalFile(str(b_pic)).toString())
QTest.qWait(2600)
check(scene.property("animating") is False and abs(float(scene.property("scale")) - 1.0) < 0.001,
      "a picture change mid-settle still ends at rest")

# 4b: Still is still: no settle at login, unlock or a picture change (the docs promise "neither"),
# and choosing Still while a settle runs ends it at rest. The other two settings keep the settle.
scene.setProperty("motion", "off")
play()
QTest.qWait(60)
check(scene.property("animating") is False, "with Still, play() starts no settle")
check(abs(float(scene.property("scale")) - 1.0) < 0.001 and abs(float(scene.property("opacity")) - 1.0) < 0.001,
      "with Still the scene is at rest and opaque")
scene.setProperty("motion", "appearance")
play()
QTest.qWait(60)
check(scene.property("animating") is True, "'Only when the desktop appears' still settles")
scene.setProperty("motion", "off")
QTest.qWait(60)
check(scene.property("animating") is False and abs(float(scene.property("scale")) - 1.0) < 0.001
      and abs(float(scene.property("opacity")) - 1.0) < 0.001,
      "choosing Still during a settle ends it at rest")
scene.setProperty("motion", "always")

# 5: animations off: play() starts nothing, and the first frame is the resting one
scene.setProperty("animate", False)
play()
QTest.qWait(120)
check(scene.property("animating") is False, "with animations off play() starts nothing")
check(scene.property("drifting") is False, "with animations off nothing drifts")
check(abs(float(scene.property("scale")) - 1.0) < 0.001, "with animations off the frame is at rest")
check(abs(float(scene.property("opacity")) - 1.0) < 0.001, "with animations off it stays opaque")

# 5b: the cover watch counts maximized and full-screen windows, and "Show desktop" is not covered.
# Its own task manager model is replaced by a ListModel with the same roles.
harness = TMP / "contents/ui/CoverHarness.qml"
harness.write_text("""import QtQuick
CoverWatch {
    windows: ListModel {
        id: fake
        dynamicRoles: true
    }
    Component.onCompleted: {
        addWindow(false);
        addWindow(false);
    }
    function setWindow(i, maximized, fullScreen) {
        fake.setProperty(i, "IsMaximized", maximized);
        fake.setProperty(i, "IsFullScreen", fullScreen);
    }
    function addWindow(maximized) {
        fake.append({ IsMaximized: maximized, IsFullScreen: false, Geometry: Qt.rect(0, 0, 0, 0) });
    }
    function removeLast() { fake.remove(fake.count - 1); }
    function place(i, x, y, w, h) { fake.setProperty(i, "Geometry", Qt.rect(x, y, w, h)); }
}
""")
cover_view = QQuickView()
cover_view.setSource(QUrl.fromLocalFile(str(harness)))
check(cover_view.status() == QQuickView.Ready,
      "CoverWatch.qml loads" + ("" if cover_view.status() == QQuickView.Ready
                                else ": " + "; ".join(e.toString() for e in cover_view.errors())))
cw = cover_view.rootObject()
if cw is not None:
    QTest.qWait(50)
    check(cw.property("coveringWindows") == 0 and cw.property("covered") is False,
          "no maximized window: not covered")
    cw.setWindow(0, True, False)
    QTest.qWait(50)
    check(cw.property("coveringWindows") == 1 and cw.property("covered") is True,
          "a maximized window covers the desktop")
    cw.setWindow(1, False, True)
    QTest.qWait(50)
    check(cw.property("coveringWindows") == 2, "a full-screen window counts too")
    cw.setWindow(0, False, False)
    cw.setWindow(1, False, False)
    QTest.qWait(50)
    check(cw.property("covered") is False, "restored windows uncover it")
    cw.addWindow(True)
    QTest.qWait(50)
    check(cw.property("covered") is True, "a new maximized window covers it")
    cw.removeLast()
    QTest.qWait(50)
    check(cw.property("covered") is False, "closing it uncovers it")

    # The filtered model reports global frame coordinates. This output is left of the primary.
    cw.setProperty("workArea", QtCore.QRectF(-1440, 34, 1440, 866))
    cw.setProperty("trackTiles", True)

    def rate(expected, message):
        QTest.qWait(220)
        check(cw.property("videoRate") == expected and cw.property("covered") is False, message)

    cw.place(0, -1440, 34, 716, 866)
    cw.place(1, -716, 34, 716, 866)
    rate(0.25, "two tiles with the default gap keep video moving at quarter speed")
    cw.place(1, -800, 34, 716, 866)
    rate(1, "overlap and an exposed edge restore normal playback")
    cw.place(1, -700, 34, 700, 866)
    rate(1, "a wide gap stays at normal speed")
    cw.place(1, 724, 34, 716, 866)
    rate(1, "another output cannot complete this layout")
    cw.place(1, -716, 34, 716, 429)
    cw.addWindow(False)
    cw.place(2, -716, 471, 716, 429)
    rate(0.25, "a second Dwindle split still fills the work area")
    cw.setProperty("showingDesktop", True)
    rate(1, "Show Desktop restores normal playback")
    cw.setProperty("showingDesktop", False)
    rate(0.25, "leaving Show Desktop restores the tiled rate")
    cw.removeLast()
    rate(1, "losing one filtered row exposes the desktop")
    cw.place(0, -1440, 34, 720, 866)
    cw.place(1, -720, 34, 720, 866)
    rate(0.25, "gapless halves keep motion for potentially transparent windows")
    cw.place(1, -721, 34, 720, 866)
    rate(1, "equal total area cannot hide a one-pixel hole and overlap")
    cw.place(1, -720, 34, 720, 866)
    rate(0.25, "restoring the tile restores the reduced rate")
    cw.setProperty("workArea", QtCore.QRectF(-1440, 0, 1440, 900))
    rate(1, "a panel disappearing exposes the desktop")
    # Fedora 45 at 4/3 scale: Plasma subtracts the dodging dock, KWin tiles behind it.
    cw.setProperty("workArea", QtCore.QRectF(0, 34, 1440, 762))
    cw.place(0, 0, 34, 715, 866)
    cw.place(1, 724, 34, 715, 866)
    rate(0.25, "rounded tile edges cover the work area through the auto-hiding dock")
    cw.place(0, 0, 34, 715, 762)
    rate(1, "a shorter tile exposes the wallpaper behind the dodging dock")
    cw.place(0, 0, 34, 715, 866)
    cw.place(1, 724, 34, 710, 866)
    rate(1, "a visible strip at the outer edge keeps normal speed")
    cw.place(1, 724, 34, 715, 429)
    cw.addWindow(False)
    cw.place(2, 724, 471, 715, 428)
    rate(0.25, "rounded horizontal and exact vertical gaps can coexist")
    cw.place(0, 0, 34, 715, 429)
    cw.place(2, 723, 471, 717, 429)
    cw.addWindow(False)
    cw.place(3, 0, 471, 715, 429)
    rate(0.25, "parallel rows with different rounded gaps match their own neighbors")
    cw.removeLast()
    cw.setProperty("workArea", QtCore.QRectF(0, 34, 1440, 866))
    cw.place(0, 0, 34, 715, 866)
    cw.place(1, 724, 34, 716, 429)
    rate(0.25, "one tall tile faces both a nine and an eight pixel gap")
    cw.place(1, 725, 34, 715, 429)
    rate(1, "one ten pixel gap exposes the desktop")
    cw.place(1, 715, 34, 725, 429)
    cw.place(2, 716, 471, 724, 429)
    rate(0.25, "flush and one pixel seams can share an edge")
    cw.place(1, 714, 34, 726, 429)
    rate(1, "one overlapping segment rules out a tiled layout")
    cw.place(0, 725, 34, 715, 866)
    cw.place(1, 0, 34, 718, 429)
    cw.place(2, 0, 471, 716, 429)
    rate(0.25, "a tall right tile faces seven and nine pixel gaps")
    cw.place(0, 0, 34, 1440, 429)
    cw.place(1, 0, 470, 716, 430)
    cw.place(2, 724, 472, 716, 428)
    rate(0.25, "a wide top tile faces seven and nine pixel gaps")
    cw.place(0, 0, 471, 1440, 429)
    cw.place(1, 0, 34, 716, 428)
    cw.place(2, 724, 34, 716, 430)
    rate(0.25, "a wide bottom tile faces nine and seven pixel gaps")
    cw.place(2, 724, 34, 714, 430)
    rate(1, "a two pixel strip beside a split tile remains visible")
    grid = [(0, 0, 716, 446), (0, 454, 716, 446),
            (724, 0, 716, 448), (724, 456, 716, 444)]
    cw.addWindow(False)
    cw.setProperty("workArea", QtCore.QRectF(0, 0, 1440, 900))
    for i, frame in enumerate(grid):
        cw.place(i, *frame)
    rate(0.25, "staggered horizontal seams meet the same vertical gap")
    cw.setProperty("workArea", QtCore.QRectF(0, 0, 900, 1440))
    for i, (x, y, w, h) in enumerate(grid):
        cw.place(i, y, x, h, w)
    rate(0.25, "staggered vertical seams meet the same horizontal gap")
    cw.setProperty("workArea", QtCore.QRectF(0, 0, 900, 900))
    cw.place(0, 0, 0, 446, 446)
    cw.place(1, 454, 0, 446, 448)
    cw.place(2, 0, 454, 448, 446)
    cw.place(3, 456, 456, 444, 444)
    rate(0.25, "four eight pixel seams can cross with offsets on both axes")
    cw.place(3, 456, 458, 444, 442)
    rate(1, "a ten pixel gap below the top right tile is still exposed")
    cw.place(3, 458, 456, 442, 444)
    rate(1, "a ten pixel gap beside the bottom left tile is still exposed")
    cw.place(1, 454, 0, 446, 444)
    cw.place(3, 456, 452, 444, 448)
    rate(0.25, "the two splits can shift in opposite directions")
    cw.place(2, 0, 456, 448, 444)
    rate(1, "opposite offsets cannot hide a ten pixel gap on the left")
    cw.place(0, 0, 0, 520, 330)
    cw.place(1, 528, 0, 372, 520)
    cw.place(2, 0, 338, 330, 562)
    cw.place(3, 338, 528, 562, 372)
    rate(1, "four eight pixel seams around an open center do not cross")
    flush = [(0, 0, 440, 440), (440, 0, 460, 441),
             (0, 441, 434, 459), (441, 442, 459, 458)]
    for i, frame in enumerate(flush):
        cw.place(i, *frame)
    rate(0.25, "a flush seam meets a seven pixel seam at a single point")
    cw.place(1, 439, 0, 461, 441)
    rate(1, "a one pixel overlap at the flush seam remains invalid")
    for i, (x, y, w, h) in enumerate(flush):
        cw.place(i, y, x, h, w)
    rate(0.25, "a horizontal flush seam can also meet a spaced seam")
    cw.place(3, 442, 444, 458, 456)
    rate(1, "a flush crossing cannot excuse a ten pixel gap")
    cw.place(3, 442, 441, 456, 459)
    rate(1, "a flush crossing cannot hide an exposed outer strip")
    cw.setProperty("workArea", QtCore.QRectF(0, 0, 2348, 1440))
    for i, (x, y, w, h) in enumerate(grid):
        cw.place(i, y, x, h, w)
        cw.addWindow(False)
        cw.place(i + 4, 908 + x, y, w, h if not y else 1440 - y)
    rate(0.25, "two grids can stagger their seams in different directions")
    cw.place(7, 1632, 458, 716, 982)
    rate(1, "a ten pixel gap in one grid stays exposed")
    for _ in range(5):
        cw.removeLast()
    cw.removeLast()
    cw.place(0, -1440, 34, 720, 866)
    cw.place(1, -720, 34, 720, 866)

# 5c: the settings page. Plasma 6.8's ConfigurationContainmentAppearance.qml gives the page the
# RUNNING wallpaper's configuration as wallpaperConfiguration and, on Apply, copies the page's cfg_*
# properties into the configuration of the plugin chosen in the dialog. After switching from the
# stock image wallpaper the running one is org.kde.image's, so a page writing there lost every choice
# on the first Apply (and changed the image wallpaper's picture meanwhile).
page_harness = TMP / "contents/ui/ConfigHarness.qml"
page_harness.write_text("""import QtQuick
Item {
    id: harness
    width: 600; height: 500
    // The running wallpaper's configuration (org.kde.image's, before Apply), as the dialog injects it.
    property var running: ({ Image: "file:///usr/share/wallpapers/Next/", writeConfig: function () { harness.written = true; } })
    property bool written: false
    property Item page: pageLoader.item
    Loader {
        id: pageLoader
        anchors.fill: parent
        Component.onCompleted: setSource("config.qml", { wallpaperConfiguration: harness.running, cfg_Image: "",
                                                         cfg_Video: "", cfg_Motion: "always" })
    }
    // Clicks the control showing this text (the untranslated text: no catalogue is loaded here).
    function click(text) {
        const stack = [pageLoader.item];
        while (stack.length > 0) {
            const item = stack.pop();
            if (item.text === text && typeof item.clicked === "function") {
                item.clicked();
                return true;
            }
            for (let i = 0; i < item.children.length; ++i) {
                stack.push(item.children[i]);
            }
        }
        return false;
    }
}
""")
# plasmashell gives its QML KLocalizedContext's i18nd; the stand-in returns the text untranslated.
class Localized(QObject):
    @Slot(str, str, result=str)
    def i18nd(self, domain, text):
        return text


localized = Localized()
page_view = QQuickView()
page_view.rootContext().setContextObject(localized)
page_view.setSource(QUrl.fromLocalFile(str(page_harness)))
QTest.qWait(100)
page_root = page_view.rootObject()
page = page_root.property("page") if page_root is not None else None
check(page is not None, "the settings page loads" + ("" if page is not None else ": " + "; ".join(
    e.toString() for e in page_view.errors()) + " " + "; ".join(qml_messages[-3:])))
if page is not None:
    check(page.property("cfg_Motion") == "always" and page.property("cfg_Image") == "" and page.property("cfg_Video") == "",
          "the page declares cfg_Motion, cfg_Image and cfg_Video for the dialog")
    clicked = page_root.click("Still")
    QTest.qWait(50)
    check(clicked and page.property("cfg_Motion") == "off", "Still is kept in cfg_Motion until Apply")
    page_root.click("Only when the desktop appears")
    QTest.qWait(50)
    check(page.property("cfg_Motion") == "appearance", "and so is 'Only when the desktop appears'")
    page_root.click("Plasma Fusion scene")
    page_root.click("No video")
    QTest.qWait(50)
    check(page_root.property("written") is False, "the running wallpaper's configuration is never written")

# 6: the wallpaper package's own main.qml loads, resolves the scene and plays it. A stand-in screen
# saver on the private bus says the session is locked, as after a shell restart behind the lock.
@ClassInfo({"D-Bus Interface": "org.freedesktop.ScreenSaver"})
class ScreenSaver(QObject):
    active = True
    asked = 0

    @Slot(result=bool)
    def GetActive(self):
        ScreenSaver.asked += 1
        return ScreenSaver.active


session_bus = QDBusConnection.sessionBus()
saver = ScreenSaver()
check(session_bus.registerObject("/ScreenSaver", saver, QDBusConnection.ExportAllSlots)
      and session_bus.registerService("org.freedesktop.ScreenSaver"),
      "the stand-in screen saver is on the private bus")


def active_changed(active):
    ScreenSaver.active = active
    message = QDBusMessage.createSignal("/ScreenSaver", "org.freedesktop.ScreenSaver", "ActiveChanged")
    message.setArguments([active])
    session_bus.send(message)


wall = QQuickView()
wall.setResizeMode(QQuickView.SizeRootObjectToView)
wall.setSource(QUrl.fromLocalFile(str(TMP / "contents/ui/main.qml")))
QTest.qWait(200)
check(wall.status() == QQuickView.Ready,
      "main.qml loads" + ("" if wall.status() == QQuickView.Ready
                          else ": " + "; ".join(e.toString() for e in wall.errors())))
root = wall.rootObject()
child = root.findChild(QObject, "ambientScene") if root is not None else None
check(child is not None, "main.qml holds an AmbientScene")
if child is not None:
    child_scene = child.findChild(QObject, "sceneImage")
    check(child_scene is not None and url_of(child_scene).endswith("PlasmaFusion-light-16x9.svg"),
          "the wallpaper starts on the packaged scene at the view's aspect")
    check(child.property("animating") is True, "loading the wallpaper starts the settle")
    watch = root.findChild(QObject, "coverWatch")
    watch_item = watch.property("item") if watch is not None else None
    check(watch_item is not None, "main.qml loads the cover watch")
    if watch_item is not None:
        watch_item.setProperty("coveringWindows", 1)
        QTest.qWait(50)
        check(child.property("covered") is True and child.property("drifting") is False,
              "a covering window reaches the scene and pauses the drift")
        watch_item.setProperty("coveringWindows", 0)
        QTest.qWait(50)
        check(child.property("covered") is False, "and uncovering it reaches the scene too")
    # 6b: started while the session is locked, the wallpaper knows it without waiting for a signal
    check(wait_for(lambda: child.property("locked") is True, 2000),
          "a wallpaper started while the session is locked reads it as locked")
    check(child.property("videoAllowed") is False and child.property("drifting") is False,
          "and neither the video nor the drift may run behind the lock screen")
    active_changed(False)
    check(wait_for(lambda: child.property("locked") is False, 2000), "unlocking reaches it")
    if watch_item is not None and cw is not None:
        child.setProperty("videoLayerAllowed", False)
        watch_item.setProperty("windows", cw.property("windows"))
        watch_item.setProperty("workArea", QtCore.QRectF(-1440, 34, 1440, 866))
        check(watch_item.property("trackTiles") is False, "static scenes ignore tile geometry")
        child.setProperty("video", QUrl.fromLocalFile(str(clip)))
        check(wait_for(lambda: child.property("videoRate") == 0.25, 1000)
              and child.property("videoAllowed") is True, "the tiled scene keeps video running")
        child.setProperty("video", QUrl())
        check(child.property("videoRate") == 1 and watch_item.property("trackTiles") is False,
              "removing the video clears the tiled rate and stops tracking")
    active_changed(True)
    check(wait_for(lambda: child.property("locked") is True, 2000), "and locking again")
    active_changed(False)
    wait_for(lambda: child.property("locked") is False, 2000)
    # 6c: the screen saver is replaced while the wallpaper's question to the old one is unanswered.
    # The old owner (another process) gives up the name when asked, stays on the bus and answers
    # "locked" late; the new owner (this process) answers "unlocked". The late answer is about a
    # registration that is gone and must not win. The old answer is held until the new owner has
    # answered and the wallpaper is unlocked (a handshake through a file, not a delay, so the order
    # does not depend on the machine's load). After its answer has gone out, the old owner calls
    # this process: messages from one connection arrive in order, so once that call is here the
    # late answer has been delivered and handled.
    @ClassInfo({"D-Bus Interface": "org.plasmafusion.Test"})
    class OldOwnerDone(QObject):
        answered = False

        @Slot()
        def Answered(self):
            OldOwnerDone.answered = True

    old_done = OldOwnerDone()
    session_bus.registerObject("/OldOwnerDone", old_done, QDBusConnection.ExportAllSlots)
    session_bus.unregisterService("org.freedesktop.ScreenSaver")
    old_owner = subprocess.Popen([sys.executable, "-c", """
import os, sys, time
from PySide6.QtCore import ClassInfo, QCoreApplication, QObject, QTimer, Slot
from PySide6.QtDBus import QDBusConnection, QDBusMessage
app = QCoreApplication(sys.argv)
bus = QDBusConnection.sessionBus()
@ClassInfo({"D-Bus Interface": "org.freedesktop.ScreenSaver"})
class Old(QObject):
    @Slot(result=bool)
    def GetActive(self):
        open(sys.argv[1], "w").close()
        bus.unregisterService("org.freedesktop.ScreenSaver")
        deadline = time.monotonic() + 20
        while not os.path.exists(sys.argv[2]) and time.monotonic() < deadline:
            time.sleep(0.02)
        QTimer.singleShot(0, tell)
        return True
def tell():
    # Runs after the answer above was sent.
    bus.call(QDBusMessage.createMethodCall(sys.argv[3], "/OldOwnerDone", "org.plasmafusion.Test", "Answered"))
old = Old()
bus.registerObject("/ScreenSaver", old, QDBusConnection.ExportAllSlots)
bus.registerService("org.freedesktop.ScreenSaver")
app.exec()
""", str(TMP / "old-owner-asked"), str(TMP / "old-owner-release"), session_bus.baseService()])
    def owned():
        ask = QDBusMessage.createMethodCall("org.freedesktop.DBus", "/org/freedesktop/DBus",
                                            "org.freedesktop.DBus", "NameHasOwner")
        ask.setArguments(["org.freedesktop.ScreenSaver"])
        reply = session_bus.call(ask)
        return bool(reply.arguments()) and reply.arguments()[0] is True

    # It lets go of the name as soon as the wallpaper asks it; then this process takes it back.
    check(wait_for(lambda: (TMP / "old-owner-asked").exists(), 5000),
          "the wallpaper asks a screen saver that takes the name")
    released = wait_for(lambda: not owned(), 5000)
    ScreenSaver.active = False
    asked_before = ScreenSaver.asked
    session_bus.registerService("org.freedesktop.ScreenSaver")
    check(released and wait_for(lambda: ScreenSaver.asked > asked_before and child.property("locked") is False, 5000),
          "the new screen saver is asked and its answer unlocks the wallpaper")
    (TMP / "old-owner-release").touch()
    answered = wait_for(lambda: OldOwnerDone.answered, 5000)
    QTest.qWait(100)
    check(answered, "the screen saver that gave up the name has answered")
    check(child.property("locked") is False,
          "a late answer from a screen saver that gave up the name does not overwrite the new one's")
    old_owner.terminate()
    old_owner.wait(5)

# 7: the Reduce Motion session check (tests/vsession/, #275) runs an instrumented copy of the
# package: instrument.py's anchors must still be in this QML, and the instrumented scene must load
# and log what reaches it, or that check breaks only when someone next runs it in a session.
INST = Path(tempfile.mkdtemp(prefix="pf-ambient-inst-")) / "org.plasmafusion.ambient"
patched = subprocess.run(
    [sys.executable, str(PKG / "tests/vsession/instrument.py"), str(TMP), str(INST)],
    capture_output=True, text=True)
check(patched.returncode == 0, "the session check's instrumentation applies to this package"
      + ("" if patched.returncode == 0 else ": " + (patched.stderr or patched.stdout).strip()[-160:]))
inside = TMP / "contents/instrumented"
refused = subprocess.run(
    [sys.executable, str(PKG / "tests/vsession/instrument.py"), str(TMP), str(inside)],
    capture_output=True, text=True)
check(refused.returncode != 0 and not inside.exists(),
      "instrument.py refuses a copy inside the package it instruments")
inst_view = QQuickView()
inst_view.setResizeMode(QQuickView.SizeRootObjectToView)
inst_view.setSource(QUrl.fromLocalFile(str(INST / "contents/ui/AmbientScene.qml")))
check(inst_view.status() == QQuickView.Ready, "the instrumented scene loads" + (
    "" if inst_view.status() == QQuickView.Ready else ": " + "; ".join(e.toString() for e in inst_view.errors())))
if inst_view.status() == QQuickView.Ready:
    inst = inst_view.rootObject()
    inst.setProperty("packageDir", str(INST))
    inst.setProperty("videoLayerAllowed", False)
    inst_view.resize(640, 400)
    inst_view.show()
    first = len(qml_messages)
    inst.setProperty("animate", False)
    check(wait_for(lambda: any("PFDBG" in m and " animate false" in m for m in qml_messages[first:]), 2000),
          "the instrumented scene logs the change of animate")
    check(wait_for(lambda: any("PFDBG" in m and " beat unit " in m for m in qml_messages[first:]), 3000),
          "and its heartbeat")
    inst_view.close()
shutil.rmtree(INST.parent, ignore_errors=True)

# main.qml's own configuration bindings report a null configuration here (this harness has no
# containment to hand one over), so the whole-run check covers the scene and the cover watch.
bad = [m for m in qml_messages if ("AmbientScene.qml" in m or "CoverWatch.qml" in m)
       and ("TypeError" in m or "ReferenceError" in m or "Binding loop" in m)]
check(not bad, "no dead bindings, references or binding loops in the scene or the cover watch"
      + ("" if not bad else f": {bad[-1][:160]}"))

shutil.rmtree(TMP, ignore_errors=True)
done()
