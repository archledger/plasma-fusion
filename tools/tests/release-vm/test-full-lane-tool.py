#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offline unit tests for full-lane-tool.py with disposable GnuPG keys and stand-in gh."""

import hashlib
import http.server
import io
import json
import os
import shlex
import shutil
import socketserver
import subprocess
import sys
import tarfile
import tempfile
import threading
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
TOOL = HERE / "full-lane-tool.py"
RELEASE_FPR = "F35053398E3C80FE20891B82C10B8492BD7F30C6"
KWIN_REPO = "archledger/kwin"
PF_REPO = "archledger/plasma-fusion"
RECIPE_REPO = "archledger/plasma-fusion"
ARCH_REPO = "archledger/plasma-fusion-full-arch"

SHA_KWIN = "1" * 40
SHA_PF = "2" * 40
SHA_RECIPES = "3" * 40
SHA_HEAD = "4" * 40
IMAGE_REF = "ghcr.io/archledger/arch-build@sha256:" + ("a" * 64)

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
QT_MODULES = [
    "qt6-5compat",
    "qt6-base",
    "qt6-declarative",
    "qt6-multimedia",
    "qt6-svg",
    "qt6-tools",
]
PLASMA_DEPS = [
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
]
PLASMA_WATCHED = [
    "kdecoration",
    "kscreenlocker",
    "libplasma",
    "plasma-desktop",
    "plasma-workspace",
    "powerdevil",
]
PLASMA_HELD_DEPENDS = [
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
]
PLASMA_HELD_CONFLICTS = ["bluedevil", "plasma-nm", "plasma-pa", "print-manager", "spectacle"]
PLASMA_EPOCHS = {"bluedevil": "1", "print-manager": "2"}
GLOBAL_SIGLEVEL = [
    "PackageRequired",
    "PackageTrustedOnly",
    "DatabaseOptional",
    "DatabaseTrustedOnly",
]

STANDIN_GH = r"""#!/usr/bin/env python3
import json
import os
import re
import sys
import time
from pathlib import Path

state_dir = Path(os.environ["GH_TEST_DIR"])
log_path = state_dir / "gh-calls.jsonl"
args = sys.argv[1:]
with log_path.open("a", encoding="utf-8") as fh:
    fh.write(json.dumps(args) + "\n")

if os.environ.get("GH_FAIL_ALL") == "1":
    sys.stderr.write("gh: simulated failure\n")
    sys.exit(1)

if len(args) >= 2 and args[0] == "api":
    endpoint = None
    for a in args[1:]:
        if a.startswith("repos/"):
            endpoint = a
            break
    sleep_sha = os.environ.get("GH_SLEEP_SHA", "")
    if endpoint and sleep_sha and sleep_sha in endpoint:
        time.sleep(float(os.environ.get("GH_SLEEP_SEC", "1.0")))
    if endpoint and "/contents/VERSION" in endpoint:
        if os.environ.get("GH_FAIL_VERSION") == "1":
            sys.stderr.write("gh: HTTP 404\n")
            sys.exit(1)
        sys.stdout.write(os.environ.get("GH_VERSION_TEXT", "0.9.1\n"))
        sys.exit(0)
    if endpoint and "/contents/CMakeLists.txt" in endpoint:
        if os.environ.get("GH_FAIL_CMAKE") == "1":
            sys.stderr.write("gh: HTTP 404\n")
            sys.exit(1)
        sys.stdout.write(os.environ.get(
            "GH_CMAKE_TEXT",
            'set(PROJECT_VERSION "6.8.4") # Handled by release scripts\n',
        ))
        sys.exit(0)
    if endpoint and "/statuses" in endpoint:
        method = ""
        if "--method" in args:
            m_idx = args.index("--method")
            method = args[m_idx + 1] if m_idx + 1 < len(args) else ""
        if method != "POST" or not re.fullmatch(
            r"repos/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/statuses/[0-9a-f]{40}",
            endpoint,
        ):
            sys.stderr.write(f"gh: invalid status endpoint {method} {endpoint}\n")
            sys.exit(1)
        fail_sha = os.environ.get("GH_FAIL_STATUS_SHA", "")
        if fail_sha and fail_sha in endpoint:
            sys.stderr.write(f"gh: HTTP 422 failed for {endpoint}\n")
            sys.exit(1)
        sys.stdout.write('{"state": "ok"}\n')
        sys.exit(0)

sys.stderr.write(f"unexpected gh args: {args}\n")
sys.exit(1)
"""


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def make_pins() -> tuple[dict, dict]:
    group = {name: "6.8.4" for name in [*PLASMA_HELD_DEPENDS, *PLASMA_HELD_CONFLICTS, "kwin"]}
    for name, ep in PLASMA_EPOCHS.items():
        group[name] = f"{ep}:6.8.4"
    so = {
        "kwin-fusion": ["libinput.so"],
        "plasma-fusion-copytext": ["libtesseract.so"],
        "plasma-fusion-decoration": [],
        "plasma-fusion-navigation": [],
        "plasma-fusion-quicklook": [],
        "plasma-fusion-settings": [],
        "plasma-fusion-style": [],
        "plasma-fusion-launcherentry": [],
    }
    pins = {
        "qt": "6.12.1",
        "qt_modules": list(QT_MODULES),
        "plasma": "6.8.4",
        "bounds": ["6.8.0", "6.8.80"],
        "plasma_deps": list(PLASMA_DEPS),
        "plasma_watched": list(PLASMA_WATCHED),
        "plasma_group": group,
        "plasma_held_depends": list(PLASMA_HELD_DEPENDS),
        "plasma_held_conflicts": list(PLASMA_HELD_CONFLICTS),
        "epoch": dict(PLASMA_EPOCHS),
        "so": so,
    }
    built_against = {m: "6.12.1" for m in QT_MODULES}
    for name in PLASMA_HELD_DEPENDS:
        built_against[name] = group[name]
    return pins, built_against


def pkg_depends_map(kwin_ver: str, pf_ver: str, qt: str = "6.12.1") -> dict[str, list[str]]:
    kwin_deps = [f"{m}={qt}" for m in ("qt6-5compat", "qt6-base", "qt6-declarative",
                                        "qt6-svg", "qt6-tools")]
    for dep in PLASMA_DEPS:
        kwin_deps.extend([f"{dep}>=6.8.0", f"{dep}<6.8.80"])
    deps: dict[str, list[str]] = {
        "kwin-fusion": kwin_deps,
        "plasma-fusion": ["plasma-workspace", "qt6-declarative"],
        "plasma-fusion-decoration": [f"plasma-fusion={pf_ver}", "kdecoration", f"qt6-base={qt}"],
        "plasma-fusion-settings": [f"plasma-fusion={pf_ver}", f"qt6-declarative={qt}",
                                   f"qt6-base={qt}"],
        "plasma-fusion-navigation": [f"plasma-fusion={pf_ver}", f"qt6-declarative={qt}",
                                     f"qt6-base={qt}"],
        "plasma-fusion-quicklook": [f"plasma-fusion={pf_ver}", f"qt6-declarative={qt}",
                                    f"qt6-multimedia={qt}", f"qt6-base={qt}"],
        "plasma-fusion-copytext": [f"plasma-fusion={pf_ver}", f"qt6-declarative={qt}",
                                   f"qt6-base={qt}"],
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
    deps["plasma-fusion-full"] = full_deps
    return deps


def make_manifest(
    set_num: int = 103,
    kind: str = "candidate",
    target: str = "extra",
    built_from: str = "commit",
    signing: str = "repo",
    kwin_tag: str = "v6.8.4-pf1",
    pf_tag: str | None = "v0.9.1",
    recipes_commit: str = SHA_RECIPES,
    pf_commit: str = SHA_PF,
    kwin_commit: str = SHA_KWIN,
    run_id: int = 123456,
    approval: list[dict] | None = None,
) -> dict:
    pins, built_against = make_pins()
    kwin_pkgver = f"{kwin_tag[1:].replace('-pf', '.pf')}-{set_num}"
    pf_pkgver = f"0.9.1-{set_num}"
    packages = []
    for name in SET_NAMES:
        ver = kwin_pkgver if name == "kwin-fusion" else pf_pkgver
        arch = "any" if name in ("plasma-fusion", "plasma-fusion-full") else "x86_64"
        fname = f"{name}-{ver}-{arch}.pkg.tar.zst"
        digest = sha256_hex(f"{fname}:{set_num}:{target}".encode())
        packages.append(
            {"name": name, "version": ver, "arch": arch, "file": fname, "sha256": digest}
        )
    return {
        "schema": 1,
        "set": set_num,
        "kind": kind,
        "target": target,
        "built_from": built_from,
        "signing": signing,
        "sources": {
            "kwin": {"repo": KWIN_REPO, "commit": kwin_commit, "tag": kwin_tag},
            "plasma_fusion": {"repo": PF_REPO, "commit": pf_commit, "tag": pf_tag},
            "recipes": {"repo": RECIPE_REPO, "commit": recipes_commit, "tag": None},
        },
        "pins": pins,
        "built_against": built_against,
        "records": {
            "decoration": {"kdecoration": "6.8.4"},
            "settings": {"kf6": "6.30.0"},
            "navigation": {"kwin": "6.8.4"},
            "quicklook": {"qt6": "6.12.1"},
            "copytext": {"tesseract": "5.5.0"},
            "style": {"qt6": "6.12.1"},
            "launcherentry": {"qt": "6.12.1"},
        },
        "linked": {"libplasma": "6.8.4", "kdecoration": "6.8.4"},
        "image": IMAGE_REF,
        "packages": packages,
        "run_url": f"https://github.com/{ARCH_REPO}/actions/runs/{run_id}",
        "built_at": "2026-12-14T10:00:00Z",
        "approval": [] if approval is None else approval,
    }


def build_repo_db(
    manifest: dict,
    depends_map: dict[str, list[str]] | None = None,
    compress: str = "gz",
) -> bytes:
    buf = io.BytesIO()
    tar_mode = "w:" if compress == "zstd-stub" else f"w:{compress}"
    with tarfile.open(fileobj=buf, mode=tar_mode) as tar:
        for pkg in manifest["packages"]:
            entry_dir = f"{pkg['name']}-{pkg['version']}"
            dinfo = tarfile.TarInfo(entry_dir)
            dinfo.type = tarfile.DIRTYPE
            dinfo.mode = 0o755
            tar.addfile(dinfo)

            blocks = [
                f"%FILENAME%\n{pkg['file']}",
                f"%NAME%\n{pkg['name']}",
                f"%BASE%\n{pkg['name']}",
                f"%VERSION%\n{pkg['version']}",
                f"%ARCH%\n{pkg['arch']}",
                f"%SHA256SUM%\n{pkg['sha256']}",
            ]
            if depends_map and pkg["name"] in depends_map and depends_map[pkg["name"]]:
                blocks.append("%DEPENDS%\n" + "\n".join(depends_map[pkg["name"]]))
            desc_bytes = ("\n\n".join(blocks) + "\n").encode("utf-8")
            finfo = tarfile.TarInfo(f"{entry_dir}/desc")
            finfo.size = len(desc_bytes)
            finfo.mode = 0o644
            tar.addfile(finfo, io.BytesIO(desc_bytes))

            files_bytes = b"%FILES%\n"
            files_info = tarfile.TarInfo(f"{entry_dir}/files")
            files_info.size = len(files_bytes)
            files_info.mode = 0o644
            tar.addfile(files_info, io.BytesIO(files_bytes))
    raw = buf.getvalue()
    if compress == "zstd-stub":
        return b"\x28\xb5\x2f\xfd" + raw
    return raw


def make_artifact_record(
    manifest: dict,
    set_bytes: bytes,
    db_bytes: bytes,
    db_name: str,
    files_bytes: bytes = b"files-db",
    db_sig_bytes: bytes = b"db-sig",
    files_sig_bytes: bytes = b"files-sig",
    run_id: int = 123456,
    run_attempt: int = 1,
    artifact_id: int = 9991,
    repo: str = ARCH_REPO,
    recipes_in_inputs: str | None = None,
) -> dict:
    signed_files = {
        f"{db_name}.db.sig": sha256_hex(db_sig_bytes),
        f"{db_name}.files": sha256_hex(files_bytes),
        f"{db_name}.files.sig": sha256_hex(files_sig_bytes),
    }
    for pkg in manifest["packages"]:
        signed_files[f"{pkg['file']}.sig"] = sha256_hex(f"sig:{pkg['file']}".encode())
    inputs = {
        "kind": manifest["kind"],
        "target": manifest["target"],
        "signing": manifest["signing"],
        "kwin_tag": manifest["sources"]["kwin"]["tag"],
        "kwin_commit": manifest["sources"]["kwin"]["commit"],
        "pf_commit": manifest["sources"]["plasma_fusion"]["commit"],
        "pf_tag": manifest["sources"]["plasma_fusion"]["tag"] or "",
        "recipes_commit": (manifest["sources"]["recipes"]["commit"]
                           if recipes_in_inputs is None else recipes_in_inputs),
    }
    return {
        "artifact_id": artifact_id,
        "artifact_sha256": sha256_hex(b"artifact-zip-bytes"),
        "database_sha256": sha256_hex(db_bytes),
        "head_sha": SHA_HEAD,
        "inputs": inputs,
        "manifest_sha256": sha256_hex(set_bytes),
        "repository": repo,
        "run_attempt": run_attempt,
        "run_id": run_id,
        "set": manifest["set"],
        "signed_files_sha256": signed_files,
    }


def _quiet_handler(directory: Path, redirects: dict[str, str] | None = None):
    table = redirects if redirects is not None else {}

    class QuietHandler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(directory), **kwargs)

        def do_GET(self):
            req_path = self.path.split("?", 1)[0]
            if req_path in table:
                self.send_response(302)
                self.send_header("Location", table[req_path])
                self.end_headers()
                return
            super().do_GET()

        def log_message(self, format, *args):
            pass

    return QuietHandler


class ThreadedHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True


class FullLaneToolTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._class_tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls._class_tmp.cleanup)
        cls.key_root = Path(cls._class_tmp.name)
        cls.gnupg = cls.key_root / "gnupg"
        cls.gnupg.mkdir(mode=0o700)
        cls.gpg_env = {
            "HOME": str(cls.key_root),
            "TMPDIR": str(cls.key_root),
            "GNUPGHOME": str(cls.gnupg),
            "PATH": "/usr/bin:/bin",
            "LC_ALL": "C",
        }
        cls.addClassCleanup(
            subprocess.run,
            ["gpgconf", "--kill", "all"],
            env=cls.gpg_env,
            capture_output=True,
        )

        cls.repo_fpr = cls._gen_key("Repo Key <repo@example.invalid>")
        cls.release_fpr = cls._gen_key("Release Key <release@example.invalid>")
        cls.other_fpr = cls._gen_key("Other Key <other@example.invalid>")
        cls.expired_fpr = cls._gen_key("Expired Key <expired@example.invalid>",
                                       faked_time="20200101T000000", expire="1d")

        cls.repo_pub = cls._gpg("--armor", "--export", cls.repo_fpr)
        cls.release_pub = cls._gpg("--armor", "--export", cls.release_fpr)
        cls.other_pub = cls._gpg("--armor", "--export", cls.other_fpr)
        cls.expired_pub = cls._gpg("--armor", "--export", cls.expired_fpr)
        cls.repo_sec = cls._gpg("--armor", "--export-secret-keys", cls.repo_fpr)

    @classmethod
    def _gpg(cls, *args: str, stdin: bytes | None = None, faked_time: str | None = None) -> bytes:
        cmd = ["gpg", "--batch", "--no-options"]
        if faked_time is not None:
            cmd.extend(["--faked-system-time", faked_time])
        cmd.extend(args)
        return subprocess.run(
            cmd,
            input=stdin,
            env=cls.gpg_env,
            capture_output=True,
            check=True,
            timeout=15,
        ).stdout

    @classmethod
    def _all_fprs(cls) -> list[str]:
        out = cls._gpg("--with-colons", "--list-keys").decode()
        return [row.split(":")[9] for row in out.splitlines() if row.startswith("fpr:")]

    @classmethod
    def _gen_key(cls, uid: str, faked_time: str | None = None, expire: str = "never") -> str:
        before = set(cls._all_fprs())
        cls._gpg("--passphrase", "", "--quick-gen-key", uid, "ed25519", "sign", expire,
                 faked_time=faked_time)
        after = set(cls._all_fprs())
        new = list(after - before)
        assert len(new) == 1
        return new[0]

    @classmethod
    def _detach_sign(cls, data: bytes, fpr: str, textmode: bool = False,
                     faked_time: str | None = None) -> bytes:
        args = ["--local-user", fpr, "--detach-sign"]
        if textmode:
            args.append("--textmode")
        return cls._gpg(*args, stdin=data, faked_time=faked_time)

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)

        self.checkout = self.root / "checkout"
        (self.checkout / ".github").mkdir(parents=True)
        (self.checkout / "docs").mkdir(parents=True)
        self.key_file = self.checkout / ".github/arch-repo-signing-key.asc"
        self.releasing_md = self.checkout / "docs/RELEASING.md"
        self._set_checkout_key(self.repo_pub, self.repo_fpr)

        self.serve_dir = self.root / "serve"
        self.serve_dir.mkdir()
        self.redirects: dict[str, str] = {}
        self.httpd = ThreadedHTTPServer(
            ("127.0.0.1", 0), _quiet_handler(self.serve_dir, self.redirects)
        )
        self.addCleanup(self.httpd.shutdown)
        self.addCleanup(self.httpd.server_close)
        thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        thread.start()
        self.base_url = f"http://127.0.0.1:{self.httpd.server_address[1]}"

        self.bin_dir = self.root / "bin"
        self.bin_dir.mkdir()
        self.gh_dir = self.root / "gh-state"
        self.gh_dir.mkdir()
        gh_path = self.bin_dir / "gh"
        gh_path.write_text(STANDIN_GH, encoding="utf-8")
        gh_path.chmod(0o755)

    def _set_checkout_key(self, pub_bytes: bytes, fpr: str) -> None:
        self.key_file.write_bytes(pub_bytes)
        self.releasing_md.write_text(
            f"# Releasing\n\nArch repository key: `{fpr}`\n",
            encoding="utf-8",
        )

    def _run(
        self,
        *args: str,
        extra_env: dict[str, str] | None = None,
        cwd: Path | None = None,
    ) -> subprocess.CompletedProcess:
        env = {
            "HOME": str(self.root),
            "TMPDIR": str(self.root),
            "PATH": f"{self.bin_dir}:/usr/bin:/bin",
            "LC_ALL": "C",
            "GH_TEST_DIR": str(self.gh_dir),
        }
        if extra_env:
            env.update(extra_env)
        return subprocess.run(
            [sys.executable, str(TOOL), *args],
            env=env,
            cwd=cwd,
            capture_output=True,
            text=True,
            timeout=20,
        )

    def _run_with_gh_timeout(
        self,
        gh_timeout: float,
        *args: str,
        extra_env: dict[str, str] | None = None,
    ) -> subprocess.CompletedProcess:
        env = {
            "HOME": str(self.root),
            "TMPDIR": str(self.root),
            "PATH": f"{self.bin_dir}:/usr/bin:/bin",
            "LC_ALL": "C",
            "GH_TEST_DIR": str(self.gh_dir),
        }
        if extra_env:
            env.update(extra_env)
        bootstrap = "\n".join([
            "import importlib.util, subprocess, sys",
            "gh_to = float(sys.argv[2])",
            "real_run = subprocess.run",
            "def patched_run(*a, **kw):",
            "    if a and a[0] and a[0][0] == 'gh':",
            "        assert kw.get('timeout') == 30, kw",
            "        kw['timeout'] = gh_to",
            "    return real_run(*a, **kw)",
            "subprocess.run = patched_run",
            "spec = importlib.util.spec_from_file_location('full_lane_tool', sys.argv[1])",
            "mod = importlib.util.module_from_spec(spec)",
            "sys.modules['full_lane_tool'] = mod",
            "spec.loader.exec_module(mod)",
            "sys.exit(mod.main(sys.argv[3:]))",
        ])
        return subprocess.run(
            [sys.executable, "-c", bootstrap, str(TOOL), str(gh_timeout), *args],
            env=env,
            capture_output=True,
            text=True,
            timeout=20,
        )

    def _assert_rejected(self, res: subprocess.CompletedProcess, code: int = 1,
                         hint: str | None = None) -> None:
        self.assertNotIn("No such file or directory", res.stderr)
        self.assertEqual(res.returncode, code, res.stderr + res.stdout)
        if hint is not None:
            self.assertIn(hint, (res.stderr + res.stdout).lower())

    def _populate_candidate(
        self,
        subpath: str,
        manifest: dict,
        db_name: str,
        signer_fpr: str | None = None,
        record_override: dict | None = None,
        record_bytes_override: bytes | None = None,
        write_sig: bool = True,
        textmode_sig: bool = False,
        faked_time: str | None = None,
        db_bytes_override: bytes | None = None,
        db_sig_override: bytes | None = None,
    ) -> Path:
        fpr = signer_fpr or self.repo_fpr
        sdir = self.serve_dir / subpath
        sdir.mkdir(parents=True, exist_ok=True)
        set_num = manifest["set"]
        set_bytes = (json.dumps(manifest, indent=2) + "\n").encode("utf-8")
        db_bytes = (
            db_bytes_override
            if db_bytes_override is not None
            else build_repo_db(manifest, pkg_depends_map(
                manifest["packages"][0]["version"],
                manifest["packages"][1]["version"],
            ))
        )
        db_sig_bytes = (
            db_sig_override
            if db_sig_override is not None
            else self._detach_sign(db_bytes, fpr, textmode=textmode_sig, faked_time=faked_time)
        )
        record = record_override or make_artifact_record(
            manifest, set_bytes, db_bytes, db_name, db_sig_bytes=db_sig_bytes
        )
        rec_bytes = (record_bytes_override if record_bytes_override is not None
                     else (json.dumps(record, indent=2, sort_keys=True) + "\n").encode("utf-8"))
        rec_sig = self._detach_sign(rec_bytes, fpr, textmode=textmode_sig, faked_time=faked_time)

        (sdir / f"current-{db_name}.json").write_bytes(set_bytes)
        (sdir / f"set-{set_num}.json").write_bytes(set_bytes)
        (sdir / f"set-{set_num}.db").write_bytes(db_bytes)
        (sdir / f"{db_name}.db").write_bytes(db_bytes)
        (sdir / f"{db_name}.db.sig").write_bytes(db_sig_bytes)
        (sdir / f"artifact-{set_num}.json").write_bytes(rec_bytes)
        if write_sig:
            (sdir / f"artifact-{set_num}.json.sig").write_bytes(rec_sig)
        return sdir

    def _populate_live(
        self,
        subpath: str,
        manifest: dict,
        db_name: str = "plasma-fusion-full",
        signer_fpr: str | None = None,
        textmode_sig: bool = False,
        write_sig: bool = True,
        db_bytes_override: bytes | None = None,
    ) -> Path:
        fpr = signer_fpr or self.repo_fpr
        sdir = self.serve_dir / subpath
        sdir.mkdir(parents=True, exist_ok=True)
        set_bytes = (json.dumps(manifest, indent=2) + "\n").encode("utf-8")
        db_bytes = (db_bytes_override if db_bytes_override is not None
                    else build_repo_db(manifest, pkg_depends_map(
                        manifest["packages"][0]["version"],
                        manifest["packages"][1]["version"],
                    )))
        db_sig = self._detach_sign(db_bytes, fpr, textmode=textmode_sig)
        (sdir / "set.json").write_bytes(set_bytes)
        (sdir / f"{db_name}.db").write_bytes(db_bytes)
        if write_sig:
            (sdir / f"{db_name}.db.sig").write_bytes(db_sig)
        return sdir

    def _parse_kv(self, stdout: str) -> dict[str, str]:
        out = {}
        for line in stdout.splitlines():
            key, sep, val = line.partition("=")
            self.assertEqual(sep, "=", f"unexpected output line: {line!r}")
            parts = shlex.split(val)
            out[key] = parts[0] if len(parts) == 1 else " ".join(parts)
        return out

    def _make_guest_dir(
        self,
        manifest: dict,
        db_name: str = "plasma-fusion-full-candidates",
        server_url: str = "https://example.invalid/candidates",
        with_debug: bool = True,
        empty_qt_versions: bool = False,
    ) -> tuple[Path, Path, Path]:
        gdir = self.root / "guest"
        if gdir.exists():
            shutil.rmtree(gdir)
        gdir.mkdir()

        set_num = manifest["set"]
        kwin_ver = manifest["packages"][0]["version"]
        pf_ver = manifest["packages"][1]["version"]
        deps = pkg_depends_map(kwin_ver, pf_ver, manifest["pins"]["qt"])

        (gdir / "provider.txt").write_text("kwin-fusion\n", encoding="utf-8")
        (gdir / "local-kwin.txt").write_text("", encoding="utf-8")
        pkg_lines = [f"{p['name']} {p['version']}" for p in manifest["packages"]]
        if with_debug:
            pkg_lines.append("plasma-fusion-debug 0.9.1-1")
        pkg_lines.extend([
            "qt6-base 6.12.1-2",
            "qt6-declarative 6.12.1-1",
            "qt6-multimedia 6.12.1-1",
            "qt6-5compat 6.12.1-1",
            "qt6-svg 6.12.1-1",
            "qt6-tools 6.12.1-1",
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
        (gdir / "packages.txt").write_text("\n".join(pkg_lines) + "\n", encoding="utf-8")

        xdata = {}
        src = manifest["sources"]
        for p in manifest["packages"]:
            name = p["name"]
            if name == "kwin-fusion":
                s = src["kwin"]
            elif name == "plasma-fusion-full":
                s = src["recipes"]
            else:
                s = src["plasma_fusion"]
            xdata[name] = [
                "pkgtype=pkg" if name in ("kwin-fusion", "plasma-fusion-full") else "pkgtype=split",
                f"source={s['repo']}@{s['commit']}",
                f"recipes={src['recipes']['commit']}",
                f"set={set_num}",
            ]
        (gdir / "xdata.json").write_text(json.dumps(xdata, indent=2), encoding="utf-8")
        (gdir / "rebuild-files.txt").write_text("", encoding="utf-8")
        (gdir / "full-profile.txt").write_text(
            f"kwin={kwin_ver}\ntag={src['kwin']['tag']}\n",
            encoding="utf-8",
        )
        policy = {
            "repo_list": [db_name, "core", "extra"],
            "server": [server_url],
            "section_siglevel": [],
            "global_siglevel": list(GLOBAL_SIGLEVEL),
        }
        (gdir / "policy.json").write_text(json.dumps(policy, indent=2), encoding="utf-8")

        qi_blocks = []
        for p in manifest["packages"]:
            name = p["name"]
            block = [
                f"Name            : {name}",
                f"Version         : {p['version']}",
                f"Architecture    : {p['arch']}",
                f"Depends On      : {deps[name][0]}",
            ]
            for d in deps[name][1:]:
                block.append(f"                  {d}")
            if name == "plasma-fusion-full":
                block.append("Optional Deps   : plasma-nm>=6.8.80  bluedevil>=6.8.80")
                confs = []
                for cname in PLASMA_HELD_CONFLICTS:
                    ep = PLASMA_EPOCHS.get(cname, "")
                    prefix = f"{ep}:" if ep else ""
                    confs.append(f"{cname}>={prefix}6.8.80")
                block.append(f"Conflicts With  : {confs[0]}")
                for c in confs[1:]:
                    block.append(f"                  {c}")
            else:
                block.append("Optional Deps   : None")
                block.append("Conflicts With  : kwin" if name == "kwin-fusion" else "None")
            qi_blocks.append("\n".join(block))
        (gdir / "qi-packages.txt").write_text("\n\n".join(qi_blocks) + "\n", encoding="utf-8")

        if empty_qt_versions:
            (gdir / "qt-versions.txt").write_text("", encoding="utf-8")
        else:
            (gdir / "qt-versions.txt").write_text(
                "\n".join(f"{m} 6.12.1-2" for m in QT_MODULES) + "\n",
                encoding="utf-8",
            )

        group_names = sorted([*PLASMA_HELD_DEPENDS, *PLASMA_HELD_CONFLICTS, "kwin"])
        (gdir / "plasma-group.txt").write_text("\n".join(group_names) + "\n", encoding="utf-8")

        si_blocks = [
            "Repository      : extra-testing\n"
            "Name            : bluedevil\n"
            "Version         : 1:6.8.4-2",
        ]
        for gname in group_names:
            ep = PLASMA_EPOCHS.get(gname, "")
            prefix = f"{ep}:" if ep else ""
            si_blocks.append(
                f"Repository      : extra\nName            : {gname}\n"
                f"Version         : {prefix}6.8.4-1"
            )
        (gdir / "si-group.txt").write_text("\n\n".join(si_blocks) + "\n", encoding="utf-8")

        (gdir / "gate.sh").write_text(
            'DBS=(rpm pacman dpkg nix)\n'
            'declare -A DB_PACKAGES=(\n'
            '  [rpm]="plasma-workspace kwin"\n'
            f'  [pacman]="{" ".join(["kwin", *PLASMA_WATCHED, "qt6-base", "qt6-declarative"])}"\n'
            '  [dpkg]="plasma-workspace kwin"\n'
            ')\n',
            encoding="utf-8",
        )

        pacman_log = self.root / "pacman.log"
        log_lines = [
            "[2026-12-14T10:05:00+0000] [ALPM] transaction started",
            "[2026-12-14T10:05:01+0000] [ALPM] removed kwin (6.8.4-1)",
            f"[2026-12-14T10:05:01+0000] [ALPM] installed kwin-fusion ({kwin_ver})",
        ]
        for n in SEVEN:
            log_lines.append(
                f"[2026-12-14T10:05:01+0000] [ALPM] upgraded {n} (0.9.1-1 -> {pf_ver})"
            )
        log_lines.append(
            f"[2026-12-14T10:05:02+0000] [ALPM] installed plasma-fusion-full ({pf_ver})"
        )
        log_lines.append("[2026-12-14T10:05:02+0000] [ALPM] transaction completed")
        pacman_log.write_text("\n".join(log_lines) + "\n", encoding="utf-8")

        before_pkgs = self.root / "before-pkgs.txt"
        before_pkgs.write_text(
            "\n".join(["kwin", *SEVEN, "plasma-desktop", "plasma-workspace", "libplasma",
                       "kdecoration", "kscreenlocker", "powerdevil", "bluedevil", "plasma-nm",
                       "plasma-pa"]) + "\n",
            encoding="utf-8",
        )
        return gdir, pacman_log, before_pkgs

    def test_verify_candidate_passes_and_writes_verified_json(self):
        cases = [
            ("extra", "plasma-fusion-full-candidates", 103, SHA_RECIPES, 3),
            ("testing", "plasma-fusion-full-candidates", 104, SHA_RECIPES, 3),
            ("kde-unstable", "plasma-fusion-full-beta", 105, SHA_PF, 2),
        ]
        for target, db_name, set_num, recipes_sha, expected_targets in cases:
            with self.subTest(target=target):
                manifest = make_manifest(set_num=set_num, target=target, recipes_commit=recipes_sha)
                sdir = self._populate_candidate(f"cand-{set_num}", manifest, db_name)
                out_dir = self.root / f"out-{set_num}"

                res = self._run(
                    "verify-candidate",
                    "--server", f"{self.base_url}/cand-{set_num}",
                    "--db", db_name,
                    "--repo-root", str(self.checkout),
                    "--allow-local-url",
                    "--out", str(out_dir),
                )
                self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
                kv = self._parse_kv(res.stdout)
                self.assertEqual(kv["SET"], str(set_num))
                self.assertEqual(kv["DB"], db_name)
                self.assertEqual(kv["KIND"], "candidate")
                self.assertEqual(kv["TARGET"], target)
                self.assertEqual(kv["GUEST_TARGET"], target)
                self.assertEqual(kv["KWIN_VERSION"], f"6.8.4.pf1-{set_num}")
                self.assertEqual(kv["KWIN_TAG"], "v6.8.4-pf1")
                self.assertEqual(kv["PF_VERSION"], f"0.9.1-{set_num}")
                self.assertEqual(len(kv["STATUS_TARGETS"].split()), expected_targets)

                verified = json.loads((out_dir / "verified.json").read_text(encoding="utf-8"))
                self.assertEqual(verified["mode"], "candidate")
                self.assertEqual(verified["set"], set_num)
                self.assertEqual(verified["db"], db_name)
                self.assertEqual(verified["kind"], "candidate")
                self.assertEqual(verified["target"], target)
                self.assertEqual(verified["guest_target"], target)
                self.assertEqual(verified["server"], f"{self.base_url}/cand-{set_num}")
                self.assertEqual(verified["manifest"], manifest)
                self.assertEqual(len(verified["status_targets"]), expected_targets)
                self.assertEqual(
                    verified["status_targets"],
                    list(dict.fromkeys(verified["status_targets"])),
                )

                out_file = self.root / f"out-file-{set_num}"
                res_file = self._run(
                    "verify-candidate",
                    "--server", sdir.as_uri(),
                    "--db", db_name,
                    "--set", str(set_num),
                    "--key-file", str(self.key_file),
                    "--key-fp", self.repo_fpr,
                    "--allow-local-url",
                    "--out", str(out_file),
                )
                self.assertEqual(res_file.returncode, 0, res_file.stderr + res_file.stdout)

    def test_verify_candidate_rejects_bad_keys_and_signatures(self):
        manifest = make_manifest(set_num=103, target="extra")
        sdir = self._populate_candidate("keys-cand", manifest, "plasma-fusion-full-candidates")
        url = f"{self.base_url}/keys-cand"

        for extra in (["--key-file", str(self.key_file)], ["--key-fp", self.repo_fpr]):
            res = self._run("verify-candidate", "--server", url, "--db",
                            "plasma-fusion-full-candidates", "--allow-local-url",
                            "--out", str(self.root / "bad-args"), *extra)
            self._assert_rejected(res, code=2, hint="key")

        bad_keys = [
            ("wrong key", self.other_pub, self.repo_fpr),
            ("release key fp", self.release_pub, RELEASE_FPR),
            ("bundle", self.repo_pub + self.other_pub, self.repo_fpr),
            ("secret key", self.repo_sec, self.repo_fpr),
            ("mislabeled secret", self.repo_sec.replace(b"PRIVATE", b"PUBLIC"), self.repo_fpr),
            ("trailing data", self.repo_pub + b"trailing\n", self.repo_fpr),
        ]
        for label, key_bytes, pin_fpr in bad_keys:
            with self.subTest(label=label):
                self._set_checkout_key(key_bytes, pin_fpr)
                res = self._run(
                    "verify-candidate", "--server", url, "--db", "plasma-fusion-full-candidates",
                    "--repo-root", str(self.checkout), "--allow-local-url",
                    "--out", str(self.root / f"out-bad-{label.replace(' ', '_')}"),
                )
                self._assert_rejected(res, code=1)
                self.assertNotIn("PRIVATE KEY BLOCK", res.stdout + res.stderr)

        # Expired key: sign while valid, verify at current time.
        self._populate_candidate("cand-expired", manifest, "plasma-fusion-full-candidates",
                                 signer_fpr=self.expired_fpr, faked_time="20200101T000000")
        self._set_checkout_key(self.expired_pub, self.expired_fpr)
        self._assert_rejected(self._run(
            "verify-candidate", "--server", f"{self.base_url}/cand-expired",
            "--db", "plasma-fusion-full-candidates", "--repo-root", str(self.checkout),
            "--allow-local-url", "--out", str(self.root / "out-cand-expired"),
        ), code=1)

        # Revoked key: generate temp key, sign valid candidate, then revoke and export revoked pub.
        rev_home = self.root / "rev-gnupg"
        rev_home.mkdir(mode=0o700)
        rev_env = {"HOME": str(self.root), "TMPDIR": str(self.root), "GNUPGHOME": str(rev_home),
                   "PATH": "/usr/bin:/bin", "LC_ALL": "C"}
        self.addCleanup(subprocess.run, ["gpgconf", "--kill", "all"], env=rev_env,
                        capture_output=True)
        subprocess.run(["gpg", "--batch", "--no-options", "--passphrase", "", "--quick-gen-key",
                        "Rev <rev@example.invalid>", "ed25519", "sign", "never"],
                       env=rev_env, check=True, capture_output=True)
        rev_fpr = [r.split(":")[9] for r in subprocess.run(
            ["gpg", "--batch", "--no-options", "--with-colons", "--list-keys"],
            env=rev_env, check=True, capture_output=True, text=True,
        ).stdout.splitlines() if r.startswith("fpr:")][0]
        rdir = self.serve_dir / "cand-revoked"
        rdir.mkdir()
        set_bytes = (json.dumps(manifest, indent=2) + "\n").encode("utf-8")
        db_bytes = build_repo_db(manifest)
        db_sig = subprocess.run(
            ["gpg", "--batch", "--no-options", "--local-user", rev_fpr, "--detach-sign"],
            input=db_bytes, env=rev_env, check=True, capture_output=True,
        ).stdout
        rec = make_artifact_record(manifest, set_bytes, db_bytes, "plasma-fusion-full-candidates",
                                   db_sig_bytes=db_sig)
        rec_bytes = (json.dumps(rec, indent=2, sort_keys=True) + "\n").encode("utf-8")
        rec_sig = subprocess.run(
            ["gpg", "--batch", "--no-options", "--local-user", rev_fpr, "--detach-sign"],
            input=rec_bytes, env=rev_env, check=True, capture_output=True,
        ).stdout
        (rdir / "current-plasma-fusion-full-candidates.json").write_bytes(set_bytes)
        (rdir / "set-103.json").write_bytes(set_bytes)
        (rdir / "set-103.db").write_bytes(db_bytes)
        (rdir / "plasma-fusion-full-candidates.db").write_bytes(db_bytes)
        (rdir / "plasma-fusion-full-candidates.db.sig").write_bytes(db_sig)
        (rdir / "artifact-103.json").write_bytes(rec_bytes)
        (rdir / "artifact-103.json.sig").write_bytes(rec_sig)
        rev_cert = subprocess.run(
            ["gpg", "--no-tty", "--pinentry-mode", "loopback", "--passphrase", "", "--command-fd",
             "0", "--yes", "--gen-revoke", rev_fpr],
            input=b"y\n0\n\ny\n", env=rev_env, check=True, capture_output=True,
        ).stdout
        subprocess.run(["gpg", "--batch", "--no-options", "--import"], input=rev_cert, env=rev_env,
                       check=True, capture_output=True)
        rev_pub = subprocess.run(["gpg", "--batch", "--no-options", "--armor", "--export", rev_fpr],
                                 env=rev_env, check=True, capture_output=True).stdout
        self._set_checkout_key(rev_pub, rev_fpr)
        self._assert_rejected(self._run(
            "verify-candidate", "--server", f"{self.base_url}/cand-revoked",
            "--db", "plasma-fusion-full-candidates", "--repo-root", str(self.checkout),
            "--allow-local-url", "--out", str(self.root / "out-cand-revoked"),
        ), code=1)

        self._set_checkout_key(self.repo_pub, self.repo_fpr)

        self._populate_candidate("sig-wrong", manifest, "plasma-fusion-full-candidates",
                                 signer_fpr=self.other_fpr)
        self._assert_rejected(self._run(
            "verify-candidate", "--server", f"{self.base_url}/sig-wrong",
            "--db", "plasma-fusion-full-candidates", "--repo-root", str(self.checkout),
            "--allow-local-url", "--out", str(self.root / "out-sig-wrong"),
        ), code=1, hint="signature")

        self._populate_candidate("sig-text", manifest, "plasma-fusion-full-candidates",
                                 textmode_sig=True)
        self._assert_rejected(self._run(
            "verify-candidate", "--server", f"{self.base_url}/sig-text",
            "--db", "plasma-fusion-full-candidates", "--repo-root", str(self.checkout),
            "--allow-local-url", "--out", str(self.root / "out-sig-text"),
        ), code=1, hint="signature")

        self._populate_candidate("sig-missing", manifest, "plasma-fusion-full-candidates",
                                 write_sig=False)
        self._assert_rejected(self._run(
            "verify-candidate", "--server", f"{self.base_url}/sig-missing",
            "--db", "plasma-fusion-full-candidates", "--repo-root", str(self.checkout),
            "--allow-local-url", "--out", str(self.root / "out-sig-missing"),
        ), code=1)

        orig_sig = (sdir / "artifact-103.json.sig").read_bytes()
        (sdir / "artifact-103.json.sig").write_bytes(orig_sig[:-4] + b"XXXX")
        self._assert_rejected(self._run(
            "verify-candidate", "--server", url, "--db", "plasma-fusion-full-candidates",
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-sig-corrupt"),
        ), code=1, hint="signature")

    def test_verify_candidate_rejects_binding_and_alias_faults(self):
        db_name = "plasma-fusion-full-candidates"
        manifest = make_manifest(set_num=103, target="extra")
        set_bytes = (json.dumps(manifest, indent=2) + "\n").encode("utf-8")
        db_bytes = build_repo_db(manifest, pkg_depends_map(
            manifest["packages"][0]["version"], manifest["packages"][1]["version"]
        ))
        db_sig = self._detach_sign(db_bytes, self.repo_fpr)
        base_rec = make_artifact_record(manifest, set_bytes, db_bytes, db_name, db_sig_bytes=db_sig)

        self._populate_candidate("url-test", manifest, db_name)
        self._assert_rejected(self._run(
            "verify-candidate", "--server", f"{self.base_url}/url-test",
            "--db", db_name, "--repo-root", str(self.checkout),
            "--out", str(self.root / "out-no-local"),
        ), code=2, hint="https")
        self._assert_rejected(self._run(
            "verify-candidate", "--server", "http://example.org/candidates",
            "--db", db_name, "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-remote-http"),
        ), code=2, hint="https")
        with self.subTest(case="bad-ipv6"):
            self._assert_rejected(self._run(
                "verify-candidate", "--server", "https://[bad",
                "--db", db_name, "--repo-root", str(self.checkout), "--allow-local-url",
                "--out", str(self.root / "out-bad-ipv6"),
            ), code=2, hint="invalid url")
        for bad_repo in ("./repo", "../repo", "owner/.", "owner/.."):
            with self.subTest(bad_repo=bad_repo):
                self._assert_rejected(self._run(
                    "verify-candidate", "--server", f"{self.base_url}/url-test",
                    "--db", db_name, "--repo", bad_repo, "--repo-root", str(self.checkout),
                    "--allow-local-url", "--out", str(self.root / "out-bad-repo"),
                ), code=2, hint="repository")

        # Relative --out starting with '-' proves gpgv receives '--' before signature path.
        with self.subTest(case="dash-out"):
            res_dash_out = self._run(
                "verify-candidate", "--server", f"{self.base_url}/url-test",
                "--db", db_name, "--repo-root", str(self.checkout), "--allow-local-url",
                "--out=-dash-out",
                cwd=self.root,
            )
            self.assertEqual(
                res_dash_out.returncode, 0, res_dash_out.stderr + res_dash_out.stdout
            )

        non_canonical = (json.dumps(base_rec, indent=4, sort_keys=True) + "\n").encode("utf-8")
        self._populate_candidate(
            "non-canon", manifest, db_name, record_bytes_override=non_canonical
        )
        self._assert_rejected(self._run(
            "verify-candidate", "--server", f"{self.base_url}/non-canon", "--db", db_name,
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-non-canon"),
        ), code=1, hint="canonical")

        dup_bytes = (json.dumps(base_rec, indent=2, sort_keys=True).replace(
            '"set": 103,', '"set": 103,\n  "set": 103,', 1
        ) + "\n").encode("utf-8")
        self._populate_candidate("dup-keys", manifest, db_name, record_bytes_override=dup_bytes)
        self._assert_rejected(self._run(
            "verify-candidate", "--server", f"{self.base_url}/dup-keys", "--db", db_name,
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-dup-keys"),
        ), code=1, hint="twice")

        missing_rec = dict(base_rec)
        del missing_rec["head_sha"]
        self._populate_candidate("missing-field", manifest, db_name, record_override=missing_rec)
        self._assert_rejected(self._run(
            "verify-candidate", "--server", f"{self.base_url}/missing-field", "--db", db_name,
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-missing-field"),
        ), code=1, hint="fields")

        extra_rec = dict(base_rec, unexpected="x")
        self._populate_candidate("extra-field", manifest, db_name, record_override=extra_rec)
        self._assert_rejected(self._run(
            "verify-candidate", "--server", f"{self.base_url}/extra-field", "--db", db_name,
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-extra-field"),
        ), code=1, hint="fields")

        for label, mut, hint in (
            ("manifest_sha", {"manifest_sha256": "0" * 64}, "set-103.json sha256"),
            ("database_sha", {"database_sha256": "0" * 64}, "set-103.db sha256"),
            ("run_id", {"run_id": 999999}, "run_url"),
            (
                "signed_files",
                {"signed_files_sha256": {
                    k: v for k, v in base_rec["signed_files_sha256"].items()
                    if k != f"{db_name}.files"
                }},
                "signed_files_sha256 keys",
            ),
            (
                "inputs_pf_tag",
                {"inputs": {**base_rec["inputs"], "pf_tag": ""}},
                "lacks pf_tag",
            ),
            (
                "inputs_commit",
                {"inputs": {**base_rec["inputs"], "kwin_commit": "f" * 40}},
                "inputs sources differ",
            ),
            (
                "inputs_live_set",
                {"inputs": {**base_rec["inputs"], "live_set": "101"}},
                "unexpectedly carries live_set",
            ),
        ):
            with self.subTest(label=label):
                rec = {**base_rec, **mut}
                sub = f"mut-{label}"
                self._populate_candidate(
                    sub,
                    manifest,
                    db_name,
                    record_override=rec,
                    db_bytes_override=db_bytes,
                    db_sig_override=db_sig,
                )
                self._assert_rejected(self._run(
                    "verify-candidate", "--server", f"{self.base_url}/{sub}", "--db", db_name,
                    "--repo-root", str(self.checkout), "--allow-local-url",
                    "--out", str(self.root / f"out-{sub}"),
                ), code=1, hint=hint)

        sdir_alias = self._populate_candidate("alias-moved", manifest, db_name)
        m104 = make_manifest(set_num=104, target="extra")
        db104 = build_repo_db(m104)
        sig104 = self._detach_sign(db104, self.repo_fpr)
        (sdir_alias / f"{db_name}.db").write_bytes(db104)
        (sdir_alias / f"{db_name}.db.sig").write_bytes(sig104)
        self._assert_rejected(self._run(
            "verify-candidate", "--server", f"{self.base_url}/alias-moved", "--db", db_name,
            "--set", "103", "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-alias-moved"),
        ), code=1)

        for label, bad_m, bad_db in (
            ("rebuild-kind", make_manifest(set_num=103, kind="rebuild", built_from="tag",
                                           target="extra"), db_name),
            ("throwaway-sign", make_manifest(set_num=103, signing="throwaway", target="extra"),
             db_name),
            ("beta-target-in-cand", make_manifest(set_num=103, target="kde-unstable"), db_name),
            ("extra-target-in-beta", make_manifest(set_num=103, target="extra"),
             "plasma-fusion-full-beta"),
        ):
            with self.subTest(label=label):
                sub = f"badm-{label}"
                self._populate_candidate(sub, bad_m, bad_db)
                self._assert_rejected(self._run(
                    "verify-candidate", "--server", f"{self.base_url}/{sub}", "--db", bad_db,
                    "--repo-root", str(self.checkout), "--allow-local-url",
                    "--out", str(self.root / f"out-{sub}"),
                ), code=1)

    def test_verify_live_passes_for_extra_and_promoted_testing(self):
        approval = [{
            "repo": KWIN_REPO,
            "commit": SHA_KWIN,
            "context": "full-profile/arch",
            "state": "success",
            "description": "set=101",
            "target_url": None,
            "created_at": "2026-12-14T10:00:00Z",
        }]
        for label, target, kind, built_from, db_name, req_reb, app in (
            ("extra-candidate", "extra", "candidate", "commit", "plasma-fusion-full", False,
             approval),
            ("testing-promoted", "testing", "candidate", "commit", "custom-live-repo", False,
             approval),
            ("rebuild-extra", "extra", "rebuild", "tag", "plasma-fusion-full", True, []),
        ):
            with self.subTest(label=label):
                manifest = make_manifest(set_num=101, kind=kind, target=target,
                                         built_from=built_from, approval=app)
                self._populate_live(f"live-{label}", manifest, db_name=db_name)
                out_dir = self.root / f"out-live-{label}"
                args = [
                    "verify-live",
                    "--server", f"{self.base_url}/live-{label}",
                    "--db", db_name,
                    "--set", "101",
                    "--repo-root", str(self.checkout),
                    "--allow-local-url",
                    "--out", str(out_dir),
                ]
                if req_reb:
                    args.append("--require-rebuild")
                res = self._run(*args)
                self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
                kv = self._parse_kv(res.stdout)
                self.assertEqual(kv["TARGET"], target)
                self.assertEqual(kv["GUEST_TARGET"], "extra")
                self.assertEqual(kv["STATUS_TARGETS"], f"{KWIN_REPO}@{SHA_KWIN}")
                verified = json.loads((out_dir / "verified.json").read_text(encoding="utf-8"))
                self.assertEqual(verified["mode"], "live")
                self.assertEqual(verified["guest_target"], "extra")
                self.assertEqual(verified["status_targets"], [f"{KWIN_REPO}@{SHA_KWIN}"])

        self._assert_rejected(self._run(
            "verify-live", "--server", f"{self.base_url}/live-extra-candidate",
            "--set", "102", "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-live-wrong-set"),
        ), code=1, hint="set")
        self._assert_rejected(self._run(
            "verify-live", "--server", f"{self.base_url}/live-extra-candidate",
            "--require-rebuild", "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-live-not-rebuild"),
        ), code=1, hint="rebuild")

        beta_m = make_manifest(set_num=101, target="kde-unstable", approval=approval)
        self._populate_live("live-beta", beta_m)
        self._assert_rejected(self._run(
            "verify-live", "--server", f"{self.base_url}/live-beta",
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-live-beta"),
        ), code=1, hint="kde-unstable")

        self._populate_live("live-badsig", make_manifest(set_num=101, approval=approval),
                            signer_fpr=self.other_fpr)
        self._assert_rejected(self._run(
            "verify-live", "--server", f"{self.base_url}/live-badsig",
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-live-badsig"),
        ), code=1, hint="signature")

        m101 = make_manifest(set_num=101, approval=approval)
        m_bad_db = make_manifest(set_num=102, approval=approval)
        self._populate_live("live-db-mismatch", m101,
                            db_bytes_override=build_repo_db(m_bad_db))
        self._assert_rejected(self._run(
            "verify-live", "--server", f"{self.base_url}/live-db-mismatch",
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-live-db-mismatch"),
        ), code=1)

        # GitHub Releases returns 302 redirects to CDN URLs carrying query strings.
        for asset in ("set.json", "plasma-fusion-full.db", "plasma-fusion-full.db.sig"):
            self.redirects[f"/live-redir/{asset}"] = (
                f"{self.base_url}/live-extra-candidate/{asset}"
                "?X-Amz-Algorithm=AWS4-HMAC-SHA256&token=abc#frag"
            )
        out_redir = self.root / "out-live-redir"
        res_redir = self._run(
            "verify-live", "--server", f"{self.base_url}/live-redir",
            "--set", "101", "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(out_redir),
        )
        self.assertEqual(res_redir.returncode, 0, res_redir.stderr + res_redir.stdout)

        # Even with --allow-local-url, redirects must reject file:// and non-loopback http://,
        # and user-supplied --server must still reject query strings or fragments.
        self.redirects["/live-redir-file/set.json"] = (
            self.serve_dir / "live-extra-candidate/set.json"
        ).as_uri()
        self._assert_rejected(self._run(
            "verify-live", "--server", f"{self.base_url}/live-redir-file",
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-live-redir-file"),
        ), code=1, hint="file://")
        self.redirects["/live-redir-http/set.json"] = "http://example.invalid/set.json?x=1"
        self._assert_rejected(self._run(
            "verify-live", "--server", f"{self.base_url}/live-redir-http",
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-live-redir-http"),
        ), code=1, hint="https")
        self._assert_rejected(self._run(
            "verify-live", "--server", f"{self.base_url}/live-extra-candidate?q=1",
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-live-server-query"),
        ), code=2, hint="query")
        with self.subTest(case="live-bad-ipv6"):
            self._assert_rejected(self._run(
                "verify-live", "--server", "https://[bad",
                "--repo-root", str(self.checkout), "--allow-local-url",
                "--out", str(self.root / "out-live-bad-ipv6"),
            ), code=2, hint="invalid url")

        with self.subTest(case="live-no-pf-tag"):
            self._populate_live(
                "live-no-pf-tag",
                make_manifest(set_num=101, pf_tag=None, approval=approval),
            )
            self._assert_rejected(self._run(
                "verify-live", "--server", f"{self.base_url}/live-no-pf-tag",
                "--repo-root", str(self.checkout), "--allow-local-url",
                "--out", str(self.root / "out-live-no-pf-tag"),
            ), code=1, hint="tag")

        with self.subTest(case="live-unapproved-candidate"):
            self._populate_live(
                "live-unapproved-candidate",
                make_manifest(set_num=101, kind="candidate", target="extra", approval=[]),
            )
            self._assert_rejected(self._run(
                "verify-live", "--server", f"{self.base_url}/live-unapproved-candidate",
                "--repo-root", str(self.checkout), "--allow-local-url",
                "--out", str(self.root / "out-live-unapproved"),
            ), code=1, hint="approval")

    def test_verify_installed_passes_with_whole_set_qt_and_debug_exemption(self):
        manifest = make_manifest(set_num=103, target="extra")
        self._populate_candidate("inst-cand", manifest, "plasma-fusion-full-candidates")
        out_dir = self.root / "verified-103"
        res_v = self._run(
            "verify-candidate",
            "--server", f"{self.base_url}/inst-cand",
            "--db", "plasma-fusion-full-candidates",
            "--repo-root", str(self.checkout),
            "--allow-local-url",
            "--out", str(out_dir),
        )
        self.assertEqual(res_v.returncode, 0, res_v.stderr)

        for empty_qt in (False, True):
            with self.subTest(empty_qt_versions=empty_qt):
                gdir, plog, bpkgs = self._make_guest_dir(
                    manifest,
                    db_name="plasma-fusion-full-candidates",
                    server_url=f"{self.base_url}/inst-cand",
                    with_debug=True,
                    empty_qt_versions=empty_qt,
                )
                res = self._run(
                    "verify-installed",
                    "--verified", str(out_dir / "verified.json"),
                    "--guest-dir", str(gdir),
                    "--pacman-log", str(plog),
                    "--before-pkgs", str(bpkgs),
                )
                self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
                self.assertIn("ok   ", res.stdout)
                self.assertNotIn("FAIL ", res.stdout)

    def test_verify_installed_exits_4_on_xdata_set_mismatch(self):
        m103 = make_manifest(set_num=103, target="extra")
        self._populate_candidate("inst-103", m103, "plasma-fusion-full-candidates")
        out_dir = self.root / "v103"
        self.assertEqual(self._run(
            "verify-candidate", "--server", f"{self.base_url}/inst-103",
            "--db", "plasma-fusion-full-candidates", "--repo-root", str(self.checkout),
            "--allow-local-url", "--out", str(out_dir),
        ).returncode, 0)

        gdir, plog, _ = self._make_guest_dir(
            m103, "plasma-fusion-full-candidates", f"{self.base_url}/inst-103"
        )
        xdata = json.loads((gdir / "xdata.json").read_text(encoding="utf-8"))
        xdata["kwin-fusion"][-1] = "set=104"
        (gdir / "xdata.json").write_text(json.dumps(xdata), encoding="utf-8")
        res = self._run(
            "verify-installed",
            "--verified", str(out_dir / "verified.json"),
            "--guest-dir", str(gdir),
            "--pacman-log", str(plog),
        )
        self.assertEqual(res.returncode, 4, res.stdout + res.stderr)

        m104 = make_manifest(set_num=104, target="extra")
        gdir_104, plog_104, _ = self._make_guest_dir(
            m104, "plasma-fusion-full-candidates", f"{self.base_url}/inst-103"
        )
        res_b = self._run(
            "verify-installed",
            "--verified", str(out_dir / "verified.json"),
            "--guest-dir", str(gdir_104),
            "--pacman-log", str(plog_104),
        )
        self.assertEqual(res_b.returncode, 4, res_b.stdout + res_b.stderr)

    def test_verify_installed_rejects_package_pin_policy_and_transaction_faults(self):
        manifest = make_manifest(set_num=103, target="extra")
        self._populate_candidate("fault-cand", manifest, "plasma-fusion-full-candidates")
        out_dir = self.root / "v-fault"
        self.assertEqual(self._run(
            "verify-candidate", "--server", f"{self.base_url}/fault-cand",
            "--db", "plasma-fusion-full-candidates", "--repo-root", str(self.checkout),
            "--allow-local-url", "--out", str(out_dir),
        ).returncode, 0)
        verified = str(out_dir / "verified.json")

        def run_fault(mutate_fn, use_before=False):
            gdir, plog, bpkgs = self._make_guest_dir(
                manifest, "plasma-fusion-full-candidates", f"{self.base_url}/fault-cand"
            )
            mutate_fn(gdir, plog, bpkgs)
            args = ["verify-installed", "--verified", verified, "--guest-dir", str(gdir),
                    "--pacman-log", str(plog)]
            if use_before:
                args.extend(["--before-pkgs", str(bpkgs)])
            return self._run(*args)

        def m_source(g, _p, _b):
            d = json.loads((g / "xdata.json").read_text())
            d["kwin-fusion"][1] = f"source={KWIN_REPO}@{'9' * 40}"
            (g / "xdata.json").write_text(json.dumps(d))

        def m_recipes(g, _p, _b):
            d = json.loads((g / "xdata.json").read_text())
            d["plasma-fusion"][2] = f"recipes={'9' * 40}"
            (g / "xdata.json").write_text(json.dumps(d))

        def m_provider(g, _p, _b):
            (g / "provider.txt").write_text("kwin\n")

        def m_local_kwin(g, _p, _b):
            (g / "local-kwin.txt").write_text("/var/lib/pacman/local/kwin-6.8.4-1\n")

        def m_hook(g, _p, _b):
            (g / "rebuild-files.txt").write_text(
                "/usr/share/libalpm/hooks/plasma-fusion-rebuild.hook\n"
            )

        def m_stray_pkg(g, _p, _b):
            txt = (g / "packages.txt").read_text()
            (g / "packages.txt").write_text(txt + "plasma-fusion-notifications 0.9.1-1\n")

        def m_missing_qt_pin_compiled(g, _p, _b):
            txt = (g / "qi-packages.txt").read_text().replace(
                "qt6-multimedia=6.12.1", "qt6-multimedia"
            )
            (g / "qi-packages.txt").write_text(txt)

        def m_missing_qt_base_compiled(g, _p, _b):
            lines = (g / "qi-packages.txt").read_text().splitlines()
            out, in_style = [], False
            for line in lines:
                if line.startswith("Name            : "):
                    in_style = "plasma-fusion-style" in line
                if in_style and line.strip() == "qt6-base=6.12.1":
                    continue
                out.append(line)
            (g / "qi-packages.txt").write_text("\n".join(out) + "\n")

        def m_unpinned_qt_base_on_pf(g, _p, _b):
            lines = (g / "qi-packages.txt").read_text().splitlines()
            out, in_pf = [], False
            for line in lines:
                if line.startswith("Name            : "):
                    in_pf = line.endswith(" : plasma-fusion")
                out.append(line)
                if in_pf and line.strip() == "qt6-declarative":
                    out.append("                  qt6-base")
            (g / "qi-packages.txt").write_text("\n".join(out) + "\n")

        def m_unpinned_qt_decl_on_full(g, _p, _b):
            lines = (g / "qi-packages.txt").read_text().splitlines()
            out, in_full, added = [], False, False
            for line in lines:
                if line.startswith("Name            : "):
                    in_full = line.endswith(" : plasma-fusion-full")
                out.append(line)
                if in_full and line.startswith("Depends On      : "):
                    out.append("                  qt6-declarative")
                    added = True
            self.assertTrue(added)
            (g / "qi-packages.txt").write_text("\n".join(out) + "\n")

        def m_wrong_qt_version(g, _p, _b):
            txt = (g / "qi-packages.txt").read_text().replace(
                "qt6-base=6.12.1", "qt6-base=6.12.10", 1
            )
            (g / "qi-packages.txt").write_text(txt)

        def m_missing_kwin_plasma_dep(g, _p, _b):
            lines = (g / "qi-packages.txt").read_text().splitlines()
            out, in_kwin, replaced = [], False, False
            for line in lines:
                if line.startswith("Name            : "):
                    in_kwin = line.endswith(" : kwin-fusion")
                if in_kwin and line.strip() == "libplasma<6.8.80":
                    out.append(line.replace("libplasma<6.8.80", "kfoo<6.8.80"))
                    replaced = True
                else:
                    out.append(line)
            self.assertTrue(replaced)
            (g / "qi-packages.txt").write_text("\n".join(out) + "\n")

        def m_unheld_group_member(g, _p, _b):
            txt = (g / "qi-packages.txt").read_text().replace(
                "plasma-nm>=6.8.80", "plasma-other>=6.8.80"
            )
            (g / "qi-packages.txt").write_text(txt)

        def m_fallback_group_depends_only(g, _p, _b):
            grp = (g / "plasma-group.txt").read_text().splitlines()
            grp.append("plasma-new")
            (g / "plasma-group.txt").write_text("\n".join(grp) + "\n")
            si_txt = (g / "si-group.txt").read_text()
            si_txt += (
                "\nRepository      : extra\n"
                "Name            : plasma-new\n"
                "Version         : 6.8.4-1\n"
            )
            (g / "si-group.txt").write_text(si_txt)
            lines = (g / "qi-packages.txt").read_text().splitlines()
            out, in_full, added = [], False, False
            for line in lines:
                if line.startswith("Name            : "):
                    in_full = line.endswith(" : plasma-fusion-full")
                out.append(line)
                if in_full and line.startswith("Depends On      : "):
                    out.append("                  plasma-new>=6.8.0")
                    out.append("                  plasma-new<6.8.80")
                    added = True
            self.assertTrue(added)
            (g / "qi-packages.txt").write_text("\n".join(out) + "\n")

        def m_wrong_epoch_conflict(g, _p, _b):
            txt = (g / "qi-packages.txt").read_text().replace(
                "bluedevil>=1:6.8.80", "bluedevil>=6.8.80"
            )
            (g / "qi-packages.txt").write_text(txt)

        def m_newly_installed_absent(_g, _p, b):
            lines = [ln for ln in b.read_text().splitlines() if ln != "plasma-nm"]
            b.write_text("\n".join(lines) + "\n")

        def m_broken_profile(g, _p, _b):
            (g / "full-profile.txt").write_text(
                "kwin=6.8.4.pf1-103\nkwin=6.8.4.pf1-103\ntag=v6.8.4-pf1\n"
            )

        def m_policy_priority(g, _p, _b):
            p = json.loads((g / "policy.json").read_text())
            p["repo_list"] = ["core", "plasma-fusion-full-candidates", "extra"]
            (g / "policy.json").write_text(json.dumps(p))

        def m_policy_server(g, _p, _b):
            p = json.loads((g / "policy.json").read_text())
            p["server"] = ["https://evil.invalid/candidates"]
            (g / "policy.json").write_text(json.dumps(p))

        def m_policy_siglevel(g, _p, _b):
            p = json.loads((g / "policy.json").read_text())
            p["section_siglevel"] = ["PackageNever"]
            (g / "policy.json").write_text(json.dumps(p))

        def m_policy_non_str_server(g, _p, _b):
            p = json.loads((g / "policy.json").read_text())
            p["server"] = [123]
            (g / "policy.json").write_text(json.dumps(p))

        def m_empty_qi(g, _p, _b):
            (g / "qi-packages.txt").write_text("")

        def m_split_tx(_g, p, _b):
            p.write_text(
                "[2026-12-14T10:05:00+0000] [ALPM] transaction started\n"
                "[2026-12-14T10:05:01+0000] [ALPM] installed kwin-fusion (6.8.4.pf1-103)\n"
                "[2026-12-14T10:05:01+0000] [ALPM] transaction completed\n"
                "[2026-12-14T10:05:02+0000] [ALPM] transaction started\n"
                + "".join(
                    f"[2026-12-14T10:05:02+0000] [ALPM] upgraded {n} (0.9.1-1 -> 0.9.1-103)\n"
                    for n in SEVEN
                )
                + "[2026-12-14T10:05:02+0000] [ALPM] installed plasma-fusion-full (0.9.1-103)\n"
                "[2026-12-14T10:05:02+0000] [ALPM] transaction completed\n",
                encoding="utf-8",
            )

        def m_aborted_tx(_g, p, _b):
            p.write_text(
                "[2026-12-14T10:05:00+0000] [ALPM] transaction started\n"
                "[2026-12-14T10:05:01+0000] [ALPM] installed kwin-fusion (6.8.4.pf1-103)\n",
                encoding="utf-8",
            )

        faults = [
            ("wrong_source", m_source, False),
            ("wrong_recipes", m_recipes, False),
            ("stock_provider", m_provider, False),
            ("local_kwin", m_local_kwin, False),
            ("leftover_hook", m_hook, False),
            ("stray_non_debug_pkg", m_stray_pkg, False),
            ("missing_qt_pin_compiled", m_missing_qt_pin_compiled, False),
            ("missing_qt_base_compiled", m_missing_qt_base_compiled, False),
            ("unpinned_qt_base_on_pf", m_unpinned_qt_base_on_pf, False),
            ("unpinned_qt_decl_on_full", m_unpinned_qt_decl_on_full, False),
            ("wrong_qt_version", m_wrong_qt_version, False),
            ("missing_kwin_plasma_dep", m_missing_kwin_plasma_dep, False),
            ("unheld_group_member", m_unheld_group_member, False),
            ("fallback_group_depends_only", m_fallback_group_depends_only, False),
            ("wrong_epoch_conflict", m_wrong_epoch_conflict, False),
            ("newly_installed_absent", m_newly_installed_absent, True),
            ("broken_full_profile", m_broken_profile, False),
            ("policy_priority", m_policy_priority, False),
            ("policy_server", m_policy_server, False),
            ("policy_siglevel", m_policy_siglevel, False),
            ("policy_non_str_server", m_policy_non_str_server, False),
            ("empty_qi_packages", m_empty_qi, False),
            ("split_transactions", m_split_tx, False),
            ("aborted_transaction", m_aborted_tx, False),
        ]
        for label, fn, use_b in faults:
            with self.subTest(fault=label):
                res = run_fault(fn, use_before=use_b)
                self._assert_rejected(res, code=1)
                self.assertIn("FAIL ", res.stdout)
                if label == "missing_kwin_plasma_dep":
                    self.assertIn("FAIL kwin-fusion plasma_deps: missing libplasma<6.8.80",
                                  res.stdout)
                    self.assertIn("ok   plasma group holds:", res.stdout)
                elif label == "fallback_group_depends_only":
                    self.assertIn("plasma-new lacks Conflict >=6.8.80", res.stdout)

    def test_check_fedora_commits_matches_and_rejects_mismatches(self):
        kwin_t = f"{KWIN_REPO}@{SHA_KWIN}"
        pf_t = f"{PF_REPO}@{SHA_PF}"

        for pin, meta, ver_txt, cmake_txt in (
            ("6.8.4-1.fc44.pf1", "0.9.1-1.fc44.full", "0.9.1\n",
             'set(PROJECT_VERSION "6.8.4") # Handled by release scripts\n'),
            ("6.8.4.1-1.fc44.pf1", "0.9.1~1.git2222222-1.fc44.full", "0.9.1",
             '# set(PROJECT_VERSION "0.0.0")\nset(PROJECT_VERSION 6.8.4)\n'),
            ("6.8.4.1-1.fc44.pf1", "0.9.1^1.git2222222-1.fc44.full", "0.9.1",
             'set(PROJECT_VERSION 6.8.4)\n'),
        ):
            with self.subTest(pin=pin, meta=meta):
                res = self._run(
                    "check-fedora-commits",
                    "--kwin-target", kwin_t,
                    "--pf-target", pf_t,
                    "--pin", pin,
                    "--meta", meta,
                    extra_env={"GH_VERSION_TEXT": ver_txt, "GH_CMAKE_TEXT": cmake_txt},
                )
                self.assertEqual(res.returncode, 0, res.stderr + res.stdout)

        bad_cases = (
            ("version_mismatch", "6.8.4-1.fc44.pf1", "0.9.1-1.fc44.full",
             {"GH_VERSION_TEXT": "0.9.0\n"}),
            ("snapshot_sha_mismatch", "6.8.4-1.fc44.pf1", "0.9.1~1.gitabace0c-1.fc44.full",
             {"GH_VERSION_TEXT": "0.9.1\n"}),
            ("snapshot_short_mismatch", "6.8.4-1.fc44.pf1", "0.9.1^2.git2222223-1.fc44.full",
             {"GH_VERSION_TEXT": "0.9.1\n"}),
            ("project_version_mismatch", "6.8.4-1.fc44.pf1", "0.9.1-1.fc44.full",
             {"GH_CMAKE_TEXT": 'set(PROJECT_VERSION "6.8.3")\n'}),
            ("prefix_40_not_4", "6.8.40-1.fc44.pf1", "0.9.1-1.fc44.full",
             {"GH_CMAKE_TEXT": 'set(PROJECT_VERSION "6.8.4")\n'}),
            ("missing_project_version", "6.8.4-1.fc44.pf1", "0.9.1-1.fc44.full",
             {"GH_CMAKE_TEXT": "project(KWin)\n"}),
            ("duplicate_project_version", "6.8.4-1.fc44.pf1", "0.9.1-1.fc44.full",
             {"GH_CMAKE_TEXT": 'set(PROJECT_VERSION "6.8.4")\nset(PROJECT_VERSION "6.8.4")\n'}),
            ("gh_failure", "6.8.4-1.fc44.pf1", "0.9.1-1.fc44.full", {"GH_FAIL_ALL": "1"}),
        )
        for label, pin, meta, extra in bad_cases:
            with self.subTest(label=label):
                res = self._run(
                    "check-fedora-commits",
                    "--kwin-target", kwin_t, "--pf-target", pf_t,
                    "--pin", pin, "--meta", meta, extra_env=extra,
                )
                self._assert_rejected(res, code=1)

        self._assert_rejected(self._run(
            "check-fedora-commits",
            "--kwin-target", "bad", "--pf-target", pf_t,
            "--pin", "6.8.4-1.fc44.pf1", "--meta", "0.9.1-1.fc44.full",
        ), code=2)

        res_to = self._run_with_gh_timeout(
            0.1,
            "check-fedora-commits",
            "--kwin-target", kwin_t,
            "--pf-target", pf_t,
            "--pin", "6.8.4-1.fc44.pf1",
            "--meta", "0.9.1-1.fc44.full",
            extra_env={"GH_SLEEP_SHA": SHA_PF, "GH_SLEEP_SEC": "1.0"},
        )
        self._assert_rejected(res_to, code=1, hint="failed")
        self.assertIn("timed out", res_to.stderr.lower())

    def test_database_entries_zstd_branch(self):
        approval = [{
            "repo": KWIN_REPO,
            "commit": SHA_KWIN,
            "context": "full-profile/arch",
            "state": "success",
            "description": "set=101",
            "target_url": None,
            "created_at": "2026-12-14T10:00:00Z",
        }]
        manifest = make_manifest(set_num=101, kind="candidate", target="extra", approval=approval)
        db_bytes = build_repo_db(
            manifest,
            pkg_depends_map(manifest["packages"][0]["version"], manifest["packages"][1]["version"]),
            compress="zstd-stub",
        )
        self._populate_live("live-zstd", manifest, db_bytes_override=db_bytes)

        zstd_bin = self.root / "zstd-bin"
        zstd_bin.mkdir()
        zstd_log = self.root / "zstd-calls.jsonl"
        zstd_exe = zstd_bin / "zstd"
        zstd_exe.write_text(
            f"""#!{sys.executable}
import json
import os
import sys
from pathlib import Path

args = sys.argv[1:]
with Path({str(zstd_log)!r}).open("a", encoding="utf-8") as fh:
    fh.write(json.dumps(args) + "\\n")
if os.environ.get("ZSTD_FAIL") == "1":
    sys.stderr.write("zstd: simulated corrupt archive\\n")
    sys.exit(1)
if len(args) != 3 or args[:2] != ["-dc", "--"]:
    sys.stderr.write(f"unexpected zstd args: {{args}}\\n")
    sys.exit(2)
raw = Path(args[2]).read_bytes()
if not raw.startswith(b"\\x28\\xb5\\x2f\\xfd"):
    sys.stderr.write("missing zstd magic\\n")
    sys.exit(3)
sys.stdout.buffer.write(raw[4:])
""",
            encoding="utf-8",
        )
        zstd_exe.chmod(0o755)
        env = {"PATH": f"{zstd_bin}:{self.bin_dir}:/usr/bin:/bin"}

        out_dir = self.root / "out-zstd"
        res = self._run(
            "verify-live",
            "--server", f"{self.base_url}/live-zstd",
            "--set", "101",
            "--repo-root", str(self.checkout),
            "--allow-local-url",
            "--out", str(out_dir),
            extra_env=env,
        )
        self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
        z_calls = [json.loads(ln) for ln in zstd_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(z_calls, [["-dc", "--", str(out_dir / "plasma-fusion-full.db")]])
        verified = json.loads((out_dir / "verified.json").read_text(encoding="utf-8"))
        self.assertEqual(verified["set"], 101)

        zstd_log.unlink()
        res_dash = self._run(
            "verify-live",
            "--server", f"{self.base_url}/live-zstd",
            "--set", "101",
            "--repo-root", str(self.checkout),
            "--allow-local-url",
            "--out=-dash-zstd",
            extra_env=env,
            cwd=self.root,
        )
        self.assertEqual(res_dash.returncode, 0, res_dash.stderr + res_dash.stdout)
        z_dash_calls = [json.loads(ln) for ln in zstd_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(z_dash_calls, [["-dc", "--", "-dash-zstd/plasma-fusion-full.db"]])

        res_fail = self._run(
            "verify-live",
            "--server", f"{self.base_url}/live-zstd",
            "--set", "101",
            "--repo-root", str(self.checkout),
            "--allow-local-url",
            "--out", str(self.root / "out-zstd-fail"),
            extra_env={**env, "ZSTD_FAIL": "1"},
        )
        self._assert_rejected(res_fail, code=1, hint="decompress zstd")

    def test_post_status_payload_dedup_limits_and_partial_failure(self):
        t1 = f"{KWIN_REPO}@{SHA_KWIN}"
        t2 = f"{PF_REPO}@{SHA_PF}"
        t3 = f"{RECIPE_REPO}@{SHA_RECIPES}"
        call_log = self.gh_dir / "gh-calls.jsonl"

        # Stand-in gh must reject the incorrect GET listing endpoint for POST.
        bad_ep = subprocess.run(
            [str(self.bin_dir / "gh"), "api", "--method", "POST",
             f"repos/{KWIN_REPO}/commits/{SHA_KWIN}/statuses"],
            env={**os.environ, "GH_TEST_DIR": str(self.gh_dir)},
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(bad_ep.returncode, 0)
        call_log.unlink()

        res = self._run(
            "post-status",
            "--context", "full-profile/arch",
            "--state", "success",
            "--description", "set=103",
            "--target-url", "https://example.org/runs/1",
            "--target", t1,
            "--target", t2,
            "--target", t2,
            "--target", t3,
        )
        self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
        calls = [json.loads(line) for line in call_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(len(calls), 3)
        self.assertEqual(calls[0], [
            "api", "--method", "POST", f"repos/{KWIN_REPO}/statuses/{SHA_KWIN}",
            "-f", "state=success", "-f", "context=full-profile/arch",
            "-f", "description=set=103", "-f", "target_url=https://example.org/runs/1",
        ])
        self.assertEqual(calls[1][3], f"repos/{PF_REPO}/statuses/{SHA_PF}")
        self.assertEqual(calls[2][3], f"repos/{RECIPE_REPO}/statuses/{SHA_RECIPES}")

        call_log.unlink()
        desc_140 = "x" * 140
        target_with_qf = (
            "https://github.com/archledger/plasma-fusion/actions/runs/123/job/456"
            "?attempt=1#step:4:1"
        )
        res_fed = self._run(
            "post-status",
            "--context", "full-profile/fedora",
            "--state", "success",
            "--description", desc_140,
            "--target-url", target_with_qf,
            "--target", t1,
        )
        self.assertEqual(res_fed.returncode, 0, res_fed.stderr + res_fed.stdout)
        fed_calls = [
            json.loads(line) for line in call_log.read_text(encoding="utf-8").splitlines()
        ]
        self.assertEqual(len(fed_calls), 1)
        self.assertIn(f"target_url={target_with_qf}", fed_calls[0])

        call_log.unlink()
        invalid_invocations = [
            ["--context", "other/ctx", "--state", "success", "--target", t1],
            ["--context", "full-profile/fedora", "--state", "pending", "--target", t1],
            ["--context", "full-profile/fedora", "--state", "success",
             "--description", "x" * 141, "--target", t1],
            ["--context", "full-profile/arch", "--state", "success", "--target", t1],
            ["--context", "full-profile/arch", "--state", "success",
             "--description", "set=0", "--target", t1],
            ["--context", "full-profile/arch", "--state", "success",
             "--description", "set=103 extra", "--target", t1],
            ["--context", "full-profile/fedora", "--state", "success",
             "--target-url", "http://example.org/run", "--target", t1],
            ["--context", "full-profile/fedora", "--state", "success",
             "--target-url", "https://[bad", "--target", t1],
            ["--context", "full-profile/fedora", "--state", "success",
             "--target", f"{KWIN_REPO}@{'a' * 39}"],
            ["--context", "full-profile/fedora", "--state", "success",
             "--target", f"badrepo@{'a' * 40}"],
        ]
        for inv in invalid_invocations:
            with self.subTest(args=inv):
                bad_res = self._run("post-status", *inv)
                self._assert_rejected(bad_res, code=2)
        self.assertFalse(call_log.exists())

        res_part = self._run(
            "post-status",
            "--context", "full-profile/arch",
            "--state", "failure",
            "--description", "set=103",
            "--target", t1,
            "--target", t2,
            "--target", t3,
            extra_env={"GH_FAIL_STATUS_SHA": SHA_PF},
        )
        self._assert_rejected(res_part, code=1)
        combined = res_part.stdout + res_part.stderr
        self.assertIn(t1, combined)
        self.assertIn(t2, combined)
        self.assertIn(t3, combined)
        self.assertIn("succeeded", combined.lower())
        self.assertIn("failed", combined.lower())

        # Timeout on 2nd target records failure, still posts 3rd target, and prints summary.
        call_log.unlink()
        res_to = self._run_with_gh_timeout(
            0.1,
            "post-status",
            "--context", "full-profile/arch",
            "--state", "failure",
            "--description", "set=103",
            "--target", t1,
            "--target", t2,
            "--target", t3,
            extra_env={"GH_SLEEP_SHA": SHA_PF, "GH_SLEEP_SEC": "1.0"},
        )
        self._assert_rejected(res_to, code=1)
        to_calls = [json.loads(line) for line in call_log.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(len(to_calls), 3)
        self.assertIn(SHA_RECIPES, to_calls[2][3])
        self.assertIn("post-status: succeeded=", res_to.stderr)
        self.assertIn(t1, res_to.stderr)
        self.assertIn(t3, res_to.stderr)
        self.assertIn("failed=[", res_to.stderr)
        self.assertIn(t2, res_to.stderr)

    def test_verify_legacy_starting_set_for_update_lane(self):
        manifest = make_manifest(set_num=102, kind="rebuild", built_from="tag", target="extra")
        legacy = json.loads(json.dumps(manifest))
        del legacy["records"]["launcherentry"]
        legacy["packages"] = [
            p for p in legacy["packages"] if p["name"] != "plasma-fusion-launcherentry"
        ]
        self._populate_live("live-legacy", legacy)
        url = f"{self.base_url}/live-legacy"

        # Strict verification (target sets) rejects legacy 9-package sets without --allow-legacy.
        strict_res = self._run(
            "verify-live", "--server", url, "--db", "plasma-fusion-full",
            "--repo-root", str(self.checkout), "--allow-local-url",
            "--out", str(self.root / "out-legacy-strict"),
        )
        self._assert_rejected(strict_res, code=1, hint="launcherentry")

        # Mixed legacy records + 10-package list is rejected even with --allow-legacy.
        mixed = json.loads(json.dumps(manifest))
        del mixed["records"]["launcherentry"]
        self._populate_live("live-mixed", mixed)
        mixed_res = self._run(
            "verify-live", "--server", f"{self.base_url}/live-mixed", "--db", "plasma-fusion-full",
            "--repo-root", str(self.checkout), "--allow-local-url", "--allow-legacy",
            "--out", str(self.root / "out-legacy-mixed"),
        )
        self._assert_rejected(mixed_res, code=1, hint="plasma-fusion-launcherentry")

        # With --allow-legacy, starting-set verify-live and verify-installed both pass on 9 packages.
        out_legacy = self.root / "out-legacy-ok"
        live_ok = self._run(
            "verify-live", "--server", url, "--db", "plasma-fusion-full",
            "--repo-root", str(self.checkout), "--allow-local-url", "--allow-legacy",
            "--out", str(out_legacy),
        )
        self.assertEqual(live_ok.returncode, 0, live_ok.stdout + live_ok.stderr)

        gdir, plog, bpkgs = self._make_guest_dir(legacy, "plasma-fusion-full", url)
        inst_strict = self._run(
            "verify-installed", "--verified", str(out_legacy / "verified.json"),
            "--guest-dir", str(gdir), "--pacman-log", str(plog), "--before-pkgs", str(bpkgs),
        )
        self._assert_rejected(inst_strict, code=1, hint="launcherentry")

        inst_ok = self._run(
            "verify-installed", "--verified", str(out_legacy / "verified.json"),
            "--guest-dir", str(gdir), "--pacman-log", str(plog), "--before-pkgs", str(bpkgs),
            "--allow-legacy",
        )
        self.assertEqual(inst_ok.returncode, 0, inst_ok.stdout + inst_ok.stderr)


if __name__ == "__main__":
    unittest.main()
