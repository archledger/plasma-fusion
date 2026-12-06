#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offscreen Stage 1 Task 6 dock, TaskItem attention/launch lift, DockButton, and FusionShadow test.

  QT_QPA_PLATFORM=offscreen dbus-run-session -- \
    python3 packages/plasmoids/org.plasmafusion.dock/tests/task_motion_test.py stage/home

Verifies (both AnimationDurationFactor=1 and AnimationDurationFactor=0):
1. TaskItem.qml contains zero Easing.OutBounce and dock/contents/ui/main.qml contains zero FrameAnimation.
2. demandsAttention (G26) runs weighted lift (emphasizedCurve up + standardCurve settle) when animate=true,
   and skips (lift === 0) when AnimationDurationFactor=0 (motion.reduced).
3. isStartup launch lift is capped at Math.min(2, pulseCycles), runs 2 on AC (pulseCycles: 3), 1 on
   battery (pulseCycles: 1), 0 on critical battery (pulseCycles: 0), and 0 when reduced.
4. DockButton & DockPalette Light/Dark luminous stops, top specular rim, and 0.94 pressScale via
   tactileCurve (immediate snap when factor=0), plus NamePill top rim.
5. TaskItem badge numbers set tnum=1.
6. Canonical FusionShadow.qml matches every staged plasmoid copy byte-for-byte and renders dual-layer
   ambient + contact shadows without QtQuick.Effects RectangularShadow.
"""

import argparse
import filecmp
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
os.environ.setdefault("QT_QUICK_BACKEND", "software")

ROOT = Path(__file__).resolve().parents[4]
DOCK_DIR = ROOT / "packages" / "plasmoids" / "org.plasmafusion.dock"
COMMON_SHADOW = ROOT / "packages" / "common" / "FusionShadow.qml"


def as_py_list(value):
    if hasattr(value, "toVariant"):
        value = value.toVariant()
    return list(value) if isinstance(value, (list, tuple)) else None


def curves_match(got, want):
    if got is None or len(got) != 6:
        return False
    return all(isinstance(v, (int, float)) and abs(float(v) - w) < 1e-6 for v, w in zip(got, want))


TASK_HARNESS = """
import QtQuick
import QtQuick.Window

Window {
    id: win
    width: 320
    height: 200
    visible: true

    property bool darkMode: true
    property bool startupFlag: false
    property bool attentionFlag: false

    Motion {
        id: motion
    }
    DockPalette {
        id: pal
        dark: win.darkMode
    }

    FusionShadow {
        id: shadowProbe
        width: 48
        height: 48
        radius: 12
        blur: 8
        offset: Qt.point(0, 3)
        color: Qt.rgba(0, 0, 0, 0.3)
        contactBlur: 3
        contactOffset: Qt.point(0, 1)
        contactColor: Qt.rgba(0, 0, 0, 0.22)
    }

    DockButton {
        id: button
        x: 16
        y: 16
        height: 76
        pal: pal
        motion: motion
        text: "Start"
        description: "Open launcher"
    }

    TaskItem {
        id: task
        x: 96
        y: 16
        height: 76
        index: 0
        model: ({
            IsLauncher: false,
            IsStartup: win.startupFlag,
            IsActive: false,
            IsGroupParent: false,
            ChildCount: 1,
            IsDemandingAttention: win.attentionFlag,
            AppId: "org.kde.konsole",
            AppName: "Konsole",
            AppPid: 1001,
            decoration: "utilities-terminal"
        })
        pal: pal
        motion: motion
        notificationCount: 5
        pulseCycles: 3
        iconSize: 48
        bottomPad: 14
        edge: "bottom"
    }

    function findByName(item, name) {
        if (!item) return null;
        if (item.objectName === name) return item;
        for (let i = 0; i < item.children.length; ++i) {
            const found = findByName(item.children[i], name);
            if (found) return found;
        }
        return null;
    }

    function findAnim(item, name) {
        if (!item) return null;
        if (item.objectName === name) return item;
        const kids = item.data || item.children || [];
        for (let i = 0; i < kids.length; ++i) {
            const found = findAnim(kids[i], name);
            if (found) return found;
        }
        return null;
    }

    function buttonInfo() {
        const face = button.face;
        const rim = findByName(face, "dockButtonRim");
        return JSON.stringify({
            scale: face.scale,
            rimVisible: rim ? rim.visible : false,
            rimHeight: rim ? rim.height : 0
        });
    }

    function shadowInfo() {
        let visibleEffects = 0;
        let hasEffectKeyword = false;
        for (let i = 0; i < shadowProbe.children.length; ++i) {
            const ch = shadowProbe.children[i];
            if (ch && ch.fragmentShader !== undefined && ch.visible) {
                visibleEffects += 1;
            }
        }
        return JSON.stringify({
            visibleEffects: visibleEffects,
            hasContactColorProp: shadowProbe.contactColor !== undefined,
            hasContactBlurProp: shadowProbe.contactBlur !== undefined,
            hasContactOffsetProp: shadowProbe.contactOffset !== undefined
        });
    }

    function taskInfo() {
        const badgeWrap = findByName(task, "countBadge");
        const badge = badgeWrap && badgeWrap.children.length > 0 ? badgeWrap.children[0] : null;
        const liftX = task.transform.length > 0 ? task.transform[0].x : 0;
        const liftY = task.transform.length > 0 ? task.transform[0].y : 0;
        const attAnim = findAnim(task, "attentionBounceAnimation");
        const launchAnim = findAnim(task, "startupBounceAnimation");
        return JSON.stringify({
            liftX: liftX,
            liftY: liftY,
            attentionRunning: attAnim ? attAnim.running : false,
            launchRunning: launchAnim ? launchAnim.running : false,
            launchLoops: launchAnim ? launchAnim.loops : -1,
            tnum: badge && badge.font && badge.font.features ? badge.font.features["tnum"] === 1 : false,
            reduced: motion.reduced,
            animate: motion.animate,
            toggle: motion.toggle,
            surface: motion.surface,
            popupIn: motion.popupIn,
            pressScaleDuration: motion.pressScale,
            standardCurve: motion.standardCurve,
            emphasizedCurve: motion.emphasizedCurve,
            tactileCurve: motion.tactileCurve
        });
    }

    function buttonCenter() {
        const p = button.face.mapToItem(win.contentItem, button.face.width / 2, button.face.height / 2);
        return JSON.stringify([Math.round(p.x), Math.round(p.y)]);
    }

    function taskCenter() {
        const p = task.mapToItem(win.contentItem, task.width / 2, task.height / 2);
        return JSON.stringify([Math.round(p.x), Math.round(p.y)]);
    }

    function taskFaceScale() {
        const t = findByName(task, "taskIconBox");
        return t ? t.pressScale : -1;
    }

    function paletteInfo() {
        return JSON.stringify({
            hasButtonGradientTop: pal.buttonGradientTop !== undefined,
            hasButtonGradientBottom: pal.buttonGradientBottom !== undefined,
            hasButtonRim: pal.buttonRim !== undefined,
            hasButtonBorder: pal.buttonBorder !== undefined,
            hasTipRim: pal.tipRim !== undefined
        });
    }

    function setAttention(on) {
        win.attentionFlag = on;
    }

    function setStartup(on, cycles) {
        task.pulseCycles = cycles;
        win.startupFlag = on;
    }
}
"""


def run_factor(factor, stage_home):
    from PySide6.QtCore import Q_ARG, Q_RETURN_ARG, QMetaObject, QObject, QPoint, Qt, QUrl, Slot
    from PySide6.QtGui import QGuiApplication
    from PySide6.QtQml import QQmlComponent, QQmlEngine
    from PySide6.QtTest import QTest

    class I18n(QObject):
        @Slot(str, str, result=str)
        @Slot(str, str, "QVariant", result=str)
        @Slot(str, str, "QVariant", "QVariant", result=str)
        def i18nc(self, ctx, text, *args):
            for i, a in enumerate(args, 1):
                text = text.replace("%" + str(i), str(a))
            return text

        @Slot(str, str, str, int, result=str)
        @Slot(str, str, str, int, "QVariant", result=str)
        @Slot(str, str, str, int, "QVariant", "QVariant", result=str)
        def i18ncp(self, ctx, sing, plur, n, *args):
            all_args = (n,) + args
            out = sing if n == 1 else plur
            for i, a in enumerate(all_args, 1):
                out = out.replace("%" + str(i), str(a))
            return out

    checks = 0
    failures = []

    def check(ok, msg):
        nonlocal checks
        checks += 1
        print(("PASS " if ok else "FAIL ") + msg)
        if not ok:
            failures.append(msg)

    dock_ui = stage_home / ".local/share/plasma/plasmoids/org.plasmafusion.dock/contents/ui"
    if not (dock_ui / "TaskItem.qml").exists():
        print(f"FAIL staged dock UI missing at {dock_ui}; run build.sh first")
        return 1

    # 1. Source contract checks
    if factor == 1:
        task_src = (DOCK_DIR / "contents/ui/TaskItem.qml").read_text(encoding="utf-8")
        main_src = (DOCK_DIR / "contents/ui/main.qml").read_text(encoding="utf-8")
        btn_src = (DOCK_DIR / "contents/ui/DockButton.qml").read_text(encoding="utf-8")
        pill_src = (DOCK_DIR / "contents/ui/NamePill.qml").read_text(encoding="utf-8")
        shadow_src = COMMON_SHADOW.read_text(encoding="utf-8")

        check("Easing.OutBounce" not in task_src, "TaskItem.qml contains zero Easing.OutBounce")
        main_code = re.sub(r"//.*|/\*[\s\S]*?\*/", "", main_src)
        shadow_code = re.sub(r"//.*|/\*[\s\S]*?\*/", "", shadow_src)
        check("FrameAnimation" not in main_code and "Qt.callLater" in main_src,
              "dock main.qml uses Qt.callLater and contains zero FrameAnimation")
        check("standardCurve" in main_src and "bezierEasing" in main_src,
              "dock main.qml hover zoom uses bezierEasing + standardCurve")
        check("emphasizedCurve" in task_src and "standardCurve" in task_src and "tactileCurve" in task_src,
              "TaskItem.qml binds emphasizedCurve, standardCurve, and tactileCurve")
        check("Math.min(2" in task_src, "TaskItem.qml caps isStartup lift at Math.min(2, ...)")
        check("tactileCurve" in btn_src and "bezierEasing" in btn_src,
              "DockButton.qml pressScale uses bezierEasing + tactileCurve")
        check("tipRim" in pill_src or "topRim" in pill_src, "NamePill.qml renders luxury top specular rim")
        check("QtQuick.Effects" not in shadow_code and "RectangularShadow" not in shadow_code and "ShaderEffect" in shadow_code,
              "FusionShadow.qml uses pure ShaderEffect (no RectangularShadow)")

        # FusionShadow parity across canonical source and every staged plasmoid copy
        staged_shadows = list((stage_home / ".local/share/plasma").rglob("FusionShadow.qml"))
        check(len(staged_shadows) >= 1, f"found {len(staged_shadows)} staged FusionShadow.qml copies")
        for copy in staged_shadows:
            check(filecmp.cmp(COMMON_SHADOW, copy, shallow=False),
                  f"FusionShadow.qml matches {copy.relative_to(stage_home)}")

    app = QGuiApplication(sys.argv[:1])
    _keep = app
    i18n = I18n()
    qml_warnings = []
    engine = QQmlEngine()
    engine.rootContext().setContextObject(i18n)
    engine.warnings.connect(lambda errs: qml_warnings.extend(e.toString() for e in errs))

    # Load inside staged dock ui dir so sibling relative imports & Motion/DockPalette/FusionShadow work directly
    with tempfile.NamedTemporaryFile(dir=dock_ui, suffix="_task_motion_harness.qml", mode="w", delete=False) as tf:
        tf.write(TASK_HARNESS)
        harness_path = Path(tf.name)

    try:
        comp = QQmlComponent(engine, QUrl.fromLocalFile(str(harness_path)))
        win = comp.create()
        if win is None:
            errs = "; ".join(e.toString() for e in comp.errors())
            check(False, f"factor {factor}: dock motion harness failed to load: {errs}")
            return 1

        QTest.qWait(40)

        def call_json(fn):
            raw = QMetaObject.invokeMethod(win, fn, Qt.DirectConnection, Q_RETURN_ARG("QVariant"))
            return json.loads(raw.toVariant() if hasattr(raw, "toVariant") else raw)

        # Palette and dual-layer shadow checks
        pal_info = call_json("paletteInfo")
        check(all(pal_info.values()), f"factor {factor}: DockPalette exposes luxury surface tokens ({pal_info})")

        sh_info = call_json("shadowInfo")
        check(sh_info["hasContactColorProp"] and sh_info["hasContactBlurProp"]
              and sh_info["hasContactOffsetProp"] and sh_info["visibleEffects"] >= 2,
              f"factor {factor}: FusionShadow renders dual-layer ambient + contact ShaderEffects ({sh_info})")

        # Task badge tabular numerals
        info = call_json("taskInfo")
        check(info["tnum"] is True, f"factor {factor}: TaskItem unread badge sets tnum=1")

        # DockButton rim & press scale (0.94)
        win.setProperty("darkMode", False)
        QTest.qWait(20)
        b_info = call_json("buttonInfo")
        check(b_info["rimVisible"] and b_info["rimHeight"] > 0,
              f"factor {factor}: DockButton Light has visible top specular rim ({b_info})")

        bx, by = call_json("buttonCenter")
        QTest.mousePress(win, Qt.LeftButton, Qt.NoModifier, QPoint(bx, by))
        if factor == 0:
            # Must snap immediately with zero animation frame wait
            b_pressed = call_json("buttonInfo")
            check(abs(b_pressed["scale"] - 0.94) < 0.01,
                  f"factor 0: DockButton press snaps immediately to 0.94 (got {b_pressed['scale']})")
        else:
            QTest.qWait(140)
            b_pressed = call_json("buttonInfo")
            check(abs(b_pressed["scale"] - 0.94) < 0.01,
                  f"factor 1: DockButton press reaches 0.94 via tactileCurve (got {b_pressed['scale']})")
        QTest.mouseRelease(win, Qt.LeftButton, Qt.NoModifier, QPoint(bx, by))
        if factor == 1:
            QTest.qWait(140)
        b_rest = call_json("buttonInfo")
        check(abs(b_rest["scale"] - 1.0) < 0.01,
              f"factor {factor}: DockButton restores to scale 1.0 after release (got {b_rest['scale']})")

        # TaskItem demandsAttention weighted lift (G26)
        tx, ty = call_json("taskCenter")
        # Press compression on TaskItem iconBox
        QTest.mousePress(win, Qt.LeftButton, Qt.NoModifier, QPoint(tx, ty))
        if factor == 1:
            QTest.qWait(140)
        t_scale_v = QMetaObject.invokeMethod(win, "taskFaceScale", Qt.DirectConnection, Q_RETURN_ARG("QVariant"))
        t_scale = float(t_scale_v.toVariant() if hasattr(t_scale_v, "toVariant") else t_scale_v)
        check(abs(t_scale - 0.94) < 0.01,
              f"factor {factor}: TaskItem iconBox pressScale reaches 0.94 (got {t_scale})")
        QTest.mouseRelease(win, Qt.LeftButton, Qt.NoModifier, QPoint(tx, ty))
        QTest.qWait(140 if factor == 1 else 20)

        # Toggle demandsAttention directly via QML model setter
        QMetaObject.invokeMethod(win, "setAttention", Qt.DirectConnection, Q_ARG("QVariant", True))
        if factor == 1:
            # Mid-lift check (~120 ms into 200 ms popupIn upward lift)
            QTest.qWait(120)
            during_att = call_json("taskInfo")
            check(during_att["attentionRunning"] is True and during_att["liftY"] < -1.0,
                  f"factor 1: demandsAttention lifts upward away from bottom edge (liftY={during_att['liftY']})")
            QTest.qWait(420)
            settled_att = call_json("taskInfo")
            check(settled_att["attentionRunning"] is False and abs(settled_att["liftY"]) < 0.5,
                  f"factor 1: demandsAttention settles cleanly back to 0 (settled={settled_att['liftY']})")
        else:
            QTest.qWait(30)
            red_att = call_json("taskInfo")
            check(red_att["attentionRunning"] is False and abs(red_att["liftY"]) < 0.01,
                  f"factor 0: demandsAttention lift skipped under reduced motion ({red_att})")
        QMetaObject.invokeMethod(win, "setAttention", Qt.DirectConnection, Q_ARG("QVariant", False))

        # isStartup capped launch lift checks
        QMetaObject.invokeMethod(win, "setStartup", Qt.DirectConnection, Q_ARG("QVariant", True), Q_ARG("QVariant", 3))
        if factor == 1:
            QTest.qWait(80)
            s_ac = call_json("taskInfo")
            check(s_ac["launchLoops"] == 2 and s_ac["launchRunning"] is True and s_ac["liftY"] < -0.5,
                  f"factor 1: isStartup AC (pulseCycles=3) caps launch loops at 2 and lifts ({s_ac})")
            QTest.qWait(1100)
            s_ac_done = call_json("taskInfo")
            check(s_ac_done["launchRunning"] is False and abs(s_ac_done["liftY"]) < 0.5,
                  f"factor 1: isStartup launch lift settles cleanly back to 0 ({s_ac_done})")
        else:
            QTest.qWait(30)
            s_red = call_json("taskInfo")
            check(s_red["launchLoops"] == 0 and s_red["launchRunning"] is False and abs(s_red["liftY"]) < 0.01,
                  f"factor 0: isStartup loops=0 and disabled under reduced motion ({s_red})")

        QMetaObject.invokeMethod(win, "setStartup", Qt.DirectConnection, Q_ARG("QVariant", False), Q_ARG("QVariant", 1))
        QTest.qWait(20)
        QMetaObject.invokeMethod(win, "setStartup", Qt.DirectConnection, Q_ARG("QVariant", True), Q_ARG("QVariant", 1))
        QTest.qWait(40)
        s_bat = call_json("taskInfo")
        want_bat = 1 if factor == 1 else 0
        check(s_bat["launchLoops"] == want_bat,
              f"factor {factor}: isStartup battery (pulseCycles=1) sets loops={want_bat} (got {s_bat['launchLoops']})")

        QMetaObject.invokeMethod(win, "setStartup", Qt.DirectConnection, Q_ARG("QVariant", False), Q_ARG("QVariant", 0))
        QTest.qWait(20)
        QMetaObject.invokeMethod(win, "setStartup", Qt.DirectConnection, Q_ARG("QVariant", True), Q_ARG("QVariant", 0))
        QTest.qWait(40)
        s_crit = call_json("taskInfo")
        check(s_crit["launchRunning"] is False and s_crit["launchLoops"] == 0,
              f"factor {factor}: isStartup critical battery (pulseCycles=0) does not run ({s_crit})")

        if factor == 1:
            # Wait out battery 1-cycle if needed before exit
            QTest.qWait(500)

        check(not qml_warnings, f"factor {factor}: zero QML warnings (got {qml_warnings!r})")
    finally:
        harness_path.unlink(missing_ok=True)

    print(f"task_motion_test (factor {factor}): {checks} checks, {len(failures)} failures")
    return 1 if failures else 0


def run_with_factor(factor, stage_home):
    with tempfile.TemporaryDirectory(prefix=f"pf-dock-motion-f{factor}-") as cfg:
        (Path(cfg) / "kdeglobals").write_text(f"[KDE]\nAnimationDurationFactor={factor}\n", encoding="utf-8")
        env = dict(
            os.environ,
            QT_QPA_PLATFORM=os.environ.get("QT_QPA_PLATFORM", "offscreen"),
            QT_QUICK_CONTROLS_STYLE="org.kde.desktop",
            XDG_CONFIG_HOME=cfg,
        )
        proc = subprocess.run([sys.executable, __file__, "--factor", str(factor), str(stage_home)],
                              env=env, check=False)
        return proc.returncode


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("stage_home", nargs="?", default=str(ROOT / "stage" / "home"))
    parser.add_argument("--factor", type=int, choices=(0, 1))
    args = parser.parse_args()
    stage_home = Path(args.stage_home).resolve()
    if args.factor is not None:
        return run_factor(args.factor, stage_home)
    rc1 = run_with_factor(1, stage_home)
    rc0 = run_with_factor(0, stage_home)
    return 1 if (rc1 != 0 or rc0 != 0) else 0


if __name__ == "__main__":
    sys.exit(main())
