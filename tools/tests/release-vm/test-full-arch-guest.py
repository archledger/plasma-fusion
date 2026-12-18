#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offline unit tests for full-arch-guest.sh with temp pacman DB, stand-ins, and real PTYs."""

import io
import json
import os
import pwd
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCRIPT = HERE / "full-arch-guest.sh"
TOOL = HERE / "full-lane-tool.py"

KWIN_REPO = "archledger/kwin"
PF_REPO = "archledger/plasma-fusion"
SHA_KWIN = "1" * 40
SHA_PF = "2" * 40
SHA_RECIPES = "3" * 40

SEVEN = (
    "plasma-fusion",
    "plasma-fusion-decoration",
    "plasma-fusion-settings",
    "plasma-fusion-navigation",
    "plasma-fusion-quicklook",
    "plasma-fusion-copytext",
    "plasma-fusion-style",
    "plasma-fusion-launcherentry",
)
SET_NAMES = ("kwin-fusion", *SEVEN, "plasma-fusion-full")
QT_MODULES = (
    "qt6-5compat",
    "qt6-base",
    "qt6-declarative",
    "qt6-multimedia",
    "qt6-svg",
    "qt6-tools",
)
PLASMA_DEPS = (
    "aurorae",
    "breeze",
    "kdecoration",
    "kglobalacceld",
    "knighttime",
    "kscreenlocker",
    "kwayland",
    "libplasma",
    "milou",
    "plasma-activities",
)
PLASMA_WATCHED = (
    "kdecoration",
    "kscreenlocker",
    "libplasma",
    "plasma-desktop",
    "plasma-workspace",
    "powerdevil",
)
PLASMA_HELD_DEPENDS = (
    "aurorae",
    "breeze",
    "kdecoration",
    "kglobalacceld",
    "knighttime",
    "kscreenlocker",
    "kwayland",
    "layer-shell-qt",
    "libplasma",
    "milou",
    "plasma-activities",
    "plasma-desktop",
    "plasma-workspace",
    "plasma5support",
    "powerdevil",
    "systemsettings",
)
PLASMA_HELD_CONFLICTS = ("bluedevil", "plasma-nm", "plasma-pa", "print-manager", "spectacle")
PLASMA_EPOCHS = {"bluedevil": "1", "print-manager": "2"}
GLOBAL_SIGLEVEL = [
    "PackageRequired",
    "PackageTrustedOnly",
    "DatabaseOptional",
    "DatabaseTrustedOnly",
]

SAMPLE_CONF = """# Pacman config header
[options]
HoldPkg = pacman glibc
Architecture = auto
SigLevel = Required DatabaseOptional

#[core-testing]
#Include = /etc/pacman.d/mirrorlist
  # [plasma-fusion-full-candidates]

  [core]\t
Usage = All
SigLevel = PackageOptional
Server = https://mirror.one.invalid/$repo/os/$arch
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

[options]
NoExtract = usr/share/doc/*
"""


def _extract_sections(conf_text: str) -> list[tuple[str, list[str]]]:
    sections: list[tuple[str, list[str]]] = []
    cur_name: str | None = None
    cur_lines: list[str] = []
    for line in conf_text.splitlines():
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            if cur_name is not None:
                sections.append((cur_name, cur_lines))
            cur_name = stripped[1:-1]
            cur_lines = []
        elif cur_name is not None and stripped:
            cur_lines.append(line)
    if cur_name is not None:
        sections.append((cur_name, cur_lines))
    return sections


def _build_standin_pacman(
    bin_dir: Path,
    kwin_provider: str = "kwin-fusion",
    set_num: int = 103,
    missing_qi: str = "",
) -> None:
    kwin_ver = f"6.8.4.pf1-{set_num}"
    pf_ver = f"0.9.1-{set_num}"
    qt = "6.12.1"

    kwin_deps = [f"{m}={qt}" for m in (
        "qt6-5compat", "qt6-base", "qt6-declarative", "qt6-svg", "qt6-tools"
    )]
    for dep in PLASMA_DEPS:
        kwin_deps.extend([f"{dep}>=6.8.0", f"{dep}<6.8.80"])

    deps_map: dict[str, list[str]] = {
        "kwin-fusion": kwin_deps,
        "plasma-fusion": ["plasma-workspace", "qt6-declarative"],
        "plasma-fusion-decoration": [f"plasma-fusion={pf_ver}", "kdecoration", f"qt6-base={qt}"],
        "plasma-fusion-settings": [
            f"plasma-fusion={pf_ver}", f"qt6-declarative={qt}", f"qt6-base={qt}"
        ],
        "plasma-fusion-navigation": [
            f"plasma-fusion={pf_ver}", f"qt6-declarative={qt}", f"qt6-base={qt}"
        ],
        "plasma-fusion-quicklook": [
            f"plasma-fusion={pf_ver}",
            f"qt6-declarative={qt}",
            f"qt6-multimedia={qt}",
            f"qt6-base={qt}",
        ],
        "plasma-fusion-copytext": [
            f"plasma-fusion={pf_ver}", f"qt6-declarative={qt}", f"qt6-base={qt}"
        ],
        "plasma-fusion-style": [f"plasma-fusion={pf_ver}", "breeze", f"qt6-base={qt}"],
        "plasma-fusion-launcherentry": [
            f"plasma-fusion={pf_ver}", f"qt6-declarative={qt}", f"qt6-base={qt}"
        ],
    }
    full_deps = [f"kwin-fusion={kwin_ver}", *(f"{n}={pf_ver}" for n in SEVEN)]
    for name in PLASMA_HELD_DEPENDS:
        ep = PLASMA_EPOCHS.get(name, "")
        prefix = f"{ep}:" if ep else ""
        full_deps.extend([f"{name}>={prefix}6.8.0", f"{name}<{prefix}6.8.80"])
    deps_map["plasma-fusion-full"] = full_deps

    group_names = sorted([*PLASMA_HELD_DEPENDS, *PLASMA_HELD_CONFLICTS, "kwin"])
    si_blocks = [
        "Repository      : extra-testing\nName            : bluedevil\nVersion         : 1:6.8.4-2"
    ]
    for gname in group_names:
        ep = PLASMA_EPOCHS.get(gname, "")
        prefix = f"{ep}:" if ep else ""
        si_blocks.append(
            f"Repository      : extra\nName            : {gname}\nVersion         : {prefix}6.8.4-1"
        )

    qi_blocks: dict[str, str] = {}
    for name in SET_NAMES:
        if name == missing_qi:
            continue
        ver = kwin_ver if name == "kwin-fusion" else pf_ver
        arch = "any" if name in ("plasma-fusion", "plasma-fusion-full") else "x86_64"
        lines = [
            f"Name            : {name}",
            f"Version         : {ver}",
            f"Architecture    : {arch}",
            f"Depends On      : {deps_map[name][0]}",
        ]
        for dep in deps_map[name][1:]:
            lines.append(f"                  {dep}")
        if name == "plasma-fusion-full":
            lines.append("Optional Deps   : plasma-nm>=6.8.80  bluedevil>=6.8.80")
            confs = []
            for cname in PLASMA_HELD_CONFLICTS:
                ep = PLASMA_EPOCHS.get(cname, "")
                prefix = f"{ep}:" if ep else ""
                confs.append(f"{cname}>={prefix}6.8.80")
            lines.append(f"Conflicts With  : {confs[0]}")
            for conf in confs[1:]:
                lines.append(f"                  {conf}")
        else:
            lines.append("Optional Deps   : None")
            lines.append("Conflicts With  : kwin" if name == "kwin-fusion" else "None")
        qi_blocks[name] = "\n".join(lines)

    pkg_list = [f"kwin-fusion {kwin_ver}", *(f"{n} {pf_ver}" for n in SEVEN)]
    pkg_list.append(f"plasma-fusion-full {pf_ver}")
    pkg_list.extend(f"{m} 6.12.1-2" for m in QT_MODULES)
    pkg_list.extend([
        "plasma-desktop 6.8.4-1",
        "plasma-workspace 6.8.4-1",
        "libplasma 6.8.4-1",
        "kdecoration 6.8.4-1",
        "kscreenlocker 6.8.4-1",
        "powerdevil 6.8.4-1",
        "bluedevil 1:6.8.4-1",
        "plasma-nm 6.8.4-1",
        "plasma-pa 6.8.4-1",
    ])

    data = {
        "kwin_provider": kwin_provider,
        "pkg_list": pkg_list,
        "qi_blocks": qi_blocks,
        "group_names": group_names,
        "si_blocks": si_blocks,
    }
    (bin_dir / "pacman-data.json").write_text(json.dumps(data), encoding="utf-8")

    pacman_py = bin_dir / "pacman"
    pacman_py.write_text(
        f"""#!{sys.executable}
import json
import sys
from pathlib import Path

data = json.loads((Path(__file__).resolve().parent / "pacman-data.json").read_text())
args = sys.argv[1:]
if args == ["-Qq", "kwin"]:
    print(data["kwin_provider"])
    sys.exit(0)
if args == ["-Q"]:
    print("\\n".join(data["pkg_list"]))
    sys.exit(0)
if args == ["-Qq"]:
    print("\\n".join(line.split()[0] for line in data["pkg_list"]))
    sys.exit(0)
if args[:1] == ["-Qi"]:
    out = []
    rc = 0
    for name in args[1:]:
        if name in data["qi_blocks"]:
            out.append(data["qi_blocks"][name])
        else:
            sys.stderr.write(f"error: package '{{name}}' was not found\\n")
            rc = 1
    if out:
        print("\\n\\n".join(out))
    sys.exit(rc)
if args == ["-Sgq", "plasma"]:
    print("\\n".join(data["group_names"]))
    sys.exit(0)
if args[:1] == ["-Si"]:
    print("\\n\\n".join(data["si_blocks"]))
    sys.exit(0)
sys.stderr.write(f"unexpected pacman args: {{args}}\\n")
sys.exit(99)
""",
        encoding="utf-8",
    )
    pacman_py.chmod(0o755)


def _build_standin_pacman_conf(
    bin_dir: Path,
    section: str = "plasma-fusion-full-candidates",
    server: str = "https://example.invalid/candidates",
    fail_section: bool = False,
) -> None:
    pconf = bin_dir / "pacman-conf"
    pconf.write_text(
        f"""#!{sys.executable}
import sys

args = sys.argv[1:]
if args == ["--repo-list"]:
    print({section!r})
    print("core")
    print("extra")
    sys.exit(0)
if args == [f"--repo={section}", "Server"]:
    if {fail_section!r}:
        sys.stderr.write("error: repo not configured\\n")
        sys.exit(1)
    print({server!r})
    sys.exit(0)
if args == [f"--repo={section}", "SigLevel"]:
    if {fail_section!r}:
        sys.stderr.write("error: repo not configured\\n")
        sys.exit(1)
    sys.exit(0)
if args == ["SigLevel"]:
    for line in {GLOBAL_SIGLEVEL!r}:
        print(line)
    sys.exit(0)
sys.stderr.write(f"unexpected pacman-conf args: {{args}}\\n")
sys.exit(99)
""",
        encoding="utf-8",
    )
    pconf.chmod(0o755)


def _build_standin_sudo(
    bin_dir: Path,
    log_path: Path,
    privileged_files: dict[str, str],
    allow_exec: tuple[str, ...] = (),
) -> None:
    sudo_py = bin_dir / "sudo"
    sudo_py.write_text(
        f"""#!{sys.executable}
import json
import subprocess
import sys
from pathlib import Path

args = sys.argv[1:]
with Path({str(log_path)!r}).open("a", encoding="utf-8") as fh:
    fh.write(json.dumps(args) + "\\n")

if not args or args[0] != "-n":
    sys.stderr.write("standin sudo requires -n\\n")
    sys.exit(1)
cmd = args[1:]
allowed_exec = {allow_exec!r}
if cmd and cmd[0] in allowed_exec:
    res = subprocess.run([str(Path(__file__).resolve().parent / cmd[0]), *cmd[1:]])
    sys.exit(res.returncode)
root_files = {privileged_files!r}
if len(cmd) >= 2 and cmd[0] == "cat":
    target = cmd[-1]
    if target in root_files:
        sys.stdout.write(root_files[target])
        sys.exit(0)
    sys.stderr.write(f"cat: {{target}}: No such file or directory\\n")
    sys.exit(1)
if cmd and cmd[0] == "awk" and len(cmd) >= 2:
    target = cmd[-1]
    if target in root_files:
        res = subprocess.run(["awk", *cmd[1:-1]], input=root_files[target], text=True)
        sys.exit(res.returncode)
    sys.stderr.write(f"awk: fatal: cannot open file `{{target}}' for reading\\n")
    sys.exit(2)
if cmd and Path(cmd[0]).name == "python3":
    res = subprocess.run([sys.executable, *cmd[1:]])
    sys.exit(res.returncode)
sys.stderr.write(f"unexpected sudo cmd: {{cmd}}\\n")
sys.exit(99)
""",
        encoding="utf-8",
    )
    sudo_py.chmod(0o755)


class FullArchGuestTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.root.chmod(0o755)
        self.bin_dir = self.root / "bin"
        self.bin_dir.mkdir()
        self.bin_dir.chmod(0o755)
        self.unpriv_tmp = self.root / "unpriv-tmp"
        self.unpriv_tmp.mkdir()
        self.unpriv_tmp.chmod(0o777)

    @staticmethod
    def _ensure_traversable(path: Path) -> None:
        if path.is_dir():
            path.chmod(0o755)
            for child in path.iterdir():
                FullArchGuestTest._ensure_traversable(child)
        elif path.is_file():
            mode = stat.S_IMODE(path.stat().st_mode)
            if mode == 0o000:
                return
            path.chmod(0o755 if mode & 0o111 else 0o644)

    def _run(
        self,
        *args: str,
        extra_env: dict[str, str] | None = None,
        text: bool = True,
        timeout: int = 20,
        as_unprivileged: bool = False,
    ) -> subprocess.CompletedProcess:
        run_home = self.root
        script_path = SCRIPT
        run_kwargs: dict = {}
        if as_unprivileged and os.geteuid() == 0:
            pw = pwd.getpwnam("nobody")
            run_kwargs["user"] = pw.pw_uid
            run_kwargs["group"] = pw.pw_gid
            run_kwargs["extra_groups"] = []
            run_home = self.unpriv_tmp
            self.unpriv_tmp.chmod(0o777)
            self._ensure_traversable(self.bin_dir)
            local_script = self.root / "full-arch-guest-copy.sh"
            shutil.copy2(SCRIPT, local_script)
            local_script.chmod(0o644)
            script_path = local_script
        env = {
            "HOME": str(run_home),
            "TMPDIR": str(run_home),
            "PATH": f"{self.bin_dir}:/usr/bin:/bin",
            "LC_ALL": "C",
        }
        if extra_env:
            env.update(extra_env)
        return subprocess.run(
            ["bash", str(script_path), *args],
            env=env,
            capture_output=True,
            text=text,
            timeout=timeout,
            **run_kwargs,
        )

    def test_configure_repos_order_and_preserves_options_and_mode(self):
        expected = {
            "extra": ["core", "extra"],
            "testing": ["core-testing", "core", "extra-testing", "extra"],
            "kde-unstable": [
                "kde-unstable",
                "core-testing",
                "core",
                "extra-testing",
                "extra",
            ],
        }
        for target, want_repos in expected.items():
            with self.subTest(target=target):
                conf = self.root / f"pacman-{target}.conf"
                conf.write_text(SAMPLE_CONF, encoding="utf-8")
                conf.chmod(0o640)

                res = self._run("configure-repos", target, str(conf))
                self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
                self.assertEqual(stat.S_IMODE(conf.stat().st_mode), 0o640)

                text = conf.read_text(encoding="utf-8")
                self.assertIn("# Pacman config header", text)
                self.assertIn("#[core-testing]", text)
                self.assertIn("  # [plasma-fusion-full-candidates]", text)
                self.assertNotIn("Usage = All", text)
                self.assertNotIn("SigLevel = PackageOptional", text)

                sections = _extract_sections(text)
                self.assertEqual(
                    [name for name, _ in sections],
                    ["options", "options", *want_repos],
                )
                self.assertIn("HoldPkg = pacman glibc", sections[0][1])
                self.assertIn("NoExtract = usr/share/doc/*", sections[1][1])
                for _, lines in sections[2:]:
                    self.assertEqual(
                        lines,
                        [
                            "Server = https://mirror.one.invalid/$repo/os/$arch",
                            "Include = /etc/pacman.d/mirrorlist",
                        ],
                    )

        # Read-only config triggers sudo -n python3 -I fallback.
        sudo_dir = self.root / "sudo-conf-logs"
        sudo_dir.mkdir()
        sudo_dir.chmod(0o777)
        sudo_log = sudo_dir / "sudo-conf.jsonl"
        _build_standin_sudo(self.bin_dir, sudo_log, {})
        ro_dir = self.root / "ro-conf-dir"
        ro_dir.mkdir()
        ro_dir.chmod(0o777)
        ro_conf = ro_dir / "ro-pacman.conf"
        ro_conf.write_text(SAMPLE_CONF, encoding="utf-8")
        ro_conf.chmod(0o444)
        res_ro = self._run("configure-repos", "extra", str(ro_conf), as_unprivileged=True)
        self.assertEqual(res_ro.returncode, 0, res_ro.stderr)
        self.assertEqual(stat.S_IMODE(ro_conf.stat().st_mode), 0o444)
        ro_conf.chmod(0o644)
        self.assertTrue(sudo_log.is_file())
        sudo_calls = [json.loads(ln) for ln in sudo_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(sudo_calls[0][:2], ["-n", "python3"])
        self.assertEqual(
            [name for name, _ in _extract_sections(ro_conf.read_text(encoding="utf-8"))],
            ["options", "options", "core", "extra"],
        )

        # Refusals exit 2 without modifying CONF.
        bad_cases = [
            ("unknown-target", "bogus", SAMPLE_CONF),
            ("missing-core", "extra", "[options]\nSigLevel = Required\n[extra]\nInclude = m\n"),
            ("no-mirrors", "extra", "[options]\n[core]\nUsage = All\n[extra]\nInclude = m\n"),
        ]
        for label, target, content in bad_cases:
            with self.subTest(bad=label):
                conf = self.root / f"bad-{label}.conf"
                conf.write_text(content, encoding="utf-8")
                conf.chmod(0o640)
                res = self._run("configure-repos", target, str(conf))
                self.assertEqual(res.returncode, 2, res.stderr)
                self.assertEqual(conf.read_text(encoding="utf-8"), content)

        res_missing = self._run("configure-repos", "extra", str(self.root / "missing.conf"))
        self.assertEqual(res_missing.returncode, 2, res_missing.stderr)

    def test_switch_repo_replaces_leading_section_and_target_atomically(self):
        start_conf = (
            "# Header\n[options]\nArchitecture = auto\nSigLevel = Required\n\n"
            "[plasma-fusion-full]\n"
            "Server = https://old.example/repo\n"
            "SigLevel = PackageOptional\n\n"
            "  [core]\t\nUsage = Sync\nInclude = /etc/pacman.d/mirrorlist\n\n"
            "[extra]\nInclude = /etc/pacman.d/mirrorlist\n\n"
            "[options]\nNoExtract = usr/share/man/*\n"
        )
        conf = self.root / "switch.conf"
        conf.write_text(start_conf, encoding="utf-8")
        conf.chmod(0o640)

        res = self._run(
            "switch-repo",
            "plasma-fusion-full",
            "plasma-fusion-full-candidates",
            "https://cand.example/repo",
            "testing",
            str(conf),
        )
        self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
        self.assertEqual(stat.S_IMODE(conf.stat().st_mode), 0o640)
        text = conf.read_text(encoding="utf-8")
        self.assertNotIn("old.example", text)
        self.assertNotIn("PackageOptional", text)
        self.assertNotIn("Usage = Sync", text)

        sections = _extract_sections(text)
        self.assertEqual(
            [name for name, _ in sections],
            [
                "options",
                "options",
                "plasma-fusion-full-candidates",
                "core-testing",
                "core",
                "extra-testing",
                "extra",
            ],
        )
        self.assertEqual(sections[2][1], ["Server = https://cand.example/repo"])
        for _, lines in sections[3:]:
            self.assertEqual(lines, ["Include = /etc/pacman.d/mirrorlist"])

        # Refusals exit 2 and leave CONF untouched.
        not_first = (
            "[options]\nArchitecture = auto\n\n"
            "[core]\nInclude = /etc/pacman.d/mirrorlist\n\n"
            "[plasma-fusion-full]\nServer = https://old.example/repo\n"
        )
        refusal_cases = [
            ("missing-old", start_conf, ("other-repo", "new-repo", "https://x/y", "extra")),
            (
                "old-not-first",
                not_first,
                ("plasma-fusion-full", "new-repo", "https://x/y", "extra"),
            ),
            (
                "server-newline-injection",
                start_conf,
                ("plasma-fusion-full", "new-repo", "https://x/y\nSigLevel = Never", "extra"),
            ),
            (
                "server-space-injection",
                start_conf,
                ("plasma-fusion-full", "new-repo", "https://x/y #comment", "extra"),
            ),
            (
                "server-bad-scheme",
                start_conf,
                ("plasma-fusion-full", "new-repo", "ftp://x/y", "extra"),
            ),
            (
                "server-malformed-ipv6",
                start_conf,
                ("plasma-fusion-full", "new-repo", "https://[bad", "extra"),
            ),
            (
                "new-section-brackets",
                start_conf,
                ("plasma-fusion-full", "bad[sec]", "https://x/y", "extra"),
            ),
            (
                "new-section-options",
                start_conf,
                ("plasma-fusion-full", "options", "https://x/y", "extra"),
            ),
            (
                "new-section-collides-arch",
                start_conf,
                ("plasma-fusion-full", "core", "https://x/y", "extra"),
            ),
            (
                "bad-target",
                start_conf,
                ("plasma-fusion-full", "new-repo", "https://x/y", "bogus"),
            ),
        ]
        for label, content, argv in refusal_cases:
            with self.subTest(case=label):
                bad_conf = self.root / f"sw-{label}.conf"
                bad_conf.write_text(content, encoding="utf-8")
                bad_conf.chmod(0o640)
                r = self._run("switch-repo", *argv, str(bad_conf))
                self.assertEqual(r.returncode, 2, r.stderr)
                self.assertEqual(bad_conf.read_text(encoding="utf-8"), content)

        # Read-only config triggers sudo -n python3 -I fallback for switch-repo too.
        sudo_dir = self.root / "sudo-switch-logs"
        sudo_dir.mkdir()
        sudo_dir.chmod(0o777)
        sudo_log = sudo_dir / "sudo-switch.jsonl"
        _build_standin_sudo(self.bin_dir, sudo_log, {})
        ro_dir = self.root / "ro-switch-dir"
        ro_dir.mkdir()
        ro_dir.chmod(0o777)
        ro_sw = ro_dir / "ro-switch.conf"
        ro_sw.write_text(start_conf, encoding="utf-8")
        ro_sw.chmod(0o444)
        res_ro = self._run(
            "switch-repo",
            "plasma-fusion-full",
            "plasma-fusion-full-candidates",
            "https://cand.example/repo",
            "extra",
            str(ro_sw),
            as_unprivileged=True,
        )
        self.assertEqual(res_ro.returncode, 0, res_ro.stderr)
        self.assertEqual(stat.S_IMODE(ro_sw.stat().st_mode), 0o444)
        ro_sw.chmod(0o644)
        self.assertTrue(sudo_log.is_file())
        sudo_calls = [json.loads(ln) for ln in sudo_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(sudo_calls[0][:2], ["-n", "python3"])
        self.assertEqual(
            [name for name, _ in _extract_sections(ro_sw.read_text(encoding="utf-8"))],
            ["options", "options", "plasma-fusion-full-candidates", "core", "extra"],
        )

    def _populate_guest_root(
        self,
        guest_root: Path,
        db_root: Path,
        set_num: int = 103,
        skip_xdata_for: str = "",
        with_stock_kwin_dir: bool = False,
        with_rebuild_files: bool = False,
        restore_mode: str = "sudo",
    ) -> dict[str, list[str] | None]:
        local_dir = db_root / "local"
        local_dir.mkdir(parents=True, exist_ok=True)
        expected_xdata: dict[str, list[str] | None] = {}
        for name in SET_NAMES:
            ver = f"6.8.4.pf1-{set_num}" if name == "kwin-fusion" else f"0.9.1-{set_num}"
            pkg_dir = local_dir / f"{name}-{ver}"
            pkg_dir.mkdir(parents=True, exist_ok=True)
            if name == "kwin-fusion":
                src = f"{KWIN_REPO}@{SHA_KWIN}"
                pkgtype = "pkg"
            elif name == "plasma-fusion-full":
                src = f"{PF_REPO}@{SHA_RECIPES}"
                pkgtype = "pkg"
            else:
                src = f"{PF_REPO}@{SHA_PF}"
                pkgtype = "split"
            blocks = [f"%NAME%\n{name}", f"%VERSION%\n{ver}"]
            if name == skip_xdata_for:
                expected_xdata[name] = None
            else:
                xdata_lines = [
                    f"pkgtype={pkgtype}",
                    f"source={src}",
                    f"recipes={SHA_RECIPES}",
                    f"set={set_num}",
                ]
                expected_xdata[name] = xdata_lines
                blocks.append("%XDATA%\n" + "\n".join(xdata_lines))
                blocks.append("%VALIDATION%\npgp")
            (pkg_dir / "desc").write_text("\n\n".join(blocks) + "\n", encoding="utf-8")

        if with_stock_kwin_dir:
            (local_dir / "kwin-6.8.4-1").mkdir(parents=True, exist_ok=True)

        libalpm = guest_root / "usr/share/libalpm"
        (libalpm / "hooks").mkdir(parents=True, exist_ok=True)
        (libalpm / "scripts").mkdir(parents=True, exist_ok=True)
        if with_rebuild_files:
            (libalpm / "hooks/plasma-fusion-rebuild.hook").write_text("[Trigger]\n")
            (libalpm / "scripts/plasma-fusion-rebuild").write_text("#!/bin/sh\n")

        pf_dir = guest_root / "usr/share/plasma-fusion"
        pf_dir.mkdir(parents=True, exist_ok=True)
        (pf_dir / "full-profile").write_text(
            f"kwin=6.8.4.pf1-{set_num}\ntag=v6.8.4-pf1\n", encoding="utf-8"
        )
        gate = pf_dir / "tools/device/gate/plasma-fusion-gate.sh"
        gate.parent.mkdir(parents=True, exist_ok=True)
        gate.write_text(
            'DBS=(rpm pacman dpkg nix)\n'
            'declare -A DB_PACKAGES=(\n'
            f'  [pacman]="{" ".join(["kwin", *PLASMA_WATCHED, "qt6-base", "qt6-declarative"])}"\n'
            ')\n',
            encoding="utf-8",
        )

        rec = guest_root / "var/lib/plasma-fusion/full-restore.txt"
        rec.parent.mkdir(parents=True, exist_ok=True)
        rec_text = "system=arch\nkwin=6.8.4-1\ncomplete=1\n"
        if restore_mode == "readable":
            rec.write_text(rec_text, encoding="utf-8")
        elif restore_mode == "sudo":
            rec.write_text("hidden\n", encoding="utf-8")
            rec.chmod(0o000)
        return expected_xdata

    def test_snapshot_emits_tar_with_parsed_xdata_and_nine_qi(self):
        guest_root = self.root / "guest-root"
        db_root = self.root / "db-root"
        expected_xdata = self._populate_guest_root(guest_root, db_root, restore_mode="sudo")
        self._ensure_traversable(guest_root)
        self._ensure_traversable(db_root)

        _build_standin_pacman(self.bin_dir)
        _build_standin_pacman_conf(self.bin_dir)
        sudo_dir = self.root / "sudo-snap-logs"
        sudo_dir.mkdir()
        sudo_dir.chmod(0o777)
        sudo_log = sudo_dir / "sudo-snap.jsonl"
        rec_path = str(guest_root / "var/lib/plasma-fusion/full-restore.txt")
        _build_standin_sudo(
            self.bin_dir,
            sudo_log,
            {rec_path: "system=arch\nkwin=6.8.4-1\ncomplete=1\n"},
        )

        res = self._run(
            "snapshot",
            "plasma-fusion-full-candidates",
            str(db_root),
            extra_env={"PF_GUEST_ROOT": str(guest_root)},
            text=False,
            as_unprivileged=True,
        )
        self.assertEqual(res.returncode, 0, res.stderr.decode("utf-8", errors="replace"))
        self.assertTrue(sudo_log.is_file())
        snap_sudo = [json.loads(ln) for ln in sudo_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(snap_sudo, [["-n", "cat", rec_path]])

        unpack_dir = self.root / "unpacked"
        unpack_dir.mkdir()
        with tarfile.open(fileobj=io.BytesIO(res.stdout), mode="r:") as tar:
            members = tar.getmembers()
            expected_files = {
                "provider.txt",
                "local-kwin.txt",
                "packages.txt",
                "pkg-names.txt",
                "xdata.json",
                "rebuild-files.txt",
                "full-profile.txt",
                "restore-record.txt",
                "policy.json",
                "qi-packages.txt",
                "qt-versions.txt",
                "plasma-group.txt",
                "si-group.txt",
                "gate.sh",
            }
            self.assertEqual({m.name for m in members}, expected_files)
            tar.extractall(unpack_dir, filter="data")

        self.assertEqual((unpack_dir / "provider.txt").read_text().strip(), "kwin-fusion")
        self.assertEqual((unpack_dir / "local-kwin.txt").read_text().strip(), "")
        self.assertEqual((unpack_dir / "rebuild-files.txt").read_text().strip(), "")
        self.assertEqual(
            (unpack_dir / "full-profile.txt").read_text(),
            "kwin=6.8.4.pf1-103\ntag=v6.8.4-pf1\n",
        )
        self.assertEqual(
            (unpack_dir / "restore-record.txt").read_text(),
            "system=arch\nkwin=6.8.4-1\ncomplete=1\n",
        )
        self.assertEqual(
            json.loads((unpack_dir / "xdata.json").read_text()),
            expected_xdata,
        )
        self.assertEqual(
            json.loads((unpack_dir / "policy.json").read_text()),
            {
                "repo_list": ["plasma-fusion-full-candidates", "core", "extra"],
                "server": ["https://example.invalid/candidates"],
                "section_siglevel": [],
                "global_siglevel": GLOBAL_SIGLEVEL,
            },
        )
        qi_text = (unpack_dir / "qi-packages.txt").read_text()
        for name in SET_NAMES:
            self.assertIn(f"Name            : {name}", qi_text)
        qt_lines = (unpack_dir / "qt-versions.txt").read_text().splitlines()
        self.assertEqual(qt_lines, [f"{m} 6.12.1-2" for m in QT_MODULES])
        self.assertIn("kwin", (unpack_dir / "plasma-group.txt").read_text().splitlines())
        self.assertIn("Repository      : extra-testing", (unpack_dir / "si-group.txt").read_text())
        self.assertIn("DB_PACKAGES=", (unpack_dir / "gate.sh").read_text())

        # Restore chmod so TemporaryDirectory cleanup works cleanly.
        (guest_root / "var/lib/plasma-fusion/full-restore.txt").chmod(0o644)

        # Missing %XDATA%, stock kwin dir, rebuild hook, missing restore-record, pacman-conf error.
        guest_root2 = self.root / "guest-root2"
        db_root2 = self.root / "db-root2"
        xdata2 = self._populate_guest_root(
            guest_root2,
            db_root2,
            skip_xdata_for="plasma-fusion-style",
            with_stock_kwin_dir=True,
            with_rebuild_files=True,
            restore_mode="absent",
        )
        _build_standin_pacman_conf(self.bin_dir, fail_section=True)
        res2 = self._run(
            "snapshot",
            "plasma-fusion-full-candidates",
            str(db_root2),
            extra_env={"PF_GUEST_ROOT": str(guest_root2)},
            text=False,
        )
        self.assertEqual(res2.returncode, 0, res2.stderr.decode("utf-8", errors="replace"))
        unpack2 = self.root / "unpacked2"
        unpack2.mkdir()
        with tarfile.open(fileobj=io.BytesIO(res2.stdout), mode="r:") as tar:
            tar.extractall(unpack2, filter="data")
        self.assertIsNone(json.loads((unpack2 / "xdata.json").read_text())["plasma-fusion-style"])
        self.assertEqual(json.loads((unpack2 / "xdata.json").read_text()), xdata2)
        self.assertIn("kwin-6.8.4-1", (unpack2 / "local-kwin.txt").read_text())
        self.assertEqual(
            sorted((unpack2 / "rebuild-files.txt").read_text().splitlines()),
            [
                "/usr/share/libalpm/hooks/plasma-fusion-rebuild.hook",
                "/usr/share/libalpm/scripts/plasma-fusion-rebuild",
            ],
        )
        self.assertEqual((unpack2 / "restore-record.txt").read_text(), "")
        pol2 = json.loads((unpack2 / "policy.json").read_text())
        self.assertIn("error", pol2)

        # Invalid section fails with exit 2.
        bad = self._run("snapshot", "options", str(db_root))
        self.assertEqual(bad.returncode, 2)

        # Missing DB_ROOT/local or unreadable find target fails snapshot rather than masking error.
        missing_db = self.root / "missing-db"
        res_missing_db = self._run(
            "snapshot",
            "plasma-fusion-full-candidates",
            str(missing_db),
            extra_env={"PF_GUEST_ROOT": str(guest_root2)},
        )
        self.assertEqual(res_missing_db.returncode, 1, res_missing_db.stderr)
        self.assertIn("local pacman database not found", res_missing_db.stderr)

        self._ensure_traversable(guest_root2)
        self._ensure_traversable(db_root2)
        locked_hooks = guest_root2 / "usr/share/libalpm/hooks"
        locked_hooks.chmod(0o000)
        self.addCleanup(locked_hooks.chmod, 0o755)
        res_locked_libalpm = self._run(
            "snapshot",
            "plasma-fusion-full-candidates",
            str(db_root2),
            extra_env={"PF_GUEST_ROOT": str(guest_root2)},
            as_unprivileged=True,
        )
        self.assertEqual(res_locked_libalpm.returncode, 1, res_locked_libalpm.stderr)
        self.assertIn("failed to scan libalpm directory", res_locked_libalpm.stderr)
        locked_hooks.chmod(0o755)

        (db_root2 / "local").chmod(0o000)
        self.addCleanup((db_root2 / "local").chmod, 0o755)
        res_locked_db = self._run(
            "snapshot",
            "plasma-fusion-full-candidates",
            str(db_root2),
            extra_env={"PF_GUEST_ROOT": str(guest_root2)},
            as_unprivileged=True,
        )
        self.assertEqual(res_locked_db.returncode, 1, res_locked_db.stderr)
        self.assertIn("failed to scan local pacman database", res_locked_db.stderr)

    def test_snapshot_and_log_integrate_with_verify_installed(self):
        guest_root = self.root / "int-guest"
        db_root = self.root / "int-db"
        self._populate_guest_root(guest_root, db_root, restore_mode="readable")
        _build_standin_pacman(self.bin_dir)
        _build_standin_pacman_conf(self.bin_dir)

        snap = self._run(
            "snapshot",
            "plasma-fusion-full-candidates",
            str(db_root),
            extra_env={"PF_GUEST_ROOT": str(guest_root)},
            text=False,
        )
        self.assertEqual(snap.returncode, 0, snap.stderr.decode("utf-8", errors="replace"))
        gdir = self.root / "int-unpacked"
        gdir.mkdir()
        with tarfile.open(fileobj=io.BytesIO(snap.stdout), mode="r:") as tar:
            tar.extractall(gdir, filter="data")

        log_path = self.root / "int-pacman.log"
        log_path.write_text("[2026-12-14T09:00:00+0000] [ALPM] transaction started\n")
        n_before = self._run("pacman-log-lines", str(log_path))
        self.assertEqual(n_before.returncode, 0)
        offset = n_before.stdout.strip()
        with log_path.open("a", encoding="utf-8") as fh:
            fh.write(
                "[2026-12-14T10:05:00+0000] [ALPM] transaction started\n"
                "[2026-12-14T10:05:01+0000] [ALPM] removed kwin (6.8.4-1)\n"
                "[2026-12-14T10:05:01+0000] [ALPM] installed kwin-fusion (6.8.4.pf1-103)\n"
            )
            for name in SEVEN:
                fh.write(
                    f"[2026-12-14T10:05:01+0000] [ALPM] upgraded {name} (0.9.1-1 -> 0.9.1-103)\n"
                )
            fh.write(
                "[2026-12-14T10:05:02+0000] [ALPM] installed plasma-fusion-full (0.9.1-103)\n"
                "[2026-12-14T10:05:02+0000] [ALPM] transaction completed\n"
            )
        log_slice = self._run("pacman-log-since", offset, str(log_path))
        self.assertEqual(log_slice.returncode, 0, log_slice.stderr)
        slice_file = self.root / "slice.log"
        slice_file.write_text(log_slice.stdout, encoding="utf-8")

        packages = []
        for name in SET_NAMES:
            ver = "6.8.4.pf1-103" if name == "kwin-fusion" else "0.9.1-103"
            arch = "any" if name in ("plasma-fusion", "plasma-fusion-full") else "x86_64"
            fname = f"{name}-{ver}-{arch}.pkg.tar.zst"
            packages.append({"name": name, "version": ver, "arch": arch, "file": fname,
                             "sha256": "a" * 64})
        group_map = {n: "6.8.4" for n in [*PLASMA_HELD_DEPENDS, *PLASMA_HELD_CONFLICTS, "kwin"]}
        for name, ep in PLASMA_EPOCHS.items():
            group_map[name] = f"{ep}:6.8.4"
        built_against = {m: "6.12.1" for m in QT_MODULES}
        for name in PLASMA_HELD_DEPENDS:
            built_against[name] = group_map[name]
        verified = {
            "mode": "candidate",
            "set": 103,
            "db": "plasma-fusion-full-candidates",
            "kind": "candidate",
            "target": "extra",
            "guest_target": "extra",
            "server": "https://example.invalid/candidates",
            "kwin_version": "6.8.4.pf1-103",
            "kwin_tag": "v6.8.4-pf1",
            "pf_version": "0.9.1-103",
            "status_targets": [f"{KWIN_REPO}@{SHA_KWIN}"],
            "manifest": {
                "schema": 1,
                "set": 103,
                "kind": "candidate",
                "target": "extra",
                "built_from": "commit",
                "signing": "repo",
                "sources": {
                    "kwin": {"repo": KWIN_REPO, "commit": SHA_KWIN, "tag": "v6.8.4-pf1"},
                    "plasma_fusion": {"repo": PF_REPO, "commit": SHA_PF, "tag": "v0.9.1"},
                    "recipes": {"repo": PF_REPO, "commit": SHA_RECIPES, "tag": None},
                },
                "pins": {
                    "qt": "6.12.1",
                    "qt_modules": list(QT_MODULES),
                    "plasma": "6.8.4",
                    "bounds": ["6.8.0", "6.8.80"],
                    "plasma_deps": list(PLASMA_DEPS),
                    "plasma_watched": list(PLASMA_WATCHED),
                    "plasma_group": group_map,
                    "plasma_held_depends": list(PLASMA_HELD_DEPENDS),
                    "plasma_held_conflicts": list(PLASMA_HELD_CONFLICTS),
                    "epoch": dict(PLASMA_EPOCHS),
                    "so": {
                        "kwin-fusion": [],
                        "plasma-fusion-copytext": [],
                        "plasma-fusion-decoration": [],
                        "plasma-fusion-navigation": [],
                        "plasma-fusion-quicklook": [],
                        "plasma-fusion-settings": [],
                        "plasma-fusion-style": [],
                        "plasma-fusion-launcherentry": [],
                    },
                },
                "built_against": built_against,
                "records": {
                    part: {"kwin": "6.8.4"}
                    for part in (
                        "decoration", "settings", "navigation", "quicklook", "copytext", "style",
                        "launcherentry"
                    )
                },
                "linked": {"libplasma": "6.8.4"},
                "image": "ghcr.io/archledger/arch-build@sha256:" + ("b" * 64),
                "packages": packages,
                "run_url": "https://github.com/archledger/plasma-fusion-full-arch/actions/runs/1",
                "built_at": "2026-12-14T10:00:00Z",
                "approval": [],
            },
        }
        vfile = self.root / "verified.json"
        vfile.write_text(json.dumps(verified), encoding="utf-8")

        before_pkgs = self.root / "before-pkgs.txt"
        before_pkgs.write_text(
            "\n".join(["kwin", *SEVEN, *PLASMA_HELD_DEPENDS, "bluedevil", "plasma-nm", "plasma-pa"])
            + "\n",
            encoding="utf-8",
        )

        vi = subprocess.run(
            [
                sys.executable,
                str(TOOL),
                "verify-installed",
                "--verified",
                str(vfile),
                "--guest-dir",
                str(gdir),
                "--pacman-log",
                str(slice_file),
                "--before-pkgs",
                str(before_pkgs),
            ],
            capture_output=True,
            text=True,
            timeout=20,
        )
        self.assertEqual(vi.returncode, 0, vi.stdout + vi.stderr)

    def test_pacman_log_lines_and_since(self):
        missing = self.root / "missing-pacman.log"
        r0 = self._run("pacman-log-lines", str(missing))
        self.assertEqual(r0.returncode, 0, r0.stderr)
        self.assertEqual(r0.stdout, "0\n")

        s0 = self._run("pacman-log-since", "0", str(missing))
        self.assertEqual(s0.returncode, 0, s0.stderr)
        self.assertEqual(s0.stdout, "")

        log_file = self.root / "pacman.log"
        log_file.write_text("line1\nline2\nline3\n", encoding="utf-8")
        r1 = self._run("pacman-log-lines", str(log_file))
        self.assertEqual(r1.returncode, 0, r1.stderr)
        self.assertEqual(r1.stdout, "3\n")

        with log_file.open("a", encoding="utf-8") as fh:
            fh.write("line4\nline5\n")
        s1 = self._run("pacman-log-since", "3", str(log_file))
        self.assertEqual(s1.returncode, 0, s1.stderr)
        self.assertEqual(s1.stdout, "line4\nline5\n")

        s_all = self._run("pacman-log-since", "0", str(log_file))
        self.assertEqual(s_all.returncode, 0, s_all.stderr)
        self.assertEqual(s_all.stdout, "line1\nline2\nline3\nline4\nline5\n")

        s_end = self._run("pacman-log-since", "5", str(log_file))
        self.assertEqual(s_end.returncode, 0, s_end.stderr)
        self.assertEqual(s_end.stdout, "")

        s_past = self._run("pacman-log-since", "99", str(log_file))
        self.assertEqual(s_past.returncode, 0, s_past.stderr)
        self.assertEqual(s_past.stdout, "")

        bad_n = self._run("pacman-log-since", "-1", str(log_file))
        self.assertEqual(bad_n.returncode, 2)
        bad_txt = self._run("pacman-log-since", "abc", str(log_file))
        self.assertEqual(bad_txt.returncode, 2)

        # Empty file yields 0 and empty slice.
        empty_log = self.root / "empty-pacman.log"
        empty_log.write_text("", encoding="utf-8")
        self.assertEqual(self._run("pacman-log-lines", str(empty_log)).stdout, "0\n")
        self.assertEqual(self._run("pacman-log-since", "0", str(empty_log)).stdout, "")

    def test_pty_update_confirms_proceed_and_replace_prompts(self):
        answers_log = self.root / "pty-answers.log"
        fake_script = self.root / "install-ok.sh"
        fake_script.write_text(
            f"""#!/bin/sh
set -eu
[ "$1" = "update" ] && [ "$2" = "--yes" ]
if ! (: </dev/tty) 2>/dev/null; then
  echo "no /dev/tty" >&2
  exit 9
fi
python_bin={sys.executable!r}
"$python_bin" - <<'PY'
import sys, time
chunks = [
    b"\\x1b[1;34m::\\x1b[0m \\x1b[1",
    b"mReplace kwin with plasma-fusion-full-candidates/kwin-fusion? [Y/n] \\x1b[0m",
]
for c in chunks:
    sys.stdout.buffer.write(c)
    sys.stdout.buffer.flush()
    time.sleep(0.02)
PY
IFS= read -r ans1 </dev/tty
printf 'replace:%s\\n' "$ans1" >> {str(answers_log)!r}
printf ':: Replace kdecoration with extra/kdecoration? [Y/n] '
IFS= read -r ans1b </dev/tty
printf 'replace2:%s\\n' "$ans1b" >> {str(answers_log)!r}
"$python_bin" - <<'PY'
import sys, time
for c in [b"\\x1b[1m:: Proceed with ", b"installation? [Y/n] \\x1b[0m"]:
    sys.stdout.buffer.write(c)
    sys.stdout.buffer.flush()
    time.sleep(0.02)
PY
IFS= read -r ans2 </dev/tty
printf 'proceed:%s\\n' "$ans2" >> {str(answers_log)!r}
"$python_bin" - <<'PY'
import sys, time
# Split FULL_ARCH_WARNING right at [y/N] to confirm warning prose never triggers abort.
for c in [
    b'[plasma-fusion] If pacman -Syu asks "Remove plasma-fusion-full? [y/N]',
    b'", answer no and wait for a matching set.\\n',
]:
    sys.stderr.buffer.write(c)
    sys.stderr.buffer.flush()
    time.sleep(0.02)
PY
""",
            encoding="utf-8",
        )
        res = self._run("pty-update", str(fake_script), text=False)
        self.assertEqual(res.returncode, 0, res.stderr.decode("utf-8", errors="replace"))
        self.assertEqual(answers_log.read_text(encoding="utf-8").splitlines(), [
            "replace:Y",
            "replace2:Y",
            "proceed:Y",
        ])
        self.assertIn(b"\x1b[1;34m::\x1b[0m", res.stdout)
        self.assertIn(b"Proceed with installation? [Y/n]", res.stdout)
        self.assertIn(b'Remove plasma-fusion-full? [y/N]', res.stdout)

    def test_pty_update_aborts_on_remove_prompt_and_handles_no_prompt_exit(self):
        abort_cases = [
            ("remove-full", "\x1b[1;31m:: Remove plasma-fusion-full? [y/N] \x1b[0m"),
            ("remove-other", ":: Remove foo? [y/N] "),
            ("unexpected-yn", ":: Import PGP key 1234ABCD? [Y/n] "),
        ]
        for label, prompt in abort_cases:
            with self.subTest(case=label):
                ans_log = self.root / f"ans-{label}.log"
                script = self.root / f"abort-{label}.sh"
                py_cmd = f"import sys; sys.stdout.write({prompt!r}); sys.stdout.flush()"
                script.write_text(
                    f"""#!/bin/sh
set -eu
{sys.executable!r} -c {py_cmd!r}
IFS= read -r ans </dev/tty || ans="EOF"
printf '%s\\n' "$ans" > {str(ans_log)!r}
exit 0
""",
                    encoding="utf-8",
                )
                res = self._run("pty-update", str(script))
                self.assertNotEqual(res.returncode, 0, res.stdout + res.stderr)
                self.assertEqual(ans_log.read_text(encoding="utf-8").strip(), "n")

        # No prompt: completes promptly without hanging and propagates exit code.
        nothing_script = self.root / "nothing.sh"
        nothing_script.write_text(
            "#!/bin/sh\n"
            "echo ' there is nothing to do'\n"
            "echo '[plasma-fusion] If pacman -Syu asks \"Remove plasma-fusion-full? [y/N]\", "
            "answer no and wait for a matching set.' >&2\n"
            "exit 0\n",
            encoding="utf-8",
        )
        r_ok = self._run("pty-update", str(nothing_script), timeout=5)
        self.assertEqual(r_ok.returncode, 0, r_ok.stderr)
        self.assertIn("there is nothing to do", r_ok.stdout)

        fail_script = self.root / "fail.sh"
        fail_script.write_text("#!/bin/sh\necho 'mirror failed'\nexit 3\n", encoding="utf-8")
        r_fail = self._run("pty-update", str(fail_script), timeout=5)
        self.assertEqual(r_fail.returncode, 3, r_fail.stderr)

        hang_script = self.root / "hang.sh"
        hang_script.write_text("#!/bin/sh\nsleep 10\n", encoding="utf-8")
        r_timeout = self._run(
            "pty-update",
            str(hang_script),
            extra_env={"PF_PTY_TIMEOUT": "0.4"},
            timeout=5,
        )
        self.assertNotEqual(r_timeout.returncode, 0)

        for bad_to in ("nan", "inf", "-inf", "0", "-1", "bogus"):
            with self.subTest(timeout_val=bad_to):
                r_bad_to = self._run(
                    "pty-update",
                    str(nothing_script),
                    extra_env={"PF_PTY_TIMEOUT": bad_to},
                    timeout=5,
                )
                self.assertEqual(r_bad_to.returncode, 2, r_bad_to.stderr)

        # Child closes stdio immediately, ignores HUP, and sleeps past PF_PTY_TIMEOUT.
        detach_stdio = self.root / "detach-stdio.sh"
        detach_stdio.write_text(
            "#!/bin/sh\ntrap '' HUP\nexec >/dev/null 2>&1 </dev/null\nsleep 10\n",
            encoding="utf-8",
        )
        r_detach = self._run(
            "pty-update",
            str(detach_stdio),
            extra_env={"PF_PTY_TIMEOUT": "0.3"},
            timeout=5,
        )
        self.assertEqual(r_detach.returncode, 1, r_detach.stderr)
        self.assertIn("timed out", r_detach.stderr)

    def _build_python_wrapper(self, name: str, prelude: str) -> Path:
        py_bin = self.root / name
        py_bin.mkdir(parents=True, exist_ok=True)
        wrapper = py_bin / "python3"
        wrapper.write_text(
            f"""#!{sys.executable}
import os
import sys

args = sys.argv[1:]
if args[:2] != ["-I", "-"]:
    os.execv(sys.executable, [sys.executable, *args])

code = sys.stdin.read()
sys.argv = args[1:]
ns = {{"__name__": "__main__"}}
exec({prelude!r}, ns)
exec(compile(code, "<wrapped>", "exec"), ns)
""",
            encoding="utf-8",
        )
        wrapper.chmod(0o755)
        return py_bin

    def test_pty_update_stop_child_handles_killpg_eperm_and_esrch(self):
        killpg_log = self.root / "killpg-calls.jsonl"
        prelude = f"""
import errno, json, os, signal
_real_killpg = os.killpg
_mode = os.environ.get("FAKE_KILLPG_MODE", "eperm")
_log = {str(killpg_log)!r}

def _fake_killpg(pgid, sig):
    with open(_log, "a", encoding="utf-8") as fh:
        fh.write(json.dumps([pgid, int(sig)]) + "\\n")
    if _mode == "eperm":
        raise PermissionError(errno.EPERM, "Operation not permitted")
    if _mode == "esrch":
        _real_killpg(pgid, signal.SIGKILL)
        raise ProcessLookupError(errno.ESRCH, "No such process")
    return _real_killpg(pgid, sig)

os.killpg = _fake_killpg
"""
        py_bin = self._build_python_wrapper("py-killpg", prelude)

        # Case 1: timeout with os.killpg EPERM -> falls back to proc.send_signal(SIGTERM).
        hang_script = self.root / "hang-eperm.sh"
        hang_script.write_text("#!/bin/sh\nsleep 10\n", encoding="utf-8")
        res_term = self._run(
            "pty-update",
            str(hang_script),
            extra_env={
                "PF_PTY_TIMEOUT": "0.2",
                "FAKE_KILLPG_MODE": "eperm",
                "PATH": f"{py_bin}:{self.bin_dir}:/usr/bin:/bin",
            },
            timeout=5,
        )
        self.assertEqual(res_term.returncode, 1, res_term.stderr)
        self.assertNotIn("PermissionError", res_term.stderr)
        self.assertNotIn("Traceback", res_term.stderr)
        self.assertIn("timed out", res_term.stderr)
        calls_term = [json.loads(ln) for ln in killpg_log.read_text(encoding="utf-8").splitlines()]
        self.assertTrue(calls_term)
        self.assertEqual(calls_term[0][1], 15)

        # Case 2: abort prompt with SIGTERM ignored -> falls back through SIGTERM then SIGKILL.
        killpg_log.unlink()
        stubborn = self.root / "stubborn-eperm.sh"
        stubborn.write_text(
            "#!/bin/sh\n"
            "trap '' TERM HUP\n"
            "printf ':: Remove foo? [y/N] '\n"
            "IFS= read -r ans </dev/tty || true\n"
            "sleep 10\n",
            encoding="utf-8",
        )
        res_kill = self._run(
            "pty-update",
            str(stubborn),
            extra_env={
                "PF_PTY_TIMEOUT": "0.25",
                "FAKE_KILLPG_MODE": "eperm",
                "PATH": f"{py_bin}:{self.bin_dir}:/usr/bin:/bin",
            },
            timeout=5,
        )
        self.assertEqual(res_kill.returncode, 1, res_kill.stderr)
        self.assertNotIn("PermissionError", res_kill.stderr)
        self.assertNotIn("Traceback", res_kill.stderr)
        calls_kill = [json.loads(ln) for ln in killpg_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual([c[1] for c in calls_kill], [15, 9])

        # Case 3: ProcessLookupError on os.killpg still returns cleanly without traceback.
        killpg_log.unlink()
        res_esrch = self._run(
            "pty-update",
            str(hang_script),
            extra_env={
                "PF_PTY_TIMEOUT": "0.2",
                "FAKE_KILLPG_MODE": "esrch",
                "PATH": f"{py_bin}:{self.bin_dir}:/usr/bin:/bin",
            },
            timeout=5,
        )
        self.assertEqual(res_esrch.returncode, 1, res_esrch.stderr)
        self.assertNotIn("ProcessLookupError", res_esrch.stderr)
        self.assertNotIn("Traceback", res_esrch.stderr)

    def test_snapshot_handles_pacman_conf_timeout(self):
        guest_root = self.root / "to-guest"
        db_root = self.root / "to-db"
        self._populate_guest_root(guest_root, db_root, restore_mode="readable")
        pconf_bin = self.root / "pconf-to-bin"
        pconf_bin.mkdir()
        _build_standin_pacman(pconf_bin)
        pconf = pconf_bin / "pacman-conf"
        pconf.write_text(
            f"""#!{sys.executable}
import sys, time

args = sys.argv[1:]
if args == ["--repo-list"]:
    print("plasma-fusion-full-candidates")
    print("core")
    print("extra")
    sys.exit(0)
if len(args) == 2 and args[1] == "Server":
    time.sleep(2.0)
    sys.exit(0)
if len(args) == 2 and args[1] == "SigLevel":
    sys.exit(0)
if args == ["SigLevel"]:
    for line in {GLOBAL_SIGLEVEL!r}:
        print(line)
    sys.exit(0)
sys.exit(99)
""",
            encoding="utf-8",
        )
        pconf.chmod(0o755)
        prelude = """
import subprocess
_real_run = subprocess.run

def _short_pconf_run(*args, **kwargs):
    if args and args[0] and args[0][0] == "pacman-conf":
        kwargs["timeout"] = 0.1
    return _real_run(*args, **kwargs)

subprocess.run = _short_pconf_run
"""
        py_bin = self._build_python_wrapper("py-pconf-to", prelude)
        res = self._run(
            "snapshot",
            "plasma-fusion-full-candidates",
            str(db_root),
            extra_env={
                "PF_GUEST_ROOT": str(guest_root),
                "PATH": f"{py_bin}:{pconf_bin}:/usr/bin:/bin",
            },
            text=False,
            timeout=10,
        )
        self.assertEqual(res.returncode, 0, res.stderr.decode("utf-8", errors="replace"))
        unpack = self.root / "unpacked-to"
        unpack.mkdir()
        with tarfile.open(fileobj=io.BytesIO(res.stdout), mode="r:") as tar:
            tar.extractall(unpack, filter="data")
        pol = json.loads((unpack / "policy.json").read_text(encoding="utf-8"))
        self.assertEqual(pol["server"], [])
        self.assertIn("error", pol)
        self.assertIn("timed out", pol["error"].lower())

    def test_pacman_log_unreadable_falls_back_to_sudo(self):
        content = "line1\nline2\nline3\n"
        locked_log = self.root / "locked-pacman.log"
        locked_log.write_text(content, encoding="utf-8")
        locked_log.chmod(0o000)
        self.addCleanup(locked_log.chmod, 0o644)

        locked_dir = self.root / "locked-dir"
        locked_dir.mkdir()
        nested_log = locked_dir / "pacman.log"
        nested_log.write_text(content, encoding="utf-8")
        nested_log.chmod(0o000)
        locked_dir.chmod(0o000)
        self.addCleanup(nested_log.chmod, 0o644)
        self.addCleanup(locked_dir.chmod, 0o755)

        sudo_bin = self.root / "sudo-log-bin"
        sudo_bin.mkdir()
        sudo_bin.chmod(0o755)
        sudo_dir = self.root / "sudo-awk-logs"
        sudo_dir.mkdir()
        sudo_dir.chmod(0o777)
        sudo_calls = sudo_dir / "sudo-awk.jsonl"
        _build_standin_sudo(
            sudo_bin,
            sudo_calls,
            {str(locked_log): content, str(nested_log): content},
        )
        env = {"PATH": f"{sudo_bin}:/usr/bin:/bin"}

        for target in (locked_log, nested_log):
            with self.subTest(target=target.name):
                r_lines = self._run(
                    "pacman-log-lines", str(target), extra_env=env, as_unprivileged=True
                )
                self.assertEqual(r_lines.returncode, 0, r_lines.stderr)
                self.assertEqual(r_lines.stdout, "3\n")

                r_since = self._run(
                    "pacman-log-since", "1", str(target), extra_env=env, as_unprivileged=True
                )
                self.assertEqual(r_since.returncode, 0, r_since.stderr)
                self.assertEqual(r_since.stdout, "line2\nline3\n")

        self.assertTrue(sudo_calls.is_file())
        logged = [json.loads(ln) for ln in sudo_calls.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(len(logged), 4)
        self.assertTrue(all(call[0] == "-n" and call[1] == "awk" for call in logged))

        missing_nested = locked_dir / "missing.log"
        r_miss = self._run(
            "pacman-log-lines", str(missing_nested), extra_env=env, as_unprivileged=True
        )
        self.assertNotEqual(r_miss.returncode, 0)
        r_miss_since = self._run(
            "pacman-log-since", "0", str(missing_nested), extra_env=env, as_unprivileged=True
        )
        self.assertNotEqual(r_miss_since.returncode, 0)

    def _build_standin_plasma_tools(
        self,
        bin_dir: Path,
        state_dir: Path,
        exit_after: dict[str, int],
        always_running: list[str] | None = None,
        systemctl_fail_on: str = "",
        systemctl_fail_units: list[str] | None = None,
        pgrep_fail_on: dict[str, int] | None = None,
        ps_rows: list[tuple[str, str]] | None = None,
    ) -> tuple[Path, Path, Path]:
        bin_dir.mkdir(parents=True, exist_ok=True)
        bin_dir.chmod(0o755)
        state_dir.mkdir(parents=True, exist_ok=True)
        state_dir.chmod(0o777)
        events_log = state_dir / "events.jsonl"
        sudo_log = state_dir / "sudo.jsonl"
        sleep_log = state_dir / "sleep.log"
        pgrep_state = state_dir / "pgrep-state.json"
        pgrep_state.write_text(
            json.dumps({
                "polls": {},
                "exit_after": exit_after,
                "always_running": always_running or [],
                "fail_on": pgrep_fail_on or {},
            }),
            encoding="utf-8",
        )
        pgrep_state.chmod(0o666)

        _build_standin_sudo(bin_dir, sudo_log, {}, allow_exec=("systemctl", "loginctl"))

        systemctl_py = bin_dir / "systemctl"
        systemctl_py.write_text(
            f"""#!{sys.executable}
import json
import sys
from pathlib import Path

args = sys.argv[1:]
with Path({str(events_log)!r}).open("a", encoding="utf-8") as fh:
    fh.write(json.dumps(["systemctl", *args]) + "\\n")
fail_on = {systemctl_fail_on!r}
if fail_on and args and args[0] == fail_on:
    sys.stderr.write(f"simulated systemctl {{fail_on}} failure\\n")
    sys.exit(1)
fail_units = {list(systemctl_fail_units or [])!r}
if (
    len(args) == 4
    and args[0].startswith("--machine=")
    and args[1] == "--user"
    and args[2] == "stop"
    and args[3] in fail_units
):
    sys.stderr.write(f"Unit {{args[3]}} not loaded.\\n")
    sys.exit(5)
sys.exit(0)
""",
            encoding="utf-8",
        )
        systemctl_py.chmod(0o755)

        loginctl_py = bin_dir / "loginctl"
        loginctl_py.write_text(
            f"""#!{sys.executable}
import json
import sys
from pathlib import Path

args = sys.argv[1:]
with Path({str(events_log)!r}).open("a", encoding="utf-8") as fh:
    fh.write(json.dumps(["loginctl", *args]) + "\\n")

sessions = {{
    "41": ("tty1", "closing", "pf"),
    "42": ("tty1", "active", "pf"),
    "99": ("pts/0", "active", "pf"),
}}
if args == ["list-sessions", "--no-legend"]:
    print("41 1000 pf seat0 tty1")
    print("42 1000 pf seat0 tty1")
    print("99 1000 pf seat0 pts/0")
    sys.exit(0)
if len(args) == 4 and args[0] == "show-session" and args[2] == "-p" and args[3] == "--value":
    sid = args[1]
    sys.exit(1) if sid not in sessions else None
    sys.exit(2)
if len(args) == 5 and args[0] == "show-session" and args[2] == "-p" and args[4] == "--value":
    sid, prop = args[1], args[3]
    if sid not in sessions:
        sys.exit(1)
    if prop == "TTY":
        print(sessions[sid][0])
        sys.exit(0)
    if prop == "State":
        print(sessions[sid][1])
        sys.exit(0)
    if prop == "Name":
        print(sessions[sid][2])
        sys.exit(0)
if len(args) == 2 and args[0] == "terminate-session":
    sys.exit(0)
sys.stderr.write(f"unexpected loginctl args: {{args}}\\n")
sys.exit(99)
""",
            encoding="utf-8",
        )
        loginctl_py.chmod(0o755)

        ps_py = bin_dir / "ps"
        ps_py.write_text(
            f"""#!{sys.executable}
import sys

args = sys.argv[1:]
rows = {list(ps_rows or [])!r}
if args == ["-eo", "user:64=,comm="]:
    for user, comm in rows:
        print(f"{{user}} {{comm}}")
    sys.exit(0)
if args == ["-eo", "user=,comm="]:
    for user, comm in rows:
        short = user if len(user) <= 8 else user[:7] + "+"
        print(f"{{short}} {{comm}}")
    sys.exit(0)
sys.stderr.write(f"unexpected ps args: {{args}}\\n")
sys.exit(2)
""",
            encoding="utf-8",
        )
        ps_py.chmod(0o755)

        pgrep_py = bin_dir / "pgrep"
        pgrep_py.write_text(
            f"""#!{sys.executable}
import json
import sys
from pathlib import Path

args = sys.argv[1:]
if len(args) != 2 or args[0] != "-x":
    sys.stderr.write(f"unexpected pgrep args: {{args}}\\n")
    sys.exit(2)
proc = args[1]
state_path = Path({str(pgrep_state)!r})
data = json.loads(state_path.read_text(encoding="utf-8"))
count = int(data["polls"].get(proc, 0)) + 1
data["polls"][proc] = count
state_path.write_text(json.dumps(data), encoding="utf-8")
if proc in data.get("fail_on", {{}}):
    sys.exit(int(data["fail_on"][proc]))
if proc in data["always_running"] or count <= int(data["exit_after"].get(proc, 0)):
    sys.exit(0)
sys.exit(1)
""",
            encoding="utf-8",
        )
        pgrep_py.chmod(0o755)

        sleep_sh = bin_dir / "sleep"
        sleep_sh.write_text(
            f'#!/bin/sh\nprintf "%s\\n" "$1" >> {str(sleep_log)!r}\nexit 0\n',
            encoding="utf-8",
        )
        sleep_sh.chmod(0o755)
        self._ensure_traversable(bin_dir)
        return events_log, sudo_log, sleep_log

    def test_stop_and_start_plasma_lifecycle_and_uid_handling(self):
        expected_user_units = [
            "graphical-session.target",
            "plasma-workspace.target",
            "plasma-workspace-wayland.target",
            "plasma-workspace-x11.target",
            "plasma-core.target",
            "plasma-kwin_wayland.service",
            "plasma-kwin_x11.service",
            "plasma-plasmashell.service",
        ]

        # 1) Non-root (including nobody inside UID-0 container): uses sudo -n for privileged ops,
        # stops Plasma 6 systemd --user units individually for tty1 and ps owners (including >8-char
        # usernames without truncation), and continues past unloaded units like plasma-kwin_x11.
        bin_unpriv = self.root / "plasma-bin-unpriv"
        state_unpriv = self.root / "plasma-state-unpriv"
        events_log, sudo_log, sleep_log = self._build_standin_plasma_tools(
            bin_unpriv,
            state_unpriv,
            exit_after={"kwin_wayland": 1, "kwin_x11": 0, "plasmashell": 2},
            systemctl_fail_units=["plasma-kwin_x11.service"],
            ps_rows=[
                ("pf", "kwin_wayland"),
                ("archlinuxuser", "plasmashell"),
                ("otheruser", "bash"),
            ],
        )
        env_unpriv = {"PATH": f"{bin_unpriv}:/usr/bin:/bin"}
        res_stop = self._run("stop-plasma", extra_env=env_unpriv, as_unprivileged=True)
        self.assertEqual(res_stop.returncode, 0, res_stop.stderr + res_stop.stdout)

        events = [json.loads(ln) for ln in events_log.read_text(encoding="utf-8").splitlines()]
        self.assertIn(["systemctl", "stop", "getty@tty1.service"], events)
        self.assertIn(["loginctl", "terminate-session", "42"], events)
        self.assertLess(
            events.index(["systemctl", "stop", "getty@tty1.service"]),
            events.index(["loginctl", "terminate-session", "42"]),
        )
        self.assertNotIn(["loginctl", "terminate-session", "41"], events)
        self.assertNotIn(["loginctl", "terminate-session", "99"], events)
        for user in ("pf", "archlinuxuser"):
            for unit in expected_user_units:
                self.assertIn(
                    ["systemctl", f"--machine={user}@.host", "--user", "stop", unit],
                    events,
                )
        self.assertFalse(
            any(ev[:2] == ["systemctl", "--machine=otheruser@.host"] for ev in events),
            events,
        )
        self.assertTrue(sleep_log.is_file())

        expected_sudo = [
            ["-n", "systemctl", "stop", "getty@tty1.service"],
            ["-n", "loginctl", "terminate-session", "42"],
            *[
                ["-n", "systemctl", f"--machine={user}@.host", "--user", "stop", unit]
                for user in ("pf", "archlinuxuser")
                for unit in expected_user_units
            ],
        ]
        sudo_calls = [json.loads(ln) for ln in sudo_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(sudo_calls, expected_sudo)

        # start-plasma starts getty@tty1.service via sudo -n when non-root.
        res_start = self._run("start-plasma", extra_env=env_unpriv, as_unprivileged=True)
        self.assertEqual(res_start.returncode, 0, res_start.stderr + res_start.stdout)
        sudo_calls_after = [
            json.loads(ln) for ln in sudo_log.read_text(encoding="utf-8").splitlines()
        ]
        self.assertEqual(
            sudo_calls_after[-1],
            ["-n", "systemctl", "start", "getty@tty1.service"],
        )

        # 2) Direct invocation (UID 0 in container omits sudo; non-root host uses sudo -n).
        bin_cur = self.root / "plasma-bin-cur"
        state_cur = self.root / "plasma-state-cur"
        ev_cur, sudo_cur, _ = self._build_standin_plasma_tools(
            bin_cur,
            state_cur,
            exit_after={"kwin_wayland": 0, "kwin_x11": 0, "plasmashell": 0},
            ps_rows=[("pf", "kwin_wayland")],
        )
        env_cur = {"PATH": f"{bin_cur}:/usr/bin:/bin"}
        self.assertEqual(
            self._run("stop-plasma", extra_env=env_cur).returncode, 0
        )
        self.assertEqual(
            self._run("start-plasma", extra_env=env_cur).returncode, 0
        )
        cur_events = [json.loads(ln) for ln in ev_cur.read_text(encoding="utf-8").splitlines()]
        self.assertIn(["systemctl", "stop", "getty@tty1.service"], cur_events)
        self.assertIn(["loginctl", "terminate-session", "42"], cur_events)
        self.assertIn(
            ["systemctl", "--machine=pf@.host", "--user", "stop", "plasma-plasmashell.service"],
            cur_events,
        )
        self.assertIn(["systemctl", "start", "getty@tty1.service"], cur_events)
        if os.geteuid() == 0:
            self.assertFalse(sudo_cur.exists(), "UID 0 should not invoke sudo")
        else:
            self.assertTrue(sudo_cur.is_file())

    def test_stop_plasma_timeout_and_arg_validation(self):
        for proc_name in ("kwin_wayland", "kwin_x11", "plasmashell"):
            with self.subTest(stuck_proc=proc_name):
                bin_to = self.root / f"plasma-bin-to-{proc_name}"
                state_to = self.root / f"plasma-state-to-{proc_name}"
                _, _, sleep_log = self._build_standin_plasma_tools(
                    bin_to,
                    state_to,
                    exit_after={},
                    always_running=[proc_name],
                )
                res_to = self._run(
                    "stop-plasma",
                    extra_env={"PATH": f"{bin_to}:/usr/bin:/bin"},
                    as_unprivileged=True,
                )
                self.assertEqual(res_to.returncode, 1, res_to.stderr + res_to.stdout)
                self.assertIn("30", res_to.stderr)
                ticks = sleep_log.read_text(encoding="utf-8").splitlines()
                self.assertEqual(len(ticks), 60, ticks)
                self.assertTrue(all(t == "0.5" for t in ticks), ticks)

        # Runtime errors from pgrep (exit >= 2) propagate instead of reading as "not running".
        for proc_name in ("kwin_wayland", "kwin_x11", "plasmashell"):
            with self.subTest(pgrep_error_proc=proc_name):
                bin_err = self.root / f"plasma-bin-pgrep-err-{proc_name}"
                state_err = self.root / f"plasma-state-pgrep-err-{proc_name}"
                _, _, sleep_log_err = self._build_standin_plasma_tools(
                    bin_err,
                    state_err,
                    exit_after={},
                    pgrep_fail_on={proc_name: 2},
                )
                res_pe = self._run(
                    "stop-plasma",
                    extra_env={"PATH": f"{bin_err}:/usr/bin:/bin"},
                    as_unprivileged=True,
                )
                self.assertEqual(res_pe.returncode, 1, res_pe.stderr + res_pe.stdout)
                self.assertIn(f"pgrep -x {proc_name} failed (exit 2)", res_pe.stderr)
                self.assertFalse(sleep_log_err.exists())

        # Argument validation: extra args rejected with exit 2.
        for subcmd in ("stop-plasma", "start-plasma"):
            with self.subTest(extra_arg=subcmd):
                res_bad = self._run(subcmd, "extra")
                self.assertEqual(res_bad.returncode, 2, res_bad.stderr)

        # Failure from systemctl stop/start propagates non-zero.
        bin_fail = self.root / "plasma-bin-fail"
        state_fail = self.root / "plasma-state-fail"
        self._build_standin_plasma_tools(
            bin_fail,
            state_fail,
            exit_after={},
            systemctl_fail_on="start",
        )
        res_sf = self._run(
            "start-plasma",
            extra_env={"PATH": f"{bin_fail}:/usr/bin:/bin"},
            as_unprivileged=True,
        )
        self.assertEqual(res_sf.returncode, 1, res_sf.stderr + res_sf.stdout)
        self.assertIn("simulated systemctl start failure", res_sf.stderr)


if __name__ == "__main__":
    unittest.main()
