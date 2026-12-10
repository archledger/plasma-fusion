#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Reduce Motion against the ambient wallpaper's drift in fresh private sessions (issue #275):
# scenario-reduce-motion.sh once in each session, one session after another, each new (an empty
# HOME with the wallpaper package, its own bus, KWin and plasmashell), so every switch is the first
# change of the setting in its session, 8 s after an unlock, as in the release check that missed.
#
#   reduce-motion-sessions.sh [--sessions N] [--package DIR] [--load vm|host] [--cpus LIST]
#                             [--writer helper|kwriteconfig6] [--name NAME] [--work DIR]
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
#   --name NAME    the vsession name (default ambient-rm: /var/tmp/pfv-NAME, PFV_BASE overrides
#                  /var/tmp); the sessions reuse it, one at a time
#   --work DIR     results (default <repo>/build/tests/ambient-reduce-motion)
# Results: WORK/session-N/ (checks.txt, timeline.log, monitor.txt, plasmashell.log, screenshots)
# and WORK/summary.txt. A session passes when it ran to the end and every check passed. Exit
# status: 0 every session passed, 1 one did not, 2 setup error.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../../../.." && pwd)
SESSIONS=10; PKG=''; LOAD=vm; CPUS=''; WRITER=helper; NAME=ambient-rm
WORK=$ROOT/build/tests/ambient-reduce-motion
while [ $# -gt 0 ]; do
  case "$1" in
    --sessions|--package|--load|--cpus|--writer|--name|--work)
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
    -h|--help) sed -n '2,/^set -euo pipefail$/p' "$0" | sed '$d'; exit 0 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done
[[ $SESSIONS =~ ^[1-9][0-9]*$ ]] || { echo "--sessions must be a positive number" >&2; exit 2; }
case $LOAD in vm | host) ;; *) echo "--load is vm or host" >&2; exit 2 ;; esac
case $WRITER in helper | kwriteconfig6) ;; *) echo "--writer is helper or kwriteconfig6" >&2; exit 2 ;; esac
[[ $NAME =~ ^[A-Za-z0-9._-]+$ ]] || { echo "--name: letters, digits, '.', '_' and '-' only" >&2; exit 2; }
if [ -z "$PKG" ]; then
  PKG=$ROOT/stage/home/.local/share/plasma/wallpapers/org.plasmafusion.ambient
  [ -d "$PKG" ] || PKG=/usr/share/plasma/wallpapers/org.plasmafusion.ambient
fi
# A built package: the build copies the shared Motion.qml in; the source directory has none.
[ -f "$PKG/contents/ui/Motion.qml" ] && [ -f "$PKG/metadata.json" ] ||
  { echo "$PKG is not a built ambient wallpaper package (no contents/ui/Motion.qml)" >&2; exit 2; }
PIN=()
if [ "$LOAD" = vm ]; then
  n=$(nproc)
  [ -n "$CPUS" ] || { [ "$n" -ge 4 ] || { echo "--load vm needs four CPUs ($n here)" >&2; exit 2; }; CPUS=$((n - 4))-$((n - 1)); }
  taskset -c "$CPUS" true 2>/dev/null || { echo "cannot run on CPUs $CPUS" >&2; exit 2; }
  PIN=(taskset -c "$CPUS")
fi
for tool in busctl dbus-monitor kwriteconfig6 kreadconfig6 python3; do
  command -v "$tool" >/dev/null || { echo "$tool is missing" >&2; exit 2; }
done
python3 -c 'import dbus, gi, PIL' 2>/dev/null || { echo "python3 needs dbus, gi and PIL (the stand-in, the pixel check)" >&2; exit 2; }
# The work directory is deleted first: only ever one this driver made.
if [ -e "$WORK" ] && [ ! -e "$WORK/.ambient-reduce-motion" ]; then
  echo "$WORK exists and was not made by this driver" >&2; exit 2
fi
rm -rf "$WORK"; mkdir -p "$WORK"; touch "$WORK/.ambient-reduce-motion"
PFV=${PFV_BASE:-/var/tmp}/pfv-$NAME

# The seed of every session's HOME.
SEED=$WORK/seed
mkdir -p "$SEED/.local/share/plasma/wallpapers" "$SEED/.config" "$SEED/pf-ambient"
cp -a "$PKG" "$SEED/.local/share/plasma/wallpapers/org.plasmafusion.ambient"
python3 "$HERE/instrument.py" "$SEED/.local/share/plasma/wallpapers/org.plasmafusion.ambient" >"$WORK/instrument.log" ||
  { echo "the package could not be instrumented (instrument.log)" >&2; exit 2; }
cp "$HERE/screensaver.py" "$SEED/pf-ambient/"
echo "$WRITER" >"$SEED/pf-ambient/writer"
# plasmashell with its D-Bus traffic (QDBUS_DEBUG) and the time on each line.
cat >"$SEED/.config/pfv-plasmashell-start" <<'EOF'
#!/bin/sh
exec env QDBUS_DEBUG=1 QT_MESSAGE_PATTERN="%{time hh:mm:ss.zzz} %{category}: %{message}" plasmashell
EOF
chmod +x "$SEED/.config/pfv-plasmashell-start"
[ "$LOAD" = vm ] && echo LIBGL_ALWAYS_SOFTWARE=1 >"$SEED/.config/pfv-env"

echo "package $PKG; load $LOAD${CPUS:+ (CPUs $CPUS)}; writer $WRITER; $SESSIONS sessions" | tee "$WORK/summary.txt"
bad=0
for i in $(seq 1 "$SESSIONS"); do
  rm -rf "$PFV"
  mkdir -p "$PFV/home"
  cp -a "$SEED/." "$PFV/home/"
  "${PIN[@]}" bash "$ROOT/tools/vsession/vsession.sh" "$NAME" "$HERE/scenario-reduce-motion.sh" 1920x1200 180 \
    >"$WORK/session-$i.log" 2>&1 || true
  mkdir -p "$WORK/session-$i"
  cp -a "$PFV/out/." "$WORK/session-$i/" 2>/dev/null || true
  mv "$WORK/session-$i.log" "$WORK/session-$i/vsession.log"
  chk=$WORK/session-$i/checks.txt
  if ! grep -qx 'scenario rc=0' "$WORK/session-$i/scenario.log" 2>/dev/null ||
    ! grep -qx 'session rc=0' "$WORK/session-$i/scenario.log" 2>/dev/null ||
    ! grep -q '^PASS' "$chk" 2>/dev/null; then
    verdict="did not run to the end (session-$i/scenario.log)"; bad=$((bad + 1))
  elif grep -q '^FAIL' "$chk"; then
    verdict="FAILED"; bad=$((bad + 1))
  else
    verdict="passed"
  fi
  echo "session $i: $verdict" | tee -a "$WORK/summary.txt"
  [ "$verdict" = passed ] || sed 's/^/    /' "$chk" 2>/dev/null | tee -a "$WORK/summary.txt"
done
rm -rf "$PFV"
echo "$((SESSIONS - bad)) of $SESSIONS sessions passed" | tee -a "$WORK/summary.txt"
[ "$bad" = 0 ]
