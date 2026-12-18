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
import io
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[3]
HELPER_PATH = REPO / "packages" / "presentation" / "plasma-fusion-presentation"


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
        return file_name, tuple(groups), key, delete, positional

    def run(self, argv, timeout=5.0):
        self.calls.append(list(argv))
        if self.fail_on_call and self.fail_on_call(argv):
            raise RuntimeError("injected crash during enter")

        prog = os.path.basename(argv[0])
        if prog == "kreadconfig6":
            f, g, k, _, _ = self._parse_kconfig_args(argv[1:])
            val = self.kconfig.get((f, g, k))
            return subprocess.CompletedProcess(argv, 0, "" if val is None else f"{val}\n", "")

        if prog == "plasma-fusion-config-write":
            f, g, k, delete, pos = self._parse_kconfig_args(argv[1:])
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
                self.script_loaded = (not self.simulate_script_load_failure) and enabled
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

    def tearDown(self):
        self.tmp.cleanup()

    def _run_cli(self, argv):
        buf = io.StringIO()
        env = {"XDG_CONFIG_HOME": str(self.cfg_dir), "HOME": self.tmp.name}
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

        # Restore runner and retry exit: DND restores cleanly and state snapshot is removed.
        self.fake.run = orig_run
        code_ok, ex_ok = self._run_cli(["exit"])
        self.assertEqual(code_ok, 0)
        self.assertFalse(ex_ok["active"])
        self.assertIsNone(self.fake.kconfig[("plasmanotifyrc", ("DoNotDisturb",), "Until")])
        self.assertIsNone(self.fake.kconfig[("plasmanotifyrc", ("Notifications",), "CriticalInDndMode")])
        self.assertFalse(state_file.exists(), "state snapshot must be removed once restoration succeeds")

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
