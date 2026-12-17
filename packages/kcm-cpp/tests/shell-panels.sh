#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ctest driver (tests/CMakeLists.txt, test kcmctl-panels): the module's panel changes against a
# stand-in Plasma shell (fakeshell/fakeshell.cpp with fakeshell/shell.js), in a scratch HOME on a
# private D-Bus session without service activation (session-bus.conf), as meters-switch.sh. Cases:
#   screenless  a top bar of a monitor that was unplugged is still in the layout, on its missing
#               screen (Plasma 6.8; reading its opacity crashes plasmashell, and the stand-in shell
#               too): the module reads the shell and changes the top bars' look without touching
#               it, and the bar on the screen gets the new opacity;
#   slowread    the shell answers every script 7 s late (just restarted): the page still reads it;
#   slowmeters  the shell answers late from the second script on: turning the system meters on
#               reports no error, the meters are placed, and the page's event loop keeps running
#               while it waits (a timer ticks during Apply, the page does not freeze);
#   slowbars    the same for "Top bar on every screen" (a stand-in ensure-topbars.js, then the
#               panels' look for the new bars);
#   launcher    the Launcher switches read from the launcher widget (one key already off, as a
#               string) and written to it, the keys it does not change left alone;
#   nolauncher  no launcher widget: the switches are not available and keep their value;
#   twolaunchers two launchers, the second with the Places chip off: the page shows it off, and
#               turning it on writes it to both;
#   mixedoff    the same two launchers: the page says they differ, the switch turned on and back
#               off is still a change to apply, and Apply writes off to both (they agree then);
#   mixedrestart the same, with the shell restarted between the switch and Apply: still a change,
#               and Apply still writes off to both;
#   docksoff    a dock on every screen turned off: the copy ensure-topbars.js made for the second
#               screen goes with its panel (its launcher too), a second dock of the user's stays,
#               and each dock left gets back the showOnlyCurrentScreen it had;
#   docksofffail the same while the shell fails the removal: an error, and the choice stays on;
#   docksoffcopies only copies left: the one on screen 0 stays as the one dock;
#   docksoffpanel a copy's panel whose dock the user removed goes too;
#   docksoffunplugged the one original on an unplugged screen: a copy on a screen that is there
#               stays as the dock (standing in for it), the unplugged one gets its value back;
#   docksoffnodock every dock widget removed while on: it can still be turned off (cleanup);
#   docksdefaults the same through Defaults (off is the default without a dock too);
#   docksexternal turned on by another program while the page is open: the page reads it;
#   docksnotmade ensure-topbars.js says it could not make a dock: an error;
#   docksskipped ensure-topbars.js says the docks are not on a screen yet: an error;
#   dockson     turned on: the choice is kept and the stand-in ensure-topbars.js runs;
#   docksize    the dock's size and window grouping (board DockSize.dc.html): read from the first
#               dock; Small and grouping off written to every dock, and each dock panel on a
#               screen gets Small's 60 px plate; the panel of an unplugged screen keeps its height
#               (reading it crashes plasmashell, and the stand-in shell too);
#   docksizeframe the headroom frame's height (the plate and 16 px): Large gives 94;
#   docksizetablet in tablet posture the panel keeps the tablet's height, and the height the
#               tablet script gives back (laptopHeight) becomes the new size's;
#   docksizeread a size and grouping set on the dock are read (the first dock's);
#   docksizeodd a size the dock does not know shows as Medium;
#   dockpos     Dock position (board DockPosition.dc.html): read from the first dock panel; Left
#               moves every dock panel, the copy of another screen's and the one of an unplugged
#               screen too (Plasma's scripting Panel sets the containment's location only), and
#               leaves the top bar where it is;
#   dockposread a dock on the right reads as Right;
#   dockpostablet in tablet posture the dock stays at the bottom: the page shows the edge the
#               tablet script gives back (laptopLocation), and a new one is written there.
#   topbarhide  Hide the top bar automatically (board Island.dc.html): read off; on, every top bar
#               on a screen hides (the second screen's copy too), the dock keeps its hiding, and the
#               bar of an unplugged screen is left alone (its hiding would crash the shell);
#   topbarhideread a bar that hides reads as on; topbarhidenoname: a bar with the clock pill and
#               quick settings but no app name has the switch too; the choice is also kept in
#               plasmafusionrc [TopBar] AutoHide (the tablet script gives it to returning bars);
#   topbarhidetablet in tablet posture the bar always shows: the page shows the hiding the tablet
#               script gives back (laptopHiding), and a new one is written there (off, and on in
#               topbarhidetablet2).
#   qswidth     Quick Settings pop-up width (356..560 px): reads default 356, rejects out-of-range
#               values without marking dirty, writes popupWidth and a monotonic sharedRevision to
#               every org.plasmafusion.quicksettings widget across all panels (unplugged screen too),
#               and Defaults resets to 356 with a newer sharedRevision; qswidthread picks the newest
#               sharedRevision across panels and bumps a future revision monotonically; qswidthhigh /
#               qswidthlow / qswidthbad clamp or fall back when reading odd widget values; qswidthnoqs
#               keeps its value without error when no Quick Settings widget is present.
#
#   shell-panels.sh KCMCTL FAKESHELL PLUGIN_DIR WORKDIR
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
kcmctl=$1 fakeshell=$2 plugins=$3 work=$4

rm -rf "$work"
mkdir -p "$work"
unset DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS
export QT_PLUGIN_PATH=$plugins QT_QPA_PLATFORM=offscreen
# The settings writer of this source tree on PATH, for the docksexternal case's sh command: it
# sends the change notification kwriteconfig6 --notify can lose when it exits first, and the page
# would then never see the change (docs/parts/config-write.md, #295). It sends with busctl.
command -v busctl >/dev/null || { echo "FAIL: shell-panels.sh needs busctl"; exit 1; }
helpers=$(cd "$work" && pwd)/helpers
install -D -m 0755 "$here/../../config-write/plasma-fusion-config-write" "$helpers/plasma-fusion-config-write"
export PATH=$helpers:$PATH
failures=0

APPNAME=org.plasmafusion.appname QS=org.plasmafusion.quicksettings CLOCK=org.plasmafusion.clockpill
TRAY=org.kde.plasma.systemtray DOCK=org.plasmafusion.dock METERS=org.plasmafusion.meters
LAUNCHER=org.plasmafusion.launcher

# run CASE LAYOUT COMMANDS...: one module session against the stand-in shell. Leaves the kcmctl
# output in $work/CASE/kcmctl.log, the shell's in $work/CASE/fakeshell.log and the panels in
# $work/CASE/panels.
run() {
  local name=$1 layout=$2
  shift 2
  local w=$work/$name
  mkdir -p "$w/home" "$w/config" "$w/data" "$w/cache" "$w/state" "$w/runtime"
  chmod 700 "$w/runtime"
  if declare -F "prepare_$name" >/dev/null; then
    "prepare_$name" "$w"
  fi
  printf '%s\n' "$layout" >"$w/layout.json"
  printf '%s\n' "$@" >"$w/commands"
  HOME=$w/home XDG_CONFIG_HOME=$w/config XDG_DATA_HOME=$w/data XDG_CACHE_HOME=$w/cache \
    XDG_STATE_HOME=$w/state XDG_RUNTIME_DIR=$w/runtime \
    dbus-run-session --config-file="$here/session-bus.conf" -- bash -c '
      "$1" "$2" "$3" "$4" >"$5/fakeshell.log" 2>&1 &
      shell=$!
      for _ in $(seq 1 100); do grep -q "fakeshell: ready" "$5/fakeshell.log" && break; sleep 0.05; done
      # For a case that restarts the stand-in shell (a kcmctl sh command).
      export PFV_FAKESHELL=$1 PFV_SHELLJS=$2 PFV_FAKESHELL_PID=$shell
      sed "s|@W@|$5|g" "$5/commands" | "$6" >"$5/kcmctl.log" 2>&1
      status=$?
      kill "$shell" 2>/dev/null || true
      exit "$status"' _ "$fakeshell" "$here/fakeshell/shell.js" "$w/layout.json" "$w/panels" "$w" "$kcmctl" \
    || { echo "FAIL $name: kcmctl exited with $?"; cat "$w/kcmctl.log"; failures=$((failures + 1)); }
}

# expect CASE DESCRIPTION CONDITION...: CONDITION is a command; prints PASS or FAIL.
expect() {
  local name=$1 what=$2
  shift 2
  if "$@"; then
    echo "PASS $name: $what"
  else
    echo "FAIL $name: $what"
    echo "--- panels:"; cat "$work/$name/panels" || true
    echo "--- fakeshell:"; cat "$work/$name/fakeshell.log" || true
    echo "--- kcmctl:"; grep '^kcmctl: [a-zA-Z]*=' "$work/$name/kcmctl.log" || true
    failures=$((failures + 1))
  fi
}
value() { sed -n "s/^kcmctl: $2=//p" "$work/$1/kcmctl.log" | tail -1; }
first() { sed -n "s/^kcmctl: $2=//p" "$work/$1/kcmctl.log" | head -1; }
panel() { sed -n "$2p" "$work/$1/panels"; }
is() { [ "$1" = "$2" ]; }
alive() { ! grep -q "crashed" "$work/$1/fakeshell.log"; }
# Timer ticks counted by kcmctl's heartbeat (the Nth "beats" line) and the milliseconds Apply took.
beats() { sed -n 's/^kcmctl: beats=//p' "$work/$1/kcmctl.log" | sed -n "$2p"; }
busy() { local t; mapfile -t t <"$work/$1/times"; echo $((t[1] - t[0])); }
SAVE=("sh date +%s%3N >>@W@/times" "beats" save "beats" "sh date +%s%3N >>@W@/times")

run screenless "{\"screens\": 1, \"showOpacity\": true, \"panels\": [
  {\"opacity\": \"translucent\", \"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"opacity\": \"translucent\", \"widgets\": [\"$DOCK\"]},
  {\"screen\": 1, \"opacity\": \"opaque\", \"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$QS\"]}]}" \
  waitshell "get topBarAvailable" "get solidTopBar" "set solidTopBar true" save "wait 500" "get errorText"
expect screenless "the shell did not crash" alive screenless
expect screenless "the module read the top bar" is "$(value screenless topBarAvailable)" true
expect screenless "the top bar's opacity was read (translucent: not solid next to windows)" \
  is "$(sed -n 's/^kcmctl: solidTopBar=//p' "$work/screenless/kcmctl.log" | head -1)" false
expect screenless "the bar on the screen is adaptive now" is "$(panel screenless 1)" "top 0 adaptive: appname clockpill systemtray quicksettings"
expect screenless "the bar without a screen keeps its opacity" is "$(panel screenless 3)" "top 1 opaque: appname clockpill quicksettings"
expect screenless "no error" is "$(value screenless errorText)" ""

run slowread "{\"scriptDelayMs\": 7000, \"panels\": [{\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]}]}" \
  waitshell "get shellRunning" "get topBarAvailable"
expect slowread "the page read the shell that answered 7 s late" is "$(value slowread topBarAvailable)" true

run slowmeters "{\"scriptDelayMs\": 7000, \"slowFrom\": 2, \"insert\": \"end\", \"knownWidgetTypes\": [\"$METERS\"], \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]}]}" \
  waitshell "get systemMeters" "heartbeat 100" "set systemMeters true" "${SAVE[@]}" "wait 9000" "get errorText"
expect slowmeters "no error although the shell answered 7 s late" is "$(value slowmeters errorText)" ""
expect slowmeters "the meters are in the bar, before quick settings" \
  is "$(panel slowmeters 1)" "top 0: appname clockpill systemtray meters quicksettings"
expect slowmeters "the page's event loop ran while it waited ($(beats slowmeters 2) ticks of 100 ms in $(busy slowmeters) ms)" \
  test "$(beats slowmeters 2)" -ge 40

prepare_slowbars() {
  local dir=$1/data/plasma/look-and-feel/org.plasmafusion.dark.desktop/contents/layouts
  mkdir -p "$dir"
  printf 'print("top bars: added 0, completed 0");\n' >"$dir/ensure-topbars.js"
  printf '[TopBar]\nEveryScreen=false\n' >"$1/config/plasmafusionrc"
}
run slowbars "{\"scriptDelayMs\": 7000, \"slowFrom\": 2, \"panels\": [{\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]}]}" \
  waitshell "get topBarScriptAvailable" "get everyScreen" "heartbeat 100" "set everyScreen true" "${SAVE[@]}" "get errorText"
expect slowbars "the stand-in ensure-topbars.js was found" is "$(value slowbars topBarScriptAvailable)" true
expect slowbars "no error although the shell answered 7 s late" is "$(value slowbars errorText)" ""
expect slowbars "the choice is kept" grep -q "EveryScreen=true" "$work/slowbars/config/plasmafusionrc"
expect slowbars "the page's event loop ran while it waited ($(beats slowbars 2) ticks of 100 ms in $(busy slowbars) ms)" \
  test "$(beats slowbars 2)" -ge 80

run launcher "{\"showConfig\": true, \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [{\"type\": \"$LAUNCHER\", \"config\": {\"General/showPlaces\": \"false\"}}, \"$DOCK\"]}]}" \
  waitshell "get launcherAvailable" "get launcherRecentFiles" "get launcherRecentApps" "get launcherPlaces" \
  "set launcherRecentFiles false" "set launcherPlaces true" save "wait 500" "get errorText"
expect launcher "the module found the launcher" is "$(value launcher launcherAvailable)" true
expect launcher "recent files and the Recent chip read as on (keys not set)" \
  is "$(first launcher launcherRecentFiles) $(first launcher launcherRecentApps)" "true true"
expect launcher "the Places chip read as off (the key written as the string false)" is "$(first launcher launcherPlaces)" false
expect launcher "recent files off and Places on written to the launcher, the Recent chip's key left alone" \
  is "$(panel launcher 2)" "bottom 0: launcher{General/showPlaces=true,General/showRecommended=false} dock"
expect launcher "no error" is "$(value launcher errorText)" ""

run nolauncher "{\"showConfig\": true, \"panels\": [{\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$DOCK\"]}]}" \
  waitshell "get launcherAvailable" "set launcherRecentFiles false" save "wait 500" "get launcherRecentFiles" "get errorText"
expect nolauncher "no launcher widget: the switches are not available" is "$(value nolauncher launcherAvailable)" false
expect nolauncher "and keep their value" is "$(value nolauncher launcherRecentFiles)" true
expect nolauncher "nothing written to the panels" is "$(panel nolauncher 2)" "bottom 0: dock"

run twolaunchers "{\"showConfig\": true, \"panels\": [
  {\"widgets\": [\"$APPNAME\", {\"type\": \"$LAUNCHER\", \"config\": {\"General/showPlaces\": \"true\"}}, \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [{\"type\": \"$LAUNCHER\", \"config\": {\"General/showPlaces\": \"false\"}}, \"$DOCK\"]}]}" \
  waitshell "get launcherPlaces" "set launcherPlaces true" save "wait 500" "get errorText"
expect twolaunchers "two launchers that differ: the Places chip shows off" is "$(first twolaunchers launcherPlaces)" false
expect twolaunchers "turning it on writes it to the first launcher" \
  is "$(panel twolaunchers 1)" "top 0: appname launcher{General/showPlaces=true} clockpill systemtray quicksettings"
expect twolaunchers "and to the second" is "$(panel twolaunchers 2)" "bottom 0: launcher{General/showPlaces=true} dock"
expect twolaunchers "no error" is "$(value twolaunchers errorText)" ""

run mixedoff "{\"showConfig\": true, \"panels\": [
  {\"widgets\": [\"$APPNAME\", {\"type\": \"$LAUNCHER\", \"config\": {\"General/showPlaces\": \"true\"}}, \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [{\"type\": \"$LAUNCHER\", \"config\": {\"General/showPlaces\": \"false\"}}, \"$DOCK\"]}]}" \
  waitshell "get launcherPlacesMixed" "get launcherRecentAppsMixed" "set launcherPlaces true" "set launcherPlaces false" \
  "get needsSave" save "wait 500" "get launcherPlacesMixed" "get errorText"
expect mixedoff "two launchers that differ: the page says the Places chip is mixed" is "$(first mixedoff launcherPlacesMixed)" true
expect mixedoff "  and not the Recent chip, which they agree on" is "$(value mixedoff launcherRecentAppsMixed)" false
expect mixedoff "the switch on and back off is still a change to apply" is "$(value mixedoff needsSave)" true
expect mixedoff "Apply writes off to the first launcher" \
  is "$(panel mixedoff 1)" "top 0: appname launcher{General/showPlaces=false} clockpill systemtray quicksettings"
expect mixedoff "and to the second" is "$(panel mixedoff 2)" "bottom 0: launcher{General/showPlaces=false} dock"
expect mixedoff "after Apply they agree" is "$(value mixedoff launcherPlacesMixed)" false
expect mixedoff "no error" is "$(value mixedoff errorText)" ""

# The stand-in shell stopped and started again (its layout as it was) between the switch and Apply.
run mixedrestart "{\"showConfig\": true, \"panels\": [
  {\"widgets\": [\"$APPNAME\", {\"type\": \"$LAUNCHER\", \"config\": {\"General/showPlaces\": \"true\"}}, \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [{\"type\": \"$LAUNCHER\", \"config\": {\"General/showPlaces\": \"false\"}}, \"$DOCK\"]}]}" \
  waitshell "set launcherPlaces true" "set launcherPlaces false" \
  'sh kill "$PFV_FAKESHELL_PID"; sleep 0.5' "wait 500" "get shellRunning" \
  'sh "$PFV_FAKESHELL" "$PFV_SHELLJS" @W@/layout.json @W@/panels >@W@/fakeshell2.log 2>&1 & echo $! >@W@/fakeshell2.pid; for _ in $(seq 1 100); do grep -q "fakeshell: ready" @W@/fakeshell2.log && break; sleep 0.05; done' \
  "wait 4000" waitshell "get shellRunning" "get launcherPlacesMixed" "get needsSave" save "wait 500" "get errorText" \
  'sh kill "$(cat @W@/fakeshell2.pid)"'
expect mixedrestart "the shell went away" is "$(first mixedrestart shellRunning)" false
expect mixedrestart "and came back, the Places chip still mixed" is "$(value mixedrestart launcherPlacesMixed)" true
expect mixedrestart "the switch set before the restart is still a change to apply" is "$(value mixedrestart needsSave)" true
expect mixedrestart "Apply writes off to the first launcher" \
  is "$(panel mixedrestart 1)" "top 0: appname launcher{General/showPlaces=false} clockpill systemtray quicksettings"
expect mixedrestart "and to the second" is "$(panel mixedrestart 2)" "bottom 0: launcher{General/showPlaces=false} dock"
expect mixedrestart "no error" is "$(value mixedrestart errorText)" ""

prepare_docksoff() { printf '[Dock]\nEveryScreen=true\n' >"$1/config/plasmafusionrc"; }
# The main dock, a second dock of the user's on the same screen (on the left), and the copy
# ensure-topbars.js made for screen 1.
docks_on_layout() {
  printf '%s' "{\"showConfig\": true, \"screens\": 2$1, \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$LAUNCHER\", {\"type\": \"$DOCK\", \"config\": {\"General/showOnlyCurrentScreen\": true, \"PlasmaFusion/onlyCurrentScreenBefore\": false}}]},
  {\"location\": \"left\", \"widgets\": [{\"type\": \"$DOCK\", \"config\": {\"General/showOnlyCurrentScreen\": true, \"PlasmaFusion/onlyCurrentScreenBefore\": true}}]},
  {\"location\": \"bottom\", \"screen\": 1, \"widgets\": [\"$LAUNCHER\", {\"type\": \"$DOCK\", \"config\": {\"General/showOnlyCurrentScreen\": true, \"PlasmaFusion/everyScreenCopy\": true}}]}]}"
}
run docksoff "$(docks_on_layout "")" waitshell "get everyDock" "set everyDock false" save "wait 500" "get errorText"
expect docksoff "the switch reads on (plasmafusionrc [Dock] EveryScreen)" is "$(first docksoff everyDock)" true
expect docksoff "the copy's panel is gone, the others stay" is "$(wc -l <"$work/docksoff/panels")" 3
expect docksoff "the main dock shows every screen's windows again, its remembered value emptied" \
  is "$(panel docksoff 2)" "bottom 0: launcher dock{General/showOnlyCurrentScreen=false,PlasmaFusion/onlyCurrentScreenBefore=}"
expect docksoff "the user's second dock stays, with what it had (its own screen only)" \
  is "$(panel docksoff 3)" "left 0: dock{General/showOnlyCurrentScreen=true,PlasmaFusion/onlyCurrentScreenBefore=}"
expect docksoff "the choice is kept" grep -q "EveryScreen=false" "$work/docksoff/config/plasmafusionrc"
expect docksoff "no error" is "$(value docksoff errorText)" ""

# The removal fails (the shell answers its script with an error): the choice stays on.
prepare_docksofffail() { prepare_docksoff "$@"; }
run docksofffail "$(docks_on_layout ', "failScripts": "everyScreenCopy"')" \
  waitshell "set everyDock false" save "wait 500" "get everyDock" "get errorText"
expect docksofffail "an error says so" bash -c "grep -q '^kcmctl: errorText=.*docks could not be changed' '$work/docksofffail/kcmctl.log'"
expect docksofffail "the choice stays on" grep -q "EveryScreen=true" "$work/docksofffail/config/plasmafusionrc"
expect docksofffail "  and the page shows it on" is "$(value docksofffail everyDock)" true
expect docksofffail "every dock panel is still there" is "$(wc -l <"$work/docksofffail/panels")" 4

# Only copies left (the user removed the dock there was): turned off, the one on screen 0 stays as
# the one dock, no longer a copy, listing every screen's windows.
prepare_docksoffcopies() { prepare_docksoff "$@"; }
run docksoffcopies "{\"showConfig\": true, \"screens\": 2, \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$LAUNCHER\", {\"type\": \"$DOCK\", \"config\": {\"General/showOnlyCurrentScreen\": true, \"PlasmaFusion/everyScreenCopy\": true}}]},
  {\"location\": \"bottom\", \"screen\": 1, \"widgets\": [\"$LAUNCHER\", {\"type\": \"$DOCK\", \"config\": {\"General/showOnlyCurrentScreen\": true, \"PlasmaFusion/everyScreenCopy\": true}}]}]}" \
  waitshell "set everyDock false" save "wait 500" "get errorText"
expect docksoffcopies "one dock panel is left" is "$(wc -l <"$work/docksoffcopies/panels")" 2
expect docksoffcopies "the one on screen 0, no longer a copy, every screen's windows" \
  is "$(panel docksoffcopies 2)" "bottom 0{PlasmaFusion/everyScreenCopy=,PlasmaFusion/standInFor=}: launcher dock{General/showOnlyCurrentScreen=false,PlasmaFusion/everyScreenCopy=}"
expect docksoffcopies "no error" is "$(value docksoffcopies errorText)" ""

# A copy's panel whose dock the user removed (its launcher left): it goes too when turned off.
prepare_docksoffpanel() { prepare_docksoff "$@"; }
run docksoffpanel "{\"showConfig\": true, \"screens\": 2, \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$LAUNCHER\", {\"type\": \"$DOCK\", \"config\": {\"General/showOnlyCurrentScreen\": true, \"PlasmaFusion/onlyCurrentScreenBefore\": false}}]},
  {\"location\": \"bottom\", \"screen\": 1, \"config\": {\"PlasmaFusion/everyScreenCopy\": true}, \"widgets\": [\"$LAUNCHER\"]}]}" \
  waitshell "set everyDock false" save "wait 500" "get errorText"
expect docksoffpanel "the copy's panel without its dock is gone" is "$(wc -l <"$work/docksoffpanel/panels")" 2
expect docksoffpanel "no error" is "$(value docksoffpanel errorText)" ""

# The one dock the user had is on a monitor that is unplugged (screen 2 of 2, Plasma 6.8 keeps it):
# a copy on a screen that is there stays as the one dock, and the unplugged one is left alone.
prepare_docksoffunplugged() { prepare_docksoff "$@"; }
run docksoffunplugged "{\"showConfig\": true, \"screens\": 2, \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"screen\": 2, \"widgets\": [\"$LAUNCHER\", {\"type\": \"$DOCK\", \"config\": {\"General/showOnlyCurrentScreen\": true, \"PlasmaFusion/onlyCurrentScreenBefore\": false}}]},
  {\"location\": \"bottom\", \"screen\": 0, \"config\": {\"PlasmaFusion/everyScreenCopy\": true}, \"widgets\": [\"$LAUNCHER\", {\"type\": \"$DOCK\", \"config\": {\"General/showOnlyCurrentScreen\": true, \"PlasmaFusion/everyScreenCopy\": true}}]},
  {\"location\": \"bottom\", \"screen\": 1, \"config\": {\"PlasmaFusion/everyScreenCopy\": true}, \"widgets\": [\"$LAUNCHER\", {\"type\": \"$DOCK\", \"config\": {\"General/showOnlyCurrentScreen\": true, \"PlasmaFusion/everyScreenCopy\": true}}]}]}" \
  waitshell "set everyDock false" save "wait 500" "get errorText"
expect docksoffunplugged "the copy of screen 1 goes, the other two stay" is "$(wc -l <"$work/docksoffunplugged/panels")" 3
expect docksoffunplugged "the copy on screen 0 stays as the one dock, no longer a copy, standing in for the unplugged one (panel 105)" \
  is "$(panel docksoffunplugged 3)" "bottom 0{PlasmaFusion/everyScreenCopy=,PlasmaFusion/standInFor=105}: launcher dock{General/showOnlyCurrentScreen=false,PlasmaFusion/everyScreenCopy=}"
expect docksoffunplugged "the dock of the unplugged screen gets its value back" \
  is "$(panel docksoffunplugged 2)" "bottom 2: launcher dock{General/showOnlyCurrentScreen=false,PlasmaFusion/onlyCurrentScreenBefore=}"
expect docksoffunplugged "no error" is "$(value docksoffunplugged errorText)" ""

# The user removed every dock widget while the switch was on: the page has no dock, and can still
# turn it off, which removes the copy's panel (its launcher left) and stores the choice.
prepare_docksoffnodock() { prepare_docksoff "$@"; }
run docksoffnodock "{\"showConfig\": true, \"screens\": 2, \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"screen\": 1, \"config\": {\"PlasmaFusion/everyScreenCopy\": true}, \"widgets\": [\"$LAUNCHER\"]}]}" \
  waitshell "get dockAvailable" "set everyDock false" save "wait 500" "get everyDock" "get errorText"
expect docksoffnodock "no dock widget: the page has no dock" is "$(first docksoffnodock dockAvailable)" false
expect docksoffnodock "turned off anyway: the copy's panel is gone" is "$(wc -l <"$work/docksoffnodock/panels")" 1
expect docksoffnodock "  the choice is stored" grep -q "EveryScreen=false" "$work/docksoffnodock/config/plasmafusionrc"
expect docksoffnodock "  and the page reads it off" is "$(value docksoffnodock everyDock)" false
expect docksoffnodock "no error" is "$(value docksoffnodock errorText)" ""

# The same with Defaults: off is the default also without a dock, so Defaults and Apply clean up.
prepare_docksdefaults() { prepare_docksoff "$@"; }
run docksdefaults "{\"showConfig\": true, \"screens\": 2, \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"screen\": 1, \"config\": {\"PlasmaFusion/everyScreenCopy\": true}, \"widgets\": [\"$LAUNCHER\"]}]}" \
  waitshell defaults "get everyDock" "get needsSave" save "wait 500" "get errorText"
expect docksdefaults "Defaults turns the switch off without a dock" is "$(first docksdefaults everyDock)" false
expect docksdefaults "  as a change to apply" is "$(first docksdefaults needsSave)" true
expect docksdefaults "  and Apply removes the copy's panel" is "$(wc -l <"$work/docksdefaults/panels")" 1
expect docksdefaults "  and stores the choice" grep -q "EveryScreen=false" "$work/docksdefaults/config/plasmafusionrc"

# Another settings window (or fusion-config.sh) turns it on while the page is open: the page reads
# it (plasmafusionrc [Dock] is a group it watches).
run docksexternal "{\"screens\": 2, \"panels\": [{\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$LAUNCHER\", \"$DOCK\"]}]}" \
  waitshell "get everyDock" "sh plasma-fusion-config-write --file plasmafusionrc --group Dock --key EveryScreen true" "wait 1500" \
  "get everyDock"
expect docksexternal "off at first" is "$(first docksexternal everyDock)" false
expect docksexternal "turned on elsewhere: the page shows it on" is "$(value docksexternal everyDock)" true

# ensure-topbars.js finds the docks not on a screen yet ("docks: skipped"): an error says so.
prepare_docksskipped() {
  local dir=$1/data/plasma/look-and-feel/org.plasmafusion.dark.desktop/contents/layouts
  mkdir -p "$dir"
  printf 'print("top bars: off");\nprint("docks: skipped, 1 dock panel(s) without a screen yet");\n' >"$dir/ensure-topbars.js"
}
run docksskipped "{\"screens\": 2, \"panels\": [{\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$LAUNCHER\", \"$DOCK\"]}]}" \
  waitshell "set everyDock true" save "wait 500" "get errorText"
expect docksskipped "docks not on a screen yet is an error" bash -c "grep -q '^kcmctl: errorText=.*could not be added yet: 1 dock panel(s) without a screen yet' '$work/docksskipped/kcmctl.log'"

# ensure-topbars.js runs but cannot make a dock ("not made 1"): an error says so.
prepare_docksnotmade() {
  local dir=$1/data/plasma/look-and-feel/org.plasmafusion.dark.desktop/contents/layouts
  mkdir -p "$dir"
  printf 'print("top bars: screens 2, added 0, completed 0");\nprint("docks: screens 2, added 0, not made 1");\n' >"$dir/ensure-topbars.js"
}
run docksnotmade "{\"screens\": 2, \"panels\": [{\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$LAUNCHER\", \"$DOCK\"]}]}" \
  waitshell "set everyDock true" save "wait 500" "get errorText"
expect docksnotmade "a dock not made is an error" bash -c "grep -q '^kcmctl: errorText=.*could not be made' '$work/docksnotmade/kcmctl.log'"

prepare_dockson() {
  local dir=$1/data/plasma/look-and-feel/org.plasmafusion.dark.desktop/contents/layouts
  mkdir -p "$dir"
  # Its trace: one more dock widget in the dock panel.
  printf 'panels().forEach(function (p) { if (p.location === "bottom") p.addWidget("org.plasmafusion.dock"); });\nprint("docks: screens 2, added 1");\n' >"$dir/ensure-topbars.js"
}
run dockson "{\"screens\": 2, \"panels\": [{\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$LAUNCHER\", \"$DOCK\"]}]}" \
  waitshell "get everyDock" "set everyDock true" save "wait 500" "get errorText"
expect dockson "off by default" is "$(first dockson everyDock)" false
expect dockson "turned on: the choice is kept" grep -q "EveryScreen=true" "$work/dockson/config/plasmafusionrc"
expect dockson "  ensure-topbars.js ran (it adds the docks)" is "$(panel dockson 2)" "bottom 0: launcher dock dock"
expect dockson "no error" is "$(value dockson errorText)" ""

run docksize "{\"screens\": 2, \"showConfig\": true, \"showHeight\": true, \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$LAUNCHER\", \"$DOCK\"]},
  {\"location\": \"bottom\", \"screen\": 1, \"widgets\": [\"$DOCK\"]},
  {\"location\": \"bottom\", \"screen\": 2, \"widgets\": [\"$DOCK\"]}]}" \
  waitshell "get dockSize" "get groupWindows" "set dockSize 0" "set groupWindows false" save "wait 500" \
  "get dockSize" "get groupWindows" "get needsSave" "get errorText"
expect docksize "the shell did not crash" alive docksize
expect docksize "read: Medium, grouped (the dock's defaults)" is "$(first docksize dockSize) $(first docksize groupWindows)" "1 true"
expect docksize "Small and grouping off on the main dock, its panel 60 px" \
  is "$(panel docksize 2)" "bottom 0 h60: launcher dock{General/dockSize=0,General/groupWindows=false}"
expect docksize "  and on the second screen's dock" is "$(panel docksize 3)" "bottom 1 h60: dock{General/dockSize=0,General/groupWindows=false}"
expect docksize "  the dock of an unplugged screen gets the keys, its panel keeps 72 px" \
  is "$(panel docksize 4)" "bottom 2 h72: dock{General/dockSize=0,General/groupWindows=false}"
expect docksize "  the top bar is left alone" is "$(panel docksize 1)" "top 0 h34: appname clockpill systemtray quicksettings"
expect docksize "applied: the page shows them, nothing pending" \
  is "$(value docksize dockSize) $(value docksize groupWindows) $(value docksize needsSave)" "0 false false"
expect docksize "no error" is "$(value docksize errorText)" ""

run docksizeframe "{\"showHeight\": true, \"panels\": [{\"location\": \"bottom\", \"height\": 88, \"widgets\": [\"$DOCK\"]}]}" \
  waitshell "set dockSize 2" save "wait 500" "get errorText"
expect docksizeframe "the headroom frame's 88 (Medium) becomes Large's 94" is "$(panel docksizeframe 1)" "bottom 0 h94: dock"
expect docksizeframe "no error" is "$(value docksizeframe errorText)" ""

run docksizetablet "{\"showConfig\": true, \"showHeight\": true, \"panels\": [{\"location\": \"bottom\", \"height\": 80,
  \"config\": {\"PlasmaFusion/tabletApplied\": \"true\", \"PlasmaFusion/laptopHeight\": 72}, \"widgets\": [\"$DOCK\"]}]}" \
  waitshell "set dockSize 0" save "wait 500" "get errorText"
expect docksizetablet "tablet posture: the panel keeps 80 px, the height it gets back is Small's 60" \
  is "$(panel docksizetablet 1)" "bottom 0{PlasmaFusion/laptopHeight=60,PlasmaFusion/tabletApplied=true} h80: dock{General/dockSize=0}"
expect docksizetablet "no error" is "$(value docksizetablet errorText)" ""

run docksizeread "{\"panels\": [
  {\"location\": \"bottom\", \"widgets\": [{\"type\": \"$DOCK\", \"config\": {\"General/dockSize\": 2, \"General/groupWindows\": \"false\"}}]},
  {\"location\": \"bottom\", \"screen\": 1, \"widgets\": [{\"type\": \"$DOCK\", \"config\": {\"General/dockSize\": 0}}]}]}" \
  waitshell "get dockSize" "get groupWindows"
expect docksizeread "the first dock's size and grouping (Large, off; the string false)" \
  is "$(value docksizeread dockSize) $(value docksizeread groupWindows)" "2 false"
run docksizeodd "{\"panels\": [{\"location\": \"bottom\", \"widgets\": [{\"type\": \"$DOCK\", \"config\": {\"General/dockSize\": 7}}]}]}" \
  waitshell "get dockSize"
expect docksizeodd "a size the dock does not know shows as Medium" is "$(value docksizeodd dockSize)" 1

run dockpos "{\"screens\": 2, \"showConfig\": true, \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$LAUNCHER\", \"$DOCK\"]},
  {\"location\": \"bottom\", \"screen\": 1, \"widgets\": [\"$DOCK\"]},
  {\"location\": \"bottom\", \"screen\": 2, \"widgets\": [\"$DOCK\"]}]}" \
  waitshell "get dockPosition" "set dockPosition 1" save "wait 500" "get dockPosition" "get needsSave" "get errorText"
expect dockpos "the shell did not crash" alive dockpos
expect dockpos "read: Bottom" is "$(first dockpos dockPosition)" 0
expect dockpos "Left: the main dock's panel" is "$(panel dockpos 2)" "left 0: launcher dock"
expect dockpos "  the second screen's" is "$(panel dockpos 3)" "left 1: dock"
expect dockpos "  and the unplugged screen's" is "$(panel dockpos 4)" "left 2: dock"
expect dockpos "  the top bar stays at the top" is "$(panel dockpos 1)" "top 0: appname clockpill systemtray quicksettings"
expect dockpos "applied: Left on the page, nothing pending" is "$(value dockpos dockPosition) $(value dockpos needsSave)" "1 false"
expect dockpos "no error" is "$(value dockpos errorText)" ""

run dockposread "{\"panels\": [{\"location\": \"right\", \"widgets\": [\"$DOCK\"]}]}" waitshell "get dockPosition"
expect dockposread "a dock on the right reads as Right" is "$(value dockposread dockPosition)" 2

run dockpostablet "{\"showConfig\": true, \"panels\": [{\"location\": \"bottom\", \"height\": 80,
  \"config\": {\"PlasmaFusion/tabletApplied\": \"true\", \"PlasmaFusion/laptopLocation\": \"right\"}, \"widgets\": [\"$DOCK\"]}]}" \
  waitshell "get dockPosition" "set dockPosition 1" save "wait 500" "get errorText"
expect dockpostablet "tablet posture: the page shows the edge it goes back to (Right)" is "$(first dockpostablet dockPosition)" 2
expect dockpostablet "  Left: still at the bottom, Left given back after" \
  is "$(panel dockpostablet 1)" "bottom 0{PlasmaFusion/laptopLocation=left,PlasmaFusion/tabletApplied=true}: dock"
expect dockpostablet "no error" is "$(value dockpostablet errorText)" ""

run topbarhide "{\"screens\": 2, \"showHiding\": true, \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$LAUNCHER\", \"$DOCK\"]},
  {\"screen\": 1, \"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$QS\"]},
  {\"screen\": 2, \"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$QS\"]}]}" \
  waitshell "get topBarAutoHide" "set topBarAutoHide true" save "wait 500" "get topBarAutoHide" "get needsSave" "get errorText"
expect topbarhide "the shell did not crash" alive topbarhide
expect topbarhide "read: off" is "$(first topbarhide topBarAutoHide)" false
expect topbarhide "on: the main top bar hides" is "$(panel topbarhide 1)" "top 0 autohide: appname clockpill systemtray quicksettings"
expect topbarhide "  the second screen's too" is "$(panel topbarhide 3)" "top 1 autohide: appname clockpill quicksettings"
expect topbarhide "  the dock keeps its hiding" is "$(panel topbarhide 2)" "bottom 0 dodgewindows: launcher dock"
expect topbarhide "  the unplugged screen's bar is left alone" is "$(panel topbarhide 4)" "top 2 none: appname clockpill quicksettings"
expect topbarhide "applied: on, nothing pending" is "$(value topbarhide topBarAutoHide) $(value topbarhide needsSave)" "true false"
expect topbarhide "no error" is "$(value topbarhide errorText)" ""
expect topbarhide "  the choice kept for bars whose screen comes back (plasmafusionrc [TopBar] AutoHide)" \
  is "$(sed -n '/^\[TopBar\]/,/^\[/s/^AutoHide=//p' "$work/topbarhide/config/plasmafusionrc")" true

# The bars' change fails (the shell's script fails): the choice is not kept in plasmafusionrc
# either, or the tablet script would bring it in later.
run topbarhidefail "{\"failScripts\": \"var HIDING\", \"panels\": [{\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$QS\"]}]}" \
  waitshell "set topBarAutoHide true" save "wait 500" "get errorText"
expect topbarhidefail "the change fails: the page says so" is "$(value topbarhidefail errorText | grep -c 'top bar setting could not be changed')" 1
expect topbarhidefail "  and plasmafusionrc keeps no choice" is "$(sed -n '/^\[TopBar\]/,/^\[/s/^AutoHide=//p' "$work/topbarhidefail/config/plasmafusionrc" 2>/dev/null)" ""

# The only Fusion bar on a screen that is not connected: no switch (Apply could change no bar).
run topbarhideunplugged "{\"screens\": 1, \"panels\": [{\"screen\": 1, \"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$QS\"]}]}" \
  waitshell "get topBarHidingAvailable"
expect topbarhideunplugged "the only bar on an unplugged screen: no switch" is "$(value topbarhideunplugged topBarHidingAvailable)" false
expect topbarhideunplugged "  the shell did not crash" alive topbarhideunplugged

# A Fusion bar without the app name (the clock pill and quick settings): the switch is there for it.
run topbarhidenoname "{\"showHiding\": true, \"panels\": [{\"widgets\": [\"$CLOCK\", \"$QS\"]}]}" \
  waitshell "get topBarHidingAvailable" "set topBarAutoHide true" save "wait 500" "get errorText"
expect topbarhidenoname "a bar without the app name: the switch is there" is "$(value topbarhidenoname topBarHidingAvailable)" true
expect topbarhidenoname "  and hides it" is "$(panel topbarhidenoname 1)" "top 0 autohide: clockpill quicksettings"

run topbarhideread "{\"panels\": [{\"hiding\": \"autohide\", \"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$QS\"]}]}" \
  waitshell "get topBarAutoHide"
expect topbarhideread "a bar that hides reads as on" is "$(value topbarhideread topBarAutoHide)" true

run topbarhidetablet "{\"showConfig\": true, \"showHiding\": true, \"panels\": [{\"height\": 44,
  \"config\": {\"PlasmaFusion/tabletApplied\": \"true\", \"PlasmaFusion/laptopHiding\": \"autohide\"},
  \"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$QS\"]}]}" \
  waitshell "get topBarAutoHide" "set topBarAutoHide false" save "wait 500" "get errorText"
expect topbarhidetablet "tablet posture: the page shows the hiding it goes back to (on)" is "$(first topbarhidetablet topBarAutoHide)" true
expect topbarhidetablet "  off: the bar still shows, off given back after" \
  is "$(panel topbarhidetablet 1)" "top 0{PlasmaFusion/laptopHiding=none,PlasmaFusion/tabletApplied=true} none: appname clockpill quicksettings"
expect topbarhidetablet "no error" is "$(value topbarhidetablet errorText)" ""
run topbarhidetablet2 "{\"showConfig\": true, \"showHiding\": true, \"panels\": [{\"height\": 44,
  \"config\": {\"PlasmaFusion/tabletApplied\": \"true\", \"PlasmaFusion/laptopHiding\": \"none\"},
  \"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$QS\"]}]}" \
  waitshell "set topBarAutoHide true" save "wait 500" "get errorText"
expect topbarhidetablet2 "tablet posture, on: the bar still shows, on given back after" \
  is "$(panel topbarhidetablet2 1)" "top 0{PlasmaFusion/laptopHiding=autohide,PlasmaFusion/tabletApplied=true} none: appname clockpill quicksettings"

qs_key() { panel "$1" "$2" | sed -n "s/.*quicksettings{[^}]*General\/$3=\([^,}]*\).*/\1/p"; }
is_pos_int() { [[ $1 =~ ^[0-9]+$ ]] && [ "$1" -gt 0 ]; }

run qswidth "{\"screens\": 2, \"showConfig\": true, \"panels\": [
  {\"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$TRAY\", \"$QS\"]},
  {\"location\": \"bottom\", \"widgets\": [\"$LAUNCHER\", \"$DOCK\"]},
  {\"screen\": 1, \"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$QS\"]},
  {\"screen\": 2, \"widgets\": [\"$APPNAME\", \"$CLOCK\", \"$QS\"]}]}" \
  waitshell "get quickSettingsWidth" \
  "set quickSettingsWidth 355" "set quickSettingsWidth 561" "set quickSettingsWidth 0" "set quickSettingsWidth -10" \
  "get quickSettingsWidth" "get needsSave" \
  "set quickSettingsWidth 440" "get needsSave" save "wait 500" \
  "get quickSettingsWidth" "get needsSave" "get errorText"
expect qswidth "the shell did not crash" alive qswidth
expect qswidth "read: default 356 px" is "$(first qswidth quickSettingsWidth)" 356
expect qswidth "out-of-range sets (355, 561, 0, -10) are rejected without dirtying" \
  is "$(sed -n 's/^kcmctl: quickSettingsWidth=//p' "$work/qswidth/kcmctl.log" | sed -n '2p') $(first qswidth needsSave)" "356 false"
expect qswidth "valid 440 marks needsSave before Apply" \
  is "$(sed -n 's/^kcmctl: needsSave=//p' "$work/qswidth/kcmctl.log" | sed -n '2p')" true
expect qswidth "popupWidth=440 written to the main bar's quick settings" is "$(qs_key qswidth 1 popupWidth)" 440
expect qswidth "  and to the second screen's bar" is "$(qs_key qswidth 3 popupWidth)" 440
expect qswidth "  and to an unplugged screen's bar" is "$(qs_key qswidth 4 popupWidth)" 440
expect qswidth "  the dock is left alone" is "$(panel qswidth 2)" "bottom 0: launcher dock"
rev1=$(qs_key qswidth 1 sharedRevision)
rev3=$(qs_key qswidth 3 sharedRevision)
rev4=$(qs_key qswidth 4 sharedRevision)
expect qswidth "sharedRevision stamped as a positive timestamp ($rev1)" is_pos_int "$rev1"
expect qswidth "  and identical across all three bars ($rev1, $rev3, $rev4)" is "$rev1:$rev1" "$rev3:$rev4"
expect qswidth "applied: 440 on the page, nothing pending" is "$(value qswidth quickSettingsWidth) $(value qswidth needsSave)" "440 false"
expect qswidth "no error" is "$(value qswidth errorText)" ""

prepare_qswidthdefaults() {
  printf '[KDE]\nLookAndFeelPackage=org.plasmafusion.dark.desktop\n' >"$1/config/kdeglobals"
  printf '[Effect-overview]\nBorderActivate=9\n[Desktops]\nRows=1\n' >"$1/config/kwinrc"
}
run qswidthdefaults "{\"screens\": 2, \"showConfig\": true, \"panels\": [
  {\"widgets\": [\"$CLOCK\", {\"type\": \"$QS\", \"config\": {\"General/popupWidth\": 440, \"General/sharedRevision\": 9000000000000}}]},
  {\"screen\": 1, \"widgets\": [\"$CLOCK\", {\"type\": \"$QS\", \"config\": {\"General/popupWidth\": 440, \"General/sharedRevision\": 9000000000000}}]}]}" \
  waitshell "get quickSettingsWidth" defaults "get quickSettingsWidth" "get needsSave" save "wait 500" \
  "get quickSettingsWidth" "get needsSave" "get errorText"
expect qswidthdefaults "reads 440 from the widgets" is "$(first qswidthdefaults quickSettingsWidth)" 440
expect qswidthdefaults "Defaults resets to 356 as a pending change" \
  is "$(sed -n 's/^kcmctl: quickSettingsWidth=//p' "$work/qswidthdefaults/kcmctl.log" | sed -n '2p') $(first qswidthdefaults needsSave)" "356 true"
expect qswidthdefaults "Apply writes popupWidth=356 and bumps a future sharedRevision monotonically (bar 0)" \
  is "$(qs_key qswidthdefaults 1 popupWidth):$(qs_key qswidthdefaults 1 sharedRevision)" "356:9000000000001"
expect qswidthdefaults "  and on bar 1" \
  is "$(qs_key qswidthdefaults 2 popupWidth):$(qs_key qswidthdefaults 2 sharedRevision)" "356:9000000000001"
expect qswidthdefaults "applied: 356, nothing pending, no error" \
  is "$(value qswidthdefaults quickSettingsWidth) $(value qswidthdefaults needsSave) $(value qswidthdefaults errorText)" "356 false "

run qswidthread "{\"screens\": 2, \"panels\": [
  {\"widgets\": [\"$APPNAME\", {\"type\": \"$QS\", \"config\": {\"General/popupWidth\": 380, \"General/sharedRevision\": 1000}}]},
  {\"screen\": 1, \"widgets\": [\"$APPNAME\", {\"type\": \"$QS\", \"config\": {\"General/popupWidth\": 480, \"General/sharedRevision\": 2000}}]}]}" \
  waitshell "get quickSettingsWidth"
expect qswidthread "newest sharedRevision wins across panels (480 over stale 380)" is "$(value qswidthread quickSettingsWidth)" 480

run qswidthhigh "{\"panels\": [{\"widgets\": [{\"type\": \"$QS\", \"config\": {\"General/popupWidth\": 999}}]}]}" \
  waitshell "get quickSettingsWidth"
expect qswidthhigh "out-of-range high widget value clamps to 560" is "$(value qswidthhigh quickSettingsWidth)" 560

run qswidthlow "{\"panels\": [{\"widgets\": [{\"type\": \"$QS\", \"config\": {\"General/popupWidth\": 100}}]}]}" \
  waitshell "get quickSettingsWidth"
expect qswidthlow "out-of-range low widget value clamps to 356" is "$(value qswidthlow quickSettingsWidth)" 356

run qswidthbad "{\"panels\": [{\"widgets\": [{\"type\": \"$QS\", \"config\": {\"General/popupWidth\": \"bogus\"}}]}]}" \
  waitshell "get quickSettingsWidth"
expect qswidthbad "non-numeric widget value falls back to 356" is "$(value qswidthbad quickSettingsWidth)" 356

run qswidthnoqs "{\"showConfig\": true, \"panels\": [{\"widgets\": [\"$APPNAME\", \"$CLOCK\"]}, {\"location\": \"bottom\", \"widgets\": [\"$DOCK\"]}]}" \
  waitshell "get quickSettingsAvailable" "set quickSettingsWidth 440" save "wait 500" "get quickSettingsWidth" "get errorText"
expect qswidthnoqs "no quick settings widget: unavailable" is "$(value qswidthnoqs quickSettingsAvailable)" false
expect qswidthnoqs "  keeps 356 without error" is "$(value qswidthnoqs quickSettingsWidth):$(value qswidthnoqs errorText)" "356:"

# Failed popupWidth write (e.g. widget disappeared or shell script failed) must retain previous
# width in m_saved/m_current rather than recording the rejected value as applied.
run qswidtherror "{\"showConfig\": true, \"failScripts\": \"writeConfig(\\\"sharedRevision\\\"\", \"panels\": [
  {\"widgets\": [\"$APPNAME\", {\"type\": \"$QS\", \"config\": {\"General/popupWidth\": 380}}]}]}" \
  waitshell "get quickSettingsWidth" "set quickSettingsWidth 440" save "get quickSettingsWidth" \
  "wait 500" "get quickSettingsWidth" "get needsSave" "get errorText"
expect qswidtherror "failed popupWidth write retains 380 immediately after save (before async reload)" \
  is "$(sed -n 's/^kcmctl: quickSettingsWidth=//p' "$work/qswidtherror/kcmctl.log" | sed -n '2p')" 380
expect qswidtherror "  retains 380 cleanly and reports an error" \
  is "$(value qswidtherror quickSettingsWidth):$(value qswidtherror needsSave)" "380:false"
expect qswidtherror "  sets errorText on rejected write" test -n "$(value qswidtherror errorText)"

# Updating another shared Quick Settings key (keyboardPolicy) must sync popupWidth from the newest
# widget onto an unplugged panel before bumping sharedRevision so equal revisions stay consistent.
run qswidthsyncrev "{\"screens\": 1, \"showConfig\": true, \"panels\": [
  {\"screen\": 1, \"widgets\": [\"$APPNAME\", {\"type\": \"$QS\", \"config\": {\"General/popupWidth\": 380, \"General/sharedRevision\": 1000}}]},
  {\"screen\": 0, \"widgets\": [\"$APPNAME\", {\"type\": \"$QS\", \"config\": {\"General/popupWidth\": 480, \"General/sharedRevision\": 2000}}]}]}" \
  waitshell "get quickSettingsWidth" "set keyboardPolicy 1" save "wait 500" \
  "get quickSettingsWidth" "get keyboardPolicy" "get errorText"
expect qswidthsyncrev "unplugged bar receives newest popupWidth=480 alongside keyboardPolicy=touch" \
  is "$(qs_key qswidthsyncrev 1 popupWidth):$(qs_key qswidthsyncrev 1 keyboardPolicy)" "480:touch"
expect qswidthsyncrev "on-screen bar keeps popupWidth=480 with keyboardPolicy=touch" \
  is "$(qs_key qswidthsyncrev 2 popupWidth):$(qs_key qswidthsyncrev 2 keyboardPolicy)" "480:touch"
expect qswidthsyncrev "both bars share the new revision" \
  is "$(qs_key qswidthsyncrev 1 sharedRevision)" "$(qs_key qswidthsyncrev 2 sharedRevision)"
expect qswidthsyncrev "KCM keeps quickSettingsWidth=480 without error" \
  is "$(value qswidthsyncrev quickSettingsWidth):$(value qswidthsyncrev errorText)" "480:"

if [ "$failures" -gt 0 ]; then
  echo "FAIL: $failures failed"
  exit 1
fi
echo "PASS: the module's panel changes"
