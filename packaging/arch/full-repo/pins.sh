#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck source-path=SCRIPTDIR
#
# The pins of one full-profile set on Arch, read from the set's recipes (their .SRCINFO) and the
# build root's sync databases: the repositories pacman.conf enables for the set's target, through
# pacman -Si and pacman -Sgq, so no Plasma needs to be installed. Prints them on stdout as the
# manifest's two keys, {"pins": {...}, "built_against": {...}} (docs/parts/system.md):
#
#   qt, qt_modules         qt6-base's version, and every qt6-* that kwin-fusion or a compiled
#                          Plasma Fusion package depends on, plus qt6-base: pinned at exactly qt
#   plasma, bounds         plasma-workspace's version and its series (rules.sh, pf_bounds)
#   plasma_group           every member of Arch's plasma group, with its version
#   plasma_deps            kwin-fusion's depends in the group, without kwin: kwin-fusion bounds them
#   plasma_watched         the login check's packages (--gate), without kwin and the Qt modules
#   plasma_held_depends    the members that kwin-fusion or a Plasma Fusion package depends on, and
#                          the watched ones: the metapackage bounds them
#   plasma_held_conflicts  every other member but kwin, which kwin-fusion holds: the metapackage
#                          keeps them in the series with a conflict
#   epoch                  each member's epoch, where it has one (its bounds carry it)
#   so                     for each compiled package, the sonames its depends provide (libX.so)
#   built_against          the version of each Qt module and each held dependency
#
# Versions are upstream versions: the epoch kept, the pkgrel dropped. It exits 2 when the set
# cannot be held: no plasma group, a member outside plasma-workspace's series (judged without its
# epoch), a Qt module at another version than qt6-base, or a login check that watches a package
# outside the group.
#
#   pins.sh --kwin-pkgbuild FILE --pf-pkgbuild FILE --gate FILE
#
# --gate is the login check (tools/device/gate/plasma-fusion-gate.sh) of the Plasma Fusion source
# being built, the one that will run on the machine. Its one DB_PACKAGES[pacman]="…" line is read
# as text, never sourced or run.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=rules.sh
. "$HERE/rules.sh"
# shellcheck source=run-makepkg.sh
. "$HERE/run-makepkg.sh"
# shellcheck source=recipe-read.sh
. "$HERE/recipe-read.sh"

die() { echo "pins.sh: $*" >&2; exit 2; }
NAME_RE='^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$'
VERSION_RE='^([0-9]+:)?[A-Za-z0-9._+~]+$'
USAGE='usage: pins.sh --kwin-pkgbuild FILE --pf-pkgbuild FILE --gate FILE'
# words WORD...: each non-empty word once, one per line, in C order (every list written is).
words() { if [ $# -gt 0 ]; then printf '%s\n' "$@" | LC_ALL=C sort -u | sed '/^$/d'; fi; }

declare -A arg=()
while [ $# -ge 2 ]; do
  case $1 in --kwin-pkgbuild | --pf-pkgbuild | --gate) arg[$1]=$2 ;; *) die "$USAGE" ;; esac
  shift 2
done
[ $# = 0 ] || die "$USAGE"
for k in --kwin-pkgbuild --pf-pkgbuild --gate; do
  [ -r "${arg[$k]-}" ] || die "$USAGE ($k names no readable file)"
done

# The login check's packages (recipe-read.sh, which stamp.sh full reads it with too).
w=$(gate_names "${arg[--gate]}") || exit 2
mapfile -t gate_names <<<"$w"

# Each package of the two recipes with its arch and depends, names only (recipe-read.sh).
declare -A arch_of=() deps_of=()
kwin_pkgs=() pf_pkgs=()
kwin_srcinfo=$(run_makepkg "${arg[--kwin-pkgbuild]}" --printsrcinfo)
pf_srcinfo=$(run_makepkg "${arg[--pf-pkgbuild]}" --printsrcinfo)
read_packages kwin_pkgs arch_of deps_of < <(srcinfo_packages <<<"$kwin_srcinfo") || exit 2
read_packages pf_pkgs arch_of deps_of < <(srcinfo_packages <<<"$pf_srcinfo") || exit 2
[ "${#kwin_pkgs[@]}" -gt 0 ] && [ "${#pf_pkgs[@]}" -gt 0 ] || die "a recipe without packages"
compiled=()
for p in "${kwin_pkgs[@]}" "${pf_pkgs[@]}"; do [ "${arch_of[$p]}" = any ] || compiled+=("$p"); done
depends_of() { # PACKAGE...: their depends, one per line
  local p ds
  for p in "$@"; do
    read -ra ds <<<"${deps_of[$p]-}"
    if [ "${#ds[@]}" -gt 0 ]; then printf '%s\n' "${ds[@]}"; fi
  done
}
mapfile -t compiled_deps < <(depends_of "${compiled[@]}")

# The group, and the version and provides of every name needed, from the first repository that has
# it (the one pacman installs from). Names the databases lack are left out: a depends entry can be
# a virtual name (pipewire-session-manager), which has no provides of its own.
mapfile -t group < <(LC_ALL=C pacman -Sgq plasma 2>/dev/null | LC_ALL=C sort -u)
[ "${#group[@]}" -gt 0 ] || die "no plasma group in the sync databases (is the target enabled?)"
declare -A in_group=() version=() provides=()
for n in "${group[@]}"; do
  [[ $n =~ $NAME_RE ]] || die "'$n' in the plasma group is not a package name"
  in_group[$n]=1
done
# pacman wraps a long field onto lines that start with spaces whenever COLUMNS is exported, even
# into a pipe, so a field is its first line and every such line after it.
sync_info() { # NAME...: "NAME VERSION PROVIDES..." per name found
  LC_ALL=C pacman -Si "$@" 2>/dev/null | awk '
    function flush() {
      if (name != "" && !(name in seen)) { seen[name] = 1; print name, ver, prov }
      name = ""; ver = ""; prov = ""
    }
    /^[^ ]/ { field = $1 }
    /^Name +: / { flush(); name = $3 }
    /^Version +: / { ver = $3 }
    /^Provides +: / { prov = $0; sub(/^Provides +: /, "", prov); if (prov == "None") prov = "" }
    /^ / && field == "Provides" { prov = prov " " $0 }
    END { flush() }'
}
mapfile -t names < <(words "${group[@]}" qt6-base plasma-workspace "${compiled_deps[@]}")
while read -r n v prov; do
  [[ ${v%-*} =~ $VERSION_RE ]] || die "$n: unexpected version '$v' in the sync databases"
  version[$n]=${v%-*} provides[$n]=$prov
done < <(sync_info "${names[@]}")
need() { [ -n "${version[$1]-}" ] || die "$1 is not in the sync databases"; } # NAME

need qt6-base
need plasma-workspace
qt=${version[qt6-base]} plasma=${version[plasma-workspace]}
bounds=$(pf_bounds "$plasma") || die "plasma-workspace $plasma: no Plasma series to hold"
read -r min max <<<"$bounds"
for n in "${group[@]}"; do
  need "$n"
  v=${version[$n]#*:}
  if [ "$(vercmp "$v" "$min")" -lt 0 ] || [ "$(vercmp "$v" "$max")" -ge 0 ]; then
    die "$n ${version[$n]} is in the plasma group but not in the ${max%.80} series"
  fi
done

mapfile -t qt_modules < <(words qt6-base "${compiled_deps[@]}" | grep '^qt6-')
# Every module is pinned at exactly qt, so each must be at qt6-base's version: a set pinned to a
# version one of them is not at could not install.
for n in "${qt_modules[@]}"; do
  need "$n"
  [ "${version[$n]}" = "$qt" ] ||
    die "$n ${version[$n]} is not qt6-base's $qt: the sync databases disagree"
done
declare -A is_qt=()
for n in "${qt_modules[@]}"; do is_qt[$n]=1; done
members() { # the names on stdin that are group members other than kwin
  local n
  while read -r n; do
    if [ -n "${in_group[$n]-}" ] && [ "$n" != kwin ]; then echo "$n"; fi
  done
}
mapfile -t plasma_deps < <(depends_of "${kwin_pkgs[@]}" | members | LC_ALL=C sort -u)
plasma_watched=()
mapfile -t gate_names < <(words "${gate_names[@]}")
for n in "${gate_names[@]}"; do
  [ "$n" != kwin ] && [ -z "${is_qt[$n]-}" ] || continue
  [ -n "${in_group[$n]-}" ] || die "the login check watches $n, which is not in Arch's plasma" \
    "group: decide how the metapackage covers it"
  plasma_watched+=("$n")
done
mapfile -t held_depends < <({ depends_of "${kwin_pkgs[@]}" "${pf_pkgs[@]}" | members
  words "${plasma_watched[@]}"; } | LC_ALL=C sort -u)
declare -A held=()
for n in "${held_depends[@]}"; do held[$n]=1; done
held_conflicts=()
for n in "${group[@]}"; do
  if [ "$n" != kwin ] && [ -z "${held[$n]-}" ]; then held_conflicts+=("$n"); fi
done

# JSON from validated words only (package names, versions), so nothing needs escaping.
jlist() { # WORD...: a list of strings
  local s='' w
  for w in "$@"; do s+="${s:+, }\"$w\""; done
  printf '[%s]' "$s"
}
jmap() { # KEY=JSON...: an object
  local s='' k
  for k in "$@"; do s+="${s:+, }\"${k%%=*}\": ${k#*=}"; done
  printf '{%s}' "$s"
}
group_versions=() epochs=() so=() built=()
for n in "${group[@]}"; do
  group_versions+=("$n=\"${version[$n]}\"")
  if [[ ${version[$n]} == *:* ]]; then epochs+=("$n=\"${version[$n]%%:*}\""); fi
done
for p in "${compiled[@]}"; do
  sonames=()
  mapfile -t ds < <(depends_of "$p")
  for d in "${ds[@]}"; do
    read -ra prs <<<"${provides[$d]-}"
    for pr in "${prs[@]}"; do
      if [[ $pr == *.so=* ]]; then
        [[ ${pr%%=*} =~ $NAME_RE ]] || die "$d provides '$pr', not a soname"
        sonames+=("${pr%%=*}")
      fi
    done
  done
  mapfile -t sonames < <(words "${sonames[@]}")
  so+=("$p=$(jlist "${sonames[@]}")")
done
mapfile -t pinned < <(words "${qt_modules[@]}" "${held_depends[@]}")
for n in "${pinned[@]}"; do
  need "$n"
  built+=("$n=\"${version[$n]}\"")
done
printf '{"pins": {\n'
printf '  "qt": "%s",\n  "qt_modules": %s,\n' "$qt" "$(jlist "${qt_modules[@]}")"
printf '  "plasma": "%s",\n  "bounds": %s,\n' "$plasma" "$(jlist "$min" "$max")"
printf '  "plasma_deps": %s,\n' "$(jlist "${plasma_deps[@]}")"
printf '  "plasma_watched": %s,\n' "$(jlist "${plasma_watched[@]}")"
printf '  "plasma_group": %s,\n' "$(jmap "${group_versions[@]}")"
printf '  "plasma_held_depends": %s,\n' "$(jlist "${held_depends[@]}")"
printf '  "plasma_held_conflicts": %s,\n' "$(jlist "${held_conflicts[@]}")"
printf '  "epoch": %s,\n  "so": %s},\n' "$(jmap "${epochs[@]}")" "$(jmap "${so[@]}")"
printf ' "built_against": %s}\n' "$(jmap "${built[@]}")"
