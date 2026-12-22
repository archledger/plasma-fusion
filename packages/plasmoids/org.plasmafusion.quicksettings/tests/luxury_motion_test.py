#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offscreen Stage 1 Task 5 luxury surface, contrast, tabular numeral, and motion choreography test.

  QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 tests/luxury_motion_test.py STAGE_HOME

Verifies (both AnimationDurationFactor=1 and AnimationDurationFactor=0):
1. FusionPalette Light/Dark luminous stops, specular rim helper, and WCAG >= 4.5:1 accent clamping.
2. Tile, TextButton, IconButton: vertical gradients, clipped top specular rim (hidden on press),
   press scale compression (< 1.0, restores cleanly), and Tile subtitle tabular numerals.
3. FusionSwitch: press horizontal stretch (+4 px on thumb) and release snap back to circular.
4. SheetSwitch: specular rim, hover/active indicator glide, and press scale compression.
5. FusionSlider: hover expansion (> 1.0), press shrink (< 1.0), and discrete step vs pointer drag.
6. PopupContent choreography: clipped pageArea, directional slide + opacity transition in Factor=1,
   pre-kept clipboardPage loader lifetime, and immediate synchronous snap (0 ms, x=0) in Factor=0.
7. Tabular numerals (tnum=1) on NotificationCard progress/time, TopBar %, QuickSettingsMain clocks.
8. Desktop Cards (weathercard, calendarcard, systemcard): shared CardPalette.qml contrast (>= 4.5:1
   over frosted Dusk Ridge), contrast-clamped accent stops, motion tokens, CardText tnum, and
   systemcard glass wiring.
"""

import argparse
import filecmp
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
os.environ.setdefault("QT_QUICK_BACKEND", "software")

ROOT = Path(__file__).resolve().parents[4]


def lin(ch):
    return ch / 12.92 if ch <= 0.03928 else ((ch + 0.055) / 1.055) ** 2.4


def hex_to_rgb(hx):
    s = hx.strip()
    if len(s) == 9 and s.startswith("#"):
        # #AARRGGBB -> R, G, B
        s = "#" + s[3:]
    s = s.lstrip("#")
    return tuple(int(s[i:i + 2], 16) / 255.0 for i in (0, 2, 4))


def rel_lum(col):
    if isinstance(col, str):
        r, g, b = hex_to_rgb(col)
    else:
        r, g, b = col
    return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)


def contrast_ratio(a, b):
    l1, l2 = rel_lum(a), rel_lum(b)
    if l1 < l2:
        l1, l2 = l2, l1
    return (l1 + 0.05) / (l2 + 0.05)


def over(fg_hex, alpha, bg_hex):
    fr, fg, fb = hex_to_rgb(fg_hex)
    br, bg, bb = hex_to_rgb(bg_hex)
    return (fr * alpha + br * (1.0 - alpha),
            fg * alpha + bg * (1.0 - alpha),
            fb * alpha + bb * (1.0 - alpha))


RIM_HELPERS = """
    function _findShapeChild(item) {
        if (!item) return null;
        if (item.preferredRendererType !== undefined) return item;
        const children = item.children || [];
        for (let i = 0; i < children.length; ++i) {
            const hit = _findShapeChild(children[i]);
            if (hit) return hit;
        }
        return null;
    }

    function _findRimHostRect(rim) {
        if (!rim || !rim.parent) return null;
        if (rim.parent.radius !== undefined) return rim.parent;
        const siblings = rim.parent.children || [];
        for (let i = 0; i < siblings.length; ++i) {
            const c = siblings[i];
            if (c && c !== rim && c.radius !== undefined
                    && Math.abs(c.x - rim.x) < 0.5 && Math.abs(c.y - rim.y) < 0.5
                    && Math.abs(c.width - rim.width) < 0.5 && Math.abs(c.height - rim.height) < 0.5
                    && c.gradient && c.gradient.stops && c.gradient.stops.length > 0) {
                return c;
            }
        }
        return null;
    }

    function inspectRim(containerName, rimName, expectedBorder) {
        const container = findByName(root, containerName);
        const rim = rimName ? findByName(container, rimName) : null;
        if (!rim) return { exists: false, inside: false, reason: "missing rim" };
        const hostRect = _findRimHostRect(rim);
        if (!hostRect) return { exists: false, inside: false, reason: "missing hostRect" };
        const sc = _findShapeChild(rim);
        const curveRenderer = !!(sc && sc.preferredRendererType === Shape.CurveRenderer);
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
        const pb = expectedBorder;
        const rimInset = rim.inset !== undefined ? Number(rim.inset) : -1;
        const sOrigin = sc ? sc.mapToItem(hostRect, 0, 0) : rim.mapToItem(hostRect, 0, 0);
        const effW = sc ? sc.width : rim.width;
        const effH = sc ? sc.height : rim.height;
        const effR = rimInset >= 0 ? Math.max(0, (rim.radius || 0) - rimInset) : (rim.radius || 0);
        const hostR = hostRect.radius !== undefined ? hostRect.radius : 0;
        const sizeReady = hostRect.width > 2 && hostRect.height > 2;
        const boundsOk = !sizeReady || (
                    Math.abs(sOrigin.x - pb) < 0.01
                    && Math.abs(sOrigin.y - pb) < 0.01
                    && effW <= hostRect.width - 2 * pb + 0.01
                    && effH <= hostRect.height - 2 * pb + 0.01
                    && effR <= Math.max(0, hostR - pb) + 0.01);
        const inside = rimInset >= 0
                    && Math.abs(rimInset - pb) < 0.01
                    && boundsOk
                    && curveRenderer
                    && (!sizeReady || pathStr.indexOf("A ") !== -1);
        return {
            exists: true,
            visible: rim.visible,
            inset: rimInset,
            expectedBorder: pb,
            sx: sOrigin.x,
            sy: sOrigin.y,
            sw: effW,
            sh: effH,
            hw: hostRect.width,
            hh: hostRect.height,
            effR: effR,
            hostR: hostR,
            curveRenderer: curveRenderer,
            hasArc: pathStr.indexOf("A ") !== -1,
            path: pathStr,
            alpha: rim.color ? rim.color.a : -1,
            inside: inside
        };
    }
"""

CONTROLS_HARNESS = """
import QtQuick
import QtQuick.Shapes
import org.kde.kirigami as Kirigami
import "%(ui)s"
import "%(ui)s/components"

Item {
    id: root
    width: 520
    height: 980

    property bool darkMode: false
    property color customAccent: "#2f6fdf"
    property var gradLog: []

    FusionMetrics { id: metrics }

    FusionPalette {
        id: pal
        objectName: "testPal"
        dark: root.darkMode
        accent: root.customAccent
        accentSoft: root.customAccent
        focus: root.customAccent
        link: root.customAccent
    }

    FusionPalette {
        id: darkPal
        objectName: "darkPal"
        dark: true
        accent: "#2f6fdf"
    }

    FusionPalette {
        id: brightPal
        objectName: "brightPal"
        dark: false
        accent: "#f2a65a"
        accentSoft: "#f2a65a"
    }

    FusionPalette {
        id: skyPal
        objectName: "skyPal"
        dark: false
        accent: "#5b9dff"
        accentSoft: "#5b9dff"
    }

    FusionPalette {
        id: tabletPal
        objectName: "tabletPal"
        dark: false
        tablet: true
    }

    readonly property int kirigamiLong: Kirigami.Units.longDuration

    function findGradStops(name) {
        const target = findByName(root, name);
        return _findGradStops(target);
    }

    function cardGradStops(entryName) {
        const entry = findByName(root, entryName);
        const card = _findCard(entry);
        return card ? _findGradStops(card) : null;
    }

    function _findCard(item) {
        if (!item) return null;
        if (typeof item.surface !== "undefined" && typeof item.edge !== "undefined" && typeof item.radius !== "undefined") {
            return item;
        }
        const children = item.children || [];
        for (let i = 0; i < children.length; ++i) {
            const hit = _findCard(children[i]);
            if (hit) return hit;
        }
        return null;
    }

    function pressInsetOpacity(name) {
        const inset = findByName(findByName(root, name), "button-press-inset");
        return inset ? inset.opacity : -1;
    }

    function checkDimBarRim(name) {
        const s = findByName(root, name);
        const rim = findByName(s, "slider-bar-rim");
        if (!rim || !rim.parent) return { ok: false, op: -1 };
        return {
            ok: Math.abs(rim.parent.opacity - 0.5) < 0.01 && Math.abs(rim.width - rim.parent.width) < 0.5,
            op: rim.parent.opacity,
            rw: rim.width,
            pw: rim.parent.width
        };
    }
%(rim_helpers)s

    function _findGradStops(item) {
        if (!item) return null;
        if (item.gradient && item.gradient.stops && item.gradient.stops.length >= 2) {
            return {
                top: item.gradient.stops[0].color.toString(),
                bottom: item.gradient.stops[item.gradient.stops.length - 1].color.toString()
            };
        }
        const children = item.children || [];
        for (let i = 0; i < children.length; ++i) {
            const found = _findGradStops(children[i]);
            if (found) return found;
        }
        return null;
    }

    function findByName(item, name) {
        if (!item) return null;
        if (item.objectName === name) return item;
        const children = item.children || [];
        for (let i = 0; i < children.length; ++i) {
            const hit = findByName(children[i], name);
            if (hit) return hit;
        }
        return null;
    }

    function countVisibleRims(name) {
        return _countVisibleRims(findByName(root, name));
    }

    function _countVisibleRims(item) {
        if (!item) return 0;
        let total = 0;
        const n = (item.objectName || "").toLowerCase();
        if (n.indexOf("rim") !== -1 && item.visible && item.opacity > 0.01 && item.width > 8) {
            total += 1;
        }
        const children = item.children || [];
        for (let i = 0; i < children.length; ++i) {
            total += _countVisibleRims(children[i]);
        }
        return total;
    }

    function hasTnumForText(containerName, needle, exact) {
        const container = findByName(root, containerName);
        return _scanTnum(container, needle, exact) > 0;
    }

    function _scanTnum(item, needle, exact) {
        if (!item) return 0;
        let hits = 0;
        if (typeof item.text === "string") {
            const matches = exact ? (item.text === needle) : (item.text.indexOf(needle) !== -1);
            if (matches) {
                if (!(item.font && item.font.features && item.font.features["tnum"] === 1)) {
                    return -9999;
                }
                hits += 1;
            }
        }
        const children = item.children || [];
        for (let i = 0; i < children.length; ++i) {
            const sub = _scanTnum(children[i], needle, exact);
            if (sub < 0) return sub;
            hits += sub;
        }
        return hits;
    }

    function colorString(c) { return Qt.color(c).toString(); }

    Tile {
        id: lightTile
        objectName: "lightTile"
        x: 16; y: 16; width: 148; height: 64
        pal: pal
        metrics: metrics
        title: "Volume"
        subtitle: "75%%"
        iconPath: "M4 10H8L13 5V19L8 14H4Z"
        checked: false
    }

    Tile {
        id: brightCheckedTile
        objectName: "brightCheckedTile"
        x: 180; y: 16; width: 148; height: 64
        pal: brightPal
        metrics: metrics
        title: "Warm"
        subtitle: "On"
        iconPath: "M4 10H8L13 5V19L8 14H4Z"
        checked: true
    }

    TextButton {
        id: secondaryBtn
        objectName: "secondaryBtn"
        x: 16; y: 96; width: 140; height: 36
        pal: pal
        metrics: metrics
        text: "Clear all"
    }

    TextButton {
        id: primaryBtn
        objectName: "primaryBtn"
        x: 172; y: 96; width: 140; height: 36
        pal: pal
        metrics: metrics
        primary: true
        text: "Connect"
    }

    IconButton {
        id: iconBtn
        objectName: "iconBtn"
        x: 328; y: 96; width: 36; height: 36
        pal: pal
        iconPath: "M6 6L18 18M18 6L6 18"
        Accessible.name: "Close"
    }

    FusionSwitch {
        id: sw
        objectName: "fusionSwitch"
        x: 16; y: 150
        pal: pal
        checked: false
        Accessible.name: "Toggle"
    }

    SheetSwitch {
        id: sheetSw
        objectName: "sheetSwitch"
        x: 16; y: 204
        pal: pal
        metrics: metrics
        current: 0
    }

    FusionSlider {
        id: slider
        objectName: "fusionSlider"
        x: 16; y: 266; width: 220; height: 28
        pal: pal
        value: 0.5
        stepSize: 0.1
        Accessible.name: "Brightness"
    }

    NotificationCard {
        id: jobCard
        objectName: "jobCard"
        x: 16; y: 312; width: 324
        pal: pal
        metrics: metrics
        index: 0
        now: 1700000180000
        model: ({
            applicationName: "Files",
            summary: "Copying archive",
            body: "Transferring",
            type: 2,
            jobState: 1,
            percentage: 42,
            created: new Date(1700000000000),
            updated: new Date(1700000000000),
            closable: false,
            configurable: false,
            actionNames: [],
            actionLabels: [],
            urls: [],
            suspendable: false,
            killable: false
        })
    }

    TextButton {
        id: transparentBtn
        objectName: "transparentBtn"
        x: 360; y: 150; width: 120; height: 36
        pal: pal
        metrics: metrics
        fill: "transparent"
        text: "Link"
    }

    FusionSlider {
        id: dimBarSlider
        objectName: "dimBarSlider"
        x: 260; y: 260; width: 220; height: 44
        pal: tabletPal
        dimmed: true
        value: 0.5
        stepSize: 0.1
        Accessible.name: "Dimmed bar"
    }

    NotificationEntry {
        id: notifEntry
        objectName: "notifEntry"
        x: 16; y: 520; width: 324
        pal: pal
        metrics: metrics
        index: 0
        now: 1700000180000
        notif: QtObject {
            readonly property int revision: 0
            function lastInGroup(i, r) { return false; }
            function invokeAction() {}
            function reply() {}
            function openUrl() {}
            function openFolder() {}
            function close() {}
        }
        model: ({
            applicationName: "Mail",
            summary: "New message",
            body: "Sheet surface check",
            created: new Date(1700000000000),
            updated: new Date(1700000000000),
            closable: true,
            configurable: false,
            actionNames: [],
            actionLabels: [],
            urls: []
        })
    }
}
"""

POPUP_HARNESS = """
import QtQuick
import QtQuick.Shapes
import org.kde.kirigami as Kirigami
import "%(ui)s"
import "%(ui)s/components"

Item {
    id: root
    width: 356
    height: 760

    property var tileOrder: []
    property var hiddenTiles: []

    readonly property int kirigamiLong: Kirigami.Units.longDuration

    function findByName(item, name) {
        if (!item) return null;
        if (item.objectName === name) return item;
        const children = item.children || [];
        for (let i = 0; i < children.length; ++i) {
            const hit = findByName(children[i], name);
            if (hit) return hit;
        }
        return null;
    }

    function countTnumText(containerName, needle) {
        const container = findByName(root, containerName);
        return _countTnum(container, needle);
    }

    function _countTnum(item, needle) {
        if (!item) return 0;
        let hits = 0;
        if (item.text === needle) {
            if (!(item.font && item.font.features && item.font.features["tnum"] === 1)) {
                return -1;
            }
            hits += 1;
        }
        const children = item.children || [];
        for (let i = 0; i < children.length; ++i) {
            const sub = _countTnum(children[i], needle);
            if (sub < 0) return -1;
            hits += sub;
        }
        return hits;
    }
%(rim_helpers)s
    Binding { target: backend.pal; property: "glass"; value: "full" }

    Backend {
        id: backend
        objectName: "backend"
        leader: false
        tileOrder: root.tileOrder
        hiddenTiles: root.hiddenTiles
        onTileLayoutRequested: (order, hidden) => {
            root.tileOrder = order;
            root.hiddenTiles = hidden;
        }
    }

    FusionMetrics { id: topMetrics }

    TopBar {
        id: topBar
        objectName: "topBar"
        width: root.width
        height: 36
        backend: backend
        metrics: topMetrics
    }

    PopupContent {
        id: popup
        objectName: "popupContent"
        y: 40
        width: root.width
        height: 720
        backend: backend
        outerWidth: root.width
        maxOuterHeight: 720
        open: true
    }
}
"""


def run_factor(stage_home, factor):
    import dbus
    from PySide6.QtCore import QMetaObject, QObject, QPoint, QPointF, Qt, QUrl, Q_RETURN_ARG, Q_ARG, Slot
    from PySide6.QtGui import QGuiApplication
    from PySide6.QtQml import QQmlExpression, qmlContext
    from PySide6.QtQuick import QQuickItem, QQuickView
    from PySide6.QtTest import QTest

    bus = dbus.SessionBus()
    if bus.name_has_owner("org.freedesktop.Notifications") or bus.name_has_owner("org.kde.plasmashell"):
        raise SystemExit("Run on a fresh private bus; refusing a live desktop bus")

    ui = Path(stage_home).resolve() / ".local/share/plasma/plasmoids/org.plasmafusion.quicksettings/contents/ui"
    if not (ui / "components/Motion.qml").exists():
        raise SystemExit(f"Stage quicksettings before running: {ui}")

    checks = 0
    failures = []

    def check(ok, msg):
        nonlocal checks
        checks += 1
        print(("PASS " if ok else "FAIL ") + msg)
        if not ok:
            failures.append(msg)

    if factor == 1:
        qs_pkg = ROOT / "packages/plasmoids/org.plasmafusion.quicksettings"
        common_rim = ROOT / "packages/common/FusionSpecularRim.qml"
        staged_rim = ui / "components/FusionSpecularRim.qml"
        check(not (qs_pkg / "contents/ui/components/SpecularRim.qml").exists()
              and not (ui / "components/SpecularRim.qml").exists(),
              "quicksettings removes local SpecularRim.qml in source and stage")
        check(staged_rim.is_file() and filecmp.cmp(common_rim, staged_rim, shallow=False),
              "staged quicksettings FusionSpecularRim.qml matches canonical packages/common/FusionSpecularRim.qml")
        stale_refs = []
        for qml_file in sorted((qs_pkg / "contents").rglob("*.qml")):
            txt = qml_file.read_text(encoding="utf-8")
            if re.search(r"(?<!Fusion)\bSpecularRim\b", txt):
                stale_refs.append(str(qml_file.relative_to(qs_pkg)))
        check(not stale_refs, f"quicksettings source has zero stale SpecularRim references ({stale_refs})")

    def items(item: QQuickItem):
        yield item
        for ch in item.childItems():
            yield from items(ch)

    def find_name(root, name):
        return root.findChild(QQuickItem, name)

    def evaluated(item, expr):
        ctx = qmlContext(item)
        val, undef = QQmlExpression(ctx, item, expr).evaluate()
        return None if undef else val

    def js_call(item, method, *args):
        qargs = [Q_ARG("QVariant", a) for a in args]
        val = QMetaObject.invokeMethod(item, method, Q_RETURN_ARG("QVariant"), *qargs)
        return val.toVariant() if hasattr(val, "toVariant") else val

    def pt_center(item):
        p = item.mapToScene(QPointF(item.width() / 2, item.height() / 2))
        return QPoint(round(p.x()), round(p.y()))

    class Context(QObject):
        @staticmethod
        def fill(text, args):
            for idx, a in enumerate(args, 1):
                text = text.replace("%" + str(idx), str(a))
            return text

        @Slot(str, result=str)
        @Slot(str, "QVariant", result=str)
        def i18n(self, text, *args):
            return self.fill(text, args)

        @Slot(str, str, result=str)
        @Slot(str, str, "QVariant", result=str)
        def i18nd(self, _domain, text, *args):
            return self.fill(text, args)

        @Slot(str, str, result=str)
        @Slot(str, str, "QVariant", result=str)
        @Slot(str, str, "QVariant", "QVariant", result=str)
        def i18nc(self, _ctx, text, *args):
            return self.fill(text, args)

        @Slot(str, str, str, result=str)
        @Slot(str, str, str, "QVariant", result=str)
        def i18ndc(self, _domain, _ctx, text, *args):
            return self.fill(text, args)

        @Slot(str, str, str, "QVariant", result=str)
        def i18ncp(self, _ctx, singular, plural, count, *args):
            return self.fill(singular if count == 1 else plural, (count,) + args)

    app = QGuiApplication(sys.argv[:1])
    _keep = app
    context = Context()
    qml_warnings = []

    def load_qml(qml_text):
        tmp = tempfile.NamedTemporaryFile("w", suffix=".qml", delete=False)
        tmp.write(qml_text % {"ui": ui.as_uri(), "rim_helpers": RIM_HELPERS})
        tmp.close()
        view = QQuickView()
        view.engine().warnings.connect(lambda errs: qml_warnings.extend(e.toString() for e in errs))
        view.rootContext().setContextObject(context)
        view.setSource(QUrl.fromLocalFile(tmp.name))
        os.unlink(tmp.name)
        if view.status() == QQuickView.Error:
            raise SystemExit("QML load error: " + "; ".join(e.toString() for e in view.errors()))
        root = view.rootObject()
        view.resize(round(root.width()), round(root.height()))
        view.show()
        QTest.qWait(80)
        return view, root

    # ---- 1. Controls, Palette & Surfaces ----
    view, root = load_qml(CONTROLS_HARNESS)
    k_long = root.property("kirigamiLong")
    check((factor == 0 and k_long == 1) or (factor == 1 and k_long > 1),
          f"factor {factor}: Kirigami.Units.longDuration={k_long}")

    pal = root.findChild(QObject, "testPal")
    bright_pal = root.findChild(QObject, "brightPal")
    sky_pal = root.findChild(QObject, "skyPal")

    check(pal is not None and pal.property("glass") == "full",
          f"factor {factor}: FusionPalette exposes glass property")
    check(evaluated(pal, "typeof rimColor === 'function'") is True,
          f"factor {factor}: FusionPalette provides rimColor()")
    check(pal.property("secondary") is not None and pal.property("mutedText") is not None,
          f"factor {factor}: FusionPalette provides secondary and mutedText")
    check(str(pal.property("secondary").name()).lower() == "#454d63"
          and str(pal.property("tertiary").name()).lower() == "#454d63",
          f"factor {factor}: Light secondary/tertiary raised to #454d63 "
          f"(got {pal.property('secondary').name()}/{pal.property('tertiary').name()})")

    # Default sapphire gradient and bright custom accent clamping >= 4.5:1 against accentText
    for p_obj, label in ((pal, "default blue"), (bright_pal, "amber #f2a65a"), (sky_pal, "sky #5b9dff")):
        p_top = p_obj.property("primaryTop")
        p_bot = p_obj.property("primaryBottom")
        h_top = p_obj.property("primaryHoverTop")
        h_bot = p_obj.property("primaryHoverBottom")
        p_prs = p_obj.property("primaryPress")
        ok_props = all(c is not None for c in (p_top, p_bot, h_top, h_bot, p_prs))
        check(ok_props, f"factor {factor}: FusionPalette ({label}) exposes primaryStops")
        if ok_props:
            fg = p_obj.property("accentText").name()
            for role_name, col in (("primaryTop", p_top), ("primaryBottom", p_bot),
                                   ("primaryHoverTop", h_top), ("primaryHoverBottom", h_bot),
                                   ("primaryPress", p_prs)):
                ratio = contrast_ratio(col.name(), fg)
                check(ratio >= 4.5, f"factor {factor}: {label} {role_name} ({col.name()}) vs {fg} = {ratio:.2f} >= 4.5")
    if pal.property("primaryTop") is not None and pal.property("primaryBottom") is not None:
        check(pal.property("primaryTop").name().lower() == "#3271df"
              and pal.property("primaryBottom").name().lower() == "#2864cc",
              f"factor {factor}: default sapphire stops are #3271df -> #2864cc")

    # Light Tile: rest gradient above #e6e9f1, WCAG contrast >= 4.5:1, specular rim, press scale, tnum
    light_tile = find_name(root, "lightTile")
    tile_stops = js_call(root, "findGradStops", "lightTile")
    old_lum = rel_lum("#e6e9f1")
    check(tile_stops is not None, f"factor {factor}: Light Tile renders vertical gradient surface")
    if tile_stops:
        t_lum = rel_lum(tile_stops["top"])
        b_lum = rel_lum(tile_stops["bottom"])
        cr_text = contrast_ratio(pal.property("text").name(), tile_stops["bottom"])
        cr_sub = contrast_ratio(pal.property("secondary").name(), tile_stops["bottom"])
        check(t_lum > old_lum and b_lum > old_lum,
              f"factor {factor}: Light Tile rest stops luminance ({t_lum:.3f}/{b_lum:.3f}) > #E6E9F1 ({old_lum:.3f})")
        check(cr_text >= 4.5 and cr_sub >= 4.5,
              f"factor {factor}: Light Tile text ({cr_text:.2f}) & subtitle ({cr_sub:.2f}) >= 4.5:1")

    rims_rest = js_call(root, "countVisibleRims", "lightTile")
    check(rims_rest >= 1, f"factor {factor}: Tile has clipped top specular rim at rest (count={rims_rest})")
    check(bool(js_call(root, "hasTnumForText", "lightTile", "75%", True)),
          f"factor {factor}: Tile subtitle uses tabular numerals (tnum=1)")

    # Press Tile body -> scale compression and rim hidden; release -> restored
    tile_center = QPoint(round(light_tile.x() + 45), round(light_tile.y() + 32))
    QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, tile_center)
    QTest.qWait(120 if factor == 1 else 20)
    check(light_tile.scale() < 0.99, f"factor {factor}: Tile compresses on press (scale={light_tile.scale():.3f})")
    rims_pressed = js_call(root, "countVisibleRims", "lightTile")
    check(rims_pressed == 0, f"factor {factor}: Tile specular rim hides on press (count={rims_pressed})")
    QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, tile_center)
    QTest.qWait(140 if factor == 1 else 20)
    check(abs(light_tile.scale() - 1.0) < 0.005, f"factor {factor}: Tile restores scale 1.0 after release")

    # TextButton: Light secondary stops, primary stops, rim, press compression
    sec_btn = find_name(root, "secondaryBtn")
    pri_btn = find_name(root, "primaryBtn")
    sec_stops = js_call(root, "findGradStops", "secondaryBtn")
    pri_stops = js_call(root, "findGradStops", "primaryBtn")
    check(sec_stops is not None and rel_lum(sec_stops["bottom"]) > old_lum,
          f"factor {factor}: Light TextButton renders elevated gradient above #E6E9F1 ({sec_stops})")
    check(pri_stops is not None and pri_stops["top"].lower() == "#3271df"
          and pri_stops["bottom"].lower() == "#2864cc",
          f"factor {factor}: Primary TextButton renders sapphire gradient ({pri_stops})")
    check(js_call(root, "countVisibleRims", "secondaryBtn") >= 1
          and js_call(root, "countVisibleRims", "primaryBtn") >= 1,
          f"factor {factor}: TextButton shows specular rim at rest")
    QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, pt_center(pri_btn))
    QTest.qWait(120 if factor == 1 else 20)
    check(pri_btn.scale() < 0.99, f"factor {factor}: TextButton compresses on press (scale={pri_btn.scale():.3f})")
    QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, pt_center(pri_btn))
    QTest.qWait(140 if factor == 1 else 20)
    check(abs(pri_btn.scale() - 1.0) < 0.005, f"factor {factor}: TextButton restores scale 1.0 on release")

    # IconButton: specular rim + press scale compression
    icon_btn = find_name(root, "iconBtn")
    check(js_call(root, "countVisibleRims", "iconBtn") >= 1,
          f"factor {factor}: IconButton shows specular rim at rest")
    QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, pt_center(icon_btn))
    QTest.qWait(120 if factor == 1 else 20)
    check(icon_btn.scale() < 0.99, f"factor {factor}: IconButton compresses on press (scale={icon_btn.scale():.3f})")
    QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, pt_center(icon_btn))
    QTest.qWait(140 if factor == 1 else 20)
    check(abs(icon_btn.scale() - 1.0) < 0.005, f"factor {factor}: IconButton restores scale 1.0")

    # FusionSwitch: horizontal thumb stretch on press (+4 px), circular on release
    sw = find_name(root, "fusionSwitch")
    thumb = find_name(sw, "switch-thumb")
    check(thumb is not None, f"factor {factor}: FusionSwitch indicator contains white thumb")
    if thumb is not None:
        w_rest = thumb.width()
        h_rest = thumb.height()
        check(abs(w_rest - h_rest) < 0.5, f"factor {factor}: FusionSwitch thumb is circular at rest ({w_rest}x{h_rest})")
        QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, pt_center(sw))
        QTest.qWait(120 if factor == 1 else 10)
        check(thumb.width() >= thumb.height() + 3.5,
              f"factor {factor}: FusionSwitch thumb stretches horizontally on press ({thumb.width():.1f}x{thumb.height():.1f})")
        QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, pt_center(sw))
        QTest.qWait(220 if factor == 1 else 10)
        check(sw.property("checked") is True and abs(thumb.width() - thumb.height()) < 0.5,
              f"factor {factor}: FusionSwitch toggles and returns circular ({thumb.width():.1f}x{thumb.height():.1f})")

    # SheetSwitch: specular rim + press scale compression
    sheet_sw = find_name(root, "sheetSwitch")
    check(js_call(root, "countVisibleRims", "sheetSwitch") >= 1,
          f"factor {factor}: SheetSwitch has top specular rim")
    seg_pt = QPoint(round(sheet_sw.x() + 190), round(sheet_sw.y() + 22))
    QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, seg_pt)
    QTest.qWait(120 if factor == 1 else 10)
    check(sheet_sw.scale() < 0.99, f"factor {factor}: SheetSwitch compresses on press (scale={sheet_sw.scale():.3f})")
    QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, seg_pt)
    QTest.qWait(180 if factor == 1 else 10)
    check(abs(sheet_sw.scale() - 1.0) < 0.005, f"factor {factor}: SheetSwitch restores scale 1.0")

    # FusionSlider: knob hover expansion, press shrink, discrete step vs drag
    slider = find_name(root, "fusionSlider")
    handle = slider.property("handle")
    knob = find_name(slider, "slider-knob")
    check(knob is not None, f"factor {factor}: FusionSlider handle exposes knob")
    if knob is not None:
        QTest.mouseMove(view, pt_center(handle))
        QTest.qWait(130 if factor == 1 else 10)
        check(knob.scale() > 1.02, f"factor {factor}: FusionSlider knob grows on hover (scale={knob.scale():.3f})")
        QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, pt_center(handle))
        QTest.qWait(120 if factor == 1 else 10)
        check(knob.scale() < 0.99, f"factor {factor}: FusionSlider knob compresses on press (scale={knob.scale():.3f})")
        QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, pt_center(handle))
        QTest.qWait(140 if factor == 1 else 10)
    QMetaObject.invokeMethod(slider, "step", Q_ARG(float, 0.1))
    QTest.qWait(40)
    check(abs(slider.property("value") - 0.6) < 0.02,
          f"factor {factor}: FusionSlider step() adjusts value cleanly (val={slider.property('value'):.2f})")

    # NotificationCard: Light luminous surface, specular rim, tabular % and timeLabel
    card_stops = js_call(root, "findGradStops", "jobCard")
    check(card_stops is not None and rel_lum(card_stops["bottom"]) > old_lum,
          f"factor {factor}: Light NotificationCard renders elevated surface > #E6E9F1 ({card_stops})")
    check(js_call(root, "countVisibleRims", "jobCard") >= 1,
          f"factor {factor}: NotificationCard in sheet renders top specular rim")
    check(bool(js_call(root, "hasTnumForText", "jobCard", "42%", True)),
          f"factor {factor}: NotificationCard job percentage uses tabular numerals (tnum=1)")
    check(bool(js_call(root, "hasTnumForText", "jobCard", "min ago", False)),
          f"factor {factor}: NotificationCard timestamp uses tabular numerals (tnum=1)")

    # NotificationEntry default (as NotificationList instantiates it): Light elevated #ffffff -> #f4f6fc
    entry_stops = js_call(root, "cardGradStops", "notifEntry")
    check(entry_stops is not None and entry_stops["top"].lower() == "#ffffff"
          and entry_stops["bottom"].lower() == "#f4f6fc",
          f"factor {factor}: NotificationEntry in Light sheet resolves to #ffffff -> #f4f6fc ({entry_stops})")

    # Transparent TextButton press must not render button-press-inset or rim
    trans_btn = find_name(root, "transparentBtn")
    QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, pt_center(trans_btn))
    QTest.qWait(120 if factor == 1 else 20)
    inset_op = js_call(root, "pressInsetOpacity", "transparentBtn")
    check(trans_btn.scale() < 0.99 and js_call(root, "countVisibleRims", "transparentBtn") == 0
          and inset_op is not None and float(inset_op) <= 0.01,
          f"factor {factor}: Transparent TextButton paints zero rim or press inset when pressed (scale={trans_btn.scale():.3f}, insetOp={inset_op})")
    QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, pt_center(trans_btn))
    QTest.qWait(80 if factor == 1 else 10)

    # Dimmed bar FusionSlider: slider-bar-rim is parented to fill bar and inherits 0.5 dimmed opacity
    bar_info = js_call(root, "checkDimBarRim", "dimBarSlider")
    check(bool(bar_info and bar_info["ok"]),
          f"factor {factor}: slider-bar-rim lives inside dimmed fill bar ({bar_info})")

    # Canonical FusionSpecularRim containment & inset checks across bordered/borderless/circular controls
    for cname, rname, expected_border, label in (
        ("lightTile", "specular-rim", 1, "Light unchecked Tile specular-rim"),
        ("brightCheckedTile", "specular-rim", 0, "Checked Tile specular-rim"),
        ("secondaryBtn", "button-rim", 1, "Secondary TextButton button-rim"),
        ("primaryBtn", "button-rim", 0, "Primary TextButton button-rim"),
        ("iconBtn", "icon-button-rim", 1, "Circular IconButton icon-button-rim"),
        ("fusionSwitch", "switch-rim", 1, "Checked FusionSwitch switch-rim" if sw.property("checked") else "Unchecked FusionSwitch switch-rim"),
        ("sheetSwitch", "sheet-switch-rim", 1, "SheetSwitch outer sheet-switch-rim"),
        ("sheetSwitch", "sheet-switch-pill-rim", 1, "Light SheetSwitch active pill rim"),
        ("dimBarSlider", "slider-bar-rim", 0, "Borderless FusionSlider tablet bar rim"),
        ("jobCard", "notification-card-rim", 1, "NotificationCard notification-card-rim"),
    ):
        if cname == "fusionSwitch":
            expected_border = 0 if sw.property("checked") else 1
        rinfo = js_call(root, "inspectRim", cname, rname, expected_border)
        check(bool(rinfo and rinfo["inside"]),
              f"factor {factor}: {label} uses FusionSpecularRim with inset={expected_border} inside bounds ({rinfo})")
        if cname == "iconBtn":
            arcs = (rinfo or {}).get("path", "").split("A ")
            check(len(arcs) >= 3 and " L " not in arcs[1],
                  f"factor {factor}: circular IconButton uses flatTop circle guard without degenerate L ({arcs[1] if len(arcs) > 1 else ''})")

    # Press inset on bordered Tile & TextButton must also stay inside 1 px border; unchecked FusionSwitch = inset 1
    QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, tile_center)
    QTest.qWait(120 if factor == 1 else 20)
    tile_press_info = js_call(root, "inspectRim", "lightTile", "press-inset", 1)
    check(bool(tile_press_info and tile_press_info["inside"]),
          f"factor {factor}: Light Tile press-inset stays inside 1 px border ({tile_press_info})")
    QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, tile_center)
    QTest.qWait(140 if factor == 1 else 20)

    QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, pt_center(sec_btn))
    QTest.qWait(120 if factor == 1 else 20)
    sec_press_info = js_call(root, "inspectRim", "secondaryBtn", "button-press-inset", 1)
    check(bool(sec_press_info and sec_press_info["inside"]),
          f"factor {factor}: Secondary TextButton button-press-inset stays inside 1 px border ({sec_press_info})")
    QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, pt_center(sec_btn))
    QTest.qWait(140 if factor == 1 else 20)

    QTest.mouseClick(view, Qt.LeftButton, Qt.NoModifier, pt_center(sw))
    QTest.qWait(120 if factor == 1 else 10)
    sw_off_info = js_call(root, "inspectRim", "fusionSwitch", "switch-rim", 1)
    check(bool(sw_off_info and sw_off_info["inside"]),
          f"factor {factor}: Unchecked FusionSwitch switch-rim insets 1 px inside border ({sw_off_info})")

    view.close()

    # ---- 2. PopupContent choreography, TopBar, QuickSettingsMain & Factor=0 snap ----
    pview, proot = load_qml(POPUP_HARNESS)
    popup = find_name(proot, "popupContent")
    backend = proot.findChild(QObject, "backend")
    top_bar = find_name(proot, "topBar")
    check(popup is not None and backend is not None and top_bar is not None,
          f"factor {factor}: TopBar + PopupContent loaded on real Backend")

    main_page = next((i for i in items(popup) if "QuickSettingsMain" in i.metaObject().className()), None)
    page_area = main_page.parentItem() if main_page else None
    loaders = [ch for ch in (page_area.childItems() if page_area else []) if "QQuickLoader" in ch.metaObject().className()]
    clip_loader = loaders[0] if len(loaders) >= 2 else None
    sub_loader = loaders[1] if len(loaders) >= 2 else None
    check(page_area is not None and page_area.clip() is False,
          f"factor {factor}: PopupContent pageArea leaves FocusRing unclipped at rest")
    check(main_page is not None and clip_loader is not None and sub_loader is not None,
          f"factor {factor}: PopupContent exposes mainPage, clipboardPage, subPage loaders")

    # Media seek timestamps on QuickSettingsMain ("0:00" when stopped)
    seek_count = js_call(proot, "countTnumText", "popupContent", "0:00")
    check(seek_count is not None and int(seek_count) >= 2,
          f"factor {factor}: QuickSettingsMain media seek timestamps use tnum=1 (count={seek_count})")

    # TopBar & QuickSettingsMain FusionSpecularRim containment and keyboardButton OSK active rim alpha
    pill_closed = js_call(proot, "inspectRim", "topBar", "topbar-pill-rim", 0)
    check(bool(pill_closed and pill_closed["inside"] and pill_closed["hasArc"]),
          f"factor {factor}: closed TopBar pill rim uses FusionSpecularRim with inset=0 ({pill_closed})")
    top_bar.setProperty("popupOpen", True)
    QTest.qWait(20)
    pill_open = js_call(proot, "inspectRim", "topBar", "topbar-pill-rim", 1)
    check(bool(pill_open and pill_open["inside"] and pill_open["hasArc"]),
          f"factor {factor}: open TopBar pill rim insets 1 px inside pillOpenEdge border ({pill_open})")
    top_bar.setProperty("popupOpen", False)
    QTest.qWait(10)

    started_tp = time.monotonic()
    while backend.property("tabletPolicy") is None and time.monotonic() - started_tp < 2.0:
        QTest.qWait(10)
    tp = backend.property("tabletPolicy")
    check(tp is not None, f"factor {factor}: Backend tabletPolicy loaded for TopBar keyboardButton check")
    if tp is not None:
        top_bar.setProperty("tablet", True)
        tp.setProperty("oskAvailable", True)
        tp.setProperty("oskVisible", False)
        QTest.qWait(20)
        kb_off = js_call(proot, "inspectRim", "topBar", "topbar-keyboard-rim", 0)
        pal_rim_alpha = float(evaluated(top_bar, "pal.controlRimAlpha"))
        check(bool(kb_off and kb_off["inside"] and kb_off["hasArc"] and abs(kb_off["alpha"] - pal_rim_alpha) < 0.02),
              f"factor {factor}: TopBar keyboardButton (oskVisible=false) uses inset=0 and controlRimAlpha ({kb_off})")
        tp.setProperty("oskVisible", True)
        QTest.qWait(20)
        kb_on = js_call(proot, "inspectRim", "topBar", "topbar-keyboard-rim", 0)
        check(bool(kb_on and kb_on["inside"] and kb_on["hasArc"] and abs(kb_on["alpha"] - 0.28) < 0.02),
              f"factor {factor}: TopBar keyboardButton (oskVisible=true) lowers rim alpha to 0.28 ({kb_on})")
        tp.setProperty("oskVisible", False)
        tp.setProperty("oskAvailable", False)
        top_bar.setProperty("tablet", False)
        QTest.qWait(10)

    if main_page is not None:
        for rname, label in (("battery-chip-rim", "QuickSettingsMain batteryChip"),
                             ("media-card-rim", "QuickSettingsMain mediaCard")):
            info = js_call(proot, "inspectRim", "popupContent", rname, 1)
            check(bool(info and info["inside"]),
                  f"factor {factor}: {label} {rname} uses FusionSpecularRim with inset=1 ({info})")

    if main_page and page_area and sub_loader and clip_loader:
        # Initial state clean
        check(main_page.isVisible() and abs(main_page.opacity() - 1.0) < 0.01
              and abs(main_page.mapToItem(page_area, QPointF(0, 0)).x()) < 0.5,
              f"factor {factor}: PopupContent initial mainPage centered and opaque")

        backend.setProperty("page", "wifi")
        if factor == 0:
            # Must settle synchronously with ZERO wait
            dx_sub = sub_loader.mapToItem(page_area, QPointF(0, 0)).x()
            check(sub_loader.isVisible() and abs(sub_loader.opacity() - 1.0) < 0.01 and abs(dx_sub) < 0.5
                  and not main_page.isVisible() and page_area.clip() is False,
                  f"factor 0: pushing wifi snaps synchronously (dx={dx_sub:.2f}, subVis={sub_loader.isVisible()}, mainVis={main_page.isVisible()})")
        else:
            QTest.qWait(35)
            dx_sub = sub_loader.mapToItem(page_area, QPointF(0, 0)).x()
            dx_main = main_page.mapToItem(page_area, QPointF(0, 0)).x()
            check(sub_loader.isVisible() and main_page.isVisible() and (abs(dx_sub) > 0.5 or abs(dx_main) > 0.5)
                  and page_area.clip() is True,
                  f"factor 1: push transition clips and slides outgoing mainPage ({dx_main:.1f}px) and incoming subPage ({dx_sub:.1f}px)")
            QTest.qWait(320)
            dx_sub_done = sub_loader.mapToItem(page_area, QPointF(0, 0)).x()
            check(sub_loader.isVisible() and abs(sub_loader.opacity() - 1.0) < 0.01 and abs(dx_sub_done) < 0.5
                  and not main_page.isVisible() and page_area.clip() is False,
                  f"factor 1: push transition settles cleanly (dx={dx_sub_done:.2f}, mainVis={main_page.isVisible()})")

        # Open clipboard and ensure pre-kept loader survives returning to main
        backend.setProperty("page", "clipboard")
        if factor == 0:
            dx_clip = clip_loader.mapToItem(page_area, QPointF(0, 0)).x()
            check(clip_loader.property("active") is True and clip_loader.isVisible()
                  and abs(clip_loader.opacity() - 1.0) < 0.01 and abs(dx_clip) < 0.5
                  and not sub_loader.isVisible(),
                  f"factor 0: clipboard switch snaps synchronously (dx={dx_clip:.2f})")
        else:
            QTest.qWait(350)
            check(clip_loader.property("active") is True and clip_loader.isVisible()
                  and abs(clip_loader.mapToItem(page_area, QPointF(0, 0)).x()) < 0.5,
                  "factor 1: clipboard page activates and settles centered")

        backend.setProperty("page", "main")
        if factor == 0:
            dx_main_back = main_page.mapToItem(page_area, QPointF(0, 0)).x()
            check(main_page.isVisible() and abs(main_page.opacity() - 1.0) < 0.01 and abs(dx_main_back) < 0.5
                  and not clip_loader.isVisible() and clip_loader.property("active") is True,
                  "factor 0: return to main settles synchronously and preserves kept clipboardPage")
        else:
            QTest.qWait(35)
            dx_main_back = main_page.mapToItem(page_area, QPointF(0, 0)).x()
            dx_clip_out = clip_loader.mapToItem(page_area, QPointF(0, 0)).x()
            check(main_page.isVisible() and clip_loader.isVisible() and (dx_main_back < -0.5 or dx_clip_out > 0.5),
                  f"factor 1: pop back slides left-to-right (main={dx_main_back:.1f}px, clip={dx_clip_out:.1f}px)")
            QTest.qWait(320)
            check(main_page.isVisible() and abs(main_page.mapToItem(page_area, QPointF(0, 0)).x()) < 0.5
                  and not clip_loader.isVisible() and clip_loader.property("active") is True,
                  "factor 1: pop back settles centered and keeps clipboardPage active")

    # The Quiet Session entry is below the entire tile grid. The controls on the next page
    # start at the top even when the grid was scrolled to its last row.
    popup.setProperty("maxOuterHeight", 200.0)
    popup.setHeight(200)
    backend.setProperty("popupOpen", True)
    main_page.setProperty("dndChoicesOpen", True)
    QTest.qWait(150)
    scroller = find_name(popup, "sheetScroller")
    entry = find_name(main_page, "open-quiet-session")
    pview.requestActivate()
    QTest.qWait(50)
    check(entry.isVisible() and entry.isEnabled(), "The populated grid exposes the Quiet Session entry")
    entry.forceActiveFocus(Qt.TabFocusReason)
    QTest.qWait(50)
    check(entry.mapToItem(scroller, QPointF(0, entry.height())).y() <= scroller.height() + 0.5,
          "Tab brings the Quiet Session entry into a short panel")
    scroller.setProperty("contentY", scroller.property("contentHeight") - scroller.height())
    QTest.keyClick(pview, Qt.Key_Return)
    QTest.qWait(400)
    check(backend.property("page") == "quiet-session" and scroller.property("contentY") < 1,
          "Opening Quiet Session resets the grid's scroll offset")
    check(pview.activeFocusItem() and pview.activeFocusItem().property("visualFocus"),
          "Keyboard entry shows a focus ring on the new page")
    evaluated(proot, 'root.findByName(popup, "quiet-0").forceActiveFocus(Qt.TabFocusReason)')
    QTest.qWait(50)
    last = pview.activeFocusItem()
    check(last and last.objectName() == "quiet-0"
          and last.mapToItem(scroller, QPointF(0, last.height())).y() <= scroller.height() + 0.5,
          "The last duration scrolls into the short viewport")
    pview.close()

    # ---- 3. Desktop Cards (weathercard, calendarcard, systemcard) ----
    stage_plasmoids = Path(stage_home).resolve() / ".local/share/plasma/plasmoids"
    card_ids = ("org.plasmafusion.weathercard", "org.plasmafusion.calendarcard", "org.plasmafusion.systemcard")
    pal_bytes = [(stage_plasmoids / cid / "contents/ui/CardPalette.qml").read_bytes() for cid in card_ids]
    check(len(set(pal_bytes)) == 1, f"factor {factor}: staged CardPalette.qml byte-identical across all 3 cards")

    card_ui = stage_plasmoids / "org.plasmafusion.weathercard/contents/ui"

    card_probe_qml = f"""
import QtQuick
import org.kde.kirigami as Kirigami
import "{card_ui.as_uri()}"
Item {{
    width: 300
    height: 120
    Kirigami.Theme.inherit: false
    Kirigami.Theme.backgroundColor: "#f4f6fc"
    Kirigami.Theme.highlightColor: "#2f6fdf"
    Kirigami.Theme.textColor: "#141827"
    CardPalette {{ id: cpLight; objectName: "cpLight" }}
    Item {{
        Kirigami.Theme.inherit: false
        Kirigami.Theme.backgroundColor: "#f4f6fc"
        Kirigami.Theme.highlightColor: "#f2a65a"
        Kirigami.Theme.textColor: "#141827"
        CardPalette {{ id: cpAmber; objectName: "cpAmber" }}
    }}
    Item {{
        Kirigami.Theme.inherit: false
        Kirigami.Theme.backgroundColor: "#141827"
        Kirigami.Theme.highlightColor: "#2f6fdf"
        Kirigami.Theme.textColor: "#e8ebf4"
        CardPalette {{ id: cpDark; objectName: "cpDark" }}
    }}
    FusionMetrics {{ id: cardMetrics }}
    CardText {{
        id: ctTab
        objectName: "ctTab"
        pal: cpLight
        metrics: cardMetrics
        tabular: true
        text: "42%%"
        readonly property bool tnumOn: !!(font.features && font.features["tnum"] === 1)
    }}
    readonly property bool tabTnumOn: ctTab.tnumOn
    readonly property bool hasMotion: cpLight.motion !== null
                                   && cpLight.motion.animate === ({factor} === 1)
                                   && cpLight.motion.standardCurve.length === 6
}}
"""
    card_view, card_root = load_qml(card_probe_qml)
    check(card_root is not None, f"factor {factor}: CardPalette + CardText probe loads cleanly")
    if card_root is not None:
        cp_obj = card_root.findChild(QObject, "cpLight")
        cp_amber = card_root.findChild(QObject, "cpAmber")
        check(cp_obj.property("dark") is False, f"factor {factor}: CardPalette detects Light polarity (#f4f6fc)")
        check(str(cp_obj.property("label").name()).lower() == "#454d63"
              and str(cp_obj.property("tertiary").name()).lower() == "#454d63",
              f"factor {factor}: CardPalette Light label/tertiary = #454d63 "
              f"(got {cp_obj.property('label').name()}/{cp_obj.property('tertiary').name()})")
        check(cp_obj.property("glass") is not None and card_root.property("hasMotion") is True
              and cp_obj.property("accentTop") is not None and cp_obj.property("accentBottom") is not None,
              f"factor {factor}: CardPalette exposes glass, motion, accentTop, accentBottom")
        # Contrast of all 5 text roles over frosted rgba(255,255,255,0.62) on Dusk Ridge swatches
        for ridge_name, ridge_hex in (("sky", "#5a7fd6"), ("snow", "#eef2fa"), ("horizon", "#f2a65a")):
            card_bg = over("#ffffff", 0.62, ridge_hex)
            for role in ("text", "day", "body", "label", "tertiary"):
                fg_hex = cp_obj.property(role).name()
                cr = contrast_ratio(fg_hex, card_bg)
                check(cr >= 4.5, f"factor {factor}: Light CardPalette.{role} ({fg_hex}) on {ridge_name} = {cr:.2f} >= 4.5")
        for stop_prop in ("accentTop", "accentBottom"):
            stop_col = cp_amber.property(stop_prop)
            if stop_col is not None:
                cr = contrast_ratio(stop_col.name(), "#ffffff")
                check(cr >= 4.5, f"factor {factor}: CardPalette amber {stop_prop} ({stop_col.name()}) vs #ffffff = {cr:.2f} >= 4.5")
        check(card_root.property("tabTnumOn") is True,
              f"factor {factor}: CardText tabular:true sets tnum=1 (got {card_root.property('tabTnumOn')!r})")

        cp_dark = card_root.findChild(QObject, "cpDark")
        check(cp_dark is not None and cp_dark.property("dark") is True,
              f"factor {factor}: CardPalette detects Dark polarity (#141827)")
        if cp_dark is not None:
            for polarity, pal_obj, expected_rims in (
                ("Light", cp_obj, (0.92, 0.84, 0.75)),
                ("Dark", cp_dark, (0.22, 0.18, 0.14)),
            ):
                tracks = []
                rims = []
                borders = []
                surface_rims = []
                for tier in ("full", "reduced", "solid"):
                    pal_obj.setProperty("glass", tier)
                    tracks.append(float(pal_obj.property("meterTrack").alphaF()))
                    rims.append(float(pal_obj.property("barRim").alphaF()))
                    borders.append(float(pal_obj.property("borderSubtle").alphaF()))
                    surface_rims.append(float(pal_obj.property("surfaceRimAlpha")))
                check(tracks[0] < tracks[1] < tracks[2],
                      f"factor {factor}: {polarity} CardPalette.meterTrack alpha rises across full/reduced/solid ({tracks})")
                check(rims[0] > rims[1] > rims[2],
                      f"factor {factor}: {polarity} CardPalette.barRim alpha steps down across full/reduced/solid ({rims})")
                check(borders[0] < borders[1] < borders[2],
                      f"factor {factor}: {polarity} CardPalette.borderSubtle alpha rises across full/reduced/solid ({borders})")
                check(all(abs(got - exp) < 0.01 for got, exp in zip(surface_rims, expected_rims)),
                      f"factor {factor}: {polarity} CardPalette.surfaceRimAlpha matches {expected_rims} (got {surface_rims})")
            cp_obj.setProperty("glass", "full")
            cp_dark.setProperty("glass", "full")
    card_view.close()

    # Verify desktop cards wire motion & tabular cleanly
    w_main = (stage_plasmoids / "org.plasmafusion.weathercard/contents/ui/main.qml").read_text()
    c_main = (stage_plasmoids / "org.plasmafusion.calendarcard/contents/ui/main.qml").read_text()
    s_main = (stage_plasmoids / "org.plasmafusion.systemcard/contents/ui/main.qml").read_text()
    check("tabular: true" in w_main, f"factor {factor}: weathercard sets tabular: true on numeric CardText")
    check("tabular: true" in c_main and "accentTop" in c_main,
          f"factor {factor}: calendarcard uses tabular: true and contrast-safe accent stops")
    check("Plasmoid.configuration.glass" in s_main and "cardPalette.meterTrack" in s_main
          and "cardPalette.barRim" in s_main and "cardPalette.motion" in s_main
          and "Easing.OutCubic" not in s_main and "Kirigami.Units.longDuration" not in s_main,
          f"factor {factor}: systemcard binds glass tiers, meterTrack/barRim, and cardPalette.motion")

    # backdrop_glass_test must pass on both quicksettings and systemcard
    bg_test = ROOT / "packages/common/tests/backdrop_glass_test.py"
    bg_proc = subprocess.run(
        [sys.executable, str(bg_test),
         str(ROOT / "packages/plasmoids/org.plasmafusion.quicksettings"),
         str(ROOT / "packages/plasmoids/org.plasmafusion.systemcard")],
        capture_output=True, text=True, check=False,
    )
    check(bg_proc.returncode == 0,
          f"factor {factor}: backdrop_glass_test passes for quicksettings & systemcard ({bg_proc.stderr.strip()})")

    filtered_warnings = [w for w in qml_warnings if 'module "org.kde.kdeconnect" is not installed' not in w]
    check(not filtered_warnings, f"factor {factor}: zero QML runtime warnings (got {filtered_warnings!r})")
    print(f"Luxury motion (factor {factor}): {checks} checks, {len(failures)} failures")
    return 1 if failures else 0


def run_with_factor(stage_home, factor):
    with tempfile.TemporaryDirectory(prefix=f"pf-luxury-f{factor}-") as home:
        cfg = Path(home) / ".config"
        cfg.mkdir(parents=True)
        (cfg / "kdeglobals").write_text(f"[KDE]\nAnimationDurationFactor={factor}\n", encoding="utf-8")
        env = dict(os.environ)
        for k in ("XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME"):
            env.pop(k, None)
        env["HOME"] = home
        env["XDG_CONFIG_HOME"] = str(cfg)
        env["QT_QUICK_CONTROLS_STYLE"] = "org.kde.desktop"
        proc = subprocess.run(
            [sys.executable, __file__, stage_home, "--factor", str(factor)],
            env=env, check=False,
        )
        return proc.returncode


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("stage", nargs="?", default=str(ROOT / "stage/home"))
    parser.add_argument("--factor", type=int, choices=(0, 1))
    args = parser.parse_args()
    if args.factor is not None:
        return run_factor(args.stage, args.factor)
    rc1 = run_with_factor(args.stage, 1)
    rc0 = run_with_factor(args.stage, 0)
    return 1 if (rc1 != 0 or rc0 != 0) else 0


if __name__ == "__main__":
    sys.exit(main())
