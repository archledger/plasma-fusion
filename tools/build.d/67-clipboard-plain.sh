#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Live Wayland plain-text clipboard reader (docs/parts/shell-quicksettings.md), staged into the
# HOME tree:
#   $STAGE/.local/libexec/plasma-fusion/plasma-fusion-clipboard-plain   the helper (0755); a system
#                                                                       package installs it as
#                                                                       /usr/libexec/plasma-fusion/...
# Quick settings' plain-text strip (Ctrl+Meta+Alt+V, openRequest "plain") runs it to inspect and
# read the active Wayland selection's MIME payload rather than Klipper's history row 0. Checks:
# python3 compile and MIME selection unit tests; the full synthetic Wayland socket suite runs in CI
# (packages/clipboard-plain/tests/clipboard_plain_test.py).
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

SRC=$ROOT/packages/clipboard-plain/plasma-fusion-clipboard-plain
python3 - "$SRC" <<'PY'
import sys
compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")
PY
python3 -B "$ROOT/packages/clipboard-plain/tests/clipboard_plain_test.py" MimeSelectionTest >/dev/null 2>&1
install -D -m 0755 "$SRC" "$STAGE/.local/libexec/plasma-fusion/plasma-fusion-clipboard-plain"
echo "  clipboard-plain -> .local/libexec/plasma-fusion/plasma-fusion-clipboard-plain"
