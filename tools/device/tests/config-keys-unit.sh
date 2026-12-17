#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Unit tests of fusion-config.sh's config writes that must keep a user's choice, against a
# throw-away XDG_CONFIG_HOME: the key helpers (read_key, set_key, managed_key), the hot-corner
# step, tablet navigation, on-screen keyboard, workspaces and privacy migration are taken out
# as they are and run with the real kreadconfig6 and kwriteconfig6 (KWin and the gate are
# stubbed). Test tooling only, not installed; never touches the caller's configuration.
#
#   config-keys-unit.sh BASE
#
# BASE must be a scratch directory on disk (not /tmp); it is emptied first.
set -euo pipefail
BASE=${1:?scratch directory}
BASE=$(realpath -m -- "$BASE")
case $BASE in /tmp/* | /tmp) echo "use a directory on disk, not /tmp" >&2; exit 2 ;; esac
HERE=$(cd "$(dirname "$0")" && pwd)
TOOL=$HERE/../fusion-config.sh
rm -rf "${BASE:?}"
mkdir -p "$BASE"

# The functions, by name: a one-line "NAME() { ...; }", or from "NAME() {" to the first "}" at
# the start of a line.
extract() {
  local name
  for name in "$@"; do
    awk -v n="$name" '
      $0 ~ "^" n "\\(\\) \\{" { on = 1; print; if ($0 ~ /\}[[:space:]]*$/) exit; next }
      on { print } on && /^}/ { exit }' "$TOOL"
  done
}
# The hot-corner step: from its comment up to the blur settings that follow it.
hot_corner_step() {
  awk '/^# Hot corner: / { on = 1 } on && /Effect-blur/ { exit } on { print }' "$TOOL"
}
LIB=$BASE/lib.sh
{
  grep -m1 '^UNSET=' "$TOOL"
  grep -m1 '^OSK_DESKTOP=' "$TOOL"
  # set_key writes through config_write: the source tree's plasma-fusion-config-write, never an
  # installed copy.
  echo "HELPER_DIRS=() HERE=$(printf %q "$(cd "$HERE/.." && pwd)")"
  extract note helper_path config_write read_key show set_key managed_key upgrade_log \
    keyboard_policy_touch migrate_lock_notifications install_config make_backup \
    cpp_decoration_installed aurorae_installed decoration_held decoration_gate_ok apply_decoration_after_lnf \
    cpp_style_installed style_record style_pkg_version kf_at_least style_abi_ok apply_widget_style
  echo 'BACKUP_FILES=(kdeglobals kwinrc) BACKUP_DIRS=(kdedefaults) BACKUP_HOME=()'
  echo 'UPGRADE_LOG=()'
} >"$LIB"
LOCK_STEP=$BASE/lock-migration-step.sh
awk '/^previous_lock=/ { on = 1 } on { print } on && /^migrate_lock_notifications / { exit }' "$TOOL" >"$LOCK_STEP"
grep -q '^migrate_lock_notifications ' "$LOCK_STEP" || { echo "FAIL: the privacy migration call was not found"; exit 1; }
# The on-screen keyboard step: from its comment up to the accent pop-up setting that follows it.
osk_step() {
  awk '/^# On-screen keyboard \(TABLET T6\)/ { on = 1 } on && /^# plasma-keyboard \(6\.7 and later\)/ { exit } on { print }' "$TOOL"
}
STEP=$BASE/step.sh
hot_corner_step >"$STEP"
grep -q 'BorderActivate' "$STEP" || { echo "FAIL: the hot-corner step was not found in fusion-config.sh"; exit 1; }

PASS=0 FAIL=0
# CASE DESCRIPTION, PREV_VERSION, HOT_CORNER, the value before (or "unset"), the value wanted
case_hot() {
  local desc=$1 prev=$2 flag=$3 before=$4 want=$5 home got
  home=$BASE/home-$((PASS + FAIL))
  mkdir -p "$home"
  [ "$before" = unset ] || printf '[Effect-overview]\nBorderActivate=%s\n' "$before" >"$home/kwinrc"
  got=$(env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home" bash -c '
    set -euo pipefail
    . "$1"
    DRY=0 CHANGES=0 PREV_VERSION=$2 CONFIG_VERSION=2 HOT_CORNER=$3
    . "$4" >/dev/null
    kreadconfig6 --file kwinrc --group Effect-overview --key BorderActivate' _ "$LIB" "$prev" "$flag" "$STEP" 2>/dev/null) || got="(error)"
  if [ "$got" = "$want" ]; then
    PASS=$((PASS + 1)); echo "PASS $desc"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $desc: BorderActivate=$got, want $want"
  fi
}

case_hot "first run turns the corner off" 0 0 7 9
case_hot "first run with --hot-corner turns it on" 0 1 unset 7
case_hot "a later run keeps the corner the user turned on" 2 0 7 7
case_hot "a later run keeps more edges the user set" 2 0 "1,7" "1,7"
# An unset key is KWin's default, the top-left corner: System Settings > Screen Edges deletes the
# key when the user turns that corner on.
case_hot "a later run keeps an unset key (KWin's default corner, on)" 2 0 unset ""
case_hot "a later run keeps the corner off" 2 0 9 9
case_hot "--hot-corner turns an off corner on" 2 1 9 7

OSKSTEP=$BASE/osk-step.sh
osk_step >"$OSKSTEP"
grep -q 'InputMethod' "$OSKSTEP" || { echo "FAIL: the on-screen keyboard step was not found in fusion-config.sh"; exit 1; }
# CASE DESCRIPTION, PREV_VERSION, the keyboard policy in the layout file, "live" (plasmashell
# answers with that policy; else it is not running), InputMethod before, InputMethod wanted
OSK=/usr/share/applications/org.kde.plasma.keyboard.desktop
case_osk() {
  local desc=$1 prev=$2 policy=$3 live=$4 before=$5 want=$6 home got
  home=$BASE/home-$((PASS + FAIL))
  mkdir -p "$home"
  printf '[Wayland]\nInputMethod=%s\n' "$before" >"$home/kwinrc"
  printf '[Containments][2][Applets][5]\nplugin=org.plasmafusion.quicksettings\n\n[Containments][2][Applets][5][General]\nkeyboardPolicy=%s\n' \
    "$policy" >"$home/plasma-org.kde.plasma.desktop-appletsrc"
  got=$(env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home" bash -c '
    set -euo pipefail
    . "$1"
    DRY=0 CHANGES=0 PREV_VERSION=$2 CONFIG_VERSION=2 CONFIG=$HOME LIVE=$3 POLICY=$4
    bus() { echo "b false"; }
    system_data_path() { return 1; }
    has_name() { [ "$LIVE" = live ]; }
    plasmashell_eval() { if [ "$POLICY" = touch ]; then echo touch; else echo; fi; }
    . "$5" >/dev/null
    kreadconfig6 --file kwinrc --group Wayland --key InputMethod' _ "$LIB" "$prev" "$live" "$policy" "$OSKSTEP" 2>/dev/null) || got="(error)"
  if [ "$got" = "$want" ]; then
    PASS=$((PASS + 1)); echo "PASS $desc"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $desc: InputMethod=$got, want $want"
  fi
}
case_osk "laptop posture, policy Tablet mode: the keyboard goes off" 2 tablet live "$OSK" ""
case_osk "laptop posture, policy On touch: the keyboard stays" 2 touch live "$OSK" "$OSK"
case_osk "policy On touch read from the layout file without plasmashell" 2 touch no "$OSK" "$OSK"
case_osk "policy Never: off" 2 never no "$OSK" ""
case_osk "another input method the user chose is kept" 2 tablet live /usr/share/applications/fcitx5.desktop /usr/share/applications/fcitx5.desktop

# The workspace step: from its header up to the shortcuts step that follows it.
workspaces_step() {
  awk '/^# ---------- 2\. virtual desktops ----------/ { on = 1 } on && /^# ---------- 3\. shortcuts/ { exit } on { print }' "$TOOL"
}
WSSTEP=$BASE/workspaces-step.sh
workspaces_step >"$WSSTEP"
grep -q 'createDesktop' "$WSSTEP" || { echo "FAIL: the workspace step was not found in fusion-config.sh"; exit 1; }
# CASE DESCRIPTION, kwinrc [Plugins] plasmafusion-workspacesEnabled (or "unset"), the workspaces
# KWin is asked to create ("position name;" each, empty for none). KWin has Work and Design.
case_ws() {
  local desc=$1 enabled=$2 want=$3 home got
  home=$BASE/home-$((PASS + FAIL))
  mkdir -p "$home/backup"
  [ "$enabled" = unset ] || printf '[Plugins]\nplasmafusion-workspacesEnabled=%s\n' "$enabled" >"$home/kwinrc"
  printf '{"type":"a(uss)","data":[[0,"id-1","Work"],[1,"id-2","Design"]]}\n' >"$home/backup/desktops.json"
  got=$(env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home" bash -c '
    set -euo pipefail
    . "$1"
    DRY=0 CHANGES=0 BACKUP=$HOME/backup
    DESKTOP_NAMES=(Work Design Media Chat)
    say() { :; }
    bus_json() { cat "$BACKUP/desktops.json"; }
    bus() {
      case "$*" in
        *" rows") echo "u 1" ;;
        *createDesktop*) shift 5; echo "$2 $3;" >>"$HOME/created" ;;
        *) echo "$*" >>"$HOME/calls" ;;
      esac
    }
    . "$2" >/dev/null
    tr -d "\n" <"$HOME/created" 2>/dev/null || true' _ "$LIB" "$WSSTEP" 2>/dev/null) || got="(error)"
  if [ "$got" = "$want" ]; then
    PASS=$((PASS + 1)); echo "PASS $desc"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $desc: created '$got', want '$want'"
  fi
}
case_ws "the missing named workspaces are created" unset "2 Media;3 Chat;"
case_ws "dynamic workspaces off: the same" false "2 Media;3 Chat;"
case_ws "dynamic workspaces on: none is created (the script would remove them again)" true ""

# Run both the KWin step and the later deploy. A notification for the Enabled key would
# itself ask KWin to load the effect, even without an explicit loadEffect call.
NAV_STEP=$BASE/navigation.sh
{
  grep '^GATE_.*_\(NAME\|REL\)=' "$TOOL"
  extract say die package_dir install_text
  awk '
    /^# Tablet navigation / { on = 1 }
    /^# Snap-zone preview / { on = 0 }
    /^# Esc, Tab and arrow keys / { on = 1 }
    /^if \[ "\$WINDOWS_SET"/ { on = 0 }
    /^# ---------- 8\. login check / { on = 1 }
    /^notifications_unit_arg\(\)/ { exit }
    on { print }' "$TOOL"
} >"$NAV_STEP"
cat >"$BASE/gate.sh" <<'EOF'
set -euo pipefail
case $* in
  login) echo login >>"$HOME/events" ;;
  "deploy --dry-run") echo dry >>"$HOME/events" ;;
  deploy)
    echo deploy >>"$HOME/events"
    case $SCENARIO in
      failed) exit 1 ;;
      new-hold) printf 'navigation\tupdate\tkey\n' >"$HOME/gate/off" ;;
      restored|deleted|restored-global|legacy-restored-global)
        rm "$HOME/gate/off"
        if [ "$SCENARIO" = restored ]; then
          kwriteconfig6 --file kwinrc --group Plugins --key plasmafusion_navigationEnabled true
        fi ;;
    esac ;;
  navigation-version)
    echo check >>"$HOME/events"
    case $SCENARIO in
      rejected) exit 1 ;;
      malformed) echo 6.8.4-pf1 ;;
      *) echo "$VERSION" ;;
    esac ;;
  *) exit 2 ;;
esac
EOF

navigation_case() { # SCENARIO BEFORE EXPECTED-KWINRC LOAD-COUNT EVENTS [GLOBAL]
  local scenario=$1 home=$BASE/nav-$1 got events load_count
  mkdir -p "$home/gate" "$home/data" "$home/defaults"
  cp "$BASE/gate.sh" "$home/gate/plasma-fusion-gate.sh"
  case $scenario in
    install-*)
      mkdir -p "$home/data/plasma-fusion/gate"
      cat >"$home/data/plasma-fusion/gate/plasma-fusion-gate.sh" <<'EOF'
echo stale >>"$HOME/events"
kwriteconfig6 --file kwinrc --group Plugins --key plasmafusion_navigationEnabled true
EOF
      ;;
  esac
  if [ "$scenario" != absent ]; then
    mkdir -p "$home/data/kwin/effects/plasmafusion_navigation"
    : >"$home/data/kwin/effects/plasmafusion_navigation/metadata.json"
  fi
  [ "$2" = unset ] || printf '[Plugins]\nplasmafusion_navigationEnabled=%s\n' "$2" >"$home/kwinrc"
  if [ "$#" = 6 ]; then
    printf '[Plugins]\nplasmafusion_navigationEnabled=%s\n' "$6" >"$home/kdeglobals"
  fi
  case $scenario in
    system-global|legacy-system-global)
      printf '[Plugins]\nplasmafusion_navigationEnabled=no\n' >"$home/defaults/kdeglobals" ;;
    locked-global|legacy-locked-global)
      printf '[Plugins]\nplasmafusion_navigationEnabled[$i]=false\n' >"$home/defaults/kdeglobals" ;;
  esac
  case $scenario in
    restored|deleted|restored-global|legacy-restored-global|held)
      printf 'navigation\tupdate\tkey\n' >"$home/gate/off" ;;
    unrelated) printf 'style\tupdate\tkey\n' >"$home/gate/off" ;;
  esac
  : >"$home/events"
  got=$(env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/defaults" \
    XDG_DATA_DIRS="$home/data" SCENARIO="$scenario" bash -c '
    set -euo pipefail
    . "$1"
    HERE=$HOME STATE=$HOME CONFIG=$HOME DATA=$HOME/data INSTALL= HELPER_DIRS=("$HOME")
    DRY=0 CHANGES=0 PREV_VERSION=1 CONFIG_VERSION=2
    case $SCENARIO in dry|install-dry|stub-dry) DRY=1 ;; esac
    case $SCENARIO in match|older|first-*|legacy-first-*) PREV_VERSION=0 ;; esac
    stub=$CONFIG/plasma-workspace/env/plasma-fusion-gate.sh
    case $SCENARIO in
      install-copy|install-dry) cp() { echo copy >>"$HOME/events"; return 1; } ;;
      install-mode) chmod() { echo chmod >>"$HOME/events"; return 1; } ;;
      install-move) mv() { echo move >>"$HOME/events"; return 1; } ;;
      stub-generate) cat() { (( $# )) && command cat "$@"; } ;;
      stub-tmp)
        mkdir -p "$stub.tmp"
        : >"$stub.tmp/keep" ;;
      stub-link)
        mkdir -p "${stub%/*}"
        echo keep >"$HOME/other"
        ln -s "$HOME/other" "$stub.tmp" ;;
      stub-directory) mkdir -p "$stub" ;;
      stub-old|stub-stage|stub-write|stub-chmod|stub-move|stub-dry)
        mkdir -p "${stub%/*}"
        echo "echo stale >>\"\$HOME/events\"" >"$stub" ;;
    esac
    case $SCENARIO in
      stub-stage|stub-dry)
        mktemp() {
          if [[ ${!#} == "$stub".* ]]; then echo stage >>"$HOME/events"; return 1; fi
          command mktemp "$@"
        } ;;
      stub-write)
        printf() {
          if [[ ${2-} == "# Plasma Fusion login check."* ]]; then
            echo write-error >>"$HOME/events"
            echo partial
            return 1
          fi
          builtin printf "$@"
        } ;;
      stub-chmod)
        chmod() {
          if [[ ${!#} == "$stub".* ]]; then echo chmod >>"$HOME/events"; return 1; fi
          command chmod "$@"
        } ;;
      stub-move)
        mv() {
          if [ "${!#}" = "$stub" ]; then echo move >>"$HOME/events"; return 1; fi
          command mv "$@"
        } ;;
    esac
    export VERSION=6.8.4
    [ "$SCENARIO" != four ] || VERSION=6.8.4.1
    systemctl() { :; }
    system_data_path() { return 1; }
    config_write() { echo notify >>"$HOME/events"; kwriteconfig6 "$@"; }
    kreadconfig6() {
      if [[ $SCENARIO == help-error && $1 == --help ]]; then
        echo help-error >>"$HOME/events"
        return 1
      fi
      if [[ $SCENARIO == combined-error && $* == *--include-globals* ]]; then
        echo combined-error >>"$HOME/events"
        echo "$UNSET"
        return 1
      fi
      # A mismatched reader can read each file but cannot enforce policy across both.
      if [[ $SCENARIO == legacy-* ]]; then
        if [ "$1" = --help ]; then echo "--file --group --key --type --default"; return; fi
        if [[ $* == *--include-globals* ]]; then echo unsupported >>"$HOME/events"; return 1; fi
      fi
      if [[ $SCENARIO == bool-error && $* == *plasmafusion_navigationEnabled* &&
            $* == *"--type bool"* ]]; then
        echo bool-error >>"$HOME/events"
        return 2
      fi
      if [[ $SCENARIO == read-error-* && $* == *plasmafusion_navigationEnabled* &&
            ! -e $HOME/read-failed ]]; then
        : >"$HOME/read-failed"
        echo read-error >>"$HOME/events"
        return 1
      fi
      command kreadconfig6 "$@"
    }
    kwriteconfig6() {
      echo write >>"$HOME/events"
      [ "$SCENARIO" = ignored ] || command kwriteconfig6 "$@"
    }
    expected_owner=:1.42
    [ "$SCENARIO" != departed ] || expected_owner=:1.73
    bus() {
      case $* in
        "call $expected_owner /Effects org.kde.kwin.Effects loadEffect s plasmafusion_navigation")
          echo load >>"$HOME/events"
          [ "$SCENARIO" != departed ] || return 1
          if [ "$SCENARIO" = bad-load ]; then echo unexpected; else echo "b true"; fi ;;
        *loadEffect*) echo "wrong-load:$2" >>"$HOME/events" ;;
      esac
    }
    bus_json() {
      local dbus=org.freedesktop.DBus
      case $* in
        "call $dbus /org/freedesktop/DBus $dbus GetNameOwner s org.kde.KWin")
          echo owner >>"$HOME/events"
          local name=$expected_owner type=s
          case $SCENARIO in
            no-owner) return 1 ;;
            well-known) name=org.kde.KWin ;;
            bad-owner) name=:1..42 ;;
            long-owner) name=:1.$(printf "%0253d" 42) ;;
            wrong-type) type=o ;;
            two-owners) name=":1.42\",\":1.43" ;;
            bad-data) echo "{\"type\":\"s\",\"data\":{\":1.42\":0}}"; return ;;
          esac
          printf "%s\n" "{\"type\":\"$type\",\"data\":[\"$name\"]}"
          [ "$SCENARIO" != failed-owner ]
          return ;;
        "call $expected_owner /KWin org.kde.KWin supportInformation") ;;
        "call org.kde.KWin /KWin org.kde.KWin supportInformation")
          echo "wrong-probe:$2" >>"$HOME/events" ;;
        *) echo "wrong-probe:$2" >>"$HOME/events"; return 1 ;;
      esac
      echo probe >>"$HOME/events"
      [ "$SCENARIO" != unavailable ] || return 1
      local field="KWin version: $VERSION"
      case $SCENARIO in
        bad-probe) echo "{\"type\":\"s\",\"data\":{\"$field\":0}}"; return ;;
        older) field="KWin version: 6.8.3" ;;
        missing) field="KWin compile version: $VERSION" ;;
        suffix) field="$field-pf1" ;;
        duplicate) field="$field\\nKWin version: 6.8.3" ;;
      esac
      local info="Version\\n=======\\n$field\\nQt Version: 6.12.1\\n"
      printf "%s\n" "{\"type\":\"s\",\"data\":[\"$info\"]}"
      [ "$SCENARIO" != failed-reply ]
    }
    # Seed an exact stub with the real installer, stopping before it writes the key.
    case $SCENARIO in
      stub-unchanged|stub-mode)
        (SCENARIO=failed; . "$2" >/dev/null)
        : >"$HOME/events"
        mktemp() { echo stage >>"$HOME/events"; return 1; }
        if [ "$SCENARIO" = stub-mode ]; then
          chmod 0600 "$stub"
          chmod() { echo chmod >>"$HOME/events"; return 1; }
        fi ;;
    esac
    . "$2" >"$HOME/notes"
    case $SCENARIO in
      stub-tmp) test -f "$stub.tmp/keep" ;;
      stub-link)
        test "$(readlink "$stub.tmp")" = "$HOME/other"
        test "$(cat "$HOME/other")" = keep ;;
    esac
    case $SCENARIO in
      older|unavailable|departed|bad-load) grep -q "next login" "$HOME/notes" ;;
      stub-old|stub-unchanged|stub-dry|stub-tmp|stub-link) sh "$stub" ;;
      override|global-off)
        [[ ${UPGRADE_LOG[*]} == kept*plasmafusion_navigationEnabled* ]] ;;
      unrelated) [[ ${UPGRADE_LOG[*]} == changed*plasmafusion_navigationEnabled* ]] ;;
    esac
    # Check for a newly written override independently of the effective value.
    command kreadconfig6 --file kwinrc --group Plugins --key plasmafusion_navigationEnabled \
      --default unset
    ' _ "$LIB" "$NAV_STEP" 2>"$home/errors") || got="(error: $?)"
  events=$(paste -sd " " "$home/events")
  load_count=$(grep -cx load "$home/events" || true)
  if [[ $scenario == install-* ]] && ! grep -qx 'plasmafusion_navigationEnabled=false' "$home/kwinrc"; then
    got="preference overwritten"
  fi
  if [[ $scenario == stub-* && $3 == "(error: 1)" ]]; then
    [ ! -e "$home/kwinrc" ] || got="preference written"
    grep -q "plasma-fusion-gate.sh" "$home/errors" || got="missing stub error"
    local stub=$home/plasma-workspace/env/plasma-fusion-gate.sh
    case $scenario in
      stub-stage|stub-write|stub-chmod|stub-move)
        grep -q stale "$stub" || got="old stub lost" ;;
    esac
    if compgen -G "$stub.*" >/dev/null; then got="staging file left behind"; fi
  fi
  if [ "$got" = "$3" ] && [ "$load_count" = "$4" ] && [ "$events" = "$5" ]; then
    PASS=$((PASS + 1)); echo "PASS navigation $scenario: key=$got load_count=$load_count"
  else
    FAIL=$((FAIL + 1))
    echo "FAIL navigation $scenario: key=$got load_count=$load_count [$events], want $3 $4 [$5]"
    cat "$home/errors"
  fi
}
navigation_case failed unset unset 0 "deploy"
navigation_case rejected unset unset 0 "deploy check"
navigation_case malformed unset unset 0 "deploy check"
navigation_case override false false 0 "deploy check"
navigation_case read-error-off false false 0 "deploy check read-error"
navigation_case read-error-on true true 0 "deploy check read-error"
navigation_case ignored unset unset 0 "deploy check write"
navigation_case dry unset unset 0 "dry"
navigation_case absent unset unset 0 "deploy"
navigation_case held true true 0 "deploy"
navigation_case new-hold unset unset 0 "deploy"
navigation_case deleted unset unset 0 "deploy check"
navigation_case restored false true 1 "deploy check owner probe load"
navigation_case unrelated unset true 1 "deploy check write owner probe load"
for invalid in no-owner failed-owner well-known bad-owner long-owner wrong-type two-owners bad-data
do
  navigation_case "$invalid" unset true 0 "deploy check write owner"
done
for mismatch in older unavailable failed-reply bad-probe missing suffix duplicate; do
  navigation_case "$mismatch" unset true 0 "deploy check write owner probe"
done
navigation_case match unset true 1 "deploy check write owner probe load"
navigation_case departed unset true 1 "deploy check write owner probe load"
navigation_case bad-load unset true 1 "deploy check write owner probe load"
navigation_case four true true 1 "deploy check owner probe load"
navigation_case manual-enable yes yes 1 "deploy check owner probe load"
navigation_case manual-disable Off Off 0 "deploy check"
navigation_case first-disabled NO NO 0 "deploy check"
navigation_case first-enabled 1 1 1 "deploy check owner probe load"
navigation_case first-global unset unset 0 "deploy check" false
navigation_case system-global unset unset 0 "deploy check"
navigation_case global-off unset unset 0 "deploy check" Off
navigation_case global-on unset unset 1 "deploy check owner probe load" yes
navigation_case local-off false false 0 "deploy check" true
navigation_case local-on true true 1 "deploy check owner probe load" false
navigation_case locked-global yes yes 0 "deploy check"
navigation_case legacy-first-global unset unset 0 "deploy check unsupported" false
navigation_case legacy-system-global unset unset 0 "deploy check unsupported"
navigation_case legacy-global-off unset unset 0 "deploy check unsupported" Off
navigation_case legacy-global-on unset unset 0 "deploy check unsupported" yes
navigation_case legacy-local-off false false 0 "deploy check unsupported" true
navigation_case legacy-local-on true true 0 "deploy check unsupported" false
navigation_case legacy-locked-global yes yes 0 "deploy check unsupported"
navigation_case legacy-missing unset unset 0 "deploy check unsupported"
navigation_case legacy-restored-global unset unset 0 "deploy check unsupported" yes
navigation_case combined-error unset unset 0 "deploy check combined-error" false
navigation_case help-error unset unset 1 "deploy check owner probe load" true
navigation_case bool-error unset unset 0 "deploy check bool-error" true
navigation_case restored-global unset unset 1 "deploy check owner probe load" yes
navigation_case install-copy false '(error: 1)' 0 "copy"
navigation_case install-mode false '(error: 1)' 0 "chmod"
navigation_case install-move false '(error: 1)' 0 "move"
navigation_case install-dry false false 0 "dry"
navigation_case stub-generate unset '(error: 1)' 0 ""
navigation_case stub-tmp unset true 1 "deploy check write owner probe load login"
navigation_case stub-link unset true 1 "deploy check write owner probe load login"
navigation_case stub-stage unset '(error: 1)' 0 "stage"
navigation_case stub-write unset '(error: 1)' 0 "write-error"
navigation_case stub-chmod unset '(error: 1)' 0 "chmod"
navigation_case stub-directory unset '(error: 1)' 0 ""
navigation_case stub-move unset '(error: 1)' 0 "move"
navigation_case stub-mode unset '(error: 1)' 0 "chmod"
navigation_case stub-old unset true 1 "deploy check write owner probe load login"
navigation_case stub-unchanged unset true 1 "deploy check write owner probe load login"
navigation_case stub-dry unset unset 0 "dry stale"

# Legacy privacy opt-outs are applied once, without enabling either notification option.
migration_case() {
  local desc=$1 legacy=$2 current=$3 want=$4 mode=${5:-normal} home got marker=1 key
  home=$BASE/lock-$((PASS + FAIL))
  mkdir -p "$home"
  for key in showNotifications showNotificationSummaries; do
    [ "$legacy" = unset ] || kwriteconfig6 --file "$home/kscreenlockerrc" --group 'Greeter][LnF][General' --key "$key" "$legacy"
    [ "$current" = unset ] || kwriteconfig6 --file "$home/kscreenlockerrc" --group Greeter --group LnF --group General --key "$key" "$current"
  done
  kwriteconfig6 --file "$home/kscreenlockerrc" --group 'Greeter][LnF][General' --key Unrelated old
  kwriteconfig6 --file "$home/kscreenlockerrc" --group Greeter --group LnF --group General --key Unrelated new
  [ "$mode" != dry ] || marker='unset'
  got=$(env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home" bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$HOME DRY=0 CHANGES=0
    [ "$2" != dry ] || DRY=1
    if [ "$2" = backup ]; then
      cp "$CONFIG/kscreenlockerrc" "$CONFIG/before-update"
      for key in showNotifications showNotificationSummaries; do
        kwriteconfig6 --file "$CONFIG/kscreenlockerrc" --group "Greeter][LnF][General" --key "$key" true
      done
      migrate_lock_notifications "$CONFIG/before-update" >/dev/null
    else
      migrate_lock_notifications >/dev/null
    fi
    if [ "$2" = reenable ]; then
      for key in showNotifications showNotificationSummaries; do
        kwriteconfig6 --file "$CONFIG/kscreenlockerrc" --group Greeter --group LnF --group General --key "$key" true
      done
      migrate_lock_notifications >/dev/null
    fi
    for key in showNotifications showNotificationSummaries; do
      printf "%s|" "$(kreadconfig6 --file "$CONFIG/kscreenlockerrc" --group Greeter --group LnF --group General --key "$key" --default unset)"
    done
    printf "%s|" "$(kreadconfig6 --file "$CONFIG/plasmafusionrc" --group Config --key LockNotificationGroupsVersion --default unset)"
    printf "%s|" "$(kreadconfig6 --file "$CONFIG/kscreenlockerrc" --group "Greeter][LnF][General" --key Unrelated)"
    kreadconfig6 --file "$CONFIG/kscreenlockerrc" --group Greeter --group LnF --group General --key Unrelated
    ' _ "$LIB" "$mode" 2>/dev/null) || got='(error)'
  if [ "$got" = "$want|$want|$marker|old|new" ]; then
    PASS=$((PASS + 1)); echo "PASS $desc"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $desc: $got"
  fi
}
migration_case "legacy opt-outs populate missing settings" false unset false
migration_case "legacy opt-outs override enabled settings once" false true false
migration_case "existing opt-outs remain disabled" false false false
migration_case "legacy enabled values do not create enabled settings" true unset unset
migration_case "legacy enabled values do not override current opt-outs" true false false
migration_case "no legacy choice preserves current enabled settings" unset true true
migration_case "no legacy choice preserves current opt-outs" unset false false
migration_case "no choices do not create notification settings" unset unset unset
migration_case "dry run does not write settings or a completion marker" false true true dry
migration_case "later explicit choices survive repeated migration" false true true reenable
migration_case "pre-update opt-outs survive replacement configuration" false true false backup

# Even when called from a conditional, failed or ineffective writes must not mark completion.
for failure in failed-write ignored-write failed-marker ignored-marker failed-legacy-read failed-marker-read failed-marker-readback; do
  home=$BASE/lock-$failure
  mkdir -p "$home"
  kwriteconfig6 --file "$home/kscreenlockerrc" --group 'Greeter][LnF][General' --key showNotifications false
  kwriteconfig6 --file "$home/kscreenlockerrc" --group Greeter --group LnF --group General --key showNotifications true
  got=$(env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home" bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$HOME DRY=0 CHANGES=0
    failure=$2
    native_write=$(command -v kwriteconfig6)
    native_read=$(command -v kreadconfig6)
    if [[ $failure == failed-*-read* ]]; then
      kreadconfig6() {
        if { [ "$failure" = failed-legacy-read ] && [[ $* == *"Greeter][LnF][General"* ]]; } ||
           { [ "$failure" = failed-marker-read ] && [[ $* == *LockNotificationGroupsVersion* ]]; } ||
           { [ "$failure" = failed-marker-readback ] && [[ $* == *LockNotificationGroupsVersion* && $* != *--default* ]]; }; then
          return 1
        fi
        "$native_read" "$@"
      }
    elif [ "$failure" = failed-write ]; then
      kwriteconfig6() { return 1; }
    elif [ "$failure" = ignored-write ]; then
      kwriteconfig6() {
        [[ $* != *LockNotificationGroupsVersion* ]] || "$native_write" "$@"
      }
    else
      kwriteconfig6() {
        if [[ $* == *LockNotificationGroupsVersion* ]]; then
          [ "$failure" != failed-marker ] || return 1
          return 0
        fi
        "$native_write" "$@"
      }
    fi
    # set_key writes through plasma-fusion-config-write, a bash script of its own: exported, the
    # stand-in is its kwriteconfig6 too.
    if declare -F kwriteconfig6 >/dev/null; then export -f kwriteconfig6; export native_write failure; fi
    status=0
    migrate_lock_notifications >/dev/null || status=$?
    printf "%s|" "$status"
    "$native_read" --file "$CONFIG/plasmafusionrc" --group Config --key LockNotificationGroupsVersion --default unset
    ' _ "$LIB" "$failure" 2>/dev/null) || got='(error)'
  expected='1|unset'
  [ "$failure" != failed-marker-readback ] || expected='1|1'
  if [ "$got" = "$expected" ]; then
    PASS=$((PASS + 1)); echo "PASS $failure reports failure at the expected completion state"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $failure: $got"
  fi
done

for disabled_key in showNotifications showNotificationSummaries; do
  home=$BASE/mixed-$disabled_key
  mkdir -p "$home"
  for key in showNotifications showNotificationSummaries; do
    kwriteconfig6 --file "$home/kscreenlockerrc" --group 'Greeter][LnF][General' --key "$key" true
    kwriteconfig6 --file "$home/kscreenlockerrc" --group Greeter --group LnF --group General --key "$key" true
  done
  kwriteconfig6 --file "$home/kscreenlockerrc" --group 'Greeter][LnF][General' --key "$disabled_key" false
  got=$(env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home" bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$HOME DRY=0 CHANGES=0
    migrate_lock_notifications >/dev/null
    printf "%s|" "$(kreadconfig6 --file "$CONFIG/kscreenlockerrc" --group Greeter --group LnF --group General --key showNotifications)"
    kreadconfig6 --file "$CONFIG/kscreenlockerrc" --group Greeter --group LnF --group General --key showNotificationSummaries
    ' _ "$LIB" 2>/dev/null) || got='(error)'
  expected='false|true'
  [ "$disabled_key" != showNotificationSummaries ] || expected='true|false'
  if [ "$got" = "$expected" ]; then
    PASS=$((PASS + 1)); echo "PASS only the $disabled_key opt-out is migrated"
  else
    FAIL=$((FAIL + 1)); echo "FAIL mixed preferences for $disabled_key: $got"
  fi
done

# Exercise the real backup, installation and migration functions; desktop queries are stubbed.
privacy_install_case() {
  local mode=$1 home=$BASE/install-$1 got expected
  mkdir -p "$home/templates"
  for key in showNotifications showNotificationSummaries; do
    kwriteconfig6 --file "$home/kscreenlockerrc" --group 'Greeter][LnF][General' --key "$key" false
    kwriteconfig6 --file "$home/kscreenlockerrc" --group Greeter --group LnF --group General --key "$key" true
    kwriteconfig6 --file "$home/templates/kscreenlockerrc" --group Greeter --group LnF --group General --key "$key" true
  done
  kwriteconfig6 --file "$home/plasmafusionrc" --group Config --key Unrelated kept
  kwriteconfig6 --file "$home/templates/plasmafusionrc" --group Config --key Replacement unwanted
  printf 'new configuration\n' >"$home/templates/new.conf"
  if [ "$mode" = completed ]; then
    kwriteconfig6 --file "$home/plasmafusionrc" --group Config --key LockNotificationGroupsVersion 1
  elif [ "$mode" = relative ]; then
    mv "$home/kscreenlockerrc" "$home/lock-settings"
    ln -s lock-settings "$home/kscreenlockerrc"
  elif [ "$mode" = dangling ]; then
    rm "$home/kscreenlockerrc"
    ln -s missing-lock-settings "$home/kscreenlockerrc"
  fi
  got=$(env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home" bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$HOME DRY=0 CHANGES=0 STATE=$HOME/backups-first VARIANT=dark PREV_VERSION=2
    BACKUP_FILES=(kscreenlockerrc plasmafusionrc)
    BACKUP_DIRS=() BACKUP_HOME=()
    say() { :; }
    bus_json() { echo "[]"; }
    bus() { echo "u 1"; }
    run_migration_step() { (die() { exit 1; }; . "$1"); }
    make_backup
    install_config "$CONFIG/templates" >/dev/null
    if [ "$2" = preserve ]; then
      cmp -s "$CONFIG/kscreenlockerrc" "$BACKUP/config/kscreenlockerrc"
      cmp -s "$CONFIG/plasmafusionrc" "$BACKUP/config/plasmafusionrc"
      test -s "$CONFIG/new.conf"
      printf preserved
      exit
    fi
    if [ "$2" = retry ]; then
      kwriteconfig6() { return 1; }
      export -f kwriteconfig6 # also the one plasma-fusion-config-write runs (set_key)
      status=0
      run_migration_step "$3" >/dev/null || status=$?
      test "$status" = 1
      unset -f kwriteconfig6
      # A later invocation takes a fresh backup before installing again.
      STATE=$HOME/backups-second
      make_backup
      install_config "$CONFIG/templates" >/dev/null
    fi
    if [ "$2" = dangling ]; then
      status=0
      run_migration_step "$3" >/dev/null || status=$?
      test -L "$CONFIG/kscreenlockerrc"
      printf "%s|" "$status"
      kreadconfig6 --file "$CONFIG/plasmafusionrc" --group Config --key LockNotificationGroupsVersion --default unset
      exit
    fi
    run_migration_step "$3" >/dev/null
    for key in showNotifications showNotificationSummaries; do
      printf "%s|" "$(kreadconfig6 --file "$CONFIG/kscreenlockerrc" --group Greeter --group LnF --group General --key "$key")"
    done
    printf "%s|" "$(kreadconfig6 --file "$CONFIG/plasmafusionrc" --group Config --key LockNotificationGroupsVersion --default unset)"
    kreadconfig6 --file "$CONFIG/plasmafusionrc" --group Config --key Unrelated --default missing
    ' _ "$LIB" "$mode" "$LOCK_STEP" 2>/dev/null) || got='(error)'
  case $mode in
    preserve) expected=preserved ;;
    retry|relative) expected='false|false|1|kept' ;;
    completed) expected='true|true|1|kept' ;;
    dangling) expected='1|unset' ;;
  esac
  if [ "$got" = "$expected" ]; then
    PASS=$((PASS + 1)); echo "PASS privacy configuration install $mode"
  else
    FAIL=$((FAIL + 1)); echo "FAIL privacy configuration install $mode: $got"
  fi
}
privacy_install_case preserve
privacy_install_case retry
privacy_install_case completed
privacy_install_case relative
privacy_install_case dangling

# Readback must use the effective configuration, including administrator policy.
for policy in mutable immutable; do
  home=$BASE/policy-$policy
  mkdir -p "$home/policy"
  kwriteconfig6 --file "$home/kscreenlockerrc" --group 'Greeter][LnF][General' --key showNotifications false
  policy_key=showNotifications
  [ "$policy" != immutable ] || policy_key='showNotifications[$i]'
  printf '[Greeter][LnF][General]\n%s=true\n' "$policy_key" >"$home/policy/kscreenlockerrc"
  got=$(env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/policy" bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$HOME DRY=0 CHANGES=0
    status=0
    migrate_lock_notifications >/dev/null || status=$?
    printf "%s|" "$status"
    printf "%s|" "$(kreadconfig6 --file kscreenlockerrc --group Greeter --group LnF --group General --key showNotifications)"
    kreadconfig6 --file "$CONFIG/plasmafusionrc" --group Config --key LockNotificationGroupsVersion --default unset
    ' _ "$LIB" 2>/dev/null) || got='(error)'
  expected='0|false|1'
  [ "$policy" != immutable ] || expected='1|true|unset'
  if [ "$got" = "$expected" ]; then
    PASS=$((PASS + 1)); echo "PASS effective $policy policy is respected"
  else
    FAIL=$((FAIL + 1)); echo "FAIL effective $policy policy: $got"
  fi
done

# An inherited false must become a stored user preference before migration completes.
for default_change in removed enabled ignored-write; do
  home=$BASE/inherited-false-$default_change
  mkdir -p "$home/policy"
  for key in showNotifications showNotificationSummaries; do
    kwriteconfig6 --file "$home/kscreenlockerrc" --group 'Greeter][LnF][General' --key "$key" false
  done
  printf '[Greeter][LnF][General]\nshowNotifications=false\nshowNotificationSummaries=false\n' >"$home/policy/kscreenlockerrc"
  got=$(env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/policy" bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$HOME DRY=0 CHANGES=0
    native_write=$(command -v kwriteconfig6)
    if [ "$2" = ignored-write ]; then
      kwriteconfig6() {
        [[ $* != *LockNotificationGroupsVersion* ]] || "$native_write" "$@"
      }
      export -f kwriteconfig6 # also the one plasma-fusion-config-write runs (set_key)
      export native_write
    fi
    status=0
    migrate_lock_notifications >/dev/null || status=$?
    case $2 in
      removed) rm "$CONFIG/policy/kscreenlockerrc" ;;
      enabled) printf "[Greeter][LnF][General]\nshowNotifications=true\nshowNotificationSummaries=true\n" >"$CONFIG/policy/kscreenlockerrc" ;;
    esac
    printf "%s|" "$status"
    for key in showNotifications showNotificationSummaries; do
      printf "%s|" "$(kreadconfig6 --file "$CONFIG/kscreenlockerrc" --group Greeter --group LnF --group General --key "$key" --default unset)"
      printf "%s|" "$(kreadconfig6 --file kscreenlockerrc --group Greeter --group LnF --group General --key "$key" --default unset)"
    done
    kreadconfig6 --file "$CONFIG/plasmafusionrc" --group Config --key LockNotificationGroupsVersion --default unset
    ' _ "$LIB" "$default_change" 2>/dev/null) || got='(error)'
  expected='0|false|false|false|false|1'
  [ "$default_change" != ignored-write ] || expected='1|unset|false|unset|false|unset'
  if [ "$got" = "$expected" ]; then
    PASS=$((PASS + 1)); echo "PASS inherited false survives $default_change"
  else
    FAIL=$((FAIL + 1)); echo "FAIL inherited false with $default_change: $got"
  fi
done

# Widget style availability probe, ABI check, fallback to Breeze, and backup snapshot.
style_case() {
  local desc=$1 plug=$2 rec=$3 kdef=$4 before=$5 want=$6 want_warn=$7 home got eff log
  home=$BASE/style-$((PASS + FAIL))
  mkdir -p "$home/plugins/styles" "$home/data/plasma-fusion/built-against" "$home/kdedefaults"
  [ "$plug" = present ] && : >"$home/plugins/styles/plasmafusionstyle.so"
  if [ "$rec" = match ]; then
    printf 'kf=6.32.0\nqt=6.12.1\n' >"$home/data/plasma-fusion/built-against/style"
  elif [ "$rec" = stale ]; then
    printf 'kf=6.30.0\nqt=6.11.0\n' >"$home/data/plasma-fusion/built-against/style"
  fi
  [ "$kdef" = unset ] || kwriteconfig6 --file "$home/kdedefaults/kdeglobals" --group KDE --key widgetStyle "$kdef"
  [ "$before" = unset ] || kwriteconfig6 --file "$home/kdeglobals" --group KDE --key widgetStyle "$before"
  got=$(env -i PATH="$PATH" LC_ALL=C.UTF-8 HOME="$home" XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/kdedefaults" \
    XDG_DATA_DIRS="$home/data" QT_PLUGIN_PATH="$home/plugins" PF_STYLE_SYSTEM_PLUGINS="" \
    PF_STYLE_KF_VERSION=6.32.0 PF_STYLE_QT_VERSION=6.12.1 bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$HOME DRY=0 CHANGES=0
    apply_widget_style
    ' _ "$LIB" 2>&1) || got="(error:$?):$got"
  eff=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
  log=$(printf '%s' "$got")
  if [[ $log != *"(error:"* ]] && [ "$eff" = "$want" ] && { [ "$want_warn" = 0 ] || [[ $log == *warning:* || $log == *fallback* || $log == *falling\ back* ]]; }; then
    PASS=$((PASS + 1)); echo "PASS $desc"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $desc: eff=$eff (want $want), log=$log"
  fi
}
style_case "style present and ABI matches keeps kdedefaults PlasmaFusion" present match PlasmaFusion unset PlasmaFusion 0
style_case "style present and ABI matches sets PlasmaFusion when kdedefaults absent" present match unset Breeze PlasmaFusion 0
style_case "style plugin missing falls back to Breeze with warning" absent none PlasmaFusion unset Breeze 1
style_case "style built-against missing falls back to Breeze with warning" present none PlasmaFusion unset Breeze 1
style_case "style built-against ABI mismatch falls back to Breeze with warning" present stale PlasmaFusion unset Breeze 1

# Truncated single-field built-against/style records must also fail closed to Breeze.
for trunc_case in "kf=6.32.0" "qt=6.12.1"; do
  home=$BASE/style-trunc-$((PASS + FAIL))
  mkdir -p "$home/plugins/styles" "$home/data/plasma-fusion/built-against" "$home/kdedefaults"
  : >"$home/plugins/styles/plasmafusionstyle.so"
  printf '%s\n' "$trunc_case" >"$home/data/plasma-fusion/built-against/style"
  kwriteconfig6 --file "$home/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
  got=$(env -i PATH="$PATH" LC_ALL=C.UTF-8 HOME="$home" XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/kdedefaults" \
    XDG_DATA_DIRS="$home/data" QT_PLUGIN_PATH="$home/plugins" PF_STYLE_SYSTEM_PLUGINS="" \
    PF_STYLE_KF_VERSION=6.32.0 PF_STYLE_QT_VERSION=6.12.1 bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$HOME DRY=0 CHANGES=0
    apply_widget_style
    ' _ "$LIB" 2>&1) || got="(error:$?):$got"
  eff=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
  if [[ $got != *"(error:"* ]] && [ "$eff" = Breeze ] && [[ $got == *unreadable* ]]; then
    PASS=$((PASS + 1)); echo "PASS style truncated ($trunc_case) falls back to Breeze as unreadable"
  else
    FAIL=$((FAIL + 1)); echo "FAIL style truncated ($trunc_case): eff=$eff, log=$got"
  fi
done

# Unavailable package-manager probe with valid plugin and built-against/style must fail closed to Breeze.
noprobe_bin=$BASE/noprobe-bin
mkdir -p "$noprobe_bin"
[ /bin -ef /usr/bin ] || find /bin -maxdepth 1 -mindepth 1 \( -type f -o -type l \) -exec ln -s -t "$noprobe_bin" {} +
find /usr/bin -maxdepth 1 -mindepth 1 \( -type f -o -type l \) -exec ln -sf -t "$noprobe_bin" {} +
rm -f "$noprobe_bin/rpm" "$noprobe_bin/pacman" "$noprobe_bin/dpkg-query" "$noprobe_bin/nix-store"
home=$BASE/style-noprobe
mkdir -p "$home/plugins/styles" "$home/data/plasma-fusion/built-against" "$home/kdedefaults"
: >"$home/plugins/styles/plasmafusionstyle.so"
printf 'kf=6.32.0\nqt=6.12.1\n' >"$home/data/plasma-fusion/built-against/style"
kwriteconfig6 --file "$home/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
got=$(env -i PATH="$noprobe_bin" LC_ALL=C.UTF-8 HOME="$home" XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/kdedefaults" \
  XDG_DATA_DIRS="$home/data" QT_PLUGIN_PATH="$home/plugins" PF_STYLE_SYSTEM_PLUGINS="" bash -c '
  set -euo pipefail
  . "$1"
  CONFIG=$HOME DRY=0 CHANGES=0
  apply_widget_style
  ' _ "$LIB" 2>&1) || got="(error:$?):$got"
eff=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
if [[ $got != *"(error:"* ]] && [ "$eff" = Breeze ] && [[ $got == *warning:* ]] && [[ $got == *"could not be determined"* ]]; then
  PASS=$((PASS + 1)); echo "PASS style unavailable Qt/KF probe falls back to Breeze"
else
  FAIL=$((FAIL + 1)); echo "FAIL style unavailable Qt/KF probe: eff=$eff, log=$got"
fi

# Debian and Ubuntu: the Qt and KF versions come from dpkg's source packages, where a repacked
# upstream tarball is 6.11.2+dfsg (Debian testing qt6-base 6.11.2+dfsg-8, Ubuntu 26.10
# 6.11.2+dfsg-4ubuntu2, read on 2026-12-09). The style built against Qt 6.11.2 is that Qt; one built
# against another Qt is still refused.
dpkg_bin=$BASE/dpkg-bin
mkdir -p "$dpkg_bin"
cp -a "$noprobe_bin/." "$dpkg_bin/"
cat >"$dpkg_bin/dpkg-query" <<'EOF'
#!/bin/bash
# dpkg-query -W -f '${db:Status-Status} ${source:Package}=${source:Version}\n': $STUB_DPKG's lines
cat "$STUB_DPKG"
EOF
chmod +x "$dpkg_bin/dpkg-query"
dpkg_case() { # DESC QT-REVISION KF-REVISION RECORD-QT RECORD-KF WANT [ANOTHER-QT-REVISION]
  local desc=$1 home
  home=$BASE/style-dpkg-$((PASS + FAIL))
  mkdir -p "$home/plugins/styles" "$home/data/plasma-fusion/built-against" "$home/kdedefaults"
  : >"$home/plugins/styles/plasmafusionstyle.so"
  printf 'kf=%s\nqt=%s\n' "$5" "$4" >"$home/data/plasma-fusion/built-against/style"
  printf '%s\n' 'installed bash=5.3-1' "installed qt6-base=$2" "installed qt6-base=$2" \
    'config-files kf6-kconfig=6.20.0-1' "installed kf6-kconfig=$3" ${7:+"installed qt6-base=$7"} >"$home/dpkg-lines"
  kwriteconfig6 --file "$home/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
  got=$(env -i PATH="$dpkg_bin" LC_ALL=C.UTF-8 HOME="$home" XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/kdedefaults" \
    XDG_DATA_DIRS="$home/data" QT_PLUGIN_PATH="$home/plugins" PF_STYLE_SYSTEM_PLUGINS="" STUB_DPKG="$home/dpkg-lines" bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$HOME DRY=0 CHANGES=0
    apply_widget_style
    ' _ "$LIB" 2>&1) || got="(error:$?):$got"
  eff=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
  if [[ $got != *"(error:"* ]] && [ "$eff" = "$6" ]; then
    PASS=$((PASS + 1)); echo "PASS $desc"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $desc: eff=$eff (want $6), log=$got"
  fi
}
dpkg_case "style on Debian testing (qt6-base 6.11.2+dfsg-8) matches a build against Qt 6.11.2" \
  6.11.2+dfsg-8 6.32.0-1 6.11.2 6.32.0 PlasmaFusion
dpkg_case "style on Ubuntu 26.10 (qt6-base 6.11.2+dfsg-4ubuntu2) matches a build against Qt 6.11.2" \
  6.11.2+dfsg-4ubuntu2 6.29.0-0ubuntu1 6.11.2 6.29.0 PlasmaFusion
dpkg_case "style on Debian built against another Qt (6.11.1) still falls back to Breeze" \
  6.11.2+dfsg-8 6.32.0-1 6.11.1 6.32.0 Breeze
dpkg_case "style on Debian with Qt 6.11.2+really6.11.1+dfsg (a downgrade) is not taken for Qt 6.11.2" \
  6.11.2+really6.11.1+dfsg-1 6.32.0-1 6.11.2 6.32.0 Breeze
dpkg_case "style on Debian with a numbered repack (qt6-base 6.11.2+dfsg1-1) matches Qt 6.11.2" \
  6.11.2+dfsg1-1 6.32.0-1 6.11.2 6.32.0 PlasmaFusion
dpkg_case "style on Debian mid-upgrade (Qt 6.11.2+dfsg and 6.11.3+dfsg binaries) falls back to Breeze" \
  6.11.2+dfsg-8 6.32.0-1 6.11.2 6.32.0 Breeze 6.11.3+dfsg-1

# make_backup records prior widgetStyle in BACKUP/info alongside kdeglobals/kdedefaults.
home=$BASE/style-backup
mkdir -p "$home/state" "$home/xdg"
kwriteconfig6 --file "$home/xdg/kdeglobals" --group KDE --key widgetStyle Fusion
got=$(env -i PATH="$PATH" LC_ALL=C.UTF-8 HOME="$home" XDG_CONFIG_HOME="$home/xdg" bash -c '
  set -euo pipefail
  . "$1"
  CONFIG=$HOME/xdg STATE=$HOME/state VARIANT=Dark PREV_VERSION=0.6.0
  say() { :; }
  bus_json() { printf "{\"data\":[]}\n"; }
  bus() { printf "u 1\n"; }
  make_backup
  sed -n "s/^widgetstyle=//p" "$BACKUP/info"
  ' _ "$LIB" 2>&1) || got="(error:$?):$got"
if [ "$got" = Fusion ]; then
  PASS=$((PASS + 1)); echo "PASS make_backup records prior widgetStyle=Fusion in backup info"
else
  FAIL=$((FAIL + 1)); echo "FAIL make_backup widgetStyle record: $got"
fi

# Window decoration ABI guard before section 4 KWin reconfigure and section 8 deploy handoff (#305).
deco_case() { # DESC ABI_OK WAS_HELD HAS_AURORAE WANT_LIB WANT_DEFER
  local desc=$1 abi=$2 held=$3 aur=$4 want_lib=$5 want_defer=$6 home got lib defer
  home=$BASE/deco-$((PASS + FAIL))
  mkdir -p "$home/kdedefaults" "$home/state/gate" "$home/data" "$home/plugins/org.kde.kdecoration3"
  : >"$home/plugins/org.kde.kdecoration3/org.plasmafusion.decoration.so"
  case $aur in
    1) mkdir -p "$home/data/aurorae/themes/PlasmaFusionDark"; : >"$home/data/aurorae/themes/PlasmaFusionDark/metadata.desktop" ;;
    json) mkdir -p "$home/data/aurorae/themes/PlasmaFusionDark"; : >"$home/data/aurorae/themes/PlasmaFusionDark/metadata.json" ;;
  esac
  [ "$held" = 0 ] || printf 'decoration\tupdate\tkey\tkwinrc\torg.kde.kdecoration2\tlibrary\t-\t=org.kde.kwin.aurorae.v2\t=org.plasmafusion.decoration\n' >"$home/state/gate/off"
  kwriteconfig6 --file "$home/kdedefaults/kwinrc" --group org.kde.kdecoration2 --key library org.plasmafusion.decoration
  kwriteconfig6 --file "$home/kdedefaults/kwinrc" --group org.kde.kdecoration2 --key theme ""
  got=$(env -i PATH="$PATH" LC_ALL=C.UTF-8 HOME="$home" XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/kdedefaults" \
    XDG_DATA_DIRS="$home/data" QT_PLUGIN_PATH="$home/plugins" bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$HOME DATA=$HOME/data STATE=$HOME/state INSTALL= VARIANT=dark DRY=0 CHANGES=0
    DECO_WAS_HELD=0 DEFER_DECO_HOLD=0 DECO_FALLBACK_LIB="" DECO_FALLBACK_THEME=""
    decoration_held && DECO_WAS_HELD=1
    apply_decoration_after_lnf "$2" "$2" >/dev/null
    eff=$(kreadconfig6 --file kwinrc --group org.kde.kdecoration2 --key library --default unset)
    printf "%s %s\n" "$eff" "$DEFER_DECO_HOLD"
    ' _ "$LIB" "$abi" 2>&1) || got="(error:$?):$got"
  lib=${got%% *} defer=${got#* }
  if [ "$lib" = "$want_lib" ] && [ "$defer" = "$want_defer" ]; then
    PASS=$((PASS + 1)); echo "PASS $desc"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $desc: got '$got', want '$want_lib $want_defer'"
  fi
}
deco_case "decoration guard: matching ABI keeps compiled decoration" 1 0 1 org.plasmafusion.decoration 0
deco_case "decoration guard: stale ABI (unheld) writes Aurorae before reconfigure and defers hold" 0 0 1 org.kde.kwin.aurorae.v2 1
deco_case "decoration guard: stale ABI (already held) restores Aurorae without deferring hold" 0 1 1 org.kde.kwin.aurorae.v2 0
deco_case "decoration guard: stale ABI without Aurorae falls back to Breeze" 0 0 0 org.kde.breeze 1
deco_case "decoration guard: stale ABI ignores theme dir with only metadata.json" 0 0 json org.kde.breeze 1

# Section 8 DEFER_DECO_HOLD handoff: removes temporary override before deploy so gate deploy sees
# org.plasmafusion.decoration and records the hold; if deploy fails without writing, restores fallback.
for deco_s8 in hold fail; do
  home=$BASE/deco-s8-$deco_s8
  mkdir -p "$home/gate" "$home/data" "$home/kdedefaults"
  kwriteconfig6 --file "$home/kdedefaults/kwinrc" --group org.kde.kdecoration2 --key library org.plasmafusion.decoration
  kwriteconfig6 --file "$home/kwinrc" --group org.kde.kdecoration2 --key library org.kde.kwin.aurorae.v2
  kwriteconfig6 --file "$home/kwinrc" --group org.kde.kdecoration2 --key theme __aurorae__svg__PlasmaFusionDark
  cat >"$home/gate/plasma-fusion-gate.sh" <<'EOF'
set -euo pipefail
seen=$(kreadconfig6 --file kwinrc --group org.kde.kdecoration2 --key library --default unset)
printf '%s\n' "$seen" >"$HOME/seen"
if [ "$SCENARIO" = fail ]; then
  exit 1
fi
kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key library org.kde.kwin.aurorae.v2
kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key theme __aurorae__svg__PlasmaFusionDark
printf 'decoration\tupdate\tkey\n' >"$HOME/gate/off"
EOF
  env -i PATH="$PATH" LC_ALL=C.UTF-8 HOME="$home" XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/kdedefaults" \
    XDG_DATA_DIRS="$home/data" SCENARIO="$deco_s8" bash -c '
    set -euo pipefail
    . "$1"
    HERE=$HOME STATE=$HOME CONFIG=$HOME DATA=$HOME/data INSTALL= HELPER_DIRS=("$HOME")
    DRY=0 CHANGES=0 PREV_VERSION=1 CONFIG_VERSION=2 NAV_EFFECT=0
    DEFER_DECO_HOLD=1
    DECO_FALLBACK_LIB=org.kde.kwin.aurorae.v2
    DECO_FALLBACK_THEME=__aurorae__svg__PlasmaFusionDark
    systemctl() { :; }
    bus() { :; }
    system_data_path() { return 1; }
    . "$2" >/dev/null
    ' _ "$LIB" "$NAV_STEP" >/dev/null 2>&1 || true
  seen=$(cat "$home/seen" 2>/dev/null || echo missing)
  eff=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$home" XDG_CONFIG_DIRS="$home/kdedefaults" \
    kreadconfig6 --file kwinrc --group org.kde.kdecoration2 --key library --default unset)
  if [ "$seen" = org.plasmafusion.decoration ] && [ "$eff" = org.kde.kwin.aurorae.v2 ] &&
     { [ "$deco_s8" = fail ] || grep -q '^decoration' "$home/gate/off" 2>/dev/null; }; then
    PASS=$((PASS + 1)); echo "PASS decoration guard section 8 ($deco_s8): deploy saw compiled decoration and kept fallback"
  else
    FAIL=$((FAIL + 1)); echo "FAIL decoration guard section 8 ($deco_s8): seen=$seen eff=$eff"
  fi
done

echo "config-keys-unit: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
