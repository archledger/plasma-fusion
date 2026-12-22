#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Plasmoid org.plasmafusion.quicksettings (status pill, quick settings pop-up, notification
# list) into $STAGE/.local/share/plasma/plasmoids/, with copies of the shared QML blocks it uses
# (packages/common/*.qml, tools/build-lib/shared-qml.sh) in contents/ui/components (every file of
# the package imports that folder).
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

ID=org.plasmafusion.quicksettings
SRC=$ROOT/packages/plasmoids/$ID
DEST=$STAGE/.local/share/plasma/plasmoids/$ID

python3 -c 'import json, sys; json.load(open(sys.argv[1]))' "$SRC/metadata.json"
bash "$ROOT/tools/build-lib/shared-qml.sh" check "$SRC" quicksettings
# The Notification Centre's backdrop follows the widget's glass key (Glass = Solid, high contrast).
python3 -B "$ROOT/packages/common/tests/backdrop_glass_test.py" "$SRC"
# The settings page declares every key and default and refreshes the ones it does not edit.
python3 -B "$ROOT/packages/common/tests/config_page_keys_test.py" "$SRC"
# The Disks & Devices list, power mode, battery telemetry, Do Not Disturb, notification card,
# timed Keep awake, hidden tray item, clipboard sheet, local snippets, tile order, openRequest,
# shared settings, network status, captive-portal, Bluetooth audio, Tailscale, accessibility,
# pre-call kill switch and presentation privacy curtain logic (the tests are not installed), when
# node is installed (the package build has none).
if command -v node >/dev/null 2>&1; then
  node "$SRC/tests/devices.test.js" >/dev/null
  node "$SRC/tests/power.test.js" >/dev/null
  node "$SRC/tests/battery.test.js" >/dev/null
  node "$SRC/tests/dnd.test.js" >/dev/null
  node "$SRC/tests/notifications.test.js" >/dev/null
  node "$SRC/tests/keepawake.test.js" >/dev/null
  node "$SRC/tests/tray.test.js" >/dev/null
  node "$SRC/tests/clipboard.test.js" >/dev/null
  node "$SRC/tests/snippets.test.js" >/dev/null
  node "$SRC/tests/tiles.test.js" >/dev/null
  node "$SRC/tests/requests.test.js" >/dev/null
  node "$SRC/tests/shared.test.js" >/dev/null
  node "$SRC/tests/sheet.test.js" >/dev/null
  node "$SRC/tests/network.test.js" >/dev/null
  node "$SRC/tests/portal.test.js" >/dev/null
  node "$SRC/tests/bluetooth-audio.test.js" >/dev/null
  node "$SRC/tests/audio-favorites.test.js" >/dev/null
  node "$SRC/tests/tailscale.test.js" >/dev/null
  node "$SRC/tests/accessibility.test.js" >/dev/null
  node "$SRC/tests/precall.test.js" >/dev/null
  node "$SRC/tests/presentation.test.js" >/dev/null
fi

rm -rf "$DEST"
mkdir -p "$DEST"
cp -R "$SRC/metadata.json" "$SRC/contents" "$DEST/"
bash "$ROOT/tools/build-lib/shared-qml.sh" install "$SRC" "$DEST/contents/ui/components"
# The settings writer's command (docs/parts/config-write.md; an import a QML engine only fails on at
# run time).
test -f "$DEST/contents/ui/components/FusionConfigWrite.js" ||
  { echo "quicksettings: FusionConfigWrite.js was not installed" >&2; exit 1; }
find "$DEST" -type d -exec chmod 0755 {} +
find "$DEST" -type f -exec chmod 0644 {} +
echo "quicksettings: $(find "$DEST" -type f | wc -l) files in ${DEST#"$STAGE"/}"
