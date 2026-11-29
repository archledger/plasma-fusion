#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The ambient wallpaper org.plasmafusion.ambient (the Plasma Fusion scene that settles into place
# when the desktop appears) into $STAGE/.local/share/plasma/wallpapers/ (a KPackage Plasma/Wallpaper
# lives under plasma/wallpapers/, next to the stock QML wallpapers; the generated image wallpapers
# live in wallpapers/ instead), with the six Dusk Ridge SVGs the
# generator keeps in the repository and the shared QML blocks the package uses. The SVGs are
# shipped rather than the rendered PNGs: the generator itself rasterises them through Qt, so Qt
# draws them identically at any screen size, and the package stays a few kilobytes.
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

ID=org.plasmafusion.ambient
SRC=$ROOT/packages/wallpapers/$ID
DEST=$STAGE/.local/share/plasma/wallpapers/$ID
SVG=$ROOT/generators/wallpapers/svg

python3 -c 'import json, sys
meta = json.load(open(sys.argv[1]))
assert meta["KPackageStructure"] == "Plasma/Wallpaper", meta["KPackageStructure"]
assert meta["KPlugin"]["Id"] == sys.argv[2], meta["KPlugin"]["Id"]
assert meta["X-KDE-PlasmaImageWallpaper-AccentColor"]["Dark"] == "#2F6FDF"' "$SRC/metadata.json" "$ID"
# The package's QML test is not run here: it imports Kirigami and the plasma QML modules, and a
# packaging build (Nix's sandbox in particular) has no KDE QML on QML2_IMPORT_PATH. Plugins must not
# need Plasma to build; CI runs it where those modules exist (.github/workflows/build.yml).
bash "$ROOT/tools/build-lib/shared-qml.sh" check "$SRC" wallpapers

rm -rf "$DEST"
mkdir -p "$DEST"
cp -r "$SRC/metadata.json" "$SRC/contents" "$DEST/"
mkdir -p "$DEST/contents/images" "$DEST/contents/images_dark"
for aspect in 16x9 16x10 portrait; do
    install -m 0644 "$SVG/PlasmaFusion-light-$aspect.svg" "$DEST/contents/images/"
    install -m 0644 "$SVG/PlasmaFusion-dark-$aspect.svg" "$DEST/contents/images_dark/"
done
bash "$ROOT/tools/build-lib/shared-qml.sh" install "$SRC" "$DEST/contents/ui"

for f in metadata.json contents/config/main.xml contents/ui/main.qml \
         contents/images/PlasmaFusion-light-16x9.svg contents/images/PlasmaFusion-light-16x10.svg \
         contents/images/PlasmaFusion-light-portrait.svg \
         contents/images_dark/PlasmaFusion-dark-16x9.svg contents/images_dark/PlasmaFusion-dark-16x10.svg \
         contents/images_dark/PlasmaFusion-dark-portrait.svg; do
    test -s "$DEST/$f"
done
find "$DEST" -type d -exec chmod 0755 {} +
find "$DEST" -type f -exec chmod 0644 {} +
echo "ambient-backdrop: $(find "$DEST" -type f | wc -l) files in ${DEST#"$STAGE"/}"
