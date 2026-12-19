#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Unit tests of the login check (tools/device/gate/plasma-fusion-gate.sh) against throw-away HOME
# trees, and of what the "My previous desktop" generator reads (tests/previous_theme_test.py). Test
# tooling only, not installed. Never touches the caller's HOME, session or systemd: every run is
# `env -i` with a HOME, XDG_RUNTIME_DIR, package databases and fake package tools below BASE.
# Nothing the machine has installed counts: PATH holds its programs without rpm, pacman,
# dpkg-query and nix-store, the package databases are below PF_GATE_ROOT, and the system data,
# configuration and plugin directories contain only the fixtures.
#
#   gate-unit.sh BASE [--real-rpm]
#
# BASE must be a scratch directory on disk (not /tmp); it is emptied first. --real-rpm uses the
# machine's rpm and rpm database for the timing runs (the other cases always use fakes).
set -u
BASE=${1:?scratch directory}
# The cases change directory, so a relative BASE is made absolute first.
BASE=$(realpath -m -- "$BASE")
REAL_RPM=0
[ "${2:-}" = --real-rpm ] && REAL_RPM=1
HERE=$(cd "$(dirname "$0")" && pwd)
ENGINE=$HERE/../gate/plasma-fusion-gate.sh
REPO=$(cd "$HERE/../../.." && pwd)
LOCKPKG=$REPO/packages/lockscreen/org.plasmafusion.lockshell
case $BASE in /tmp/* | /tmp) echo "use a directory on disk, not /tmp" >&2; exit 2 ;; esac
rm -rf "${BASE:?}"
mkdir -p "$BASE/run" && chmod 700 "$BASE/run"

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
not() { ! "$@"; } # check "..." not COMMAND...
check() { # DESCRIPTION COMMAND...
  local d=$1
  shift
  if "$@"; then ok "$d"; else bad "$d"; fi
}

# The machine's programs without its package tools (the cases add fakes in front).
SYSBIN=$BASE/sysbin
mkdir -p "$SYSBIN"
[ /bin -ef /usr/bin ] || find /bin -maxdepth 1 -mindepth 1 \( -type f -o -type l \) -exec ln -s -t "$SYSBIN" {} +
find /usr/bin -maxdepth 1 -mindepth 1 \( -type f -o -type l \) -exec ln -sf -t "$SYSBIN" {} +
rm -f "$SYSBIN/rpm" "$SYSBIN/pacman" "$SYSBIN/dpkg-query" "$SYSBIN/nix-store"
# Only r7 needs to observe the manager, and supplies its own stand-in.
ln -sf /bin/true "$SYSBIN/systemctl"
# Empty system data and configuration directories; an rpm database below ROOT (for its stamp).
mkdir -p "$BASE/xdg-data" "$BASE/xdg-config" "$BASE/root/usr/lib/sysimage/rpm"
: >"$BASE/root/usr/lib/sysimage/rpm/rpmdb.sqlite"

# Fake rpm: answers -q --qf '%{NAME}=%{VERSION}\n' from $BASE/versions; logs each call.
cat >"$BASE/fake-rpm" <<'EOF'
#!/bin/bash
v=$(dirname "$0")/versions
echo "$*" >>"$(dirname "$0")/rpm-calls"
[ -f "$(dirname "$0")/rpm-hang" ] && sleep 30
shift 3
rc=0
for p in "$@"; do
  line=$(grep -m1 "^$p=" "$v")
  if [ -n "$line" ]; then echo "$line"; else echo "package $p is not installed"; rc=$((rc + 1)); fi
done
exit $rc
EOF
chmod +x "$BASE/fake-rpm"
cat >"$BASE/versions" <<'EOF'
plasma-workspace=6.7.5
plasma-desktop=6.7.5
kwin=6.7.5
kscreenlocker=6.7.5
libplasma=6.7.5
kdecoration=6.7.5
qt6-qtbase=6.11.2
qt6-qtdeclarative=6.11.2
EOF

H=
FAKE=
TOOL=
RPM=$BASE/fake-rpm
# The package databases' root (PF_GATE_ROOT) and directories of fake package tools put in front
# of PATH (the backend cases set them).
ROOT=$BASE/root
FAKEBIN=
# The compiled decoration as the check looks for it; the system's plugin directories are left out
# (PF_GATE_SYSTEM_PLUGINS), so an installed plasma-fusion-decoration does not change the cases.
PLUGINS=$BASE/plugins
mkdir -p "$PLUGINS/org.kde.kdecoration3" && : >"$PLUGINS/org.kde.kdecoration3/org.plasmafusion.decoration.so"
XDGDATA= # system data directories (a case can add to the default one)
outer_timeout=()
gate() { # MODE... in the current HOME $H
  env -i HOME="$H" PATH="${FAKEBIN:+$FAKEBIN:}$SYSBIN" XDG_RUNTIME_DIR="$BASE/run" XDG_CONFIG_DIRS="$BASE/xdg-config" \
    XDG_DATA_DIRS="${XDGDATA:-$BASE/xdg-data}" LANG="${GATE_LANG:-C.UTF-8}" PF_GATE_RPM="$RPM" QT_PLUGIN_PATH="$PLUGINS" \
    PF_GATE_SYSTEM_PLUGINS= PF_GATE_ROOT="$ROOT" \
    ${FAKE:+PF_GATE_FAKE_VERSIONS="$FAKE"} ${TOOL:+PF_GATE_TOOL="$TOOL"} ${TESTED:+PF_GATE_TESTED="$TESTED"} \
    ${PF_GATE_KF_VERSION:+PF_GATE_KF_VERSION="$PF_GATE_KF_VERSION"} \
    ${PF_GATE_DECORATION_RECORD:+PF_GATE_DECORATION_RECORD="$PF_GATE_DECORATION_RECORD"} \
    "${outer_timeout[@]}" bash "$ENGINE" "$@"
}
kw() { # FILE GROUP KEY VALUE|--delete, user file of $H
  if [ "$4" = --delete ]; then
    kwriteconfig6 --file "$H/.config/$1" --group "$2" --key "$3" --delete
  else
    kwriteconfig6 --file "$H/.config/$1" --group "$2" --key "$3" -- "$4"
  fi
}
kwd() { kwriteconfig6 --file "$H/.config/kdedefaults/$1" --group "$2" --key "$3" -- "$4"; } # kdedefaults layer
get() { # FILE GROUP KEY: the user file's raw line value, or <absent>
  awk -v g="[$2]" -v k="$3" '/^\[/{c=($0==g)} c && index($0, k"=")==1 {v=substr($0, length(k)+2); f=1} END{print f ? v : "<absent>"}' "$H/.config/$1" 2>/dev/null || echo "<absent>"
}
# Every file|group|key=value under ~/.config, sorted: equal when KConfig reads the same values
# (the check edits files in place, so key order inside a group may differ after a restore).
sums() {
  (cd "$H/.config" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do
    awk -v F="$f" '{ t = $0; sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t) }
      t == "" || t ~ /^#/ { next } t ~ /^\[/ { g = t; next } { sub(/[ \t]*=[ \t]*/, "=", t); print F "|" g "|" t }' "$f"
  done) | LC_ALL=C sort
}
kread() { kreadconfig6 --file "$H/.config/$1" --group "$2" --key "$3"; } # KConfig's own reading
# The value in effect, as the session reads it (user file over ~/.config/kdedefaults).
keff() { XDG_CONFIG_HOME="$H/.config" XDG_CONFIG_DIRS="$H/.config/kdedefaults:$BASE/xdg-config" kreadconfig6 --file "$1" --group "$2" --key "$3"; }

NAV_RECORD=$BASE/xdg-data/plasma-fusion/built-against/navigation
DECO_RECORD=$BASE/xdg-data/plasma-fusion/built-against/decoration
NAV_EFFECT=$BASE/xdg-data/kwin/effects/plasmafusion_navigation/metadata.json
mkdir -p "${NAV_RECORD%/*}" "${NAV_EFFECT%/*}"
printf '{"KPlugin":{"Id":"plasmafusion_navigation"}}\n' >"$NAV_EFFECT"
navigation_build() { printf 'kwin=%s\nqt=6.11.2\n' "$1" >"$NAV_RECORD"; }
decoration_build() { printf 'kdecoration=%s\nqt=%s\n' "$1" "${2:-6.11.2}" >"$DECO_RECORD"; }
decoration_ok() { gate decoration-ok >/dev/null 2>&1; }
navigation_enabled() {
  env -i HOME="$H" PATH=/usr/bin:/bin XDG_RUNTIME_DIR="$BASE/run" \
    XDG_CONFIG_DIRS="$H/.config/kdedefaults:$BASE/xdg-config" KDE_SKIP_KDERC=1 \
    kreadconfig6 --include-globals --file kwinrc --group Plugins \
      --key plasmafusion_navigationEnabled --type bool --default false
}
navigation_version() { # EXPECTED (empty: refuse, without printing a version)
  local version rc
  version=$(gate navigation-version)
  rc=$?
  [ "$version" = "$1" ] || return 1
  if [ -n "$1" ]; then [ "$rc" = 0 ]; else [ "$rc" != 0 ]; fi
}

# A HOME configured the way fusion-config.sh leaves it, with the compiled decoration chosen in the
# settings module. $1 directory, $2 variant (Dark/Light)
make_home() {
  H=$1
  local v=${2:-Dark} lnf=org.plasmafusion.dark.desktop
  [ "$v" = Light ] && lnf=org.plasmafusion.light.desktop
  mkdir -p "$H/.config/kdedefaults" "$H/.config/systemd/user/plasma-kwin_wayland.service.d" \
    "$H/.local/share/plasma/shells" "$H/.local/share/aurorae/themes" "$H/.local/share/dbus-1/services"
  cp -a "$LOCKPKG" "$H/.local/share/plasma/shells/"
  for t in PlasmaFusionDark PlasmaFusionLight PlasmaFusionDark-Left PlasmaFusionLight-Left; do
    mkdir -p "$H/.local/share/aurorae/themes/$t"
    printf '[Desktop Entry]\nName=%s\n' "$t" >"$H/.local/share/aurorae/themes/$t/metadata.desktop"
  done
  printf '[Service]\nEnvironment=PLASMA_DEFAULT_SHELL=org.plasmafusion.lockshell\n' \
    >"$H/.config/systemd/user/plasma-kwin_wayland.service.d/plasma-fusion-lockscreen.conf"
  printf '# Written by Plasma Fusion lockscreen-enable.sh; remove with lockscreen-disable.sh.\n# Starts the log-out greeter with the Plasma Fusion lock shell package, so Plasma 6.8\n# (which reads the log-out QML from the shell package) shows Plasma Fusion\x27s log-out screen.\n[D-BUS Service]\nName=org.kde.LogoutPrompt\nExec=/usr/bin/env PLASMA_DEFAULT_SHELL=org.plasmafusion.lockshell /usr/libexec/ksmserver-logout-greeter\n' \
    >"$H/.local/share/dbus-1/services/org.kde.LogoutPrompt.service"
  kw kdeglobals KDE LookAndFeelPackage "$lnf"
  kw kdeglobals General font "Manrope,9.75,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0"
  kwd kdeglobals General ColorScheme "PlasmaFusion$v"
  kwd kwinrc org.kde.kdecoration2 library org.kde.kwin.aurorae.v2
  kwd kwinrc org.kde.kdecoration2 theme "__aurorae__svg__PlasmaFusion$v"
  kwd kwinrc org.kde.kdecoration2 ButtonsOnLeft M
  kwd kwinrc org.kde.kdecoration2 ButtonsOnRight IAX
  kwd kwinrc TabBox LayoutName org.plasmafusion.switcher
  kw kwinrc org.kde.kdecoration2 library org.plasmafusion.decoration
  kw kwinrc org.kde.kdecoration2 theme ""
  kw kwinrc org.kde.kdecoration2 BorderSizeAuto false
  kw kwinrc Plugins plasmafusion-snapEnabled true
  kw kwinrc Plugins plasmafusion-attachEnabled true
  kw kwinrc Plugins plasmafusion-placementEnabled true
  kw kwinrc Plugins plasmafusion-scratchpadEnabled true
  # Dynamic workspaces are off by default; this user turned them on.
  kw kwinrc Plugins plasmafusion-workspacesEnabled true
  kw kwinrc Plugins sheetEnabled true
  navigation_build 6.7.5
  decoration_build 6.7.5 6.11.2
  kw kwinrc Plugins plasmafusion_navigationEnabled true
  kw kwinrc Outline QmlPath kwin/scripts/plasmafusion-snap/contents/outline/outline.qml
  for g in TabBox TabBoxAlternative; do
    kw kwinrc "$g" LayoutName org.plasmafusion.switcher
    kw kwinrc "$g" DesktopMode 0
    kw kwinrc "$g" HighlightWindows false
  done
  kw plasmafusionrc Decoration ButtonStyle RightGlyphs
  # The layout file with the Plasma Fusion desktop and a panel, and the desktop package.
  mkdir -p "$H/.local/share/plasma/plasmoids/org.plasmafusion.desktop"
  printf '{"KPlugin": {"Id": "org.plasmafusion.desktop"}}\n' >"$H/.local/share/plasma/plasmoids/org.plasmafusion.desktop/metadata.json"
  printf '[ActionPlugins][0]\nRightButton;NoModifier=org.kde.contextmenu\n\n[Containments][1]\nactivityId=a\nformfactor=0\nimmutability=1\nlastScreen=0\nlocation=0\nplugin=org.plasmafusion.desktop\nwallpaperplugin=org.kde.image\n\n[Containments][1][General]\nurl=desktop:/\n\n[Containments][2]\nformfactor=2\nplugin=org.kde.panel\n' \
    >"$H/.config/plasma-org.kde.plasma.desktop-appletsrc"
}
APPLETSRC=plasma-org.kde.plasma.desktop-appletsrc
DROPIN_REL=systemd/user/plasma-kwin_wayland.service.d/plasma-fusion-lockscreen.conf

echo "== engine $ENGINE"
bash -n "$ENGINE" || exit 1

# ---------- (a) matching versions: nothing changes ----------
make_home "$BASE/a"
gate deploy >"$BASE/a.deploy.log" 2>&1
check "a: deploy writes the tested record" grep -q '^pkg kwin=6.7.5$' "$H/.local/state/plasma-fusion/gate/tested"
before=$(sums)
gate login
check "a: login exits 0" [ $? = 0 ]
check "a: matching versions change no config file" [ "$(sums)" = "$before" ]
check "a: nothing recorded" [ ! -e "$H/.local/state/plasma-fusion/gate/off" ]
check "a: no notification" [ ! -e "$H/.local/state/plasma-fusion/gate/notify" ]
check "a: log line 'no change'" grep -q 'login: theme=org.plasmafusion.dark.desktop versions=tested lock=tested; no change' "$H/.local/state/plasma-fusion/gate.log"

# ---------- (b) faked KWin / kscreenlocker version ----------
make_home "$BASE/b"
# fusion-config.sh passes its own path; the notification names it as the way back.
TOOL=$H/deploy/tools/device/fusion-config.sh
mkdir -p "${TOOL%/*}" && : >"$TOOL"
gate deploy >/dev/null 2>&1
TOOL=
check "b: deploy records the fusion-config.sh path" grep -qx "tool=$H/deploy/tools/device/fusion-config.sh" "$H/.local/state/plasma-fusion/gate/tested"
orig=$(sums)
FAKE="kwin=6.8.0 kscreenlocker=6.8.0"
gate check >"$BASE/b.check.log"
check "b: check changes nothing" [ "$(sums)" = "$orig" ]
check "b: check reports the fallback" grep -q 'would change: lock screen' "$BASE/b.check.log"
gate login
check "b: login exits 0" [ $? = 0 ]
check "b: drop-in moved aside" [ ! -e "$H/.config/$DROPIN_REL" ]
check "b: drop-in saved" [ -f "$H/.local/state/plasma-fusion/gate/saved/plasma-fusion-lockscreen.conf" ]
check "b: log-out greeter override moved aside" [ ! -e "$H/.local/share/dbus-1/services/org.kde.LogoutPrompt.service" ]
check "b: log-out greeter override saved" [ -f "$H/.local/state/plasma-fusion/gate/saved/org.kde.LogoutPrompt.service" ]
check "b: decoration library Aurorae" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
check "b: decoration theme PlasmaFusionDark" [ "$(keff kwinrc org.kde.kdecoration2 theme)" = __aurorae__svg__PlasmaFusionDark ]
# The Global Theme names the Aurorae theme in kdedefaults: the user's keys go, so the title bars
# follow a light/dark switch startplasma makes after the check (Follow sunset).
check "b: user decoration keys removed (kdedefaults gives the Aurorae theme)" [ "$(get kwinrc org.kde.kdecoration2 library)/$(get kwinrc org.kde.kdecoration2 theme)" = "<absent>/<absent>" ]
check "b: Fusion-only parts untouched (snap on)" [ "$(get kwinrc Plugins plasmafusion-snapEnabled)" = true ]
check "b: placement memory stays on" [ "$(get kwinrc Plugins plasmafusion-placementEnabled)" = true ]
check "b: scratchpad stays on" [ "$(get kwinrc Plugins plasmafusion-scratchpadEnabled)" = true ]
check "b: dynamic workspaces stay on" [ "$(get kwinrc Plugins plasmafusion-workspacesEnabled)" = true ]
check "b: navigation effect off (built against KWin's internals)" [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "b: notification names the gestures" grep -q "KWin's own edges instead of the tablet gestures" "$H/.local/state/plasma-fusion/gate/notify"
check "b: notification queued" grep -q 'kwin 6.7.5 → 6.8.0, kscreenlocker 6.7.5 → 6.8.0' "$H/.local/state/plasma-fusion/gate/notify"
check "b: notification names the recorded fusion-config.sh" grep -qF "run ~/deploy/tools/device/fusion-config.sh." "$H/.local/state/plasma-fusion/gate/notify"
check "b: status says changed" grep -q '^versions=changed' "$H/.local/state/plasma-fusion/gate/status"
rm -f "$H/.local/state/plasma-fusion/gate/notify"
mid=$(sums)
gate login
check "b: second mismatching login changes nothing" [ "$(sums)" = "$mid" ]
check "b: no second notification for the same versions" [ ! -e "$H/.local/state/plasma-fusion/gate/notify" ]
FAKE=
gate login
check "b: matching login restores every config file" [ "$(sums)" = "$orig" ]
check "b: records cleared" [ ! -e "$H/.local/state/plasma-fusion/gate/off" ]
check "b: saved drop-in removed" [ ! -e "$H/.local/state/plasma-fusion/gate/saved/plasma-fusion-lockscreen.conf" ]
check "b: log-out greeter override restored" [ -f "$H/.local/share/dbus-1/services/org.kde.LogoutPrompt.service" ]
check "b: saved log-out greeter override removed" [ ! -e "$H/.local/state/plasma-fusion/gate/saved/org.kde.LogoutPrompt.service" ]

# b2: left circles and light
make_home "$BASE/b2" Light
kw plasmafusionrc Decoration ButtonStyle LeftCircles
gate deploy >/dev/null 2>&1
orig=$(sums)
FAKE="qt6-qtdeclarative=6.12.0"
gate login
check "b2: light left-circles theme" [ "$(get kwinrc org.kde.kdecoration2 theme)" = __aurorae__svg__PlasmaFusionLight-Left ]
check "b2: left-circles button lists" [ "$(get kwinrc org.kde.kdecoration2 ButtonsOnLeft)/$(get kwinrc org.kde.kdecoration2 ButtonsOnRight)" = XIA/_ ]
FAKE=
gate login
check "b2: restored" [ "$(sums)" = "$orig" ]

# b3: fusion-config.sh after the fallback: its Global Theme apply removes the user's decoration keys,
# deploy still brings the compiled decoration back.
make_home "$BASE/b3"
gate deploy >/dev/null 2>&1
FAKE="kwin=6.8.0"
gate login
FAKE=
kw kwinrc org.kde.kdecoration2 library --delete
kw kwinrc org.kde.kdecoration2 theme --delete
mkdir -p "$H/.config/${DROPIN_REL%/*}"
printf '[Service]\nEnvironment=PLASMA_DEFAULT_SHELL=org.plasmafusion.lockshell\n' >"$H/.config/$DROPIN_REL"
gate deploy >"$BASE/b3.deploy.log" 2>&1
check "b3: deploy puts the compiled decoration back" [ "$(get kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
check "b3: deploy empty theme" [ "$(get kwinrc org.kde.kdecoration2 theme)" = "" ]
check "b3: deploy clears the records" [ ! -e "$H/.local/state/plasma-fusion/gate/off" ]

# b4: a changed lock-screen package alone switches only the lock screen
make_home "$BASE/b4"
gate deploy >/dev/null 2>&1
echo "// changed" >>"$H/.local/share/plasma/shells/org.plasmafusion.lockshell/contents/lockscreen/LockScreen.qml"
gate login
check "b4: changed lock-screen files: drop-in aside" [ ! -e "$H/.config/$DROPIN_REL" ]
check "b4: decoration stays compiled" [ "$(get kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
check "b4: notification names the lock-screen files" grep -q 'lock-screen files changed' "$H/.local/state/plasma-fusion/gate/notify"

# b5: the user chose Breeze decorations during the fallback: never overwritten by the restore
make_home "$BASE/b5"
gate deploy >/dev/null 2>&1
FAKE="kwin=6.8.0"
gate login
FAKE=
kw kwinrc org.kde.kdecoration2 library org.kde.breeze
kw kwinrc org.kde.kdecoration2 theme Breeze
gate login
check "b5: user's own decoration kept" [ "$(get kwinrc org.kde.kdecoration2 library)" = org.kde.breeze ]
check "b5: lock screen back" [ -f "$H/.config/$DROPIN_REL" ]

# b6: the compiled decoration is no longer installed when versions match again: stays Aurorae
make_home "$BASE/b6"
gate deploy >/dev/null 2>&1
FAKE="kwin=6.8.0"
gate login
FAKE=
mv "$PLUGINS" "$PLUGINS.off"
gate login
mv "$PLUGINS.off" "$PLUGINS"
check "b6: without the plugin the title bars stay Aurorae" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
check "b6: lock screen back" [ -f "$H/.config/$DROPIN_REL" ]

# b7: a Global Theme that names the compiled decoration in kdedefaults (no user key): the check
# writes the Aurorae theme to the user file and a matching login removes it again.
make_home "$BASE/b7"
kw kwinrc org.kde.kdecoration2 library --delete
kw kwinrc org.kde.kdecoration2 theme --delete
kwd kwinrc org.kde.kdecoration2 library org.plasmafusion.decoration
kwd kwinrc org.kde.kdecoration2 theme ""
gate deploy >/dev/null 2>&1
orig=$(sums)
FAKE="kwin=6.8.0"
gate login
check "b7: user file names the Aurorae theme" [ "$(get kwinrc org.kde.kdecoration2 library)/$(get kwinrc org.kde.kdecoration2 theme)" = org.kde.kwin.aurorae.v2/__aurorae__svg__PlasmaFusionDark ]
FAKE=
gate login
check "b7: matching login: back to the Global Theme's value" [ "$(sums)" = "$orig" ]
check "b7: compiled decoration in effect" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]

# b8: Follow sunset. Safe mode, then startplasma switches to Light after the check (it writes only
# kdedefaults, Mode::Defaults): the title bars follow; the next matching login restores.
make_home "$BASE/b8"
kw kdeglobals KDE AutomaticLookAndFeel true
gate deploy >/dev/null 2>&1
orig_lib=$(get kwinrc org.kde.kdecoration2 library)
FAKE="kwin=6.8.0"
gate login
FAKE=
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.light.desktop
kwd kwinrc org.kde.kdecoration2 theme __aurorae__svg__PlasmaFusionLight
check "b8: title bars follow the light theme" [ "$(keff kwinrc org.kde.kdecoration2 theme)" = __aurorae__svg__PlasmaFusionLight ]
gate login
check "b8: matching login: compiled decoration back" [ "$(get kwinrc org.kde.kdecoration2 library)" = "$orig_lib" ]

# b9: safe mode dropped the user's decoration keys (kdedefaults named the Aurorae theme); the user
# then chose Breeze (its apply writes kdedefaults, no user key): a matching login keeps Breeze.
make_home "$BASE/b9"
gate deploy >/dev/null 2>&1
FAKE="kwin=6.8.0"
gate login
FAKE=
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
kwd kwinrc org.kde.kdecoration2 library org.kde.breeze
kwd kwinrc org.kde.kdecoration2 theme Breeze
gate login
check "b9: Breeze chosen during safe mode stays" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.breeze ]
check "b9: decoration record cleared" bash -c '! grep -q "^decoration" "$1" 2>/dev/null' _ "$H/.local/state/plasma-fusion/gate/off"

# ---------- (b10) only the navigation effect depends on the versions ----------
make_home "$BASE/b10"
kw kwinrc org.kde.kdecoration2 library --delete
kw kwinrc org.kde.kdecoration2 theme --delete
rm -f "$H/.config/$DROPIN_REL"
gate deploy >/dev/null 2>&1
orig=$(sums)
FAKE="kwin=6.7.6"
gate login
check "b10: KWin update alone: navigation effect off" [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "b10: notification queued" grep -q 'kwin 6.7.5 → 6.7.6' "$H/.local/state/plasma-fusion/gate/notify"
FAKE=
gate login
check "b10: matching login: back on" [ "$(sums)" = "$orig" ]
FAKE="qt6-qtdeclarative=6.12.0"
gate login
check "b10: Qt Quick update: navigation effect off" [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
FAKE=
gate login
check "b10: and back on" [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]

# ---------- (n) navigation imports KWin internals before its own version check ----------
make_home "$BASE/n1"
S=$H/.local/state/plasma-fusion/gate
FAKE=kwin=6.8.2
navigation_build 6.8.2
gate deploy >/dev/null 2>&1
FAKE=kwin=6.8.3
orig=$(sums)
gate check >"$BASE/n1.check"
gate deploy --dry-run >"$BASE/n1.dry"
check "n1: check explains both KWin versions" grep -q 'navigation.*6.8.2.*6.8.3' "$BASE/n1.check"
check "n1: dry deploy would hold the effect" \
  grep -q 'would write: .*plasmafusion_navigationEnabled=false' "$BASE/n1.dry"
check "n1: dry runs preserve settings" [ "$(sums)" = "$orig" ]
check "n1: dry runs leave no hold" [ ! -e "$S/off" ]
check "n1: dry runs keep the tested set" grep -qxF 'pkg kwin=6.8.2' "$S/tested"
gate deploy >"$BASE/n1.deploy"
check "n1: deploy before any login still records the update" grep -qxF 'pkg kwin=6.8.3' "$S/tested"
check "n1: deploy keeps a 6.8.2 build off on 6.8.3" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "n1: deploy explains how to recover" grep -qi 'rebuild.*navigation.*6.8.3' "$BASE/n1.deploy"
check "n1: the original value is saved" grep -sqxF \
  $'navigation\tupdate\tkey\tkwinrc\tPlugins\tplasmafusion_navigationEnabled\t=true\t=false\t-' "$S/off"
check "n1: only navigation is held" grep -sqxF 'held=navigation' "$S/status"
check "n1: status marks the build mismatch" grep -sqxF 'versions=changed' "$S/status"
check "n1: setup cannot load a stale build" navigation_version ''
gate login
check "n1: mismatch alone changes the login summary" grep -q 'login: .*versions=changed' "$S.log"
check "n1: notice names the versions" grep -sq 'navigation.*6.8.2.*6.8.3' "$S/notify"
check "n1: notice names the fallback" grep -sqF "KWin's own edges" "$S/notify"
check "n1: setup alone cannot fix it" not grep -sqF fusion-config.sh "$S/notify"
rm -f "$S/notify"
gate login
check "n1: same mismatch is not announced twice" [ ! -e "$S/notify" ]
gate deploy >/dev/null 2>&1
gate login
check "n1: repeated setup does not repeat a delivered notice" [ ! -e "$S/notify" ]
navigation_build 6.8.1
gate login
check "n1: a different stale build gets a new notice" grep -sq '6.8.1.*6.8.3' "$S/notify"
navigation_build 6.8.3
gate login
check "n1: rebuild alone restores the saved settings" [ "$(sums)" = "$orig" ]
check "n1: rebuild clears the notice" [ ! -e "$S/notified" ]
check "n1: status is tested again" grep -sqxF 'versions=tested' "$S/status"

make_home "$BASE/n2"
S=$H/.local/state/plasma-fusion/gate
FAKE=''
kw kwinrc Plugins plasmafusion_navigationEnabled --delete
check "n2: no tested record, no admission" navigation_version ''
gate deploy >/dev/null 2>&1
rm -f "$S/cache"
printf 'kwin=6.7.5\nqt=6.10.0\n' >"$NAV_RECORD"
check "n2: unset key and different build Qt do not veto matching KWin" navigation_version 6.7.5
check "n2: admission does not populate the cache" [ ! -e "$S/cache" ]
check "n2: admission never sets the key" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = '<absent>' ]
FAKE=libplasma=6.7.6
check "n2: same KWin but changed package set" navigation_version ''
FAKE=''
kw kwinrc Plugins plasmafusion_navigationEnabled false
rm -f "$NAV_RECORD"
gate login
check "n2: explicitly disabled effect is not held" [ ! -e "$S/off" ]
check "n2: no notice for a disabled effect" [ ! -e "$S/notify" ]
kw kwinrc Plugins plasmafusion_navigationEnabled true
mv "$NAV_EFFECT" "$BASE/n2-metadata"
gate login
check "n2: no hold without the optional effect" [ ! -e "$S/off" ]
check "n2: no notice without the optional effect" [ ! -e "$S/notify" ]
navigation_build 6.7.5
check "n2: a record alone does not install the effect" navigation_version ''
mkdir -p "$H/.local/share/kwin/effects/plasmafusion_navigation"
mv "$BASE/n2-metadata" "$H/.local/share/kwin/effects/plasmafusion_navigation/metadata.json"
check "n2: a user effect uses the system build record" navigation_version 6.7.5
rm -f "$NAV_RECORD"
mkdir -p "$H/.local/share/plasma-fusion/built-against"
navigation_build 6.7.5
mv "$NAV_RECORD" "$H/.local/share/plasma-fusion/built-against/navigation"
gate login
check "n2: installed without system record is held" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "n2: notice names missing build record" grep -sqF 'built-against/navigation' "$S/notify"
check "n2: a user record cannot authorize a load" navigation_version ''
mv "$H/.local/share/kwin/effects/plasmafusion_navigation/metadata.json" "$NAV_EFFECT"
for record in 'qt=6.11.2' 'kwin=6.7' 'kwin=6.7.5.pf1' 'kwin=6.7.5,6.7.4' \
    'kwin=6.7.5\nkwin=6.7.5' 'kwin=\nkwin=6.7.5' 'kwin=6.7.5\0' 'kwin=6.7.4\nkwin=6.7.5'; do
  printf '%b\n' "$record" >"$NAV_RECORD"
  check "n2: refuse record $record" navigation_version ''
  gate login
  check "n2: $record cannot lift the hold" \
    [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
done
kw kwinrc Plugins plasmafusion_navigationEnabled --delete
gate login
navigation_build 6.7.5
gate deploy >/dev/null 2>&1
check "n2: user removal during the hold survives deploy" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = '<absent>' ]
check "n2: the obsolete hold is gone" [ ! -e "$S/off" ]

make_home "$BASE/n3"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
FAKE=kwin=6.7.6
gate login
gate deploy >/dev/null 2>&1
check "n3: deploy restores the other parts, not stale navigation" \
  grep -sqxF 'held=navigation' "$S/status"
check "n3: decoration comes back without a navigation rebuild" \
  [ "$(get kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
FAKE=''
navigation_build 6.7.6
gate login
check "n3: a rollback cannot authorize the newer build" navigation_version ''
navigation_build 6.7.5
gate login
check "n3: the build matches but the installed set is still changed" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
gate deploy >/dev/null 2>&1
check "n3: deploy restores the original key after both match" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]

make_home "$BASE/n4"
S=$H/.local/state/plasma-fusion/gate
mkdir -p "$S/off.tmp"
navigation_build 6.7.4
gate deploy >"$BASE/n4.deploy" 2>&1
check "n4: failure to save a hold fails deploy" [ $? != 0 ]
check "n4: never overwrite the unsaved original" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
rmdir "$S/off.tmp"
gate login
check "n4: next login retries the hold" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
navigation_build 6.7.5
mkdir -p "$BASE/n4-data/plasma-fusion/built-against"
cp "$NAV_RECORD" "$BASE/n4-data/plasma-fusion/built-against/navigation"
XDGDATA=$BASE/n4-data:$BASE/xdg-data
check "n4: conflicting sources of build evidence cannot authorize a load" navigation_version ''
XDGDATA=
mv "$S/tested" "$S/previous"
mkdir "$S/tested"
gate deploy >"$BASE/n4.record" 2>&1
check "n4: a directory cannot receive the tested record" [ $? != 0 ]
check "n4: no restore without a saved tested set" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
mv "$S/tested" "$S/blocked"
mv "$S/previous" "$S/tested"
mkdir "$H/.config/kwinrc.pf-gate.tmp"
gate deploy >"$BASE/n4.restore" 2>&1
check "n4: failed key restore fails deploy" [ $? != 0 ]
check "n4: a failed restore retains the saved key" grep -sq '^navigation' "$S/off"
rmdir "$H/.config/kwinrc.pf-gate.tmp"
gate login
check "n4: retry restores the saved key" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
sed -i '/^pkg kwin=/i pkg kwin=6.7.4' "$S/tested"
check "n4: ambiguous tested KWin record cannot authorize a load" navigation_version ''

# ---------- (b11) the Plasma Fusion desktop: plasma-desktop updates, a missing package ----------
make_home "$BASE/b11"
gate deploy >/dev/null 2>&1
orig=$(sums)
FAKE="plasma-desktop=6.8.0"
gate login
check "b11: plasma-desktop update: Folder View" [ "$(get $APPLETSRC 'Containments][1' plugin)" = org.kde.plasma.folder ]
check "b11: the desktop's keys stay" [ "$(get $APPLETSRC 'Containments][1][General' url)" = desktop:/ ]
check "b11: the panel untouched" [ "$(get $APPLETSRC 'Containments][2' plugin)" = org.kde.panel ]
check "b11: KConfig reads the plugin" [ "$(kreadconfig6 --file "$H/.config/$APPLETSRC" --group Containments --group 1 --key plugin)" = org.kde.plasma.folder ]
check "b11: notification names it" grep -q 'Folder View instead of the tablet home screen' "$H/.local/state/plasma-fusion/gate/notify"
FAKE=
gate login
check "b11: matching login: the Plasma Fusion desktop again" [ "$(sums)" = "$orig" ]
rm -rf "$H/.local/share/plasma/plasmoids/org.plasmafusion.desktop"
rm -f "$H/.local/state/plasma-fusion/gate/notify"
gate login
check "b11: package missing: Folder View" [ "$(get $APPLETSRC 'Containments][1' plugin)" = org.kde.plasma.folder ]
check "b11: no notification for a missing package" [ ! -e "$H/.local/state/plasma-fusion/gate/notify" ]
gate login
check "b11: still missing: stays Folder View, record kept" grep -q '^desktop' "$H/.local/state/plasma-fusion/gate/off"
mkdir -p "$H/.local/share/plasma/plasmoids/org.plasmafusion.desktop"
printf '{"KPlugin": {"Id": "org.plasmafusion.desktop"}}\n' >"$H/.local/share/plasma/plasmoids/org.plasmafusion.desktop/metadata.json"
gate login
check "b11: package back: the Plasma Fusion desktop again" [ "$(sums)" = "$orig" ]
# The user picks Folder View in Desktop and Wallpaper while it is held off: left as it is.
FAKE="plasma-desktop=6.8.0"
gate login
kwriteconfig6 --file "$H/.config/$APPLETSRC" --group Containments --group 1 --key plugin org.kde.desktopcontainment
FAKE=
gate login
check "b11: the user's choice since then stays" [ "$(get $APPLETSRC 'Containments][1' plugin)" = org.kde.desktopcontainment ]
check "b11: record cleared" bash -c '! grep -q "^desktop" "$1" 2>/dev/null' _ "$H/.local/state/plasma-fusion/gate/off"

# ---------- (c) another Global Theme ----------
make_home "$BASE/c"
gate deploy >/dev/null 2>&1
orig=$(sums)
# What plasma-apply-lookandfeel -a org.kde.breeze.desktop writes: its defaults to kdedefaults, the
# user's keys for them removed, LookAndFeelPackage set. Breeze has no window switcher of its own.
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
kwd kwinrc org.kde.kdecoration2 library org.kde.breeze
kwd kwinrc org.kde.kdecoration2 theme Breeze
kw kwinrc org.kde.kdecoration2 library --delete
kw kwinrc org.kde.kdecoration2 theme --delete
gate login
check "c: snap off" [ "$(get kwinrc Plugins plasmafusion-snapEnabled)" = "<absent>" ]
check "c: attach off" [ "$(get kwinrc Plugins plasmafusion-attachEnabled)" = "<absent>" ]
check "c: placement off" [ "$(get kwinrc Plugins plasmafusion-placementEnabled)" = "<absent>" ]
check "c: scratchpad off" [ "$(get kwinrc Plugins plasmafusion-scratchpadEnabled)" = "<absent>" ]
check "c: dynamic workspaces off" [ "$(get kwinrc Plugins plasmafusion-workspacesEnabled)" = "<absent>" ]
check "c: outline off" [ "$(get kwinrc Outline QmlPath)" = "<absent>" ]
check "c: switcher overrides kdedefaults with KWin's" [ "$(get kwinrc TabBox LayoutName)" = thumbnail_grid ]
check "c: alternative switcher key removed" [ "$(get kwinrc TabBoxAlternative LayoutName)" = "<absent>" ]
check "c: DesktopMode back to default" [ "$(get kwinrc TabBox DesktopMode)" = "<absent>" ]
check "c: lock-screen drop-in aside" [ ! -e "$H/.config/$DROPIN_REL" ]
check "c: sheet effect untouched" [ "$(get kwinrc Plugins sheetEnabled)" = true ]
check "c: navigation effect off" [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "c: desktop Folder View" [ "$(get $APPLETSRC 'Containments][1' plugin)" = org.kde.plasma.folder ]
check "c: no notification for a theme switch" [ ! -e "$H/.local/state/plasma-fusion/gate/notify" ]
# The user turns snap layouts on again under Breeze: left on at the next logins.
kw kwinrc Plugins plasmafusion-snapEnabled true
gate login
gate login
check "c: snap turned on again by the user stays on" [ "$(get kwinrc Plugins plasmafusion-snapEnabled)" = true ]
kw kwinrc Plugins plasmafusion-snapEnabled --delete
# Back to Plasma Fusion Dark (its apply writes its defaults again and removes the user keys).
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
kwd kwinrc org.kde.kdecoration2 library org.kde.kwin.aurorae.v2
kwd kwinrc org.kde.kdecoration2 theme __aurorae__svg__PlasmaFusionDark
kw kwinrc org.kde.kdecoration2 library org.plasmafusion.decoration
kw kwinrc org.kde.kdecoration2 theme ""
gate login
check "c: Fusion theme again restores everything" [ "$(sums)" = "$orig" ]
[ "$(sums)" = "$orig" ] || diff <(echo "$orig") <(sums)

# ---------- (t) tablet script, keyboard policy and user services under another theme ----------
WANTS=systemd/user/graphical-session.target.wants
make_home "$BASE/t2"
kw kwinrc Plugins plasmafusion-tabletEnabled true
kw kwinrc Wayland InputMethod ""
mkdir -p "$H/.config/$WANTS"
for u in plasma-fusion-powerfx.service plasma-fusion-pen-garage.service; do
  printf '[Unit]\nDescription=test\n[Install]\nWantedBy=graphical-session.target\n' >"$H/.config/systemd/user/$u"
  ln -s "../$u" "$H/.config/$WANTS/$u"
done
gate deploy >/dev/null 2>&1
orig=$(sums)
gate login
check "t: Fusion theme: tablet script stays on" [ "$(get kwinrc Plugins plasmafusion-tabletEnabled)" = true ]
check "t: Fusion theme: powerfx link stays" [ -L "$H/.config/$WANTS/plasma-fusion-powerfx.service" ]
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "t: Breeze: tablet script written false" [ "$(get kwinrc Plugins plasmafusion-tabletEnabled)" = false ]
check "t: Breeze: InputMethod key removed (system default returns)" [ "$(get kwinrc Wayland InputMethod)" = "<absent>" ]
check "t: Breeze: powerfx link moved aside" [ ! -e "$H/.config/$WANTS/plasma-fusion-powerfx.service" ] &&
  check "t: Breeze: saved link is the same link" [ "$(readlink "$H/.local/state/plasma-fusion/gate/saved/plasma-fusion-powerfx.service")" = ../plasma-fusion-powerfx.service ]
check "t: Breeze: garage link moved aside" [ ! -L "$H/.config/$WANTS/plasma-fusion-pen-garage.service" ]
check "t: Breeze: unit files kept" [ -f "$H/.config/systemd/user/plasma-fusion-powerfx.service" ]
check "t: Breeze: status lists the held parts" grep -q '^held=.*tablet inputmethod powerfx pengarage' "$H/.local/state/plasma-fusion/gate/status"
# The user enables the power service again under Breeze: it stays.
mkdir -p "$H/.config/$WANTS"
ln -s ../plasma-fusion-powerfx.service "$H/.config/$WANTS/plasma-fusion-powerfx.service"
gate login
gate login
check "t: powerfx enabled again by the user stays" [ -L "$H/.config/$WANTS/plasma-fusion-powerfx.service" ]
rm -f "$H/.config/$WANTS/plasma-fusion-powerfx.service"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "t: Fusion again: keys back" [ "$(sums)" = "$orig" ]
[ "$(sums)" = "$orig" ] || diff <(echo "$orig") <(sums)
check "t: Fusion again: garage link back" [ "$(readlink "$H/.config/$WANTS/plasma-fusion-pen-garage.service")" = ../plasma-fusion-pen-garage.service ]
check "t: Fusion again: powerfx link back (as a removed key comes back)" [ "$(readlink "$H/.config/$WANTS/plasma-fusion-powerfx.service")" = ../plasma-fusion-powerfx.service ]
check "t: Fusion again: no saved links left" [ -z "$(ls -A "$H/.local/state/plasma-fusion/gate/saved" 2>/dev/null)" ]
check "t: Fusion again: nothing held" [ ! -e "$H/.local/state/plasma-fusion/gate/off" ]
# The user's own input method is never touched.
make_home "$BASE/t3"
kw kwinrc Wayland InputMethod /usr/share/applications/fcitx5-wayland-launcher.desktop
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "t3: another input method stays under Breeze" [ "$(get kwinrc Wayland InputMethod)" = /usr/share/applications/fcitx5-wayland-launcher.desktop ]
# plasma-keyboard written by the policy goes; a removed unit is not linked again.
make_home "$BASE/t4"
kw kwinrc Wayland InputMethod /usr/share/applications/org.kde.plasma.keyboard.desktop
mkdir -p "$H/.config/$WANTS"
printf '[Unit]\n' >"$H/.config/systemd/user/plasma-fusion-powerfx.service"
ln -s ../plasma-fusion-powerfx.service "$H/.config/$WANTS/plasma-fusion-powerfx.service"
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "t4: plasma-keyboard value removed under Breeze" [ "$(get kwinrc Wayland InputMethod)" = "<absent>" ]
rm -f "$H/.config/systemd/user/plasma-fusion-powerfx.service"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "t4: uninstalled unit: link not put back" [ ! -L "$H/.config/$WANTS/plasma-fusion-powerfx.service" ]
check "t4: InputMethod back as the policy left it" [ "$(get kwinrc Wayland InputMethod)" = /usr/share/applications/org.kde.plasma.keyboard.desktop ]
# plasma-keyboard in another system data directory in XDG_DATA_DIRS (the NixOS system profile) is
# the policy's value too.
make_home "$BASE/t4b"
XDGDATA=$BASE/xdg-data:$BASE/nixos-sw/share
kw kwinrc Wayland InputMethod "$BASE/nixos-sw/share/applications/org.kde.plasma.keyboard.desktop"
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "t4b: NixOS plasma-keyboard value removed under Breeze" [ "$(get kwinrc Wayland InputMethod)" = "<absent>" ]
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "t4b: and back" [ "$(get kwinrc Wayland InputMethod)" = "$BASE/nixos-sw/share/applications/org.kde.plasma.keyboard.desktop" ]
XDGDATA=
# The user's own copy of plasma-keyboard (the policy never names it) stays.
make_home "$BASE/t4c"
kw kwinrc Wayland InputMethod "$H/.local/share/applications/org.kde.plasma.keyboard.desktop"
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "t4c: the user's own plasma-keyboard copy stays under Breeze" [ "$(get kwinrc Wayland InputMethod)" = "$H/.local/share/applications/org.kde.plasma.keyboard.desktop" ]
# A record naming another path is ignored (no file outside the wants link is ever moved).
make_home "$BASE/t5"
gate deploy >/dev/null 2>&1
: >"$H/.config/precious"
printf '# x\npowerfx\ttheme\tlink\t../precious\t-\t-\t-\t-\t-\n' >"$H/.local/state/plasma-fusion/gate/off"
gate login
check "t5: hostile link record ignored" [ -f "$H/.config/precious" ]
check "t5: hostile link record dropped" [ ! -e "$H/.local/state/plasma-fusion/gate/off" ]

# ---------- (i) hand-edited files: KConfig reads what the check meant ----------
make_home "$BASE/i"
gate deploy >/dev/null 2>&1
cat >"$H/.config/kwinrc" <<'EOF'
# kept comment
[Plugins]
plasmafusion-snapEnabled = true

[org.kde.kdecoration2]
BorderSizeAuto=false
library=org.plasmafusion.decoration
theme=

[TabBox]
LayoutName[de]=Deutsch
LayoutName=org.plasmafusion.switcher
DesktopMode=0

[Plugins]
plasmafusion-attachEnabled=true
sheetEnabled=true

[Outline]
QmlPath[$e]=kwin/scripts/plasmafusion-snap/contents/outline/outline.qml
EOF
chmod 600 "$H/.config/kwinrc"
orig=$(sums)
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "i: KConfig reads snap off" [ -z "$(kread kwinrc Plugins plasmafusion-snapEnabled)" ]
check "i: KConfig reads attach off, sheet kept" [ "$(kread kwinrc Plugins plasmafusion-attachEnabled)/$(kread kwinrc Plugins sheetEnabled)" = /true ]
check "i: KConfig reads the outline off ([\$e] key)" [ -z "$(kread kwinrc Outline QmlPath)" ]
check "i: KConfig reads KWin's switcher" [ "$(kread kwinrc TabBox LayoutName)" = thumbnail_grid ]
check "i: localised entry and comment kept" bash -c 'grep -qx "LayoutName\[de\]=Deutsch" "$1" && grep -qx "# kept comment" "$1"' _ "$H/.config/kwinrc"
check "i: permissions kept" [ "$(stat -c %a "$H/.config/kwinrc")" = 600 ]
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "i: KConfig reads everything back" [ "$(kread kwinrc Plugins plasmafusion-snapEnabled)/$(kread kwinrc Plugins plasmafusion-attachEnabled)/$(kread kwinrc TabBox LayoutName)/$(kread kwinrc TabBox DesktopMode)" = true/true/org.plasmafusion.switcher/0 ]
check "i: outline back" [ "$(kread kwinrc Outline QmlPath)" = kwin/scripts/plasmafusion-snap/contents/outline/outline.qml ]
check "i: same values as before" [ "$(sums | grep -v 'kdeglobals|')" = "$(echo "$orig" | grep -v 'kdeglobals|')" ]
[ "$(sums | grep -v 'kdeglobals|')" = "$(echo "$orig" | grep -v 'kdeglobals|')" ] || diff <(echo "$orig") <(sums)

# (l) locales: the login runs in the user's locale; in tr_TR and et_EE the range [A-Za-z] misses
# ASCII letters, which once made every record unreadable (safe mode at every login).
for L in tr_TR.UTF-8 et_EE.UTF-8 de_DE.UTF-8; do
  if ! locale -a 2>/dev/null | grep -qix "${L%.UTF-8}.utf8"; then echo "SKIP l: locale $L is not installed"; continue; fi
  make_home "$BASE/l-$L"
  gate deploy >/dev/null 2>&1
  before=$(sums)
  GATE_LANG=$L gate login
  check "l: $L matching login changes nothing" [ "$(sums)" = "$before" ]
  check "l: $L log 'no change'" grep -q 'versions=tested lock=tested; no change' "$H/.local/state/plasma-fusion/gate.log"
  FAKE="kwin=6.8.0" GATE_LANG=$L gate login
  check "l: $L faked version seen" grep -q 'kwin 6.7.5 → 6.8.0' "$H/.local/state/plasma-fusion/gate/notify"
  FAKE=
done

# (m) automatic light/dark with a Plasma Fusion theme as one of the two: LookAndFeelPackage may
# still name the other one when the check runs (startplasma picks later), so the parts stay on.
make_home "$BASE/m"
kw kdeglobals KDE AutomaticLookAndFeel true
kw kdeglobals KDE DefaultLightLookAndFeel org.kde.breeze.desktop
kw kdeglobals KDE DefaultDarkLookAndFeel org.plasmafusion.dark.desktop
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "m: automatic with a Fusion theme: snap stays on" [ "$(get kwinrc Plugins plasmafusion-snapEnabled)" = true ]
check "m: automatic with a Fusion theme: drop-in stays" [ -f "$H/.config/$DROPIN_REL" ]
kw kdeglobals KDE AutomaticLookAndFeel false
gate login
check "m: automatic off: Breeze switches the parts off" [ "$(get kwinrc Plugins plasmafusion-snapEnabled)" = "<absent>" ]

# (w) the in-place writer: KConfig escapes come back byte for byte (awk -v would eat the
# backslash), and a replaced key that is the last line of its group adds no second group header.
make_home "$BASE/w"
gate deploy >/dev/null 2>&1
kw kwinrc Outline QmlPath " /opt/plasmafusion/outline.qml"
line=$(grep '^QmlPath' "$H/.config/kwinrc")
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "w: escaped value back byte for byte ($line)" [ "$(grep '^QmlPath' "$H/.config/kwinrc")" = "$line" ]
make_home "$BASE/w2"
kw plasmafusionrc Decoration ButtonStyle LeftCircles
gate deploy >/dev/null 2>&1
printf '[org.kde.kdecoration2]\nBorderSizeAuto=false\nlibrary=org.plasmafusion.decoration\n\n[Plugins]\nplasmafusion-snapEnabled=true\n' >"$H/.config/kwinrc"
FAKE="kwin=6.8.0" gate login
check "w2: one [org.kde.kdecoration2] group after replacing its last line" [ "$(grep -c '^\[org.kde.kdecoration2\]' "$H/.config/kwinrc")" = 1 ]
check "w2: KConfig reads the -Left Aurorae theme" [ "$(kread kwinrc org.kde.kdecoration2 theme)" = __aurorae__svg__PlasmaFusionDark-Left ]

# ---------- (p) the Global Theme names the compiled decoration, but the plugin is missing ----------
# (LAYOUT-1: both themes' defaults name org.plasmafusion.decoration.) KWin would fall back to its
# built-in default; the check chooses the matching Aurorae theme without a notification, keeps it
# while the plugin is missing and gives the compiled one back once it is installed again.
make_home "$BASE/p"
gate deploy >/dev/null 2>&1
kw kwinrc org.kde.kdecoration2 library --delete
kw kwinrc org.kde.kdecoration2 theme --delete
kwd kwinrc org.kde.kdecoration2 library org.plasmafusion.decoration
kwd kwinrc org.kde.kdecoration2 theme ""
mv "$PLUGINS/org.kde.kdecoration3/org.plasmafusion.decoration.so" "$BASE/p-plugin.so"
gate login >"$BASE/p.login1.log" 2>&1
check "p: plugin missing: Aurorae title bars" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
check "p: plugin missing: the matching theme" [ "$(keff kwinrc org.kde.kdecoration2 theme)" = __aurorae__svg__PlasmaFusionDark ]
check "p: plugin missing: no notification" [ ! -e "$H/.local/state/plasma-fusion/gate/notify" ]
mid=$(sums)
gate login >"$BASE/p.login2.log" 2>&1
check "p: still missing: nothing changes" [ "$(sums)" = "$mid" ]
check "p: still missing: the record stays" grep -q '^decoration' "$H/.local/state/plasma-fusion/gate/off"
mv "$BASE/p-plugin.so" "$PLUGINS/org.kde.kdecoration3/org.plasmafusion.decoration.so"
gate login >"$BASE/p.login3.log" 2>&1
check "p: plugin back: the compiled decoration again" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
check "p: plugin back: no user decoration keys left" [ "$(get kwinrc org.kde.kdecoration2 library)" = "<absent>" ]
check "p: plugin back: the record is gone" [ -z "$(grep '^decoration' "$H/.local/state/plasma-fusion/gate/off" 2>/dev/null)" ]

# ---------- (e) robustness ----------
make_home "$BASE/e"
gate deploy >/dev/null 2>&1
S=$H/.local/state/plasma-fusion/gate
printf 'garbage\x00\x01\n[[[\npkg $(touch %s/pwned)=1\n' "$BASE" >"$S/tested"
gate login
check "e: corrupt record: exit 0" [ $? = 0 ]
check "e: corrupt record: no command run from it" [ ! -e "$BASE/pwned" ]
check "e: corrupt record: falls back (drop-in aside)" [ ! -e "$H/.config/$DROPIN_REL" ]
check "e: corrupt record: notification says unreadable" grep -q 'its record is unreadable' "$S/notify"
make_home "$BASE/e2"
gate login
check "e2: missing record: exit 0" [ $? = 0 ]
check "e2: missing record: falls back" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
make_home "$BASE/e3"
gate deploy >/dev/null 2>&1
S=$H/.local/state/plasma-fusion/gate
printf 'lockscreen\tupdate\n\x01\x02 junk\n' >"$S/off"
printf 'junk' >"$S/cache"
before=$(sums)
gate login
check "e3: corrupt records and cache: exit 0" [ $? = 0 ]
check "e3: corrupt records and cache: no config change" [ "$(sums)" = "$before" ]
check "e3: unreadable record lines dropped" [ ! -e "$S/off" ]
: >"$BASE/rpm-hang"
rm -f "$S/cache"
t=${EPOCHREALTIME/[.,]/}
gate login
rc=$?
t=$(((${EPOCHREALTIME/[.,]/} - t) / 1000))
rm -f "$BASE/rpm-hang"
check "e3: hanging rpm: exit 0 ($rc)" [ "$rc" = 0 ]
check "e3: hanging rpm: bounded (${t} ms < 4500)" [ "$t" -lt 4500 ]
check "e3: hanging rpm: falls back" [ ! -e "$H/.config/$DROPIN_REL" ]
make_home "$BASE/e4"
chmod 000 "$H/.config/kwinrc"
gate login
check "e4: unreadable kwinrc: exit 0" [ $? = 0 ]
chmod 644 "$H/.config/kwinrc"
H=$BASE/e5
mkdir -p "$H"
gate login
check "e5: empty HOME: exit 0" [ $? = 0 ]
check "e5: empty HOME: no config written" [ ! -e "$H/.config" ]
env -i PATH=/usr/bin:/bin bash "$ENGINE" login
check "e6: no HOME at all: exit 0" [ $? = 0 ]

# ---------- (g) "My previous desktop": what previous-theme.py reads from other programs' files ----------
mkdir -p "$BASE/g"
check "g: previous-theme.py reads KConfig text, Global Theme defaults and metadata.json (previous_theme_test.py)" \
  env -i PATH=/usr/bin:/bin HOME="$BASE/g" TMPDIR="$BASE/g" python3 "$HERE/previous_theme_test.py" "$HERE/../previous-theme.py"

# ---------- (v) package databases: pacman, dpkg, Nix, none ----------
# Each from a fake tool and a database below its own ROOT; rpm is not installed (RPM empty, not in
# SYSBIN). A transaction changes what the stamp reads: the pacman directory's time, a new dpkg
# status file, a new Nix system profile.
FB=$BASE/fake
mkdir -p "$FB/pacman" "$FB/dpkg" "$FB/rpm-empty"
cat >"$FB/pacman/pacman" <<'EOF'
#!/bin/bash
# pacman -Q NAME...: "name version" lines from ./versions; exit 1 when one is missing.
d=$(dirname "$0")
echo "$*" >>"$d/calls"
[ -f "$d/hang" ] && sleep 30
[ "$1" = -Q ] || exit 2
shift
rc=0
for p in "$@"; do
  line=$(grep -m1 "^$p " "$d/versions")
  if [ "$p" = kwin ] && [ -z "$line" ]; then line=$(grep -m1 '^kwin-fusion ' "$d/versions"); fi
  if [ -n "$line" ]; then echo "$line"; else echo "error: package '$p' was not found" >&2; rc=1; fi
done
exit $rc
EOF
cat >"$FB/dpkg/dpkg-query" <<'EOF'
#!/bin/bash
# dpkg-query -W -f FORMAT: ./lines, for the state and source format the check asks for.
d=$(dirname "$0")
echo "$*" >>"$d/calls"
[ "$1" = -W ] && [ "$2" = -f ] && [ "$3" = '${db:Status-Status} ${source:Package}=${source:Version}\n' ] || exit 2
cat "$d/lines" || exit 1
if [ -f "$PF_GATE_ROOT/scan-fails" ]; then exit 2; fi
EOF
cat >"$FB/nix-store" <<'EOF'
#!/bin/bash
# nix-store --query --requisites PROFILE: the closure listed in the profile's store path.
echo "$*" >>"$PF_GATE_ROOT/nix-calls"
[ "$1" = --query ] && [ "$2" = --requisites ] || exit 2
sp=$(readlink -f "$3") || exit 1
cat "$sp/closure" || exit 1
if [ -f "$PF_GATE_ROOT/scan-fails" ]; then exit 2; fi
EOF
chmod +x "$FB/pacman/pacman" "$FB/dpkg/dpkg-query" "$FB/nix-store"
cp "$BASE/fake-rpm" "$FB/rpm-empty/rpm" && : >"$FB/rpm-empty/versions"
pacman_versions() { # KWIN-VERSION
  printf '%s\n' 'plasma-workspace 6.7.5-1' 'plasma-desktop 6.7.5-1' "kwin 1:$1-2" 'kscreenlocker 6.7.5-1' \
    'libplasma 6.7.5-1' 'kdecoration 6.7.5-1' 'qt6-base 6.11.2-3' 'qt6-declarative 6.11.2-1' >"$FB/pacman/versions"
}
DPKG_SEQ=0
dpkg_status() { # KWIN-VERSION: what dpkg-query reports, and a new status file (a dpkg run)
  DPKG_SEQ=$((DPKG_SEQ + 1))
  printf '%s\n' 'installed bash=5.3-1' 'installed plasma-workspace=4:6.7.4-2' 'installed plasma-workspace=4:6.7.4-2' \
    'installed plasma-desktop=4:6.7.4-1' "installed kwin=4:$1-2" 'config-files kwin=4:6.3.6-1' \
    'installed kscreenlocker=6.7.4-1' 'installed libplasma=6.7.4-2' 'installed kdecoration=4:6.7.4-1' \
    'installed qt6-base=6.11.2+dfsg-5' 'installed qt6-declarative=6.11.2+dfsg-3' 'not-installed kwin-x11=' >"$FB/dpkg/lines"
  mkdir -p "$ROOT/var/lib/dpkg"
  # Advance mtime on every simulated transaction: rapid same-second rewrites can reuse the unlinked
  # inode at the same size and collide on db_stamp's %i:%s:%Y check.
  printf '%s %d\n' "$1" "$DPKG_SEQ" >"$ROOT/var/lib/dpkg/status.new" &&
    touch -d "@$((EPOCHSECONDS + DPKG_SEQ))" "$ROOT/var/lib/dpkg/status.new" &&
    mv -f "$ROOT/var/lib/dpkg/status.new" "$ROOT/var/lib/dpkg/status"
}
nix_system() { # N PLASMA-VERSION [QT-STORE-NAME...]: system profile N, current, with that Plasma
  # and Qt 6.11.2 (or the Qt store names given, in that order) in its closure
  local sp n qt=(qtbase-6.11.2 qtdeclarative-6.11.2)
  [ $# -le 2 ] || qt=("${@:3}")
  sp=$ROOT/nix/store/$(printf '%032d' "$1")-system-path
  mkdir -p "$sp/bin" "$ROOT/run" "$ROOT/nix/store/$(printf '%032d' "$1")-nixos-system"
  cp "$FB/nix-store" "$sp/bin/nix-store"
  for n in glibc-2.42-47 "kwin-$2" "kwin-$2-dev" kwin-x11-6.5.0 "plasma-workspace-$2" "plasma-desktop-$2" \
    "kscreenlocker-$2" "libplasma-$2" "kdecoration-$2" "${qt[@]}" source system-path; do
    echo "/nix/store/$(printf '%s' "$n" | sha256sum | cut -c1-32)-$n"
  done >"$sp/closure"
  ln -sfn "$sp" "$ROOT/nix/store/$(printf '%032d' "$1")-nixos-system/sw"
  ln -sfn "$ROOT/nix/store/$(printf '%032d' "$1")-nixos-system" "$ROOT/run/current-system"
}

# ---------- (r) admission and recovery after failed operations ----------
# Both scans can print a matching KWin before failing to report the rest of the set.
for db in dpkg nix; do
  make_home "$BASE/r1-$db"
  S=$H/.local/state/plasma-fusion/gate
  RPM='' ROOT=$BASE/root-r1-$db
  old_list='plasma-workspace plasma-desktop kwin kscreenlocker libplasma kdecoration'
  if [ "$db" = dpkg ]; then
    FAKEBIN=$FB/dpkg
    dpkg_status 6.7.5
    decoration_build 6.7.4
    old_list+=' qt6-base qt6-declarative dpkg'
  else
    FAKEBIN=''
    nix_system 1 6.7.5
    old_list+=' qtbase qtdeclarative nix'
  fi
  : >"$ROOT/scan-fails"
  gate deploy >"$H/failed-deploy" 2>&1
  check "r1: $db failed scan rejects deploy" [ $? != 0 ]
  check "r1: $db failed scan is not tested" [ ! -e "$S/tested" ]
  check "r1: $db failed scan is not cached" [ ! -e "$S/cache" ]
  check "r1: $db failed scan refuses a load" navigation_version ''
  rm "$ROOT/scan-fails"
  gate deploy >/dev/null 2>&1
  check "r1: $db complete scan admits navigation" navigation_version 6.7.5
  sed -i "s/^list=.*/list=$old_list/" "$S/cache"
  : >"$ROOT/scan-fails"
  check "r1: $db pre-fix cache cannot authorize a load" navigation_version ''
  gate login
  check "r1: $db failed refresh holds navigation" \
    [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
  rm "$ROOT/scan-fails"
  gate login
  check "r1: $db complete refresh retries the hold" \
    [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
done
for db in rpm pacman; do
  make_home "$BASE/r1-$db"
  S=$H/.local/state/plasma-fusion/gate
  ROOT=$BASE/root-r1-$db
  if [ "$db" = rpm ]; then
    FAKEBIN='' RPM=$H/rpm
    cp "$BASE/fake-rpm" "$RPM"
    sed '/^kdecoration=/d' "$BASE/versions" >"$H/versions"
  else
    FAKEBIN=$FB/pacman RPM=''
    mkdir -p "$ROOT/var/lib/pacman/local/kwin-6.7.5-2"
    pacman_versions 6.7.5
    sed -i '/^kdecoration /d' "$FB/pacman/versions"
  fi
  gate deploy >"$H/deploy" 2>&1
  check "r1: $db missing named package still permits deploy" [ $? = 0 ]
  check "r1: $db missing named package recorded" grep -qxF 'pkg kdecoration=absent' "$S/tested"
  check "r1: $db still reports the installed KWin" navigation_version 6.7.5
done
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root

# A root container can still read a mode-000 file. Give it an unresolvable symlink instead.
block_read() {
  chmod 000 "$1" || exit 1
  if [ -r "$1" ]; then
    mv "$1" "$1.original" && ln -s "${1##*/}" "$1" || exit 1
  fi
}
unblock_read() {
  if [ -e "$1.original" ]; then
    check "r2: the unreadable path was not replaced" [ -L "$1" ]
    mv -fT "$1.original" "$1" || exit 1
  fi
  chmod 600 "$1" || exit 1
}
make_home "$BASE/r2"
S=$H/.local/state/plasma-fusion/gate
navigation_build 6.7.4
gate deploy >/dev/null 2>&1
cp "$S/off" "$H/original"
navigation_build 6.7.5
block_read "$H/.config/kwinrc"
gate login >"$H/unreadable-login" 2>&1
check "r2: unreadable kwinrc cannot break login" [ $? = 0 ]
check "r2: unreadable kwinrc keeps the saved key" cmp -s "$H/original" "$S/off"
gate deploy >"$H/unreadable-deploy" 2>&1
check "r2: unreadable kwinrc fails deploy" [ $? != 0 ]
unblock_read "$H/.config/kwinrc"
FAKEBIN=$BASE/bad-reader
mkdir "$FAKEBIN"
cat >"$FAKEBIN/awk" <<'EOF'
#!/bin/bash
if [[ $2 == want=* ]]; then
  printf 'u|kdeglobals\tKDE|LookAndFeelPackage\t=org.plasmafusion.dark.desktop\n'
  exit 2
fi
exec /usr/bin/awk "$@"
EOF
chmod +x "$FAKEBIN/awk"
gate deploy >"$H/partial-read" 2>&1
check "r2: partial config reader output fails deploy" [ $? != 0 ]
check "r2: failed config reader retains the saved key" cmp -s "$H/original" "$S/off"
FAKEBIN=''
gate login
check "r2: readable kwinrc retries the original choice" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]

make_home "$BASE/r2-off"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
mv "$H/.local/share/plasma/plasmoids/org.plasmafusion.desktop" "$H/desktop"
gate login
cp "$S/off" "$H/original"
block_read "$S/off"
navigation_build 6.7.4
gate deploy >"$H/unreadable-journal" 2>&1
check "r2: unreadable journal fails deploy" [ $? != 0 ]
gate login >"$H/unreadable-login" 2>&1
check "r2: unreadable journal cannot break login" [ $? = 0 ]
unblock_read "$S/off"
check "r2: a new hold cannot replace the unreadable journal" cmp -s "$H/original" "$S/off"
check "r2: no write without a readable journal" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
gate login
check "r2: the old and new holds coexist on retry" grep -qxF 'held=navigation desktop' "$S/status"

make_home "$BASE/r3"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
FAKE="qt6-qtbase=6.12.0"
gate login
FAKE=''
mkdir "$H/.config/$APPLETSRC.pf-gate.tmp"
gate deploy >"$H/partial" 2>&1
check "r3: partial restore fails deploy" [ $? != 0 ]
check "r3: navigation actually came back" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
check "r3: only the failed desktop write remains" grep -qxF 'held=desktop' "$S/status"
check "r3: navigation was retired independently" not grep -q '^navigation' "$S/off"
kw kwinrc Plugins plasmafusion_navigationEnabled false
rmdir "$H/.config/$APPLETSRC.pf-gate.tmp"
gate login
check "r3: retry respects the later user disable" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "r3: desktop retry cleared its record" [ ! -e "$S/off" ]

make_home "$BASE/r3-files"
S=$H/.local/state/plasma-fusion/gate
wants=$H/.config/systemd/user/graphical-session.target.wants
unit=plasma-fusion-powerfx.service
mkdir -p "$wants"
printf '[Unit]\n' >"$H/.config/systemd/user/$unit"
ln -s "../$unit" "$wants/$unit"
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
mkdir -p "$H/.config/$DROPIN_REL.tmp"
: >"$wants"
check "r3: link destination really is blocked" [ -f "$wants" ]
gate login >"$H/blocked-files" 2>&1
check "r3: failed file restores cannot break login" [ $? = 0 ]
check "r3: failed drop-in and link keep their holds" \
  grep -qxF 'held=lockscreen powerfx' "$S/status"
check "r3: failed drop-in retains the saved file" [ -f "$S/saved/${DROPIN_REL##*/}" ]
check "r3: failed link retains the saved link" [ -L "$S/saved/$unit" ]
[ ! -d "$H/.config/$DROPIN_REL.tmp" ] || rmdir "$H/.config/$DROPIN_REL.tmp"
rm "$wants"
gate login
check "r3: drop-in restored on retry" [ -f "$H/.config/$DROPIN_REL" ]
check "r3: link restored on retry" [ "$(readlink "$wants/$unit")" = "../$unit" ]
check "r3: restored files retire their holds" [ ! -e "$S/off" ]

make_home "$BASE/r4"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
share=$H/.local/share
mkdir -p "$share/kwin/effects/plasmafusion_navigation" "$share/plasma-fusion/built-against"
cp "$NAV_EFFECT" "$share/kwin/effects/plasmafusion_navigation/metadata.json"
cp "$NAV_RECORD" "$share/plasma-fusion/built-against/navigation"
ln -s "$share" "$H/alias"
for XDGDATA in "$share" "$H/alias" "$share/./"; do
  check "r4: user evidence in XDG_DATA_DIRS rejected: $XDGDATA" navigation_version ''
done
XDGDATA=relative
ln -s "$BASE/xdg-data" "$H/relative"
relative_version() (cd "$H" && navigation_version '')
check "r4: relative system path rejected" relative_version
XDGDATA=$H/alias
gate login
check "r4: user effect still detected without system evidence" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
navigation_build 6.7.4
XDGDATA=$share:$BASE/xdg-data
check "r4: user record cannot mask a stale system build" navigation_version ''
navigation_build 6.7.5
check "r4: user entry ignored beside the matching system record" navigation_version 6.7.5
rm "$share/kwin/effects/plasmafusion_navigation/metadata.json"
mv "$NAV_EFFECT" "$H/metadata"
mkdir -p "$H/local/kwin/effects/plasmafusion_navigation"
cp "$H/metadata" "$H/local/kwin/effects/plasmafusion_navigation/metadata.json"
XDGDATA=local:$BASE/xdg-data
check "r4: a relative entry cannot supply the effect either" relative_version
mv "$H/metadata" "$NAV_EFFECT"
XDGDATA=''

make_home "$BASE/r5"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
navigation_build 6.7.4
mkdir "$S/notify.tmp"
gate login >"$H/blocked-notice" 2>&1
check "r5: failed queue publication cannot break login" [ $? = 0 ]
check "r5: failed queue leaves no fingerprint" [ ! -e "$S/notified" ]
rmdir "$S/notify.tmp"
gate deploy >/dev/null 2>&1
gate login
check "r5: undelivered notice is retried after deploy" grep -sqF '6.7.4' "$S/notify"
rm -f "$S/notify"
gate login
check "r5: delivered notice is not repeated" [ ! -e "$S/notify" ]

# KWin checks for a present key and then reads a KConfig bool, not a literal "true".
make_home "$BASE/r8"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
for value in 1 yes on True TRUE unexpected ''; do
  kw kwinrc Plugins plasmafusion_navigationEnabled "$value"
  navigation_build 6.7.4
  gate login
  check "r8: enabled '$value' cannot bypass the KWin check" \
    [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
  navigation_build 6.7.5
  gate login
  check "r8: restore the spelling '$value'" \
    [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = "$value" ]
done
navigation_build 6.7.4
for value in 0 no Off FALSE fAlSe NO --delete; do
  kw kwinrc Plugins plasmafusion_navigationEnabled "$value"
  before=$(sums)
  gate login
  check "r8: disabled or missing '$value' stays untouched" [ "$(sums)" = "$before" ]
  check "r8: disabled or missing '$value' is not held" [ ! -e "$S/off" ]
done
kwd kwinrc Plugins plasmafusion_navigationEnabled YES
kw kwinrc Plugins plasmafusion_navigationEnabled off
gate login
check "r8: explicit off masks an inherited YES" [ ! -e "$S/off" ]
kw kwinrc Plugins plasmafusion_navigationEnabled --delete
gate deploy >/dev/null 2>&1
check "r8: deploy holds an inherited YES" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
navigation_build 6.7.5
gate login
check "r8: return control to the inherited setting" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = '<absent>' ]

# An unrelated read error cannot authorize a stale effect or clear other pending choices.
make_home "$BASE/r6"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
mv "$H/.local/share/plasma/plasmoids/org.plasmafusion.desktop" "$H/desktop"
gate login
mv "$H/desktop" "$H/.local/share/plasma/plasmoids/org.plasmafusion.desktop"
cp "$S/off" "$H/saved"
cp "$H/.config/$APPLETSRC" "$H/layout"
navigation_build 6.7.4
block_read "$H/.config/$APPLETSRC"
n=$(wc -l <"$BASE/rpm-calls")
check "r6: the selector needs only the Fusion theme" gate theme
block_read "$H/.config/kdeglobals"
check "r6: no theme verdict without kdeglobals" not gate theme
unblock_read "$H/.config/kdeglobals"
gate check >"$H/check" 2>&1
check "r6: check with unreadable layout does not change the journal" cmp -s "$H/saved" "$S/off"
check "r6: check with unreadable layout does not write the key" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
gate login
check "r6: unreadable layout cannot break login" [ $? = 0 ]
check "r6: unreadable layout cannot leave stale navigation on" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "r6: the new hold saves the original choice" \
  grep -q $'^navigation\tupdate\tkey\tkwinrc\tPlugins\tplasmafusion_navigationEnabled\t=true\t=false' \
    "$S/off"
check "r6: cached login needs no package query" [ "$(wc -l <"$BASE/rpm-calls")" = "$n" ]
check "r6: desktop record unchanged" cmp -s "$H/saved" <(grep -v '^navigation' "$S/off")
check "r6: partial login queues rebuild advice" \
  grep -sqF 'rebuild plasma-fusion-navigation for KWin 6.7.5' "$S/notify"
rm -f "$S/notify"
gate login
check "r6: the same partial login does not repeat advice" [ ! -e "$S/notify" ]
navigation_build 6.7.3
mkdir "$S/notify.tmp"
gate login >"$H/blocked-notice" 2>&1
rmdir "$S/notify.tmp"
gate login
check "r6: retry a failed notice even when the key is already off" \
  grep -sqF 'built for KWin 6.7.3' "$S/notify"
navigation_build 6.7.5
gate login
check "r6: no restore until the whole configuration is readable" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
unblock_read "$H/.config/$APPLETSRC"
check "r6: layout untouched" cmp -s "$H/layout" "$H/.config/$APPLETSRC"
gate login
check "r6: complete read retries both restores" [ ! -e "$S/off" ]
check "r6: navigation restored" [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]

make_home "$BASE/r6-link"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
mv "$H/.config/plasmafusionrc" "$H/saved"
ln -s missing "$H/.config/plasmafusionrc"
navigation_build 6.7.4
rm "$S/cache"
n=$(wc -l <"$BASE/rpm-calls")
gate login
check "r6: dangling plasmafusionrc cannot bypass navigation protection" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "r6: uncached login queries once" [ "$(wc -l <"$BASE/rpm-calls")" = "$((n + 1))" ]
navigation_build 6.7.5
gate deploy >"$H/deploy" 2>&1
check "r6: incomplete configuration still fails deploy" [ $? != 0 ]
check "r6: failed deploy cannot restore the effect" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "r6: the dangling link survives" [ "$(readlink "$H/.config/plasmafusionrc")" = missing ]
mv -fT "$H/saved" "$H/.config/plasmafusionrc"
gate login
check "r6: complete read releases the hold" [ ! -e "$S/off" ]
kw kdeglobals KDE widgetStyle PlasmaFusion
mkdir -p "$PLUGINS/styles"
: >"$PLUGINS/styles/plasmafusionstyle.so"
printf 'kf=6.31.0\nqt=6.11.2\n' >"${NAV_RECORD%/*}/style"
export PF_GATE_KF_VERSION=6.31.0
block_read "$H/.config/$APPLETSRC"
gate login
check "r6: unrelated failure alone leaves a matching effect enabled" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
FAKE="qt6-qtbase=6.12.0"
gate login
check "r6: the general version check still applies to navigation" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "r6: hold every readable version-bound part" \
  grep -sqxF 'held=lockscreen decoration style navigation' "$S/status"
check "r6: switch to the stock lock screen despite layout failure" [ ! -e "$H/.config/$DROPIN_REL" ]
check "r6: the lock-screen drop-in was saved" [ -f "$S/saved/${DROPIN_REL##*/}" ]
check "r6: use Aurorae despite layout failure" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
check "r6: use Breeze despite layout failure" [ "$(get kdeglobals KDE widgetStyle)" = Breeze ]
FAKE=''
cp "$S/off" "$H/all-holds"
gate login
check "r6: a partial read cannot retire holds after a rollback" cmp -s "$S/off" "$H/all-holds"
check "r6: do not restore the drop-in until a complete read" [ ! -e "$H/.config/$DROPIN_REL" ]
unblock_read "$H/.config/$APPLETSRC"
gate login
check "r6: complete read restores all four parts" [ ! -e "$S/off" ]
check "r6: complete read restores the style" [ "$(get kdeglobals KDE widgetStyle)" = PlasmaFusion ]
unset PF_GATE_KF_VERSION
rm "$PLUGINS/styles/plasmafusionstyle.so" "${NAV_RECORD%/*}/style"

make_home "$BASE/r6-lower"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
block_read "$H/.config/kdedefaults/kwinrc"
navigation_build 6.7.4
gate login
check "r6: broken lower layer cannot conceal an explicit enable" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
navigation_build 6.7.5
gate login
check "r6: lower-layer failure cannot discard the hold" grep -sq '^navigation' "$S/off"
unblock_read "$H/.config/kdedefaults/kwinrc"
gate login
check "r6: recovery restores the explicit value" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
kw kwinrc Plugins plasmafusion_navigationEnabled --delete
printf '[Plugins]\nplasmafusion_navigationEnabled=true\n' >"$BASE/xdg-config/kwinrc"
block_read "$H/.config/kdedefaults/kwinrc"
navigation_build 6.7.4
gate login
check "r6: never look through an unknown layer for a lower enable" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = '<absent>' ]
unblock_read "$H/.config/kdedefaults/kwinrc"
rm "$BASE/xdg-config/kwinrc"

kw kwinrc Plugins plasmafusion_navigationEnabled yes
block_read "$H/.config/kdedefaults/kwinrc"
gate login
check "r6: no fallback advice until all navigation layers can be checked" [ ! -e "$S/notify" ]
unblock_read "$H/.config/kdedefaults/kwinrc"
gate login
check "r6: verify the earlier write once all layers are readable" \
  grep -qxF 'held=navigation' "$S/status"
check "r6: delayed verification releases the advice" grep -sqF 'rebuild' "$S/notify"

make_home "$BASE/r6-deploy"
gate deploy >/dev/null 2>&1
block_read "$H/.config/$APPLETSRC"
navigation_build 6.7.4
n=$(wc -l <"$BASE/rpm-calls")
gate deploy >"$H/failed-deploy" 2>&1
check "r6: fallback cannot turn an incomplete deploy into a success" [ $? != 0 ]
check "r6: deploy itself can hold a stale effect" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "r6: deploy reuses its existing package query" \
  [ "$(wc -l <"$BASE/rpm-calls")" = "$((n + 1))" ]
gate login
check "r6: advise after a protective deploy when the layout is still unavailable" \
  grep -sqF 'rebuild plasma-fusion-navigation' "$H/.local/state/plasma-fusion/gate/notify"
unblock_read "$H/.config/$APPLETSRC"

# A new decoration fallback republishes status while navigation is already held.
make_home "$BASE/r6-status"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
navigation_build 6.7.4
gate login
check "r6: stale navigation alone is held" grep -qxF 'held=navigation' "$S/status"
check "r6: stale build starts changed" grep -qxF 'versions=changed' "$S/status"
block_read "$H/.config/$APPLETSRC"
deco=$PLUGINS/org.kde.kdecoration3/org.plasmafusion.decoration.so
mv "$deco" "$H/decoration.so"
gate login
check "r6: partial read publishes both holds" grep -qxF 'held=decoration navigation' "$S/status"
check "r6: held build mismatch still counts as changed" grep -qxF 'versions=changed' "$S/status"
navigation_build 6.7.5
gate login
check "r6: matching rebuild cannot restore during a partial read" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
unblock_read "$H/.config/$APPLETSRC"
gate login
check "r6: complete read restores matching navigation" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
check "r6: only the missing decoration remains held" grep -qxF 'held=decoration' "$S/status"
check "r6: the matching rebuild is tested" grep -qxF 'versions=tested' "$S/status"
mv "$H/decoration.so" "$deco"
gate login
check "r6: both holds clear after recovery" grep -qxF 'held=' "$S/status"

make_home "$BASE/r6-mixed"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
block_read "$H/.config/$APPLETSRC"
navigation_build 6.7.4
shell_dir=$H/.local/share/plasma/shells/org.plasmafusion.lockshell
echo "// changed" >>"$shell_dir/contents/lockscreen/LockScreen.qml"
gate login
check "r6: partial login announces the independent lock-screen change" \
  grep -sqF "Plasma's own lock screen" "$S/notify"
check "r6: the same notice gives the navigation advice" grep -sqF 'rebuild' "$S/notify"
rm -f "$S/notify"
gate login
check "r6: earlier lock-screen hold still counts for deduplication" [ ! -e "$S/notify" ]
unblock_read "$H/.config/$APPLETSRC"

# Two independent three-second timeouts used to exhaust the stub's four seconds before
# any key was written. The second probe ignores TERM, as a wedged package tool might.
make_home "$BASE/r9"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
rm "$S/cache"
kw kdeglobals KDE widgetStyle PlasmaFusion
: >"$PLUGINS/styles/plasmafusionstyle.so"
printf 'kf=6.31.0\nqt=6.11.2\n' >"${NAV_RECORD%/*}/style"
navigation_build 6.7.4
cat >"$BASE/slow-rpm" <<'EOF'
#!/bin/bash
if [ "${!#}" = kf6-kconfig ]; then
  echo style >>"$HOME/probes"
  trap '' TERM
  exec sleep 4
fi
echo packages >>"$HOME/probes"
sleep 2
exec "${0%/*}/fake-rpm" "$@"
EOF
chmod +x "$BASE/slow-rpm" || exit 1
RPM=$BASE/slow-rpm
outer_timeout=(timeout -k 1 4)
gate login >"$H/login" 2>&1
check "r9: slow sequential probes finish inside the login stub" [ $? = 0 ]
outer_timeout=()
RPM=$BASE/fake-rpm
check "r9: one package and one style probe" [ "$(paste -sd ' ' "$H/probes")" = 'packages style' ]
check "r9: stale navigation actually disabled before the deadline" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "r9: uncertain style falls back to Breeze" [ "$(get kdeglobals KDE widgetStyle)" = Breeze ]
check "r9: both holds published" grep -sqxF 'held=style navigation' "$S/status"
rm "$PLUGINS/styles/plasmafusionstyle.so" "${NAV_RECORD%/*}/style"

# The manager must see a successful drop-in restore even when its sibling fails.
make_home "$BASE/r7"
S=$H/.local/state/plasma-fusion/gate
FAKEBIN=$H/bin
mkdir "$FAKEBIN"
cat >"$FAKEBIN/systemctl" <<'EOF'
#!/bin/bash
echo "$*" >>"$HOME/systemctl-calls"
[ -f "$HOME/.local/state/plasma-fusion/gate/reload-pending" ] || : >"$HOME/no-marker"
[ ! -e "$HOME/reject-reload" ]
EOF
chmod +x "$FAKEBIN/systemctl" || exit 1
gate deploy >/dev/null 2>&1
FAKE="qt6-qtbase=6.12.0"
gate login
FAKE=''
service=$H/.local/share/dbus-1/services/org.kde.LogoutPrompt.service
mkdir -p "$service.tmp"
gate deploy --dry-run >"$H/dry" 2>&1
check "r7: neither login nor dry deploy reloads the manager" [ ! -e "$H/systemctl-calls" ]
gate deploy >"$H/partial" 2>&1
check "r7: failed logout-service restore still fails deploy" [ $? != 0 ]
check "r7: drop-in restored" [ -f "$H/.config/$DROPIN_REL" ]
check "r7: logout service still held" grep -q '^lockscreen' "$S/off"
check "r7: the restored drop-in is not reported as off" grep -qxF 'pending=lockscreen' "$S/status"
check "r7: partial restore reloads the manager" \
  grep -sqxF -- '--user daemon-reload' "$H/systemctl-calls"
rmdir "$service.tmp"
gate deploy >"$H/retry" 2>&1
check "r7: retry restores the logout service" [ -f "$service" ]
check "r7: retry clears the hold" [ ! -e "$S/off" ]
FAKE="qt6-qtbase=6.12.0"
gate login
FAKE=''
gate login
check "r7: no extra reload on service retry or login restore" \
  [ "$(cat "$H/systemctl-calls" 2>/dev/null)" = '--user daemon-reload' ]

FAKE="qt6-qtbase=6.12.0" gate login
mkdir -p "$service.tmp"
: >"$H/reject-reload"
gate deploy >"$H/failed-reload" 2>&1
check "r7: service and manager failures fail deploy" [ $? != 0 ]
check "r7: the manager rejected the second reload" [ "$(wc -l <"$H/systemctl-calls")" = 2 ]
printf '# keep this edit\n' >>"$H/.config/$DROPIN_REL"
rmdir "$service.tmp"
gate deploy --dry-run >"$H/dry" 2>&1
check "r7: dry deploy does not retry a reload" [ "$(wc -l <"$H/systemctl-calls")" = 2 ]
gate deploy >"$H/rejected-again" 2>&1
check "r7: deployment stays unsuccessful while reload fails" [ $? != 0 ]
check "r7: service restored despite a second reload failure" [ -f "$service" ]
check "r7: service-only retry still requests the reload" [ "$(wc -l <"$H/systemctl-calls")" = 3 ]
gate login
check "r7: login leaves the manager alone" [ "$(wc -l <"$H/systemctl-calls")" = 3 ]
rm "$H/reject-reload"
gate deploy >"$H/accepted" 2>&1
check "r7: deploy retries until accepted" [ "$(wc -l <"$H/systemctl-calls")" = 4 ]
gate deploy >"$H/settled" 2>&1
check "r7: accepted reload retires the request" [ "$(wc -l <"$H/systemctl-calls")" = 4 ]
check "r7: reload retry did not reinstall the drop-in" \
  grep -qxF '# keep this edit' "$H/.config/$DROPIN_REL"
check "r7: reload request exists before calling the manager" [ ! -e "$H/no-marker" ]

FAKE="qt6-qtbase=6.12.0" gate login
mkdir "$S/reload-pending"
: >"$H/reject-reload"
gate deploy >"$H/blocked-marker" 2>&1
check "r7: a blocked reload request fails deploy" [ $? != 0 ]
check "r7: keep the journal when the marker cannot be saved" grep -sq '^lockscreen' "$S/off"
check "r7: keep the saved drop-in until a retry is possible" [ -f "$S/saved/${DROPIN_REL##*/}" ]
check "r7: defer installing the drop-in without a reload request" [ ! -e "$H/.config/$DROPIN_REL" ]
rmdir "$S/reload-pending"
gate deploy >"$H/rejected-reload" 2>&1
check "r7: restored drop-in still needs an accepted reload" [ $? != 0 ]
check "r7: retry is durable after the restore" [ -f "$S/reload-pending" ]
printf '# latest edit\n' >>"$H/.config/$DROPIN_REL"
rm "$H/reject-reload"
gate deploy >"$H/recovered" 2>&1
check "r7: the manager saw both attempts" [ "$(wc -l <"$H/systemctl-calls")" = 6 ]
check "r7: an accepted retry clears the request" [ ! -e "$S/reload-pending" ]
check "r7: reload alone keeps the edited drop-in" grep -qxF '# latest edit' "$H/.config/$DROPIN_REL"
FAKEBIN=''

# Fail removal after the save, even when the test runs as root in a container.
make_home "$BASE/r10"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
saved=$S/saved/${DROPIN_REL##*/}
mkdir -p "$S/saved"
echo unrelated >"$saved.tmp"
block_read "$H/.config/$APPLETSRC"
FAKEBIN=$H/bin
mkdir "$FAKEBIN"
cat >"$FAKEBIN/rm" <<'EOF'
#!/bin/bash
[[ ${!#} != */plasma-fusion-lockscreen.conf ]] || exit 1
exec /bin/rm "$@"
EOF
chmod +x "$FAKEBIN/rm" || exit 1
FAKE=kwin=6.7.6
gate deploy >"$H/partial" 2>&1
check "r10: protective deploy fails" [ $? != 0 ]
check "r10: the original drop-in remains active and saved" \
  cmp -s "$H/.config/$DROPIN_REL" "$S/saved/${DROPIN_REL##*/}"
check "r10: no false claim that the drop-in moved" not grep -q 'moved to' "$H/partial"
check "r10: deploy explains the failed part" grep -qi 'pending.*lockscreen' "$H/partial"
check "r10: deploy still reports the navigation fallback" grep -q navigation "$H/partial"
check "r10: only successful changes count" grep -qxF 'held=decoration navigation' "$S/status"
check "r10: saved lock screen is pending" grep -qxF 'pending=lockscreen' "$S/status"
gate status >"$H/status"
check "r10: status still lists the disabled effect" grep -q $'^    navigation\t' "$H/status"
check "r10: status excludes the active lock screen" not grep -q $'^    lockscreen\t' "$H/status"
gate login
check "r10: a failed sibling does not block advice" grep -sqF 'rebuild' "$S/notify"
check "r10: only announce successful fallbacks" not grep -sqF "Plasma's own lock screen" "$S/notify"
check "r10: the failed removal reached the log" \
  grep -qF "could not move $H/.config/$DROPIN_REL aside" "$S.log"
check "r10: no successful move logged after the failed removal" \
  not grep -qF "moved $H/.config/$DROPIN_REL aside" "$S.log"
FAKEBIN=''
gate login
check "r10: removal retried" [ ! -e "$H/.config/$DROPIN_REL" ]
check "r10: the successful retry does log the move" \
  grep -qF "moved $H/.config/$DROPIN_REL aside" "$S.log"
check "r10: the hold is active now" grep -qxF 'held=lockscreen decoration navigation' "$S/status"
cp "$saved" "$H/original"
for edit in first second; do
  mkdir -p "$H/.config/${DROPIN_REL%/*}"
  cp "$H/original" "$H/.config/$DROPIN_REL"
  echo "# $edit edit" >>"$H/.config/$DROPIN_REL"
  gate login
  check "r10: protect against the $edit reintroduced drop-in" [ ! -e "$H/.config/$DROPIN_REL" ]
  check "r10: keep the first saved original" cmp -s "$H/original" "$saved"
done
unblock_read "$H/.config/$APPLETSRC"
FAKE=''
gate login
check "r10: rollback restores the original drop-in" [ -f "$H/.config/$DROPIN_REL" ]
check "r10: restore the original bytes" cmp -s "$H/original" "$H/.config/$DROPIN_REL"
check "r10: leave an unrelated staging file intact" grep -sqxF unrelated "$saved.tmp"
for edit in first second; do
  check "r10: retain the $edit edited copy after recovery" \
    grep -rsqxF "# $edit edit" "$S/saved"
done

# A pending retry can find a FIFO in place of a previously regular override.
make_home "$BASE/r10-fifo"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
block_read "$H/.config/$APPLETSRC"
FAKEBIN=$H/bin
mkdir "$FAKEBIN"
cat >"$FAKEBIN/rm" <<'EOF'
#!/bin/bash
case ${!#} in */plasma-fusion-lockscreen.conf | */org.kde.LogoutPrompt.service) exit 1 ;; esac
exec /bin/rm "$@"
EOF
chmod +x "$FAKEBIN/rm" || exit 1
FAKE=kwin=6.7.6
gate login
FAKEBIN=''
check "r10: both removals were blocked" grep -qxF 'pending=lockscreen' "$S/status"
mv "$H/.config/$DROPIN_REL" "$H/regular"
mkfifo "$H/.config/$DROPIN_REL"
outer_timeout=(timeout -k 1 2)
gate deploy >"$H/fifo" 2>&1
check "r10: refuse a FIFO without waiting for a writer" [ $? = 1 ]
outer_timeout=()
check "r10: report the retryable FIFO failure" grep -q 'pending: lockscreen' "$H/fifo"
check "r10: the FIFO is still in place" [ -p "$H/.config/$DROPIN_REL" ]
mv -fT "$H/regular" "$H/.config/$DROPIN_REL"
gate login
check "r10: retry a regular replacement" [ ! -e "$H/.config/$DROPIN_REL" ]
unblock_read "$H/.config/$APPLETSRC"
FAKE=''

# An old saved copy left behind by a failed cleanup belongs to the completed hold.
make_home "$BASE/r10-cleanup"
S=$H/.local/state/plasma-fusion/gate
saved=$S/saved/${DROPIN_REL##*/}
gate deploy >/dev/null 2>&1
cp "$H/.config/$DROPIN_REL" "$H/first"
FAKE=kwin=6.7.6 gate login
FAKEBIN=$H/bin
mkdir "$FAKEBIN"
cat >"$FAKEBIN/rm" <<'EOF'
#!/bin/bash
[[ ${!#} != */gate/saved/plasma-fusion-lockscreen.conf ]] || exit 1
exec /bin/rm "$@"
EOF
chmod +x "$FAKEBIN/rm" || exit 1
gate login
FAKEBIN=''
check "r10: first restore succeeds" cmp -s "$H/first" "$H/.config/$DROPIN_REL"
check "r10: failed cleanup left the previous original" cmp -s "$H/first" "$saved"
printf '[Service]\n# changed between holds\n' >"$H/.config/$DROPIN_REL"
cp "$H/.config/$DROPIN_REL" "$H/second"
FAKE=kwin=6.7.6 gate login
check "r10: a second hold still removes the active drop-in" [ ! -e "$H/.config/$DROPIN_REL" ]
check "r10: the second hold saves its own original" cmp -s "$H/second" "$saved"
gate login
check "r10: second recovery restores the edit" cmp -s "$H/second" "$H/.config/$DROPIN_REL"
check "r10: old copy retained separately" \
  grep -rsqxF 'Environment=PLASMA_DEFAULT_SHELL=org.plasmafusion.lockshell' "$S/saved"

make_home "$BASE/r11"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
navigation_build 6.7.4
mv "$H/.config/kwinrc" "$H/target"
ln -s ../target "$H/.config/kwinrc"
mkdir "$H/target.pf-gate.tmp"
gate login >"$H/failed-write" 2>&1
check "r11: the failed write cannot break login" [ $? = 0 ]
check "r11: KConfig still sees the enabled effect" navigation_enabled
nav_row=$'navigation\tupdate\tkey\tkwinrc\tPlugins\tplasmafusion_navigationEnabled\t=true\t=false\t-'
check "r11: retain the original, including its spelling" grep -qxF "$nav_row" "$S/off"
check "r11: no claim of a hold" grep -qxF 'held=' "$S/status"
check "r11: report pending navigation" grep -qxF 'pending=navigation' "$S/status"
check "r11: no advice claiming KWin took over" not grep -sqF "KWin's own edges" "$S/notify"
gate status >"$H/status"
check "r11: CLI reports the pending change" grep -qxF '  pending: navigation' "$H/status"
check "r11: CLI reports nothing switched off" grep -qxF '  switched off: nothing' "$H/status"
gate deploy >"$H/deploy" 2>&1
check "r11: failed disable prevents a successful deploy" [ $? != 0 ]
check "r11: deploy names the pending effect" grep -q 'pending.*navigation' "$H/deploy"
rmdir "$H/target.pf-gate.tmp"
gate login
check "r11: retry disables the effect" not navigation_enabled
check "r11: the pending change is now held" grep -qxF 'held=navigation' "$S/status"
check "r11: retire the failure" not grep -q '^pending=' "$S/status"
gate status >"$H/status"
check "r11: CLI shows the ordinary hold after retry" grep -qxF "    $nav_row" "$H/status"
navigation_build 6.7.5
gate login
check "r11: the original symlink survived" [ "$(readlink "$H/.config/kwinrc")" = ../target ]
check "r11: matching build restores the effect" navigation_enabled

# One failed kwinrc batch must not discredit another file's successful fallback.
mkdir "$H/target.pf-gate.tmp"
FAKE=kwin=6.7.6 gate login >"$H/failed-batch" 2>&1
check "r11: only the failed batch is pending" grep -qxF 'pending=decoration navigation' "$S/status"
check "r11: other fallbacks are in effect" grep -qxF 'held=lockscreen desktop' "$S/status"
check "r11: no ineffective edges in mixed advice" not grep -sqF "KWin's own edges" "$S/notify"
rmdir "$H/target.pf-gate.tmp"
gate login
check "r11: rollback retires the failed batch without overwriting the user" navigation_enabled
check "r11: rollback clears both active and pending records" [ ! -e "$S/off" ]

for retry in immediate stale; do
  make_home "$BASE/r11-$retry"
  S=$H/.local/state/plasma-fusion/gate
  gate deploy >/dev/null 2>&1
  navigation_build 6.7.4
  mkdir "$H/.config/kwinrc.pf-gate.tmp" "$S/status.tmp"
  gate login >"$H/failed-write" 2>&1
  check "r11: $retry failed disable leaves the effect on" navigation_enabled
  check "r11: obsolete staging path cannot block pending status" \
    grep -sqxF 'pending=navigation' "$S/status"
  check "r11: leave the unrelated staging path alone" [ -d "$S/status.tmp" ]
  rmdir "$H/.config/kwinrc.pf-gate.tmp" "$S/status.tmp"
  rm -f "$S/status"
  gate status >"$H/status"
  check "r11: the journal alone distinguishes the failed disable" \
    grep -qxF '  switched off: nothing' "$H/status"
  kw kwinrc Plugins plasmafusion_navigationEnabled false
  if [ "$retry" = stale ]; then
    gate login
    check "r11: never claim a user opt-out as a fallback" [ ! -e "$S/notify" ]
  fi
  navigation_build 6.7.5
  gate login
  check "r11: $retry recovery respects the user's own false" \
    [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
  check "r11: retire the failed attempt on $retry recovery" [ ! -e "$S/off" ]
done

# Interrupt publication after kwinrc was replaced, both on the first attempt and on retry.
for attempt in first retry; do
  make_home "$BASE/r11-interrupted-$attempt"
  S=$H/.local/state/plasma-fusion/gate
  gate deploy >/dev/null 2>&1
  navigation_build 6.7.4
  if [ "$attempt" = retry ]; then
    mkdir "$H/.config/kwinrc.pf-gate.tmp"
    gate login >"$H/failed-write" 2>&1
    check "r11: first write really failed before retry" navigation_enabled
    rmdir "$H/.config/kwinrc.pf-gate.tmp"
  fi
  FAKEBIN=$H/bin
  mkdir "$FAKEBIN"
  cat >"$FAKEBIN/mv" <<'EOF'
#!/bin/bash
if [ "${!#}" = "$HOME/.local/state/plasma-fusion/gate/off" ]; then
  echo off >>"$HOME/renames"
  [ "$(wc -l <"$HOME/renames")" != 2 ] || exit 1
fi
exec /bin/mv "$@"
EOF
  chmod +x "$FAKEBIN/mv" || exit 1
  gate login
  FAKEBIN=''
  check "r11: $attempt disable reached the rejected second rename" [ "$(wc -l <"$H/renames")" = 2 ]
  check "r11: $attempt disable took effect before interruption" not navigation_enabled
  check "r11: $attempt disable saved the original" grep -qxF "$nav_row" "$S/off"
  navigation_build 6.7.5
  gate login
  check "r11: restore after interrupted $attempt disable" navigation_enabled
  check "r11: retire the interrupted $attempt hold after restore" [ ! -e "$S/off" ]
done

make_home "$BASE/r11-unpublished"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
navigation_build 6.7.4
mkdir "$S/status" "$H/.config/kwinrc.pf-gate.tmp"
gate deploy >"$H/failed-publish" 2>&1
check "r11: diagnose a failed status replacement" \
  grep -q 'could not publish .*status' "$H/failed-publish"
gate status >"$H/status"
check "r11: a publication failure cannot create a false hold" \
  grep -qxF '  pending: navigation' "$H/status"
rmdir "$H/.config/kwinrc.pf-gate.tmp"
gate deploy >"$H/unpublished" 2>&1
check "r11: publication failure alone fails deploy" [ $? != 0 ]
check "r11: the retry really wrote false" not navigation_enabled
rmdir "$S/status"
navigation_build 6.7.5
gate login
check "r11: the gate owns its successful write even without display status" navigation_enabled

make_home "$BASE/r12"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
policy=$BASE/xdg-config/kwinrc
for scope in group key file; do
  case $scope in
    group) header='[Plugins][$i]' key=plasmafusion_navigationEnabled ;;
    key) header='[Plugins]' key='plasmafusion_navigationEnabled[$i]' ;;
    file) header=$'[$i]\n[Plugins]' key=plasmafusion_navigationEnabled ;;
  esac
  navigation_build 6.7.4
  printf '%s\n%s=true\n' "$header" "$key" >"$policy"
  cp "$H/.config/kwinrc" "$H/before"
  gate deploy >"$H/deploy" 2>&1
  check "r12: immutable $scope prevents safe deploy" [ $? != 0 ]
  check "r12: immutable $scope leaves the user's settings alone" \
    cmp -s "$H/before" "$H/.config/kwinrc"
  check "r12: identify the immutable $scope and its file" grep -q "immutable.*$policy" "$H/deploy"
  check "r12: diagnose the effective enable" grep -q 'still enabled' "$H/deploy"
  kw kwinrc Plugins plasmafusion_navigationEnabled false
  gate login
  check "r12: KConfig ignores user false under immutable $scope" navigation_enabled
  check "r12: the $scope policy prevents a hold" grep -qxF 'held=' "$S/status"
  check "r12: retry after the $scope policy changes" grep -qxF 'pending=navigation' "$S/status"
  check "r12: no false fallback notice" not grep -sqF "KWin's own edges" "$S/notify"
  printf '%s\n%s=false\n' "$header" "$key" >"$policy"
  kw kwinrc Plugins plasmafusion_navigationEnabled true
  gate login
  check "r12: immutable $scope disables the effect" not navigation_enabled
  check "r12: leave the masked user value intact" \
    [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
  navigation_build 6.7.5
  check "r12: setup cannot explicitly enable an immutable disable" navigation_version ''
  rm "$policy"
  gate login
done
navigation_build 6.7.4
gate login
printf '[Plugins][$i]\nplasmafusion_navigationEnabled=true\n' >"$policy"
gate deploy >"$H/policy-deploy" 2>&1
check "r12: deploy withdraws obsolete fallback advice" not grep -sqF "KWin's own edges" "$S/notify"
gate login
check "r12: new policy supersedes an existing hold" grep -qxF 'pending=navigation' "$S/status"
check "r12: retire obsolete queued advice" not grep -sqF "KWin's own edges" "$S/notify"
check "r12: keep the earlier original" grep -q $'^navigation\t.*\t=true\t=false\t-' "$S/off"
printf '[Plugins]\nplasmafusion_navigationEnabled=true\n' >"$policy"
gate login
check "r12: a mutable default permits the fallback again" not navigation_enabled
check "r12: mutable default allows a hold" grep -qxF 'held=navigation' "$S/status"
navigation_build 6.7.5
gate login
rm "$policy"
check "r12: recovered build restores the original preference" navigation_enabled

# KWin opens kwinrc with FullConfig. Its user globals even outrank system kwinrc defaults.
make_home "$BASE/r13"
S=$H/.local/state/plasma-fusion/gate
key=plasmafusion_navigationEnabled
kw kwinrc Plugins "$key" --delete
kw kdeglobals Plugins "$key" true
gate deploy >/dev/null 2>&1
navigation_build 6.7.4
check "r13: KConfig sees the global-only enable" navigation_enabled
cp "$H/.config/kdeglobals" "$H/globals"
gate login
check "r13: stale global enable is effectively off" not navigation_enabled
check "r13: save absence of an explicit key" grep -sqxF \
  $'navigation\tupdate\tkey\tkwinrc\tPlugins\tplasmafusion_navigationEnabled\t-\t=false\t-' "$S/off"
check "r13: globals untouched" cmp -s "$H/globals" "$H/.config/kdeglobals"
navigation_build 6.7.5
gate login
check "r13: restore by removing the local override" [ "$(get kwinrc Plugins "$key")" = '<absent>' ]
check "r13: the underlying enable is effective again" navigation_enabled
navigation_build 6.7.4
kw kdeglobals Plugins "$key" false
printf '[Plugins]\n%s=true\n' "$key" >"$BASE/xdg-config/kwinrc"
check "r13: native user global opt-out beats the system default" not navigation_enabled
gate login
check "r13: inherited opt-out does not get a hold" [ ! -e "$S/off" ]
check "r13: leave the inherited opt-out implicit" [ "$(get kwinrc Plugins "$key")" = '<absent>' ]
rm "$BASE/xdg-config/kwinrc"
kw kwinrc Plugins "$key" true
check "r13: explicit enable overrides mutable global false" navigation_enabled
gate deploy >"$H/stale" 2>&1
check "r13: still protect the explicit enable" not navigation_enabled
navigation_build 6.7.5
gate login
check "r13: explicit enable comes back" navigation_enabled
kw kwinrc Plugins "$key" false
printf '[Plugins][$i]\n%s=true\n' "$key" >"$BASE/xdg-config/kdeglobals"
navigation_build 6.7.4
check "r13: immutable global enable beats user false" navigation_enabled
gate deploy >"$H/policy" 2>&1
check "r13: global policy blocks stale deploy" [ $? != 0 ]
check "r13: name the global policy" grep -qF "$BASE/xdg-config/kdeglobals" "$H/policy"
check "r13: do not claim a hold" grep -sqxF 'pending=navigation' "$S/status"
navigation_build 6.7.5
check "r13: setup respects global policy" navigation_version ''
rm "$BASE/xdg-config/kdeglobals"
kw kdeglobals Plugins "$key" true
block_read "$H/.config/kwinrc"
navigation_build 6.7.4
gate login
unblock_read "$H/.config/kwinrc"
check "r13: no global hold through unreadable user kwinrc" [ ! -e "$S/off" ]
check "r13: keep the unreadable user opt-out" [ "$(get kwinrc Plugins "$key")" = false ]
kw kwinrc Plugins "$key" --delete
kw kdeglobals Plugins "$key" --delete
printf '[Plugins]\n%s=yes\n' "$key" >"$BASE/xdg-config/system.kdeglobals"
check "r13: KConfig sees the system global default" navigation_enabled
gate login
check "r13: stale system default is overridden" not navigation_enabled
navigation_build 6.7.5
gate login
check "r13: the system default returns after recovery" navigation_enabled
printf '[Plugins]\n%s[$i]=false\n' "$key" >"$BASE/xdg-config/system.kdeglobals"
kw kwinrc Plugins "$key" true
navigation_build 6.7.4
check "r13: locked system opt-out masks the user key" not navigation_enabled
gate login
check "r13: leave the masked user key intact" [ "$(get kwinrc Plugins "$key")" = true ]
check "r13: an immutable opt-out is not a hold" [ ! -e "$S/off" ]
rm "$BASE/xdg-config/system.kdeglobals"

# v1: pacman (Arch): epoch and pkgrel dropped, Arch's Qt names, cached until the database changes.
make_home "$BASE/v1"
S=$H/.local/state/plasma-fusion/gate
RPM='' FAKEBIN=$FB/pacman ROOT=$BASE/root-pacman
mkdir -p "$ROOT/var/lib/pacman/local/kwin-6.7.5-2"
pacman_versions 6.7.5
gate deploy >"$BASE/v1.deploy.log" 2>&1
check "v1: pacman: deploy records the database" grep -qx 'db=pacman' "$S/tested"
check "v1: pacman: upstream version (epoch and pkgrel dropped)" grep -qx 'pkg kwin=6.7.5' "$S/tested"
check "v1: pacman: Arch's Qt package names" grep -qx 'pkg qt6-base=6.11.2' "$S/tested"
before=$(sums)
gate login
check "v1: pacman: matching login changes nothing" [ "$(sums)" = "$before" ]
check "v1: pacman: log 'no change'" grep -q 'versions=tested lock=tested; no change' "$H/.local/state/plasma-fusion/gate.log"
check "v1: pacman: cache names the database" grep -qx 'db=pacman' "$S/cache"
n=$(wc -l <"$FB/pacman/calls")
gate login
check "v1: pacman: database unchanged: pacman not run" [ "$(wc -l <"$FB/pacman/calls")" = "$n" ]
pacman_versions 6.8.0
mv "$ROOT/var/lib/pacman/local/kwin-6.7.5-2" "$ROOT/var/lib/pacman/local/kwin-6.8.0-2"
touch -d "@$((EPOCHSECONDS + 60))" "$ROOT/var/lib/pacman/local"
gate login
check "v1: pacman: kwin upgrade: drop-in aside" [ ! -e "$H/.config/$DROPIN_REL" ]
check "v1: pacman: notification names it" grep -q 'kwin 6.7.5 → 6.8.0' "$S/notify"
gate deploy >/dev/null 2>&1
check "v1: pacman: deploy records the new version" grep -qx 'pkg kwin=6.8.0' "$S/tested"
check "v1: pacman: and the lock screen is back" [ -f "$H/.config/$DROPIN_REL" ]
: >"$FB/pacman/hang"
rm -f "$S/cache"
t=${EPOCHREALTIME/[.,]/}
gate login
rc=$?
t=$(((${EPOCHREALTIME/[.,]/} - t) / 1000))
rm -f "$FB/pacman/hang"
check "v1: hanging pacman: exit 0 ($rc)" [ "$rc" = 0 ]
check "v1: hanging pacman: bounded (${t} ms < 4500)" [ "$t" -lt 4500 ]
check "v1: hanging pacman: falls back" [ ! -e "$H/.config/$DROPIN_REL" ]
check "v1: hanging pacman: the log says so" grep -q 'pacman could not report the installed versions' "$H/.local/state/plasma-fusion/gate.log"

# pacman -Q kwin prints the provider's real name. The old cache missed that line.
make_home "$BASE/v1b"
S=$H/.local/state/plasma-fusion/gate
navigation_build 6.8.4
sed -i 's/^kwin .*/kwin-fusion 6.8.4.pf1-157/' "$FB/pacman/versions"
gate deploy >/dev/null 2>&1
check "v1b: fork upstream version" grep -qxF 'pkg kwin=6.8.4' "$S/tested"
check "v1b: setup admits the matching fork" navigation_version 6.8.4
old_list='plasma-workspace plasma-desktop kwin kscreenlocker libplasma kdecoration'
old_list+=' qt6-base qt6-declarative pacman'
sed -i "s/^pkg kwin=.*/pkg kwin=absent/;s/^list=.*/list=$old_list/" "$S/cache"
n=$(wc -l <"$FB/pacman/calls")
gate login
gate login
check "v1b: refresh the stale pacman cache once" [ "$(wc -l <"$FB/pacman/calls")" = "$((n + 1))" ]
check "v1b: cached provider keeps navigation enabled" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
navigation_build 6.8.4.1
sed -i 's/^kwin-fusion .*/kwin-fusion 6.8.4.1.pf2-158/' "$FB/pacman/versions"
gate deploy >/dev/null 2>&1
check "v1b: keep a fourth upstream component" navigation_version 6.8.4.1
navigation_build 6.8.4
for pkg in 'kwin-fusion 6.8.4.pf0-157' 'kwin-fusion 6.8.4.pf1-1x' 'kwin-fusion 6.8.4-157' \
    'kwin-fusion 6.8.4.pf1-100' 'kwin-fusion 6.8.4.pf1-157.1' \
    'kwin 6.8.4.pf1-157' 'kwin 6.8.4.r2-1'; do
  sed -i "s/^kwin.*/$pkg/" "$FB/pacman/versions"
  gate deploy >/dev/null 2>&1
  check "v1b: $pkg cannot stand in for 6.8.4" navigation_version ''
  check "v1b: $pkg stays off" [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
done
pacman_versions 6.8.0

# v2: dpkg (Debian): source packages and versions, epoch and revision dropped, configuration files
# of a removed package ignored.
make_home "$BASE/v2"
navigation_build 6.7.4
decoration_build 6.7.4
S=$H/.local/state/plasma-fusion/gate
RPM='' FAKEBIN=$FB/dpkg ROOT=$BASE/root-dpkg
dpkg_status 6.7.4
gate deploy >/dev/null 2>&1
check "v2: dpkg: deploy records the database" grep -qx 'db=dpkg' "$S/tested"
check "v2: dpkg: kwin from its source package, a removed one's configuration ignored" grep -qx 'pkg kwin=6.7.4' "$S/tested"
check "v2: dpkg: a binNMU binary gives its source version" grep -qx 'pkg plasma-desktop=6.7.4' "$S/tested"
check "v2: dpkg: Debian's upstream version of Qt" grep -qx 'pkg qt6-base=6.11.2+dfsg' "$S/tested"
before=$(sums)
gate login
check "v2: dpkg: matching login changes nothing" [ "$(sums)" = "$before" ]
n=$(wc -l <"$FB/dpkg/calls")
gate login
check "v2: dpkg: status unchanged: dpkg-query not run" [ "$(wc -l <"$FB/dpkg/calls")" = "$n" ]
dpkg_status 6.8.0
gate login
check "v2: dpkg: kwin upgrade: drop-in aside" [ ! -e "$H/.config/$DROPIN_REL" ]
check "v2: dpkg: notification names it" grep -q 'kwin 6.7.4 → 6.8.0' "$S/notify"
dpkg_status 6.7.4
gate login
check "v2: dpkg: downgrade back: the lock screen is back" [ -f "$H/.config/$DROPIN_REL" ]
# v2b: binaries of one source at different versions (kwin-common held back): every version once,
# in version order, whatever order dpkg lists them in.
printf '%s\n' 'installed kwin=4:6.3.6-1' 'installed kwin=4:6.7.4-2' >>"$FB/dpkg/lines"
gate deploy >/dev/null 2>&1
check "v2b: dpkg: mixed binary versions all recorded" grep -qx 'pkg kwin=6.3.6,6.7.4' "$S/tested"
check "v2b: mixed KWin cannot authorize a load" navigation_version ''
check "v2b: deploy holds the effect even after recording both" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
lines=$(cat "$FB/dpkg/lines")
tac <<<"$lines" >"$FB/dpkg/lines"
gate deploy >/dev/null 2>&1
check "v2b: dpkg: listed the other way round: the same record" grep -qx 'pkg kwin=6.3.6,6.7.4' "$S/tested"
dpkg_status 6.7.4

# v3: Nix (NixOS): store names in the system profile's closure; kwin-x11 is not kwin; nix-store
# from the system profile when it is not in PATH.
make_home "$BASE/v3"
navigation_build 6.6.6
decoration_build 6.6.6
S=$H/.local/state/plasma-fusion/gate
RPM='' FAKEBIN='' ROOT=$BASE/root-nix
nix_system 1 6.6.6
gate deploy >/dev/null 2>&1
check "v3: Nix: deploy records the database" grep -qx 'db=nix' "$S/tested"
check "v3: Nix: kwin from its store name (not kwin-x11, not the dev output)" grep -qx 'pkg kwin=6.6.6' "$S/tested"
check "v3: Nix: Qt from qtbase" grep -qx 'pkg qtbase=6.11.2' "$S/tested"
before=$(sums)
gate login
check "v3: Nix: matching login changes nothing" [ "$(sums)" = "$before" ]
n=$(wc -l <"$ROOT/nix-calls")
gate login
check "v3: Nix: same system profile: nix-store not run" [ "$(wc -l <"$ROOT/nix-calls")" = "$n" ]
nix_system 2 6.7.5
gate login
check "v3: Nix: a switch to Plasma 6.7.5: drop-in aside" [ ! -e "$H/.config/$DROPIN_REL" ]
check "v3: Nix: notification names it" grep -q 'kwin 6.6.6 → 6.7.5' "$S/notify"
nix_system 1 6.6.6
gate login
check "v3: Nix: rollback: the lock screen is back" [ -f "$H/.config/$DROPIN_REL" ]
# v3b: the closure also holds Qt 5 and other outputs (as on a real NixOS Plasma 6 system), listed
# in an order that changes between generations: only Qt 6 counts.
make_home "$BASE/v3b"
navigation_build 6.6.6
decoration_build 6.6.6
S=$H/.local/state/plasma-fusion/gate
RPM='' FAKEBIN='' ROOT=$BASE/root-nix-qt
qt6=(qtbase-6.11.2 qtdeclarative-6.11.2 qtbase-6.11.2-only-plugins-qml)
qt5=(qtbase-5.15.19 qtdeclarative-5.15.19 qtdeclarative-5.15.19-bin qtbase-5.15.19-bin)
nix_system 1 6.6.6 "${qt6[@]}" "${qt5[@]}"
gate deploy >/dev/null 2>&1
check "v3b: Nix: Qt 6's qtbase recorded, not Qt 5's" grep -qx 'pkg qtbase=6.11.2' "$S/tested"
check "v3b: Nix: Qt 6's qtdeclarative recorded" grep -qx 'pkg qtdeclarative=6.11.2' "$S/tested"
before=$(sums)
nix_system 2 6.6.6 "${qt5[@]}" "${qt6[@]}"
gate login
check "v3b: Nix: a rebuild listing Qt 5 first changes nothing" [ "$(sums)" = "$before" ]
check "v3b: Nix: log 'no change'" bash -c '[[ $(tail -n 1 "$1") == *"versions=tested lock=tested; no change"* ]]' _ "$H/.local/state/plasma-fusion/gate.log"
nix_system 3 6.6.6 "${qt6[@]}" qtbase-5.15.20 qtdeclarative-5.15.20 qtbase-5.15.20-bin
gate login
check "v3b: Nix: a Qt 5 update alone changes nothing" [ "$(sums)" = "$before" ]
nix_system 4 6.6.6 qtbase-6.12.0 qtdeclarative-6.12.0 "${qt5[@]}"
gate login
check "v3b: Nix: a Qt 6 update: drop-in aside" [ ! -e "$H/.config/$DROPIN_REL" ]
check "v3b: Nix: notification names it" grep -q 'qtbase 6.11.2 → 6.12.0' "$S/notify"

# v4: no package database: never recorded as tested, the version-bound parts stay off.
make_home "$BASE/v4"
S=$H/.local/state/plasma-fusion/gate
RPM='' FAKEBIN='' ROOT=$BASE/root-none
mkdir -p "$ROOT"
gate deploy >"$BASE/v4.deploy.log" 2>&1
check "v4: no database: deploy fails" [ $? != 0 ]
check "v4: failed deploy holds navigation immediately" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "v4: no database cannot authorize a load" navigation_version ''
check "v4: no database: nothing recorded as tested" [ ! -e "$S/tested" ]
check "v4: no database: deploy says why" grep -q 'no package database (rpm, pacman, dpkg or Nix) was found' "$BASE/v4.deploy.log"
gate login
check "v4: no database: login exits 0" [ $? = 0 ]
check "v4: no database: drop-in aside" [ ! -e "$H/.config/$DROPIN_REL" ]
check "v4: no database: Aurorae title bars" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
check "v4: no database: notification says why" grep -q 'no package database (rpm, pacman, dpkg or Nix) was found' "$S/notify"
rm -f "$S/notify"
gate login
check "v4: no database: no second notification" [ ! -e "$S/notify" ]
# v4b: recorded with rpm, then no database answers.
make_home "$BASE/v4b"
S=$H/.local/state/plasma-fusion/gate
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root
gate deploy >/dev/null 2>&1
RPM='' ROOT=$BASE/root-none
gate login
check "v4b: database gone: drop-in aside" [ ! -e "$H/.config/$DROPIN_REL" ]
check "v4b: database gone: notification says why" grep -q 'cannot tell which Plasma it was checked with (no package database' "$S/notify"
gate deploy >/dev/null 2>&1
check "v4b: failed deploy cannot lift a saved hold" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "v4b: failed deploy retains the other update holds" \
  grep -qxF 'held=lockscreen decoration navigation desktop' "$S/status"
check "v4b: old tested record cannot stand in for a database" navigation_version ''
# v4d: Fedora with Fedora's own pacman and dpkg packages (databases without packages), and rpm
# reporting nothing: pacman and dpkg are not asked, and the reason names rpm alone.
make_home "$BASE/v4d"
S=$H/.local/state/plasma-fusion/gate
ROOT=$BASE/root-fedora
mkdir -p "$ROOT/var/lib/pacman/local" "$ROOT/var/lib/dpkg" "$ROOT/usr/lib/sysimage/rpm"
echo 9 >"$ROOT/var/lib/pacman/local/ALPM_DB_VERSION"
: >"$ROOT/var/lib/dpkg/status"
: >"$ROOT/usr/lib/sysimage/rpm/rpmdb.sqlite"
RPM=$BASE/fake-rpm FAKEBIN=$FB/pacman:$FB/dpkg
gate deploy >/dev/null 2>&1
np=$(wc -l <"$FB/pacman/calls") nd=$(wc -l <"$FB/dpkg/calls")
RPM=$FB/rpm-empty/rpm
rm -f "$S/cache"
gate login
check "v4d: empty pacman and dpkg databases: not asked" [ "$(wc -l <"$FB/pacman/calls") $(wc -l <"$FB/dpkg/calls")" = "$np $nd" ]
check "v4d: the reason names rpm alone" grep -q 'cannot tell which Plasma it was checked with (rpm could not report the installed versions)' "$S/notify"
# v4c: a record of the earlier check on a system without rpm (every version "no-rpm").
make_home "$BASE/v4c"
S=$H/.local/state/plasma-fusion/gate
RPM='' FAKEBIN=$FB/pacman ROOT=$BASE/root-pacman
gate deploy >/dev/null 2>&1
lock=$(sed -n 's/^lockshell-hash=//p' "$S/tested")
{ printf 'format=1\ncreated=2026-10-01T10:00:00+0000\n'
  for p in plasma-workspace plasma-desktop kwin kscreenlocker libplasma kdecoration qt6-qtbase qt6-qtdeclarative; do echo "pkg $p=no-rpm"; done
  printf 'lockshell-hash=%s\nend=1\n' "$lock"; } >"$S/tested"
gate login
check "v4c: 'no-rpm' record: drop-in aside" [ ! -e "$H/.config/$DROPIN_REL" ]
check "v4c: 'no-rpm' record: notification says why" grep -q 'it was recorded without a package database' "$S/notify"
gate deploy >/dev/null 2>&1
gate login
check "v4c: recorded again with pacman: lock screen back" [ -f "$H/.config/$DROPIN_REL" ]

# v5: an rpm that knows none of the packages (installed next to pacman) does not answer.
make_home "$BASE/v5"
S=$H/.local/state/plasma-fusion/gate
RPM=$FB/rpm-empty/rpm FAKEBIN=$FB/pacman ROOT=$BASE/root-pacman
gate deploy >/dev/null 2>&1
check "v5: foreign rpm: pacman answers" grep -qx 'db=pacman' "$S/tested"
# v5b: an rpm that cannot run (a missing library: 127) or crashes is passed over too.
mkdir -p "$FB/rpm-broken"
printf '#!/bin/bash\necho "rpm: error while loading shared libraries" >&2\nexit 127\n' >"$FB/rpm-broken/rpm"
printf '#!/bin/bash\necho "plasma-workspace=6.7.5"\nkill -SEGV $$\n' >"$FB/rpm-broken/rpm-crash"
chmod +x "$FB/rpm-broken/rpm" "$FB/rpm-broken/rpm-crash"
make_home "$BASE/v5b"
S=$H/.local/state/plasma-fusion/gate
RPM=$FB/rpm-broken/rpm FAKEBIN=$FB/pacman ROOT=$BASE/root-pacman
gate deploy >/dev/null 2>&1
check "v5b: rpm that cannot run: pacman answers" grep -qx 'db=pacman' "$S/tested"
rm -f "$S/tested"
RPM=$FB/rpm-broken/rpm-crash
gate deploy >/dev/null 2>&1
check "v5b: crashing rpm: pacman answers" grep -qx 'db=pacman' "$S/tested"
# v6: recorded with rpm, the versions now come from pacman: not comparable.
make_home "$BASE/v6"
S=$H/.local/state/plasma-fusion/gate
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root
gate deploy >/dev/null 2>&1
RPM='' FAKEBIN=$FB/pacman ROOT=$BASE/root-pacman
gate login
check "v6: another database: drop-in aside" [ ! -e "$H/.config/$DROPIN_REL" ]
check "v6: another database: notification says why" grep -q 'it was recorded with rpm, the versions now come from pacman' "$S/notify"

# v7: Fedora, recorded by the engine before the package database backends: the first login with
# this one changes nothing and keeps using the cache (both read the machine's rpm database stamp).
OLD_ENGINE=$BASE/engine-a95f707.sh
if git -C "$REPO" show a95f707:tools/device/gate/plasma-fusion-gate.sh >"$OLD_ENGINE" 2>/dev/null; then
  make_home "$BASE/v7"
  S=$H/.local/state/plasma-fusion/gate
  RPM=$BASE/fake-rpm FAKEBIN='' ROOT=''
  NEW_ENGINE=$ENGINE ENGINE=$OLD_ENGINE
  gate deploy >/dev/null 2>&1
  gate login
  ENGINE=$NEW_ENGINE
  before=$(sums) tested=$(cat "$S/tested") cache=$(cat "$S/cache" 2>/dev/null) n=$(wc -l <"$BASE/rpm-calls")
  gate login
  check "v7: old record: login 'no change'" bash -c '[[ $(tail -n 1 "$1") == *"versions=tested lock=tested; no change"* ]]' _ "$H/.local/state/plasma-fusion/gate.log"
  check "v7: old record: no config change" [ "$(sums)" = "$before" ]
  check "v7: old record kept as it was" [ "$(cat "$S/tested")" = "$tested" ]
  if [ -n "$cache" ]; then
    check "v7: old cache still used (rpm not run)" [ "$(wc -l <"$BASE/rpm-calls")" = "$n" ]
    check "v7: old cache kept as it was" [ "$(cat "$S/cache")" = "$cache" ]
  else
    echo "SKIP v7 cache: no rpm database on this machine (neither engine caches)"
  fi
else
  echo "SKIP v7: a95f707 is not in this repository"
fi
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root

# ---------- (e) timing ----------
make_home "$BASE/t"
FAKEBIN='' RPM=$BASE/fake-rpm ROOT=$BASE/root
if [ "$REAL_RPM" = 1 ]; then RPM=$(command -v rpm) ROOT=; fi
gate deploy >/dev/null 2>&1
gate login # fills the cache
times=()
for _ in $(seq 1 21); do
  t=${EPOCHREALTIME/[.,]/}
  gate login
  times+=($(((${EPOCHREALTIME/[.,]/} - t) / 1000)))
done
mapfile -t sorted < <(printf '%s\n' "${times[@]}" | sort -n)
echo "timing (match path, drop-in and compiled decoration on, $([ "$REAL_RPM" = 1 ] && echo real || echo fake) rpm, cached): median ${sorted[10]} ms, max ${sorted[20]} ms (wall time incl. env -i and bash start)"
check "timing: median under 50 ms" [ "${sorted[10]}" -lt 50 ]
rm -f "$H/.local/state/plasma-fusion/gate/cache"
# ---------- (u) Plasma series this version was not tested with (PF_GATE_TESTED) ----------
TESTED=$BASE/tested-plasma.txt
printf '# tested series\n6.7\n' >"$TESTED"
make_home "$BASE/u"
gate deploy >"$BASE/u1.deploy.log" 2>&1
check "u1: a tested series is recorded as tested" grep -q 'recorded as tested' "$BASE/u1.deploy.log"
check "u1: no untested-series line" not grep -q '^untested-series=' "$H/.local/state/plasma-fusion/gate/tested"
orig=$(sums)
FAKE="kwin=6.8.0 kscreenlocker=6.8.0"
navigation_build 6.8.0
gate deploy >"$BASE/u2.deploy.log" 2>&1
check "u2: deploy says the series is untested" grep -q 'Plasma 6.8 is newer than this Plasma Fusion version was tested with (6.7)' "$BASE/u2.deploy.log"
check "u2: the record marks 6.8 untested" grep -qx 'untested-series=6.8' "$H/.local/state/plasma-fusion/gate/tested"
check "u2: the versions are recorded" grep -qx 'pkg kwin=6.8.0' "$H/.local/state/plasma-fusion/gate/tested"
check "u2: deploy holds navigation even with a matching build" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "u2: untested series cannot authorize a load" navigation_version ''
gate login
check "u2: login switches the navigation effect off" [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "u2: login gives the Aurorae title bars" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
check "u2: the notification names the untested series" grep -q 'This Plasma Fusion version was not tested with Plasma 6.8. ' "$H/.local/state/plasma-fusion/gate/notify"
check "u2: the notification points to an update" grep -q 'until a Plasma Fusion update that supports Plasma 6.8.$' "$H/.local/state/plasma-fusion/gate/notify"
check "u2: no version list in the notification" not grep -q '6.7.5 → 6.8.0' "$H/.local/state/plasma-fusion/gate/notify"
rm -f "$H/.local/state/plasma-fusion/gate/notify"
gate login
check "u2: a second login keeps the effect off" [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "u2: no second notification" [ ! -e "$H/.local/state/plasma-fusion/gate/notify" ]
check "u2: status says changed" grep -q '^versions=changed' "$H/.local/state/plasma-fusion/gate/status"
check "u2: the log names the untested series" grep -q 'Plasma 6.8 is not among the series this Plasma Fusion version was tested with' "$H/.local/state/plasma-fusion/gate.log"
gate check >"$BASE/u2.check.log"
check "u2: check reports the untested series" grep -q 'Plasma 6.8 is not among the series' "$BASE/u2.check.log"
FAKE="kwin=6.7.90 kscreenlocker=6.7.90"
navigation_build 6.7.90
gate deploy >"$BASE/u3.deploy.log" 2>&1
check "u3: deploy cannot restore navigation on an untested beta" \
  [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]
check "u3: an untested beta cannot lift the other update holds" \
  grep -qxF 'held=lockscreen decoration navigation desktop' "$H/.local/state/plasma-fusion/gate/status"
check "u3: a 6.8 beta (6.7.90) counts as 6.8" grep -qx 'untested-series=6.8' "$H/.local/state/plasma-fusion/gate/tested"
printf '6.7\n6.8 # after the 6.8 tests\n' >"$TESTED"
FAKE="kwin=6.8.0 kscreenlocker=6.8.0"
navigation_build 6.8.0
gate deploy >"$BASE/u4.deploy.log" 2>&1
check "u4: a listed 6.8 is recorded as tested" not grep -q '^untested-series=' "$H/.local/state/plasma-fusion/gate/tested"
check "u4: deploy turns the effect back on" [ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = true ]
check "u4: deploy puts the compiled decoration back" [ "$(get kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
gate login
check "u4: matching login changes nothing" [ ! -e "$H/.local/state/plasma-fusion/gate/off" ]
TESTED=$BASE/no-such-file
FAKE="kwin=6.9.0 kscreenlocker=6.9.0"
gate deploy >"$BASE/u5.deploy.log" 2>&1
check "u5: without a list every series is recorded as tested" not grep -q '^untested-series=' "$H/.local/state/plasma-fusion/gate/tested"
TESTED='' FAKE=''
navigation_build 6.7.5
gate deploy >/dev/null 2>&1
check "u: back to the installed versions restores every config file" [ "$(sums)" = "$orig" ]

# ---------- (v) a package update with settings to apply ----------
make_home "$BASE/v"
gate deploy >/dev/null 2>&1
mkdir -p "$BASE/v-data/plasma-fusion"
echo 0.2.1 >"$BASE/v-data/plasma-fusion/version"
XDGDATA=$BASE/v-data:$BASE/xdg-data
gate login
check "v: no notice before the account was set up by a package" [ ! -e "$H/.local/state/plasma-fusion/gate/notify" ]
echo 0.2.0 >"$H/.local/state/plasma-fusion/setup-version"
gate login
check "v: a newer package queues the update notice" grep -q '^Plasma Fusion 0.2.1 is installed$' "$H/.local/state/plasma-fusion/gate/notify"
check "v: the notice names the command" grep -q 'Run plasma-fusion update in a terminal' "$H/.local/state/plasma-fusion/gate/notify"
rm -f "$H/.local/state/plasma-fusion/gate/notify"
gate login
check "v: one notice per version" [ ! -e "$H/.local/state/plasma-fusion/gate/notify" ]
echo 0.2.1 >"$H/.local/state/plasma-fusion/setup-version"
echo 0.2.2 >"$BASE/v-data/plasma-fusion/version"
FAKE="kwin=6.8.0 kscreenlocker=6.8.0"
gate login
check "v: the safe-mode notice comes first" grep -q '^Safe mode after a Plasma change$' "$H/.local/state/plasma-fusion/gate/notify"
FAKE=
rm -f "$H/.local/state/plasma-fusion/gate/notify"
gate login
check "v: the update notice follows at the next login" grep -q '^Plasma Fusion 0.2.2 is installed$' "$H/.local/state/plasma-fusion/gate/notify"
echo 0.2.2 >"$H/.local/state/plasma-fusion/setup-version"
rm -f "$H/.local/state/plasma-fusion/gate/notify"
gate login
check "v: no notice once the settings are applied" [ ! -e "$H/.local/state/plasma-fusion/gate/notify" ]
XDGDATA=

# ---------- (s) PlasmaFusion widget style safety, ABI record, and independent restore ----------
mkdir -p "$PLUGINS/styles"
: >"$PLUGINS/styles/plasmafusionstyle.so"
mkdir -p "$BASE/style-data/plasma-fusion/built-against"
printf 'kf=6.31.0\nqt=6.11.2\n' >"$BASE/style-data/plasma-fusion/built-against/style"

make_home "$BASE/n5"
S=$H/.local/state/plasma-fusion/gate
kwd kdeglobals KDE widgetStyle PlasmaFusion
XDGDATA=$BASE/style-data:$BASE/xdg-data
export PF_GATE_KF_VERSION=6.31.0
FAKE="qt6-qtbase=6.11.3"
navigation_build 6.7.4
decoration_build 6.7.5 6.11.3
gate deploy >/dev/null 2>&1
gate login
check "n5: independent simultaneous holds" grep -qxF 'held=style navigation' "$S/status"
check "n5: notice still explains style recovery" grep -qF 'built for Qt 6.11.3' "$S/notify"
check "n5: notice also explains navigation recovery" grep -qi 'rebuild.*navigation.*6.7.5' "$S/notify"
navigation_build 6.7.5
gate login
check "n5: matching navigation alone comes back" grep -qxF 'held=style' "$S/status"
check "n5: setup can admit it while style stays held" navigation_version 6.7.5
FAKE='' XDGDATA=''
unset PF_GATE_KF_VERSION

# s1: LookAndFeel defaults set widgetStyle=PlasmaFusion in kdedefaults, but plugin is missing:
# switches user kdeglobals to Breeze without notification, holds record, and restores when back.
make_home "$BASE/s1"
kwd kdeglobals KDE widgetStyle PlasmaFusion
mv "$PLUGINS/styles/plasmafusionstyle.so" "$BASE/s1-style.so"
XDGDATA=$BASE/style-data:$BASE/xdg-data
export PF_GATE_KF_VERSION=6.31.0
gate deploy >/dev/null 2>&1
check "s1: deploy with missing style plugin keeps Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
check "s1: deploy with missing style plugin records style off" grep -q '^style' "$H/.local/state/plasma-fusion/gate/off"
check "s1: deploy still keeps compiled decoration when style is missing" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
gate login
check "s1: login with missing style plugin stays Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
check "s1: missing style plugin raises no update notification" [ ! -e "$H/.local/state/plasma-fusion/gate/notify" ]
mv "$BASE/s1-style.so" "$PLUGINS/styles/plasmafusionstyle.so"
gate login
check "s1: style plugin restored at login brings back PlasmaFusion" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
check "s1: user widgetStyle override cleared back to kdedefaults" [ "$(get kdeglobals KDE widgetStyle)" = "<absent>" ]
check "s1: style record cleared once restored" bash -c '! grep -q "^style" "$1" 2>/dev/null' _ "$H/.local/state/plasma-fusion/gate/off"

# s2: Stale built-against/style ABI mismatch falls back to Breeze and notifies; deploy keeps it
# held while stale, and restores once built-against/style matches live Qt/KF versions.
make_home "$BASE/s2"
kwd kdeglobals KDE widgetStyle PlasmaFusion
gate deploy >/dev/null 2>&1
check "s2: matching deploy keeps PlasmaFusion active" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
printf 'kf=6.30.0\nqt=6.10.0\n' >"$BASE/style-data/plasma-fusion/built-against/style"
gate login
check "s2: stale style ABI switches widgetStyle to Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
check "s2: stale style ABI keeps compiled decoration active" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
check "s2: stale style ABI queues notification" grep -q 'Breeze widget style' "$H/.local/state/plasma-fusion/gate/notify"
check "s2: status holds style" grep -q '^held=.*style' "$H/.local/state/plasma-fusion/gate/status"
gate deploy >/dev/null 2>&1
check "s2: deploy while ABI still stale keeps Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
printf 'kf=6.31.0\nqt=6.11.2\n' >"$BASE/style-data/plasma-fusion/built-against/style"
gate deploy >/dev/null 2>&1
check "s2: deploy once ABI matches restores PlasmaFusion" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
check "s2: style record cleared after deploy" bash -c '! grep -q "^style" "$1" 2>/dev/null' _ "$H/.local/state/plasma-fusion/gate/off"

# s3: Package update mismatch (Qt updated) disables style and notifies; matching login restores.
make_home "$BASE/s3"
kwd kdeglobals KDE widgetStyle PlasmaFusion
gate deploy >/dev/null 2>&1
FAKE="qt6-qtbase=6.12.0"
gate login
FAKE=
check "s3: Qt update switches widgetStyle to Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
check "s3: update notification mentions widget style" grep -q 'Breeze widget style' "$H/.local/state/plasma-fusion/gate/notify"
gate login
check "s3: matching login restores PlasmaFusion widgetStyle" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]

# s4: Independent decoration vs style deploy when only one plugin is installed.
make_home "$BASE/s4"
kwd kdeglobals KDE widgetStyle PlasmaFusion
gate deploy >/dev/null 2>&1
mv "$PLUGINS/org.kde.kdecoration3/org.plasmafusion.decoration.so" "$BASE/s4-deco.so"
gate login
check "s4: only decoration missing keeps PlasmaFusion style" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
check "s4: only decoration missing switches decoration to Aurorae" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
gate deploy >/dev/null 2>&1
check "s4: deploy with decoration missing keeps style PlasmaFusion and decoration held" bash -c '
  [ "$(XDG_CONFIG_HOME="$1/.config" XDG_CONFIG_DIRS="$1/.config/kdedefaults:$2/xdg-config" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)" = PlasmaFusion ] &&
  grep -q "^decoration" "$1/.local/state/plasma-fusion/gate/off" &&
  ! grep -q "^style" "$1/.local/state/plasma-fusion/gate/off"
' _ "$H" "$BASE"
mv "$BASE/s4-deco.so" "$PLUGINS/org.kde.kdecoration3/org.plasmafusion.decoration.so"
gate deploy >/dev/null 2>&1
check "s4: deploy once decoration returns restores decoration too" [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]

# s5: Custom user widgetStyle chosen during fallback is preserved and clears style record.
make_home "$BASE/s5"
kwd kdeglobals KDE widgetStyle PlasmaFusion
mv "$PLUGINS/styles/plasmafusionstyle.so" "$BASE/s5-style.so"
gate deploy >/dev/null 2>&1
kw kdeglobals KDE widgetStyle Fusion
mv "$BASE/s5-style.so" "$PLUGINS/styles/plasmafusionstyle.so"
gate login
check "s5: custom user widgetStyle stays Fusion" [ "$(keff kdeglobals KDE widgetStyle)" = Fusion ]
check "s5: style record cleared after custom choice" bash -c '! grep -q "^style" "$1" 2>/dev/null' _ "$H/.local/state/plasma-fusion/gate/off"
unset PF_GATE_KF_VERSION

# s6: style-kf-cache is populated on deploy and reused on cached login/check without PF_GATE_KF_VERSION.
cp "$BASE/versions" "$BASE/s6-versions"
echo 'kf6-kconfig=6.31.0' >>"$BASE/s6-versions"
cat >"$BASE/s6-rpm" <<'EOF'
#!/bin/bash
d=$(dirname "$0")
v=$d/s6-versions
echo "$*" >>"$d/s6-rpm-calls"
qf=$3
shift 3
rc=0
for p in "$@"; do
  line=$(grep -m1 "^$p=" "$v")
  if [ -n "$line" ]; then
    case $qf in
      *'%{NAME}='*) echo "$line" ;;
      *) echo "${line#*=}" ;;
    esac
  else
    echo "package $p is not installed"
    rc=$((rc + 1))
  fi
done
exit $rc
EOF
chmod +x "$BASE/s6-rpm"
make_home "$BASE/s6"
kwd kdeglobals KDE widgetStyle PlasmaFusion
XDGDATA=$BASE/style-data:$BASE/xdg-data
RPM=$BASE/s6-rpm
gate deploy >/dev/null 2>&1
check "s6: deploy populates style-kf-cache without PF_GATE_KF_VERSION" [ -f "$H/.local/state/plasma-fusion/gate/style-kf-cache" ]
check "s6: deploy keeps PlasmaFusion active via real rpm probe" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
n=$(wc -l <"$BASE/s6-rpm-calls")
gate login
check "s6: cached login reuses style-kf-cache without spawning rpm" [ "$(wc -l <"$BASE/s6-rpm-calls")" = "$n" ]
check "s6: cached login keeps PlasmaFusion active" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
gate check >/dev/null 2>&1
check "s6: cached check reuses style-kf-cache without spawning rpm" [ "$(wc -l <"$BASE/s6-rpm-calls")" = "$n" ]
RPM=$BASE/fake-rpm

# s7: NixOS closure with kconfig-5.116.0 before kconfig-6.32.0 selects KF6 6.32.0 without env overrides.
make_home "$BASE/s7"
navigation_build 6.6.6
decoration_build 6.6.6 6.12.1
kwd kdeglobals KDE widgetStyle PlasmaFusion
mkdir -p "$BASE/s7-data/plasma-fusion/built-against"
printf 'kf=6.32.0\nqt=6.12.1\n' >"$BASE/s7-data/plasma-fusion/built-against/style"
XDGDATA=$BASE/s7-data:$BASE/xdg-data
RPM='' FAKEBIN='' ROOT=$BASE/root-nix-kf
nix_system 1 6.6.6 qtbase-5.15.19 qtbase-6.12.1 qtdeclarative-6.12.1 kconfig-5.116.0 kconfig-6.32.0
gate deploy >/dev/null 2>&1
check "s7: NixOS ignores kconfig-5.116.0 and keeps PlasmaFusion for 6.32.0" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
check "s7: NixOS deploy populates style-kf-cache" [ -f "$H/.local/state/plasma-fusion/gate/style-kf-cache" ]
n=$(wc -l <"$ROOT/nix-calls")
gate login
check "s7: NixOS cached login skips nix-store" [ "$(wc -l <"$ROOT/nix-calls")" = "$n" ]
check "s7: NixOS cached login keeps PlasmaFusion" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root

# s8: inactive and un-held style with mismatched built-against/style does not run rpm or set versions=changed.
make_home "$BASE/s8"
kw kdeglobals KDE widgetStyle Fusion
mkdir -p "$BASE/s8-data/plasma-fusion/built-against"
# Built against a newer KF than the installed 6.31.0: a record the style cannot be used with.
printf 'kf=6.32.0\nqt=6.11.2\n' >"$BASE/s8-data/plasma-fusion/built-against/style"
XDGDATA=$BASE/s8-data:$BASE/xdg-data
RPM=$BASE/s6-rpm
gate deploy >/dev/null 2>&1
rm -f "$H/.local/state/plasma-fusion/gate/style-kf-cache"
n=$(wc -l <"$BASE/s6-rpm-calls")
gate check >"$BASE/s8.check.log" 2>&1
gate login
check "s8: inactive un-held style skips rpm ABI probe" [ "$(wc -l <"$BASE/s6-rpm-calls")" = "$n" ]
check "s8: inactive un-held style keeps Fusion" [ "$(keff kdeglobals KDE widgetStyle)" = Fusion ]
check "s8: inactive un-held style check does not report versions=changed" not grep -q 'versions=changed' "$BASE/s8.check.log"
check "s8: inactive un-held style status does not record versions=changed" bash -c '[ ! -e "$1" ] || ! grep -q "^versions=changed" "$1"' _ "$H/.local/state/plasma-fusion/gate/status"
RPM=$BASE/fake-rpm
XDGDATA=

# s10: the style held because it was built for another Qt or KDE Frameworks (issue #290, the flow of
# #284's sessions). A Qt update holds the version-bound parts; fusion-config.sh's deploy brings back
# all of them but the style, which only a Plasma Fusion build for the installed Qt brings back. The
# notices say why and what brings the style back; fusion-config.sh is named only for the others.
make_home "$BASE/s10"
kwd kdeglobals KDE widgetStyle PlasmaFusion
N=$H/.local/state/plasma-fusion/gate/notify
REC=$BASE/s10-data/plasma-fusion/built-against/style
mkdir -p "${REC%/*}"
printf 'kf=6.31.0\nqt=6.11.2\n' >"$REC"
XDGDATA=$BASE/s10-data:$BASE/xdg-data
export PF_GATE_KF_VERSION=6.31.0
TOOL=$H/deploy/tools/device/fusion-config.sh
mkdir -p "${TOOL%/*}" && : >"$TOOL"
gate deploy >/dev/null 2>&1
check "s10: deploy on the style's own Qt keeps PlasmaFusion" \
  [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
FAKE="qt6-qtbase=6.11.3 qt6-qtdeclarative=6.11.3"
gate login
why_deco='The Plasma Fusion window decoration was built for Qt 6.11.2, and Qt 6.11.3 is installed.'
why_qt='The Plasma Fusion widget style was built for Qt 6.11.2, and Qt 6.11.3 is installed.'
others="This session uses Plasma's own lock screen, KWin's own edges"
others+=" instead of the tablet gestures and Folder View instead of the tablet home screen."
others+=" To check and switch back, run ~/deploy/tools/device/fusion-config.sh."
check "s10: Qt update: style Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
check "s10: Qt update: the notice names the changed versions" grep -qF \
  'checked: qt6-qtbase 6.11.2 → 6.11.3, qt6-qtdeclarative 6.11.2 → 6.11.3. ' "$N"
check "s10: Qt update: the notice says why the decoration is off" grep -qF "$why_deco " "$N"
check "s10: Qt update: the notice says why the style is off" grep -qF "$why_qt " "$N"
check "s10: Qt update: fusion-config.sh named for the other parts only" grep -qF "$others " "$N"
check "s10: Qt update: an update built for the installed Qt brings both back" grep -qF \
  "$others The Aurorae title bars stay until a Plasma Fusion update built for Qt 6.11.3. The Breeze widget style stays until a Plasma Fusion update built for Qt 6.11.3." "$N"
# plasma-fusion update: fusion-config.sh records the new versions (still faked) as tested.
# Before the decoration is rebuilt for Qt 6.11.3, deploy keeps it held on Aurorae too.
gate deploy >/dev/null 2>&1
check "s10: deploy keeps stale decoration on Aurorae" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
check "s10: deploy brings the lock screen back" [ -f "$H/.config/$DROPIN_REL" ]
check "s10: deploy keeps the style Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
# Once decoration is rebuilt for Qt 6.11.3, deploy brings it back while keeping style held.
decoration_build 6.7.5 6.11.3
gate deploy >/dev/null 2>&1
check "s10: deploy brings the rebuilt compiled decoration back" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
check "s10: deploy still keeps the style Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
gate login
check "s10: next login: only the style is held" \
  grep -qx 'held=style' "$H/.local/state/plasma-fusion/gate/status"
check "s10: next login: summary" grep -qx 'Safe mode after a Plasma change' "$N"
want="$why_qt This session uses the Breeze widget style until a Plasma Fusion update built for"
want+=" Qt 6.11.3."
check "s10: next login: the notice says why and what brings the style back" grep -qxF "$want" "$N"
check "s10: next login: no fusion-config.sh advice" not grep -q 'fusion-config.sh' "$N"
rm -f "$N"
gate login
check "s10: the same reason is not reported twice" [ ! -e "$N" ]
# KDE Frameworks keep binary compatibility within a major version: a style built against 6.30.0
# runs with the installed 6.31.0 (Qt matching), so it is on again and nothing is queued (#300).
printf 'kf=6.30.0\nqt=6.11.3\n' >"$REC"
gate login
check "s10: KF: a newer KDE Frameworks keeps the style" \
  [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
check "s10: KF: a newer KDE Frameworks queues nothing" [ ! -e "$N" ]
# Built against 6.32.0 with 6.31.0 installed: it may use what 6.31.0 lacks. A KDE Frameworks
# update brings it back.
printf 'kf=6.32.0\nqt=6.11.3\n' >"$REC"
gate login
check "s10: KF: an older KDE Frameworks switches the style off" \
  [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
want='The Plasma Fusion widget style was built for KDE Frameworks 6.32.0, and KDE Frameworks'
want+=' 6.31.0 is installed. This session uses the Breeze widget style until KDE Frameworks 6.32.0'
want+=' or later is installed.'
check "s10: KF: the notice says why and what brings the style back" grep -qxF "$want" "$N"
# An unreadable record names no version: the notice keeps fusion-config.sh, whose output says why.
printf 'kf=6.31.0\nqt=\n' >"$REC"
gate login
want='This session uses the Breeze widget style. To check and switch back, run'
want+=' ~/deploy/tools/device/fusion-config.sh.'
check "s10: unreadable record: the notice keeps the fusion-config.sh advice" grep -qxF "$want" "$N"
# The rebuilt package: a style built for the installed Qt is on again at the next login.
printf 'kf=6.31.0\nqt=6.11.3\n' >"$REC"
gate login
check "s10: a style built for the installed Qt is on again" \
  [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
check "s10: nothing queued once it is back" [ ! -e "$N" ]
FAKE='' TOOL=''
unset PF_GATE_KF_VERSION
XDGDATA=

# s11: a Plasma-only update while the style's Qt matches: the style is held for the update, and the
# check compares its record with Qt only, so the login asks no package database for KDE Frameworks.
make_home "$BASE/s11"
kwd kdeglobals KDE widgetStyle PlasmaFusion
XDGDATA=$BASE/style-data:$BASE/xdg-data
RPM=$BASE/s6-rpm
gate deploy >/dev/null 2>&1
check "s11: deploy keeps PlasmaFusion" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
rm -f "$H/.local/state/plasma-fusion/gate/style-kf-cache"
n=$(grep -c kf6-kconfig "$BASE/s6-rpm-calls")
FAKE="kwin=6.7.6"
gate login
FAKE=''
check "s11: Plasma-only update: style Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
check "s11: Plasma-only update: no KDE Frameworks query at login" \
  [ "$(grep -c kf6-kconfig "$BASE/s6-rpm-calls")" = "$n" ]
check "s11: Plasma-only update: the style is listed with the fusion-config.sh advice" grep -qF \
  'the Breeze widget style, ' "$H/.local/state/plasma-fusion/gate/notify"
RPM=$BASE/fake-rpm
XDGDATA=

# s12: only the style held, for a record that names another Qt, while fusion-config.sh still has
# to record the versions (no record yet, then a Plasma update): the notice keeps its advice.
make_home "$BASE/s12"
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
kw kwinrc org.kde.kdecoration2 library --delete
kw kwinrc org.kde.kdecoration2 theme --delete
kwd kdeglobals KDE widgetStyle PlasmaFusion
N=$H/.local/state/plasma-fusion/gate/notify
REC=$BASE/s12-data/plasma-fusion/built-against/style
mkdir -p "${REC%/*}"
printf 'kf=6.31.0\nqt=6.11.1\n' >"$REC"
XDGDATA=$BASE/s12-data:$BASE/xdg-data
export PF_GATE_KF_VERSION=6.31.0
gate login
why_qt='The Plasma Fusion widget style was built for Qt 6.11.1, and Qt 6.11.2 is installed.'
style_way='This session uses the Breeze widget style until a Plasma Fusion update built for'
style_way+=' Qt 6.11.2.'
want="Plasma Fusion cannot tell which Plasma it was checked with (there is no record of it)."
want+=" $why_qt $style_way To check, run tools/device/fusion-config.sh."
check "s12: no record: the notice keeps the fusion-config.sh advice" grep -qxF "$want" "$N"
gate deploy >/dev/null 2>&1
FAKE="kwin=6.7.6"
gate login
FAKE=''
want="Plasma changed since Plasma Fusion was checked: kwin 6.7.5 → 6.7.6."
want+=" $why_qt $style_way To check, run tools/device/fusion-config.sh."
check "s12: Plasma update: the notice keeps the fusion-config.sh advice" grep -qxF "$want" "$N"
unset PF_GATE_KF_VERSION
XDGDATA=

# s13: the Qt-first path cannot tell which KDE Frameworks release is installed. A rebuild
# requires a compatible release even when both packages changed at once.
make_home "$BASE/s13"
kw kwinrc org.kde.kdecoration2 library --delete
kw kwinrc org.kde.kdecoration2 theme --delete
kwd kdeglobals KDE widgetStyle PlasmaFusion
N=$H/.local/state/plasma-fusion/gate/notify
REC=$BASE/s13-data/plasma-fusion/built-against/style
mkdir -p "${REC%/*}"
printf 'kf=6.31.0\nqt=6.11.2\n' >"$REC"
XDGDATA=$BASE/s13-data:$BASE/xdg-data
RPM='' FAKEBIN=$FB/pacman ROOT=$BASE/root-pacman-style
mkdir -p "$ROOT/var/lib/pacman/local/qt6-base-6.11.2-3"
pacman_versions 6.7.5
echo 'kconfig 6.31.0-1' >>"$FB/pacman/versions"
gate deploy >/dev/null 2>&1
check "s13: pacman: deploy on the style's own Qt keeps PlasmaFusion" \
  [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
sed -i 's/^qt6-base .*/qt6-base 6.11.3-1/' "$FB/pacman/versions"
touch -d "@$((EPOCHSECONDS + 60))" "$ROOT/var/lib/pacman/local"
: >"$FB/pacman/calls"
gate login
why_qt='The Plasma Fusion widget style was built for Qt 6.11.2, and Qt 6.11.3 is installed.'
# The style's own package: an AUR helper may install only the split packages it is given.
way='until a compatible KDE Frameworks 6.x release with a plain version number is installed'
way+=' and plasma-fusion-style is rebuilt for Qt 6.11.3'
way+=' (for example yay -S --rebuild plasma-fusion-style).'
check "s13: pacman: Qt update: the notice says why" grep -qF "$why_qt " "$N"
want="To check and switch back, run tools/device/fusion-config.sh. The Breeze widget style stays"
check "s13: pacman: Qt update: a rebuild brings the style back" grep -qF "$want $way" "$N"
gate deploy >/dev/null 2>&1
gate login
check "s13: pacman: next login: the notice names the rebuild" grep -qxF \
  "$why_qt This session uses the Breeze widget style $way" "$N"
check "s13: pacman: Qt-only upgrade: no extra KConfig query" not grep -qw kconfig "$FB/pacman/calls"
# The Qt check runs before the full Frameworks comparison. An unusable recorded major must
# not become a series in the advice.
printf 'kf=18446744073709551622.32\nqt=6.11.2\n' >"$REC"
gate deploy >/dev/null 2>&1
gate login 2>"$BASE/s13.err"
check "s13: oversized recorded major: quiet login" test "$?" = 0 -a ! -s "$BASE/s13.err"
check "s13: oversized recorded major: still requires a compatible release" grep -qF \
  'until a compatible KDE Frameworks release with a plain version number is installed' "$N"
check "s13: oversized recorded major: no impossible series" not grep -qF '18446744073709551622' "$N"
check "s13: oversized recorded major: no extra query" not grep -qw kconfig "$FB/pacman/calls"
printf 'kf=6.31.0\nqt=6.11.2\n' >"$REC"
sed -i 's/^qt6-base .*/qt6-base 6.11.3.r12.gabc123-1/' "$FB/pacman/versions"
touch -d "@$((EPOCHSECONDS + 120))" "$ROOT/var/lib/pacman/local"
gate login
check "s13: pacman: a Qt snapshot needs a plain release number" grep -qF \
  'the login check accepts only plain release numbers for Qt' "$N"
check "s13: pacman: a rebuild cannot fix a Qt snapshot" not grep -qi rebuild "$N"

for kf in 7.0.0 6.34.0.r12.gabc123; do
  pacman_versions 6.7.5
  echo 'kconfig 6.31.0-1' >>"$FB/pacman/versions"
  touch "$ROOT/var/lib/pacman/local"
  gate deploy >/dev/null 2>&1
  sed -i -e 's/^qt6-base .*/qt6-base 6.11.3-1/' -e "s/^kconfig .*/kconfig $kf-1/" \
    "$FB/pacman/versions"
  touch -d "@$((EPOCHSECONDS + 60))" "$ROOT/var/lib/pacman/local"
  : >"$FB/pacman/calls"
  gate login
  check "s13: Qt and KConfig $kf: the notice qualifies the rebuild" grep -qF "$want $way" "$N"
  gate deploy >/dev/null 2>&1
  gate login
  check "s13: Qt and KConfig $kf: the condition remains after deploy" grep -qxF \
    "$why_qt This session uses the Breeze widget style $way" "$N"
  check "s13: Qt and KConfig $kf: no extra KConfig query" not grep -qw kconfig "$FB/pacman/calls"
done
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root
XDGDATA=

# s13b: the full profile on Arch, where pacman's query of kwin names kwin-fusion. Its repository
# builds plasma-fusion-style (the full set has no rebuild hook), so the notice names the system
# update instead of an AUR rebuild, also at a login that reads the cache. A cache from before the
# provider was kept is read again.
make_home "$BASE/s13b"
kw kwinrc org.kde.kdecoration2 library --delete
kw kwinrc org.kde.kdecoration2 theme --delete
kwd kdeglobals KDE widgetStyle PlasmaFusion
S=$H/.local/state/plasma-fusion/gate
N=$S/notify
REC=$BASE/s13b-data/plasma-fusion/built-against/style
mkdir -p "${REC%/*}"
printf 'kf=6.31.0\nqt=6.11.2\n' >"$REC"
XDGDATA=$BASE/s13b-data:$BASE/xdg-data
RPM='' FAKEBIN=$FB/pacman ROOT=$BASE/root-pacman-full
mkdir -p "$ROOT/var/lib/pacman/local/qt6-base-6.11.2-3"
pacman_versions 6.7.5
sed -i 's/^kwin .*/kwin-fusion 6.7.5.pf1-157/' "$FB/pacman/versions"
echo 'kconfig 6.31.0-1' >>"$FB/pacman/versions"
gate deploy >/dev/null 2>&1
check "s13b: full profile: deploy on the style's own Qt keeps PlasmaFusion" \
  [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
sed -i 's/^qt6-base .*/qt6-base 6.11.3-1/' "$FB/pacman/versions"
touch -d "@$((EPOCHSECONDS + 60))" "$ROOT/var/lib/pacman/local"
gate login
why_qt='The Plasma Fusion widget style was built for Qt 6.11.2, and Qt 6.11.3 is installed.'
full_way='until a compatible KDE Frameworks 6.x release with a plain version number is installed'
full_way+=" and the full profile's repository has plasma-fusion-style built for Qt 6.11.3"
full_way+=' (update with sudo pacman -Syu).'
check "s13b: full profile: Qt update: the notice names the repository's build" grep -qF \
  "The Breeze widget style stays $full_way" "$N"
check "s13b: full profile: no AUR rebuild" not grep -qF 'yay -S --rebuild' "$N"
gate deploy >/dev/null 2>&1
: >"$FB/pacman/calls"
gate login
check "s13b: full profile: next login, from the cache: the same advice" grep -qxF \
  "$why_qt This session uses the Breeze widget style $full_way" "$N"
check "s13b: full profile: that login asks pacman nothing" [ ! -s "$FB/pacman/calls" ]
# The cache as the check wrote it before it kept the provider: no provider line, the older key.
gate deploy >/dev/null 2>&1
old_list='plasma-workspace plasma-desktop kwin kscreenlocker libplasma kdecoration'
old_list+=' qt6-base qt6-declarative pacman kwin-fusion'
sed -i "/^provider=/d;s/^list=.*/list=$old_list/" "$S/cache"
rm -f "$N"
: >"$FB/pacman/calls"
gate login
check "s13b: full profile: an older cache is read again" grep -q . "$FB/pacman/calls"
check "s13b: full profile: and the advice stays the repository's" grep -qxF \
  "$why_qt This session uses the Breeze widget style $full_way" "$N"
# A non-full-repository kwin-fusion (pkgrel below 101) must not trigger full-repository advice.
sed -i 's/^kwin-fusion .*/kwin-fusion 6.7.5.pf1-1/' "$FB/pacman/versions"
touch -d "@$((EPOCHSECONDS + 120))" "$ROOT/var/lib/pacman/local"
rm -f "$N"
gate login
check "s13b: non-full kwin-fusion: no provider cached" not grep -qxF 'provider=kwin-fusion' "$S/cache"
check "s13b: non-full kwin-fusion: no full-repository advice" not grep -qF \
  "the full profile's repository" "$N"
check "s13b: non-full kwin-fusion: keeps AUR rebuild advice" grep -qF \
  'yay -S --rebuild plasma-fusion-style' "$N"
pacman_versions 6.7.5
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root
XDGDATA=

# s14: an untested Plasma series and a style built for another Qt: the style stays held for the
# series even after a build for the installed Qt, so it names the same update as the other parts.
make_home "$BASE/s14"
navigation_build 6.8.0
kwd kdeglobals KDE widgetStyle PlasmaFusion
N=$H/.local/state/plasma-fusion/gate/notify
REC=$BASE/s14-data/plasma-fusion/built-against/style
mkdir -p "${REC%/*}"
printf 'kf=6.31.0\nqt=6.11.1\n' >"$REC"
XDGDATA=$BASE/s14-data:$BASE/xdg-data
export PF_GATE_KF_VERSION=6.31.0
TESTED=$BASE/s14-tested-plasma.txt
printf '6.7\n' >"$TESTED"
FAKE="kwin=6.8.0 kscreenlocker=6.8.0"
gate deploy >/dev/null 2>&1
gate login
want='tested with Plasma 6.8. The Plasma Fusion widget style was built for Qt 6.11.1, and Qt 6.11.2'
check "s14: untested series: the notice says why the style is off" grep -qF "$want" "$N"
check "s14: untested series: the style waits for the update that supports the series" grep -qF \
  'The Breeze widget style stays until a Plasma Fusion update that supports Plasma 6.8.' "$N"
check "s14: untested series: no build for the installed Qt alone" \
  not grep -q 'built for Qt 6.11.2' "$N"
TESTED='' FAKE=''
unset PF_GATE_KF_VERSION
XDGDATA=

# s15: another major version of KDE Frameworks than the style was built for: the binary
# compatibility promise ends there, so the style is off whichever is newer.
make_home "$BASE/s15"
kwd kdeglobals KDE widgetStyle PlasmaFusion
REC=$BASE/s15-data/plasma-fusion/built-against/style
mkdir -p "${REC%/*}"
printf 'kf=6.31.0\nqt=6.11.2\n' >"$REC"
XDGDATA=$BASE/s15-data:$BASE/xdg-data
export PF_GATE_KF_VERSION=6.31.0
gate deploy >/dev/null 2>&1
check "s15: the same KDE Frameworks keeps the style" \
  [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
export PF_GATE_KF_VERSION=7.0.0
gate login
check "s15: KDE Frameworks 7 switches a KF 6 build off" \
  [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
check "s15: the notice names the other major version" grep -qF \
  'built for KDE Frameworks 6.31.0, and KDE Frameworks 7.0.0 is installed.' \
  "$H/.local/state/plasma-fusion/gate/notify"
N=$H/.local/state/plasma-fusion/gate/notify
check "s15: another major needs a compatible series, not a build for KF 7" grep -qF \
  'until every installed KDE Frameworks version is 6.31.0 or a later 6.x release.' "$N"
rm -f "$N"
export PF_GATE_KF_VERSION=6.32.0,7.0.0
gate login
check "s15: the new notice names both installed majors" grep -qF \
  'KDE Frameworks 6.32.0 and 7.0.0 are installed at once.' "$N"
check "s15: mixed majors: even a newer KF 6 cannot make KF 7 compatible" grep -qF \
  'until every installed KDE Frameworks version is 6.31.0 or a later 6.x release.' "$N"
# Two versions installed at once, one older than the build: a later one alone is not enough.
printf 'kf=6.32.0\nqt=6.11.2\n' >"$REC"
export PF_GATE_KF_VERSION=6.31.0,6.33.0
gate login
want='KDE Frameworks 6.31.0 and 6.33.0 are installed at once. This session uses the Breeze widget'
want+=' style until every installed KDE Frameworks version is 6.32.0 or later.'
check "s15: two versions, one older: every one has to be the build's release or later" \
  grep -qF "$want" "$H/.local/state/plasma-fusion/gate/notify"
# Majors compare as numbers, as in kf_at_least: 06 is the same major version as 6.
printf 'kf=06.32.0\nqt=6.11.2\n' >"$REC"
export PF_GATE_KF_VERSION=6.31.0
gate login
check "s15: a leading zero in the major version: still a KDE Frameworks update" grep -qF \
  'until KDE Frameworks 06.32.0 or later is installed.' "$H/.local/state/plasma-fusion/gate/notify"

# 2^64 + 6 or + 32 used to wrap to the build's major or minor. Check the entire input, including
# parts after the first difference and the other versions in a list.
s15_kf() { # BUILT INSTALLED EXPECTED-STYLE
  printf 'kf=%s\nqt=6.11.2\n' "$1" >"$REC"
  PF_GATE_KF_VERSION=$2 gate login 2>"$BASE/s15.err"
  check "s15: $1 with $2: login exits cleanly" test "$?" = 0 -a ! -s "$BASE/s15.err"
  check "s15: $1 with $2: $3" [ "$(keff kdeglobals KDE widgetStyle)" = "$3" ]
}
s15_kf 6.32.0 000000000000000000000006.032 PlasmaFusion
s15_kf 6.32.0 18446744073709551622.32 Breeze
s15_kf 6.32.0 6.18446744073709551648 Breeze
s15_kf 6.32.0 6.33.9223372036854775808 Breeze
s15_kf 6.32.0 6.33,6.18446744073709551648 Breeze
check "s15: out-of-range parts are not an older release" grep -qF 'out of range' "$N"
s15_kf 6.9223372036854775808 6.32 Breeze
s15_kf 6.08 6.09 PlasmaFusion
s15_kf 6.9223372036854775806 6.9223372036854775807 PlasmaFusion
unset PF_GATE_KF_VERSION
XDGDATA=

# s16: every installed KDE Frameworks version, through the gate's own probe (no PF_GATE_KF_VERSION):
# a database that reports KConfig 6.33.0 and 6.31.0 (two binaries or instances mid-upgrade) for a
# style built against 6.32.0 keeps it off; 6.33.0 alone keeps it on. rpm, dpkg and Nix.
mkdir -p "$BASE/s16-data/plasma-fusion/built-against"
printf 'kf=6.32.0\nqt=6.11.2\n' >"$BASE/s16-data/plasma-fusion/built-against/style"
XDGDATA=$BASE/s16-data:$BASE/xdg-data
# rpm -q: every installed instance of a package, one line each (s6-rpm prints the first only).
cat >"$BASE/s16-rpm" <<'EOF'
#!/bin/bash
d=$(dirname "$0")
qf=$3
shift 3
rc=0
for p in "$@"; do
  lines=$(grep "^$p=" "$d/s16-versions")
  if [ -z "$lines" ]; then echo "package $p is not installed"; rc=$((rc + 1)); continue; fi
  case $qf in
    *'%{NAME}='*) printf '%s\n' "$lines" ;;
    *) printf '%s\n' "$lines" | sed 's/^[^=]*=//' ;;
  esac
done
exit $rc
EOF
chmod +x "$BASE/s16-rpm"
s16_home() { # NAME: a fresh home with the style on
  make_home "$BASE/s16-$1"
  case $1 in
    dpkg*) navigation_build 6.7.4; decoration_build 6.7.4 ;;
    nix*) navigation_build 6.6.6; decoration_build 6.6.6 ;;
  esac
  kwd kdeglobals KDE widgetStyle PlasmaFusion
}
RPM=$BASE/s16-rpm
cp "$BASE/versions" "$BASE/s16-versions" && echo 'kf6-kconfig=6.33.0' >>"$BASE/s16-versions"
s16_home rpm1
gate deploy >/dev/null 2>&1
check "s16: rpm: KConfig 6.33.0 alone keeps the style" \
  [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
echo 'kf6-kconfig=6.31.0' >>"$BASE/s16-versions"
s16_home rpm2
gate deploy >/dev/null 2>&1
check "s16: rpm: KConfig 6.33.0 and 6.31.0 keep the style off" \
  [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
# deploy logs no reasons; the next login does (its KDE Frameworks from deploy's cache).
gate login
# In version order, as the Qt versions of a list (query_versions), whatever order rpm gives.
check "s16: rpm: the login names both versions, in order" \
  grep -q 'why: .*installed KF is 6.31.0,6.33.0' "$H/.local/state/plasma-fusion/gate.log"
RPM='' FAKEBIN=$FB/dpkg ROOT=$BASE/root-dpkg-s16
s16_home dpkg
dpkg_status 6.7.4
printf '%s\n' 'installed kf6-kconfig=6.33.0-1' 'installed kf6-kconfig=6.31.0-1' >>"$FB/dpkg/lines"
gate deploy >/dev/null 2>&1
check "s16: dpkg: KConfig binaries at 6.33.0 and 6.31.0 keep the style off" \
  [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
RPM='' FAKEBIN='' ROOT=$BASE/root-nix-s16
s16_home nix
nix_system 1 6.6.6 qtbase-6.11.2 qtdeclarative-6.11.2 kconfig-6.33.0 kconfig-6.31.0
gate deploy >/dev/null 2>&1
check "s16: Nix: a closure with KConfig 6.33.0 and 6.31.0 keeps the style off" \
  [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]

# Older series can coexist with KF6. Check the observed list through the cached login too:
# one good release must not hide a padded older KF6 or an unrepresentable major.
s16_pair() { # FIRST SECOND EXPECTED-STYLE
  local db calls before state stamp
  for db in dpkg nix; do
    s16_home "$db-$2"
    state=$H/.local/state/plasma-fusion/gate
    if [ "$db" = dpkg ]; then
      FAKEBIN=$FB/dpkg ROOT=$BASE/root-dpkg-s16 calls=$FB/dpkg/calls
      dpkg_status 6.7.4
      printf '%s\n' 'installed kconfig=05.116.0-1' 'installed kconfig=4.14.0-1' \
        "installed kf6-kconfig=1:$1-1" "installed kf6-kconfig=1:$2-2" >>"$FB/dpkg/lines"
    else
      FAKEBIN='' ROOT=$BASE/root-nix-s16
      calls=$ROOT/nix-calls
      nix_system 2 6.6.6 qtbase-6.11.2 qtdeclarative-6.11.2 kconfig-05.116.0 kconfig-4.14.0 \
        "kconfig-$1" "kconfig-$2-dev"
    fi
    gate deploy >/dev/null 2>&1
    check "s16: $db: $1 and $2 alongside KF4 and KF5: $3" \
      [ "$(keff kdeglobals KDE widgetStyle)" = "$3" ]
    if [ "$2" = 06.31.0 ]; then
      # An older gate cached only 6.33.0 for this same database stamp.
      stamp=$(sed -n 's/^stamp=//p' "$state/cache")
      printf '%s|%s\n6.33.0\n' "$db" "$stamp" >"$state/style-kf-cache"
      before=$(wc -l <"$calls")
      gate login
      check "s16: $db: a pre-fix cache cannot hide 06.31.0" grep -qF '06.31.0' "$state/notify"
      check "s16: $db: only the stale KConfig list needs a query" \
        [ "$(wc -l <"$calls")" = "$((before + 1))" ]
    fi
    before=$(wc -l <"$calls")
    gate login
    check "s16: $db: $2: cached login keeps $3" [ "$(keff kdeglobals KDE widgetStyle)" = "$3" ]
    check "s16: $db: $2: cached login makes no query" [ "$(wc -l <"$calls")" = "$before" ]
    if [ "$2" = 18446744073709551622.32 ]; then
      check "s16: $db: the oversized major reaches the comparator" \
        grep -qF 'out of range' "$state/notify"
    fi
  done
}
s16_pair 06.32.0 006.33.0 PlasmaFusion
s16_pair 6.33.0 06.31.0 Breeze
s16_pair 6.33.0 18446744073709551622.32 Breeze
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root
XDGDATA=

# s17: the older KDE Frameworks notice through the pacman and dpkg probes (no PF_GATE_KF_VERSION),
# as s10 shows it for rpm: the same words on every channel.
s17() { # NAME: deploy, then the login's notice for kf=6.32.0 with KConfig 6.31.0 installed
  make_home "$BASE/s17-$1"
  if [ "$1" = dpkg ]; then navigation_build 6.7.4; decoration_build 6.7.4; fi
  kwd kdeglobals KDE widgetStyle PlasmaFusion
  gate deploy >/dev/null 2>&1
  gate login
}
mkdir -p "$BASE/s17-data/plasma-fusion/built-against"
XDGDATA=$BASE/s17-data:$BASE/xdg-data
want='The Plasma Fusion widget style was built for KDE Frameworks 6.32.0, and KDE Frameworks 6.31.0'
want+=' is installed. This session uses the Breeze widget style until KDE Frameworks 6.32.0'
want+=' or later is installed.'
RPM='' FAKEBIN=$FB/pacman ROOT=$BASE/root-pacman-s17
mkdir -p "$ROOT/var/lib/pacman/local/kconfig-6.31.0-1"
pacman_versions 6.7.5
echo 'kconfig 6.31.0-1' >>"$FB/pacman/versions"
printf 'kf=6.32.0\nqt=6.11.2\n' >"$BASE/s17-data/plasma-fusion/built-against/style"
s17 pacman
check "s17: pacman: an older KDE Frameworks names the KDE Frameworks release" \
  grep -qxF "$want" "$H/.local/state/plasma-fusion/gate/notify"
sed -i 's/^kconfig .*/kconfig 7.0.0-1/' "$FB/pacman/versions"
s17 pacman-major
N=$H/.local/state/plasma-fusion/gate/notify
check "s17: pacman: a different major still needs KF 6" grep -qF '6.32.0 or a later 6.x' "$N"
check "s17: pacman: a rebuild cannot port the style to KF 7" not grep -qi rebuild "$N"
sed -i 's/^kconfig .*/kconfig 6.34.0.r12.gabc123-1/' "$FB/pacman/versions"
s17 pacman-snapshot
N=$H/.local/state/plasma-fusion/gate/notify
check "s17: pacman: a KConfig snapshot keeps Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
check "s17: pacman: the notice explains the KConfig version limit" grep -qF \
  'the login check accepts only plain release numbers for KDE Frameworks' "$N"
check "s17: pacman: neither a rebuild nor setup fixes a snapshot" \
  not grep -Eqi 'rebuild|fusion-config\.sh' "$N"
RPM='' FAKEBIN=$FB/dpkg ROOT=$BASE/root-dpkg-s17
dpkg_status 6.7.4
echo 'installed kf6-kconfig=6.31.0-1' >>"$FB/dpkg/lines"
s17 dpkg
check "s17: dpkg: an older KDE Frameworks names the KDE Frameworks release" \
  grep -qxF "$want" "$H/.local/state/plasma-fusion/gate/notify"
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root
XDGDATA=

# s9: Debian (dpkg): Qt's upstream version there is 6.11.2+dfsg (a repacked tarball), which is the
# Qt 6.11.2 the style was built against: the style stays on. A record of another Qt still refuses.
make_home "$BASE/s9"
kw kwinrc org.kde.kdecoration2 library --delete
kw kwinrc org.kde.kdecoration2 theme --delete
navigation_build 6.7.4
decoration_build 6.7.4
kwd kdeglobals KDE widgetStyle PlasmaFusion
mkdir -p "$BASE/s9-data/plasma-fusion/built-against"
printf 'kf=6.32.0\nqt=6.11.2\n' >"$BASE/s9-data/plasma-fusion/built-against/style"
XDGDATA=$BASE/s9-data:$BASE/xdg-data
N=$H/.local/state/plasma-fusion/gate/notify
RPM='' FAKEBIN=$FB/dpkg ROOT=$BASE/root-dpkg-style
dpkg_status 6.7.4
echo 'installed kf6-kconfig=6.32.0-1' >>"$FB/dpkg/lines"
gate deploy >/dev/null 2>&1
check "s9: dpkg: Qt 6.11.2+dfsg is the Qt 6.11.2 the style was built against" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
check "s9: dpkg: no style fallback recorded" bash -c '! grep -q "^style" "$1" 2>/dev/null' _ "$H/.local/state/plasma-fusion/gate/off"
printf 'kf=6.32.0\nqt=6.11.1\n' >"$BASE/s9-data/plasma-fusion/built-against/style"
gate login
check "s9: dpkg: a style built against Qt 6.11.1 falls back to Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
printf 'kf=6.32.0\nqt=6.11.2\n' >"$BASE/s9-data/plasma-fusion/built-against/style"
gate login
check "s9: dpkg: back on Qt 6.11.2+dfsg, the style is on again" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
# Debian's +really form names an older Qt under a newer number: not the Qt the style was built for.
dpkg_status 6.7.4
echo 'installed kf6-kconfig=6.32.0-1' >>"$FB/dpkg/lines"
sed -i 's/^installed qt6-base=.*/installed qt6-base=6.11.2+really6.11.1+dfsg-1/' "$FB/dpkg/lines"
gate login
check "s9: dpkg: Qt 6.11.2+really6.11.1 is not taken for 6.11.2" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
# No build records such a version. Setup still checks the other parts.
check "s9: dpkg: no build named for Qt 6.11.2+really6.11.1" not grep -q 'built for Qt 6.11.2+' "$N"
check "s9: dpkg: +really: the notice explains the Qt version limit" grep -qF \
  'the login check accepts only plain release numbers for Qt' "$N"
check "s9: dpkg: +really: only the other parts get the fusion-config.sh advice" grep -qF \
  'To check and switch back, run tools/device/fusion-config.sh. The Breeze widget style stays' "$N"
dpkg_status 6.7.4
echo 'installed kf6-kconfig=6.32.0-1' >>"$FB/dpkg/lines"
gate login
check "s9: dpkg: back on Qt 6.11.2+dfsg again" [ "$(keff kdeglobals KDE widgetStyle)" = PlasmaFusion ]
# Two binaries of Qt at different versions (a half-done upgrade): not the one Qt the style needs.
dpkg_status 6.7.4
printf '%s\n' 'installed kf6-kconfig=6.32.0-1' 'installed qt6-base=6.11.3+dfsg-1' >>"$FB/dpkg/lines"
gate login
check "s9: dpkg: Qt 6.11.2+dfsg and 6.11.3+dfsg at once fall back to Breeze" [ "$(keff kdeglobals KDE widgetStyle)" = Breeze ]
two_qt='The Plasma Fusion widget style was built for Qt 6.11.2, and Qt 6.11.2 and 6.11.3 are'
two_qt+=' installed at once.'
way='until one Qt version is installed and Plasma Fusion is built for it.'
check "s9: dpkg: the notice names both installed Qt versions" grep -qF "$two_qt" "$N"
check "s9: dpkg: no update named for two Qt versions" grep -qF \
  "The Breeze widget style stays $way" "$N"
gate deploy >/dev/null 2>&1
gate login
check "s9: dpkg: two Qt versions, only the style held" grep -qxF \
  "$two_qt This session uses the Breeze widget style $way" "$N"
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root
XDGDATA=

# ---------- (d) PlasmaFusion window decoration ABI guard (#305) ----------

# d1: missing system built-against/decoration record holds decoration across login and deploy.
make_home "$BASE/d1"
S=$H/.local/state/plasma-fusion/gate
N=$S/notify
gate deploy >/dev/null 2>&1
rm -f "$DECO_RECORD" "$S/cache"
check "d1: missing record fails decoration-ok" not decoration_ok
check "d1: decoration-ok does not create cache" [ ! -e "$S/cache" ]
gate check >"$BASE/d1.check"
check "d1: check reports versions=changed on missing record" grep -q 'versions=changed' "$BASE/d1.check"
gate login
check "d1: missing record switches decoration to Aurorae" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
check "d1: missing record holds decoration" grep -qxF 'held=decoration' "$S/status"
check "d1: missing record marks status versions=changed" grep -qxF 'versions=changed' "$S/status"
check "d1: notice names missing decoration record" grep -qF 'built-against/decoration record is missing' "$N"
check "d1: notice keeps recovery tool advice" grep -qF 'To check and switch back, run' "$N"
gate deploy >/dev/null 2>&1
check "d1: deploy keeps decoration held without system record" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
decoration_build 6.7.5 6.11.2
check "d1: restored record passes decoration-ok" decoration_ok
gate login
check "d1: restored record brings compiled decoration back" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
check "d1: hold cleared once restored" [ ! -e "$S/off" ]

# d2: user-dir record ignored (including symlink alias and relative path), conflicting system
# records rejected, and malformed/duplicate/NUL records rejected.
make_home "$BASE/d2"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
share=$H/.local/share
mkdir -p "$share/plasma-fusion/built-against"
cp "$DECO_RECORD" "$share/plasma-fusion/built-against/decoration"
ln -s "$share" "$H/alias"
for XDGDATA in "$share" "$H/alias" "$share/./"; do
  check "d2: user decoration record in XDG_DATA_DIRS rejected: $XDGDATA" not decoration_ok
done
XDGDATA=relative
ln -s "$BASE/xdg-data" "$H/relative"
relative_deco() (cd "$H" && not decoration_ok)
check "d2: relative system path rejected" relative_deco
XDGDATA=$H/alias
gate login
check "d2: user-only record holds decoration" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
decoration_build 6.7.4 6.11.2
XDGDATA=$share:$BASE/xdg-data
check "d2: user record cannot mask stale system record" not decoration_ok
decoration_build 6.7.5 6.11.2
check "d2: user entry ignored beside matching system record" decoration_ok
mkdir -p "$BASE/d2-conflict/plasma-fusion/built-against"
cp "$DECO_RECORD" "$BASE/d2-conflict/plasma-fusion/built-against/decoration"
XDGDATA=$BASE/d2-conflict:$BASE/xdg-data
check "d2: conflicting system records rejected by decoration-ok" not decoration_ok
gate login
check "d2: conflicting system records keep decoration held" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
XDGDATA=
for record in 'qt=6.11.2' 'kdecoration=6.7.5' 'kdecoration=6.7\nqt=6.11.2' \
    'kdecoration=6.7.5.pf1\nqt=6.11.2' 'kdecoration=6.7.5,6.7.4\nqt=6.11.2' \
    'kdecoration=6.7.5\nkdecoration=6.7.5\nqt=6.11.2' 'kdecoration=\nkdecoration=6.7.5\nqt=6.11.2' \
    'kdecoration=6.7.5\nqt=6.11.2\nqt=6.11.2' 'kdecoration=6.7.5\nqt=6.11.2\0' \
    'kdecoration=6.7.5\nqt=6.11.2\nextra=1'; do
  printf '%b\n' "$record" >"$DECO_RECORD"
  check "d2: refuse malformed record $record" not decoration_ok
  gate login
  check "d2: malformed record $record keeps decoration held" \
    [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
done
decoration_build 6.7.5 6.11.2
gate login
check "d2: valid system record restores compiled decoration" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]

# d3: stale kdecoration full lifecycle on rpm (zero extra queries, deploy keeps hold, rebuild restores).
make_home "$BASE/d3"
S=$H/.local/state/plasma-fusion/gate
N=$S/notify
TOOL=$H/deploy/tools/device/fusion-config.sh
mkdir -p "${TOOL%/*}" && : >"$TOOL"
gate deploy >/dev/null 2>&1
orig=$(sums)
FAKE="kdecoration=6.8.0"
check "d3: stale kdecoration fails decoration-ok" not decoration_ok
n=$(wc -l <"$BASE/rpm-calls")
gate login
check "d3: stale kdecoration switches decoration to Aurorae" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
check "d3: stale kdecoration runs zero extra rpm queries (cached)" \
  [ "$(wc -l <"$BASE/rpm-calls")" -le "$((n + 1))" ]
why_kdec='The Plasma Fusion window decoration was built for KDecoration 6.7.5, and KDecoration 6.8.0 is installed.'
check "d3: first login notice names changed kdecoration and decoration mismatch" \
  grep -qF "$why_kdec" "$N"
check "d3: first login notice gives Fedora recovery advice for decoration" \
  grep -qF 'The Aurorae title bars stay until a Plasma Fusion update built for KDecoration 6.8.0.' "$N"
gate deploy >"$BASE/d3.deploy" 2>&1
check "d3: deploy records kdecoration=6.8.0 as tested" grep -qxF 'pkg kdecoration=6.8.0' "$S/tested"
check "d3: deploy restores lockscreen but keeps stale decoration on Aurorae" \
  bash -c '[ -f "$1" ] && [ "$2" = org.kde.kwin.aurorae.v2 ]' _ \
  "$H/.config/$DROPIN_REL" "$(keff kwinrc org.kde.kdecoration2 library)"
check "d3: deploy output explains decoration recovery" \
  grep -qF 'a Plasma Fusion update built for KDecoration 6.8.0' "$BASE/d3.deploy"
check "d3: status holds only decoration" grep -qxF 'held=decoration' "$S/status"
check "d3: status marks versions=changed" grep -qxF 'versions=changed' "$S/status"
gate login
want_d3="$why_kdec This session uses the Aurorae title bars until a Plasma Fusion update built for KDecoration 6.8.0."
check "d3: post-deploy login shows decoration-only notice without fusion-config.sh" grep -qxF "$want_d3" "$N"
check "d3: post-deploy notice omits fusion-config.sh" not grep -qF 'fusion-config.sh' "$N"
rm -f "$N"
gate deploy >/dev/null 2>&1
gate login
check "d3: repeated deploy does not repeat delivered notice" [ ! -e "$N" ]
decoration_build 6.8.0 6.11.2
check "d3: matching rebuild passes decoration-ok" decoration_ok
gate login
check "d3: matching rebuild restores compiled decoration" [ "$(sums)" = "$orig" ]
check "d3: matching rebuild clears off and notified" \
  bash -c '[ ! -e "$1/off" ] && [ ! -e "$1/notified" ]' _ "$S"
check "d3: status is tested again" grep -qxF 'versions=tested' "$S/status"
FAKE='' TOOL=''

# d4: stale qt, simultaneous kdecoration+qt mismatch, and full-profile kwin!=kdecoration (#194).
make_home "$BASE/d4"
S=$H/.local/state/plasma-fusion/gate
N=$S/notify
gate deploy >/dev/null 2>&1
FAKE="qt6-qtbase=6.11.3"
check "d4: stale qt fails decoration-ok" not decoration_ok
gate deploy >/dev/null 2>&1
check "d4: deploy keeps decoration held on Qt mismatch" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
gate login
check "d4: Qt-only mismatch notice names both Qt versions" grep -qxF \
  'The Plasma Fusion window decoration was built for Qt 6.11.2, and Qt 6.11.3 is installed. This session uses the Aurorae title bars until a Plasma Fusion update built for Qt 6.11.3.' "$N"
FAKE="kdecoration=6.8.0 qt6-qtbase=6.11.3"
gate deploy >/dev/null 2>&1
gate login
check "d4: combined kdecoration+qt mismatch names both dependencies" grep -qxF \
  'The Plasma Fusion window decoration was built for KDecoration 6.7.5 and Qt 6.11.2, and KDecoration 6.8.0 and Qt 6.11.3 are installed. This session uses the Aurorae title bars until a Plasma Fusion update built for KDecoration 6.8.0 and Qt 6.11.3.' "$N"
decoration_build 6.8.0 6.11.3
gate login
check "d4: matching kdecoration+qt rebuild restores compiled decoration" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
# Full-profile divergence (#194): kwin=6.8.2 pinned while distro kdecoration=6.8.4.
FAKE="kwin=6.8.2 kdecoration=6.8.4"
navigation_build 6.8.2
decoration_build 6.8.4 6.11.2
check "d4: full-profile kwin!=kdecoration still passes decoration-ok" decoration_ok
gate deploy >/dev/null 2>&1
check "d4: full-profile kwin!=kdecoration keeps compiled decoration active" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
FAKE=''

# d5: Debian/Ubuntu (dpkg): +dfsg/+ds/+repack accepted, +really rejected, multi-version lists rejected.
make_home "$BASE/d5"
S=$H/.local/state/plasma-fusion/gate
N=$S/notify
navigation_build 6.7.4
decoration_build 6.7.4 6.11.2
RPM='' FAKEBIN=$FB/dpkg ROOT=$BASE/root-dpkg-deco
dpkg_status 6.7.4
gate deploy >/dev/null 2>&1
check "d5: dpkg +dfsg matches qt=6.11.2" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
for suffix in ds1 repack2; do
  dpkg_status 6.7.4
  sed -i "s/^installed qt6-base=.*/installed qt6-base=6.11.2+$suffix-1/" "$FB/dpkg/lines"
  check "d5: dpkg +$suffix passes decoration-ok" decoration_ok
done
dpkg_status 6.7.4
sed -i 's/^installed qt6-base=.*/installed qt6-base=6.11.2+really6.11.1+dfsg-1/' "$FB/dpkg/lines"
check "d5: dpkg +really fails decoration-ok" not decoration_ok
gate deploy >/dev/null 2>&1
gate login
check "d5: dpkg +really holds decoration on Aurorae" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
check "d5: dpkg +really explains plain release rule for Qt" grep -qF \
  'For the window decoration, the login check accepts only plain release numbers for Qt.' "$N"
check "d5: dpkg +really advises compatible Qt release, not rebuild" grep -qF \
  'until the login check can verify a compatible Qt release.' "$N"
# Multi-version kdecoration list on dpkg.
dpkg_status 6.7.4
echo 'installed kdecoration=4:6.7.5-1' >>"$FB/dpkg/lines"
check "d5: multi-version kdecoration fails decoration-ok" not decoration_ok
gate deploy >/dev/null 2>&1
gate login
check "d5: multi-version kdecoration notice names both versions" grep -qxF \
  'The Plasma Fusion window decoration was built for KDecoration 6.7.4, and KDecoration 6.7.4 and 6.7.5 are installed at once. This session uses the Aurorae title bars until one KDecoration version is installed and Plasma Fusion is built for it.' "$N"
# Multi-version qt list on dpkg.
dpkg_status 6.7.4
echo 'installed qt6-base=6.11.3+dfsg-1' >>"$FB/dpkg/lines"
check "d5: multi-version qt fails decoration-ok" not decoration_ok
gate deploy >/dev/null 2>&1
gate login
check "d5: multi-version qt notice names both versions" grep -qxF \
  'The Plasma Fusion window decoration was built for Qt 6.11.2, and Qt 6.11.2 and 6.11.3 are installed at once. This session uses the Aurorae title bars until one Qt version is installed and Plasma Fusion is built for it.' "$N"
# Single mismatch on dpkg.
dpkg_status 6.7.4
sed -i 's/^installed kdecoration=.*/installed kdecoration=4:6.7.5-1/' "$FB/dpkg/lines"
gate deploy >/dev/null 2>&1
gate login
check "d5: single kdecoration mismatch on dpkg gives channel wording" grep -qxF \
  'The Plasma Fusion window decoration was built for KDecoration 6.7.4, and KDecoration 6.7.5 is installed. This session uses the Aurorae title bars until Plasma Fusion is built for KDecoration 6.7.5.' "$N"
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root

# d6: channel-aware deco_way on Arch AUR, Arch full profile (including cached login), non-full
# kwin-fusion, NixOS, and untested Plasma series.
make_home "$BASE/d6-aur"
S=$H/.local/state/plasma-fusion/gate
N=$S/notify
RPM='' FAKEBIN=$FB/pacman ROOT=$BASE/root-pacman-deco
mkdir -p "$ROOT/var/lib/pacman/local/kdecoration-6.7.5-1"
pacman_versions 6.7.5
gate deploy >/dev/null 2>&1
sed -i 's/^kdecoration .*/kdecoration 6.8.0-1/' "$FB/pacman/versions"
touch -d "@$((EPOCHSECONDS + 60))" "$ROOT/var/lib/pacman/local"
gate deploy >/dev/null 2>&1
gate login
check "d6: Arch AUR advises yay rebuild of plasma-fusion-decoration" grep -qxF \
  'The Plasma Fusion window decoration was built for KDecoration 6.7.5, and KDecoration 6.8.0 is installed. This session uses the Aurorae title bars until plasma-fusion-decoration is rebuilt for KDecoration 6.8.0 (for example yay -S --rebuild plasma-fusion-decoration).' "$N"

make_home "$BASE/d6-full"
S=$H/.local/state/plasma-fusion/gate
N=$S/notify
pacman_versions 6.7.5
sed -i -e 's/^kwin .*/kwin-fusion 6.7.5.pf1-157/' -e 's/^kdecoration .*/kdecoration 6.8.0-1/' "$FB/pacman/versions"
touch -d "@$((EPOCHSECONDS + 120))" "$ROOT/var/lib/pacman/local"
gate deploy >/dev/null 2>&1
: >"$FB/pacman/calls"
gate login
check "d6: Arch full profile advises full-profile repository update" grep -qxF \
  "The Plasma Fusion window decoration was built for KDecoration 6.7.5, and KDecoration 6.8.0 is installed. This session uses the Aurorae title bars until the full profile's repository has plasma-fusion-decoration built for KDecoration 6.8.0 (update with sudo pacman -Syu)." "$N"
check "d6: Arch full profile omits yay rebuild" not grep -qF 'yay -S --rebuild' "$N"
check "d6: Arch full profile cached login asks pacman nothing" [ ! -s "$FB/pacman/calls" ]
# Non-full kwin-fusion (pkgrel < 101) keeps AUR rebuild wording.
sed -i 's/^kwin-fusion .*/kwin-fusion 6.7.5.pf1-1/' "$FB/pacman/versions"
touch -d "@$((EPOCHSECONDS + 180))" "$ROOT/var/lib/pacman/local"
rm -f "$N"
gate login
check "d6: non-full kwin-fusion keeps AUR rebuild advice" \
  grep -qF 'yay -S --rebuild plasma-fusion-decoration' "$N"

make_home "$BASE/d6-nix"
S=$H/.local/state/plasma-fusion/gate
N=$S/notify
navigation_build 6.6.6
decoration_build 6.6.5 6.11.2
RPM='' FAKEBIN='' ROOT=$BASE/root-nix-deco
nix_system 1 6.6.6
gate deploy >/dev/null 2>&1
gate login
check "d6: NixOS gives generic Plasma Fusion build advice" grep -qxF \
  'The Plasma Fusion window decoration was built for KDecoration 6.6.5, and KDecoration 6.6.6 is installed. This session uses the Aurorae title bars until Plasma Fusion is built for KDecoration 6.6.6.' "$N"
RPM=$BASE/fake-rpm FAKEBIN='' ROOT=$BASE/root

# Untested Plasma series overrides KDecoration rebuild advice and fails decoration-ok.
make_home "$BASE/d6-untested"
S=$H/.local/state/plasma-fusion/gate
N=$S/notify
TESTED=$BASE/d6-tested.txt
printf '6.7\n' >"$TESTED"
FAKE="kwin=6.8.0 kscreenlocker=6.8.0 kdecoration=6.8.0"
navigation_build 6.8.0
decoration_build 6.8.0 6.11.2
check "d6: untested series fails decoration-ok even with matching build" not decoration_ok
decoration_build 6.7.5 6.11.2
gate deploy >/dev/null 2>&1
gate login
check "d6: untested series decoration waits for Plasma 6.8 update" grep -qF \
  'The Aurorae title bars stay until a Plasma Fusion update that supports Plasma 6.8.' "$N"
check "d6: untested series omits standalone KDecoration build advice" \
  not grep -qF 'built for KDecoration 6.8.0' "$N"
TESTED='' FAKE=''

# d7: user explicitly switched to Breeze during ABI hold -> preserved on rebuild.
make_home "$BASE/d7"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
FAKE="kdecoration=6.8.0"
gate login
check "d7: stale kdecoration switches to Aurorae" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.kwin.aurorae.v2 ]
kw kwinrc org.kde.kdecoration2 library org.kde.breeze
kw kwinrc org.kde.kdecoration2 theme Breeze
decoration_build 6.8.0 6.11.2
gate deploy >/dev/null 2>&1
check "d7: explicit Breeze choice survives matching rebuild" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.breeze ]
check "d7: decoration hold cleared after explicit user choice" \
  bash -c '! grep -q "^decoration" "$1" 2>/dev/null' _ "$S/off"
FAKE=''

# d8: independent simultaneous holds with style and navigation, plus inactive un-held decoration.
make_home "$BASE/d8"
S=$H/.local/state/plasma-fusion/gate
N=$S/notify
kwd kdeglobals KDE widgetStyle PlasmaFusion
mkdir -p "$BASE/d8-data/plasma-fusion/built-against"
printf 'kf=6.31.0\nqt=6.11.2\n' >"$BASE/d8-data/plasma-fusion/built-against/style"
XDGDATA=$BASE/d8-data:$BASE/xdg-data
export PF_GATE_KF_VERSION=6.31.0
FAKE="kdecoration=6.8.0 qt6-qtbase=6.11.3"
navigation_build 6.7.4
gate deploy >/dev/null 2>&1
gate login
check "d8: all three compiled parts held simultaneously" \
  grep -qxF 'held=decoration style navigation' "$S/status"
check "d8: notice explains decoration, style and navigation recovery" \
  bash -c 'grep -qF "KDecoration 6.8.0 and Qt 6.11.3" "$1" && grep -qF "built for Qt 6.11.3" "$1" && grep -qi "rebuild.*navigation.*6.7.5" "$1"' _ "$N"
decoration_build 6.8.0 6.11.3
gate login
check "d8: rebuilding decoration restores only decoration" \
  bash -c '[ "$1" = org.plasmafusion.decoration ] && grep -qxF "held=style navigation" "$2"' _ \
  "$(keff kwinrc org.kde.kdecoration2 library)" "$S/status"
navigation_build 6.7.5
gate login
check "d8: rebuilding navigation restores only navigation" \
  bash -c '[ "$1" = true ] && grep -qxF "held=style" "$2"' _ \
  "$(get kwinrc Plugins plasmafusion_navigationEnabled)" "$S/status"
printf 'kf=6.31.0\nqt=6.11.3\n' >"$BASE/d8-data/plasma-fusion/built-against/style"
gate login
check "d8: rebuilding style clears all holds" \
  bash -c '[ "$1" = PlasmaFusion ] && [ ! -e "$2/off" ] && grep -qxF "versions=tested" "$2/status"' _ \
  "$(keff kdeglobals KDE widgetStyle)" "$S"
# Inactive un-held decoration with stale record does not set versions=changed.
kw kwinrc org.kde.kdecoration2 library org.kde.breeze
kw kwinrc org.kde.kdecoration2 theme Breeze
decoration_build 6.7.4 6.11.2
gate check >"$BASE/d8.inactive.check"
gate login
check "d8: inactive un-held decoration keeps Breeze" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.breeze ]
check "d8: inactive un-held decoration avoids versions=changed" \
  bash -c '! grep -q "versions=changed" "$1" && { [ ! -e "$2" ] || ! grep -q "^versions=changed" "$2"; }' _ \
  "$BASE/d8.inactive.check" "$S/status"
FAKE='' XDGDATA=''
unset PF_GATE_KF_VERSION

# d9: Aurorae missing -> org.kde.breeze fallback + accurate notice ("the Breeze title bars") + restore.
make_home "$BASE/d9"
S=$H/.local/state/plasma-fusion/gate
N=$S/notify
rm -rf "$H/.local/share/aurorae/themes"
gate deploy >/dev/null 2>&1
FAKE="kdecoration=6.8.0"
gate deploy >/dev/null 2>&1
gate login
check "d9: missing Aurorae falls back to org.kde.breeze" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.kde.breeze ]
check "d9: notice names the Breeze title bars (not Aurorae)" \
  bash -c 'grep -qF "This session uses the Breeze title bars until a Plasma Fusion update built for KDecoration 6.8.0." "$1" && ! grep -qF "Aurorae" "$1"' _ "$N"
decoration_build 6.8.0 6.11.2
gate login
check "d9: matching rebuild restores compiled decoration from Breeze fallback" \
  [ "$(keff kwinrc org.kde.kdecoration2 library)" = org.plasmafusion.decoration ]
check "d9: hold cleared after Breeze fallback restore" [ ! -e "$S/off" ]
FAKE=''

# d10: PF_GATE_DECORATION_RECORD hook and decoration-ok empty HOME behavior.
make_home "$BASE/d10"
mkdir -p "$BASE/d10-rec"
printf 'kdecoration=6.7.5\nqt=6.11.2\n' >"$BASE/d10-rec/good"
printf 'kdecoration=6.7.4\nqt=6.11.2\n' >"$BASE/d10-rec/stale"
PF_GATE_DECORATION_RECORD=$BASE/d10-rec/good
check "d10: PF_GATE_DECORATION_RECORD good passes decoration-ok" decoration_ok
PF_GATE_DECORATION_RECORD=$BASE/d10-rec/stale
check "d10: PF_GATE_DECORATION_RECORD stale fails decoration-ok" not decoration_ok
PF_GATE_DECORATION_RECORD=
check "d10: decoration-ok fails with empty HOME" \
  not env -i HOME="" PATH="$SYSBIN" bash "$ENGINE" decoration-ok
decoration_build 6.7.5 6.11.2

# ---------- (g) GTK 3 / GTK 4 plasma-fusion.css import under another Global Theme ----------
# g1: switching to Breeze or "My previous desktop" comments out @import 'plasma-fusion.css';
# while keeping colors.css and custom user rules byte-for-byte intact; switching back restores it.
make_home "$BASE/g1"
S=$H/.local/state/plasma-fusion/gate
mkdir -p "$H/.config/gtk-3.0" "$H/.config/gtk-4.0"
cat >"$H/.config/gtk-3.0/gtk.css" <<'EOF'
@import 'colors.css';
@import 'plasma-fusion.css';
/* User customization */
window { margin: 2px; }
EOF
cat >"$H/.config/gtk-4.0/gtk.css" <<'EOF'
@import 'colors.css';
@import "plasma-fusion.css";
button.custom { padding: 4px; }
EOF
cp "$H/.config/gtk-3.0/gtk.css" "$BASE/g1.gtk3.orig"
cp "$H/.config/gtk-4.0/gtk.css" "$BASE/g1.gtk4.orig"
gate deploy >/dev/null 2>&1
check "g1: Fusion deploy keeps gtk-3.0/gtk.css untouched" cmp -s "$H/.config/gtk-3.0/gtk.css" "$BASE/g1.gtk3.orig"
check "g1: Fusion deploy keeps gtk-4.0/gtk.css untouched" cmp -s "$H/.config/gtk-4.0/gtk.css" "$BASE/g1.gtk4.orig"
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate check >"$BASE/g1.check"
check "g1: dry check reports gtk-3.0/gtk.css change" grep -qF "would disable plasma-fusion.css import in $H/.config/gtk-3.0/gtk.css" "$BASE/g1.check"
check "g1: dry check reports gtk-4.0/gtk.css change" grep -qF "would disable plasma-fusion.css import in $H/.config/gtk-4.0/gtk.css" "$BASE/g1.check"
check "g1: dry check does not edit gtk-3.0/gtk.css" cmp -s "$H/.config/gtk-3.0/gtk.css" "$BASE/g1.gtk3.orig"
check "g1: dry check leaves no hold" [ ! -e "$S/off" ]
gate login
check "g1: Breeze comments out gtk-3.0 plasma-fusion.css import" grep -qxF "/* plasma-fusion-gate: @import 'plasma-fusion.css'; */" "$H/.config/gtk-3.0/gtk.css"
check "g1: Breeze removes active gtk-3.0 plasma-fusion.css import" not grep -qxF "@import 'plasma-fusion.css';" "$H/.config/gtk-3.0/gtk.css"
check "g1: Breeze keeps gtk-3.0 colors.css import" grep -qxF "@import 'colors.css';" "$H/.config/gtk-3.0/gtk.css"
check "g1: Breeze keeps gtk-3.0 custom user rule" grep -qxF "window { margin: 2px; }" "$H/.config/gtk-3.0/gtk.css"
check "g1: Breeze comments out double-quoted gtk-4.0 import" grep -qxF '/* plasma-fusion-gate: @import "plasma-fusion.css"; */' "$H/.config/gtk-4.0/gtk.css"
check "g1: Breeze keeps gtk-4.0 custom user rule" grep -qxF "button.custom { padding: 4px; }" "$H/.config/gtk-4.0/gtk.css"
check "g1: status lists gtkcss as held" grep -q '^held=.*gtkcss' "$S/status"
check "g1: no notification for theme switch" [ ! -e "$S/notify" ]
gate login
check "g1: repeated login under Breeze keeps gtk-3.0 held" grep -qxF "/* plasma-fusion-gate: @import 'plasma-fusion.css'; */" "$H/.config/gtk-3.0/gtk.css"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "g1: back to Fusion restores gtk-3.0/gtk.css byte-for-byte" cmp -s "$H/.config/gtk-3.0/gtk.css" "$BASE/g1.gtk3.orig"
check "g1: back to Fusion restores gtk-4.0/gtk.css byte-for-byte" cmp -s "$H/.config/gtk-4.0/gtk.css" "$BASE/g1.gtk4.orig"
check "g1: gtkcss hold cleared after restore" bash -c '! grep -q "^gtkcss" "$1" 2>/dev/null' _ "$S/off"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.previous.desktop
gate login
check "g1: previous desktop theme disables gtk-3.0 import" grep -qxF "/* plasma-fusion-gate: @import 'plasma-fusion.css'; */" "$H/.config/gtk-3.0/gtk.css"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.light.desktop
gate deploy >/dev/null 2>&1
check "g1: deploy on Fusion Light restores gtk-3.0/gtk.css" cmp -s "$H/.config/gtk-3.0/gtk.css" "$BASE/g1.gtk3.orig"
check "g1: deploy on Fusion Light restores gtk-4.0/gtk.css" cmp -s "$H/.config/gtk-4.0/gtk.css" "$BASE/g1.gtk4.orig"

# g2: user manually re-enables plasma-fusion.css under Breeze -> respected (kept), restored cleanly on Fusion.
make_home "$BASE/g2"
S=$H/.local/state/plasma-fusion/gate
mkdir -p "$H/.config/gtk-3.0" "$H/.config/gtk-4.0"
printf "@import 'colors.css';\n@import 'plasma-fusion.css';\n" >"$H/.config/gtk-3.0/gtk.css"
printf "@import 'colors.css';\n@import 'plasma-fusion.css';\n" >"$H/.config/gtk-4.0/gtk.css"
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
printf "@import 'colors.css';\n@import 'plasma-fusion.css';\n" >"$H/.config/gtk-3.0/gtk.css"
gate login
gate login
check "g2: user re-enabled gtk-3.0 import stays active under Breeze" grep -qxF "@import 'plasma-fusion.css';" "$H/.config/gtk-3.0/gtk.css"
check "g2: kept record recorded for gtkcss" grep -q '^gtkcss	theme	kept' "$S/off"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "g2: back to Fusion keeps gtk-3.0 active" grep -qxF "@import 'plasma-fusion.css';" "$H/.config/gtk-3.0/gtk.css"
check "g2: back to Fusion restores gtk-4.0 import" grep -qxF "@import 'plasma-fusion.css';" "$H/.config/gtk-4.0/gtk.css"
check "g2: all gtkcss records cleared" bash -c '! grep -q "^gtkcss" "$1" 2>/dev/null' _ "$S/off"

# g3: user removes gate marker or deletes gtk-4.0/gtk.css while away -> left untouched on switch back.
make_home "$BASE/g3"
S=$H/.local/state/plasma-fusion/gate
mkdir -p "$H/.config/gtk-3.0" "$H/.config/gtk-4.0"
printf "@import 'colors.css';\n@import 'plasma-fusion.css';\n" >"$H/.config/gtk-3.0/gtk.css"
printf "@import 'plasma-fusion.css';\n" >"$H/.config/gtk-4.0/gtk.css"
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
printf "@import 'colors.css';\n/* my own theme */\n" >"$H/.config/gtk-3.0/gtk.css"
rm -f "$H/.config/gtk-4.0/gtk.css"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "g3: edited gtk-3.0/gtk.css left untouched without re-adding import" not grep -q "plasma-fusion.css" "$H/.config/gtk-3.0/gtk.css"
check "g3: deleted gtk-4.0/gtk.css not recreated" [ ! -e "$H/.config/gtk-4.0/gtk.css" ]
check "g3: gtkcss hold cleared" bash -c '! grep -q "^gtkcss" "$1" 2>/dev/null' _ "$S/off"

# g4: url('plasma-fusion.css') syntax + failed write retries cleanly on next login.
make_home "$BASE/g4"
S=$H/.local/state/plasma-fusion/gate
mkdir -p "$H/.config/gtk-3.0"
printf "@import url('plasma-fusion.css');\n" >"$H/.config/gtk-3.0/gtk.css"
cp "$H/.config/gtk-3.0/gtk.css" "$BASE/g4.orig"
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
mkdir "$H/.config/gtk-3.0/gtk.css.pf-gate.tmp"
gate login
check "g4: failed gtkcss edit marks pending" grep -qxF '# pending=gtkcss' "$S/off"
check "g4: failed edit leaves original untouched" cmp -s "$H/.config/gtk-3.0/gtk.css" "$BASE/g4.orig"
rmdir "$H/.config/gtk-3.0/gtk.css.pf-gate.tmp"
gate login
check "g4: retry disables url() import" grep -qxF "/* plasma-fusion-gate: @import url('plasma-fusion.css'); */" "$H/.config/gtk-3.0/gtk.css"
check "g4: retry clears pending" not grep -qxF '# pending=gtkcss' "$S/off"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "g4: url() import restored byte-for-byte" cmp -s "$H/.config/gtk-3.0/gtk.css" "$BASE/g4.orig"

# g5: tampered gtkcss record pointing outside gtk-{3,4}.0/gtk.css is rejected.
make_home "$BASE/g5"
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
printf "/* plasma-fusion-gate: @import 'plasma-fusion.css'; */\n" >"$H/.config/evil.css"
printf 'gtkcss\ttheme\tgtkcss\tevil.css\t-\t-\t=active\t=commented\t-\n' >"$S/off"
gate login
check "g5: tampered gtkcss path is never edited" grep -qxF "/* plasma-fusion-gate: @import 'plasma-fusion.css'; */" "$H/.config/evil.css"

# g6: @import inside an existing multiline CSS /* ... */ comment is untouched, while a real
# active @import after a closed comment or string containing "/*" is still gated and restored.
make_home "$BASE/g6"
S=$H/.local/state/plasma-fusion/gate
mkdir -p "$H/.config/gtk-3.0" "$H/.config/gtk-4.0"
cat >"$H/.config/gtk-3.0/gtk.css" <<'EOF'
@import 'colors.css';
/* disabled by user:
@import 'plasma-fusion.css';
window { background: red; }
*/
EOF
cat >"$H/.config/gtk-4.0/gtk.css" <<'EOF'
@import 'colors.css';
/* user note:
@import 'plasma-fusion.css';
still commented
*/
window { content: "/* not a comment"; }
@import 'plasma-fusion.css';
EOF
cp "$H/.config/gtk-3.0/gtk.css" "$BASE/g6.gtk3.orig"
cp "$H/.config/gtk-4.0/gtk.css" "$BASE/g6.gtk4.orig"
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "g6: commented-out gtk-3.0 import is left byte-for-byte untouched" cmp -s "$H/.config/gtk-3.0/gtk.css" "$BASE/g6.gtk3.orig"
check "g6: commented-out gtk-3.0 import creates no gtk-3.0 record" bash -c '! grep -q "gtk-3\.0/gtk\.css" "$1" 2>/dev/null' _ "$S/off"
check "g6: gtk-4.0 inner commented import stays untouched" \
  bash -c 'awk "NR==3 && \$0 == \"@import '\''plasma-fusion.css'\'';\" { ok=1 } END { exit(ok ? 0 : 1) }" "$1"' _ "$H/.config/gtk-4.0/gtk.css"
check "g6: gtk-4.0 active import after string with /* is commented out" \
  grep -qxF "/* plasma-fusion-gate: @import 'plasma-fusion.css'; */" "$H/.config/gtk-4.0/gtk.css"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "g6: back to Fusion keeps gtk-3.0 byte-for-byte untouched" cmp -s "$H/.config/gtk-3.0/gtk.css" "$BASE/g6.gtk3.orig"
check "g6: back to Fusion restores gtk-4.0 byte-for-byte" cmp -s "$H/.config/gtk-4.0/gtk.css" "$BASE/g6.gtk4.orig"

# g7: preserve import leading/trailing whitespace, preserve unterminated final line (no extra
# newline), and retain restore record for retry when a held gtk.css is temporarily unreadable.
make_home "$BASE/g7"
S=$H/.local/state/plasma-fusion/gate
mkdir -p "$H/.config/gtk-3.0" "$H/.config/gtk-4.0"
printf "@import 'colors.css';\n  @import 'plasma-fusion.css';  \nwindow { color: red; }" >"$H/.config/gtk-3.0/gtk.css"
printf "\t@import 'plasma-fusion.css';\t" >"$H/.config/gtk-4.0/gtk.css"
cp "$H/.config/gtk-3.0/gtk.css" "$BASE/g7.gtk3.orig"
cp "$H/.config/gtk-4.0/gtk.css" "$BASE/g7.gtk4.orig"
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "g7: Breeze preserves leading/trailing whitespace inside gtk-3.0 marker" \
  grep -qxF "/* plasma-fusion-gate:   @import 'plasma-fusion.css';   */" "$H/.config/gtk-3.0/gtk.css"
check "g7: Breeze does not append newline to unterminated gtk-3.0 final line" \
  [ "$(tail -c 1 "$H/.config/gtk-3.0/gtk.css")" = "}" ]
check "g7: Breeze does not append newline to unterminated single-line gtk-4.0" \
  [ "$(tail -c 1 "$H/.config/gtk-4.0/gtk.css")" = "/" ]
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
block_read "$H/.config/gtk-3.0/gtk.css"
gate login
check "g7: unreadable gtk-3.0 retains gtkcss hold for retry" grep -q '^gtkcss	theme	gtkcss	gtk-3.0/gtk.css' "$S/off"
check "g7: readable gtk-4.0 still restores byte-for-byte without trailing newline" \
  cmp -s "$H/.config/gtk-4.0/gtk.css" "$BASE/g7.gtk4.orig"
unblock_read "$H/.config/gtk-3.0/gtk.css"
gate login
check "g7: readable retry restores indented gtk-3.0 and unterminated final line byte-for-byte" \
  cmp -s "$H/.config/gtk-3.0/gtk.css" "$BASE/g7.gtk3.orig"
check "g7: retry clears gtkcss hold after restore" bash -c '! grep -q "^gtkcss" "$1" 2>/dev/null' _ "$S/off"

# ---------- shadowcsd: opt-in Plasma 6.8 Style::Shadow rules ----------

SC_CHR=50467368-6164-4f77-8001-6368726f6d69
SC_STM=50467368-6164-4f77-8002-737465616d63
write_sc_versions() { # VER
  cat >"$BASE/versions" <<EOF
plasma-workspace=$1
plasma-desktop=$1
kwin=$1
kscreenlocker=$1
libplasma=$1
kdecoration=$1
qt6-qtbase=6.11.2
qt6-qtdeclarative=6.11.2
EOF
}
write_sc_rules() { # FILE [MODE: migrated|only|legacy]
  local file=$1 mode=${2:-migrated}
  if [ "$mode" = only ]; then
    cat >"$file" <<EOF
[$SC_CHR]
Description=Plasma Fusion: Drop shadow for Chromium browsers
Enabled=true
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=^(?i)(google-chrome|com\\\\.google\\\\.Chrome)\$
wmclassmatch=3

[$SC_STM]
Description=Plasma Fusion: Drop shadow for Steam
Enabled=true
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=^(?i)(steam|com\\\\.valvesoftware\\\\.Steam)\$
wmclassmatch=3

[General]
Order=$SC_CHR,$SC_STM
EOF
  elif [ "$mode" = legacy ]; then
    cat >"$file" <<EOF
[1]
Description=Legacy user rule
noborder=true
noborderrule=3
wmclass=kcalc
wmclassmatch=2

[$SC_CHR]
Description=Plasma Fusion: Drop shadow for Chromium browsers
Enabled=true
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=^(?i)(google-chrome|com\\\\.google\\\\.Chrome)\$
wmclassmatch=3

[$SC_STM]
Description=Plasma Fusion: Drop shadow for Steam
Enabled=true
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=^(?i)(steam|com\\\\.valvesoftware\\\\.Steam)\$
wmclassmatch=3

[General]
count=1
rules=1,$SC_CHR,$SC_STM
Order=1,$SC_CHR,$SC_STM
EOF
  else
    cat >"$file" <<EOF
[user-1]
Description=User custom rule
wmclass=kcalc
wmclassmatch=1

[$SC_CHR]
# Custom user comment kept verbatim
Description=Plasma Fusion: Drop shadow for Chromium browsers
Enabled=true
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=^(?i)(google-chrome|com\\\\.google\\\\.Chrome)\$
wmclassmatch=3

[$SC_STM]
Description=Plasma Fusion: Drop shadow for Steam
Enabled=true
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=^(?i)(steam|com\\\\.valvesoftware\\\\.Steam)\$
wmclassmatch=3

[General]
Order=user-1,$SC_CHR,$SC_STM
EOF
  fi
}

make_sc_home() { # DIR VER
  write_sc_versions "$2"
  make_home "$1"
  decoration_build "$2" 6.11.2
  navigation_build "$2"
}

cp "$BASE/versions" "$BASE/versions.pre-sc"
cp "$DECO_RECORD" "$BASE/deco.pre-sc"
cp "$NAV_RECORD" "$BASE/nav.pre-sc"

# sc1: Plasma 6.8 + Breeze switch saves verbatim blocks, strips cleanly, preserves user rule added
#      under Breeze, and restores at END of Order= on return to Plasma Fusion.
make_sc_home "$BASE/sc1" 6.8.4
S=$H/.local/state/plasma-fusion/gate
kw plasmafusionrc Decoration ShadowCsd true
write_sc_rules "$H/.config/kwinrulesrc" migrated
gate deploy >/dev/null 2>&1
gate login
check "sc1: Plasma 6.8 Fusion login keeps shadowcsd rules intact" \
  test "$(kread kwinrulesrc General Order)" = "user-1,$SC_CHR,$SC_STM"
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
kw kwinrc org.kde.kdecoration2 library org.kde.breeze
gate login
check "sc1: Breeze switch holds shadowcsd in gate/off" grep -q "^shadowcsd	theme	shadowcsd	$SC_CHR" "$S/off"
check "sc1: Breeze saves verbatim Chromium block with backslashes" \
  bash -c 'grep -qF "# Custom user comment kept verbatim" "$1" && grep -qF "com\\\\.google\\\\.Chrome" "$1"' _ "$S/saved/shadowcsd-$SC_CHR.ini"
check "sc1: Breeze saves verbatim Steam block" test -f "$S/saved/shadowcsd-$SC_STM.ini"
check "sc1: Breeze strips managed rules from kwinrulesrc and keeps user-1" \
  bash -c '[ "$(kreadconfig6 --file "$1" --group General --key Order)" = "user-1" ] && ! grep -q "$2" "$1" && ! grep -q "$3" "$1"' _ "$H/.config/kwinrulesrc" "$SC_CHR" "$SC_STM"
check "sc1: Breeze never creates rules= or count=" bash -c '! grep -qE "^(rules|count)=" "$1"' _ "$H/.config/kwinrulesrc"
# User adds a second rule while on Breeze
cat >"$H/.config/kwinrulesrc" <<'EOF'
[user-1]
Description=User custom rule
wmclass=kcalc
wmclassmatch=1

[user-2]
Description=Added under Breeze
wmclass=konsole
wmclassmatch=1

[General]
Order=user-1,user-2
EOF
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
kw kwinrc org.kde.kdecoration2 library org.plasmafusion.decoration
gate login
check "sc1: return to Plasma Fusion restores managed UUIDs at END of Order= after user-2" \
  test "$(kread kwinrulesrc General Order)" = "user-1,user-2,$SC_CHR,$SC_STM"
check "sc1: return preserves verbatim comment and escaped regex" \
  bash -c 'grep -qF "# Custom user comment kept verbatim" "$1" && grep -qF "com\\\\.google\\\\.Chrome" "$1"' _ "$H/.config/kwinrulesrc"
check "sc1: return never creates rules= or count=" bash -c '! grep -qE "^(rules|count)=" "$1"' _ "$H/.config/kwinrulesrc"
check "sc1: return clears shadowcsd hold and saved files" \
  bash -c '! grep -q "^shadowcsd" "$1" 2>/dev/null && [ ! -e "$2" ] && [ ! -e "$3" ]' _ "$S/off" "$S/saved/shadowcsd-$SC_CHR.ini" "$S/saved/shadowcsd-$SC_STM.ini"

# sc2: Return to Plasma Fusion with ShadowCsd=false clears hold WITHOUT restoring rules.
make_sc_home "$BASE/sc2" 6.8.4
S=$H/.local/state/plasma-fusion/gate
kw plasmafusionrc Decoration ShadowCsd true
write_sc_rules "$H/.config/kwinrulesrc" migrated
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "sc2: Breeze switch holds shadowcsd" grep -q "^shadowcsd	" "$S/off"
kw plasmafusionrc Decoration ShadowCsd false
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "sc2: return with ShadowCsd=false does NOT restore managed rules" \
  bash -c '[ "$(kreadconfig6 --file "$1" --group General --key Order)" = "user-1" ] && ! grep -q "$2" "$1"' _ "$H/.config/kwinrulesrc" "$SC_CHR"
check "sc2: return with ShadowCsd=false clears hold and saved copies" \
  bash -c '! grep -q "^shadowcsd" "$1" 2>/dev/null && [ ! -e "$2" ]' _ "$S/off" "$S/saved/shadowcsd-$SC_CHR.ini"

# sc3: Plasma 6.7 (< 6.8 via plasma_series) holds shadowcsd off and removes emptied kwinrulesrc;
#      upgrading to 6.8 + deploy restores cleanly.
make_sc_home "$BASE/sc3" 6.7.5
S=$H/.local/state/plasma-fusion/gate
kw plasmafusionrc Decoration ShadowCsd true
write_sc_rules "$H/.config/kwinrulesrc" only
gate deploy >/dev/null 2>&1
gate login
check "sc3: Plasma 6.7 holds shadowcsd off" grep -q "^shadowcsd	" "$S/off"
check "sc3: Plasma 6.7 removes emptied kwinrulesrc" not test -e "$H/.config/kwinrulesrc"
gate login
check "sc3: second Plasma 6.7 login keeps shadowcsd held" bash -c 'grep -q "^shadowcsd	" "$1" && [ ! -e "$2" ]' _ "$S/off" "$H/.config/kwinrulesrc"
write_sc_versions 6.8.4
decoration_build 6.8.4 6.11.2
navigation_build 6.8.4
gate deploy >/dev/null 2>&1
check "sc3: upgrade to 6.8 + deploy restores kwinrulesrc with Order=" \
  test "$(kread kwinrulesrc General Order)" = "$SC_CHR,$SC_STM"
check "sc3: restored kwinrulesrc has no rules= or count=" bash -c '! grep -qE "^(rules|count)=" "$1"' _ "$H/.config/kwinrulesrc"

# sc4: Decoration held (missing plugin or ABI mismatch) or switched to Breeze holds shadowcsd
#      in the same login, and restores together when decoration returns.
make_sc_home "$BASE/sc4" 6.8.4
S=$H/.local/state/plasma-fusion/gate
kw plasmafusionrc Decoration ShadowCsd true
write_sc_rules "$H/.config/kwinrulesrc" migrated
gate deploy >/dev/null 2>&1
rm -f "$PLUGINS/org.kde.kdecoration3/org.plasmafusion.decoration.so"
gate login
check "sc4: missing decoration plugin holds both decoration and shadowcsd in one login" \
  bash -c 'grep -q "^decoration	" "$1" && grep -q "^shadowcsd	" "$1" && [ "$(kreadconfig6 --file "$2" --group General --key Order)" = "user-1" ]' _ "$S/off" "$H/.config/kwinrulesrc"
: >"$PLUGINS/org.kde.kdecoration3/org.plasmafusion.decoration.so"
gate login
check "sc4: reinstalling decoration restores both decoration and shadowcsd in one login" \
  bash -c '! grep -q "^decoration	" "$1" 2>/dev/null && ! grep -q "^shadowcsd	" "$1" 2>/dev/null && [ "$(kreadconfig6 --file "$2" --group General --key Order)" = "user-1,'"$SC_CHR,$SC_STM"'" ]' _ "$S/off" "$H/.config/kwinrulesrc"
# Decoration ABI mismatch keeps shadowcsd held even across deploy
decoration_build 6.8.3 6.11.2
gate login
check "sc4: decoration ABI mismatch holds shadowcsd" grep -q "^shadowcsd	" "$S/off"
gate deploy >/dev/null 2>&1
check "sc4: deploy with decoration ABI mismatch keeps shadowcsd held" grep -q "^shadowcsd	" "$S/off"
decoration_build 6.8.4 6.11.2
gate login
check "sc4: matching decoration ABI restores shadowcsd" \
  test "$(kread kwinrulesrc General Order)" = "user-1,$SC_CHR,$SC_STM"
# Switching decoration to Breeze while staying on Fusion theme holds shadowcsd
kw kwinrc org.kde.kdecoration2 library org.kde.breeze
gate login
check "sc4: Breeze decoration under Fusion theme holds shadowcsd" \
  bash -c 'grep -q "^shadowcsd	" "$1" && [ "$(kreadconfig6 --file "$2" --group General --key Order)" = "user-1" ]' _ "$S/off" "$H/.config/kwinrulesrc"
kw kwinrc org.kde.kdecoration2 library org.plasmafusion.decoration
gate login
check "sc4: switching back to Fusion decoration restores shadowcsd" \
  test "$(kread kwinrulesrc General Order)" = "user-1,$SC_CHR,$SC_STM"

# sc5: Legacy rules= + count= preserved cleanly across hold/restore, with ZERO Python at login.
make_sc_home "$BASE/sc5" 6.8.4
S=$H/.local/state/plasma-fusion/gate
kw plasmafusionrc Decoration ShadowCsd true
write_sc_rules "$H/.config/kwinrulesrc" legacy
gate deploy >/dev/null 2>&1
mkdir -p "$BASE/nopy"
printf '#!/bin/sh\necho "PYTHON CALLED AT LOGIN" >&2\nexit 99\n' >"$BASE/nopy/python3"
chmod +x "$BASE/nopy/python3"
FAKEBIN=$BASE/nopy
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "sc5: legacy hold strips ours from Order= and rules= without calling Python" \
  bash -c '[ "$(kreadconfig6 --file "$1" --group General --key Order)" = "1" ] && [ "$(kreadconfig6 --file "$1" --group General --key rules)" = "1" ] && grep -qxF "count=1" "$1"' _ "$H/.config/kwinrulesrc"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "sc5: legacy restore puts ours at END of both Order= and rules= without calling Python" \
  bash -c '[ "$(kreadconfig6 --file "$1" --group General --key Order)" = "1,'"$SC_CHR,$SC_STM"'" ] && [ "$(kreadconfig6 --file "$1" --group General --key rules)" = "1,'"$SC_CHR,$SC_STM"'" ] && grep -qxF "count=1" "$1"' _ "$H/.config/kwinrulesrc"
FAKEBIN=

# sc6: Tampered shadowcsd UUID in gate/off is ignored by allowlist.
make_sc_home "$BASE/sc6" 6.8.4
S=$H/.local/state/plasma-fusion/gate
gate deploy >/dev/null 2>&1
mkdir -p "$S"
printf 'shadowcsd\ttheme\tshadowcsd\t../evil\t-\t-\t=present\t=removed\t-\n' >"$S/off"
gate login
check "sc6: tampered shadowcsd UUID in gate/off is ignored and pruned" \
  bash -c '! grep -q "evil" "$1" 2>/dev/null' _ "$S/off"

# sc7: Restoring a pre-shadow backup that omits ShadowCsd (default false) does NOT re-enable held
#      shadow rules on the next eligible login; and when ShadowCsd=true, restoring held rules into
#      an absent local kwinrulesrc preserves inherited kdedefaults Order= ahead of managed UUIDs.
make_sc_home "$BASE/sc7a" 6.8.4
S=$H/.local/state/plasma-fusion/gate
kw plasmafusionrc Decoration ShadowCsd true
write_sc_rules "$H/.config/kwinrulesrc" migrated
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "sc7a: Breeze switch holds shadowcsd" grep -q "^shadowcsd	" "$S/off"
# Simulate restoring an older backup whose plasmafusionrc omits ShadowCsd altogether.
printf '[Decoration]\nButtonStyle=RightGlyphs\n' >"$H/.config/plasmafusionrc"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "sc7a: unset ShadowCsd (default false) does NOT restore held rules" \
  bash -c '[ "$(kreadconfig6 --file "$1" --group General --key Order)" = "user-1" ] && ! grep -q "$2" "$1"' _ "$H/.config/kwinrulesrc" "$SC_CHR"
check "sc7a: unset ShadowCsd clears shadowcsd hold and saved copies" \
  bash -c '! grep -q "^shadowcsd" "$1" 2>/dev/null && [ ! -e "$2" ]' _ "$S/off" "$S/saved/shadowcsd-$SC_CHR.ini"

make_sc_home "$BASE/sc7b" 6.8.4
S=$H/.local/state/plasma-fusion/gate
kw plasmafusionrc Decoration ShadowCsd true
write_sc_rules "$H/.config/kwinrulesrc" only
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "sc7b: Breeze switch removes emptied local kwinrulesrc when no inherited rules exist" not test -e "$H/.config/kwinrulesrc"
mkdir -p "$H/.config/kdedefaults"
printf '[kd-1]\nDescription=Inherited\nwmclass=kcalc\nwmclassmatch=1\n\n[General]\nOrder=kd-1\n' >"$H/.config/kdedefaults/kwinrulesrc"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "sc7b: return restores held shadow rules after inherited kdedefaults Order=" \
  test "$(kread kwinrulesrc General Order)" = "kd-1,$SC_CHR,$SC_STM"

# sc7c: Holding shadow rules off when an inherited Order= exists preserves an empty local Order=
#       rather than deleting kwinrulesrc and unmasking the excluded inherited rules.
make_sc_home "$BASE/sc7c" 6.8.4
S=$H/.local/state/plasma-fusion/gate
kw plasmafusionrc Decoration ShadowCsd true
write_sc_rules "$H/.config/kwinrulesrc" only
mkdir -p "$H/.config/kdedefaults"
printf '[kd-1]\nDescription=Inherited\nwmclass=kcalc\nwmclassmatch=1\n\n[General]\nOrder=kd-1\n' >"$H/.config/kdedefaults/kwinrulesrc"
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "sc7c: Breeze switch keeps empty Order= instead of unmasking inherited kdedefaults rules" \
  bash -c '[ -f "$1" ] && grep -qxF "Order=" "$1" && ! grep -q "$2" "$1"' _ "$H/.config/kwinrulesrc" "$SC_CHR"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "sc7c: return restores only managed rules without activating masked kdedefaults rule" \
  test "$(kread kwinrulesrc General Order)" = "$SC_CHR,$SC_STM"

# sc8: Annotated [General][$i] and comments survive stripping the last managed UUID,
#      and an unreadable saved block retains the shadowcsd hold for retry.
make_sc_home "$BASE/sc8" 6.8.4
S=$H/.local/state/plasma-fusion/gate
kw plasmafusionrc Decoration ShadowCsd true
cat >"$H/.config/kwinrulesrc" <<EOF
[$SC_CHR]
Description=Plasma Fusion: Drop shadow for Chromium browsers
Enabled=true

[General][\$i]
# keep general comment
Order=$SC_CHR
EOF
gate deploy >/dev/null 2>&1
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "sc8: stripping last managed UUID preserves [General][\$i] and comment" \
  bash -c 'grep -qxF "[General][\$i]" "$1" && grep -qxF "# keep general comment" "$1" && ! grep -q "$2" "$1"' _ "$H/.config/kwinrulesrc" "$SC_CHR"
block_read "$S/saved/shadowcsd-$SC_CHR.ini"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login || true
check "sc8: unreadable saved block retains shadowcsd hold and saved file for retry" \
  bash -c 'grep -q "^shadowcsd	" "$1" && { [ -e "$2" ] || [ -L "$2" ]; }' _ "$S/off" "$S/saved/shadowcsd-$SC_CHR.ini"
unblock_read "$S/saved/shadowcsd-$SC_CHR.ini"
gate login
check "sc8: once saved block is readable again, shadowcsd restores cleanly" \
  bash -c '! grep -q "^shadowcsd	" "$1" 2>/dev/null && grep -q "$2" "$3"' _ "$S/off" "$SC_CHR" "$H/.config/kwinrulesrc"

# sc8b: NoPlugin=true keeps shadowcsd held even when library=org.plasmafusion.decoration.
kw kwinrc org.kde.kdecoration2 NoPlugin true
gate login
check "sc8b: NoPlugin=true holds shadowcsd off even when Fusion library is configured" \
  bash -c 'grep -q "^shadowcsd	" "$1" && ! grep -q "$2" "$3"' _ "$S/off" "$SC_CHR" "$H/.config/kwinrulesrc"
gate login
check "sc8b: subsequent login with NoPlugin=true keeps shadowcsd held" grep -q "^shadowcsd	" "$S/off"
kw kwinrc org.kde.kdecoration2 NoPlugin false
gate login
check "sc8b: clearing NoPlugin restores shadowcsd cleanly" \
  bash -c '! grep -q "^shadowcsd	" "$1" 2>/dev/null && grep -q "$2" "$3"' _ "$S/off" "$SC_CHR" "$H/.config/kwinrulesrc"

# sc8c: Excluded managed group stays out of Order= across gate hold and restore.
cat >"$H/.config/kwinrulesrc" <<EOF
[active]
Description=Active user rule
wmclass=kcalc
wmclassmatch=1

[$SC_CHR]
Description=Plasma Fusion: Drop shadow for Chromium browsers
Enabled=true
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=google-chrome

[$SC_STM]
Description=Plasma Fusion: Drop shadow for Steam
Enabled=true
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=steam

[General]
Order=active,$SC_STM
EOF
kw kdeglobals KDE LookAndFeelPackage org.kde.breeze.desktop
gate login
check "sc8c: Breeze hold strips both managed sections and leaves Order=active" \
  bash -c '[ "$1" = "active" ] && ! grep -q "$2" "$4" && ! grep -q "$3" "$4"' _ "$(kread kwinrulesrc General Order)" "$SC_CHR" "$SC_STM" "$H/.config/kwinrulesrc"
kw kdeglobals KDE LookAndFeelPackage org.plasmafusion.dark.desktop
gate login
check "sc8c: Fusion restore restores both sections while keeping excluded Chromium UUID out of Order=" \
  bash -c '[ "$1" = "active,'"$SC_STM"'" ] && grep -qF "[$2]" "$4" && grep -qF "[$3]" "$4" && ! grep -q "pf-gate-ordered" "$4"' _ "$(kread kwinrulesrc General Order)" "$SC_CHR" "$SC_STM" "$H/.config/kwinrulesrc"

mv "$BASE/versions.pre-sc" "$BASE/versions"
mv "$BASE/deco.pre-sc" "$DECO_RECORD"
mv "$BASE/nav.pre-sc" "$NAV_RECORD"

t=${EPOCHREALTIME/[.,]/}
gate login
echo "timing (first login after an rpm transaction, cache rebuilt): $(((${EPOCHREALTIME/[.,]/} - t) / 1000)) ms"
FAKE="kwin=6.8.0"
t=${EPOCHREALTIME/[.,]/}
gate login
echo "timing (mismatch, switching off): $(((${EPOCHREALTIME/[.,]/} - t) / 1000)) ms"
FAKE=
t=${EPOCHREALTIME/[.,]/}
gate login
echo "timing (restoring): $(((${EPOCHREALTIME/[.,]/} - t) / 1000)) ms"
grep -o '([0-9]* ms)' "$H/.local/state/plasma-fusion/gate.log" | tr -d '()' | sort -n | awk '{a[NR]=$1} END {print "engine-internal time over " NR " runs: median " a[int((NR+1)/2)] " ms, max " a[NR] " ms"}'

echo "== $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
