#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# How the shell callers find plasma-fusion-config-write (docs/parts/config-write.md): config_write()
# of tools/device/fusion-config.sh, tools/device/fusion-restore.sh, tools/pen/pen-defaults.sh and
# packages/powerfx/plasma-fusion-powerfx, cut from the scripts as they are and run in a throw-away
# HOME, at the script's place in a scratch tree, with stand-ins that record their arguments:
#   - the user's copy (~/.local/libexec/plasma-fusion) gets the arguments exactly as given; when
#     it fails, its exit status is config_write's and nothing else writes (no fallback, no retry);
#   - the power tiers take the copy next to the script before it, the setup tools the source
#     tree's copy when none is installed;
#   - with no helper anywhere, kwriteconfig6 gets --notify and the same arguments and its exit
#     status is config_write's: the setting is never left unwritten (a partial build, a per-user
#     copy over an older package).
# The cases that need no installed helper are skipped, with a note, on a system that has one.
#
#   packages/config-write/tests/lookup-unit.sh WORKDIR    (a new directory; removed at the end)
#
# Exit status: 0 every case passed, 1 one failed, 2 setup error.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
W=${1:?work directory}
[ -e "$W" ] && { echo "lookup-unit: $W exists; give a new directory" >&2; exit 2; }
mkdir -p "$W"
W=$(cd "$W" && pwd)
trap 'rm -rf "$W"' EXIT

PASS=0 FAIL=0 SKIP=0
SYSTEM_HELPER=
for d in /usr/local/libexec/plasma-fusion /usr/libexec/plasma-fusion /usr/lib/plasma-fusion \
  /run/current-system/sw/libexec/plasma-fusion; do
  [ -x "$d/plasma-fusion-config-write" ] && SYSTEM_HELPER=$d/plasma-fusion-config-write
done

# A stand-in: writes its name and its arguments, NUL-separated, to $PF_TEST_OUT and exits with
# $PF_TEST_STATUS (0 by default).
standin() { # FILE NAME
  mkdir -p "$(dirname "$1")"
  cat >"$1" <<EOF
#!/bin/sh
printf '%s\0' $2 "\$@" >"\$PF_TEST_OUT"
exit "\${PF_TEST_STATUS:-0}"
EOF
  chmod +x "$1"
}
# A function of a script, by name: from "NAME() {" to the first "}" at the start of a line.
function_of() { # SCRIPT NAME
  awk -v n="$2" '$0 ~ "^" n "\\(\\) \\{" { on = 1 } on { print } on && /^}/ { exit }' "$1"
}
helper_dirs_of() { # SCRIPT: the HELPER_DIRS=( ... ) assignment
  awk '/^HELPER_DIRS=\(/ { on = 1 } on { print } on && /\)$/ { exit }' "$1"
}

# The scratch tree of a case: the script's library at the script's place, so that its own lookups
# (next to the script, the source tree's packages/config-write) resolve inside the case.
# make_case NAME -> CASE (directory), LIB (library), ARG0 (the script's $0)
make_case() {
  local script=$1 rel=$2 name
  name=$(basename "$rel")
  CASE=$W/$3
  mkdir -p "$CASE/home" "$CASE/bin" "$CASE/$(dirname "$rel")"
  LIB=$CASE/$(dirname "$rel")/$name.lib
  ARG0=$CASE/$rel
  standin "$CASE/bin/kwriteconfig6" kwriteconfig6
  {
    echo 'note() { printf "  %s\n" "$*" >&2; }'
    echo 'die() { printf "die: %s\n" "$*" >&2; exit 1; }'
    echo 'log() { printf "log: %s\n" "$*" >&2; }'
    printf 'HERE=%q\n' "$(dirname "$ARG0")"
    case $name in
      fusion-config.sh | fusion-restore.sh) helper_dirs_of "$script"; function_of "$script" helper_path ;;
    esac
    function_of "$script" config_write
  } >"$LIB"
  grep -q '^config_write() {' "$LIB" || { echo "lookup-unit: no config_write() in $script" >&2; exit 2; }
}
# run_case [STATUS] -> GOT (recorded words joined by |), RC
ARGS=(--file kcminputrc --group ButtonRebinds --group "Wacom HID 534D Pen" --key 331 -- "it's \"\$x\" a b")
run_case() {
  local status=${1:-0}
  rm -f "$CASE/out"
  RC=0
  env -i PATH="$CASE/bin:/usr/bin:/bin" HOME="$CASE/home" PF_TEST_OUT="$CASE/out" PF_TEST_STATUS="$status" \
    bash -c '. "$1"; shift; config_write "$@"' "$ARG0" "$LIB" "${ARGS[@]}" 2>"$CASE/err" || RC=$?
  GOT=
  [ -f "$CASE/out" ] && GOT=$(tr '\0' '|' <"$CASE/out")
  return 0
}
want_words() { local IFS='|'; printf '%s|' "$@"; }
check() { # DESCRIPTION WANT_STATUS WORD...
  local desc=$1 rc=$2 want
  shift 2
  want=$(want_words "$@")
  if [ "$RC" = "$rc" ] && [ "$GOT" = "$want" ]; then
    PASS=$((PASS + 1)); echo "PASS $desc"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $desc: exit $RC (want $rc), got '$GOT', want '$want'; $(tr '\n' ' ' <"$CASE/err")"
  fi
}
skip() { SKIP=$((SKIP + 1)); echo "SKIP $1 (installed: $SYSTEM_HELPER)"; }

for spec in tools/device/fusion-config.sh tools/device/fusion-restore.sh tools/pen/pen-defaults.sh \
  packages/powerfx/plasma-fusion-powerfx; do
  script=$ROOT/$spec name=$(basename "$spec")
  # The user's copy.
  make_case "$script" "$spec" "$name-user"
  standin "$CASE/home/.local/libexec/plasma-fusion/plasma-fusion-config-write" user
  run_case
  check "$name: the user's copy gets the arguments as given" 0 user "${ARGS[@]}"
  # A helper that is there but fails is not followed by kwriteconfig6 (the stand-ins write the same
  # record, so a fallback after it would show as kwriteconfig6's).
  run_case 2
  check "$name: a failing helper's exit status, and no write after it" 2 user "${ARGS[@]}"
  if [ "$name" = plasma-fusion-powerfx ]; then
    # The copy installed with the script comes first.
    standin "$(dirname "$ARG0")/plasma-fusion-config-write" beside
    run_case
    check "$name: the copy next to the script before the user's" 0 beside "${ARGS[@]}"
  else
    # The source tree's copy, when none is installed.
    make_case "$script" "$spec" "$name-source"
    standin "$CASE/packages/config-write/plasma-fusion-config-write" source
    run_case
    if [ -n "$SYSTEM_HELPER" ]; then skip "$name: the source tree's copy"; else
      check "$name: the source tree's copy when none is installed" 0 source "${ARGS[@]}"
    fi
  fi
  # No helper anywhere: kwriteconfig6 --notify, the same arguments, its exit status.
  make_case "$script" "$spec" "$name-none"
  if [ -n "$SYSTEM_HELPER" ]; then skip "$name: no helper"; continue; fi
  # config-notify-lint: reference begin (the fallback's writer, as the callers run it)
  run_case
  check "$name: no helper: kwriteconfig6 --notify with the same arguments" 0 kwriteconfig6 --notify "${ARGS[@]}"
  grep -q 'plasma-fusion-config-write is not installed' "$CASE/err" ||
    { FAIL=$((FAIL + 1)); echo "FAIL $name: no helper: nothing said on standard error or in the log"; }
  run_case 2
  check "$name: no helper: kwriteconfig6's exit status is config_write's" 2 kwriteconfig6 --notify "${ARGS[@]}"
  # config-notify-lint: reference end
done
echo "lookup-unit: $PASS passed, $FAIL failed, $SKIP skipped"
[ "$FAIL" = 0 ]
