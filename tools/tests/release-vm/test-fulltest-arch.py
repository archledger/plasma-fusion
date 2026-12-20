#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Stand-in VM tests for fulltest-arch.sh across all modes, status posting, and faults."""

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
LANE_SCRIPT = "fulltest-arch.sh"
ARCH_REPO = "archledger/plasma-fusion-full-arch"
KWIN_REPO = "archledger/kwin"
PF_REPO = "archledger/plasma-fusion"

SHA_KWIN = "1" * 40
SHA_PF = "2" * 40
SHA_RECIPES = "3" * 40
SHA_HEAD = "4" * 40
IMAGE_REF = "ghcr.io/archledger/arch-build@sha256:" + ("a" * 64)

STOCK_KWIN = "6.8.4-1"
FULL_ARCH_WARNING = (
    'If pacman -Syu asks "Remove plasma-fusion-full? [y/N]", '
    "answer no and wait for a matching set."
)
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
GLOBAL_SIGLEVEL = (
    "PackageRequired",
    "PackageTrustedOnly",
    "DatabaseOptional",
    "DatabaseTrustedOnly",
)
ARCH_REPO_ORDER = {
    "extra": ["core", "extra"],
    "testing": ["core-testing", "core", "extra-testing", "extra"],
    "kde-unstable": ["kde-unstable", "core-testing", "core", "extra-testing", "extra"],
}

BASE_PACMAN_CONF = """# Arch test VM pacman.conf
[options]
HoldPkg = pacman glibc
Architecture = auto
SigLevel = Required DatabaseOptional

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist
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
    kwin_deps = [
        f"{m}={qt}"
        for m in ("qt6-5compat", "qt6-base", "qt6-declarative", "qt6-svg", "qt6-tools")
    ]
    for dep in PLASMA_DEPS:
        kwin_deps.extend([f"{dep}>=6.8.0", f"{dep}<6.8.80"])
    deps: dict[str, list[str]] = {
        "kwin-fusion": kwin_deps,
        "plasma-fusion": ["plasma-workspace", "qt6-declarative"],
        "plasma-fusion-decoration": [f"plasma-fusion={pf_ver}", "kdecoration", f"qt6-base={qt}"],
        "plasma-fusion-settings": [
            f"plasma-fusion={pf_ver}",
            f"qt6-declarative={qt}",
            f"qt6-base={qt}",
        ],
        "plasma-fusion-navigation": [
            f"plasma-fusion={pf_ver}",
            f"qt6-declarative={qt}",
            f"qt6-base={qt}",
        ],
        "plasma-fusion-quicklook": [
            f"plasma-fusion={pf_ver}",
            f"qt6-declarative={qt}",
            f"qt6-multimedia={qt}",
            f"qt6-base={qt}",
        ],
        "plasma-fusion-copytext": [
            f"plasma-fusion={pf_ver}",
            f"qt6-declarative={qt}",
            f"qt6-base={qt}",
        ],
        "plasma-fusion-style": [f"plasma-fusion={pf_ver}", "breeze", f"qt6-base={qt}"],
        "plasma-fusion-launcherentry": [
            f"plasma-fusion={pf_ver}",
            f"qt6-declarative={qt}",
            f"qt6-base={qt}",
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
    set_num: int,
    kind: str = "candidate",
    target: str = "extra",
    built_from: str = "commit",
    signing: str = "repo",
    kwin_tag: str = "v6.8.4-pf1",
    pf_tag: str = "v0.9.1",
    recipes_commit: str = SHA_RECIPES,
    pf_commit: str = SHA_PF,
    kwin_commit: str = SHA_KWIN,
    run_id: int = 123456,
    approval: list[dict] | None = None,
) -> dict:
    pins, built_against = make_pins()
    kwin_pkgver = f"{kwin_tag[1:].replace('-pf', '.pf')}-{set_num}"
    pf_pkgver = f"{pf_tag[1:]}-{set_num}"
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
            "recipes": {"repo": PF_REPO, "commit": recipes_commit, "tag": None},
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


def build_repo_db(manifest: dict, depends_map: dict[str, list[str]]) -> bytes:
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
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
            if pkg["name"] in depends_map and depends_map[pkg["name"]]:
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
    return buf.getvalue()


def make_artifact_record(
    manifest: dict,
    set_bytes: bytes,
    db_bytes: bytes,
    db_name: str,
    db_sig_bytes: bytes,
    run_id: int = 123456,
) -> dict:
    signed_files = {
        f"{db_name}.db.sig": sha256_hex(db_sig_bytes),
        f"{db_name}.files": sha256_hex(b"files-db"),
        f"{db_name}.files.sig": sha256_hex(b"files-sig"),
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
        "pf_tag": manifest["sources"]["plasma_fusion"]["tag"],
        "recipes_commit": manifest["sources"]["recipes"]["commit"],
    }
    return {
        "artifact_id": 9991,
        "artifact_sha256": sha256_hex(b"artifact-zip-bytes"),
        "database_sha256": sha256_hex(db_bytes),
        "head_sha": SHA_HEAD,
        "inputs": inputs,
        "manifest_sha256": sha256_hex(set_bytes),
        "repository": ARCH_REPO,
        "run_attempt": 1,
        "run_id": run_id,
        "set": manifest["set"],
        "signed_files_sha256": signed_files,
    }


def _quiet_handler(directory: Path):
    class QuietHandler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(directory), **kwargs)

        def log_message(self, format, *args):
            pass

    return QuietHandler


class ThreadedHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True


STANDIN_GH = r"""#!/usr/bin/env python3
import json
import os
import re
import sys
from pathlib import Path

log_path = Path(os.environ["PF_VM_HOME"]) / "gh-calls.jsonl"
args = sys.argv[1:]
with log_path.open("a", encoding="utf-8") as fh:
    fh.write(json.dumps(args) + "\n")

if os.environ.get("GH_FAIL_ALL") == "1":
    sys.stderr.write("gh: simulated failure\n")
    sys.exit(1)

if len(args) >= 2 and args[0] == "api":
    endpoint = next((a for a in args[1:] if a.startswith("repos/")), None)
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
        if os.environ.get("GH_FAIL_STATUS") == "1" or (
            fail_sha and fail_sha in endpoint
        ):
            sys.stderr.write(f"gh: HTTP 422 failed for {endpoint}\n")
            sys.exit(1)
        sys.stdout.write('{"state": "ok"}\n')
        sys.exit(0)

sys.stderr.write(f"unexpected gh args: {args}\n")
sys.exit(1)
"""

STANDIN_KEYS = r"""#!/usr/bin/env python3
import sys
for step in sys.argv[2:]:
    if step.startswith("shot:"):
        with open(step[5:], "w", encoding="utf-8") as fh:
            fh.write("png")
"""

STANDIN_STAMP = r"""#!/usr/bin/env python3
import os
import shlex
import sys
from pathlib import Path

home = Path(os.environ["PF_VM_HOME"])
with (home / "calls").open("a", encoding="utf-8") as fh:
    fh.write("stamp " + " ".join(sys.argv[1:]) + "\n")

args = sys.argv[1:]
full_arch = False
arch_repo = ""
out_path = ""
i = 0
while i < len(args):
    a = args[i]
    if a == "--full-arch":
        full_arch = True
    elif a == "--full-arch-repo" and i + 1 < len(args):
        arch_repo = args[i + 1]
        i += 1
    elif a in ("--copr", "--ppa", "--deb", "--full-fedora", "--full-pin", "--full-repo"):
        i += 1
    elif not a.startswith("-"):
        out_path = a
    i += 1

if not full_arch or "=" not in arch_repo or not out_path:
    sys.stderr.write("stamp-installer.sh: missing --full-arch or --full-arch-repo\n")
    sys.exit(2)

template = (Path(__file__).resolve().parents[1] / "scripts/install.sh").read_text()
script = (
    "#!/bin/sh\n"
    "PF_VERSION='0.9.1'\n"
    f"export FIXTURE_LEGACY={int(template.startswith('# legacy installer'))}\n"
    "PF_FULL_ARCH='1'\n"
    f"PF_FULL_ARCH_REPO={shlex.quote(arch_repo)}\n"
    "export PF_FULL_ARCH_REPO\n"
    f"exec {shlex.quote(sys.executable)} "
    f"{shlex.quote(str(home / 'guest_installer.py'))} \"$@\"\n"
)
out = Path(out_path)
out.write_text(script, encoding="utf-8")
out.chmod(0o755)
"""

GUEST_PACMAN = r"""#!/usr/bin/env python3
import json
import os
import sys
from pathlib import Path

root = Path(os.environ["PF_GUEST_ROOT"])
state = json.loads((root / "state.json").read_text(encoding="utf-8"))
args = sys.argv[1:]

if args == ["-Qq", "kwin"]:
    print(state["kwin_provider"])
    sys.exit(0)
if args == ["-Q"]:
    for line in state["packages"]:
        print(line)
    sys.exit(0)
if args == ["-Qq"]:
    for line in state["packages"]:
        print(line.split()[0])
    sys.exit(0)
if args[:1] == ["-Qi"]:
    qi = state.get("qi_blocks", {})
    out = []
    rc = 0
    for name in args[1:]:
        if name in qi:
            out.append(qi[name])
        else:
            sys.stderr.write(f"error: package '{name}' was not found\n")
            rc = 1
    if out:
        print("\n\n".join(out))
    sys.exit(rc)
if args == ["-Sgq", "plasma"]:
    for gname in state["plasma_group"]:
        print(gname)
    sys.exit(0)
if args[:1] == ["-Si"]:
    print("\n\n".join(state["si_blocks"]))
    sys.exit(0)

sys.stderr.write(f"standin pacman: unexpected args {args}\n")
sys.exit(99)
"""

GUEST_PACMAN_CONF = r"""#!/usr/bin/env python3
import os
import sys
from pathlib import Path

GLOBAL_SIGLEVEL = [
    "PackageRequired",
    "PackageTrustedOnly",
    "DatabaseOptional",
    "DatabaseTrustedOnly",
]

args = sys.argv[1:]
conf_path = None
filtered = []
i = 0
while i < len(args):
    if args[i] == "--config" and i + 1 < len(args):
        conf_path = Path(args[i + 1])
        i += 2
        continue
    filtered.append(args[i])
    i += 1
if conf_path is None:
    conf_path = Path(os.environ["PF_PACMAN_CONF"])

sections = {}
order = []
cur = None
for raw in conf_path.read_text(encoding="utf-8").splitlines():
    line = raw.strip()
    if not line or line.startswith("#"):
        continue
    if line.startswith("[") and line.endswith("]"):
        cur = line[1:-1]
        if cur != "options" and cur not in sections:
            sections[cur] = {"Server": [], "SigLevel": []}
            order.append(cur)
        continue
    if cur and cur != "options" and "=" in line:
        k, _, v = line.partition("=")
        k = k.strip()
        v = v.strip()
        if k in ("Server", "SigLevel"):
            sections[cur][k].append(v)

if filtered == ["--repo-list"]:
    for name in order:
        print(name)
    sys.exit(0)
if len(filtered) == 2 and filtered[0].startswith("--repo="):
    repo = filtered[0].split("=", 1)[1]
    key = filtered[1]
    if repo not in sections:
        sys.stderr.write(f"error: repo '{repo}' not configured\n")
        sys.exit(1)
    for val in sections[repo].get(key, []):
        print(val)
    sys.exit(0)
if filtered == ["SigLevel"]:
    for item in GLOBAL_SIGLEVEL:
        print(item)
    sys.exit(0)

sys.stderr.write(f"standin pacman-conf: unexpected args {args}\n")
sys.exit(99)
"""

GUEST_SUDO = r"""#!/usr/bin/env python3
import os
import subprocess
import sys
from pathlib import Path

root = Path(os.environ["PF_GUEST_ROOT"])
args = sys.argv[1:]
if not args or args[0] != "-n":
    sys.stderr.write("standin sudo requires -n\n")
    sys.exit(1)
cmd = args[1:]
if len(cmd) >= 2 and cmd[0] == "cat":
    target = Path(cmd[-1])
    rec = root / "var/lib/plasma-fusion/full-restore.txt"
    secret = root / ".hidden-restore.txt"
    if target == rec and secret.is_file():
        sys.stdout.write(secret.read_text(encoding="utf-8"))
        sys.exit(0)
    if target.is_file():
        sys.stdout.write(target.read_text(encoding="utf-8"))
        sys.exit(0)
    sys.stderr.write(f"cat: {target}: No such file or directory\n")
    sys.exit(1)
if cmd and Path(cmd[0]).name == "python3":
    res = subprocess.run([sys.executable, *cmd[1:]])
    sys.exit(res.returncode)

sys.stderr.write(f"standin sudo: unexpected cmd {cmd}\n")
sys.exit(99)
"""

GUEST_INSTALLER = r"""#!/usr/bin/env python3
import json
import os
import shutil
import sys
from pathlib import Path

WARNING = (
    'If pacman -Syu asks "Remove plasma-fusion-full? [y/N]", '
    "answer no and wait for a matching set."
)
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
PLASMA_HELD_CONFLICTS = (
    "bluedevil",
    "plasma-nm",
    "plasma-pa",
    "print-manager",
    "spectacle",
)
PLASMA_EPOCHS = {"bluedevil": "1", "print-manager": "2"}

home = Path(os.environ["PF_VM_HOME"])
root = Path(os.environ["PF_GUEST_ROOT"])
fault = os.environ.get("FAULT", "none")
repo_spec = os.environ.get("PF_FULL_ARCH_REPO", "")
state_path = root / "state.json"
state = json.loads(state_path.read_text(encoding="utf-8"))
if "=" in repo_spec and not repo_spec.startswith("@"):
    section, server = repo_spec.split("=", 1)
else:
    rec_path = root / "var/lib/plasma-fusion/full-restore.txt"
    hidden_rec = root / ".hidden-restore.txt"
    rec_raw = (
        hidden_rec.read_text(encoding="utf-8")
        if hidden_rec.is_file()
        else (rec_path.read_text(encoding="utf-8") if rec_path.is_file() else "")
    )
    section = ""
    for line in rec_raw.splitlines():
        if line.startswith("section_name="):
            section = line.split("=", 1)[1].strip()
            break
    server = ""

with (home / "calls").open("a", encoding="utf-8") as fh:
    fh.write(f"installer {section}={server} " + " ".join(sys.argv[1:]) + "\n")

args = set(sys.argv[1:])
catalog = json.loads((home / "catalog.json").read_text(encoding="utf-8"))


def save_state():
    state_path.write_text(json.dumps(state, indent=2), encoding="utf-8")


def pkg_depends(kwin_ver, pf_ver, qt="6.12.1"):
    kwin_deps = [
        f"{m}={qt}"
        for m in ("qt6-5compat", "qt6-base", "qt6-declarative", "qt6-svg", "qt6-tools")
    ]
    for dep in PLASMA_DEPS:
        kwin_deps.extend([f"{dep}>=6.8.0", f"{dep}<6.8.80"])
    if fault == "bad-pin":
        kwin_deps = [d for d in kwin_deps if d != "libplasma<6.8.80"]
    deps = {
        "kwin-fusion": kwin_deps,
        "plasma-fusion": ["plasma-workspace", "qt6-declarative"],
        "plasma-fusion-decoration": [f"plasma-fusion={pf_ver}", "kdecoration", f"qt6-base={qt}"],
        "plasma-fusion-settings": [
            f"plasma-fusion={pf_ver}",
            f"qt6-declarative={qt}",
            f"qt6-base={qt}",
        ],
        "plasma-fusion-navigation": [
            f"plasma-fusion={pf_ver}",
            f"qt6-declarative={qt}",
            f"qt6-base={qt}",
        ],
        "plasma-fusion-quicklook": [
            f"plasma-fusion={pf_ver}",
            f"qt6-declarative={qt}",
            f"qt6-multimedia={qt}",
            f"qt6-base={qt}",
        ],
        "plasma-fusion-copytext": [
            f"plasma-fusion={pf_ver}",
            f"qt6-declarative={qt}",
            f"qt6-base={qt}",
        ],
        "plasma-fusion-style": [f"plasma-fusion={pf_ver}", "breeze", f"qt6-base={qt}"],
        "plasma-fusion-launcherentry": [
            f"plasma-fusion={pf_ver}",
            f"qt6-declarative={qt}",
            f"qt6-base={qt}",
        ],
    }
    full_deps = [f"kwin-fusion={kwin_ver}", *(f"{n}={pf_ver}" for n in SEVEN)]
    for name in PLASMA_HELD_DEPENDS:
        ep = PLASMA_EPOCHS.get(name, "")
        prefix = f"{ep}:" if ep else ""
        full_deps.extend([f"{name}>={prefix}6.8.0", f"{name}<{prefix}6.8.80"])
    deps["plasma-fusion-full"] = full_deps
    return deps


def ensure_section_first():
    conf = root / "etc/pacman.conf"
    raw = conf.read_text(encoding="utf-8")
    lines = raw.splitlines()
    target_hdr = f"[{section}]"
    if target_hdr in [ln.strip() for ln in lines]:
        return
    out = []
    inserted = False
    for ln in lines:
        s = ln.strip()
        if not inserted and s.startswith("[") and s.endswith("]") and s != "[options]":
            out.append(target_hdr)
            out.append(f"Server = {server}")
            out.append("")
            inserted = True
        out.append(ln)
    conf.write_text("\n".join(out) + "\n", encoding="utf-8")


def write_full_set(manifest, is_update=False):
    set_num = manifest["set"]
    kwin_ver = manifest["packages"][0]["version"]
    pf_ver = manifest["packages"][1]["version"]
    kwin_tag = manifest["sources"]["kwin"]["tag"]
    src = manifest["sources"]

    ensure_section_first()
    local_dir = root / "var/lib/pacman/local"
    local_dir.mkdir(parents=True, exist_ok=True)
    for d in list(local_dir.iterdir()):
        if d.is_dir() and (
            d.name.startswith("kwin-") or d.name.startswith("plasma-fusion")
        ):
            if not d.name.startswith("plasma-fusion-debug-"):
                shutil.rmtree(d)

    for pkg in manifest["packages"]:
        name = pkg["name"]
        ver = pkg["version"]
        pkg_dir = local_dir / f"{name}-{ver}"
        pkg_dir.mkdir(parents=True, exist_ok=True)
        if name == "kwin-fusion":
            s = dict(src["kwin"])
            if fault == "bad-xdata":
                s["commit"] = "9" * 40
            pkgtype = "pkg"
        elif name == "plasma-fusion-full":
            s = src["recipes"]
            pkgtype = "pkg"
        else:
            s = src["plasma_fusion"]
            pkgtype = "split"
        xdata_lines = [
            f"pkgtype={pkgtype}",
            f"source={s['repo']}@{s['commit']}",
            f"recipes={src['recipes']['commit']}",
            f"set={set_num}",
        ]
        blocks = [
            f"%NAME%\n{name}",
            f"%VERSION%\n{ver}",
            "%XDATA%\n" + "\n".join(xdata_lines),
            "%VALIDATION%\npgp",
        ]
        (pkg_dir / "desc").write_text("\n\n".join(blocks) + "\n", encoding="utf-8")

    # Remove AUR rebuild hook/script unless fault is injected.
    libalpm = root / "usr/share/libalpm"
    if fault == "leftover-hook":
        (libalpm / "hooks").mkdir(parents=True, exist_ok=True)
        (libalpm / "hooks/plasma-fusion-rebuild.hook").write_text(
            "[Trigger]\n", encoding="utf-8"
        )
    else:
        for p in (
            libalpm / "hooks/plasma-fusion-rebuild.hook",
            libalpm / "scripts/plasma-fusion-rebuild",
        ):
            if p.exists():
                p.unlink()

    pf_dir = root / "usr/share/plasma-fusion"
    pf_dir.mkdir(parents=True, exist_ok=True)
    (pf_dir / "full-profile").write_text(
        f"kwin={kwin_ver}\ntag={kwin_tag}\n", encoding="utf-8"
    )

    rec = root / "var/lib/plasma-fusion/full-restore.txt"
    rec.parent.mkdir(parents=True, exist_ok=True)
    if not is_update:
        kwin_rec = "6.8.4-10" if fault == "restore-kwin-prefix" else state["stock_kwin"]
        repo_fpr = state.get("repo_fpr", "")
        rec_text = (
            f"system=arch\nkwin={kwin_rec}\nkey=added\nsection=added\n"
            f"section_name={section}\nkey_fp={repo_fpr}\ncomplete=1\n"
        )
        if state.get("record_hidden") and fault != "record-readable":
            (root / ".hidden-restore.txt").write_text(rec_text, encoding="utf-8")
            rec.write_text(rec_text, encoding="utf-8")
            rec.chmod(0o000)
        else:
            rec.write_text(rec_text, encoding="utf-8")

    deps_map = pkg_depends(kwin_ver, pf_ver)
    if "launcherentry" not in manifest["records"]:
        deps_map["plasma-fusion-full"].remove(f"plasma-fusion-launcherentry={pf_ver}")
    qi_blocks = {}
    for pkg in manifest["packages"]:
        name = pkg["name"]
        lines = [
            f"Name            : {name}",
            f"Version         : {pkg['version']}",
            f"Architecture    : {pkg['arch']}",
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

    keep_pkgs = [
        ln
        for ln in state["packages"]
        if not ln.startswith(("kwin ", "kwin-fusion "))
        and (not ln.startswith("plasma-fusion") or ln.startswith("plasma-fusion-debug "))
    ]
    new_pkgs = [f"{p['name']} {p['version']}" for p in manifest["packages"]]
    state["packages"] = new_pkgs + keep_pkgs
    state["kwin_provider"] = "kwin" if fault == "stock-provider" else "kwin-fusion"
    state["installed"] = "full"
    state["active_set"] = set_num
    state["kwin_version"] = kwin_ver
    state["kwin_tag"] = kwin_tag
    state["fork_upstream"] = kwin_ver.split("-", 1)[0].split(".pf", 1)[0]
    state["repo_key_present"] = True
    state["user_theme"] = "fusion"
    state["setup_version"] = pf_ver.split("-", 1)[0]
    state["qi_blocks"] = qi_blocks
    save_state()

    plog = root / "var/log/pacman.log"
    plog.parent.mkdir(parents=True, exist_ok=True)
    log_lines = []
    if fault == "two-transactions":
        log_lines.extend([
            "[2026-12-14T10:05:00+0000] [ALPM] transaction started",
            f"[2026-12-14T10:05:01+0000] [ALPM] installed kwin-fusion ({kwin_ver})",
            "[2026-12-14T10:05:01+0000] [ALPM] transaction completed",
            "[2026-12-14T10:05:02+0000] [ALPM] transaction started",
        ])
        for n in SEVEN:
            log_lines.append(
                f"[2026-12-14T10:05:02+0000] [ALPM] upgraded {n} (0.9.1-1 -> {pf_ver})"
            )
        log_lines.append(
            f"[2026-12-14T10:05:02+0000] [ALPM] installed plasma-fusion-full ({pf_ver})"
        )
        log_lines.append("[2026-12-14T10:05:02+0000] [ALPM] transaction completed")
    else:
        log_lines.append("[2026-12-14T10:05:00+0000] [ALPM] transaction started")
        if is_update:
            log_lines.append(
                f"[2026-12-14T10:05:01+0000] [ALPM] upgraded kwin-fusion ({kwin_ver})"
            )
            for n in SEVEN:
                log_lines.append(
                    f"[2026-12-14T10:05:01+0000] [ALPM] upgraded {n} ({pf_ver})"
                )
            log_lines.append(
                f"[2026-12-14T10:05:02+0000] [ALPM] upgraded plasma-fusion-full ({pf_ver})"
            )
        else:
            log_lines.append(
                f"[2026-12-14T10:05:01+0000] [ALPM] removed kwin ({state['stock_kwin']})"
            )
            log_lines.append(
                f"[2026-12-14T10:05:01+0000] [ALPM] installed kwin-fusion ({kwin_ver})"
            )
            for n in SEVEN:
                if n not in qi_blocks:
                    continue
                log_lines.append(
                    f"[2026-12-14T10:05:01+0000] [ALPM] installed {n} ({pf_ver})"
                )
            log_lines.append(
                f"[2026-12-14T10:05:02+0000] [ALPM] installed plasma-fusion-full ({pf_ver})"
            )
        log_lines.append("[2026-12-14T10:05:02+0000] [ALPM] transaction completed")
    with plog.open("a", encoding="utf-8") as fh:
        fh.write("\n".join(log_lines) + "\n")


def remove_pacman_sections(sections_to_drop):
    conf = root / "etc/pacman.conf"
    lines = conf.read_text(encoding="utf-8").splitlines()
    out = []
    skip = False
    for raw in lines:
        s = raw.strip()
        if s.startswith("[") and s.endswith("]"):
            sec_name = s[1:-1]
            if sec_name in sections_to_drop:
                skip = True
                continue
            skip = False
        if not skip:
            out.append(raw)
    conf.write_text("\n".join(out).rstrip() + "\n", encoding="utf-8")


def clear_restore_record():
    rec = root / "var/lib/plasma-fusion/full-restore.txt"
    if rec.exists():
        rec.chmod(0o644)
        rec.unlink()
    hidden = root / ".hidden-restore.txt"
    if hidden.exists():
        hidden.unlink()


if "--full-restore" in args:
    sys.stderr.write("[plasma-fusion] Plan:\n")
    sys.stderr.write(
        "  Step 1: build stock AUR packages in clean chroot excluding "
        f"[{section}]\n"
    )
    sys.stderr.write(
        f"  Steps 2-4: run pf-arch-restore --mode restore excluding [{section}]\n"
    )
    sys.stderr.write(
        f"  Step 5: verify stock state, remove [{section}], key, full-restore.txt\n"
    )
    if "--dry-run" in args:
        if fault == "restore-dry-mutates":
            state["packages"].append("plasma-fusion-extra 1.0-1")
            save_state()
        if fault == "restore-dry-drops-key":
            state["repo_key_present"] = False
            save_state()
        sys.stderr.write("[plasma-fusion] Dry run: nothing was changed.\n")
        sys.exit(0)
    if not state.get("plasma_stopped"):
        sys.stderr.write("[plasma-fusion] Plasma must be stopped during Arch --full-restore.\n")
        sys.stderr.write("[plasma-fusion] Nothing was changed.\n")
        sys.exit(3)
    if os.environ.get("PF_FULL_ARCH") == "@PF_FULL_ARCH@":
        if os.environ.get("PLASMA_FUSION_DEV") != "1":
            sys.stderr.write("missing PLASMA_FUSION_DEV=1 for unstamped installer\n")
            sys.exit(3)
        aur_src = Path(os.environ.get("PLASMA_FUSION_DEV_AUR_SRC", ""))
        pb = aur_src / "PKGBUILD"
        if not pb.is_file() or "validpgpkeys=" in pb.read_text(encoding="utf-8"):
            sys.stderr.write(f"invalid staged PKGBUILD in {aur_src}\n")
            sys.exit(1)
        if not list(aur_src.glob("plasma-fusion-*.tar.gz")):
            sys.stderr.write(f"missing staged tarball in {aur_src}\n")
            sys.exit(1)
    if fault in ("restore-fails", "restore-bad-exit"):
        sys.stderr.write("[plasma-fusion] Arch --full-restore stopped (exit 1).\n")
        sys.exit(1)

    restored_kwin = os.environ.get("FAKE_RESTORED_KWIN") or state["stock_kwin"]
    restored_up = restored_kwin.split(":", 1)[-1].split("-", 1)[0]
    local_dir = root / "var/lib/pacman/local"
    local_dir.mkdir(parents=True, exist_ok=True)
    for d in list(local_dir.iterdir()):
        if not d.is_dir():
            continue
        if d.name.startswith("kwin-fusion-") and fault != "restore-keeps-kwin-fusion":
            shutil.rmtree(d)
        elif d.name.startswith("plasma-fusion-full-") and fault != "restore-keeps-full-meta":
            shutil.rmtree(d)
        elif d.name.startswith("plasma-fusion-") and not d.name.startswith(
            ("plasma-fusion-full-", "plasma-fusion-debug-")
        ):
            shutil.rmtree(d)
    (local_dir / f"kwin-{restored_kwin}").mkdir(parents=True, exist_ok=True)
    (local_dir / f"kwin-{restored_kwin}/desc").write_text(
        f"%NAME%\nkwin\n\n%VERSION%\n{restored_kwin}\n", encoding="utf-8"
    )

    if fault == "restore-zero-pkgrel":
        stock_pkg_ver = "0.9.1-0"
    elif fault == "restore-bad-pkgrel":
        stock_pkg_ver = "0.9.1-103"
    else:
        stock_pkg_ver = os.environ.get("FAKE_RESTORED_PF_VER") or "0.9.1-1"
    for name in SEVEN:
        pdir = local_dir / f"{name}-{stock_pkg_ver}"
        pdir.mkdir(parents=True, exist_ok=True)
        blocks = [f"%NAME%\n{name}", f"%VERSION%\n{stock_pkg_ver}"]
        if fault == "restore-keeps-xdata":
            blocks.append("%XDATA%\npkgtype=split\nset=103")
        (pdir / "desc").write_text("\n\n".join(blocks) + "\n", encoding="utf-8")

    keep_pkgs = [
        ln
        for ln in state["packages"]
        if not ln.startswith(("kwin ", "kwin-fusion ", "plasma-fusion-full "))
        and (not ln.startswith("plasma-fusion") or ln.startswith("plasma-fusion-debug "))
    ]
    if fault != "restore-keeps-kwin-fusion":
        keep_pkgs.insert(0, f"kwin {restored_kwin}")
    else:
        keep_pkgs.insert(0, f"kwin-fusion {state['kwin_version']}")
    if fault == "restore-keeps-full-meta":
        keep_pkgs.append("plasma-fusion-full 0.9.1-103")
    for name in SEVEN:
        keep_pkgs.append(f"{name} {stock_pkg_ver}")
    state["packages"] = keep_pkgs
    state["kwin_provider"] = (
        "kwin-fusion" if fault == "restore-keeps-kwin-fusion" else "kwin"
    )
    state["installed"] = "restored"
    state["restored_kwin"] = restored_kwin
    state["restored_stock_upstream"] = restored_up
    state["restored_pf_upstream"] = stock_pkg_ver.split(":", 1)[-1].split("-", 1)[0]

    libalpm = root / "usr/share/libalpm"
    if fault != "restore-missing-hook":
        (libalpm / "hooks").mkdir(parents=True, exist_ok=True)
        (libalpm / "scripts").mkdir(parents=True, exist_ok=True)
        (libalpm / "hooks/plasma-fusion-rebuild.hook").write_text("[Trigger]\n", encoding="utf-8")
        (libalpm / "scripts/plasma-fusion-rebuild").write_text("#!/bin/sh\n", encoding="utf-8")

    fp_file = root / "usr/share/plasma-fusion/full-profile"
    if fp_file.exists() and fault != "restore-keeps-full-profile":
        fp_file.unlink()

    nav_built = root / "usr/share/plasma-fusion/built-against/navigation"
    nav_built.parent.mkdir(parents=True, exist_ok=True)
    if fault != "restore-missing-nav-built":
        nav_ver = "6.0.0" if fault == "restore-wrong-nav-built" else restored_up
        nav_built.write_text(f"kwin={nav_ver}\n", encoding="utf-8")

    if fault != "restore-leaves-section":
        remove_pacman_sections({section})
    state["repo_key_present"] = fault == "restore-leaves-key"
    if fault != "restore-leaves-record":
        clear_restore_record()
    save_state()
    sys.exit(0)

if "uninstall" in args:
    if state.get("installed") == "full" and "--package-only" not in args:
        sys.stderr.write("[plasma-fusion] run plasma-fusion restore first, then --package-only\n")
        sys.exit(3)
    if not state.get("plasma_stopped"):
        sys.stderr.write("[plasma-fusion] Plasma must be stopped during Arch uninstall.\n")
        sys.exit(3)
    if fault in ("uninstall-fails", "uninstall-bad-exit"):
        sys.stderr.write("[plasma-fusion] Arch uninstall stopped (exit 1).\n")
        sys.exit(1)

    restored_kwin = state.get("restored_kwin") or state["stock_kwin"]
    local_dir = root / "var/lib/pacman/local"
    local_dir.mkdir(parents=True, exist_ok=True)
    for d in list(local_dir.iterdir()):
        if not d.is_dir():
            continue
        if d.name.startswith("kwin-fusion-") and fault != "uninstall-keeps-kwin-fusion":
            shutil.rmtree(d)
        elif d.name.startswith("plasma-fusion"):
            if fault == "uninstall-keeps-package" and d.name.startswith("plasma-fusion-settings-"):
                continue
            if fault == "uninstall-keeps-debug" and d.name.startswith("plasma-fusion-debug-"):
                continue
            shutil.rmtree(d)
    (local_dir / f"kwin-{restored_kwin}").mkdir(parents=True, exist_ok=True)
    (local_dir / f"kwin-{restored_kwin}/desc").write_text(
        f"%NAME%\nkwin\n\n%VERSION%\n{restored_kwin}\n", encoding="utf-8"
    )

    keep_pkgs = [
        ln
        for ln in state["packages"]
        if not ln.startswith(("kwin ", "kwin-fusion ", "plasma-fusion"))
    ]
    if fault == "uninstall-keeps-kwin-fusion":
        keep_pkgs.insert(0, f"kwin-fusion {state.get('kwin_version', '6.8.4.pf1-103')}")
    else:
        keep_pkgs.insert(0, f"kwin {restored_kwin}")
    if fault == "uninstall-keeps-package":
        keep_pkgs.append("plasma-fusion-settings 0.9.1-1")
    if fault == "uninstall-keeps-debug":
        keep_pkgs.append("plasma-fusion-debug 0.9.1-1")
    state["packages"] = keep_pkgs
    state["kwin_provider"] = (
        "kwin-fusion" if fault == "uninstall-keeps-kwin-fusion" else "kwin"
    )
    state["installed"] = "gone"

    fp_file = root / "usr/share/plasma-fusion/full-profile"
    if fp_file.exists() and fault != "uninstall-keeps-full-profile":
        fp_file.unlink()

    if fault != "uninstall-leaves-section" and section:
        remove_pacman_sections({section})
    if fault != "uninstall-leaves-key":
        state["repo_key_present"] = False
    if fault != "uninstall-leaves-record":
        clear_restore_record()
    save_state()
    sys.exit(0)

if "update" in args and "--dry-run" in args:
    if fault == "update-dry-changes":
        state["packages"].append("plasma-fusion-extra 1.0-1")
        save_state()
    sys.stderr.write("[plasma-fusion] Plan:\n")
    sys.stderr.write("  sudo pacman -Syu   (the full profile's repository moves the set)\n")
    sys.stderr.write(f"  note: {WARNING}\n")
    sys.stderr.write("  plasma-fusion update   (as you, in this session)\n")
    sys.stderr.write("[plasma-fusion] Dry run: nothing was changed.\n")
    sys.exit(0)

if "update" in args and "--yes" in args:
    key = f"{section}={server}"
    target_manifest = catalog[key]
    if state.get("active_set") == target_manifest["set"]:
        print(" there is nothing to do")
        sys.stderr.write(f"[plasma-fusion] {WARNING}\n")
        sys.stderr.write("[plasma-fusion] Done. Log out and back in once.\n")
        sys.exit(0)
    with open("/dev/tty", "r", encoding="utf-8") as tty:
        if fault == "pty-remove-prompt":
            sys.stdout.write(":: Remove plasma-fusion-full? [y/N] ")
            sys.stdout.flush()
            ans = tty.readline().strip()
            if ans.lower() != "y":
                sys.stderr.write("error: aborted by user\n")
                sys.exit(1)
        sys.stdout.write(f":: Replace kwin with {section}/kwin-fusion? [Y/n] ")
        sys.stdout.flush()
        ans1 = tty.readline().strip()
        if ans1.lower() not in ("", "y"):
            sys.exit(1)
        sys.stdout.write(":: Proceed with installation? [Y/n] ")
        sys.stdout.flush()
        ans2 = tty.readline().strip()
        if ans2.lower() not in ("", "y"):
            sys.exit(1)
    if fault == "midrun-replace" and "midrun_alt" in catalog:
        target_manifest = catalog["midrun_alt"]
    write_full_set(target_manifest, is_update=True)
    sys.stderr.write(f"[plasma-fusion] {WARNING}\n")
    sys.stderr.write("[plasma-fusion] Done. Log out and back in once.\n")
    sys.exit(0)

if "--full" in args and "--dry-run" in args:
    if fault == "dry-changes":
        state["packages"].append("plasma-fusion-extra 1.0-1")
        save_state()
    sys.stderr.write("[plasma-fusion] Plan:\n")
    sys.stderr.write("  sudo tee /var/lib/plasma-fusion/full-restore.txt\n")
    sys.stderr.write(
        f"  [{section}] with Server = {server} before the first repository\n"
    )
    sys.stderr.write("  sudo pacman -Syu --noconfirm plasma-fusion-full\n")
    sys.stderr.write(f"  note: {WARNING}\n")
    sys.stderr.write("[plasma-fusion] Dry run: nothing was changed.\n")
    sys.exit(0)

if "--full" in args and "--yes" in args:
    if fault == "install-mirror-fail":
        sys.stderr.write("error: failed retrieving file from mirror\n")
        sys.exit(1)
    key = f"{section}={server}"
    manifest = catalog[key]
    if "launcherentry" not in manifest["records"] and os.environ.get("FIXTURE_LEGACY") != "1":
        sys.exit("starting installer expected plasma-fusion-launcherentry")
    if fault == "midrun-replace" and "midrun_alt" in catalog and not state.get("installed_start"):
        manifest = catalog["midrun_alt"]
    write_full_set(manifest, is_update=False)
    state["installed_start"] = True
    save_state()
    sys.stderr.write(f"[plasma-fusion] {WARNING}\n")
    sys.stderr.write("[plasma-fusion] Done. Log out and back in once.\n")
    sys.exit(0)

sys.stderr.write(f"guest_installer: unexpected args {sys.argv[1:]}\n")
sys.exit(2)
"""

STANDIN_VM = r"""#!/usr/bin/env python3
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

home = Path(os.environ["PF_VM_HOME"])
root = Path(os.environ["PF_GUEST_ROOT"])
guest_home = home / "guest-home"
guest_home.mkdir(parents=True, exist_ok=True)
fault = os.environ.get("FAULT", "none")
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

cmd = sys.argv[1]
name = sys.argv[2]
rest = sys.argv[3:]

with (home / "calls").open("a", encoding="utf-8") as fh:
    fh.write(f"{cmd}\n")

if cmd == "start":
    run_disk = home / "vms" / name / "run.qcow2"
    run_disk.parent.mkdir(parents=True, exist_ok=True)
    run_disk.write_text("overlay", encoding="utf-8")
    sys.exit(0)

if cmd == "wait":
    sys.exit(1 if fault == "wait" else 0)

if cmd in ("stop", "shot"):
    sys.exit(0)

if cmd != "ssh":
    sys.exit(2)

ssh_str = " ".join(rest)
state_path = root / "state.json"
state = json.loads(state_path.read_text(encoding="utf-8"))


def save_state():
    state_path.write_text(json.dumps(state, indent=2), encoding="utf-8")


def bump(key):
    val = int(state.get(key, 0)) + 1
    state[key] = val
    save_state()
    return val


def guest_env():
    env = dict(os.environ)
    env["PF_GUEST_ROOT"] = str(root)
    env["PF_PACMAN_CONF"] = str(root / "etc/pacman.conf")
    env["PATH"] = f"{home / 'guest-bin'}:{os.environ['PATH']}"
    return env


if ssh_str.startswith("cat >~/"):
    fname = ssh_str.split("cat >~/", 1)[1].strip()
    dest = guest_home / fname
    dest.write_bytes(sys.stdin.buffer.read())
    dest.chmod(0o755)
    sys.exit(0)

if ssh_str == "cat /etc/pacman.conf":
    sys.stdout.write((root / "etc/pacman.conf").read_text(encoding="utf-8"))
    sys.exit(0)

if ssh_str == "pacman -Q":
    for pkg_line in state["packages"]:
        print(pkg_line)
    sys.exit(0)

if "sudo -n python3 -" in ssh_str:
    _ = sys.stdin.read()
    if fault == "crash-collector-fail":
        sys.stderr.write("crash-count: coredumpctl unavailable\n")
        sys.exit(1)
    n = bump("crash_calls")
    print(1 if (fault == "crash" and n == 1) else 0)
    sys.exit(0)

if "pgrep -u pf -x plasmashell >/dev/null && pgrep -u pf -x kwin_wayland >/dev/null" in ssh_str:
    if state.get("plasma_stopped"):
        sys.exit(1)
    if fault == "no-desktop-after-restore" and state.get("installed") == "restored":
        sys.exit(1)
    if fault == "no-desktop-after-uninstall" and state.get("installed") == "gone":
        sys.exit(1)
    sys.exit(0)

if "pgrep -u pf -x plasmashell | head -n 1" in ssh_str and state.get("plasma_stopped"):
    print("no plasmashell")
    sys.exit(97)

if "full-arch-guest.sh pty-update" in ssh_str:
    m = re.search(r"pty-update\s+(\S+)", ssh_str)
    target = guest_home / Path(m.group(1)).name
    res = subprocess.run(
        ["bash", str(guest_home / "full-arch-guest.sh"), "pty-update", str(target)],
        env=guest_env(),
    )
    sys.exit(res.returncode)

if "full-arch-guest.sh" in ssh_str:
    idx = ssh_str.find("full-arch-guest.sh")
    tail = shlex.split(ssh_str[idx:])
    sub = tail[1]
    if sub == "switch-repo":
        with (home / "calls").open("a", encoding="utf-8") as fh:
            fh.write(f"ssh-switch-repo {ssh_str}\n")
    script = str(guest_home / "full-arch-guest.sh")
    if sub == "configure-repos":
        args = ["bash", script, "configure-repos", tail[2], str(root / "etc/pacman.conf")]
    elif sub == "switch-repo":
        args = [
            "bash", script, "switch-repo",
            tail[2], tail[3], tail[4], tail[5], str(root / "etc/pacman.conf"),
        ]
    elif sub == "snapshot":
        if fault == "snapshot-fails" and bump("snap_n") == 2:
            sys.stderr.write("snapshot collector failed\n")
            sys.exit(1)
        args = ["bash", script, "snapshot", tail[2], str(root / "var/lib/pacman")]
    elif sub == "pacman-log-lines":
        args = ["bash", script, "pacman-log-lines", str(root / "var/log/pacman.log")]
    elif sub == "pacman-log-since":
        args = ["bash", script, "pacman-log-since", tail[2], str(root / "var/log/pacman.log")]
    elif sub == "stop-plasma":
        with (home / "calls").open("a", encoding="utf-8") as fh:
            fh.write("stop-plasma\n")
        if fault == "stop-plasma-fails":
            sys.stderr.write("full-arch-guest.sh: Plasma processes did not exit within 30s\n")
            sys.exit(1)
        state["plasma_stopped"] = True
        state["running"] = "stopped"
        save_state()
        sys.exit(0)
    elif sub == "start-plasma":
        with (home / "calls").open("a", encoding="utf-8") as fh:
            fh.write("start-plasma\n")
        if fault == "start-plasma-fails":
            sys.stderr.write("full-arch-guest.sh: failed to start getty@tty1.service\n")
            sys.exit(1)
        state["plasma_stopped"] = False
        state["running"] = "fork" if state.get("installed") == "full" else "stock"
        save_state()
        sys.exit(0)
    else:
        sys.stderr.write(f"unexpected full-arch-guest subcommand: {tail}\n")
        sys.exit(2)
    res = subprocess.run(args, env=guest_env())
    sys.exit(res.returncode)

if "install.sh" in ssh_str or "install-start.sh" in ssh_str or "install-dev.sh" in ssh_str:
    for line in ssh_str.splitlines():
        s = line.strip()
        if s.startswith("sh ~/") or s.startswith("env "):
            tokens = shlex.split(s)
            if "install-stock.sh" in s:
                break
            sh_idx = next(
                (
                    i
                    for i, t in enumerate(tokens)
                    if t.endswith(("install.sh", "install-start.sh", "install-dev.sh"))
                ),
                None,
            )
            if sh_idx is not None:
                script_name = Path(tokens[sh_idx]).name
                proc_env = guest_env()
                if tokens[0] == "env":
                    for tok in tokens[1:sh_idx]:
                        if "=" in tok:
                            k, v = tok.split("=", 1)
                            proc_env[k] = v.replace("$HOME", str(guest_home))
                if script_name == "install-dev.sh":
                    with (home / "calls").open("a", encoding="utf-8") as fh:
                        fh.write(f"dev-restore {s}\n")
                elif (
                    script_name == "install.sh"
                    and "--yes" in tokens
                    and ("--full-restore" in tokens or "uninstall" in tokens)
                ):
                    with (home / "calls").open("a", encoding="utf-8") as fh:
                        fh.write(f"stamped-step7 {s}\n")
                res = subprocess.run(
                    ["sh", str(guest_home / script_name), *tokens[sh_idx + 1 :]],
                    env=proc_env,
                )
                sys.exit(res.returncode)

if "curl -fsSL -o ~/install.sh" in ssh_str or "curl -fsS -o ~/install.sh" in ssh_str:
    m_url = re.search(r"-o\s+~/install\.sh\s+(\S+)", ssh_str)
    if m_url:
        with (home / "calls").open("a", encoding="utf-8") as fh:
            fh.write(f"fetch-installer {m_url.group(1)}\n")
    (guest_home / "install.sh").write_text("#!/bin/sh\nPF_VERSION='0.9.1'\n", encoding="utf-8")
    sys.exit(0)

if 'grep -m 1 "^PF_VERSION=" ~/install.sh' in ssh_str:
    print("PF_VERSION='0.9.1'")
    sys.exit(0)

if "command -v yay" in ssh_str:
    print("/usr/bin/yay")
    sys.exit(0)

if "mkdir -p ~/aur" in ssh_str:
    aur_dir = guest_home / "aur"
    if "rm -rf ~/aur" in ssh_str:
        shutil.rmtree(aur_dir, ignore_errors=True)
    aur_dir.mkdir(parents=True, exist_ok=True)
    (aur_dir / "PKGBUILD").write_text(
        "pkgbase=plasma-fusion\npkgname=(plasma-fusion)\npkgver=0.9.1\npkgrel=1\n"
        'source=("plasma-fusion-0.9.1.tar.gz")\n',
        encoding="utf-8",
    )
    (aur_dir / "plasma-fusion-0.9.1.tar.gz").write_bytes(b"tarball")
    with (home / "calls").open("a", encoding="utf-8") as fh:
        fh.write(f"aur-stage {ssh_str}\n")
        if "pacman " in ssh_str:
            fh.write(f"aur-host-pacman {ssh_str}\n")
    if "command -v debugedit" in ssh_str:
        print("/usr/bin/debugedit\n/usr/bin/fakeroot")
    sys.exit(0)

if "test -s ~/install.sh && mv ~/install.sh" in ssh_str:
    src_f = guest_home / "install.sh"
    if not src_f.is_file():
        sys.exit(1)
    dst = guest_home / ssh_str.split("mv ~/install.sh ~/", 1)[1].strip()
    shutil.move(src_f, dst)
    sys.exit(0)

if "install-stock.sh --yes" in ssh_str:
    for line in ssh_str.splitlines():
        s = line.strip()
        if "install-stock.sh --yes" in s:
            with (home / "calls").open("a", encoding="utf-8") as fh:
                fh.write(f"stock-install {s}\n")
            break
    state["installed"] = "stock-aur"
    state["kwin_provider"] = "kwin"
    state["user_theme"] = "fusion"
    state["packages"] = [
        p for p in state["packages"] if not p.startswith("plasma-fusion")
    ]
    for pkg in SEVEN:
        state["packages"].append(f"{pkg} 0.9.1-1")
    state["packages"].append("plasma-fusion-debug 0.9.1-1")
    save_state()
    libalpm = root / "usr/share/libalpm"
    (libalpm / "hooks").mkdir(parents=True, exist_ok=True)
    (libalpm / "scripts").mkdir(parents=True, exist_ok=True)
    (libalpm / "hooks/plasma-fusion-rebuild.hook").write_text("[Trigger]\n", encoding="utf-8")
    (libalpm / "scripts/plasma-fusion-rebuild").write_text("#!/bin/sh\n", encoding="utf-8")
    sys.exit(0)

if "sudo install -d -m 0700 /var/lib/plasma-fusion" in ssh_str:
    (root / "var/lib/plasma-fusion").mkdir(parents=True, exist_ok=True)
    state["record_hidden"] = True
    save_state()
    sys.exit(0)

if "cat /var/lib/plasma-fusion/full-restore.txt" in ssh_str:
    rec = root / "var/lib/plasma-fusion/full-restore.txt"
    hidden = state.get("record_hidden") and fault != "record-readable"
    if rec.is_file() and not hidden and os.access(rec, os.R_OK):
        print("readable")
    else:
        print("hidden")
    sys.exit(0)

if "cat /usr/share/plasma-fusion/built-against/navigation" in ssh_str:
    nav_f = root / "usr/share/plasma-fusion/built-against/navigation"
    if nav_f.is_file():
        sys.stdout.write(nav_f.read_text(encoding="utf-8"))
    sys.exit(0)

if "setup-version" in ssh_str:
    if fault == "missing-setup-version":
        sys.exit(1)
    print(state.get("setup_version", "0.9.1"))
    sys.exit(0)

if "--list-keys" in ssh_str:
    if fault == "sudo-key-check-fails":
        sys.stderr.write("sudo: a password is required\n")
        sys.exit(1)
    print("present" if state.get("repo_key_present") else "absent")
    sys.exit(0)

if "test -e /var/lib/plasma-fusion/full-restore.txt" in ssh_str:
    if fault == "sudo-record-check-fails":
        sys.stderr.write("sudo: a password is required\n")
        sys.exit(1)
    rec = root / "var/lib/plasma-fusion/full-restore.txt"
    print("present" if rec.exists() else "absent")
    sys.exit(0)

if "test ! -e /var/lib/plasma-fusion/full-restore.txt" in ssh_str:
    rec = root / "var/lib/plasma-fusion/full-restore.txt"
    sys.exit(0 if not rec.exists() else 1)

if "plasma-fusion restore" in ssh_str:
    with (home / "calls").open("a", encoding="utf-8") as fh:
        fh.write("user-restore\n")
    if fault == "user-restore-fails":
        sys.stderr.write("fusion-restore: simulated failure\n")
        sys.exit(1)
    if fault != "theme-kept":
        state["user_theme"] = "previous"
        save_state()
    sys.exit(0)

if "plasma-fusion update" in ssh_str:
    with (home / "calls").open("a", encoding="utf-8") as fh:
        fh.write("plasma-fusion-update\n")
    state["post_restore_updated"] = True
    state["setup_version"] = state.get("restored_pf_upstream", state.get("setup_version", "0.9.1"))
    save_state()
    sys.exit(0)

if "plasma-fusion status" in ssh_str:
    inst = state.get("installed", "stock")
    run = state.get("running", "stock")
    kver = state.get("kwin_version", "")
    ktag = state.get("kwin_tag", "")
    print("Plasma Fusion 0.9.1 (/usr/share/plasma-fusion)")
    if inst == "full":
        print(f"  profile: full (the maintained KWin fork, pinned at {kver}, fork tag {ktag})")
        if not (fault == "missing-full-arch-warning" and run == "fork"):
            print(f"  note: {os.environ.get('PF_ARCH_WARN', '')}")
    else:
        print("  profile: stock (the distribution's KWin)")
        if inst == "restored" and fault == "restored-full-arch-warning":
            print(f"  note: {os.environ.get('PF_ARCH_WARN', '')}")
    if run == "fork" or (inst == "restored" and fault == "restored-fork-cap"):
        print("  the running KWin's capabilities:")
        print("    thumbnail source lifecycle: version 1")
        print("    offscreen opacity: version 1")
        print("    transient tiling (dynamic tiling): yes")
        if fault == "aur-rebuild-hint":
            print(
                "  note: the decoration part was built against 6.8.3, "
                "the installed KDecoration is 6.8.4: update or rebuild that package"
            )
        if fault == "unexpected-note":
            print("  note: run 'plasma-fusion update' to apply this version's settings")
    else:
        print(
            "  the running KWin's capabilities: none of the fork's "
            "(every feature uses its stock fallback)"
        )
        if inst == "full":
            print(
                "  note: the full profile is installed and the running KWin "
                "advertises none of its capabilities:"
            )
            print(
                "        log out and in (the session still runs the KWin from "
                "before the profile)"
            )
        elif inst == "restored" and fault == "restored-nav-rebuild-note":
            print(
                "  note: the navigation part was built against 6.8.4, "
                "KWin is 6.8.5: update or rebuild that package"
            )
        elif inst == "restored" and not state.get("post_restore_updated") and (
            state.get("setup_version") != state.get("restored_pf_upstream")
            or fault == "restored-preupdate-note"
        ):
            print("  note: run 'plasma-fusion update' to apply this version's settings")
        elif inst == "restored" and fault == "restored-updated-note":
            print("  note: run 'plasma-fusion update' to apply this version's settings")
    print("Plasma Fusion login check")
    fork_up = state.get("fork_upstream", "")
    stock_up = state.get("restored_stock_upstream", "")
    if fault == "safe-mode" and run == "fork":
        print("  switched off: the navigation part (why: kwin 6.8.4 -> 6.8.3)")
    elif (
        inst == "restored"
        and fork_up
        and stock_up
        and fork_up != stock_up
        and not state.get("post_restore_updated")
    ):
        if fault == "restored-no-safe-mode":
            print("  switched off: nothing")
        elif fault == "restored-wrong-nav-row":
            print("  switched off:")
            print("    navigation\tupdate\tkey\tkwinrc\tPlugins\totherKey\t=true\t=false\t-")
        else:
            print("  switched off:")
            print(
                "    navigation\tupdate\tkey\tkwinrc\tPlugins\t"
                "plasmafusion_navigationEnabled\t=true\t=false\t-"
            )
    elif inst == "restored" and fault == "restored-safe-mode":
        print("  switched off:")
        print(
            "    navigation\tupdate\tkey\tkwinrc\tPlugins\t"
            "plasmafusion_navigationEnabled\t=true\t=false\t-"
        )
    else:
        print("  switched off: nothing")
    print("  last runs:")
    print("    2026-12-14T10:15:00+0000 login: theme=org.plasmafusion.dark.desktop")
    sys.exit(0)

if "org.kde.Shutdown logout" in ssh_str:
    state["running"] = "fork" if state.get("installed") == "full" else "stock"
    save_state()
    sys.exit(0)

if "tty1_session" in ssh_str:
    print(bump("session_n"))
    sys.exit(0)

if "is-active plasma-ksplash.service" in ssh_str:
    print("inactive")
    sys.exit(0)

if "kreadconfig6" in ssh_str and "LookAndFeelPackage" in ssh_str:
    if fault == "kreadconfig-start-fails" and state.get("installed") == "stock":
        sys.stderr.write("kreadconfig6: simulated failure\n")
        sys.exit(1)
    if state.get("user_theme") == "fusion" or (
        fault == "theme-kept" and state.get("installed") == "gone"
    ):
        print("org.plasmafusion.dark.desktop")
    elif fault == "wrong-theme" and state.get("installed") == "gone":
        print("org.kde.breezedark.desktop")
    else:
        print("org.kde.breeze.desktop")
    sys.exit(0)

if "LookAndFeelPackage" in ssh_str:
    if state.get("user_theme") == "fusion" or (
        fault == "theme-kept" and state.get("installed") == "gone"
    ):
        print("LookAndFeelPackage=org.plasmafusion.dark.desktop")
    elif fault == "wrong-theme" and state.get("installed") == "gone":
        print("LookAndFeelPackage=org.kde.breezedark.desktop")
    else:
        print("LookAndFeelPackage=org.kde.breeze.desktop")
    sys.exit(0)

if "full-guest.sh navigation" in ssh_str:
    if fault == "restored-nav-enabled":
        print("enabled=true loaded=false")
    elif fault == "restored-nav-loaded":
        print("enabled=false loaded=true")
    else:
        print("enabled=false loaded=false")
    sys.exit(0)

if "full-guest.sh kwinlog" in ssh_str:
    if state.get("running") == "fork":
        if fault == "nav-idle":
            print(
                "plasmafusion-navigation: compositor lacks offscreen opacity "
                "capability version 1; the effect stays idle"
            )
        else:
            print("plasmafusion-navigation: gesture lock on")
            print("plasmafusion-navigation: gesture lock off")
    else:
        if fault == "stock-nav-runs":
            print("plasmafusion-navigation: gesture lock on")
            print("plasmafusion-navigation: gesture lock off")
        else:
            print(
                "plasmafusion-navigation: compositor lacks offscreen opacity "
                "capability version 1; the effect stays idle"
            )
    sys.exit(0)

if "full-guest.sh active" in ssh_str:
    n = bump("active_n")
    if fault == "switcher-stuck" or n % 2 == 1:
        print("org.kde.konsole")
    else:
        print("systemsettings")
    sys.exit(0)

if "plasmafusion-placement: tiling" in ssh_str:
    if state.get("running") == "fork":
        if fault != "tiler-missing":
            print("plasmafusion-placement: tiling: on (2 stack window(s))")
        print("plasmafusion-placement: tiling: off")
    else:
        if fault == "stock-tiler-not-refused":
            print("plasmafusion-placement: tiling: on (2 stack window(s))")
            print("plasmafusion-placement: tiling: off")
        else:
            print(
                "plasmafusion-placement: tiling: the native facade is not available; "
                "the tiler needs the fork"
            )
    sys.exit(0)

if "kde-baloo.service" in ssh_str:
    print("applied (kde-baloo.service)")
    sys.exit(0)

if "date +%s" in ssh_str:
    print("100")
    sys.exit(0)

sys.exit(0)
"""


class FulltestArchTest(unittest.TestCase):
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
        cls.repo_fpr = cls._gen_key("Arch Repo Key <arch@example.invalid>")
        cls.other_fpr = cls._gen_key("Other Key <other@example.invalid>")
        cls.repo_pub = cls._gpg("--armor", "--export", cls.repo_fpr)

    @classmethod
    def _gpg(cls, *args: str, stdin: bytes | None = None) -> bytes:
        return subprocess.run(
            ["gpg", "--batch", "--no-options", *args],
            input=stdin,
            env=cls.gpg_env,
            capture_output=True,
            check=True,
            timeout=15,
        ).stdout

    @classmethod
    def _gen_key(cls, uid: str) -> str:
        before = {
            r.split(":")[9]
            for r in cls._gpg("--with-colons", "--list-keys").decode().splitlines()
            if r.startswith("fpr:")
        }
        cls._gpg("--passphrase", "", "--quick-gen-key", uid, "ed25519", "sign", "never")
        after = {
            r.split(":")[9]
            for r in cls._gpg("--with-colons", "--list-keys").decode().splitlines()
            if r.startswith("fpr:")
        }
        return list(after - before)[0]

    @classmethod
    def _detach_sign(cls, data: bytes, fpr: str) -> bytes:
        return cls._gpg("--local-user", fpr, "--detach-sign", stdin=data)

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.serve_dir = self.home / "serve"
        self.serve_dir.mkdir()
        self.httpd = ThreadedHTTPServer(("127.0.0.1", 0), _quiet_handler(self.serve_dir))
        self.addCleanup(self.httpd.shutdown)
        self.addCleanup(self.httpd.server_close)
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()
        self.base_url = f"http://127.0.0.1:{self.httpd.server_address[1]}"
        self.catalog: dict[str, dict] = {}
        self._build_checkout()

    def _build_checkout(self):
        repo = self.home / "repo"
        rvm = repo / "tools/tests/release-vm"
        rvm.mkdir(parents=True)
        for name in (
            "fulltest-arch.sh",
            "full-common.sh",
            "full-guest.sh",
            "full-arch-guest.sh",
            "full-lane-tool.py",
            "lane-env.sh",
            "crash-count.py",
        ):
            src = HERE / name
            if src.is_file():
                shutil.copy2(src, rvm / name)
        (rvm / "vm.sh").write_text(
            "#!/bin/bash\nexec python3 \"$PF_VM_HOME/vm_impl.py\" \"$@\"\n",
            encoding="utf-8",
        )
        (rvm / "vm.sh").chmod(0o755)
        (self.home / "vm_impl.py").write_text(STANDIN_VM, encoding="utf-8")
        (rvm / "vm-keys.py").write_text(STANDIN_KEYS, encoding="utf-8")
        (rvm / "vm-keys.py").chmod(0o755)

        (repo / "VERSION").write_text("0.9.1\n", encoding="utf-8")
        (repo / "scripts").mkdir(parents=True)
        dev_inst = repo / "scripts/install.sh"
        dev_inst.write_text(
            "#!/bin/sh\n"
            "PF_VERSION='@PF_VERSION@'\n"
            "PF_FULL_ARCH='@PF_FULL_ARCH@'\n"
            "PF_FULL_ARCH_REPO='@PF_FULL_ARCH_REPO@'\n"
            "export PF_VERSION PF_FULL_ARCH PF_FULL_ARCH_REPO\n"
            f"exec {shlex.quote(sys.executable)} "
            f"{shlex.quote(str(self.home / 'guest_installer.py'))} \"$@\"\n",
            encoding="utf-8",
        )
        dev_inst.chmod(0o755)
        (repo / "packaging").mkdir(parents=True)
        stamp = repo / "packaging/stamp-installer.sh"
        stamp.write_text(STANDIN_STAMP, encoding="utf-8")
        stamp.chmod(0o755)

        (repo / ".github").mkdir(parents=True)
        (repo / ".github/arch-repo-signing-key.asc").write_bytes(self.repo_pub)
        (repo / "docs").mkdir(parents=True)
        (repo / "docs/RELEASING.md").write_text(
            f"# Releasing\n\nArch repository key: `{self.repo_fpr}`\n",
            encoding="utf-8",
        )

        bin_dir = self.home / "bin"
        bin_dir.mkdir()
        for name, body in (
            ("gh", STANDIN_GH),
            ("sleep", "#!/bin/sh\nexit 0\n"),
        ):
            p = bin_dir / name
            p.write_text(body, encoding="utf-8")
            p.chmod(0o755)

        gbin = self.home / "guest-bin"
        gbin.mkdir()
        for name, body in (
            ("pacman", GUEST_PACMAN),
            ("pacman-conf", GUEST_PACMAN_CONF),
            ("sudo", GUEST_SUDO),
        ):
            p = gbin / name
            p.write_text(body, encoding="utf-8")
            p.chmod(0o755)

        (self.home / "guest_installer.py").write_text(GUEST_INSTALLER, encoding="utf-8")

    def _reset_guest_root(self, stock_kwin: str = STOCK_KWIN):
        groot = self.home / "guest-root"
        if groot.exists():
            shutil.rmtree(groot)
        (groot / "etc").mkdir(parents=True)
        (groot / "etc/pacman.conf").write_text(BASE_PACMAN_CONF, encoding="utf-8")
        local_dir = groot / "var/lib/pacman/local"
        local_dir.mkdir(parents=True)
        (local_dir / f"kwin-{stock_kwin}").mkdir()
        (local_dir / f"kwin-{stock_kwin}/desc").write_text(
            f"%NAME%\nkwin\n\n%VERSION%\n{stock_kwin}\n", encoding="utf-8"
        )
        gate = groot / "usr/share/plasma-fusion/tools/device/gate/plasma-fusion-gate.sh"
        gate.parent.mkdir(parents=True)
        gate.write_text(
            'declare -A DB_PACKAGES=(\n'
            f'  [pacman]="{" ".join(["kwin", *PLASMA_WATCHED, "qt6-base", "qt6-declarative"])}"\n'
            ')\n',
            encoding="utf-8",
        )
        (groot / "var/log").mkdir(parents=True)
        (groot / "var/log/pacman.log").write_text(
            "[2026-12-14T09:00:00+0000] [ALPM] transaction started\n"
            "[2026-12-14T09:00:01+0000] [ALPM] transaction completed\n",
            encoding="utf-8",
        )

        group_names = sorted([*PLASMA_HELD_DEPENDS, *PLASMA_HELD_CONFLICTS, "kwin"])
        si_blocks = [
            "Repository      : extra-testing\n"
            "Name            : bluedevil\n"
            "Version         : 1:6.8.4-2"
        ]
        for gname in group_names:
            ep = PLASMA_EPOCHS.get(gname, "")
            prefix = f"{ep}:" if ep else ""
            si_blocks.append(
                f"Repository      : extra\nName            : {gname}\n"
                f"Version         : {prefix}6.8.4-1"
            )
        pkg_list = [f"kwin {stock_kwin}"]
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
        state = {
            "kwin_provider": "kwin",
            "stock_kwin": stock_kwin,
            "packages": pkg_list,
            "plasma_group": group_names,
            "si_blocks": si_blocks,
            "installed": "stock",
            "running": "stock",
            "record_hidden": False,
            "plasma_stopped": False,
            "user_theme": "previous",
            "repo_key_present": False,
            "repo_fpr": self.repo_fpr,
        }
        (groot / "state.json").write_text(json.dumps(state, indent=2), encoding="utf-8")
        return groot

    def _serve_candidate(
        self,
        subpath: str,
        manifest: dict,
        db_name: str,
        signer_fpr: str | None = None,
        alias_manifest: dict | None = None,
    ) -> str:
        fpr = signer_fpr or self.repo_fpr
        sdir = self.serve_dir / subpath
        if sdir.exists():
            shutil.rmtree(sdir)
        sdir.mkdir(parents=True)
        set_num = manifest["set"]
        set_bytes = (json.dumps(manifest, indent=2) + "\n").encode("utf-8")
        deps = pkg_depends_map(
            manifest["packages"][0]["version"], manifest["packages"][1]["version"]
        )
        db_bytes = build_repo_db(manifest, deps)
        db_sig = self._detach_sign(db_bytes, fpr)
        rec = make_artifact_record(manifest, set_bytes, db_bytes, db_name, db_sig)
        rec_bytes = (json.dumps(rec, indent=2, sort_keys=True) + "\n").encode("utf-8")
        rec_sig = self._detach_sign(rec_bytes, fpr)

        if alias_manifest is not None:
            alias_deps = pkg_depends_map(
                alias_manifest["packages"][0]["version"],
                alias_manifest["packages"][1]["version"],
            )
            alias_db = build_repo_db(alias_manifest, alias_deps)
            alias_sig = self._detach_sign(alias_db, fpr)
            (sdir / f"current-{db_name}.json").write_bytes(
                (json.dumps(alias_manifest, indent=2) + "\n").encode("utf-8")
            )
            (sdir / f"{db_name}.db").write_bytes(alias_db)
            (sdir / f"{db_name}.db.sig").write_bytes(alias_sig)
        else:
            (sdir / f"current-{db_name}.json").write_bytes(set_bytes)
            (sdir / f"{db_name}.db").write_bytes(db_bytes)
            (sdir / f"{db_name}.db.sig").write_bytes(db_sig)

        (sdir / f"set-{set_num}.json").write_bytes(set_bytes)
        (sdir / f"set-{set_num}.db").write_bytes(db_bytes)
        (sdir / f"artifact-{set_num}.json").write_bytes(rec_bytes)
        (sdir / f"artifact-{set_num}.json.sig").write_bytes(rec_sig)

        url = f"{self.base_url}/{subpath}"
        self.catalog[f"{db_name}={url}"] = manifest
        return url

    def _serve_live(
        self,
        subpath: str,
        manifest: dict,
        db_name: str = "plasma-fusion-full",
        signer_fpr: str | None = None,
    ) -> str:
        fpr = signer_fpr or self.repo_fpr
        sdir = self.serve_dir / subpath
        if sdir.exists():
            shutil.rmtree(sdir)
        sdir.mkdir(parents=True)
        set_bytes = (json.dumps(manifest, indent=2) + "\n").encode("utf-8")
        deps = pkg_depends_map(
            manifest["packages"][0]["version"], manifest["packages"][1]["version"]
        )
        db_bytes = build_repo_db(manifest, deps)
        db_sig = self._detach_sign(db_bytes, fpr)
        (sdir / "set.json").write_bytes(set_bytes)
        (sdir / f"{db_name}.db").write_bytes(db_bytes)
        (sdir / f"{db_name}.db.sig").write_bytes(db_sig)
        url = f"{self.base_url}/{subpath}"
        self.catalog[f"{db_name}={url}"] = manifest
        return url

    @staticmethod
    def _build_no_gh_bin(
        dest: Path, search_dirs: tuple[str, ...] = ("/usr/bin", "/bin")
    ) -> Path:
        shutil.rmtree(dest, ignore_errors=True)
        dest.mkdir(parents=True)
        for sys_dir in search_dirs:
            sdir = Path(sys_dir)
            if not sdir.is_dir():
                continue
            for entry in sdir.iterdir():
                if entry.name == "gh":
                    continue
                target = dest / entry.name
                if not target.exists() and not target.is_symlink():
                    target.symlink_to(entry)
        return dest

    def _run_lane(
        self,
        args: list[str],
        fault: str = "none",
        env_extra: dict[str, str] | None = None,
        allow_local_url: bool = True,
        include_gh: bool = True,
        fallback_dirs: tuple[str, ...] = ("/usr/bin", "/bin"),
    ):
        stock_kwin = (env_extra or {}).get("FAKE_STOCK_KWIN", STOCK_KWIN)
        groot = self._reset_guest_root(stock_kwin=stock_kwin)
        for artifact in ("calls", "gh-calls.jsonl"):
            p = self.home / artifact
            if p.exists():
                p.unlink()
        for stale_dir in ("results", "vms/arch", "guest-home"):
            shutil.rmtree(self.home / stale_dir, ignore_errors=True)
        (self.home / "vms/arch").mkdir(parents=True, exist_ok=True)
        (self.home / "catalog.json").write_text(
            json.dumps(self.catalog, indent=2), encoding="utf-8"
        )
        if not include_gh:
            gh_bin = self.home / "bin/gh"
            if gh_bin.exists():
                gh_bin.unlink()
            no_gh_bin = self._build_no_gh_bin(self.home / "no-gh-bin", fallback_dirs)
            path_val = f"{self.home / 'bin'}:{no_gh_bin}"
        else:
            gh_bin = self.home / "bin/gh"
            if not gh_bin.exists():
                gh_bin.write_text(STANDIN_GH, encoding="utf-8")
                gh_bin.chmod(0o755)
            path_val = f"{self.home / 'bin'}:{os.environ['PATH']}"

        isolated_keys = {
            "PF_ALLOW_LOCAL_URL",
            "PF_FULL_ARCH_REPO",
            "PF_POST_STATUS",
            "PF_PUBLIC",
            "PF_FULL_REPO",
            "FAULT",
        }
        env = {
            k: v
            for k, v in os.environ.items()
            if k not in isolated_keys and not k.startswith(("PF_STATUS_", "FAKE_", "GH_"))
        }
        env.update({
            "PF_VM_HOME": str(self.home),
            "PF_GUEST_ROOT": str(groot),
            "PF_ARCH_WARN": FULL_ARCH_WARNING,
            "FAULT": fault,
            "PATH": path_val,
        })
        if allow_local_url:
            env["PF_ALLOW_LOCAL_URL"] = "1"
        else:
            env.pop("PF_ALLOW_LOCAL_URL", None)
        if env_extra:
            env.update(env_extra)

        script = self.home / "repo/tools/tests/release-vm" / LANE_SCRIPT
        res = subprocess.run(
            ["bash", str(script), *args],
            capture_output=True,
            text=True,
            env=env,
            timeout=60,
        )
        calls_f = self.home / "calls"
        self.calls = calls_f.read_text(encoding="utf-8").splitlines() if calls_f.is_file() else []
        gh_f = self.home / "gh-calls.jsonl"
        self.gh_calls = (
            [json.loads(ln) for ln in gh_f.read_text(encoding="utf-8").splitlines()]
            if gh_f.is_file()
            else []
        )
        self.run_qcow2 = (self.home / "vms/arch/run.qcow2").exists()
        self.preserved = list((self.home / "vms/arch").glob("failed-arch-full-run-*.qcow2"))
        return res

    def _status_posts(self):
        return [
            c for c in self.gh_calls if any(isinstance(a, str) and "/statuses" in a for a in c)
        ]

    def _assert_overlay_preserved(self, res):
        self.assertNotEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertIn("stop", self.calls)
        self.assertFalse(self.run_qcow2)
        self.assertEqual(len(self.preserved), 1, self.preserved)

    def test_fresh_extra_testing_and_kde_unstable(self):
        cases = (
            ("extra", "plasma-fusion-full-candidates", 103),
            ("testing", "plasma-fusion-full-candidates", 104),
            ("kde-unstable", "plasma-fusion-full-beta", 105),
        )
        for target, db_name, set_num in cases:
            with self.subTest(target=target):
                m = make_manifest(set_num=set_num, target=target)
                url = self._serve_candidate(f"cand-{set_num}", m, db_name)
                res = self._run_lane([
                    "arch", "fresh", "--db", db_name, "--set", str(set_num), "--server", url,
                ])
                self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
                self.assertNotIn("FAIL", res.stdout)
                self.assertIn("done arch (Arch full profile, fresh)", res.stdout)
                self.assertFalse(self.run_qcow2)
                self.assertFalse(self.preserved)
                self.assertEqual(self.gh_calls, [])

                pol = json.loads(
                    (self.home / "results/arch-arch-full/12-snap/policy.json").read_text()
                )
                self.assertEqual(pol["repo_list"], [db_name, *ARCH_REPO_ORDER[target]])
                rest_pol = json.loads(
                    (self.home / "results/arch-arch-full/32-snap/policy.json").read_text()
                )
                self.assertEqual(rest_pol["repo_list"], ARCH_REPO_ORDER[target])
                un_pol = json.loads(
                    (self.home / "results/arch-arch-full/52-snap/policy.json").read_text()
                )
                self.assertEqual(un_pol["repo_list"], ARCH_REPO_ORDER[target])
                self.assertIn("ok   all 8 plasma-fusion packages are stock", res.stdout)
                self.assertIn("ok   AUR rebuild hook restored", res.stdout)
                self.assertIn("ok   built-against/navigation matches restored stock kwin", res.stdout)
                self.assertIn("ok   navigation: the effect stays idle and says why", res.stdout)
                self.assertIn("ok   the tiler: refused, it needs the fork", res.stdout)
                self.assertIn("ok   no plasma-fusion packages after uninstall", res.stdout)
                self.assertIn("ok   the previous desktop is back", res.stdout)
                self.assertEqual(self.calls.count("stop-plasma"), 2, self.calls)
                self.assertEqual(self.calls.count("start-plasma"), 2, self.calls)
                self.assertIn("user-restore", self.calls)
                self.assertEqual([c for c in self.calls if c.startswith("dev-restore ")], [])
                stamped_calls = [c for c in self.calls if c.startswith("stamped-step7 ")]
                self.assertEqual(len(stamped_calls), 2, self.calls)
                self.assertIn("--full-restore --yes", stamped_calls[0])
                self.assertIn("uninstall --package-only --yes", stamped_calls[1])
                self.assertTrue(
                    any(
                        c.startswith("stamp ")
                        and "--full-arch" in c
                        and f"--full-arch-repo {db_name}={url}" in c
                        for c in self.calls
                    ),
                    self.calls,
                )

    def test_fresh_aur_channel_local_stages_without_host_pacman(self):
        m = make_manifest(set_num=103, target="extra")
        url = self._serve_candidate("cand-local-fresh", m, "plasma-fusion-full-candidates")
        res = self._run_lane([
            "arch", "fresh",
            "--db", "plasma-fusion-full-candidates",
            "--set", "103",
            "--server", url,
            "--aur-channel", "local",
        ])
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertNotIn("FAIL", res.stdout)
        self.assertIn("done arch (Arch full profile, fresh)", res.stdout)
        self.assertFalse(self.preserved)

        aur_stages = [c for c in self.calls if c.startswith("aur-stage ")]
        self.assertEqual(len(aur_stages), 1, self.calls)
        self.assertIn("rm -rf ~/aur && mkdir -p ~/aur", aur_stages[0])
        self.assertIn("http://10.0.2.2:8088/arch/PKGBUILD", aur_stages[0])
        self.assertIn("plasma-fusion-[0-9]", aur_stages[0])
        self.assertIn("http://10.0.2.2:8088/arch/$t", aur_stages[0])
        self.assertIn('sed -i -e "s|^source=.*|source=(\\"$t\\")|" -e "/^validpgpkeys=/d" PKGBUILD', aur_stages[0])
        self.assertEqual([c for c in self.calls if c.startswith("aur-host-pacman ")], [], self.calls)
        dev_restores = [c for c in self.calls if c.startswith("dev-restore ")]
        self.assertEqual(len(dev_restores), 1, self.calls)
        self.assertIn("PLASMA_FUSION_DEV=1", dev_restores[0])
        self.assertIn("PLASMA_FUSION_DEV_VERSION=0.9.1", dev_restores[0])
        self.assertIn("PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur", dev_restores[0])
        self.assertIn("--full-restore --yes", dev_restores[0])

        stamped_calls = [c for c in self.calls if c.startswith("stamped-step7 ")]
        self.assertEqual(len(stamped_calls), 1, self.calls)
        self.assertIn("uninstall --package-only --yes", stamped_calls[0])

    def test_fresh_differing_stock_kwin_upstream_triggers_safe_mode_then_update(self):
        m = make_manifest(set_num=103, target="extra", kwin_tag="v6.8.4-pf1")
        url = self._serve_candidate("cand-diff-kwin", m, "plasma-fusion-full-candidates")
        res = self._run_lane(
            ["arch", "fresh", "--server", url],
            env_extra={"FAKE_RESTORED_KWIN": "6.8.5-1"},
        )
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertNotIn("FAIL", res.stdout)
        self.assertIn("done arch (Arch full profile, fresh)", res.stdout)
        self.assertIn("ok   safe mode active before plasma-fusion update", res.stdout)
        self.assertIn("ok   navigation after the restore", res.stdout)
        self.assertIn("ok   the login check switched nothing off", res.stdout)
        self.assertIn("ok   navigation: the effect stays idle and says why", res.stdout)
        self.assertIn("plasma-fusion-update", self.calls)

        nav_built = (self.home / "results/arch-arch-full/32-nav-built.txt").read_text()
        self.assertEqual(nav_built.strip(), "kwin=6.8.5")
        first_status = (self.home / "results/arch-arch-full/41-status.log").read_text()
        self.assertIn("profile: stock", first_status)
        self.assertIn("  switched off:\n", first_status)
        updated_status = (self.home / "results/arch-arch-full/41-status-updated.log").read_text()
        self.assertIn("  switched off: nothing", updated_status)

        # Even when fork_up != restored_up, an update note is rejected when setup_version matches
        # the installed plasma-fusion version.
        res_unexp_note = self._run_lane(
            ["arch", "fresh", "--server", url, "--post-status"],
            fault="restored-preupdate-note",
            env_extra={"FAKE_RESTORED_KWIN": "6.8.5-1"},
        )
        self._assert_overlay_preserved(res_unexp_note)
        self.assertIn("FAIL status after restore: no note lines", res_unexp_note.stdout)

        # Navigation check faults during differing-upstream safe mode fail and post failure.
        for nav_fault, want_fail in (
            ("restored-wrong-nav-row", "FAIL safe mode active before plasma-fusion update"),
            ("restored-nav-enabled", "FAIL navigation after the restore"),
            ("restored-nav-loaded", "FAIL navigation after the restore"),
            ("restored-no-safe-mode", "FAIL safe mode active before plasma-fusion update"),
        ):
            with self.subTest(nav_fault=nav_fault):
                res_nf = self._run_lane(
                    ["arch", "fresh", "--server", url, "--post-status"],
                    fault=nav_fault,
                    env_extra={"FAKE_RESTORED_KWIN": "6.8.5-1"},
                )
                self._assert_overlay_preserved(res_nf)
                self.assertIn(want_fail, res_nf.stdout)
                posts = self._status_posts()
                self.assertEqual(len(posts), 3, posts)
                self.assertTrue(all("state=failure" in p for p in posts), posts)

        # When setup-version != restored plasma-fusion upstream (even with fork_up == restored_up),
        # the pre-update note is allowed, plasma-fusion update runs, and the note disappears.
        res_skew_ok = self._run_lane(
            ["arch", "fresh", "--server", url],
            env_extra={"FAKE_RESTORED_PF_VER": "0.9.0-1"},
        )
        self.assertEqual(res_skew_ok.returncode, 0, res_skew_ok.stdout + res_skew_ok.stderr)
        self.assertNotIn("FAIL", res_skew_ok.stdout)
        self.assertIn("plasma-fusion-update", self.calls)
        self.assertIn(
            "note: run 'plasma-fusion update' to apply this version's settings",
            (self.home / "results/arch-arch-full/41-status.log").read_text(),
        )
        self.assertNotIn(
            "run 'plasma-fusion update'",
            (self.home / "results/arch-arch-full/41-status-updated.log").read_text(),
        )

        # Same version skew, but note persists after plasma-fusion update -> fails & posts failure.
        res_note_bad = self._run_lane(
            ["arch", "fresh", "--server", url, "--post-status"],
            fault="restored-updated-note",
            env_extra={"FAKE_RESTORED_PF_VER": "0.9.0-1"},
        )
        self._assert_overlay_preserved(res_note_bad)
        self.assertIn("FAIL status after restore: no note lines", res_note_bad.stdout)

    def test_switch_stays_on_extra_for_aur_handles_debug_and_hides_record(self):
        m = make_manifest(set_num=104, target="testing")
        url = self._serve_candidate("cand-switch", m, "plasma-fusion-full-candidates")
        res = self._run_lane([
            "arch", "switch",
            "--db", "plasma-fusion-full-candidates",
            "--set", "104",
            "--server", url,
            "--aur-channel", "public",
        ])
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertNotIn("FAIL", res.stdout)
        self.assertIn("done arch (Arch full profile, switch)", res.stdout)
        self.assertIn("ok   restore record is hidden from user: hidden", res.stdout)
        self.assertFalse(self.preserved)

        # Stock AUR ran on [extra] while target install ran on [testing].
        stock_pol = json.loads(
            (self.home / "results/arch-arch-full-switch/06-snap/policy.json").read_text()
        )
        self.assertEqual(stock_pol["repo_list"], ["core", "extra"])
        full_pol = json.loads(
            (self.home / "results/arch-arch-full-switch/12-snap/policy.json").read_text()
        )
        self.assertEqual(
            full_pol["repo_list"],
            ["plasma-fusion-full-candidates", *ARCH_REPO_ORDER["testing"]],
        )
        # plasma-fusion-debug remained installed and exempted; AUR hook removed.
        pkgs = (self.home / "results/arch-arch-full-switch/12-snap/packages.txt").read_text()
        self.assertIn("plasma-fusion-debug 0.9.1-1", pkgs)
        reb = (self.home / "results/arch-arch-full-switch/12-snap/rebuild-files.txt").read_text()
        self.assertEqual(reb.strip(), "")

        # Verify public switch fetched from GitHub without PLASMA_FUSION_DEV_AUR_SRC.
        pub_fetches = [c for c in self.calls if c.startswith("fetch-installer ")]
        self.assertEqual(
            pub_fetches,
            [
                "fetch-installer "
                "https://github.com/archledger/plasma-fusion/releases/latest/download/install.sh"
            ],
        )
        pub_installs = [c for c in self.calls if c.startswith("stock-install ")]
        self.assertEqual(len(pub_installs), 1, self.calls)
        self.assertNotIn("PLASMA_FUSION_DEV_AUR_SRC", pub_installs[0])
        self.assertIn("ok   no plasma-fusion packages after uninstall", res.stdout)
        self.assertIn("ok   the previous desktop is back", res.stdout)
        self.assertEqual(self.calls.count("stop-plasma"), 1, self.calls)
        self.assertEqual(self.calls.count("start-plasma"), 1, self.calls)
        self.assertIn("user-restore", self.calls)
        stamped_calls = [c for c in self.calls if c.startswith("stamped-step7 ")]
        self.assertEqual(len(stamped_calls), 1, self.calls)
        self.assertIn("uninstall --package-only --yes", stamped_calls[0])

        # --aur-channel local fetches from 10.0.2.2:8088 with PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur.
        res_local = self._run_lane([
            "arch", "switch",
            "--db", "plasma-fusion-full-candidates",
            "--set", "104",
            "--server", url,
            "--aur-channel", "local",
        ])
        self.assertEqual(res_local.returncode, 0, res_local.stdout + res_local.stderr)
        loc_fetches = [c for c in self.calls if c.startswith("fetch-installer ")]
        self.assertEqual(loc_fetches, ["fetch-installer http://10.0.2.2:8088/install.sh"])
        loc_installs = [c for c in self.calls if c.startswith("stock-install ")]
        self.assertEqual(len(loc_installs), 1, self.calls)
        self.assertIn("PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur", loc_installs[0])
        self.assertEqual(self.calls.count("stop-plasma"), 1, self.calls)
        self.assertEqual(self.calls.count("start-plasma"), 1, self.calls)
        un_pkgs = (self.home / "results/arch-arch-full-switch/52-snap/packages.txt").read_text()
        self.assertNotIn("plasma-fusion", un_pkgs)
        self.assertNotIn("kwin-fusion", un_pkgs)

    def test_lane_env_public_aur_uses_pacman_syu_and_propagates_failure(self):
        lane_env = HERE / "lane-env.sh"
        script = f"""
set -u
name=arch
lane=aur
C=/nonexistent
HERE={str(HERE)!r}
PF_PUBLIC=1
log() {{ :; }}
vm() {{
  printf '%s\\n' "$*" >> "$VM_LOG"
  if [ "$1" = ssh ] && [ "$2" = arch ]; then
    case $3 in
      *'grep -m 1'*) printf 'PF_VERSION=0.9.1\\n'; return 0 ;;
      *'command -v yay'*) [ "${{FAIL_YAY:-0}}" = 0 ] && return 0 || return 1 ;;
    esac
  fi
  return 0
}}
. {str(lane_env)!r}
lane_installer
"""
        vm_log = self.home / "lane-env-vm.log"
        res_ok = subprocess.run(
            ["bash", "-c", script],
            env={"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "VM_LOG": str(vm_log)},
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(res_ok.returncode, 0, res_ok.stderr)
        logged = vm_log.read_text(encoding="utf-8")
        self.assertIn("sudo pacman -Syu --needed --noconfirm base-devel git", logged)
        self.assertNotIn("sudo pacman -S --needed", logged)

        vm_log_fail = self.home / "lane-env-vm-fail.log"
        res_fail = subprocess.run(
            ["bash", "-c", script],
            env={
                "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
                "VM_LOG": str(vm_log_fail),
                "FAIL_YAY": "1",
            },
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertNotEqual(
            res_fail.returncode,
            0,
            "lane_installer must propagate yay setup failure",
        )

    def test_update_bootstraps_the_legacy_roster_only_for_the_starting_set(self):
        old = make_manifest(set_num=110, pf_tag="v0.11.0")
        del old["records"]["launcherentry"]
        old["packages"] = [p for p in old["packages"] if p["name"] != "plasma-fusion-launcherentry"]
        source = self._serve_candidate("old", old, "plasma-fusion-full-candidates")
        new = make_manifest(set_num=112, pf_tag="v0.12.0")
        target = self._serve_candidate("new", new, "plasma-fusion-full-candidates")
        args = ["arch", "update", "--from-repo", f"plasma-fusion-full-candidates={source}",
                "--from-set", "110", "--set", "112", "--server", target]
        git = self.home / "bin/git"
        git.write_text(f"""#!/bin/sh
[ "$GIT_NO_LAZY_FETCH" = 1 ] || exit 1
case "$3 $4 $5" in
  "merge-base --is-ancestor {SHA_PF}") test "$FAKE_NO_HISTORY" != 1 ;;
  "rev-parse --verify refs/tags/v0.11.0^{{commit}}") echo "${{FAKE_TAG:-{SHA_HEAD}}}" ;;
  "show {SHA_PF}:VERSION ") echo "${{FAKE_VERSION:-0.11.0}}" ;;
  "show {SHA_PF}:scripts/install.sh ") echo '# legacy installer' ;;
  "show {SHA_PF}:packaging/"*) exit 0 ;;
  *) exit 1 ;;
esac
""")
        git.chmod(0o755)
        (self.home / "repo/packaging/version.sh").write_text("#!/bin/sh\n")
        res = self._run_lane(args)
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        out = self.home / "results/arch-arch-full-update"
        self.assertNotIn("plasma-fusion-launcherentry", (out / "06-snap/packages.txt").read_text())
        self.assertIn("plasma-fusion-launcherentry 0.12.0-112", (out / "12-snap/packages.txt").read_text())

        # A live database signs the packages but does not bind the manifest's source commit.
        old["approval"] = [{
            "repo": KWIN_REPO, "commit": SHA_KWIN, "context": "full-profile/arch",
            "state": "success", "description": "set=110", "target_url": None,
            "created_at": "2026-12-14T09:00:00Z",
        }]
        live = self._serve_live("old-live", old)
        live_args = [*args[:3], f"plasma-fusion-full={live}", *args[4:]]
        mismatch = self._run_lane(live_args)
        self.assertEqual(mismatch.returncode, 2, mismatch.stdout + mismatch.stderr)
        self.assertIn("local release tag", mismatch.stderr)
        self.assertFalse(out.exists())

        matching = self._run_lane(live_args, env_extra={"FAKE_TAG": SHA_PF})
        self.assertEqual(matching.returncode, 0, matching.stdout + matching.stderr)

        wrong_version = self._run_lane(args, env_extra={"FAKE_VERSION": "0.12.0"})
        self.assertEqual(wrong_version.returncode, 2, wrong_version.stdout + wrong_version.stderr)
        self.assertIn("legacy installer version", wrong_version.stderr)
        self.assertFalse(out.exists())

        denied = self._run_lane(args, env_extra={"FAKE_NO_HISTORY": "1"})
        self.assertEqual(denied.returncode, 2, denied.stdout + denied.stderr)
        self.assertIn("legacy installer source", denied.stderr)
        self.assertFalse(out.exists())

    def test_update_from_promoted_testing_live_and_from_candidate_override(self):
        live_approval = [{
            "repo": KWIN_REPO,
            "commit": SHA_KWIN,
            "context": "full-profile/arch",
            "state": "success",
            "description": "set=101",
            "target_url": None,
            "created_at": "2026-12-14T09:00:00Z",
        }]
        m_live = make_manifest(
            set_num=101, target="testing", kwin_tag="v6.8.4-pf1", approval=live_approval
        )
        live_url = self._serve_live("live-101", m_live, db_name="plasma-fusion-full")
        m_cand = make_manifest(set_num=104, target="testing", kwin_tag="v6.8.4-pf2")
        cand_url = self._serve_candidate(
            "cand-104", m_cand, "plasma-fusion-full-candidates"
        )

        res = self._run_lane([
            "arch", "update",
            "--from-repo", f"plasma-fusion-full={live_url}",
            "--db", "plasma-fusion-full-candidates",
            "--set", "104",
            "--server", cand_url,
        ])
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertNotIn("FAIL", res.stdout)
        self.assertIn("done arch (Arch full profile, update)", res.stdout)
        self.assertFalse(self.preserved)

        # Live starting baseline ran on [extra] even though promoted target was testing.
        start_pol = json.loads(
            (self.home / "results/arch-arch-full-update/06-snap/policy.json").read_text()
        )
        self.assertEqual(
            start_pol["repo_list"], ["plasma-fusion-full", *ARCH_REPO_ORDER["extra"]]
        )
        # switch-repo moved leading section + Arch repos to target testing without pkg change.
        sw_pol = json.loads(
            (self.home / "results/arch-arch-full-update/07-snap/policy.json").read_text()
        )
        self.assertEqual(
            sw_pol["repo_list"],
            ["plasma-fusion-full-candidates", *ARCH_REPO_ORDER["testing"]],
        )
        final_pol = json.loads(
            (self.home / "results/arch-arch-full-update/12-snap/policy.json").read_text()
        )
        self.assertEqual(
            final_pol["repo_list"],
            ["plasma-fusion-full-candidates", *ARCH_REPO_ORDER["testing"]],
        )
        un_pol = json.loads(
            (self.home / "results/arch-arch-full-update/52-snap/policy.json").read_text()
        )
        self.assertEqual(un_pol["repo_list"], ARCH_REPO_ORDER["testing"])
        self.assertEqual(self.calls.count("stop-plasma"), 1, self.calls)
        self.assertEqual(self.calls.count("start-plasma"), 1, self.calls)
        self.assertIn("user-restore", self.calls)

        # Pre-live candidate -> candidate override (--from-repo/--from-set) with P < R.
        m_c103 = make_manifest(set_num=103, target="extra", kwin_tag="v6.8.4-pf1")
        c103_url = self._serve_candidate("cand-103", m_c103, "plasma-fusion-full-candidates")
        res_cand = self._run_lane([
            "arch", "update",
            "--from-repo", f"plasma-fusion-full-candidates={c103_url}",
            "--from-set", "103",
            "--db", "plasma-fusion-full-candidates",
            "--set", "104",
            "--server", cand_url,
        ])
        self.assertEqual(res_cand.returncode, 0, res_cand.stdout + res_cand.stderr)
        self.assertNotIn("FAIL", res_cand.stdout)

        # P >= R refused exit 2 before VM starts, no results dir left.
        for bad_from_set in ("104", "105"):
            with self.subTest(bad_from_set=bad_from_set):
                m_high = make_manifest(set_num=int(bad_from_set), target="extra")
                h_url = self._serve_candidate(
                    f"cand-{bad_from_set}", m_high, "plasma-fusion-full-candidates"
                )
                r_bad = self._run_lane([
                    "arch", "update",
                    "--from-repo", f"plasma-fusion-full-candidates={h_url}",
                    "--from-set", bad_from_set,
                    "--db", "plasma-fusion-full-candidates",
                    "--set", "104",
                    "--server", cand_url,
                ])
                self.assertEqual(r_bad.returncode, 2, r_bad.stdout + r_bad.stderr)
                self.assertEqual(self.calls, [])
                self.assertFalse((self.home / "results").exists())

        # switch-repo quotes $server safely against shell metacharacters, while bad URLs fail.
        meta_url = self._serve_candidate(
            "cand;echo_pwn&$(echo_pwn)",
            make_manifest(set_num=104, target="testing", kwin_tag="v6.8.4-pf2"),
            "plasma-fusion-full-candidates",
        )
        res_meta = self._run_lane([
            "arch", "update",
            "--from-repo", f"plasma-fusion-full={live_url}",
            "--db", "plasma-fusion-full-candidates",
            "--set", "104",
            "--server", meta_url,
        ])
        self.assertEqual(res_meta.returncode, 0, res_meta.stdout + res_meta.stderr)
        sw_cmds = [
            c.split(" ", 1)[1] for c in self.calls if c.startswith("ssh-switch-repo ")
        ]
        self.assertEqual(len(sw_cmds), 1, self.calls)
        # Prove bash -c on the exact ssh command parses 5 literal args without running ;/$(...).
        with tempfile.TemporaryDirectory() as sh_tmp:
            sh_home = Path(sh_tmp)
            pwn = sh_home / "pwn"
            inj = sh_home / "echo_pwn"
            inj.write_text(f"#!/bin/sh\ntouch {shlex.quote(str(pwn))}\n", encoding="utf-8")
            inj.chmod(0o755)
            probe = sh_home / "full-arch-guest.sh"
            args_out = sh_home / "args.json"
            probe.write_text(
                "import json, sys\n"
                f"open({str(args_out)!r}, 'w').write(json.dumps(sys.argv[1:]))\n",
                encoding="utf-8",
            )
            cmd_for_bash = sw_cmds[0].replace(
                "bash ~/full-arch-guest.sh",
                f"python3 {shlex.quote(str(probe))}",
            )
            sh_res = subprocess.run(
                ["bash", "-c", cmd_for_bash],
                env={**os.environ, "PATH": f"{sh_home}:{os.environ['PATH']}"},
                capture_output=True,
                text=True,
            )
            self.assertEqual(sh_res.returncode, 0, sh_res.stderr)
            self.assertFalse(pwn.exists(), "unquoted shell metacharacter executed!")
            got_args = json.loads(args_out.read_text(encoding="utf-8"))
            self.assertEqual(
                got_args,
                [
                    "switch-repo",
                    "plasma-fusion-full",
                    "plasma-fusion-full-candidates",
                    meta_url,
                    "testing",
                ],
            )
        # Server URL with whitespace is refused pre-flight (exit 2) before VM boots.
        res_ws = self._run_lane([
            "arch", "update",
            "--from-repo", f"plasma-fusion-full={live_url}",
            "--db", "plasma-fusion-full-candidates",
            "--set", "104",
            "--server", f"{cand_url} ;id",
        ])
        self.assertEqual(res_ws.returncode, 2, res_ws.stdout + res_ws.stderr)
        self.assertEqual(self.calls, [])

    def test_live_check_smoke_and_rebuild_post_status(self):
        approval = [{
            "repo": KWIN_REPO,
            "commit": SHA_KWIN,
            "context": "full-profile/arch",
            "state": "success",
            "description": "set=101",
            "target_url": None,
            "created_at": "2026-12-14T09:00:00Z",
        }]
        m_live = make_manifest(
            set_num=101, kind="candidate", target="testing", approval=approval
        )
        live_url = self._serve_live("live-smoke", m_live)

        # Smoke test on candidate-promoted testing set without --post-status passes on [extra].
        res_smoke = self._run_lane(["arch", "live-check", "--server", live_url])
        self.assertEqual(res_smoke.returncode, 0, res_smoke.stdout + res_smoke.stderr)
        self.assertEqual(self.gh_calls, [])
        pol = json.loads(
            (self.home / "results/arch-arch-full-live-check/12-snap/policy.json").read_text()
        )
        self.assertEqual(pol["repo_list"], ["plasma-fusion-full", *ARCH_REPO_ORDER["extra"]])
        un_pol = json.loads(
            (self.home / "results/arch-arch-full-live-check/52-snap/policy.json").read_text()
        )
        self.assertEqual(un_pol["repo_list"], ARCH_REPO_ORDER["extra"])
        self.assertEqual(self.calls.count("stop-plasma"), 1, self.calls)
        self.assertEqual(self.calls.count("start-plasma"), 1, self.calls)
        self.assertIn("user-restore", self.calls)

        # --post-status on non-rebuild live set refuses exit 2 before VM starts.
        res_refused = self._run_lane([
            "arch", "live-check", "--server", live_url, "--post-status",
        ])
        self.assertEqual(res_refused.returncode, 2, res_refused.stdout + res_refused.stderr)
        self.assertEqual(self.calls, [])
        self.assertEqual(self.gh_calls, [])
        self.assertFalse((self.home / "results").exists())

        # --post-status on kind=rebuild passes and posts ONLY to kwin commit (empty approval).
        m_reb = make_manifest(
            set_num=102,
            kind="rebuild",
            target="extra",
            built_from="tag",
            approval=[],
        )
        reb_url = self._serve_live("live-rebuild", m_reb)
        res_reb = self._run_lane([
            "arch", "live-check", "--set", "102", "--server", reb_url, "--post-status",
        ])
        self.assertEqual(res_reb.returncode, 0, res_reb.stdout + res_reb.stderr)
        posts = self._status_posts()
        self.assertEqual(len(posts), 1, posts)
        self.assertEqual(
            posts[0],
            [
                "api", "--method", "POST",
                f"repos/{KWIN_REPO}/statuses/{SHA_KWIN}",
                "-f", "state=success",
                "-f", "context=full-profile/arch",
                "-f", "description=set=102",
            ],
        )

    def test_post_status_fresh_dedup_and_api_failure(self):
        # 2 deduplicated targets when plasma_fusion == recipes, 3 when all differ.
        m_dedup = make_manifest(set_num=103, target="extra", recipes_commit=SHA_PF)
        url_d = self._serve_candidate("cand-dedup", m_dedup, "plasma-fusion-full-candidates")
        s_url = "https://github.com/archledger/plasma-fusion/actions/runs/777"
        res_d = self._run_lane([
            "arch", "fresh", "--server", url_d, "--post-status", "--status-url", s_url,
        ])
        self.assertEqual(res_d.returncode, 0, res_d.stdout + res_d.stderr)
        posts_d = self._status_posts()
        self.assertEqual(len(posts_d), 2, posts_d)
        self.assertEqual(posts_d[0][3], f"repos/{KWIN_REPO}/statuses/{SHA_KWIN}")
        self.assertEqual(posts_d[1][3], f"repos/{PF_REPO}/statuses/{SHA_PF}")
        for p in posts_d:
            self.assertIn("state=success", p)
            self.assertIn("context=full-profile/arch", p)
            self.assertIn("description=set=103", p)
            self.assertIn(f"target_url={s_url}", p)

        m_three = make_manifest(set_num=106, target="extra")
        url_3 = self._serve_candidate("cand-three", m_three, "plasma-fusion-full-candidates")
        res_3 = self._run_lane(["arch", "fresh", "--server", url_3, "--post-status"])
        self.assertEqual(res_3.returncode, 0, res_3.stdout + res_3.stderr)
        posts_3 = self._status_posts()
        self.assertEqual(len(posts_3), 3, posts_3)

        # gh API error on 2nd of 3 commits fails the passing lane (Review Focus #5).
        res_api_fail = self._run_lane(
            ["arch", "fresh", "--server", url_3, "--post-status"],
            env_extra={"GH_FAIL_STATUS_SHA": SHA_PF},
        )
        self.assertEqual(res_api_fail.returncode, 1, res_api_fail.stdout + res_api_fail.stderr)
        self.assertIn("FAIL: could not post commit status", res_api_fail.stdout)
        self.assertNotIn("done arch (Arch full profile, fresh)", res_api_fail.stdout)

        # Empty STATUS_TARGETS must not abort read -r -a under set -e when --post-status is off.
        tool_copy = self.home / "repo/tools/tests/release-vm/full-lane-tool.py"
        orig_tool = tool_copy.read_text(encoding="utf-8")
        self.addCleanup(tool_copy.write_text, orig_tool, encoding="utf-8")
        tool_copy.write_text(
            f"""#!/usr/bin/env python3
import subprocess, sys
res = subprocess.run([sys.executable, {str(HERE / 'full-lane-tool.py')!r}, *sys.argv[1:]],
                     capture_output=True, text=True)
for line in res.stdout.splitlines():
    if line.startswith("STATUS_TARGETS="):
        print("STATUS_TARGETS=''")
    else:
        print(line)
sys.stderr.write(res.stderr)
sys.exit(res.returncode)
""",
            encoding="utf-8",
        )
        res_empty_targets = self._run_lane(["arch", "fresh", "--server", url_d])
        self.assertEqual(
            res_empty_targets.returncode, 0, res_empty_targets.stdout + res_empty_targets.stderr
        )
        tool_copy.write_text(orig_tool, encoding="utf-8")

    def test_pre_flight_and_pre_arming_faults_post_nothing(self):
        m103 = make_manifest(set_num=103, target="extra")
        m104 = make_manifest(set_num=104, target="extra")
        good_url = self._serve_candidate("cand-good", m103, "plasma-fusion-full-candidates")
        self._serve_candidate("cand-alt", m104, "plasma-fusion-full-candidates")
        self.catalog["midrun_alt"] = m104

        bad_sig_url = self._serve_candidate(
            "cand-badsig", m103, "plasma-fusion-full-candidates", signer_fpr=self.other_fpr
        )
        alias_url = self._serve_candidate(
            "cand-alias", m103, "plasma-fusion-full-candidates", alias_manifest=m104
        )

        # Pre-flight refusals exit 2 before VM starts, leave no results, post nothing.
        preflight_cases = [
            ("bad_sig", ["arch", "fresh", "--server", bad_sig_url, "--post-status"], True, True),
            (
                "alias_moved",
                ["arch", "fresh", "--set", "103", "--server", alias_url, "--post-status"],
                True,
                True,
            ),
            (
                "bad_db_fresh",
                ["arch", "fresh", "--db", "plasma-fusion-full", "--server", good_url],
                True,
                True,
            ),
            (
                "from_repo_on_fresh",
                ["arch", "fresh", "--from-repo", f"x={good_url}", "--server", good_url],
                True,
                True,
            ),
            (
                "aur_channel_on_update",
                ["arch", "update", "--aur-channel", "local", "--server", good_url],
                True,
                True,
            ),
            (
                "aur_channel_on_live_check",
                ["arch", "live-check", "--aur-channel", "local", "--server", good_url],
                True,
                True,
            ),
            (
                "http_status_url",
                [
                    "arch", "fresh", "--server", good_url,
                    "--post-status", "--status-url", "http://example.invalid/run",
                ],
                True,
                True,
            ),
            (
                "local_url_without_flag",
                ["arch", "fresh", "--server", good_url, "--post-status"],
                False,
                True,
            ),
            (
                "missing_gh",
                ["arch", "fresh", "--server", good_url, "--post-status"],
                True,
                False,
            ),
        ]
        for label, argv, allow_loc, has_gh in preflight_cases:
            with self.subTest(preflight=label):
                res = self._run_lane(
                    argv, allow_local_url=allow_loc, include_gh=has_gh
                )
                self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
                self.assertEqual(self.calls, [])
                self.assertEqual(self._status_posts(), [])
                self.assertFalse((self.home / "results").exists())

        with self.subTest(preflight="missing_gh_excluded_from_system_dir"):
            fake_usr_bin = self.home / "fake-usr-bin"
            fake_usr_bin.mkdir()
            fake_gh = fake_usr_bin / "gh"
            fake_gh.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            fake_gh.chmod(0o755)
            res = self._run_lane(
                ["arch", "fresh", "--server", good_url, "--post-status"],
                include_gh=False,
                fallback_dirs=(str(fake_usr_bin), "/usr/bin", "/bin"),
            )
            self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
            self.assertEqual(self.calls, [])
            self.assertEqual(self._status_posts(), [])
            self.assertFalse((self.home / "results").exists())

        # Pre-arming runtime faults stop VM, preserve overlay, and post ZERO statuses.
        pre_arm_faults = (
            "wait",
            "kreadconfig-start-fails",
            "install-mirror-fail",
            "snapshot-fails",
            "midrun-replace",
            "bad-xdata",
            "two-transactions",
            "stock-provider",
            "leftover-hook",
            "bad-pin",
        )
        for fault in pre_arm_faults:
            with self.subTest(fault=fault):
                res = self._run_lane(
                    ["arch", "fresh", "--server", good_url, "--post-status"],
                    fault=fault,
                )
                self._assert_overlay_preserved(res)
                self.assertEqual(self._status_posts(), [], self.gh_calls)
                if fault == "midrun-replace":
                    self.assertIn("installed %XDATA% set mismatch (exit 4)", res.stdout)

    def test_post_arming_faults_post_failure_and_preserve_overlay(self):
        m103 = make_manifest(set_num=103, target="extra")
        good_url = self._serve_candidate("cand-post-arm", m103, "plasma-fusion-full-candidates")
        post_arm_faults = (
            "missing-full-arch-warning",
            "aur-rebuild-hint",
            "unexpected-note",
            "safe-mode",
            "nav-idle",
            "switcher-stuck",
            "tiler-missing",
            "restore-dry-mutates",
            "restore-dry-drops-key",
            "stop-plasma-fails",
            "restore-fails",
            "restore-keeps-kwin-fusion",
            "restore-keeps-full-meta",
            "restore-keeps-full-profile",
            "restore-zero-pkgrel",
            "restore-bad-pkgrel",
            "restore-keeps-xdata",
            "restore-missing-hook",
            "restore-wrong-nav-built",
            "restore-leaves-section",
            "restore-leaves-key",
            "restore-leaves-record",
            "sudo-key-check-fails",
            "sudo-record-check-fails",
            "start-plasma-fails",
            "no-desktop-after-restore",
            "restored-full-arch-warning",
            "restored-fork-cap",
            "restored-nav-rebuild-note",
            "restored-updated-note",
            "restored-safe-mode",
            "stock-nav-runs",
            "stock-tiler-not-refused",
            "user-restore-fails",
            "uninstall-fails",
            "uninstall-keeps-package",
            "uninstall-keeps-debug",
            "uninstall-keeps-kwin-fusion",
            "theme-kept",
            "wrong-theme",
            "no-desktop-after-uninstall",
            "crash",
            "crash-collector-fail",
        )
        step7_expected = {
            "restore-dry-mutates": "FAIL packages unchanged after --full-restore dry run",
            "restore-dry-drops-key": (
                "FAIL repository signing key unchanged after --full-restore dry run"
            ),
            "stop-plasma-fails": "FAIL: could not stop Plasma before --full-restore",
            "restore-fails": "FAIL: --full-restore failed",
            "restore-keeps-kwin-fusion": "FAIL kwin provider after --full-restore",
            "restore-keeps-full-meta": "FAIL plasma-fusion-full removed after --full-restore",
            "restore-keeps-full-profile": "FAIL full-profile file removed after --full-restore",
            "restore-zero-pkgrel": "FAIL stock seven packages",
            "restore-bad-pkgrel": "FAIL stock seven packages",
            "restore-keeps-xdata": "FAIL stock seven packages",
            "restore-missing-hook": "FAIL AUR rebuild hook restored",
            "restore-wrong-nav-built": "FAIL built-against/navigation matches restored stock kwin",
            "restore-leaves-section": "FAIL guest pacman.conf section removal",
            "restore-leaves-key": "FAIL repository signing key removed after --full-restore",
            "restore-leaves-record": "FAIL no restore record in snapshot after --full-restore",
            "sudo-key-check-fails": "FAIL: could not inspect pacman keyring",
            "sudo-record-check-fails": "FAIL: could not inspect /var/lib/plasma-fusion/full-restore.txt",
            "start-plasma-fails": "FAIL: could not start Plasma after --full-restore",
            "no-desktop-after-restore": "FAIL: no Plasma session came up",
            "restored-full-arch-warning": "FAIL status after restore: no FULL_ARCH_WARNING",
            "restored-fork-cap": "FAIL status after restore: none of the fork's capabilities",
            "restored-nav-rebuild-note": "FAIL status after restore: no rebuild hint",
            "restored-updated-note": "FAIL status after restore: no note lines",
            "restored-safe-mode": "FAIL the login check switched nothing off",
            "stock-nav-runs": "FAIL navigation: the effect stays idle and says why",
            "stock-tiler-not-refused": "FAIL the tiler: refused, it needs the fork",
            "user-restore-fails": "FAIL: plasma-fusion restore failed",
            "uninstall-fails": "FAIL: uninstall --package-only --yes failed",
            "uninstall-keeps-package": "FAIL no plasma-fusion packages after uninstall",
            "uninstall-keeps-debug": "FAIL no plasma-fusion packages after uninstall",
            "uninstall-keeps-kwin-fusion": "FAIL kwin provider after uninstall",
            "uninstall-keeps-full-profile": "FAIL full-profile file removed after uninstall",
            "uninstall-leaves-section": "FAIL guest pacman.conf section removal",
            "uninstall-leaves-key": "FAIL repository signing key removed after uninstall",
            "uninstall-leaves-record": "FAIL no restore record in snapshot after uninstall",
            "theme-kept": "FAIL the previous desktop is back",
            "wrong-theme": "FAIL the previous desktop is back",
            "no-desktop-after-uninstall": "FAIL: no Plasma session came up",
        }
        cases = [
            ("fresh", f) for f in post_arm_faults
        ] + [
            # switch mode leaves live full-profile/section/key/record until uninstall cleans them.
            ("switch", f)
            for f in (
                "uninstall-keeps-full-profile",
                "uninstall-leaves-section",
                "uninstall-leaves-key",
                "uninstall-leaves-record",
            )
        ]
        for lane_mode, fault in cases:
            with self.subTest(mode=lane_mode, fault=fault):
                res = self._run_lane(
                    ["arch", lane_mode, "--server", good_url, "--post-status"],
                    fault=fault,
                )
                self._assert_overlay_preserved(res)
                if fault in step7_expected:
                    self.assertIn(step7_expected[fault], res.stdout)
                posts = self._status_posts()
                self.assertEqual(len(posts), 3, posts)
                for p in posts:
                    self.assertIn("state=failure", p)
                    self.assertIn("context=full-profile/arch", p)
                    self.assertIn("description=set=103", p)

        # kwin=6.8.4-10 must NOT satisfy STOCK_KWIN=6.8.4-1 (whole-line match required).
        res_prefix = self._run_lane(
            ["arch", "fresh", "--server", good_url, "--post-status"],
            fault="restore-kwin-prefix",
        )
        self._assert_overlay_preserved(res_prefix)
        self.assertIn("FAIL restore record keeps stock kwin", res_prefix.stdout)
        prefix_posts = self._status_posts()
        self.assertEqual(len(prefix_posts), 3, prefix_posts)
        for p in prefix_posts:
            self.assertIn("state=failure", p)

        # switch mode: readable restore-record fails after arming and posts failure.
        res_rec = self._run_lane(
            ["arch", "switch", "--server", good_url, "--post-status"],
            fault="record-readable",
        )
        self._assert_overlay_preserved(res_rec)
        self.assertIn("FAIL restore record is hidden from user", res_rec.stdout)
        rec_posts = self._status_posts()
        self.assertEqual(len(rec_posts), 3, rec_posts)
        for p in rec_posts:
            self.assertIn("state=failure", p)

    def test_dry_run_mutation_and_pty_removal_prompt_rejected(self):
        m103 = make_manifest(set_num=103, target="extra")
        m104 = make_manifest(set_num=104, target="testing", kwin_tag="v6.8.4-pf2")
        u103 = self._serve_candidate("cand-dr-103", m103, "plasma-fusion-full-candidates")
        u104 = self._serve_candidate("cand-dr-104", m104, "plasma-fusion-full-candidates")

        res_dry = self._run_lane(
            ["arch", "fresh", "--server", u103, "--post-status"],
            fault="dry-changes",
        )
        self._assert_overlay_preserved(res_dry)
        self.assertEqual(self._status_posts(), [])

        res_up_dry = self._run_lane(
            [
                "arch", "update",
                "--from-repo", f"plasma-fusion-full-candidates={u103}",
                "--from-set", "103",
                "--server", u104,
                "--post-status",
            ],
            fault="update-dry-changes",
        )
        self._assert_overlay_preserved(res_up_dry)
        self.assertEqual(self._status_posts(), [])

        res_pty = self._run_lane(
            [
                "arch", "update",
                "--from-repo", f"plasma-fusion-full-candidates={u103}",
                "--from-set", "103",
                "--server", u104,
                "--post-status",
            ],
            fault="pty-remove-prompt",
        )
        self._assert_overlay_preserved(res_pty)
        self.assertEqual(self._status_posts(), [])

    def test_repo_key_state_propagates_pacman_conf_gpgdir_error(self):
        script = (HERE / LANE_SCRIPT).read_text(encoding="utf-8")
        self.assertNotIn("pacman-conf GPGDir 2>/dev/null | head", script)
        self.assertIn(r"gpgdir=\$(pacman-conf GPGDir 2>/dev/null) || exit 1", script)
        with tempfile.TemporaryDirectory() as tmp:
            tbin = Path(tmp)
            pc = tbin / "pacman-conf"
            pc.write_text("#!/bin/sh\necho /etc/pacman.d/gnupg\nexit 1\n", encoding="utf-8")
            pc.chmod(0o755)
            probe = (
                "gpgdir=$(pacman-conf GPGDir 2>/dev/null) || exit 1\n"
                "gpgdir=$(printf '%s\\n' \"$gpgdir\" | head -n 1)\n"
                "printf '%s\\n' \"$gpgdir\"\n"
            )
            res = subprocess.run(
                ["bash", "-c", probe],
                env={"PATH": f"{tbin}:/usr/bin:/bin"},
                capture_output=True,
                text=True,
            )
            self.assertEqual(res.returncode, 1)


if __name__ == "__main__":
    unittest.main()
