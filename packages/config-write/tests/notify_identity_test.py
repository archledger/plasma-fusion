#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""plasma-fusion-config-write writes what `kwriteconfig6 --notify` writes and sends what it sends.

  python3 packages/config-write/tests/notify_identity_test.py [HELPER]

HELPER defaults to the source tree's packages/config-write/plasma-fusion-config-write. Runs on a
private bus of its own (dbus_capture.PrivateBus) with a throw-away HOME and configuration; the
logged-in desktop's bus and files are never used.

Every case is one write of the kinds the shipped callers make (a plain key, nested groups, a group
or file name with "-" and ".", --delete, --type bool, an empty value, "--" before the value, a
value with spaces, quotes and "$") and the writes KConfig sends nothing for (the same value again,
deleting a missing key, an absolute file). Each runs twice from the same starting files: with
`kwriteconfig6 --notify` and with HELPER. The signals each sends (object path, interface, member,
signature and body bytes, recorded by dbus-monitor --pcap) and the files each leaves must be the
same. kwriteconfig6 itself sometimes loses its signal (issue 291); a reference write that changed
the file but sent nothing is run again from the same files, up to five times. A write that should
send a signal is waited for (2 s) before the window closes; every window closes with
Monitor.settle(), so a late signal of a write that should send nothing is caught as far as that
settling goes (dbus_capture's comment).
Needs dbus-daemon, dbus-monitor, busctl and kwriteconfig6.

Prints "ok N ..." or "not ok N ..." per case; exit status 1 when one failed, 2 on a setup error.
"""

import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dbus_capture  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
HELPER = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(HERE, "..", "plasma-fusion-config-write")
PEN = "Wacom HID 534D Pen"

# (name, setup writes made with plain kwriteconfig6, the write, whether KConfig sends a signal).
# "{CFG}" is the case's configuration directory.
CASES = [
    ("plain key, a path as the value (quick settings' keyboard policy)", [],
     ["--file", "kwinrc", "--group", "Wayland", "--key", "InputMethod",
      "/usr/share/applications/org.kde.plasma.keyboard.desktop"], True),
    ("empty value", [["--file", "kwinrc", "--group", "Wayland", "--key", "InputMethod", "x"]],
     ["--file", "kwinrc", "--group", "Wayland", "--key", "InputMethod", ""], True),
    ("'--' before the value (fusion-config.sh, fusion-restore.sh)", [],
     ["--file", "kwinrc", "--group", "Wayland", "--key", "InputMethod", "--", "/x/keyboard.desktop"], True),
    ("--delete (the touch edge, the animation factor)",
     [["--file", "kwinrc", "--group", "ScreenEdges", "--key", "TouchTarget", "20"]],
     ["--file", "kwinrc", "--group", "ScreenEdges", "--key", "TouchTarget", "--delete"], True),
    ("--type bool false", [],
     ["--file", "plasmafusionrc", "--group", "Pen", "--key", "TabletPenHold", "--type", "bool", "false"], True),
    ("--type bool with yes", [],
     ["--file", "kwinrc", "--group", "Script-plasmafusion-tablet", "--key", "TentPosture", "--type", "bool",
      "yes"], True),
    ("group with dashes (the tablet script's WindowMode)", [],
     ["--file", "kwinrc", "--group", "Script-plasmafusion-tablet", "--key", "WindowMode", "windowed"], True),
    ("three nested groups, one with spaces (pen button rebind)", [],
     ["--file", "kcminputrc", "--group", "ButtonRebinds", "--group", "TabletTool", "--group", PEN,
      "--key", "331", "MouseButton,273"], True),
    ("four nested groups, --delete (pen OutputUuid)",
     [["--file", "kcminputrc", "--group", "Libinput", "--group", "1386", "--group", "21325", "--group", PEN,
       "--key", "OutputUuid", "{a6c3}"]],
     ["--file", "kcminputrc", "--group", "Libinput", "--group", "1386", "--group", "21325", "--group", PEN,
      "--key", "OutputUuid", "--delete"], True),
    ("two nested groups, --type bool (notification pop-ups off)", [],
     ["--file", "plasmanotifyrc", "--group", "Applications", "--group", "org.kde.dolphin",
      "--key", "ShowPopups", "--type", "bool", "false"], True),
    ("two nested groups, --delete (notification pop-ups on)",
     [["--file", "plasmanotifyrc", "--group", "Applications", "--group", "org.kde.dolphin",
       "--key", "ShowPopups", "--type", "bool", "false"]],
     ["--file", "plasmanotifyrc", "--group", "Applications", "--group", "org.kde.dolphin",
      "--key", "ShowPopups", "--delete"], True),
    ("nested groups with '--' (fusion-config.sh's set_key)", [],
     ["--file", "kscreenlockerrc", "--group", "Greeter", "--group", "LnF", "--group", "General",
      "--key", "showNotificationSummaries", "--", "false"], True),
    ("kdeglobals (the power tiers' animation factor)", [],
     ["--file", "kdeglobals", "--group", "KDE", "--key", "AnimationDurationFactor", "0.75"], True),
    ("kdeglobals --delete", [["--file", "kdeglobals", "--group", "KDE", "--key", "AnimationDurationFactor", "0.75"]],
     ["--file", "kdeglobals", "--group", "KDE", "--key", "AnimationDurationFactor", "--delete"], True),
    ("value with spaces, quotes and $", [],
     ["--file", "kcminputrc", "--group", "ButtonRebinds", "--group", "TabletTool", "--group", PEN,
      "--key", "331", "Key,it's \"$HOME\" a;b"], True),
    ("file name with '-' and '.'", [],
     ["--file", "plasma-fusion.test-rc", "--group", "G", "--key", "K", "v"], True),
    ("file in a subdirectory", [], ["--file", "sub/dir/testrc", "--group", "G", "--key", "K", "v"], True),
    ("no --file, no --group (kdeglobals [KDE])", [], ["--key", "K", "v"], True),
    ("the <default> group", [], ["--file", "rootrc", "--group", "<default>", "--key", "K", "v"], True),
    ("group, key and value outside ASCII", [],
     ["--file", "kcminputrc", "--group", "Grüße", "--group", "Ω pen", "--key", "Schlüssel", "wert ü"], True),
    ("an empty key: nothing written, nothing sent", [["--file", "kwinrc", "--group", "A", "--key", "K", "v"]],
     ["--file", "kwinrc", "--group", "G", "--key", "", "v"], False),
    ("the same value again: nothing sent",
     [["--file", "kwinrc", "--group", "ScreenEdges", "--key", "TouchTarget", "20"]],
     ["--file", "kwinrc", "--group", "ScreenEdges", "--key", "TouchTarget", "20"], False),
    ("deleting a key that is not there: nothing sent",
     [["--file", "kwinrc", "--group", "Other", "--key", "K", "v"]],
     ["--file", "kwinrc", "--group", "ScreenEdges", "--key", "TouchTarget", "--delete"], False),
    ("an absolute file: written, nothing sent", [],
     ["--file", "{CFG}/abs/absrc", "--group", "G", "--key", "K", "v"], False),
]


def files_of(directory):
    out = {}
    for root, _dirs, names in os.walk(directory):
        for name in names:
            p = os.path.join(root, name)
            out[os.path.relpath(p, directory)] = open(p, "rb").read()
    return out


def main():
    for tool in ("dbus-daemon", "dbus-monitor", "busctl", "kwriteconfig6"):
        if not shutil.which(tool):
            print("notify_identity_test: %s is missing" % tool, file=sys.stderr)
            return 2
    if not os.access(HELPER, os.X_OK):
        print("notify_identity_test: %s is not executable" % HELPER, file=sys.stderr)
        return 2
    work = tempfile.mkdtemp(prefix="pf-config-write-")
    for d in ("home", "run", "xdg-dirs"):
        os.mkdir(os.path.join(work, d), 0o700)
    bus = dbus_capture.PrivateBus(work)
    env = {
        "PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": os.path.join(work, "home"),
        "XDG_RUNTIME_DIR": os.path.join(work, "run"), "XDG_CONFIG_DIRS": os.path.join(work, "xdg-dirs"),
        "LANG": "C.UTF-8", "DBUS_SESSION_BUS_ADDRESS": bus.address,
    }
    mon = None
    failed = 0
    try:
        mon = dbus_capture.Monitor(bus, os.path.join(work, "capture.pcap"), env)

        def run(writer, number, name, setup, args, sends):
            """(signals, files, exit status) of one write from the case's starting files."""
            cfg = os.path.join(work, "cfg", "%s-%d" % (writer[0].rsplit("/", 1)[-1], number))
            shutil.rmtree(cfg, ignore_errors=True)
            os.makedirs(cfg)
            e = dict(env, XDG_CONFIG_HOME=cfg)
            for s in setup:
                subprocess.run(["kwriteconfig6"] + s, env=e, check=True)
            args = [a.replace("{CFG}", cfg) for a in args]
            first = mon.mark("begin %s" % name)
            status = subprocess.run(writer + args, env=e).returncode
            if sends:
                mon.wait_for(first, 1, timeout=2.0)
            last = mon.settle()
            return mon.between(first, last), files_of(cfg), status

        for number, (name, setup, args, sends) in enumerate(CASES, 1):
            for _try in range(5):
                ref, ref_files, ref_status = run(["kwriteconfig6", "--notify"], number, name, setup, args, sends)
                if ref or not sends:
                    break
            got, got_files, got_status = run([HELPER], number, name, setup, args, sends)
            problems = []
            if sends and not ref:
                problems.append("kwriteconfig6 --notify sent nothing in five tries")
            if bool(ref) != sends:
                problems.append("kwriteconfig6 --notify sent %d signals, expected %s" % (len(ref), "one" if sends else "none"))
            if got != ref:
                problems.append("signals differ:\n    kwriteconfig6 --notify: %r\n    helper:                 %r" % (ref, got))
            if got_files != ref_files:
                problems.append("files differ: %r vs %r" % (sorted(ref_files), sorted(got_files)))
            if got_status != ref_status:
                problems.append("exit status %d, kwriteconfig6 %d" % (got_status, ref_status))
            shown = ", ".join("%s %s" % (s.path, dbus_capture.decode_saay(s.body)) for s in got) or "no signal"
            if problems:
                failed += 1
                print("not ok %d %s (%s)\n  %s" % (number, name, shown, "\n  ".join(problems)))
            else:
                print("ok %d %s (%s)" % (number, name, shown))
    finally:
        if mon:
            mon.close()
        bus.close()
        if os.environ.get("KEEP") != "1":
            shutil.rmtree(work, ignore_errors=True)
        else:
            print("kept " + work)
    print("%d of %d cases identical" % (len(CASES) - failed, len(CASES)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
