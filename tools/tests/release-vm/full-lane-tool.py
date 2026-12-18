#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Verification and GitHub status helper for the full-profile VM lanes."""

import argparse
import hashlib
import io
import json
import re
import shlex
import stat
import subprocess
import sys
import tarfile
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from tempfile import TemporaryDirectory

EXIT_OK = 0
EXIT_FAIL = 1
EXIT_USAGE = 2
EXIT_SET_MISMATCH = 4

RELEASE_FPR = "F35053398E3C80FE20891B82C10B8492BD7F30C6"
DB_LIVE = "plasma-fusion-full"
DB_CANDIDATES = "plasma-fusion-full-candidates"
DB_BETA = "plasma-fusion-full-beta"
CANDIDATE_DBS = (DB_CANDIDATES, DB_BETA)

DEFAULT_ARCH_REPO = "archledger/plasma-fusion-full-arch"
DEFAULT_LIVE_SERVER = (
    "https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download"
)
KWIN_REPO = "archledger/kwin"
PF_REPO = "archledger/plasma-fusion"

LEGACY_PARTS = (
    "decoration",
    "settings",
    "navigation",
    "quicklook",
    "copytext",
    "style",
)
PARTS = (*LEGACY_PARTS, "launcherentry")
LEGACY_SEVEN = ("plasma-fusion", *(f"plasma-fusion-{part}" for part in LEGACY_PARTS))
SEVEN = ("plasma-fusion", *(f"plasma-fusion-{part}" for part in PARTS))
LEGACY_SET_NAMES = ("kwin-fusion", *LEGACY_SEVEN, "plasma-fusion-full")
SET_NAMES = ("kwin-fusion", *SEVEN, "plasma-fusion-full")
COMPILED_SET_NAMES = ("kwin-fusion", *(f"plasma-fusion-{part}" for part in PARTS))

KINDS = ("candidate", "rebuild")
TARGETS = ("extra", "testing", "kde-unstable")
SIGNINGS = ("repo", "throwaway")
SOURCES = ("kwin", "plasma_fusion", "recipes")
PINS_KEYS = (
    "qt",
    "qt_modules",
    "plasma",
    "bounds",
    "plasma_deps",
    "plasma_watched",
    "plasma_group",
    "plasma_held_depends",
    "plasma_held_conflicts",
    "epoch",
    "so",
)
MANIFEST_KEYS = (
    "schema",
    "set",
    "kind",
    "target",
    "built_from",
    "signing",
    "sources",
    "pins",
    "built_against",
    "records",
    "linked",
    "image",
    "packages",
    "run_url",
    "built_at",
    "approval",
)
RECORD_FIELDS = (
    "artifact_id",
    "artifact_sha256",
    "database_sha256",
    "head_sha",
    "inputs",
    "manifest_sha256",
    "repository",
    "run_attempt",
    "run_id",
    "set",
    "signed_files_sha256",
)
REQUIRED_INPUTS = ("kind", "target", "signing", "kwin_tag", "kwin_commit", "pf_commit")
BLANKABLE_INPUTS = ("pf_tag", "recipes_commit", "expect", "live_set")

REFUSED_GPGV = frozenset(
    "BADSIG ERRSIG EXPSIG EXPKEYSIG REVKEYSIG KEYEXPIRED KEYREVOKED "
    "NO_PUBKEY SIGEXPIRED".split()
)
GLOBAL_SIGLEVEL = [
    "PackageRequired",
    "PackageTrustedOnly",
    "DatabaseOptional",
    "DatabaseTrustedOnly",
]
STATUS_CONTEXTS = ("full-profile/arch", "full-profile/fedora")
STATUS_STATES = ("success", "failure")
MAX_FETCH_BYTES = 64 * 1024 * 1024

NAME_PATTERN = r"[A-Za-z0-9@_+][A-Za-z0-9@._+-]*"
PKGVER_PATTERN = r"[A-Za-z0-9._+~]+"
UPSTREAM_PATTERN = rf"(?:[0-9]+:)?{PKGVER_PATTERN}"
FULL_PATTERN = UPSTREAM_PATTERN + r"-[0-9]+(?:\.[0-9]+)?"

_NAME = re.compile(NAME_PATTERN)
_PKGVER = re.compile(PKGVER_PATTERN)
_UPSTREAM = re.compile(UPSTREAM_PATTERN)
_FULL = re.compile(FULL_PATTERN)
_VERSION = re.compile(rf"({UPSTREAM_PATTERN})(?:-[0-9]+(?:\.[0-9]+)?)?")
_DEP = re.compile(rf"({NAME_PATTERN})(?:(<=|>=|=|<|>)([A-Za-z0-9._+~][A-Za-z0-9._+~:-]*))?")
_COMMIT = re.compile(r"[0-9a-f]{40}")
_FPR = re.compile(r"[0-9A-F]{40}")
_REPO = re.compile(r"[A-Za-z0-9._-]+/[A-Za-z0-9._-]+")
_TARGET_REF = re.compile(r"([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)@([0-9a-f]{40})")
_SHA256 = re.compile(r"[0-9a-f]{64}")
_IMAGE = re.compile(r"[a-z0-9][a-z0-9._/:-]*@sha256:[0-9a-f]{64}")
_RUN_URL = re.compile(
    r"https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/actions/runs/[1-9][0-9]*"
)
_TIME = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z")
_KEY = re.compile(r"[a-z][a-z0-9_]*")
_TAG = re.compile(r"[A-Za-z0-9][A-Za-z0-9._+-]*")
_FORK_TAG = re.compile(r"^v([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?)-pf([1-9][0-9]*)$")
_EXPECT_PAIR = re.compile(rf"({NAME_PATTERN})=({UPSTREAM_PATTERN})")
_ARCH_DESC = re.compile(r"set=[1-9][0-9]*")
_DECIMAL = re.compile(r"[1-9][0-9]*")
_GATE_LINE = re.compile(r'^[ \t]*(?:DB_PACKAGES)?\[pacman\]=(.*)$')
_GATE_ASSIGN = re.compile(r'^[ \t]*(?:DB_PACKAGES)?\[pacman\]="([^"]*)"[ \t]*$')
_RELEASING_LINE = re.compile(r"^[ \t]*Arch repository key:")
_RELEASING_PIN = re.compile(r"^Arch repository key: `([A-F0-9]{40})`$")
_CMAKE_PV = re.compile(
    r'(?i)\bset\s*\(\s*PROJECT_VERSION\s+(?:"([^"\s]+)"|([^\s)#]+))\s*\)'
)
_ALPM_EVENT = re.compile(
    rf"\[ALPM\] (installed|upgraded|reinstalled|downgraded|removed) ({NAME_PATTERN}) \(([^)]+)\)"
)
_FEDORA_PIN_UP = re.compile(r"(?:[0-9]+:)?([0-9]+(?:\.[0-9]+)+)(?:-.+)?")
_FEDORA_META_UP = re.compile(r"(?:[0-9]+:)?([A-Za-z0-9._+]+?)(?:[~^-].*)?$")
_FEDORA_META_GIT = re.compile(r"\.git([0-9a-f]{7,40})(?![0-9a-f])")


class UsageError(ValueError):
    """Invalid arguments or pre-flight refusal (exit 2)."""


class VerificationError(ValueError):
    """Verification, metadata, or API failure (exit 1)."""


class SetMismatchError(VerificationError):
    """Installed %XDATA% set disagrees with verified metadata (exit 4)."""


@dataclass(frozen=True)
class Dep:
    name: str
    op: str
    version: str | None


@dataclass(frozen=True)
class Source:
    repo: str
    commit: str
    tag: str | None


@dataclass(frozen=True)
class Sources:
    kwin: Source
    plasma_fusion: Source
    recipes: Source


@dataclass(frozen=True)
class Package:
    name: str
    version: str
    arch: str
    file: str
    sha256: str


@dataclass(frozen=True)
class Approval:
    repo: str
    commit: str
    context: str
    state: str
    description: str | None
    target_url: str | None
    created_at: str


@dataclass(frozen=True)
class Manifest:
    schema: int
    set: int
    kind: str
    target: str
    built_from: str
    signing: str
    sources: Sources
    pins: dict
    built_against: dict[str, str]
    records: dict[str, dict[str, str]]
    linked: dict[str, str]
    image: str
    packages: list[Package]
    run_url: str
    built_at: str
    approval: list[Approval]


def _is_ascii_alnum(ch: str) -> bool:
    return ch.isascii() and ch.isalnum()


def _is_ascii_digit(ch: str) -> bool:
    return ch.isascii() and ch.isdigit()


def _is_ascii_alpha(ch: str) -> bool:
    return ch.isascii() and ch.isalpha()


def _parse_evr(evr: str) -> tuple[str, str, str | None]:
    """Split [epoch:]pkgver[-pkgrel] identically to libalpm parseEVR."""
    s = 0
    while s < len(evr) and _is_ascii_digit(evr[s]):
        s += 1
    if s < len(evr) and evr[s] == ":":
        epoch = evr[:s] or "0"
        rest = evr[s + 1 :]
    else:
        epoch = "0"
        rest = evr
    dash = rest.rfind("-")
    if dash >= 0:
        return epoch, rest[:dash], rest[dash + 1 :]
    return epoch, rest, None


def _rpmvercmp(a: str, b: str) -> int:
    """Compare version segments identically to libalpm rpmvercmp."""
    if a == b:
        return 0
    ia = ib = 0
    na, nb = len(a), len(b)
    while ia < na and ib < nb:
        one, two = ia, ib
        while one < na and not _is_ascii_alnum(a[one]):
            one += 1
        while two < nb and not _is_ascii_alnum(b[two]):
            two += 1
        if not (one < na and two < nb):
            ia, ib = one, two
            break
        if (one - ia) != (two - ib):
            return -1 if (one - ia) < (two - ib) else 1
        ia, ib = one, two
        isnum = _is_ascii_digit(a[one])
        if isnum:
            while one < na and _is_ascii_digit(a[one]):
                one += 1
            while two < nb and _is_ascii_digit(b[two]):
                two += 1
        else:
            while one < na and _is_ascii_alpha(a[one]):
                one += 1
            while two < nb and _is_ascii_alpha(b[two]):
                two += 1
        if ib == two:
            return 1 if isnum else -1
        seg1, seg2 = a[ia:one], b[ib:two]
        if isnum:
            seg1, seg2 = seg1.lstrip("0"), seg2.lstrip("0")
            if len(seg1) != len(seg2):
                return 1 if len(seg1) > len(seg2) else -1
        if seg1 != seg2:
            return -1 if seg1 < seg2 else 1
        ia, ib = one, two
    if ia >= na and ib >= nb:
        return 0
    if (ia >= na and not _is_ascii_alpha(b[ib])) or (ia < na and _is_ascii_alpha(a[ia])):
        return -1
    return 1


def vercmp(a: str, b: str) -> int:
    """Arch pacman-compatible version comparison (-1, 0, 1)."""
    if a == b:
        return 0
    ea, va, ra = _parse_evr(a)
    eb, vb, rb = _parse_evr(b)
    for x, y in ((ea, eb), (va, vb)):
        rc = _rpmvercmp(x, y)
        if rc != 0:
            return rc
    if ra is not None and rb is not None:
        return _rpmvercmp(ra, rb)
    return 0


def upstream(version: str) -> str:
    m = _VERSION.fullmatch(version)
    if not m:
        raise VerificationError(f"not a version: {version!r}")
    return m.group(1)


def within(version: str, bounds: tuple[str, str]) -> bool:
    low, high = bounds
    return vercmp(version, low) >= 0 and vercmp(version, high) < 0


def parse_dep(text: str) -> Dep:
    m = _DEP.fullmatch(text)
    if not m:
        raise VerificationError(f"not a dependency: {text!r}")
    return Dep(m.group(1), m.group(2) or "", m.group(3))


def is_tag_name(text: str) -> bool:
    return bool(_TAG.fullmatch(text)) and ".." not in text and not text.endswith((".lock", "."))


def pf_pkgver_of_tag(tag: str) -> str:
    m = _FORK_TAG.fullmatch(tag)
    if not m:
        raise VerificationError(f"{tag!r} is not a fork release tag (vX.Y.Z[.W]-pfN)")
    return f"{m.group(1)}.pf{m.group(2)}"


def candidate_db(target: str) -> str:
    if target in ("extra", "testing"):
        return DB_CANDIDATES
    if target == "kde-unstable":
        return DB_BETA
    raise VerificationError(f"no candidates database for target {target!r}")


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def no_repeated_keys(pairs: list[tuple[str, object]]) -> dict:
    d: dict = {}
    for key, value in pairs:
        if key in d:
            raise VerificationError(f"{key}: given twice in JSON")
        d[key] = value
    return d


def _reject_constant(token: str) -> None:
    raise VerificationError(f"invalid JSON constant: {token!r}")


def load_json_strict(text: str, label: str) -> object:
    try:
        return json.loads(
            text,
            object_pairs_hook=no_repeated_keys,
            parse_constant=_reject_constant,
        )
    except (json.JSONDecodeError, ValueError) as exc:
        if isinstance(exc, VerificationError):
            raise
        raise VerificationError(f"{label}: invalid JSON ({exc})") from None


def _fail(where: str, problem: str) -> None:
    raise VerificationError(f"{where}: {problem}")


def _keys(d: object, expected: tuple[str, ...], where: str) -> dict:
    if not isinstance(d, dict):
        _fail(where or "set.json", "not a JSON object")
    prefix = f"{where}." if where else ""
    for key in expected:
        if key not in d:
            _fail(prefix + key, "missing")
    for key in d:
        if key not in expected:
            _fail(prefix + key, "not a field of schema 1")
    return d  # type: ignore[return-value]


def _match(value: object, pattern: re.Pattern, where: str, what: str) -> str:
    if not isinstance(value, str) or not pattern.fullmatch(value):
        _fail(where, f"{value!r} is not {what}")
    return value  # type: ignore[return-value]


def _validate_repo_slug(
    value: object, label: str, exc_cls: type[ValueError] = UsageError
) -> str:
    if not isinstance(value, str) or not _REPO.fullmatch(value):
        raise exc_cls(f"{label}: expected OWNER/NAME, got {value!r}")
    owner, name = value.split("/", 1)
    if owner in (".", "..") or name in (".", ".."):
        raise exc_cls(f"{label}: invalid repository {value!r}")
    return value


def _valid_repo(value: object, where: str) -> str:
    return _validate_repo_slug(value, where, VerificationError)


def _time(value: object, where: str) -> str:
    try:
        if not (isinstance(value, str) and _TIME.fullmatch(value)):
            raise ValueError
        datetime.strptime(value, "%Y-%m-%dT%H:%M:%SZ")
    except ValueError:
        _fail(where, f"{value!r} is not a UTC time like 2026-12-11T06:00:00Z")
    return value  # type: ignore[return-value]


def _names(value: object, where: str, nonempty: bool = False) -> list[str]:
    if not isinstance(value, list) or (nonempty and not value):
        _fail(where, "not a list of package names")
    for i, name in enumerate(value):
        _match(name, _NAME, f"{where}[{i}]", "a package name")
    if len(set(value)) != len(value):
        _fail(where, "a name more than once")
    return value


def _versions(value: object, where: str) -> dict[str, str]:
    if not isinstance(value, dict) or not value:
        _fail(where, "empty or not a map of package names to upstream versions")
    for name, version in value.items():
        _match(name, _NAME, where, "a package name")
        _match(version, _UPSTREAM, f"{where}.{name}", "an upstream version ([epoch:]pkgver)")
    return value


def _parse_sources(value: object) -> Sources:
    _keys(value, SOURCES, "sources")
    assert isinstance(value, dict)
    out = {}
    for name in SOURCES:
        where = f"sources.{name}"
        s = _keys(value[name], ("repo", "commit", "tag"), where)
        _valid_repo(s["repo"], f"{where}.repo")
        _match(s["commit"], _COMMIT, f"{where}.commit", "a 40-hex commit")
        if s["tag"] is not None and not (isinstance(s["tag"], str) and is_tag_name(s["tag"])):
            _fail(f"{where}.tag", f"{s['tag']!r} is not a tag name")
        out[name] = Source(**s)
    return Sources(**out)


def _parse_pins(value: object) -> dict:
    p = _keys(value, PINS_KEYS, "pins")
    _match(p["qt"], _UPSTREAM, "pins.qt", "an upstream version")
    if "qt6-base" not in _names(p["qt_modules"], "pins.qt_modules", nonempty=True):
        _fail("pins.qt_modules", "no qt6-base")
    _match(p["plasma"], _UPSTREAM, "pins.plasma", "an upstream version")
    bounds = p["bounds"]
    if not isinstance(bounds, list) or len(bounds) != 2:
        _fail("pins.bounds", "not [min, max]")
    for i, bound in enumerate(bounds):
        _match(bound, _UPSTREAM, f"pins.bounds[{i}]", "an upstream version")
    low, high = bounds
    if vercmp(low, high) >= 0:
        _fail("pins.bounds", f"{bounds!r}: min is not below max (vercmp)")
    if not within(p["plasma"], (low, high)):
        _fail("pins.plasma", f"{p['plasma']} is outside pins.bounds [{low}, {high})")
    group = _versions(p["plasma_group"], "pins.plasma_group")
    held = set(_names(p["plasma_held_depends"], "pins.plasma_held_depends"))
    conflicts = set(_names(p["plasma_held_conflicts"], "pins.plasma_held_conflicts"))
    if held & conflicts:
        _fail("pins.plasma_held_depends", f"{sorted(held & conflicts)} also in conflicts")
    members, listed = set(group) - {"kwin"}, held | conflicts
    if listed != members:
        _fail(
            "pins.plasma_held_depends, pins.plasma_held_conflicts",
            f"unheld: {sorted(members - listed)}, not members: {sorted(listed - members)}",
        )
    for key in ("plasma_deps", "plasma_watched"):
        outside = set(_names(p[key], f"pins.{key}")) - held
        if outside:
            _fail(f"pins.{key}", f"{sorted(outside)} not in pins.plasma_held_depends")
    epochs = {name: v.split(":", 1)[0] for name, v in group.items() if ":" in v}
    if p["epoch"] != epochs:
        _fail("pins.epoch", f"{p['epoch']!r} is not {epochs!r}")
    so = p["so"]
    if not isinstance(so, dict):
        _fail("pins.so", "not a map of packages to sonames")
    for name, sonames in so.items():
        _match(name, _NAME, "pins.so", "a package name")
        _names(sonames, f"pins.so.{name}")
    return p


def _parse_records(value: object, *, allow_legacy: bool = False) -> dict[str, dict[str, str]]:
    if not isinstance(value, dict):
        _fail("records", "not a map of parts to their records")
    expected_parts = (
        LEGACY_PARTS
        if allow_legacy and "launcherentry" not in value
        else PARTS
    )
    missing = [part for part in expected_parts if part not in value]
    others = [part for part in value if part not in expected_parts]
    if missing or others:
        _fail("records", f"missing {missing}, not parts {others}")
    for part, record in value.items():
        if not isinstance(record, dict) or not record:
            _fail(f"records.{part}", "empty or not a map of keys to versions")
        for key, version in record.items():
            _match(key, _KEY, f"records.{part}", "a record key")
            _match(version, _PKGVER, f"records.{part}.{key}", "a version without an epoch")
    return value


def _parse_packages(
    value: object, r: int, *, expected_names: tuple[str, ...] = SET_NAMES
) -> list[Package]:
    if not isinstance(value, list):
        _fail("packages", "not a list")
    assert isinstance(value, list)
    out = []
    for i, p in enumerate(value):
        where = f"packages[{i}]"
        _keys(p, ("name", "version", "arch", "file", "sha256"), where)
        name = _match(p["name"], _NAME, f"{where}.name", "a package name")
        version = _match(p["version"], _FULL, f"{where}.version", "a version with a pkgrel")
        if version.rsplit("-", 1)[1] != str(r):
            _fail(f"{where}.version", f"{version} is not at the set's pkgrel {r}")
        if p["arch"] not in ("x86_64", "any"):
            _fail(f"{where}.arch", f"{p['arch']!r} is not x86_64 or any")
        expected_file = f"{name}-{version}-{p['arch']}.pkg.tar.zst"
        if p["file"] != expected_file:
            _fail(f"{where}.file", f"{p['file']!r} is not {expected_file}")
        _match(p["sha256"], _SHA256, f"{where}.sha256", "a sha256 (64 lowercase hex)")
        out.append(Package(**p))
    names = [p.name for p in out]
    twice = sorted({n for n in names if names.count(n) > 1})
    missing = [n for n in expected_names if n not in names]
    others = [n for n in names if n not in expected_names]
    if twice or missing or others:
        _fail(
            "packages",
            f"missing {missing}, more than once {twice}, not of a set {others}",
        )
    return out


def _parse_approval(value: object) -> list[Approval]:
    if not isinstance(value, list):
        _fail("approval", "not a list")
    assert isinstance(value, list)
    out = []
    for i, a in enumerate(value):
        where = f"approval[{i}]"
        _keys(
            a,
            ("repo", "commit", "context", "state", "description", "target_url", "created_at"),
            where,
        )
        _valid_repo(a["repo"], f"{where}.repo")
        _match(a["commit"], _COMMIT, f"{where}.commit", "a 40-hex commit")
        if not isinstance(a["context"], str) or not a["context"]:
            _fail(f"{where}.context", "empty or not a string")
        if a["state"] != "success":
            _fail(f"{where}.state", f"{a['state']!r}: only a success approves")
        for key in ("description", "target_url"):
            if a[key] is not None and not isinstance(a[key], str):
                _fail(f"{where}.{key}", "not a string or null")
        _time(a["created_at"], f"{where}.created_at")
        out.append(Approval(**a))
    return out


def load_manifest(text: str, *, allow_legacy: bool = False) -> Manifest:
    """Validate and decode a schema-1 set.json manifest."""
    d = _keys(load_json_strict(text, "set.json"), MANIFEST_KEYS, "")
    if type(d["schema"]) is not int or d["schema"] != 1:
        _fail("schema", f"{d['schema']!r}: expected schema 1")
    r = d["set"]
    if type(r) is not int or r < 101:
        _fail("set", f"{r!r} is not a set number >= 101")
    kind, target, built_from, signing = d["kind"], d["target"], d["built_from"], d["signing"]
    for key, allowed in (
        ("kind", KINDS),
        ("target", TARGETS),
        ("built_from", ("commit", "tag")),
        ("signing", SIGNINGS),
    ):
        if d[key] not in allowed:
            _fail(key, f"{d[key]!r} is not one of {list(allowed)}")
    sources = _parse_sources(d["sources"])
    if kind == "candidate" and built_from != "commit":
        _fail("built_from", "a candidate is built from its commits")
    if kind == "rebuild":
        if target != "extra":
            _fail("target", f"a rebuild targets extra, not {target}")
        if built_from != "tag":
            _fail("built_from", "a rebuild is built from signed tags")
        for name in ("kwin", "plasma_fusion"):
            if getattr(sources, name).tag is None:
                _fail(f"sources.{name}.tag", "a rebuild requires signed tags")
        if signing != "repo":
            _fail("signing", "a rebuild must be signed by the repository key")
    if sources.kwin.tag is None:
        _fail("sources.kwin.tag", "kwin tag is required")
    pins = _parse_pins(d["pins"])
    built_against = _versions(d["built_against"], "built_against")
    pinned = set(pins["qt_modules"]) | set(pins["plasma_held_depends"])
    if set(built_against) != pinned:
        _fail(
            "built_against",
            f"missing {sorted(pinned - set(built_against))}, "
            f"unexpected {sorted(set(built_against) - pinned)}",
        )
    records = _parse_records(d["records"], allow_legacy=allow_legacy)
    linked = _versions(d["linked"], "linked")
    image = _match(d["image"], _IMAGE, "image", "an image digest")
    expected_names = SET_NAMES if "launcherentry" in records else LEGACY_SET_NAMES
    packages = _parse_packages(d["packages"], r, expected_names=expected_names)
    run_url = _match(d["run_url"], _RUN_URL, "run_url", "a GitHub Actions run URL")
    built_at = _time(d["built_at"], "built_at")
    approval = _parse_approval(d["approval"])
    return Manifest(
        schema=1,
        set=r,
        kind=kind,
        target=target,
        built_from=built_from,
        signing=signing,
        sources=sources,
        pins=pins,
        built_against=built_against,
        records=records,
        linked=linked,
        image=image,
        packages=packages,
        run_url=run_url,
        built_at=built_at,
        approval=approval,
    )


def parse_expect(text: str) -> dict[str, str]:
    if text == "":
        return {}
    out: dict[str, str] = {}
    for pair in text.split(" "):
        m = _EXPECT_PAIR.fullmatch(pair)
        if not m:
            raise VerificationError(f"expect: {pair!r} is not NAME=VERSION")
        if m.group(1) in out:
            raise VerificationError(f"expect: duplicate module {m.group(1)}")
        out[m.group(1)] = m.group(2)
    canonical = " ".join(f"{name}={upstream(out[name])}" for name in sorted(out))
    if canonical != text:
        raise VerificationError(f"expect: {text!r} is not sorted canonical NAME=VERSION pairs")
    return out


def _regular_file(path: Path, label: str, usage: bool = False) -> Path:
    try:
        st = path.lstat()
    except OSError as exc:
        err = f"{label}: cannot access {path} ({exc})"
        raise (UsageError(err) if usage else VerificationError(err)) from None
    if not stat.S_ISREG(st.st_mode):
        err = f"{label}: {path} must be a regular file"
        raise (UsageError(err) if usage else VerificationError(err))
    return path


def resolve_key(repo_root: Path, key_file: Path | None, key_fp: str | None) -> tuple[Path, str]:
    """Resolve repository signing key path and pinned primary fingerprint."""
    if (key_file is None) != (key_fp is None):
        raise UsageError("--key-file and --key-fp must be passed together")
    if key_file is not None and key_fp is not None:
        if not _FPR.fullmatch(key_fp):
            raise UsageError("--key-fp must be 40 uppercase hex digits")
        if key_fp == RELEASE_FPR:
            raise VerificationError(
                f"refusing owner release key fingerprint {RELEASE_FPR}"
            )
        return _regular_file(key_file, "--key-file"), key_fp

    doc_path = _regular_file(repo_root / "docs/RELEASING.md", "docs/RELEASING.md")
    asc_path = _regular_file(
        repo_root / ".github/arch-repo-signing-key.asc",
        ".github/arch-repo-signing-key.asc",
    )
    doc_lines = doc_path.read_text(encoding="utf-8").splitlines()
    matches = [line for line in doc_lines if _RELEASING_LINE.match(line)]
    if len(matches) != 1:
        raise VerificationError(
            f"{doc_path}: expected exactly one 'Arch repository key:' line, found {len(matches)}"
        )
    pin_match = _RELEASING_PIN.fullmatch(matches[0])
    if not pin_match:
        raise VerificationError(
            f"{doc_path}: malformed Arch repository key line"
        )
    pin = pin_match.group(1)
    if pin == RELEASE_FPR:
        raise VerificationError(
            f"{doc_path}: Arch repository key must not be the release key {RELEASE_FPR}"
        )
    return asc_path, pin


class KeyVerifier:
    """Strict detached signature verifier over a single pinned public primary key."""

    def __init__(self, key_path: Path, pin: str, home: Path):
        if pin == RELEASE_FPR or not _FPR.fullmatch(pin):
            raise VerificationError(f"refused key fingerprint {pin!r}")
        self.pin = pin
        self.home = home
        armored = key_path.read_bytes()
        if not armored.startswith(b"-----BEGIN PGP PUBLIC KEY BLOCK-----"):
            raise VerificationError(f"{key_path.name}: expected an ASCII-armored public key")
        if b"PRIVATE KEY" in armored:
            raise VerificationError(f"{key_path.name}: secret key material refused")

        env = {"GNUPGHOME": str(home), "LC_ALL": "C"}
        gpg = ["gpg", "--no-options", "--batch", "--no-autostart", "--homedir", str(home)]
        try:
            listing = subprocess.run(
                [*gpg, "--with-colons", "--show-keys"],
                input=armored,
                capture_output=True,
                env=env,
                check=True,
            ).stdout.decode("utf-8", errors="replace")
        except (OSError, subprocess.SubprocessError) as exc:
            raise VerificationError(f"{key_path.name}: gpg --show-keys failed ({exc})") from None

        rows = [row.split(":") for row in listing.splitlines()]
        keys_listed = [row for row in rows if row[0] in ("pub", "sub", "sec", "ssb")]
        if (
            [row[0] for row in keys_listed] != ["pub"]
            or keys_listed[0][1] in ("r", "e", "d", "i")
            or [row[9] for row in rows if row[0] == "fpr"] != [pin]
        ):
            raise VerificationError(
                f"{key_path.name}: is not exactly one valid public primary key {pin}"
            )

        try:
            subprocess.run(
                [*gpg, "--import"],
                input=armored,
                capture_output=True,
                env=env,
                check=True,
            )
            exported = subprocess.run(
                [*gpg, "--armor", "--export", pin],
                capture_output=True,
                env=env,
                check=True,
            ).stdout
            if exported != armored:
                raise VerificationError(
                    f"{key_path.name}: expected canonical armored public key without trailing data"
                )
            dearmored = subprocess.run(
                [*gpg, "--dearmor"],
                input=armored,
                capture_output=True,
                env=env,
                check=True,
            ).stdout
        except (OSError, subprocess.SubprocessError) as exc:
            raise VerificationError(f"{key_path.name}: gpg keyring setup failed ({exc})") from None

        self.keyring = home / "repository.gpg"
        self.keyring.write_bytes(dearmored)

    def check(self, signature: Path, data: Path, label: str) -> None:
        env = {"GNUPGHOME": str(self.home), "LC_ALL": "C"}
        try:
            result = subprocess.run(
                [
                    "gpgv",
                    "--homedir",
                    str(self.home),
                    "--keyring",
                    str(self.keyring),
                    "--status-fd",
                    "1",
                    "--",
                    str(signature),
                    str(data),
                ],
                capture_output=True,
                env=env,
            )
        except OSError as exc:
            raise VerificationError(f"{label}: gpgv failed to start ({exc})") from None

        lines = [
            line.split()
            for line in result.stdout.decode("utf-8", errors="replace").splitlines()
            if line.startswith("[GNUPG:] ")
        ]
        codes = [line[1] for line in lines if len(line) > 1]
        good = [line for line in lines if line[1:2] == ["GOODSIG"] and len(line) > 2]
        valid = [line for line in lines if line[1:2] == ["VALIDSIG"] and len(line) == 12]
        if (
            result.returncode
            or codes.count("NEWSIG") != 1
            or codes.count("GOODSIG") != 1
            or codes.count("VALIDSIG") != 1
            or len(good) != 1
            or len(valid) != 1
            or (REFUSED_GPGV & set(codes))
            or valid[0][2] != self.pin
            or valid[0][11] != self.pin
            or valid[0][10] != "00"
            or not self.pin.endswith(good[0][2])
        ):
            raise VerificationError(
                f"{label}: invalid signature (expected one binary signature by {self.pin})"
            )


def _kill_gpg_daemons(home: Path) -> None:
    try:
        subprocess.run(
            ["gpgconf", "--homedir", str(home), "--kill", "all"],
            capture_output=True,
            env={"GNUPGHOME": str(home), "LC_ALL": "C"},
            timeout=15,
        )
    except (OSError, subprocess.SubprocessError):
        pass


def _is_allowed_url(
    url: str,
    allow_local: bool,
    require_https_only: bool = False,
    allow_file: bool | None = None,
    allow_query_fragment: bool = False,
) -> str:
    if allow_file is None:
        allow_file = allow_local
    if any(ord(c) < 32 or ord(c) == 127 or c.isspace() for c in url):
        raise UsageError(f"invalid URL {url!r}: control characters or whitespace")
    try:
        parsed = urllib.parse.urlsplit(url)
        hostname = parsed.hostname
    except ValueError as exc:
        raise UsageError(f"invalid URL {url!r}: {exc}") from None
    if not allow_query_fragment and (parsed.query or parsed.fragment):
        raise UsageError(f"URL must not carry query or fragment: {url!r}")
    if parsed.scheme == "https":
        if not parsed.netloc or not hostname or parsed.username or parsed.password:
            raise UsageError(f"invalid https URL: {url!r}")
        return url if allow_query_fragment else url.rstrip("/")
    if not require_https_only and allow_local:
        if parsed.scheme == "http":
            host = (hostname or "").lower()
            if host in ("127.0.0.1", "localhost", "::1") and not (
                parsed.username or parsed.password
            ):
                return url if allow_query_fragment else url.rstrip("/")
            raise UsageError(f"http:// requires https:// except local loopback: {url!r}")
        if allow_file and parsed.scheme == "file":
            if parsed.netloc not in ("", "localhost") or not parsed.path:
                raise UsageError(f"invalid file:// URL: {url!r}")
            return url.rstrip("/")
    raise UsageError(f"URL must use https:// (got {url!r})")


def fetch_bytes(url: str, allow_local: bool) -> bytes:
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme == "file":
        local_path = Path(urllib.request.url2pathname(parsed.path))
        if not local_path.is_file():
            raise VerificationError(f"missing asset {url}")
        data = local_path.read_bytes()
        if len(data) > MAX_FETCH_BYTES:
            raise VerificationError(f"{url}: exceeds {MAX_FETCH_BYTES} bytes")
        return data

    class CheckedRedirectHandler(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, req, fp, code, msg, headers, newurl):
            _is_allowed_url(
                newurl,
                allow_local,
                allow_file=False,
                allow_query_fragment=True,
            )
            return super().redirect_request(req, fp, code, msg, headers, newurl)

    opener = urllib.request.build_opener(CheckedRedirectHandler)
    req = urllib.request.Request(url, headers={"User-Agent": "plasma-fusion-full-lane-tool/1"})
    try:
        with opener.open(req, timeout=60) as resp:
            data = resp.read(MAX_FETCH_BYTES + 1)
    except (urllib.error.URLError, OSError, ValueError) as exc:
        raise VerificationError(f"failed to fetch {url}: {exc}") from None
    if len(data) > MAX_FETCH_BYTES:
        raise VerificationError(f"{url}: exceeds {MAX_FETCH_BYTES} bytes")
    return data


def database_entries(path: Path) -> dict[str, dict[str, list[str]]]:
    """Parse a pacman repo-add database tar archive keyed by %FILENAME%."""
    entries: dict[str, dict[str, list[str]]] = {}
    raw_bytes = path.read_bytes()
    fileobj: io.BytesIO | None = None
    mode = "r:*"
    if raw_bytes.startswith(b"\x28\xb5\x2f\xfd"):
        try:
            proc = subprocess.run(
                ["zstd", "-dc", "--", str(path)],
                capture_output=True,
                check=True,
            )
            fileobj = io.BytesIO(proc.stdout)
            mode = "r:"
        except (OSError, subprocess.SubprocessError) as exc:
            raise VerificationError(f"{path.name}: cannot decompress zstd db ({exc})") from None

    try:
        tar = tarfile.open(fileobj=fileobj, name=None if fileobj else str(path), mode=mode)
    except tarfile.TarError as exc:
        raise VerificationError(f"{path.name}: invalid database archive ({exc})") from None

    with tar:
        for member in tar:
            parts = member.name.split("/")
            if member.isdir() and len(parts) == 1:
                continue
            if not member.isfile() or len(parts) != 2 or parts[1] not in ("desc", "files"):
                raise VerificationError(f"{path.name}: unexpected entry {member.name!r}")
            if parts[1] == "files":
                continue
            extracted = tar.extractfile(member)
            if extracted is None:
                raise VerificationError(f"{path.name}: unreadable entry {member.name!r}")
            fields: dict[str, list[str]] = {}
            for block in extracted.read().decode("utf-8").split("\n\n"):
                lines = block.strip("\n").split("\n")
                if lines and lines[0].startswith("%"):
                    if lines[0] in fields:
                        raise VerificationError(f"{path.name}: {lines[0]} twice in one entry")
                    fields[lines[0]] = lines[1:]
            names = fields.get("%FILENAME%")
            if not names or len(names) != 1 or names[0] in entries:
                raise VerificationError(f"{path.name}: unexpected package entry")
            entries[names[0]] = fields
    return entries


def verify_db_matches_manifest(
    entries: dict[str, dict[str, list[str]]],
    manifest: Manifest,
    db_label: str,
) -> None:
    packages = {p.file: p for p in manifest.packages}
    if entries.keys() != packages.keys():
        raise VerificationError(
            f"{db_label} entries differ from manifest: "
            f"missing {sorted(packages.keys() - entries.keys())}, "
            f"extra {sorted(entries.keys() - packages.keys())}"
        )
    for fname, pkg in packages.items():
        got = (
            entries[fname].get("%SHA256SUM%"),
            entries[fname].get("%NAME%"),
            entries[fname].get("%VERSION%"),
        )
        want = ([pkg.sha256], [pkg.name], [pkg.version])
        if got != want:
            raise VerificationError(
                f"{db_label}: {fname} metadata {got!r} differs from manifest {want!r}"
            )


def _manifest_set_names(manifest: Manifest) -> tuple[str, ...]:
    return tuple(p.name for p in manifest.packages)


def _manifest_pf_names(manifest: Manifest) -> tuple[str, ...]:
    return tuple(
        p.name for p in manifest.packages if p.name not in ("kwin-fusion", "plasma-fusion-full")
    )


def _check_manifest_tags(manifest: Manifest) -> None:
    packages = {p.name: p for p in manifest.packages}
    kwin_tag = manifest.sources.kwin.tag
    assert kwin_tag is not None
    kwin_pkgver = pf_pkgver_of_tag(kwin_tag)
    want_kwin = f"{kwin_pkgver}-{manifest.set}"
    if packages["kwin-fusion"].version != want_kwin:
        raise VerificationError(
            f"kwin-fusion version {packages['kwin-fusion'].version} does not match "
            f"tag {kwin_tag} ({want_kwin})"
        )
    pf_tag = manifest.sources.plasma_fusion.tag
    if not pf_tag:
        raise VerificationError(
            f"set {manifest.set} names no sources.plasma_fusion.tag"
        )
    if not pf_tag.startswith("v"):
        raise VerificationError(f"sources.plasma_fusion.tag {pf_tag!r} must start with v")
    want_pf = f"{pf_tag[1:]}-{manifest.set}"
    for name in _manifest_pf_names(manifest):
        if packages[name].version != want_pf:
            raise VerificationError(
                f"{name} version {packages[name].version} does not match tag {pf_tag} "
                f"({want_pf})"
            )


def _check_artifact_record(
    data: bytes,
    sig_path: Path,
    json_path: Path,
    verifier: KeyVerifier,
    repo: str,
    number: int,
) -> dict:
    name = f"artifact-{number}.json"
    verifier.check(sig_path, json_path, name)
    record = load_json_strict(data.decode("utf-8"), name)
    if not isinstance(record, dict) or sorted(record) != list(RECORD_FIELDS):
        raise VerificationError(f"{name}: does not hold exact RECORD_FIELDS")
    if (json.dumps(record, indent=2, sort_keys=True) + "\n").encode("utf-8") != data:
        raise VerificationError(f"{name}: not in canonical JSON form")
    for key in ("set", "run_id", "run_attempt", "artifact_id"):
        if type(record[key]) is not int or record[key] <= 0:
            raise VerificationError(f"{name}: {key} is not a positive integer")
    for key, pattern in (
        ("repository", _REPO),
        ("head_sha", _COMMIT),
        ("artifact_sha256", _SHA256),
        ("manifest_sha256", _SHA256),
        ("database_sha256", _SHA256),
    ):
        val = record[key]
        if not (isinstance(val, str) and pattern.fullmatch(val)):
            raise VerificationError(f"{name}: {key} is malformed")
    signed = record["signed_files_sha256"]
    if not (
        isinstance(signed, dict)
        and all(
            isinstance(k, str) and isinstance(v, str) and _SHA256.fullmatch(v)
            for k, v in signed.items()
        )
    ):
        raise VerificationError(f"{name}: signed_files_sha256 is malformed")
    inputs = record["inputs"]
    if not (
        isinstance(inputs, dict)
        and all(isinstance(k, str) and isinstance(v, str) for k, v in inputs.items())
    ):
        raise VerificationError(f"{name}: inputs must be string values")
    unknown = sorted(set(inputs) - {*REQUIRED_INPUTS, *BLANKABLE_INPUTS})
    missing = [key for key in REQUIRED_INPUTS if key not in inputs]
    if unknown or missing:
        raise VerificationError(f"{name}: unknown inputs {unknown} or missing {missing}")
    if record["repository"] != repo or record["set"] != number:
        raise VerificationError(
            f"{name}: binds {record['repository']} set {record['set']}, not {repo} set {number}"
        )
    return record


def _check_candidate_binding(
    manifest: Manifest,
    set_bytes: bytes,
    set_db_bytes: bytes,
    record: dict,
    repo: str,
    db_name: str,
) -> None:
    n = manifest.set
    if sha256_hex(set_bytes) != record["manifest_sha256"]:
        raise VerificationError(f"set-{n}.json sha256 differs from artifact-{n}.json")
    if sha256_hex(set_db_bytes) != record["database_sha256"]:
        raise VerificationError(f"set-{n}.db sha256 differs from artifact-{n}.json")
    if manifest.run_url != f"https://github.com/{repo}/actions/runs/{record['run_id']}":
        raise VerificationError(f"set-{n}.json run_url does not match record run_id")
    inputs = record["inputs"]
    if not inputs.get("pf_tag"):
        raise VerificationError(f"artifact-{n}.json inputs lacks pf_tag")
    if (inputs["kind"], inputs["target"], inputs["signing"]) != (
        manifest.kind,
        manifest.target,
        manifest.signing,
    ):
        raise VerificationError(f"artifact-{n}.json inputs kind/target/signing differ from set-{n}")
    if inputs.get("live_set", ""):
        raise VerificationError(f"artifact-{n}.json inputs unexpectedly carries live_set")
    parse_expect(inputs.get("expect", ""))
    recipes_commit = inputs.get("recipes_commit") or manifest.sources.recipes.commit
    expected_sources = Sources(
        kwin=Source(KWIN_REPO, inputs["kwin_commit"], inputs["kwin_tag"]),
        plasma_fusion=Source(PF_REPO, inputs["pf_commit"], inputs.get("pf_tag") or None),
        recipes=Source(PF_REPO, recipes_commit, None),
    )
    if expected_sources != manifest.sources:
        raise VerificationError(f"artifact-{n}.json inputs sources differ from set-{n}.json")
    expected_signed = {
        f"{db_name}.db.sig",
        f"{db_name}.files",
        f"{db_name}.files.sig",
        *(f"{p.file}.sig" for p in manifest.packages),
    }
    if set(record["signed_files_sha256"]) != expected_signed:
        raise VerificationError(
            f"artifact-{n}.json signed_files_sha256 keys differ from expected set files"
        )


def _emit_verified_output(
    out_dir: Path,
    mode: str,
    manifest: Manifest,
    manifest_dict: dict,
    db_name: str,
    guest_target: str,
    server: str,
    status_targets: list[str],
) -> None:
    pkgs = {p.name: p for p in manifest.packages}
    kwin_version = pkgs["kwin-fusion"].version
    kwin_tag = manifest.sources.kwin.tag or ""
    pf_version = pkgs["plasma-fusion"].version
    payload = {
        "mode": mode,
        "set": manifest.set,
        "db": db_name,
        "kind": manifest.kind,
        "target": manifest.target,
        "guest_target": guest_target,
        "server": server,
        "kwin_version": kwin_version,
        "kwin_tag": kwin_tag,
        "pf_version": pf_version,
        "status_targets": status_targets,
        "manifest": manifest_dict,
    }
    (out_dir / "verified.json").write_text(
        json.dumps(payload, indent=2) + "\n",
        encoding="utf-8",
    )
    kv_pairs = (
        ("SET", str(manifest.set)),
        ("DB", db_name),
        ("KIND", manifest.kind),
        ("TARGET", manifest.target),
        ("GUEST_TARGET", guest_target),
        ("KWIN_VERSION", kwin_version),
        ("KWIN_TAG", kwin_tag),
        ("PF_VERSION", pf_version),
        ("STATUS_TARGETS", " ".join(status_targets)),
    )
    for key, val in kv_pairs:
        print(f"{key}={shlex.quote(val)}")


def _parse_set_arg(raw_set: str | None) -> int | None:
    if raw_set is None:
        return None
    if not _DECIMAL.fullmatch(raw_set) or int(raw_set) < 101:
        raise UsageError(f"--set must be an integer >= 101, got {raw_set!r}")
    return int(raw_set)


def cmd_verify_candidate(args: argparse.Namespace) -> int:
    if args.db not in CANDIDATE_DBS:
        raise UsageError(f"--db must be one of {CANDIDATE_DBS}, got {args.db!r}")
    _validate_repo_slug(args.repo, "--repo", UsageError)
    server = _is_allowed_url(args.server, args.allow_local_url)
    pinned_set = _parse_set_arg(args.set)
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    key_path, key_fp = resolve_key(Path(args.repo_root), args.key_file, args.key_fp)

    with TemporaryDirectory(prefix="pf-verify-cand-") as scratch:
        home = Path(scratch) / "gnupg"
        home.mkdir(mode=0o700)
        try:
            verifier = KeyVerifier(key_path, key_fp, home)
            if pinned_set is None:
                cur_bytes = fetch_bytes(f"{server}/current-{args.db}.json", args.allow_local_url)
                cur = load_json_strict(cur_bytes.decode("utf-8"), f"current-{args.db}.json")
                if not isinstance(cur, dict) or type(cur.get("set")) is not int or cur["set"] < 101:
                    raise VerificationError(f"current-{args.db}.json has invalid set number")
                r = cur["set"]
            else:
                r = pinned_set

            assets = (
                f"set-{r}.json",
                f"set-{r}.db",
                f"artifact-{r}.json",
                f"artifact-{r}.json.sig",
                f"{args.db}.db",
                f"{args.db}.db.sig",
            )
            downloaded: dict[str, bytes] = {}
            for name in assets:
                data = fetch_bytes(f"{server}/{name}", args.allow_local_url)
                (out_dir / name).write_bytes(data)
                downloaded[name] = data

            record = _check_artifact_record(
                downloaded[f"artifact-{r}.json"],
                out_dir / f"artifact-{r}.json.sig",
                out_dir / f"artifact-{r}.json",
                verifier,
                args.repo,
                r,
            )
            set_text = downloaded[f"set-{r}.json"].decode("utf-8")
            manifest = load_manifest(set_text, allow_legacy=getattr(args, "allow_legacy", False))
            if manifest.set != r:
                raise VerificationError(f"set-{r}.json describes set {manifest.set}, not {r}")
            if manifest.signing != "repo":
                raise VerificationError(f"set {r} signing is {manifest.signing!r}, expected 'repo'")
            if manifest.kind != "candidate":
                raise VerificationError(f"set {r} kind is {manifest.kind!r}, expected 'candidate'")
            if candidate_db(manifest.target) != args.db:
                raise VerificationError(
                    f"set {r} target {manifest.target!r} does not belong in {args.db}"
                )

            _check_manifest_tags(manifest)
            _check_candidate_binding(
                manifest,
                downloaded[f"set-{r}.json"],
                downloaded[f"set-{r}.db"],
                record,
                args.repo,
                args.db,
            )

            if sha256_hex(downloaded[f"{args.db}.db"]) != record["database_sha256"]:
                raise VerificationError(
                    f"{args.db}.db differs from set-{r}.db (candidates alias moved)"
                )
            want_sig_sha = record["signed_files_sha256"][f"{args.db}.db.sig"]
            if sha256_hex(downloaded[f"{args.db}.db.sig"]) != want_sig_sha:
                raise VerificationError(
                    f"{args.db}.db.sig differs from artifact-{r}.json signed_files_sha256"
                )
            verifier.check(
                out_dir / f"{args.db}.db.sig",
                out_dir / f"{args.db}.db",
                f"{args.db}.db",
            )
            entries = database_entries(out_dir / f"{args.db}.db")
            verify_db_matches_manifest(entries, manifest, f"{args.db}.db")
        finally:
            _kill_gpg_daemons(home)

    manifest_dict = load_json_strict(set_text, f"set-{r}.json")
    assert isinstance(manifest_dict, dict)
    targets = list(
        dict.fromkeys(
            f"{src.repo}@{src.commit}"
            for src in (
                manifest.sources.kwin,
                manifest.sources.plasma_fusion,
                manifest.sources.recipes,
            )
        )
    )
    _emit_verified_output(
        out_dir, "candidate", manifest, manifest_dict, args.db, manifest.target, server, targets
    )
    return EXIT_OK


def cmd_verify_live(args: argparse.Namespace) -> int:
    if not _NAME.fullmatch(args.db):
        raise UsageError(f"invalid --db section name: {args.db!r}")
    server = _is_allowed_url(args.server, args.allow_local_url)
    pinned_set = _parse_set_arg(args.set)
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    key_path, key_fp = resolve_key(Path(args.repo_root), args.key_file, args.key_fp)

    with TemporaryDirectory(prefix="pf-verify-live-") as scratch:
        home = Path(scratch) / "gnupg"
        home.mkdir(mode=0o700)
        try:
            verifier = KeyVerifier(key_path, key_fp, home)
            assets = ("set.json", f"{args.db}.db", f"{args.db}.db.sig")
            downloaded: dict[str, bytes] = {}
            for name in assets:
                data = fetch_bytes(f"{server}/{name}", args.allow_local_url)
                (out_dir / name).write_bytes(data)
                downloaded[name] = data

            verifier.check(
                out_dir / f"{args.db}.db.sig",
                out_dir / f"{args.db}.db",
                f"{args.db}.db",
            )
            entries = database_entries(out_dir / f"{args.db}.db")
            set_text = downloaded["set.json"].decode("utf-8")
            manifest = load_manifest(set_text, allow_legacy=getattr(args, "allow_legacy", False))
            if manifest.signing != "repo":
                raise VerificationError(
                    f"live set {manifest.set} signing is {manifest.signing!r}, expected 'repo'"
                )
            if manifest.target not in ("extra", "testing"):
                raise VerificationError(
                    f"live set {manifest.set} target {manifest.target!r} is refused "
                    "(not extra/testing)"
                )
            if manifest.kind == "candidate" and not manifest.approval:
                raise VerificationError(
                    f"live set {manifest.set} is a candidate without approval"
                )
            if pinned_set is not None and manifest.set != pinned_set:
                raise VerificationError(
                    f"live set is {manifest.set}, expected pinned set {pinned_set}"
                )
            if args.require_rebuild and manifest.kind != "rebuild":
                raise VerificationError(
                    f"live set {manifest.set} has kind={manifest.kind!r}, expected 'rebuild'"
                )
            _check_manifest_tags(manifest)
            verify_db_matches_manifest(entries, manifest, f"{args.db}.db")
        finally:
            _kill_gpg_daemons(home)

    manifest_dict = load_json_strict(set_text, "set.json")
    assert isinstance(manifest_dict, dict)
    kwin_target = f"{manifest.sources.kwin.repo}@{manifest.sources.kwin.commit}"
    _emit_verified_output(
        out_dir, "live", manifest, manifest_dict, args.db, "extra", server, [kwin_target]
    )
    return EXIT_OK


def parse_pacman_info(text: str) -> list[dict[str, str]]:
    """Parse pacman -Qi / -Si blocks keeping continuation lines per field."""
    blocks: list[dict[str, str]] = []
    current: dict[str, str] = {}
    active_key: str | None = None
    for line in text.splitlines():
        if not line.strip():
            if current:
                blocks.append(current)
                current = {}
                active_key = None
            continue
        if line[0] != " ":
            label, sep, value = line.partition(":")
            if sep:
                active_key = label.strip()
                current[active_key] = value.strip()
            else:
                active_key = None
        elif active_key is not None:
            current[active_key] = (current[active_key] + " " + line.strip()).strip()
    if current:
        blocks.append(current)
    return blocks


def _split_dep_field(raw: str | None) -> list[str]:
    if not raw or raw == "None":
        return []
    return raw.split()


def parse_gate_pacman_names(text: str) -> list[str]:
    """Read DB_PACKAGES[pacman] identically to packaging/arch/full-repo/recipe-read.sh."""
    matches = [line for line in text.splitlines() if _GATE_LINE.match(line)]
    if len(matches) != 1:
        raise VerificationError(
            f"gate.sh: expected one DB_PACKAGES[pacman]= line, found {len(matches)}"
        )
    m = _GATE_ASSIGN.fullmatch(matches[0])
    if not m:
        raise VerificationError("gate.sh: malformed DB_PACKAGES[pacman] assignment")
    names = m.group(1).split()
    if not names:
        raise VerificationError("gate.sh: DB_PACKAGES[pacman] names nothing")
    for name in names:
        if not _NAME.fullmatch(name):
            raise VerificationError(f"gate.sh: {name!r} is not a package name")
    return names


def _parse_pkg_versions(text: str, label: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for line in text.splitlines():
        s = line.strip()
        if not s:
            continue
        parts = s.split()
        if len(parts) != 2 or not _NAME.fullmatch(parts[0]):
            raise VerificationError(f"{label}: malformed package line {line!r}")
        if parts[0] in out:
            raise VerificationError(f"{label}: duplicate package {parts[0]}")
        out[parts[0]] = parts[1]
    return out


def _parse_pacman_log(
    text: str, expected_pkgs: dict[str, str]
) -> tuple[bool, str]:
    """Verify exactly one complete transaction installed/upgraded all nine packages."""
    complete_txs: list[dict[str, str]] = []
    incomplete_txs: list[dict[str, str]] = []
    current_tx: dict[str, str] | None = None
    stray_events: list[str] = []

    for line in text.splitlines():
        if "[ALPM] transaction started" in line:
            if current_tx is not None:
                incomplete_txs.append(current_tx)
            current_tx = {}
            continue
        if "[ALPM] transaction completed" in line:
            if current_tx is None:
                return False, "orphan [ALPM] transaction completed line"
            complete_txs.append(current_tx)
            current_tx = None
            continue
        m = _ALPM_EVENT.search(line)
        if not m:
            continue
        action, pkg, detail = m.groups()
        if pkg not in expected_pkgs:
            continue
        if current_tx is None:
            stray_events.append(f"{action} {pkg}")
            continue
        if action in ("installed", "upgraded", "reinstalled"):
            new_ver = detail.split(" -> ", 1)[-1].strip()
            current_tx[pkg] = new_ver
        elif action in ("removed", "downgraded"):
            current_tx[pkg] = f"{action.upper()}:{detail.strip()}"

    if current_tx is not None:
        incomplete_txs.append(current_tx)
    if stray_events:
        return False, f"package events outside transaction: {stray_events}"
    incomplete_carrying = [sorted(tx) for tx in incomplete_txs if tx]
    if incomplete_carrying:
        return False, f"incomplete/aborted pacman transaction carrying {incomplete_carrying}"
    set_txs = [tx for tx in complete_txs if any(p in expected_pkgs for p in tx)]
    n_expected = len(expected_pkgs)
    if len(set_txs) != 1:
        return False, f"expected 1 transaction for the {n_expected}-package set, found {len(set_txs)}"
    tx = set_txs[0]
    mismatches = [
        f"{name} (got {tx.get(name)!r}, want {ver!r})"
        for name, ver in sorted(expected_pkgs.items())
        if tx.get(name) != ver
    ]
    if mismatches:
        return False, (
            f"transaction did not install/upgrade all {n_expected} packages: "
            f"{', '.join(mismatches)}"
        )
    return True, f"single pacman transaction installed/upgraded all {n_expected} packages"


def _check_xdata_binding(xdata_text: str, manifest: Manifest) -> tuple[bool, str, bool]:
    """Validate per-package %XDATA% bindings; return (ok, detail, set_mismatch)."""
    xdata = load_json_strict(xdata_text, "xdata.json")
    if not isinstance(xdata, dict):
        raise VerificationError("xdata.json is not a JSON object")
    r = manifest.set
    sources = manifest.sources
    set_names = _manifest_set_names(manifest)
    bad_xdata: list[str] = []
    set_mismatch = False
    for pkg_name in set_names:
        entries = xdata.get(pkg_name)
        if not isinstance(entries, list) or not all(isinstance(x, str) for x in entries):
            bad_xdata.append(f"{pkg_name}: missing/invalid %XDATA%")
            continue
        if pkg_name == "kwin-fusion":
            src = sources.kwin
        elif pkg_name == "plasma-fusion-full":
            src = sources.recipes
        else:
            src = sources.plasma_fusion
        set_vals = [x for x in entries if x.startswith("set=")]
        if set_vals and set_vals != [f"set={r}"]:
            set_mismatch = True
        for key, want_val in (
            ("set", str(r)),
            ("source", f"{src.repo}@{src.commit}"),
            ("recipes", sources.recipes.commit),
        ):
            vals = [x for x in entries if x.startswith(f"{key}=")]
            if vals != [f"{key}={want_val}"]:
                bad_xdata.append(f"{pkg_name}: {key}={vals!r} != {want_val!r}")
    detail = (
        f"all {len(set_names)} packages bind set={r}" if not bad_xdata else "; ".join(bad_xdata)
    )
    return not bad_xdata, detail, set_mismatch


def _check_policy(pol_text: str, expected_db: str, expected_server: str) -> tuple[bool, str]:
    """Validate pacman.conf repo order, Server URL, and SigLevel policy."""
    pol = load_json_strict(pol_text, "policy.json")
    if not isinstance(pol, dict):
        raise VerificationError("policy.json is not a JSON object")
    bad_pol: list[str] = []
    if pol.get("error"):
        bad_pol.append(f"pacman-conf error: {pol['error']}")
    repo_list = pol.get("repo_list")
    if not (isinstance(repo_list, list) and repo_list and repo_list[0] == expected_db):
        bad_pol.append(f"repo_list {repo_list!r} does not start with {expected_db!r}")
    servers = pol.get("server")
    if not (
        isinstance(servers, list)
        and len(servers) == 1
        and isinstance(servers[0], str)
        and servers[0].rstrip("/") == expected_server.rstrip("/")
    ):
        bad_pol.append(f"server {servers!r} != [{expected_server!r}]")
    if pol.get("section_siglevel") != []:
        bad_pol.append(f"section_siglevel {pol.get('section_siglevel')!r} != []")
    if pol.get("global_siglevel") != GLOBAL_SIGLEVEL:
        bad_pol.append(f"global_siglevel {pol.get('global_siglevel')!r}")
    detail = f"leading [{expected_db}]" if not bad_pol else "; ".join(bad_pol)
    return not bad_pol, detail


def _parse_qi_blocks(
    qi_text: str, expected_pkgs: dict[str, str]
) -> tuple[dict[str, dict[str, str]], bool, str, bool]:
    """Parse pacman -Qi blocks and check the 9 expected set packages."""
    qi_by_name: dict[str, dict[str, str]] = {}
    for block in parse_pacman_info(qi_text):
        pkg_name = block.get("Name", "")
        if not pkg_name:
            continue
        if pkg_name in qi_by_name:
            return {}, False, f"duplicate entry for {pkg_name}", True
        qi_by_name[pkg_name] = block

    expected_names = tuple(expected_pkgs)
    missing_qi = [n for n in expected_names if n not in qi_by_name]
    wrong_ver_qi = [
        f"{n}: {qi_by_name[n].get('Version')!r}"
        for n in expected_names
        if n in qi_by_name and qi_by_name[n].get("Version") != expected_pkgs[n]
    ]
    if missing_qi or wrong_ver_qi:
        return qi_by_name, False, f"missing {missing_qi}, wrong version {wrong_ver_qi}", False
    return qi_by_name, True, f"all {len(expected_names)} packages present", False


def _check_qt_pins(
    qi_by_name: dict[str, dict[str, str]],
    qt_text: str,
    pkgs_text: str | None,
    manifest: Manifest,
) -> tuple[bool, str]:
    """Verify whole-set Qt pins across compiled packages and plasma-fusion."""
    qt_source = qt_text if qt_text.strip() else (pkgs_text or "")
    installed_qt = _parse_pkg_versions(qt_source, "qt-versions.txt")
    modules = manifest.pins["qt_modules"]
    built_against = manifest.built_against
    qt_errors: list[str] = []
    for mod in modules:
        if mod not in installed_qt:
            qt_errors.append(f"{mod} not installed")
        elif upstream(installed_qt[mod]) != built_against[mod]:
            qt_errors.append(
                f"installed {mod}={installed_qt[mod]} != built_against {built_against[mod]}"
            )

    pinned_mods: dict[str, str] = {}
    want_qt_base = built_against["qt6-base"]
    for pkg_name in _manifest_set_names(manifest):
        block = qi_by_name.get(pkg_name)
        if not block:
            continue
        deps = _split_dep_field(block.get("Depends On"))
        compiled = pkg_name in COMPILED_SET_NAMES
        has_qt_base_pin = False
        for dep_text in deps:
            dep = parse_dep(dep_text)
            if dep.name not in modules:
                continue
            if not dep.op:
                if not (pkg_name == "plasma-fusion" and dep.name == "qt6-declarative"):
                    qt_errors.append(f"{pkg_name}: unpinned Qt dependency {dep_text}")
                continue
            want = built_against[dep.name]
            if dep.op != "=" or dep.version != want:
                qt_errors.append(f"{pkg_name}: {dep_text} != {dep.name}={want}")
            else:
                pinned_mods[dep.name] = want
                if dep.name == "qt6-base" and compiled:
                    has_qt_base_pin = True
        if compiled and not has_qt_base_pin:
            qt_errors.append(f"{pkg_name}: missing qt6-base={want_qt_base}")
    unpinned = sorted(set(modules) - pinned_mods.keys())
    if unpinned:
        qt_errors.append(f"no package pins Qt modules {unpinned}")
    detail = f"all {len(modules)} Qt modules pinned" if not qt_errors else "; ".join(qt_errors)
    return not qt_errors, detail


def _check_kwin_plasma_deps(
    qi_by_name: dict[str, dict[str, str]], pins: dict
) -> tuple[bool, str]:
    """Verify kwin-fusion holds >=low and <high bounds for every pins.plasma_deps entry."""
    kwin_deps = set(_split_dep_field(qi_by_name["kwin-fusion"].get("Depends On")))
    low, high = pins["bounds"]
    epochs = pins["epoch"]
    missing_pdeps: list[str] = []
    for dep_name in pins["plasma_deps"]:
        ep = epochs.get(dep_name, "")
        prefix = f"{ep}:" if ep and ep != "0" else ""
        for req in (f"{dep_name}>={prefix}{low}", f"{dep_name}<{prefix}{high}"):
            if req not in kwin_deps:
                missing_pdeps.append(req)
    detail = (
        f"{len(pins['plasma_deps'])} bounds held"
        if not missing_pdeps
        else f"missing {', '.join(missing_pdeps)}"
    )
    return not missing_pdeps, detail


def _check_plasma_group_holds(
    qi_by_name: dict[str, dict[str, str]],
    group_text: str,
    si_text: str,
    gate_text: str,
    manifest: Manifest,
    installed_pkgs: dict[str, str],
    before_pkgs_path: Path | None,
) -> tuple[bool, str]:
    """Verify plasma-fusion-full holds every non-kwin plasma group member and watched dep."""
    pins = manifest.pins
    expected_pkgs = {p.name: p.version for p in manifest.packages}
    watched = parse_gate_pacman_names(gate_text)
    group = [ln.strip() for ln in group_text.splitlines() if ln.strip()]
    if not group or any(not _NAME.fullmatch(g) for g in group):
        raise VerificationError("plasma-group.txt is empty or contains invalid names")
    if "kwin" not in group:
        raise VerificationError("plasma-group.txt lacks kwin")

    group_set = set(group)
    for wname in watched:
        if wname == "kwin":
            continue
        if wname.startswith("qt6-"):
            if wname not in pins["qt_modules"]:
                raise VerificationError(f"watched {wname} not in pins.qt_modules")
            continue
        if wname not in group_set:
            raise VerificationError(f"watched {wname} is not in plasma group")

    si_versions: dict[str, str] = {}
    for block in parse_pacman_info(si_text):
        sname = block.get("Name")
        sver = block.get("Version")
        if sname and sver and sname not in si_versions:
            si_versions[sname] = sver

    full_deps = set(_split_dep_field(qi_by_name["plasma-fusion-full"].get("Depends On")))
    full_confs = set(_split_dep_field(qi_by_name["plasma-fusion-full"].get("Conflicts With")))
    bad_group: list[str] = []
    for p_name, p_ver in sorted(expected_pkgs.items()):
        if p_name != "plasma-fusion-full" and f"{p_name}={p_ver}" not in full_deps:
            bad_group.append(f"missing {p_name}={p_ver} on plasma-fusion-full")

    low, high = pins["bounds"]
    watched_set = set(watched)
    held_dep_set = set(pins["plasma_held_depends"])

    before_pkgs_set: set[str] | None = None
    if before_pkgs_path is not None:
        blines = [
            ln.strip()
            for ln in before_pkgs_path.read_text(encoding="utf-8").splitlines()
            if ln.strip()
        ]
        if not blines:
            raise VerificationError("--before-pkgs file is empty")
        before_pkgs_set = {ln.split()[0] for ln in blines}

    for member in group:
        if member == "kwin":
            continue
        if (before_pkgs_set is not None and member in installed_pkgs
                and member not in before_pkgs_set):
            bad_group.append(f"newly installed plasma group member: {member}")
        mver = si_versions.get(member)
        if not mver:
            bad_group.append(f"no sync version for {member}")
            continue
        ep = mver.split(":", 1)[0] if ":" in mver else ""
        prefix = f"{ep}:" if ep and ep != "0" else ""
        has_dep_bounds = (
            f"{member}>={prefix}{low}" in full_deps
            and f"{member}<{prefix}{high}" in full_deps
        )
        has_conf = f"{member}>={prefix}{high}" in full_confs
        if member in watched_set or member in held_dep_set:
            if not has_dep_bounds:
                bad_group.append(
                    f"{member} lacks Depends On bounds ({prefix}{low}..{high})"
                )
        elif not has_conf:
            bad_group.append(f"{member} lacks Conflict >={prefix}{high}")

    detail = f"{len(group) - 1} group members held" if not bad_group else "; ".join(bad_group)
    return not bad_group, detail


def cmd_verify_installed(args: argparse.Namespace) -> int:
    verified_path = _regular_file(Path(args.verified), "--verified", usage=True)
    guest_dir = Path(args.guest_dir)
    if not guest_dir.is_dir():
        raise UsageError(f"--guest-dir is not a directory: {guest_dir}")
    log_path = (
        _regular_file(Path(args.pacman_log), "--pacman-log", usage=True)
        if args.pacman_log is not None else None
    )
    before_pkgs_path = (
        _regular_file(Path(args.before_pkgs), "--before-pkgs", usage=True)
        if args.before_pkgs is not None else None
    )

    try:
        verified = load_json_strict(verified_path.read_text(encoding="utf-8"), str(verified_path))
        if not isinstance(verified, dict):
            raise VerificationError("verified.json is not a JSON object")
        manifest_raw = verified.get("manifest")
        if not isinstance(manifest_raw, dict):
            raise VerificationError("verified.json lacks manifest object")
        manifest = load_manifest(
            json.dumps(manifest_raw),
            allow_legacy=getattr(args, "allow_legacy", False),
        )
        expected_db = str(verified["db"])
        expected_server = str(verified["server"])
        expected_kwin_ver = str(verified["kwin_version"])
        expected_kwin_tag = str(verified["kwin_tag"])
    except KeyError as exc:
        raise UsageError(f"verified.json missing required key {exc}") from None

    r = manifest.set
    expected_pkgs = {p.name: p.version for p in manifest.packages}
    results: list[tuple[bool, str, str]] = []
    set_mismatch = False

    def record(ok: bool, name: str, detail: str) -> None:
        results.append((ok, name, detail))

    def read_guest(rel: str) -> str | None:
        p = guest_dir / rel
        if not p.is_file():
            record(False, rel, f"missing {p}")
            return None
        return p.read_text(encoding="utf-8", errors="replace")

    provider = read_guest("provider.txt")
    if provider is not None:
        got = provider.strip()
        record(got == "kwin-fusion", "kwin provider",
               "kwin-fusion" if got == "kwin-fusion" else f"got {got!r}, expected 'kwin-fusion'")

    local_kwin = read_guest("local-kwin.txt")
    if local_kwin is not None:
        got = local_kwin.strip()
        record(got == "", "no stock kwin local dir", "none" if got == "" else f"found {got!r}")

    pkgs_text = read_guest("packages.txt")
    installed_pkgs: dict[str, str] = {}
    if pkgs_text is not None:
        try:
            installed_pkgs = _parse_pkg_versions(pkgs_text, "packages.txt")
            bad_pkgs = [
                f"{n} (got {installed_pkgs.get(n)!r}, want {v!r})"
                for n, v in sorted(expected_pkgs.items())
                if installed_pkgs.get(n) != v
            ]
            stray_pf = [
                f"{n} {v}"
                for n, v in sorted(installed_pkgs.items())
                if n.startswith("plasma-fusion")
                and n not in expected_pkgs
                and n != "plasma-fusion-debug"
            ]
            ok = bool(installed_pkgs) and not bad_pkgs and not stray_pf
            detail = f"{len(expected_pkgs)} set packages at set {r}"
            if not ok:
                detail = "; ".join(
                    p for p in (
                        f"set mismatch: {', '.join(bad_pkgs)}" if bad_pkgs else "",
                        f"stray packages: {', '.join(stray_pf)}" if stray_pf else "",
                        "empty snapshot" if not installed_pkgs else "",
                    ) if p
                )
            record(ok, "installed packages", detail)
        except VerificationError as exc:
            record(False, "installed packages", str(exc))

    xdata_text = read_guest("xdata.json")
    if xdata_text is not None:
        try:
            ok, detail, mismatch = _check_xdata_binding(xdata_text, manifest)
            if mismatch:
                set_mismatch = True
            record(ok, "%XDATA% binding", detail)
        except VerificationError as exc:
            record(False, "%XDATA% binding", str(exc))

    reb_text = read_guest("rebuild-files.txt")
    if reb_text is not None:
        got = reb_text.strip()
        record(got == "", "no AUR rebuild hook", "none" if got == "" else f"found {got!r}")

    fp_text = read_guest("full-profile.txt")
    if fp_text is not None:
        lines = [ln for ln in fp_text.splitlines() if ln.strip()]
        ok = (
            [ln for ln in lines if ln.startswith("kwin=")] == [f"kwin={expected_kwin_ver}"]
            and [ln for ln in lines if ln.startswith("tag=")] == [f"tag={expected_kwin_tag}"]
            and len(lines) == 2
        )
        record(ok, "full-profile",
               f"kwin={expected_kwin_ver} tag={expected_kwin_tag}" if ok else f"got {lines!r}")

    pol_text = read_guest("policy.json")
    if pol_text is not None:
        try:
            ok, detail = _check_policy(pol_text, expected_db, expected_server)
            record(ok, "pacman.conf policy", detail)
        except VerificationError as exc:
            record(False, "pacman.conf policy", str(exc))

    qi_text = read_guest("qi-packages.txt")
    qt_text = read_guest("qt-versions.txt")
    group_text = read_guest("plasma-group.txt")
    si_text = read_guest("si-group.txt")
    gate_text = read_guest("gate.sh")

    qi_by_name: dict[str, dict[str, str]] = {}
    if qi_text is not None:
        qi_by_name, qi_ok, qi_detail, _ = _parse_qi_blocks(qi_text, expected_pkgs)
        record(qi_ok, "pacman -Qi set", qi_detail)

    if qi_by_name and qt_text is not None:
        try:
            qt_ok, qt_detail = _check_qt_pins(qi_by_name, qt_text, pkgs_text, manifest)
            record(qt_ok, "whole-set Qt pins", qt_detail)
        except VerificationError as exc:
            record(False, "whole-set Qt pins", str(exc))

    if "kwin-fusion" in qi_by_name:
        kw_ok, kw_detail = _check_kwin_plasma_deps(qi_by_name, manifest.pins)
        record(kw_ok, "kwin-fusion plasma_deps", kw_detail)

    if ("plasma-fusion-full" in qi_by_name and group_text is not None
            and si_text is not None and gate_text is not None):
        try:
            pg_ok, pg_detail = _check_plasma_group_holds(
                qi_by_name, group_text, si_text, gate_text,
                manifest, installed_pkgs, before_pkgs_path,
            )
            record(pg_ok, "plasma group holds", pg_detail)
        except VerificationError as exc:
            record(False, "plasma group holds", str(exc))

    if log_path is not None:
        log_ok, log_detail = _parse_pacman_log(
            log_path.read_text(encoding="utf-8", errors="replace"),
            expected_pkgs,
        )
        record(log_ok, "pacman transaction", log_detail)

    any_fail = False
    for ok, label, detail in results:
        tag = "ok  " if ok else "FAIL"
        if not ok:
            any_fail = True
        print(f"  {tag} {label}: {detail}")

    if set_mismatch:
        return EXIT_SET_MISMATCH
    return EXIT_FAIL if any_fail else EXIT_OK


def _parse_target_ref(value: str, label: str) -> tuple[str, str]:
    m = _TARGET_REF.fullmatch(value)
    if not m:
        raise UsageError(f"{label}: expected OWNER/NAME@40-hex-sha, got {value!r}")
    repo, sha = m.groups()
    _validate_repo_slug(repo, label, UsageError)
    return repo, sha


def _gh_raw_file(repo: str, path: str, sha: str) -> str:
    try:
        res = subprocess.run(
            [
                "gh",
                "api",
                "-H",
                "Accept: application/vnd.github.raw+json",
                f"repos/{repo}/contents/{path}?ref={sha}",
            ],
            capture_output=True,
            text=True,
            timeout=30,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        raise VerificationError(f"gh api {repo}/{path}@{sha} failed ({exc})") from None
    if res.returncode != 0:
        err = res.stderr.strip() or f"exit {res.returncode}"
        raise VerificationError(f"gh api {repo}/{path}@{sha} failed: {err}")
    return res.stdout


def _extract_project_version(cmake_text: str) -> str:
    stripped_lines: list[str] = []
    for line in cmake_text.splitlines():
        in_quote = False
        escaped = False
        cut = len(line)
        for idx, ch in enumerate(line):
            if escaped:
                escaped = False
                continue
            if ch == "\\" and in_quote:
                escaped = True
            elif ch == '"':
                in_quote = not in_quote
            elif ch == "#" and not in_quote:
                cut = idx
                break
        stripped_lines.append(line[:cut])
    clean = "\n".join(stripped_lines)
    matches = _CMAKE_PV.findall(clean)
    if len(matches) != 1:
        raise VerificationError(
            f"CMakeLists.txt: expected exactly 1 set(PROJECT_VERSION ...), found {len(matches)}"
        )
    quoted, bare = matches[0]
    return quoted or bare


def cmd_check_fedora_commits(args: argparse.Namespace) -> int:
    kwin_repo, kwin_sha = _parse_target_ref(args.kwin_target, "--kwin-target")
    pf_repo, pf_sha = _parse_target_ref(args.pf_target, "--pf-target")

    pin_match = _FEDORA_PIN_UP.fullmatch(args.pin)
    if not pin_match:
        raise UsageError(f"--pin is malformed: {args.pin!r}")
    pin_up = pin_match.group(1)

    meta_match = _FEDORA_META_UP.fullmatch(args.meta)
    if not meta_match or not meta_match.group(1):
        raise UsageError(f"--meta is malformed: {args.meta!r}")
    meta_up = meta_match.group(1)
    git_match = _FEDORA_META_GIT.search(args.meta)
    if git_match and not pf_sha.startswith(git_match.group(1)):
        raise VerificationError(
            f"installed meta snapshot .git{git_match.group(1)} "
            f"does not match {pf_repo}@{pf_sha}"
        )

    version_txt = _gh_raw_file(pf_repo, "VERSION", pf_sha).strip()
    if not version_txt or len(version_txt.splitlines()) != 1:
        raise VerificationError(f"{pf_repo}@VERSION at {pf_sha}: empty or multiline")
    if version_txt != meta_up:
        raise VerificationError(
            f"VERSION at {pf_repo}@{pf_sha} is {version_txt!r}, "
            f"installed meta upstream is {meta_up!r}"
        )

    cmake_txt = _gh_raw_file(kwin_repo, "CMakeLists.txt", kwin_sha)
    pv = _extract_project_version(cmake_txt)
    pv_matches = (
        pin_up == pv
        or (
            bool(re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", pv))
            and bool(re.fullmatch(re.escape(pv) + r"\.[0-9]+", pin_up))
        )
    )
    if not pv_matches:
        raise VerificationError(
            f"CMakeLists.txt PROJECT_VERSION at {kwin_repo}@{kwin_sha} is {pv!r}, "
            f"does not match pin upstream {pin_up!r}"
        )

    print(
        f"ok   fedora commits match: VERSION={version_txt} ({pf_repo}@{pf_sha[:12]}), "
        f"PROJECT_VERSION={pv} ({kwin_repo}@{kwin_sha[:12]})"
    )
    return EXIT_OK


def cmd_post_status(args: argparse.Namespace) -> int:
    if args.context not in STATUS_CONTEXTS:
        raise UsageError(f"--context must be one of {STATUS_CONTEXTS}, got {args.context!r}")
    if args.state not in STATUS_STATES:
        raise UsageError(f"--state must be one of {STATUS_STATES}, got {args.state!r}")

    description: str | None = args.description
    if description is not None:
        if any(ord(c) < 32 or ord(c) == 127 for c in description):
            raise UsageError("--description contains control characters")
        if len(description) > 140:
            raise UsageError(f"--description exceeds 140 characters ({len(description)})")
    if args.context == "full-profile/arch":
        if description is None or not _ARCH_DESC.fullmatch(description):
            raise UsageError(
                "--description must match ^set=[1-9][0-9]*$ for full-profile/arch"
            )

    target_url: str | None = args.target_url
    if target_url is not None:
        _is_allowed_url(
            target_url,
            allow_local=False,
            require_https_only=True,
            allow_file=False,
            allow_query_fragment=True,
        )

    raw_targets = [item for group in args.target for item in group]
    if not raw_targets:
        raise UsageError("at least one --target REPO@SHA is required")
    parsed_targets = [_parse_target_ref(t, "--target") for t in raw_targets]
    deduped = list(dict.fromkeys(parsed_targets))

    succeeded: list[str] = []
    failed: list[str] = []
    for repo, sha in deduped:
        label = f"{repo}@{sha}"
        cmd = [
            "gh",
            "api",
            "--method",
            "POST",
            f"repos/{repo}/statuses/{sha}",
            "-f",
            f"state={args.state}",
            "-f",
            f"context={args.context}",
        ]
        if description is not None:
            cmd.extend(["-f", f"description={description}"])
        if target_url is not None:
            cmd.extend(["-f", f"target_url={target_url}"])
        try:
            res = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        except (OSError, subprocess.SubprocessError) as exc:
            failed.append(f"{label} ({exc})")
            continue
        if res.returncode == 0:
            succeeded.append(label)
        else:
            err = res.stderr.strip() or f"exit {res.returncode}"
            failed.append(f"{label} ({err})")

    if failed:
        print(
            f"post-status: succeeded={succeeded or ['none']} failed={failed}",
            file=sys.stderr,
        )
        return EXIT_FAIL
    print(f"post-status: posted {args.context}={args.state} to {', '.join(succeeded)}")
    return EXIT_OK


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="full-lane-tool.py",
        description="Verify full-profile metadata/installs and post GitHub commit statuses.",
    )
    sub = parser.add_subparsers(dest="subcommand", required=True)

    vc = sub.add_parser("verify-candidate", help="Verify signed candidate metadata and DB alias")
    vc.add_argument("--server", required=True)
    vc.add_argument("--db", required=True)
    vc.add_argument("--set", default=None)
    vc.add_argument("--repo", default=DEFAULT_ARCH_REPO)
    vc.add_argument("--repo-root", default=str(Path(__file__).resolve().parents[3]))
    vc.add_argument("--key-file", type=Path, default=None)
    vc.add_argument("--key-fp", default=None)
    vc.add_argument("--allow-local-url", action="store_true")
    vc.add_argument("--allow-legacy", action="store_true")
    vc.add_argument("--out", required=True)
    vc.set_defaults(func=cmd_verify_candidate)

    vl = sub.add_parser("verify-live", help="Verify signed live repository DB and set.json")
    vl.add_argument("--server", default=DEFAULT_LIVE_SERVER)
    vl.add_argument("--db", default=DB_LIVE)
    vl.add_argument("--set", default=None)
    vl.add_argument("--require-rebuild", action="store_true")
    vl.add_argument("--repo-root", default=str(Path(__file__).resolve().parents[3]))
    vl.add_argument("--key-file", type=Path, default=None)
    vl.add_argument("--key-fp", default=None)
    vl.add_argument("--allow-local-url", action="store_true")
    vl.add_argument("--allow-legacy", action="store_true")
    vl.add_argument("--out", required=True)
    vl.set_defaults(func=cmd_verify_live)

    vi = sub.add_parser("verify-installed", help="Verify guest snapshot against verified.json")
    vi.add_argument("--verified", required=True)
    vi.add_argument("--guest-dir", required=True)
    vi.add_argument("--pacman-log", default=None)
    vi.add_argument("--before-pkgs", default=None)
    vi.add_argument("--allow-legacy", action="store_true")
    vi.set_defaults(func=cmd_verify_installed)

    cf = sub.add_parser("check-fedora-commits", help="Cross-check Fedora RPM versions on GitHub")
    cf.add_argument("--kwin-target", required=True)
    cf.add_argument("--pf-target", required=True)
    cf.add_argument("--pin", required=True)
    cf.add_argument("--meta", required=True)
    cf.set_defaults(func=cmd_check_fedora_commits)

    ps = sub.add_parser("post-status", help="Post commit status to GitHub via gh api")
    ps.add_argument("--context", required=True)
    ps.add_argument("--state", required=True)
    ps.add_argument("--description", default=None)
    ps.add_argument("--target-url", default=None)
    ps.add_argument("--target", action="append", nargs="+", required=True)
    ps.set_defaults(func=cmd_post_status)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return args.func(args)
    except UsageError as exc:
        print(f"{parser.prog}: {' '.join(str(exc).splitlines())}", file=sys.stderr)
        return EXIT_USAGE
    except SetMismatchError as exc:
        print(f"{parser.prog}: {' '.join(str(exc).splitlines())}", file=sys.stderr)
        return EXIT_SET_MISMATCH
    except VerificationError as exc:
        print(f"{parser.prog}: {' '.join(str(exc).splitlines())}", file=sys.stderr)
        return EXIT_FAIL
    except (OSError, ValueError, tarfile.TarError, subprocess.SubprocessError) as exc:
        print(f"{parser.prog}: {' '.join(str(exc).splitlines())}", file=sys.stderr)
        return EXIT_FAIL


if __name__ == "__main__":
    sys.exit(main())
