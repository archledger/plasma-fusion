#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise calendar selection/keyboard/touch layout, the layout control and its menu in the staged real QML.

QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 calendar_view_test.py STAGE_HOME
"""

import json
import math
import os
from pathlib import Path
import re
import sys
import time

os.environ.setdefault("QT_QUICK_BACKEND", "software")
from PySide6.QtCore import (Property, QDate, QDateTime, QEvent, QObject, QPoint, QPointF, QRectF, QTime, QTimeZone, Qt, QUrl,
                            Slot, qInstallMessageHandler)
from PySide6.QtGui import (QAccessible, QAccessibleActionInterface, QColor, QFontMetricsF, QGuiApplication, QKeyEvent,
                           QWheelEvent)
from PySide6.QtQml import QQmlComponent, QQmlExpression, qmlContext
from PySide6.QtQuick import QQuickItem, QQuickView
from PySide6.QtTest import QTest

# Texts the context gives instead of the source string, for the checks of long translations.
translations = {}


class Context(QObject):
    @Slot(str, result=str)
    def i18n(self, text):
        return text

    @Slot(str, str, result=str)
    @Slot(str, str, str, result=str)
    def i18nc(self, context, text, argument=None):
        text = translations.get(text, text)
        return text if argument is None else text.replace("%1", argument)

    @Slot(str, str, str, int, result=str)
    def i18ncp(self, context, singular, plural, count):
        return (singular if count == 1 else plural).replace("%1", str(count))


class PlasmoidContext(QObject):
    @Property("QVariant", constant=True)
    def containment(self):
        return {"availableScreenRect": QRectF(0, 0, 1440, 900)}


app = QGuiApplication(sys.argv[:1])
view = QQuickView()
context, plasmoid = Context(), PlasmoidContext()
view.rootContext().setContextObject(context)
view.rootContext().setContextProperty("Plasmoid", plasmoid)
now = QDateTime(QDate(2026, 10, 8), QTime(12, 0))
view.setInitialProperties({"now": now, "firstDayOfWeek": 1, "dark": False, "open": False})
source = Path(sys.argv[1]).resolve() / ".local/share/plasma/plasmoids/org.plasmafusion.clockpill/contents/ui/CalendarView.qml"
view.setSource(QUrl.fromLocalFile(str(source)))
if view.status() == QQuickView.Error:
    raise SystemExit("Calendar view failed to load: " + "; ".join(e.toString() for e in view.errors()))
root = view.rootObject()
view.resize(round(root.implicitWidth()), round(root.implicitHeight()))
view.show()
root.forceActiveFocus()
QTest.qWait(100)
checks = 0


def check(condition, message):
    global checks
    assert condition, message
    checks += 1
    print("PASS", message)


check(root.property("selectedDate").date() == now.date(), "opens on today's selected day")


def _lin(channel):
    return channel / 12.92 if channel <= 0.03928 else ((channel + 0.055) / 1.055) ** 2.4


def _rel_lum(rgb):
    return 0.2126 * _lin(rgb[0]) + 0.7152 * _lin(rgb[1]) + 0.0722 * _lin(rgb[2])


def _hex_rgb(hx):
    s = hx.lstrip("#")
    return tuple(int(s[i:i + 2], 16) / 255.0 for i in (0, 2, 4))


def _over_glass(fg_hex, alpha, bg_hex):
    f, b = _hex_rgb(fg_hex), _hex_rgb(bg_hex)
    return tuple(f[i] * alpha + b[i] * (1.0 - alpha) for i in range(3))


def _contrast_ratio(fg_rgb, bg_rgb):
    l1, l2 = _rel_lum(fg_rgb), _rel_lum(bg_rgb)
    if l1 < l2:
        l1, l2 = l2, l1
    return (l1 + 0.05) / (l2 + 0.05)


for _prop in ("tertiary", "secondary"):
    _col = root.property(_prop)
    _rgb = (_col.redF(), _col.greenF(), _col.blueF())
    for _bg_label, _bg_hex in (("Dusk Ridge sky #5a7fd6", "#5a7fd6"), ("Dusk Ridge amber #f2a65a", "#f2a65a")):
        _ratio = _contrast_ratio(_rgb, _over_glass("#ffffff", 0.88, _bg_hex))
        check(_ratio >= 4.5,
              f"Light CalendarView.{_prop} ({_col.name()}) >= 4.5:1 over 0.88 white on {_bg_label} ({_ratio:.2f}:1)")
    check(_col.name().lower() == "#454d63",
          f"Light CalendarView.{_prop} matches canonical #454d63 (got {_col.name()})")
QTest.keyClick(view, Qt.Key_Right)
check(root.property("selectedDate").date() == now.date().addDays(1), "Right moves the selected day, not an entire month")
QTest.keyClick(view, Qt.Key_Down)
check(root.property("selectedDate").date() == now.date().addDays(8), "Down moves one week")
QTest.keyClick(view, Qt.Key_Home)
check(root.property("selectedDate").date() == now.date(), "Home returns selection to today")
root.setProperty("shown", QDateTime(QDate(2028, 1, 1), QTime(12, 0)))
root.setProperty("selectedDate", QDateTime(QDate(2028, 1, 31), QTime(12, 0)))
QTest.keyClick(view, Qt.Key_PageDown)
check(root.property("selectedDate").date() == QDate(2028, 2, 29), "month navigation clamps the selected day at leap February")
QTest.keyClick(view, Qt.Key_Home)
QTest.qWait(50)
def visual_items(item: QQuickItem):
    yield item
    for child in item.childItems():
        yield from visual_items(child)


cells = [item for item in visual_items(root) if item.property("eventCount") is not None]
check(len(cells) == 42, "all day cells are interactive")
target = next(item for item in cells if item.property("day").date() == QDate(2026, 10, 12))
point = target.mapToScene(QPointF(target.width() / 2, target.height() / 2))
QTest.mouseClick(view, Qt.LeftButton, Qt.NoModifier, QPoint(round(point.x()), round(point.y())))
check(root.property("selectedDate").date() == QDate(2026, 10, 12), "clicking a date selects that day's agenda")
root.setProperty("touch", True)
QTest.qWait(50)
check(all(item.height() >= 44 for item in cells), "touch day targets reach 44 pixels")
root.setProperty("open", True)
# The adapter is an asynchronous Loader. It loads in about 30 ms, but its incubation sometimes waits:
# a fixed half second missed it in 4 of 180 runs back to back, so wait for it, up to 10 s.
started = time.monotonic()
while root.property("backend") is None and time.monotonic() - started < 10:
    QTest.qWait(10)
waited = round((time.monotonic() - started) * 1000)
check(root.property("backend") is not None, f"optional native calendar adapter loads when opened ({waited} ms)")
root.setProperty("selectedTimeZones", ["America/New_York", "Europe/London", "Asia/Tokyo"])
QTest.qWait(200)
zones = [item for item in visual_items(root) if item.property("zoneId") is not None]
check(len(zones) == 3, "selected world clocks are created")
for item in zones:
    zone = item.property("zoneId")
    expected = QDateTime.currentDateTimeUtc().toTimeZone(QTimeZone(zone.encode()))
    got = item.property("currentTime")
    check(got.date() == expected.date() and got.time().hour() == expected.time().hour(),
          f"native {zone} clock respects offset, DST and date boundary")
# Closed, the adapter unloads, and quietly: no binding whose write leads to the write of the
# loader's `active` reads the loader's item (otherwise Qt logs a binding loop). A calendar call
# still running keeps the adapter loaded after the close, until the call ends, so that its reply
# still reaches it. Every message is still printed.
messages = []


def keep_message(mode, context, message):
    messages.append(message)
    print(message, file=sys.stderr)


qInstallMessageHandler(keep_message)
try:
    root.setProperty("open", False)
    QTest.qWait(50)
    check(root.property("backend") is None, "closed, the calendar adapter unloads")
    root.setProperty("open", True)
    started = time.monotonic()
    while root.property("backend") is None and time.monotonic() - started < 10:
        QTest.qWait(10)
    check(root.property("backend") is not None, "opened again, the calendar adapter loads again")
    root.property("backend").setProperty("busy", True)
    root.setProperty("open", False)
    QTest.qWait(50)
    check(root.property("backend") is not None, "a calendar call still running keeps the adapter loaded after the close")
    root.property("backend").setProperty("busy", False)
    QTest.qWait(50)
finally:
    qInstallMessageHandler(None)
check(root.property("backend") is None, "the call over, the adapter unloads")
loops = [message for message in messages if "Binding loop" in message]
check(not loops, "the adapter unloads with no binding loop (%s)" % loops)

# The footer's actions: Open calendar and Calendar settings, and Add event with KOrganizer present.
# Every label fits its button, no two buttons overlap and none leaves the view. The usual two sit
# side by side; how three fit depends on the labels and the font (in a VM session with KOrganizer,
# English's "Calendar settings" ran past the popup's edge), and German's (the translation's own) go
# one under another.
FOOTER_LABELS = {"Open calendar": "Kalender öffnen", "Add event": "Termin hinzufügen",
                 "Calendar settings": "Kalendereinstellungen"}


def footer(r):
    names = set(FOOTER_LABELS) | set(FOOTER_LABELS.values())
    buttons = [i for i in visual_items(r) if i.property("label") in names and i.isVisible()]
    out = []
    for b in buttons:
        text = next((c for c in visual_items(b) if c is not b and c.property("text") == b.property("label")), None)
        out.append((b, b.mapRectToScene(QRectF(0, 0, b.width(), b.height())), text))
    return out


def open_with_korganizer(r):
    # The backend asks the bus for KOrganizer when it loads; its answer would overwrite the fixture
    # value, so that is set only after the probe has answered (calendarAppChecked).
    r.setProperty("open", True)
    started = time.monotonic()
    while r.property("backend") is None and time.monotonic() - started < 10:
        QTest.qWait(10)
    backend = r.property("backend")
    while backend is not None and not backend.property("calendarAppChecked") and time.monotonic() - started < 10:
        QTest.qWait(10)
    if backend is not None and backend.property("calendarAppChecked"):
        backend.setProperty("korganizerAvailable", True)
    QTest.qWait(100)


def footer_sound(r, count, rows=None):
    parts = footer(r)
    if len(parts) != count or any(t is None for _, _, t in parts):
        return False, f"{len(parts)} buttons"
    labels = [t.mapRectToScene(QRectF(0, 0, t.width(), t.height())) for _, _, t in parts]
    # Whole: the text needs no more than the label's own width (the button less its insets), so
    # nothing is elided; and the label's own box lies inside its button.
    fit = all(t.implicitWidth() <= t.width() + 0.5 for _, _, t in parts)
    within = all(lr.left() >= br.left() - 0.5 and lr.right() <= br.right() + 0.5
                 for lr, (_, br, _) in zip(labels, parts))
    rects = [rect for _, rect, _ in parts]
    apart = all(not a.intersects(b) for group in (rects, labels)
                for i, a in enumerate(group) for b in group[i + 1:])
    inside = all(rect.left() >= 0 and rect.right() <= r.width() + 0.5 for rect in rects + labels)
    tops = sorted({round(rect.top()) for rect in rects})
    shape = rows is None or len(tops) == rows
    return fit and within and apart and inside and shape, (
        f"labels whole {fit}, within their buttons {within}, apart {apart}, inside {inside}, rows {len(tops)}: "
        + "; ".join(f"{b.property('label')} {t.implicitWidth():.0f} in {t.width():.0f} of {b.width():.0f}"
                    for b, _, t in parts))


root.setProperty("open", True)
QTest.qWait(100)
ok, why = footer_sound(root, 2, 1)
check(ok, "the footer's two actions sit side by side, each label inside its button (" + why + ")")
open_with_korganizer(root)
ok, why = footer_sound(root, 3)
check(ok, "with Add event, each of the three labels is inside its button, none overlapping or past the edge (" + why + ")")
root.setProperty("open", False)
QTest.qWait(50)

translations.update(FOOTER_LABELS)
german = QQuickView()
german.rootContext().setContextObject(context)
german.rootContext().setContextProperty("Plasmoid", plasmoid)
german.setInitialProperties({"now": now, "firstDayOfWeek": 1, "dark": False, "open": False})
german.setSource(QUrl.fromLocalFile(str(source)))
translations.clear()
groot = german.rootObject()
german.resize(round(groot.implicitWidth()), round(groot.implicitHeight()))
german.show()
open_with_korganizer(groot)
german.resize(round(groot.implicitWidth()), round(groot.implicitHeight()))
QTest.qWait(50)
ok, why = footer_sound(groot, 3, 3)
check(ok, "with German's longer labels the three actions go one under another, none cut or overlapping (" + why + ")")
groot.setProperty("open", False)
QTest.qWait(50)
german.close()
print(f"Calendar view: {checks} checks, 0 failures")

# The layout control (contents/ui/LayoutControl.qml, P4): the bar's tiling mode, read only. Each
# fixture is a document beside the staged component, so that LayoutControl and the shared
# FusionMetrics resolve as they do for main.qml. These checks go on after a failure, so that one run
# shows them all.
ui = Path(sys.argv[1]).resolve() / ".local/share/plasma/plasmoids/org.plasmafusion.clockpill/contents/ui"
CONTROL_FIXTURE = """import QtQuick
Item {
    id: fixture
    width: 480
    height: 24
    // Typed Item, as PySide has no converter for a type defined in QML.
    property Item control: control
    property int wheels: 0
    property int taps: 0
    LayoutMirroring.enabled: RTL
    LayoutMirroring.childrenInherit: true
    WheelHandler {
        onWheel: fixture.wheels += 1
    }
    TapHandler {
        onTapped: fixture.taps += 1
    }
    FusionMetrics {
        id: metrics
    }
    LayoutControl {
        id: control
        mode: MODE
        level: LEVEL
        Component.onCompleted: if (NAMED) this.desktopLayouts = true
        metrics: metrics
        color: "#141827"
    }
}
"""
TILED_GLYPH = "M4 5h16v14H4zM12 5v14"
FLOATING_GLYPH = "M4 9h11v10H4zM9 9V5h11v10h-5"
MASTER_STACK_GLYPH = "M4 5h16v14H4zM12 5v14M12 12h8"
DWINDLE_GLYPH = "M4 5h16v14H4zM12 5v14M12 12h8M16 12v7"
COLUMNS_GLYPH = "M4 5h16v14H4zM9 5v14M15 5v14"
TILED_TIP = "Windows on this workspace are tiled automatically"
TRANSIENT_TILED_TIP = "Temporary tiling is arranging this workspace's windows"
MASTER_STACK_TIP = "Windows on this workspace tile in a master column and stack"
DWINDLE_TIP = "Windows on this workspace tile in a recursive split"
COLUMNS_TIP = "Windows on this workspace tile in equal vertical columns"
FLOATING_TIP = "Windows on this workspace float freely"
control_checks, control_failures = 0, 0
fixtures = []


def expect(condition, message):
    global control_checks, control_failures
    control_checks += 1
    if condition:
        print("PASS", message)
    else:
        control_failures += 1
        print("FAIL", message)


def control_fixture(mode, level=0, rtl=False, named=False):
    """A fixture holding one control, kept with its component (an object dies with it)."""
    component = QQmlComponent(view.engine())
    component.setData(CONTROL_FIXTURE.replace("MODE", json.dumps(mode)).replace("LEVEL", str(level))
                      .replace("NAMED", json.dumps(named))
                      .replace("RTL", "true" if rtl else "false").encode(),
                      QUrl.fromLocalFile(str(ui / "LayoutControlFixture.qml")))
    fixture = component.create()
    if fixture is None:
        print("the layout control's fixture failed: " + "; ".join(e.toString() for e in component.errors()))
        return None, None
    fixture.setParentItem(view.contentItem())
    fixtures.append((component, fixture))
    QTest.qWait(20)
    return fixture, fixture.property("control")


def child(item, name):
    return item.findChild(QQuickItem, name) if item is not None else None


def prop(item, name):
    return item.property(name) if item is not None else None


def evaluated(item, expression):
    """An expression in the item's own scope (attached properties among them), or None."""
    context = qmlContext(item) if item is not None else None
    if context is None:
        return None
    value, undefined = QQmlExpression(context, item, expression).evaluate()
    return None if undefined else value


def shown(item):
    return item is not None and item.isVisible()


def weight(font):
    value = font.weight() if font is not None else None
    return getattr(value, "value", value)


def span(item, owner):
    """The item's left and right edges in the owner's coordinates."""
    left = item.mapToItem(owner, QPointF(0, 0)).x()
    return left, left + item.width()


def drawn(owner, rtl, level):
    """The glyph and the label as laid out, checked in one direction at one level."""
    glyph_at, label_at = child(owner, "layoutGlyph"), child(owner, "layoutLabel")
    if owner is None or glyph_at is None or label_at is None:
        return False
    g, l, width = span(glyph_at, owner), span(label_at, owner), owner.width()
    if level == 1:
        return abs(g[0]) < 0.01 and abs(g[1] - width) < 0.01
    between = g[0] - l[1] if rtl else l[0] - g[1]
    return (abs(between - prop(owner, "gap")) < 0.01 and abs(label_at.width() - prop(owner, "labelWidth")) < 0.01
            and abs(min(g[0], l[0])) < 0.01 and abs(max(g[1], l[1]) - width) < 0.01)


fixture, control = control_fixture("tiled")
expect(control is not None, "the layout control loads beside the staged clock")
label, glyph, tip = child(control, "layoutLabel"), child(control, "layoutGlyph"), child(control, "layoutTip")
font = prop(label, "font")
glyph_size, gap = evaluated(control, "metrics.px(14)"), evaluated(control, "metrics.px(6)")
label_px = evaluated(control, "metrics.font(13)")
expect(shown(control) and shown(label) and prop(label, "text") == "Tiled"
       and shown(glyph) and prop(glyph, "path") == TILED_GLYPH,
       "tiled, the control shows the frame-and-divider glyph and the label Tiled")
expect(evaluated(control, "Accessible.name") == "Dynamic tiling: Tiled"
       and evaluated(control, "Accessible.role === Accessible.StaticText") is True,
       "tiled, its accessible name says the mode, as static text")
expect(prop(tip, "mainText") == "Tiled" and prop(tip, "subText") == TILED_TIP
       and evaluated(control, "Accessible.description") == TILED_TIP,
       "tiled, its tooltip and accessible description say the dynamic tiler arranges the windows")
expect(glyph_size is not None and prop(control, "glyphSize") == glyph_size and prop(glyph, "width") == glyph_size
       and prop(control, "gap") == gap,
       "the glyph is 14 px and 6 px from its label, both through the metrics (%s, %s)" % (glyph_size, gap))
expect(font is not None and label_px is not None and font.pixelSize() == round(label_px) and weight(font) == 600
       and font.family() == evaluated(control, "metrics.family") and prop(label, "display") is False,
       "the label is the pill's 13 px text at weight 600, not the display family, through the metrics")
expect(drawn(control, False, 0), "drawn, the label is the gap from its glyph, in its own box, and the two fill the control")
expect(evaluated(label, "effectiveHorizontalAlignment === Text.AlignLeft") is True,
       "the label keeps to the glyph's side of its box")
expect(prop(label, "color") == QColor("#141827") and prop(glyph, "color") == QColor("#141827"),
       "the glyph and the label take the pill's text colour")
tiled_advance = math.ceil(QFontMetricsF(font).horizontalAdvance("Tiled")) if font else None
floating_advance = math.ceil(QFontMetricsF(font).horizontalAdvance("Floating")) if font else None
full = prop(control, "fullWidth")
expect(tiled_advance is not None and glyph_size is not None and full is not None
       and abs(full - (glyph_size + gap + tiled_advance)) < 0.01 and abs(prop(control, "implicitWidth") - full) < 0.01,
       "its width fits the glyph, the gap and the active Tiled label tightly (%s)" % full)
expect(prop(control, "available") is True, "tiled is a mode the control shows")

if control is not None:
    control.setProperty("mode", "floating")
    QTest.qWait(20)
floating_full = prop(control, "fullWidth")
expect(shown(control) and prop(label, "text") == "Floating" and prop(glyph, "path") == FLOATING_GLYPH,
       "floating, the control shows the overlapping-panes glyph and the label Floating")
expect(evaluated(control, "Accessible.name") == "Dynamic tiling: Floating"
       and prop(tip, "mainText") == "Floating" and prop(tip, "subText") == FLOATING_TIP,
       "floating, its accessible name and tooltip say windows float freely")
expect(floating_advance is not None and floating_full is not None
       and abs(floating_full - (glyph_size + gap + floating_advance)) < 0.01
       and abs(prop(control, "implicitWidth") - floating_full) < 0.01
       and full is not None and floating_full > full,
       "changing mode fits the active label without reserving dead trailing padding (%s -> %s)" % (full, floating_full))

for mode in ("unknown", "unavailable"):
    if control is not None:
        control.setProperty("mode", mode)
        QTest.qWait(20)
    expect(control is not None and not control.isVisible() and prop(control, "implicitWidth") == 0
           and prop(control, "available") is False,
           "%s, the control shows nothing and takes no room" % mode)
expect(floating_full is not None and prop(control, "fullWidth") == floating_full and prop(control, "compactWidth") == glyph_size,
       "hidden, it still reports its widths for the width budget")

if control is not None:
    control.setProperty("mode", "tiled")
    control.setProperty("level", 1)
    QTest.qWait(20)
expect(shown(control) and shown(glyph) and not shown(label)
       and prop(control, "implicitWidth") == prop(control, "compactWidth") == glyph_size,
       "compact (level 1), only the glyph shows, and the control is as wide as it")
expect(evaluated(control, "Accessible.name") == "Dynamic tiling: Tiled",
       "compact, its accessible name still says the mode")
expect(drawn(control, False, 1), "compact, the glyph fills the control")
if control is not None:
    control.setProperty("level", 2)
    QTest.qWait(20)
expect(control is not None and not control.isVisible() and prop(control, "implicitWidth") == 0
       and prop(control, "fullWidth") == full,
       "level 2, the control shows nothing and takes no room")

if control is not None:
    control.setProperty("level", 0)
    QTest.qWait(20)
    before = prop(fixture, "wheels")
    centre = control.mapToScene(QPointF(control.width() / 2, control.height() / 2))
    QGuiApplication.sendEvent(view, QWheelEvent(centre, view.mapToGlobal(centre.toPoint()).toPointF(), QPoint(0, 0),
                                                QPoint(0, 120), Qt.NoButton, Qt.NoModifier, Qt.NoScrollPhase, False))
    QTest.qWait(20)
expect(control is not None and prop(fixture, "wheels") == before + 1,
       "a wheel over the control reaches the pill behind it, which switches workspaces")
if control is not None:
    tapped = prop(fixture, "taps")
    QTest.mouseClick(view, Qt.LeftButton, Qt.NoModifier, centre.toPoint())
    QTest.qWait(20)
expect(control is not None and prop(fixture, "taps") == tapped + 1,
       "a click on the control reaches what is behind it, as it takes no click yet")
items = []
pending = [control] if control is not None else []
while pending:
    item = pending.pop()
    items.append(item)
    pending.extend(item.childItems())
expect(bool(items) and not any(item.property("activeFocusOnTab") for item in items),
       "it offers no action, so nothing of it takes keyboard focus")
# The click above reaches the fixture's TapHandler, whose grab is passive: a tap handler of the
# control's own would act on the same click unseen. So nothing of the read-only control handles a
# click itself: no pointer handler but a hover one, and no mouse area.
handlers = [obj.metaObject().className() for item in items for obj in item.children()
            if obj.inherits("QQuickPointerHandler") and not obj.inherits("QQuickHoverHandler")]
areas = [item.metaObject().className() for item in items if item.inherits("QQuickMouseArea")]
expect(bool(items) and not handlers and not areas,
       "it offers no action, so nothing of it handles a click itself (handlers %s, mouse areas %s)" % (handlers, areas))

_, rtl = control_fixture("tiled", rtl=True)
rtl_glyph, rtl_label = child(rtl, "layoutGlyph"), child(rtl, "layoutLabel")
expect(glyph is not None and label is not None and rtl_glyph is not None and rtl_label is not None
       and glyph.mapToItem(control, QPointF(0, 0)).x() < label.mapToItem(control, QPointF(0, 0)).x()
       and rtl_glyph.mapToItem(rtl, QPointF(0, 0)).x() > rtl_label.mapToItem(rtl, QPointF(0, 0)).x(),
       "the glyph leads the label, on its right in a right-to-left layout")
expect(drawn(rtl, True, 0), "right-to-left, the label is the gap from its glyph, in its own box, and the two fill it")
expect(evaluated(rtl_label, "effectiveHorizontalAlignment === Text.AlignRight") is True,
       "right-to-left, the label keeps to the glyph's side of its box, its right")
if rtl is not None:
    rtl.setProperty("level", 1)
    QTest.qWait(20)
expect(drawn(rtl, True, 1), "right-to-left and compact, the glyph fills the control")

# The width budget (contents/ui/WidthBudget.qml) evaluates again when the clock's savings change
# while the pill keeps its width: at step 7 the layout control takes no room whether it shows a
# mode or not, but at the steps below only a control that shows a mode does. A stand-in bar around
# the staged budget: a left widget that fits only beside a pill of at most 410 px, two expanding
# spacers and a stand-in clock whose control gives up its label (30 px) from step 4 and 50 px at
# step 7, while the date and the dots give up 100 px at step 7.
BUDGET_FIXTURE = """import QtQuick
import QtQuick.Layouts
Item {
    id: fixture
    width: 1440
    height: 30
    property Item clock: clock
    component Spacer: Item {
        property bool isAppletContainer: true
        property QtObject applet: QtObject {
            property QtObject plasmoid: QtObject {
                property string pluginName: "org.kde.plasma.panelspacer"
                property QtObject configuration: QtObject {
                    property bool expanding: true
                }
            }
        }
        Layout.fillWidth: true
    }
    GridLayout {
        width: fixture.width
        height: fixture.height
        rows: 1
        columnSpacing: 0
        Item {
            property bool isAppletContainer: true
            property QtObject applet: QtObject {}
            readonly property real side: fixture.width / 2 - 205 - budget.gap
            Layout.minimumWidth: side
            Layout.preferredWidth: side
            Layout.maximumWidth: side
        }
        Spacer {}
        Item {
            id: clock
            property bool isAppletContainer: true
            property Item applet: clock
            property int budgetLevel: 0
            property bool controlShown: true
            property real labelSaving: 30
            function budgetSaving(level: int): real {
                return (level >= 7 ? 100 : 0) + (controlShown ? (level >= 7 ? 50 : level >= 4 ? labelSaving : 0) : 0);
            }
            readonly property real pillWidth: 400 + (controlShown ? 50 : 0) - budgetSaving(budgetLevel)
            Layout.preferredWidth: pillWidth
        }
        Spacer {}
    }
    FusionMetrics {
        id: metrics
    }
    WidthBudget {
        id: budget
        clock: clock
        cell: clock
        metrics: metrics
        tablet: false
    }
}
"""
original_size = (view.width(), view.height())
view.resize(1440, max(view.height(), 30))
budget_component = QQmlComponent(view.engine())
budget_component.setData(BUDGET_FIXTURE.encode(), QUrl.fromLocalFile(str(ui / "WidthBudgetFixture.qml")))
bar = budget_component.create()
if bar is None:
    print("the width budget's fixture did not load: " + "; ".join(e.toString() for e in budget_component.errors()))
else:
    bar.setParentItem(view.contentItem())
    fixtures.append((budget_component, bar))
budget_clock = bar.property("clock") if bar is not None else None


def budget_level_reaches(level, ms=2000):
    started = time.monotonic()
    while budget_clock is not None and budget_clock.property("budgetLevel") != level and time.monotonic() - started < ms / 1000:
        QTest.qWait(10)
    return budget_clock is not None and budget_clock.property("budgetLevel") == level


expect(budget_level_reaches(7), "the width budget takes step 7 while the control's room fits at no lower step (%s)"
       % prop(budget_clock, "budgetLevel"))
before_width = prop(budget_clock, "pillWidth")
if budget_clock is not None:
    budget_clock.setProperty("controlShown", False)
expect(prop(budget_clock, "pillWidth") == before_width and budget_level_reaches(0),
       "the control showing no mode at step 7, the width budget steps back though the pill kept its width (%s)"
       % prop(budget_clock, "budgetLevel"))
# Every step's saving, not only the current one's: back at step 7, a saving that only the steps
# below it give up grows (a wider label, 45 px) while the pill and its saving at step 7 stay as they
# were, and step 4 now fits.
if budget_clock is not None:
    budget_clock.setProperty("controlShown", True)
expect(budget_level_reaches(7), "the control showing its mode again, the width budget goes back to step 7 (%s)"
       % prop(budget_clock, "budgetLevel"))
before_width = prop(budget_clock, "pillWidth")
if budget_clock is not None:
    budget_clock.setProperty("labelSaving", 45)
expect(prop(budget_clock, "pillWidth") == before_width and budget_level_reaches(4),
       "a saving only the lower steps give up grown at step 7, the width budget takes step 4 (%s)"
       % prop(budget_clock, "budgetLevel"))
view.resize(*original_size)
print(f"Layout control, read only: {control_checks} checks, {control_failures} failures")
read_only_checks, read_only_failures = control_checks, control_failures

# The interactive control (P6: LayoutControl.qml with `interactive`) and the layout menu it opens
# (LayoutMenu.qml), each in a window of its own, as the menu has its applet pop-up: so that keys
# and the Tab chain see nothing else. The windows share the engine, and with it the context that
# translates. The owner's side - the layout state, the pop-up and the one announcer - is the
# backend test's (main.qml's block); here the two components alone. These checks go on after a
# failure too.
PRESS = QAccessibleActionInterface.pressAction()
GENERIC = "Couldn't change the layout"
CHECK_PATH = "M5 12.5l4.5 4.5L19 7.5"


def window_fixture(window, text, name):
    """A fixture made in `window`, kept with its component, or None when it does not load."""
    component = QQmlComponent(view.engine())
    component.setData(text.encode(), QUrl.fromLocalFile(str(ui / name)))
    made = component.create()
    if made is None:
        print(f"the fixture {name} failed: " + "; ".join(e.toString() for e in component.errors()))
        return None
    made.setParentItem(window.contentItem())
    fixtures.append((component, made))
    QTest.qWait(20)
    return made


def centre(item):
    if item is None:
        return QPoint(0, 0)
    point = item.mapToScene(QPointF(item.width() / 2, item.height() / 2))
    return QPoint(round(point.x()), round(point.y()))


def key(window, code, modifiers=Qt.NoModifier, repeat=False):
    """A press and a release of `code`, or the auto-repeated pair a held key sends."""
    if repeat:
        for kind in (QEvent.KeyPress, QEvent.KeyRelease):
            QGuiApplication.sendEvent(window, QKeyEvent(kind, code, modifiers, "", True))
    else:
        QTest.keyClick(window, code, modifiers)
    QTest.qWait(10)


def accessible_actions(item):
    """The names of the item's accessible actions, and its action interface."""
    interface = QAccessible.queryAccessibleInterface(item) if item is not None else None
    actions = interface.actionInterface() if interface is not None else None
    return (list(actions.actionNames()) if actions is not None else []), actions


def items_of(item):
    found, queue = [], [item] if item is not None else []
    while queue:
        current = queue.pop()
        found.append(current)
        queue.extend(current.childItems())
    return found


def count(fixture, name):
    value = prop(fixture, name)
    return value if isinstance(value, int) else 0


def listed(fixture, name):
    value = prop(fixture, name)
    # A JavaScript array property reaches Python as a QJSValue.
    value = value.toVariant() if hasattr(value, "toVariant") else value
    return list(value or [])


def at(item, owner):
    """The item's top left corner in the owner's coordinates, or None."""
    return item.mapToItem(owner, QPointF(0, 0)) if item is not None and owner is not None else None


def staged_source(name):
    path = ui / name
    return path.read_text(encoding="utf-8") if path.is_file() else None


def near(a, b):
    return a is not None and b is not None and abs(a - b) < 0.01


# Offscreen, a window that loses the activation drops its active focus item until it gets it
# back, and a Plasma tooltip window takes the activation as it shows, a moment after a hover. So
# each window is made the active one before its keys, as the panel's and the pop-up's are while in
# use, and the pointer leaves the control after each press, so that its tooltip never shows.
def take_focus(window):
    window.requestActivate()
    QTest.qWaitForWindowActive(window, 2000)


def pointer_away(window):
    QTest.mouseMove(window, QPoint(window.width() - 1, window.height() - 1))
    QTest.qWait(10)


def transparent(item):
    colour = prop(item, "color")
    return colour is not None and colour.alpha() == 0


INTERACTIVE_FIXTURE = """import QtQuick
Item {
    id: fixture
    width: 480
    height: 48
    property Item control: control
    property var requests: []
    property int dismissals: 0
    property int behind: 0
    property int rightTaps: 0
    property int wheels: 0
    property int parentKeys: 0
    // The keys the control leaves reach its parent, as the panel's would.
    Keys.onPressed: fixture.parentKeys += 1
    WheelHandler {
        onWheel: fixture.wheels += 1
    }
    TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: fixture.rightTaps += 1
    }
    // What lies under the control: a press that reaches it is one the control let through.
    MouseArea {
        anchors.fill: parent
        onPressed: fixture.behind += 1
    }
    FusionMetrics {
        id: metrics
    }
    FusionAccent {
        id: accent
    }
    LayoutControl {
        id: control
        x: 40
        y: 12
        interactive: true
        mode: "floating"
        metrics: metrics
        accent: accent
        color: "#141827"
        onMenuRequested: by => fixture.requests = fixture.requests.concat([by])
        onMenuDismissed: fixture.dismissals += 1
    }
}
"""
# The read-only fixtures are done with: hidden, they drop the hover the click on the control left,
# and with it the tooltip that would show; and the pointer leaves the place of that click, so that
# a control made there later is not hovered either.
for _, item in fixtures:
    item.setVisible(False)
pointer_away(view)
control_view = QQuickView(view.engine(), None)
control_view.resize(480, 48)
control_view.show()
QTest.qWait(20)
ifixture = window_fixture(control_view, INTERACTIVE_FIXTURE, "LayoutControlInteractiveFixture.qml")
icontrol = prop(ifixture, "control")
itip, icontent = child(icontrol, "layoutTip"), child(icontrol, "layoutContent")
iring, ilook = child(icontrol, "layoutFocusRing"), child(icontrol, "layoutOpenLook")
requests = lambda: listed(ifixture, "requests")
expect(icontrol is not None, "interactive, the layout control loads, with the window's accent")
expect(evaluated(icontrol, "Accessible.role === Accessible.ButtonDropDown") is True
       and evaluated(icontrol, "Accessible.name") == "Dynamic tiling: Floating",
       "interactive, it is a drop-down button, as every opener in the bar, and its name still says the mode")

stops = []
for mode, level in (("floating", 0), ("tiled", 0), ("tiled", 1), ("unknown", 0), ("unavailable", 0), ("floating", 2)):
    if icontrol is not None:
        icontrol.setProperty("mode", mode)
        icontrol.setProperty("level", level)
        QTest.qWait(10)
    stops.append(prop(icontrol, "activeFocusOnTab") is True)
if icontrol is not None:
    icontrol.setProperty("mode", "floating")
    icontrol.setProperty("level", 0)
    QTest.qWait(10)
expect(stops == [True, True, True, False, False, False],
       "interactive, it is a Tab stop while it shows a mode, full or compact, and not while it shows none (%s)" % stops)

unfocused_ring = shown(iring)
take_focus(control_view)
if icontrol is not None:
    icontrol.forceActiveFocus(Qt.TabFocusReason)
    QTest.qWait(10)
ring_at = at(iring, icontrol)
expect(ring_at is not None and not unfocused_ring and shown(iring) and prop(icontrol, "activeFocus") is True
       and abs(ring_at.x() + 4) < 0.01 and abs(ring_at.y() + 4) < 0.01
       and abs(iring.width() - icontrol.width() - 8) < 0.01 and abs(iring.height() - icontrol.height() - 8) < 0.01
       and evaluated(iring, "border.width") == 2 and evaluated(iring, "border.color") == evaluated(icontrol, "accent.focusRing")
       and abs(prop(iring, "radius") - iring.height() / 2) < 0.01,
       "focused, it draws the Fusion ring: 2 px in the focus colour with a 2 px gap outside it, round as the pill")

OPENING_KEYS = (Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space, Qt.Key_Select)
start, parent_keys = len(requests()), count(ifixture, "parentKeys")
for code in OPENING_KEYS:
    key(control_view, code)
expect(requests()[start:] == ["keys"] * 4 and count(ifixture, "parentKeys") == parent_keys,
       "focused, each of Return, Enter, Space and Select asks for the menu once on its press, saying keys, and goes no further (%s)"
       % requests()[start:])
start, parent_keys = len(requests()), count(ifixture, "parentKeys")
for code in OPENING_KEYS:
    key(control_view, code, repeat=True)
expect(icontrol is not None and requests()[start:] == [] and count(ifixture, "parentKeys") == parent_keys,
       "an auto-repeated press of those keys asks for nothing and goes no further (%s)" % requests()[start:])
start, parent_keys = len(requests()), count(ifixture, "parentKeys")
for code in (Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down, Qt.Key_Escape):
    key(control_view, code)
expect(icontrol is not None and count(ifixture, "parentKeys") == parent_keys + 5 and requests()[start:] == [],
       "it takes no arrow and no Escape: they reach its parent, as the panel turns arrows into Tab and leaves on Escape")

names, actions = accessible_actions(icontrol)
start = len(requests())
if actions is not None and PRESS in names:
    actions.doAction(PRESS)
    QTest.qWait(10)
expect(PRESS in names and requests()[start:] == ["accessibility"],
       "its accessible press action asks for the menu once, saying accessibility (%s, %s)" % (names, requests()[start:]))
_, read_only = control_fixture("floating")
read_only_names, _ = accessible_actions(read_only)
expect(read_only is not None and PRESS not in read_only_names,
       "read only, it offers assistive technology no press action, as P4's control (%s)" % read_only_names)

point = centre(icontrol)
start, behind = len(requests()), count(ifixture, "behind")
QTest.mousePress(control_view, Qt.LeftButton, Qt.NoModifier, point)
QTest.qWait(10)
on_press = requests()[start:]
QTest.mouseRelease(control_view, Qt.LeftButton, Qt.NoModifier, point)
QTest.qWait(10)
pointer_away(control_view)
expect(icontrol is not None and on_press == [] and requests()[start:] == ["pointer"] and count(ifixture, "behind") == behind,
       "a press then release on it asks for the menu once, on the release, saying pointer, and nothing under it takes the click")

if icontrol is not None:
    icontrol.setProperty("menuOpen", True)
    QTest.qWait(10)
start, dismissals = len(requests()), count(ifixture, "dismissals")
QTest.mousePress(control_view, Qt.LeftButton, Qt.NoModifier, point)
QTest.qWait(10)
dismissed_on_press = count(ifixture, "dismissals") - dismissals
QTest.mouseRelease(control_view, Qt.LeftButton, Qt.NoModifier, point)
QTest.qWait(10)
pointer_away(control_view)
expect(icontrol is not None and dismissed_on_press == 1 and count(ifixture, "dismissals") == dismissals + 1 and requests()[start:] == [],
       "with its menu open, a press on it is the user's close, on the press, and the click after it asks for nothing")

pill_padding = evaluated(icontrol, "metrics.px(12)")
look_at = at(ilook, icontrol)
expect(look_at is not None and pill_padding is not None and shown(ilook)
       and abs(look_at.x() + pill_padding / 2) < 0.01 and abs(look_at.y()) < 0.01
       and abs(ilook.width() - icontrol.width() - pill_padding) < 0.01 and abs(ilook.height() - prop(icontrol, "cellHeight")) < 0.01
       and abs(prop(ilook, "radius") - ilook.height() / 2) < 0.01 and prop(ilook, "color") == evaluated(icontrol, "accent.soft(0.35)")
       and evaluated(ilook, "border.width") == 1
       and evaluated(ilook, "border.color") == evaluated(icontrol, "Qt.rgba(accent.focusRing.r, accent.focusRing.g, accent.focusRing.b, 0.5)")
       and abs(prop(icontrol, "implicitWidth") - prop(icontrol, "fullWidth")) < 0.01,
       "with its menu open, it alone takes the opener's look: the accent at 35% with a 1 px edge, a capsule of the pill's height "
       "reaching half the pill's padding past each side, and no wider")
tip_while_open = prop(itip, "active")
if icontrol is not None:
    icontrol.setProperty("menuOpen", False)
    QTest.qWait(10)
expect(ilook is not None and not shown(ilook), "with its menu closed, it has no opener's look")
expect(tip_while_open is False and prop(itip, "active") is True,
       "its tooltip stays away while its menu is open, as the date's while the calendar is, and comes back with the menu closed")

start, taps, dismissals = len(requests()), count(ifixture, "rightTaps"), count(ifixture, "dismissals")
QTest.mouseClick(control_view, Qt.RightButton, Qt.NoModifier, point)
QTest.qWait(10)
pointer_away(control_view)
expect(icontrol is not None and count(ifixture, "rightTaps") == taps + 1 and requests()[start:] == []
       and count(ifixture, "dismissals") == dismissals,
       "a right click passes it, to the widget's context menu, and opens nothing")
wheels = count(ifixture, "wheels")
QGuiApplication.sendEvent(control_view, QWheelEvent(QPointF(point), control_view.mapToGlobal(point).toPointF(), QPoint(0, 0),
                                                    QPoint(0, 120), Qt.NoButton, Qt.NoModifier, Qt.NoScrollPhase, False))
QTest.qWait(10)
pointer_away(control_view)
expect(icontrol is not None and count(ifixture, "wheels") == wheels + 1,
       "interactive, a wheel over it still reaches the pill, which switches workspaces (D16)")

width_before = prop(icontrol, "implicitWidth")
if icontrol is not None:
    icontrol.setProperty("pending", True)
# Read at once: the pending look is static, with no animation to wait for.
expect(icontent is not None and abs(prop(icontent, "opacity") - 0.7) < 0.001 and prop(icontrol, "implicitWidth") == width_before
       and evaluated(icontrol, "Accessible.description") == "Waiting for an answer" and prop(itip, "subText") == "Waiting for an answer",
       "a choice awaited with the menu closed, its glyph and label are drawn at 0.7 at once, it is no wider, and its tooltip "
       "and description say it waits for an answer")
if icontrol is not None:
    icontrol.setProperty("pending", False)
expect(icontent is not None and prop(icontent, "opacity") == 1 and prop(itip, "subText") == FLOATING_TIP,
       "the answer in, it is drawn in full again, and its tooltip says the mode's text")


def outcome_text(reason, mode, in_menu):
    return evaluated(icontrol, "outcomeText(%s, %s, %s)" % (json.dumps(reason), json.dumps(mode), "true" if in_menu else "false"))


# D10's texts, each for the reasons and modes it words (the mode the outcome concerns, empty for a
# prepare with no choice queued), in the menu (True) and in the pill (False).
OUTCOME_TEXTS = {
    "": [("", "", True), ("", "tiled", False)],
    "No app window to tile": [("no-target", "", True), ("no-target", "tiled", True), ("no-target", "tiled", False),
                              ("not-eligible", "tiled", True)],
    "Focus an app window first": [("focus-needed", "", True), ("focus-needed", "", False),
                                  ("focus-needed", "tiled", True)],
    "Busy, try again": [("busy", "", True), ("busy", "tiled", False), ("busy", "floating", True)],
    "The workspace changed": [("stale-context", "", True), ("stale-context", "tiled", True), ("focus-changed", "floating", True),
                              ("focus-changed", "tiled", True), ("focus-changed", "tiled", False),
                              ("target-departed", "tiled", True), ("view-changed", "floating", False), ("shell-replaced", "tiled", False)],
    "Interrupted, try again": [("interrupted", "tiled", False), ("interrupted", "floating", True)],
    "Couldn't tile this workspace": [("tree-refused", "tiled", True), ("admission-refused", "tiled", False),
                                     ("unavailable", "tiled", True), ("admission-refused", "master-stack", True),
                                     ("admission-refused", "dwindle", False), ("admission-refused", "columns", False)],
    "Some windows don't fit this layout": [("windows-do-not-fit", "master-stack", True), ("windows-do-not-fit", "dwindle", False),
                                           ("windows-do-not-fit", "columns", True), ("windows-do-not-fit", "", True),
                                           ("known-unfit-target", "tiled", True), ("known-unfit-target", "tiled", False)],
    "Windows are still moving; try again": [("layout-busy", "master-stack", True), ("layout-busy", "dwindle", False),
                                            ("layout-busy", "columns", True), ("layout-busy", "floating", True)],
    "Couldn't restore window positions": [("restore-refused", "floating", True), ("restore-refused", "floating", False)],
    "Cancelled": [("cancelled", "tiled", True), ("cancelled", "floating", False)],
    "No answer yet": [("unconfirmed", "", True), ("unconfirmed", "tiled", True)],
    "Not confirmed": [("unconfirmed", "", False), ("unconfirmed", "floating", False)],
    GENERIC: [("unavailable", "", True), ("unavailable", "floating", True), ("tree-refused", "floating", False),
              ("admission-refused", "floating", True), ("not-eligible", "floating", True), ("no-target", "floating", False),
              ("windows-do-not-fit", "floating", True), ("known-unfit-target", "floating", False),
              ("conflicting-request", "tiled", True), ("stale-request", "floating", False), ("malformed", "", False),
              ("intent", "", True), ("version", "", False), ("output", "", False), ("a-reason-of-tomorrow", "tiled", True)],
}
for text, cases in OUTCOME_TEXTS.items():
    wrong = [(case, outcome_text(*case)) for case in cases if outcome_text(*case) != text]
    expect(icontrol is not None and not wrong, "outcomeText() words %s as %r (wrong: %s)" % ([case[:2] for case in cases], text, wrong))

# layout-busy distinguishes active temporary tiling (transientTiled=true) from unsettled windows (false).
if icontrol is not None:
    icontrol.setProperty("transientTiled", True)
transient_busy_cases = [("layout-busy", "master-stack", True), ("layout-busy", "dwindle", False),
                        ("layout-busy", "columns", True), ("layout-busy", "floating", True)]
transient_busy_wrong = [(c, outcome_text(*c)) for c in transient_busy_cases if outcome_text(*c) != "Turn off temporary tiling first"]
expect(icontrol is not None and evaluated(icontrol, "transientTiled") is True and not transient_busy_wrong,
       "outcomeText() with transientTiled=true words layout-busy as 'Turn off temporary tiling first' (wrong: %s)" % (transient_busy_wrong,))
if icontrol is not None:
    icontrol.setProperty("transientTiled", False)
settled_busy_wrong = [(c, outcome_text(*c)) for c in transient_busy_cases if outcome_text(*c) != "Windows are still moving; try again"]
expect(icontrol is not None and evaluated(icontrol, "transientTiled") is False and not settled_busy_wrong,
       "outcomeText() with transientTiled=false words layout-busy as 'Windows are still moving; try again' (wrong: %s)" % (settled_busy_wrong,))

notice_timer = icontrol.findChild(QObject, "layoutNotice") if icontrol is not None else None
evaluated(icontrol, 'notify("busy", "tiled")')
expect(prop(notice_timer, "interval") == 5000 and prop(notice_timer, "running") is True and prop(itip, "subText") == "Busy, try again"
       and evaluated(icontrol, "Accessible.description") == "Busy, try again",
       "an outcome handed to it shows in its tooltip and description for 5 s, quick settings' refused-state time, worded by outcomeText()")
evaluated(icontrol, 'notify("unavailable", "floating")')
expect(icontrol is not None and prop(itip, "subText") == GENERIC,
       "a later outcome replaces it, worded for its own mode: Floating's unavailable is not Tiled's")
evaluated(icontrol, 'notify("focus-changed", "tiled")')
expect(icontrol is not None and prop(itip, "subText") == "The workspace changed"
       and evaluated(icontrol, "Accessible.description") == "The workspace changed",
       "a Tiled set refused after the focus changed does not show the prepare's focus advice")
if notice_timer is not None:
    notice_timer.setProperty("interval", 60)
QTest.qWait(200)
expect(icontrol is not None and prop(itip, "subText") == FLOATING_TIP and prop(notice_timer, "running") is False,
       "its time up, the notice clears, and the tooltip says the mode's text again")
if notice_timer is not None:
    notice_timer.setProperty("interval", 5000)
evaluated(icontrol, 'notify("cancelled", "tiled")')
evaluated(icontrol, 'notify("", "tiled")')
expect(icontrol is not None and prop(itip, "subText") == FLOATING_TIP and prop(notice_timer, "running") is False,
       "an empty outcome, a done set's, clears the notice at once")
control_source = staged_source("LayoutControl.qml")
expect(icontrol is not None and control_source is not None and "announce(" not in control_source,
       "the control announces nothing itself: the owner's outcome handler is the one announcer (D10)")

if icontrol is not None:
    evaluated(icontrol, 'notify("busy", "tiled")')
    icontrol.setProperty("pending", True)
    icontrol.setProperty("menuOpen", True)
    icontrol.setProperty("interactive", False)
    QTest.qWait(50)
all_items = items_of(icontrol)
start, behind = len(requests()), count(ifixture, "behind")
QTest.mouseClick(control_view, Qt.LeftButton, Qt.NoModifier, point)
QTest.qWait(10)
pointer_away(control_view)
expect(icontrol is not None and evaluated(icontrol, "Accessible.role === Accessible.StaticText") is True
       and prop(icontrol, "activeFocus") is False and not any(item.property("activeFocusOnTab") for item in all_items)
       and not any(item.inherits("QQuickMouseArea") for item in all_items)
       and requests()[start:] == [] and count(ifixture, "behind") == behind + 1
       and not shown(ilook) and not shown(iring) and prop(icontent, "opacity") == 1 and prop(itip, "subText") == FLOATING_TIP
       and prop(itip, "active") is True,
       "turned read only again, as when the layout actions go, it is P4's control: static text with no focus, a click passing it, "
       "its tooltip as ever, and no pending look, opener's look or notice")
print(f"Layout control, interactive: {control_checks - read_only_checks} checks, {control_failures - read_only_failures} failures")
interactive_checks, interactive_failures = control_checks, control_failures

MENU_FIXTURE = """import QtQuick
import org.kde.plasma.core as PlasmaCore
Item {
    id: fixture
    width: 400
    height: 400
    property Item menu: menu
    property int inputs: 0
    property var choices: []
    property int closes: 0
    LayoutMenu {
        id: menu
        mode: MODE
        Component.onCompleted: if (NAMED) this.desktopLayouts = true
        touch: TOUCH
        location: PlasmaCore.Types.LOCATION
        onInputReported: fixture.inputs += 1
        onChosen: choice => fixture.choices = fixture.choices.concat([choice])
        onCloseRequested: fixture.closes += 1
    }
}
"""
menu_view = QQuickView(view.engine(), None)
menu_view.resize(400, 400)
menu_view.show()
take_focus(menu_view)
shown_menu = []


def menu_fixture(mode, touch=False, location="TopEdge", named=False):
    """A menu in the menu's window, alone there: the one shown before leaves the window."""
    if shown_menu and shown_menu[-1] is not None:
        shown_menu[-1].setParentItem(None)
    made = window_fixture(menu_view, MENU_FIXTURE.replace("MODE", json.dumps(mode)).replace("NAMED", json.dumps(named))
                          .replace("TOUCH", "true" if touch else "false")
                          .replace("LOCATION", location), "LayoutMenuFixture.qml")
    shown_menu.append(made)
    return made, prop(made, "menu")


def parts(menu):
    """The menu's rows, labels, checks, fills and rings by mode, and its status line."""
    return ({mode: child(menu, "layoutMenu" + kind + "-" + mode) for mode in ("floating", "tiled")}
            for kind in ("", "Label", "Check", "Fill", "Ring")), child(menu, "layoutMenuStatus")


def focused(menu, rows):
    for mode, row in rows.items():
        if prop(row, "activeFocus") is True:
            return mode
    return "menu" if prop(menu, "activeFocus") is True else None


def in_menu(menu, expression):
    """An expression in the menu's own document (its status line's scope): its metrics `m`, its accent."""
    return evaluated(child(menu, "layoutMenuStatus"), expression)


accessibility_was_active = QAccessible.isActive()
QAccessible.setActive(False)
mfixture, menu = menu_fixture("floating")
(rows, labels, checks, fills, rings), status_line = parts(menu)
expect(menu is not None, "the layout menu loads beside the staged clock")
expect(evaluated(menu, "Accessible.role === Accessible.Pane") is True and evaluated(menu, "Accessible.name") == "Dynamic tiling",
       "its root is a named pane, as the window card's")
row_at = {mode: at(row, menu) for mode, row in rows.items()}
expect(None not in row_at.values() and row_at["floating"].y() < row_at["tiled"].y()
       and all(evaluated(row, "Accessible.role === Accessible.RadioButton") is True and evaluated(row, "Accessible.checkable") is True
               for row in rows.values())
       and evaluated(rows["floating"], "Accessible.name") == "Floating" and evaluated(rows["tiled"], "Accessible.name") == "Tiled"
       and evaluated(rows["floating"], "Accessible.checked") is True and evaluated(rows["tiled"], "Accessible.checked") is False,
       "it holds two radio rows, Floating then Tiled, the confirmed mode's checked")
QAccessible.setActive(True)
interfaces = [QAccessible.queryAccessibleInterface(rows[mode]) for mode in ("floating", "tiled")
              if rows[mode] is not None]
states = [(bool(interface.state().checkable), bool(interface.state().checked))
          for interface in interfaces if interface is not None]
expect(QAccessible.isActive() and states == [(True, True), (True, False)],
       "enabling accessibility on an open menu reports both radio rows and the confirmed check (%s)" % states)
QAccessible.setActive(accessibility_was_active)
inset, check_size = in_menu(menu, "m.px(10)"), in_menu(menu, "m.px(16)")
check_at, label_at = at(checks["floating"], rows["floating"]), at(labels["floating"], rows["floating"])
expect(check_at is not None and label_at is not None and inset is not None and shown(checks["floating"]) and not shown(checks["tiled"])
       and prop(checks["floating"], "path") == CHECK_PATH and abs(checks["floating"].width() - check_size) < 0.01
       and abs(check_at.x() + check_size - (rows["floating"].width() - inset)) < 0.01
       and check_at.x() >= label_at.x() + labels["floating"].width(),
       "the confirmed row alone has the check, 16 px through the metrics, at its trailing edge after the label")
soft = in_menu(menu, "accent.soft(accent.dark ? 0.18 : 0.12)")
expect(soft is not None and prop(fills["floating"], "color") == soft and transparent(fills["tiled"])
       and weight(prop(labels["floating"], "font")) == 700 and weight(prop(labels["tiled"], "font")) == 400
       and evaluated(checks["floating"], "color") == prop(labels["floating"], "color"),
       "the confirmed row is drawn in the accent's soft fill at weight 700, its check in its text colour; the other row in neither")
row_height, label_font = in_menu(menu, "m.px(32)"), prop(labels["tiled"], "font")
glyph_size_menu, glyph_gap_menu = in_menu(menu, "m.px(14)"), in_menu(menu, "m.px(8)")
menu_glyphs = {mode: child(menu, "layoutMenuGlyph-" + mode) for mode in ("floating", "tiled")}
expect(row_height is not None and label_font is not None and all(near(row.height(), row_height) for row in rows.values())
       and prop(fills["tiled"], "radius") == 8 and near(row_at["tiled"].y() - row_at["floating"].y() - rows["floating"].height(), 1)
       and all(shown(g) and near(g.width(), glyph_size_menu) for g in menu_glyphs.values())
       and prop(menu_glyphs["floating"], "path") == FLOATING_GLYPH and prop(menu_glyphs["tiled"], "path") == TILED_GLYPH
       and at(menu_glyphs["tiled"], rows["tiled"]) is not None and near(at(menu_glyphs["tiled"], rows["tiled"]).x(), inset)
       and at(labels["tiled"], rows["tiled"]) is not None
       and near(at(labels["tiled"], rows["tiled"]).x(), inset + glyph_size_menu + glyph_gap_menu)
       and prop(menu_glyphs["floating"], "color") == prop(labels["floating"], "color")
       and near(label_font.pixelSize(), round(in_menu(menu, "m.font(13)"))) and label_font.family() == in_menu(menu, "m.family"),
       "its rows are the Controls board's menu rows with leading symbolic glyphs: 32 px, radius 8, 1 px apart, "
       "glyph 10 px in, label after an 8 px gap, Manrope 13 px, through the metrics")
menu_width, text_scale = in_menu(menu, "m.px(236)"), in_menu(menu, "m.ts")
expect(menu is not None and menu_width is not None and abs(menu.width() - menu_width) < 0.01
       and abs(prop(menu, "implicitWidth") - menu_width) < 0.01,
       "it is as wide as the board's menu, 236 px through the metrics, so large text widens it (%s px at text scale %s)"
       % (menu_width, text_scale))

hover = in_menu(menu, "Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.07)")
QTest.mouseMove(menu_view, centre(rows["tiled"]))
QTest.qWait(30)
tiled_hovered = prop(fills["tiled"], "color")
QTest.mouseMove(menu_view, centre(rows["floating"]))
QTest.qWait(30)
floating_hovered = prop(fills["floating"], "color")
QTest.mouseMove(menu_view, QPoint(395, 395))
QTest.qWait(30)
expect(hover is not None and tiled_hovered == hover and floating_hovered == soft and count(mfixture, "inputs") == 0
       and transparent(fills["tiled"]),
       "hover tints another row with the ink at 7%, leaves the confirmed row's fill, and is no input")

evaluated(menu, "focusConfirmed(false)")
QTest.qWait(10)
by_pointer = (focused(menu, rows), prop(rows["floating"], "visualFocus"), shown(rings["floating"]))
evaluated(menu, "focusConfirmed(true)")
QTest.qWait(10)
by_keys = (focused(menu, rows), prop(rows["floating"], "visualFocus"), shown(rings["floating"]))
expect(by_keys == ("floating", True, True),
       "opened by keys or the accessible press action, the confirmed row takes focus with a keyboard reason, its ring shown (%s)"
       % (by_keys,))
expect(by_pointer == ("floating", False, False),
       "opened by the pointer, the confirmed row takes focus with a mouse reason, and no ring (%s)" % (by_pointer,))
evaluated(menu, "focusConfirmed(false)")
QTest.qWait(10)
expect(focused(menu, rows) == "floating" and prop(rows["floating"], "visualFocus") is False and not shown(rings["floating"]),
       "opened again by the pointer after the keys, the row already focused takes the mouse reason anew, and the ring goes")
ring = rings["floating"]
evaluated(menu, "focusConfirmed(true)")
QTest.qWait(10)
expect(ring is not None and shown(ring) and at(ring, rows["floating"]) is not None and near(at(ring, rows["floating"]).x(), 0)
       and near(ring.width(), rows["floating"].width()) and evaluated(ring, "border.width") == 2
       and evaluated(ring, "border.color") == in_menu(menu, "accent.focusRing") and prop(ring, "radius") == 8,
       "the row's ring is 2 px in the focus colour on the row's own edge, as the window card's, so it covers no neighbour")

inputs = count(mfixture, "inputs")
moves = []
for code in (Qt.Key_Down, Qt.Key_Down, Qt.Key_Up, Qt.Key_Up):
    key(menu_view, code)
    moves.append((focused(menu, rows), prop(rows.get(focused(menu, rows)), "visualFocus")))
expect(moves == [("tiled", True), ("floating", True), ("tiled", True), ("floating", True)],
       "Down and Up move between the rows and wrap, each with the ring (%s)" % moves)
moves = []
for code in (Qt.Key_End, Qt.Key_Home, Qt.Key_End):
    key(menu_view, code)
    moves.append(focused(menu, rows))
expect(moves == ["tiled", "floating", "tiled"], "End and Home go to the last and the first row (%s)" % moves)
moves = []
for code, modifiers in ((Qt.Key_Tab, Qt.NoModifier), (Qt.Key_Tab, Qt.NoModifier), (Qt.Key_Tab, Qt.ShiftModifier),
                        (Qt.Key_Backtab, Qt.NoModifier)):
    key(menu_view, code, modifiers)
    moves.append((focused(menu, rows), prop(rows.get(focused(menu, rows)), "visualFocus")))
expect(moves == [("floating", True), ("tiled", True), ("floating", True), ("tiled", True)],
       "Tab and Backtab move between the rows through Qt's Tab chain and wrap, each with the ring (%s)" % moves)
expect(count(mfixture, "inputs") == inputs + 11 and listed(mfixture, "choices") == [],
       "each press of Up, Down, Home, End, Tab and Backtab reports one input, the first of which prepares, and chooses nothing (%s)"
       % (count(mfixture, "inputs") - inputs))
inputs = count(mfixture, "inputs")
for code in (Qt.Key_Down, Qt.Key_Up, Qt.Key_Home, Qt.Key_End, Qt.Key_Tab, Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space, Qt.Key_Select):
    key(menu_view, code, repeat=True)
expect(menu is not None and count(mfixture, "inputs") == inputs and listed(mfixture, "choices") == [],
       "an auto-repeated press reports no input and chooses nothing, as the Space that opened the menu can repeat into it")
inputs, closes = count(mfixture, "inputs"), count(mfixture, "closes")
key(menu_view, Qt.Key_Escape)
expect(menu is not None and count(mfixture, "closes") == closes + 1 and count(mfixture, "inputs") == inputs,
       "Escape asks to close the menu, the user's close, and is no input")

if rows["floating"] is not None:
    rows["floating"].forceActiveFocus(Qt.TabFocusReason)
inputs = count(mfixture, "inputs")
for code in OPENING_KEYS:
    key(menu_view, code)
floating_choices = listed(mfixture, "choices")
if rows["tiled"] is not None:
    rows["tiled"].forceActiveFocus(Qt.TabFocusReason)
key(menu_view, Qt.Key_Return)
expect(floating_choices == ["floating"] * 4 and listed(mfixture, "choices") == ["floating"] * 4 + ["tiled"]
       and count(mfixture, "inputs") == inputs + 5,
       "on a row, each of Return, Enter, Space and Select reports one input and chooses that row's mode once, Space not twice (%s)"
       % listed(mfixture, "choices"))
inputs, choices = count(mfixture, "inputs"), listed(mfixture, "choices")
QTest.mousePress(menu_view, Qt.LeftButton, Qt.NoModifier, centre(rows["tiled"]))
QTest.qWait(10)
on_press = (count(mfixture, "inputs") - inputs, listed(mfixture, "choices")[len(choices):])
QTest.mouseRelease(menu_view, Qt.LeftButton, Qt.NoModifier, centre(rows["tiled"]))
QTest.qWait(10)
expect(menu is not None and on_press == (1, []) and listed(mfixture, "choices")[len(choices):] == ["tiled"]
       and count(mfixture, "inputs") == inputs + 1
       and prop(rows["floating"], "checked") is True and prop(rows["tiled"], "checked") is False,
       "a left press reports input and its release chooses that row without changing the confirmed check (%s)" % (on_press,))
inputs, choices = count(mfixture, "inputs"), listed(mfixture, "choices")
QTest.mouseClick(menu_view, Qt.RightButton, Qt.NoModifier, centre(rows["floating"]))
QTest.qWait(10)
expect(menu is not None and count(mfixture, "inputs") == inputs and listed(mfixture, "choices") == choices,
       "a right click on a row reports nothing and chooses nothing")

if menu is not None:
    menu.setProperty("status", "No app window to tile")
    menu.setProperty("tiledBlocked", True)
if rows["floating"] is not None:
    rows["floating"].forceActiveFocus(Qt.TabFocusReason)
moves = []
for code, modifiers in ((Qt.Key_Down, Qt.NoModifier), (Qt.Key_Up, Qt.NoModifier), (Qt.Key_End, Qt.NoModifier),
                        (Qt.Key_Tab, Qt.NoModifier), (Qt.Key_Tab, Qt.ShiftModifier)):
    key(menu_view, code, modifiers)
    moves.append(focused(menu, rows))
text3 = in_menu(menu, 'accent.dark ? "#6f7892" : "#9aa0b2"')
expect(prop(rows["tiled"], "enabled") is False and moves == ["floating"] * 5,
       "a blocked Tiled row is disabled, and Up, Down, End, Tab and Backtab skip it (%s)" % moves)
expect(text3 is not None and prop(labels["tiled"], "color") == QColor(text3)
       and evaluated(rows["tiled"], "Accessible.description") == "No app window to tile",
       "the blocked Tiled row is drawn in the boards' disabled text colour, and its description gives the reason")
if menu is not None:
    menu.setProperty("tiledBlocked", False)
if rows["tiled"] is not None:
    rows["tiled"].forceActiveFocus(Qt.TabFocusReason)
QTest.qWait(10)
before_block = focused(menu, rows)
if menu is not None:
    menu.setProperty("tiledBlocked", True)
QTest.qWait(10)
expect(before_block == "tiled" and focused(menu, rows) == "floating" and prop(rows["floating"], "visualFocus") is True,
       "Tiled blocked while it has focus, Floating takes the active focus with a keyboard reason, not the menu's root (S12)")
# T9: a prepare done with Tiled queued but blocked ends the wait and blocks Tiled in one event, in
# whichever order the two properties change.
landed = []
for order in (("pending", "tiledBlocked"), ("tiledBlocked", "pending")):
    if menu is not None:
        menu.setProperty("tiledBlocked", False)
        QTest.qWait(10)
        rows["tiled"].forceActiveFocus(Qt.TabFocusReason)
        menu.setProperty("choice", "tiled")
        menu.setProperty("pending", True)
        QTest.qWait(10)
        waiting_focus = focused(menu, rows)
        for name in order:
            menu.setProperty(name, name == "tiledBlocked")
        QTest.qWait(10)
        landed.append((waiting_focus, focused(menu, rows), prop(rows["floating"], "visualFocus")))
if menu is not None:
    menu.setProperty("tiledBlocked", False)
    menu.setProperty("choice", "")
expect(landed == [("menu", "floating", True)] * 2,
       "the wait over with Tiled blocked in the same event (T9), Floating takes the focus with a keyboard reason, in either order (%s)"
       % landed)

if menu is not None:
    menu.setProperty("tiledBlocked", False)
    menu.setProperty("status", "")
    menu.setProperty("choice", "tiled")
    menu.setProperty("pending", True)
QTest.qWait(10)
expect(menu is not None and prop(rows["floating"], "enabled") is False and prop(rows["tiled"], "enabled") is False
       and prop(labels["tiled"], "text") == "Tiled…" and prop(labels["floating"], "text") == "Floating"
       and evaluated(rows["tiled"], "Accessible.name") == "Tiled"
       and evaluated(rows["tiled"], "Accessible.description") == "Waiting for an answer"
       and evaluated(rows["floating"], "Accessible.description") == "" and near(menu.width(), menu_width),
       "a choice awaited, both rows are disabled, the chosen row's label gains … and its description says it waits, at the same width")
inputs, choices, closes = count(mfixture, "inputs"), listed(mfixture, "choices"), count(mfixture, "closes")
QTest.mouseClick(menu_view, Qt.LeftButton, Qt.NoModifier, centre(rows["floating"]))
for code in (Qt.Key_Return, Qt.Key_Space, Qt.Key_Down):
    key(menu_view, code)
key(menu_view, Qt.Key_Escape)
expect(menu is not None and count(mfixture, "inputs") == inputs and listed(mfixture, "choices") == choices
       and count(mfixture, "closes") == closes + 1,
       "while it waits, the rows take no press and no key, and Escape still closes the menu")
if menu is not None:
    menu.setProperty("pending", False)
    menu.setProperty("choice", "")

text2 = in_menu(menu, 'accent.dark ? "#a3abc2" : "#4d546a"')
rows_before = {mode: at(row, menu) for mode, row in rows.items()}
height_before = prop(menu, "height")
status_hidden = shown(status_line)
if menu is not None:
    menu.setProperty("status", "Busy, try again")
QTest.qWait(10)
status_at = at(status_line, menu)
expect(status_at is not None and text2 is not None and not status_hidden and shown(status_line)
       and prop(status_line, "text") == "Busy, try again"
       and near(prop(status_line, "font").pixelSize(), round(in_menu(menu, "m.font(11.5)"))) and prop(status_line, "color") == QColor(text2)
       and status_at.y() >= rows_before["tiled"].y() + rows["tiled"].height()
       and all(at(row, menu) == rows_before[mode] for mode, row in rows.items()) and prop(menu, "height") > height_before,
       "in a top bar, the status line sits under the rows in 11.5 px secondary text, growing the menu away from the bar, no row moved")
LONG_STATUS = "A reason long enough that no translation of it could fit on one line of the menu, however short its words"
if menu is not None:
    menu.setProperty("status", LONG_STATUS)
QTest.qWait(10)
expect(menu is not None and status_line is not None and prop(status_line, "lineCount") > 1 and near(menu.width(), menu_width)
       and status_line.width() <= menu.width(),
       "a long status wraps, and the menu keeps its width")
if menu is not None:
    menu.setProperty("status", "")
QTest.qWait(10)
expect(menu is not None and not shown(status_line) and prop(menu, "height") == height_before,
       "with nothing to present, the status line takes no room")
menu_source = staged_source("LayoutMenu.qml")
expect(menu_source is not None and "announce(" not in menu_source,
       "the menu announces nothing itself, nor the reason S12 moves focus for: the owner's outcome handler is the one announcer")

_, tiled_menu = menu_fixture("tiled")
(trows, _, tchecks, _, _), _ = parts(tiled_menu)
evaluated(tiled_menu, "focusConfirmed(true)")
QTest.qWait(10)
expect(focused(tiled_menu, trows) == "tiled" and evaluated(trows["tiled"], "Accessible.checked") is True
       and shown(tchecks["tiled"]) and not shown(tchecks["floating"]),
       "with Tiled confirmed, the Tiled row is the checked one with the check, and it, not the first row, takes focus")

_, bottom_menu = menu_fixture("floating", location="BottomEdge")
(brows, _, _, _, _), bottom_status = parts(bottom_menu)
below = ({mode: prop(bottom_menu, "height") - at(row, bottom_menu).y() for mode, row in brows.items()}
         if bottom_menu is not None and None not in brows.values() else None)
if bottom_menu is not None:
    bottom_menu.setProperty("status", "Busy, try again")
QTest.qWait(10)
status_at = at(bottom_status, bottom_menu)
expect(status_at is not None and below is not None and shown(bottom_status)
       and status_at.y() + bottom_status.height() <= at(brows["floating"], bottom_menu).y()
       and all(near(prop(bottom_menu, "height") - at(row, bottom_menu).y(), below[mode]) for mode, row in brows.items()),
       "in a bottom bar, the status line sits above the rows, and appearing it keeps each row's distance from the bar's side")

translations["Floating"] = "Floating, in a translation long enough to need a second line in the menu"
_, long_menu = menu_fixture("tiled")
translations.clear()
(lrows, llabels, _, _, _), _ = parts(long_menu)
expect(long_menu is not None and row_height is not None and near(long_menu.width(), menu_width)
       and (prop(llabels["floating"], "lineCount") or 0) > 1
       and lrows["floating"].height() > row_height + 1 and near(lrows["tiled"].height(), row_height),
       "a long label wraps and its row grows taller, and the menu keeps its width")

_, touch_menu = menu_fixture("floating", touch=True)
(trows, tlabels, _, _, _), _ = parts(touch_menu)
touch_font = prop(tlabels["tiled"], "font")
touch_glyph = child(touch_menu, "layoutMenuGlyph-tiled")
touch_inset, touch_glyph_sz, touch_glyph_gap = (in_menu(touch_menu, "m.px(12)"),
                                                in_menu(touch_menu, "m.px(16)"), in_menu(touch_menu, "m.px(10)"))
expect(touch_menu is not None and touch_font is not None and near(touch_menu.width(), in_menu(touch_menu, "m.px(250)"))
       and all(near(row.height(), in_menu(touch_menu, "m.px(44)")) for row in trows.values())
       and shown(touch_glyph) and near(touch_glyph.width(), touch_glyph_sz)
       and at(touch_glyph, trows["tiled"]) is not None and near(at(touch_glyph, trows["tiled"]).x(), touch_inset)
       and at(tlabels["tiled"], trows["tiled"]) is not None
       and near(at(tlabels["tiled"], trows["tiled"]).x(), touch_inset + touch_glyph_sz + touch_glyph_gap)
       and near(touch_font.pixelSize(), round(in_menu(touch_menu, "m.font(14.5)") or 0)) and weight(touch_font) == 600
       and weight(prop(tlabels["floating"], "font")) == 700,
       "touch rows are the touch menu's: 44 px, 16 px glyph 12 px in, label after 10 px gap, 14.5 px at weight 600 (700 confirmed), and 250 px wide")

QGuiApplication.setLayoutDirection(Qt.RightToLeft)
_, rtl_menu = menu_fixture("floating")
(rrows, rlabels, rchecks, _, _), rstatus = parts(rtl_menu)
if rtl_menu is not None:
    rtl_menu.setProperty("status", "Busy, try again")
QTest.qWait(10)
rglyph = child(rtl_menu, "layoutMenuGlyph-floating")
rcheck_at, rlabel_at = at(rchecks["floating"], rrows["floating"]), at(rlabels["floating"], rrows["floating"])
rglyph_at = at(rglyph, rrows["floating"])
expect(rcheck_at is not None and rlabel_at is not None and rglyph_at is not None
       and near(rcheck_at.x(), in_menu(rtl_menu, "m.px(10)"))
       and rcheck_at.x() + rchecks["floating"].width() <= rlabel_at.x()
       and rlabel_at.x() + rlabels["floating"].width() < rglyph_at.x()
       and evaluated(rlabels["floating"], "effectiveHorizontalAlignment === Text.AlignRight") is True
       and evaluated(rstatus, "effectiveHorizontalAlignment === Text.AlignRight") is True,
       "right to left, the check sits on the left, the glyph leads on the right, and labels/status keep right")
QGuiApplication.setLayoutDirection(Qt.LeftToRight)
named_fixture, named_menu = menu_fixture("master-stack", named=True)
named_modes = ("floating", "master-stack", "dwindle", "columns")
named_rows = {mode: child(named_menu, "layoutMenu-" + mode) for mode in named_modes}
named_glyphs = {mode: child(named_menu, "layoutMenuGlyph-" + mode) for mode in named_modes}
evaluated(named_menu, "focusConfirmed(true)")
QTest.qWait(10)
expect(evaluated(named_menu, "Accessible.name") == "Workspace layout",
       "with desktop layouts, the menu pane is named Workspace layout")
named_ys = [at(named_rows[mode], named_menu).y() for mode in named_modes if named_rows[mode] is not None]
expect(all(shown(row) for row in named_rows.values()) and len(named_ys) == 4 and named_ys == sorted(named_ys)
       and focused(named_menu, named_rows) == "master-stack"
       and [mode for mode, row in named_rows.items() if evaluated(row, "Accessible.checked")] == ["master-stack"],
       "the four desktop choices (Floating, Master/Stack, Dwindle, Columns) are visible in order with only the confirmed choice focused and checked")
named_paths = {mode: prop(g, "path") for mode, g in named_glyphs.items()}
expect(all(shown(g) for g in named_glyphs.values())
       and named_paths == {"floating": FLOATING_GLYPH, "master-stack": MASTER_STACK_GLYPH,
                           "dwindle": DWINDLE_GLYPH, "columns": COLUMNS_GLYPH}
       and len(set(named_paths.values())) == 4,
       "each desktop layout menu row displays its own distinct symbolic glyph (%s)" % named_paths)
nav_order = []
for code in (Qt.Key_Down, Qt.Key_Down, Qt.Key_Down, Qt.Key_Down):
    key(menu_view, code)
    nav_order.append(focused(named_menu, named_rows))
expect(nav_order == ["dwindle", "columns", "floating", "master-stack"],
       "Down moves cleanly through Dwindle -> Columns -> Floating -> Master/Stack (%s)" % nav_order)
QTest.keyClick(menu_view, Qt.Key_End)
QTest.keyClick(menu_view, Qt.Key_Return)
expect(focused(named_menu, named_rows) == "columns" and listed(named_fixture, "choices") == ["columns"]
       and evaluated(named_rows["master-stack"], "Accessible.checked") is True,
       "End and Enter submit Columns without changing the confirmed choice")
for mode in named_modes:
    QTest.mouseClick(menu_view, Qt.LeftButton, Qt.NoModifier, centre(named_rows[mode]))
expect(listed(named_fixture, "choices") == ["columns", *named_modes],
       "each desktop layout row submits its own mode on click")

# BE-4 UI honesty in LayoutMenu: when transient tiling is active on a Floating desktop (mode="tiled"
# with desktopLayouts=true), Floating is NOT shown checked, remains enabled & focused first, and
# clicking it submits "floating" to exit temporary tiling.
transient_fixture, transient_menu = menu_fixture("tiled", named=True)
transient_rows = {mode: child(transient_menu, "layoutMenu-" + mode) for mode in named_modes}
transient_checks = {mode: child(transient_menu, "layoutMenuCheck-" + mode) for mode in named_modes}
evaluated(transient_menu, "focusConfirmed(true)")
QTest.qWait(10)
expect(all(shown(row) and prop(row, "enabled") is True for row in transient_rows.values())
       and not any(evaluated(row, "Accessible.checked") for row in transient_rows.values())
       and not any(shown(chk) for chk in transient_checks.values())
       and focused(transient_menu, transient_rows) == "floating",
       "transient tiling leaves Floating unchecked and selectable in the desktop layout menu instead of showing Floating checked")
QTest.mouseClick(menu_view, Qt.LeftButton, Qt.NoModifier, centre(transient_rows["floating"]))
expect(listed(transient_fixture, "choices") == ["floating"],
       "clicking Floating during transient tiling submits floating to exit temporary tiling")
print(f"Layout menu: {control_checks - interactive_checks} checks, {control_failures - interactive_failures} failures")

# Distinct glyphs, tooltips, and tight active widths (FE-2, FE-3, FE-6, BE-4) across all desktop modes.
_, modes_control = control_fixture("floating", named=True)
mode_specs = (
    ("floating", "Floating", FLOATING_GLYPH, FLOATING_TIP, "Workspace layout: Floating"),
    ("master-stack", "Master/Stack", MASTER_STACK_GLYPH, MASTER_STACK_TIP, "Workspace layout: Master/Stack"),
    ("dwindle", "Dwindle", DWINDLE_GLYPH, DWINDLE_TIP, "Workspace layout: Dwindle"),
    ("columns", "Columns", COLUMNS_GLYPH, COLUMNS_TIP, "Workspace layout: Columns"),
    ("tiled", "Tiled", TILED_GLYPH, TRANSIENT_TILED_TIP, "Workspace layout: Tiled"),
)
seen_paths, seen_widths = {}, {}
if modes_control is not None:
    m_glyph, m_label, m_tip = child(modes_control, "layoutGlyph"), child(modes_control, "layoutLabel"), child(modes_control, "layoutTip")
    for m_name, m_text, m_path, m_sub, m_a11y in mode_specs:
        modes_control.setProperty("mode", m_name)
        QTest.qWait(15)
        seen_paths[m_name] = prop(m_glyph, "path")
        seen_widths[m_name] = modes_control.width()
        expect(prop(m_label, "text") == m_text and prop(m_glyph, "path") == m_path
               and prop(m_tip, "subText") == m_sub and evaluated(modes_control, "Accessible.description") == m_sub
               and evaluated(modes_control, "Accessible.name") == m_a11y and drawn(modes_control, False, 0),
               f"desktop mode {m_name} renders its own glyph, tight width, tooltip and accessible name "
               f"(text={prop(m_label, 'text')!r}, sub={prop(m_tip, 'subText')!r})")
    expect(len(set(seen_paths.values())) == 5, "all five modes have distinct symbolic glyphs (%s)" % seen_paths)
    expect(seen_widths["floating"] < seen_widths["master-stack"]
           and seen_widths["dwindle"] < seen_widths["master-stack"]
           and seen_widths["columns"] < seen_widths["master-stack"],
           f"Floating, Dwindle and Columns fit tightly without Master/Stack trailing dead gap ({seen_widths})")
    modes_control.setProperty("level", 1)
    QTest.qWait(10)
    compact_paths = {}
    for m_name in ("floating", "master-stack", "dwindle", "columns"):
        modes_control.setProperty("mode", m_name)
        QTest.qWait(10)
        compact_paths[m_name] = prop(m_glyph, "path")
    expect(compact_paths == {"floating": FLOATING_GLYPH, "master-stack": MASTER_STACK_GLYPH,
                             "dwindle": DWINDLE_GLYPH, "columns": COLUMNS_GLYPH},
           "compact glyph-only mode keeps distinct symbolic glyphs for Floating, Master/Stack, Dwindle and Columns")
else:
    expect(False, "desktop modes control fixture loads")

long_master = "Master column and vertical window stack"
translations["Master/Stack"] = long_master
_, named_control = control_fixture("master-stack", rtl=True, named=True)
translations.clear()
if named_control is not None:
    named_label = child(named_control, "layoutLabel")
    QTest.qWait(10)
    master_width = named_control.width()
    measured = prop(named_label, "text")
    glyph = child(named_control, "layoutGlyph")
    sizes = [(named_control.width(), span(glyph, named_control), span(named_label, named_control))]
    labels_fit = measured == long_master and drawn(named_control, True, 0)
    for mode in ("floating", "dwindle", "columns"):
        named_control.setProperty("mode", mode)
        QTest.qWait(10)
        sizes.append((named_control.width(), span(glyph, named_control), span(named_label, named_control)))
        labels_fit = labels_fit and named_control.width() < master_width and drawn(named_control, True, 0)
    named_control.setProperty("level", 1)
    QTest.qWait(10)
    accessible_name = evaluated(named_control, "Accessible.name")
    compact = drawn(named_control, True, 1)
    expect(labels_fit and accessible_name == "Workspace layout: Columns" and compact,
           f"RTL desktop labels fit each active translation tightly without trailing gap and name Columns in compact mode "
           f"(label={measured!r}, sizes={sizes}, fit={labels_fit}, name={accessible_name!r}, compact={compact})")
else:
    expect(False, "the desktop layout control loads")

# FE-2 Motion width transition & reduced-motion safety + steady targetWidth for WidthBudget.
MOTION_CONTROL_FIXTURE = """import QtQuick
Item {
    width: 480; height: 48
    property Item control: control
    FusionMetrics { id: metrics }
    Motion { id: realMotion }
    LayoutControl {
        id: control
        mode: "floating"
        desktopLayouts: true
        metrics: metrics
        motion: realMotion
        color: "#141827"
    }
}
"""
m_ctrl_fixture = window_fixture(control_view, MOTION_CONTROL_FIXTURE, "LayoutControlMotionFixture.qml")
m_ctrl = prop(m_ctrl_fixture, "control") if m_ctrl_fixture is not None else None
if m_ctrl is not None:
    QTest.qWait(30)
    w_float = m_ctrl.width()
    m_label = child(m_ctrl, "layoutLabel")
    m_ctrl.setProperty("mode", "master-stack")
    # targetWidth updates immediately for WidthBudget so the budget sees the final width on frame 0.
    w_target = prop(m_ctrl, "targetWidth")
    w_full = prop(m_ctrl, "fullWidth")
    expect(near(w_target, w_full) and w_target > w_float,
           f"targetWidth updates immediately to fullWidth for WidthBudget ({w_float} -> target {w_target}, full {w_full})")
    if evaluated(m_ctrl, "motion.animate") is True and (evaluated(m_ctrl, "motion.toggle") or 0) >= 100:
        QTest.qWait(25)
        mid_w, mid_clip = m_ctrl.width(), prop(m_label, "clip")
        expect(w_float <= mid_w < w_full and mid_clip is True,
               f"Motion width transition animates smoothly with label clipping active mid-flight ({mid_w} in [{w_float}, {w_full}), clip={mid_clip})")
    # Allow the Motion transition to finish; verify it settles cleanly with zero clipping at rest.
    deadline = time.monotonic() + 1.0
    while time.monotonic() < deadline and (prop(m_label, "clip") is True or not near(m_ctrl.width(), w_full)):
        QTest.qWait(15)
    expect(near(m_ctrl.width(), w_full) and prop(m_label, "clip") is False and drawn(m_ctrl, False, 0),
           f"Motion width transition settles cleanly at Master/Stack fullWidth with clip off ({m_ctrl.width()} vs {w_full})")
    # Compact (level 1) and hidden (level 2) transitions snap immediately without animation lag.
    m_ctrl.setProperty("level", 1)
    expect(near(m_ctrl.width(), prop(m_ctrl, "compactWidth")),
           f"level 0 -> 1 snaps immediately to compactWidth ({m_ctrl.width()} vs {prop(m_ctrl, 'compactWidth')})")
    m_ctrl.setProperty("level", 2)
    expect(near(m_ctrl.width(), 0), f"level 1 -> 2 snaps immediately to 0 ({m_ctrl.width()})")
    m_ctrl.setProperty("level", 0)
    expect(near(m_ctrl.width(), w_full), f"level 2 -> 0 snaps immediately back to fullWidth ({m_ctrl.width()} vs {w_full})")
    # With motion unset (reduced/instant path), switching back to Dwindle snaps immediately.
    m_ctrl.setProperty("motion", None)
    m_ctrl.setProperty("mode", "dwindle")
    expect(near(m_ctrl.width(), prop(m_ctrl, "fullWidth")) and m_ctrl.width() < w_full,
           f"without motion / reduced motion, mode width snaps immediately to Dwindle ({m_ctrl.width()})")
    # Also verify no FrameAnimation exists in LayoutControl.qml.
    lc_src = staged_source("LayoutControl.qml") or ""
    expect("FrameAnimation" not in lc_src and "motion.animate" in lc_src,
           "LayoutControl.qml uses Motion tokens without FrameAnimation and gates on motion.animate")
else:
    expect(False, "Motion LayoutControl fixture loads")

# FE-5: verify main.qml anchors layoutMenuPopup to layoutMenuAnchor (from layoutControl, not pill)
# and test main.qml's layoutMenuAnchorRect screen-edge clamping helper in real QML.
main_src = staged_source("main.qml") or ""
expect("visualParent: layoutMenuAnchor" in main_src and "visualParent: pill" in main_src
       and main_src.count("visualParent: pill") == 1,
       "main.qml keeps calendar popup on pill and anchors layoutMenuPopup to layoutMenuAnchor")
expect("border.width: root.popupOpen ? m.hairline : 0" in main_src
       and "border.width: root.popupOpen ? 1 : 0" not in main_src
       and not re.search(r"^\s*height:\s*1\b", main_src, re.MULTILINE),
       "main.qml uses m.hairline for pill open border and spacer/hairline heights instead of literal 1 px")
cal_src = staged_source("CalendarView.qml") or ""
expect(cal_src.count("implicitHeight: m.hairline") >= 2
       and not re.search(r"^\s*implicitHeight:\s*1\b", cal_src, re.MULTILINE),
       "CalendarView.qml uses m.hairline for hairline dividers")
expect(icontrol is not None and ilook is not None and evaluated(ilook, "border.width") == evaluated(icontrol, "metrics.hairline"),
       "LayoutControl opener capsule border uses metrics.hairline")
if icontrol is not None and ilook is not None:
    evaluated(icontrol, "metrics.screenScale = 1.5")
    QTest.qWait(10)
    expect(near(evaluated(ilook, "border.width"), 1.0 / 1.5),
           f"LayoutControl opener capsule border snaps to 1 device px at 1.5x HiDPI ({evaluated(ilook, 'border.width')})")
    evaluated(icontrol, "metrics.screenScale = 0")
anchor_fn = re.search(r"function layoutMenuAnchorRect\([^\n]+\n(?:    [^\n]*\n)+?    \}", main_src)
if anchor_fn is not None:
    ANCHOR_FIXTURE = "import QtQuick\nQtObject {\n    " + anchor_fn.group(0) + "\n}\n"
    acomp = QQmlComponent(view.engine())
    acomp.setData(ANCHOR_FIXTURE.encode(), QUrl.fromLocalFile(str(ui / "LayoutMenuAnchorFixture.qml")))
    aobj = acomp.create()
    fixtures.append((acomp, aobj))
    if aobj is not None:
        # 1. Centered top bar (pill at 600..840, layoutControl at local x=18 w=72 -> center 654; screen 0..1440, menu 260)
        mid = evaluated(aobj, "layoutMenuAnchorRect(18, 72, 260, 0, 1440, 600, 8)")
        mid_v = mid.toVariant() if hasattr(mid, "toVariant") else mid
        # Global center = 600 + mid_v['x'] + mid_v['width']/2 should equal 600 + 18 + 36 = 654 (NOT pill center 720)
        expect(mid_v is not None and abs((600 + mid_v["x"] + mid_v["width"] / 2) - 654) <= 1,
               f"layoutMenuAnchorRect centers directly over layoutControl rather than the whole pill ({mid_v})")
        # 2. Near left edge: control center at global x=46, menu 260 -> would go to -84, clamps to global x=8
        left = evaluated(aobj, "layoutMenuAnchorRect(10, 72, 260, 0, 1440, 0, 8)")
        left_v = left.toVariant() if hasattr(left, "toVariant") else left
        expect(left_v is not None and left_v["x"] == 8 and left_v["width"] == 260,
               f"layoutMenuAnchorRect clamps near the left screen edge without offscreen overflow ({left_v})")
        # 3. Near right edge: root at global x=1350, control center at 1396, menu 260 -> clamps right edge to 1440 - 8 = 1432
        right = evaluated(aobj, "layoutMenuAnchorRect(10, 72, 260, 0, 1440, 1350, 8)")
        right_v = right.toVariant() if hasattr(right, "toVariant") else right
        expect(right_v is not None and (1350 + right_v["x"] + right_v["width"]) == 1432,
               f"layoutMenuAnchorRect clamps near the right screen edge without offscreen overflow ({right_v})")
        # 4. Very narrow screen (200 px < 260 px menu): clamps cleanly to minLeft without NaN or inversion
        narrow = evaluated(aobj, "layoutMenuAnchorRect(10, 50, 260, 0, 200, 0, 8)")
        narrow_v = narrow.toVariant() if hasattr(narrow, "toVariant") else narrow
        expect(narrow_v is not None and narrow_v["x"] == 8,
               f"layoutMenuAnchorRect handles screens narrower than the menu cleanly ({narrow_v})")
    else:
        expect(False, "layoutMenuAnchorRect fixture loads: " + "; ".join(e.toString() for e in acomp.errors()))
else:
    expect(False, "main.qml defines layoutMenuAnchorRect for screen-edge clamping")

for _, item in fixtures:
    if item is not None:
        item.deleteLater()
QTest.qWait(20)
print(f"Layout control: {control_checks} checks, {control_failures} failures")
if control_failures:
    sys.exit(1)
