#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Quick settings' notification service (contents/ui/services/Notifications.qml) on Plasma's own
notification server, on a private D-Bus bus.

QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 tests/notifications_service_test.py
Requires PySide6, python3-dbus and Plasma's org.kde.notificationmanager QML module.

Plasma's notification model registers the notification server (org.freedesktop.Notifications)
when it is created, so notifications sent on the bus land in the service's history like in the
session: Do Not Disturb's "Until" text and the applications that hold it are checked here. The stock
Notifications applet's Globals (plasma-workspace, its plugin loaded as plasmashell loads it) runs
beside the service as in the session, where it stays loaded and hidden: it inhibits the server for
the end the service writes and ends a timed Do Not Disturb on its wall-clock minute. Waits for two
whole minutes of the clock, so the run takes one to two minutes.
"""

import ctypes
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

# The notification settings (Do Not Disturb's end) go to a throw-away HOME.
for key in ("XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME"):
    os.environ.pop(key, None)
os.environ["HOME"] = tempfile.mkdtemp(prefix="pf-notifications-")

import dbus  # noqa: E402
from PySide6.QtCore import QDateTime, QLibraryInfo, QLocale, QObject, QUrl, Slot, qInstallMessageHandler  # noqa: E402
from PySide6.QtGui import QGuiApplication  # noqa: E402
from PySide6.QtQml import QQmlComponent, QQmlEngine  # noqa: E402
from PySide6.QtTest import QSignalSpy, QTest  # noqa: E402

here = Path(__file__).resolve().parent
bus = dbus.SessionBus()
if bus.name_has_owner("org.freedesktop.Notifications") or bus.name_has_owner("org.kde.plasmashell"):
    raise SystemExit("Run on a fresh private bus; refusing a live desktop bus")


class Context(QObject):
    """The i18n functions Plasma provides (KLocalizedContext), without translations."""

    @staticmethod
    def fill(text, args):
        for number, arg in enumerate(args, 1):
            text = text.replace("%" + str(number), str(arg))
        return text

    @Slot(str, result=str)
    @Slot(str, str, result=str)
    @Slot(str, str, str, result=str)
    def i18n(self, text, a1=None, a2=None):
        return self.fill(text, [a for a in (a1, a2) if a is not None])

    @Slot(str, str, result=str)
    @Slot(str, str, str, result=str)
    @Slot(str, str, str, str, result=str)
    def i18nc(self, context, text, a1=None, a2=None):
        return self.fill(text, [a for a in (a1, a2) if a is not None])


# The stock applet's plugin holds its QML module (plasma.applet.org.kde.plasma.notifications) and
# registers it when loaded.
STOCK = Path(QLibraryInfo.path(QLibraryInfo.LibraryPath.PluginsPath), "plasma/applets/org.kde.plasma.notifications.so")
ctypes.CDLL(str(STOCK), mode=ctypes.RTLD_GLOBAL)
# The QML engine's warnings (binding loops) are kept to be checked at the end.
loops = []


def messages(mode, context, text):
    if "Binding loop" in text:
        loops.append(text)
    print(text, file=sys.stderr)


qInstallMessageHandler(messages)
app = QGuiApplication(sys.argv[:1])
# A German region: the "Until" text is in its words ("Di. 06:00", not "Tue 06:00").
QLocale.setDefault(QLocale(QLocale.Language.German, QLocale.Country.Germany))
engine = QQmlEngine()
context = Context()
engine.rootContext().setContextObject(context)
checks = 0

HARNESS = """
import QtQuick
import org.kde.notificationmanager as NotificationManager
import org.kde.plasma.workspace.dbus as DBus
import plasma.applet.org.kde.plasma.notifications as Stock
import "file://%s" as Services
Item {
    id: harness
    Services.Notifications { id: service; objectName: "service" }
    Services.Notifications { id: otherBar }
    readonly property bool sharedSession: !!service.quietSession && service.quietSession === otherBar.quietSession
    function cancelQuiet() { Stock.Globals.revokeInhibitions(); }
    // Reading it makes the stock applet's singleton, as its applet does in the session.
    property bool loadPolicy: false
    readonly property bool stockInhibited: loadPolicy && Stock.Globals.inhibited
    function inhibit(on: bool) {
        NotificationManager.Server.inhibited = on;
    }
    function untilAt(ms: double) {
        service.dndUntil(new Date(ms));
    }
    function untilMs(): double {
        const until = service.inhibitedUntil;
        return until && !isNaN(until.getTime()) ? until.getTime() : -1;
    }
    // The requests Plasma lists for an application, and the most Quiet Session requests listed at once.
    NotificationManager.Settings { id: policy }
    function holds(app: string): int {
        return policy.notificationInhibitionApplications.filter(name => name === app).length;
    }
    property int mostHolds: 0
    // Another Quiet Session request on the same connection, as a late one the session kept.
    property double extraCookie: 0
    function requestExtra(reason: string) {
        DBus.SessionBus.asyncCall({
            service: "org.freedesktop.Notifications", path: "/org/freedesktop/Notifications",
            iface: "org.freedesktop.Notifications", member: "Inhibit", signature: "(ssa{sv})",
            arguments: [new DBus.string("Plasma Fusion"), new DBus.string(reason), new DBus.dict({})]
        }, result => harness.extraCookie = Number(result.value?.value ?? result.value), error => console.warn(error.message));
    }
    function returnRequest(id: double) {
        DBus.SessionBus.asyncCall({
            service: "org.freedesktop.Notifications", path: "/org/freedesktop/Notifications",
            iface: "org.freedesktop.Notifications", member: "UnInhibit", signature: "(u)",
            arguments: [new DBus.uint32(id)]
        }, () => {}, error => console.warn(error.message));
    }
    // Lowers the aggregate flag once Plasma lists a Quiet Session request, before the reply reaches
    // the session: another rule (or global Off) ending exactly then.
    property bool lowerOnGrant: false
    // Presses every action as soon as a pending request is interrupted, and again on the next turn
    // of the event loop. Then the same action once the interrupted one has finished.
    property QtObject subject: null
    property bool pressOnInterrupt: false
    property int pressed: 0
    property string pressAfter: ""
    property int pressedAfter: 0
    property string settledMessage: ""
    // Ends the session's service as soon as a release has been sent, before its reply.
    property bool stopOnRelease: false
    property double releasedId: 0
    function press(action: string) {
        if (action === "start") {
            subject.start(30);
        } else if (action === "resume") {
            subject.resume();
        } else {
            subject.end();
        }
    }
    function pressAll() {
        for (const action of ["start", "resume", "end"]) {
            press(action);
        }
        pressed++;
    }
    Connections {
        target: harness.subject
        ignoreUnknownSignals: true
        function onInterruptedChanged() {
            if (harness.pressOnInterrupt && harness.subject.interrupted) {
                harness.pressOnInterrupt = false;
                harness.pressAll();
                Qt.callLater(harness.pressAll);
            }
        }
        function onReleasing(id: double) {
            if (harness.stopOnRelease) {
                harness.stopOnRelease = false;
                harness.releasedId = id;
                harness.subject.available = false;
            }
        }
        function onBusyChanged() {
            if (harness.pressAfter !== "" && !harness.subject.busy) {
                const action = harness.pressAfter;
                harness.pressAfter = "";
                Qt.callLater(() => {
                    harness.settledMessage = harness.subject.message;
                    harness.press(action);
                    harness.pressedAfter++;
                });
            }
        }
    }
    Connections {
        target: policy
        function onNotificationInhibitionApplicationsChanged() {
            harness.mostHolds = Math.max(harness.mostHolds, harness.holds("Plasma Fusion"));
            if (harness.lowerOnGrant && harness.holds("Plasma Fusion") > 0) {
                harness.lowerOnGrant = false;
                NotificationManager.Server.inhibited = false;
            }
        }
    }
}
""" % (here.parent / "contents/ui/services")


def wait_for(predicate, message, seconds=5):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        QTest.qWait(20)
        if predicate():
            return
    raise AssertionError(message)


def check(condition, message):
    global checks
    assert condition, message
    checks += 1
    print("PASS", message)


def prop(obj, name):
    value = obj.property(name)
    return value.toVariant() if hasattr(value, "toVariant") else value


def client(*args):
    """The notification client in its own process: this one runs the server and must keep turning
    its event loop while a call waits for the answer."""
    return subprocess.Popen([sys.executable, "-B", str(here / "notify_client.py"), *args],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)


def call(obj, name, *args):
    from PySide6.QtCore import QMetaObject, Q_ARG
    QMetaObject.invokeMethod(obj, name, *[Q_ARG(type(a), a) for a in args])


def call_ms():
    """The end the notification settings keep, in ms (-1: none)."""
    from PySide6.QtCore import QMetaObject, Q_RETURN_ARG
    return QMetaObject.invokeMethod(root, "untilMs", Q_RETURN_ARG(float))


isolated = QQmlComponent(engine)
isolated.setData(b"""
import QtQuick
import "../contents/ui/global"
QtObject {
    function tryStart() { QuietSession.start(30); }
    readonly property bool refused: !QuietSession.active && !QuietSession.busy && QuietSession.message !== ""
}
""", QUrl.fromLocalFile(str(here / "missing.qml")))
missing = isolated.create()
assert missing is not None, isolated.errors()
call(missing, "tryStart")
wait_for(lambda: missing.property("refused"), "missing server produced no guidance")
check(not bus.name_has_owner("org.freedesktop.Notifications"), "Missing service cannot start a session")

component = QQmlComponent(engine)
component.setData(HARNESS.encode(), QUrl.fromLocalFile(str(here / "harness.qml")))
root = component.create()
if root is None:
    raise SystemExit("Notification service did not load: " + "; ".join(e.toString() for e in component.errors()))
service = root.findChild(QObject, "service")
wait_for(lambda: service.property("serverValid"), "Plasma's notification server did not register on the bus")
check(bus.name_has_owner("org.freedesktop.Notifications"), "the service's model runs the notification server")

check(root.property("sharedSession"), "Two bars share one Quiet Session")
quiet = service.property("quietSession")
if hasattr(quiet, "toQObject"):
    quiet = quiet.toQObject()


def session(action, *args, of=None):
    of = of or quiet
    call(of, action, *args)
    wait_for(lambda: not of.property("busy"), action + " never finished")


def cancel_pending_start():
    changes = QSignalSpy(quiet.activeChanged)
    assert changes.isValid() and not quiet.property("active")
    call(quiet, "start", 30)
    pending = quiet.property("busy") and quiet.property("acquiring") == "start"
    call(root, "cancelQuiet")
    # A late grant can still be on its way back to the server when Off returns.
    wait_for(lambda: not quiet.property("busy"), "Cancelled Start never finished")
    QTest.qWait(200)
    check(pending and changes.count() == 0, "Off interrupts a pending Start without activating it")
    check(not quiet.property("kept") and holds() == 0 and call_ms() == -1,
          "Off leaves no session request or schedule")


def holds(app="Plasma Fusion"):
    from PySide6.QtCore import QMetaObject, Q_RETURN_ARG, Q_ARG
    return QMetaObject.invokeMethod(root, "holds", Q_RETURN_ARG(int), Q_ARG(str, app))


# A registered notification server can accept a request without an applet enforcing it.
session("start", 30)
check(not quiet.property("active") and quiet.property("message") and not service.property("inhibitedByApp"),
      "Unconfirmed start releases the cookie and keeps the explanation")
quiet.setProperty("paused", True)
quiet.setProperty("remainingMs", 1200000.0)
session("resume")
check(quiet.property("paused") and quiet.property("remainingMs") == 1200000 and quiet.property("message")
      and not service.property("inhibitedByApp"), "An unconfirmed Resume preserves the break and the explanation")
session("end")


# A Start or Resume interrupted by a Do Not Disturb change: the fixture lowers the aggregate flag
# once Plasma lists the request, before its reply. Global Off cannot be told apart from another rule
# ending there, so the session stops either way, returns the late request and keeps a paused break.
def interrupted(action):
    call(root, "inhibit", True)
    root.setProperty("lowerOnGrant", True)
    call(quiet, action, *([30] if action == "start" else []))
    wait_for(lambda: not quiet.property("busy"), action + " never finished")
    wait_for(lambda: holds() == 0, "the late request was not returned")
    QTest.qWait(300)
    return not root.property("lowerOnGrant")


lowered = interrupted("start")
check(lowered and not quiet.property("active") and not quiet.property("paused")
      and "did not start" in quiet.property("message") and not service.property("inhibitedByApp"),
      "A Start interrupted by a Do Not Disturb change explains it and returns the late request")
for untimed, left in ((False, 1234567.0), (True, 0.0)):
    quiet.setProperty("paused", True)
    quiet.setProperty("untimed", untimed)
    quiet.setProperty("remainingMs", left)
    lowered = interrupted("resume")
    check(lowered and quiet.property("paused") and not quiet.property("active") and quiet.property("untimed") == untimed
          and quiet.property("remainingMs") == left and "still paused" in quiet.property("message")
          and not service.property("inhibitedByApp"),
          "An interrupted %s Resume keeps the exact break, explains it and never asks again"
          % ("untimed" if untimed else "timed"))
    session("end")

# A request that cannot be returned. The fault is in a staged copy of the package, which sends
# UnInhibit to a name nobody owns while failRelease is set, for every request or only failCookie.
# The copy also signals each release once it is sent, and its service can be ended by assigning
# available. The shipped files have no such switches.
staged_dir = Path(os.environ["HOME"]) / "staged"
shutil.copytree(here.parent / "contents", staged_dir / "contents")
staged_qml = staged_dir / "contents/ui/global/QuietSession.qml"
text = staged_qml.read_text()
target = 'service: address, path: "/org/freedesktop/Notifications", iface: service,\n            member: "UnInhibit"'
assert text.count(target) == 1 and text.count("    property int generation: 0\n") == 1, "the staged fault no longer applies"
text = text.replace(target, target.replace(
    "service: address", 'service: failRelease && (failCookie === 0 || id === failCookie) ? ":99999.99999" : address'))
for old, new in (("    property int generation: 0\n", "    property int generation: 0\n    property bool failRelease: false\n"
                   "    property double failCookie: 0\n    signal releasing(id: double)\n"),
                 ("    readonly property bool available: NotificationManager.Server.valid\n",
                  "    property bool available: NotificationManager.Server.valid\n"),
                 ("        }, done, failed);\n    }\n", "        }, done, failed);\n        releasing(id);\n    }\n")):
    assert text.count(old) == 1, "the staged fault no longer applies"
    text = text.replace(old, new)
staged_qml.write_text(text)
fixture = QQmlComponent(engine)
fixture.setData(('import QtQuick\nimport "file://%s" as Staged\n'
                 'QtObject { readonly property QtObject session: Staged.QuietSession }\n'
                 % (staged_dir / "contents/ui/global")).encode(), QUrl.fromLocalFile(str(here / "staged.qml")))
staged_holder = fixture.create()
assert staged_holder is not None, fixture.errors()
staged = staged_holder.property("session")
if hasattr(staged, "toQObject"):
    staged = staged.toQObject()
server_name = bus.get_name_owner("org.freedesktop.Notifications")
other_app = client("inhibit", "org.kde.kdenlive", "Rendering")
wait_for(lambda: holds("org.kde.kdenlive") == 1, "the other app did not inhibit")
root.setProperty("mostHolds", 0)
root.setProperty("subject", staged)


def kept(left, what):
    QTest.qWait(300)
    check(staged.property("paused") and not staged.property("active") and not staged.property("busy")
          and staged.property("remainingMs") == left and staged.property("deadline") == 0
          and staged.property("leftoverCookie") > 0 and staged.property("leftoverOwner") == server_name
          and "earlier quiet mode request" in staged.property("message")
          and holds() == 1 and holds("org.kde.kdenlive") == 1 and root.property("mostHolds") == 1, what)


# No applet enforces requests yet, so every Resume here is unconfirmed.
staged.setProperty("paused", True)
staged.setProperty("remainingMs", 1200000.0)
staged.setProperty("failRelease", True)
session("resume", of=staged)
kept(1200000, "An unconfirmed Resume whose request cannot be returned stays paused with the exact break")
leftover = staged.property("leftoverCookie")
for action in ("resume", "end", "resume"):
    session(action, of=staged)
    kept(1200000, "Failed %s retries keep the break and the one kept request" % action)
check(staged.property("leftoverCookie") == leftover, "Retries return the same kept request")
staged.setProperty("failRelease", False)
session("end", of=staged)
QTest.qWait(300)
check(not staged.property("paused") and not staged.property("active") and staged.property("remainingMs") == 0
      and staged.property("leftoverCookie") == 0 and staged.property("message") == "" and holds() == 0
      and holds("org.kde.kdenlive") == 1, "End returns the kept request and discards the break, not another app's request")
staged.setProperty("paused", True)
staged.setProperty("remainingMs", 900000.0)
staged.setProperty("failRelease", True)
session("resume", of=staged)
kept(900000, "A second failure keeps the new break")
staged.setProperty("failRelease", False)
session("resume", of=staged)
QTest.qWait(300)
check(staged.property("paused") and not staged.property("active") and staged.property("remainingMs") == 900000
      and staged.property("leftoverCookie") == 0 and "Could not confirm" in staged.property("message")
      and holds() == 0 and root.property("mostHolds") == 1 and holds("org.kde.kdenlive") == 1,
      "Resume returns the kept request before it asks once more")
session("end", of=staged)
staged.setProperty("failRelease", True)
session("start", 30, of=staged)
session("end", of=staged)
session("start", 30, of=staged)
QTest.qWait(300)
check(not staged.property("paused") and not staged.property("active") and staged.property("leftoverCookie") > 0
      and "earlier quiet mode request" in staged.property("message") and holds() == 1 and root.property("mostHolds") == 1,
      "An unconfirmed Start whose request cannot be returned stays off and keeps the request for the next try")
staged.setProperty("failRelease", False)
session("start", 30, of=staged)
QTest.qWait(300)
check(not staged.property("active") and staged.property("leftoverCookie") == 0 and holds() == 0
      and root.property("mostHolds") == 1, "Start returns the kept request before it asks once more")


# An interrupted Start or Resume keeps every action waiting until its late request is handled.
# Nothing asks again by itself. The same action pressed once it has finished finds any request
# that could not be returned, so one request at most is ever listed and none is lost.
def interrupted_attempt(action, fail):
    staged.setProperty("failRelease", fail)
    root.setProperty("mostHolds", 0)
    root.setProperty("pressed", 0)
    root.setProperty("pressedAfter", 0)
    root.setProperty("settledMessage", "")
    root.setProperty("pressOnInterrupt", True)
    root.setProperty("pressAfter", action)
    call(root, "inhibit", True)
    root.setProperty("lowerOnGrant", True)
    call(staged, action, *([30] if action == "start" else []))
    wait_for(lambda: root.property("pressedAfter") == 1 and not staged.property("busy"), action + " never finished")
    QTest.qWait(300)
    return root.property("pressed") == 2 and not root.property("lowerOnGrant")


staged.setProperty("paused", True)
staged.setProperty("remainingMs", 1123456.0)
pressed = interrupted_attempt("resume", True)
check(pressed and staged.property("paused") and not staged.property("active") and staged.property("remainingMs") == 1123456
      and staged.property("deadline") == 0 and staged.property("leftoverCookie") > 0
      and staged.property("leftoverOwner") == server_name and holds() == 1 and root.property("mostHolds") == 1
      and "still paused" in root.property("settledMessage")
      and "earlier quiet mode request" in root.property("settledMessage")
      and "earlier quiet mode request" in staged.property("message"),
      "An interrupted Resume holds every action until its late request is handled, and keeps one it cannot return")
staged.setProperty("failRelease", False)
session("end", of=staged)
QTest.qWait(300)
check(not staged.property("paused") and staged.property("leftoverCookie") == 0 and holds() == 0
      and holds("org.kde.kdenlive") == 1 and staged.property("message") == "",
      "End returns that late request and discards the break")
staged.setProperty("paused", True)
staged.setProperty("untimed", True)
staged.setProperty("remainingMs", 0.0)
pressed = interrupted_attempt("resume", False)
check(pressed and staged.property("paused") and staged.property("untimed") and staged.property("leftoverCookie") == 0
      and holds() == 0 and root.property("mostHolds") == 1 and "still paused" in root.property("settledMessage")
      and "earlier" not in root.property("settledMessage"),
      "An interrupted Resume returns its late request before the next Resume asks")
session("end", of=staged)
pressed = interrupted_attempt("start", True)
check(pressed and not staged.property("paused") and not staged.property("active") and staged.property("leftoverCookie") > 0
      and holds() == 1 and root.property("mostHolds") == 1 and "did not start" in root.property("settledMessage")
      and "earlier quiet mode request" in staged.property("message"),
      "An interrupted Start keeps a late request it cannot return, and the next Start returns it first")
staged.setProperty("failRelease", False)
session("end", of=staged)
QTest.qWait(300)
check(not staged.property("paused") and not staged.property("active") and staged.property("leftoverCookie") == 0
      and holds() == 0 and holds("org.kde.kdenlive") == 1 and staged.property("message") == "",
      "End alone returns a request kept with no session")
# The service stops after a late request's return was sent, before that call fails. The session
# ended with the service, so it keeps nothing; the request stays with that service.
staged.setProperty("failRelease", True)
root.setProperty("stopOnRelease", True)
call(staged, "start", 30)
wait_for(lambda: not root.property("stopOnRelease") and not staged.property("busy"), "start never finished")
QTest.qWait(500)
check(not staged.property("available") and not staged.property("active") and not staged.property("busy")
      and staged.property("leftoverCookie") == 0 and staged.property("leftoverOwner") == ""
      and "notification service stopped" in staged.property("message") and holds() == 1,
      "A late request that cannot be returned after its service stopped is not kept")
staged.setProperty("available", True)
staged.setProperty("failRelease", False)
call(root, "returnRequest", root.property("releasedId"))
wait_for(lambda: holds() == 0, "the late request was not released")
staged.setProperty("message", "")
staged.setProperty("paused", True)
staged.setProperty("remainingMs", 600000.0)
staged.setProperty("failRelease", True)
session("resume", of=staged)
kept(600000, "The break is kept before global Off")
# Global Off revokes the kept request. This loads the stock applet's policy, as below.
call(root, "cancelQuiet")
wait_for(lambda: holds() == 0 and holds("org.kde.kdenlive") == 0, "global Off left a request")
QTest.qWait(500)
check(staged.property("paused") and not staged.property("active") and not staged.property("busy")
      and staged.property("remainingMs") == 600000 and staged.property("leftoverCookie") == 0
      and staged.property("message") == "", "Global Off revoking the kept request keeps the break without resuming")
other_app.stdin.close()
wait_for(lambda: other_app.poll() is not None, "Other app did not exit")
staged.setProperty("failRelease", False)
root.setProperty("loadPolicy", True)
QTest.qWait(200)
session("resume", of=staged)
check(staged.property("active") and not staged.property("paused") and 599000 <= staged.property("remainingMs") <= 600000
      and holds() == 1, "Once Plasma enforces it, Resume continues the kept break")


# Another Quiet Session request on the server, recorded as the one the session kept.
def keep_extra(listed):
    before = root.property("extraCookie")
    call(root, "requestExtra", staged.property("reason"))
    wait_for(lambda: root.property("extraCookie") != before and holds() == listed, "the extra request was not listed")
    staged.setProperty("leftoverOwner", server_name)
    staged.setProperty("leftoverCookie", root.property("extraCookie"))
    return root.property("extraCookie")


keep_extra(2)
session("end", of=staged)
QTest.qWait(300)
check(not staged.property("active") and not staged.property("paused") and staged.property("leftoverCookie") == 0
      and holds() == 0, "End of a running session also returns a kept request")
session("start", 30, of=staged)
keep_extra(2)
session("pause", of=staged)
QTest.qWait(300)
frozen = staged.property("remainingMs")
check(staged.property("paused") and not staged.property("active") and 0 < frozen <= 1800000
      and staged.property("leftoverCookie") == 0 and holds() == 0 and not service.property("dndActive")
      and staged.property("message") == "", "Pause returns the session's request and a kept one with it")
session("resume", of=staged)
check(staged.property("active") and holds() == 1 and frozen - 1000 <= staged.property("remainingMs") <= frozen,
      "Resume after that asks once and runs the break")
session("end", of=staged)
session("start", 0, of=staged)
staged.setProperty("failCookie", keep_extra(2))
staged.setProperty("failRelease", True)
session("pause", of=staged)
QTest.qWait(300)
check(staged.property("paused") and staged.property("untimed") and not staged.property("active")
      and staged.property("leftoverCookie") == staged.property("failCookie") and staged.property("leftoverOwner") == server_name
      and holds() == 1 and service.property("dndActive") and "earlier quiet mode request" in staged.property("message"),
      "Pause keeps the untimed break and the request it cannot return")
staged.setProperty("failRelease", False)
staged.setProperty("failCookie", 0.0)
session("resume", of=staged)
QTest.qWait(300)
check(staged.property("paused") and staged.property("untimed") and not staged.property("active")
      and staged.property("leftoverCookie") == 0 and holds() == 0 and not service.property("dndActive")
      and "still paused" in staged.property("message"),
      "Resume returns it first and stays paused, as Do Not Disturb turns off meanwhile")
session("resume", of=staged)
check(staged.property("active") and staged.property("untimed") and holds() == 1 and staged.property("message") == "",
      "Resume once more runs the break")
session("end", of=staged)
# Off while Resume returns a kept request: another application's request keeps Do Not Disturb on
# through that release, so only Off turns it off.
other = client("inhibit", "org.kde.kdenlive", "Rendering")
try:
    wait_for(lambda: holds("org.kde.kdenlive") == 1, "the other app did not inhibit")
    staged.setProperty("paused", True)
    staged.setProperty("untimed", False)
    staged.setProperty("remainingMs", 700000.0)
    keep_extra(1)
    call(staged, "resume")
    call(root, "cancelQuiet")
    wait_for(lambda: not staged.property("busy"), "resume never finished")
    QTest.qWait(300)
    check(staged.property("paused") and not staged.property("active") and staged.property("remainingMs") == 700000
          and staged.property("leftoverCookie") == 0 and holds() == 0 and holds("org.kde.kdenlive") == 0
          and not service.property("dndActive") and "still paused" in staged.property("message"),
          "Global Off while Resume returns a kept request stops the Resume")
finally:
    other.stdin.close()
    wait_for(lambda: other.poll() is not None, "Other app did not exit")
# Off while Resume asks for its request.
call(root, "untilAt", time.time() * 1000 + 3600000)
wait_for(lambda: service.property("dndActive"), "The global schedule did not start")
staged.setProperty("remainingMs", 650000.0)
call(staged, "resume")
call(root, "cancelQuiet")
wait_for(lambda: not staged.property("busy"), "resume never finished")
QTest.qWait(300)
check(staged.property("paused") and not staged.property("active") and staged.property("remainingMs") == 650000
      and holds() == 0 and call_ms() == -1 and not service.property("dndActive")
      and "still paused" in staged.property("message"), "Global Off while Resume asks keeps the exact break")
session("end", of=staged)
call(root, "untilAt", time.time() * 1000 + 3600000)
wait_for(lambda: service.property("dndActive") and quiet.property("hasSchedule"), "The global schedule did not start")
cancel_pending_start()
check(not quiet.property("active") and not service.property("inhibitedByApp") and not service.property("dndActive"),
      "Global Off during acquisition cannot re-enable quiet mode")
other = client("inhibit", "org.kde.kdenlive", "Rendering")
try:
    wait_for(lambda: service.property("dndActive") and holds("org.kde.kdenlive") == 1, "The other app did not inhibit")
    cancel_pending_start()
    check(not quiet.property("active") and not service.property("inhibitedByApp") and not service.property("dndActive")
          and holds("org.kde.kdenlive") == 0,
          "Global Off revoking another app also cancels an in-flight start")
finally:
    other.stdin.close()
    wait_for(lambda: other.poll() is not None, "Other app did not exit")
session("start", 12)
check(not quiet.property("active") and not service.property("inhibitedByApp"), "Invalid durations have no effect")
call(quiet, "start", 30)
session("start", 60)
wait_for(lambda: service.property("dndActive") and quiet.property("active"), "Quiet Session did not start")
check(0 < quiet.property("remainingMs") <= 1800000 and len(prop(service, "dndReasons")) == 1,
      "A double start creates one 30-minute request")
check(call_ms() == -1, "Starting a session leaves the global schedule alone")
session("pause")
frozen = quiet.property("remainingMs")
QTest.qWait(120)
check(quiet.property("paused") and not service.property("inhibitedByApp") and quiet.property("remainingMs") == frozen,
      "Pause releases Fusion's request and freezes time")
session("resume")
check(quiet.property("active") and frozen - 1000 <= quiet.property("remainingMs") <= frozen,
      "Resume uses the remaining time")
session("end")
wait_for(lambda: not service.property("inhibitedByApp"), "End left a session hold")
check(not quiet.property("active") and not quiet.property("paused"), "End clears the session")
session("start", 0)
check(quiet.property("active") and quiet.property("untimed"), "Until I end it has no countdown")
call(root, "cancelQuiet")
wait_for(lambda: not quiet.property("active"), "Manual cancellation left a running session")
check(not quiet.property("paused") and not service.property("inhibitedByApp"), "Manual cancellation stays off")
# A paused session holds no request, so global Off leaves the remaining time and never resumes it.
# Off can also come after pause() but before its UnInhibit reply is handled. busy shows only that
# the reply is still unhandled; the server may already have released the request.
session("start", 60)
wait_for(lambda: quiet.property("active"), "Quiet Session did not start before Pause")
call(root, "untilAt", time.time() * 1000 + 3600000)
wait_for(lambda: call_ms() > 0, "The global schedule did not start before Pause")
call(quiet, "pause")
at_pause = quiet.property("remainingMs")
unhandled = quiet.property("busy")
call(root, "cancelQuiet")
wait_for(lambda: not quiet.property("busy"), "Pause never finished after global Off")
wait_for(lambda: call_ms() == -1 and not service.property("dndActive"), "Global Off left the schedule")
QTest.qWait(500)
check(unhandled and at_pause > 0 and quiet.property("paused") and not quiet.property("active")
      and not quiet.property("held") and quiet.property("remainingMs") == at_pause,
      "Global Off before Pause's reply is handled clears the schedule and keeps the paused remainder")
session("end")
session("start", 60)
wait_for(lambda: quiet.property("active"), "Quiet Session did not start before Pause")
session("pause")
at_pause = quiet.property("remainingMs")
other = client("inhibit", "org.kde.kdenlive", "Rendering")
try:
    wait_for(lambda: service.property("inhibitedByApp"), "The other app did not inhibit")
    call(root, "untilAt", time.time() * 1000 + 3600000)
    wait_for(lambda: call_ms() > 0, "The global schedule did not start after Pause")
    call(root, "cancelQuiet")
    wait_for(lambda: not service.property("inhibitedByApp") and call_ms() == -1 and not service.property("dndActive"),
             "Global Off left the other app's request or the schedule")
    QTest.qWait(500)
    check(at_pause > 0 and quiet.property("paused") and not quiet.property("active") and not quiet.property("busy")
          and not quiet.property("held") and quiet.property("remainingMs") == at_pause
          and not service.property("dndActive"),
          "Global Off after Pause clears another hold and the schedule without resuming the session")
finally:
    other.stdin.close()
    wait_for(lambda: other.poll() is not None, "Other app did not exit")
session("end")
session("start", 60)
actual_owner = quiet.property("owner")
quiet.setProperty("owner", ":99999.99999")
session("end")
check(quiet.property("active") and quiet.property("message") and service.property("inhibitedByApp"),
      "Failed release keeps the request and offers recovery")
quiet.setProperty("owner", actual_owner)
session("end")
check(not quiet.property("active") and not service.property("inhibitedByApp"), "Retry releases the same hold")
session("start", 30)
quiet.setProperty("deadline", float(time.time() * 1000 + 90 * 60000))
session("refresh")
before = quiet.property("remainingMs")
QTest.qWait(100)
session("refresh")
check(quiet.property("remainingMs") < before, "A clock rollback cannot freeze the next countdown tick")
quiet.setProperty("deadline", 1.0)
session("refresh")
check(not service.property("inhibitedByApp") and not quiet.property("active"), "An overdue session ends on wake")
session("start", 0)
session("pause")
session("end")
check(not quiet.property("paused") and not quiet.property("active"), "End discards paused untimed sessions")
same = client("inhibit", "Plasma Fusion", "Quiet Session")
try:
    wait_for(lambda: service.property("inhibitedByApp"), "The second matching client did not start")
    session("start", 30)
    check(len(prop(service, "dndReasons")) == 2, "A display label can identify multiple requests")
    session("end")
    check(not quiet.property("active") and len(prop(service, "dndReasons")) == 1,
          "A successful cookie release wins over an identical display label")
finally:
    same.stdin.close()
    wait_for(lambda: same.poll() is not None, "Second matching client did not exit")
wait_for(lambda: not service.property("inhibitedByApp"), "Second matching client's hold did not end")

# ---- Do Not Disturb: an end that has passed (choices read long ago) is refused; written, nothing
# would end it.
call(root, "untilAt", float(int(time.time() * 1000) - 60 * 1000))
QTest.qWait(500)
check(not service.property("dndActive") and call_ms() < time.time() * 1000 - 60 * 1000 - 1000,
      "an end that has passed is refused: Do Not Disturb stays off")

# ---- Do Not Disturb: the "Until" text follows the wall clock's minutes, and the stock applet ends it.
def next_minute(margin=3.0):
    """The next whole minute of the wall clock in ms, at least `margin` seconds ahead."""
    now = time.time()
    if 60 - now % 60 < margin:
        time.sleep(60 - now % 60 + 0.1)
        now = time.time()
    return (now // 60 + 1) * 60 * 1000.0


minute = next_minute()
call(root, "untilAt", minute + 24 * 3600 * 1000.0)
wait_for(lambda: service.property("dndActive"), "Do Not Disturb did not turn on")
check(root.property("stockInhibited"), "the stock applet inhibits the server for the end the service wrote")
end = service.property("inhibitedUntil")
end = end if isinstance(end, QDateTime) else QDateTime(end)
day = QLocale().dayName(end.date().dayOfWeek(), QLocale.FormatType.ShortFormat)
text = service.property("dndUntilText")
check(text == day + " " + QLocale().toString(end.time(), QLocale.FormatType.ShortFormat),
      "a day ahead: the end shows its day, in the locale's words (%r)" % text)
wait_for(lambda: service.property("dndUntilText") != text, "the text did not change when the end came within 24 h",
         seconds=minute / 1000 - time.time() + 5)
check(":" in service.property("dndUntilText") and time.time() >= minute / 1000,
      "within 24 hours, from that minute of the clock: the time alone (%r)" % service.property("dndUntilText"))
# An end between two minutes (another program's, or the stock applet's own choices, which keep the
# milliseconds): the stock applet ends it on the first minute past it, and the service leaves it.
minute = next_minute(margin=4.0)
short = float(int(time.time() * 1000) + 1500)
call(root, "untilAt", short)
wait_for(lambda: service.property("dndUntilText") != "" and call_ms() == short, "a short Do Not Disturb did not show its end")
wait_for(lambda: not service.property("dndActive"), "Do Not Disturb did not end", seconds=minute / 1000 - time.time() + 5)
check(time.time() >= minute / 1000 and service.property("dndUntilText") == "",
      "it ends on the first minute past its end, by the stock applet")
check(call_ms() == short, "the service left the end to the stock applet (it wrote nothing when it passed)")

# ---- Do Not Disturb held by an application: its name and reason, the stock applet's wording.
call(root, "inhibit", True)
holder = client("inhibit", "org.kde.kdenlive", "Rendering")
wait_for(lambda: prop(service, "dndReasons"), "the inhibiting application was not listed")
reasons = list(prop(service, "dndReasons"))
check(reasons == ["While Kdenlive is active (Rendering)"] or reasons == ["While org.kde.kdenlive is active (Rendering)"],
      "an app that holds it is named with its reason: %r" % reasons)
# An end chosen while the application holds it: the "Until" text's minute clock starts then.
call(root, "untilAt", float(int(time.time() * 1000) + 2 * 3600 * 1000))
wait_for(lambda: service.property("dndUntilText") != "", "an end set while an application holds it shows no time")
check(not loops, "no binding loop when the minute clock starts (%s)" % loops)
previous = call_ms()
session("start", 240)
check(quiet.property("active") and len(prop(service, "dndReasons")) == 2, "A session coexists with another app")
session("pause")
check(prop(service, "dndReasons") == reasons and call_ms() == previous and service.property("dndActive"),
      "Pause preserves the app's request and scheduled end")
session("resume")
session("end")
check(prop(service, "dndReasons") == reasons and call_ms() == previous and service.property("dndActive"),
      "End preserves the app's request and scheduled end")
holder.stdin.close()
wait_for(lambda: holder.poll() is not None, "the inhibiting client did not finish")
wait_for(lambda: not service.property("inhibitedByApp"), "the application's inhibition was not released")
check(list(prop(service, "dndReasons")) == [], "released: no reason left")
call(root, "inhibit", False)

print(f"Notification service: {checks} checks, 0 failures")
