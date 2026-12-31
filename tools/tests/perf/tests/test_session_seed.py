#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Check the private session setup before any connection to the test host."""
import configparser
import os
from pathlib import Path
import shlex
import subprocess
import tempfile
import unittest

PERF = Path(__file__).resolve().parents[1]


class SessionSeedTest(unittest.TestCase):
    def test_only_the_private_sensor_daemon_is_off_the_system_bus(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            stage = root / "stage"
            (stage / ".local/share/plasma").mkdir(parents=True)
            # No file transfer or SSH, even when running inside an existing test slot.
            (root / "rsync").symlink_to("/usr/bin/true")
            (root / "ssh").symlink_to("/usr/bin/false")
            env = dict(os.environ, PATH=f"{root}:/usr/bin:/bin", PFV_VSLOT="none", PFV_HOST="offline")
            for arm in ("stock", "fusion"):
                with self.subTest(arm=arm):
                    work = root / arm
                    result = subprocess.run(
                        ["bash", PERF / "run.sh", "--stage", stage, "--work", work, "--arm", arm, "--label", "test"],
                        env=env, capture_output=True, text=True, timeout=10,
                    )
                    self.assertEqual(result.returncode, 2, result.stderr)
                    self.assertIn("host offline not reachable", result.stderr)
                    seed = work / "seed"
                    self.assertNotIn("DBUS_SYSTEM_BUS_ADDRESS", (seed / ".config/pfv-env").read_text())
                    service = configparser.ConfigParser()
                    name = "org.kde.ksystemstats1"
                    self.assertTrue(service.read(seed / f".local/share/dbus-1/services/{name}.service"))
                    entry = service["D-BUS Service"]
                    self.assertEqual(entry["Name"], name)
                    command = shlex.split(entry["Exec"])
                    self.assertEqual(Path(command[-1]).name, "ksystemstats")
                    self.assertIn("DBUS_SYSTEM_BUS_ADDRESS=unix:path=/dev/null", command)
