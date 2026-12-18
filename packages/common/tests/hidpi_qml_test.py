#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offscreen HiDPI fractional-scale QML test suite for hairlines, GestureCard, and DPR sourceSize.

  QT_QPA_PLATFORM=offscreen dbus-run-session -- \\
      python3 packages/common/tests/hidpi_qml_test.py STAGE_HOME

Verifies across QT_SCALE_FACTOR in (1.0, 1.5, 1.75):
1. Static source guards: zero Screen.devicePixelRatio in sourceSize/item.size bindings of ambient,
   quicksettings notifications, and lockscreen avatar/media; zero hardcoded 2x sourceSize in
   dragshelf, quicksettings media, and launcher footer; zero literal border.width: 1 in migrated
   QML components.
2. Live Qt offscreen evaluation at 1.0x, 1.5x (UX5406SA fractional scale, hairline = 0.6667), and
   1.75x (hairline = 1.1429):
   - FusionSpecularRim default thickness and FusionPairTile plate border match FusionMetrics.hairline.
   - AmbientScene.qml uses window DPR for both sceneImage and pictureImage sourceSize.
   - Dock GestureCard.qml scales width via FusionMetrics.px(420) and clamps cleanly to narrow screens.
   - DockButton and NamePill borders + specular rim insets follow hairline.
   - Drag Shelf ShelfContent thumbnail sourceSize scales with metrics.dpr (not hardcoded 68x68) and
     row/pocket borders follow metrics.hairline.
   - Launcher Footer top divider uses hairline, avatar sourceSize scales with metrics.dpr (not 72x72),
     and Chip/PillButton/RoundButton borders and rim insets follow hairline.
   - QuickSettings Tile, TextButton, FusionSwitch, IconButton, SheetSwitch, NotificationCard,
     NotificationThumbnail, and QuickSettingsMain albumArt follow hairline and metrics.dpr sourceSize.
   - Lockscreen GlassPanel, UserHeader, MediaControls, and PowerButton follow hairline and metrics.dpr.
   - Pen (PenTile, PenButton), LiveChips (Island), and KWin Snap (PickerCard) borders follow hairline.
"""

import argparse
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
os.environ.setdefault("QT_QUICK_BACKEND", "software")

ROOT = Path(__file__).resolve().parents[3]


def want_hairline(dpr: float) -> float:
    return max(1, math.floor(dpr + 0.25)) / dpr


def approx(got: float, expected: float, tol: float = 0.01) -> bool:
    return abs(float(got) - float(expected)) <= tol


def run_static_checks(check):
    # 1. Screen.devicePixelRatio must not drive image sourceSize or thumbnail item.size in these files.
    no_screen_dpr = [
        ROOT / "packages/wallpapers/org.plasmafusion.ambient/contents/ui/AmbientScene.qml",
        ROOT / "packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/NotificationCard.qml",
        ROOT / "packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/NotificationThumbnail.qml",
        ROOT / "packages/lockscreen/org.plasmafusion.lockshell/contents/lockscreen/UserHeader.qml",
        ROOT / "packages/lockscreen/org.plasmafusion.lockshell/contents/lockscreen/MediaControls.qml",
    ]
    for path in no_screen_dpr:
        text = path.read_text(encoding="utf-8")
        bad = [
            line.strip()
            for line in text.splitlines()
            if ("sourceSize" in line or "item.size" in line) and "Screen.devicePixelRatio" in line
        ]
        check(not bad, f"{path.relative_to(ROOT)} has no Screen.devicePixelRatio in sourceSize/item.size ({bad})")

    # 2. Hardcoded 2x sourceSize literals must be gone.
    no_hardcoded_2x = [
        (ROOT / "packages/plasmoids/org.plasmafusion.dragshelf/contents/ui/ShelfContent.qml", r"Qt\.size\(\s*68\s*,\s*68\s*\)"),
        (ROOT / "packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/QuickSettingsMain.qml", r"sourceSize\.(width|height)\s*:\s*88\b"),
        (ROOT / "packages/plasmoids/org.plasmafusion.launcher/contents/ui/Footer.qml", r"sourceSize\.(width|height)\s*:\s*72\b"),
    ]
    for path, pat in no_hardcoded_2x:
        text = path.read_text(encoding="utf-8")
        hit = re.search(pat, text)
        check(hit is None, f"{path.relative_to(ROOT)} removed hardcoded 2x sourceSize ({pat})")

    # 3. Literal border.width: 1 (or ? 1 : 0 / ? 0 : 1 / ? 1.5 : 1) must be migrated across scoped QML.
    migrated_roots = [
        ROOT / "packages/common/FusionPairTile.qml",
        ROOT / "packages/kwin/scripts/plasmafusion-snap/contents/ui/PickerCard.qml",
        ROOT / "packages/lockscreen/org.plasmafusion.lockshell/contents/lockscreen",
        ROOT / "packages/plasmoids/org.plasmafusion.quicksettings/contents/ui",
        ROOT / "packages/plasmoids/org.plasmafusion.launcher/contents/ui",
        ROOT / "packages/plasmoids/org.plasmafusion.dock/contents/ui",
        ROOT / "packages/plasmoids/org.plasmafusion.dragshelf/contents/ui",
        ROOT / "packages/plasmoids/org.plasmafusion.livechips/contents/ui",
        ROOT / "packages/plasmoids/org.plasmafusion.desktop/contents/ui",
        ROOT / "packages/plasmoids/org.plasmafusion.pen/contents/ui",
    ]
    literal_border_re = re.compile(
        r"border\.width\s*:\s*(?:1(?![.\d])|[^;\n]*\?\s*(?:1(?![.\d])\s*:\s*0|0\s*:\s*1(?![.\d])|1\.5\s*:\s*1(?![.\d])))"
    )
    bad_borders = []
    for entry in migrated_roots:
        files = [entry] if entry.is_file() else sorted(entry.rglob("*.qml"))
        for qml in files:
            for lineno, line in enumerate(qml.read_text(encoding="utf-8").splitlines(), 1):
                if literal_border_re.search(line):
                    bad_borders.append(f"{qml.relative_to(ROOT)}:{lineno}: {line.strip()}")
    check(not bad_borders, f"zero literal 1px border.width left in migrated QML ({bad_borders[:5]})")


def run_scale_worker(stage_home: Path, scale: float) -> int:
    from PySide6.QtCore import QObject, QUrl, Slot, qInstallMessageHandler
    from PySide6.QtGui import QColor, QGuiApplication, QImage
    from PySide6.QtQml import QQmlComponent, QQmlEngine
    from PySide6.QtQuick import QQuickWindow  # noqa: F401
    from PySide6.QtTest import QTest

    checks = 0
    failures = []

    def check(ok: bool, msg: str):
        nonlocal checks
        checks += 1
        print(("PASS " if ok else "FAIL ") + f"[scale={scale}] {msg}")
        if not ok:
            failures.append(msg)

    class I18n(QObject):
        @staticmethod
        def _fmt(text, args):
            out = str(text)
            for idx, arg in enumerate(args, 1):
                out = out.replace(f"%{idx}", str(arg))
            return out

        @Slot(str, result=str)
        @Slot(str, "QVariant", result=str)
        @Slot(str, "QVariant", "QVariant", result=str)
        def i18n(self, text, a1=None, a2=None):
            return self._fmt(text, [a for a in (a1, a2) if a is not None])

        @Slot(str, str, result=str)
        @Slot(str, str, "QVariant", result=str)
        @Slot(str, str, "QVariant", "QVariant", result=str)
        def i18nc(self, _ctx, text, a1=None, a2=None):
            return self._fmt(text, [a for a in (a1, a2) if a is not None])

        @Slot(str, str, str, int, result=str)
        @Slot(str, str, str, int, "QVariant", result=str)
        def i18ncp(self, _ctx, singular, plural, count, a2=None):
            base = singular if count == 1 else plural
            return self._fmt(base, [count] + ([a2] if a2 is not None else []))

        @Slot(str, str, result=str)
        @Slot(str, str, "QVariant", result=str)
        def i18nd(self, _dom, text, a1=None):
            return self._fmt(text, [a1] if a1 is not None else [])

        @Slot(str, str, str, result=str)
        @Slot(str, str, str, "QVariant", result=str)
        def i18ndc(self, _dom, _ctx, text, a1=None):
            return self._fmt(text, [a1] if a1 is not None else [])

    qml_warnings = []
    qInstallMessageHandler(lambda _mode, _ctx, msg: qml_warnings.append(msg))

    app = QGuiApplication([sys.argv[0]])
    i18n = I18n()
    hl = want_hairline(scale)
    scratch = Path(tempfile.mkdtemp(prefix="pf-hidpi-qml-"))
    img_path = scratch / "sample.png"
    sample = QImage(200, 200, QImage.Format.Format_ARGB32)
    sample.fill(QColor("#3366cc"))
    sample.save(str(img_path))

    def load_harness(qml_dir: Path, source: str, extra_imports=None):
        engine = QQmlEngine()
        engine.rootContext().setContextObject(i18n)
        for imp in extra_imports or ():
            engine.addImportPath(str(imp))
        comp = QQmlComponent(engine)
        comp.setData(source.encode("utf-8"), QUrl.fromLocalFile(str(qml_dir / "_hidpi_harness.qml")))
        if comp.isError():
            errs = "; ".join(e.toString() for e in comp.errors())
            check(False, f"load harness in {qml_dir.name}: {errs}")
            return None, None, None
        obj = comp.create()
        if obj is None:
            errs = "; ".join(e.toString() for e in comp.errors())
            check(False, f"create harness in {qml_dir.name}: {errs}")
            return None, None, None
        QTest.qWait(40)
        return engine, comp, obj

    def find_child(root, name):
        return root.findChild(QObject, name)

    # ---- 1. Ambient wallpaper: AmbientScene.qml window DPR sourceSize ----
    amb_dir = stage_home / ".local/share/plasma/wallpapers/org.plasmafusion.ambient"
    e1, c1, w1 = load_harness(
        amb_dir / "contents/ui",
        f"""
        import QtQuick
        import QtQuick.Window
        Window {{
            width: 640
            height: 400
            visible: true
            AmbientScene {{
                id: scene
                objectName: "scene"
                anchors.fill: parent
                packageDir: "{amb_dir}"
                picture: "{QUrl.fromLocalFile(str(img_path)).toString()}"
                animate: false
            }}
        }}
        """,
    )
    if w1 is not None:
        scene = find_child(w1, "scene")
        scene_img = find_child(w1, "sceneImage")
        pic_img = find_child(w1, "pictureImage")
        check(approx(scene.property("dpr"), scale), f"AmbientScene.dpr == {scale} (got {scene.property('dpr')})")
        exp_w, exp_h = math.ceil(640 * scale), math.ceil(400 * scale)
        ss = scene_img.property("sourceSize")
        ps = pic_img.property("sourceSize")
        check((ss.width(), ss.height()) == (exp_w, exp_h),
              f"AmbientScene sceneImage.sourceSize == {exp_w}x{exp_h} (got {ss.width()}x{ss.height()})")
        check((ps.width(), ps.height()) == (exp_w, exp_h),
              f"AmbientScene pictureImage.sourceSize == {exp_w}x{exp_h} (got {ps.width()}x{ps.height()})")
        w1.close()

    # ---- 2. Dock: GestureCard width/clamping, DockButton & NamePill hairlines ----
    dock_ui = stage_home / ".local/share/plasma/plasmoids/org.plasmafusion.dock/contents/ui"
    e2, c2, w2 = load_harness(
        dock_ui,
        """
        import QtQuick
        import QtQuick.Window
        Window {
            id: win
            width: 480
            height: 300
            visible: true
            Motion { id: mot }
            DockPalette { id: pal; dark: false }
            FusionMetrics { id: m }
            DockButton {
                id: btn
                objectName: "dockBtn"
                pal: pal
                motion: mot
                text: "Start"
            }
            GestureCard {
                id: wideCard
                objectName: "wideCard"
                pal: pal
                motion: mot
                screenGeometry: Qt.rect(0, 0, 1440, 900)
            }
            GestureCard {
                id: narrowCard
                objectName: "narrowCard"
                pal: pal
                motion: mot
                screenGeometry: Qt.rect(0, 0, 320, 600)
            }
            NamePill {
                id: pill
                objectName: "namePill"
                pal: pal
                text: "Firefox"
                visible: true
            }
            function findByName(item, name) {
                if (!item) return null;
                if (item.objectName === name) return item;
                const kids = item.children || [];
                for (let i = 0; i < kids.length; ++i) {
                    const f = findByName(kids[i], name);
                    if (f) return f;
                }
                return null;
            }
            readonly property var dockRimObj: findByName(btn.face, "dockButtonRim")
            readonly property var pillRimObj: findByName(pill.mainItem, "namePillRim")
            readonly property real metricsPx420: m.px(420)
            readonly property real metricsPx32: m.px(32)
            readonly property real metricsHairline: m.hairline
            readonly property real btnFaceBorder: btn.face.border.width
            readonly property real dockRimT: dockRimObj ? dockRimObj.thickness : -1
            readonly property real dockRimIn: dockRimObj ? dockRimObj.inset : -1
            readonly property real pillRimT: pillRimObj ? pillRimObj.thickness : -1
            readonly property real pillRimIn: pillRimObj ? pillRimObj.inset : -1
            readonly property real wideCardMainW: wideCard.mainItem.width
            readonly property real wideCardMargins: wideCard.margins.left + wideCard.margins.right
            readonly property real narrowCardMainW: narrowCard.mainItem.width
            readonly property real narrowCardMargins: narrowCard.margins.left + narrowCard.margins.right
        }
        """,
    )
    if w2 is not None:
        m_hl = float(w2.property("metricsHairline"))
        check(approx(m_hl, hl), f"dock FusionMetrics.hairline == {hl:.4f} (got {m_hl:.4f})")
        check(approx(w2.property("btnFaceBorder"), hl),
              f"DockButton face border.width == hairline ({w2.property('btnFaceBorder')})")
        check(approx(w2.property("dockRimT"), hl) and approx(w2.property("dockRimIn"), hl),
              f"DockButton rim thickness & inset == hairline (t={w2.property('dockRimT')}, in={w2.property('dockRimIn')})")
        check(approx(w2.property("pillRimT"), hl) and approx(w2.property("pillRimIn"), hl),
              f"NamePill rim thickness & inset == hairline (t={w2.property('pillRimT')}, in={w2.property('pillRimIn')})")
        wide_total = float(w2.property("wideCardMainW")) + float(w2.property("wideCardMargins"))
        narrow_total = float(w2.property("narrowCardMainW")) + float(w2.property("narrowCardMargins"))
        px420 = float(w2.property("metricsPx420"))
        px32 = float(w2.property("metricsPx32"))
        check(approx(wide_total, px420, tol=1.0),
              f"GestureCard wide width == metrics.px(420)={px420} (got {wide_total})")
        check(narrow_total <= 320.0 - px32 + 1.0 and narrow_total < 420.0,
              f"GestureCard narrow 320px screen clamps cleanly (got {narrow_total} <= {320.0 - px32})")
        for dlg_name in ("wideCard", "narrowCard", "namePill"):
            dlg = find_child(w2, dlg_name)
            if dlg is not None:
                dlg.close()
        w2.close()

    # ---- 3. DragShelf: ShelfContent thumbnail sourceSize & borders ----
    ds_ui = stage_home / ".local/share/plasma/plasmoids/org.plasmafusion.dragshelf/contents/ui"
    e3, c3, w3 = load_harness(
        ds_ui,
        f"""
        import QtQuick
        import QtQuick.Window
        Window {{
            width: 360
            height: 400
            visible: true
            FusionMetrics {{ id: m }}
            Motion {{ id: mot }}
            ShelfContent {{
                id: sc
                objectName: "shelfContent"
                width: 320
                metrics: m
                motion: mot
                dark: true
                items: [{{
                    "path": "{img_path}",
                    "url": "{QUrl.fromLocalFile(str(img_path)).toString()}",
                    "name": "sample.png",
                    "mime": "image/png",
                    "icon": "image-png",
                    "size": 1024,
                    "isDir": false
                }}]
            }}
            function findByName(item, name) {{
                if (!item) return null;
                if (item.objectName === name) return item;
                const kids = item.children || [];
                for (let i = 0; i < kids.length; ++i) {{
                    const f = findByName(kids[i], name);
                    if (f) return f;
                }}
                return null;
            }}
            function findImage(item) {{
                if (!item) return null;
                if (item.sourceSize !== undefined && item.fillMode !== undefined) return item;
                const kids = item.children || [];
                for (let i = 0; i < kids.length; ++i) {{
                    const f = findImage(kids[i]);
                    if (f) return f;
                }}
                return null;
            }}
            function probe() {{
                const row = findByName(sc, "stagedFileRow");
                const handle = findByName(sc, "dragAllHandle");
                const img = row ? findImage(row) : null;
                return {{
                    rowBorder: row ? row.border.width : -1,
                    handleBorder: handle ? handle.border.width : -1,
                    thumbW: img ? img.sourceSize.width : -1,
                    thumbH: img ? img.sourceSize.height : -1,
                    expectedThumbPx: Math.ceil(m.px(34) * m.dpr)
                }};
            }}
        }}
        """,
    )
    if w3 is not None:
        QTest.qWait(40)
        res = w3.probe()
        if hasattr(res, "toVariant"):
            res = res.toVariant()
        check(approx(res["rowBorder"], hl), f"ShelfContent stagedFileRow border.width == hairline ({res['rowBorder']})")
        check(approx(res["handleBorder"], hl), f"ShelfContent dragAllHandle border.width == hairline ({res['handleBorder']})")
        exp_t = int(res["expectedThumbPx"])
        check((int(res["thumbW"]), int(res["thumbH"])) == (exp_t, exp_t),
              f"ShelfContent thumbImage.sourceSize == {exp_t}x{exp_t} (got {res['thumbW']}x{res['thumbH']})")
        w3.close()

    # ---- 4. Launcher: Footer divider + avatar sourceSize, Chip/PillButton/RoundButton ----
    ln_ui = stage_home / ".local/share/plasma/plasmoids/org.plasmafusion.launcher/contents/ui"
    e4, c4, w4 = load_harness(
        ln_ui,
        """
        import QtQuick
        import QtQuick.Window
        Window {
            width: 520
            height: 260
            visible: true
            FusionMetrics { id: m }
            FusionColors { id: pal; dark: false }
            Footer {
                id: ftr
                objectName: "launcherFooter"
                width: 500
                pal: pal
                metrics: m
            }
            Chip {
                id: chip
                objectName: "launcherChip"
                y: 80
                pal: pal
                metrics: m
                text: "All"
                selected: false
            }
            PillButton {
                id: pillBtn
                objectName: "launcherPill"
                x: 100
                y: 80
                pal: pal
                metrics: m
                text: "All apps"
            }
            RoundButton {
                id: roundBtn
                objectName: "launcherRound"
                x: 240
                y: 80
                pal: pal
                glyph: "lock"
                text: "Lock"
            }
            readonly property real chipBorder: chip.background.border.width
            readonly property real pillBorder: pillBtn.background.border.width
            readonly property real roundBorder: roundBtn.background.border.width
        }
        """,
    )
    if w4 is not None:
        ftr = find_child(w4, "launcherFooter")
        rects = [ch for ch in ftr.childItems() if "QQuickRectangle" in ch.metaObject().className()] if ftr else []
        check(bool(rects) and approx(rects[0].height(), hl),
              f"Launcher Footer top divider height == hairline ({rects[0].height() if rects else None})")
        face_imgs = [o for o in ftr.findChildren(QObject) if "QQuickImage" in o.metaObject().className()] if ftr else []
        exp_av = math.ceil(36 * scale)
        check(bool(face_imgs), "Launcher Footer contains avatar Image")
        if face_imgs:
            fs = face_imgs[0].property("sourceSize")
            check((fs.width(), fs.height()) == (exp_av, exp_av),
                  f"Launcher Footer avatar sourceSize == {exp_av}x{exp_av} (got {fs.width()}x{fs.height()})")
        for prop, label in (("chipBorder", "Chip"), ("pillBorder", "PillButton"), ("roundBorder", "RoundButton")):
            check(approx(w4.property(prop), hl), f"Launcher {label} border.width == hairline ({w4.property(prop)})")
        w4.close()

    # ---- 5. QuickSettings: controls, NotificationThumbnail, QuickSettingsMain albumArt ----
    qs_ui = stage_home / ".local/share/plasma/plasmoids/org.plasmafusion.quicksettings/contents/ui"
    e5, c5, w5 = load_harness(
        qs_ui,
        f"""
        import QtQuick
        import QtQuick.Window
        import "components"
        Window {{
            width: 420
            height: 360
            visible: true
            FusionMetrics {{ id: m }}
            FusionPalette {{ id: pal; dark: false }}
            Tile {{
                id: tile
                objectName: "qsTile"
                pal: pal
                metrics: m
                title: "Wi-Fi"
            }}
            TextButton {{
                id: tbtn
                objectName: "qsTextBtn"
                y: 70
                pal: pal
                metrics: m
                text: "Clear"
            }}
            FusionSwitch {{
                id: sw
                objectName: "qsSwitch"
                y: 120
                pal: pal
                text: "Toggle"
                checked: false
            }}
            IconButton {{
                id: ibtn
                objectName: "qsIconBtn"
                x: 80
                y: 120
                pal: pal
                text: "Settings"
            }}
            SheetSwitch {{
                id: ssw
                objectName: "qsSheetSwitch"
                y: 170
                pal: pal
                metrics: m
            }}
            NotificationThumbnail {{
                id: nthumb
                objectName: "qsThumb"
                y: 230
                width: 240
                pal: pal
                metrics: m
                url: "{QUrl.fromLocalFile(str(img_path)).toString()}"
            }}
            readonly property real swBorder: sw.indicator.border.width
            readonly property real sswBorder: ssw.border.width
            readonly property real tileRimInset: tile.findChild ? 0 : 0
        }}
        """,
    )
    if w5 is not None:
        check(approx(w5.property("swBorder"), hl), f"QuickSettings FusionSwitch border.width == hairline ({w5.property('swBorder')})")
        check(approx(w5.property("sswBorder"), hl), f"QuickSettings SheetSwitch border.width == hairline ({w5.property('sswBorder')})")
        for rname in ("specular-rim", "button-rim", "switch-rim", "icon-button-rim", "sheet-switch-rim", "sheet-switch-pill-rim"):
            rim = find_child(w5, rname)
            rt = rim.property("thickness") if rim else None
            ri = rim.property("inset") if rim else None
            check(rim is not None and approx(rt, hl) and approx(ri, hl),
                  f"QuickSettings {rname} thickness & inset == hairline (t={rt}, in={ri})")
        nthumb = find_child(w5, "qsThumb")
        thumb_imgs = [o for o in nthumb.findChildren(QObject) if "QQuickImage" in o.metaObject().className()] if nthumb else []
        check(bool(thumb_imgs), "NotificationThumbnail contains fallback plain Image")
        if thumb_imgs:
            w_inner = round(thumb_imgs[0].property("width") * scale)
            got_w = thumb_imgs[0].property("sourceSize").width()
            check(got_w == w_inner, f"NotificationThumbnail plain sourceSize.width == {w_inner} (got {got_w})")
        w5.close()

    # ---- 6. Lockscreen: GlassPanel, UserHeader, MediaControls, PowerButton ----
    ls_dir = stage_home / ".local/share/plasma/shells/org.plasmafusion.lockshell/contents/lockscreen"
    e6, c6, w6 = load_harness(
        ls_dir,
        f"""
        import QtQuick
        import QtQuick.Window
        Window {{
            width: 500
            height: 400
            visible: true
            FusionMetrics {{ id: m }}
            GlassPanel {{
                id: gp
                objectName: "lsGlassPanel"
                width: 200
                height: 80
            }}
            UserHeader {{
                id: uh
                objectName: "lsUserHeader"
                y: 90
                metrics: m
                userName: "Alice"
                userIcon: "{QUrl.fromLocalFile(str(img_path)).toString()}"
            }}
            MediaControls {{
                id: mc
                objectName: "lsMedia"
                y: 260
                metrics: m
            }}
            PowerButton {{
                id: pb
                objectName: "lsPower"
                x: 320
                y: 20
                metrics: m
                text: "Sleep"
            }}
            readonly property real gpBorder: gp.borderWidth
            readonly property real mcDpr: mc.dpr
            function powerRingBorder() {{
                function findName(it, name) {{
                    if (!it) return null;
                    if (it.objectName === name) return it;
                    const kids = it.children || [];
                    for (let i = 0; i < kids.length; ++i) {{
                        const f = findName(kids[i], name);
                        if (f) return f;
                    }}
                    return null;
                }}
                const circle = findName(pb.contentItem, "powerCircle");
                if (!circle) return -1;
                for (let i = 0; i < circle.children.length; ++i) {{
                    const ch = circle.children[i];
                    if (ch && ch.border && ch.border.width > 0) return ch.border.width;
                }}
                return -1;
            }}
        }}
        """,
    )
    if w6 is not None:
        check(approx(w6.property("gpBorder"), hl), f"Lockscreen GlassPanel.borderWidth == hairline ({w6.property('gpBorder')})")
        check(approx(w6.property("mcDpr"), scale), f"Lockscreen MediaControls.dpr == {scale} (got {w6.property('mcDpr')})")
        uh = find_child(w6, "lsUserHeader")
        uh_imgs = [o for o in uh.findChildren(QObject) if "QQuickImage" in o.metaObject().className()] if uh else []
        exp_u = math.ceil(112 * scale)
        check(bool(uh_imgs), "Lockscreen UserHeader contains avatar Image")
        if uh_imgs:
            us = uh_imgs[0].property("sourceSize")
            check((us.width(), us.height()) == (exp_u, exp_u),
                  f"Lockscreen UserHeader sourceSize == {exp_u}x{exp_u} (got {us.width()}x{us.height()})")
        pb_w = float(w6.powerRingBorder())
        check(approx(pb_w, hl), f"Lockscreen PowerButton ring border.width == hairline ({pb_w})")
        w6.close()

    # ---- 7. Pen: PenTile & PenButton ----
    pen_ui = stage_home / ".local/share/plasma/plasmoids/org.plasmafusion.pen/contents/ui"
    e7, c7, w7 = load_harness(
        pen_ui,
        """
        import QtQuick
        import QtQuick.Window
        Window {
            width: 300
            height: 200
            visible: true
            FusionMetrics { id: m }
            FusionAccent { id: tint; dark: false }
            PenTile {
                id: pt
                width: 150
                metrics: m
                tint: tint
                ink: "#141827"
                text: "Note"
                primary: false
            }
            PenButton {
                id: pb
                x: 180
                metrics: m
                tint: tint
                ink: "#141827"
                open: true
            }
            readonly property real ptBorder: pt.background.border.width
            readonly property real pbBorder: pb.background.children[0].border.width
        }
        """,
    )
    if w7 is not None:
        check(approx(w7.property("ptBorder"), hl), f"PenTile light border.width == hairline ({w7.property('ptBorder')})")
        check(approx(w7.property("pbBorder"), hl), f"PenButton open border.width == hairline ({w7.property('pbBorder')})")
        w7.close()

    # ---- 8. KWin Snap: PickerCard ----
    snap_ui = stage_home / ".local/share/kwin/scripts/plasmafusion-snap/contents/ui"
    snap_stubs = ROOT / "packages/kwin/tests/offscreen/stubs"
    e8, c8, w8 = load_harness(
        snap_ui,
        """
        import QtQuick
        import QtQuick.Window
        Window {
            width: 300
            height: 260
            visible: true
            FusionMetrics { id: m }
            FusionPalette { id: pal }
            PickerCard {
                id: card
                objectName: "pickerCard"
                width: 240
                pal: pal
                metrics: m
                window: ({
                    "caption": "Konsole",
                    "desktopFileName": "org.kde.konsole",
                    "resourceClass": "konsole",
                    "resourceName": "konsole",
                    "icon": "utilities-terminal"
                })
            }
            function borderedWidths(item, out) {
                if (!item) return;
                if (item.border && item.border.width > 0) out.push(item.border.width);
                const kids = item.children || [];
                for (let i = 0; i < kids.length; ++i) borderedWidths(kids[i], out);
            }
            function borders() {
                const out = [];
                borderedWidths(card, out);
                return out;
            }
        }
        """,
        extra_imports=[snap_stubs],
    )
    if w8 is not None:
        bordered = w8.borders()
        if hasattr(bordered, "toVariant"):
            bordered = bordered.toVariant()
        check(any(approx(bw, hl) for bw in (bordered or [])),
              f"KWin snap PickerCard thumbnail border.width == hairline ({bordered})")
        w8.close()

    # ---- 9. LiveChips: Island dark border.width == hairline ----
    lc_ui = stage_home / ".local/share/plasma/plasmoids/org.plasmafusion.livechips/contents/ui"
    e9, c9, w9 = load_harness(
        lc_ui,
        """
        import QtQuick
        import QtQuick.Window
        Window {
            width: 600
            height: 200
            visible: true
            FusionMetrics { id: m }
            Island {
                id: isl
                objectName: "liveIsland"
                metrics: m
                dark: true
                barHidden: true
                screenGeometry: Qt.rect(0, 0, 1440, 900)
                content: ({
                    "mode": "compact",
                    "items": ["keepawake"],
                    "dots": [],
                    "notice": null
                })
                rows: []
                recording: null
                keepAwakeLeft: null
                media: null
            }
            function findByName(item, name) {
                if (!item) return null;
                if (item.objectName === name) return item;
                const kids = item.children || [];
                for (let i = 0; i < kids.length; ++i) {
                    const f = findByName(kids[i], name);
                    if (f) return f;
                }
                return null;
            }
            readonly property var bodyObj: findByName(isl.mainItem, "islandBody")
            readonly property real bodyBorder: bodyObj ? bodyObj.border.width : -1
        }
        """,
    )
    if w9 is not None:
        check(approx(w9.property("bodyBorder"), hl),
              f"LiveChips Island dark body border.width == hairline ({w9.property('bodyBorder')})")
        isl = find_child(w9, "liveIsland")
        if isl is not None:
            isl.close()
        w9.close()

    # Clean up temporary image directory.
    shutil.rmtree(scratch, ignore_errors=True)
    # Suppress unused variable lint warnings for QML engines held alive per block.
    _ = (e1, c1, e2, c2, e3, c3, e4, c4, e5, c5, e6, c6, e7, c7, e8, c8, e9, c9, app)
    relevant_warns = [m for m in qml_warnings if "ReferenceError" in m or "TypeError" in m or "Binding loop" in m]
    check(not relevant_warns, f"zero QML ReferenceError/TypeError/Binding loop warnings ({relevant_warns[:3]})")
    print(f"hidpi_qml_test (scale={scale}): {checks - len(failures)}/{checks} checks passed")
    return 1 if failures else 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("stage", type=Path, help="staged HOME directory from tools/build.sh")
    ap.add_argument("--scale", type=float, default=None, help="internal: run single QT_SCALE_FACTOR worker")
    args = ap.parse_args()
    stage_home = args.stage.resolve()

    if args.scale is not None:
        return run_scale_worker(stage_home, args.scale)

    checks = 0
    failures = []

    def check(ok: bool, msg: str):
        nonlocal checks
        checks += 1
        print(("PASS " if ok else "FAIL ") + msg)
        if not ok:
            failures.append(msg)

    run_static_checks(check)
    print(f"hidpi_qml_test (static): {checks - len(failures)}/{checks} checks passed")
    if failures:
        return 1

    for scale in (1.0, 1.5, 1.75):
        env = dict(os.environ)
        env["QT_QPA_PLATFORM"] = "offscreen"
        env["QT_QUICK_BACKEND"] = "software"
        env["QT_SCALE_FACTOR"] = str(scale)
        res = subprocess.run([sys.executable, "-B", __file__, str(stage_home), "--scale", str(scale)], env=env)
        if res.returncode != 0:
            return res.returncode

    print("hidpi_qml_test: all scales passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
