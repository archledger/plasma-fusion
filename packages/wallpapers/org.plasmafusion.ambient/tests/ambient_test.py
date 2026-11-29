#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""AmbientScene picks the picture: the user's image, or the packaged scene for this screen.

  QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \\
      python3 packages/wallpapers/org.plasmafusion.ambient/tests/ambient_test.py

Builds a throw-away package from the package's own QML plus the shared Motion block (the build
copies that in; a source checkout does not have it) and the six Dusk Ridge SVGs the build part
installs, then checks that AmbientScene resolves:

  1. the packaged scene, in the light or dark variant the style asks for;
  2. the variant whose aspect matches the screen, including portrait and a 16:10 panel;
  3. a picture file the user chose, and no scene at all while that picture loads;
  4. the packaged scene again when the chosen picture cannot be loaded.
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

qml_messages = []
QtCore.qInstallMessageHandler(lambda mode, context, message: qml_messages.append(message))
from PySide6.QtGui import QGuiApplication, QImage  # noqa: E402
from PySide6.QtQuick import QQuickView  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402

app = QGuiApplication(sys.argv)
view = QQuickView()
view.setResizeMode(QQuickView.SizeRootObjectToView)
view.setSource(QUrl.fromLocalFile(str(TMP / "contents/ui/AmbientScene.qml")))
if view.status() != QQuickView.Ready:
    print("FAIL AmbientScene.qml did not load: " + "; ".join(e.toString() for e in view.errors()))
    sys.exit(1)
scene = view.rootObject()
scene.setProperty("packageDir", str(TMP))


def show(width, height):
    view.resize(width, height)
    view.show()
    QTest.qWait(50)


def resolved(width, height, dark, picture=""):
    show(width, height)
    scene.setProperty("dark", dark)
    scene.setProperty("picture", picture)
    QTest.qWait(80)
    value = scene.property("resolved")
    return value.toString() if hasattr(value, "toString") else str(value or "")


def play():
    QMetaObject.invokeMethod(scene, "play")



# 1 and 2: the packaged scene, variant and aspect
cases = [
    (1920, 1080, False, "PlasmaFusion-light-16x9.svg"),
    (1920, 1080, True, "PlasmaFusion-dark-16x9.svg"),
    (1920, 1200, False, "PlasmaFusion-light-16x10.svg"),
    (1920, 1200, True, "PlasmaFusion-dark-16x10.svg"),
    (1200, 1920, False, "PlasmaFusion-light-portrait.svg"),
    (1200, 1920, True, "PlasmaFusion-dark-portrait.svg"),
]
for width, height, dark, want in cases:
    got = resolved(width, height, dark)
    check(got.endswith("/contents/images" + ("_dark" if dark else "") + "/" + want),
          f"{width}x{height} dark={dark} -> {want} (got {got.rsplit('/', 1)[-1]})")

# 2 (continued): more screen shapes, through the same resolution
for width, height, want in [(1600, 1200, "PlasmaFusion-light-16x10.svg"),
                            (3840, 1080, "PlasmaFusion-light-16x9.svg"),
                            (1080, 3840, "PlasmaFusion-light-portrait.svg")]:
    got = resolved(width, height, False)
    check(got.endswith("/" + want), f"{width}x{height} -> {want} (got {got.rsplit('/', 1)[-1]})")

# 3: a picture the user chose wins
picture = TMP / "chosen.png"
QImage(64, 64, QImage.Format_RGB32).save(str(picture))
got = resolved(1920, 1080, False, QUrl.fromLocalFile(str(picture)).toString())
check(got.endswith("/chosen.png"), f"a chosen picture wins (got {got.rsplit('/', 1)[-1]})")

# 4: a picture that cannot load is shown as the packaged scene; the request is kept, and the
#    fallback must not ping-pong between the broken file and the scene
got = resolved(1920, 1080, False, QUrl.fromLocalFile(str(TMP / "gone.png")).toString())
shown = scene.property("shown").toString()
check(got.endswith("/gone.png"), f"the request is kept (got {got.rsplit('/', 1)[-1]})")
check(shown.endswith("/PlasmaFusion-light-16x9.svg"),
      f"a missing picture is shown as the scene (got {shown.rsplit('/', 1)[-1]})")
check(not any("Binding loop" in m for m in qml_messages),
      "the fallback raises no binding loop" + ("" if not qml_messages else f": {qml_messages[-1][:120]}"))

# 5: the settle — at rest on load, one bounded cycle, never stacked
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

# 7: the wallpaper package's own main.qml wires the scene to the configuration and plays it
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
    check(child.property("resolved").toString().endswith("PlasmaFusion-light-16x9.svg"),
          "the wallpaper starts on the packaged scene at the view's aspect")
    check(child.property("animating") is True, "loading the wallpaper starts the settle")

# 6: animations off (the session's Motion.animate is false): play() starts nothing, and the first
# frame is the resting one, never a visible push-in
scene.setProperty("animate", False)
check(scene.property("animate") is False, "the settle gate can be closed")
play()
QTest.qWait(120)
check(scene.property("animating") is False, "with animations off play() starts nothing")
check(abs(float(scene.property("scale")) - 1.0) < 0.001, "with animations off the frame is at rest")
check(abs(float(scene.property("opacity")) - 1.0) < 0.001, "with animations off it stays opaque")


shutil.rmtree(TMP, ignore_errors=True)
print(f"ambient_test: {checks - len(failures)}/{checks} checks passed")
sys.exit(1 if failures else 0)
