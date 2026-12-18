#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# scripts/install.sh --full on Arch (docs/parts/installer.md), with the real pacman, pacman-key,
# vercmp and sudo, in an archlinux container as root. The installer runs unstamped in test mode as
# the user tester, whose sudo needs no password, from a Plasma session that busctl and
# plasma-fusion fake (they only answer and log). The system's [core] and [extra] are file://
# repositories of metadata-only packages (a .PKGINFO, and no files but the full profile's record),
# SigLevel Never; the full profile's repository is signed with a disposable key that the test
# mode's PLASMA_FUSION_DEV_ARCH_KEY and _FP name in place of the embedded one. A wrapper in
# /usr/local/bin logs each pacman-key call and runs the real one. Each check starts from the same
# system: pacman.conf, the keyring and the local database come back from a snapshot.
#
#   podman run --rm -v "$PWD:/src:ro,z" docker.io/library/archlinux:base \
#     bash /src/tools/tests/packages/arch-full-install.sh
#
# It installs sudo, dash and diffutils from the archlinux mirrors first, and runs every check under
# dash and under sh (bash, Arch's /bin/sh). It exits 1 when a check fails.
# shellcheck source-path=SCRIPTDIR
set -euo pipefail
TOP=$(cd "$(dirname "$0")/../../.." && pwd)
# shellcheck source=arch-full-lib.sh
. "$TOP/tools/tests/packages/arch-full-lib.sh"
INSTALLER=$TOP/scripts/install.sh
[ "$(id -u)" = 0 ] ||
  { echo "arch-full-install: run as root in an archlinux container" >&2; exit 1; }

W=/srv/pf-install   # fixtures and repositories: pacman's download user, alpm, reads them
ROOT=''             # publish drops the system's own sync copies
SECTION=plasma-fusion-full
SERVER=file://$W/repo/$SECTION
SEVEN="plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation
  plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
# FULL_ARCH_WARNING, verbatim.
WARNING='If pacman -Syu asks "Remove plasma-fusion-full? [y/N]", answer no and wait for a'
WARNING="$WARNING matching set."
SPY=$W/pacman-key.log
GPGDIR=/etc/pacman.d/gnupg
RECORD=/var/lib/plasma-fusion/full-restore.txt

rm -rf -- "$W" && mkdir -p "$W" && chmod 755 "$W"
# tester runs a copy: the checkout's own directories need not be open to other users.
cp -- "$INSTALLER" "$W/install.sh" && chmod 644 "$W/install.sh"
INSTALLER=$W/install.sh
pacman -Syu --noconfirm --needed sudo dash diffutils >/dev/null
# A real Arch system has the keyring's own secret key, which --lsign-key signs with; the image
# does not.
grep -q '^sec' < <(gpg --homedir "$GPGDIR" --batch --list-secret-keys --with-colons 2>/dev/null) ||
  /usr/bin/pacman-key --init >/dev/null 2>&1
id -u tester >/dev/null 2>&1 || useradd -m tester
echo 'tester ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/tester
chmod 440 /etc/sudoers.d/tester

# The disposable repository key, and another one for the fingerprint checks.
export GNUPGHOME=$W/gnupg
mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"
gpg --batch --passphrase '' --quick-gen-key 'Full repo test <full@example.invalid>' ed25519 sign \
  never 2>/dev/null
gpg --batch --passphrase '' --quick-gen-key 'Other key <other@example.invalid>' ed25519 sign \
  never 2>/dev/null
fpr() { gpg --list-keys --with-colons "$1" | awk -F: '/^fpr/ { print $10; exit }'; }
FP=$(fpr full@example.invalid)
OTHER_FP=$(fpr other@example.invalid)
gpg --armor --export "$FP" >"$W/key.asc"
gpg --armor --export "$FP" "$OTHER_FP" >"$W/two-keys.asc"
chmod 644 "$W/key.asc" "$W/two-keys.asc"

# The fake session: busctl answers the running KWin, plasma-fusion logs and answers its version.
# diffutils is not in Arch base, so shadow cmp on the installer's PATH to ensure it never calls cmp.
mkdir -p "$W/bin"
printf '%s\n' '#!/bin/sh' 'echo "cmp: not installed" >&2' 'exit 127' >"$W/bin/cmp"
printf '%s\n' '#!/bin/sh' 'echo "s \"KWin version: 6.8.4\nQt Version: 6.12.1\""' >"$W/bin/busctl"
# shellcheck disable=SC2016 # the fake's own expansions
printf '%s\n' '#!/bin/sh' "printf '%s\n' \"plasma-fusion \$*\" >>$W/fake.log" \
  '[ "$1" = version ] && echo 0.9.1' 'exit 0' >"$W/bin/plasma-fusion"
chmod 755 "$W/bin/cmp" "$W/bin/busctl" "$W/bin/plasma-fusion"
# pacman-key and pacman as the installer meets them through sudo (secure_path puts /usr/local/bin
# first). Sentinel files simulate failures/races or capture scratch.conf during -Sy.
# shellcheck disable=SC2016 # the wrapper's own expansions
printf '%s\n' '#!/bin/sh' "printf '%s\n' \"\$*\" >>$SPY" \
  "[ -e $W/fail-add ] && case \" \$* \" in *' --add '*) exit 1 ;; esac" \
  "[ -e $W/fail-lsign ] && case \" \$* \" in *' --lsign-key '*) exit 1 ;; esac" \
  "[ -e $W/edit-conf-on-lsign ] && case \" \$* \" in *' --lsign-key '*)" \
  "  printf '\n# concurrent edit during lsign\n' >>/etc/pacman.conf ;; esac" \
  'exec /usr/bin/pacman-key "$@"' >/usr/local/bin/pacman-key
# shellcheck disable=SC2016 # the wrapper's own expansions
printf '%s\n' '#!/bin/sh' \
  "if [ -e $W/dump-scratch-conf ]; then" \
  '  prev=; for a in "$@"; do' \
  '    if [ "$prev" = --config ]; then' \
  "      case \$a in */scratch.conf) cp -- \"\$a\" $W/scratch.conf.seen ;; esac" \
  '    fi' \
  '    prev=$a' \
  '  done' \
  'fi' \
  'exec /usr/bin/pacman "$@"' >/usr/local/bin/pacman
chmod 755 /usr/local/bin/pacman-key /usr/local/bin/pacman

# The packages. POOL holds every package a check offers or installs, made once by pkg.
POOL=$W/pool
mkdir -p "$POOL" "$W/set" "$W/tree/usr/share/plasma-fusion"
pkg() { # NAME VERSION [LINE...]: the path of the metadata-only package NAME-VERSION
  local f=$POOL/$1-$2-any.pkg.tar.zst
  [ -e "$f" ] || mkpkg "$POOL" "$1" "$2" any "${@:3}" || return 1
  echo "$f"
}
# The set, as tools/tests/packages/fixtures/pins-6.8.4.json stamps it (set 157): the metapackage
# bounds the Plasma it depends on to the series and holds bluedevil, plasma-nm and plasma-pa by
# conflicts; it alone carries a file, the full profile's record.
mkpkg "$W/set" kwin-fusion 6.8.4.pf1-157 x86_64 "provides = kwin=6.8.4" "conflict = kwin" \
  "replaces = kwin"
for n in $SEVEN; do mkpkg "$W/set" "$n" 0.9.1-157 any; done
printf '%s\n' kwin=6.8.4.pf1-157 tag=v6.8.4-pf1 >"$W/tree/usr/share/plasma-fusion/full-profile"
deps=("depend = kwin-fusion=6.8.4.pf1-157")
for n in $SEVEN; do deps+=("depend = $n=0.9.1-157"); done
for n in plasma-desktop plasma-workspace; do deps+=("depend = $n>=6.8.0" "depend = $n<6.8.80"); done
MKPKG_TREE=$W/tree mkpkg "$W/set" plasma-fusion-full 0.9.1-157 any "${deps[@]}" \
  "conflict = bluedevil>=1:6.8.80" "conflict = plasma-nm>=6.8.80" "conflict = plasma-pa>=6.8.80"
for f in "$W/set"/*.pkg.tar.zst; do gpg --batch --detach-sign -u "$FP" "$f"; done
SET_FILES=("$W/set"/*)
# Not held by the set, and conflicting with the fork in its next version.
pkg kwin-addon 1.1-1 "conflict = kwin-fusion" >/dev/null
# [extra] offers these, unless a check says otherwise: among them a stock kwin upgrade.
EXTRA=(kwin=6.8.4-2 plasma-workspace=6.8.4-1 plasma-desktop=6.8.4-1 bluedevil=1:6.8.4-1
  plasma-nm=6.8.4-1 plasma-pa=6.8.4-1)
offer() { # REPO NAME=VERSION...: REPO holds exactly those packages
  local r=$1 s
  local -a files=()
  shift
  for s in "$@"; do files+=("$(pkg "${s%%=*}" "${s#*=}")") || return 1; done
  publish "$r" "${files[@]}"
}
offer_extra() { # NAME=VERSION...: [extra] offers EXTRA, with these in place of the same names
  local s o
  local -a words=()
  for s in "${EXTRA[@]}"; do
    for o in "$@"; do [ "${o%%=*}" != "${s%%=*}" ] || continue 2; done
    words+=("$s")
  done
  offer extra "${words[@]}" "$@"
}
installed() { # NAME=VERSION...: pacman -U installs those packages
  local s
  local -a files=()
  for s in "$@"; do files+=("$(pkg "${s%%=*}" "${s#*=}")") || return 1; done
  pacman -U --noconfirm "${files[@]}" >"$W/u.log" 2>&1 || { cat "$W/u.log" >&2; return 1; }
}

# pacman.conf: the image's own [options], then the repositories a check names (conf), by default
# [core] and [extra].
awk '/^[[:space:]]*\[/ && $0 !~ /^\[options\]/ { exit } { print }' /etc/pacman.conf >"$W/options"
repo() { printf '[%s]\nSigLevel = Never\nServer = file://%s/repo/%s\n\n' "$1" "$W" "$1"; }
conf() { # [TEXT]: /etc/pacman.conf is [options], TEXT, [core] and [extra]
  { cat "$W/options"; printf '%s' "${1-}"; repo core; repo extra; } >/etc/pacman.conf
}
section() { printf '[%s]\nServer = %s\n\n' "$SECTION" "${1:-$SERVER}"; }

mkdir -p "$W/repo"
conf
offer core
offer_extra
stock=(kwin=6.8.4-1 plasma-workspace=6.8.4-1)
for n in $SEVEN; do stock+=("$n=0.9.1-1"); done
installed "${stock[@]}"
mkdir -p "$W/snap"
cp -a /etc/pacman.conf "$W/snap/pacman.conf"
cp -a "$GPGDIR" "$W/snap/gnupg"
cp -a /var/lib/pacman/local "$W/snap/local"

# Back to the starting system: stock kwin, the stock seven and plasma-workspace installed, the full
# repository published and nowhere configured, its key not in the keyring, and no file the set
# installs (the metapackage's record).
reset() {
  gpgconf --homedir "$GPGDIR" --kill all >/dev/null 2>&1 || true
  rm -rf -- "$GPGDIR" /var/lib/pacman/local /var/lib/plasma-fusion /var/cache/pacman/pkg/* \
    /var/lib/pacman/sync/* /var/lib/pacman/db.lck /usr/share/plasma-fusion \
    "$W/fail-add" "$W/fail-lsign" "$W/edit-conf-on-lsign" "$W/dump-scratch-conf"
  cp -a "$W/snap/gnupg" "$GPGDIR"
  cp -a "$W/snap/local" /var/lib/pacman/local
  cp -a "$W/snap/pacman.conf" /etc/pacman.conf
  : >/var/log/pacman.log
  : >"$SPY" && : >"$W/fake.log" && chmod 666 "$SPY" "$W/fake.log"
  offer core && offer_extra && publish "$SECTION" "${SET_FILES[@]}"
}
# The log starts empty for the installer's run: the checks' own pacman -U wrote into it.
fresh_log() { : >/var/log/pacman.log; }

# inst OUT ARGS...: install.sh as tester in the fake session; RC is its exit code, its output OUT.
# KEY and KEY_FP replace the disposable key and its fingerprint.
inst() {
  local out=$1
  shift
  RC=0
  runuser -u tester -- env -i HOME=/home/tester PATH="$W/bin:/usr/local/bin:/usr/bin" \
    XDG_CURRENT_DESKTOP=KDE XDG_SESSION_TYPE=wayland DBUS_SESSION_BUS_ADDRESS=unix:path=/dev/null \
    XDG_RUNTIME_DIR=/home/tester PLASMA_FUSION_DEV=1 PLASMA_FUSION_DEV_VERSION=0.9.1 \
    PLASMA_FUSION_DEV_SERIES=6.8 PLASMA_FUSION_DEV_FULL_ARCH=1 \
    PLASMA_FUSION_DEV_FULL_ARCH_REPO="$SECTION=$SERVER" \
    PLASMA_FUSION_DEV_ARCH_KEY="${KEY:-$W/key.asc}" PLASMA_FUSION_DEV_ARCH_KEY_FP="${KEY_FP:-$FP}" \
    "$SH" "$INSTALLER" "$@" >"$out" 2>&1 </dev/null || RC=$?
}
rc() { # CODE OUT: inst exited CODE
  [ "$RC" = "$1" ] && return 0
  fail "install.sh exited $RC, not $1"
  tail -n 25 "$2" | sed 's/^/    | /' >&2
  return 1
}
said() { # OUT TEXT...: the installer's output has each TEXT
  local o=$1 t
  shift
  for t in "$@"; do grep -qF -- "$t" "$o" || fail "the output lacks: $t"; done
}

# What a refusal must leave as it was: pacman.conf, the keyring, the local database (each entry's
# size and time: the scratch root links to it and must never write it), the system's sync
# databases, pacman's log and the restore record's directory.
state() {
  {
    echo "## pacman.conf"
    sha256sum /etc/pacman.conf
    echo "## keyring"
    (cd "$GPGDIR" && find . -type f ! -name 'S.*' ! -name random_seed ! -name '.#*' \
      -exec sha256sum {} + | LC_ALL=C sort -k 2)
    echo "## local database"
    find /var/lib/pacman/local -printf '%P %s %T@\n' | LC_ALL=C sort
    echo "## sync"
    ls -A /var/lib/pacman/sync
    echo "## pacman.log"
    cat /var/log/pacman.log
    echo "## /var/lib/plasma-fusion"
    ls -A /var/lib/plasma-fusion 2>/dev/null || true
  } >"$1"
}
unchanged() { # FILE: the system is as state wrote it in FILE
  state "$W/state.now"
  diff -u "$1" "$W/state.now" >&2 || fail "the system changed"
}
packages() { pacman -Q; find /var/lib/pacman/local -printf '%P %s %T@\n' | LC_ALL=C sort; }
no_record() { [ ! -e "$RECORD" ] || fail "a restore record exists: $(paste -sd' ' "$RECORD")"; }
no_key_added() { lacks "$SPY" '^--add'; }
field() { sed -n "s/^$1=//p" "$RECORD"; } # NAME: the record's NAME
first_repo() { pacman-conf --repo-list | head -n 1; }
key_signed() { # the repository key is in pacman's keyring with a local signature (class 10l...)
  gpg --homedir "$GPGDIR" --no-permission-warning --batch --with-colons --list-sigs "$FP" \
    2>/dev/null | awk -F: -v k="${FP: -16}" '$1 == "sig" && $5 != k && $11 ~ /l$/ { ok = 1 }
      END { exit !ok }' || fail "the key $FP has no local signature in pacman's keyring"
}
key_absent() {
  if gpg --homedir "$GPGDIR" --no-permission-warning --batch --list-keys "$FP" >/dev/null 2>&1; then
    fail "the key $FP is in pacman's keyring"
  fi
}
full_installed() { # kwin-fusion stands for kwin and the seven are the set's builds
  local n
  [ "$(pacman -Qq kwin 2>&1)" = kwin-fusion ] || fail "pacman -Qq kwin: $(pacman -Qq kwin 2>&1)"
  for n in $SEVEN plasma-fusion-full; do
    [ "$(pacman -Q "$n" 2>&1)" = "$n 0.9.1-157" ] || fail "pacman -Q $n: $(pacman -Q "$n" 2>&1)"
  done
}
complete_record() { # KEY SECTION: the record, whole, in its order, for a run that installed
  local keys
  [ -r "$RECORD" ] || { fail "no restore record"; return 1; }
  [[ $(head -n 1 "$RECORD") == '#'* ]] || fail "the record does not start with a # line"
  keys=$(sed -n '2,$s/=.*//p' "$RECORD" | paste -sd' ')
  [ "$keys" = "system kwin key section section_name key_fp pacman_conf_backup complete" ] ||
    fail "the record's fields: $keys"
  has "$RECORD" system=arch kwin=6.8.4-1 "key=$1" "section=$2" \
    "section_name=$SECTION" "key_fp=$FP" complete=1
  [ "$(tail -n 1 "$RECORD")" = complete=1 ] || fail "the record does not end with complete=1"
}
# undo OUT: the record is incomplete, and the output's two commands take the key and the section
# off again: run as printed, they leave pacman.conf and the keyring as they were.
undo() {
  local b
  [ -r "$RECORD" ] || { fail "no restore record"; return 1; }
  if grep -qx complete=1 "$RECORD"; then fail "the record says complete=1"; fi
  b=$(field pacman_conf_backup)
  [ -n "$b" ] && cmp -s "$b" "$W/snap/pacman.conf" ||
    fail "the backup '$b' is not the old pacman.conf"
  said "$1" "  sudo cp $b /etc/pacman.conf" "  sudo pacman-key --delete $FP"
  [ "$(first_repo)" = "$SECTION" ] || fail "the section did not stay: $(first_repo)"
  key_signed
  grep -E "^  sudo (cp $b /etc/pacman.conf|pacman-key --delete $FP)\$" "$1" |
    runuser -u tester -- sh -e >/dev/null 2>&1 || fail "the undo commands failed"
  cmp -s /etc/pacman.conf "$W/snap/pacman.conf" || fail "the undo left another pacman.conf"
  key_absent
}

# One transaction replaces stock kwin and the stock seven, while [extra] has a kwin upgrade.
check_installs_in_one_transaction() {
  reset || return 1
  inst "$W/o1" --full --yes
  rc 0 "$W/o1" || return 1
  [ "$(grep -c 'transaction started' /var/log/pacman.log)" = 1 ] ||
    fail "pacman.log: $(grep -c 'transaction started' /var/log/pacman.log) transactions, not 1"
  full_installed
  [ "$(first_repo)" = "$SECTION" ] || fail "the first repository is $(first_repo)"
  [ "$(pacman-conf -r "$SECTION" Server)" = "$SERVER" ] || fail "the section's Server is wrong"
  [ -z "$(pacman-conf -r "$SECTION" SigLevel)" ] || fail "the section has a SigLevel"
  awk -v s="[$SECTION]" '$0 == s { on = 1; next } /^\[/ { on = 0 } on && /SigLevel/ { bad = 1 }
    END { exit bad }' /etc/pacman.conf || fail "pacman.conf has a SigLevel line in the section"
  key_signed
  has "$SPY" "--add -" "--lsign-key $FP"
  complete_record added added
  cmp -s "$(field pacman_conf_backup)" "$W/snap/pacman.conf" ||
    fail "the backup is not the old pacman.conf"
  said "$W/o1" "$WARNING"
  has "$W/fake.log" "plasma-fusion update"
}

# Arch's Plasma a series ahead of the set, in a member the set holds by a conflict.
check_series_ahead_refuses() {
  reset && installed bluedevil=1:6.8.4-1 && offer_extra bluedevil=1:6.9.0-1 || return 1
  fresh_log
  state "$W/s2"
  inst "$W/o2" --full --yes
  rc 3 "$W/o2"
  said "$W/o2" "bluedevil 1:6.9.0-1" "Nothing was changed."
  unchanged "$W/s2"
  no_record
  no_key_added
}

# A system merely behind is upgraded by the same transaction.
check_behind_passes() {
  reset && installed plasma-workspace=6.8.3-1 || return 1
  fresh_log
  inst "$W/o3" --full --yes
  rc 0 "$W/o3" || return 1
  [ "$(pacman -Q plasma-workspace)" = "plasma-workspace 6.8.4-1" ] ||
    fail "pacman -Q plasma-workspace: $(pacman -Q plasma-workspace)"
  full_installed
  complete_record added added
}

# A dependency of the set that Arch only offers outside the series.
check_unsatisfied_refuses() {
  reset && offer_extra plasma-desktop=6.9.0-1 || return 1
  fresh_log
  state "$W/s4"
  inst "$W/o4" --full --yes
  rc 3 "$W/o4"
  said "$W/o4" "plasma-desktop" "series ahead" "wait for its release" "Nothing was changed."
  unchanged "$W/s4"
  no_record
  no_key_added
}

# A conflict print mode does not see: the pre-check passes, the transaction stops, no package
# changes, and the two commands that take the section and key off again are printed.
check_conflict_aborts_without_change() {
  reset && installed kwin-addon=1.0-1 && offer_extra kwin-addon=1.1-1 || return 1
  fresh_log
  packages >"$W/p5"
  inst "$W/o5" --full --yes
  rc 1 "$W/o5" || return 1
  packages | diff -u "$W/p5" - >&2 || fail "the packages changed"
  has "$SPY" "--add -"
  undo "$W/o5"
}

# A key whose fingerprint is not the pinned one, or a block with a second key, is never added; nor
# is any key to a keyring that has no key of its own to sign it with.
check_wrong_key_refuses() {
  reset || return 1
  state "$W/s6"
  KEY_FP=$OTHER_FP inst "$W/o6" --full --yes
  rc 3 "$W/o6"
  said "$W/o6" "$OTHER_FP"
  unchanged "$W/s6"
  no_record
  [ ! -s "$SPY" ] || fail "pacman-key ran: $(paste -sd';' "$SPY")"
  KEY=$W/two-keys.asc inst "$W/o6b" --full --yes
  rc 3 "$W/o6b"
  unchanged "$W/s6"
  [ ! -s "$SPY" ] || fail "pacman-key ran for the two keys: $(paste -sd';' "$SPY")"
  # A keyring without a key of its own (no pacman-key --init) could not sign the repository's.
  reset && rm -f "$GPGDIR"/private-keys-v1.d/* || return 1
  state "$W/s6c"
  inst "$W/o6c" --full --yes
  rc 3 "$W/o6c"
  said "$W/o6c" "pacman-key --init"
  unchanged "$W/s6c"
  no_record
  [ ! -s "$SPY" ] ||
    fail "pacman-key ran without a key of the keyring's own: $(paste -sd';' "$SPY")"
}

# Review Focus 1: the section goes directly before the first repository, past [options], a
# commented-out section and an Include; where no header of it is there to go before, nothing
# changes.
check_section_goes_before_core() {
  local head
  reset || return 1
  printf 'Server = file://%s/repo/mine\n' "$W" >"$W/mine.list"
  publish mine || return 1
  head=$'#[testing]\n#Include = /etc/pacman.d/mirrorlist\n\n'
  conf "${head}[mine]"$'\n'"Include = $W/mine.list"$'\n\n'
  cp /etc/pacman.conf "$W/before7"
  conf "$head$(section)"$'\n\n'"[mine]"$'\n'"Include = $W/mine.list"$'\n\n'
  cp /etc/pacman.conf "$W/want7"
  cp "$W/before7" /etc/pacman.conf
  inst "$W/o7" --full --yes
  rc 0 "$W/o7" || return 1
  diff -u "$W/want7" /etc/pacman.conf >&2 || fail "the section is not directly before [mine]"
  [ "$(pacman-conf --repo-list | paste -sd' ')" = "$SECTION mine core extra" ] ||
    fail "the repositories: $(pacman-conf --repo-list | paste -sd' ')"
  full_installed
  # A first repository that only an Include of [options] brings in has no header to go before.
  reset && publish mine || return 1
  printf '[mine]\nServer = file://%s/repo/mine\n' "$W" >"$W/mine.conf"
  { cat "$W/options"; printf 'Include = %s/mine.conf\n\n' "$W"; repo core; repo extra; } \
    >/etc/pacman.conf
  [ "$(first_repo)" = mine ] || { fail "the Include does not make [mine] first"; return 1; }
  state "$W/s7b"
  inst "$W/o7b" --full --yes
  rc 3 "$W/o7b"
  said "$W/o7b" "before [mine]" "Nothing was changed."
  unchanged "$W/s7b"
  no_record
}

# Review Focus 2: an identical section is kept; another Server, a duplicate section, a SigLevel
# line, or the section after the repositories it must come before, is refused with nothing changed.
check_existing_section() {
  reset || return 1
  conf "$(section)"$'\n\n'
  cp /etc/pacman.conf "$W/before8"
  inst "$W/o8" --full --yes
  rc 0 "$W/o8" || return 1
  cmp -s "$W/before8" /etc/pacman.conf || fail "an identical section was changed"
  complete_record added present
  [ -z "$(field pacman_conf_backup)" ] ||
    fail "present section created a backup: $(field pacman_conf_backup)"
  full_installed
  reset || return 1
  conf "$(section "file://$W/repo/elsewhere")"$'\n\n'
  state "$W/s8"
  inst "$W/o8b" --full --yes
  rc 3 "$W/o8b"
  said "$W/o8b" "file://$W/repo/elsewhere"
  unchanged "$W/s8"
  no_record
  reset || return 1
  { cat "$W/options"; repo core; repo extra; section; } >/etc/pacman.conf
  state "$W/s8c"
  inst "$W/o8c" --full --yes
  rc 3 "$W/o8c"
  said "$W/o8c" "[$SECTION]"
  unchanged "$W/s8c"
  no_record
  # Duplicate [$SECTION]: first identical, second later with another Server.
  reset || return 1
  { cat "$W/options"; section; repo core; repo extra; section "file://$W/repo/elsewhere"; } \
    >/etc/pacman.conf
  state "$W/s8d"
  inst "$W/o8d" --full --yes
  rc 3 "$W/o8d"
  said "$W/o8d" "[$SECTION]" "more than once" "Nothing was changed."
  unchanged "$W/s8d"
  no_record
  # Existing [$SECTION] first, but carrying a SigLevel line of its own.
  reset || return 1
  { cat "$W/options"; printf '[%s]\nSigLevel = Never\nServer = %s\n\n' "$SECTION" "$SERVER";
    repo core; repo extra; } >/etc/pacman.conf
  state "$W/s8e"
  inst "$W/o8e" --full --yes
  rc 3 "$W/o8e"
  said "$W/o8e" "SigLevel" "Nothing was changed."
  unchanged "$W/s8e"
  no_record
}

# Review Focus 3, as ruled (the plan's ledger): a first run is interrupted after it added the key
# and the section, before the transaction (another pacman holds the lock). A failing --lsign-key on
# rerun must keep the original backup path and undo commands; a succeeding rerun adds neither again
# and installs, keeping what the installer added and the first run's backup. A fresh run failing at
# --add must not suggest --delete; an interrupted rerun whose backup file vanished must not record a
# backup of the already-modified pacman.conf.
check_rerun_after_interruption() {
  local b1
  reset && touch /var/lib/pacman/db.lck || return 1
  inst "$W/o9" --full --yes
  rc 1 "$W/o9" || return 1
  [ "$(field key) $(field section)" = "added added" ] ||
    fail "the first run's record says key=$(field key) section=$(field section)"
  b1=$(field pacman_conf_backup)
  [ -n "$b1" ] || { fail "the first run's record names no backup"; return 1; }
  rm -f /var/lib/pacman/db.lck
  # Simulate --lsign-key failing on rerun: record backup and sudo cp undo must stay intact.
  : >"$W/fail-lsign"
  inst "$W/o9-lsign" --full --yes
  rm -f "$W/fail-lsign"
  rc 1 "$W/o9-lsign" || return 1
  [ "$(grep -c '^pacman_conf_backup=' "$RECORD")" = 1 ] ||
    fail "pacman_conf_backup appears $(grep -c '^pacman_conf_backup=' "$RECORD") times after lsign"
  [ "$(field pacman_conf_backup)" = "$b1" ] ||
    fail "lsign failure lost backup: got '$(field pacman_conf_backup)', expected '$b1'"
  said "$W/o9-lsign" "  sudo cp $b1 /etc/pacman.conf" "  sudo pacman-key --delete $FP"
  : >"$SPY"
  inst "$W/o9b" --full --yes
  rc 0 "$W/o9b" || return 1
  complete_record added added
  [ "$(grep -c '^pacman_conf_backup=' "$RECORD")" = 1 ] ||
    fail "pacman_conf_backup appears $(grep -c '^pacman_conf_backup=' "$RECORD") times"
  [ "$(field pacman_conf_backup)" = "$b1" ] ||
    fail "the record names the backup $(field pacman_conf_backup), not the first run's $b1"
  cmp -s "$b1" "$W/snap/pacman.conf" || fail "the first run's backup is not the old pacman.conf"
  no_key_added
  [ "$(grep -c "^\[$SECTION\]" /etc/pacman.conf)" = 1 ] || fail "the section is not there once"
  [ "$(gpg --homedir "$GPGDIR" --no-permission-warning --batch --with-colons --list-keys "$FP" \
    2>/dev/null | grep -c '^pub')" = 1 ] || fail "the key is not in pacman's keyring once"
  key_signed
  full_installed
  # Fresh run failing at pacman-key --add must not suggest pacman-key --delete.
  reset && : >"$W/fail-add" || return 1
  inst "$W/o9-addfail" --full --yes
  rm -f "$W/fail-add"
  rc 1 "$W/o9-addfail" || return 1
  lacks "$W/o9-addfail" "pacman-key --delete"
  # Interrupted rerun whose backup file was removed must not back up the already-modified file.
  reset && touch /var/lib/pacman/db.lck || return 1
  inst "$W/o9-nobak1" --full --yes
  rc 1 "$W/o9-nobak1" || return 1
  rm -f "$(field pacman_conf_backup)"
  inst "$W/o9-nobak2" --full --yes
  rc 1 "$W/o9-nobak2" || return 1
  [ "$(field section)" = added ] || fail "missing-backup rerun lost section=added"
  [ -z "$(field pacman_conf_backup)" ] ||
    fail "missing-backup rerun recorded fake backup: $(field pacman_conf_backup)"
  lacks "$W/o9-nobak2" '^  sudo cp .* /etc/pacman\.conf$'
  said "$W/o9-nobak2" "backup" "  sudo pacman-key --delete $FP"
}

# After the user runs the printed undo commands and edits /etc/pacman.conf, a rerun must create a
# fresh backup of the modified file rather than reusing the pre-undo backup.
check_rerun_after_undo() {
  local b1 b2
  reset && touch /var/lib/pacman/db.lck || return 1
  inst "$W/o13a" --full --yes
  rc 1 "$W/o13a" || return 1
  b1=$(field pacman_conf_backup)
  rm -f /var/lib/pacman/db.lck
  undo "$W/o13a" || return 1
  printf '\n# user edit after undo\n' >>/etc/pacman.conf
  cp /etc/pacman.conf "$W/after13.conf"
  inst "$W/o13b" --full --yes
  rc 0 "$W/o13b" || return 1
  complete_record added added
  b2=$(field pacman_conf_backup)
  [ -n "$b2" ] && [ "$b2" != "$b1" ] ||
    fail "rerun after undo reused backup '$b2' (old '$b1')"
  cmp -s "$b2" "$W/after13.conf" || fail "new backup '$b2' does not match modified pacman.conf"
  grep -qF '# user edit after undo' /etc/pacman.conf ||
    fail "user edit after undo was lost from /etc/pacman.conf"
  full_installed
}

# The control: where pacman had the key before any installer run, the record says key=present.
# A leftover complete=1 Arch record on a system without full packages (e.g. interrupted Stage 2
# Step 5 cleanup) must refuse --full with exit 3 so pending cleanup finishes first without
# overwriting installer ownership of the repository section or signing key.
check_present_key_recorded_present() {
  reset && /usr/bin/pacman-key --add "$W/key.asc" >/dev/null 2>&1 || return 1
  inst "$W/o12-fresh" --full --yes
  rc 0 "$W/o12-fresh" || return 1
  complete_record present added
  cmp -s "$(field pacman_conf_backup)" "$W/snap/pacman.conf" ||
    fail "fresh: the backup is not the old pacman.conf"
  no_key_added
  has "$SPY" "--lsign-key $FP"
  key_signed
  full_installed

  reset && /usr/bin/pacman-key --add "$W/key.asc" >/dev/null 2>&1 || return 1
  mkdir -p /var/lib/plasma-fusion
  printf '%s\n' '# an old run' system=arch kwin=6.8.4-1 key=added section=added \
    "section_name=$SECTION" "key_fp=$FP" \
    pacman_conf_backup=/var/lib/plasma-fusion/pacman.conf.old complete=1 >"$RECORD"
  cp "$RECORD" "$W/rec12"
  fresh_log
  state "$W/s12-rec"
  inst "$W/o12-after-complete-record" --full --yes
  rc 3 "$W/o12-after-complete-record" || return 1
  said "$W/o12-after-complete-record" "--full-restore" "uninstall" "Nothing was changed."
  unchanged "$W/s12-rec"
  cmp -s "$RECORD" "$W/rec12" || fail "after-complete-record: full-restore.txt was modified"
  [ ! -s "$SPY" ] || fail "after-complete-record: pacman-key was called: $(cat "$SPY")"
}

# Review Focus 4: the user's testing repository is judged, as their next -Syu uses it.
check_testing_repos_are_judged() {
  reset && installed plasma-nm=6.8.4-1 && offer extra-testing plasma-nm=6.9.0-1 || return 1
  { cat "$W/options"; repo core; repo extra-testing; repo extra; } >/etc/pacman.conf
  fresh_log
  state "$W/s10"
  inst "$W/o10" --full --yes
  rc 3 "$W/o10"
  said "$W/o10" "plasma-nm 6.9.0-1" "Nothing was changed."
  unchanged "$W/s10"
  no_record
}

# Review Focus 5: another pacman holds the lock. The pre-check uses its own database directory
# and passes; the transaction cannot start and no package changes.
check_locked_database_reports() {
  reset && touch /var/lib/pacman/db.lck || return 1
  packages >"$W/p11"
  inst "$W/o11" --full --yes
  rc 1 "$W/o11" || return 1
  [ -e /var/lib/pacman/db.lck ] || fail "the installer removed pacman's lock"
  packages | diff -u "$W/p11" - >&2 || fail "the packages changed"
  rm -f /var/lib/pacman/db.lck
  undo "$W/o11"
}

# Concurrent /etc/pacman.conf edit during pacman-key: rechecked before backup/write, so the user's
# edit is never overwritten and undo removes only the key that was added.
check_concurrent_conf_edit_during_key() {
  reset && : >"$W/edit-conf-on-lsign" || return 1
  packages >"$W/p14"
  inst "$W/o14" --full --yes
  rm -f "$W/edit-conf-on-lsign"
  rc 1 "$W/o14" || return 1
  said "$W/o14" "changed while the repository key was added" "  sudo pacman-key --delete $FP"
  lacks "$W/o14" '^  sudo cp .* /etc/pacman\.conf$'
  grep -qF '# concurrent edit during lsign' /etc/pacman.conf ||
    fail "concurrent /etc/pacman.conf edit was overwritten"
  ! grep -q "^\[$SECTION\]" /etc/pacman.conf || fail "section was written despite concurrent edit"
  packages | diff -u "$W/p14" - >&2 || fail "packages changed after concurrent edit abort"
  [ -f "$RECORD" ] && ! grep -qx complete=1 "$RECORD" || fail "record must stay incomplete"
  [ -z "$(field pacman_conf_backup)" ] || fail "unexpected backup recorded after concurrent edit"
  key_signed
  grep -x "  sudo pacman-key --delete $FP" "$W/o14" |
    runuser -u tester -- sh -e >/dev/null 2>&1 || fail "printed key undo failed"
  key_absent
  grep -qF '# concurrent edit during lsign' /etc/pacman.conf ||
    fail "concurrent edit was lost during key undo"
}

# DisableDownloadTimeout is preserved in scratch.conf when enabled, and omitted when absent.
check_scratch_preserves_download_timeout() {
  reset && : >"$W/dump-scratch-conf" || return 1
  rm -f "$W/scratch.conf.seen"
  { cat "$W/options"; printf 'DisableDownloadTimeout\n'; repo core; repo extra; } >/etc/pacman.conf
  inst "$W/o15a" --full --yes
  rm -f "$W/dump-scratch-conf"
  rc 0 "$W/o15a" || return 1
  [ -f "$W/scratch.conf.seen" ] || fail "scratch.conf was not captured"
  grep -qx DisableDownloadTimeout "$W/scratch.conf.seen" ||
    fail "DisableDownloadTimeout missing from scratch.conf"
  reset && : >"$W/dump-scratch-conf" || return 1
  rm -f "$W/scratch.conf.seen"
  inst "$W/o15b" --full --yes
  rm -f "$W/dump-scratch-conf"
  rc 0 "$W/o15b" || return 1
  [ -f "$W/scratch.conf.seen" ] || fail "scratch.conf was not captured (absent control)"
  ! grep -qx DisableDownloadTimeout "$W/scratch.conf.seen" ||
    fail "DisableDownloadTimeout set in scratch.conf when absent from pacman.conf"
}

# A malformed repository set whose kwin-fusion pkgrel is below the full-set range (< 101) fails
# post-transaction verification and never marks complete=1.
check_nonfull_kwin_fusion_rejected() {
  local d n f
  local -a bdeps=() bfiles=()
  reset || return 1
  d=$W/badset-$SH
  rm -rf "$d" && mkdir -p "$d"
  mkpkg "$d" kwin-fusion 6.8.4.pf1-1 x86_64 "provides = kwin=6.8.4" "conflict = kwin" \
    "replaces = kwin"
  for n in $SEVEN; do cp -- "$W/set/$n-0.9.1-157-any.pkg.tar.zst" "$d/"; done
  bdeps=("depend = kwin-fusion=6.8.4.pf1-1")
  for n in $SEVEN; do bdeps+=("depend = $n=0.9.1-157"); done
  for n in plasma-desktop plasma-workspace; do
    bdeps+=("depend = $n>=6.8.0" "depend = $n<6.8.80")
  done
  MKPKG_TREE=$W/tree mkpkg "$d" plasma-fusion-full 0.9.1-157 any "${bdeps[@]}" \
    "conflict = bluedevil>=1:6.8.80" "conflict = plasma-nm>=6.8.80" "conflict = plasma-pa>=6.8.80"
  for f in "$d"/*.pkg.tar.zst; do gpg --batch --detach-sign -u "$FP" "$f"; done
  bfiles=("$d"/*)
  publish "$SECTION" "${bfiles[@]}" || return 1
  inst "$W/o16" --full --yes
  rc 1 "$W/o16" || return 1
  said "$W/o16" "not a full-set build"
  [ -f "$RECORD" ] && ! grep -qx complete=1 "$RECORD" ||
    fail "malformed kwin-fusion set must not mark complete=1"
}

CHECKS=(check_installs_in_one_transaction check_series_ahead_refuses check_behind_passes
  check_unsatisfied_refuses check_conflict_aborts_without_change check_wrong_key_refuses
  check_section_goes_before_core check_existing_section check_rerun_after_interruption
  check_rerun_after_undo check_present_key_recorded_present check_testing_repos_are_judged
  check_locked_database_reports check_concurrent_conf_edit_during_key
  check_scratch_preserves_download_timeout check_nonfull_kwin_fusion_rejected)
for SH in dash sh; do
  for c in "${CHECKS[@]}"; do
    BAD=0
    "$c" || BAD=1
    if [ "$BAD" = 0 ]; then
      echo "PASS $c ($SH)"
    else
      FAILED+=("$c ($SH)")
      echo "FAIL $c ($SH)"
    fi
  done
done
if [ "${#FAILED[@]}" != 0 ]; then
  echo "arch-full-install: ${#FAILED[@]} failed: ${FAILED[*]}" >&2
  exit 1
fi
echo "arch-full-install: ok (${#CHECKS[@]} checks under dash and sh)"
