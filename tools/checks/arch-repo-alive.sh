#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Is the Arch repository's watch still running? The hourly watch of the full profile's Arch
# repository (REPO's .github/workflows/watch.yml) reports the conditions it finds (failed builds,
# refusals) as issues there, but a run that fails, or a watch that no longer runs, reports nothing
# there: for example once GitHub has disabled its schedule for inactivity. This reads the
# workflow's state and its newest successful run on main, and says in one line on stdout whether
# the watch is alive; plasma-watch.yml's arch-repo job keeps one issue from that line
# (docs/parts/ci.md).
#
#   tools/checks/arch-repo-alive.sh REPO [MAX_HOURS]
#
# Exit 0: the watch is active and its newest successful run ended less than MAX_HOURS ago
# (default 6), or a maintainer paused it (disabled_manually, ruling R81: the owner keeps it off
# until the test lanes exist, which is no alarm, so the age is not asked then). Exit 1: any other
# state, no successful run that recent, or GitHub could not be read (gh's message goes to
# stderr). Exit 2: usage.
set -euo pipefail

usage() {
  echo "usage: arch-repo-alive.sh OWNER/NAME [MAX_HOURS]" >&2
  exit 2
}
[ $# -ge 1 ] && [ $# -le 2 ] || usage
repo=$1
max_hours=${2:-6}
[[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage
[[ $max_hours =~ ^[1-9][0-9]*$ ]] || usage

workflow=repos/$repo/actions/workflows/watch.yml
if ! state=$(gh api "$workflow" --jq .state); then
  echo "cannot read the watch's state from GitHub"
  exit 1
fi
case $state in
  active) ;;
  disabled_manually)
    echo "the watch is paused by a maintainer (disabled_manually)"
    exit 0
    ;;
  *)
    echo "the watch is disabled ($state)"
    exit 1
    ;;
esac

# Runs on other branches do not count: the watch's jobs run on main only. updated_at is when the
# run ended.
if ! last=$(gh api "$workflow/runs?branch=main&status=success&per_page=1" \
  --jq '.workflow_runs[0].updated_at // empty'); then
  echo "cannot read the watch's runs from GitHub"
  exit 1
fi
if [ -z "$last" ]; then
  echo "no successful watch run on main"
  exit 1
fi
if ! ended=$(date -u -d "$last" +%s 2>/dev/null); then
  echo "cannot read the end of the watch's last successful run ($last)"
  exit 1
fi
age=$(($(date -u +%s) - ended))
hours=$((age / 3600))
if [ "$age" -ge $((max_hours * 3600)) ]; then
  echo "no successful watch run for $hours h"
  exit 1
fi
echo "the watch is active; its last successful run ended $hours h ago"
