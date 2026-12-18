#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offscreen lifecycle and teardown test for the Presentation KWin script.

Loads the real packages/kwin/scripts/plasmafusion-presentation/contents/ui/main.qml under the
stand-in org.kde.kwin module and verifies:
  - Inactive start touches nothing.
  - Activation via Options.configChanged excludes configured apps only, preserving manually
    excluded windows and skipping deleted/destroyed windows (w.deleted === false).
  - Dynamic Workspace.windowAdded and late desktopFileNameChanged exclude new matching windows.
  - Dynamic ExcludedApps updates restore removed apps while keeping manual exclusions intact.
  - Deactivation restores only script-owned windows.
  - KWinScript unload (context torn down first, mirroring KWin DeclarativeScript) sets going=true,
    disconnects signals, restores live owned windows, and NEVER calls KWin.readConfig during
    destruction.

Run:
    TMPDIR=/var/tmp QT_QPA_PLATFORM=offscreen python3 packages/kwin/tests/offscreen/presentation_test.py
"""

import os
import sys

from PySide6.QtCore import QCoreApplication, QEvent, QMetaObject, QObject, QUrl, Slot, qInstallMessageHandler
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlContext, QQmlEngine

from render import I18n

DEFAULT_EXCLUDED = (
    "keepassxc,1password,bitwarden,thunderbird,signal,element,"
    "polychromatic,org.gnome.seahorse.Application"
)


class ScriptConfig(QObject):
    """Stand-in KWin context object with strict teardown readConfig enforcement."""

    def __init__(self):
        super().__init__()
        self.settings = {
            "Active": False,
            "ExcludedApps": DEFAULT_EXCLUDED,
        }
        self.tearing_down = False
        self.read_during_teardown = []

    @Slot(str, "QVariant", result="QVariant")
    def readConfig(self, key, fallback):
        if self.tearing_down:
            self.read_during_teardown.append(key)
        return self.settings.get(key, fallback)


class KWinScript(QObject):
    """Mirrors KWin's DeclarativeScript destruction order: context goes first."""

    def __init__(self, engine):
        super().__init__()
        self.context = QQmlContext(engine.rootContext(), self)
        self.component = QQmlComponent(engine, self)
        self.config = ScriptConfig()
        self.config.setParent(self)
        self.context.setContextProperty("KWin", self.config)

    def make(self, path):
        self.component.loadUrl(QUrl.fromLocalFile(path))
        if self.component.status() != QQmlComponent.Ready:
            raise RuntimeError(
                "presentation script did not load: "
                + "; ".join(e.toString() for e in self.component.errors())
            )
        made = self.component.create(self.context)
        if made is None:
            raise RuntimeError(
                "presentation script create() returned None: "
                + "; ".join(e.toString() for e in self.component.errors())
            )
        made.setParent(self)
        return made


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    repo = os.path.abspath(os.path.join(here, "..", "..", "..", ".."))
    packages_kwin = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(repo, "packages", "kwin")
    script_qml = os.path.join(packages_kwin, "scripts", "plasmafusion-presentation", "contents", "ui", "main.qml")

    messages = []

    def keep_message(mode, context, message):
        messages.append(message)
        print(message, file=sys.stderr)

    qInstallMessageHandler(keep_message)

    app = QGuiApplication(sys.argv[:1])
    engine = QQmlEngine()
    engine.addImportPath(os.path.join(here, "stubs"))
    i18n = I18n()
    engine.rootContext().setContextObject(i18n)

    harness_comp = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(here, "presentation-harness.qml")))
    if harness_comp.status() != QQmlComponent.Ready:
        print("FAIL presentation_test.py: harness did not load: "
              + "; ".join(e.toString() for e in harness_comp.errors()))
        return 1
    harness = harness_comp.create()
    if harness is None:
        print("FAIL presentation_test.py: harness create() failed")
        return 1

    def invoke(method):
        ok = QMetaObject.invokeMethod(harness, method)
        if not ok:
            raise RuntimeError(f"invokeMethod({method}) failed")

    failures = []

    def check(cond, msg):
        if not cond:
            failures.append(msg)

    invoke("setupInitialWindows")

    holder = KWinScript(engine)
    try:
        script_obj = holder.make(script_qml)
    except RuntimeError as exc:
        print(f"FAIL presentation_test.py: {exc}")
        return 1
    harness.setProperty("script", script_obj)

    # 1. Inactive start touches nothing.
    invoke("checkInactiveStart")

    # 2. Activate via Options.configChanged.
    holder.config.settings["Active"] = True
    invoke("emitConfigChanged")
    invoke("checkActivated")

    # 3. Dynamic windowAdded + late desktopFileNameChanged.
    invoke("addDynamicWindows")

    # 4. Dynamic ExcludedApps update removes thunderbird -> thunderbird restored.
    holder.config.settings["ExcludedApps"] = "keepassxc,bitwarden,signal,org.gnome.seahorse.Application"
    invoke("emitConfigChanged")
    invoke("checkAfterThunderbirdRemovedFromList")

    # 5. Deactivate via Options.configChanged -> restores owned, preserves manual exclusion.
    holder.config.settings["Active"] = False
    invoke("emitConfigChanged")
    invoke("checkDeactivated")

    # 6. Re-activate and simulate KWinScript unload mid-session with synchronous re-entry trap.
    holder.config.settings["Active"] = True
    invoke("emitConfigChanged")
    invoke("checkActivated")
    invoke("armTeardownReentryTrap")

    holder.config.tearing_down = True
    holder.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    app.processEvents()

    check(
        len(holder.config.read_during_teardown) == 0,
        f"KWin.readConfig must NEVER be called during teardown, got {holder.config.read_during_teardown}",
    )
    invoke("checkAfterUnload")

    # Collect harness assertions and verify zero JS runtime exceptions.
    raw_problems = harness.property("problems")
    if hasattr(raw_problems, "toVariant"):
        raw_problems = raw_problems.toVariant()
    for problem in list(raw_problems or []):
        failures.append(str(problem))

    thrown = [m for m in messages if "TypeError" in m or "ReferenceError" in m]
    check(not thrown, f"no JS exceptions during lifecycle/unload, got {thrown}")

    harness.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    app.processEvents()

    if failures:
        for failure in failures:
            print("FAIL presentation_test.py: " + failure)
        return 1

    print("presentation_test.py: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
