#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# In an archlinux container, as root: build packaging/arch/PKGBUILD from a source tarball of this
# tree (instead of the signed tag), check it with namcap, install it and check the installed files.
#
#   tools/tests/packages/arch.sh TARBALL OUTPUT_DIR
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
TARBALL=$(realpath "$1") OUT=$(mkdir -p "$2" && realpath "$2")
pacman -Syu --noconfirm --needed base-devel git namcap sudo >/dev/null
id builder >/dev/null 2>&1 || useradd -m builder
echo 'builder ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/builder
work=/home/builder/pkg
rm -rf "$work" && mkdir -p "$work"
cp "$ROOT/packaging/arch/PKGBUILD" "$TARBALL" "$work/"
version=$(sed -n 's/^pkgver=//p' "$work/PKGBUILD")
# The tarball's top directory must be plasma-fusion/, as the git source would be.
# A plain file name: with "plasma-fusion::" makepkg would name the tarball itself plasma-fusion,
# the name of the directory it unpacks to.
sed -i -e "s|^source=.*|source=(\"${TARBALL##*/}\")|" -e '/^validpgpkeys=/d' "$work/PKGBUILD"
[ "$(tar -tzf "$TARBALL" | head -n 1 | cut -d/ -f1)" = plasma-fusion ] || { echo "the tarball's top directory must be plasma-fusion" >&2; exit 1; }
chown -R builder: "$work"
cd "$work"
# The log is written by root (the redirection), the build runs as builder.
# shellcheck disable=SC2024
if ! sudo -u builder env MAKEFLAGS="-j$(nproc)" makepkg -s --noconfirm --noprogressbar >makepkg.log 2>&1; then
  tail -60 makepkg.log
  exit 1
fi
cp ./*.pkg.tar.zst "$OUT/"
echo "== namcap (errors other than the links to apps' own icons and the debug package's links)"
namcap PKGBUILD ./*.pkg.tar.zst >namcap.log 2>&1 || true
if grep " E: " namcap.log | grep -vE "/(hicolor|flatpak)/|plasma-fusion-debug E: Symlink"; then exit 1; fi
echo "== install"
pacman -U --noconfirm ./plasma-fusion-*.pkg.tar.zst >/dev/null
pacman -Q | grep '^plasma-fusion'
test "$(plasma-fusion version)" = "$version"
grep -q 'exec.path">/usr/lib/plasma-fusion/plasma-fusion-charge-limit<' /usr/share/polkit-1/actions/org.plasmafusion.charge-limit.policy
bash "$ROOT/tools/tests/packages/parts.sh"
# The pacman hook against this system's database (its logic: arch-hook-unit.sh): silent for the
# parts just built here, and Arch's own names for the widget style's Qt and KConfig packages, seen
# with records that name other versions.
hook=/usr/share/libalpm/scripts/plasma-fusion-rebuild
for t in qt6-base kconfig; do
  grep -qx "Target = $t" /usr/share/libalpm/hooks/plasma-fusion-rebuild.hook ||
    { echo "the pacman hook does not run after a $t upgrade" >&2; exit 1; }
done
out=$("$hook")
[ -z "$out" ] || { echo "the pacman hook names a part just built: $out" >&2; exit 1; }
upstream() { pacman -Q "$1" | awk '{print $2}' | sed 's/^[0-9]*://; s/-[^-]*$//'; }
fake=$(mktemp -d)
mkdir -p "$fake/usr/share/plasma-fusion/built-against"
printf 'kf=%s\nqt=0.1\n' "$(upstream kconfig)" >"$fake/usr/share/plasma-fusion/built-against/style"
out=$("$hook" "$fake")
want="plasma-fusion-style was built against qt6-base 0.1, $(upstream qt6-base) is installed:"
grep -qx "$want" <<<"$out" ||
  { echo "the pacman hook missed the style's Qt: $out" >&2; exit 1; }
grep -qF 'rebuild it (for example yay -S --rebuild plasma-fusion-style)' <<<"$out" ||
  { echo "the pacman hook does not name the style's own package: $out" >&2; exit 1; }
# KConfig is a minimum (same major version, the login check's rule): a record of a later release
# than the installed one is named, an earlier one is not (#300).
kf=$(upstream kconfig)
printf 'kf=%s.9999.0\nqt=%s\n' "${kf%%.*}" "$(upstream qt6-base)" \
  >"$fake/usr/share/plasma-fusion/built-against/style"
out=$("$hook" "$fake")
want="plasma-fusion-style was built against kconfig ${kf%%.*}.9999.0, $kf is installed:"
grep -qx "$want" <<<"$out" ||
  { echo "the pacman hook missed the style's KConfig: $out" >&2; exit 1; }
want="  update the system to KDE Frameworks ${kf%%.*}.9999.0 or later, or rebuild it"
grep -qx "$want" <<<"$out" ||
  { echo "the pacman hook does not name the KConfig update: $out" >&2; exit 1; }
printf 'kf=%s.0.0\nqt=%s\n' "${kf%%.*}" "$(upstream qt6-base)" \
  >"$fake/usr/share/plasma-fusion/built-against/style"
out=$("$hook" "$fake")
[ -z "$out" ] || { echo "the pacman hook names an older KConfig build: $out" >&2; exit 1; }
rm -rf "$fake"
echo "pacman hook: ok"
# The ambient wallpaper's video and its fit command (docs/parts/foundation.md).
optional=$(LC_ALL=C pacman -Qi plasma-fusion | sed -n '/^Optional Deps/,/^[A-Z]/p')
for dep in qt6-multimedia ffmpeg; do
  grep -Eq "(^Optional Deps *:| ) +$dep:" <<<"$optional" || { echo "plasma-fusion does not offer $dep" >&2; exit 1; }
done
broken=$(find /usr/share/icons/PlasmaFusion* -xtype l | grep -vcE '/(hicolor|flatpak)/' || true)
[ "$broken" = 0 ] || { echo "$broken broken icon links" >&2; exit 1; }
bash "$ROOT/tools/tests/packages/qml-imports.sh"
bash "$ROOT/tools/tests/packages/qml-parse.sh"
echo "arch: ok"
