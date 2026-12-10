#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Reduce Motion against the ambient wallpaper's drift in fresh private sessions (issue #275):
# scenario-reduce-motion.sh once in each session, one session after another, each new (an empty
# HOME with the wallpaper package, its own bus, KWin and plasmashell), so every switch is the first
# change of the setting in its session, about 8 s after an unlock, as in the release check that
# missed.
#
#   reduce-motion-sessions.sh [--sessions N] [--package DIR] [--load vm|host] [--cpus LIST]
#                             [--writer helper|kwriteconfig6] [--name NAME] [--work DIR]
#                             [--runner CMD]
#
#   --sessions N   how many sessions (default 10)
#   --package DIR  the built wallpaper package (default the stage's,
#                  <repo>/stage/home/.local/share/plasma/wallpapers/org.plasmafusion.ambient, else
#                  the installed /usr/share/plasma/wallpapers/org.plasmafusion.ambient); each
#                  session gets an instrumented copy (instrument.py) in its HOME, which Plasma
#                  prefers to the system's package
#   --load vm      (default) the release VMs' conditions: the session on four CPUs (--cpus, default
#                  the machine's last four) with Mesa's software renderer, so the drift keeps them
#                  busy; --load host: the machine as it is
#   --writer W     helper (default): vsession.sh's pfv_anim; kwriteconfig6: kwriteconfig6 --notify,
#                  as the 0.9.0 release check wrote it, which loses its notification on a busy
#                  machine (#275) - to see a miss and what each boundary saw
#   --name NAME    the vsession name (default ambient-rm: PFV_BASE/pfv-NAME, PFV_BASE default
#                  /var/tmp); the sessions reuse it, one at a time. A directory of that name this
#                  driver did not make is left alone (exit 2)
#   --work DIR     results (default <repo>/build/tests/ambient-reduce-motion)
#   --runner CMD   run each session with CMD NAME SCENARIO SIZE TIMEOUT instead of vsession.sh, and
#                  skip the session's tool checks: for the driver's own test
#                  (reduce-motion-sessions-test.sh)
# Each session holds one session slot of build/lead/vslot.sh where there is one
# (tools/tests/lib/common.sh; PFV_VSLOT). Results: WORK/session-N/ (checks.txt, timeline.log,
# monitor.txt, plasmashell.log, screenshots) and WORK/summary.txt. A session passes when it ran to
# the end and every check passed. Exit status: 0 every session passed, 1 one did not, 2 setup
# error.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../../../.." && pwd)
# shellcheck source=tools/tests/lib/common.sh
source "$ROOT/tools/tests/lib/common.sh"
SESSIONS=10; PKG=''; LOAD=vm; CPUS=''; WRITER=helper; NAME=ambient-rm; RUNNER=''
WORK=$ROOT/build/tests/ambient-reduce-motion
while [ $# -gt 0 ]; do
  case "$1" in
    --sessions|--package|--load|--cpus|--writer|--name|--work|--runner)
      [ $# -ge 2 ] || { echo "$1 needs a value" >&2; exit 2; } ;;
  esac
  case "$1" in
    --sessions) SESSIONS=$2; shift 2 ;;
    --package) PKG=$2; shift 2 ;;
    --load) LOAD=$2; shift 2 ;;
    --cpus) CPUS=$2; shift 2 ;;
    --writer) WRITER=$2; shift 2 ;;
    --name) NAME=$2; shift 2 ;;
    --work) WORK=$2; shift 2 ;;
    --runner) RUNNER=$2; shift 2 ;;
    -h|--help) sed -n '2,/^set -euo pipefail$/p' "$0" | sed '$d'; exit 0 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done
[[ $SESSIONS =~ ^[1-9][0-9]*$ ]] || { echo "--sessions must be a positive number" >&2; exit 2; }
case $LOAD in vm | host) ;; *) echo "--load is vm or host" >&2; exit 2 ;; esac
case $WRITER in
  helper | kwriteconfig6) ;;
  *) echo "--writer is helper or kwriteconfig6" >&2; exit 2 ;;
esac
[[ $NAME =~ ^[A-Za-z0-9._-]+$ ]] ||
  { echo "--name: letters, digits, '.', '_' and '-' only" >&2; exit 2; }
if [ -z "$PKG" ]; then
  PKG=$ROOT/stage/home/.local/share/plasma/wallpapers/org.plasmafusion.ambient
  [ -d "$PKG" ] || PKG=/usr/share/plasma/wallpapers/org.plasmafusion.ambient
fi
# A built package: the build copies the shared Motion.qml in; the source directory has none.
if [ ! -f "$PKG/contents/ui/Motion.qml" ] || [ ! -f "$PKG/metadata.json" ]; then
  echo "$PKG is not a built ambient wallpaper package (no contents/ui/Motion.qml)" >&2
  exit 2
fi
tools=(python3 flock realpath)
[ -n "$RUNNER" ] || tools+=(busctl dbus-monitor kwriteconfig6 kreadconfig6)
[ "$LOAD" = host ] || tools+=(taskset nproc)
for tool in "${tools[@]}"; do
  command -v "$tool" >/dev/null || { echo "$tool is missing" >&2; exit 2; }
done
if [ -z "$RUNNER" ] && ! python3 -c 'import dbus, gi, PIL' 2>/dev/null; then
  echo "python3 needs dbus, gi and PIL (the stand-in screen saver, the pixel check)" >&2
  exit 2
fi
PIN=()
if [ "$LOAD" = vm ]; then
  n=$(nproc)
  if [ -z "$CPUS" ]; then
    [ "$n" -ge 4 ] || { echo "--load vm needs four CPUs ($n here)" >&2; exit 2; }
    CPUS=$((n - 4))-$((n - 1))
  fi
  taskset -c "$CPUS" true 2>/dev/null || { echo "cannot run on CPUs $CPUS" >&2; exit 2; }
  PIN=(taskset -c "$CPUS")
fi
# The session directory is deleted before each session and at the end: only ever one this driver
# made (its marker), never another session's of the same name.
# Both lexically normalised (no link resolved), so each lock file sits next to its directory and
# never inside what is deleted (with `--work dir//` it did).
PFV=$(realpath -m -s -- "${PFV_BASE:-/var/tmp}/pfv-$NAME")
WORK=$(realpath -m -s -- "$WORK")
OWN=.ambient-reduce-motion
# One run per session name and per work directory at a time: the markers say which driver made a
# directory, not whether a run still uses it, and a second run would delete the first one's.
mkdir -p "$(dirname "$PFV")" "$(dirname "$WORK")"
exec 8>"$PFV.lock" 9>"$WORK.lock"
if ! flock -n 8 || ! flock -n 9; then
  echo "another run uses $PFV or $WORK" >&2
  exit 2
fi
if [ -e "$PFV" ] && [ ! -e "$PFV/$OWN" ]; then
  echo "$PFV exists and was not made by this driver (no $OWN): choose another --name" >&2
  exit 2
fi
# The work directory likewise.
if [ -e "$WORK" ] && [ ! -e "$WORK/$OWN" ]; then
  echo "$WORK exists and was not made by this driver" >&2
  exit 2
fi
rm -rf "$WORK"; mkdir -p "$WORK"; touch "$WORK/$OWN"
slot_prefix one || exit 2

# The seed of every session's HOME.
SEED=$WORK/seed
mkdir -p "$SEED/.local/share/plasma/wallpapers" "$SEED/.config" "$SEED/pf-ambient"
if ! python3 "$HERE/instrument.py" "$PKG" \
  "$SEED/.local/share/plasma/wallpapers/org.plasmafusion.ambient" >"$WORK/instrument.log" 2>&1; then
  echo "the package could not be instrumented (instrument.log)" >&2
  exit 2
fi
cp "$HERE/screensaver.py" "$SEED/pf-ambient/"
echo "$WRITER" >"$SEED/pf-ambient/writer"
# plasmashell with its D-Bus traffic (QDBUS_DEBUG) and the time on each line.
cat >"$SEED/.config/pfv-plasmashell-start" <<'EOF'
#!/bin/sh
exec env QDBUS_DEBUG=1 QT_MESSAGE_PATTERN="%{time hh:mm:ss.zzz} %{category}: %{message}" plasmashell
EOF
chmod +x "$SEED/.config/pfv-plasmashell-start"
[ "$LOAD" = vm ] && echo LIBGL_ALWAYS_SOFTWARE=1 >"$SEED/.config/pfv-env"

{
  echo "package $PKG; load $LOAD${CPUS:+ (CPUs $CPUS)}; writer $WRITER; $SESSIONS sessions"
  slot_note
} | tee "$WORK/summary.txt"
session=(bash "$ROOT/tools/vsession/vsession.sh")
# shellcheck disable=SC2206  # the runner is a command line, split like one
[ -z "$RUNNER" ] || read -r -a session <<<"$RUNNER"
bad=0
for i in $(seq 1 "$SESSIONS"); do
  rm -rf "$PFV"
  mkdir -p "$PFV/home"
  touch "$PFV/$OWN"
  cp -a "$SEED/." "$PFV/home/"
  "${SLOT[@]}" "${PIN[@]}" "${session[@]}" "$NAME" "$HERE/scenario-reduce-motion.sh" 1920x1200 180 \
    >"$WORK/session-$i.log" 2>&1 || true
  mkdir -p "$WORK/session-$i"
  cp -a "$PFV/out/." "$WORK/session-$i/" 2>/dev/null || true
  mv "$WORK/session-$i.log" "$WORK/session-$i/vsession.log"
  chk=$WORK/session-$i/checks.txt
  log=$WORK/session-$i/scenario.log
  if ! grep -qx 'scenario rc=0' "$log" 2>/dev/null || ! grep -qx 'session rc=0' "$log" ||
    ! grep -q '^PASS' "$chk" 2>/dev/null; then
    verdict="did not run to the end (session-$i/scenario.log)"; bad=$((bad + 1))
  elif grep -q '^FAIL' "$chk"; then
    verdict="FAILED"; bad=$((bad + 1))
  else
    verdict="passed"
  fi
  echo "session $i: $verdict" | tee -a "$WORK/summary.txt"
  # A session that died left no checks.txt; the next sessions still run and the tally is made.
  if [ "$verdict" != passed ]; then
    { sed 's/^/    /' "$chk" 2>/dev/null || echo "    (no checks.txt)"; } |
      tee -a "$WORK/summary.txt"
  fi
done
rm -rf "$PFV"
echo "$((SESSIONS - bad)) of $SESSIONS sessions passed" | tee -a "$WORK/summary.txt"
[ "$bad" = 0 ]
