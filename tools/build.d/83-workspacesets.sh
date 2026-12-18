#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Named Workspace Sets helper (docs/parts/apppairs.md), staged into the HOME tree:
#   $STAGE/.local/libexec/plasma-fusion/plasma-fusion-workspace-set   the helper (0755); a system
#                                                                     package installs it as
#                                                                     /usr/libexec/plasma-fusion/...
# Manages multi-app (1..12 apps) named workspace layouts in plasmafusion-workspacesets.json,
# coordinates KWin capture/apply IPC via separate apply/capture INI files, and is invoked by
# `plasma-fusion workspace-sets`, Launcher 2.0 Quick Keys/actions, and optional desktop entries.
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

SRC=$ROOT/packages/workspacesets/plasma-fusion-workspace-set
python3 - "$SRC" <<'PY'
import sys
compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")
PY
if ! test_out=$(python3 -B "$ROOT/packages/workspacesets/tests/workspace_sets_test.py" 2>&1); then
  printf '%s\n' "$test_out" >&2
  exit 1
fi
install -D -m 0755 "$SRC" "$STAGE/.local/libexec/plasma-fusion/plasma-fusion-workspace-set"
echo "  workspacesets -> .local/libexec/plasma-fusion/plasma-fusion-workspace-set"
