# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck shell=bash
#
# Virtual-session scenario (test tooling): the window shadow and title-bar pixel precision across
# HiDPI scales (150 %, 175 %, and 200 % by default). One window over the desktop, screenshot with
# and without it (minimized) at each scale, so shadow-alpha.py can recover the shadow's alpha on
# any background: a = (without - with) / (without - shadow colour).
#
#   PFV_SCALE=2 tools/vsession/remote.sh o1dc-N packages/decoration-cpp/tests/vsession/scenario-hidpi.sh SEED 2880x1800 300
#   PFV_HIDPI_SCALES="1.5 1.75 2" ...   # default; pass a single scale to capture one scale only
#
# Use the light variant (a bright background keeps the 8-bit screenshots precise).
. "$HOME/pf-deco/params.sh"
# shellcheck source=lib.sh
. "$HOME/pf-deco/lib.sh"
AWAY='move 1420 40'

date "+%Y-%m-%d %H:%M:%S" >"$OUT/start.txt"
fusion_desktop
setdeco RightGlyphs default
systemsettings kcm_colors >"$OUT/systemsettings.log" 2>&1 &
sleep 10
check_plugin

output=$(kscreen-doctor -j | python3 -c 'import json, sys; print(json.load(sys.stdin)["outputs"][0]["name"])')
read -r -a hidpi_scales <<<"${PFV_HIDPI_SCALES:-1.5 1.75 2}"

capture_scale() {
  local scale="$1" prefix="$2" tag="$3"
  log "switching output $output to scale $scale"
  kscreen-doctor "output.$output.scale.$scale" >>"$OUT/kscreen.log" 2>&1
  sleep 3
  kwinjs <<'JS'
const s = workspace.windowList().find(w => (w.resourceClass || "").indexOf("systemsettings") >= 0);
if (s) { s.minimized = false; s.frameGeometry = {x: 395, y: 120, width: 650, height: 430}; workspace.activeWindow = s; }
JS
  geom "hidpi-$tag"
  pfinput "$AWAY" 'sleep 1.5'
  shot "${prefix}01-with-window"
  kwinjs <<'JS'
const s = workspace.windowList().find(w => (w.resourceClass || "").indexOf("systemsettings") >= 0);
if (s) { s.minimized = true; }
JS
  sleep 2
  shot "${prefix}02-without-window"
  kwinjs <<'JS'
const s = workspace.windowList().find(w => (w.resourceClass || "").indexOf("systemsettings") >= 0);
if (s) { s.minimized = false; workspace.activeWindow = s; }
JS
  sleep 2
  shot "${prefix}03-with-window-again"
}

for s in "${hidpi_scales[@]}"; do
  case "$s" in
    1.5) capture_scale "1.5" "150pct-" "150pct" ;;
    1.75) capture_scale "1.75" "175pct-" "175pct" ;;
    2|2.0) capture_scale "2" "" "200pct" ;;
    *) capture_scale "$s" "s${s//./_}-" "s${s//./_}" ;;
  esac
done
log "done"
