#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ctest driver (tests/CMakeLists.txt, test kcmctl-tiling-presets): guided zero-collision dynamic
# tiling shortcut presets on kcm_plasmafusion against a stateful stand-in KGlobalAccel
# (packages/powerfx/tests/mock-session.py --kglobalaccel --kglobalaccel-state) on a private D-Bus
# session. Exercises dynamicTilingAvailable (marker and /component/kwin shortcutNames), preset
# apply (vim and arrows), 4-int (ai) wire marshalling, conflict detection and non-stealing,
# user-bound shortcut preservation across switches and revert to off, unregistered action skip,
# watched config reload, and defaults.
#
#   run-tiling-presets.sh KCMCTL PLUGIN_DIR WORKDIR
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
kcmctl=$1 plugins=$2 work=$3
powerfx=$here/../../powerfx
for t in node python3 dbus-run-session busctl kreadconfig6; do
  command -v "$t" >/dev/null || { echo "FAIL: run-tiling-presets.sh needs $t"; exit 1; }
done

rm -rf "$work"
mkdir -p "$work/home" "$work/data" "$work/cache" "$work/state" "$work/runtime" "$work/bin"
chmod 700 "$work/runtime"
work=$(cd "$work" && pwd)
unset DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS
export HOME=$work/home XDG_DATA_HOME=$work/data XDG_CACHE_HOME=$work/cache
export XDG_STATE_HOME=$work/state XDG_RUNTIME_DIR=$work/runtime XDG_DATA_DIRS=$work/nodata
export QT_PLUGIN_PATH=$plugins QT_QPA_PLATFORM=offscreen
install -m 0755 "$here/../../config-write/plasma-fusion-config-write" "$work/bin/"
export PATH=$work/bin:$PATH

cat >"$work/layout.json" <<'JSON'
{"knownWidgetTypes": ["org.plasmafusion.appname", "org.plasmafusion.quicksettings", "org.plasmafusion.dock"],
 "desktops": [{"id": 1, "widgets": []}],
 "panels": [{"id": 2, "location": "top", "widgets": [
               {"id": 3, "type": "org.plasmafusion.appname", "config": {}},
               {"id": 4, "type": "org.plasmafusion.quicksettings", "config": {}}]},
            {"id": 5, "location": "bottom", "opacity": "translucent", "widgets": [
               {"id": 6, "type": "org.plasmafusion.dock", "config": {}}]}]}
JSON

cat >"$work/inner.sh" <<'EOF2'
set -u
work=$1 kcmctl=$2 powerfx=$3
N=0 FAIL=0
check() { local d=$1; shift; N=$((N + 1)); if "$@"; then echo "ok $N $d"; else FAIL=$((FAIL + 1)); echo "not ok $N $d"; fi; }

session() {
  local name=$1 state_file=$2; shift 2
  : >"$work/calls.log"
  : >"$work/calls.log.writes"
  rm -f "$work/mock-session.out"
  python3 "$powerfx/tests/mock-session.py" --address "$DBUS_SESSION_BUS_ADDRESS" --layout "$work/layout.json" \
    --log "$work/calls.log" --node "$(command -v node)" --kwin-config --kglobalaccel --kglobalaccel-state "$state_file" \
    >"$work/mock-session.out" 2>&1 &
  local mock=$!
  for _ in $(seq 300); do grep -q ready "$work/mock-session.out" 2>/dev/null && break; sleep 0.1; done
  check "stand-in session ready ($name)" grep -q ready "$work/mock-session.out"
  local rc=0
  printf '%s\n' waitshell "wait 150" "$@" "get tilingShortcutPreset" "get dynamicTilingAvailable" "get tilingShortcutNote" "get errorText" \
    | timeout 120 "$kcmctl" >"$work/$name.log" 2>&1 || rc=$?
  kill "$mock" 2>/dev/null; wait "$mock" 2>/dev/null
  check "kcmctl exited cleanly ($name)" test "$rc" -eq 0
}

val() { sed -n "s/^kcmctl: $2=//p" "$work/$1.log" | tail -1; }
kga_get() {
  python3 - "$1" "$2" "$3" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
seqs = s.get("components", {}).get(sys.argv[2], {}).get(sys.argv[3], [])
print(",".join(str(x[0]) for x in seqs))
PY
}

# 1. Unavailable when neither full-profile marker nor KWin Tile Workspace action exists.
export XDG_CONFIG_HOME=$work/cfg-unavail
mkdir -p "$XDG_CONFIG_HOME"
cat >"$work/kga-empty.json" <<'JSON'
{"components": {"kwin": {"Overview": []}}}
JSON
session unavail "$work/kga-empty.json" "set tilingShortcutPreset 1"
check "unavailable without marker or KWin action" test "$(val unavail dynamicTilingAvailable)" = false
check "  setting vim while unavailable is ignored" test "$(val unavail tilingShortcutPreset)" = 0

# 2. Available via full-profile marker alone (even if KWin has no tiling actions yet).
mkdir -p "$XDG_DATA_HOME/plasma-fusion"
printf 'kwin=6.8.4-1.pf1\ntag=v6.8.4-pf1\n' >"$XDG_DATA_HOME/plasma-fusion/full-profile"
session marker "$work/kga-empty.json"
check "available when full-profile marker exists" test "$(val marker dynamicTilingAvailable)" = true
rm -rf "$XDG_DATA_HOME/plasma-fusion"

# 3. Available via /component/kwin shortcutNames without full-profile marker; apply vim preset cleanly.
export XDG_CONFIG_HOME=$work/cfg-main
mkdir -p "$XDG_CONFIG_HOME"
cat >"$work/kga-all19.json" <<'JSON'
{"components": {
  "kwin": {
    "Plasma Fusion: Tile Workspace": [],
    "Plasma Fusion: Use Master/Stack Layout": [],
    "Plasma Fusion: Use Dwindle Layout": [],
    "Plasma Fusion: Use Columns Layout": [],
    "Plasma Fusion: Toggle Master Column Width": [],
    "Plasma Fusion: Promote Window to Master": [],
    "Plasma Fusion: Tile Focus Master": [],
    "Plasma Fusion: Tile Focus Next": [],
    "Plasma Fusion: Tile Focus Previous": [],
    "Plasma Fusion: Toggle Window Floating": [],
    "Plasma Fusion: Toggle Tile Zoom": [],
    "Plasma Fusion: Tile Focus Left": [],
    "Plasma Fusion: Tile Focus Down": [],
    "Plasma Fusion: Tile Focus Up": [],
    "Plasma Fusion: Tile Focus Right": [],
    "Plasma Fusion: Tile Swap Left": [],
    "Plasma Fusion: Tile Swap Down": [],
    "Plasma Fusion: Tile Swap Up": [],
    "Plasma Fusion: Tile Swap Right": [],
    "Plasma Fusion: Snap Layouts": [[268435546, 0, 0, 0]]
  },
  "KDE Keyboard Layout Switcher": {
    "Switch to Next Keyboard Layout": [[402653259, 0, 0, 0]],
    "Switch to Last-Used Keyboard Layout": [[402653260, 0, 0, 0]]
  },
  "org.example.app": {
    "DoThing": []
  }
}}
JSON
session apply-vim "$work/kga-all19.json" "set tilingShortcutPreset 1" save
check "available via KWin shortcutNames (no marker)" test "$(val apply-vim dynamicTilingAvailable)" = true
check "vim preset saved without errors" bash -c '[ "$(sed -n "s/^kcmctl: tilingShortcutPreset=//p" "$0" | tail -1)" = 1 ] && [ -z "$(sed -n "s/^kcmctl: errorText=//p" "$0" | tail -1)" ]' "$work/apply-vim.log"
check "  vim preset binds all 19/19 with zero conflicts against Snap Layouts Meta+Z and KDE Keyboard Layout Switcher" bash -c '
  [ -z "$(sed -n "s/^kcmctl: tilingShortcutNote=//p" "$0" | tail -1)" ] &&
  python3 - "$1" <<PY
import json, sys
s = json.load(open(sys.argv[1]))
kwin = s["components"]["kwin"]
assert kwin["Plasma Fusion: Snap Layouts"] == [[268435546, 0, 0, 0]], kwin
tiling = {k: v for k, v in kwin.items() if k != "Plasma Fusion: Snap Layouts"}
assert len(tiling) == 19 and all(len(v) == 1 for v in tiling.values()), tiling
kls = s["components"]["KDE Keyboard Layout Switcher"]
assert kls["Switch to Next Keyboard Layout"] == [[402653259, 0, 0, 0]], kls
assert kls["Switch to Last-Used Keyboard Layout"] == [[402653260, 0, 0, 0]], kls
PY' "$work/apply-vim.log" "$work/kga-all19.json"
check "  4-int wire check: zero ShortKeySeq errors" bash -c '! grep -q ShortKeySeq "$0"' "$work/calls.log"
check "  Tile Workspace bound to Meta+Shift+Space (0x12000020 = 301989920)" test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Tile Workspace")" = "301989920"
check "  Use Columns Layout bound to Meta+Shift+C (0x12000043 = 301989955)" test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Use Columns Layout")" = "301989955"
check "  Toggle Tile Zoom bound to Meta+Shift+Z (0x1200005a = 301989978)" test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Toggle Tile Zoom")" = "301989978"
check "  Promote Window bound to Meta+Shift+Return (0x13000004 = 318767108)" test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Promote Window to Master")" = "318767108"
check "  Toggle Window Floating bound to Meta+Shift+F (0x12000046 = 301989958)" test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Toggle Window Floating")" = "301989958"
check "  Tile Focus Left bound to Ctrl+Meta+H (0x14000048 = 335544392)" test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Tile Focus Left")" = "335544392"
check "  Tile Focus Up bound to Ctrl+Meta+K (0x1400004b = 335544395, no Meta+Alt+K clash)" test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Tile Focus Up")" = "335544395"
check "  Tile Focus Right bound to Ctrl+Meta+L (0x1400004c = 335544396, no Meta+Alt+L clash)" test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Tile Focus Right")" = "335544396"
check "  Tile Swap Right bound to Ctrl+Meta+Shift+L (0x1600004c = 369098828)" test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Tile Swap Right")" = "369098828"
check "  plasmafusionrc records TilingPreset=vim and TilingPresetOwned" bash -c '
  [ "$(kreadconfig6 --file plasmafusionrc --group Shortcuts --key TilingPreset)" = vim ] &&
  kreadconfig6 --file plasmafusionrc --group Shortcuts --key TilingPresetOwned | grep -qF "Plasma Fusion: Tile Workspace" &&
  kreadconfig6 --file plasmafusionrc --group Shortcuts --key TilingPresetOwned | grep -qF "Plasma Fusion: Use Columns Layout" &&
  kreadconfig6 --file plasmafusionrc --group Shortcuts --key TilingPresetOwned | grep -qF "Plasma Fusion: Toggle Tile Zoom" &&
  kreadconfig6 --file plasmafusionrc --group Shortcuts --key TilingPresetOwned | grep -qF "Plasma Fusion: Toggle Window Floating"'

# 4. User customizes Tile Workspace to Meta+F9 (0x11000038 = 285212728) and external app holds Meta+Alt+M (0x1800004d = 402653261).
# Switching vim -> arrows must: preserve Meta+F9, skip conflicting Master/Stack (releasing old vim key and naming org.example.app / DoThing), and move the other 17 to arrow keys!
python3 - "$work/kga-all19.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["components"]["kwin"]["Plasma Fusion: Tile Workspace"] = [[0x11000038, 0, 0, 0]]
s["components"]["org.example.app"]["DoThing"] = [[0x1800004D, 0, 0, 0]]
json.dump(s, open(sys.argv[1], "w"), indent=2)
PY
session switch-arrows "$work/kga-all19.json" "set tilingShortcutPreset 2" save
check "vim->arrows: preset switched cleanly without stealing" test -z "$(val switch-arrows errorText)"
check "  user custom binding Meta+F9 preserved on Tile Workspace" test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Tile Workspace")" = "285212728"
check "  external holder org.example.app / DoThing untouched" test "$(kga_get "$work/kga-all19.json" org.example.app DoThing)" = "402653261"
check "  conflicting Master/Stack released old vim key (not left stale)" test -z "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Use Master/Stack Layout")"
check "  Use Columns Layout moved to Meta+Alt+C (0x18000043 = 402653251)" \
  test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Use Columns Layout")" = "402653251"
check "  Toggle Tile Zoom moved to Meta+Alt+Z (0x1800005a = 402653274)" \
  test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Toggle Tile Zoom")" = "402653274"
check "  non-conflicting Toggle Master Column Width bound to Ctrl+Meta+Alt+Right (0x1d000014 = 486539284)" \
  test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Toggle Master Column Width")" = "486539284"
check "  Toggle Window Floating moved to Meta+Alt+F (0x18000046 = 402653254)" \
  test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Toggle Window Floating")" = "402653254"
check "  Tile Focus Left moved to Meta+Alt+Shift+Left (0x1b000012 = 452984850)" \
  test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Tile Focus Left")" = "452984850"
check "  Tile Swap Right moved to Ctrl+Meta+Alt+Shift+Right (0x1f000014 = 520093716)" \
  test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Tile Swap Right")" = "520093716"
check "  tilingShortcutNote reports exact component / action and kept custom count" bash -c '
  note=$(sed -n "s/^kcmctl: tilingShortcutNote=//p" "$0" | tail -1)
  grep -qF "org.example.app / DoThing" <<<"$note" && grep -qF "Kept 1 custom binding." <<<"$note"' "$work/switch-arrows.log"

# 5. Revert to Off (0): clears ONLY preset-owned arrow bindings and keeps user custom Meta+F9!
session revert-off "$work/kga-all19.json" "set tilingShortcutPreset 0" save
check "revert to Off: clears preset-owned Toggle Master Column Width" test -z "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Toggle Master Column Width")"
check "  clears preset-owned Columns, Tile Zoom, Toggle Window Floating and Tile Swap Right" bash -c '
  [ -z "$1" ] && [ -z "$2" ] && [ -z "$3" ] && [ -z "$4" ]' _ \
  "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Use Columns Layout")" \
  "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Toggle Tile Zoom")" \
  "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Toggle Window Floating")" \
  "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Tile Swap Right")"
check "  keeps user custom Meta+F9 on Tile Workspace" test "$(kga_get "$work/kga-all19.json" kwin "Plasma Fusion: Tile Workspace")" = "285212728"
check "  keeps external org.example.app / DoThing" test "$(kga_get "$work/kga-all19.json" org.example.app DoThing)" = "402653261"
check "  records TilingPreset=off and removes TilingPresetOwned" bash -c '
  [ "$(kreadconfig6 --file plasmafusionrc --group Shortcuts --key TilingPreset)" = off ] &&
  [ -z "$(kreadconfig6 --file plasmafusionrc --group Shortcuts --key TilingPresetOwned)" ]'

# 6. Unregistered actions (older KWin build with only 6 actions) are skipped gracefully.
export XDG_CONFIG_HOME=$work/cfg-partial
mkdir -p "$XDG_CONFIG_HOME"
cat >"$work/kga-partial.json" <<'JSON'
{"components": {
  "kwin": {
    "Plasma Fusion: Tile Workspace": [],
    "Plasma Fusion: Use Master/Stack Layout": [],
    "Plasma Fusion: Use Dwindle Layout": [],
    "Plasma Fusion: Tile Focus Master": [],
    "Plasma Fusion: Tile Focus Next": [],
    "Plasma Fusion: Tile Focus Previous": []
  }
}}
JSON
session partial-vim "$work/kga-partial.json" "set tilingShortcutPreset 1" save
check "partial KWin (6 actions): binds registered actions without error" bash -c '
  [ -z "$(sed -n "s/^kcmctl: errorText=//p" "$0" | tail -1)" ] &&
  [ "$(sed -n "s/^kcmctl: tilingShortcutPreset=//p" "$0" | tail -1)" = 1 ]' "$work/partial-vim.log"
check "  Tile Focus Next bound to Meta+Shift+J (0x1200004a = 301989962)" test "$(kga_get "$work/kga-partial.json" kwin "Plasma Fusion: Tile Focus Next")" = "301989962"
check "  tilingShortcutNote notes 13 unregistered actions skipped" grep -qF "Skipped 13 actions not registered in this KWin." "$work/partial-vim.log"

# 7. Pre-existing user bindings matching vim stay unowned (explicit empty TilingPresetOwned) and survive revert to off.
export XDG_CONFIG_HOME=$work/cfg-prebound
mkdir -p "$XDG_CONFIG_HOME"
cat >"$work/kga-prebound.json" <<'JSON'
{"components": {
  "kwin": {
    "Plasma Fusion: Tile Workspace": [[301989920, 0, 0, 0]],
    "Plasma Fusion: Use Master/Stack Layout": [[402653261, 0, 0, 0]],
    "Plasma Fusion: Use Dwindle Layout": [[402653252, 0, 0, 0]],
    "Plasma Fusion: Toggle Master Column Width": [[469762124, 0, 0, 0]],
    "Plasma Fusion: Promote Window to Master": [[318767108, 0, 0, 0]],
    "Plasma Fusion: Tile Focus Master": [[301989960, 0, 0, 0]],
    "Plasma Fusion: Tile Focus Next": [[301989962, 0, 0, 0]],
    "Plasma Fusion: Tile Focus Previous": [[301989963, 0, 0, 0]]
  }
}}
JSON
session prebound-vim "$work/kga-prebound.json" "set tilingShortcutPreset 1" save
check "pre-existing vim keys: plasmafusionrc records explicit empty TilingPresetOwned=" \
  grep -qxF 'TilingPresetOwned=' "$XDG_CONFIG_HOME/plasmafusionrc"
session prebound-off "$work/kga-prebound.json" "set tilingShortcutPreset 0" save
check "pre-existing vim keys: revert to Off preserves user-created Tile Workspace binding" \
  test "$(kga_get "$work/kga-prebound.json" kwin "Plasma Fusion: Tile Workspace")" = "301989920"

# 8. External plasmafusionrc [Shortcuts] change triggers watched reload, and defaults resets to 0.
export XDG_CONFIG_HOME=$work/cfg-partial
session watched-reload "$work/kga-partial.json" \
  "sh plasma-fusion-config-write --file plasmafusionrc --group Shortcuts --key TilingPreset arrows" \
  "wait 900" "get tilingShortcutPreset" defaults
check "watched config reload picks up TilingPreset=arrows" grep -q '^kcmctl: tilingShortcutPreset=2$' "$work/watched-reload.log"
check "defaults resets tilingShortcutPreset to 0 (off)" test "$(val watched-reload tilingShortcutPreset)" = 0

# 9. Tiling tuning properties and ActiveWindowBorder: defaults, range checks, save + KWin reconfigure, watched reload.
export XDG_CONFIG_HOME=$work/cfg-tuning
mkdir -p "$XDG_CONFIG_HOME"
session tiling-tuning "$work/kga-empty.json" \
  "get activeWindowBorder" "get tilingGap" "get tilingMasterFraction" \
  "get tilingSmartGaps" "get tilingLayoutOsd" "get tilingDefaultLayout" "get tilingAutoFloatApps" \
  "set tilingGap 49" "set tilingMasterFraction 24" "set tilingDefaultLayout spiral" \
  "set activeWindowBorder true" "set tilingGap 48" "set tilingMasterFraction 25" \
  "set tilingSmartGaps true" "set tilingLayoutOsd false" "set tilingDefaultLayout columns" \
  "set tilingAutoFloatApps kcalc, , org.kde.spectacle, KCalc" \
  save \
  "get activeWindowBorder" "get tilingGap" "get tilingMasterFraction" \
  "get tilingSmartGaps" "get tilingLayoutOsd" "get tilingDefaultLayout" "get tilingAutoFloatApps"
check "tiling tuning: initial clean defaults match main.xml (StackGap=8, MasterFraction=50, LayoutSwitchOsd=true)" bash -c '
  [ "$(sed -n "s/^kcmctl: tilingGap=//p" "$0" | head -1)" = 8 ] &&
  [ "$(sed -n "s/^kcmctl: tilingMasterFraction=//p" "$0" | head -1)" = 50 ] &&
  [ "$(sed -n "s/^kcmctl: tilingLayoutOsd=//p" "$0" | head -1)" = true ]' "$work/tiling-tuning.log"
check "tiling tuning: writes plasmafusionrc ActiveWindowBorder and kwinrc [Script-plasmafusion-placement]" bash -c '
  [ "$(kreadconfig6 --file plasmafusionrc --group Decoration --key ActiveWindowBorder)" = true ] &&
  [ "$(kreadconfig6 --file kwinrc --group Script-plasmafusion-placement --key StackGap)" = 48 ] &&
  [ "$(kreadconfig6 --file kwinrc --group Script-plasmafusion-placement --key MasterFraction)" = 0.25 ] &&
  [ "$(kreadconfig6 --file kwinrc --group Script-plasmafusion-placement --key SmartGaps)" = true ] &&
  [ "$(kreadconfig6 --file kwinrc --group Script-plasmafusion-placement --key LayoutSwitchOsd)" = false ] &&
  [ "$(kreadconfig6 --file kwinrc --group Script-plasmafusion-placement --key DefaultWorkspaceLayout)" = columns ] &&
  [ "$(kreadconfig6 --file kwinrc --group Script-plasmafusion-placement --key AutoFloatApps)" = "kcalc, org.kde.spectacle" ]'
check "  triggers KWin reconfigure so live placement refits immediately" grep -q 'kwin reconfigure' "$work/calls.log"
check "  AutoFloatApps normalized on save without leaving dirty state" \
  test "$(val tiling-tuning tilingAutoFloatApps)" = "kcalc, org.kde.spectacle"

# Normalized length boundary: 64 distinct 31-char comma-joined IDs (raw 2047 <= 2048, normalized
# 2110 > 2048) must be rejected so reload never drops it, while 2048-char normalized value persists.
AF_TOO_LONG=$(python3 -c 'print(",".join(f"app{i:02d}_" + "x" * 25 for i in range(64)))')
AF_EXACT=$(python3 -c 'print(",".join((f"app{i:02d}_" + "x" * (25 if i < 2 else 24)) for i in range(64)))')
AF_EXACT_NORM=$(python3 -c 'print(", ".join((f"app{i:02d}_" + "x" * (25 if i < 2 else 24)) for i in range(64)))')
session tiling-autof-overflow "$work/kga-empty.json" \
  "set tilingAutoFloatApps $AF_TOO_LONG" \
  save \
  "get tilingAutoFloatApps"
check "  AutoFloatApps rejects 2047-char input whose normalized form exceeds 2048 chars" \
  test "$(val tiling-autof-overflow tilingAutoFloatApps)" = "kcalc, org.kde.spectacle"
session tiling-autof-exact "$work/kga-empty.json" \
  "set tilingAutoFloatApps $AF_EXACT" \
  save \
  "get tilingAutoFloatApps"
session tiling-autof-exact-reload "$work/kga-empty.json" "get tilingAutoFloatApps"
check "  AutoFloatApps accepts exact 2048-char normalized boundary and reloads intact" \
  test "$(val tiling-autof-exact-reload tilingAutoFloatApps)" = "$AF_EXACT_NORM"
# Restore short value before watched reload test below.
session tiling-autof-reset "$work/kga-empty.json" "set tilingAutoFloatApps kcalc, org.kde.spectacle" save

session tiling-reload "$work/kga-empty.json" \
  "sh plasma-fusion-config-write --file kwinrc --group Script-plasmafusion-placement --key StackGap 40" \
  "sh plasma-fusion-config-write --file kwinrc --group Script-plasmafusion-placement --key MasterFraction 0.30" \
  "sh plasma-fusion-config-write --file kwinrc --group Script-plasmafusion-placement --key LayoutSwitchOsd --type bool true" \
  "sh plasma-fusion-config-write --file kwinrc --group Script-plasmafusion-placement --key DefaultWorkspaceLayout master-stack" \
  "wait 900" \
  "get tilingGap" "get tilingMasterFraction" "get tilingLayoutOsd" "get tilingDefaultLayout" \
  "set tilingLayoutOsd false" \
  defaults \
  "get activeWindowBorder" "get tilingGap" "get tilingMasterFraction" \
  "get tilingSmartGaps" "get tilingLayoutOsd" "get tilingDefaultLayout" "get tilingAutoFloatApps"
check "tiling tuning: watched kwinrc reload picks up StackGap=40, MasterFraction=0.30, LayoutSwitchOsd=true, master-stack" bash -c '
  grep -q "^kcmctl: tilingGap=40$" "$0" &&
  grep -q "^kcmctl: tilingMasterFraction=30$" "$0" &&
  grep -q "^kcmctl: tilingLayoutOsd=true$" "$0" &&
  grep -q "^kcmctl: tilingDefaultLayout=master-stack$" "$0"' "$work/tiling-reload.log"
check "  defaults resets tiling tuning and ActiveWindowBorder cleanly" bash -c '
  [ "$(sed -n "s/^kcmctl: activeWindowBorder=//p" "$0" | tail -1)" = false ] &&
  [ "$(sed -n "s/^kcmctl: tilingGap=//p" "$0" | tail -1)" = 8 ] &&
  [ "$(sed -n "s/^kcmctl: tilingMasterFraction=//p" "$0" | tail -1)" = 50 ] &&
  [ "$(sed -n "s/^kcmctl: tilingSmartGaps=//p" "$0" | tail -1)" = false ] &&
  [ "$(sed -n "s/^kcmctl: tilingLayoutOsd=//p" "$0" | tail -1)" = true ] &&
  [ "$(sed -n "s/^kcmctl: tilingDefaultLayout=//p" "$0" | tail -1)" = floating ] &&
  [ -z "$(sed -n "s/^kcmctl: tilingAutoFloatApps=//p" "$0" | tail -1)" ]' "$work/tiling-reload.log"

echo "$((N - FAIL)) of $N passed"
[ "$FAIL" = 0 ]
EOF2

status=0
dbus-run-session --config-file="$here/session-bus.conf" -- bash "$work/inner.sh" "$work" "$kcmctl" "$powerfx" || status=$?
if [ "$status" != 0 ]; then
  for f in "$work"/*.log; do echo "--- $f"; cat "$f"; done
  echo "FAIL: kcmctl-tiling-presets"
  exit 1
fi
echo "PASS: kcmctl-tiling-presets"
