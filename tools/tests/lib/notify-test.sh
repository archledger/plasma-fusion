#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Self-test of vsession.sh's settings switches (pfv_anim, pfv_tablet, pfv_font and pfv_notify,
# cut from vsession.sh) on a private session bus (dbus-run-session) with a throw-away HOME; no
# session, nothing of the logged-in desktop is read or written.
#   1. each switch writes its setting and sends the change notification KConfig sends for it:
#      for pfv_anim and pfv_tablet the same signal, body included, that kwriteconfig6 --notify
#      sends for the same write (as dbus-monitor prints it); for pfv_font one signal naming its
#      three keys;
#   2. the notification arrives on a busy machine: ROUNDS switches of Reduce Motion (pfv_anim 0 and
#      1 in turn), each run on one CPU shared with a busy loop, and every one is seen on the bus.
#      kwriteconfig6 --notify, which the switches used before, queues its signal for Qt D-Bus's
#      own thread and exits, and there it lost some (issue #275); the same rounds with it are
#      reported for comparison, not judged.
#
#   notify-test.sh [--rounds N] [--cpu N] [--vsession FILE] [--work DIR]
#   (default 60 rounds on CPU 0, the repository's tools/vsession/vsession.sh,
#   <repo>/build/tests/notify-test)
# Needs dbus-run-session, dbus-monitor, kwriteconfig6, kreadconfig6, busctl and taskset.
# Exit status: 0 all checks passed, 1 a check failed, 2 setup error.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
ROUNDS=60
CPU=0
VS=$ROOT/tools/vsession/vsession.sh
WORK=$ROOT/build/tests/notify-test
usage() { echo "usage: notify-test.sh [--rounds N] [--cpu N] [--vsession FILE] [--work DIR]" >&2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --rounds) ROUNDS=${2:?}; shift 2 ;;
    --cpu) CPU=${2:?}; shift 2 ;;
    --vsession) VS=${2:?}; shift 2 ;;
    --work) WORK=${2:?}; shift 2 ;;
    *) usage; exit 2 ;;
  esac
done
if ! [[ $ROUNDS =~ ^[1-9][0-9]*$ && $CPU =~ ^[0-9]+$ ]]; then
  echo "notify-test: --rounds must be a positive number and --cpu a CPU number" >&2
  exit 2
fi
for tool in dbus-run-session dbus-monitor kwriteconfig6 kreadconfig6 busctl taskset od; do
  command -v "$tool" >/dev/null || { echo "notify-test: $tool is missing" >&2; exit 2; }
done
taskset -c "$CPU" true 2>/dev/null || { echo "notify-test: cannot run on CPU $CPU" >&2; exit 2; }
# The work directory is deleted first: only ever one this test made.
if [ -e "$WORK" ] && [ ! -e "$WORK/.notify-test" ]; then
  echo "notify-test: $WORK exists and is not a notify-test work directory" >&2
  exit 2
fi
rm -rf "$WORK"
mkdir -p "$WORK/home/.config" "$WORK/run"
touch "$WORK/.notify-test"
chmod 700 "$WORK/run"

# The switches as the session shell defines them: from the comment that opens them to pfv_tablet.
sed -n '/^# Settings switches for a running session/,/^pfv_tablet() /p' "$VS" >"$WORK/switches.sh"
if ! grep -q '^pfv_anim() ' "$WORK/switches.sh" || ! grep -q '^pfv_tablet() ' "$WORK/switches.sh"
then
  echo "notify-test: the settings switches were not found in $VS" >&2
  exit 2
fi

cat >"$WORK/inner.sh" <<'EOF'
set -uo pipefail
ROUNDS=$1; CPU=$2; WORK=$3
CHK=$WORK/checks.txt
: >"$CHK"
check() {
  local what=$1
  shift
  if "$@"; then echo "PASS $what"; else echo "FAIL $what"; fi >>"$CHK"
}
info() { echo "INFO $*" >>"$CHK"; }
MON=$WORK/monitor.txt
dbus-monitor --session "type='signal',interface='org.kde.kconfig.notify'" >"$MON" 2>&1 &
mon=$!
sleep 1
count() { grep -c 'member=ConfigChanged' "$MON"; }
# Wait (max 5 s) until the monitor has seen N signals; prints how many it saw.
seen() {
  local i
  for ((i = 0; i < 50; i++)); do [ "$(count)" -ge "$1" ] && break; sleep 0.1; done
  count
}
# The last signal as dbus-monitor printed it, without its sender, serial and time.
last_signal() {
  local head='^signal time=[0-9.]+ sender=[^ ]+ -> destination=(\(null destination\)|[^ ]+)'
  awk '/^signal / { s = "" } { s = s $0 "\n" } END { printf "%s", s }' "$MON" |
    sed -E "1s/$head serial=[0-9]+ //"
}
flat() { tr '\n' ' ' <<<"$1"; }
same() { [ -n "$1" ] && [ "$1" = "$2" ]; }
# A switch as the session shell has it: its own shell, so nothing here leaks into the next.
switch() { bash -c '. "$1"; shift; "$@"' _ "$WORK/switches.sh" "$@"; }
# The signal kwriteconfig6 --notify sends for a write (ARGS), on an idle CPU; the write is
# repeated should this one be lost too.
reference() {
  local n try
  for try in 1 2 3; do
    n=$(count)
    kwriteconfig6 --notify "$@"
    [ "$(seen $((n + 1)))" -gt "$n" ] && { last_signal; return 0; }
  done
  return 1
}

# 1. What each switch writes and sends.
ref=$(reference --file kdeglobals --group KDE --key AnimationDurationFactor 0.5) ||
  info "kwriteconfig6 --notify sent no reference signal in three tries"
n=$(count)
switch pfv_anim 0
got=$(( $(seen $((n + 1))) - n ))
sig=$(last_signal)
check "pfv_anim sends one notification ($got)" [ "$got" = 1 ]
check "  the one kwriteconfig6 --notify sends for the same write ($(flat "$sig"))" \
  same "$ref" "$sig"
v=$(kreadconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor)
check "  and writes kdeglobals [KDE] AnimationDurationFactor=0 ('$v')" [ "$v" = 0 ]

ref=$(reference --file kwinrc --group Input --key TabletMode off) ||
  info "kwriteconfig6 --notify sent no reference signal in three tries"
n=$(count)
switch pfv_tablet on
got=$(( $(seen $((n + 1))) - n ))
sig=$(last_signal)
check "pfv_tablet sends one notification ($got)" [ "$got" = 1 ]
check "  the one kwriteconfig6 --notify sends for the same write ($(flat "$sig"))" \
  same "$ref" "$sig"
v=$(kreadconfig6 --file kwinrc --group Input --key TabletMode)
check "  and writes kwinrc [Input] TabletMode=on ('$v')" [ "$v" = on ]

n=$(count)
switch pfv_font 13
got=$(( $(seen $((n + 1))) - n ))
sig=$(last_signal)
keys=$(sed -n 's/^ *array of bytes "\(.*\)"$/\1/p' <<<"$sig" | tr '\n' ' ')
check "pfv_font sends one notification ($got)" [ "$got" = 1 ]
check "  on /kdeglobals ($(flat "$sig"))" \
  grep -q 'path=/kdeglobals; interface=org.kde.kconfig.notify; member=ConfigChanged' <<<"$sig"
check "  naming the group General" grep -q 'string "General"' <<<"$sig"
check "  and the three keys ($keys)" [ "$keys" = "font menuFont toolBarFont " ]
v=$(kreadconfig6 --file kdeglobals --group General --key menuFont)
check "  and writes the size into the fonts ($v)" grep -q ',13,' <<<"$v"

# 2. On a busy machine: each switch on one CPU with a busy loop.
taskset -c "$CPU" sh -c 'while :; do :; done' &
hog=$!
n=$(count)
for ((i = 1; i <= ROUNDS; i++)); do
  taskset -c "$CPU" bash -c '. "$1"; pfv_anim "$2"' _ "$WORK/switches.sh" $((i % 2))
done
got=$(( $(seen $((n + ROUNDS))) - n ))
check "on a busy CPU every switch reached the bus ($got of $ROUNDS)" [ "$got" = "$ROUNDS" ]
n=$(count)
for ((i = 1; i <= ROUNDS; i++)); do
  taskset -c "$CPU" kwriteconfig6 --notify --file kdeglobals --group KDE \
    --key AnimationDurationFactor $((i % 2))
done
old=$(( $(seen $((n + ROUNDS))) - n ))
info "for comparison, kwriteconfig6 --notify on that busy CPU: $old of $ROUNDS reached the bus"
kill "$hog" "$mon" 2>/dev/null
wait 2>/dev/null
EOF

env -i PATH="$PATH" HOME="$WORK/home" XDG_CONFIG_HOME="$WORK/home/.config" \
  XDG_RUNTIME_DIR="$WORK/run" QT_QPA_PLATFORM=offscreen LANG=C.UTF-8 \
  dbus-run-session -- bash "$WORK/inner.sh" "$ROUNDS" "$CPU" "$WORK" >"$WORK/run.log" 2>&1 || true
if [ ! -s "$WORK/checks.txt" ]; then
  echo "notify-test: no checks ran (run.log)" >&2
  cat "$WORK/run.log" >&2
  exit 2
fi
cat "$WORK/checks.txt"
passed=$(grep -c '^PASS' "$WORK/checks.txt" || true)
failed=$(grep -c '^FAIL' "$WORK/checks.txt" || true)
echo "notify-test: $passed passed, $failed failed"
[ "$failed" = 0 ] && [ "$passed" -gt 0 ]
