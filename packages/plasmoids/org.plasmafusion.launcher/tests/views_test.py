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
import shlex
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
_LUXURY_MODE = len(sys.argv) >= 4 and sys.argv[1] in ("--luxury-factor", "--review-visual")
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


def check_calendar_tile():
    engine = QQmlEngine()
    component = QQmlComponent(engine)
    component.setData(b"""
        import QtQuick
        AppTile {
            id: tile
            visible: false
            index: 0
            property string appId: "kate.desktop"
            model: ({favoriteId: appId, display: "Test"})
            function labels() {
                const result = [];
                function visit(item) {
                    if (item instanceof Text && item.text !== tile.label)
                        result.push(item.text);
                    for (const child of item.children)
                        visit(child);
                }
                visit(tile);
                return JSON.stringify(result);
            }
        }
    """, QUrl.fromLocalFile(str(stage / "contents/ui/TileHarness.qml")))
    tile = component.create()
    assert tile is not None, component.errorString()

    def labels():
        return json.loads(QMetaObject.invokeMethod(tile, "labels", Q_RETURN_ARG("QVariant")))

    check(not labels(), "ordinary apps retain no calendar labels")
    for _ in range(2):
        tile.setProperty("appId", "korganizer.desktop")
        date_labels = labels()
        check(tile.property("calendarTile") and len(date_labels) == 2 and str(time.localtime().tm_mday) in date_labels,
              "a calendar assigned while hidden has both labels and today's day immediately")
        tile.setProperty("appId", "kate.desktop")
        QTest.qWait(20)
        check(not labels(), "changing back to an ordinary app releases the calendar labels")


def check_command_runner():
    # Exercise the same inline runner as main.qml, without starting the rest of the applet.
    source = (package / "contents/ui/main.qml").read_text()
    runner = source[source.index("    readonly property string copyTextFallbackCommand:"):
                    source.index("    function detectDiscreteGpu(")]
    harness = """
import QtQuick
import org.kde.plasma.plasma5support as P5Support
Item {
    id: root
    property var replies: []
    property string command
    property int removed: 0
    P5Support.DataSource {
        id: observer
        engine: "executable"
        connectedSources: []
        onSourceRemoved: name => { if (name.startsWith(root.command)) root.removed++; }
    }
    function retained(): int {
        return observer.data.keys().filter(k => k.startsWith(command)).length;
    }
    function read(again: bool): void {
        runExec(command, (code, out) => {
            replies.push(code + ":" + out.trim());
            if (again) read(false);
        });
    }
    function overlap(): void {
        runExec(command, null);
        read(false);
    }
""" + runner + "}"
    engine = QQmlEngine()
    component = QQmlComponent(engine)
    component.setData(harness.encode(), QUrl())
    item = component.create()
    if item is None:
        raise AssertionError("; ".join(e.toString() for e in component.errors()))

    state = home / "workspace-list"
    path = shlex.quote(str(state))
    command = f"cat {path}"
    item.setProperty("command", command)
    for i in range(8):
        state.write_text(str(i))
        item.read(False)
        wait_for(lambda: item.property("removed") == i + 1, "workspace read did not finish")
    check(item.property("replies").toVariant() == [f"0:{i}" for i in range(8)],
          "repeated workspace reads see fresh output")
    check(0 < item.retained() <= 2, "repeated workspace reads reuse retired source names")
    state.write_text("new")
    item.setProperty("command", f"{command} && printf changed > {path}")
    item.read(True)
    wait_for(lambda: item.property("removed") == 10, "callback retry did not finish")
    check(item.property("replies").toVariant()[8:] == ["0:new", "0:changed"],
          "a retry from the callback cannot replay the previous result")
    # Both concurrent reads must see the same file without racing a write to it.
    state.write_text("overlap")
    item.setProperty("command", command)
    item.overlap()
    wait_for(lambda: item.property("removed") == 12, "a pending call without a handler was lost")
    check(len(item.property("replies").toVariant()) == 11, "overlap delivers exactly one callback")
    check(item.property("replies").toVariant()[10] == "0:overlap",
          "the overlapping read returns the current workspace list")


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
    @Slot(str, str, "QVariant", "QVariant", "QVariant", result=str)
    @Slot(str, str, "QVariant", "QVariant", "QVariant", "QVariant", result=str)
    def i18nc(self, context, text, *args):
        return subst(text, args)

    @Slot(str, str, str, int, result=str)
    @Slot(str, str, str, int, "QVariant", result=str)
    def i18ncp(self, context, singular, plural, n, *args):
        return subst(singular if n == 1 else plural, [n, *args])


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
            cardOpacity: launcherWin.card ? launcherWin.card.opacity : null,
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
            check("card.playReveal()" in win_src and "activeMotion.toggle" in card_src,
                  "LauncherWindow uses the card's motion.toggle reveal")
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
            check(w_mid["visible"] and w_mid["opacity"] == 1 and w_mid["cardOpacity"] < 0.99,
                  f"factor 1: only the card fades on open ({w_mid})")
            QTest.qWait(220)
            w_done = jcall("windowContract")
            check(w_done["opacity"] == 1 and w_done["cardOpacity"] > 0.99,
                  f"factor 1: LauncherWindow settles inside 300 ms launcher_settled_ms ({w_done})")
        else:
            w_red = jcall("windowContract")
            check(w_red["visible"] and w_red["opacity"] == 1 and w_red["cardOpacity"] == 1,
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


# Review and Retry (WorkspaceReview.qml) with a stand-in launcher: every helper command it asks
# for is kept, and the test answers it (code, stdout) as the helper would.
REVIEW_HARNESS = b"""
import QtQuick
import QtQuick.Layouts
Item {
    id: host
    property var calls: []
    property var handlers: []
    property bool tablet: false
    property rect area: Qt.rect(0, 0, 1440, 900)
    readonly property var names: ({ "org.kde.kate.desktop": "Kate", "org.kde.dolphin.desktop": "Dolphin",
                                    "org.kde.konsole.desktop": "Konsole", "org.kde.okular.desktop": "Okular",
                                    "org.kde.gwenview.desktop": "Gwenview", "org.kde.kcalc.desktop": "KCalc" })
    QtObject {
        id: stub
        function runExec(command, handler) {
            host.calls = host.calls.concat([command]);
            host.handlers.push(handler);
        }
        function appInfos(ids) {
            const out = {};
            for (const id of ids) {
                out[id] = { name: host.names[id] || id.replace(/\\.desktop$/, ""), icon: "utilities-terminal" };
            }
            return out;
        }
    }
    property WorkspaceReview review: WorkspaceReview {
        launcher: stub
        tablet: host.tablet
        area: host.area
    }
    function footerGutter() {
        const retry = find(review.contentItem, "reviewRetry");
        const again = find(review.contentItem, "reviewAgain");
        let outer = retry.parent;
        while (outer && outer.contentY === undefined) outer = outer.parent;
        if (!outer) return -1;
        const bar = outer.children.find(item => item.orientation !== undefined && item.size !== undefined);
        if (!bar || !bar.visible || bar.size >= 1) return -1;
        const right = item => item.mapToItem(outer, item.width, 0).x;
        return bar.x - Math.max(right(retry), right(again));
    }
    function focusInside() {
        const item = review.activeFocusItem;
        if (!item) return false;
        const y = item.mapToItem(review.mainItem, 0, 0).y;
        return y >= -0.5 && y + item.height <= review.mainItem.height + 0.5;
    }
    function start(id, name) { review.start(id, name); }
    function finish(i, code, out) { handlers[i](code, out); }
    function toggle(slot, candidate) { review.toggle(slot, candidate); }
    function mainItem() { return review.mainItem; }
    // What the Dialog gave the window and its main item, what the content needs, the limits the
    // Dialog reads (Layout.*), and where the footer, the confirmation and the first choice are.
    function geometry() {
        const holder = review.mainItem;
        const footer = find(review.contentItem, "reviewRetry").parent;
        const column = footer.parent;
        const choice = find(review.contentItem, "reviewChoice-0-0");
        let flick = choice ? choice.parent : null;
        while (flick && flick.contentY === undefined) flick = flick.parent;
        const consent = find(review.contentItem, "reviewConsent");
        const top = item => item.mapToItem(review.contentItem, 0, 0).y;
        const inFlick = item => item.mapToItem(flick, 0, 0).y >= -0.5
            && item.mapToItem(flick, 0, 0).y + item.height <= flick.height + 0.5;
        return JSON.stringify({
            phase: review.phase, window: review.height, windowWidth: review.width,
            holder: holder.height, holderWidth: holder.width, need: column.implicitHeight,
            cap: holder.maxHeight - review.margins.top - review.margins.bottom,
            margins: review.margins.top + review.margins.bottom,
            minHeight: holder.Layout.minimumHeight, maxHeight: holder.Layout.maximumHeight,
            footerBottom: footer.mapToItem(holder, 0, footer.height).y, footerInWindow: top(footer) + footer.height,
            choiceVisible: choice !== null && flick !== null && choice.visible && inFlick(choice)
                && top(choice) + choice.height <= review.height + 0.5,
            consentShown: consent !== null && consent.visible && top(consent) >= 0
                && top(consent) + consent.height <= top(footer) + 0.5,
            scrolls: flick !== null && flick.contentHeight > flick.height + 0.5,
        });
    }
    // The list's scroll bar (an overlay on the list's right edge) and the rightmost edge of
    // anything in the list a user reads or uses: statuses, answers, choices and their reasons.
    function gutter() {
        const choice = find(review.contentItem, "reviewChoice-0-0") || find(review.contentItem, "reviewLaunch-2");
        let flick = choice ? choice.parent : null;
        while (flick && flick.contentY === undefined) flick = flick.parent;
        if (!flick) return JSON.stringify({ bar: false });
        let bar = null;
        for (const kid of flick.children) {
            if (kid.orientation !== undefined && kid.size !== undefined && kid.position !== undefined) bar = kid;
        }
        let right = 0;
        let rightmost = "";
        for (const item of all(flick.contentItem, [])) {
            if (!shown(item) || !/^review(SlotHeading|SlotStatus|SlotResult|Choice|Launch|Reason)/.test(item.objectName)) continue;
            const edge = item.mapToItem(flick, item.width, 0).x;
            if (edge > right) { right = edge; rightmost = item.objectName; }
        }
        return JSON.stringify({ bar: bar !== null && shown(bar) && bar.size < 1, barX: bar ? bar.x : -1,
                                barWidth: bar ? bar.width : 0, right: right, rightmost: rightmost, list: flick.width });
    }
    // The list's rows (headings, choices, starts, reasons), each below the one before and none
    // empty, and each heading around its status and answer.
    function stacking() {
        const first = find(review.contentItem, "reviewSlotHeading-0");
        let flick = first ? first.parent : null;
        while (flick && flick.contentY === undefined) flick = flick.parent;
        if (!flick) return JSON.stringify({ rows: 0, overlaps: [], outside: [], empty: [] });
        const rows = [];
        const outside = [];
        const empty = [];
        for (const item of all(flick.contentItem, [])) {
            if (!shown(item)) continue;
            const name = item.objectName;
            if (/^review(SlotHeading|Choice|Launch|Reason)-/.test(name)) {
                const top = item.mapToItem(flick.contentItem, 0, 0).y;
                rows.push({ name: name, top: top, bottom: top + item.height });
                if (item.height < 1) empty.push(name);
            } else if (/^review(SlotStatus|SlotResult)-/.test(name)) {
                const heading = find(review.contentItem, "reviewSlotHeading-" + name.split("-")[1]);
                const p = heading ? item.mapToItem(heading, 0, 0) : null;
                if (!p || p.y < -0.5 || p.y + item.height > heading.height + 0.5
                        || p.x < -0.5 || p.x + item.width > heading.width + 0.5) outside.push(name);
            }
        }
        rows.sort((a, b) => a.top - b.top);
        const overlaps = [];
        for (let i = 1; i < rows.length; ++i) {
            if (rows[i].top < rows[i - 1].bottom - 0.5) overlaps.push([rows[i - 1].name, rows[i].name]);
        }
        return JSON.stringify({ rows: rows.length, overlaps: overlaps, outside: outside, empty: empty });
    }
    function commands() { return JSON.stringify(calls); }
    // The colours the review draws with, and the theme's window background under them.
    function palette() {
        const holder = review.mainItem;
        const at = holder.mapToItem(null, 0, 0);
        return JSON.stringify({ dark: review.pal.dark, background: String(review.themeBackground),
                                text: String(review.pal.text), secondary: String(review.pal.textSecondary),
                                muted: String(review.pal.muted), accent: String(review.pal.accentFill),
                                hover: String(review.pal.rowHover), focus: String(review.pal.focusRing),
                                box: [at.x, at.y, holder.width, holder.height] });
    }
    // A move, a start and the confirmation, as the keyboard and pointer make them.
    function choose() {
        review.toggle(1, 1);
        review.toggle(2, -1);
        review.confirmMoves(true);
        return review.canRetry;
    }
    function find(item, name) {
        if (!item) return null;
        if (item.objectName === name) return item;
        const kids = item.children || [];
        for (let i = 0; i < kids.length; ++i) {
            const hit = find(kids[i], name);
            if (hit) return hit;
        }
        return null;
    }
    function all(item, out) {
        if (!item) return out;
        out.push(item);
        const kids = item.children || [];
        for (let i = 0; i < kids.length; ++i) all(kids[i], out);
        return out;
    }
    function shown(item) {
        for (let it = item; it; it = it.parent) {
            if (!it.visible || it.opacity === 0) return false;
        }
        return true;
    }
    // Whether an item in the list lies inside the list's visible part (scrolled into view).
    function inView(name) {
        const item = find(review.contentItem, name);
        let flick = item ? item.parent : null;
        while (flick && flick.contentY === undefined) flick = flick.parent;
        if (!item || !flick || !shown(item)) return false;
        const y = item.mapToItem(flick, 0, 0).y;
        return y >= -0.5 && y + item.height <= flick.height + 0.5;
    }
    // Where an item is in the review window, for a click there (scrolled into view first, as a
    // user would).
    function centerOf(name) {
        const item = find(review.contentItem, name);
        if (!item) return "[-1, -1]";
        review.reveal(item);
        const p = item.mapToItem(null, item.width / 2, item.height / 2);
        return JSON.stringify([Math.round(p.x), Math.round(p.y)]);
    }
    function control(name) {
        const item = find(review.contentItem, name);
        if (!item) return null;
        return { shown: shown(item), enabled: item.enabled, checked: item.checked === true,
                 width: item.width, height: item.height, focus: item.activeFocus, visualFocus: item.visualFocus === true,
                 role: item.Accessible.role, accName: item.Accessible.name, accDescription: item.Accessible.description,
                 text: String(item.text || "") };
    }
    function state() {
        const texts = [];
        const controls = {};
        for (const item of all(review.contentItem, [])) {
            if (!shown(item)) continue;
            if (item.text !== undefined && typeof item.text === "string" && item.text.length > 0
                    && item.font !== undefined) {
                texts.push(item.text);
            }
            if (/^review(Choice|Launch|Consent|Retry|Again|Close|SlotHeading|SlotStatus|SlotResult|Status|Notice|Reason)/.test(item.objectName)) {
                controls[item.objectName] = control(item.objectName);
            }
        }
        const focused = review.activeFocusItem;
        let focusName = "";
        for (let it = focused; it; it = it.parent) {
            if (it.objectName && /^review/.test(it.objectName)) { focusName = it.objectName; break; }
        }
        return JSON.stringify({
            visible: review.visible, phase: review.phase, selected: review.selection.length,
            selection: review.selection, consent: review.consentGiven, canRetry: review.canRetry,
            calls: calls.length, texts: texts, controls: controls, focus: focusName,
            width: review.width, height: review.height, x: review.x, y: review.y, ts: review.metrics.ts,
        });
    }
}
"""


REVIEW_TOKEN = "a" * 24
H1, H2, H3, H4 = ("1" * 16, "2" * 16, "3" * 16, "4" * 16)


def review_reply(expires_ms, status=None, keep=None, set_id="coding"):
    """The helper's `review --json` for the set `set_id`; `status` turns slots to another status,
    `keep` keeps only those slots (numbered again from 0)."""
    def target(**o):
        return dict({"display": "DP-1", "desktop": 1, "displayAvailable": True, "desktopAvailable": True,
                     "tiling": False}, **o)

    def cand(**o):
        return dict({"handle": None, "display": "eDP-1", "desktop": 2, "x": 0, "y": 0, "width": 50, "height": 100,
                     "state": "movable"}, **o)
    slots = [
        {"index": 0, "app": "org.kde.kate.desktop", "status": "elsewhere", "target": target(), "omitted": 0,
         "candidates": [cand(handle=H1), cand(state="fullscreen", x=10), cand(handle=H2, state="tiled", x=50)]},
        {"index": 1, "app": "org.kde.kate.desktop", "status": "elsewhere", "target": target(desktop=2), "omitted": 3,
         "candidates": [cand(handle=H1), cand(handle=H3, x=60, width=40)]},
        {"index": 2, "app": "org.kde.dolphin.desktop", "status": "missing", "target": target(display=""), "omitted": 0,
         "candidates": []},
        {"index": 3, "app": "org.kde.konsole.desktop", "status": "unavailable",
         "target": target(display="HDMI-A-1", displayAvailable=False), "omitted": 0, "candidates": []},
        {"index": 4, "app": "org.kde.okular.desktop", "status": "waiting", "target": target(), "omitted": 0,
         "candidates": []},
        {"index": 5, "app": "org.kde.gwenview.desktop", "status": "placed", "target": target(), "omitted": 0,
         "candidates": []},
        {"index": 6, "app": "org.kde.kcalc.desktop", "status": "elsewhere", "target": target(tiling=True), "omitted": 0,
         "candidates": [cand(handle=H4)]},
    ]
    for index, new in (status or {}).items():
        slots[index]["status"] = new
        if new != "elsewhere":
            slots[index]["candidates"] = []
    if keep is not None:
        slots = [dict(slots[i], index=n) for n, i in enumerate(keep)]
    return json.dumps({"available": True, "set": set_id, "token": REVIEW_TOKEN, "expiresAtMs": expires_ms,
                       "slots": slots})


def review_size(geometry, what, window):
    """The review window's real height is what its content needs (at most the area's cap, and the
    Dialog's own cap, the screen's available height), the main item fills it, the limits
    libplasma's Dialog reads (Layout.*) are what the content asks for, and the footer ends inside
    the main item and the window; once the review is there, its first choice shows."""
    g = json.loads(geometry)
    g["screen"] = window.screen().availableGeometry().height()
    wanted = min(g["need"], g["cap"])
    need = min(wanted, g["screen"] - g["margins"])
    ok = (abs(g["holder"] - need) <= 1 and abs(g["window"] - g["holder"] - g["margins"]) <= 1
          and abs(g["minHeight"] - wanted) <= 1 and abs(g["maxHeight"] - wanted) <= 1
          and g["footerBottom"] <= g["holder"] + 0.5 and g["footerInWindow"] <= g["window"] + 0.5
          and (g["phase"] != "ready" or g["choiceVisible"]))
    return ok, f"review size: {what} ({g})", g


def stale_main_item_size(host, window, height):
    """What libplasma 6.8.4's Dialog does on Wayland when the content's height changes while the
    window still has its previous height: updateLayoutParameters() (dialog.cpp) disconnects the main
    item (`mainItem->disconnect(q)`) and writes the window's size into it (`mainItem->setSize(...)`,
    QQuickItem::setSize(), which bypasses the item's bindings), then the Dialog applies the limit
    updates still pending (updateMaximumHeight() and updateMinimumHeight() end in
    updateLayoutParameters(), which connects the main item again). The order of these calls depends
    on the platform (Qt Wayland delivers resizes synchronously, QWaylandWindow::setGeometry), so the
    write is replayed here with the Dialog's own slots; `height` is the window's previous height."""
    from PySide6.QtCore import SIGNAL, SLOT, QSizeF
    holder = call(host, "mainItem")
    margins = json.loads(call(host, "geometry"))["margins"]
    for signal in ("widthChanged()", "heightChanged()"):
        QObject.disconnect(holder, SIGNAL(signal), window, SLOT("slotMainItemSizeChanged()"))
    holder.setSize(QSizeF(holder.width(), height - margins))
    for slot in ("updateMaximumHeight", "updateMinimumHeight"):
        QMetaObject.invokeMethod(window, slot)
    QTest.qWait(60)


def stale_configure(window, height, width=None):
    """What Qt Wayland does with a configure that KWin sent before the window grew and applies
    after it: KWin's activation of a newly mapped window carries the size it was mapped with
    (XdgToplevelWindow::sendRoleConfigure(), moveResizeGeometry()), and Qt applies configures later
    (QWaylandWindow::applyConfigureWhenPossible()), so a review that arrived in between is undone.
    Qt 6.11.3 and 6.12.1 resize the real window to it even below the minimum the window declared
    (resizeFromApplyConfigure() -> setGeometry(), not bounded), and libplasma's
    Dialog::resizeEvent() writes that size into the main item with its own size slot disconnected.
    Offscreen, QWindow::resize() takes the same route from the platform window's geometry change to
    Dialog::resizeEvent()."""
    window.resize(window.width() if width is None else width, height)
    QTest.qWait(80)


def check_work_area_windows(engine):
    from PySide6.QtCore import QPoint
    from PySide6.QtTest import QSignalSpy

    # Fit the offscreen output while changing the panel's edge and thickness in one open.
    screen = app.primaryScreen().availableGeometry()
    areas = [screen.adjusted(0, 34, 0, 0), screen.adjusted(0, 0, 0, -62),
             screen.adjusted(62, 0, 0, 0), screen.adjusted(0, 0, -62, 0)]
    for name in ("BackdropWindow", "SheetWindow"):
        component = QQmlComponent(engine, QUrl.fromLocalFile(str(stage / f"contents/ui/{name}.qml")))
        window = component.create()
        assert window is not None, component.errorString()
        check(bool(window.flags() & Qt.WindowDoesNotAcceptFocus) == (name == "BackdropWindow"),
              f"{name}: only the dim layer refuses focus")
        for index, area in enumerate(areas):
            window.setProperty("area", area.toRectF())
            if index == 0:
                window.show()
            QTest.qWait(80)
            check(window.geometry() == area, f"{name}: expected {area}, got {window.geometry()}")
            if index and areas[index - 1].size() != area.size():
                previous = areas[index - 1]
                stale_configure(window, previous.height(), previous.width())
                check(window.geometry() == area and window.property("mainItem").size() == area.size(),
                      f"{name}: after stale configure expected {area}, got {window.geometry()}")
        if name == "BackdropWindow":
            clicks = QSignalSpy(window.clicked)
            QTest.mouseClick(window, Qt.LeftButton, Qt.NoModifier,
                             QPoint(window.width() - 1, window.height() - 1))
            check(clicks.count() == 1, "the resized dim layer accepts a press at its far corner")
        window.hide()
        window.deleteLater()


def run_review_checks(launcher_window):
    """WorkspaceReview.qml: a read-only review, explicit choices, consent, retry and recheck."""
    from PySide6.QtCore import QPoint, QRectF, qInstallMessageHandler
    from PySide6.QtGui import QAccessible, QGuiApplication, QIcon

    shots = os.environ.get("PF_REVIEW_SHOTS", "")
    QIcon.setThemeName("breeze")
    messages = []
    previous_handler = qInstallMessageHandler(lambda mode, context, text: messages.append(text))
    review_engine = QQmlEngine()
    review_engine.rootContext().setContextObject(I18n(review_engine))
    warnings_seen = []
    review_engine.warnings.connect(lambda errs: warnings_seen.extend(e.toString() for e in errs))
    component = QQmlComponent(review_engine)
    component.setData(REVIEW_HARNESS, QUrl.fromLocalFile(str(stage / "contents/ui/ReviewHarness.qml")))
    hosts = []

    def make(tablet=False, area=(0, 0, 1440, 900)):
        # PySide has no converter for the QML window types: the new top-level window is the review.
        # Retain the PySide wrappers. Python can reuse a released wrapper's id for the new window.
        before = QGuiApplication.topLevelWindows()
        host = component.create()
        if host is None:
            raise AssertionError("review harness did not load: " + "; ".join(e.toString() for e in component.errors()))
        host.setProperty("tablet", tablet)
        host.setProperty("area", QRectF(*area))
        new = [w for w in QGuiApplication.topLevelWindows() if w not in before and w.title() == "Review and Retry"]
        assert len(new) == 1, f"one review window per harness ({len(new)})"
        hosts.append((host, new[0]))
        return host, new[0]

    def st(host):
        return json.loads(call(host, "state"))

    def commands(host):
        return json.loads(call(host, "commands"))

    def finish(host, i, code, out):
        call(host, "finish", i, code, out)
        QTest.qWait(80)

    def click(host, window, name):
        x, y = json.loads(call(host, "centerOf", name))
        assert x >= 0, f"no {name} in the review window"
        QTest.mouseClick(window, Qt.LeftButton, Qt.NoModifier, QPoint(x, y))
        QTest.qWait(80)

    def shot(window, name):
        if shots:
            image = window.grabWindow()
            check(not image.isNull() and image.save(os.path.join(shots, name)), f"review screenshot {name}")

    def private_free(s):
        blob = json.dumps(s["texts"]) + json.dumps(s["controls"])
        return not any(secret in blob for secret in (REVIEW_TOKEN, H1, H2, H3, H4))

    def now_ms():
        return int(time.time() * 1000)

    def tab_until(host, window, name, limit=40, backwards=False):
        """Tab (or Shift+Tab) until `name` has the focus; every stop on the way, in order."""
        seen = []
        for _ in range(limit):
            if backwards:
                QTest.keyClick(window, Qt.Key_Backtab, Qt.ShiftModifier)
            else:
                QTest.keyClick(window, Qt.Key_Tab)
            QTest.qWait(30)
            seen.append(st(host)["focus"])
            if seen[-1] == name:
                break
        return seen

    def before_in(seen, first, then):
        return first in seen and then in seen and seen.index(first) < seen.index(then)

    def rows_apart(host, what):
        r = json.loads(call(host, "stacking"))
        check(r["rows"] > 0 and not r["overlaps"] and not r["outside"] and not r["empty"],
              "review: %s: each row below the one before, each heading around its status and answer (%s)" % (what, r))

    def clear_of_bar(host, what):
        g = json.loads(call(host, "gutter"))
        check(g["bar"] and g["right"] <= g["barX"] - 1,
              "review: %s: the list scrolls and its scroll bar covers nothing (%s)" % (what, g))
        rows_apart(host, what)

    def sized(host, what, extra=lambda g: True):
        window = next(w for h, w in hosts if h is host)
        ok, message, g = review_size(call(host, "geometry"), what, window)
        check(ok and extra(g), message)
        return g

    # The window's size follows its content from a fresh window's first open: loading, the review,
    # the confirmation row coming and going. Each time also after the Dialog wrote the window's
    # previous height into the main item, as it does on Wayland; the window must not keep it.
    z_host, z_review = make()
    call(z_host, "start", "coding", "Coding Studio")
    QTest.qWait(150)
    loading = sized(z_host, "first open, loading", lambda g: g["phase"] == "loading")
    # Two slots (Kate elsewhere, Dolphin not open): the window fits the screen, so it can grow.
    finish(z_host, 0, 0, review_reply(now_ms() + 120000, keep=(1, 2)))
    ready = sized(z_host, "first open, the review arrived",
                  lambda g: g["window"] > loading["window"] and g["need"] < g["screen"] - g["margins"])
    stale_main_item_size(z_host, z_review, loading["window"])
    sized(z_host, "first open, after the loading height was written back")
    call(z_host, "toggle", 0, 0)
    QTest.qWait(80)
    grown = sized(z_host, "a move chosen: the confirmation row shows",
                  lambda g: g["consentShown"] and g["window"] > ready["window"])
    stale_main_item_size(z_host, z_review, ready["window"])
    sized(z_host, "after the height before the confirmation was written back", lambda g: g["consentShown"])
    call(z_host, "toggle", 0, 0)
    QTest.qWait(80)
    sized(z_host, "the move unchosen: the confirmation row goes", lambda g: abs(g["window"] - ready["window"]) <= 1)
    stale_main_item_size(z_host, z_review, grown["window"])
    sized(z_host, "after the taller height was written back", lambda g: abs(g["window"] - ready["window"]) <= 1)
    shot(z_review, "review-first-open.png")
    z_review.hide()

    # A short screen: the window stops at the screen's height and the list scrolls, also after a
    # stale height.
    h_host, h_review = make(area=(0, 0, 1440, 420))
    call(h_host, "start", "coding", "Coding Studio")
    QTest.qWait(150)
    h_loading = json.loads(call(h_host, "geometry"))
    finish(h_host, 0, 0, review_reply(now_ms() + 120000))
    sized(h_host, "a short screen: capped, the list scrolls", lambda g: g["need"] > g["cap"] and g["scrolls"])
    stale_main_item_size(h_host, h_review, h_loading["window"])
    sized(h_host, "a short screen, after the loading height was written back", lambda g: g["scrolls"])
    clear_of_bar(h_host, "a short screen")
    shot(h_review, "review-short-screen.png")
    h_review.hide()

    # A configure sent before the window grew, applied after the review arrived (fix round 2): the
    # real window takes the loading height again. It must come back to what its content asks for,
    # for a small set and for a list capped by the area, with its footer and first choice inside
    # it, in its place, without any other command and without taking the focus.
    from PySide6.QtGui import QWindow
    other = QWindow()
    other.resize(200, 120)
    other.show()
    for label, area, keep in (("a small set", (0, 0, 1440, 900), (1, 2)),
                              ("a list capped by a 46 px bottom panel", (0, 0, 1440, 754), None)):
        c_host, c_review = make(area=area)
        call(c_host, "start", "coding", "Coding Studio")
        QTest.qWait(150)
        c_loading = json.loads(call(c_host, "geometry"))
        finish(c_host, 0, 0, review_reply(now_ms() + 120000, keep=keep))
        c_ready = sized(c_host, f"{label}: the review arrived",
                        lambda g: g["window"] > c_loading["window"] + 1 and (keep is not None or g["need"] > g["cap"]))
        asked = commands(c_host)
        other.requestActivate()
        QTest.qWaitForWindowActive(other)
        stale_configure(c_review, c_loading["window"])
        c_after = sized(c_host, f"{label}: after a stale configure gave the real window its loading height back",
                        lambda g: abs(g["window"] - c_ready["window"]) <= 1 and c_review.height() == g["window"]
                        and (keep is not None or g["scrolls"]))
        s = st(c_host)
        check(abs(s["x"] - round(area[0] + (area[2] - s["width"]) / 2)) <= 1
              and abs(s["y"] - round(area[1] + (area[3] - s["height"]) / 2)) <= 1
              and len(asked) == 1 and asked[0].endswith("'coding' '--json'") and commands(c_host) == asked
              and QGuiApplication.focusWindow() is other,
              f"review: {label}: back in its place, the review its only command, the focus left where it was "
              f"({s['x']},{s['y']} {s['width']}x{s['height']}, {len(commands(c_host))} command(s), focus on the other window: "
              f"{QGuiApplication.focusWindow() is other})")
        stale_configure(c_review, c_loading["window"], width=c_review.width() - 120)
        sized(c_host, f"{label}: after a stale configure with another width too",
              lambda g: abs(g["window"] - c_after["window"]) <= 1 and abs(g["windowWidth"] - c_after["windowWidth"]) <= 1)
        c_review.hide()
    other.hide()

    # Full screen (the window menu) is the compositor's to size: the window is not held to its limits.
    f_host, f_review = make()
    call(f_host, "start", "coding", "Coding Studio")
    finish(f_host, 0, 0, review_reply(now_ms() + 120000, keep=(1, 2)))
    f_ready = sized(f_host, "before full screen")
    f_review.showFullScreen()
    QTest.qWait(150)
    screen = f_review.screen().geometry()
    check(f_review.height() == screen.height() and f_review.width() == screen.width(),
          "review: full screen is left alone (%sx%s on %sx%s)" % (f_review.width(), f_review.height(),
                                                                   screen.width(), screen.height()))
    f_review.showNormal()
    QTest.qWait(150)
    sized(f_host, "full screen left again", lambda g: abs(g["window"] - f_ready["window"]) <= 1)
    f_review.hide()

    # The last retry's answers belong to the apps and places they were asked for. The recheck after
    # a retry keeps an answer only beside the same app with the same saved place (the set can be
    # saved again in between); Review Again starts afresh; an answer naming other apps is not shown.
    def answers(host):
        s = st(host)
        c = s["controls"]
        shown = {i: c[f"reviewSlotResult-{i}"]["text"] for i in range(8) if f"reviewSlotResult-{i}" in c}
        return s, shown, c["reviewNotice"]["text"] if "reviewNotice" in c else ""

    # A valid set ID can also be the name of an inherited JavaScript property.
    id_host, id_review = make()
    call(id_host, "start", "constructor", "Constructor")
    finish(id_host, 0, 0, review_reply(now_ms() + 120000, set_id="constructor"))
    s, shown, notice = answers(id_host)
    check(s["phase"] == "ready" and not shown and not notice,
          "review: opening constructor without a retry shows no warning (%r)" % notice)
    click(id_host, id_review, "reviewAgain")
    finish(id_host, 1, 0, review_reply(now_ms() + 120000, set_id="constructor"))
    s, shown, notice = answers(id_host)
    check(s["phase"] == "ready" and not shown and not notice,
          "review: rechecking constructor still shows no warning (%r)" % notice)
    id_review.hide()

    r_host, r_review = make()
    call(r_host, "start", "coding", "Coding Studio")
    r_review.requestActivate()
    QTest.qWaitForWindowActive(r_review)
    finish(r_host, 0, 0, review_reply(now_ms() + 120000))
    for slot, candidate in ((0, 0), (1, 1), (2, -1)):
        call(r_host, "toggle", slot, candidate)
    QTest.qWait(80)
    click(r_host, r_review, "reviewConsent")
    click(r_host, r_review, "reviewRetry")
    s = st(r_host)
    check(s["phase"] == "retrying", "review: a retry of two moves and a start is sent (%s, %s chosen, consent %s)"
          % (s["phase"], s["selected"], s["consent"]))
    finish(r_host, 1, 0, json.dumps({"available": True, "set": "coding", "results": [
        {"index": 0, "app": "org.kde.kate.desktop", "action": "move", "outcome": "moved", "reason": None},
        {"index": 1, "app": "org.kde.kate.desktop", "action": "move", "outcome": "requested", "reason": None},
        {"index": 2, "app": "org.kde.dolphin.desktop", "action": "launch", "outcome": "requested", "reason": None}]}))
    s, shown, notice = answers(r_host)
    check(s["phase"] == "loading" and len(shown) == 3 and "Each app shows the answer" in notice,
          "review: the retry's answers show while the recheck runs (%r, %r)" % (shown, notice))
    # Saved again before the recheck: KCharSelect in Kate's first place, Kate's second place now on
    # desktop 3, Dolphin unchanged.
    resaved = json.loads(review_reply(now_ms() + 120000, {0: "placed", 2: "waiting"}))
    resaved["slots"][0].update(app="org.kde.kcharselect.desktop", status="missing", candidates=[])
    resaved["slots"][1]["target"]["desktop"] = 3
    finish(r_host, 2, 0, json.dumps(resaved))
    s, shown, notice = answers(r_host)
    check(s["phase"] == "ready" and shown == {2: "Last retry: start requested"},
          "review: after the set changed, only the unchanged app keeps its answer (%r)" % shown)
    check("changed" in notice and "Each app shows the answer" not in notice,
          "review: the notice says the set changed since (%r)" % notice)
    shot(r_review, "review-set-changed.png")
    click(r_host, r_review, "reviewAgain")
    s, shown, notice = answers(r_host)
    check(s["phase"] == "loading" and not shown and notice == "",
          "review: Review Again drops the last retry's answers and its notice (%r, %r)" % (shown, notice))
    finish(r_host, 3, 0, json.dumps(resaved))
    s, shown, notice = answers(r_host)
    check(s["phase"] == "ready" and not shown and notice == "", "review: and the new review shows none (%r, %r)" % (shown, notice))
    # Saved again between the review and Retry: the helper declines both choices ("set-changed")
    # and names the apps now in those places. Not taken for KCharSelect and Kate, not "no answer",
    # and not "nothing changed": what was done is not confirmed.
    call(r_host, "toggle", 1, 0)
    call(r_host, "toggle", 0, -1)
    QTest.qWait(80)
    click(r_host, r_review, "reviewConsent")
    click(r_host, r_review, "reviewRetry")
    finish(r_host, 4, 1, json.dumps({"available": True, "set": "coding", "results": [
        {"index": 1, "app": "org.kde.kcalc.desktop", "action": "move", "outcome": "declined", "reason": "set-changed"},
        {"index": 0, "app": "org.kde.gwenview.desktop", "action": "launch", "outcome": "declined", "reason": "set-changed"}]}))
    s, shown, notice = answers(r_host)
    check(not shown and "not confirmed" in notice and "No answer" not in notice and "nothing changed" not in notice.lower(),
          "review: an answer naming other apps is not shown, and nothing is claimed (%r, %r)" % (shown, notice))
    finish(r_host, 5, 0, json.dumps(resaved))
    s, shown, notice = answers(r_host)
    check(s["phase"] == "ready" and not shown and "not confirmed" in notice,
          "review: the recheck keeps that notice (%r, %r)" % (shown, notice))
    r_review.hide()

    # The recheck after a retry fails (no answer from KWin, or unreadable): the answers stay beside
    # the apps they were asked for, nothing says that nothing changed, and nothing says that the
    # list shows where things are now.
    f_host, f_review = make()
    call(f_host, "start", "coding", "Coding Studio")
    finish(f_host, 0, 0, review_reply(now_ms() + 120000))
    call(f_host, "toggle", 2, -1)
    QTest.qWait(80)
    click(f_host, f_review, "reviewRetry")
    finish(f_host, 1, 0, json.dumps({"available": True, "set": "coding", "results": [
        {"index": 2, "app": "org.kde.dolphin.desktop", "action": "launch", "outcome": "requested", "reason": None}]}))
    finish(f_host, 2, 1, json.dumps({"available": False, "reason": "timeout"}))
    s, shown, notice = answers(f_host)
    c = s["controls"]
    status = c["reviewStatus"]["text"]
    check(s["phase"] == "error" and shown == {2: "Last retry: start requested"},
          "review: the recheck timed out: the retry's answer stays beside its app (%s, %r)" % (s["phase"], shown))
    check("Nothing changed" not in status and "Your choices were sent" in notice and "where things are now" not in notice
          and "where things are now" not in status,
          "review: and nothing claims that nothing changed or that the list is current (%r, %r)" % (status, notice))
    check(c.get("reviewSlotStatus-2", {}).get("text") == "Not checked"
          and not any(n.startswith(("reviewChoice", "reviewLaunch", "reviewReason")) for n in c),
          "review: no app shows a status or a choice from before the retry (%r)" % sorted(c))
    shot(f_review, "review-recheck-failed.png")
    click(f_host, f_review, "reviewAgain")
    finish(f_host, 3, 0, review_reply(now_ms() + 120000))
    s, shown, notice = answers(f_host)
    check(s["phase"] == "ready" and not shown and notice == "", "review: Review Again after it starts afresh")
    # No answer to the retry, then an unreadable recheck: moves may still have been made.
    call(f_host, "toggle", 2, -1)
    QTest.qWait(80)
    click(f_host, f_review, "reviewRetry")
    finish(f_host, 4, 1, json.dumps({"available": False, "reason": "timeout"}))
    finish(f_host, 5, 0, "Traceback (most recent call last)")
    s, shown, notice = answers(f_host)
    status = s["controls"]["reviewStatus"]["text"]
    check(s["phase"] == "error" and "Nothing changed" not in status and "may have been made" in notice,
          "review: a lost retry and an unreadable recheck keep the warning (%r, %r)" % (status, notice))
    f_review.hide()

    # Whole-branch review I1: no answer to a retry, the recheck fails, then Review Again fails too.
    # No answer never says that nothing changed, and the warning stays until a review succeeds,
    # also when the window is opened again.
    u_host, u_review = make()
    call(u_host, "start", "coding", "Coding Studio")
    finish(u_host, 0, 0, review_reply(now_ms() + 120000))
    call(u_host, "toggle", 2, -1)
    QTest.qWait(80)
    click(u_host, u_review, "reviewRetry")
    finish(u_host, 1, 1, json.dumps({"available": False, "reason": "timeout"}))
    finish(u_host, 2, 1, json.dumps({"available": False, "reason": "kwin"}))
    click(u_host, u_review, "reviewAgain")
    s, shown, notice = answers(u_host)
    check(s["phase"] == "loading" and "may have been made" in notice,
          "review: Review Again after a lost retry and a failed recheck keeps the warning (%r)" % notice)
    finish(u_host, 3, 1, json.dumps({"available": False, "reason": "kwin"}))
    s, shown, notice = answers(u_host)
    status = s["controls"]["reviewStatus"]["text"]
    check(s["phase"] == "error" and "Nothing changed" not in status and "may have been made" in notice,
          "review: and when it fails too, nothing claims that nothing changed (%r, %r)" % (status, notice))
    click(u_host, u_review, "reviewClose")
    call(u_host, "start", "coding", "Coding Studio")
    s, shown, notice = answers(u_host)
    check(s["visible"] and "may have been made" in notice,
          "review: opened again with no review since, it still says moves may have been made (%r)" % notice)
    finish(u_host, 4, 0, review_reply(now_ms() + 120000))
    s, shown, notice = answers(u_host)
    check(s["phase"] == "ready" and "may have been made" in notice,
          "review: the review that succeeds shows the warning beside where things are now (%r)" % notice)
    click(u_host, u_review, "reviewClose")
    call(u_host, "start", "coding", "Coding Studio")
    s, shown, notice = answers(u_host)
    check(notice == "", "review: once a review succeeded, opening again shows no warning (%r)" % notice)
    finish(u_host, 5, 0, review_reply(now_ms() + 120000))
    # An answer about other apps, a failed recheck and a failed Review Again: still not confirmed.
    call(u_host, "toggle", 2, -1)
    QTest.qWait(80)
    click(u_host, u_review, "reviewRetry")
    finish(u_host, 6, 0, json.dumps({"available": True, "set": "coding", "results": [
        {"index": 2, "app": "org.kde.konsole.desktop", "action": "launch", "outcome": "requested", "reason": None}]}))
    finish(u_host, 7, 1, json.dumps({"available": False, "reason": "kwin"}))
    click(u_host, u_review, "reviewAgain")
    finish(u_host, 8, 1, "")
    s, shown, notice = answers(u_host)
    status = s["controls"]["reviewStatus"]["text"]
    check(s["phase"] == "error" and "Nothing changed" not in status and "not confirmed" in notice,
          "review: an unconfirmed answer keeps its warning through failed reviews (%r, %r)" % (status, notice))
    u_review.hide()

    # M1: why a review could not be made, in words a user can act on, and never "Nothing changed".
    m_host, m_review = make()
    call(m_host, "start", "coding", "Coding Studio")
    for i, (code, out, words) in enumerate((
            (1, json.dumps({"available": False, "reason": "timeout"}), "log out and back in"),
            (1, json.dumps({"available": False, "reason": "kwin"}), "KWin could not be reached"),
            (1, json.dumps({"available": False, "reason": "transport"}), "log out and back in"),
            (1, json.dumps({"available": False, "reason": "reply"}), "log out and back in"),
            (1, "", "may have been removed"),
            (127, "", "not installed"),
            (2, "", "Update Plasma Fusion"),
            (1, "Traceback (most recent call last)", "answer could not be read"))):
        if i:
            click(m_host, m_review, "reviewAgain")
        finish(m_host, i, code, out)
        s = st(m_host)
        status = s["controls"]["reviewStatus"]["text"]
        check(s["phase"] == "error" and words.lower() in status.lower() and "Nothing changed" not in status
              and "Choose it again" not in status
              and s["controls"]["reviewAgain"]["enabled"] and not s["canRetry"],
              f"review: exit {code} ({out[:28]!r}) says why: {status!r}")
    call(m_host, "start", "coding", "Coding Studio")
    QTest.qWait(80)
    s = st(m_host)
    check(s["phase"] == "loading" and s["calls"] == 9,
          "review: chosen again in the launcher after a failed review, the set is reviewed again (%s, %s)"
          % (s["phase"], s["calls"]))
    finish(m_host, 8, 0, review_reply(now_ms() + 120000))
    check(st(m_host)["phase"] == "ready", "review: and that review is shown")
    m_review.hide()

    # Windows on one side of a desktop can differ only in vertical position or size.
    geom_host, geom_review = make()
    call(geom_host, "start", "coding", "Coding Studio")
    geometry = json.loads(review_reply(now_ms() + 120000, keep=[1]))
    upper, lower = geometry["slots"][0]["candidates"]
    upper.update(width=30, height=30)
    lower.update(x=0, y=50, width=30, height=30)
    finish(geom_host, 0, 0, json.dumps(geometry))
    state = st(geom_host)
    for index, top in enumerate((0, 50)):
        row = state["controls"][f"reviewChoice-0-{index}"]
        detail = row["accDescription"]
        check(f"0% from left, {top}% from top, 30% × 30%" in detail
              and detail in state["texts"] and detail in row["accName"],
              f"review: visible and spoken window geometry distinguishes choice {index} ({detail!r})")
    geom_review.hide()

    pair_host, pair_review = make()
    call(pair_host, "start", "coding", "Coding Studio")
    pair = json.loads(review_reply(now_ms() + 120000, keep=[0, 1]))
    pair["slots"][1]["target"] = pair["slots"][0]["target"]
    finish(pair_host, 0, 0, json.dumps(pair))
    state = st(pair_host)
    for index in range(2):
        label = f"Slot {index + 1}. Saved place: DP-1, desktop 1"
        check(label in state["texts"] and label in state["controls"][f"reviewSlotHeading-{index}"]["accName"],
              f"review: repeated app destinations have visible and accessible slot numbers ({label})")
    pair_review.hide()

    # I3: "held" is KWin keeping the window in place (it will not move or resize it, or let it
    # leave its display), not a window that is busy.
    k_host, k_review = make()
    call(k_host, "start", "coding", "Coding Studio")
    held = json.loads(review_reply(now_ms() + 120000))
    held["slots"][0]["candidates"][1]["state"] = "held"
    finish(k_host, 0, 0, json.dumps(held))
    c = st(k_host)["controls"]
    why = c.get("reviewReason-0-1", {"text": ""})["text"]
    check("KWin keeps" in why and "window rules" in why and "busy" not in why.lower()
          and c["reviewChoice-0-1"]["accDescription"] == why and not c["reviewChoice-0-1"]["enabled"],
          "review: a held window: KWin keeps it in place, move it yourself or check its window rules (%r)" % why)
    call(k_host, "toggle", 0, 0)
    QTest.qWait(80)
    click(k_host, k_review, "reviewConsent")
    click(k_host, k_review, "reviewRetry")
    finish(k_host, 1, 1, json.dumps({"available": True, "set": "coding", "results": [
        {"index": 0, "app": "org.kde.kate.desktop", "action": "move", "outcome": "declined", "reason": "held"}]}))
    s, shown, notice = answers(k_host)
    check(shown.get(0) == "Last retry: not done, KWin keeps it in place",
          "review: a retry KWin declined as held says so (%r)" % shown)
    k_review.hide()

    # I2: every app's heading is a stop in the Tab order, before its choices, named for the app,
    # its saved place, its status and the last retry's answer, and scrolled into view; also an
    # app with nothing to choose, and after the review expired. The keyboard still starts on the
    # first choice.
    g_host, g_review = make(area=(0, 0, 1440, 420))
    call(g_host, "start", "coding", "Coding Studio")
    g_review.requestActivate()
    QTest.qWaitForWindowActive(g_review)
    finish(g_host, 0, 0, review_reply(now_ms() + 120000))
    QTest.qWait(80)
    check(st(g_host)["focus"] == "reviewChoice-0-0", "review: the keyboard starts on the first choice")
    seen = tab_until(g_host, g_review, "reviewSlotHeading-0", backwards=True)
    name = st(g_host)["controls"].get("reviewSlotHeading-0", {}).get("accName", "")
    check(seen == ["reviewSlotHeading-0"] and "Kate" in name and "Saved place: DP-1, desktop 1" in name
          and "Open, not in its saved place" in name,
          "review: Shift+Tab from the first choice reaches its app's heading (%r, %r)" % (seen, name))
    seen = tab_until(g_host, g_review, "reviewSlotHeading-5")
    s = st(g_host)
    name = s["controls"].get("reviewSlotHeading-5", {}).get("accName", "")
    check(s["focus"] == "reviewSlotHeading-5" and call(g_host, "inView", "reviewSlotHeading-5") is True
          and "Gwenview" in name and "In its saved place" in name
          and before_in(seen, "reviewSlotHeading-1", "reviewChoice-1-0")
          and before_in(seen, "reviewSlotHeading-2", "reviewLaunch-2"),
          "review: Tab reaches an app with nothing to choose, scrolled into view, each heading before "
          "its choices (%r, %r)" % (seen, name))
    clear_of_bar(g_host, "with the headings")
    shot(g_review, "review-heading-focus.png")
    call(g_host, "toggle", 2, -1)
    QTest.qWait(80)
    click(g_host, g_review, "reviewRetry")
    finish(g_host, 1, 0, json.dumps({"available": True, "set": "coding", "results": [
        {"index": 2, "app": "org.kde.dolphin.desktop", "action": "launch", "outcome": "requested", "reason": None}]}))
    finish(g_host, 2, 0, review_reply(now_ms() + 120000, {2: "waiting"}))
    name = st(g_host)["controls"].get("reviewSlotHeading-2", {}).get("accName", "")
    check("Dolphin" in name and "Starting, no window yet" in name and "Last retry: start requested" in name,
          "review: a heading names the last retry's answer (%r)" % name)
    click(g_host, g_review, "reviewAgain")
    finish(g_host, 3, 0, review_reply(now_ms() + 4200))
    wait_for(lambda: st(g_host)["phase"] == "expired", "the review did not expire", seconds=5)
    seen = tab_until(g_host, g_review, "reviewSlotHeading-0")
    check(seen[-1:] == ["reviewSlotHeading-0"] and call(g_host, "inView", "reviewSlotHeading-0") is True,
          "review: after the review expired, the keyboard still reaches the apps (%r)" % seen)
    g_review.hide()

    # Another set chosen while a retry runs (today's behaviour): a new review for that set, and a
    # warning about the other one.
    o_host, o_review = make()
    call(o_host, "start", "coding", "Coding Studio")
    finish(o_host, 0, 0, review_reply(now_ms() + 120000))
    click(o_host, o_review, "reviewLaunch-2")
    click(o_host, o_review, "reviewRetry")
    call(o_host, "start", "writing", "Writing")
    QTest.qWait(80)
    s, shown, notice = answers(o_host)
    cmds = commands(o_host)
    check(s["phase"] == "loading" and "Coding Studio" in notice and len(cmds) == 3 and cmds[2].endswith("'writing' '--json'"),
          "review: another set chosen during a retry: its own review and a warning that names the other (%r)" % notice)
    o_review.hide()

    # The warning about another set's retry names that set and stays only until the shown set's
    # own review arrives: that list is current, and KWin checks again at Retry.
    w_host, w_review = make()
    call(w_host, "start", "coding", "Coding Studio")
    finish(w_host, 0, 0, review_reply(now_ms() + 120000))
    click(w_host, w_review, "reviewLaunch-2")
    click(w_host, w_review, "reviewRetry")
    call(w_host, "start", "writing", "Writing")
    QTest.qWait(80)
    s, shown, notice = answers(w_host)
    check(s["phase"] == "loading" and "Coding Studio" in notice and "may have been made" in notice,
          "review: the warning about another set's retry names that set (%r)" % notice)
    finish(w_host, 2, 1, json.dumps({"available": False, "reason": "kwin"}))
    s, shown, notice = answers(w_host)
    check(s["phase"] == "error" and "Coding Studio" in notice,
          "review: it stays while this set's own review has not arrived (%r)" % notice)
    click(w_host, w_review, "reviewAgain")
    finish(w_host, 3, 0, review_reply(now_ms() + 120000, set_id="writing"))
    s, shown, notice = answers(w_host)
    check(s["phase"] == "ready" and notice == "",
          "review: once this set's review arrived, its list is current: the warning goes (%r)" % notice)
    click(w_host, w_review, "reviewClose")
    call(w_host, "start", "writing", "Writing")
    s, shown, notice = answers(w_host)
    check(s["phase"] == "loading" and notice == "", "review: and does not come back for this set (%r)" % notice)
    finish(w_host, 4, 0, review_reply(now_ms() + 120000, set_id="writing"))
    click(w_host, w_review, "reviewClose")
    call(w_host, "start", "reading", "Reading")
    s, shown, notice = answers(w_host)
    check(s["phase"] == "loading" and "Coding Studio" in notice,
          "review: a set without a review since still gets the warning (%r)" % notice)
    finish(w_host, 5, 0, review_reply(now_ms() + 120000, set_id="reading"))
    s, shown, notice = answers(w_host)
    check(s["phase"] == "ready" and notice == "", "review: until its own review arrives (%r)" % notice)
    click(w_host, w_review, "reviewClose")
    call(w_host, "start", "coding", "Coding Studio")
    s, shown, notice = answers(w_host)
    check("may have been made" in notice and "earlier retry" not in notice.lower(),
          "review: the set itself still says that its moves may have been made (%r)" % notice)
    w_review.hide()

    # A retry with moves goes on when the set is chosen again: its confirmation stays ticked while
    # the choices are sent (only a ready review's confirmation is taken back).
    c_host, c_review = make()
    call(c_host, "start", "coding", "Coding Studio")
    finish(c_host, 0, 0, review_reply(now_ms() + 120000))
    click(c_host, c_review, "reviewChoice-0-0")
    click(c_host, c_review, "reviewConsent")
    click(c_host, c_review, "reviewRetry")
    call(c_host, "start", "coding", "Coding Studio")
    QTest.qWait(80)
    s = st(c_host)
    check(s["phase"] == "retrying" and s["consent"] and s["controls"]["reviewConsent"]["checked"] and s["calls"] == 2,
          "review: chosen again while moves are sent, their confirmation stays ticked")
    c_review.hide()

    # A read can overtake a move after closing the window. Even a second retry's
    # answer cannot account for that move. Exercise both callback orders.
    moved = json.dumps({"available": True, "set": "coding", "results": [
        {"index": 0, "app": "org.kde.kate.desktop", "action": "move", "outcome": "moved", "reason": None}]})
    for move_first in (True, False):
        late_host, late_review = make()
        call(late_host, "start", "coding", "Coding Studio")
        finish(late_host, 0, 0, review_reply(now_ms() + 120000))
        click(late_host, late_review, "reviewChoice-0-0")
        click(late_host, late_review, "reviewConsent")
        click(late_host, late_review, "reviewRetry")
        click(late_host, late_review, "reviewClose")
        call(late_host, "start", "coding", "Coding Studio")
        finish(late_host, 2, 0, review_reply(now_ms() + 120000))
        click(late_host, late_review, "reviewAgain")
        check("may have been made" in answers(late_host)[2],
              "review: a review before the move finishes cannot retire its warning")
        finish(late_host, 3, 0, review_reply(now_ms() + 120000))
        click(late_host, late_review, "reviewLaunch-2")
        click(late_host, late_review, "reviewRetry")
        if move_first:
            finish(late_host, 1, 0, moved)
            finish(late_host, 4, 2, "")
            finish(late_host, 5, 1, json.dumps({"available": False, "reason": "kwin"}))
            s, shown, notice = answers(late_host)
            check(s["phase"] == "error" and not shown and "may have been made" in notice and "nothing changed" not in notice,
                  "review: a refused second retry and failed recheck keep the first warning (%r)" % notice)
        else:
            finish(late_host, 4, 0, json.dumps({"available": True, "set": "coding", "results": [
                {"index": 2, "app": "org.kde.dolphin.desktop", "action": "launch", "outcome": "requested", "reason": None}]}))
            finish(late_host, 5, 0, review_reply(now_ms() + 120000, {2: "waiting"}))
            s, shown, notice = answers(late_host)
            check(s["phase"] == "ready" and shown == {2: "Last retry: start requested"} and "may have been made" in notice
                  and "where things are now" not in notice and "Nothing changes" not in s["controls"]["reviewStatus"]["text"],
                  "review: the second answer and recheck still warn about the first move (%r, %r)" % (shown, notice))
            finish(late_host, 1, 0, moved)
            s, after, warning = answers(late_host)
            check(s["phase"] == "ready" and s["calls"] == 6 and after == shown and warning == notice,
                  "review: the old reply changes no answers and sends no command")
        click(late_host, late_review, "reviewAgain")
        check("may have been made" in answers(late_host)[2], "review: the warning stays until a fresh review succeeds")
        finish(late_host, 6, 0, review_reply(now_ms() + 120000))
        check(answers(late_host)[2] == "", "review: a review after both answers retires the warning immediately")
        click(late_host, late_review, "reviewClose")
        call(late_host, "start", "coding", "Coding Studio")
        check(answers(late_host)[2] == "", "review: the settled warning does not return on reopening")
        late_review.hide()

    # Review Again pressed from the keyboard keeps its focus ring once the review is back, failed
    # or not (the button is disabled while it runs).
    k_host, k_review = make()
    call(k_host, "start", "coding", "Coding Studio")
    k_review.requestActivate()
    QTest.qWaitForWindowActive(k_review)
    finish(k_host, 0, 0, review_reply(now_ms() + 120000))
    QTest.qWait(80)
    tab_until(k_host, k_review, "reviewAgain")
    check(st(k_host)["controls"]["reviewAgain"]["visualFocus"], "review: Tab shows the ring on Review Again")
    QTest.keyClick(k_review, Qt.Key_Space)
    QTest.qWait(50)
    check(st(k_host)["phase"] == "loading", "review: Space presses Review Again")
    finish(k_host, 1, 1, json.dumps({"available": False, "reason": "kwin"}))
    QTest.qWait(50)
    s = st(k_host)
    check(s["phase"] == "error" and s["focus"] == "reviewAgain" and s["controls"]["reviewAgain"]["visualFocus"],
          "review: a failed Review Again from the keyboard keeps the focus and its ring (%r, %r)"
          % (s["focus"], s["controls"]["reviewAgain"]["visualFocus"]))
    QTest.keyClick(k_review, Qt.Key_Space)
    finish(k_host, 2, 0, review_reply(now_ms() + 120000))
    QTest.qWait(50)
    s = st(k_host)
    check(s["phase"] == "ready" and s["focus"] == "reviewAgain" and s["controls"]["reviewAgain"]["visualFocus"],
          "review: so does one that succeeds (%r, %r)" % (s["focus"], s["controls"]["reviewAgain"]["visualFocus"]))
    k_review.hide()

    # Closed while the retry runs (Escape), then opened again: its answer is not known, so moves
    # may have been made; the old answer arriving late changes nothing, and nothing is sent again.
    e_host, e_review = make()
    call(e_host, "start", "coding", "Coding Studio")
    e_review.requestActivate()
    QTest.qWaitForWindowActive(e_review)
    finish(e_host, 0, 0, review_reply(now_ms() + 120000))
    call(e_host, "toggle", 2, -1)
    QTest.qWait(80)
    click(e_host, e_review, "reviewRetry")
    check(st(e_host)["phase"] == "retrying", "review: a retry runs")
    QTest.keyClick(e_review, Qt.Key_Escape)
    QTest.qWait(80)
    check(not e_review.isVisible(), "review: Escape closes the window during the retry")
    call(e_host, "start", "coding", "Coding Studio")
    s, shown, notice = answers(e_host)
    check(s["visible"] and "may have been made" in notice and not shown,
          "review: opened again, it says the retry's moves may have been made (%r)" % notice)
    finish(e_host, 1, 0, json.dumps({"available": True, "set": "coding", "results": [
        {"index": 2, "app": "org.kde.dolphin.desktop", "action": "launch", "outcome": "requested", "reason": None}]}))
    finish(e_host, 2, 0, review_reply(now_ms() + 120000))
    s, shown, notice = answers(e_host)
    cmds = commands(e_host)
    check(s["phase"] == "ready" and not shown and "may have been made" in notice and len(cmds) == 3
          and " review " in cmds[2] and "--token" not in cmds[2],
          "review: the late answer is dropped and nothing is sent again (%r, %r, %d commands)" % (shown, notice, len(cmds)))
    # Closed during a retry, then another set opened: the warning names the other set, and goes
    # once this set's own review arrived.
    call(e_host, "toggle", 2, -1)
    QTest.qWait(80)
    click(e_host, e_review, "reviewRetry")
    click(e_host, e_review, "reviewClose")
    call(e_host, "start", "writing", "Writing")
    s, shown, notice = answers(e_host)
    check(s["phase"] == "loading" and "Coding Studio" in notice,
          "review: another set opened after it: a warning that names the other set (%r)" % notice)
    finish(e_host, 3, 0, json.dumps({"available": True, "set": "coding", "results": [
        {"index": 2, "app": "org.kde.dolphin.desktop", "action": "launch", "outcome": "requested", "reason": None}]}))
    other = json.loads(review_reply(now_ms() + 120000))
    other["set"] = "writing"
    finish(e_host, 4, 0, json.dumps(other))
    s, shown, notice = answers(e_host)
    cmds = commands(e_host)
    check(s["phase"] == "ready" and not shown and notice == "" and "'writing' '--json'" in cmds[4] and len(cmds) == 5,
          "review: its review arrived: no answer and no warning shown (%r, %r)" % (shown, notice))
    e_review.hide()

    host, review = make()
    call(host, "start", "coding", "Coding Studio")
    QTest.qWait(80)
    s = st(host)
    check(s["visible"] and s["phase"] == "loading" and s["calls"] == 1,
          "review: the window opens at once and asks the helper for one read-only review (%s)" % s["phase"])
    first = commands(host)[0]
    check("exec \"$h\" review \"$@\"" in first and first.endswith("'coding' '--json'"),
          "review: the only command is `review coding --json`")
    check(s["selected"] == 0 and not s["canRetry"], "review: nothing chosen and no retry while it loads")
    review.requestActivate()
    QTest.qWaitForWindowActive(review)

    finish(host, 0, 0, review_reply(now_ms() + 120000))
    s = st(host)
    selected_count = s["selected"]
    assert selected_count == 0
    check(s["phase"] == "ready" and selected_count == 0 and s["calls"] == 1,
          "review: read-only open: the review arrives, nothing is chosen, nothing is sent")
    c = s["controls"]
    check(all(not ctl["checked"] for name, ctl in c.items() if name.startswith(("reviewChoice", "reviewLaunch"))),
          "review: every choice starts unchosen")
    check(c["reviewChoice-0-0"]["enabled"] and c["reviewLaunch-2"]["enabled"],
          "review: a movable window elsewhere and a missing app are offered")
    def says_why(c, name, words):
        reason = name.replace("Choice", "Reason").replace("Launch", "Reason") + ("" if "Choice" in name else "--1")
        check(not c[name]["enabled"] and words in c[name]["accDescription"]
              and c.get(reason, {"text": ""})["text"] == c[name]["accDescription"] and c[reason]["shown"],
              f"review: {name} is unavailable and says why, on screen and to a screen reader ({c[name]['accDescription']!r})")

    for name, words in (("reviewChoice-0-1", "Leave full screen"), ("reviewChoice-0-2", "Untile it"),
                        ("reviewChoice-6-0", "tiles windows"), ("reviewLaunch-3", "Connect it"),
                        ("reviewLaunch-4", "Already starting")):
        says_why(c, name, words)
    statuses = [c[f"reviewSlotStatus-{i}"]["text"] for i in range(7)]
    check(statuses == ["Open, not in its saved place", "Open, not in its saved place", "Not open",
                       "Saved display not connected", "Starting, no window yet", "In its saved place",
                       "Open, not in its saved place"],
          "review: each slot's status is spelled out (%r)" % statuses)
    check(not c["reviewRetry"]["enabled"] and c["reviewAgain"]["enabled"] and c["reviewClose"]["enabled"],
          "review: Retry waits for a choice; Review Again and Close are there")
    check("Kate" in s["texts"] and "Dolphin" in s["texts"], "review: apps by name")
    check(private_free(s), "review: no token or window handle on screen or for a screen reader")
    check(c["reviewChoice-0-0"]["role"] == QAccessible.Role.CheckBox.value
          and "Kate" in c["reviewChoice-0-0"]["accName"] and c["reviewRetry"]["role"] == QAccessible.Role.Button.value,
          "review: choices are check boxes named for their app, actions are buttons")
    check(s["focus"] == "reviewChoice-0-0", "review: the keyboard starts on the first choice (%r)" % s["focus"])
    rows_apart(host, "the review")
    shot(review, "review-desktop-light-ready.png")
    check(review_contrast(json.loads(call(host, "palette")), dark=False), "review: light text and the primary button pass WCAG AA")
    check(review_backing(review, json.loads(call(host, "palette")), "light"),
          "review: light, its colours as drawn over any desktop pass WCAG AA (text) and 3:1 (boxes, focus)")

    # Keyboard: Space chooses, Tab skips what cannot be chosen; moves need the confirmation.
    QTest.keyClick(review, Qt.Key_Space)
    QTest.qWait(80)
    s = st(host)
    check(s["selection"] == [{"index": 0, "handle": H1}] and s["controls"]["reviewConsent"]["shown"]
          and not s["consent"] and not s["canRetry"],
          "review: Space chooses a move, which asks for the confirmation first")
    check("shared" in s["controls"]["reviewConsent"]["accDescription"]
          and "meeting" in s["controls"]["reviewConsent"]["accDescription"],
          "review: the confirmation explains the meeting-sharing risk")
    says_why(s["controls"], "reviewChoice-1-0", "another place")
    seen = tab_until(host, review, "reviewChoice-1-1")
    check(seen == ["reviewSlotHeading-1", "reviewChoice-1-1"],
          "review: Tab goes to the next app, then skips the unavailable choices (%r)" % seen)
    QTest.keyClick(review, Qt.Key_Space)
    seen = tab_until(host, review, "reviewLaunch-2")
    check(seen == ["reviewSlotHeading-2", "reviewLaunch-2"], "review: Tab reaches the missing app's start (%r)" % seen)
    QTest.keyClick(review, Qt.Key_Space)
    seen = tab_until(host, review, "reviewConsent")
    s = st(host)
    check(seen == ["reviewSlotHeading-3", "reviewSlotHeading-4", "reviewSlotHeading-5", "reviewSlotHeading-6",
                   "reviewConsent"] and s["selected"] == 3,
          "review: then past the apps with nothing to choose to the confirmation (%r)" % seen)
    QTest.keyClick(review, Qt.Key_Space)
    QTest.qWait(80)
    s = st(host)
    check(s["consent"] and s["canRetry"] and s["calls"] == 1, "review: confirmed, Retry can send; nothing is sent yet")
    shot(review, "review-desktop-light-chosen.png")
    # Another selection is another confirmation.
    click(host, review, "reviewLaunch-2")
    s = st(host)
    check(s["selected"] == 2 and not s["consent"] and not s["canRetry"],
          "review: changing the selection takes the confirmation back")
    click(host, review, "reviewLaunch-2")
    click(host, review, "reviewConsent")
    check(st(host)["canRetry"], "review: confirmed again for this selection")

    click(host, review, "reviewRetry")
    s = st(host)
    cmds = commands(host)
    check(s["phase"] == "retrying" and len(cmds) == 2
          and cmds[1].endswith("'coding' '--token' '%s' '--move' '1=%s' '--move' '2=%s' '--confirm-moves' "
                               "'--launch' '3' '--json'" % (REVIEW_TOKEN, H1, H3)),
          "review: Retry sends exactly the choices, slots counted from 1")
    check(not any(ctl["enabled"] for name, ctl in s["controls"].items() if name.startswith(("reviewChoice", "reviewLaunch")))
          and not s["controls"]["reviewRetry"]["enabled"], "review: nothing can be chosen while the retry runs")
    partial = {"available": True, "set": "coding", "results": [
        {"index": 0, "app": "org.kde.kate.desktop", "action": "move", "outcome": "moved", "reason": None},
        {"index": 1, "app": "org.kde.kate.desktop", "action": "move", "outcome": "declined", "reason": "window-changed"},
        {"index": 2, "app": "org.kde.dolphin.desktop", "action": "launch", "outcome": "requested", "reason": None}]}
    finish(host, 1, 1, json.dumps(partial))
    s = st(host)
    cmds = commands(host)
    check(len(cmds) == 3 and cmds[2] == first and s["phase"] == "loading" and s["selected"] == 0 and not s["consent"],
          "review: a partial result on exit 1 is read, then a fresh review checks where things are")
    results = [s["controls"][f"reviewSlotResult-{i}"]["text"] for i in range(3)]
    check(results == ["Last retry: moved", "Last retry: not done, the window changed", "Last retry: start requested"],
          "review: what was asked and what came back, per slot (%r)" % results)
    check("Some choices were not done" in s["controls"]["reviewNotice"]["text"], "review: a partial result says so")
    # Delayed launch: the start was requested, but its window is not there yet.
    finish(host, 2, 0, review_reply(now_ms() + 120000, {0: "placed", 2: "waiting"}))
    s = st(host)
    c = s["controls"]
    check(s["phase"] == "ready" and c["reviewSlotStatus-0"]["text"] == "In its saved place"
          and c["reviewSlotResult-0"]["text"] == "Last retry: moved",
          "review: the observed status and the retry's answer stay separate")
    check(c["reviewSlotStatus-2"]["text"] == "Starting, no window yet" and not c["reviewLaunch-2"]["enabled"]
          and "Already starting" in c["reviewLaunch-2"]["accDescription"]
          and c["reviewSlotResult-2"]["text"] == "Last retry: start requested",
          "review: a delayed launch shows as starting, and is not offered again")

    # Review Again: a new review, nothing chosen. A review about to expire takes its choices back.
    click(host, review, "reviewAgain")
    s = st(host)
    check(s["calls"] == 4 and commands(host)[3] == first and s["selected"] == 0, "review: Review Again asks again")
    finish(host, 3, 0, review_reply(now_ms() + 4200))
    c = st(host)["controls"]
    check(not any(n.startswith("reviewSlotResult") or n == "reviewNotice" for n in c),
          "review: Review Again shows no answer of the earlier retry")
    click(host, review, "reviewLaunch-2")
    check(st(host)["selected"] == 1, "review: chosen before the review expires")
    wait_for(lambda: st(host)["phase"] == "expired", "the review did not expire", seconds=5)
    s = st(host)
    check(s["selected"] == 0 and not s["canRetry"] and s["controls"]["reviewAgain"]["enabled"]
          and "expired" in s["controls"]["reviewStatus"]["text"],
          "review: an expired review drops its choices and offers Review Again")
    click(host, review, "reviewLaunch-2")
    check(st(host)["selected"] == 0 and st(host)["calls"] == 4, "review: an expired review takes no choice")

    def ready_again(i):
        click(host, review, "reviewAgain")
        finish(host, i, 0, review_reply(now_ms() + 120000))
        click(host, review, "reviewLaunch-2")
        click(host, review, "reviewRetry")

    # No answer from KWin, an unreadable answer, and a refusal before KWin.
    for i, (code, out, words) in enumerate(((1, json.dumps({"available": False, "reason": "timeout"}), "may have been made"),
                                            (1, "Traceback (most recent call last)", "may have been made"),
                                            (2, "", "Nothing was sent"))):
        base = 4 + 3 * i
        ready_again(base)
        cmds = commands(host)
        check(len(cmds) == base + 2 and cmds[-1].endswith("'--launch' '3' '--json'") and "confirm-moves" not in cmds[-1],
              "review: a launch alone needs no confirmation")
        finish(host, base + 1, code, out)
        s = st(host)
        check(words in s["controls"]["reviewNotice"]["text"] and s["calls"] == base + 3 and commands(host)[-1] == first,
              f"review: retry exit {code} ({out[:20]!r}): {words!r}, then a fresh review")
        finish(host, base + 2, 0, review_reply(now_ms() + 120000))

    # The helper could not review: it says why, claims nothing, and offers Review Again.
    click(host, review, "reviewAgain")
    finish(host, 13, 1, json.dumps({"available": False, "reason": "kwin"}))
    s = st(host)
    status = s["controls"]["reviewStatus"]["text"]
    check(s["phase"] == "error" and "Nothing changed" not in status and "KWin" in status and not s["canRetry"]
          and s["controls"]["reviewAgain"]["enabled"], "review: an unavailable review says why and offers Review Again (%r)" % status)
    check(private_free(s), "review: still no token or handle anywhere")

    # Cancel: Escape closes and forgets, a late answer is ignored, and nothing is sent.
    click(host, review, "reviewAgain")
    finish(host, 14, 0, review_reply(now_ms() + 120000))
    click(host, review, "reviewLaunch-2")
    click(host, review, "reviewAgain")
    QTest.keyClick(review, Qt.Key_Escape)
    QTest.qWait(80)
    s = st(host)
    check(not s["visible"] and s["phase"] == "idle" and s["selected"] == 0 and s["calls"] == 16,
          "review: Escape closes the window and sends nothing")
    finish(host, 15, 0, review_reply(now_ms() + 120000))
    s = st(host)
    check(not s["visible"] and s["phase"] == "idle" and s["calls"] == 16, "review: an answer after closing is ignored")
    # Chosen again from the launcher while its window is open: the window comes to the front as it
    # is (the review or retry in flight, the choices, the last answers and the notice); only the
    # confirmation of moves is taken back, and nothing is asked again.
    call(host, "start", "coding", "Coding Studio")
    QTest.qWait(80)
    check(st(host)["phase"] == "loading" and st(host)["calls"] == 17, "review: opened again after closing: a new review")
    front = QWindow()
    front.resize(200, 120)
    front.show()
    front.requestActivate()
    QTest.qWaitForWindowActive(front)
    call(host, "start", "coding", "Coding Studio")
    QTest.qWait(80)
    s = st(host)
    check(s["phase"] == "loading" and s["calls"] == 17 and QTest.qWaitForWindowActive(review),
          "review: chosen again while it loads: to the front, the review in flight kept, nothing asked again")
    finish(host, 16, 0, review_reply(now_ms() + 120000))
    check(st(host)["phase"] == "ready", "review: and that review's answer is shown")
    click(host, review, "reviewLaunch-2")
    click(host, review, "reviewRetry")
    call(host, "start", "coding", "Coding Studio")
    QTest.qWait(80)
    s = st(host)
    check(s["phase"] == "retrying" and s["calls"] == 18 and "reviewNotice" not in s["controls"],
          "review: chosen again during a retry: the retry goes on, and no warning")
    finish(host, 17, 0, json.dumps({"available": True, "set": "coding", "results": [
        {"index": 2, "app": "org.kde.dolphin.desktop", "action": "launch", "outcome": "requested", "reason": None}]}))
    finish(host, 18, 0, review_reply(now_ms() + 120000, {2: "waiting"}))
    s = st(host)
    check(s["phase"] == "ready" and s["controls"]["reviewSlotResult-2"]["text"] == "Last retry: start requested",
          "review: and its answer is shown")
    click(host, review, "reviewChoice-0-0")
    click(host, review, "reviewConsent")
    before = st(host)
    check(before["consent"] and before["canRetry"], "review: a move chosen and confirmed")
    front.requestActivate()
    QTest.qWaitForWindowActive(front)
    call(host, "start", "coding", "Coding Studio")
    QTest.qWait(80)
    s = st(host)
    check(s["phase"] == "ready" and s["selection"] == before["selection"] and not s["consent"] and not s["canRetry"]
          and s["controls"]["reviewSlotResult-2"]["text"] == "Last retry: start requested"
          and s["controls"]["reviewNotice"]["text"] == before["controls"]["reviewNotice"]["text"]
          and s["calls"] == 19 and QTest.qWaitForWindowActive(review),
          "review: chosen again when ready: the same review, choices, answers and notice; the confirmation taken back")
    front.hide()
    click(host, review, "reviewAgain")
    finish(host, 19, 0, review_reply(now_ms() + 120000))
    check(st(host)["phase"] == "ready", "review: Review Again still asks again")
    # The launcher going away leaves the review alone.
    launcher_window.hide()
    QTest.qWait(80)
    check(st(host)["visible"], "review: closing the launcher leaves the review window open")
    shot(review, "review-after-launcher-closed.png")
    launcher_window.show()
    click(host, review, "reviewClose")
    check(not st(host)["visible"], "review: Close closes it")

    # Another activity: the review's windows are not shown there, and its answer is dropped.
    activities = dbus.Interface(dbus.SessionBus().get_object("org.kde.ActivityManager", "/ActivityManager/Activities"),
                                "org.kde.ActivityManager.Activities")
    original = str(activities.CurrentActivity())
    other = str(activities.AddActivity("Review elsewhere"))
    call(host, "start", "coding", "Coding Studio")
    finish(host, 20, 0, review_reply(now_ms() + 120000))
    click(host, review, "reviewLaunch-2")
    activities.SetCurrentActivity(other)
    wait_for(lambda: st(host)["phase"] == "activity", "the review ignored the activity switch")
    s = st(host)
    check(s["selected"] == 0 and not s["canRetry"] and "Kate" not in s["texts"]
          and "activity" in s["controls"]["reviewStatus"]["text"],
          "review: another activity clears the review and asks for a new one")
    click(host, review, "reviewAgain")
    activities.SetCurrentActivity(original)
    wait_for(lambda: str(activities.CurrentActivity()) == original, "the activity did not switch back")
    QTest.qWait(150)
    finish(host, 21, 0, review_reply(now_ms() + 120000))
    s = st(host)
    check(s["phase"] == "activity" and "Kate" not in s["texts"], "review: an answer from another activity is dropped")
    call(host, "start", "coding", "Coding Studio")
    QTest.qWait(80)
    s = st(host)
    check(s["phase"] == "loading" and s["calls"] == 23,
          "review: chosen again in the launcher after the activity changed, the set is reviewed again (%s, %s)"
          % (s["phase"], s["calls"]))
    finish(host, 22, 0, review_reply(now_ms() + 120000))
    check(st(host)["phase"] == "ready", "review: in this activity")
    click(host, review, "reviewClose")

    # Touch: every target at least 44 px. Narrow screens and large text keep the window on screen.
    t_host, t_review = make(tablet=True)
    call(t_host, "start", "coding", "Coding Studio")
    finish(t_host, 0, 0, review_reply(now_ms() + 120000))
    s = st(t_host)
    small = {n: (ctl["width"], ctl["height"]) for n, ctl in s["controls"].items()
             if ctl["shown"] and n.startswith(("reviewChoice", "reviewLaunch", "reviewRetry", "reviewAgain", "reviewClose"))
             and (ctl["width"] < 44 or ctl["height"] < 44)}
    check(not small, "review: tablet targets reach 44 x 44 (%r)" % small)
    t_ready = sized(t_host, "tablet")
    stale_configure(t_review, 150)
    sized(t_host, "tablet, after a stale configure", lambda g: abs(g["window"] - t_ready["window"]) <= 1)
    clear_of_bar(t_host, "tablet")
    shot(t_review, "review-tablet-light.png")
    t_review.hide()

    n_host, n_review = make(area=(0, 0, 360, 640))
    call(n_host, "start", "coding", "Coding Studio")
    finish(n_host, 0, 0, review_reply(now_ms() + 120000))
    s = st(n_host)
    check(s["width"] <= 360 - 16 and s["height"] <= 640 and s["x"] >= 0 and s["y"] >= 0,
          "review: a narrow screen keeps the window on it (%sx%s at %s,%s)" % (s["width"], s["height"], s["x"], s["y"]))
    sized(n_host, "a narrow screen")
    clear_of_bar(n_host, "a narrow screen")
    shot(n_review, "review-narrow-light.png")
    n_review.hide()

    short_host, short_review = make(area=(0, 46, 640, 200))
    call(short_host, "start", "coding", "Coding Studio")
    finish(short_host, 0, 0, review_reply(now_ms() + 120000))
    short = st(short_host)
    check(0 < short["height"] <= 168 and short["y"] >= 46 and short["y"] + short["height"] <= 246,
          f"review: even a short free area caps the whole window ({short['height']} px)")
    check(call(short_host, "focusInside"), "review: first choice visible in a very short area")
    seen = tab_until(short_host, short_review, "reviewAgain")
    check(seen[-1] == "reviewAgain" and call(short_host, "focusInside"),
          "review: Tab scrolls the footer into a very short area")
    gap = call(short_host, "footerGutter")
    check(gap >= 4, f"review: the outer scrollbar clears the footer and its focus ring ({gap} px)")
    short_review.hide()

    other_host, other_review = make(area=(900, 10, 800, 700))
    call(other_host, "start", "coding", "Coding Studio")
    finish(other_host, 0, 0, review_reply(now_ms() + 120000))
    before_resize = other_review.height()
    other_host.setProperty("area", QRectF(980, 40, 640, 480))
    QTest.qWait(100)
    check(other_review.height() <= 448 < before_resize and other_review.x() >= 980 and other_review.y() >= 40,
          "review: follows the display when its free area moves and shrinks")
    other_review.hide()

    # Panels: main.qml passes the part of the screen they leave free as `area`; the window, its
    # title and its footer stay inside it.
    for label, area in (("a 46 px bottom panel", (0, 0, 1440, 754)), ("a 46 px top panel", (0, 46, 1440, 754)),
                        ("a 60 px left panel", (60, 0, 1380, 800))):
        p_host, p_review = make(area=area)
        call(p_host, "start", "coding", "Coding Studio")
        finish(p_host, 0, 0, review_reply(now_ms() + 120000))
        s = st(p_host)
        check(s["x"] >= area[0] and s["y"] >= area[1] and s["x"] + s["width"] <= area[0] + area[2]
              and s["y"] + s["height"] <= area[1] + area[3],
              "review: %s: the window stays in the free area (%sx%s at %s,%s)" % (label, s["width"], s["height"], s["x"], s["y"]))
        sized(p_host, label)
        p_review.hide()

    # Large text and a dark colour scheme: Kirigami reads the font and the colours once, so each
    # runs in its own process (as the luxury checks).
    proc = subprocess.run([sys.executable, __file__, "--review-visual", "large-text", str(stage), shots or "-"], check=False)
    check(proc.returncode == 0, "review: large text keeps the window on the screen (own process)")
    cfg = tempfile.mkdtemp(prefix="pf-review-dark-")
    try:
        scheme = Path("/usr/share/color-schemes/BreezeDark.colors")
        colours = scheme.read_text() if scheme.exists() else (
            "[Colors:Window]\nBackgroundNormal=32,35,38\nForegroundNormal=252,252,252\n"
            "[Colors:View]\nBackgroundNormal=20,22,24\nForegroundNormal=252,252,252\n")
        (Path(cfg) / "kdeglobals").write_text(colours + "\n[General]\nColorScheme=BreezeDark\n", encoding="utf-8")
        env = dict(os.environ, XDG_CONFIG_HOME=cfg, QT_QUICK_CONTROLS_STYLE="org.kde.desktop")
        proc = subprocess.run([sys.executable, __file__, "--review-visual", "dark", str(stage), shots or "-"],
                              env=env, check=False)
        check(proc.returncode == 0, "review: a dark colour scheme gives the dark palette with WCAG AA text (own process)")
    finally:
        shutil.rmtree(cfg, ignore_errors=True)

    qInstallMessageHandler(previous_handler)
    check(not any(secret in m for m in messages + warnings_seen for secret in (REVIEW_TOKEN, H1, H2, H3, H4)),
          "review: no token or window handle in any log line")
    check(not warnings_seen, "review: zero QML warnings (%r)" % warnings_seen[:5])
    for h, w in hosts:
        w.hide()
        h.deleteLater()
    app.processEvents()


def _over(fg, bg):
    """`fg` ("#rrggbb" or "#aarrggbb") drawn over the opaque `bg`, as "#rrggbb"."""
    s = str(fg).strip().lstrip("#")
    alpha = int(s[:2], 16) / 255.0 if len(s) == 8 else 1.0
    f, b = _rgb(fg), _rgb(bg)
    return "#" + "".join("%02x" % round(255 * (alpha * f[i] + (1 - alpha) * b[i])) for i in range(3))


def review_backing(window, colours, what):
    """The review's colours on what is really drawn under them: the window as rendered (the
    Dialog's background, also where it lets the desktop show through) over a white and a black
    desktop, its main item's most common pixel. WCAG AA for text, also on a hovered row; 3:1 for an
    unchecked choice's box (its muted border), a checked box and the focus ring."""
    from PySide6.QtGui import QColor, QImage, QPainter
    image = window.grabWindow().convertToFormat(QImage.Format_ARGB32)
    x, y, w, h = (int(v) for v in colours["box"])
    ok = not image.isNull() and w > 0 and h > 0
    for backdrop in ("#ffffff", "#000000"):
        flat = QImage(image.size(), QImage.Format_RGB32)
        flat.fill(QColor(backdrop))
        painter = QPainter(flat)
        painter.drawImage(0, 0, image)
        painter.end()
        counts = {}
        for py in range(y, min(y + h, flat.height()), 3):
            for px in range(x, min(x + w, flat.width()), 3):
                pixel = flat.pixel(px, py) & 0xFFFFFF
                counts[pixel] = counts.get(pixel, 0) + 1
        under = "#%06x" % max(counts, key=counts.get)
        hovered = _over(colours["hover"], under)
        pairs = [(colours[n], under, 4.5, n) for n in ("text", "secondary", "muted")]
        pairs += [(colours[n], hovered, 4.5, n + " on a hovered row") for n in ("text", "muted")]
        pairs += [(colours["muted"], under, 3.0, "an unchecked box"), (colours["accent"], under, 3.0, "a checked box"),
                  (colours["focus"], under, 3.0, "the focus ring")]
        for fg, on, need, name in pairs:
            ratio = _contrast(fg, on)
            print(("PASS" if ratio >= need else "FAIL"),
                  f"review as drawn, {what}, over a {backdrop} desktop: {name} {fg} on {on}: {ratio:.2f} (>= {need})")
            ok = ok and ratio >= need
    return ok


def review_contrast(colours, dark):
    """WCAG AA (4.5:1) for the review's text on the window background, and white on the accent."""
    background = colours["background"]
    ok = colours["dark"] == dark
    for name in ("text", "secondary", "muted"):
        ratio = _contrast(colours[name], background)
        print(("PASS" if ratio >= 4.5 else "FAIL"), f"review contrast {name} {colours[name]} on {background}: {ratio:.2f}")
        ok = ok and ratio >= 4.5
    ratio = _contrast("#ffffff", colours["accent"])
    print(("PASS" if ratio >= 4.5 else "FAIL"), f"review contrast white on {colours['accent']}: {ratio:.2f}")
    return ok and ratio >= 4.5


def run_review_visual(variant, stage_dir, shots):
    """The review window at 1.6 times the text size (15.6 pt, set before anything reads the font),
    or under a dark colour scheme (XDG_CONFIG_HOME from the caller), desktop and tablet."""
    from PySide6.QtGui import QIcon
    app = QApplication.instance() or QApplication(sys.argv[:1])
    QIcon.setThemeName("breeze")
    if variant == "large-text":
        font = app.font()
        font.setPointSizeF(15.6)
        app.setFont(font)
    engine = QQmlEngine()
    engine.rootContext().setContextObject(I18n(engine))
    component = QQmlComponent(engine)
    component.setData(REVIEW_HARNESS, QUrl.fromLocalFile(str(Path(stage_dir) / "contents/ui/ReviewHarness.qml")))
    ok = True
    for tablet in ((False, True) if variant == "dark" else (False,)):
        # Retain the PySide wrappers. Python can reuse a released wrapper's id for the new window.
        before = app.topLevelWindows()
        host = component.create()
        if host is None:
            raise AssertionError("review harness did not load: " + "; ".join(e.toString() for e in component.errors()))
        host.setProperty("tablet", tablet)
        window = next(w for w in app.topLevelWindows() if w not in before and w.title() == "Review and Retry")

        def jcall(name, *args):
            return QMetaObject.invokeMethod(host, name, Q_RETURN_ARG("QVariant"), *[Q_ARG("QVariant", a) for a in args])
        jcall("start", "coding", "Coding Studio")
        QTest.qWait(150)
        loading = json.loads(jcall("geometry"))
        jcall("finish", 0, 0, review_reply(int(time.time() * 1000) + 120000))
        QTest.qWait(200)
        s = json.loads(jcall("state"))
        name = f"review-{'tablet' if tablet else 'desktop'}-{variant}"
        r = json.loads(jcall("stacking"))
        apart = r["rows"] > 0 and not r["overlaps"] and not r["outside"] and not r["empty"]
        print(("PASS" if apart else "FAIL"),
              f"review: {name}: each row below the one before, each heading around its status and answer ({r})")
        ok = ok and apart
        if variant == "large-text":
            good = s["ts"] >= 1.5 and s["width"] <= 1440 - 16 and s["height"] <= 900 and s["phase"] == "ready"
            print(("PASS" if good else "FAIL"), "review: large text (ts %.2f) fits the screen (%sx%s, %s)"
                  % (s["ts"], s["width"], s["height"], s["phase"]))
            sized_ok, message, _ = review_size(jcall("geometry"), "large text", window)
            print(("PASS" if sized_ok else "FAIL"), message)
            g = json.loads(jcall("gutter"))
            clear = g["bar"] and g["right"] <= g["barX"] - 1
            print(("PASS" if clear else "FAIL"), "review: large text: the list scrolls and its scroll bar covers nothing (%s)" % g)
            ready = json.loads(jcall("geometry"))
            stale_configure(window, loading["window"])
            back_ok, message, back = review_size(jcall("geometry"), "large text, after a stale configure gave the real "
                                                 "window its loading height back", window)
            back_ok = back_ok and abs(back["window"] - ready["window"]) <= 1 and back["window"] > loading["window"] + 1
            print(("PASS" if back_ok else "FAIL"), message)
            good = good and sized_ok and clear and back_ok
        else:
            good = review_contrast(json.loads(jcall("palette")), dark=True) and jcall("choose") is True
            QTest.qWait(100)
            print(("PASS" if good else "FAIL"), f"review: {name}: dark palette, AA text, a confirmed choice")
            drawn = review_backing(window, json.loads(jcall("palette")), name)
            print(("PASS" if drawn else "FAIL"), f"review: {name}: its colours as drawn over any desktop pass")
            good = good and drawn
        ok = ok and good
        if shots != "-":
            image = window.grabWindow()
            saved = not image.isNull() and image.save(os.path.join(shots, name + ".png"))
            print(("PASS" if saved else "FAIL"), f"review screenshot {name}.png")
            ok = ok and saved
        window.hide()
    return 0 if ok else 1


if __name__ == "__main__" and len(sys.argv) >= 4 and sys.argv[1] == "--luxury-factor":
    sys.exit(run_luxury_factor(int(sys.argv[2]), sys.argv[3]))
if __name__ == "__main__" and len(sys.argv) >= 5 and sys.argv[1] == "--review-visual":
    sys.exit(run_review_visual(sys.argv[2], sys.argv[3], sys.argv[4]))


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
check_calendar_tile()
check_command_runner()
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

# The command rows of a ResultsList (its header) in order, for the card's and the sheet's harness:
# what each runs, where it is in the list's view and what assistive technology is told. Each
# harness defines commandList(), mock.lastCommand and mock.closed.
COMMAND_ROWS_QML = b"""
    function commandRowItems() {
        const rows = [];
        (function walk(item) {
            for (const child of item.children) {
                if (child.modelData !== undefined && child.isCurrent !== undefined) {
                    rows.push(child);
                } else {
                    walk(child);
                }
            }
        })(commandList().headerItem);
        return rows.sort((a, b) => a.index - b.index);
    }
    function commandState() {
        const list = commandList();
        const rows = commandRowItems().map(row => {
            const top = row.mapToItem(list, 0, 0).y;
            row.objectName = "commandRow-" + row.index;
            return {
                target: String(row.modelData.target || ""), title: String(row.modelData.title || ""),
                role: row.Accessible.role, name: String(row.Accessible.name || ""),
                description: String(row.Accessible.description || ""), top: top, height: row.height,
                inView: top >= -0.5 && top + row.height <= list.height + 0.5, current: row.isCurrent,
            };
        });
        const last = mock.lastCommand;
        return JSON.stringify({
            primary: Array.from(list.commandMatches || []).map(r => String(r.target)),
            rows: rows, index: list.commandIndex, count: list.commandCount, focus: list.activeFocus,
            contentHeight: list.contentHeight, height: list.height, modelRows: list.count,
            handoff: list.handoffCurrent,
            handoffInView: (function () {
                const footer = list.footerItem;
                const top = footer ? footer.mapToItem(list, 0, 0).y : -1;
                return footer !== null && footer.height > 0 && top >= -0.5 && top + footer.height <= list.height + 0.5;
            })(),
            lastCommand: last ? { id: last.id, kind: last.dispatch.kind, value: last.dispatch.value } : null,
            closed: mock.closed,
        });
    }
    function commandCenter(i) {
        const row = commandRowItems()[i];
        const p = row.mapToItem(null, row.width / 2, row.height / 2);
        return JSON.stringify([Math.round(p.x), Math.round(p.y)]);
    }
"""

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
        property var workspaceSets: []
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
    function setWorkspaceSets(json) { mock.workspaceSets = JSON.parse(json); }
    function commandList() { return find(card, "searchResults"); }
    // @COMMAND_ROWS@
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
""".replace(b"    // @COMMAND_ROWS@\n", COMMAND_ROWS_QML)

# The tablet sheet (TabletSheet.qml) with the same ResultsList, in tablet posture (touch sizes).
SHEET_HARNESS = b"""
import QtQuick
import QtQuick.Window

Window {
    id: win
    width: 900
    height: 760
    visible: true

    ListModel { id: apps }
    ListModel {
        id: empty
        function trigger(i, a, b) { return false }
        function isFavorite(id) { return false }
    }
    QtObject {
        id: mock
        property var favoritesModel: empty
        property real bottomInset: 0
        readonly property rect availableScreenRect: Qt.rect(0, 45, win.width, win.height)
        readonly property rect screenGeometry: Qt.rect(0, 0, win.width, win.height + 45 + bottomInset)
        property string searchScope: "all"
        property string searchText: ""
        property var parsedQuickKeys: []
        property var workspaceSets: []
        property var lastCommand: null
        property int closed: 0
        property var runnerModel: QtObject {
            property int count: 0
            property bool querying: false
            function modelForRow(i) { return null }
        }
        function allAppsModel() { return apps }
        function runCommand(cmd) { lastCommand = cmd; close(); }
        function close() { closed++ }
        function noteResults(n) {}
        function openActionMenu() {}
        function playLaunchZoom() {}
    }
    FusionColors {
        id: colors
    }
    FusionMetrics {
        id: metrics
        tablet: true
    }
    Motion {
        id: motion
    }
    TabletSheet {
        id: sheet
        anchors.fill: parent
        focus: true
        launcher: mock
        pal: colors
        metrics: metrics
        motion: motion
        shown: true
    }

    function commandList() {
        return (function walk(item) {
            for (const child of item.children) {
                if (child.normalizedCommands !== undefined) {
                    return child;
                }
                const found = walk(child);
                if (found) {
                    return found;
                }
            }
            return null;
        })(sheet);
    }
    function setWorkspaceSets(json) { mock.workspaceSets = JSON.parse(json); }
    function clearLastCommand() { mock.lastCommand = null; }
    function focusSearch() { sheet.focusSearch(""); }
    function sheetFits() {
        return sheet.pillY === 24 && sheet.gridY + sheet.gridHeight + 36 <= sheet.height - 128;
    }
    function populateApps() {
        for (let i = 0; i < 50; ++i) {
            apps.append({display: "Application " + i});
        }
        metrics.area = Qt.binding(() => Qt.rect(0, 0, win.width, win.height));
    }
    function reserveDock() {
        mock.bottomInset = 113;
        win.height = 742;
    }
    function pageRows(pages) {
        const proxy = pages.currentItem.model;
        const rows = [];
        for (let i = 0; i < proxy.rowCount(); ++i) {
            rows.push(proxy.mapToSource(proxy.index(i, 0)).row);
        }
        return JSON.stringify(rows);
    }
    function touchTarget() { return metrics.touch; }
    // @COMMAND_ROWS@
}
""".replace(b"    // @COMMAND_ROWS@\n", COMMAND_ROWS_QML)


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


SIX_SETS = [{"id": "studio%d" % i, "name": "Studio %d" % i, "appCount": 2} for i in range(6)]


def check_crowded_results(where, win, start, touch=False):
    """Six saved sets match the search (progress.md, Task 3 ruling): the six primary rows are the
    Open rows 053f4c69 shows, and each set has its own Review and Retry row after its Open row,
    the sixth included. The keyboard, the pointer, touch and assistive technology reach every
    row, the list scrolls to the last Open and Review rows, and choosing a row runs nothing."""
    from PySide6.QtCore import QPoint
    from PySide6.QtGui import QAccessible, QAccessibleActionInterface

    def state():
        return json.loads(call(win, "commandState"))

    def key(k, times=1):
        for _ in range(times):
            QTest.keyClick(win, k)
            QTest.qWait(30)

    # Nothing run before (an earlier check's command is cleared), so typing the search runs nothing.
    call(win, "clearLastCommand")
    start()
    s = state()
    check(s["lastCommand"] is None, f"{where}: typing the search runs nothing ({s['lastCommand']})")
    opens = ["workspace-set:studio%d" % i for i in range(6)]
    check(s["primary"] == opens, f"{where}: the six primary rows are the six Open rows, in order ({s['primary']})")
    targets = [r["target"] for r in s["rows"]]
    check(targets == [t for i in range(6) for t in (opens[i], "workspace-review:studio%d" % i)],
          f"{where}: each set's Review and Retry row follows its own Open row, the sixth included ({targets})")
    reviews = s["rows"][1::2]
    check(all(r["role"] == QAccessible.Role.Button.value and r["name"] == "Review and Retry: Studio %d" % i
              and r["description"] and s["rows"][2 * i]["name"] == "Open Workspace Set: Studio %d" % i
              for i, r in enumerate(reviews)),
          f"{where}: every Review and Retry row is its own button, named for its set")
    check(s["contentHeight"] > s["height"] and not s["rows"][11]["inView"],
          f"{where}: twelve rows do not fit, so the list scrolls ({s['contentHeight']} > {s['height']})")
    if touch:
        check(all(r["height"] >= 44 for r in s["rows"]), f"{where}: every row is a 44 px touch target")
    closed = s["closed"]

    # The keyboard: Down from the search field goes to row 1, here the first set's review row,
    # then on to the sixth Open and the sixth review row, each scrolled into view.
    key(Qt.Key_Down)
    s = state()
    check(s["focus"] and s["index"] == 1 and s["rows"][1]["current"] and s["rows"][1]["inView"],
          f"{where}: Down from the search field chooses the first Review and Retry row")
    key(Qt.Key_Down, 9)
    s = state()
    check(s["index"] == 10 and s["rows"][10]["current"] and s["rows"][10]["inView"],
          f"{where}: the keyboard reaches the sixth Open row, scrolled into view ({s['rows'][10]})")
    key(Qt.Key_Down)
    s = state()
    check(s["index"] == 11 and s["rows"][11]["current"] and s["rows"][11]["inView"] and not s["rows"][0]["inView"],
          f"{where}: and the sixth Review and Retry row, scrolled into view ({s['rows'][11]})")
    check(s["lastCommand"] is None and s["closed"] == closed,
          f"{where}: choosing rows, a review row included, runs nothing and keeps the launcher "
          f"({s['lastCommand']}, closed {closed} -> {s['closed']})")
    if s["modelRows"] == 0:
        # No KRunner rows: past the last review row is the KRunner hand-off row, also in view;
        # End goes there too, Home back to the first row.
        key(Qt.Key_Down)
        s = state()
        check(s["handoff"] and s["handoffInView"], f"{where}: Down past the sixth review row shows the hand-off row")
        key(Qt.Key_Home)
        s = state()
        check(s["index"] == 0 and not s["handoff"] and s["rows"][0]["inView"],
              f"{where}: Home goes back to the first row, scrolled back ({s['rows'][0]})")
        key(Qt.Key_End)
        s = state()
        check(s["handoff"] and s["handoffInView"], f"{where}: End shows the hand-off row")
        key(Qt.Key_Up)
        s = state()
        check(s["index"] == 11 and s["rows"][11]["inView"], f"{where}: Up from it goes to the sixth review row")
    key(Qt.Key_Up, 11)
    s = state()
    check(s["index"] == 0 and s["rows"][0]["inView"],
          f"{where}: Up goes back to the first row, scrolled back ({s['index']}, {s['rows'][0]}, focus {s['focus']})")
    key(Qt.Key_Down, 11)
    key(Qt.Key_Return)
    s = state()
    check(s["lastCommand"] == {"id": "ws-review:studio5", "kind": "workspace-review", "value": "studio5"}
          and s["closed"] == closed + 1,
          f"{where}: Enter on the sixth review row runs that review alone ({s['lastCommand']})")

    # The pointer (or a finger): moving over the review row chooses it only; a click or a tap runs it.
    key(Qt.Key_Up)
    call(win, "clearLastCommand")
    x, y = json.loads(call(win, "commandCenter", 11))
    QTest.mouseMove(win, QPoint(x, y - 3))
    QTest.mouseMove(win, QPoint(x, y))
    QTest.qWait(50)
    s = state()
    check(s["index"] == 11 and s["lastCommand"] is None, f"{where}: the pointer on the sixth review row chooses it only")
    if touch:
        device = QTest.createTouchDevice()
        QTest.touchEvent(win, device).press(0, QPoint(x, y), win).commit()
        QTest.qWait(30)
        QTest.touchEvent(win, device).release(0, QPoint(x, y), win).commit()
    else:
        QTest.mouseClick(win, Qt.LeftButton, Qt.NoModifier, QPoint(x, y))
    QTest.qWait(50)
    s = state()
    check(s["lastCommand"] == {"id": "ws-review:studio5", "kind": "workspace-review", "value": "studio5"},
          f"{where}: a {'tap' if touch else 'click'} on the sixth review row runs that review ({s['lastCommand']})")

    # Assistive technology: each row's press action runs that row alone.
    for row, expected in ((11, {"id": "ws-review:studio5", "kind": "workspace-review", "value": "studio5"}),
                          (10, {"id": "ws:studio5", "kind": "workspace-set", "value": "studio5"})):
        call(win, "clearLastCommand")
        item = next(i for i in items(win.contentItem()) if i.objectName() == "commandRow-%d" % row)
        iface = QAccessible.queryAccessibleInterface(item)
        actions = iface.actionInterface() if iface is not None else None
        check(actions is not None and QAccessibleActionInterface.pressAction() in actions.actionNames(),
              f"{where}: row {row} offers a press action")
        actions.doAction(QAccessibleActionInterface.pressAction())
        QTest.qWait(50)
        check(state()["lastCommand"] == expected, f"{where}: the press action of row {row} runs {expected['id']} alone")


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
    check_work_area_windows(engine)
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

    # Crowded results in the card: six saved sets match.
    def card_crowded():
        call(win, "setWorkspaceSets", json.dumps(SIX_SETS))
        call(win, "openMode", "home")
        QTest.qWait(100)
        type_text(win, "studio")
        QTest.qWait(150)

    check_crowded_results("card", win, card_crowded)
    call(win, "setWorkspaceSets", "[]")
    call(win, "openMode", "home")
    QTest.qWait(100)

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

    # Crowded results in the tablet sheet: the same ResultsList, at touch sizes.
    sheet_component = QQmlComponent(engine)
    sheet_component.setData(SHEET_HARNESS, QUrl.fromLocalFile(str(stage / "contents/ui/SheetHarness.qml")))
    sheet_win = sheet_component.create()
    if sheet_win is None:
        raise AssertionError("sheet harness did not load: " + "; ".join(e.toString() for e in sheet_component.errors()))
    sheet_win.requestActivate()
    QTest.qWait(200)
    check(call(sheet_win, "touchTarget"), "sheet: tablet posture uses touch sizes")
    check(call(sheet_win, "sheetFits"), "sheet: one top inset, grid and dots above the dock")

    def sheet_crowded():
        call(sheet_win, "setWorkspaceSets", json.dumps(SIX_SETS))
        call(sheet_win, "focusSearch")
        QTest.qWait(50)
        type_text(sheet_win, "studio")
        QTest.qWait(150)

    check_crowded_results("sheet", sheet_win, sheet_crowded, touch=True)
    # Both sizes have two app pages. Rotation must refilter a retained page.
    call(sheet_win, "focusSearch")
    sheet_win.resize(1440, 855)
    call(sheet_win, "populateApps")
    pages = sheet_win.findChild(QObject, "sheetPages")
    wait_for(lambda: pages.property("count") == 3, "expected pins and two app pages")
    pages.setProperty("currentIndex", 2)
    QTest.qWait(400)
    check(json.loads(call(sheet_win, "pageRows", pages)) == list(range(28, 50)),
          "landscape: the last page lists apps 28 through 49")
    call(sheet_win, "reserveDock")
    QTest.qWait(400)
    check(pages.property("count") == 3 and json.loads(call(sheet_win, "pageRows", pages)) == list(range(28, 50)),
          "an inset already reserved for the dock does not cost a row of apps")
    sheet_win.resize(900, 1282)
    QTest.qWait(400)
    check(json.loads(call(sheet_win, "pageRows", pages)) == list(range(35, 50)),
          "rotation: the same page now lists apps 35 through 49")
    sheet_win.close()
    sheet_win.deleteLater()
    QTest.qWait(50)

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

    # Review and Retry of a saved workspace set: its own window (WorkspaceReview.qml).
    run_review_checks(win)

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
