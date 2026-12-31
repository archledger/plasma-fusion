#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Put back a profile snapshot made by backup-profile.sh, then restart the shell.
#
#   restore-profile.sh TARBALL [--dry-run]
#
# Every path recorded in the snapshot is restored exactly; paths that did not exist when the
# snapshot was taken but are known Plasma Fusion additions are removed. Log out and back in
# afterwards for KWin, fonts and the lock screen to pick up everything.
set -euo pipefail
if [[ $# -lt 1 || $# -gt 2 || -z $1 || $1 == -* || ( $# == 2 && $2 != --dry-run ) ]]; then
  echo "usage: restore-profile.sh TARBALL [--dry-run]" >&2
  exit 2
fi
TARBALL=$1
DRY=${2:-}
SELF=$(readlink -f -- "$0")
# shellcheck source=tools/device/restore-common.sh
source "${SELF%/*}/restore-common.sh"
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/plasma-fusion
if [[ -z $DRY ]]; then lock_restore "$STATE"; fi
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
tar -xzf "$TARBALL" -C "$WORK"
[[ -f $WORK/paths.txt && ! -L $WORK/paths.txt ]] || { echo "Missing paths.txt" >&2; exit 1; }
declare -A saved=()
while IFS= read -r p || [[ -n $p ]]; do
  [[ -n $p ]] || continue
  restore_path "$p"
  case $p in -*|'!'|'('|')') echo "Invalid profile path: $p" >&2; exit 1 ;; esac
  require_source "$WORK/$p"
  saved[$p]=1
done <"$WORK/paths.txt"

# Rebuild the writer's inventory from regular files only. This preserves sha256sum's
# filename escaping and never follows a replacement link to verify a missing member.
if [[ -e $WORK/sha256sums.txt || -L $WORK/sha256sums.txt ]]; then
  [[ -f $WORK/sha256sums.txt && ! -L $WORK/sha256sums.txt ]] ||
    { echo "Invalid profile inventory" >&2; exit 1; }
  expected=$(LC_ALL=C sort -u "$WORK/sha256sums.txt")
  actual=
  if ((${#saved[@]})); then
    actual=$(
      cd "$WORK" || exit
      find "${!saved[@]}" -type f -print0 | xargs -0 -r sha256sum -- | LC_ALL=C sort -u
    )
  fi
  [[ $actual == "$expected" ]] || { echo "Profile files do not match sha256sums.txt" >&2; exit 1; }
fi

# Paths Plasma Fusion adds. Removed when they were absent in the snapshot.
ADDED=(
  .local/share/color-schemes/PlasmaFusionDark.colors .local/share/color-schemes/PlasmaFusionLight.colors
  .local/share/plasma/look-and-feel/org.plasmafusion.dark.desktop .local/share/plasma/look-and-feel/org.plasmafusion.light.desktop
  .local/share/plasma/desktoptheme/plasma-fusion-dark .local/share/plasma/desktoptheme/plasma-fusion-light
  .local/share/plasma/shells/org.plasmafusion.lockshell
  .local/share/plasma/plasmoids/org.plasmafusion.appname .local/share/plasma/plasmoids/org.plasmafusion.clockpill
  .local/share/plasma/plasmoids/org.plasmafusion.quicksettings .local/share/plasma/plasmoids/org.plasmafusion.launcher
  .local/share/plasma/plasmoids/org.plasmafusion.dock .local/share/plasma/plasmoids/org.plasmafusion.pen
  .local/share/plasma/plasmoids/org.plasmafusion.dragshelf .local/share/plasma/plasmoids/org.plasmafusion.livechips
  .local/share/plasma/plasmoids/org.plasmafusion.weathercard .local/share/plasma/plasmoids/org.plasmafusion.calendarcard
  .local/share/plasma/plasmoids/org.plasmafusion.systemcard .local/share/plasma/plasmoids/org.plasmafusion.meters
  .local/share/plasma/look-and-feel/org.plasmafusion.previous.desktop
  .local/share/icons/PlasmaFusion .local/share/icons/PlasmaFusion-Dark
  .local/share/icons/PlasmaFusion-cursors .local/share/icons/PlasmaFusion-Light-cursors
  .local/share/aurorae/themes/PlasmaFusionDark .local/share/aurorae/themes/PlasmaFusionLight
  .local/share/aurorae/themes/PlasmaFusionDark-Left .local/share/aurorae/themes/PlasmaFusionLight-Left
  .local/share/kwin/tabbox/org.plasmafusion.switcher .local/share/kwin/scripts/plasmafusion-snap
  .local/share/kwin/scripts/plasmafusion-attach .local/share/kwin/scripts/plasmafusion-tablet
  .local/share/kwin/scripts/plasmafusion-placement .config/plasmafusion-placementrc
  .local/share/kwin/scripts/plasmafusion-workspaces .local/share/kwin/scripts/plasmafusion-scratchpad
  .local/share/kwin/scripts/plasmafusion-presentation
  .local/share/fonts/plasma-fusion .local/share/plasma-fusion
  .local/share/kglobalaccel/org.plasmafusion.notifications.desktop
  .local/share/kglobalaccel/org.plasmafusion.copytext.desktop
  .local/share/kglobalaccel/org.plasmafusion.clipboard.desktop
  .local/share/kglobalaccel/org.plasmafusion.plain-clipboard.desktop .local/libexec/plasma-fusion
  .config/systemd/user/plasma-kwin_wayland.service.d/plasma-fusion-lockscreen.conf
  .config/plasma-workspace/env/plasma-fusion-gate.sh .config/plasma-workspace/env/plasma-fusion-session.sh
  .config/systemd/user/plasma-fusion-gate-notify.service
  .config/systemd/user/xdg-desktop-autostart.target.wants/plasma-fusion-gate-notify.service
  .config/systemd/user/plasma-fusion-powerfx.service
  .config/systemd/user/graphical-session.target.wants/plasma-fusion-powerfx.service
  .config/systemd/user/plasma-fusion-pen-garage.service
  .config/systemd/user/graphical-session.target.wants/plasma-fusion-pen-garage.service
)
NOTIFICATIONS_FILES=(
  .config/systemd/user/plasma-plasmashell.service.d/20-plasma-fusion-notifications.conf
  .config/systemd/user/plasma-fusion-notifications-notify.service
  .config/systemd/user/plasma-fusion-notifications-watch@.service
  .config/systemd/user/xdg-desktop-autostart.target.wants/plasma-fusion-notifications-notify.service
)

run() { if [ "$DRY" = --dry-run ]; then echo "would: $*"; else "$@"; fi; }

cd "$HOME"
# Unwind Presentation Privacy Curtain before stopping plasmashell or restoring files so an active
# presentation snapshot cannot linger after restoration or overwrite restored DND settings later.
config=${XDG_CONFIG_HOME:-$HOME/.config}
presentation_state=$config/plasmafusion-presentation-state.json
presentation_lock=$config/plasmafusion-presentation.lock
if [ -e "$presentation_state" ] || [ -L "$presentation_state" ]; then
  if [ "$DRY" = --dry-run ]; then
    echo "would: exit Presentation Privacy Curtain and remove $presentation_state"
  else
    pres_helper=
    for d in "$HOME/.local/libexec/plasma-fusion" /usr/local/libexec/plasma-fusion \
        /usr/libexec/plasma-fusion /usr/lib/plasma-fusion /run/current-system/sw/libexec/plasma-fusion; do
      if [ -x "$d/plasma-fusion-presentation" ]; then
        pres_helper=$d/plasma-fusion-presentation
        break
      fi
    done
    if [ -n "$pres_helper" ]; then
      if ! "$pres_helper" exit >/dev/null 2>&1; then
        echo "restore-profile.sh: failed to exit Presentation Privacy Curtain; aborting restore to preserve $presentation_state for retry" >&2
        exit 1
      fi
      if [ -e "$presentation_state" ] || [ -L "$presentation_state" ]; then
        echo "restore-profile.sh: Presentation Privacy Curtain state still exists after exit; aborting restore to preserve $presentation_state" >&2
        exit 1
      fi
    fi
    rm -f -- "$presentation_state" "$presentation_lock"
  fi
fi
# Unwind software camera kill switch before removing .local/libexec/plasma-fusion so cameras do
# not stay disabled after restoring a pre-Fusion snapshot.
camera_policy=$config/wireplumber/wireplumber.conf.d/99-plasmafusion-camera-kill.conf
camera_lock=$config/plasmafusion-camera-kill.lock
if [ -e "$camera_policy" ] || [ -L "$camera_policy" ]; then
  if [ "$DRY" = --dry-run ]; then
    echo "would: disable camera kill switch and remove $camera_policy"
  else
    for d in "$HOME/.local/libexec/plasma-fusion" /usr/local/libexec/plasma-fusion \
        /usr/libexec/plasma-fusion /usr/lib/plasma-fusion /run/current-system/sw/libexec/plasma-fusion; do
      if [ -x "$d/plasma-fusion-camera-kill" ]; then
        "$d/plasma-fusion-camera-kill" disable >/dev/null 2>&1 || true
        break
      fi
    done
    if [ -f "$camera_policy" ] && [ ! -L "$camera_policy" ] \
        && grep -qF "# Managed by plasma-fusion-camera-kill" "$camera_policy" 2>/dev/null; then
      rm -f -- "$camera_policy"
      systemctl --user try-restart wireplumber.service >/dev/null 2>&1 || true
    fi
    rm -f -- "$camera_lock"
  fi
fi
# Stop plasmashell first: it writes its layout file when it quits.
SHELL_UNIT=plasma-plasmashell.service
if [ "$DRY" != --dry-run ]; then
  if systemctl --user -q is-active "$SHELL_UNIT"; then
    systemctl --user stop "$SHELL_UNIT"
    trap 'start_shell || true; rm -rf "$WORK"' EXIT
  else
    SHELL_UNIT=
    if kquitapp6 plasmashell >/dev/null 2>&1; then
      trap 'start_shell || true; rm -rf "$WORK"' EXIT
    fi
  fi
  sleep 2
fi
# The window placement memory lives in its running KWin script as well as in its file: unloaded now
# (the shell is stopped, so the script's last write goes nowhere), it cannot write its newer map
# over the restored file later; the reconfigure at the end loads it again when the restored kwinrc
# enables it, and it reads the restored file.
# The dynamic workspaces add and remove desktops while they run, and KWin writes its whole
# [Desktops] group to kwinrc at every change: a running instance could write over the restored
# desktops. Unloaded as well, and kept from loading again in this session (see the reconfigure
# at the end).
# The scratchpad script hides its assigned window from the taskbar and switcher while tucked away;
# unloading it first lets its teardown restore any assigned window before the package is removed.
for script in plasmafusion-placement plasmafusion-workspaces plasmafusion-scratchpad plasmafusion-presentation; do
  if [ "$DRY" = --dry-run ]; then
    echo "would: unload the KWin script $script"
  else
    qdbus-qt6 org.kde.KWin /Scripting org.kde.kwin.Scripting.unloadScript "$script" >/dev/null 2>&1 || true
  fi
done
# The power service gives its values back when it stops (and is not started again once its
# files are gone).
if [ "$DRY" != --dry-run ] && ! grep -q '^\.config/systemd/user/plasma-fusion-powerfx\.service$' "$WORK/paths.txt"; then
  systemctl --user stop plasma-fusion-powerfx.service plasma-fusion-pen-garage.service 2>/dev/null || true
fi
notifications_state=${XDG_STATE_HOME:-$HOME/.local/state}/plasma-fusion/notifications
if [ -e "$notifications_state" ] || [ -L "$notifications_state" ]; then
  if [ "$DRY" != --dry-run ] && [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] &&
      [ "$(systemctl --user show-environment 2>/dev/null | sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p')" = "$DBUS_SESSION_BUS_ADDRESS" ]; then
    systemctl --user stop plasma-fusion-notifications-notify.service \
      'plasma-fusion-notifications-watch@*.service' 2>/dev/null || true
  fi
  run rm -rf -- "$notifications_state"
fi
config=${XDG_CONFIG_HOME:-$HOME/.config}
if [[ $config != "$HOME/.config" ]]; then
  for p in "${NOTIFICATIONS_FILES[@]}"; do
    live=$config/${p#.config/}
    if [[ -e $WORK/$p || -L $WORK/$p ]]; then
      restore_copy "$WORK/$p" "$live"
      rm -- "$WORK/$p"
    elif [[ -e $live || -L $live ]]; then
      run rm -f -- "$live"
    fi
  done
else
  ADDED+=("${NOTIFICATIONS_FILES[@]}")
fi
covered() {
  local path=$1
  while [[ $path == */* ]]; do
    path=${path%/*}
    if [[ ${saved[$path]+yes} ]]; then return 0; fi
  done
  return 1
}
for p in "${ADDED[@]}"; do
  covered "$p" && continue
  if ! grep -qx -- "$p" "$WORK/paths.txt" && ! grep -q -- "^$p/" "$WORK/paths.txt" && { [ -e "$p" ] || [ -L "$p" ]; }; then
    run rm -rf -- "$p"
  fi
done
if [[ ! ${saved[.local/share/wallpapers]+yes} ]]; then
  for w in .local/share/wallpapers/PlasmaFusion*; do [ -e "$w" ] && run rm -rf -- "$w"; done
fi
while IFS= read -r p || [[ -n $p ]]; do
  [ -n "$p" ] || continue
  if [[ $config != "$HOME/.config" && " ${NOTIFICATIONS_FILES[*]} " == *" $p "* ]]; then continue; fi
  if [[ -d $WORK/$p && ! -L $WORK/$p ]]; then
    # With another config home the archive holds that home's notification files, not this tree's:
    # carry this tree's own through the directory restore unchanged, or leave the directory alone.
    kept=1
    if [[ $config != "$HOME/.config" ]]; then
      for n in "${NOTIFICATIONS_FILES[@]}"; do
        if [[ $n == "$p"/* ]] && { [ -e "$n" ] || [ -L "$n" ]; }; then
          mkdir -p -- "$WORK/${n%/*}" && cp -a --remove-destination -- "$n" "$WORK/$n" || kept=0
        fi
      done
    fi
    if [ "$kept" = 0 ]; then
      echo "warning: could not keep the notification entries of $p; left as it is" >&2
      continue
    fi
  fi
  restore_copy "$WORK/$p" "$p"
done <"$WORK/paths.txt"

# The reconfigure below loads every KWin script the restored kwinrc enables (KWin connects its
# configChanged to Scripting::start). The dynamic workspaces must not run again in this session:
# they would add and remove desktops on the old session's windows, and KWin writes those over the
# restored [Desktops]. So while KWin reads the restored kwinrc the script's key is off; then the
# file is put back exactly as the snapshot has it, and the next login starts the script.
HOLD_WORKSPACES=0
if [ -f "$WORK/.config/kwinrc" ] &&
  [ "$(kreadconfig6 --file "$WORK/.config/kwinrc" --group Plugins --key plasmafusion-workspacesEnabled 2>/dev/null)" = true ]; then
  HOLD_WORKSPACES=1
  run kwriteconfig6 --file "$HOME/.config/kwinrc" --group Plugins --key plasmafusion-workspacesEnabled false
fi
if [ "$DRY" != --dry-run ]; then
  fc-cache -f >/dev/null 2>&1 || true
  systemctl --user daemon-reload || true
  qdbus-qt6 org.kde.KWin /KWin reconfigure >/dev/null 2>&1 || true
  if [ "$HOLD_WORKSPACES" = 1 ]; then
    # KWin rereads its settings on a 200 ms timer after the call (Workspace::reconfigure); 2 s on,
    # the reconfigure has run. Should the script be loaded after all, it is unloaded again.
    sleep 2
    if [ "$(qdbus-qt6 org.kde.KWin /Scripting org.kde.kwin.Scripting.isScriptLoaded plasmafusion-workspaces 2>/dev/null)" = true ]; then
      qdbus-qt6 org.kde.KWin /Scripting org.kde.kwin.Scripting.unloadScript plasmafusion-workspaces >/dev/null 2>&1 || true
    fi
  fi
  trap 'rm -rf "$WORK"' EXIT
  start_shell
fi
if [ "$HOLD_WORKSPACES" = 1 ]; then
  restore_copy "$WORK/.config/kwinrc" .config/kwinrc
fi
echo "Restored from $TARBALL. The display scale was recorded in kscreen.json inside it; log out and in to finish."
