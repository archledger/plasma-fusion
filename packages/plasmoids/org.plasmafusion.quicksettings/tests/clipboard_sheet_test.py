#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""The clipboard sheet on Plasma's own clipboard model, offscreen, in a throw-away HOME.

QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 clipboard_sheet_test.py STAGE_HOME

The staged quick settings (tools/build.sh quicksettings) with Plasma's clipboard QML module
(plasma-workspace): the service (services/Clipboard.qml) on Klipper's HistoryModel, newest first,
search, stars shared with every other view of the history and kept in Klipper's own storage, choose,
edit, remove, clear; then the page (ClipboardPage.qml) by keyboard. The history comes from this
process's clipboard, as Klipper takes it from the session's.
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
from PySide6.QtGui import QColor, QCursor, QIcon, QImage  # noqa: E402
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
    Services.Exec {{ id: execRunner; objectName: "clipboardExec" }}
    Services.Clipboard {{ id: history; objectName: "clipboardService"; execService: execRunner }}
    FusionMetrics {{ id: fusionMetrics }}
    property bool touch: false
    property FusionPalette pal: FusionPalette {{ touch: root.touch }}
    // What Backend.qml gives the page: the service, choose (on the clipboard, then the sheet
    // closes), plain-text and snippet copy, snippets persistence, the emoji selector and copy text
    // from the screen (the sheet closes first).
    QtObject {{
        id: stubBackend
        property string clipboardSnippets: root.snippetsJson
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
# offscreen platform makes the focus window (Wayland gives a tooltip no focus).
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

print(f"Clipboard sheet: {checks} checks, 0 failures")
