#!/usr/bin/python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Settings are not written with `kwriteconfig6 --notify` (docs/parts/config-write.md, issue 291).

  tools/checks/config-notify-lint.py [--warn] [--tests [--allow FILE]] [PATH...]
      (options before the PATHs; a PATH that does not exist, an unknown option or --allow
      without --tests is a usage error, exit 2)
      default PATH: what the packages install (packages/, tools/device, tools/pen, tools/system,
      tools/plasma-fusion, scripts/, packaging/), test folders left out
      --tests: the test code instead (issue 295): every folder named tests, test or vsession
      below packages/, generators/, tools/, design/, scripts/ and packaging/, except the lints'
      fixture folders (the folders in tools/checks/tests); a PATH given is then read whole. Its
      deliberate uses of the old writer are listed in FILE (default
      tools/checks/config-notify-allow.txt, below).

kwriteconfig6 hands KConfig's change notification to Qt D-Bus's sending thread and exits right
after the write, so a notification that thread has not sent yet is lost: the file has the new
value and KWin, plasmashell or the other KConfigWatchers keep the old one. A setting the running
session follows is written with plasma-fusion-config-write (from QML: FusionConfigWrite.js),
which sends the same notification before it exits.

A test that writes a setting and checks what the session made of it fails at random on a busy
machine with kwriteconfig6 --notify: a private session's scenario writes with kwriteconfig6 and
sends the notification with pfv_notify (tools/vsession/vsession.sh), other tests run
plasma-fusion-config-write (docs/parts/testing.md).

Findings, one per line as FILE:LINE: RULE message | source:
  notify-writer  a --notify option in code (not in a comment): kwriteconfig6 --notify, also when
                 the option is on a later line of the command (a QML string built over several
                 lines, an argument list); no other program the parts run takes --notify
  notify-allow   (--tests) an entry of the allowlist that matches no notify-writer line (stale;
                 also a second entry for a line that occurs once) or has no reason, a reason
                 without an entry, a line that is not an entry
  notify-encoding  a file this check reads that is not UTF-8: it cannot be checked
The allowlist (--tests only; what the packages install has none): the tests that compare with the
old writer on purpose. One entry per occurrence, `PATH: LINE`, PATH relative to the repository and
LINE the line's text with the blanks around it trimmed, then an indented line saying why; #
comments and blank lines between entries. An entry covers one notify-writer line whose file and
trimmed text it names: a file that has the line twice needs it listed twice, and a copy beyond the
entries is reported. With a PATH, only the entries of the files below it can be stale. A missing
default file lists nothing.
Allowed: the fallback of the lookup for the helper, where none is installed: `kwriteconfig6 --notify
"$@"` (in a string `\"$@\"`), the helper's own arguments passed on unchanged and nothing after them
in that command, once, inside the function that runs the helper: `config_write()` in a script,
`command()` in JavaScript (FusionConfigWrite.js), from the line that opens it at the start of a
line to the first `}` at the start of a line; it runs the helper when it names
plasma-fusion-config-write or a JavaScript constant set to that name. A second fallback there, the
same text in any other function or file, another argument or anything after "$@" is reported
(fixtures: tools/checks/tests/config-notify/).
Comments are skipped: // and /* */ in QML, JavaScript and C++ (strings kept whole, a backslash
escaping the next character), # in shell, Python and the packaging files: a whole line, and outside
quotes in Python any #; elsewhere a # only where bash certainly reads a comment: at the line's
start, after a blank or after an unquoted ; & < or >, and not inside ${...}. Where a # may be code
the text is scanned: a false finding fails the build where it is seen, a missed writer would pass
unseen. So a # after ( or ) is scanned ((cmd)# and $(# comments are reported; @(a)#b, $(a)#b and a
case pattern's ")#" are code), and after | (in [[ =~ ]] a|#b is code), as are $#, ${#a[@]}, ${x#p},
${x// #/}, a#b and x=#y. Quotes are counted per line, except Python's triple quotes, which may span
lines. A backslash escapes the next character outside quotes and in double quotes, and in Python's
single quotes too, but not in shell's single quotes, where it is literal. Python is a .py file or
one whose #! line names python.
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
TEST_DIRS = {"tests", "test", "vsession"}
SKIP_DIRS = TEST_DIRS | {"node_modules", "__pycache__", ".git"}
# --tests: where the test folders are; the folder whose subfolders hold the lints' fixtures, which
# have --notify on purpose (tools/checks/tests/run.sh, read itself, compares each lint with them);
# the allowlist.
TEST_ROOTS = ["packages", "generators", "tools", "design", "scripts", "packaging"]
FIXTURES = ("tools", "checks", "tests")
ALLOWLIST = os.path.join(ROOT, "tools", "checks", "config-notify-allow.txt")
C_STYLE = {".qml", ".js", ".mjs", ".cpp", ".cc", ".c", ".h", ".hpp"}
HASH_STYLE = {".sh", ".py", ".nix", ".spec", ".service", ".desktop", ".conf", ".hook", ".cmake"}
HASH_NAMES = {"PKGBUILD", "CMakeLists.txt", "rules", "control"}
NOTIFY = re.compile(r"(?<![\w-])--notify(?![\w-])")
HELPER = "plasma-fusion-config-write"
WRITER = {
    False: "notify-writer --notify: kwriteconfig6 loses this notification when it exits first; write"
           " with plasma-fusion-config-write (QML: FusionConfigWrite.js)",
    True: "notify-writer --notify: kwriteconfig6 loses this notification when it exits first; in a"
          " private session's scenario write with kwriteconfig6, then pfv_notify (tools/vsession/"
          "vsession.sh), elsewhere with plasma-fusion-config-write; a deliberate comparison with the"
          " old writer goes into the allowlist (tools/checks/config-notify-allow.txt)",
}
# The allowed fallback (above): "$@" with both quotes escaped or neither, ending the command.
FALLBACK = re.compile(r"""\bkwriteconfig6 --notify (\\?)"\$@\1"(?=\s*(?:$|[;'}|&)]))""")
# The functions that run the helper and may carry its fallback: their first line, by file style.
LOOKUP = {"hash": re.compile(r"^config_write\(\)\s*\{"), "c": re.compile(r"^function command\(")}
HELPER_CONSTANT = re.compile(r"""\b(?:const|let|var)\s+(\w+)\s*=\s*["']""" + re.escape(HELPER) + """["']""")


def fallback_lines(lines, kind):
    """The numbers (1-based) of the lines whose fallback is allowed: the first one in each lookup
    function (LOOKUP) that runs the helper."""
    names = [re.escape(HELPER)] + [r"\b%s\b" % m.group(1) for m in HELPER_CONSTANT.finditer("\n".join(lines))]
    runs = re.compile("|".join(names))
    allowed, i = set(), 0
    while i < len(lines):
        if not LOOKUP[kind].match(lines[i]):
            i += 1
            continue
        end = next((j for j in range(i + 1, len(lines)) if lines[j].startswith("}")), len(lines) - 1)
        if runs.search("\n".join(lines[i:end + 1])):
            first = next((j for j in range(i, end + 1) if FALLBACK.search(lines[j])), None)
            if first is not None:
                allowed.add(first + 1)
        i = end + 1
    return allowed


# Shell: the characters after which bash certainly reads a # as a comment, outside quotes and
# ${...}. Not ( or ): "@(a)#b", "$(a)#b" and a case pattern's ")#" inside $(...) are code. Not |:
# in [[ =~ ]] "a|#b" is code.
SHELL_WORD_END = " \t;&<>"


def strip_hash_comments(text, python=False):
    """The text with # comments blanked out (line numbers kept). Outside quotes: in Python (PYTHON)
    every #; in shell only where bash certainly reads a comment, at the line's start or after a
    blank or an unquoted ; & < > (SHELL_WORD_END), never inside ${...}. Where a # may be code the
    text is kept and scanned, since a false finding is seen and a missed writer is not: `$#`,
    `${#a[@]}`, `${x// #/}`, `a#b`, `x=#y` and `\\;#`, and also `(a)#`, `$(#` and `|#`. Quotes are
    counted per line, except Python's triple quotes, which are one token and may span lines (a
    docstring's last line can end in a comment). A backslash escapes the next character outside
    quotes and inside double quotes (so `"a\\" #` is still a string); inside single quotes it does
    so only in Python: in shell `'a\\'` is a whole string."""
    out = []
    triple = None  # Python: the triple quote of a string the line before left open
    for line in text.split("\n"):
        quote, cut, i = triple, len(line), 0
        if quote is None and line.lstrip().startswith("#"):
            out.append("")
            continue
        # shell: whether the next character starts a word, the code character before it (None after
        # a quote or an escape) and how many ${ are open
        word_start, prev, braces = True, None, 0
        while i < len(line):
            c = line[i]
            if c == "\\" and (quote != "'" or python):
                i, word_start, prev = i + 2, False, None
                continue
            if quote:
                if line.startswith(quote, i):
                    i += len(quote)
                    quote = None
                else:
                    i += 1
                word_start, prev = False, None
                continue
            if c in "'\"":
                quote = c * 3 if python and line.startswith(c * 3, i) else c
                i, word_start, prev = i + len(quote), False, None
                continue
            if c == "#" and (python or (word_start and not braces)):
                cut = i
                break
            if c == "{" and prev == "$":
                braces += 1
            elif c == "}" and braces:
                braces -= 1
            word_start = c in SHELL_WORD_END
            prev = c
            i += 1
        triple = quote if python and quote is not None and len(quote) == 3 else None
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


def files(paths, skip=SKIP_DIRS):
    for p in paths:
        p = pathlib.Path(p)
        if p.is_file():
            yield p
            continue
        for f in sorted(p.rglob("*")):
            if f.is_file() and not f.is_symlink() and not skip.intersection(f.relative_to(p).parts[:-1]):
                yield f


def test_files():
    """--tests without a PATH: the files below a folder named tests, test or vsession (TEST_DIRS)
    in TEST_ROOTS, the lints' fixture folders (FIXTURES' subfolders) left out."""
    for f in files([os.path.join(ROOT, d) for d in TEST_ROOTS if os.path.exists(os.path.join(ROOT, d))],
                   SKIP_DIRS - TEST_DIRS):
        rel = f.relative_to(ROOT)
        fixture = rel.parts[:len(FIXTURES)] == FIXTURES and len(rel.parts) > len(FIXTURES) + 1
        if TEST_DIRS.intersection(rel.parts[:-1]) and not fixture:
            yield f


def real_rel(path):
    """PATH relative to the repository, symlinks resolved on both sides (the allowlist's key)."""
    return os.path.relpath(os.path.realpath(path), os.path.realpath(ROOT))


def read_allowlist(path):
    """The allowlist (above): {(PATH, LINE): [the line numbers of its entries, one per occurrence
    of the line]} and its problems as (line number, message)."""
    entries, problems, pending = {}, [], None
    for number, line in enumerate(pathlib.Path(path).read_text(encoding="utf-8").split("\n"), 1):
        if line[:1].isspace() and line.strip():
            if pending is None:
                problems.append((number, "a reason without an entry above it"))
            else:
                entries.setdefault(pending[1], []).append(pending[0])
                pending = None
            continue
        if pending is not None:
            problems.append((pending[0], "an entry without a reason: an indented line below it says why"))
            pending = None
        if not line.strip() or line.startswith("#"):
            continue
        name, sep, text = (part.strip() for part in line.partition(": "))
        if not sep or not name or not text:
            problems.append((number, "not an entry: PATH: LINE"))
        else:
            pending = (number, (os.path.normpath(name), text))
    if pending is not None:
        problems.append((pending[0], "an entry without a reason: an indented line below it says why"))
    return entries, problems


def usage(message):
    print(f"config-notify-lint: {message}", file=sys.stderr)
    return 2


def main(argv):
    warn = tests = False
    allow_path, allow_given = ALLOWLIST, False
    args, argv = list(argv), []
    while args:
        arg = args.pop(0)
        if arg.startswith("--") and argv:
            return usage(f"{arg}: options go before the PATHs")
        if arg == "--allow":
            if not args:
                return usage("--allow needs a FILE")
            allow_path, allow_given = args.pop(0), True
        elif arg in ("--warn", "--tests"):
            warn, tests = warn or arg == "--warn", tests or arg == "--tests"
        elif arg.startswith("--"):
            return usage(f"{arg}: no such option")
        else:
            argv.append(arg)
    if allow_given and not tests:
        return usage("--allow needs --tests")
    for path in argv:
        if not os.path.exists(path):
            return usage(f"{path}: no such PATH")
    entries, allow_problems = {}, []
    if tests and (allow_given or os.path.exists(allow_path)):
        try:
            entries, allow_problems = read_allowlist(allow_path)
        except (OSError, UnicodeDecodeError) as e:
            print(f"config-notify-lint: cannot read the allowlist {allow_path}: {e}", file=sys.stderr)
            return 2
    if tests:
        found = files(argv, SKIP_DIRS - TEST_DIRS) if argv else test_files()
    else:
        found = files(argv or [os.path.join(ROOT, d) for d in SHIPPED if os.path.exists(os.path.join(ROOT, d))])
    findings, seen = [], {}
    for f in found:
        kind = style(f)
        if kind is None:
            continue
        try:
            text = f.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            # Unread, it could hide a writer.
            path = str(f.resolve())
            rel = os.path.relpath(path, ROOT) if path.startswith(ROOT + os.sep) else str(f)
            findings.append((rel, 1, path, "notify-encoding not UTF-8: this check cannot read it"))
            continue
        except OSError:
            continue
        if kind == "c":
            code = qmlscan.strip_comments(text)
        else:
            python = f.suffix == ".py" or (text.startswith("#!") and "python" in text.split("\n", 1)[0])
            code = strip_hash_comments(text, python)
        lines = code.split("\n")
        allowed = fallback_lines(lines, kind)
        path = str(f.resolve())
        rel = os.path.relpath(path, ROOT) if path.startswith(ROOT + os.sep) else str(f)
        raw = text.split("\n")
        for number, line in enumerate(lines, 1):
            if number in allowed:
                line = FALLBACK.sub("", line, count=1)
            if not NOTIFY.search(line):
                continue
            if tests:
                # Each entry covers one occurrence of its line, in order.
                key = (real_rel(path), raw[number - 1].strip())
                seen[key] = seen.get(key, 0) + 1
                if seen[key] <= len(entries.get(key, ())):
                    continue
            findings.append((rel, number, path, WRITER[tests]))
    if tests:
        allow_rel = real_rel(allow_path)
        if allow_rel.startswith(".."):
            allow_rel = allow_path
        # With a PATH, only the entries of the files read there can be stale (a deleted file in a
        # folder read counts); the list's own errors count either way.
        roots = [real_rel(a) for a in argv]
        stale = []
        for key, numbers in entries.items():
            if roots and not any(r == "." or key[0] == r or key[0].startswith(r + os.sep) for r in roots):
                continue
            count = seen.get(key, 0)
            for number in numbers[count:]:
                stale.append((number, "matches no kwriteconfig6 --notify line of %s: remove it" % key[0] if not count
                              else "%s has this line %d time(s), listed more often: remove this entry" % (key[0], count)))
        for number, message in sorted(allow_problems + stale):
            findings.append((allow_rel, number, allow_path, "notify-allow " + message))
    for rel, line, path, message in findings:
        print(f"{rel}:{line}: {message} | {qmlscan.source_line(path, line)}")
    print(f"config-notify-lint: {len(findings)} finding(s) in {len({x[0] for x in findings})} file(s)", file=sys.stderr)
    if warn:
        return 0
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
