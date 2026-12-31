#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit and integration tests for packages/workspacesets/plasma-fusion-workspace-set.

Run:
    TMPDIR=/var/tmp python3 -B packages/workspacesets/tests/workspace_sets_test.py
"""

from __future__ import annotations

import fcntl
import importlib.machinery
import importlib.util
import io
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

HELPER_PATH = Path(__file__).resolve().parent.parent / "plasma-fusion-workspace-set"


def load_helper():
    loader = importlib.machinery.SourceFileLoader("plasma_fusion_workspace_set", str(HELPER_PATH))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    sys.modules[loader.name] = mod
    loader.exec_module(mod)
    return mod


def make_executable(path: Path, body: str) -> None:
    path.write_text(body, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


class WorkspaceSetValidationTest(unittest.TestCase):
    def setUp(self) -> None:
        self.mod = load_helper()

    def test_slug_and_id_validation(self) -> None:
        self.assertEqual(self.mod.slugify_name("Coding & Docs!"), "coding-docs")
        self.assertEqual(self.mod.slugify_name("  My.Set_2  "), "my.set_2")
        self.assertTrue(self.mod.is_valid_set_id("coding"))
        self.assertTrue(self.mod.is_valid_set_id("a" * 64))
        for bad in ("", "Coding", "-bad", ".bad", "a" * 65, "a/b", "../evil", "a b", "a;id"):
            self.assertFalse(self.mod.is_valid_set_id(bad), f"must reject id {bad!r}")

    def test_name_and_screen_sanitization(self) -> None:
        self.assertEqual(self.mod.sanitize_name("  Dev\u202e\x07\x1b Set\u2066 "), "Dev Set")
        with self.assertRaises(ValueError):
            self.mod.sanitize_name("\x00\u202e\u200f   ")
        with self.assertRaises(ValueError):
            self.mod.sanitize_name("x" * 81)
        self.assertEqual(self.mod.sanitize_screen("DP-1\u202e\x07"), "DP-1")
        self.assertEqual(self.mod.sanitize_screen(""), "")
        with self.assertRaises(ValueError):
            self.mod.sanitize_screen("s" * 65)

    def test_vendor_lookup_skips_prefixes_too_long_for_a_directory(self) -> None:
        # Probing every hyphen prefix of a 100 KB saved ID took seconds per lookup.
        with tempfile.TemporaryDirectory(prefix="pf-workspacesets-names-") as tmp:
            apps = Path(tmp) / "applications"
            (apps / "vendor").mkdir(parents=True)
            (apps / "vendor" / "editor.desktop").write_text("[Desktop Entry]\n", encoding="utf-8")
            env = {"HOME": tmp, "XDG_DATA_HOME": tmp, "XDG_DATA_DIRS": tmp}
            probed: list[str] = []
            real_isdir = os.path.isdir

            def isdir(path: object) -> bool:
                probed.append(os.path.basename(path))
                return real_isdir(path)

            with mock.patch.object(os.path, "isdir", isdir):
                self.assertIsNone(self.mod.find_desktop_file("a-" * 1000 + "x.desktop", env))
                self.assertEqual(self.mod.find_desktop_file("vendor-editor.desktop", env),
                                 apps / "vendor" / "editor.desktop")
        self.assertIn("vendor", probed)
        self.assertLessEqual(max(map(len, probed)), 255)

    def test_plan_is_refused_when_kwin_reply_would_not_fit(self) -> None:
        # The helper reads the apply file back, KWin's reply included, up to 256 KiB. The reply
        # now carries MissingScreen, so a request whose older reply just fitted became unreadable
        # after KWin had applied it.
        limit = 256 * 1024
        flag = "MissingScreen=false\n"
        with tempfile.TemporaryDirectory(prefix="pf-workspacesets-reply-") as tmp:
            env = {"HOME": tmp, "XDG_CONFIG_HOME": tmp, "XDG_DATA_HOME": tmp, "XDG_DATA_DIRS": tmp}
            ini = self.mod.apply_ipc_path(env)

            def exchange(padding: int) -> tuple[dict[str, int], object]:
                ini.unlink(missing_ok=True)
                apps = [self.mod.parse_app_spec("editor.desktop@left:1:DP-1")]
                for i in range(11):
                    size = padding // 11 + int(i < padding % 11)
                    apps.append(self.mod.parse_app_spec("a" * size + f"{i}.desktop@full"))
                ws = self.mod.validate_workspace_set({"name": "Desk", "id": "desk", "apps": apps})
                seen: dict[str, int] = {}

                def kwin(name: str, _env: object) -> bool:
                    # Adds the bytes the placement script's QSettings writer adds.
                    request = self.mod.read_ipc_sections(ini)["Apply"]
                    legacy = f"MatchedIndices=[0]\nAckNonce={request['Nonce']}\n"
                    seen.update(request=ini.stat().st_size, payload=len(request["Payload"]), legacy=len(legacy))
                    with ini.open("a", encoding="ascii") as f:
                        f.write(flag + legacy)
                    return True

                with mock.patch.object(self.mod, "invoke_kwin_shortcut", kwin):
                    try:
                        return seen, self.mod.apply_plan_in_kwin(ws, True, env)
                    except ValueError as exc:
                        return seen, exc

            sample, result = exchange(1100)
            self.assertEqual(result, ({0}, True, False))
            # A request that fits with the older reply one byte short of the limit, but not
            # with the flag as well.
            edge_request = limit - 1 - sample["legacy"]
            self.assertGreater(edge_request + sample["legacy"] + len(flag), limit)
            refused, error = exchange(1100 + edge_request - sample["request"])
            self.assertEqual(refused, {}, "KWin was asked to apply a plan whose reply cannot be read")
            self.assertIsInstance(error, ValueError)
            self.assertIn("too large to send to KWin", str(error))
            self.assertFalse(ini.exists())
            # The largest plan the helper sends, 1 KiB short of the limit, still opens.
            padding = 1100 + limit - 1024 - sample["payload"]
            sent, result = exchange(padding)
            self.assertEqual(result, ({0}, True, False))
            self.assertEqual(sent["payload"], limit - 1024)
            self.assertLessEqual(ini.stat().st_size, limit)
        # Each padding byte adds one request byte, so the refused request was exactly edge_request.
        self.assertEqual(sent["request"] - sample["request"], padding - 1100)

    def test_desktop_id_and_app_validation(self) -> None:
        good = {
            "desktopId": "org.kde.konsole.desktop",
            "desktop": 1,
            "screen": "",
            "x": 0.0,
            "y": 0.0,
            "width": 0.5,
            "height": 1.0,
        }
        self.assertEqual(self.mod.validate_app_entry(good), good)

        for bad_id in (
            "",
            "org.kde.konsole",
            ".desktop",
            "..desktop",
            ".hidden.desktop",
            "a..b.desktop",
            "../evil.desktop",
            "sub/app.desktop",
            "sh -c id.desktop",
            "Exec=id",
        ):
            with self.assertRaises(ValueError, msg=f"must reject desktopId {bad_id!r}"):
                self.mod.validate_app_entry({**good, "desktopId": bad_id})

        for bad_desktop in (0, 26, -1, True, False, 1.5, "1"):
            with self.assertRaises(ValueError, msg=f"must reject desktop {bad_desktop!r}"):
                self.mod.validate_app_entry({**good, "desktop": bad_desktop})

        for patch in (
            {"x": -0.01},
            {"x": 1.0},
            {"y": -0.01},
            {"y": 1.0},
            {"width": 0.04},
            {"width": 1.01},
            {"height": 0.04},
            {"height": 1.01},
            {"x": 0.6, "width": 0.5},
            {"y": 0.6, "height": 0.5},
            {"x": float("nan")},
            {"width": float("inf")},
            {"x": True},
            {"Exec": "sh -c id"},
        ):
            with self.assertRaises(ValueError, msg=f"must reject patch {patch!r}"):
                self.mod.validate_app_entry({**good, **patch})

    def test_all_named_slot_presets_and_explicit_fractions(self) -> None:
        expected_presets = {
            "left": (0.0, 0.0, 0.5, 1.0),
            "right": (0.5, 0.0, 0.5, 1.0),
            "top": (0.0, 0.0, 1.0, 0.5),
            "bottom": (0.0, 0.5, 1.0, 0.5),
            "top-left": (0.0, 0.0, 0.5, 0.5),
            "top-right": (0.5, 0.0, 0.5, 0.5),
            "bottom-left": (0.0, 0.5, 0.5, 0.5),
            "bottom-right": (0.5, 0.5, 0.5, 0.5),
            "left-third": (0.0, 0.0, 1.0 / 3.0, 1.0),
            "center-third": (1.0 / 3.0, 0.0, 1.0 / 3.0, 1.0),
            "right-third": (2.0 / 3.0, 0.0, 1.0 / 3.0, 1.0),
            "left-two-thirds": (0.0, 0.0, 2.0 / 3.0, 1.0),
            "right-two-thirds": (1.0 / 3.0, 0.0, 2.0 / 3.0, 1.0),
            "full": (0.0, 0.0, 1.0, 1.0),
        }
        for preset, (ex, ey, ew, eh) in expected_presets.items():
            entry = self.mod.parse_app_spec(f"org.kde.konsole.desktop@{preset}:2")
            self.assertEqual(entry["desktopId"], "org.kde.konsole.desktop")
            self.assertEqual(entry["desktop"], 2)
            self.assertAlmostEqual(entry["x"], ex, places=4, msg=preset)
            self.assertAlmostEqual(entry["y"], ey, places=4, msg=preset)
            self.assertAlmostEqual(entry["width"], ew, places=4, msg=preset)
            self.assertAlmostEqual(entry["height"], eh, places=4, msg=preset)

        custom = self.mod.parse_app_spec("org.kde.kate.desktop@0.1,0.2,0.4,0.6:3")
        self.assertEqual(custom["desktop"], 3)
        self.assertEqual((custom["x"], custom["y"], custom["width"], custom["height"]), (0.1, 0.2, 0.4, 0.6))

        default_desk = self.mod.parse_app_spec("org.kde.dolphin.desktop@left")
        self.assertEqual(default_desk["desktop"], 1)

        for bad_spec in (
            "org.kde.konsole.desktop",
            "org.kde.konsole.desktop@unknown-slot",
            "org.kde.konsole.desktop@left:0",
            "org.kde.konsole.desktop@left:26",
            "org.kde.konsole.desktop@0.8,0,0.5,1",
            "../evil.desktop@left",
        ):
            with self.assertRaises(ValueError, msg=f"must reject spec {bad_spec!r}"):
                self.mod.parse_app_spec(bad_spec)

    def test_qsettings_ini_roundtrip(self) -> None:
        payload = json.dumps({"nonce": "abc", "apps": [{"desktopId": "org.kde.konsole.desktop", "x": 0.0, "width": 0.5}]}, separators=(",", ":"))
        encoded = self.mod.encode_qsettings_value(payload)
        self.assertTrue(encoded.startswith('"') and encoded.endswith('"'))
        self.assertEqual(self.mod.decode_qsettings_value(encoded), payload)
        self.assertEqual(self.mod.decode_qsettings_value("[0]"), "[0]")
        self.assertEqual(self.mod.decode_qsettings_value('"[0,2]"'), "[0,2]")


class WorkspaceSetCliIntegrationTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="pf-workspacesets-cli-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.home = self.root / "home"
        self.config_home = self.root / "config"
        self.data_home = self.root / "data"
        self.bin_dir = self.root / "bin"
        self.runtime_dir = self.root / "runtime"
        for d in (self.home, self.config_home, self.data_home, self.bin_dir):
            d.mkdir(parents=True, exist_ok=True)
        self.runtime_dir.mkdir(mode=0o700)
        self.env = {
            "HOME": str(self.home),
            "XDG_CONFIG_HOME": str(self.config_home),
            "XDG_DATA_HOME": str(self.data_home),
            "XDG_DATA_DIRS": str(self.data_home),
            "XDG_RUNTIME_DIR": str(self.runtime_dir),
            "PATH": f"{self.bin_dir}:/usr/bin:/bin",
            "DBUS_SESSION_BUS_ADDRESS": "unix:path=/tmp/fake-bus",
        }
        self.store_path = self.config_home / "plasmafusion-workspacesets.json"
        self.apply_ipc_path = self.config_home / "plasmafusion-workspacesets-apply.ini"
        self.capture_ipc_path = self.config_home / "plasmafusion-workspacesets-capture.ini"

    def run_cli(self, *args: str, env_override: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
        env = dict(self.env)
        if env_override:
            env.update(env_override)
        return subprocess.run(
            [str(HELPER_PATH), *args],
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=15,
            check=False,
        )

    def test_help_and_unknown_flags(self) -> None:
        for cmd in (("--help",), ("-h",), ("list", "--help"), ("show", "--help"), ("save", "--help"), ("open", "--help"),
                    ("review", "--help"), ("retry", "--help"), ("remove", "--help")):
            res = self.run_cli(*cmd)
            self.assertEqual(res.returncode, 0, f"{cmd} failed: {res.stderr}")
            self.assertTrue(res.stdout.strip(), f"{cmd} must print help to stdout")

        for bad in (
            ("--bogus",),
            ("--help", "--bogus"),
            ("--bogus", "--help"),
            ("list", "--help", "--bogus"),
            ("list", "--he", "--bogus"),
            ("list", "--bogus"),
            ("save", "Abbrev", "--de"),
            ("show", "coding", "--bogus"),
            ("open", "coding", "--bogus"),
            ("review", "coding", "--bogus"),
            ("review", "coding", "--new"),
            ("retry", "coding", "--bogus"),
            ("retry", "coding", "--reuse"),
            ("remove", "coding", "--bogus"),
        ):
            res = self.run_cli(*bad)
            self.assertEqual(res.returncode, 2, f"{bad} expected exit 2, got {res.returncode}")
            self.assertTrue(res.stderr.strip(), f"{bad} must write error to stderr")

        res_cli_name = self.run_cli("--help", env_override={"PF_CLI_NAME": "plasma-fusion workspace-sets"})
        self.assertEqual(res_cli_name.returncode, 0, res_cli_name.stderr)
        self.assertIn("usage: plasma-fusion workspace-sets", res_cli_name.stdout)
        self.assertEqual(res_cli_name.stderr, "")

    def test_save_list_show_remove_and_desktop_entry_preserves_app_pairs(self) -> None:
        sycoca_log = self.root / "sycoca.log"
        make_executable(
            self.bin_dir / "kbuildsycoca6",
            f"#!{sys.executable}\nfrom pathlib import Path\nwith Path({str(sycoca_log)!r}).open('a') as f: f.write('ran\\n')\n",
        )
        # Existing App Pair must never be touched.
        apps_dir = self.data_home / "applications"
        apps_dir.mkdir(parents=True, exist_ok=True)
        pair_file = apps_dir / "org.plasmafusion.pair-abc123.desktop"
        pair_file.write_text("[Desktop Entry]\nType=Application\nName=Pair\n", encoding="utf-8")

        res = self.run_cli(
            "save",
            "Coding Studio",
            "--id",
            "coding",
            "--app",
            "org.kde.konsole.desktop@left-third:1",
            "--app",
            "org.kde.kate.desktop@center-third:1",
            "--app",
            "org.mozilla.firefox.desktop@right-third:2",
            "--desktop-entry",
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertTrue(self.store_path.is_file())
        self.assertEqual(stat.S_IMODE(self.store_path.stat().st_mode), 0o600)

        # Desktop entry created with expected fields and distinct filename from pair-*.desktop.
        desktop_entry = apps_dir / "org.plasmafusion.workspaceset-coding.desktop"
        self.assertTrue(desktop_entry.is_file())
        de_text = desktop_entry.read_text(encoding="utf-8")
        self.assertIn("Type=Application\n", de_text)
        self.assertIn("Name=Coding Studio\n", de_text)
        self.assertIn("Icon=preferences-desktop-virtualdesktops\n", de_text)
        self.assertIn("StartupNotify=false\n", de_text)
        self.assertIn("NoDisplay=false\n", de_text)
        self.assertIn(f'Exec="{HELPER_PATH}" open coding\n', de_text)
        self.assertTrue(pair_file.is_file(), "App Pair desktop entry must remain untouched")
        self.assertEqual(len(sycoca_log.read_text(encoding="utf-8").splitlines()), 1)

        # list --json
        res_list = self.run_cli("list", "--json")
        self.assertEqual(res_list.returncode, 0, res_list.stderr)
        listed = json.loads(res_list.stdout)
        self.assertEqual(listed["version"], 1)
        self.assertEqual(len(listed["sets"]), 1)
        self.assertEqual(listed["sets"][0]["id"], "coding")
        self.assertTrue(listed["sets"][0]["desktopEntry"])
        self.assertEqual(len(listed["sets"][0]["apps"]), 3)

        # show --json
        res_show = self.run_cli("show", "coding", "--json")
        self.assertEqual(res_show.returncode, 0, res_show.stderr)
        shown = json.loads(res_show.stdout)
        self.assertEqual(shown["name"], "Coding Studio")
        self.assertEqual(shown["apps"][2]["desktop"], 2)

        # remove
        res_rm = self.run_cli("remove", "coding")
        self.assertEqual(res_rm.returncode, 0, res_rm.stderr)
        self.assertFalse(desktop_entry.exists())
        self.assertTrue(pair_file.is_file())
        self.assertEqual(len(sycoca_log.read_text(encoding="utf-8").splitlines()), 2)
        self.assertEqual(json.loads(self.run_cli("list", "--json").stdout)["sets"], [])

    def test_store_refuses_symlinks_and_enforces_limits(self) -> None:
        # Symlink refusal on read and write.
        target = self.root / "real.json"
        target.write_text('{"version":1,"sets":[]}\n', encoding="utf-8")
        self.store_path.symlink_to(target)
        res_list = self.run_cli("list", "--json")
        self.assertNotEqual(res_list.returncode, 0)
        res_save = self.run_cli("save", "Test", "--app", "org.kde.konsole.desktop@full")
        self.assertNotEqual(res_save.returncode, 0)
        self.store_path.unlink()

        # Oversized store (> 1 MiB) refused.
        self.store_path.write_bytes(b" " * (1024 * 1024 + 16))
        self.assertNotEqual(self.run_cli("list", "--json").returncode, 0)
        self.store_path.unlink()

        # Too many apps (13) rejected.
        args = ["save", "TooManyApps"]
        for i in range(13):
            args.extend(["--app", f"app{i}.desktop@full"])
        self.assertNotEqual(self.run_cli(*args).returncode, 0)

        # Max 32 sets enforced; updating existing id at 32 succeeds; 33rd id fails.
        for i in range(32):
            res = self.run_cli("save", f"Set {i}", "--id", f"set-{i}", "--app", "org.kde.konsole.desktop@left")
            self.assertEqual(res.returncode, 0, res.stderr)
        res_update = self.run_cli("save", "Set 0 Updated", "--id", "set-0", "--app", "org.kde.kate.desktop@right")
        self.assertEqual(res_update.returncode, 0, res_update.stderr)
        res_33 = self.run_cli("save", "Set 32", "--id", "set-32", "--app", "org.kde.konsole.desktop@left")
        self.assertNotEqual(res_33.returncode, 0)

    def test_save_capture_via_kwin_ipc(self) -> None:
        bus_log = self.root / "busctl.log"
        # Installed desktop entries for resolving captured resourceClass fallback (Code -> code.desktop).
        apps_dir = self.data_home / "applications"
        apps_dir.mkdir(parents=True, exist_ok=True)
        (apps_dir / "code.desktop").write_text(
            "[Desktop Entry]\nType=Application\nName=VS Code\nStartupWMClass=Visual Studio Code\nExec=/usr/bin/true\n",
            encoding="utf-8",
        )
        # Pre-populate apply IPC file to verify capture uses its own file and never overwrites apply state.
        self.apply_ipc_path.write_text("[Apply]\nAckNonce=keep-me\n", encoding="utf-8")
        # Fake busctl simulates KWin reading [Capture] RequestNonce and writing ResponseNonce + Payload.
        make_executable(
            self.bin_dir / "busctl",
            f"""#!{sys.executable}
import json, sys
from pathlib import Path

Path({str(bus_log)!r}).write_text(json.dumps(sys.argv[1:]), encoding="utf-8")
ini = Path({str(self.capture_ipc_path)!r})
nonce = ""
for line in ini.read_text(encoding="utf-8").splitlines():
    if line.startswith("RequestNonce="):
        nonce = line.split("=", 1)[1].strip()
payload = json.dumps({{
    "apps": [
        {{"desktopId": "org.kde.konsole.desktop", "desktop": 1, "screen": "DP-1", "x": 0.0, "y": 0.0, "width": 0.5, "height": 1.0}},
        {{"desktopId": "Code.desktop", "resourceClass": "Code", "desktop": 1, "screen": "DP-1", "x": 0.5, "y": 0.0, "width": 0.5, "height": 0.5}},
        {{"desktopId": "", "resourceClass": "Visual Studio Code", "desktop": 1, "screen": "DP-1", "x": 0.5, "y": 0.5, "width": 0.5, "height": 0.5}},
    ]
}}, separators=(",", ":"))
escaped = json.dumps(payload)
ini.write_text(
    "[Capture]\\n"
    f"RequestNonce={{nonce}}\\n"
    f"ResponseNonce={{nonce}}\\n"
    f"Payload={{escaped}}\\n",
    encoding="utf-8",
)
""",
        )
        res = self.run_cli("save", "Captured Trio", "--id", "captured-trio")
        self.assertEqual(res.returncode, 0, res.stderr)
        bus_argv = json.loads(bus_log.read_text(encoding="utf-8"))
        self.assertEqual(
            bus_argv,
            [
                "--user", "call",
                "org.kde.kglobalaccel", "/component/kwin",
                "org.kde.kglobalaccel.Component", "invokeShortcut",
                "s", "Plasma Fusion: Capture Workspace Set",
            ],
        )
        shown = json.loads(self.run_cli("show", "captured-trio", "--json").stdout)
        self.assertEqual(len(shown["apps"]), 3)
        self.assertEqual(shown["apps"][0]["screen"], "DP-1")
        self.assertEqual(shown["apps"][1]["desktopId"], "code.desktop")
        self.assertEqual(shown["apps"][2]["desktopId"], "code.desktop")
        self.assertIn("AckNonce=keep-me", self.apply_ipc_path.read_text(encoding="utf-8"))

    def install_entry(self, desktop_id: str) -> None:
        apps = self.data_home / "applications"
        apps.mkdir(exist_ok=True)
        (apps / desktop_id).write_text(
            "[Desktop Entry]\nType=Application\nName=Test\nExec=example-app\n", encoding="utf-8"
        )

    def test_missing_entry_does_not_send_kstart_an_unresolvable_request(self) -> None:
        self.install_entry("editor.desktop")
        saved = self.run_cli("save", "Desk", "--app", "removed.desktop@left", "--app", "editor.desktop@right")
        self.assertEqual(saved.returncode, 0, saved.stderr)
        calls = self.root / "calls"
        make_executable(self.bin_dir / "kstart", f'#!/bin/sh\necho "$2" >> "{calls}"\n[ "$2" = editor ]\n')
        result = self.run_cli("open", "desk", "--new", "--json",
                              env_override={"PATH": str(self.bin_dir), "DBUS_SESSION_BUS_ADDRESS": ""})
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(json.loads(result.stdout)["failed"], ["removed.desktop"])
        self.assertEqual(calls.read_text().splitlines(), ["editor"])

    def test_kstart_can_resolve_a_service_moved_into_a_vendor_folder(self) -> None:
        self.install_entry("editor.desktop")
        self.assertEqual(self.run_cli("save", "Work", "--app", "editor.desktop@full").returncode, 0)
        apps = self.data_home / "applications"
        (apps / "vendor").mkdir()
        (apps / "editor.desktop").rename(apps / "vendor/editor.desktop")
        calls = self.root / "calls"
        make_executable(self.bin_dir / "kstart", f'#!/bin/sh\necho "$@" >> "{calls}"\n')
        env = {"PATH": str(self.bin_dir), "DBUS_SESSION_BUS_ADDRESS": ""}
        result = self.run_cli("open", "work", "--json", env_override=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls.read_text().splitlines(), ["--application editor"])
        self.assertEqual(json.loads(result.stdout)["requested"], 1)

    def test_exec_fallback_finds_an_entry_moved_while_kstart_ran(self) -> None:
        self.install_entry("editor.desktop")
        self.assertEqual(self.run_cli("save", "Move", "--app", "editor.desktop@full").returncode, 0)
        marker = self.root / "launched"
        make_executable(self.bin_dir / "example-app", f"#!{sys.executable}\nopen({str(marker)!r}, 'w').close()\n")
        # An update replaces the entry in another data directory before kstart gives up.
        old, new = self.data_home / "applications", self.root / "system/applications"
        new.mkdir(parents=True)
        make_executable(self.bin_dir / "kstart", f"#!{sys.executable}\nimport os, sys\n"
                        f"os.rename({str(old / 'editor.desktop')!r}, {str(new / 'editor.desktop')!r})\n"
                        "sys.exit(1)\n")
        env = {"PATH": str(self.bin_dir), "DBUS_SESSION_BUS_ADDRESS": "",
               "XDG_DATA_DIRS": f"{self.data_home}:{new.parent}"}
        result = self.run_cli("open", "move", "--json", env_override=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["requested"], 1)
        deadline = time.monotonic() + 3.0
        while not marker.exists() and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertTrue(marker.exists(), "Exec= fallback did not use the moved entry")

    def test_twelve_overlong_ids_fail_cleanly_with_a_full_result(self) -> None:
        # No filesystem accepts these names. Python before 3.14 raised from the lookup, so run
        # the helper with this suite's interpreter to cover the older pathlib too.
        ids = ["a" * 700 + f"{i}.desktop" for i in range(12)]
        saved = self.run_cli("save", "Long", *[arg for app in ids for arg in ("--app", app + "@full")])
        self.assertEqual(saved.returncode, 0, saved.stderr)
        result = subprocess.run(
            [sys.executable, str(HELPER_PATH), "open", "long", "--json"],
            env={**self.env, "PATH": str(self.bin_dir), "DBUS_SESSION_BUS_ADDRESS": ""},
            stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=15, check=False,
        )
        self.assertEqual(result.returncode, 1, result.stderr[-400:])
        self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(json.loads(result.stdout)["failed"], ids)
        # Larger than the launcher's former 8 KiB result limit.
        self.assertGreater(len(result.stdout), 8192)

    def test_oversized_plan_fails_before_kwin_moves_windows(self) -> None:
        # KWin writes its reply into the same 256 KiB exchange file. Reading it back failed only
        # after matching windows had moved.
        ids = ["a" * 22000 + f"{i}.desktop" for i in range(12)]
        saved = self.run_cli("save", "Huge", *[arg for app in ids for arg in ("--app", app + "@full")])
        self.assertEqual(saved.returncode, 0, saved.stderr)
        calls = self.root / "busctl-calls"
        make_executable(self.bin_dir / "busctl", f"#!{sys.executable}\nopen({str(calls)!r}, 'a').write('x')\n")
        result = self.run_cli("open", "huge", "--json")
        self.assertFalse(calls.exists(), "KWin was asked to apply a plan whose reply cannot be read")
        self.assertFalse(self.apply_ipc_path.exists())
        self.assertEqual(result.returncode, 1, result.stderr[-400:])
        self.assertIn("too large to send to KWin", result.stderr)
        self.assertEqual(result.stdout, "")
        # Without KWin the set is still refused rather than launched unplaced.
        no_kwin = self.run_cli("open", "huge", "--json", env_override={"DBUS_SESSION_BUS_ADDRESS": ""})
        self.assertEqual(no_kwin.returncode, 1, no_kwin.stderr[-400:])
        self.assertIn("too large to send to KWin", no_kwin.stderr)
        self.assertEqual(no_kwin.stdout, "")
        self.assertFalse(self.apply_ipc_path.exists())

    def test_open_reuse_and_new_modes_with_kstart_and_exec_fallback(self) -> None:
        for app in ("org.kde.konsole.desktop", "org.kde.kate.desktop", "org.kde.dolphin.desktop"):
            self.install_entry(app)
        res = self.run_cli(
            "save",
            "Trio",
            "--id",
            "trio",
            "--app",
            "org.kde.konsole.desktop@left-third:1",
            "--app",
            "org.kde.kate.desktop@center-third:1",
            "--app",
            "org.kde.dolphin.desktop@right-third:2",
        )
        self.assertEqual(res.returncode, 0, res.stderr)

        kstart_log = self.root / "kstart.log"
        make_executable(
            self.bin_dir / "kstart",
            f"#!{sys.executable}\n"
            "import json, sys\n"
            "from pathlib import Path\n"
            f"with Path({str(kstart_log)!r}).open('a', encoding='utf-8') as f:\n"
            "    f.write(json.dumps(sys.argv[1:]) + '\\n')\n",
        )
        # Fake busctl simulates KWin matching app 0 when Reuse=true.
        make_executable(
            self.bin_dir / "busctl",
            f"""#!{sys.executable}
import json
from pathlib import Path

ini = Path({str(self.apply_ipc_path)!r})
lines = ini.read_text(encoding="utf-8").splitlines()
vals = {{}}
for line in lines:
    if "=" in line and not line.startswith("["):
        k, v = line.split("=", 1)
        vals[k.strip()] = v.strip()
matched = "[0]" if vals.get("Reuse") == "true" else "[]"
lines.append("AckNonce=" + vals.get("Nonce", ""))
lines.append("MatchedIndices=" + matched)
ini.write_text("\\n".join(lines) + "\\n", encoding="utf-8")
""",
        )

        # Default (--reuse): app 0 matched by KWin, only apps 1 and 2 launched via kstart.
        res_reuse = self.run_cli("open", "trio")
        self.assertEqual(res_reuse.returncode, 0, res_reuse.stderr)
        self.assertEqual(res_reuse.stderr, "")
        launches = [json.loads(ln) for ln in kstart_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(launches, [["--application", "org.kde.kate"], ["--application", "org.kde.dolphin"]])
        ipc_text = self.apply_ipc_path.read_text(encoding="utf-8")
        self.assertIn("[Apply]", ipc_text)
        self.assertIn("Reuse=true", ipc_text)

        # --new: Reuse=false, confirmed ack stays quiet on stderr and launches all 3 apps.
        kstart_log.unlink()
        res_new = self.run_cli("open", "trio", "--new")
        self.assertEqual(res_new.returncode, 0, res_new.stderr)
        self.assertEqual(res_new.stderr, "")
        launches_new = [json.loads(ln) for ln in kstart_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(
            launches_new,
            [["--application", "org.kde.konsole"], ["--application", "org.kde.kate"], ["--application", "org.kde.dolphin"]],
        )
        self.assertIn("Reuse=false", self.apply_ipc_path.read_text(encoding="utf-8"))

        # Unconfirmed placement (busctl unavailable) warns clearly on stderr while still launching apps.
        kstart_log.unlink()
        res_unconfirmed = self.run_cli("open", "trio", "--new", env_override={"DBUS_SESSION_BUS_ADDRESS": ""})
        self.assertEqual(res_unconfirmed.returncode, 0)
        self.assertIn("did not acknowledge placement plan", res_unconfirmed.stderr)
        self.assertEqual(len(kstart_log.read_text(encoding="utf-8").splitlines()), 3)

        # Fallback without kstart: shell-free .desktop Exec= launch (PATH restricted to self.bin_dir).
        (self.bin_dir / "kstart").unlink()
        fallback_out = self.root / "fallback.log"
        probe_bin = self.bin_dir / "probe-app"
        make_executable(
            probe_bin,
            f"#!{sys.executable}\n"
            "import json, os, sys\n"
            "from pathlib import Path\n"
            f"out = Path({str(fallback_out)!r})\n"
            "tmp = out.with_suffix('.tmp')\n"
            "tmp.write_text(json.dumps(sys.argv[1:]) + '\\n', encoding='utf-8')\n"
            "os.replace(tmp, out)\n",
        )
        apps_dir = self.data_home / "applications"
        apps_dir.mkdir(parents=True, exist_ok=True)
        (apps_dir / "org.example.probe.desktop").write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=Probe App\n"
            "StartupWMClass=Visual Studio Code\n"
            f'Exec="{probe_bin}" --tag "$(touch /tmp/nope)" --name %c %U\n',
            encoding="utf-8",
        )
        self.assertEqual(self.run_cli("save", "Fallback", "--id", "fallback", "--app", "org.example.probe.desktop@full").returncode, 0)
        res_fb = self.run_cli("open", "fallback", "--new", env_override={"PATH": str(self.bin_dir)})
        self.assertEqual(res_fb.returncode, 0, res_fb.stderr)
        apply_sections = load_helper().read_ipc_sections(self.apply_ipc_path)
        apply_payload = json.loads(load_helper().decode_qsettings_value(apply_sections["Apply"]["Payload"]))
        self.assertEqual(apply_payload["apps"][0].get("wmClass"), "Visual Studio Code")
        deadline = time.monotonic() + 3.0
        raw_fb = ""
        while time.monotonic() < deadline:
            if fallback_out.exists():
                raw_fb = fallback_out.read_text(encoding="utf-8")
                if "\n" in raw_fb:
                    break
            time.sleep(0.05)
        self.assertTrue("\n" in raw_fb, "fallback .desktop Exec= launcher did not write complete record")
        args_seen = json.loads(raw_fb.splitlines()[0])
        self.assertEqual(args_seen, ["--tag", "$(touch /tmp/nope)", "--name", "Probe App"])

    def test_open_reports_failures_even_without_placement_ack(self) -> None:
        self.install_entry("org.example.Editor.desktop")
        self.install_entry("org.example.Missing.desktop")
        saved = self.run_cli("save", "Desk", "--app", "org.example.Editor.desktop@left",
                             "--app", "org.example.Missing.desktop@right")
        self.assertEqual(saved.returncode, 0, saved.stderr)
        make_executable(self.bin_dir / "kstart", '#!/bin/sh\n[ "$2" = org.example.Editor ]\n')
        env = {"PATH": str(self.bin_dir), "DBUS_SESSION_BUS_ADDRESS": ""}
        result = self.run_cli("open", "desk", "--json", env_override=env)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("did not acknowledge", result.stderr)
        self.assertIn("failed to launch org.example.Missing.desktop", result.stderr)
        self.assertEqual(json.loads(result.stdout), {
            "acknowledged": False, "missingScreen": None, "reused": 0,
            "requested": 1, "failed": ["org.example.Missing.desktop"],
        })

    def test_open_screen_report_requires_the_matching_ack(self) -> None:
        self.install_entry("editor.desktop")
        saved = self.run_cli("save", "Dock", "--app", "editor.desktop@left:1:DP-1",
                             "--app", "editor.desktop@right")
        self.assertEqual(saved.returncode, 0, saved.stderr)
        make_executable(self.bin_dir / "kstart", "#!/bin/sh\nexit 0\n")
        make_executable(self.bin_dir / "busctl", f"""#!{sys.executable}
import os
from pathlib import Path
ini = Path({str(self.apply_ipc_path)!r})
nonce = next(s[6:] for s in ini.read_text().splitlines() if s.startswith("Nonce="))
with ini.open("a") as f:
    f.write("MatchedIndices=[0]\\n" + os.environ["SCREEN"] + "\\nAckNonce=" + os.getenv("ACK", nonce) + "\\n")
""")
        for screen, ack, mode, acknowledged, missing, reused in (
            ("MissingScreen=true", "", "--reuse", True, True, 1),
            ("MissingScreen=false", "", "--reuse", True, False, 1),
            ("MissingScreen=true", "", "--new", True, True, 0),
            ("", "", "--reuse", True, None, 1),
            ("MissingScreen=true", "old", "--reuse", False, None, 0),
        ):
            with self.subTest(screen=screen, ack=ack, mode=mode):
                env = {"SCREEN": screen, "PATH": str(self.bin_dir)}
                if ack:
                    env["ACK"] = ack
                result = self.run_cli("open", "dock", mode, "--json", env_override=env)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout), {
                    "acknowledged": acknowledged, "missingScreen": missing, "reused": reused,
                    "requested": 2 - reused, "failed": [],
                })
                self.assertEqual("display" in result.stderr, missing is True)
        plain = self.run_cli("open", "dock", env_override={"SCREEN": "MissingScreen=true"})
        self.assertEqual(plain.returncode, 0, plain.stderr)
        self.assertEqual(plain.stdout, "")
        self.assertIn("display", plain.stderr)
        # KWin sends the display report only to helpers that ask for it.
        helper = load_helper()
        request = helper.read_ipc_sections(self.apply_ipc_path)["Apply"]
        self.assertIs(json.loads(helper.decode_qsettings_value(request["Payload"]))["reportMissingScreen"], True)

    def test_auto_slug_plain_output_and_symlink_ipc_refusal(self) -> None:
        res = self.run_cli("save", "Morning Routine!", "--app", "org.kde.konsole.desktop@left")
        self.assertEqual(res.returncode, 0, res.stderr)
        res_list = self.run_cli("list")
        self.assertEqual(res_list.returncode, 0, res_list.stderr)
        self.assertIn("morning-routine\tMorning Routine!\t1 app", res_list.stdout)

        res_show = self.run_cli("show", "morning-routine")
        self.assertEqual(res_show.returncode, 0, res_show.stderr)
        self.assertIn("Name: Morning Routine!", res_show.stdout)

        # Symlink apply IPC file must be refused on open.
        decoy = self.root / "decoy.ini"
        decoy.write_text("", encoding="utf-8")
        if self.apply_ipc_path.exists():
            self.apply_ipc_path.unlink()
        self.apply_ipc_path.symlink_to(decoy)
        res_open = self.run_cli("open", "morning-routine", "--new")
        self.assertNotEqual(res_open.returncode, 0)
        self.assertIn("symbolic link", res_open.stderr)

    def test_inferred_id_cannot_replace_a_different_name(self) -> None:
        helper = load_helper()
        make_executable(self.bin_dir / "kbuildsycoca6", "#!/bin/sh\nexit 0\n")
        for first, second in (("東京", "大阪"), ("Work!", "Work?"), ("a" * 64 + "1", "a" * 64 + "2")):
            with self.subTest(first=first):
                slug = helper.slugify_name(first)
                entry = helper.desktop_entry_path(slug, self.env)
                args = ["--app", "editor.desktop@left"]
                self.assertEqual(self.run_cli("save", first, *args, "--desktop-entry").returncode, 0)
                before = self.store_path.read_bytes(), entry.read_bytes()
                result = self.run_cli("save", second, *args)
                self.assertEqual(result.returncode, 1)
                self.assertIn("--id", result.stderr)
                self.assertEqual((self.store_path.read_bytes(), entry.read_bytes()), before)
                self.assertEqual(self.run_cli("save", first, *args).returncode, 0)
                self.assertFalse(entry.exists())
                self.assertEqual(self.run_cli("save", second, "--id", slug, *args).returncode, 0)
                self.assertEqual(helper.load_store(self.env)["sets"][-1]["name"], second)

    def test_store_failure_restores_launcher_and_mode(self) -> None:
        helper = load_helper()
        entry = helper.desktop_entry_path("work", self.env)
        entry.parent.mkdir()
        save = ["save", "Work", "--app", "editor.desktop@left"]
        replace = os.replace

        def fail_store_replace(src, dest):
            if Path(dest) == self.store_path:
                raise OSError("disk full")
            replace(src, dest)

        with (mock.patch.dict(os.environ, self.env, clear=True),
              mock.patch.object(helper, "refresh_sycoca") as refresh,
              mock.patch("sys.stdout", io.StringIO())):
            self.assertEqual(helper.main(save), 0)
            before = self.store_path.read_bytes()
            for args, existing in (([*save, "--desktop-entry"], False), ([*save, "--desktop-entry"], True),
                                   (save, True), (["remove", "work"], True)):
                with self.subTest(args=args, existing=existing):
                    if existing:
                        entry.write_bytes(b"custom launcher\n")
                        entry.chmod(0o640)
                    with (mock.patch.object(os, "replace", side_effect=fail_store_replace),
                          mock.patch("sys.stderr", io.StringIO()) as errors):
                        self.assertEqual(helper.main(args), 1)
                    self.assertIn("disk full", errors.getvalue())
                    self.assertEqual(self.store_path.read_bytes(), before)
                    self.assertEqual(list(entry.parent.iterdir()), [entry] if existing else [])
                    if existing:
                        self.assertEqual(entry.read_bytes(), b"custom launcher\n")
                        self.assertEqual(stat.S_IMODE(entry.stat().st_mode), 0o640)
            refresh.assert_not_called()

    def test_interrupted_store_replace_retains_original_launcher(self) -> None:
        helper = load_helper()
        replace = os.replace
        with (mock.patch.dict(os.environ, self.env, clear=True),
              mock.patch.object(helper, "refresh_sycoca"), mock.patch("sys.stdout", io.StringIO())):
            for committed in (False, True):
                with self.subTest(committed=committed):
                    slug = "after" if committed else "before"
                    args = ["--id", slug, "--app", "editor.desktop@left", "--desktop-entry"]
                    self.assertEqual(helper.main(["save", "Original", *args]), 0)
                    entry = helper.desktop_entry_path(slug)
                    entry.chmod(0o640)
                    original = entry.read_bytes()
                    previous = set(entry.parent.iterdir())

                    def interrupt(src, dest):
                        if Path(dest) != self.store_path:
                            return replace(src, dest)
                        if committed:
                            replace(src, dest)
                        raise KeyboardInterrupt

                    with (mock.patch.object(os, "replace", side_effect=interrupt),
                          mock.patch("sys.stderr", io.StringIO()) as errors,
                          self.assertRaises(KeyboardInterrupt)):
                        helper.main(["save", "Updated", *args])
                    saved = helper.load_store()["sets"][-1]
                    self.assertEqual(saved["name"], "Updated" if committed else "Original")
                    self.assertIn(b"Name=Updated\n", entry.read_bytes())
                    backups = set(entry.parent.iterdir()) - previous
                    self.assertEqual(len(backups), 1)
                    backup = backups.pop()
                    self.assertIn(str(backup), errors.getvalue())
                    self.assertEqual(backup.read_bytes(), original)
                    self.assertEqual(stat.S_IMODE(backup.stat().st_mode), 0o640)
                    self.assertEqual(list(self.config_home.glob(".plasmafusion-ws.*")), [])

    def test_early_launcher_failure_discards_redundant_backup(self) -> None:
        helper = load_helper()
        with (mock.patch.dict(os.environ, self.env, clear=True),
              mock.patch.object(helper, "refresh_sycoca"), mock.patch("sys.stdout", io.StringIO())):
            args = ["save", "Work", "--app", "editor.desktop@left", "--desktop-entry"]
            self.assertEqual(helper.main(args), 0)
            entry = helper.desktop_entry_path("work")
            original = entry.read_bytes()
            with (mock.patch.object(os, "replace", side_effect=OSError("launcher write failed")),
                  mock.patch("sys.stderr", io.StringIO()) as errors):
                self.assertEqual(helper.main(args), 1)
            self.assertIn("launcher write failed", errors.getvalue())
            self.assertEqual(list(entry.parent.iterdir()), [entry])
            self.assertEqual(entry.read_bytes(), original)

    def test_launcher_rollback_failure_reports_both_errors(self) -> None:
        helper = load_helper()
        with (mock.patch.dict(os.environ, self.env, clear=True),
              mock.patch.object(helper, "refresh_sycoca"),
              mock.patch.object(helper, "save_store", side_effect=OSError("disk full")),
              mock.patch.object(helper, "remove_desktop_entry", side_effect=OSError("unlink failed")),
              mock.patch("sys.stderr", io.StringIO()) as errors):
            self.assertEqual(helper.main(["save", "Work", "--app", "editor.desktop@left", "--desktop-entry"]), 1)
        self.assertIn("disk full", errors.getvalue())
        self.assertIn("unlink failed", errors.getvalue())

    def test_failed_restore_keeps_the_original_for_recovery(self) -> None:
        helper = load_helper()
        entry = helper.desktop_entry_path("work", self.env)
        with (mock.patch.dict(os.environ, self.env, clear=True),
              mock.patch.object(helper, "refresh_sycoca"), mock.patch("sys.stdout", io.StringIO())):
            self.assertEqual(helper.main(["save", "Work", "--app", "editor.desktop@left", "--desktop-entry"]), 0)
            original = entry.read_bytes()
            with (mock.patch.object(helper, "save_store", side_effect=OSError("disk full")),
                  mock.patch.object(os, "replace", side_effect=OSError("restore failed")),
                  mock.patch("sys.stderr", io.StringIO()) as errors):
                self.assertEqual(helper.main(["remove", "work"]), 1)
        remaining = list(entry.parent.iterdir())
        self.assertEqual(len(remaining), 1)
        backup = remaining[0]
        self.assertEqual(backup.read_bytes(), original)
        self.assertIn(str(backup), errors.getvalue())
        self.assertIn("restore failed", errors.getvalue())
        self.assertIn("disk full", errors.getvalue())

    def test_cache_refresh_runs_after_store_unlock(self) -> None:
        helper = load_helper()
        observed = []

        def refresh(*args):
            with helper._ipc_lock(helper.store_lock_path(), blocking=False) as acquired:
                observed.append((acquired, len(helper.load_store()["sets"])))

        with (mock.patch.dict(os.environ, self.env, clear=True),
              mock.patch.object(helper, "refresh_sycoca", side_effect=refresh),
              mock.patch("sys.stdout", io.StringIO())):
            self.assertEqual(helper.main(["save", "Work", "--app", "editor.desktop@left", "--desktop-entry"]), 0)
            self.assertEqual(helper.main(["remove", "work"]), 0)
        self.assertEqual(observed, [(True, 1), (True, 0)])

    def test_desktop_entry_name_escaping_override_bin_and_recoverable_failures(self) -> None:
        apps_dir = self.data_home / "applications"
        apps_dir.mkdir(parents=True, exist_ok=True)
        de_path = apps_dir / "org.plasmafusion.workspaceset-esc-set.desktop"

        # 1. Literal \t in Name= is escaped as \\t and PF_WORKSPACE_SET_BIN overrides Exec= path.
        stable_bin = "/run/current-system/sw/libexec/plasma-fusion/plasma-fusion-workspace-set"
        res_ok = self.run_cli(
            "save",
            r"Dev\tLab",
            "--id",
            "esc-set",
            "--app",
            "org.kde.konsole.desktop@left",
            "--desktop-entry",
            env_override={"PF_WORKSPACE_SET_BIN": stable_bin},
        )
        self.assertEqual(res_ok.returncode, 0, res_ok.stderr)
        de_text = de_path.read_text(encoding="utf-8")
        self.assertIn("Name=Dev\\\\tLab\n", de_text)
        self.assertIn(f'Exec="{stable_bin}" open esc-set\n', de_text)
        parsed = load_helper().parse_desktop_entry(de_path)
        self.assertEqual(parsed.name, r"Dev\tLab")

        # Relative or unsafe PF_WORKSPACE_SET_BIN is refused without updating store.
        res_bad_bin = self.run_cli(
            "save",
            "Bad Bin",
            "--id",
            "bad-bin",
            "--app",
            "org.kde.konsole.desktop@left",
            "--desktop-entry",
            env_override={"PF_WORKSPACE_SET_BIN": "relative/helper"},
        )
        self.assertNotEqual(res_bad_bin.returncode, 0)
        self.assertFalse(any(s["id"] == "bad-bin" for s in json.loads(self.run_cli("list", "--json").stdout)["sets"]))

        # 2. Symlink at desktop entry path prevents save --desktop-entry from recording desktopEntry: true.
        decoy = self.root / "decoy.desktop"
        decoy.write_text("decoy\n", encoding="utf-8")
        bad_de = apps_dir / "org.plasmafusion.workspaceset-sym-set.desktop"
        bad_de.symlink_to(decoy)
        res_sym_save = self.run_cli(
            "save",
            "Sym Set",
            "--id",
            "sym-set",
            "--app",
            "org.kde.konsole.desktop@left",
            "--desktop-entry",
        )
        self.assertNotEqual(res_sym_save.returncode, 0)
        self.assertFalse(any(s["id"] == "sym-set" for s in json.loads(self.run_cli("list", "--json").stdout)["sets"]))
        bad_de.unlink()

        # 3. Failed desktop entry unlink during remove keeps set in store so retry succeeds cleanly.
        de_path.unlink()
        de_path.symlink_to(decoy)
        res_sym_rm = self.run_cli("remove", "esc-set")
        self.assertNotEqual(res_sym_rm.returncode, 0)
        self.assertTrue(any(s["id"] == "esc-set" for s in json.loads(self.run_cli("list", "--json").stdout)["sets"]))
        # Once the bogus symlink is gone, removing with an already-absent launcher succeeds cleanly.
        de_path.unlink()
        res_retry_rm = self.run_cli("remove", "esc-set")
        self.assertEqual(res_retry_rm.returncode, 0, res_retry_rm.stderr)
        self.assertFalse(any(s["id"] == "esc-set" for s in json.loads(self.run_cli("list", "--json").stdout)["sets"]))

    def test_surrogate_rejection_and_store_flock_serialization(self) -> None:
        mod = load_helper()
        with self.assertRaises(ValueError):
            mod.sanitize_name("bad\ud800name")
        with self.assertRaises(ValueError):
            mod.sanitize_screen("DP-\udc00")

        # Seed set A, then hold plasmafusion-workspacesets.lock while spawning save B.
        res_a = self.run_cli("save", "Set A", "--id", "set-a", "--app", "org.kde.konsole.desktop@left")
        self.assertEqual(res_a.returncode, 0, res_a.stderr)
        lock_path = self.config_home / "plasmafusion-workspacesets.lock"
        lock_fd = os.open(str(lock_path), os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        fcntl.flock(lock_fd, fcntl.LOCK_EX)
        proc = subprocess.Popen(
            [sys.executable, str(HELPER_PATH), "save", "Set B", "--id", "set-b", "--app", "org.kde.kate.desktop@right"],
            env=self.env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        time.sleep(0.15)
        self.assertIsNone(proc.poll(), "save must wait for plasmafusion-workspacesets.lock")
        # Write set C directly while holding the lock; save B must read and preserve set C.
        store_doc = json.loads(self.store_path.read_text(encoding="utf-8"))
        store_doc["sets"].append({
            "id": "set-c",
            "name": "Set C",
            "desktopEntry": False,
            "apps": [{
                "desktopId": "org.kde.dolphin.desktop",
                "desktop": 1,
                "screen": "",
                "x": 0.0,
                "y": 0.0,
                "width": 1.0,
                "height": 1.0,
            }],
        })
        self.store_path.write_text(json.dumps(store_doc, indent=2) + "\n", encoding="utf-8")
        fcntl.flock(lock_fd, fcntl.LOCK_UN)
        os.close(lock_fd)
        stdout, stderr = proc.communicate(timeout=5.0)
        self.assertEqual(proc.returncode, 0, stderr)
        final_ids = sorted(s["id"] for s in json.loads(self.run_cli("list", "--json").stdout)["sets"])
        self.assertEqual(final_ids, ["set-a", "set-b", "set-c"])

        # Symlink at store lock file is refused.
        lock_path.unlink()
        decoy = self.root / "decoy.lock"
        decoy.write_text("", encoding="utf-8")
        lock_path.symlink_to(decoy)
        res_sym = self.run_cli("save", "Set D", "--id", "set-d", "--app", "org.kde.konsole.desktop@left")
        self.assertNotEqual(res_sym.returncode, 0)
        self.assertIn("symbolic link", res_sym.stderr)
        lock_path.unlink()

    REVIEW_ACTION = "Plasma Fusion: Review Workspace Set"

    # Appends KWin's late reply only while the request is still there: KWin answers only
    # unexpired requests, and the helper removes its request when it stops waiting.
    REPLY_WRITER = """
import os, sys, time
from pathlib import Path
ini, line, delay, done = sys.argv[1], sys.argv[2], float(sys.argv[3]), Path(sys.argv[4])
time.sleep(delay)
try:
    fd = os.open(ini, os.O_WRONLY | os.O_APPEND)
    try:
        os.write(fd, line.encode("utf-8"))
    finally:
        os.close(fd)
except FileNotFoundError:
    pass
finally:
    done.write_text("", encoding="utf-8")
"""

    def fake_review_kwin(self, reply: dict | None, delay: float = 0.0, reply_nonce: str = "") -> Path:
        """busctl standing in for a KWin whose script answers reviews (reply) or predates them
        (None). With delay, the answer comes that many seconds later; with reply_nonce, it
        answers some other request."""
        calls = self.root / "busctl.log"
        canned = self.root / "review-reply.json"
        if reply is not None:
            canned.write_text(json.dumps(reply), encoding="utf-8")
        make_executable(self.bin_dir / "busctl", f"""#!{sys.executable}
import json, subprocess, sys, time
from pathlib import Path
invoked = int(time.time() * 1000)
with open({str(calls)!r}, "a", encoding="utf-8") as log:
    log.write(json.dumps(sys.argv[1:]) + "\\n")
canned = Path({str(canned)!r})
if sys.argv[-1] != {self.REVIEW_ACTION!r} or not canned.exists():
    sys.exit(0)
ini = Path({str(self.runtime_dir / "plasmafusion-workspacesets-review.ini")!r})
text = ini.read_text(encoding="utf-8")
Path({str(self.root / "review-request.ini")!r}).write_text(text, encoding="utf-8")
Path({str(self.root / "busctl-invoked-ms")!r}).write_text(str(invoked), encoding="utf-8")
nonce = {reply_nonce!r} or next(line[6:] for line in text.splitlines() if line.startswith("Nonce="))
reply = json.loads(canned.read_text(encoding="utf-8"))
if reply.get("expiresAtMs") is None:
    reply["expiresAtMs"] = invoked + 60000
line = "Reply=" + json.dumps(json.dumps(reply, separators=(",", ":"))) + "\\nReplyNonce=" + nonce + "\\n"
if {delay!r} <= 0:
    with ini.open("a", encoding="utf-8") as f:
        f.write(line)
else:
    subprocess.Popen([sys.executable, "-c", {self.REPLY_WRITER!r}, str(ini), line, {str(delay)!r},
                      {str(self.root / "reply-writer.done")!r}],
                     start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL)
""")
        return calls

    def wait_for_reply_writer(self) -> None:
        done = self.root / "reply-writer.done"
        deadline = time.monotonic() + 10
        while not done.exists():
            self.assertLess(time.monotonic(), deadline, "the late reply writer never finished")
            time.sleep(0.05)

    def sent_review_request(self) -> dict:
        helper = load_helper()
        request = helper.read_ipc_sections(self.root / "review-request.ini")["Review"]
        return json.loads(helper.decode_qsettings_value(request["Payload"]))

    def save_two_editors(self) -> None:
        self.install_entry("org.kde.kate.desktop")
        saved = self.run_cli("save", "Dock", "--app", "org.kde.kate.desktop@left:1:DP-1",
                             "--app", "org.kde.kate.desktop@right:1:DP-1")
        self.assertEqual(saved.returncode, 0, saved.stderr)

    @staticmethod
    def two_editor_reply() -> dict:
        target = {"display": "DP-1", "desktop": 1, "displayAvailable": True, "desktopAvailable": True, "tiling": False}
        movable = {"handle": "0123456789abcdef", "display": "eDP-1", "desktop": 1,
                   "x": 0, "y": 0, "width": 50, "height": 100, "state": "movable"}
        pinned = {"handle": None, "display": "eDP-1", "desktop": None,
                  "x": 50, "y": 0, "width": 50, "height": 100, "state": "multi-desktop"}
        on_top = dict(movable, handle=None, display="DP-1", state="keep-above")
        unsure = dict(movable, handle=None, x=25, state="ambiguous")
        hidden = dict(movable, handle=None, x=75, state="minimized")
        return {"token": "a" * 24, "expiresAtMs": None, "slots": [
            {"index": 0, "status": "elsewhere", "target": target,
             "candidates": [movable, pinned, on_top, unsure, hidden], "omitted": 0},
            {"index": 1, "status": "waiting", "target": dict(target), "candidates": [dict(movable, handle=None)],
             "omitted": 0},
        ]}

    def review_side_effects(self, calls: Path) -> tuple[list, bool, bool, bool]:
        busctl = [json.loads(line) for line in calls.read_text(encoding="utf-8").splitlines()] if calls.exists() else []
        review_file = self.runtime_dir / "plasmafusion-workspacesets-review.ini"
        return busctl, self.apply_ipc_path.exists(), (self.root / "kstart.log").exists(), review_file.exists()

    def install_logging_kstart(self) -> None:
        make_executable(self.bin_dir / "kstart", f'#!/bin/sh\necho "$@" >> "{self.root / "kstart.log"}"\n')

    def test_review_reports_slots_without_moving_or_launching(self) -> None:
        self.save_two_editors()
        self.install_logging_kstart()
        store_before = self.store_path.read_bytes()
        reply = self.two_editor_reply()
        calls = self.fake_review_kwin(reply)
        result = self.run_cli("review", "dock", "--json")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        out = json.loads(result.stdout)
        self.assertEqual({k: out[k] for k in ("available", "set", "token")}, {"available": True, "set": "dock", "token": "a" * 24})
        self.assertGreater(out["expiresAtMs"], int(time.time() * 1000))
        expected = [dict(index=s["index"], app="org.kde.kate.desktop", **{k: v for k, v in s.items() if k != "index"})
                    for s in reply["slots"]]
        self.assertEqual(out["slots"], expected)
        busctl, applied, launched, review_file = self.review_side_effects(calls)
        self.assertEqual(busctl, [["--user", "call", "org.kde.kglobalaccel", "/component/kwin",
                                   "org.kde.kglobalaccel.Component", "invokeShortcut", "s", self.REVIEW_ACTION]])
        self.assertEqual((applied, launched, review_file), (False, False, False),
                         "no apply request, no launch, and the transient request is gone")
        self.assertEqual(self.store_path.read_bytes(), store_before)
        helper = load_helper()
        request = helper.read_ipc_sections(self.root / "review-request.ini")["Review"]
        payload = json.loads(helper.decode_qsettings_value(request["Payload"]))
        self.assertEqual(payload["nonce"], request["Nonce"])
        self.assertEqual((payload["id"], [a["desktopId"] for a in payload["apps"]]),
                         ("dock", ["org.kde.kate.desktop", "org.kde.kate.desktop"]))
        self.assertNotIn("reuse", payload)

        plain = self.run_cli("review", "dock")
        self.assertEqual(plain.returncode, 0, plain.stderr)
        self.assertIn("--token " + out["token"], plain.stdout)
        self.assertIn("1. org.kde.kate.desktop on DP-1, desktop 1: elsewhere", plain.stdout)
        self.assertIn("eDP-1, desktop 1, at 0,0 50x100%: movable [0123456789abcdef]", plain.stdout)
        self.assertIn("eDP-1, several desktops, at 50,0 50x100%: multi-desktop", plain.stdout)
        self.assertIn("DP-1, desktop 1, at 0,0 50x100%: keep-above\n", plain.stdout)
        self.assertIn("eDP-1, desktop 1, at 25,0 50x100%: ambiguous\n", plain.stdout)
        self.assertIn("eDP-1, desktop 1, at 75,0 50x100%: minimized\n", plain.stdout)
        self.assertIn("2. org.kde.kate.desktop on DP-1, desktop 1: waiting", plain.stdout)

    def test_review_is_unavailable_when_kwin_has_no_review_action(self) -> None:
        # An older placement script registers no such action; kglobalaccel ignores the call.
        self.save_two_editors()
        self.install_logging_kstart()
        calls = self.fake_review_kwin(None)
        result = self.run_cli("review", "dock", "--json")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(json.loads(result.stdout), {"available": False, "reason": "timeout"})
        self.assertIn("review unavailable", result.stderr)
        busctl, applied, launched, review_file = self.review_side_effects(calls)
        self.assertEqual([call[-1] for call in busctl], [self.REVIEW_ACTION])
        self.assertEqual((applied, launched, review_file), (False, False, False))

    def test_review_needs_a_private_runtime_directory(self) -> None:
        self.save_two_editors()
        calls = self.fake_review_kwin(self.two_editor_reply())
        shared = self.root / "shared-runtime"
        shared.mkdir(mode=0o755)
        shared.chmod(0o755)
        for runtime in ("", "relative/run", str(shared), str(self.root / "absent")):
            with self.subTest(runtime=runtime):
                result = self.run_cli("review", "dock", "--json", env_override={"XDG_RUNTIME_DIR": runtime})
                self.assertEqual(result.returncode, 1)
                self.assertEqual(json.loads(result.stdout), {"available": False, "reason": "transport"})
        self.assertFalse(calls.exists(), "KWin is never asked without a private place for the reply")
        self.assertEqual(list(shared.iterdir()), [])

        decoy = self.root / "decoy"
        decoy.write_text("", encoding="utf-8")
        lock = self.runtime_dir / "plasmafusion-workspacesets-review.lock"
        lock.symlink_to(decoy)
        result = self.run_cli("review", "dock", "--json")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(json.loads(result.stdout), {"available": False, "reason": "transport"})
        self.assertFalse(calls.exists())

    def test_review_refuses_replies_outside_the_contract(self) -> None:
        self.save_two_editors()
        good = self.two_editor_reply()

        def changed(edit):
            reply = json.loads(json.dumps(good))
            edit(reply)
            return reply

        now_ms = int(time.time() * 1000)
        for name, reply in (
            ("a window title", changed(lambda r: r["slots"][0]["candidates"][0].update(title="secret.txt - Kate"))),
            ("a native id as handle", changed(lambda r: r["slots"][0]["candidates"][0].update(
                handle="{6f1c2b9e-0000-4000-8000-000000000001}"))),
            ("a slot too few", changed(lambda r: r["slots"].pop())),
            ("an unknown status", changed(lambda r: r["slots"][0].update(status="moved"))),
            ("a list as status", changed(lambda r: r["slots"][0].update(status=[]))),
            ("an object as state", changed(lambda r: r["slots"][0]["candidates"][0].update(state={}))),
            ("a list as display", changed(lambda r: r["slots"][0]["target"].update(display=[]))),
            ("a handle while waiting", changed(lambda r: r["slots"][1]["candidates"][0].update(handle="fedcba9876543210"))),
            ("a handle for a blocked window", changed(lambda r: r["slots"][0]["candidates"][1].update(handle="fedcba9876543210"))),
            ("a handle for a window kept above", changed(lambda r: r["slots"][0]["candidates"][2].update(handle="fedcba9876543210"))),
            ("a handle for an ambiguous window", changed(lambda r: r["slots"][0]["candidates"][3].update(handle="fedcba9876543210"))),
            ("a handle for a minimized window", changed(lambda r: r["slots"][0]["candidates"][4].update(handle="fedcba9876543210"))),
            ("a short token", changed(lambda r: r.update(token="abc"))),
            ("an expired review", changed(lambda r: r.update(expiresAtMs=now_ms - 1))),
            ("another target display", changed(lambda r: r["slots"][0]["target"].update(display="HDMI-9"))),
            ("a position over 100", changed(lambda r: r["slots"][0]["candidates"][0].update(x=101))),
            ("a control character", changed(lambda r: r["slots"][0]["candidates"][0].update(display="eDP-1\u202e"))),
        ):
            with self.subTest(name=name):
                self.fake_review_kwin(reply)
                result = self.run_cli("review", "dock", "--json")
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertEqual(json.loads(result.stdout), {"available": False, "reason": "reply"})
                self.assertNotIn("secret", result.stdout + result.stderr)

    def test_review_request_lives_as_long_as_the_wait_from_when_it_is_written(self) -> None:
        # KWin answers until the request expires; the helper waits that long and a little more.
        # Another review holds the lock first, so a request made before the lock would be stale.
        self.save_two_editors()
        self.fake_review_kwin(self.two_editor_reply())
        lock = self.runtime_dir / "plasmafusion-workspacesets-review.lock"
        fd = os.open(lock, os.O_CREAT | os.O_RDWR, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            env = dict(self.env)
            proc = subprocess.Popen([str(HELPER_PATH), "review", "dock", "--json"], env=env, stdin=subprocess.DEVNULL,
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            time.sleep(1.2)
            fcntl.flock(fd, fcntl.LOCK_UN)
            out, err = proc.communicate(timeout=15)
        finally:
            os.close(fd)
        self.assertEqual(proc.returncode, 0, err)
        self.assertTrue(json.loads(out)["available"])
        invoked = int((self.root / "busctl-invoked-ms").read_text(encoding="utf-8"))
        expires = self.sent_review_request()["expiresAtMs"]
        self.assertGreater(expires, invoked, "the request is still valid when KWin is asked")
        self.assertLessEqual(expires - invoked, 1000, "KWin may not answer after the helper stops waiting")

    def test_review_takes_a_late_reply_before_its_request_expires(self) -> None:
        self.save_two_editors()
        self.fake_review_kwin(self.two_editor_reply(), delay=0.8)
        result = self.run_cli("review", "dock", "--json")
        self.wait_for_reply_writer()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(json.loads(result.stdout)["available"])
        self.assertFalse((self.runtime_dir / "plasmafusion-workspacesets-review.ini").exists())

    def test_review_stops_waiting_once_its_request_expired(self) -> None:
        self.save_two_editors()
        self.fake_review_kwin(self.two_editor_reply(), delay=2.0)
        started = time.monotonic()
        result = self.run_cli("review", "dock", "--json")
        elapsed = time.monotonic() - started
        self.wait_for_reply_writer()
        self.assertEqual(result.returncode, 1)
        self.assertEqual(json.loads(result.stdout), {"available": False, "reason": "timeout"})
        self.assertLess(elapsed, 2.0, "the helper does not wait for a reply KWin may no longer send")
        self.assertFalse((self.runtime_dir / "plasmafusion-workspacesets-review.ini").exists(),
                         "a reply that comes too late finds no request and leaves nothing behind")

    def test_review_ignores_a_reply_to_another_request(self) -> None:
        self.save_two_editors()
        self.fake_review_kwin(self.two_editor_reply(), reply_nonce="f" * 24)
        result = self.run_cli("review", "dock", "--json")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(json.loads(result.stdout), {"available": False, "reason": "timeout"})
        self.assertFalse((self.runtime_dir / "plasmafusion-workspacesets-review.ini").exists())

    def test_review_of_an_unknown_set_asks_nothing(self) -> None:
        calls = self.fake_review_kwin(self.two_editor_reply())
        result = self.run_cli("review", "nope", "--json")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, "")
        self.assertIn("not found", result.stderr)
        self.assertFalse(calls.exists())

    RETRY_ACTION = "Plasma Fusion: Retry Workspace Set"
    TOKEN = "b" * 24
    H1 = "0123456789abcdef"
    H2 = "fedcba9876543210"

    def fake_retry_kwin(self, reply: dict | None, delay: float = 0.0, reply_nonce: str = "") -> Path:
        """busctl standing in for a KWin whose script answers retries with `reply`, or predates
        them (None). With delay the answer comes that many seconds later; with reply_nonce it
        answers some other request."""
        calls = self.root / "busctl.log"
        canned = self.root / "retry-reply.json"
        if reply is not None:
            canned.write_text(json.dumps(reply), encoding="utf-8")
        elif canned.exists():
            canned.unlink()
        make_executable(self.bin_dir / "busctl", f"""#!{sys.executable}
import json, subprocess, sys, time
from pathlib import Path
invoked = int(time.time() * 1000)
with open({str(calls)!r}, "a", encoding="utf-8") as log:
    log.write(json.dumps(sys.argv[1:]) + "\\n")
canned = Path({str(canned)!r})
if sys.argv[-1] != {self.RETRY_ACTION!r} or not canned.exists():
    sys.exit(0)
ini = Path({str(self.runtime_dir / "plasmafusion-workspacesets-retry.ini")!r})
text = ini.read_text(encoding="utf-8")
Path({str(self.root / "retry-request.ini")!r}).write_text(text, encoding="utf-8")
Path({str(self.root / "busctl-invoked-ms")!r}).write_text(str(invoked), encoding="utf-8")
nonce = {reply_nonce!r} or next(line[6:] for line in text.splitlines() if line.startswith("Nonce="))
reply = canned.read_text(encoding="utf-8")
line = "Reply=" + json.dumps(json.dumps(json.loads(reply), separators=(",", ":"))) + "\\nReplyNonce=" + nonce + "\\n"
if {delay!r} <= 0:
    with ini.open("a", encoding="utf-8") as f:
        f.write(line)
else:
    subprocess.Popen([sys.executable, "-c", {self.REPLY_WRITER!r}, str(ini), line, {str(delay)!r},
                      {str(self.root / "reply-writer.done")!r}],
                     start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL)
""")
        return calls

    def save_retry_set(self) -> None:
        self.install_entry("org.kde.kate.desktop")
        self.install_entry("org.kde.konsole.desktop")
        saved = self.run_cli("save", "Desk", "--id", "desk", "--app", "org.kde.kate.desktop@left:1:DP-1",
                             "--app", "org.kde.kate.desktop@right:1:DP-1", "--app", "org.kde.konsole.desktop@left:2:DP-1")
        self.assertEqual(saved.returncode, 0, saved.stderr)

    def retry_side_effects(self, calls: Path) -> tuple[list, bool, list[str], bool, bool]:
        busctl = [json.loads(line)[-1] for line in calls.read_text(encoding="utf-8").splitlines()] if calls.exists() else []
        kstart = self.root / "kstart.log"
        launches = kstart.read_text(encoding="utf-8").splitlines() if kstart.exists() else []
        return (busctl, self.apply_ipc_path.exists(), launches,
                (self.runtime_dir / "plasmafusion-workspacesets-retry.ini").exists(),
                (self.runtime_dir / "plasmafusion-workspacesets-review.ini").exists())

    @staticmethod
    def retry_result(index: int, action: str, outcome: str, reason: str | None = None) -> dict:
        return {"index": index, "action": action, "outcome": outcome, "reason": reason}

    def test_retry_checks_the_choice_before_asking_kwin(self) -> None:
        self.save_retry_set()
        self.install_logging_kstart()
        calls = self.fake_retry_kwin({"results": [self.retry_result(2, "launch", "approved")]})
        token, h1, h2 = self.TOKEN, self.H1, self.H2
        for args in (
            ("desk", "--launch", "3"),
            ("desk", "--token", "abc", "--launch", "3"),
            ("desk", "--token", token.upper(), "--launch", "3"),
            ("desk", "--token", token),
            ("desk", "--token", token, "--confirm-moves"),
            ("desk", "--token", token, "--move", f"1={h1}"),
            ("desk", "--token", token, "--move", f"1={h1}", "--launch", "3"),
            ("desk", "--token", token, "--confirm-moves", "--move", f"0={h1}"),
            ("desk", "--token", token, "--confirm-moves", "--move", f"4={h1}"),
            ("desk", "--token", token, "--confirm-moves", "--move", "1=ABCDEF0123456789"),
            ("desk", "--token", token, "--confirm-moves", "--move", "1={6f1c2b9e-0000-4000-8000-000000000001}"),
            ("desk", "--token", token, "--confirm-moves", "--move", h1),
            ("desk", "--token", token, "--confirm-moves", "--move", f"1={h1}", "--move", f"1={h2}"),
            ("desk", "--token", token, "--confirm-moves", "--move", f"1={h1}", "--move", f"2={h1}"),
            ("desk", "--token", token, "--confirm-moves", "--move", f"3={h1}", "--launch", "3"),
            ("desk", "--token", token, "--launch", "3", "--launch", "3"),
            ("desk", "--token", token, "--launch", "4"),
            ("desk", "--token", token, "--launch", "org.kde.konsole.desktop"),
            ("desk", "--token", token, "--launch", "konsole -e sh"),
            ("desk", "--token", token, "--launch", "1.5"),
            ("desk", "--token", token, "--launch", "-1"),
            ("desk", "--token", token, "--launch", "+3"),
            ("desk", "--token", token, "--launch", "03"),
            ("desk", "--token", token, "--launch", "\uff13"),
            ("Desk Set", "--token", token, "--launch", "3"),
        ):
            with self.subTest(args=args):
                result = self.run_cli("retry", *args, "--json")
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertEqual(result.stdout, "")
                self.assertTrue(result.stderr.strip())
        self.assertEqual(self.retry_side_effects(calls), ([], False, [], False, False),
                         "nothing is asked, applied or launched for a choice that is not clear")

    def test_retry_errors_do_not_repeat_a_window_handle(self) -> None:
        # Handles identify windows for the review's lifetime; an error message (often copied into
        # a bug report or a log) must not carry one, nor whatever was given in its place.
        self.save_retry_set()
        self.install_logging_kstart()
        self.fake_retry_kwin({"results": [self.retry_result(2, "launch", "approved")]})
        token, h1 = self.TOKEN, self.H1
        guid = "{6f1c2b9e-0000-4000-8000-000000000001}"
        for args, secret in (
            (("--move", "1=ABCDEF0123456789"), "ABCDEF0123456789"),
            (("--move", f"1={guid}"), guid),
            (("--move", h1), h1),
            (("--move", f"1={h1}", "--move", f"2={h1}"), h1),
        ):
            with self.subTest(args=args):
                result = self.run_cli("retry", "desk", "--token", token, "--confirm-moves", *args, "--json")
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertTrue(result.stderr.strip())
                self.assertNotIn(secret, result.stderr)
                self.assertNotIn(secret.lower(), result.stderr.lower())

    def test_retry_carries_out_only_what_kwin_approves(self) -> None:
        self.save_retry_set()
        self.install_logging_kstart()
        store_before = self.store_path.read_bytes()
        calls = self.fake_retry_kwin({"results": [
            self.retry_result(0, "move", "moved"),
            self.retry_result(1, "move", "requested"),
            self.retry_result(2, "launch", "approved"),
        ]})
        result = self.run_cli("retry", "desk", "--token", self.TOKEN, "--move", f"1={self.H1}", "--move", f"2={self.H2}",
                              "--confirm-moves", "--launch", "3", "--json")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        kate, konsole = "org.kde.kate.desktop", "org.kde.konsole.desktop"
        self.assertEqual(json.loads(result.stdout), {"available": True, "set": "desk", "results": [
            dict(self.retry_result(0, "move", "moved"), app=kate),
            dict(self.retry_result(1, "move", "requested"), app=kate),
            dict(self.retry_result(2, "launch", "requested"), app=konsole),
        ]})
        busctl, applied, launches, retry_file, review_file = self.retry_side_effects(calls)
        self.assertEqual(busctl, [self.RETRY_ACTION], "the retry action alone")
        self.assertEqual(launches, ["--application org.kde.konsole"], "the approved missing app, once")
        self.assertEqual((applied, retry_file, review_file), (False, False, False))
        self.assertEqual(self.store_path.read_bytes(), store_before)
        helper = load_helper()
        sent = helper.read_ipc_sections(self.root / "retry-request.ini")["Retry"]
        payload = json.loads(helper.decode_qsettings_value(sent["Payload"]))
        self.assertEqual(payload["nonce"], sent["Nonce"])
        self.assertEqual({k: payload[k] for k in ("id", "token", "moves", "launches")}, {
            "id": "desk", "token": self.TOKEN, "launches": [2],
            "moves": [{"index": 0, "handle": self.H1}, {"index": 1, "handle": self.H2}],
        })
        self.assertEqual([a["desktopId"] for a in payload["apps"]], [kate, kate, konsole])
        self.assertNotIn("reuse", payload)
        invoked = int((self.root / "busctl-invoked-ms").read_text(encoding="utf-8"))
        self.assertGreater(payload["expiresAtMs"], invoked)
        self.assertLessEqual(payload["expiresAtMs"] - invoked, 1000, "KWin may not act after the helper stops waiting")

        (self.root / "kstart.log").unlink()
        plain = self.run_cli("retry", "desk", "--token", self.TOKEN, "--move", f"1={self.H1}", "--move", f"2={self.H2}",
                             "--confirm-moves", "--launch", "3")
        self.assertEqual(plain.returncode, 0, plain.stderr)
        self.assertEqual(plain.stdout, "Workspace set 'desk':\n"
                                       "  1. org.kde.kate.desktop: moved\n"
                                       "  2. org.kde.kate.desktop: move requested, not yet seen in its slot\n"
                                       "  3. org.kde.konsole.desktop: launch requested\n")

    def test_retry_launches_nothing_kwin_declines(self) -> None:
        self.save_retry_set()
        self.install_logging_kstart()
        for reason in ("waiting", "not-missing", "launch-limit", "not-offered", "expired", "set-changed", "unavailable",
                       "placed", "activity-changed"):
            with self.subTest(reason=reason):
                # A review from another activity declines both kinds of choice alike.
                move_reason = "activity-changed" if reason == "activity-changed" else "window-changed"
                calls = self.fake_retry_kwin({"results": [
                    self.retry_result(0, "move", "declined", move_reason),
                    self.retry_result(2, "launch", "declined", reason),
                ]})
                result = self.run_cli("retry", "desk", "--token", self.TOKEN, "--confirm-moves", "--move", f"1={self.H1}",
                                      "--launch", "3", "--json")
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertEqual(json.loads(result.stdout)["results"], [
                    dict(self.retry_result(0, "move", "declined", move_reason), app="org.kde.kate.desktop"),
                    dict(self.retry_result(2, "launch", "declined", reason), app="org.kde.konsole.desktop"),
                ])
                self.assertEqual(self.retry_side_effects(calls)[2], [], "launch_count_for_pending == 0")
        self.fake_retry_kwin({"results": [self.retry_result(2, "launch", "declined", "waiting")]})
        plain = self.run_cli("retry", "desk", "--token", self.TOKEN, "--launch", "3")
        self.assertEqual(plain.returncode, 1)
        self.assertEqual(plain.stdout, "Workspace set 'desk':\n  3. org.kde.konsole.desktop: launch declined (waiting)\n")

    def test_retry_read_error_after_dispatch_warns_about_moves(self) -> None:
        helper = load_helper()
        desk = {"id": "desk", "apps": [helper.parse_app_spec("editor.desktop@left"),
                                        helper.parse_app_spec("editor.desktop@right")]}
        with (mock.patch.object(helper, "invoke_kwin_shortcut", return_value=True) as invoke,
              mock.patch.object(helper, "read_ipc_sections", side_effect=OSError("read failed"))):
            result, reason = helper.retry_in_kwin(desk, self.TOKEN, [(0, self.H1)], [], self.env)
        invoke.assert_called_once()
        self.assertIsNone(result)
        self.assertEqual(reason, "reply")
        self.assertIn("moves may have been made", helper.RETRY_UNAVAILABLE[reason])

    def test_retry_excludes_a_competing_start_until_the_attempt_returns(self) -> None:
        self.save_retry_set()
        self.install_logging_kstart()
        helper = load_helper()
        args = ["retry", "desk", "--token", self.TOKEN, "--launch", "3", "--json"]
        # Model a new review after another window arrived and closed. KWin would
        # approve the same slot again even though the first helper has not run it.
        approved = self.retry_result(2, "launch", "approved")
        calls = self.fake_retry_kwin({"results": [approved]})
        dispatch = helper._start_approved

        def paused(*params):
            other = self.run_cli(*args)
            self.assertEqual(other.returncode, 1, other.stdout + other.stderr)
            self.assertEqual(json.loads(other.stdout)["results"][0]["reason"], "waiting")
            return dispatch(*params)

        with (mock.patch.dict(os.environ, self.env, clear=True),
              mock.patch.object(helper, "_start_approved", side_effect=paused),
              mock.patch("sys.stdout", new_callable=io.StringIO)):
            self.assertEqual(helper.main(args), 0)
        self.assertEqual(self.retry_side_effects(calls)[2], ["--application org.kde.konsole"])
        # Once the first attempt returns, KWin decides whether another start is appropriate.
        self.assertEqual(self.run_cli(*args).returncode, 0)

    def test_busy_start_does_not_block_moves_or_a_different_slot(self) -> None:
        self.save_retry_set()
        self.install_logging_kstart()
        helper = load_helper()
        moves = [self.retry_result(0, "move", "moved")]
        self.fake_retry_kwin({"results": moves})
        with helper._ipc_lock(self.runtime_dir / "plasmafusion-workspacesets-start-desk-2.lock"):
            other = self.run_cli("retry", "desk", "--token", self.TOKEN, "--confirm-moves", "--move", f"1={self.H1}",
                                 "--launch", "3", "--json")
            self.assertEqual(other.returncode, 1)
            self.assertEqual([r["outcome"] for r in json.loads(other.stdout)["results"]], ["moved", "declined"])
            self.fake_retry_kwin({"results": [self.retry_result(1, "launch", "approved")]})
            free = self.run_cli("retry", "desk", "--token", self.TOKEN, "--launch", "2", "--json")
            self.assertEqual(free.returncode, 0, free.stdout + free.stderr)

    def test_retry_checks_each_start_after_the_previous_attempt(self) -> None:
        helper = load_helper()
        apps = [{"desktopId": f"app{i}.desktop"} for i in range(6)]
        store = {"sets": [{"id": "desk", "apps": apps}]}
        now = 1000.0
        started = []
        requests = []

        def approve(ws, token, moves, launches):
            requests.append((moves, launches, now))
            # While app0 starts, a window for app1 opens and closes, then another
            # retry starts app1. Its new hold is visible only to a fresh request.
            return [self.retry_result(i, "launch", "declined", "waiting") if i == 1 and started
                    else self.retry_result(i, "launch", "approved") for i in launches], ""

        def start(app, **kwargs):
            nonlocal now
            started.append(app)
            now += 15
            return True, ""

        with (mock.patch.dict(os.environ, self.env, clear=True),
              mock.patch.object(helper, "load_store", return_value=store),
              mock.patch.object(helper, "retry_in_kwin", side_effect=approve),
              mock.patch.object(helper.time, "time", side_effect=lambda: now),
              mock.patch.object(helper, "launch_desktop_app", side_effect=start),
              mock.patch("sys.stdout", new_callable=io.StringIO) as output):
            status = helper.main(["retry", "desk", "--token", self.TOKEN, "--json",
                                  *(arg for i in range(6) for arg in ("--launch", str(i + 1)))])
        self.assertEqual(started, [a["desktopId"] for i, a in enumerate(apps) if i != 1])
        self.assertEqual(status, 1)
        self.assertEqual(requests, [([], [i], at) for i, at in enumerate((1000, 1015, 1015, 1030, 1045, 1060))])
        self.assertEqual(json.loads(output.getvalue())["results"][1]["reason"], "waiting")

    def test_retry_cannot_use_stale_approvals_after_slow_starts(self) -> None:
        helper = load_helper()
        apps = [{"desktopId": f"app{i}.desktop"} for i in range(6)]
        store = {"sets": [{"id": "desk", "apps": apps}]}
        now = 1000.0

        def delayed_reply(ws, token, moves, launches):
            nonlocal now
            if launches[0] >= 4:
                now += 60  # Suspended between receiving approval and attempting the start.
            return [self.retry_result(i, "launch", "approved") for i in launches], ""

        def slow_start(*args, **kwargs):
            nonlocal now
            now += 15
            return False, "timed out"

        with (mock.patch.dict(os.environ, self.env, clear=True),
              mock.patch.object(helper, "load_store", return_value=store),
              mock.patch.object(helper, "retry_in_kwin", side_effect=delayed_reply),
              mock.patch.object(helper.time, "time", side_effect=lambda: now),
              mock.patch.object(helper, "launch_desktop_app", side_effect=slow_start) as start,
              mock.patch("sys.stdout", new_callable=io.StringIO) as output,
              mock.patch("sys.stderr")):
            self.assertEqual(helper.main(["retry", "desk", "--token", self.TOKEN, "--json",
                                          *(arg for i in range(6) for arg in ("--launch", str(i + 1)))]), 1)
        self.assertEqual([c.args[0] for c in start.call_args_list], [a["desktopId"] for a in apps[:4]])
        self.assertEqual([r["reason"] for r in json.loads(output.getvalue())["results"][4:]], ["expired", "expired"])

    def test_retry_rechecks_the_saved_set_before_later_starts(self) -> None:
        helper = load_helper()
        apps = [{"desktopId": f"app{i}.desktop"} for i in range(2)]
        original = {"id": "desk", "apps": apps}
        for current in ([], [dict(original, apps=list(reversed(apps)))]):
            store = {"sets": [original]}

            def replace_set(*args, **kwargs):
                store["sets"] = current
                return True, ""

            def approve(ws, token, moves, launches):
                return [self.retry_result(i, "launch", "approved") for i in launches], ""

            with (self.subTest(sets=current), mock.patch.dict(os.environ, self.env, clear=True),
                  mock.patch.object(helper, "load_store", return_value=store),
                  mock.patch.object(helper, "retry_in_kwin", side_effect=approve) as ask,
                  mock.patch.object(helper, "launch_desktop_app", side_effect=replace_set) as start,
                  mock.patch("sys.stdout", new_callable=io.StringIO) as output):
                status = helper.main(["retry", "desk", "--token", self.TOKEN, "--launch", "1", "--launch", "2", "--json"])
                self.assertEqual(status, 1)
                ask.assert_called_once()
                start.assert_called_once()
                self.assertEqual(json.loads(output.getvalue())["results"], [
                    dict(self.retry_result(0, "launch", "requested"), app="app0.desktop"),
                    dict(self.retry_result(1, "launch", "declined", "set-changed"), app="app1.desktop")])

    def test_retry_preserves_moves_when_a_later_launch_gets_no_answer(self) -> None:
        helper = load_helper()
        apps = [{"desktopId": f"app{i}.desktop"} for i in range(3)]
        store = {"sets": [{"id": "desk", "apps": apps}]}
        first = [self.retry_result(0, "move", "moved"), self.retry_result(1, "launch", "approved")]
        with (mock.patch.dict(os.environ, self.env, clear=True),
              mock.patch.object(helper, "load_store", return_value=store),
              mock.patch.object(helper, "retry_in_kwin", side_effect=[(first, ""), (None, "timeout")]) as ask,
              mock.patch.object(helper, "launch_desktop_app", return_value=(True, "")) as start,
              mock.patch("sys.stdout", new_callable=io.StringIO) as output, mock.patch("sys.stderr")):
            status = helper.main(["retry", "desk", "--token", self.TOKEN, "--confirm-moves",
                                  "--move", f"1={self.H1}", "--launch", "2", "--launch", "3", "--json"])
        self.assertEqual(status, 1)
        self.assertEqual([c.args[2:] for c in ask.call_args_list], [([(0, self.H1)], [1]), ([], [2])])
        start.assert_called_once()
        self.assertEqual([r["outcome"] for r in json.loads(output.getvalue())["results"]],
                         ["moved", "requested", "failed"])

    def test_retry_expiry_also_guards_exec_fallback(self) -> None:
        helper = load_helper()
        self.install_entry("editor.desktop")
        make_executable(self.bin_dir / "kstart", "#!/bin/sh\nexit 1\n")
        now = 1000.0

        def slow_failure(*args, **kwargs):
            nonlocal now
            now += 15
            return subprocess.CompletedProcess(args, 1)

        with (mock.patch.object(helper.time, "time", side_effect=lambda: now),
              mock.patch.object(helper.subprocess, "run", side_effect=slow_failure) as start,
              mock.patch.object(helper.subprocess, "Popen") as fallback):
            ok, error = helper.launch_desktop_app("editor.desktop", self.env, expires_at=1010.0)
        self.assertFalse(ok)
        self.assertIn("expired", error)
        start.assert_called_once()
        fallback.assert_not_called()

    def test_retry_reports_an_approved_launch_that_fails(self) -> None:
        self.install_entry("org.kde.kate.desktop")
        saved = self.run_cli("save", "Gone", "--id", "gone", "--app", "org.kde.kate.desktop@left:1:DP-1",
                             "--app", "org.example.Gone.desktop@right:1:DP-1")
        self.assertEqual(saved.returncode, 0, saved.stderr)
        # A kstart that cannot start it either, so no real launcher is ever reached.
        make_executable(self.bin_dir / "kstart", f'#!/bin/sh\necho "$@" >> "{self.root / "kstart.log"}"\nexit 1\n')
        self.fake_retry_kwin({"results": [self.retry_result(1, "launch", "approved")]})
        result = self.run_cli("retry", "gone", "--token", self.TOKEN, "--launch", "2", "--json")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(json.loads(result.stdout)["results"],
                         [dict(self.retry_result(1, "launch", "failed"), app="org.example.Gone.desktop")])
        self.assertIn("failed to launch org.example.Gone.desktop", result.stderr)

    def test_retry_is_unavailable_when_kwin_has_no_retry_action(self) -> None:
        # A placement script from before retries, with or without reviews, registers no such
        # action; kglobalaccel ignores the call and nothing moves or starts.
        self.save_retry_set()
        self.install_logging_kstart()
        calls = self.fake_retry_kwin(None)
        result = self.run_cli("retry", "desk", "--token", self.TOKEN, "--confirm-moves", "--move", f"1={self.H1}",
                              "--launch", "3", "--json")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(json.loads(result.stdout), {"available": False, "reason": "timeout"})
        self.assertIn("retry unavailable", result.stderr)
        self.assertIn("review the set again", result.stderr)
        self.assertEqual(self.retry_side_effects(calls), ([self.RETRY_ACTION], False, [], False, False))

    def test_retry_refuses_replies_outside_the_contract(self) -> None:
        self.save_retry_set()
        self.install_logging_kstart()
        good = {"results": [self.retry_result(0, "move", "moved"), self.retry_result(2, "launch", "approved")]}

        def changed(edit):
            reply = json.loads(json.dumps(good))
            edit(reply)
            return reply

        for name, reply in (
            ("a result too few", changed(lambda r: r["results"].pop())),
            ("a result too many", changed(lambda r: r["results"].append(self.retry_result(1, "launch", "approved")))),
            ("results swapped", changed(lambda r: r["results"].reverse())),
            ("another slot approved", changed(lambda r: r["results"][1].update(index=1))),
            ("a move approved", changed(lambda r: r["results"][0].update(outcome="approved"))),
            ("a launch moved", changed(lambda r: r["results"][1].update(outcome="moved"))),
            ("a launch placed", changed(lambda r: r["results"][1].update(outcome="placed"))),
            ("success with a reason", changed(lambda r: r["results"][1].update(reason="waiting"))),
            ("declined without a reason", changed(lambda r: r["results"][0].update(outcome="declined"))),
            ("an unknown reason", changed(lambda r: r["results"][0].update(outcome="declined", reason="because"))),
            ("a launch reason for a move", changed(lambda r: r["results"][0].update(outcome="declined", reason="not-missing"))),
            ("a window title", changed(lambda r: r["results"][0].update(title="secret.txt - Kate"))),
            ("a list as outcome", changed(lambda r: r["results"][0].update(outcome=[]))),
            ("results not a list", {"results": {"0": "moved"}}),
            ("more than results", changed(lambda r: r.update(token=self.TOKEN))),
        ):
            with self.subTest(name=name):
                calls = self.fake_retry_kwin(reply)
                result = self.run_cli("retry", "desk", "--token", self.TOKEN, "--confirm-moves", "--move", f"1={self.H1}",
                                      "--launch", "3", "--json")
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertEqual(json.loads(result.stdout), {"available": False, "reason": "reply"})
                self.assertNotIn("secret", result.stdout + result.stderr)
                self.assertEqual(self.retry_side_effects(calls)[2], [], "nothing launched on a reply it cannot trust")

    def test_retry_takes_a_late_reply_before_its_request_expires(self) -> None:
        self.save_retry_set()
        self.install_logging_kstart()
        calls = self.fake_retry_kwin({"results": [self.retry_result(2, "launch", "approved")]}, delay=0.8)
        result = self.run_cli("retry", "desk", "--token", self.TOKEN, "--launch", "3", "--json")
        self.wait_for_reply_writer()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.retry_side_effects(calls)[2:], (["--application org.kde.konsole"], False, False))

    def test_retry_launches_nothing_on_a_reply_that_comes_too_late(self) -> None:
        self.save_retry_set()
        self.install_logging_kstart()
        calls = self.fake_retry_kwin({"results": [self.retry_result(2, "launch", "approved")]}, delay=2.0)
        started = time.monotonic()
        result = self.run_cli("retry", "desk", "--token", self.TOKEN, "--launch", "3", "--json")
        elapsed = time.monotonic() - started
        self.wait_for_reply_writer()
        self.assertEqual(result.returncode, 1)
        self.assertEqual(json.loads(result.stdout), {"available": False, "reason": "timeout"})
        self.assertLess(elapsed, 2.0)
        self.assertEqual(self.retry_side_effects(calls)[2:], ([], False, False),
                         "a lost reply launches nothing and leaves nothing behind")

    def test_retry_ignores_a_reply_to_another_request(self) -> None:
        self.save_retry_set()
        self.install_logging_kstart()
        calls = self.fake_retry_kwin({"results": [self.retry_result(2, "launch", "approved")]}, reply_nonce="f" * 24)
        result = self.run_cli("retry", "desk", "--token", self.TOKEN, "--launch", "3", "--json")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(json.loads(result.stdout), {"available": False, "reason": "timeout"})
        self.assertEqual(self.retry_side_effects(calls)[2:], ([], False, False))

    def test_retry_needs_a_private_runtime_directory(self) -> None:
        self.save_retry_set()
        self.install_logging_kstart()
        calls = self.fake_retry_kwin({"results": [self.retry_result(2, "launch", "approved")]})
        shared = self.root / "shared-runtime"
        shared.mkdir(mode=0o755)
        shared.chmod(0o755)
        for runtime in ("", "relative/run", str(shared), str(self.root / "absent")):
            with self.subTest(runtime=runtime):
                result = self.run_cli("retry", "desk", "--token", self.TOKEN, "--launch", "3", "--json",
                                      env_override={"XDG_RUNTIME_DIR": runtime})
                self.assertEqual(result.returncode, 1)
                self.assertEqual(json.loads(result.stdout), {"available": False, "reason": "transport"})
        self.assertFalse(calls.exists(), "KWin is never asked without a private place for the reply")
        self.assertEqual(list(shared.iterdir()), [])
        self.assertEqual(self.retry_side_effects(calls)[2], [])

    def test_retry_of_an_unknown_set_asks_nothing(self) -> None:
        calls = self.fake_retry_kwin({"results": [self.retry_result(0, "launch", "approved")]})
        result = self.run_cli("retry", "nope", "--token", self.TOKEN, "--launch", "1", "--json")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, "")
        self.assertIn("not found", result.stderr)
        self.assertFalse(calls.exists())


if __name__ == "__main__":
    unittest.main()
