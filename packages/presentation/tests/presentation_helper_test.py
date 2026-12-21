#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit tests for packages/presentation/plasma-fusion-presentation.

Exercises every subsystem, crash-safe pre-mutation state persistence, atomic 0600 / O_NOFOLLOW
symlink refusal, Reduced Motion guard, idempotency, toggle, dry-run, and CLI JSON contract using
in-memory mocked command runners (zero live session side effects).

Run:
    TMPDIR=/var/tmp python3 -B packages/presentation/tests/presentation_helper_test.py
"""

from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
import hashlib
import io
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import types
import unittest

REPO = Path(__file__).resolve().parents[3]
HELPER_PATH = REPO / "packages" / "presentation" / "plasma-fusion-presentation"
# Expected baselines, computed apart from the helper: the SHA-256 of "original" and of no input.
ORIGINAL_DIGEST = "sha256:" + hashlib.sha256(b"original").hexdigest()
EMPTY_DIGEST = "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"


def load_helper():
    loader = SourceFileLoader("plasma_fusion_presentation", str(HELPER_PATH))
    spec = spec_from_loader(loader.name, loader)
    mod = module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class FakeSystem:
    """Deterministic in-memory mock for kreadconfig6, plasma-fusion-config-write, and busctl."""

    def __init__(self, script_path="/usr/share/kwin/scripts/plasmafusion-presentation/contents/ui/main.qml"):
        self.script_path = script_path
        self.kconfig = {
            ("plasmanotifyrc", ("Notifications",), "CriticalInDndMode"): None,
            ("plasmanotifyrc", ("DoNotDisturb",), "Until"): None,
            ("kwinrc", ("Script-plasmafusion-presentation",), "Active"): None,
            ("kwinrc", ("Script-plasmafusion-presentation",), "ExcludedApps"): None,
            ("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled"): None,
            ("kdeglobals", ("KDE",), "AnimationDurationFactor"): None,
        }
        self.script_loaded = False
        self.simulate_script_load_failure = False
        self.delayed_script_probes = 0
        self._pending_script_loaded = None
        self.reconfigure_count = 0
        self.desktops = [
            [0, "uuid-work", "Work"],
            [1, "uuid-design", "Design"],
        ]
        self.current_desktop = "uuid-work"
        self.next_desktop_idx = 1
        self.screencast_source_types = 7  # MONITOR | WINDOW | VIRTUAL
        self.effects_loaded = {"mouseclick": False, "trackmouse": False}
        self.active_effects = ["blur"]
        self.plasma_desktop_count = 1
        self.desktop_icons_hidden = False
        self.calls = []
        self.fail_on_call = None

    def _parse_kconfig_args(self, args):
        file_name = "kdeglobals"
        groups = []
        key = ""
        delete = False
        default_val = None
        positional = []
        i = 0
        while i < len(args):
            a = args[i]
            if a == "--file":
                file_name = args[i + 1]
                i += 2
            elif a == "--group":
                groups.append(args[i + 1])
                i += 2
            elif a == "--key":
                key = args[i + 1]
                i += 2
            elif a == "--type":
                i += 2
            elif a == "--default":
                default_val = args[i + 1]
                i += 2
            elif a == "--delete":
                delete = True
                i += 1
            elif a == "--":
                positional.extend(args[i + 1:])
                break
            else:
                positional.append(a)
                i += 1
        if not groups:
            groups = ["KDE"]
        return file_name, tuple(groups), key, delete, default_val, positional

    def run(self, argv, timeout=5.0):
        self.calls.append(list(argv))
        if self.fail_on_call and self.fail_on_call(argv):
            raise RuntimeError("injected crash during enter")

        prog = os.path.basename(argv[0])
        if prog == "kreadconfig6":
            f, g, k, _, default_val, _ = self._parse_kconfig_args(argv[1:])
            val = self.kconfig.get((f, g, k))
            if val is None:
                out = "" if default_val is None else f"{default_val}\n"
            else:
                out = f"{val}\n"
            return subprocess.CompletedProcess(argv, 0, out, "")

        if prog == "plasma-fusion-config-write":
            f, g, k, delete, _, pos = self._parse_kconfig_args(argv[1:])
            if delete:
                self.kconfig[(f, g, k)] = None
            else:
                self.kconfig[(f, g, k)] = pos[0] if pos else ""
            return subprocess.CompletedProcess(argv, 0, "", "")

        if prog == "busctl":
            return self._handle_busctl(argv)

        return subprocess.CompletedProcess(argv, 127, "", f"unknown tool: {prog}")

    def _handle_busctl(self, argv):
        args = [a for a in argv[1:] if a != "--user"]
        json_mode = False
        if args and args[0].startswith("--json="):
            json_mode = True
            args = args[1:]
        if args and args[0] == "--":
            args = args[1:]
        verb = args[0]

        if verb == "call":
            dest, path, iface, member = args[1:5]
            rest = args[5:]
            if dest == "org.kde.plasmashell" and member == "evaluateScript":
                script = rest[1]
                if "presentationHideIcons\", true" in script:
                    self.desktop_icons_hidden = True
                elif "presentationHideIcons\", false" in script:
                    self.desktop_icons_hidden = False
                return subprocess.CompletedProcess(argv, 0, f's "{self.plasma_desktop_count}\\n"\n', "")
            if dest == "org.kde.KWin" and path == "/Scripting":
                if member == "isScriptLoaded":
                    if self._pending_script_loaded is not None:
                        if self.delayed_script_probes > 0:
                            self.delayed_script_probes -= 1
                        else:
                            self.script_loaded = self._pending_script_loaded
                            self._pending_script_loaded = None
                    val = "true" if self.script_loaded else "false"
                    return subprocess.CompletedProcess(argv, 0, f"b {val}\n", "")
                if member == "loadDeclarativeScript":
                    self.script_loaded = True
                    return subprocess.CompletedProcess(argv, 0, "i 42\n", "")
                if member == "start":
                    # Mirror KWin 6.8.4: Scripting.start() reconciles against [Plugins] *Enabled
                    # and unloads any script not enabled there.
                    enabled = self.kconfig.get(("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")) == "true"
                    self.script_loaded = (not self.simulate_script_load_failure) and enabled
                    return subprocess.CompletedProcess(argv, 0, "", "")
                if member == "unloadScript":
                    self.script_loaded = False
                    return subprocess.CompletedProcess(argv, 0, "b true\n", "")
            if dest == "org.kde.KWin" and path == "/KWin" and member == "reconfigure":
                self.reconfigure_count += 1
                enabled = self.kconfig.get(("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")) == "true"
                target = (not self.simulate_script_load_failure) and enabled
                if self.delayed_script_probes > 0:
                    self._pending_script_loaded = target
                else:
                    self.script_loaded = target
                return subprocess.CompletedProcess(argv, 0, "", "")
            if dest == "org.kde.KWin" and path == "/VirtualDesktopManager":
                if member == "createDesktop":
                    pos = int(rest[1])
                    name = rest[2]
                    uid = f"uuid-pres-{self.next_desktop_idx}"
                    self.next_desktop_idx += 1
                    self.desktops.append([pos, uid, name])
                    return subprocess.CompletedProcess(argv, 0, "", "")
                if member == "removeDesktop":
                    uid = rest[1]
                    self.desktops = [d for d in self.desktops if d[1] != uid]
                    return subprocess.CompletedProcess(argv, 0, "", "")
            if dest == "org.kde.KWin" and path == "/Effects":
                effect = rest[1]
                if member == "isEffectLoaded":
                    val = "true" if self.effects_loaded.get(effect, False) else "false"
                    return subprocess.CompletedProcess(argv, 0, f"b {val}\n", "")
                if member == "loadEffect":
                    self.effects_loaded[effect] = True
                    return subprocess.CompletedProcess(argv, 0, "b true\n", "")
                if member == "unloadEffect":
                    self.effects_loaded[effect] = False
                    self.active_effects = [e for e in self.active_effects if e != effect]
                    return subprocess.CompletedProcess(argv, 0, "", "")
            if dest == "org.kde.kglobalaccel" and path == "/component/kwin" and member == "invokeShortcut":
                shortcut = rest[1]
                if shortcut == "TrackMouse":
                    if "trackmouse" in self.active_effects:
                        self.active_effects.remove("trackmouse")
                    elif self.effects_loaded.get("trackmouse"):
                        self.active_effects.append("trackmouse")
                elif shortcut == "ToggleMouseClick":
                    if "mouseclick" in self.active_effects:
                        self.active_effects.remove("mouseclick")
                    elif self.effects_loaded.get("mouseclick"):
                        self.active_effects.append("mouseclick")
                return subprocess.CompletedProcess(argv, 0, "", "")

        if verb == "get-property":
            dest, path, iface, prop = args[1:5]
            if dest == "org.freedesktop.portal.Desktop" and prop == "AvailableSourceTypes":
                if self.screencast_source_types is None:
                    return subprocess.CompletedProcess(argv, 1, "", "portal unavailable")
                return subprocess.CompletedProcess(argv, 0, f"u {self.screencast_source_types}\n", "")
            if dest == "org.kde.KWin" and path == "/VirtualDesktopManager":
                if prop == "current":
                    return subprocess.CompletedProcess(argv, 0, f's "{self.current_desktop}"\n', "")
                if prop == "count":
                    return subprocess.CompletedProcess(argv, 0, f"u {len(self.desktops)}\n", "")
                if prop == "desktops":
                    if json_mode:
                        return subprocess.CompletedProcess(
                            argv, 0, json.dumps({"type": "a(iss)", "data": self.desktops}) + "\n", ""
                        )
            if dest == "org.kde.KWin" and path == "/Effects" and prop == "activeEffects":
                if json_mode:
                    return subprocess.CompletedProcess(
                        argv, 0, json.dumps({"type": "as", "data": self.active_effects}) + "\n", ""
                    )

        if verb == "set-property":
            dest, path, iface, prop, _sig, val = args[1:7]
            if dest == "org.kde.KWin" and path == "/VirtualDesktopManager" and prop == "current":
                self.current_desktop = val
                return subprocess.CompletedProcess(argv, 0, "", "")

        return subprocess.CompletedProcess(argv, 1, "", f"unhandled busctl: {argv}")


class PresentationHelperTests(unittest.TestCase):
    def setUp(self):
        self.mod = load_helper()
        self.tmp = tempfile.TemporaryDirectory(dir="/var/tmp", prefix="v012-3c-helper-")
        self.cfg_dir = Path(self.tmp.name) / "config"
        self.cfg_dir.mkdir(mode=0o700)
        self.script_file = Path(self.tmp.name) / "main.qml"
        self.script_file.write_text("import QtQuick\nItem {}\n", encoding="utf-8")
        self.fake = FakeSystem(script_path=str(self.script_file))
        self.env_extra = {}

    def tearDown(self):
        self.tmp.cleanup()

    def _run_cli(self, argv):
        buf = io.StringIO()
        env = {"XDG_CONFIG_HOME": str(self.cfg_dir), "HOME": self.tmp.name, **self.env_extra}
        code = self.mod.main(
            argv,
            runner=self.fake.run,
            env=env,
            config_write_path="/usr/libexec/plasma-fusion/plasma-fusion-config-write",
            kwin_script_path=str(self.script_file),
            stdout=buf,
        )
        raw = buf.getvalue()
        self.assertTrue(raw.isascii(), f"stdout must be strict ASCII JSON: {raw!r}")
        return code, json.loads(raw)

    def test_executable_mode_and_no_shell_true(self):
        mode = stat.S_IMODE(os.stat(HELPER_PATH).st_mode)
        self.assertEqual(mode & 0o111, 0o111, "helper must be executable (0755)")
        src = HELPER_PATH.read_text(encoding="utf-8")
        self.assertIn("SPDX-" + "License-Identifier: GPL-2.0-or-later", src)
        self.assertNotIn("shell=True", src)

    def test_status_inactive_reports_virtual_screen_and_defaults(self):
        code, data = self._run_cli(["status"])
        self.assertEqual(code, 0)
        self.assertFalse(data["active"])
        self.assertTrue(data["virtualScreenSupported"])
        self.assertFalse(data["reducedMotion"])
        self.assertIn("keepassxc", data["excludedApps"])

        # Bit 4 cleared -> virtualScreenSupported is False.
        self.fake.screencast_source_types = 3
        code, data = self._run_cli(["status"])
        self.assertEqual(code, 0)
        self.assertFalse(data["virtualScreenSupported"])

    def test_enter_and_exit_full_roundtrip_restores_exact_prior_state(self):
        # Prior DND had explicit CriticalInDndMode=true and no Until; trackmouse was already loaded.
        self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")] = "true"
        self.fake.effects_loaded["trackmouse"] = True
        self.fake.effects_loaded["mouseclick"] = False

        code, enter_data = self._run_cli(["enter", "--virtual-desktop", "--excluded-apps", "keepassxc,obsidian"])
        self.assertEqual(code, 0)
        self.assertTrue(enter_data["active"])
        self.assertEqual(self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")], "false")
        self.assertIsNotNone(self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")])
        self.assertRegex(self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")], r"^\d{4},\d{1,2},\d{1,2},\d{1,2},\d{1,2},\d{1,2}$")
        self.assertTrue(self.fake.desktop_icons_hidden)
        self.assertEqual(self.fake.kconfig[("kwinrc", ("Script-plasmafusion-presentation",), "Active")], "true")
        self.assertEqual(self.fake.kconfig[("kwinrc", ("Script-plasmafusion-presentation",), "ExcludedApps")], "keepassxc,obsidian")
        self.assertTrue(self.fake.script_loaded)
        self.assertEqual(self.fake.current_desktop, enter_data["virtualDesktopId"])
        self.assertEqual(len(self.fake.desktops), 3)
        self.assertTrue(self.fake.effects_loaded["mouseclick"])
        self.assertIn("mouseclick", self.fake.active_effects)
        self.assertIn("trackmouse", self.fake.active_effects)

        # State file exists with exact 0600 permissions.
        state_path = self.cfg_dir / "plasmafusion-presentation-state.json"
        self.assertTrue(state_path.exists())
        self.assertEqual(stat.S_IMODE(state_path.stat().st_mode), 0o600)

        # Exit restores everything cleanly without unloading pre-existing trackmouse!
        code, exit_data = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertFalse(exit_data["active"])
        self.assertEqual(self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")], "true")
        self.assertIsNone(self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")])
        self.assertFalse(self.fake.desktop_icons_hidden)
        self.assertFalse(self.fake.script_loaded)
        self.assertEqual(self.fake.current_desktop, "uuid-work")
        self.assertEqual(len(self.fake.desktops), 2)
        self.assertFalse(self.fake.effects_loaded["mouseclick"], "mouseclick was loaded by us -> unloaded")
        self.assertNotIn("mouseclick", self.fake.active_effects)
        self.assertTrue(self.fake.effects_loaded["trackmouse"], "trackmouse was pre-loaded -> MUST stay loaded")
        self.assertNotIn("trackmouse", self.fake.active_effects, "trackmouse toggled off because we activated it")

    def test_reduced_motion_skips_cursor_fx(self):
        self.fake.kconfig[("kdeglobals", ("KDE",), "AnimationDurationFactor")] = "0"
        code, data = self._run_cli(["enter"])
        self.assertEqual(code, 0)
        self.assertTrue(data["reducedMotion"])
        self.assertTrue(data["cursorFxSkippedReducedMotion"])
        self.assertFalse(self.fake.effects_loaded["mouseclick"])
        self.assertFalse(self.fake.effects_loaded["trackmouse"])
        self.assertNotIn("mouseclick", self.fake.active_effects)
        self.assertNotIn("trackmouse", self.fake.active_effects)

        # Exit also skips unloading/toggling cursor FX cleanly.
        code, out = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertFalse(out["active"])

    def test_state_persisted_before_mutating_system_for_crash_recovery(self):
        # Crash right when plasmashell evaluateScript runs (after DND was mutated).
        self.fake.fail_on_call = lambda argv: "evaluateScript" in argv
        with self.assertRaises(RuntimeError):
            self._run_cli(["enter"])

        state_path = self.cfg_dir / "plasmafusion-presentation-state.json"
        self.assertTrue(state_path.exists(), "state file MUST be persisted BEFORE any mutation")
        saved = json.loads(state_path.read_text(encoding="utf-8"))
        self.assertTrue(saved["active"])
        self.assertIn("previous", saved)

        # Subsequent exit recovers cleanly after crash!
        self.fake.fail_on_call = None
        code, exit_data = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertFalse(exit_data["active"])
        self.assertIsNone(self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")])
        self.assertIsNone(self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")])

    def test_refuses_symlink_state_file(self):
        victim = Path(self.tmp.name) / "victim.txt"
        victim.write_text("DO NOT TOUCH", encoding="utf-8")
        state_path = self.cfg_dir / "plasmafusion-presentation-state.json"
        os.symlink(victim, state_path)

        code, data = self._run_cli(["enter"])
        self.assertNotEqual(code, 0)
        self.assertIn("error", data)
        self.assertEqual(victim.read_text(encoding="utf-8"), "DO NOT TOUCH")

        code_s, data_s = self._run_cli(["status"])
        self.assertNotEqual(code_s, 0)
        self.assertIn("error", data_s)

    def test_repeated_enter_does_not_clobber_saved_previous_state(self):
        self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")] = "true"
        self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")] = "2026,12,20,10,0,0"

        code1, _ = self._run_cli(["enter"])
        self.assertEqual(code1, 0)
        # Second enter while already active MUST NOT overwrite original CriticalInDndMode/Until!
        code2, _ = self._run_cli(["enter"])
        self.assertEqual(code2, 0)

        code3, _ = self._run_cli(["exit"])
        self.assertEqual(code3, 0)
        self.assertEqual(self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")], "true")
        self.assertEqual(self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")], "2026,12,20,10,0,0")

    def test_toggle_and_dry_run_and_subsystem_opt_outs(self):
        # Dry run makes zero mutations and creates no state file.
        code, dry = self._run_cli(["enter", "--dry-run", "--virtual-desktop", "--virtual-screen"])
        self.assertEqual(code, 0)
        self.assertTrue(dry["dryRun"])
        self.assertFalse(self.fake.desktop_icons_hidden)
        self.assertEqual(len(self.fake.desktops), 2)
        self.assertFalse((self.cfg_dir / "plasmafusion-presentation-state.json").exists())

        # Opt-out flags skip respective subsystems.
        code, ent = self._run_cli([
            "toggle", "--no-dnd", "--no-hide-icons", "--no-exclude-apps", "--no-cursor-fx", "--virtual-screen"
        ])
        self.assertEqual(code, 0)
        self.assertTrue(ent["active"])
        self.assertIsNone(self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")])
        self.assertFalse(self.fake.desktop_icons_hidden)
        self.assertFalse(self.fake.script_loaded)
        self.assertFalse(self.fake.effects_loaded["mouseclick"])
        self.assertTrue(ent["virtualScreen"]["requested"])
        self.assertTrue(ent["virtualScreen"]["supported"])

        # Toggle while active exits cleanly.
        code, ex = self._run_cli(["toggle"])
        self.assertEqual(code, 0)
        self.assertFalse(ex["active"])

    def test_already_loaded_kwin_script_uses_reconfigure_and_stays_loaded_on_exit(self):
        self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")] = "true"
        self.fake.script_loaded = True
        code, _ = self._run_cli(["enter"])
        self.assertEqual(code, 0)
        self.assertGreaterEqual(self.fake.reconfigure_count, 1)
        self.assertTrue(self.fake.script_loaded)

        before_reconfig = self.fake.reconfigure_count
        code, _ = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertTrue(self.fake.script_loaded, "pre-loaded script must stay loaded on exit")
        self.assertEqual(self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")], "true")
        self.assertGreater(self.fake.reconfigure_count, before_reconfig)

    def test_missing_presentation_desktop_on_exit_is_safe(self):
        code, ent = self._run_cli(["enter", "--virtual-desktop"])
        self.assertEqual(code, 0)
        created_id = ent["virtualDesktopId"]
        # Simulate user manually closing the Presentation desktop before exiting.
        self.fake.desktops = [d for d in self.fake.desktops if d[1] != created_id]
        code, ex = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertFalse(ex["active"])
        self.assertEqual(self.fake.current_desktop, "uuid-work")

    def test_invalid_excluded_apps_rejected(self):
        code, data = self._run_cli(["enter", "--excluded-apps", "keepassxc;rm -rf /"])
        self.assertNotEqual(code, 0)
        self.assertIn("error", data)

    def test_preloaded_active_effects_and_zero_desktop_containment_noop(self):
        # User already has trackmouse active, mouseclick loaded, CriticalInDndMode=false, and is
        # not using org.plasmafusion.desktop (count=0).
        self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")] = "false"
        self.fake.effects_loaded["mouseclick"] = True
        self.fake.effects_loaded["trackmouse"] = True
        self.fake.active_effects = ["blur", "trackmouse"]
        self.fake.plasma_desktop_count = 0
        self.fake.screencast_source_types = None

        code, ent = self._run_cli(["enter", "--virtual-screen"])
        self.assertEqual(code, 0)
        self.assertTrue(ent["active"])
        self.assertFalse(ent["virtualScreenSupported"])
        self.assertEqual(ent["virtualScreen"]["status"], "unsupported")

        # Neither ToggleMouseClick nor TrackMouse should have been invoked.
        shortcuts = [c for c in self.fake.calls if "invokeShortcut" in c]
        self.assertEqual(shortcuts, [], "already loaded/active cursor FX must not be inverted")

        code, ex = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertFalse(ex["active"])
        self.assertEqual(self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")], "false")
        self.assertTrue(self.fake.effects_loaded["mouseclick"])
        self.assertTrue(self.fake.effects_loaded["trackmouse"])
        self.assertIn("trackmouse", self.fake.active_effects)

    def test_enter_crash_after_mouseclick_persists_ownership_for_exit_recovery(self):
        # Interrupt enter at loadEffect trackmouse after mouseclick was already loaded & toggled.
        self.fake.fail_on_call = lambda argv: "loadEffect" in argv and "trackmouse" in argv
        with self.assertRaises(RuntimeError):
            self._run_cli(["enter"])
        self.assertTrue(self.fake.effects_loaded["mouseclick"])
        self.assertFalse(self.fake.effects_loaded["trackmouse"])

        # Recovery through exit must unload mouseclick because ownership was persisted immediately.
        self.fake.fail_on_call = None
        code, ex = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertFalse(ex["active"])
        self.assertFalse(self.fake.effects_loaded["mouseclick"], "recovery exit must unload mouseclick")
        self.assertFalse(self.fake.effects_loaded["trackmouse"])

    def test_exit_failure_retains_state_and_allows_idempotent_retry(self):
        code, ent = self._run_cli(["enter"])
        self.assertEqual(code, 0)
        self.assertTrue(ent["active"])
        self.assertIsNotNone(self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")])

        # Inject config-write failure for plasmanotifyrc during exit (returns rc=1 instead of crashing).
        orig_run = self.fake.run

        def fail_dnd_write(argv, timeout=5.0):
            if os.path.basename(argv[0]) == "plasma-fusion-config-write" and "plasmanotifyrc" in argv:
                self.fake.calls.append(list(argv))
                return subprocess.CompletedProcess(argv, 1, "", "disk full")
            return orig_run(argv, timeout=timeout)

        self.fake.run = fail_dnd_write
        code_fail, ex_fail = self._run_cli(["exit"])
        self.assertNotEqual(code_fail, 0, "exit must return nonzero when restoration fails")
        self.assertTrue(ex_fail["active"], "active must remain true while restoration is incomplete")
        self.assertEqual(ex_fail.get("error"), "restore_failed")
        self.assertIn("dnd_restore", ex_fail.get("failedSteps", []))
        state_file = self.mod.state_file_path({"XDG_CONFIG_HOME": str(self.cfg_dir), "HOME": self.tmp.name})
        self.assertTrue(state_file.is_file(), "state snapshot must be retained for retry")
        retained = json.loads(state_file.read_text(encoding="utf-8"))
        self.assertTrue(retained["applied"]["dnd"])
        self.assertFalse(retained["applied"]["hideIcons"], "already-restored subsystems should not repeat")
        self.assertFalse(retained["applied"]["cursorFx"])
        code, status = self._run_cli(["status"])
        self.assertEqual(code, 0)
        self.assertEqual(status["failedSteps"], ["dnd_restore"])
        self.assertTrue(status["canRetryRestore"])
        self.assertFalse(status.get("canRetry", False))

        # Restore runner and retry exit: DND restores cleanly and state snapshot is removed.
        self.fake.run = orig_run
        self.fake.calls.clear()
        code, stale_retry = self._run_cli(["retry"])
        self.assertEqual(code, 0)
        self.assertEqual(stale_retry["failedSteps"], ["dnd_restore"])
        self.assertEqual(json.loads(state_file.read_text()), retained)
        code_ok, ex_ok = self._run_cli(["exit"])
        self.assertEqual(code_ok, 0)
        self.assertFalse(ex_ok["active"])
        self.assertNotIn("failedSteps", ex_ok)
        self.assertFalse(any("evaluateScript" in call for call in self.fake.calls))
        self.assertIsNone(self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")])
        self.assertIsNone(self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")])
        self.assertFalse(state_file.exists(), "state snapshot must be removed once restoration succeeds")

    def test_restore_retry_leaves_completed_operations_alone(self):
        self.assertEqual(self._run_cli(["enter", "--virtual-desktop"])[0], 0)
        original = self.fake.run

        def fail_parts(argv, timeout=5.0):
            if "removeDesktop" in argv or "reconfigure" in argv or (
                "CriticalInDndMode" in argv and os.path.basename(argv[0]) == "plasma-fusion-config-write"
            ):
                return subprocess.CompletedProcess(argv, 1, "", "failed")
            return original(argv, timeout=timeout)

        self.fake.run = fail_parts
        code, failed = self._run_cli(["exit"])
        self.assertEqual(code, 1)
        self.assertCountEqual(failed["failedSteps"], ["dnd_restore", "virtual_desktop_remove", "kwin_exclude_apps_reconfigure"])
        self.assertEqual(self.fake.current_desktop, "uuid-work")
        self.fake.run = original
        self.fake.current_desktop = "uuid-design"
        until = ("plasmanotifyrc", ("DoNotDisturb",), "Until")
        active = ("kwinrc", ("Script-plasmafusion-presentation",), "Active")
        self.fake.kconfig[until] = "user override"
        self.fake.kconfig[active] = "false"
        self.assertEqual(self._run_cli(["retry", "--restore"])[0], 0)
        self.assertEqual(self.fake.current_desktop, "uuid-design")
        self.assertEqual(self.fake.kconfig[until], "user override")
        self.assertEqual(self.fake.kconfig[active], "false")
        self.assertEqual(len(self.fake.desktops), 2)

    def test_restore_retry_does_not_repeat_critical_setting(self):
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        original = self.fake.run

        def fail_until(argv, timeout=5.0):
            if "Until" in argv and os.path.basename(argv[0]) == "plasma-fusion-config-write":
                return subprocess.CompletedProcess(argv, 1, "", "failed")
            return original(argv, timeout=timeout)

        self.fake.run = fail_until
        self.assertEqual(self._run_cli(["exit"])[0], 1)
        self.fake.run = original
        key = ("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")
        self.fake.kconfig[key] = "true"
        self.assertEqual(self._run_cli(["exit"])[0], 0)
        self.assertEqual(self.fake.kconfig[key], "true")

    def test_restore_keeps_snapshot_until_script_unload_is_confirmed(self):
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        self.fake.delayed_script_probes = 1000
        code, failed = self._run_cli(["exit"])
        self.assertEqual(code, 1)
        self.assertIn("kwin_exclude_apps_unload", failed["failedSteps"])
        self.assertTrue(self._run_cli(["status"])[1]["canRetryRestore"])
        self.fake.delayed_script_probes = 0
        code, restored = self._run_cli(["retry", "--restore"])
        self.assertEqual(code, 0)
        self.assertFalse(restored["active"])
        self.assertFalse(restored["kwinScriptLoaded"])

    def _exit_before_kwin_confirms_the_unload(self):
        """Enter with the plugin enabled by Presentation, then exit before KWin confirms the unload."""
        for leftover in self.cfg_dir.iterdir():  # each case starts from a clean session
            leftover.unlink()
        self.fake = FakeSystem(script_path=str(self.script_file))
        plugin = ("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        self.fake.delayed_script_probes = 1000
        self.assertEqual(self._run_cli(["exit"])[1]["failedSteps"], ["kwin_exclude_apps_unload"])
        self.fake.delayed_script_probes = 0
        self.fake._pending_script_loaded = None
        return plugin, self._state()["session"]

    def test_restore_leaves_a_script_the_user_enabled_after_an_unconfirmed_unload(self):
        for argv in (["retry", "--restore", "--session"], ["exit"]):
            with self.subTest(argv=argv[0]):
                plugin, session = self._exit_before_kwin_confirms_the_unload()
                self.fake.kconfig[plugin] = "true"  # the user enables the script in KWin's settings
                self.fake.script_loaded = True
                self.fake.calls.clear()
                code, restored = self._run_cli(argv + [session] if argv[0] == "retry" else argv)
                self.assertEqual(code, 0)
                self.assertFalse(restored["active"])
                self.assertEqual(self.fake.kconfig[plugin], "true")
                self.assertTrue(self.fake.script_loaded, "the user's script stays loaded")
                self.assertFalse(any("unloadScript" in call or (self._list_write(call) or "Plugins" in call)
                                     and os.path.basename(call[0]) == "plasma-fusion-config-write"
                                     for call in self.fake.calls))
                self.assertEqual(self._run_cli(["exit"])[0], 0, "a repeated exit changes nothing")
                self.assertTrue(self.fake.script_loaded)

    def test_restore_keeps_waiting_without_a_confirmed_enabled_key(self):
        def unreadable_plugin_key(argv):
            return os.path.basename(argv[0]) == "kreadconfig6" and "Plugins" in argv

        for value in (None, "false", "unreadable"):
            with self.subTest(value=value):
                plugin, session = self._exit_before_kwin_confirms_the_unload()
                self.fake.kconfig[plugin] = None if value == "unreadable" else value
                self.fake.script_loaded = True
                self.fake.delayed_script_probes = 1000  # KWin still has not confirmed the unload
                original = self._failing(unreadable_plugin_key) if value == "unreadable" else self.fake.run
                code, failed = self._run_cli(["retry", "--restore", "--session", session])
                self.fake.run = original
                self.assertEqual(code, 1)
                self.assertEqual(failed["failedSteps"], ["kwin_exclude_apps_unload"])
                self.fake.delayed_script_probes = 0
                self.assertEqual(self._run_cli(["exit"])[0], 0, "a later confirmed unload still finishes")

    def test_unknown_script_state_is_not_an_unload_confirmation(self):
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        original = self.fake.run

        def unreadable(argv, timeout=5.0):
            if "isScriptLoaded" in argv:
                return subprocess.CompletedProcess(argv, 0, "b unknown", "")
            return original(argv, timeout=timeout)

        self.fake.run = unreadable
        code, result = self._run_cli(["exit"])
        self.assertEqual(code, 1)
        self.assertEqual(result["failedSteps"], ["kwin_exclude_apps_unload"])
        self.fake.run = original
        self.assertEqual(self._run_cli(["retry", "--restore"])[0], 0)

    def test_reload_of_an_unloaded_exclusion_script_is_retryable(self):
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        self.fake.script_loaded = False
        self.fake.simulate_script_load_failure = True
        code, changed = self._run_cli(["update-apps", "--excluded-apps", "editor"])
        self.assertEqual(code, 0)
        self.assertTrue(changed.get("canRetry"))
        self.fake.simulate_script_load_failure = False
        _, result = self._run_cli(["retry"])
        self.assertTrue(result["kwinScriptLoaded"])
        self.assertEqual(result["excludedApps"], "editor")

    def test_list_update_reloads_a_script_enabled_outside_presentation(self):
        self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")] = "true"
        self.fake.script_loaded = True
        self.assertEqual(self._run_cli(["enter", "--no-exclude-apps"])[0], 0)
        before_reconfig = self.fake.reconfigure_count
        code, changed = self._run_cli(["update-apps", "--excluded-apps", "editor"])
        self.assertEqual(code, 0)
        self.assertGreater(self.fake.reconfigure_count, before_reconfig)
        self.assertEqual(changed.get("failedEnterSteps", []), [])
        self.assertFalse(changed.get("canRetry", False))

    def test_active_enter_with_a_list_reloads_a_script_enabled_outside_presentation(self):
        self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")] = "true"
        self.fake.script_loaded = True
        self.assertEqual(self._run_cli(["enter", "--no-exclude-apps"])[0], 0)
        before_reconfig = self.fake.reconfigure_count
        code, entered = self._run_cli(["enter", "--excluded-apps", "editor"])
        self.assertEqual(code, 0)
        self.assertGreater(self.fake.reconfigure_count, before_reconfig)
        self.assertEqual(entered.get("failedEnterSteps", []), [])
        self.assertFalse(entered.get("canRetry", False))

    def test_list_update_without_a_session_reloads_a_loaded_script(self):
        self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")] = "true"
        self.fake.script_loaded = True
        code, changed = self._run_cli(["update-apps", "--excluded-apps", "editor"])
        self.assertEqual(code, 0)
        self.assertFalse(changed["active"])
        self.assertGreater(self.fake.reconfigure_count, 0)

    def _user_script_with_unsaved_list(self):
        """Presentation runs without its exclusions next to a script the user enabled, and the list
        from a later enter could not be saved. Returns the runner without the injected failure."""
        self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")] = "true"
        self.fake.script_loaded = True
        self.assertEqual(self._run_cli(["enter", "--no-exclude-apps"])[0], 0)
        original = self.fake.run

        def fail_list(argv, timeout=5.0):
            if "ExcludedApps" in argv and "editor" in argv:
                return subprocess.CompletedProcess(argv, 1, "", "write failed")
            return original(argv, timeout=timeout)

        self.fake.run = fail_list
        _, failed = self._run_cli(["enter", "--excluded-apps", "editor"])
        self.assertEqual(failed["failedEnterSteps"], ["excludeApps"])
        self.assertTrue(failed["canRetry"])
        return original

    def _assert_user_script_left_alone(self):
        self.assertEqual(self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")], "true")
        self.assertIsNone(self.fake.kconfig[("kwinrc", ("Script-plasmafusion-presentation",), "Active")])
        self.assertTrue(self.fake.script_loaded)
        state = json.loads((self.cfg_dir / "plasmafusion-presentation-state.json").read_text(encoding="utf-8"))
        for key in ("excludeApps", "enabledPluginByUs", "loadedScriptByUs"):
            self.assertFalse(state["applied"].get(key), key)
        return state["applied"]

    def test_list_from_enter_reaches_a_script_presentation_does_not_own(self):
        self.fake.run = self._user_script_with_unsaved_list()
        before_reconfig = self.fake.reconfigure_count
        code, entered = self._run_cli(["enter", "--excluded-apps", "editor"])
        self.assertEqual(code, 0)
        self.assertEqual(entered["excludedApps"], "editor")
        self.assertGreater(self.fake.reconfigure_count, before_reconfig)
        self.assertEqual(entered.get("failedEnterSteps", []), [])
        self._assert_user_script_left_alone()

    def test_retry_saves_and_reloads_a_list_for_a_script_presentation_does_not_own(self):
        self.fake.run = self._user_script_with_unsaved_list()
        before_reconfig = self.fake.reconfigure_count
        code, retried = self._run_cli(["retry"])
        self.assertEqual(code, 0)
        self.assertEqual(retried["excludedApps"], "editor")
        self.assertGreater(self.fake.reconfigure_count, before_reconfig)
        self.assertEqual(retried.get("failedEnterSteps", []), [])
        self.assertNotIn("pendingExcludedApps", self._assert_user_script_left_alone())

    def test_unsaved_list_stays_pending_while_writes_fail(self):
        self._user_script_with_unsaved_list()
        for argv in (["retry"], ["enter", "--excluded-apps", "editor"]):
            code, result = self._run_cli(argv)
            self.assertEqual(code, 0)
            self.assertEqual(result["failedEnterSteps"], ["excludeApps"])
            self.assertTrue(result["canRetry"])
            self.assertNotEqual(result["excludedApps"], "editor")
        self.assertEqual(self._assert_user_script_left_alone()["pendingExcludedApps"], "editor")

    def _assert_newer_list_supersedes_unsaved_one(self, newer):
        self.fake.run = self._user_script_with_unsaved_list()
        before_reconfig = self.fake.reconfigure_count
        code, result = self._run_cli(newer)
        self.assertEqual(code, 0)
        self.assertEqual(result["excludedApps"], "notes")
        self.assertGreater(self.fake.reconfigure_count, before_reconfig)
        self.assertEqual(result.get("failedEnterSteps", []), [])
        _, retried = self._run_cli(["retry"])
        self.assertEqual(retried["excludedApps"], "notes")
        self.assertNotIn("pendingExcludedApps", self._assert_user_script_left_alone())

    def test_list_update_supersedes_an_unsaved_list(self):
        self._assert_newer_list_supersedes_unsaved_one(["update-apps", "--excluded-apps", "notes"])

    def test_list_from_enter_supersedes_an_unsaved_list(self):
        self._assert_newer_list_supersedes_unsaved_one(["enter", "--excluded-apps", "notes"])

    def _state(self):
        return json.loads((self.cfg_dir / "plasmafusion-presentation-state.json").read_text(encoding="utf-8"))

    def _write_state(self, state):
        (self.cfg_dir / "plasmafusion-presentation-state.json").write_text(json.dumps(state), encoding="utf-8")

    @staticmethod
    def _dnd_write(argv):
        return os.path.basename(argv[0]) == "plasma-fusion-config-write" and "plasmanotifyrc" in argv

    @staticmethod
    def _icons_call(argv):
        return "evaluateScript" in argv

    def _failing(self, match):
        """Fail matching calls from now on and return the runner to restore afterwards."""
        original = self.fake.run

        def run(argv, timeout=5.0):
            if match(argv):
                return subprocess.CompletedProcess(argv, 1, "", "unavailable")
            return original(argv, timeout=timeout)

        self.fake.run = run
        return original

    def _privacy_calls(self):
        return [call for call in self.fake.calls if self._dnd_write(call) or self._icons_call(call)]

    def test_new_session_has_an_identifier_that_status_reports(self):
        _, entered = self._run_cli(["enter"])
        session = self._state()["session"]
        self.assertRegex(session, r"^[0-9a-f]{16}$")
        self.assertEqual(entered["session"], session)
        self.assertEqual(self._run_cli(["status"])[1]["session"], session)
        self.assertNotIn("session", self._run_cli(["exit"])[1])

    def test_snapshot_from_an_older_helper_lists_failed_steps_without_offering_retry(self):
        original = self._failing(self._dnd_write)
        self.assertEqual(self._run_cli(["enter"])[1]["failedEnterSteps"], ["dnd"])
        self.fake.run = original
        legacy = self._state()
        del legacy["session"]
        self._write_state(legacy)
        _, status = self._run_cli(["status"])
        self.assertTrue(status["partial"])
        self.assertEqual(status["failedEnterSteps"], ["dnd"])
        self.assertFalse(status.get("canRetry", False))
        self.assertNotIn("session", status)
        self.fake.calls.clear()
        for argv in (["retry"], ["retry", "--session", "0123456789abcdef"]):
            code, skipped = self._run_cli(argv)
            self.assertEqual(code, 0)
            self.assertTrue(skipped["retrySkipped"])
            self.assertEqual(skipped["failedEnterSteps"], ["dnd"])
        self.assertEqual(self._privacy_calls(), [])
        self.assertEqual(self._state(), legacy)
        code, exited = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertFalse(exited["active"])

    def test_stale_activation_retry_leaves_a_successor_alone(self):
        original = self._failing(self._icons_call)
        self.assertEqual(self._run_cli(["enter"])[1]["failedEnterSteps"], ["hideIcons"])
        stale = self._state()["session"]
        self.fake.run = original
        self.assertEqual(self._run_cli(["exit"])[0], 0)
        self._failing(self._dnd_write)
        self.assertEqual(self._run_cli(["enter"])[1]["failedEnterSteps"], ["dnd"])
        self.fake.run = original
        successor = self._state()
        self.fake.calls.clear()
        code, skipped = self._run_cli(["retry", "--session", stale])
        self.assertEqual(code, 0)
        self.assertTrue(skipped["retrySkipped"])
        self.assertEqual(skipped["session"], successor["session"])
        self.assertEqual(skipped["failedEnterSteps"], ["dnd"])
        self.assertEqual(self._privacy_calls(), [])
        self.assertEqual(self._state(), successor)
        code, retried = self._run_cli(["retry", "--session", successor["session"]])
        self.assertEqual(code, 0)
        self.assertNotIn("retrySkipped", retried)
        self.assertEqual(retried.get("failedEnterSteps", []), [])

    def test_activation_retry_for_the_same_session_waits_for_its_unfinished_exit(self):
        original = self._failing(self._icons_call)
        self.assertEqual(self._run_cli(["enter"])[1]["failedEnterSteps"], ["hideIcons"])
        session = self._state()["session"]
        self.fake.run = original
        self._failing(self._dnd_write)
        self.assertEqual(self._run_cli(["exit"])[1]["failedSteps"], ["dnd_restore"])
        self.fake.run = original
        exiting = self._state()
        self.fake.calls.clear()
        code, result = self._run_cli(["retry", "--session", session])
        self.assertEqual(code, 0)
        self.assertTrue(result["active"])
        self.assertEqual(result["failedSteps"], ["dnd_restore"])
        self.assertFalse(result.get("canRetry", False))
        self.assertEqual(self._privacy_calls(), [])
        self.assertEqual(self._state(), exiting)

    def test_stale_restore_retry_leaves_a_successor_alone(self):
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        original = self._failing(self._dnd_write)
        _, failed_exit = self._run_cli(["exit"])
        self.assertEqual(failed_exit["failedSteps"], ["dnd_restore"])
        stale = self._state()["session"]
        self.assertEqual(failed_exit["session"], stale, "the page needs the identifier to offer Retry restore")
        self.fake.run = original
        self.assertFalse(self._run_cli(["retry", "--restore", "--session", stale])[1]["active"])
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        self._failing(self._icons_call)
        self.assertEqual(self._run_cli(["exit"])[1]["failedSteps"], ["desktop_show_icons"])
        self.fake.run = original
        successor = self._state()
        self.fake.calls.clear()
        code, skipped = self._run_cli(["retry", "--restore", "--session", stale])
        self.assertEqual(code, 0)
        self.assertTrue(skipped["retrySkipped"])
        self.assertTrue(skipped["active"])
        self.assertEqual(skipped["failedSteps"], ["desktop_show_icons"])
        self.assertEqual(self._privacy_calls(), [])
        self.assertEqual(self._state(), successor)
        code, restored = self._run_cli(["retry", "--restore", "--session", successor["session"]])
        self.assertEqual(code, 0)
        self.assertFalse(restored["active"])

    def test_malformed_session_is_refused_before_anything_changes(self):
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        before = self._state()
        for bad in ("", "abc", "0123456789ABCDEF", "0123456789abcdef0", "0123456789abcdeg", "../../etc", "a" * 4096):
            with self.subTest(length=len(bad)):
                self.fake.calls.clear()
                code, result = self._run_cli(["retry", "--session", bad])
                self.assertEqual(code, 2)
                self.assertEqual(result["error"], "invalid_session")
                if bad:
                    self.assertNotIn(bad, result["message"])
                self.assertEqual(self._privacy_calls(), [])
                self.assertEqual(self._state(), before)

    _list_key = ("kwinrc", ("Script-plasmafusion-presentation",), "ExcludedApps")
    _plugin_key = ("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")

    @staticmethod
    def _reconfigure_call(argv):
        return os.path.basename(argv[0]) == "busctl" and "reconfigure" in argv

    @staticmethod
    def _list_write(argv):
        return os.path.basename(argv[0]) == "plasma-fusion-config-write" and "ExcludedApps" in argv

    @staticmethod
    def _list_read(argv):
        return os.path.basename(argv[0]) == "kreadconfig6" and "ExcludedApps" in argv

    def _list_writes(self):
        return [call for call in self.fake.calls if self._list_write(call)]

    def _session_next_to_users_script(self, loaded=True):
        if loaded:
            self.fake.kconfig[self._plugin_key] = "true"
            self.fake.script_loaded = True
        self.assertEqual(self._run_cli(["enter", "--no-exclude-apps"])[0], 0)
        return self._state()["session"]

    def _assert_reload_failure_stays_pending(self, argv):
        session = self._session_next_to_users_script()
        original = self._failing(self._reconfigure_call)
        code, result = self._run_cli(argv)
        self.assertEqual(code, 0)
        self.assertEqual(self.fake.kconfig[self._list_key], "editor")
        self.assertIn("KWin may not have reloaded the excluded apps list.", result["warnings"])
        self.fake.run = original
        _, status = self._run_cli(["status"])
        self.assertEqual(status.get("failedEnterSteps"), ["excludeApps"])
        self.fake.calls.clear()
        _, retried = self._run_cli(["retry", "--session", session])
        self.assertEqual(retried.get("failedEnterSteps", []), [])
        self.assertEqual(self._list_writes(), [], "only the reload was pending")
        self._assert_user_script_left_alone()

    def test_reload_failure_after_a_list_from_enter_stays_pending_for_the_users_script(self):
        self._assert_reload_failure_stays_pending(["enter", "--excluded-apps", "editor"])

    def test_reload_failure_after_a_list_update_stays_pending_for_the_users_script(self):
        self._assert_reload_failure_stays_pending(["update-apps", "--excluded-apps", "editor"])

    def test_a_users_script_that_is_not_loaded_needs_no_reload(self):
        self._session_next_to_users_script(loaded=False)
        for argv in (["enter", "--excluded-apps", "editor"], ["update-apps", "--excluded-apps", "notes"]):
            with self.subTest(command=argv[0]):
                reconfigures = self.fake.reconfigure_count
                code, result = self._run_cli(argv)
                self.assertEqual(code, 0)
                self.assertEqual(result.get("failedEnterSteps", []), [])
                self.assertEqual(result["warnings"], [])
                self.assertEqual(self.fake.reconfigure_count, reconfigures)
        self.assertEqual(self.fake.kconfig[self._list_key], "notes")
        self.assertIsNone(self.fake.kconfig.get(self._plugin_key))

    def test_unknown_script_state_keeps_a_list_reload_pending_without_taking_over(self):
        session = self._session_next_to_users_script(loaded=False)
        original = self._failing(lambda argv: os.path.basename(argv[0]) == "busctl" and "isScriptLoaded" in argv)
        _, result = self._run_cli(["enter", "--excluded-apps", "editor"])
        self.assertEqual(result["failedEnterSteps"], ["excludeApps"])
        self.assertIn("KWin may not have reloaded the excluded apps list.", result["warnings"])
        self.fake.run = original
        _, retried = self._run_cli(["retry", "--session", session])
        self.assertEqual(retried.get("failedEnterSteps", []), [])
        self.assertIsNone(self.fake.kconfig.get(self._plugin_key))
        self.assertIsNone(self.fake.kconfig[("kwinrc", ("Script-plasmafusion-presentation",), "Active")])
        for key in ("excludeApps", "enabledPluginByUs", "loadedScriptByUs"):
            self.assertFalse(self._state()["applied"].get(key), key)

    def test_list_update_without_a_session_reports_a_failed_reload(self):
        self.fake.kconfig[self._plugin_key] = "true"
        self.fake.script_loaded = True
        self._failing(self._reconfigure_call)
        code, result = self._run_cli(["update-apps", "--excluded-apps", "editor"])
        self.assertEqual(code, 0)
        self.assertFalse(result["active"])
        self.assertIn("KWin may not have reloaded the excluded apps list.", result["warnings"])
        self.assertFalse((self.cfg_dir / "plasmafusion-presentation-state.json").exists())

    def test_retry_keeps_a_newer_list_for_presentations_own_exclusions(self):
        original = self._failing(lambda argv: self._list_write(argv) and "editor" in argv)
        self.assertEqual(self._run_cli(["enter", "--excluded-apps", "editor"])[1]["failedEnterSteps"], ["excludeApps"])
        self.fake.run = original
        self.fake.kconfig[self._list_key] = "slides"
        _, retried = self._run_cli(["retry", "--session", self._state()["session"]])
        self.assertEqual(self.fake.kconfig[self._list_key], "slides")
        self.assertEqual(retried.get("failedEnterSteps", []), [])
        self.assertTrue(self.fake.script_loaded)
        self.assertEqual(self.fake.kconfig[("kwinrc", ("Script-plasmafusion-presentation",), "Active")], "true")

    def test_an_absent_and_an_empty_list_are_different_lists(self):
        for before, after in ((None, ""), ("", None)):
            with self.subTest(before=before, after=after):
                self.fake.kconfig[self._list_key] = before
                original = self._user_script_with_unsaved_list()
                self.fake.run = original
                self.assertEqual(self._state()["applied"]["pendingExcludedAppsOver"],
                                 "absent" if before is None else EMPTY_DIGEST)
                self.fake.kconfig[self._list_key] = after
                _, retried = self._run_cli(["retry", "--session", self._state()["session"]])
                self.assertEqual(self.fake.kconfig[self._list_key], after)
                self.assertNotIn("pendingExcludedApps", self._state()["applied"])
                self.assertTrue(any("dropped" in warning for warning in retried["warnings"]))
                self.assertEqual(self._run_cli(["exit"])[0], 0)

    def test_unsaved_list_over_an_unreadable_list_is_never_written_later(self):
        session = self._session_next_to_users_script()
        original = self._failing(lambda argv: self._list_write(argv) or self._list_read(argv))
        self.assertEqual(self._run_cli(["enter", "--excluded-apps", "editor"])[1]["failedEnterSteps"], ["excludeApps"])
        self.assertIsNone(self._state()["applied"]["pendingExcludedAppsOver"])
        self.fake.run = original
        self.fake.calls.clear()
        _, retried = self._run_cli(["retry", "--session", session])
        self.assertEqual(self._list_writes(), [])
        self.assertIsNone(self.fake.kconfig.get(self._list_key))
        self.assertEqual(retried.get("failedEnterSteps", []), [])
        self.assertTrue(any("dropped" in warning for warning in retried["warnings"]))
        self.assertNotIn("editor", json.dumps(retried))

    def test_unreadable_list_keeps_an_unsaved_one_pending_without_writing(self):
        original = self._user_script_with_unsaved_list()
        session = self._state()["session"]
        self.fake.run = original
        self._failing(self._list_read)
        self.fake.calls.clear()
        _, retried = self._run_cli(["retry", "--session", session])
        self.assertEqual(retried["failedEnterSteps"], ["excludeApps"])
        self.assertEqual(self._list_writes(), [])
        self.assertEqual(self._state()["applied"]["pendingExcludedApps"], "editor")
        self.fake.run = original
        _, retried = self._run_cli(["retry", "--session", session])
        self.assertEqual(self.fake.kconfig[self._list_key], "editor")
        self.assertEqual(retried.get("failedEnterSteps", []), [])

    def test_a_write_reported_as_failed_that_saved_the_list_counts_as_saved(self):
        session = self._session_next_to_users_script()
        original = self.fake.run

        def saved_but_failed(argv, timeout=5.0, unreadable=False):
            if unreadable and self._list_read(argv):
                return subprocess.CompletedProcess(argv, 1, "", "unavailable")
            result = original(argv, timeout=timeout)
            if self._list_write(argv):
                return subprocess.CompletedProcess(argv, 1, "", "reported failure")
            return result

        self.fake.run = saved_but_failed
        _, entered = self._run_cli(["enter", "--excluded-apps", "editor"])
        self.assertEqual(entered.get("failedEnterSteps", []), [])
        self.assertNotIn("pendingExcludedApps", self._state()["applied"])
        # When the check after the write fails too, the retry finds the list saved and writes nothing.
        self.fake.run = lambda argv, timeout=5.0: saved_but_failed(argv, timeout, unreadable=True)
        self.assertEqual(self._run_cli(["enter", "--excluded-apps", "notes"])[1]["failedEnterSteps"], ["excludeApps"])
        self.fake.run = original
        self.fake.calls.clear()
        _, retried = self._run_cli(["retry", "--session", session])
        self.assertEqual(self._list_writes(), [])
        self.assertEqual(self.fake.kconfig[self._list_key], "notes")
        self.assertEqual(retried.get("failedEnterSteps", []), [])
        self.assertFalse(any("dropped" in warning for warning in retried["warnings"]))

    def _failing_list_writes(self, change_to=None):
        """Fail list writes from now on, optionally while KWin saves another list meanwhile."""
        original = self.fake.run

        def run(argv, timeout=5.0):
            if self._list_write(argv):
                if change_to is not None:
                    self.fake.kconfig[self._list_key] = change_to
                return subprocess.CompletedProcess(argv, 1, "", "failed write")
            return original(argv, timeout=timeout)

        self.fake.run = run
        return original

    def test_list_saved_in_kwin_during_a_failed_save_is_kept(self):
        session = self._session_next_to_users_script()
        self.fake.kconfig[self._list_key] = "original"
        original = self._failing_list_writes(change_to="newer")
        self.assertEqual(self._run_cli(["enter", "--excluded-apps", "editor"])[1]["failedEnterSteps"], ["excludeApps"])
        self.assertEqual(self._state()["applied"]["pendingExcludedAppsOver"], ORIGINAL_DIGEST)
        self.fake.run = original
        _, retried = self._run_cli(["retry", "--session", session])
        self.assertEqual(self.fake.kconfig[self._list_key], "newer")
        self.assertEqual(retried.get("failedEnterSteps", []), [])
        self.assertTrue(any("dropped" in warning for warning in retried["warnings"]))

    def test_failed_replays_keep_the_list_they_were_to_replace(self):
        session = self._session_next_to_users_script()
        self.fake.kconfig[self._list_key] = "original"
        original = self._failing_list_writes()
        self.assertEqual(self._run_cli(["enter", "--excluded-apps", "editor"])[1]["failedEnterSteps"], ["excludeApps"])
        self.assertEqual(self._run_cli(["retry", "--session", session])[1]["failedEnterSteps"], ["excludeApps"])
        self.assertEqual(self._state()["applied"]["pendingExcludedAppsOver"], ORIGINAL_DIGEST)
        self.fake.run = original
        self._failing_list_writes(change_to="newer")
        self.assertEqual(self._run_cli(["retry", "--session", session])[1]["failedEnterSteps"], ["excludeApps"])
        self.assertEqual(self._state()["applied"]["pendingExcludedAppsOver"], ORIGINAL_DIGEST)
        self.fake.run = original
        self._run_cli(["retry", "--session", session])
        self.assertEqual(self.fake.kconfig[self._list_key], "newer")
        self.assertNotIn("pendingExcludedApps", self._state()["applied"])

    def test_unreadable_check_after_a_failed_save_keeps_the_known_baseline(self):
        session = self._session_next_to_users_script()
        self.fake.kconfig[self._list_key] = "original"
        original = self.fake.run
        attempted = []

        def run(argv, timeout=5.0):
            if self._list_write(argv):
                attempted.append(argv)
                return subprocess.CompletedProcess(argv, 1, "", "failed write")
            if attempted and self._list_read(argv):
                return subprocess.CompletedProcess(argv, 1, "", "unavailable")
            return original(argv, timeout=timeout)

        self.fake.run = run
        self.assertEqual(self._run_cli(["enter", "--excluded-apps", "editor"])[1]["failedEnterSteps"], ["excludeApps"])
        self.assertEqual(self._state()["applied"]["pendingExcludedAppsOver"], ORIGINAL_DIGEST)
        self.fake.run = original
        _, retried = self._run_cli(["retry", "--session", session])
        self.assertEqual(self.fake.kconfig[self._list_key], "editor")
        self.assertEqual(retried.get("failedEnterSteps", []), [])

    def test_a_literal_unset_marker_saved_in_kwin_is_kept(self):
        session = self._session_next_to_users_script()
        original = self._failing_list_writes()
        self.assertEqual(self._run_cli(["enter", "--excluded-apps", "editor"])[1]["failedEnterSteps"], ["excludeApps"])
        self.fake.run = original
        self.fake.kconfig[self._list_key] = "__PF_UNSET__"  # a valid list token, saved in KWin
        _, retried = self._run_cli(["retry", "--session", session])
        self.assertEqual(self.fake.kconfig[self._list_key], "__PF_UNSET__")
        self.assertTrue(any("dropped" in warning for warning in retried["warnings"]))

    def test_a_long_list_saved_in_kwin_keeps_the_snapshot_readable(self):
        session = self._session_next_to_users_script()
        self.fake.kconfig[self._list_key] = "\u00e9" * 50000  # not limited like lists passed to the helper
        longest = "a" * 512  # the longest list the helper accepts
        original = self._failing_list_writes()
        self.assertEqual(self._run_cli(["enter", "--excluded-apps", longest])[1]["failedEnterSteps"], ["excludeApps"])
        self.fake.run = original
        snapshot = self.cfg_dir / "plasmafusion-presentation-state.json"
        self.assertLessEqual(snapshot.stat().st_size, 65536)
        self.assertEqual(self._run_cli(["status"])[0], 0)
        _, retried = self._run_cli(["retry", "--session", session])
        self.assertEqual(self.fake.kconfig[self._list_key], longest, "an unchanged long list stays replaceable")
        self.assertEqual(retried.get("failedEnterSteps", []), [])
        self.assertEqual(self._run_cli(["exit"])[0], 0)

    def test_exit_stopped_after_its_checkpoint_failed_offers_no_activation_retry(self):
        session = self._session_with_failed_icons()["session"]
        self._exit_stopped_with_every_save_failing()
        _, status = self._run_cli(["status"])
        self.assertFalse(status.get("canRetry", False), "the user was turning Presentation off")
        self.fake.calls.clear()
        self._run_cli(["retry", "--session", session])
        self._run_cli(["enter"])
        self.assertEqual(self._privacy_calls(), [])
        code, exited = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertFalse(exited["active"])
        self.assertIsNone(self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")])

    def test_exit_in_another_environment_still_revokes_retry(self):
        """A profile restore or another shell can exit without the runtime directory enter had."""
        runtime = Path(self.tmp.name) / "runtime"
        runtime.mkdir(mode=0o700)
        self.env_extra["XDG_RUNTIME_DIR"] = str(runtime)
        session = self._session_with_failed_icons()["session"]
        self.env_extra.clear()
        self._exit_stopped_with_every_save_failing()
        self.env_extra["XDG_RUNTIME_DIR"] = str(runtime)
        self.assertFalse(self._run_cli(["status"])[1].get("canRetry", False))
        self.fake.calls.clear()
        self._run_cli(["retry", "--session", session])
        self.assertEqual(self._privacy_calls(), [])

    def _exit_stopped_with_every_save_failing(self):
        """Exit with no room for the snapshot, stopping at Do Not Disturb."""
        real_save = self.mod.save_state_atomic

        def full_disk(path, payload):
            raise OSError(28, "No space left on device")

        self.mod.save_state_atomic = full_disk
        self.fake.fail_on_call = self._dnd_write
        try:
            with self.assertRaises(RuntimeError):
                self._run_cli(["exit"])
        finally:
            self.mod.save_state_atomic = real_save
            self.fake.fail_on_call = None

    def _marker(self, session):
        return self.cfg_dir / f"plasmafusion-presentation-{session}.retry"

    def _session_with_failed_icons(self):
        original = self._failing(self._icons_call)
        _, entered = self._run_cli(["enter"])
        self.fake.run = original
        self.assertEqual(entered["failedEnterSteps"], ["hideIcons"])
        return entered

    def test_retry_marker_sits_beside_the_snapshot(self):
        """Every later exit for this snapshot finds it there, whatever runtime directory it has."""
        runtime = Path(self.tmp.name) / "runtime"
        runtime.mkdir(mode=0o700)
        self.env_extra["XDG_RUNTIME_DIR"] = str(runtime)
        entered = self._session_with_failed_icons()
        marker = self._marker(entered["session"])
        self.assertTrue(entered["canRetry"])
        self.assertEqual(stat.S_IMODE(marker.lstat().st_mode), 0o600)
        self.assertEqual(marker.lstat().st_size, 0)
        self.assertEqual(list(runtime.iterdir()), [])
        self.assertEqual(self._run_cli(["exit"])[0], 0)
        self.assertFalse(marker.exists())

    def test_session_without_its_marker_can_only_be_turned_off(self):
        session = self._session_with_failed_icons()["session"]
        self._marker(session).unlink()
        snapshot = self._state()
        _, status = self._run_cli(["status"])
        self.assertTrue(status["partial"])
        self.assertFalse(status.get("canRetry", False))
        self.fake.calls.clear()
        self.assertTrue(self._run_cli(["retry", "--session", session])[1]["retrySkipped"])
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        code, refused = self._run_cli(["enter", "--excluded-apps", "editor"])
        self.assertEqual(code, 1)
        self.assertEqual(refused["error"], "retry_unavailable")
        self.assertIn("The list of excluded apps was not saved.", refused["warnings"])
        self.assertEqual(self._privacy_calls(), [])
        self.assertEqual(self._list_writes(), [])
        self.assertEqual(self._state(), snapshot)
        code, exited = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertFalse(exited["active"])
        self.assertIsNone(self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")])

    def test_session_whose_marker_cannot_be_created_offers_no_retry(self):
        real = self.mod.secrets
        self.mod.secrets = types.SimpleNamespace(token_hex=lambda n: "0123456789abcdef" if n == 8 else real.token_hex(n))
        self._marker("0123456789abcdef").mkdir()  # takes the marker's place
        entered = self._session_with_failed_icons()
        self.assertEqual(entered["session"], "0123456789abcdef")
        self.assertTrue(entered["active"])
        self.assertFalse(entered.get("canRetry", False))
        self.fake.calls.clear()
        self._run_cli(["retry", "--session", entered["session"]])
        self.assertEqual(self._privacy_calls(), [])
        self.assertEqual(self._run_cli(["exit"])[0], 0)

    def test_only_a_regular_marker_allows_retry(self):
        target = Path(self.tmp.name) / "elsewhere"
        target.write_text("", encoding="utf-8")
        for kind in ("symlink", "directory"):
            with self.subTest(kind=kind):
                session = self._session_with_failed_icons()["session"]
                marker = self._marker(session)
                marker.unlink()
                if kind == "symlink":
                    marker.symlink_to(target)
                else:
                    marker.mkdir()
                self.assertFalse(self._run_cli(["status"])[1].get("canRetry", False))
                self.fake.calls.clear()
                self._run_cli(["retry", "--session", session])
                self.assertEqual(self._privacy_calls(), [])
                self.assertEqual(self._run_cli(["exit"])[0], 0, "turning off does not depend on the marker")
                self.assertTrue(target.exists())
                self.assertFalse(marker.is_symlink(), "exit removes a link, not what it points to")

    def test_status_reads_a_literal_unset_marker_as_a_list(self):
        self.fake.kconfig[self._list_key] = "__PF_UNSET__"
        _, status = self._run_cli(["status"])
        self.assertEqual(status["excludedApps"], "__PF_UNSET__")
        self.assertTrue(status["excludedAppsKnown"])
        self.fake.kconfig[self._list_key] = None
        self.assertIn("keepassxc", self._run_cli(["status"])[1]["excludedApps"])

    def test_failed_list_update_replaces_an_older_unsaved_list(self):
        original = self._user_script_with_unsaved_list()
        self._failing(self._list_write)
        code, failed = self._run_cli(["update-apps", "--excluded-apps", "notes"])
        self.assertEqual(code, 1)
        self.assertEqual(failed["error"], "config_write_failed")
        self.assertEqual(self._state()["applied"]["pendingExcludedApps"], "notes")
        self.assertEqual(self._state()["applied"]["failedEnterSteps"], ["excludeApps"])
        self.fake.run = original
        self.fake.calls.clear()
        _, retried = self._run_cli(["retry", "--session", self._state()["session"]])
        self.assertEqual(self.fake.kconfig[self._list_key], "notes")
        self.assertFalse(any("editor" in call for call in self._list_writes()), "the older list is never reapplied")
        self.assertEqual(retried.get("failedEnterSteps", []), [])

    def test_unsaved_list_ends_with_its_session(self):
        original = self._user_script_with_unsaved_list()
        self.fake.run = original
        self.assertEqual(self._run_cli(["exit"])[0], 0)
        self.assertEqual(self._run_cli(["enter", "--no-exclude-apps"])[0], 0)
        self.fake.calls.clear()
        self._run_cli(["retry", "--session", self._state()["session"]])
        self.assertEqual(self._list_writes(), [])
        self.assertNotEqual(self.fake.kconfig.get(self._list_key), "editor")

    def test_interrupted_restore_retry_keeps_the_recorded_steps(self):
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        original = self._failing(self._dnd_write)
        self.assertEqual(self._run_cli(["exit"])[1]["failedSteps"], ["dnd_restore"])
        self.fake.run = original
        self.fake.fail_on_call = self._dnd_write
        with self.assertRaises(RuntimeError):
            self._run_cli(["retry", "--restore", "--session", self._state()["session"]])
        self.fake.fail_on_call = None
        self.assertEqual(self._run_cli(["status"])[1]["failedSteps"], ["dnd_restore"])

    def test_exit_does_not_depend_on_its_checkpoint(self):
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        real_save = self.mod.save_state_atomic
        attempts = []

        def full_disk(path, payload):
            attempts.append(json.loads(json.dumps(payload)))
            raise OSError(28, "No space left on device")

        self.mod.save_state_atomic = full_disk
        try:
            code, exited = self._run_cli(["exit"])
        finally:
            self.mod.save_state_atomic = real_save
        self.assertEqual(code, 0)
        self.assertFalse(exited["active"])
        self.assertEqual(attempts[0]["applied"]["failedRestoreSteps"], ["exit_interrupted"])
        self.assertIsNone(self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")])
        self.assertFalse(self.fake.desktop_icons_hidden)
        self.assertFalse((self.cfg_dir / "plasmafusion-presentation-state.json").exists())

    def test_failed_reload_of_the_users_script_stays_pending(self):
        original = self._user_script_with_unsaved_list()
        self.fake.run = original
        self._failing(self._reconfigure_call)
        session = self._state()["session"]
        _, retried = self._run_cli(["retry", "--session", session])
        key = ("kwinrc", ("Script-plasmafusion-presentation",), "ExcludedApps")
        self.assertEqual(self.fake.kconfig[key], "editor")
        self.fake.run = original
        _, status = self._run_cli(["status"])
        self.assertEqual(status.get("failedEnterSteps"), ["excludeApps"], "a failed reload must not vanish")
        self.assertTrue(status["canRetry"])
        _, reloaded = self._run_cli(["retry", "--session", session])
        self.assertEqual(reloaded.get("failedEnterSteps", []), [])
        self._assert_user_script_left_alone()

    def test_retry_keeps_a_list_saved_in_kwin_after_the_failed_one(self):
        original = self._user_script_with_unsaved_list()
        self.fake.run = original
        key = ("kwinrc", ("Script-plasmafusion-presentation",), "ExcludedApps")
        self.fake.kconfig[key] = "slides"  # saved in the script's own KWin settings
        _, retried = self._run_cli(["retry", "--session", self._state()["session"]])
        self.assertEqual(self.fake.kconfig[key], "slides")
        self.assertEqual(retried.get("failedEnterSteps", []), [])
        self.assertTrue(any("dropped" in warning for warning in retried["warnings"]))
        self.assertNotIn("editor", json.dumps(retried))
        self._assert_user_script_left_alone()

    def test_interrupted_exit_is_not_offered_as_an_activation_retry(self):
        original = self._failing(self._icons_call)
        self.assertEqual(self._run_cli(["enter"])[1]["failedEnterSteps"], ["hideIcons"])
        self.fake.run = original
        session = self._state()["session"]
        self.fake.fail_on_call = self._dnd_write
        with self.assertRaises(RuntimeError):
            self._run_cli(["exit"])
        self.fake.fail_on_call = None
        _, status = self._run_cli(["status"])
        self.assertTrue(status["active"])
        self.assertFalse(status.get("canRetry", False), "the user was turning Presentation off")
        self.assertTrue(status["canRetryRestore"])
        self.assertEqual(status["failedSteps"], ["exit_interrupted"])
        self.fake.calls.clear()
        self._run_cli(["retry", "--session", session])
        self.assertEqual(self._privacy_calls(), [])
        code, restored = self._run_cli(["retry", "--restore", "--session", session])
        self.assertEqual(code, 0)
        self.assertFalse(restored["active"])

    def test_list_from_enter_during_an_unfinished_restore_is_refused(self):
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        original = self._failing(self._dnd_write)
        self.assertEqual(self._run_cli(["exit"])[1]["failedSteps"], ["dnd_restore"])
        self.fake.run = original
        before = self._state()
        code, result = self._run_cli(["enter", "--excluded-apps", "notes"])
        self.assertEqual(code, 1)
        self.assertEqual(result["error"], "restore_pending")
        self.assertTrue(result["active"])
        self.assertEqual(result["failedSteps"], ["dnd_restore"])
        self.assertTrue(any("not saved" in warning for warning in result["warnings"]), result["warnings"])
        self.assertNotIn("notes", json.dumps(result))
        self.assertNotEqual(self.fake.kconfig.get(self._list_key), "notes")
        self.assertEqual(self._state(), before)
        code, plain = self._run_cli(["enter"])
        self.assertEqual(code, 0, "without a list, enter still only reports the restore")
        self.assertNotIn("error", plain)

    def test_malformed_snapshot_session_is_treated_as_missing(self):
        original = self._failing(self._dnd_write)
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        self.fake.run = original
        for bad in (12345, None, "ZZZZZZZZZZZZZZZZ", "0123456789abcdef" * 4):
            with self.subTest(bad=bad):
                state = self._state()
                state["session"] = bad
                self._write_state(state)
                _, status = self._run_cli(["status"])
                self.assertNotIn("session", status)
                self.assertFalse(status.get("canRetry", False))
                self.assertTrue(self._run_cli(["retry", "--session", "0123456789abcdef"])[1]["retrySkipped"])

    def test_unreadable_app_list_is_distinct_from_unset(self):
        _, entered = self._run_cli(["enter"])
        self.assertEqual(entered["excludedApps"], self.mod.DEFAULT_EXCLUDED_APPS)
        original = self.fake.run

        def fail_list(argv, timeout=5.0):
            if "ExcludedApps" in argv and os.path.basename(argv[0]) == "kreadconfig6":
                return subprocess.CompletedProcess(argv, 1, "", "read failed")
            return original(argv, timeout=timeout)

        self.fake.run = fail_list
        _, status = self._run_cli(["status"])
        self.assertTrue(status["active"])
        self.assertFalse(status["excludedAppsKnown"])
        self.assertTrue(status["warnings"])
        self.assertNotEqual(status["excludedApps"], self.mod.DEFAULT_EXCLUDED_APPS)

    def test_live_exclusion_reload_failure_survives_refresh(self):
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        original = self.fake.run

        def fail_reload(argv, timeout=5.0):
            if "reconfigure" in argv:
                return subprocess.CompletedProcess(argv, 1, "", "unavailable")
            return original(argv, timeout=timeout)

        self.fake.run = fail_reload
        _, changed = self._run_cli(["update-apps", "--excluded-apps", "editor"])
        self.assertTrue(changed["warnings"])
        _, status = self._run_cli(["status"])
        self.assertIn("excludeApps", status["failedEnterSteps"])
        self.assertTrue(status["canRetry"])
        self.fake.run = original
        code, retried = self._run_cli(["retry"])
        self.assertEqual(code, 0)
        self.assertEqual(retried["warnings"], [])
        self.assertEqual(retried["excludedApps"], "editor")
        self.assertFalse(retried.get("partial", False))

    def test_retry_only_replays_failed_settings_and_cannot_start_presentation(self):
        original = self.fake.run

        def fail_apps(argv, timeout=5.0):
            if "ExcludedApps" in argv and os.path.basename(argv[0]) == "plasma-fusion-config-write":
                return subprocess.CompletedProcess(argv, 1, "", "write failed")
            return original(argv, timeout=timeout)

        self.fake.run = fail_apps
        code, entered = self._run_cli(["enter", "--excluded-apps", "editor", "--virtual-desktop"])
        self.assertEqual(code, 0)
        self.assertEqual(entered["failedEnterSteps"], ["excludeApps"])
        self.assertTrue(entered["canRetry"])
        snapshot = self.cfg_dir / "plasmafusion-presentation-state.json"
        previous = json.loads(snapshot.read_text())["previous"]
        self.assertTrue(self._run_cli(["retry"])[1]["canRetry"])
        self.fake.run = original
        self.fake.calls.clear()
        code, retried = self._run_cli(["retry"])
        self.assertEqual(code, 0)
        self.assertTrue(retried["active"])
        self.assertEqual(retried["excludedApps"], "editor")
        self.assertFalse(retried.get("partial", False))
        self.assertFalse(retried.get("canRetry", False))
        self.assertEqual(json.loads(snapshot.read_text())["previous"], previous)
        self.assertFalse(any("evaluateScript" in call or "createDesktop" in call for call in self.fake.calls))
        self.assertEqual(self._run_cli(["exit"])[0], 0)
        code, stale = self._run_cli(["retry"])
        self.assertEqual(code, 0)
        self.assertFalse(stale["active"])
        self.assertFalse(snapshot.exists())

    def test_restore_retry_does_not_exit_a_new_session(self):
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        original = self.fake.run

        def fail_icons(argv, timeout=5.0):
            if "evaluateScript" in argv:
                return subprocess.CompletedProcess(argv, 1, "", "unavailable")
            return original(argv, timeout=timeout)

        self.fake.run = fail_icons
        self.assertEqual(self._run_cli(["exit"])[1]["failedSteps"], ["desktop_show_icons"])
        self.fake.run = original
        code, restored = self._run_cli(["retry", "--restore"])
        self.assertEqual(code, 0)
        self.assertFalse(restored["active"])
        self.assertFalse(self.fake.desktop_icons_hidden)
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        code, current = self._run_cli(["retry", "--restore"])
        self.assertEqual(code, 0)
        self.assertTrue(current["active"])
        self.assertTrue(self.fake.desktop_icons_hidden)

    def test_kwin_plugin_enabled_save_restore_and_false_roundtrip(self):
        # 1. Previously absent [Plugins] plasmafusion-presentationEnabled: enter enables + reconfigures,
        # exit deletes key + reconfigures to unload cleanly.
        code, ent = self._run_cli(["enter"])
        self.assertEqual(code, 0)
        self.assertEqual(self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")], "true")
        self.assertTrue(ent["kwinScriptLoaded"])
        self.assertEqual(ent["warnings"], [])
        self.assertGreaterEqual(self.fake.reconfigure_count, 1)

        code, ex = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertIsNone(self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")])
        self.assertFalse(self.fake.script_loaded)
        self.assertFalse(ex["kwinScriptLoaded"])

        # 2. Previously explicit false: enter enables + reconfigures, exit restores "false" + reconfigures.
        self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")] = "false"
        code, ent2 = self._run_cli(["enter"])
        self.assertEqual(code, 0)
        self.assertEqual(self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")], "true")
        self.assertTrue(ent2["kwinScriptLoaded"])

        code, ex2 = self._run_cli(["exit"])
        self.assertEqual(code, 0)
        self.assertEqual(self.fake.kconfig[("kwinrc", ("Plugins",), "plasmafusion-presentationEnabled")], "false")
        self.assertFalse(self.fake.script_loaded)
        self.assertFalse(ex2["kwinScriptLoaded"])

    def test_warns_when_kwin_script_fails_to_load_after_reconfigure(self):
        self.fake.simulate_script_load_failure = True
        code, ent = self._run_cli(["enter"])
        self.assertEqual(code, 0)
        self.assertFalse(ent["kwinScriptLoaded"])
        self.assertTrue(
            any("plasmafusion-presentation" in w for w in ent["warnings"]),
            f"expected warning when KWin script fails to load, got {ent['warnings']!r}",
        )

    def test_async_kwin_reconfigure_polls_until_script_transitions(self):
        # Mirror live KWin 6.8.4 (~200 ms async reconfigureTimer): first 2 probes see stale state.
        self.fake.delayed_script_probes = 2
        code, ent = self._run_cli(["enter"])
        self.assertEqual(code, 0)
        self.assertTrue(ent["kwinScriptLoaded"], "enter must poll until KWin script loads")
        self.assertEqual(ent["warnings"], [], "delayed async reconfigure must not emit spurious warning")

        self.fake.delayed_script_probes = 2
        code_ex, ex = self._run_cli(["exit"])
        self.assertEqual(code_ex, 0)
        self.assertFalse(ex["kwinScriptLoaded"], "exit must poll until KWin script unloads")
        self.assertEqual(ex["warnings"], [])

    def test_kread_failure_aborts_before_mutating_and_status_warns_if_unloaded(self):
        orig_run = self.fake.run
        self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")] = "true"

        def fail_kread(argv, timeout=5.0):
            if os.path.basename(argv[0]) == "kreadconfig6":
                return subprocess.CompletedProcess(argv, 127, "", "kreadconfig6 not found")
            return orig_run(argv, timeout=timeout)

        self.fake.run = fail_kread
        code, err = self._run_cli(["enter"])
        self.assertNotEqual(code, 0)
        self.assertEqual(err.get("error"), "kread_failed")
        self.assertEqual(self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")], "true")

        # Restore kread, enter cleanly, then simulate login gate unloading script while state stays active.
        self.fake.run = orig_run
        self.assertEqual(self._run_cli(["enter"])[0], 0)
        self.fake.script_loaded = False
        code_st, st = self._run_cli(["status"])
        self.assertEqual(code_st, 0)
        self.assertTrue(st["active"])
        self.assertFalse(st["kwinScriptLoaded"])
        self.assertTrue(any("plasmafusion-presentation" in w for w in st["warnings"]))

    def test_update_apps_empty_list_and_flock_serialization(self):
        import fcntl
        import threading

        # update-apps writes empty list cleanly without activating Presentation mode.
        code, upd = self._run_cli(["update-apps", "--excluded-apps", ""])
        self.assertEqual(code, 0)
        self.assertFalse(upd["active"])
        self.assertEqual(upd["excludedApps"], "", "explicit empty ExcludedApps must not snap back to default")
        self.assertEqual(self.fake.kconfig[("kwinrc", ("Script-plasmafusion-presentation",), "ExcludedApps")], "")

        # Status also preserves explicit empty ExcludedApps.
        code_st, st = self._run_cli(["status"])
        self.assertEqual(code_st, 0)
        self.assertEqual(st["excludedApps"], "")

        # Partial activation failure (e.g. plasmashell unavailable) persists warnings in status
        # until the failed step succeeds on retry or Presentation mode exits.
        orig_run = self.fake.run

        def fail_icons(argv, timeout=5.0):
            if "evaluateScript" in argv:
                return subprocess.CompletedProcess(argv, 1, "", "plasmashell unavailable")
            return orig_run(argv, timeout=timeout)

        self.fake.run = fail_icons
        code_p, ent_p = self._run_cli(["enter"])
        self.assertEqual(code_p, 0)
        self.assertTrue(ent_p.get("partial"))
        self.assertIn("hideIcons", ent_p.get("failedEnterSteps", []))
        self.assertFalse(self.fake.desktop_icons_hidden)

        code_ps, st_p = self._run_cli(["status"])
        self.assertEqual(code_ps, 0)
        self.assertTrue(st_p.get("partial"))
        self.assertIn("hideIcons", st_p.get("failedEnterSteps", []))
        self.assertTrue(any("hideIcons" in w for w in st_p.get("warnings", [])),
                        "status must surface persisted failedEnterSteps in warnings")

        self.fake.run = orig_run
        code_r, ent_r = self._run_cli(["enter"])
        self.assertEqual(code_r, 0)
        self.assertFalse(ent_r.get("partial", False))
        self.assertTrue(self.fake.desktop_icons_hidden, "subsequent enter must retry failed hideIcons step")
        code_cs, st_c = self._run_cli(["status"])
        self.assertEqual(code_cs, 0)
        self.assertFalse(st_c.get("partial", False))
        self.assertEqual(st_c.get("warnings"), [])
        self.assertEqual(self._run_cli(["exit"])[0], 0)

        # Failed virtualDesktop creation is retried on re-enter rather than silently cleared.
        def fail_create_vd(argv, timeout=5.0):
            if "createDesktop" in argv:
                return subprocess.CompletedProcess(argv, 1, "", "kwin createDesktop failed")
            return orig_run(argv, timeout=timeout)

        self.fake.run = fail_create_vd
        code_vd1, ent_vd1 = self._run_cli(["enter", "--virtual-desktop"])
        self.assertEqual(code_vd1, 0)
        self.assertTrue(ent_vd1.get("partial"))
        self.assertIn("virtualDesktop", ent_vd1.get("failedEnterSteps", []))
        self.assertEqual(ent_vd1.get("virtualDesktopId"), "")
        self.fake.run = orig_run
        code_vd2, ent_vd2 = self._run_cli(["enter", "--virtual-desktop"])
        self.assertEqual(code_vd2, 0)
        self.assertFalse(ent_vd2.get("partial", False))
        self.assertTrue(ent_vd2.get("virtualDesktopId"), "re-enter must retry failed virtualDesktop creation")
        self.assertEqual(self._run_cli(["exit"])[0], 0)

        # Temporary virtual desktop ID is checkpointed to state BEFORE set-property current runs,
        # so an interruption during desktop switch still lets exit remove the created desktop.
        state_path = self.cfg_dir / "plasmafusion-presentation-state.json"

        def abort_on_switch(argv, timeout=5.0):
            if "set-property" in argv and "current" in argv:
                saved = json.loads(state_path.read_text(encoding="utf-8"))
                self.assertTrue(
                    saved["applied"]["createdDesktopId"],
                    "createdDesktopId must be persisted before switching desktops",
                )
                raise RuntimeError("simulated interruption during desktop switch")
            return orig_run(argv, timeout=timeout)

        self.fake.run = abort_on_switch
        with self.assertRaises(RuntimeError):
            self._run_cli(["enter", "--virtual-desktop"])
        self.fake.run = orig_run
        created_before_exit = json.loads(state_path.read_text(encoding="utf-8"))["applied"]["createdDesktopId"]
        self.assertTrue(created_before_exit)
        self.assertTrue(any(d[1] == created_before_exit for d in self.fake.desktops))
        code_ex, _ = self._run_cli(["exit"])
        self.assertEqual(code_ex, 0)
        self.assertFalse(any(d[1] == created_before_exit for d in self.fake.desktops),
                         "exit must remove temporary desktop persisted before interrupted switch")

        # 1. Failed ExcludedApps write retains pendingExcludedApps so a plain retry enter applies it.
        # Reads still work, so the retry knows the list it replaces (see the unreadable-list tests).
        def fail_excluded_apps_write(argv, timeout=5.0):
            if "ExcludedApps" in argv and os.path.basename(argv[0]) == "plasma-fusion-config-write":
                return subprocess.CompletedProcess(argv, 1, "", "write failed")
            return orig_run(argv, timeout=timeout)

        self.fake.run = fail_excluded_apps_write
        code_ea1, ent_ea1 = self._run_cli(["enter", "--excluded-apps", "my-sensitive-app,keepassxc"])
        self.assertEqual(code_ea1, 0)
        self.assertTrue(ent_ea1.get("partial"))
        self.assertIn("excludeApps", ent_ea1.get("failedEnterSteps", []))
        saved_ea = json.loads(state_path.read_text(encoding="utf-8"))
        self.assertEqual(saved_ea["applied"].get("pendingExcludedApps"), "my-sensitive-app,keepassxc")
        self.fake.run = orig_run
        code_ea2, ent_ea2 = self._run_cli(["enter"])
        self.assertEqual(code_ea2, 0)
        self.assertFalse(ent_ea2.get("partial", False))
        self.assertEqual(
            self.fake.kconfig.get(("kwinrc", ("Script-plasmafusion-presentation",), "ExcludedApps")),
            "my-sensitive-app,keepassxc",
            "plain retry enter must persist pending ExcludedApps before clearing failure",
        )
        saved_ea2 = json.loads(state_path.read_text(encoding="utf-8"))
        self.assertNotIn("pendingExcludedApps", saved_ea2["applied"])
        self.assertEqual(self._run_cli(["exit"])[0], 0)

        # 1b. A successful update-apps supersedes stale pendingExcludedApps so plain retry enter
        #     cannot overwrite the newer list with the obsolete failed request.
        self.fake.run = fail_excluded_apps_write
        self.assertEqual(self._run_cli(["enter", "--excluded-apps", "old-sensitive-app"])[0], 0)
        self.fake.run = orig_run
        code_upd, _ = self._run_cli(["update-apps", "--excluded-apps", "new-sensitive-app"])
        self.assertEqual(code_upd, 0)
        code_retry_after_upd, ent_after_upd = self._run_cli(["enter"])
        self.assertEqual(code_retry_after_upd, 0)
        self.assertFalse(ent_after_upd.get("partial", False))
        self.assertEqual(
            self.fake.kconfig.get(("kwinrc", ("Script-plasmafusion-presentation",), "ExcludedApps")),
            "new-sensitive-app",
            "update-apps must clear superseded pendingExcludedApps before activation retries",
        )
        self.assertEqual(self._run_cli(["exit"])[0], 0)

        # 2. Failed set_current_desktop keeps createdDesktopId for cleanup, records failedEnterSteps,
        #    and plain retry enter switches to that existing desktop without creating a duplicate.
        def fail_switch_desktop(argv, timeout=5.0):
            if "set-property" in argv and "current" in argv:
                return subprocess.CompletedProcess(argv, 1, "", "switch denied")
            return orig_run(argv, timeout=timeout)

        self.fake.run = fail_switch_desktop
        code_sw1, ent_sw1 = self._run_cli(["enter", "--virtual-desktop"])
        self.assertEqual(code_sw1, 0)
        self.assertTrue(ent_sw1.get("partial"))
        self.assertIn("virtualDesktop", ent_sw1.get("failedEnterSteps", []))
        created_sw = ent_sw1.get("virtualDesktopId", "")
        self.assertTrue(created_sw, "createdDesktopId must be retained even when switch fails")
        self.assertNotEqual(self.fake.current_desktop, created_sw)
        _, st_sw = self._run_cli(["status"])
        self.assertTrue(st_sw.get("partial"))
        self.assertIn("virtualDesktop", st_sw.get("failedEnterSteps", []))
        count_before_retry = len(self.fake.desktops)
        self.fake.run = orig_run
        code_sw2, ent_sw2 = self._run_cli(["enter"])
        self.assertEqual(code_sw2, 0)
        self.assertFalse(ent_sw2.get("partial", False))
        self.assertEqual(self.fake.current_desktop, created_sw, "retry enter must switch to existing Presentation desktop")
        self.assertEqual(len(self.fake.desktops), count_before_retry, "retry must not create a duplicate desktop")
        self.assertEqual(self._run_cli(["exit"])[0], 0)

        # 3. Failed isEffectLoaded probe must NOT claim ownership or unload pre-existing user effects on exit.
        self.fake.effects_loaded["mouseclick"] = True

        def fail_mc_probe(argv, timeout=5.0):
            if "isEffectLoaded" in argv and "mouseclick" in argv:
                return subprocess.CompletedProcess(argv, 1, "", "probe timeout")
            return orig_run(argv, timeout=timeout)

        self.fake.run = fail_mc_probe
        code_ef, ent_ef = self._run_cli(["enter"])
        self.assertEqual(code_ef, 0)
        self.assertTrue(any("mouseclick" in w for w in ent_ef.get("warnings", [])), ent_ef)
        saved_ef = json.loads(state_path.read_text(encoding="utf-8"))
        self.assertFalse(saved_ef["applied"].get("loadedMouseclickByUs"))
        self.fake.run = orig_run
        self.assertEqual(self._run_cli(["exit"])[0], 0)
        self.assertTrue(
            self.fake.effects_loaded["mouseclick"],
            "exit must not unload pre-existing effect when probe failed",
        )
        self.fake.effects_loaded["mouseclick"] = False

        # 4. Failed baseline desktop probe must NOT claim or delete a user's existing "Presentation" desktop.
        user_pres_id = "user-existing-pres-id"
        self.fake.desktops.append([len(self.fake.desktops), user_pres_id, "Presentation"])
        try:
            def fail_desktops_probe(argv, timeout=5.0):
                if "get-property" in argv and "desktops" in argv:
                    return subprocess.CompletedProcess(argv, 1, "", "probe failed")
                return orig_run(argv, timeout=timeout)

            self.fake.run = fail_desktops_probe
            code_bp1, ent_bp1 = self._run_cli(["enter", "--virtual-desktop"])
            self.assertEqual(code_bp1, 0)
            self.assertTrue(ent_bp1.get("partial"))
            self.assertIn("virtualDesktop", ent_bp1.get("failedEnterSteps", []))
            self.assertEqual(ent_bp1.get("virtualDesktopId"), "")
            self.fake.run = orig_run
            code_bp2, ent_bp2 = self._run_cli(["enter"])
            self.assertEqual(code_bp2, 0)
            self.assertFalse(ent_bp2.get("partial", False))
            new_pres_id = ent_bp2.get("virtualDesktopId", "")
            self.assertTrue(new_pres_id and new_pres_id != user_pres_id)
            self.assertEqual(self._run_cli(["exit"])[0], 0)
            remaining_ids = [d[1] for d in self.fake.desktops]
            self.assertIn(user_pres_id, remaining_ids, "user's pre-existing Presentation desktop must remain intact")
            self.assertNotIn(new_pres_id, remaining_ids, "temporary Presentation desktop must be removed on exit")
        finally:
            self.fake.desktops = [d for d in self.fake.desktops if d[1] != user_pres_id]

        # Process-wide flock serializes overlapping mutations and refuses symlink locks.
        lock_path = self.cfg_dir / "plasmafusion-presentation.lock"
        fd = os.open(str(lock_path), os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        fcntl.flock(fd, fcntl.LOCK_EX)
        result_box = []

        def run_enter():
            result_box.append(self._run_cli(["enter"]))

        th = threading.Thread(target=run_enter)
        th.start()
        import time as _time
        _time.sleep(0.1)
        self.assertTrue(th.is_alive(), "enter must block while presentation lock is held")
        fcntl.flock(fd, fcntl.LOCK_UN)
        os.close(fd)
        th.join(timeout=5.0)
        self.assertFalse(th.is_alive())
        self.assertEqual(result_box[0][0], 0)
        self.assertEqual(self._run_cli(["exit"])[0], 0)

        # Symlink lock file refused cleanly.
        lock_path.unlink()
        decoy = Path(self.tmp.name) / "decoy.lock"
        decoy.write_text("", encoding="utf-8")
        lock_path.symlink_to(decoy)
        code_sym, err_sym = self._run_cli(["enter"])
        self.assertNotEqual(code_sym, 0)
        self.assertEqual(err_sym.get("error"), "symlink_refused")
        lock_path.unlink()

    def test_cli_help_entrypoint(self):
        res = subprocess.run(
            [sys.executable, "-B", str(HELPER_PATH), "--help"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        self.assertEqual(res.returncode, 0)
        self.assertIn("plasma-fusion-presentation", res.stdout)
        self.assertIn("enter", res.stdout)
        self.assertIn("exit", res.stdout)
        self.assertIn("toggle", res.stdout)
        self.assertIn("status", res.stdout)


if __name__ == "__main__":
    unittest.main()
