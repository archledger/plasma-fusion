#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fixture of config-notify-lint.py --tests (tools/checks/tests/run.sh): the lines with an expect
# comment must be reported, no other line. A test writes with kwriteconfig6, then pfv_notify, or
# with plasma-fusion-config-write; the old writer only between reference markers, each a comment
# line of its own. Not a script to run.
set -euo pipefail
kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor 0 &&
  pfv_notify kdeglobals KDE AnimationDurationFactor
plasma-fusion-config-write --file kwinrc --group Input --key TabletMode on
kwriteconfig6 --notify --file kwinrc --group Input --key TabletMode on # expect: notify-writer
printf '%s\n' "sh kwriteconfig6 --file kwinrc --key K --notify v" # expect: notify-writer
# config-notify-lint: reference begin (the writer a measurement compares with)
kwriteconfig6 --notify --file kwinrc --group Input --key TabletMode off
taskset -c 0 kwriteconfig6 --notify --file kdeglobals --group KDE \
  --key AnimationDurationFactor 1
echo "kwriteconfig6 --notify sent nothing"
# config-notify-lint: reference begin, again # expect: notify-marker
kwriteconfig6 --notify --file kwinrc --key K v
  # config-notify-lint: reference end
kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
echo x # config-notify-lint: reference begin, after code # expect: notify-marker
kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
# config-notify-lint: reference end, without a begin # expect: notify-marker
# config-notify-lint: reference begin, around no writer # expect: notify-marker
echo "kwriteconfig6 writes without its notification option here"
# config-notify-lint: reference end
# A marker in a string is text, not a marker: what follows stays reported.
echo "# config-notify-lint: reference begin"
kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
# A marker on a line inside a string that spans lines is text: shell quotes carry over to the next
# line, so no region opens, the writer after it stays reported and the end has no begin.
printf '%s\n' '
# config-notify-lint: reference begin
'
kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
# config-notify-lint: reference end # expect: notify-marker
# Marker text in a string and a real marker after it on the same line: the comment's marker follows
# code and is reported, also inside a region, where it would otherwise be taken for text.
# config-notify-lint: reference begin (the writer a measurement compares with)
kwriteconfig6 --notify --file kwinrc --key K v
echo 'config-notify-lint: reference end' # config-notify-lint: reference end # expect: notify-marker
kwriteconfig6 --notify --file kwinrc --key K v
# config-notify-lint: reference end
# Two markers on one comment line say nothing certain: reported, and no region opens, so the writer
# after it stays reported and the end after that has no begin.
# config-notify-lint: reference begin, config-notify-lint: reference end # expect: notify-marker
kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
# config-notify-lint: reference end # expect: notify-marker
