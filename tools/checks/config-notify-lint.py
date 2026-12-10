#!/usr/bin/python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Settings are not written with `kwriteconfig6 --notify` (docs/parts/config-write.md, issue 291).

  tools/checks/config-notify-lint.py [--warn] [PATH...]
      default PATH: what the packages install (packages/, tools/device, tools/pen, tools/system,
      tools/plasma-fusion, scripts/, packaging/), test folders left out

kwriteconfig6 hands KConfig's change notification to Qt D-Bus's sending thread and exits right
after the write, so a notification that thread has not sent yet is lost: the file has the new
value and KWin, plasmashell or the other KConfigWatchers keep the old one. A setting the running
session follows is written with plasma-fusion-config-write (from QML: FusionConfigWrite.js),
which sends the same notification before it exits.

Findings, one per line as FILE:LINE: RULE message | source:
  notify-writer  a --notify option in code (not in a comment): kwriteconfig6 --notify, also when
                 the option is on a later line of the command (a QML string built over several
                 lines, an argument list); no other program the parts run takes --notify
Allowed: the fallback of a lookup for the helper, where none is installed, in a file that runs it:
`kwriteconfig6 --notify "$@"` (in a string `\"$@\"`), the helper's own arguments passed on unchanged
and nothing after them in that command. Another argument, anything after "$@" or the same text in a
file without plasma-fusion-config-write is reported (fixtures: tools/checks/tests/config-notify/).
Comments are skipped: // and /* */ in QML, JavaScript and C++ (strings kept whole, a backslash
escaping the next character), # in shell, Python and the packaging files (a whole line, or after a
blank outside quotes; a backslash escapes the next character outside quotes and in double quotes,
and in Python's single quotes too, but not in shell's single quotes, where it is literal).
Exit status: 1 when anything is found, 0 otherwise; with --warn always 0.
"""
import os
import pathlib
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qmlscan  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
SHIPPED = ["packages", "tools/device", "tools/pen", "tools/system", "tools/plasma-fusion", "scripts", "packaging"]
SKIP_DIRS = {"tests", "test", "vsession", "node_modules", "__pycache__", ".git"}
C_STYLE = {".qml", ".js", ".mjs", ".cpp", ".cc", ".c", ".h", ".hpp"}
HASH_STYLE = {".sh", ".py", ".nix", ".spec", ".service", ".desktop", ".conf", ".hook", ".cmake"}
HASH_NAMES = {"PKGBUILD", "CMakeLists.txt", "rules", "control"}
NOTIFY = re.compile(r"(?<![\w-])--notify(?![\w-])")
HELPER = "plasma-fusion-config-write"
# The allowed fallback (above): "$@" with both quotes escaped or neither, ending the command.
FALLBACK = re.compile(r"""\bkwriteconfig6 --notify (\\?)"\$@\1"(?=\s*(?:$|[;'}|&)]))""")


def strip_hash_comments(text, python=False):
    """The text with # comments blanked out (line numbers kept): a line whose first character
    that is not blank is #, and from a # after a blank outside quotes (quotes counted per line).
    A backslash escapes the next character outside quotes and inside double quotes (so `"a\\" #`
    is still a string); inside single quotes it does so only in Python (PYTHON): in shell `'a\\'`
    is a whole string."""
    out = []
    for line in text.split("\n"):
        if line.lstrip().startswith("#"):
            out.append("")
            continue
        quote, cut, i = None, len(line), 0
        while i < len(line):
            c = line[i]
            if c == "\\" and (quote != "'" or python):
                i += 2
                continue
            if quote:
                if c == quote:
                    quote = None
            elif c in "'\"":
                quote = c
            elif c == "#" and (i == 0 or line[i - 1] in " \t"):
                cut = i
                break
            i += 1
        out.append(line[:cut])
    return "\n".join(out)


def style(path):
    """'c', 'hash' or None (not a file this check reads)."""
    if path.suffix in C_STYLE:
        return "c"
    if path.suffix in HASH_STYLE or path.name in HASH_NAMES:
        return "hash"
    if path.suffix == "":
        try:
            with open(path, "rb") as f:
                return "hash" if f.read(2) == b"#!" else None
        except OSError:
            return None
    return None


def files(paths):
    for p in paths:
        p = pathlib.Path(p)
        if p.is_file():
            yield p
            continue
        for f in sorted(p.rglob("*")):
            if f.is_file() and not f.is_symlink() and not SKIP_DIRS.intersection(f.relative_to(p).parts[:-1]):
                yield f


def main(argv):
    warn = False
    if argv and argv[0] == "--warn":
        warn, argv = True, argv[1:]
    paths = argv or [os.path.join(ROOT, d) for d in SHIPPED if os.path.exists(os.path.join(ROOT, d))]
    findings = []
    for f in files(paths):
        kind = style(f)
        if kind is None:
            continue
        try:
            text = f.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        if kind == "c":
            code = qmlscan.strip_comments(text)
        else:
            python = f.suffix == ".py" or (text.startswith("#!") and "python" in text.split("\n", 1)[0])
            code = strip_hash_comments(text, python)
        runs_helper = HELPER in code
        path = str(f.resolve())
        rel = os.path.relpath(path, ROOT) if path.startswith(ROOT + os.sep) else str(f)
        for number, line in enumerate(code.split("\n"), 1):
            if runs_helper:
                line = FALLBACK.sub("", line)
            if NOTIFY.search(line):
                findings.append((rel, number, path))
    for rel, line, path in findings:
        print(f"{rel}:{line}: notify-writer --notify: kwriteconfig6 loses this notification when it exits"
              f" first; write with plasma-fusion-config-write (QML: FusionConfigWrite.js)"
              f" | {qmlscan.source_line(path, line)}")
    print(f"config-notify-lint: {len(findings)} finding(s) in {len({x[0] for x in findings})} file(s)", file=sys.stderr)
    if warn:
        return 0
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
