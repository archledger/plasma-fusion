#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fixture of config-notify-lint.py --tests (tools/checks/tests/run.sh): the lines with an expect
# comment must be reported, no other line. A quote left open in a heredoc's text ends with the
# heredoc, so the markers after it count; a writer outside a region stays reported. Not a script to
# run.
set -euo pipefail
cat <<'EOF1'
It's documentation.
EOF1
# config-notify-lint: reference begin (a deliberate reference after a heredoc)
kwriteconfig6 --notify --file kwinrc --key K v
# config-notify-lint: reference end
cat <<-EOF2
	It's indented documentation, the tabs stripped.
	EOF2
# config-notify-lint: reference begin (after a <<- heredoc)
kwriteconfig6 --notify --file kwinrc --key K v
# config-notify-lint: reference end
kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
