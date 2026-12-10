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
#      three keys, all three written, and nothing sent after a write that failed; pfv_notify's path
#      for a file name with '-', and no signal for a non-ASCII name;
#   2. the notification arrives on a busy machine: ROUNDS switches of Reduce Motion (pfv_anim 0 and
#      1 in turn), each run on one CPU shared with a busy loop (checked to be running before and
#      after them), and every one is seen on the bus.
#      kwriteconfig6 --notify, which the switches used before, queues its signal for Qt D-Bus's
#      own thread and exits, and there it lost some (issue #275); the same rounds with it are
#      reported for comparison, not judged.
#
#   notify-test.sh [--rounds N] [--cpu N] [--vsession FILE] [--work DIR]
#   (default 60 rounds on CPU 0, the repository's tools/vsession/vsession.sh,
#   <repo>/build/tests/notify-test)
# Needs dbus-run-session, dbus-monitor, kwriteconfig6, kreadconfig6, busctl, taskset and timeout.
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
for tool in dbus-run-session dbus-monitor kwriteconfig6 kreadconfig6 busctl taskset timeout od \
  flock realpath; do
  command -v "$tool" >/dev/null || { echo "notify-test: $tool is missing" >&2; exit 2; }
done
taskset -c "$CPU" true 2>/dev/null || { echo "notify-test: cannot run on CPU $CPU" >&2; exit 2; }
# Lexically normalised, so the lock file sits next to WORK, outside what is deleted: a second run on
# the same work directory is refused instead of deleting the first one's files.
WORK=$(realpath -m -s -- "$WORK")
mkdir -p "$(dirname "$WORK")"
exec 9>"$WORK.lock"
flock -n 9 || { echo "notify-test: another run uses $WORK" >&2; exit 2; }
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
# Not errexit: a check or a tool that fails is recorded as a FAIL line and the remaining checks
# still run; the end marker at the bottom tells a complete run from one that stopped early.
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
dbus-monitor --session "type='signal',interface='org.kde.kconfig.notify'" \
  "type='signal',interface='org.plasmafusion.NotifyTest'" >"$MON" 2>&1 &
mon=$!
hog=''
# Neither the monitor nor the busy loop may outlive this shell, however it ends: an asynchronous
# command of a non-interactive shell ignores Ctrl-C, and dbus-run-session does not stop it.
trap 'kill ${hog:+"$hog"} "$mon" 2>/dev/null' EXIT
# The monitor listens once it has printed a sentinel signal sent after it started.
for ((i = 0; i < 50; i++)); do
  busctl --user emit /ready org.plasmafusion.NotifyTest Ready 2>/dev/null
  grep -q 'member=Ready' "$MON" && break
  sleep 0.2
done
if ! grep -q 'member=Ready' "$MON"; then
  echo "FAIL the bus monitor listens (monitor.txt)" >>"$CHK"
  exit 1
fi
count() { grep -c 'member=ConfigChanged' "$MON"; }
# Wait (max 5 s) until the monitor has seen N signals; prints how many it saw.
seen() {
  local i
  for ((i = 0; i < 50; i++)); do [ "$(count)" -ge "$1" ] && break; sleep 0.1; done
  count
}
# dbus-monitor writes a message's header line and its arguments separately, so a header can be
# in the file before its body. A sentinel sent after that header is printed after the whole
# message: once it is there, every record before it is complete.
complete() {
  local n i
  n=$(grep -c 'member=Ready' "$MON")
  busctl --user emit /ready org.plasmafusion.NotifyTest Ready 2>/dev/null
  for ((i = 0; i < 50; i++)); do
    [ "$(grep -c 'member=Ready' "$MON")" -gt "$n" ] && return 0
    sleep 0.1
  done
  return 1
}
# The last ConfigChanged as dbus-monitor printed it (sentinels skipped), without its sender,
# serial and time.
last_signal() {
  local head='^signal time=[0-9.]+ sender=[^ ]+ -> destination=(\(null destination\)|[^ ]+)'
  awk '/^signal / { if (h ~ /member=ConfigChanged/) last = s; s = ""; h = $0 }
    { s = s $0 "\n" } END { if (h ~ /member=ConfigChanged/) last = s; printf "%s", last }' "$MON" |
    sed -E "1s/$head serial=[0-9]+ //"
}
flat() { tr '\n' ' ' <<<"$1"; }
same() { [ -n "$1" ] && [ "$1" = "$2" ]; }
# The last call sent exactly one signal, and it is REF (the last signal alone could be REF itself).
sent_as() { [ "$got" = 1 ] && same "$1" "$sig"; }
# A switch as the session shell has it: its own shell, so nothing here leaks into the next.
switch() { bash -c '. "$1"; shift; "$@"' _ "$WORK/switches.sh" "$@"; }
# The same with IFS=$'\n\t', the strict-mode idiom some scenarios set.
switch_ifs() { bash -c 'IFS=$2; . "$1"; shift 2; "$@"' _ "$WORK/switches.sh" $'\n\t' "$@"; }
# config-notify-lint: reference begin (the old writer, to compare with)
# The signal kwriteconfig6 --notify sends for a write of FILE GROUP KEY VALUE, on an idle CPU.
# Each try is a real change, the key deleted first without --notify: KConfig sends nothing for
# a value the file already holds, so writing it again could never replace a lost signal.
reference() {
  local n try
  for try in 1 2 3; do
    kwriteconfig6 --file "$1" --group "$2" --key "$3" --delete
    n=$(count)
    kwriteconfig6 --notify --file "$1" --group "$2" --key "$3" "$4"
    [ "$(seen $((n + 1)))" -gt "$n" ] && { complete; last_signal; return 0; }
  done
  return 1
}
# config-notify-lint: reference end
# One switch call (FN ARGS...): how many notifications it sent, and the last one.
call() {
  local n
  n=$(count)
  "$@"
  got=$(( $(seen $((n + 1))) - n ))
  complete
  sig=$(last_signal)
}

# 1. What each switch writes and sends.
# config-notify-lint: reference begin (the old writer, to compare with)
ref=$(reference kdeglobals KDE AnimationDurationFactor 0.5) ||
  info "kwriteconfig6 --notify sent no reference signal in three tries"
call switch pfv_anim 0
check "pfv_anim sends one notification ($got)" [ "$got" = 1 ]
check "  the one kwriteconfig6 --notify sends for the same write ($(flat "$sig"))" \
  sent_as "$ref"
v=$(kreadconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor)
check "  and writes kdeglobals [KDE] AnimationDurationFactor=0 ('$v')" [ "$v" = 0 ]
call switch_ifs pfv_anim 0.5
check "with IFS=\$'\\n\\t' pfv_anim still sends it ($got: $(flat "$sig"))" sent_as "$ref"

ref=$(reference kwinrc Input TabletMode off) ||
  info "kwriteconfig6 --notify sent no reference signal in three tries"
call switch pfv_tablet on
check "pfv_tablet sends one notification ($got)" [ "$got" = 1 ]
check "  the one kwriteconfig6 --notify sends for the same write ($(flat "$sig"))" \
  sent_as "$ref"
# config-notify-lint: reference end
v=$(kreadconfig6 --file kwinrc --group Input --key TabletMode)
check "  and writes kwinrc [Input] TabletMode=on ('$v')" [ "$v" = on ]

call switch pfv_font 13
keys=$(sed -n 's/^ *array of bytes "\(.*\)"$/\1/p' <<<"$sig" | tr '\n' ' ')
check "pfv_font sends one notification ($got)" [ "$got" = 1 ]
check "  on /kdeglobals ($(flat "$sig"))" \
  grep -q 'path=/kdeglobals; interface=org.kde.kconfig.notify; member=ConfigChanged' <<<"$sig"
check "  naming the group General" grep -q 'string "General"' <<<"$sig"
check "  and the three keys ($keys)" [ "$keys" = "font menuFont toolBarFont " ]
for k in font menuFont toolBarFont; do
  v=$(kreadconfig6 --file kdeglobals --group General --key "$k")
  check "  and writes the size into $k ($v)" grep -q ',13,' <<<"$v"
done
# A write that fails ends the switch with its status, and nothing is sent for the keys before it.
real=$(command -v kwriteconfig6)
mkdir -p "$WORK/failing"
printf '#!/bin/bash\nfor a; do [ "$a" = menuFont ] && exit 1; done\nexec %q "$@"\n' "$real" \
  >"$WORK/failing/kwriteconfig6"
chmod 755 "$WORK/failing/kwriteconfig6"
n=$(count)
PATH="$WORK/failing:$PATH" switch pfv_font 14
rc=$?
sleep 0.5
sent=$(( $(count) - n ))
check "pfv_font stops at a failed write and sends nothing (exit $rc, $sent sent)" \
  [ "$((rc != 0)) $sent" = "1 0" ]

# KConfig's path for a file name with characters D-Bus paths do not allow.
# config-notify-lint: reference begin (the old writer, to compare with)
ref=$(reference plasma-localerc Formats LANG C.UTF-8) ||
  info "kwriteconfig6 --notify sent no reference signal in three tries"
# config-notify-lint: reference end
call switch pfv_notify plasma-localerc Formats LANG
check "pfv_notify plasma-localerc sends what KConfig sends ($got: $(flat "$sig"))" \
  sent_as "$ref"
n=$(count)
switch pfv_notify 'kd€globals' KDE AnimationDurationFactor 2>/dev/null
rc=$?
sleep 0.5
sent=$(( $(count) - n ))
check "pfv_notify refuses a non-ASCII file name and sends nothing (exit $rc, $sent sent)" \
  [ "$rc $sent" = "2 0" ]

# 2. On a busy machine: each switch on one CPU with a busy loop, which `timeout` also bounds.
timeout $((ROUNDS * 10 + 120)) taskset -c "$CPU" sh -c 'while :; do :; done' &
hog=$!
sleep 0.2
# Without it the rounds below would run on an idle CPU and pass without testing anything.
check "the busy loop runs on CPU $CPU" kill -0 "$hog"
n=$(count)
for ((i = 1; i <= ROUNDS; i++)); do
  taskset -c "$CPU" bash -c '. "$1"; pfv_anim "$2"' _ "$WORK/switches.sh" $((i % 2))
done
got=$(( $(seen $((n + ROUNDS))) - n ))
check "on a busy CPU every switch reached the bus ($got of $ROUNDS)" [ "$got" = "$ROUNDS" ]
check "  the busy loop still ran after the rounds" kill -0 "$hog"
# config-notify-lint: reference begin (the old writer, to compare with)
n=$(count)
for ((i = 1; i <= ROUNDS; i++)); do
  taskset -c "$CPU" kwriteconfig6 --notify --file kdeglobals --group KDE \
    --key AnimationDurationFactor $((i % 2))
done
old=$(( $(seen $((n + ROUNDS))) - n ))
if [ "$old" = "$ROUNDS" ]; then
  info "kwriteconfig6 --notify on that busy CPU: $ROUNDS of $ROUNDS reached the bus" \
    "(the race was not reproduced on this host this time)"
else
  info "for comparison, kwriteconfig6 --notify on that busy CPU: $old of $ROUNDS reached the bus"
fi
# config-notify-lint: reference end
echo "END all parts ran" >>"$CHK"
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
# A run that stopped early has fewer checks, all of which may have passed: it must not pass.
if ! grep -qx 'END all parts ran' "$WORK/checks.txt"; then
  echo "notify-test: the run stopped before its end ($passed passed, $failed failed; run.log)"
  exit 1
fi
echo "notify-test: $passed passed, $failed failed"
[ "$failed" = 0 ] && [ "$passed" -gt 0 ]
