#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Plasma Fusion Wayland Drag Shelf (org.plasmafusion.dragshelf, docs/parts/shell-dragshelf.md): the
# QML package into $STAGE/.local/share/plasma/plasmoids/org.plasmafusion.dragshelf/ with copies of
# the shared QML blocks it uses (packages/common/*.qml, tools/build-lib/shared-qml.sh) in
# contents/ui.
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

id=org.plasmafusion.dragshelf
src="$ROOT/packages/plasmoids/$id"
dest="$STAGE/.local/share/plasma/plasmoids/$id"

python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["KPlugin"]["Id"]==sys.argv[2] and d["KPackageStructure"]=="Plasma/Applet"' "$src/metadata.json" "$id"

bash "$ROOT/tools/build-lib/shared-qml.sh" check "$src" dragshelf

# The settings page declares every key and default from contents/config/main.xml.
python3 -B "$ROOT/packages/common/tests/config_page_keys_test.py" "$src"

# The widget logs strictly through its category (org.plasmafusion.dragshelf, LoggingCategory "log"):
# debug output stays silent unless QT_LOGGING_RULES enables it.
if loose=$(grep -rnE 'console\.(log|info|debug|warn|error)\(' "$src/contents" | grep -vE 'console\.[a-z]+\(log, '); then
  echo "dragshelf: log through the widget's category (console.debug(log, ...)):" >&2
  echo "$loose" >&2
  exit 1
fi

# Pure state machine, command-builder, URI-list and DnD survival guards (the tests are not
# installed), when node is installed (package builds have none).
if command -v node >/dev/null 2>&1; then
  node "$src/tests/shelf.test.js" >/dev/null
fi

rm -rf "$dest"
mkdir -p "$dest"
cp -R "$src/metadata.json" "$src/contents" "$dest/"
bash "$ROOT/tools/build-lib/shared-qml.sh" install "$src" "$dest/contents/ui"
find "$dest" -type d -exec chmod 755 {} +
find "$dest" -type f -exec chmod 644 {} +
echo "  $id -> ${dest#"$STAGE"/} ($(find "$dest" -type f | wc -l) files)"
