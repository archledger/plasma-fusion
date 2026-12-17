#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit and integration tests for packages/gpu-launch/plasma-fusion-gpu-launch.

Run:
    python3 packages/gpu-launch/tests/gpu_launch_test.py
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
import unittest

HELPER_PATH = Path(__file__).resolve().parent.parent / "plasma-fusion-gpu-launch"


def load_helper():
    loader = importlib.machinery.SourceFileLoader("plasma_fusion_gpu_launch", str(HELPER_PATH))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    sys.modules[loader.name] = mod
    loader.exec_module(mod)
    return mod


def make_executable(path: Path, body: str) -> None:
    path.write_text(body, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


class DesktopParsingTest(unittest.TestCase):
    def setUp(self) -> None:
        self.mod = load_helper()
        self.tmp = tempfile.TemporaryDirectory(prefix="pf-gpu-launch-unit-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)

    def test_validates_desktop_ids(self) -> None:
        self.assertTrue(self.mod.is_safe_desktop_id("org.kde.dolphin.desktop"))
        self.assertTrue(self.mod.is_safe_desktop_id("com.valvesoftware.Steam.desktop"))
        self.assertTrue(self.mod.is_safe_desktop_id("my_app-1.0.desktop"))
        for bad in (
            "",
            "org.kde.dolphin",
            ".desktop",
            "..desktop",
            ".hidden.desktop",
            "a..b.desktop",
            "../evil.desktop",
            "sub/app.desktop",
            "app name.desktop",
            "a;id.desktop",
            "a$(id).desktop",
            "a\nb.desktop",
        ):
            self.assertFalse(self.mod.is_safe_desktop_id(bad), f"must reject {bad!r}")

    def test_parses_only_desktop_entry_group_and_ignores_actions(self) -> None:
        df = self.root / "org.example.App.desktop"
        df.write_text(
            "[Desktop Entry]\n"
            "# comment\n"
            "Type=Application\n"
            "Name=Example App\n"
            "Name[de]=Beispiel-App\n"
            "Icon=example-icon\n"
            "DBusActivatable=true\n"
            'Exec="/opt/My App/bin/app" --title="a \\"b\\"" --pct=100%% --name=%c --desk=%k %i %U\n'
            "Path=/var/tmp\n"
            "\n"
            "[Desktop Action new-window]\n"
            "Name=New Window\n"
            "Exec=/usr/bin/wrong-action\n",
            encoding="utf-8",
        )
        entry = self.mod.parse_desktop_entry(df, locale="de_DE.UTF-8")
        self.assertEqual(entry.entry_type, "Application")
        self.assertEqual(entry.name, "Beispiel-App")
        self.assertEqual(entry.icon, "example-icon")
        self.assertEqual(entry.working_dir, "/var/tmp")
        self.assertTrue(entry.dbus_activatable)
        self.assertFalse(entry.terminal)
        argv = self.mod.build_exec_argv(entry)
        self.assertEqual(
            argv,
            [
                "/opt/My App/bin/app",
                '--title=a "b"',
                "--pct=100%",
                "--name=Beispiel-App",
                f"--desk={df}",
                "--icon",
                "example-icon",
            ],
        )

    def test_shell_metacharacters_in_exec_are_literal_arguments(self) -> None:
        df = self.root / "org.example.Safe.desktop"
        df.write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=Safe\n"
            'Exec=/usr/bin/app --arg="$(touch /tmp/pwn);`id`" %F\n',
            encoding="utf-8",
        )
        entry = self.mod.parse_desktop_entry(df)
        argv = self.mod.build_exec_argv(entry)
        self.assertEqual(argv, ["/usr/bin/app", "--arg=$(touch /tmp/pwn);`id`"])

    def test_unescapes_desktop_entry_string_escapes_and_handles_field_codes(self) -> None:
        df = self.root / "org.example.Escapes.desktop"
        df.write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=Esc\\sApp\n"
            "Exec=env FOO=bar /usr/bin/flatpak run --command=app org.example.Escapes @@ %f @@ %m %d %n\n",
            encoding="utf-8",
        )
        entry = self.mod.parse_desktop_entry(df)
        self.assertEqual(entry.name, "Esc App")
        self.assertEqual(
            self.mod.build_exec_argv(entry),
            ["env", "FOO=bar", "/usr/bin/flatpak", "run", "--command=app", "org.example.Escapes", "@@", "@@"],
        )

    def test_rejects_unterminated_quote_or_missing_exec_or_hidden(self) -> None:
        bad_quote = self.root / "badquote.desktop"
        bad_quote.write_text('[Desktop Entry]\nType=Application\nExec="/usr/bin/app\n', encoding="utf-8")
        with self.assertRaises(ValueError):
            self.mod.build_exec_argv(self.mod.parse_desktop_entry(bad_quote))

        no_exec = self.root / "noexec.desktop"
        no_exec.write_text("[Desktop Entry]\nType=Application\nDBusActivatable=true\n", encoding="utf-8")
        with self.assertRaises(ValueError):
            self.mod.build_exec_argv(self.mod.parse_desktop_entry(no_exec))

        hidden = self.root / "hidden.desktop"
        hidden.write_text("[Desktop Entry]\nType=Application\nHidden=true\nExec=/usr/bin/true\n", encoding="utf-8")
        with self.assertRaises(ValueError):
            self.mod.build_exec_argv(self.mod.parse_desktop_entry(hidden))

    def test_find_desktop_file_xdg_precedence_and_vendor_subdirs(self) -> None:
        home = self.root / "home"
        data_home = home / ".local/share"
        sys_share = self.root / "sys/share"
        (data_home / "applications").mkdir(parents=True)
        (sys_share / "applications/kde4").mkdir(parents=True)
        (sys_share / "applications/vendor-suite").mkdir(parents=True)
        (sys_share / "applications/vendor-suite/sub-dir").mkdir(parents=True)

        user_copy = data_home / "applications/org.kde.dolphin.desktop"
        sys_copy = sys_share / "applications/org.kde.dolphin.desktop"
        vendor_copy = sys_share / "applications/kde4/kapp.desktop"
        hyphen_dir_copy = sys_share / "applications/vendor-suite/tool.desktop"
        nested_hyphen_copy = sys_share / "applications/vendor-suite/sub-dir/my-tool.desktop"
        user_copy.write_text("[Desktop Entry]\nType=Application\nExec=user-dolphin\n", encoding="utf-8")
        sys_copy.write_text("[Desktop Entry]\nType=Application\nExec=sys-dolphin\n", encoding="utf-8")
        vendor_copy.write_text("[Desktop Entry]\nType=Application\nExec=kapp\n", encoding="utf-8")
        hyphen_dir_copy.write_text("[Desktop Entry]\nType=Application\nExec=vendor-tool\n", encoding="utf-8")
        nested_hyphen_copy.write_text("[Desktop Entry]\nType=Application\nExec=nested-tool\n", encoding="utf-8")

        env = {"HOME": str(home), "XDG_DATA_HOME": str(data_home), "XDG_DATA_DIRS": str(sys_share)}
        self.assertEqual(self.mod.find_desktop_file("org.kde.dolphin.desktop", env), user_copy)
        self.assertEqual(self.mod.find_desktop_file("kde4-kapp.desktop", env), vendor_copy)
        self.assertEqual(self.mod.find_desktop_file("vendor-suite-tool.desktop", env), hyphen_dir_copy)
        self.assertEqual(self.mod.find_desktop_file("vendor-suite-sub-dir-my-tool.desktop", env), nested_hyphen_copy)
        self.assertIsNone(self.mod.find_desktop_file("a-b-c-d-e-f-g-h-i-j-k-l-m-n.desktop", env))
        self.assertIsNone(self.mod.find_desktop_file("missing.desktop", env))

    def test_switcheroo_list_parser_detects_discrete_gpu_env(self) -> None:
        sample = (
            "Device: 0\n"
            "  Name:        Intel(R) Graphics\n"
            "  Default:     yes\n"
            "  Discrete:    no\n"
            "  Environment: \n"
            "\n"
            "Device: 1\n"
            "  Name:        NVIDIA GeForce RTX 4060\n"
            "  Default:     no\n"
            "  Discrete:    yes\n"
            "  Environment: __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia\n"
        )
        self.assertTrue(self.mod.switcheroo_has_discrete_env(sample))

        single = (
            "Device: 0\n"
            "  Name:        Intel(R) Graphics\n"
            "  Default:     yes\n"
            "  Discrete:    no\n"
            "  Environment: \n"
        )
        self.assertFalse(self.mod.switcheroo_has_discrete_env(single))


class LaunchIntegrationTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="pf-gpu-launch-int-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.home = self.root / "home"
        self.apps = self.home / ".local/share/applications"
        self.bin_dir = self.root / "bin"
        self.work_dir = self.root / "workdir"
        self.apps.mkdir(parents=True)
        self.bin_dir.mkdir(parents=True)
        self.work_dir.mkdir(parents=True)
        self.record = self.root / "record.json"

        # Fake kstart records its argv and GPU env vars, and asserts --application is never used.
        make_executable(
            self.bin_dir / "kstart",
            f"""#!{sys.executable}
import json, os, sys
if "--application" in sys.argv:
    sys.stderr.write("BUG: kstart --application used\\n")
    sys.exit(99)
payload = {{
    "argv": sys.argv[1:],
    "env": {{
        k: os.environ.get(k)
        for k in (
            "DRI_PRIME",
            "__NV_PRIME_RENDER_OFFLOAD",
            "__GLX_VENDOR_LIBRARY_NAME",
            "__VK_LAYER_NV_optimus",
            "SW_MARKER",
        )
        if k in os.environ
    }},
}}
open({str(self.record)!r}, "w", encoding="utf-8").write(json.dumps(payload))
""",
        )

    def _base_env(self) -> dict[str, str]:
        return {
            "HOME": str(self.home),
            "XDG_DATA_HOME": str(self.home / ".local/share"),
            "XDG_DATA_DIRS": str(self.root / "empty-sys"),
            "PATH": f"{self.bin_dir}:/usr/bin:/bin",
        }

    def test_dbus_activatable_app_bypasses_dbus_activation_and_preserves_nvidia_env(self) -> None:
        (self.apps / "org.kde.dolphin.desktop").write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=Dolphin\n"
            "DBusActivatable=true\n"
            "Exec=dolphin --new-window %u\n",
            encoding="utf-8",
        )
        fake_nvidia = self.root / "nvidiactl"
        fake_nvidia.write_text("", encoding="utf-8")
        env = self._base_env()
        env["PF_GPU_LAUNCH_NVIDIA_CTL"] = str(fake_nvidia)

        res = subprocess.run(
            [sys.executable, str(HELPER_PATH), "--no-switcheroo", "org.kde.dolphin.desktop"],
            env=env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(self.record.read_text(encoding="utf-8"))
        self.assertEqual(data["argv"], ["--", "dolphin", "--new-window"])
        self.assertEqual(
            data["env"],
            {
                "DRI_PRIME": "1",
                "__NV_PRIME_RENDER_OFFLOAD": "1",
                "__GLX_VENDOR_LIBRARY_NAME": "nvidia",
                "__VK_LAYER_NV_optimus": "NVIDIA_only",
            },
        )

    def test_mesa_fallback_sets_only_dri_prime_when_no_nvidia(self) -> None:
        (self.apps / "org.kde.kate.desktop").write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=Kate\n"
            "DBusActivatable=true\n"
            "Exec=kate -b %U\n",
            encoding="utf-8",
        )
        env = self._base_env()
        env["PF_GPU_LAUNCH_NVIDIA_CTL"] = str(self.root / "no-such-nvidia")

        res = subprocess.run(
            [sys.executable, str(HELPER_PATH), "--no-switcheroo", "org.kde.kate.desktop"],
            env=env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(self.record.read_text(encoding="utf-8"))
        self.assertEqual(data["argv"], ["--", "kate", "-b"])
        self.assertEqual(data["env"], {"DRI_PRIME": "1"})

    def test_switcherooctl_used_when_discrete_env_present_and_falls_back_when_empty(self) -> None:
        (self.apps / "org.blender.Blender.desktop").write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=Blender\n"
            "DBusActivatable=true\n"
            "Exec=/usr/bin/blender %f\n",
            encoding="utf-8",
        )
        make_executable(
            self.bin_dir / "switcherooctl",
            f"""#!{sys.executable}
import os, sys
if sys.argv[1:] == ["list"]:
    print("Device: 0\\n  Default: yes\\n  Discrete: no\\n  Environment: \\n")
    print("Device: 1\\n  Default: no\\n  Discrete: yes\\n  Environment: SW_MARKER=from_switcheroo DRI_PRIME=1")
    sys.exit(0)
if len(sys.argv) >= 3 and sys.argv[1] == "launch":
    assert sys.argv[2] != "--", "switcherooctl launch does not accept --"
    os.environ["SW_MARKER"] = "from_switcheroo"
    os.environ["DRI_PRIME"] = "1"
    os.execvp(sys.argv[2], sys.argv[2:])
sys.exit(2)
""",
        )
        env = self._base_env()
        env["PF_GPU_LAUNCH_NVIDIA_CTL"] = str(self.root / "no-such-nvidia")
        res = subprocess.run(
            [sys.executable, str(HELPER_PATH), "--switcheroo", "org.blender.Blender.desktop"],
            env=env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(self.record.read_text(encoding="utf-8"))
        self.assertEqual(data["argv"], ["--", "/usr/bin/blender"])
        self.assertEqual(data["env"], {"DRI_PRIME": "1", "SW_MARKER": "from_switcheroo"})

        # Now switcherooctl reports no discrete GPU environment -> must fall back to DRI_PRIME=1.
        make_executable(
            self.bin_dir / "switcherooctl",
            f"""#!{sys.executable}
import sys
if sys.argv[1:] == ["list"]:
    print("Device: 0\\n  Default: yes\\n  Discrete: no\\n  Environment: ")
    sys.exit(0)
sys.exit(1)
""",
        )
        self.record.unlink()
        res2 = subprocess.run(
            [sys.executable, str(HELPER_PATH), "--switcheroo", "org.blender.Blender.desktop"],
            env=env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(res2.returncode, 0, res2.stderr)
        data2 = json.loads(self.record.read_text(encoding="utf-8"))
        self.assertEqual(data2["env"], {"DRI_PRIME": "1"})

    def test_working_directory_path_is_honored_without_shell_interpolation(self) -> None:
        tricky_dir = self.root / "dir with space $HOME"
        tricky_dir.mkdir()
        (self.apps / "org.example.Workdir.desktop").write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=Workdir\n"
            f"Path={tricky_dir}\n"
            "Exec=./run-game --flag\n",
            encoding="utf-8",
        )
        # Replace fake kstart with one that actually executes the wrapped command after `--`.
        cwd_out = self.root / "cwd.txt"
        make_executable(
            tricky_dir / "run-game",
            f"""#!{sys.executable}
import json, os, sys
open({str(cwd_out)!r}, "w", encoding="utf-8").write(json.dumps({{
    "cwd": os.getcwd(),
    "args": sys.argv[1:],
    "dri": os.environ.get("DRI_PRIME"),
}}))
""",
        )
        make_executable(
            self.bin_dir / "kstart",
            f"""#!{sys.executable}
import subprocess, sys
assert sys.argv[1] == "--"
sys.exit(subprocess.call(sys.argv[2:]))
""",
        )
        env = self._base_env()
        env["PF_GPU_LAUNCH_NVIDIA_CTL"] = str(self.root / "no-such-nvidia")
        res = subprocess.run(
            [sys.executable, str(HELPER_PATH), "--no-switcheroo", "org.example.Workdir.desktop"],
            env=env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        got = json.loads(cwd_out.read_text(encoding="utf-8"))
        self.assertEqual(got["cwd"], str(tricky_dir))
        self.assertEqual(got["args"], ["--flag"])
        self.assertEqual(got["dri"], "1")

    def test_rejects_invalid_app_id_and_missing_desktop_file(self) -> None:
        env = self._base_env()
        r1 = subprocess.run(
            [sys.executable, str(HELPER_PATH), "--no-switcheroo", "../evil.desktop"],
            env=env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertNotEqual(r1.returncode, 0)
        r2 = subprocess.run(
            [sys.executable, str(HELPER_PATH), "--no-switcheroo", "no.such.app.desktop"],
            env=env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertNotEqual(r2.returncode, 0)

    def test_terminal_app_wraps_with_terminal_emulator(self) -> None:
        (self.apps / "org.example.Term.desktop").write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=TermApp\n"
            "Terminal=true\n"
            "Exec=htop -C\n",
            encoding="utf-8",
        )
        make_executable(self.bin_dir / "konsole", "#!/bin/sh\nexit 0\n")
        env = self._base_env()
        env["PF_GPU_LAUNCH_NVIDIA_CTL"] = str(self.root / "no-such-nvidia")
        res = subprocess.run(
            [sys.executable, str(HELPER_PATH), "--no-switcheroo", "org.example.Term.desktop"],
            env=env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(self.record.read_text(encoding="utf-8"))
        self.assertEqual(data["argv"], ["--", str(self.bin_dir / "konsole"), "-e", "htop", "-C"])
        self.assertEqual(data["env"], {"DRI_PRIME": "1"})


if __name__ == "__main__":
    unittest.main()
