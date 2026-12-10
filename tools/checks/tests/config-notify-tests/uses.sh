#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fixture of config-notify-lint.py --tests with allow.txt (tools/checks/tests/run.sh): the lines
# with an expect comment must be reported, no other line. A use of kwriteconfig6 --notify is
# reported unless allow.txt lists this file and the line's trimmed text; a comment that names the
# writer, as this one does, is no use. Not a script to run.
set -euo pipefail
kwriteconfig6 --file kwinrc --group Input --key TabletMode on && pfv_notify kwinrc Input TabletMode
kwriteconfig6 --notify --file kdeglobals --group KDE --key AnimationDurationFactor "$1"
echo "the same line twice in one file: allow.txt lists it twice"
kwriteconfig6 --notify --file kdeglobals --group KDE --key AnimationDurationFactor "$1"
    taskset -c 0 kwriteconfig6 --notify --file kwinrc --key K v
kwriteconfig6 --notify --file kwinrc --group Input --key TabletMode on # expect: notify-writer
echo "kwriteconfig6 --notify in a string is a use too" # expect: notify-writer
