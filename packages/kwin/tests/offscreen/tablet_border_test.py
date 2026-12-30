#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offscreen Qt QML test suite for plasmafusion-tablet CSD/SSD border preservation.

Exercises the real declarative KWin script (plasmafusion-tablet/contents/ui/main.qml) against
the stand-in org.kde.kwin module and verifies that enter() -> leave() never forces SSD title
bars onto CSD windows (Chrome, Chromium, Brave, Edge, Vivaldi, Electron, Firefox, GTK 4) while
restoring SSD title bars that tablet mode hid.

    TMPDIR=/var/tmp QT_QPA_PLATFORM=offscreen python3 packages/kwin/tests/offscreen/tablet_border_test.py [STAGED_SCRIPT_DIR]
"""
import os
import shutil
import subprocess
import sys
import tempfile

from PySide6.QtCore import QCoreApplication, QEvent, QObject, QTimer, QUrl, Slot, qInstallMessageHandler
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine

from render import I18n


class ScriptConfig(QObject):
    """Stand-in for KWin's declarative script context object (KWin.readConfig)."""

    def __init__(self):
        super().__init__()
        self.settings = {}

    @Slot(str, "QVariant", result="QVariant")
    def readConfig(self, key, fallback):
        return self.settings.get(key, fallback)


def stage_tablet_script(repo_root, dest_dir):
    src = os.path.join(repo_root, "packages", "kwin", "scripts", "plasmafusion-tablet")
    shutil.copytree(src, dest_dir)
    subprocess.run(
        ["bash", os.path.join(repo_root, "tools", "build-lib", "shared-qml.sh"),
         "install", src, os.path.join(dest_dir, "contents", "ui")],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    return dest_dir


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    repo = os.path.abspath(os.path.join(here, "..", "..", "..", ".."))

    with tempfile.TemporaryDirectory(prefix="plasmafusion-tablet-test-") as tmp:
        # Isolate kwinrulesrc lookup so host user rules never affect the test.
        cfg_dir = os.path.join(tmp, "config")
        os.makedirs(cfg_dir, exist_ok=True)
        os.environ["XDG_CONFIG_HOME"] = cfg_dir
        defaults = os.path.join(cfg_dir, "kdedefaults")
        os.makedirs(defaults)
        os.environ["XDG_CONFIG_DIRS"] = defaults
        with open(os.path.join(defaults, "kwinrulesrc"), "w") as rules:
            rules.write("[General]\nOrder=8\n[8][$i]\nwmclass=kcalc\nwmclassmatch=2\n"
                        "decorationpolicy=none\ndecorationpolicyrule=3\n")
        with open(os.path.join(cfg_dir, "kwinrulesrc"), "w") as rules:
            rules.write("[General]\nOrder=6,7,8\n[8]\ndecorationpolicyrule=1\n")
            for group, policy in [(6, "server"), (7, "none")]:
                rules.write(f"[{group}]\nwmclass=filelight\nwmclassmatch=2\n"
                            f"decorationpolicy={policy}\ndecorationpolicyrule=3\n")

        if len(sys.argv) > 1:
            script_dir = os.path.abspath(sys.argv[1])
        else:
            script_dir = stage_tablet_script(repo, os.path.join(tmp, "plasmafusion-tablet"))

        messages = []

        def keep_message(mode, context, message):
            messages.append(message)
            print(message, file=sys.stderr)

        qInstallMessageHandler(keep_message)
        app = QGuiApplication(sys.argv[:1])
        app.setApplicationVersion("6.8.4")
        engine = QQmlEngine()
        engine.addImportPath(os.path.join(here, "stubs"))
        i18n = I18n()
        engine.rootContext().setContextObject(i18n)
        engine.rootContext().setContextProperty("scriptDir", script_dir)
        config = ScriptConfig()
        engine.rootContext().setContextProperty("KWin", config)

        component = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(here, "tablet-harness.qml")))
        if component.status() != QQmlComponent.Ready:
            print("FAIL tablet_border_test.py: harness failed to load: "
                  + "; ".join(e.toString() for e in component.errors()))
            return 1

        inst = component.create()
        QTimer.singleShot(5000, app.quit)
        if not inst.property("done"):
            getattr(inst, "doneChanged").connect(app.quit)
            app.exec()

        failures = []
        checks = int(inst.property("checks") or 0)
        if not bool(inst.property("done")):
            failures.append("harness did not complete")
        for problem in list(inst.property("problems").toVariant() or []):
            failures.append(str(problem))
        thrown = [m for m in messages if "TypeError" in m or "ReferenceError" in m]
        if thrown:
            failures.append(f"unexpected QML TypeError/ReferenceError: {thrown}")

        inst.deleteLater()
        QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
        app.processEvents()

        if failures:
            for f in failures:
                print("FAIL tablet_border_test.py: " + f)
            return 1
        print(f"tablet_border_test.py: {checks} checks passed, 0 failures")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
