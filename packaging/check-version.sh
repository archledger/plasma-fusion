#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# VERSION is the only version: check that the Fedora spec, the Arch PKGBUILD, the Debian changelog
# and the Debian full-profile control file say the same (the Nix packages and the installer read
# VERSION themselves). With a tag vX.Y.Z on HEAD, also that the tag is VERSION. And that the
# notification applet copy is of the plasma-workspace version in packaging/tested-versions.txt.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
version=$(tr -d '[:space:]' <"$ROOT/VERSION")
rc=0
check() { # WHAT VALUE
  if [ "$2" = "$version" ]; then echo "ok   $1: $2"; else echo "FAIL $1: '$2', VERSION says $version"; rc=1; fi
}
check packaging/fedora/plasma-fusion.spec "$(sed -n 's/^Version:[[:space:]]*//p' "$ROOT/packaging/fedora/plasma-fusion.spec")"
check packaging/arch/PKGBUILD "$(sed -n 's/^pkgver=//p' "$ROOT/packaging/arch/PKGBUILD")"
check packaging/debian/changelog "$(sed -n '1s/^plasma-fusion (\([^-)]*\)-[^)]*).*/\1/p' "$ROOT/packaging/debian/changelog")"
# The Debian full-profile metapackage (Source: kwin-fusion) cannot use ${source:Upstream-Version}
# because its source version is KWin's; it pins the seven Plasma Fusion packages to VERSION.
control_fusion_check() { # EXPECTED_VERSION (reads control-fusion on stdin; prints mismatches)
  local expected=$1 pkg got bad=0 deps
  local -a pkgs=(
    plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation
    plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style
  )
  deps=$(awk '
    /^Package:[[:space:]]*plasma-fusion-full[[:space:]]*$/ { in_pkg = 1; next }
    in_pkg && /^$/ { exit }
    in_pkg && /^Depends:/ { in_dep = 1; sub(/^Depends:[[:space:]]*/, ""); print; next }
    in_pkg && in_dep && /^[[:space:]]/ { print; next }
    in_pkg && in_dep { in_dep = 0 }
  ')
  for pkg in "${pkgs[@]}"; do
    got=$(printf '%s\n' "$deps" |
      sed -n "s/^[[:space:]]*${pkg}[[:space:]]*(=[[:space:]]*\([^)[:space:]]*\))[[:space:]]*,\{0,1\}[[:space:]]*$/\1/p")
    if [ "$got" != "$expected" ]; then
      printf '%s=%s\n' "$pkg" "${got:-missing}"
      bad=1
    fi
  done
  return "$bad"
}
cf_good=$(printf '%s\n' \
  'Package: plasma-fusion-full' \
  'Depends: plasma-fusion (= 0.10.0),' \
  '         plasma-fusion-decoration (= 0.10.0),' \
  '         plasma-fusion-settings (= 0.10.0),' \
  '         plasma-fusion-navigation (= 0.10.0),' \
  '         plasma-fusion-quicklook (= 0.10.0),' \
  '         plasma-fusion-copytext (= 0.10.0),' \
  '         plasma-fusion-style (= 0.10.0),' \
  '         kwin-fusion (= ${binary:Version}),')
cf_stale=${cf_good/plasma-fusion-style (= 0.10.0)/plasma-fusion-style (= 0.7.0)}
cf_missing=$(printf '%s\n' "$cf_good" | grep -v 'plasma-fusion-style')
if control_fusion_check 0.10.0 <<<"$cf_good" >/dev/null &&
    ! control_fusion_check 0.10.0 <<<"$cf_stale" >/dev/null &&
    ! control_fusion_check 0.10.0 <<<"$cf_missing" >/dev/null &&
    ! control_fusion_check 0.10.0 <<<'' >/dev/null; then
  echo "ok   packaging/debian/control-fusion: the check's own cases (equal, stale, missing, empty)"
else
  echo "FAIL packaging/debian/control-fusion: the check's own cases"
  rc=1
fi
if cf_bad=$(control_fusion_check "$version" <"$ROOT/packaging/debian/control-fusion"); then
  echo "ok   packaging/debian/control-fusion: $version (7 packages)"
else
  echo "FAIL packaging/debian/control-fusion: VERSION says $version, mismatches: $(tr '\n' ' ' <<<"$cf_bad")"
  rc=1
fi
tag=$(git -C "$ROOT" describe --exact-match --tags --match 'v[0-9]*' HEAD 2>/dev/null || true)
[ -z "$tag" ] || check "tag $tag" "${tag#v}"
# The full profile's KWin pin (ADR 0001): unset is valid (the metapackage is not built); when a
# release sets it, it must be an exact fork EVR (version-release dist pfN) with nothing after
# the pf number - never a range and never a suffixed EVR the exact Requires cannot satisfy.
pin=$(sed -n 's/^%global kwin_full_pin *//p' "$ROOT/packaging/fedora/plasma-fusion.spec" | tr -d '[:space:]')
if [ -n "$pin" ]; then
  if ! grep -qE '^[0-9]+\.[0-9]+\.[0-9]+-[0-9A-Za-z.]+\.fc[0-9]+\.pf[0-9]+$' <<<"$pin"; then
    echo "FAIL kwin pin: '$pin' is not an exact fork EVR (numeric version-release, dist, pf number)"
    rc=1
  elif ! grep -qE "\.fc44\.pf[0-9]+$" <<<"$pin"; then
    echo "FAIL kwin pin: '$pin' targets a Fedora release other than the current one (fc44)"
    rc=1
  else
    echo "ok   kwin pin: $pin"
  fi
else
  echo "ok   kwin pin: (not set; plasma-fusion-full is not built)"
fi
# The optional notification applet copy is used only on the exact Plasma it was copied from
# (docs/parts/notifications-cpp.md): a copy of another version than the plasma-workspace this
# release is tested with would stay switched off on every tested system.
copy_version() { sed -n 's/^set(PF_NOTIFICATIONS_PLASMA_SOURCE_VERSION "\([^"]*\)")$/\1/p'; }
tested_workspace() { sed -n 's/^plasma-workspace[[:space:]]\{1,\}\([^[:space:]]*\).*/\1/p'; }
copy_matches() { [ -n "$1" ] && [ "$1" = "$2" ]; } # COPY TESTED
# The rule's own cases, on every run, so a change that stops telling them apart fails here: the
# versions as the two files write them, a stale copy, and a version that cannot be read.
c=$(printf '%s\n' '# x' 'set(PF_NOTIFICATIONS_PLASMA_SOURCE_VERSION "6.8.3")' | copy_version)
t=$(printf '%s\n' '# x' 'plasma-workspace 6.8.4' 'kwin 6.8.4' | tested_workspace)
if [ "$c" = 6.8.3 ] && [ "$t" = 6.8.4 ] && copy_matches 6.8.4 "$t" && ! copy_matches "$c" "$t" &&
    ! copy_matches '' "$t" && ! copy_matches 6.8.4 '' && ! copy_matches '' ''; then
  echo "ok   notification applet copy: the check's own cases (equal, stale, unreadable)"
else
  echo "FAIL notification applet copy: the check's own cases (read '$c' and '$t')"
  rc=1
fi
copy=$(copy_version <"$ROOT/packages/notifications-cpp/CMakeLists.txt")
tested=$(tested_workspace <"$ROOT/packaging/tested-versions.txt")
if copy_matches "$copy" "$tested"; then
  echo "ok   notification applet copy: plasma-workspace $copy, as tested"
else
  echo "FAIL notification applet copy: plasma-workspace '$copy', packaging/tested-versions.txt says '$tested'"
  rc=1
fi
exit "$rc"
