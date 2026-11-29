#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""AmbientScene picks the picture and settles once: the packaged scene, or the user's image.

  QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \\
      python3 packages/wallpapers/org.plasmafusion.ambient/tests/ambient_test.py

Builds a throw-away package from the package's own QML plus the shared Motion block (the build
copies that in; a source checkout does not have it) and the six Dusk Ridge SVGs the build part
installs, then checks:

  1. the scene image takes the light or dark variant the style asks for, in the aspect the screen
     has (16:9, 16:10, portrait), and the package's own main.qml loads and starts the settle;
  2. a picture the user chose is drawn above the scene once it has loaded;
  3. a picture that cannot be loaded stays invisible, so the scene underneath is what is shown,
     and no binding loop is reported;
  4. play() runs one bounded settle, never stacks, and with animations off starts nothing.
"""
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
PKG = ROOT / "packages" / "wallpapers" / "org.plasmafusion.ambient"
SVG = ROOT / "generators" / "wallpapers" / "svg"

checks = 0
failures = []


def check(ok, message):
    global checks
    checks += 1
    print(("PASS " if ok else "FAIL ") + message)
    if not ok:
        failures.append(message)


TMP = Path(tempfile.mkdtemp(prefix="pf-ambient-"))
HOME = TMP / "home"
(HOME / ".config").mkdir(parents=True, exist_ok=True)
import os
os.environ["HOME"] = str(HOME)
os.environ["XDG_CONFIG_HOME"] = str(HOME / ".config")
for sub in ("contents/ui", "contents/images", "contents/images_dark"):
    (TMP / sub).mkdir(parents=True, exist_ok=True)
for name in ("main.qml", "AmbientScene.qml"):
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
from PySide6.QtGui import QGuiApplication, QImage  # noqa: E402
from PySide6.QtQuick import QQuickView  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402

qml_messages = []
QtCore.qInstallMessageHandler(lambda mode, context, message: qml_messages.append(message))

app = QGuiApplication(sys.argv)
view = QQuickView()
view.setResizeMode(QQuickView.SizeRootObjectToView)
view.setSource(QUrl.fromLocalFile(str(TMP / "contents/ui/AmbientScene.qml")))
if view.status() != QQuickView.Ready:
    print("FAIL AmbientScene.qml did not load: " + "; ".join(e.toString() for e in view.errors()))
    sys.exit(1)
scene = view.rootObject()
scene.setProperty("packageDir", str(TMP))
scene_image = scene.findChild(QObject, "sceneImage")
picture_image = scene.findChild(QObject, "pictureImage")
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


# 0: the Plasma style's name decides light or dark, the way the static wallpaper follows it.
# A fresh view per style: an explicit `dark` would release the binding the style feeds.
def fresh_scene_source():
    fresh = QQuickView()
    fresh.setResizeMode(QQuickView.SizeRootObjectToView)
    fresh.setSource(QUrl.fromLocalFile(str(TMP / "contents/ui/AmbientScene.qml")))
    fresh.resize(1920, 1080)
    fresh.show()
    fresh.rootObject().setProperty("packageDir", str(TMP))
    QTest.qWait(120)
    return url_of(fresh.rootObject().findChild(QObject, "sceneImage"))

(HOME / ".config/plasmarc").write_text("[Theme]\nname=plasma-fusion-dark\n")
check(fresh_scene_source().endswith("/images_dark/PlasmaFusion-dark-16x9.svg"),
      "a dark Plasma style selects the dark scene")
(HOME / ".config/plasmarc").write_text("[Theme]\nname=plasma-fusion-light\n")
check(fresh_scene_source().endswith("/images/PlasmaFusion-light-16x9.svg"),
      "a light Plasma style selects the light scene")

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
]
for width, height, dark, want in cases:
    got = resolved(width, height, dark)
    check(got.endswith("/contents/images" + ("_dark" if dark else "") + "/" + want),
          f"{width}x{height} dark={dark} -> {want} (got {got.rsplit('/', 1)[-1]})")

# 2: a picture the user chose is drawn above the scene, once it has loaded
picture = TMP / "chosen.png"
QImage(64, 64, QImage.Format_RGB32).save(str(picture))
resolved(1920, 1080, False, QUrl.fromLocalFile(str(picture)).toString())
check(url_of(picture_image).endswith("/chosen.png"), "the chosen picture is the one asked for")
check(picture_image.property("visible") is True, "a loaded picture is shown")

# 3: a picture that cannot load stays invisible; the scene underneath is what is shown
resolved(1920, 1080, False, QUrl.fromLocalFile(str(TMP / "gone.png")).toString())
check(url_of(picture_image).endswith("/gone.png"), "the missing picture is still the request")
check(picture_image.property("visible") is False, "a picture that cannot load is not shown")
check(url_of(scene_image).endswith("/PlasmaFusion-light-16x9.svg"),
      "the scene underneath is the trade dress")
check(not any("Binding loop" in m for m in qml_messages),
      "no binding loop" + ("" if not qml_messages else f": {qml_messages[-1][:140]}"))

# 4: the settle — at rest on load, one bounded cycle, never stacked
scene.setProperty("picture", "")
show(1920, 1080)
QTest.qWait(80)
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
QTest.qWait(2600)
check(scene.property("animating") is False, "a repeated play() does not stack or loop")

# 5: animations off (the session's Motion.animate is false): play() starts nothing, and the first
# frame is the resting one, never a visible push-in
scene.setProperty("animate", False)
play()
QTest.qWait(120)
check(scene.property("animating") is False, "with animations off play() starts nothing")
check(abs(float(scene.property("scale")) - 1.0) < 0.001, "with animations off the frame is at rest")
check(abs(float(scene.property("opacity")) - 1.0) < 0.001, "with animations off it stays opaque")

# 6: the wallpaper package's own main.qml wires the scene to the configuration and plays it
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
print(f"ambient_test: {checks - len(failures)}/{checks} checks passed")
sys.exit(1 if failures else 0)
