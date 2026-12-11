#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# How pacman treats one full-profile set and its pins (docs/parts/system.md), in a temporary pacman
# root, in an archlinux container as root. The root starts with a metadata-only package (a .PKGINFO
# and no files) for every dependency of the set, stock kwin, the stock Plasma Fusion packages and
# the plasma group members held by the metapackage's conflicts that the checks move. pacman then
# installs, upgrades or refuses what two file:// repositories offer: [fullset], the set, and
# [arch-next], the packages a check moves. Nothing runs with -dd, so each answer is the one a
# user's pacman would give.
#
#   arch-full-pins.sh [--stubs WORKDIR] PKGDIR
#
# PKGDIR holds one set's nine packages (kwin-fusion, the seven Plasma Fusion packages and
# plasma-fusion-full) and its manifest set.json, whose pins the checks read. With --stubs, PKGDIR
# (new or empty) is filled first with a stub set: metadata-only packages of the recipes stamped
# with fixtures/pins-6.8.4.json and fixtures/gate-6.8.4.sh (set 157, kwin-fusion from v6.8.4-pf1),
# and the fixture as its set.json; WORKDIR (new or empty) keeps the work. A stub set runs 17
# checks, a real set 13. The other four need stubs: a second set built for a newer Qt, and three
# runs of this script as on a built set (two on sets of their own, one on the stub set with a cp
# that fails). A real set without a member for one of the conflict checks' cases skips that case and
# says so. It exits 1 when a check fails, 2 when PKGDIR is not a set.
#
#   podman run --rm -v "$PWD:/src:ro,z" docker.io/library/archlinux:base \
#     bash /src/tools/tests/packages/arch-full-pins.sh --stubs /tmp/w /tmp/set
# shellcheck source-path=SCRIPTDIR
set -euo pipefail
TOP=$(cd "$(dirname "$0")/../../.." && pwd)
# shellcheck source=arch-full-lib.sh
. "$TOP/tools/tests/packages/arch-full-lib.sh"
STAMP=$TOP/packaging/arch/full-repo/stamp.sh
FIX=$TOP/tools/tests/packages/fixtures
KWIN=$TOP/packaging/arch/kwin-fusion.PKGBUILD
PF=$TOP/packaging/arch/PKGBUILD
FULL=$TOP/packaging/arch/plasma-fusion-full.PKGBUILD
A=0123456789abcdef0123456789abcdef01234567 # the fork commit the stub set is stamped with
B=89abcdef0123456789abcdef0123456789abcdef # the recipes commit

die() { echo "arch-full-pins: $*" >&2; exit 2; }
# empty_dir DIR: DIR exists and is empty, else exit 2.
empty_dir() {
  mkdir -p -- "$1"
  [ -z "$(ls -A -- "$1")" ] || die "$1 is not empty"
}
STUBS=0
case ${1-} in
  --stubs) [ $# = 3 ] || die "usage: arch-full-pins.sh [--stubs WORKDIR] PKGDIR"
    STUBS=1 W=$2 PKGDIR=$3 ;;
  *) [ $# = 1 ] || die "usage: arch-full-pins.sh [--stubs WORKDIR] PKGDIR"
    PKGDIR=$1 ;;
esac
[ "$(id -u)" = 0 ] || { echo "arch-full-pins: run as root in an archlinux container" >&2; exit 1; }
if [ "$STUBS" = 1 ]; then
  empty_dir "$W"
  empty_dir "$PKGDIR"
  W=$(cd "$W" && pwd)
  # makepkg reads the recipes and stamp.sh reads the pins with python3.
  pacman -Syu --noconfirm --needed base-devel python >/dev/null
  id -u builder >/dev/null 2>&1 || useradd -m builder
  chmod 755 "$W"
  runuser -u builder -- test -x "$W" || die "$W: builder, who runs makepkg, cannot enter it"
else
  [ -d "$PKGDIR" ] || die "no directory $PKGDIR"
  for c in python3 bsdtar repo-add; do
    command -v "$c" >/dev/null || die "$c is needed (python3 reads set.json)"
  done
  W=$(mktemp -d)
  trap 'rm -rf "$W"' EXIT
fi
PKGDIR=$(cd "$PKGDIR" && pwd)
ROOT=$W/root # the temporary root every pacman call below uses

# mkpkg DIR NAME VERSION ARCH [LINE...]: DIR/NAME-VERSION-ARCH.pkg.tar.zst, a package of one
# .PKGINFO and no files: NAME at VERSION ([EPOCH:]PKGVER-PKGREL), with each LINE ("depend = …",
# "provides = …", "conflict = …", "replaces = …") as makepkg writes them.
mkpkg() {
  local dir=$1 name=$2 version=$3 arch=$4 t
  shift 4
  t=$(mktemp -d -p "$W")
  {
    printf '%s\n' "pkgname = $name" "pkgbase = $name" "pkgver = $version" \
      "pkgdesc = $name, metadata only (arch-full-pins.sh)" "builddate = 0" \
      "packager = arch-full-pins.sh" "size = 0" "arch = $arch"
    if [ $# -gt 0 ]; then printf '%s\n' "$@"; fi
  } >"$t/.PKGINFO"
  bsdtar --zstd -cf "$dir/$name-$version-$arch.pkg.tar.zst" -C "$t" .PKGINFO ||
    { rm -rf -- "$t"; return 1; }
  rm -rf -- "$t"
}

# Each name's Provides in the sync databases, loaded once (load_provides) and read from the map, so
# a reader in a subshell needs no pacman call. A name the databases lack provides nothing.
declare -A SYNC_PROVIDES=()
load_provides() { # NAME...
  local n
  for n in "$@"; do
    [ -z "${SYNC_PROVIDES[$n]+x}" ] || continue
    SYNC_PROVIDES[$n]=$(si_field Provides "$n" 2>/dev/null | grep -vx None | paste -sd ' ') ||
      SYNC_PROVIDES[$n]=
  done
}
# so_providers SONAME DEPEND...: "NAME PROVIDE" for each DEPEND (a dependency that is not a soname,
# a version constraint allowed) whose entry in the sync databases provides SONAME=…: makepkg turns
# the soname dependency into that version, read from the binaries' NEEDED. load_provides first.
so_providers() {
  local so=$1 d n w
  shift
  for d in "$@"; do
    n=${d%%[<>=]*}
    for w in ${SYNC_PROVIDES[$n]-}; do
      if [[ $w == "$so="* ]]; then echo "$n $w"; fi
    done
  done
}

# stub_packages SRCINFO OUT: each package of a stamped recipe (its .SRCINFO, read by srcinfo) as a
# metadata-only package in OUT: its version, arch, depends, provides, conflicts and replaces. A
# soname dependency (libinput.so) is written as makepkg writes it, libinput.so=10-64, with the
# version one of the package's own dependencies provides in the sync databases.
stub_packages() {
  local s=$1 out=$2 version epoch p d n arch k
  local -a deps plain lines
  version=$(sed -n 's/^pkgver = //p' "$s")-$(sed -n 's/^pkgrel = //p' "$s")
  epoch=$(sed -n 's/^epoch = //p' "$s")
  if [ -n "$epoch" ]; then version=$epoch:$version; fi
  for p in $(sed -n 's/^pkgname = //p' "$s"); do
    arch=$(field "$s" "$p" arch | sed -n 1p)
    mapfile -t deps < <(field "$s" "$p" depends)
    plain=()
    for d in "${deps[@]}"; do [[ ${d%%[<>=]*} == *.so ]] || plain+=("$d"); done
    if [ "${#plain[@]}" != "${#deps[@]}" ]; then load_provides "${plain[@]%%[<>=]*}"; fi
    lines=()
    for d in "${deps[@]}"; do
      if [[ $d == *.so ]]; then
        n=$(so_providers "$d" "${plain[@]}" | awk 'NR == 1 { print $2 }')
        [ -n "$n" ] || { echo "arch-full-pins: no dependency of $p provides $d" >&2; return 1; }
        d=$n
      fi
      lines+=("depend = $d")
    done
    for k in provides:provides conflicts:conflict replaces:replaces; do
      while read -r d; do lines+=("${k#*:} = $d"); done < <(field "$s" "$p" "${k%%:*}")
    done
    mkpkg "$out" "$p" "$version" "$arch" "${lines[@]}" || return 1
  done
}

# stub_set OUT PINS REL: a stub set in OUT: the nine packages of the recipes stamped with PINS and
# the gate fixture for set REL, kwin-fusion 6.8.4.pf1-REL, as metadata-only packages.
stub_set() {
  local out=$1 pins=$2 rel=$3 d=$W/recipes-$3 r
  mkdir -p -- "$d" "$out"
  "$STAMP" kwin-fusion --pins "$pins" --tag v6.8.4-pf1 --commit "$A" --from commit \
    --recipes "$B" --pkgrel "$rel" "$KWIN" "$d/kwin-fusion" || return 1
  "$STAMP" plasma-fusion --pins "$pins" --commit "$A" --from commit --recipes "$B" \
    --pkgrel "$rel" "$PF" "$d/plasma-fusion" || return 1
  "$STAMP" full --pins "$pins" --pf-pkgbuild "$PF" --gate "$FIX/gate-6.8.4.sh" \
    --kwin "6.8.4.pf1-$rel" --kwin-tag v6.8.4-pf1 --recipes "$B" --pkgrel "$rel" "$FULL" \
    "$d/plasma-fusion-full" || return 1
  for r in kwin-fusion plasma-fusion plasma-fusion-full; do
    srcinfo "$d/$r" "$d/$r.SRCINFO" && stub_packages "$d/$r.SRCINFO" "$out" || return 1
  done
}

if [ "$STUBS" = 1 ]; then
  stub_set "$PKGDIR" "$FIX/pins-6.8.4.json" 157 ||
    { echo "arch-full-pins: the stub set could not be made" >&2; exit 1; }
  cp -- "$FIX/pins-6.8.4.json" "$PKGDIR/set.json"
fi

# The set: each package's file, version and .PKGINFO ($W/info/NAME).
pkginfo() { sed -n "s/^$2 = //p" "$W/info/$1"; } # NAME KEY: KEY's values in NAME's .PKGINFO
declare -A FILE=() VER=() IN_SET=()
SET=() SEVEN=()
mkdir -p "$W/info"
for f in "$PKGDIR"/*.pkg.tar.*; do
  case $f in *.sig) continue ;; esac
  [ -f "$f" ] || continue
  bsdtar -xOf "$f" .PKGINFO >"$W/info.new" 2>/dev/null || die "$f has no .PKGINFO"
  n=$(sed -n 's/^pkgname = //p' "$W/info.new")
  [ -n "$n" ] && [ -z "${FILE[$n]-}" ] || die "$f: no package name, or a second $n"
  mv -- "$W/info.new" "$W/info/$n"
  FILE[$n]=$f VER[$n]=$(pkginfo "$n" pkgver) IN_SET[$n]=1
  SET+=("$n")
done
[ "${#SET[@]}" = 9 ] || die "$PKGDIR holds ${#SET[@]} packages, not a set's nine"
for n in kwin-fusion plasma-fusion plasma-fusion-full; do
  [ -n "${FILE[$n]-}" ] || die "$PKGDIR has no $n"
done
for n in "${SET[@]}"; do
  for p in $(pkginfo "$n" provides); do IN_SET[${p%%[<>=]*}]=1; done
  case $n in kwin-fusion | plasma-fusion-full) ;; *) SEVEN+=("$n") ;; esac
done
R=${VER[plasma-fusion-full]##*-}
PFV=${VER[plasma-fusion]%-*}
for n in "${SET[@]}"; do
  [[ ${VER[$n]} == *-"$R" ]] || die "$n ${VER[$n]} is not of set $R"
done

# The pins, from the set's manifest.
PINS=$PKGDIR/set.json
[ -r "$PINS" ] || die "$PKGDIR has no set.json"
for k in qt plasma plasma_group plasma_watched plasma_held_conflicts epoch; do
  jv "$PINS" pins "$k" >/dev/null 2>&1 || die "$PINS has no pins.$k"
done
QT=$(jv "$PINS" pins qt)
PLASMA=$(jv "$PINS" pins plasma)
declare -A GROUP=() EPOCH=()
while read -r n v; do GROUP[$n]=$v; done < <(jv "$PINS" pins plasma_group)
while read -r n v; do if [ "$v" != 0 ]; then EPOCH[$n]=$v; fi; done < <(jv "$PINS" pins epoch)
mapfile -t WATCHED < <(jv "$PINS" pins plasma_watched)
mapfile -t CONFLICTED < <(jv "$PINS" pins plasma_held_conflicts | LC_ALL=C sort)
ep() { if [ -n "${EPOCH[$1]-}" ]; then echo "${EPOCH[$1]}:"; fi; } # NAME: its "EPOCH:", if any

# The members held by a conflict that the checks move, each chosen for the case it shows, in sorted
# order: PLAIN, the first without an epoch, and EPOCHED, the first with one, both installed in S0
# (HELD_INSTALLED); then ABSENT, the last of the others, never installed and only ever offered
# (plasma-nm, bluedevil and plasma-pa in the stubs). A built set may lack one: the checks then skip
# its cases and say so, since the set is no less valid. The stub set must have all three.
PLAIN='' EPOCHED='' ABSENT=''
for n in "${CONFLICTED[@]}"; do
  if [ -n "${EPOCH[$n]-}" ]; then
    if [ -z "$EPOCHED" ]; then EPOCHED=$n; fi
  elif [ -z "$PLAIN" ]; then
    PLAIN=$n
  fi
done
for n in "${CONFLICTED[@]}"; do
  if [ "$n" != "$PLAIN" ] && [ "$n" != "$EPOCHED" ]; then ABSENT=$n; fi
done
HELD_INSTALLED=()
for n in "$PLAIN" "$EPOCHED"; do if [ -n "$n" ]; then HELD_INSTALLED+=("$n"); fi; done
if [ "$STUBS" = 1 ] && { [ -z "$PLAIN" ] || [ -z "$EPOCHED" ] || [ -z "$ABSENT" ]; }; then
  die "the stub pins.plasma_held_conflicts lack a member without an epoch, one with, or a third"
fi
for n in kwin "${CONFLICTED[@]}" "${WATCHED[@]}"; do
  [ -n "${GROUP[$n]-}" ] || die "$n is not in pins.plasma_group"
done

# The versions the checks offer, from the set's Plasma version a.b.c by KDE's numbering, not by
# rules.sh, whose bounds they test: the series' start SERIES_START and end SERIES_END (a.b.0 and
# a.b.80; a.b.80 and a.(b + 1).80 for a pre-release, c >= 80), the next series' release NEXT and
# pre-releases PRE, and the next Qt. A bugfix is each member's own (bugfix, below).
[[ $PLASMA =~ ^([0-9]+)\.([0-9]+)\.([0-9]+) ]] || die "pins.plasma '$PLASMA' is not a.b.c"
a=$((10#${BASH_REMATCH[1]})) b=$((10#${BASH_REMATCH[2]})) c=$((10#${BASH_REMATCH[3]}))
s=$b SERIES_START=$a.$b.0
if ((c >= 80)); then s=$((b + 1)) SERIES_START=$a.$b.80; fi
SERIES_END=$a.$s.80 NEXT=$a.$((s + 1)).0
PRE=("$a.$s.80" "$a.$s.90" "$a.$s.91")
[[ $QT =~ ^(.*)\.([0-9]+)$ ]] || die "pins.qt '$QT' does not end in a number"
QT_NEXT=${BASH_REMATCH[1]}.$((10#${BASH_REMATCH[2]} + 1))

# Dummy packages (pre-flight R10): one for every name on a depend line of the nine that no package
# of the set is named or provides. A pinned name (NAME=V, a Qt module) is at V-1, a plasma group
# member at its plasma_group version, any other name at its version in the sync databases, so that
# a constraint such as breeze-icons>=6.30 holds. A soname dependency (libinput.so=10-64) has no
# dummy: the dependency of the same package whose entry in the sync databases provides the soname
# provides it, as written. DUMMY_VERSION and PROVIDER (of each soname dependency) keep the result.
declare -A DUMMY_VERSION=() PROVIDER=()
make_dummies() {
  local out=$1 p d n v
  local -A need=() pin=() provides=()
  local -a deps plain sonames lines
  for p in "${SET[@]}"; do
    mapfile -t deps < <(pkginfo "$p" depend)
    plain=() sonames=()
    for d in "${deps[@]}"; do
      n=${d%%[<>=]*}
      [ -z "${IN_SET[$n]-}" ] || continue
      if [[ $n == *.so ]]; then sonames+=("$d"); continue; fi
      need[$n]=1
      plain+=("$d")
      if [[ $d == "$n="* ]]; then pin[$n]=${d#*=}; fi
    done
    [ "${#sonames[@]}" -gt 0 ] || continue
    load_provides "${plain[@]%%[<>=]*}"
    for d in "${sonames[@]}"; do
      while read -r n _; do
        [[ " ${provides[$n]-} " == *" $d "* ]] || provides[$n]+="$d "
        PROVIDER[$d]=$n
      done < <(so_providers "${d%%=*}" "${plain[@]}")
    done
  done
  for n in $(printf '%s\n' "${!need[@]}" | LC_ALL=C sort); do
    if [ -n "${pin[$n]-}" ]; then
      v=${pin[$n]}-1
    elif [ -n "${GROUP[$n]-}" ]; then
      v=${GROUP[$n]}-1
    else
      v=$(si_field Version "$n" 2>/dev/null) || v=
    fi
    if [ -z "$v" ]; then
      echo "arch-full-pins: $n is not in the sync databases: no dummy" >&2
      continue
    fi
    read -ra deps <<<"${provides[$n]-}"
    lines=()
    for d in "${deps[@]}"; do lines+=("provides = $d"); done
    mkpkg "$out" "$n" "$v" any "${lines[@]}"
    DUMMY_VERSION[$n]=$v
  done
}
mkdir -p "$W/s0"
make_dummies "$W/s0"
# The Plasma dummies: the generated dummies of plasma group members.
mapfile -t PLASMA_DUMMIES < <(for n in "${!DUMMY_VERSION[@]}"; do
  if [ -n "${GROUP[$n]-}" ]; then echo "$n"; fi
done | LC_ALL=C sort)
# Outside the generator: stock kwin at its group version and the stock seven at PFV-1 (the AUR's
# builds), with no depends, and the installed members held by a conflict.
mkpkg "$W/s0" kwin "${GROUP[kwin]}-1" any
for n in "${SEVEN[@]}"; do mkpkg "$W/s0" "$n" "$PFV-1" "$(pkginfo "$n" arch)"; done
for n in "${HELD_INSTALLED[@]}"; do mkpkg "$W/s0" "$n" "${GROUP[$n]}-1" any; done

cat >"$W/pacman.conf" <<EOF
[options]
Architecture = auto
SigLevel = Never
LocalFileSigLevel = Never
CacheDir = $ROOT/var/cache/pacman/pkg/
LogFile = $ROOT/var/log/pacman.log
HookDir = $ROOT/etc/pacman.d/hooks/

[fullset]
Server = file://$W/repo/fullset

[arch-next]
Server = file://$W/repo/arch-next
EOF
pm() { # pacman in the temporary root; a question gets its default answer
  pacman --root "$ROOT" --dbpath "$ROOT/var/lib/pacman" --config "$W/pacman.conf" "$@" </dev/null
}
# publish REPO [FILE...]: repository REPO (fullset or arch-next) holds the packages FILE... alone.
# The root's copy of its database goes, so the next -Sy reads it anew: pacman fetches a file://
# database only when it is newer than its copy, to the second, and a check republishes within one.
publish() {
  local r=$W/repo/$1 db=$1 f
  shift
  rm -rf -- "$r" && mkdir -p -- "$r" || { fail "[$db] could not be made"; return 1; }
  for f in "$@"; do ln -s -- "$f" "$r/" || { fail "[$db] could not be made"; return 1; }; done
  if [ $# -gt 0 ]; then
    repo-add -q "$r/$db.db.tar.gz" "$r"/*.pkg.tar.* || { fail "repo-add [$db] failed"; return 1; }
  elif ! repo-add -q "$r/$db.db.tar.gz" >/dev/null 2>&1; then # it warns: an empty database
    fail "repo-add [$db] failed"
    return 1
  fi
  rm -f -- "$ROOT/var/lib/pacman/sync/$db.db"
}
# offer NAME=VERSION...: [arch-next] offers those packages alone, metadata only, without depends.
offer() {
  local s d
  d=$(mktemp -d -p "$W")
  for s in "$@"; do mkpkg "$d" "${s%%=*}" "${s#*=}" any || return 1; done
  publish arch-next "$d"/*.pkg.tar.zst
}
# Starting states (from STATE): S0 holds the dummies, stock kwin, the stock seven and the installed
# members held by a conflict; S1 is S0 after check_replaces_kwin_in_one_transaction's transaction.
# Each check restores a fresh copy, synced with [fullset] holding the set and [arch-next] nothing.
from() {
  if ! rm -rf -- "$ROOT" || ! cp -a -- "$W/state-$1" "$ROOT"; then
    fail "$1 could not be restored"
    return 1
  fi
  publish fullset "${SET_FILES[@]}" && publish arch-next || return 1
  pm -Sy >/dev/null || { fail "pacman -Sy failed in $1"; return 1; }
}
from_s1() {
  if ! [ -d "$W/state-s1" ] || ! from s1 || ! pm -Q plasma-fusion-full >/dev/null 2>&1; then
    fail "S1 does not hold the set (check_replaces_kwin_in_one_transaction did not install it)"
    return 1
  fi
}
started() { grep -c 'transaction started' "$ROOT/var/log/pacman.log" || true; }
snap() { pm -Q >"$1"; } # FILE: the root's packages and versions
unchanged() { # FILE: the root's packages and versions are still those snap wrote in FILE
  pm -Q | diff -u "$1" - >&2 || fail "the installed packages changed"
}
# says OUT TEXT...: pacman said each TEXT (OUT and OUT.err, from exits). It writes a broken
# dependency and a conflict to stdout, after ":: ", and its errors to stderr.
says() {
  local o=$1 t bad=0
  shift
  for t in "$@"; do
    grep -qF -- "$t" "$o" "$o.err" || { fail "pacman did not say: $t"; bad=1; }
  done
  if [ "$bad" = 1 ]; then cat "$o" "$o.err" | tail -n 12 | sed 's/^/    | /' >&2; fi
}
at() { # NAME VERSION: pacman -Q NAME answers NAME VERSION
  local q
  q=$(pm -Q "$1" 2>&1) || true
  [ "$q" = "$1 $2" ] || fail "pacman -Q $1: '$q', not '$1 $2'"
}
absent() { # NAME: NAME is not installed, by name or by an entry of the local database
  if pm -Q "$1" >/dev/null 2>&1; then fail "pacman -Q $1 answers: $(pm -Q "$1")"; fi
  if compgen -G "$ROOT/var/lib/pacman/local/$1-[0-9]*" >/dev/null; then
    fail "the local database has $(cd "$ROOT/var/lib/pacman/local" && echo "$1"-[0-9]*)"
  fi
}
# breaks NAME BY: what pacman says when a move of NAME past the series breaks BY's bound on it.
breaks() { echo "breaks dependency '$1<$(ep "$1")$SERIES_END' required by $2"; }
# moved VERSION NAME...: the NAME=E:VERSION-1 words of offer, each with its epoch.
moved() {
  local v=$1 n
  shift
  for n in "$@"; do echo "$n=$(ep "$n")$v-1"; done
}
# bugfix VERSION: the bugfix of a member at VERSION ([EPOCH:]PKGVER-PKGREL), in the member's own
# numbering: its next upstream version (the last number of PKGVER plus one) at pkgrel 1, or, where
# that would reach SERIES_END, PKGVER again at the next pkgrel. Members of one series need not
# share plasma-workspace's version, so a bugfix taken from it can equal or precede theirs. It fails,
# saying why on stderr, unless the bugfix is newer than VERSION (vercmp) and inside the series.
bugfix() {
  local e='' v=$1 rel up='' u o
  if [[ $v == *:* ]]; then e=${v%%:*}: v=${v#*:}; fi
  rel=${v##*-} v=${v%-*}
  if [[ $v =~ ^(.*\.)?([0-9]+)$ ]]; then up=${BASH_REMATCH[1]}$((10#${BASH_REMATCH[2]} + 1)); fi
  if [ -n "$up" ] && [ "$(vercmp "$up" "$SERIES_END")" -lt 0 ]; then
    u=$up o=$e$up-1
  else
    u=$v o=$e$v-$((10#${rel%%.*} + 1))
  fi
  if [ "$(vercmp "$o" "$1")" != 1 ] || [ "$(vercmp "$u" "$SERIES_START")" -lt 0 ] ||
    [ "$(vercmp "$u" "$SERIES_END")" -ge 0 ]; then
    echo "  no bugfix of $1 inside $SERIES_START to $SERIES_END: $o" >&2
    return 1
  fi
  echo "$o"
}
# bugfixes NAME...: offered each its own bugfix (of the version installed), every NAME is upgraded
# by pacman -Syu.
bugfixes() {
  local n q
  local -a words=()
  local -A want=()
  for n in "$@"; do
    q=$(pm -Q "$n" 2>&1) || { fail "pacman -Q $n: $q"; return 1; }
    want[$n]=$(bugfix "${q#"$n "}") || { fail "$n has no bugfix to offer"; return 1; }
    words+=("$n=${want[$n]}")
  done
  offer "${words[@]}" || return 1
  exits 0 "$W/up" pm -Syu --noconfirm || return 1
  for n in "$@"; do at "$n" "${want[$n]}"; done
}
# skip WHY: this set has no member for a case of the calling check, which leaves it out and says so
# (only a built set can lack one).
SKIPPED=()
skip() {
  echo "  SKIP ${FUNCNAME[1]}: $*"
  SKIPPED+=("${FUNCNAME[1]}")
}

mapfile -t SET_FILES < <(for n in "${SET[@]}"; do echo "${FILE[$n]}"; done)
mkdir -p "$ROOT/var/lib/pacman" "$ROOT/var/log" "$ROOT/var/cache/pacman/pkg" \
  "$ROOT/etc/pacman.d/hooks"
publish fullset "${SET_FILES[@]}"
publish arch-next
pm -U --noconfirm "$W/s0"/*.pkg.tar.zst >"$W/s0.log" 2>&1 ||
  { cat "$W/s0.log" >&2; echo "arch-full-pins: S0 could not be installed" >&2; exit 1; }
cp -a -- "$ROOT" "$W/state-s0"

# In S0, every dependency of the nine is met but the metapackage's exact pins of the set itself.
check_dummies_cover_every_dependency() {
  local n
  local -a deps
  from s0 || return 1
  mapfile -t deps < <(for n in "${SET[@]}"; do pkginfo "$n" depend; done | LC_ALL=C sort -u)
  exits 127 "$W/t" pm -T "${deps[@]}"
  for n in "${SEVEN[@]}" kwin-fusion; do echo "$n=${VER[$n]}"; done | LC_ALL=C sort >"$W/t.want"
  LC_ALL=C sort "$W/t" | diff -u "$W/t.want" - >&2 ||
    fail "pacman -T: the unmet dependencies are not exactly the set's own pins"
}

# The plan C interface: one -Syu swaps stock kwin and the stock seven for the set.
check_replaces_kwin_in_one_transaction() {
  local before n
  from s0 || return 1
  pm -Qq | LC_ALL=C sort >"$W/r.before"
  before=$(started)
  exits 0 "$W/r" pm -Syu --noconfirm plasma-fusion-full
  rm -rf -- "$ROOT/var/cache/pacman/pkg/"*
  # S1 is kept whole or not at all: from_s1 must never restore part of it.
  if ! cp -a -- "$ROOT" "$W/state-s1.new" || ! mv -- "$W/state-s1.new" "$W/state-s1"; then
    rm -rf -- "$W/state-s1.new" "$W/state-s1"
    fail "S1 could not be kept: the checks that start from it fail"
  fi
  [ "$(started)" = $((before + 1)) ] ||
    fail "pacman.log: $(($(started) - before)) transactions started, not 1"
  [ "$(pm -Qq kwin 2>&1)" = kwin-fusion ] || fail "pacman -Qq kwin: $(pm -Qq kwin 2>&1)"
  if compgen -G "$ROOT/var/lib/pacman/local/kwin-[0-9]*/" >/dev/null; then
    fail "stock kwin is still in the local database"
  fi
  for n in "${SET[@]}"; do at "$n" "${VER[$n]}"; done
  { grep -vx kwin "$W/r.before"; printf '%s\n' kwin-fusion plasma-fusion-full; } |
    LC_ALL=C sort -u | diff -u - <(pm -Qq | LC_ALL=C sort) >&2 ||
    fail "other packages than kwin left, or others than kwin-fusion and the metapackage came"
  if [ -n "$ABSENT" ]; then
    absent "$ABSENT"
  else
    skip "no third member held by a conflict, to stay absent"
  fi
}

# Without the set's plasma-fusion, the stock build cannot satisfy the metapackage's exact pin.
check_stock_build_cannot_stand_in() {
  local n
  local -a eight=()
  from s0 || return 1
  for n in "${SET[@]}"; do [ "$n" = plasma-fusion ] || eight+=("${FILE[$n]}"); done
  publish fullset "${eight[@]}" || return 1
  exits 0 "$W/c.sync" pm -Sy || return 1
  exits 1 "$W/c" pm -S --print plasma-fusion-full
  grep -h 'unable to satisfy dependency' "$W/c" "$W/c.err" >"$W/c.unmet" || true
  [ "$(wc -l <"$W/c.unmet")" = 1 ] ||
    fail "not one unsatisfied dependency: $(paste -sd ';' "$W/c.unmet")"
  says "$W/c" "unable to satisfy dependency 'plasma-fusion=${VER[plasma-fusion]}'"
}

check_qt_move_refused() {
  from_s1 || return 1
  snap "$W/q.before"
  offer "qt6-base=$QT_NEXT-1" || return 1
  exits 1 "$W/q" pm -Syu --noconfirm
  says "$W/q" "breaks dependency 'qt6-base=$QT' required by kwin-fusion" \
    "breaks dependency 'qt6-base=$QT' required by plasma-fusion-style"
  unchanged "$W/q.before"
}

# Any Arch pkgrel of the pinned Qt matches it: vercmp leaves out a pkgrel the pin does not have.
check_qt_pkgrel_allowed() {
  from_s1 || return 1
  offer "qt6-base=$QT-2" || return 1
  exits 0 "$W/q2" pm -Syu --noconfirm
  at qt6-base "$QT-2"
}

check_series_move_refused() {
  from_s1 || return 1
  snap "$W/s.before"
  offer "$(moved "$NEXT" libplasma)" || return 1
  exits 1 "$W/s1" pm -Syu --noconfirm
  says "$W/s1" "$(breaks libplasma kwin-fusion)"
  unchanged "$W/s.before"
  offer "$(moved "$NEXT" plasma-workspace)" || return 1
  exits 1 "$W/s2" pm -Syu --noconfirm
  says "$W/s2" "$(breaks plasma-workspace plasma-fusion-full)"
  unchanged "$W/s.before"
}

# The metapackage bounds every package the login check watches (design e2429500): plasma-desktop,
# which nothing pinned before, and in the stubs powerdevil, which only the watched list holds.
check_no_watched_package_moves_alone() {
  local n
  [ "${#WATCHED[@]}" -gt 0 ] || { fail "pins.plasma_watched is empty"; return 1; }
  from_s1 || return 1
  snap "$W/w.before"
  for n in "${WATCHED[@]}"; do
    offer "$(moved "$NEXT" "$n")" || return 1
    exits 1 "$W/w-$n" pm -Syu --noconfirm
    says "$W/w-$n" "$(breaks "$n" plasma-fusion-full)"
    unchanged "$W/w.before"
  done
}

# An installed member no package depends on is held by the metapackage's conflict: the conflict
# question defaults to no, --noconfirm keeps that, and the transaction stops removing nothing.
check_installed_unrelated_member_held_by_its_conflict() {
  local n
  if [ -z "$PLAIN" ]; then skip "no member held by a conflict is without an epoch"; fi
  if [ -z "$EPOCHED" ]; then skip "no member held by a conflict has an epoch"; fi
  [ "${#HELD_INSTALLED[@]}" -gt 0 ] || return 0
  from_s1 || return 1
  snap "$W/h.before"
  for n in "${HELD_INSTALLED[@]}"; do
    offer "$(moved "$NEXT" "$n")" || return 1
    exits 1 "$W/h-$n" pm -Syu --noconfirm
    says "$W/h-$n" \
      "$n-$(ep "$n")$NEXT-1 and plasma-fusion-full-${VER[plasma-fusion-full]} are in conflict" \
      "unresolvable package conflicts detected"
    at plasma-fusion-full "${VER[plasma-fusion-full]}"
    at "$n" "${GROUP[$n]}-1"
    unchanged "$W/h.before"
  done
}

# A conflict never installs an absent member: it installs only when asked, inside the series.
check_conflict_never_installs_an_absent_member() {
  local e o
  if [ -z "$ABSENT" ]; then
    skip "no third member held by a conflict, to stay absent"
    return 0
  fi
  e=$(ep "$ABSENT")
  o=$(bugfix "${GROUP[$ABSENT]}-1") || { fail "$ABSENT has no bugfix to offer"; return 1; }
  from_s1 || return 1
  absent "$ABSENT"
  offer "$ABSENT=$o" || return 1
  exits 0 "$W/a.sync" pm -Sy || return 1
  exits 0 "$W/a1" pm -S --noconfirm "$ABSENT"
  at "$ABSENT" "$o"
  from_s1 || return 1
  snap "$W/a.before"
  offer "$(moved "$NEXT" "$ABSENT")" || return 1
  exits 0 "$W/a.sync" pm -Sy || return 1
  exits 1 "$W/a2" pm -S --noconfirm "$ABSENT"
  says "$W/a2" \
    "$ABSENT-$e$NEXT-1 and plasma-fusion-full-${VER[plasma-fusion-full]} are in conflict"
  unchanged "$W/a.before"
}

# A conflict written without the member's epoch would refuse this bugfix (1:6.8.5 >= 6.8.80).
check_epoch_member_not_refused_inside_the_series() {
  if [ -z "$EPOCHED" ]; then
    skip "no member held by a conflict has an epoch"
    return 0
  fi
  from_s1 || return 1
  bugfixes "$EPOCHED"
}

check_bugfix_allowed() {
  from_s1 || return 1
  bugfixes "${PLASMA_DUMMIES[@]}" "${HELD_INSTALLED[@]}"
}

check_soname_move_refused() {
  local so p next d
  so=$(awk '/^depend = libinput\.so=/ { print $3; exit }' "$W/info/kwin-fusion")
  [ -n "$so" ] || { fail "kwin-fusion has no libinput.so= dependency"; return 1; }
  p=${PROVIDER[$so]-}
  [ -n "$p" ] || { fail "no dummy provides $so"; return 1; }
  [[ $so =~ ^([^=]+)=([0-9]+)-(.+)$ ]] || { fail "$so is not NAME=N-BITS"; return 1; }
  next=${BASH_REMATCH[1]}=$((BASH_REMATCH[2] + 1))-${BASH_REMATCH[3]}
  from_s1 || return 1
  snap "$W/so.before"
  d=$(mktemp -d -p "$W")
  # A newer build of the provider, which provides only the next soname.
  mkpkg "$d" "$p" "${DUMMY_VERSION[$p]%-*}.1-1" any "provides = $next" || return 1
  publish arch-next "$d"/*.pkg.tar.zst || return 1
  exits 1 "$W/so" pm -Syu --noconfirm
  says "$W/so" "breaks dependency '$so' required by kwin-fusion"
  unchanged "$W/so.before"
}

# Pins the series' end at X.Y.80 (KDE's soft freeze, then betas X.Y.90 and X.Y.91), so a change of
# the bounds must change this check.
check_next_series_prereleases_refused_bugfix_installs() {
  local v
  local -a words
  for v in "${PRE[@]}"; do
    from_s1 || return 1
    snap "$W/p.before"
    mapfile -t words < <(moved "$v" "${PLASMA_DUMMIES[@]}")
    offer "${words[@]}" || return 1
    exits 1 "$W/p-$v" pm -Syu --noconfirm
    says "$W/p-$v" "$(breaks libplasma kwin-fusion)" \
      "$(breaks plasma-workspace plasma-fusion-full)"
    unchanged "$W/p.before"
  done
  from_s1 || return 1
  bugfixes "${PLASMA_DUMMIES[@]}"
}

# Review Focus 1: a set published for a Qt the user's mirror does not have yet waits for it.
check_set_newer_than_users_qt_waits() {
  local d=$W/set-qt-next
  from_s1 || return 1
  pins_edit "$FIX/pins-6.8.4.json" "$W/pins-qt-next.json" "p['qt'] = '$QT_NEXT'"
  stub_set "$d" "$W/pins-qt-next.json" $((R + 1)) ||
    { fail "the second stub set could not be made"; return 1; }
  snap "$W/n.before"
  publish fullset "$d"/*.pkg.tar.zst || return 1
  exits 1 "$W/n" pm -Syu --noconfirm
  says "$W/n" "unable to satisfy dependency 'qt6-base=$QT_NEXT'"
  at kwin-fusion "${VER[kwin-fusion]}"
  unchanged "$W/n.before"
}

# The checks below run this script on a built set, as the build does (no --stubs), and read what it
# says. built_set PINS NAME CODE: stub packages of the recipes stamped with PINS (set 161), with
# PINS as their set.json, in $W/NAME; this script on them exits CODE, its output in $W/NAME.out.
built_set() {
  local d=$W/$2
  stub_set "$d" "$1" 161 || { fail "the $2 set could not be made"; return 1; }
  cp -- "$1" "$d/set.json" || { fail "the $2 set's set.json could not be written"; return 1; }
  exits "$3" "$W/$2.out" bash "$TOP/tools/tests/packages/arch-full-pins.sh" "$d"
}

# A built set is checked whatever order and versions its members have: here plasma-pa, the last
# member held by a conflict, is the only one with an epoch, libplasma is a release ahead of
# plasma-workspace (a bugfix taken from plasma-workspace's 6.8.4 would be older) and kdecoration is
# at 6.8.79 (its bugfix, the series' last before 6.8.80, is an Arch rebuild).
check_a_built_set_in_any_order_passes() {
  pins_edit "$FIX/pins-6.8.4.json" "$W/pins-order.json" 'g = p["plasma_group"]
g["bluedevil"] = "6.8.4"
g["plasma-pa"] = "1:6.8.4"
g["libplasma"] = "6.8.6"
g["kdecoration"] = "6.8.79"
p["epoch"] = {"plasma-pa": "1"}'
  built_set "$W/pins-order.json" order 0 || return 1
  has "$W/order.out" "arch-full-pins: ok (13 checks)"
  if grep -q SKIP "$W/order.out"; then fail "a case was skipped: $(grep SKIP "$W/order.out")"; fi
}

# A built set without a member for a case skips that case and says so: it is not refused.
check_a_built_set_without_an_epoch_skips_its_cases() {
  local why="no member held by a conflict has an epoch"
  local held=check_installed_unrelated_member_held_by_its_conflict
  local epoch=check_epoch_member_not_refused_inside_the_series
  pins_edit "$FIX/pins-6.8.4.json" "$W/pins-no-epoch.json" 'p["plasma_group"]["bluedevil"] = "6.8.4"
p["epoch"] = {}'
  built_set "$W/pins-no-epoch.json" no-epoch 0 || return 1
  has "$W/no-epoch.out" "  SKIP $held: $why" "  SKIP $epoch: $why" "PASS $held" "PASS $epoch" \
    "arch-full-pins: ok (13 checks; cases skipped in $held $epoch)"
}

# When S1 cannot be kept, check_replaces_kwin_in_one_transaction fails and no check starts from
# what the copy left: here cp copies S1 whole but fails, as it may after writing part of it.
check_a_failed_s1_copy_is_never_restored() {
  local f=$W/cp-fails
  mkdir -p "$f"
  # shellcheck disable=SC2016 # the wrapper's own expansions
  printf '%s\n' '#!/bin/sh' 'for last; do :; done' '/usr/bin/cp "$@" || exit' \
    'case $last in */state-s1 | */state-s1.new) exit 1 ;; esac' >"$f/cp"
  chmod 755 "$f/cp"
  PATH=$f:$PATH exits 1 "$W/s1-copy.out" bash "$TOP/tools/tests/packages/arch-full-pins.sh" \
    "$PKGDIR" || return 1
  printf 'PASS %s\n' check_dummies_cover_every_dependency check_stock_build_cannot_stand_in |
    diff -u - <(grep '^PASS ' "$W/s1-copy.out") >&2 || fail "a check passed without S1"
  has "$W/s1-copy.out" "FAIL check_replaces_kwin_in_one_transaction"
  grep -qF "S1 could not be kept" "$W/s1-copy.out.err" || fail "the failure does not say why"
}

CHECKS=(check_dummies_cover_every_dependency check_replaces_kwin_in_one_transaction
  check_stock_build_cannot_stand_in check_qt_move_refused check_qt_pkgrel_allowed
  check_series_move_refused check_no_watched_package_moves_alone
  check_installed_unrelated_member_held_by_its_conflict
  check_conflict_never_installs_an_absent_member check_epoch_member_not_refused_inside_the_series
  check_bugfix_allowed check_soname_move_refused
  check_next_series_prereleases_refused_bugfix_installs)
if [ "$STUBS" = 1 ]; then
  CHECKS+=(check_set_newer_than_users_qt_waits check_a_built_set_in_any_order_passes
    check_a_built_set_without_an_epoch_skips_its_cases check_a_failed_s1_copy_is_never_restored)
fi
for c in "${CHECKS[@]}"; do
  run "$c"
done
if [ "${#FAILED[@]}" != 0 ]; then
  echo "arch-full-pins: ${#FAILED[@]} failed: ${FAILED[*]}" >&2
  exit 1
fi
echo "arch-full-pins: ok (${#CHECKS[@]} checks${SKIPPED[*]:+; cases skipped in ${SKIPPED[*]}})"
