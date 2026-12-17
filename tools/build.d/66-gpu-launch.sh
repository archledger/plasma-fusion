#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Discrete-GPU desktop application launcher helper (docs/parts/shell-launcher.md), staged into the
# HOME tree:
#   $STAGE/.local/libexec/plasma-fusion/plasma-fusion-gpu-launch   the helper (0755); a system
#                                                                   package installs it as
#                                                                   /usr/libexec/plasma-fusion/...
# Launcher's hybrid-GPU fallback ("Launch on Dedicated GPU") runs it so DBusActivatable=true apps
# bypass KIO's D-Bus activation path and inherit switcheroo / NVIDIA / Mesa GPU offload variables.
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

SRC=$ROOT/packages/gpu-launch/plasma-fusion-gpu-launch
python3 - "$SRC" <<'PY'
import sys
compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")
PY
python3 -B "$ROOT/packages/gpu-launch/tests/gpu_launch_test.py" >/dev/null 2>&1
install -D -m 0755 "$SRC" "$STAGE/.local/libexec/plasma-fusion/plasma-fusion-gpu-launch"
echo "  gpu-launch -> .local/libexec/plasma-fusion/plasma-fusion-gpu-launch"
