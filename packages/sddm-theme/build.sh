#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Stage Plasma Fusion's SDDM theme (packages/sddm-theme/) into a theme directory the Qt6 greeter
# runs: `sddm-greeter-qt6 --test-mode --theme OUT/plasmafusion`. Reproducible: the same tree twice
# gives byte-identical output.
#
#   packages/sddm-theme/build.sh OUT [BACKGROUND]
#
# BACKGROUND is the wallpaper file the theme shows (default:
# /usr/share/plasma-fusion/backgrounds/dusk-ridge-dark-login.png, the Login board's treatment -
# one of tools/system/greeter-apply.sh's three). packaging/install-tree.sh takes the directory as
# its --sddm argument and installs it as share/sddm/themes/plasmafusion.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:?usage: build.sh OUT [BACKGROUND]}
BACKGROUND=${2:-/usr/share/plasma-fusion/backgrounds/dusk-ridge-dark-login.png}
DEST=$OUT/plasmafusion

rm -rf "$DEST"
mkdir -p "$DEST"

# The theme's files: the QML, the palette and the metadata SDDM reads (docs/THEMING.md).
cp "$HERE/Main.qml" "$HERE/palette.js" "$HERE/LoginCard.qml" "$HERE/UserSwitcher.qml" \
   "$HERE/SessionPill.qml" "$HERE/PowerBar.qml" "$HERE/CircularImage.qml" "$HERE/CircularMask.qml" \
   "$HERE/MessageView.qml" "$HERE/VirtualKeyboard.qml" \
   "$HERE/metadata.desktop" "$DEST/"
python3 -c 'import sys, pathlib; s = pathlib.Path(sys.argv[1]).read_text(); pathlib.Path(sys.argv[2]).write_text(s.replace(sys.argv[3], sys.argv[4]))' "$HERE/theme.conf.in" "$DEST/theme.conf" "@BACKGROUND@" "$BACKGROUND"
cp "$HERE/../../design/previews/Login.webp" "$DEST/preview.webp"

find_lrelease() {
  local c
  for c in lrelease-qt6 lrelease6 /usr/lib/qt6/bin/lrelease /usr/lib64/qt6/bin/lrelease lrelease; do
    if command -v "$c" >/dev/null 2>&1; then
      command -v "$c"
      return 0
    fi
    if [ -x "$c" ]; then
      printf '%s\n' "$c"
      return 0
    fi
  done
  return 1
}

if [ -d "$HERE/translations" ]; then
  ts_files=()
  while IFS= read -r -d '' ts; do
    ts_files+=("$ts")
  done < <(find "$HERE/translations" -maxdepth 1 -type f -name '*.ts' -print0 | LC_ALL=C sort -z)
  if [ "${#ts_files[@]}" -gt 0 ]; then
    LRELEASE=$(find_lrelease) || { echo "Qt lrelease is required to compile SDDM translations" >&2; exit 1; }
    mkdir -p "$DEST/translations"
    for ts in "${ts_files[@]}"; do
      "$LRELEASE" -silent "$ts" -qm "$DEST/translations/$(basename "$ts" .ts).qm"
    done
  fi
fi

# A stable order and mode, so two builds are byte-identical. The mtime is derived from each
# file's content: Qt's persistent QML cache keys on source time, and a single fixed date could
# keep the previous package's compiled theme after an upgrade on channels that do not re-stamp
# later (Arch, NixOS). Same content gives the same time, so reproducibility is preserved.
python3 - "$DEST" <<'PY'
import hashlib
import os
import sys

base = 1_600_000_000  # 2020-09-13, before any package build date
for directory, _, files in os.walk(sys.argv[1]):
    for name in files:
        path = os.path.join(directory, name)
        with open(path, "rb") as source:
            digest = hashlib.sha256(source.read()).hexdigest()
        stamp = base + int(digest[:8], 16) % 200_000_000
        os.utime(path, (stamp, stamp))
PY
find "$DEST" -type d -exec chmod 0755 {} +
find "$DEST" -type f -exec chmod 0644 {} +
echo "sddm theme: $DEST"
