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
  5. the package's own main.qml loads, resolves the scene and starts the settle.
"""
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
for name in ("main.qml", "AmbientScene.qml", "VideoLayer.qml"):
    src = PKG / "contents/ui" / name
    if src.exists():
        shutil.copy2(src, TMP / "contents/ui" / name)
motion = ROOT / "packages/common/Motion.qml"
if motion.exists():
    shutil.copy2(motion, TMP / "contents/ui/Motion.qml")
for aspect in ("16x9", "16x10", "portrait"):
    shutil.copy2(SVG / f"PlasmaFusion-light-{aspect}.svg", TMP / "contents/images")
    shutil.copy2(SVG / f"PlasmaFusion-dark-{aspect}.svg", TMP / "contents/images_dark")

import PySide6.QtCore as QtCore  # noqa: E402
from PySide6.QtCore import QMetaObject, QObject, QUrl  # noqa: E402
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
scene.setProperty("driftTime", 1.0)
QMetaObject.invokeMethod(scene, "applyDrift")
check(abs(float(scene.property("panX")) - 0.02 * 0.3802 * 1920) < 2,
      f"at one second the canvas has panned (panX={scene.property('panX')})")
check(float(scene.property("panY")) != 0 or float(scene.property("panX")) != 0,
      "the canvas is off centre while drifting")
check(abs(float(canvas.property("scale")) - (1.05 + 0.02 * (0.5 - 0.5 * 0.898))) < 0.003,
      "the breath has started")
scene.setProperty("onBattery", True)
QTest.qWait(80)
check(scene.property("drifting") is False, "the drift stops on battery power")
check(scene.property("panX") == 0 and scene.property("panY") == 0, "it returns to the centre")
check(abs(float(canvas.property("scale")) - 1.0) < 0.0001,
      "stopped, the canvas is exactly the static wallpaper's size")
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
import re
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
# the flag that hides the scene while a frame is on screen must not outlive the video: removing a
# playing video used to leave the desktop black until a restart
scene.setProperty("video", QUrl.fromLocalFile(str(clip)).toString())
QTest.qWait(80)
scene.setProperty("videoPlaying", True)
QTest.qWait(50)
scene.setProperty("video", QUrl())
QTest.qWait(120)
check(scene.property("videoPlaying") is False, "removing a playing video un-hides the scene")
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

# 5: animations off: play() starts nothing, and the first frame is the resting one
scene.setProperty("animate", False)
play()
QTest.qWait(120)
check(scene.property("animating") is False, "with animations off play() starts nothing")
check(scene.property("drifting") is False, "with animations off nothing drifts")
check(abs(float(scene.property("scale")) - 1.0) < 0.001, "with animations off the frame is at rest")
check(abs(float(scene.property("opacity")) - 1.0) < 0.001, "with animations off it stays opaque")

# 6: the wallpaper package's own main.qml loads, resolves the scene and plays it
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

shutil.rmtree(TMP, ignore_errors=True)
done()
