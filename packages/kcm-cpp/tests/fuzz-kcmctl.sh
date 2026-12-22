#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ctest driver (tests/CMakeLists.txt, test kcmctl-fuzz): random rounds for the settings module from
# bash's generator seeded with PF_FUZZ_SEED (default 1), so the same seed repeats the same rounds;
# PF_FUZZ_COUNT rounds (default 25). Each round
#   - writes kdeglobals, kwinrc, plasmafusionrc and baloofilerc with valid, odd and broken values
#     for the keys the module reads (the touchpad gestures' names and the desktops' number and rows
#     among them; or leaves a key, a group or a file out), and sometimes adds the high-contrast
#     scheme and the previous-desktop theme the module looks for;
#   - writes a settings file for "Import settings…" with valid, odd and wrongly typed values (or
#     one cut short, or none);
#   - runs kcmctl with random commands: set (valid and invalid values), get, dump, load, save,
#     defaults, the module's actions (importing that file, exporting, and previewing, saving and
#     cancelling a copy for sharing included);
#   - checks that kcmctl exits normally and that every integer property it reports is in range.
# The programs the module starts (plasma-apply-lookandfeel, plasma-apply-colorscheme, systemctl)
# are stand-ins that exit with a random status: kcmctl runs with PATH holding only them. As in
# run-kcmctl.sh it runs in a scratch HOME, on a private D-Bus session without service activation
# (session-bus.conf) and without display variables, so nothing reaches a real session. Under
# tools/sanitizers/run.sh a memory error or undefined behaviour stops kcmctl and fails the round.
#
#   fuzz-kcmctl.sh KCMCTL PLUGIN_DIR WORKDIR
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
kcmctl=$1 plugins=$2 work=$3
seed=${PF_FUZZ_SEED:-1} rounds=${PF_FUZZ_COUNT:-25}
RANDOM=$seed

rm -rf "$work"
mkdir -p "$work/home" "$work/config" "$work/data" "$work/cache" "$work/state" "$work/runtime" "$work/bin" "$work/logs"
chmod 700 "$work/runtime"
unset DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS
export HOME=$work/home XDG_CONFIG_HOME=$work/config XDG_DATA_HOME=$work/data XDG_CACHE_HOME=$work/cache
export XDG_STATE_HOME=$work/state XDG_RUNTIME_DIR=$work/runtime
export QT_PLUGIN_PATH=$plugins QT_QPA_PLATFORM=offscreen
export PF_STUB_DIR=$work/bin

# Stand-ins for the programs the module runs (bash builtins only: PATH holds nothing else).
for tool in plasma-apply-lookandfeel plasma-apply-colorscheme systemctl; do
  cat >"$work/bin/$tool" <<'EOF'
#!/bin/bash
printf '%s\n' "$(<"$PF_STUB_DIR/output")"
exit "$(<"$PF_STUB_DIR/status")"
EOF
  chmod +x "$work/bin/$tool"
done

# Everything that draws from RANDOM runs in this shell: bash seeds a subshell's RANDOM anew, so a
# pipeline or a $(...) would make a run differ from the next one with the same seed.
# REPLY = one of the arguments.
pick() {
  local i=$((RANDOM % $# + 1))
  REPLY=${!i}
}
long=$(printf '%0400d' 0)
# REPLY = one of the arguments, or (one time in three) an odd value.
value() {
  if ((RANDOM % 3 == 0)); then
    pick '' ' ' Unknown -1 2147483648 nan 1e308 0x10 '#zzz' 1,2 300,-20,7 '[General]' 'a=b' \
      $'\xc3\xa9\xe2\x80\xae' "$long"
  else
    pick "$@"
  fi
}
# The lines of the file being written.
lines=()
group() {
  lines+=("[$1]")
}
# A key line KEY=VALUE, left out one time in six.
entry() {
  if ((RANDOM % 6 != 0)); then
    value "${@:2}"
    lines+=("$1=$REPLY")
  fi
}
# One time in four, a broken or unusual line.
garbage() {
  if ((RANDOM % 4 == 0)); then
    # shellcheck disable=SC2016 # [$i] is KConfig's mark for an immutable key or group
    pick '[Unclosed' '=novalue' 'NoEquals' 'Key[$i]=locked' '[KDE][$i]' '[]' 'Key[de]=localized' \
      $'Bytes=\x01\x02\x7f\xff' "Long$long=x" ' Spaces = around '
    lines+=("$REPLY")
  fi
}
# FILE gets the lines collected so far, or (one time in eight) is removed.
flush() {
  if ((RANDOM % 8 == 0)); then
    rm -f "$1"
  else
    printf '%s\n' "${lines[@]}" >"$1"
  fi
  lines=()
}

write_config() {
  local c=$work/config
  garbage
  group 'KDE'
  entry LookAndFeelPackage org.plasmafusion.dark.desktop org.plasmafusion.light.desktop org.kde.breezedark.desktop
  entry AutomaticLookAndFeel true false
  entry DefaultLightLookAndFeel org.plasmafusion.light.desktop org.kde.breeze.desktop
  entry DefaultDarkLookAndFeel org.plasmafusion.dark.desktop org.kde.breezedark.desktop
  entry AnimationDurationFactor 0 0.5 1 2
  entry DndBehavior AlwaysAsk MoveIfSameDevice
  garbage
  group 'General'
  entry AccentColor 47,111,223 '#2f6fdf' 255,255,255 0,0,0,0
  entry LastUsedCustomAccentColor 47,111,223 200,40,40
  entry accentColorFromWallpaper true false
  entry ColorScheme PlasmaFusionDark PlasmaFusionLight PlasmaFusionHighContrast BreezeDark
  group 'Colors:Window'
  entry BackgroundNormal 27,32,49 240,242,247 '#ffffff'
  garbage
  flush "$c/kdeglobals"
  group 'org.kde.kdecoration2'
  entry library org.plasmafusion.decoration org.kde.kwin.aurorae.v2 org.kde.breeze
  entry theme __aurorae__svg__PlasmaFusionDark __aurorae__svg__PlasmaFusionLight-Left __aurorae__svg__PlasmaFusionDark-Left
  entry ButtonsOnLeft M MS ''
  entry ButtonsOnRight IAX HIAX ''
  garbage
  group 'Effect-overview'
  entry BorderActivate 7 9 7,9 3
  group 'Input'
  entry TabletMode auto on off
  group 'Script-plasmafusion-tablet'
  entry WindowMode fullscreen windowed
  entry DockHiding overApps none
  entry EdgeLeft true false
  entry EdgeRight true false
  group 'Script-plasmafusion-snap'
  entry GestureSwipeUp3 overview none Grid teleport ''
  entry GestureSwipeLeft3 windows snaplayouts quicksettings
  entry GesturePinchIn4 launcher notifications desktop
  group 'Script-plasmafusion-placement'
  entry StackGap 0 8 16 48 -5 999
  entry MasterFraction 0.25 0.5 0.75 1.5 -1 nan 1e308
  entry SmartGaps true false
  entry LayoutSwitchOsd true false
  entry DefaultWorkspaceLayout floating master-stack dwindle columns spiral ''
  entry AutoFloatApps '' kcalc 'kcalc, org.kde.spectacle'
  group 'Desktops'
  entry Number 1 2 4 9 0
  entry Rows 1 2 3 0 99
  group 'Plugins'
  entry blurEnabled true false
  entry plasmafusion-snapEnabled true false
  garbage
  flush "$c/kwinrc"
  group 'Decoration'
  entry ButtonStyle RightGlyphs LeftCircles ShowOnHover
  entry SnapLayoutsOnHover true false
  entry KeepAboveBorder true false
  entry ShadowCsd true false
  entry ActiveWindowBorder true false
  group 'Effects'
  entry Glass Full Reduced Solid solid
  group 'TopBar'
  entry EveryScreen true false
  entry SolidNextToWindows true false
  garbage
  group 'Power'
  entry LighterOnCritical true false
  entry Tier critical low full
  entry UserGlass Full Solid
  entry UserDockMagnify true false
  group 'Motion'
  entry PreviousAnimationDurationFactor 1 0.5
  group 'Shortcuts'
  entry TilingPreset off vim arrows invalid
  entry TilingPresetOwned 'Plasma Fusion: Tile Workspace' ''
  garbage
  flush "$c/plasmafusionrc"
  group 'General'
  entry 'only basic indexing' true false
  flush "$c/baloofilerc"

  # What the module looks for in the data directories: the high-contrast scheme and the
  # previous-desktop theme (restorePreviousDesktop needs it).
  rm -rf "$work/data/color-schemes" "$work/data/plasma"
  if ((RANDOM % 2 == 0)); then
    mkdir -p "$work/data/color-schemes"
    printf '[General]\nName=Plasma Fusion High Contrast\n' >"$work/data/color-schemes/PlasmaFusionHighContrast.colors"
  fi
  if ((RANDOM % 2 == 0)); then
    mkdir -p "$work/data/plasma/look-and-feel/org.plasmafusion.previous.desktop"
    echo '{"KPlugin": {"Id": "org.plasmafusion.previous.desktop"}}' >"$work/data/plasma/look-and-feel/org.plasmafusion.previous.desktop/metadata.json"
  fi

  # How the stand-ins answer this round.
  pick 0 0 0 1 2
  echo "$REPLY" >"$work/bin/status"
  pick '' 'Applied.' 'error: no such package' "$long"
  printf '%s' "$REPLY" >"$work/bin/output"
}

# REPLY = a JSON value: one of the arguments, or (one time in ten: the file has many of them, and
# one odd value refuses it) an odd one.
json_value() {
  if ((RANDOM % 10 == 0)); then
    pick '""' '"x"' 0 -1 1.5 2147483648 1e308 true false null '[]' '{}' '"\u2028"' "\"$long\"" '[[[[]]]]' '{"a": {"b": []}}'
  else
    pick "$@"
  fi
}
# The settings file importSettings reads (settingsfile.cpp): whole, cut short, or not there.
write_settings_file() {
  local f=$work/settings.json format version glass corner accent color gesture row qsw tgap tmf tsg tlo tdl taf awb scsd dl lv screen location height mode config type key s
  json_value '"plasma-fusion-settings"'; format=$REPLY
  json_value 1 2; version=$REPLY
  json_value 0 1 2; glass=$REPLY
  json_value true false; corner=$REPLY
  json_value 0 1 2; accent=$REPLY
  json_value '"#2f6fdf"' '"red"' '"#zz"'; color=$REPLY
  json_value 0 4 8 9; gesture=$REPLY
  json_value true false; row=$REPLY
  json_value 355 356 440 560 561; qsw=$REPLY
  json_value -1 0 8 16 48 49; tgap=$REPLY
  json_value 24 25 50 75 76; tmf=$REPLY
  json_value true false; tsg=$REPLY
  json_value true false; tlo=$REPLY
  json_value '"floating"' '"master-stack"' '"dwindle"' '"columns"' '"spiral"'; tdl=$REPLY
  json_value '""' '"kcalc, org.kde.spectacle"' '"bad\n[Group]"'; taf=$REPLY
  json_value true false; awb=$REPLY
  json_value true false; scsd=$REPLY
  json_value '{}' '{"desk-1": "dwindle"}' '{"desk-2": "columns"}' '{"../bad": "dwindle"}' '{"desk-1": "invalid"}'; dl=$REPLY
  json_value 1; lv=$REPLY
  json_value 0 1 5; screen=$REPLY
  json_value '"top"' '"bottom"' '"left"'; location=$REPLY
  json_value 34 72; height=$REPLY
  json_value '"fill"' '"custom"'; mode=$REPLY
  json_value '[]' '[{"group": ["General"], "keys": {"a": "b"}}]' '[{"group": [], "keys": {}}]'; config=$REPLY
  json_value '"org.plasmafusion.dock"' '""'; type=$REPLY
  json_value '"Meta+A"' '""' '"Not a key"'; key=$REPLY
  s="{\"format\": $format, \"version\": $version, \"settings\": {\"glass\": $glass, \"hotCorner\": $corner, \"accentMode\": $accent,"
  s+=" \"accentColor\": $color, \"gesturePinchIn\": $gesture, \"desktopsInOneRow\": $row, \"quickSettingsWidth\": $qsw,"
  s+=" \"shadowCsd\": $scsd, \"activeWindowBorder\": $awb, \"tilingGap\": $tgap, \"tilingMasterFraction\": $tmf, \"tilingSmartGaps\": $tsg,"
  s+=" \"tilingLayoutOsd\": $tlo, \"tilingDefaultLayout\": $tdl, \"tilingAutoFloatApps\": $taf}, \"desktopLayouts\": $dl,"
  s+=" \"layout\": {\"version\": $lv, \"panels\": [{\"screen\": $screen, \"location\": $location,"
  s+=" \"height\": $height, \"floating\": false, \"lengthMode\": $mode, \"alignment\": \"center\", \"hiding\": \"none\","
  s+=" \"opacity\": \"adaptive\", \"config\": $config, \"widgets\": [{\"type\": $type, \"shortcut\": $key, \"config\": $config}]}]}}"
  case $((RANDOM % 8)) in
    0) rm -f "$f" ;;
    1) printf '%s' "${s:0:$((RANDOM % ${#s}))}" >"$f" ;;
    *) printf '%s\n' "$s" >"$f" ;;
  esac
}

ints=(style buttonStyle snapTrigger tilingGap tilingMasterFraction tilingShortcutPreset glass magnifiedSize dockSize dockPosition iconSize dndBehavior tabletMode tabletApps tabletDock keyboardPolicy
  quickSettingsWidth gestureSwipeUp gestureSwipeDown gestureSwipeLeft gestureSwipeRight gesturePinchIn gesturePinchOut)
bools=(magnify globalMenu hotCorner keepAboveBorder shadowCsd activeWindowBorder tilingSmartGaps tilingLayoutOsd highContrast reduceMotion solidTopBar everyScreen everyDock desktopIcons lighterOnCritical
  fileContentIndexing edgeLeft edgeRight homeIndicator systemMeters launcherRecentFiles launcherRecentApps launcherPlaces desktopsInOneRow groupWindows
  topBarAutoHide alwaysShowIsland sharingIncludeSnippets sharingIncludeWorkspaceSets)
texts=(tilingDefaultLayout tilingAutoFloatApps)
reads=(accentMode accentColor wallpaperColor shellRunning dockAvailable launcherAvailable liveChipsAvailable metersAvailable fusionDecoration errorText infoText
  highContrastAvailable previousDesktopAvailable powerCritical fusionLookAndFeel busy dynamicTilingAvailable shadowCsdAvailable tilingShortcutNote
  sharingSections sharingProblem noSuchProperty)
methods=(setSchemeAccent setWallpaperAccent useFusionDecoration restorePreviousDesktop resetLayout noSuchMethod
  "importSettings $work/settings.json" "importSettings $work/settings.json" "exportSettings $work/export.json"
  previewSharingExport "exportForSharing $work/share.json" cancelSharingExport)

write_commands() {
  local n i
  echo waitshell
  # Every other round starts with importing this round's settings file.
  if ((RANDOM % 2 == 0)); then
    echo "call importSettings $work/settings.json"
  fi
  n=$((RANDOM % 12 + 1))
  for ((i = 0; i < n; i++)); do
    case $((RANDOM % 10)) in
      0) echo dump ;;
      1 | 2)
        pick "${ints[@]}"
        local name=$REPLY
        pick -1 0 1 2 3 7 8 16 32 33 34 35 47 48 55 62 72 73 75 76 355 356 440 560 561 2147483647 -2147483648 9999999999 abc ''
        echo "set $name $REPLY"
        ;;
      3)
        pick "${bools[@]}"
        local name=$REPLY
        pick true false 0 1 yes ''
        echo "set $name $REPLY"
        ;;
      4)
        pick "${ints[@]}" "${bools[@]}" "${texts[@]}" "${reads[@]}"
        echo "get $REPLY"
        ;;
      5 | 6)
        pick load save save defaults
        echo "$REPLY"
        ;;
      7)
        pick "${methods[@]}"
        echo "call $REPLY"
        echo waitidle
        ;;
      8) echo "wait $((RANDOM % 100))" ;;
      9)
        pick "${texts[@]}"
        local name=$REPLY
        pick '' floating master-stack dwindle columns spiral kcalc 'kcalc, org.kde.spectacle'
        echo "set $name $REPLY"
        ;;
    esac
  done
  echo dump
}

# The range of every integer property (kcm.h).
declare -A low=([style]=-1 [accentMode]=0 [buttonStyle]=0 [snapTrigger]=0 [tilingGap]=0 [tilingMasterFraction]=25 [tilingShortcutPreset]=0 [glass]=0 [magnifiedSize]=48 [dockSize]=0 [dockPosition]=0 [iconSize]=0
  [dndBehavior]=0 [tabletMode]=0 [tabletApps]=0 [tabletDock]=0 [keyboardPolicy]=0 [quickSettingsWidth]=356
  [gestureSwipeUp]=0 [gestureSwipeDown]=0 [gestureSwipeLeft]=0 [gestureSwipeRight]=0 [gesturePinchIn]=0 [gesturePinchOut]=0)
declare -A high=([style]=2 [accentMode]=2 [buttonStyle]=2 [snapTrigger]=1 [tilingGap]=48 [tilingMasterFraction]=75 [tilingShortcutPreset]=2 [glass]=2 [magnifiedSize]=72 [dockSize]=2 [dockPosition]=2 [iconSize]=6
  [dndBehavior]=1 [tabletMode]=2 [tabletApps]=1 [tabletDock]=1 [keyboardPolicy]=2 [quickSettingsWidth]=560
  [gestureSwipeUp]=8 [gestureSwipeDown]=8 [gestureSwipeLeft]=8 [gestureSwipeRight]=8 [gesturePinchIn]=8 [gesturePinchOut]=8)

# Prints the reported values outside their range; the status is 1 when there is one.
check_ranges() {
  local line name v status=0
  while IFS= read -r line; do
    name=${line#kcmctl: }
    v=${name#*=}
    name=${name%%=*}
    [ -n "${low[$name]+set}" ] || continue
    if ! [[ $v =~ ^-?[0-9]+$ ]] || ((v < ${low[$name]} || v > ${high[$name]})); then
      echo "out of range: $name=$v (${low[$name]}..${high[$name]})"
      status=1
    fi
  done < <(grep -E '^kcmctl: [A-Za-z]+=' "$1")
  return "$status"
}

echo "seed $seed, $rounds rounds (repeat with PF_FUZZ_SEED=$seed PF_FUZZ_COUNT=$rounds)"
for ((round = 1; round <= rounds; round++)); do
  write_config
  write_settings_file
  log=$work/logs/round-$round.log
  write_commands >"$work/logs/round-$round.commands"
  status=0
  dbus-run-session --config-file="$here/session-bus.conf" -- env PATH="$work/bin" "$kcmctl" \
    <"$work/logs/round-$round.commands" >"$log" 2>&1 || status=$?
  problem=
  if [ "$status" -ne 0 ]; then
    problem="kcmctl exited with $status"
  elif ! grep -q "^kcmctl: plugin $plugins/" "$log"; then
    problem="the module was not loaded from $plugins"
  elif ! ranges=$(check_ranges "$log"); then
    problem=$ranges
  fi
  if [ -n "$problem" ]; then
    echo "--- commands"
    cat "$work/logs/round-$round.commands"
    echo "--- configuration"
    tail -n +1 "$work/config/kdeglobals" "$work/config/kwinrc" "$work/config/plasmafusionrc" 2>/dev/null | cut -c1-200
    echo "--- kcmctl"
    cut -c1-300 "$log"
    echo "FAIL: round $round (seed $seed): $problem"
    exit 1
  fi
  echo "round $round: $(grep -c '^kcmctl: > ' "$log") commands, $(grep -c '^kcmctl: [A-Za-z]*=' "$log") values, tools exit $(<"$work/bin/status")"
done
echo "PASS: $rounds random rounds (seed $seed)"
