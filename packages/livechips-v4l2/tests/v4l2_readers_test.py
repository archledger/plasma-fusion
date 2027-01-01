#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offline unit tests for packages/livechips-v4l2/plasma-fusion-v4l2-readers."""

from __future__ import annotations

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
import unittest
from unittest.mock import patch

HELPER = Path(__file__).resolve().parents[1] / "plasma-fusion-v4l2-readers"


def load_helper_module():
    loader = importlib.machinery.SourceFileLoader("plasma_fusion_v4l2_readers", str(HELPER))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


def make_proc_entry(
    proc_root: Path,
    pid: int,
    *,
    fds: dict[str, str] | None = None,
    comm: str | None = None,
    cmdline: list[str] | None = None,
    cgroup: str | None = None,
    flatpak_info: str | None = None,
    exe_target: str | None = None,
    fd_dir_mode: int | None = None,
) -> Path:
    pdir = proc_root / str(pid)
    pdir.mkdir(parents=True, exist_ok=True)
    if comm is not None:
        (pdir / "comm").write_text(comm + "\n", encoding="utf-8")
    if cmdline is not None:
        (pdir / "cmdline").write_bytes(b"\x00".join(a.encode("utf-8") for a in cmdline) + b"\x00")
    if cgroup is not None:
        (pdir / "cgroup").write_text(cgroup, encoding="utf-8")
    if flatpak_info is not None:
        rdir = pdir / "root"
        rdir.mkdir(exist_ok=True)
        (rdir / ".flatpak-info").write_text(flatpak_info, encoding="utf-8")
    if exe_target is not None:
        os.symlink(exe_target, pdir / "exe")
    if fds is not None:
        fddir = pdir / "fd"
        fddir.mkdir(exist_ok=True)
        for fd_name, target in fds.items():
            os.symlink(target, fddir / fd_name)
        if fd_dir_mode is not None:
            os.chmod(fddir, fd_dir_mode)
    return pdir


def make_sys_video(sys_root: Path, index: int, name: str | None = None) -> Path:
    vdir = sys_root / "class" / "video4linux" / f"video{index}"
    vdir.mkdir(parents=True, exist_ok=True)
    if name is not None:
        (vdir / "name").write_text(name + "\n", encoding="utf-8")
    return vdir


class V4l2ReadersTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="v012-3a-v4l2-")
        self.root = Path(self.tmp.name)
        self.proc = self.root / "proc"
        self.sys = self.root / "sys"
        self.proc.mkdir()
        self.sys.mkdir()

    def tearDown(self) -> None:
        # Restore permissions on any locked test directories before cleanup.
        for path in self.proc.rglob("fd"):
            try:
                os.chmod(path, 0o700)
            except OSError:
                pass
        self.tmp.cleanup()

    def run_cli(self, *extra: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, "-B", str(HELPER), "--proc-root", str(self.proc), "--sys-root", str(self.sys), *extra],
            capture_output=True,
            text=True,
            check=False,
        )

    def test_helper_is_executable_with_spdx(self) -> None:
        self.assertTrue(HELPER.is_file(), f"missing helper: {HELPER}")
        mode = HELPER.stat().st_mode
        self.assertTrue(bool(mode & stat.S_IXUSR), "helper must be executable (0755)")
        head = HELPER.read_text(encoding="utf-8").splitlines()[:5]
        self.assertIn("SPDX-" "License-Identifier: GPL-2.0-or-later", "\n".join(head))

    def test_fast_early_exit_without_video4linux_devices(self) -> None:
        # Even if proc_root is unreadable, absence of /sys/class/video4linux/video* exits [] fast.
        make_proc_entry(self.proc, 1234, fds={"3": "/dev/video0"}, comm="ffmpeg")
        res = self.run_cli()
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(json.loads(res.stdout), [])

        # Empty video4linux dir (or non-video entries like v4l-subdev0) also exits [].
        (self.sys / "class" / "video4linux" / "v4l-subdev0").mkdir(parents=True)
        res2 = self.run_cli()
        self.assertEqual(res2.returncode, 0, res2.stderr)
        self.assertEqual(json.loads(res2.stdout), [])

    def test_idle_poll_skips_option_parsing_and_result_formatting(self) -> None:
        make_sys_video(self.sys, 0)
        make_proc_entry(self.proc, 1234, fds={"3": "/dev/null"}, comm="editor")
        with patch.dict(sys.modules):
            optional = {"argparse", "json", "unicodedata"}
            for name in optional:
                sys.modules.pop(name, None)
            helper = load_helper_module()
            scan = helper.scan_v4l2_readers

            def poll(proc: Path, sysfs: Path):
                self.assertEqual((proc, sysfs), (Path("/proc"), Path("/sys")))
                return scan(self.proc, self.sys)

            with patch.object(helper, "scan_v4l2_readers", poll), patch.object(sys, "stdout", io.StringIO()) as output:
                self.assertEqual(helper.main([]), 0)
            self.assertEqual(output.getvalue(), "[]\n")
            self.assertFalse(optional.intersection(sys.modules))

    def test_invalid_option_never_falls_back_to_a_live_scan(self) -> None:
        helper = load_helper_module()
        with patch.object(helper, "scan_v4l2_readers") as scan, patch.object(sys, "stderr", io.StringIO()):
            with self.assertRaises(SystemExit) as error:
                helper.main(["--unknown"])
            self.assertEqual(error.exception.code, 2)
            scan.assert_not_called()

    def test_detects_v4l2_reader_without_opening_device(self) -> None:
        # Symlink target /dev/video9999 does not exist on host: proves os.readlink() is used and open() is never called.
        make_sys_video(self.sys, 9999, "USB Camera")
        make_proc_entry(
            self.proc,
            1234,
            fds={"3": "/dev/video9999", "4": "/dev/null", "5": "pipe:[999]", "6": "/dev/video9999"},
            comm="ffmpeg",
            cmdline=["/usr/bin/ffmpeg", "-f", "v4l2", "-i", "/dev/video9999"],
        )
        res = self.run_cli()
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        self.assertEqual(
            data,
            [{"pid": 1234, "app": "ffmpeg", "appId": "", "device": "/dev/video9999", "camera": "USB Camera"}],
        )

    def test_skips_pipewire_wireplumber_and_portal_daemons(self) -> None:
        make_sys_video(self.sys, 0, "Integrated Camera")
        # Including 15-char Linux comm truncation for long daemon names!
        daemons = [
            (100, "pipewire", ["/usr/bin/pipewire"]),
            (101, "wireplumber", ["/usr/bin/wireplumber"]),
            (102, "pipewire-media-", ["/usr/bin/pipewire-media-session"]),
            (103, "xdg-desktop-por", ["/usr/libexec/xdg-desktop-portal"]),
            (104, "xdg-desktop-por", ["/usr/libexec/xdg-desktop-portal-kde"]),
            (105, "pipewire-media-", None),
            (106, "xdg-desktop-por", None),
        ]
        for pid, comm, cmdline in daemons:
            make_proc_entry(self.proc, pid, fds={"7": "/dev/video0"}, comm=comm, cmdline=cmdline)
        make_proc_entry(self.proc, 200, fds={"7": "/dev/video0"}, comm="mpv", cmdline=["/usr/bin/mpv", "av://v4l2:/dev/video0"])
        res = self.run_cli()
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        self.assertEqual([d["pid"] for d in data], [200])
        self.assertEqual(data[0]["app"], "mpv")

    def test_ignores_non_video_and_deleted_targets(self) -> None:
        make_sys_video(self.sys, 4, "USB Camera")
        make_proc_entry(
            self.proc,
            300,
            fds={
                "3": "/dev/video4 (deleted)",
                "4": "/dev/video4x",
                "5": "/dev/video",
                "6": "/tmp/dev/video4",
            },
            comm="cheese",
        )
        res = self.run_cli()
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(json.loads(res.stdout), [])

    def test_resolves_flatpak_and_systemd_scope_and_truncated_comm(self) -> None:
        make_sys_video(self.sys, 0, "Integrated Camera")
        # 1. Flatpak app with generic thread comm
        make_proc_entry(
            self.proc,
            401,
            fds={"10": "/dev/video0"},
            comm="ThreadPoolForeg",
            cmdline=["/app/bin/obs"],
            flatpak_info="[Application]\nname=com.obsproject.Studio\nruntime=org.kde.Platform/x86_64/6.8\n",
        )
        # 2. Systemd app-*.scope with generic browser child comm
        make_proc_entry(
            self.proc,
            402,
            fds={"11": "/dev/video0"},
            comm="Isolated Web Co",
            cmdline=["/usr/lib64/firefox/firefox", "-contentproc"],
            cgroup="0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-org.mozilla.firefox-a1b2c3.scope\n",
        )
        # 3. CLI tool running inside a terminal scope: must NOT inherit konsole appId!
        make_proc_entry(
            self.proc,
            403,
            fds={"12": "/dev/video0"},
            comm="ffmpeg",
            cmdline=["/usr/bin/ffmpeg", "-i", "/dev/video0"],
            cgroup="0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-org.kde.konsole-deadbeef.scope\n",
        )
        # 4. Truncated 15-char comm recovered from cmdline basename
        make_proc_entry(
            self.proc,
            404,
            fds={"13": "/dev/video0"},
            comm="chromium-browse",
            cmdline=["/usr/lib64/chromium-browser/chromium-browser", "--enable-webrtc"],
        )
        # 5. Flatpak detected via cgroup when root/.flatpak-info is unreadable, and systemd \x2d unescape
        make_proc_entry(
            self.proc,
            405,
            fds={"14": "/dev/video0"},
            comm="MainThread",
            cmdline=["/usr/bin/bwrap"],
            cgroup="0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-flatpak-org.gnome.Snapshot-9999.scope\n",
        )
        make_proc_entry(
            self.proc,
            406,
            fds={"15": "/dev/video0"},
            comm="python3",
            cmdline=["/usr/bin/python3", "-u", "/usr/bin/cameractrls.py"],
            cgroup="0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-camera\\x2dctrls@1234.service\n",
        )
        res = self.run_cli()
        self.assertEqual(res.returncode, 0, res.stderr)
        by_pid = {item["pid"]: item for item in json.loads(res.stdout)}
        self.assertEqual(by_pid[401]["appId"], "com.obsproject.Studio")
        self.assertEqual(by_pid[401]["app"], "obs")
        self.assertEqual(by_pid[402]["appId"], "org.mozilla.firefox")
        self.assertEqual(by_pid[402]["app"], "firefox")
        self.assertEqual(by_pid[403]["app"], "ffmpeg")
        self.assertEqual(by_pid[403]["appId"], "")
        self.assertEqual(by_pid[404]["app"], "chromium-browser")
        self.assertEqual(by_pid[405]["appId"], "org.gnome.Snapshot")
        self.assertEqual(by_pid[405]["app"], "org.gnome.Snapshot")
        self.assertEqual(by_pid[406]["app"], "cameractrls.py")
        self.assertEqual(by_pid[406]["appId"], "camera-ctrls")

    def test_sanitizes_bidi_and_control_chars_and_emits_ascii_json(self) -> None:
        make_sys_video(self.sys, 2, "HD\u202eCam\x07\x1b[31m\n\tCafé")
        make_proc_entry(
            self.proc,
            500,
            fds={"3": "/dev/video2"},
            comm="app\u202e\u2066\u200f\x00\x1fname",
            cmdline=["/usr/bin/app\u202e\u2066\u200f\x1fname"],
        )
        res = self.run_cli()
        self.assertEqual(res.returncode, 0, res.stderr)
        # Stdout must be strictly pure ASCII.
        self.assertTrue(res.stdout.isascii(), f"non-ASCII stdout: {res.stdout!r}")
        data = json.loads(res.stdout)
        self.assertEqual(len(data), 1)
        self.assertEqual(data[0]["app"], "appname")
        self.assertEqual(data[0]["camera"], "HDCam[31m Caf\u00e9")
        for field in (data[0]["app"], data[0]["camera"]):
            for ch in ("\u202e", "\u2066", "\u200f", "\x00", "\x07", "\x1b", "\n", "\r"):
                self.assertNotIn(ch, field)

    def test_handles_permission_errors_gracefully(self) -> None:
        make_sys_video(self.sys, 0, "Integrated Camera")
        # Unreadable fd dir (only effective when not running as root)
        make_proc_entry(self.proc, 600, fds={"3": "/dev/video0"}, comm="secret", fd_dir_mode=0o000)
        make_proc_entry(self.proc, 601, fds={"3": "/dev/video0"}, comm="kamoso", cmdline=["/usr/bin/kamoso"])
        res = self.run_cli()
        self.assertEqual(res.returncode, 0, res.stderr)
        pids = [d["pid"] for d in json.loads(res.stdout)]
        self.assertIn(601, pids)
        if os.geteuid() != 0:
            self.assertNotIn(600, pids)

    def test_never_opens_dev_video_directly(self) -> None:
        mod = load_helper_module()
        make_sys_video(self.sys, 7, "Desk Cam")
        make_proc_entry(self.proc, 700, fds={"3": "/dev/video7"}, comm="ffplay", cmdline=["/usr/bin/ffplay"])
        real_open = open

        def guarded_open(file, *args, **kwargs):
            if str(file).startswith("/dev/video"):
                raise AssertionError(f"helper must never open {file}")
            return real_open(file, *args, **kwargs)

        orig_open = mod.__builtins__["open"] if isinstance(mod.__builtins__, dict) else getattr(mod.__builtins__, "open")
        try:
            if isinstance(mod.__builtins__, dict):
                mod.__builtins__["open"] = guarded_open
            else:
                setattr(mod.__builtins__, "open", guarded_open)
            readers = mod.scan_v4l2_readers(self.proc, self.sys)
        finally:
            if isinstance(mod.__builtins__, dict):
                mod.__builtins__["open"] = orig_open
            else:
                setattr(mod.__builtins__, "open", orig_open)
        self.assertEqual(len(readers), 1)
        self.assertEqual(readers[0]["device"], "/dev/video7")


if __name__ == "__main__":
    unittest.main()
