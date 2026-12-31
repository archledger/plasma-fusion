#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Snapshot the desktop configuration of the user running it, before Plasma Fusion changes it.
#
#   backup-profile.sh [DEST_DIR]      default: ~/.local/state/plasma-fusion/profile-backups
#
# Writes profile-<UTC timestamp>.tar.gz with every config file and data directory Plasma Fusion
# can touch, plus the display layout (kscreen.json from `kscreen-doctor -j`, only when the session's
# display can be reached; ~/.config/kwinoutputconfig.json is always in the tarball) and a file list
# with SHA-256 sums. Restore with restore-profile.sh <tarball>.
#
# Safe over plain SSH: no Qt or KDE program is started without the session's display. The display
# (WAYLAND_DISPLAY and friends) is taken from the running plasmashell of this user's own session
# bus (/run/user/UID/bus unless DBUS_SESSION_BUS_ADDRESS names another); without one, kscreen.json
# says why it is missing. The Plasma version comes from the package database (rpm, pacman, dpkg) or,
# on NixOS, from plasmashell's store path; plasmashell itself is never started (in Plasma 6.7.5
# `plasmashell --version` builds the shell and crashes offscreen).
set -euo pipefail
DEST=${1:-$HOME/.local/state/plasma-fusion/profile-backups}
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p "$DEST"
DEST=$(CDPATH='' cd -- "$DEST" && pwd -P)
WORK=$(mktemp -d "$DEST/.profile-$STAMP.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

CONFIG_FILES=(
  kdeglobals kwinrc kwinrulesrc kglobalshortcutsrc khotkeysrc kcminputrc kxkbrc ksplashrc
  kscreenlockerrc plasmarc plasmashellrc plasma-org.kde.plasma.desktop-appletsrc
  plasma-localerc plasmanotifyrc breezerc klaunchrc kactivitymanagerdrc dolphinrc konsolerc
  katerc kwriterc spectaclerc systemsettingsrc kwinoutputconfig.json knighttimerc krunnerrc
  plasmafusionrc plasmafusion-placementrc gtkrc gtkrc-2.0 Trolltech.conf xsettingsd
  systemd/user/plasma-fusion-gate-notify.service systemd/user/plasma-fusion-powerfx.service
  systemd/user/plasma-fusion-pen-garage.service
  systemd/user/plasma-plasmashell.service.d/20-plasma-fusion-notifications.conf
  systemd/user/plasma-fusion-notifications-notify.service systemd/user/plasma-fusion-notifications-watch@.service
)
CONFIG_DIRS=(
  kdedefaults gtk-3.0 gtk-4.0 fontconfig libwacom systemd/user/plasma-kwin_wayland.service.d
  systemd/user/graphical-session.target.wants systemd/user/xdg-desktop-autostart.target.wants
  plasma-workspace/env autostart
)
DATA_DIRS=(
  color-schemes plasma icons aurorae wallpapers fonts konsole org.kde.syntax-highlighting
  kwin kxmlgui5 kglobalaccel plasma-fusion
)
HOME_DIRS=(.local/libexec/plasma-fusion)
NOTIFICATIONS_FILES=(
  systemd/user/plasma-plasmashell.service.d/20-plasma-fusion-notifications.conf
  systemd/user/plasma-fusion-notifications-notify.service
  systemd/user/plasma-fusion-notifications-watch@.service
  systemd/user/xdg-desktop-autostart.target.wants/plasma-fusion-notifications-notify.service
)

# The session's display, from the plasmashell on this user's session bus (as fusion-config.sh
# does), so kscreen-doctor can ask the compositor. Never over a display that is not there.
session_display() {
  local bus pid kv
  [ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || return 0
  bus=${DBUS_SESSION_BUS_ADDRESS:-unix:path=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus}
  pid=$(DBUS_SESSION_BUS_ADDRESS=$bus timeout 5 busctl --user call org.freedesktop.DBus /org/freedesktop/DBus \
    org.freedesktop.DBus GetConnectionUnixProcessID s org.kde.plasmashell 2>/dev/null | awk '{print $2}') || pid=
  [ -n "$pid" ] && [ -r "/proc/$pid/environ" ] || return 1
  while IFS= read -r -d '' kv; do
    case ${kv%%=*} in
      WAYLAND_DISPLAY | DISPLAY | XAUTHORITY | XDG_RUNTIME_DIR | XDG_SESSION_TYPE | QT_QPA_PLATFORM | DBUS_SESSION_BUS_ADDRESS)
        export "${kv?}" ;;
    esac
  done <"/proc/$pid/environ"
  [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]
}
display_reachable() {
  if [ -n "${WAYLAND_DISPLAY:-}" ]; then
    case $WAYLAND_DISPLAY in /*) [ -S "$WAYLAND_DISPLAY" ] ;; *) [ -S "${XDG_RUNTIME_DIR:-/nonexistent}/$WAYLAND_DISPLAY" ] ;; esac
  else
    [ -n "${DISPLAY:-}" ]
  fi
}

cd "$HOME"
config=${XDG_CONFIG_HOME:-$HOME/.config}
list=() custom=() exclude=()
for f in "${CONFIG_FILES[@]}"; do
  if [[ $config != "$HOME/.config" && " ${NOTIFICATIONS_FILES[*]} " == *" $f "* ]]; then continue; fi
  [ -e ".config/$f" ] && list+=(".config/$f")
done
for d in "${CONFIG_DIRS[@]}"; do [ -e ".config/$d" ] && list+=(".config/$d"); done
for d in "${DATA_DIRS[@]}"; do [ -e ".local/share/$d" ] && list+=(".local/share/$d"); done
for d in "${HOME_DIRS[@]}"; do [ -e "$d" ] && list+=("$d"); done
[ -e .gtkrc-2.0 ] && list+=(.gtkrc-2.0)
if [[ $config != "$HOME/.config" ]]; then
  for f in "${NOTIFICATIONS_FILES[@]}"; do
    exclude+=("--exclude=.config/$f")
    [[ -e $config/$f || -L $config/$f ]] || continue
    mkdir -p -- "$WORK/xdg/.config/${f%/*}"
    cp -a -- "$config/$f" "$WORK/xdg/.config/$f"
    custom+=(".config/$f")
  done
fi

printf '%s\n' "${list[@]}" "${custom[@]}" >"$WORK/paths.txt"
# Plasma can rewrite a live file between hashing and tar reading it.
mkdir "$WORK/tree"
if [ ${#list[@]} -gt 0 ]; then
  cp -a --parents -- "${list[@]}" "$WORK/tree"
  cd "$WORK/tree"
  find "${list[@]}" -type f -print0 | sort -z |
    while IFS= read -r -d '' f; do
      if [[ $config != "$HOME/.config" && " ${NOTIFICATIONS_FILES[*]} " == *" ${f#.config/} "* ]]; then continue; fi
      printf '%s\0' "$f"
    done | xargs -0 -r sha256sum >"$WORK/sha256sums.txt"
fi
[ -e "$WORK/sha256sums.txt" ] || : >"$WORK/sha256sums.txt"
if ((${#custom[@]})); then
  (
    cd "$WORK/xdg"
    find "${custom[@]}" -type f -print0 | sort -z | xargs -0 -r sha256sum
  ) >>"$WORK/sha256sums.txt"
fi

if session_display && display_reachable && command -v kscreen-doctor >/dev/null; then
  if ! timeout 15 kscreen-doctor -j >"$WORK/kscreen.json" 2>"$WORK/kscreen.err" || [ ! -s "$WORK/kscreen.json" ]; then
    printf '{"error": "kscreen-doctor -j failed: %s"}\n' "$(head -c 200 "$WORK/kscreen.err" | tr -d '"\\\n')" >"$WORK/kscreen.json"
  fi
else
  printf '{"error": "no session display reachable (run inside the Plasma session); see .config/kwinoutputconfig.json"}\n' >"$WORK/kscreen.json"
fi
rm -f "$WORK/kscreen.err"
# Plasma's version from the package database (rpm, pacman, dpkg; upstream version only), else from
# the Nix store path plasmashell resolves to (.../plasma-workspace-6.7.5/bin/plasmashell).
plasma=$(rpm -q --qf '%{VERSION}\n' plasma-workspace 2>/dev/null | head -n 1) || plasma=
case $plasma in '' | *"not installed"*)
  if plasma=$(pacman -Q plasma-workspace 2>/dev/null) && [ -n "$plasma" ]; then
    plasma=${plasma#* }; plasma=${plasma#*:}; plasma=${plasma%-*}
  elif plasma=$(dpkg-query -W -f '${db:Status-Status} ${Version}' plasma-workspace 2>/dev/null) && [[ $plasma == "installed "* ]]; then
    plasma=${plasma#installed }; plasma=${plasma#*:}; plasma=${plasma%-*}
  else
    plasma=$(readlink -f "$(command -v plasmashell 2>/dev/null || true)" 2>/dev/null || true)
    if [[ $plasma =~ ^/nix/store/[a-z0-9]+-plasma-workspace-([0-9][0-9.]*)/ ]]; then
      plasma=${BASH_REMATCH[1]}
    else
      plasma=
    fi
  fi ;;
esac
{
  echo "created=$STAMP"
  echo "user=$(id -un)"
  echo "host=$(hostname)"
  echo "plasma=$plasma"
} >"$WORK/info.txt"

if ((${#custom[@]})); then
  # Exclusions for the default tree must not apply to the canonicalized custom members.
  tar -czf "$WORK/profile.tar.gz" -C "$WORK/xdg" "${custom[@]}" \
    -C "$WORK/tree" "${exclude[@]}" "${list[@]}" -C "$WORK" paths.txt sha256sums.txt kscreen.json info.txt
else
  tar -czf "$WORK/profile.tar.gz" "${exclude[@]}" -C "$WORK/tree" "${list[@]}" \
    -C "$WORK" paths.txt sha256sums.txt kscreen.json info.txt
fi
# A concurrent writer can claim the same name between discovery and publication.
prefix=$DEST/profile-$STAMP
n=0
for last in "$prefix"_v[0-9][0-9][0-9][0-9][0-9][0-9].tar.gz; do
  [[ -e $last || -L $last ]] || continue
  suffix=${last##*_v}
  n=$((10#${suffix%.tar.gz} + 1))
done
target=$prefix.tar.gz
while :; do
  if ((n > 0)); then
    ((n <= 999999)) || { echo "too many profiles for $STAMP" >&2; exit 1; }
    printf -v target '%s_v%06d.tar.gz' "$prefix" "$n"
  fi
  # Coreutils versions disagree on the exit status of a skipped no-clobber move.
  if mv -nT -- "$WORK/profile.tar.gz" "$target"; then
    [[ -e $WORK/profile.tar.gz ]] || break
    status=1
  else
    status=$?
  fi
  [[ -f $WORK/profile.tar.gz && ( -e $target || -L $target ) ]] || exit "$status"
  n=$((n + 1))
done
echo "$target"
