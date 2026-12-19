#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit and CLI tests for plasma-fusion-camera-kill.

    TMPDIR=/var/tmp python3 -B packages/privacy-killswitch/tests/camera_kill_test.py

Verifies status, enable, disable, toggle, --no-restart, --dry-run, -h/--help,
O_NOFOLLOW symlink refusal on config file and parent directories, unmanaged-file
protection, 0600 atomic drop-in permissions, PipeWire camera link discovery and
disconnection via fake pw-dump/pw-link/systemctl shims, and strict ASCII JSON output.
"""

from __future__ import annotations

import json
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import unittest


HELPER_PATH = Path(__file__).resolve().parent.parent / "plasma-fusion-camera-kill"
MARKER = "# Managed by plasma-fusion-camera-kill"

SAMPLE_PW_DUMP = [
    {
        "id": 77,
        "type": "PipeWire:Interface:Node",
        "info": {
            "props": {
                "node.name": "v4l2_input.pci-0000_02_00.0-usb-0_2_1.0",
                "node.description": "Integrated Camera (V4L2)",
                "media.class": "Video/Source",
                "media.role": "Camera",
                "device.api": "v4l2",
            }
        },
    },
    {
        "id": 79,
        "type": "PipeWire:Interface:Node",
        "info": {
            "props": {
                "node.name": "libcamera_input._base_soc_cam0",
                "node.description": "Front Camera (libcamera)",
                "media.class": "Video/Source",
                "device.api": "libcamera",
            }
        },
    },
    {
        "id": 90,
        "type": "PipeWire:Interface:Node",
        "info": {
            "props": {
                "node.name": "alsa_input.pci-0000_00_1f.3.analog-stereo",
                "media.class": "Audio/Source",
                "device.api": "alsa",
            }
        },
    },
    {
        "id": 120,
        "type": "PipeWire:Interface:Node",
        "info": {
            "props": {
                "node.name": "webrtc-stream",
                "application.name": "Firefox",
                "media.class": "Stream/Input/Video",
            }
        },
    },
    {
        "id": 201,
        "type": "PipeWire:Interface:Link",
        "info": {
            "output-node-id": 77,
            "output-port-id": 78,
            "input-node-id": 120,
            "input-port-id": 121,
            "state": "active",
        },
    },
    {
        "id": 202,
        "type": "PipeWire:Interface:Link",
        "info": {
            "output-node-id": 79,
            "output-port-id": 80,
            "input-node-id": 120,
            "input-port-id": 122,
            "state": "paused",
        },
    },
    # Non-camera audio link must NOT be counted or disconnected.
    {
        "id": 203,
        "type": "PipeWire:Interface:Link",
        "info": {
            "output-node-id": 90,
            "output-port-id": 91,
            "input-node-id": 120,
            "input-port-id": 123,
            "state": "active",
        },
    },
    # Errored camera link must NOT be counted as active.
    {
        "id": 204,
        "type": "PipeWire:Interface:Link",
        "info": {
            "output-node-id": 77,
            "output-port-id": 78,
            "input-node-id": 120,
            "input-port-id": 124,
            "state": "error",
        },
    },
]


def _write_exec(path: Path, body: str) -> None:
    path.write_text(body, encoding="utf-8")
    path.chmod(0o755)


class CameraKillTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="v012-3b-camkill-")
        self.root = Path(self._tmp.name)
        self.xdg_config = self.root / "config"
        self.xdg_config.mkdir(mode=0o700)
        self.bin_dir = self.root / "bin"
        self.bin_dir.mkdir(mode=0o755)
        self.log_file = self.root / "commands.log"
        self.pw_dump_file = self.root / "pw_dump.json"
        self.pw_dump_file.write_text(json.dumps(SAMPLE_PW_DUMP), encoding="utf-8")
        self.systemctl_rc = 0
        self._install_shims()

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _install_shims(self, *, include_pw_dump: bool = True, systemctl_rc: int = 0) -> None:
        for p in self.bin_dir.iterdir():
            p.unlink()
        if include_pw_dump:
            _write_exec(
                self.bin_dir / "pw-dump",
                f"#!{sys.executable}\n"
                "import pathlib, sys\n"
                f"sys.stdout.write(pathlib.Path({str(self.pw_dump_file)!r}).read_text(encoding='utf-8'))\n",
            )
        _write_exec(
            self.bin_dir / "pw-link",
            f"#!{sys.executable}\n"
            "import pathlib, sys\n"
            f"with pathlib.Path({str(self.log_file)!r}).open('a', encoding='utf-8') as f:\n"
            "    f.write('pw-link ' + ' '.join(sys.argv[1:]) + '\\n')\n",
        )
        _write_exec(
            self.bin_dir / "systemctl",
            f"#!{sys.executable}\n"
            "import pathlib, sys\n"
            f"with pathlib.Path({str(self.log_file)!r}).open('a', encoding='utf-8') as f:\n"
            "    f.write('systemctl ' + ' '.join(sys.argv[1:]) + '\\n')\n"
            f"sys.exit({int(systemctl_rc)})\n",
        )

    def _env(self, *, bare_path: bool = False) -> dict[str, str]:
        env = {
            "HOME": str(self.root),
            "XDG_CONFIG_HOME": str(self.xdg_config),
            "PATH": str(self.bin_dir) if bare_path else f"{self.bin_dir}:/usr/bin:/bin",
        }
        return env

    def _run(self, *args: str, bare_path: bool = False) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, "-B", str(HELPER_PATH), *args],
            env=self._env(bare_path=bare_path),
            capture_output=True,
            text=True,
            check=False,
            timeout=10,
        )

    def _logged_commands(self) -> list[str]:
        if not self.log_file.exists():
            return []
        return [line for line in self.log_file.read_text(encoding="utf-8").splitlines() if line]

    @property
    def conf_path(self) -> Path:
        return self.xdg_config / "wireplumber" / "wireplumber.conf.d" / "99-plasmafusion-camera-kill.conf"

    def test_executable_mode_and_spdx_header(self) -> None:
        self.assertTrue(HELPER_PATH.exists(), "helper file must exist")
        mode = HELPER_PATH.stat().st_mode
        self.assertTrue(mode & stat.S_IXUSR, "helper must be executable (0755)")
        head = HELPER_PATH.read_text(encoding="utf-8").splitlines()[:5]
        # Accept both #!/usr/bin/python3 and store-rewritten shebangs (e.g. Nix patchShebangs).
        self.assertTrue(
            head[0].startswith("#!") and "python3" in head[0],
            f"expected a python3 shebang, got {head[0]!r}",
        )
        spdx_tag = "SPDX-" + "License-Identifier: GPL-2.0-or-later"
        self.assertTrue(any(spdx_tag in line for line in head))

    def test_help_flags_exit_zero_offline(self) -> None:
        for argv in (("--help",), ("-h",), ("status", "--help"), ("enable", "-h"), ("disable", "--help"), ("toggle", "-h")):
            res = self._run(*argv)
            self.assertEqual(res.returncode, 0, f"expected exit 0 for {argv}: {res.stderr}")
            self.assertIn("usage", res.stdout.lower())

    def test_status_initially_false_and_counts_active_camera_links(self) -> None:
        res = self._run("status")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertTrue(res.stdout.isascii(), "stdout must be pure ASCII JSON")
        data = json.loads(res.stdout)
        self.assertEqual(data["status"], "ok")
        self.assertIs(data["cameraKilled"], False)
        self.assertEqual(data["configPath"], str(self.conf_path))
        self.assertEqual(data["activeCameraLinks"], 2)

    def test_status_without_pw_dump_degrades_gracefully(self) -> None:
        self._install_shims(include_pw_dump=False)
        res = self._run("status", bare_path=True)
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        self.assertEqual(data["status"], "ok")
        self.assertIs(data["cameraKilled"], False)
        self.assertEqual(data["activeCameraLinks"], 0)

    def test_enable_writes_0600_dropin_disconnects_camera_links_and_restarts(self) -> None:
        res = self._run("enable")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertTrue(res.stdout.isascii())
        data = json.loads(res.stdout)
        self.assertEqual(data["status"], "ok")
        self.assertIs(data["cameraKilled"], True)
        self.assertEqual(data["disconnectedLinks"], 2)
        self.assertIs(data["restarted"], True)

        self.assertTrue(self.conf_path.is_file())
        self.assertFalse(self.conf_path.is_symlink())
        self.assertEqual(stat.S_IMODE(self.conf_path.stat().st_mode), 0o600)
        text = self.conf_path.read_text(encoding="utf-8")
        self.assertTrue(text.startswith(MARKER + "\n"))
        self.assertIn("monitor.v4l2.rules", text)
        self.assertIn("monitor.libcamera.rules", text)
        self.assertIn("~v4l2_input.*", text)
        self.assertIn("~libcamera_input.*", text)
        self.assertIn("node.disabled = true", text)

        cmds = self._logged_commands()
        self.assertIn("pw-link -d 78 121", cmds)
        self.assertIn("pw-link -d 80 122", cmds)
        # Non-camera audio link 91->123 and errored link 78->124 must not be touched.
        self.assertNotIn("pw-link -d 91 123", cmds)
        self.assertNotIn("pw-link -d 78 124", cmds)
        self.assertEqual(cmds[-1], "systemctl --user restart wireplumber")

        # Status now reports cameraKilled = True.
        status_res = self._run("status")
        self.assertEqual(status_res.returncode, 0)
        self.assertIs(json.loads(status_res.stdout)["cameraKilled"], True)

    def test_enable_and_disable_with_no_restart(self) -> None:
        res = self._run("enable", "--no-restart")
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        self.assertIs(data["cameraKilled"], True)
        self.assertIs(data["restarted"], False)
        self.assertNotIn("systemctl --user restart wireplumber", self._logged_commands())

        dis = self._run("disable", "--no-restart")
        self.assertEqual(dis.returncode, 0, dis.stderr)
        dis_data = json.loads(dis.stdout)
        self.assertEqual(dis_data["status"], "ok")
        self.assertIs(dis_data["cameraKilled"], False)
        self.assertIs(dis_data["restarted"], False)
        self.assertFalse(self.conf_path.exists())
        self.assertNotIn("systemctl --user restart wireplumber", self._logged_commands())

    def test_dry_run_makes_zero_fs_or_process_changes(self) -> None:
        res = self._run("enable", "--dry-run")
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        self.assertEqual(data["status"], "ok")
        self.assertIs(data["dryRun"], True)
        self.assertFalse(self.conf_path.exists())
        self.assertEqual(self._logged_commands(), [])

        # Enable for real, then test disable --dry-run.
        self.assertEqual(self._run("enable", "--no-restart").returncode, 0)
        self.log_file.unlink(missing_ok=True)
        dis = self._run("disable", "--dry-run")
        self.assertEqual(dis.returncode, 0, dis.stderr)
        dis_data = json.loads(dis.stdout)
        self.assertIs(dis_data["dryRun"], True)
        self.assertTrue(self.conf_path.exists())
        self.assertEqual(self._logged_commands(), [])

    def test_toggle_flips_state_both_directions(self) -> None:
        first = self._run("toggle", "--no-restart")
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertIs(json.loads(first.stdout)["cameraKilled"], True)
        self.assertTrue(self.conf_path.exists())

        second = self._run("toggle", "--no-restart")
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertIs(json.loads(second.stdout)["cameraKilled"], False)
        self.assertFalse(self.conf_path.exists())

    def test_flock_serializes_mutations_and_refuses_symlink_lock(self) -> None:
        import fcntl
        import os
        import time

        lock_path = self.xdg_config / "plasmafusion-camera-kill.lock"
        fd = os.open(str(lock_path), os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        fcntl.flock(fd, fcntl.LOCK_EX)
        proc = subprocess.Popen(
            [sys.executable, "-B", str(HELPER_PATH), "enable", "--no-restart"],
            env=self._env(),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            time.sleep(0.15)
            self.assertIsNone(proc.poll(), "enable must wait while camera-kill lock is held")
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)
        stdout, stderr = proc.communicate(timeout=10)
        self.assertEqual(proc.returncode, 0, stderr)
        self.assertIs(json.loads(stdout)["cameraKilled"], True)

        # Symlinked lock file is refused cleanly.
        lock_path.unlink()
        decoy = self.root / "decoy.lock"
        decoy.write_text("", encoding="utf-8")
        lock_path.symlink_to(decoy)
        res = self._run("disable", "--no-restart")
        self.assertNotEqual(res.returncode, 0)
        self.assertEqual(json.loads(res.stdout)["code"], "symlink_refused")
        lock_path.unlink()

    def test_disable_removes_only_managed_file_and_keeps_siblings(self) -> None:
        self.assertEqual(self._run("enable", "--no-restart").returncode, 0)
        sibling = self.conf_path.parent / "50-user-custom.conf"
        sibling.write_text("# user rule\n", encoding="utf-8")

        res = self._run("disable")
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        self.assertIs(data["cameraKilled"], False)
        self.assertIs(data["restarted"], True)
        self.assertFalse(self.conf_path.exists())
        self.assertTrue(sibling.exists())

    def test_disable_refuses_unmanaged_file(self) -> None:
        self.conf_path.parent.mkdir(parents=True, exist_ok=True)
        self.conf_path.write_text("# manually authored by user\n", encoding="utf-8")

        res = self._run("disable", "--no-restart")
        self.assertNotEqual(res.returncode, 0)
        data = json.loads(res.stdout)
        self.assertEqual(data["status"], "error")
        self.assertEqual(data["code"], "unmanaged_file")
        self.assertTrue(self.conf_path.exists())

    def test_enable_refuses_unmanaged_file(self) -> None:
        self.conf_path.parent.mkdir(parents=True, exist_ok=True)
        self.conf_path.write_text("# manually authored by user\n", encoding="utf-8")

        res = self._run("enable", "--no-restart")
        self.assertNotEqual(res.returncode, 0)
        data = json.loads(res.stdout)
        self.assertEqual(data["status"], "error")
        self.assertEqual(data["code"], "unmanaged_file")

    def test_symlink_config_file_refused_on_all_commands(self) -> None:
        target = self.root / "decoy.txt"
        target.write_text(MARKER + "\n", encoding="utf-8")
        self.conf_path.parent.mkdir(parents=True, exist_ok=True)
        self.conf_path.symlink_to(target)

        for cmd in (("status",), ("enable", "--no-restart"), ("disable", "--no-restart"), ("toggle", "--no-restart")):
            res = self._run(*cmd)
            self.assertNotEqual(res.returncode, 0, f"symlink must be refused for {cmd}")
            data = json.loads(res.stdout)
            self.assertEqual(data["status"], "error")
            self.assertEqual(data["code"], "symlink_refused")
        self.assertTrue(target.exists(), "symlink target must remain untouched")

    def test_symlink_parent_directory_refused(self) -> None:
        real_dir = self.root / "real_wp"
        real_dir.mkdir(mode=0o700)
        (self.xdg_config / "wireplumber").symlink_to(real_dir)

        for cmd in (("status",), ("enable", "--no-restart"), ("disable", "--no-restart")):
            res = self._run(*cmd)
            self.assertNotEqual(res.returncode, 0, f"parent symlink must be refused for {cmd}")
            data = json.loads(res.stdout)
            self.assertEqual(data["status"], "error")
            self.assertEqual(data["code"], "symlink_refused")

    def test_symlink_conf_d_directory_refused(self) -> None:
        real_dir = self.root / "real_conf_d"
        real_dir.mkdir(mode=0o700)
        wp_dir = self.xdg_config / "wireplumber"
        wp_dir.mkdir(mode=0o700)
        (wp_dir / "wireplumber.conf.d").symlink_to(real_dir)

        for cmd in (("status",), ("enable", "--no-restart"), ("disable", "--no-restart")):
            res = self._run(*cmd)
            self.assertNotEqual(res.returncode, 0, f"conf.d symlink must be refused for {cmd}")
            data = json.loads(res.stdout)
            self.assertEqual(data["status"], "error")
            self.assertEqual(data["code"], "symlink_refused")

    def test_disable_when_already_inactive_skips_restart(self) -> None:
        res = self._run("disable")
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        self.assertIs(data["cameraKilled"], False)
        self.assertIs(data["changed"], False)
        self.assertIs(data["restarted"], False)
        self.assertEqual(self._logged_commands(), [])

    def test_relative_xdg_config_home_falls_back_to_home_config(self) -> None:
        env = self._env()
        env["XDG_CONFIG_HOME"] = "relative/path"
        res = subprocess.run(
            [sys.executable, "-B", str(HELPER_PATH), "status"],
            env=env,
            capture_output=True,
            text=True,
            check=False,
            timeout=10,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        expected = str(self.root / ".config" / "wireplumber" / "wireplumber.conf.d" / "99-plasmafusion-camera-kill.conf")
        self.assertEqual(data["configPath"], expected)

    def test_non_ascii_config_home_emits_ascii_json(self) -> None:
        unicode_cfg = self.root / "cfg-\u00e9-\u2603"
        unicode_cfg.mkdir(mode=0o700)
        env = self._env()
        env["XDG_CONFIG_HOME"] = str(unicode_cfg)
        res = subprocess.run(
            [sys.executable, "-B", str(HELPER_PATH), "status"],
            env=env,
            capture_output=True,
            text=True,
            check=False,
            timeout=10,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertTrue(res.stdout.isascii(), "JSON output must stay pure ASCII")
        data = json.loads(res.stdout)
        self.assertEqual(data["status"], "ok")
        self.assertIn("cfg-\u00e9-\u2603", data["configPath"])

    def test_systemctl_failure_rolls_back_enable_and_keeps_disable_retryable(self) -> None:
        # 1. Failed WirePlumber restart during enable rolls back newly written drop-in and reports error.
        self._install_shims(systemctl_rc=1)
        res = self._run("enable")
        self.assertNotEqual(res.returncode, 0)
        data = json.loads(res.stdout)
        self.assertEqual(data["status"], "error")
        self.assertEqual(data["code"], "restart_failed")
        self.assertFalse(self.conf_path.exists(), "failed initial enable must roll back drop-in")
        self.assertIs(json.loads(self._run("status").stdout)["cameraKilled"], False)

        # 2. Enable cleanly, then fail WirePlumber restart during disable: drop-in is restored so
        # status remains blocked and a subsequent disable retries the restart cleanly!
        self._install_shims(systemctl_rc=0)
        self.assertEqual(self._run("enable").returncode, 0)
        self.assertTrue(self.conf_path.exists())

        self._install_shims(systemctl_rc=1)
        self.log_file.unlink(missing_ok=True)
        dis_fail = self._run("disable")
        self.assertNotEqual(dis_fail.returncode, 0)
        dis_fail_data = json.loads(dis_fail.stdout)
        self.assertEqual(dis_fail_data["status"], "error")
        self.assertEqual(dis_fail_data["code"], "restart_failed")
        self.assertTrue(self.conf_path.exists(), "failed disable must restore drop-in for retry")
        self.assertIs(json.loads(self._run("status").stdout)["cameraKilled"], True)

        # Retry disable after WirePlumber recovers: MUST issue restart and remove drop-in.
        self._install_shims(systemctl_rc=0)
        self.log_file.unlink(missing_ok=True)
        dis_retry = self._run("disable")
        self.assertEqual(dis_retry.returncode, 0, dis_retry.stderr)
        dis_retry_data = json.loads(dis_retry.stdout)
        self.assertEqual(dis_retry_data["status"], "ok")
        self.assertIs(dis_retry_data["cameraKilled"], False)
        self.assertIs(dis_retry_data["restarted"], True)
        self.assertIn("systemctl --user restart wireplumber", self._logged_commands())
        self.assertFalse(self.conf_path.exists())

    def test_no_shell_true_in_helper_source(self) -> None:
        source = HELPER_PATH.read_text(encoding="utf-8")
        self.assertNotIn("shell=True", source)


if __name__ == "__main__":
    unittest.main(verbosity=2)
