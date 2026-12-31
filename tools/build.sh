#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Build every part into a HOME tree (default: stage/home), ready to copy to a user's HOME.
#
#   tools/build.sh [PART...]     build all parts, or only the named ones (e.g. "icons plasma-style")
#
# Each part is tools/build.d/NN-<part>.sh. It receives ROOT (repository root) and STAGE (the HOME
# tree) in the environment and writes only below $STAGE in the paths docs/PLAN.md assigns to it.
#
# Before the parts, the QML checks in tools/checks/ run over packages/: motion-lint.sh (literal
# durations, endless loops, animations without a duration; EFFECTS.md 6.2), a11y-lint.py
# (interactive items without an accessible name; GAPS.md G25), id-scope-lint.py (an id used
# outside the component that declares it, a ReferenceError at run time) and qml-compile.sh (every
# QML and JavaScript source file compiles with this machine's Qt; skipped without its compiler),
# then config-notify-lint.py over what the packages install (no setting written with kwriteconfig6
# --notify, which loses its change notification; docs/parts/config-write.md) and, with --tests,
# over the test code (a test that writes with it fails at random on a busy machine;
# docs/parts/testing.md).
# PF_LINTS=fail (default: stop on a finding), warn (list the findings, build anyway) or off.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
STAGE=${STAGE:-$ROOT/stage/home}
export ROOT STAGE
shopt -s nullglob

contains() {
  local name=$1 candidate
  shift
  for candidate in "$@"; do
    if [ "$candidate" = "$name" ]; then return 0; fi
  done
  return 1
}

scripts=("$ROOT"/tools/build.d/*.sh)
parts=()
for script in "${scripts[@]}"; do
  part=${script##*/}
  part=${part%.sh}
  parts+=("${part#*-}")
done
for requested in "$@"; do
  if ! contains "$requested" "${parts[@]}"; then
    printf "build.sh: unknown part '%s'\n" "$requested" >&2
    exit 2
  fi
done

mkdir -p "$STAGE"
lints=${PF_LINTS:-fail}
case "$lints" in
  off) ;;
  warn|fail)
    flag=(); [ "$lints" = warn ] && flag=(--warn)
    echo "== checks ($lints)"
    failed=0
    bash "$ROOT/tools/checks/motion-lint.sh" "${flag[@]}" "$ROOT/packages" || failed=1
    python3 "$ROOT/tools/checks/a11y-lint.py" "${flag[@]}" "$ROOT/packages" || failed=1
    python3 "$ROOT/tools/checks/id-scope-lint.py" "${flag[@]}" "$ROOT/packages" || failed=1
    python3 "$ROOT/tools/checks/calendar-tile.py" "${flag[@]}" "$ROOT/packages" || failed=1
    bash "$ROOT/tools/checks/qml-compile.sh" "${flag[@]}" "$ROOT/packages" || failed=1
    # Its own scope: what the packages install, the setup tools and the packaging too.
    python3 "$ROOT/tools/checks/config-notify-lint.py" "${flag[@]}" || failed=1
    python3 "$ROOT/tools/checks/config-notify-lint.py" "${flag[@]}" --tests || failed=1
    [ "$failed" = 0 ] || { echo "build.sh: the checks found problems (PF_LINTS=$lints); nothing was built" >&2; exit 1; }
    ;;
  *) echo "build.sh: PF_LINTS must be warn, fail or off (not '$lints')" >&2; exit 2 ;;
esac
for i in "${!scripts[@]}"; do
  part=${parts[i]}
  if [ $# -gt 0 ] && ! contains "$part" "$@"; then continue; fi
  echo "== $part"
  bash "${scripts[i]}"
done
