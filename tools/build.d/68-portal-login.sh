#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Captive-portal sign-in resolver (docs/parts/portal-login.md), staged into the HOME tree:
#   $STAGE/.local/libexec/plasma-fusion/plasma-fusion-portal-login   the helper (0755); a system
#                                                                    package installs it as
#                                                                    /usr/libexec/plasma-fusion/...
# Quick settings' Wi-Fi page runs it only on explicit user click (Sign in). Checks: python3
# compile and offline URL validation tests; the full local-HTTP/TLS/D-Bus suite runs in CI
# (packages/portal-login/tests/portal_login_test.py).
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

SRC=$ROOT/packages/portal-login/plasma-fusion-portal-login
python3 - "$SRC" <<'PY'
import sys
compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")
PY
python3 -B "$ROOT/packages/portal-login/tests/portal_login_test.py" UrlValidationTest >/dev/null 2>&1
install -D -m 0755 "$SRC" "$STAGE/.local/libexec/plasma-fusion/plasma-fusion-portal-login"
echo "  portal-login -> .local/libexec/plasma-fusion/plasma-fusion-portal-login"
