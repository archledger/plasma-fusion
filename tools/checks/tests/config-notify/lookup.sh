#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fixture of config-notify-lint.py (tools/checks/tests/run.sh): the lines with an expect comment
# must be reported, no other line. The fallback is allowed once, inside config_write(), which runs
# the helper; a second one there and a pass-through wrapper elsewhere in the same file are not.
# Not a script to run.
set -euo pipefail
config_write() {
  local tool=$HOME/.local/libexec/plasma-fusion/plasma-fusion-config-write
  if [ -x "$tool" ]; then
    "$tool" "$@"
    return
  fi
  kwriteconfig6 --notify "$@"
  kwriteconfig6 --notify "$@" # expect: notify-writer
}
kw() { kwriteconfig6 --notify "$@"; } # expect: notify-writer
config_write --file kwinrc --group Input --key TabletMode on
kw --file kwinrc --group Input --key TabletMode on
