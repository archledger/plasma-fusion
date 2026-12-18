#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Direct V4L2 camera reader detector for Live Chips 2.0 (docs/parts/shell-livechips.md), staged
# into the HOME tree:
#   $STAGE/.local/libexec/plasma-fusion/plasma-fusion-v4l2-readers   the helper (0755); a system
#                                                                    package installs it as
#                                                                    /usr/libexec/plasma-fusion/...
# Reads /proc/<pid>/fd/* symlinks only via readlink (never opens /dev/video*).
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

SRC=$ROOT/packages/livechips-v4l2/plasma-fusion-v4l2-readers
python3 - "$SRC" <<'PY'
import sys
compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")
PY
python3 -B "$ROOT/packages/livechips-v4l2/tests/v4l2_readers_test.py" >/dev/null 2>&1
install -D -m 0755 "$SRC" "$STAGE/.local/libexec/plasma-fusion/plasma-fusion-v4l2-readers"
echo "  livechips-v4l2 -> .local/libexec/plasma-fusion/plasma-fusion-v4l2-readers"
