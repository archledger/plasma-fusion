#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""A stand-in org.freedesktop.ScreenSaver for scenario-reduce-motion.sh.

A private session (tools/vsession/vsession.sh) runs KWin with --no-lockscreen, so the name is free
and the session has no greeter to unlock with. SetActive(b) emits ActiveChanged(b), what the
wallpaper hears when the real locker locks and unlocks; GetActive answers with the last value.
It owns the name on the session bus it is started on, which in a vsession is the private one.
"""
import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

IFACE = "org.freedesktop.ScreenSaver"


class Saver(dbus.service.Object):
    def __init__(self, bus):
        super().__init__(bus, "/ScreenSaver")
        self.active = False

    @dbus.service.method(IFACE, out_signature="b")
    def GetActive(self):
        return self.active

    @dbus.service.method(IFACE, in_signature="b", out_signature="b")
    def SetActive(self, value):
        self.active = bool(value)
        self.ActiveChanged(self.active)
        return True

    @dbus.service.signal(IFACE, signature="b")
    def ActiveChanged(self, value):
        pass


DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
name = dbus.service.BusName(IFACE, bus, do_not_queue=True)
saver = Saver(bus)
print("stand-in screen saver on the bus", flush=True)
GLib.MainLoop().run()
