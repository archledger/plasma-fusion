#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Undo tools/device/fusion-config.sh from one of its backups. Run it inside the same user
# session (terminal, or SSH with the session's DBUS_SESSION_BUS_ADDRESS and XDG_RUNTIME_DIR).
#
#   fusion-restore.sh [BACKUP_DIR | --latest | --list] [--dry-run]
#
# Without BACKUP_DIR it uses the newest backup taken while Plasma Fusion was not yet the
# Global Theme, i.e. the state before Plasma Fusion was first configured. --latest takes the
# newest backup of any kind (undo only the last run). --list shows the backups.
#
# It gives the changed shortcuts their old keys back (the Windows-style set of owner decision 6, the
# quick-settings, pen, Meta+N notification, Meta+V clipboard, Ctrl+Meta+Alt+V plain-text clipboard
# and Meta+Shift+T copy-text keys) and
# releases the keys of widgets that are not in the restored layout,
# renames the workspaces and removes the ones fusion-config.sh created, for that backup's run and every later one (each run
# records only what it changed itself), undoes the pen defaults of those runs
# (tools/pen/pen-defaults.sh --restore), stops the user services they started (plasma-fusion-powerfx
# gives the power-tier values back when it stops), tells KWin the on-screen keyboard setting of the
# backup, puts every backed-up file back (the layout with the desktop containment, plasmashellrc,
# kwinrc with the tablet script, fonts.conf and the text-rendering keys, the session env file, the
# user services and their links; files that did not exist are removed, among them the lock-screen
# drop-in of lockscreen-enable.sh), loads the blur effect unless the restored kwinrc turns it off,
# then reloads KWin and restarts plasmashell. The login check (docs/parts/gate.md) is removed with
# its env stub, notify unit and state unless the restored backup had it installed; its log stays.
# The installed Plasma Fusion packages, the Global Theme "My previous desktop" among them, stay
# installed. Log out and back in afterwards so every application, the lock screen and the splash
# screen use the restored settings.
set -euo pipefail

lock_restore() {
  mkdir -p -- "$1"
  exec 9>>"$1/setup-restore.lock"
  flock -xn 9 || { echo "Cannot lock $1/setup-restore.lock; retry after setup or restore." >&2; exit 1; }
}

shell_env=()
start_shell() {
  if [ -n "$SHELL_UNIT" ]; then
    systemctl --user start "$SHELL_UNIT"
  elif [ ${#shell_env[@]} -gt 0 ]; then
    env -i "${shell_env[@]}" setsid -f plasmashell 9>&- >/dev/null 2>&1
  else
    setsid -f plasmashell 9>&- >/dev/null 2>&1
  fi
}

restore_path() {
  case /$1/ in
    *//*|*/./*|*/../*) echo "Invalid restore path: $1" >&2; exit 1 ;;
  esac
}

require_source() {
  [[ -L $1 || ( -r $1 && ( -f $1 || -d $1 ) ) ]] ||
    { echo "Missing or unreadable backup entry: $1" >&2; exit 1; }
}

# Stage beside the destination so the final rename stays on one filesystem. Non-empty
# directories need a separate rename; keep the original if rolling it back also fails.
restore_copy() (
  local src=$1 dst=$2 publish=${3:-run} parent stage rc
  if [[ $DRY == 1 || $DRY == --dry-run ]]; then
    "$publish" cp -a "$src" "$dst"
    return
  fi
  parent=$(dirname -- "$dst") || exit
  mkdir -p -- "$parent" || exit
  stage=$(mktemp -d "$parent/.fusion-restore.XXXXXXXX") || exit
  trap 'if [[ ! -e $stage/old && ! -L $stage/old ]]; then rm -rf -- "$stage"; fi' EXIT
  cp -a -- "$src" "$stage/new" || exit
  if [[ $publish != run ]]; then
    "$publish" mv -T -- "$stage/new" "$dst"
    return
  fi
  if [[ -d $dst && ! -L $dst || -d $stage/new && ! -L $stage/new ]]; then
    if [[ -e $dst || -L $dst ]]; then
      mv -T -- "$dst" "$stage/old" || exit
      mv -T -- "$stage/new" "$dst" || {
        rc=$?
        mv -T -- "$stage/old" "$dst" || echo "Original retained at $stage/old" >&2
        exit "$rc"
      }
      rm -rf -- "$stage/old"
      return
    fi
  fi
  mv -T -- "$stage/new" "$dst"
)

# restore-profile.sh sources the shared restore functions.
if [[ ${BASH_SOURCE[0]} != "$0" ]]; then return 0; fi

STATE=${XDG_STATE_HOME:-$HOME/.local/state}/plasma-fusion
CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}
DATA=${XDG_DATA_HOME:-$HOME/.local/share}
GATE_STUB_REL=plasma-workspace/env/plasma-fusion-gate.sh
NOTIFY_COMPONENT=org.plasmafusion.notifications.desktop
COPYTEXT_COMPONENT=org.plasmafusion.copytext.desktop
CLIPBOARD_COMPONENT=org.plasmafusion.clipboard.desktop
PLAIN_CLIPBOARD_COMPONENT=org.plasmafusion.plain-clipboard.desktop
SHADOW_CSD_UUID_CHROMIUM=50467368-6164-4f77-8001-6368726f6d69
SHADOW_CSD_UUID_STEAM=50467368-6164-4f77-8002-737465616d63
SHADOW_CSD_UUIDS=("$SHADOW_CSD_UUID_CHROMIUM" "$SHADOW_CSD_UUID_STEAM")
HERE=$(cd "$(dirname "$0")" && pwd)
GATE_FILES=("$GATE_STUB_REL" systemd/user/plasma-fusion-gate-notify.service
  systemd/user/xdg-desktop-autostart.target.wants/plasma-fusion-gate-notify.service)
NOTIFICATIONS_FILES=(
  systemd/user/plasma-plasmashell.service.d/20-plasma-fusion-notifications.conf
  systemd/user/plasma-fusion-notifications-notify.service
  systemd/user/plasma-fusion-notifications-watch@.service
  systemd/user/xdg-desktop-autostart.target.wants/plasma-fusion-notifications-notify.service
)
DRY=0 PICK=first-foreign BACKUP=
command_name=fusion-restore.sh
if [[ ${PF_CLI_NAME:-} == "plasma-fusion restore" ]]; then command_name=$PF_CLI_NAME; fi
while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) DRY=1; shift; continue ;;
    -h|--help)
      sed -n '/^#   fusion-restore.sh/,/use the restored settings\.$/p' "$0" |
        sed "s/^# \\{0,1\\}//;s/^  fusion-restore\\.sh /  $command_name /"
      exit 0 ;;
    --latest|--list) ;;
    -*) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  if [[ -z $1 || $PICK != first-foreign ]]; then
    echo "Choose only one of BACKUP_DIR, --latest or --list." >&2
    exit 2
  fi
  case $1 in
    --latest|--list) PICK=${1#--} ;;
    *) BACKUP=$1 PICK=explicit ;;
  esac
  shift
done

die() { printf 'fusion-restore: %s\n' "$*" >&2; exit 1; }
note() { printf '  %s\n' "$*"; }
run() { if [ "$DRY" = 1 ]; then note "would: $*"; else "$@"; fi; }
bus() { busctl --user "$@"; }
bus_json() { busctl --user --json=short "$@"; }
has_name() { bus call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus NameHasOwner s "$1" 2>/dev/null | grep -q true; }
# Wait until plasmashell's CPU use has been low for a second: its start-up is over.
shell_settle() {
  local pid t0 t1 calm=0
  pid=$(bus call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s org.kde.plasmashell 2>/dev/null | awk '{print $2}')
  [ -n "$pid" ] && [ -r "/proc/$pid/stat" ] || return 0
  t0=$(sed 's/.*) //' "/proc/$pid/stat" 2>/dev/null | awk '{print $12 + $13}')
  for _ in $(seq 1 40); do
    sleep 0.5
    t1=$(sed 's/.*) //' "/proc/$pid/stat" 2>/dev/null | awk '{print $12 + $13}')
    [ -n "$t1" ] && [ -n "$t0" ] || return 0
    if [ $((t1 - t0)) -le $(($(getconf CLK_TCK) * 3 / 100)) ]; then
      calm=$((calm + 1))
      [ "$calm" -ge 2 ] && return 0
    else
      calm=0
    fi
    t0=$t1
  done
}
# Plasma Fusion's helper programs, found as fusion-config.sh finds them: the user's copy first,
# then a system package's.
HELPER_DIRS=("$HOME/.local/libexec/plasma-fusion" /usr/local/libexec/plasma-fusion /usr/libexec/plasma-fusion /usr/lib/plasma-fusion
  /run/current-system/sw/libexec/plasma-fusion)
helper_path() { # $1 program name: prints the first installed copy
  local d
  for d in "${HELPER_DIRS[@]}"; do
    [ -x "$d/$1" ] && { echo "$d/$1"; return 0; }
  done
  return 1
}
# A setting the running session follows, written as fusion-config.sh writes it
# (plasma-fusion-config-write, docs/parts/config-write.md): the installed helper, else the one in
# this source tree, else kwriteconfig6 --notify with the same arguments (still written; only the
# notification can be lost).
config_write() {
  local tool
  tool=$(helper_path plasma-fusion-config-write) || tool=$HERE/../../packages/config-write/plasma-fusion-config-write
  if [ -x "$tool" ]; then
    "$tool" "$@"
    return
  fi
  printf 'fusion-restore: plasma-fusion-config-write is not installed: written with kwriteconfig6\n' >&2
  kwriteconfig6 --notify "$@"
}

if [[ $PICK != list && $command_name == "plasma-fusion restore" &&
      ( -z ${DBUS_SESSION_BUS_ADDRESS:-} || -z ${XDG_RUNTIME_DIR:-} ) ]]; then
  die "run this in a terminal inside your Plasma session"
fi
if [[ $PICK != list && $DRY == 0 ]]; then lock_restore "$STATE"; fi
shopt -s nullglob
backups=("$STATE"/backup-*/)
shopt -u nullglob
if [ "$PICK" = list ]; then
  for b in "${backups[@]}"; do
    lnf=$(sed -n 's/^lookandfeel=//p' "$b/info")
    printf '%s  before: %s\n' "${b%/}" "${lnf:-<default>}"
  done
  exit 0
fi
if [ -z "$BACKUP" ]; then
  [ ${#backups[@]} -gt 0 ] || die "no backups in $STATE"
  if [ "$PICK" = latest ]; then
    BACKUP=${backups[-1]}
  else
    for b in "${backups[@]}"; do
      case $(sed -n 's/^lookandfeel=//p' "$b/info") in
        org.plasmafusion.*) ;;
        *) BACKUP=$b ;;
      esac
    done
    [ -n "$BACKUP" ] || BACKUP=${backups[-1]}
  fi
fi
BACKUP=${BACKUP%/}
[ -f "$BACKUP/manifest" ] && [ -f "$BACKUP/info" ] || die "$BACKUP is not a fusion-config.sh backup"
declare -A entries=()
while read -r kind rel || [[ -n $kind || -n $rel ]]; do
  restore_path "$rel"
  entry=${kind#present}
  entry=${entry#absent}/$rel
  [[ ! ${entries[$entry]+yes} ]] || die "duplicate manifest entry: $rel"
  entries[$entry]=1
  case $kind in
    present) require_source "$BACKUP/config/$rel" ;;
    present-file) require_source "$BACKUP/home/$rel" ;;
    present-data) require_source "$BACKUP/data/$rel" ;;
    present-home|absent-home)
      [[ $rel == .gtkrc-2.0 ]] || die "invalid home entry: $rel"
      if [[ $kind == present-home ]]; then require_source "$BACKUP/gtkrc-2.0"; fi ;;
    absent|absent-file|absent-data) ;;
    *) die "invalid manifest entry: $kind $rel" ;;
  esac
done <"$BACKUP/manifest"
desktops=$(python3 -c '
import json,sys
for d in json.load(open(sys.argv[1]))["data"]:
    print(d[1] + "\t" + d[2])' "$BACKUP/desktops.json")
lnf=$(sed -n 's/^lookandfeel=//p' "$BACKUP/info")
prev_widget_style=$(sed -n 's/^widgetstyle=//p' "$BACKUP/info" | head -n 1 || true)
echo "Restoring from $BACKUP (Global Theme before: ${lnf:-<default>})"
[ "$DRY" = 1 ] && echo "Dry run: nothing is changed."

# Backups taken after this one, newest first. Each run of fusion-config.sh records only the
# shortcuts and workspaces it changed itself (a later run can add one, such as the quick-settings
# Meta+N of a newer fusion-config.sh), and kglobalaccel and KWin keep those whatever files are put
# back, so their records are undone as well.
LATER=()
if [ "$(cd "$(dirname "$BACKUP")" && pwd -P)" = "$(cd "$STATE" 2>/dev/null && pwd -P)" ]; then
  for ((i = ${#backups[@]} - 1; i >= 0; i--)); do
    b=${backups[$i]%/}
    [[ "$(basename "$b")" > "$(basename "$BACKUP")" ]] && LATER+=("$b")
  done
fi
[ ${#LATER[@]} -eq 0 ] || echo "Also undoing the shortcuts and workspaces of ${#LATER[@]} later run(s)"

# Setup has always written all four records since it began saving config-version.
for b in "${LATER[@]}" "$BACKUP"; do
  [[ -f $b/info && -r $b/info ]] || die "cannot read $b/info"
  if grep -q '^config-version=' "$b/info"; then
    for journal in shortcuts created-desktops services rows; do
      [[ -f $b/$journal && -r $b/$journal && ! -L $b/$journal ]] ||
        die "missing or unreadable backup record: $b/$journal"
    done
  elif [[ $? != 1 ]]; then
    die "cannot read $b/info"
  fi
done

# 1. Shortcuts, newest change first, through kglobalaccel (it lives inside KWin and would
#    overwrite a restored kglobalshortcutsrc).
echo "Shortcuts"
for b in "${LATER[@]}" "$BACKUP"; do
  [ -s "$b/shortcuts" ] || continue
  tac "$b/shortcuts" | while IFS=$'\t' read -r comp action keys; do
    # shellcheck disable=SC2086
    set -- $keys
    note "$comp / $action -> ${keys:-none}"
    run bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel setForeignShortcut asai 4 "$comp" "$action" "" "" $# "$@"
  done
done

# The Meta+N notification, Meta+V clipboard and Ctrl+Meta+Alt+V plain-text clipboard components
# and the Meta+Shift+T copy-text component: their keys went back to none above, and Klipper's pop-up
# has Meta+V again; a component goes with its desktop file (restored below when the backup had
# it). A backup older than the component does not list its file: it did not exist then (only
# fusion-config.sh writes it), so it is removed here.
for comp in "$NOTIFY_COMPONENT" "$CLIPBOARD_COMPONENT" "${PLAIN_CLIPBOARD_COMPONENT:-org.plasmafusion.plain-clipboard.desktop}" "$COPYTEXT_COMPONENT"; do
  rel=.local/share/kglobalaccel/$comp
  drel=kglobalaccel/$comp
  if ! grep -qx "present-data $drel" "$BACKUP/manifest" && ! grep -qx "present-file $rel" "$BACKUP/manifest" &&
    [ -e "$DATA/kglobalaccel/$comp" ]; then
    note "$comp / _launch: unregistered"
    run bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel unregister ss "$comp" _launch >/dev/null 2>&1 || true
    if ! grep -qx "absent-data $drel" "$BACKUP/manifest" &&
      { [ "$DATA" != "$HOME/.local/share" ] || ! grep -qx "absent-file $rel" "$BACKUP/manifest"; }; then
      note "remove $DATA/$drel (made after this backup)"
      run rm -f "$DATA/kglobalaccel/$comp"
    fi
  fi
done

# 1b. Pen defaults (fusion-config.sh --pen), newest run first: each pen backup holds the values from
#     before its run; KWin reads them at once (pen-defaults.sh notifies it of each write).
PEN_TOOL=
for f in "$HERE/../pen/pen-defaults.sh" "$(dirname "$HERE")/pen/pen-defaults.sh"; do
  [ -f "$f" ] && { PEN_TOOL=$f; break; }
done
for b in "${LATER[@]}" "$BACKUP"; do
  [ -s "$b/pen-backup" ] || continue
  pb=$(head -n 1 "$b/pen-backup")
  [ -d "$pb" ] || { note "pen: backup $pb is gone (skipped)"; continue; }
  if [ -z "$PEN_TOOL" ]; then
    note "pen: tools/pen/pen-defaults.sh is missing; run it with --restore $pb by hand"
  elif [ "$DRY" = 1 ]; then
    note "would: pen-defaults.sh --restore $pb"
  else
    echo "Pen (from $pb)"
    bash "$PEN_TOOL" --restore "$pb" 2>&1 | sed 's/^/  /' || note "warning: pen-defaults.sh --restore failed"
  fi
done

# 1c. User services the runs started (plasma-fusion-powerfx gives the power-tier values back when
#     it stops: ExecStopPost=... --apply full). Stopped only in this session's own systemd manager;
#     without one, the service's program restores the values directly.
session_manager() {
  local addr
  [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] || return 1
  addr=$(systemctl --user show-environment 2>/dev/null | sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p')
  [ -n "$addr" ] && [ "$addr" = "$DBUS_SESSION_BUS_ADDRESS" ]
}
UNITS=()
for b in "${LATER[@]}" "$BACKUP"; do
  [ -f "$b/services" ] || continue
  while IFS=$'\t' read -r kind unit; do
    [ "$kind" = unit ] && [[ $unit =~ ^plasma-fusion-[a-z-]+\.service$ ]] || continue
    case " ${UNITS[*]} " in *" $unit "*) ;; *) UNITS+=("$unit") ;; esac
  done <"$b/services"
done
for unit in "${UNITS[@]}"; do
  grep -qx "present systemd/user/$unit" "$BACKUP/manifest" && grep -qx "present systemd/user/graphical-session.target.wants/$unit" "$BACKUP/manifest" && continue
  note "stop $unit"
  if session_manager; then
    run systemctl --user stop "$unit" 2>/dev/null || true
  elif [ "$unit" = plasma-fusion-powerfx.service ] && prog=$(helper_path plasma-fusion-powerfx); then
    run "$prog" --apply full || true
  fi
done

read_input_method() {
  local rc
  # kreadconfig6 also returns the default for unreadable files and directories.
  if [[ -e $1 && ( ! -f $1 || ! -r $1 ) ]]; then
    echo "fusion-restore: cannot read InputMethod from $1" >&2
    return 1
  fi
  kreadconfig6 --file "$1" --group Wayland --key InputMethod --default __plasma_fusion_unset__ || {
    rc=$?
    echo "fusion-restore: cannot read InputMethod from $1 (exit $rc)" >&2
    return "$rc"
  }
}

write_input_method() {
  if [ "$1" = __plasma_fusion_unset__ ]; then
    note "kwinrc [Wayland] InputMethod: removed (the system's default keyboard)"
    run config_write --file kwinrc --group Wayland --key InputMethod --delete
  else
    note "kwinrc [Wayland] InputMethod: ${1:-<empty>}"
    run config_write --file kwinrc --group Wayland --key InputMethod -- "$1"
  fi
}

# config-write only notifies KWin when the live value changes. Undo that change through
# the same writer if the staged kwinrc cannot be published or the old one cannot be removed.
restore_input_method() {
  local old_im cur_im rc
  old_im=$(read_input_method "$BACKUP/config/kwinrc") || return
  cur_im=$(read_input_method "$CONFIG/kwinrc") || return
  if [[ $old_im == "$cur_im" ]]; then
    run "$@"
    return
  fi
  write_input_method "$old_im" || return
  run "$@" || {
    rc=$?
    write_input_method "$cur_im" || echo "fusion-restore: kwinrc InputMethod rollback failed" >&2
    return "$rc"
  }
}

# 1e. The on-screen keyboard's terminal keys: Plasma Fusion's layouts out of the data directory, so
#     plasma-keyboard reads its own again (only a directory the tool built; docs/parts/keyboard.md).
if [ -e "$HOME/.local/share/plasma/keyboard/layouts/.plasma-fusion" ] &&
  prog=$(helper_path plasma-fusion-keyboard-keys); then
  note "on-screen keyboard: plasma-keyboard's own layouts again"
  run "$prog" remove || true
  # not "removed on request": a later fusion-config.sh run builds them again
  run rm -f "${XDG_STATE_HOME:-$HOME/.local/state}/plasma-fusion/keyboard-keys"
fi

# 1f. Familiar app icons: the drawn icons out of ~/.local/share/icons (any of the user's own icons
#     they replaced come back; docs/parts/app-icons.md). The service was stopped above.
if [ -e "$STATE/app-icons.json" ] &&
  prog=$(helper_path plasma-fusion-app-icons); then
  note "app icons: remove familiar icons"
  run "$prog" remove || die "app icons: removal failed; retry restore after fixing the error"
  run rm -f "$STATE/app-icons.json"
fi

# 2. Workspaces: remove the ones fusion-config.sh created, give the others their old names.
echo "Workspaces"
for b in "${LATER[@]}" "$BACKUP"; do
  [ -f "$b/created-desktops" ] || continue
  while read -r id; do
    [ -n "$id" ] || continue
    note "remove workspace $id"
    run bus call org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager removeDesktop s "$id"
  done <"$b/created-desktops"
done
while IFS=$'\t' read -r id name; do
  [[ -n $id ]] || continue
  note "workspace $id -> \"$name\""
  run bus call org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager setDesktopName ss "$id" "$name"
done <<<"$desktops"
if [ -s "$BACKUP/rows" ]; then
  run bus set-property org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager rows u "$(cat "$BACKUP/rows")"
fi

# 3. Configuration files. plasmashell writes its layout when it quits, so stop it first.
echo "Configuration files"
SHELL_UNIT=plasma-plasmashell.service
# Use the systemd unit only when it is this session's plasmashell (normal Plasma login).
shell_pid=$(bus call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s org.kde.plasmashell 2>/dev/null | awk '{print $2}')
unit_pid=$(systemctl --user show -p MainPID --value "$SHELL_UNIT" 2>/dev/null || true)
if [ "$DRY" = 0 ]; then
  if [ -n "$shell_pid" ] && [ "$shell_pid" = "$unit_pid" ]; then
    systemctl --user stop "$SHELL_UNIT"
    trap 'start_shell || true' EXIT
  else
    SHELL_UNIT=
    # Run from outside the session (SSH, no display), the new shell gets the old one's environment.
    if [ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] && [ -n "$shell_pid" ] && [ -r "/proc/$shell_pid/environ" ]; then
      mapfile -d '' shell_env <"/proc/$shell_pid/environ"
    fi
    if kquitapp6 plasmashell >/dev/null 2>&1; then trap 'start_shell || true' EXIT; fi
  fi
  sleep 2
fi
while read -r state path || [[ -n $state || -n $path ]]; do
  case $state in
    present)
      # kglobalshortcutsrc is restored through kglobalaccel above.
      [ "$path" = kglobalshortcutsrc ] && continue
      note "restore ~/.config/$path"
      if [[ $path == kwinrc ]]; then
        restore_copy "$BACKUP/config/$path" "$CONFIG/$path" restore_input_method
      else
        restore_copy "$BACKUP/config/$path" "$CONFIG/$path"
      fi
      ;;
    absent)
      [ "$path" = kglobalshortcutsrc ] && continue
      # -L too: a wants link whose unit was removed a line earlier no longer "exists".
      if [ -e "$CONFIG/$path" ] || [ -L "$CONFIG/$path" ]; then
        note "remove ~/.config/$path (it did not exist before)"
        if [[ $path == kwinrc ]]; then
          restore_input_method rm -f "${CONFIG:?}/$path"
        else
          run rm -rf "${CONFIG:?}/$path"
        fi
      fi
      ;;
    present-home)
      note "restore ~/$path"
      restore_copy "$BACKUP/gtkrc-2.0" "$HOME/$path"
      ;;
    absent-home)
      [ -e "$HOME/$path" ] && { note "remove ~/$path"; run rm -f "${HOME:?}/$path"; }
      ;;
    present-file)
      case $path in /* | *..*) continue ;; esac
      note "restore ~/$path"
      restore_copy "$BACKUP/home/$path" "$HOME/$path"
      ;;
    absent-file)
      case $path in /* | *..*) continue ;; esac
      if [ -e "$HOME/$path" ] || [ -L "$HOME/$path" ]; then
        if [ "$path" = ".icons/default/index.theme" ]; then
          if [ -f "$HOME/$path" ] && [ ! -L "$HOME/$path" ] &&
            grep -qF "# Managed by Plasma Fusion (fusion-config.sh)" "$HOME/$path" 2>/dev/null; then
            note "remove ~/$path (it did not exist before)"
            run rm -f "${HOME:?}/$path"
          else
            note "keep ~/$path (user-owned)"
          fi
        elif [ "$path" = ".local/bin/soffice" ] || [ "$path" = ".local/bin/libreoffice" ]; then
          _lo_raw=$(readlink "$HOME/$path" 2>/dev/null || true)
          _lo_res=$(readlink -f "$HOME/$path" 2>/dev/null || printf '%s' "$_lo_raw")
          _lo_owned=0
          if [ -L "$HOME/$path" ]; then
            for _lo_d in "$HOME/.local/libexec/plasma-fusion" \
              /usr/local/libexec/plasma-fusion /usr/libexec/plasma-fusion \
              /usr/lib/plasma-fusion /run/current-system/sw/libexec/plasma-fusion; do
              case $_lo_raw in "$_lo_d/plasma-fusion-libreoffice" | "$_lo_d/.plasma-fusion-libreoffice-wrapped") _lo_owned=1; break ;; esac
              case $_lo_res in "$_lo_d/plasma-fusion-libreoffice" | "$_lo_d/.plasma-fusion-libreoffice-wrapped") _lo_owned=1; break ;; esac
            done
            case $_lo_res in
              /nix/store/*-plasma-fusion-*/libexec/plasma-fusion/plasma-fusion-libreoffice | \
              /nix/store/*-plasma-fusion-*/libexec/plasma-fusion/.plasma-fusion-libreoffice-wrapped) _lo_owned=1 ;;
            esac
          fi
          if [ "$_lo_owned" = 1 ]; then
            note "remove ~/$path (it did not exist before)"
            run rm -f "${HOME:?}/$path"
          else
            note "keep ~/$path (user-owned)"
          fi
        else
          note "remove ~/$path (it did not exist before)"
          run rm -rf "${HOME:?}/$path"
        fi
      fi
      ;;
    present-data)
      case $path in /* | *..*) continue ;; esac
      note "restore $DATA/$path"
      restore_copy "$BACKUP/data/$path" "$DATA/$path"
      ;;
    absent-data)
      case $path in /* | *..*) continue ;; esac
      if [ -e "$DATA/$path" ] || [ -L "$DATA/$path" ]; then
        note "remove $DATA/$path (it did not exist before)"
        run rm -rf "${DATA:?}/$path"
      fi
      ;;
  esac
done <"$BACKUP/manifest"

cur_ws=
if [ "$DRY" = 0 ]; then
  cur_ws=$(kreadconfig6 --file "$CONFIG/kdeglobals" --group KDE --key widgetStyle 2>/dev/null || true)
  [ -n "$cur_ws" ] || cur_ws=$(kreadconfig6 --file "$CONFIG/kdedefaults/kdeglobals" --group KDE --key widgetStyle 2>/dev/null || true)
else
  if grep -qx "present kdeglobals" "$BACKUP/manifest"; then
    cur_ws=$(kreadconfig6 --file "$BACKUP/config/kdeglobals" --group KDE --key widgetStyle 2>/dev/null || true)
  fi
  if [ -z "$cur_ws" ]; then
    if grep -qx "present kdedefaults" "$BACKUP/manifest"; then
      cur_ws=$(kreadconfig6 --file "$BACKUP/config/kdedefaults/kdeglobals" --group KDE --key widgetStyle 2>/dev/null || true)
    elif ! grep -qx "absent kdedefaults" "$BACKUP/manifest"; then
      cur_ws=$(kreadconfig6 --file "$CONFIG/kdedefaults/kdeglobals" --group KDE --key widgetStyle 2>/dev/null || true)
    fi
  fi
fi
if [ -n "$prev_widget_style" ]; then
  if [ "$cur_ws" != "$prev_widget_style" ]; then
    note "restore [KDE] widgetStyle=$prev_widget_style"
    run kwriteconfig6 --file "$CONFIG/kdeglobals" --group KDE --key widgetStyle "$prev_widget_style"
  fi
elif [ "$cur_ws" = PlasmaFusion ]; then
  note "clear [KDE] widgetStyle=PlasmaFusion (fallback to Breeze)"
  run kwriteconfig6 --file "$CONFIG/kdeglobals" --group KDE --key widgetStyle Breeze
fi

# 3a. Widget shortcuts left on widgets the restored layout does not have. kglobalaccel keeps a
#     widget's "activate widget N" action and its key after the widget is gone; the records above
#     give back only the keys fusion-config.sh gave, not those of the settings module's "Reset
#     Fusion layout" (Meta+A for the rebuilt quick settings) or of widgets a layout rebuild
#     dropped. Such a key would stay taken by nothing. The restored layout is read now, before
#     plasmashell starts with it.
echo "Widget shortcuts"
# A dry run restored nothing: it reads the layout the restore would put back.
layout=$CONFIG/plasma-org.kde.plasma.desktop-appletsrc
if [ "$DRY" = 1 ]; then
  layout=$BACKUP/config/plasma-org.kde.plasma.desktop-appletsrc
  grep -qx "absent plasma-org.kde.plasma.desktop-appletsrc" "$BACKUP/manifest" && layout=
fi
names=$(bus call org.kde.kglobalaccel /component/plasmashell org.kde.kglobalaccel.Component shortcutNames 2>/dev/null |
  python3 -c '
import shlex, sys
words = shlex.split(sys.stdin.read())
for w in words[2:] if words[:1] == ["as"] else []:
    if w.startswith("activate widget ") and w[16:].isdigit():
        print(w[16:])' 2>/dev/null || true)
for wid in $names; do
  [ -n "$layout" ] && [ -s "$layout" ] && grep -Eq "^\[Containments\]\[$wid\]|^\[Containments\]\[[0-9]+\]\[Applets\]\[$wid\]" "$layout" && continue
  note "plasmashell / activate widget $wid: unregistered (no such widget in the restored layout)"
  run bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel unregister ss plasmashell "activate widget $wid" >/dev/null 2>&1 || true
done

# 3b. The login check. Backups made before it existed do not list its files, so it goes whenever
#     the restored state does not have its stub; its records are moot once the files are back.
GATE_REMOVED=0
if ! grep -qx "present $GATE_STUB_REL" "$BACKUP/manifest"; then
  for path in "${GATE_FILES[@]}"; do
    if [ -e "$CONFIG/$path" ] || [ -L "$CONFIG/$path" ]; then
      note "remove ~/.config/$path (login check)"
      run rm -f "${CONFIG:?}/$path"
      GATE_REMOVED=1
    fi
  done
  if [ -d "$DATA/plasma-fusion/gate" ]; then
    note "remove $DATA/plasma-fusion/gate (login check)"
    run rm -rf "${DATA:?}/plasma-fusion/gate"
    GATE_REMOVED=1
  fi
  if [ -d "$STATE/gate" ]; then
    note "remove $STATE/gate (the login check's records; gate.log stays)"
    run rm -rf "${STATE:?}/gate"
    GATE_REMOVED=1
  fi
  if [ "$DRY" = 0 ]; then
    for d in plasma-workspace/env plasma-workspace systemd/user/xdg-desktop-autostart.target.wants; do
      rmdir --ignore-fail-on-non-empty "$CONFIG/$d" 2>/dev/null || true
    done
    [ "$GATE_REMOVED" = 0 ] || printf '%s restore: login check removed by fusion-restore.sh (%s)\n' \
      "$(date +%Y-%m-%dT%H:%M:%S%z)" "$BACKUP" >>"$STATE/gate.log" 2>/dev/null || true
  fi
fi

# 3c. The notification gate is scoped to the managed files. Old backups have no manifest rows
# for them. The records describe a previous shell and package set, not settings to restore.
NOTIFICATIONS_RELOAD=0
if [ -e "$STATE/notifications" ] || [ -L "$STATE/notifications" ]; then NOTIFICATIONS_RELOAD=1; fi
for path in "${NOTIFICATIONS_FILES[@]}"; do
  if grep -xqF "present $path" "$BACKUP/manifest" || grep -xqF "absent $path" "$BACKUP/manifest" ||
      [ -e "$CONFIG/$path" ] || [ -L "$CONFIG/$path" ]; then
    NOTIFICATIONS_RELOAD=1
  fi
done
if [ "$NOTIFICATIONS_RELOAD" = 1 ]; then
  if [ "$DRY" = 0 ] && session_manager; then
    systemctl --user stop plasma-fusion-notifications-notify.service \
      'plasma-fusion-notifications-watch@*.service' 2>/dev/null || true
  fi
  for path in "${NOTIFICATIONS_FILES[@]}"; do
    grep -xqF "present $path" "$BACKUP/manifest" && continue
    if [ -e "$CONFIG/$path" ] || [ -L "$CONFIG/$path" ]; then
      run rm -f -- "$CONFIG/$path"
    fi
  done
  if [ -e "$STATE/notifications" ] || [ -L "$STATE/notifications" ]; then
    run rm -rf -- "$STATE/notifications"
  fi
fi

# 3d. Compatibility fallbacks (docs/parts/compat.md):
#     - Remove Fusion-managed ~/.icons/default/index.theme if added after an older backup whose
#       manifest did not track it.
#     - Undo opt-in Flatpak user overrides recorded by fusion-config.sh --flatpak / --no-flatpak.
flatpak_remove_entries() { # FILE DRY ENTRY...
  python3 - "$@" <<'PY'
import os
import sys
import tempfile

path = sys.argv[1]
dry = sys.argv[2] == "1"
remove_set = set(sys.argv[3:])
if not remove_set or not os.path.exists(path):
    sys.exit(2)

try:
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = fh.readlines()
except OSError as exc:
    print(f"flatpak overrides error: {exc}", file=sys.stderr)
    sys.exit(1)

sections = []
cur_header = None
cur_body = []
for line in lines:
    s = line.strip()
    if s.startswith("[") and s.endswith("]"):
        sections.append((cur_header, cur_body))
        cur_header = line
        cur_body = []
    else:
        cur_body.append(line)
sections.append((cur_header, cur_body))

changed = False
new_sections = []
for header, body in sections:
    if header is not None and header.strip() == "[Context]":
        new_body = []
        for line in body:
            s = line.strip()
            if not s.startswith("#") and "=" in line:
                key, val = line.split("=", 1)
                if key.strip() == "filesystems":
                    toks = [t.strip() for t in val.strip().split(";") if t.strip()]
                    kept = [t for t in toks if t not in remove_set]
                    if len(kept) != len(toks):
                        changed = True
                        if kept:
                            new_body.append("filesystems=" + ";".join(kept) + ";\n")
                        continue
            new_body.append(line)
        if not any(line.strip() for line in new_body):
            continue
        new_sections.append((header, new_body))
    else:
        new_sections.append((header, body))

if not changed:
    sys.exit(2)

out = []
for header, body in new_sections:
    if header is not None:
        out.append(header)
    out.extend(body)

while out and not out[0].strip():
    out.pop(0)
while len(out) >= 2 and not out[-1].strip() and not out[-2].strip():
    out.pop()

if not any(line.strip() for line in out):
    if not dry:
        try:
            os.remove(path)
        except OSError as exc:
            print(f"flatpak overrides error: {exc}", file=sys.stderr)
            sys.exit(1)
    print("removed-file")
    sys.exit(0)

if not dry:
    try:
        mode = os.stat(path).st_mode & 0o7777
        fd, tmp = tempfile.mkstemp(prefix=".global.", dir=os.path.dirname(path) or ".")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.writelines(out)
            os.chmod(tmp, mode)
            os.replace(tmp, path)
        except Exception:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
    except OSError as exc:
        print(f"flatpak overrides error: {exc}", file=sys.stderr)
        sys.exit(1)
print("updated")
sys.exit(0)
PY
}

# Surgically re-add specific filesystems= tokens into a Flatpak global override file while keeping
# unrelated edits and never overwriting existing user rw/ro/create or negated "!" rules for the
# same base path. Prints status ("created" or "updated") on line 1 followed by the added entries
# and exits 0 on change, exits 2 when every base path is already covered, or exits 1 on I/O error.
flatpak_add_entries() { # FILE DRY ENTRY...
  python3 - "$@" <<'PY'
import os
import sys
import tempfile

path = sys.argv[1]
dry = sys.argv[2] == "1"
want = [a for a in sys.argv[3:] if a]
if not want:
    sys.exit(2)


def base_path(entry):
    e = entry[1:] if entry.startswith("!") else entry
    for suffix in (":ro", ":rw", ":create"):
        if e.endswith(suffix):
            e = e[: -len(suffix)]
            break
    return e


existed = os.path.exists(path)
if existed:
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            lines = fh.readlines()
    except OSError as exc:
        print(f"flatpak overrides error: {exc}", file=sys.stderr)
        sys.exit(1)
else:
    lines = []

existing = []
in_context = False
for raw in lines:
    s = raw.strip()
    if s.startswith("[") and s.endswith("]"):
        in_context = s == "[Context]"
        continue
    if in_context and not s.startswith("#") and "=" in raw:
        key, val = raw.split("=", 1)
        if key.strip() == "filesystems":
            existing.extend(t.strip() for t in val.strip().split(";") if t.strip())

covered = {base_path(tok) for tok in existing}
to_add = [entry for entry in want if base_path(entry) not in covered]
if not to_add:
    sys.exit(2)

out = []
in_context = False
found_context = False
found_fs = False
for line in lines:
    s = line.strip()
    if s.startswith("[") and s.endswith("]"):
        if in_context and not found_fs:
            out.append("filesystems=" + ";".join(to_add) + ";\n")
            found_fs = True
        in_context = s == "[Context]"
        if in_context:
            found_context = True
        out.append(line)
        continue
    if in_context and not s.startswith("#") and "=" in line:
        key, val = line.split("=", 1)
        if key.strip() == "filesystems" and not found_fs:
            toks = [t.strip() for t in val.strip().split(";") if t.strip()]
            toks.extend(to_add)
            out.append("filesystems=" + ";".join(toks) + ";\n")
            found_fs = True
            continue
    out.append(line)

if in_context and not found_fs:
    if out and not out[-1].endswith("\n"):
        out[-1] += "\n"
    out.append("filesystems=" + ";".join(to_add) + ";\n")
elif not found_context:
    if out:
        if not out[-1].endswith("\n"):
            out[-1] += "\n"
        if out[-1].strip():
            out.append("\n")
    out.append("[Context]\n")
    out.append("filesystems=" + ";".join(to_add) + ";\n")

if not dry:
    try:
        parent = os.path.dirname(path) or "."
        os.makedirs(parent, exist_ok=True)
        mode = (os.stat(path).st_mode & 0o7777) if existed else 0o644
        fd, tmp = tempfile.mkstemp(prefix=".global.", dir=parent)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.writelines(out)
            os.chmod(tmp, mode)
            os.replace(tmp, path)
        except Exception:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
    except OSError as exc:
        print(f"flatpak overrides error: {exc}", file=sys.stderr)
        sys.exit(1)

print("updated" if existed else "created")
for entry in to_add:
    print(entry)
sys.exit(0)
PY
}

restore_flatpak_overrides() {
  local b global=$DATA/flatpak/overrides/global state_file=$STATE/flatpak-overrides
  local action existed after_absent rc res status entry rollback_ok
  local -a added removed readded cur next
  for b in "${LATER[@]}" "$BACKUP"; do
    [ -f "$b/flatpak-overrides" ] || continue
    action=$(sed -n 's/^action=//p' "$b/flatpak-overrides" | head -n 1)
    existed=$(sed -n 's/^existed=//p' "$b/flatpak-overrides" | head -n 1)
    after_absent=$(sed -n 's/^after_absent=//p' "$b/flatpak-overrides" | head -n 1)
    mapfile -t added < <(sed -n 's/^added=//p' "$b/flatpak-overrides")
    mapfile -t removed < <(sed -n 's/^removed=//p' "$b/flatpak-overrides")
    rollback_ok=0
    readded=()
    if { [ "$existed" = 0 ] || [ -f "$b/flatpak-global.before" ]; } &&
      { { [ -f "$b/flatpak-global.after" ] && [ -f "$global" ] && cmp -s "$b/flatpak-global.after" "$global"; } ||
        { [ "$after_absent" = 1 ] && [ ! -e "$global" ]; }; }; then
      if [ "$existed" = 1 ] && [ -f "$b/flatpak-global.before" ]; then
        note "restore $global"
        if restore_copy "$b/flatpak-global.before" "$global"; then
          rollback_ok=1
          readded=("${removed[@]}")
        else
          note "warning: could not restore $global (Flatpak ownership state unchanged)"
        fi
      elif [ "$existed" = 0 ] && [ -e "$global" ]; then
        note "remove $global (it did not exist before --flatpak)"
        if run rm -f "$global"; then
          rollback_ok=1
        else
          note "warning: could not remove $global (Flatpak ownership state retained)"
        fi
      elif [ "$existed" = 0 ]; then
        rollback_ok=1
      fi
    elif [ "$action" = enable ] && [ ${#added[@]} -gt 0 ]; then
      if [ ! -e "$global" ]; then
        rollback_ok=1
      else
        rc=0
        res=$(flatpak_remove_entries "$global" "$DRY" "${added[@]}") || rc=$?
        if [ "$rc" = 0 ]; then
          rollback_ok=1
          if [ "$DRY" = 1 ]; then
            note "would remove Plasma Fusion Flatpak overrides from $global ($res)"
          else
            note "removed Plasma Fusion Flatpak overrides from $global ($res)"
          fi
        elif [ "$rc" = 2 ]; then
          rollback_ok=1
        else
          note "warning: could not remove Plasma Fusion Flatpak overrides from $global (exit $rc; ownership state retained)"
        fi
      fi
    elif [ "$action" = disable ] && [ ${#removed[@]} -gt 0 ]; then
      rc=0
      res=$(flatpak_add_entries "$global" "$DRY" "${removed[@]}") || rc=$?
      if [ "$rc" = 0 ]; then
        rollback_ok=1
        status=${res%%$'\n'*}
        if [[ $res == *$'\n'* ]]; then
          mapfile -t readded <<<"${res#*$'\n'}"
        fi
        if [ "$DRY" = 1 ]; then
          note "would restore Plasma Fusion Flatpak overrides in $global ($status)"
        else
          note "restored Plasma Fusion Flatpak overrides in $global ($status)"
        fi
      elif [ "$rc" = 2 ]; then
        rollback_ok=1
      else
        note "warning: could not restore Plasma Fusion Flatpak overrides in $global (exit $rc; ownership state unchanged)"
      fi
    fi
    if [ "$DRY" = 0 ] && [ "$rollback_ok" = 1 ]; then
      if [ "$action" = enable ] && [ ${#added[@]} -gt 0 ] && [ -f "$state_file" ]; then
        mapfile -t cur <"$state_file"
        next=()
        for entry in "${cur[@]}"; do
          [ -n "$entry" ] || continue
          local drop=0 target
          for target in "${added[@]}"; do
            [ "$entry" = "$target" ] && { drop=1; break; }
          done
          [ "$drop" = 0 ] && next+=("$entry")
        done
        if [ ${#next[@]} -eq 0 ]; then
          rm -f "$state_file"
        else
          printf '%s\n' "${next[@]}" >"$state_file"
        fi
      elif [ "$action" = disable ] && [ ${#readded[@]} -gt 0 ]; then
        cur=()
        [ ! -f "$state_file" ] || mapfile -t cur <"$state_file"
        next=()
        for entry in "${cur[@]}" "${readded[@]}"; do
          [ -n "$entry" ] || continue
          case " ${next[*]} " in *" $entry "*) ;; *) next+=("$entry") ;; esac
        done
        if [ ${#next[@]} -gt 0 ]; then
          mkdir -p "$STATE"
          printf '%s\n' "${next[@]}" >"$state_file"
        fi
      fi
      rmdir --ignore-fail-on-non-empty "$DATA/flatpak/overrides" "$DATA/flatpak" 2>/dev/null || true
    fi
  done
}

shadow_csd_remove_rules() { # FILE DRY UUID...
  python3 - "$@" <<'PY'
import os
import sys
import tempfile

path = sys.argv[1]
dry = sys.argv[2] == "1"
remove_set = set(u for u in sys.argv[3:] if u)
if not remove_set:
    sys.exit(2)
if os.path.islink(path):
    print(f"shadow-csd rules error: {path} is a symbolic link", file=sys.stderr)
    sys.exit(1)
if not os.path.exists(path):
    sys.exit(2)
if not os.path.isfile(path):
    print(f"shadow-csd rules error: {path} is not a regular file", file=sys.stderr)
    sys.exit(1)

try:
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = fh.readlines()
except OSError as exc:
    print(f"shadow-csd rules error: {exc}", file=sys.stderr)
    sys.exit(1)


def section_name(header):
    s = header.strip()
    if not (s.startswith("[") and s.endswith("]")):
        return None
    while s.endswith("]") and "[$" in s:
        idx = s.rfind("[$")
        if idx <= 0:
            break
        s = s[:idx]
    if s.startswith("[") and s.endswith("]"):
        return s[1:-1]
    return None


sections = []
cur_header = None
cur_body = []
for line in lines:
    s = line.strip()
    if s.startswith("[") and s.endswith("]"):
        sections.append((cur_header, cur_body))
        cur_header = line
        cur_body = []
    else:
        cur_body.append(line)
sections.append((cur_header, cur_body))

def has_inherited_order():
    cfg_home = os.path.dirname(os.path.abspath(path))
    dirs = [os.path.join(cfg_home, "kdedefaults")]
    raw_xdg = os.environ.get("XDG_CONFIG_DIRS") or "/etc/xdg"
    for d in raw_xdg.split(":"):
        d = d.rstrip("/") or ("/" if d.startswith("/") else "")
        if d and d != cfg_home and d not in dirs:
            dirs.append(d)
    for d in dirs:
        layer = os.path.join(d, "kwinrulesrc")
        if not os.path.isfile(layer):
            continue
        try:
            with open(layer, encoding="utf-8", errors="replace") as fh:
                layer_lines = fh.readlines()
        except OSError:
            continue
        cur_sec = None
        layer_order = None
        layer_deleted = False
        has_group = False
        has_rules = False
        for ln in layer_lines:
            st = ln.strip()
            if st.startswith("[") and st.endswith("]"):
                cur_sec = section_name(ln)
                if cur_sec and cur_sec != "General" and not cur_sec.startswith("$") and cur_sec not in remove_set:
                    has_group = True
                continue
            if cur_sec != "General" or not st or st.startswith("#"):
                continue
            k = ln.split("=", 1)[0].strip() if "=" in ln else st
            if k.startswith("Order[$") and k.endswith("]") and "d" in k[7:-1]:
                layer_deleted = True
                layer_order = None
                continue
            if "=" not in ln:
                continue
            _, v = ln.split("=", 1)
            if k == "Order":
                layer_order = [t.strip() for t in v.strip().split(",") if t.strip() and t.strip() not in remove_set]
                layer_deleted = False
            elif k == "rules":
                if any(t.strip() and t.strip() not in remove_set for t in v.strip().split(",")):
                    has_rules = True
        if layer_deleted:
            return False
        if layer_order is not None:
            return bool(layer_order)
        if has_rules or has_group:
            return True
    return False


has_remaining_local = any(
    header is not None
    and (nm := section_name(header))
    and nm != "General"
    and not nm.startswith("$")
    and nm not in remove_set
    for header, _ in sections
)
removed_ids = []
new_sections = []
for header, body in sections:
    if header is None:
        if body:
            new_sections.append((header, body))
        continue
    name = section_name(header)
    if name in remove_set:
        if name not in removed_ids:
            removed_ids.append(name)
        continue
    if name == "General":
        new_body = []
        for line in body:
            s = line.strip()
            if not s.startswith("#") and "=" in line:
                key, val = line.split("=", 1)
                k = key.strip()
                if k in ("Order", "rules"):
                    toks = [t.strip() for t in val.strip().split(",") if t.strip()]
                    kept = []
                    for tok in toks:
                        if tok in remove_set:
                            if tok not in removed_ids:
                                removed_ids.append(tok)
                        else:
                            kept.append(tok)
                    if len(kept) != len(toks):
                        if kept:
                            new_body.append(f"{k}=" + ",".join(kept) + "\n")
                        elif k == "Order" and (has_remaining_local or has_inherited_order()):
                            new_body.append(f"{k}=\n")
                        continue
            new_body.append(line)
        if not any(ln.strip() for ln in new_body):
            continue
        new_sections.append((header, new_body))
    else:
        new_sections.append((header, body))

if not removed_ids:
    sys.exit(2)

out = []
for idx, (header, body) in enumerate(new_sections):
    if idx > 0 and header is not None:
        if out and not out[-1].endswith("\n"):
            out[-1] += "\n"
        if out and out[-1].strip():
            out.append("\n")
    if header is not None:
        out.append(header)
    out.extend(body)

while out and not out[0].strip():
    out.pop(0)
while len(out) >= 2 and not out[-1].strip() and not out[-2].strip():
    out.pop()

if not any(ln.strip() for ln in out):
    if not dry:
        try:
            os.remove(path)
        except OSError as exc:
            print(f"shadow-csd rules error: {exc}", file=sys.stderr)
            sys.exit(1)
    print("removed-file")
    for uid in removed_ids:
        print(uid)
    sys.exit(0)

if not dry:
    try:
        mode = os.stat(path).st_mode & 0o7777
        fd, tmp = tempfile.mkstemp(prefix=".kwinrulesrc.", dir=os.path.dirname(path) or ".")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.writelines(out)
            os.chmod(tmp, mode)
            os.replace(tmp, path)
        except Exception:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
    except OSError as exc:
        print(f"shadow-csd rules error: {exc}", file=sys.stderr)
        sys.exit(1)

print("updated")
for uid in removed_ids:
    print(uid)
sys.exit(0)
PY
}

# Surgically re-add specified managed UUIDs to kwinrulesrc at the END of Order= (and existing
# Surgically re-add or restore specified managed UUIDs in kwinrulesrc while preserving all user
# rules. When REPLACE=0 (undoing --no-shadow-csd), appends missing UUIDs to the end of [General]
# Order= (and non-empty legacy rules= if present), preferring verbatim blocks from BEFORE_FILE.
# When REPLACE=1 (undoing --shadow-csd updates to pre-existing rules), replaces those groups
# verbatim from BEFORE_FILE and restores their relative position in Order=/rules=.
# Exits 0 on change ("created" or "updated" + affected UUIDs), 2 when unchanged, 1 on error.
shadow_csd_add_rules() { # FILE DRY BEFORE_FILE REPLACE UUID...
  python3 - "$@" <<'PY'
import os
import sys
import tempfile

path = sys.argv[1]
dry = sys.argv[2] == "1"
before_path = sys.argv[3]
replace = sys.argv[4] == "1"
want = [u for u in sys.argv[5:] if u]
if not want:
    sys.exit(2)

CANONICAL = dict([
    (
        "50467368-6164-4f77-8001-6368726f6d69",
        [
            "Description=Plasma Fusion: Drop shadow for Chromium browsers\n",
            "Enabled=true\n",
            "decorationpolicy=shadow\n",
            "decorationpolicyrule=2\n",
            "hastransientparent=false\n",
            "hastransientparentmatch=1\n",
            "types=1\n",
            r"wmclass=(?i)^(google-chrome(-stable|-beta|-unstable|-dev|-canary)?|com\\.google\\.Chrome|chromium(-browser|-freeworld|-beta|-dev)?|org\\.chromium\\.Chromium|brave-browser(-beta|-nightly)?|com\\.brave\\.Browser|microsoft-edge(-stable|-beta|-dev|-canary)?|com\\.microsoft\\.Edge|vivaldi(-stable|-snapshot)?|com\\.vivaldi\\.Vivaldi|(chrome|chromium|chromium-browser|brave|msedge|vivaldi)-[a-p]{32}(-[A-Za-z0-9_.-]+)?)$"
            + "\n",
            "wmclasscomplete=false\n",
            "wmclassmatch=3\n",
        ],
    ),
    (
        "50467368-6164-4f77-8002-737465616d63",
        [
            "Description=Plasma Fusion: Drop shadow for Steam\n",
            "Enabled=true\n",
            "decorationpolicy=shadow\n",
            "decorationpolicyrule=2\n",
            "hastransientparent=false\n",
            "hastransientparentmatch=1\n",
            "types=1\n",
            r"wmclass=(?i)^(steam|steamwebhelper|com\\.valvesoftware\\.Steam)$" + "\n",
            "wmclasscomplete=false\n",
            "wmclassmatch=3\n",
        ],
    ),
])


def section_name(header):
    s = header.strip()
    if not (s.startswith("[") and s.endswith("]")):
        return None
    while s.endswith("]") and "[$" in s:
        idx = s.rfind("[$")
        if idx <= 0:
            break
        s = s[:idx]
    if s.startswith("[") and s.endswith("]"):
        return s[1:-1]
    return None


def parse_sections(lines):
    secs = []
    cur_h = None
    cur_b = []
    for ln in lines:
        s = ln.strip()
        if s.startswith("[") and s.endswith("]"):
            secs.append((cur_h, cur_b))
            cur_h = ln
            cur_b = []
        else:
            cur_b.append(ln)
    secs.append((cur_h, cur_b))
    return secs


def split_csv(val):
    return [t.strip() for t in val.strip().split(",") if t.strip()]


before_blocks = {}
before_order = []
has_before_order = False
before_order_deleted = False
before_loaded = False
before_rules = []
before_section_order = []
if before_path:
    if not os.path.isfile(before_path):
        if replace:
            print(f"shadow-csd rules error: backup snapshot {before_path} is missing", file=sys.stderr)
            sys.exit(1)
    else:
        try:
            with open(before_path, encoding="utf-8", errors="replace") as fh:
                before_loaded = True
                for h, b in parse_sections(fh.readlines()):
                    if h is None:
                        continue
                    nm = section_name(h)
                    if nm == "General":
                        for ln in b:
                            s = ln.strip()
                            if s.startswith("#") or not s:
                                continue
                            key = ln.split("=", 1)[0].strip() if "=" in ln else s
                            if key.startswith("Order[$") and key.endswith("]") and "d" in key[7:-1]:
                                has_before_order = False
                                before_order_deleted = True
                                before_order = []
                                continue
                            if "=" not in ln:
                                continue
                            _, val = ln.split("=", 1)
                            if key == "Order":
                                has_before_order = True
                                before_order_deleted = False
                                before_order.extend(split_csv(val))
                            elif key == "rules":
                                before_rules.extend(split_csv(val))
                    elif nm:
                        if not nm.startswith("$") and nm not in before_section_order:
                            before_section_order.append(nm)
                        if nm in want:
                            trimmed = list(b)
                            while trimmed and not trimmed[-1].strip():
                                trimmed.pop()
                            hdr = h if h.endswith("\n") else h + "\n"
                            before_blocks[nm] = (hdr, trimmed)
        except OSError as exc:
            if replace:
                print(f"shadow-csd rules error: {exc}", file=sys.stderr)
                sys.exit(1)
elif replace:
    print("shadow-csd rules error: backup snapshot path is required for replace", file=sys.stderr)
    sys.exit(1)

if replace:
    target_ids = [u for u in want if u in before_blocks]
    if not target_ids:
        print("shadow-csd rules error: backup snapshot does not contain modified rule(s)", file=sys.stderr)
        sys.exit(1)
else:
    target_ids = list(want)

if os.path.islink(path):
    print(f"shadow-csd rules error: {path} is a symbolic link", file=sys.stderr)
    sys.exit(1)
existed = os.path.exists(path)
if existed:
    if not os.path.isfile(path):
        print(f"shadow-csd rules error: {path} is not a regular file", file=sys.stderr)
        sys.exit(1)
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            orig_text = fh.read()
    except OSError as exc:
        print(f"shadow-csd rules error: {exc}", file=sys.stderr)
        sys.exit(1)
    sections = parse_sections(orig_text.splitlines(keepends=True))
else:
    orig_text = ""
    sections = []

existing_groups = set()
current_section_order = []
existing_order = []
has_existing_order = False
local_order_deleted = False
existing_rules = []
other_groups = []
for h, b in sections:
    if h is None:
        continue
    nm = section_name(h)
    if nm == "General":
        for ln in b:
            s = ln.strip()
            if s.startswith("#") or not s:
                continue
            key = ln.split("=", 1)[0].strip() if "=" in ln else s
            if key.startswith("Order[$") and key.endswith("]") and "d" in key[7:-1]:
                local_order_deleted = True
                has_existing_order = False
                existing_order = []
                continue
            if "=" not in ln:
                continue
            _, val = ln.split("=", 1)
            if key == "Order":
                has_existing_order = True
                local_order_deleted = False
                existing_order.extend(split_csv(val))
            elif key == "rules":
                existing_rules.extend(split_csv(val))
    elif nm:
        existing_groups.add(nm)
        if not nm.startswith("$"):
            if nm not in current_section_order:
                current_section_order.append(nm)
            if nm not in target_ids and nm not in other_groups:
                other_groups.append(nm)

if replace:
    to_add = list(target_ids)
else:
    to_add = [u for u in target_ids if u not in existing_groups or u not in existing_order]
    if not to_add:
        sys.exit(2)

want_set = set(target_ids)


def read_inherited_order(order_deleted=False, exclude_want=True):
    if order_deleted:
        return (False, [])
    cfg_home = os.path.dirname(os.path.abspath(path))
    dirs = [os.path.join(cfg_home, "kdedefaults")]
    raw_xdg = os.environ.get("XDG_CONFIG_DIRS") or "/etc/xdg"
    for d in raw_xdg.split(":"):
        d = d.rstrip("/") or ("/" if d.startswith("/") else "")
        if d and d != cfg_home and d not in dirs:
            dirs.append(d)
    fallback_rules = []
    fallback_groups = []
    for d in dirs:
        layer = os.path.join(d, "kwinrulesrc")
        if not os.path.isfile(layer):
            continue
        try:
            with open(layer, encoding="utf-8", errors="replace") as fh:
                layer_lines = fh.readlines()
        except OSError:
            continue
        cur_sec = None
        layer_order = None
        layer_deleted = False
        for ln in layer_lines:
            st = ln.strip()
            if st.startswith("[") and st.endswith("]"):
                cur_sec = section_name(ln)
                if cur_sec and cur_sec != "General" and not cur_sec.startswith("$") and (not exclude_want or cur_sec not in want_set) and cur_sec not in fallback_groups:
                    fallback_groups.append(cur_sec)
                continue
            if cur_sec != "General" or not st or st.startswith("#"):
                continue
            k = ln.split("=", 1)[0].strip() if "=" in ln else st
            if k.startswith("Order[$") and k.endswith("]") and "d" in k[7:-1]:
                layer_deleted = True
                layer_order = None
                continue
            if "=" not in ln:
                continue
            _, v = ln.split("=", 1)
            if k == "Order":
                layer_order = split_csv(v)
                layer_deleted = False
            elif k == "rules" and not fallback_rules:
                rv = split_csv(v)
                if rv:
                    fallback_rules = rv
        if layer_deleted:
            return (False, [])
        if layer_order is not None:
            return (True, layer_order)
    if fallback_rules:
        return (True, fallback_rules)
    return (False, fallback_groups)


def reinsert_anchored(cur_tokens, targets, ref_order, include_unlisted):
    tset = set(targets)
    out = []
    for tok in cur_tokens:
        if tok not in tset and tok not in out:
            out.append(tok)
    ordered = [u for u in ref_order if u in tset]
    if include_unlisted:
        for u in targets:
            if u not in ordered:
                ordered.append(u)
    for uid in ordered:
        if uid in out:
            continue
        placed = False
        if uid in ref_order:
            pos = ref_order.index(uid)
            for nxt in ref_order[pos + 1:]:
                if nxt in out:
                    out.insert(out.index(nxt), uid)
                    placed = True
                    break
        if not placed:
            out.append(uid)
    return out


if has_existing_order:
    seed = list(existing_order)
elif existing_rules:
    seed = list(existing_rules)
else:
    local_groups = current_section_order if replace else other_groups
    inh_explicit, inherited = read_inherited_order(local_order_deleted, exclude_want=True)
    seed = inherited if inh_explicit else (inherited + [g for g in local_groups if g not in inherited])
if replace or before_loaded:
    if has_before_order:
        before_ref = before_order
        include_unlisted = False
    elif before_rules:
        before_ref = before_rules
        include_unlisted = False
    else:
        before_inh_explicit, before_inherited = read_inherited_order(before_order_deleted, exclude_want=False)
        if before_inh_explicit:
            before_ref = before_inherited
            include_unlisted = False
        else:
            before_ref = before_inherited + [g for g in before_section_order if g not in before_inherited]
            include_unlisted = not before_ref
    new_order = reinsert_anchored(seed, target_ids, before_ref, include_unlisted=include_unlisted)
else:
    base_order = []
    for tok in seed:
        if tok not in want_set and tok not in base_order:
            base_order.append(tok)
    new_order = base_order + target_ids

new_legacy_rules = None
if existing_rules:
    if replace or before_loaded:
        if before_rules:
            rules_ref = before_rules
            rules_include_unlisted = False
        else:
            rules_ref = before_ref
            rules_include_unlisted = include_unlisted
        new_legacy_rules = reinsert_anchored(existing_rules, target_ids, rules_ref, include_unlisted=rules_include_unlisted)
    else:
        base_rules = []
        for tok in existing_rules:
            if tok not in want_set and tok not in base_rules:
                base_rules.append(tok)
        new_legacy_rules = base_rules + target_ids

kept_sections = []
replaced_in_place = set()
general_index = None
for h, b in sections:
    if h is None:
        if b:
            kept_sections.append((h, b))
        continue
    nm = section_name(h)
    if replace and nm in before_blocks:
        if nm not in replaced_in_place:
            kept_sections.append(before_blocks[nm])
            replaced_in_place.add(nm)
        continue
    if nm in want_set and nm not in existing_groups:
        continue
    if nm == "General":
        new_body = []
        wrote_order = False
        wrote_rules = False
        for ln in b:
            s = ln.strip()
            if not s.startswith("#") and "=" in ln:
                key, _ = ln.split("=", 1)
                k = key.strip()
                if k == "Order":
                    if not wrote_order:
                        new_body.append("Order=" + ",".join(new_order) + "\n")
                        wrote_order = True
                    continue
                if k == "rules" and new_legacy_rules is not None:
                    if not wrote_rules:
                        new_body.append("rules=" + ",".join(new_legacy_rules) + "\n")
                        wrote_rules = True
                    continue
            new_body.append(ln)
        if not wrote_order:
            trail = []
            while new_body and not new_body[-1].strip():
                trail.append(new_body.pop())
            if new_body and not new_body[-1].endswith("\n"):
                new_body[-1] += "\n"
            elif not new_body and not h.endswith("\n"):
                h += "\n"
            new_body.append("Order=" + ",".join(new_order) + "\n")
            new_body.extend(reversed(trail))
        if general_index is None:
            general_index = len(kept_sections)
        kept_sections.append((h, new_body))
    else:
        kept_sections.append((h, b))

add_blocks = []
for uid in target_ids:
    if replace:
        if uid in replaced_in_place:
            continue
        if uid in before_blocks:
            add_blocks.append(before_blocks[uid])
        continue
    if uid in existing_groups:
        continue
    if uid in before_blocks:
        add_blocks.append(before_blocks[uid])
    elif uid in CANONICAL:
        add_blocks.append((f"[{uid}]\n", list(CANONICAL[uid])))

if general_index is not None:
    final_sections = kept_sections[:general_index] + add_blocks + kept_sections[general_index:]
else:
    final_sections = kept_sections + add_blocks + [("[General]\n", ["Order=" + ",".join(new_order) + "\n"])]

out_lines = []
for idx, (h, b) in enumerate(final_sections):
    if idx > 0 and h is not None:
        if out_lines and not out_lines[-1].endswith("\n"):
            out_lines[-1] += "\n"
        if out_lines and out_lines[-1].strip():
            out_lines.append("\n")
    if h is not None:
        out_lines.append(h)
    out_lines.extend(b)

while out_lines and not out_lines[0].strip():
    out_lines.pop(0)
while len(out_lines) >= 2 and not out_lines[-1].strip() and not out_lines[-2].strip():
    out_lines.pop()
if out_lines and not out_lines[-1].endswith("\n"):
    out_lines[-1] += "\n"

new_text = "".join(out_lines)
if existed and new_text == orig_text:
    sys.exit(2)

if not dry:
    try:
        parent = os.path.dirname(path) or "."
        os.makedirs(parent, exist_ok=True)
        mode = (os.stat(path).st_mode & 0o7777) if existed else 0o600
        fd, tmp = tempfile.mkstemp(prefix=".kwinrulesrc.", dir=parent)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.write(new_text)
            os.chmod(tmp, mode)
            os.replace(tmp, path)
        except Exception:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
    except OSError as exc:
        print(f"shadow-csd rules error: {exc}", file=sys.stderr)
        sys.exit(1)

print("updated" if existed else "created")
for uid in to_add:
    print(uid)
sys.exit(0)
PY
}

restore_shadow_csd_rules() {
  local b kwinrules=$CONFIG/kwinrulesrc state_file=$STATE/shadow-csd-rules
  local action existed after_absent rc res status entry rollback_ok lock_fd='' ret=0 pre_clean_ok=1 saved_blk
  local -a added modified removed readded cur next
  if [ "$DRY" = 0 ] && command -v flock >/dev/null 2>&1; then
    mkdir -p "$STATE" || { note "warning: could not prepare $STATE; shadow-only CSD rules not restored"; return 1; }
    if exec {lock_fd}>"$STATE/shadow-csd-rules.lock"; then
      if ! flock -x "$lock_fd"; then
        exec {lock_fd}>&-
        note "warning: could not lock $STATE/shadow-csd-rules.lock; shadow-only CSD rules not restored"
        return 1
      fi
    else
      note "warning: could not open $STATE/shadow-csd-rules.lock; shadow-only CSD rules not restored"
      return 1
    fi
  fi
  for b in "${LATER[@]}" "$BACKUP"; do
    [ -f "$b/shadow-csd-rules" ] || continue
    action=$(sed -n 's/^action=//p' "$b/shadow-csd-rules" | head -n 1)
    existed=$(sed -n 's/^existed=//p' "$b/shadow-csd-rules" | head -n 1)
    after_absent=$(sed -n 's/^after_absent=//p' "$b/shadow-csd-rules" | head -n 1)
    mapfile -t added < <(sed -n 's/^added=//p' "$b/shadow-csd-rules")
    mapfile -t modified < <(sed -n 's/^modified=//p' "$b/shadow-csd-rules")
    mapfile -t removed < <(sed -n 's/^removed=//p' "$b/shadow-csd-rules")
    rollback_ok=0
    readded=()
    if [ ! -L "$kwinrules" ] && { [ "$existed" = 0 ] || [ -f "$b/kwinrulesrc.before" ]; } &&
      { { [ -f "$b/kwinrulesrc.after" ] && [ -f "$kwinrules" ] && cmp -s "$b/kwinrulesrc.after" "$kwinrules"; } ||
        { [ "$after_absent" = 1 ] && [ ! -e "$kwinrules" ]; }; }; then
      if [ "$existed" = 1 ] && [ -f "$b/kwinrulesrc.before" ]; then
        note "restore $kwinrules"
        if restore_copy "$b/kwinrulesrc.before" "$kwinrules"; then
          rollback_ok=1
          readded=("${removed[@]}")
        else
          ret=1
          note "warning: could not restore $kwinrules (shadow-only CSD state unchanged)"
        fi
      elif [ "$existed" = 0 ] && [ -e "$kwinrules" ]; then
        note "remove $kwinrules (it did not exist before --shadow-csd)"
        if run rm -f "$kwinrules"; then
          rollback_ok=1
        else
          ret=1
          note "warning: could not remove $kwinrules (shadow-only CSD state retained)"
        fi
      elif [ "$existed" = 0 ]; then
        rollback_ok=1
      fi
    elif [ "$action" = enable ] && { [ ${#added[@]} -gt 0 ] || [ ${#modified[@]} -gt 0 ]; }; then
      if [ ${#modified[@]} -gt 0 ] && { [ ! -f "$b/kwinrulesrc.before" ] || [ ! -r "$b/kwinrulesrc.before" ]; }; then
        note "warning: missing or unreadable $b/kwinrulesrc.before; leaving shadow-only CSD rules untouched so restore can be retried"
        rollback_ok=0
        ret=1
      else
        rollback_ok=1
        if [ ${#added[@]} -gt 0 ] && { [ -e "$kwinrules" ] || [ -L "$kwinrules" ]; }; then
          rc=0
          res=$(shadow_csd_remove_rules "$kwinrules" "$DRY" "${added[@]}") || rc=$?
          if [ "$rc" = 0 ]; then
            status=${res%%$'\n'*}
            if [ "$DRY" = 1 ]; then
              note "would remove Plasma Fusion shadow-only CSD rules from $kwinrules ($status)"
            else
              note "removed Plasma Fusion shadow-only CSD rules from $kwinrules ($status)"
            fi
          elif [ "$rc" != 2 ]; then
            rollback_ok=0
            ret=1
            note "warning: could not remove Plasma Fusion shadow-only CSD rules from $kwinrules (exit $rc)"
          fi
        fi
        if [ ${#modified[@]} -gt 0 ]; then
          rc=0
          res=$(shadow_csd_add_rules "$kwinrules" "$DRY" "$b/kwinrulesrc.before" 1 "${modified[@]}") || rc=$?
          if [ "$rc" = 0 ]; then
            status=${res%%$'\n'*}
            if [ "$DRY" = 1 ]; then
              note "would restore previous Plasma Fusion shadow-only CSD rules in $kwinrules ($status)"
            else
              note "restored previous Plasma Fusion shadow-only CSD rules in $kwinrules ($status)"
            fi
          elif [ "$rc" != 2 ]; then
            rollback_ok=0
            ret=1
            note "warning: could not restore previous Plasma Fusion shadow-only CSD rules in $kwinrules (exit $rc)"
          fi
        fi
      fi
    elif [ "$action" = disable ] && [ ${#removed[@]} -gt 0 ]; then
      rc=0
      res=$(shadow_csd_add_rules "$kwinrules" "$DRY" "$b/kwinrulesrc.before" 0 "${removed[@]}") || rc=$?
      if [ "$rc" = 0 ]; then
        rollback_ok=1
        status=${res%%$'\n'*}
        if [[ $res == *$'\n'* ]]; then
          mapfile -t readded <<<"${res#*$'\n'}"
        fi
        if [ "$DRY" = 1 ]; then
          note "would restore Plasma Fusion shadow-only CSD rules in $kwinrules ($status)"
        else
          note "restored Plasma Fusion shadow-only CSD rules in $kwinrules ($status)"
        fi
      elif [ "$rc" = 2 ]; then
        rollback_ok=1
        readded=("${removed[@]}")
      else
        ret=1
        note "warning: could not restore Plasma Fusion shadow-only CSD rules in $kwinrules (exit $rc)"
      fi
    fi
    if [ "$DRY" = 0 ] && [ "$rollback_ok" = 1 ]; then
      if [ "$action" = enable ] && [ ${#added[@]} -gt 0 ] && [ -f "$state_file" ]; then
        mapfile -t cur <"$state_file"
        next=()
        for entry in "${cur[@]}"; do
          [ -n "$entry" ] || continue
          local drop=0 target
          for target in "${added[@]}"; do
            [ "$entry" = "$target" ] && { drop=1; break; }
          done
          [ "$drop" = 0 ] && next+=("$entry")
        done
        if [ ${#next[@]} -eq 0 ]; then
          rm -f "$state_file"
        else
          printf '%s\n' "${next[@]}" >"$state_file" || { ret=1; note "warning: could not update Plasma Fusion shadow-only CSD ownership in $state_file"; }
        fi
      elif [ "$action" = disable ] && [ ${#readded[@]} -gt 0 ]; then
        cur=()
        [ ! -f "$state_file" ] || mapfile -t cur <"$state_file"
        next=()
        for entry in "${cur[@]}" "${readded[@]}"; do
          [ -n "$entry" ] || continue
          case " ${next[*]} " in *" $entry "*) ;; *) next+=("$entry") ;; esac
        done
        if [ ${#next[@]} -gt 0 ]; then
          if ! mkdir -p "$STATE" || ! printf '%s\n' "${next[@]}" >"$state_file"; then
            ret=1
            note "warning: could not record Plasma Fusion shadow-only CSD ownership in $state_file"
          fi
        fi
      fi
    fi
  done

  # Pre-feature backups (or rules enabled via KCM / profile import after the backup): when the
  # restored backup did not record shadow-csd metadata and did not have ShadowCsd enabled, surgically
  # strip any remaining managed UUIDs from kwinrulesrc while preserving all user rules.
  local backup_shadow='' backup_shadow_on=0
  if [ -f "$BACKUP/config/plasmafusionrc" ]; then
    backup_shadow=$(kreadconfig6 --file "$BACKUP/config/plasmafusionrc" --group Decoration --key ShadowCsd --default false 2>/dev/null || true)
    case ${backup_shadow,,} in
      true | yes | on | 1) backup_shadow_on=1 ;;
    esac
  fi
  if [ ! -f "$BACKUP/shadow-csd-rules" ] && [ "$backup_shadow_on" != 1 ]; then
    local -a leftover=()
    if [[ -v SHADOW_CSD_UUIDS ]]; then
      leftover=("${SHADOW_CSD_UUIDS[@]}")
    else
      leftover=(
        "${SHADOW_CSD_UUID_CHROMIUM:-50467368-6164-4f77-8001-6368726f6d69}"
        "${SHADOW_CSD_UUID_STEAM:-50467368-6164-4f77-8002-737465616d63}"
      )
    fi
    if [ -f "$state_file" ]; then
      cur=()
      mapfile -t cur <"$state_file" 2>/dev/null || true
      for entry in "${cur[@]}"; do
        [ -n "$entry" ] || continue
        case " ${leftover[*]} " in *" $entry "*) ;; *) leftover+=("$entry") ;; esac
      done
    fi
    pre_clean_ok=1
    if [ -e "$kwinrules" ] || [ -L "$kwinrules" ]; then
      rc=0
      res=$(shadow_csd_remove_rules "$kwinrules" "$DRY" "${leftover[@]}") || rc=$?
      if [ "$rc" = 0 ]; then
        status=${res%%$'\n'*}
        if [ "$DRY" = 1 ]; then
          note "would remove Plasma Fusion shadow-only CSD rules added after this backup ($status)"
        else
          note "removed Plasma Fusion shadow-only CSD rules added after this backup ($status)"
        fi
      elif [ "$rc" != 2 ]; then
        pre_clean_ok=0
        ret=1
        note "warning: could not remove Plasma Fusion shadow-only CSD rules added after this backup (exit $rc)"
      fi
    fi
    if [ "$DRY" = 0 ] && [ "$pre_clean_ok" = 1 ]; then
      if [ -f "$state_file" ]; then
        rm -f "$state_file"
      fi
      for entry in "${leftover[@]}"; do
        saved_blk=$STATE/gate/saved/shadowcsd-$entry.ini
        [ ! -e "$saved_blk" ] || rm -f "$saved_blk" 2>/dev/null || true
      done
    fi
  fi
  if [ -n "$lock_fd" ]; then
    exec {lock_fd}>&-
  fi
  return "$ret"
}

if ! grep -qx "present-file .icons/default/index.theme" "$BACKUP/manifest" &&
  ! grep -qx "absent-file .icons/default/index.theme" "$BACKUP/manifest" &&
  [ -f "$HOME/.icons/default/index.theme" ] && [ ! -L "$HOME/.icons/default/index.theme" ] &&
  grep -qF "# Managed by Plasma Fusion (fusion-config.sh)" "$HOME/.icons/default/index.theme" 2>/dev/null; then
  note "remove $HOME/.icons/default/index.theme (made after this backup)"
  run rm -f "$HOME/.icons/default/index.theme"
fi
if ! grep -qx "present-file .local/bin/soffice" "$BACKUP/manifest" &&
  ! grep -qx "absent-file .local/bin/soffice" "$BACKUP/manifest" &&
  [ -L "$HOME/.local/bin/soffice" ]; then
  _lo_raw=$(readlink "$HOME/.local/bin/soffice" 2>/dev/null || true)
  _lo_res=$(readlink -f "$HOME/.local/bin/soffice" 2>/dev/null || printf '%s' "$_lo_raw")
  _lo_owned=0
  for _lo_d in "$HOME/.local/libexec/plasma-fusion" \
    /usr/local/libexec/plasma-fusion /usr/libexec/plasma-fusion \
    /usr/lib/plasma-fusion /run/current-system/sw/libexec/plasma-fusion; do
    case $_lo_raw in "$_lo_d/plasma-fusion-libreoffice" | "$_lo_d/.plasma-fusion-libreoffice-wrapped") _lo_owned=1; break ;; esac
    case $_lo_res in "$_lo_d/plasma-fusion-libreoffice" | "$_lo_d/.plasma-fusion-libreoffice-wrapped") _lo_owned=1; break ;; esac
  done
  case $_lo_res in
    /nix/store/*-plasma-fusion-*/libexec/plasma-fusion/plasma-fusion-libreoffice | \
    /nix/store/*-plasma-fusion-*/libexec/plasma-fusion/.plasma-fusion-libreoffice-wrapped) _lo_owned=1 ;;
  esac
  if [ "$_lo_owned" = 1 ]; then
    note "remove $HOME/.local/bin/soffice (made after this backup)"
    run rm -f "$HOME/.local/bin/soffice"
  fi
fi
restore_flatpak_overrides
SHADOW_CSD_RESTORE_FAILED=0
restore_shadow_csd_rules || SHADOW_CSD_RESTORE_FAILED=1

# 4. Reload.
if [ "$DRY" = 0 ]; then
  if [ "$NOTIFICATIONS_RELOAD" = 1 ] && session_manager; then
    systemctl --user daemon-reload 2>/dev/null || true
  fi
  if [ "$GATE_REMOVED" = 1 ] || grep -q "plasma-fusion-gate-notify.service" "$BACKUP/manifest"; then
    systemctl --user daemon-reload 2>/dev/null || true
  fi
  if grep -q "plasma-kwin_wayland.service.d/" "$BACKUP/manifest"; then
    rmdir --ignore-fail-on-non-empty "$CONFIG/systemd/user/plasma-kwin_wayland.service.d" 2>/dev/null || true
    # The lock-screen drop-in is read by systemd at the next login.
    systemctl --user daemon-reload 2>/dev/null || true
  fi
  if grep -Eq "^(present|absent) (systemd/user/plasma-fusion-(powerfx|pen-garage)\.service|systemd/user/graphical-session\.target\.wants/)" "$BACKUP/manifest"; then
    session_manager && systemctl --user daemon-reload 2>/dev/null || true
    rmdir --ignore-fail-on-non-empty "$CONFIG/systemd/user/graphical-session.target.wants" 2>/dev/null || true
  fi
  bus call org.kde.KWin /KWin org.kde.KWin reconfigure >/dev/null 2>&1 || true
  for effect in blur overview; do
    bus call org.kde.KWin /Effects org.kde.kwin.Effects reconfigureEffect s "$effect" >/dev/null 2>&1 || true
  done
  # Directories these runs created and the restore emptied.
  for d in "$CONFIG/fontconfig" "$CONFIG/plasma-workspace/env" "$CONFIG/plasma-workspace" \
    "$CONFIG/systemd/user/graphical-session.target.wants" "$CONFIG/systemd/user" "$CONFIG/systemd" \
    "$DATA/kglobalaccel" "$DATA/flatpak/overrides" "$DATA/flatpak" \
    "$HOME/.icons/default" "$HOME/.icons" "$HOME/.local/libexec"; do
    [ -d "$d" ] && rmdir --ignore-fail-on-non-empty "$d" 2>/dev/null || true
  done
  # The power service unloads blur at critical battery; back on unless the restored kwinrc turns it off.
  if [ "$(kreadconfig6 --file kwinrc --group Plugins --key blurEnabled --default true)" != false ]; then
    bus call org.kde.KWin /Effects org.kde.kwin.Effects loadEffect s blur >/dev/null 2>&1 || true
  fi
  # Text rendering (fonts.conf) for applications started from now on.
  command -v fc-cache >/dev/null && fc-cache >/dev/null 2>&1 || true
  # Palette, style and fonts for running applications.
  dbus-send --session --type=signal /KGlobalSettings org.kde.KGlobalSettings.notifyChange int32:0 int32:0 2>/dev/null || true
  dbus-send --session --type=signal /KGlobalSettings org.kde.KGlobalSettings.notifyChange int32:2 int32:0 2>/dev/null || true
  dbus-send --session --type=signal /KDEPlatformTheme org.kde.KDEPlatformTheme.refreshFonts 2>/dev/null || true
  trap - EXIT
  start_shell
  # Up, not starting, before "Restored" (as fusion-config.sh waits after its own restart): a
  # logout while the shell still starts has its calls bring kded6 and the portals back during
  # the teardown, and the new portal dies with the compositor (seen on Arch with Qt 6.12).
  for _ in $(seq 1 60); do has_name org.kde.plasmashell && break; sleep 0.5; done
  shell_settle
  sleep 2
  echo "Restored. Log out and back in to finish."
else
  echo "Dry run finished."
fi
exit "$SHADOW_CSD_RESTORE_FAILED"
