#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ctest driver (tests/CMakeLists.txt, test kcmctl-settingsfile): the settings module's "Export my
# settings…" and "Import settings…" against a stand-in plasmashell (packages/powerfx/tests/
# mock-session.py with fake-shell.js) on a private D-Bus session without service activation
# (session-bus.conf), in scratch HOMEs, without display variables. The Global Theme's
# export-layout.js and import-layout.js are stand-ins here (packages/look-and-feel/tests/
# layout.test.js tests the real ones): the export one prints a fixed layout (a value in it holds
# U+2028, which the import must escape: QJSEngine refuses it in a string literal, and so does the
# stand-in shell), the import one prints the layout it was given, in its two steps (PHASE remove,
# then add). Export writes the applied settings (not a change still pending)
# and that layout; import into a fresh HOME applies the settings, hands the file's layout to
# import-layout.js, tries the shortcut the file gives (no kglobalaccel answers here, so the key is
# reported as not set) and tells what was left out. A file that is not a settings file of this
# version changes nothing. Needs node and python3 with GObject introspection (mock-session.py).
#
#   run-settings-file.sh KCMCTL PLUGIN_DIR WORKDIR
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
kcmctl=$1 plugins=$2 work=$3
powerfx=$here/../../powerfx
for t in node python3 dbus-run-session busctl; do
  command -v "$t" >/dev/null || { echo "FAIL: run-settings-file.sh needs $t"; exit 1; }
done

rm -rf "$work"
mkdir -p "$work/home" "$work/data" "$work/cache" "$work/state" "$work/runtime" "$work/bin"
chmod 700 "$work/runtime"
work=$(cd "$work" && pwd)
unset DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS
export HOME=$work/home XDG_DATA_HOME=$work/data XDG_CACHE_HOME=$work/cache
export XDG_STATE_HOME=$work/state XDG_RUNTIME_DIR=$work/runtime XDG_DATA_DIRS=$work/nodata
export QT_PLUGIN_PATH=$plugins QT_QPA_PLATFORM=offscreen
for tool in systemctl plasma-apply-lookandfeel plasma-apply-colorscheme; do
  printf '#!/bin/sh\necho "%s $*" >>"%s/programs.log"\n' "$tool" "$work" >"$work/bin/$tool"
  chmod +x "$work/bin/$tool"
done
# The settings writer of this source tree, for the refresh cases' sh commands: it sends the change
# notification kwriteconfig6 --notify can lose when it exits first, and the page would then never
# see the change (docs/parts/config-write.md, #295). It sends with busctl.
install -m 0755 "$here/../../config-write/plasma-fusion-config-write" "$work/bin/"
export PATH=$work/bin:$PATH

# The stand-in shell's layout, set up again for each session: a top bar with quick settings
# (Meta+A), a dock, and a desktop widget with a key of its own (Meta+D, kept by an import).
cat >"$work/layout-base.json" <<'JSON'
{"knownWidgetTypes": ["org.plasmafusion.appname", "org.plasmafusion.quicksettings", "org.plasmafusion.livechips", "org.plasmafusion.dock"],
 "desktops": [{"id": 1, "widgets": [{"id": 7, "type": "org.plasmafusion.calendarcard", "config": {}, "shortcut": "Meta+D"}]}],
 "panels": [{"id": 2, "location": "top", "widgets": [
               {"id": 3, "type": "org.plasmafusion.appname", "config": {}},
               {"id": 4, "type": "org.plasmafusion.quicksettings", "config": {}, "shortcut": "Meta+A"},
               {"id": 8, "type": "org.plasmafusion.livechips", "config": {}}]},
            {"id": 5, "location": "bottom", "opacity": "translucent", "widgets": [
               {"id": 6, "type": "org.plasmafusion.dock", "config": {}}]}]}
JSON
# A desktop without panels (no dock, no top bar).
cat >"$work/layout-nopanels.json" <<'JSON'
{"knownWidgetTypes": ["org.plasmafusion.appname", "org.plasmafusion.quicksettings", "org.plasmafusion.dock"],
 "desktops": [{"id": 1, "widgets": []}], "panels": []}
JSON
lf=$XDG_DATA_HOME/plasma/look-and-feel/org.plasmafusion.dark.desktop/contents/layouts
mkdir -p "$lf"
cat >"$lf/export-layout.js" <<'JS'
print(JSON.stringify({ version: 1, screens: 1, left: ["screen", "copy"], panels: [
    { screen: 0, location: "top", height: 34, floating: false, lengthMode: "fill", alignment: "center", hiding: "none",
      opacity: "adaptive", floatingApplets: true, config: [{ group: ["PlasmaFusion"], keys: { statusItems: "true" } }],
      widgets: [{ type: "org.plasmafusion.quicksettings", shortcut: "Meta+Q",
                  config: [{ group: ["General"], keys: { keyboardPolicy: "touch", note: "a\u2028b" } }] },
                { type: "org.plasmafusion.quicksettings", shortcut: "Meta+W", config: [] },
                { type: "org.example.gone", shortcut: "", config: [] }] }] }));
JS
cat >"$lf/import-layout.js" <<'JS'
if (PHASE === "remove") {
    // standInKeep (test only): the layout there is stands in for the file's panels.
    var ps = LAYOUT.standInKeep ? [] : panels();
    for (var i = ps.length - 1; i >= 0; --i) {
        ps[i].remove();
    }
    print(JSON.stringify({ removed: ps.length }));
} else {
    var keys = [], n = 0;
    LAYOUT.panels.forEach(function (p) {
        p.widgets.forEach(function (w) {
            n++;
            if (w.shortcut) {
                keys.push({ id: 100 + n, type: w.type, key: w.shortcut });
            }
        });
    });
    print(JSON.stringify({ panels: LAYOUT.panels.length, widgets: 1, screens: 1, notInstalled: ["org.example.gone"], leftOut: 1,
                           keys: keys, importGot: LAYOUT, phase: PHASE }));
}
JS

cat >"$work/inner.sh" <<'EOF2'
set -u
work=$1 kcmctl=$2 powerfx=$3 plugins=$4
N=0 FAIL=0
check() { local d=$1; shift; N=$((N + 1)); if "$@"; then echo "ok $N $d"; else FAIL=$((FAIL + 1)); echo "not ok $N $d"; fi; }
# session NAME COMMAND...: the module runs the commands against the stand-in shell; its output in
# $work/NAME.log, the shell's calls in $work/calls.log.
session() {
  local name=$1; shift
  : >"$work/calls.log"
  : >"$work/calls.log.writes"
  # The last session's output goes first: the stand-in's redirection happens in the background
  # child, so the wait below could see the old "ready" and start the module before the stand-in
  # shell is there (its actions then do nothing).
  rm -f "$work/mock-session.out"
  cp "${LAYOUT:-$work/layout-base.json}" "$work/layout.json"
  python3 "$powerfx/tests/mock-session.py" --address "$DBUS_SESSION_BUS_ADDRESS" --layout "$work/layout.json" \
    --log "$work/calls.log" --node "$(command -v node)" --kglobalaccel \
    ${KGA_STATE:+--kglobalaccel-state "$KGA_STATE"} >"$work/mock-session.out" 2>&1 &
  local mock=$!
  # Up to 30 s (a loaded machine, sanitizer builds).
  for _ in $(seq 300); do grep -q ready "$work/mock-session.out" 2>/dev/null && break; sleep 0.1; done
  check "the stand-in shell started ($name)" grep -q ready "$work/mock-session.out"
  grep -q ready "$work/mock-session.out" || sed 's/^/  mock: /' "$work/mock-session.out"
  # Bounded: a module that hangs (an import that blocks) fails its checks instead of the test.
  printf '%s\n' waitshell "$@" waitidle "get errorText" "get infoText" | timeout 120 "$kcmctl" >"$work/$name.log" 2>&1
  kill "$mock" 2>/dev/null; wait "$mock" 2>/dev/null
}
text() { sed -n "s/^kcmctl: $2=//p" "$work/$1.log"; }
json() { python3 -c 'import json, sys; print(eval(sys.argv[2], {"f": json.load(open(sys.argv[1]))}))' "$@"; }
# The layout import-layout.js was given equals the file's (FILE).
import_got() {
  python3 - "$work/calls.log" "$1" <<'PY'
import json, sys
for line in open(sys.argv[1]):
    if '"importGot"' in line:
        sys.exit(0 if json.loads(line.split(" -> ", 1)[1])["importGot"] == json.load(open(sys.argv[2]))["layout"] else 1)
sys.exit(1)
PY
}

# ---- Export: the applied settings, not a change still pending, and the layout the script printed.
export XDG_CONFIG_HOME=$work/config-a
mkdir -p "$XDG_CONFIG_HOME"
# Another decoration than Plasma Fusion's (an Aurorae theme of this HOME), with its button order.
printf '[org.kde.kdecoration2]\nButtonsOnLeft=XIA\nButtonsOnRight=_\nlibrary=org.kde.kwin.aurorae.v2\ntheme=__aurorae__svg__TestTheme\n' >"$XDG_CONFIG_HOME/kwinrc"
printf '[DesktopLayouts]\nc760cb08-1234-5678-9abc-def012345678=dwindle\n818667f1-f0c2-4034-9987-ff9906543d47=master-stack\na2b3c4d5-1111-4222-8333-445566778899=columns\n' >"$XDG_CONFIG_HOME/plasmafusion-layouts.ini"
mkdir -p "$XDG_DATA_HOME/aurorae/themes/TestTheme"
session export "set glass 1" "set hotCorner false" "set keepAboveBorder false" "set activeWindowBorder true" \
  "set tilingGap 14" "set tilingMasterFraction 60" "set tilingSmartGaps true" "set tilingLayoutOsd false" \
  "set tilingDefaultLayout columns" "set tilingAutoFloatApps kcalc, org.kde.spectacle" \
  "set reduceMotion true" "set iconsMode 0" "set quickSettingsWidth 440" save "set magnifiedSize 70" "set quickSettingsWidth 500" \
  "call exportSettings $work/export.json"
check "export: the file is written" test -s "$work/export.json"
check "  with mode 0600" test "$(stat -c %a "$work/export.json")" = "600"
check "  as a Plasma Fusion settings file of version 2" test "$(json "$work/export.json" 'f["format"], f["version"]')" = "('plasma-fusion-settings', 2)"
check "  with v2 sections (shortcuts, appPairs, workspaceSets, desktopLayouts, quickSettings, snippets) and tilingShortcutPreset" \
  test "$(json "$work/export.json" 'all(k in f for k in ("shortcuts", "appPairs", "workspaceSets", "desktopLayouts", "quickSettings", "snippets")) and "tilingShortcutPreset" in f["settings"] and f["settings"].get("shadowCsd") is False')" = True
check "  with the applied settings" test "$(json "$work/export.json" '[f["settings"][k] for k in ("glass", "hotCorner", "keepAboveBorder", "activeWindowBorder", "tilingGap", "tilingMasterFraction", "tilingSmartGaps", "tilingLayoutOsd", "tilingDefaultLayout", "tilingAutoFloatApps", "reduceMotion", "iconsMode", "quickSettingsWidth")]')" = "[1, False, False, True, 14, 60, True, False, 'columns', 'kcalc, org.kde.spectacle', True, 0, 440]"
check "  with desktopLayouts exported cleanly" test "$(json "$work/export.json" 'f["desktopLayouts"]')" = "{'818667f1-f0c2-4034-9987-ff9906543d47': 'master-stack', 'a2b3c4d5-1111-4222-8333-445566778899': 'columns', 'c760cb08-1234-5678-9abc-def012345678': 'dwindle'}"
check "  and not the changes still pending (magnifiedSize, quickSettingsWidth)" test "$(json "$work/export.json" '[f["settings"]["magnifiedSize"], f["settings"]["quickSettingsWidth"]]')" = "[62, 440]"
check "  and the accent and decoration" test "$(json "$work/export.json" '"accentMode" in f["settings"] and "fusionDecoration" in f["settings"]')" = True
check "  and the dock's size, position and grouping" test "$(json "$work/export.json" '[f["settings"][k] for k in ("dockSize", "dockPosition", "groupWindows")]')" = "[1, 0, True]"
check "  and whether the top bar hides and live activity pill stays visible" test "$(json "$work/export.json" 'f["settings"]["topBarAutoHide"], f["settings"]["alwaysShowIsland"]')" = "(False, False)"
check "  and the touchpad gestures, desktops in one row" test "$(json "$work/export.json" '[f["settings"][k] for k in ("gestureSwipeUp", "gesturePinchIn", "desktopsInOneRow")]')" = "[1, 5, False]"
check "  the decoration in use, not Plasma Fusion's: its keys" \
  test "$(json "$work/export.json" 'f["settings"]["fusionDecoration"], f["settings"]["decoration"]')" = \
  "(False, {'ButtonsOnLeft': 'XIA', 'ButtonsOnRight': '_', 'library': 'org.kde.kwin.aurorae.v2', 'theme': '__aurorae__svg__TestTheme'})"
check "  and the layout export-layout.js printed (its last line)" \
  test "$(json "$work/export.json" 'f["layout"]["panels"][0]["widgets"][0]["shortcut"], f["layout"]["left"]')" = "('Meta+Q', ['screen', 'copy'])"
check "  and the page says where, and that a panel of a screen not connected is not in it" \
  bash -c "grep -q 'saved in $work/export.json. A panel of a screen that is not connected is not in the file.' '$work/export.log'"
check "  without an error" test -z "$(text export errorText)"

# A watched configuration refresh updates both the page and its applied/exported state.
# The lock file has no watcher of its own; the TopBar notification refreshes all file-backed fields.
export XDG_CONFIG_HOME=$work/config-refresh
mkdir -p "$XDG_CONFIG_HOME"
for mode in designs familiar; do
  if [ "$mode" = designs ]; then
    icons=0 notifications=false summaries=true every_screen=false
    expected='[0, False, True]'
  else
    icons=1 notifications=true summaries=false every_screen=true
    expected='[1, True, False]'
  fi
  name=refresh-$mode
  session "$name" \
    "sh kwriteconfig6 --file plasmafusionrc --group Icons --key AppIcons $mode" \
    "sh kwriteconfig6 --file kscreenlockerrc --group Greeter --group LnF --group General --key showNotifications --type bool $notifications" \
    "sh kwriteconfig6 --file kscreenlockerrc --group Greeter --group LnF --group General --key showNotificationSummaries --type bool $summaries" \
    "sh plasma-fusion-config-write --file plasmafusionrc --group TopBar --key EveryScreen --type bool $every_screen" \
    "wait 1000" "get everyScreen" "get iconsMode" "get lockNotifications" "get lockNotificationSummaries" "get needsSave" \
    "call exportSettings $work/$name.json"
  check "$name: watched setting refreshed" test "$(text "$name" everyScreen)" = "$every_screen"
  check "$name: application icons refreshed" test "$(text "$name" iconsMode)" = "$icons"
  check "$name: lock notifications refreshed" test "$(text "$name" lockNotifications)" = "$notifications"
  check "$name: notification summaries refreshed" test "$(text "$name" lockNotificationSummaries)" = "$summaries"
  check "$name: refresh leaves no pending change" test "$(text "$name" needsSave)" = false
  check "$name: export contains refreshed applied settings" \
    test "$(json "$work/$name.json" '[f["settings"][k] for k in ("iconsMode", "lockNotifications", "lockNotificationSummaries")]')" = "$expected"
done

session refresh-pending "set iconsMode 0" "set lockNotifications false" "set lockNotificationSummaries true" \
  "sh plasma-fusion-config-write --file plasmafusionrc --group TopBar --key EveryScreen --type bool false" \
  "wait 1000" "get everyScreen" "get iconsMode" "get lockNotifications" "get lockNotificationSummaries" "get needsSave" \
  "call exportSettings $work/refresh-pending.json" save
check "refresh-pending: watched setting stays unchanged while editing" test "$(text refresh-pending everyScreen)" = true
check "refresh-pending: icon edit is preserved" test "$(text refresh-pending iconsMode)" = 0
check "refresh-pending: notification edit is preserved" test "$(text refresh-pending lockNotifications)" = false
check "refresh-pending: summary edit is preserved" test "$(text refresh-pending lockNotificationSummaries)" = true
check "refresh-pending: edits remain pending" test "$(text refresh-pending needsSave)" = true
check "refresh-pending: export retains applied settings, not edits" \
  test "$(json "$work/refresh-pending.json" '[f["settings"][k] for k in ("iconsMode", "lockNotifications", "lockNotificationSummaries")]')" = '[1, True, False]'
check "saved lock notifications use the nested group" \
  test "$(kreadconfig6 --file kscreenlockerrc --group Greeter --group LnF --group General --key showNotifications)" = false
check "saved notification summaries use the nested group" \
  test "$(kreadconfig6 --file kscreenlockerrc --group Greeter --group LnF --group General --key showNotificationSummaries)" = true

# ---- Import into a fresh HOME ("Top bar on every screen" is on by default: the screens the file
# had no bars for get theirs from ensure-topbars.js, a stand-in here).
export XDG_CONFIG_HOME=$work/config-b
mkdir -p "$XDG_CONFIG_HOME"
printf '[org.kde.kdecoration2]\nButtonsOnLeft=M\nButtonsOnRight=IAX\nlibrary=org.plasmafusion.decoration\ntheme=\n' >"$XDG_CONFIG_HOME/kwinrc"
echo 'print("top bars: stand-in ran");' >"$work/data/plasma/look-and-feel/org.plasmafusion.dark.desktop/contents/layouts/ensure-topbars.js"
session import "call importSettings file://$work/export.json" "get glass" "get hotCorner" "get keepAboveBorder" "get activeWindowBorder" "get tilingGap" "get tilingMasterFraction" "get tilingSmartGaps" "get tilingLayoutOsd" "get tilingDefaultLayout" "get tilingAutoFloatApps" "get iconsMode" "get quickSettingsWidth"
check "import: the settings are on the page" bash -c "grep -q '^kcmctl: glass=1' '$work/import.log' && grep -q '^kcmctl: hotCorner=false' '$work/import.log' && grep -q '^kcmctl: keepAboveBorder=false' '$work/import.log' && grep -q '^kcmctl: activeWindowBorder=true' '$work/import.log' && grep -q '^kcmctl: tilingGap=14' '$work/import.log' && grep -q '^kcmctl: tilingMasterFraction=60' '$work/import.log' && grep -q '^kcmctl: tilingSmartGaps=true' '$work/import.log' && grep -q '^kcmctl: tilingLayoutOsd=false' '$work/import.log' && grep -q '^kcmctl: tilingDefaultLayout=columns' '$work/import.log' && grep -q '^kcmctl: tilingAutoFloatApps=kcalc, org.kde.spectacle' '$work/import.log' && grep -q '^kcmctl: iconsMode=0' '$work/import.log' && grep -q '^kcmctl: quickSettingsWidth=440' '$work/import.log'"
check "  and applied (plasmafusionrc, kwinrc, kdeglobals, plasmafusion-layouts.ini)" bash -c "
  grep -q '^Glass=Reduced' '$XDG_CONFIG_HOME/plasmafusionrc' && grep -q '^AppIcons=designs' '$XDG_CONFIG_HOME/plasmafusionrc' &&
  grep -q '^KeepAboveBorder=false' '$XDG_CONFIG_HOME/plasmafusionrc' && grep -q '^ActiveWindowBorder=true' '$XDG_CONFIG_HOME/plasmafusionrc' &&
  grep -q '^StackGap=14' '$XDG_CONFIG_HOME/kwinrc' && grep -q '^MasterFraction=0.60' '$XDG_CONFIG_HOME/kwinrc' &&
  grep -q '^SmartGaps=true' '$XDG_CONFIG_HOME/kwinrc' && grep -q '^LayoutSwitchOsd=false' '$XDG_CONFIG_HOME/kwinrc' &&
  grep -q '^DefaultWorkspaceLayout=columns' '$XDG_CONFIG_HOME/kwinrc' &&
  grep -q '^AutoFloatApps=kcalc, org.kde.spectacle' '$XDG_CONFIG_HOME/kwinrc' &&
  [ \"\$(stat -c %a '$XDG_CONFIG_HOME/plasmafusion-layouts.ini')\" = 600 ] &&
  grep -q '^c760cb08-1234-5678-9abc-def012345678=dwindle$' '$XDG_CONFIG_HOME/plasmafusion-layouts.ini' &&
  grep -q '^818667f1-f0c2-4034-9987-ff9906543d47=master-stack$' '$XDG_CONFIG_HOME/plasmafusion-layouts.ini' &&
  grep -q '^a2b3c4d5-1111-4222-8333-445566778899=columns$' '$XDG_CONFIG_HOME/plasmafusion-layouts.ini' &&
  grep -q '^BorderActivate=9' '$XDG_CONFIG_HOME/kwinrc' && grep -q '^AnimationDurationFactor=0' '$XDG_CONFIG_HOME/kdeglobals'"
check "  import-layout.js got the file's layout" import_got "$work/export.json"
check "  in two steps: the panels there are removed first, then the file's added" bash -c "
  r=\$(grep -n '\"removed\":2' '$work/calls.log' | head -1 | cut -d: -f1); a=\$(grep -n '\"phase\":\"add\"' '$work/calls.log' | head -1 | cut -d: -f1)
  [ -n \"\$r\" ] && [ -n \"\$a\" ] && [ \"\$r\" -lt \"\$a\" ]"
check "  the file's key for quick settings is the one tried" grep -q 'Meta+Q for quick settings' "$work/import.log"
check "  and the second quick settings' own key too" grep -q 'Meta+W for quick settings' "$work/import.log"
check "  the removed quick settings' Meta+A is released, the desktop widget's Meta+D kept" bash -c "
  grep -q 'kglobalaccel unregister plasmashell activate widget 4' '$work/calls.log' && ! grep -q 'activate widget 7' '$work/calls.log'"
check "  the file's decoration is back, with its button order" bash -c "
  [ \"\$(kreadconfig6 --file kwinrc --group org.kde.kdecoration2 --key library)\" = org.kde.kwin.aurorae.v2 ] &&
  [ \"\$(kreadconfig6 --file kwinrc --group org.kde.kdecoration2 --key theme)\" = __aurorae__svg__TestTheme ] &&
  [ \"\$(kreadconfig6 --file kwinrc --group org.kde.kdecoration2 --key ButtonsOnLeft)\" = XIA ]"
check "  ensure-topbars.js gives the other screens their top bars" grep -q 'top bars: stand-in ran' "$work/calls.log"
check "  the page tells what is in place and what was left out" bash -c "
  grep -q 'The settings of export.json are in place. Widgets that are not installed here were left out: org.example.gone. A panel was left out' '$work/import.log'"

# ---- Files that are not settings files of this version change nothing.
cp "$work/export.json" "$work/good.json"
python3 - "$work" <<'PY'
import json, sys
work = sys.argv[1]
good = json.load(open(f"{work}/good.json"))
def write(name, f):
    with open(f"{work}/{name}.json", "w") as out:
        out.write(f if isinstance(f, str) else json.dumps(f))
write("garbage", "{not json")
write("format", dict(good, format="something-else"))
write("version", dict(good, version=99))
write("nopanels", dict(good, layout=dict(good["layout"], panels=[])))
# v2 security / validation rejections: disallowed shortcut, Exec injection in appPairs, path traversal, forbidden quickSettings key, unknown tile, oversized snippet.
write("bad-shortcut", dict(good, shortcuts=[{"component": "kwin", "action": "Plasma Fusion: Tablet Window Mode", "keys": ["Meta+T"]}]))
write("bad-pair-exec", dict(good, appPairs=[{"left": "a.desktop", "right": "b.desktop", "share": 0.5, "Exec": "sh -c id"}]))
write("bad-pair-trav", dict(good, appPairs=[{"left": "../evil.desktop", "right": "b.desktop", "share": 0.5}]))
write("bad-qs-key", dict(good, quickSettings={"lastVpnConnection": "corp-vpn"}))
write("bad-qs-tile", dict(good, quickSettings={"tileOrder": ["wifi", "not-a-tile"]}))
write("bad-snippet-big", dict(good, snippets=[{"id": "s1", "title": "t", "tags": [], "body": "x" * 16385}]))
write("bad-ws-exec", dict(good, workspaceSets=[{"id": "coding", "name": "Coding", "desktopEntry": False, "apps": [{"desktopId": "org.kde.konsole.desktop", "desktop": 1, "screen": "", "x": 0.0, "y": 0.0, "width": 0.5, "height": 1.0, "Exec": "sh -c id"}]}]))
write("bad-ws-trav", dict(good, workspaceSets=[{"id": "coding", "name": "Coding", "desktopEntry": False, "apps": [{"desktopId": "../evil.desktop", "desktop": 1, "screen": "", "x": 0.0, "y": 0.0, "width": 0.5, "height": 1.0}]}]))
write("bad-ws-bounds", dict(good, workspaceSets=[{"id": "coding", "name": "Coding", "desktopEntry": False, "apps": [{"desktopId": "org.kde.konsole.desktop", "desktop": 1, "screen": "", "x": 0.7, "y": 0.0, "width": 0.5, "height": 1.0}]}]))
write("bad-ws-sc-apply", dict(good, shortcuts=[{"component": "kwin", "action": "Plasma Fusion: Apply Workspace Set", "keys": ["Meta+W"]}]))
write("bad-ws-sc-capture", dict(good, shortcuts=[{"component": "kwin", "action": "Plasma Fusion: Capture Workspace Set", "keys": ["Meta+Shift+W"]}]))
write("bad-dl-type", dict(good, desktopLayouts=["dwindle"]))
write("bad-dl-id", dict(good, desktopLayouts={"../evil=x": "dwindle"}))
write("bad-dl-mode", dict(good, desktopLayouts={"desk-1": "spiral"}))
# v1 backward-compatible file (settings + layout only, omitting newer v2 fields, no widget shortcuts so errorText stays empty).
v1_layout = json.loads(json.dumps(good["layout"]))
for p in v1_layout["panels"]:
    for w in p["widgets"]:
        w["shortcut"] = ""
v1_settings = dict(good["settings"])
for newer_key in ("activeWindowBorder", "tilingGap", "tilingMasterFraction", "tilingSmartGaps", "tilingLayoutOsd", "tilingDefaultLayout", "tilingAutoFloatApps"):
    v1_settings.pop(newer_key, None)
write("v1-compat", {"format": "plasma-fusion-settings", "version": 1, "settings": v1_settings, "layout": v1_layout})
bad = json.loads(json.dumps(good)); bad["layout"]["panels"][0]["location"] = "middle"; write("location", bad)
bad = json.loads(json.dumps(good)); bad["layout"]["panels"][0]["widgets"][0]["config"][0]["keys"]["keyboardPolicy"] = 3; write("keytype", bad)
bad = json.loads(json.dumps(good)); bad["settings"]["glass"] = 7; bad["settings"]["hotCorner"] = "yes"; bad["settings"]["gestureSwipeLeft"] = 4; write("values", bad)
for tag, val in (("qsw-low", 355), ("qsw-high", 561), ("qsw-type", "440"), ("qsw-float", 400.5)):
    bad = json.loads(json.dumps(good)); bad["settings"]["quickSettingsWidth"] = val; write(tag, bad)
def panel(name, change):
    bad = json.loads(json.dumps(good)); change(bad["layout"]["panels"][0]); write(name, bad)
panel("customlen", lambda p: p.update(lengthMode="custom"))
panel("floating", lambda p: p.update(floating="yes"))
panel("hiding", lambda p: p.update(hiding="sometimes"))
panel("height", lambda p: p.update(height="34"))
panel("applets", lambda p: p.pop("floatingApplets"))
bad = json.loads(json.dumps(good)); bad["settings"]["decoration"] = {"library": "org.example.decoration"}; write("otherdeco", bad)
bad = json.loads(json.dumps(good))
for p in bad["layout"]["panels"]:
    for w in p["widgets"]:
        w["shortcut"] = ""
write("nokeys", bad)
PY
export XDG_CONFIG_HOME=$work/config-c
mkdir -p "$XDG_CONFIG_HOME"
for bad in garbage format version nopanels location keytype customlen floating hiding height applets missing bad-shortcut bad-pair-exec bad-pair-trav bad-qs-key bad-qs-tile bad-snippet-big bad-ws-exec bad-ws-trav bad-ws-bounds bad-ws-sc-apply bad-ws-sc-capture bad-dl-type bad-dl-id bad-dl-mode; do
  session "bad-$bad" "call importSettings $work/$bad.json" "get glass"
  check "a bad file ($bad) is refused" grep -q "^kcmctl: errorText=$bad.json cannot be imported: " "$work/bad-$bad.log"
  check "  and nothing is changed" bash -c "grep -q '^kcmctl: glass=0' '$work/bad-$bad.log' && ! grep -q importGot '$work/calls.log' && ! test -e '$XDG_CONFIG_HOME/plasmafusionrc'"
done
# Symlink refusal on BOTH import and export.
ln -sf "$work/good.json" "$work/symlink-in.json"
session sym-in "call importSettings $work/symlink-in.json"
check "symlink import is refused" grep -q '^kcmctl: errorText=symlink-in.json cannot be imported: symbolic links are not supported.' "$work/sym-in.log"
printf 'keep-me\n' >"$work/symlink-target.json"
ln -sf "$work/symlink-target.json" "$work/symlink-out.json"
session sym-out "call exportSettings $work/symlink-out.json"
check "symlink export is refused and target untouched" bash -c '
  grep -q "symbolic links are not supported" "$0" && [ "$(cat "$1")" = "keep-me" ]' "$work/sym-out.log" "$work/symlink-target.json"

# v1 backward compatibility: imports cleanly on v2 KCM.
export XDG_CONFIG_HOME=$work/config-v1
mkdir -p "$XDG_CONFIG_HOME"
session v1-import "call importSettings $work/v1-compat.json" "get glass"
check "v1 backward-compat file imports cleanly" bash -c '
  grep -q "^kcmctl: glass=1" "$0" && grep -q "The settings of v1-compat.json are in place." "$0" && [ -z "$(sed -n "s/^kcmctl: errorText=//p" "$0" | tail -1)" ]' "$work/v1-import.log"

# Full v2 round-trip: tilingShortcutPreset, shortcuts, appPairs, quickSettings, snippets (with U+2028) + v2 without layout.
export XDG_CONFIG_HOME=$work/config-v2-src
mkdir -p "$XDG_CONFIG_HOME" "$work/data/applications" "$HOME/.local/libexec/plasma-fusion"
printf '#!/bin/sh\nexit 0\n' >"$HOME/.local/libexec/plasma-fusion/plasma-fusion-app-pair"
chmod +x "$HOME/.local/libexec/plasma-fusion/plasma-fusion-app-pair"
printf '#!/bin/sh\nexit 0\n' >"$HOME/.local/libexec/plasma-fusion/plasma-fusion-workspace-set"
chmod +x "$HOME/.local/libexec/plasma-fusion/plasma-fusion-workspace-set"
cat >"$XDG_CONFIG_HOME/plasmafusion-workspacesets.json" <<'WSJSON'
{
  "version": 1,
  "sets": [
    {
      "id": "coding",
      "name": "Coding Studio",
      "desktopEntry": true,
      "apps": [
        {"desktopId": "org.kde.konsole.desktop", "desktop": 1, "screen": "DP-1", "x": 0.0, "y": 0.0, "width": 0.3333, "height": 1.0},
        {"desktopId": "org.kde.kate.desktop", "desktop": 1, "screen": "DP-1", "x": 0.3333, "y": 0.0, "width": 0.3334, "height": 1.0},
        {"desktopId": "org.mozilla.firefox.desktop", "desktop": 2, "screen": "", "x": 0.6667, "y": 0.0, "width": 0.3333, "height": 1.0}
      ]
    }
  ]
}
WSJSON
cat >"$work/data/applications/org.plasmafusion.pair-abc123def456.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Files · Terminal
Exec="/usr/libexec/plasma-fusion/plasma-fusion-app-pair" open %k
X-PlasmaFusion-PairLeft=org.kde.dolphin.desktop
X-PlasmaFusion-PairRight=org.kde.konsole.desktop
X-PlasmaFusion-PairShare=0.6667
DESKTOP
# Symlink pair file must be skipped on export.
ln -sf "$work/data/applications/org.plasmafusion.pair-abc123def456.desktop" "$work/data/applications/org.plasmafusion.pair-deadbeef1234.desktop"
cat >"$work/layout-v2.json" <<'JSON'
{"knownWidgetTypes": ["org.plasmafusion.appname", "org.plasmafusion.quicksettings", "org.plasmafusion.livechips", "org.plasmafusion.dock"],
 "desktops": [{"id": 1, "widgets": []}],
 "panels": [{"id": 2, "location": "top", "widgets": [
               {"id": 3, "type": "org.plasmafusion.appname", "config": {}},
               {"id": 4, "type": "org.plasmafusion.quicksettings", "config": {"General": {
                 "sharedRevision": "10",
                 "tileOrder": "wifi,bluetooth,vpn",
                 "hiddenTiles": "hotspot",
                 "addedTiles": "chargelimit,presentation,precall",
                 "popupWidth": "420",
                 "clipboardSnippets": "[{\"id\":\"s-greet\",\"title\":\"Greeting\",\"tags\":[\"work\"],\"body\":\"Hello\u2028World\"}]"
               }}},
               {"id": 8, "type": "org.plasmafusion.livechips", "config": {"General": {
                 "alwaysShowIsland": "true"
               }}}]},
            {"id": 5, "location": "bottom", "opacity": "translucent", "widgets": [
               {"id": 6, "type": "org.plasmafusion.dock", "config": {}}]}]}
JSON
cat >"$work/kga-v2-src.json" <<'JSON'
{"components": {
  "kwin": {
    "Plasma Fusion: Tile Workspace": [[301989920, 0, 0, 0]],
    "Plasma Fusion: Snap Left": [[285212690, 0, 0, 0]],
    "Plasma Fusion: Toggle Scratchpad": [[402653255, 0, 0, 0]],
    "Plasma Fusion: Assign Window to Scratchpad": [[402653256, 0, 0, 0]],
    "Plasma Fusion: Toggle Sticky Floating Window": [[402653264, 0, 0, 0]],
    "Plasma Fusion: Toggle Mic and Camera Kill Switch": [[301989963, 0, 0, 0]],
    "Plasma Fusion: Toggle Presentation Mode": [[301989968, 0, 0, 0]],
    "Plasma Fusion: Next Favorite Output": [[301989967, 0, 0, 0]],
    "Plasma Fusion: Use Columns Layout": [[301989955, 0, 0, 0]],
    "Plasma Fusion: Toggle Window Floating": [[301989958, 0, 0, 0]],
    "Plasma Fusion: Toggle Tile Zoom": [[301989978, 0, 0, 0]],
    "Plasma Fusion: Tile Focus Right": [[335544396, 0, 0, 0]],
    "Plasma Fusion: Tile Swap Right": [[369098828, 0, 0, 0]],
    "Plasma Fusion: Tablet Window Mode": [[268435540, 0, 0, 0]],
    "Plasma Fusion: Apply Workspace Set": [[268435543, 0, 0, 0]],
    "Plasma Fusion: Capture Workspace Set": [[268435544, 0, 0, 0]]
  },
  "org.plasmafusion.notifications.desktop": {
    "_launch": [[268435534, 0, 0, 0]]
  }
}}
JSON
plasma-fusion-config-write --file plasmafusionrc --group Shortcuts --key TilingPreset vim
LAYOUT=$work/layout-v2.json KGA_STATE=$work/kga-v2-src.json session v2-export "call exportSettings $work/v2-full.json"
check "v2 full export succeeds" test -s "$work/v2-full.json"
check "  exports allowlisted shortcuts and excludes Tablet Window Mode" bash -c '
  python3 - "$0" <<PY
import json, sys
f = json.load(open(sys.argv[1]))
pairs = {(s["component"], s["action"]): s["keys"] for s in f["shortcuts"]}
assert ("kwin", "Plasma Fusion: Tile Workspace") in pairs
assert ("kwin", "Plasma Fusion: Snap Left") in pairs
assert ("kwin", "Plasma Fusion: Toggle Scratchpad") in pairs
assert ("kwin", "Plasma Fusion: Assign Window to Scratchpad") in pairs
assert ("kwin", "Plasma Fusion: Toggle Sticky Floating Window") in pairs
assert ("kwin", "Plasma Fusion: Toggle Mic and Camera Kill Switch") in pairs
assert ("kwin", "Plasma Fusion: Toggle Presentation Mode") in pairs
assert ("kwin", "Plasma Fusion: Next Favorite Output") in pairs
assert ("kwin", "Plasma Fusion: Use Columns Layout") in pairs
assert ("kwin", "Plasma Fusion: Toggle Window Floating") in pairs
assert ("kwin", "Plasma Fusion: Toggle Tile Zoom") in pairs
assert ("kwin", "Plasma Fusion: Tile Focus Right") in pairs
assert ("kwin", "Plasma Fusion: Tile Swap Right") in pairs
assert ("org.plasmafusion.notifications.desktop", "_launch") in pairs
assert ("kwin", "Plasma Fusion: Tablet Window Mode") not in pairs
assert ("kwin", "Plasma Fusion: Apply Workspace Set") not in pairs
assert ("kwin", "Plasma Fusion: Capture Workspace Set") not in pairs
assert f["settings"]["keepAboveBorder"] is True
assert f["settings"]["tilingLayoutOsd"] is True
assert f["settings"]["tilingShortcutPreset"] == 1
assert f["settings"]["alwaysShowIsland"] is True
assert f["appPairs"] == [{"id": "org.plasmafusion.pair-abc123def456.desktop", "left": "org.kde.dolphin.desktop", "right": "org.kde.konsole.desktop", "share": 0.6667}]
assert len(f["workspaceSets"]) == 1 and f["workspaceSets"][0]["id"] == "coding" and len(f["workspaceSets"][0]["apps"]) == 3
assert f["quickSettings"] == {"tileOrder": ["wifi", "bluetooth", "vpn"], "hiddenTiles": ["hotspot"], "addedTiles": ["chargelimit", "presentation", "precall"], "popupWidth": 420}
assert len(f["snippets"]) == 1 and f["snippets"][0]["body"] == "Hello\u2028World"
PY' "$work/v2-full.json"

# Import v2 without layout (skips panel replacement, applies settings/quickSettings/snippets/shortcuts/appPairs).
python3 - "$work/v2-full.json" "$work/v2-nolayout.json" <<'PY'
import json, sys
f = json.load(open(sys.argv[1]))
f.pop("layout", None)
json.dump(f, open(sys.argv[2], "w"), indent=2)
PY
export XDG_CONFIG_HOME=$work/config-v2-dst
mkdir -p "$XDG_CONFIG_HOME"
rm -rf "$work/data/applications"
cat >"$work/kga-v2-dst.json" <<'JSON'
{"components": {
  "kwin": {
    "Plasma Fusion: Tile Workspace": [],
    "Plasma Fusion: Snap Left": [],
    "Plasma Fusion: Toggle Scratchpad": [],
    "Plasma Fusion: Assign Window to Scratchpad": [],
    "Plasma Fusion: Toggle Sticky Floating Window": [],
    "Plasma Fusion: Toggle Mic and Camera Kill Switch": [],
    "Plasma Fusion: Toggle Presentation Mode": [],
    "Plasma Fusion: Next Favorite Output": [],
    "Plasma Fusion: Use Columns Layout": [],
    "Plasma Fusion: Toggle Window Floating": [],
    "Plasma Fusion: Toggle Tile Zoom": [],
    "Plasma Fusion: Tile Focus Right": [],
    "Plasma Fusion: Tile Swap Right": []
  },
  "org.plasmafusion.notifications.desktop": {
    "_launch": []
  }
}}
JSON
LAYOUT=$work/layout-base.json KGA_STATE=$work/kga-v2-dst.json session v2-nolayout-import "call importSettings $work/v2-nolayout.json" "get tilingShortcutPreset" "get alwaysShowIsland"
check "v2 without layout imports cleanly without replacing panels" bash -c '
  grep -q "The settings of v2-nolayout.json are in place." "$0" &&
  grep -q "^kcmctl: tilingShortcutPreset=1$" "$0" &&
  grep -q "^kcmctl: alwaysShowIsland=true$" "$0" &&
  ! grep -q "importGot" "$1" &&
  [ -z "$(sed -n "s/^kcmctl: errorText=//p" "$0" | tail -1)" ]' "$work/v2-nolayout-import.log" "$work/calls.log"
check "  v2 import preserved appPair desktop id pinned to installed plasma-fusion-app-pair helper" bash -c '
  f="$0/org.plasmafusion.pair-abc123def456.desktop"
  [ -f "$f" ] && grep -qF "Exec=\"$1/.local/libexec/plasma-fusion/plasma-fusion-app-pair\" open %k" "$f" && grep -qF "X-PlasmaFusion-PairShare=0.6667" "$f"' "$work/data/applications" "$HOME"
check "  v2 import wrote workspaceSets store (0600) and optional desktop entry pinned to helper" bash -c '
  store="$0/plasmafusion-workspacesets.json"
  de="$1/org.plasmafusion.workspaceset-coding.desktop"
  [ -f "$store" ] && [ "$(stat -c %a "$store")" = "600" ] &&
  [ -f "$de" ] && grep -qF "Exec=\"$2/.local/libexec/plasma-fusion/plasma-fusion-workspace-set\" open coding" "$de" &&
  python3 - "$store" <<PY
import json, sys
s = json.load(open(sys.argv[1]))
assert s["version"] == 1 and len(s["sets"]) == 1 and s["sets"][0]["id"] == "coding" and len(s["sets"][0]["apps"]) == 3
PY' "$XDG_CONFIG_HOME" "$work/data/applications" "$HOME"
check "  v2 import updated Quick Settings tiles, livechips alwaysShowIsland, popupWidth, snippets (U+2028) and bumped sharedRevision" bash -c '
  python3 - "$0" <<PY
import json, sys
lay = json.load(open(sys.argv[1]))
qs = lay["panels"][0]["widgets"][1]["config"]["General"]
lc = lay["panels"][0]["widgets"][2]["config"]["General"]
assert qs["tileOrder"] == "wifi,bluetooth,vpn", qs
assert qs["hiddenTiles"] == "hotspot", qs
assert qs["addedTiles"] == "chargelimit,presentation,precall", qs
assert int(qs["popupWidth"]) == 420, qs
assert int(qs["sharedRevision"]) > 0, qs
assert str(lc["alwaysShowIsland"]).lower() == "true", lc
sn = json.loads(qs["clipboardSnippets"])
assert len(sn) == 1 and sn[0]["body"] == "Hello\u2028World", sn
PY' "$work/layout.json"
check "  v2 import restored allowlisted shortcuts via 4-int KGlobalAccel" bash -c '
  python3 - "$0" <<PY
import json, sys
s = json.load(open(sys.argv[1]))
assert s["components"]["kwin"]["Plasma Fusion: Snap Left"] == [[285212690, 0, 0, 0]], s
assert s["components"]["kwin"]["Plasma Fusion: Toggle Scratchpad"] == [[402653255, 0, 0, 0]], s
assert s["components"]["kwin"]["Plasma Fusion: Assign Window to Scratchpad"] == [[402653256, 0, 0, 0]], s
assert s["components"]["kwin"]["Plasma Fusion: Toggle Sticky Floating Window"] == [[402653264, 0, 0, 0]], s
assert s["components"]["kwin"]["Plasma Fusion: Toggle Mic and Camera Kill Switch"] == [[301989963, 0, 0, 0]], s
assert s["components"]["kwin"]["Plasma Fusion: Toggle Presentation Mode"] == [[301989968, 0, 0, 0]], s
assert s["components"]["kwin"]["Plasma Fusion: Next Favorite Output"] == [[301989967, 0, 0, 0]], s
assert s["components"]["kwin"]["Plasma Fusion: Use Columns Layout"] == [[301989955, 0, 0, 0]], s
assert s["components"]["kwin"]["Plasma Fusion: Toggle Window Floating"] == [[301989958, 0, 0, 0]], s
assert s["components"]["kwin"]["Plasma Fusion: Toggle Tile Zoom"] == [[301989978, 0, 0, 0]], s
assert s["components"]["kwin"]["Plasma Fusion: Tile Focus Right"] == [[335544396, 0, 0, 0]], s
assert s["components"]["kwin"]["Plasma Fusion: Tile Swap Right"] == [[369098828, 0, 0, 0]], s
assert s["components"]["org.plasmafusion.notifications.desktop"]["_launch"] == [[268435534, 0, 0, 0]], s
PY' "$work/kga-v2-dst.json"

# v2 desktopLayouts-only import merges with existing desktop layouts, and invalid tiling tuning settings are ignored cleanly.
printf '[DesktopLayouts]\nexisting-desk=floating\n' >"$XDG_CONFIG_HOME/plasmafusion-layouts.ini"
cat >"$work/v2-dl-only.json" <<'JSON'
{
  "format": "plasma-fusion-settings",
  "version": 2,
  "desktopLayouts": {
    "imported-desk": "dwindle",
    "columns-desk": "columns"
  }
}
JSON
LAYOUT=$work/layout-base.json KGA_STATE=$work/kga-v2-dst.json session v2-dl-only "call importSettings $work/v2-dl-only.json"
check "v2 desktopLayouts-only profile merges without losing existing local desktop UUID" bash -c '
  [ -z "$(sed -n "s/^kcmctl: errorText=//p" "$0" | tail -1)" ] &&
  grep -q "^existing-desk=floating$" "$1/plasmafusion-layouts.ini" &&
  grep -q "^imported-desk=dwindle$" "$1/plasmafusion-layouts.ini" &&
  grep -q "^columns-desk=columns$" "$1/plasmafusion-layouts.ini"' "$work/v2-dl-only.log" "$XDG_CONFIG_HOME"

cat >"$work/v2-bad-tiling-vals.json" <<'JSON'
{
  "format": "plasma-fusion-settings",
  "version": 2,
  "settings": {
    "activeWindowBorder": "yes",
    "tilingGap": 49,
    "tilingMasterFraction": 24,
    "tilingSmartGaps": 1,
    "tilingLayoutOsd": "yes",
    "tilingDefaultLayout": "spiral",
    "tilingAutoFloatApps": "bad\n[Group]"
  }
}
JSON
LAYOUT=$work/layout-base.json KGA_STATE=$work/kga-v2-dst.json session v2-bad-tiling "call importSettings $work/v2-bad-tiling-vals.json" \
  "get activeWindowBorder" "get tilingGap" "get tilingMasterFraction" "get tilingSmartGaps" "get tilingLayoutOsd" "get tilingDefaultLayout" "get tilingAutoFloatApps"
check "v2 import ignores invalid tiling tuning values and reports count" bash -c '
  grep -q "7 settings in the file have values this version does not take" "$0" &&
  grep -q "^kcmctl: activeWindowBorder=false$" "$0" &&
  grep -q "^kcmctl: tilingGap=8$" "$0" &&
  grep -q "^kcmctl: tilingMasterFraction=50$" "$0" &&
  grep -q "^kcmctl: tilingSmartGaps=false$" "$0" &&
  grep -q "^kcmctl: tilingLayoutOsd=true$" "$0" &&
  grep -q "^kcmctl: tilingDefaultLayout=floating$" "$0" &&
  grep -q "^kcmctl: tilingAutoFloatApps=$" "$0"' "$work/v2-bad-tiling.log"

# v2 workspaceSets: astral Unicode codepoint limits (41-emoji name, 33-emoji screen) and desktop-entry failure notes.
python3 - "$work/v2-ws-edge.json" "$work/v2-ws-bad-emoji.json" <<'PY'
import json, sys
emoji_name = "🚀" * 41
emoji_screen = "🖥" * 33
json.dump({
    "format": "plasma-fusion-settings",
    "version": 2,
    "workspaceSets": [{
        "id": "emoji-set",
        "name": emoji_name,
        "desktopEntry": True,
        "apps": [{"desktopId": "org.kde.konsole.desktop", "desktop": 1, "screen": emoji_screen, "x": 0.0, "y": 0.0, "width": 1.0, "height": 1.0}],
    }],
}, open(sys.argv[1], "w"), ensure_ascii=False)
json.dump({
    "format": "plasma-fusion-settings",
    "version": 2,
    "workspaceSets": [{
        "id": "too-long",
        "name": "🚀" * 81,
        "desktopEntry": False,
        "apps": [{"desktopId": "org.kde.konsole.desktop", "desktop": 1, "screen": "", "x": 0.0, "y": 0.0, "width": 1.0, "height": 1.0}],
    }],
}, open(sys.argv[2], "w"), ensure_ascii=False)
PY
mkdir -p "$work/data/applications"
ln -sf "$work/good.json" "$work/data/applications/org.plasmafusion.workspaceset-emoji-set.desktop"
LAYOUT=$work/layout-base.json KGA_STATE=$work/kga-v2-dst.json session v2-ws-edge "call importSettings $work/v2-ws-edge.json"
check "  v2 workspaceSets accepts 41-emoji name / 33-emoji screen and reports blocked desktop entry" bash -c '
  grep -q "Workspace set desktop entries could not be updated for: emoji-set." "$0" &&
  python3 - "$1/plasmafusion-workspacesets.json" <<PY
import json, sys
s = json.load(open(sys.argv[1]))
found = [x for x in s["sets"] if x["id"] == "emoji-set"]
assert len(found) == 1 and len(found[0]["name"]) == 41 and len(found[0]["apps"][0]["screen"]) == 33, found
PY' "$work/v2-ws-edge.log" "$XDG_CONFIG_HOME"
rm -f "$work/data/applications/org.plasmafusion.workspaceset-emoji-set.desktop"
LAYOUT=$work/layout-base.json KGA_STATE=$work/kga-v2-dst.json session v2-ws-bad-emoji "call importSettings $work/v2-ws-bad-emoji.json"
check "  v2 workspaceSets rejects 81-emoji name" grep -q "a workspace set name is empty or too long" "$work/v2-ws-bad-emoji.log"

# v2 shortcut conflict preserves existing binding instead of clearing it first.
cat >"$work/kga-conflict.json" <<'JSON'
{"components": {
  "kwin": {
    "Overview": [[268435521, 0, 0, 0]]
  },
  "org.example.other": {
    "HoldMetaB": [[268435522, 0, 0, 0]]
  }
}}
JSON
cat >"$work/v2-conflict.json" <<'JSON'
{"format": "plasma-fusion-settings", "version": 2,
 "shortcuts": [{"component": "kwin", "action": "Overview", "keys": ["Meta+B"]}]}
JSON
LAYOUT=$work/layout-base.json KGA_STATE=$work/kga-conflict.json session v2-sc-conflict "call importSettings $work/v2-conflict.json"
check "v2 shortcut conflict preserves existing Meta+A binding on Overview" bash -c '
  python3 - "$0" <<PY
import json, sys
s = json.load(open(sys.argv[1]))
assert s["components"]["kwin"]["Overview"] == [[268435521, 0, 0, 0]], s
PY' "$work/kga-conflict.json"
check "v2 shortcut conflict names external holder and skips writing Overview" bash -c '
  grep -qF "org.example.other / HoldMetaB" "$0" && test -r "$1" && { rc=0; grep -q "kglobalaccel setForeignShortcutKeys kwin Overview" "$1" || rc=$?; test "$rc" -eq 1; }
' "$work/v2-sc-conflict.log" "$work/calls.log"

# v2 appPair id remap updates plain and activity-scoped dock launchers when local pair uses a different desktop id.
cat >"$work/v2-pair-remap.json" <<'JSON'
{"format": "plasma-fusion-settings", "version": 2,
 "appPairs": [{"id": "org.plasmafusion.pair-remote111.desktop", "left": "org.kde.dolphin.desktop", "right": "org.kde.konsole.desktop", "share": 0.5}],
 "layout": {"version": 1, "panels": [{
   "screen": 0, "location": "bottom", "height": 72, "floating": true, "floatingApplets": false,
   "lengthMode": "fit", "alignment": "center", "hiding": "dodgewindows", "opacity": "translucent",
   "config": [],
   "widgets": [{"type": "org.plasmafusion.dock", "shortcut": "", "config": [{
     "group": ["General"],
     "keys": {"launchers": "applications:org.kde.dolphin.desktop,[act-1]\napplications:org.plasmafusion.pair-remote111.desktop,applications:org.plasmafusion.pair-remote111.desktop"}
   }]}]
 }]}}
JSON
LAYOUT=$work/layout-base.json session v2-pair-remap "call importSettings $work/v2-pair-remap.json"
check "v2 appPair import remaps plain and activity-scoped dock launcher ids to existing local desktop id" \
  bash -c 'grep -qF "[act-1]\\napplications:org.plasmafusion.pair-abc123def456.desktop" "$0" && grep -qF ",applications:org.plasmafusion.pair-abc123def456.desktop" "$0"' "$work/calls.log"
export XDG_CONFIG_HOME=$work/config-c
# Not regular files, or one larger than a settings file: refused without being read through (a
# FIFO would block the page in open(), /dev/zero has no end).
mkfifo "$work/fifo.json"
truncate -s 9M "$work/huge.json"
for special in "$work/fifo.json" /dev/zero; do
  session special "call importSettings $special"
  check "$(basename "$special") is refused at once, not read" grep -q "^kcmctl: errorText=$(basename "$special") cannot be imported: it is not a regular file." "$work/special.log"
done
session huge "call importSettings $work/huge.json"
check "a file larger than a settings file is refused" grep -q '^kcmctl: errorText=huge.json cannot be imported: it is not a Plasma Fusion settings file.' "$work/huge.log"
session values "get hotCorner" "call importSettings $work/values.json" "get glass" "get hotCorner"
check "values a setting does not take are left as they are" bash -c "grep -q '^kcmctl: glass=0' '$work/values.log' && test \$(grep -c '^kcmctl: hotCorner=true' '$work/values.log') = 2"
check "  and the page says so" grep -q '2 settings in the file have values this version does not take' "$work/values.log"
check "  the rest of the file is in place" bash -c "grep -q importGot '$work/calls.log' && grep -q '^AppIcons=designs' '$XDG_CONFIG_HOME/plasmafusionrc'"
check "  a gesture's choice too (kwinrc, the snap script's name)" bash -c "
  [ \"\$(kreadconfig6 --file kwinrc --group Script-plasmafusion-snap --key GestureSwipeLeft3)\" = windows ]"
for tag in qsw-low qsw-high qsw-type qsw-float; do
  session "$tag" "call importSettings $work/$tag.json" "get quickSettingsWidth"
  check "invalid quickSettingsWidth ($tag) is rejected (not clamped) and counted in notTaken" bash -c "
    grep -q '^kcmctl: quickSettingsWidth=356$' '$work/$tag.log' &&
    grep -q 'One setting in the file has a value this version does not take; it stays as it was.' '$work/$tag.log'"
done

# ---- A decoration that is not installed here is named; a file without keys gives none (no
# default either: the file is what the user had).
session otherdeco "call importSettings $work/otherdeco.json"
check "the file's decoration is not here: the page names it" \
  grep -q 'The window decoration of the file (org.example.decoration) is not installed on this computer.' "$work/otherdeco.log"
session nokeys "call importSettings $work/nokeys.json"
check "a file without keys: none is tried, not Plasma Fusion's Meta+A either" bash -c "
  ! grep -q 'Meta+' '$work/nokeys.log' && grep -q '^kcmctl: errorText=\$' '$work/nokeys.log'"

# ---- Settings a settings file does not carry (export-layout.js leaves them out: its SKIP,
# ROOT_SKIP and PANEL_MARKS, and [Applets]) make a file one the module refuses, each of them.
python3 - "$work" "$powerfx/../look-and-feel/common/contents/layouts/export-layout.js" <<'PY'
import json, re, sys
work, script = sys.argv[1], open(sys.argv[2]).read()
lists = {name: re.findall(r'"([^"]+)"', re.search(r"var " + name + r" = \[(.*?)\];", script, re.S).group(1))
         for name in ("SKIP", "ROOT_SKIP", "PANEL_MARKS")}
good = json.load(open(f"{work}/good.json"))
made = []
def bad(name, where, group, key):
    f = json.loads(json.dumps(good))
    panel = f["layout"]["panels"][0]
    target = panel if where == "panel" else panel["widgets"][0]
    target.setdefault("config", []).append({"group": group, "keys": {key: "1"}})
    json.dump(f, open(f"{work}/reserved-{name}.json", "w"))
    made.append(name)
for key in lists["SKIP"]:
    bad(key, "widget", ["General"], key)
for key in lists["ROOT_SKIP"]:
    bad(key, "panel", [], key)
for key in lists["PANEL_MARKS"]:
    bad(key, "panel", ["PlasmaFusion"], key)
bad("Applets", "widget", ["Applets", "12"], "plugin")
open(f"{work}/reserved.list", "w").write("\n".join(made) + "\n")
PY
reserved=()
while read -r key; do reserved+=("call importSettings $work/reserved-$key.json" "get errorText"); done <"$work/reserved.list"
session reserved "${reserved[@]}"
check "settings export-layout.js leaves out make a file refused ($(wc -l <"$work/reserved.list") cases)" bash -c "
  while read -r key; do
    grep -q \"^kcmctl: errorText=reserved-\$key.json cannot be imported: a panel in it holds settings a settings file does not carry.\" '$work/reserved.log' || { echo \"not refused: \$key\"; exit 1; }
  done <'$work/reserved.list'"
check "  and nothing is changed" bash -c "! grep -q importGot '$work/calls.log'"

# ---- "Top bar on every screen" off: the file's bar of another screen stays (a reset removes the
# bars the layout script put there; a settings file's are the user's). The layout there stands in
# for the file's panels (standInKeep), two Fusion top bars on two screens.
cat >"$work/layout-twobars.json" <<'JSON'
{"knownWidgetTypes": ["org.plasmafusion.appname", "org.plasmafusion.quicksettings"], "screens": 2,
 "desktops": [{"id": 1, "widgets": []}],
 "panels": [{"id": 10, "location": "top", "screen": 0, "widgets": [
               {"id": 11, "type": "org.plasmafusion.appname", "config": {}}, {"id": 12, "type": "org.plasmafusion.quicksettings", "config": {}}]},
            {"id": 20, "location": "top", "screen": 1, "widgets": [
               {"id": 21, "type": "org.plasmafusion.appname", "config": {}}, {"id": 22, "type": "org.plasmafusion.quicksettings", "config": {}}]}]}
JSON
python3 - "$work" <<'PY'
import json, sys
work = sys.argv[1]
f = json.load(open(f"{work}/good.json"))
f["settings"]["everyScreen"] = False
f["layout"]["standInKeep"] = True
json.dump(f, open(f"{work}/twobars.json", "w"))
PY
# Off on this computer already: Apply has nothing to change (turning it off removes the other
# screens' bars from the layout the import replaces), so only the import's follow-up could.
kwriteconfig6 --file plasmafusionrc --group TopBar --key EveryScreen false
LAYOUT=$work/layout-twobars.json session twobars "call importSettings $work/twobars.json"
check "every screen off: the file's top bar of the second screen stays" bash -c "
  ! grep -q 'containment 20 removed' '$work/calls.log.writes' && grep -q '\"id\": 20' '$work/layout.json' && grep -q 'The settings of twobars.json are in place' '$work/twobars.log'"

# ---- Imported on a desktop without a dock or a top bar: "Dock on every screen" and the top bar's
# opacity choice are the file's (Apply alone would leave them, with nothing to apply them to), and
# the docks of the other screens come with the file's dock (ensure-topbars.js runs).
python3 - "$work" <<'PY'
import json, sys
work = sys.argv[1]
f = json.load(open(f"{work}/good.json"))
f["settings"]["everyDock"] = True
f["settings"]["solidTopBar"] = False
f["settings"]["topBarAutoHide"] = True
json.dump(f, open(f"{work}/panelchoices.json", "w"))
PY
export XDG_CONFIG_HOME=$work/config-d
mkdir -p "$XDG_CONFIG_HOME"
LAYOUT=$work/layout-nopanels.json session panelchoices "call importSettings $work/panelchoices.json" "wait 500" "get everyDock" "get solidTopBar"
check "imported without a dock or top bar: the file's dock and top-bar choices are kept" bash -c "
  [ \"\$(kreadconfig6 --file plasmafusionrc --group Dock --key EveryScreen)\" = true ] &&
  [ \"\$(kreadconfig6 --file plasmafusionrc --group TopBar --key SolidNextToWindows)\" = false ] &&
  [ \"\$(kreadconfig6 --file plasmafusionrc --group TopBar --key AutoHide)\" = true ] &&
  grep -q '^kcmctl: everyDock=true' '$work/panelchoices.log' && grep -q '^kcmctl: solidTopBar=false' '$work/panelchoices.log'"
check "  and ensure-topbars.js runs for the other screens' docks" grep -q 'top bars: stand-in ran' "$work/calls.log"
export XDG_CONFIG_HOME=$work/config-c

# ---- The page left right after an import, or System Settings closed during it: the file's panels
# still come (the steps run in one go, not from timers of the page, which would die with it).
session leave "call importSettings $work/good.json" unload "wait 2500"
check "the page left after an import: the file's panels are added" grep -q '"phase":"add"' "$work/calls.log"
session quit "quitafter 1" "call importSettings $work/good.json"
check "System Settings closed during an import: the file's panels are added" grep -q '"phase":"add"' "$work/calls.log"

# ---- The panels removed, the file's could not be added: the page says how to get panels back.
cat >"$work/data/plasma/look-and-feel/org.plasmafusion.dark.desktop/contents/layouts/import-layout.js" <<'JS'
if (PHASE === "remove") {
    print(JSON.stringify({ removed: 2 }));
} else {
    throw new Error("stand-in failure");
}
JS
session addfail "call importSettings $work/good.json"
# (The shell's reason, a stack here, takes lines of its own.)
check "the file's panels not added: the page says so, and what brings panels back" bash -c "
  grep -q '^kcmctl: errorText=The panels of the file could not be added: ' '$work/addfail.log' &&
  grep -q \"Reset Fusion layout brings Plasma Fusion's panels back.\" '$work/addfail.log'"

# ---- An export larger than an import takes (8 MiB) is not written.
cat >"$work/data/plasma/look-and-feel/org.plasmafusion.dark.desktop/contents/layouts/export-layout.js" <<'JS'
print(JSON.stringify({ version: 1, screens: 1, left: [], panels: [
    { screen: 0, location: "top", height: 34, floating: false, lengthMode: "fill", alignment: "center", hiding: "none",
      opacity: "adaptive", floatingApplets: false, config: [],
      widgets: [{ type: "org.plasmafusion.quicksettings", shortcut: "", config: [{ group: ["General"], keys: { big: "x".repeat(9 * 1024 * 1024) } }] }] }] }));
JS
session toolarge "call exportSettings $work/toolarge.json"
check "an export larger than an import takes is refused, and no file is written" bash -c "
  grep -q 'The settings were not exported: the file would be 9.0 MiB, more than the 8 MiB an import takes.' '$work/toolarge.log' &&
  ! test -e '$work/toolarge.json'"

# ---- Profile v2 shadowCsd: gracefully skipped with informational note when unavailable (Plasma 6.7 / no shadow deco),
#      and applied cleanly when Plasma 6.8 + shadow-capable Fusion decoration are available.
python3 - "$work" <<'PY'
import json, sys
work = sys.argv[1]
base = json.load(open(f"{work}/nokeys.json"))
s = dict(base["settings"])
s["fusionDecoration"] = True
s["shadowCsd"] = True
json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": s}, open(f"{work}/shadow-on.json", "w"))
PY
export XDG_CONFIG_HOME=$work/config-shadow-unavail
mkdir -p "$XDG_CONFIG_HOME"
printf 'kwin 6.7.5\n' >"$work/kwin-version"
cat >"$work/bin/kwin_wayland" <<EOF_KWIN_SF
#!/bin/sh
cat "$work/kwin-version"
EOF_KWIN_SF
chmod +x "$work/bin/kwin_wayland"
session shadow-unavail "call importSettings $work/shadow-on.json" "get shadowCsd"
check "shadowCsd import on unavailable system skips gracefully with note and no error" bash -c '
  grep -q "^kcmctl: shadowCsd=false$" "$1" &&
  grep -q "Drop shadows for Chromium and Steam require Plasma 6.8" "$1" &&
  grep -q "^kcmctl: errorText=$" "$1" &&
  [ ! -e "$2" ]' _ "$work/shadow-unavail.log" "$XDG_CONFIG_HOME/kwinrulesrc"

fakedeco_dir=$(dirname "$plugins")/tests/fake-deco-plugins
if [ -d "$fakedeco_dir/org.kde.kdecoration3" ]; then
  export XDG_CONFIG_HOME=$work/config-shadow-ok
  mkdir -p "$XDG_CONFIG_HOME"
  printf 'kwin 6.8.4\n' >"$work/kwin-version"
  QT_PLUGIN_PATH="$plugins:$fakedeco_dir" session shadow-ok "call importSettings $work/shadow-on.json" "get shadowCsd"
  check "shadowCsd import on Plasma 6.8 with shadow deco enables rules and ShadowCsd=true" bash -c '
    grep -q "^kcmctl: shadowCsd=true$" "$1" &&
    grep -q "^kcmctl: errorText=$" "$1" &&
    [ "$(kreadconfig6 --file "$2" --group General --key Order)" = "50467368-6164-4f77-8001-6368726f6d69,50467368-6164-4f77-8002-737465616d63" ] &&
    [ "$(kreadconfig6 --file plasmafusionrc --group Decoration --key ShadowCsd)" = true ]' _ "$work/shadow-ok.log" "$XDG_CONFIG_HOME/kwinrulesrc"
fi
export XDG_CONFIG_HOME=$work/config-c

# ---- Without the Global Theme's scripts there is nothing to export or import with.
rm "$work/data/plasma/look-and-feel/org.plasmafusion.dark.desktop/contents/layouts/export-layout.js"
session noscript "get settingsFileAvailable" "call exportSettings $work/none.json"
check "no export-layout.js: the action is not offered, and an export says why" bash -c "
  grep -q '^kcmctl: settingsFileAvailable=false' '$work/noscript.log' && grep -q 'export-layout.js is not installed' '$work/noscript.log' && ! test -e '$work/none.json'"

echo "$((N - FAIL)) of $N passed"
[ "$FAIL" = 0 ]
EOF2

status=0
dbus-run-session --config-file="$here/session-bus.conf" -- bash "$work/inner.sh" "$work" "$kcmctl" "$powerfx" "$plugins" || status=$?
if [ "$status" != 0 ]; then
  for f in "$work"/*.log; do echo "--- $f"; cat "$f"; done
  echo "FAIL: kcmctl-settingsfile"
  exit 1
fi
echo "PASS: kcmctl-settingsfile"
