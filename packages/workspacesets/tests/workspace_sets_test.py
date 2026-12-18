#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit and integration tests for packages/workspacesets/plasma-fusion-workspace-set.

Run:
    TMPDIR=/var/tmp python3 -B packages/workspacesets/tests/workspace_sets_test.py
"""

from __future__ import annotations

import importlib.machinery
import importlib.util
import json
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import time
import unittest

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
        for d in (self.home, self.config_home, self.data_home, self.bin_dir):
            d.mkdir(parents=True, exist_ok=True)
        self.env = {
            "HOME": str(self.home),
            "XDG_CONFIG_HOME": str(self.config_home),
            "XDG_DATA_HOME": str(self.data_home),
            "XDG_DATA_DIRS": str(self.data_home),
            "PATH": f"{self.bin_dir}:/usr/bin:/bin",
            "DBUS_SESSION_BUS_ADDRESS": "unix:path=/tmp/fake-bus",
        }
        self.store_path = self.config_home / "plasmafusion-workspacesets.json"
        self.ipc_path = self.config_home / "plasmafusion-workspacesets-ipc.ini"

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
        for cmd in (("--help",), ("-h",), ("list", "--help"), ("show", "--help"), ("save", "--help"), ("open", "--help"), ("remove", "--help")):
            res = self.run_cli(*cmd)
            self.assertEqual(res.returncode, 0, f"{cmd} failed: {res.stderr}")
            self.assertTrue(res.stdout.strip(), f"{cmd} must print help to stdout")

        for bad in (
            ("--bogus",),
            ("--help", "--bogus"),
            ("--bogus", "--help"),
            ("list", "--help", "--bogus"),
            ("list", "--bogus"),
            ("show", "coding", "--bogus"),
            ("open", "coding", "--bogus"),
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
            f"#!/usr/bin/python3\nfrom pathlib import Path\nwith Path({str(sycoca_log)!r}).open('a') as f: f.write('ran\\n')\n",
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
        # Fake busctl simulates KWin reading [Capture] RequestNonce and writing ResponseNonce + Payload.
        make_executable(
            self.bin_dir / "busctl",
            f"""#!/usr/bin/python3
import json, sys
from pathlib import Path

Path({str(bus_log)!r}).write_text(json.dumps(sys.argv[1:]), encoding="utf-8")
ini = Path({str(self.ipc_path)!r})
nonce = ""
for line in ini.read_text(encoding="utf-8").splitlines():
    if line.startswith("RequestNonce="):
        nonce = line.split("=", 1)[1].strip()
payload = json.dumps({{
    "apps": [
        {{"desktopId": "org.kde.konsole.desktop", "desktop": 1, "screen": "DP-1", "x": 0.0, "y": 0.0, "width": 0.5, "height": 1.0}},
        {{"desktopId": "org.kde.kate.desktop", "desktop": 1, "screen": "DP-1", "x": 0.5, "y": 0.0, "width": 0.5, "height": 0.5}},
        {{"desktopId": "org.mozilla.firefox.desktop", "desktop": 1, "screen": "DP-1", "x": 0.5, "y": 0.5, "width": 0.5, "height": 0.5}},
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

    def test_open_reuse_and_new_modes_with_kstart_and_exec_fallback(self) -> None:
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
            "#!/usr/bin/python3\n"
            "import json, sys\n"
            "from pathlib import Path\n"
            f"with Path({str(kstart_log)!r}).open('a', encoding='utf-8') as f:\n"
            "    f.write(json.dumps(sys.argv[1:]) + '\\n')\n",
        )
        # Fake busctl simulates KWin matching app 0 when Reuse=true.
        make_executable(
            self.bin_dir / "busctl",
            f"""#!/usr/bin/python3
import json
from pathlib import Path

ini = Path({str(self.ipc_path)!r})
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
        launches = [json.loads(ln) for ln in kstart_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(launches, [["--application", "org.kde.kate"], ["--application", "org.kde.dolphin"]])
        ipc_text = self.ipc_path.read_text(encoding="utf-8")
        self.assertIn("[Apply]", ipc_text)
        self.assertIn("Reuse=true", ipc_text)

        # --new: Reuse=false, all 3 apps launched.
        kstart_log.unlink()
        res_new = self.run_cli("open", "trio", "--new")
        self.assertEqual(res_new.returncode, 0, res_new.stderr)
        launches_new = [json.loads(ln) for ln in kstart_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(
            launches_new,
            [["--application", "org.kde.konsole"], ["--application", "org.kde.kate"], ["--application", "org.kde.dolphin"]],
        )
        self.assertIn("Reuse=false", self.ipc_path.read_text(encoding="utf-8"))

        # Fallback without kstart: shell-free .desktop Exec= launch.
        (self.bin_dir / "kstart").unlink()
        fallback_out = self.root / "fallback.log"
        probe_bin = self.bin_dir / "probe-app"
        make_executable(
            probe_bin,
            "#!/usr/bin/python3\n"
            "import json, sys\n"
            "from pathlib import Path\n"
            f"with Path({str(fallback_out)!r}).open('a', encoding='utf-8') as f:\n"
            "    f.write(json.dumps(sys.argv[1:]) + '\\n')\n",
        )
        apps_dir = self.data_home / "applications"
        apps_dir.mkdir(parents=True, exist_ok=True)
        (apps_dir / "org.example.probe.desktop").write_text(
            f'[Desktop Entry]\nType=Application\nName=Probe App\nExec="{probe_bin}" --tag "$(touch /tmp/nope)" --name %c %U\n',
            encoding="utf-8",
        )
        self.assertEqual(self.run_cli("save", "Fallback", "--id", "fallback", "--app", "org.example.probe.desktop@full").returncode, 0)
        res_fb = self.run_cli("open", "fallback", "--new", env_override={"PATH": f"{self.bin_dir}:/bin"})
        self.assertEqual(res_fb.returncode, 0, res_fb.stderr)
        deadline = time.monotonic() + 3.0
        while not fallback_out.exists() and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertTrue(fallback_out.exists(), "fallback .desktop Exec= launcher did not run")
        args_seen = json.loads(fallback_out.read_text(encoding="utf-8").splitlines()[0])
        self.assertEqual(args_seen, ["--tag", "$(touch /tmp/nope)", "--name", "Probe App"])

    def test_auto_slug_plain_output_and_symlink_ipc_refusal(self) -> None:
        res = self.run_cli("save", "Morning Routine!", "--app", "org.kde.konsole.desktop@left")
        self.assertEqual(res.returncode, 0, res.stderr)
        res_list = self.run_cli("list")
        self.assertEqual(res_list.returncode, 0, res_list.stderr)
        self.assertIn("morning-routine\tMorning Routine!\t1 app", res_list.stdout)

        res_show = self.run_cli("show", "morning-routine")
        self.assertEqual(res_show.returncode, 0, res_show.stderr)
        self.assertIn("Name: Morning Routine!", res_show.stdout)

        # Symlink IPC file must be refused on open.
        decoy = self.root / "decoy.ini"
        decoy.write_text("", encoding="utf-8")
        if self.ipc_path.exists():
            self.ipc_path.unlink()
        self.ipc_path.symlink_to(decoy)
        res_open = self.run_cli("open", "morning-routine", "--new")
        self.assertNotEqual(res_open.returncode, 0)
        self.assertIn("symbolic link", res_open.stderr)


if __name__ == "__main__":
    unittest.main()
