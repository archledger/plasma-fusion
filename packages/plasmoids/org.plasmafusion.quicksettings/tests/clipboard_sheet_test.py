#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""The clipboard sheet on Plasma's own clipboard model, offscreen, in a throw-away HOME.

QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 clipboard_sheet_test.py STAGE_HOME

The staged quick settings (tools/build.sh quicksettings) with Plasma's clipboard QML module
(plasma-workspace): the service (services/Clipboard.qml) on Klipper's HistoryModel, newest first,
search, stars shared with every other view of the history and kept in Klipper's own storage, choose,
edit, remove, clear; then the page (ClipboardPage.qml) by keyboard, and last its cover while
Presentation may be on (what Backend.qml's clipboardProtected and clipboardProtection make of it).
The history comes from this process's clipboard, as Klipper takes it from the session's.
"""

import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile

# Klipper's clipboard code asks the platform for X11 when the offscreen platform offers it, and
# crashes on its missing connection; and its history lives in the HOME it finds.
os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
os.environ.setdefault("QT_QUICK_BACKEND", "software")
HOME = tempfile.mkdtemp(prefix="pf-clipboard-")
for key in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME"):
    os.environ.pop(key, None)
os.environ["HOME"] = HOME
# Klipper's own confirmations (clear the history, remove a starred entry) answered "Continue" as a
# user who ticked "Do not ask again" (KMessageBox reads the application's config).
APP = "pfclipboardtest"
Path(HOME, ".config").mkdir(parents=True)
Path(HOME, ".config", APP + "rc").write_text(
    "[Notification Messages]\nklipperClearHistoryAskAgain=false\nklipperRemoveStarredItemAskAgain=false\n")
# Klipper keeps no images by default ("Always ignore images"); the user turns that off.
Path(HOME, ".config", "klipperrc").write_text("[General]\nIgnoreImages=false\n")

from PySide6.QtCore import QMetaObject, QMimeData, QObject, QPointF, QSortFilterProxyModel, Q_ARG, Q_RETURN_ARG, Qt, QUrl, Slot  # noqa: E402
from PySide6.QtGui import QAccessible, QColor, QCursor, QIcon, QImage  # noqa: E402
from PySide6.QtQml import QQmlComponent  # noqa: E402
from PySide6.QtQuick import QQuickItem, QQuickView  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402
from PySide6.QtWidgets import QApplication, QPushButton  # noqa: E402
import shiboken6  # noqa: E402


def fill(text, args):
    for i, a in enumerate(args):
        text = text.replace("%" + str(i + 1), str(a))
    return text


class Context(QObject):
    @Slot(str, result=str)
    @Slot(str, "QVariant", result=str)
    def i18n(self, text, *args):
        return fill(text, args)

    @Slot(str, str, result=str)
    @Slot(str, str, "QVariant", result=str)
    @Slot(str, str, "QVariant", "QVariant", result=str)
    def i18nc(self, context, text, *args):
        return fill(text, args)

    @Slot(str, str, str, "QVariant", result=str)
    @Slot(str, str, str, "QVariant", "QVariant", result=str)
    def i18ncp(self, context, singular, plural, count, *args):
        return fill(singular if count == 1 else plural, (count,) + args)


app = QApplication(sys.argv[:1])
app.setApplicationName(APP)
# Offscreen Qt has no desktop icon theme; Klipper needs one for its file-preview fallback.
QIcon.setThemeName("breeze")
stage_root = Path(sys.argv[1]).resolve()
stage = stage_root / ".local/share/plasma/plasmoids/org.plasmafusion.quicksettings/contents/ui"
if not (stage / "ClipboardPage.qml").exists():
    raise SystemExit(f"no staged quick settings with the clipboard sheet in {stage}")
repo_root = Path(__file__).resolve().parents[4]
plain_helper = stage_root / ".local/libexec/plasma-fusion/plasma-fusion-clipboard-plain"
if not plain_helper.is_file():
    plain_helper = repo_root / "packages/clipboard-plain/plasma-fusion-clipboard-plain"
if not plain_helper.is_file():
    raise SystemExit(f"no plasma-fusion-clipboard-plain helper at {plain_helper}")
sys.path.insert(0, str(repo_root / "packages/clipboard-plain/tests"))
from clipboard_plain_test import FakeWaylandClipboardServer  # noqa: E402
checks = 0


def check(condition, message):
    global checks
    assert condition, message
    checks += 1
    print("PASS", message)


def wait_for(predicate, message, timeout=5000):
    waited = 0
    while waited < timeout:
        if predicate():
            return
        QTest.qWait(20)
        waited += 20
    raise AssertionError(message)


def model_of(obj, name):
    return shiboken6.wrapInstance(shiboken6.getCppPointer(obj.findChild(QObject, name))[0], QSortFilterProxyModel)


def copy(text):
    before = filtered.rowCount() if "filtered" in globals() else 0
    app.clipboard().setText(text)
    QTest.qWait(150)
    return before


view = QQuickView()
translations = Context()
view.rootContext().setContextObject(translations)
harness = Path(HOME, "harness.qml")
harness.write_text(f'''
import QtQuick
import "{stage.as_uri()}"
import "{stage.as_uri()}/components"
import "{stage.as_uri()}/services" as Services
Item {{
    id: root
    width: 400
    height: 700
    property int closes: 0
    property int emojis: 0
    property int copyTexts: 0
    property string chosenUuid: ""
    property string plainCopied: ""
    property string snippetCopied: ""
    property string snippetsJson: ""
    // What Backend.qml gives the page for the clipboard's protection during Presentation
    // (global/Instances.qml): covered, and the protection period a reveal belongs to.
    property bool sheetProtected: false
    property int protection: 1
    // The card's colour in both palettes, for the frames the protection checks read.
    property bool dark: true
    Services.Exec {{ id: execRunner; objectName: "clipboardExec" }}
    Services.Clipboard {{ id: history; objectName: "clipboardService"; execService: execRunner }}
    FusionMetrics {{ id: fusionMetrics }}
    property bool touch: false
    property FusionPalette pal: FusionPalette {{ dark: root.dark; touch: root.touch }}
    Rectangle {{ anchors.fill: parent; color: root.dark ? "#192030" : "#f4f6fc" }}
    // What Backend.qml gives the page: the service, choose (on the clipboard, then the sheet
    // closes), plain-text and snippet copy, snippets persistence, the emoji selector and copy text
    // from the screen (the sheet closes first), and the clipboard's protection.
    QtObject {{
        id: stubBackend
        property string clipboardSnippets: root.snippetsJson
        property bool clipboardProtected: root.sheetProtected
        property int clipboardProtection: root.protection
        signal clipboardSnippetsRequested(string json)
        onClipboardSnippetsRequested: json => {{ root.snippetsJson = json; }}
        signal closeRequested()
        onCloseRequested: root.closes++
        property var clipboard: QtObject {{
            readonly property var service: history
            function choose(uuid) {{ history.choose(uuid); root.chosenUuid = uuid; stubBackend.closeRequested(); }}
            function copyPlainText(text, hint) {{ root.plainCopied = text; stubBackend.closeRequested(); }}
            function copySnippet(text) {{ root.snippetCopied = text; stubBackend.closeRequested(); }}
            function openEmoji() {{ root.emojis++; stubBackend.closeRequested(); }}
        }}
        property var session: QtObject {{
            function copyText() {{ root.copyTexts++; stubBackend.closeRequested(); }}
        }}
    }}
    // The sheet used to make a new page each time it opens; it now keeps the clipboard page and
    // resets it (PopupContent.qml, survey 4 2026-10-12). The test keeps a fresh page per show to
    // test the page itself; reset() is what the kept page gets on every open (checked below where
    // the page's state is driven).
    property bool pageShown: false
    Loader {{
        anchors.fill: parent
        active: root.pageShown
        focus: true
        sourceComponent: ClipboardPage {{
            objectName: "clipboardPage"
            backend: stubBackend
            pal: root.pal
            metrics: fusionMetrics
        }}
    }}
}}
''')
view.setSource(QUrl.fromLocalFile(str(harness)))
if view.status() == QQuickView.Error:
    raise SystemExit("Clipboard sheet failed to load: " + "; ".join(e.toString() for e in view.errors()))
root = view.rootObject()
view.resize(400, 700)
# The pointer away from the sheet: a tooltip under it would open a window of its own, which the
# offscreen platform makes the focus window (Wayland gives a tooltip no focus). Only there: the
# offscreen platform has no pointer, and a real one is never moved.
if app.platformName() == "offscreen":
    QCursor.setPos(5000, 5000)
view.show()
QTest.qWaitForWindowExposed(view)
service = root.findChild(QObject, "clipboardService")
filtered = model_of(root, "clipboardFiltered")


def items(item):
    yield item
    for child in item.childItems():
        yield from items(child)


def classes(item):
    """The item's meta object chain (its C++ bases included)."""
    names, mo = [], item.metaObject()
    while mo is not None:
        names.append(mo.className())
        mo = mo.superClass()
    return names


def rows():
    return [filtered.data(filtered.index(i, 0)) for i in range(filtered.rowCount())]


def uuid(row):
    return filtered.data(filtered.index(row, 0), 257)


def call(obj, name, *args, ret=None):
    qargs = [Q_ARG(type(a), a) for a in args]
    if ret is not None:
        return QMetaObject.invokeMethod(obj, name, Q_RETURN_ARG(ret), *qargs)
    return QMetaObject.invokeMethod(obj, name, *qargs)


# ---- the service on Klipper's model
check(service.property("sourceCount") == 0 and filtered.rowCount() == 0, "a new HOME starts with an empty history")
for text in ["alpha one", "Beta two", "Café crème (1)"]:
    copy(text)
wait_for(lambda: filtered.rowCount() == 3, "Klipper's model did not take the copied texts")
check(rows() == ["Café crème (1)", "Beta two", "alpha one"], "the history is newest first")

service.setProperty("query", "beta")
QTest.qWait(30)
check(rows() == ["Beta two"], "search finds an entry in any case")
service.setProperty("query", "creme (1")
QTest.qWait(30)
check(rows() == ["Café crème (1)"], "search ignores accents and takes brackets as text")
service.setProperty("query", "two alpha")
QTest.qWait(30)
check(rows() == [], "search needs every word in the same entry")
service.setProperty("query", "")
QTest.qWait(30)

img = QImage(40, 30, QImage.Format_RGB32)
img.fill(QColor("#2f6fdf"))
app.clipboard().setImage(img)
wait_for(lambda: filtered.rowCount() == 4, "Klipper's model did not take the copied image")
check(filtered.data(filtered.index(0, 0), 259) == 4, "an image is an image entry")


def picture_file():
    url = filtered.data(filtered.index(0, 0), 260)
    return Path(url.toLocalFile()) if url is not None and url.isLocalFile() else None


# Klipper writes the picture in the background.
wait_for(lambda: picture_file() is not None and picture_file().is_file(), "the image entry has no picture file")
check(QImage(str(picture_file())).size().width() == 40, "an image entry has its picture for the thumbnail")
service.setProperty("imageWords", "image picture")
service.setProperty("query", "picture")
QTest.qWait(30)
check(filtered.rowCount() == 1 and filtered.data(filtered.index(0, 0), 259) == 4, "an image is found by the word picture")
service.setProperty("query", "")
QTest.qWait(30)

beta = uuid(2)
call(service, "setStarred", beta, True)
QTest.qWait(50)
check(service.property("starredCount") == 1, "a star counts")
# A second view of the history (as the stock Clipboard widget's) sees the same star.
other_component = QQmlComponent(view.engine(), QUrl.fromLocalFile(str(stage / "services/Clipboard.qml")))
other = other_component.create()
other_model = model_of(other, "clipboardFiltered")
starred_rows = [other_model.data(other_model.index(i, 0)) for i in range(other_model.rowCount())
                if other_model.data(other_model.index(i, 0), 262)]
check(starred_rows == ["Beta two"], "another view of the history shows the same star")
service.setProperty("starredOnly", True)
QTest.qWait(30)
check(rows() == ["Beta two"] and other_model.rowCount() == 4, "Starred shows the starred entries in this view only")
service.setProperty("starredOnly", False)
QTest.qWait(30)
# Klipper keeps stars in its own database: a new process on the same HOME finds the star.
probe = subprocess.run([sys.executable, "-c", f'''
import os, sys
os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
from PySide6.QtCore import QUrl
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine
app = QGuiApplication(sys.argv[:1])
engine = QQmlEngine()
c = QQmlComponent(engine, QUrl.fromLocalFile({str(stage / "services/Clipboard.qml")!r}))
o = c.create()
print(o.property("starredCount") if o else "error " + str([e.toString() for e in c.errors()]))
'''], capture_output=True, text=True, timeout=60, env=dict(os.environ, QT_QPA_PLATFORM="offscreen"))
check(probe.stdout.strip().splitlines()[-1:] == ["1"], "the star is kept in Klipper's storage (" + probe.stdout.strip() + ")")

alpha = uuid(3)
call(service, "choose", alpha)
QTest.qWait(200)
check(app.clipboard().text() == "alpha one" and rows()[0] == "alpha one", "choosing puts the entry on the clipboard and at the top")

new = call(service, "edit", uuid(0), "alpha edited", ret=str)
QTest.qWait(200)
check(new != "" and rows()[0] == "alpha edited" and app.clipboard().text() == "alpha edited",
      "editing replaces the text and puts it on the clipboard")

count = filtered.rowCount()
call(service, "remove", uuid(filtered.rowCount() - 1))
QTest.qWait(100)
# Plasma 6.8.2 still asks for starred entries despite the remembered answer. Exercise
# that confirmation when shown, without accepting any unrelated dialog or skipping removal.
confirmation = app.activeModalWidget()
if confirmation is not None:
    check(confirmation.windowTitle() == "Remove Starred Item", "removal asks to delete a starred item")
    delete_buttons = [button for button in confirmation.findChildren(QPushButton)
                      if button.text().replace("&", "") == "Delete"]
    check(len(delete_buttons) == 1, "the confirmation has one Delete button")
    QTest.mouseClick(delete_buttons[0], Qt.LeftButton)
    QTest.qWait(100)
check(filtered.rowCount() == count - 1, "remove takes one entry out")

# The hint after choosing and Klipper plain-text D-Bus calls: stand-ins on the private bus that
# record what was asked of the on-screen display and org.kde.klipper. klipper_state deliberately
# returns stale/synthetic history strings to prove stripFormatting() reads the live Wayland
# selection through plasma-fusion-clipboard-plain rather than getClipboardContents() or currentText.
shown = Path(HOME, "osd.txt")
klipper_log = Path(HOME, "klipper.txt")
klipper_state = Path(HOME, "klipper_current.txt")
klipper_state.write_text("Stale history text")
osd = subprocess.Popen([sys.executable, "-c", f'''
from pathlib import Path
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib
DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
osd_name = dbus.service.BusName("org.kde.plasmashell", bus)
klipper_name = dbus.service.BusName("org.kde.klipper", bus)
class Osd(dbus.service.Object):
    @dbus.service.method("org.kde.osdService", in_signature="ss")
    def showText(self, icon, text):
        open({str(shown)!r}, "a").write(icon + "|" + text + "\\n")
class Klipper(dbus.service.Object):
    @dbus.service.method("org.kde.klipper.klipper", out_signature="s")
    def getClipboardContents(self):
        return Path({str(klipper_state)!r}).read_text()
    @dbus.service.method("org.kde.klipper.klipper", in_signature="s")
    def setClipboardContents(self, text):
        open({str(klipper_log)!r}, "a").write(text + "\\n")
Osd(bus, "/org/kde/osdService")
Klipper(bus, "/klipper")
GLib.MainLoop().run()
'''])
def run_live_strip(payloads, expected_klipper, expected_osd, label, *, klipper_stale="Stale history text"):
    klipper_state.write_text(klipper_stale)
    shown.write_text("")
    klipper_log.write_text("")
    with tempfile.TemporaryDirectory(prefix="pf-wl-clip-") as wdir:
        sock = Path(wdir) / "wayland-live"
        srv = FakeWaylandClipboardServer(sock, selection_payloads=payloads)
        srv.start()
        try:
            cmd = (
                f"XDG_RUNTIME_DIR={shlex.quote(wdir)} WAYLAND_DISPLAY=wayland-live "
                f"{shlex.quote(sys.executable)} {shlex.quote(str(plain_helper))} read"
            )
            service.setProperty("plainHelperCommandOverride", cmd)
            call(service, "stripFormatting")
            wait_for(lambda: shown.read_text().strip() != "", f"{label}: did not show OSD")
            QTest.qWait(80)
        finally:
            srv.stop()
    check(klipper_log.read_text().strip() == expected_klipper
          and shown.read_text().strip() == expected_osd,
          f"{label} (klipper={klipper_log.read_text().strip()!r}, osd={shown.read_text().strip()!r})")

try:
    import dbus
    session = dbus.SessionBus()
    wait_for(lambda: session.name_has_owner("org.kde.plasmashell") and session.name_has_owner("org.kde.klipper"),
             "the on-screen display and klipper stand-ins did not start")
    call(service, "showPasteHint")
    wait_for(lambda: shown.exists() and shown.read_text() != "", "nothing was asked of the on-screen display")
    check(shown.read_text().strip() == "edit-paste|Copied, press Ctrl+V to paste",
          "after choosing, the on-screen display says to press Ctrl+V")
    shown.write_text("")
    klipper_log.write_text("")
    call(service, "copyText", "Plain hello", "Plain text copied, press Ctrl+V to paste")
    wait_for(lambda: shown.read_text().strip() != "" and klipper_log.read_text().strip() != "",
             "copyText did not reach klipper or OSD")
    check(klipper_log.read_text().strip() == "Plain hello"
          and shown.read_text().strip() == "edit-paste|Plain text copied, press Ctrl+V to paste",
          "copyText sets plain clipboard contents via Klipper D-Bus and shows OSD")

    # Service path: live Wayland clipboard validation across rich text, images, files, secrets, empty.
    run_live_strip(
        {"text/html": b"<b>Formatted</b>", "text/plain;charset=utf-8": "Formatted live text".encode("utf-8")},
        "Formatted live text",
        "edit-paste|Plain text ready, press Ctrl+V to paste",
        "stripFormatting reads live Wayland text/plain from rich clipboard and rewrites as plain text",
    )
    run_live_strip(
        {"image/png": b"\x89PNG\r\n\x1a\n"},
        "",
        "edit-paste|Clipboard has no text",
        "stripFormatting leaves image-only clipboard untouched even when Klipper row 0 is synthetic dimensions",
        klipper_stale="▨ 40x30",
    )
    run_live_strip(
        {"image/png": b"\x89PNG\r\n\x1a\n"},
        "",
        "edit-paste|Clipboard has no text",
        "stripFormatting leaves image-only clipboard untouched when Klipper ignores images (stale text in history)",
        klipper_stale="Previous text before image copy",
    )
    run_live_strip(
        {"text/uri-list": b"file:///tmp/shot.png\r\n"},
        "",
        "edit-paste|Clipboard has no text",
        "stripFormatting leaves copied file URI list untouched",
        klipper_stale="file:///tmp/shot.png",
    )
    run_live_strip(
        {"text/plain;charset=utf-8": b"hunter2", "x-kde-passwordManagerHint": b"secret"},
        "",
        "edit-paste|Protected clipboard entry left unchanged",
        "stripFormatting leaves password-manager secret untouched without writing to Klipper history",
    )
    run_live_strip(
        None,
        "",
        "edit-paste|Clipboard has no text",
        "stripFormatting with empty live clipboard ignores stale Klipper history and reports no text",
    )

    # Backend.qml fallback path (when services/Clipboard.qml is unavailable / null), run in a
    # clean subprocess so Backend.qml's Plasma service loaders stay isolated from the sheet view.
    fallback_probe = subprocess.run([sys.executable, "-c", f'''
import os, shlex, sys, tempfile
from pathlib import Path
os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
os.environ.setdefault("QT_QUICK_BACKEND", "software")
sys.path.insert(0, {str(repo_root / "packages/clipboard-plain/tests")!r})
from clipboard_plain_test import FakeWaylandClipboardServer
from PySide6.QtCore import QMetaObject, QObject, QUrl, Slot
from PySide6.QtQml import QQmlComponent, QQmlEngine
from PySide6.QtTest import QTest
from PySide6.QtWidgets import QApplication
class Ctx(QObject):
    @Slot(str, result=str)
    def i18n(self, t): return t
    @Slot(str, str, result=str)
    def i18nc(self, c, t): return t
app = QApplication(sys.argv[:1])
engine = QQmlEngine()
ctx = Ctx()
engine.rootContext().setContextObject(ctx)
comp = QQmlComponent(engine, QUrl.fromLocalFile({str(stage / "Backend.qml")!r}))
backend = comp.create()
assert backend is not None, [e.toString() for e in comp.errors()]
loader = backend.findChild(QObject, "clipboardLoader")
loader.setProperty("active", False)
def wait(pred, msg):
    for _ in range(250):
        if pred(): return
        QTest.qWait(20)
    raise AssertionError(msg)
wait(lambda: backend.property("execService") is not None and backend.property("clipboard").property("service") is None,
     "Backend.qml did not reach exec-ready + service-null state")
shown = Path({str(shown)!r})
klog = Path({str(klipper_log)!r})
kstate = Path({str(klipper_state)!r})
cases = [
    ({{"text/html": b"<i>Fallback</i>", "text/plain;charset=utf-8": b"Fallback live text"}},
     "Stale history text", "Fallback live text", "edit-paste|Plain text ready, press Ctrl+V to paste"),
    ({{"image/png": b"\\x89PNG\\r\\n\\x1a\\n"}},
     "Previous text before image copy", "", "edit-paste|Clipboard has no text"),
    (None, "Stale history text", "", "edit-paste|Clipboard has no text"),
]
for payloads, stale, exp_k, exp_osd in cases:
    kstate.write_text(stale)
    shown.write_text("")
    klog.write_text("")
    with tempfile.TemporaryDirectory(prefix="pf-wl-fb-") as wdir:
        srv = FakeWaylandClipboardServer(Path(wdir) / "wayland-fb", selection_payloads=payloads)
        srv.start()
        try:
            cmd = (
                f"XDG_RUNTIME_DIR={{shlex.quote(wdir)}} WAYLAND_DISPLAY=wayland-fb "
                f"{{shlex.quote(sys.executable)}} {{shlex.quote({str(plain_helper)!r})}} read"
            )
            backend.setProperty("plainClipboardCommandOverride", cmd)
            QMetaObject.invokeMethod(backend.property("clipboard"), "stripFormatting")
            wait(lambda: shown.read_text().strip() != "", "fallback OSD missing")
            QTest.qWait(80)
        finally:
            srv.stop()
    assert klog.read_text().strip() == exp_k, f"klipper={{klog.read_text().strip()!r}} != {{exp_k!r}}"
    assert shown.read_text().strip() == exp_osd, f"osd={{shown.read_text().strip()!r}} != {{exp_osd!r}}"
print("FALLBACK_OK")
'''], capture_output=True, text=True, timeout=60, env=dict(os.environ, QT_QPA_PLATFORM="offscreen"))
    check(fallback_probe.returncode == 0 and "FALLBACK_OK" in fallback_probe.stdout,
          "Backend.qml fallback stripFormatting validates live Wayland clipboard for rich text, image, and empty"
          f" (rc={fallback_probe.returncode}, stderr={fallback_probe.stderr.strip()[-200:]!r})")
finally:
    osd.terminate()
    osd.wait(timeout=5)

# ---- the page, by keyboard
copy("gamma three")
copy("delta four")
wait_for(lambda: filtered.rowCount() == count + 1, "the new copies did not arrive")
root.setProperty("pageShown", True)
QTest.qWait(100)
page = root.findChild(QObject, "clipboardPage")
lst = root.findChild(QObject, "clipboardList")
search = root.findChild(QObject, "clipboardSearch")
first = page.property("firstFocusItem")
check(first is not None and first.objectName() == "clipboardList", "the list takes the focus first when there are entries")
QMetaObject.invokeMethod(first, "forceActiveFocus")
QTest.qWait(50)
check(lst.property("currentIndex") == 0 and lst.property("activeFocus"), "the newest entry is current")
QTest.keyClick(view, Qt.Key_Down)
QTest.keyClick(view, Qt.Key_Down)
check(lst.property("currentIndex") == 2, "Down moves through the entries")
QTest.keyClick(view, Qt.Key_Up)
QTest.keyClick(view, Qt.Key_Up)
check(lst.property("currentIndex") == 0, "Up moves back")
QTest.keyClick(view, Qt.Key_Up)
check(search.property("activeFocus"), "Up on the first entry goes to the search field")
QTest.keyClick(view, Qt.Key_Down)
check(lst.property("activeFocus"), "Down from the search field goes to the list")
for ch in "gam":
    QTest.keyClick(view, ch)
QTest.qWait(50)
check(search.property("text") == "gam" and search.property("activeFocus"), "typing on the list goes to the search field")
check(rows() == ["gamma three"], "the list shows what matches")
QTest.keyClick(view, Qt.Key_Return)
QTest.qWait(150)
check(app.clipboard().text() == "gamma three" and root.property("closes") == 1,
      "Enter in the search field chooses the first match and closes the sheet")
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(50)
check(search.property("text") == "" and filtered.rowCount() > 1, "Escape clears the search")
check(lst.property("activeFocus"), "... and goes back to the list")
lst.setProperty("currentIndex", 1)
spaced = rows()[1]
QTest.keyClick(view, Qt.Key_Space)
QTest.qWait(150)
check(app.clipboard().text() == spaced and root.property("closes") == 2 and search.property("text") == "",
      "Space chooses the current entry, as Enter (not a space typed into the search)")

before = filtered.rowCount()
lst.setProperty("currentIndex", 1)
victim = rows()[1]
QTest.keyClick(view, Qt.Key_Delete)
QTest.qWait(100)
check(filtered.rowCount() == before - 1 and victim not in rows(), "Delete removes the current entry")

lst.setProperty("currentIndex", 0)
QTest.keyClick(view, Qt.Key_Right)
QTest.qWait(50)
check(page.property("expandedUuid") == uuid(0), "Right opens the current entry's actions")
# ---- The open entry's action buttons reach the touch minimum in touch mode (the sheet is the
# touch surface in tablet posture; the actions come from TextButton.qml, whose target grows there).
root.setProperty("touch", True)
QTest.qWait(100)
buttons = [i for i in items(page) if i.isVisible() and "QQuickAbstractButton" in classes(i)]
small = [(i.objectName() or str(i.property("text") or "")[:24], round(i.width(), 1), round(i.height(), 1))
         for i in buttons if i.width() + 0.5 < 44 or i.height() + 0.5 < 44]
check(len(buttons) >= 3 and not small,
      "touch mode: the entry's action buttons reach 44 x 44 (%d buttons, small: %r)" % (len(buttons), small))
root.setProperty("touch", False)
QTest.qWait(50)
starred_before = service.property("starredCount")
QTest.keyClick(view, Qt.Key_Return)
QTest.qWait(50)
check(service.property("starredCount") == starred_before + 1, "Enter presses the first action, Star")
QTest.keyClick(view, Qt.Key_Right)
check(page.property("actionIndex") == 1 and lst.property("activeFocus"), "Right moves to the next action, the list keeping the focus")
QTest.keyClick(view, Qt.Key_Left)
QTest.keyClick(view, Qt.Key_Left)
check(page.property("expandedUuid") == "", "Left past the first action closes them")
QTest.keyClick(view, Qt.Key_Right)
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(50)
check(page.property("expandedUuid") == "" and lst.property("activeFocus"), "Escape closes them again")

call(page, "openMode", "qr", 0)
QTest.qWait(100)
qr = page.property("modeFocus")
check(page.property("mode") == "qr" and qr is not None and qr.property("activeFocus"), "the QR code view opens with the focus")
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(50)
check(page.property("mode") == "list", "Escape goes back from the QR code to the list")

call(page, "openMode", "edit", 0)
QTest.qWait(100)
editor = root.findChild(QObject, "clipboardEditor")
check(editor is not None and editor.property("text") == rows()[0], "the editor opens with the entry's text")
editor.setProperty("text", "edited from the sheet")
save = root.findChild(QObject, "clipboardSave")
QMetaObject.invokeMethod(save, "clicked")
QTest.qWait(200)
check(page.property("mode") == "list" and rows()[0] == "edited from the sheet" and app.clipboard().text() == "edited from the sheet",
      "Save keeps the edited text on the clipboard")

call(page, "openMode", "edit", 0)
QTest.qWait(100)
editor = root.findChild(QObject, "clipboardEditor")
QTest.keyClick(view, Qt.Key_End)
for ch in " ok":
    QTest.keyClick(view, ch)
check(editor.property("text") == "edited from the sheet ok", "the editor takes typing")
QTest.keyClick(view, Qt.Key_Return)
QTest.qWait(200)
check(page.property("mode") == "list" and rows()[0] == "edited from the sheet ok", "Enter in the editor saves")
call(page, "openMode", "edit", 0)
QTest.qWait(100)
for ch in "zz":
    QTest.keyClick(view, ch)
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(100)
check(page.property("mode") == "list" and rows()[0] == "edited from the sheet ok", "Escape leaves the editor without saving")
QTest.qWait(50)
check(lst.property("activeFocus"), "... with the focus back on the list")
QTest.keyClick(view, Qt.Key_Tab)
QTest.qWait(50)
check(not lst.property("activeFocus"), "Tab leaves the list")

emoji = root.findChild(QObject, "clipboardEmoji")
QMetaObject.invokeMethod(emoji, "clicked")
check(root.property("emojis") == 1, "the Emoji button asks for the emoji selector")

# The copy-text button (Popups board): in the header before Emoji, quick settings' own copy-text
# glyph and name, and it copies text from the screen, the sheet closing first.
copy_text = root.findChild(QQuickItem, "clipboardCopyText")
icons = (stage / "components" / "Icons.js").read_text()
glyph = icons.split("var copyText = \"", 1)[1].split("\"", 1)[0]
drawn = [i.property("path") for i in items(copy_text) if i.property("path")] if copy_text is not None else []
check(copy_text is not None and copy_text.isVisible() and copy_text.property("text") == "Copy text from the screen"
      and drawn == [glyph], "the header's copy-text button: named, with quick settings' copy-text glyph (%r)" % drawn)
emoji_item = root.findChild(QQuickItem, "clipboardEmoji")
if copy_text is not None:
    check(copy_text.mapToScene(QPointF(0, 0)).x() + copy_text.width() <= emoji_item.mapToScene(QPointF(0, 0)).x()
          and copy_text.height() == 32, "... before the Emoji button, 32 px as it")
    closes = root.property("closes")
    QMetaObject.invokeMethod(copy_text, "clicked")
    check(root.property("copyTexts") == 1 and root.property("closes") == closes + 1,
          "a click copies text from the screen, the sheet closing first")
    root.setProperty("touch", True)
    QTest.qWait(50)
    check(copy_text.width() >= 44 and copy_text.height() >= 44,
          "in touch mode its target is 44 px (%gx%g)" % (copy_text.width(), copy_text.height()))
    root.setProperty("touch", False)
    QTest.qWait(50)

# The rows are the list's delegates, not QObject children: reach the first one's star through it.
first_row = QMetaObject.invokeMethod(lst, "itemAtIndex", Q_RETURN_ARG(QQuickItem), Q_ARG(int, 0))
star = first_row.findChild(QObject, "clipboardStar")
check(star.property("toolTip") != "", "with a pointer, a row's star has its tooltip")
root.setProperty("touch", True)
QTest.qWait(50)
check(star.property("toolTip") == "" and star.property("text") != "",
      "in touch mode it has none (a tap would leave it over the row's actions), and keeps its name")
root.setProperty("touch", False)

# A copied file: its row shows the file's preview from Klipper's preview provider, which answers
# an empty picture unless it is asked for a width and a height (the ThinkPad showed an empty tile).
shot = Path(HOME, "shot.png")
picture = QImage(64, 48, QImage.Format_RGB32)
picture.fill(QColor("#3b56a0"))
picture.save(str(shot))
files = QMimeData()
files.setUrls([QUrl.fromLocalFile(str(shot))])
app.clipboard().setMimeData(files)
wait_for(lambda: filtered.data(filtered.index(0, 0), 259) == 8, "Klipper's model did not take the copied file")
lst.setProperty("currentIndex", 0)
file_row = QMetaObject.invokeMethod(lst, "itemAtIndex", Q_RETURN_ARG(QQuickItem), Q_ARG(int, 0))
preview = file_row.findChild(QObject, "clipboardThumbnail")
check(preview is not None and preview.property("visible"), "a copied file's row has a preview")
# (the Image's status enum does not reach Python; its progress does)
wait_for(lambda: preview.property("progress") == 1.0, "the file's preview did not load")
QTest.qWait(200)
check(preview.property("implicitWidth") > 0 and preview.property("implicitHeight") > 0,
      "the preview has a picture (%sx%s)" % (preview.property("implicitWidth"), preview.property("implicitHeight")))

starred = service.property("starredCount")
call(service, "clearHistory")
QTest.qWait(200)
check(filtered.rowCount() == starred and service.property("starredCount") == starred,
      "Clear all (after Klipper's confirmation) keeps the starred entries")

# The kept page's per-open reset(): the sheet calls it when the page becomes visible again
# (PopupContent.qml); a fresh page had all of this by construction.
copy("reset probe")
search = root.findChild(QObject, "clipboardSearch")
call(search, "insert", 0, "sum")
call(page, "openMode", "edit", 0)
QTest.qWait(100)
call(page, "reset")
QTest.qWait(100)
check(search.property("text") == "", "reset(): the search is cleared")
check(page.property("mode") == "list", "reset(): the page is back in list mode")
check(lst.property("currentIndex") == 0, "reset(): the newest entry is current")

# ---- Clipboard & Snippets 2.0: tabs, plain-text action, save snippet, snippets CRUD, Alt+1..9
copy("second entry 8080")
copy("first rich entry")
wait_for(lambda: filtered.rowCount() >= 2 and rows()[0] == "first rich entry",
         "history did not receive plain/snippet test entries")
call(page, "reset")
QTest.qWait(80)

all_tab = root.findChild(QQuickItem, "clipboardTab-all")
snippets_tab = root.findChild(QQuickItem, "clipboardTab-snippets")
starred_tab = root.findChild(QQuickItem, "clipboardTab-starred")
check(all_tab is not None and all_tab.isVisible() and snippets_tab is not None and snippets_tab.isVisible(),
      "All and Snippets tabs are always visible in list mode")
check(page.property("activeTab") == "all", "page opens on All tab after reset()")
if service.property("starredCount") > 0:
    check(starred_tab is not None and starred_tab.isVisible(), "Starred tab appears when starred entries exist")
    QMetaObject.invokeMethod(starred_tab, "clicked")
    QTest.qWait(50)
    check(page.property("activeTab") == "starred" and bool(service.property("starredOnly")),
          "clicking Starred tab switches to starred history")
    QMetaObject.invokeMethod(all_tab, "clicked")
    QTest.qWait(50)
    check(page.property("activeTab") == "all" and not bool(service.property("starredOnly")),
          "clicking All tab returns to full history")

# Plain text row action on text entry.
lst.setProperty("currentIndex", 0)
QMetaObject.invokeMethod(lst, "forceActiveFocus")
QTest.qWait(50)
QTest.keyClick(view, Qt.Key_Right)
QTest.qWait(80)
row0 = QMetaObject.invokeMethod(lst, "itemAtIndex", Q_RETURN_ARG(QQuickItem), Q_ARG(int, 0))
plain_btn = row0.findChild(QObject, "clipboardPlainText") if row0 is not None else None
save_snip_btn = row0.findChild(QObject, "clipboardSaveSnippet") if row0 is not None else None
check(plain_btn is not None and plain_btn.property("visible")
      and save_snip_btn is not None and save_snip_btn.property("visible"),
      "expanded text entry shows Plain text and Save snippet actions")
closes_before = root.property("closes")
QMetaObject.invokeMethod(plain_btn, "clicked")
QTest.qWait(80)
check(root.property("plainCopied") == "first rich entry" and root.property("closes") == closes_before + 1,
      "Plain text action copies entry text as plain text and closes sheet")

# Save snippet from history pre-fills inline snippet editor and saves into Snippets tab.
QMetaObject.invokeMethod(lst, "forceActiveFocus")
QTest.keyClick(view, Qt.Key_Right)
QTest.qWait(80)
row0 = QMetaObject.invokeMethod(lst, "itemAtIndex", Q_RETURN_ARG(QQuickItem), Q_ARG(int, 0))
save_snip_btn = row0.findChild(QObject, "clipboardSaveSnippet") if row0 is not None else None
QMetaObject.invokeMethod(save_snip_btn, "clicked")
QTest.qWait(100)
snip_title = root.findChild(QObject, "snippetTitle")
snip_tags = root.findChild(QObject, "snippetTags")
snip_body = root.findChild(QObject, "snippetBody")
snip_save = root.findChild(QObject, "snippetSave")
check(page.property("mode") == "snippetEdit" and snip_body is not None and snip_body.property("text") == "first rich entry",
      "Save snippet opens snippetEdit pre-filled with entry text")
check(snip_title is not None and snip_title.property("text") == "" and snip_tags is not None and snip_tags.property("text") == "",
      "Save snippet starts with empty title and tags")
snip_title.setProperty("text", "Saved entry")
snip_tags.setProperty("text", "history, quick")
QTest.qWait(40)
QMetaObject.invokeMethod(snip_save, "clicked")
QTest.qWait(100)
saved_items = json.loads(root.property("snippetsJson") or "[]")
check(page.property("mode") == "list" and page.property("activeTab") == "snippets" and len(saved_items) == 1
      and saved_items[0]["title"] == "Saved entry" and saved_items[0]["tags"] == ["history", "quick"],
      "saving snippet persists JSON and opens Snippets tab")

# Header buttons on Snippets tab: New shown, Clear all hidden.
snip_new = root.findChild(QQuickItem, "snippetNew")
clip_clear = root.findChild(QQuickItem, "clipboardClear")
check(snip_new is not None and snip_new.isVisible() and (clip_clear is None or not clip_clear.isVisible()),
      "Snippets tab shows New button and hides Clear all")

# Create new snippet via New button: blank body disables Save; token snippet saves cleanly.
QMetaObject.invokeMethod(snip_new, "clicked")
QTest.qWait(100)
snip_title = root.findChild(QObject, "snippetTitle")
snip_tags = root.findChild(QObject, "snippetTags")
snip_body = root.findChild(QObject, "snippetBody")
snip_save = root.findChild(QObject, "snippetSave")
check(page.property("mode") == "snippetEdit" and not snip_save.property("enabled"),
      "New snippet disables Save while body is blank")
snip_title.setProperty("text", "Daily log")
snip_tags.setProperty("text", "daily, ops")
snip_body.setProperty("text", "Log {{date}} {{time}} {{datetime}} {{1+1}}")
QTest.qWait(40)
check(bool(snip_save.property("enabled")), "Save enables once snippet body is non-empty")

# Touch targets inside snippetEdit reach >= 44 px.
root.setProperty("touch", True)
QTest.qWait(80)
edit_buttons = [i for i in items(page) if i.isVisible() and "QQuickAbstractButton" in classes(i)]
edit_small = [(i.objectName() or str(i.property("text") or "")[:24], round(i.width(), 1), round(i.height(), 1))
              for i in edit_buttons if i.width() + 0.5 < 44 or i.height() + 0.5 < 44]
check(len(edit_buttons) >= 2 and not edit_small,
      "touch mode: snippet editor buttons reach 44 x 44 (%d buttons, small: %r)" % (len(edit_buttons), edit_small))
root.setProperty("touch", False)
QTest.qWait(40)

QMetaObject.invokeMethod(snip_save, "clicked")
QTest.qWait(100)
snippets_list = root.findChild(QQuickItem, "snippetsList")
check(page.property("mode") == "list" and snippets_list is not None and snippets_list.isVisible()
      and snippets_list.property("count") == 2,
      "Snippets list shows newly created snippet at top")
srow0_tags = QMetaObject.invokeMethod(snippets_list, "itemAtIndex", Q_RETURN_ARG(QQuickItem), Q_ARG(int, 0))
tags_flow = srow0_tags.findChild(QQuickItem, "snippetTagsFlow") if srow0_tags is not None else None
check(tags_flow is not None and tags_flow.isVisible() and tags_flow.height() > 0,
      "tagged snippet renders visible tag pills in SnippetRow (QVariantList tags)")

# Search snippets by tag and choose via Enter to verify offline token expansion.
search = root.findChild(QObject, "clipboardSearch")
QMetaObject.invokeMethod(search, "forceActiveFocus")
QTest.qWait(40)
for ch in "ops":
    QTest.keyClick(view, ch)
QTest.qWait(60)
check(snippets_list.property("count") == 1, "searching snippets matches by tag")
closes_before = root.property("closes")
QTest.keyClick(view, Qt.Key_Return)
QTest.qWait(80)
expanded_copy = root.property("snippetCopied")
check(bool(re.fullmatch(r"Log \d{4}-\d{2}-\d{2} \d{2}:\d{2} \d{4}-\d{2}-\d{2} \d{2}:\d{2} \{\{1\+1\}\}", expanded_copy))
      and root.property("closes") == closes_before + 1,
      "choosing snippet expands date/time tokens deterministically without eval (%r)" % expanded_copy)
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(60)
check(search.property("text") == "" and snippets_list.property("count") == 2,
      "Escape clears snippet search and restores full snippet list")

# Snippet row actions: Edit, QR code, touch target check, and Remove.
QMetaObject.invokeMethod(snippets_list, "forceActiveFocus")
QTest.qWait(40)
snippets_list.setProperty("currentIndex", 0)
QTest.keyClick(view, Qt.Key_Right)
QTest.qWait(80)
root.setProperty("touch", True)
QTest.qWait(80)
snip_buttons = [i for i in items(page) if i.isVisible() and "QQuickAbstractButton" in classes(i)]
snip_small = [(i.objectName() or str(i.property("text") or "")[:24], round(i.width(), 1), round(i.height(), 1))
              for i in snip_buttons if i.width() + 0.5 < 44 or i.height() + 0.5 < 44]
check(len(snip_buttons) >= 5 and not snip_small,
      "touch mode: Snippets tab and expanded snippet actions reach 44 x 44 (%d buttons, small: %r)"
      % (len(snip_buttons), snip_small))
root.setProperty("touch", False)
QTest.qWait(40)

srow0 = QMetaObject.invokeMethod(snippets_list, "itemAtIndex", Q_RETURN_ARG(QQuickItem), Q_ARG(int, 0))
s_edit = srow0.findChild(QObject, "snippetEdit") if srow0 is not None else None
QMetaObject.invokeMethod(s_edit, "clicked")
QTest.qWait(100)
snip_title = root.findChild(QObject, "snippetTitle")
snip_tags = root.findChild(QObject, "snippetTags")
snip_save = root.findChild(QObject, "snippetSave")
check(snip_tags is not None and snip_tags.property("text") == "daily, ops",
      "editing a tagged snippet pre-fills its existing tags (%r)" % (snip_tags.property("text") if snip_tags else None))
snip_title.setProperty("text", "Daily log v2")
QMetaObject.invokeMethod(snip_save, "clicked")
QTest.qWait(100)
edited_items = json.loads(root.property("snippetsJson") or "[]")
check(edited_items[0]["title"] == "Daily log v2" and edited_items[0]["tags"] == ["daily", "ops"] and len(edited_items) == 2,
      "editing snippet updates it in place without dropping its tags")

# Snippet QR view + Escape return.
QMetaObject.invokeMethod(snippets_list, "forceActiveFocus")
QTest.keyClick(view, Qt.Key_Right)
QTest.qWait(80)
srow0 = QMetaObject.invokeMethod(snippets_list, "itemAtIndex", Q_RETURN_ARG(QQuickItem), Q_ARG(int, 0))
s_qr = srow0.findChild(QObject, "snippetQr") if srow0 is not None else None
QMetaObject.invokeMethod(s_qr, "clicked")
QTest.qWait(100)
check(page.property("mode") == "qr", "snippet QR code opens QR view")
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(80)
check(page.property("mode") == "list" and page.property("activeTab") == "snippets",
      "Escape from snippet QR returns to Snippets tab")

# Alt-hold badges and Alt+1..9 quick-pick on Snippets tab (with focus on search field too).
QMetaObject.invokeMethod(search, "forceActiveFocus")
QTest.qWait(40)
QTest.keyPress(view, Qt.Key_Alt)
QTest.qWait(50)
srow0 = QMetaObject.invokeMethod(snippets_list, "itemAtIndex", Q_RETURN_ARG(QQuickItem), Q_ARG(int, 0))
sbadge0 = srow0.findChild(QQuickItem, "snippetQuickBadge") if srow0 is not None else None
check(bool(page.property("altHeld")) and sbadge0 is not None and sbadge0.isVisible(),
      "holding Alt displays snippet quick-pick index badges")
QTest.keyRelease(view, Qt.Key_Alt)
QTest.qWait(50)
check(not bool(page.property("altHeld")) and not sbadge0.isVisible(),
      "releasing Alt hides snippet quick-pick index badges")

root.setProperty("snippetCopied", "")
closes_before = root.property("closes")
QTest.keyClick(view, Qt.Key_2, Qt.AltModifier)
QTest.qWait(80)
check(root.property("snippetCopied") == "first rich entry" and root.property("closes") == closes_before + 1
      and search.property("text") == "",
      "Alt+2 from search field quick-picks second snippet without typing into search")

# Remove snippet with Delete key.
QMetaObject.invokeMethod(snippets_list, "forceActiveFocus")
snippets_list.setProperty("currentIndex", 1)
QTest.qWait(40)
QTest.keyClick(view, Qt.Key_Delete)
QTest.qWait(80)
check(snippets_list.property("count") == 1, "Delete removes focused snippet")

# Oversized snippet body (> 16384 chars) shows visible error, disables Save, and retains draft.
before_json = root.property("snippetsJson")
QMetaObject.invokeMethod(snip_new, "clicked")
QTest.qWait(100)
snip_body = root.findChild(QObject, "snippetBody")
snip_save = root.findChild(QObject, "snippetSave")
snip_err = root.findChild(QQuickItem, "snippetError")
oversized_body = "x" * 16384 + "TAIL"
snip_body.setProperty("text", oversized_body)
QTest.qWait(40)
check(snip_err is not None and snip_err.isVisible() and not bool(snip_save.property("enabled")),
      "oversized snippet body shows error and disables Save")
QMetaObject.invokeMethod(snip_body, "forceActiveFocus")
QTest.qWait(30)
QTest.keyClick(view, Qt.Key_Return, Qt.ControlModifier)
QTest.qWait(80)
check(page.property("mode") == "snippetEdit" and snip_body.property("text") == oversized_body
      and root.property("snippetsJson") == before_json,
      "Ctrl+Enter with oversized snippet body retains draft without truncating or saving")
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(80)

# At 200-snippet capacity: new insert is blocked with visible error, while editing existing succeeds.
full_snippets = [{"id": f"cap-{i}", "title": f"Cap {i}", "tags": [], "body": f"Body {i}"} for i in range(200)]
root.setProperty("snippetsJson", json.dumps(full_snippets))
QTest.qWait(80)
QMetaObject.invokeMethod(snip_new, "clicked")
QTest.qWait(100)
snip_body = root.findChild(QObject, "snippetBody")
snip_save = root.findChild(QObject, "snippetSave")
snip_err = root.findChild(QQuickItem, "snippetError")
snip_body.setProperty("text", "201st snippet draft")
QTest.qWait(40)
check(snip_err is not None and snip_err.isVisible() and not bool(snip_save.property("enabled")),
      "at 200-snippet capacity, new snippet shows visible limit error and disables Save")
QMetaObject.invokeMethod(snip_body, "forceActiveFocus")
QTest.qWait(30)
QTest.keyClick(view, Qt.Key_Return, Qt.ControlModifier)
QTest.qWait(80)
after_cap = json.loads(root.property("snippetsJson"))
check(page.property("mode") == "snippetEdit" and len(after_cap) == 200 and after_cap[-1]["id"] == "cap-199",
      "Ctrl+Enter at 200-snippet capacity keeps editor open without evicting the last snippet")
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(80)
call(page, "openSnippetEditor", "cap-199", "Cap 199", "", "Body 199")
QTest.qWait(100)
snip_body = root.findChild(QObject, "snippetBody")
snip_save = root.findChild(QObject, "snippetSave")
snip_err = root.findChild(QQuickItem, "snippetError")
snip_body.setProperty("text", "Body 199 edited")
QTest.qWait(40)
check(bool(snip_save.property("enabled")) and (snip_err is None or not snip_err.isVisible()),
      "editing an existing snippet at 200-snippet capacity stays enabled")
QMetaObject.invokeMethod(snip_save, "clicked")
QTest.qWait(100)
after_edit = json.loads(root.property("snippetsJson"))
check(page.property("mode") == "list" and len(after_edit) == 200 and after_edit[-1]["body"] == "Body 199 edited",
      "saving an edited snippet at 200-snippet capacity updates it in place")
root.setProperty("snippetsJson", before_json)
QTest.qWait(60)

# Alt-hold badges, Alt+1..9 quick-pick, and bare-digit search preservation on History tab.
call(page, "reset")
QTest.qWait(80)
check(page.property("activeTab") == "all" and not bool(page.property("altHeld")),
      "reset() returns to All tab and clears altHeld")
QMetaObject.invokeMethod(lst, "forceActiveFocus")
QTest.qWait(40)
QTest.keyPress(view, Qt.Key_Alt)
QTest.qWait(50)
hrow0 = QMetaObject.invokeMethod(lst, "itemAtIndex", Q_RETURN_ARG(QQuickItem), Q_ARG(int, 0))
hbadge0 = hrow0.findChild(QQuickItem, "clipboardQuickBadge") if hrow0 is not None else None
check(bool(page.property("altHeld")) and hbadge0 is not None and hbadge0.isVisible(),
      "holding Alt displays history quick-pick index badges")
QTest.keyRelease(view, Qt.Key_Alt)
QTest.qWait(50)
check(not bool(page.property("altHeld")) and not hbadge0.isVisible(),
      "releasing Alt hides history quick-pick index badges")

# Bare digits MUST filter search and never trigger quick-pick.
closes_before = root.property("closes")
for ch in "8080":
    QTest.keyClick(view, ch)
QTest.qWait(60)
check(search.property("text") == "8080" and rows() == ["second entry 8080"]
      and root.property("closes") == closes_before,
      "bare digits (8080) type into search instead of quick-picking")
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(60)
check(search.property("text") == "" and filtered.rowCount() >= 2, "Escape restores history after digit search")

# Alt+2 quick-picks second history entry from list, Alt+1 quick-picks first from search field.
second_text = rows()[1]
closes_before = root.property("closes")
QTest.keyClick(view, Qt.Key_2, Qt.AltModifier)
QTest.qWait(150)
check(app.clipboard().text() == second_text and root.property("closes") == closes_before + 1,
      "Alt+2 quick-picks second history entry from list")
QMetaObject.invokeMethod(search, "forceActiveFocus")
QTest.qWait(40)
first_text = rows()[0]
closes_before = root.property("closes")
QTest.keyClick(view, Qt.Key_1, Qt.AltModifier)
QTest.qWait(150)
check(app.clipboard().text() == first_text and root.property("closes") == closes_before + 1
      and search.property("text") == "",
      "Alt+1 quick-picks first history entry while focus is in search field")

# ---- Covered while Presentation may be on (docs/parts/shell-quicksettings.md, "Presentation
# Privacy Curtain"). What Backend.qml gives the page is clipboardProtected (the sheet is covered)
# and clipboardProtection (the protection period a reveal belongs to). While covered, an
# explanation and Reveal once stand in for everything the sheet holds: nothing of it is drawn,
# named for assistive technology or reached by keys. The content is this process's clipboard.
MARK = "SYNTHETIC marker 6f1c0d of a covered sheet"
SNIPPET_MARK = "synthetic snippet body 9d2e7a"
DRAFT = " typed, unsaved"
QAccessible.setActive(True)  # the tree Qt builds for screen readers is read below


def same_item(a, b):
    return a is not None and b is not None and shiboken6.getCppPointer(a)[0] == shiboken6.getCppPointer(b)[0]


def focus_in(item):
    """Whether the keyboard focus is on `item` or below it."""
    at = view.activeFocusItem()
    while at is not None and not same_item(at, item):
        at = at.parentItem()
    return at is not None


def sheet_text():
    """All the text the sheet shows or names for assistive technology: the accessible tree Qt
    builds for the window (names, descriptions, values and text), and the text and tooltips of its
    items."""
    out = []

    def read(interface):
        if interface is None:
            return
        for kind in (QAccessible.Text.Name, QAccessible.Text.Description, QAccessible.Text.Value):
            if interface.text(kind):
                out.append(interface.text(kind))
        texts = interface.textInterface()
        if texts is not None and texts.characterCount() > 0:
            out.append(texts.text(0, texts.characterCount()))
        value = interface.valueInterface()
        if value is not None and value.currentValue() not in (None, ""):
            out.append(str(value.currentValue()))
        for i in range(interface.childCount()):
            read(interface.child(i))

    read(QAccessible.queryAccessibleInterface(view))
    for item in items(root):
        for name in ("text", "toolTip", "placeholderText", "displayText"):
            value = item.property(name)
            if isinstance(value, str) and value:
                out.append(value)
    return "\n".join(out)


def frame():
    return view.grabWindow().convertToFormat(QImage.Format_RGB32)


def pixels(img, x0, y0, x1, y1, accept):
    """Pixels of the frame inside the rectangle (in scene coordinates) whose colour `accept` takes."""
    # The offscreen grab can report a pixel ratio of 1 even at 200%. Use its actual
    # dimensions, keeping every device pixel for the marker and background checks.
    sx, sy = img.width() / view.width(), img.height() / view.height()
    x0, y0 = max(0, round(x0 * sx)), max(0, round(y0 * sy))
    x1, y1 = min(img.width(), round(x1 * sx)), min(img.height(), round(y1 * sy))
    data = img.constBits().tobytes()
    stride = img.bytesPerLine()
    return sum(1 for y in range(y0, y1) for x in range(x0, x1)
               if accept(data[y * stride + 4 * x + 2], data[y * stride + 4 * x + 1], data[y * stride + 4 * x]))


def magenta(img):
    """Pixels of the marker picture's colour."""
    return pixels(img, 0, 0, view.width(), view.height(), lambda r, g, b: r > 200 and b > 200 and g < 90)


def off_card(img, top):
    """Pixels below `top` that differ from the card's colour. `top` is the end of an item, and the
    focus ring of a control at its end reaches 4 px beyond it (FocusRing.qml)."""
    r, g, b = (25, 32, 48) if root.property("dark") else (244, 246, 252)
    return pixels(img, 0, top + 5, view.width(), view.height(),
                  lambda pr, pg, pb: abs(pr - r) + abs(pg - g) + abs(pb - b) > 12)


def drawn(img, item):
    """Pixels inside the item that differ from the card's colour."""
    r, g, b = (25, 32, 48) if root.property("dark") else (244, 246, 252)
    origin = item.mapToScene(QPointF(0, 0))
    return pixels(img, origin.x(), origin.y(), origin.x() + item.width(), origin.y() + item.height(),
                  lambda pr, pg, pb: abs(pr - r) + abs(pg - g) + abs(pb - b) > 60)


def type_text(text):
    """Typing as a keyboard does it (key clicks, which the fields report as edits); the offscreen
    platform gives lower case only."""
    for ch in text:
        QTest.keyClick(view, {" ": Qt.Key_Space, ",": Qt.Key_Comma, "-": Qt.Key_Minus}.get(ch) or getattr(Qt, "Key_" + ch.upper()))


def visible_buttons():
    return [i for i in items(page) if i.isVisible() and "QQuickAbstractButton" in classes(i)]


def back_button(reveal):
    return next(i for i in visible_buttons() if not same_item(i, reveal))


def shown_named(name):
    item = root.findChild(QQuickItem, name)
    return item is not None and item.isVisible()


def row_at(row):
    """The history list's delegate at `row`, or None: the rows are not object children of the sheet."""
    return QMetaObject.invokeMethod(lst, "itemAtIndex", Q_RETURN_ARG(QQuickItem), Q_ARG(int, row))


def cover_is_complete(what, first):
    """The first frame after the change is the cover as it settles: the explanation and the button
    are drawn, nothing else below, and nothing of the content is named."""
    QTest.qWait(200)
    accessible = sheet_text()
    assert MARK not in accessible, what + ": the marker is in the text assistive technology reads"
    assert SNIPPET_MARK not in accessible, what + ": the unsaved snippet is in the text assistive technology reads"
    assert DRAFT not in accessible, what + ": the unsaved edit is in the text assistive technology reads"
    check(True, what + ": the marker, the unsaved edit and the unsaved snippet are in none of the text "
                       "assistive technology reads")
    check(first == frame() and magenta(first) == 0 and off_card(first, cover.mapToScene(QPointF(0, cover.height())).y()) == 0
          and drawn(first, title) > 20 and drawn(first, note) > 20 and drawn(first, reveal) > 100,
          what + ": the first frame is the cover (explanation and button drawn, nothing below them, "
                 "no later frame brings anything back)")


# Shown first: the history holds a marker picture and a marker text.
picture = QImage(40, 30, QImage.Format_RGB32)
picture.fill(QColor("#ff00ff"))
app.clipboard().setImage(picture)
wait_for(lambda: filtered.rowCount() > 0 and filtered.data(filtered.index(0, 0), 259) == 4, "the marker picture did not reach the history")
copy(MARK)
wait_for(lambda: rows()[0] == MARK, "the marker text did not reach the history")
call(page, "reset")
QMetaObject.invokeMethod(lst, "forceActiveFocus")
wait_for(lambda: magenta(frame()) > 200, "the marker picture's thumbnail did not draw")
QTest.qWait(60)
check(MARK in sheet_text() and magenta(frame()) > 200, "shown: the sheet draws and names the marker text and its picture")
shown = frame()
history_shown = rows()
closes_shown = root.property("closes")

# An open sheet covers at once when the protection comes. The state is read in the same turn,
# before another frame or an input event: a view without the cover still exposes the fixture.
root.setProperty("sheetProtected", True)
first = frame()
exposed = MARK in sheet_text() or magenta(first) > 0
check(not exposed and first != shown,
      "the frame and the accessible text right after the change hold none of the fixture (exposed: %r, marker pixels: %d)"
      % (exposed, magenta(first)))
check(page.property("covered") is True, "an open sheet is covered at once when the protection comes (covered=%r)"
      % page.property("covered"))
cover = root.findChild(QQuickItem, "clipboardCover")
reveal = root.findChild(QQuickItem, "clipboardReveal")
title = root.findChild(QQuickItem, "clipboardCoverTitle")
note = root.findChild(QQuickItem, "clipboardCoverNote")
check(cover.isVisible() and reveal.isVisible() and reveal.property("text") == "Reveal once"
      and "Presentation" in title.property("text") and "Reveal once" in note.property("text"),
      "covered: the sheet explains the cover and offers Reveal once")
check(drawn(first, title) > 20 and drawn(first, note) > 20 and drawn(first, reveal) > 200,
      "covered: the explanation and the button are drawn in the first frame")
check(off_card(first, cover.mapToScene(QPointF(0, cover.height())).y()) == 0,
      "covered: nothing else is drawn below the cover (no search, tabs, rows or footer)")
cover_is_complete("covered", first)
check(not lst.isVisible() and lst.property("count") == 0 and row_at(0) is None
      and not any(shown_named(name) for name in ("clipboardSearch", "clipboardTabs", "snippetsList", "clipboardClear",
                                                 "clipboardCopyText", "clipboardEmoji", "snippetNew")),
      "covered: no row is made, and the list, the search field, the tabs and the header's and footer's buttons are gone")
# The header's and footer's buttons are disabled as well as gone: none can be focused while covered.
# (On the button itself: a disabled parent does not keep an item from taking the focus.)
aux = [next(i for i in items(page) if i.property("text") == "Clipboard settings")]
aux += [root.findChild(QQuickItem, name) for name in ("clipboardCopyText", "clipboardEmoji", "snippetNew", "clipboardClear")]
check(all(i.property("enabled") is False for i in aux), "covered: the header's four buttons and the footer's button are disabled")
for i in aux:
    QMetaObject.invokeMethod(i, "forceActiveFocus")
check(not any(i.property("activeFocus") for i in aux), "covered: none of them takes the focus")
reveal.forceActiveFocus(Qt.TabFocusReason)
check(root.findChild(QQuickItem, "clipboardTab-starred") is None, "covered: nothing says that entries are starred")
buttons = visible_buttons()
check(len(buttons) == 2 and any(same_item(i, reveal) for i in buttons) and page.property("mode") == "list",
      "covered: Back and Reveal once are the sheet's only controls (%d)" % len(buttons))
check(same_item(page.property("firstFocusItem"), reveal) and reveal.property("activeFocus") is True
      and bool(reveal.property("visualFocus")), "covered: Reveal once has the focus, with its ring")
interface = QAccessible.queryAccessibleInterface(reveal)
check(interface is not None and interface.role().name == "Button" and interface.text(QAccessible.Text.Name) == "Reveal once"
      and interface.state().focused and interface.state().focusable and not interface.state().invisible,
      "covered: assistive technology finds Reveal once as a focused button")
interface = QAccessible.queryAccessibleInterface(title)
check(interface is not None and interface.text(QAccessible.Text.Name) == title.property("text")
      and not interface.state().invisible, "covered: assistive technology reads the explanation")

# Keys reach nothing of the content. The hidden list is out of the tab chain, and it takes no
# focus at all, so no key can come to it.
QMetaObject.invokeMethod(lst, "forceActiveFocus")
check(lst.property("activeFocus") is False, "covered: the hidden list takes no focus")
for key, modifiers in ((Qt.Key_Up, Qt.NoModifier), (Qt.Key_Down, Qt.NoModifier), (Qt.Key_Home, Qt.NoModifier),
                       (Qt.Key_End, Qt.NoModifier), (Qt.Key_Delete, Qt.NoModifier), (Qt.Key_Right, Qt.NoModifier),
                       (Qt.Key_Left, Qt.NoModifier), (Qt.Key_Menu, Qt.NoModifier), (Qt.Key_F, Qt.ControlModifier),
                       (Qt.Key_Backspace, Qt.NoModifier), (Qt.Key_Escape, Qt.NoModifier),
                       (Qt.Key_1, Qt.AltModifier), (Qt.Key_2, Qt.AltModifier)):
    QTest.keyClick(view, key, modifiers)
type_text("secret")
QTest.qWait(50)
check(root.property("closes") == closes_shown and rows() == history_shown and app.clipboard().text() == MARK
      and page.property("mode") == "list" and search.property("text") == "" and page.property("covered") is True,
      "covered: arrows, Delete, Menu, Ctrl+F, Backspace, typing, Alt+1 and Alt+2 and Escape do nothing "
      "(closes %r, rows %s, clipboard %r, mode %r, search %r, covered %r)"
      % (root.property("closes") - closes_shown, "same" if rows() == history_shown else "changed",
         app.clipboard().text()[:40], page.property("mode"), search.property("text"), page.property("covered")))

# Tab between Back and Reveal once: from Back, from Reveal once, and from nowhere in the sheet.
back = back_button(reveal)
back.forceActiveFocus(Qt.TabFocusReason)
QTest.keyClick(view, Qt.Key_Tab)
check(same_item(view.activeFocusItem(), reveal) and bool(reveal.property("visualFocus")),
      "covered: Tab from Back reaches Reveal once, with its ring")
QTest.keyClick(view, Qt.Key_Tab, Qt.ShiftModifier)
check(same_item(view.activeFocusItem(), back), "covered: Shift+Tab from Reveal once goes back to Back")
QMetaObject.invokeMethod(lst, "forceActiveFocus")
QTest.keyClick(view, Qt.Key_Tab)
check(same_item(view.activeFocusItem(), back), "covered: Tab from outside the controls reaches Back, and no covered control")
QTest.keyClick(view, Qt.Key_Tab)
check(same_item(view.activeFocusItem(), reveal), "covered: ... then Reveal once")


def check_back_on_uncover(mode):
    """Ending Presentation restores the view without taking focus from Back."""
    back.forceActiveFocus(Qt.TabFocusReason)
    root.setProperty("sheetProtected", False)
    QTest.qWait(100)
    check(not page.property("covered") and page.property("mode") == mode and back.property("activeFocus"),
          f"ending Presentation with {mode} open keeps the focus on Back")
    root.setProperty("sheetProtected", True)
    QTest.qWait(80)


def reveal_now():
    """Return on Reveal once, which has the focus, as a keyboard user reveals the sheet."""
    assert reveal.property("activeFocus") is True, "Reveal once has the focus"
    QTest.keyClick(view, Qt.Key_Return)
    QTest.qWait(80)


reveal_now()
check(page.property("covered") is False and page.property("revealPeriod") == root.property("protection") and lst.isVisible(),
      "Return on Reveal once shows the content for this protection period")
check(MARK in sheet_text() and magenta(frame()) > 200 and lst.property("activeFocus") is True,
      "revealed: the content is back, drawn and named, and the list has the focus")

# A new protection period covers the revealed sheet again; only a reply that Presentation is off
# shows the content without a reveal.
root.setProperty("protection", 2)
first = frame()
check(page.property("covered") is True and reveal.property("activeFocus") is True,
      "a new protection period covers the revealed sheet again at once, the focus on Reveal once")
cover_is_complete("re-covered", first)
root.setProperty("sheetProtected", False)
check(page.property("covered") is False and lst.isVisible(), "Presentation off shows the content without a reveal")
# The focus was on the cover's button, which went with the cover: it is in the history now, and
# Enter chooses from it, as it must on the first Meta+V once a session has ended. (The page gives
# the focus in the turn after the change: what it gives it to is enabled by then only.)
QTest.qWait(20)
closes_before = root.property("closes")
check(not reveal.property("activeFocus") and focus_in(lst),
      "Presentation ending under a covered sheet moves the focus from Reveal once to the history")
QTest.keyClick(view, Qt.Key_Return)
QTest.qWait(80)
check(root.property("closes") == closes_before + 1 and root.property("chosenUuid") == uuid(0),
      "... and Enter chooses the first entry")
QMetaObject.invokeMethod(search, "forceActiveFocus")
type_text("6f1c0d")
check(rows() == [MARK] and search.property("text") == "6f1c0d" and MARK in sheet_text(),
      "shown: a search for part of the marker narrows the list to it")
root.setProperty("protection", 3)
root.setProperty("sheetProtected", True)
check(page.property("covered") is True and not lst.isVisible() and search.property("text") == "" and MARK not in sheet_text(),
      "the next protection covers the sheet again, and the search text goes with the cover")
# A Back button that has the focus when the session ends keeps it: it was reached on purpose.
back.forceActiveFocus(Qt.TabFocusReason)
root.setProperty("sheetProtected", False)
QTest.qWait(20)
check(page.property("covered") is False and back.property("activeFocus") and not reveal.property("activeFocus"),
      "Presentation ending while Back has the focus leaves it there")
root.setProperty("sheetProtected", True)
check(page.property("covered") is True and reveal.property("activeFocus"), "... and the next cover puts the focus on Reveal once again")

# An unsaved edit in the editor: the cover takes the editor away and keeps the edit.
reveal_now()
call(page, "openMode", "edit", 0)
QTest.qWait(100)
editor = root.findChild(QQuickItem, "clipboardEditor")
QMetaObject.invokeMethod(editor, "forceActiveFocus")
QTest.keyClick(view, Qt.Key_End)
type_text(DRAFT)
check(editor.property("text") == MARK + DRAFT, "the editor holds an unsaved edit")
root.setProperty("protection", 4)
first = frame()
check(page.property("covered") is True and not editor.isVisible(), "a new protection period covers the editor at once")
cover_is_complete("covered editor", first)
check(root.findChild(QQuickItem, "clipboardEditor") is None and page.property("mode") == "edit"
      and page.property("modeDraft") == MARK + DRAFT and "unsaved" not in sheet_text(),
      "covered: the editor is gone with its text, and the sheet keeps the unsaved edit to itself")
QTest.keyClick(view, Qt.Key_Escape)
check(page.property("mode") == "edit" and page.property("modeDraft") == MARK + DRAFT and rows()[0] == MARK,
      "covered: Escape neither discards the unsaved edit nor saves it")
QMetaObject.invokeMethod(back_button(reveal), "clicked")
QTest.qWait(50)
check(page.property("mode") == "edit" and page.property("modeDraft") == MARK + DRAFT and rows()[0] == MARK,
      "covered: Back does not close the covered editor or change the entry")
check_back_on_uncover("edit")
reveal_now()
editor = root.findChild(QQuickItem, "clipboardEditor")
check(page.property("covered") is False and editor is not None and editor.property("text") == MARK + DRAFT
      and editor.property("activeFocus") is True, "revealed: the editor is back with the unsaved edit and the focus")
QMetaObject.invokeMethod(root.findChild(QQuickItem, "clipboardSave"), "clicked")
QTest.qWait(200)
check(rows()[0] == MARK + DRAFT and app.clipboard().text() == MARK + DRAFT and page.property("mode") == "list",
      "Save after the reveal keeps the edit, as it does without a cover")

# An unsaved snippet in the snippet editor.
snippets_json = root.property("snippetsJson")
call(page, "openSnippetEditor", "", "", "", "")
QTest.qWait(100)
for name, value in (("snippetTitle", "synthetic draft title 5a"), ("snippetTags", "drafttag"), ("snippetBody", SNIPPET_MARK)):
    QMetaObject.invokeMethod(root.findChild(QQuickItem, name), "forceActiveFocus")
    type_text(value)
check(root.findChild(QQuickItem, "snippetBody").property("text") == SNIPPET_MARK, "the snippet editor holds an unsaved snippet")
root.setProperty("protection", 5)
first = frame()
cover_is_complete("covered snippet editor", first)
check(root.findChild(QQuickItem, "snippetBody") is None and page.property("mode") == "snippetEdit"
      and page.property("snippetEditTitle") == "synthetic draft title 5a" and page.property("snippetEditTags") == "drafttag"
      and page.property("snippetEditBody") == SNIPPET_MARK and "drafttag" not in sheet_text() and "draft title" not in sheet_text(),
      "covered: the snippet editor is gone with its text, and the sheet keeps the unsaved snippet to itself")
QTest.keyClick(view, Qt.Key_Escape)
check(page.property("mode") == "snippetEdit" and page.property("snippetEditBody") == SNIPPET_MARK,
      "covered: Escape keeps the unsaved snippet")
check_back_on_uncover("snippetEdit")
reveal_now()
check(page.property("covered") is False and root.findChild(QQuickItem, "snippetBody").property("text") == SNIPPET_MARK
      and root.findChild(QQuickItem, "snippetTitle").property("text") == "synthetic draft title 5a"
      and root.findChild(QQuickItem, "snippetTitle").property("activeFocus") is True,
      "revealed: the snippet editor is back with the unsaved snippet and the focus")
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(100)
check(page.property("mode") == "list" and root.property("snippetsJson") == snippets_json,
      "Escape then leaves the snippet editor without saving")

# The QR code view of an entry and of a snippet.
call(page, "openMode", "qr", 0)
QTest.qWait(150)
qr = page.property("modeFocus")
check(qr is not None and qr.property("text") == rows()[0], "the QR code view is open on the entry")
root.setProperty("protection", 6)
first = frame()
cover_is_complete("covered QR code", first)
check(page.property("modeFocus") is None and page.property("mode") == "qr" and reveal.property("activeFocus") is True,
      "covered: the QR code view is gone, its text with it")
check_back_on_uncover("qr")
reveal_now()
qr = page.property("modeFocus")
check(page.property("covered") is False and qr is not None and qr.property("text") == rows()[0]
      and qr.property("activeFocus") is True, "revealed: the QR code view is back with the focus")
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(80)
call(page, "openSnippetQr", SNIPPET_MARK + " as a snippet")
QTest.qWait(150)
check(page.property("mode") == "qr" and page.property("modeText").startswith(SNIPPET_MARK), "the QR code view of a snippet is open")
root.setProperty("protection", 7)
first = frame()
cover_is_complete("covered snippet QR code", first)
check(page.property("mode") == "qr" and page.property("modeFocus") is None and page.property("modeText").startswith(SNIPPET_MARK),
      "covered: the snippet's QR code view is gone; the sheet keeps the text for the reveal")

# The entry's open actions, with Klipper's own actions menu among them.
reveal_now()
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(80)
check(page.property("mode") == "list" and lst.isVisible(), "revealed: Escape leaves the QR code view for the list")
wait_for(lambda: row_at(0) is not None, "the rows did not come back")
QMetaObject.invokeMethod(lst, "forceActiveFocus")
lst.setProperty("currentIndex", 0)
QTest.keyClick(view, Qt.Key_Right)
QTest.qWait(80)
check(page.property("expandedUuid") == uuid(0) and row_at(0).findChild(QQuickItem, "clipboardPlainText") is not None,
      "the entry's actions are open")
closes_before = root.property("closes")
root.setProperty("protection", 8)
first = frame()
cover_is_complete("covered actions", first)
check(row_at(0) is None and "Klipper's actions" not in sheet_text() and root.property("closes") == closes_before,
      "covered: the row with its open actions is not made, and so is the way to Klipper's actions menu")

# The QR page where the QR view cannot load (Prison's module missing): there is no view to
# focus, so the page's back button has the focus, also after a cover; Escape returns to the list.
reveal_now()
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(80)
qr_loader = root.findChild(QQuickItem, "clipboardQrLoader")
qr_loader.setProperty("source", "NoQrViewHere.qml")
call(page, "openMode", "qr", 0)
QTest.qWait(150)
back = visible_buttons()[0]
# (The loader's status enum does not reach Python; an unloaded view has no item.)
check(qr_loader.property("item") is None and page.property("mode") == "qr" and back.isVisible()
      and same_item(page.property("modeFocus"), back) and back.property("activeFocus"),
      "the QR page without its view gives the focus to the back button")
root.setProperty("protection", 9)
reveal_now()
back = visible_buttons()[0]
check(same_item(page.property("modeFocus"), back) and back.property("activeFocus") and back.isVisible(),
      "... also when the QR page comes back from a cover")
QTest.keyClick(view, Qt.Key_Escape)
QTest.qWait(80)
check(page.property("mode") == "list" and lst.property("activeFocus"), "... and Escape returns to the list with the focus")

# A cold open while covered: the first frame is the cover. The page is new, as at the sheet's
# first opening, so the items are looked up again.
root.setProperty("pageShown", False)
QTest.qWait(60)
root.setProperty("protection", 10)
root.setProperty("pageShown", True)
page = root.findChild(QQuickItem, "clipboardPage")
lst = root.findChild(QQuickItem, "clipboardList")
search = root.findChild(QQuickItem, "clipboardSearch")
reveal, cover = root.findChild(QQuickItem, "clipboardReveal"), root.findChild(QQuickItem, "clipboardCover")
title, note = root.findChild(QQuickItem, "clipboardCoverTitle"), root.findChild(QQuickItem, "clipboardCoverNote")
first = frame()
cover_is_complete("cold open", first)
check(page.property("covered") is True and same_item(page.property("firstFocusItem"), reveal),
      "cold open while covered: the sheet is covered and Reveal once is its first focus item")
reveal.forceActiveFocus(Qt.OtherFocusReason)
check(reveal.property("activeFocus") is True, "cold open: the sheet's first focus pass lands on Reveal once")
# The opening check answers Off while Reveal once has the focus, as it does after the shell's
# start: the cover goes and takes its button with it, the focus goes to the history, and Enter
# chooses from it.
root.setProperty("sheetProtected", False)
QTest.qWait(20)
check(page.property("covered") is False and lst.isVisible() and not reveal.property("activeFocus") and focus_in(lst),
      "cold open, Off from the opening check: the focus leaves Reveal once for the history")
closes_before = root.property("closes")
QTest.keyClick(view, Qt.Key_Return)
QTest.qWait(80)
check(root.property("closes") == closes_before + 1 and root.property("chosenUuid") == uuid(0),
      "cold open, Off from the opening check: Enter chooses the first entry")
root.setProperty("sheetProtected", True)
check(page.property("covered") is True and reveal.property("activeFocus"), "cold open: covered again, the focus on Reveal once")

# Re-entry: every opening starts covered; the sheet ending this opening ends a reveal.
reveal_now()
check(page.property("covered") is False and lst.isVisible() and lst.property("activeFocus") is True,
      "revealed: a new opening's content is shown with the list focused")
call(page, "reset")
check(page.property("covered") is True and page.property("revealPeriod") == -1,
      "re-entry: the sheet's reset for a new opening starts covered")
call(page, "revealOnce")
QTest.qWait(60)
check(page.property("covered") is False and lst.isVisible(), "Reveal once shows the content of a new opening")
call(page, "conceal")
check(page.property("covered") is True and page.property("revealPeriod") == -1 and not reveal.property("activeFocus"),
      "the sheet leaving this opening covers it again, without moving the focus")
# Leaving while one of the header's buttons has the focus: the cover that comes with leaving
# disables the button in that turn, so no invisible button keeps the focus.
call(page, "reset")
call(page, "revealOnce")
QTest.qWait(60)
clear = root.findChild(QQuickItem, "clipboardClear")
assert clear.isVisible() and page.property("covered") is False, "Clear all must be shown for this check"
clear.forceActiveFocus()
assert clear.property("activeFocus") is True, "Clear all must have the focus before leaving"
call(page, "conceal")
check(page.property("covered") is True and not clear.property("activeFocus") and clear.property("enabled") is False,
      "leaving the sheet while a header button has the focus takes it from that button in the same turn")

# Nothing of this touched the history or the clipboard: pasting still gets what was saved, and a
# pick after a reveal copies and closes as before.
history_after = rows()
check(history_after[1:] == history_shown[1:] and history_after[0] == MARK + DRAFT,
      "nothing but the one Save after a reveal changed the history")
check(app.clipboard().text() == MARK + DRAFT and app.clipboard().mimeData().hasText(),
      "covered: a paste still gets what was saved before")
# A new opening after the sheet left: reset, then the sheet's first focus pass.
call(page, "reset")
reveal.forceActiveFocus(Qt.OtherFocusReason)
reveal_now()
third = rows()[2]
lst.setProperty("currentIndex", 2)
closes_before = root.property("closes")
QTest.keyClick(view, Qt.Key_Return)
QTest.qWait(150)
check(app.clipboard().text() == third and root.property("closes") == closes_before + 1,
      "after a reveal, Enter picks an entry, copies it and closes the sheet as before")

# Both palettes and the sheet's narrow width: a cold open's first frame is the cover, the
# explanation wraps inside the sheet and the button stays inside it.
for dark, width in ((False, 400), (True, 240), (False, 240)):
    what = "%s palette, %d px wide" % ("dark" if dark else "light", width)
    root.setProperty("pageShown", False)
    root.setProperty("dark", dark)
    root.setProperty("width", width)
    view.resize(width, 700)
    QTest.qWait(60)
    root.setProperty("protection", root.property("protection") + 1)
    root.setProperty("pageShown", True)
    page = root.findChild(QQuickItem, "clipboardPage")
    reveal, cover = root.findChild(QQuickItem, "clipboardReveal"), root.findChild(QQuickItem, "clipboardCover")
    title, note = root.findChild(QQuickItem, "clipboardCoverTitle"), root.findChild(QQuickItem, "clipboardCoverNote")
    first = frame()
    cover_is_complete(what, first)
    check(title.property("truncated") is False and note.property("truncated") is False
          and title.property("paintedWidth") <= title.width() + 1 and note.property("paintedWidth") <= note.width() + 1
          and cover.width() <= page.width() + 0.5 and page.width() <= width + 0.5,
          what + ": the explanation wraps inside the sheet")
    end = reveal.mapToItem(page, QPointF(reveal.width(), reveal.height()))
    check(reveal.mapToItem(page, QPointF(0, 0)).x() >= 0 and end.x() <= page.width() + 0.5
          and end.y() <= page.height() + 0.5 and reveal.height() >= 26 and reveal.isVisible(),
          what + ": Reveal once stays inside the sheet")

print(f"Clipboard sheet: {checks} checks, 0 failures")
