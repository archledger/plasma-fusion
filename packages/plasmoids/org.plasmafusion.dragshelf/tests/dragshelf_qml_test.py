#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offscreen Qt QML test suite for org.plasmafusion.dragshelf on a private D-Bus session bus.

Covers:
- Exec.qml on Plasma's executable DataSource: serial-tagged concurrent identical runs,
  12 s configurable watchdog firing on a hung helper and discarding late replies, and
  category-only logging (org.plasmafusion.dragshelf).
- ShelfPocket.qml (PlasmaCore.Dialog): CriticalNotification / Floating / NoBackground /
  no transientParent, focusWanted flag switching with fit() geometry recovery, pocketEdge
  placement (right/left/center), KWin 6.8.4 SeatInterface DnD survival (deferred hide while
  containsDrag is true until exited + settle timer, cancel on re-enter), orphaned-drop guard,
  and self-drop rejection while dragging out.
- ShelfContent.qml: Drag.Automatic single-item and Drag All handles carrying RFC 2483
  \\r\\n-terminated text/uri-list, autoClearOnDragOut behavior, plain-text (Text.PlainText)
  rendering of markup in filenames/submenus/actions/KDE Connect device names, and action signals.
- ConfigGeneral.qml against contents/config/main.xml KConfigXT schema parity.
- main.qml end-to-end against a fake plasma-fusion-dragshelf helper and private D-Bus
  org.freedesktop.FileManager1 + org.kde.klipper mocks: zero unsolicited helper calls while
  empty/closed or empty/open, hoverActivateTimer pocket open without stealing focus, orphaned
  chip drop ignored, inspect + list-actions + send-targets lifecycle, ShowItems, Copy Paths,
  Create ZIP staging the archive, run-action, send-kdeconnect, send-localsend, and Clear All.
- main.qml end-to-end against the real staged plasma-fusion-dragshelf helper: inspect (local
  file with spaces + skipped broken symlink), list-actions (scratch XDG kio/servicemenus .desktop
  + multi-file MIME intersection), builtin zip (real ZIP created on disk and staged), and
  send-targets (private bus NameHasOwner without activating kdeconnectd + localsend-cli lookup).

Usage:
  QT_QPA_PLATFORM=offscreen dbus-run-session -- \\
      python3 packages/plasmoids/org.plasmafusion.dragshelf/tests/dragshelf_qml_test.py [STAGE_DIR]
"""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import xml.etree.ElementTree as ET
import zipfile

os.environ.setdefault("QT_QUICK_BACKEND", "software")

from PySide6.QtCore import (  # noqa: E402
    QCoreApplication,
    QEvent,
    QLoggingCategory,
    QMimeData,
    QObject,
    QPointF,
    QRectF,
    QSize,
    Qt,
    QUrl,
    Slot,
    qInstallMessageHandler,
)
from PySide6.QtGui import (  # noqa: E402
    QAccessible,
    QDragEnterEvent,
    QDragLeaveEvent,
    QDropEvent,
    QGuiApplication,
    QIcon,
)
from PySide6.QtQml import QQmlApplicationEngine, QQmlComponent, QQmlEngine  # noqa: E402
from PySide6.QtQuick import QQuickItem  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[4]
PACKAGE_SRC = Path(__file__).resolve().parents[1]
PACKAGE_REL = ".local/share/plasma/plasmoids/org.plasmafusion.dragshelf"
HELPER_SRC = REPO_ROOT / "packages/dragshelf/plasma-fusion-dragshelf"
HELPER_REL = ".local/libexec/plasma-fusion/plasma-fusion-dragshelf"

checks = 0
failed = 0


def check(ok, what):
    global checks, failed
    checks += 1
    if not ok:
        failed += 1
    print(("PASS " if ok else "FAIL ") + what, flush=True)


def wait_for(predicate, message, seconds=5.0):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        QTest.qWait(20)
        if predicate():
            return True
    check(False, message)
    return False


def _make_drag_event(cls, point, mime):
    # Qt 6.12 accepts QPointF (deprecating QPoint on QDragEnterEvent), while Qt 6.11 accepts QPoint only.
    try:
        return cls(point, Qt.CopyAction | Qt.MoveAction, mime, Qt.LeftButton, Qt.NoModifier)
    except TypeError:
        return cls(point.toPoint(), Qt.CopyAction | Qt.MoveAction, mime, Qt.LeftButton, Qt.NoModifier)


def send_drag_enter(window, point, urls):
    mime = QMimeData()
    mime.setUrls([QUrl(u) for u in urls])
    mime.setData("text/uri-list", ("\r\n".join(urls) + "\r\n").encode("utf-8"))
    ev = _make_drag_event(QDragEnterEvent, point, mime)
    QCoreApplication.sendEvent(window, ev)
    return ev.isAccepted()


def send_drag_leave(window):
    QCoreApplication.sendEvent(window, QDragLeaveEvent())


def send_drop(window, point, urls):
    mime = QMimeData()
    mime.setUrls([QUrl(u) for u in urls])
    mime.setData("text/uri-list", ("\r\n".join(urls) + "\r\n").encode("utf-8"))
    ev = _make_drag_event(QDropEvent, point, mime)
    QCoreApplication.sendEvent(window, ev)
    return ev.isAccepted()


def js_val(obj, prop):
    val = obj.property(prop)
    return val.toVariant() if hasattr(val, "toVariant") else val


def subst(text, args):
    for i, a in enumerate(args):
        text = text.replace("%" + str(i + 1), str(a))
    return text


class I18n(QObject):
    """KLocalizedContext stand-in for offscreen QML tests."""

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


DBUS_MOCK_SCRIPT = """
import json
import sys
import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
loop = GLib.MainLoop()

def emit(kind, payload):
    print(json.dumps({"kind": kind, "payload": payload}), flush=True)

class FileManager(dbus.service.Object):
    @dbus.service.method("org.freedesktop.FileManager1", in_signature="ass", out_signature="")
    def ShowItems(self, uris, startup_id):
        emit("show_items", {"uris": [str(u) for u in uris], "startupId": str(startup_id)})

class Klipper(dbus.service.Object):
    @dbus.service.method("org.kde.klipper.klipper", in_signature="s", out_signature="")
    def setClipboardContents(self, text):
        emit("clipboard", {"text": str(text)})

fm_name = dbus.service.BusName("org.freedesktop.FileManager1", bus)
FileManager(fm_name, "/org/freedesktop/FileManager1")
kl_name = dbus.service.BusName("org.kde.klipper", bus)
Klipper(kl_name, "/klipper")
emit("ready", {})
loop.run()
"""


class FakeDBusServices:
    """Hosts org.freedesktop.FileManager1 and org.kde.klipper on the private session bus."""

    def __init__(self):
        self.events = []
        self.proc = subprocess.Popen(
            [sys.executable, "-c", DBUS_MOCK_SCRIPT],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
        )
        threading.Thread(target=self._reader, daemon=True).start()

    def _reader(self):
        for line in self.proc.stdout:
            line = line.strip()
            if not line:
                continue
            try:
                self.events.append(json.loads(line))
            except json.JSONDecodeError:
                pass

    def wait_ready(self):
        return wait_for(lambda: any(e["kind"] == "ready" for e in self.events), "private D-Bus mock services started")

    def of_kind(self, kind):
        return [e["payload"] for e in self.events if e["kind"] == kind]

    def stop(self):
        self.proc.terminate()
        try:
            self.proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait(timeout=2)


FAKE_HELPER_SCRIPT = f"#!{sys.executable}\n" + """import json
import os
import pathlib
import sys
import time

log_path = pathlib.Path(os.environ["PF_DRAGSHELF_TEST_LOG"])
with log_path.open("a", encoding="utf-8") as f:
    f.write(json.dumps(sys.argv[1:]) + "\\n")

argv = sys.argv[1:]
if not argv:
    print(json.dumps({"status": "error", "code": "bad_args"}))
    sys.exit(2)

cmd = argv[0]
if cmd == "inspect":
    paths = argv[2:] if len(argv) >= 2 and argv[1] == "--" else argv[1:]
    if any("slow-batch" in raw for raw in paths):
        time.sleep(0.25)
    items = []
    for raw in paths:
        p = raw[len("file://"):] if raw.startswith("file://") else raw
        name = os.path.basename(p.rstrip("/")) or "item"
        mime = "image/png" if name.endswith(".png") else "text/plain"
        icon = "image-png" if name.endswith(".png") else "text-plain"
        items.append({
            "path": p,
            "url": "file://" + p,
            "name": name,
            "mime": mime,
            "icon": icon,
            "size": 2048,
            "isDir": False,
        })
    print(json.dumps({"status": "ok", "items": items, "skipped": []}))
elif cmd == "list-actions":
    print(json.dumps({
        "status": "ok",
        "actions": [
            {"menuFile": "ark.desktop", "actionId": "extract", "name": "Extract Here", "icon": "archive-extract", "submenu": ""},
            {"menuFile": "img.desktop", "actionId": "rot90", "name": "Rotate 90", "icon": "object-rotate-right", "submenu": "Images"},
        ],
    }))
elif cmd == "send-targets":
    devices = [{"id": "dev-pixel9", "name": "Pixel 9"}]
    if log_path.with_name("extra-device").exists():
        devices.append({"id": "dev-tablet", "name": "Tablet"})
    print(json.dumps({
        "status": "ok",
        "kdeConnectRunning": True,
        "kdeConnectDevices": devices,
        "localsendAvailable": True,
    }))
elif cmd == "builtin" and len(argv) >= 2 and argv[1] == "zip":
    print(json.dumps({
        "status": "ok",
        "archive": {
            "path": "/tmp/staged-bundle.zip",
            "url": "file:///tmp/staged-bundle.zip",
            "name": "staged-bundle.zip",
            "size": 4096,
            "entries": 2,
        },
    }))
elif cmd in ("run-action", "send-kdeconnect", "send-localsend"):
    print(json.dumps({"status": "ok"}))
else:
    print(json.dumps({"status": "error", "code": "unknown"}))
    sys.exit(2)
"""


def stage_package(stage_arg):
    """Return (pkg_dir, helper_path, temp_stage_to_cleanup_or_None)."""
    if stage_arg:
        base = Path(stage_arg).resolve()
        candidate = base / PACKAGE_REL
        if (candidate / "contents/ui/main.qml").is_file():
            helper = base / HELPER_REL
            if not helper.is_file():
                raise SystemExit(f"no staged dragshelf helper found at {helper}")
            return candidate, helper, None
        if (base / "contents/ui/main.qml").is_file():
            return base, HELPER_SRC, None
        raise SystemExit(f"no staged dragshelf package found under {base}")
    tmp = Path(tempfile.mkdtemp(prefix="pf-dragshelf-stage-"))
    dest = tmp / PACKAGE_REL
    dest.mkdir(parents=True, exist_ok=True)
    shutil.copy2(PACKAGE_SRC / "metadata.json", dest / "metadata.json")
    shutil.copytree(PACKAGE_SRC / "contents", dest / "contents")
    subprocess.run(
        ["bash", str(REPO_ROOT / "tools/build-lib/shared-qml.sh"), "install", str(PACKAGE_SRC), str(dest / "contents/ui")],
        check=True,
    )
    helper = tmp / HELPER_REL
    helper.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(HELPER_SRC, helper)
    helper.chmod(0o755)
    return dest, helper, tmp


EXEC_HARNESS = b"""
import QtQuick
Item {
    property var done: []
    property var answers: []
    property int watchdogMs: 12000
    readonly property string tag1: exec.instanceTag
    readonly property string tag2: execOther.instanceTag
    Exec {
        id: exec
        watchdogTimeoutMs: parent.watchdogMs
        onFinished: (command, code, out) => done = done.concat([command + "|" + code + "|" + out.trim()])
    }
    Exec {
        id: execOther
    }
    function runTwice(cmd: string): void {
        exec.run(cmd, (code, out) => answers = answers.concat(["first:" + code + ":" + out.trim()]));
        exec.run(cmd, (code, out) => answers = answers.concat(["second:" + code + ":" + out.trim()]));
    }
    function runOnce(cmd: string): void {
        exec.run(cmd, (code, out) => answers = answers.concat(["once:" + code + ":" + out.trim()]));
    }
}
"""

POCKET_HARNESS = """
import QtQuick
import QtQuick.Window
Window {
    id: harness
    width: 200
    height: 60
    visible: true

    property rect area: Qt.rect(0, 32, 1440, 868)
    property string edge: "right"
    property var items: []
    property var dropped: []
    readonly property var pocketWindow: pocket

    FusionMetrics { id: m; area: harness.area }

    ShelfPocket {
        id: pocket
        metrics: m
        dark: true
        availableArea: harness.area
        pocketEdge: harness.edge
        items: harness.items
        settleDelayMs: 90
        focusDelayMs: 60
        onFilesDropped: uris => harness.dropped = harness.dropped.concat(uris)
    }

    function openPocket(withFocus: bool): void { pocket.open(withFocus); }
    function closePocket(): void { pocket.requestClose(); }
    function dragEnter(hasUrls: bool): bool { return pocket.handleDragEnter(hasUrls); }
    function dragLeave(): void { pocket.handleDragLeave(); }
    function dropFiles(urls: var): bool { return pocket.handleDrop(urls); }
    function setDraggingOut(v: bool): void { pocket.content.draggingOut = v; }
    function state(): string {
        return JSON.stringify({
            visible: pocket.visible,
            actuallyOpen: pocket.actuallyOpen,
            containsDrag: pocket.containsDrag,
            hideDeferred: pocket.hideDeferred,
            focusWanted: pocket.focusWanted,
            flags: Number(pocket.flags),
            noFocusFlag: Number(Qt.WindowDoesNotAcceptFocus),
            type: Number(pocket.type),
            criticalType: Number(PlasmaCore.Dialog.CriticalNotification),
            location: Number(pocket.location),
            floatingLoc: Number(PlasmaCore.Types.Floating),
            transient: pocket.transientParent !== null,
            x: pocket.x,
            y: pocket.y,
            frameW: pocket.mainItem.width,
            targetW: pocket.targetWidth,
            dropped: harness.dropped
        });
    }
}
"""

CONTENT_HARNESS = """
import QtQuick
import QtQuick.Window
Window {
    id: win
    width: 440
    height: 680
    visible: true

    property bool autoClear: false
    property real shelfMaxHeight: 540
    property string statusMsg: ""
    property var events: []
    property var items: [
        {
            path: "/tmp/<b>evil</b>.png",
            url: "file:///tmp/%3Cb%3Eevil%3C/b%3E.png",
            name: "<b>evil</b>.png",
            mime: "image/png",
            icon: "image-png",
            size: 2048,
            isDir: false
        },
        {
            path: "/tmp/notes.txt",
            url: "file:///tmp/notes.txt",
            name: "notes.txt",
            mime: "text/plain",
            icon: "text-plain",
            size: 512,
            isDir: false
        }
    ]
    property var actions: [
        { menuFile: "img.desktop", actionId: "rot", name: "<i>Rotate</i>", icon: "object-rotate-right", submenu: "<b>Sub</b>" }
    ]
    property var sendTargets: ({
        kdeConnectRunning: true,
        kdeConnectDevices: [{ id: "dev1", name: "<u>Phone</u>" }],
        localsendAvailable: true
    })

    FusionMetrics { id: m }
    Motion { id: mot }

    ShelfContent {
        id: shelf
        objectName: "shelf"
        x: 12
        y: 12
        metrics: m
        motion: mot
        dark: true
        items: win.items
        actions: win.actions
        sendTargets: win.sendTargets
        autoClearOnDragOut: win.autoClear
        maxHeight: win.shelfMaxHeight
        statusMessage: win.statusMsg

        onRevealRequested: urls => win.events = win.events.concat([["reveal", urls]])
        onCopyPathsRequested: paths => win.events = win.events.concat([["copy", paths]])
        onCreateZipRequested: paths => win.events = win.events.concat([["zip", paths]])
        onServiceActionRequested: (m, a, paths) => win.events = win.events.concat([["action", m, a, paths]])
        onSendKdeConnectRequested: (d, n, paths) => win.events = win.events.concat([["kdeconnect", d, n, paths]])
        onSendLocalSendRequested: paths => win.events = win.events.concat([["localsend", paths]])
        onRemoveItemRequested: p => win.events = win.events.concat([["remove", p]])
        onRemoveItemsRequested: ps => win.events = win.events.concat([["removeItems", ps]])
        onDragOutCompleted: (ps, act) => win.events = win.events.concat([["dragOut", ps, act]])
        onClearAllRequested: win.events = win.events.concat([["clearAll"]])
    }

    TextMetrics { id: measure }

    function findAll(item, pred, out) {
        if (pred(item)) out.push(item);
        for (const child of item.children) findAll(child, pred, out);
        return out;
    }

    function rowFocusVisible(): bool {
        const button = win.activeFocusItem;
        if (!button || !["revealItemButton", "removeItemButton"].includes(button.objectName)) return false;
        for (let p = button.parent; p; p = p.parent) {
            if (p instanceof Flickable) {
                const y = button.mapToItem(p, 0, 0).y;
                return y >= 2 && y + button.height + 2 <= p.height;
            }
        }
        return false;
    }

    function plainTextReport(): string {
        const out = [];
        const texts = findAll(shelf, i => i instanceof Text && i.text.indexOf("<") >= 0, []);
        for (const t of texts) {
            measure.font = t.font;
            measure.text = t.text;
            out.push({
                text: t.text,
                isPlainFormat: t.textFormat === Text.PlainText,
                widthMatch: Math.abs(t.implicitWidth - measure.advanceWidth) <= 2
            });
        }
        return JSON.stringify(out);
    }

    function dragHandlesReport(): string {
        const src = findAll(shelf, i => i.objectName === "outgoingDragSource", [])[0];
        const rows = findAll(shelf, i => i.objectName === "stagedFileRow", []);
        const row0 = rows.length > 0 ? rows[0] : null;
        if (src && typeof src.prepareBatch === "function") {
            src.prepareBatch(
                win.items.map(it => it.path),
                win.items.map(it => it.url)
            );
        }
        const dragAllMime = src && src.Drag.mimeData ? src.Drag.mimeData["text/uri-list"] : "";
        if (src && row0 && typeof src.prepareBatch === "function") {
            src.prepareBatch([row0.modelData.path], [row0.modelData.url]);
        }
        const row0Mime = src && src.Drag.mimeData ? src.Drag.mimeData["text/uri-list"] : "";
        if (src && typeof src.prepareBatch === "function") {
            src.prepareBatch([], []);
        }
        return JSON.stringify({
            dragAllType: src ? src.Drag.dragType : -1,
            autoType: Drag.Automatic,
            dragAllActions: src ? Number(src.Drag.supportedActions) : -1,
            expectedActions: Number(Qt.CopyAction | Qt.MoveAction),
            dragAllMime: dragAllMime,
            row0Type: src ? src.Drag.dragType : -1,
            row0Mime: row0Mime,
            sourceOutsideRepeater: !!src && rows.indexOf(src) < 0
        });
    }

    function simulateDragFinish(paths: var, action: int): void {
        shelf.finishDragOut(paths, action);
    }

    function triggerButton(objName: string): bool {
        const hit = findAll(shelf, i => i.objectName === objName && i.visible, [])[0];
        if (!hit || typeof hit.clicked !== "function") return false;
        hit.clicked();
        return true;
    }

    function getEvents(): string {
        return JSON.stringify(win.events);
    }
    function resetEvents(): void {
        win.events = [];
    }
    function snapshotDragAll(): void {
        const src = findAll(shelf, i => i.objectName === "outgoingDragSource", [])[0];
        if (src && typeof src.prepareBatch === "function") {
            src.prepareBatch(
                win.items.map(it => it.path),
                win.items.map(it => it.url)
            );
        }
    }
    function snapshotRow0Drag(): void {
        const src = findAll(shelf, i => i.objectName === "outgoingDragSource", [])[0];
        const rows = findAll(shelf, i => i.objectName === "stagedFileRow", []);
        if (src && rows.length > 0 && typeof src.prepareBatch === "function") {
            src.prepareBatch([rows[0].modelData.path], [rows[0].modelData.url]);
        }
    }
    function finishDragAll(action: int): void {
        const src = findAll(shelf, i => i.objectName === "outgoingDragSource", [])[0];
        if (src) {
            src.Drag.dragFinished(action);
        }
    }
    function setItemsJson(raw: string): void {
        win.items = JSON.parse(raw);
    }
    function heightBudgetReport(): string {
        const dragAll = findAll(shelf, i => i.objectName === "dragAllHandle", [])[0];
        const status = findAll(shelf, i => i.objectName === "shelfStatusBanner", [])[0];
        const zipBtn = findAll(shelf, i => i.objectName === "createZipButton", [])[0];
        const zipBottom = zipBtn ? zipBtn.mapToItem(shelf, 0, zipBtn.height).y : -1;
        return JSON.stringify({
            itemCount: shelf.itemCount,
            maxHeight: shelf.maxHeight,
            shelfImplicitHeight: shelf.implicitHeight,
            dragAllImplicitHeight: dragAll ? dragAll.implicitHeight : -1,
            statusVisible: status ? status.visible : false,
            statusImplicitHeight: status ? status.implicitHeight : -1,
            zipBottom: zipBottom
        });
    }
}
"""


def test_exec(ui_dir, i18n):
    messages = []

    def handler(mode, ctx, text):
        messages.append((mode, ctx.category, text))

    prev = qInstallMessageHandler(handler)
    QLoggingCategory.setFilterRules("org.plasmafusion.dragshelf.debug=true")
    try:
        engine = QQmlEngine()
        engine.rootContext().setContextObject(i18n)
        comp = QQmlComponent(engine)
        comp.setData(EXEC_HARNESS, QUrl.fromLocalFile(str(ui_dir / "ExecHarness.qml")))
        item = comp.create()
        check(item is not None, "Exec.qml harness loads (%s)" % "; ".join(e.toString() for e in comp.errors()))
        if item is None:
            return

        tag1 = str(js_val(item, "tag1") or "")
        tag2 = str(js_val(item, "tag2") or "")
        check(bool(tag1) and bool(tag2) and tag1 != tag2,
              f"distinct Exec instances get distinct instanceTag prefixes ({tag1!r} vs {tag2!r})")

        # Concurrent identical commands run twice with serial tagging.
        cmd = "sh -c 'sleep 0.15; echo ok'"
        item.runTwice(cmd)
        wait_for(lambda: len(js_val(item, "done") or []) >= 2, "concurrent identical commands complete")
        check(js_val(item, "done") == [cmd + "|0|ok", cmd + "|0|ok"], "serial-tagged identical runs both deliver output")
        check(sorted(js_val(item, "answers") or []) == ["first:0:ok", "second:0:ok"], "each caller receives its own handler reply")

        # Watchdog fires on hung helper and discards late reply.
        item.setProperty("watchdogMs", 120)
        item.setProperty("answers", [])
        item.setProperty("done", [])
        slow = "sh -c 'sleep 0.35; echo late-output'"
        item.runOnce(slow)
        wait_for(lambda: len(js_val(item, "done") or []) >= 1, "watchdog fires on stalled command")
        done = js_val(item, "done") or []
        check(len(done) == 1 and "|-1|" in done[0] and '"timeout"' in done[0],
              f"watchdog reports exitCode -1 and timeout payload ({done})")
        QTest.qWait(350)
        check(len(js_val(item, "answers") or []) == 1,
              f"late reply after watchdog timeout is discarded ({js_val(item, 'answers')})")
        check(any(m[1] == "org.plasmafusion.dragshelf" and "timed out" in m[2] for m in messages),
              "watchdog timeout logs strictly through org.plasmafusion.dragshelf LoggingCategory")

        item.deleteLater()
        QCoreApplication.sendPostedEvents(item, QEvent.DeferredDelete)
    finally:
        QLoggingCategory.setFilterRules("")
        qInstallMessageHandler(prev)


def test_pocket(ui_dir, i18n):
    harness_path = ui_dir / "PocketHarness.qml"
    harness_path.write_text("import org.kde.plasma.core as PlasmaCore\n" + POCKET_HARNESS, encoding="utf-8")
    try:
        eng = QQmlApplicationEngine()
        eng.rootContext().setContextObject(i18n)
        eng.load(QUrl.fromLocalFile(str(harness_path)))
        check(bool(eng.rootObjects()), "ShelfPocket.qml harness loads")
        if not eng.rootObjects():
            return
        h = eng.rootObjects()[0]

        def st():
            return json.loads(h.state())

        QTest.qWait(80)
        s0 = st()
        check(not s0["visible"] and not s0["actuallyOpen"], "ShelfPocket starts hidden")
        check(s0["type"] == s0["criticalType"] and s0["location"] == s0["floatingLoc"] and not s0["transient"],
              f"ShelfPocket uses CriticalNotification + Floating + no transientParent ({s0})")

        # Open without focus (drag-hover / openOnDrop): WindowDoesNotAcceptFocus stays set.
        h.openPocket(False)
        QTest.qWait(150)
        s1 = st()
        check(s1["visible"] and s1["actuallyOpen"] and not s1["focusWanted"] and (s1["flags"] & s1["noFocusFlag"]) != 0,
              f"open(false) shows pocket with Qt.WindowDoesNotAcceptFocus ({s1})")
        check(s1["x"] > 900, f"right edge anchors near right side of 1440px screen (x={s1['x']})")

        # Left and center edge positioning.
        h.setProperty("edge", "left")
        QTest.qWait(80)
        check(st()["x"] < 40, f"left edge anchors near left edge (x={st()['x']})")
        h.setProperty("edge", "center")
        QTest.qWait(80)
        sc = st()
        check(abs(sc["x"] + sc["frameW"] / 2 - 720) <= 2, f"center edge centers pocket on screen ({sc['x']}, w={sc['frameW']})")
        h.setProperty("edge", "right")
        QTest.qWait(80)

        # Narrow screen constrains pocket width within availableArea minus edge margins.
        h.setProperty("area", QRectF(0, 32, 320, 600))
        QTest.qWait(80)
        sn = st()
        check(
            sn["frameW"] == sn["targetW"] and sn["x"] >= 0 and sn["x"] + sn["frameW"] <= 320,
            f"narrow screen clamps pocket width inside availableArea ({sn})",
        )
        h.setProperty("area", QRectF(0, 32, 1440, 868))
        QTest.qWait(80)

        # Open with focus + external resize geometry recovery via fit().
        h.openPocket(True)
        wait_for(lambda: st()["focusWanted"], "open(true) grants focus after delay")
        sf = st()
        check((sf["flags"] & sf["noFocusFlag"]) == 0, f"focusWanted=true clears WindowDoesNotAcceptFocus (flags={sf['flags']})")
        pw = h.property("pocketWindow")
        pw.resize(QSize(90, 40))
        QTest.qWait(80)
        h.openPocket(True)
        QTest.qWait(120)
        sr = st()
        check(abs(sr["frameW"] - sr["targetW"]) <= 1, f"fit() recovers frame width after external resize ({sr})")

        # Protocol-defensive orphaned-drop guard: drop without prior enter is ignored.
        check(h.dropFiles(["file:///tmp/orphan.txt"]) is False and st()["dropped"] == [],
              "orphaned drop before dragEnter is ignored without emitting filesDropped")

        # KWin 6.8.4 SeatInterface DnD Survival: close requested during drag MUST defer hiding!
        check(h.dragEnter(True) is True, "dragEnter(true) accepted on pocket")
        check(st()["containsDrag"] is True, "containsDrag is true while hovering")
        add = pw.findChild(QQuickItem, "addFilesButton")
        check(add is not None and not add.isEnabled(), "An active drop cannot launch a file picker")
        h.closePocket()
        QTest.qWait(100)
        sd = st()
        check(sd["visible"] is True and sd["actuallyOpen"] is True and sd["hideDeferred"] is True,
              f"close requested during drag defers hide and keeps visible=true ({sd})")

        # Drag leaves -> settle timer fires -> pocket hides cleanly (and stale drop after leave is ignored!).
        h.dragLeave()
        check(h.dropFiles(["file:///tmp/stale-after-leave.txt"]) is False and st()["dropped"] == [],
              "stale drop arriving after dragLeave (stock KWin pre-#62 quirk) is ignored")
        wait_for(lambda: not st()["actuallyOpen"] and not st()["visible"], "pocket hides after settle timer expires")

        # Re-entering drag before settle timer expires cancels deferred hide.
        h.openPocket(False)
        QTest.qWait(50)
        h.dragEnter(True)
        h.closePocket()
        h.dragLeave()
        QTest.qWait(20)
        h.dragEnter(True)
        QTest.qWait(150)
        check(st()["actuallyOpen"] is True and st()["visible"] is True and st()["hideDeferred"] is False,
              "drag re-entering before settle timer cancels deferred hide")

        # Valid drop emits filesDropped.
        check(h.dropFiles(["file:///tmp/real.txt"]) is True and st()["dropped"] == ["file:///tmp/real.txt"],
              f"valid drop after dragEnter emits filesDropped ({st()['dropped']})")

        # Self-drop rejection while draggingOut is true.
        h.setDraggingOut(True)
        check(h.dragEnter(True) is False, "pocket rejects self-drop while draggingOut is true")
        h.setDraggingOut(False)

        # Real DropArea.onEntered guard: reject non-file:// browser drags (https/http/chrome/data)
        # while accepting pure file:// and mixed drags containing at least one local file:// URL.
        h.openPocket(False)
        QTest.qWait(80)
        pocket_pt = QPointF(max(10, int(pw.width() // 2)), max(10, int(pw.height() // 2)))
        for web_urls in (
            ["https://example.com"],
            ["http://example.com/image.png"],
            ["chrome://settings"],
            ["data:image/png;base64,AAAA"],
        ):
            acc = send_drag_enter(pw, pocket_pt, web_urls)
            hover_st = st()
            send_drag_leave(pw)
            check(
                acc is False and hover_st["containsDrag"] is False,
                f"pocket DropArea rejects non-file URL drag {web_urls} without activating ({hover_st})",
            )
        mixed_urls = ["https://example.com", "file:///tmp/mixed.txt"]
        mixed_acc = send_drag_enter(pw, pocket_pt, mixed_urls)
        check(
            mixed_acc is True and st()["containsDrag"] is True,
            f"pocket DropArea accepts mixed drag containing a local file:// URL ({st()})",
        )
        drop_acc = send_drop(pw, pocket_pt, mixed_urls)
        check(
            drop_acc is True and "file:///tmp/mixed.txt" in st()["dropped"],
            f"pocket DropArea delivers mixed drop containing a local file:// URL ({st()['dropped']})",
        )

        h.closePocket()
        h.deleteLater()
        QCoreApplication.sendPostedEvents(h, QEvent.DeferredDelete)
    finally:
        harness_path.unlink(missing_ok=True)


def test_content(ui_dir, i18n):
    harness_path = ui_dir / "ContentHarness.qml"
    harness_path.write_text(CONTENT_HARNESS, encoding="utf-8")
    try:
        eng = QQmlApplicationEngine()
        eng.rootContext().setContextObject(i18n)
        eng.load(QUrl.fromLocalFile(str(harness_path)))
        check(bool(eng.rootObjects()), "ShelfContent.qml harness loads")
        if not eng.rootObjects():
            return
        h = eng.rootObjects()[0]
        QTest.qWait(120)

        # Both controls stay in the tab order across the empty-to-populated transition.
        shelf = h.findChild(QQuickItem, "shelf")
        pickers = [shelf.findChild(QQuickItem, name) for name in ("addFilesButton", "addFolderButton")]
        check(all(pickers), "Drag Shelf offers file and folder pickers")
        if all(pickers):
            original = js_val(h, "items")
            for batch in ([], original):
                h.setItemsJson(json.dumps(batch))
                QTest.qWait(60)
                for button in pickers:
                    check(button.isVisible() and button.isEnabled() and button.activeFocusOnTab()
                          and button.width() >= 44 and button.height() >= 44 and button.property("accessibleName"),
                          f"{button.objectName()} is named, keyboard accessible and touch sized with {len(batch)} items")
            for state in ("busy", "dragHovering", "draggingOut"):
                shelf.setProperty(state, True)
                check(all(not b.isEnabled() for b in pickers), f"{state} prevents opening a picker")
                shelf.setProperty(state, False)

        # PlainText rendering check for markup payloads in filename, submenu, action, KDE Connect device.
        report = json.loads(h.plainTextReport())
        found_texts = sorted(r["text"] for r in report)
        expected_texts = sorted(["<b>evil</b>.png", "<b>Sub</b>", "<i>Rotate</i>", "<u>Phone</u>"])
        check(found_texts == expected_texts, f"all markup strings rendered on screen ({found_texts})")
        check(all(r["isPlainFormat"] and r["widthMatch"] for r in report),
              f"all external strings render as Text.PlainText without markup parsing ({report})")

        # Outgoing Wayland Drag.Automatic MIME data (RFC 2483 CRLF-terminated).
        drag = json.loads(h.dragHandlesReport())
        check(drag["dragAllType"] == drag["autoType"] and drag["dragAllActions"] == drag["expectedActions"],
              f"Drag All handle uses Drag.Automatic with CopyAction | MoveAction ({drag})")
        check(drag["dragAllMime"] == "file:///tmp/%3Cb%3Eevil%3C/b%3E.png\r\nfile:///tmp/notes.txt\r\n",
              f"Drag All MIME data is RFC 2483 CRLF-terminated text/uri-list ({drag['dragAllMime']!r})")
        check(drag["row0Type"] == drag["autoType"] and drag["row0Mime"] == "file:///tmp/%3Cb%3Eevil%3C/b%3E.png\r\n",
              f"Single-row drag handle carries RFC 2483 text/uri-list ({drag['row0Mime']!r})")
        check(drag["sourceOutsideRepeater"] is True,
              f"Persistent outgoingDragSource lives outside filesRepeater ({drag})")

        # autoClearOnDragOut behavior.
        h.resetEvents()
        h.setProperty("autoClear", False)
        h.simulateDragFinish(["/tmp/notes.txt"], Qt.CopyAction.value)
        evs = json.loads(h.getEvents())
        check(len(evs) == 1 and evs[0][0] == "dragOut", f"autoClear=false does not remove items on drag-out ({evs})")

        h.resetEvents()
        h.setProperty("autoClear", True)
        h.simulateDragFinish(["/tmp/notes.txt"], Qt.IgnoreAction.value)
        check(json.loads(h.getEvents()) == [], "Qt.IgnoreAction never clears staged items")

        h.simulateDragFinish(["/tmp/notes.txt"], Qt.CopyAction.value)
        evs = json.loads(h.getEvents())
        check([e[0] for e in evs] == ["dragOut", "removeItems"] and evs[1][1] == ["/tmp/notes.txt"],
              f"autoClear=true removes dragged paths on non-Ignore drop ({evs})")

        # Drag All snapshots outgoing paths on start so items appended mid-drag are NOT removed.
        h.resetEvents()
        h.setProperty("autoClear", True)
        h.snapshotDragAll()
        appended = [
            {"path": "/tmp/<b>evil</b>.png", "url": "file:///tmp/%3Cb%3Eevil%3C/b%3E.png",
             "name": "<b>evil</b>.png", "mime": "image/png", "icon": "image-png", "size": 1024, "isDir": False},
            {"path": "/tmp/notes.txt", "url": "file:///tmp/notes.txt",
             "name": "notes.txt", "mime": "text/plain", "icon": "text-plain", "size": 512, "isDir": False},
            {"path": "/tmp/late.zip", "url": "file:///tmp/late.zip",
             "name": "late.zip", "mime": "application/zip", "icon": "application-zip", "size": 2048, "isDir": False},
        ]
        h.setItemsJson(json.dumps(appended))
        h.finishDragAll(Qt.CopyAction.value)
        evs_snap = json.loads(h.getEvents())
        check(
            [e[0] for e in evs_snap] == ["dragOut", "removeItems"]
            and evs_snap[1][1] == ["/tmp/<b>evil</b>.png", "/tmp/notes.txt"],
            f"Drag All autoClear removes only the snapshotted batch, not late-staged items ({evs_snap})",
        )

        # Single-file drag source survives complete Repeater model replacement mid-drag.
        h.resetEvents()
        h.setProperty("autoClear", True)
        h.snapshotRow0Drag()
        h.setItemsJson(json.dumps([
            {"path": "/tmp/replaced-only.txt", "url": "file:///tmp/replaced-only.txt",
             "name": "replaced-only.txt", "mime": "text/plain", "icon": "text-plain", "size": 64, "isDir": False},
        ]))
        QTest.qWait(40)
        h.finishDragAll(Qt.CopyAction.value)
        evs_row = json.loads(h.getEvents())
        check(
            [e[0] for e in evs_row] == ["dragOut", "removeItems"]
            and evs_row[1][1] == ["/tmp/<b>evil</b>.png"],
            f"Single-file drag survives Repeater delegate replacement cleanly ({evs_row})",
        )
        # Restore original 2 items before button checks below.
        h.setItemsJson(json.dumps(appended[:2]))
        QTest.qWait(40)

        # Action buttons emit their signals cleanly.
        h.resetEvents()
        for btn_name in ("revealAllButton", "copyPathsButton", "createZipButton", "serviceActionButton",
                         "kdeConnectDeviceButton", "localSendButton", "removeItemButton", "clearAllButton"):
            check(h.triggerButton(btn_name) is True, f"button {btn_name} is clickable")
        kinds = [e[0] for e in json.loads(h.getEvents())]
        check(kinds == ["reveal", "copy", "zip", "action", "kdeconnect", "localsend", "remove", "clearAll"],
              f"every ShelfContent button emitted its expected signal ({kinds})")
        targets = js_val(h, "sendTargets")
        h.setProperty("sendTargets", {})
        h.resetEvents()
        QTest.qWait(40)
        check(not h.triggerButton("localSendButton") and not h.triggerButton("kdeConnectDeviceButton")
              and h.triggerButton("copyPathsButton") and h.triggerButton("createZipButton")
              and [event[0] for event in json.loads(h.getEvents())] == ["copy", "zip"],
              "Copy Paths and Create ZIP work without sharing tools")
        h.setProperty("sendTargets", targets)

        # Overflowing body + visible status banner must fit within maxHeight without clipping quickActionsRow.
        many_items = [
            {
                "path": f"/tmp/item-{idx:02d}.txt",
                "url": f"file:///tmp/item-{idx:02d}.txt",
                "name": f"item-{idx:02d}.txt",
                "mime": "text/plain",
                "icon": "text-plain",
                "size": 1024 + idx,
                "isDir": False,
            }
            for idx in range(16)
        ]
        h.setItemsJson(json.dumps(many_items))
        h.setProperty("shelfMaxHeight", 420)
        h.setProperty("statusMsg", "Shelf limit reached (64 files). Clear staged items or drop fewer files at once.")
        QTest.qWait(120)
        hb = json.loads(h.heightBudgetReport())
        check(
            hb["itemCount"] == 16 and hb["dragAllImplicitHeight"] > 0 and hb["statusVisible"] and hb["statusImplicitHeight"] > 0,
            f"dragAllHandle and statusBanner expose non-zero implicitHeight ({hb})",
        )
        check(
            hb["zipBottom"] > 0 and hb["zipBottom"] <= hb["maxHeight"] + 0.5,
            f"quickActionsRow fits inside maxHeight without bottom clipping ({hb})",
        )

        for start, key, modifier in (("addFolderButton", Qt.Key_Tab, Qt.NoModifier),
                                     ("revealAllButton", Qt.Key_Backtab, Qt.ShiftModifier)):
            shelf.findChild(QQuickItem, start).forceActiveFocus(Qt.TabFocusReason)
            focused = []
            for _ in range(40):
                QTest.keyClick(h, key, modifier)
                QTest.qWait(10)
                button = h.activeFocusItem()
                if button and button.objectName() in ("revealItemButton", "removeItemButton"):
                    focused.append(h.rowFocusVisible())
                    if len(focused) == 32:
                        break
            check(len(focused) == 32 and all(focused),
                  f"Tabbing from {start} keeps all row controls and focus rings visible ({sum(focused)}/32)")

        h.deleteLater()
        QCoreApplication.sendPostedEvents(h, QEvent.DeferredDelete)
    finally:
        harness_path.unlink(missing_ok=True)


def test_config(pkg_dir, i18n):
    kcfg_ns = "{http://www.kde.org/standards/kcfg/1.0}"
    tree = ET.parse(pkg_dir / "contents/config/main.xml")
    entries = {}
    for entry in tree.getroot().iter(kcfg_ns + "entry"):
        entries[entry.get("name")] = (entry.get("type"), entry.findtext(kcfg_ns + "default") or "")
    check(
        entries == {
            "maxItems": ("Int", "32"),
            "autoClearOnDragOut": ("Bool", "false"),
            "openOnDrop": ("Bool", "true"),
            "pocketEdge": ("String", "right"),
        },
        f"main.xml defines exact required keys and defaults ({entries})",
    )

    eng = QQmlEngine()
    eng.rootContext().setContextObject(i18n)
    comp = QQmlComponent(eng, QUrl.fromLocalFile(str(pkg_dir / "contents/ui/ConfigGeneral.qml")))
    page = comp.create()
    check(page is not None, "ConfigGeneral.qml loads cleanly (%s)" % "; ".join(e.toString() for e in comp.errors()))
    if page is None:
        return
    for key in entries:
        check(page.property("cfg_" + key) is not None and page.property("cfg_" + key + "Default") is not None,
              f"ConfigGeneral declares cfg_{key} and cfg_{key}Default")
    # Confirm maxItems SpinBox upper bound matches helper MAX_BATCH_ITEMS (64).
    spin = page.findChild(QObject, "maxItemsSpinBox")
    if spin is None:
        for child in page.findChildren(QObject):
            if child.property("from") == 1 and child.property("to") is not None and child.property("value") is not None:
                spin = child
                break
    check(spin is not None and spin.property("to") == 64,
          f"ConfigGeneral maxItems SpinBox caps at 64 matching helper MAX_BATCH_ITEMS (got {spin.property('to') if spin else None})")
    page.deleteLater()
    QCoreApplication.sendPostedEvents(page, QEvent.DeferredDelete)


def _build_main_harness(pkg_dir, home_dir):
    """Stage main.qml with a lightweight org.kde.plasma.plasmoid stub for offscreen tests."""
    work_pkg = Path(home_dir) / "pkg"
    shutil.copytree(pkg_dir, work_pkg)
    main_qml_path = work_pkg / "contents/ui/main.qml"
    main_src = main_qml_path.read_text(encoding="utf-8")
    for attached_prop in ("backgroundHints", "status", "icon"):
        main_src = main_src.replace(f"Plasmoid.{attached_prop}:", f"property var _stub_{attached_prop}:")
    main_qml_path.write_text(main_src, encoding="utf-8")

    stubs_dir = Path(home_dir) / "stubs"
    plasmoid_mod = stubs_dir / "org/kde/plasma/plasmoid"
    plasmoid_mod.mkdir(parents=True, exist_ok=True)
    (plasmoid_mod / "qmldir").write_text(
        "module org.kde.plasma.plasmoid\n"
        "PlasmoidItem 1.0 PlasmoidItem.qml\n"
        "singleton Plasmoid 1.0 Plasmoid.qml\n",
        encoding="utf-8",
    )
    (plasmoid_mod / "PlasmoidItem.qml").write_text(
        "import QtQuick\n"
        "Item {\n"
        "    property var preferredRepresentation\n"
        "    property Component compactRepresentation\n"
        "    property Component fullRepresentation\n"
        "    property bool activationTogglesExpanded: false\n"
        "    property string toolTipMainText: ''\n"
        "    property string toolTipSubText: ''\n"
        "}\n",
        encoding="utf-8",
    )
    (plasmoid_mod / "Plasmoid.qml").write_text(
        "pragma Singleton\n"
        "import QtQuick\n"
        "import org.kde.plasma.core as PlasmaCore\n"
        "QtObject {\n"
        "    property int formFactor: PlasmaCore.Types.Horizontal\n"
        "    property var containment: ({\n"
        "        screenGeometry: Qt.rect(0, 0, 1440, 900),\n"
        "        availableScreenRect: Qt.rect(0, 32, 1440, 868)\n"
        "    })\n"
        "    property var configuration: ({\n"
        "        maxItems: 32,\n"
        "        autoClearOnDragOut: true,\n"
        "        openOnDrop: true,\n"
        "        pocketEdge: 'right'\n"
        "    })\n"
        "    signal activated()\n"
        "}\n",
        encoding="utf-8",
    )
    harness_path = work_pkg / "contents/ui/MainHarness.qml"
    harness_path.write_text(
        "import QtQuick\n"
        "import QtQuick.Window\n"
        "import QtQuick.Dialogs as Dialogs\n"
        "import org.kde.plasma.plasmoid\n"
        "import org.kde.plasma.core as PlasmaCore\n"
        "Window {\n"
        "    width: 300\n"
        "    height: 40\n"
        "    visible: true\n"
        "    readonly property QtObject applet: appletItem\n"
        "    readonly property QtObject pocketObj: appletItem.pocketDialog\n"
        "    readonly property QtObject contentObj: appletItem.pocketDialog.content\n"
        "    readonly property QtObject representation: viewLoader.item\n"
        "    readonly property var chip: representation ? representation.children[0] : null\n"
        "    MainApplet { id: appletItem }\n"
        "    Loader {\n"
        "        id: viewLoader\n"
        "        anchors.centerIn: parent\n"
        "        sourceComponent: appletItem.preferredRepresentation\n"
        "    }\n"
        "    function placeOnDesktop(): void {\n"
        "        Plasmoid.formFactor = PlasmaCore.Types.Planar;\n"
        "        viewLoader.width = width = 320;\n"
        "        viewLoader.height = height = 340;\n"
        "    }\n"
        "    function triggerShortcut(): void { Plasmoid.activated(); }\n"
        "    function multiSelect(dialog: QtObject): bool { return dialog.fileMode === Dialogs.FileDialog.OpenFiles; }\n"
        "    function chipHeight(): real { return chip ? chip.height : -1; }\n"
        "    function expectedChipHeight(): real { return representation ? representation.chipHeight : -1; }\n"
        "    function setScreenGeometry(sx: real, sy: real, sw: real, sh: real, ax: real, ay: real, aw: real, ah: real): void {\n"
        "        Plasmoid.containment = {\n"
        "            screenGeometry: Qt.rect(sx, sy, sw, sh),\n"
        "            availableScreenRect: Qt.rect(ax, ay, aw, ah)\n"
        "        };\n"
        "    }\n"
        "    function availableAreaJson(): string {\n"
        "        const a = appletItem.availableArea;\n"
        "        return JSON.stringify({ x: a.x, y: a.y, width: a.width, height: a.height });\n"
        "    }\n"
        "}\n",
        encoding="utf-8",
    )
    shutil.copy2(main_qml_path, work_pkg / "contents/ui/MainApplet.qml")
    return harness_path, stubs_dir


def test_desktop_picker(harness, root, pocket, invocations, home_dir):
    sample = Path(home_dir) / "first" / "a.txt"
    sample.parent.mkdir()
    sample.touch()
    pocket.requestClose()
    root.clearAll()
    QTest.qWait(300)
    start = len(invocations())
    harness.placeOnDesktop()
    harness.requestActivate()
    QTest.qWait(150)
    view = harness.property("representation")
    add = view.findChild(QQuickItem, "addFilesButton")
    folder = view.findChild(QQuickItem, "addFolderButton")
    check(bool(add and folder), "Desktop placement shows both buttons directly on the widget")
    if not add or not folder:
        return
    zone = view.findChild(QQuickItem, "emptyDropZone")
    # Plasma's desktop style can stay dark when the user switches to a light color scheme.
    content = view.findChild(QQuickItem, "desktopShelfContent")
    ink = content.property("ink")
    harness.setColor(ink)
    QTest.qWait(80)
    image = harness.grabWindow()
    background = image.pixelColor(round(4 * image.devicePixelRatio()), image.height() // 2)
    check(abs(ink.lightnessF() - background.lightnessF()) > 0.6,
          "Desktop text stays readable against a conflicting desktop background")
    check(abs(zone.mapToItem(content, QPointF(0, zone.height())).y() - content.height()) <= 0.5
          and content.height() >= harness.height() - 24,
          "The empty drop target fills the widget down to the bottom inset")
    check(len(invocations()) == start, "The empty desktop shelf starts no helpers")
    empty_meta_gen = root.property("metaGeneration")
    folder.forceActiveFocus(Qt.TabFocusReason)
    harness.triggerShortcut()
    QTest.qWait(160)
    check(
        add.hasActiveFocus()
        and not pocket.property("actuallyOpen")
        and len(invocations()) == start
        and root.property("metaGeneration") == empty_meta_gen,
        "Empty desktop activation focuses the file button without starting helpers",
    )
    device = QTest.createTouchDevice()
    for button, dialog_name in ((folder, "shelfFolderDialog"), (add, "shelfFilesDialog")):
        interface = QAccessible.queryAccessibleInterface(button)
        check(interface and interface.role() == QAccessible.Role.Button
              and interface.text(QAccessible.Text.Name) == button.property("accessibleName"),
              f"{button.objectName()} exposes its name and role")
        point = button.mapToScene(QPointF(button.width() / 2, button.height() / 2)).toPoint()
        QTest.touchEvent(harness, device).press(0, point, harness).commit()
        QTest.qWait(50)
        QTest.touchEvent(harness, device).release(0, point, harness).commit()
        QTest.qWait(150)
        dialog = view.findChild(QObject, dialog_name)
        check(dialog is not None and dialog.property("visible"), f"Touch opens {dialog_name}")
        if not dialog:
            return
        if button == folder:
            dialog.reject()
            QTest.qWait(120)
            check(button.hasActiveFocus() and len(invocations()) == start,
                  "Cancelling the desktop chooser restores focus without starting a helper")
        else:
            dialog.setProperty("selectedFile", QUrl.fromLocalFile(str(sample)))
            check(dialog.property("selectedFile").toLocalFile() == str(sample), "Desktop chooser selects the file")
            dialog.done(1)
    wait_for(lambda: len(js_val(root, "stagedItems")) == 1, "Desktop file selection reaches inspect")
    wait_for(
        lambda: ["send-targets"] in invocations()[start:]
        and not root.property("actionsLoading")
        and not root.property("sendTargetsLoading"),
        "Desktop targets are discovered",
    )
    check(not pocket.property("actuallyOpen"), "Desktop staging discovers actions in place")
    initial_devices = [d["id"] for d in (js_val(root, "sendTargets") or {}).get("kdeConnectDevices", [])]
    check(initial_devices == ["dev-pixel9"], f"Initial desktop targets contain only initial devices ({initial_devices})")
    extra_marker = Path(home_dir) / "extra-device"
    extra_marker.touch()
    before_activate = len(invocations())
    meta_gen = root.property("metaGeneration")
    folder.forceActiveFocus(Qt.TabFocusReason)
    harness.triggerShortcut()
    wait_for(
        lambda: root.property("metaGeneration") > meta_gen
        and not root.property("actionsLoading")
        and not root.property("sendTargetsLoading")
        and ["send-targets"] in invocations()[before_activate:],
        "Staged desktop activation refreshes sharing targets",
        seconds=3.0,
    )
    refreshed_devices = [d["id"] for d in (js_val(root, "sendTargets") or {}).get("kdeConnectDevices", [])]
    check(
        add.hasActiveFocus() and not pocket.property("actuallyOpen"),
        "Desktop activation focuses the file button in place",
    )
    check(
        ["list-actions", "--", str(sample)] in invocations()[before_activate:]
        and refreshed_devices == ["dev-pixel9", "dev-tablet"],
        f"Staged desktop activation refreshes actions and picks up newly available targets ({refreshed_devices})",
    )
    extra_marker.unlink(missing_ok=True)
    point = QPointF(160, 135)
    urls = [sample.as_uri(), "file:///tmp/second/b.txt", "file:///tmp/third/c.txt"]
    root.setProperty("configOverride", {"maxItems": 2})
    check(send_drag_enter(harness, point, urls) and not add.isEnabled(),
          "Desktop file drag disables the picker")
    check(send_drop(harness, point, urls), "The desktop shelf accepts local drops")
    wait_for(lambda: len(js_val(root, "stagedItems")) == 2, "Desktop batch appended", 1.5)
    check([it["path"] for it in js_val(root, "stagedItems")] == [str(sample), "/tmp/second/b.txt"]
          and "Shelf limit reached" in root.property("statusMessage") and not pocket.property("actuallyOpen"),
          "Picking then dropping preserves order, removes duplicates and enforces the configured limit")
    check(not any(call[0] in ("send-localsend", "send-kdeconnect") for call in invocations()[start:]),
          "Selecting files never starts a transfer")
    zip_button = view.findChild(QQuickItem, "createZipButton")
    check(zip_button.mapToScene(QPointF(0, zip_button.height())).y() <= harness.height() + 0.5,
          "A short desktop widget keeps its local actions inside the frame")


def test_picker_unavailable(pkg_dir, i18n):
    with tempfile.TemporaryDirectory(prefix="pf-dragshelf-unavailable-") as home_dir:
        harness_path, stubs_dir = _build_main_harness(pkg_dir, home_dir)
        # A platform backend may refuse to show a dialog without emitting rejected().
        (harness_path.parent / "ShelfPicker.qml").write_text(
            "import QtQuick\nItem { signal finished(var urls); function open(folder: bool): bool { return false; } }",
            encoding="utf-8",
        )
        engine = QQmlApplicationEngine()
        engine.addImportPath(str(stubs_dir))
        engine.rootContext().setContextObject(i18n)
        engine.load(QUrl.fromLocalFile(str(harness_path)))
        harness = engine.rootObjects()[0]
        root = harness.property("applet")
        pocket = harness.property("pocketObj")
        pocket.open(True)
        wait_for(lambda: pocket.property("focusWanted"), "Fallback test pocket accepts focus")
        content = harness.property("contentObj")
        button = content.findChild(QQuickItem, "addFilesButton")
        button.forceActiveFocus(Qt.TabFocusReason)
        QTest.keyClick(pocket, Qt.Key_Return)
        QTest.qWait(120)
        check(button.isEnabled() and root.property("statusError") and "Drag" in root.property("statusMessage"),
              "A chooser that cannot open releases its button and offers the drag fallback")
        check(pocket.handleDragEnter(True), "Local drag entry still works after the chooser fails")
        pocket.handleDragLeave()
        pocket.requestClose()
        harness.deleteLater()
        QCoreApplication.sendPostedEvents(harness, QEvent.DeferredDelete)


def test_end_to_end(pkg_dir, i18n):
    if not os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
        raise SystemExit("dragshelf_qml_test.py requires a private session bus (dbus-run-session)")

    dbus_mock = FakeDBusServices()
    if not dbus_mock.wait_ready():
        dbus_mock.stop()
        return

    old_home = os.environ.get("HOME")
    old_log = os.environ.get("PF_DRAGSHELF_TEST_LOG")
    with tempfile.TemporaryDirectory(prefix="pf-dragshelf-home-") as home_dir:
        helper_dir = Path(home_dir) / ".local/libexec/plasma-fusion"
        helper_dir.mkdir(parents=True, exist_ok=True)
        helper_path = helper_dir / "plasma-fusion-dragshelf"
        helper_path.write_text(FAKE_HELPER_SCRIPT, encoding="utf-8")
        helper_path.chmod(0o755)
        log_file = Path(home_dir) / "helper.log"
        os.environ["HOME"] = home_dir
        os.environ["PF_DRAGSHELF_TEST_LOG"] = str(log_file)

        harness_path, stubs_dir = _build_main_harness(pkg_dir, home_dir)

        def invocations():
            if not log_file.exists():
                return []
            return [json.loads(line) for line in log_file.read_text(encoding="utf-8").splitlines() if line.strip()]

        try:
            eng = QQmlApplicationEngine()
            eng.addImportPath(str(stubs_dir))
            eng.rootContext().setContextObject(i18n)
            eng.load(QUrl.fromLocalFile(str(harness_path)))
            check(bool(eng.rootObjects()), "main.qml end-to-end harness loads cleanly")
            if not eng.rootObjects():
                return
            harness = eng.rootObjects()[0]
            root = harness.property("applet")
            root.setProperty("hoverActivateDelayMs", 80)
            pocket = harness.property("pocketObj")
            pocket.setProperty("settleDelayMs", 60)
            pocket.setProperty("focusDelayMs", 40)

            # 0. Top-bar compact chip matches livechips 22 px scaled pill height (FusionMetrics.px(22)).
            QTest.qWait(80)
            check(harness.chipHeight() == harness.expectedChipHeight() and harness.chipHeight() > 0,
                  f"top-bar chip pill height matches FusionMetrics.px(22) (got {harness.chipHeight()})")

            # 1. Zero unsolicited helper calls while empty & closed.
            QTest.qWait(150)
            check(invocations() == [], f"zero unsolicited helper calls when empty & closed ({invocations()})")

            # 2. Widget shortcut (Plasmoid.activated) toggles pocket; zero helper calls when pocket opens empty.
            harness.triggerShortcut()
            QTest.qWait(150)
            check(pocket.property("actuallyOpen") is True and invocations() == [],
                  f"Plasmoid.activated opens pocket and invokes zero helpers when empty ({invocations()})")
            harness.triggerShortcut()
            QTest.qWait(120)
            check(pocket.property("actuallyOpen") is False, "Plasmoid.activated closes pocket")

            pocket.open(True)
            check(root.handleChipDragEnter(True), "A chip drag starts during the focus delay")
            QTest.qWait(150)
            check(not pocket.property("focusWanted"), "Delayed activation leaves focus flags alone during a chip drag")
            pocket.requestClose()
            check(pocket.property("actuallyOpen"), "Closing is deferred while the chip owns the drag")
            root.handleChipDragLeave()
            wait_for(lambda: not pocket.property("actuallyOpen"), "Deferred close completes after the chip drag")

            # 3a. Hovering non-file:// Chrome drags (web links, tabs, images, chrome://, data:) over
            # the top-bar chip DropArea must NOT light up the chip or open ShelfPocket.
            chip_pt = QPointF(150, 20)
            for web_urls in (
                ["https://example.com"],
                ["http://example.com/pic.png"],
                ["chrome://settings"],
                ["data:image/png;base64,AAAA"],
                ["file://server/share/a.txt"],
            ):
                acc = send_drag_enter(harness, chip_pt, web_urls)
                QTest.qWait(130)
                check(
                    acc is False
                    and root.property("chipDragHover") is False
                    and pocket.property("actuallyOpen") is False,
                    f"top-bar chip DropArea rejects non-file drag {web_urls} without highlighting or opening pocket",
                )
                send_drag_leave(harness)

            # 3b. Real DropArea drag containing at least one file:// URL highlights the chip and
            # opens ShelfPocket via hoverActivateTimer without stealing focus.
            mixed_chip_acc = send_drag_enter(harness, chip_pt, ["https://example.com", "file:///tmp/mixed-chip.txt"])
            check(
                mixed_chip_acc is True and root.property("chipDragHover") is True,
                "top-bar chip DropArea accepts mixed drag containing a local file:// URL",
            )
            wait_for(lambda: pocket.property("actuallyOpen") is True, "hoverActivateTimer opens pocket on real file:// DropArea hover")
            check(pocket.property("focusWanted") is False, "real DropArea hover-opened pocket does not steal focus")
            send_drag_leave(harness)
            QTest.qWait(40)
            root.togglePocket(False)
            wait_for(lambda: pocket.property("actuallyOpen") is False, "pocket closed after real DropArea hover check")

            # 3. Hovering a drag over the top-bar chip opens ShelfPocket after hoverActivateTimer without stealing focus.
            check(root.handleChipDragEnter(True) is True, "top-bar chip accepts URI drag")
            wait_for(lambda: pocket.property("actuallyOpen") is True, "hoverActivateTimer opens pocket on drag hover")
            check(pocket.property("focusWanted") is False, "hover-opened pocket does not steal focus")
            root.handleChipDragLeave()
            # Orphaned drop on chip after leave is safely ignored.
            check(root.handleChipDrop(["file:///tmp/orphan-chip.txt"]) is False,
                  "orphaned drop on top-bar chip is ignored")
            check(invocations() == [], f"orphaned chip drop invokes zero helpers ({invocations()})")

            # Close pocket so we also prove openOnDrop opens pocket and triggers list-actions + send-targets.
            root.togglePocket(False)
            wait_for(lambda: pocket.property("actuallyOpen") is False, "pocket closed before drop test")

            # 4. Dropping a file on chip runs inspect -> stages item -> opens pocket -> runs list-actions & send-targets.
            root.handleChipDragEnter(True)
            check(root.handleChipDrop(["file:///tmp/demo.png"]) is True, "valid drop on chip accepted")
            wait_for(
                lambda: len(js_val(root, "stagedItems") or []) == 1
                and pocket.property("actuallyOpen") is True
                and len(js_val(root, "serviceActions") or []) == 2
                and bool((js_val(root, "sendTargets") or {}).get("localsendAvailable")),
                "drop stages item, opens pocket, and loads service actions + send targets",
            )
            calls = invocations()
            check(["inspect", "--", "file:///tmp/demo.png"] in calls, f"inspect invoked with dropped URI ({calls})")
            check(["list-actions", "--", "/tmp/demo.png"] in calls, f"list-actions invoked after pocket open ({calls})")
            check(["send-targets"] in calls, f"send-targets invoked after pocket open ({calls})")

            # 5. Reveal in Dolphin sends FileManager1.ShowItems on private D-Bus.
            root.revealInDolphin(["file:///tmp/demo.png"])
            wait_for(lambda: len(dbus_mock.of_kind("show_items")) == 1, "FileManager1.ShowItems delivered on D-Bus")
            check(dbus_mock.of_kind("show_items")[0]["uris"] == ["file:///tmp/demo.png"],
                  f"ShowItems received exact file URI ({dbus_mock.of_kind('show_items')})")

            # 6. Copy Paths sends newline-joined paths to Klipper on private D-Bus.
            root.copyPaths(["/tmp/demo.png"])
            wait_for(lambda: len(dbus_mock.of_kind("clipboard")) == 1, "Klipper setClipboardContents delivered on D-Bus")
            check(dbus_mock.of_kind("clipboard")[0]["text"] == "/tmp/demo.png",
                  f"Copy Paths wrote exact path ({dbus_mock.of_kind('clipboard')})")

            # 7. Create ZIP runs builtin zip and stages the returned archive on the shelf.
            root.createZip(["/tmp/demo.png"])
            wait_for(lambda: len(js_val(root, "stagedItems") or []) == 2, "Create ZIP stages returned archive")
            staged_paths = [i["path"] for i in js_val(root, "stagedItems")]
            check(staged_paths == ["/tmp/demo.png", "/tmp/staged-bundle.zip"],
                  f"ZIP archive staged alongside existing item ({staged_paths})")

            # 8. Service action, KDE Connect, and LocalSend invoke exact helper CLI commands.
            root.runServiceAction("ark.desktop", "extract", ["/tmp/demo.png"])
            wait_for(
                lambda: ["run-action", "ark.desktop", "extract", "--", "/tmp/demo.png"] in invocations()
                and not root.property("busy"),
                "run-action command invoked and clears busy",
            )
            root.sendKdeConnect("dev-pixel9", "Pixel 9", ["/tmp/demo.png"])
            wait_for(
                lambda: ["send-kdeconnect", "dev-pixel9", "--", "/tmp/demo.png"] in invocations()
                and not root.property("busy"),
                "send-kdeconnect command invoked and clears busy",
            )
            check(
                str(root.property("statusMessage")) == "Share requested for Pixel 9",
                f"KDE Connect reports share request honestly ({root.property('statusMessage')!r})",
            )
            root.sendLocalSend(["/tmp/demo.png"])
            wait_for(
                lambda: ["send-localsend", "--", "/tmp/demo.png"] in invocations()
                and not root.property("busy"),
                "send-localsend command invoked and clears busy",
            )
            check(
                str(root.property("statusMessage")) == "Opened in LocalSend. Choose a destination in the terminal.",
                f"LocalSend reports terminal launch honestly ({root.property('statusMessage')!r})",
            )

            # Newline inside a single path still reports "Copied 1 path." cleanly.
            root.copyPaths(["/tmp/line1\nline2.txt"])
            wait_for(lambda: len(dbus_mock.of_kind("clipboard")) == 2, "Klipper received newline-containing path")
            check(
                str(root.property("statusMessage")) == "Copied 1 path.",
                f"copyPaths counts validated entries before joining ({root.property('statusMessage')!r})",
            )

            # 9. autoClearOnDragOut removes dragged item from shelf on non-Ignore drop.
            harness.property("contentObj").finishDragOut(["/tmp/demo.png"], Qt.CopyAction.value)
            QTest.qWait(80)
            after_drag = [i["path"] for i in js_val(root, "stagedItems")]
            check(after_drag == ["/tmp/staged-bundle.zip"],
                  f"autoClearOnDragOut removed dragged item and kept archive ({after_drag})")

            # 10. Clear All empties shelf and resets metadata cleanly.
            root.clearAll()
            check(js_val(root, "stagedItems") == [] and js_val(root, "serviceActions") == [],
                  "Clear All empties staged items and service actions")

            # 11. Concurrent drops preserve pending inspections and merge both batches cleanly.
            root.stageUris(["file:///tmp/slow-batch-a.txt"], False)
            root.stageUris(["file:///tmp/fast-batch-b.txt"], False)
            wait_for(
                lambda: len(js_val(root, "stagedItems") or []) == 2,
                "concurrent drops preserve and merge both pending inspect batches",
                seconds=3.0,
            )
            concurrent_paths = sorted(i["path"] for i in (js_val(root, "stagedItems") or []))
            check(
                concurrent_paths == ["/tmp/fast-batch-b.txt", "/tmp/slow-batch-a.txt"],
                f"both concurrent drop batches staged without dropping earlier batch ({concurrent_paths})",
            )

            # Clear All still cancels an in-flight inspect started before the clear.
            root.clearAll()
            root.stageUris(["file:///tmp/slow-batch-cancelled.txt"], False)
            QTest.qWait(40)
            root.clearAll()
            QTest.qWait(350)
            check(
                js_val(root, "stagedItems") == [],
                f"Clear All discards in-flight pre-clear inspect reply ({js_val(root, 'stagedItems')})",
            )

            # 12. Secondary monitor availableScreenRect is translated into global coordinates via screenGeometry.
            harness.setScreenGeometry(1920, 100, 2560, 1440, 0, 32, 2560, 1408)
            QTest.qWait(80)
            area_global = json.loads(harness.availableAreaJson())
            check(
                area_global == {"x": 1920, "y": 132, "width": 2560, "height": 1408},
                f"availableArea translates containment availableScreenRect into global coordinates ({area_global})",
            )
            pocket.open(False)
            QTest.qWait(100)
            check(
                pocket.property("x") >= 1920 and pocket.property("y") >= 132,
                f"pocket positions on secondary monitor global coordinates (x={pocket.property('x')}, y={pocket.property('y')})",
            )

            # 13. Dropping > 64 URIs caps the inspect batch at 64 before invoking the helper and reports the limit.
            root.clearAll()
            before_65 = len(invocations())
            uris_65 = [f"file:///tmp/over-{idx:02d}.txt" for idx in range(65)]
            root.stageUris(uris_65, False)
            wait_for(
                lambda: len(js_val(root, "stagedItems") or []) == 32,
                "65-URI drop caps inspect batch to 64 and stages up to cfgMaxItems (32)",
            )
            inspect_calls = [c for c in invocations()[before_65:] if c and c[0] == "inspect"]
            check(
                len(inspect_calls) == 1 and len(inspect_calls[0]) == 2 + 64,
                f"inspect invoked with exactly 64 bounded URIs ({len(inspect_calls[0]) - 2 if inspect_calls else 0})",
            )
            check(
                "Shelf limit reached" in str(root.property("statusMessage")),
                f"over-limit drop reports shelf limit status ({root.property('statusMessage')!r})",
            )

            test_desktop_picker(harness, root, pocket, invocations, home_dir)
            harness.deleteLater()
            QCoreApplication.sendPostedEvents(harness, QEvent.DeferredDelete)
            del eng
        finally:
            if old_home is not None:
                os.environ["HOME"] = old_home
            if old_log is None:
                os.environ.pop("PF_DRAGSHELF_TEST_LOG", None)
            else:
                os.environ["PF_DRAGSHELF_TEST_LOG"] = old_log
            dbus_mock.stop()


def test_real_helper_integration(pkg_dir, helper_path, i18n):
    """Run main.qml end-to-end against the real staged plasma-fusion-dragshelf helper."""
    if not os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
        raise SystemExit("dragshelf_qml_test.py requires a private session bus (dbus-run-session)")

    check(helper_path.is_file() and os.access(helper_path, os.X_OK),
          f"real staged helper exists and is executable ({helper_path})")

    old_home = os.environ.get("HOME")
    old_xdg_home = os.environ.get("XDG_DATA_HOME")
    old_path = os.environ.get("PATH", "")

    with tempfile.TemporaryDirectory(prefix="pf-dragshelf-real-") as home_dir:
        home_path = Path(home_dir)
        staged_helper_dir = home_path / ".local/libexec/plasma-fusion"
        staged_helper_dir.mkdir(parents=True, exist_ok=True)
        staged_helper = staged_helper_dir / "plasma-fusion-dragshelf"
        shutil.copy2(helper_path, staged_helper)
        staged_helper.chmod(0o755)

        # Scratch XDG kio/servicemenus/*.desktop: one matching text/plain and one matching all/allfiles.
        xdg_home = home_path / ".local/share"
        menus_dir = xdg_home / "kio/servicemenus"
        menus_dir.mkdir(parents=True, exist_ok=True)
        (menus_dir / "dragshelf-e2e.desktop").write_text(
            "[Desktop Entry]\n"
            "Type=Service\n"
            "MimeType=text/plain;\n"
            "X-KDE-Submenu=E2E Tools\n"
            "Actions=stamp;\n\n"
            "[Desktop Action stamp]\n"
            "Name=Stamp File\n"
            "Icon=checkmark\n"
            "Exec=/usr/bin/env true %F\n",
            encoding="utf-8",
        )
        (menus_dir / "dragshelf-all.desktop").write_text(
            "[Desktop Entry]\n"
            "Type=Service\n"
            "MimeType=all/allfiles;\n"
            "Actions=inspectall;\n\n"
            "[Desktop Action inspectall]\n"
            "Name=All Files Action\n"
            "Icon=document-properties\n"
            "Exec=/usr/bin/env true %F\n",
            encoding="utf-8",
        )

        # Scratch PATH prefix with deterministic localsend-cli + konsole stubs while keeping real busctl/gio.
        bin_dir = home_path / "bin"
        bin_dir.mkdir(parents=True, exist_ok=True)
        for stub_name in ("localsend-cli", "konsole"):
            stub_path = bin_dir / stub_name
            stub_path.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            stub_path.chmod(0o755)

        # Real file with a space in its name (tests %20 URI round-trip + shellQuote) and a broken symlink.
        files_dir = home_path / "files"
        files_dir.mkdir(parents=True, exist_ok=True)
        sample_file = files_dir / "hello world.txt"
        sample_payload = b"plasma fusion drag shelf e2e\n"
        sample_file.write_bytes(sample_payload)
        broken_link = files_dir / "broken-target.txt"
        broken_link.symlink_to(files_dir / "does-not-exist.txt")

        os.environ["HOME"] = home_dir
        os.environ["XDG_DATA_HOME"] = str(xdg_home)
        os.environ["PATH"] = str(bin_dir) + os.pathsep + old_path

        harness_path, stubs_dir = _build_main_harness(pkg_dir, home_dir)
        try:
            eng = QQmlApplicationEngine()
            eng.addImportPath(str(stubs_dir))
            eng.rootContext().setContextObject(i18n)
            eng.load(QUrl.fromLocalFile(str(harness_path)))
            check(bool(eng.rootObjects()), "real-helper main.qml harness loads cleanly")
            if not eng.rootObjects():
                return
            harness = eng.rootObjects()[0]
            root = harness.property("applet")
            pocket = harness.property("pocketObj")
            pocket.setProperty("settleDelayMs", 60)
            pocket.setProperty("focusDelayMs", 40)

            # 1. Drop real file URI + broken symlink -> real helper inspect -> stages item, skips broken link,
            #    opens pocket -> real helper list-actions + send-targets.
            check(root.handleChipDragEnter(True) is True, "real-helper: chip accepts drag enter")
            check(
                root.handleChipDrop([sample_file.as_uri(), broken_link.as_uri()]) is True,
                "real-helper: chip accepts drop of real file + broken symlink",
            )
            wait_for(
                lambda: len(js_val(root, "stagedItems") or []) == 1
                and pocket.property("actuallyOpen") is True
                and not root.property("actionsLoading")
                and not root.property("sendTargetsLoading")
                and any(a.get("menuFile") == "dragshelf-e2e.desktop" for a in (js_val(root, "serviceActions") or [])),
                "real-helper: inspect, list-actions, and send-targets complete via real plasma-fusion-dragshelf",
                seconds=8.0,
            )

            staged = js_val(root, "stagedItems") or []
            item0 = staged[0] if staged else {}
            check(
                item0.get("path") == str(sample_file)
                and item0.get("url") == sample_file.as_uri()
                and item0.get("name") == "hello world.txt"
                and item0.get("mime") == "text/plain"
                and item0.get("size") == len(sample_payload)
                and item0.get("isDir") is False,
                f"real-helper inspect contract matches main.qml ({item0})",
            )
            check(
                "Skipped 1" in str(root.property("statusMessage") or ""),
                f"real-helper skipped broken symlink surfaces status ({root.property('statusMessage')!r})",
            )

            actions = js_val(root, "serviceActions") or []
            e2e_act = next((a for a in actions if a.get("menuFile") == "dragshelf-e2e.desktop"), None)
            all_act = next((a for a in actions if a.get("menuFile") == "dragshelf-all.desktop"), None)
            check(
                e2e_act == {
                    "menuFile": "dragshelf-e2e.desktop",
                    "actionId": "stamp",
                    "name": "Stamp File",
                    "icon": "checkmark",
                    "submenu": "E2E Tools",
                }
                and all_act is not None
                and all_act.get("actionId") == "inspectall",
                f"real-helper list-actions matches scratch XDG service menus ({actions})",
            )

            targets = js_val(root, "sendTargets") or {}
            check(
                targets.get("kdeConnectRunning") is False
                and targets.get("kdeConnectDevices") == []
                and targets.get("localsendAvailable") is True,
                f"real-helper send-targets reports private bus kdeConnectRunning=false + localsendAvailable=true ({targets})",
            )

            # 2. Create ZIP via real helper builtin zip -> real .zip written next to file, staged on shelf,
            #    and list-actions re-filters for [text/plain, application/zip].
            root.createZip([str(sample_file)])
            expected_zip = files_dir / "hello world.zip"
            wait_for(
                lambda: len(js_val(root, "stagedItems") or []) == 2
                and not root.property("busy")
                and not root.property("actionsLoading"),
                "real-helper: builtin zip creates archive, stages it, and refreshes service actions",
                seconds=8.0,
            )
            staged_after = js_val(root, "stagedItems") or []
            zip_item = staged_after[1] if len(staged_after) > 1 else {}
            check(
                zip_item.get("path") == str(expected_zip)
                and zip_item.get("url") == expected_zip.as_uri()
                and zip_item.get("name") == "hello world.zip"
                and expected_zip.is_file()
                and zip_item.get("size") == expected_zip.stat().st_size,
                f"real-helper builtin zip staged real archive ({zip_item})",
            )
            if expected_zip.is_file():
                with zipfile.ZipFile(expected_zip, "r") as zf:
                    check(
                        zf.namelist() == ["hello world.txt"] and zf.read("hello world.txt") == sample_payload,
                        f"real-helper ZIP contains exact staged file payload ({zf.namelist()})",
                    )

            actions_after = js_val(root, "serviceActions") or []
            check(
                all(a.get("menuFile") != "dragshelf-e2e.desktop" for a in actions_after)
                and any(a.get("menuFile") == "dragshelf-all.desktop" for a in actions_after),
                f"real-helper multi-file MIME intersection drops text-only menu and keeps all/allfiles ({actions_after})",
            )

            # 3. Mixed drop containing https:// + remote file:// host + valid local file filters
            #    out unsupported URIs before invoking the real plasma-fusion-dragshelf helper.
            mixed_file = files_dir / "mixed-ok.txt"
            mixed_file.write_bytes(b"mixed-drop-payload\n")
            root.clearAll()
            check(root.handleChipDragEnter(True) is True, "real-helper: chip accepts drag enter for mixed drop")
            check(
                root.handleChipDrop([
                    "https://example.com/page",
                    "file://server/share/remote.txt",
                    mixed_file.as_uri(),
                ]) is True,
                "real-helper: mixed drop with https + remote file host + local file is accepted",
            )
            wait_for(
                lambda: len(js_val(root, "stagedItems") or []) == 1
                and not root.property("actionsLoading")
                and not root.property("sendTargetsLoading"),
                "real-helper: mixed drop filters unsupported URIs and stages local file via real helper",
                seconds=8.0,
            )
            staged_mixed = js_val(root, "stagedItems") or []
            mixed_item = staged_mixed[0] if staged_mixed else {}
            check(
                mixed_item.get("path") == str(mixed_file)
                and "Skipped 2" in str(root.property("statusMessage") or ""),
                f"real-helper: mixed drop staged local file and reported 2 skipped ({mixed_item}, status={root.property('statusMessage')!r})",
            )

            content = harness.property("contentObj")
            add = content.findChild(QQuickItem, "addFilesButton")
            folder = content.findChild(QQuickItem, "addFolderButton")
            check(add is not None and folder is not None, "real-helper: both picker controls are present")
            if add and folder:
                pocket.open(True)
                wait_for(lambda: pocket.property("focusWanted"), "Picker parent accepts keyboard focus")
                for button, name in ((add, "shelfFilesDialog"), (folder, "shelfFolderDialog")):
                    button.forceActiveFocus(Qt.TabFocusReason)
                    QTest.keyClick(pocket, Qt.Key_Return)
                    wait_for(lambda: (dialog := content.findChild(QObject, name)) is not None
                             and dialog.property("visible"), f"Enter opens {name}")
                    dialog = content.findChild(QObject, name)
                    if dialog is None:
                        continue
                    if button == add:
                        check(harness.multiSelect(dialog), "Add files opens in multiple selection mode")
                    dialog.reject()
                    QTest.qWait(150)
                    check(button.hasActiveFocus() and pocket.property("actuallyOpen")
                          and js_val(root, "stagedItems") == staged_mixed,
                          f"Cancelling {name} restores the button and leaves the batch alone")

                other = home_path / "other #1"
                other.mkdir()
                photo = other / "photo 100% #1?.txt "
                photo.write_text("synthetic", encoding="utf-8")
                Path(str(photo).rstrip()).write_text("different file", encoding="utf-8")
                for button, name, prop, path, count in (
                    (add, "shelfFilesDialog", "selectedFile", photo, 2),
                    (folder, "shelfFolderDialog", "selectedFolder", other, 3),
                ):
                    button.forceActiveFocus(Qt.TabFocusReason)
                    QTest.keyClick(pocket, Qt.Key_Space)
                    QTest.qWait(120)
                    dialog = content.findChild(QObject, name)
                    check(dialog is not None and dialog.property("visible"), f"Space opens {name}")
                    if dialog is None:
                        continue
                    check(dialog.setProperty(prop, QUrl.fromLocalFile(str(path))), "The picker accepts a local URL")
                    # FileDialog.accept() replaces selectedFile from the platform chooser.
                    # Finish with Dialog.Accepted using the synthetic selection instead.
                    dialog.done(1)
                    wait_for(lambda: len(js_val(root, "stagedItems")) == count, "Picker appends the accepted item")
                items = js_val(root, "stagedItems")
                check([i["path"] for i in items] == [str(mixed_file), str(photo), str(other)]
                      and items[-1]["isDir"], "Real picker selections preserve escaping, order and a single folder entry")

                for window, point in ((pocket, QPointF(75, 80)), (harness, QPointF(150, 20))):
                    generation = root.property("metaGeneration")
                    urls = [photo.as_uri()]
                    check(send_drag_enter(window, point, urls) and send_drop(window, point, urls),
                          "A selected file with a trailing space can also be dropped")
                    wait_for(lambda: root.property("metaGeneration") > generation, "Duplicate drop inspected")
                    check(js_val(root, "stagedItems") == items,
                          "Dropping the picked file again does not stage its similarly named neighbor")

                add.forceActiveFocus(Qt.TabFocusReason)
                QTest.keyClick(pocket, Qt.Key_Return)
                QTest.qWait(120)
                check(content.property("picking") and not pocket.handleDragEnter(True)
                      and not root.handleChipDragEnter(True), "An open picker rejects new drags on both surfaces")
                pocket.requestClose()
                QTest.qWait(450)
                check(not pocket.isVisible() and not content.property("picking")
                      and not content.findChild(QObject, "shelfFilesDialog")
                      and js_val(root, "stagedItems") == items,
                      "Closing the shelf discards the chooser without reopening or changing the batch")

            harness.deleteLater()
            QCoreApplication.sendPostedEvents(harness, QEvent.DeferredDelete)
            del eng
        finally:
            if old_home is not None:
                os.environ["HOME"] = old_home
            if old_xdg_home is None:
                os.environ.pop("XDG_DATA_HOME", None)
            else:
                os.environ["XDG_DATA_HOME"] = old_xdg_home
            os.environ["PATH"] = old_path


def main():
    stage_arg = sys.argv[1] if len(sys.argv) > 1 else ""
    pkg_dir, helper_path, tmp_stage = stage_package(stage_arg)
    ui_dir = pkg_dir / "contents/ui"
    try:
        app = QGuiApplication(sys.argv[:1])
        QAccessible.setActive(True)
        QIcon.setThemeSearchPaths(["/usr/share/icons"])
        QIcon.setThemeName("breeze")
        i18n = I18n()

        test_exec(ui_dir, i18n)
        test_pocket(ui_dir, i18n)
        test_content(ui_dir, i18n)
        test_config(pkg_dir, i18n)
        test_end_to_end(pkg_dir, i18n)
        test_real_helper_integration(pkg_dir, helper_path, i18n)
        test_picker_unavailable(pkg_dir, i18n)
        del app
    finally:
        if tmp_stage is not None:
            shutil.rmtree(tmp_stage, ignore_errors=True)

    print(f"dragshelf_qml_test: {checks} checks, {failed} failed", flush=True)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
