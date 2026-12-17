#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""The on-screen keyboard's D-Bus replies in TabletPolicy.qml, on a private bus with a stand-in
KWin, and the settings it writes.

QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 tests/tablet_policy_test.py

Plasma's D-Bus QML module (plasma-workspace 6.7.5 DBusConnection::asyncCall) calls a reply
handler whenever the reply comes, also after the widget that asked is gone (a panel removed while
the call was out), and logs what the handler throws. The stand-in KWin answers /VirtualKeyboard
and /Effects after 400 ms: the state reaches the policy while it is there, and a reply after it
was destroyed logs no TypeError (2026-10-16 settings-file session: two from quick settings while
an import removed the bars).

Each setting the policy writes (tablet mode, gesture lock, full-screen apps, the keyboard and the
touch edge of the tablet posture and their way back) runs through Plasma's executable engine and
plasma-fusion-config-write, found where the setup puts it (a throw-away HOME with the source
tree's helper): the file gets the value and the session bus the change notification KConfig sends
for it (issue 291). Without a helper the value is written all the same (the lookup's fallback:
kwriteconfig6 with its own notification option, whose notification can be lost).
Requires PySide6, python3-dbus, python3-gobject, Plasma's D-Bus and plasma5support QML modules,
dbus-monitor, busctl, kreadconfig6 and kwriteconfig6.
"""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import types

import dbus
from PySide6.QtCore import QMetaObject, QUrl, Q_ARG, qInstallMessageHandler
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine
from PySide6.QtTest import QTest

here = Path(__file__).resolve().parent
packages = here.parents[2]
sys.path.insert(0, str(packages / "config-write/tests"))
import dbus_capture  # noqa: E402

bus = dbus.SessionBus()
if bus.name_has_owner("org.kde.KWin") or bus.name_has_owner("org.kde.plasmashell"):
    raise SystemExit("Run on a fresh private bus; refusing a live desktop bus")
# The policy reads kwinrc and plasmafusionrc when it starts: a scratch configuration.
scratch = tempfile.TemporaryDirectory(prefix="pf-tablet-policy-")
os.environ["XDG_CONFIG_HOME"] = scratch.name
# Its writes go through plasma-fusion-config-write, from where the setup puts the helpers: a
# throw-away HOME with the source tree's helper in ~/.local/libexec/plasma-fusion.
home = Path(scratch.name) / "home"
(home / ".local/libexec/plasma-fusion").mkdir(parents=True)
shutil.copy2(packages / "config-write/plasma-fusion-config-write", home / ".local/libexec/plasma-fusion")
os.environ["HOME"] = str(home)
# TabletPolicy.qml imports the shared FusionConfigWrite.js from ../components, where the build
# copies it (tools/build-lib/shared-qml.sh): the services and the library, laid out as staged.
ui = Path(scratch.name) / "ui"
shutil.copytree(here.parent / "contents/ui/services", ui / "services")
(ui / "components").mkdir()
shutil.copy2(packages / "common/FusionConfigWrite.js", ui / "components")

KWIN = r'''
import sys
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib
DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
DELAY = 400
class Keyboard(dbus.service.Object):
    def __init__(self, bus, path):
        super().__init__(bus, path)
        self.available = True
        self.visible = False
        self.fail_activate = False
    @dbus.service.method("org.plasmafusion.TestControl", in_signature="bbb")
    def setState(self, available, visible, fail_activate):
        self.available = bool(available)
        self.visible = bool(visible)
        self.fail_activate = bool(fail_activate)
    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s",
                         out_signature="a{sv}", async_callbacks=("ok", "err"))
    def GetAll(self, iface, ok, err):
        state = {"available": self.available, "visible": self.visible, "active": False, "enabled": True}
        GLib.timeout_add(DELAY, lambda: ok(state) and False)
    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ssv",
                         async_callbacks=("ok", "err"))
    def Set(self, iface, name, value, ok, err):
        GLib.timeout_add(DELAY, lambda: ok() and False)
    @dbus.service.method("org.kde.kwin.VirtualKeyboard", async_callbacks=("ok", "err"))
    def forceActivate(self, ok, err):
        if self.fail_activate:
            GLib.timeout_add(DELAY, lambda: err(dbus.DBusException("activation failed")) and False)
        else:
            GLib.timeout_add(DELAY, lambda: ok() and False)
class Effects(dbus.service.Object):
    @dbus.service.method("org.kde.kwin.Effects", in_signature="s", out_signature="b",
                         async_callbacks=("ok", "err"))
    def isEffectLoaded(self, name, ok, err):
        GLib.timeout_add(DELAY, lambda: ok(True) and False)
    @dbus.service.method("org.kde.kwin.Effects", in_signature="s", out_signature="b")
    def unloadEffect(self, name):
        return True
name = dbus.service.BusName("org.kde.KWin", bus)
Keyboard(bus, "/VirtualKeyboard")
Effects(bus, "/Effects")
print("ready", flush=True)
GLib.MainLoop().run()
'''

messages = []


def handler(mode, context, text):
    messages.append(text)
    sys.stderr.write(text + "\n")


qInstallMessageHandler(handler)
app = QGuiApplication(sys.argv[:1])
engine = QQmlEngine()
kwin = subprocess.Popen([sys.executable, "-c", KWIN], stdout=subprocess.PIPE, text=True)
checks = 0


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


def type_errors():
    return [m for m in messages if "TypeError" in m or "ReferenceError" in m]


def gone_before_reply(call, *args):
    """A policy asks KWin and is destroyed before the reply comes."""
    policy = component.createWithInitialProperties({"leader": False})
    if policy is None:
        raise AssertionError("TabletPolicy did not load: "
                             + "; ".join(e.toString() for e in component.errors()))
    QTest.qWait(100)
    before = len(type_errors())
    QMetaObject.invokeMethod(policy, call, *args)
    policy.deleteLater()
    QTest.qWait(1000)  # the reply comes after 400 ms
    return type_errors()[before:]


try:
    assert kwin.stdout.readline().strip() == "ready", "the stand-in KWin did not start"
    source = ui / "services/TabletPolicy.qml"
    component = QQmlComponent(engine, QUrl.fromLocalFile(str(source)))
    policy = component.createWithInitialProperties({"leader": False})
    if policy is None:
        raise AssertionError("TabletPolicy did not load: "
                             + "; ".join(e.toString() for e in component.errors()))
    QMetaObject.invokeMethod(policy, "refreshOsk")
    wait_for(lambda: policy.property("oskAvailable"), "the keyboard's state did not arrive")
    check(policy.property("oskAvailable") and not policy.property("oskVisible"),
          "the stand-in KWin's keyboard state reaches the policy (available, not visible)")
    check(not type_errors(), "and nothing is thrown")
    policy.deleteLater()
    QTest.qWait(100)

    errors = gone_before_reply("refreshOsk")
    check(not errors,
          "the state's reply after the policy was destroyed throws nothing (%s)" % errors)
    errors = gone_before_reply("toggleOsk")
    check(not errors, "the keyboard shown, its reply after the policy was destroyed throws"
          " nothing (%s)" % errors)
    errors = gone_before_reply("setOskProperty", Q_ARG(str, "active"), Q_ARG(bool, False))
    check(not errors,
          "a property set, its reply after the policy was destroyed throws nothing (%s)" % errors)
    errors = gone_before_reply("applyOverview", Q_ARG(bool, True))
    check(not errors, "KWin's Overview asked about in tablet posture, the reply after the policy"
          " was destroyed throws nothing (%s)" % errors)

    # The settings it writes: the value in the file, KConfig's notification on the bus.
    mon = dbus_capture.Monitor(types.SimpleNamespace(address=os.environ["DBUS_SESSION_BUS_ADDRESS"]),
                               os.path.join(scratch.name, "notify.pcap"), dict(os.environ))

    def read(file, group, key):
        """The value, "" when empty, None when the key is not there."""
        out = subprocess.run(["kreadconfig6", "--file", file, "--group", group, "--key", key, "--default", "\x01"],
                             capture_output=True, text=True).stdout.rstrip("\n")
        return None if out == "\x01" else out

    def written_and_told(what, act, writes):
        """ACT, then each of WRITES ((file, group, key, value), value None: deleted) in the file
        and its notification on the bus. One mark before ACT for all of them: the writes of one
        change run as separate jobs (the keyboard and the posture script), in no fixed order."""
        first = mon.mark("begin " + what)
        act()
        for file, group, key, value in writes:
            want = ("/" + file, {group: [key]})

            def told(want=want):
                return any((s.path, dbus_capture.decode_saay(s.body)) == want for s in mon.between(first))
            wait_for(lambda: read(file, group, key) == value and told(),
                     "%s: %s [%s] %s is %r (want %r), told: %s"
                     % (what, file, group, key, read(file, group, key), value, told()), seconds=10)
            shown = "<not there>" if value is None else value or "<empty>"
            check(True, "%s: %s [%s] %s = %s, and the bus is told" % (what, file, group, key, shown))

    writer = component.createWithInitialProperties({"leader": False})
    QTest.qWait(300)
    written_and_told("tablet mode setting", lambda: QMetaObject.invokeMethod(writer, "setTabletMode", Q_ARG(str, "on")),
                     [("kwinrc", "Input", "TabletMode", "on")])
    written_and_told("gesture lock", lambda: QMetaObject.invokeMethod(writer, "setGestureLocked", Q_ARG(bool, True)),
                     [("plasmafusionrc", "Tablet", "GestureLock", "true")])
    written_and_told("full-screen apps off", lambda: QMetaObject.invokeMethod(writer, "setWindowMode", Q_ARG(str, "windowed")),
                     [("kwinrc", "Script-plasmafusion-tablet", "WindowMode", "windowed")])
    writer.deleteLater()
    # The leader in tablet posture: the keyboard for the posture and the wider touch edge, and both
    # back on the laptop.
    leader = component.createWithInitialProperties({"leader": True, "tablet": False})
    wait_for(lambda: leader.property("inputMethodKnown"), "the policy did not read the keyboard setting")
    osk = leader.property("oskDesktop")
    written_and_told("tablet posture", lambda: leader.setProperty("tablet", True),
                     [("kwinrc", "Wayland", "InputMethod", osk), ("kwinrc", "ScreenEdges", "TouchTarget", "20")])
    written_and_told("laptop posture", lambda: leader.setProperty("tablet", False),
                     [("kwinrc", "Wayland", "InputMethod", ""), ("kwinrc", "ScreenEdges", "TouchTarget", None)])
    # On-demand manual OSK in laptop posture: temporarily writes InputMethod without popping OSD,
    # activates once KWin reports available, and restores InputMethod="" when toggled off.
    leader.setProperty("oskAvailable", False)
    leader.setProperty("oskVisible", False)
    leader.setProperty("oskInstalled", True)
    written_and_told("on-demand OSK in laptop posture",
                     lambda: QMetaObject.invokeMethod(leader, "toggleOsk"),
                     [("kwinrc", "Wayland", "InputMethod", osk)])
    check(leader.property("oskManualOverride") is True, "on-demand OSK holds oskManualOverride so laptop policy does not fight it")
    leader.setProperty("oskVisible", True)
    written_and_told("on-demand OSK dismissed in laptop posture",
                     lambda: QMetaObject.invokeMethod(leader, "toggleOsk"),
                     [("kwinrc", "Wayland", "InputMethod", "")])
    check(leader.property("oskManualOverride") is False, "dismissing on-demand OSK clears oskManualOverride and restores laptop policy")
    leader.deleteLater()
    QTest.qWait(100)

    kwin_ctrl = dbus.Interface(bus.get_object("org.kde.KWin", "/VirtualKeyboard"), "org.plasmafusion.TestControl")

    # Nonleader manual override: entering tablet posture with keyboardPolicy="never" OR changing
    # keyboardPolicy to "never" must restore InputMethod="" rather than leaving it enabled.
    kwin_ctrl.setState(False, False, False)
    nonleader = component.createWithInitialProperties({"leader": False, "tablet": False, "keyboardPolicy": "never"})
    wait_for(lambda: nonleader.property("inputMethodKnown") and nonleader.property("oskReady"),
             "nonleader did not complete initial keyboard probes")
    nonleader.setProperty("oskInstalled", True)
    nonleader.setProperty("oskAvailable", False)
    written_and_told("nonleader manual OSK override",
                     lambda: QMetaObject.invokeMethod(nonleader, "toggleOsk"),
                     [("kwinrc", "Wayland", "InputMethod", osk)])
    written_and_told("nonleader tablet posture with policy=never restores InputMethod",
                     lambda: nonleader.setProperty("tablet", True),
                     [("kwinrc", "Wayland", "InputMethod", "")])
    check(nonleader.property("oskManualOverride") is False and nonleader.property("oskPendingActivate") is False,
          "nonleader tablet posture change clears override flags and restores policy")

    nonleader.setProperty("tablet", False)
    nonleader.setProperty("keyboardPolicy", "tablet")
    QTest.qWait(50)
    written_and_told("nonleader manual OSK override before policy change",
                     lambda: QMetaObject.invokeMethod(nonleader, "toggleOsk"),
                     [("kwinrc", "Wayland", "InputMethod", osk)])
    written_and_told("nonleader policy change to never restores InputMethod",
                     lambda: nonleader.setProperty("keyboardPolicy", "never"),
                     [("kwinrc", "Wayland", "InputMethod", "")])
    check(nonleader.property("oskManualOverride") is False,
          "nonleader keyboardPolicy change clears override and restores InputMethod")

    # forceActivate D-Bus error must immediately restore InputMethod and clear pending state.
    kwin_ctrl.setState(False, False, True)
    nonleader.setProperty("oskAvailable", False)
    nonleader.setProperty("oskVisible", False)
    written_and_told("manual OSK before forceActivate error",
                     lambda: QMetaObject.invokeMethod(nonleader, "toggleOsk"),
                     [("kwinrc", "Wayland", "InputMethod", osk)])
    kwin_ctrl.setState(True, False, True)
    written_and_told("forceActivate D-Bus error restores InputMethod",
                     lambda: QMetaObject.invokeMethod(nonleader, "refreshOsk"),
                     [("kwinrc", "Wayland", "InputMethod", "")])
    check(nonleader.property("oskManualOverride") is False and nonleader.property("oskPendingActivate") is False,
          "forceActivate D-Bus error clears pending/override state and restores InputMethod")

    # Rapid double toggle during startup serializes InputMethod writes so cancellation always wins.
    kwin_ctrl.setState(False, False, False)
    nonleader.setProperty("oskAvailable", False)
    nonleader.setProperty("oskVisible", False)

    def rapid_double_toggle():
        QMetaObject.invokeMethod(nonleader, "toggleOsk")
        QMetaObject.invokeMethod(nonleader, "toggleOsk")

    rapid_double_toggle()
    wait_for(lambda: not nonleader.property("_inputMethodWriting") and not nonleader.property("_inputMethodDirty"),
             "serialized InputMethod writes did not settle", seconds=10)
    wait_for(lambda: read("kwinrc", "Wayland", "InputMethod") == "",
             "rapid double toggle left stale InputMethod=%r" % read("kwinrc", "Wayland", "InputMethod"), seconds=5)
    check(nonleader.property("oskManualOverride") is False and nonleader.property("oskPendingActivate") is False,
          "rapid double toggle serializes writes and settles cleanly at InputMethod=''")
    nonleader.deleteLater()
    kwin_ctrl.setState(True, False, False)
    QTest.qWait(100)
    # No helper installed (a partial build, the widget installed per user over an older package):
    # kwriteconfig6 --notify gets the same arguments, so the setting is still written.
    (home / ".local/libexec/plasma-fusion").rename(home / ".local/libexec/away")
    writer = component.createWithInitialProperties({"leader": False})
    QTest.qWait(300)
    QMetaObject.invokeMethod(writer, "setTabletMode", Q_ARG(str, "off"))
    wait_for(lambda: read("kwinrc", "Input", "TabletMode") == "off",
             "no helper installed: kwinrc [Input] TabletMode is %r, not off" % read("kwinrc", "Input", "TabletMode"))
    check(True, "no helper installed: kwinrc [Input] TabletMode = off all the same (kwriteconfig6)")
    writer.deleteLater()
    QTest.qWait(100)
    mon.close()
finally:
    kwin.terminate()
    kwin.wait(5)
    scratch.cleanup()

print(f"tablet policy: {checks} checks passed")
