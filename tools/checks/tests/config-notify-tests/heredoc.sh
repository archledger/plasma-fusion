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
# A heredoc's delimiter is data, also when its word is marker text: no region opens.
cat <<'config-notify-lint: reference begin'
text
config-notify-lint: reference begin
kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
# config-notify-lint: reference end # expect: notify-marker
# A region does not cross a heredoc's end: one begun in its body is reported there, and the writer
# and the end after the heredoc too. Regions wholly inside a body count (a body is often a script).
cat <<'EOF3'
# config-notify-lint: reference begin # expect: notify-marker
text
EOF3
kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
# config-notify-lint: reference end # expect: notify-marker
cat <<'EOF4'
# config-notify-lint: reference begin (inside a script written by a heredoc)
kwriteconfig6 --notify --file kwinrc --key K v
# config-notify-lint: reference end
EOF4
