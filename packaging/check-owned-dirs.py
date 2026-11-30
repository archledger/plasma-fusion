#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Every directory of Plasma Fusion's own (a name with "plasmafusion" or "plasma-fusion") that a
# path in the spec's %files creates must be owned by one of the spec's packages: as a %dir, as a
# listed directory (a trailing "/" owns it with everything below) or under such a directory. rpm
# creates a missing parent but does not remove it, so an unowned one stays behind after the
# packages are removed (2026-11-30: /usr/lib64/qt6/qml/org/plasmafusion after dnf remove).
#
#   packaging/check-owned-dirs.py [SPEC]    (default packaging/fedora/plasma-fusion.spec)
#
# Exit 0 when every such directory is owned, 1 with the list otherwise.
import os
import re
import sys

MACROS = {
    "_prefix": "/usr", "_bindir": "/usr/bin", "_libdir": "/usr/lib64", "_libexecdir": "/usr/libexec",
    "_datadir": "/usr/share", "_sysconfdir": "/etc", "_userunitdir": "/usr/lib/systemd/user",
    "_unitdir": "/usr/lib/systemd/system", "_mandir": "/usr/share/man", "_docdir": "/usr/share/doc",
    "_kf6_datadir": "/usr/share", "_kf6_bindir": "/usr/bin", "_kf6_libdir": "/usr/lib64",
    "_kf6_qtplugindir": "/usr/lib64/qt6/plugins", "_kf6_qmldir": "/usr/lib64/qt6/qml",
    "_qt6_qmldir": "/usr/lib64/qt6/qml", "_qt6_plugindir": "/usr/lib64/qt6/plugins",
    "_qt6_libdir": "/usr/lib64",
}
OURS = re.compile(r"plasma-?fusion", re.IGNORECASE)


def expand(text, defined):
    for _ in range(10):
        new = re.sub(r"%\{\??([A-Za-z0-9_]+)\}", lambda m: defined.get(m.group(1), m.group(0)), text)
        if new == text:
            break
        text = new
    return text


def files_entries(spec_text):
    """(path, is_dir_entry) for every path line of every %files section."""
    defined = dict(MACROS)
    for m in re.finditer(r"^%(?:global|define)\s+(\S+)\s+(.+)$", spec_text, re.MULTILINE):
        defined.setdefault(m.group(1), m.group(2).strip())
    out, in_files = [], False
    for raw in spec_text.splitlines():
        line = raw.strip()
        if line.startswith("%files"):
            in_files = True
            continue
        if re.match(r"^%(package|description|prep|build|install|check|changelog|post|pre|postun|preun|posttrans)\b", line):
            in_files = False
            continue
        if not in_files or not line or line.startswith("#") or line.startswith("%if") \
                or line.startswith("%else") or line.startswith("%endif"):
            continue
        if line.startswith(("%license", "%doc")):
            continue
        is_dir = False
        while line.startswith("%"):
            m = re.match(r"^%(dir|config(?:\([^)]*\))?|attr\([^)]*\)|ghost|verify\([^)]*\)|lang\([^)]*\))\s+(.*)$", line)
            if not m:
                break
            is_dir = is_dir or m.group(1) == "dir"
            line = m.group(2).strip()
        path = expand(line.split()[0], defined)
        if not path.startswith("/"):
            continue
        out.append((path, is_dir))
    return out


def unowned(entries):
    owned_exact, owned_tree = set(), set()
    for path, is_dir in entries:
        if path.endswith("/"):
            # %dir names the directory itself and owns nothing below it; a plain directory entry
            # (a %files path with a trailing slash) owns its whole tree.
            p = path.rstrip("/")
            owned_exact.add(p)
            if not is_dir:
                owned_tree.add(p)
        else:
            owned_exact.add(path)
    def is_owned(d):
        if d in owned_exact:
            return True
        return any(d == t or d.startswith(t + "/") for t in owned_tree)
    missing = set()
    for path, _is_dir in entries:
        parent = os.path.dirname(path.rstrip("/"))
        while parent not in ("", "/"):
            if OURS.search(os.path.basename(parent)) and not is_owned(parent):
                missing.add(parent)
            parent = os.path.dirname(parent)
    return sorted(missing)


def main(argv):
    spec = argv[1] if len(argv) > 1 else "packaging/fedora/plasma-fusion.spec"
    with open(spec, encoding="utf-8") as f:
        entries = files_entries(f.read())
    missing = unowned(entries)
    for d in missing:
        print("not owned by any package: %s" % d)
    print("check-owned-dirs: %d path(s), %d unowned Plasma Fusion director%s"
          % (len(entries), len(missing), "y" if len(missing) == 1 else "ies"))
    return 1 if missing else 0



# The two cases this checker exists for. Cheap enough to assert on every run, so a change in the
# parser cannot make a package pass silently again: a %dir entry names the directory only, while a
# plain directory entry owns its whole tree.
assert unowned([("/usr/share/", True), ("/usr/share/plasma-fusion/tool", False)]) == ["/usr/share/plasma-fusion"], \
    "%dir must not own the directories below it"
assert unowned([("/usr/share/plasma-fusion/", False), ("/usr/share/plasma-fusion/tool", False)]) == [], \
    "a plain directory entry owns its tree"

if __name__ == "__main__":
    sys.exit(main(sys.argv))
