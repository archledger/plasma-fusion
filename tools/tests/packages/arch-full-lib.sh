# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck shell=bash
#
# The helpers that the full repository's container tests, arch-full-stamp.sh, arch-full-pins.sh
# and arch-full-install.sh, share (sourced by each). The caller sets W, its work directory, which
# the builder user can read, before in_copy, srcinfo, mkpkg or publish runs, and has that user for
# in_copy and srcinfo: makepkg refuses root. publish also reads ROOT, the root whose sync copy of a
# database it drops (empty for the system's own).

# A check is a function; fail records what is wrong and the check goes on to its other assertions.
# shellcheck disable=SC2034 # FAILED is read by the scripts that source this file
BAD=0 FAILED=()
fail() { echo "  $*" >&2; BAD=1; }
run() {
  BAD=0
  "$1" || BAD=1
  if [ "$BAD" = 0 ]; then echo "PASS $1"; else FAILED+=("$1"); echo "FAIL $1"; fi
}
# exits CODE OUT COMMAND...: COMMAND exits CODE; its stdout is kept in OUT, its stderr in OUT.err.
exits() {
  local want=$1 out=$2 rc=0
  shift 2
  "$@" >"$out" 2>"$out.err" || rc=$?
  [ "$rc" = "$want" ] && return 0
  fail "exit $rc, not $want: ${1##*/} ${*:2}"
  tail -n 15 "$out.err" | sed 's/^/    | /' >&2
  return 1
}
has() { # FILE LINE...: FILE has each LINE
  local f=$1 l
  shift
  for l in "$@"; do grep -qxF -- "$l" "$f" || fail "${f##*/} lacks '$l'"; done
}
lacks() { # FILE ERE: FILE can be read, and no line of it matches
  local rc=0
  grep -qE -- "$2" "$1" || rc=$?
  case $rc in
    0) fail "${1##*/} has '$(grep -E -- "$2" "$1" | head -n 1)'" ;;
    1) ;;
    *) fail "${1##*/} could not be read for '$2' (grep exited $rc)" ;;
  esac
}
# in_copy PKGBUILD COMMAND...: COMMAND as builder in a new directory holding a copy of PKGBUILD.
# A caller runs it where set -e is off (run's checks), so each step is checked: COMMAND runs only
# on a whole copy, never on part of a recipe or in another directory.
in_copy() {
  local d
  d=$(mktemp -d -p "$W") || { fail "in_copy: no new directory in $W"; return 1; }
  cp -- "$1" "$d/PKGBUILD" || { fail "in_copy: $1 could not be copied"; return 1; }
  chown -R builder "$d" || { fail "in_copy: $d could not be given to builder"; return 1; }
  shift
  (cd "$d" && runuser -u builder -- "$@")
}
# srcinfo PKGBUILD OUT: its .SRCINFO, read as builder, without the tab that indents the fields.
srcinfo() { in_copy "$1" makepkg --printsrcinfo | sed 's/^\t//' >"$2"; }
# jv FILE KEY...: a JSON value, one item per line: a list's items, a map's "key value" pairs (a
# list value as its words).
jv() {
  python3 -I -c '
import json, sys
v = json.load(open(sys.argv[1]))
for k in sys.argv[2:]:
    v = v[k]
if isinstance(v, dict):
    for k, x in v.items():
        print(k, x if isinstance(x, str) else " ".join(x))
elif isinstance(v, list):
    for x in v:
        print(x)
else:
    print(v)
' "$@"
}
# field SRCINFO PACKAGE NAME: NAME's values for PACKAGE in a .SRCINFO read by srcinfo, one per
# line: the package's own, else pkgbase's (as makepkg reads a split package).
field() {
  awk -F ' = ' -v want="$2" -v f="$3" '
    /^pkgbase = / { sec = ""; next }
    /^pkgname = / { sec = $2; next }
    $1 == f { if (sec == "") base[++nb] = $2; else if (sec == want) own[++no] = $2 }
    END {
      if (no) for (i = 1; i <= no; i++) print own[i]
      else for (i = 1; i <= nb; i++) print base[i]
    }' "$1"
}
# pins_edit IN OUT PYTHON: OUT is the pins IN with PYTHON run on p (its "pins" object).
pins_edit() {
  python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
p = d["pins"]
exec(sys.argv[3])
json.dump(d, open(sys.argv[2], "w"))' "$@"
}
# mkpkg DIR NAME VERSION ARCH [LINE...]: DIR/NAME-VERSION-ARCH.pkg.tar.zst, a package of one
# .PKGINFO and no files: NAME at VERSION ([EPOCH:]PKGVER-PKGREL), with each LINE ("depend = …",
# "provides = …", "conflict = …", "replaces = …") as makepkg writes them. With MKPKG_TREE set to a
# directory, the package also carries that directory's files (usr/... for /usr/...).
mkpkg() {
  local dir=$1 name=$2 version=$3 arch=$4 t
  local -a tree=() top=()
  shift 4
  t=$(mktemp -d -p "$W")
  {
    printf '%s\n' "pkgname = $name" "pkgbase = $name" "pkgver = $version" \
      "pkgdesc = $name, metadata only (${0##*/})" "builddate = 0" \
      "packager = ${0##*/}" "size = 0" "arch = $arch"
    if [ $# -gt 0 ]; then printf '%s\n' "$@"; fi
  } >"$t/.PKGINFO"
  # The tree's own names (usr/...), as makepkg stores them: pacman installs no ./usr/... entry.
  if [ -n "${MKPKG_TREE-}" ]; then
    mapfile -t top < <(ls -A -- "$MKPKG_TREE")
    tree=(-C "$MKPKG_TREE" "${top[@]}")
  fi
  bsdtar --zstd -cf "$dir/$name-$version-$arch.pkg.tar.zst" -C "$t" .PKGINFO "${tree[@]}" ||
    { rm -rf -- "$t"; return 1; }
  rm -rf -- "$t"
}

# publish REPO [FILE...]: repository REPO ($W/repo/REPO) holds the packages FILE... alone; a
# FILE.sig given too goes beside FILE, and repo-add puts it in the database. The copy of the
# database in ROOT's sync directory goes, so the next -Sy reads it anew: pacman fetches a file://
# database only when it is newer than its copy, to the second, and a check republishes within one.
publish() {
  local r=$W/repo/$1 db=$1 f
  local -a pkgs=()
  shift
  rm -rf -- "$r" && mkdir -p -- "$r" || { fail "[$db] could not be made"; return 1; }
  for f in "$@"; do
    ln -s -- "$f" "$r/" || { fail "[$db] could not be made"; return 1; }
    case $f in *.sig) ;; *) pkgs+=("$r/${f##*/}") ;; esac
  done
  if [ "${#pkgs[@]}" -gt 0 ]; then
    repo-add -q "$r/$db.db.tar.gz" "${pkgs[@]}" || { fail "repo-add [$db] failed"; return 1; }
  elif ! repo-add -q "$r/$db.db.tar.gz" >/dev/null 2>&1; then # it warns: an empty database
    fail "repo-add [$db] failed"
    return 1
  fi
  rm -f -- "$ROOT/var/lib/pacman/sync/$db.db"
}

# si_field FIELD NAME: the words of FIELD (Version, Provides, Depends On, ...) in pacman -Si NAME,
# its first repository's entry, one per line (None for an empty field). The field goes on over the
# lines that start with spaces: pacman wraps it when COLUMNS is exported, even into a pipe.
si_field() {
  LC_ALL=C pacman -Si "$2" | awk -v re="^$1 +: " '
    /^[^ ]/ { if (on) done = 1; on = !done && $0 ~ re; sub(re, "") }
    on { for (i = 1; i <= NF; i++) print $i }'
}
