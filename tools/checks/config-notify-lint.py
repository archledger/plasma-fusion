#!/usr/bin/python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Settings are not written with `kwriteconfig6 --notify` (docs/parts/config-write.md, issue 291).

  tools/checks/config-notify-lint.py [--warn] [--tests] [PATH...]
      default PATH: what the packages install (packages/, tools/device, tools/pen, tools/system,
      tools/plasma-fusion, scripts/, packaging/), test folders left out
      --tests: the test code instead (issue 295), every folder named tests, test or vsession
      below packages/, generators/, tools/ and design/ (so tools/tests and tools/vsession whole),
      except the lints' fixture folders (the folders in tools/checks/tests; its run.sh is read);
      a PATH given is then read whole

kwriteconfig6 hands KConfig's change notification to Qt D-Bus's sending thread and exits right
after the write, so a notification that thread has not sent yet is lost: the file has the new
value and KWin, plasmashell or the other KConfigWatchers keep the old one. A setting the running
session follows is written with plasma-fusion-config-write (from QML: FusionConfigWrite.js),
which sends the same notification before it exits. A test that writes one and checks what the
session made of it fails at random on a busy machine with kwriteconfig6 --notify: a private
session's scenario writes with kwriteconfig6 and sends the notification with pfv_notify
(tools/vsession/vsession.sh), other tests run plasma-fusion-config-write.

Findings, one per line as FILE:LINE: RULE message | source:
  notify-writer  a --notify option in code (not in a comment): kwriteconfig6 --notify, also when
                 the option is on a later line of the command (a QML string built over several
                 lines, an argument list); no other program the parts run takes --notify
  notify-marker  (--tests) a reference region (below) that is not closed, an end without a
                 begin, a begin inside a region, a marker after code on its line (marker text in
                 a string included) or with a second marker, a region with no --notify in its
                 code, or one that crosses a heredoc's edge
With --tests, a test may use or name the old writer on purpose, to compare with it (the reference
signal the helper must match, the writer a measurement counts losses of): those lines stand
between two comment lines, `config-notify-lint: reference begin` and `config-notify-lint:
reference end`, and are not reported. Every line of a closed region is allowed, a writer added
there by mistake too: keep a region to the reference lines. A marker counts only as a whole comment
line (a marker in a string is text: a docstring, a shell string spanning lines, whose quotes end
with a heredoc that opened them, a heredoc's delimiter, and a Python string continued over lines
as Python's tokenizer reads it), and only with --tests: in what the packages install nothing is
allowed but the fallback below. A region opens and closes on the same side of a heredoc's edge: in
a heredoc's body (often a script), or outside.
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
import io
import os
import pathlib
import re
import sys
import tokenize

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qmlscan  # noqa: E402

# Physical, as the findings' paths are (resolve()): a checkout or scratch tree reached through a
# symlink still gets paths relative to it.
ROOT = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
SHIPPED = ["packages", "tools/device", "tools/pen", "tools/system", "tools/plasma-fusion", "scripts", "packaging"]
TEST_DIRS = {"tests", "test", "vsession"}
SKIP_DIRS = TEST_DIRS | {"node_modules", "__pycache__", ".git"}
# --tests: where the test folders are, and the folder whose subfolders hold the lints' fixtures,
# which have --notify on purpose (tools/checks/tests/run.sh, read itself, compares each lint with
# them).
TEST_ROOTS = ["packages", "generators", "tools", "design"]
FIXTURES = ("tools", "checks", "tests")
C_STYLE = {".qml", ".js", ".mjs", ".cpp", ".cc", ".c", ".h", ".hpp"}
HASH_STYLE = {".sh", ".py", ".nix", ".spec", ".service", ".desktop", ".conf", ".hook", ".cmake"}
HASH_NAMES = {"PKGBUILD", "CMakeLists.txt", "rules", "control"}
NOTIFY = re.compile(r"(?<![\w-])--notify(?![\w-])")
HELPER = "plasma-fusion-config-write"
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


MARKER = re.compile(r"config-notify-lint: reference (begin|end)\b")
WRITER_MESSAGE = {
    False: "notify-writer --notify: kwriteconfig6 loses this notification when it exits first; write"
           " with plasma-fusion-config-write (QML: FusionConfigWrite.js)",
    True: "notify-writer --notify: kwriteconfig6 loses this notification when it exits first; in a"
          " private session's scenario write with kwriteconfig6, then pfv_notify (tools/vsession/"
          "vsession.sh), elsewhere with plasma-fusion-config-write; a deliberate reference goes"
          " between config-notify-lint: reference begin and end comment lines",
}


def reference_lines(raw_lines, code_lines, marker_lines, contexts=None):
    """--tests: the numbers (1-based) of the lines inside closed reference regions, and the
    markers' problems as (line, message). A marker is in a comment where the line has more of them
    than its code with the comments blanked (MARKER_LINES: in shell with the quotes a line leaves
    open carried over to the next, so a string that spans lines is code); one in a string is text.
    A line with a marker in a comment counts only when it holds nothing else: code before it (a
    string with marker text included) or a second marker is reported. A region's use is judged from
    CODE_LINES, the lines the findings come from. The lines of a region that is not closed stay
    reported, so a stray begin cannot hide the rest of the file. CONTEXTS (shell) numbers the
    heredoc body each line belongs to, 0 outside: a region that crosses a body's edge is reported
    and allows nothing, so a begin in a heredoc's text cannot pair with an end in the script."""
    allowed, problems = set(), []
    start, inside, used = None, [], False
    contexts = contexts or [0] * len(raw_lines)
    for number, (raw, code, marker_code, context) in enumerate(zip(raw_lines, code_lines, marker_lines, contexts), 1):
        if start is not None and context != contexts[start - 1]:
            problems.append((start, "reference region crosses a heredoc's edge: open and close it on the same side"))
            start = None
        in_comment = MARKER.findall(raw)
        for kind in MARKER.findall(marker_code):
            in_comment.remove(kind)
        if in_comment:
            if marker_code.strip():
                problems.append((number, "a reference marker after code: put it on a comment line of its own"))
            elif len(in_comment) > 1:
                problems.append((number, "more than one reference marker on a line: one per comment line"))
            elif in_comment[0] == "begin":
                if start is None:
                    start, inside, used = number, [], False
                else:
                    problems.append((number, "reference begin inside the region opened on line %d" % start))
            elif start is None:
                problems.append((number, "reference end without a begin"))
            else:
                if not used:
                    problems.append((start, "reference region without --notify in its code: remove it"))
                allowed.update(inside)
                start = None
            continue
        if start is not None:
            inside.append(number)
            used = used or bool(NOTIFY.search(code))
    if start is not None:
        problems.append((start, "reference region not closed (config-notify-lint: reference end)"))
    return allowed, problems


# Shell: the characters after which bash certainly reads a # as a comment, outside quotes and
# ${...}. Not ( or ): "@(a)#b", "$(a)#b" and a case pattern's ")#" inside $(...) are code. Not |:
# in [[ =~ ]] "a|#b" is code.
SHELL_WORD_END = " \t;&<>"
# A heredoc's operator and delimiter word (quoted or not; <<- strips the body's leading tabs).
HEREDOC = re.compile(r"""<<(-?)[ \t]*(?:'([^']*)'|"([^"]*)"|\\?([^\s'"`;&|<>()]+))""")


def python_marker_view(text):
    """--tests: a Python file's lines with only its comments blanked, as Python's tokenizer reads
    them: a line continued inside a string (a backslash before the newline) is the string's, so a
    marker there is text. A file the tokenizer refuses has none blanked: no marker counts."""
    lines = text.split("\n")
    try:
        comments = [tok for tok in tokenize.generate_tokens(io.StringIO(text).readline)
                    if tok.type == tokenize.COMMENT]
    except (tokenize.TokenError, SyntaxError):
        return lines
    for tok in comments:
        row, col = tok.start
        lines[row - 1] = lines[row - 1][:col]
    return lines


def strip_hash_comments(text, python=False, carry=False, contexts=None):
    """The text with # comments blanked out (line numbers kept). Outside quotes: in Python (PYTHON)
    every #; in shell only where bash certainly reads a comment, at the line's start or after a
    blank or an unquoted ; & < > (SHELL_WORD_END), never inside ${...}. Where a # may be code the
    text is kept and scanned, since a false finding is seen and a missed writer is not: `$#`,
    `${#a[@]}`, `${x// #/}`, `a#b`, `x=#y` and `\\;#`, and also `(a)#`, `$(#` and `|#`. Quotes are
    counted per line, except Python's triple quotes, which are one token and may span lines (a
    docstring's last line can end in a comment), and, with CARRY, shell quotes a line leaves open
    (the reference markers' check: a marker in a string is text), up to the end of a heredoc whose
    body opened them: its delimiter line gives back the state from before the body, whose lines are
    read as code (they are a script often enough) without heredocs of their own (an arithmetic <<
    reads as a heredoc whose body never ends: the quotes then carry on as without this). The
    delimiter line is kept as code (it is data, also when its word is marker text), and CONTEXTS,
    a list, gets each line's heredoc body number (0 outside one; the delimiter line counts to its
    body). A backslash escapes the next
    character outside quotes and inside double quotes (so `"a\\" #` is still a string); inside
    single quotes it does so only in Python: in shell `'a\\'` is a whole string."""
    out = []
    left_open = None  # the quote of a string the line before left open (above)
    shell_carry = carry and not python
    bodies = []  # CARRY in shell: the heredocs whose bodies follow, (delimiter, <<-, state before)
    body = 0  # the number of the last heredoc body met
    for line in text.split("\n"):
        if contexts is not None:
            contexts.append(body + 1 if bodies else 0)
        if bodies and (line.lstrip("\t") if bodies[0][1] else line) == bodies[0][0]:
            left_open = bodies.pop(0)[2]
            body += 1
            out.append(line)
            continue
        heredocs = shell_carry and not bodies
        opened = []
        quote, cut, i = left_open, len(line), 0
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
            here = HEREDOC.match(line, i) if heredocs and c == "<" and not line.startswith("<<<", i) else None
            if here and (i == 0 or line[i - 1] != "<"):
                opened.append((next(g for g in here.groups()[1:] if g is not None), here.group(1) == "-"))
                i, word_start, prev = here.end(), False, None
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
        if python:
            left_open = quote if quote is not None and len(quote) == 3 else None
        else:
            left_open = quote if carry else None
        bodies += [(word, tabs, left_open) for word, tabs in opened]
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


def main(argv):
    warn = tests = False
    while argv and argv[0] in ("--warn", "--tests"):
        warn, tests = warn or argv[0] == "--warn", tests or argv[0] == "--tests"
        argv = argv[1:]
    if tests:
        found = files(argv, SKIP_DIRS - TEST_DIRS) if argv else test_files()
    else:
        found = files(argv or [os.path.join(ROOT, d) for d in SHIPPED if os.path.exists(os.path.join(ROOT, d))])
    findings = []
    for f in found:
        kind = style(f)
        if kind is None:
            continue
        try:
            text = f.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        python = kind == "hash" and (f.suffix == ".py" or (text.startswith("#!") and "python" in text.split("\n", 1)[0]))
        if kind == "c":
            code = qmlscan.strip_comments(text)
        else:
            code = strip_hash_comments(text, python)
        lines = code.split("\n")
        allowed = fallback_lines(lines, kind)
        reference, problems = set(), []
        if tests:
            # Strings that span lines are read as such for the markers alone (shell quotes carried
            # across lines, Python's tokenizer): a marker there is text. The findings keep their
            # per-line reading.
            contexts = []
            if python:
                marker = python_marker_view(text)
            elif kind == "hash":
                marker = strip_hash_comments(text, carry=True, contexts=contexts).split("\n")
            else:
                marker = lines
            reference, problems = reference_lines(text.split("\n"), lines, marker, contexts)
        path = str(f.resolve())
        rel = os.path.relpath(path, ROOT) if path.startswith(ROOT + os.sep) else str(f)
        found_here = [(number, "notify-marker " + message) for number, message in problems]
        for number, line in enumerate(lines, 1):
            if number in allowed:
                line = FALLBACK.sub("", line, count=1)
            if number not in reference and NOTIFY.search(line):
                found_here.append((number, WRITER_MESSAGE[tests]))
        findings += [(rel, number, message, path) for number, message in sorted(found_here)]
    for rel, line, message, path in findings:
        print(f"{rel}:{line}: {message} | {qmlscan.source_line(path, line)}")
    print(f"config-notify-lint: {len(findings)} finding(s) in {len({x[0] for x in findings})} file(s)", file=sys.stderr)
    if warn:
        return 0
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
