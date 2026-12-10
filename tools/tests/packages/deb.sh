#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# In a Debian-family container, as root: install the build requirements, build the packages for
# TARGET with packaging/build-deb.sh, list lintian's errors, install the packages and check them.
#
#   tools/tests/packages/deb.sh TARGET TARBALL OUTPUT_DIR [UPSTREAM_VERSION]
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
TARGET=$1 TARBALL=$(realpath "$2") OUT=$(mkdir -p "$3" && realpath "$3")
UPSTREAM=${4:-}
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
# Bring the PySide6 and Shiboken6 packages the image already has to the archive's version before the
# build requirements go in. An image can lag its archive, and the PySide6 modules depend on each
# other without a version: on KDE neon's image after neon's 6.12 update, apt kept the image's QtCore
# 6.11 next to the new modules, while the 6.12 transitional libpyside6-py3-6.11 took away the 6.11
# library that QtCore links (#228). An image without them is left as it is.
mapfile -t pyside < <(
  dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' '*pyside6*' '*shiboken6*' 2>/dev/null |
    awk '$1 == "ii" {print $2}')
if [ "${#pyside[@]}" -gt 0 ]; then
  echo "== the image's PySide6 and Shiboken6 to the archive's version: ${pyside[*]}"
  apt-get install -y -qq --no-install-recommends --only-upgrade "${pyside[@]}" >/dev/null
fi
apt-get install -y -qq --no-install-recommends dpkg-dev debhelper devscripts equivs lintian ca-certificates qt6-declarative-dev-tools >/dev/null
bd=$(mktemp -d)
tar -xzf "$TARBALL" -C "$bd" --wildcards '*/packaging/debian/control' --strip-components=2
(cd "$bd" && mk-build-deps -i -r -t "apt-get -y -qq --no-install-recommends" debian/control) >"$bd/build-deps.log" 2>&1 ||
  { tail -40 "$bd/build-deps.log"; exit 1; }
echo "== built against kwin-dev $(dpkg-query -W -f '${Version}' kwin-dev), Qt $(dpkg-query -W -f '${Version}' qt6-base-dev), breeze-icon-theme $(dpkg-query -W -f '${Version}' breeze-icon-theme)"
bash "$ROOT/packaging/build-deb.sh" --tarball "$TARBALL" --target "$TARGET" ${UPSTREAM:+--upstream "$UPSTREAM"} --output "$OUT" >"$bd/build.log" 2>&1 ||
  { tail -80 "$bd/build.log"; exit 1; }
echo "== lintian errors"
lintian "$OUT"/*.changes >"$bd/lintian.log" 2>&1 || true
grep -E '^E: ' "$bd/lintian.log" || echo none
# The build's own changelog entry is newer than the release entry below it (#180); lintian's other
# findings are listed for the record.
if grep -q 'latest-changelog-entry-without-new-date' "$bd/lintian.log"; then
  echo "the build's changelog entry is not newer than the release entry below it" >&2
  exit 1
fi
echo "== install"
debs=()
for f in "$OUT"/plasma-fusion*.deb; do [[ $f == *dbgsym* ]] || debs+=("$f"); done
apt-get install -y -qq --no-install-recommends "${debs[@]}" >/dev/null
dpkg-query -W 'plasma-fusion*'
test "$(plasma-fusion version)" = "$(tar -xzOf "$TARBALL" --wildcards '*/VERSION' | tr -d '[:space:]')"
grep -q 'exec.path">/usr/libexec/plasma-fusion/plasma-fusion-charge-limit<' /usr/share/polkit-1/actions/org.plasmafusion.charge-limit.policy
bash "$ROOT/tools/tests/packages/parts.sh"
broken=$(find /usr/share/icons/PlasmaFusion* -xtype l | grep -vcE '/(hicolor|flatpak)/' || true)
[ "$broken" = 0 ] || { echo "$broken broken icon links" >&2; exit 1; }
echo "navigation depends: $(dpkg-query -W -f '${Depends}' plasma-fusion-navigation)"
# The ambient wallpaper's video and its fit command (docs/parts/foundation.md).
recommends=$(dpkg-query -W -f '${Recommends}' plasma-fusion)
for dep in qml6-module-qtmultimedia ffmpeg; do
  [[ ", $recommends," == *", $dep,"* ]] || { echo "plasma-fusion does not recommend $dep: $recommends" >&2; exit 1; }
done
# The programs the main package's scripts run are dependencies, not left to recommends or to the
# image: kreadconfig6 and kwriteconfig6, busctl, and gdbus (the power tiers' event stream, the
# dock's tent posture, the login check's notification; #294).
depends=$(dpkg-query -W -f '${Depends}' plasma-fusion | tr ',' '\n' | sed 's/^ *//; s/[ (|].*//')
for dep in libkf6config-bin systemd libglib2.0-bin; do
  grep -Fxq "$dep" <<<"$depends" || { echo "plasma-fusion does not depend on $dep" >&2; exit 1; }
done
bash "$ROOT/tools/tests/packages/qml-imports.sh"
bash "$ROOT/tools/tests/packages/qml-parse.sh"
echo "deb ($TARGET): ok"
