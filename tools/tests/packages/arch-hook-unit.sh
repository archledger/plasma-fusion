#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The Arch package's pacman hook (packaging/arch/plasma-fusion-rebuild.hook and its script
# plasma-fusion-rebuild) against fake built-against records and a fake pacman: which upgrades
# trigger it and which parts it names. Needs no pacman; runs the script with every POSIX shell
# found among sh, dash and busybox sh, its test root given as the argument the hook's Exec line
# never passes. arch.sh runs the installed script against a real pacman.
#
#   tools/tests/packages/arch-hook-unit.sh BASE
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
BASE=$(realpath -m -- "${1:?scratch directory}")
HOOK=$ROOT/packaging/arch/plasma-fusion-rebuild.hook
SCRIPT=$ROOT/packaging/arch/plasma-fusion-rebuild
rm -rf "${BASE:?}" && mkdir -p "$BASE/bin" "$BASE/root/usr/share/plasma-fusion/built-against" \
  "$BASE/matching/usr/share/plasma-fusion/built-against"
REC=$BASE/root/usr/share/plasma-fusion/built-against
# Records that match every upgraded version of the "everything upgraded" case.
printf 'kdecoration=6.8.5\nqt=6.11.3\n' >"$BASE/matching/usr/share/plasma-fusion/built-against/decoration"
printf 'kwin=6.8.5\n' >"$BASE/matching/usr/share/plasma-fusion/built-against/navigation"
printf 'kf=6.33.0\nqt=6.11.3\n' >"$BASE/matching/usr/share/plasma-fusion/built-against/style"

PASS=0 FAIL=0
check() { # DESCRIPTION COMMAND...
  local d=$1
  shift
  if "$@"; then PASS=$((PASS + 1)); echo "PASS $d"; else FAIL=$((FAIL + 1)); echo "FAIL $d"; fi
}

# pacman -Q NAME: "name epoch:version-pkgrel" from ./versions; exit 1 when it is not installed.
cat >"$BASE/bin/pacman" <<'EOF'
#!/bin/sh
[ "$1" = -Q ] || exit 2
line=$(grep -m1 "^$2 " "$(dirname "$0")/versions") || {
  echo "error: package '$2' was not found" >&2
  exit 1
}
echo "$line"
EOF
chmod +x "$BASE/bin/pacman"
# Only the tools the hook and the fake pacman run: no vercmp, which the hook does not need.
mkdir -p "$BASE/bin-novercmp"
cp "$BASE/bin/pacman" "$BASE/bin-novercmp/"
ln -s "$BASE/bin/versions" "$BASE/bin-novercmp/versions"
for t in awk sed head grep dirname; do ln -s "$(command -v "$t")" "$BASE/bin-novercmp/$t"; done
versions() { # KWIN KDECORATION QT KCONFIG
  printf '%s\n' "kwin 1:$1-2" "kdecoration $2-1" "qt6-base $3-1" "kconfig $4-1" \
    >"$BASE/bin/versions"
}
records() { # what CMake writes: decoration checks kdecoration and qt, navigation checks kwin only
  printf 'kdecoration=6.8.4\nqt=6.11.2\n' >"$REC/decoration"
  printf 'kwin=6.8.4\nqt=6.11.2\n' >"$REC/navigation"
  printf 'kf=6.32.0\nqt=6.11.2\n' >"$REC/style"
}

# The triggers: an upgrade of any package a part is built against.
for t in kwin kdecoration qt6-base kconfig; do
  check "hook: runs after a $t upgrade" grep -qx "Target = $t" "$HOOK"
done
check "hook: on upgrades only" grep -qx 'Operation = Upgrade' "$HOOK"
check "hook: runs the script without an argument" \
  grep -qx 'Exec = /usr/share/libalpm/scripts/plasma-fusion-rebuild' "$HOOK"

# Absolute paths: one run has a PATH without the shells.
shells=("$(command -v sh)")
command -v dash >/dev/null && shells+=("$(command -v dash)")
command -v busybox >/dev/null && shells+=("$(command -v busybox) sh")
for shell in "${shells[@]}"; do
  run() { # the script's output; its exit status must be 0
    local out rc=0
    # shellcheck disable=SC2086 # "busybox sh" is two words
    out=$(PATH="$BASE/bin:$PATH" $shell "$SCRIPT" "$BASE/root") || rc=$?
    [ "$rc" = 0 ] || out="exit $rc"
    printf '%s' "$out"
  }
  records
  versions 6.8.4 6.8.4 6.11.2 6.32.0
  check "$shell: nothing to rebuild: silent" [ -z "$(run)" ]

  versions 6.8.5 6.8.4 6.11.2 6.32.0
  out=$(run)
  check "$shell: kwin upgrade: names the navigation effect" \
    grep -qx 'plasma-fusion-navigation was built against kwin 6.8.4, 6.8.5 is installed:' <<<"$out"
  check "$shell: kwin upgrade: nothing else" [ "$(grep -c 'was built against' <<<"$out")" = 1 ]
  # The part's own package: an AUR helper may install only the split packages it is given.
  check "$shell: kwin upgrade: rebuild the navigation package" grep -qF \
    'rebuild it (for example yay -S --rebuild plasma-fusion-navigation)' <<<"$out"

  versions 6.8.4 6.8.5 6.11.2 6.32.0
  out=$(run)
  check "$shell: kdecoration upgrade: names the window decoration" \
    grep -qx 'plasma-fusion-decoration was built against kdecoration 6.8.4, 6.8.5 is installed:' <<<"$out"
  check "$shell: kdecoration upgrade: nothing else" [ "$(grep -c 'was built against' <<<"$out")" = 1 ]
  check "$shell: kdecoration upgrade: rebuild the decoration package" grep -qF \
    'rebuild it (for example yay -S --rebuild plasma-fusion-decoration); until then the' <<<"$out"
  check "$shell: kdecoration upgrade: what the login check does meanwhile" grep -qx \
    '  Plasma Fusion login check uses the Aurorae (or Breeze) title bars' <<<"$out"

  versions 6.8.5 6.8.5 6.11.2 6.32.0
  out=$(run)
  check "$shell: kwin and kdecoration: rebuild the navigation package" grep -qxF \
    '  rebuild it (for example yay -S --rebuild plasma-fusion-navigation)' <<<"$out"
  check "$shell: kwin and kdecoration: rebuild the decoration package" grep -qF \
    'rebuild it (for example yay -S --rebuild plasma-fusion-decoration)' <<<"$out"
  check "$shell: kwin and kdecoration: decoration notes login check fallback" grep -qx \
    '  Plasma Fusion login check uses the Aurorae (or Breeze) title bars' <<<"$out"
  check "$shell: kwin and kdecoration: no claim that the login check holds both off" \
    [ "${out#*keeps the parts}" = "$out" ]

  versions 6.8.4 6.8.4 6.11.3 6.32.0
  out=$(run)
  check "$shell: Qt upgrade: names the window decoration" \
    grep -qx 'plasma-fusion-decoration was built against qt6-base 6.11.2, 6.11.3 is installed:' <<<"$out"
  check "$shell: Qt upgrade: rebuild the decoration package" grep -qF \
    'rebuild it (for example yay -S --rebuild plasma-fusion-decoration); until then the' <<<"$out"
  check "$shell: Qt upgrade: what the login check does for decoration meanwhile" \
    grep -qx '  Plasma Fusion login check uses the Aurorae (or Breeze) title bars' <<<"$out"
  check "$shell: Qt upgrade: names the widget style" \
    grep -qx 'plasma-fusion-style was built against qt6-base 6.11.2, 6.11.3 is installed:' <<<"$out"
  check "$shell: Qt upgrade: the rebuild of the style's package, as the login notice names it" \
    grep -qF 'rebuild it (for example yay -S --rebuild plasma-fusion-style)' <<<"$out"
  check "$shell: Qt upgrade: what the login check does meanwhile" \
    grep -qx '  Plasma Fusion login check keeps the widget style on Breeze' <<<"$out"
  check "$shell: Qt upgrade: decoration and style named, navigation not named" \
    [ "$(grep -c 'was built against' <<<"$out")" = 2 ]
  check "$shell: Qt upgrade: navigation not named" [ "${out#*plasma-fusion-navigation}" = "$out" ]

  # Both kdecoration and qt6-base upgraded together: decoration is named only once.
  versions 6.8.4 6.8.5 6.11.3 6.32.0
  out=$(run)
  check "$shell: kdecoration and Qt upgrade: decoration named once" \
    [ "$(grep -c '^plasma-fusion-decoration ' <<<"$out")" = 1 ]

  # Non-plain kdecoration or Qt snapshot: login check needs plain releases, no decoration rebuild.
  versions 6.8.4 6.8.5.r12.gabc123 6.11.2 6.32.0
  out=$(run)
  check "$shell: kdecoration snapshot: names decoration" grep -qx \
    'plasma-fusion-decoration was built against kdecoration 6.8.4, 6.8.5.r12.gabc123 is installed:' \
    <<<"$out"
  check "$shell: kdecoration snapshot: login check needs plain releases" grep -qF \
    'the login check accepts only plain release numbers for KDecoration and Qt' <<<"$out"
  check "$shell: kdecoration snapshot: no rebuild advice" [ "${out#*rebuild}" = "$out" ]
  versions 6.8.4 6.8.5 6.11.3.r12.gabc123 6.32.0
  out=$(run)
  check "$shell: Qt snapshot with kdecoration upgrade: decoration needs plain releases" grep -qF \
    'the login check accepts only plain release numbers for KDecoration and Qt' <<<"$out"
  check "$shell: Qt snapshot with kdecoration upgrade: no rebuild advice" \
    [ "${out#*rebuild}" = "$out" ]
  printf 'kdecoration=6.8.4\nqt=6.11.2.r12.gabc\n' >"$REC/decoration"
  versions 6.8.4 6.8.5 6.11.2.r12.gabc 6.32.0
  out=$(run)
  check "$shell: kdecoration upgrade with matching Qt snapshot: needs plain releases" grep -qF \
    'the login check accepts only plain release numbers for KDecoration and Qt' <<<"$out"
  check "$shell: matching Qt snapshot: no decoration rebuild" [ "${out#*rebuild}" = "$out" ]
  records

  # KDE Frameworks keep binary compatibility within a major version (#300): a newer KConfig runs
  # the style; an older one, or another major version, does not.
  versions 6.8.4 6.8.4 6.11.2 6.33.0
  check "$shell: KConfig upgrade (6.32.0 -> 6.33.0): silent" [ -z "$(run)" ]

  versions 6.8.4 6.8.4 6.11.2 6.31.0
  out=$(run)
  check "$shell: older KConfig: names the widget style" grep -qx \
    'plasma-fusion-style was built against kconfig 6.32.0, 6.31.0 is installed:' <<<"$out"
  check "$shell: older KConfig: the login notice's KDE Frameworks release, or a rebuild" \
    grep -qx '  update the system to KDE Frameworks 6.32.0 or later, or rebuild it' <<<"$out"
  check "$shell: older KConfig: names the style's own package" \
    grep -qF '(for example yay -S --rebuild plasma-fusion-style)' <<<"$out"

  # The login check's rule (kf_at_least) exactly: numbers, a missing part is 0, only plain dotted
  # numbers. 06 is the same major as 6; 6.32 is 6.32.0; a VCS version is not one the login check
  # takes, so the style is named; so is a lower major version.
  printf 'kf=06.32.0\nqt=6.11.2\n' >"$REC/style"
  check "$shell: older KConfig, leading zero in the record's major: an update still" \
    grep -qx '  update the system to KDE Frameworks 06.32.0 or later, or rebuild it' <<<"$(run)"
  records
  versions 6.8.4 6.8.4 6.11.2 6.32
  check "$shell: KConfig 6.32 for a 6.32.0 build: silent" [ -z "$(run)" ]
  versions 6.8.4 6.8.4 6.11.2 000000000000000000000006.032
  check "$shell: leading zeros are decimal and do not limit the range" [ -z "$(run)" ]
  printf 'kf=08.09.0\nqt=6.11.2\n' >"$REC/style"
  versions 6.8.4 6.8.4 6.11.2 08.09.0
  check "$shell: leading zeros 08/09 are decimal, not octal" [ -z "$(run)" ]
  records
  versions 6.8.4 6.8.4 6.11.2 6.9223372036854775807
  check "$shell: largest signed 64-bit component: silent" [ -z "$(run)" ]

  # An out-of-range part used to fail both comparisons, counting as equal.
  for kf in 6.9223372036854775808 18446744073709551622.32 6.33.9223372036854775808; do
    versions 6.8.4 6.8.4 6.11.2 "$kf"
    out=$(run 2>"$BASE/kf.err")
    check "$shell: $kf: no shell diagnostics" [ ! -s "$BASE/kf.err" ]
    check "$shell: $kf: out-of-range KConfig holds the style" grep -qF 'out of range' <<<"$out"
    check "$shell: $kf: no rebuild advice" [ "${out#*rebuild}" = "$out" ]
  done
  printf 'kf=6.9223372036854775808\nqt=6.11.2\n' >"$REC/style"
  versions 6.8.4 6.8.4 6.11.2 6.32.0
  out=$(run 2>"$BASE/kf.err")
  check "$shell: oversized build: no shell diagnostics" [ ! -s "$BASE/kf.err" ]
  check "$shell: oversized build: not taken as 6.32" grep -qF 'out of range' <<<"$out"
  versions 6.8.4 6.8.4 6.11.2 6.9223372036854775808
  check "$shell: identical oversized versions still cannot be checked" \
    grep -qF 'out of range' <<<"$(run)"
  records
  versions 6.8.4 6.8.4 6.11.2 6.34.0.r12.gabc123
  out=$(run)
  check "$shell: a KConfig version that is not a plain number: names the style" grep -qx \
    'plasma-fusion-style was built against kconfig 6.32.0, 6.34.0.r12.gabc123 is installed:' \
    <<<"$out"
  check "$shell: KConfig snapshot: the login check needs plain releases" grep -qF \
    'the login check accepts only plain release numbers' <<<"$out"
  check "$shell: KConfig snapshot: no rebuild advice" [ "${out#*rebuild}" = "$out" ]
  versions 6.8.4 6.8.4 6.11.3.r12.gabc123 6.31.0
  out=$(run)
  check "$shell: Qt snapshot: the login check needs plain releases" grep -qF \
    'the login check accepts only plain release numbers' <<<"$out"
  check "$shell: Qt snapshot: no rebuild even with an older KConfig" [ "${out#*rebuild}" = "$out" ]

  # A matching snapshot does not trigger the notice, but still prevents a useful rebuild
  # when the other dependency changes (style in isolation).
  rm -f "$REC/decoration"
  printf 'kf=6.34.0.r12.gabc\nqt=6.11.2\n' >"$REC/style"
  versions 6.8.4 6.8.4 6.11.2 6.34.0.r12.gabc
  check "$shell: identical KConfig snapshot alone: silent" [ -z "$(run)" ]
  versions 6.8.4 6.8.4 6.11.3 6.34.0.r12.gabc
  out=$(run)
  check "$shell: Qt upgrade with a matching KConfig snapshot needs plain releases" \
    grep -qF 'the login check accepts only plain release numbers' <<<"$out"
  check "$shell: matching KConfig snapshot: no Qt rebuild" [ "${out#*rebuild}" = "$out" ]
  printf 'kf=6.32.0\nqt=6.11.2.r12.gabc\n' >"$REC/style"
  versions 6.8.4 6.8.4 6.11.2.r12.gabc 6.32.0
  check "$shell: identical Qt snapshot alone: silent" [ -z "$(run)" ]
  versions 6.8.4 6.8.4 6.11.2.r12.gabc 6.33.0
  check "$shell: compatible KConfig upgrade with a matching Qt snapshot: silent" [ -z "$(run)" ]
  versions 6.8.4 6.8.4 6.11.2.r12.gabc 6.31.0
  out=$(run)
  check "$shell: older KConfig with a matching Qt snapshot needs plain releases" \
    grep -qF 'the login check accepts only plain release numbers' <<<"$out"
  check "$shell: matching Qt snapshot: no KConfig rebuild" [ "${out#*rebuild}" = "$out" ]

  # A mismatch in one dependency is not enough to give advice without the other.
  printf 'qt=6.11.2\n' >"$REC/style"
  printf 'qt6-base 6.11.3-1\n' >"$BASE/bin/versions"
  check "$shell: Qt upgrade, both KConfig versions missing: silent" [ -z "$(run)" ]
  versions 6.8.4 6.8.4 6.11.3 6.32.0
  check "$shell: Qt upgrade, no recorded KConfig: silent" [ -z "$(run)" ]
  records
  rm -f "$REC/decoration"
  printf 'qt6-base 6.11.3-1\n' >"$BASE/bin/versions"
  check "$shell: Qt upgrade, no installed KConfig: silent" [ -z "$(run)" ]
  printf 'kconfig 6.32.0-1\n' >>"$BASE/bin/versions"
  check "$shell: complete versions restore the Qt rebuild advice" \
    grep -qF 'yay -S --rebuild plasma-fusion-style' <<<"$(run)"

  printf 'kf=6.32.0\n' >"$REC/style"
  printf 'kconfig 6.31.0-1\n' >"$BASE/bin/versions"
  check "$shell: older KConfig, both Qt versions missing: silent" [ -z "$(run)" ]
  versions 6.8.4 6.8.4 6.11.2 6.31.0
  check "$shell: older KConfig, no recorded Qt: silent" [ -z "$(run)" ]
  : >"$REC/style"
  check "$shell: both style record fields missing: silent" [ -z "$(run)" ]
  records
  printf '%s\n' 'kwin 1:6.8.4-2' 'kdecoration 6.8.4-1' >"$BASE/bin/versions"
  check "$shell: both installed style versions missing: silent" [ -z "$(run)" ]
  printf 'kconfig 6.31.0-1\n' >"$BASE/bin/versions"
  check "$shell: older KConfig, no installed Qt: silent" [ -z "$(run)" ]
  printf '%s\n' 'kwin 1:6.8.5-2' 'kdecoration 6.8.5-1' >>"$BASE/bin/versions"
  out=$(run)
  check "$shell: incomplete style inputs: decoration still named" \
    grep -q '^plasma-fusion-decoration was built against' <<<"$out"
  check "$shell: incomplete style inputs: navigation still named" \
    grep -q '^plasma-fusion-navigation was built against' <<<"$out"
  check "$shell: incomplete style inputs: no style notice" [ "${out#*plasma-fusion-style}" = "$out" ]

  versions 6.8.4 6.8.4 6.11.2 5.116.0
  check "$shell: KConfig 5: names the widget style" grep -qx \
    'plasma-fusion-style was built against kconfig 6.32.0, 5.116.0 is installed:' <<<"$(run)"

  versions 6.8.4 6.8.4 6.11.2 7.0.0
  out=$(run)
  check "$shell: KConfig 7: names the widget style" grep -qx \
    'plasma-fusion-style was built against kconfig 6.32.0, 7.0.0 is installed:' <<<"$out"
  check "$shell: KConfig 7: names the required series" \
    grep -qF 'KDE Frameworks 6.32.0 or a later 6.x release' <<<"$out"
  check "$shell: KConfig 7: no rebuild advice" [ "${out#*rebuild}" = "$out" ]
  for kf in 5.116.0 7.0.0 6.34.0.r12.gabc123; do
    versions 6.8.4 6.8.4 6.11.3 "$kf"
    out=$(run)
    style_out=$(awk '/^plasma-fusion-style / { on = 1 } on { print }' <<<"$out")
    check "$shell: a Qt upgrade cannot hide KConfig $kf" grep -qF "kconfig 6.32.0, $kf" <<<"$style_out"
    check "$shell: no style rebuild for Qt with KConfig $kf" [ "${style_out#*rebuild}" = "$style_out" ]
    check "$shell: decoration still rebuilt for Qt with KConfig $kf" \
      grep -qF 'yay -S --rebuild plasma-fusion-decoration' <<<"$out"
  done

  versions 6.8.4 6.8.4 6.11.3 6.31.0
  out=$(run)
  check "$shell: Qt upgrade and older KConfig: the style named once" \
    [ "$(grep -c '^plasma-fusion-style ' <<<"$out")" = 1 ]

  # The hook compares versions itself: without vercmp an older KConfig and a Qt upgrade are named.
  versions 6.8.4 6.8.4 6.11.2 6.31.0
  # shellcheck disable=SC2086 # "busybox sh" is two words
  check "$shell: no vercmp: an older KConfig is still named" grep -qx \
    'plasma-fusion-style was built against kconfig 6.32.0, 6.31.0 is installed:' \
    <<<"$(PATH="$BASE/bin-novercmp" $shell "$SCRIPT" "$BASE/root")"
  versions 6.8.4 6.8.4 6.11.3 6.32.0
  # shellcheck disable=SC2086
  check "$shell: no vercmp: a Qt upgrade still names the style" grep -qx \
    'plasma-fusion-style was built against qt6-base 6.11.2, 6.11.3 is installed:' \
    <<<"$(PATH="$BASE/bin-novercmp" $shell "$SCRIPT" "$BASE/root")"

  versions 6.8.5 6.8.5 6.11.3 6.33.0
  out=$(run)
  check "$shell: everything upgraded: three parts, each once" \
    [ "$(grep -c 'was built against' <<<"$out")" = 3 ]
  check "$shell: everything upgraded: rebuild the decoration package" grep -qF \
    'rebuild it (for example yay -S --rebuild plasma-fusion-decoration)' <<<"$out"
  # pacman's environment does not move the records: only the argument does.
  check "$shell: PF_REBUILD_ROOT in the environment is ignored" [ -z "$(PF_REBUILD_ROOT=$BASE/root \
    PATH="$BASE/bin:$PATH" $shell "$SCRIPT" "$BASE/matching")" ]

  rm -f "$REC/style"
  versions 6.8.4 6.8.4 6.11.3 6.33.0
  out=$(run)
  check "$shell: no style installed: no style notice" [ "${out#*plasma-fusion-style}" = "$out" ]
  check "$shell: no style installed: Qt upgrade still names decoration" \
    grep -q '^plasma-fusion-decoration was built against qt6-base 6.11.2, 6.11.3 is installed:' <<<"$out"
  rm -f "$REC/decoration"
  check "$shell: neither style nor decoration installed: silent" [ -z "$(run)" ]
  : >"$BASE/bin/versions"
  records
  check "$shell: pacman knows none of them: silent" [ -z "$(run)" ]
done

echo "arch-hook-unit: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
