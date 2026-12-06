#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Canonical motion tokens (packages/common/Motion.qml): curves, easings, and reduced-motion snap.

  QT_QPA_PLATFORM=offscreen python3 packages/common/tests/motion_tokens_test.py

Verifies:
1. Factor 1: bezierEasing === Easing.Bezier, 6-element spline arrays (standardCurve,
   emphasizedCurve, exitCurve, tactileCurve, decelerate), preserved standardEasing/exitEasing
   and duration tokens, plus NumberAnimation binding compatibility without QML errors.
2. Factor 0 (Kirigami.Units.longDuration === 1): unit === 1, reduced === true, animate === false,
   all durations snap to 0 ms, scaled() returns 0, and loops() returns 0.
Needs PySide6 (Qt Quick, offscreen) and Kirigami's QML module.
"""
import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
COMMON = ROOT / "packages" / "common"

CURVES = {
    "standardCurve": [0.22, 1.0, 0.36, 1.0, 1.0, 1.0],
    "emphasizedCurve": [0.16, 1.0, 0.30, 1.0, 1.0, 1.0],
    "exitCurve": [0.40, 0.0, 1.0, 1.0, 1.0, 1.0],
    "tactileCurve": [0.25, 0.9, 0.35, 1.0, 1.0, 1.0],
    "decelerate": [0.16, 1.0, 0.30, 1.0, 1.0, 1.0],
}

DURATIONS_FACTOR_1 = {
    "press": 0,
    "pressScale": 80,
    "hover": 100,
    "toggle": 150,
    "popupIn": 200,
    "popupOut": 150,
    "surface": 250,
    "pulse": 500,
    "max": 400,
}


def as_py_list(value):
    if hasattr(value, "toVariant"):
        value = value.toVariant()
    return list(value) if isinstance(value, (list, tuple)) else None


def curves_match(got, want):
    if got is None or len(got) != 6:
        return False
    return all(isinstance(v, (int, float)) and abs(float(v) - w) < 1e-6 for v, w in zip(got, want))


def run_factor(factor):
    from PySide6.QtCore import Q_ARG, Q_RETURN_ARG, QEasingCurve, QMetaObject, QUrl
    from PySide6.QtGui import QGuiApplication
    from PySide6.QtQml import QJSValue, QQmlComponent, QQmlEngine

    checks = 0
    failures = []

    def check(ok, message):
        nonlocal checks
        checks += 1
        print(("PASS " if ok else "FAIL ") + message)
        if not ok:
            failures.append(message)

    app = QGuiApplication(sys.argv[:1])
    _keep = app
    engine = QQmlEngine()
    engine.addImportPath(str(COMMON))
    qml_warnings = []
    engine.warnings.connect(lambda errs: qml_warnings.extend(e.toString() for e in errs))

    motion_comp = QQmlComponent(engine, QUrl.fromLocalFile(str(COMMON / "Motion.qml")))
    motion = motion_comp.create()
    if motion is None:
        errs = "; ".join(e.toString() for e in motion_comp.errors())
        print(f"FAIL Motion.qml failed to load: {errs}")
        return 1

    # Host item validates QML-side Easing enum identity, function calls, and NumberAnimation bindings.
    host_comp = QQmlComponent(engine)
    host_qml = """import QtQuick
import org.kde.kirigami as Kirigami

Item {
    Motion { id: motion }
    readonly property int kirigamiLongDuration: Kirigami.Units.longDuration
    readonly property bool bezierMatchesQt: motion.bezierEasing === Easing.Bezier
    readonly property bool standardMatchesQt: motion.standardEasing === Easing.OutCubic
    readonly property bool exitMatchesQt: motion.exitEasing === Easing.InCubic

    NumberAnimation {
        id: stdAnim
        duration: motion.hover
        easing.type: motion.bezierEasing
        easing.bezierCurve: motion.standardCurve
    }
    NumberAnimation {
        id: empAnim
        duration: motion.popupIn
        easing.type: motion.bezierEasing
        easing.bezierCurve: motion.emphasizedCurve
    }
    NumberAnimation {
        id: exitAnim
        duration: motion.popupOut
        easing.type: motion.bezierEasing
        easing.bezierCurve: motion.exitCurve
    }
    NumberAnimation {
        id: tacAnim
        duration: motion.pressScale
        easing.type: motion.bezierEasing
        easing.bezierCurve: motion.tactileCurve
    }
    NumberAnimation {
        id: decAnim
        duration: motion.surface
        easing.type: motion.bezierEasing
        easing.bezierCurve: motion.decelerate
    }

    function callScaled(ratio: real): int {
        return motion.scaled(motion.surface, ratio);
    }
    function callLoops(n: int): int {
        return motion.loops(n);
    }
}
"""
    host_comp.setData(host_qml.encode("utf-8"), QUrl.fromLocalFile(str(COMMON / "motion_probe_host.qml")))
    host = host_comp.create()
    if host is None:
        errs = "; ".join(e.toString() for e in host_comp.errors())
        print(f"FAIL host QML failed to load: {errs}")
        return 1

    if factor == 1:
        check(motion.property("unit") == 200, f"factor 1: unit == 200 (got {motion.property('unit')!r})")
        check(motion.property("reduced") is False, f"factor 1: reduced is False (got {motion.property('reduced')!r})")
        check(motion.property("animate") is True, f"factor 1: animate is True (got {motion.property('animate')!r})")

        for prop, want in DURATIONS_FACTOR_1.items():
            got = motion.property(prop)
            check(got == want, f"factor 1: {prop} == {want} (got {got!r})")

        scaled_prompt = QMetaObject.invokeMethod(host, "callScaled", Q_RETURN_ARG(int), Q_ARG(float, 1.2))
        scaled_capped = QMetaObject.invokeMethod(host, "callScaled", Q_RETURN_ARG(int), Q_ARG(float, 3.0))
        check(scaled_prompt == 300, f"factor 1: scaled(surface, 1.2) == 300 (got {scaled_prompt!r})")
        check(scaled_capped == 400, f"factor 1: scaled(surface, 3.0) capped at max 400 (got {scaled_capped!r})")

        check(motion.property("maxLoops") == 3, f"factor 1: maxLoops == 3 (got {motion.property('maxLoops')!r})")
        loops3 = QMetaObject.invokeMethod(host, "callLoops", Q_RETURN_ARG(int), Q_ARG(int, 3))
        loops9 = QMetaObject.invokeMethod(host, "callLoops", Q_RETURN_ARG(int), Q_ARG(int, 9))
        check(loops3 == 3, f"factor 1: loops(3) == 3 (got {loops3!r})")
        check(loops9 == 3, f"factor 1: loops(9) == 3 (got {loops9!r})")

        bezier_val = motion.property("bezierEasing")
        check(
            not isinstance(bezier_val, QJSValue) and bezier_val == int(QEasingCurve.Type.BezierSpline.value),
            f"factor 1: bezierEasing == Easing.Bezier ({int(QEasingCurve.Type.BezierSpline.value)}, got {bezier_val!r})",
        )
        check(host.property("bezierMatchesQt") is True, "factor 1: QML motion.bezierEasing === Easing.Bezier")
        check(
            motion.property("standardEasing") == int(QEasingCurve.Type.OutCubic.value)
            and host.property("standardMatchesQt") is True,
            f"factor 1: standardEasing preserved as Easing.OutCubic (got {motion.property('standardEasing')!r})",
        )
        check(
            motion.property("exitEasing") == int(QEasingCurve.Type.InCubic.value)
            and host.property("exitMatchesQt") is True,
            f"factor 1: exitEasing preserved as Easing.InCubic (got {motion.property('exitEasing')!r})",
        )

        for name, want in CURVES.items():
            got = as_py_list(motion.property(name))
            check(curves_match(got, want), f"factor 1: {name} == {want} (got {got!r})")
    else:
        long_dur = host.property("kirigamiLongDuration")
        check(long_dur == 1, f"factor 0: Kirigami.Units.longDuration === 1 (got {long_dur!r})")
        check(motion.property("unit") == 1, f"factor 0: unit == 1 (got {motion.property('unit')!r})")
        check(motion.property("reduced") is True, f"factor 0: reduced is True (got {motion.property('reduced')!r})")
        check(motion.property("animate") is False, f"factor 0: animate is False (got {motion.property('animate')!r})")
        for prop in DURATIONS_FACTOR_1:
            got = motion.property(prop)
            check(got == 0, f"factor 0: {prop} snaps to 0 ms (got {got!r})")
        scaled0 = QMetaObject.invokeMethod(host, "callScaled", Q_RETURN_ARG(int), Q_ARG(float, 1.2))
        loops0 = QMetaObject.invokeMethod(host, "callLoops", Q_RETURN_ARG(int), Q_ARG(int, 3))
        check(scaled0 == 0, f"factor 0: scaled(surface, 1.2) == 0 (got {scaled0!r})")
        check(loops0 == 0, f"factor 0: loops(3) == 0 (got {loops0!r})")

    check(not qml_warnings, f"factor {factor}: zero QML warnings (got {qml_warnings!r})")
    print(f"Motion tokens (factor {factor}): {checks} checks, {len(failures)} failures")
    return 1 if failures else 0


def run_with_factor(factor, extra_args):
    with tempfile.TemporaryDirectory(prefix=f"pf-motion-f{factor}-") as cfg:
        (Path(cfg) / "kdeglobals").write_text(f"[KDE]\nAnimationDurationFactor={factor}\n", encoding="utf-8")
        env = dict(
            os.environ,
            QT_QPA_PLATFORM=os.environ.get("QT_QPA_PLATFORM", "offscreen"),
            QT_QUICK_CONTROLS_STYLE="org.kde.desktop",
            XDG_CONFIG_HOME=cfg,
        )
        proc = subprocess.run([sys.executable, __file__, "--factor", str(factor), *extra_args], env=env, check=False)
        return proc.returncode


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--factor", type=int, choices=(0, 1))
    args = parser.parse_args()
    if args.factor is not None:
        return run_factor(args.factor)
    rc1 = run_with_factor(1, [])
    rc0 = run_with_factor(0, [])
    return 1 if (rc1 != 0 or rc0 != 0) else 0


if __name__ == "__main__":
    sys.exit(main())
