#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ctest driver (tests/CMakeLists.txt, test kcmctl-fitvideo): "Fit a video to this screen"
# (fitWallpaperVideo) against a stand-in Plasma shell (fakeshell with a desktop) and a stand-in
# `plasma-fusion` on PATH that prints the fitted path it is given, in a scratch HOME on a private
# D-Bus session without service activation (session-bus.conf), as meters-switch.sh:
#   quote     the fitted path holds a single quote: the desktop gets exactly that path as its video
#             (the script quoted it with '...' and escaped only \ and ", so it did not parse);
#   inject    a fitted name built to close the string and add a statement: the desktop gets the
#             whole name as its video and the statement never runs;
#   async     the fit takes 2 s: the call returns at once, the page is busy meanwhile, the event loop
#             keeps turning (kcmctl's heartbeat), and the video is set when the fit ends;
#   apply     Apply runs while the fit runs, and the fit ends while Apply waits for a slow shell:
#             the page is not busy once both have ended (Apply put back the busy it found);
#   reload    a watched setting changes while the fit runs: the page shows it once the fit ends
#             (the reload it skipped while busy was never made again);
#   unload    the page is left while the fit runs: the fit tool is told to stop (SIGTERM, so it can
#             stop its encoder) and nothing is set;
#   fails     the fit tool fails: its message is the page's error and the desktop is unchanged.
#
#   fit-video.sh KCMCTL FAKESHELL PLUGIN_DIR WORKDIR
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
kcmctl=$1 fakeshell=$2 plugins=$3 work=$4

rm -rf "$work"
mkdir -p "$work"
unset DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS
export QT_PLUGIN_PATH=$plugins QT_QPA_PLATFORM=offscreen
# The settings writer of this source tree on PATH, for the reload case's sh command: it sends the
# change notification kwriteconfig6 --notify can lose when it exits first, and the page would
# then never see the change (docs/parts/config-write.md, #295). It sends with busctl.
command -v busctl >/dev/null || { echo "FAIL: fit-video.sh needs busctl"; exit 1; }
helpers=$(cd "$work" && pwd)/helpers
install -D -m 0755 "$here/../../config-write/plasma-fusion-config-write" "$helpers/plasma-fusion-config-write"
export PATH=$helpers:$PATH
failures=0
DESKTOP='{"desktops": [{"screen": 0, "wallpaperPlugin": "org.kde.image", "config": {"Wallpaper/org.kde.image/General/Image": "file:///old.png"}}]}'

# run CASE FITTED SLEEP STATUS COMMANDS...: one module session; the stand-in plasma-fusion sleeps
# SLEEP seconds, then prints "fitted: FITTED" (making the file) and exits with STATUS, or prints
# a failure and exits with STATUS when it is not 0. SLEEP "gate" instead waits (up to 20 s) until
# the stand-in shell holds a script ("fakeshell: script N waits"), and "release" until the commands
# create WORK/CASE/release. LAYOUT, when set, is the stand-in shell's layout.
run() {
  local name=$1 fitted=$2 sleep=$3 status=$4
  shift 4
  local w=$work/$name
  mkdir -p "$w/home" "$w/config" "$w/data" "$w/cache" "$w/state" "$w/runtime" "$w/bin"
  chmod 700 "$w/runtime"
  printf '%s\n' "${LAYOUT:-$DESKTOP}" >"$w/layout.json"
  printf '%s' "$fitted" >"$w/fitted.path"
  printf '%s\n' "$@" >"$w/commands"
  cat >"$w/bin/plasma-fusion" <<EOF
#!/bin/bash
printf '%s\n' "\$@" >"$w/stub.args"
echo \$\$ >"$w/stub.pid"
trap 'echo terminated >"$w/stub.terminated"; exit 143' TERM
if [ "$sleep" = gate ]; then
  for _ in \$(seq 1 400); do grep -q "fakeshell: script [0-9]* waits" "$w/fakeshell.log" && break; sleep 0.05; done
  echo gate >"$w/stub.gate"
elif [ "$sleep" = release ]; then
  for _ in \$(seq 1 400); do [ -e "$w/release" ] && break; sleep 0.05; done
else
  sleep $sleep &
  wait
fi
fitted=\$(cat "$w/fitted.path")
echo "source:  clip.mp4 (h264,3840,2160)"
if [ $status -ne 0 ]; then
  echo "wallpaper-video: ffmpeg could not decode this file here."
  exit $status
fi
mkdir -p "\$(dirname "\$fitted")"
: >"\$fitted"
echo "fitted:  \$fitted"
EOF
  chmod +x "$w/bin/plasma-fusion"
  PATH=$w/bin:$PATH HOME=$w/home XDG_CONFIG_HOME=$w/config XDG_DATA_HOME=$w/data XDG_CACHE_HOME=$w/cache \
    XDG_STATE_HOME=$w/state XDG_RUNTIME_DIR=$w/runtime \
    dbus-run-session --config-file="$here/session-bus.conf" -- bash -c '
      "$1" "$2" "$3" "$4" >"$5/fakeshell.log" 2>&1 &
      shell=$!
      for _ in $(seq 1 100); do grep -q "fakeshell: ready" "$5/fakeshell.log" && break; sleep 0.05; done
      sed "s|@W@|$5|g" "$5/commands" | "$6" >"$5/kcmctl.log" 2>&1
      status=$?
      kill "$shell"
      exit "$status"' _ "$fakeshell" "$here/fakeshell/shell.js" "$w/layout.json" "$w/desktops" "$w" "$kcmctl" \
    || { echo "FAIL $name: kcmctl exited with $?"; cat "$w/kcmctl.log"; failures=$((failures + 1)); }
}

expect() {
  local name=$1 what=$2
  shift 2
  if "$@"; then
    echo "PASS $name: $what"
  else
    echo "FAIL $name: $what"
    echo "--- desktops:"; cat "$work/$name/desktops" || true
    echo "--- kcmctl:"; grep '^kcmctl: [a-zA-Z]*=' "$work/$name/kcmctl.log" || true
    failures=$((failures + 1))
  fi
}
value() { sed -n "s/^kcmctl: $2=//p" "$work/$1/kcmctl.log" | tail -1; }
nth() { sed -n "s/^kcmctl: $2=//p" "$work/$1/kcmctl.log" | sed -n "$3p"; }
desktop() { cat "$work/$1/desktops"; }
is() { [ "$1" = "$2" ]; }
has() { [[ $1 == *"$2"* ]]; }
hasnt() { [[ $1 != *"$2"* ]]; }
# What the desktop must read once the fitted path P is set as its video.
set_to() { printf 'desktop 0 org.plasmafusion.ambient{Wallpaper/org.kde.image/General/Image=file:///old.png,Wallpaper/org.plasmafusion.ambient/General/Image=,Wallpaper/org.plasmafusion.ambient/General/Video=%s}' "$1"; }
# Milliseconds between the first two "sh date" marks (kcmctl's own 200 ms pause after a call included).
took() { local t; mapfile -t t <"$work/$1/times"; echo $((t[1] - t[0])); }
FIT=(waitshell "call fitWallpaperVideo /videos/clip.mp4" waitidle "get errorText" "get infoText")

quoted="$work/quote/cache/plasmafusion/wallpapers/John's clip-1920x1200-30fps-0123456789abcdef.mp4"
run quote "$quoted" 0 0 "${FIT[@]}"
expect quote "the tool is given the chosen file" is "$(sed -n 3p "$work/quote/stub.args")" /videos/clip.mp4
expect quote "the desktop's video is exactly the fitted path, quote and all" is "$(desktop quote)" "$(set_to "$quoted")"
expect quote "no error" is "$(value quote errorText)" ""

injected="$work/inject/cache/x');d.writeConfig('Marker','yes');('.mp4"
run inject "$injected" 0 0 "${FIT[@]}"
expect inject "the desktop's video is the whole name" is "$(desktop inject)" "$(set_to "$injected")"
expect inject "the name's statement never ran" hasnt "$(desktop inject)" "General/Marker="

run async "$work/async/cache/clip-fitted.mp4" 2 0 waitshell "heartbeat 50" "sh date +%s%3N >>@W@/times" \
  "call fitWallpaperVideo /videos/clip.mp4" "sh date +%s%3N >>@W@/times" "get busy" beats "wait 1000" beats "get busy" \
  waitidle "get busy" "get errorText" "get infoText"
expect async "the call returns at once ($(took async) ms with kcmctl's 200 ms pause)" test "$(took async)" -lt 1000
expect async "the page is busy while the fit runs" is "$(nth async busy 1)" true
expect async "the event loop turns while the fit runs ($(nth async beats 2) beats in 1 s, then busy=$(nth async busy 2))" \
  test "$(nth async beats 2)" -ge 10 -a "$(nth async busy 2)" = true
expect async "not busy once it ends" is "$(nth async busy 3)" false
expect async "the video is set when it ends" is "$(desktop async)" "$(set_to "$work/async/cache/clip-fitted.mp4")"
expect async "the page says so" has "$(value async infoText)" "set as the wallpaper"

# From its second script on the shell answers 1.5 s late; the fit ends only once the shell holds
# Apply's script (dock magnification changed), so its finish runs inside Apply's wait. The wait for
# the page to be idle is bounded: the old code stayed busy for good.
SLOW='{"scriptDelayMs": 1500, "slowFrom": 2, "panels": [{"location": "bottom", "widgets": ["org.plasmafusion.dock"]}], "desktops": [{"screen": 0, "wallpaperPlugin": "org.kde.image", "config": {"Wallpaper/org.kde.image/General/Image": "file:///old.png"}}]}'
LAYOUT=$SLOW run apply "$work/apply/cache/clip-fitted.mp4" gate 0 waitshell \
  "call fitWallpaperVideo /videos/clip.mp4" "get busy" "set magnify false" save \
  "waitidle 10000" "get busy" "get infoText"
expect apply "the page is busy while the fit runs" is "$(nth apply busy 1)" true
expect apply "the fit ended while the shell held Apply's script" test -f "$work/apply/stub.gate"
expect apply "not busy once the fit and Apply have ended" is "$(nth apply busy 2)" false
expect apply "the video is set" has "$(desktop apply)" "General/Video=$work/apply/cache/clip-fitted.mp4"

# The fit ends only when the commands release it, after the change and the module's 400 ms reload
# timer have had time to come while it runs.
run reload "$work/reload/cache/clip-fitted.mp4" release 0 waitshell "get reduceMotion" \
  "call fitWallpaperVideo /videos/clip.mp4" \
  "sh plasma-fusion-config-write --file kdeglobals --group KDE --key AnimationDurationFactor 0" "wait 1000" \
  "get busy" "sh touch @W@/release" "waitidle 10000" "wait 1000" "get reduceMotion"
expect reload "motion is not reduced at first" is "$(nth reload reduceMotion 1)" false
expect reload "the change came while the fit ran" is "$(nth reload busy 1)" true
expect reload "the page shows it once the fit has ended" is "$(nth reload reduceMotion 2)" true

run unload "$work/unload/cache/clip-fitted.mp4" 30 0 waitshell "call fitWallpaperVideo /videos/clip.mp4" "wait 300" \
  unload "wait 1500"
expect unload "leaving the page stops the fit tool with SIGTERM" test -f "$work/unload/stub.terminated"
alive=no
pid=$(cat "$work/unload/stub.pid" 2>/dev/null || true)
[ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && alive=yes
[ "$alive" = yes ] && kill -KILL "$pid"
expect unload "the fit tool is not left running" is "$alive" no
expect unload "nothing is set" has "$(desktop unload)" "desktop 0 org.kde.image{"

run fails "$work/fails/cache/never.mp4" 0 1 "${FIT[@]}"
expect fails "the tool's message is the page's error" grep -q "could not decode this file" "$work/fails/kcmctl.log"
expect fails "the desktop is unchanged" is "$(desktop fails)" \
  'desktop 0 org.kde.image{Wallpaper/org.kde.image/General/Image=file:///old.png}'

if [ "$failures" -gt 0 ]; then
  echo "FAIL: $failures failed"
  exit 1
fi
echo "PASS: fitting a video for the wallpaper"
