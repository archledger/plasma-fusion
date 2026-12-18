#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offscreen Qt QML test suite for plasmafusion-scratchpad.

Exercises the real declarative KWin script (main.qml + Scratchpad.js) against the stand-in
org.kde.kwin module, verifies metadata/KConfigXT/config.ui consistency, and simulates KWin's
DeclarativeScript teardown order (context torn down before script root destruction).

    TMPDIR=/var/tmp QT_QPA_PLATFORM=offscreen python3 packages/kwin/tests/offscreen/scratchpad_test.py [PACKAGES_KWIN_DIR]
"""
import json
import os
import sys
import xml.etree.ElementTree as ET

from PySide6.QtCore import QCoreApplication, QEvent, QObject, QTimer, QUrl, Slot, qInstallMessageHandler
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlContext, QQmlEngine

from render import I18n


class ScriptConfig(QObject):
    """Stand-in for KWin's declarative script context object (KWin.readConfig)."""

    def __init__(self):
        super().__init__()
        self.settings = {}
        self.forbidden = False
        self.forbidden_reads = []

    @Slot(str, "QVariant", result="QVariant")
    def readConfig(self, key, fallback):
        if self.forbidden:
            self.forbidden_reads.append(key)
            raise RuntimeError(f"KWin.readConfig({key!r}) called after teardown began")
        return self.settings.get(key, fallback)

    @Slot(str, "QVariant")
    def setConfig(self, key, value):
        self.settings[key] = value

    @Slot()
    def resetConfig(self):
        self.settings = {}


class KWinScript(QObject):
    """Mirrors KWin's DeclarativeScript ownership order (context child created first, so
    deleteLater() tears down the script context carrying KWin before the root QML object)."""

    def __init__(self, engine):
        super().__init__()
        self.context = QQmlContext(engine.rootContext(), self)
        self.component = QQmlComponent(engine, self)
        self.config = ScriptConfig()
        self.config.setParent(self)
        self.context.setContextProperty("KWin", self.config)

    def make(self, url):
        self.component.loadUrl(QUrl(url))
        if self.component.status() != QQmlComponent.Ready:
            print("FAIL scratchpad_test.py: script failed to load: "
                  + "; ".join(e.toString() for e in self.component.errors()))
            return None
        made = self.component.create(self.context)
        if made is not None:
            made.setParent(self)
        return made


def check_package_files(pkg_dir, check):
    """Validate metadata.json, main.xml (flat group) and config.ui kcfg_* defaults."""
    meta = json.loads(open(os.path.join(pkg_dir, "metadata.json"), encoding="utf-8").read())
    check(meta.get("KPackageStructure") == "KWin/Script", "metadata KPackageStructure is KWin/Script")
    plugin = meta.get("KPlugin", {})
    check(plugin.get("Id") == "plasmafusion-scratchpad", "metadata KPlugin.Id is plasmafusion-scratchpad")
    check(plugin.get("EnabledByDefault") is False, "metadata EnabledByDefault is false")
    check(meta.get("X-Plasma-API") == "declarativescript", "metadata X-Plasma-API is declarativescript")
    check(meta.get("X-Plasma-MainScript") == "ui/main.qml", "metadata X-Plasma-MainScript is ui/main.qml")
    check(meta.get("X-KDE-ConfigModule") == "kwin/effects/configs/kcm_kwin4_genericscripted",
          "metadata X-KDE-ConfigModule is kcm_kwin4_genericscripted")

    xml_root = ET.parse(os.path.join(pkg_dir, "contents", "config", "main.xml")).getroot()
    groups = xml_root.findall("{*}group")
    check(len(groups) == 1 and groups[0].attrib.get("name") == "",
          "main.xml uses a single flat <group name=\"\"> so KWin.readConfig sees KCM keys")

    entries = {e.attrib["name"]: e for e in groups[0].findall("{*}entry")}
    check(set(entries.keys()) == {"WidthPercent", "HeightPercent", "Position", "AutoHideOnBlur"},
          f"main.xml has the four expected keys, got {sorted(entries.keys())}")
    check(entries["WidthPercent"].find("{*}default").text == "72", "main.xml WidthPercent default is 72")
    check(entries["HeightPercent"].find("{*}default").text == "62", "main.xml HeightPercent default is 62")
    check(entries["Position"].find("{*}default").text == "top", "main.xml Position default is top")
    check(entries["AutoHideOnBlur"].find("{*}default").text == "false", "main.xml AutoHideOnBlur default is false")

    ui_root = ET.parse(os.path.join(pkg_dir, "contents", "ui", "config.ui")).getroot()
    ui_widgets = {w.attrib["name"]: w for w in ui_root.findall(".//widget") if w.attrib.get("name", "").startswith("kcfg_")}
    check(set(ui_widgets.keys()) == {"kcfg_WidthPercent", "kcfg_HeightPercent", "kcfg_Position", "kcfg_AutoHideOnBlur"},
          f"config.ui kcfg_* widgets match main.xml, got {sorted(ui_widgets.keys())}")
    check(ui_widgets["kcfg_WidthPercent"].find("property[@name='value']/number").text == "72",
          "config.ui kcfg_WidthPercent default matches 72")
    check(ui_widgets["kcfg_HeightPercent"].find("property[@name='value']/number").text == "62",
          "config.ui kcfg_HeightPercent default matches 62")
    check(ui_widgets["kcfg_AutoHideOnBlur"].find("property[@name='checked']/bool").text == "false",
          "config.ui kcfg_AutoHideOnBlur default matches false")
    check(len(ui_widgets["kcfg_Position"].findall("item")) == 2,
          "config.ui kcfg_Position offers two placement choices (top, center)")


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    repo = os.path.abspath(os.path.join(here, "..", "..", "..", ".."))
    packages_kwin = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(repo, "packages", "kwin")
    pkg_dir = os.path.join(packages_kwin, "scripts", "plasmafusion-scratchpad")

    failures = []
    checks = [0]

    def check(condition, message):
        checks[0] += 1
        if not condition:
            failures.append(message)

    check_package_files(pkg_dir, check)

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
    engine.rootContext().setContextProperty("packagesRoot", packages_kwin)
    config = ScriptConfig()
    engine.rootContext().setContextProperty("KWin", config)

    component = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(here, "scratchpad-harness.qml")))
    if component.status() != QQmlComponent.Ready:
        print("FAIL scratchpad_test.py: harness failed to load: "
              + "; ".join(e.toString() for e in component.errors()))
        return 1

    # Scenario 1: full functional + safety suite
    before = len(messages)
    main_inst = component.createWithInitialProperties({"scenario": "main"})
    QTimer.singleShot(5000, app.quit)
    if not main_inst.property("done"):
        getattr(main_inst, "doneChanged").connect(app.quit)
        app.exec()
    check(bool(main_inst.property("done")), "main scenario completed")
    checks[0] += int(main_inst.property("checks") or 0)
    for problem in list(main_inst.property("problems").toVariant() or []):
        failures.append("main: " + str(problem))
    thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
    check(not thrown, f"main: zero QML TypeError/ReferenceError, got {thrown}")
    main_inst.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    app.processEvents()

    # Scenario 2: KWin-accurate DeclarativeScript teardown / unload
    before = len(messages)
    holder = KWinScript(engine)
    holder.config.settings["AutoHideOnBlur"] = True
    unload_inst = component.createWithInitialProperties({"scenario": "unload"})
    state = {"made": False, "gone": False}

    def drive():
        if not state["made"] and unload_inst.property("scriptWanted"):
            state["made"] = True
            unload_inst.setProperty("kwinScript", holder.make(unload_inst.property("scriptWanted")))
        if state["made"] and not state["gone"] and unload_inst.property("unloadWanted"):
            state["gone"] = True
            # Forbid any KWin.readConfig call once KWin begins unloading the script.
            holder.config.forbidden = True
            holder.deleteLater()
            QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
            app.processEvents()
            unload_inst.setProperty("unloaded", True)
        if unload_inst.property("done"):
            QTimer.singleShot(50, app.quit)
        else:
            QTimer.singleShot(20, drive)

    QTimer.singleShot(20, drive)
    QTimer.singleShot(5000, app.quit)
    app.exec()

    check(state["gone"], "unload: script was unloaded via KWinScript.deleteLater()")
    check(bool(unload_inst.property("done")), "unload: scenario completed")
    check(not holder.config.forbidden_reads,
          f"unload: KWin.readConfig never called during teardown, got {holder.config.forbidden_reads}")
    checks[0] += int(unload_inst.property("checks") or 0)
    for problem in list(unload_inst.property("problems").toVariant() or []):
        failures.append("unload: " + str(problem))
    thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
    check(not thrown, f"unload: zero QML TypeError/ReferenceError, got {thrown}")
    unload_inst.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    app.processEvents()

    if failures:
        for f in failures:
            print("FAIL scratchpad_test.py: " + f)
        return 1
    print(f"scratchpad_test.py: {checks[0]} checks passed, 0 failures")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
