#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Test tooling (not installed): render the module's QML offscreen with a stand-in for the C++
module object, to check the layout against the board without a Plasma session.

    tests/offscreen_preview.py OUT.png [dark|light] [--state key=value ...] [--width 468] [--height 560] [--font-pt 9.75] [--report]
                               [--open-dropdown N]

Uses the system Qt (PySide6 6.11 = Plasma's Qt), Kirigami, KCMUtils QML and the KDE platform
theme with a private XDG_CONFIG_HOME whose kdeglobals holds the Plasma Fusion colour scheme and
fonts (packages/color-schemes). Prints the window's QML warnings. --state sets values of the
stand-in module (every property of PlasmaFusionKcm, for example style, glass, tabletMode,
shellRunning, dockAvailable, powerCritical, errorText, infoText). The page's QML and the shared
packages/common/FusionMetrics.qml are copied into one directory first, as the module's
resources hold them. --report prints, once the page is laid out, where its content column is
("REPORT {json}": its x and width in the page's content item, that item's width, and its x and
width in the window).
--navigation prints "REPORT_NAVIGATION {json}" with the section navigation's state, after the
steps asked for (--scroll-roundtrip, --rapid-switch, --focus-switch) have finished. "pending" lists
steps still unfinished 15 s (--report-deadline) after the report's first attempt; "stepErrors" maps
each step that raised to its error, "stepSkipped" how many of its later actions were skipped. The
test hooks --step-delay, --step-hang and --step-fail make the steps late, unfinished or failing,
to check that ordering.
--sharing ACTION opens Export for sharing's preview with the keyboard and prints "REPORT_SHARING
{json}" (its rows, choices, problem, Save Copy… button, Tab order, the shown nodes of Qt's
accessibility interface with their roles and names, and the calls the page made), then does ACTION
and prints "REPORT_SHARING_AFTER {json}". Accessibility is switched on as a screen reader would.
The stand-in's preview has every section; --state sharingProblemText=..., sharingSetsReadable=false
and sharingQuickSettings=false change it. The file pickers start in a private Documents folder.
Environment: PFKM_TMP (directory for the private configuration, default the system temp
directory), PFKM_THEME (Qt platform theme, default kde).
"""
import argparse
import configparser
import json
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
UI = os.path.join(HERE, "..", "src", "ui")
COMMON = os.path.join(ROOT, "packages", "common")


def write_kdeglobals(config_home, variant, font_pt=9.75):
    scheme = "PlasmaFusionDark" if variant == "dark" else "PlasmaFusionLight"
    src = os.path.join(ROOT, "packages", "color-schemes", scheme + ".colors")
    cp = configparser.RawConfigParser(strict=False, interpolation=None)
    cp.optionxform = str
    cp.read(src)
    lines = ["[General]", "ColorScheme=" + scheme,
             "font=Manrope,%g,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0" % font_pt, "",
             "[KDE]", "widgetStyle=Breeze", ""]
    for section in cp.sections():
        if section.startswith("Colors:") or section.startswith("WM"):
            lines.append("[%s]" % section.replace(":Inactive", "][Inactive"))
            for k, v in cp.items(section):
                lines.append("%s=%s" % (k, v))
            lines.append("")
    with open(os.path.join(config_home, "kdeglobals"), "w") as f:
        f.write("\n".join(lines))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("variant", nargs="?", default="dark")
    ap.add_argument("--state", nargs="*", default=[])
    ap.add_argument("--width", type=int, default=468)
    ap.add_argument("--height", type=int, default=560)
    ap.add_argument("--font-pt", type=float, default=9.75, help="UI font size (the text scale is pt / 9.75)")
    ap.add_argument("--report", action="store_true", help="print where the page's content column is")
    ap.add_argument("--navigation", action="store_true", help="report section navigation and visible section titles")
    ap.add_argument("--section", type=int, default=None, help="select a settings section before reporting")
    ap.add_argument("--section-roundtrip", action="store_true", help="visit every section before reporting")
    ap.add_argument("--scroll-roundtrip", action="store_true", help="leave and restore a scrolled section")
    ap.add_argument("--rapid-switch", action="store_true", help="check saved scroll offsets during same-turn navigation")
    ap.add_argument("--focus-switch", action="store_true", help="switch sections while a setting has keyboard focus")
    # Test hooks for the report's ordering (section_page_test.py), as a starved event loop or a
    # broken step would behave.
    ap.add_argument("--step-delay", type=int, default=0,
                    help="delay every later action of the navigation steps by this many ms")
    ap.add_argument("--step-hang", default="", choices=("", "scroll", "rapid", "focus"),
                    help="never mark this navigation step finished")
    ap.add_argument("--step-fail", default="", choices=("", "scroll", "rapid", "focus"),
                    help="raise in this navigation step's first later action")
    ap.add_argument("--report-deadline", type=float, default=15,
                    help="seconds the navigation report waits for unfinished steps")
    ap.add_argument("--open-dropdown", type=int, default=-1,
                    help="open the Nth drop-down's list (0: the first) and print where it is (REPORT_DROPDOWN)")
    ap.add_argument("--gestures", action="store_true",
                    help="print the touchpad gesture rows: label, choice and note, the one-row switch and the"
                         " stand-in module's values (REPORT_GESTURES)")
    ap.add_argument("--rows", action="store_true",
                    help="print the page's choice and switch rows (text, choice or state, labels, note) and the stand-in"
                         " module's dock values (REPORT_ROWS)")
    ap.add_argument("--act", action="append", default=[], metavar="ROW[=N]",
                    help="first do what a click does on the row with that text: a switch row toggles, a choice row"
                         " picks its Nth choice (repeatable)")
    ap.add_argument("--act-delay", type=int, default=0,
                    help="delay each --act step via QTest.qWait by this many ms (regression hook for interaction gates)")
    ap.add_argument("--key-dropdown", nargs=2, metavar=("N", "KEY"),
                    help="first give the Nth drop-down the focus and press KEY in it (Qt's key name: Down, Up, End)")
    ap.add_argument("--sharing", default="",
                    choices=("", "show", "toggle", "escape", "cancel", "picker-cancel", "save", "reopen"),
                    help="open Export for sharing's preview with the keyboard and print it with its Tab order"
                         " (REPORT_SHARING), then: show keeps it open for the picture, toggle checks both choices with"
                         " the keyboard, escape and cancel close it, picker-cancel and save choose Save Copy… and"
                         " cancel or accept the file picker, reopen chooses Save Copy…, cancels the picker and"
                         " presses Preview… again before the preview has closed, then presses the new one's Cancel")
    args = ap.parse_args()

    config_home = tempfile.mkdtemp(prefix="pfkm-cfg-", dir=os.environ.get("PFKM_TMP"))
    write_kdeglobals(config_home, args.variant, args.font_pt)
    # The file pickers start in Documents: a private one, so that no real folder is listed.
    os.makedirs(os.path.join(config_home, "Documents"))
    with open(os.path.join(config_home, "user-dirs.dirs"), "w") as f:
        f.write('XDG_DOCUMENTS_DIR="%s"\n' % os.path.join(config_home, "Documents"))
    os.environ["XDG_CONFIG_HOME"] = config_home
    os.environ["QT_QPA_PLATFORM"] = "offscreen"
    os.environ.setdefault("QT_QUICK_BACKEND", "software")
    os.environ["QT_QPA_PLATFORMTHEME"] = os.environ.get("PFKM_THEME", "kde")
    os.environ["QT_QUICK_CONTROLS_STYLE"] = "org.kde.desktop"
    fonts = os.path.join(ROOT, "fonts")

    from PySide6.QtCore import QObject, Property, Signal, Slot, QUrl, QTimer
    from PySide6.QtGui import QGuiApplication, QColor, QFontDatabase
    from PySide6.QtQml import QQmlApplicationEngine

    app = QGuiApplication(sys.argv)
    if args.sharing:
        # As a session with a screen reader has it (offscreen has no AT-SPI bridge): Qt Quick then
        # gives its controls their accessible roles and names, read back by sharing_accessible().
        from PySide6.QtGui import QAccessible
        QAccessible.setActive(True)
    for sub in ("manrope/static", "spacegrotesk/static"):
        d = os.path.join(fonts, sub)
        for f in sorted(os.listdir(d)):
            QFontDatabase.addApplicationFont(os.path.join(d, f))

    state = {"style": 1, "accentMode": 0, "accentColor": "#00000000", "buttonStyle": 0,
             "systemMeters": False, "metersAvailable": True,
             "magnify": True, "globalMenu": True, "hotCorner": False, "shellLoading": False, "shellRunning": True,
             "dockAvailable": True, "topBarAvailable": True, "topBarHidingAvailable": True, "liveChipsAvailable": True, "decorationInstalled": False,
             "fusionDecoration": False,
             "errorText": "", "infoText": "",
             "snapTrigger": 0, "keepAboveBorder": True, "shadowCsd": False, "shadowCsdAvailable": True, "activeWindowBorder": False,
             "tilingGap": 8, "tilingMasterFraction": 50, "tilingSmartGaps": False,
             "tilingLayoutOsd": True, "tilingDefaultLayout": "floating", "tilingAutoFloatApps": "",
             "tilingShortcutPreset": 0, "dynamicTilingAvailable": True, "tilingShortcutNote": "",
             "glass": 0, "highContrast": False, "reduceMotion": False, "magnifiedSize": 62, "dockSize": 1,
             "dockPosition": 0, "groupWindows": True,
             "solidTopBar": True, "topBarAutoHide": False, "alwaysShowIsland": False, "everyScreen": True,
             "everyDock": False, "desktopIcons": True, "iconSize": 2, "dndBehavior": 0,
             "lighterOnCritical": True, "tabletMode": 0, "tabletApps": 0, "tabletDock": 0, "keyboardPolicy": 0,
             "quickSettingsWidth": 356,
             "edgeLeft": False, "edgeRight": False, "homeIndicator": True,
             "launcherAvailable": True, "launcherRecentFiles": True, "launcherRecentApps": True, "launcherPlaces": True,
             "launcherRecentFilesMixed": False, "launcherRecentAppsMixed": False, "launcherPlacesMixed": False,
             "fileContentIndexing": True,
             "iconsMode": 1, "lockNotifications": True, "lockNotificationSummaries": False,
             "quickSettingsAvailable": True, "folderAvailable": True, "highContrastAvailable": True,
             "previousDesktopAvailable": True, "topBarScriptAvailable": True, "tabletModeAvailable": True,
             "tabletModeActive": False, "powerCritical": False, "fusionLookAndFeel": True, "busy": False,
             "settingsFileAvailable": True, "needsSave": False,
             "gestureSwipeUp": 1, "gestureSwipeDown": 2, "gestureSwipeLeft": 0, "gestureSwipeRight": 0,
             "gesturePinchIn": 5, "gesturePinchOut": 2, "desktopsInOneRow": True,
             "gestureSidewaysShared": False, "gestureUpDownShared": False, "snapScriptOn": True,
             # The export for sharing's stand-in: why the copy cannot be made, whether the
             # Workspace Sets could be read and whether a Quick Settings widget was found.
             "sharingProblemText": "", "sharingSetsReadable": True, "sharingQuickSettings": True}
    for kv in args.state:
        k, v = kv.split("=", 1)
        cur = state[k]
        state[k] = (v == "true") if isinstance(cur, bool) else int(v) if isinstance(cur, int) else v

    class Kcm(QObject):
        changed = Signal()

        def __init__(self):
            super().__init__()
            self.s = dict(state)
            self.calls = []
            self.held = False
            self.include = {"snippets": False, "sets": False}

        def _get(name):
            return lambda self: self.s[name]

        def _set(name):
            def setter(self, v):
                self.s[name] = v
                self.changed.emit()
            return setter

        name = Property(str, lambda self: "Plasma Fusion", constant=True)
        style = Property(int, _get("style"), _set("style"), notify=changed)
        accentMode = Property(int, _get("accentMode"), notify=changed)
        accentColor = Property(QColor, lambda self: QColor(self.s["accentColor"]), notify=changed)
        wallpaperColor = Property(QColor, lambda self: QColor(self.s["accentColor"]), notify=changed)
        buttonStyle = Property(int, _get("buttonStyle"), _set("buttonStyle"), notify=changed)
        magnify = Property(bool, _get("magnify"), _set("magnify"), notify=changed)
        globalMenu = Property(bool, _get("globalMenu"), _set("globalMenu"), notify=changed)
        hotCorner = Property(bool, _get("hotCorner"), _set("hotCorner"), notify=changed)
        systemMeters = Property(bool, _get("systemMeters"), _set("systemMeters"), notify=changed)
        metersAvailable = Property(bool, _get("metersAvailable"), notify=changed)
        shellLoading = Property(bool, _get("shellLoading"), notify=changed)
        shellRunning = Property(bool, _get("shellRunning"), notify=changed)
        dockAvailable = Property(bool, _get("dockAvailable"), notify=changed)
        topBarAvailable = Property(bool, _get("topBarAvailable"), notify=changed)
        topBarHidingAvailable = Property(bool, _get("topBarHidingAvailable"), notify=changed)
        liveChipsAvailable = Property(bool, _get("liveChipsAvailable"), notify=changed)
        decorationInstalled = Property(bool, _get("decorationInstalled"), notify=changed)
        fusionDecoration = Property(bool, _get("fusionDecoration"), notify=changed)
        errorText = Property(str, _get("errorText"), notify=changed)
        infoText = Property(str, _get("infoText"), notify=changed)
        snapTrigger = Property(int, _get("snapTrigger"), _set("snapTrigger"), notify=changed)
        keepAboveBorder = Property(bool, _get("keepAboveBorder"), _set("keepAboveBorder"), notify=changed)
        shadowCsd = Property(bool, _get("shadowCsd"), _set("shadowCsd"), notify=changed)
        shadowCsdAvailable = Property(bool, _get("shadowCsdAvailable"), notify=changed)
        activeWindowBorder = Property(bool, _get("activeWindowBorder"), _set("activeWindowBorder"), notify=changed)
        tilingGap = Property(int, _get("tilingGap"), _set("tilingGap"), notify=changed)
        tilingMasterFraction = Property(int, _get("tilingMasterFraction"), _set("tilingMasterFraction"), notify=changed)
        tilingSmartGaps = Property(bool, _get("tilingSmartGaps"), _set("tilingSmartGaps"), notify=changed)
        tilingLayoutOsd = Property(bool, _get("tilingLayoutOsd"), _set("tilingLayoutOsd"), notify=changed)
        tilingDefaultLayout = Property(str, _get("tilingDefaultLayout"), _set("tilingDefaultLayout"), notify=changed)
        tilingAutoFloatApps = Property(str, _get("tilingAutoFloatApps"), _set("tilingAutoFloatApps"), notify=changed)
        tilingShortcutPreset = Property(int, _get("tilingShortcutPreset"), _set("tilingShortcutPreset"), notify=changed)
        dynamicTilingAvailable = Property(bool, _get("dynamicTilingAvailable"), notify=changed)
        tilingShortcutNote = Property(str, _get("tilingShortcutNote"), notify=changed)
        glass = Property(int, _get("glass"), _set("glass"), notify=changed)
        highContrast = Property(bool, _get("highContrast"), _set("highContrast"), notify=changed)
        reduceMotion = Property(bool, _get("reduceMotion"), _set("reduceMotion"), notify=changed)
        iconsMode = Property(int, _get("iconsMode"), _set("iconsMode"), notify=changed)
        fileContentIndexing = Property(bool, _get("fileContentIndexing"), _set("fileContentIndexing"), notify=changed)
        lockNotifications = Property(bool, _get("lockNotifications"), _set("lockNotifications"), notify=changed)
        lockNotificationSummaries = Property(bool, _get("lockNotificationSummaries"), _set("lockNotificationSummaries"), notify=changed)
        magnifiedSize = Property(int, _get("magnifiedSize"), _set("magnifiedSize"), notify=changed)
        dockSize = Property(int, _get("dockSize"), _set("dockSize"), notify=changed)
        dockPosition = Property(int, _get("dockPosition"), _set("dockPosition"), notify=changed)
        groupWindows = Property(bool, _get("groupWindows"), _set("groupWindows"), notify=changed)
        solidTopBar = Property(bool, _get("solidTopBar"), _set("solidTopBar"), notify=changed)
        topBarAutoHide = Property(bool, _get("topBarAutoHide"), _set("topBarAutoHide"), notify=changed)
        alwaysShowIsland = Property(bool, _get("alwaysShowIsland"), _set("alwaysShowIsland"), notify=changed)
        everyScreen = Property(bool, _get("everyScreen"), _set("everyScreen"), notify=changed)
        everyDock = Property(bool, _get("everyDock"), _set("everyDock"), notify=changed)
        desktopIcons = Property(bool, _get("desktopIcons"), _set("desktopIcons"), notify=changed)
        iconSize = Property(int, _get("iconSize"), _set("iconSize"), notify=changed)
        dndBehavior = Property(int, _get("dndBehavior"), _set("dndBehavior"), notify=changed)
        lighterOnCritical = Property(bool, _get("lighterOnCritical"), _set("lighterOnCritical"), notify=changed)
        tabletMode = Property(int, _get("tabletMode"), _set("tabletMode"), notify=changed)
        tabletApps = Property(int, _get("tabletApps"), _set("tabletApps"), notify=changed)
        tabletDock = Property(int, _get("tabletDock"), _set("tabletDock"), notify=changed)
        keyboardPolicy = Property(int, _get("keyboardPolicy"), _set("keyboardPolicy"), notify=changed)
        quickSettingsWidth = Property(int, _get("quickSettingsWidth"), _set("quickSettingsWidth"), notify=changed)
        edgeLeft = Property(bool, _get("edgeLeft"), _set("edgeLeft"), notify=changed)
        edgeRight = Property(bool, _get("edgeRight"), _set("edgeRight"), notify=changed)
        homeIndicator = Property(bool, _get("homeIndicator"), _set("homeIndicator"), notify=changed)
        launcherAvailable = Property(bool, _get("launcherAvailable"), notify=changed)
        launcherRecentFiles = Property(bool, _get("launcherRecentFiles"), _set("launcherRecentFiles"), notify=changed)
        launcherRecentApps = Property(bool, _get("launcherRecentApps"), _set("launcherRecentApps"), notify=changed)
        launcherPlaces = Property(bool, _get("launcherPlaces"), _set("launcherPlaces"), notify=changed)
        launcherRecentFilesMixed = Property(bool, _get("launcherRecentFilesMixed"), notify=changed)
        launcherRecentAppsMixed = Property(bool, _get("launcherRecentAppsMixed"), notify=changed)
        launcherPlacesMixed = Property(bool, _get("launcherPlacesMixed"), notify=changed)
        quickSettingsAvailable = Property(bool, _get("quickSettingsAvailable"), notify=changed)
        folderAvailable = Property(bool, _get("folderAvailable"), notify=changed)
        highContrastAvailable = Property(bool, _get("highContrastAvailable"), notify=changed)
        previousDesktopAvailable = Property(bool, _get("previousDesktopAvailable"), notify=changed)
        topBarScriptAvailable = Property(bool, _get("topBarScriptAvailable"), notify=changed)
        tabletModeAvailable = Property(bool, _get("tabletModeAvailable"), notify=changed)
        tabletModeActive = Property(bool, _get("tabletModeActive"), notify=changed)
        powerCritical = Property(bool, _get("powerCritical"), notify=changed)
        fusionLookAndFeel = Property(bool, _get("fusionLookAndFeel"), notify=changed)
        busy = Property(bool, _get("busy"), notify=changed)
        settingsFileAvailable = Property(bool, _get("settingsFileAvailable"), notify=changed)
        needsSave = Property(bool, _get("needsSave"), notify=changed)
        gestureSwipeUp = Property(int, _get("gestureSwipeUp"), _set("gestureSwipeUp"), notify=changed)
        gestureSwipeDown = Property(int, _get("gestureSwipeDown"), _set("gestureSwipeDown"), notify=changed)
        gestureSwipeLeft = Property(int, _get("gestureSwipeLeft"), _set("gestureSwipeLeft"), notify=changed)
        gestureSwipeRight = Property(int, _get("gestureSwipeRight"), _set("gestureSwipeRight"), notify=changed)
        gesturePinchIn = Property(int, _get("gesturePinchIn"), _set("gesturePinchIn"), notify=changed)
        gesturePinchOut = Property(int, _get("gesturePinchOut"), _set("gesturePinchOut"), notify=changed)
        desktopsInOneRow = Property(bool, _get("desktopsInOneRow"), _set("desktopsInOneRow"), notify=changed)
        gestureSidewaysShared = Property(bool, _get("gestureSidewaysShared"), notify=changed)
        gestureUpDownShared = Property(bool, _get("gestureUpDownShared"), notify=changed)
        snapScriptOn = Property(bool, _get("snapScriptOn"), notify=changed)

        # Export for sharing: a preview as the module's previewSharingExport reads it (counts
        # only), the two choices, and the calls the page makes (in "calls").
        def _sharing_sections(self):
            if not self.held:
                return []

            def row(section, label, summary, included=True, optional=False, readable=True, **numbers):
                return dict(section=section, label=label, summary=summary, included=included, optional=optional,
                            readable=readable, **numbers)

            sets_in = self.include["sets"] and self.s["sharingSetsReadable"]
            rows = [row("settings", "Settings", "52 settings", count=52),
                    row("layout", "Panels", "2 panels, 3 widgets" + ("" if sets_in else ", 6 Workspace Set references removed"),
                        panels=2, widgets=3, referencesRemoved=0 if sets_in else 6),
                    row("shortcuts", "Shortcuts", "12 shortcuts", count=12),
                    row("app-pairs", "App Pairs", "1 pair", count=1)]
            if not self.s["sharingSetsReadable"]:
                rows.append(row("workspace-sets", "Workspace Sets", "Left out (could not be read)", False, True, False))
            else:
                rows.append(row("workspace-sets", "Workspace Sets", "1 set" if sets_in else "Left out (1 set)", sets_in, True,
                                count=1))
            rows.append(row("desktop-layouts", "Desktop layouts", "1 desktop", count=1))
            if self.s["sharingQuickSettings"]:
                snippets_in = self.include["snippets"]
                rows += [row("quick-settings", "Quick Settings", "Custom order of 3 tiles", count=3),
                         row("snippets", "Clipboard snippets", "1 snippet" if snippets_in else "Left out (1 snippet)", snippets_in,
                             True, count=1)]
            return rows

        def _set_include(self, key, value):
            self.include[key] = bool(value)
            self.changed.emit()

        sharingSections = Property("QVariantList", _sharing_sections, notify=changed)
        sharingIncludeSnippets = Property(bool, lambda self: self.include["snippets"],
                                          lambda self, v: self._set_include("snippets", v), notify=changed)
        sharingIncludeWorkspaceSets = Property(bool, lambda self: self.include["sets"],
                                               lambda self, v: self._set_include("sets", v), notify=changed)
        sharingProblem = Property(str, lambda self: self.s["sharingProblemText"] if self.held else "", notify=changed)

        @Slot(result=bool)
        def previewSharingExport(self):
            self.calls.append(["previewSharingExport"])
            self.held = True
            self.include.update(snippets=False, sets=False)
            self.changed.emit()
            return True

        @Slot(str, result=bool)
        def exportForSharing(self, location):
            self.calls.append(["exportForSharing", location])
            self.held = False
            self.include.update(snippets=False, sets=False)
            self.changed.emit()
            return True

        @Slot()
        def cancelSharingExport(self):
            self.calls.append(["cancelSharingExport"])
            self.held = False
            self.include.update(snippets=False, sets=False)
            self.changed.emit()

        @Slot()
        def restorePreviousDesktop(self):
            pass

        @Slot()
        def resetLayout(self):
            pass

        @Slot(str, result=bool)
        def exportSettings(self, location):
            return True

        @Slot(str)
        def importSettings(self, location):
            pass

        @Slot()
        def setSchemeAccent(self):
            self.s["accentMode"] = 0
            self.changed.emit()

        @Slot(QColor)
        def setCustomAccent(self, c):
            self.s["accentMode"] = 1
            self.s["accentColor"] = c.name()
            self.changed.emit()

        @Slot()
        def useFusionDecoration(self):
            self.s["fusionDecoration"] = True
            self.changed.emit()

        @Slot()
        def setWallpaperAccent(self):
            self.s["accentMode"] = 2
            self.changed.emit()

    class I18n(QObject):
        # Stand-in for KLocalizedContext: the untranslated text.
        @Slot(str, result=str)
        def i18n(self, text):
            return text

        @Slot(str, str, result=str)
        @Slot(str, str, str, result=str)
        @Slot(str, str, str, str, result=str)
        def i18nc(self, context, text, arg=None, arg2=None):
            text = text if arg is None else text.replace("%1", arg)
            return text if arg2 is None else text.replace("%2", arg2)

    import shutil
    ui_dir = os.path.join(config_home, "ui")
    shutil.copytree(UI, ui_dir)
    shutil.copy(os.path.join(COMMON, "FusionMetrics.qml"), ui_dir)

    kcm = Kcm()
    i18n = I18n()
    engine = QQmlApplicationEngine()
    engine.rootContext().setContextProperty("kcm", kcm)
    engine.rootContext().setContextObject(i18n)
    warnings = []
    engine.warnings.connect(lambda ws: warnings.extend(w.toString() for w in ws))
    qml = """
import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
QQC2.ApplicationWindow {
    width: %d; height: %d; visible: true
    color: Kirigami.Theme.backgroundColor
    Loader { anchors.fill: parent; source: "%s" }
}
""" % (args.width, args.height, QUrl.fromLocalFile(os.path.join(ui_dir, "main.qml")).toString())
    path = os.path.join(config_home, "harness.qml")
    with open(path, "w") as f:
        f.write(qml)
    engine.load(QUrl.fromLocalFile(path))
    if not engine.rootObjects():
        print("\n".join(warnings))
        return 1
    from PySide6.QtQuick import QQuickWindow
    from shiboken6 import Shiboken
    root = engine.rootObjects()[0]
    win = Shiboken.wrapInstance(Shiboken.getCppPointer(root)[0], QQuickWindow)

    def settings_page():
        return root.findChild(QObject, "settingsRoot")

    def select_section(index):
        from PySide6.QtQml import QQmlEngine, QQmlExpression
        page = settings_page()
        if page is not None:
            expression = QQmlExpression(QQmlEngine.contextForObject(page), page, "selectSection(%d)" % index)
            expression.evaluate()
            if expression.hasError():
                raise RuntimeError(expression.error().toString())

    def page_evaluate(text):
        from PySide6.QtQml import QQmlEngine, QQmlExpression
        page = settings_page()
        expression = QQmlExpression(QQmlEngine.contextForObject(page), page, text)
        value, _ = expression.evaluate()
        if expression.hasError():
            raise RuntimeError(expression.error().toString())
        return value

    def prepare_section():
        if args.section_roundtrip:
            for index in range(5):
                select_section(index)
        if args.section is not None:
            select_section(args.section)
        elif args.sharing:
            select_section(4)
        elif args.gestures or args.key_dropdown or args.open_dropdown >= 0:
            select_section(2)
        elif args.rows or args.act:
            select_section(1)
        else:
            select_section(0)

    # The navigation steps schedule their own later actions, so on a busy host they can end after
    # any fixed report time. The report waits for every step that was asked for (up to a deadline,
    # then names the unfinished ones), and the grab that quits waits for the report. A step that
    # raises ends at once: its error is reported and its later actions are skipped. The report also
    # waits until every scheduled action has run or been skipped, so what ran is complete.
    pending_steps = set()
    step_errors = {}
    step_calls = {}
    step_skipped = {}
    scheduled = []
    report_done = []
    report_deadline = []

    def step(name, action):
        def run():
            if name in step_errors:
                step_skipped[name] = step_skipped.get(name, 0) + 1
                return
            step_calls[name] = step_calls.get(name, 0) + 1
            try:
                if name == args.step_fail and step_calls[name] == 2:
                    raise RuntimeError("--step-fail " + name)
                action()
            except Exception as error:  # reported below; the test fails on it
                import traceback
                traceback.print_exc()
                step_errors[name] = repr(error)
                pending_steps.discard(name)
        return run

    def later(ms, name, action):
        run = step(name, action)

        def fire():
            scheduled.remove(fire)
            run()

        scheduled.append(fire)
        QTimer.singleShot(ms + args.step_delay, fire)

    def finish_step(name):
        if name != args.step_hang:
            pending_steps.discard(name)

    def navigation_report():
        import time
        if not report_deadline:
            report_deadline.append(time.monotonic() + args.report_deadline)
        if (pending_steps or scheduled) and time.monotonic() < report_deadline[0]:
            QTimer.singleShot(50, navigation_report)
            return
        try:
            write_navigation_report()
        finally:
            report_done.append(True)

    def write_navigation_report():
        from PySide6.QtQuick import QQuickItem
        page = settings_page()
        if page is None:
            print("REPORT_NAVIGATION " + json.dumps({"available": False}))
            return
        nav = root.findChild(QQuickItem, "sectionNavigation")
        labels = nav.property("labels")
        if hasattr(labels, "toVariant"):
            labels = labels.toVariant()
        titles = [item.property("text") for item in root.findChildren(QQuickItem)
                  if item.metaObject().className().startswith("SectionTitle_QMLTYPE") and item.isVisible()]
        error = root.findChild(QQuickItem, "settingsError")
        info = root.findChild(QQuickItem, "settingsInfo")
        pending = root.findChild(QQuickItem, "pendingSettingsNote")
        print("REPORT_NAVIGATION " + json.dumps({
            "available": True, "labels": labels, "selected": page.property("currentSection"),
            "compact": nav.property("compact"), "titles": titles, "state": kcm.s,
            "errorVisible": error.isVisible(), "infoVisible": info.isVisible(),
            "pendingVisible": pending.isVisible(), "scroll": scroll_result,
            "rapid": rapid_result, "focus": focus_result, "pending": sorted(pending_steps),
            "stepErrors": step_errors, "stepSkipped": step_skipped, "warnings": warnings}))

    scroll_result = {}
    rapid_result = {}
    focus_result = {}

    def scroll_roundtrip():
        page_evaluate("flickable.contentY = 220")
        scroll_result["before"] = page_evaluate("flickable.contentY")
        select_section(4)
        later(100, "scroll", lambda: select_section(args.section if args.section is not None else 0))

        def finish():
            scroll_result["after"] = page_evaluate("flickable.contentY")
            finish_step("scroll")

        later(300, "scroll", finish)

    def rapid_switch():
        page_evaluate("flickable.contentY = 100")
        select_section(2)

        def remember_second():
            page_evaluate("flickable.contentY = 220")
            rapid_result["before"] = page_evaluate("flickable.contentY")
            select_section(1)

        def switch_twice():
            select_section(2)
            select_section(4)

        later(100, "rapid", remember_second)
        later(200, "rapid", switch_twice)
        later(300, "rapid", lambda: select_section(2))

        def finish():
            rapid_result["after"] = page_evaluate("flickable.contentY")
            finish_step("rapid")

        later(500, "rapid", finish)

    def focus_switch():
        from PySide6.QtCore import Qt
        from PySide6.QtQuick import QQuickItem
        from PySide6.QtTest import QTest
        row = next(item for item in root.findChildren(QQuickItem)
                   if item.metaObject().className().startswith("ToggleRow_QMLTYPE")
                   and item.property("text") == "Reduce motion")
        row.forceActiveFocus()
        focus_result["before"] = kcm.s["reduceMotion"]
        select_section(1)

        def press_after_switch():
            active = win.activeFocusItem()
            focus_result["visible"] = bool(active and active.isVisible() and active.isEnabled())
            QTest.keyClick(win, Qt.Key.Key_Space)
            focus_result["after"] = kcm.s["reduceMotion"]
            QTest.keyClick(win, Qt.Key.Key_Escape)

        def traverse_section():
            column = root.findChild(QQuickItem, "pageColumn")
            navigation = root.findChild(QQuickItem, "sectionNavigation")

            def within(item, ancestor):
                while item is not None:
                    if item is ancestor:
                        return True
                    item = item.parentItem()
                return False

            valid = True
            for _ in range(8):
                QTest.keyClick(win, Qt.Key.Key_Tab)
                active = win.activeFocusItem()
                valid = valid and bool(active and active.isVisible() and active.isEnabled())
                if within(active, column):
                    break
            focus_result["tabIntoSection"] = valid and within(active, column)
            QTest.keyClick(win, Qt.Key.Key_Backtab)
            focus_result["backtabToNavigation"] = within(win.activeFocusItem(), navigation)
            finish_step("focus")

        later(100, "focus", press_after_switch)
        later(350, "focus", traverse_section)

    # act() drives SpinRow clicks via QTest.mouseClick(), which spins nested Qt event loops; on a
    # busy host fixed-delay timers can fire mid-act(). Gate rows_report() on act_done and grab() on
    # act_done, rows_done, and report_done so no report or quit preempts an in-flight interaction.
    act_done = not args.act
    rows_done = not args.rows
    sharing_done = not args.sharing

    def grab():
        if not act_done or not rows_done or not sharing_done or (args.navigation and not report_done):
            QTimer.singleShot(50, grab)
            return
        try:
            img = win.grabWindow()
            img.save(args.out)
            if args.report:
                from PySide6.QtCore import QPointF
                from PySide6.QtQuick import QQuickItem
                column = root.findChild(QQuickItem, "pageColumn")
                edge = root.findChild(QQuickItem, "wallpaperPillEdge")
                pill_info = None
                if edge is not None:
                    repaints = []
                    edge.painted.connect(lambda: repaints.append(1))
                    win.devicePixelRatioChanged.emit()
                    win.grabWindow()
                    pill_info = {
                        "dpr": edge.property("dpr"),
                        "snappedLineWidth": edge.property("snappedLineWidth"),
                        "snappedOffset": edge.property("snappedOffset"),
                        "repaintedOnDprSignal": len(repaints) > 0,
                        "warnings": warnings,
                    }
                if column is None:
                    print("REPORT null")
                else:
                    at = column.mapToScene(QPointF(0, 0))
                    print("REPORT " + json.dumps({"x": column.x(), "width": column.width(),
                                                  "parentWidth": column.parentItem().width(),
                                                  "windowX": at.x(), "windowWidth": win.width(),
                                                  "wallpaperPill": pill_info}))
            for w in warnings:
                print("QML:", w)
        finally:
            app.quit()

    def open_dropdown():
        from PySide6.QtCore import QPointF
        from PySide6.QtQml import QQmlEngine, QQmlExpression
        from PySide6.QtQuick import QQuickItem
        drops = [i for i in root.findChildren(QQuickItem) if i.metaObject().className().startswith("DropDown_QMLTYPE")]
        if args.open_dropdown >= len(drops):
            print("REPORT_DROPDOWN null")
            return
        drop = drops[args.open_dropdown]
        # QQuickPopup has no Python type: the drop-down opens its list itself.
        QQmlExpression(QQmlEngine.contextForObject(drop), drop, "popup.open()").evaluate()
        at = drop.mapToScene(QPointF(0, 0))
        print("REPORT_DROPDOWN " + json.dumps({"x": at.x(), "y": at.y(), "width": drop.width(), "height": drop.height()}))

    def drop_downs():
        from PySide6.QtQuick import QQuickItem
        return [i for i in root.findChildren(QQuickItem) if i.metaObject().className().startswith("DropDown_QMLTYPE")]

    def press_key():
        from PySide6.QtCore import QEvent, Qt
        from PySide6.QtGui import QKeyEvent
        drop = drop_downs()[int(args.key_dropdown[0])]
        drop.forceActiveFocus()
        key = getattr(Qt.Key, "Key_" + args.key_dropdown[1])
        for kind in (QEvent.Type.KeyPress, QEvent.Type.KeyRelease):
            QGuiApplication.sendEvent(drop, QKeyEvent(kind, key, Qt.KeyboardModifier.NoModifier))

    def gesture_report():
        from PySide6.QtQuick import QQuickItem
        items = root.findChildren(QQuickItem)
        rows = [i for i in items if i.metaObject().className().startswith("DropDownRow_QMLTYPE")]
        switch = [i for i in items if i.metaObject().className().startswith("ToggleRow_QMLTYPE")
                  and i.property("text") == "Keep desktops in one row"]
        names = ("gestureSwipeUp", "gestureSwipeDown", "gestureSwipeLeft", "gestureSwipeRight", "gesturePinchIn",
                 "gesturePinchOut", "desktopsInOneRow")
        note = root.findChild(QQuickItem, "snapScriptOffNote")
        print("REPORT_GESTURES " + json.dumps({
            "rows": [{"text": r.property("text"), "index": r.property("currentIndex"), "note": r.property("note")}
                     for r in rows],
            "choices": [d.property("displayText") for d in drop_downs()],
            "oneRow": switch[0].property("checked") if switch else None,
            "snapOffNote": note.property("text") if note and note.property("visible") else None,
            "kcm": {n: kcm.s[n] for n in names}}))

    def choice_and_switch_rows():
        from PySide6.QtQuick import QQuickItem
        return [i for i in root.findChildren(QQuickItem)
                if i.metaObject().className().startswith(("ChoiceRow_QMLTYPE", "ToggleRow_QMLTYPE", "SpinRow_QMLTYPE", "TextRow_QMLTYPE"))]

    def act():
        nonlocal act_done
        from PySide6.QtCore import QPoint, QPointF, Qt
        from PySide6.QtQml import QQmlEngine, QQmlExpression
        from PySide6.QtQuick import QQuickItem
        from PySide6.QtTest import QTest
        try:
            for spec in args.act:
                if args.act_delay > 0:
                    QTest.qWait(args.act_delay)
                text, _, index = spec.partition("=")
                for row in choice_and_switch_rows():
                    cls = row.metaObject().className()
                    row_text = row.property("title") if cls.startswith(("SpinRow_QMLTYPE", "TextRow_QMLTYPE")) else row.property("text")
                    if row_text != text:
                        continue
                    if cls.startswith("ToggleRow_QMLTYPE"):
                        QQmlExpression(QQmlEngine.contextForObject(row), row, "requestToggle()").evaluate()
                    elif cls.startswith("TextRow_QMLTYPE"):
                        QQmlExpression(QQmlEngine.contextForObject(row), row, "textModified(%s)" % json.dumps(index)).evaluate()
                    elif cls.startswith("SpinRow_QMLTYPE"):
                        if index in ("+", "-"):
                            spin = next(
                                c for c in row.findChildren(QQuickItem)
                                if c.metaObject().className().startswith("QQuickSpinBox")
                            )
                            bw = float(spin.property("buttonWidth"))
                            local_x = spin.width() - bw / 2.0 if index == "+" else bw / 2.0
                            pt = spin.mapToScene(QPointF(local_x, spin.height() / 2.0))
                            vp_top = float(page_evaluate("flickable.mapToItem(null, 0, 0).y"))
                            vp_height = float(page_evaluate("flickable.height"))
                            if pt.y() <= vp_top + 4 or pt.y() >= vp_top + vp_height - 4:
                                delta = pt.y() - (vp_top + vp_height / 2.0)
                                page_evaluate(
                                    "(function() {"
                                    " const v = flickable;"
                                    " const lo = v.originY - v.topMargin;"
                                    " const hi = Math.max(lo, v.originY + v.contentHeight - v.height + v.bottomMargin);"
                                    " v.contentY = Math.max(lo, Math.min(v.contentY + (%f), hi));"
                                    "})()" % delta
                                )
                                pt = spin.mapToScene(QPointF(local_x, spin.height() / 2.0))
                            QTest.mouseClick(win, Qt.LeftButton, Qt.NoModifier, QPoint(round(pt.x()), round(pt.y())))
                        else:
                            QQmlExpression(QQmlEngine.contextForObject(row), row, "valueModified(%d)" % int(index)).evaluate()
                    else:
                        # A click on a segment: the Segmented control's activated(index).
                        seg = [c for c in row.findChildren(QQuickItem) if c.metaObject().className().startswith("Segmented_QMLTYPE")][0]
                        QQmlExpression(QQmlEngine.contextForObject(seg), seg, "activated(%d)" % int(index)).evaluate()
        finally:
            act_done = True

    def rows_report():
        nonlocal rows_done
        if not act_done:
            QTimer.singleShot(50, rows_report)
            return
        try:
            out = []
            for row in choice_and_switch_rows():
                cls = row.metaObject().className()
                if cls.startswith("SpinRow_QMLTYPE"):
                    out.append({
                        "text": row.property("title"),
                        "note": row.property("subtitle"),
                        "enabled": row.isEnabled(),
                        "value": row.property("value"),
                        "from": row.property("from"),
                        "to": row.property("to"),
                        "stepSize": row.property("stepSize"),
                        "suffix": row.property("suffix"),
                        "height": row.height(),
                        "objectName": row.objectName(),
                    })
                    continue
                if cls.startswith("TextRow_QMLTYPE"):
                    out.append({
                        "text": row.property("title"),
                        "note": row.property("subtitle"),
                        "enabled": row.isEnabled(),
                        "value": row.property("text"),
                        "placeholder": row.property("placeholderText"),
                        "height": row.height(),
                        "objectName": row.objectName(),
                    })
                    continue
                toggle = cls.startswith("ToggleRow_QMLTYPE")
                entry = {"text": row.property("text"), "note": row.property("note"), "enabled": row.isEnabled(), "objectName": row.objectName()}
                if toggle:
                    entry["checked"] = row.property("checked")
                else:
                    model = row.property("model")
                    entry["labels"] = list(model.toVariant()) if hasattr(model, "toVariant") else list(model or [])
                    entry["index"] = row.property("currentIndex")
                out.append(entry)
            names = (
                "dockSize", "dockPosition", "groupWindows", "magnifiedSize",
                "topBarAutoHide", "alwaysShowIsland", "quickSettingsWidth", "shadowCsd", "activeWindowBorder",
                "tilingGap", "tilingMasterFraction", "tilingSmartGaps", "tilingLayoutOsd",
                "tilingDefaultLayout", "tilingAutoFloatApps", "tilingShortcutPreset",
            )
            print("REPORT_ROWS " + json.dumps({"rows": out, "kcm": {n: kcm.s[n] for n in names}}))
        finally:
            rows_done = True

    # Export for sharing: the row's button pressed with Space, the preview read back (in the order
    # shown), the Tab order through it, then the action asked for and what the page called.
    def sharing_top():
        # The dialog's own item, in the window's overlay.
        top = root.findChild(QObject, "sharingDialog").property("contentItem")
        while top.parentItem() is not None and not top.parentItem().metaObject().className().startswith("QQuickOverlay"):
            top = top.parentItem()
        return top

    def sharing_items(name=None, text=None):
        # The dialog's items (its header, rows and footer buttons), in the order they are shown.
        found, stack = [], [sharing_top()]
        while stack:
            item = stack.pop()
            stack.extend(item.childItems())
            if (name is None or item.objectName() == name) and (text is None or item.property("text") == text):
                found.append(item)
        return sorted(found, key=lambda i: (i.mapToScene(i.boundingRect().topLeft()).y(), i.mapToScene(i.boundingRect().topLeft()).x()))

    def sharing_button(text):
        return next((i for i in sharing_items(text=text) if "Button" in i.metaObject().className() and i.isVisible()), None)

    def sharing_press(item, key="Space"):
        from PySide6.QtCore import Qt
        from PySide6.QtTest import QTest
        if item is not None:
            item.forceActiveFocus()
        QTest.keyClick(win, getattr(Qt.Key, "Key_" + key))

    def sharing_focus():
        item = win.activeFocusItem()
        if item is None:
            return None
        return item.objectName() or item.property("text") or item.metaObject().className()

    def sharing_accessible():
        # The dialog as Qt's accessibility interface gives it to the AT-SPI bridge: the shown nodes
        # in the order a screen reader walks them, each its role and name.
        from PySide6.QtGui import QAccessible
        nodes = []

        def walk(iface):
            if iface is None or not iface.isValid() or iface.state().invisible:
                return
            nodes.append({"role": iface.role().name, "name": iface.text(QAccessible.Text.Name)})
            for index in range(iface.childCount()):
                walk(iface.child(index))

        walk(QAccessible.queryAccessibleInterface(sharing_top()))
        return nodes

    def sharing_state():
        from PySide6.QtQuick import QQuickItem
        dialog = root.findChild(QObject, "sharingDialog")
        problem = root.findChild(QQuickItem, "sharingProblem")
        checks = []
        for name in ("sharingIncludeSnippets", "sharingIncludeWorkspaceSets"):
            box = root.findChild(QQuickItem, name)
            checks.append({"name": name, "text": box.property("text"), "checked": box.property("checked"),
                           "enabled": box.isEnabled(), "visible": box.isVisible()})
        top = sharing_top() if dialog.property("opened") else None
        at = top.mapToScene(top.boundingRect().topLeft()) if top is not None else None
        return {"open": bool(dialog.property("opened")), "title": dialog.property("title"),
                "intro": next((i.property("text") for i in sharing_items("sharingIntro")), None) if top is not None else None,
                "warning": next((i.property("text") for i in sharing_items("sharingWarning")), None) if top is not None else None,
                "geometry": {"x": at.x(), "y": at.y(), "width": top.width(), "height": top.height(),
                             "windowWidth": win.width(), "windowHeight": win.height()} if top is not None else None,
                "labels": [i.property("text") for i in sharing_items("sharingSectionLabel") if i.isVisible()],
                "summaries": [i.property("text") for i in sharing_items("sharingSectionSummary") if i.isVisible()],
                "checks": checks,
                "problem": problem.property("text") if problem.isVisible() else None,
                "saveEnabled": save.isEnabled() if (save := sharing_button("Save Copy…")) is not None else None,
                "pickerOpen": bool(page_evaluate("sharingFileDialog.visible")),
                "accessible": sharing_accessible() if top is not None else None,
                "include": dict(kcm.include), "calls": list(kcm.calls)}

    def sharing_preview_button():
        from PySide6.QtQuick import QQuickItem
        rows = [i for i in root.findChildren(QQuickItem)
                if i.metaObject().className().startswith("ActionRow_QMLTYPE") and i.property("text") == "Export for sharing"]
        return next(c for c in rows[0].findChildren(QQuickItem) if c.property("text") == "Preview…")

    def sharing_start():
        nonlocal sharing_done
        try:
            sharing_press(sharing_preview_button())
            QTimer.singleShot(600, sharing_report)
        except Exception:
            import traceback
            traceback.print_exc()
            sharing_done = True

    def sharing_report():
        nonlocal sharing_done
        try:
            state = sharing_state()
            # Tab from where the dialog put the focus until it comes back (at most 12 presses).
            tab = [sharing_focus()]
            for _ in range(12):
                sharing_press(None, "Tab")
                tab.append(sharing_focus())
                if tab[-1] == tab[0]:
                    break
            state["tabOrder"] = tab
            if args.sharing == "toggle":
                sharing_press(root.findChild(QObject, "sharingIncludeSnippets"))
                sharing_press(root.findChild(QObject, "sharingIncludeWorkspaceSets"))
            elif args.sharing == "escape":
                sharing_press(None, "Escape")
            elif args.sharing == "cancel":
                sharing_press(sharing_button("Cancel"))
            elif args.sharing in ("picker-cancel", "save"):
                sharing_press(sharing_button("Save Copy…"))
            elif args.sharing == "reopen":
                # All before the preview has finished closing (its closing animation).
                from PySide6.QtCore import QMetaObject
                sharing_press(sharing_button("Save Copy…"))
                page_evaluate("sharingFileDialog.reject()")
                QMetaObject.invokeMethod(sharing_preview_button(), "click")
            print("REPORT_SHARING " + json.dumps({"before": state}))
            QTimer.singleShot(600, sharing_after)
        except Exception:
            import traceback
            traceback.print_exc()
            sharing_done = True

    reopened = {}

    def sharing_after():
        nonlocal sharing_done
        try:
            if args.sharing == "reopen" and not reopened:
                # The preview opened again: its own Cancel (clicked: the file picker took the
                # window's keyboard focus), then the report.
                from PySide6.QtCore import QMetaObject
                reopened.update(open=bool(root.findChild(QObject, "sharingDialog").property("opened")),
                                calls=list(kcm.calls))
                QMetaObject.invokeMethod(sharing_button("Cancel"), "click")
                QTimer.singleShot(600, sharing_after)
                return
            picker = bool(page_evaluate("sharingFileDialog.visible"))
            if args.sharing == "picker-cancel":
                page_evaluate("sharingFileDialog.reject()")
            elif args.sharing == "save":
                page_evaluate("sharingFileDialog.accept()")
            after = sharing_state()
            after["pickerOpenedBySave"] = picker
            after["documents"] = QUrl.fromLocalFile(os.path.join(config_home, "Documents")).toString()
            after["reopened"] = reopened or None
            print("REPORT_SHARING_AFTER " + json.dumps(after))
        except Exception:
            import traceback
            traceback.print_exc()
        sharing_done = True

    if args.sharing:
        QTimer.singleShot(500, sharing_start)
    if args.act:
        QTimer.singleShot(600, act)
    QTimer.singleShot(200, prepare_section)
    if args.scroll_roundtrip:
        pending_steps.add("scroll")
        QTimer.singleShot(400, step("scroll", scroll_roundtrip))
    if args.rapid_switch:
        pending_steps.add("rapid")
        QTimer.singleShot(400, step("rapid", rapid_switch))
    if args.focus_switch:
        pending_steps.add("focus")
        QTimer.singleShot(400, step("focus", focus_switch))
    if args.navigation:
        QTimer.singleShot(1000, navigation_report)
    if args.rows:
        QTimer.singleShot(1000, rows_report)
    if args.key_dropdown:
        QTimer.singleShot(600, press_key)
    if args.gestures:
        QTimer.singleShot(1000, gesture_report)
    if args.open_dropdown >= 0:
        QTimer.singleShot(700, open_dropdown)
    QTimer.singleShot(1200, grab)
    app.exec()
    import shutil
    shutil.rmtree(config_home, ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
