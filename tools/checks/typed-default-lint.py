#!/usr/bin/python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Typed default lint: a function that Qt 6.12's QML compiler rejects.

  tools/checks/typed-default-lint.py [--warn] [PATH...]      default PATH: packages/

Since Qt 6.12.0 (qtdeclarative 3ae273857d, QTBUG-104751) the compiler stops on a typed parameter
that it has to initialize as a binding, with "Type annotations on default parameters are not
supported.", and the whole file fails to load. Up to Qt 6.11 the annotation was ignored there, so
the same file loads on Qt 6.11 and not on 6.12: KWin could not load the navigation effect on Arch
and KDE neon (its TaskList.qml's setTaskOffsetValue, `value: int` read by a later default).

A parameter is initialized as a binding when it has a default value or is destructured, or when
any default value in the same parameter list reads its name (Qt promotes it for the temporal dead
zone check: qv4compilerscanfunctions.cpp, ScanFunctions::enterFunction). The lint reports a typed
parameter in either case. A default that reads a property, a member (`other.value`) or a constant
is fine, and so is an untyped parameter. Arrow functions cannot have typed parameters in QML.

Every .qml file under PATH is read, the upstream files a package keeps (UPSTREAM-FILES) too: the
rule is the engine's, not a style. A .js file cannot have typed parameters at all. Not seen:
methods written without `function` (object literal and class methods, which Qt 6.12 rejects the
same way). Like Qt 6.12.1, the lint does not count a name in a template literal's ${} or in a
regular expression. A name that a nested function in a default only declares (its own parameter,
as in `later = (value) => 1`) counts as a read here, though Qt does not count it: rename it.
Over the 2288 QML files of Plasma, Qt and KWin on an Arch system with Qt 6.12.1 (2026-12-10) it
found only Plasma Fusion 0.9.0's TaskList.qml.

Findings, one per line as FILE:LINE: RULE message | source:
  typed-default   a typed parameter of a function Qt 6.12 rejects; give the parameter no type, or
                  move the default that reads it into the function's body

Exit status: 1 when anything is found, 0 otherwise; with --warn always 0 (tools/build.sh).
"""
import os
import pathlib
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qmlscan  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OPEN, CLOSE = "([{", ")]}"
# Where an operand is expected, after one of these or at the start, a `/` begins a regular
# expression; after a name, a number, a string or a closing bracket it divides.
REGEX_AFTER_CHARS = set("(,=:[!&|?{};+-*%<>~^")
REGEX_AFTER_WORDS = {"return", "typeof", "instanceof", "in", "of", "new", "delete", "void",
                     "throw", "case", "do", "else", "yield", "await"}


def blank_regex_literals(src):
    """The text with each regular expression literal made a string literal of the same length:
    the shared tokenizer would read its body as names, brackets and division. Strings stay whole;
    comments must be stripped first."""
    out = list(src)
    i, n, prev = 0, len(src), ""
    while i < n:
        c = src[i]
        if c in "\"'`":
            j = i + 1
            while j < n and src[j] != c and not (src[j] == "\n" and c != "`"):
                j += 2 if src[j] == "\\" else 1
            i, prev = j + 1, "operand"
            continue
        if c.isspace():
            i += 1
            continue
        if c == "/" and (prev == "" or prev in REGEX_AFTER_WORDS
                         or (len(prev) == 1 and prev in REGEX_AFTER_CHARS)):
            j, in_class = i + 1, False
            while j < n and src[j] != "\n" and (in_class or src[j] != "/"):
                if src[j] == "\\":
                    j += 1
                elif src[j] == "[":
                    in_class = True
                elif src[j] == "]":
                    in_class = False
                j += 1
            if j < n and src[j] == "/":
                j += 1
                while j < n and src[j].isalnum():  # the flags
                    j += 1
                out[i:j] = ['"'] + [" "] * (j - i - 2) + ['"']
                i, prev = j, "operand"
                continue
        if c.isalnum() or c in "_$":
            j = i
            while j < n and (src[j].isalnum() or src[j] in "_$"):
                j += 1
            word = src[i:j]
            i, prev = j, word if word in REGEX_AFTER_WORDS else "operand"
            continue
        i, prev = i + 1, c
    return "".join(out)


def parameter_lists(toks):
    """The token lists of each function's parameters, for `function name(...)` and
    `function(...)`."""
    for i, (kind, t, _ln, _end) in enumerate(toks):
        if kind != "id" or t != "function":
            continue
        j = i + 1
        if j < len(toks) and toks[j][0] == "id":
            j += 1
        if j >= len(toks) or toks[j][1] != "(":
            continue
        depth, k = 0, j
        while k < len(toks):
            if toks[k][1] in OPEN:
                depth += 1
            elif toks[k][1] in CLOSE:
                depth -= 1
                if depth == 0:
                    break
            k += 1
        yield toks[j + 1:k]


def split_parameters(tokens):
    """The parameter list split at its top-level commas."""
    params, current, depth = [], [], 0
    for tok in tokens:
        if tok[1] in OPEN:
            depth += 1
        elif tok[1] in CLOSE:
            depth -= 1
        if tok[1] == "," and depth == 0:
            params.append(current)
            current = []
        else:
            current.append(tok)
    if current:
        params.append(current)
    return params


def top_level_index(tokens, text):
    depth = 0
    for k, tok in enumerate(tokens):
        if tok[1] in OPEN:
            depth += 1
        elif tok[1] in CLOSE:
            depth -= 1
        elif tok[1] == text and depth == 0:
            return k
    return -1


def names_read(expr):
    """The plain names an expression reads: not a member after `.`, not an object literal key.
    A name after a spread's `...` is read (the tokenizer splits `...` into three dots)."""
    names, braces = set(), 0
    for k, (kind, t, _ln, _end) in enumerate(expr):
        if t == "{":
            braces += 1
        elif t == "}":
            braces -= 1
        if kind != "id":
            continue
        before = expr[k - 1][1] if k > 0 else ""
        after = expr[k + 1][1] if k + 1 < len(expr) else ""
        spread = k >= 3 and expr[k - 3][1] == expr[k - 2][1] == before == "."
        if before == "." and not spread:
            continue
        if braces > 0 and after == ":" and before in ("{", ","):
            continue
        names.add(t.split(".")[0])
    return names


def findings(text):
    toks = qmlscan.tokens(blank_regex_literals(qmlscan.strip_comments(text)))
    out = []
    for plist in parameter_lists(toks):
        params = []
        for seg in split_parameters(plist):
            rest = seg
            while rest and rest[0][1] == ".":  # a rest parameter's "..."
                rest = rest[1:]
            if not rest:
                continue
            eq = top_level_index(rest, "=")
            head = rest if eq < 0 else rest[:eq]
            params.append({
                "line": rest[0][2],
                "name": rest[0][1] if rest[0][0] == "id" else "",
                "destructured": rest[0][1] in ("{", "["),
                "typed": top_level_index(head, ":") >= 0,
                "default": rest[eq + 1:] if eq >= 0 else None,
            })
        read = set()
        for p in params:
            if p["default"] is not None:
                read |= names_read(p["default"])
        for p in params:
            if not p["typed"]:
                continue
            if p["default"] is not None:
                why = "has a default value"
            elif p["destructured"]:
                why = "is destructured"
            elif p["name"] in read:
                why = "is read by a default value"
            else:
                continue
            label = f"'{p['name']}'" if p["name"] else "a destructured parameter"
            message = (f"typed parameter {label} {why}: Qt 6.12 rejects the function"
                       " (\"Type annotations on default parameters are not supported\")")
            out.append((p["line"], message))
    return out


def main(argv):
    warn = False
    if argv and argv[0] == "--warn":
        warn, argv = True, argv[1:]
    paths = argv or [os.path.join(ROOT, "packages")]
    found = []
    for p in map(pathlib.Path, paths):
        for f in [p] if p.is_file() else sorted(p.rglob("*.qml")):
            path = str(f.resolve())
            rel = os.path.relpath(path, ROOT) if path.startswith(ROOT + os.sep) else str(f)
            for ln, msg in findings(f.read_text(encoding="utf-8", errors="replace")):
                found.append((rel, ln, msg, path))
    found.sort(key=lambda x: (x[0], x[1]))
    for rel, ln, msg, path in found:
        print(f"{rel}:{ln}: typed-default {msg} | {qmlscan.source_line(path, ln)}")
    print(f"typed-default-lint: {len(found)} finding(s) in {len({x[0] for x in found})} file(s)",
          file=sys.stderr)
    if warn:
        return 0
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
