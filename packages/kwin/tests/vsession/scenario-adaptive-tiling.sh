#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck shell=bash
#
# Adaptive tiling (plasmafusion-placement) in a private Wayland session. Four test apps with app
# ids of their own (layout_windows.py open) start one at a time on an empty desktop:
#   1. the toggle on the first app starts a session on the default master/stack layout, and the
#      next three join its stack;
#   2. Use Dwindle Layout lays the three members out again on the same anchor, with no second
#      session; Use Master/Stack Layout and Use Dwindle Layout switch back and forth on it;
#   3. focus alone moves no frame;
#   4. a member dragged with the pointer leaves the session and keeps its place through a close,
#      a later launch, the anchor's maximize and full screen, a policy switch and the untoggle;
#   5. maximize and full screen of the anchor come back to the same column;
#   6. a member that KWin quick tiles stays where KWin tiled it;
#   7. the untoggle returns the managed windows to their floats;
#   8. placement memory holds the dragged window's place and no automatic cell, and the script
#      logged no error.
# Every phase is recorded as out/phase-NAME.json with a screenshot; layout_windows.py phase
# checks it. The layout actions are invoked by name and need no key in this private HOME.
# Run: tools/vsession/remote.sh adaptive-1 packages/kwin/tests/vsession/scenario-adaptive-tiling.sh SEED 1440x900 480
#      SEED is a make-seed.sh seed (layout_windows.py in ~/pfk) with the tools tree at ~/pf-tools.
#      PFV_SCALE=1.333333 with 1920x1200 is the ThinkPad's own 1440x900 at 133%; the checks allow
#      one logical pixel for a fractional scale. A decoration whose title bar is off the output's
#      pixels (the seed's Aurorae SVG theme: 50 px, 66.67 device pixels at 133%) leaves the native
#      admission no reachable frame, so it answers 7 and no session starts.
exec 2>&1
export OUT
# -E: the ERR trap also fires inside helper functions.
set -Eeuo pipefail
set -x
CHK=$OUT/checks.txt
KLOG=$OUT/kwin.log
pass() { echo "PASS $*" >>"$CHK"; }
fail() { echo "FAIL $*" >>"$CHK"; }
info() { echo "INFO $*" >>"$CHK"; }
trap 'fail "the scenario stopped at line $LINENO: $BASH_COMMAND"' ERR
K() { python3 "$HOME/pf-tools/tests/lib/pfkwin.py" "$@" 2>>"$OUT/errors.log"; }
LW=$HOME/pfk/layout_windows.py
ID=org.plasmafusion.adaptive
export LW_APP_PREFIX=$ID.
TILE="Plasma Fusion: Tile Workspace"
MASTER_STACK="Plasma Fusion: Use Master/Stack Layout"
DWINDLE="Plasma Fusion: Use Dwindle Layout"
pids=()

# A missing action is a failed check, not the end of the run: the control run without the
# layout actions goes on to show the layout checks failing.
shortcut() {
  qdbus org.kde.kglobalaccel /component/kwin org.kde.kglobalaccel.Component.invokeShortcut "$1" ||
    fail "the shortcut could not be invoked: $1"
}
phase() { python3 "$LW" phase "$1" "$2" 2>>"$OUT/errors.log"; shot "$1"; }
# win_js APP JS: JS runs with w = the newest open normal window of APP (null when none); it
# calls report() once.
win_js() {
  K run "var l = workspace.windowList(), w = null;
    for (var i = 0; i < l.length; ++i) { var c = l[i]; if (c.normalWindow && !c.deleted && String(c.resourceClass) === '$ID.$1') { w = c; } }
    $2"
}
activate() { win_js "$1" "if (w) { workspace.activeWindow = w; } report(!!w);" >/dev/null; sleep 0.5; }
close_app() { win_js "$1" "if (w) { w.closeWindow(); } report(!!w);" >/dev/null; }
frame_of() { # APP -> "x y w h", or none
  win_js "$1" "if (w) { var g = w.frameGeometry; report([g.x, g.y, g.width, g.height]); } else { report(null); }" |
    python3 -c 'import json, sys; d = json.load(sys.stdin); print("none" if d is None else " ".join("%g" % v for v in d))'
}
open_app() { # APP: start it and wait until KWin has its window
  local _
  python3 "$LW" open "$ID.$1" "Adaptive ${1^}" 200x120 900 >>"$OUT/apps.log" 2>&1 &
  pids+=("$!")
  for _ in $(seq 1 40); do
    [ "$(frame_of "$1")" != none ] && return 0
    sleep 0.25
  done
  fail "the $1 window did not open"
  return 1
}
# drag_title APP X Y: drag the window's title bar with the pointer until its top-left corner is
# at X Y of the work area: inside the screen, away from every edge (no quick tile, no snap).
drag_title() {
  local frame area gx gy tx ty
  # Raised first: the grab must land on this window's title bar, not on one stacked above it.
  activate "$1"
  frame=$(frame_of "$1")
  area=$(K windows | python3 -c 'import json, sys; w = json.load(sys.stdin)["outputs"][0]["work"]; print(w["x"], w["y"])')
  # shellcheck disable=SC2086 # the frame's four and the area's two numbers are separate arguments
  read -r gx gy tx ty < <(python3 -c '
import sys
fx, fy, fw, fh, ax, ay, x, y = (float(v) for v in sys.argv[1:9])
gx, gy = round(fx + fw / 2), round(fy + 14)
print(gx, gy, round(gx + ax + x - fx), round(gy + ay + y - fy))' $frame $area "$2" "$3")
  pfinput "drag $gx $gy $tx $ty 20 0.02 0.3 0.3"
}

# ---- the script, enabled in this private HOME only, with the layout settings the checks use, and
# the decoration a Fusion session uses: it snaps its title bar to the output's pixels, which the
# native admission needs at a fractional scale (the seed's Aurorae SVG theme does not).
kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key library org.plasmafusion.decoration
kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key theme --delete
kwriteconfig6 --file kwinrc --group Plugins --key plasmafusion-placementEnabled true
kwriteconfig6 --file kwinrc --group Script-plasmafusion-placement --key MasterFraction 0.5
kwriteconfig6 --file kwinrc --group Script-plasmafusion-placement --key StackGap 8
qdbus org.kde.KWin /KWin reconfigure
sleep 3
deco=$(qdbus org.kde.KWin /KWin supportInformation 2>>"$OUT/errors.log" | grep -m1 '^Plugin: ' || true)
[ "$deco" = "Plugin: org.plasmafusion.decoration" ] && pass "the decoration is Plasma Fusion's" ||
  fail "the decoration is not Plasma Fusion's: $deco"
loaded=$(qdbus org.kde.KWin /Scripting org.kde.kwin.Scripting.isScriptLoaded plasmafusion-placement)
[ "$loaded" = true ] && pass "the placement script is loaded" || fail "the placement script is not loaded"
qdbus org.kde.kglobalaccel /component/kwin org.kde.kglobalaccel.Component.shortcutNames >"$OUT/shortcuts.txt" 2>>"$OUT/errors.log" || true
for s in "$TILE" "$MASTER_STACK" "$DWINDLE"; do
  grep -qxF "$s" "$OUT/shortcuts.txt" && pass "the action is registered: $s" || fail "the action is not registered: $s"
done

# ---- 1. an empty desktop; the toggle on the first app starts the session on master/stack
phase p0-empty '{"gone": ["alpha", "beta", "gamma", "delta"], "within": 0}'
open_app alpha
activate alpha
phase p1-float '{"centered": ["alpha"], "tiled": {"alpha": false}}'
sessions=$(grep -ac 'plasmafusion-placement: tiling: on' "$KLOG" || true)
shortcut "$TILE"
phase p1-anchor '{"tiled": {"alpha": true}, "moved": {"alpha": "p1-float"}}'
open_app beta
phase p2-one '{"anchor": "alpha", "layout": "master-stack", "members": ["beta"], "same": {"alpha": "p1-anchor"}}'
open_app gamma
phase p2-two '{"anchor": "alpha", "layout": "master-stack", "members": ["beta", "gamma"], "same": {"alpha": "p1-anchor"}}'
open_app delta
phase p2-joined '{"anchor": "alpha", "layout": "master-stack", "members": ["beta", "gamma", "delta"], "same": {"alpha": "p1-anchor"}}'

# ---- 2. explicit dwindle on the same anchor; master/stack and dwindle again
shortcut "$DWINDLE"
phase p3-dwindle '{"anchor": "alpha", "layout": "dwindle", "members": ["beta", "gamma", "delta"], "same": {"alpha": "p1-anchor"}}'
shortcut "$MASTER_STACK"
phase p3-master-stack '{"anchor": "alpha", "layout": "master-stack", "members": ["beta", "gamma", "delta"], "same": {"alpha": "p1-anchor"}}'
shortcut "$DWINDLE"
phase p3-dwindle-again '{"anchor": "alpha", "layout": "dwindle", "members": ["beta", "gamma", "delta"], "same": {"alpha": "p1-anchor"}}'
now=$(grep -ac 'plasmafusion-placement: tiling: on' "$KLOG" || true)
[ "$now" = $((sessions + 1)) ] && pass "one session for the toggle and the layout switches ($now)" ||
  fail "the toggle and the layout switches started $((now - sessions)) session(s), not 1"

# ---- 3. focus alone moves no frame
for app in beta gamma delta alpha; do activate "$app"; done
phase p4-focus '{"same": {"alpha": "p3-dwindle-again", "beta": "p3-dwindle-again", "gamma": "p3-dwindle-again", "delta": "p3-dwindle-again"}, "within": 0}'

# ---- 4. a member dragged with the pointer leaves the session for good
drag_title beta 60 80
phase p5-dragged '{"anchor": "alpha", "layout": "dwindle", "members": ["gamma", "delta"], "same": {"alpha": "p1-anchor"}, "away": {"beta": "p3-dwindle-again"}, "tiled": {"beta": false}}'
close_app delta
phase p6-closed '{"anchor": "alpha", "layout": "dwindle", "members": ["gamma"], "same": {"alpha": "p1-anchor", "beta": "p5-dragged"}, "gone": ["delta"]}'
open_app delta
phase p6-relaunched '{"anchor": "alpha", "layout": "dwindle", "members": ["gamma", "delta"], "same": {"alpha": "p1-anchor", "beta": "p5-dragged"}}'

# ---- 5. maximize and full screen of the anchor come back to the same column
win_js alpha "if (w) { w.setMaximize(true, true); } report(!!w);" >/dev/null
phase p7-maximized '{"fields": {"alpha": {"maximize": 3}}, "same": {"beta": "p5-dragged"}}'
win_js alpha "if (w) { w.setMaximize(false, false); } report(!!w);" >/dev/null
phase p7-restored '{"anchor": "alpha", "layout": "dwindle", "members": ["gamma", "delta"], "same": {"alpha": "p1-anchor", "beta": "p5-dragged"}, "fields": {"alpha": {"maximize": 0}}}'
win_js alpha "if (w) { w.fullScreen = true; } report(!!w);" >/dev/null
phase p7-full-screen '{"fields": {"alpha": {"fullScreen": true}}, "same": {"beta": "p5-dragged"}}'
win_js alpha "if (w) { w.fullScreen = false; } report(!!w);" >/dev/null
phase p7-windowed '{"anchor": "alpha", "layout": "dwindle", "members": ["gamma", "delta"], "same": {"alpha": "p1-anchor", "beta": "p5-dragged"}, "fields": {"alpha": {"fullScreen": false}}}'

# ---- 6. a member that KWin quick tiles stays where KWin tiled it
activate gamma
qdbus org.kde.kglobalaccel /component/kwin org.kde.kglobalaccel.Component.invokeShortcut "Window Quick Tile Left"
phase p8-quick-tiled '{"anchor": "alpha", "layout": "dwindle", "members": ["delta"], "same": {"alpha": "p1-anchor", "beta": "p5-dragged"}, "tiled": {"gamma": true}, "moved": {"gamma": "p7-windowed"}}'
shortcut "$MASTER_STACK"
phase p8-master-stack '{"anchor": "alpha", "layout": "master-stack", "members": ["delta"], "same": {"alpha": "p1-anchor", "beta": "p5-dragged", "gamma": "p8-quick-tiled"}, "tiled": {"gamma": true}}'

# ---- 7. the untoggle: the managed windows go back to their floats, the user's places stay
activate alpha
shortcut "$TILE"
# The relaunched delta joined as it opened; where KWin opened it depends on the windows it
# cascaded past, so its float is checked by what it must be: the size it opened with (every
# test app opens at one size), on the work area, off its cell.
phase p9-untoggled '{"same": {"alpha": "p1-float", "beta": "p5-dragged", "gamma": "p8-quick-tiled"}, "sizeLike": {"delta": ["p1-float", "alpha"]}, "onscreen": ["delta"], "away": {"delta": "p6-relaunched"}, "tiled": {"alpha": false, "delta": false, "gamma": true}}'

# ---- 8. placement memory, the script's log, KWin still answering
sleep 4 # the memory coalesces its writes for about 2 s
# The dragged window's place is the user's and is recorded; no automatic cell is.
python3 "$LW" memory '{"beta": "p5-dragged"}' 2>>"$OUT/errors.log"
grep -a 'plasmafusion-placement' "$KLOG" >"$OUT/placement-journal.log" || true
errors=$(grep -acE 'TypeError|ReferenceError|Error:' "$OUT/placement-journal.log" || true)
[ "$errors" = 0 ] && pass "the placement script logged no error" || fail "the placement script logged $errors error line(s)"
qdbus org.kde.KWin /Scripting org.kde.kwin.Scripting.isScriptLoaded plasmafusion-placement >/dev/null &&
  pass "KWin answers at the end" || fail "KWin does not answer at the end"

# The apps go with the scenario; the session teardown stops anything left.
for app in alpha beta gamma delta; do close_app "$app" || true; done
sleep 1
for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done
set +e
