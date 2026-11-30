#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Plasma Fusion desktop containment (org.plasmafusion.desktop, Folder View with the tablet home
# screen, docs/parts/desktop.md): copies the QML package into the HOME tree.
# Installed like kpackagetool6 -t Plasma/Applet -i would (a containment is an applet package), at
#   $STAGE/.local/share/plasma/plasmoids/org.plasmafusion.desktop/
# with copies of the shared QML blocks it uses (packages/common/*.qml, tools/build-lib/shared-qml.sh)
# in contents/ui.
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

id=org.plasmafusion.desktop
src="$ROOT/packages/plasmoids/$id"
dest="$STAGE/.local/share/plasma/plasmoids/$id"

python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["KPlugin"]["Id"]==sys.argv[2]' "$src/metadata.json" "$id"
python3 -c 'import sys, xml.dom.minidom as m; m.parse(sys.argv[1])' "$src/contents/config/main.xml"

bash "$ROOT/tools/build-lib/shared-qml.sh" check "$src" desktop
if command -v node >/dev/null 2>&1; then
  node "$src/tests/freeside.test.js" >/dev/null
  node "$src/tests/split-request.test.js" >/dev/null
  node "$src/tests/backdrop.test.js" >/dev/null
  node "$src/tests/handle.test.js" >/dev/null
  node "$ROOT/packages/common/tests/pairs.test.js" >/dev/null
fi

rm -rf "$dest"
mkdir -p "$dest"
cp -r "$src/metadata.json" "$src/contents" "$dest/"
bash "$ROOT/tools/build-lib/shared-qml.sh" install "$src" "$dest/contents/ui"
# Saved app pairs' shared library (an import a QML engine only fails on at run time).
test -f "$dest/contents/ui/FusionPairs.js" || { echo "desktop: FusionPairs.js was not installed" >&2; exit 1; }
find "$dest" -type d -exec chmod 755 {} +
find "$dest" -type f -exec chmod 644 {} +
echo "  $id -> ${dest#"$STAGE"/}"
