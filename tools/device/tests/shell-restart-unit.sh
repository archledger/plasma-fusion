#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Unit test of fusion-config.sh's shell restart through Plasma's systemd unit: setup restarts
# plasmashell twice in one run, and Plasma's plasma-plasmashell.service allows three starts a minute
# (StartLimitBurst=3, StartLimitIntervalSec=1min, Plasma 6.8.4 on Fedora 44). Two setup runs in a
# minute hit the limit and left the session without a shell until the next login (2026-12-09,
# release VM). The functions are taken out of fusion-config.sh as they are and run against a
# stand-in systemctl that keeps the unit's start count as systemd does: a start past the limit
# fails with start-limit-hit, and reset-failed flushes the count (systemd.unit(5),
# StartLimitIntervalSec=). Test tooling only.
#
#   shell-restart-unit.sh BASE
#
# BASE is a scratch directory of its own; it is emptied first.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TOOL=$HERE/../fusion-config.sh
BASE=${1:?scratch directory}
BASE=$(realpath -m -- "$BASE")
case $BASE in / | /tmp | "$HOME" | "$HERE"* | "$(realpath -m -- "$HERE/../../..")") echo "give a scratch directory of its own, not $BASE" >&2; exit 2 ;; esac
rm -rf "${BASE:?}" && mkdir -p "$BASE/bin"
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }

cat >"$BASE/bin/systemctl" <<'EOF'
#!/bin/bash
# systemctl --user VERB UNIT, for plasma-plasmashell.service: three starts allowed until reset-failed.
[ "$1" = --user ] && shift
echo "$*" >>"$STUB_STATE/calls"
starts=$(cat "$STUB_STATE/starts" 2>/dev/null || echo 0)
case $1 in
  reset-failed) echo 0 >"$STUB_STATE/starts" ;;
  start | restart)
    if [ "$starts" -ge 3 ]; then
      echo "Job for plasma-plasmashell.service failed because start of the service was attempted too often." >&2
      echo down >"$STUB_STATE/shell"
      exit 1
    fi
    echo $((starts + 1)) >"$STUB_STATE/starts"
    echo up >"$STUB_STATE/shell" ;;
  stop) echo down >"$STUB_STATE/shell" ;;
esac
exit 0
EOF
chmod +x "$BASE/bin/systemctl"

LIB=$BASE/lib.sh
{
  for fn in reset_shell_start_limit stop_plasmashell start_plasmashell restart_plasmashell; do
    awk -v n="$fn" '
      $0 ~ "^" n "\\(\\) \\{" { on = 1; print; next }
      on { print } on && /^}/ { exit }' "$TOOL"
  done
  # What the restart waits on, answered at once: the shell is this session's unit and has its name.
  cat <<'EOF'
shell_is_systemd_unit() { return 0; }
shell_settle() { :; }
has_name() { [ "$(cat "$STUB_STATE/shell" 2>/dev/null)" = up ]; }
wait_panels() { :; }
sleep() { :; }
SHELL_VIA_UNIT=0 SHELL_ENV=() OUTSIDE=0 STATE=$STUB_STATE
EOF
} >"$LIB"
grep -q '^restart_plasmashell() {' "$LIB" || { echo "FAIL: restart_plasmashell was not found in fusion-config.sh"; exit 1; }

# Two setup runs in a row: four restarts, then a stop and a start (the layout reset's way).
state=$BASE/state
mkdir -p "$state"
: >"$state/calls"
echo 1 >"$state/starts" # the login's own start
echo up >"$state/shell"
rc=0
STUB_STATE=$state PATH=$BASE/bin:$PATH bash -c '
  set -euo pipefail
  . "$1"
  for _ in 1 2 3 4; do restart_plasmashell; done
  stop_plasmashell
  start_plasmashell
' _ "$LIB" >"$BASE/run.log" 2>&1 || rc=$?
if [ "$rc" = 0 ] && [ "$(cat "$state/shell")" = up ]; then
  ok "four restarts and a stop and start in a row leave a running shell"
else
  bad "the shell after four restarts and a stop and start: $(cat "$state/shell"), rc=$rc ($(tail -n 1 "$BASE/run.log"))"
fi
# Every start and restart of the unit comes right after a reset-failed of it, the stop-and-start
# path as much as the restarts.
unflushed=$(awk '/^(start|restart) / && prev !~ /^reset-failed plasma-plasmashell.service$/ { n++ } { prev = $0 } END { print n + 0 }' "$state/calls")
starts=$(grep -c -E '^(start|restart) ' "$state/calls" || true) # grep -c exits 1 on a count of 0
if [ "$unflushed" = 0 ] && [ "$starts" = 5 ]; then
  ok "each of the five starts is preceded by a reset of the unit's start count"
else
  bad "$unflushed of $starts starts without a reset-failed right before: $(tr '\n' ';' <"$state/calls")"
fi

echo "shell-restart-unit: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
