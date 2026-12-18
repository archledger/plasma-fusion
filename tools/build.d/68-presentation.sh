#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Presentation Privacy Curtain orchestrator (docs/parts/shell-quicksettings.md), staged into the
# HOME tree:
#   $STAGE/.local/libexec/plasma-fusion/plasma-fusion-presentation   the helper (0755); a system
#                                                                    package installs it as
#                                                                    /usr/libexec/plasma-fusion/...
# Coordinates strict DND, desktop icon hiding, app-class screencast exclusion, virtual desktop and
# pointer spotlight with atomic crash-safe restoration state.
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

SRC=$ROOT/packages/presentation/plasma-fusion-presentation
python3 - "$SRC" <<'PY'
import sys
compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")
PY
python3 -B "$ROOT/packages/presentation/tests/presentation_helper_test.py" >/dev/null 2>&1
install -D -m 0755 "$SRC" "$STAGE/.local/libexec/plasma-fusion/plasma-fusion-presentation"
echo "  presentation -> .local/libexec/plasma-fusion/plasma-fusion-presentation"
