#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# config-notify-lint: reference begin (the writer the helper is compared with)
"""Every change notification of plasma-fusion-config-write reaches the bus, also on a busy CPU.

  python3 packages/config-write/tests/notify_delivery_test.py [--rounds N] [--cpu N] [--nice N]
                                                            [--writer helper|kwriteconfig6] [HELPER]

ROUNDS writes (default 60) of kdeglobals [KDE] AnimationDurationFactor, 0 and 1 in turn (Reduce
Motion, issue 275), each run on CPU --cpu (default 0) next to a busy loop on that CPU, at the
niceness --nice (default 0; the power tiers service runs at 10). Every write changes the file, so
every one must send its ConfigChanged, and the test fails when fewer reach the bus. --writer
kwriteconfig6 runs the same rounds with `kwriteconfig6 --notify`, the writer before issue 291: it
queues its signal for Qt D-Bus's own thread and exits, and on archhost (KConfig 6.32, Qt 6.12.1)
it lost 53 and 54 of 120, so with it this test fails. On a private bus of its own with a
throw-away HOME (dbus_capture.PrivateBus); the logged-in desktop is never used.
Needs dbus-daemon, dbus-monitor, busctl, kwriteconfig6, taskset and nice.

Exit status: 0 every notification arrived, 1 some were lost, 2 setup error.
"""
# config-notify-lint: reference end

import argparse
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dbus_capture  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--rounds", type=int, default=60)
    ap.add_argument("--cpu", type=int, default=0)
    ap.add_argument("--nice", type=int, default=0)
    ap.add_argument("--writer", choices=("helper", "kwriteconfig6"), default="helper")
    ap.add_argument("helper", nargs="?", default=os.path.join(HERE, "..", "plasma-fusion-config-write"))
    a = ap.parse_args()
    for tool in ("dbus-daemon", "dbus-monitor", "busctl", "kwriteconfig6", "taskset", "nice"):
        if not shutil.which(tool):
            print("notify_delivery_test: %s is missing" % tool, file=sys.stderr)
            return 2
    if a.rounds < 1 or subprocess.run(["taskset", "-c", str(a.cpu), "true"]).returncode != 0:
        print("notify_delivery_test: --rounds must be positive and --cpu a CPU this process may use", file=sys.stderr)
        return 2
    # config-notify-lint: reference begin (the writer the helper is compared with)
    writer = [os.path.abspath(a.helper)] if a.writer == "helper" else ["kwriteconfig6", "--notify"]
    # config-notify-lint: reference end
    work = tempfile.mkdtemp(prefix="pf-config-write-delivery-")
    for d in ("home", "run", "cfg", "xdg-dirs"):
        os.mkdir(os.path.join(work, d), 0o700)
    bus = dbus_capture.PrivateBus(work)
    env = {
        "PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": os.path.join(work, "home"),
        "XDG_RUNTIME_DIR": os.path.join(work, "run"), "XDG_CONFIG_HOME": os.path.join(work, "cfg"),
        "XDG_CONFIG_DIRS": os.path.join(work, "xdg-dirs"), "LANG": "C.UTF-8",
        "DBUS_SESSION_BUS_ADDRESS": bus.address,
    }
    mon = busy = None
    try:
        mon = dbus_capture.Monitor(bus, os.path.join(work, "capture.pcap"), env)
        busy = subprocess.Popen(["taskset", "-c", str(a.cpu), "sh", "-c", "while :; do :; done"])
        first = mon.mark("begin")
        failed_writes = 0
        for i in range(a.rounds):
            cmd = ["taskset", "-c", str(a.cpu), "nice", "-n", str(a.nice)] + writer + [
                "--file", "kdeglobals", "--group", "KDE", "--key", "AnimationDurationFactor", str(i % 2)]
            if subprocess.run(cmd, env=env).returncode != 0:
                failed_writes += 1
        busy.terminate()
        busy.wait()
        busy = None
        # Each one may be recorded after a mark sent now (dbus_capture's comment): wait for them, then
        # close the window, which shows any one too many.
        mon.wait_for(first, a.rounds, timeout=5.0, path="/kdeglobals")
        last = mon.settle()
        seen = [s for s in mon.between(first, last) if s.path == "/kdeglobals"]
    finally:
        if busy:
            busy.terminate()
            busy.wait()
        if mon:
            mon.close()
        bus.close()
        shutil.rmtree(work, ignore_errors=True)
    # config-notify-lint: reference begin (the writer the helper is compared with)
    name = "plasma-fusion-config-write" if a.writer == "helper" else "kwriteconfig6 --notify"
    # config-notify-lint: reference end
    print("%s: %d of %d notifications reached the bus (CPU %d shared with a busy loop, nice %d)%s"
          % (name, len(seen), a.rounds, a.cpu, a.nice,
             "; %d writes failed" % failed_writes if failed_writes else ""))
    return 0 if len(seen) == a.rounds and not failed_writes else 1


if __name__ == "__main__":
    sys.exit(main())
