#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fixture of config-notify-lint.py --tests (tools/checks/tests/run.sh): a reference region that is
# never closed is reported, and so are the writers after it: a stray begin hides nothing. Not a
# script to run.
set -euo pipefail
# config-notify-lint: reference begin # expect: notify-marker
kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
echo finished
