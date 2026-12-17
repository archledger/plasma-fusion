#!/usr/bin/python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Test stand-in for KWin's effects interface and plasmashell's scripting on a private session bus
# (never the user's): org.kde.KWin /Effects (loadEffect, unloadEffect, isEffectLoaded; each call is
# logged) and org.kde.plasmashell /PlasmaShell evaluateScript, which runs the script with
# fake-shell.js against a layout JSON file, and loadLookAndFeelDefaultLayout, which puts
# LAYOUT.json.reset in its place when there is one. org.plasmafusion.MockSession on /MockSession
# plays a plasmashell restart: ReleaseShell drops the name, OwnShell takes it again. With
# --kglobalaccel it is org.kde.kglobalaccel too: actionList, globalShortcutAvailable, unregister,
# getComponent, shortcutKeys, setForeignShortcutKeys, globalShortcutsByKey and /component/<name>
# shortcutNames (stateful when --kglobalaccel-state JSON is passed; validates 4-int (ai) wire
# tuples). With --kwin-config KWin's /KWin reconfigure and /VirtualDesktopManager's rows property
# (set) answer too, each logged ("kwin reconfigure", "kwin rows N"), and its createDesktop adds one
# to kwinrc [Desktops] Number and sends countChanged, as KWin 6.7.5 saves and then signals a new
# desktop (without a change notification).
#
#   mock-session.py --address ADDRESS --layout LAYOUT.json --log CALLS.log [--node PATH] [--no-shell]
#                   [--no-kwin] [--kglobalaccel] [--kglobalaccel-state JSON] [--kwin-config]
import argparse
import json
import os
import re
import subprocess
import sys

from gi.repository import Gio, GLib

XML = """
<node>
  <interface name="org.kde.kwin.Effects">
    <method name="loadEffect"><arg type="s" direction="in"/><arg type="b" direction="out"/></method>
    <method name="unloadEffect"><arg type="s" direction="in"/></method>
    <method name="isEffectLoaded"><arg type="s" direction="in"/><arg type="b" direction="out"/></method>
  </interface>
  <interface name="org.kde.PlasmaShell">
    <method name="evaluateScript"><arg type="s" direction="in"/><arg type="s" direction="out"/></method>
    <method name="loadLookAndFeelDefaultLayout"><arg type="s" direction="in"/></method>
  </interface>
  <interface name="org.kde.KGlobalAccel">
    <method name="actionList"><arg type="(ai)" direction="in"/><arg type="as" direction="out"/></method>
    <method name="globalShortcutAvailable"><arg type="(ai)" direction="in"/><arg type="s" direction="in"/><arg type="b" direction="out"/></method>
    <method name="unregister"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="b" direction="out"/></method>
    <method name="getComponent"><arg type="s" direction="in"/><arg type="o" direction="out"/></method>
    <method name="shortcutKeys"><arg type="as" direction="in"/><arg type="a(ai)" direction="out"/></method>
    <method name="setForeignShortcutKeys"><arg type="as" direction="in"/><arg type="a(ai)" direction="in"/></method>
    <method name="globalShortcutsByKey"><arg type="(ai)" direction="in"/><arg type="(i)" direction="in"/><arg type="a(ssssssaiai)" direction="out"/></method>
  </interface>
  <interface name="org.kde.kglobalaccel.Component">
    <method name="shortcutNames"><arg type="as" direction="out"/></method>
    <method name="invokeShortcut"><arg type="s" direction="in"/></method>
  </interface>
  <interface name="org.kde.KWin">
    <method name="reconfigure"/>
  </interface>
  <interface name="org.kde.KWin.VirtualDesktopManager">
    <property name="rows" type="u" access="readwrite"/>
    <method name="createDesktop"><arg type="u" direction="in"/><arg type="s" direction="in"/></method>
    <signal name="countChanged"><arg type="u"/></signal>
  </interface>
  <interface name="org.plasmafusion.MockSession">
    <method name="ReleaseShell"/>
    <method name="OwnShell"/>
  </interface>
</node>
"""
HERE = os.path.dirname(os.path.abspath(__file__))


def _comp_path(comp):
    return "/component/" + re.sub(r"[^A-Za-z0-9_]", "_", comp)


def _load_kga_state(path):
    if not path or not os.path.exists(path):
        return {"components": {"kwin": {}}}
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    comps = {}
    for comp, actions in (data.get("components") or {}).items():
        comps[comp] = {}
        for act, raw_keys in (actions or {}).items():
            norm = []
            for item in raw_keys or []:
                if isinstance(item, int) and item > 0:
                    norm.append([item, 0, 0, 0])
                elif isinstance(item, list) and item:
                    padded = [int(x) for x in item[:4]]
                    while len(padded) < 4:
                        padded.append(0)
                    if padded[0] > 0:
                        norm.append(padded)
            comps[comp][act] = norm
    return {"components": comps}


def _save_kga_state(path, state):
    if not path:
        return
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(state, f, indent=2)
    os.replace(tmp, path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--address", required=True)
    ap.add_argument("--layout", required=True)
    ap.add_argument("--log", required=True)
    ap.add_argument("--node", default="node")
    ap.add_argument("--no-shell", action="store_true")
    ap.add_argument("--no-kwin", action="store_true")
    ap.add_argument("--kglobalaccel", action="store_true")
    ap.add_argument("--kglobalaccel-state", default="")
    ap.add_argument("--kwin-config", action="store_true")
    a = ap.parse_args()
    node = Gio.DBusNodeInfo.new_for_xml(XML)
    iface = {i.name: i for i in node.interfaces}
    loaded = {"blur": True}
    kga_state = _load_kga_state(a.kglobalaccel_state)
    path_to_comp = {}

    def log(text):
        with open(a.log, "a") as f:
            f.write(text + "\n")

    def dbus(method, *args):
        return c.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", method,
                           GLib.Variant("(" + "".join(t for t, _ in args) + ")", tuple(v for _, v in args)),
                           None, Gio.DBusCallFlags.NONE, -1, None)

    def _find_holders(code):
        holders = []
        for comp, actions in kga_state["components"].items():
            for act, seqs in actions.items():
                if any(seq and seq[0] == code for seq in seqs):
                    holders.append((comp, act, seqs))
        return holders

    def call(_c, _s, path, name, method, params, inv):
        if name == "org.kde.kwin.Effects":
            (effect,) = params.unpack()
            if method == "isEffectLoaded":
                inv.return_value(GLib.Variant("(b)", (loaded.get(effect, False),)))
                return
            log(f"kwin {method} {effect}")
            if method == "loadEffect":
                loaded[effect] = True
                inv.return_value(GLib.Variant("(b)", (True,)))
            else:
                loaded[effect] = False
                inv.return_value(None)
        elif name == "org.kde.KWin":
            log("kwin reconfigure")
            inv.return_value(None)
        elif name == "org.kde.KWin.VirtualDesktopManager":
            out = subprocess.run(["kreadconfig6", "--file", "kwinrc", "--group", "Desktops", "--key", "Number",
                                  "--default", "1"], capture_output=True, text=True, check=True)
            count = int(out.stdout.strip() or "1") + 1
            subprocess.run(["kwriteconfig6", "--file", "kwinrc", "--group", "Desktops", "--key", "Number", str(count)],
                           check=True)
            log(f"kwin createDesktop {count}")
            inv.return_value(None)
            c.emit_signal(None, "/VirtualDesktopManager", name, "countChanged", GLib.Variant("(u)", (count,)))
        elif name == "org.kde.kglobalaccel.Component":
            comp = path_to_comp.get(path)
            if comp is None:
                inv.return_dbus_error("org.freedesktop.DBus.Error.UnknownObject", path)
                return
            if method == "invokeShortcut":
                (act,) = params.unpack()
                log(f"kglobalaccel invokeShortcut {comp} {act}")
                inv.return_value(None)
                return
            names_list = list(kga_state["components"].get(comp, {}).keys())
            inv.return_value(GLib.Variant("(as)", (names_list,)))
        elif name == "org.kde.KGlobalAccel":
            if method == "actionList":
                if not a.kglobalaccel_state:
                    inv.return_value(GLib.Variant("(as)", ([],)))
                    return
                (seq_tuple,) = params.unpack()
                codes = seq_tuple[0] if isinstance(seq_tuple, tuple) else seq_tuple
                code = codes[0] if codes else 0
                holders = _find_holders(code)
                if holders:
                    comp, act, _ = holders[0]
                    inv.return_value(GLib.Variant("(as)", ([comp, act, comp, act],)))
                else:
                    inv.return_value(GLib.Variant("(as)", ([],)))
            elif method == "globalShortcutAvailable":
                if not a.kglobalaccel_state:
                    inv.return_value(GLib.Variant("(b)", (True,)))
                    return
                seq_tuple, _comp = params.unpack()
                codes = seq_tuple[0] if isinstance(seq_tuple, tuple) else seq_tuple
                code = codes[0] if codes else 0
                inv.return_value(GLib.Variant("(b)", (not _find_holders(code),)))
            elif method == "getComponent":
                (comp,) = params.unpack()
                if comp in kga_state["components"]:
                    inv.return_value(GLib.Variant("(o)", (_comp_path(comp),)))
                else:
                    inv.return_dbus_error("org.freedesktop.DBus.Error.UnknownObject", comp)
            elif method == "shortcutKeys":
                (action_id,) = params.unpack()
                comp = action_id[0] if len(action_id) > 0 else ""
                act = action_id[1] if len(action_id) > 1 else ""
                seqs = kga_state["components"].get(comp, {}).get(act, [])
                inv.return_value(GLib.Variant("(a(ai))", ([(list(s),) for s in seqs],)))
            elif method == "setForeignShortcutKeys":
                action_id, seqs = params.unpack()
                comp = action_id[0] if len(action_id) > 0 else ""
                act = action_id[1] if len(action_id) > 1 else ""
                parsed = []
                for item in seqs:
                    arr = item[0] if isinstance(item, tuple) else item
                    if len(arr) != 4:
                        log(f"kglobalaccel ERROR short-seq {comp} {act} len={len(arr)}")
                        inv.return_dbus_error("org.plasmafusion.Error.ShortKeySeq",
                                              f"expected 4-int (ai), got len={len(arr)}")
                        return
                    parsed.append([int(x) for x in arr])
                if not a.kglobalaccel_state or (comp in kga_state["components"] and act in kga_state["components"][comp]):
                    kga_state["components"].setdefault(comp, {})[act] = parsed
                    _save_kga_state(a.kglobalaccel_state, kga_state)
                codes_str = ",".join(str(s[0]) for s in parsed) if parsed else "none"
                log(f"kglobalaccel setForeignShortcutKeys {comp} {act} {codes_str}")
                inv.return_value(None)
            elif method == "globalShortcutsByKey":
                seq_tuple, _match = params.unpack()
                arr = seq_tuple[0] if isinstance(seq_tuple, tuple) else seq_tuple
                if len(arr) != 4:
                    log(f"kglobalaccel ERROR globalShortcutsByKey len={len(arr)}")
                    inv.return_dbus_error("org.plasmafusion.Error.ShortKeySeq",
                                          f"expected 4-int (ai), got len={len(arr)}")
                    return
                code = arr[0] if arr else 0
                infos = []
                for comp, act, seqs in _find_holders(code):
                    flat = [s[0] for s in seqs if s and s[0] > 0]
                    infos.append((act, act, comp, comp, "default", "Default", flat, []))
                inv.return_value(GLib.Variant("(a(ssssssaiai))", (infos,)))
            else:
                component, action = params.unpack()
                if component in kga_state["components"] and action in kga_state["components"][component]:
                    kga_state["components"][component][action] = []
                    _save_kga_state(a.kglobalaccel_state, kga_state)
                log(f"kglobalaccel unregister {component} {action}")
                inv.return_value(GLib.Variant("(b)", (True,)))
        elif name == "org.kde.PlasmaShell" and method == "loadLookAndFeelDefaultLayout":
            # The layout the Global Theme builds: LAYOUT.json.reset, when the test gives one.
            (package,) = params.unpack()
            log(f"shell loadLookAndFeelDefaultLayout {package}")
            if os.path.exists(a.layout + ".reset"):
                os.replace(a.layout + ".reset", a.layout)
            inv.return_value(None)
        elif name == "org.kde.PlasmaShell":
            (script,) = params.unpack()
            r = subprocess.run([a.node, os.path.join(HERE, "fake-shell.js"), a.layout, a.log + ".writes"],
                               input=script, capture_output=True, text=True)
            if r.returncode != 0:
                inv.return_dbus_error("org.freedesktop.DBus.Error.Failed", r.stderr.strip()[-300:])
                return
            apply = "apply: true" in script.splitlines()[0]
            log(f"shell evaluateScript {'apply' if apply else 'plan'} -> {r.stdout}")
            inv.return_value(GLib.Variant("(s)", (r.stdout,)))
        else:
            if method == "ReleaseShell":
                dbus("ReleaseName", ("s", "org.kde.plasmashell"))
            else:
                dbus("RequestName", ("s", "org.kde.plasmashell"), ("u", 4))
            log(f"mock {method}")
            inv.return_value(None)

    c = Gio.DBusConnection.new_for_address_sync(
        a.address, Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION,
        None, None)
    c.register_object("/Effects", iface["org.kde.kwin.Effects"], call, None, None)
    c.register_object("/PlasmaShell", iface["org.kde.PlasmaShell"], call, None, None)
    c.register_object("/MockSession", iface["org.plasmafusion.MockSession"], call, None, None)
    names = ["org.plasmafusion.MockSession"]
    rows = {"value": 2}

    def get_rows(*_args):
        return GLib.Variant("u", rows["value"])

    def set_rows(_c, _s, _path, _name, _prop, value):
        rows["value"] = value.unpack()
        log(f"kwin rows {rows['value']}")
        return True
    if a.kwin_config and not a.no_kwin:
        c.register_object("/KWin", iface["org.kde.KWin"], call, None, None)
        c.register_object("/VirtualDesktopManager", iface["org.kde.KWin.VirtualDesktopManager"], call, get_rows, set_rows)
    if a.kglobalaccel:
        c.register_object("/kglobalaccel", iface["org.kde.KGlobalAccel"], call, None, None)
        for comp in sorted(kga_state["components"].keys()):
            p = _comp_path(comp)
            path_to_comp[p] = comp
            c.register_object(p, iface["org.kde.kglobalaccel.Component"], call, None, None)
        names.append("org.kde.kglobalaccel")
    if not a.no_kwin:
        names.append("org.kde.KWin")
    if not a.no_shell:
        names.append("org.kde.plasmashell")
    for n in names:
        if dbus("RequestName", ("s", n), ("u", 4)).unpack()[0] != 1:
            sys.exit("could not own " + n)
    print("mock-session ready", flush=True)
    GLib.MainLoop().run()


if __name__ == "__main__":
    main()
