#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The full repository's recipe helpers (packaging/arch/full-repo/: rules.sh, pins.sh, stamp.sh)
# and the kwin-fusion recipe they stamp, in an archlinux container as root, the way the full
# repository's build calls them: pins.sh and stamp.sh run as root and must run makepkg as the
# unprivileged builder themselves (makepkg refuses root). The checks named "current Arch" read
# Arch's sync databases as they are today; every fixture other than fixtures/pins-6.8.4.json and
# fixtures/gate-6.8.4.sh (recipes, pacman repositories) is made here. docs/parts/system.md.
#
#   podman run --rm -v "$PWD:/src:ro,z" docker.io/library/archlinux:base \
#     bash /src/tools/tests/packages/arch-full-stamp.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
FR=$ROOT/packaging/arch/full-repo
STAMP=$FR/stamp.sh PINS=$FR/pins.sh RULES=$FR/rules.sh
FIX=$ROOT/tools/tests/packages/fixtures
KWIN=$ROOT/packaging/arch/kwin-fusion.PKGBUILD
PF=$ROOT/packaging/arch/PKGBUILD
GATE=$ROOT/tools/device/gate/plasma-fusion-gate.sh
KEY=F35053398E3C80FE20891B82C10B8492BD7F30C6
KWIN_GIT=kwin-fusion::git+https://github.com/archledger/kwin.git
A=0123456789abcdef0123456789abcdef01234567 # the fork commit a candidate is stamped with
B=89abcdef0123456789abcdef0123456789abcdef # the recipes commit
# The pins fixture's Plasma depends of kwin-fusion.
TEN=(aurorae breeze kdecoration kglobalacceld knighttime kscreenlocker kwayland libplasma milou
     plasma-activities)

[ "$(id -u)" = 0 ] || { echo "arch-full-stamp: run as root in an archlinux container" >&2; exit 1; }
pacman -Syu --noconfirm --needed base-devel python >/dev/null
id -u builder >/dev/null 2>&1 || useradd -m builder
W=$(mktemp -d)
chmod 755 "$W"
trap 'rm -rf "$W"' EXIT

# A check is a function; fail records what is wrong and the check goes on to its other assertions.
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
lacks() { # FILE ERE: no line of FILE matches
  if grep -qE -- "$2" "$1"; then fail "${1##*/} has '$(grep -E -- "$2" "$1" | head -n 1)'"; fi
}
# in_copy PKGBUILD COMMAND...: COMMAND as builder in a new directory holding a copy of PKGBUILD.
in_copy() {
  local d
  d=$(mktemp -d -p "$W")
  cp -- "$1" "$d/PKGBUILD"
  chown -R builder "$d"
  shift
  (cd "$d" && runuser -u builder -- "$@")
}
# srcinfo PKGBUILD OUT: its .SRCINFO, read as builder, without the tab that indents the fields.
srcinfo() { in_copy "$1" makepkg --printsrcinfo | sed 's/^\t//' >"$2"; }
# xdata PKGBUILD OUT: its xdata entries in .SRCINFO's form. makepkg 7.1's .SRCINFO leaves xdata out
# (makepkg writes it into the built package's .PKGINFO only), so the file is sourced, as builder.
xdata() {
  # shellcheck disable=SC2016 # expanded by the inner shell
  in_copy "$1" bash -c '. ./PKGBUILD && printf "xdata = %s\n" "${xdata[@]}"' >"$2"
}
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
# stamp_kwin OUT FROM [PINS] [IN]: stamp kwin-fusion for v6.8.5-pf1, commit A, recipes B, set 157.
stamp_kwin() {
  "$STAMP" kwin-fusion --pins "${3:-$FIX/pins-6.8.4.json}" --tag v6.8.5-pf1 --commit "$A" \
    --from "$2" --recipes "$B" --pkgrel 157 "${4:-$KWIN}" "$1"
}
pins() { "$PINS" --kwin-pkgbuild "$KWIN" --pf-pkgbuild "$PF" --gate "${1:-$GATE}"; }
# mini_recipe FILE LINE...: a recipe with kwin-fusion's one-line variables and LINEs (its depends).
mini_recipe() {
  local f=$1
  shift
  # shellcheck disable=SC2016 # the recipe's own variables
  printf '%s\n' '_upstream=6.8.4' '_pfnum=1' 'pkgname=kwin-fusion' \
    'pkgver=${_upstream}.pf${_pfnum}' 'pkgrel=1' 'arch=(x86_64)' \
    "source=(\"$KWIN_GIT#tag=v\${_upstream}-pf\${_pfnum}?signed\")" "sha256sums=('SKIP')" \
    "validpgpkeys=('$KEY')" "$@" 'package() {' '  :' '}' >"$f"
}
bounded() { local n; for n in "$@"; do printf '%s\n' "$n>=6.8.0" "$n<6.8.80"; done; }
# block_ok IN OUT: OUT's depends block is one block, every word holding an operator is
# single-quoted (or the "NAME=$pkgver" form), no line the stamp wrote is over 100 columns other than
# the one-line source= and xdata= (two full commit ids do not fit), and OUT parses.
block_ok() {
  local w
  [ "$(grep -cE '^[[:space:]]*depends=\(' "$2")" = 1 ] || fail "${2##*/}: not exactly one depends=("
  while read -r w; do
    case $w in
      *[\<\>=]*) [[ $w =~ ^\'[^\']*\'$ || $w =~ ^\"[^\"]*=\$\{?pkgver\}?\"$ ]] ||
        fail "${2##*/}: an unquoted bound: $w" ;;
    esac
  done < <(awk '/^[[:space:]]*depends=\(/ { on = 1 }
    on { print }
    on && /\)[[:space:]]*$/ { exit }' "$2" |
    sed 's/^[[:space:]]*depends=(//; s/)[[:space:]]*$//' | tr -s ' \t' '\n\n' | grep .)
  if grep -vxF -f "$1" "$2" | grep -vE '^(source|xdata)=' | awk 'length > 100' | grep .; then
    fail "${2##*/}: the stamp wrote a line over 100 columns"
  fi
  bash -n "$2" || fail "${2##*/} does not parse"
}
# The first Depends On of pacman -Si NAME, one name per line, without version constraints. The
# field goes on over the lines that start with spaces: pacman wraps it when COLUMNS is exported.
arch_depends() {
  LC_ALL=C pacman -Si "$1" | awk '
    /^[^ ]/ { if (on) done = 1; on = !done && /^Depends On +: /; sub(/^Depends On +: /, "") }
    on { for (i = 1; i <= NF; i++) print $i }' |
    sed 's/[<>=].*//' | grep -vx None | LC_ALL=C sort -u
}
upstream() { # NAME: the sync database's version without its pkgrel
  local v
  v=$(LC_ALL=C pacman -Si "$1" | awk '/^Version/ { print $3; exit }')
  echo "${v%-*}"
}

check_pkgver_of_tag() {
  local t
  [ "$("$STAMP" pkgver-of-tag v6.8.4-pf1)" = 6.8.4.pf1 ] || fail "v6.8.4-pf1 is not 6.8.4.pf1"
  [ "$("$STAMP" pkgver-of-tag v6.8.4.1-pf2)" = 6.8.4.1.pf2 ] ||
    fail "v6.8.4.1-pf2 is not 6.8.4.1.pf2"
  for t in v6.8-pf1 v6.8.4-pf0; do exits 2 "$W/out" "$STAMP" pkgver-of-tag "$t"; done
}

check_bounds() {
  local v
  want_bounds() { [ "$("$STAMP" bounds "$1")" = "$2" ] || fail "bounds $1 are not '$2'"; }
  for v in 6.8.4 6.8.5.1; do want_bounds "$v" "6.8.0 6.8.80"; done
  for v in 6.8.80 6.8.90 6.8.91; do want_bounds "$v" "6.8.80 6.9.80"; done
  want_bounds 6.9.0 "6.9.0 6.9.80"
  want_bounds 6.10.2 "6.10.0 6.10.80"
  for v in 5.90.0 6.8; do exits 2 "$W/out" "$STAMP" bounds "$v"; done
  [ "$(vercmp 6.8.90 6.8.80)" = 1 ] || fail "vercmp 6.8.90 6.8.80 is not 1"
  [ "$(vercmp 6.8.5 6.8.80)" = -1 ] || fail "vercmp 6.8.5 6.8.80 is not -1"
}

check_kwin_candidate() {
  local s=$W/candidate.SRCINFO m
  exits 0 "$W/out" stamp_kwin "$W/candidate.PKGBUILD" commit || return 1
  srcinfo "$W/candidate.PKGBUILD" "$s"
  has "$s" "pkgver = 6.8.5.pf1" "pkgrel = 157" "depends = libinput.so" \
    "provides = kwin=6.8.5.pf1" "conflicts = kwin" "replaces = kwin" \
    "source = $KWIN_GIT#commit=$A"
  for m in qt6-base qt6-5compat qt6-declarative qt6-svg qt6-tools; do
    has "$s" "depends = $m=6.12.1"
  done
  if grep -vqx 'depends = qt6-[a-z0-9-]*=6\.12\.1' < <(grep '^depends = qt6-' "$s"); then
    fail "an unpinned Qt module: $(grep '^depends = qt6-' "$s" | grep -vx '.*=6\.12\.1' | xargs)"
  fi
  for m in "${TEN[@]}"; do has "$s" "depends = $m>=6.8.0" "depends = $m<6.8.80"; done
  lacks "$s" "^depends = ($(IFS='|'; echo "${TEN[*]}"))$"
  lacks "$s" '^depends = plasma-workspace'
  lacks "$s" '^validpgpkeys'
  xdata "$W/candidate.PKGBUILD" "$W/candidate.xdata"
  has "$W/candidate.xdata" "xdata = source=archledger/kwin@$A" "xdata = recipes=$B" \
    "xdata = set=157"
}

check_kwin_tag_build() {
  exits 0 "$W/out" stamp_kwin "$W/tag.PKGBUILD" tag || return 1
  srcinfo "$W/tag.PKGBUILD" "$W/tag.SRCINFO"
  has "$W/tag.SRCINFO" "source = $KWIN_GIT#tag=v6.8.5-pf1?signed" "validpgpkeys = $KEY"
}

check_kwin_refuses() {
  exits 2 "$W/out" "$STAMP" kwin-fusion --pins "$FIX/pins-6.8.4.json" --tag v6.8.5-pf1 \
    --commit abc --from commit --recipes "$B" --pkgrel 157 "$KWIN" "$W/refused.PKGBUILD"
  exits 2 "$W/out" "$STAMP" kwin-fusion --pins "$FIX/pins-6.8.4.json" --tag v6.8.5-pf1 \
    --commit "$A" --from commit --recipes "$B" --pkgrel 1.full1 "$KWIN" "$W/refused.PKGBUILD"
  python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
del d["pins"]["qt"]
json.dump(d, open(sys.argv[2], "w"))' "$FIX/pins-6.8.4.json" "$W/no-qt.json"
  exits 2 "$W/out" stamp_kwin "$W/refused.PKGBUILD" commit "$W/no-qt.json"
  # so[kwin-fusion] is required: without it the stamp would drop the soname depends.
  python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
del d["pins"]["so"]["kwin-fusion"]
json.dump(d, open(sys.argv[2], "w"))
del d["pins"]["so"]
json.dump(d, open(sys.argv[3], "w"))' "$FIX/pins-6.8.4.json" "$W/no-so-kwin.json" "$W/no-so.json"
  exits 2 "$W/out" stamp_kwin "$W/refused.PKGBUILD" commit "$W/no-so-kwin.json" &&
    has "$W/out.err" "stamp.sh: $W/no-so-kwin.json: the pins have no pins.so.kwin-fusion"
  exits 2 "$W/out" stamp_kwin "$W/refused.PKGBUILD" commit "$W/no-so.json"
  # A one-line variable the stamp sets must be there exactly once.
  sed '/^pkgrel=/p' "$KWIN" >"$W/pkgrel-twice.PKGBUILD"
  exits 2 "$W/out" stamp_kwin "$W/refused.PKGBUILD" commit "" "$W/pkgrel-twice.PKGBUILD"
  sed '/^_pfnum=/d' "$KWIN" >"$W/no-pfnum.PKGBUILD"
  exits 2 "$W/out" stamp_kwin "$W/refused.PKGBUILD" commit "" "$W/no-pfnum.PKGBUILD"
  [ ! -e "$W/refused.PKGBUILD" ] || fail "a refused stamp wrote its output"
}

check_kwin_depends_cover_arch() {
  local missing
  srcinfo "$KWIN" "$W/recipe.SRCINFO"
  missing=$(comm -23 <(arch_depends kwin) \
    <(sed -n 's/^depends = //p' "$W/recipe.SRCINFO" | sed 's/[<>=].*//' | LC_ALL=C sort -u))
  [ -z "$missing" ] || fail "Arch's kwin depends on what kwin-fusion does not:" $missing
}

check_makepkg_runs_as_builder_under_root() {
  local d log=$W/makepkg-users n
  d=$(mktemp -d -p "$W")
  cp "$KWIN" "$d/PKGBUILD"
  exits 10 "$W/out" bash -c 'cd "$1" && makepkg --printsrcinfo' _ "$d"
  mkdir -p "$W/wrap"
  : >"$log"
  chmod 666 "$log"
  printf '#!/bin/sh\nid -un >>%s\nexec /usr/bin/makepkg "$@"\n' "$log" >"$W/wrap/makepkg"
  chmod 755 "$W/wrap/makepkg"
  exits 0 "$W/out" env PATH="$W/wrap:$PATH" "$PINS" --kwin-pkgbuild "$KWIN" --pf-pkgbuild "$PF" \
    --gate "$GATE"
  n=$(wc -l <"$log")
  [ "$n" -gt 0 ] || fail "pins.sh never ran makepkg"
  PATH="$W/wrap:$PATH" exits 0 "$W/out" stamp_kwin "$W/wrapped.PKGBUILD" commit
  [ "$(wc -l <"$log")" -gt "$n" ] || fail "stamp.sh never ran makepkg"
  if grep -vqx builder "$log"; then
    fail "makepkg ran as $(grep -vx builder "$log" | sort -u | tr '\n' ' ')"
  fi
  PF_MAKEPKG_USER=nosuchuser exits 2 "$W/nouser" pins &&
    has "$W/nouser.err" "pins.sh: no user nosuchuser to run makepkg"
  PF_MAKEPKG_USER=nosuchuser exits 2 "$W/nouser" stamp_kwin "$W/nouser.PKGBUILD" commit &&
    has "$W/nouser.err" "stamp.sh: no user nosuchuser to run makepkg"
}

check_stamp_rewrites_multiline_blocks() {
  local d
  [ "$(awk '/^depends=\(/ { on = 1 } on { n++ } on && /\)[[:space:]]*$/ { print n; exit }' \
    "$KWIN")" -gt 1 ] || fail "kwin-fusion.PKGBUILD's depends fit on one line"
  exits 0 "$W/out" stamp_kwin "$W/multi.PKGBUILD" commit || return 1
  block_ok "$KWIN" "$W/multi.PKGBUILD"
  srcinfo "$KWIN" "$W/recipe.SRCINFO"
  srcinfo "$W/multi.PKGBUILD" "$W/multi.SRCINFO"
  sed -n 's/^depends = //p' "$W/recipe.SRCINFO" | while read -r d; do
    case " ${TEN[*]} " in *" $d "*) bounded "$d"; continue ;; esac
    case $d in qt6-*) echo "$d=6.12.1" ;; *) echo "$d" ;; esac
  done >"$W/multi.want"
  echo libinput.so >>"$W/multi.want"
  diff -u "$W/multi.want" <(sed -n 's/^depends = //p' "$W/multi.SRCINFO") >&2 ||
    fail "the stamped kwin-fusion's depends are not the recipe's, pinned"
  # Every token form the recipes use, across lines, with the closing ) on its own line.
  # shellcheck disable=SC2016 # the recipe's own expansions
  mini_recipe "$W/forms.in" \
    "depends=(aurorae 'breeze' \"kdecoration\" 'breeze-icons>=6.30' qt6-svg=6.0" \
    "         kglobalacceld knighttime kscreenlocker kwayland milou plasma-activities" \
    '         libplasma "kwin-fusion-data=$pkgver" "kwin-fusion-x=${pkgver}" glibc qt6-base' ')'
  exits 0 "$W/out" stamp_kwin "$W/forms.PKGBUILD" commit "" "$W/forms.in" || return 1
  block_ok "$W/forms.in" "$W/forms.PKGBUILD"
  grep -qF '"kwin-fusion-data=$pkgver" "kwin-fusion-x=${pkgver}"' "$W/forms.PKGBUILD" ||
    fail "forms.PKGBUILD: the \$pkgver words are not kept as written"
  srcinfo "$W/forms.PKGBUILD" "$W/forms.SRCINFO"
  {
    bounded aurorae breeze kdecoration
    printf '%s\n' 'breeze-icons>=6.30' qt6-svg=6.12.1
    bounded kglobalacceld knighttime kscreenlocker kwayland milou plasma-activities libplasma
    printf '%s\n' kwin-fusion-data=6.8.5.pf1 kwin-fusion-x=6.8.5.pf1 glibc qt6-base=6.12.1 \
      libinput.so
  } >"$W/forms.want"
  diff -u "$W/forms.want" <(sed -n 's/^depends = //p' "$W/forms.SRCINFO") >&2 ||
    fail "the stamped token forms' depends are not the expected list"
}

check_rules_library_is_pure() {
  local f
  bash -n "$RULES" || fail "rules.sh does not parse"
  # shellcheck disable=SC2016 # expanded by the inner shell
  env -i bash --norc --noprofile -c '
    : # bash sets PIPESTATUS after its first command
    { compgen -v; set -o; shopt -p; } >"$2/rules.before"
    . "$1" >"$2/rules.printed" 2>&1
    { compgen -v; set -o; shopt -p; } >"$2/rules.after"
    compgen -A function >"$2/rules.functions"' _ "$RULES" "$W"
  [ ! -s "$W/rules.printed" ] || fail "sourcing rules.sh printed: $(head -n 3 "$W/rules.printed")"
  diff "$W/rules.before" "$W/rules.after" >&2 || fail "sourcing rules.sh set variables or options"
  grep -q . "$W/rules.functions" || fail "rules.sh defines no function"
  if grep -vq '^pf_' "$W/rules.functions"; then
    fail "rules.sh defines $(grep -v '^pf_' "$W/rules.functions" | tr '\n' ' ')"
  fi
  for f in pf_pkgver_of_tag pf_bounds pf_bound_words pf_conflict_word; do
    grep -qx "$f" "$W/rules.functions" || fail "rules.sh lacks $f"
  done
  # shellcheck disable=SC2016 # expanded by the inner shell
  env -i bash --norc --noprofile -c '. "$1"
    pf_bound_words bluedevil 1 6.8.0 6.8.80
    pf_bound_words kwayland 0 6.8.0 6.8.80
    pf_bound_words kwayland "" 6.8.0 6.8.80
    pf_conflict_word bluedevil 1 6.8.80
    pf_conflict_word plasma-nm "" 6.8.80
    pf_conflict_word plasma-pa 0 6.8.80' _ "$RULES" >"$W/rules.words"
  printf '%s\n' 'bluedevil>=1:6.8.0 bluedevil<1:6.8.80' 'kwayland>=6.8.0 kwayland<6.8.80' \
    'kwayland>=6.8.0 kwayland<6.8.80' 'bluedevil>=1:6.8.80' 'plasma-nm>=6.8.80' \
    'plasma-pa>=6.8.80' | diff -u - "$W/rules.words" >&2 || fail "rules.sh's bound words differ"
}

check_stamp_refuses_unknown_tokens() {
  local bad i=0 n
  # shellcheck disable=SC2016 # the recipes' own text
  for bad in '"${_deps[@]}"' '`echo x`' '$(echo x)' '# comment' '"x=$pkgrel"' 'glibc \'; do
    i=$((i + 1))
    mini_recipe "$W/bad$i.PKGBUILD" 'depends=(aurorae breeze kdecoration kglobalacceld knighttime' \
      "         $bad" '         kscreenlocker kwayland libplasma milou plasma-activities)'
    n=$(grep -nF -- "$bad" "$W/bad$i.PKGBUILD" | cut -d: -f1)
    exits 2 "$W/out" stamp_kwin "$W/bad$i.out" commit "" "$W/bad$i.PKGBUILD" || continue
    grep -qF "bad$i.PKGBUILD:$n:" "$W/out.err" ||
      fail "the refusal of $bad does not name line $n: $(cat "$W/out.err")"
  done
  mini_recipe "$W/twice.PKGBUILD" "depends=(${TEN[*]})" 'depends=(glibc)'
  exits 2 "$W/out" stamp_kwin "$W/twice.out" commit "" "$W/twice.PKGBUILD" &&
    { grep -qF "twice.PKGBUILD:11:" "$W/out.err" || fail "the second block's line is not named"; }
}

check_pins_from_current_arch() {
  local p=$W/pins.json m
  exits 0 "$p" pins || return 1
  jv "$p" pins qt_modules >"$W/qt_modules"
  for m in qt6-base $(arch_depends kwin | grep '^qt6-'); do
    grep -qx "$m" "$W/qt_modules" || fail "qt_modules lacks $m"
  done
  jv "$p" pins plasma_deps >"$W/plasma_deps"
  has "$W/plasma_deps" libplasma kdecoration
  lacks "$W/plasma_deps" '^(kconfig|plasma-workspace)$'
  [ "$(jv "$p" pins bounds | paste -sd ' ')" = \
    "$("$STAMP" bounds "$(upstream plasma-workspace)")" ] ||
    fail "bounds are not stamp.sh bounds of plasma-workspace's version"
  grep -qx libinput.so < <(jv "$p" pins so | awk '$1 == "kwin-fusion"' | tr ' ' '\n') ||
    fail "so[kwin-fusion] lacks libinput.so"
  sed -n 's/^[[:space:]]*\[pacman\]="\(.*\)"[[:space:]]*$/\1/p' "$GATE" | tr ' ' '\n' |
    grep -vxE 'kwin|qt6-.*' | LC_ALL=C sort -u >"$W/watched.want"
  diff -u "$W/watched.want" <(jv "$p" pins plasma_watched | LC_ALL=C sort) >&2 ||
    fail "plasma_watched is not the login check's names without kwin and Qt"
  diff -u <(pacman -Sgq plasma | LC_ALL=C sort -u) \
    <(jv "$p" pins plasma_group | cut -d' ' -f1 | LC_ALL=C sort) >&2 ||
    fail "plasma_group is not pacman -Sgq plasma"
  jv "$p" pins plasma_held_depends | LC_ALL=C sort >"$W/held_depends"
  jv "$p" pins plasma_held_conflicts | LC_ALL=C sort >"$W/held_conflicts"
  [ -z "$(comm -12 "$W/held_depends" "$W/held_conflicts")" ] || fail "a member is held twice"
  lacks "$W/held_depends" '^kwin$'
  lacks "$W/held_conflicts" '^kwin$'
  diff -u <(pacman -Sgq plasma | grep -vx kwin | LC_ALL=C sort -u) \
    <(LC_ALL=C sort "$W/held_depends" "$W/held_conflicts") >&2 ||
    fail "the held lists are not the group without kwin"
  has "$W/held_depends" plasma-desktop plasma5support systemsettings layer-shell-qt
  while read -r m; do has "$W/held_depends" "$m"; done <"$W/watched.want"
  has "$W/held_conflicts" plasma-nm
  grep -qx 'bluedevil 1' < <(jv "$p" pins epoch) || fail "epoch[bluedevil] is not 1"
}

# pacman wraps long fields when COLUMNS is exported, into a pipe too, so pins.sh and this test's
# own reading of pacman -Si must read the same at any width.
check_columns_change_nothing_read() {
  local narrow=40 n
  local -a names
  # Preconditions, so this cannot pass on its own: at this width kwin's Depends On wraps, and so
  # does the Provides of at least one of its dependencies.
  grep -q '^ ' < <(COLUMNS=$narrow LC_ALL=C pacman -Si kwin) ||
    fail "pacman -Si kwin does not wrap at COLUMNS=$narrow"
  mapfile -t names < <(arch_depends kwin)
  n=$(COLUMNS=$narrow LC_ALL=C pacman -Si "${names[@]}" 2>/dev/null |
    awk '/^[^ ]/ { p = /^Provides/ } /^ / && p { n++ } END { print n + 0 }')
  [ "$n" -gt 0 ] || fail "no Provides of kwin's dependencies wraps at COLUMNS=$narrow"
  exits 0 "$W/pins-wide.json" env -u COLUMNS "$PINS" --kwin-pkgbuild "$KWIN" --pf-pkgbuild "$PF" \
    --gate "$GATE" || return 1
  exits 0 "$W/pins-narrow.json" env COLUMNS=$narrow "$PINS" --kwin-pkgbuild "$KWIN" \
    --pf-pkgbuild "$PF" --gate "$GATE" || return 1
  diff -u "$W/pins-wide.json" "$W/pins-narrow.json" >&2 ||
    fail "pins.sh reads other pins at COLUMNS=$narrow"
  diff -u <(unset COLUMNS; arch_depends kwin) <(export COLUMNS=$narrow; arch_depends kwin) >&2 ||
    fail "this test reads other kwin depends at COLUMNS=$narrow"
}

check_pins_gate_refusals() {
  sed 's/\[pacman\]="/&kconfig /' "$FIX/gate-6.8.4.sh" >"$W/gate-kconfig.sh"
  exits 2 "$W/out" pins "$W/gate-kconfig.sh" &&
    { grep -qF "the login check watches kconfig, which is not in Arch's plasma group" \
      "$W/out.err" || fail "the kconfig refusal does not say why"; }
  grep -vF '[pacman]=' "$FIX/gate-6.8.4.sh" >"$W/gate-none.sh"
  exits 2 "$W/out" pins "$W/gate-none.sh"
  # shellcheck disable=SC2016 # literal
  sed 's/\[pacman\]="/&$(echo kwin) /' "$FIX/gate-6.8.4.sh" >"$W/gate-subst.sh"
  exits 2 "$W/out" pins "$W/gate-subst.sh"
}

# Fixture repositories: empty packages built by makepkg as builder (dummies), each repository in
# its own pacman configuration and database directory, used through a pacman wrapper first in PATH.
dummies() { # POOL VERSION GROUP|- NAME...: packages NAME... at [EPOCH:]VERSION into $W/pool/POOL
  local d=$W/pool/$1 v=$2 g=$3 n
  shift 3
  mkdir -p "$d"
  {
    printf '%s\n' pkgbase=pf-fixture "pkgname=($*)" "pkgver=${v#*:}" pkgrel=1 \
      'pkgdesc="fixture"' 'arch=(any)'
    if [[ $v == *:* ]]; then echo "epoch=${v%%:*}"; fi
    for n in "$@"; do
      if [ "$g" = - ]; then
        echo "package_$n() { :; }"
      else
        echo "package_$n() { groups=($g); }"
      fi
    done
  } >"$d/PKGBUILD"
  chown -R builder "$d"
  (cd "$d" && runuser -u builder -- makepkg --noconfirm --nodeps >"$d.log" 2>&1) ||
    { cat "$d.log" >&2; return 1; }
}
repo() { # NAME POOL...: repository NAME of the POOLs' packages, and $W/repo-NAME/bin/pacman
  local name=$1 r=$W/repo-$1 p
  shift
  mkdir -p "$r/pkgs" "$r/db" "$r/bin"
  for p in "$@"; do cp "$W/pool/$p"/*.pkg.tar.zst "$r/pkgs/"; done
  repo-add -q "$r/pkgs/$name.db.tar.gz" "$r"/pkgs/*.pkg.tar.zst
  printf '%s\n' '[options]' "DBPath = $r/db/" 'Architecture = auto' "[$name]" 'SigLevel = Never' \
    "Server = file://$r/pkgs" >"$r/pacman.conf"
  pacman --config "$r/pacman.conf" -Sy >/dev/null
  printf '#!/bin/sh\nexec /usr/bin/pacman --config %s "$@"\n' "$r/pacman.conf" >"$r/bin/pacman"
  chmod 755 "$r/bin/pacman"
}
fixture_repos() {
  [ ! -d "$W/repo-pf-ok" ] || return 0
  local qt
  srcinfo "$KWIN" "$W/k.SRCINFO" && srcinfo "$PF" "$W/p.SRCINFO" || return 1
  # qt6-base and every Qt module the recipes depend on: pins.sh records each at the fixture's Qt.
  qt=$({ echo qt6-base; sed -n 's/^depends = \(qt6-[^<>=]*\).*/\1/p' "$W/k.SRCINFO" \
    "$W/p.SRCINFO"; } | sort -u)
  # shellcheck disable=SC2086 # one word per module
  dummies qt 6.12.1 - $qt || return 1
  dummies plasma 6.8.4 plasma kwin plasma-workspace plasma-desktop kscreenlocker kdecoration \
    powerdevil || return 1
  dummies libplasma 6.8.4 plasma libplasma || return 1
  dummies libplasma-next 6.9.0 plasma libplasma || return 1
  dummies bluedevil 1:6.8.4 plasma bluedevil || return 1
  dummies nogroup 6.8.4 - plasma-workspace || return 1
  repo pf-ok qt plasma libplasma bluedevil
  repo pf-ahead qt plasma libplasma-next bluedevil
  repo pf-nogroup qt nogroup
}
pins_in() { PATH="$W/repo-$1/bin:$PATH" pins "$FIX/gate-6.8.4.sh"; } # REPO

check_pins_group_refusals() {
  fixture_repos || { fail "the fixture repositories could not be made"; return 1; }
  exits 2 "$W/out" pins_in pf-ahead &&
    { grep -qF "libplasma 6.9.0 is in the plasma group but not in the 6.8 series" "$W/out.err" ||
      fail "the 6.9.0 refusal does not say why"; }
  exits 2 "$W/out" pins_in pf-nogroup &&
    { grep -qF "no plasma group" "$W/out.err" || fail "the refusal does not name the group"; }
}

check_pins_epoch_is_not_outside_the_series() {
  fixture_repos || { fail "the fixture repositories could not be made"; return 1; }
  exits 0 "$W/pins-ok.json" pins_in pf-ok || return 1
  [ "$(jv "$W/pins-ok.json" pins epoch)" = "bluedevil 1" ] || fail "epoch is not {bluedevil: 1}"
  grep -qx 'bluedevil 1:6.8.4' < <(jv "$W/pins-ok.json" pins plasma_group) ||
    fail "plasma_group lacks bluedevil 1:6.8.4"
  grep -qx bluedevil < <(jv "$W/pins-ok.json" pins plasma_held_conflicts) ||
    fail "bluedevil is not held by a conflict"
}

for c in check_pkgver_of_tag check_bounds check_kwin_candidate check_kwin_tag_build \
  check_kwin_refuses check_kwin_depends_cover_arch check_makepkg_runs_as_builder_under_root \
  check_stamp_rewrites_multiline_blocks check_rules_library_is_pure \
  check_stamp_refuses_unknown_tokens check_pins_from_current_arch \
  check_columns_change_nothing_read check_pins_gate_refusals \
  check_pins_group_refusals check_pins_epoch_is_not_outside_the_series; do
  run "$c"
done
if [ "${#FAILED[@]}" != 0 ]; then
  echo "arch-full-stamp: ${#FAILED[@]} failed: ${FAILED[*]}" >&2
  exit 1
fi
echo "arch-full-stamp: ok"
