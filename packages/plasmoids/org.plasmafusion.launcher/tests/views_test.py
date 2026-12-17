#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""The launcher card's Recent and Places views on Kicker's real models, offscreen, private D-Bus.

QT_QPA_PLATFORM=offscreen dbus-run-session --config-file=packages/kwin/tests/offscreen/session-bus.conf \
    -- python3 packages/plasmoids/org.plasmafusion.launcher/tests/views_test.py
Requires PySide6, Plasma's Kicker QML module (plasma-workspace), kactivitymanagerd and kbuildsycoca6.

A throw-away HOME gets three test apps and an activity manager; using the apps (the events Kicker
itself sends when it starts an app, and the file manager when it opens a folder) fills the history
that UsageModels.qml reads. The card (LauncherCard.qml, staged with the shared blocks as the build
does) then runs with those models: the "Recent" chip with its two lists in the right order, the
"Places" chip with the places and the recent folders, and the keyboard through them. Last, the
search ends in a row that hands the query to KRunner (with Kicker's real RunnerModel). The
settings page (ConfigGeneral.qml) lists the hidden apps by name and shows them again, and Kicker's
models see the hidden apps (and offer Hide Application) only through the applet's `configuration`
property, which main.qml now declares.
"""

import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import warnings

here = Path(__file__).resolve().parent
package = here.parent
root = package.parents[2]

# Everything below runs in a throw-away HOME, before Qt reads any of it.
_LUXURY_MODE = len(sys.argv) >= 4 and sys.argv[1] == "--luxury-factor"
home = None
if not _LUXURY_MODE:
    home = Path(tempfile.mkdtemp(prefix="pf-launcher-views-"))
    for key, sub in (("XDG_DATA_HOME", ".local/share"), ("XDG_CONFIG_HOME", ".config"), ("XDG_CACHE_HOME", ".cache")):
        os.environ[key] = str(home / sub)
        (home / sub).mkdir(parents=True)
    os.environ["HOME"] = str(home)
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

    # Plasma 6.8 ignores /tmp/* in activity history by default. This isolated HOME contains
    # the folder fixture, so allow its events before starting the private activity manager.
    (home / ".config/kactivitymanagerd-pluginsrc").write_text(
        "[Plugin-org.kde.ActivityManager.Resources.Scoring]\n"
        "url-filters=\n"
    )

import dbus  # noqa: E402
from PySide6.QtCore import Q_ARG, Q_RETURN_ARG, QMetaObject, QObject, QUrl, Qt, Slot  # noqa: E402
from PySide6.QtDBus import QDBusConnection  # noqa: E402
from PySide6.QtQuick import QQuickWindow  # noqa: E402,F401 (the harness windows as QQuickWindow)
from PySide6.QtWidgets import QApplication  # noqa: E402
from PySide6.QtQml import QQmlComponent, QQmlEngine, QQmlPropertyMap  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402

APPS = {"pf-test-alpha": "Alpha Test", "pf-test-beta": "Beta Test", "pf-test-gamma": "Gamma Test"}
checks = 0


def check(condition, message):
    global checks
    assert condition, message
    checks += 1
    print("PASS", message)


def wait_for(predicate, message, seconds=10):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        QTest.qWait(50)
        if predicate():
            return
    raise AssertionError(message)


def subst(text, args):
    for i, a in enumerate(args, 1):
        text = text.replace("%" + str(i), str(a))
    return text


class I18n(QObject):
    """KLocalizedContext's functions, untranslated (the card's strings are plain English here)."""

    @Slot(str, result=str)
    def i18n(self, text):
        return text

    @Slot(str, str, result=str)
    @Slot(str, str, "QVariant", result=str)
    @Slot(str, str, "QVariant", "QVariant", result=str)
    def i18nc(self, context, text, *args):
        return subst(text, args)

    @Slot(str, str, str, int, result=str)
    def i18ncp(self, context, singular, plural, n):
        return subst(singular if n == 1 else plural, [n])


def _lin(ch):
    return ch / 12.92 if ch <= 0.03928 else ((ch + 0.055) / 1.055) ** 2.4


def _rgb(col):
    s = str(col).strip()
    if len(s) == 9 and s.startswith("#"):
        s = "#" + s[3:]
    s = s.lstrip("#")
    return tuple(int(s[i:i + 2], 16) / 255.0 for i in (0, 2, 4))


def _contrast(a, b):
    la = 0.2126 * _lin(_rgb(a)[0]) + 0.7152 * _lin(_rgb(a)[1]) + 0.0722 * _lin(_rgb(a)[2])
    lb = 0.2126 * _lin(_rgb(b)[0]) + 0.7152 * _lin(_rgb(b)[1]) + 0.0722 * _lin(_rgb(b)[2])
    if la < lb:
        la, lb = lb, la
    return (la + 0.05) / (lb + 0.05)


LUXURY_HARNESS = """
import QtQuick
import QtQuick.Shapes
import QtQuick.Window
import org.kde.plasma.core as PlasmaCore

Window {
    id: host
    width: 720
    height: 760
    visible: true

    property bool darkMode: false
    property color customAccent: "#2f6fdf"

    ListModel {
        id: emptyModel
        function trigger(i, a, b) { return false }
        function isFavorite(id) { return false }
    }

    ListModel {
        id: pinnedAppsModel
        ListElement {
            display: "Files"
            description: "File manager"
            decoration: "system-file-manager"
            favoriteId: "applications:org.kde.dolphin.desktop"
            url: "file:///usr/share/applications/org.kde.dolphin.desktop"
        }
        function trigger(i, a, b) { return false }
        function isFavorite(id) { return true }
    }

    ListModel {
        id: recentDocsProbeModel
        ListElement {
            display: "Notes.txt"
            description: "/Documents"
            favoriteId: "doc:notes.txt"
            url: "doc:notes.txt"
        }
        function trigger(i, a, b) { return false }
        function isFavorite(id) { return false }
    }

    QtObject {
        id: mockLauncher
        property rect availableScreenRect: Qt.rect(0, 0, 1440, 900)
        property var favoritesModel: pinnedAppsModel
        property var recentDocsModel: recentDocsProbeModel
        property var recentAppsModel: emptyModel
        property var frequentAppsModel: emptyModel
        property var placesModel: emptyModel
        property var recentFoldersModel: emptyModel
        property var runnerModel: QtObject { property int count: 0; function modelForRow(i) { return null } }
        property var rootModel: QtObject { function modelForRow(i) { return null } }
        property var chips: [
            { key: "all", label: "All", row: -1, view: "home" },
            { key: "recentapps", label: "Recent", row: -1, view: "history" },
            { key: "places", label: "Places", row: -1, view: "places" }
        ]
        property bool designLabels: false
        property bool showRecommended: true
        property bool menuOpen: true
        property string searchText: ""
        property string searchScope: "all"
        property var parsedQuickKeys: []
        function runCommand(cmd) {}
        function close() { launcherWin.visible = false }
        function allAppsModel() { return emptyModel }
        function openActionMenu() {}
        function formatAge(date) { return "" }
        function dockApplet() { return null }
        function dragInsideCard() {}
        function dragLeftCard() {}
        function noteResults(c) {}
    }

    FusionColors {
        id: pal
        dark: host.darkMode
        accent: host.customAccent
    }
    FusionMetrics {
        id: metrics
    }
    LauncherWindow {
        id: launcherWin
        launcher: mockLauncher
        cardWanted: true
        visible: false
    }
    LauncherCard {
        id: card
        width: 680
        height: 700
        focus: true
        launcher: mockLauncher
        pal: pal
        metrics: metrics
    }
    RoundButton {
        id: roundNormalProbe
        x: 684
        y: 16
        pal: pal
        glyph: "power"
        text: "Sleep"
    }
    RoundButton {
        id: roundDangerProbe
        x: 684
        y: 64
        pal: pal
        glyph: "power"
        text: "Shut Down"
        danger: true
    }
    Chip {
        id: circleChipProbe
        x: 684
        y: 112
        width: 30
        height: 30
        pal: pal
        metrics: metrics
        text: ""
        selected: false
    }

    function find(item, pred) {
        if (!item) return null;
        if (pred(item)) return item;
        for (let i = 0; i < item.children.length; ++i) {
            const f = find(item.children[i], pred);
            if (f) return f;
        }
        return null;
    }

    function colorInfo() {
        return JSON.stringify({
            muted: String(pal.muted),
            placeholder: String(pal.placeholder),
            accent: String(pal.accentFill),
            hasMotion: pal.motion !== undefined && pal.motion !== null,
            hasChipTop: pal.chipTop !== undefined,
            hasChipRim: pal.chipRim !== undefined,
            hasTileHoverTop: pal.tileHoverTop !== undefined,
            hasRoundTop: pal.roundTop !== undefined
        });
    }

    function windowContract() {
        return JSON.stringify({
            standardBg: launcherWin.backgroundHints === PlasmaCore.Dialog.StandardBackground,
            hideOnDeactivate: launcherWin.hideOnWindowDeactivate === true,
            opacity: launcherWin.opacity,
            visible: launcherWin.visible,
            hasMotion: launcherWin.motion !== undefined && launcherWin.motion !== null,
            hasCard: launcherWin.card !== null
        });
    }

    function openWindowNow() {
        launcherWin.visible = true;
    }

    function closeWindowNow() {
        mockLauncher.close();
        return !launcherWin.visible;
    }

    function cardMotionState() {
        return JSON.stringify({
            clip: card.clip,
            view: card.view,
            hasRevealProp: card.revealOffset !== undefined,
            revealOffset: card.revealOffset !== undefined ? card.revealOffset : 0,
            hasViewSlideProp: card.viewSlideOffset !== undefined,
            viewSlideOffset: card.viewSlideOffset !== undefined ? card.viewSlideOffset : 0,
            motionReduced: pal.motion ? pal.motion.reduced : false,
            toggleMs: pal.motion ? pal.motion.toggle : -1
        });
    }

    function playRevealNow() {
        card.playReveal();
        return "true";
    }

    function switchToChip(idx) {
        card.selectChip(idx);
        return "true";
    }

    function goToView(v) {
        card.view = v;
        return "true";
    }

    function goHomeNow() {
        card.goHome();
        return "true";
    }

    function _findRimChild(bg) {
        if (!bg || !bg.children) return null;
        for (let i = 0; i < bg.children.length; ++i) {
            const c = bg.children[i];
            if (!c) continue;
            if (c.objectName && c.objectName.indexOf("Rim") !== -1) return c;
            if (c.y === 1 && c.height === 1) return c;
            for (let j = 0; j < (c.children ? c.children.length : 0); ++j) {
                const gc = c.children[j];
                if (gc && gc.preferredRendererType !== undefined) return c;
            }
        }
        return null;
    }

    function _inspectRim(rim, parentRect, borderOverride) {
        if (!rim || !parentRect) return { exists: false };
        const pr = parentRect.radius !== undefined ? parentRect.radius : 0;
        const pb = borderOverride !== undefined ? borderOverride
                 : (parentRect.border && parentRect.border.width > 0 && parentRect.border.color && parentRect.border.color.a > 0.001)
                 ? parentRect.border.width : 0;
        let shapeChild = null;
        if (rim.children) {
            for (let i = 0; i < rim.children.length; ++i) {
                const c = rim.children[i];
                if (c && c.preferredRendererType !== undefined) {
                    shapeChild = c;
                    break;
                }
            }
        }
        const isShape = rim.preferredRendererType !== undefined || shapeChild !== null;
        const sc = shapeChild || (rim.preferredRendererType !== undefined ? rim : null);
        const curveRenderer = isShape && sc.preferredRendererType === Shape.CurveRenderer;
        let pathStr = "";
        if (sc && sc.data) {
            for (let i = 0; i < sc.data.length; ++i) {
                const sp = sc.data[i];
                if (sp && sp.pathElements && sp.pathElements.length > 0 && sp.pathElements[0].path !== undefined) {
                    pathStr = String(sp.pathElements[0].path);
                    break;
                }
            }
        }
        const rimInset = rim.inset !== undefined ? rim.inset : 0;
        const effX = sc ? rim.x + sc.x : rim.x;
        const effY = sc ? rim.y + sc.y : rim.y;
        const effW = sc ? sc.width : rim.width;
        const effR = Math.max(0, (rim.radius !== undefined ? rim.radius : 0) - rimInset);
        const chordMin = pr > 0.5 ? Math.ceil(pr - Math.sqrt(Math.max(0, 2 * pr - 1))) : 0;
        const inside = isShape
            ? (effX >= pb - 0.01 && effY >= pb - 0.01 && effX + effW <= parentRect.width - pb + 0.01
               && effR <= Math.max(0, pr - pb) + 0.01 && rimInset >= pb - 0.01
               && curveRenderer && pathStr.indexOf("A ") !== -1)
            : (rim.x >= chordMin + pb - 0.01 && rim.x + rim.width <= parentRect.width - chordMin - pb + 0.01 && rim.y >= pb);
        return {
            exists: true,
            visible: rim.visible,
            isShape: isShape,
            curveRenderer: curveRenderer,
            hasArc: pathStr.indexOf("A ") !== -1,
            x: effX,
            y: effY,
            width: effW,
            height: rim.height,
            inset: rimInset,
            radius: effR,
            parentRadius: pr,
            borderWidth: pb,
            chordMin: chordMin,
            inside: inside
        };
    }

    function rimSuiteInfo() {
        const chips = [];
        (function walkChips(it) {
            if (!it) return;
            if (it.drawnHeight !== undefined && it.selected !== undefined && it.visible) chips.push(it);
            for (let i = 0; i < (it.children ? it.children.length : 0); ++i) walkChips(it.children[i]);
        })(card);
        const chipSel = chips.find(c => c.selected) || chips[0];
        const chipUnsel = chips.find(c => !c.selected) || chips[0];
        const pillBtn = find(card, i => i.back !== undefined && i.visible && i.width > 0);

        const tile = find(card, i => i.calendarTile !== undefined && i.visible && i.width > 0);
        if (card.primaryGrid()) card.primaryGrid().focusFirst();
        const tileBg = tile ? find(tile, i => i.shown !== undefined && i.radius === 14) : null;

        const docRim = find(card, i => i.objectName === "docTypeTileRim" && i.visible);
        const typeTile = docRim ? docRim.parent : null;

        return JSON.stringify({
            roundNormal: _inspectRim(_findRimChild(roundNormalProbe.background), roundNormalProbe.background),
            roundDanger: _inspectRim(_findRimChild(roundDangerProbe.background), roundDangerProbe.background),
            chipSelected: chipSel ? _inspectRim(_findRimChild(chipSel.background), chipSel.background) : { exists: false },
            chipUnselected: chipUnsel ? _inspectRim(_findRimChild(chipUnsel.background), chipUnsel.background) : { exists: false },
            circleChip: _inspectRim(_findRimChild(circleChipProbe.background), circleChipProbe.background),
            pillButton: pillBtn ? _inspectRim(_findRimChild(pillBtn.background), pillBtn.background) : { exists: false },
            appTile: tileBg ? _inspectRim(_findRimChild(tileBg), tileBg) : { exists: false },
            docTile: docRim && typeTile ? _inspectRim(docRim, typeTile, 0) : { exists: false }
        });
    }

    function firstChipInfo() {
        const c = find(card, i => i.selected !== undefined && i.visible && i.width > 0);
        if (!c) return "{}";
        const pt = c.mapToItem(host.contentItem, c.width / 2, c.height / 2);
        return JSON.stringify({
            x: Math.round(pt.x), y: Math.round(pt.y),
            scale: c.scale, bgScale: c.background ? c.background.scale : 1
        });
    }

    function firstTileInfo() {
        const t = find(card, i => i.calendarTile !== undefined && i.visible && i.width > 0);
        if (!t) return "{}";
        const pt = t.mapToItem(host.contentItem, t.width / 2, t.height / 2);
        return JSON.stringify({
            x: Math.round(pt.x), y: Math.round(pt.y),
            scale: t.pressScale !== undefined ? t.pressScale : t.scale
        });
    }
}
"""


def run_luxury_factor(factor, stage_dir):
    from PySide6.QtCore import QPoint, Qt
    app = QApplication.instance() or QApplication(sys.argv[:1])
    _keep = app
    qml_warnings = []
    engine = QQmlEngine()
    engine.warnings.connect(lambda errs: qml_warnings.extend(e.toString() for e in errs))
    engine.rootContext().setContextObject(I18n(engine))

    stage_ui = Path(stage_dir) / "contents" / "ui"
    with tempfile.NamedTemporaryFile(dir=stage_ui, suffix="_lux_harness.qml", mode="w", delete=False) as tf:
        tf.write(LUXURY_HARNESS)
        harness_path = Path(tf.name)
    try:
        comp = QQmlComponent(engine, QUrl.fromLocalFile(str(harness_path)))
        host = comp.create()
        if host is None:
            errs = "; ".join(e.toString() for e in comp.errors())
            raise AssertionError(f"factor {factor}: luxury launcher harness failed: {errs}")
        QTest.qWait(100)

        def jcall(fn, *args):
            raw = QMetaObject.invokeMethod(host, fn, Qt.DirectConnection, Q_RETURN_ARG("QVariant"),
                                           *[Q_ARG("QVariant", a) for a in args])
            return json.loads(raw.toVariant() if hasattr(raw, "toVariant") else raw)

        wait_for(lambda: jcall("windowContract")["hasCard"], "LauncherWindow async cardLoader did not finish")

        # Static source checks on launcher
        if factor == 1:
            main_src = (package / "contents/ui/main.qml").read_text(encoding="utf-8")
            win_src = (package / "contents/ui/LauncherWindow.qml").read_text(encoding="utf-8")
            card_src = (package / "contents/ui/LauncherCard.qml").read_text(encoding="utf-8")
            tile_src = (package / "contents/ui/AppTile.qml").read_text(encoding="utf-8")
            chip_src = (package / "contents/ui/Chip.qml").read_text(encoding="utf-8")
            round_src = (package / "contents/ui/RoundButton.qml").read_text(encoding="utf-8")
            pill_src = (package / "contents/ui/PillButton.qml").read_text(encoding="utf-8")
            doc_src = (package / "contents/ui/DocItem.qml").read_text(encoding="utf-8")
            check("launcherWindow.visible = false;" in main_src,
                  "main.qml close() sets launcherWindow.visible = false synchronously")
            check("emphasizedCurve" in win_src and "motion.toggle" in win_src,
                  "LauncherWindow.qml animates reveal using emphasizedCurve within motion.toggle")
            check("emphasizedCurve" in card_src and "standardCurve" in card_src,
                  "LauncherCard.qml binds emphasizedCurve for reveal and standardCurve for view slide")
            check("tactileCurve" in tile_src and "0.95" in tile_src,
                  "AppTile.qml binds tactileCurve and compresses at 0.95")
            check("tactileCurve" in chip_src and "0.95" in chip_src,
                  "Chip.qml binds tactileCurve and compresses at 0.95")
            check("FusionSpecularRim" in round_src or "Shape.CurveRenderer" in round_src,
                  "RoundButton.qml uses Shape.CurveRenderer top crescent")
            for label, src in (("Chip", chip_src), ("PillButton", pill_src), ("AppTile", tile_src), ("DocItem", doc_src)):
                has_rim = ("FusionSpecularRim" in src or "Shape.CurveRenderer" in src)
                check(has_rim, f"{label}.qml uses curved FusionSpecularRim crescent")

        # FusionColors Light contrast and clamped custom accent
        cinfo = jcall("colorInfo")
        check(cinfo["hasMotion"] and cinfo["hasChipTop"] and cinfo["hasChipRim"]
              and cinfo["hasTileHoverTop"] and cinfo["hasRoundTop"],
              f"factor {factor}: FusionColors exposes Motion and luxury Light/Dark surface tokens ({cinfo})")
        check(_contrast(cinfo["muted"], "#f4f6fc") >= 4.5 and _contrast(cinfo["placeholder"], "#f4f6fc") >= 4.5,
              f"factor {factor}: FusionColors Light muted/placeholder achieve >= 4.5:1 ({cinfo['muted']}, {cinfo['placeholder']})")
        host.setProperty("customAccent", "#cfe3ff")
        QTest.qWait(10)
        clamped = jcall("colorInfo")
        check(_contrast("#ffffff", clamped["accent"]) >= 4.5,
              f"factor {factor}: FusionColors clamps pale custom accent for >= 4.5:1 white text ({clamped['accent']})")
        host.setProperty("customAccent", "#2f6fdf")

        # LauncherWindow StandardBackground, hideOnWindowDeactivate, synchronous close, <= 300ms reveal
        w0 = jcall("windowContract")
        check(w0["standardBg"] and w0["hideOnDeactivate"] and w0["hasMotion"],
              f"factor {factor}: LauncherWindow keeps StandardBackground, hideOnWindowDeactivate, Motion ({w0})")
        QMetaObject.invokeMethod(host, "openWindowNow", Qt.DirectConnection)
        if factor == 1:
            QTest.qWait(30)
            w_mid = jcall("windowContract")
            check(w_mid["visible"] and w_mid["opacity"] < 0.99,
                  f"factor 1: LauncherWindow animates opacity open (mid={w_mid['opacity']})")
            QTest.qWait(220)
            w_done = jcall("windowContract")
            check(w_done["opacity"] > 0.99,
                  f"factor 1: LauncherWindow settles inside 300 ms launcher_settled_ms ({w_done})")
        else:
            w_red = jcall("windowContract")
            check(w_red["visible"] and abs(w_red["opacity"] - 1.0) < 0.01,
                  f"factor 0: LauncherWindow snaps to opacity 1.0 synchronously ({w_red})")
        closed_sync = QMetaObject.invokeMethod(host, "closeWindowNow", Qt.DirectConnection, Q_RETURN_ARG("QVariant"))
        check(bool(closed_sync.toVariant() if hasattr(closed_sync, "toVariant") else closed_sync) is True,
              f"factor {factor}: close() hides LauncherWindow synchronously (0 ms)")

        # LauncherCard unclipped reveal (+8px + opacity, emphasizedCurve) & view switch (8px standardCurve)
        cm = jcall("cardMotionState")
        check(cm["clip"] is False and cm["hasRevealProp"] and cm["hasViewSlideProp"],
              f"factor {factor}: LauncherCard stays unclipped and exposes reveal/viewSlide offsets ({cm})")
        jcall("playRevealNow")
        if factor == 1:
            QTest.qWait(30)
            cm_mid = jcall("cardMotionState")
            check(cm_mid["revealOffset"] > 0.1,
                  f"factor 1: LauncherCard reveal starts from +8 px translate ({cm_mid})")
            QTest.qWait(200)
            cm_end = jcall("cardMotionState")
            check(abs(cm_end["revealOffset"]) < 0.1,
                  f"factor 1: LauncherCard reveal settles to 0 within 300 ms ({cm_end})")
        else:
            cm_red = jcall("cardMotionState")
            check(abs(cm_red["revealOffset"]) < 0.01,
                  f"factor 0: LauncherCard reveal snaps synchronously ({cm_red})")

        jcall("switchToChip", 1)
        if factor == 1:
            QTest.qWait(30)
            vs_mid = jcall("cardMotionState")
            check(vs_mid["viewSlideOffset"] > 0.1,
                  f"factor 1: LauncherCard chip 0->1 slides forward via standardCurve ({vs_mid})")
            QTest.qWait(200)
            vs_end = jcall("cardMotionState")
            check(abs(vs_end["viewSlideOffset"]) < 0.1,
                  f"factor 1: LauncherCard view slide settles to 0 ({vs_end})")
        else:
            vs_red = jcall("cardMotionState")
            check(abs(vs_red["viewSlideOffset"]) < 0.01,
                  f"factor 0: LauncherCard view switch snaps synchronously ({vs_red})")
        jcall("switchToChip", 0)
        QTest.qWait(200 if factor == 1 else 20)

        # goHome() from "apps" and "recent" must slide backwards (-1, negative offset -> 0)
        for vname in ("apps", "recent"):
            jcall("goToView", vname)
            QTest.qWait(200 if factor == 1 else 20)
            jcall("goHomeNow")
            if factor == 1:
                QTest.qWait(25)
                gh_mid = jcall("cardMotionState")
                check(gh_mid["viewSlideOffset"] < -0.1,
                      f"factor 1: goHome() from {vname} slides backwards (-1) ({gh_mid})")
                QTest.qWait(200)
                gh_end = jcall("cardMotionState")
                check(abs(gh_end["viewSlideOffset"]) < 0.1,
                      f"factor 1: goHome() from {vname} settles to 0 ({gh_end})")
            else:
                gh_red = jcall("cardMotionState")
                check(abs(gh_red["viewSlideOffset"]) < 0.01,
                      f"factor 0: goHome() from {vname} snaps synchronously ({gh_red})")

        # Specular rim containment & curved Shape assertions in both Light & Dark
        host.requestActivate()
        QTest.qWaitForWindowExposed(host)
        tl_pt = jcall("firstTileInfo")
        QTest.mouseMove(host, QPoint(tl_pt["x"], tl_pt["y"]))
        QTest.qWait(40)
        for dark_flag, mode_name in ((False, "Light"), (True, "Dark")):
            host.setProperty("darkMode", dark_flag)
            QTest.qWait(40)
            rims = jcall("rimSuiteInfo")
            for k in ("roundNormal", "roundDanger"):
                r = rims[k]
                check(r["exists"] and r["visible"] and r["isShape"] and r["curveRenderer"] and r["hasArc"] and r["inside"],
                      f"factor {factor} ({mode_name}): {k} renders curved Shape crescent inside circle ({r})")
            for k in ("chipSelected", "chipUnselected", "circleChip", "pillButton", "appTile", "docTile"):
                r = rims[k]
                check(r["exists"] and r["visible"] and r["inside"],
                      f"factor {factor} ({mode_name}): {k} specular rim stays inside rounded bounds ({r})")
        host.setProperty("darkMode", False)
        QTest.qWait(20)

        # Chip and AppTile 0.95 press scale
        ch = jcall("firstChipInfo")
        QTest.mousePress(host, Qt.LeftButton, Qt.NoModifier, QPoint(ch["x"], ch["y"]))
        QTest.qWait(140 if factor == 1 else 10)
        ch_down = jcall("firstChipInfo")
        check(abs(min(ch_down["scale"], ch_down["bgScale"]) - 0.95) < 0.01,
              f"factor {factor}: Chip compresses to 0.95 on press ({ch_down})")
        QTest.mouseRelease(host, Qt.LeftButton, Qt.NoModifier, QPoint(ch["x"], ch["y"]))
        QTest.qWait(140 if factor == 1 else 10)

        tl = jcall("firstTileInfo")
        QTest.mousePress(host, Qt.LeftButton, Qt.NoModifier, QPoint(tl["x"], tl["y"]))
        QTest.qWait(140 if factor == 1 else 10)
        tl_down = jcall("firstTileInfo")
        check(abs(tl_down["scale"] - 0.95) < 0.01,
              f"factor {factor}: AppTile compresses to 0.95 on press ({tl_down})")
        QTest.mouseRelease(host, Qt.LeftButton, Qt.NoModifier, QPoint(tl["x"], tl["y"]))
        QTest.qWait(140 if factor == 1 else 10)

        check(not qml_warnings, f"factor {factor}: zero QML warnings in luxury launcher harness ({qml_warnings!r})")
    finally:
        harness_path.unlink(missing_ok=True)
    print(f"launcher luxury (factor {factor}): {checks} checks passed")
    return 0


if __name__ == "__main__" and len(sys.argv) >= 4 and sys.argv[1] == "--luxury-factor":
    sys.exit(run_luxury_factor(int(sys.argv[2]), sys.argv[3]))


# The test apps, known to KService (Kicker drops history entries of apps it cannot find).
apps_dir = home / ".local/share/applications"
apps_dir.mkdir(parents=True)
for app_id, name in APPS.items():
    (apps_dir / f"{app_id}.desktop").write_text(
        f"[Desktop Entry]\nType=Application\nName={name}\nExec=true\nIcon=utilities-terminal\nCategories=Utility;\n")
subprocess.run(["kbuildsycoca6", "--noincremental"], check=True, capture_output=True, timeout=120)

# The stage of the package: contents plus the shared blocks, as tools/build.d/72-launcher.sh does.
stage = home / "stage"
shutil.copytree(package / "contents", stage / "contents")
subprocess.run(["bash", str(root / "tools/build-lib/shared-qml.sh"), "install", str(package), str(stage / "contents/ui")],
               check=True, timeout=120, env=dict(os.environ, ROOT=str(root)))

# QApplication: the card's menus are QMenus (PlasmaExtras.Menu).
app = QApplication(sys.argv[:1])
bus = QDBusConnection.sessionBus()
if not bus.isConnected():
    raise SystemExit("no session bus; run under dbus-run-session")
if bus.interface().isServiceRegistered("org.kde.plasmashell").value():
    raise SystemExit("Run on a fresh private bus; refusing a live desktop bus")
kamd_path = next((p for p in ("/usr/libexec/kactivitymanagerd", "/usr/lib/kactivitymanagerd",
                              "/usr/lib/kactivitymanagerd/kactivitymanagerd",
                              "/usr/lib/x86_64-linux-gnu/libexec/kactivitymanagerd") if os.path.exists(p)), None)
if kamd_path is None:
    raise SystemExit("kactivitymanagerd is not installed")
kamd = subprocess.Popen([kamd_path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

HARNESS = b"""
import QtQuick
import QtQuick.Window
import org.kde.plasma.private.kicker as Kicker
import "../code/launcher.js" as Launcher
import "../code/commands.js" as Commands

Window {
    id: win
    width: 680
    height: 700
    visible: true

    UsageModels {
        id: usage
    }
    ListModel {
        id: empty
        function trigger(i, a, b) { return false }
        function isFavorite(id) { return false }
    }
    QtObject {
        id: mock
        property var favoritesModel: empty
        property var recentDocsModel: empty
        property var recentAppsModel: usage.recentApps
        property var frequentAppsModel: usage.frequentApps
        property var placesModel: usage.places
        property var recentFoldersModel: usage.recentFolders
        property string searchScope: "all"
        property bool showSearchFiles: true
        property bool showSearchTools: true
        property bool showSearchWindows: true
        property bool showSearchBrowserTabs: false
        property var parsedQuickKeys: []
        property var lastCommand: null
        property var runnerModel: Kicker.RunnerModel {
            mergeResults: true
            runners: Commands.runnersForScope(mock.searchScope, {
                files: mock.showSearchFiles,
                tools: mock.showSearchTools,
                windows: mock.showSearchWindows,
                browserTabs: mock.showSearchBrowserTabs
            })
            query: mock.searchText
            onRunnersChanged: {
                if (mock.searchText.length > 0) {
                    clear();
                    query = "";
                    query = Qt.binding(() => mock.searchText);
                }
            }
        }
        property string krunnerQuery: ""
        function searchInKRunner(query) { krunnerQuery = query; close(); }
        function runCommand(cmd) {
            lastCommand = cmd;
            if (cmd && cmd.dispatch && cmd.dispatch.kind === "query" && typeof card["setSearchQuery"] === "function") {
                card["setSearchQuery"](cmd.dispatch.value);
                return;
            }
            close();
        }
        property var rootModel: QtObject { function modelForRow(i) { return null } }
        property var chips: [
            { key: "all", label: "All", row: -1, view: "home" },
            { key: "recentapps", label: "Recent", row: -1, view: "history" },
            { key: "places", label: "Places", row: -1, view: "places" },
            { key: "office", label: "Office", row: 3, view: "category" },
        ]
        property bool designLabels: false
        property bool showRecommended: true
        property bool menuOpen: true
        property string searchText: ""
        property int closed: 0
        function close() { closed++ }
        function allAppsModel() { return null }
        function openActionMenu() {}
        function formatAge(date) { return "" }
        function dockApplet() { return null }
    }
    FusionColors {
        id: colors
    }
    FusionMetrics {
        id: metrics
    }
    LauncherCard {
        id: card
        anchors.fill: parent
        focus: true
        launcher: mock
        pal: colors
        metrics: metrics
    }

    function column(which, role) {
        const model = usage[which];
        const out = [];
        for (let i = 0; model && i < model.rowCount(); ++i) {
            out.push(String(model.data(model.index(i, 0), role)));
        }
        return JSON.stringify(out);
    }
    function names(which) { return column(which, Qt.DisplayRole); }
    function icons(which) { return column(which, Qt.DecorationRole); }
    // Tablet posture's touch sizing (FusionMetrics.touch follows tablet): the category chips grow
    // to 44 px, and this reports what the flow lays out.
    function setTablet(on) {
        metrics.tablet = on;
    }
    function chipSizes() {
        const flow = find(card, "launcherChips");
        const out = [];
        (function walk(item) {
            for (const child of item.children) {
                if (child.selected !== undefined && child.width > 0) {
                    out.push([Math.round(child.width), Math.round(child.height)]);
                }
                walk(child);
            }
        })(flow);
        return JSON.stringify(out);
    }
    function find(item, name) {
        if (item.objectName === name) {
            return item;
        }
        for (const child of item.children) {
            const found = find(child, name);
            if (found) {
                return found;
            }
        }
        return null;
    }
    function results() {
        const list = find(card, "searchResults");
        return JSON.stringify({ visible: list.visible, count: list.count, current: list.currentIndex, focus: list.activeFocus,
                                shown: list.handoffShown, handoff: list.handoffCurrent, query: mock.krunnerQuery,
                                closed: mock.closed, querying: mock.runnerModel.querying,
                                commandCount: list.commandCount !== undefined ? list.commandCount : -1,
                                commandIndex: list.commandIndex !== undefined ? list.commandIndex : -2,
                                totalCount: list.totalCount !== undefined ? list.totalCount : -1 });
    }
    function scopeState() {
        const row = find(card, "searchScopeChips");
        const list = find(card, "searchResults");
        const chipLabels = [];
        let selectedLabel = "";
        if (row) {
            (function walk(item) {
                for (const child of item.children) {
                    if (child.selected !== undefined && child.width > 0) {
                        chipLabels.push(String(child.text || ""));
                        if (child.selected) {
                            selectedLabel = String(child.text || "");
                        }
                    }
                    walk(child);
                }
            })(row);
        }
        const firstCmd = list && list.commandMatches && list.commandMatches.length > 0 ? list.commandMatches[0] : null;
        return JSON.stringify({
            rowExists: row !== null,
            rowVisible: row ? row.visible : false,
            chipLabels: chipLabels,
            selectedLabel: selectedLabel,
            cardScope: card.searchScope !== undefined ? card.searchScope : "",
            mockScope: mock.searchScope,
            searchText: mock.searchText,
            runners: Array.from(mock.runnerModel.runners || []),
            commandCount: list && list.commandCount !== undefined ? list.commandCount : -1,
            commandIndex: list && list.commandIndex !== undefined ? list.commandIndex : -2,
            firstCommand: firstCmd ? { id: firstCmd.id, title: firstCmd.title, isQuickKey: !!firstCmd.isQuickKey } : null,
            lastCommand: mock.lastCommand ? {
                id: mock.lastCommand.id,
                kind: mock.lastCommand.dispatch ? mock.lastCommand.dispatch.kind : "",
                value: mock.lastCommand.dispatch ? mock.lastCommand.dispatch.value : "",
            } : null,
            closed: mock.closed,
        });
    }
    function setQuickKeys(rawJson) { mock.parsedQuickKeys = Commands.parseQuickKeys(rawJson); }
    function setBrowserTabs(on) { mock.showSearchBrowserTabs = on; }
    function clearLastCommand() { mock.lastCommand = null; }
    function selectSearchScope(index) {
        if (typeof card["selectSearchScope"] === "function") {
            card["selectSearchScope"](index);
        }
    }
    // The card's typed functions, for Python (which passes QVariant arguments).
    function openMode(mode) { card.openMode(mode, ""); }
    function selectChip(index) { card.selectChip(index); }
    function setChips(list) { mock.chips = JSON.parse(list); }
    // Recent with nothing in it: the activity history off, or no app used yet.
    function emptyHistory(on) {
        mock.recentAppsModel = on ? empty : usage.recentApps;
        mock.frequentAppsModel = on ? empty : usage.frequentApps;
    }
    function focusChips() { find(card, "launcherChips").forceActiveFocus(Qt.TabFocusReason); }
    // Where the keyboard is: "chips", "footer:first" (the account button), "footer", "grid" or "".
    function focusAt() {
        const footer = find(card, "launcherFooter");
        if (win.activeFocusItem === footer.firstButton) {
            return "footer:first";
        }
        for (let item = win.activeFocusItem; item && item !== card; item = item.parent) {
            if (item === footer) {
                return "footer";
            }
            if (item.objectName === "launcherChips") {
                return "chips";
            }
            if (item.navCount !== undefined) {
                return "grid";
            }
        }
        return "";
    }
    // Ordering (0 Recent, 1 Popular) and shown items (1 OnlyApps) of both lists.
    function orderings() {
        return [usage.recentApps.ordering, usage.frequentApps.ordering, usage.recentApps.shownItems, usage.frequentApps.shownItems].join(" ");
    }
    function state() {
        const grid = card.primaryGrid();
        const last = card.lastGrid();
        return JSON.stringify({
            view: card.view, chip: card.chipIndex, chipKey: card.chips[card.chipIndex] ? card.chips[card.chipIndex].key : "",
            primaryModel: grid.model === usage.recentApps ? "recent" : grid.model === usage.frequentApps ? "frequent"
                : grid.model === usage.places ? "places" : "other",
            primaryCount: grid.count, primaryFocus: grid.activeFocus, primaryCurrent: grid.currentIndex,
            lastModel: last.model === usage.frequentApps ? "frequent" : last.model === usage.recentApps ? "recent"
                : last.model === usage.recentFolders ? "folders" : "other",
            primaryLine: grid.currentItem ? String(grid.currentItem.placeLine || "") : "",
            lastCount: last.count, lastFocus: last.activeFocus, lastVisible: last.visible,
        });
    }
}
"""


def items(item):
    """The item and every item below it in the visual tree."""
    out = [item]
    for child in item.childItems():
        out += items(child)
    return out


def type_text(window, text):
    """QTest.keyClicks for a QWindow (PySide6 has it for widgets only)."""
    for ch in text:
        QTest.keyClick(window, ch)


def call(obj, name, *args):
    return QMetaObject.invokeMethod(obj, name, Q_RETURN_ARG("QVariant"), *[Q_ARG("QVariant", a) for a in args])


try:
    wait_for(lambda: bus.interface().isServiceRegistered("org.kde.ActivityManager").value(), "kactivitymanagerd did not start")
    resources = dbus.Interface(dbus.SessionBus().get_object("org.kde.ActivityManager", "/ActivityManager/Resources"),
                               "org.kde.ActivityManager.Resources")
    # What Kicker sends when it starts an app (KActivities ResourceInstance::notifyAccessed: event 0,
    # Accessed). Gamma is used last. The history keeps seconds and writes a use about a second
    # after the last event, hence the pauses.
    for app_id in ["pf-test-alpha", "pf-test-beta", "pf-test-gamma"]:
        resources.RegisterResourceEvent("org.kde.plasma.kicker", dbus.UInt32(0), f"applications:{app_id}.desktop", dbus.UInt32(0))
        QTest.qWait(2200)
    # A folder opened in the file manager (KIO tells the activity manager the URL and its type).
    projects = home / "Projects"
    projects.mkdir()
    resources.RegisterResourceMimetype(projects.as_uri(), "inode/directory")
    resources.RegisterResourceEvent("org.kde.dolphin", dbus.UInt32(0), projects.as_uri(), dbus.UInt32(0))
    QTest.qWait(2200)

    engine = QQmlEngine()
    engine.rootContext().setContextObject(I18n(engine))
    component = QQmlComponent(engine)
    component.setData(HARNESS, QUrl.fromLocalFile(str(stage / "contents/ui/ViewsHarness.qml")))
    win = component.create()
    if win is None:
        raise AssertionError("harness did not load: " + "; ".join(e.toString() for e in component.errors()))
    wait_for(lambda: len(json.loads(call(win, "names", "recentApps"))) == 3
             and len(json.loads(call(win, "names", "frequentApps"))) == 3, "the usage models did not fill")

    check(json.loads(call(win, "names", "recentApps")) == ["Gamma Test", "Beta Test", "Alpha Test"],
          "recently used apps: the app used last comes first")
    # The use counts behind "Often used" are kactivitymanagerd's scores, which it builds over
    # minutes of use; the VM scenario checks that order. Here: the same apps, by score.
    check(sorted(json.loads(call(win, "names", "frequentApps"))) == ["Alpha Test", "Beta Test", "Gamma Test"]
          and call(win, "orderings") == "0 1 1 1", "often used apps: the same history, ordered by use (Popular)")

    call(win, "openMode", "history")
    QTest.qWait(200)
    s = json.loads(call(win, "state"))
    check(s["view"] == "history" and s["chip"] == 1, "open request \"history\" selects the Recent chip")
    check(s["primaryModel"] == "recent" and s["primaryCount"] == 3, "the first list is the recently used apps")
    check(s["lastModel"] == "frequent" and s["lastVisible"] and s["lastCount"] == 3, "below it the often used apps")

    # Keyboard: Down from the search field into the first list, Down again into the second, Up back.
    win.requestActivate()
    QTest.qWait(100)
    QTest.keyClick(win, Qt.Key_Down)
    QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["primaryFocus"] and s["primaryCurrent"] == 0, "Down from search reaches the first recently used app")
    QTest.keyClick(win, Qt.Key_Down)
    QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["lastFocus"] and not s["primaryFocus"], "Down from the recent row goes on to the often used apps")
    QTest.keyClick(win, Qt.Key_Up)
    QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["primaryFocus"], "Up from the often used apps goes back to the recent row")

    # Places: the file manager's places (Home first, no "Show KRunner" row) and the recent folder.
    wait_for(lambda: len(json.loads(call(win, "names", "places"))) > 0 and len(json.loads(call(win, "names", "recentFolders"))) > 0,
             "the places models did not fill")
    places = json.loads(call(win, "names", "places"))
    check(places[0] == "Home" and "Show KRunner" not in places,
          "places: the home folder first, without ComputerModel's Show KRunner row")
    check(json.loads(call(win, "icons", "computer"))[0] == "plasma-search",
          "(ComputerModel itself has that row first; the filter removed it)")
    check(json.loads(call(win, "names", "recentFolders")) == ["Projects"], "recent folders: the folder opened last")
    call(win, "openMode", "places")
    QTest.qWait(200)
    s = json.loads(call(win, "state"))
    check(s["view"] == "places" and s["chip"] == 2 and s["primaryModel"] == "places", "open request \"places\" shows the places")
    check(s["lastModel"] == "folders" and s["lastVisible"], "below them the recent folders")
    QTest.keyClick(win, Qt.Key_Down)
    QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["primaryFocus"] and s["primaryCurrent"] == 0 and s["primaryLine"] == "~", "Down reaches Home, shown as ~")
    QTest.keyClick(win, Qt.Key_Down)
    QTest.qWait(100)
    rows = -(-len(places) // 2)
    for _ in range(rows - 1):
        QTest.keyClick(win, Qt.Key_Down)
        QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["lastFocus"] and not s["primaryFocus"], "Down from the last places row goes on to the recent folders")

    # The search ends in "Search … in KRunner": after the last result (Down), and as the only row
    # when nothing matches; Enter hands the query over.
    call(win, "openMode", "home")
    QTest.qWait(100)
    type_text(win, "alpha")
    # (wait for the runners to finish: results that arrive later would move the last row)
    wait_for(lambda: json.loads(call(win, "results"))["count"] > 0 and not json.loads(call(win, "results"))["querying"],
             "no search results for \"alpha\"")
    QTest.qWait(500)
    r = json.loads(call(win, "results"))
    check(r["visible"] and r["shown"] and not r["handoff"], "search: results, then the KRunner row below them")
    QTest.keyClick(win, Qt.Key_Down)
    for _ in range(r["count"] + 1):
        QTest.qWait(50)
        if json.loads(call(win, "results"))["handoff"]:
            break
        QTest.keyClick(win, Qt.Key_Down)
    r = json.loads(call(win, "results"))
    check(r["handoff"] and r["focus"], "Down past the last result selects the KRunner row")
    QTest.keyClick(win, Qt.Key_Up)
    QTest.qWait(50)
    r = json.loads(call(win, "results"))
    check(not r["handoff"] and r["current"] == r["count"] - 1, "Up goes back to the last result")
    # Home, End, Page Up and Page Down move on and off the KRunner row too: the row that looks
    # selected is the one Enter opens.
    QTest.keyClick(win, Qt.Key_End)
    QTest.qWait(50)
    r = json.loads(call(win, "results"))
    check(r["handoff"], "End selects the KRunner row, the last row")
    QTest.keyClick(win, Qt.Key_Home)
    QTest.qWait(50)
    r = json.loads(call(win, "results"))
    check(not r["handoff"] and r["current"] == 0, "Home from the KRunner row goes to the first result (%s)" % r)
    QTest.keyClick(win, Qt.Key_PageDown)
    for _ in range(r["count"] + 1):
        QTest.qWait(50)
        if json.loads(call(win, "results"))["handoff"]:
            break
        QTest.keyClick(win, Qt.Key_PageDown)
    r = json.loads(call(win, "results"))
    check(r["handoff"], "Page Down past the last result reaches the KRunner row")
    QTest.keyClick(win, Qt.Key_PageUp)
    QTest.qWait(50)
    r = json.loads(call(win, "results"))
    check(not r["handoff"] and r["current"] == r["count"] - 1, "Page Up from the KRunner row goes back to the results (%s)" % r)
    QTest.keyClick(win, Qt.Key_End)
    QTest.keyClick(win, Qt.Key_Home)
    closed = r["closed"]
    QTest.keyClick(win, Qt.Key_Return)
    QTest.qWait(50)
    r = json.loads(call(win, "results"))
    check(r["query"] == "" and r["closed"] == closed + 1, "Enter after Home launches the first result, not KRunner (%s)" % r)
    call(win, "openMode", "home")
    QTest.qWait(100)
    type_text(win, "alpha")
    wait_for(lambda: json.loads(call(win, "results"))["count"] > 0 and not json.loads(call(win, "results"))["querying"],
             "no search results for \"alpha\"")
    QTest.qWait(500)
    QTest.keyClick(win, Qt.Key_Down)
    QTest.keyClick(win, Qt.Key_End)
    QTest.keyClick(win, Qt.Key_Return)
    QTest.qWait(50)
    r = json.loads(call(win, "results"))
    check(r["query"] == "alpha" and r["closed"] >= 1, "Enter on it opens KRunner with the query and closes the launcher")
    call(win, "openMode", "home")
    QTest.qWait(100)
    type_text(win, "zzqxj")
    wait_for(lambda: not json.loads(call(win, "results"))["focus"] and json.loads(call(win, "results"))["visible"], "no search")
    QTest.qWait(1500)
    QTest.keyClick(win, Qt.Key_Down)
    QTest.qWait(50)
    r = json.loads(call(win, "results"))
    check(r["count"] == 0 and r["handoff"] and r["focus"], "no results: Down from the field selects the KRunner row")
    QTest.keyClick(win, Qt.Key_Return)
    QTest.qWait(50)
    check(json.loads(call(win, "results"))["query"] == "zzqxj", "and Enter hands that query over")

    # Launcher 2.0: Search Scope chips (Ctrl+1..Ctrl+5), built-in Quick Actions, Quick Keys,
    # opt-in browsertabs runner gating, and unified keyboard navigation.
    call(win, "openMode", "home")
    QTest.qWait(100)
    sc0 = json.loads(call(win, "scopeState"))
    check(sc0["rowExists"] and not sc0["rowVisible"] and sc0["cardScope"] == "all",
          "scope chips exist and stay hidden until searching (%s)" % sc0)
    type_text(win, "dark")
    QTest.qWait(100)
    sc1 = json.loads(call(win, "scopeState"))
    check(sc1["rowVisible"] and sc1["chipLabels"] == ["All", "Apps", "Files", "Actions", "Windows"]
          and sc1["selectedLabel"] == "All" and sc1["commandCount"] >= 1
          and sc1["firstCommand"] is not None and sc1["firstCommand"]["id"] == "toggle-darkstyle"
          and sc1["commandIndex"] == 0,
          "searching 'dark' shows 5 scope chips and pins Toggle Dark Mode at command row 0 (%s)" % sc1)
    # Bare digits still type into search without changing scope; Ctrl+Alt / Ctrl+Meta chords stay free.
    QTest.keyClick(win, Qt.Key_3, Qt.ControlModifier | Qt.AltModifier)
    QTest.qWait(50)
    check(json.loads(call(win, "scopeState"))["cardScope"] == "all",
          "Ctrl+Alt+3 does not switch search scope")
    # Reset query to "dark" and verify bare digit "2" types into search without switching scope.
    call(win, "openMode", "home")
    QTest.qWait(50)
    type_text(win, "dark2")
    QTest.qWait(50)
    sc_digit = json.loads(call(win, "scopeState"))
    check(sc_digit["cardScope"] == "all" and sc_digit["searchText"] == "dark2",
          "bare digit types into search without switching scope (%s)" % sc_digit)
    QTest.keyClick(win, Qt.Key_Backspace)
    QTest.qWait(50)
    # Ctrl+3 switches to Files scope (hides Quick Actions, narrows runners to files).
    QTest.keyClick(win, Qt.Key_3, Qt.ControlModifier)
    QTest.qWait(50)
    sc_files = json.loads(call(win, "scopeState"))
    check(sc_files["cardScope"] == "files" and sc_files["mockScope"] == "files"
          and sc_files["selectedLabel"] == "Files" and sc_files["commandCount"] == 0
          and "baloosearch" in sc_files["runners"] and "krunner_services" not in sc_files["runners"],
          "Ctrl+3 switches to Files scope, hides commands, and narrows runners (%s)" % sc_files)
    # Ctrl+5 switches to Windows scope; browsertabs stays off unless explicitly opted in.
    QTest.keyClick(win, Qt.Key_5, Qt.ControlModifier)
    QTest.qWait(50)
    sc_win = json.loads(call(win, "scopeState"))
    check(sc_win["cardScope"] == "windows" and sc_win["runners"] == ["windows"],
          "Ctrl+5 switches to Windows scope without opt-in browsertabs (%s)" % sc_win)
    call(win, "setBrowserTabs", True)
    QTest.qWait(50)
    sc_win_tabs = json.loads(call(win, "scopeState"))
    check(sc_win_tabs["runners"] == ["windows", "browsertabs"],
          "enabling searchBrowserTabs adds browsertabs runner to Windows scope (%s)" % sc_win_tabs)
    call(win, "setBrowserTabs", False)
    # Ctrl+4 switches to Actions scope and restores Toggle Dark Mode; Enter runs it immediately.
    QTest.keyClick(win, Qt.Key_4, Qt.ControlModifier)
    QTest.qWait(50)
    sc_act = json.loads(call(win, "scopeState"))
    check(sc_act["cardScope"] == "actions" and sc_act["selectedLabel"] == "Actions"
          and sc_act["commandCount"] >= 1 and sc_act["commandIndex"] == 0,
          "Ctrl+4 switches to Actions scope with Toggle Dark Mode selected (%s)" % sc_act)
    call(win, "clearLastCommand")
    closed_before = sc_act["closed"]
    QTest.keyClick(win, Qt.Key_Return)
    QTest.qWait(50)
    sc_run = json.loads(call(win, "scopeState"))
    check(sc_run["lastCommand"] == {"id": "toggle-darkstyle", "kind": "qs", "value": "toggle-darkstyle"}
          and sc_run["closed"] == closed_before + 1,
          "Enter in search dispatches Toggle Dark Mode immediately and closes (%s)" % sc_run)

    # Quick Key exact match pinning (1-char or short alias), plus query: Quick Key filling search.
    call(win, "setQuickKeys", json.dumps([
        {"key": "cc", "target": "action:open-clipboard", "label": "Clipboard"},
        {"key": "q", "target": "query:night", "label": "Night query"},
    ]))
    call(win, "openMode", "home")
    QTest.qWait(100)
    type_text(win, "cc")
    QTest.qWait(50)
    sc_qk = json.loads(call(win, "scopeState"))
    check(sc_qk["firstCommand"] == {"id": "qk:cc", "title": "Clipboard", "isQuickKey": True}
          and sc_qk["commandIndex"] == 0,
          "Quick Key 'cc' pins to command row 0 (%s)" % sc_qk)
    call(win, "clearLastCommand")
    QTest.keyClick(win, Qt.Key_Return)
    QTest.qWait(50)
    sc_qk_run = json.loads(call(win, "scopeState"))
    check(sc_qk_run["lastCommand"] == {"id": "qk:cc", "kind": "qs", "value": "clipboard"},
          "Enter launches Quick Key action:open-clipboard (%s)" % sc_qk_run)

    # Query Quick Key expands in place without closing launcher and matches built-in Night Light.
    call(win, "openMode", "home")
    QTest.qWait(100)
    closed_q = json.loads(call(win, "scopeState"))["closed"]
    type_text(win, "q")
    QTest.qWait(50)
    QTest.keyClick(win, Qt.Key_Return)
    QTest.qWait(50)
    sc_q = json.loads(call(win, "scopeState"))
    check(sc_q["searchText"] == "night" and sc_q["closed"] == closed_q
          and sc_q["firstCommand"] is not None and sc_q["firstCommand"]["id"] == "toggle-nightlight",
          "query: Quick Key populates search field in place without closing (%s)" % sc_q)

    # Keyboard navigation through command rows into KRunner handoff and Ctrl+1 from results list.
    call(win, "openMode", "home")
    QTest.qWait(100)
    type_text(win, "toggle")
    QTest.qWait(100)
    sc_tog = json.loads(call(win, "scopeState"))
    check(sc_tog["commandCount"] >= 4 and sc_tog["commandIndex"] == 0,
          "'toggle' matches multiple built-in OS toggles (%s)" % sc_tog)
    QTest.keyClick(win, Qt.Key_Down)
    QTest.qWait(50)
    r_nav = json.loads(call(win, "results"))
    check(r_nav["focus"] and r_nav["commandIndex"] == 1 and not r_nav["handoff"],
          "Down from SearchBox moves to second command row when >= 2 commands match (%s)" % r_nav)
    QTest.keyClick(win, Qt.Key_Up)
    QTest.qWait(50)
    check(json.loads(call(win, "results"))["commandIndex"] == 0,
          "Up moves back to first command row")
    QTest.keyClick(win, Qt.Key_End)
    QTest.qWait(50)
    check(json.loads(call(win, "results"))["handoff"],
          "End jumps from command rows to KRunner handoff row")
    QTest.keyClick(win, Qt.Key_Home)
    QTest.qWait(50)
    r_home = json.loads(call(win, "results"))
    check(not r_home["handoff"] and r_home["commandIndex"] == 0,
          "Home jumps back from handoff row to command row 0 (%s)" % r_home)
    QTest.keyClick(win, Qt.Key_2, Qt.ControlModifier)
    QTest.qWait(50)
    check(json.loads(call(win, "scopeState"))["cardScope"] == "apps",
          "Ctrl+2 switches search scope even while ResultsList holds focus")
    call(win, "setQuickKeys", "[]")

    # Switching scope without editing searchText re-runs the active query against the new runners:
    # start in Files scope for "alpha" (0 app rows), switch to Apps via Ctrl+2 (Alpha Test appears),
    # then switch back to Files via Ctrl+3 (stale app result disappears).
    call(win, "openMode", "home")
    QTest.qWait(100)
    type_text(win, "alpha")
    QTest.qWait(100)
    QTest.keyClick(win, Qt.Key_3, Qt.ControlModifier)
    QTest.qWait(600)
    r_files_alpha = json.loads(call(win, "results"))
    check(r_files_alpha["count"] == 0,
          "Files scope for 'alpha' has 0 application result rows (%s)" % r_files_alpha)
    QTest.keyClick(win, Qt.Key_2, Qt.ControlModifier)
    wait_for(lambda: json.loads(call(win, "results"))["count"] > 0
             and not json.loads(call(win, "results"))["querying"],
             "switching Files -> Apps without editing 'alpha' did not populate application matches")
    r_apps_alpha = json.loads(call(win, "results"))
    check(r_apps_alpha["count"] > 0 and json.loads(call(win, "scopeState"))["searchText"] == "alpha",
          "switching Files -> Apps without editing 'alpha' returns live application matches (%s)" % r_apps_alpha)
    QTest.keyClick(win, Qt.Key_3, Qt.ControlModifier)
    QTest.qWait(600)
    r_files_again = json.loads(call(win, "results"))
    check(r_files_again["count"] == 0,
          "switching Apps -> Files without editing 'alpha' clears stale application matches (%s)" % r_files_again)

    # The settings page: the hidden apps by name, one shown again, then all.
    SETTINGS = b"""
import QtQuick
import QtQuick.Window
Window {
    width: 640
    height: 480
    visible: true
    ConfigGeneral {
        id: page
        anchors.fill: parent
        cfg_hiddenApplications: ["pf-test-alpha.desktop", "pf-test-gamma.desktop", "pf-removed-app.desktop"]
    }
    function hidden() { return JSON.stringify(Array.from(page.cfg_hiddenApplications)); }
    // saveConfig() with this live list (the page reads it from Plasmoid.configuration).
    function save(live) { page.saveHidden(JSON.parse(live)); }
    function names() { return JSON.stringify(page.hiddenIds.map(id => page.appInfo(id).name)); }
}
"""
    settings_component = QQmlComponent(engine)
    settings_component.setData(SETTINGS, QUrl.fromLocalFile(str(stage / "contents/ui/SettingsHarness.qml")))
    settings = settings_component.create()
    if settings is None:
        raise AssertionError("settings page did not load: " + "; ".join(e.toString() for e in settings_component.errors()))
    wait_for(lambda: json.loads(call(settings, "names"))[0] == "Alpha Test", "the hidden apps' names did not arrive")
    check(json.loads(call(settings, "names")) == ["Alpha Test", "Gamma Test", "pf-removed-app"],
          "settings: the hidden apps by name (an app no longer installed by its id)")
    buttons = {b.objectName(): b for b in items(settings.contentItem()) if b.objectName().startswith("unhide")}
    check(set(buttons) == {"unhide:pf-test-alpha.desktop", "unhide:pf-test-gamma.desktop", "unhide:pf-removed-app.desktop",
                           "unhideAll"}, "a Show button per hidden app, and Show All")
    QMetaObject.invokeMethod(buttons["unhide:pf-test-gamma.desktop"], "click")
    QTest.qWait(100)
    check(json.loads(call(settings, "hidden")) == ["pf-test-alpha.desktop", "pf-removed-app.desktop"],
          "Show removes that app from the hidden list (Apply then writes it)")
    QMetaObject.invokeMethod(buttons["unhideAll"], "click")
    QTest.qWait(100)
    check(json.loads(call(settings, "hidden")) == [], "Show All empties the hidden list")

    # Apply with the dialog left open (Show All above), then the launcher hides two of those apps
    # again: the next Apply or OK keeps them hidden. `save` is saveConfig() with the live list the
    # launcher's configuration holds.
    call(settings, "save", json.dumps(["pf-test-alpha.desktop", "pf-test-gamma.desktop", "pf-removed-app.desktop"]))
    check(json.loads(call(settings, "hidden")) == [], "Apply after Show All writes an empty list")
    call(settings, "save", json.dumps(["pf-test-alpha.desktop", "pf-test-gamma.desktop"]))
    check(json.loads(call(settings, "hidden")) == ["pf-test-alpha.desktop", "pf-test-gamma.desktop"],
          "apps hidden in the launcher after that Apply stay hidden at the next Apply")

    # Built-in action i18n: a non-English catalog translates built-in action titles and descriptions
    # in both ConfigGeneral (Quick Key selector + default summary) and LauncherCard search results,
    # while preserving user-defined Quick Key labels verbatim.
    class FakeDeI18n(I18n):
        _MAP = {
            "Toggle Dark Mode": "Dunkelmodus umschalten",
            "Switch between Dark and Light theme": "Zwischen dunklem und hellem Design wechseln",
            "Open Clipboard & Snippets": "Zwischenablage & Snippets öffnen",
            "Search clipboard history and saved snippets": "Zwischenablage-Verlauf durchsuchen",
        }

        @Slot(str, str, result=str)
        @Slot(str, str, "QVariant", result=str)
        @Slot(str, str, "QVariant", "QVariant", result=str)
        def i18nc(self, context, text, *args):
            return subst(self._MAP.get(text, text), args)

    de_engine = QQmlEngine()
    de_engine.rootContext().setContextObject(FakeDeI18n(de_engine))
    DE_HARNESS = b"""
import QtQuick
import QtQuick.Window
import "../code/commands.js" as Commands
Window {
    width: 640
    height: 480
    visible: false
    ConfigGeneral {
        id: page
        anchors.fill: parent
        cfg_hiddenApplications: []
        cfg_quickKeys: JSON.stringify([
            {"key": "cc", "target": "action:open-clipboard", "label": ""},
            {"key": "myclip", "target": "action:open-clipboard", "label": "Meine Ablage"}
        ])
    }
    BuiltinActionText {
        id: actionText
    }
    function probe() {
        const darkOpt = page.quickKeyTargetOptions.find(o => o.value === "action:toggle-darkstyle");
        const summaries = page.quickKeyEntries.map(e => page.quickKeySummary(e));
        const matches = Commands.matchCommands("dunkelmodus", "all", [], actionText.localizedMap);
        const qkDefault = Commands.matchCommands("cc", "all", page.quickKeyEntries, actionText.localizedMap);
        const qkCustom = Commands.matchCommands("myclip", "all", page.quickKeyEntries, actionText.localizedMap);
        return JSON.stringify({
            darkOptText: darkOpt ? darkOpt.text : "",
            summaries: summaries,
            deMatchTitle: matches.length ? matches[0].title : "",
            deMatchDesc: matches.length ? matches[0].description : "",
            qkDefaultTitle: qkDefault.length ? qkDefault[0].title : "",
            qkDefaultDesc: qkDefault.length ? qkDefault[0].description : "",
            qkCustomTitle: qkCustom.length ? qkCustom[0].title : "",
            qkCustomDesc: qkCustom.length ? qkCustom[0].description : "",
        });
    }
}
"""
    de_comp = QQmlComponent(de_engine)
    de_comp.setData(DE_HARNESS, QUrl.fromLocalFile(str(stage / "contents/ui/DeI18nHarness.qml")))
    de_win = de_comp.create()
    if de_win is None:
        raise AssertionError("i18n harness did not load: " + "; ".join(e.toString() for e in de_comp.errors()))
    de_probe = json.loads(call(de_win, "probe"))
    check(
        de_probe["darkOptText"] == "Dunkelmodus umschalten"
        and de_probe["summaries"] == ["Zwischenablage & Snippets öffnen", "Meine Ablage"]
        and de_probe["deMatchTitle"] == "Dunkelmodus umschalten"
        and de_probe["deMatchDesc"] == "Zwischen dunklem und hellem Design wechseln"
        and de_probe["qkDefaultTitle"] == "Zwischenablage & Snippets öffnen"
        and de_probe["qkDefaultDesc"] == "Zwischenablage-Verlauf durchsuchen"
        and de_probe["qkCustomTitle"] == "Meine Ablage"
        and de_probe["qkCustomDesc"] == "Zwischenablage-Verlauf durchsuchen",
        "built-in action i18n translates titles/descriptions and preserves custom Quick Key labels (%s)" % de_probe,
    )

    # ActionMenu.qml: local .desktop document in Recent Files keeps Copy Path and never offers
    # Launch on Dedicated GPU, while an installed application row gets Launch on Dedicated GPU.
    MENU_HARNESS = b"""
import QtQuick
import QtQuick.Window
Window {
    width: 320
    height: 240
    visible: false
    Item { id: anchor; width: 40; height: 40 }
    ListModel { id: docsModel }
    ListModel { id: appsModel }
    QtObject {
        id: menuLauncher
        property bool hasDiscreteGpu: true
        property bool tablet: false
        property var favoritesModel: null
        property var recentDocsModel: docsModel
        property var recentFoldersModel: null
        property var placesModel: null
        function dockApplet() { return null }
        function splitAppId() { return "" }
    }
    ActionMenu {
        id: am
        launcher: menuLauncher
    }
    function inspect(isDoc, fav, url) {
        am.openFor(isDoc ? docsModel : appsModel, 0, {
            favoriteId: fav,
            url: url,
            hasActionList: false,
            actionList: []
        }, anchor, 0, 0);
        const ids = (am.actionList || []).map(a => String(a.actionId || ""));
        am.menu.close();
        return JSON.stringify(ids);
    }
}
"""
    menu_comp = QQmlComponent(engine)
    menu_comp.setData(MENU_HARNESS, QUrl.fromLocalFile(str(stage / "contents/ui/ActionMenuHarness.qml")))
    menu_win = menu_comp.create()
    if menu_win is None:
        raise AssertionError("ActionMenu harness did not load: " + "; ".join(e.toString() for e in menu_comp.errors()))
    doc_ids = json.loads(call(menu_win, "inspect", True,
                              "file:///home/user/Downloads/example.desktop",
                              "file:///home/user/Downloads/example.desktop"))
    doc_sys_ids = json.loads(call(menu_win, "inspect", True,
                                  "file:///usr/share/applications/org.kde.dolphin.desktop",
                                  "file:///usr/share/applications/org.kde.dolphin.desktop"))
    app_ids = json.loads(call(menu_win, "inspect", False,
                              "applications:org.kde.dolphin.desktop",
                              "file:///usr/share/applications/org.kde.dolphin.desktop"))
    check(
        "_fusion_copy_path" in doc_ids and "_fusion_dgpu" not in doc_ids
        and "_fusion_copy_path" in doc_sys_ids and "_fusion_dgpu" not in doc_sys_ids
        and "_fusion_dgpu" in app_ids and "_fusion_copy_path" not in app_ids,
        "ActionMenu keeps Copy Path (no GPU action) for local .desktop documents and GPU action for apps "
        "(doc=%s, sysDoc=%s, app=%s)" % (doc_ids, doc_sys_ids, app_ids),
    )

    # Kicker reads hiddenApplications (and offers Hide Application) through
    # `appletInterface.configuration`, which a Plasma 6 PlasmoidItem does not have: main.qml must
    # declare it. Here a stand-in configuration hides Alpha.
    main_qml = (package / "contents/ui/main.qml").read_text()
    check(re.search(r"^    readonly property QtObject configuration: Plasmoid\.configuration$", main_qml, re.M) is not None,
          "main.qml gives Kicker the applet's configuration (appletInterface.configuration)")
    check("Commands.runnersForScope(" in main_qml and "function runCommand(" in main_qml
          and "function copyPath(" in main_qml and "function launchOnDiscreteGpu(" in main_qml
          and "property bool hasDiscreteGpu" in main_qml
          and "onRunnersChanged:" in main_qml and "Qt.binding(() => root.searchText)" in main_qml,
          "main.qml wires dynamic scope runners, query restart on runner change, runCommand, copyPath, and hybrid-GPU fallback")
    tablet_qml = (package / "contents/ui/TabletSheet.qml").read_text()
    check("searchScope" in tablet_qml and "commandMatches" in tablet_qml and "tabletSearchScopeChips" in tablet_qml,
          "TabletSheet.qml wires search scope chips and commandMatches")
    with warnings.catch_warnings():
        # PySide6 6.11 marks the constructor deprecated (its parent argument); Kicker needs the type.
        warnings.simplefilter("ignore", DeprecationWarning)
        config = QQmlPropertyMap()
    config.insert("hiddenApplications", ["pf-test-alpha.desktop"])
    engine.rootContext().setContextProperty("testConfig", config)
    KICKER = b"""
import QtQuick
import org.kde.plasma.private.kicker as Kicker
QtObject {
    id: probe
    property QtObject withConfig: QtObject { property QtObject configuration: testConfig }
    property QtObject withoutConfig: QtObject {}
    property Kicker.RootModel rootWith: Kicker.RootModel {
        autoPopulate: false; appletInterface: probe.withConfig; flat: true; sorted: true
        showAllApps: true; showRecentApps: false; showRecentDocs: false; showRecentFolders: false
    }
    property Kicker.RootModel rootWithout: Kicker.RootModel {
        autoPopulate: false; appletInterface: probe.withoutConfig; flat: true; sorted: true
        showAllApps: true; showRecentApps: false; showRecentDocs: false; showRecentFolders: false
    }
    property var readers: []
    // Test apps in the all-apps list. (Their menus are not read: Kicker builds them with the
    // applet behind appletInterface, which this stand-in is not; the VM scenario shows them.)
    function apps(which) {
        const root = which === "with" ? rootWith : rootWithout;
        root.refresh();
        const all = root.modelForRow(0);
        const reader = Qt.createQmlObject('import QtQuick; Instantiator { delegate: QtObject { '
            + 'required property string display } }', probe);
        reader.model = all;
        const out = [];
        for (let i = 0; i < reader.count; ++i) {
            const e = reader.objectAt(i);
            if (e.display.indexOf(" Test") > 0) {
                out.push(e.display);
            }
        }
        reader.destroy();
        return JSON.stringify(out.sort());
    }
}
"""
    kicker_component = QQmlComponent(engine)
    kicker_component.setData(KICKER, QUrl.fromLocalFile(str(stage / "contents/ui/KickerProbe.qml")))
    kicker = kicker_component.create()
    if kicker is None:
        raise AssertionError("Kicker probe did not load: " + "; ".join(e.toString() for e in kicker_component.errors()))
    check(json.loads(call(kicker, "apps", "with")) == ["Beta Test", "Gamma Test"],
          "with the configuration Kicker leaves the hidden app out")
    check(json.loads(call(kicker, "apps", "without")) == ["Alpha Test", "Beta Test", "Gamma Test"],
          "without it (a plain PlasmoidItem) the hidden list has no effect")

    # The chips: Left and Right walk All -> Recent -> Office.
    call(win, "openMode", "home")
    QTest.qWait(100)
    call(win, "selectChip", 1)
    QTest.qWait(100)
    check(json.loads(call(win, "state"))["view"] == "history", "the second chip is Recent")

    # The chips are rebuilt when the menu changes (Hide Application on the last app of a category
    # drops its chip): the chosen category stays chosen by key, and a category that is gone gives
    # way to "All" instead of the next category, or an empty grid titled "Pinned".
    fixed = [{"key": "all", "label": "All", "row": -1, "view": "home"},
             {"key": "recentapps", "label": "Recent", "row": -1, "view": "history"},
             {"key": "places", "label": "Places", "row": -1, "view": "places"}]
    office = {"key": "office", "label": "Office", "row": 3, "view": "category"}
    call(win, "selectChip", 3)
    QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["view"] == "category" and s["chip"] == 3 and s["chipKey"] == "office", "the Office chip is chosen")
    call(win, "setChips", json.dumps(fixed + [{"key": "education", "label": "Education", "row": 2, "view": "category"},
                                              dict(office, row=4)]))
    QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["view"] == "category" and s["chip"] == 4 and s["chipKey"] == "office",
          "a chip added before it: Office stays chosen at its new place (%s)" % s)
    call(win, "setChips", json.dumps(fixed + [{"key": "graphics", "label": "Graphics", "row": 2, "view": "category"}]))
    QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["view"] == "home" and s["chip"] == 0, "its category gone: back to All, not the next chip (%s)" % s)
    call(win, "setChips", json.dumps(fixed + [office]))
    call(win, "selectChip", 3)
    call(win, "setChips", json.dumps(fixed))
    QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["view"] == "home" and s["chip"] == 0, "the last chip gone: All, not an empty grid titled Pinned (%s)" % s)

    # The Recent and Places chips turned off in the settings (showRecentApps, showPlaces): the
    # launcher builds its chips without them. Shown while it goes, Recent gives way to All; an open
    # request for a chip that is off opens the home view.
    call(win, "setChips", json.dumps(fixed + [office]))
    call(win, "selectChip", 1)
    QTest.qWait(100)
    call(win, "setChips", json.dumps([fixed[0], office]))
    QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["view"] == "home" and s["chip"] == 0, "the Recent chip turned off while shown: All (%s)" % s)
    for mode in ("history", "places"):
        call(win, "openMode", mode)
        QTest.qWait(100)
        s = json.loads(call(win, "state"))
        check(s["view"] == "home" and s["chip"] == 0, "open request \"%s\" with its chip off: the home view (%s)" % (mode, s))
    call(win, "setChips", json.dumps(fixed + [office]))
    QTest.qWait(100)

    # An empty view under the chips (Recent with the activity history off or no app used yet, a
    # category without apps): Tab and Down go on to the footer instead of stopping on the chips,
    # Shift+Tab and Up from the footer come back to them, and Down from the search field reaches the
    # chips.
    call(win, "emptyHistory", True)
    call(win, "openMode", "history")
    win.requestActivate()
    QTest.qWaitForWindowActive(win)
    QTest.qWait(200)
    s = json.loads(call(win, "state"))
    check(s["view"] == "history" and s["primaryCount"] == 0 and s["lastCount"] == 0, "Recent with an empty history (%s)" % s)
    for key, name in ((Qt.Key_Tab, "Tab"), (Qt.Key_Down, "Down")):
        call(win, "focusChips")
        QTest.qWait(50)
        QTest.keyClick(win, key)
        QTest.qWait(100)
        where = call(win, "focusAt")
        check(where == "footer:first", "empty Recent: %s on the chips goes to the footer (%r)" % (name, where))
    for key, name, modifier in ((Qt.Key_Backtab, "Shift+Tab", Qt.ShiftModifier), (Qt.Key_Up, "Up", Qt.NoModifier)):
        call(win, "focusChips")
        QTest.keyClick(win, Qt.Key_Tab)
        QTest.qWait(50)
        QTest.keyClick(win, key, modifier)
        QTest.qWait(100)
        where = call(win, "focusAt")
        check(where == "chips", "empty Recent: %s from the footer goes back to the chips (%r)" % (name, where))
    call(win, "openMode", "history")
    QTest.qWait(100)
    QTest.keyClick(win, Qt.Key_Down)
    QTest.qWait(100)
    where = call(win, "focusAt")
    check(where == "chips", "empty Recent: Down from the search field reaches the chips (%r)" % where)
    call(win, "setChips", json.dumps(fixed + [office]))
    call(win, "selectChip", 3)
    QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["view"] == "category" and s["primaryCount"] == 0, "a category without apps (%s)" % s)
    call(win, "focusChips")
    QTest.keyClick(win, Qt.Key_Tab)
    QTest.qWait(100)
    where = call(win, "focusAt")
    check(where == "footer:first", "an empty category: Tab on the chips goes to the footer (%r)" % where)
    call(win, "emptyHistory", False)
    call(win, "openMode", "history")
    QTest.qWait(200)
    call(win, "focusChips")
    QTest.keyClick(win, Qt.Key_Tab)
    QTest.qWait(100)
    s = json.loads(call(win, "state"))
    check(s["primaryFocus"] and call(win, "focusAt") == "grid", "with apps in it, Tab on the chips still goes to the first one")
    call(win, "setTablet", True)
    QTest.qWait(80)
    chips = json.loads(call(win, "chipSizes"))
    check(len(chips) >= 3 and all(w >= 44 and h >= 44 for w, h in chips),
          "touch mode: the category chips reach 44 x 44 (%r)" % (chips,))

    # Task 6 luxury surfaces, Light WCAG contrast, unclipped reveal, view slide, and 0.95 press scale
    # tested under both AnimationDurationFactor=1 and AnimationDurationFactor=0.
    for factor in (1, 0):
        cfg = tempfile.mkdtemp(prefix=f"pf-launcher-lux-f{factor}-")
        try:
            (Path(cfg) / "kdeglobals").write_text(f"[KDE]\nAnimationDurationFactor={factor}\n", encoding="utf-8")
            env = dict(os.environ, XDG_CONFIG_HOME=cfg, QT_QUICK_CONTROLS_STYLE="org.kde.desktop")
            proc = subprocess.run([sys.executable, __file__, "--luxury-factor", str(factor), str(stage)],
                                  env=env, check=False)
            check(proc.returncode == 0, f"launcher luxury checks (factor {factor}) passed")
        finally:
            shutil.rmtree(cfg, ignore_errors=True)

    print(f"views: {checks} checks passed")
finally:
    kamd.terminate()
    try:
        kamd.wait(5)
    except subprocess.TimeoutExpired:
        kamd.kill()
    shutil.rmtree(home, ignore_errors=True)
