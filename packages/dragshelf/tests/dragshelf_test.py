#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit and integration tests for packages/dragshelf/plasma-fusion-dragshelf.

Run:
    TMPDIR=/var/tmp python3 -B packages/dragshelf/tests/dragshelf_test.py
"""

from __future__ import annotations

import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile

HELPER_PATH = Path(__file__).resolve().parent.parent / "plasma-fusion-dragshelf"


def load_helper():
    loader = importlib.machinery.SourceFileLoader("plasma_fusion_dragshelf", str(HELPER_PATH))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    sys.modules[loader.name] = mod
    loader.exec_module(mod)
    return mod


def make_executable(path: Path, body: str) -> None:
    path.write_text(body, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


def run_cli(args: list[str], env: dict[str, str], timeout: float = 15.0) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, "-B", str(HELPER_PATH), *args],
        env=env,
        capture_output=True,
        text=True,
        timeout=timeout,
    )


def parse_ascii_json(stdout: str) -> dict:
    assert stdout.strip(), "expected non-empty JSON stdout"
    assert all(ord(ch) < 128 for ch in stdout), f"stdout is not pure ASCII: {stdout!r}"
    return json.loads(stdout)


class BaseDragshelfTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="pf-dragshelf-test-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.home = self.root / "home"
        self.data_home = self.home / ".local/share"
        self.data_sys = self.root / "sys/share"
        self.bin_dir = self.root / "bin"
        self.files_dir = self.root / "files"
        for d in (
            self.data_home / "kio/servicemenus",
            self.data_sys / "kio/servicemenus",
            self.bin_dir,
            self.files_dir,
        ):
            d.mkdir(parents=True, exist_ok=True)

    def _base_env(self, *, include_system_bin: bool = False) -> dict[str, str]:
        path = f"{self.bin_dir}:/usr/bin:/bin" if include_system_bin else str(self.bin_dir)
        return {
            "HOME": str(self.home),
            "XDG_DATA_HOME": str(self.data_home),
            "XDG_DATA_DIRS": str(self.data_sys),
            "PATH": path,
            "LC_ALL": "C.UTF-8",
            "TMPDIR": "/var/tmp",
        }


class CliContractTest(BaseDragshelfTest):
    def test_help_works_offline_for_root_and_every_subcommand(self) -> None:
        env = self._base_env()
        for argv in (
            ["--help"],
            ["-h"],
            ["inspect", "--help"],
            ["list-actions", "--help"],
            ["run-action", "--help"],
            ["builtin", "--help"],
            ["builtin", "zip", "--help"],
            ["send-targets", "--help"],
            ["send-kdeconnect", "--help"],
            ["send-localsend", "--help"],
        ):
            res = run_cli(argv, env)
            self.assertEqual(res.returncode, 0, f"{argv}: {res.stderr}")
            self.assertIn("usage:", res.stdout.lower(), f"{argv}: missing usage")

    def test_invalid_arguments_emit_structured_error_json(self) -> None:
        env = self._base_env()
        for argv in (
            ["nonexistent-subcommand"],
            ["inspect"],
            ["inspect", "--"],
            ["list-actions"],
            ["builtin", "unknown"],
        ):
            res = run_cli(argv, env)
            self.assertNotEqual(res.returncode, 0, f"{argv} should fail")
            payload = parse_ascii_json(res.stdout)
            self.assertEqual(payload["status"], "error", f"{argv}: {payload}")
            self.assertTrue(payload.get("code"), f"{argv}: missing error code")

    def test_rejects_non_file_schemes_and_remote_file_hosts(self) -> None:
        env = self._base_env()
        bad_inputs = [
            "http://example.com/file.txt",
            "https://example.com/file.txt",
            "smb://server/share/file.txt",
            "javascript:alert(1)",
            "ftp://example.com/file.txt",
            "data:text/plain;base64,SGVsbG8=",
            "file://evil.example/etc/passwd",
            "file:///tmp/a?query=1",
            "file:///tmp/a#fragment",
            "file:relative/path.txt",
        ]
        for bad in bad_inputs:
            res = run_cli(["inspect", "--", bad], env)
            self.assertNotEqual(res.returncode, 0, f"must reject {bad!r}")
            payload = parse_ascii_json(res.stdout)
            self.assertEqual(payload["status"], "error", f"{bad!r}: {payload}")

    def test_rejects_nul_bytes_raw_and_percent_encoded(self) -> None:
        env = self._base_env()
        res = run_cli(["inspect", "--", "file:///tmp/evil%00.txt"], env)
        self.assertNotEqual(res.returncode, 0)
        payload = parse_ascii_json(res.stdout)
        self.assertEqual(payload["status"], "error")

        mod = load_helper()
        with self.assertRaises(ValueError):
            mod.normalize_local_path("/tmp/evil\x00.txt")

    def test_batch_size_cap_allows_64_and_rejects_65(self) -> None:
        env = self._base_env()
        paths = []
        for idx in range(65):
            f = self.files_dir / f"f{idx:02d}.txt"
            f.write_text("x\n", encoding="utf-8")
            paths.append(str(f))

        ok = run_cli(["inspect", "--", *paths[:64]], env)
        self.assertEqual(ok.returncode, 0, ok.stderr)
        ok_data = parse_ascii_json(ok.stdout)
        self.assertEqual(ok_data["status"], "ok")
        self.assertEqual(len(ok_data["items"]), 64)

        too_many = run_cli(["inspect", "--", *paths], env)
        self.assertNotEqual(too_many.returncode, 0)
        err_data = parse_ascii_json(too_many.stdout)
        self.assertEqual(err_data["status"], "error")
        self.assertEqual(err_data["code"], "batch_limit_exceeded")


class InspectTest(BaseDragshelfTest):
    def test_inspects_files_dirs_uris_unicode_and_missing_paths(self) -> None:
        txt = self.files_dir / "hello world.txt"
        txt.write_text("hello world\n", encoding="utf-8")
        cafe = self.files_dir / "café.pdf"
        cafe.write_bytes(b"%PDF-1.4\n")
        colon = self.files_dir / "12:30.png"
        colon.write_bytes(b"\x89PNG\r\n\x1a\n")
        subdir = self.files_dir / "docs"
        subdir.mkdir()
        broken = self.files_dir / "broken.lnk"
        broken.symlink_to(self.files_dir / "does-not-exist")
        missing = self.files_dir / "missing.txt"

        env = self._base_env()
        res = run_cli(
            [
                "inspect",
                "--",
                txt.as_uri(),
                f"file://localhost{cafe.as_uri()[len('file://'):]}",
                str(colon),
                str(subdir),
                str(broken),
                str(missing),
            ],
            env,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        data = parse_ascii_json(res.stdout)
        self.assertEqual(data["status"], "ok")
        self.assertEqual(len(data["items"]), 4)
        self.assertEqual(len(data["skipped"]), 2)

        by_path = {item["path"]: item for item in data["items"]}
        self.assertEqual(by_path[str(txt)]["name"], "hello world.txt")
        self.assertEqual(by_path[str(txt)]["url"], txt.as_uri())
        self.assertEqual(by_path[str(txt)]["mime"], "text/plain")
        self.assertEqual(by_path[str(txt)]["icon"], "text-plain")
        self.assertEqual(by_path[str(txt)]["size"], len("hello world\n"))
        self.assertFalse(by_path[str(txt)]["isDir"])

        self.assertEqual(by_path[str(cafe)]["name"], "café.pdf")
        self.assertEqual(by_path[str(cafe)]["mime"], "application/pdf")
        self.assertEqual(by_path[str(cafe)]["icon"], "application-pdf")

        self.assertEqual(by_path[str(colon)]["mime"], "image/png")
        self.assertEqual(by_path[str(colon)]["icon"], "image-x-generic")

        self.assertEqual(by_path[str(subdir)]["mime"], "inode/directory")
        self.assertEqual(by_path[str(subdir)]["icon"], "folder")
        self.assertTrue(by_path[str(subdir)]["isDir"])

    def test_strips_control_chars_and_unicode_bidi_overrides_from_display_name(self) -> None:
        tricky = self.files_dir / "invoice\u202e\u2066\u2069\u200e\u200f\x07\x1b[31mgnp.exe"
        tricky.write_bytes(b"data")
        env = self._base_env()
        res = run_cli(["inspect", "--", str(tricky)], env)
        self.assertEqual(res.returncode, 0, res.stderr)
        data = parse_ascii_json(res.stdout)
        self.assertEqual(len(data["items"]), 1)
        item = data["items"][0]
        # Real filesystem path is preserved for downstream local actions, while display name is sanitized.
        self.assertEqual(item["path"], str(tricky))
        self.assertEqual(item["name"], "invoice[31mgnp.exe")
        for forbidden in ("\u202e", "\u2066", "\u2069", "\u200e", "\u200f", "\x07", "\x1b"):
            self.assertNotIn(forbidden, item["name"])

    def test_uses_gio_info_when_present_and_falls_back_on_failure_or_timeout(self) -> None:
        sample = self.files_dir / "mystery.dat"
        sample.write_bytes(b"\x00\x01\x02")
        make_executable(
            self.bin_dir / "gio",
            f"""#!{sys.executable}
import sys
if sys.argv[1:4] == ["info", "-a", "standard::content-type"]:
    print("uri: file:///x")
    print("attributes:")
    print("  standard::content-type: audio/flac")
    sys.exit(0)
sys.exit(1)
""",
        )
        env = self._base_env()
        res = run_cli(["inspect", "--", str(sample)], env)
        self.assertEqual(res.returncode, 0, res.stderr)
        data = parse_ascii_json(res.stdout)
        self.assertEqual(data["items"][0]["mime"], "audio/flac")
        self.assertEqual(data["items"][0]["icon"], "audio-x-generic")

        # Failing gio must fall back cleanly to mimetypes.guess_type / application/octet-stream.
        make_executable(
            self.bin_dir / "gio",
            f"#!{sys.executable}\nimport sys\nsys.exit(1)\n",
        )
        archive = self.files_dir / "bundle.zip"
        archive.write_bytes(b"PK\x05\x06" + b"\x00" * 18)
        res2 = run_cli(["inspect", "--", str(sample), str(archive)], env)
        self.assertEqual(res2.returncode, 0, res2.stderr)
        data2 = parse_ascii_json(res2.stdout)
        self.assertEqual(data2["items"][0]["mime"], "application/octet-stream")
        self.assertEqual(data2["items"][0]["icon"], "application-octet-stream")
        self.assertEqual(data2["items"][1]["mime"], "application/zip")
        self.assertEqual(data2["items"][1]["icon"], "application-x-archive")

        # Hanging gio must hit the bounded 1s timeout and fall back cleanly.
        make_executable(
            self.bin_dir / "gio",
            f"#!{sys.executable}\nimport time\ntime.sleep(5)\n",
        )
        t0 = time.monotonic()
        res3 = run_cli(["inspect", "--", str(archive)], env)
        elapsed = time.monotonic() - t0
        self.assertEqual(res3.returncode, 0, res3.stderr)
        self.assertLess(elapsed, 3.0, f"gio timeout took too long: {elapsed:.2f}s")
        self.assertEqual(parse_ascii_json(res3.stdout)["items"][0]["mime"], "application/zip")

        # A batch of 16 files with a hanging gio must finish within the bounded batch budget
        # (well under the 12 s UI watchdog) and return fallback MIME types for every file.
        batch_files = []
        for idx in range(16):
            p = self.files_dir / f"batch-{idx:02d}.txt"
            p.write_text(f"item {idx}\n", encoding="utf-8")
            batch_files.append(str(p))
        t1 = time.monotonic()
        res_batch = run_cli(["inspect", "--", *batch_files], env)
        batch_elapsed = time.monotonic() - t1
        self.assertEqual(res_batch.returncode, 0, res_batch.stderr)
        self.assertLess(batch_elapsed, 6.0, f"16-file hanging gio batch exceeded budget: {batch_elapsed:.2f}s")
        batch_items = parse_ascii_json(res_batch.stdout)["items"]
        self.assertEqual(len(batch_items), 16)
        self.assertTrue(all(item["mime"] == "text/plain" for item in batch_items))


class ListActionsTest(BaseDragshelfTest):
    def _write_menu(self, root: Path, filename: str, content: str) -> Path:
        p = root / "kio/servicemenus" / filename
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
        return p

    def test_xdg_precedence_shadowing_hidden_and_never_returns_exec(self) -> None:
        self._write_menu(
            self.data_sys,
            "override.desktop",
            "[Desktop Entry]\n"
            "Type=Service\n"
            "MimeType=all/all;\n"
            "Actions=act;\n"
            "[Desktop Action act]\n"
            "Name=System Action\n"
            "Icon=system-icon\n"
            "Exec=sys-tool %F\n",
        )
        self._write_menu(
            self.data_home,
            "override.desktop",
            "[Desktop Entry]\n"
            "Type=Service\n"
            "MimeType=all/all;\n"
            "Actions=act;\n"
            "[Desktop Action act]\n"
            "Name=User Action\n"
            "Name[de]=Benutzeraktion\n"
            "Icon=user-icon\n"
            "Exec=user-tool --secret-token %F\n",
        )
        # User Hidden=true must shadow lower-priority system menu of the same basename.
        self._write_menu(
            self.data_sys,
            "disabled.desktop",
            "[Desktop Entry]\n"
            "Type=Service\n"
            "MimeType=all/all;\n"
            "Actions=act;\n"
            "[Desktop Action act]\n"
            "Name=Should Be Shadowed\n"
            "Exec=bad-tool %F\n",
        )
        self._write_menu(
            self.data_home,
            "disabled.desktop",
            "[Desktop Entry]\n"
            "Type=Service\n"
            "Hidden=true\n"
            "MimeType=all/all;\n"
            "Actions=act;\n"
            "[Desktop Action act]\n"
            "Name=Hidden\n"
            "Exec=bad-tool %F\n",
        )

        sample = self.files_dir / "note.txt"
        sample.write_text("hi\n", encoding="utf-8")
        env = self._base_env()
        env["LC_ALL"] = "de_DE.UTF-8"
        res = run_cli(["list-actions", "--", str(sample)], env)
        self.assertEqual(res.returncode, 0, res.stderr)
        data = parse_ascii_json(res.stdout)
        self.assertEqual(data["status"], "ok")
        self.assertEqual(len(data["actions"]), 1)
        act = data["actions"][0]
        self.assertEqual(
            act,
            {
                "menuFile": "override.desktop",
                "actionId": "act",
                "name": "Benutzeraktion",
                "icon": "user-icon",
                "submenu": "",
            },
        )
        self.assertNotIn("exec", {k.lower() for k in act})
        self.assertNotIn("secret-token", res.stdout)

    def test_filters_visibility_protocols_tryexec_counts_subclasses_and_excludes(self) -> None:
        make_executable(self.bin_dir / "present-tool", "#!/bin/sh\nexit 0\n")
        # Custom MIME subclass chain: application/x-pf-doc -> application/x-pf-base -> text/plain
        subclasses = self.data_sys / "mime/subclasses"
        subclasses.parent.mkdir(parents=True, exist_ok=True)
        subclasses.write_text(
            "application/x-pf-doc application/x-pf-base\n"
            "application/x-pf-base text/plain\n",
            encoding="utf-8",
        )
        # Fake gio assigns application/x-pf-doc to .pfdoc files.
        make_executable(
            self.bin_dir / "gio",
            f"""#!{sys.executable}
import sys
p = sys.argv[-1]
if p.endswith(".pfdoc"):
    mime = "application/x-pf-doc"
elif p.endswith(".png"):
    mime = "image/png"
else:
    mime = "text/plain"
print("attributes:")
print(f"  standard::content-type: {{mime}}")
""",
        )

        # Should match: subclass of text/plain, TryExec present, KDE in OnlyShowIn, file in protocols, submenu, _SEPARATOR_.
        self._write_menu(
            self.data_home,
            "good.desktop",
            "[Desktop Entry]\n"
            "Type=Service\n"
            "X-KDE-ServiceTypes=KonqPopupMenu/Plugin,text/plain\n"
            "X-KDE-Protocols=file,sftp\n"
            "X-KDE-MinNumberOfUrls=1\n"
            "X-KDE-MaxNumberOfUrls=2\n"
            "OnlyShowIn=KDE;XFCE;\n"
            "TryExec=present-tool\n"
            "X-KDE-Submenu=Text Tools\n"
            "Actions=first;_SEPARATOR_;second;\n"
            "[Desktop Action first]\n"
            "Name=First\n"
            "Icon=edit-copy\n"
            "Exec=present-tool %F\n"
            "[Desktop Action second]\n"
            "Name=Second\n"
            "TryExec=missing-action-tool\n"
            "Exec=missing-action-tool %F\n",
        )
        # Exact count = 2
        self._write_menu(
            self.data_home,
            "pair-only.desktop",
            "[Desktop Entry]\n"
            "Type=Service\n"
            "MimeType=all/allfiles;\n"
            "X-KDE-RequiredNumberOfUrls=2\n"
            "Actions=diff;\n"
            "[Desktop Action diff]\n"
            "Name=Compare Two\n"
            "Icon=vcs-diff\n"
            "Exec=diff %F\n",
        )
        # Excluded via ExcludeServiceTypes
        self._write_menu(
            self.data_home,
            "excluded.desktop",
            "[Desktop Entry]\n"
            "Type=Service\n"
            "MimeType=all/all;\n"
            "ExcludeServiceTypes=application/x-pf-doc;\n"
            "Actions=nope;\n"
            "[Desktop Action nope]\n"
            "Name=Excluded\n"
            "Exec=true %F\n",
        )
        # Filtered out menus: NoDisplay, NotShowIn=KDE, OnlyShowIn=GNOME, non-file protocol,
        # missing TryExec, and non-Service Type=Application.
        action_tail = "MimeType=all/all;\nActions=a;\n[Desktop Action a]\nName=A\nExec=true\n"
        for name, header in (
            ("nodisplay.desktop", "Type=Service\nNoDisplay=true\n"),
            ("notkde.desktop", "Type=Service\nNotShowIn=KDE;\n"),
            ("onlygnome.desktop", "Type=Service\nOnlyShowIn=GNOME;\n"),
            ("http-only.desktop", "Type=Service\nX-KDE-Protocols=http;\n"),
            ("missing-try.desktop", "Type=Service\nTryExec=no-such-binary-xyz\n"),
            ("app-type.desktop", "Type=Application\n"),
        ):
            self._write_menu(self.data_home, name, f"[Desktop Entry]\n{header}{action_tail}")

        pfdoc = self.files_dir / "doc.pfdoc"
        pfdoc.write_text("pf\n", encoding="utf-8")
        plain = self.files_dir / "plain.txt"
        plain.write_text("hi\n", encoding="utf-8")
        subdir = self.files_dir / "folder"
        subdir.mkdir()

        env = self._base_env()
        # 1 pfdoc: good.desktop::first matches (via transitive subclass), pair-only needs 2, excluded skips pfdoc.
        r1 = run_cli(["list-actions", "--", str(pfdoc)], env)
        self.assertEqual(r1.returncode, 0, r1.stderr)
        d1 = parse_ascii_json(r1.stdout)
        self.assertEqual(
            [(a["menuFile"], a["actionId"], a["submenu"]) for a in d1["actions"]],
            [("good.desktop", "first", "Text Tools")],
        )

        # 2 plain files: good.desktop::first, pair-only::diff, excluded::nope all match.
        plain2 = self.files_dir / "plain2.txt"
        plain2.write_text("hi2\n", encoding="utf-8")
        r2 = run_cli(["list-actions", "--", str(plain), str(plain2)], env)
        self.assertEqual(r2.returncode, 0, r2.stderr)
        d2 = parse_ascii_json(r2.stdout)
        got2 = {(a["menuFile"], a["actionId"]) for a in d2["actions"]}
        self.assertEqual(got2, {("good.desktop", "first"), ("pair-only.desktop", "diff"), ("excluded.desktop", "nope")})

        # 1 plain file + 1 directory: all/allfiles (pair-only) must NOT match directory, text/plain must NOT match directory.
        r3 = run_cli(["list-actions", "--", str(plain), str(subdir)], env)
        self.assertEqual(r3.returncode, 0, r3.stderr)
        d3 = parse_ascii_json(r3.stdout)
        self.assertEqual([(a["menuFile"], a["actionId"]) for a in d3["actions"]], [("excluded.desktop", "nope")])

    def test_security_bounds_symlink_fifo_oversize_and_256_file_cap(self) -> None:
        menu_dir = self.data_home / "kio/servicemenus"
        outside = self.root / "outside.desktop"
        outside.write_text(
            "[Desktop Entry]\nType=Service\nMimeType=all/all;\nActions=evil;\n"
            "[Desktop Action evil]\nName=Outside\nExec=evil %F\n",
            encoding="utf-8",
        )
        (menu_dir / "symlink.desktop").symlink_to(outside)
        os.mkfifo(menu_dir / "pipe.desktop")
        # Oversize > 256 KiB
        (menu_dir / "huge.desktop").write_text(
            "[Desktop Entry]\nType=Service\nMimeType=all/all;\nActions=big;\n"
            "[Desktop Action big]\nName=Big\nExec=true\n# " + ("x" * (260 * 1024)) + "\n",
            encoding="utf-8",
        )
        # Invalid filenames
        (menu_dir / ".hidden.desktop").write_text(
            "[Desktop Entry]\nType=Service\nMimeType=all/all;\nActions=a;\n[Desktop Action a]\nName=H\nExec=true\n",
            encoding="utf-8",
        )
        (menu_dir / "has space.desktop").write_text(
            "[Desktop Entry]\nType=Service\nMimeType=all/all;\nActions=a;\n[Desktop Action a]\nName=S\nExec=true\n",
            encoding="utf-8",
        )
        # Create 265 valid menus to verify 256-file scan cap.
        for i in range(265):
            (menu_dir / f"m{i:03d}.desktop").write_text(
                f"[Desktop Entry]\nType=Service\nMimeType=all/all;\nActions=a;\n"
                f"[Desktop Action a]\nName=M{i:03d}\nExec=true %F\n",
                encoding="utf-8",
            )

        sample = self.files_dir / "a.txt"
        sample.write_text("hi\n", encoding="utf-8")
        env = self._base_env()
        res = run_cli(["list-actions", "--", str(sample)], env)
        self.assertEqual(res.returncode, 0, res.stderr)
        data = parse_ascii_json(res.stdout)
        names = {a["menuFile"] for a in data["actions"]}
        self.assertNotIn("symlink.desktop", names)
        self.assertNotIn("pipe.desktop", names)
        self.assertNotIn("huge.desktop", names)
        self.assertNotIn(".hidden.desktop", names)
        self.assertNotIn("has space.desktop", names)
        # huge.desktop is scanned before m000..m264 and counts against the 256-file scan budget.
        self.assertEqual(len(data["actions"]), 255)
        self.assertNotIn("m255.desktop", names)
        self.assertNotIn("m264.desktop", names)


class RunActionTest(BaseDragshelfTest):
    def _write_menu(self, root: Path, filename: str, content: str) -> Path:
        p = root / "kio/servicemenus" / filename
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
        return p

    def test_dry_run_expands_all_field_codes_and_loops_single_item_codes(self) -> None:
        menu = self._write_menu(
            self.data_home,
            "fields.desktop",
            "[Desktop Entry]\n"
            "Type=Service\n"
            "MimeType=all/all;\n"
            "Actions=multi;single;quoted;\n"
            "[Desktop Action multi]\n"
            "Name=Multi Tool\n"
            "Icon=tool-icon\n"
            "Exec=mytool %i --name=%c --desk=%k --pct=100%% --dirs %D --names %N --urls %U -- %F\n"
            "[Desktop Action single]\n"
            "Name=Single Tool\n"
            "Exec=single-tool --dir=%d --name=%n --uri=%u %f\n"
            "[Desktop Action quoted]\n"
            "Name=Quoted\n"
            'Exec="/opt/My App/bin" --arg="a \\"b\\"" --lit=%%F --inject="$(touch /tmp/pwn);`id`" %F\n',
        )
        f1 = self.files_dir / "one space.txt"
        f2 = self.files_dir / "two.txt"
        f1.write_text("1\n", encoding="utf-8")
        f2.write_text("2\n", encoding="utf-8")
        env = self._base_env()

        r_multi = run_cli(["run-action", "--dry-run", "fields.desktop", "multi", "--", str(f1), str(f2)], env)
        self.assertEqual(r_multi.returncode, 0, r_multi.stderr)
        d_multi = parse_ascii_json(r_multi.stdout)
        self.assertEqual(d_multi["status"], "ok")
        self.assertTrue(d_multi["dryRun"])
        self.assertEqual(
            d_multi["commands"],
            [
                [
                    "mytool",
                    "--icon",
                    "tool-icon",
                    "--name=Multi Tool",
                    f"--desk={menu}",
                    "--pct=100%",
                    "--dirs",
                    str(self.files_dir),
                    str(self.files_dir),
                    "--names",
                    "one space.txt",
                    "two.txt",
                    "--urls",
                    f1.as_uri(),
                    f2.as_uri(),
                    "--",
                    str(f1),
                    str(f2),
                ]
            ],
        )

        # %f/%u/%d/%n with 2 files -> 2 invocations (one per file)
        r_single = run_cli(["run-action", "--dry-run", "fields.desktop", "single", "--", str(f1), str(f2)], env)
        self.assertEqual(r_single.returncode, 0, r_single.stderr)
        d_single = parse_ascii_json(r_single.stdout)
        self.assertEqual(
            d_single["commands"],
            [
                ["single-tool", f"--dir={self.files_dir}", "--name=one space.txt", f"--uri={f1.as_uri()}", str(f1)],
                ["single-tool", f"--dir={self.files_dir}", "--name=two.txt", f"--uri={f2.as_uri()}", str(f2)],
            ],
        )

        # Quoted escaping, literal %%F (not expanded), shell metacharacters untouched
        r_quoted = run_cli(["run-action", "--dry-run", "fields.desktop", "quoted", "--", str(f1)], env)
        self.assertEqual(r_quoted.returncode, 0, r_quoted.stderr)
        d_quoted = parse_ascii_json(r_quoted.stdout)
        self.assertEqual(
            d_quoted["commands"],
            [["/opt/My App/bin", '--arg=a "b"', "--lit=%F", "--inject=$(touch /tmp/pwn);`id`", str(f1)]],
        )

    def test_launches_via_kstart_or_detached_direct_without_shell_injection(self) -> None:
        tricky = self.files_dir / "bad$(echo pwn);id.txt"
        tricky.write_text("hi\n", encoding="utf-8")
        record = self.root / "kstart-record.json"
        make_executable(
            self.bin_dir / "kstart",
            f"""#!{sys.executable}
import json, sys
open({str(record)!r}, "w", encoding="utf-8").write(json.dumps(sys.argv[1:]))
""",
        )
        self._write_menu(
            self.data_home,
            "runner.desktop",
            "[Desktop Entry]\n"
            "Type=Service\n"
            "MimeType=all/all;\n"
            "Actions=run;\n"
            "[Desktop Action run]\n"
            "Name=Run\n"
            "Exec=demo-bin -- %F\n",
        )
        env = self._base_env()
        res = run_cli(["run-action", "runner.desktop", "run", "--", str(tricky)], env)
        self.assertEqual(res.returncode, 0, res.stderr)
        data = parse_ascii_json(res.stdout)
        self.assertEqual(data["status"], "ok")
        self.assertEqual(data["launcher"], "kstart")
        self.assertEqual(json.loads(record.read_text(encoding="utf-8")), ["--", "demo-bin", "--", str(tricky)])

        # Without kstart, falls back to detached subprocess.Popen directly.
        (self.bin_dir / "kstart").unlink()
        direct_out = self.root / "direct-record.json"
        direct_tmp = self.root / "direct-record.tmp"
        make_executable(
            self.bin_dir / "demo-bin",
            f"""#!{sys.executable}
import json, os, sys
with open({str(direct_tmp)!r}, "w", encoding="utf-8") as fh:
    fh.write(json.dumps(sys.argv[1:]))
os.replace({str(direct_tmp)!r}, {str(direct_out)!r})
""",
        )
        res2 = run_cli(["run-action", "runner.desktop", "run", "--", str(tricky)], env)
        self.assertEqual(res2.returncode, 0, res2.stderr)
        data2 = parse_ascii_json(res2.stdout)
        self.assertEqual(data2["status"], "ok")
        self.assertEqual(data2["launcher"], "direct")
        deadline = time.monotonic() + 3.0
        while not direct_out.exists() and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertTrue(direct_out.exists(), "detached child did not run")
        self.assertEqual(json.loads(direct_out.read_text(encoding="utf-8")), ["--", str(tricky)])

    def test_refuses_traversal_symlink_bad_exec_unlisted_action_and_mime_mismatch(self) -> None:
        sample = self.files_dir / "note.txt"
        sample.write_text("hi\n", encoding="utf-8")
        outside = self.root / "outside.desktop"
        outside.write_text(
            "[Desktop Entry]\nType=Service\nMimeType=all/all;\nActions=a;\n[Desktop Action a]\nName=A\nExec=true\n",
            encoding="utf-8",
        )
        (self.data_home / "kio/servicemenus/link.desktop").symlink_to(outside)
        # Even if system dir has a regular link.desktop, user symlink must be refused, not bypassed!
        self._write_menu(
            self.data_sys,
            "link.desktop",
            "[Desktop Entry]\nType=Service\nMimeType=all/all;\nActions=a;\n[Desktop Action a]\nName=A\nExec=true\n",
        )
        self._write_menu(
            self.data_home,
            "badexec.desktop",
            '[Desktop Entry]\nType=Service\nMimeType=all/all;\nActions=unclosed;listed;\n'
            '[Desktop Action unclosed]\nName=Bad\nExec="/usr/bin/app %F\n'
            '[Desktop Action listed]\nName=Good\nExec=true %F\n'
            '[Desktop Action secret]\nName=Unlisted\nExec=evil %F\n',
        )
        self._write_menu(
            self.data_home,
            "imgonly.desktop",
            "[Desktop Entry]\nType=Service\nMimeType=image/*;\nActions=img;\n[Desktop Action img]\nName=Img\nExec=true %F\n",
        )
        env = self._base_env()
        bad_calls = [
            ["run-action", "--dry-run", "../outside.desktop", "a", "--", str(sample)],
            ["run-action", "--dry-run", str(outside), "a", "--", str(sample)],
            ["run-action", "--dry-run", "sub/a.desktop", "a", "--", str(sample)],
            ["run-action", "--dry-run", "badexec.desktop\n", "listed", "--", str(sample)],
            ["run-action", "--dry-run", "badexec.desktop", "listed\n", "--", str(sample)],
            ["run-action", "--dry-run", "link.desktop", "a", "--", str(sample)],
            ["run-action", "--dry-run", "badexec.desktop", "unclosed", "--", str(sample)],
            ["run-action", "--dry-run", "badexec.desktop", "secret", "--", str(sample)],
            ["run-action", "--dry-run", "badexec.desktop", "a;id", "--", str(sample)],
            ["run-action", "--dry-run", "imgonly.desktop", "img", "--", str(sample)],
        ]
        for argv in bad_calls:
            res = run_cli(argv, env)
            self.assertNotEqual(res.returncode, 0, f"must refuse {argv}")
            payload = parse_ascii_json(res.stdout)
            self.assertEqual(payload["status"], "error", f"{argv}: {payload}")


class BuiltinZipTest(BaseDragshelfTest):
    def test_single_file_dir_multi_and_collision_numbering(self) -> None:
        f1 = self.files_dir / "report.txt"
        f1.write_text("hello report\n", encoding="utf-8")
        env = self._base_env()

        # First archive: report.zip
        r1 = run_cli(["builtin", "zip", "--", str(f1)], env)
        self.assertEqual(r1.returncode, 0, r1.stderr)
        d1 = parse_ascii_json(r1.stdout)
        self.assertEqual(d1["status"], "ok")
        arch1 = Path(d1["archive"]["path"])
        self.assertEqual(arch1, self.files_dir / "report.zip")
        self.assertEqual(d1["archive"]["name"], "report.zip")
        self.assertEqual(d1["archive"]["url"], arch1.as_uri())
        self.assertEqual(d1["archive"]["entries"], 1)
        self.assertEqual(stat.S_IMODE(arch1.stat().st_mode), 0o600)
        with zipfile.ZipFile(arch1) as zf:
            self.assertEqual(zf.namelist(), ["report.txt"])
            self.assertEqual(zf.read("report.txt"), b"hello report\n")

        # Collisions: report-2.zip, then report-3.zip
        r2 = run_cli(["builtin", "zip", "--", str(f1)], env)
        self.assertEqual(r2.returncode, 0, r2.stderr)
        self.assertEqual(parse_ascii_json(r2.stdout)["archive"]["name"], "report-2.zip")
        r3 = run_cli(["builtin", "zip", "--", str(f1)], env)
        self.assertEqual(r3.returncode, 0, r3.stderr)
        self.assertEqual(parse_ascii_json(r3.stdout)["archive"]["name"], "report-3.zip")

        # Single directory with nested file and empty subdir
        proj = self.files_dir / "proj.v2"
        (proj / "sub").mkdir(parents=True)
        (proj / "empty").mkdir()
        (proj / "sub/code.py").write_text("print(1)\n", encoding="utf-8")
        rd = run_cli(["builtin", "zip", "--", str(proj)], env)
        self.assertEqual(rd.returncode, 0, rd.stderr)
        dd = parse_ascii_json(rd.stdout)
        self.assertEqual(dd["archive"]["name"], "proj.v2.zip")
        with zipfile.ZipFile(dd["archive"]["path"]) as zf:
            names = set(zf.namelist())
            self.assertIn("proj.v2/sub/code.py", names)
            self.assertIn("proj.v2/empty/", names)

        # Multiple files -> staged-files.zip, plus deduplicating identical basenames from different dirs
        other_dir = self.root / "other"
        other_dir.mkdir()
        f_dup = other_dir / "report.txt"
        f_dup.write_text("other report\n", encoding="utf-8")
        rm = run_cli(["builtin", "zip", "--", str(f1), str(f_dup)], env)
        self.assertEqual(rm.returncode, 0, rm.stderr)
        dm = parse_ascii_json(rm.stdout)
        self.assertEqual(dm["archive"]["name"], "staged-files.zip")
        with zipfile.ZipFile(dm["archive"]["path"]) as zf:
            self.assertEqual(sorted(zf.namelist()), ["report-2.txt", "report.txt"])

        # No leftover temporary files
        leftovers = [p.name for p in self.files_dir.iterdir() if p.name.startswith(".plasma-fusion-dragshelf-")]
        self.assertEqual(leftovers, [])

    def test_zip_excludes_temporary_archive_when_parent_directory_is_selected(self) -> None:
        bundle = self.files_dir / "bundle"
        (bundle / "sub").mkdir(parents=True)
        top_file = bundle / "a.txt"
        top_file.write_text("alpha\n", encoding="utf-8")
        (bundle / "sub/b.txt").write_text("beta\n", encoding="utf-8")
        env = self._base_env()

        # First item lives inside `bundle`, so the temp ZIP is created in `bundle` while
        # `bundle` itself is also walked in the same archive operation.
        res = run_cli(["builtin", "zip", "--", str(top_file), str(bundle)], env)
        self.assertEqual(res.returncode, 0, res.stderr)
        data = parse_ascii_json(res.stdout)
        self.assertEqual(data["status"], "ok")
        archive_path = Path(data["archive"]["path"])
        self.assertEqual(archive_path.parent, bundle)
        with zipfile.ZipFile(archive_path) as zf:
            names = sorted(zf.namelist())
            self.assertFalse(
                any(".plasma-fusion-dragshelf-" in name for name in names),
                f"temporary ZIP leaked into archive: {names}",
            )
            self.assertEqual(names, ["a.txt", "bundle/a.txt", "bundle/sub/b.txt"])

        leftovers = [p.name for p in bundle.iterdir() if p.name.startswith(".plasma-fusion-dragshelf-")]
        self.assertEqual(leftovers, [])

    def test_refuses_symlinks_and_special_files_without_leaving_temp_files(self) -> None:
        env = self._base_env()
        target = self.root / "secret.txt"
        target.write_text("secret\n", encoding="utf-8")
        top_link = self.files_dir / "link.txt"
        top_link.symlink_to(target)

        r_top = run_cli(["builtin", "zip", "--", str(top_link)], env)
        self.assertNotEqual(r_top.returncode, 0)
        self.assertEqual(parse_ascii_json(r_top.stdout)["code"], "symlink_refused")

        nested_dir = self.files_dir / "withlink"
        nested_dir.mkdir()
        (nested_dir / "ok.txt").write_text("ok\n", encoding="utf-8")
        (nested_dir / "escape").symlink_to(target)
        r_nested = run_cli(["builtin", "zip", "--", str(nested_dir)], env)
        self.assertNotEqual(r_nested.returncode, 0)
        self.assertEqual(parse_ascii_json(r_nested.stdout)["code"], "symlink_refused")

        outside_dir = self.root / "outside_dir"
        outside_dir.mkdir()
        (outside_dir / "secret.txt").write_text("secret\n", encoding="utf-8")
        dirlink_parent = self.files_dir / "withdirlink"
        dirlink_parent.mkdir()
        (dirlink_parent / "sublink").symlink_to(outside_dir)
        r_dirlink = run_cli(["builtin", "zip", "--", str(dirlink_parent)], env)
        self.assertNotEqual(r_dirlink.returncode, 0)
        self.assertEqual(parse_ascii_json(r_dirlink.stdout)["code"], "symlink_refused")

        fifo_dir = self.files_dir / "withfifo"
        fifo_dir.mkdir()
        os.mkfifo(fifo_dir / "named.pipe")
        r_fifo = run_cli(["builtin", "zip", "--", str(fifo_dir)], env)
        self.assertNotEqual(r_fifo.returncode, 0)
        self.assertEqual(parse_ascii_json(r_fifo.stdout)["code"], "unsupported_file_type")

        leftovers = [p.name for p in self.files_dir.iterdir() if p.name.startswith(".plasma-fusion-dragshelf-")]
        self.assertEqual(leftovers, [])

    def test_enforces_entry_count_and_uncompressed_byte_caps(self) -> None:
        mod = load_helper()
        self.assertEqual(mod.MAX_ZIP_ENTRIES, 4096)
        self.assertEqual(mod.MAX_ZIP_UNCOMPRESSED_BYTES, 512 * 1024 * 1024)

        many_dir = self.files_dir / "many"
        many_dir.mkdir()
        for i in range(6):
            (many_dir / f"f{i}.txt").write_text("x", encoding="utf-8")
        with self.assertRaises(mod.DragshelfError) as ctx_entries:
            mod.create_zip_archive([str(many_dir)], max_entries=5, max_bytes=1024 * 1024)
        self.assertEqual(ctx_entries.exception.code, "zip_limit_exceeded")

        big_file = self.files_dir / "big.bin"
        big_file.write_bytes(b"A" * 2048)
        with self.assertRaises(mod.DragshelfError) as ctx_bytes:
            mod.create_zip_archive([str(big_file)], max_entries=100, max_bytes=1024)
        self.assertEqual(ctx_bytes.exception.code, "zip_limit_exceeded")

        leftovers = [p.name for p in self.files_dir.iterdir() if p.name.startswith(".plasma-fusion-dragshelf-")]
        self.assertEqual(leftovers, [])

    def test_single_quoted_exec_arguments_and_concurrent_zip_no_clobber(self) -> None:
        mod = load_helper()
        # KShell-compatible single-quoted Exec= tokenization preserves spaces and literal backslashes.
        self.assertEqual(
            mod._tokenize_exec("sh -c 'printf hello' %f"),
            [("sh", False), ("-c", False), ("printf hello", True), ("%f", False)],
        )
        self.assertEqual(
            mod._tokenize_exec(r"tool 'keep\slash' 'a b'"),
            [("tool", False), (r"keep\slash", True), ("a b", True)],
        )
        with self.assertRaises(ValueError):
            mod._tokenize_exec("sh -c 'unterminated")

        # Concurrent ZIP creation in the same directory with the same base stem never clobbers.
        import threading

        f_txt = self.files_dir / "report.txt"
        f_md = self.files_dir / "report.md"
        f_txt.write_text("txt-body\n", encoding="utf-8")
        f_md.write_text("md-body\n", encoding="utf-8")

        barrier = threading.Barrier(2)
        real_publish = mod._publish_archive_no_clobber

        def synced_publish(tmp_path: Path, parent: Path, base_stem: str) -> Path:
            barrier.wait(timeout=5.0)
            return real_publish(tmp_path, parent, base_stem)

        results: list[dict[str, object]] = []
        errors: list[BaseException] = []
        orig_publish = mod._publish_archive_no_clobber
        mod._publish_archive_no_clobber = synced_publish
        try:
            def worker(target: Path) -> None:
                try:
                    results.append(mod.create_zip_archive([str(target)]))
                except BaseException as exc:  # pragma: no cover
                    errors.append(exc)

            t1 = threading.Thread(target=worker, args=(f_txt,))
            t2 = threading.Thread(target=worker, args=(f_md,))
            t1.start()
            t2.start()
            t1.join(timeout=10.0)
            t2.join(timeout=10.0)
        finally:
            mod._publish_archive_no_clobber = orig_publish

        self.assertEqual(errors, [])
        self.assertEqual(len(results), 2)
        names = sorted(r["archive"]["name"] for r in results)
        self.assertEqual(names, ["report-2.zip", "report.zip"])
        archived_members = set()
        for r in results:
            with zipfile.ZipFile(r["archive"]["path"], "r") as zf:
                archived_members.update(zf.namelist())
        self.assertEqual(archived_members, {"report.txt", "report.md"})


class SendTest(BaseDragshelfTest):
    def test_send_targets_never_activates_kdeconnect_or_runs_localsend(self) -> None:
        kc_sentinel = self.root / "kdeconnect-invoked"
        ls_sentinel = self.root / "localsend-invoked"
        make_executable(
            self.bin_dir / "busctl",
            f"""#!{sys.executable}
import sys
if "NameHasOwner" in sys.argv and "org.kde.kdeconnect" in sys.argv:
    print("b false")
    sys.exit(0)
sys.exit(1)
""",
        )
        make_executable(
            self.bin_dir / "kdeconnect-cli",
            f"""#!{sys.executable}
open({str(kc_sentinel)!r}, "w").write("BAD")
""",
        )
        make_executable(
            self.bin_dir / "localsend-cli",
            f"""#!{sys.executable}
open({str(ls_sentinel)!r}, "w").write("BAD")
""",
        )
        env = self._base_env()
        # Without a terminal emulator for interactive destination selection, localsendAvailable stays false.
        res_no_term = run_cli(["send-targets"], env)
        self.assertEqual(res_no_term.returncode, 0, res_no_term.stderr)
        self.assertFalse(parse_ascii_json(res_no_term.stdout)["localsendAvailable"])

        make_executable(
            self.bin_dir / "konsole",
            f"""#!{sys.executable}
open({str(ls_sentinel)!r}, "w").write("BAD")
""",
        )
        res = run_cli(["send-targets"], env)
        self.assertEqual(res.returncode, 0, res.stderr)
        data = parse_ascii_json(res.stdout)
        self.assertEqual(
            data,
            {
                "status": "ok",
                "kdeConnectRunning": False,
                "kdeConnectDevices": [],
                "localsendAvailable": True,
            },
        )
        self.assertFalse(kc_sentinel.exists(), "kdeconnect-cli must NOT run when daemon is not owned")
        self.assertFalse(ls_sentinel.exists(), "localsend-cli and konsole must NOT run during send-targets")

        # When busctl itself is absent, send-targets stays ok and never invokes kdeconnect-cli.
        (self.bin_dir / "busctl").unlink()
        res_no_busctl = run_cli(["send-targets"], env)
        self.assertEqual(res_no_busctl.returncode, 0, res_no_busctl.stderr)
        data_nb = parse_ascii_json(res_no_busctl.stdout)
        self.assertFalse(data_nb["kdeConnectRunning"])
        self.assertEqual(data_nb["kdeConnectDevices"], [])
        self.assertFalse(kc_sentinel.exists())

    def test_send_targets_lists_sanitized_kdeconnect_devices_when_running_and_handles_missing_localsend(self) -> None:
        make_executable(
            self.bin_dir / "busctl",
            f"""#!{sys.executable}
import sys
if "NameHasOwner" in sys.argv and "org.kde.kdeconnect" in sys.argv:
    print("b true")
    sys.exit(0)
sys.exit(1)
""",
        )
        make_executable(
            self.bin_dir / "kdeconnect-cli",
            f"""#!{sys.executable}
import sys
if sys.argv[1:] == ["-a", "--id-name-only"]:
    print("dev_1:abc-2.0 Pixel\\u202e 9\\x07 Pro")
    print("bad;id Evil Phone")
    print("-flag-id Flag Phone")
    print("../escape Traversal")
    print("a" * 129 + " TooLong")
    print("good_id_2 Tablet")
    sys.exit(0)
sys.exit(1)
""",
        )
        env = self._base_env()
        res = run_cli(["send-targets"], env)
        self.assertEqual(res.returncode, 0, res.stderr)
        data = parse_ascii_json(res.stdout)
        self.assertEqual(
            data,
            {
                "status": "ok",
                "kdeConnectRunning": True,
                "kdeConnectDevices": [
                    {"id": "dev_1:abc-2.0", "name": "Pixel 9 Pro"},
                    {"id": "good_id_2", "name": "Tablet"},
                ],
                "localsendAvailable": False,
            },
        )

    def test_disconnected_media_stops_the_entire_batch_before_sharing(self) -> None:
        env = self._base_env()
        first = self.files_dir / "first.txt"
        first.touch()
        media = self.files_dir / "media"
        media.mkdir()
        second = media / "second.txt"
        second.touch()
        paths = [str(first), str(second)]
        inspected = run_cli(["inspect", "--", *paths], env)
        self.assertEqual([item["path"] for item in parse_ascii_json(inspected.stdout)["items"]], paths)
        media.rename(self.files_dir / "disconnected")
        called = self.root / "called"
        for tool in ("kdeconnect-cli", "localsend-cli"):
            make_executable(self.bin_dir / tool, f"#!{sys.executable}\nopen({str(called)!r}, 'w').close()\n")
        for args in (["send-kdeconnect", "phone"], ["send-localsend", "--to", "phone"]):
            with self.subTest(command=args[0]):
                result = run_cli([*args, "--", *paths], env)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(parse_ascii_json(result.stdout)["code"], "not_found")
                self.assertFalse(called.exists())

    def test_send_kdeconnect_validates_device_id_files_and_invokes_per_file(self) -> None:
        f1 = self.files_dir / "photo.png"
        f2 = self.files_dir / "doc.pdf"
        f1.write_bytes(b"png")
        f2.write_bytes(b"pdf")
        subdir = self.files_dir / "folder"
        subdir.mkdir()
        env = self._base_env()

        # Absent kdeconnect-cli -> clean tool_missing error
        r_missing = run_cli(["send-kdeconnect", "dev_1", "--", str(f1)], env)
        self.assertNotEqual(r_missing.returncode, 0)
        self.assertEqual(parse_ascii_json(r_missing.stdout)["code"], "tool_missing")

        log_path = self.root / "kc-calls.jsonl"
        make_executable(
            self.bin_dir / "kdeconnect-cli",
            f"""#!{sys.executable}
import json, sys
with open({str(log_path)!r}, "a", encoding="utf-8") as fh:
    fh.write(json.dumps(sys.argv[1:]) + "\\n")
""",
        )

        # Invalid device IDs rejected
        for bad_id in ("bad;id", "../dev", "dev name", "-flag", "dev_1\n", "a" * 129, ""):
            r_bad = run_cli(["send-kdeconnect", "--dry-run", bad_id, "--", str(f1)], env)
            self.assertNotEqual(r_bad.returncode, 0, f"must reject device id {bad_id!r}")
            self.assertEqual(parse_ascii_json(r_bad.stdout)["status"], "error")

        # Directories rejected clearly
        r_dir = run_cli(["send-kdeconnect", "--dry-run", "dev_1:ok", "--", str(subdir)], env)
        self.assertNotEqual(r_dir.returncode, 0)
        self.assertEqual(parse_ascii_json(r_dir.stdout)["code"], "directory_not_supported")

        # Dry run
        r_dry = run_cli(["send-kdeconnect", "--dry-run", "dev_1:ok-2.0", "--", f1.as_uri(), str(f2)], env)
        self.assertEqual(r_dry.returncode, 0, r_dry.stderr)
        d_dry = parse_ascii_json(r_dry.stdout)
        self.assertTrue(d_dry["dryRun"])
        self.assertEqual(
            d_dry["commands"],
            [
                [str(self.bin_dir / "kdeconnect-cli"), "-d", "dev_1:ok-2.0", "--share", str(f1)],
                [str(self.bin_dir / "kdeconnect-cli"), "-d", "dev_1:ok-2.0", "--share", str(f2)],
            ],
        )

        # Real execution invokes once per file
        r_real = run_cli(["send-kdeconnect", "dev_1:ok-2.0", "--", f1.as_uri(), str(f2)], env)
        self.assertEqual(r_real.returncode, 0, r_real.stderr)
        d_real = parse_ascii_json(r_real.stdout)
        self.assertEqual(d_real["sent"], [str(f1), str(f2)])
        self.assertEqual(d_real["submitted"], [str(f1), str(f2)])
        calls = [json.loads(line) for line in log_path.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(
            calls,
            [
                ["-d", "dev_1:ok-2.0", "--share", str(f1)],
                ["-d", "dev_1:ok-2.0", "--share", str(f2)],
            ],
        )

        # Unreadable regular file fails preflight cleanly before invoking kdeconnect-cli.
        if os.geteuid() != 0:
            unreadable = self.files_dir / "secret.bin"
            unreadable.write_bytes(b"locked")
            unreadable.chmod(0o000)
            try:
                before_lines = len(log_path.read_text(encoding="utf-8").splitlines())
                r_perm = run_cli(["send-kdeconnect", "dev_1:ok-2.0", "--", str(unreadable)], env)
                self.assertNotEqual(r_perm.returncode, 0)
                self.assertEqual(parse_ascii_json(r_perm.stdout)["code"], "permission_denied")
                after_lines = len(log_path.read_text(encoding="utf-8").splitlines())
                self.assertEqual(before_lines, after_lines)
            finally:
                unreadable.chmod(0o600)

    def test_send_localsend_absent_dry_run_and_detached_launch(self) -> None:
        f1 = self.files_dir / "a.txt"
        f2 = self.files_dir / "b.txt"
        f1.write_text("a\n", encoding="utf-8")
        f2.write_text("b\n", encoding="utf-8")
        env = self._base_env()

        # Absent localsend-cli -> clean error JSON
        r_missing = run_cli(["send-localsend", "--", str(f1)], env)
        self.assertNotEqual(r_missing.returncode, 0)
        self.assertEqual(parse_ascii_json(r_missing.stdout)["code"], "tool_missing")

        record = self.root / "localsend-call.json"
        record_tmp = self.root / "localsend-call.tmp"
        make_executable(
            self.bin_dir / "localsend-cli",
            f"""#!{sys.executable}
import json, os, sys
with open({str(record_tmp)!r}, "w", encoding="utf-8") as fh:
    fh.write(json.dumps(sys.argv[1:]))
os.replace({str(record_tmp)!r}, {str(record)!r})
""",
        )

        # Without a terminal emulator, interactive send-localsend fails cleanly with terminal_missing.
        r_no_term = run_cli(["send-localsend", "--dry-run", "--", f1.as_uri(), str(f2)], env)
        self.assertNotEqual(r_no_term.returncode, 0)
        self.assertEqual(parse_ascii_json(r_no_term.stdout)["code"], "terminal_missing")

        # Explicit --to target runs localsend-cli directly without needing a terminal, and validates input.
        for bad_to in ("--flag", "Pixel\t9", "Pixel\n9"):
            r_bad_to = run_cli(["send-localsend", f"--to={bad_to}", "--", str(f1)], env)
            self.assertNotEqual(r_bad_to.returncode, 0, f"must reject --to {bad_to!r}")
            self.assertEqual(parse_ascii_json(r_bad_to.stdout)["code"], "invalid_target")

        r_to_dry = run_cli(["send-localsend", "--dry-run", "--to", "Pixel 9", "--", f1.as_uri(), str(f2)], env)
        self.assertEqual(r_to_dry.returncode, 0, r_to_dry.stderr)
        d_to_dry = parse_ascii_json(r_to_dry.stdout)
        self.assertFalse(d_to_dry["interactive"])
        self.assertEqual(
            d_to_dry["command"],
            [str(self.bin_dir / "localsend-cli"), "send", "--to", "Pixel 9", "--", str(f1), str(f2)],
        )

        # Interactive launch opens localsend-cli inside a visible terminal emulator (e.g. konsole -e).
        term_record = self.root / "konsole-call.json"
        term_record_tmp = self.root / "konsole-call.tmp"
        make_executable(
            self.bin_dir / "konsole",
            f"""#!{sys.executable}
import json, os, subprocess, sys
with open({str(term_record_tmp)!r}, "w", encoding="utf-8") as fh:
    fh.write(json.dumps(sys.argv[1:]))
os.replace({str(term_record_tmp)!r}, {str(term_record)!r})
if len(sys.argv) >= 3 and sys.argv[1] == "-e":
    subprocess.run(sys.argv[2:], check=False)
""",
        )

        r_dry = run_cli(["send-localsend", "--dry-run", "--", f1.as_uri(), str(f2)], env)
        self.assertEqual(r_dry.returncode, 0, r_dry.stderr)
        d_dry = parse_ascii_json(r_dry.stdout)
        self.assertTrue(d_dry["dryRun"])
        self.assertTrue(d_dry["interactive"])
        self.assertEqual(
            d_dry["command"],
            [str(self.bin_dir / "konsole"), "-e", str(self.bin_dir / "localsend-cli"), "send", "--", str(f1), str(f2)],
        )
        self.assertFalse(record.exists())

        r_real = run_cli(["send-localsend", "--", f1.as_uri(), str(f2)], env)
        self.assertEqual(r_real.returncode, 0, r_real.stderr)
        d_real = parse_ascii_json(r_real.stdout)
        self.assertEqual(d_real["status"], "ok")
        self.assertTrue(d_real["launched"])
        self.assertTrue(d_real["interactive"])
        deadline = time.monotonic() + 3.0
        while (not record.exists() or not term_record.exists()) and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertTrue(term_record.exists(), "detached konsole did not run")
        self.assertTrue(record.exists(), "detached localsend-cli did not run inside konsole")
        self.assertEqual(
            json.loads(term_record.read_text(encoding="utf-8")),
            ["-e", str(self.bin_dir / "localsend-cli"), "send", "--", str(f1), str(f2)],
        )
        self.assertEqual(json.loads(record.read_text(encoding="utf-8")), ["send", "--", str(f1), str(f2)])

    def test_hardening_uri_bytes_dotdot_locale_empty_exec_zip_io_and_batch_budget(self) -> None:
        mod = load_helper()

        # 1. Non-UTF-8 percent-encoded file:// URI bytes round-trip via surrogateescape without corruption.
        raw_name = os.fsdecode(b"raw\x80byte.txt")
        raw_path = os.path.join(str(self.files_dir), raw_name)
        with open(raw_path, "wb") as fh:
            fh.write(b"raw")
        uri = "file://" + str(self.files_dir) + "/raw%80byte.txt"
        self.assertEqual(mod.normalize_local_path(uri), raw_path)

        # 2. '..' after a directory symlink resolves against the target parent, while leaf symlinks stay intact.
        real_parent = self.root / "real_parent"
        real_child = real_parent / "child"
        real_child.mkdir(parents=True)
        (real_parent / "target.txt").write_text("real\n", encoding="utf-8")
        dir_link = self.files_dir / "dir_link"
        dir_link.symlink_to(real_child)
        self.assertEqual(
            mod.normalize_local_path(f"{dir_link}/../target.txt"),
            str((real_parent / "target.txt").resolve()),
        )
        leaf_link = self.files_dir / "leaf_link.txt"
        leaf_link.symlink_to(real_parent / "target.txt")
        self.assertEqual(mod.normalize_local_path(str(leaf_link)), str(leaf_link))

        # 3. Locale modifier preserved when encoding suffix is stripped (sr_RS.UTF-8@latin -> sr_RS@latin).
        keys = mod._locale_keys({"LANG": "sr_RS.UTF-8@latin"})
        self.assertIn("sr_RS@latin", keys)
        self.assertIn("sr@latin", keys)

        # 4. Actions whose Exec= produces an empty argv are omitted by list-actions.
        sample = self.files_dir / "sample.txt"
        sample.write_text("hi\n", encoding="utf-8")
        menu_dir = self.data_home / "kio/servicemenus"
        menu_dir.mkdir(parents=True, exist_ok=True)
        (menu_dir / "empty-exec.desktop").write_text(
            "[Desktop Entry]\nType=Service\nMimeType=text/plain;\nActions=blank;ok;\n"
            "[Desktop Action blank]\nName=Blank\nExec=\"\" %F\n"
            "[Desktop Action ok]\nName=Valid\nExec=true %F\n",
            encoding="utf-8",
        )
        r_list = run_cli(["list-actions", "--", str(sample)], self._base_env())
        self.assertEqual(r_list.returncode, 0, r_list.stderr)
        action_ids = [a["actionId"] for a in parse_ascii_json(r_list.stdout)["actions"]]
        self.assertEqual(action_ids, ["ok"])

        # 5. ZIP publish falls back to renameat2(RENAME_NOREPLACE) when os.link raises EPERM,
        #    and refuses to overwrite if both atomic primitives are unsupported.
        tmp_zip = self.files_dir / ".plasma-fusion-dragshelf-fallback.zip"
        tmp_zip.write_bytes(b"zip-bytes")
        orig_link = os.link
        try:
            def deny_link(_src: object, _dst: object) -> None:
                raise PermissionError(1, "Operation not permitted")

            os.link = deny_link  # type: ignore[assignment]
            published = mod._publish_archive_no_clobber(tmp_zip, self.files_dir, "fallback")
            self.assertEqual(published.name, "fallback.zip")
            self.assertEqual(published.read_bytes(), b"zip-bytes")
        finally:
            os.link = orig_link

        # 6. OSError during ZIP creation becomes structured io_error instead of an unhandled traceback.
        if os.geteuid() != 0:
            ro_dir = self.files_dir / "readonly_parent"
            ro_dir.mkdir()
            ro_file = ro_dir / "doc.txt"
            ro_file.write_text("hi\n", encoding="utf-8")
            ro_dir.chmod(0o555)
            try:
                r_io = run_cli(["builtin", "zip", "--", str(ro_file)], self._base_env())
                self.assertNotEqual(r_io.returncode, 0)
                self.assertEqual(parse_ascii_json(r_io.stdout)["code"], "io_error")
            finally:
                ro_dir.chmod(0o755)

        # 7. cmd_send_kdeconnect enforces monotonic batch timeout across multiple files.
        f_a = self.files_dir / "budget-a.txt"
        f_b = self.files_dir / "budget-b.txt"
        f_a.write_text("a\n", encoding="utf-8")
        f_b.write_text("b\n", encoding="utf-8")
        make_executable(
            self.bin_dir / "kdeconnect-cli",
            f"""#!{sys.executable}
import time
time.sleep(0.25)
""",
        )
        old_budget = mod.KDECONNECT_BATCH_BUDGET_S
        try:
            mod.KDECONNECT_BATCH_BUDGET_S = 0.25
            with self.assertRaises(mod.DragshelfError) as ctx_budget:
                mod.cmd_send_kdeconnect("dev_1", [str(f_a), str(f_b)], False, self._base_env())
            self.assertEqual(ctx_budget.exception.code, "timeout")
        finally:
            mod.KDECONNECT_BATCH_BUDGET_S = old_budget


if __name__ == "__main__":
    unittest.main()
