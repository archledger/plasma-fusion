#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The full repository's recipe helpers (packaging/arch/full-repo/: rules.sh, recipe-read.sh,
# pins.sh, stamp.sh, records.tsv) and the recipes they stamp (kwin-fusion, Plasma Fusion's own
# PKGBUILD and the plasma-fusion-full metapackage), in an archlinux container as root, the way
# the full repository's build calls them: pins.sh and stamp.sh run as root and must run makepkg as
# the unprivileged builder themselves (makepkg refuses root). The checks named "current Arch" read
# Arch's sync databases as they are today; every fixture other than fixtures/pins-6.8.4.json and
# fixtures/gate-6.8.4.sh (recipes, pacman repositories, parts' build files) is made here. Plasma
# Fusion's version is read from its PKGBUILD, never written here: it moves with every release. The
# last checks are those of arch-full-lib.sh, the helpers this test shares with arch-full-pins.sh.
# docs/parts/system.md.
#
#   podman run --rm -v "$PWD:/src:ro,z" docker.io/library/archlinux:base \
#     bash /src/tools/tests/packages/arch-full-stamp.sh
# shellcheck source-path=SCRIPTDIR
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
# shellcheck source=arch-full-lib.sh
. "$ROOT/tools/tests/packages/arch-full-lib.sh"
FR=$ROOT/packaging/arch/full-repo
STAMP=$FR/stamp.sh PINS=$FR/pins.sh RULES=$FR/rules.sh RECORDS=$FR/records.tsv
FIX=$ROOT/tools/tests/packages/fixtures
KWIN=$ROOT/packaging/arch/kwin-fusion.PKGBUILD
PF=$ROOT/packaging/arch/PKGBUILD
FULL=$ROOT/packaging/arch/plasma-fusion-full.PKGBUILD
GATE=$ROOT/tools/device/gate/plasma-fusion-gate.sh
KEY=F35053398E3C80FE20891B82C10B8492BD7F30C6
KWIN_GIT=kwin-fusion::git+https://github.com/archledger/kwin.git
PF_GIT=plasma-fusion::git+https://github.com/archledger/plasma-fusion.git
PFV=$(sed -n 's/^pkgver=//p' "$PF")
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

# xdata PKGBUILD OUT: its xdata entries in .SRCINFO's form. makepkg 7.1's .SRCINFO leaves xdata out
# (makepkg writes it into the built package's .PKGINFO only), so the file is sourced, as builder.
xdata() {
  # shellcheck disable=SC2016 # expanded by the inner shell
  in_copy "$1" bash -c '. ./PKGBUILD && printf "xdata = %s\n" "${xdata[@]}"' >"$2"
}
# stamp_kwin OUT FROM [PINS] [IN]: stamp kwin-fusion for v6.8.5-pf1, commit A, recipes B, set 157.
# Here and in the two below, a PKGREL that is set replaces 157.
stamp_kwin() {
  "$STAMP" kwin-fusion --pins "${3:-$FIX/pins-6.8.4.json}" --tag v6.8.5-pf1 --commit "$A" \
    --from "$2" --recipes "$B" --pkgrel "${PKGREL:-157}" "${4:-$KWIN}" "$1"
}
pins() { "$PINS" --kwin-pkgbuild "$KWIN" --pf-pkgbuild "$PF" --gate "${1:-$GATE}"; }
# stamp_pf OUT FROM [PINS] [IN]: stamp Plasma Fusion's PKGBUILD with commit A, recipes B, set 157.
stamp_pf() {
  "$STAMP" plasma-fusion --pins "${3:-$FIX/pins-6.8.4.json}" --commit "$A" --from "$2" \
    --recipes "$B" --pkgrel "${PKGREL:-157}" "${4:-$PF}" "$1"
}
# stamp_full OUT [PINS] [GATE]: the metapackage of set 157, with kwin-fusion 6.8.4.pf1-157 (the
# set's pkgrel, or KWIN_VERSION when that is set).
stamp_full() {
  "$STAMP" full --pins "${2:-$FIX/pins-6.8.4.json}" --pf-pkgbuild "$PF" \
    --gate "${3:-$FIX/gate-6.8.4.sh}" --kwin "${KWIN_VERSION:-6.8.4.pf1-${PKGREL:-157}}" \
    --kwin-tag v6.8.4-pf1 --recipes "$B" --pkgrel "${PKGREL:-157}" "$FULL" "$1"
}
# compiled SRCINFO: its packages whose arch is not any.
compiled() {
  local p
  for p in $(sed -n 's/^pkgname = //p' "$1"); do
    if [ "$(field "$1" "$p" arch)" != any ]; then echo "$p"; fi
  done
}
# pkg_xdata PKGBUILD OUT: "PACKAGE xdata = ENTRY" for each package's xdata, read as makepkg reads
# a split package's (its own, else the global one), as builder.
pkg_xdata() {
  # shellcheck disable=SC2016 # expanded by the inner shell
  in_copy "$1" bash -c '. ./PKGBUILD && . /usr/share/makepkg/util/pkgbuild.sh &&
    for p in "${pkgname[@]}"; do
      get_pkgbuild_attribute "$p" xdata 1 x
      for e in "${x[@]}"; do printf "%s xdata = %s\n" "$p" "$e"; done
    done' >"$2"
}
# epoch_of PINS NAME: "E:" for a name with an epoch in the pins, else nothing.
epoch_of() {
  local e
  e=$(jv "$1" pins epoch | awk -v n="$2" '$1 == n { print $2 }')
  if [ -n "$e" ] && [ "$e" != 0 ]; then echo "$e:"; fi
}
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
# block_ok IN OUT [N]: OUT has N depends blocks (1 by default), every word of its depends and
# conflicts holding an operator is single-quoted (or the "NAME=$pkgver" form), no line the stamp
# wrote is over 100 columns other than the one-line source= and xdata= (two full commit ids do not
# fit), and OUT parses.
block_ok() {
  local w
  [ "$(grep -cE '^[[:space:]]*depends=\(' "$2")" = "${3:-1}" ] ||
    fail "${2##*/}: not exactly ${3:-1} depends=("
  while read -r w; do
    case $w in
      *[\<\>=]*) [[ $w =~ ^\'[^\']*\'$ || $w =~ ^\"[^\"]*=\$\{?pkgver\}?\"$ ]] ||
        fail "${2##*/}: an unquoted bound: $w" ;;
    esac
  done < <(awk '/^[[:space:]]*(depends|conflicts)=\(/ { on = 1 }
    on { print }
    on && /\)[[:space:]]*$/ { on = 0 }' "$2" |
    sed -E 's/^[[:space:]]*(depends|conflicts)=\(//; s/\)[[:space:]]*$//' | tr -s ' \t' '\n\n' |
    grep .)
  if grep -vxF -f "$1" "$2" | grep -vE '^(source|xdata)=' | awk 'length > 100' | grep .; then
    fail "${2##*/}: the stamp wrote a line over 100 columns"
  fi
  bash -n "$2" || fail "${2##*/} does not parse"
}
# The first Depends On of pacman -Si NAME, one name per line, without version constraints.
arch_depends() {
  si_field 'Depends On' "$1" | sed 's/[<>=].*//' | grep -vx None | LC_ALL=C sort -u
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

# Every stamp takes a pkgrel of the full repository's range alone, 101 and above, so a set's
# packages never share a version with a stock or AUR build (99 and below).
check_stamps_refuse_a_pkgrel_below_101() {
  local r c why
  local -a from
  local -A cmd=([stamp_kwin]=kwin-fusion [stamp_pf]=plasma-fusion [stamp_full]=full)
  why="is not a whole number of 101 or more, the full repository's range (the AUR's stays at or"
  for c in stamp_kwin stamp_pf stamp_full; do
    from=(commit)
    if [ "$c" = stamp_full ]; then from=(); fi
    for r in 1 100; do
      PKGREL=$r exits 2 "$W/out" "$c" "$W/low.PKGBUILD" "${from[@]}" || continue
      has "$W/out.err" "stamp.sh: ${cmd[$c]}: --pkgrel '$r' $why below 99)"
    done
    PKGREL=101 exits 0 "$W/out" "$c" "$W/r101-$c.PKGBUILD" "${from[@]}" &&
      has "$W/r101-$c.PKGBUILD" pkgrel=101
  done
  [ ! -e "$W/low.PKGBUILD" ] || fail "a refused stamp wrote its output"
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
  [ "$(wc -l <"$log")" -gt "$n" ] || fail "stamp.sh kwin-fusion never ran makepkg"
  n=$(wc -l <"$log")
  PATH="$W/wrap:$PATH" exits 0 "$W/out" stamp_pf "$W/wrapped-pf.PKGBUILD" commit
  [ "$(wc -l <"$log")" -gt "$n" ] || fail "stamp.sh plasma-fusion never ran makepkg"
  n=$(wc -l <"$log")
  PATH="$W/wrap:$PATH" exits 0 "$W/out" stamp_full "$W/wrapped-full.PKGBUILD"
  [ "$(wc -l <"$log")" -gt "$n" ] || fail "stamp.sh full never ran makepkg"
  if grep -vqx builder "$log"; then
    fail "makepkg ran as $(grep -vx builder "$log" | sort -u | tr '\n' ' ')"
  fi
  PF_MAKEPKG_USER=nosuchuser exits 2 "$W/nouser" pins &&
    has "$W/nouser.err" "pins.sh: no user nosuchuser to run makepkg"
  PF_MAKEPKG_USER=nosuchuser exits 2 "$W/nouser" stamp_kwin "$W/nouser.PKGBUILD" commit &&
    has "$W/nouser.err" "stamp.sh: no user nosuchuser to run makepkg"
  PF_MAKEPKG_USER=nosuchuser exits 2 "$W/nouser" stamp_pf "$W/nouser.PKGBUILD" commit &&
    has "$W/nouser.err" "stamp.sh: no user nosuchuser to run makepkg"
  PF_MAKEPKG_USER=nosuchuser exits 2 "$W/nouser" stamp_full "$W/nouser.PKGBUILD" &&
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
  grep -qx libtesseract.so < <(jv "$p" pins so | awk '$1 == "plasma-fusion-copytext"' |
    tr ' ' '\n') || fail "so[plasma-fusion-copytext] lacks libtesseract.so"
  # These pins, not only the fixture, stamp Plasma Fusion's recipe as the build does.
  if exits 0 "$W/out" stamp_pf "$W/now-pf.PKGBUILD" commit "$p"; then
    srcinfo "$W/now-pf.PKGBUILD" "$W/now-pf.SRCINFO"
    field "$W/now-pf.SRCINFO" plasma-fusion-copytext depends >"$W/now-pf.copytext"
    has "$W/now-pf.copytext" libtesseract.so "qt6-base=$(jv "$p" pins qt)"
  fi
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
  # The same Qt but qt6-declarative a release ahead of qt6-base, as no Qt release in Arch is.
  grep -qx qt6-declarative <<<"$qt" ||
    { echo "fixture_repos: the recipes do not depend on qt6-declarative" >&2; return 1; }
  # shellcheck disable=SC2046 # one word per module
  dummies qt-mixed 6.12.1 - $(grep -vx qt6-declarative <<<"$qt") || return 1
  dummies qt-declarative-ahead 6.12.2 - qt6-declarative || return 1
  repo pf-ok qt plasma libplasma bluedevil
  repo pf-ahead qt plasma libplasma-next bluedevil
  repo pf-nogroup qt nogroup
  repo pf-qt-mixed qt-mixed qt-declarative-ahead plasma libplasma bluedevil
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

# The pins hold every Qt module at exactly qt6-base's version, so the databases must offer them so.
check_pins_refuse_mixed_qt_versions() {
  fixture_repos || { fail "the fixture repositories could not be made"; return 1; }
  exits 2 "$W/out" pins_in pf-qt-mixed &&
    has "$W/out.err" \
      "pins.sh: qt6-declarative 6.12.2 is not qt6-base's 6.12.1: the sync databases disagree"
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

# record_keys ROOT PKGBUILD: "PART<tab>KEY" for each key that each part the PKGBUILD installs
# (cmake --install "$srcdir/build-X", built from ROOT/packages/X-cpp) writes into its record: the
# file(WRITE … built-against "K=…\n…") of its CMakeLists.txt, installed with RENAME PART.
record_keys() {
  local x c
  for x in $(sed -n 's/.*cmake --install "\$srcdir\/build-\([A-Za-z0-9_-]*\)".*/\1/p' "$2"); do
    c=$1/packages/$x-cpp/CMakeLists.txt
    [ -r "$c" ] || { echo "record_keys: no $c" >&2; return 1; }
    awk '/file\(WRITE .*built-against "/ {
        s = $0; sub(/^[^"]*"/, "", s); sub(/".*$/, "", s)
        n = split(s, kv, /\\n/)
        for (i = 1; i <= n; i++) if (kv[i] != "") { k = kv[i]; sub(/=.*/, "", k); keys[++nk] = k }
      }
      /plasma-fusion\/built-against RENAME [A-Za-z0-9_-]+\)/ {
        part = $0; sub(/.* RENAME /, "", part); sub(/\).*/, "", part)
      }
      END {
        if (!nk || part == "") {
          print "record_keys: no record in " FILENAME > "/dev/stderr"
          exit 1
        }
        for (i = 1; i <= nk; i++) print part "\t" keys[i]
      }' "$c" || return 1
  done
}
# record_gaps TABLE KEYS: what keeps TABLE (records.tsv) from covering KEYS (record_keys), one
# problem per line: a row that is not four tab-separated fields with a known mode, a written key
# with no row or two (part * covers its key in every part), or a row for a key no part writes.
record_gaps() {
  awk -F '\t' '
    FNR == NR { written[$1 SUBSEP $2] = 1; wkey[$2] = 1; next }
    /^#/ || /^$/ { next }
    NF != 4 || $4 !~ /^(exact|pinned|set|ignore)$/ { print "bad row: " $0; next }
    { rp[++n] = $1; rk[n] = $2 }
    END {
      for (w in written) {
        split(w, a, SUBSEP)
        c = 0
        for (i = 1; i <= n; i++) if (rk[i] == a[2] && (rp[i] == a[1] || rp[i] == "*")) c++
        if (c != 1) print "part " a[1] " key " a[2] ": " c " rows"
      }
      for (i = 1; i <= n; i++)
        if (rp[i] == "*" ? !(rk[i] in wkey) : !((rp[i] SUBSEP rk[i]) in written))
          print "row " rp[i] " " rk[i] ": no part writes it"
    }' "$2" "$1"
}

check_records_table_covers_every_record() {
  local d=$W/records x part key pkg mode
  mkdir -p "$d"
  record_keys "$ROOT" "$PF" >"$d/keys" || { fail "the parts' records cannot be read"; return 1; }
  grep -qxF "$(printf 'decoration\tkdecoration')" "$d/keys" ||
    fail "the decoration's record has no kdecoration key: $(xargs <"$d/keys")"
  record_gaps "$RECORDS" "$d/keys" >"$d/gaps" || { fail "records.tsv cannot be read"; return 1; }
  [ ! -s "$d/gaps" ] || fail "records.tsv: $(paste -sd ';' "$d/gaps")"
  # Both ways: a part writing foo= with no row, and a row for a key no part writes.
  for x in $(sed -n 's/.*cmake --install "\$srcdir\/build-\([A-Za-z0-9_-]*\)".*/\1/p' "$PF"); do
    install -D -m 0644 "$ROOT/packages/$x-cpp/CMakeLists.txt" \
      "$d/tree/packages/$x-cpp/CMakeLists.txt"
  done
  # shellcheck disable=SC2016 # CMake's own variable
  sed -i 's/built-against "/&foo=${Foo_VERSION}\\n/' \
    "$d/tree/packages/decoration-cpp/CMakeLists.txt"
  record_keys "$d/tree" "$PF" >"$d/foo.keys" || fail "the fixture's records cannot be read"
  grep -qxF "$(printf 'decoration\tfoo')" "$d/foo.keys" || fail "the fixture part writes no foo="
  grep -qx 'part decoration key foo: 0 rows' < <(record_gaps "$RECORDS" "$d/foo.keys") ||
    fail "a part writing foo= with no row passes"
  { cat "$RECORDS"; printf 'style\tbar\tkconfig\tignore\n'; } >"$d/extra.tsv"
  grep -qx 'row style bar: no part writes it' < <(record_gaps "$d/extra.tsv" "$d/keys") ||
    fail "a row for a key no part writes passes"
  # Each row's package is Arch's, except a set row's: kwin-fusion is the set's own package.
  srcinfo "$KWIN" "$d/k.SRCINFO" && srcinfo "$PF" "$d/p.SRCINFO"
  sed -n 's/^pkgname = //p' "$d/k.SRCINFO" "$d/p.SRCINFO" >"$d/set"
  while IFS=$'\t' read -r part key pkg mode; do
    case $part in '#'* | '') continue ;; esac
    if [ "$mode" = set ]; then
      grep -qx -- "$pkg" "$d/set" ||
        fail "records.tsv: $part $key: $pkg is not a package of the set"
    elif ! LC_ALL=C pacman -Si -- "$pkg" >/dev/null 2>&1; then
      fail "records.tsv: $part $key: $pkg is not in the sync databases"
    fi
  done <"$RECORDS"
}

check_pf_qt_pins() {
  local s=$W/pf.SRCINFO p
  exits 0 "$W/out" stamp_pf "$W/pf.PKGBUILD" commit || return 1
  srcinfo "$W/pf.PKGBUILD" "$s"
  for p in $(sed -n 's/^pkgname = //p' "$s"); do field "$s" "$p" depends >"$W/$p.depends"; done
  for p in decoration style; do has "$W/plasma-fusion-$p.depends" qt6-base=6.12.1; done
  for p in settings navigation; do
    has "$W/plasma-fusion-$p.depends" qt6-base=6.12.1 qt6-declarative=6.12.1
  done
  has "$W/plasma-fusion-quicklook.depends" qt6-multimedia=6.12.1
  has "$W/plasma-fusion.depends" qt6-declarative
  lacks "$W/plasma-fusion.depends" '^qt6-.*[<>=]'
  [ -n "$(compiled "$s")" ] || fail "pf.SRCINFO has no compiled package"
  for p in $(compiled "$s"); do
    if grep -vqx 'qt6-[a-z0-9-]*=6\.12\.1' < <(grep '^qt6-' "$W/$p.depends"); then
      fail "$p: an unpinned Qt module: $(grep '^qt6-' "$W/$p.depends" | grep -vx '.*=6\.12\.1' |
        xargs)"
    fi
  done
}

check_pf_so_deps() {
  local s=$W/so.SRCINFO p
  exits 0 "$W/out" stamp_pf "$W/so.PKGBUILD" commit || return 1
  srcinfo "$W/so.PKGBUILD" "$s"
  field "$s" plasma-fusion-copytext depends >"$W/so.copytext"
  has "$W/so.copytext" libtesseract.so
  for p in $(sed -n 's/^pkgname = //p' "$s" | grep -vx plasma-fusion-copytext); do
    if grep -qx libtesseract.so < <(field "$s" "$p" depends); then
      fail "$p depends on libtesseract.so"
    fi
  done
  # pins.sh writes so[] for every compiled package: one missing would lose its soname depends.
  pins_edit "$FIX/pins-6.8.4.json" "$W/no-so-deco.json" 'del p["so"]["plasma-fusion-decoration"]'
  exits 2 "$W/out" stamp_pf "$W/refused-so.PKGBUILD" commit "$W/no-so-deco.json" &&
    has "$W/out.err" \
      "stamp.sh: $W/no-so-deco.json: the pins have no pins.so.plasma-fusion-decoration"
  [ ! -e "$W/refused-so.PKGBUILD" ] || fail "a refused stamp wrote its output"
}

check_pf_xdata_and_pkgrel() {
  local s=$W/rel.SRCINFO p
  exits 0 "$W/out" stamp_pf "$W/rel.PKGBUILD" commit || return 1
  srcinfo "$W/rel.PKGBUILD" "$s"
  # A split package cannot set its own pkgrel: pkgbase's one is every package's.
  [ "$(grep -c '^pkgrel = ' "$s")" = 1 ] || fail "rel.SRCINFO: not exactly one pkgrel"
  has "$s" "pkgrel = 157"
  # makepkg 7.1's .SRCINFO leaves xdata out: read each package's as makepkg does when it builds.
  pkg_xdata "$W/rel.PKGBUILD" "$W/rel.xdata"
  for p in $(sed -n 's/^pkgname = //p' "$s"); do
    has "$W/rel.xdata" "$p xdata = source=archledger/plasma-fusion@$A" "$p xdata = recipes=$B" \
      "$p xdata = set=157"
  done
}

check_pf_source_forms() {
  exits 0 "$W/out" stamp_pf "$W/pf-commit.PKGBUILD" commit || return 1
  srcinfo "$W/pf-commit.PKGBUILD" "$W/pf-commit.SRCINFO"
  has "$W/pf-commit.SRCINFO" "source = $PF_GIT#commit=$A"
  lacks "$W/pf-commit.SRCINFO" '^validpgpkeys'
  exits 0 "$W/out" stamp_pf "$W/pf-tag.PKGBUILD" tag || return 1
  srcinfo "$W/pf-tag.PKGBUILD" "$W/pf-tag.SRCINFO"
  has "$W/pf-tag.SRCINFO" "source = $PF_GIT#tag=v$PFV?signed" "validpgpkeys = $KEY"
}

check_pf_rewrites_the_real_depends_blocks() {
  local s=$W/stock.SRCINFO t=$W/real.SRCINFO p
  exits 0 "$W/out" stamp_pf "$W/real.PKGBUILD" commit || return 1
  block_ok "$PF" "$W/real.PKGBUILD" "$(grep -cE '^[[:space:]]*depends=\(' "$PF")"
  srcinfo "$PF" "$s" && srcinfo "$W/real.PKGBUILD" "$t"
  [ -n "$(compiled "$s")" ] || fail "the stock PKGBUILD has no compiled package"
  for p in $(sed -n 's/^pkgname = //p' "$s"); do
    field "$t" "$p" depends >"$W/$p.got"
    if [ "$(field "$s" "$p" arch)" = any ]; then
      field "$s" "$p" depends | diff -u - "$W/$p.got" >&2 || fail "$p's depends changed"
      continue
    fi
    [ "$(head -n 1 "$W/$p.got")" = "plasma-fusion=$PFV" ] ||
      fail "$p's first depends is not plasma-fusion=$PFV"
    field "$s" "$p" depends >"$W/$p.stock"
    {
      sed 's/^qt6-[^<>=]*$/&=6.12.1/' "$W/$p.stock"
      {
        grep -qx qt6-base "$W/$p.stock" || echo qt6-base
        jv "$FIX/pins-6.8.4.json" pins so "$p"
      } | LC_ALL=C sort -u | sed 's/^qt6-base$/&=6.12.1/'
    } >"$W/$p.want"
    diff -u "$W/$p.want" "$W/$p.got" >&2 || fail "$p's depends are not its stock ones, pinned"
  done
  field "$t" plasma-fusion depends >"$W/pf-main.depends"
  has "$W/pf-main.depends" 'breeze-icons>=6.30'
}

# pf_package_fn FILE: the text of package_plasma-fusion().
pf_package_fn() {
  awk '/^package_plasma-fusion\(\)/ { on = 1 } on { print } on && /^}/ { exit }' "$1"
}

check_pf_full_build_drops_the_hook() {
  local n
  exits 0 "$W/out" stamp_pf "$W/hook.PKGBUILD" commit || return 1
  lacks "$W/hook.PKGBUILD" 'plasma-fusion-rebuild'
  bash -n "$W/hook.PKGBUILD" || fail "hook.PKGBUILD does not parse"
  # Only the two install lines and the comment above them go.
  pf_package_fn "$PF" >"$W/hook.stock-fn"
  n=$(grep -n 'plasma-fusion-rebuild' "$W/hook.stock-fn" | head -n 1 | cut -d: -f1)
  [ -n "$n" ] || { fail "the stock package_plasma-fusion() names no hook"; return 1; }
  sed "$((n - 1)),$((n + 1))d" "$W/hook.stock-fn" >"$W/hook.want-fn"
  pf_package_fn "$W/hook.PKGBUILD" | diff -u "$W/hook.want-fn" - >&2 ||
    fail "package_plasma-fusion() lost more or less than the hook"
  # Without the two lines, without one of them, or with them twice: the layout is not the stock one.
  grep -v 'packaging/arch/plasma-fusion-rebuild' "$PF" >"$W/no-hook.PKGBUILD"
  exits 2 "$W/out" stamp_pf "$W/refused-hook.PKGBUILD" commit "" "$W/no-hook.PKGBUILD"
  grep -vE 'packaging/arch/plasma-fusion-rebuild( |$)' "$PF" >"$W/no-script.PKGBUILD"
  exits 2 "$W/out" stamp_pf "$W/refused-hook.PKGBUILD" commit "" "$W/no-script.PKGBUILD"
  sed '/packaging\/arch\/plasma-fusion-rebuild/p' "$PF" >"$W/hook-twice.PKGBUILD"
  exits 2 "$W/out" stamp_pf "$W/refused-hook.PKGBUILD" commit "" "$W/hook-twice.PKGBUILD"
  [ ! -e "$W/refused-hook.PKGBUILD" ] || fail "a refused stamp wrote its output"
}

check_stock_pkgbuild_keeps_the_hook() {
  pf_package_fn "$PF" >"$W/stock-fn"
  grep -qE '^[[:space:]]*install .*packaging/arch/plasma-fusion-rebuild\.hook ' "$W/stock-fn" ||
    fail "the stock package_plasma-fusion() does not install the hook"
  grep -qE '^[[:space:]]*install .*packaging/arch/plasma-fusion-rebuild ' "$W/stock-fn" ||
    fail "the stock package_plasma-fusion() does not install the hook's script"
  [ -f "$ROOT/packaging/arch/plasma-fusion-rebuild.hook" ] &&
    [ -x "$ROOT/packaging/arch/plasma-fusion-rebuild" ] || fail "the hook's files are gone"
  exits 0 "$W/hook-unit.out" bash "$ROOT/tools/tests/packages/arch-hook-unit.sh" "$W/hook-unit"
}

check_pf_stamp_refuses_unknown_layout() {
  local n
  # shellcheck disable=SC2016 # the recipe's own text
  sed '/^package_plasma-fusion-decoration()/,/^}/ s/^  depends=(.*/  depends=("${_deps[@]}")/' \
    "$PF" >"$W/var-deps.PKGBUILD"
  n=$(grep -nF 'depends=("${_deps[@]}")' "$W/var-deps.PKGBUILD" | cut -d: -f1)
  [ -n "$n" ] || { fail "the variable-depends fixture was not made"; return 1; }
  exits 2 "$W/out" stamp_pf "$W/var-deps.out" commit "" "$W/var-deps.PKGBUILD" &&
    { grep -qF "var-deps.PKGBUILD:$n:" "$W/out.err" ||
      fail "the refusal does not name line $n: $(cat "$W/out.err")"; }
  [ ! -e "$W/var-deps.out" ] || fail "a refused stamp wrote its output"
}

check_full_depends() {
  local s=$W/full.SRCINFO p=$FIX/pins-6.8.4.json n min max
  exits 0 "$W/out" stamp_full "$W/full.PKGBUILD" || return 1
  block_ok "$FULL" "$W/full.PKGBUILD"
  srcinfo "$W/full.PKGBUILD" "$s"
  srcinfo "$PF" "$W/full-pf.SRCINFO"
  read -r min max < <(jv "$p" pins bounds | paste -sd ' ')
  {
    sed -n "s/^pkgname = \\(.*\\)/\\1=$PFV-157/p" "$W/full-pf.SRCINFO"
    echo kwin-fusion=6.8.4.pf1-157
    for n in $(jv "$p" pins plasma_held_depends); do
      printf '%s\n' "$n>=$(epoch_of "$p" "$n")$min" "$n<$(epoch_of "$p" "$n")$max"
    done
  } | LC_ALL=C sort >"$W/full.want-depends"
  sed -n 's/^depends = //p' "$s" | LC_ALL=C sort | diff -u "$W/full.want-depends" - >&2 ||
    fail "the metapackage's depends are not the set and the held members' bounds"
  jv "$p" pins plasma_held_depends >"$W/full.held"
  for n in $(jv "$p" pins plasma_group | cut -d' ' -f1); do
    if [ "$n" != kwin ] && ! grep -qx "$n" "$W/full.held"; then
      echo "$n>=$(epoch_of "$p" "$n")$max"
    fi
  done | LC_ALL=C sort >"$W/full.want-conflicts"
  grep -q . "$W/full.want-conflicts" || fail "the fixture holds no member by a conflict"
  sed -n 's/^conflicts = //p' "$s" | LC_ALL=C sort | diff -u "$W/full.want-conflicts" - >&2 ||
    fail "the metapackage's conflicts are not the other members at the series' end"
  has "$s" "arch = any" "pkgver = $PFV" "pkgrel = 157"
  lacks "$s" '^install = '
  lacks "$W/full.PKGBUILD" 'IgnorePkg'
}

check_full_holds_the_whole_group() {
  local s=$W/now.SRCINFO p=$W/pins-now.json m e d c min max
  exits 0 "$p" pins || return 1
  exits 0 "$W/out" stamp_full "$W/now.PKGBUILD" "$p" "$GATE" || return 1
  srcinfo "$W/now.PKGBUILD" "$s"
  read -r min max < <(jv "$p" pins bounds | paste -sd ' ')
  for m in $(pacman -Sgq plasma | LC_ALL=C sort -u | grep -vx kwin); do
    e=$(epoch_of "$p" "$m")
    d=$(awk -v m="$m" '/^depends = / { n = $3; sub(/[<>=].*/, "", n); if (n == m) c++ }
      END { print c + 0 }' "$s")
    c=$(awk -v m="$m" '/^conflicts = / { n = $3; sub(/[<>=].*/, "", n); if (n == m) c++ }
      END { print c + 0 }' "$s")
    if [ "$d$c" = 20 ] && grep -qxF "depends = $m>=$e$min" "$s" &&
      grep -qxF "depends = $m<$e$max" "$s"; then
      continue
    fi
    if [ "$d$c" = 01 ] && grep -qxF "conflicts = $m>=$e$max" "$s"; then continue; fi
    fail "$m is not held exactly once: $d depends, $c conflicts"
  done
}

# gate_uncovered SRCINFO PINS NAME...: each NAME the stamped metapackage does not hold for the
# login check: kwin by kwin-fusion's exact version, a Qt module by the pins, any other name by
# both bounds among the depends.
gate_uncovered() {
  local s=$1 p=$2 n e min max
  shift 2
  read -r min max < <(jv "$p" pins bounds | paste -sd ' ')
  for n in "$@"; do
    if [ "$n" = kwin ]; then
      grep -q '^depends = kwin-fusion=' "$s" || echo "$n"
    elif ! grep -qx -- "$n" < <(jv "$p" pins qt_modules); then
      e=$(epoch_of "$p" "$n")
      grep -qxF "depends = $n>=$e$min" "$s" && grep -qxF "depends = $n<$e$max" "$s" || echo "$n"
    fi
  done
}

check_full_covers_the_login_checks_packages() {
  local s=$W/gate.SRCINFO p=$FIX/pins-6.8.4.json
  local -a names
  mapfile -t names < <(sed -n 's/^[[:space:]]*\[pacman\]="\(.*\)"[[:space:]]*$/\1/p' "$GATE" |
    tr ' ' '\n' | grep .)
  [ "${#names[@]}" -gt 0 ] || { fail "the login check names no package"; return 1; }
  grep -qx plasma-desktop < <(printf '%s\n' "${names[@]}") ||
    fail "the login check does not watch plasma-desktop"
  exits 0 "$W/out" stamp_full "$W/gate.PKGBUILD" "$p" "$GATE" || return 1
  srcinfo "$W/gate.PKGBUILD" "$s"
  gate_uncovered "$s" "$p" "${names[@]}" >"$W/gate.uncovered"
  [ ! -s "$W/gate.uncovered" ] || fail "the metapackage does not hold $(xargs <"$W/gate.uncovered")"
  # The check fails without plasma-desktop's bounds ...
  grep -vE '^depends = plasma-desktop(>=|<)' "$s" >"$W/gate-cut.SRCINFO"
  [ "$(($(wc -l <"$s") - $(wc -l <"$W/gate-cut.SRCINFO")))" = 2 ] ||
    fail "the stamped metapackage does not bound plasma-desktop twice"
  grep -qx plasma-desktop < <(gate_uncovered "$W/gate-cut.SRCINFO" "$p" "${names[@]}") ||
    fail "the coverage check passes without plasma-desktop's bounds"
  # ... and pins without plasma-desktop never get that far: the stamp's own check refuses them.
  pins_edit "$p" "$W/no-desktop.json" 'm = "plasma-desktop"
del p["plasma_group"][m]
for k in ("plasma_watched", "plasma_held_depends"):
    p[k].remove(m)
del d["built_against"][m]'
  exits 2 "$W/out" stamp_full "$W/no-desktop.PKGBUILD" "$W/no-desktop.json" "$GATE" &&
    { grep -qF plasma-desktop "$W/out.err" || fail "the refusal does not name plasma-desktop"; }
  [ ! -e "$W/no-desktop.PKGBUILD" ] || fail "a refused stamp wrote its output"
}

check_full_refuses_an_uncovered_member() {
  local p=$FIX/pins-6.8.4.json
  # Pins made with a login check that does not watch powerdevil, as pins.sh would make them.
  pins_edit "$p" "$W/unwatched.json" 'p["plasma_watched"].remove("powerdevil")
p["plasma_held_depends"].remove("powerdevil")
p["plasma_held_conflicts"] = sorted(p["plasma_held_conflicts"] + ["powerdevil"])'
  exits 2 "$W/out" stamp_full "$W/refused-full.PKGBUILD" "$W/unwatched.json" &&
    { grep -qF 'watches powerdevil' "$W/out.err" || fail "the refusal does not name powerdevil"; }
  pins_edit "$p" "$W/neither.json" 'p["plasma_held_conflicts"].remove("plasma-nm")'
  exits 2 "$W/out" stamp_full "$W/refused-full.PKGBUILD" "$W/neither.json" &&
    { grep -qF 'plasma-nm' "$W/out.err" || fail "the refusal does not name plasma-nm"; }
  pins_edit "$p" "$W/both.json" 'p["plasma_held_depends"].append("plasma-nm")'
  exits 2 "$W/out" stamp_full "$W/refused-full.PKGBUILD" "$W/both.json" &&
    { grep -qF 'plasma-nm' "$W/out.err" || fail "the refusal does not name plasma-nm"; }
  [ ! -e "$W/refused-full.PKGBUILD" ] || fail "a refused stamp wrote its output"
}

# inside_series SRCINFO PINS: each group member's bound in SRCINFO admits its version in the pins'
# plasma_group, and each conflict does not fire on it (vercmp, epochs included).
inside_series() {
  local s=$1 kind n op v have r
  jv "$2" pins plasma_group >"$s.group"
  while read -r kind _ n op v; do
    have=$(awk -v n="$n" '$1 == n { print $2 }' "$s.group")
    [ -n "$have" ] || continue
    r=$(vercmp "$have" "$v")
    case $kind$op in
      depends\>=) [ "$r" -ge 0 ] || fail "$n $have is below its bound $n>=$v" ;;
      depends\<) [ "$r" -lt 0 ] || fail "$n $have is not below its bound $n<$v" ;;
      conflicts\>=) [ "$r" -lt 0 ] || fail "the conflict $n>=$v fires on $n $have" ;;
    esac
  done < <(sed -nE 's/^(depends|conflicts) = ([^<>=]+)(>=|<)(.+)$/\1 = \2 \3 \4/p' "$s")
}

# The metapackage depends on its own set's kwin-fusion alone: --kwin's pkgrel is --pkgrel exactly,
# never another set's, a pkgrel below the full range or one stamp.sh kwin-fusion cannot write.
check_full_takes_only_its_own_sets_kwin() {
  local k
  for k in 6.8.4.pf1-158 6.8.4.pf1-157.1 6.8.4.pf1-100; do
    KWIN_VERSION=$k exits 2 "$W/out" stamp_full "$W/other-kwin.PKGBUILD" || continue
    has "$W/out.err" \
      "stamp.sh: full: --kwin $k is not this set's kwin-fusion: its pkgrel must be --pkgrel 157"
  done
  [ ! -e "$W/other-kwin.PKGBUILD" ] || fail "a refused stamp wrote its output"
  KWIN_VERSION=6.8.4.pf1-157 exits 0 "$W/out" stamp_full "$W/own-kwin.PKGBUILD" || return 1
  srcinfo "$W/own-kwin.PKGBUILD" "$W/own-kwin.SRCINFO"
  has "$W/own-kwin.SRCINFO" "depends = kwin-fusion=6.8.4.pf1-157" "pkgrel = 157"
}

check_full_carries_epochs() {
  local p=$FIX/pins-6.8.4.json
  [ "$(vercmp 1:6.8.4 6.8.80)" = 1 ] || fail "vercmp 1:6.8.4 6.8.80 is not 1"
  [ "$(epoch_of "$p" bluedevil)" = 1: ] || fail "the fixture's bluedevil has no epoch 1"
  exits 0 "$W/out" stamp_full "$W/ep-conflict.PKGBUILD" || return 1
  srcinfo "$W/ep-conflict.PKGBUILD" "$W/ep-conflict.SRCINFO"
  has "$W/ep-conflict.SRCINFO" 'conflicts = bluedevil>=1:6.8.80'
  inside_series "$W/ep-conflict.SRCINFO" "$p"
  pins_edit "$p" "$W/ep-depends.json" 'p["plasma_held_conflicts"].remove("bluedevil")
p["plasma_held_depends"] = sorted(p["plasma_held_depends"] + ["bluedevil"])'
  exits 0 "$W/out" stamp_full "$W/ep-depends.PKGBUILD" "$W/ep-depends.json" || return 1
  srcinfo "$W/ep-depends.PKGBUILD" "$W/ep-depends.SRCINFO"
  has "$W/ep-depends.SRCINFO" 'depends = bluedevil>=1:6.8.0' 'depends = bluedevil<1:6.8.80'
  lacks "$W/ep-depends.SRCINFO" '^conflicts = bluedevil'
  inside_series "$W/ep-depends.SRCINFO" "$W/ep-depends.json"
}

check_full_record() {
  local d pkg
  exits 0 "$W/out" stamp_full "$W/record.PKGBUILD" || return 1
  d=$(mktemp -d -p "$W")
  cp "$W/record.PKGBUILD" "$d/PKGBUILD"
  chown -R builder "$d"
  (cd "$d" && runuser -u builder -- makepkg --nodeps --noconfirm) >"$W/record.log" 2>&1 ||
    { fail "makepkg: $(tail -n 5 "$W/record.log")"; return 1; }
  pkg=$(echo "$d"/plasma-fusion-full-"$PFV"-157-any.pkg.tar.*)
  [ -f "$pkg" ] || { fail "no plasma-fusion-full-$PFV-157-any package"; return 1; }
  printf '%s\n' kwin=6.8.4.pf1-157 tag=v6.8.4-pf1 |
    diff -u - <(bsdtar -xOf "$pkg" usr/share/plasma-fusion/full-profile) >&2 ||
    fail "the record is not kwin= and tag="
  [ "$(bsdtar -tvf "$pkg" usr/share/plasma-fusion/full-profile | awk '{ print $1 }')" = \
    -rw-r--r-- ] || fail "the record is not 0644"
  bsdtar -xOf "$pkg" .PKGINFO >"$W/record.PKGINFO"
  has "$W/record.PKGINFO" "xdata = source=archledger/plasma-fusion@$B" "xdata = recipes=$B" \
    "xdata = set=157"
  if grep -qx .INSTALL < <(bsdtar -tf "$pkg"); then
    fail "the metapackage has an install scriptlet"
  fi
}

check_stock_pkgbuild_never_names_the_fork() {
  srcinfo "$PF" "$W/aur.SRCINFO"
  lacks "$W/aur.SRCINFO" 'kwin-fusion'
  lacks "$W/aur.SRCINFO" '^replaces'
}

# pins.sh and stamp.sh read the login check and the recipes through recipe-read.sh alone, so the
# pins and the stamped metapackage cannot read them differently.
check_recipe_reader_is_shared() {
  local s f
  local -a fns=(gate_names read_packages srcinfo_packages)
  # Sourcing it only defines its functions.
  # shellcheck disable=SC2016 # expanded by the inner shell
  env -i bash --norc --noprofile -c '
    : # bash sets PIPESTATUS after its first command
    { compgen -v; set -o; shopt -p; } >"$2/reader.before"
    . "$1" >"$2/reader.printed" 2>&1
    { compgen -v; set -o; shopt -p; } >"$2/reader.after"
    compgen -A function >"$2/reader.functions"' _ "$FR/recipe-read.sh" "$W"
  [ ! -s "$W/reader.printed" ] ||
    fail "sourcing recipe-read.sh printed: $(head -n 3 "$W/reader.printed")"
  diff "$W/reader.before" "$W/reader.after" >&2 ||
    fail "sourcing recipe-read.sh set variables or options"
  printf '%s\n' "${fns[@]}" | diff -u - <(LC_ALL=C sort "$W/reader.functions") >&2 ||
    fail "recipe-read.sh does not define exactly ${fns[*]}"
  # Both scripts source it, and neither keeps a copy of its functions.
  for s in "$PINS" "$STAMP"; do
    # shellcheck disable=SC2016 # the scripts' own text
    grep -qxF '. "$HERE/recipe-read.sh"' "$s" || fail "${s##*/} does not source recipe-read.sh"
    for f in "${fns[@]}"; do
      if grep -qE "^[[:space:]]*(function[[:space:]]+)?${f}[[:space:]]*\(\)" "$s"; then
        fail "${s##*/} defines its own $f"
      fi
    done
  done
  # The same unreadable login check is refused alike, but for the script's name.
  # shellcheck disable=SC2016 # literal
  sed 's/\[pacman\]="/&$(echo kwin) /' "$FIX/gate-6.8.4.sh" >"$W/shared-gate.sh"
  exits 2 "$W/shared-pins" pins "$W/shared-gate.sh" &&
    exits 2 "$W/shared-stamp" stamp_full "$W/shared.PKGBUILD" "" "$W/shared-gate.sh" &&
    { diff -u <(sed 's/^pins\.sh: //' "$W/shared-pins.err") \
      <(sed 's/^stamp\.sh: //' "$W/shared-stamp.err") >&2 ||
      fail "pins.sh and stamp.sh refuse the same login check differently"; }
  grep -qF "'\$(echo' in DB_PACKAGES[pacman] is not a package name" "$W/shared-pins.err" ||
    fail "the refusal does not say why: $(cat "$W/shared-pins.err")"
}

# The shared helpers (arch-full-lib.sh). lacks fails on a file it cannot read, as on a line that
# matches: a missing file is not a file without the line.
check_lacks_fails_on_an_unreadable_file() {
  local r
  printf '%s\n' a b >"$W/lacks.txt"
  r=$( (BAD=0; lacks "$W/lacks.txt" '^c$'; echo "$BAD") 2>/dev/null)
  [ "$r" = 0 ] || fail "lacks fails on a file without the line"
  r=$( (BAD=0; lacks "$W/lacks.txt" '^b$'; echo "$BAD") 2>/dev/null)
  [ "$r" = 1 ] || fail "lacks passes a file with the line"
  r=$( (BAD=0; lacks "$W/no-such.txt" '^c$'; echo "$BAD") 2>"$W/lacks.err")
  [ "$r" = 1 ] || fail "lacks passes a file that does not exist"
  grep -qF "no-such.txt could not be read for '^c\$' (grep exited 2)" "$W/lacks.err" ||
    fail "the failure does not say why: $(cat "$W/lacks.err")"
}

# in_copy runs its command only in a whole copy given to builder: never after its directory, the
# copy or the handover failed, when the command would read part of a recipe or another directory.
check_in_copy_runs_nothing_after_a_failed_step() {
  local m=$W/in-copy
  mkdir -p "$m/no-chown"
  chown builder "$m"
  printf '#!/bin/sh\nexit 1\n' >"$m/no-chown/chown"
  chmod 755 "$m/no-chown/chown"
  (in_copy "$KWIN" touch "$m/ran") >/dev/null 2>&1 || fail "in_copy fails on a whole copy"
  [ -e "$m/ran" ] || fail "in_copy did not run its command in a whole copy"
  rm -f -- "$m/ran"
  if (in_copy "$W/no-such.PKGBUILD" touch "$m/ran") >/dev/null 2>&1; then
    fail "in_copy succeeds without its PKGBUILD"
  fi
  [ ! -e "$m/ran" ] || fail "in_copy ran its command without a copy of the PKGBUILD"
  rm -f -- "$m/ran"
  # Without its directory, the copy would be /PKGBUILD (this runs as root in a container).
  [ ! -e /PKGBUILD ] || { fail "/PKGBUILD is there before in_copy runs"; return 1; }
  if (W=$W/no-such-dir && in_copy "$KWIN" touch "$m/ran") >/dev/null 2>&1; then
    fail "in_copy succeeds without its directory"
  fi
  [ ! -e "$m/ran" ] || fail "in_copy ran its command without its directory"
  if [ -e /PKGBUILD ]; then
    fail "in_copy copied the PKGBUILD to / without its directory"
    rm -f /PKGBUILD
  fi
  rm -f -- "$m/ran"
  if (PATH=$m/no-chown:$PATH && in_copy "$KWIN" touch "$m/ran") >/dev/null 2>&1; then
    fail "in_copy succeeds without giving its directory to builder"
  fi
  [ ! -e "$m/ran" ] || fail "in_copy ran its command in a directory builder was not given"
}

check_aur_pkgrel_below_full_range() {
  local rel
  rel=$(sed -n 's/^pkgrel=//p' "$PF")
  [[ $rel =~ ^[0-9]+$ ]] && ((rel <= 99)) ||
    fail "the AUR's pkgrel '$rel' is not a whole number <= 99"
  [ "$(vercmp "$PFV-99" "$PFV-101")" = -1 ] || fail "vercmp $PFV-99 $PFV-101 is not -1"
}

for c in check_pkgver_of_tag check_bounds check_kwin_candidate check_kwin_tag_build \
  check_kwin_refuses check_stamps_refuse_a_pkgrel_below_101 check_kwin_depends_cover_arch \
  check_makepkg_runs_as_builder_under_root \
  check_stamp_rewrites_multiline_blocks check_rules_library_is_pure \
  check_stamp_refuses_unknown_tokens check_pins_from_current_arch \
  check_columns_change_nothing_read check_pins_gate_refusals \
  check_pins_group_refusals check_pins_refuse_mixed_qt_versions \
  check_pins_epoch_is_not_outside_the_series \
  check_records_table_covers_every_record check_pf_qt_pins check_pf_so_deps \
  check_pf_xdata_and_pkgrel check_pf_source_forms check_pf_rewrites_the_real_depends_blocks \
  check_pf_full_build_drops_the_hook check_stock_pkgbuild_keeps_the_hook \
  check_pf_stamp_refuses_unknown_layout check_full_depends check_full_holds_the_whole_group \
  check_full_covers_the_login_checks_packages check_full_refuses_an_uncovered_member \
  check_full_takes_only_its_own_sets_kwin check_full_carries_epochs check_full_record \
  check_stock_pkgbuild_never_names_the_fork \
  check_aur_pkgrel_below_full_range check_recipe_reader_is_shared \
  check_lacks_fails_on_an_unreadable_file check_in_copy_runs_nothing_after_a_failed_step; do
  run "$c"
done
if [ "${#FAILED[@]}" != 0 ]; then
  echo "arch-full-stamp: ${#FAILED[@]} failed: ${FAILED[*]}" >&2
  exit 1
fi
echo "arch-full-stamp: ok"
