#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Plasma Fusion login check ("the gate"): keeps the Plasma Fusion parts that depend on Plasma
# internals from breaking a login after a Plasma update, and switches the Fusion-only parts off
# while another Global Theme is chosen. See docs/parts/gate.md.
#
#   plasma-fusion-gate.sh [login]             what every login runs (through the env stub)
#   plasma-fusion-gate.sh check               print what a login would change; change nothing
#   plasma-fusion-gate.sh deploy [--dry-run]  record the installed Plasma as tested and turn back on
#                                             what a login switched off (fusion-config.sh runs it)
#   plasma-fusion-gate.sh notify              show the queued notification (notify unit)
#   plasma-fusion-gate.sh status              print the record, the switched-off parts, the log tail
#   plasma-fusion-gate.sh theme               exit 0 for the effective Fusion theme, 1 otherwise
#   plasma-fusion-gate.sh navigation-version  print the admitted installed KWin version for setup
#   plasma-fusion-gate.sh decoration-ok       exit 0 if the compiled decoration matches installed ABI
#
# Installed by tools/device/fusion-config.sh as ~/.local/share/plasma-fusion/gate/plasma-fusion-gate.sh
# with the stub ~/.config/plasma-workspace/env/plasma-fusion-gate.sh, which startplasma sources
# before it starts KWin, plasmashell and the Plasma systemd units (startplasma then reloads the
# systemd user manager, so a drop-in moved aside here already counts for this login).
#
# 1. Plasma updates. While the Plasma Fusion lock screen (the kwin_wayland drop-in of
#    lockscreen-enable.sh), the compiled decoration (kwinrc [org.kde.kdecoration2]
#    library=org.plasmafusion.decoration), the tablet navigation effect (kwinrc [Plugins]
#    plasmafusion_navigationEnabled, built against KWin's internal classes) or the Plasma Fusion
#    desktop (a desktop containment plugin=org.plasmafusion.desktop in the layout file, a fork of
#    plasma-desktop's Folder View QML) is on, the installed
#    versions of PACKAGES (from the package database: rpm, pacman, dpkg or the Nix store; cached by
#    the database's size and time) and the lock-screen package files (sha256) are compared with what
#    fusion-config.sh recorded as tested. On a difference, without a readable record, or when no
#    package database reports the versions, the drop-in is moved aside (stock lock screen), the
#    decoration becomes the Plasma Fusion Aurorae theme of the current variant (-Left and its button
#    lists for ButtonStyle=LeftCircles), the navigation effect is switched off, the desktop becomes
#    Plasma's Folder View (org.kde.plasma.folder: the same keys, so icons and cards stay) and one
#    notification
#    is queued for after the desktop is up. The next login with matching versions, or the next
#    fusion-config.sh run, turns them back on only with compatible builds. Navigation needs the
#    exact KWin it was built for, and decoration needs the exact KDecoration and Qt it was built
#    for, even after deploy records a new tested set.
# 2. Switching back. While the Global Theme (kdeglobals [KDE] LookAndFeelPackage) is not Plasma
#    Fusion Dark or Light, the lock-screen drop-in, the plasmafusion-snap, plasmafusion-attach,
#    plasmafusion-placement, plasmafusion-workspaces, plasmafusion-scratchpad,
#    plasmafusion-presentation and
#    plasmafusion-tablet KWin scripts, the
#    navigation effect, kwinrc [Outline] QmlPath, the Fusion
#    window switcher, the
#    on-screen keyboard policy's kwinrc [Wayland] InputMethod value (so Fedora's default keyboard
#    returns) and the plasma-fusion-powerfx and plasma-fusion-pen-garage user services (their
#    graphical-session.target.wants links; startplasma reloads systemd after this check, so they do
#    not start at this login), the Plasma Fusion GTK 3/4 stylesheet import (@import
#    'plasma-fusion.css'; in ~/.config/gtk-{3,4}.0/gtk.css, commented out in place while keeping
#    any user rules intact) and the Plasma Fusion desktop (Folder View instead) are switched off,
#    once: a part the user turns on again is left on. A
#    Plasma Fusion theme turns them back on at the next login.
# 3. A missing decoration plugin or desktop package. While the compiled decoration is named (by the
#    user or by the Global Theme's defaults) but not installed, the title bars become the matching
#    Plasma Fusion Aurorae theme at login, without a notification; while a desktop names
#    org.plasmafusion.desktop and that package is missing, it becomes Folder View. Both switch back
#    at the first login after the plugin or package is installed again.
#
# 4. An untested Plasma series. fusion-config.sh passes the list of Plasma series this Plasma Fusion
#    version was tested with (PF_GATE_TESTED, a file: tested-plasma.txt of the package); deploy then
#    records a KWin of another series (6.8.0, or a 6.7.90 beta of 6.8) with untested-series=, and
#    every login keeps the parts of 1. off, with a notification that names the series, until a
#    Plasma Fusion version tested with it runs deploy again.
#
# Every change is recorded first (~/.local/state/plasma-fusion/gate/off) and undone only while the
# value is still the one written here. With matching versions and a Fusion theme nothing changes.
# At login it runs no GUI program, makes no D-Bus or systemd call and always exits 0 (the stub also
# limits its run time). Log: ~/.local/state/plasma-fusion/gate.log.
#
# Test hooks (never set in a real session): PF_GATE_FAKE_VERSIONS="kwin=6.8.0 kscreenlocker=6.8.0"
# replaces installed versions in memory (never cached); PF_GATE_RPM names the rpm program;
# PF_GATE_TESTED (deploy; set by fusion-config.sh, not a test hook) names the tested-series list;
# PF_GATE_ROOT is put in front of the package databases' paths and the Nix system profile.

# The package databases, in this order: the first that knows one of its packages answers (a foreign
# package manager installed next to the system's has none of them). Each names the packages its own
# way, in the same order. Versions are upstream only: a distribution rebuild (-2.fc44, pkgrel,
# Debian revision, epoch) keeps the interfaces Fusion uses.
#   rpm     rpm -q (Fedora)
#   pacman  pacman -Q (Arch)
#   dpkg    source packages (Debian): the binary names change between releases
#   nix     the store path names in the closure of the NixOS system profile (Qt 6 only)
DBS=(rpm pacman dpkg nix)
declare -A DB_PACKAGES=(
  [rpm]="plasma-workspace plasma-desktop kwin kscreenlocker libplasma kdecoration qt6-qtbase qt6-qtdeclarative"
  [pacman]="plasma-workspace plasma-desktop kwin kscreenlocker libplasma kdecoration qt6-base qt6-declarative"
  [dpkg]="plasma-workspace plasma-desktop kwin kscreenlocker libplasma kdecoration qt6-base qt6-declarative"
  [nix]="plasma-workspace plasma-desktop kwin kscreenlocker libplasma kdecoration qtbase qtdeclarative"
)
declare -A DB_NAME=([rpm]=rpm [pacman]=pacman [dpkg]=dpkg [nix]=Nix)
# rpm's query format; with the package names it keys the cache (the other databases use their name).
QUERY_FORMAT='%{NAME}=%{VERSION}\n'
# Every binary package with its state and source package (the binary names differ between releases).
# shellcheck disable=SC2016 # dpkg-query's own ${field} syntax
DPKG_FORMAT='${db:Status-Status} ${source:Package}=${source:Version}\n'
SYSROOT=${PF_GATE_ROOT:-}
NIX_SW=$SYSROOT/run/current-system/sw
# The database the versions come from; rpm until one answers (records and caches without a db=
# line come from rpm, the only database before).
DB=rpm
read -r -a PACKAGES <<<"${DB_PACKAGES[rpm]}"
FORMAT=1
DARK=org.plasmafusion.dark.desktop
LIGHT=org.plasmafusion.light.desktop
LOCKSHELL=org.plasmafusion.lockshell
CPP_DECO=org.plasmafusion.decoration
CPP_STYLE=PlasmaFusion
AURORAE=org.kde.kwin.aurorae.v2
BREEZE_DECO=org.kde.breeze
BREEZE_STYLE=Breeze
SWITCHER=org.plasmafusion.switcher
KWIN_SWITCHER=thumbnail_grid
# The Plasma Fusion desktop and what it falls back to (the plasmashell layout file's containments).
DESKTOP=org.plasmafusion.desktop
FOLDER=org.kde.plasma.folder
APPLETSRC=plasma-org.kde.plasma.desktop-appletsrc
PARTS=(lockscreen decoration shadowcsd style navigation desktop snap attach placement workspaces scratchpad presentation outline switcher tablet inputmethod powerfx pengarage gtkcss)
SHADOW_CSD_UUID_CHROMIUM=50467368-6164-4f77-8001-6368726f6d69
SHADOW_CSD_UUID_STEAM=50467368-6164-4f77-8002-737465616d63
SHADOW_CSD_UUIDS=("$SHADOW_CSD_UUID_CHROMIUM" "$SHADOW_CSD_UUID_STEAM")
GTKCSS_FILES=(gtk-3.0/gtk.css gtk-4.0/gtk.css)
# The on-screen keyboard values the Fusion keyboard policy writes (quick settings, fusion-config.sh):
# empty (keyboard off in laptop posture) and plasma-keyboard's desktop file in a system data
# directory (/usr/share/applications on Fedora). Any other input method is the user's.
OSK=org.kde.plasma.keyboard.desktop
# User services enabled by fusion-config.sh (WantedBy=graphical-session.target): part -> unit.
declare -A UNIT=([powerfx]=plasma-fusion-powerfx.service [pengarage]=plasma-fusion-pen-garage.service)
WANTS_REL=systemd/user/graphical-session.target.wants
# Package names in records, the cache and rpm output. POSIX classes, not ranges: in some locales
# (tr_TR, et_EE...) [A-Za-z] does not match every ASCII letter, and the login runs in the user's.
NAME_RE='^[[:alnum:]._+-]+$'

usage() {
  cat <<'EOF'
  plasma-fusion-gate.sh [login]             what every login runs (through the env stub)
  plasma-fusion-gate.sh check               print what a login would change; change nothing
  plasma-fusion-gate.sh deploy [--dry-run]  record the installed Plasma as tested and turn back on
                                            what a login switched off (fusion-config.sh runs it)
  plasma-fusion-gate.sh notify              show the queued notification (notify unit)
  plasma-fusion-gate.sh status              print the record, the switched-off parts, the log tail
  plasma-fusion-gate.sh theme               exit 0 for the effective Fusion theme, 1 otherwise
  plasma-fusion-gate.sh navigation-version  print the admitted installed KWin version for setup
  plasma-fusion-gate.sh decoration-ok       exit 0 if the compiled decoration matches installed ABI
  plasma-fusion-gate.sh -h | --help         print this help and exit
EOF
}

MODE=${1:-login}
DRY=0
case $MODE in
  -h | --help) usage; exit 0 ;;
  check | navigation-version | decoration-ok) DRY=1 ;;
esac
[ "${2:-}" = --dry-run ] && DRY=1
if [ -z "${HOME:-}" ]; then
  [ "$MODE" != navigation-version ] && [ "$MODE" != decoration-ok ] && [ "$MODE" != theme ]
  exit $?
fi

CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}
DATA=${XDG_DATA_HOME:-$HOME/.local/share}
IFS=: read -r -a SYSTEM_DATA <<<"${XDG_DATA_DIRS:-$SYSROOT/usr/local/share:$SYSROOT/usr/share}"
ROOT=${XDG_STATE_HOME:-$HOME/.local/state}/plasma-fusion
GATE=$ROOT/gate
RELOAD=$GATE/reload-pending
LOG=$ROOT/gate.log
DROPIN_DIR=$CONFIG/systemd/user/plasma-kwin_wayland.service.d
DROPIN=$DROPIN_DIR/plasma-fusion-lockscreen.conf
SAVED_DROPIN=$GATE/saved/plasma-fusion-lockscreen.conf
DBSVC_DIR=$DATA/dbus-1/services
DBSVC=$DBSVC_DIR/org.kde.LogoutPrompt.service
SAVED_DBSVC=$GATE/saved/org.kde.LogoutPrompt.service
T0=${EPOCHREALTIME/[.,]/}

LOG_LINES=()
say() { LOG_LINES+=("$*"); }

# ---------- configuration files ----------

# Every key the check reads, from the user file, ~/.config/kdedefaults (a Global Theme's layer) and
# the system directories, in one awk run. INI[layer|file|group|key] is the key's state: "=value",
# "[$flags]=value" for a key with KConfig flags such as [$e], or "-" for a key marked deleted
# ([$d]) or removed here.
declare -A INI=()
declare -A LAYER_DIR=([u]="$CONFIG" [d]="$CONFIG/kdedefaults")
WANT='KDE|LookAndFeelPackage
KDE|AutomaticLookAndFeel
KDE|DefaultLightLookAndFeel
KDE|DefaultDarkLookAndFeel
KDE|widgetStyle
General|ColorScheme
Colors:Window|BackgroundNormal
Decoration|ButtonStyle
Decoration|ShadowCsd
org.kde.kdecoration2|library
org.kde.kdecoration2|theme
org.kde.kdecoration2|ButtonsOnLeft
org.kde.kdecoration2|ButtonsOnRight
org.kde.kdecoration2|NoPlugin
Plugins|plasmafusion-snapEnabled
Plugins|plasmafusion-attachEnabled
Plugins|plasmafusion-placementEnabled
Plugins|plasmafusion-workspacesEnabled
Plugins|plasmafusion-scratchpadEnabled
Plugins|plasmafusion-presentationEnabled
Plugins|plasmafusion-tabletEnabled
Plugins|plasmafusion_navigationEnabled
Wayland|InputMethod
Outline|QmlPath
TabBox|LayoutName
TabBox|DesktopMode
TabBox|HighlightWindows
TabBoxAlternative|LayoutName
TabBoxAlternative|DesktopMode
TabBoxAlternative|HighlightWindows'
# KConfig syntax: [Group] headers, key=value with the key and
# value trimmed, key[$flags]=value, key[$d] (deleted), key[locale]=value (ignored), # comments.
INI_AWK='
BEGIN { n = split(want, w, "\n"); for (i = 1; i <= n; i++) if (w[i] != "") wanted[w[i]] = 1 }
function emit(k, s) {
  if (!((grp "|" k) in wanted)) return
  if (grp == "Plugins" && k == "plasmafusion_navigationEnabled") {
    if (fixed) return
    if (line ~ /^plasmafusion_navigationEnabled(\[\$[a-zA-Z]*\])*\[\$[a-zA-Z]*i[a-zA-Z]*\]/) {
      print L "\tpolicy\t[Plugins] " k "[$i]"
      fixed = 1
    } else if (locked) fixed = 1
  }
  print L "\t" grp "|" k "\t" s
}
FNR == 1 { grp = ""; locked = fixed = 0 }
{
  line = $0
  sub(/\r$/, "", line); sub(/^[ \t]+/, "", line); sub(/[ \t]+$/, "", line)
  if (line == "" || substr(line, 1, 1) == "#") next
  if (substr(line, 1, 1) == "[") {
    if (line == "[$i]" || line == "[Plugins][$i]") {
      print L "\tpolicy\t" line
      locked = 1
    }
    g = line
    while (g ~ /\[\$[a-zA-Z]*\]$/) sub(/\[\$[a-zA-Z]*\]$/, "", g)
    grp = substr(g, 2, length(g) - 2)
    next
  }
  eq = index(line, "=")
  if (eq == 0) {
    if (line ~ /\[\$[a-zA-Z]*d[a-zA-Z]*\]$/) { k = line; sub(/\[.*$/, "", k); emit(k, "-") }
    next
  }
  k = substr(line, 1, eq - 1); v = substr(line, eq + 1)
  sub(/[ \t]+$/, "", k); sub(/^[ \t]+/, "", v)
  if (k ~ /\]$/) {
    opt = k; sub(/^[^[]*\[/, "", opt); sub(/\]$/, "", opt)
    if (substr(opt, 1, 1) != "$") next
    sub(/\[.*$/, "", k)
    if (opt ~ /d/) { emit(k, "-"); next }
    emit(k, "[" opt "]=" v)
    next
  }
  emit(k, "=" v)
}'

read_ini_rows() { # WANTED LABEL FILE ...
  local want=$1 rows lbl spec st
  shift
  # Never interpret partial output as a missing key.
  rows=$(LC_ALL=C awk -v want="$want" "$INI_AWK" "$@" 2>/dev/null) || return 1
  [ -n "$rows" ] || return 0
  while IFS=$'\t' read -r lbl spec st; do
    INI["$lbl|$spec"]=$st
  done <<<"$rows"
}

# Read high to low. After a failed layer, a lower value in that file cannot be trusted,
# but a known override and settings from other files can still be protected.
load_ini() { # Optional subset for read-only queries and checking a navigation write.
  local d dirs n=0 seen=: f l args=() g want=$WANT file rows i complete=1 rc=0
  local files=(kdeglobals system.kdeglobals kwinrc plasmafusionrc)
  local -A blocked=()
  INI=() LAYERS=(u d) DESK_GROUPS=()
  if [ "${1:-}" = navigation ]; then
    files=(kdeglobals system.kdeglobals kwinrc)
  elif [ "${1:-}" = kdeglobals ]; then
    files=(kdeglobals)
  elif [ -f "$CONFIG/$APPLETSRC" ]; then
    # No top-level containments (grep exit 1) is a valid layout.
    rows=$(LC_ALL=C grep -E '^\[Containments\]\[[0-9]+\]' "$CONFIG/$APPLETSRC" 2>/dev/null) || rc=$?
    if [ "$rc" -gt 1 ]; then rows='' complete=0; fi
    while IFS= read -r g; do
      g=${g%$'\r'}
      [[ $g =~ ^\[Containments\]\[[[:digit:]]+\]$ ]] || continue
      g=${g#[}
      DESK_GROUPS+=("${g%]}")
      want+=$'\n'"${g%]}|plugin"
    done <<<"$rows"
  elif [ -e "$CONFIG/$APPLETSRC" ] || [ -L "$CONFIG/$APPLETSRC" ]; then
    complete=0
  fi
  IFS=: read -r -a dirs <<<"${XDG_CONFIG_DIRS:-/etc/xdg}"
  for d in "${dirs[@]}"; do
    d=${d%/}
    [ -n "$d" ] && [ "$d" != "$CONFIG/kdedefaults" ] && [ "$d" != "$CONFIG" ] || continue
    case $seen in *":$d:"*) continue ;; esac
    seen+="$d:"
    LAYERS+=("s$n")
    LAYER_DIR[s$n]=$d
    n=$((n + 1))
  done
  for l in "${LAYERS[@]}"; do
    d=${LAYER_DIR[$l]}
    if { [ -e "$d" ] || [ -L "$d" ]; } && { [ ! -d "$d" ] || [ ! -x "$d" ]; }; then
      complete=0
      break
    fi
    for f in "${files[@]}"; do
      [ -z "${blocked[$f]-}" ] || continue
      file=$d/$f
      [ -e "$file" ] || [ -L "$file" ] || continue
      if [ ! -f "$file" ] || [ ! -r "$file" ]; then
        INI["$l|$f|unreadable"]=1
        blocked[$f]=1 complete=0
        continue
      fi
      args+=("L=$l|$f" "$file")
    done
  done
  [ ${#DESK_GROUPS[@]} -eq 0 ] || args+=("L=u|$APPLETSRC" "$CONFIG/$APPLETSRC")
  if [ ${#args[@]} -gt 0 ] && ! read_ini_rows "$want" "${args[@]}"; then
    # A read can still fail after the access check. Isolate it only on that error path.
    complete=0 blocked=()
    for ((i = 0; i < ${#args[@]}; i += 2)); do
      f=${args[i]#*|}
      [ -z "${blocked[$f]-}" ] || continue
      if ! read_ini_rows "$want" "${args[i]}" "${args[i + 1]}"; then
        INI["${args[i]#L=}|unreadable"]=1
        blocked[$f]=1
      fi
    done
  fi
  [ "${1:-}" = kdeglobals ] || read_navigation
  [ "$complete" = 1 ]
}

# KWin uses FullConfig: system globals, system kwinrc, user globals, then user kwinrc.
# A failed read masks lower defaults. A locked key or group wins even over a user setting.
read_navigation() {
  local f i source value policy sources=() globals_locked=0
  NAV_POLICY='' NAV_STATE=''
  for f in system.kdeglobals kdeglobals kwinrc; do
    for ((i = ${#LAYERS[@]} - 1; i > 0; i--)); do sources+=("${LAYERS[i]}|$f"); done
  done
  sources+=('u|system.kdeglobals' 'u|kdeglobals' 'u|kwinrc')
  for source in "${sources[@]}"; do
    f=${source#*|}
    if [ "$f" = kwinrc ]; then
      [ -z "$NAV_POLICY" ] || continue
    elif [ "$globals_locked" = 1 ]; then
      continue
    fi
    [ -z "${INI["$source|unreadable"]-}" ] || NAV_STATE=''
    value=${INI["$source|Plugins|plasmafusion_navigationEnabled"]-}
    NAV_STATE=${value:-$NAV_STATE}
    policy=${INI["$source|policy"]-}
    [ -n "$policy" ] || continue
    # A file lock without this key stops only later files of its own kind.
    if [ "$policy" = '[$i]' ] && [ -z "$value" ] && [ "$f" != kwinrc ]; then
      globals_locked=1
      continue
    fi
    NAV_POLICY="${LAYER_DIR[${source%%|*}]}/$f $policy"
    [ "$policy" = '[$i]' ] && [ -z "$value" ] || break
  done
}

# ustate FILE GROUP KEY: REPLY = the user file's state ("-": absent or deleted).
ustate() { REPLY=${INI["u|$1|$2|$3"]:--}; }
# lower FILE GROUP KEY: REPLY = the value the layers below the user file give (return 1: none).
lower() {
  local l s
  for l in "${LAYERS[@]:1}"; do
    s=${INI["$l|$1|$2|$3"]-}
    case $s in '') ;; -) REPLY=; return 1 ;; *) REPLY=${s#*=}; return 0 ;; esac
  done
  REPLY=
  return 1
}
# eff FILE GROUP KEY: REPLY = the effective value (return 1: unset).
eff() {
  local s=${INI["u|$1|$2|$3"]-}
  case $s in '') ;; -) REPLY=; return 1 ;; *) REPLY=${s#*=}; return 0 ;; esac
  lower "$@"
}

# Writes edit only the user's file, in place: one awk run per file, written next to it and renamed
# over it (permissions kept). Set: every line of the key in the group goes, "key=value" follows the
# group's last entry (or a new group at the end). Remove: every line of the key in the group goes,
# key[$d] included, so ~/.config/kdedefaults shows through again (kwriteconfig6 with a relative
# --file would write key[$d] and mask it; it also costs 15-20 ms per key at login). Values are
# written as stored, so a recorded value comes back byte for byte (KConfig escapes included).
WRITES=() WRITE_OWNER=()
queue_write() { # PART FILE GROUP KEY STATE ("=value" or "-")
  WRITE_OWNER[${#WRITES[@]}]=$1
  WRITES+=("$2" "$3" "$4" "$5")
}
INI_EDIT_AWK='
function header(t) { while (t ~ /\[\$[a-zA-Z]*\]$/) sub(/\[\$[a-zA-Z]*\]$/, "", t); return substr(t, 2, length(t) - 2) }
function keyof(t,   k, eq, opt) {
  eq = index(t, "=")
  k = eq ? substr(t, 1, eq - 1) : t
  sub(/[ \t]+$/, "", k)
  if (k ~ /\]$/) { opt = k; sub(/^[^[]*\[/, "", opt); if (substr(opt, 1, 1) != "$") return ""; sub(/\[.*$/, "", k); return k }
  return eq ? k : ""
}
function trim(t) { sub(/\r$/, "", t); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t); return t }
BEGIN {
  # From the environment, not -v: awk would turn the backslashes of KConfig escapes (\s, \\) into
  # escape sequences.
  n = split(ENVIRON["PF_GATE_OPS"], O, "\n")
  for (i = 1; i <= n; i++) {
    if (O[i] == "") continue
    split(O[i], p, "\t")
    touch[p[1] "\t" p[2]] = 1
    if (p[3] != "-") { setv[p[1]] = setv[p[1]] p[2] p[3] "\n"; order[++m] = p[1] }
  }
}
NR == FNR {
  t = trim($0)
  if (substr(t, 1, 1) == "[") { cur = header(t); last[cur] = FNR }
  else if (t != "" && substr(t, 1, 1) != "#") last[cur] = FNR
  next
}
{
  t = trim($0)
  skip = 0
  if (substr(t, 1, 1) == "[") cur = header(t)
  else if (t != "" && substr(t, 1, 1) != "#" && ((cur "\t" keyof(t)) in touch)) skip = 1
  if (!skip) print
  # After the last entry of the group, also when that entry is the replaced key itself.
  if ((cur in setv) && last[cur] == FNR && !(cur in done)) { printf "%s", setv[cur]; done[cur] = 1 }
}
END { for (i = 1; i <= m; i++) { g = order[i]; if (!(g in done)) { printf "\n[%s]\n%s", g, setv[g]; done[g] = 1 } } }'
ini_edit() { # FILE OPS... (each "group<TAB>key<TAB>state")
  local f=$CONFIG/$1 src ops o sets=0
  shift
  printf -v ops '%s\n' "$@"
  [ -L "$f" ] && f=$(readlink -f "$f")
  src=$f
  if [ ! -f "$src" ]; then
    # Nothing to remove from a missing file; only a value to set creates it.
    for o in "$@"; do [ "${o##*$'\t'}" = - ] || sets=1; done
    [ "$sets" = 1 ] || return 0
    src=/dev/null
  fi
  PF_GATE_OPS=$ops LC_ALL=C awk "$INI_EDIT_AWK" "$src" "$src" >"$f.pf-gate.tmp" 2>/dev/null || { rm -f "$f.pf-gate.tmp"; return 1; }
  [ "$src" = /dev/null ] || chmod --reference="$src" "$f.pf-gate.tmp" 2>/dev/null
  mv -f "$f.pf-gate.tmp" "$f"
}

# ---------- records ----------

# One line per change: part reason kind file group key before written before-effective (tab
# separated, "-" for none; states are "=value" or "-"). kind "key" is a config key, "dropin" the
# lock-screen drop-in, "link" a user service's wants link (file: its path below ~/.config, before:
# its target), "gtkcss" a commented-out plasma-fusion.css import in gtk-{3,4}.0/gtk.css, "kept"
# marks a part the user turned on again.
RECS=() RESTORING=()
declare -A RETRY=() PENDING=()
RECS_CHANGED=0 SAVED_PENDING='' NAV_UNWRITTEN=0
valid_part() {
  case $1 in lockscreen | decoration | shadowcsd | style | navigation | desktop | snap | attach | placement | workspaces | scratchpad | presentation | outline | switcher | tablet | inputmethod | powerfx | pengarage | gtkcss) return 0 ;; esac
  return 1
}
read_pending() {
  local line parts p
  [ -f "$GATE/status" ] || return 0
  while IFS= read -r line; do
    [[ $line == pending=* ]] || continue
    read -r -a parts <<<"${line#pending=}"
    for p in "${parts[@]}"; do
      # Policy can block a change without creating any undo record.
      valid_part "$p" && ! rec_has "$p" && PENDING[$p]=1
    done
  done <"$GATE/status"
}
load_recs() {
  local line f bad=0 journal p
  [ -e "$GATE/off" ] || [ -L "$GATE/off" ] || return 0
  [ -f "$GATE/off" ] || return 1
  journal=$(cat "$GATE/off" 2>/dev/null) || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in
      '# pending='* | '# unwritten=navigation')
        p=${line#*=}
        valid_part "$p" && rec_has "$p" || continue
        PENDING[$p]=1
        [ "$line" != '# unwritten=navigation' ] || NAV_UNWRITTEN=1
        SAVED_PENDING+="$line"$'\n'
        continue ;;
      '#'* | '') continue ;;
    esac
    IFS=$'\t' read -r -a f <<<"$line"
    if [ ${#f[@]} -eq 9 ] && valid_part "${f[0]}" && [[ ${f[2]} =~ ^(key|dropin|link|gtkcss|shadowcsd|kept)$ ]] &&
      { [ "${f[2]}" != link ] || [ "${f[3]}" = "$WANTS_REL/${UNIT[${f[0]}]-}" ]; } &&
      { [ "${f[2]}" != gtkcss ] || [ "${f[3]}" = gtk-3.0/gtk.css ] || [ "${f[3]}" = gtk-4.0/gtk.css ]; } &&
      { [ "${f[2]}" != shadowcsd ] || [ "${f[3]}" = "$SHADOW_CSD_UUID_CHROMIUM" ] || [ "${f[3]}" = "$SHADOW_CSD_UUID_STEAM" ]; }; then
      RECS+=("$line")
    else
      bad=$((bad + 1))
    fi
  done <<<"$journal"
  [ "$bad" = 0 ] || { say "ignored $bad unreadable line(s) in $GATE/off"; RECS_CHANGED=1; }
}
load_settings() {
  load_recs || { SUMMARY="could not read $GATE/off; no settings changed"; return 1; }
  load_ini && return 0
  SUMMARY="could not read configuration; no settings changed"
  # Do not rewrite a damaged journal or restore from an incomplete configuration.
  [ "$RECS_CHANGED" = 0 ] || return 1
  evaluate protect
  if [ ${#DID[@]} -gt 0 ] || [ ${#UPD_OFF[@]} -gt 0 ] || [ ${#RETRY[@]} -gt 0 ]; then
    apply_changes protect || { SUMMARY="could not read all configuration; $SUMMARY"; return 1; }
    SUMMARY="could not read all configuration; "
    if [ ${#DID[@]} -gt 0 ]; then
      [ "$DRY" = 0 ] || SUMMARY+="would change: "
      SUMMARY+="${DID[*]}"
    else
      SUMMARY+="no change"
    fi
    [ ${#WHY[@]} -eq 0 ] || SUMMARY+=": ${WHY[*]}"
  fi
  return 1
}
rec_add() { local IFS=$'\t'; RECS+=("$*"); RECS_CHANGED=1; }
rec_has() { # PART [KIND]
  local r f
  for r in "${RECS[@]}"; do
    [[ $r == "$1"$'\t'* ]] || continue
    [ -z "${2:-}" ] && return 0
    IFS=$'\t' read -r -a f <<<"$r"
    [ "${f[2]}" = "$2" ] && return 0
  done
  return 1
}
rec_has_key() { # PART FILE GROUP KEY
  local r f
  for r in "${RECS[@]}"; do
    [[ $r == "$1"$'\t'* ]] || continue
    IFS=$'\t' read -r -a f <<<"$r"
    [ "${f[2]}" = key ] && [ "${f[3]}" = "$2" ] && [ "${f[4]}" = "$3" ] && [ "${f[5]}" = "$4" ] && return 0
  done
  return 1
}
rec_has_file() { # PART KIND FILE
  local r f
  for r in "${RECS[@]}"; do
    [[ $r == "$1"$'\t'* ]] || continue
    IFS=$'\t' read -r -a f <<<"$r"
    [ "${f[2]}" = "$2" ] && [ "${f[3]}" = "$3" ] && return 0
  done
  return 1
}
rec_drop() { # PART
  local keep=() r
  for r in "${RECS[@]}"; do [[ $r == "$1"$'\t'* ]] || keep+=("$r"); done
  RECS=("${keep[@]}")
  RECS_CHANGED=1
}
save_recs() {
  local p pending=''
  [ "$DRY" = 0 ] || return 0
  # Keep retry evidence with the originals, even when publishing display status fails.
  for p in "${!PENDING[@]}"; do
    rec_has "$p" || continue
    if [ "$p" = navigation ] && [ "$NAV_UNWRITTEN" = 1 ]; then
      pending+="# unwritten=navigation"$'\n'
    else
      pending+="# pending=$p"$'\n'
    fi
  done
  [ "$RECS_CHANGED" = 1 ] || [ "$pending" != "$SAVED_PENDING" ] || return 0
  [ -d "$GATE" ] || mkdir -p "$GATE" 2>/dev/null
  if [ ${#RECS[@]} -eq 0 ]; then
    rm -f "$GATE/off" || return 1
  else
    { printf '# Plasma Fusion login check: what it switched off (part reason kind file group key before written before-effective)\n'
      printf '%s\n' "${RECS[@]}" && printf '%s' "$pending"; } >"$GATE/off.tmp" &&
      mv -fT "$GATE/off.tmp" "$GATE/off" || return 1
  fi
  RECS_CHANGED=0 SAVED_PENDING=$pending
}

# set_rec PART REASON FILE GROUP KEY STATE [BEFORE-EFFECTIVE]: record the user value once, then
# queue writing STATE.
set_rec() {
  ustate "$3" "$4" "$5"
  rec_has_key "$1" "$3" "$4" "$5" || rec_add "$1" "$2" key "$3" "$4" "$5" "$REPLY" "$6" "${7:--}"
  [ "$REPLY" = "$6" ] || queue_write "$1" "$3" "$4" "$5" "$6"
}

# ---------- the parts ----------

lockshell_dir() {
  local d dirs
  if [ -f "$DATA/plasma/shells/$LOCKSHELL/metadata.json" ]; then REPLY=$DATA/plasma/shells/$LOCKSHELL; return 0; fi
  IFS=: read -r -a dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for d in "${dirs[@]}"; do
    [ -n "$d" ] && [ -f "$d/plasma/shells/$LOCKSHELL/metadata.json" ] && { REPLY=$d/plasma/shells/$LOCKSHELL; return 0; }
  done
  REPLY=
  return 1
}
# sha256 over the package's files and their relative names (the same on every machine).
lockshell_hash() {
  REPLY=$(cd "$1" 2>/dev/null && find . \( -type f -o -type l \) -print0 2>/dev/null |
    LC_ALL=C sort -z | xargs -0r sha256sum 2>/dev/null | sha256sum)
  REPLY=${REPLY%% *}
}
aurorae_installed() { # THEME
  local d dirs
  [ -d "$DATA/aurorae/themes/$1" ] && return 0
  IFS=: read -r -a dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for d in "${dirs[@]}"; do [ -n "$d" ] && [ -d "$d/aurorae/themes/$1" ] && return 0; done
  return 1
}
# PF_GATE_SYSTEM_PLUGINS (tests only) replaces the system plugin directories.
cpp_deco_installed() {
  local d dirs sys
  IFS=: read -r -a dirs <<<"${QT_PLUGIN_PATH:-}"
  IFS=: read -r -a sys <<<"${PF_GATE_SYSTEM_PLUGINS-/usr/lib64/qt6/plugins:/usr/lib/qt6/plugins:/usr/lib/x86_64-linux-gnu/qt6/plugins:/run/current-system/sw/lib/qt-6/plugins}"
  for d in "${dirs[@]}" "${sys[@]}"; do
    [ -n "$d" ] && [ -f "$d/org.kde.kdecoration3/$CPP_DECO.so" ] && return 0
  done
  return 1
}
DECO_ABI_WHY=''
DECO_OK=1
DECO_ABI_NAME='' DECO_ABI_BUILT='' DECO_ABI_LIVE=''
DECO_FALLBACK=''
decoration_record() {
  local d file rec=''
  REPLY=
  if [ "${PF_GATE_DECORATION_RECORD+set}" = set ]; then
    [ -n "$PF_GATE_DECORATION_RECORD" ] && [ -f "$PF_GATE_DECORATION_RECORD" ] && [ -r "$PF_GATE_DECORATION_RECORD" ] || return 1
    REPLY=$PF_GATE_DECORATION_RECORD
    return 0
  fi
  for d in "${SYSTEM_DATA[@]}"; do
    # Build evidence must come from an absolute system data directory, never $DATA or an alias.
    [[ $d == /* && ! $d -ef $DATA ]] || continue
    file=$d/plasma-fusion/built-against/decoration
    [ -f "$file" ] || continue
    [ -z "$rec" ] || [ "$rec" -ef "$file" ] || return 2
    rec=$file
  done
  [ -n "$rec" ] && [ -r "$rec" ] || return 1
  REPLY=$rec
  return 0
}
# The compiled decoration links KDecoration3 and Qt 6 directly (never KWin: on the full profile
# pinned KWin and distro KDecoration intentionally diverge, #194). Both versions are already in
# CUR[], so checking built-against/decoration needs zero extra package-manager queries at login.
decoration_abi_ok() {
  local rec rc=0 text='' line saw_kdec=0 saw_qt=0 built_kdec='' built_qt=''
  local live_kdec='' live_qt='' qv stripped='' kdec_bad=0 qt_bad=0
  local ver_re='^[0-9]+(\.[0-9]+){2,3}$'
  local list_re='^[0-9]+(\.[0-9]+)*(,[0-9]+(\.[0-9]+)*)*$'
  local -a qvs=()
  DECO_ABI_WHY='' DECO_ABI_NAME='' DECO_ABI_BUILT='' DECO_ABI_LIVE=''
  decoration_record || rc=$?
  if [ "$rc" = 2 ]; then
    DECO_ABI_WHY="conflicting built-against/decoration records"
    return 1
  elif [ "$rc" != 0 ]; then
    DECO_ABI_WHY="built-against/decoration record is missing"
    return 1
  fi
  rec=$REPLY
  # The package writes two short lines. Stop at a NUL or the size limit rather than accepting
  # a prefix or silently dropping a NUL inside a version.
  IFS= read -r -d '' -n 4096 text <"$rec" 2>/dev/null && {
    DECO_ABI_WHY="built-against/decoration record is unreadable"
    return 1
  }
  while IFS= read -r line; do
    case $line in
      kdecoration=*)
        if [ "$saw_kdec" = 1 ] || ! [[ ${line#kdecoration=} =~ $ver_re ]]; then
          DECO_ABI_WHY="built-against/decoration record is unreadable"
          return 1
        fi
        saw_kdec=1 built_kdec=${line#kdecoration=} ;;
      qt=*)
        if [ "$saw_qt" = 1 ] || ! [[ ${line#qt=} =~ $ver_re ]]; then
          DECO_ABI_WHY="built-against/decoration record is unreadable"
          return 1
        fi
        saw_qt=1 built_qt=${line#qt=} ;;
      '') ;;
      *)
        DECO_ABI_WHY="built-against/decoration record is unreadable"
        return 1 ;;
    esac
  done <<<"$text"
  if [ "$saw_kdec" = 0 ] || [ "$saw_qt" = 0 ]; then
    DECO_ABI_WHY="built-against/decoration record is unreadable"
    return 1
  fi
  if [ "$VERS_STATE" != ok ]; then
    DECO_ABI_WHY="installed KDecoration and Qt versions could not be determined"
    return 1
  fi
  live_kdec=${CUR[kdecoration]-}
  if [ -z "$live_kdec" ] || [ "$live_kdec" = absent ]; then
    DECO_ABI_WHY="installed KDecoration version could not be determined"
    return 1
  fi
  live_qt=${PF_GATE_QT_VERSION:-${CUR[qt6-qtbase]:-${CUR[qt6-base]:-${CUR[qtbase]:-}}}}
  if [ -z "$live_qt" ] || [ "$live_qt" = absent ]; then
    DECO_ABI_WHY="installed Qt version could not be determined"
    return 1
  fi
  # Debian and Ubuntu number a repacked upstream Qt tarball 6.11.2+dfsg (also +ds or +repack,
  # with a number or not): strip only that repack suffix from each entry, never +really.
  IFS=, read -r -a qvs <<<"$live_qt"
  for qv in "${qvs[@]}"; do
    [[ ! $qv =~ ^(.+)\+(dfsg|ds|repack)[0-9]*$ ]] || qv=${BASH_REMATCH[1]}
    stripped+=${stripped:+,}$qv
  done
  live_qt=$stripped
  [ "$built_kdec" = "$live_kdec" ] || kdec_bad=1
  [ "$built_qt" = "$live_qt" ] || qt_bad=1
  if [ "$kdec_bad" = 0 ] && [ "$qt_bad" = 0 ]; then
    return 0
  fi
  # Prefer reporting non-plain or multi-version blockers before plain single-version rebuilds.
  if [ "$kdec_bad" = 1 ] && ! [[ $live_kdec =~ $list_re ]]; then
    DECO_ABI_WHY="decoration built against KDecoration $built_kdec, installed KDecoration is $live_kdec"
    DECO_ABI_NAME=KDecoration DECO_ABI_BUILT=$built_kdec
    return 1
  fi
  if [ "$qt_bad" = 1 ] && ! [[ $live_qt =~ $list_re ]]; then
    DECO_ABI_WHY="decoration built against Qt $built_qt, installed Qt is $live_qt"
    DECO_ABI_NAME=Qt DECO_ABI_BUILT=$built_qt
    return 1
  fi
  if [ "$kdec_bad" = 1 ] && [[ $live_kdec == *,* ]]; then
    DECO_ABI_WHY="decoration built against KDecoration $built_kdec, installed KDecoration is $live_kdec"
    DECO_ABI_NAME=KDecoration DECO_ABI_BUILT=$built_kdec DECO_ABI_LIVE=$live_kdec
    return 1
  fi
  if [ "$qt_bad" = 1 ] && [[ $live_qt == *,* ]]; then
    DECO_ABI_WHY="decoration built against Qt $built_qt, installed Qt is $live_qt"
    DECO_ABI_NAME=Qt DECO_ABI_BUILT=$built_qt DECO_ABI_LIVE=$live_qt
    return 1
  fi
  if [ "$kdec_bad" = 1 ] && [ "$qt_bad" = 1 ]; then
    DECO_ABI_WHY="decoration built against KDecoration $built_kdec and Qt $built_qt, installed KDecoration is $live_kdec and Qt is $live_qt"
    DECO_ABI_NAME=both
    DECO_ABI_BUILT="KDecoration $built_kdec and Qt $built_qt"
    DECO_ABI_LIVE="KDecoration $live_kdec and Qt $live_qt"
    return 1
  fi
  if [ "$kdec_bad" = 1 ]; then
    DECO_ABI_WHY="decoration built against KDecoration $built_kdec, installed KDecoration is $live_kdec"
    DECO_ABI_NAME=KDecoration DECO_ABI_BUILT=$built_kdec DECO_ABI_LIVE=$live_kdec
    return 1
  fi
  DECO_ABI_WHY="decoration built against Qt $built_qt, installed Qt is $live_qt"
  DECO_ABI_NAME=Qt DECO_ABI_BUILT=$built_qt DECO_ABI_LIVE=$live_qt
  return 1
}
cpp_style_installed() {
  local d dirs sys
  IFS=: read -r -a dirs <<<"${QT_PLUGIN_PATH:-}"
  IFS=: read -r -a sys <<<"${PF_GATE_SYSTEM_PLUGINS-/usr/lib64/qt6/plugins:/usr/lib/qt6/plugins:/usr/lib/x86_64-linux-gnu/qt6/plugins:/run/current-system/sw/lib/qt-6/plugins}"
  for d in "${dirs[@]}" "${sys[@]}"; do
    [ -n "$d" ] && [ -f "$d/styles/plasmafusionstyle.so" ] && return 0
  done
  return 1
}
style_record() {
  local d dirs
  if [ "${PF_GATE_STYLE_RECORD+set}" = set ]; then
    [ -n "$PF_GATE_STYLE_RECORD" ] && [ -f "$PF_GATE_STYLE_RECORD" ] || return 1
    REPLY=$PF_GATE_STYLE_RECORD
    return 0
  fi
  if [ -n "${XDG_DATA_DIRS:-}" ]; then
    IFS=: read -r -a dirs <<<"$XDG_DATA_DIRS"
    for d in "${dirs[@]}"; do
      [ -n "$d" ] && [ -f "$d/plasma-fusion/built-against/style" ] && { REPLY=$d/plasma-fusion/built-against/style; return 0; }
    done
    return 1
  fi
  for d in "$SYSROOT/usr/local/share" "$SYSROOT/usr/share"; do
    [ -f "$d/plasma-fusion/built-against/style" ] && { REPLY=$d/plasma-fusion/built-against/style; return 0; }
  done
  return 1
}
# Login has four seconds for all probes and writes. Keep the three-second per-query cap,
# leaving 100 ms for forced termination and at least 600 ms for the fallbacks.
package_probe() {
  local limit=3 remaining
  if [ "$MODE" = login ]; then
    remaining=$((3300000 - (${EPOCHREALTIME/[.,]/} - T0)))
    [ "$remaining" -gt 0 ] || return 124 # timeout 0 would disable the limit
    if [ "$remaining" -lt 3000000 ]; then
      printf -v limit '%d.%06d' "$((remaining / 1000000))" "$((remaining % 1000000))"
    fi
  fi
  LC_ALL=C timeout -k .1 "$limit" "$@"
}
current_kf_version() {
  local db=${DB:-} prog out line d v='' cached_key='' cached_v='' key='' sorted
  # Ignore pre-KF6 releases without converting the major: 06 is 6 and huge majors must
  # reach kf_at_least for range checking.
  local kf_re='^0*([6-9]|[1-9][0-9]+)(\.[0-9]|$)'
  local -a vs=()
  REPLY=
  [ -n "$db" ] || return 1
  db_tool "$db" || return 1
  prog=$REPLY
  if [ -z "${STAMP:-}" ]; then
    db_stamp "$db"
    STAMP=$REPLY
  fi
  if [ -n "${STAMP:-}" ]; then
    key=$db\|$STAMP
    # Earlier probes cached incomplete lists for padded or multi-digit majors.
    case $db in dpkg | nix) key="kf2|$key" ;; esac
    if [ "$MODE" != deploy ] && [ -f "$GATE/style-kf-cache" ]; then
      { IFS= read -r cached_key; IFS= read -r cached_v; } <"$GATE/style-kf-cache" 2>/dev/null || true
      if [ "$cached_key" = "$key" ]; then
        REPLY=$cached_v
        [ -n "$REPLY" ]
        return $?
      fi
    fi
  fi
  case $db in
    rpm) out=$(package_probe "$prog" -q --qf '%{VERSION}\n' kf6-kconfig 2>/dev/null) || out='' ;;
    pacman)
      out=$(package_probe "$prog" -Q kconfig 2>/dev/null) || out=''
      if [ -n "$out" ]; then
        v=${out#* }; v=${v#*:}; v=${v%%-*}
      fi ;;
    # Every installed version, once (kf_at_least needs each to qualify): binaries of one source
    # at two versions mid-upgrade, two instances in the rpm database, two in a Nix closure.
    dpkg)
      out=$(package_probe "$prog" -W -f "$DPKG_FORMAT" 2>/dev/null) || out=''
      while IFS= read -r line; do
        case $line in
          "installed kf6-kconfig="* | "installed kconfig="*)
            d=${line#*=}; d=${d#*:}; [[ $d != *-* ]] || d=${d%-*}
            [[ $d =~ $kf_re ]] || continue
            [[ ,$v, == *",$d,"* ]] || v+=${v:+,}$d ;;
        esac
      done <<<"$out" ;;
    nix)
      out=$(package_probe "$prog" --query --requisites "$NIX_SW" 2>/dev/null) || out=''
      while IFS= read -r line; do
        line=${line##*/}; line=${line#*-}
        case $line in
          kf6-kconfig-[0-9]* | kconfig-[0-9]*)
            d=${line#*config-}; d=${d%%-*}
            [[ $d =~ $kf_re ]] || continue
            [[ ,$v, == *",$d,"* ]] || v+=${v:+,}$d ;;
        esac
      done <<<"$out" ;;
  esac
  if [ "$db" = rpm ] && [ -n "$out" ]; then
    while IFS= read -r d; do
      [ -n "$d" ] && [[ ,$v, != *",$d,"* ]] && v+=${v:+,}$d
    done <<<"$out"
  fi
  # Several: in version order, as query_versions lists Qt's, whatever order the database gives.
  if [[ $v == *,* ]]; then
    IFS=, read -r -a vs <<<"$v"
    sorted=$(printf '%s\n' "${vs[@]}" | LC_ALL=C sort -V) && [ -n "$sorted" ] &&
      v=${sorted//$'\n'/,}
  fi
  if [ "$DRY" = 0 ] && [ -n "${STAMP:-}" ] && [ -n "$key" ] && [ -n "$v" ]; then
    [ -d "$GATE" ] || mkdir -p "$GATE" 2>/dev/null
    printf '%s\n%s\n' "$key" "$v" >"$GATE/style-kf-cache.tmp" 2>/dev/null &&
      mv -f "$GATE/style-kf-cache.tmp" "$GATE/style-kf-cache" 2>/dev/null || true
  fi
  REPLY=$v
  [ -n "$REPLY" ]
}
# kf_at_least BUILT INSTALLED: true when every installed KDE Frameworks version (one, or a comma
# list: two binaries mid-upgrade) is BUILT or a later release of the same major version. KDE
# Frameworks keep binary compatibility within a major version (community.kde.org/Frameworks/
# Policies), and the style links only their public libraries, so a later release runs a build made
# against an earlier one; an earlier release may lack what the build uses. Only plain dotted
# numbers count. The same check is in plasma-fusion-gate.sh, fusion-config.sh and greeter-apply.sh.
# Return 2 for an out-of-range part so the login notice can distinguish it from a mismatch (1).
kf_at_least() {
  local v i part
  local -a b=() l=() vs=() parts=()
  [[ $1 =~ ^[0-9]+(\.[0-9]+)*$ && $2 =~ ^[0-9]+([.,][0-9]+)*$ ]] || return 1
  # Arithmetic wraps silently. The test builtin checks the decimal range, including parts
  # the comparison would skip after finding an earlier difference.
  IFS=., read -r -a parts <<<"$1,$2" || return 1
  for part in "${parts[@]}"; do
    [ "$part" -ge 0 ] 2>/dev/null || return 2
  done
  IFS=. read -r -a b <<<"$1" || return 1
  IFS=, read -r -a vs <<<"$2" || return 1
  for v in "${vs[@]}"; do
    IFS=. read -r -a l <<<"$v" || return 1
    [ "${l[0]}" -eq "${b[0]}" ] || return 1
    for ((i = 1; i < ${#b[@]} || i < ${#l[@]}; i++)); do
      [ "${l[i]:-0}" -gt "${b[i]:-0}" ] && break
      [ "${l[i]:-0}" -eq "${b[i]:-0}" ] || return 1
    done
  done
  return 0
}
STYLE_ABI_WHY=
STYLE_OK=1
# For a record that names another Qt than the installed one, or a KDE Frameworks the installed one
# cannot run (kf_at_least; the notification says so): which of them, the version the style was
# built for, and the installed version or list.
# Leave LIVE empty for non-plain versions: no build records Debian's 6.11.2+really6.11.1.
STYLE_ABI_NAME='' STYLE_ABI_BUILT='' STYLE_ABI_LIVE='' STYLE_ABI_RANGE=0 STYLE_KF_MAJOR=''
style_abi_ok() { # [qt]: compare Qt only, from the versions already read (no package query)
  local rec line built_kf='' built_qt='' live_kf='' live_qt='' ver_re='^[0-9]+(\.[0-9]+)*$'
  local list_re='^[0-9]+(\.[0-9]+)*(,[0-9]+(\.[0-9]+)*)*$'
  STYLE_ABI_WHY='' STYLE_ABI_NAME='' STYLE_ABI_BUILT='' STYLE_ABI_LIVE='' STYLE_ABI_RANGE=0 STYLE_KF_MAJOR=''
  if ! style_record; then
    STYLE_ABI_WHY="built-against/style record is missing"
    return 1
  fi
  rec=$REPLY
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in
      kf=*) built_kf=${line#kf=} ;;
      qt=*) built_qt=${line#qt=} ;;
    esac
  done <"$rec"
  if [ -z "$built_kf" ] || [ -z "$built_qt" ] ||
     ! [[ $built_kf =~ $ver_re ]] || ! [[ $built_qt =~ $ver_re ]]; then
    STYLE_ABI_WHY="built-against/style record is unreadable"
    return 1
  fi
  live_qt=${PF_GATE_QT_VERSION:-${CUR[qt6-qtbase]:-${CUR[qt6-base]:-${CUR[qtbase]:-}}}}
  if [ -z "$live_qt" ] || [ "$live_qt" = absent ]; then
    STYLE_ABI_WHY="installed Qt version could not be determined"
    return 1
  fi
  # Debian and Ubuntu number a repacked upstream tarball 6.11.2+dfsg (also +ds or +repack, with a
  # number or not): that is upstream Qt 6.11.2, the version a build records. Only such a suffix
  # goes, from each version of a list (two binaries of Qt at different versions, which so still
  # never matches one build); any other one (6.11.2+really6.11.1, a downgrade) never matches.
  local qv stripped=''
  local -a qvs=()
  IFS=, read -r -a qvs <<<"$live_qt"
  for qv in "${qvs[@]}"; do
    [[ ! $qv =~ ^(.+)\+(dfsg|ds|repack)[0-9]*$ ]] || qv=${BASH_REMATCH[1]}
    stripped+=${stripped:+,}$qv
  done
  live_qt=$stripped
  if [ "$built_qt" != "$live_qt" ]; then
    STYLE_ABI_WHY="style built against Qt $built_qt, installed Qt is $live_qt"
    STYLE_ABI_NAME=Qt STYLE_ABI_BUILT=$built_qt STYLE_KF_MAJOR=${built_kf%%.*}
    [[ $live_qt =~ $list_re ]] && STYLE_ABI_LIVE=$live_qt
    return 1
  fi
  [ "${1:-}" != qt ] || return 0
  live_kf=${PF_GATE_KF_VERSION:-}
  if [ -z "$live_kf" ]; then
    current_kf_version && live_kf=$REPLY || live_kf=''
  fi
  if [ -z "$live_kf" ]; then
    STYLE_ABI_WHY="installed KF version could not be determined"
    return 1
  fi
  local result=0
  kf_at_least "$built_kf" "$live_kf" || result=$?
  [ "$result" != 0 ] || return 0
  STYLE_ABI_NAME="KDE Frameworks" STYLE_ABI_BUILT=$built_kf
  if [ "$result" = 2 ]; then
    STYLE_ABI_RANGE=1
    STYLE_ABI_WHY="KF version out of range: built for $built_kf, installed KF is $live_kf"
  else
    [[ $live_kf =~ $list_re ]] && STYLE_ABI_LIVE=$live_kf
    STYLE_ABI_WHY="style needs KF $built_kf or a later ${built_kf%%.*}.x, installed KF is $live_kf"
  fi
  return 1
}

navigation_installed() {
  local d
  for d in "$DATA" "${SYSTEM_DATA[@]}"; do
    [[ $d == /* ]] && [ -f "$d/kwin/effects/plasmafusion_navigation/metadata.json" ] && return 0
  done
  return 1
}

# The QML effect imports KWin internals before the plugin can check the running version.
# Use the installed version already queried for the tested set, never a session probe at login.
NAVIGATION_WHY='' NAV_BLOCKED='' VERIFY_NAVIGATION=0
KWIN_VERSION_RE='^[0-9]+(\.[0-9]+){2,3}$'
navigation_abi_ok() {
  local d file rec='' text='' line built='' installed=${CUR[kwin]-}
  NAVIGATION_WHY="Tablet navigation needs one verifiable installed KWin version"
  [ "$VERS_STATE" = ok ] || return 1
  if [[ $installed =~ ^[0-9.]+(,[0-9.]+)+$ ]]; then
    NAVIGATION_WHY="Tablet navigation found multiple installed KWin versions: $installed"
    return 1
  fi
  [[ $installed =~ $KWIN_VERSION_RE ]] || return 1

  NAVIGATION_WHY="Cannot verify built-against/navigation for KWin $installed"
  for d in "${SYSTEM_DATA[@]}"; do
    # An effect can live in the user's tree, but its build evidence cannot come from there.
    [[ $d == /* && ! $d -ef $DATA ]] || continue
    file=$d/plasma-fusion/built-against/navigation
    [ -f "$file" ] || continue
    [ -z "$rec" ] || [ "$rec" -ef "$file" ] || return 1
    rec=$file
  done
  [ -n "$rec" ] && [ -r "$rec" ] || return 1
  # The package writes two short lines. Stop at a NUL or the size limit rather than accepting
  # a prefix or silently dropping a NUL inside a version.
  IFS= read -r -d '' -n 4096 text <"$rec" && return 1
  while IFS= read -r line; do
    case $line in
      kwin=*)
        [ -z "$built" ] && [[ ${line#kwin=} =~ $KWIN_VERSION_RE ]] || return 1
        built=${line#kwin=} ;;
      qt=* | '') ;;
      *) return 1 ;;
    esac
  done <<<"$text"
  [ -n "$built" ] || return 1
  if [ "$built" != "$installed" ]; then
    NAVIGATION_WHY="Tablet navigation was built for KWin $built, but KWin $installed is installed"
    return 1
  fi
  NAVIGATION_WHY=''
}

desktop_installed() {
  local d dirs
  [ -f "$DATA/plasma/plasmoids/$DESKTOP/metadata.json" ] && return 0
  IFS=: read -r -a dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for d in "${dirs[@]}"; do [ -n "$d" ] && [ -f "$d/plasma/plasmoids/$DESKTOP/metadata.json" ] && return 0; done
  return 1
}
# True when VALUE is plasma-keyboard's desktop file as the keyboard policy names it: in /usr/share
# or another system data directory (XDG_DATA_DIRS, where the policy looks), never the user's own.
osk_policy_value() { # VALUE
  local d dirs
  IFS=: read -r -a dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for d in /usr/share "${dirs[@]}"; do
    [[ $d == /* ]] && [ "$1" = "$d/applications/$OSK" ] && return 0
  done
  return 1
}
# Shared CSS lexical scanner for GTK gtk.css: tracks multiline /* ... */ comments and quoted
# string literals so @import lines inside existing comments are never matched or nested-commented.
GTKCSS_AWK='
function advance_css(s,   i, n, c, c2, cont) {
  n = length(s)
  cont = 0
  i = 1
  while (i <= n) {
    c = substr(s, i, 1)
    c2 = substr(s, i, 2)
    if (in_comment) {
      if (c2 == "*/") { in_comment = 0; i += 2; continue }
      i++
    } else if (quote != "") {
      if (c == "\\") {
        if (i == n) { cont = 1; break }
        i += 2; continue
      }
      if (c == quote) { quote = "" }
      i++
    } else {
      if (c2 == "/*") { in_comment = 1; i += 2; continue }
      if (c == "\"" || c == "\047") { quote = c; i++; continue }
      i++
    }
  }
  if (!cont) quote = ""
}
BEGIN { in_comment = 0; quote = ""; found = 0 }
{
  cr = ""; line = $0
  if (sub(/\r$/, "", line)) cr = "\r"
  is_active = (!in_comment && quote == "" && line ~ /^[ \t]*@import[ \t]+(url\([ \t]*)?["\047]plasma-fusion\.css["\047]([ \t]*\))?[ \t]*;[ \t]*$/)
  is_held = (!in_comment && quote == "" && line ~ /^[ \t]*\/\* plasma-fusion-gate: [ \t]*@import[ \t]+(url\([ \t]*)?["\047]plasma-fusion\.css["\047]([ \t]*\))?[ \t]*;[ \t]* \*\/[ \t]*$/)
  if (mode == "active") {
    if (is_active) { found = 1; exit 0 }
    advance_css(line)
  } else if (mode == "held") {
    if (is_held) { found = 1; exit 0 }
    advance_css(line)
  } else if (mode == "off") {
    if (NR > 1) printf "\n"
    if (is_active) {
      printf "/* plasma-fusion-gate: %s */%s", line, cr
    } else {
      printf "%s%s", line, cr
      advance_css(line)
    }
  } else if (mode == "on") {
    if (NR > 1) printf "\n"
    if (is_held) {
      restored = line
      sub(/^[ \t]*\/\* plasma-fusion-gate: /, "", restored)
      sub(/ \*\/[ \t]*$/, "", restored)
      printf "%s%s", restored, cr
    } else {
      printf "%s%s", line, cr
      advance_css(line)
    }
  }
}
END {
  if (mode == "active" || mode == "held") exit(found ? 0 : 1)
  if ((mode == "off" || mode == "on") && NR > 0 && has_nl) printf "\n"
}'
# Check whether a GTK gtk.css file has an active or gate-commented import of plasma-fusion.css.
# Regular readable files only (refuses FIFOs and directories).
# Exit 0 on match, 1 when absent or clean no-match, 2 when unreadable or on read error.
gtkcss_match() { # FILE active|held
  local css=$1 mode=$2 rc
  [ -e "$css" ] || [ -L "$css" ] || return 1
  [ -f "$css" ] && [ -r "$css" ] || return 2
  LC_ALL=C awk -v mode="$mode" "$GTKCSS_AWK" "$css" 2>/dev/null
  rc=$?
  if [ "$rc" -eq 0 ] || [ "$rc" -eq 1 ]; then return "$rc"; fi
  return 2
}
# Comment out (off) or restore (on) only the active plasma-fusion.css @import line, keeping every
# other line (colors.css import, custom user CSS rules, comments) and line terminators intact.
gtkcss_edit() { # FILE off|on
  local css=$1 mode=$2 has_nl=0 last_byte
  [ -L "$css" ] && css=$(readlink -f "$css")
  [ -f "$css" ] && [ -r "$css" ] || return 1
  if [ -s "$css" ]; then
    last_byte=$(tail -c 1 "$css" 2>/dev/null | od -An -tx1 -v | tr -d ' \n')
    [ -n "$last_byte" ] || return 1
    [ "$last_byte" = "0a" ] && has_nl=1
  fi
  LC_ALL=C awk -v mode="$mode" -v has_nl="$has_nl" "$GTKCSS_AWK" "$css" >"$css.pf-gate.tmp" 2>/dev/null || { rm -f "$css.pf-gate.tmp" 2>/dev/null; return 1; }
  chmod --reference="$css" "$css.pf-gate.tmp" 2>/dev/null
  mv -f "$css.pf-gate.tmp" "$css"
}

# Pure-awk helpers for opt-in Plasma 6.8 Style::Shadow (decorationpolicy=shadow) rules in
# kwinrulesrc: zero Python at login, verbatim block preservation (including KConfig \\ escapes),
# never writes [General] count= and never creates [General] rules= when absent.
SHADOWCSD_SCAN_AWK='
BEGIN {
  u1 = ENVIRON["PF_GATE_SC1"]
  u2 = ENVIRON["PF_GATE_SC2"]
  cur = ""
}
{
  t = $0
  sub(/\r$/, "", t); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
  if (t == "" || substr(t, 1, 1) == "#") next
  if (substr(t, 1, 1) == "[") {
    g = t
    while (g ~ /\[\$[a-zA-Z]*\]$/) sub(/\[\$[a-zA-Z]*\]$/, "", g)
    cur = substr(g, 2, length(g) - 2)
    if (cur == u1) found[u1] = 1
    if (cur == u2) found[u2] = 1
    next
  }
  if (cur == "General") {
    eq = index(t, "=")
    if (eq > 0) {
      k = substr(t, 1, eq - 1); sub(/[ \t]+$/, "", k)
      sub(/\[\$[a-zA-Z]*\]$/, "", k)
      if (k == "Order" || k == "rules") {
        v = substr(t, eq + 1); sub(/^[ \t]+/, "", v)
        n = split(v, a, ",")
        for (i = 1; i <= n; i++) {
          x = a[i]; sub(/^[ \t]+/, "", x); sub(/[ \t]+$/, "", x)
          if (x == u1) found[u1] = 1
          if (x == u2) found[u2] = 1
        }
      }
    }
  }
}
END {
  if (found[u1]) print u1
  if (found[u2]) print u2
  exit((found[u1] || found[u2]) ? 0 : 1)
}'
SHADOWCSD_EXTRACT_AWK='
function list_has(val, target,   n, a, i, x) {
  n = split(val, a, ",")
  for (i = 1; i <= n; i++) {
    x = a[i]; sub(/^[ \t]+/, "", x); sub(/[ \t]+$/, "", x)
    if (x == target) return 1
  }
  return 0
}
BEGIN {
  uid = ENVIRON["PF_GATE_UID"]
  in_sec = 0; cur = ""; n = 0
  has_ord = 0; ord_del = 0; ord_val = ""; rules_val = ""
}
{
  t = $0
  sub(/\r$/, "", t); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
  if (substr(t, 1, 1) == "[") {
    g = t
    while (g ~ /\[\$[a-zA-Z]*\]$/) sub(/\[\$[a-zA-Z]*\]$/, "", g)
    cur = substr(g, 2, length(g) - 2)
    in_sec = (cur == uid)
  } else if (cur == "General" && t != "" && substr(t, 1, 1) != "#") {
    eq = index($0, "=")
    k = (eq > 0 ? substr($0, 1, eq - 1) : t); sub(/^[ \t]+/, "", k); sub(/[ \t]+$/, "", k)
    bk = k; sub(/\[\$[a-zA-Z]*\]$/, "", bk)
    is_del = (k ~ /\[\$[a-zA-Z]*d[a-zA-Z]*\]$/)
    if (is_del && bk == "Order") { ord_del = 1; has_ord = 0; ord_val = "" }
    else if (!is_del && eq > 0 && bk == "Order") {
      v = substr($0, eq + 1); sub(/\r$/, "", v)
      has_ord = 1; ord_del = 0; ord_val = v
    } else if (!is_del && eq > 0 && bk == "rules") {
      v = substr($0, eq + 1); sub(/\r$/, "", v); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
      if (v != "") rules_val = v
    }
  }
  if (in_sec) lines[++n] = $0
}
END {
  while (n > 0 && lines[n] ~ /^[ \t]*\r?$/) n--
  if (n == 0) exit 2
  if (has_ord) ordered = list_has(ord_val, uid)
  else if (rules_val != "") ordered = list_has(rules_val, uid)
  else if (ord_del) ordered = 1
  else {
    raw_inh = ENVIRON["PF_GATE_INHERITED_ORDER"]
    if (substr(raw_inh, 1, 4) == "EXP:") ordered = list_has(substr(raw_inh, 5), uid)
    else ordered = 1
  }
  if (!ordered) print "# pf-gate-ordered=0"
  for (i = 1; i <= n; i++) print lines[i]
}'
SHADOWCSD_STRIP_AWK='
function header(t,   g) {
  g = t
  while (g ~ /\[\$[a-zA-Z]*\]$/) sub(/\[\$[a-zA-Z]*\]$/, "", g)
  return substr(g, 2, length(g) - 2)
}
function strip_list(val,   n, a, i, x, out) {
  n = split(val, a, ",")
  out = ""
  for (i = 1; i <= n; i++) {
    x = a[i]; sub(/^[ \t]+/, "", x); sub(/[ \t]+$/, "", x)
    if (x == "" || (x in drop)) continue
    out = (out == "" ? x : out "," x)
  }
  return out
}
BEGIN {
  n = split(ENVIRON["PF_GATE_UIDS"], u, " ")
  for (i = 1; i <= n; i++) if (u[i] != "") drop[u[i]] = 1
  scount = 0; plen = 0
}
{
  t = $0
  sub(/\r$/, "", t); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
  if (substr(t, 1, 1) == "[") {
    scount++
    sname[scount] = header(t)
    slen[scount] = 1
    slines[scount, 1] = $0
  } else if (scount == 0) {
    pre[++plen] = $0
  } else {
    slen[scount]++
    slines[scount, slen[scount]] = $0
  }
}
END {
  while (plen > 0 && pre[plen] ~ /^[ \t]*\r?$/) plen--
  has_pre = 0
  for (i = 1; i <= plen; i++) if (pre[i] !~ /^[ \t]*\r?$/) has_pre = 1
  has_local_rule = 0
  for (s = 1; s <= scount; s++) {
    if (!(sname[s] in drop) && sname[s] != "General" && substr(sname[s], 1, 1) != "$") has_local_rule = 1
  }
  kept = 0
  for (s = 1; s <= scount; s++) {
    if (sname[s] in drop) continue
    if (sname[s] == "General") {
      on = 0; body_nonblank = 0
      has_hdr_flags = (slines[s, 1] ~ /\[\$[a-zA-Z]*\]/)
      out[++on] = slines[s, 1]
      for (i = 2; i <= slen[s]; i++) {
        line = slines[s, i]
        t = line
        sub(/\r$/, "", t); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
        eq = index(line, "=")
        if (eq > 0 && substr(t, 1, 1) != "#") {
          rawk = substr(line, 1, eq - 1)
          k = rawk; sub(/^[ \t]+/, "", k); sub(/[ \t]+$/, "", k)
          basek = k; sub(/\[\$[a-zA-Z]*\]$/, "", basek)
          is_del = (k ~ /\[\$[a-zA-Z]*d[a-zA-Z]*\]$/)
          if (!is_del && (basek == "Order" || basek == "rules")) {
            v = substr(line, eq + 1); sub(/\r$/, "", v)
            tv = v; sub(/^[ \t]+/, "", tv); sub(/[ \t]+$/, "", tv)
            nv = strip_list(v)
            if (nv == "") {
              if (tv == "" || (basek == "Order" && (has_local_rule || ENVIRON["PF_GATE_INHERITED_ORDER"] != ""))) {
                out[++on] = rawk "="
                body_nonblank = 1
              }
              continue
            }
            line = rawk "=" nv
            out[++on] = line
            body_nonblank = 1
            continue
          }
        }
        out[++on] = line
        if (t != "") body_nonblank = 1
      }
      while (on > 1 && out[on] ~ /^[ \t]*\r?$/) on--
      if (!body_nonblank && !has_hdr_flags) continue
      kept++
      klen[kept] = on
      for (i = 1; i <= on; i++) klines[kept, i] = out[i]
    } else {
      en = slen[s]
      while (en > 1 && slines[s, en] ~ /^[ \t]*\r?$/) en--
      kept++
      klen[kept] = en
      for (i = 1; i <= en; i++) klines[kept, i] = slines[s, i]
    }
  }
  if (kept == 0 && !has_pre) exit 0
  emitted = 0
  if (has_pre) {
    for (i = 1; i <= plen; i++) print pre[i]
    emitted = 1
  }
  for (k = 1; k <= kept; k++) {
    if (emitted) print ""
    for (i = 1; i <= klen[k]; i++) print klines[k, i]
    emitted = 1
  }
}'
SHADOWCSD_RESTORE_AWK='
function header(t,   g) {
  g = t
  while (g ~ /\[\$[a-zA-Z]*\]$/) sub(/\[\$[a-zA-Z]*\]$/, "", g)
  return substr(g, 2, length(g) - 2)
}
function append_list(val,   n, a, i, x, seen, out) {
  out = ""
  n = split(val, a, ",")
  for (i = 1; i <= n; i++) {
    x = a[i]; sub(/^[ \t]+/, "", x); sub(/[ \t]+$/, "", x)
    if (x == "" || (x in seen)) continue
    seen[x] = 1
    out = (out == "" ? x : out "," x)
  }
  for (i = 1; i <= rcount; i++) {
    if (!rordered[i]) continue
    x = ruid[i]
    if (x in seen) continue
    seen[x] = 1
    out = (out == "" ? x : out "," x)
  }
  return out
}
BEGIN {
  rcount = 0
  n = split(ENVIRON["PF_GATE_RESTORE"], R, "\n")
  for (i = 1; i <= n; i++) {
    if (R[i] == "") continue
    split(R[i], p, "\t")
    if (p[1] == "" || p[2] == "") continue
    rcount++
    ruid[rcount] = p[1]
    rordered[rcount] = 1
    rlen[rcount] = 0
    first_ln = 1
    while ((getline l < p[2]) > 0) {
      if (first_ln) {
        first_ln = 0
        if (l ~ /^# pf-gate-ordered=0\r?$/) {
          rordered[rcount] = 0
          continue
        }
      }
      rlen[rcount]++
      rblock[rcount, rlen[rcount]] = l
    }
    close(p[2])
    while (rlen[rcount] > 0 && rblock[rcount, rlen[rcount]] ~ /^[ \t]*\r?$/) rlen[rcount]--
    if (rlen[rcount] == 0) rcount--
  }
  scount = 0; plen = 0; gen_idx = 0
}
{
  t = $0
  sub(/\r$/, "", t); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
  if (substr(t, 1, 1) == "[") {
    scount++
    sname[scount] = header(t)
    has_sec[sname[scount]] = 1
    if (sname[scount] == "General" && gen_idx == 0) gen_idx = scount
    slen[scount] = 1
    slines[scount, 1] = $0
  } else if (scount == 0) {
    pre[++plen] = $0
  } else {
    slen[scount]++
    slines[scount, slen[scount]] = $0
  }
}
END {
  if (rcount == 0) exit 1
  while (plen > 0 && pre[plen] ~ /^[ \t]*\r?$/) plen--
  has_pre = 0
  for (i = 1; i <= plen; i++) if (pre[i] !~ /^[ \t]*\r?$/) has_pre = 1
  existing_non_gen = ""
  for (s = 1; s <= scount; s++) {
    if (sname[s] != "General" && substr(sname[s], 1, 1) != "$") {
      existing_non_gen = (existing_non_gen == "" ? sname[s] : existing_non_gen "," sname[s])
    }
  }
  emitted = 0
  if (has_pre) {
    for (i = 1; i <= plen; i++) print pre[i]
    emitted = 1
  }
  before_end = (gen_idx > 0 ? gen_idx - 1 : scount)
  for (s = 1; s <= before_end; s++) {
    en = slen[s]
    while (en > 1 && slines[s, en] ~ /^[ \t]*\r?$/) en--
    if (emitted) print ""
    for (i = 1; i <= en; i++) print slines[s, i]
    emitted = 1
  }
  for (r = 1; r <= rcount; r++) {
    if (ruid[r] in has_sec) continue
    if (emitted) print ""
    for (i = 1; i <= rlen[r]; i++) print rblock[r, i]
    emitted = 1
  }
  if (gen_idx > 0) {
    saw_order = 0; order_del = 0; rules_val = ""
    en = slen[gen_idx]
    while (en > 1 && slines[gen_idx, en] ~ /^[ \t]*\r?$/) en--
    for (i = 2; i <= en; i++) {
      line = slines[gen_idx, i]
      t = line; sub(/\r$/, "", t); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
      eq = index(line, "=")
      if (t != "" && substr(t, 1, 1) != "#") {
        k = (eq > 0 ? substr(line, 1, eq - 1) : t); sub(/^[ \t]+/, "", k); sub(/[ \t]+$/, "", k)
        basek = k; sub(/\[\$[a-zA-Z]*\]$/, "", basek)
        is_del = (k ~ /\[\$[a-zA-Z]*d[a-zA-Z]*\]$/)
        if (is_del && basek == "Order") { order_del = 1; saw_order = 0 }
        else if (!is_del && eq > 0 && basek == "Order") { saw_order = 1; order_del = 0 }
        else if (!is_del && eq > 0 && basek == "rules") {
          rv = substr(line, eq + 1); sub(/\r$/, "", rv); sub(/^[ \t]+/, "", rv); sub(/[ \t]+$/, "", rv)
          if (rv != "") rules_val = rv
        }
      }
    }
    if (emitted) print ""
    print slines[gen_idx, 1]
    for (i = 2; i <= en; i++) {
      line = slines[gen_idx, i]
      t = line; sub(/\r$/, "", t); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
      eq = index(line, "=")
      if (eq > 0 && substr(t, 1, 1) != "#") {
        rawk = substr(line, 1, eq - 1)
        k = rawk; sub(/^[ \t]+/, "", k); sub(/[ \t]+$/, "", k)
        basek = k; sub(/\[\$[a-zA-Z]*\]$/, "", basek)
        is_del = (k ~ /\[\$[a-zA-Z]*d[a-zA-Z]*\]$/)
        if (!is_del && basek == "Order") {
          v = substr(line, eq + 1); sub(/\r$/, "", v)
          print rawk "=" append_list(v)
          continue
        }
        if (!is_del && basek == "rules") {
          v = substr(line, eq + 1); sub(/\r$/, "", v)
          tv = v; sub(/^[ \t]+/, "", tv); sub(/[ \t]+$/, "", tv)
          if (tv != "") {
            print rawk "=" append_list(v)
            continue
          }
        }
      }
      print line
    }
    if (!saw_order) {
      if (rules_val != "") seed = rules_val
      else {
        raw_inh = (order_del ? "" : ENVIRON["PF_GATE_INHERITED_ORDER"])
        if (substr(raw_inh, 1, 4) == "EXP:") seed = substr(raw_inh, 5)
        else seed = existing_non_gen
      }
      print "Order=" append_list(seed)
    }
    emitted = 1
    for (s = gen_idx + 1; s <= scount; s++) {
      en = slen[s]
      while (en > 1 && slines[s, en] ~ /^[ \t]*\r?$/) en--
      if (emitted) print ""
      for (i = 1; i <= en; i++) print slines[s, i]
      emitted = 1
    }
  } else {
    raw_inh = ENVIRON["PF_GATE_INHERITED_ORDER"]
    if (substr(raw_inh, 1, 4) == "EXP:") seed = substr(raw_inh, 5)
    else seed = existing_non_gen
    if (emitted) print ""
    print "[General]"
    print "Order=" append_list(seed)
  }
}'
shadowcsd_scan() {
  local kr=$CONFIG/kwinrulesrc
  [ -f "$kr" ] && [ -r "$kr" ] || return 1
  PF_GATE_SC1=$SHADOW_CSD_UUID_CHROMIUM PF_GATE_SC2=$SHADOW_CSD_UUID_STEAM \
    LC_ALL=C awk "$SHADOWCSD_SCAN_AWK" "$kr" 2>/dev/null
}
# Plasma >= 6.8 (6.7.90+) is required for KDecoration3 Style::Shadow / decorationpolicy=shadow.
shadowcsd_plasma_ok() {
  local installed=${CUR[kwin]-} v major minor patch smaj smin
  local -a vs=()
  [ "$VERS_STATE" = ok ] && [ -n "$installed" ] && [ "$installed" != absent ] || return 1
  IFS=, read -r -a vs <<<"$installed"
  for v in "${vs[@]}"; do
    [[ $v =~ ^([0-9]+)\.([0-9]+)(\.([0-9]+))? ]] || return 1
    major=${BASH_REMATCH[1]} minor=${BASH_REMATCH[2]} patch=${BASH_REMATCH[4]:-0}
    plasma_series "$v" || return 1
    smaj=${REPLY%%.*} smin=${REPLY#*.}
    if [ "$((10#$smaj))" -lt 6 ]; then return 1; fi
    if [ "$((10#$smaj))" -eq 6 ] && [ "$((10#$smin))" -lt 8 ]; then return 1; fi
    # 6.7.80 maps to series 6.8 as Beta 1, before decorationpolicy=shadow landed in 6.7.90.
    if [ "$((10#$major))" -eq 6 ] && [ "$((10#$minor))" -eq 7 ] && [ "$((10#$patch))" -lt 90 ]; then return 1; fi
  done
  return 0
}
shadowcsd_off_edit() {
  local kr=$CONFIG/kwinrulesrc uids uid saved tmp rc raw_inherited='' inherited=''
  [ -L "$kr" ] && kr=$(readlink -f "$kr")
  [ -f "$kr" ] && [ -r "$kr" ] || return 0
  raw_inherited=$(shadowcsd_inherited_order)
  inherited=${raw_inherited#EXP:}
  (
    mkdir -p "$ROOT" "$GATE/saved" 2>/dev/null || exit 1
    if command -v flock >/dev/null 2>&1; then
      exec 9>"$ROOT/shadow-csd-rules.lock" 2>/dev/null || exit 1
      flock -x -w 1 9 || exit 1
    fi
    uids=$(PF_GATE_SC1=$SHADOW_CSD_UUID_CHROMIUM PF_GATE_SC2=$SHADOW_CSD_UUID_STEAM \
      LC_ALL=C awk "$SHADOWCSD_SCAN_AWK" "$kr" 2>/dev/null) || exit 0
    while IFS= read -r uid; do
      [ -n "$uid" ] || continue
      saved=$GATE/saved/shadowcsd-$uid.ini
      if [ ! -f "$saved" ]; then
        tmp=$(mktemp "$saved.XXXXXXXX" 2>/dev/null) || exit 1
        rc=0
        PF_GATE_UID=$uid PF_GATE_INHERITED_ORDER=$raw_inherited LC_ALL=C awk "$SHADOWCSD_EXTRACT_AWK" "$kr" >"$tmp" 2>/dev/null || rc=$?
        if [ "$rc" = 0 ] && [ -s "$tmp" ]; then
          mv -nT "$tmp" "$saved" 2>/dev/null && [ ! -e "$tmp" ] || { rm -f "$tmp" 2>/dev/null; exit 1; }
        elif [ "$rc" = 2 ]; then
          rm -f "$tmp" 2>/dev/null
        else
          rm -f "$tmp" 2>/dev/null
          exit 1
        fi
      fi
    done <<<"$uids"
    PF_GATE_UIDS="${SHADOW_CSD_UUIDS[*]}" PF_GATE_INHERITED_ORDER=$inherited LC_ALL=C awk "$SHADOWCSD_STRIP_AWK" "$kr" >"$kr.pf-gate.tmp" 2>/dev/null || {
      rm -f "$kr.pf-gate.tmp" 2>/dev/null
      exit 1
    }
    if [ ! -s "$kr.pf-gate.tmp" ]; then
      rm -f "$kr.pf-gate.tmp" "$kr" 2>/dev/null || exit 1
    else
      chmod --reference="$kr" "$kr.pf-gate.tmp" 2>/dev/null
      mv -f "$kr.pf-gate.tmp" "$kr" 2>/dev/null || { rm -f "$kr.pf-gate.tmp" 2>/dev/null; exit 1; }
    fi
  )
}
shadowcsd_inherited_order() {
  local d f line_order='' fallback_rules=''
  local -a dirs=("$CONFIG/kdedefaults") xdg_dirs=()
  IFS=: read -r -a xdg_dirs <<<"${XDG_CONFIG_DIRS:-/etc/xdg}"
  for d in "${xdg_dirs[@]}"; do
    d=${d%/}
    [ -n "$d" ] && [ "$d" != "$CONFIG" ] && [ "$d" != "$CONFIG/kdedefaults" ] || continue
    dirs+=("$d")
  done
  for d in "${dirs[@]}"; do
    f=$d/kwinrulesrc
    [ -f "$f" ] && [ -r "$f" ] || continue
    line_order=$(LC_ALL=C awk '
      function hdr(t,   g) { g = t; while (g ~ /\[\$[a-zA-Z]*\]$/) sub(/\[\$[a-zA-Z]*\]$/, "", g); return substr(g, 2, length(g) - 2) }
      BEGIN { sec = ""; ord = ""; has_ord = 0; del_ord = 0; rul = "" }
      {
        t = $0; sub(/\r$/, "", t); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
        if (substr(t, 1, 1) == "[") { sec = hdr(t); next }
        if (sec != "General" || t == "" || substr(t, 1, 1) == "#") next
        eq = index($0, "=")
        k = (eq > 0 ? substr($0, 1, eq - 1) : t); sub(/^[ \t]+/, "", k); sub(/[ \t]+$/, "", k)
        bk = k; sub(/\[\$[a-zA-Z]*\]$/, "", bk)
        if (k ~ /\[\$[a-zA-Z]*d[a-zA-Z]*\]$/) { if (bk == "Order") { del_ord = 1; has_ord = 0; ord = "" }; next }
        if (eq == 0) next
        v = substr($0, eq + 1); sub(/\r$/, "", v); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
        if (bk == "Order") { ord = v; has_ord = 1; del_ord = 0 }
        else if (bk == "rules" && v != "" && rul == "") { rul = v }
      }
      END {
        if (del_ord) print "DEL"
        else if (has_ord) print "ORD:" ord
        else if (rul != "") print "RUL:" rul
      }
    ' "$f" 2>/dev/null || true)
    case $line_order in
      DEL) printf ''; return 0 ;;
      ORD:*) printf 'EXP:%s' "${line_order#ORD:}"; return 0 ;;
      RUL:*) [ -n "$fallback_rules" ] || fallback_rules=${line_order#RUL:} ;;
    esac
  done
  [ -z "$fallback_rules" ] || printf 'EXP:%s' "$fallback_rules"
}
shadowcsd_pref_on() {
  local d f val=''
  local -a dirs=("$CONFIG" "$CONFIG/kdedefaults") xdg_dirs=()
  IFS=: read -r -a xdg_dirs <<<"${XDG_CONFIG_DIRS:-/etc/xdg}"
  for d in "${xdg_dirs[@]}"; do
    d=${d%/}
    [ -n "$d" ] && [ "$d" != "$CONFIG" ] && [ "$d" != "$CONFIG/kdedefaults" ] || continue
    dirs+=("$d")
  done
  for d in "${dirs[@]}"; do
    f=$d/plasmafusionrc
    [ -f "$f" ] && [ -r "$f" ] || continue
    val=$(LC_ALL=C awk '
      function hdr(t,   g) { g = t; while (g ~ /\[\$[a-zA-Z]*\]$/) sub(/\[\$[a-zA-Z]*\]$/, "", g); return substr(g, 2, length(g) - 2) }
      BEGIN { sec = ""; found = 0; del = 0; out = "" }
      {
        t = $0; sub(/\r$/, "", t); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
        if (substr(t, 1, 1) == "[") { sec = hdr(t); next }
        if (sec != "Decoration" || t == "" || substr(t, 1, 1) == "#") next
        eq = index($0, "=")
        k = (eq > 0 ? substr($0, 1, eq - 1) : t); sub(/^[ \t]+/, "", k); sub(/[ \t]+$/, "", k)
        bk = k; sub(/\[\$[a-zA-Z]*\]$/, "", bk)
        if (bk != "ShadowCsd") next
        if (k ~ /\[\$[a-zA-Z]*d[a-zA-Z]*\]$/) { del = 1; found = 0; out = ""; next }
        if (eq == 0) next
        v = substr($0, eq + 1); sub(/\r$/, "", v); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
        out = v; found = 1; del = 0
      }
      END {
        if (del) print "DEL"
        else if (found) print "VAL:" out
      }
    ' "$f" 2>/dev/null || true)
    case $val in
      DEL) return 1 ;;
      VAL:*)
        case ${val#VAL:} in
          [Tt][Rr][Uu][Ee] | [Yy][Ee][Ss] | [Oo][Nn] | 1) return 0 ;;
          *) return 1 ;;
        esac ;;
    esac
  done
  return 1
}
shadowcsd_on_edit() {
  local kr=$CONFIG/kwinrulesrc src uid saved spec='' inherited=''
  for uid in "${SHADOW_CSD_UUIDS[@]}"; do
    rec_has_file shadowcsd shadowcsd "$uid" || continue
    saved=$GATE/saved/shadowcsd-$uid.ini
    if [ -f "$saved" ] && [ -r "$saved" ]; then
      spec+="$uid"$'\t'"$saved"$'\n'
    elif [ -e "$saved" ] || [ -L "$saved" ]; then
      return 1
    fi
  done
  [ -n "$spec" ] || return 0
  inherited=$(shadowcsd_inherited_order)
  [ -L "$kr" ] && kr=$(readlink -f "$kr")
  (
    mkdir -p "$ROOT" "$CONFIG" 2>/dev/null || exit 1
    if command -v flock >/dev/null 2>&1; then
      exec 9>"$ROOT/shadow-csd-rules.lock" 2>/dev/null || exit 1
      flock -x -w 1 9 || exit 1
    fi
    shadowcsd_pref_on || exit 0
    if [ -f "$kr" ]; then
      [ -r "$kr" ] || exit 1
      src=$kr
    else
      src=/dev/null
    fi
    PF_GATE_RESTORE=$spec PF_GATE_INHERITED_ORDER=$inherited LC_ALL=C awk "$SHADOWCSD_RESTORE_AWK" "$src" >"$kr.pf-gate.tmp" 2>/dev/null || {
      rm -f "$kr.pf-gate.tmp" 2>/dev/null
      exit 1
    }
    [ "$src" = /dev/null ] || chmod --reference="$src" "$kr.pf-gate.tmp" 2>/dev/null
    mv -f "$kr.pf-gate.tmp" "$kr" 2>/dev/null || { rm -f "$kr.pf-gate.tmp" 2>/dev/null; exit 1; }
  )
}

deco_noplugin_on() {
  eff kwinrc org.kde.kdecoration2 NoPlugin || return 1
  case ${REPLY,,} in
    true | yes | on | 1) return 0 ;;
    *) return 1 ;;
  esac
}
part_on() {
  local g
  case $1 in
    lockscreen)
      [ -f "$DROPIN" ] || { [ "${PENDING[lockscreen]-}" = 1 ] &&
        { [ -e "$DROPIN" ] || [ -e "$DBSVC" ]; }; } ;;
    decoration) ! deco_noplugin_on && eff kwinrc org.kde.kdecoration2 library && [ "$REPLY" = "$CPP_DECO" ] ;;
    shadowcsd) shadowcsd_scan >/dev/null ;;
    style) eff kdeglobals KDE widgetStyle && [ "$REPLY" = "$CPP_STYLE" ] ;;
    snap) eff kwinrc Plugins plasmafusion-snapEnabled && [ "$REPLY" = true ] ;;
    attach) eff kwinrc Plugins plasmafusion-attachEnabled && [ "$REPLY" = true ] ;;
    placement) eff kwinrc Plugins plasmafusion-placementEnabled && [ "$REPLY" = true ] ;;
    workspaces) eff kwinrc Plugins plasmafusion-workspacesEnabled && [ "$REPLY" = true ] ;;
    scratchpad) eff kwinrc Plugins plasmafusion-scratchpadEnabled && [ "$REPLY" = true ] ;;
    presentation) eff kwinrc Plugins plasmafusion-presentationEnabled && [ "$REPLY" = true ] ;;
    outline) eff kwinrc Outline QmlPath && [[ $REPLY == *plasmafusion* ]] ;;
    switcher)
      { eff kwinrc TabBox LayoutName && [ "$REPLY" = "$SWITCHER" ]; } ||
        { eff kwinrc TabBoxAlternative LayoutName && [ "$REPLY" = "$SWITCHER" ]; } ;;
    tablet) eff kwinrc Plugins plasmafusion-tabletEnabled && [ "$REPLY" = true ] ;;
    navigation)
      # KWin checks hasKey first. KConfig treats every other present bool spelling as true.
      [[ $NAV_STATE == *=* ]] || return 1
      REPLY=${NAV_STATE#*=}
      case ${REPLY,,} in false | no | off | 0) return 1 ;; *) return 0 ;; esac ;;
    desktop)
      for g in "${DESK_GROUPS[@]}"; do ustate "$APPLETSRC" "$g" plugin && [ "$REPLY" = "=$DESKTOP" ] && return 0; done
      return 1 ;;
    # Only the values the Fusion keyboard policy writes; the user file only (the system's value is
    # Fedora's default).
    inputmethod) ustate kwinrc Wayland InputMethod && { [ "$REPLY" = = ] || osk_policy_value "${REPLY#=}"; } ;;
    powerfx | pengarage) [ -L "$CONFIG/$WANTS_REL/${UNIT[$1]}" ] || [ -e "$CONFIG/$WANTS_REL/${UNIT[$1]}" ] ;;
    gtkcss) gtkcss_match "$CONFIG/gtk-3.0/gtk.css" active || gtkcss_match "$CONFIG/gtk-4.0/gtk.css" active ;;
    *) return 1 ;;
  esac
}

variant() { # REPLY = Dark or Light
  local r g b
  eff kdeglobals KDE LookAndFeelPackage
  case $REPLY in "$LIGHT") REPLY=Light; return ;; "$DARK") REPLY=Dark; return ;; esac
  eff kdeglobals General ColorScheme
  case $REPLY in *Light*) REPLY=Light; return ;; *Dark*) REPLY=Dark; return ;; esac
  if eff kdeglobals Colors:Window BackgroundNormal && IFS=, read -r r g b <<<"$REPLY" &&
    [[ $r =~ ^[[:digit:]]+$ && $g =~ ^[[:digit:]]+$ && $b =~ ^[[:digit:]]+$ ]] && [ $(((r * 299 + g * 587 + b * 114) / 1000)) -gt 127 ]; then
    REPLY=Light
  else
    REPLY=Dark
  fi
}

FILEOPS=()
DID=()
keep_override() { # FILE PREFIX
  local tmp
  [ -f "$1" ] || return 1
  tmp=$(mktemp "$2.XXXXXXXX") || return 1
  mv -fT "$1" "$tmp" || { rm -f "$tmp"; return 1; }
  say "  kept $1 as $tmp"
}
off_lockscreen() { # REASON
  local saved
  if ! rec_has lockscreen dropin; then
    # A failed cleanup can leave a completed hold's copies. Move them out of the
    # restore slots before the new journal can claim them, even across interruption.
    for saved in "$SAVED_DROPIN" "$SAVED_DBSVC"; do
      [ "$DRY" = 0 ] && [ -e "$saved" ] || continue
      if ! keep_override "$saved" "$saved.previous"; then
        say "  error: could not set aside the previous $saved"
        RETRY[lockscreen]=1
        return 1
      fi
    done
    rec_add lockscreen "$1" dropin - - - =present - -
  fi
  FILEOPS+=(dropin-off)
  DID+=("lock screen: Plasma's own (drop-in and log-out greeter override moved to $GATE/saved/)")
}
deco_fallback_label() {
  if [ -n "$DECO_FALLBACK" ]; then
    REPLY=$DECO_FALLBACK
    return 0
  fi
  eff kwinrc org.kde.kdecoration2 library
  if [ "$REPLY" = "$BREEZE_DECO" ]; then
    REPLY="the Breeze title bars"
  else
    REPLY="the Aurorae title bars"
  fi
}
off_decoration() {
  local v left='' lib theme before_lib before_theme deflib='' deftheme=''
  variant; v=$REPLY
  eff plasmafusionrc Decoration ButtonStyle && [ "$REPLY" = LeftCircles ] && left=-Left
  lower kwinrc org.kde.kdecoration2 library && deflib=$REPLY
  lower kwinrc org.kde.kdecoration2 theme && deftheme=$REPLY
  if [ -z "$left" ] && [ "$deflib" = "$AURORAE" ] && [[ $deftheme =~ ^__aurorae__svg__PlasmaFusion(Dark|Light)$ ]] &&
    aurorae_installed "${deftheme#__aurorae__svg__}"; then
    # The Global Theme (kdedefaults) already names the Aurorae theme: drop the user's keys, so the
    # title bars follow it when startplasma or Follow sunset switches between light and dark.
    lib=- theme=$deftheme
  elif aurorae_installed "PlasmaFusion$v$left"; then
    lib=$AURORAE theme=__aurorae__svg__PlasmaFusion$v$left
  else
    lib=$BREEZE_DECO theme=Breeze left=
  fi
  if [ "$lib" = "$BREEZE_DECO" ]; then
    DECO_FALLBACK="the Breeze title bars"
  else
    DECO_FALLBACK="the Aurorae title bars"
  fi
  eff kwinrc org.kde.kdecoration2 library && before_lib="=$REPLY" || before_lib=-
  eff kwinrc org.kde.kdecoration2 theme && before_theme="=$REPLY" || before_theme=-
  if [ "$lib" = - ]; then
    set_rec decoration "$1" kwinrc org.kde.kdecoration2 library - "$before_lib"
    set_rec decoration "$1" kwinrc org.kde.kdecoration2 theme - "$before_theme"
  else
    set_rec decoration "$1" kwinrc org.kde.kdecoration2 library "=$lib" "$before_lib"
    set_rec decoration "$1" kwinrc org.kde.kdecoration2 theme "=$theme" "$before_theme"
  fi
  if [ -n "$left" ]; then
    # The -Left Aurorae themes draw the circles from these lists (as the settings module does).
    set_rec decoration "$1" kwinrc org.kde.kdecoration2 ButtonsOnLeft =XIA
    set_rec decoration "$1" kwinrc org.kde.kdecoration2 ButtonsOnRight =_
  fi
  DECO_HELD_NOW=1
  DID+=("decoration: $CPP_DECO -> $theme")
}
off_shadowcsd() {
  local uids uid
  uids=$(shadowcsd_scan) || return 0
  while IFS= read -r uid; do
    [ -n "$uid" ] || continue
    rec_has_file shadowcsd shadowcsd "$uid" || rec_add shadowcsd "$1" shadowcsd "$uid" - - =present =removed -
  done <<<"$uids"
  FILEOPS+=(shadowcsd-off)
  DID+=("shadow-only CSD rules off")
}
off_style() {
  local before defstyle=''
  lower kdeglobals KDE widgetStyle && defstyle=$REPLY
  eff kdeglobals KDE widgetStyle && before="=$REPLY" || before=-
  if [ "$defstyle" = "$BREEZE_STYLE" ] && [ "$FUSION" = 0 ]; then
    set_rec style "$1" kdeglobals KDE widgetStyle - "$before"
  else
    set_rec style "$1" kdeglobals KDE widgetStyle "=$BREEZE_STYLE" "$before"
  fi
  DID+=("style: $CPP_STYLE -> $BREEZE_STYLE")
}
off_tablet() {
  # Written as false, not removed: the script's EnabledByDefault is not this check's to know.
  set_rec tablet "$1" kwinrc Plugins plasmafusion-tabletEnabled =false
  DID+=("KWin script plasmafusion-tablet off")
}
off_navigation() {
  VERIFY_NAVIGATION=1
  # Even on retry, a timeout can land between writing false and updating the journal.
  if [ "$DRY" = 0 ]; then NAV_UNWRITTEN=0 PENDING[navigation]=1; fi
  set_rec navigation "$1" kwinrc Plugins plasmafusion_navigationEnabled =false
  DID+=("navigation effect plasmafusion_navigation off")
}
off_desktop() {
  local g
  for g in "${DESK_GROUPS[@]}"; do
    ustate "$APPLETSRC" "$g" plugin && [ "$REPLY" = "=$DESKTOP" ] && set_rec desktop "$1" "$APPLETSRC" "$g" plugin "=$FOLDER"
  done
  DID+=("desktop: Folder View instead of $DESKTOP")
}
off_inputmethod() {
  set_rec inputmethod "$1" kwinrc Wayland InputMethod -
  DID+=("on-screen keyboard: the system's default")
}
off_link() { # PART REASON
  local rel=$WANTS_REL/${UNIT[$1]} target
  target=$(readlink "$CONFIG/$rel" 2>/dev/null) || target=-
  [ -n "$target" ] || target=-
  rec_has "$1" link || rec_add "$1" "$2" link "$rel" - - "$target" - -
  FILEOPS+=("link-off:$1")
  DID+=("user service ${UNIT[$1]} not started (link moved to $GATE/saved/)")
}
off_powerfx() { off_link powerfx "$1"; }
off_pengarage() { off_link pengarage "$1"; }
off_gtkcss() {
  local rel
  for rel in "${GTKCSS_FILES[@]}"; do
    gtkcss_match "$CONFIG/$rel" active || continue
    rec_has_file gtkcss gtkcss "$rel" || rec_add gtkcss "$1" gtkcss "$rel" - - =active =commented -
    FILEOPS+=("gtkcss-off:$rel")
  done
  DID+=("GTK CSS: Plasma Fusion import disabled")
}
off_snap() { set_rec snap "$1" kwinrc Plugins plasmafusion-snapEnabled -; DID+=("KWin script plasmafusion-snap off"); }
off_attach() { set_rec attach "$1" kwinrc Plugins plasmafusion-attachEnabled -; DID+=("KWin script plasmafusion-attach off"); }
off_placement() { set_rec placement "$1" kwinrc Plugins plasmafusion-placementEnabled -; DID+=("KWin script plasmafusion-placement off"); }
off_workspaces() { set_rec workspaces "$1" kwinrc Plugins plasmafusion-workspacesEnabled -; DID+=("KWin script plasmafusion-workspaces off"); }
off_scratchpad() { set_rec scratchpad "$1" kwinrc Plugins plasmafusion-scratchpadEnabled -; DID+=("KWin script plasmafusion-scratchpad off"); }
off_presentation() { set_rec presentation "$1" kwinrc Plugins plasmafusion-presentationEnabled -; DID+=("KWin script plasmafusion-presentation off"); }
off_outline() { set_rec outline "$1" kwinrc Outline QmlPath -; DID+=("snap-zone outline: KWin's own"); }
off_switcher() {
  local g
  for g in TabBox TabBoxAlternative; do
    eff kwinrc "$g" LayoutName && [ "$REPLY" = "$SWITCHER" ] || continue
    # A Global Theme without a switcher of its own leaves Fusion's in kdedefaults: override it.
    if lower kwinrc "$g" LayoutName && [ "$REPLY" = "$SWITCHER" ]; then
      set_rec switcher "$1" kwinrc "$g" LayoutName "=$KWIN_SWITCHER"
    else
      set_rec switcher "$1" kwinrc "$g" LayoutName -
    fi
    # fusion-config.sh's values for the Fusion switcher, back to KWin's defaults.
    ustate kwinrc "$g" DesktopMode
    [ "$REPLY" = =0 ] && set_rec switcher "$1" kwinrc "$g" DesktopMode -
    ustate kwinrc "$g" HighlightWindows
    [ "$REPLY" = =false ] && set_rec switcher "$1" kwinrc "$g" HighlightWindows -
  done
  DID+=("window switcher: KWin's own")
}

# Put recorded keys back while they still hold what was written here. RELAXED (decoration): the
# library and theme come back whenever the title bars are still a Plasma Fusion Aurorae theme,
# because every Global Theme apply (also the automatic light/dark switch) rewrites them.
restore_keys() { # PART [relaxed]
  local r f cur lib theme ok=1
  if [ "${2:-}" = relaxed ] && [ "$1" = decoration ]; then
    eff kwinrc org.kde.kdecoration2 library; lib=$REPLY
    eff kwinrc org.kde.kdecoration2 theme; theme=$REPLY
    ok=0
    case $lib in "$AURORAE" | org.kde.kwin.aurorae) [[ $theme == __aurorae__svg__PlasmaFusion* ]] && ok=1 ;; esac
    if [ "$ok" = 0 ]; then
      # Or the user file still holds the fallback written here (Breeze when the Aurorae themes were
      # missing). Not for a removed key: a Global Theme apply removes it too (Breeze chosen).
      for r in "${RECS[@]}"; do
        IFS=$'\t' read -r -a f <<<"$r"
        [ "${f[0]}" = "$1" ] && [ "${f[5]}" = library ] && [ "${f[7]}" != - ] && ustate kwinrc org.kde.kdecoration2 library &&
          [ "$REPLY" = "${f[7]}" ] && ok=1
      done
    fi
    if [ "$ok" = 0 ]; then
      say "  decoration: left as $lib ${theme:+($theme)}, changed since it was switched"
    elif ! cpp_deco_installed; then
      say "  decoration: $CPP_DECO is not installed; the title bars stay $theme"
      return 0
    elif ! decoration_abi_ok; then
      deco_fallback_label
      say "  decoration: $CPP_DECO (${DECO_ABI_WHY:-ABI mismatch}); $REPLY stay"
      return 0
    else
      DECO_RESTORED_OK=1
    fi
  elif [ "${2:-}" = relaxed ] && [ "$1" = style ]; then
    eff kdeglobals KDE widgetStyle; lib=$REPLY
    ok=0
    for r in "${RECS[@]}"; do
      IFS=$'\t' read -r -a f <<<"$r"
      [ "${f[0]}" = style ] && [ "${f[5]}" = widgetStyle ] || continue
      if [ "${f[7]}" != - ]; then
        ustate kdeglobals KDE widgetStyle && [ "$REPLY" = "${f[7]}" ] && ok=1
      elif [ "$lib" = "$BREEZE_STYLE" ]; then
        ok=1
      fi
    done
    if [ "$ok" = 0 ]; then
      say "  style: left as ${lib:-<default>}, changed since it was switched"
    elif ! cpp_style_installed; then
      say "  style: $CPP_STYLE is not installed; widget style stays ${lib:-$BREEZE_STYLE}"
      return 0
    elif ! style_abi_ok; then
      say "  style: $CPP_STYLE (${STYLE_ABI_WHY:-ABI mismatch}); widget style stays ${lib:-$BREEZE_STYLE}"
      return 0
    fi
  fi
  for r in "${RECS[@]}"; do
    IFS=$'\t' read -r -a f <<<"$r"
    [ "${f[0]}" = "$1" ] && [ "${f[2]}" = key ] || continue
    ustate "${f[3]}" "${f[4]}" "${f[5]}"
    cur=$REPLY
    if [ "${2:-}" = relaxed ] && { { [ "$1" = decoration ] && [[ ${f[5]} =~ ^(library|theme)$ ]]; } || { [ "$1" = style ] && [ "${f[5]}" = widgetStyle ]; }; }; then
      [ "$ok" = 1 ] || continue
      # Back to the effective value from before: leave it to kdedefaults when that gives it.
      if [[ ${f[8]} == =* ]] && ! { lower "${f[3]}" "${f[4]}" "${f[5]}" && [ "=$REPLY" = "${f[8]}" ]; }; then
        [ "$cur" = "${f[8]}" ] || queue_write "$1" "${f[3]}" "${f[4]}" "${f[5]}" "${f[8]}"
      else
        [ "$cur" = - ] || queue_write "$1" "${f[3]}" "${f[4]}" "${f[5]}" -
      fi
    elif [ "$cur" = "${f[7]}" ]; then
      [ "$cur" = "${f[6]}" ] || queue_write "$1" "${f[3]}" "${f[4]}" "${f[5]}" "${f[6]}"
    else
      say "  $1: ${f[3]} [${f[4]}] ${f[5]} left as it is (changed since it was switched)"
    fi
  done
  RESTORING+=("$1")
}
restore_lockscreen() {
  if rec_has lockscreen dropin; then
    if [ -f "$DROPIN" ] && [ ! -e "$SAVED_DBSVC" ]; then
      say "  lock screen: drop-in already back"
    elif [ ! -f "$SAVED_DROPIN" ] && [ ! -e "$SAVED_DBSVC" ]; then
      say "  lock screen: no saved drop-in; stays Plasma's own (lockscreen-enable.sh turns it on)"
    elif ! lockshell_dir; then
      say "  lock screen: $LOCKSHELL is not installed; stays Plasma's own"
    else
      FILEOPS+=(dropin-on)
    fi
  fi
  FILEOPS+=(dropin-forget)
  RESTORING+=(lockscreen)
}
# A user service's link comes back while it is still missing and the unit is still installed.
restore_link() { # PART
  local rel=$WANTS_REL/${UNIT[$1]}
  if rec_has "$1" link; then
    if [ -L "$CONFIG/$rel" ] || [ -e "$CONFIG/$rel" ]; then
      say "  $1: ${UNIT[$1]} already enabled again"
    elif [ ! -L "$GATE/saved/${UNIT[$1]}" ] && [ ! -e "$GATE/saved/${UNIT[$1]}" ]; then
      say "  $1: no saved link; ${UNIT[$1]} stays off (fusion-config.sh enables it)"
    elif [ ! -f "$CONFIG/systemd/user/${UNIT[$1]}" ]; then
      say "  $1: ${UNIT[$1]} is not installed any more; stays off"
    else
      FILEOPS+=("link-on:$1")
    fi
  fi
  FILEOPS+=("link-forget:$1")
  RESTORING+=("$1")
}
restore_gtkcss() {
  local r f rel parent rc
  for r in "${RECS[@]}"; do
    IFS=$'\t' read -r -a f <<<"$r"
    [ "${f[0]}" = gtkcss ] && [ "${f[2]}" = gtkcss ] || continue
    rel=${f[3]}
    parent=$CONFIG/${rel%/*}
    if { [ -e "$parent" ] || [ -L "$parent" ]; } && { [ ! -d "$parent" ] || [ ! -x "$parent" ]; }; then
      say "  error: could not access $parent; kept gtkcss record for retry"
      RETRY[gtkcss]=1
    elif [ ! -e "$CONFIG/$rel" ] && [ ! -L "$CONFIG/$rel" ]; then
      say "  gtkcss: $CONFIG/$rel is gone; left as it is"
    else
      gtkcss_match "$CONFIG/$rel" active
      rc=$?
      if [ "$rc" -eq 0 ]; then
        say "  gtkcss: $CONFIG/$rel already imports plasma-fusion.css"
      elif [ "$rc" -ge 2 ]; then
        say "  error: could not read $CONFIG/$rel; kept gtkcss record for retry"
        RETRY[gtkcss]=1
      else
        gtkcss_match "$CONFIG/$rel" held
        rc=$?
        if [ "$rc" -eq 0 ]; then
          FILEOPS+=("gtkcss-on:$rel")
        elif [ "$rc" -ge 2 ]; then
          say "  error: could not read $CONFIG/$rel; kept gtkcss record for retry"
          RETRY[gtkcss]=1
        else
          say "  gtkcss: $CONFIG/$rel changed since it was switched; left as it is"
        fi
      fi
    fi
  done
  RESTORING+=(gtkcss)
}
restore_shadowcsd() {
  local uid saved any=0 unreadable=0 enabled=0
  if eff plasmafusionrc Decoration ShadowCsd; then
    case ${REPLY,,} in
      true | yes | on | 1) enabled=1 ;;
    esac
  fi
  if [ "$enabled" != 1 ]; then
    say "  shadowcsd: ShadowCsd is not enabled in plasmafusionrc; leaving rules off"
    FILEOPS+=(shadowcsd-forget)
    RESTORING+=(shadowcsd)
    return 0
  fi
  for uid in "${SHADOW_CSD_UUIDS[@]}"; do
    rec_has_file shadowcsd shadowcsd "$uid" || continue
    saved=$GATE/saved/shadowcsd-$uid.ini
    if [ -f "$saved" ] && [ -r "$saved" ]; then
      any=1
    elif [ -e "$saved" ] || [ -L "$saved" ]; then
      unreadable=1
    fi
  done
  if [ "$unreadable" = 1 ]; then
    say "  error: saved shadow-only CSD rule block is unreadable; kept shadowcsd record for retry"
    RETRY[shadowcsd]=1
    RESTORING+=(shadowcsd)
    return 0
  fi
  if [ "$any" = 1 ]; then
    FILEOPS+=(shadowcsd-on)
  else
    say "  shadowcsd: no saved rule blocks; stays off"
  fi
  FILEOPS+=(shadowcsd-forget)
  RESTORING+=(shadowcsd)
}
restore_part() {
  local n=${#WRITES[@]} nops=${#FILEOPS[@]}
  case $1 in
    lockscreen) restore_lockscreen ;;
    decoration | style) restore_keys "$1" relaxed ;;
    shadowcsd) restore_shadowcsd ;;
    powerfx | pengarage) restore_link "$1" ;;
    gtkcss) restore_gtkcss ;;
    *) restore_keys "$1" ;;
  esac
  if [ ${#WRITES[@]} -gt "$n" ] ||
    { [[ $1 =~ ^(lockscreen|shadowcsd|powerfx|pengarage)$ ]] && [ ${#FILEOPS[@]} -gt $((nops + 1)) ]; } ||
    { [ "$1" = gtkcss ] && [ ${#FILEOPS[@]} -gt "$nops" ]; }; then
    DID+=("$1 back on")
  elif { [ "$1" = gtkcss ] || [ "$1" = shadowcsd ]; } && [ "${RETRY[$1]-}" = 1 ]; then
    DID+=("$1 kept for retry")
  else
    DID+=("$1 record cleared")
  fi
}

save_aside() { # ACTIVE SAVED
  local file=$1 saved=$2 tmp
  [ -e "$file" ] || [ -L "$file" ] || return 0
  # A FIFO can block both cmp and cp waiting for a writer.
  [ -f "$file" ] || return 1
  if [ "$DRY" = 1 ]; then
    say "  would move $file to $saved"
    return 0
  fi
  # Keep the first original for restore. A different override put back during the
  # hold must also come out of service, but its edits must survive recovery.
  if [ -f "$saved" ] && ! cmp -s "$file" "$saved"; then
    keep_override "$file" "$saved.reintroduced"
    return
  elif [ ! -f "$saved" ]; then
    mkdir -p "${saved%/*}" && tmp=$(mktemp "$saved.XXXXXXXX") || return 1
    cp -pT "$file" "$tmp" && mv -nT "$tmp" "$saved" && [ ! -e "$tmp" ] ||
      { rm -f "$tmp"; return 1; }
  fi
  rm -f "$file" || return 1
  rmdir "${file%/*}" 2>/dev/null
  say "  moved $file aside"
}
reload_pending() { [ -f "$RELOAD" ] && [ ! -L "$RELOAD" ]; }
prepare_reload() {
  # Startplasma reloads at login. Deploy needs a durable request before replacing
  # the unit: after a partial restore the next run skips an already present file.
  [ "$MODE" = deploy ] || return 0
  if [ ! -e "$RELOAD" ] && [ ! -L "$RELOAD" ]; then
    touch "$RELOAD" || return 1
  fi
  reload_pending && return 0
  echo "  login check: cannot record the user manager reload in $RELOAD" >&2
  return 1
}
do_fileops() {
  local op p lnk saved rel
  for op in "${FILEOPS[@]}"; do
    case $op in
      dropin-off)
        if ! save_aside "$DROPIN" "$SAVED_DROPIN"; then
          say "  error: could not move $DROPIN aside"
          RETRY[lockscreen]=1
        fi
        if ! save_aside "$DBSVC" "$SAVED_DBSVC"; then
          say "  error: could not move $DBSVC aside"
          RETRY[lockscreen]=1
        fi
        ;;
      dropin-on)
        if [ "$DRY" = 1 ]; then say "  would put $DROPIN back"; continue; fi
        if [ -f "$SAVED_DROPIN" ] && [ ! -f "$DROPIN" ]; then
          if [ ! -e "$DROPIN" ] && [ ! -L "$DROPIN" ] && prepare_reload &&
            mkdir -p "$DROPIN_DIR" && cp -pT "$SAVED_DROPIN" "$DROPIN.tmp" &&
            mv -fT "$DROPIN.tmp" "$DROPIN"; then
            say "  put $DROPIN back"
          else
            say "  error: could not put $DROPIN back (kept $SAVED_DROPIN)"
            RETRY[lockscreen]=1
          fi
        fi
        if [ -e "$SAVED_DBSVC" ] && [ ! -f "$DBSVC" ]; then
          if [ -f "$SAVED_DBSVC" ] && [ ! -e "$DBSVC" ] && [ ! -L "$DBSVC" ] &&
            mkdir -p "$DBSVC_DIR" && cp -pT "$SAVED_DBSVC" "$DBSVC.tmp" &&
            mv -fT "$DBSVC.tmp" "$DBSVC"; then
            say "  put $DBSVC back"
          else
            say "  error: could not put $DBSVC back (kept $SAVED_DBSVC)"
            RETRY[lockscreen]=1
          fi
        fi
        ;;
      dropin-forget)
        if [ "$DRY" != 1 ] && [ "${RETRY[lockscreen]:-0}" != 1 ]; then
          for saved in "$SAVED_DROPIN" "$SAVED_DBSVC"; do
            [ ! -e "$saved" ] || rm -f "$saved" || say "  error: could not remove $saved"
          done
        fi
        ;;
      link-off:* | link-on:* | link-forget:*)
        p=${op#*:} lnk=$CONFIG/$WANTS_REL/${UNIT[${op#*:}]} saved=$GATE/saved/${UNIT[${op#*:}]}
        case $op in
          link-off:*)
            [ -L "$lnk" ] || [ -e "$lnk" ] || continue
            if [ "$DRY" = 1 ]; then say "  would move $lnk to $saved"; continue; fi
            if mkdir -p "$GATE/saved" && mv -fT "$lnk" "$saved"; then
              rmdir "${lnk%/*}" 2>/dev/null
              say "  moved $lnk aside"
            else
              say "  error: could not move $lnk aside"
              RETRY[$p]=1
            fi
            ;;
          link-on:*)
            if [ "$DRY" = 1 ]; then say "  would put $lnk back"; continue; fi
            if prepare_reload && mkdir -p "${lnk%/*}" && mv -fT "$saved" "$lnk"; then
              say "  put $lnk back"
            else
              say "  error: could not put $lnk back (kept $saved)"
              RETRY[$p]=1
            fi
            ;;
          link-forget:*)
            [ "$DRY" = 1 ] || [ "${RETRY[$p]:-0}" = 1 ] || { [ ! -L "$saved" ] && [ ! -e "$saved" ]; } || rm -f "$saved"
            ;;
        esac
        ;;
      gtkcss-off:* | gtkcss-on:*)
        rel=${op#*:}
        case $op in
          gtkcss-off:*)
            if [ "$DRY" = 1 ]; then say "  would disable plasma-fusion.css import in $CONFIG/$rel"; continue; fi
            if gtkcss_edit "$CONFIG/$rel" off; then
              say "  disabled plasma-fusion.css import in $CONFIG/$rel"
            else
              say "  error: could not edit $CONFIG/$rel"
              RETRY[gtkcss]=1
            fi
            ;;
          gtkcss-on:*)
            if [ "$DRY" = 1 ]; then say "  would restore plasma-fusion.css import in $CONFIG/$rel"; continue; fi
            if gtkcss_edit "$CONFIG/$rel" on; then
              say "  restored plasma-fusion.css import in $CONFIG/$rel"
            else
              say "  error: could not restore $CONFIG/$rel"
              RETRY[gtkcss]=1
            fi
            ;;
        esac
        ;;
      shadowcsd-off)
        if [ "$DRY" = 1 ]; then say "  would strip managed shadow-only CSD rules from $CONFIG/kwinrulesrc"; continue; fi
        if shadowcsd_off_edit; then
          say "  stripped managed shadow-only CSD rules from $CONFIG/kwinrulesrc"
        else
          say "  error: could not strip managed shadow-only CSD rules from $CONFIG/kwinrulesrc"
          RETRY[shadowcsd]=1
        fi
        ;;
      shadowcsd-on)
        if [ "$DRY" = 1 ]; then say "  would restore saved shadow-only CSD rules into $CONFIG/kwinrulesrc"; continue; fi
        if [ "${RETRY[decoration]:-0}" = 1 ]; then
          say "  shadowcsd: decoration restore failed; keeping shadow-only CSD rules held for retry"
          RETRY[shadowcsd]=1
          continue
        fi
        if shadowcsd_on_edit; then
          say "  restored saved shadow-only CSD rules into $CONFIG/kwinrulesrc"
        else
          say "  error: could not restore saved shadow-only CSD rules into $CONFIG/kwinrulesrc"
          RETRY[shadowcsd]=1
        fi
        ;;
      shadowcsd-forget)
        if [ "$DRY" != 1 ] && [ "${RETRY[shadowcsd]:-0}" != 1 ]; then
          for rel in "${SHADOW_CSD_UUIDS[@]}"; do
            saved=$GATE/saved/shadowcsd-$rel.ini
            [ ! -e "$saved" ] || rm -f "$saved" || say "  error: could not remove $saved"
          done
        fi
        ;;
    esac
  done
}
do_writes() {
  local i f files=() ops what messages
  for ((i = 0; i + 3 < ${#WRITES[@]}; i += 4)); do
    case " ${files[*]} " in *" ${WRITES[i]} "*) ;; *) files+=("${WRITES[i]}") ;; esac
  done
  for f in "${files[@]}"; do
    ops=() messages=()
    for ((i = 0; i + 3 < ${#WRITES[@]}; i += 4)); do
      [ "${WRITES[i]}" = "$f" ] || continue
      ops+=("${WRITES[i + 1]}"$'\t'"${WRITES[i + 2]}"$'\t'"${WRITES[i + 3]}")
      if [ "${WRITES[i + 3]}" = - ]; then what="remove $f [${WRITES[i + 1]}] ${WRITES[i + 2]}"; else what="$f [${WRITES[i + 1]}] ${WRITES[i + 2]}${WRITES[i + 3]}"; fi
      [ "$DRY" = 1 ] && what="would write: $what"
      messages+=("  $what")
    done
    if [ "$DRY" = 0 ] && ! ini_edit "$f" "${ops[@]}"; then
      say "  error: could not write $CONFIG/$f"
      for i in "${!WRITE_OWNER[@]}"; do
        [ "${WRITES[i]}" != "$f" ] || RETRY[${WRITE_OWNER[i]}]=1
      done
    else
      LOG_LINES+=("${messages[@]}")
    fi
  done
}

# A run can hold one part and restore another. Save new holds before touching any keys and
# keep the originals through the write, so an interrupted or failed restore can be retried.
apply_changes() {
  local p rc=0 status_error=''
  save_recs || { SUMMARY="could not save $GATE/off; no settings changed"; return 1; }
  do_writes
  do_fileops
  if [ "$VERIFY_NAVIGATION" = 1 ] && [ "$DRY" = 0 ]; then
    if [ "${RETRY[navigation]-}" = 1 ]; then
      NAV_UNWRITTEN=1
    elif load_ini navigation && [ "$NAV_STATE" = =false ]; then
      unset 'PENDING[navigation]'
    else
      RETRY[navigation]=1
      NAV_BLOCKED="could not verify that navigation is disabled"
    fi
  fi
  # Failed restores keep their holds; failed disables have only a saved original.
  for p in "${RESTORING[@]}"; do
    if [ "${RETRY[$p]-}" = 1 ]; then
      rc=1
      # The logout service can still be missing after the drop-in came back.
      if [ "$p" = lockscreen ] && [ -f "$DROPIN" ]; then PENDING[$p]=1; fi
      unset 'RETRY[$p]'
    else
      rec_drop "$p"
      unset 'PENDING[$p]'
    fi
  done
  for p in "${!RETRY[@]}"; do PENDING[$p]=1; done
  save_recs || { SUMMARY="could not update $GATE/off after changes"; return 1; }
  if ! write_status; then status_error="could not publish $GATE/status"; fi
  notify_holds "${1:-}"
  if [ "$rc" != 0 ] || [ ${#RETRY[@]} -gt 0 ] || [ -n "$status_error" ]; then
    SUMMARY=${status_error:-"could not apply all settings; kept failed changes for retry"}
    [ ${#PENDING[@]} -eq 0 ] || SUMMARY+="; pending: ${!PENDING[*]}"
    [ ${#HELD[@]} -eq 0 ] || SUMMARY+="; switched off: ${HELD[*]}"
    [ -z "$NAV_BLOCKED" ] || SUMMARY+="; $NAV_BLOCKED"
    return 1
  fi
  return 0
}

# ---------- versions ----------

declare -A TESTED=() CUR=()
TESTED_STATE=missing TESTED_LOCK='' TESTED_TOOL='' TESTED_UNTESTED='' TESTED_DB=rpm VERS_STATE='' VERS_FAKED=0 VERS_ASKED='' STAMP=''
KWIN_FUSION=0
load_tested() {
  local line fmt='' end='' p
  [ -f "$GATE/tested" ] || { TESTED_STATE=missing; return; }
  TESTED_STATE=corrupt
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in
      format=*) fmt=${line#format=} ;;
      db=*)
        case ${line#db=} in rpm | pacman | dpkg | nix) TESTED_DB=${line#db=} ;; *) return ;; esac ;;
      "pkg "*=*)
        p=${line#pkg }
        [[ ${p%%=*} =~ $NAME_RE ]] || return
        [ -z "${TESTED[${p%%=*}]+set}" ] || return
        TESTED[${p%%=*}]=${p#*=} ;;
      lockshell-hash=*) TESTED_LOCK=${line#lockshell-hash=} ;;
      tool="plasma-fusion update" | tool=/*) TESTED_TOOL=${line#tool=} ;;
      untested-series=*)
        [[ ${line#untested-series=} =~ ^[0-9]+\.[0-9]+$ ]] || return
        TESTED_UNTESTED=${line#untested-series=} ;;
      end=1) end=1 ;;
    esac
  done <"$GATE/tested"
  [ "$fmt" = "$FORMAT" ] && [ "$end" = 1 ] && [ ${#TESTED[@]} -gt 0 ] && [ -n "$TESTED_LOCK" ] && TESTED_STATE=ok
  # An earlier check on a system without rpm recorded every version as "no-rpm".
  for p in "${TESTED[@]}"; do [ "$p" != no-rpm ] || TESTED_STATE=nodb; done
}

use_db() { DB=$1; read -r -a PACKAGES <<<"${DB_PACKAGES[$1]}"; }
# db_tool DB: REPLY = the program that reads that database (return 1: not installed, or a pacman or
# dpkg database without packages, as Fedora's own pacman and dpkg packages leave it).
db_tool() {
  local pkgs
  case $1 in
    rpm) REPLY=${PF_GATE_RPM:-rpm} ;;
    pacman)
      pkgs=("$SYSROOT"/var/lib/pacman/local/*/)
      [ -d "${pkgs[0]-}" ] || return 1
      REPLY=pacman ;;
    dpkg)
      [ -s "$SYSROOT/var/lib/dpkg/status" ] || return 1
      REPLY=dpkg-query ;;
    nix)
      [ -e "$NIX_SW" ] || return 1
      REPLY=nix-store
      command -v "$REPLY" >/dev/null 2>&1 || REPLY=$NIX_SW/bin/nix-store ;;
  esac
  command -v "$REPLY" >/dev/null 2>&1
}
# db_stamp DB: REPLY = what every transaction of that database changes (empty: not cached).
db_stamp() {
  local f
  REPLY=
  case $1 in
    rpm)
      for f in "$SYSROOT"/usr/lib/sysimage/rpm/rpmdb.sqlite "$SYSROOT"/var/lib/rpm/rpmdb.sqlite "$SYSROOT"/var/lib/rpm/Packages; do
        if [ -e "$f" ]; then
          REPLY=$(stat -L -c '%i:%s:%Y' "$f" "$f-wal" 2>/dev/null)
          REPLY=${REPLY//$'\n'/,}
          return 0
        fi
      done ;;
    # One directory per installed package, replaced when it is upgraded or reinstalled.
    pacman) f=$SYSROOT/var/lib/pacman/local; [ -d "$f" ] && REPLY=$(stat -L -c '%i:%s:%Y' "$f" 2>/dev/null) ;;
    # Written anew and renamed over by every dpkg run.
    dpkg) f=$SYSROOT/var/lib/dpkg/status; [ -f "$f" ] && REPLY=$(stat -L -c '%i:%s:%Y' "$f" 2>/dev/null) ;;
    # The system profile's package set: a new store path whenever a switch changes a package.
    nix) REPLY=$(readlink "$NIX_SW" 2>/dev/null) ;;
  esac
  return 0
}
# REPLY = the cache's key besides the stamp: the package names and how they were asked.
cache_list() {
  if [ "$DB" = rpm ]; then REPLY="${PACKAGES[*]} $QUERY_FORMAT"; else REPLY="${PACKAGES[*]} $DB"; fi
  case $DB in
    # Older caches missed the provider, then did not keep whether it is kwin-fusion.
    pacman) REPLY+=" kwin-fusion provider" ;;
    dpkg | nix) REPLY+=" complete-scan" ;; # Older caches could hold partial results.
  esac
}
read_cache() {
  local line stamp='' list='' end='' db=rpm p provider=''
  [ -f "$GATE/cache" ] || return 1
  declare -A got=()
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in
      db=*) db=${line#db=} ;;
      stamp=*) stamp=${line#stamp=} ;;
      list=*) list=${line#list=} ;;
      provider=*) provider=${line#provider=} ;;
      "pkg "*=*)
        p=${line#pkg }
        [[ ${p%%=*} =~ $NAME_RE ]] && [ -z "${got[${p%%=*}]+set}" ] || return 1
        got[${p%%=*}]=${p#*=} ;;
      end=1) end=1 ;;
    esac
  done <"$GATE/cache"
  case $db in rpm | pacman | dpkg | nix) ;; *) return 1 ;; esac
  use_db "$db"
  db_stamp "$db"
  [ -n "$REPLY" ] && [ "$stamp" = "$REPLY" ] && [ "$end" = 1 ] || return 1
  cache_list
  [ "$list" = "$REPLY" ] || return 1
  for p in "${PACKAGES[@]}"; do [ -n "${got[$p]-}" ] || return 1; CUR[$p]=${got[$p]}; done
  STAMP=$stamp
  KWIN_FUSION=0
  if [ "$provider" = kwin-fusion ]; then KWIN_FUSION=1; fi
  return 0
}
# CUR from the first package database that knows one of its packages: VERS_STATE ok, with DB,
# PACKAGES and STAMP that database's. A timeout or forced kill ends the search; a tool that
# cannot run (timeout's 125-127) or crashes is passed over. VERS_ASKED
# names the databases asked ("rpm", "rpm and pacman"; empty: none is installed or has packages).
# KWIN_FUSION 1: pacman's kwin is kwin-fusion, the full profile's KWin on Arch.
query_versions() {
  local db prog out rc line n v p vs sorted fusion asked=()
  local fork='^([0-9]+(\.[0-9]+){2,3})\.pf[1-9][0-9]*-([1-9][0-9]*)$'
  declare -A got=()
  VERS_STATE=unknown VERS_ASKED='' STAMP='' KWIN_FUSION=0
  for db in "${DBS[@]}"; do
    db_tool "$db" || continue
    prog=$REPLY
    use_db "$db"
    asked+=("${DB_NAME[$db]}")
    printf -v VERS_ASKED '%s, ' "${asked[@]}"
    VERS_ASKED=${VERS_ASKED%, }
    [ ${#asked[@]} -lt 2 ] || VERS_ASKED="${VERS_ASKED%, *} and ${asked[-1]}"
    # Taken before the query: a transaction during it makes the cache stale, never wrong.
    db_stamp "$db"
    STAMP=$REPLY
    case $db in
      rpm) out=$(package_probe "$prog" -q --qf "$QUERY_FORMAT" "${PACKAGES[@]}" 2>/dev/null) ;;
      pacman) out=$(package_probe "$prog" -Q "${PACKAGES[@]}" 2>/dev/null) ;;
      dpkg) out=$(package_probe "$prog" -W -f "$DPKG_FORMAT" 2>/dev/null) ;;
      nix) out=$(package_probe "$prog" --query --requisites "$NIX_SW" 2>/dev/null) ;;
    esac
    rc=$?
    case $rc in 124 | 137) return 1 ;; esac
    [ "$rc" -lt 125 ] || continue
    # rpm and pacman query named packages and report missing ones with a nonzero exit.
    # A failed whole-database scan might have omitted another installed KWin version.
    case $db in dpkg | nix) [ "$rc" = 0 ] || return 1 ;; esac
    got=() fusion=0
    while IFS= read -r line; do
      case $db in
        rpm) [[ $line == *=* ]] || continue; n=${line%%=*} v=${line#*=} ;;
        # name epoch:version-pkgrel
        pacman)
          [[ $line == *" "* ]] || continue
          n=${line%% *} v=${line#* }
          if [ "$n" = kwin-fusion ]; then
            # Only the full repository's provider has a fork suffix and set pkgrel (stamp.sh).
            n=kwin
            if [[ $v =~ $fork ]] && [ "${BASH_REMATCH[3]}" -ge 101 ] 2>/dev/null; then
              v=${BASH_REMATCH[1]} fusion=1
            else
              v=unknown
            fi
          else
            v=${v#*:}; v=${v%-*}
          fi ;;
        # status source=epoch:version-revision; a removed package can keep its configuration files
        dpkg)
          case $line in "not-installed "* | "config-files "* | "half-installed "*) continue ;; esac
          line=${line#* }
          [[ $line == *=* ]] || continue
          n=${line%%=*} v=${line#*=}; v=${v#*:}; [[ $v != *-* ]] || v=${v%-*} ;;
        # /nix/store/HASH-name-version[-output]: the name ends before the first "-digit". Plasma 6
        # runs on Qt 6; the closure also holds Qt 5 (Plasma's Qt 5 integration), which is left out.
        nix)
          line=${line##*/}; line=${line#*-}
          n=${line%%-[0-9]*}
          [ "$n" != "$line" ] || continue
          v=${line#"$n"-}; v=${v%%-*}
          case $n in qtbase | qtdeclarative) [[ $v == 6.* ]] || continue ;; esac ;;
      esac
      [[ $n =~ $NAME_RE ]] && [[ " ${PACKAGES[*]} " == *" $n "* ]] || continue
      if [ -z "${got[$n]-}" ]; then got[$n]=$v; elif [[ ,${got[$n]}, != *",$v,"* ]]; then got[$n]+=",$v"; fi
    done <<<"$out"
    # A database that knows none of them belongs to another package manager: ask the next.
    [ ${#got[@]} -gt 0 ] || continue
    for p in "${PACKAGES[@]}"; do
      v=${got[$p]:-absent}
      # Several versions (Debian binaries of one source at different versions): in version order,
      # so the order the database lists them in does not count.
      if [[ $v == *,* ]]; then
        IFS=, read -r -a vs <<<"$v"
        sorted=$(printf '%s\n' "${vs[@]}" | LC_ALL=C sort -V) && [ -n "$sorted" ] && v=${sorted//$'\n'/,}
      fi
      CUR[$p]=$v
    done
    VERS_STATE=ok KWIN_FUSION=$fusion
    return 0
  done
  return 1
}
current_versions() {
  local kv p
  [ -n "$VERS_STATE" ] && return 0
  if [ "$MODE" != deploy ] && read_cache; then
    VERS_STATE=ok
  elif query_versions && [ -n "$STAMP" ] && [ "$DRY" = 0 ]; then
    cache_list
    [ -d "$GATE" ] || mkdir -p "$GATE" 2>/dev/null
    { printf 'format=%s\n' "$FORMAT"
      [ "$DB" = rpm ] || printf 'db=%s\n' "$DB"
      printf 'stamp=%s\nlist=%s\n' "$STAMP" "$REPLY"
      [ "$KWIN_FUSION" = 0 ] || printf 'provider=kwin-fusion\n'
      for p in "${PACKAGES[@]}"; do printf 'pkg %s=%s\n' "$p" "${CUR[$p]}"; done
      printf 'end=1\n'; } >"$GATE/cache.tmp" 2>/dev/null && mv -f "$GATE/cache.tmp" "$GATE/cache"
  fi
  for kv in ${PF_GATE_FAKE_VERSIONS:-}; do
    [[ $kv == *=* && ${kv%%=*} =~ $NAME_RE ]] || continue
    CUR[${kv%%=*}]=${kv#*=}
    VERS_FAKED=1
  done
}
# REPLY = why the installed versions are unknown.
vers_why() {
  if [ -n "$VERS_ASKED" ]; then REPLY="$VERS_ASKED could not report the installed versions"
  else REPLY="no package database (rpm, pacman, dpkg or Nix) was found"; fi
}

# UPDATE_OK: installed versions equal the tested ones; LOCK_OK: also the lock-screen files.
# WHY: every reason (log); DIFFS: version changes, RECORD: why the record cannot be used, LOCKWHY:
# the lock-screen files (notification).
UPDATE_OK='' LOCK_OK='' WHY=() DIFFS=() RECORD='' LOCKWHY='' LOCK_HASH='' UNTESTED=''
check_versions() {
  local p
  [ -n "$UPDATE_OK" ] && return 0
  UPDATE_OK=1
  load_tested
  current_versions
  case $TESTED_STATE in
    missing) UPDATE_OK=0; RECORD="there is no record of it" ;;
    corrupt) UPDATE_OK=0; RECORD="its record is unreadable" ;;
    nodb) UPDATE_OK=0; RECORD="it was recorded without a package database" ;;
  esac
  if [ "$VERS_STATE" != ok ]; then
    UPDATE_OK=0
    vers_why
    RECORD="${RECORD:+$RECORD; }$REPLY"
  elif [ "$TESTED_STATE" = ok ] && [ "$TESTED_DB" != "$DB" ]; then
    UPDATE_OK=0
    RECORD="it was recorded with ${DB_NAME[$TESTED_DB]}, the versions now come from ${DB_NAME[$DB]}"
  elif [ "$TESTED_STATE" = ok ] && [ -n "$TESTED_UNTESTED" ]; then
    UPDATE_OK=0
    UNTESTED=$TESTED_UNTESTED
    WHY+=("Plasma $UNTESTED is not among the series this Plasma Fusion version was tested with")
  elif [ "$TESTED_STATE" = ok ]; then
    for p in "${PACKAGES[@]}"; do
      [ "${TESTED[$p]-}" = "${CUR[$p]}" ] && continue
      UPDATE_OK=0
      DIFFS+=("$p ${TESTED[$p]:-?} → ${CUR[$p]}")
    done
  fi
  [ -z "$RECORD" ] || WHY+=("tested versions unknown: $RECORD")
  WHY+=("${DIFFS[@]}")
}
check_lock() {
  [ -n "$LOCK_OK" ] && return 0
  check_versions
  LOCK_OK=$UPDATE_OK
  if lockshell_dir; then
    lockshell_hash "$REPLY"
    LOCK_HASH=$REPLY
    if [ "$TESTED_STATE" = ok ] && [ "$TESTED_LOCK" != "$LOCK_HASH" ]; then
      LOCK_OK=0
      LOCKWHY="the lock-screen files changed since they were checked"
    fi
  else
    LOCK_HASH=absent
    LOCK_OK=0
    LOCKWHY="the lock-screen package $LOCKSHELL is not installed"
  fi
  [ -z "$LOCKWHY" ] || WHY+=("$LOCKWHY")
}

# ---------- notification ----------

# REPLY = WORDS joined as "a", "a and b", "a, b and c".
join_and() {
  REPLY=${*: -1}
  [ $# -lt 2 ] && return 0
  printf -v REPLY '%s, ' "${@:1:$#-1}"
  REPLY="${REPLY%, } and ${*: -1}"
}
# REPLY = what brings back a style built for another Qt or KDE Frameworks. An untested Plasma series
# holds the style after any build for the installed Qt, so it waits for the same update as the other
# parts. KDE Frameworks of the style's major version but older than its build come back with a KDE
# Frameworks update (kf_at_least: a later release runs the build). A rebuild cannot port the style
# to another major version. For Qt the advice follows the package database. The AUR builds on this
# machine; as in the pacman hook, name the style's own package because an AUR helper may install
# only the split packages it is given. A pacman machine whose kwin is kwin-fusion runs the full
# profile, whose repository builds the parts: a system update brings the build. Copr rebuilds the
# packages after a Qt update
# (docs/parts/ci.md); no other channel promises a build, so the others say only what is needed. Two
# installed Qt versions at once (Debian binaries of one source mid-upgrade, or two in a Nix closure)
# never match one build, and no single version is the one to build for.
style_way() {
  local target="$STYLE_ABI_NAME $STYLE_ABI_LIVE" one='' v major=${STYLE_ABI_BUILT%%.*}
  local -a vs=()
  if [[ $STYLE_ABI_LIVE == *,* ]]; then
    target=it one="one $STYLE_ABI_NAME version is installed and "
  fi
  if [ -n "$UNTESTED" ]; then
    REPLY="a Plasma Fusion update that supports Plasma $UNTESTED"
  elif [ -z "$STYLE_ABI_LIVE" ]; then
    REPLY="the login check can verify a compatible $STYLE_ABI_NAME release"
  elif [ "$STYLE_ABI_NAME" = "KDE Frameworks" ]; then
    REPLY="KDE Frameworks $STYLE_ABI_BUILT or later is installed"
    # With two versions installed at once, a later one alone is not enough.
    [ -z "$one" ] || REPLY="every installed KDE Frameworks version is $STYLE_ABI_BUILT or later"
    IFS=, read -r -a vs <<<"$STYLE_ABI_LIVE"
    for v in "${vs[@]}"; do
      if ! [ "${v%%.*}" -eq "$major" ] 2>/dev/null; then
        REPLY="every installed KDE Frameworks version is $STYLE_ABI_BUILT or a later $major.x release"
        break
      fi
    done
  elif [ "$DB" = pacman ]; then
    # A Qt mismatch skips the KConfig probe and the range check on the recorded major.
    REPLY="a compatible KDE Frameworks"
    [ "$STYLE_KF_MAJOR" -ge 0 ] 2>/dev/null && REPLY+=" $STYLE_KF_MAJOR.x"
    REPLY+=" release with a plain version number is installed and ${one}"
    if [ "$KWIN_FUSION" = 1 ]; then
      # The full profile: its repository builds the parts, and its builds carry no rebuild hook.
      REPLY+="the full profile's repository has plasma-fusion-style built for $target"
      REPLY+=" (update with sudo pacman -Syu)"
    else
      REPLY+="plasma-fusion-style is rebuilt for $target"
      REPLY+=" (for example yay -S --rebuild plasma-fusion-style)"
    fi
  elif [ "$DB" = rpm ] && [ -z "$one" ]; then
    REPLY="a Plasma Fusion update built for $target"
  else
    REPLY="${one}Plasma Fusion is built for $target"
  fi
}
# REPLY = what brings back a compiled decoration built for another KDecoration or Qt.
# An untested Plasma series holds it until an update supports that series. On pacman, the AUR
# builds on this machine (name plasma-fusion-decoration, since an AUR helper may install only
# the split packages it is given); a full-profile machine (kwin-fusion with pkgrel >= 101) gets
# its build from the full profile's repository. Copr rebuilds after KDecoration/Qt updates; other
# channels say only what is needed. Two installed versions at once never match a single build.
deco_way() {
  local target one=''
  if [ "$DECO_ABI_NAME" = both ]; then
    target=$DECO_ABI_LIVE
  elif [[ $DECO_ABI_LIVE == *,* ]]; then
    target=it one="one $DECO_ABI_NAME version is installed and "
  else
    target="$DECO_ABI_NAME $DECO_ABI_LIVE"
  fi
  if [ -n "$UNTESTED" ]; then
    REPLY="a Plasma Fusion update that supports Plasma $UNTESTED"
  elif [ -z "$DECO_ABI_LIVE" ]; then
    REPLY="the login check can verify a compatible $DECO_ABI_NAME release"
  elif [ "$DB" = pacman ]; then
    if [ "$KWIN_FUSION" = 1 ]; then
      REPLY="${one}the full profile's repository has plasma-fusion-decoration built for $target"
      REPLY+=" (update with sudo pacman -Syu)"
    else
      REPLY="${one}plasma-fusion-decoration is rebuilt for $target"
      REPLY+=" (for example yay -S --rebuild plasma-fusion-decoration)"
    fi
  elif [ "$DB" = rpm ] && [ -z "$one" ]; then
    REPLY="a Plasma Fusion update built for $target"
  else
    REPLY="${one}Plasma Fusion is built for $target"
  fi
}
navigation_advice() {
  if [ -n "$UNTESTED" ]; then
    REPLY="Wait for a Plasma Fusion update that supports Plasma $UNTESTED"
  elif [ "$VERS_STATE" = ok ] && [[ ${CUR[kwin]-} =~ $KWIN_VERSION_RE ]]; then
    REPLY="Install or rebuild plasma-fusion-navigation for KWin ${CUR[kwin]}"
  else
    REPLY="Check the installed KWin packages and use a matching plasma-fusion-navigation build"
  fi
}
default_tool() {
  local d
  if [ "${PF_GATE_TOOL:-}" = "plasma-fusion update" ] ||
    [[ ${PF_GATE_TOOL:-} == /* && $PF_GATE_TOOL != *$'\n'* ]]; then
    REPLY=$PF_GATE_TOOL
    [[ $REPLY == "$HOME"/* ]] && REPLY="~${REPLY#"$HOME"}"
    return 0
  fi
  if [ -n "${PF_CLI_NAME:-}" ] || [ -f "$ROOT/setup-version" ]; then
    REPLY="plasma-fusion update"
    return 0
  fi
  for d in "${SYSTEM_DATA[@]}"; do
    [ -f "$d/plasma-fusion/version" ] && { REPLY="plasma-fusion update"; return 0; }
  done
  REPLY="tools/device/fusion-config.sh"
}

queue_notification() {
  local body='' what=() d j how deco=0 deco_fb='' style=0 live=() navigation=0 has_action=0
  for d in "${UPD_OFF[@]}"; do
    case $d in
      lockscreen) what+=("Plasma's own lock screen") ;;
      # Recording the new versions cannot fix a decoration ABI mismatch. Give it its own advice.
      decoration)
        deco_fallback_label
        deco_fb=$REPLY
        if [ "$DECO_OK" = 0 ] && [ -n "$DECO_ABI_BUILT" ]; then
          deco=1
        else
          what+=("$deco_fb")
        fi ;;
      # Recording the new versions cannot fix a style mismatch. Give it its own advice below.
      style)
        if [ "$STYLE_OK" = 0 ] && [ -n "$STYLE_ABI_BUILT" ]; then
          style=1
        else
          what+=("the Breeze widget style")
        fi ;;
      navigation)
        what+=("KWin's own edges instead of the tablet gestures")
        [ -z "$NAVIGATION_WHY" ] || navigation=1 ;;
      desktop) what+=("Folder View instead of the tablet home screen") ;;
    esac
  done
  [ ${#what[@]} -gt 0 ] || [ "$deco" = 1 ] || [ "$style" = 1 ] || return 1
  if [ ${#DIFFS[@]} -gt 0 ]; then
    printf -v j '%s, ' "${DIFFS[@]}"
    body="Plasma changed since Plasma Fusion was checked: ${j%, }. "
  fi
  [ -z "$RECORD" ] || body+="Plasma Fusion cannot tell which Plasma it was checked with ($RECORD). "
  [ -z "$UNTESTED" ] || body+="This Plasma Fusion version was not tested with Plasma $UNTESTED. "
  [ -z "$LOCKWHY" ] || body+="${LOCKWHY^}. "
  [ "$navigation" = 0 ] || body+="$NAVIGATION_WHY. "
  if [ "$deco" = 1 ] && [ -z "$DECO_ABI_LIVE" ]; then
    body+="For the window decoration, the login check accepts only plain release numbers for "
    body+="$DECO_ABI_NAME. "
  elif [ "$deco" = 1 ] && [ "$DECO_ABI_NAME" = both ]; then
    body+="The Plasma Fusion window decoration was built for $DECO_ABI_BUILT, and "
    body+="$DECO_ABI_LIVE are installed. "
  elif [ "$deco" = 1 ]; then
    IFS=, read -r -a live <<<"$DECO_ABI_LIVE"
    join_and "${live[@]}"
    if [ ${#live[@]} -gt 1 ]; then
      j="$DECO_ABI_NAME $REPLY are installed at once"
    else
      j="$DECO_ABI_NAME $REPLY is installed"
    fi
    body+="The Plasma Fusion window decoration was built for $DECO_ABI_NAME $DECO_ABI_BUILT, and $j. "
  elif [ -n "$deco_fb" ] && [ "$DECO_OK" = 0 ] && [ -n "$DECO_ABI_WHY" ]; then
    body+="The Plasma Fusion window decoration could not be verified ($DECO_ABI_WHY). "
  fi
  if [ "$style" = 1 ] && [ "$STYLE_ABI_RANGE" = 1 ]; then
    body+="A KDE Frameworks version number is out of range. "
  elif [ "$style" = 1 ] && [ -z "$STYLE_ABI_LIVE" ]; then
    body+="For the widget style, the login check accepts only plain release numbers for "
    body+="$STYLE_ABI_NAME. "
  elif [ "$style" = 1 ]; then
    IFS=, read -r -a live <<<"$STYLE_ABI_LIVE"
    join_and "${live[@]}"
    if [ ${#live[@]} -gt 1 ]; then
      j="$STYLE_ABI_NAME $REPLY are installed at once"
    else
      j="$STYLE_ABI_NAME $REPLY is installed"
    fi
    body+="The Plasma Fusion widget style was built for $STYLE_ABI_NAME $STYLE_ABI_BUILT, and $j. "
  fi
  # The command that recorded the versions (in the record), if usable; else the packaged CLI or
  # the source-tree script.
  default_tool
  how=$REPLY
  if [ "$TESTED_TOOL" = "plasma-fusion update" ]; then
    how=$TESTED_TOOL
  elif [ -n "$TESTED_TOOL" ] && [ -f "$TESTED_TOOL" ]; then
    how=$TESTED_TOOL
  fi
  [[ $how == "$HOME"/* ]] && how="~${how#"$HOME"}"
  if [ ${#what[@]} -gt 0 ]; then
    join_and "${what[@]}"
    j=$REPLY
    if [ -n "$UNTESTED" ] && [ ${#DIFFS[@]} -eq 0 ] && [ -z "$RECORD" ] && [ -z "$LOCKWHY" ]; then
      body+="This session uses $j until a Plasma Fusion update that supports Plasma $UNTESTED."
    elif [ "$navigation" = 1 ]; then
      navigation_advice
      body+="This session uses $j. $REPLY."
    else
      body+="This session uses $j. To check and switch back, run $how."
    fi
    has_action=1
  fi
  if [ "$deco" = 1 ]; then
    deco_way
    if [ "$has_action" = 1 ]; then
      body+=" ${deco_fb^} stay until $REPLY."
    else
      body+="This session uses $deco_fb until $REPLY."
    fi
    has_action=1
  fi
  if [ "$style" = 1 ]; then
    style_way
    if [ "$has_action" = 1 ]; then
      body+=" The Breeze widget style stays until $REPLY."
    else
      body+="This session uses the Breeze widget style until $REPLY."
    fi
  fi
  # A matching build alone cannot clear the general version check.
  if { [ ${#what[@]} -eq 0 ] || [ "$navigation" = 1 ]; } &&
    { [ ${#DIFFS[@]} -gt 0 ] || [ -n "$RECORD" ] || [ -n "$LOCKWHY" ]; }; then
    body+=" To check, run $how."
  fi
  if [ "$DRY" = 1 ]; then say "  would queue a notification: $body"; return 0; fi
  [ -d "$GATE" ] || mkdir -p "$GATE" 2>/dev/null
  printf 'Safe mode after a Plasma change\n%s\n' "$body" >"$GATE/notify.tmp" &&
    mv -fT "$GATE/notify.tmp" "$GATE/notify" && say "  notification queued"
}

# ---------- modes ----------

FUSION=0 LNF=
UPD_OFF=()
read_theme() {
  local p
  FUSION=0
  eff kdeglobals KDE LookAndFeelPackage
  LNF=$REPLY
  case $LNF in "$DARK" | "$LIGHT") FUSION=1 ;; esac
  # With automatic light/dark switching (AutomaticLookAndFeel), startplasma picks the light or dark
  # theme only after this check runs (setupPlasmaEnvironment), so LookAndFeelPackage can still name
  # the other one: a Plasma Fusion theme among the two counts, and the parts stay on.
  if [ "$FUSION" = 0 ] && eff kdeglobals KDE AutomaticLookAndFeel && [ "$REPLY" = true ]; then
    for p in DefaultLightLookAndFeel DefaultDarkLookAndFeel; do
      eff kdeglobals KDE "$p" && case $REPLY in "$DARK" | "$LIGHT") FUSION=1 ;; esac
    done
  fi
}

hold_part() {
  unset 'PENDING[$1]'
  "off_$1" "$2"
}

evaluate() { # [protect]: only independent fallbacks, never a theme change or a restore
  local p need_upd need_theme missing risky=0 navigation=0 deploying=0 deco_will_be_on=0
  DECO_OK=1 DECO_HELD_NOW=0 DECO_RESTORED_OK=0
  DECO_ABI_WHY='' DECO_ABI_NAME='' DECO_ABI_BUILT='' DECO_ABI_LIVE='' DECO_FALLBACK=''
  STYLE_OK=1
  STYLE_ABI_WHY=''
  read_theme
  if [ "$NAV_UNWRITTEN" = 1 ] && [ -z "$NAV_POLICY" ] && ! part_on navigation; then
    # An opt-out after a failed disable belongs to the user, even on a stale build.
    if [ "${1:-}" != protect ]; then
      rec_drop navigation
      unset 'PENDING[navigation]'
    fi
  elif { part_on navigation || rec_has navigation; } && navigation_installed; then
    navigation=1 risky=1
  fi
  if [ "$MODE" = deploy ] && [ "${1:-}" != protect ]; then
    deploying=1 UPDATE_OK=1 LOCK_OK=1
    if [ "$VERS_STATE" != ok ] || [ -n "$UNTESTED" ]; then UPDATE_OK=0 LOCK_OK=0; fi
  else
    for p in lockscreen decoration shadowcsd style desktop; do part_on "$p" || rec_has "$p" && risky=1; done
    [ "$risky" = 1 ] && check_versions
    if [ "$MODE" = deploy ] && [ -n "$(untested_series)" ]; then UPDATE_OK=0; fi
    { [ -f "$DROPIN" ] || rec_has lockscreen; } && check_lock
  fi
  for p in "${PARTS[@]}"; do
    need_upd=0 need_theme=0
    case $p in
      lockscreen) [ "${LOCK_OK:-1}" = 1 ] || need_upd=1 ;;
      decoration | shadowcsd | style | navigation | desktop) [ "${UPDATE_OK:-1}" = 1 ] || need_upd=1 ;;
    esac
    # Count earlier holds under each part's own update rule, without probing inactive styles.
    if [ "${1:-}" = protect ] && [ "$p" != navigation ] && ! part_on "$p"; then
      if [ "$p" = decoration ]; then
        rec_has decoration || continue
      else
        [ "$need_upd" = 1 ] && rec_has "$p" || continue
      fi
    fi
    # A failed or untested deploy cannot lift update holds. Check the decoration, style and
    # navigation builds now, but keep the usual login timing for the other fallbacks.
    if [ "$deploying" = 1 ] && [ "$need_upd" = 1 ]; then
      case $p in lockscreen | desktop) continue ;; esac
    fi
    [ "$p" != decoration ] && [ "$p" != style ] && [ "$FUSION" = 0 ] && need_theme=1
    # The compiled decoration named (by the user or by the Global Theme's defaults) but not
    # installed: KWin would fall back to its built-in default, so the matching Aurorae theme is
    # chosen instead, without a notification. While the plugin is missing the record stays, and the
    # compiled title bars come back at the first login after it is installed again.
    # The same for the compiled widget style and the desktop package.
    missing=0
    if [ "$p" = decoration ] && [ "$need_upd" = 0 ] && { part_on decoration || rec_has decoration; }; then
      if ! cpp_deco_installed; then
        if part_on decoration; then
          missing=1
        elif rec_has decoration; then
          say "  decoration: $CPP_DECO is still not installed; the title bars stay Aurorae"
          continue
        fi
      elif ! decoration_abi_ok; then
        DECO_OK=0
        [ -z "$DECO_ABI_WHY" ] || WHY+=("$DECO_ABI_WHY")
        need_upd=1
        if [ "$MODE" = deploy ]; then
          if [ -n "$DECO_ABI_BUILT" ]; then
            deco_way
            say "  $DECO_ABI_WHY; stays off until $REPLY"
          elif [ -n "$DECO_ABI_WHY" ]; then
            say "  $DECO_ABI_WHY"
          fi
        fi
      fi
    elif [ "$p" = decoration ] && [ "$need_upd" = 1 ] && { part_on decoration || rec_has decoration; } &&
      cpp_deco_installed && ! decoration_abi_ok &&
      { [ -n "$DECO_ABI_BUILT" ] || [ "$MODE" = deploy ]; }; then
      # Held for the update anyway. A decoration built for another KDecoration or Qt stays off
      # after fusion-config.sh records the new versions, and the notification says so. Both
      # versions are already read, so this costs no package query at login.
      DECO_OK=0
      [ -z "$DECO_ABI_WHY" ] || WHY+=("$DECO_ABI_WHY")
      if [ "$MODE" = deploy ] && [ -n "$DECO_ABI_BUILT" ]; then
        deco_way
        say "  $DECO_ABI_WHY; stays off until $REPLY"
      fi
    elif [ "$p" = shadowcsd ] && [ "$need_upd" = 0 ] && [ "$need_theme" = 0 ] && { part_on shadowcsd || rec_has shadowcsd; }; then
      deco_will_be_on=0
      if ! deco_noplugin_on && { [ "$DECO_RESTORED_OK" = 1 ] || { [ "$DECO_HELD_NOW" = 0 ] && part_on decoration; }; }; then
        deco_will_be_on=1
      fi
      if ! shadowcsd_plasma_ok; then
        if part_on shadowcsd; then
          missing=1
        elif rec_has shadowcsd; then
          say "  shadowcsd: Plasma < 6.8; shadow-only CSD rules stay off"
          continue
        fi
      elif [ "$deco_will_be_on" = 0 ]; then
        if part_on shadowcsd; then
          missing=1
        elif rec_has shadowcsd; then
          say "  shadowcsd: $CPP_DECO is not active; shadow-only CSD rules stay off"
          continue
        fi
      fi
    elif [ "$p" = style ] && [ "$need_upd" = 0 ] && { part_on style || rec_has style; }; then
      if ! cpp_style_installed; then
        if part_on style; then
          missing=1
        elif rec_has style; then
          say "  style: $CPP_STYLE is still not installed; widget style stays $BREEZE_STYLE"
          continue
        fi
      elif ! style_abi_ok; then
        STYLE_OK=0
        [ -z "$STYLE_ABI_WHY" ] || WHY+=("$STYLE_ABI_WHY")
        need_upd=1
      fi
    elif [ "$p" = style ] && [ "$need_upd" = 1 ] && { part_on style || rec_has style; } &&
      cpp_style_installed && ! style_abi_ok qt &&
      { [ -n "$STYLE_ABI_BUILT" ] || [ "$MODE" = deploy ]; }; then
      # Held for the update anyway. A style built for another Qt than the installed one stays off
      # after fusion-config.sh records the new versions, and the notification says so. Qt only:
      # its version is already read, so this costs no package query at login.
      STYLE_OK=0
      WHY+=("$STYLE_ABI_WHY")
    elif [ "$p" = navigation ]; then
      [ "$navigation" = 1 ] || continue
      if ! navigation_abi_ok; then
        need_upd=1
        WHY+=("$NAVIGATION_WHY")
        if [ "$MODE" = deploy ]; then
          navigation_advice
          say "  $NAVIGATION_WHY. $REPLY."
        fi
      fi
      if [ -n "$NAV_POLICY" ]; then
        # No user override can disable the effect or restore a saved choice under this policy.
        if part_on navigation && { [ "$need_upd" = 1 ] || [ "$need_theme" = 1 ]; }; then
          NAV_BLOCKED="navigation is still enabled by immutable policy in $NAV_POLICY"
          RETRY[navigation]=1
        elif rec_has navigation; then
          PENDING[navigation]=1
        fi
        continue
      fi
      if [ "$need_upd" = 1 ] && rec_has navigation && ! part_on navigation; then
        # A previously blocked hold may now be effective without a new write.
        [ "$NAV_STATE" = =false ] || continue
        if [ "${1:-}" = protect ] || [ -n "${PENDING[navigation]-}" ]; then
          VERIFY_NAVIGATION=1
        fi
      fi
    elif [ "$p" = desktop ] && [ "$need_upd" = 0 ] && [ "$MODE" != deploy ] && ! desktop_installed; then
      if part_on desktop; then
        missing=1
      elif rec_has desktop; then
        say "  desktop: $DESKTOP is still not installed; the desktop stays Folder View"
        continue
      fi
    fi
    if [ "$missing" = 1 ]; then
      hold_part "$p" missing
    elif [ "$need_upd" = 1 ]; then
      if part_on "$p"; then
        hold_part "$p" update
        [ "$p" = shadowcsd ] || { { [ "$p" = decoration ] || [ "$p" = style ] || [ "$FUSION" = 1 ]; } && UPD_OFF+=("$p"); }
      elif rec_has "$p"; then
        # Held off from an earlier login: still worth one notification per change.
        [ "$p" = shadowcsd ] || { { [ "$p" = decoration ] || [ "$p" = style ] || [ "$FUSION" = 1 ]; } && UPD_OFF+=("$p"); }
        if [ "$p" = decoration ] && [ "$DECO_OK" = 0 ]; then
          deco_fallback_label
          say "  decoration: $CPP_DECO (${DECO_ABI_WHY:-ABI mismatch}); $REPLY stay"
        fi
        [ "$p" = style ] && [ "$STYLE_OK" = 0 ] && say "  style: $CPP_STYLE (${STYLE_ABI_WHY:-ABI mismatch}); widget style stays $BREEZE_STYLE"
      fi
    elif [ "${1:-}" = protect ]; then
      continue
    elif [ "$need_theme" = 1 ]; then
      [ "$MODE" = deploy ] && continue
      part_on "$p" || continue
      if rec_has "$p" && [ -z "${PENDING[$p]-}" ]; then
        rec_has "$p" kept || { rec_add "$p" theme kept - - - - - -; say "$p: turned on again under $LNF; left on"; }
      else
        hold_part "$p" theme
      fi
    elif rec_has "$p"; then
      restore_part "$p"
    fi
  done
}

finish_log() {
  local ts l ms size
  ms=$(((${EPOCHREALTIME/[.,]/} - T0) / 1000))
  [ "$MODE" = check ] && return 0
  printf -v ts '%(%Y-%m-%dT%H:%M:%S%z)T' -1
  [ -d "$ROOT" ] || mkdir -p "$ROOT" 2>/dev/null || return 0
  {
    printf '%s %s: %s (%s ms)\n' "$ts" "$MODE" "$SUMMARY" "$ms"
    for l in "${LOG_LINES[@]}"; do printf '%s   %s\n' "$ts" "$l"; done
  } >>"$LOG" 2>/dev/null
  # Keep it small; looking at the size on every twentieth run is enough.
  [ $((RANDOM % 20)) = 0 ] || return 0
  size=$(stat -c %s "$LOG" 2>/dev/null)
  if [ "${size:-0}" -gt 262144 ]; then
    tail -n 2000 "$LOG" >"$LOG.tmp" 2>/dev/null && mv -f "$LOG.tmp" "$LOG"
  fi
}

versions_ok() {
  [ "${UPDATE_OK:-1}" = 1 ] && [ "${LOCK_OK:-1}" = 1 ] &&
    [ "${DECO_OK:-1}" = 1 ] && [ "${STYLE_OK:-1}" = 1 ] && [ -z "$NAVIGATION_WHY" ]
}

# ~/.local/state/plasma-fusion/gate/status for other parts (the settings module): which parts are
# held off and whether the installed Plasma is the tested one. Written only when it changes.
write_status() {
  local s p pending=() vers=tested old='' tmp
  HELD=()
  [ "$DRY" = 0 ] || return 0
  for p in "${PARTS[@]}"; do
    if [ "${PENDING[$p]-}" = 1 ]; then pending+=("$p")
    elif rec_has "$p"; then HELD+=("$p")
    fi
  done
  versions_ok || vers=changed
  printf -v s 'format=%s\nlookandfeel=%s\nversions=%s\nheld=%s\n' \
    "$FORMAT" "$LNF" "$vers" "${HELD[*]}"
  [ ${#pending[@]} -eq 0 ] || s+="pending=${pending[*]}"$'\n'
  if [ -f "$GATE/status" ]; then
    IFS= read -r -d '' old <"$GATE/status"
  elif [ ${#HELD[@]} -eq 0 ] && [ ${#pending[@]} -eq 0 ] && [ "$vers" = tested ]; then
    return 0
  fi
  [ "$old" = "$s" ] && return 0
  [ -d "$GATE" ] || mkdir -p "$GATE" 2>/dev/null
  tmp=$(mktemp "$GATE/status.XXXXXXXX") || return 1
  printf '%s' "$s" >"$tmp" && mv -fT "$tmp" "$GATE/status" && return 0
  rm -f "$tmp"
  return 1
}

# A Plasma Fusion package update whose settings this account has not applied yet: fusion-config.sh
# records the version it applied ($ROOT/setup-version), packages ship plasma-fusion/version in a
# system data directory. One notification per version, only while nothing else is queued.
update_notice() {
  local d pkg='' setup='' told=''
  [ -f "$ROOT/setup-version" ] || return 0
  IFS= read -r setup <"$ROOT/setup-version" || true
  IFS=: read -r -a dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for d in "${dirs[@]}"; do
    [ -f "$d/plasma-fusion/version" ] && { IFS= read -r pkg <"$d/plasma-fusion/version" || true; break; }
  done
  [[ $pkg =~ ^[0-9][0-9A-Za-z.~^+]*$ ]] && [ -n "$setup" ] && [ "$pkg" != "$setup" ] || return 0
  [ -f "$GATE/update-notified" ] && IFS= read -r told <"$GATE/update-notified"
  [ "$told" != "$pkg" ] && [ ! -e "$GATE/notify" ] || return 0
  say "update notice: package $pkg, settings of $setup"
  [ "$DRY" = 0 ] || return 0
  [ -d "$GATE" ] || mkdir -p "$GATE" 2>/dev/null
  printf 'Plasma Fusion %s is installed\nRun plasma-fusion update in a terminal to apply its settings (your own choices are kept).\n' "$pkg" \
    >"$GATE/notify.tmp" && mv -f "$GATE/notify.tmp" "$GATE/notify" && printf '%s\n' "$pkg" >"$GATE/update-notified"
}

notify_holds() {
  local fp old='' p title verified=()
  [ -f "$GATE/notified" ] && IFS= read -r old <"$GATE/notified"
  # A policy change or failed reapply can invalidate advice still waiting for delivery.
  if [ "$DRY" = 0 ] && [ ${#PENDING[@]} -gt 0 ] && [ -f "$GATE/notify" ] &&
    IFS= read -r title <"$GATE/notify" && [ "$title" = 'Safe mode after a Plasma change' ]; then
    for p in "${!PENDING[@]}"; do
      [[ " ${old##*|} " == *" $p "* ]] || continue
      rm -f "$GATE/notify" "$GATE/notified"
      old=''
      break
    done
  fi
  [ "$MODE" != deploy ] || return 0
  for p in "${UPD_OFF[@]}"; do
    [ -n "${PENDING[$p]-}" ] || verified+=("$p")
  done
  UPD_OFF=("${verified[@]}")
  if versions_ok; then
    [ "$1" != protect ] || return 0
    if [ "$DRY" = 0 ] && { [ -e "$GATE/notified" ] || [ -e "$GATE/notify" ]; }; then
      rm -f "$GATE/notified" "$GATE/notify"
    fi
  elif [ ${#UPD_OFF[@]} -gt 0 ]; then
    # One notification per change: the same versions and parts are not reported twice.
    fp="${WHY[*]}|$LOCK_HASH|${UPD_OFF[*]}"
    if [ "$old" != "$fp" ] && queue_notification && [ "$DRY" = 0 ]; then
      printf '%s\n' "$fp" >"$GATE/notified"
    fi
  fi
}

run_check() {
  load_settings || { [ "$DRY" = 0 ] || echo "$SUMMARY" >&2; return 1; }
  evaluate
  apply_changes || { [ "$DRY" = 0 ] || echo "$SUMMARY" >&2; return 1; }
  update_notice
  local vers=not-needed lock='' j
  [ -z "$UPDATE_OK" ] || { [ "$UPDATE_OK" = 1 ] && vers=tested || vers=changed; }
  [ "${DECO_OK:-1}" = 1 ] && [ "${STYLE_OK:-1}" = 1 ] && [ -z "$NAVIGATION_WHY" ] || vers=changed
  [ -z "$LOCK_OK" ] || { [ "$LOCK_OK" = 1 ] && lock=" lock=tested" || lock=" lock=changed"; }
  [ "$VERS_FAKED" = 0 ] || vers+=" (fake versions)"
  if [ ${#DID[@]} -gt 0 ]; then
    printf -v j '%s; ' "${DID[@]}"
    [ "$DRY" = 1 ] && j="would change: $j"
    SUMMARY="theme=${LNF:-<default>} versions=$vers$lock; ${j%; }"
  else
    SUMMARY="theme=${LNF:-<default>} versions=$vers$lock; no change"
  fi
  [ ${#WHY[@]} -eq 0 ] || { printf -v j '%s; ' "${WHY[@]}"; say "why: ${j%; }"; }
  if [ "$MODE" = check ]; then
    printf '%s\n' "$SUMMARY"
    printf '%s\n' "${LOG_LINES[@]}"
  fi
}

# The Plasma series of a KWin version: 6.7.5 is 6.7; a beta (6.7.80, 6.7.90) belongs to 6.8.
plasma_series() {
  local v=$1 major minor patch
  [[ $v =~ ^([0-9]+)\.([0-9]+)(\.([0-9]+))? ]] || { REPLY=; return 1; }
  major=${BASH_REMATCH[1]} minor=${BASH_REMATCH[2]} patch=${BASH_REMATCH[4]:-0}
  [ "$((10#$patch))" -lt 80 ] || minor=$((10#$minor + 1))
  REPLY=$major.$((10#$minor))
}

# untested_series: prints the installed Plasma series when PF_GATE_TESTED lists others only.
untested_series() {
  local s line found=0 listed=0
  [ -n "${PF_GATE_TESTED:-}" ] && [ -r "$PF_GATE_TESTED" ] || return 0
  plasma_series "${CUR[kwin]-}" || return 0
  s=$REPLY
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%%#*}
    line=${line//[[:space:]]/}
    [ -n "$line" ] || continue
    listed=1
    [ "$line" = "$s" ] && found=1
  done <"$PF_GATE_TESTED"
  [ "$listed" = 0 ] || [ "$found" = 1 ] || echo "$s"
}

run_deploy() {
  local p rc=0 lock=absent untested='' applied=1
  VERS_STATE=
  current_versions
  [ "$VERS_FAKED" = 0 ] || say "note: PF_GATE_FAKE_VERSIONS is set; recording the fake versions"
  if [ "$VERS_STATE" != ok ]; then
    if [ -n "$VERS_ASKED" ]; then
      echo "  login check: could not read the installed versions with $VERS_ASKED; the tested record stays as it was" >&2
    else
      vers_why
      echo "  login check: could not read the installed versions: $REPLY; the tested record stays as it was" >&2
    fi
    rc=1
  fi
  if lockshell_dir; then lockshell_hash "$REPLY"; lock=$REPLY; fi
  load_settings || { echo "  login check: $SUMMARY" >&2; return 1; }
  [ "$rc" != 0 ] || untested=$(untested_series)
  if [ -n "$untested" ]; then
    echo "  login check: Plasma $untested is newer than this Plasma Fusion version was tested with ($(grep -v '^[[:space:]]*#' "$PF_GATE_TESTED" | tr -s '[:space:]' ' ' | sed 's/^ //;s/ $//')); the parts that depend on Plasma internals stay off until a Plasma Fusion update" >&2
  fi
  if [ "$rc" = 0 ]; then
    if [ "$DRY" = 1 ]; then
      echo "  login check: would record as tested: $(for p in "${PACKAGES[@]}"; do printf '%s %s, ' "$p" "${CUR[$p]}"; done)lock screen files ${lock:0:12}"
    else
      mkdir -p "$GATE" || return 1
      { printf 'format=%s\n' "$FORMAT"
        printf 'created=%(%Y-%m-%dT%H:%M:%S%z)T\n' -1
        [ "$DB" = rpm ] || printf 'db=%s\n' "$DB"
        for p in "${PACKAGES[@]}"; do printf 'pkg %s=%s\n' "$p" "${CUR[$p]}"; done
        printf 'lockshell-hash=%s\n' "$lock"
        [ -z "$untested" ] || printf 'untested-series=%s\n' "$untested"
        # Named in the notification as the way back (fusion-config.sh passes its own path, or
        # "plasma-fusion update" when run from an installed package).
        if [ "${PF_GATE_TOOL:-}" = "plasma-fusion update" ] ||
          [[ ${PF_GATE_TOOL:-} == /* && $PF_GATE_TOOL != *$'\n'* ]]; then
          printf 'tool=%s\n' "$PF_GATE_TOOL"
        fi
        printf 'end=1\n'; } >"$GATE/tested.tmp" && mv -fT "$GATE/tested.tmp" "$GATE/tested" ||
        { echo "  login check: could not write $GATE/tested" >&2; return 1; }
      if [ -n "$untested" ]; then
        echo "  login check: recorded the installed versions as untested (Plasma $untested): $(for p in "${PACKAGES[@]}"; do printf '%s %s, ' "$p" "${CUR[$p]}"; done)lock screen files ${lock:0:12}"
      else
        echo "  login check: recorded as tested: $(for p in "${PACKAGES[@]}"; do printf '%s %s, ' "$p" "${CUR[$p]}"; done)lock screen files ${lock:0:12}"
      fi
    fi
  fi
  UNTESTED=$untested
  evaluate
  apply_changes || applied=0
  # A restored unit needs a reload now, even if another file still needs a retry.
  if [ "$DRY" = 0 ] && reload_pending; then
    if systemctl --user daemon-reload >/dev/null 2>&1; then
      rm -f "$RELOAD" || rc=1
    else
      echo "  login check: user manager reload failed; retry deploy" >&2
      rc=1
    fi
  fi
  if [ "$applied" != 1 ]; then
    echo "  login check: $SUMMARY" >&2
    [ "$DRY" = 1 ] || finish_log
    return 1
  fi
  if [ "$DRY" = 0 ]; then
    # Refresh pending advice at login, but remember a delivered, still-current build warning.
    if { [ -z "$NAVIGATION_WHY" ] && [ "${DECO_OK:-1}" = 1 ]; } || [ -e "$GATE/notify" ]; then
      rm -f "$GATE/notify" "$GATE/notified" 2>/dev/null
    fi
  fi
  if [ ${#DID[@]} -gt 0 ]; then printf -v SUMMARY '%s; ' "${DID[@]}"; SUMMARY=${SUMMARY%; }; else SUMMARY="nothing to turn back on"; fi
  echo "  login check: $SUMMARY"
  [ ${#LOG_LINES[@]} -eq 0 ] || printf '  %s\n' "${LOG_LINES[@]}"
  [ "$DRY" = 1 ] || finish_log
  return "$rc"
}

run_notify() {
  local summary body
  [ -f "$GATE/notify" ] || exit 0
  { IFS= read -r summary; IFS= read -r body; } <"$GATE/notify"
  # plasmashell owns the notification server; wait for it once the desktop is up.
  timeout 100 gdbus wait --session --timeout 90 org.freedesktop.Notifications >/dev/null 2>&1
  if notify-send --app-name="Plasma Fusion" --icon=dialog-warning --urgency=normal --expire-time=0 "$summary" "$body" >/dev/null 2>&1 ||
    timeout 20 gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \
      --method org.freedesktop.Notifications.Notify "Plasma Fusion" 0 dialog-warning "$summary" "$body" '[]' '{}' 0 >/dev/null 2>&1; then
    rm -f "$GATE/notify"
    SUMMARY="shown: $summary"
  else
    SUMMARY="could not show the notification; it stays queued for the next login"
  fi
  finish_log
}

run_status() {
  local r active=()
  echo "Plasma Fusion login check"
  echo "  log:      $LOG"
  if [ -f "$GATE/tested" ]; then
    echo "  tested:"
    sed 's/^/    /' "$GATE/tested"
  else
    default_tool
    echo "  tested:   no record (run $REPLY)"
  fi
  reload_pending && echo "  user manager reload pending"
  if ! load_recs; then
    echo "  switched off: could not read $GATE/off"
  else
    read_pending
    [ ${#PENDING[@]} -eq 0 ] || echo "  pending: ${!PENDING[*]}"
    for r in "${RECS[@]}"; do
      [ -n "${PENDING[${r%%$'\t'*}]-}" ] || active+=("$r")
    done
    if [ ${#active[@]} -gt 0 ]; then
      echo "  switched off:"
      printf '    %s\n' "${active[@]}"
    else
      echo "  switched off: nothing"
    fi
  fi
  [ -f "$GATE/notify" ] && echo "  queued notification: $(head -n 1 "$GATE/notify")"
  if [ -f "$LOG" ]; then echo "  last runs:"; tail -n 8 "$LOG" | sed 's/^/    /'; fi
}

SUMMARY=
case $MODE in
  login | check) run_check; [ "$MODE" = login ] && finish_log; exit 0 ;;
  deploy) run_deploy; exit $? ;;
  navigation-version)
    navigation_installed || exit 1
    load_ini navigation && [ -z "$NAV_POLICY" ] || exit 1
    check_versions
    [ "$UPDATE_OK" = 1 ] && navigation_abi_ok || exit 1
    printf '%s\n' "${CUR[kwin]}" ;;
  decoration-ok)
    cpp_deco_installed || exit 1
    current_versions
    [ "$VERS_STATE" = ok ] && [ -z "$(untested_series)" ] && decoration_abi_ok || exit 1 ;;
  notify) run_notify; exit 0 ;;
  status) run_status; exit 0 ;;
  theme) load_ini kdeglobals || exit 1; read_theme; [ "$FUSION" = 1 ]; exit $? ;;
  *) echo "usage: plasma-fusion-gate.sh [login|check|deploy [--dry-run]|notify|status|theme|navigation-version|decoration-ok|-h|--help]" >&2; exit 2 ;;
esac
