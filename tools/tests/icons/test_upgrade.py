# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offline checks for icons.py upgrade using only saved states."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


TOP = {"location": "top", "id": 10, "screen": 0, "widgets": ["clock", "spacer", "spacer"]}
OTHER = {"location": "top", "id": 11, "screen": 1, "widgets": ["menu"]}
DOCK = {"location": "bottom", "id": 12, "screen": 0, "widgets": ["dock"], "pins": "files"}


class UpgradeTest(unittest.TestCase):
    def compare(self, before, after, passed, *, desktops=None, coredumps=None, errors=()):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            for label, panels in (("before", before), ("after", after)):
                state = {"plasma": {"panels": panels, "desktops": []}}
                if label in errors:
                    state["plasma"]["error"] = "private bus detail"
                if label == "after":
                    state["plasma"]["desktops"] = desktops or []
                    state["coredumps"] = coredumps or []
                (out / f"state-{label}.json").write_text(json.dumps(state))
            result = subprocess.run(
                [sys.executable, "-B", Path(__file__).with_name("icons.py"), "upgrade", "before", "after"],
                env={"HOME": tmp, "OUT": tmp, "PFV_T0": "10"}, capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0 if passed else 1, result.stderr or result.stdout)
            report = json.loads((out / "upgrade.json").read_text())
            self.assertNotIn("private bus detail", result.stdout + result.stderr + json.dumps(report))
            self.assertEqual(report["pass"], passed)
            self.assertEqual(len(report["panels_before"]), len(before))
            self.assertEqual(len(report["panels_after"]), len(after))
            return report

    def test_empty_inventory_requires_successful_captures(self):
        self.compare([], [], True)
        for errors in (("before",), ("after",), ("before", "after")):
            with self.subTest(errors=errors):
                report = self.compare([], [], False, errors=errors)
                self.assertEqual(report["problems"], [f"Plasma capture failed {side} upgrade" for side in errors])

    def test_either_top_panel_lost(self):
        twin = dict(OTHER, widgets=TOP["widgets"])
        for survivor in (TOP, twin):
            with self.subTest(screen=survivor["screen"]):
                self.compare([TOP, twin], [survivor], False)

    def test_reordered_with_additions(self):
        self.compare([TOP, OTHER], [OTHER, DOCK, dict(TOP, widgets=TOP["widgets"] + ["tray"])], True)

    def test_same_screen_and_edge(self):
        neighbour = dict(OTHER, screen=0)
        self.compare([TOP, neighbour], [neighbour, TOP], True)
        report = self.compare([TOP, neighbour], [dict(TOP, widgets=["clock", "spacer"]), neighbour], False)
        self.assertIn("lost spacer", report["problems"][0])
        self.compare([TOP, neighbour], [dict(TOP, id=11), dict(neighbour, id=10)], False)

    def test_pins_belong_to_the_original_dock(self):
        second = dict(DOCK, id=13, pins="browser")
        self.compare([DOCK, second], [dict(DOCK, pins="browser"), second], False)

    def test_legacy_panels(self):
        clock = {"location": "top", "widgets": ["clock"]}
        self.compare([clock, dict(clock, screen=0)], [TOP], False)
        self.compare([clock, dict(clock, screen=0)], [TOP, dict(OTHER, widgets=["clock"])], True)
        self.compare([dict(clock, screen=1)], [TOP], False)
        self.compare([clock, TOP], [TOP, OTHER], False)
        self.compare([TOP, OTHER], [dict(OTHER, id=21), dict(TOP, id=20)], True)

    def test_single_screen(self):
        report = self.compare([TOP, DOCK], [DOCK, TOP], True)
        self.assertEqual(report["panels_before"], {"top": TOP["widgets"], "bottom": ["dock"]})
        self.compare([TOP], [dict(TOP, location="left")], False)
        card = {"type": "calendar", "x": 1, "y": 2, "w": 3, "h": 4}
        self.compare([TOP], [TOP], False, desktops=[{"screen": 0, "type": "folder", "widgets": [card]}])
        self.compare([TOP], [TOP], True, coredumps=[{"time": 9}])
        self.compare([TOP], [TOP], False, coredumps=[{"time": 10}])


if __name__ == "__main__":
    unittest.main()
