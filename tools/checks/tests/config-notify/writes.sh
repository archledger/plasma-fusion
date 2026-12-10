#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fixture of config-notify-lint.py (tools/checks/tests/run.sh): the lines with an expect comment
# must be reported, no other line. Shell quoting: a backslash escapes the next character outside
# quotes and inside double quotes, never inside single quotes. Not a script to run.
set -euo pipefail
printf '%s\n' "a\" # b"; kwriteconfig6 --notify --file kwinrc --group Input --key TabletMode on # expect: notify-writer
printf '%s\n' "a\\" # kwriteconfig6 --notify in a comment after an escaped backslash
printf '%s\n' 'a\' # kwriteconfig6 --notify in a comment: a backslash in single quotes is literal
echo \# kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
echo finished # kwriteconfig6 --notify in a trailing comment
