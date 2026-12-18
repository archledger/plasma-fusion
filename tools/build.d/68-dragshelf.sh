#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Local-first Wayland Drag Shelf helper (docs/parts/shell-dragshelf.md), staged into the HOME tree:
#   $STAGE/.local/libexec/plasma-fusion/plasma-fusion-dragshelf   the helper (0755); a system
#                                                                 package installs it as
#                                                                 /usr/libexec/plasma-fusion/...
# The Drag Shelf widget (org.plasmafusion.dragshelf) runs it to inspect local file drops, query and
# launch Dolphin Service Menu actions, create local ZIP archives, and send files via KDE Connect or
# LocalSend without shell evaluation or unsolicited daemon activation.
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

SRC=$ROOT/packages/dragshelf/plasma-fusion-dragshelf
python3 - "$SRC" <<'PY'
import sys
compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")
PY
python3 -B "$ROOT/packages/dragshelf/tests/dragshelf_test.py" >/dev/null 2>&1
install -D -m 0755 "$SRC" "$STAGE/.local/libexec/plasma-fusion/plasma-fusion-dragshelf"
echo "  dragshelf -> .local/libexec/plasma-fusion/plasma-fusion-dragshelf"
