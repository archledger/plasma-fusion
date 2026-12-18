#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Extract and validate translatable strings across Plasma Fusion.

Produces deterministic gettext .pot templates per Plasma Fusion domain plus a Qt Linguist
.ts template for packages/sddm-theme/ (`qsTr`), and checks translation invariants:
  - zero singular/plural collisions on the same (domain, context, msgid)
  - zero unexpected non-literal i18n* arguments outside explicit allowlisted lookups
  - valid domain filenames and strict `msgfmt --check --strict` / `lrelease` when catalogs exist

Usage:
    tools/i18n/extract.py [--repo DIR] [--out DIR] [--check]
"""

import argparse
from collections import defaultdict
import html
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

SOURCE_EXTS = (".qml", ".js", ".mjs", ".cpp", ".h")
SKIP_PARTS = ("/tests/", "/test/", "/fuzz/", "/node_modules/")

# Argument signatures: d=domain, c=context, s=singular, p=plural.
SIGNATURES = {
    "i18n": "s",
    "i18nc": "cs",
    "i18np": "sp",
    "i18ncp": "csp",
    "i18nd": "ds",
    "i18ndc": "dcs",
    "i18ndp": "dsp",
    "i18ndcp": "dcsp",
}
for _base in list(SIGNATURES):
    SIGNATURES["k" + _base] = SIGNATURES[_base]
    SIGNATURES["x" + _base] = SIGNATURES[_base]
    SIGNATURES["kx" + _base] = SIGNATURES[_base]

CALL_SEP = r"(?:[ \t\r\n]+|//[^\n]*(?:\n|$)|/\*(?:[^*]|\*(?!/))*\*/)*"
CALL_RE = re.compile(
    r"(?<![\w.])(" + "|".join(sorted(SIGNATURES, key=len, reverse=True)) + r")" + CALL_SEP + r"\("
)
QSTR_RE = re.compile(r"(?<![\w.])qsTr" + CALL_SEP + r"\(")
PLACEHOLDER_RE = re.compile(r"%(?:\d+|L\d+)")

# Upstream KDE domains intentionally referenced by files reused from KDE or runtime D-Bus matchers.
UPSTREAM_KDE_DOMAINS = frozenset({
    "kwin",
    "plasma_applet_org.kde.plasma.notifications",
    "plasma_lookandfeel_org.kde.lookandfeel",
    "plasma_shell_org.kde.plasma.desktop",
    "spectacle",
    "xdg-desktop-portal-kde",
})

# Dynamic domain lookups that select between upstream KDE catalogs based on Plasma 6.7 vs 6.8.
ALLOWED_NON_LITERAL_CALLS = frozenset({
    ("packages/lockscreen/org.plasmafusion.lockshell/contents/lockscreen/LockScreenUi.qml", "PfStyle.logoutDomain"),
    ("packages/lockscreen/org.plasmafusion.lockshell/contents/lockscreen/PowerConfirm.qml", "PfStyle.logoutDomain"),
})

PLASMA_FUSION_DOMAINS = (
    "kcm_plasmafusion",
    "plasma-fusion-copytext-overlay",
    "plasma-fusion-quicklook",
    "plasma_applet_org.plasmafusion.appname",
    "plasma_applet_org.plasmafusion.calendarcard",
    "plasma_applet_org.plasmafusion.clockpill",
    "plasma_applet_org.plasmafusion.desktop",
    "plasma_applet_org.plasmafusion.dock",
    "plasma_applet_org.plasmafusion.dragshelf",
    "plasma_applet_org.plasmafusion.launcher",
    "plasma_applet_org.plasmafusion.livechips",
    "plasma_applet_org.plasmafusion.meters",
    "plasma_applet_org.plasmafusion.pen",
    "plasma_applet_org.plasmafusion.quicksettings",
    "plasma_applet_org.plasmafusion.systemcard",
    "plasma_applet_org.plasmafusion.weathercard",
    "plasma_fusion_navigation",
    "plasma_shell_org.plasmafusion.lockshell",
    "plasmafusion",
)


def default_domain(rel: str) -> str | None:
    m = re.match(r"packages/plasmoids/([^/]+)/", rel)
    if m:
        return "plasma_applet_" + m.group(1)
    m = re.match(r"packages/wallpapers/([^/]+)/", rel)
    if m:
        return "plasma_wallpaper_" + m.group(1)
    m = re.match(r"packages/lockscreen/([^/]+)/", rel)
    if m:
        return "plasma_shell_" + m.group(1)
    for prefix, dom in (
        ("packages/kcm-cpp/", "kcm_plasmafusion"),
        ("packages/navigation-cpp/", "plasma_fusion_navigation"),
        ("packages/quicklook-cpp/", "plasma-fusion-quicklook"),
        ("packages/copytext-cpp/", "plasma-fusion-copytext-overlay"),
        ("packages/notifications-cpp/", "plasma_applet_org.kde.plasma.notifications"),
        ("packages/kwin/", "plasmafusion"),
        ("packages/common/", "plasmafusion"),
    ):
        if rel.startswith(prefix):
            return dom
    return None


REGEX_PREFIX_KEYWORDS = frozenset({
    "return", "case", "throw", "in", "of", "instanceof",
    "typeof", "void", "delete", "new", "else", "do", "yield", "await",
})
REGEX_PREFIX_CHARS = frozenset("([,{;:?=!&|^~+*%<>-/")


def code_mask(src: str, is_js: bool = True) -> list[bool]:
    """Return a per-char boolean mask: True outside comments and string/regex literals."""
    n = len(src)
    mask = [True] * n
    i = 0
    in_str: str | None = None
    tpl_stack: list[str | int] = []
    regex_allowed = True

    while i < n:
        ch = src[i]
        if tpl_stack and tpl_stack[-1] == "tpl" and in_str is None:
            mask[i] = False
            if ch == "\\" and i + 1 < n:
                mask[i + 1] = False
                i += 2
                continue
            if ch == "$" and i + 1 < n and src[i + 1] == "{":
                mask[i + 1] = False
                tpl_stack.append(0)
                regex_allowed = True
                i += 2
                continue
            if ch == "`":
                tpl_stack.pop()
                regex_allowed = False
            i += 1
            continue

        if in_str is not None:
            mask[i] = False
            if ch == "\\" and i + 1 < n:
                mask[i + 1] = False
                i += 2
                continue
            if ch == in_str:
                in_str = None
                regex_allowed = False
            i += 1
        elif ch == "/" and i + 1 < n and src[i + 1] == "/":
            while i < n and src[i] != "\n":
                mask[i] = False
                i += 1
        elif ch == "/" and i + 1 < n and src[i + 1] == "*":
            mask[i] = False
            mask[i + 1] = False
            i += 2
            while i + 1 < n and not (src[i] == "*" and src[i + 1] == "/"):
                mask[i] = False
                i += 1
            if i + 1 < n:
                mask[i] = False
                mask[i + 1] = False
                i += 2
            elif i < n:
                mask[i] = False
                i += 1
        elif is_js and ch == "`":
            mask[i] = False
            tpl_stack.append("tpl")
            i += 1
        elif ch in ('"', "'"):
            mask[i] = False
            in_str = ch
            i += 1
        elif is_js and ch == "/" and regex_allowed:
            j = i + 1
            in_class = False
            closed = False
            while j < n and src[j] != "\n":
                cj = src[j]
                if cj == "\\" and j + 1 < n and src[j + 1] != "\n":
                    j += 2
                    continue
                if cj == "[":
                    in_class = True
                elif cj == "]" and in_class:
                    in_class = False
                elif cj == "/" and not in_class:
                    j += 1
                    closed = True
                    break
                j += 1
            if closed:
                while j < n and src[j].isalpha():
                    j += 1
                for k in range(i, j):
                    mask[k] = False
                regex_allowed = False
                i = j
            else:
                regex_allowed = True
                i += 1
        elif is_js and ch == "{":
            if tpl_stack and isinstance(tpl_stack[-1], int):
                tpl_stack[-1] += 1
            regex_allowed = True
            i += 1
        elif is_js and ch == "}":
            if tpl_stack and isinstance(tpl_stack[-1], int):
                if tpl_stack[-1] == 0:
                    tpl_stack.pop()
                    mask[i] = False
                    i += 1
                    continue
                tpl_stack[-1] -= 1
            regex_allowed = False
            i += 1
        elif ch.isspace():
            i += 1
        elif ch.isalnum() or ch in ("_", "$"):
            is_cpp_num = (not is_js) and ch.isdigit()
            end = i + 1
            while end < n:
                ce = src[end]
                if ce.isalnum() or ce in ("_", "$"):
                    end += 1
                elif is_cpp_num and ce == "'" and end + 1 < n and src[end + 1].isalnum():
                    end += 2
                else:
                    break
            regex_allowed = src[i:end] in REGEX_PREFIX_KEYWORDS
            i = end
        else:
            regex_allowed = ch in REGEX_PREFIX_CHARS
            i += 1
    return mask


def parse_call_args(src: str, open_end: int) -> list[str]:
    """Split a call's comma-separated argument expressions starting right after '('."""
    args: list[str] = []
    cur: list[str] = []
    depth = 1
    in_str = None
    i = open_end
    n = len(src)
    while i < n and depth > 0:
        ch = src[i]
        if in_str:
            cur.append(ch)
            if ch == "\\" and i + 1 < n:
                cur.append(src[i + 1])
                i += 2
                continue
            if ch == in_str:
                in_str = None
        else:
            if ch in ('"', "'"):
                in_str = ch
                cur.append(ch)
            elif ch == "/" and i + 1 < n and src[i + 1] == "/":
                while i < n and src[i] != "\n":
                    i += 1
                continue
            elif ch == "/" and i + 1 < n and src[i + 1] == "*":
                i += 2
                while i + 1 < n and not (src[i] == "*" and src[i + 1] == "/"):
                    i += 1
                i += 2
                continue
            elif ch in "([{":
                depth += 1
                cur.append(ch)
            elif ch in ")]}":
                depth -= 1
                if depth == 0:
                    args.append("".join(cur).strip())
                    break
                cur.append(ch)
            elif ch == "," and depth == 1:
                args.append("".join(cur).strip())
                cur = []
            else:
                cur.append(ch)
        i += 1
    return args


def eval_string_literal(expr: str) -> str | None:
    """Evaluate a literal string or concatenated string literals (`+` or adjacent)."""
    s = expr.strip()
    parts: list[str] = []
    i = 0
    n = len(s)
    escapes = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", '"': '"', "'": "'"}
    while i < n:
        while i < n and s[i] in " \t\r\n+":
            i += 1
        if i >= n:
            break
        if s[i] not in ('"', "'"):
            return None
        quote = s[i]
        i += 1
        buf: list[str] = []
        while i < n and s[i] != quote:
            if s[i] == "\\" and i + 1 < n:
                nxt = s[i + 1]
                if nxt == "\r":
                    i += 3 if (i + 2 < n and s[i + 2] == "\n") else 2
                    continue
                if nxt == "\n":
                    i += 2
                    continue
                if nxt in escapes:
                    buf.append(escapes[nxt])
                elif nxt == "u" and i + 5 < n:
                    try:
                        code = int(s[i + 2 : i + 6], 16)
                    except ValueError:
                        return None
                    if 0xD800 <= code <= 0xDBFF and i + 11 < n and s[i + 6 : i + 8] == "\\u":
                        try:
                            low = int(s[i + 8 : i + 12], 16)
                        except ValueError:
                            low = -1
                        if 0xDC00 <= low <= 0xDFFF:
                            cp = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                            buf.append(chr(cp))
                            i += 12
                            continue
                    if 0xD800 <= code <= 0xDFFF:
                        return None
                    buf.append(chr(code))
                    i += 4
                elif nxt == "x" and i + 3 < n:
                    try:
                        buf.append(chr(int(s[i + 2 : i + 4], 16)))
                    except ValueError:
                        return None
                    i += 2
                else:
                    buf.append(nxt)
                i += 2
            else:
                buf.append(s[i])
                i += 1
        if i >= n:
            return None
        i += 1
        parts.append("".join(buf))
    return "".join(parts) if parts else None


def escape_po(text: str) -> str:
    return (
        text.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\t", "\\t")
        .replace("\r", "\\r")
        .replace("\n", "\\n")
    )


def format_po_string(keyword: str, value: str) -> list[str]:
    if "\n" not in value:
        return [f'{keyword} "{escape_po(value)}"']
    lines = [f'{keyword} ""']
    chunks = value.split("\n")
    for idx, chunk in enumerate(chunks):
        suffix = "\n" if idx < len(chunks) - 1 else ""
        if chunk or suffix:
            lines.append(f'"{escape_po(chunk + suffix)}"')
    return lines


def find_lrelease() -> str | None:
    for candidate in (
        shutil.which("lrelease-qt6"),
        shutil.which("lrelease6"),
        "/usr/lib/qt6/bin/lrelease",
        "/usr/lib64/qt6/bin/lrelease",
        shutil.which("lrelease"),
    ):
        if candidate and os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return None


def iter_package_sources(repo: pathlib.Path) -> list[tuple[str, pathlib.Path]]:
    packages_dir = repo / "packages"
    if not packages_dir.is_dir():
        return []
    out: list[tuple[str, pathlib.Path]] = []
    for path in sorted(packages_dir.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(repo).as_posix()
        if not rel.endswith(SOURCE_EXTS):
            continue
        if any(skip in "/" + rel for skip in SKIP_PARTS):
            continue
        out.append((rel, path))
    return out


def extract_repo(repo: pathlib.Path) -> dict:
    """Extract KDE gettext entries, SDDM qsTr entries, and invariant diagnostics."""
    # catalog[(domain, ctx, msgid)] = {"plural": str|None, "refs": [(rel, line)], "has_singular": bool, "has_plural": bool}
    catalog: dict[tuple[str, str | None, str], dict] = {}
    collisions: list[str] = []
    non_literals: list[str] = []
    unknown_domains: list[str] = []
    sddm_entries: dict[tuple[str, str | None, str, bool], list[tuple[str, int]]] = defaultdict(list)

    for rel, path in iter_package_sources(repo):
        src = path.read_text(encoding="utf-8", errors="replace")
        mask = code_mask(src, is_js=rel.endswith((".qml", ".js", ".mjs")))

        if rel.startswith("packages/sddm-theme/") and rel.endswith(".qml"):
            ctx_name = path.stem
            for m in QSTR_RE.finditer(src):
                if not mask[m.start()]:
                    continue
                lineno = src.count("\n", 0, m.start()) + 1
                args = parse_call_args(src, m.end())
                if not args:
                    non_literals.append(f"{rel}:{lineno}: qsTr() missing arguments")
                    continue
                msg = eval_string_literal(args[0])
                if msg is None:
                    non_literals.append(f"{rel}:{lineno}: qsTr() non-literal source ({args[0]})")
                    continue
                disambig = None
                if len(args) >= 2 and args[1]:
                    disambig = eval_string_literal(args[1])
                    if disambig is None:
                        non_literals.append(f"{rel}:{lineno}: qsTr() non-literal comment ({args[1]})")
                        continue
                numerus = len(args) >= 3 and bool(args[2])
                sddm_entries[(ctx_name, disambig, msg, numerus)].append((path.name, lineno))
            continue

        for m in CALL_RE.finditer(src):
            if not mask[m.start()]:
                continue
            fn = m.group(1)
            sig = SIGNATURES[fn]
            lineno = src.count("\n", 0, m.start()) + 1
            args = parse_call_args(src, m.end())
            if len(args) < len(sig):
                non_literals.append(f"{rel}:{lineno}: {fn}() too few arguments")
                continue

            vals: dict[str, str] = {}
            failed = False
            for key, expr in zip(sig, args):
                lit = eval_string_literal(expr)
                if lit is None:
                    if not (key == "d" and (rel, expr) in ALLOWED_NON_LITERAL_CALLS):
                        non_literals.append(f"{rel}:{lineno}: {fn}() non-literal {key} ({expr})")
                    failed = True
                    break
                vals[key] = lit
            if failed:
                continue

            dom = vals.get("d") or default_domain(rel)
            if dom is None:
                unknown_domains.append(f"{rel}:{lineno}: cannot determine domain for {fn}()")
                continue
            if dom in UPSTREAM_KDE_DOMAINS:
                continue

            ctx = vals.get("c")
            msgid = vals["s"]
            plural = vals.get("p")
            entry_key = (dom, ctx, msgid)
            rec = catalog.get(entry_key)
            if rec is None:
                catalog[entry_key] = {
                    "plural": plural,
                    "refs": [(rel, lineno)],
                    "has_singular": plural is None,
                    "has_plural": plural is not None,
                    "collision_reported": False,
                }
            else:
                rec["refs"].append((rel, lineno))
                if plural is None:
                    rec["has_singular"] = True
                else:
                    rec["has_plural"] = True
                    if rec["plural"] is None:
                        rec["plural"] = plural
                    elif rec["plural"] != plural:
                        collisions.append(
                            f"{dom} ctx={ctx!r} msgid={msgid!r}: mismatched plurals "
                            f"{rec['plural']!r} vs {plural!r} at {rel}:{lineno}"
                        )
                if rec["has_singular"] and rec["has_plural"] and not rec["collision_reported"]:
                    rec["collision_reported"] = True
                    refs_str = ", ".join(f"{r}:{ln}" for r, ln in rec["refs"])
                    collisions.append(
                        f"{dom} ctx={ctx!r} msgid={msgid!r}: singular/plural collision ({refs_str})"
                    )

    return {
        "catalog": catalog,
        "collisions": collisions,
        "non_literals": non_literals,
        "unknown_domains": unknown_domains,
        "sddm_entries": sddm_entries,
    }


def render_pot(domain: str, items: list[tuple[str | None, str, dict]]) -> str:
    spdx_tag = "SPDX-"
    lines = [
        "# Translation template for Plasma Fusion.",
        f"# {spdx_tag}FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>",
        f"# {spdx_tag}License-Identifier: GPL-2.0-or-later",
        '#, fuzzy',
        'msgid ""',
        'msgstr ""',
        f'"Project-Id-Version: plasma-fusion ({domain})\\n"',
        '"Report-Msgid-Bugs-To: https://github.com/archledger/plasma-fusion/issues\\n"',
        '"MIME-Version: 1.0\\n"',
        '"Content-Type: text/plain; charset=UTF-8\\n"',
        '"Content-Transfer-Encoding: 8bit\\n"',
        '"Plural-Forms: nplurals=INTEGER; plural=EXPRESSION;\\n"',
    ]

    for ctx, msgid, rec in sorted(items, key=lambda item: (item[2]["refs"][0][0], item[2]["refs"][0][1], item[0] or "", item[1])):
        lines.append("")
        for rel, ln in sorted(rec["refs"]):
            lines.append(f"#: {rel}:{ln}")
        plural = rec["plural"]
        if PLACEHOLDER_RE.search(msgid) or (plural and PLACEHOLDER_RE.search(plural)):
            lines.append("#, kde-format")
        if ctx is not None:
            lines.extend(format_po_string("msgctxt", ctx))
        lines.extend(format_po_string("msgid", msgid))
        if plural is not None:
            lines.extend(format_po_string("msgid_plural", plural))
            lines.append('msgstr[0] ""')
            lines.append('msgstr[1] ""')
        else:
            lines.append('msgstr ""')
    lines.append("")
    return "\n".join(lines)


def render_sddm_ts(sddm_entries: dict[tuple[str, str | None, str, bool], list[tuple[str, int]]]) -> str:
    by_ctx: dict[str, list[tuple[str | None, str, bool, list[tuple[str, int]]]]] = defaultdict(list)
    for (ctx_name, disambig, msg, numerus), refs in sddm_entries.items():
        by_ctx[ctx_name].append((disambig, msg, numerus, sorted(refs)))

    lines = [
        '<?xml version="1.0" encoding="utf-8"?>',
        "<!DOCTYPE TS>",
        '<TS version="2.1">',
    ]
    for ctx_name in sorted(by_ctx):
        lines.append("<context>")
        lines.append(f"    <name>{html.escape(ctx_name, quote=False)}</name>")
        items = sorted(by_ctx[ctx_name], key=lambda item: (item[3][0][0], item[3][0][1], item[1], item[0] or ""))
        for disambig, msg, numerus, refs in items:
            num_attr = ' numerus="yes"' if numerus else ""
            lines.append(f"    <message{num_attr}>")
            for fname, ln in refs:
                lines.append(f'        <location filename="../{html.escape(fname)}" line="{ln}"/>')
            lines.append(f"        <source>{html.escape(msg, quote=False)}</source>")
            if disambig is not None:
                lines.append(f"        <comment>{html.escape(disambig, quote=False)}</comment>")
            if numerus:
                lines.append('        <translation type="unfinished"><numerusform></numerusform><numerusform></numerusform></translation>')
            else:
                lines.append('        <translation type="unfinished"></translation>')
            lines.append("    </message>")
        lines.append("</context>")
    lines.append("</TS>")
    lines.append("")
    return "\n".join(lines)


def write_templates(extracted: dict, out_dir: pathlib.Path) -> list[pathlib.Path]:
    out_dir.mkdir(parents=True, exist_ok=True)
    for stale_pot in out_dir.glob("*.pot"):
        stale_pot.unlink()

    by_dom: dict[str, list[tuple[str | None, str, dict]]] = defaultdict(list)
    for (dom, ctx, msgid), rec in extracted["catalog"].items():
        by_dom[dom].append((ctx, msgid, rec))

    written: list[pathlib.Path] = []
    for dom in sorted(set(PLASMA_FUSION_DOMAINS) | set(by_dom)):
        pot_path = out_dir / f"{dom}.pot"
        pot_path.write_text(render_pot(dom, by_dom.get(dom, [])), encoding="utf-8")
        written.append(pot_path)

    ts_path = out_dir / "sddm-plasmafusion.ts"
    ts_path.write_text(render_sddm_ts(extracted["sddm_entries"]), encoding="utf-8")
    written.append(ts_path)
    return written


def check_repo(repo: pathlib.Path, extracted: dict) -> list[str]:
    errors: list[str] = []
    errors.extend(extracted["collisions"])
    errors.extend(extracted["non_literals"])
    errors.extend(extracted["unknown_domains"])

    found_domains = sorted({dom for dom, _ctx, _msgid in extracted["catalog"]})
    if tuple(found_domains) != PLASMA_FUSION_DOMAINS:
        missing = sorted(set(PLASMA_FUSION_DOMAINS) - set(found_domains))
        extra = sorted(set(found_domains) - set(PLASMA_FUSION_DOMAINS))
        errors.append(f"domain set drift: missing={missing} extra={extra}")

    known_domains = set(PLASMA_FUSION_DOMAINS)
    po_root = repo / "po"
    if po_root.is_dir():
        msgfmt = shutil.which("msgfmt")
        # The compiled catalog goes to a scratch directory: msgfmt --strict adds .mo to the output
        # name, so -o /dev/null would ask for /dev/null.mo (refused to a user, created by root).
        with tempfile.TemporaryDirectory(prefix="pf-i18n-mo-") as tmp:
            for po_file in sorted(po_root.glob("*/*.po")):
                dom = po_file.stem
                if dom not in known_domains:
                    errors.append(f"{po_file.relative_to(repo)}: unknown translation domain {dom!r}")
                    continue
                if msgfmt is None:
                    errors.append("msgfmt is required to validate po/*.po catalogs")
                    break
                mo_out = pathlib.Path(tmp) / po_file.parent.name / f"{dom}.mo"
                mo_out.parent.mkdir(parents=True, exist_ok=True)
                res = subprocess.run(
                    [msgfmt, "--check", "--strict", "-o", str(mo_out), str(po_file)],
                    capture_output=True,
                    text=True,
                    timeout=30,
                )
                if res.returncode != 0:
                    errors.append(f"{po_file.relative_to(repo)}: msgfmt failed: {(res.stderr or res.stdout).strip()}")

    ts_dir = repo / "packages/sddm-theme/translations"
    ts_files = sorted(ts_dir.glob("*.ts")) if ts_dir.is_dir() else []
    if ts_files:
        lrelease = find_lrelease()
        if lrelease is None:
            errors.append("Qt lrelease is required to validate packages/sddm-theme/translations/*.ts")
        else:
            with tempfile.TemporaryDirectory(prefix="pf-i18n-qm-") as tmp:
                for ts_file in ts_files:
                    qm_out = pathlib.Path(tmp) / f"{ts_file.stem}.qm"
                    res = subprocess.run(
                        [lrelease, "-silent", str(ts_file), "-qm", str(qm_out)],
                        capture_output=True,
                        text=True,
                        timeout=30,
                    )
                    if res.returncode != 0 or not qm_out.is_file():
                        errors.append(f"{ts_file.relative_to(repo)}: lrelease failed: {(res.stderr or res.stdout).strip()}")

    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Extract and check Plasma Fusion translation templates.")
    parser.add_argument(
        "--repo",
        type=pathlib.Path,
        default=pathlib.Path(__file__).resolve().parent.parent.parent,
        help="Repository root (default: two levels above tools/i18n/)",
    )
    parser.add_argument("--out", type=pathlib.Path, help="Directory to write .pot and .ts templates")
    parser.add_argument("--check", action="store_true", help="Fail if any i18n invariant or catalog check fails")
    args = parser.parse_args(argv)

    repo = args.repo.resolve()
    extracted = extract_repo(repo)
    if args.check:
        errors = check_repo(repo, extracted)
        if errors:
            for err in errors:
                print(f"i18n-check FAIL: {err}", file=sys.stderr)
            return 1
        domains = len({dom for dom, _c, _m in extracted["catalog"]})
        msgs = len(extracted["catalog"])
        sddm_msgs = len(extracted["sddm_entries"])
        print(f"i18n-check: ok ({domains} domains, {msgs} gettext messages, {sddm_msgs} sddm messages)")

    if args.out is not None:
        written = write_templates(extracted, args.out)
        print(f"i18n-extract: wrote {len(written)} template(s) to {args.out}")
    elif not args.check:
        parser.error("specify --out DIR and/or --check")
    return 0


if __name__ == "__main__":
    sys.exit(main())
