#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Zero-root PipeWire/WirePlumber software camera kill switch helper (docs/parts/shell-quicksettings.md),
# staged into the HOME tree:
#   $STAGE/.local/libexec/plasma-fusion/plasma-fusion-camera-kill   the helper (0755); a system
#                                                                   package installs it as
#                                                                   /usr/libexec/plasma-fusion/...
# Manages ${XDG_CONFIG_HOME:-~/.config}/wireplumber/wireplumber.conf.d/99-plasmafusion-camera-kill.conf.
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

SRC=$ROOT/packages/privacy-killswitch/plasma-fusion-camera-kill
python3 - "$SRC" <<'PY'
import sys
compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")
PY
if ! test_out=$(python3 -B "$ROOT/packages/privacy-killswitch/tests/camera_kill_test.py" 2>&1); then
  printf '%s\n' "$test_out" >&2
  exit 1
fi
install -D -m 0755 "$SRC" "$STAGE/.local/libexec/plasma-fusion/plasma-fusion-camera-kill"
echo "  privacy-killswitch -> .local/libexec/plasma-fusion/plasma-fusion-camera-kill"
