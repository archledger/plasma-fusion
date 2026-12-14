#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# tools/checks/arch-repo-alive.sh against a fake gh (arch-repo-alive/gh): for each state of the
# Arch repository's watch and age of its last successful run, the exit status, the one line the
# script prints and how many reads it made. run.sh runs it with the lints' self-tests.
#   bash tools/checks/tests/arch-repo-alive-test.sh
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT=$(cd "$HERE/.." && pwd)/arch-repo-alive.sh
REPO=archledger/plasma-fusion-full-arch
bin=$(mktemp -d)
trap 'rm -rf "$bin"' EXIT
cp "$HERE/arch-repo-alive/gh" "$bin/gh"
chmod 755 "$bin/gh"
export PATH="$bin:$PATH" FAKE_GH_LOG="$bin/calls"
# The script must never reach the real gh: stop before any case unless this PATH resolves gh to
# the fake.
if [ "$(command -v gh || true)" != "$bin/gh" ]; then
  echo "FAIL arch-repo-alive: gh resolves to '$(command -v gh || true)', not the fake"
  exit 1
fi

ago() {  # HOURS: that long before now, as GitHub writes a run's updated_at
  date -u -d "@$(($(date -u +%s) - $1 * 3600))" +%Y-%m-%dT%H:%M:%SZ
}

fail=0
# NAME STATE RUN STATUS LINE READS ARG...: the fake's state and last success (see its header), then
# the expected exit status, stdout and number of gh reads for the script run with ARG...
check() {
  local name=$1 state=$2 run=$3 want_status=$4 want_line=$5 want_reads=$6 got status=0 reads
  shift 6
  : >"$FAKE_GH_LOG"
  got=$(FAKE_GH_STATE=$state FAKE_GH_RUN=$run bash "$SCRIPT" "$@" 2>/dev/null) || status=$?
  reads=$(wc -l <"$FAKE_GH_LOG")
  if [ "$status" = "$want_status" ] && [ "$got" = "$want_line" ] && [ "$reads" = "$want_reads" ]
  then
    echo "ok   arch-repo-alive: $name"
  else
    echo "FAIL arch-repo-alive: $name"
    echo "     got exit $status, $reads reads, '$got'"
    echo "     expected exit $want_status, $want_reads reads, '$want_line'"
    fail=1
  fi
}

check "active, last success 1 h ago" active "$(ago 1)" 0 \
  "the watch is active; its last successful run ended 1 h ago" 2 "$REPO"
check "disabled for inactivity is an alarm" disabled_inactivity error 1 \
  "the watch is disabled (disabled_inactivity)" 1 "$REPO"
# Ruling R81: the owner keeps the watch off until the test lanes exist. That is no alarm, and the
# age of its last run is not asked (the fake would fail that read).
check "paused by a maintainer is no alarm" disabled_manually error 0 \
  "the watch is paused by a maintainer (disabled_manually)" 1 "$REPO"
check "7 h since the last success" active "$(ago 7)" 1 \
  "no successful watch run for 7 h" 2 "$REPO"
check "7 h with MAX_HOURS 8" active "$(ago 7)" 0 \
  "the watch is active; its last successful run ended 7 h ago" 2 "$REPO" 8
check "no successful run at all" active "" 1 \
  "no successful watch run on main" 2 "$REPO"
check "API error reading the state" error error 1 \
  "cannot read the watch's state from GitHub" 1 "$REPO"
check "API error reading the runs" active error 1 \
  "cannot read the watch's runs from GitHub" 2 "$REPO"
check "no REPO is a usage error" active "$(ago 1)" 2 "" 0
check "MAX_HOURS 0 is a usage error" active "$(ago 1)" 2 "" 0 "$REPO" 0
exit "$fail"
