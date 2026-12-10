#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The settings writer (docs/parts/config-write.md), staged into the HOME tree:
#   $STAGE/.local/libexec/plasma-fusion/plasma-fusion-config-write   the helper (0755); a system
#                                                                   package installs it as
#                                                                   /usr/libexec/plasma-fusion/...
# Quick settings, the pen menu, the dock (packages/common/FusionConfigWrite.js), the power tiers
# and the setup tools write the settings the running session follows with it.
# Checks: bash -n, shellcheck -S warning (when installed), that no shipped file writes with
# kwriteconfig6 --notify (tools/checks/config-notify-lint.py; PF_LINTS=warn reports only,
# PF_LINTS=off skips it, as tools/build.sh's checks) and, with node, the command library's test.
# The tests that need a session bus (packages/config-write/tests/) are run on their own.
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

SRC=$ROOT/packages/config-write
bash -n "$SRC/plasma-fusion-config-write"
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -S warning "$SRC/plasma-fusion-config-write"
fi
case ${PF_LINTS:-fail} in
  off) ;;
  warn) python3 "$ROOT/tools/checks/config-notify-lint.py" --warn ;;
  *) python3 "$ROOT/tools/checks/config-notify-lint.py" ;;
esac
if command -v node >/dev/null 2>&1; then
  node "$ROOT/packages/common/tests/configwrite.test.js" >/dev/null
fi

install -D -m 0755 "$SRC/plasma-fusion-config-write" "$STAGE/.local/libexec/plasma-fusion/plasma-fusion-config-write"
echo "  config-write -> .local/libexec/plasma-fusion/plasma-fusion-config-write"
