#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Documentation drift, link, packaging-label, width, and private-leak guard.

  tools/checks/docs-lint.py [--root DIR] [--check] [--check-readme-width]

Checks (zero external dependencies; Python 3 standard library only):
  private-leak        private host paths, internal hostnames, or agent scaffolding
                      leaked into tracked documentation or scripts
  board-missing       design/boards/<Name>.dc.html missing from design/README.md
  broken-link         relative Markdown or HTML link whose target does not exist
                      (or escapes the repository root)
  unlabelled-package  top-level directory under packages/ matched by no glob in
                      .github/labeler.yml
  code-width          fenced code-block line longer than 80 characters in
                      docs/user/*.md (and README.md with --check-readme-width)
  qml-exec-count      QML plasma5support executable caller count in
                      docs/security/AUDIT-GUIDE.md or docs/SECURITY-ASSURANCE.md
                      diverges from packages/**/*.qml (excluding tests/)

Exit codes: 0 on pass, 1 on findings, 2 on usage error.
"""

import argparse
import fnmatch
import os
from pathlib import Path
import re
import subprocess
import sys
import urllib.parse

DEFAULT_ROOT = Path(__file__).resolve().parents[2]
MAX_CODE_WIDTH = 80

SKIP_DIRS = {
    ".git",
    "__pycache__",
    "build",
    "_build",
    "stage",
    "_stage",
    "node_modules",
    ".pytest_cache",
}

# Only exclude this checker and its own test script/fixtures from the leak guard
# so fixture trees tested under temporary --root directories are still checked.
LEAK_SELF_EXCLUDES = {
    "tools/checks/docs-lint.py",
    "tools/checks/tests/docs-lint-test.sh",
}
LEAK_SELF_PREFIX = "tools/checks/tests/docs-lint/"

SCANNABLE_EXTS = {
    ".adoc",
    ".bash",
    ".c",
    ".cjs",
    ".cmake",
    ".conf",
    ".cpp",
    ".desktop",
    ".h",
    ".hook",
    ".hpp",
    ".in",
    ".js",
    ".markdown",
    ".md",
    ".mjs",
    ".nix",
    ".po",
    ".policy",
    ".pot",
    ".py",
    ".qml",
    ".rpmlintrc",
    ".rst",
    ".service",
    ".sh",
    ".spec",
    ".toml",
    ".ts",
    ".txt",
    ".ui",
    ".xml",
    ".yaml",
    ".yml",
}

SCANNABLE_NAMES = {
    "CMakeLists.txt",
    "LICENSE",
    "Makefile",
    "PKGBUILD",
    "VERSION",
    "changelog",
    "control",
    "control-fusion",
    "copyright",
    "rules",
}

LEAK_PATTERNS = (
    ("private mount path", r"/mnt/archledger-gp"),
    ("private home path", r"/home/wisbfime"),
    ("private hostname", r"\barchhost\b"),
    ("private hostname", r"\bminihost\b"),
    ("private ssh target", r"ssh thinkpad-fedora"),
    ("agent scaffolding", r"For agentic workers"),
    ("agent scaffolding", r"REQUIRED SUB-SKILL"),
    ("agent scaffolding", r"other agents' sessions"),
    ("internal review note", r"reviewer ro1dc"),
)
LEAK_COMPILED = tuple((label, re.compile(pat, re.IGNORECASE)) for label, pat in LEAK_PATTERNS)
LEAK_ANY_RE = re.compile("|".join(f"(?:{pat})" for _, pat in LEAK_PATTERNS), re.IGNORECASE)

FENCE_OPEN_RE = re.compile(r"^[ \t]{0,3}(`{3,}|~{3,})")
HTML_COMMENT_RE = re.compile(r"<!--.*?-->", re.DOTALL)
# Start at the closing bracket so a linked image contributes both destinations.
MD_LINK_RE = re.compile(r"\]\([ \t]*(<[^>\n]+>|[^\s)]+)(?:[ \t]+[^)\n]*)?\)")
MD_REF_RE = re.compile(r"^[ \t]{0,3}\[([^\]]+)\]:[ \t]*<?([^>\s]+)>?", re.MULTILINE)
HTML_TAG_RE = re.compile(r"<(?:a|img|source)\b[^>]*>", re.IGNORECASE)
HTML_LINK_RE = re.compile(r"""\s(href|src|srcset)\s*=\s*["']([^"']+)["']""", re.IGNORECASE)
# Commas inside a URL (for example, a data: image) stay part of that candidate.
SRCSET_RE = re.compile(r"(?:^|,)\s*(\S+?)(?=,?(?:\s|$))")
SCHEME_RE = re.compile(r"^(?:#|[a-zA-Z][a-zA-Z0-9+.-]*:)")

QML_EXEC_DOCS = (
    "docs/security/AUDIT-GUIDE.md",
    "docs/SECURITY-ASSURANCE.md",
)
QML_TOKEN_RE = re.compile(
    r"""("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`)|//[^\n]*|/\*.*?\*/""",
    re.DOTALL,
)
QML_EXEC_ENGINE_RE = re.compile(r"""\bengine\s*:\s*["']executable["']""")
COUNT_WORDS = {
    "zero": 0,
    "one": 1,
    "two": 2,
    "three": 3,
    "four": 4,
    "five": 5,
    "six": 6,
    "seven": 7,
    "eight": 8,
    "nine": 9,
    "ten": 10,
    "eleven": 11,
    "twelve": 12,
    "thirteen": 13,
    "fourteen": 14,
    "fifteen": 15,
    "sixteen": 16,
    "seventeen": 17,
    "eighteen": 18,
    "nineteen": 19,
    "twenty": 20,
}
_COUNT_TOKEN = r"(?:\d+|" + "|".join(COUNT_WORDS) + r")"
QML_EXEC_COUNT_RE = re.compile(
    rf"\b(?P<count>{_COUNT_TOKEN})\s+QML\s+files?\b|\bFor each of the\s+(?P<checklist>{_COUNT_TOKEN})\s+files?\b",
    re.IGNORECASE,
)


def list_files(root: Path) -> list[str]:
    """Return sorted POSIX-relative file paths under root."""
    if (root / ".git").exists():
        try:
            proc = subprocess.run(
                ["git", "-C", str(root), "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
                check=True,
                capture_output=True,
            )
            paths = []
            for raw in proc.stdout.split(b"\0"):
                if not raw:
                    continue
                rel = raw.decode("utf-8", errors="surrogateescape")
                full = root / rel
                if full.is_file() and not full.is_symlink():
                    paths.append(rel)
            return sorted(paths)
        except (OSError, subprocess.CalledProcessError):
            pass

    paths = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        base = Path(dirpath)
        for name in sorted(filenames):
            full = base / name
            if full.is_symlink() or not full.is_file():
                continue
            rel = full.relative_to(root).as_posix()
            paths.append(rel)
    return sorted(paths)


def is_scannable_doc_or_script(root: Path, rel: str) -> bool:
    """True when rel is a documentation or script file eligible for the leak guard."""
    if rel in LEAK_SELF_EXCLUDES or rel.startswith(LEAK_SELF_PREFIX):
        return False
    name = os.path.basename(rel)
    if name in SCANNABLE_NAMES:
        return True
    _, ext = os.path.splitext(name)
    if ext.lower() in SCANNABLE_EXTS:
        return True
    if ext == "":
        try:
            with open(root / rel, "rb") as fh:
                return fh.read(2) == b"#!"
        except OSError:
            return False
    return False


def check_private_leaks(root: Path, files: list[str]) -> list[tuple[str, int, str, str]]:
    """Fail if private host paths or agent scaffolding appear in docs or scripts."""
    findings: list[tuple[str, int, str, str]] = []
    for rel in files:
        if not is_scannable_doc_or_script(root, rel):
            continue
        try:
            text = (root / rel).read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        if not LEAK_ANY_RE.search(text):
            continue
        for lineno, line in enumerate(text.splitlines(), 1):
            for label, pattern in LEAK_COMPILED:
                m = pattern.search(line)
                if m:
                    findings.append((rel, lineno, "private-leak", f"{label} ({m.group(0)!r})"))
                    break
    return findings


def check_design_boards(root: Path) -> list[tuple[str, int, str, str]]:
    """Verify every design/boards/*.dc.html file is referenced in design/README.md."""
    boards_dir = root / "design" / "boards"
    if not boards_dir.is_dir():
        return []
    boards = sorted(p.name for p in boards_dir.iterdir() if p.is_file() and p.name.endswith(".dc.html"))
    if not boards:
        return []
    readme_path = root / "design" / "README.md"
    if not readme_path.is_file():
        return [("design/README.md", 1, "board-missing", "design/README.md is missing while design/boards/*.dc.html exist")]
    readme_text = readme_path.read_text(encoding="utf-8")
    findings: list[tuple[str, int, str, str]] = []
    for name in boards:
        stem = name[: -len(".dc.html")]
        if f"boards/{name}" not in readme_text and name not in readme_text and f"previews/{stem}.webp" not in readme_text:
            findings.append(("design/README.md", 1, "board-missing", f"design/boards/{name} is not listed in design/README.md"))
    return findings


def _blank_inline_code(line: str) -> str:
    """Replace backtick code spans on one line with spaces in linear time."""
    if "`" not in line:
        return line
    out: list[str] = []
    i = 0
    n = len(line)
    while i < n:
        if line[i] != "`":
            j = line.find("`", i)
            if j == -1:
                out.append(line[i:])
                break
            out.append(line[i:j])
            i = j
            continue
        run_end = i
        while run_end < n and line[run_end] == "`":
            run_end += 1
        tick_len = run_end - i
        # Find the next exact-length backtick run to close the code span.
        pos = run_end
        close_end = -1
        while pos < n:
            next_tick = line.find("`", pos)
            if next_tick == -1:
                break
            end_tick = next_tick
            while end_tick < n and line[end_tick] == "`":
                end_tick += 1
            if end_tick - next_tick == tick_len:
                close_end = end_tick
                break
            pos = end_tick
        if close_end != -1:
            out.append(" " * (close_end - i))
            i = close_end
        else:
            out.append(line[i:run_end])
            i = run_end
    return "".join(out)


def strip_markdown_non_prose(text: str) -> str:
    """Blank fenced code blocks, inline code spans, and HTML comments without moving link offsets."""
    out_lines: list[str] = []
    in_fence = False
    fence_char = ""
    fence_len = 0
    for line in text.split("\n"):
        m = FENCE_OPEN_RE.match(line)
        if m:
            marker = m.group(1)
            ch = marker[0]
            flen = len(marker)
            rest = line[m.end() :].strip()
            if not in_fence:
                in_fence, fence_char, fence_len = True, ch, flen
            elif ch == fence_char and flen >= fence_len and rest == "":
                in_fence = False
        if m or in_fence:
            out_lines.append(" " * len(line))
        else:
            out_lines.append(_blank_inline_code(line))
    joined = "\n".join(out_lines)
    return HTML_COMMENT_RE.sub(lambda match: re.sub(r"[^\n]", " ", match.group(0)), joined)


def _link_targets(prose: str):
    for m in MD_LINK_RE.finditer(prose):
        if m[1].startswith("<") and m[1].endswith(">"):
            yield m.start(1) + 1, m[1][1:-1]
        else:
            yield m.start(1), m[1]
    for m in MD_REF_RE.finditer(prose):
        yield m.start(2), m[2]
    for tag in HTML_TAG_RE.finditer(prose):
        for attr in HTML_LINK_RE.finditer(prose, *tag.span()):
            if attr[1].lower() == "srcset":
                for candidate in SRCSET_RE.finditer(attr[2]):
                    yield attr.start(2) + candidate.start(1), candidate[1]
            else:
                yield attr.start(2), attr[2]


def relative_link_paths(text: str):
    """Yield character offsets and paths so packaging can rebase just the local part of a URL."""
    for offset, target in _link_targets(strip_markdown_non_prose(text)):
        offset += len(target) - len(target.lstrip())
        target = target.strip()
        path = target.split("#", 1)[0].split("?", 1)[0]
        if path and not SCHEME_RE.match(target):
            yield offset, path


def _check_link_target(root_resolved: Path, doc_rel: str, lineno: int, target: str) -> tuple[str, int, str, str] | None:
    path_part = urllib.parse.unquote(target)
    doc_dir = (root_resolved / doc_rel).parent
    candidate = (doc_dir / path_part).resolve()
    try:
        candidate.relative_to(root_resolved)
    except ValueError:
        return (doc_rel, lineno, "broken-link", f"relative link escapes repository root: {target}")
    if not candidate.exists():
        return (doc_rel, lineno, "broken-link", f"target does not exist: {target}")
    return None


def check_markdown_links(root: Path, files: list[str]) -> list[tuple[str, int, str, str]]:
    """Verify every relative Markdown and HTML link across all .md files resolves inside root."""
    root_resolved = root.resolve()
    findings: list[tuple[str, int, str, str]] = []
    for rel in files:
        if not rel.lower().endswith(".md"):
            continue
        try:
            raw = (root / rel).read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        for offset, target in relative_link_paths(raw):
            lineno = raw.count("\n", 0, offset) + 1
            finding = _check_link_target(root_resolved, rel, lineno, target)
            if finding is not None:
                findings.append(finding)
    return findings


def _extract_labeler_globs(text: str) -> list[str]:
    """Extract glob patterns from .github/labeler.yml without requiring PyYAML."""
    globs: list[str] = []
    for raw_line in text.splitlines():
        # Strip comments outside quotes by checking inline quoted strings first.
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        quoted = re.findall(r'"([^"]+)"|\'([^\']+)\'', stripped)
        if quoted:
            for dbl, sgl in quoted:
                globs.append(dbl or sgl)
            continue
        m_item = re.match(r"^-\s+([^\s#:][^#]*)$", stripped)
        if m_item:
            candidate = m_item.group(1).strip()
            if "/" in candidate or "*" in candidate:
                globs.append(candidate)
    return globs


def _glob_covers_package(pattern: str, pkg_name: str) -> bool:
    """Return True when a labeler glob covers top-level packages/<pkg_name>."""
    norm = pattern.strip().lstrip("./")
    if norm in ("**", "packages/**", "packages/*/**", "packages/*"):
        return True
    if not norm.startswith("packages/"):
        return False
    rest = norm[len("packages/") :]
    first_seg = rest.split("/", 1)[0]
    return fnmatch.fnmatchcase(pkg_name, first_seg)


def check_labeler_coverage(root: Path) -> list[tuple[str, int, str, str]]:
    """Verify every top-level directory under packages/ matches a glob in .github/labeler.yml."""
    pkgs_dir = root / "packages"
    labeler_path = root / ".github" / "labeler.yml"
    if not pkgs_dir.is_dir() or not labeler_path.is_file():
        return []
    globs = _extract_labeler_globs(labeler_path.read_text(encoding="utf-8"))
    findings: list[tuple[str, int, str, str]] = []
    for entry in sorted(pkgs_dir.iterdir()):
        if not entry.is_dir() or entry.name.startswith("."):
            continue
        if not any(_glob_covers_package(g, entry.name) for g in globs):
            findings.append((".github/labeler.yml", 1, "unlabelled-package", f"packages/{entry.name} is not covered by any glob"))
    return findings


def check_code_width(root: Path, files: list[str], check_readme: bool) -> list[tuple[str, int, str, str]]:
    """Flag fenced code-block lines exceeding MAX_CODE_WIDTH in docs/user/ (and optionally README.md)."""
    findings: list[tuple[str, int, str, str]] = []
    for rel in files:
        if not rel.lower().endswith(".md"):
            continue
        in_scope = rel.startswith("docs/user/") or (check_readme and rel == "README.md")
        if not in_scope:
            continue
        try:
            text = (root / rel).read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        in_fence = False
        fence_char = ""
        fence_len = 0
        for lineno, line in enumerate(text.splitlines(), 1):
            m = FENCE_OPEN_RE.match(line)
            if m:
                marker = m.group(1)
                ch = marker[0]
                flen = len(marker)
                rest = line[m.end() :].strip()
                if not in_fence:
                    in_fence, fence_char, fence_len = True, ch, flen
                    continue
                if ch == fence_char and flen >= fence_len and rest == "":
                    in_fence = False
                    continue
            if in_fence and len(line) > MAX_CODE_WIDTH:
                findings.append((rel, lineno, "code-width", f"code line is {len(line)} chars (limit {MAX_CODE_WIDTH})"))
    return findings


def _parse_count_token(token: str) -> int:
    low = token.lower()
    return COUNT_WORDS[low] if low in COUNT_WORDS else int(low)


def _strip_qml_comments(text: str) -> str:
    """Replace QML // and /* */ comments with spaces while preserving string literals."""
    return QML_TOKEN_RE.sub(lambda m: m.group(1) if m.group(1) is not None else " ", text)


def count_qml_exec_callers(root: Path, files: list[str]) -> int:
    """Count production .qml files under packages/ using plasma5support executable data source."""
    count = 0
    for rel in files:
        if not rel.startswith("packages/") or not rel.endswith(".qml"):
            continue
        if "tests" in Path(rel).parts:
            continue
        try:
            text = (root / rel).read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        code = _strip_qml_comments(text)
        if "plasma5support" in code and QML_EXEC_ENGINE_RE.search(code):
            count += 1
    return count


def check_qml_exec_count(root: Path, files: list[str]) -> list[tuple[str, int, str, str]]:
    """Verify AUDIT-GUIDE.md and SECURITY-ASSURANCE.md report the exact QML executable caller count."""
    if not (root / "packages").is_dir():
        return []
    present_docs = [rel for rel in QML_EXEC_DOCS if (root / rel).is_file()]
    if not present_docs:
        return []
    actual = count_qml_exec_callers(root, files)
    findings: list[tuple[str, int, str, str]] = []
    for rel in present_docs:
        try:
            raw = (root / rel).read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        prose = strip_markdown_non_prose(raw)
        matched = False
        for m in QML_EXEC_COUNT_RE.finditer(prose):
            matched = True
            token = m.group("count") or m.group("checklist")
            reported = _parse_count_token(token)
            if reported != actual:
                lineno = prose.count("\n", 0, m.start()) + 1
                findings.append(
                    (
                        rel,
                        lineno,
                        "qml-exec-count",
                        f"reports {reported} QML plasma5support executable callers, found {actual} under packages/",
                    )
                )
        if not matched and actual > 0:
            findings.append(
                (
                    rel,
                    1,
                    "qml-exec-count",
                    f"missing QML plasma5support executable caller count (found {actual} under packages/)",
                )
            )
    return findings


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="docs-lint.py",
        description="Check documentation links, design-board sync, labeler coverage, code width, and private-host leaks.",
    )
    parser.add_argument(
        "--root",
        default=str(DEFAULT_ROOT),
        help="repository root directory to check (default: auto-detected repo root)",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        default=True,
        help="run all checks and exit 1 on findings (default)",
    )
    parser.add_argument(
        "--check-readme-width",
        action="store_true",
        help="also enforce the 80-character code-block line limit in README.md",
    )
    args = parser.parse_args(argv)
    root = Path(args.root)
    if not root.is_dir():
        parser.error(f"--root path is not a directory: {args.root}")
    return args


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    root = Path(args.root).resolve()
    files = list_files(root)

    findings: list[tuple[str, int, str, str]] = []
    findings.extend(check_private_leaks(root, files))
    findings.extend(check_design_boards(root))
    findings.extend(check_markdown_links(root, files))
    findings.extend(check_labeler_coverage(root))
    findings.extend(check_code_width(root, files, check_readme=args.check_readme_width))
    findings.extend(check_qml_exec_count(root, files))

    findings.sort(key=lambda item: (item[0], item[1], item[2], item[3]))
    for rel, lineno, rule, message in findings:
        print(f"{rel}:{lineno}: {rule} {message}")
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
