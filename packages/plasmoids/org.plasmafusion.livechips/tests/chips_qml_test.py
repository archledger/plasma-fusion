#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offscreen tests of the live chips' QML (not installed), on the staged package:

- the camera source (sources/Camera.qml) with a stand-in kpipewire camera monitor and a stand-in
  Exec: the apps reading a camera are looked up again while it runs (an app that starts reading a
  running camera changes no node's state), and none are left once it stops;
- the chips (ChipRow.qml) from the keyboard: Tab reaches the Keep awake chip, the recording's stop
  button and the capsule, and Space or Return runs each;
- names from other apps and from logins, and Spectacle's time, shown as plain text (not markup), in
  the panel (InUsePanel.qml) and the chips;
- the status items (sources/StatusItems.qml, with Plasma's D-Bus module) against a stand-in
  watcher and items on a private bus (fake_watcher.py): an item that unregisters while its
  properties are read is not shown when the reply comes after, one that stays is; a recording's
  time runs on with nothing logged, and the widget's debug output (for the session tests) has it;
  a recording with sound (Spectacle 6.8's title) is a recording too;
- the island (Island.qml, board Island.dc.html), its own window: shown while the bar is hidden and
  gone when it shows; 4 px from the top and centred on the screen, compact 32 px high and at least
  132 wide, not a pop-up of the bar's window (plasmashell keeps the bar shown while one of its
  pop-ups is visible); the bubble 6 px beside it with the island still centred; opened in place 400 px wide,
  where a click on Mute asks the app's microphone to mute and Esc closes it; in a full-screen
  window the 14 px row of dots.

  STAGE=$PWD/build/stage tools/build.sh livechips
  QT_QPA_PLATFORM=offscreen dbus-run-session --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.livechips/tests/chips_qml_test.py build/stage
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading

from PySide6.QtCore import (QEventLoop, QLoggingCategory, QMetaObject, QObject, QPoint, QRect, QSize, Qt, QTimer, QUrl, Q_ARG, Q_RETURN_ARG,
                            QtMsgType, Slot, qInstallMessageHandler)
from PySide6.QtGui import QGuiApplication, QIcon
from PySide6.QtQml import QQmlApplicationEngine, QQmlComponent, QQmlEngine
from PySide6.QtTest import QTest

PACKAGE = ".local/share/plasma/plasmoids/org.plasmafusion.livechips"
REPO_ROOT = Path(__file__).resolve().parents[4]


def subst(text, args):
    for i, a in enumerate(args):
        text = text.replace("%" + str(i + 1), str(a))
    return text


class I18n(QObject):
    """The i18n functions of a plasmoid's QML (KLocalizedContext), untranslated."""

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

    @Slot(str, str, str, result=str)
    @Slot(str, str, str, "QVariant", result=str)
    def i18ndc(self, domain, context, text, *args):
        return subst(text, args)


STUB_FILES = {
    # kpipewire's camera monitor: a list of camera nodes (display, state) and its counts. Each
    # monitor and Exec registers itself in Probe, for the test.
    "org/kde/pipewire/monitor/qmldir": "module org.kde.pipewire.monitor\nMediaRole 1.0 MediaRole.qml\n"
                                       "NodeState 1.0 NodeState.qml\nsingleton Probe 1.0 Probe.qml\n"
                                       "MediaMonitor 1.0 MediaMonitor.qml\n",
    # kpipewire's enums (MediaRole::Camera 2, pw_node_state idle 2 and running 3).
    "org/kde/pipewire/monitor/MediaRole.qml": "import QtQuick\nQtObject { enum Role { Unknown = -1, Camera = 2 } }\n",
    "org/kde/pipewire/monitor/NodeState.qml": "import QtQuick\nQtObject { enum State { Idle = 2, Running = 3 } }\n",
    "org/kde/pipewire/monitor/Probe.qml": "pragma Singleton\nimport QtQuick\nQtObject { property var monitor: null; property var exec: null }\n",
    "org/kde/pipewire/monitor/MediaMonitor.qml": "import QtQuick\nListModel {\n    property int role: -1\n"
                                                "    property bool detectionAvailable: true\n    property int runningCount: 0\n"
                                                "    Component.onCompleted: Probe.monitor = this\n}\n",
}
# Exec in place of the executable engine: counts the runs and answers with `output` (pw-dump).
STUB_EXEC = """import QtQuick
import org.kde.pipewire.monitor as Monitor
Item {
    property int runs: 0
    property string output: "[]"
    function run(command, handler) {
        runs += 1;
        if (handler) handler(0, output);
    }
    Component.onCompleted: Monitor.Probe.exec = this
}
"""
CAMERA_HARNESS = """import QtQuick
import org.kde.pipewire.monitor as Monitor
import "contents/ui/sources"
Item {
    readonly property var probe: Monitor.Probe
    // Plain values for the test (PySide converts no QML types).
    readonly property bool inUse: cam.inUse
    readonly property string apps: JSON.stringify(cam.apps)
    readonly property int runs: probe.exec ? probe.exec.runs : -1
    Camera { id: cam; refreshInterval: 200 }
    // A pw-dump graph: the camera and a video stream from it for each app.
    function graph(apps) {
        const out = [{ id: 30, type: "PipeWire:Interface:Node", info: { props: { "media.class": "Video/Source", "media.role": "Camera" } } }];
        apps.forEach((name, i) => {
            out.push({ id: 50 + i, type: "PipeWire:Interface:Node", info: { props: { "media.class": "Stream/Input/Video", "application.name": name } } });
            out.push({ id: 70 + i, type: "PipeWire:Interface:Link", info: { "output-node-id": 30, "input-node-id": 50 + i } });
        });
        return JSON.stringify(out);
    }
    function start(apps) {
        probe.exec.output = graph(apps);
        probe.monitor.append({ display: "Integrated Camera", state: Monitor.NodeState.Running });
        probe.monitor.runningCount = 1;
    }
    function readers(apps) { probe.exec.output = graph(apps); }
    function stop() {
        probe.monitor.setProperty(0, "state", Monitor.NodeState.Idle);
        probe.monitor.runningCount = 0;
    }
}
"""
KEYS_HARNESS = """import QtQuick
import QtQuick.Window
Window {
    width: 640
    height: 60
    visible: true
    property int awake: 0
    property int stops: 0
    property int capsules: 0
    readonly property bool awakeFocus: chips.keepAwakeItem.activeFocus
    readonly property bool stopFocus: chips.stopItem.activeFocus
    readonly property bool capsuleFocus: chips.capsuleItem.activeFocus
    FusionMetrics { id: m }
    ChipRow {
        id: chips
        anchors.centerIn: parent
        metrics: m
        dark: true
        capsule: ({ kinds: ["camera", "microphone"], tintKind: "" })
        recording: ({ time: "0:42" })
        keepAwakeOn: true
        keepAwakeLeft: ({ hours: 0, minutes: 24, total: 24 })
        panelOpen: false
        onKeepAwakeClicked: awake += 1
        onStopRecording: stops += 1
        onCapsuleClicked: capsules += 1
    }
    function focusFirst() { chips.keepAwakeItem.forceActiveFocus(Qt.TabFocusReason); }
}
"""
# The island on a 1440 x 900 screen, its content set by the test; declared in a window, as the
# widget's is in the bar's.
ISLAND_HARNESS = """import QtQuick
import QtQuick.Window
import "../code/chips.js" as Chips
Window {
    id: harness
    width: 200
    height: 60
    visible: true
    property bool barHidden: true
    property var content: ({ mode: "compact", items: ["privacy"], dots: ["camera", "microphone"] })
    property var actions: []
    property rect screen: Qt.rect(0, 0, 1440, 900)
    property var rows: [{ app: "Firefox", kinds: ["camera", "microphone"], action: "mute", microphones: [0], session: "", login: "" }]
    readonly property var window: island
    FusionMetrics { id: m }
    Island {
        id: island
        metrics: m
        dark: true
        barHidden: harness.barHidden
        screenGeometry: harness.screen
        content: harness.content
        rows: harness.rows
        recording: null
        keepAwakeLeft: null
        media: null
        onRowAction: row => harness.actions = harness.actions.concat([row.action])
    }
    function find(item, test) {
        if (test(item)) return item;
        for (const child of item.children) {
            const found = find(child, test);
            if (found) return found;
        }
        return null;
    }
    // The black shape (the frame's first child) and the bubble (its second), in screen pixels.
    function state() {
        const frame = island.mainItem, body = frame.children[0], bubble = frame.children[1];
        return JSON.stringify({ visible: island.visible, mode: island.mode, x: island.x, y: island.y, frame: frame.width,
                                transient: island.transientParent !== null,
                                body: [island.x + body.x, island.y + body.y, body.width, body.height],
                                bubble: bubble.visible ? [island.x + bubble.x, bubble.width] : null,
                                px32: m.px(32), px132: m.px(132), px400: m.px(400), px14: m.px(14), px6: m.px(6) });
    }
    // The centre of the visible button with this text, in the island window's pixels.
    function button(text) {
        const label = find(island.mainItem, i => i.text === text && i.visible && i.width > 0);
        if (!label) return "";
        const c = label.mapToItem(island.mainItem, label.width / 2, label.height / 2);
        return JSON.stringify([Math.round(c.x), Math.round(c.y)]);
    }
    function openIt() { island.open("privacy"); }
    // The compact island's leading part: the app's icon shown (its name; shown and not
    // transparent) and whether the kind's glyph shows.
    function leading() {
        const icon = find(island.mainItem, i => i.fallback !== undefined && i.source !== undefined && i.visible && i.opacity > 0 && i.width > 0);
        const glyph = find(island.mainItem, i => i.path !== undefined && String(i.path) !== "" && i.visible && i.width > 0);
        return JSON.stringify({ icon: icon ? String(icon.source) : "", glyph: glyph !== null });
    }
    // The rows' scrolling area: [its height, its content's height, whether it scrolls].
    function scroller() {
        const f = find(island.mainItem, i => i.contentHeight !== undefined && i.interactive !== undefined && i.visible);
        return f ? JSON.stringify([f.height, f.contentHeight, f.interactive]) : "null";
    }
    // The rows' names shown in the opened island.
    function names() {
        const out = [];
        const walk = item => {
            if (item.text !== undefined && item.visible && /^App /.test(String(item.text))) out.push(String(item.text));
            for (const child of item.children) walk(child);
        };
        walk(island.mainItem);
        return JSON.stringify(out);
    }
    function peek() { island.peek = true; }
    // Plasma's notice in the island, as the widget passes it (Chips.notice, Chips.island); a
    // percent below 0 makes it a text.
    function setNotice(icon, percent, maximum, text, privacy) {
        harness.content = Chips.island({ privacy: privacy || [], notice: Chips.notice(icon, percent < 0 ? null : percent, maximum, text) });
    }
    // The notice's parts on the screen: the glyph's path, the bar's fill and tick, the text and its colour.
    function noticeParts() {
        const fill = find(island.mainItem, i => i.objectName === "noticeFill" && i.visible);
        const tick = find(island.mainItem, i => i.objectName === "noticeTick" && i.visible);
        const glyph = find(island.mainItem, i => i.path !== undefined && String(i.path) !== "" && i.visible && i.width > 0);
        const text = find(island.mainItem, i => i.text !== undefined && i.font !== undefined && i.visible && String(i.text) !== "");
        const texts = [];
        const walk = item => {
            if (item.text !== undefined && item.font !== undefined && item.visible && String(item.text) !== "") texts.push(String(item.text));
            for (const child of item.children) walk(child);
        };
        walk(island.mainItem);
        const body = find(island.mainItem, i => i.objectName === "islandBody");
        return JSON.stringify({ glyph: glyph ? String(glyph.path) : "", fill: fill ? fill.width : -1, tick: tick ? tick.x : -1,
                                text: texts.length > 0 ? texts[texts.length - 1] : "", texts: texts,
                                colour: text ? String(text.color) : "", px96: m.px(96), keyLine: island.keyLine.a,
                                role: body.Accessible.role, name: body.Accessible.name,
                                staticText: Accessible.StaticText, button: Accessible.Button });
    }
    function glyphs() { return JSON.stringify(Chips.GLYPHS); }
}
"""
# Markup in an app's name, a login's user and Spectacle's time.
TEXT_HARNESS = """import QtQuick
import QtQuick.Layouts
import QtQuick.Window
Window {
    width: 800
    height: 400
    visible: true
    FusionMetrics { id: m }
    RowLayout {
        InUsePanel {
            id: panel
            metrics: m
            dark: true
            microphoneApps: [{ name: "<b>Zoom</b>", muted: false, setMuted: function (v) {} }]
            cameraApps: []
            cameraNames: []
            cameraInUse: false
            portalSessions: [{ key: "k", kind: "screen", app: "<i>Meet</i>", window: true, input: false }]
            logins: [{ id: "1", user: "<u>r</u>", host: "h", ssh: true, since: 0 }]
        }
        ChipRow {
            metrics: m
            dark: true
            capsule: ({ kinds: ["microphone"], tintKind: "microphone" })
            recording: ({ time: "<b>0:42</b>" })
            keepAwakeOn: false
            keepAwakeLeft: ({ hours: 0, minutes: 0, total: 0 })
            panelOpen: false
        }
    }
    TextMetrics { id: measure }
    // Every Text showing markup: drawn as plain text when it is as wide as its text measured as
    // plain text (markup read as such draws only the tagged word).
    property string shown: ""
    function texts() {
        const out = [];
        function walk(item) {
            if (item instanceof Text && item.text.indexOf("<") >= 0) {
                measure.font = item.font;
                measure.text = item.text;
                out.push({ text: item.text, plain: Math.abs(item.implicitWidth - measure.advanceWidth) <= 2 });
            }
            for (const child of item.children) {
                walk(child);
            }
        }
        walk(contentItem);
        shown = JSON.stringify(out);
    }
}
"""
STATUS_HARNESS = """import QtQuick
import "contents/ui/sources"
Item {
    readonly property string portal: JSON.stringify(items.portal.map(s => s.kind + " " + s.app))
    readonly property string recording: items.recording ? items.recording.time : ""
    StatusItems { id: items }
}
"""

failed = 0
checks = 0


def check(ok, what):
    global failed, checks
    checks += 1
    failed += not ok
    print(("PASS " if ok else "FAIL ") + what)


def wait(ms):
    loop = QEventLoop()
    QTimer.singleShot(ms, loop.quit)
    loop.exec()


def call(obj, name, *args):
    QMetaObject.invokeMethod(obj, name, Qt.DirectConnection, *[Q_ARG("QVariant", a) for a in args])


class Fake:
    """fake_watcher.py, with its output lines."""

    def __init__(self):
        self.proc = subprocess.Popen([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "fake_watcher.py")],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        self.lines = []
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.proc.stdout:
            self.lines.append(line.strip())

    def send(self, command):
        self.proc.stdin.write(command + "\n")
        self.proc.stdin.flush()

    def expect(self, line, ms=3000):
        for _ in range(ms // 50):
            if line in self.lines:
                return True
            wait(50)
        return False

    def stop(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=5)


def until(test, ms=3000):
    for _ in range(ms // 50):
        if test():
            return True
        wait(50)
    return test()


def status_items(root, i18n):
    if not os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
        raise SystemExit("the status items part needs a private session bus (dbus-run-session)")
    fake = Fake()
    if not fake.expect("ready"):
        raise SystemExit("fake_watcher.py did not start: %s" % fake.lines)
    # Messages of the widget's own, from here on.
    messages = []

    def handler(mode, context, text):
        if "livechips:" in text:
            messages.append((mode, context.category, text))
    qInstallMessageHandler(handler)
    try:
        engine = QQmlEngine()
        engine.rootContext().setContextObject(i18n)
        component = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(root, "status_harness.qml")))
        harness = component.create()
        if harness is None:
            raise SystemExit("status harness: " + "; ".join(e.toString() for e in component.errors()))
        wait(300)

        def portal():
            return json.loads(harness.property("portal"))
        # Item 1 unregisters while its properties are read; their reply comes after.
        fake.send("add 1 screen hold")
        check(fake.expect("getall 1"), "a new item is read")
        fake.send("drop 1")
        wait(300)
        fake.send("release 1")
        check(fake.expect("released 1 1"), "its reply goes once it unregistered")
        wait(500)
        check(portal() == [], "an item that unregistered while it was read is not shown (%s)" % portal())
        # Item 2 stays.
        fake.send("add 2 screen")
        check(until(lambda: portal() == ["screen Firefox"]), "an item that stays is shown (%s)" % portal())
        fake.send("drop 2")
        check(until(lambda: portal() == []), "and goes when it unregisters (%s)" % portal())
        # A recording runs on: nothing logged by default.
        fake.send("add 3 recording")
        check(until(lambda: harness.property("recording") == "0:41"), "a recording shows its time (%s)" % harness.property("recording"))
        for _ in range(3):
            fake.send("tick 3")
            wait(150)
        check(until(lambda: harness.property("recording") == "0:44"), "its time runs on (%s)" % harness.property("recording"))
        quiet = [m for m in messages if m[0] not in (QtMsgType.QtWarningMsg, QtMsgType.QtCriticalMsg, QtMsgType.QtFatalMsg)]
        check(quiet == [], "nothing is logged while it runs (%s)" % [m[2] for m in quiet][:3])
        # The debug output the session tests read.
        QLoggingCategory.setFilterRules("org.plasmafusion.livechips.debug=true")
        fake.send("tick 3")
        check(until(lambda: any('"time":"0:45"' in m[2] and m[1] == "org.plasmafusion.livechips" for m in messages)),
              "with the widget's debug output on, the status items are logged")
        QLoggingCategory.setFilterRules("")
        # A recording with sound (Spectacle 6.8's title, "Spectacle is Recording with Sound").
        fake.send("drop 3")
        check(until(lambda: harness.property("recording") == ""), "the recording ends with its item (%s)" % harness.property("recording"))
        fake.send("add 4 sound")
        check(until(lambda: harness.property("recording") == "0:41"),
              "a recording with sound shows its time too (%s)" % harness.property("recording"))
    finally:
        qInstallMessageHandler(None)
        fake.stop()


def osd_notices(root):
    from PySide6.QtDBus import QDBusConnection, QDBusMessage
    bus = QDBusConnection.sessionBus()
    if not bus.registerService("org.kde.plasmashell"):
        raise SystemExit("could not take org.kde.plasmashell on the private bus")

    def emit(member, *args):
        m = QDBusMessage.createSignal("/org/kde/osdService", "org.kde.osdService", member)
        m.setArguments(list(args))
        bus.send(m)
    engine = QQmlEngine()
    component = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(root, "contents/ui/sources/Osd.qml")))
    osd = component.create()
    if osd is None:
        raise SystemExit("Osd.qml: " + "; ".join(e.toString() for e in component.errors()))

    def shown():
        n = osd.property("notice")
        if n is None:
            return None
        n = n.toVariant() if hasattr(n, "toVariant") else n
        return n.get("value") if n.get("level") else n.get("text")
    wait(300)
    emit("osdProgress", "audio-volume-high", 60, 100, "")
    wait(300)
    check(shown() is None, "Plasma's notice before KWin asks for it: not shown (Plasma's pop-up may show it)")
    call(osd, "request")
    wait(100)
    check(shown() == "60", "  KWin asks (its pop-up is hidden here): the notice that just came shows (%s)" % shown())
    emit("osdProgress", "audio-volume-high", 65, 100, "")
    wait(300)
    check(shown() == "65", "  the next one while it shows takes its place (%s)" % shown())
    emit("osdText", "audio-volume-muted", "Audio Muted")
    wait(300)
    check(shown() == "Audio Muted", "  a text, unwrapped from the D-Bus module's value (%s)" % shown())
    wait(1300)
    emit("osdText", "audio-volume-muted", "Audio Muted")
    wait(1000)
    check(shown() == "Audio Muted", "  the same one again keeps it 1.8 s from then (%s)" % shown())
    wait(1200)
    check(shown() is None, "  1.8 s after the last one: gone (%s)" % shown())
    wait(1200)
    call(osd, "request")
    wait(100)
    check(shown() is None, "a request with no recent notice shows nothing old (%s)" % shown())
    emit("osdProgress", "video-display-brightness", 70, 100, "")
    wait(300)
    check(shown() == "70", "  one that comes just after the request shows (%s)" % shown())
    osd.deleteLater()
    bus.unregisterService("org.kde.plasmashell")


def main():
    stage = os.path.abspath(sys.argv[1])
    package = os.path.join(stage, PACKAGE)
    if not os.path.isdir(package):
        raise SystemExit("no staged live chips package in %s (tools/build.sh livechips)" % stage)
    work = tempfile.mkdtemp(prefix="livechips-qml-")
    try:
        shutil.copytree(package, os.path.join(work, "pkg"))
        root = os.path.join(work, "pkg")
        with open(os.path.join(root, "contents/ui/sources/Exec.qml"), "w") as f:
            f.write(STUB_EXEC)
        stubs = os.path.join(work, "stubs")
        for name, text in STUB_FILES.items():
            os.makedirs(os.path.dirname(os.path.join(stubs, name)), exist_ok=True)
            with open(os.path.join(stubs, name), "w") as f:
                f.write(text)
        with open(os.path.join(root, "camera_harness.qml"), "w") as f:
            f.write(CAMERA_HARNESS)
        with open(os.path.join(root, "contents/ui/keys_harness.qml"), "w") as f:
            f.write(KEYS_HARNESS)
        with open(os.path.join(root, "contents/ui/text_harness.qml"), "w") as f:
            f.write(TEXT_HARNESS)
        with open(os.path.join(root, "status_harness.qml"), "w") as f:
            f.write(STATUS_HARNESS)
        with open(os.path.join(root, "contents/ui/island_harness.qml"), "w") as f:
            f.write(ISLAND_HARNESS)

        app = QGuiApplication(sys.argv[:1])
        # The island's leading icon comes from the icon theme: offscreen, Qt looks only in :/icons,
        # so the system's themes are given (Breeze, which falls back to hicolor, as a session's).
        QIcon.setThemeSearchPaths(["/usr/share/icons"])
        QIcon.setThemeName("breeze")
        i18n = I18n()

        # ---- the camera's readers
        engine = QQmlEngine()
        engine.addImportPath(stubs)
        engine.rootContext().setContextObject(i18n)
        component = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(root, "camera_harness.qml")))
        harness = component.create()
        if harness is None:
            raise SystemExit("camera harness: " + "; ".join(e.toString() for e in component.errors()))
        def apps():
            return json.loads(harness.property("apps"))
        wait(50)
        check(not harness.property("inUse") and harness.property("runs") == 0, "no camera running: no pw-dump")
        call(harness, "start", ["Zoom"])
        wait(100)
        check(harness.property("inUse") and apps() == ["Zoom"], "a camera starts: its reader (%s)" % apps())
        # Firefox starts reading the camera that runs already: no node changes state.
        call(harness, "readers", ["Zoom", "Firefox"])
        wait(700)
        check(apps() == ["Zoom", "Firefox"], "an app that starts reading a running camera is seen (%s)" % apps())
        call(harness, "readers", ["Firefox"])
        wait(700)
        check(apps() == ["Firefox"], "an app that stops reading it goes (%s)" % apps())
        call(harness, "stop")
        wait(100)
        runs = harness.property("runs")
        wait(700)
        check(not harness.property("inUse") and apps() == [] and harness.property("runs") == runs,
              "the camera stops: no readers, no more pw-dump")

        # ---- the chips from the keyboard
        keys = QQmlApplicationEngine()
        keys.rootContext().setContextObject(i18n)
        keys.load(QUrl.fromLocalFile(os.path.join(root, "contents/ui/keys_harness.qml")))
        if not keys.rootObjects():
            raise SystemExit("keys harness failed to load")
        window = keys.rootObjects()[0]
        window.requestActivate()
        wait(200)
        call(window, "focusFirst")
        wait(50)
        check(window.property("awakeFocus"), "the Keep awake chip takes the keyboard focus")
        QTest.keyClick(window, Qt.Key_Space)
        wait(50)
        check(window.property("awake") == 1, "Space on the Keep awake chip opens Keep awake")
        QTest.keyClick(window, Qt.Key_Tab)
        wait(50)
        check(window.property("stopFocus"), "Tab moves to the recording's stop button")
        QTest.keyClick(window, Qt.Key_Return)
        wait(50)
        check(window.property("stops") == 1, "Return on the stop button finishes the recording")
        QTest.keyClick(window, Qt.Key_Tab)
        wait(50)
        check(window.property("capsuleFocus"), "Tab moves to the capsule")
        QTest.keyClick(window, Qt.Key_Space)
        wait(50)
        check(window.property("capsules") == 1, "Space on the capsule opens the panel")

        # ---- names as plain text
        text = QQmlApplicationEngine()
        text.rootContext().setContextObject(i18n)
        text.load(QUrl.fromLocalFile(os.path.join(root, "contents/ui/text_harness.qml")))
        if not text.rootObjects():
            raise SystemExit("text harness failed to load")
        wait(200)
        call(text.rootObjects()[0], "texts")
        shown = json.loads(text.rootObjects()[0].property("shown") or "[]")
        check(sorted(t["text"] for t in shown) == ["<b>0:42</b>", "<b>Zoom</b>", "<i>Meet</i>", "<u>r</u> from h"],
              "the names with markup are on the screen (%s)" % [t["text"] for t in shown])
        check(shown and all(t["plain"] for t in shown), "names and the recording's time are shown as plain text (%s)" % shown)

        # ---- the island
        isl = QQmlApplicationEngine()
        isl.rootContext().setContextObject(i18n)
        isl.load(QUrl.fromLocalFile(os.path.join(root, "contents/ui/island_harness.qml")))
        if not isl.rootObjects():
            raise SystemExit("island harness failed to load")
        h = isl.rootObjects()[0]

        def island():
            return json.loads(QMetaObject.invokeMethod(h, "state", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        wait(700)
        s = island()
        check(s["visible"] and s["mode"] == "compact", "the bar hidden, a call: the island shows, compact (%s)" % s)
        bx, by, bw, bh = s["body"]
        check(by == 4 and bh == s["px32"] and bw >= s["px132"], "  4 px from the top, 32 px high, at least 132 wide (%s)" % s["body"])
        check(abs(bx + bw / 2 - 720) <= 1, "  centred on the screen (%s)" % s["body"])
        check(not s["transient"], "  not a pop-up of the bar's window (no transient parent: the bar can hide)")
        # The leading part: the app's icon, or the kind's glyph when the icon theme has none for it
        # (Kirigami.Icon's valid only says a source is set, so its status says whether it was
        # found; hicolor, which every theme falls back to, has kwin).
        def leading():
            return json.loads(QMetaObject.invokeMethod(h, "leading", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        row = {"kinds": ["camera", "microphone"], "action": "mute", "microphones": [0], "session": "", "login": ""}
        h.setProperty("rows", [dict(row, app="KWin")])
        wait(300)
        lead = leading()
        check(lead["icon"] == "kwin" and not lead["glyph"], "  an app with an icon: its icon leads the island (%s)" % lead)
        h.setProperty("rows", [dict(row, app="No Such App 42")])
        wait(300)
        lead = leading()
        check(lead["icon"] == "" and lead["glyph"], "  an app without one: the camera's glyph leads it, not a stand-in icon (%s)" % lead)
        h.setProperty("rows", [dict(row, app="Firefox")])
        wait(300)
        h.setProperty("content", {"mode": "compact", "items": ["privacy", "music"], "dots": ["camera", "microphone"]})
        wait(700)
        s = island()
        bx, by, bw, bh = s["body"]
        check(s["bubble"] is not None and s["bubble"][0] == bx + bw + s["px6"] and s["bubble"][1] == s["px32"],
              "two things: the second in a 32 px bubble 6 px beside it (%s)" % s)
        check(abs(bx + bw / 2 - 720) <= 1, "  the island still centred on the screen (%s)" % s["body"])
        check(s["x"] <= bx and s["bubble"][0] + s["bubble"][1] <= s["x"] + s["frame"],
              "  both inside the island's window (%s)" % s)
        h.setProperty("content", {"mode": "compact", "items": ["privacy"], "dots": ["camera", "microphone"]})
        call(h, "openIt")
        wait(900)
        s = island()
        check(s["mode"] == "opened" and s["body"][2] == s["px400"], "a click opens it in place, 400 px wide (%s)" % s)
        check(abs(s["body"][0] + s["body"][2] / 2 - 720) <= 1, "  still centred (%s)" % s["body"])
        at = QMetaObject.invokeMethod(h, "button", Qt.DirectConnection, Q_RETURN_ARG("QVariant"), Q_ARG("QVariant", "Mute"))
        window = h.property("window")
        if at:
            QTest.mouseClick(window, Qt.LeftButton, Qt.NoModifier, QPoint(*json.loads(at)))
            wait(100)
        actions = h.property("actions")
        actions = actions.toVariant() if hasattr(actions, "toVariant") else actions
        check(list(actions or []) == ["mute"], "  Mute asks the app's microphone to mute (%s at %s)" % (actions, at))
        window.requestActivate()
        wait(200)
        QTest.keyClick(window, Qt.Key_Escape)
        wait(900)
        check(island()["mode"] == "compact", "  Esc closes it (%s)" % island()["mode"])
        # Five apps at once: a row for each, none left out.
        h.setProperty("rows", [{"app": "App %d" % i, "kinds": ["microphone"], "action": "mute", "microphones": [i], "session": "", "login": ""}
                               for i in range(1, 6)])
        call(h, "openIt")
        wait(900)
        shown = json.loads(QMetaObject.invokeMethod(h, "names", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        check(shown == ["App %d" % i for i in range(1, 6)], "  five apps: a row for each (%s)" % shown)
        QTest.keyClick(window, Qt.Key_Escape)
        wait(900)
        # Twelve apps on a screen 400 px high: the island stays on it, the rows scroll.
        h.setProperty("screen", QRect(0, 0, 1440, 400))
        h.setProperty("rows", [{"app": "App %d" % i, "kinds": ["microphone"], "action": "mute", "microphones": [i], "session": "", "login": ""}
                               for i in range(1, 13)])
        call(h, "openIt")
        wait(900)
        s = island()
        scroll = json.loads(QMetaObject.invokeMethod(h, "scroller", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        check(s["body"][1] + s["body"][3] <= 400 and scroll and scroll[2] and scroll[1] > scroll[0],
              "  twelve apps on a 400 px screen: the island stays on it, its rows scroll (%s, %s)" % (s["body"], scroll))
        QTest.keyClick(window, Qt.Key_Escape)
        wait(900)
        # A screen 300 px wide: the opened island fits it, 8 px from each side.
        h.setProperty("screen", QRect(0, 0, 300, 900))
        call(h, "openIt")
        wait(900)
        s = island()
        check(s["body"][0] >= 4 and s["body"][0] + s["body"][2] <= 296, "  a screen 300 px wide: the opened island fits it (%s)" % s["body"])
        QTest.keyClick(window, Qt.Key_Escape)
        wait(900)
        h.setProperty("screen", QRect(0, 0, 1440, 900))
        h.setProperty("rows", [{"app": "Firefox", "kinds": ["camera", "microphone"], "action": "mute", "microphones": [0], "session": "", "login": ""}])
        # The window resized from outside (as a platform does when the focus changes its flags; the
        # Dialog then sizes its main item to the window): while it opens, and once it has opened.
        call(h, "openIt")
        wait(100)
        window.resize(QSize(100, 30))
        wait(900)
        s = island()
        check(s["body"][2] == s["px400"] and abs(s["x"] + s["frame"] / 2 - 720) <= 1 and s["frame"] >= s["body"][2],
              "  resized from outside while it opens: opened and centred all the same (%s)" % s)
        window.resize(QSize(100, 30))
        wait(300)
        QTest.keyClick(window, Qt.Key_Escape)
        wait(900)
        call(h, "openIt")
        wait(900)
        s = island()
        check(s["mode"] == "opened" and abs(s["x"] + s["frame"] / 2 - 720) <= 1 and s["frame"] >= s["body"][2],
              "  resized from outside once opened: closed and opened again, its window fits (%s)" % s)
        QTest.keyClick(window, Qt.Key_Escape)
        wait(900)
        h.setProperty("content", {"mode": "dots", "items": [], "dots": ["camera", "microphone"]})
        wait(900)
        s = island()
        check(s["mode"] == "dots" and s["body"][3] == s["px14"] and s["body"][1] == 4, "a full-screen window: the 14 px row of dots (%s)" % s)
        # The pointer on the dots shows the island; full screen ends and comes back: the dots again.
        call(h, "peek")
        wait(600)
        check(island()["mode"] == "compact", "  the pointer on them: the compact island (%s)" % island()["mode"])
        h.setProperty("content", {"mode": "compact", "items": ["privacy"], "dots": ["camera", "microphone"]})
        wait(300)
        h.setProperty("content", {"mode": "dots", "items": [], "dots": ["camera", "microphone"]})
        wait(900)
        check(island()["mode"] == "dots", "  full screen ends and comes back: the dots again (%s)" % island()["mode"])
        # ---- Plasma's notices in the island (board: volume, brightness and Plasma's notices)
        def parts():
            return json.loads(QMetaObject.invokeMethod(h, "noticeParts", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        glyph_paths = json.loads(QMetaObject.invokeMethod(h, "glyphs", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        call(h, "setNotice", "audio-volume-high", 60, 100, "", [])
        wait(900)
        s, n = island(), parts()
        check(s["visible"] and s["mode"] == "compact" and abs(s["body"][0] + s["body"][2] / 2 - 720) <= 1 and s["body"][3] == s["px32"],
              "a volume key: the island shows the level, compact and centred (%s)" % s)
        check(n["glyph"] == glyph_paths["speaker"] and abs(n["fill"] - 0.6 * n["px96"]) <= 1 and n["tick"] < 0 and n["text"] == "60"
              and n["colour"] == "#ffffff", "  the speaker, the 96 px bar 60 %% full, no tick, 60 in white (%s)" % n)
        check(n["keyLine"] == 0, "  no key line (the board's notices have none) (%s)" % n["keyLine"])
        check(n["role"] == n["staticText"] and n["name"] == "Volume 60%",
              "  read as what it says, not as a button (%s %s)" % (n["role"], n["name"]))
        call(h, "setNotice", "audio-volume-high-warning", 115, 150, "", [])
        wait(500)
        n = parts()
        check(abs(n["fill"] - 115 / 150 * n["px96"]) <= 1 and abs(n["tick"] - 100 / 150 * n["px96"]) <= 1 and n["colour"] == "#f5c08c",
              "  115 of 150: the tick at 100 %%, the warning colour (%s)" % n)
        call(h, "setNotice", "audio-volume-high-danger", 130, 150, "", [])
        wait(500)
        check(parts()["colour"] == "#ff8a8f", "  past 125: the danger colour (%s)" % parts())
        call(h, "setNotice", "video-display-brightness", 75, 100, "DELL U2723", [])
        wait(500)
        n = parts()
        check(n["texts"] == ["DELL U2723", "75"] and n["name"] == "Brightness DELL U2723 75%",
              "  one screen of several: its name before the level, and read with it (%s, %s)" % (n["texts"], n["name"]))
        call(h, "setNotice", "audio-volume-muted", -1, 0, "Audio Muted", [])
        wait(500)
        n = parts()
        check(n["glyph"] == glyph_paths["speakerOff"] and n["text"] == "Audio Muted" and n["fill"] < 0,
              "  muted: the crossed-out speaker and Audio Muted, no bar (%s)" % n)
        call(h, "setNotice", "notifications-disabled", -1, 0, "Notifications Off", [])
        wait(500)
        n = parts()
        check(n["glyph"] == glyph_paths.get("bellOff", "?") and n["text"] == "Notifications Off" and n["name"] == "Notifications Off",
              "  Do Not Disturb: the island's crossed-out bell, not Plasma's icon, and Plasma's words (%s)" % n)
        bx, by, bw, bh = island()["body"]
        QTest.mouseClick(window, Qt.LeftButton, Qt.NoModifier, QPoint(int(bx - island()["x"] + bw / 2), int(by - island()["y"] + bh / 2)))
        wait(600)
        check(island()["mode"] == "compact", "  a click on a notice opens nothing (%s)" % island()["mode"])
        call(h, "setNotice", "audio-volume-high", 40, 100, "", ["camera", "microphone"])
        wait(500)
        check(json.loads(QMetaObject.invokeMethod(h, "state", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))["mode"] == "compact"
              and parts()["text"] == "40", "  during a call: the notice takes the island (%s)" % parts())
        h.setProperty("content", {"mode": "compact", "items": ["privacy"], "dots": ["camera", "microphone"]})
        wait(500)
        check(parts()["text"] == "" and parts()["fill"] < 0 and parts()["role"] == parts()["button"],
              "  and the call is back after it, a button again (%s)" % parts())

        h.setProperty("barHidden", False)
        wait(900)
        check(not island()["visible"], "the bar shows: the island goes (%s)" % island())

        # ---- Plasma's notices: the source (sources/Osd.qml), on a private bus where this process
        # is plasmashell sending its Osd's signals
        osd_notices(root)

        # ---- the status items, on a private bus
        status_items(root, i18n)

        # ---- Stage 1 Task 6 luxury motion curves, tabular numerals, and rims across livechips, clockpill, meters, appname, pen
        shell_luxury_checks(stage, root, i18n)
        del app
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print("chips_qml_test: %d checks, %d failed" % (checks, failed))
    return 1 if failed else 0


RIM_INSPECTOR_JS = """
    function inspectRim(rim, parentRect, borderOverride) {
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
            alpha: rim.color !== undefined ? rim.color.a : -1,
            inside: inside
        };
    }
"""

TNUM_LIVECHIPS_HARNESS = """import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import QtQuick.Window
Window {
    id: host
    width: 520
    height: 520
    visible: true
    property var content: ({ mode: "compact", items: ["recording"], dots: ["camera"] })
    property var recordingObj: ({ time: "01:23" })
    property var keepAwakeObj: ({ hours: 1, minutes: 30, total: 90 })
    property var privacyRows: [{ app: "Firefox", kinds: ["camera", "microphone"], action: "mute", microphones: [0], session: "", login: "" }]
    property var mediaObj: QtObject {
        property string identity: "VLC"
        property string track: "Nocturne"
        property string artist: "Chopin"
        property string artUrl: ""
        property string iconName: "audio-x-generic"
        property bool playing: false
        property real position: 42000000
        property real length: 180000000
        property bool canPrevious: true
        property bool canPlayPause: true
        property bool canNext: true
        function updatePosition() {}
    }
    FusionMetrics { id: m }
    Island {
        id: island
        metrics: m
        dark: true
        barHidden: true
        screenGeometry: Qt.rect(0, 0, 1440, 900)
        content: host.content
        rows: host.privacyRows
        recording: host.recordingObj
        keepAwakeLeft: host.keepAwakeObj
        media: host.mediaObj
    }
    ChipRow {
        id: chipRow
        metrics: m
        dark: true
        capsule: ({ kinds: ["microphone"], tintKind: "microphone" })
        recording: host.recordingObj
        keepAwakeOn: true
        keepAwakeLeft: host.keepAwakeObj
        panelOpen: false
    }
    InUsePanel {
        id: panel
        metrics: m
        dark: true
        microphoneApps: []
        cameraApps: []
        cameraNames: []
        cameraInUse: false
        portalSessions: []
        logins: [{ id: "1", user: "ada", host: "10.0.0.5", ssh: true, since: 1700000000000 }]
    }
    function probeTnum(rootItem, patterns) {
        const hits = [];
        function walk(it) {
            if (it && it.text !== undefined && it.font !== undefined) {
                const txt = String(it.text);
                for (const p of patterns) {
                    if (txt.indexOf(p) !== -1) {
                        hits.push({ text: txt, tnum: !!(it.font.features && it.font.features["tnum"] === 1) });
                        break;
                    }
                }
            }
            const ch = it && it.children ? it.children : [];
            for (let i = 0; i < ch.length; ++i) walk(ch[i]);
        }
        walk(rootItem);
        return JSON.stringify(hits);
    }
    function checkAllTnum() {
        island.open("recording");
        const recIsland = JSON.parse(probeTnum(island.mainItem, ["01:23"]));
        island.open("music");
        const musIsland = JSON.parse(probeTnum(island.mainItem, ["0:42", "-2:18"]));
        const chipHits = JSON.parse(probeTnum(chipRow, ["01:23", "1 h 30 min"]));
        const panelHits = JSON.parse(probeTnum(panel, ["10.0.0.5"]));
        island.close();
        return JSON.stringify({ recIsland: recIsland, musIsland: musIsland, chipHits: chipHits, panelHits: panelHits });
    }
""" + RIM_INSPECTOR_JS + """
    function findByName(item, name) {
        if (!item) return null;
        if (item.objectName === name) return item;
        const ch = item.children || [];
        for (let i = 0; i < ch.length; ++i) {
            const f = findByName(ch[i], name);
            if (f) return f;
        }
        return null;
    }
    function findButtonByText(item, txt) {
        if (!item) return null;
        const ch = item.children || [];
        for (let i = 0; i < ch.length; ++i) {
            const c = ch[i];
            if (c && c.text === txt && c.ink !== undefined && c.fill !== undefined) return c;
            const f = findButtonByText(c, txt);
            if (f) return f;
        }
        return null;
    }
    function findRimOf(rect) {
        if (!rect || !rect.children) return null;
        for (let i = 0; i < rect.children.length; ++i) {
            const c = rect.children[i];
            if (!c) continue;
            if (c.objectName && c.objectName.indexOf("Rim") !== -1) return c;
            if (c.y === 1 && c.height === 1) return c;
            for (let j = 0; j < (c.children ? c.children.length : 0); ++j) {
                if (c.children[j] && c.children[j].preferredRendererType !== undefined) return c;
            }
        }
        return null;
    }
    function setIslandMode(mode, openKind) {
        if (mode === "bubble") {
            host.content = ({ mode: "compact", items: ["recording", "music"], dots: ["camera"] });
            island.close();
        } else if (mode === "dots") {
            host.content = ({ mode: "dots", items: [], dots: ["camera", "microphone"] });
            island.close();
        } else {
            host.content = ({ mode: "compact", items: ["privacy", "recording"], dots: ["camera"] });
            island.open(openKind || "");
        }
    }
    function islandRimState() {
        const frame = island.mainItem;
        const body = frame.children[0];
        const bubble = frame.children[1];
        const bodyRim = findByName(body, "islandRim");
        const bubbleRim = findByName(bubble, "islandBubbleRim");
        const stopBtn = findButtonByText(body, "Stop");
        const muteBtn = findButtonByText(body, "Mute");
        return JSON.stringify({
            frameBodyOk: body && body.objectName === "islandBody",
            frameBubbleOk: bubble && bubble.radius === bubble.height / 2,
            mode: island.mode,
            bodyRim: inspectRim(bodyRim, body),
            bubbleRim: inspectRim(bubbleRim, bubble),
            stopBtnRim: stopBtn ? inspectRim(findRimOf(stopBtn), stopBtn, 0) : { exists: false },
            muteBtnRim: muteBtn ? inspectRim(findRimOf(muteBtn), muteBtn, 0) : { exists: false }
        });
    }
}
"""

WORKSPACE_DOTS_HARNESS = """import QtQuick
import QtQuick.Window
Window {
    id: host
    width: 220
    height: 60
    visible: true
    property int activeIdx: 0
    Motion { id: motion }
    WorkspaceDots {
        id: dots
        motion: motion
        count: 3
        currentIndex: host.activeIdx
        names: ["One", "Two", "Three"]
        activeColor: "#e8ebf4"
        inkColor: "#ffffff"
        focusColor: "#8ab8ff"
    }
    function dotWidths() {
        const ws = [];
        function walk(it) {
            if (it && it.radius === 3 && it.height === 6 && (Math.abs(it.width - 18) < 9 || Math.abs(it.width - 6) < 9)) {
                ws.push(it.width);
            }
            const ch = it && it.children ? it.children : [];
            for (let i = 0; i < ch.length; ++i) walk(ch[i]);
        }
        walk(dots);
        return JSON.stringify(ws);
    }
}
"""

CLOCK_TNUM_HARNESS = """import QtQuick
import QtQuick.Shapes
import QtQuick.Window
Window {
    id: host
    width: 420
    height: 520
    visible: true
    FusionMetrics { id: m }
    WorldClocks {
        id: world
        metrics: m
        textColor: "#e8ebf4"
        secondaryColor: "#8f98b3"
        zones: ["Local"]
    }
    LayoutMenu {
        id: layoutMenu
        y: 300
        mode: "floating"
    }
    function clockTnums() {
        const res = [];
        function walk(it) {
            if (it && it.font !== undefined && it.px !== undefined && it.weight === 400 && String(it.text) !== "Local time") {
                res.push({ text: String(it.text), px: it.px, tnum: !!(it.font.features && it.font.features["tnum"] === 1) });
            }
            const ch = it && it.children ? it.children : [];
            for (let i = 0; i < ch.length; ++i) walk(ch[i]);
        }
        walk(world);
        return JSON.stringify(res);
    }
    function menuRimInfo() {
        let rim = null;
        function walk(it) {
            if (!it) return;
            if (it.objectName === "layoutMenuRim-floating") { rim = it; return; }
            const ch = it.children || [];
            for (let i = 0; i < ch.length; ++i) walk(ch[i]);
        }
        walk(layoutMenu);
        return JSON.stringify(inspectRim(rim, rim ? rim.parent : null, 0));
    }
""" + RIM_INSPECTOR_JS + """
}
"""

METERS_TNUM_HARNESS = """import QtQuick
import QtQuick.Shapes
import QtQuick.Window
Window {
    id: host
    width: 340
    height: 440
    visible: true
    Readings {
        id: mockReadings
    }
    QtObject {
        id: hostMock
        property real cpuPercent: 42
        property int cpuLevel: 0
        property real memoryPercent: 65
        property int memoryLevel: 0
        property real downRate: 1024
        property real upRate: 512
        property real degrees: 55
        property int temperatureLevel: 0
        property bool temperatureSeen: true
        function percentText(v) { return Math.round(v) + "%" }
        function rateText(v, s) { return v + " B/s" }
        function degreesText(v) { return Math.round(v) + "°C" }
        function accessibleName(k) { return k }
        function openSystemMonitor() {}
    }
    MetersPopup {
        id: popup
        host: hostMock
        readings: mockReadings
    }
    function noteTnums() {
        const res = [];
        function walk(it) {
            if (it && it.text !== undefined && it.font !== undefined) {
                const t = String(it.text);
                if (t.indexOf("42%") !== -1 || t.indexOf("65") !== -1 || t.indexOf("in use") !== -1 || it.px === 11.5) {
                    res.push({ text: t, px: it.px !== undefined ? it.px : -1, tnum: !!(it.font.features && it.font.features["tnum"] === 1) });
                }
            }
            const ch = it && it.children ? it.children : [];
            for (let i = 0; i < ch.length; ++i) walk(ch[i]);
        }
        walk(popup);
        return JSON.stringify(res);
    }
    function monitorRimInfo() {
        let btn = null;
        function walk(it) {
            if (!it) return;
            if (it.text === "Open System Monitor" && it.background !== undefined) { btn = it; return; }
            const ch = it.children || [];
            for (let i = 0; i < ch.length; ++i) walk(ch[i]);
        }
        walk(popup);
        if (!btn || !btn.background) return JSON.stringify({ exists: false });
        const p = btn.background;
        let rim = null;
        for (let i = 0; i < p.children.length; ++i) {
            const c = p.children[i];
            if ((c.objectName && c.objectName.indexOf("Rim") !== -1) || (c.y === 1 && c.height === 1)
                || (c.children && c.children.length > 0 && c.children[0].preferredRendererType !== undefined)) {
                rim = c;
                break;
            }
        }
        if (!rim) return JSON.stringify({ exists: false });
        return JSON.stringify(inspectRim(rim, p, 0));
    }
""" + RIM_INSPECTOR_JS + """
}
"""

APPNAME_PEN_HARNESS = """import QtQuick
import QtQuick.Shapes
import QtQuick.Window
import org.kde.kirigami as Kirigami
Window {
    id: host
    width: 360
    height: 440
    visible: true
    FusionMetrics { id: m }
    Motion { id: motion }
    FusionText {
        id: liveTitle
        metrics: m
        tabular: true
        text: "Build [12/24]"
    }
    Item {
        id: darkCardScope
        y: 30
        width: 320
        height: 380
        Kirigami.Theme.inherit: false
        Kirigami.Theme.colorSet: Kirigami.Theme.Window
        Kirigami.Theme.textColor: "#e8ebf4"
        WindowCard {
            id: wcard
            metrics: m
            motion: motion
            appName: "Konsole"
            title: "bash"
            maximized: false
        }
    }
    function hasTabularProp() {
        return JSON.stringify({
            hasTabular: liveTitle.tabular !== undefined,
            tnum: !!(liveTitle.font.features && liveTitle.font.features["tnum"] === 1)
        });
    }
    function firstRowCenter() {
        let row = null;
        function walk(it) {
            if (!it) return;
            if (it.objectName === "windowCard-fullscreen") { row = it; return; }
            const ch = it.children || [];
            for (let i = 0; i < ch.length; ++i) walk(ch[i]);
        }
        walk(wcard);
        if (!row) return "[]";
        const pt = row.mapToItem(host.contentItem, row.width / 2, row.height / 2);
        return JSON.stringify([Math.round(pt.x), Math.round(pt.y)]);
    }
    function windowCardRimInfo() {
        let row = null;
        function walk(it) {
            if (!it) return;
            if (it.objectName === "windowCard-fullscreen") { row = it; return; }
            const ch = it.children || [];
            for (let i = 0; i < ch.length; ++i) walk(ch[i]);
        }
        walk(wcard);
        if (!row || !row.background) return JSON.stringify({ exists: false });
        const p = row.background;
        let rim = null;
        for (let i = 0; i < p.children.length; ++i) {
            const c = p.children[i];
            if ((c.objectName && c.objectName.indexOf("Rim") !== -1) || (c.y === 1 && c.height === 1)
                || (c.children && c.children.length > 0 && c.children[0].preferredRendererType !== undefined)) {
                rim = c;
                break;
            }
        }
        if (!rim) return JSON.stringify({ exists: false });
        return JSON.stringify(inspectRim(rim, p, 0));
    }
""" + RIM_INSPECTOR_JS + """
}
"""

PEN_TILE_HARNESS = """import QtQuick
import QtQuick.Shapes
import QtQuick.Window
import org.kde.kirigami as Kirigami
Window {
    id: host
    width: 440
    height: 240
    visible: true
    FusionMetrics { id: m }
    Item {
        id: defaultSource
        Kirigami.Theme.inherit: false
        Kirigami.Theme.highlightColor: "#2f6fdf"
        Kirigami.Theme.highlightedTextColor: "#ffffff"
        Kirigami.Theme.backgroundColor: "#f4f6fc"
    }
    Item {
        id: paleSource
        Kirigami.Theme.inherit: false
        Kirigami.Theme.highlightColor: "#7ab0ff"
        Kirigami.Theme.highlightedTextColor: "#ffffff"
        Kirigami.Theme.backgroundColor: "#f4f6fc"
    }
    FusionAccent { id: accent; colorSource: defaultSource; dark: false }
    FusionAccent { id: paleAccent; colorSource: paleSource; dark: false }
    Motion { id: motion }
    PenTile {
        id: pTile
        width: 117
        metrics: m
        tint: accent
        ink: "#141827"
        text: "New note"
        subtitle: "Xournal++"
        primary: true
    }
    PenTile {
        id: sTile
        x: 130
        width: 117
        metrics: m
        tint: accent
        ink: "#141827"
        text: "Snip"
        subtitle: "Drag to copy"
        primary: false
    }
    PenTile {
        id: paleTile
        x: 260
        width: 117
        metrics: m
        tint: paleAccent
        ink: "#141827"
        text: "New note"
        subtitle: "Xournal++"
        primary: true
    }
    function centerOf(tile) {
        const pt = tile.mapToItem(host.contentItem, tile.width / 2, tile.height / 2);
        return JSON.stringify([Math.round(pt.x), Math.round(pt.y)]);
    }
    function scaleOf(tile) {
        return tile.background ? tile.background.scale : tile.scale;
    }
    function rimCount(tile) {
        let count = 0;
        function walk(it) {
            if (it && it.objectName === "penTileRim" && it.visible) count += 1;
            const ch = it && it.children ? it.children : [];
            for (let i = 0; i < ch.length; ++i) walk(ch[i]);
        }
        walk(tile);
        return count;
    }
    function _inspectTileRim(tile) {
        const p = tile.background;
        if (!p) return { exists: false };
        let rim = null;
        for (let i = 0; i < p.children.length; ++i) {
            if (p.children[i].objectName === "penTileRim") { rim = p.children[i]; break; }
        }
        return inspectRim(rim, p);
    }
""" + RIM_INSPECTOR_JS + """
    function _stopsContrast(tile) {
        const g = tile.background ? tile.background.gradient : null;
        if (!g || !g.stops || g.stops.length < 2) return { topRatio: 0, bottomRatio: 0 };
        const top = g.stops[0].color;
        const bot = g.stops[g.stops.length - 1].color;
        return {
            topColor: top.toString(),
            bottomColor: bot.toString(),
            fg: tile.fg.toString(),
            topRatio: accent.contrast(top, tile.fg),
            bottomRatio: accent.contrast(bot, tile.fg)
        };
    }
    function info() {
        return JSON.stringify({
            pRim: rimCount(pTile),
            sRim: rimCount(sTile),
            pRimGeo: _inspectTileRim(pTile),
            sRimGeo: _inspectTileRim(sTile),
            pContrast: _stopsContrast(pTile),
            paleContrast: _stopsContrast(paleTile),
            pScale: scaleOf(pTile),
            sScale: scaleOf(sTile),
            pCenter: JSON.parse(centerOf(pTile))
        });
    }
}
"""


def run_reduced_luxury(stage, clockpill_ui=None):
    from PySide6.QtQml import QQmlComponent, QQmlEngine
    from PySide6.QtQuick import QQuickWindow  # noqa: F401
    app = QGuiApplication.instance() or QGuiApplication(sys.argv[:1])
    _keep = app
    i18n = I18n()

    livechips_ui = Path(stage) / ".local/share/plasma/plasmoids/org.plasmafusion.livechips/contents/ui"
    clockpill_ui = Path(clockpill_ui) if clockpill_ui else Path(stage) / ".local/share/plasma/plasmoids/org.plasmafusion.clockpill/contents/ui"

    # Island expand/collapse synchronous snap at AnimationDurationFactor=0
    isl_qml = """import QtQuick
import QtQuick.Window
Window {
    id: h
    width: 500
    height: 300
    visible: true
    FusionMetrics { id: m }
    Island {
        id: island
        metrics: m
        dark: true
        barHidden: true
        screenGeometry: Qt.rect(0, 0, 1440, 900)
        content: ({ mode: "compact", items: ["privacy"], dots: ["camera"] })
        rows: [{ app: "Firefox", kinds: ["camera"], action: "mute", microphones: [0], session: "", login: "" }]
        recording: null
        keepAwakeLeft: null
        media: null
    }
    function expandAndCheck() {
        island.open("privacy");
    }
    function bodySize() {
        const body = island.mainItem.children[0];
        return JSON.stringify({ w: body.width, tw: island.targetWidth, h: body.height, th: island.targetHeight });
    }
    function collapseAndCheck() {
        island.close();
    }
}
"""
    with tempfile.NamedTemporaryFile(dir=livechips_ui, suffix="_red_isl.qml", mode="w", delete=False) as tf:
        tf.write(isl_qml)
        p_isl = Path(tf.name)
    with tempfile.NamedTemporaryFile(dir=clockpill_ui, suffix="_red_dots.qml", mode="w", delete=False) as tf:
        tf.write(WORKSPACE_DOTS_HARNESS)
        p_dots = Path(tf.name)
    try:
        eng1 = QQmlEngine()
        eng1.rootContext().setContextObject(i18n)
        c1 = QQmlComponent(eng1, QUrl.fromLocalFile(str(p_isl)))
        h1 = c1.create()
        if h1 is None:
            print("FAIL reduced island failed to load:", [e.toString() for e in c1.errors()])
            return 1
        wait(40)
        QMetaObject.invokeMethod(h1, "expandAndCheck", Qt.DirectConnection)
        wait(15)
        ex = json.loads(QMetaObject.invokeMethod(h1, "bodySize", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        if abs(ex["w"] - ex["tw"]) > 0.5 or abs(ex["h"] - ex["th"]) > 0.5 or ex["tw"] < 300:
            print("FAIL reduced island expand did not snap synchronously:", ex)
            return 1
        QMetaObject.invokeMethod(h1, "collapseAndCheck", Qt.DirectConnection)
        wait(15)
        co = json.loads(QMetaObject.invokeMethod(h1, "bodySize", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        if abs(co["w"] - co["tw"]) > 0.5 or abs(co["h"] - co["th"]) > 0.5:
            print("FAIL reduced island collapse did not snap synchronously:", co)
            return 1

        eng2 = QQmlEngine()
        eng2.rootContext().setContextObject(i18n)
        c2 = QQmlComponent(eng2, QUrl.fromLocalFile(str(p_dots)))
        h2 = c2.create()
        if h2 is None:
            print("FAIL reduced WorkspaceDots failed to load:", [e.toString() for e in c2.errors()])
            return 1
        h2.setProperty("activeIdx", 1)
        ws = json.loads(QMetaObject.invokeMethod(h2, "dotWidths", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        if ws != [6, 18, 6]:
            print("FAIL reduced WorkspaceDots did not snap synchronously:", ws)
            return 1
    finally:
        p_isl.unlink(missing_ok=True)
        p_dots.unlink(missing_ok=True)
    return 0


def shell_luxury_checks(stage, root, i18n):
    pkg_base = REPO_ROOT / "packages" / "plasmoids"
    island_src = (pkg_base / "org.plasmafusion.livechips/contents/ui/Island.qml").read_text(encoding="utf-8")
    island_opened_src = (pkg_base / "org.plasmafusion.livechips/contents/ui/IslandOpened.qml").read_text(encoding="utf-8")
    dots_src = (pkg_base / "org.plasmafusion.clockpill/contents/ui/WorkspaceDots.qml").read_text(encoding="utf-8")
    clock_main_src = (pkg_base / "org.plasmafusion.clockpill/contents/ui/main.qml").read_text(encoding="utf-8")
    layout_menu_src = (pkg_base / "org.plasmafusion.clockpill/contents/ui/LayoutMenu.qml").read_text(encoding="utf-8")
    appname_src = (pkg_base / "org.plasmafusion.appname/contents/ui/main.qml").read_text(encoding="utf-8")
    wcard_src = (pkg_base / "org.plasmafusion.appname/contents/ui/WindowCard.qml").read_text(encoding="utf-8")
    meters_main_src = (pkg_base / "org.plasmafusion.meters/contents/ui/main.qml").read_text(encoding="utf-8")
    meters_popup_src = (pkg_base / "org.plasmafusion.meters/contents/ui/MetersPopup.qml").read_text(encoding="utf-8")
    pen_src = (pkg_base / "org.plasmafusion.pen/contents/ui/PenTile.qml").read_text(encoding="utf-8")

    check("emphasizedCurve" in island_src and "exitCurve" in island_src and "bezierEasing" in island_src,
          "Island.qml binds bezierEasing + emphasizedCurve/exitCurve")
    check("islandRim" in island_src or "topRim" in island_src, "Island.qml renders luxury top specular rim")
    check("Qt.colorEqual(button.ink, \"#1b2031\")" in island_opened_src and "button.ink ===" not in island_opened_src,
          "IslandOpened.qml checks ink via Qt.colorEqual instead of QColor === string")
    for label, src in (
        ("Island.qml", island_src),
        ("IslandOpened.qml", island_opened_src),
        ("clockpill/main.qml", clock_main_src),
        ("LayoutMenu.qml", layout_menu_src),
        ("meters/main.qml", meters_main_src),
        ("MetersPopup.qml", meters_popup_src),
        ("appname/main.qml", appname_src),
        ("WindowCard.qml", wcard_src),
        ("PenTile.qml", pen_src),
    ):
        check("FusionSpecularRim" in src, f"{label} uses curved FusionSpecularRim crescent")
    check("standardCurve" in dots_src and "bezierEasing" in dots_src and "Easing.OutCubic" not in dots_src,
          "WorkspaceDots.qml binds bezierEasing + standardCurve with zero Easing.OutCubic")
    check("tactileCurve" in appname_src, "appname/main.qml binds tactileCurve")
    check("tactileCurve" in pen_src and "0.95" in pen_src, "PenTile.qml binds tactileCurve and 0.95 press scale")

    # 1. Runtime livechips tabular numerals & Island/IslandOpened specular rim checks
    eng = QQmlEngine()
    eng.rootContext().setContextObject(i18n)
    p_live = Path(root) / "contents/ui/tnum_livechips_harness.qml"
    p_live.write_text(TNUM_LIVECHIPS_HARNESS, encoding="utf-8")
    comp = QQmlComponent(eng, QUrl.fromLocalFile(str(p_live)))
    h = comp.create()
    check(h is not None, "livechips tnum harness loaded cleanly: %s" % [e.toString() for e in comp.errors()])
    if h is not None:
        wait(100)
        res = json.loads(QMetaObject.invokeMethod(h, "checkAllTnum", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        check(res["recIsland"] and all(x["tnum"] for x in res["recIsland"]),
              "livechips Island recording timer sets tnum=1 (%s)" % res["recIsland"])
        check(len(res["musIsland"]) >= 2 and all(x["tnum"] for x in res["musIsland"]),
              "livechips IslandOpened music position/remaining set tnum=1 (%s)" % res["musIsland"])
        check(len(res["chipHits"]) >= 2 and all(x["tnum"] for x in res["chipHits"]),
              "livechips ChipRow keep-awake & recording timers set tnum=1 (%s)" % res["chipHits"])
        check(len(res["panelHits"]) >= 1 and all(x["tnum"] for x in res["panelHits"]),
              "livechips InUsePanel SSH IP/time subtitle sets tnum=1 (%s)" % res["panelHits"])

        QMetaObject.invokeMethod(h, "setIslandMode", Qt.DirectConnection, Q_ARG("QVariant", "bubble"), Q_ARG("QVariant", ""))
        wait(400)
        r_bub = json.loads(QMetaObject.invokeMethod(h, "islandRimState", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        check(r_bub["frameBodyOk"] and r_bub["frameBubbleOk"],
              "Island preserves frame.children[0]=body and frame.children[1]=bubble (%s)" % r_bub)
        check(r_bub["bodyRim"]["isShape"] and r_bub["bodyRim"]["curveRenderer"] and r_bub["bodyRim"]["hasArc"] and r_bub["bodyRim"]["inside"],
              "Island compact body rim renders curved Shape crescent inside rounded border (%s)" % r_bub["bodyRim"])
        check(r_bub["bubbleRim"]["isShape"] and r_bub["bubbleRim"]["curveRenderer"] and r_bub["bubbleRim"]["hasArc"] and r_bub["bubbleRim"]["inside"],
              "Island circular bubble rim renders curved Shape crescent inside circle (%s)" % r_bub["bubbleRim"])

        QMetaObject.invokeMethod(h, "setIslandMode", Qt.DirectConnection, Q_ARG("QVariant", "opened"), Q_ARG("QVariant", "recording"))
        wait(400)
        r_rec = json.loads(QMetaObject.invokeMethod(h, "islandRimState", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        check(r_rec["bodyRim"]["isShape"] and r_rec["bodyRim"]["inside"],
              "Island opened body rim stays inside 28 px rounded border (%s)" % r_rec["bodyRim"])
        check(r_rec["stopBtnRim"]["exists"] and r_rec["stopBtnRim"]["inside"]
              and abs(r_rec["stopBtnRim"]["alpha"] - 0.38) < 0.02,
              "IslandOpened recording Stop button uses Qt.colorEqual 0.38 rim alpha inside pill (%s)" % r_rec["stopBtnRim"])

        QMetaObject.invokeMethod(h, "setIslandMode", Qt.DirectConnection, Q_ARG("QVariant", "opened"), Q_ARG("QVariant", "privacy"))
        wait(400)
        r_priv = json.loads(QMetaObject.invokeMethod(h, "islandRimState", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        check(r_priv["muteBtnRim"]["exists"] and r_priv["muteBtnRim"]["inside"]
              and abs(r_priv["muteBtnRim"]["alpha"] - 0.18) < 0.02,
              "IslandOpened privacy Mute button uses 0.18 rim alpha inside pill (%s)" % r_priv["muteBtnRim"])

        QMetaObject.invokeMethod(h, "setIslandMode", Qt.DirectConnection, Q_ARG("QVariant", "dots"), Q_ARG("QVariant", ""))
        wait(400)
        r_dots = json.loads(QMetaObject.invokeMethod(h, "islandRimState", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
        check(r_dots["bodyRim"]["isShape"] and r_dots["bodyRim"]["inside"],
              "Island dots mode body rim stays inside 14 px pill (%s)" % r_dots["bodyRim"])

        h.close()
        h.deleteLater()
        wait(20)
    p_live.unlink(missing_ok=True)

    # 2-6. Companion plasmoids (clockpill, meters, appname, pen) & reduced motion checks.
    # Stage any companions missing from `stage` (e.g. CI staging only `livechips` into $RUNNER_TEMP).
    companion_parts = {
        "org.plasmafusion.clockpill": "topbar",
        "org.plasmafusion.appname": "topbar",
        "org.plasmafusion.meters": "meters",
        "org.plasmafusion.pen": "pen",
    }
    stage_plasmoids = Path(stage) / ".local/share/plasma/plasmoids"
    missing_parts = []
    for pid, part in companion_parts.items():
        if not (stage_plasmoids / pid / "contents/ui").is_dir() and part not in missing_parts:
            missing_parts.append(part)

    with tempfile.TemporaryDirectory(prefix="pf-chips-companions-") as comp_tmp:
        if missing_parts:
            subprocess.run(
                ["bash", str(REPO_ROOT / "tools/build.sh"), *missing_parts],
                env=dict(os.environ, STAGE=comp_tmp, PF_LINTS="off"),
                check=True,
                stdout=subprocess.DEVNULL,
            )
        comp_plasmoids = Path(comp_tmp) / ".local/share/plasma/plasmoids"

        def ui_dir(pid):
            staged_ui = stage_plasmoids / pid / "contents/ui"
            return staged_ui if staged_ui.is_dir() else (comp_plasmoids / pid / "contents/ui")

        # 2. Runtime clockpill WorldClocks + LayoutMenu rim + CalendarView tabular numerals + WorkspaceDots
        clock_ui = ui_dir("org.plasmafusion.clockpill")
        with tempfile.NamedTemporaryFile(dir=clock_ui, suffix="_tnum.qml", mode="w", delete=False) as tf:
            tf.write(CLOCK_TNUM_HARNESS)
            p_clk = Path(tf.name)
        try:
            eng_c = QQmlEngine()
            eng_c.rootContext().setContextObject(i18n)
            c_clk = QQmlComponent(eng_c, QUrl.fromLocalFile(str(p_clk)))
            h_clk = c_clk.create()
            check(h_clk is not None, "clockpill WorldClocks harness loaded cleanly: %s" % [e.toString() for e in c_clk.errors()])
            if h_clk is not None:
                wait(50)
                ct = json.loads(QMetaObject.invokeMethod(h_clk, "clockTnums", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
                check(len(ct) >= 2 and all(x["tnum"] for x in ct),
                      "clockpill WorldClocks time & date labels set tnum=1 (%s)" % ct)
                mr = json.loads(QMetaObject.invokeMethod(h_clk, "menuRimInfo", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
                check(mr["exists"] and mr["visible"] and mr["inside"],
                      "clockpill LayoutMenu confirmed row rim stays inside 8 px rounded row (%s)" % mr)
                h_clk.close()
                h_clk.deleteLater()
                wait(20)
        finally:
            p_clk.unlink(missing_ok=True)

        # 3. Runtime meters live Notes tabular numerals + monitorButton rim containment
        meters_ui = ui_dir("org.plasmafusion.meters")
        with tempfile.NamedTemporaryFile(dir=meters_ui, suffix="_tnum.qml", mode="w", delete=False) as tf:
            tf.write(METERS_TNUM_HARNESS)
            p_met = Path(tf.name)
        try:
            eng_m = QQmlEngine()
            eng_m.rootContext().setContextObject(i18n)
            c_met = QQmlComponent(eng_m, QUrl.fromLocalFile(str(p_met)))
            h_met = c_met.create()
            check(h_met is not None, "meters popup harness loaded cleanly: %s" % [e.toString() for e in c_met.errors()])
            if h_met is not None:
                wait(50)
                mt = json.loads(QMetaObject.invokeMethod(h_met, "noteTnums", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
                check(len(mt) >= 2 and all(x["tnum"] for x in mt),
                      "meters MetersPopup cores & %% in use Notes set tnum=1 (%s)" % mt)
                mr_m = json.loads(QMetaObject.invokeMethod(h_met, "monitorRimInfo", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
                check(mr_m["exists"] and mr_m["visible"] and mr_m["inside"],
                      "meters MetersPopup monitorButton rim stays inside 16 px pill (%s)" % mr_m)
                h_met.close()
                h_met.deleteLater()
                wait(20)
        finally:
            p_met.unlink(missing_ok=True)

        # 4. Runtime appname FusionText tabular support + WindowCard hover rim containment + live main.qml usage
        appname_ui = ui_dir("org.plasmafusion.appname")
        with tempfile.NamedTemporaryFile(dir=appname_ui, suffix="_tnum.qml", mode="w", delete=False) as tf:
            tf.write(APPNAME_PEN_HARNESS)
            p_app = Path(tf.name)
        try:
            eng_a = QQmlEngine()
            eng_a.rootContext().setContextObject(i18n)
            c_app = QQmlComponent(eng_a, QUrl.fromLocalFile(str(p_app)))
            h_app = c_app.create()
            check(h_app is not None, "appname FusionText harness loaded cleanly: %s" % [e.toString() for e in c_app.errors()])
            if h_app is not None:
                h_app.requestActivate()
                QTest.qWaitForWindowExposed(h_app)
                wait(30)
                at = json.loads(QMetaObject.invokeMethod(h_app, "hasTabularProp", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
                check(at["hasTabular"] and at["tnum"], "appname FusionText supports tabular:true (tnum=1): %s" % at)
                rc = json.loads(QMetaObject.invokeMethod(h_app, "firstRowCenter", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
                if rc:
                    QTest.mouseMove(h_app, QPoint(rc[0], rc[1]))
                    wait(60)
                wr = json.loads(QMetaObject.invokeMethod(h_app, "windowCardRimInfo", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
                check(wr["exists"] and wr["visible"] and wr["inside"],
                      "appname WindowCard row hover rim stays inside 14 px rounded row (%s)" % wr)
                h_app.close()
                h_app.deleteLater()
                wait(20)
        finally:
            p_app.unlink(missing_ok=True)
        check("tabular: true" in appname_src or '"tnum": 1' in appname_src,
              "appname main.qml sets tabular numerals on live window titles")

        # 5. Runtime PenTile luxury top rim containment, 0.95 press scale, and >= 4.55:1 contrast stops
        pen_ui = ui_dir("org.plasmafusion.pen")
        with tempfile.NamedTemporaryFile(dir=pen_ui, suffix="_pen_tile.qml", mode="w", delete=False) as tf:
            tf.write(PEN_TILE_HARNESS)
            p_pen = Path(tf.name)
        try:
            eng_p = QQmlEngine()
            eng_p.rootContext().setContextObject(i18n)
            c_pen = QQmlComponent(eng_p, QUrl.fromLocalFile(str(p_pen)))
            h_pen = c_pen.create()
            check(h_pen is not None, "PenTile harness loaded cleanly: %s" % [e.toString() for e in c_pen.errors()])
            if h_pen is not None:
                h_pen.requestActivate()
                QTest.qWaitForWindowExposed(h_pen)
                QTest.qWait(40)
                pi = json.loads(QMetaObject.invokeMethod(h_pen, "info", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
                check(pi["pRim"] >= 1 and pi["sRim"] >= 1, "PenTile renders top specular rim on primary & secondary (%s)" % pi)
                check(pi["pRimGeo"]["inside"] and pi["sRimGeo"]["inside"],
                      "PenTile primary & Light bordered secondary rims stay inside 16 px corners (%s, %s)" % (pi["pRimGeo"], pi["sRimGeo"]))
                check(pi["pContrast"]["topRatio"] >= 4.55 and pi["pContrast"]["bottomRatio"] >= 4.55,
                      "PenTile primary sapphire gradient stops >= 4.55:1 vs white (%s)" % pi["pContrast"])
                check(pi["paleContrast"]["topRatio"] >= 4.55 and pi["paleContrast"]["bottomRatio"] >= 4.55,
                      "PenTile primary clamps pale custom highlight >= 4.55:1 vs white (%s)" % pi["paleContrast"])
                cx, cy = pi["pCenter"]
                QTest.mousePress(h_pen, Qt.LeftButton, Qt.NoModifier, QPoint(cx, cy))
                QTest.qWait(220)
                pi_down = json.loads(QMetaObject.invokeMethod(h_pen, "info", Qt.DirectConnection, Q_RETURN_ARG("QVariant")))
                check(abs(pi_down["pScale"] - 0.95) < 0.01, "PenTile compresses to 0.95 on press (%s)" % pi_down)
                QTest.mouseRelease(h_pen, Qt.LeftButton, Qt.NoModifier, QPoint(cx, cy))
                QTest.qWait(220)
                h_pen.close()
                h_pen.deleteLater()
                wait(20)
        finally:
            p_pen.unlink(missing_ok=True)

        # 6. Subprocess reduced motion check (AnimationDurationFactor=0) for Island & WorkspaceDots
        with tempfile.TemporaryDirectory(prefix="pf-chips-red-") as cfg:
            (Path(cfg) / "kdeglobals").write_text("[KDE]\nAnimationDurationFactor=0\n", encoding="utf-8")
            env = dict(os.environ, XDG_CONFIG_HOME=cfg, QT_QUICK_CONTROLS_STYLE="org.kde.desktop")
            proc = subprocess.run(
                [sys.executable, __file__, "--reduced-luxury", stage, str(clock_ui)],
                env=env,
                check=False,
            )
            check(proc.returncode == 0, "Island and WorkspaceDots snap synchronously at AnimationDurationFactor=0")


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "--reduced-luxury":
        clock_arg = os.path.abspath(sys.argv[3]) if len(sys.argv) >= 4 else None
        sys.exit(run_reduced_luxury(os.path.abspath(sys.argv[2]), clock_arg))
    sys.exit(main())
