#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Configure the running Plasma session for Plasma Fusion: everything the Global Theme itself
# cannot set. Run it inside the user's session (a terminal in the session, or over SSH with the
# session's DBUS_SESSION_BUS_ADDRESS and XDG_RUNTIME_DIR), after the Plasma Fusion packages are
# installed in ~/.local/share (or /usr/share).
#
#   fusion-config.sh [options]
#
#   --install DIR      first copy the built HOME tree DIR (tools/build.sh output, e.g.
#                      stage/home) into this HOME, after the backup: DIR/.local is copied over
#                      ~/.local; DIR/.config files are copied, except that an existing gtk.css
#                      with more than Plasma's colors.css import only gets the Plasma Fusion
#                      import added
#   --dry-run          print every change it would make, change nothing (no backup either)
#   --light            apply Plasma Fusion Light
#   --dark             apply Plasma Fusion Dark
#   --auto             switch between Light and Dark with the time of day ("Follow sunset")
#   --no-auto          stop that switching
#                      (without these a HOME already on Plasma Fusion keeps its variant and its
#                      automatic switching; any other HOME gets Dark without switching)
#   --reset-layout     always rebuild the top bar, dock and desktop cards (their widgets' own
#                      settings, quick settings' tiles too, go back to the defaults; the settings
#                      page's Glass, top-bar and every-screen choices apply to the new layout)
#   --keep-layout      never touch the panels (appearance and settings only)
#   --hot-corner       let the top-left screen corner open Overview (off by default)
#   --fonts            set the Plasma Fusion fonts and cursor again (normally only the first
#                      run sets them, so the user's own later choices are kept)
#   --pen              pen defaults (tools/pen/pen-defaults.sh, without installing packages) and
#                      Meta+Shift+W for the pen widget
#   --pen-garage       with --pen: also install and enable plasma-fusion-pen-garage.service (only
#                      after hand check V2 showed that the laptop reports the pen's garage)
#   --screens          run the Global Theme's ensure-topbars.js: a top bar on every screen (and a
#                      dock while the settings page's "Dock on every screen" is on)
#   --shortcuts        apply the Windows-style shortcut set again (normally once per config version)
#   --keep-shortcuts   do not apply the Windows-style shortcut set (Meta+N stays quick settings,
#                      Meta+V Klipper's pop-up)
#   --flatpak          opt-in: share GTK 3/4, fontconfig and icon themes read-only with Flatpak
#                      apps via per-user global overrides (off by default; reversible)
#   --no-flatpak       remove the Flatpak read-only overrides that Plasma Fusion added
#   --electron-wayland opt-in: export ELECTRON_OZONE_PLATFORM_HINT=auto in the session env for
#                      legacy Electron 28-37 apps (off by default; persisted across updates)
#   --no-electron-wayland
#                      turn off ELECTRON_OZONE_PLATFORM_HINT in the session env
#   --shadow-csd       opt-in (Plasma 6.8+ with Plasma Fusion title bars): add reversible KWin
#                      "Only shadow" rules for Chromium browsers and Steam (off by default)
#   --no-shadow-csd    remove the KWin "Only shadow" rules that Plasma Fusion added
#   -h, --help
#
# By default the layout is rebuilt only when the current panels are not the Plasma Fusion
# layout; an existing Plasma Fusion layout is migrated in place (panels, pins and cards kept).
# Running it twice gives the same result. Before changing anything it copies every
# file it may touch, plus the virtual desktops and shortcuts it changes, to
# ~/.local/state/plasma-fusion/backup-<UTC timestamp>/; tools/device/fusion-restore.sh puts
# that back.
#
# Upgrades (plasmafusionrc [Config] FusionConfigVersion): on a HOME that an earlier Plasma Fusion
# configured, a setting is changed only while it still holds a value an earlier Plasma Fusion wrote
# (or is unset); a value the user chose is kept. The changes and the kept values of an upgrade are
# listed in ~/.local/state/plasma-fusion/config-changes (docs/parts/device.md).
#
# What it sets (see docs/parts/lookandfeel.md for the reasons):
#   Fonts, cursor      first run only (plasmafusionrc [Setup] FontsAndCursor): kdeglobals
#                      [General] font, menuFont, toolBarFont Manrope 9.75, smallestReadableFont
#                      Manrope 9, [WM] activeFont Manrope SemiBold 10.5; cursor theme
#                      PlasmaFusion-cursors (plasma-apply-cursortheme) and a managed
#                      ~/.icons/default/index.theme fallback for XWayland/Wine/Java/Steam/Flutter/
#                      Flatpak apps (only when missing or Plasma Fusion-managed; never sets
#                      XCURSOR_THEME/XCURSOR_SIZE). The Global Themes carry neither, so
#                      light/dark switches keep the user's own fonts and cursor.
#   Global Theme       plasma-apply-lookandfeel -a org.plasmafusion.{dark,light}.desktop
#                      [--resetLayout]; kdeglobals [KDE] DefaultDarkLookAndFeel,
#                      DefaultLightLookAndFeel, AutomaticLookAndFeel
#   Top bar pop-ups    plasmashellrc [PlasmaViews][Panel <top bar id>] floatingApplets 1 (stock
#                      pop-ups float under the bar with rounded corners; read at shell start)
#   Quick settings     Meta+A opens the quick-settings pop-up (Meta+N with --keep-shortcuts):
#                      set when the widget has no key yet or still the earlier Plasma Fusion one
#                      (the dead entry of a widget dropped by an earlier layout rebuild is removed
#                      first); a key the user chose is kept
#   Copy text          Meta+Shift+T (when no other action holds it; a key the user chose is kept):
#                      "Copy Text from Screen", the selected area's text to the clipboard
#                      (plasma-fusion-copytext; Spectacle's region capture and its Extract Text
#                      without the tesseract command) (a kglobalaccel component in
#                      ~/.local/share/kglobalaccel/, removed by fusion-restore.sh)
#   Quick Look         Space in Dolphin previews the selected files (with the plasma-fusion-quicklook
#                      package; "Select Files and Folders" keeps its button but not Space; a Space
#                      the user gave an action is kept) (~/.local/share/kxmlgui5/dolphin/dolphinui.rc,
#                      put back by fusion-restore.sh)
#   Workspaces         four virtual desktops Work, Design, Media, Chat in one row (with the
#                      dynamic workspaces on, kwinrc [Plugins] plasmafusion-workspacesEnabled,
#                      only the existing ones are named: none is created)
#   Shortcuts          Meta+1..4 switch workspace (added to "Switch to Desktop 1..4", removed
#                      from "activate task manager entry 1..4")
#   Window switcher    kwinrc [TabBox] and [TabBoxAlternative] LayoutName, DesktopMode 0 (the
#                      switcher has its own "This workspace / All workspaces" tabs),
#                      HighlightWindows false
#   Overview           kwinrc [Effect-overview] BorderActivate 9 (hot corner off) or 7
#   Tiling             6 px padding on every screen and workspace; the untouched default
#                      25/50/25 layout gets its right column split top/bottom
#   Blur               kwinrc [Effect-blur] BlurStrength 13, NoiseStrength 0, Saturation 140
#   Title bar          kwinrc [org.kde.kdecoration2] BorderSizeAuto false (theme border size)
#   KWin scripts       kwinrc [Plugins] plasmafusion-snapEnabled, plasmafusion-attachEnabled,
#                      plasmafusion-placementEnabled (window placement memory),
#                      plasmafusion-scratchpadEnabled (drop-down scratchpad and sticky floating),
#                      sheetEnabled;
#                      [Outline] QmlPath (snap-zone preview of plasmafusion-snap)
#   Lock screen        tools/device/lockscreen-enable.sh (org.plasmafusion.lockshell);
#                      kscreenlockerrc [Greeter] wallpaper PlasmaFusion
#   Tooltips           plasmarc [PlasmaToolTips] Delay 300
#   OSD                plasmarc [OSD] Enabled, kbdLayoutChangedEnabled
#   Notifications      plasmanotifyrc [Notifications] PopupPosition TopRight, PopupTimeout 5000;
#                      [Jobs] PermanentPopups false (file-copy progress pop-ups close after the
#                      timeout; the progress stays in the notification list; research D-desktop)
#   KRunner            krunnerrc [General] FreeFloating true (centred, as the dock's Search)
#   Desktop (in place) an existing Plasma Fusion layout: the "Desktop" containment becomes Folder
#                      View (desktop icons) with the Plasma Fusion keys, portrait card positions,
#                      top bar solid next to maximized windows, tray items hidden, the app menu
#                      only for its own screen, the pen widget added to the top bar
#   Shortcuts (Windows set, once per version) Meta+Space, Meta+S, Alt+Space and Search: the
#                      launcher (KRunner's other keys move there); Alt+F2 KRunner (also given back
#                      once on a HOME an earlier release configured, while the launcher still has
#                      it and KRunner has no key); Meta+A quick settings; Meta+N the
#                      notification list; Meta+V the clipboard sheet (Klipper's pop-up at the
#                      pointer loses it); Ctrl+Meta+Alt+V copy clipboard as plain text;
#                      Meta+PageUp / Meta+Backspace maximize / restore (top / bottom move to
#                      Meta+Alt+Up/Down); Meta+Tab Overview; Meta+Alt+1..9 dock apps; every other
#                      holder of these keys loses them
#   Window switcher    kwinrc [TabBox] DelayTime 120 (a quick Alt+Tab shows no switcher)
#   KWin tablet        kwinrc [Plugins] plasmafusion-tabletEnabled; plasmafusion_navigationEnabled
#                      (the compiled tablet navigation effect, when its package is installed)
#   On-screen keyboard kwinrc [Wayland] InputMethod empty in laptop posture, unless quick settings'
#                      keyboard policy is On touch (quick settings writes it from then on); plasmakeyboardrc [General] diacriticsPopupEnabled false (no
#                      accent pop-up on a held physical key)
#   Text rendering     greyscale antialiasing, slight hinting: ~/.config/fontconfig/fonts.conf and
#                      kdeglobals [General] Xft* as System Settings > Fonts writes them (GTK too)
#   Session env        ~/.config/plasma-workspace/env/plasma-fusion-session.sh, from the next
#                      login: GTK_USE_PORTAL=1 (GTK file dialogs through the portal: KDE's),
#                      QSG_DISTANCEFIELD_ANTIALIASING=gray (greyscale Qt Quick text), and
#                      optionally ELECTRON_OZONE_PLATFORM_HINT=auto (--electron-wayland)
#   Power tiers        plasma-fusion-powerfx.service installed, enabled and started
#   App icons          plasma-fusion-app-icons.service installed, enabled and started: every app's
#                      own icon on a Fusion tile in ~/.local/share/icons/PlasmaFusion{,-Dark}
#   LibreOffice        ~/.local/bin/libreoffice (and ~/.local/bin/soffice when soffice is in PATH)
#                      -> plasma-fusion-libreoffice (XWayland only while a screen at 100 % sits
#                      next to a scaled one, tdf#141578) and the hidden soffice.desktop
#   Terminal, editor   konsolerc default profile "Plasma Fusion"; katerc/kwriterc colour theme
#                      "Plasma Fusion Dark" (the boards draw a dark terminal and code window in
#                      both variants)
#   Previous look      only while it does not exist yet: the look from before Plasma Fusion (the
#                      newest backup taken under another Global Theme) saved as the Global Theme
#                      "My previous desktop", org.plasmafusion.previous.desktop
#                      (tools/device/previous-theme.py)
#   Login check        tools/device/gate/plasma-fusion-gate.sh as
#                      ~/.local/share/plasma-fusion/gate/plasma-fusion-gate.sh, its env stub
#                      ~/.config/plasma-workspace/env/plasma-fusion-gate.sh and
#                      plasma-fusion-gate-notify.service; then records the installed Plasma
#                      versions and lock-screen files as tested and turns back on what a login
#                      switched off (docs/parts/gate.md)
set -euo pipefail

DARK=org.plasmafusion.dark.desktop
LIGHT=org.plasmafusion.light.desktop
SWITCHER=org.plasmafusion.switcher
KWIN_SCRIPTS=(plasmafusion-snap plasmafusion-attach plasmafusion-tablet plasmafusion-placement plasmafusion-scratchpad)
DESKTOP_NAMES=(Work Design Media Chat)
TILE_PADDING=6
BLUR_STRENGTH=13
BLUR_NOISE=0
BLUR_SATURATION=140
TOOLTIP_DELAY=300
# Alt+Tab shows the switcher only when Alt is held this long (KWin's default is 90 ms).
TABBOX_DELAY=120
# plasmafusionrc [Config] FusionConfigVersion written by this script. 1: every release before it
# (0918220 to d4afee8), which wrote no version.
CONFIG_VERSION=2
# Fonts and cursor (set once, see section 1b). Manrope 13 px for text, menus and toolbars,
# 12 px for the smallest readable text, window titles Manrope SemiBold 14 px.
UI_FONT=Manrope,9.75,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0
SMALL_FONT=Manrope,9,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0
TITLE_FONT=Manrope,10.5,-1,5,600,0,0,0,0,0,0,0,0,0,0,1,,0,0
CURSOR_THEME=PlasmaFusion-cursors
CURSOR_DEFAULT_REL=.icons/default/index.theme
CURSOR_DEFAULT_MARKER='# Managed by Plasma Fusion (fusion-config.sh); removed by fusion-restore.sh.'
NOTIFICATION_TIMEOUT=5000
# Qt key codes (modifiers | key).
META=$((0x10000000)) CTRL=$((0x04000000)) ALT=$((0x08000000)) SHIFT=$((0x02000000))
K_SPACE=$((0x20)) K_TAB=$((0x01000001)) K_UP=$((0x01000013)) K_DOWN=$((0x01000015)) K_F2=$((0x01000031))
K_LEFT=$((0x01000012)) K_RIGHT=$((0x01000014)) K_PAGEUP=$((0x01000016)) K_BACKSPACE=$((0x01000003))
# Global shortcut for the quick-settings pop-up (org.plasmafusion.quicksettings): Qt key code and
# QKeySequence text. The Windows-style set (owner decision 6) gives it Meta+A and Meta+N opens it on
# the notification list; without that set (--keep-shortcuts) it keeps Meta+N, as before.
QS_OLD_SHORTCUT=$((META + 0x4e))
QS_OLD_SHORTCUT_TEXT=Meta+N
QS_SHORTCUT=$((META + 0x41))
QS_SHORTCUT_TEXT=Meta+A
# Pen menu widget (org.plasmafusion.pen), with --pen.
PEN_WIDGET=org.plasmafusion.pen
# Live chips widget (org.plasmafusion.livechips, docs/parts/shell-livechips.md).
CHIPS_WIDGET=org.plasmafusion.livechips
# Drag Shelf widget (org.plasmafusion.dragshelf, docs/parts/shell-dragshelf.md).
DRAGSHELF_WIDGET=org.plasmafusion.dragshelf
# The desktop containment (TABLET2 H1); the layout migration names it when it is installed.
DESKTOP_CONTAINMENT=org.plasmafusion.desktop
PEN_SHORTCUT=$((META + SHIFT + 0x57))
PEN_SHORTCUT_TEXT=Meta+Shift+W
# Meta+N: a kglobalaccel service component (a desktop file in ~/.local/share/kglobalaccel/, the way
# System Settings adds a command shortcut) that asks the quick-settings widget to open on its
# notification list: it writes the widget's [General] openRequest = "notifications:<ms>".
NOTIFY_COMPONENT=org.plasmafusion.notifications.desktop
NOTIFY_SHORTCUT=$((META + 0x4e))
# Meta+Shift+T (PowerToys' Text Extractor key; no KWin, Plasma or Spectacle default holds it in 6.7):
# copy text from the screen (Spectacle's area selection and Tesseract), a component made the same way.
COPYTEXT_COMPONENT=org.plasmafusion.copytext.desktop
COPYTEXT_SHORTCUT=$((META + SHIFT + 0x54))
# Meta+V: the same kind of component for quick settings' clipboard sheet ("clipboard:<ms>"). Plasma
# gives Meta+V to Klipper's "Show Clipboard Items at Mouse Position" (plasmashell /
# show-on-mouse-pos), which loses it with the Windows-style set and gets it back from
# fusion-restore.sh; with --keep-shortcuts Klipper keeps it.
CLIPBOARD_COMPONENT=org.plasmafusion.clipboard.desktop
CLIPBOARD_SHORTCUT=$((META + 0x56))
# Ctrl+Meta+Alt+V: the same kind of component to strip formatting from the current clipboard text
# through quick settings ("plain:<ms>"). Nothing in stock Plasma holds it; with --keep-shortcuts or
# on upgrade it is bound only when free so an existing binding is never stolen.
PLAIN_CLIPBOARD_COMPONENT=org.plasmafusion.plain-clipboard.desktop
PLAIN_CLIPBOARD_SHORTCUT=$((CTRL + META + ALT + 0x56))
LAUNCHER_ACTION="activate application launcher"
# plasmafusionrc [Shortcuts] KRunnerKey: Alt+F2 went back to KRunner (apply_krunner_key_upgrade).
KRUNNER_KEY_VERSION=1
# plasmafusionrc [Shortcuts] ClipboardKey: Meta+V went to the clipboard sheet (apply_clipboard_key_upgrade).
CLIPBOARD_KEY_VERSION=1
# plasmafusionrc [Shortcuts] PlainClipboardKey: Ctrl+Meta+Alt+V was offered once (apply_plain_clipboard_key_upgrade).
PLAIN_CLIPBOARD_KEY_VERSION=1
# The on-screen keyboard (plasma-keyboard) as kwinrc [Wayland] InputMethod names it on Fedora;
# section 4 takes the copy in the system data directories (XDG_DATA_DIRS) where there is one.
OSK_DESKTOP=/usr/share/applications/org.kde.plasma.keyboard.desktop
# Window switcher: KWin hands every window to org.plasmafusion.switcher (DesktopMode 0), which
# opens on "This workspace" and filters the list itself; its "All workspaces" tab needs the
# full list. Alt+Tab keeps KWin's default ("Walk Through Windows"); the Windows-style shortcut set
# (section 1, unless --keep-shortcuts) gives Meta+Tab to Overview.
TABBOX_DESKTOP_MODE=0
TABBOX_ALT_DESKTOP_MODE=0
OUTLINE_QML=kwin/scripts/plasmafusion-snap/contents/outline/outline.qml
LOCKSHELL=org.plasmafusion.lockshell
WALLPAPER=PlasmaFusion
KONSOLE_PROFILE="Plasma Fusion.profile"
EDITOR_THEME="Plasma Fusion Dark"
PREVIOUS_LNF=org.plasmafusion.previous.desktop
GATE_UNIT_NAME=plasma-fusion-gate-notify.service
GATE_STUB_REL=plasma-workspace/env/plasma-fusion-gate.sh
GATE_UNIT_REL=systemd/user/$GATE_UNIT_NAME
GATE_WANTS_REL=systemd/user/xdg-desktop-autostart.target.wants/$GATE_UNIT_NAME
NOTIFICATIONS_VENDOR=/usr/lib/systemd/user/plasma-plasmashell.service
NOTIFICATIONS_SHELL=/usr/bin/plasmashell
NOTIFICATIONS_SELECTOR=/usr/libexec/plasma-fusion/plasma-fusion-notifications-select
NOTIFICATIONS_NOTIFY=/usr/libexec/plasma-fusion/plasma-fusion-notifications-notify
NOTIFICATIONS_WATCH=/usr/libexec/plasma-fusion/plasma-fusion-notifications-watch
NOTIFICATIONS_ROOT=/usr/lib64/libexec/plasma-fusion/qt6/plugins
NOTIFICATIONS_DROPIN_REL=systemd/user/plasma-plasmashell.service.d/20-plasma-fusion-notifications.conf
NOTIFICATIONS_NOTIFY_NAME=plasma-fusion-notifications-notify.service
NOTIFICATIONS_NOTIFY_REL=systemd/user/$NOTIFICATIONS_NOTIFY_NAME
NOTIFICATIONS_WATCH_REL=systemd/user/plasma-fusion-notifications-watch@.service
NOTIFICATIONS_WANTS_REL=systemd/user/xdg-desktop-autostart.target.wants/$NOTIFICATIONS_NOTIFY_NAME
NOTIFICATIONS_FILES=("$NOTIFICATIONS_DROPIN_REL" "$NOTIFICATIONS_NOTIFY_REL" "$NOTIFICATIONS_WATCH_REL"
  "$NOTIFICATIONS_WANTS_REL")
SESSION_WANTS_REL=systemd/user/graphical-session.target.wants
SESSION_ENV_REL=plasma-workspace/env/plasma-fusion-session.sh
FLATPAK_FILESYSTEMS=(
  xdg-config/gtk-3.0:ro
  xdg-config/gtk-4.0:ro
  xdg-config/fontconfig:ro
  xdg-data/icons:ro
)
SHADOW_CSD_UUID_CHROMIUM=50467368-6164-4f77-8001-6368726f6d69
SHADOW_CSD_UUID_STEAM=50467368-6164-4f77-8002-737465616d63
SHADOW_CSD_UUIDS=("$SHADOW_CSD_UUID_CHROMIUM" "$SHADOW_CSD_UUID_STEAM")

DRY=0 VARIANT='' AUTO='' LAYOUT=auto HOT_CORNER=0 FONTS=0 INSTALL=
PEN=0 PEN_GARAGE=0 SCREENS=0 SHORTCUTS=auto FLATPAK='' ELECTRON_WAYLAND='' SHADOW_CSD=''
HERE=$(cd "$(dirname "$0")" && pwd)
usage() {
  local text
  text=$(sed -n '/^#   fusion-config.sh/,/^#   -h/p' "$0" | sed 's/^# \{0,1\}//')
  if [ -n "${PF_CLI_NAME:-}" ]; then
    printf '%s\n' "${text/fusion-config.sh/$PF_CLI_NAME}"
  else
    printf '%s\n' "$text"
  fi
}
while [ $# -gt 0 ]; do
  case $1 in
    --install)
      [ $# -ge 2 ] || { echo "--install needs a directory" >&2; exit 2; }
      INSTALL=$(cd "$2" && pwd) || exit 2
      shift ;;
    --dry-run) DRY=1 ;;
    --light) VARIANT=light ;;
    --dark) VARIANT=dark ;;
    --auto) AUTO=1 ;;
    --no-auto) AUTO=0 ;;
    --reset-layout) LAYOUT=reset ;;
    --keep-layout) LAYOUT=keep ;;
    --hot-corner) HOT_CORNER=1 ;;
    --fonts) FONTS=1 ;;
    --pen) PEN=1 ;;
    --pen-garage) PEN_GARAGE=1 ;;
    --screens) SCREENS=1 ;;
    --shortcuts) SHORTCUTS=apply ;;
    --keep-shortcuts) SHORTCUTS=keep ;;
    --flatpak) FLATPAK=enable ;;
    --no-flatpak) FLATPAK=disable ;;
    --electron-wayland) ELECTRON_WAYLAND=1 ;;
    --no-electron-wayland) ELECTRON_WAYLAND=0 ;;
    --shadow-csd) SHADOW_CSD=enable ;;
    --no-shadow-csd) SHADOW_CSD=disable ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
[ "$PEN_GARAGE" = 0 ] || [ "$PEN" = 1 ] || { echo "--pen-garage needs --pen" >&2; exit 2; }

die() { printf 'fusion-config: %s\n' "$*" >&2; exit 1; }
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/plasma-fusion
if [ "$DRY" = 0 ]; then
  mkdir -p "$STATE"
  exec 9>>"$STATE/setup-restore.lock" || die "cannot open setup/restore lock"
  flock -xn 9 || die "cannot lock $STATE/setup-restore.lock (setup or restore may be running)"
fi

# A later run (a package update) keeps the user's light, dark or automatic choice.
current_lnf=$(kreadconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage 2>/dev/null || true)
if [ -z "$VARIANT" ]; then
  [ "$current_lnf" = "$LIGHT" ] && VARIANT=light || VARIANT=dark
fi
if [ -z "$AUTO" ]; then
  AUTO=0
  if [ "$current_lnf" = "$DARK" ] || [ "$current_lnf" = "$LIGHT" ]; then
    [ "$(kreadconfig6 --file kdeglobals --group KDE --key AutomaticLookAndFeel 2>/dev/null || true)" = true ] && AUTO=1
  fi
fi
[ "$VARIANT" = light ] && LNF=$LIGHT || LNF=$DARK

CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}
DATA=${XDG_DATA_HOME:-$HOME/.local/share}
# Plasma Fusion's helper programs: the user's copy (--install) first, then a system package's
# (/usr/lib/plasma-fusion where the distribution has no /usr/libexec, such as Arch; the system
# profile on NixOS).
HELPER_DIRS=("$HOME/.local/libexec/plasma-fusion" /usr/local/libexec/plasma-fusion /usr/libexec/plasma-fusion /usr/lib/plasma-fusion
  /run/current-system/sw/libexec/plasma-fusion)
helper_path() { # $1 program name: prints the first installed copy
  local d
  for d in "${HELPER_DIRS[@]}"; do
    [ -x "$d/$1" ] && { echo "$d/$1"; return 0; }
  done
  return 1
}
# A setting the running session follows: plasma-fusion-config-write, which writes as kwriteconfig6
# does and makes sure the change notification reaches the bus (docs/parts/config-write.md;
# kwriteconfig6's own is lost when its process exits first, issue 291). The installed helper, else
# the one in this source tree; without either, kwriteconfig6 --notify with the same arguments, so
# the setting is still written (only its notification can be lost).
config_write() {
  local tool
  tool=$(helper_path plasma-fusion-config-write) || tool=$HERE/../../packages/config-write/plasma-fusion-config-write
  if [ -x "$tool" ]; then
    "$tool" "$@"
    return
  fi
  printf 'fusion-config: plasma-fusion-config-write is not installed: written with kwriteconfig6\n' >&2
  kwriteconfig6 --notify "$@"
}
# The keyboard keys tool; found again after --install copied the build (section 4).
KEYS_TOOL=${HELPER_DIRS[0]}/plasma-fusion-keyboard-keys
BACKUP=
CHANGES=0
STEP_FAILED=0

say() { printf '%s\n' "$*"; }
note() { printf '  %s\n' "$*"; }

# ---------- preflight ----------

for tool in kreadconfig6 kwriteconfig6 busctl python3 plasma-apply-lookandfeel; do
  command -v "$tool" >/dev/null || die "$tool is missing"
done
[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] || [ -S "${XDG_RUNTIME_DIR:-/nonexistent}/bus" ] ||
  die "no session bus: run this inside the Plasma session (or export DBUS_SESSION_BUS_ADDRESS)"
bus() { busctl --user "$@"; }
bus_json() { busctl --user --json=short "$@"; }
has_name() { bus call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus NameHasOwner s "$1" 2>/dev/null | grep -q true; }
has_name org.kde.KWin || die "KWin is not running on this session bus"
has_name org.kde.kglobalaccel || die "kglobalaccel is not running on this session bus"

# Run from outside the session (SSH with the session bus, with or without WAYLAND_DISPLAY): the
# Qt tools need the session's display, and the configuration cascade its XDG_CONFIG_DIRS (with
# ~/.config/kdedefaults, which startplasma always adds), so take them from the running
# plasmashell. Without the kdedefaults layer every key a Global Theme set would read as unset.
# Without a plasmashell, Qt tools run offscreen.
OUTSIDE=0
if [ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || [[ ":${XDG_CONFIG_DIRS:-}:" != *"/kdedefaults:"* ]]; then
  OUTSIDE=1
  shell_pid=$(bus call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s org.kde.plasmashell 2>/dev/null | awk '{print $2}')
  if [ -n "$shell_pid" ] && [ -r "/proc/$shell_pid/environ" ]; then
    while IFS= read -r -d '' kv; do
      case ${kv%%=*} in
        WAYLAND_DISPLAY|DISPLAY|XAUTHORITY|XDG_SESSION_TYPE|XDG_CURRENT_DESKTOP|XDG_CONFIG_DIRS|XDG_DATA_DIRS|KDE_FULL_SESSION|KDE_SESSION_VERSION|QT_QPA_PLATFORM)
          export "${kv?}" ;;
      esac
    done <"/proc/$shell_pid/environ"
  fi
  [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || export QT_QPA_PLATFORM=offscreen
  [[ ":${XDG_CONFIG_DIRS:-}:" == *"/kdedefaults:"* ]] ||
    echo "fusion-config: note: no running plasmashell to take XDG_CONFIG_DIRS from; values from ~/.config/kdedefaults read as unset" >&2
fi

package_dir() { # $1 type dir (plasma/look-and-feel, kwin/scripts...), $2 id
  local d
  # shellcheck disable=SC2086
  for d in "$DATA" ${INSTALL:+"$INSTALL/.local/share"} ${XDG_DATA_DIRS:-/usr/local/share:/usr/share}; do
    for base in ${d//:/ }; do
      [ -e "$base/$1/$2/metadata.json" ] && { echo "$base/$1/$2"; return 0; }
    done
  done
  return 1
}
# Where a data file is, or will be after --install: the user's data directory first, then the
# system's (the plasma-fusion package installs everything below /usr/share).
data_path() { # $1 path relative to a data directory
  local d base
  if [ -e "$DATA/$1" ] || { [ -n "$INSTALL" ] && [ -e "$INSTALL/.local/share/$1" ]; }; then
    echo "$DATA/$1"
    return 0
  fi
  # shellcheck disable=SC2086
  for d in ${XDG_DATA_DIRS:-/usr/local/share:/usr/share}; do
    for base in ${d//:/ }; do
      [ -e "$base/$1" ] && { echo "$base/$1"; return 0; }
    done
  done
  return 1
}
# A path in the system's data directories only (XDG_DATA_DIRS: /usr/share on Fedora, the system
# profile on NixOS), never the user's own. $1 path relative to a data directory
system_data_path() {
  local d dirs
  IFS=: read -r -a dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for d in "${dirs[@]}"; do
    [[ $d == /* ]] && [ -e "$d/$1" ] && { echo "$d/$1"; return 0; }
  done
  return 1
}
# LibreOffice itself in PATH (/usr/bin on Fedora), not Plasma Fusion's ~/.local/bin guard.
libreoffice_cmd_installed() { # NAME (libreoffice or soffice)
  local name=$1 d target
  local -a dirs fallback_dirs
  IFS=: read -r -a dirs <<<"${PATH:-}"
  IFS=: read -r -a fallback_dirs <<<"${PF_COMPAT_FALLBACK_DIRS-/usr/bin}"
  for d in "${dirs[@]}" "${fallback_dirs[@]}"; do
    [ -n "$d" ] && [ -f "$d/$name" ] && [ -x "$d/$name" ] || continue
    target=$(readlink -f "$d/$name" 2>/dev/null || printf '%s' "$d/$name")
    case $target in
      */plasma-fusion-libreoffice | */.plasma-fusion-libreoffice-wrapped) continue ;;
    esac
    return 0
  done
  return 1
}
libreoffice_installed() {
  libreoffice_cmd_installed libreoffice || libreoffice_cmd_installed soffice
}
# Quick Look (packages/quicklook-cpp, the plasma-fusion-quicklook package): its service menu is
# in Dolphin's shortcuts (Dolphin 26.04 and later) under this name.
QUICKLOOK_ACTION="servicemenu_plasma-fusion-quicklook.desktop::quicklook"
quicklook_installed() {
  command -v plasma-fusion-quicklook >/dev/null 2>&1 && data_path kio/servicemenus/plasma-fusion-quicklook.desktop >/dev/null
}
# Dolphin's interface file with Space given to Quick Look. $1 the user's copy
# (~/.local/share/kxmlgui5/dolphin/dolphinui.rc, which may not exist). Prints a status line, then
# the file to write:
#   set       Space given to Quick Look and taken from "Select Files and Folders" (its default key)
#   kept      Quick Look already has an entry (an earlier run, or a key the user chose)
#   taken:A   the user gave Space to action A: nothing changes
# Without a copy: a file of version 0, older than Dolphin's, which KXmlGui merges into Dolphin's
# interface keeping only its shortcuts (KXmlGuiVersionHandler), so menus and toolbars stay Dolphin's.
# Two actions on Space would be ambiguous and neither would run, hence selection mode loses it.
dolphin_ui_with_quicklook() {
  python3 - "$1" "$QUICKLOOK_ACTION" <<'PY'
import os
import sys
from xml.dom import minidom

path, action = sys.argv[1], sys.argv[2]
if os.path.exists(path):
    doc = minidom.parse(path)
else:
    doc = minidom.parseString('<!DOCTYPE gui SYSTEM "kpartgui.dtd">\n<gui name="dolphin" version="0"/>')
gui = doc.documentElement
props = next((e for e in gui.childNodes if e.nodeType == e.ELEMENT_NODE and e.tagName == "ActionProperties"), None)
if props is None:
    props = doc.createElement("ActionProperties")
    props.setAttribute("scheme", "Default")
    gui.appendChild(props)
entries = {e.getAttribute("name"): e for e in props.getElementsByTagName("Action")}


def keys(element):
    return [k.strip() for k in element.getAttribute("shortcut").split(";") if k.strip()]


def add(name, shortcut):
    element = doc.createElement("Action")
    element.setAttribute("name", name)
    element.setAttribute("shortcut", shortcut)
    props.appendChild(element)


if action in entries:
    print("kept")
    sys.exit(0)
taken = sorted(n for n, e in entries.items() if e.hasAttribute("shortcut") and "Space" in keys(e))
if taken:
    print("taken:" + taken[0])
    sys.exit(0)
add(action, "Space")
selection = entries.get("toggle_selection_mode")
if selection is None or not selection.hasAttribute("shortcut"):
    add("toggle_selection_mode", "")
print("set")
print(doc.toxml())
PY
}
# The entries the setup gave (Quick Look's Space, selection mode's none) taken out again, when
# Quick Look is no longer installed: Dolphin drops the entry of an action that is gone, but not
# selection mode's none, and Space would then do nothing. $1 Dolphin's file. Prints "emptied" when
# nothing else is left in a file of version 0 (it goes), else "removed" and the file to write;
# nothing when neither entry is there.
dolphin_ui_without_quicklook() {
  python3 - "$1" "$QUICKLOOK_ACTION" <<'PY'
import sys
from xml.dom import minidom

path, action = sys.argv[1], sys.argv[2]
doc = minidom.parse(path)
gui = doc.documentElement
props = next((e for e in gui.childNodes if e.nodeType == e.ELEMENT_NODE and e.tagName == "ActionProperties"), None)
if props is None:
    sys.exit(0)
removed = False
for element in list(props.getElementsByTagName("Action")):
    name, shortcut = element.getAttribute("name"), element.getAttribute("shortcut")
    if (name == action and shortcut == "Space") or (name == "toggle_selection_mode" and shortcut == ""):
        props.removeChild(element)
        removed = True
if not removed:
    sys.exit(0)
others = [e for e in gui.childNodes if e.nodeType == e.ELEMENT_NODE and e is not props]
if gui.getAttribute("version") == "0" and not others and not props.getElementsByTagName("Action"):
    print("emptied")
else:
    print("removed")
    print(doc.toxml())
PY
}
# Space in Dolphin shows the selected files in Quick Look. Only with Dolphin and Quick Look
# installed; Dolphin reads the file when it starts. QUICKLOOK_MARK records that the setup gave the
# keys, so that they are taken back once Quick Look is gone (and only then).
QUICKLOOK_MARK=$STATE/quicklook-space
ensure_quicklook_space() {
  local file=$DATA/kxmlgui5/dolphin/dolphinui.rc out status
  if ! command -v dolphin >/dev/null 2>&1; then
    note "Quick Look: Dolphin is not installed"
    return 0
  fi
  if ! quicklook_installed; then
    if [ -f "$QUICKLOOK_MARK" ] && [ -f "$file" ] && out=$(dolphin_ui_without_quicklook "$file" 2>/dev/null) && [ -n "$out" ]; then
      if [ "$out" = emptied ]; then
        note "remove $file (Quick Look is gone: Dolphin's own keys)"
        CHANGES=$((CHANGES + 1))
        [ "$DRY" = 1 ] || rm -f "$file"
      else
        install_text "$file" "${out#removed$'\n'}" || true
        note "Dolphin: Space is selection mode's again (Quick Look is gone), from Dolphin's next start"
      fi
    else
      note "Quick Look is not installed (the plasma-fusion-quicklook package): Dolphin's Space is left as it is"
    fi
    [ "$DRY" = 1 ] || rm -f "$QUICKLOOK_MARK"
    return 0
  fi
  if ! out=$(dolphin_ui_with_quicklook "$file" 2>/dev/null); then
    note "warning: $file could not be read; Dolphin's Space is left as it is"
    return 0
  fi
  status=${out%%$'\n'*}
  case $status in
    kept) note "Dolphin: Quick Look's key (kept)" ;;
    taken:*) note "Dolphin: Space belongs to ${status#taken:} (a key you chose); Quick Look stays in the context menu" ;;
    set)
      install_text "$file" "${out#*$'\n'}" || true
      note "Dolphin: Space shows Quick Look, from Dolphin's next start"
      if [ "$DRY" = 0 ]; then
        mkdir -p "${QUICKLOOK_MARK%/*}" && : >"$QUICKLOOK_MARK"
      fi
      ;;
  esac
}
# Per-user configuration files (GTK stylesheets): from the build with --install, otherwise the
# templates of a system-wide install (/usr/share/plasma-fusion/config).
CONFIG_SRC=
if [ -n "$INSTALL" ]; then
  [ ! -d "$INSTALL/.config" ] || CONFIG_SRC=$INSTALL/.config
else
  CONFIG_SRC=$(data_path plasma-fusion/config) || CONFIG_SRC=
fi
if [ -n "$INSTALL" ]; then
  [ -f "$INSTALL/.local/share/plasma/look-and-feel/$LNF/metadata.json" ] ||
    die "$INSTALL is not a Plasma Fusion build (no .local/share/plasma/look-and-feel/$LNF)"
else
  package_dir plasma/look-and-feel "$LNF" >/dev/null ||
    die "Global Theme $LNF is not installed (run with --install stage/home, or copy the build first)"
fi

# The configuration version this HOME has (0: never configured by Plasma Fusion; 1: an earlier
# release, which wrote no version but left its Global Theme or its fonts marker).
PREV_VERSION=$(kreadconfig6 --file plasmafusionrc --group Config --key FusionConfigVersion 2>/dev/null || true)
if ! [[ $PREV_VERSION =~ ^[0-9]+$ ]]; then
  PREV_VERSION=0
  if [[ $(kreadconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage) == org.plasmafusion.* ]] ||
    [ "$(kreadconfig6 --file plasmafusionrc --group Setup --key FontsAndCursor)" = "done" ]; then
    PREV_VERSION=1
  fi
fi
# The Windows-style shortcut set: once per configuration version, unless asked.
case $SHORTCUTS in
  apply) WINDOWS_SET=1 ;;
  keep) WINDOWS_SET=0 ;;
  *) [ "$PREV_VERSION" -lt "$CONFIG_VERSION" ] && WINDOWS_SET=1 || WINDOWS_SET=0 ;;
esac

# ---------- backup ----------

BACKUP_FILES=(
  kdeglobals kwinrc kglobalshortcutsrc plasmarc plasmanotifyrc plasmashellrc
  plasma-org.kde.plasma.desktop-appletsrc ksplashrc kcminputrc krunnerrc kscreenlockerrc
  konsolerc katerc kwriterc plasmafusionrc plasmakeyboardrc powerdevilrc
  gtk-3.0/settings.ini gtk-4.0/settings.ini xsettingsd/xsettingsd.conf Trolltech.conf
  gtk-3.0/gtk.css gtk-4.0/gtk.css gtk-3.0/plasma-fusion.css gtk-4.0/plasma-fusion.css
  systemd/user/plasma-kwin_wayland.service.d/plasma-fusion-lockscreen.conf
  "$GATE_STUB_REL" "$GATE_UNIT_REL" "$GATE_WANTS_REL" "${NOTIFICATIONS_FILES[@]}"
  fontconfig/fonts.conf "$SESSION_ENV_REL"
  systemd/user/plasma-fusion-powerfx.service "$SESSION_WANTS_REL/plasma-fusion-powerfx.service"
  systemd/user/plasma-fusion-pen-garage.service "$SESSION_WANTS_REL/plasma-fusion-pen-garage.service"
  systemd/user/plasma-fusion-app-icons.service "$SESSION_WANTS_REL/plasma-fusion-app-icons.service"
)
# Files below $DATA (XDG_DATA_HOME, default ~/.local/share), restored or removed the same way.
BACKUP_DATA=("kglobalaccel/$NOTIFY_COMPONENT" "kglobalaccel/$COPYTEXT_COMPONENT"
  "kglobalaccel/$CLIPBOARD_COMPONENT" "kglobalaccel/$PLAIN_CLIPBOARD_COMPONENT")
# Files below $HOME outside ~/.config and $DATA (restored or removed the same way).
LO_GUARD_REL=.local/bin/libreoffice
LO_SOFFICE_REL=.local/bin/soffice
LO_ENTRY_REL=.local/share/applications/soffice.desktop
DOLPHIN_UI_REL=.local/share/kxmlgui5/dolphin/dolphinui.rc
BACKUP_HOME=(.local/libexec/plasma-fusion "$LO_GUARD_REL" "$LO_SOFFICE_REL" "$LO_ENTRY_REL" "$DOLPHIN_UI_REL" "$CURSOR_DEFAULT_REL")
# Configuration files the build or the system templates would install are saved as well.
if [ -n "$CONFIG_SRC" ]; then
  while IFS= read -r -d '' f; do
    f=${f#"$CONFIG_SRC/"}
    case " ${BACKUP_FILES[*]} " in *" $f "*) ;; *) BACKUP_FILES+=("$f") ;; esac
  done < <(find "$CONFIG_SRC" -type f -print0 | sort -z)
fi
BACKUP_DIRS=(kdedefaults)

make_backup() {
  local stamp f target last n=0
  stamp=$(date -u +%Y%m%dT%H%M%SZ)
  mkdir -p "$STATE"
  BACKUP=$(mktemp -d "$STATE/.backup-$stamp.XXXXXX")
  trap 'rm -rf -- "$BACKUP"' EXIT
  mkdir -p "$BACKUP/config"
  : >"$BACKUP/manifest"
  for f in "${BACKUP_FILES[@]}" "${BACKUP_DIRS[@]}"; do
    if [ -e "$CONFIG/$f" ] || [ -L "$CONFIG/$f" ]; then
      mkdir -p "$BACKUP/config/$(dirname "$f")"
      cp -a "$CONFIG/$f" "$BACKUP/config/$f"
      echo "present $f" >>"$BACKUP/manifest"
    else
      echo "absent $f" >>"$BACKUP/manifest"
    fi
  done
  if [ -e "$HOME/.gtkrc-2.0" ]; then cp -a "$HOME/.gtkrc-2.0" "$BACKUP/gtkrc-2.0"; echo "present-home .gtkrc-2.0" >>"$BACKUP/manifest";
  else echo "absent-home .gtkrc-2.0" >>"$BACKUP/manifest"; fi
  for f in ${BACKUP_DATA[@]+"${BACKUP_DATA[@]}"}; do
    if [ -e "$DATA/$f" ] || [ -L "$DATA/$f" ]; then
      mkdir -p "$BACKUP/data/$(dirname "$f")"
      cp -a "$DATA/$f" "$BACKUP/data/$f"
      echo "present-data $f" >>"$BACKUP/manifest"
    else
      echo "absent-data $f" >>"$BACKUP/manifest"
    fi
  done
  for f in "${BACKUP_HOME[@]}"; do
    if [ -e "$HOME/$f" ] || [ -L "$HOME/$f" ]; then
      mkdir -p "$BACKUP/home/$(dirname "$f")"
      cp -a "$HOME/$f" "$BACKUP/home/$f"
      echo "present-file $f" >>"$BACKUP/manifest"
    else
      echo "absent-file $f" >>"$BACKUP/manifest"
    fi
  done
  local lookandfeel automatic widgetstyle
  lookandfeel=$(kreadconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage) ||
    die "cannot read LookAndFeelPackage for backup"
  automatic=$(kreadconfig6 --file kdeglobals --group KDE --key AutomaticLookAndFeel) ||
    die "cannot read AutomaticLookAndFeel for backup"
  widgetstyle=$(kreadconfig6 --file kdeglobals --group KDE --key widgetStyle) ||
    die "cannot read widgetStyle for backup"
  {
    echo "created=$stamp"
    echo "lookandfeel=$lookandfeel"
    echo "automatic=$automatic"
    echo "widgetstyle=$widgetstyle"
    echo "variant=$VARIANT"
    echo "config-version=$PREV_VERSION"
  } >"$BACKUP/info"
  bus_json get-property org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager desktops >"$BACKUP/desktops.json"
  bus get-property org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager rows | awk '{print $2}' >"$BACKUP/rows"
  : >"$BACKUP/shortcuts"
  : >"$BACKUP/created-desktops"
  # Values of kwinrc [Wayland] InputMethod and the user services as they were, for fusion-restore.sh,
  # which has to tell KWin and systemd (a restored file alone changes neither).
  : >"$BACKUP/services"
  # Restore walks backup-*/ in lexical order, even after an older copy was removed.
  target=$STATE/backup-$stamp
  for last in "$target"_v[0-9][0-9][0-9][0-9][0-9][0-9]; do
    [[ -e $last || -L $last ]] || continue
    n=$((10#${last##*_v}))
  done
  if [[ -e $target || -L $target || $n != 0 ]]; then
    ((n < 999999)) || die "too many backups for $stamp"
    printf -v target '%s_v%06d' "$target" "$((n + 1))"
  fi
  mv -nT -- "$BACKUP" "$target"
  [[ ! -d $BACKUP ]] || die "cannot publish backup: $target already exists"
  trap - EXIT
  BACKUP=$target
  say "backup: $BACKUP"
}

# ---------- helpers ----------

# Human-readable key names for Qt key codes (printing only).
keyname() {
  python3 - "$@" <<'PY'
import sys
mods = [(0x10000000, "Meta"), (0x04000000, "Ctrl"), (0x08000000, "Alt"), (0x02000000, "Shift")]
special = {0x01000001: "Tab", 0x01000002: "Backtab", 0x60: "`", 0x7e: "~", 0x20: "Space",
           0x01000003: "Backspace", 0x01000012: "Left", 0x01000013: "Up", 0x01000014: "Right",
           0x01000015: "Down", 0x01000016: "PgUp", 0x01000017: "PgDown", 0x01000092: "Search"}
out = []
for arg in sys.argv[1:]:
    k = int(arg)
    parts = [n for m, n in mods if k & m]
    key = k & ~0xFE000000
    if key in special:
        parts.append(special[key])
    elif 0x01000030 <= key <= 0x01000052:
        parts.append("F%d" % (key - 0x01000030 + 1))
    elif 0x20 < key < 0x7f:
        parts.append(chr(key).upper())
    else:
        parts.append(hex(key))
    out.append("+".join(parts))
print(", ".join(out) if out else "none")
PY
}

# Read one config key as the session sees it (user file over kdedefaults and the system files).
# REPLY = the value, or $UNSET when no layer sets it. $1 file, $2 group (nested groups separated by
# "/"), $3 key
UNSET=__plasma_fusion_unset__
# The compiled Plasma Fusion decoration (plasma-fusion-decoration) as KWin would find it.
cpp_decoration_installed() {
  local d dirs
  IFS=: read -r -a dirs <<<"${QT_PLUGIN_PATH:-}"
  for d in "${dirs[@]}" /usr/lib64/qt6/plugins /usr/lib/qt6/plugins /usr/lib/x86_64-linux-gnu/qt6/plugins /run/current-system/sw/lib/qt-6/plugins; do
    [ -n "$d" ] && [ -f "$d/org.kde.kdecoration3/org.plasmafusion.decoration.so" ] && return 0
  done
  return 1
}
aurorae_installed() {
  local d dirs=()
  IFS=: read -r -a dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for d in "$DATA" ${INSTALL:+"$INSTALL/.local/share"} "${dirs[@]}"; do
    [ -n "$d" ] && [ -f "$d/aurorae/themes/$1/metadata.desktop" ] && return 0
  done
  return 1
}
decoration_held() {
  local status=0
  [ -e "$STATE/gate/off" ] || return 1
  grep -q '^decoration[[:space:]]' "$STATE/gate/off" || status=$?
  [ "$status" != 1 ] # An unreadable record cannot rule out a hold.
}
decoration_gate_ok() {
  local gate=$HERE/gate/plasma-fusion-gate.sh tested='' f
  [ -f "$gate" ] || return 0
  for f in "$HERE/../../tested-plasma.txt" "$HERE/../../packaging/tested-plasma.txt"; do
    [ -f "$f" ] && { tested=$(cd "$(dirname "$f")" && pwd)/tested-plasma.txt; break; }
  done
  PF_GATE_TESTED=$tested bash "$gate" decoration-ok >/dev/null 2>&1
}
apply_decoration_after_lnf() {
  local keep=$1 abi_ok=$2 v left='' why='ABI does not match'
  if [ "$keep" = 1 ]; then
    note "title bars: the compiled Plasma Fusion decoration stays chosen"
    set_key kwinrc org.kde.kdecoration2 library org.plasmafusion.decoration
    set_key kwinrc org.kde.kdecoration2 theme ""
    return 0
  fi
  # A Global Theme apply removes user kwinrc [org.kde.kdecoration2] library/theme and exposes
  # kdedefaults (org.plasmafusion.decoration). When the compiled plugin is missing or does not
  # match the installed KDecoration/Qt ABI, write the safe fallback before section 4's KWin
  # reconfigure so KWin never loads an incompatible .so. When not already held, section 8 removes
  # this temporary override right before gate deploy so deploy records the hold in gate/off.
  read_key kwinrc org.kde.kdecoration2 library
  [ "$REPLY" = org.plasmafusion.decoration ] && [ "$abi_ok" = 0 ] || return 0
  cpp_decoration_installed || why='is not installed'
  [ "$VARIANT" = light ] && v=Light || v=Dark
  read_key plasmafusionrc Decoration ButtonStyle
  [ "$REPLY" = LeftCircles ] && left=-Left
  if aurorae_installed "PlasmaFusion$v$left"; then
    DECO_FALLBACK_LIB=org.kde.kwin.aurorae.v2
    DECO_FALLBACK_THEME=__aurorae__svg__PlasmaFusion$v$left
    note "title bars: compiled decoration ($why); using Aurorae ($DECO_FALLBACK_THEME)"
  else
    DECO_FALLBACK_LIB=org.kde.breeze
    DECO_FALLBACK_THEME=Breeze
    note "title bars: compiled decoration ($why); using Breeze"
  fi
  set_key kwinrc org.kde.kdecoration2 library "$DECO_FALLBACK_LIB"
  set_key kwinrc org.kde.kdecoration2 theme "$DECO_FALLBACK_THEME"
  [ "${DECO_WAS_HELD:-0}" = 1 ] || DEFER_DECO_HOLD=1
}
cpp_style_installed() {
  local d dirs=() sys=()
  IFS=: read -r -a dirs <<<"${QT_PLUGIN_PATH:-}" || true
  IFS=: read -r -a sys <<<"${PF_STYLE_SYSTEM_PLUGINS-/usr/lib64/qt6/plugins:/usr/lib/qt6/plugins:/usr/lib/x86_64-linux-gnu/qt6/plugins:/run/current-system/sw/lib/qt-6/plugins}" || true
  for d in "${dirs[@]}" "${sys[@]}"; do
    [ -n "$d" ] && [ -f "$d/styles/plasmafusionstyle.so" ] && return 0
  done
  return 1
}
style_record() {
  local d dirs=()
  if [ "${PF_STYLE_RECORD+set}" = set ]; then
    [ -n "$PF_STYLE_RECORD" ] && [ -f "$PF_STYLE_RECORD" ] || return 1
    REPLY=$PF_STYLE_RECORD
    return 0
  fi
  IFS=: read -r -a dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}" || true
  for d in "${dirs[@]}"; do
    [ -n "$d" ] && [ -f "$d/plasma-fusion/built-against/style" ] && { REPLY=$d/plasma-fusion/built-against/style; return 0; }
  done
  return 1
}
style_pkg_version() {
  local kind=$1 rpm_pkg pac_pkg dpkg_re nix_re out line n d v='' prog='' nosw=/run/current-system/sw
  # Ignore pre-KF6 releases without converting the major: 06 is 6 and huge majors must
  # reach kf_at_least for range checking.
  local kf_re='^0*([6-9]|[1-9][0-9]+)(\.[0-9]|$)'
  local -a tmo=()
  command -v timeout >/dev/null 2>&1 && tmo=(timeout 3)
  if [ "$kind" = qt ]; then
    rpm_pkg=qt6-qtbase pac_pkg=qt6-base dpkg_re='installed (qt6-base|qt6-qtbase)=' nix_re='qtbase-6\.[0-9]'
  else
    rpm_pkg=kf6-kconfig pac_pkg=kconfig dpkg_re='installed (kf6-kconfig|kconfig)=' nix_re='(kf6-kconfig|kconfig)-[0-9]'
  fi
  if command -v rpm >/dev/null 2>&1 && out=$(LC_ALL=C "${tmo[@]}" rpm -q --qf '%{VERSION}\n' "$rpm_pkg" 2>/dev/null) && [ -n "$out" ]; then
    # KConfig: every installed instance, once (kf_at_least needs each to qualify); Qt: the first.
    while IFS= read -r d; do
      [ -n "$d" ] || continue
      [[ ,$v, == *",$d,"* ]] || v+=${v:+,}$d
      [ "$kind" = kf ] || break
    done <<<"$out"
  elif command -v pacman >/dev/null 2>&1 && out=$(LC_ALL=C "${tmo[@]}" pacman -Q "$pac_pkg" 2>/dev/null) && [ -n "$out" ]; then
    v=${out#* }; v=${v#*:}; v=${v%%-*}
  elif command -v dpkg-query >/dev/null 2>&1 && out=$(LC_ALL=C "${tmo[@]}" dpkg-query -W -f '${db:Status-Status} ${source:Package}=${source:Version}\n' 2>/dev/null); then
    # Every installed version, once: binaries of one source at two versions (a half-done upgrade)
    # give a list, which never matches one Qt build; for KDE Frameworks every one has to qualify.
    while IFS= read -r line; do
      [[ $line =~ ^$dpkg_re ]] || continue
      d=${line#*=}; d=${d#*:}; [[ $d != *-* ]] || d=${d%-*}
      if [ "$kind" = kf ] && [[ ! $d =~ $kf_re ]]; then continue; fi
      [[ ,$v, == *",$d,"* ]] || v+=${v:+,}$d
    done <<<"$out"
  elif { prog=$(command -v nix-store 2>/dev/null) || { [ -x "$nosw/bin/nix-store" ] && prog=$nosw/bin/nix-store; }; } &&
      out=$(LC_ALL=C "${tmo[@]}" "$prog" --query --requisites "$nosw" 2>/dev/null); then
    while IFS= read -r line; do
      line=${line##*/}; line=${line#*-}
      if [[ $line =~ ^$nix_re ]]; then
        n=${line%%-[0-9]*}
        d=${line#"$n"-}; d=${d%%-*}
        if [ "$kind" = kf ] && [[ ! $d =~ $kf_re ]]; then continue; fi
        # KConfig: every version in the closure, once; Qt: the first.
        [[ ,$v, == *",$d,"* ]] || v+=${v:+,}$d
        [ "$kind" = kf ] || break
      fi
    done <<<"$out"
  fi
  [ -z "$v" ] || printf '%s\n' "$v"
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
style_abi_ok() {
  local rec line built_kf='' built_qt='' live_kf='' live_qt='' ver_re='^[0-9]+(\.[0-9]+)*$'
  STYLE_ABI_WHY=''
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
  live_qt=${PF_STYLE_QT_VERSION:-}
  [ -n "$live_qt" ] || live_qt=$(style_pkg_version qt) || true
  if [ -z "$live_qt" ]; then
    STYLE_ABI_WHY="installed Qt version could not be determined"
    return 1
  fi
  # Debian and Ubuntu number a repacked upstream tarball 6.11.2+dfsg (also +ds or +repack, with a
  # number or not): that is upstream Qt 6.11.2, the version a build records. Only such a suffix
  # goes, from each version of a list (two installed Qt versions, which so still never match one
  # build); any other one (6.11.2+really6.11.1, a downgrade) never matches.
  local qv stripped=''
  local -a qvs=()
  IFS=, read -r -a qvs <<<"$live_qt"
  for qv in "${qvs[@]}"; do
    [[ ! $qv =~ ^(.+)\+(dfsg|ds|repack)[0-9]*$ ]] || qv=${BASH_REMATCH[1]}
    stripped+=${stripped:+,}$qv
  done
  live_qt=$stripped
  if [ "$built_qt" != "$live_qt" ]; then
    STYLE_ABI_WHY="built against Qt $built_qt, installed Qt is $live_qt"
    return 1
  fi
  live_kf=${PF_STYLE_KF_VERSION:-}
  [ -n "$live_kf" ] || live_kf=$(style_pkg_version kf) || true
  if [ -z "$live_kf" ]; then
    STYLE_ABI_WHY="installed KF version could not be determined"
    return 1
  fi
  if ! kf_at_least "$built_kf" "$live_kf"; then
    STYLE_ABI_WHY="needs KF $built_kf or a later ${built_kf%%.*}.x, installed KF is $live_kf"
    return 1
  fi
  return 0
}
apply_widget_style() {
  local cur_eff want=PlasmaFusion why=''
  cur_eff=$(kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
  if cpp_style_installed && style_abi_ok; then
    note "widget style: PlasmaFusion"
    if [ "$cur_eff" != "$want" ]; then
      set_key kdeglobals KDE widgetStyle "$want"
    fi
  else
    if ! cpp_style_installed; then
      why="plasmafusionstyle.so not found"
    else
      why=${STYLE_ABI_WHY:-ABI mismatch}
    fi
    note "warning: widget style PlasmaFusion unavailable ($why); falling back to Breeze"
    if [ "$cur_eff" != Breeze ]; then
      set_key kdeglobals KDE widgetStyle Breeze
    else
      read_key kdeglobals KDE widgetStyle
      [ "$REPLY" = "$UNSET" ] || [ "$REPLY" = Breeze ] || set_key kdeglobals KDE widgetStyle Breeze
    fi
  fi
}
read_key() {
  local g groups=() part
  if [ "$1/$2/$3" = kwinrc/Plugins/plasmafusion_navigationEnabled ]; then
    # Only a successful read can tell setup that the user has no navigation preference.
    REPLY=$(read_navigation --default "$UNSET" 2>/dev/null)
    return
  fi
  IFS=/ read -r -a g <<<"$2"
  for part in "${g[@]}"; do groups+=(--group "$part"); done
  REPLY=$(kreadconfig6 --file "$1" "${groups[@]}" --key "$3" --default "$UNSET" 2>/dev/null) ||
    REPLY=$UNSET
}
show() { [ "$1" = "$UNSET" ] && printf '<unset>' || printf '%s' "${1:-<empty>}"; }

# Set one config key if it differs. $1 file, $2 group (nested groups separated by "/"),
# $3 key, $4 value
set_key() {
  local cur g groups=() part writer=config_write
  IFS=/ read -r -a g <<<"$2"
  for part in "${g[@]}"; do groups+=(--group "$part"); done
  read_key "$1" "$2" "$3" || return 1
  cur=$REPLY
  if [ "$cur" = "$4" ]; then
    note "$1 [${2//\//][}] $3 = $(show "$4") (unchanged)"
    return 0
  fi
  note "$1 [${2//\//][}] $3: $(show "$cur") -> $(show "$4")"
  CHANGES=$((CHANGES + 1))
  # KWin's EffectsHandler::configChanged loads an enabled effect. Save navigation silently
  # for the next login; only the version-checked load below may start it in this session.
  if [ "$1/$2/$3" = kwinrc/Plugins/plasmafusion_navigationEnabled ]; then
    writer=kwriteconfig6
  fi
  [ "$DRY" = 1 ] || "$writer" --file "$1" "${groups[@]}" --key "$3" -- "$4"
}

# Older settings modules wrote one literal group instead of three nested groups.
# Honor stored opt-outs once; never enable notifications from those legacy values.
migrate_lock_notifications() {
  local marker=$CONFIG/plasmafusionrc lock=$CONFIG/kscreenlockerrc current legacy key
  local previous=${1:-$lock}
  if { [ -e "$marker" ] || [ -L "$marker" ]; } && [ ! -r "$marker" ]; then
    return 1
  fi
  current=$(kreadconfig6 --file "$marker" --group Config --key LockNotificationGroupsVersion --default 0) || return 1
  [ "$current" != 1 ] || return 0
  if { [ -e "$previous" ] || [ -L "$previous" ]; } && [ ! -r "$previous" ]; then
    return 1
  fi
  for key in showNotifications showNotificationSummaries; do
    legacy=$(kreadconfig6 --file "$previous" --group 'Greeter][LnF][General' --key "$key" --default "$UNSET") || return 1
    [ "$legacy" = false ] || continue
    # Persist the user's choice even when an inherited default is already false.
    set_key "$lock" Greeter/LnF/General "$key" false || return 1
    if [ "$DRY" = 0 ]; then
      current=$(kreadconfig6 --file "$lock" --group Greeter --group LnF --group General --key "$key") || return 1
      [ "$current" = false ] || return 1
      current=$(kreadconfig6 --file kscreenlockerrc --group Greeter --group LnF --group General --key "$key") || return 1
      [ "$current" = false ] || return 1
    fi
  done
  set_key "$marker" Config LockNotificationGroupsVersion 1 || return 1
  if [ "$DRY" = 0 ]; then
    current=$(kreadconfig6 --file "$marker" --group Config --key LockNotificationGroupsVersion) || return 1
    [ "$current" = 1 ] || return 1
  fi
}

# A setting under the upgrade rule (BACKLOG S11): set on a first run; on a HOME an earlier Plasma
# Fusion configured, only while it is unset or still holds a value an earlier release wrote
# (PREVIOUS); a value the user chose is kept. Upgrades list both in config-changes.
# $1 file, $2 group, $3 key, $4 value, $5... previous Plasma Fusion values
managed_key() {
  local file=$1 group=$2 key=$3 new=$4 cur ok=0 p
  shift 4
  read_key "$file" "$group" "$key" || return 1
  cur=$REPLY
  if [ "$cur" = "$new" ]; then
    set_key "$file" "$group" "$key" "$new"
    return
  fi
  # The optional effect may already have a user preference before the first setup.
  [ "$cur" = "$UNSET" ] && ok=1
  if [ "$PREV_VERSION" = 0 ]; then
    [ "$file/$group/$key" = kwinrc/Plugins/plasmafusion_navigationEnabled ] || ok=1
  fi
  for p in "$@"; do [ "$cur" = "$p" ] && ok=1; done
  if [ "$ok" = 1 ]; then
    set_key "$file" "$group" "$key" "$new" || return
    upgrade_log changed "$file" "$group" "$key" "$cur" "$new"
  else
    note "$file [${group//\//][}] $key = $(show "$cur") (kept: the user's value; Plasma Fusion's is $(show "$new"))"
    upgrade_log kept "$file" "$group" "$key" "$cur" "$new"
  fi
}
UPGRADE_LOG=()
upgrade_log() { # STATUS FILE GROUP KEY OLD NEW (only for an upgrade from an earlier version)
  [ "$PREV_VERSION" -gt 0 ] && [ "$PREV_VERSION" -lt "$CONFIG_VERSION" ] || return 0
  local IFS=$'\t'
  UPGRADE_LOG+=("$*")
}

# kglobalaccel reads a key sequence as a structure of exactly four key codes (KF6 GlobalAccel's
# QKeySequence demarshaller), so every "(ai)" argument below carries four, unused ones 0. With fewer,
# libdbus fails a check while KWin reads the call; where libdbus makes its checks fatal (Ubuntu 26.10)
# KWin aborts, and with it the session (release-test VM, 2026-10-03).

# Current keys of a global shortcut as Qt key codes. $1 component, $2 action
# (kglobalaccel lists a desktop file's action without a key as the key 0, which is left out)
shortcut_get() {
  bus_json call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel shortcut as 4 "$1" "$2" "" "" 2>/dev/null |
    python3 -c 'import json,sys; print(" ".join(str(k) for k in json.load(sys.stdin)["data"][0] if k))' 2>/dev/null || true
}

# Give a global shortcut exactly the keys listed (none when empty). $1 component, $2 action, $3.. keys
shortcut_set() {
  local comp=$1 action=$2 cur want
  shift 2
  cur=$(shortcut_get "$comp" "$action")
  want="$*"
  # kglobalaccel may list the same keys in another order.
  # shellcheck disable=SC2086
  if [ "$(printf '%s\n' $cur | sort)" = "$(printf '%s\n' $want | sort)" ]; then
    # shellcheck disable=SC2086
    note "shortcut $comp / $action = $(keyname $cur) (unchanged)"
    return 0
  fi
  # shellcheck disable=SC2086
  note "shortcut $comp / $action: $(keyname $cur) -> $(keyname $want)"
  CHANGES=$((CHANGES + 1))
  [ "$DRY" = 1 ] && return 0
  printf '%s\t%s\t%s\n' "$comp" "$action" "$cur" >>"$BACKUP/shortcuts"
  bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel setForeignShortcut asai 4 "$comp" "$action" "" "" $# "$@" >/dev/null
}

# Add one key to a global shortcut (keeping its other keys). $1 component, $2 action, $3 key
shortcut_add() {
  local cur k keys=()
  cur=$(shortcut_get "$1" "$2")
  for k in $cur; do [ "$k" = "$3" ] || keys+=("$k"); done
  shortcut_set "$1" "$2" "$3" "${keys[@]}"
}

# Remove one key from a global shortcut (keeping its other keys). $1 component, $2 action, $3 key
shortcut_remove() {
  local cur k keys=()
  cur=$(shortcut_get "$1" "$2")
  for k in $cur; do [ "$k" = "$3" ] || keys+=("$k"); done
  shortcut_set "$1" "$2" "${keys[@]}"
}

plasmashell_eval() { # $1 script; prints the script's print() output
  bus call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s "$1" 2>/dev/null |
    python3 -c 'import sys,shlex; s=sys.stdin.read().strip(); print(shlex.split(s[2:])[0] if s.startswith("s ") else "")'
}

# The Plasma Fusion layout is in place when plasmashell shows a full-width top panel and a
# floating, fit-content bottom panel (the shape its layout script builds). The scripts here read a
# panel's length mode, floating and height only while its screen is there: for a panel of a
# monitor that was unplugged (Plasma 6.8 keeps it on that screen) plasmashell reads them from an
# invalid config group and crashes (WorkspaceScripting::Panel), which made this check answer "no"
# and an automatic setup reset the layout.
fusion_layout_present() {
  has_name org.kde.plasmashell || return 1
  [ "$(plasmashell_eval '
var top = false, dock = false, ps = panels();
for (var i = 0; i < ps.length; i++) {
    if (!(ps[i].screen >= 0 && ps[i].screen < screenCount)) continue;
    if (ps[i].location === "top" && ps[i].lengthMode === "fill") top = true;
    if (ps[i].location === "bottom" && ps[i].floating && ps[i].lengthMode === "fit") dock = true;
}
print(top && dock ? "yes" : "no");')" = yes ]
}

apply_lnf() {
  # krdb and the GTK bridge complain about X11 displays on a Wayland-only session; drop that.
  plasma-apply-lookandfeel "$@" >/dev/null 2> >(grep -v -e "Can't open display" -e "xcb_connect() failed" >&2 || true)
}

wait_panels() { # $1 minimum number of panels; prints how many there are
  local n=0
  for _ in $(seq 1 40); do
    n=$(plasmashell_eval 'print(panels().length)' || true)
    [ "${n:-0}" -ge "$1" ] 2>/dev/null && break
    sleep 0.5
  done
  echo "${n:-0}"
}

# True when plasmashell on this session bus is the one systemd runs as plasma-plasmashell.service
# (a normal Plasma login), so restarting that unit restarts this session's shell and no other.
shell_is_systemd_unit() {
  local pid unit_pid
  pid=$(bus call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s org.kde.plasmashell 2>/dev/null | awk '{print $2}')
  unit_pid=$(systemctl --user show -p MainPID --value plasma-plasmashell.service 2>/dev/null || true)
  [ -n "$pid" ] && [ "$pid" = "$unit_pid" ]
}

# Stop plasmashell (it writes its layout when it quits), so its files can be edited, and start it
# again. The systemd unit when it is this session's shell; otherwise kquitapp6, and the new shell
# gets this script's environment (from a terminal in the session) or the environment of the shell
# it replaces (run from outside the session, SSH).
# Before plasmashell is stopped: let it finish what the last change started. A shell stopped while its
# render thread still compiles the shaders of a new theme can crash on exit (Mesa's software
# renderer, llvmpipe, in VMs; 2026-10-03). Waits until the shell has used under 6 % of a core for a
# second, at most 20 s; with a GPU driver it returns within a second.
shell_settle() {
  local pid t0 t1 calm=0
  pid=$(bus call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s org.kde.plasmashell 2>/dev/null | awk '{print $2}')
  [ -n "$pid" ] && [ -r "/proc/$pid/stat" ] || return 0
  # utime + stime (fields 14 and 15; the name in parentheses may hold spaces)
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
SHELL_VIA_UNIT=0 SHELL_ENV=()
stop_plasmashell() {
  local pid
  SHELL_VIA_UNIT=0 SHELL_ENV=()
  shell_settle
  if shell_is_systemd_unit; then
    SHELL_VIA_UNIT=1
    systemctl --user stop plasma-plasmashell.service
  else
    if [ "$OUTSIDE" = 1 ]; then
      pid=$(bus call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s org.kde.plasmashell 2>/dev/null | awk '{print $2}')
      [ -z "$pid" ] || [ ! -r "/proc/$pid/environ" ] || mapfile -d '' SHELL_ENV <"/proc/$pid/environ"
    fi
    kquitapp6 plasmashell >/dev/null 2>&1 || true
  fi
  for _ in $(seq 1 40); do has_name org.kde.plasmashell || break; sleep 0.5; done
}
# Plasma's unit allows three starts a minute (plasma-plasmashell.service: StartLimitBurst=3,
# StartLimitIntervalSec=1min), and a setup run starts the shell twice: a second run within the minute
# hit the limit and left the session without a shell until the next login. reset-failed flushes the
# unit's start count (systemd.unit(5), StartLimitIntervalSec=) before each start asked for here.
reset_shell_start_limit() {
  systemctl --user reset-failed plasma-plasmashell.service >/dev/null 2>&1 || true
}
start_plasmashell() {
  if [ "$SHELL_VIA_UNIT" = 1 ]; then
    reset_shell_start_limit
    systemctl --user start plasma-plasmashell.service
  else
    mkdir -p "$STATE"
    if [ ${#SHELL_ENV[@]} -gt 0 ]; then
      env -i "${SHELL_ENV[@]}" setsid -f plasmashell 9>&- >>"$STATE/plasmashell.log" 2>&1 </dev/null
    else
      setsid -f plasmashell 9>&- >>"$STATE/plasmashell.log" 2>&1 </dev/null
    fi
  fi
  for _ in $(seq 1 60); do has_name org.kde.plasmashell && break; sleep 0.5; done
  wait_panels 1 >/dev/null
  sleep 2
}
restart_plasmashell() {
  if shell_is_systemd_unit; then
    shell_settle
    reset_shell_start_limit
    systemctl --user restart plasma-plasmashell.service
    for _ in $(seq 1 60); do has_name org.kde.plasmashell && break; sleep 0.5; done
    wait_panels 1 >/dev/null
    sleep 2
  else
    stop_plasmashell
    start_plasmashell
  fi
}

# Panel thickness is clamped to the Plasma style's minimum while a new panel view loads, which
# can briefly be the style's unprefixed (dock-sized) frame; set it again once the panels exist.
# The top bar follows the text size as the layout script sizes it (34 px at the design font,
# docs/parts/text-scale.md). In tablet posture the tablet script owns both sizes: left alone.
fix_panel_thickness() {
  if bus get-property org.kde.KWin /org/kde/KWin org.kde.KWin.TabletModeManager tabletMode 2>/dev/null | grep -q true; then
    echo "tablet posture: left to plasmafusion-tablet"
    return 0
  fi
  plasmashell_eval '
function textScale() {
    var pt = NaN;
    var font = ConfigFile("kdeglobals", "General").readEntry("font");
    if (font !== undefined && font !== null && String(font) !== "") pt = parseFloat(String(font).split(",")[1]);
    var s = pt > 0 ? pt / 9.75 : gridUnit / 18;
    return Math.max(0.85, Math.min(1.6, s));
}
var top = Math.round(34 * textScale());
var ps = panels(), fixed = [];
for (var i = 0; i < ps.length; i++) {
    var p = ps[i];
    if (!(p.screen >= 0 && p.screen < screenCount)) continue;
    if (p.location === "top" && p.lengthMode === "fill" && p.height !== top) { p.height = top; fixed.push("top bar " + top); }
    if (p.location === "bottom" && p.floating && p.lengthMode === "fit" && p.height !== 72) { p.height = 72; fixed.push("dock 72"); }
}
print(fixed.length ? "set " + fixed.join(", ") : "as designed");'
}

# Ids of the full-width top panels (the Plasma Fusion top bar) on the screens that are there.
top_panel_ids() {
  plasmashell_eval '
var ids = [], ps = panels();
for (var i = 0; i < ps.length; i++) {
    if (!(ps[i].screen >= 0 && ps[i].screen < screenCount)) continue;
    if (ps[i].location === "top" && ps[i].lengthMode === "fill") ids.push(ps[i].id);
}
print(ids.join(" "));' || true
}

# Stock pop-ups of a non-floating panel are attached to it with square corners; with
# plasmashellrc [PlasmaViews][Panel <id>] floatingApplets=1 they float under the bar with every
# corner rounded (Main and QuickSettings boards). Desktop scripting has no property for it and
# plasmashell reads it when it creates the panel view, so it takes effect at the next shell
# start. Returns 0 when a value was changed.
ensure_floating_applets() {
  local id changed=1 before
  for id in $(top_panel_ids); do
    before=$CHANGES
    set_key plasmashellrc "PlasmaViews/Panel $id" floatingApplets 1
    [ "$CHANGES" = "$before" ] || changed=0
  done
  return $changed
}

# A widget that plasmashell drops while rebuilding the layout (plasma-apply-lookandfeel
# --resetLayout, --reset-layout here, or a Global Theme applied with its layout in System
# Settings) keeps its global shortcut in kglobalaccel: the shell unloads the old containments
# without the per-widget clean-up. Such an "activate widget N" entry of a widget that is no
# longer in the layout file does nothing but keeps the key taken, so it is removed. Returns 0
# when an entry was (or, in a dry run, would be) removed. $1 Qt key code
release_dead_widget_key() {
  local appletsrc=$CONFIG/plasma-org.kde.plasma.desktop-appletsrc holders wid released=1
  [ -s "$appletsrc" ] || return 1
  holders=$(bus_json call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel globalShortcutsByKey "(ai)(i)" 4 "$1" 0 0 0 0 2>/dev/null |
    python3 -c '
import json, sys
# KGlobalShortcutInfo: action, action name, component, component name, context, ...
for s in json.load(sys.stdin)["data"][0]:
    if s[2] == "plasmashell" and s[0].startswith("activate widget "):
        print(s[0][len("activate widget "):])' 2>/dev/null || true)
  for wid in $holders; do
    case $wid in '' | *[!0-9]*) continue ;; esac
    grep -Eq "^\[Containments\]\[$wid\]|^\[Containments\]\[[0-9]+\]\[Applets\]\[$wid\]" "$appletsrc" && continue
    note "shortcut plasmashell / activate widget $wid: $(keyname "$1") -> removed (widget $wid is no longer in the layout)"
    CHANGES=$((CHANGES + 1))
    released=0
    [ "$DRY" = 1 ] || bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel unregister ss plasmashell "activate widget $wid" >/dev/null || true
  done
  return $released
}

# Every action holding a key, as "component<TAB>action" lines. $1 Qt key code
key_holders() {
  bus_json call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel globalShortcutsByKey "(ai)(i)" 4 "$1" 0 0 0 0 2>/dev/null |
    python3 -c '
import json, sys
# KGlobalShortcutInfo: action, action name, component, component name, context, ...
for s in json.load(sys.stdin)["data"][0]:
    print(s[2] + "\t" + s[0])' 2>/dev/null || true
}

# Give a key to one action only: every other action that holds it loses it (each change is
# recorded in the backup, so fusion-restore.sh gives the keys back). $1 component, $2 action,
# $3 Qt key code
shortcut_claim() {
  local comp action
  while IFS=$'\t' read -r comp action; do
    [ -n "$comp" ] || continue
    [ "$comp" = "$1" ] && [ "$action" = "$2" ] && continue
    shortcut_remove "$comp" "$action" "$3"
  done < <(key_holders "$3")
  shortcut_add "$1" "$2" "$3"
}

# A widget's global shortcut ("activate widget <id>", set through the widget as the shell does;
# one key per widget). Set when the widget has none yet or still has REPLACE (the key an earlier
# Plasma Fusion gave it); a key the user chose is kept. A dead entry of a widget dropped by an
# earlier layout rebuild is cleared first. With CLAIM=claim every other holder of the key loses it
# (the Windows-style set); otherwise the key is only taken when it is free.
# fusion-restore.sh gives the widget its old key back (recorded like the other shortcuts).
# $1 plugin, $2 Qt key code, $3 key text, $4 label, $5 REPLACE key text or "", $6 claim|free
ensure_widget_shortcut() {
  local plugin=$1 code=$2 text=$3 label=$4 replace=${5:-} mode=${6:-free} found entry id cur free released old comp action
  # Lowest screen first: the key goes to the widget of the main bar only (quick settings is in
  # every screen's top bar; a removed bar would take the key with it).
  found=$(plasmashell_eval "
var out = [], ps = panels();
for (var i = 0; i < ps.length; i++) {
    var ws = ps[i].widgets(\"$plugin\");
    for (var j = 0; j < ws.length; j++) out.push((ps[i].screen < 0 ? 999 : ps[i].screen) + \":\" + ws[j].id + \"=\" + ws[j].globalShortcut);
}
out.sort(function (a, b) { return parseInt(a, 10) - parseInt(b, 10); });
print(out.join(\" \"));" || true)
  [ -n "$found" ] || { note "$label: widget not in a panel (no shortcut set)"; return 0; }
  local first=1
  for entry in $found; do
    entry=${entry#*:}
    id=${entry%%=*} cur=${entry#*=}
    if [ "$first" = 0 ]; then
      note "$label widget $id: another screen's bar (the shortcut stays with the main one)"
      continue
    fi
    first=0
    if [ "$cur" = "$text" ]; then
      note "$label widget $id shortcut = $text (unchanged)"
      continue
    fi
    if [ -n "$cur" ] && [ "$cur" != "$replace" ]; then
      note "$label widget $id shortcut = $cur (kept: set by the user)"
      continue
    fi
    released=1
    release_dead_widget_key "$code" && released=0
    if [ "$mode" = claim ]; then
      while IFS=$'\t' read -r comp action; do
        [ -n "$comp" ] || continue
        [ "$comp" = plasmashell ] && [ "$action" = "activate widget $id" ] && continue
        # Dead widget entries were handled above (removed, not recorded as a change to undo).
        [[ $comp == plasmashell && $action == "activate widget "* ]] &&
          ! grep -Eq "^\[Containments\]\[[0-9]+\]\[Applets\]\[${action#activate widget }\]" "$CONFIG/plasma-org.kde.plasma.desktop-appletsrc" && continue
        shortcut_remove "$comp" "$action" "$code"
      done < <(key_holders "$code")
      free=true
    else
      free=$(bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel globalShortcutAvailable "(ai)s" 4 "$code" 0 0 0 plasmashell 2>/dev/null | awk '{print $2}' || true)
      # A dry run removes nothing, so the key only counts as free after the removal it would do.
      [ "$DRY" = 1 ] && [ "$released" = 0 ] && free=true
    fi
    if [ "$free" != true ]; then
      note "$label widget $id: $text is in use or could not be checked (no shortcut set)"
      continue
    fi
    note "$label widget $id shortcut: ${cur:-<none>} -> $text"
    CHANGES=$((CHANGES + 1))
    [ "$DRY" = 1 ] && continue
    old=
    [ -z "$cur" ] || old=$(shortcut_get plasmashell "activate widget $id")
    printf '%s\t%s\t%s\n' plasmashell "activate widget $id" "$old" >>"$BACKUP/shortcuts"
    plasmashell_eval "
var ps = panels();
for (var i = 0; i < ps.length; i++) {
    var w = ps[i].widgetById($id);
    if (w) { w.globalShortcut = \"$text\"; }
}" >/dev/null
  done
}

# True when a quick settings widget's keyboard policy is "touch" (the on-screen keyboard on a touch
# or pen tap in every posture): asked of the running plasmashell (the layout file may lag behind a
# change just made), else read from the layout file.
keyboard_policy_touch() {
  local out='' appletsrc=$CONFIG/plasma-org.kde.plasma.desktop-appletsrc
  if has_name org.kde.plasmashell; then
    out=$(plasmashell_eval '
      var touch = false, ps = panels();
      for (var i = 0; i < ps.length; i++) {
          var ws = ps[i].widgets("org.plasmafusion.quicksettings");
          for (var j = 0; j < ws.length; j++) {
              ws[j].currentConfigGroup = ["General"];
              if (String(ws[j].readConfig("keyboardPolicy", "tablet")) === "touch") touch = true;
          }
      }
      print(touch ? "touch" : "");') || out=''
  elif [ -r "$appletsrc" ]; then
    grep -qx 'keyboardPolicy=touch' "$appletsrc" && out='touch'
  fi
  [ "$out" = touch ]
}

# ---------- in-place migration of an existing Plasma Fusion layout ----------

# Folder View (desktop icons) keys for the desktop (BACKLOG M1; LAYOUT-1 writes the same ones into a
# fresh layout). Only keys the containment does not have yet are written.
FOLDER_KEYS=(url=desktop:/ sortMode=-1 arrangement=1 alignment=0 iconSize=2 popups=false toolTips=false
  selectionMarkers=true useTypeAhead=true)
FOLDER_PREVIEWS=(imagethumbnail jpegthumbnail svgthumbnail gsthumbnail opendocumentthumbnail ffmpegthumbs)
# Tray items hidden in the top bar (round 2; TABLET 4.3: quick settings has its own keyboard button).
# Quick settings shows the vault, printer, display and input-method items while they are active
# (the tray's shownItems), so a layout migrated here needs nothing more for that.
TRAY_HIDE=(org.kde.plasma.vault org.kde.plasma.devicenotifier org.kde.kscreen org.kde.plasma.printmanager
  org.kde.plasma.manage-inputmethod)
# Tray items the live chips replace, hidden in a tray whose bar has them (the layout script's
# TRAY_ITEMS_REPLACED_BY_CHIPS; tools/device/tests/layout-migration-unit.sh checks they agree).
TRAY_CHIPS=(plasmashell_microphone org.kde.plasma.cameraindicator xdg-desktop-portal-kde Spectacle)

# Thumbnailers of FOLDER_PREVIEWS that are installed (KIO thumbnail plugins, kf6/thumbcreator).
installed_previews() {
  local p d dirs out=()
  IFS=: read -r -a dirs <<<"${QT_PLUGIN_PATH:-}"
  dirs+=(/usr/lib64/qt6/plugins /usr/lib/qt6/plugins /usr/lib/x86_64-linux-gnu/qt6/plugins /run/current-system/sw/lib/qt-6/plugins)
  for p in "${FOLDER_PREVIEWS[@]}"; do
    for d in "${dirs[@]}"; do
      [ -n "$d" ] && [ -e "$d/kf6/thumbcreator/$p.so" ] && { out+=("$p"); break; }
    done
  done
  local IFS=,
  echo "${out[*]}"
}

# What the shell knows and the files do not: the size of the screen with the desktop cards. Printed as
# "W H", or nothing.
card_screen_size() {
  plasmashell_eval '
var ds = desktops(), best = null;
for (var i = 0; i < ds.length; i++) {
    var n = ds[i].widgets().length;
    if (ds[i].screen >= 0 && (best === null || n > best.widgets().length)) best = ds[i];
}
if (best !== null) { var g = screenGeometry(best.screen); print(Math.round(g.width) + " " + Math.round(g.height)); }' || true
}

# Migrate the layout file while plasmashell is stopped (or print what it would do): everything a
# fresh layout gets from the Global Theme's layout script that an existing one lacks. Panels, pins,
# cards and their places are kept; a value the user changed is kept. $1 "W H" of the card screen
# Steps 1, 3, 4 (the hidden tray items) and 6 bring a layout made before configuration version 2
# up to it, so they run only on such a HOME (PREV_VERSION 0 or 1): from version 2 on, what they
# would change again is the user's (a top bar the settings page made translucent, a tray item set
# to "Always shown", the pen menu or desktop the user removed or changed). Step 4's Disks & Devices
# part (0.4.0) runs once, recorded in plasmafusionrc [Setup] TrayDevices; step 7 (the live chips)
# runs once too, recorded in [Setup] LiveChips; step 8 (the drag shelf) runs once, recorded in
# [Setup] DragShelf.
migrate_layout() {
  local out rc=0 solid devices chips dragshelf
  solid=$(kreadconfig6 --file plasmafusionrc --group TopBar --key SolidNextToWindows 2>/dev/null || true)
  devices=$(kreadconfig6 --file plasmafusionrc --group Setup --key TrayDevices 2>/dev/null || true)
  chips=$(kreadconfig6 --file plasmafusionrc --group Setup --key LiveChips 2>/dev/null || true)
  dragshelf=$(kreadconfig6 --file plasmafusionrc --group Setup --key DragShelf 2>/dev/null || true)
  out=$(python3 - "$CONFIG" "$DRY" "${1:-}" "$(installed_previews)" "$(package_dir plasma/plasmoids "$PEN_WIDGET" >/dev/null && echo 1 || echo 0)" \
    "${FOLDER_KEYS[*]}" "${TRAY_HIDE[*]}" "$(package_dir plasma/plasmoids "$DESKTOP_CONTAINMENT" >/dev/null && echo 1 || echo 0)" \
    "$PREV_VERSION" "$solid" "$devices" "$(package_dir plasma/plasmoids "$CHIPS_WIDGET" >/dev/null && echo 1 || echo 0)" \
    "${TRAY_CHIPS[*]}" "$chips" "$(package_dir plasma/plasmoids "$DRAGSHELF_WIDGET" >/dev/null && echo 1 || echo 0)" \
    "$dragshelf" <<'PY'
import re, subprocess, sys

(config, dry, size, previews, pen_installed, folder_keys, tray_hide, desktop_installed, prev, solid, devices,
 chips_installed, tray_chips, chips, dragshelf_installed, dragshelf) = sys.argv[1:17]
dry = dry == "1"
# The steps that bring a layout up to configuration version 2 (see above).
first = not prev.isdigit() or int(prev) < 2
APPLETSRC = "plasma-org.kde.plasma.desktop-appletsrc"

def parse(path):
    """KConfig file -> {group tuple: {key: value}} (keys without their [$flags])."""
    groups, cur = {}, None
    try:
        text = open(path, encoding="utf-8", errors="replace").read()
    except OSError:
        return {}
    for line in text.splitlines():
        t = line.strip()
        if not t or t.startswith("#"):
            continue
        if t.startswith("["):
            cur = tuple(re.findall(r"\[([^\]]*)\]", t))
            cur = tuple(g for g in cur if not g.startswith("$"))
            groups.setdefault(cur, {})
            continue
        if cur is None or "=" not in t:
            continue
        k, v = t.split("=", 1)
        k = re.sub(r"\[.*\]$", "", k.strip())
        groups[cur][k] = v.strip()
    return groups

changes = 0
cmds = []
def note(msg):
    print("  " + msg)
def write(file, groups, key, value, old=None):
    global changes
    changes += 1
    where = "".join("[%s]" % g for g in groups)
    note("%s %s %s: %s -> %s" % (file, where, key, "<unset>" if old is None else old, value))
    args = ["kwriteconfig6", "--file", file]
    for g in groups:
        args += ["--group", g]
    args += ["--key", key, "--", value]
    cmds.append(args)
    # A later step reads the layout as the queued writes leave it (step 7 rebuilds AppletOrder and
    # the tray's lists after steps 4 and 6 may have changed them).
    if file == APPLETSRC:
        rc.setdefault(tuple(groups), {})[key] = value

rc = parse(config + "/" + APPLETSRC)
shellrc = parse(config + "/plasmashellrc")
if not rc:
    note("layout: no %s (nothing to migrate)" % APPLETSRC)
    print("CHANGES 0")
    sys.exit(0)

def fresh_id():
    """An applet id no group of the layout file and no write queued here uses yet (the queued
    writes are in rc too; the commands are counted as well)."""
    used = [int(x) for g in rc for x in g if x.isdigit()]
    used += [int(x) for args in cmds for x in args if x.isdigit()]
    return str(max(used) + 1 if used else 1)

def applets(cid):
    """Direct applets of a containment: {id: plugin}."""
    out = {}
    for g, kv in rc.items():
        if len(g) == 4 and g[0] == "Containments" and g[1] == cid and g[2] == "Applets" and "plugin" in kv:
            out[g[3]] = kv["plugin"]
    return out

conts = {g[1]: kv for g, kv in rc.items() if len(g) == 2 and g[0] == "Containments"}
CARDS = ("org.plasmafusion.weathercard", "org.plasmafusion.calendarcard", "org.plasmafusion.systemcard",
         "org.kde.plasma.weather", "org.kde.plasma.calendar", "org.kde.plasma.systemmonitor")

# 1. Desktop: the Plasma Fusion desktop (Folder View with the tablet home screen, TABLET2 H1) when it
# is installed, else Folder View. Both read Folder View's keys, so icons, cards and wallpaper stay.
# The "Desktop" containment (no icons) also gets the Fusion keys; a Folder View keeps its own.
target = "org.plasmafusion.desktop" if desktop_installed == "1" else "org.kde.plasma.folder"
desktops = [c for c, kv in conts.items() if kv.get("plugin") in ("org.kde.desktopcontainment", "org.kde.plasma.folder", "org.plasmafusion.desktop")]
for c in sorted(desktops, key=int):
    kv = conts[c]
    plugin = kv.get("plugin")
    if plugin == target:
        note("desktop %s: %s (unchanged)" % (c, plugin))
        continue
    if not first:
        note("desktop %s: %s (kept: the user's)" % (c, plugin))
        continue
    write(APPLETSRC, ["Containments", c], "plugin", target, plugin)
    if plugin != "org.kde.desktopcontainment":
        continue
    general = rc.get(("Containments", c, "General"), {})
    wanted = [kv2.split("=", 1) for kv2 in folder_keys.split()]
    if previews:
        wanted.append(["previewPlugins", previews])
    for k, v in wanted:
        if k in general:
            note("desktop %s [General] %s = %s (kept)" % (c, k, general[k]))
        else:
            write(APPLETSRC, ["Containments", c, "General"], k, v)

# 2. Card positions in portrait (new keys only; the landscape ones stay where they are).
def geoms(value):
    out = []
    for part in (value or "").split(";"):
        m = re.match(r"^Applet-(\d+):(-?\d+),(-?\d+),(\d+),(\d+),(-?\d+)$", part.strip())
        if m:
            out.append([m.group(1)] + [int(x) for x in m.groups()[1:]])
    return out
CELL = 16
for c in sorted(desktops, key=int):
    kv = conts[c]
    cards = {a: p for a, p in applets(c).items() if p in CARDS}
    if not cards:
        continue
    w = h = None
    if size and len(size.split()) == 2:
        w, h = (int(x) for x in size.split())
    else:
        for k in kv:
            m = re.match(r"^ItemGeometries-(\d+)x(\d+)$", k)
            if m and int(m.group(1)) > int(m.group(2)):
                w, h = int(m.group(1)), int(m.group(2))
    if not w or w < h:
        note("desktop %s: screen size unknown or not landscape; card positions for portrait not written" % c)
        continue
    landscape = geoms(kv.get("ItemGeometries-%dx%d" % (w, h)) or kv.get("ItemGeometriesHorizontal"))
    placed = [g for g in landscape if g[0] in cards]
    placed.sort(key=lambda g: (g[2], g[1]))
    pkey = "ItemGeometries-%dx%d" % (h, w)
    if "ItemGeometriesVertical" in kv or pkey in kv or not placed:
        note("desktop %s: portrait card positions %s" % (c, "kept" if placed else "not written (no card positions)"))
        continue
    # Portrait (the landscape height becomes the width): the first two cards side by side under the
    # bar, right-aligned; the rest under the right one (the CPU/memory card hides itself in portrait).
    pw = h
    out = []
    right = placed[1] if len(placed) > 1 else placed[0]
    xr = (pw - CELL - right[3]) // CELL * CELL
    if len(placed) > 1:
        left = placed[0]
        xl = (xr - CELL - left[3]) // CELL * CELL
        out.append((left[0], max(xl, 0), CELL, left[3], left[4]))
        out.append((right[0], xr, CELL, right[3], right[4]))
        y = CELL + max(left[4], right[4]) + CELL
        rest = placed[2:]
    else:
        out.append((right[0], xr, CELL, right[3], right[4]))
        y = CELL + right[4] + CELL
        rest = []
    for g in rest:
        out.append((g[0], (pw - CELL - g[3]) // CELL * CELL, y, g[3], g[4]))
        y += g[4] + CELL
    value = "".join("Applet-%s:%d,%d,%d,%d,0;" % t for t in out)
    write(APPLETSRC, ["Containments", c], pkey, value)
    write(APPLETSRC, ["Containments", c], "ItemGeometriesVertical", value)

# The top bar: a top panel holding a Plasma Fusion top-bar widget.
TOP_WIDGETS = ("org.plasmafusion.quicksettings", "org.plasmafusion.appname", "org.plasmafusion.clockpill")
top = None
# Every Plasma Fusion top bar (one per screen; their trays are set up alike).
tops = []
for c, kv in sorted(conts.items(), key=lambda i: int(i[0]) if i[0].isdigit() else 0):
    if kv.get("plugin") == "org.kde.panel" and kv.get("location") == "3" and set(applets(c).values()) & set(TOP_WIDGETS):
        tops.append(c)
        if top is None:
            top = c

# 3. Top bar solid next to maximized windows (owner decision 5): adaptive (0) instead of the
#    translucent (2) the earlier layout set; another value is the user's.
#    Translucent is also what the settings page sets for "Solid top bar next to windows" off
#    ([TopBar] SolidNextToWindows=false), and from version 2 on it is the user's.
if top is not None:
    view = shellrc.get(("PlasmaViews", "Panel %s" % top), {})
    cur = view.get("panelOpacity")
    if cur == "2" and first and solid != "false":
        write("plasmashellrc", ["PlasmaViews", "Panel %s" % top], "panelOpacity", "0", cur)
    else:
        note("top bar opacity: %s (kept)" % {None: "adaptive (default)", "0": "adaptive", "1": "opaque", "2": "translucent"}.get(cur, cur))

# 4. Tray items hidden (no expander arrow), in every top bar's tray; 5. app menus for their own
#    screen only.
for c, kv in conts.items():
    if kv.get("plugin") != "org.kde.panel":
        continue
    for a, plugin in applets(c).items():
        if plugin == "org.kde.plasma.systemtray" and c in tops:
            general = rc.get(("Containments", c, "Applets", a, "General"), {})
            for key in ("hiddenItems", "disabledStatusNotifiers"):
                items = [i for i in general.get(key, "").split(",") if i]
                add = [i for i in tray_hide.split() if i not in items]
                if add and first:
                    write(APPLETSRC, ["Containments", c, "Applets", a, "General"], key, ",".join(items + add), general.get(key))
                elif add:
                    note("tray %s %s: %s left out (kept: the user's)" % (a, key, ",".join(add)))
                else:
                    note("tray %s %s (unchanged)" % (a, key))
            # Disks & Devices: the quick-settings page replaces the stock item, which is not loaded
            # (known, not extra), as the desktop layout does for a new bar. Once: an item the user
            # turned on again in the tray's settings stays.
            if devices == "done":
                note("tray %s Disks & Devices: as the user has it (kept)" % a)
            elif "org.plasmafusion.quicksettings" in applets(c).values():
                known = [i for i in general.get("knownItems", "").split(",") if i]
                extra = [i for i in general.get("extraItems", "").split(",") if i]
                dn = "org.kde.plasma.devicenotifier"
                if dn not in known:
                    write(APPLETSRC, ["Containments", c, "Applets", a, "General"], "knownItems", ",".join(known + [dn]), general.get("knownItems"))
                if dn in extra:
                    write(APPLETSRC, ["Containments", c, "Applets", a, "General"], "extraItems", ",".join(i for i in extra if i != dn), general.get("extraItems"))
                else:
                    note("tray %s Disks & Devices not loaded (unchanged)" % a)
        if plugin == "org.kde.plasma.appmenu":
            appearance = rc.get(("Containments", c, "Applets", a, "Configuration", "Appearance"), {})
            if "allScreens" in appearance:
                note("app menu %s allScreens = %s (kept)" % (a, appearance["allScreens"]))
            else:
                write(APPLETSRC, ["Containments", c, "Applets", a, "Configuration", "Appearance"], "allScreens", "false")

# 6. The pen widget in the top bar, between the tray and quick settings (hidden in laptop posture).
if top is not None and pen_installed == "1":
    have = applets(top)
    if "org.plasmafusion.pen" in have.values():
        note("pen widget in the top bar (unchanged)")
    elif not first:
        note("pen widget not in the top bar (kept: the user's)")
    else:
        new = fresh_id()
        write(APPLETSRC, ["Containments", top, "Applets", new], "immutability", "1")
        write(APPLETSRC, ["Containments", top, "Applets", new], "plugin", "org.plasmafusion.pen")
        general = rc.get(("Containments", top, "General"), {})
        order = [i for i in general.get("AppletOrder", "").split(";") if i]
        if not order:
            order = sorted(have, key=int)
        order = [i for i in order if i in have]
        qs = [a for a, p in have.items() if p == "org.plasmafusion.quicksettings"]
        at = order.index(qs[0]) if qs and qs[0] in order else len(order)
        order.insert(at, new)
        write(APPLETSRC, ["Containments", top, "General"], "AppletOrder", ";".join(order), general.get("AppletOrder"))

# 7. The live chips (once, plasmafusionrc [Setup] LiveChips): in every Plasma Fusion top bar with a
#    tray, right before the tray, and the tray items they replace hidden in that tray; a bar that
#    has them already gets them there too (a run that stopped between writing the widget and the
#    bar's order left them out of it). Afterwards what the user does with them (removed, moved, an
#    item shown again) stays.
if chips_installed == "1" and chips == "done":
    note("live chips: as the user has them (kept)")
elif chips_installed == "1":
    for c in tops:
        have = applets(c)
        trays = [a for a, p in sorted(have.items(), key=lambda i: int(i[0]) if i[0].isdigit() else 0) if p == "org.kde.plasma.systemtray"]
        if not trays:
            note("live chips: bar %s has no tray (left as it is)" % c)
            continue
        general = rc.get(("Containments", c, "General"), {})
        order = [i for i in general.get("AppletOrder", "").split(";") if i]
        if not order:
            order = sorted(have, key=lambda i: int(i) if i.isdigit() else 0)
        order = [i for i in order if i in have]
        there = [a for a, p in have.items() if p == "org.plasmafusion.livechips"]
        if there:
            new = next((i for i in order if i in there), there[0])
        else:
            new = fresh_id()
            write(APPLETSRC, ["Containments", c, "Applets", new], "immutability", "1")
            write(APPLETSRC, ["Containments", c, "Applets", new], "plugin", "org.plasmafusion.livechips")
        want = [i for i in order if i != new]
        at = want.index(trays[0]) if trays[0] in want else len(want)
        want.insert(at, new)
        if want == order:
            note("live chips in bar %s (unchanged)" % c)
        else:
            write(APPLETSRC, ["Containments", c, "General"], "AppletOrder", ";".join(want), general.get("AppletOrder"))
        general = rc.get(("Containments", c, "Applets", trays[0], "General"), {})
        for key in ("hiddenItems", "disabledStatusNotifiers"):
            items = [i for i in general.get(key, "").split(",") if i]
            add = [i for i in tray_chips.split() if i not in items]
            if add:
                write(APPLETSRC, ["Containments", c, "Applets", trays[0], "General"], key, ",".join(items + add), general.get(key))

# 8. The drag shelf (once, plasmafusionrc [Setup] DragShelf): in every Plasma Fusion top bar,
#    right before the live chips (or before the system tray when live chips are not present),
#    recovering a stray entry not in AppletOrder (a run that stopped between writing the widget and
#    the bar's order). Afterwards what the user does with it (removed or moved) stays.
if dragshelf_installed == "1" and dragshelf == "done":
    note("drag shelf: as the user has it (kept)")
elif dragshelf_installed == "1":
    for c in tops:
        have = applets(c)
        general = rc.get(("Containments", c, "General"), {})
        order = [i for i in general.get("AppletOrder", "").split(";") if i]
        if not order:
            order = sorted(have, key=lambda i: int(i) if i.isdigit() else 0)
        order = [i for i in order if i in have]
        there = [a for a, p in sorted(have.items(), key=lambda i: int(i[0]) if i[0].isdigit() else 0) if p == "org.plasmafusion.dragshelf"]
        if there:
            if any(i in there for i in order):
                note("drag shelf in bar %s (unchanged)" % c)
                continue
            new = there[0]
        else:
            new = fresh_id()
            write(APPLETSRC, ["Containments", c, "Applets", new], "immutability", "1")
            write(APPLETSRC, ["Containments", c, "Applets", new], "plugin", "org.plasmafusion.dragshelf")
        chips_ids = [a for a, p in sorted(have.items(), key=lambda i: int(i[0]) if i[0].isdigit() else 0) if p == "org.plasmafusion.livechips"]
        trays = [a for a, p in sorted(have.items(), key=lambda i: int(i[0]) if i[0].isdigit() else 0) if p == "org.kde.plasma.systemtray"]
        qs_ids = [a for a, p in sorted(have.items(), key=lambda i: int(i[0]) if i[0].isdigit() else 0) if p == "org.plasmafusion.quicksettings"]
        anchors = [a for a in chips_ids + trays + qs_ids if a in order]
        want = [i for i in order if i != new]
        at = want.index(anchors[0]) if anchors else len(want)
        want.insert(at, new)
        if want == order:
            note("drag shelf in bar %s (unchanged)" % c)
        else:
            write(APPLETSRC, ["Containments", c, "General"], "AppletOrder", ";".join(want), general.get("AppletOrder"))

if not dry:
    for args in cmds:
        r = subprocess.run(args, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        if r.returncode != 0:
            print("  error: %s: %s" % (" ".join(args[3:]), r.stderr.strip()))
            sys.exit(1)
print("CHANGES %d" % changes)
PY
) || rc=$?
  printf '%s\n' "$out" | grep -v '^CHANGES ' || true
  CHANGES=$((CHANGES + $(printf '%s\n' "$out" | sed -n 's/^CHANGES \([0-9][0-9]*\)$/\1/p' | tail -n 1 | grep . || echo 0)))
  return $rc
}

# The trays' Disks & Devices, the live chips and the drag shelf are as Plasma Fusion sets them now
# (migrated, or a new layout): from here on the user's (migrate_layout's once-only steps). Not when
# a migration stopped part way: the next run tries again. The live chips' and drag shelf's marks
# only once their widget is installed (a later install still gets them). $1 the layout was looked
# at (1/0), $2 a new layout was built (1/0), $3 the migration failed (1/0).
record_layout_marks() {
  { [ "$1" = 1 ] || [ "$2" = 1 ]; } && [ "$3" = 0 ] || return 0
  set_key plasmafusionrc Setup TrayDevices "done"
  if package_dir plasma/plasmoids "$CHIPS_WIDGET" >/dev/null; then
    set_key plasmafusionrc Setup LiveChips "done"
  fi
  if package_dir plasma/plasmoids "$DRAGSHELF_WIDGET" >/dev/null; then
    set_key plasmafusionrc Setup DragShelf "done"
  fi
}

# True when the layout file still has a part the migration would change.
layout_needs_migration() {
  local out
  out=$(DRY=1 migrate_layout "$1" 2>/dev/null) || return 0
  printf '%s\n' "$out" | grep -q ' -> '
}

# gtk.css that holds nothing but Plasma's own import (kde-gtk-config writes "@import
# 'colors.css';"), comments and blank lines can be replaced; anything else is kept.
gtk_css_is_plain() { # $1 file
  python3 - "$1" <<'PY'
import re, sys
text = re.sub(r"/\*.*?\*/", "", open(sys.argv[1], encoding="utf-8", errors="replace").read(), flags=re.S)
lines = [l.strip() for l in text.splitlines() if l.strip()]
ok = {"@import 'colors.css';", '@import "colors.css";', "@import 'plasma-fusion.css';", '@import "plasma-fusion.css";'}
sys.exit(0 if all(l in ok for l in lines) else 1)
PY
}

# Copy the built HOME tree into this HOME (after the backup).
install_build() {
  local src=$INSTALL f dest
  say "Install from $src"
  note "copy $src/.local/ -> ~/.local/"
  CHANGES=$((CHANGES + 1))
  if [ "$DRY" = 0 ]; then
    if command -v rsync >/dev/null; then
      rsync -a "$src/.local/" "$HOME/.local/"
    else
      mkdir -p "$HOME/.local" && cp -a "$src/.local/." "$HOME/.local/"
    fi
  fi
  [ -z "$CONFIG_SRC" ] || install_config "$CONFIG_SRC"
  if [ "$DRY" = 0 ]; then
    command -v fc-cache >/dev/null && fc-cache -f >/dev/null 2>&1 || true
    command -v kbuildsycoca6 >/dev/null && kbuildsycoca6 >/dev/null 2>&1 || true
  fi
}

# Copy per-user configuration files (GTK stylesheets) into ~/.config. User units are left to
# install_user_service, which takes them with their program from the build or package it installs
# (a system package's template here can be older than the user's build). $1 source directory
install_config() {
  local src=$1 f dest
  while IFS= read -r -d '' f; do
    f=${f#"$src/"}
    case $f in systemd/user/*.service) continue ;; esac
    dest=$CONFIG/$f
    # Keep privacy choices and the completed-migration marker across installs and retries.
    case $f in
      kscreenlockerrc|plasmafusionrc)
        if [ -e "$dest" ] || [ -L "$dest" ]; then
          note "$dest (kept: existing preferences)"
          continue
        fi
        ;;
    esac
    if [ -e "$dest" ] && cmp -s "$src/$f" "$dest"; then
      note "$dest (unchanged)"
      continue
    fi
    if [ "$(basename "$f")" = gtk.css ] && [ -e "$dest" ] && ! gtk_css_is_plain "$dest"; then
      if grep -q "plasma-fusion.css" "$dest"; then
        note "$dest already imports plasma-fusion.css (kept as it is)"
        continue
      fi
      note "$dest has its own rules: add @import 'plasma-fusion.css'; after its colors.css import"
      CHANGES=$((CHANGES + 1))
      [ "$DRY" = 1 ] && continue
      python3 - "$dest" <<'PY'
import sys
path = sys.argv[1]
lines = open(path, encoding="utf-8").read().splitlines(True)
line = "@import 'plasma-fusion.css';\n"
at = next((i + 1 for i, l in enumerate(lines) if "colors.css" in l and "@import" in l), None)
if at is None:
    # Plasma adds its colors.css import on the next colour change; ours goes last either way.
    if lines and not lines[-1].endswith("\n"):
        lines[-1] += "\n"
    lines.append(line)
else:
    lines.insert(at, line)
open(path, "w", encoding="utf-8").writelines(lines)
PY
      continue
    fi
    note "copy $dest"
    CHANGES=$((CHANGES + 1))
    if [ "$DRY" = 0 ]; then
      mkdir -p "$(dirname "$dest")"
      cp "$src/$f" "$dest"
    fi
  done < <(find "$src" -type f -print0 | sort -z)
}

# Write a small text file when its content differs. Returns 0 when it was (or would be) written,
# 1 when it is already so, 2 when the write failed.
install_text() { # $1 path, $2 content, $3 mode (default 0644)
  local mode=${3:-0644} current tmp
  if [ -f "$1" ] && current=$(cat "$1") && [ "$current" = "$2" ]; then
    if [ "$(stat -c %a "$1")" = "${mode#0}" ]; then
      note "$1 (unchanged)"
      return 1
    fi
    note "chmod $mode $1"
    CHANGES=$((CHANGES + 1))
    [ "$DRY" = 1 ] || chmod "$mode" "$1" || return 2
    return 0
  fi
  note "write $1"
  CHANGES=$((CHANGES + 1))
  [ "$DRY" = 1 ] && return 0
  mkdir -p "$(dirname "$1")" || return 2
  tmp=$(mktemp "$1.XXXXXXXX") || return 2
  if ! printf '%s\n' "$2" >"$tmp" || ! chmod "$mode" "$tmp" || ! mv -fT "$tmp" "$1"; then
    rm -f "$tmp"
    return 2
  fi
}

# True when the systemd user manager on the other end of `systemctl --user` belongs to this
# session (its environment names this session bus), so starting a user service starts it here and
# nowhere else. A private test session has no manager of its own: files only.
session_manager() {
  local addr
  [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] || return 1
  addr=$(systemctl --user show-environment 2>/dev/null | sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p')
  [ -n "$addr" ] && [ "$addr" = "$DBUS_SESSION_BUS_ADDRESS" ]
}

# Find a file shipped for the per-user setup: in a data directory (the build or the system
# package) below plasma-fusion/DIR, else in the source tree next to these tools. $1 DIR, $2 name
shipped_file() {
  local f d base
  # The build being installed first (in a dry run it is not copied yet), then the data directories.
  # shellcheck disable=SC2086
  for d in ${INSTALL:+"$INSTALL/.local/share"} "$DATA" ${XDG_DATA_DIRS:-/usr/local/share:/usr/share}; do
    for base in ${d//:/ }; do
      [ -f "$base/plasma-fusion/$1/$2" ] && { echo "$base/plasma-fusion/$1/$2"; return 0; }
    done
  done
  for f in "$HERE/../../packages/$1/$2" "$HERE/../$1/$2"; do
    [ -f "$f" ] && { (cd "$(dirname "$f")" && echo "$(pwd)/$(basename "$f")"); return 0; }
  done
  return 1
}

# Install, enable and start a user service (WantedBy=graphical-session.target): the unit into
# ~/.config/systemd/user/, the program its ExecStart names below %h/.local/libexec/plasma-fusion/
# from the unit's directory, the wants link written like `systemctl --user enable` does, then
# daemon-reload and start, only in this session's own systemd manager. Recorded in the backup's
# services list. $1 unit name, $2 shipped directory (plasma-fusion/<dir>)
install_user_service() {
  local unit=$1 dir=$2 src exe prog dest=$CONFIG/systemd/user/$1 link=$CONFIG/$SESSION_WANTS_REL/$1 changed=0
  if ! src=$(shipped_file "$dir" "$unit"); then
    note "note: $unit is not installed (no $dir/$unit in the build, the system package or the sources)"
    return 0
  fi
  exe=$(sed -n 's/^ExecStart=[-@:+!]*//p' "$src" | head -n 1 | awk '{print $1}')
  case $exe in
    %h/.local/libexec/plasma-fusion/*)
      prog=${exe#%h/}
      if [ ! -f "$(dirname "$src")/$(basename "$prog")" ]; then
        note "warning: $(dirname "$src")/$(basename "$prog") is missing; $unit is not installed"
        return 0
      fi
      if [ -f "$HOME/$prog" ] && cmp -s "$(dirname "$src")/$(basename "$prog")" "$HOME/$prog"; then
        note "\$HOME/$prog (unchanged)"
      else
        note "install \$HOME/$prog"
        CHANGES=$((CHANGES + 1)) changed=1
        if [ "$DRY" = 0 ]; then
          mkdir -p "$(dirname "$HOME/$prog")"
          cp "$(dirname "$src")/$(basename "$prog")" "$HOME/$prog.tmp" && chmod 0755 "$HOME/$prog.tmp" && mv -f "$HOME/$prog.tmp" "$HOME/$prog"
        fi
      fi ;;
  esac
  install_text "$dest" "$(cat "$src")" && changed=1
  if [ -L "$link" ] && [ "$(readlink "$link")" = "../$unit" ]; then
    note "$link (unchanged)"
  else
    note "enable $unit ($link)"
    CHANGES=$((CHANGES + 1)) changed=1
    if [ "$DRY" = 0 ]; then
      mkdir -p "$(dirname "$link")"
      ln -sfn "../$unit" "$link"
    fi
  fi
  [ "$DRY" = 1 ] && return 0
  printf 'unit\t%s\n' "$unit" >>"$BACKUP/services"
  if session_manager; then
    systemctl --user daemon-reload 2>/dev/null || true
    if [ "$changed" = 1 ] || ! systemctl --user -q is-active "$unit" 2>/dev/null; then
      if systemctl --user restart "$unit" 2>/dev/null; then note "started $unit"; else note "warning: $unit did not start (systemctl --user status $unit)"; fi
    else
      note "$unit running (unchanged)"
    fi
  else
    note "note: no systemd user manager for this session; $unit starts at the next login"
  fi
}

# Text rendering (GAPS D9, ADAPTIVE fix 20): greyscale antialiasing with slight hinting, written
# as System Settings > Fonts writes it (plasma-workspace kcms/fonts: KXftConfig's fontconfig file,
# then kdeglobals [General] Xft*), so Qt, GTK and every fontconfig client draw the same text.
# Fedora's /etc/fonts/conf.d/10-sub-pixel-rgb-for-kde.conf turns subpixel colours on; the user's
# fonts.conf is read later (50-user.conf) and wins. Other rules in the file are kept.
FONTS_CONF_REL=fontconfig/fonts.conf
ensure_fonts_conf() { # prints what changes; returns 0 when the file changes (or would)
  python3 - "$CONFIG/$FONTS_CONF_REL" "$DRY" <<'PY'
import os, sys
import xml.dom.minidom as minidom
path, dry = sys.argv[1], sys.argv[2] == "1"
# KXftConfig's elements: <match target="font"><edit mode="assign" name="..."><TYPE>VALUE</TYPE></edit></match>
WANT = [("rgba", "const", "none"), ("hintstyle", "const", "hintslight"), ("hinting", "bool", "true"),
        ("antialias", "bool", "true")]
header = '<?xml version="1.0"?>\n<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">\n'
try:
    text = open(path, encoding="utf-8").read()
    doc = minidom.parseString(text)
except FileNotFoundError:
    text = None
    doc = minidom.parseString(header + "<fontconfig></fontconfig>")
except Exception as e:
    print("  warning: %s is not readable as fontconfig XML (%s); left as it is" % (path, e))
    sys.exit(1)
root = doc.documentElement
if root.tagName != "fontconfig":
    print("  warning: %s has no <fontconfig> root; left as it is" % path)
    sys.exit(1)
def simple_edit(match):
    """(name, type, value, edit) of a KXftConfig-style match (one assign edit, no test), else None."""
    if match.getAttribute("target") != "font":
        return None
    kids = [n for n in match.childNodes if n.nodeType == n.ELEMENT_NODE]
    if len(kids) != 1 or kids[0].tagName != "edit" or kids[0].getAttribute("mode") != "assign":
        return None
    vals = [n for n in kids[0].childNodes if n.nodeType == n.ELEMENT_NODE]
    if len(vals) != 1:
        return None
    return kids[0].getAttribute("name"), vals[0].tagName, "".join(t.data for t in vals[0].childNodes if t.nodeType == t.TEXT_NODE).strip(), vals[0]
changed = False
for name, typ, value in WANT:
    found = [m for m in root.getElementsByTagName("match") if m.parentNode is root and (simple_edit(m) or (None,))[0] == name]
    if found:
        n, t, v, node = simple_edit(found[0])
        if (t, v) == (typ, value):
            print("  %s: %s = %s (unchanged)" % (path, name, value))
            continue
        print("  %s: %s %s -> %s" % (path, name, v, value))
        new = doc.createElement(typ)
        new.appendChild(doc.createTextNode(value))
        node.parentNode.replaceChild(new, node)
    else:
        print("  %s: %s -> %s" % (path, name, value))
        m = doc.createElement("match"); m.setAttribute("target", "font")
        e = doc.createElement("edit"); e.setAttribute("mode", "assign"); e.setAttribute("name", name)
        c = doc.createElement(typ); c.appendChild(doc.createTextNode(value))
        e.appendChild(c); m.appendChild(e)
        if text is not None:
            root.appendChild(doc.createTextNode(" "))
        root.appendChild(m)
        if text is not None:
            root.appendChild(doc.createTextNode("\n"))
    changed = True
if changed and not dry:
    body = root.toprettyxml(indent=" ") if text is None else root.toxml()
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(header + body + "\n")
    if text is not None:
        os.chmod(tmp, os.stat(path).st_mode & 0o7777)
    os.replace(tmp, path)
sys.exit(0 if changed else 2)
PY
}

# Pen defaults (docs/parts/pen.md): tools/pen/pen-defaults.sh, next to tools/device in the
# sources and in the system package. Its backup is recorded, so fusion-restore.sh can undo it.
pen_defaults_tool() {
  local f
  for f in "$HERE/../pen/pen-defaults.sh" "$(dirname "$HERE")/pen/pen-defaults.sh"; do
    [ -f "$f" ] && { echo "$f"; return 0; }
  done
  return 1
}

# ---------- Windows-style shortcut set (owner decision 6) ----------

# Meta+N: the notification list of quick settings. The desktop file is the kglobalaccel component
# (as System Settings > Shortcuts > Add Command makes one); its command asks the quick-settings
# widget to open on the list through its [General] openRequest key ("notifications:<ms>").
NOTIFY_JS="var q=panels();for(var i=0;i<q.length;i++){var w=q[i].widgets('org.plasmafusion.quicksettings');for(var j=0;j<w.length;j++){w[j].currentConfigGroup=['General'];w[j].writeConfig('openRequest','notifications:'+Date.now());}}"
notify_desktop() {
  cat <<EOF
[Desktop Entry]
Type=Application
Name=Plasma Fusion: Notifications
Comment=Opens quick settings on the notification list (installed by Plasma Fusion's fusion-config.sh, removed by fusion-restore.sh)
Icon=preferences-desktop-notification-bell
Exec=busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s "$NOTIFY_JS"
StartupNotify=false
EOF
}
# Registers a command component (its desktop file in ~/.local/share/kglobalaccel/) as System
# Settings' "Add Command" does (kcm_keys, GlobalAccelModel::addApplication): an action with an empty
# name makes kglobalaccel read the desktop file, which gives the component its _launch action,
# present (its key grabbed) and starting the command; the empty one is removed again. Registering
# "_launch" itself first, as this did before, made kglobalacceld add a second _launch, not present,
# in place of the file's own one (its addAction runs after the component was made from the file),
# so the key did nothing until the next login.
# kglobalacceld reads the file only when it makes the component. An unregistered _launch (as
# fusion-restore.sh does) leaves its component without actions, and kglobalacceld forgets such a
# component only when it next writes its settings, 0.5 s later: a setup in that moment got no
# _launch from the empty name and set the key on nothing, until the next login. So _launch is
# registered by name afterwards: that finds the file's own and changes nothing, or makes the missing
# one, which starts the command as well (kglobalacceld runs the desktop file's command for its
# component's _launch, KServiceActionComponent) but is not present until command_key_present.
# $1 component, $2 its name
register_command_component() {
  [ "$DRY" = 1 ] && return 0
  if ! bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel doRegister as 4 "$1" "" "$2" "" >/dev/null 2>&1; then
    note "warning: kglobalaccel did not take $1"
    return 1
  fi
  bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel unregister ss "$1" "" >/dev/null 2>&1 || true
  if ! bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel doRegister as 4 "$1" _launch "$2" "$2" >/dev/null 2>&1; then
    note "warning: kglobalaccel did not register $1 / _launch"
    return 1
  fi
}
# kglobalaccel makes a component it loads at login active; an action registered while it runs stays
# inactive (no key grab) until the next login. Its keys given again as present (SetPresent 2 |
# NoAutoloading 4, what a running application does) make the key work at once; given with no key,
# a key chosen later in System Settings works at once too. $1 component, $2 its name
command_key_present() {
  local cur
  [ "$DRY" = 1 ] && return 0
  cur=$(shortcut_get "$1" _launch)
  # shellcheck disable=SC2086
  set -- "$1" "$2" $cur
  bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel setShortcut asaiu 4 "$1" _launch "$2" "$2" \
    $(($# - 2)) "${@:3}" 6 >/dev/null 2>&1 ||
    note "warning: kglobalaccel did not take $1's key as present"
}
# $1 claim (the Windows set) or free (only when nothing holds Meta+N)
ensure_notify_shortcut() {
  local mode=$1 cur free
  # Executable: KDE runs a desktop file outside the system directories only when it has the
  # executable bit ("not owned by root and executable flag not set"), so kglobalaccel would bind
  # Meta+N and then refuse to launch it. System Settings' "Add Command" entries are made the same way.
  install_text "$DATA/kglobalaccel/$NOTIFY_COMPONENT" "$(notify_desktop)" 0755 || true
  register_command_component "$NOTIFY_COMPONENT" "Plasma Fusion: Notifications" || true
  if [ "$mode" = claim ]; then
    shortcut_claim "$NOTIFY_COMPONENT" _launch "$NOTIFY_SHORTCUT"
  else
    cur=$(shortcut_get "$NOTIFY_COMPONENT" _launch)
    if [ -n "$cur" ]; then
      # shellcheck disable=SC2086
      note "shortcut $NOTIFY_COMPONENT / _launch = $(keyname $cur) (kept)"
    elif [ -z "$(key_holders "$NOTIFY_SHORTCUT")" ]; then
      shortcut_set "$NOTIFY_COMPONENT" _launch "$NOTIFY_SHORTCUT"
    else
      note "notification list: Meta+N is in use (no shortcut set)"
    fi
  fi
  command_key_present "$NOTIFY_COMPONENT" "Plasma Fusion: Notifications"
}

# Copy text from the screen (survey F6; PowerToys Text Extractor, macOS Live Text). Spectacle
# (6.6 and later) recognises text only in its own window, with no command line or D-Bus way from a
# region to the clipboard, so the helper plasma-fusion-copytext (packages/copytext) does it in one
# step: Spectacle's area selection, Tesseract (the engine of Spectacle's Extract Text, with its
# languages), Klipper, a notification; without the tesseract command it opens Spectacle's region
# capture. Without the helper (the tools run from a source tree) the key opens Spectacle's region
# capture (--region) itself, where "Extract Text" on the selection's toolbar copies the text.
# Quick settings' header has the same action. The command of the component's desktop file: the
# helper's path, quoted when it holds a space; one the desktop entry would have to escape (", `, $,
# \, and % that would read as a field code) is not used.
copytext_exec() {
  local h
  if ! h=$(helper_path plasma-fusion-copytext); then
    echo "spectacle --region"
    return 0
  fi
  case $h in
    *[\"\`\$\\%]*) echo "spectacle --region" ;;
    *[!A-Za-z0-9/._+-]*) printf '"%s"\n' "$h" ;;
    *) printf '%s\n' "$h" ;;
  esac
}
copytext_desktop() {
  local exec comment="Select an area to copy its text"
  exec=$(copytext_exec)
  [ "$exec" != "spectacle --region" ] || comment="Select an area with Spectacle and choose Extract Text to copy its text"
  cat <<EOF
[Desktop Entry]
Type=Application
Name=Plasma Fusion: Copy Text from Screen
Comment=$comment (installed by Plasma Fusion's fusion-config.sh, removed by fusion-restore.sh)
Icon=document-scan
Exec=$exec
StartupNotify=false
EOF
}
# True while kglobalaccel has the component loaded. $1 component
component_loaded() {
  bus_json call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel allComponents 2>/dev/null |
    python3 -c 'import json, re, sys; sys.exit(0 if "/component/" + re.sub(r"[^A-Za-z0-9_]", "_", sys.argv[1]) in json.load(sys.stdin)["data"][0] else 1)' \
      "$1" 2>/dev/null
}
# Meta+Shift+T only when nothing holds it; a key the user gave the action is kept.
ensure_copytext_shortcut() {
  local cur held="" reload=0 file=$DATA/kglobalaccel/$COPYTEXT_COMPONENT i
  if ! command -v spectacle >/dev/null 2>&1; then
    note "copy text from the screen: Spectacle is not installed (no shortcut)"
    return 0
  fi
  # kglobalaccel launches a component with the command it read when it loaded the component
  # (KServiceActionComponent keeps its KService, kglobalacceld 6.7): a changed command (0.5.0's
  # spectacle --region, the helper's place) reaches it only when the component is made again. It
  # drops a component whose last action was unregistered when it writes its settings (500 ms
  # later, with the component's keys), and registering the action again makes it from the file.
  if [ -f "$file" ] && [ "$(cat "$file")" != "$(copytext_desktop)" ] && component_loaded "$COPYTEXT_COMPONENT"; then
    reload=1
    held=$(shortcut_get "$COPYTEXT_COMPONENT" _launch)
  fi
  # Executable, as the Meta+N component (KDE runs a desktop file outside the system directories
  # only when it has the executable bit).
  install_text "$DATA/kglobalaccel/$COPYTEXT_COMPONENT" "$(copytext_desktop)" 0755 || true
  if [ "$reload" = 1 ] && [ "$DRY" = 0 ]; then
    note "reload $COPYTEXT_COMPONENT (its new command)"
    bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel unregister ss "$COPYTEXT_COMPONENT" _launch >/dev/null 2>&1 || true
    for ((i = 0; i < 50; i++)); do
      component_loaded "$COPYTEXT_COMPONENT" || break
      sleep 0.1
    done
    if component_loaded "$COPYTEXT_COMPONENT"; then
      note "warning: kglobalaccel kept $COPYTEXT_COMPONENT; its new command applies from the next login"
    fi
  fi
  if [ "$DRY" = 0 ]; then
    bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel doRegister as 4 "$COPYTEXT_COMPONENT" _launch \
      "Plasma Fusion: Copy Text from Screen" "Plasma Fusion: Copy Text from Screen" >/dev/null 2>&1 ||
      note "warning: kglobalaccel did not take $COPYTEXT_COMPONENT"
  fi
  # The keys it had before the reload, back as they were (not a change of the setup's: nothing for
  # the backup).
  if [ -n "$held" ] && [ "$DRY" = 0 ] && [ -z "$(shortcut_get "$COPYTEXT_COMPONENT" _launch)" ]; then
    # shellcheck disable=SC2086
    set -- $held
    bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel setForeignShortcut asai 4 "$COPYTEXT_COMPONENT" _launch "" "" \
      $# "$@" >/dev/null 2>&1 || note "warning: kglobalaccel did not take $COPYTEXT_COMPONENT's keys back"
  fi
  cur=$(shortcut_get "$COPYTEXT_COMPONENT" _launch)
  if [ -n "$cur" ]; then
    # shellcheck disable=SC2086
    note "shortcut $COPYTEXT_COMPONENT / _launch = $(keyname $cur) (kept)"
  elif [ -z "$(key_holders "$COPYTEXT_SHORTCUT")" ]; then
    shortcut_set "$COPYTEXT_COMPONENT" _launch "$COPYTEXT_SHORTCUT"
  else
    note "copy text from the screen: Meta+Shift+T is in use (no shortcut set)"
  fi
  # kglobalaccel makes a component it loads at login active; one registered while it runs stays
  # inactive (no key grab) until the next login. Its keys given again as present (SetPresent 2 |
  # NoAutoloading 4, what a running application does) make the key work at once.
  cur=$(shortcut_get "$COPYTEXT_COMPONENT" _launch)
  if [ -n "$cur" ] && [ "$DRY" = 0 ]; then
    # shellcheck disable=SC2086
    set -- $cur
    bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel setShortcut asaiu 4 "$COPYTEXT_COMPONENT" _launch \
      "Plasma Fusion: Copy Text from Screen" "Plasma Fusion: Copy Text from Screen" $# "$@" 6 >/dev/null 2>&1 ||
      note "warning: kglobalaccel did not take $COPYTEXT_COMPONENT's key as present"
  fi
}

# Meta+V: the clipboard sheet of quick settings (its button opens it too), written like Meta+N's
# component; the sheet's openRequest mode "clipboard" opens it or, when it is open, closes it.
CLIPBOARD_JS="var q=panels();for(var i=0;i<q.length;i++){var w=q[i].widgets('org.plasmafusion.quicksettings');for(var j=0;j<w.length;j++){w[j].currentConfigGroup=['General'];w[j].writeConfig('openRequest','clipboard:'+Date.now());}}"
clipboard_desktop() {
  cat <<EOF
[Desktop Entry]
Type=Application
Name=Plasma Fusion: Clipboard
Comment=Opens the clipboard sheet of quick settings (installed by Plasma Fusion's fusion-config.sh, removed by fusion-restore.sh)
Icon=edit-paste
Exec=busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s "$CLIPBOARD_JS"
StartupNotify=false
EOF
}
# $1 claim (the Windows set: Klipper's pop-up loses Meta+V) or free (Meta+V only when nothing
# holds it, which on a stock Plasma is never: Klipper has it). Either way the component is there,
# so "Plasma Fusion: Clipboard" can be given a key under System Settings > Shortcuts.
ensure_clipboard_shortcut() {
  local mode=$1 cur
  install_text "$DATA/kglobalaccel/$CLIPBOARD_COMPONENT" "$(clipboard_desktop)" 0755 || true
  register_command_component "$CLIPBOARD_COMPONENT" "Plasma Fusion: Clipboard" || true
  if [ "$mode" = claim ]; then
    shortcut_claim "$CLIPBOARD_COMPONENT" _launch "$CLIPBOARD_SHORTCUT"
  else
    cur=$(shortcut_get "$CLIPBOARD_COMPONENT" _launch)
    if [ -n "$cur" ]; then
      # shellcheck disable=SC2086
      note "shortcut $CLIPBOARD_COMPONENT / _launch = $(keyname $cur) (kept)"
    elif [ -z "$(key_holders "$CLIPBOARD_SHORTCUT")" ]; then
      shortcut_set "$CLIPBOARD_COMPONENT" _launch "$CLIPBOARD_SHORTCUT"
    else
      note "clipboard sheet: Meta+V is in use, by Klipper's pop-up by default (no shortcut set; --shortcuts takes it)"
    fi
  fi
  command_key_present "$CLIPBOARD_COMPONENT" "Plasma Fusion: Clipboard"
}

# Ctrl+Meta+Alt+V: strip formatting from the current clipboard text through quick settings'
# openRequest mode "plain" (the clipboard sheet also offers it per row).
PLAIN_CLIPBOARD_JS="var q=panels();for(var i=0;i<q.length;i++){var w=q[i].widgets('org.plasmafusion.quicksettings');for(var j=0;j<w.length;j++){w[j].currentConfigGroup=['General'];w[j].writeConfig('openRequest','plain:'+Date.now());}}"
plain_clipboard_desktop() {
  cat <<EOF
[Desktop Entry]
Type=Application
Name=Plasma Fusion: Copy as Plain Text
Comment=Strips formatting from the current clipboard text (installed by Plasma Fusion's fusion-config.sh, removed by fusion-restore.sh)
Icon=edit-paste
Exec=busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s "$PLAIN_CLIPBOARD_JS"
StartupNotify=false
EOF
}
# $1 claim (the Windows set), free (Ctrl+Meta+Alt+V only when the component has no key and nothing
# holds it), or keep (register the component without changing its key). Either way the component is
# there, so "Plasma Fusion: Copy as Plain Text" can be given a key under System Settings > Shortcuts.
ensure_plain_clipboard_shortcut() {
  local mode=$1 cur
  install_text "$DATA/kglobalaccel/$PLAIN_CLIPBOARD_COMPONENT" "$(plain_clipboard_desktop)" 0755 || true
  if ! register_command_component "$PLAIN_CLIPBOARD_COMPONENT" "Plasma Fusion: Copy as Plain Text"; then
    return 1
  fi
  if [ "$mode" = claim ]; then
    shortcut_claim "$PLAIN_CLIPBOARD_COMPONENT" _launch "$PLAIN_CLIPBOARD_SHORTCUT"
    if [ "$DRY" = 0 ] && [ -z "$(shortcut_get "$PLAIN_CLIPBOARD_COMPONENT" _launch)" ]; then
      note "warning: kglobalaccel did not bind $PLAIN_CLIPBOARD_COMPONENT / _launch"
      return 1
    fi
  elif [ "$mode" = keep ]; then
    cur=$(shortcut_get "$PLAIN_CLIPBOARD_COMPONENT" _launch)
    if [ -n "$cur" ]; then
      # shellcheck disable=SC2086
      note "shortcut $PLAIN_CLIPBOARD_COMPONENT / _launch = $(keyname $cur) (kept)"
    else
      note "shortcut $PLAIN_CLIPBOARD_COMPONENT / _launch = none (kept)"
    fi
  else
    cur=$(shortcut_get "$PLAIN_CLIPBOARD_COMPONENT" _launch)
    if [ -n "$cur" ]; then
      # shellcheck disable=SC2086
      note "shortcut $PLAIN_CLIPBOARD_COMPONENT / _launch = $(keyname $cur) (kept)"
    elif [ -z "$(key_holders "$PLAIN_CLIPBOARD_SHORTCUT")" ]; then
      shortcut_set "$PLAIN_CLIPBOARD_COMPONENT" _launch "$PLAIN_CLIPBOARD_SHORTCUT"
      if [ "$DRY" = 0 ] && [ -z "$(shortcut_get "$PLAIN_CLIPBOARD_COMPONENT" _launch)" ]; then
        note "warning: kglobalaccel did not bind $PLAIN_CLIPBOARD_COMPONENT / _launch"
        return 1
      fi
    else
      note "copy as plain text: Ctrl+Meta+Alt+V is in use (no shortcut set; --shortcuts takes it)"
    fi
  fi
  command_key_present "$PLAIN_CLIPBOARD_COMPONENT" "Plasma Fusion: Copy as Plain Text"
}

# Search: Meta+Space, Meta+S, Alt+Space and KRunner's other keys (Search) activate the launcher
# (the shell's "activate application launcher", which opens it on the active screen, as the Meta
# key does). KRunner keeps Alt+F2, the run-command key of KDE since its first release and of GNOME
# and Xfce: who presses it wants a command line, and gets the full KRunner with every plugin; the
# search keys of Windows and macOS (Meta+S, Meta+Space) and Alt+Space are the launcher's. The
# launcher's last search row opens the same query in KRunner. RunClipboard keeps no key.
apply_launcher_keys() {
  local k keys=()
  for k in $((META + K_SPACE)) $((META + 0x53)) $((ALT + K_SPACE)) $(shortcut_get org.kde.krunner.desktop _launch); do
    [ "$k" = $((ALT + K_F2)) ] && continue
    case " ${keys[*]} " in *" $k "*) ;; *) keys+=("$k") ;; esac
  done
  for k in "${keys[@]}"; do shortcut_claim plasmashell "$LAUNCHER_ACTION" "$k"; done
  shortcut_claim org.kde.krunner.desktop _launch $((ALT + K_F2))
  shortcut_set org.kde.krunner.desktop _launch $((ALT + K_F2))
  shortcut_set org.kde.krunner.desktop RunClipboard
  set_key plasmafusionrc Shortcuts KRunnerKey "$KRUNNER_KEY_VERSION"
}

# Alt+F2 back to KRunner on a HOME an earlier Plasma Fusion configured (it gave the key to the
# launcher and left KRunner none; the Windows-style set does not run again there). Once
# (plasmafusionrc [Shortcuts] KRunnerKey), and only while the launcher still holds Alt+F2 and
# KRunner has no key: a key the user gave either of them since stays.
apply_krunner_key_upgrade() {
  read_key plasmafusionrc Shortcuts KRunnerKey
  [ "$REPLY" = "$KRUNNER_KEY_VERSION" ] && return 0
  if key_holders $((ALT + K_F2)) | grep -qxF "plasmashell"$'\t'"$LAUNCHER_ACTION" &&
    [ -z "$(shortcut_get org.kde.krunner.desktop _launch)" ]; then
    note "KRunner gets Alt+F2 back from the launcher (earlier Plasma Fusion setup)"
    shortcut_claim org.kde.krunner.desktop _launch $((ALT + K_F2))
  else
    note "KRunner key: Alt+F2 and KRunner's keys are the user's (kept)"
  fi
  set_key plasmafusionrc Shortcuts KRunnerKey "$KRUNNER_KEY_VERSION"
}

# Meta+V for the clipboard sheet (0.5.0) on a HOME an earlier Plasma Fusion configured with the
# Windows-style set, which does not run again there. That set's mark is Meta+N on the notification
# list together with Meta+S on the launcher: a run without the set also gives the notification list
# Meta+N when nothing holds it (a --keep-shortcuts setup whose quick settings lost its Meta+N), but
# only the set gives the launcher Meta+S. Read before this run's ensure_notify_shortcut. Once
# (plasmafusionrc [Shortcuts] ClipboardKey), and only while Klipper's pop-up still holds Meta+V and
# the sheet has no key: a key the user gave either of them since stays. Otherwise the sheet gets
# Meta+V only when nothing holds it.
apply_clipboard_key_upgrade() {
  read_key plasmafusionrc Shortcuts ClipboardKey
  if [ "$REPLY" != "$CLIPBOARD_KEY_VERSION" ] &&
    [ "$(shortcut_get "$NOTIFY_COMPONENT" _launch)" = "$NOTIFY_SHORTCUT" ] &&
    key_holders $((META + 0x53)) | grep -qxF "plasmashell"$'\t'"$LAUNCHER_ACTION" &&
    key_holders "$CLIPBOARD_SHORTCUT" | grep -qxF "plasmashell"$'\t'"show-on-mouse-pos" &&
    [ -z "$(shortcut_get "$CLIPBOARD_COMPONENT" _launch)" ]; then
    note "the clipboard sheet gets Meta+V from Klipper's pop-up (earlier Plasma Fusion setup)"
    ensure_clipboard_shortcut claim
  else
    ensure_clipboard_shortcut free
  fi
  set_key plasmafusionrc Shortcuts ClipboardKey "$CLIPBOARD_KEY_VERSION"
}

# Ctrl+Meta+Alt+V for copying clipboard text as plain text on existing setups (upgrades and
# --keep-shortcuts). Registers the component and binds Ctrl+Meta+Alt+V once while it is free
# (plasmafusionrc [Shortcuts] PlainClipboardKey); never steals an existing binding and never
# overwrites a key the user later changed or cleared.
apply_plain_clipboard_key_upgrade() {
  read_key plasmafusionrc Shortcuts PlainClipboardKey
  if [ "$REPLY" = "$PLAIN_CLIPBOARD_KEY_VERSION" ]; then
    ensure_plain_clipboard_shortcut keep || true
    return 0
  fi
  if ensure_plain_clipboard_shortcut free; then
    set_key plasmafusionrc Shortcuts PlainClipboardKey "$PLAIN_CLIPBOARD_KEY_VERSION"
  fi
}

# Windows and the dock: Meta+PageUp maximize, Meta+Backspace restore, quick tile top/bottom on
# Meta+Alt+Up/Down, Meta+Tab Overview, Meta+Alt+1..9 the dock's apps (apply_dock_entry_keys, after
# KWin has loaded the scripts; Meta+5..9 lose them; Meta+1..4 switch workspaces, section 3).
apply_window_keys() {
  local n
  shortcut_claim kwin "Window Maximize" $((META + K_PAGEUP))
  shortcut_claim kwin "Window Restore" $((META + K_BACKSPACE))
  shortcut_claim kwin "Window Quick Tile Top" $((META + ALT + K_UP))
  shortcut_claim kwin "Window Quick Tile Bottom" $((META + ALT + K_DOWN))
  shortcut_claim kwin Overview $((META + K_TAB))
  for n in 1 2 3 4 5 6 7 8 9; do
    shortcut_remove plasmashell "activate task manager entry $n" $((META + 0x30 + n))
  done
}

# The dock's apps on Meta+Alt+1..9: the snap KWin script's "Plasma Fusion: Activate Dock Entry N"
# actions, which reach the dock on every Plasma version. Up to Plasma 6.7 plasmashell's "activate
# task manager entry N" did it; Plasma 6.8 gives those actions to the stock task manager only,
# which the dock replaces. The actions exist once KWin runs the script, so this comes after section
# 4 starts the scripts. $1 claim: the Windows-style set; migrate: move only a key an earlier
# Plasma Fusion gave to plasmashell's entry N (a run without the set, after an update).
DOCK_ENTRY="Plasma Fusion: Activate Dock Entry"
dock_entry_actions_registered() {
  bus call org.kde.kglobalaccel /component/kwin org.kde.kglobalaccel.Component shortcutNames 2>/dev/null |
    grep -qF "\"$DOCK_ENTRY 1\""
}
apply_dock_entry_keys() {
  local n key
  if [ "$DRY" = 0 ]; then
    for _ in $(seq 1 20); do dock_entry_actions_registered && break; sleep 0.5; done
    if ! dock_entry_actions_registered; then
      note "dock entry keys: the snap KWin script's actions are not registered (keys not set)"
      return 0
    fi
  fi
  for n in 1 2 3 4 5 6 7 8 9; do
    key=$((META + ALT + 0x30 + n))
    if [ "$1" = migrate ]; then
      key_holders "$key" | grep -qxF "plasmashell"$'\t'"activate task manager entry $n" || continue
    fi
    shortcut_claim kwin "$DOCK_ENTRY $n" "$key"
  done
}

# Version 1 moved Left/Right to the width cycle. Version 2 adds all four directions and spatial
# monitor moves. Keep the marker and Left/Right action identities for existing installations.
# Updates only replace known owners, never a user's custom target binding or a conflicting key.
SNAP_CYCLE="Plasma Fusion: Snap"
SNAP_CYCLE_KEYS_VERSION=2
snap_cycle_actions_registered() {
  local names side
  names=$(bus call org.kde.kglobalaccel /component/kwin org.kde.kglobalaccel.Component shortcutNames 2>/dev/null) || return 1
  for side in Left Right Up Down; do
    grep -qF "\"$SNAP_CYCLE $side\"" <<<"$names" || return 1
    grep -qF "\"Plasma Fusion: Move to Screen $side\"" <<<"$names" || return 1
  done
}
# Empty or held only by the listed KWin actions. All holders must qualify, not just the first.
directional_key_owned_by() {
  local holders comp action allowed found
  holders=$(key_holders "$1")
  shift
  while IFS=$'\t' read -r comp action; do
    [ -n "$comp" ] || continue
    [ "$comp" = kwin ] || return 1
    found=0
    for allowed in "$@"; do [ "$action" != "$allowed" ] || found=1; done
    [ "$found" = 1 ] || return 1
  done <<<"$holders"
}
# $1 mode, $2 target, $3 key, $4 allow a free key on update, remaining args known old owners.
apply_directional_key() {
  local mode=$1 action=$2 key=$3 free=$4
  shift 4
  if [ "$mode" = migrate ]; then
    [ -z "$(shortcut_get kwin "$action")" ] || return 0
    if [ "$free" = 0 ] && [ -z "$(key_holders "$key")" ]; then return 0; fi
    directional_key_owned_by "$key" "$@" || return 0
  fi
  shortcut_claim kwin "$action" "$key"
}
# Move an old Fusion maximize/restore arrow only when both its replacement key and the new
# snapping action are available. Otherwise leave the old working operation intact.
migrate_vertical_key() {
  local side=$1 key=$2 old=$3 replacement=$4 target="$SNAP_CYCLE $1"
  [ -z "$(shortcut_get kwin "$target")" ] || return 0
  if [ -n "$(key_holders "$key")" ] && directional_key_owned_by "$key" "$old"; then
    directional_key_owned_by "$replacement" "$old" || return 0
    shortcut_add kwin "$old" "$replacement"
    shortcut_remove kwin "$old" "$key"
    shortcut_claim kwin "$target" "$key"
  else
    local native=$side
    [ "$side" != Up ] || native=Top
    [ "$side" != Down ] || native=Bottom
    apply_directional_key migrate "$target" "$key" 0 "Window Quick Tile $native"
  fi
}
# A snap script that is running without the actions is an older one (an update in this session).
# KWin does not load a script that is loaded already (6.7.5 scripting.cpp, loadDeclarativeScript),
# and unloading it and starting it again runs the older one once more: KWin's QML engine keeps
# every file it compiled by its path and never looks at the file again (Qt 6.11
# QQmlTypeLoader::getType; KWin does not clear that cache). So it is loaded from a path the engine
# has not seen: a link to the installed package in the runtime directory, a new one each time
# (gone with the session; at the next login KWin loads the script from where it is installed).
snap_script_start() {
  local loaded unloaded=0
  bus call org.kde.KWin /Scripting org.kde.kwin.Scripting unloadScript s plasmafusion-snap >/dev/null 2>&1 || return 1
  # unloadScript only schedules the deletion; the script loads again once it is gone.
  for _ in $(seq 1 20); do
    if ! bus call org.kde.KWin /Scripting org.kde.kwin.Scripting isScriptLoaded s plasmafusion-snap 2>/dev/null | grep -q true; then
      unloaded=1
      break
    fi
    sleep 0.1
  done
  [ "$unloaded" = 1 ] || return 1
  loaded=$(bus call org.kde.KWin /Scripting org.kde.kwin.Scripting loadDeclarativeScript ss "$1/contents/ui/main.qml" plasmafusion-snap 2>/dev/null) || return 1
  [[ $loaded =~ ^i[[:space:]]+[0-9]+$ ]] || return 1
  # start() runs the scripts loaded and not running yet (Scripting::runScripts).
  bus call org.kde.KWin /Scripting org.kde.kwin.Scripting start >/dev/null 2>&1
}
snap_probe_registered() {
  bus call org.kde.kglobalaccel /component/kwin org.kde.kglobalaccel.Component shortcutNames 2>/dev/null |
    grep -qF "\"Plasma Fusion: Startup Probe $1\""
}
snap_script_reload() {
  local dir link probe result=1
  bus call org.kde.KWin /Scripting org.kde.kwin.Scripting isScriptLoaded s plasmafusion-snap 2>/dev/null | grep -q true || return 1
  if ! dir=$(package_dir kwin/scripts plasmafusion-snap) || [ -z "${XDG_RUNTIME_DIR:-}" ]; then
    note "snap sizes: the running snap script is an older one (the new one comes with the next login)"
    return 1
  fi
  probe="${BASHPID}-$(date +%s%N)"
  link=$XDG_RUNTIME_DIR/plasma-fusion/kwin-scripts/plasmafusion-snap-$probe
  # This function is called from a condition, so errexit cannot guard these preparation steps.
  mkdir -p "${link%/*}" && ln -sfn "$dir" "$link" || return 1
  kwriteconfig6 --file kwinrc --group Script-plasmafusion-snap --key StartupProbe "$probe" || return 1
  if snap_script_start "$link"; then
    for _ in $(seq 1 20); do
      if snap_probe_registered "$probe"; then result=0; break; fi
      sleep 0.5
    done
  fi
  # No key is assigned to this startup-only action. Remove its saved registry entry as well as
  # the temporary config key, even when component creation failed or timed out.
  kwriteconfig6 --file kwinrc --group Script-plasmafusion-snap --key StartupProbe --delete || result=1
  bus call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel unregister ss kwin \
    "Plasma Fusion: Startup Probe $probe" >/dev/null 2>&1 || result=1
  if [ "$result" = 0 ]; then
    note "snap sizes: the running snap script is an older one (loaded again from the installed files)"
  fi
  return "$result"
}
apply_snap_cycle_keys() {
  local side key monitor_old monitor_spatial
  read_key plasmafusionrc Shortcuts SnapCycleKeys
  if [ "$1" = migrate ] && [ "$REPLY" = "$SNAP_CYCLE_KEYS_VERSION" ]; then
    note "directional keys: window shortcuts are as the user has them (kept)"
    return 0
  fi
  if [ "$DRY" = 0 ]; then
    # KGlobalAccel retains inactive action names after unload. A pending version upgrade must
    # load the installed code even when every new name is already present in its registry.
    if [ "$REPLY" != "$SNAP_CYCLE_KEYS_VERSION" ] || ! snap_cycle_actions_registered; then
      if ! snap_script_reload; then
        note "snap sizes: the installed script could not be reloaded (keys not set)"
        return 0
      fi
    fi
    for _ in $(seq 1 20); do snap_cycle_actions_registered && break; sleep 0.5; done
    if ! snap_cycle_actions_registered; then
      note "snap sizes: the snap KWin script's actions are not registered (keys not set)"
      return 0
    fi
  fi
  for side in Left Right Up Down; do
    case $side in
      Left) key=$((META + K_LEFT)); monitor_old="Window to Previous Screen"; monitor_spatial="Window One Screen to the Left" ;;
      Right) key=$((META + K_RIGHT)); monitor_old="Window to Next Screen"; monitor_spatial="Window One Screen to the Right" ;;
      Up) key=$((META + K_UP)); monitor_old="Window One Screen Up"; monitor_spatial=$monitor_old ;;
      Down) key=$((META + K_DOWN)); monitor_old="Window One Screen Down"; monitor_spatial=$monitor_old ;;
    esac
    case "$1:$side" in
      migrate:Up) migrate_vertical_key Up "$key" "Window Maximize" $((META + K_PAGEUP)) ;;
      migrate:Down) migrate_vertical_key Down "$key" "Window Restore" $((META + K_BACKSPACE)) ;;
      *) apply_directional_key "$1" "$SNAP_CYCLE $side" "$key" 0 "Window Quick Tile $side" ;;
    esac
    apply_directional_key "$1" "Plasma Fusion: Move to Screen $side" $((key + SHIFT)) 1 \
      "$monitor_old" "$monitor_spatial"
  done
  set_key plasmafusionrc Shortcuts SnapCycleKeys "$SNAP_CYCLE_KEYS_VERSION"
}

# ---------- 0. the look before Plasma Fusion ----------

# Saved once, from the newest backup taken while another Global Theme was active (on a first run,
# the backup just taken), so "My previous desktop" can be chosen in System Settings.
# fusion-restore.sh stays the full undo; the package stays installed.
save_previous_look() {
  local pick='' b lnf opts=()
  say "Previous look"
  if [ -e "$DATA/plasma/look-and-feel/$PREVIOUS_LNF/metadata.json" ]; then
    note "Global Theme \"My previous desktop\" ($PREVIOUS_LNF) exists (kept)"
    return 0
  fi
  if [ ! -f "$HERE/previous-theme.py" ]; then
    note "note: $HERE/previous-theme.py is missing; \"My previous desktop\" is not saved"
    return 0
  fi
  [ "$DRY" = 1 ] && opts=(--dry-run)
  shopt -s nullglob
  for b in "$STATE"/backup-*/; do
    lnf=$(sed -n 's/^lookandfeel=//p' "$b/info" 2>/dev/null || true)
    case $lnf in org.plasmafusion.*) ;; *) pick=${b%/} ;; esac
  done
  shopt -u nullglob
  lnf=$(kreadconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage)
  if [ -n "$pick" ]; then
    note "save the look of $pick as the Global Theme \"My previous desktop\" ($PREVIOUS_LNF)"
  elif [ "$DRY" = 1 ] && [[ $lnf != org.plasmafusion.* ]]; then
    note "save the current look as the Global Theme \"My previous desktop\" ($PREVIOUS_LNF)"
    opts+=(--config-dir "$CONFIG" --lookandfeel "$lnf")
  else
    note "no backup from before Plasma Fusion: \"My previous desktop\" is not saved"
    return 0
  fi
  [ -z "$pick" ] || opts+=(--backup "$pick")
  CHANGES=$((CHANGES + 1))
  python3 "$HERE/previous-theme.py" --data "$DATA" "${opts[@]}" | sed 's/^/  /' ||
    note "warning: saving \"My previous desktop\" failed (nothing else is affected)"
}

# ---------- 1. Global Theme and layout ----------

[ "$DRY" = 1 ] && say "Dry run: nothing is changed." || make_backup
save_previous_look
if [ -n "$INSTALL" ]; then
  install_build
elif [ -n "$CONFIG_SRC" ]; then
  say "Per-user configuration from $CONFIG_SRC"
  install_config "$CONFIG_SRC"
fi

current_lnf=$(kreadconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage)
reset=0
case $LAYOUT in
  reset) reset=1 ;;
  keep) reset=0 ;;
  auto) fusion_layout_present || reset=1 ;;
esac
shell_running=0
has_name org.kde.plasmashell && shell_running=1
keep_auto=()
[ "$AUTO" = 1 ] && keep_auto=(-k)

# The compiled title bars, when the user (or DEPLOY-1) chose them and the installed build passes
# the login check's KDecoration/Qt ABI check: a Global Theme apply removes the user's own kwinrc
# [org.kde.kdecoration2] library and theme, so they are kept only when verified and held on a safe
# fallback before section 4's KWin reconfigure otherwise.
keep_cpp_deco=0
DECO_WAS_HELD=0
DEFER_DECO_HOLD=0
DECO_FALLBACK_LIB=''
DECO_FALLBACK_THEME=''
decoration_held && DECO_WAS_HELD=1
deco_abi_ok=0
cpp_decoration_installed && decoration_gate_ok && deco_abi_ok=1
read_key kwinrc org.kde.kdecoration2 library
[ "$REPLY" = org.plasmafusion.decoration ] && [ "$deco_abi_ok" = 1 ] && keep_cpp_deco=1

say "Global Theme"
note "${current_lnf:-<default>} -> $LNF; layout: $([ "$reset" = 1 ] && echo rebuilt || echo kept)"
CHANGES=$((CHANGES + 1))
restart_why=
if [ "$reset" = 0 ]; then
  note "run: plasma-apply-lookandfeel -a $LNF ${keep_auto[*]}"
  [ "$DRY" = 1 ] || apply_lnf -a "$LNF" "${keep_auto[@]}"
  if [ -n "$INSTALL" ] && [ "$shell_running" = 1 ]; then
    # Widgets that were just updated on disk are loaded again only by a new plasmashell.
    restart_why="load the installed widgets"
  fi
elif [ "$shell_running" = 1 ]; then
  # plasmashell reads the Global Theme's desktop type (the widget-only "Desktop") only when it
  # starts, so apply the appearance, restart it, then rebuild the layout.
  note "run: plasma-apply-lookandfeel -a $LNF ${keep_auto[*]}"
  note "restart plasmashell"
  note "run: plasma-apply-lookandfeel -a $LNF --resetLayout ${keep_auto[*]}"
  if [ "$DRY" = 0 ]; then
    apply_lnf -a "$LNF" "${keep_auto[@]}"
    restart_plasmashell
    apply_lnf -a "$LNF" --resetLayout "${keep_auto[@]}"
    sleep 2
    note "panels after rebuild: $(wait_panels 2)"
    sleep 3
  fi
  restart_why="widgets created in a running shell load part of their settings only at start"
else
  # Without a running plasmashell the layout cannot be rebuilt live; removing the layout file
  # makes plasmashell build the Plasma Fusion layout when it next starts.
  note "run: plasma-apply-lookandfeel -a $LNF --resetLayout ${keep_auto[*]}"
  note "plasmashell is not running: remove ~/.config/plasma-org.kde.plasma.desktop-appletsrc so its next start builds the layout"
  if [ "$DRY" = 0 ]; then
    apply_lnf -a "$LNF" --resetLayout "${keep_auto[@]}" || true
    rm -f "$CONFIG/plasma-org.kde.plasma.desktop-appletsrc"
  fi
  note "note: run this again once plasmashell runs, for the top bar's floating pop-ups and the quick-settings shortcut"
fi
apply_decoration_after_lnf "$keep_cpp_deco" "$deco_abi_ok"
apply_widget_style
# Written before the (last) restart, which is what applies it.
if has_name org.kde.plasmashell && fusion_layout_present; then
  if ensure_floating_applets && [ -z "$restart_why" ]; then
    restart_why="apply the top bar's floating pop-ups"
  fi
fi
# An existing Plasma Fusion layout (kept): migrated in place while plasmashell is stopped, in the
# restart that applies the steps above (one restart for all of it).
migrate=0 card_size='' layout_checked=0 migrate_failed=0
if [ "$LAYOUT" = auto ] && [ "$reset" = 0 ] && has_name org.kde.plasmashell; then
  card_size=$(card_screen_size)
  layout_needs_migration "$card_size" && migrate=1
  layout_checked=1
fi
if [ "$migrate" = 1 ]; then
  say "Desktop and top bar (existing layout, kept)"
  note "stop plasmashell${restart_why:+ (also to $restart_why)}"
  if [ "$DRY" = 1 ]; then
    migrate_layout "$card_size" || true
  else
    stop_plasmashell
    migrate_layout "$card_size" || { migrate_failed=1; note "warning: the layout migration stopped; the layout file is as far as it got (the backup has the original)"; }
    start_plasmashell
  fi
  note "start plasmashell"
elif [ -n "$restart_why" ]; then
  [ "$LAYOUT" != auto ] || [ "$reset" = 1 ] || note "desktop and top bar: nothing to migrate"
  note "restart plasmashell ($restart_why)"
  [ "$DRY" = 1 ] || restart_plasmashell
fi
if [ "$DRY" = 0 ] && has_name org.kde.plasmashell && fusion_layout_present; then
  note "panel thickness: $(fix_panel_thickness)"
fi
record_layout_marks "$layout_checked" "$reset" "$migrate_failed"
set_key kdeglobals KDE DefaultDarkLookAndFeel "$DARK"
set_key kdeglobals KDE DefaultLightLookAndFeel "$LIGHT"
set_key kdeglobals KDE AutomaticLookAndFeel "$([ "$AUTO" = 1 ] && echo true || echo false)"

# Fallback cursor theme for apps that read libXcursor's "default" theme (XWayland, Wine, Java,
# Steam, Flutter, Flatpak) rather than kcminputrc. Never exports XCURSOR_THEME or XCURSOR_SIZE in
# the session env (setting both breaks live KWin cursor switching; docs/parts/cursors.md).
cursor_default_text() {
  cat <<EOF
[Icon Theme]
$CURSOR_DEFAULT_MARKER
Inherits=$CURSOR_THEME
EOF
}
ensure_default_cursor_theme() {
  local target=$HOME/$CURSOR_DEFAULT_REL
  if { [ -e "$target" ] || [ -L "$target" ]; } &&
    ! { [ -f "$target" ] && [ ! -L "$target" ] && grep -qF "$CURSOR_DEFAULT_MARKER" "$target" 2>/dev/null; }; then
    note "$target is not managed by Plasma Fusion (kept as it is)"
    return 0
  fi
  install_text "$target" "$(cursor_default_text)" || true
}

# ---------- 1b. fonts and cursor ----------

# Set once. The Global Themes carry no fonts and no cursor: every theme apply (the automatic
# light/dark switch and the quick-settings Dark tile too) writes a theme's values to
# ~/.config/kdedefaults and deletes the user's own keys for them, so fonts in the theme would
# undo the user's font size at every switch. Later runs leave the user's choices alone.
# KConfig does not write a value that ~/.config/kdedefaults already gives (an older Plasma
# Fusion theme left Manrope there); that is fine, set_key then reports it unchanged.
say "Fonts and cursor"
if [ "$FONTS" = 1 ] || [ "$(kreadconfig6 --file plasmafusionrc --group Setup --key FontsAndCursor)" != "done" ]; then
  set_key kdeglobals General font "$UI_FONT"
  set_key kdeglobals General menuFont "$UI_FONT"
  set_key kdeglobals General toolBarFont "$UI_FONT"
  set_key kdeglobals General smallestReadableFont "$SMALL_FONT"
  set_key kdeglobals WM activeFont "$TITLE_FONT"
  cur_cursor=$(kreadconfig6 --file kcminputrc --group Mouse --key cursorTheme)
  if ! data_path "icons/$CURSOR_THEME/index.theme" >/dev/null; then
    note "note: cursor theme $CURSOR_THEME is not installed; the cursor stays ${cur_cursor:-<default>}"
  elif [ "$cur_cursor" = "$CURSOR_THEME" ]; then
    note "kcminputrc [Mouse] cursorTheme = $CURSOR_THEME (unchanged)"
    ensure_default_cursor_theme
  else
    # plasma-apply-cursortheme writes kcminputrc and switches the running session's cursor.
    note "cursor: ${cur_cursor:-<default>} -> $CURSOR_THEME (plasma-apply-cursortheme)"
    CHANGES=$((CHANGES + 1))
    if [ "$DRY" = 0 ] && ! plasma-apply-cursortheme "$CURSOR_THEME" >/dev/null 2>&1; then
      config_write --file kcminputrc --group Mouse --key cursorTheme "$CURSOR_THEME"
      note "note: plasma-apply-cursortheme failed; kcminputrc set, the cursor changes at the next login"
    fi
    ensure_default_cursor_theme
  fi
  set_key plasmafusionrc Setup FontsAndCursor "done"
  [ "$DRY" = 1 ] || dbus-send --session --type=signal /KDEPlatformTheme org.kde.KDEPlatformTheme.refreshFonts 2>/dev/null || true
  # The layout above was sized with the font from before (its text scale): size the bars again.
  if [ "$DRY" = 0 ] && has_name org.kde.plasmashell && fusion_layout_present; then
    note "panel thickness with the new font: $(fix_panel_thickness)"
  fi
else
  note "set by an earlier run (plasmafusionrc [Setup] FontsAndCursor=done): the current fonts and cursor stay; --fonts sets them again"
  cur_cursor=$(kreadconfig6 --file kcminputrc --group Mouse --key cursorTheme)
  if [ "$cur_cursor" = "$CURSOR_THEME" ] && data_path "icons/$CURSOR_THEME/index.theme" >/dev/null; then
    ensure_default_cursor_theme
  fi
fi

# ---------- 2. virtual desktops ----------

say "Workspaces"
desktops_json=$(bus_json get-property org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager desktops)
count=$(printf '%s' "$desktops_json" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["data"]))')
# With dynamic workspaces on (the plasmafusion-workspaces KWin script, off unless the user turned it
# on) the workspaces follow the windows: the missing named ones are not created - the script would
# remove them again, empty, and every run would count them as changes. The existing ones are named.
read_key kwinrc Plugins plasmafusion-workspacesEnabled
DYNAMIC_WORKSPACES=0
[ "$REPLY" = true ] && DYNAMIC_WORKSPACES=1
for i in "${!DESKTOP_NAMES[@]}"; do
  name=${DESKTOP_NAMES[$i]}
  if [ "$i" -ge "$count" ] && [ "$DYNAMIC_WORKSPACES" = 1 ]; then
    note "workspace $((i + 1)) \"$name\": not created (dynamic workspaces are on: workspaces come as windows need them)"
    continue
  fi
  if [ "$i" -ge "$count" ]; then
    note "create workspace $((i + 1)) \"$name\""
    CHANGES=$((CHANGES + 1))
    if [ "$DRY" = 0 ]; then
      bus call org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager createDesktop us "$i" "$name"
    fi
    continue
  fi
  read -r id cur < <(printf '%s' "$desktops_json" | python3 -c '
import json,sys
d = json.load(sys.stdin)["data"][int(sys.argv[1])]
print(d[1], d[2])' "$i")
  if [ "$cur" = "$name" ]; then
    note "workspace $((i + 1)) \"$name\" (unchanged)"
  else
    note "rename workspace $((i + 1)): \"$cur\" -> \"$name\""
    CHANGES=$((CHANGES + 1))
    [ "$DRY" = 1 ] || bus call org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager setDesktopName ss "$id" "$name"
  fi
done
if [ "$DRY" = 0 ]; then
  # Remember which workspaces this run created, so fusion-restore.sh can remove them again.
  bus_json get-property org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager desktops |
    python3 -c '
import json,sys
before = {d[1] for d in json.load(open(sys.argv[1]))["data"]}
for d in json.load(sys.stdin)["data"]:
    if d[1] not in before:
        print(d[1])' "$BACKUP/desktops.json" >"$BACKUP/created-desktops"
fi
rows=$(bus get-property org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager rows | awk '{print $2}')
if [ "$rows" != 1 ]; then
  note "workspace rows: $rows -> 1"
  CHANGES=$((CHANGES + 1))
  [ "$DRY" = 1 ] || bus set-property org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager rows u 1
else
  note "workspace rows = 1 (unchanged)"
fi

# ---------- 3. shortcuts ----------

say "Shortcuts"
KEY_1=$((0x31))
for n in 1 2 3 4; do
  # The task manager's "activate task manager entry N" owns Meta+N by default; Meta+N switches
  # workspace in Plasma Fusion (Overview board), so the task manager entries lose it and the
  # workspace switch gets it next to its own keys (Ctrl+FN, Meta+FN).
  shortcut_remove plasmashell "activate task manager entry $n" $((META + KEY_1 + n - 1))
  shortcut_add kwin "Switch to Desktop $n" $((META + KEY_1 + n - 1))
done
if [ "$WINDOWS_SET" = 1 ]; then
  note "Windows-style set (owner decision 6); the keys it takes from other actions are in the backup"
  apply_launcher_keys
  apply_window_keys
elif [ "$SHORTCUTS" = keep ]; then
  note "Windows-style set not applied (--keep-shortcuts)"
else
  note "Windows-style set applied by an earlier run of this version (--shortcuts applies it again)"
  apply_krunner_key_upgrade
fi

# ---------- 4. KWin ----------

say "KWin"
# thumbnail_grid: what the login check writes while another Global Theme is chosen (gate.md).
managed_key kwinrc TabBox LayoutName "$SWITCHER" "$SWITCHER" thumbnail_grid
managed_key kwinrc TabBox DesktopMode "$TABBOX_DESKTOP_MODE" "$TABBOX_DESKTOP_MODE"
managed_key kwinrc TabBox HighlightWindows false false
managed_key kwinrc TabBox DelayTime "$TABBOX_DELAY"
managed_key kwinrc TabBoxAlternative LayoutName "$SWITCHER" "$SWITCHER" thumbnail_grid
managed_key kwinrc TabBoxAlternative DesktopMode "$TABBOX_ALT_DESKTOP_MODE" "$TABBOX_ALT_DESKTOP_MODE"
managed_key kwinrc TabBoxAlternative HighlightWindows false false
package_dir kwin/tabbox "$SWITCHER" >/dev/null || package_dir kwin-wayland/tabbox "$SWITCHER" >/dev/null ||
  note "note: window switcher $SWITCHER is not installed yet; KWin uses its default until it is"
# Hot corner: 9 = no screen edge, 7 = top-left corner. --hot-corner turns it on. Without it the
# corner is off on a first run, and whatever the key holds on a later run is the user's: a corner
# turned on in the settings module or under System Settings > Screen Edges. Not the upgrade rule's
# "unset is ours": KWin's own default is the top-left corner (overviewconfig.kcfg), so Screen Edges
# turning it on deletes the key, and an unset key on a HOME Plasma Fusion set up means "on".
if [ "$HOT_CORNER" = 1 ]; then
  set_key kwinrc Effect-overview BorderActivate 7
elif [ "$PREV_VERSION" = 0 ]; then
  set_key kwinrc Effect-overview BorderActivate 9
else
  read_key kwinrc Effect-overview BorderActivate
  note "kwinrc [Effect-overview] BorderActivate = $(show "$REPLY") (kept: the user's hot corner)"
fi
managed_key kwinrc Effect-blur BlurStrength "$BLUR_STRENGTH" "$BLUR_STRENGTH"
managed_key kwinrc Effect-blur NoiseStrength "$BLUR_NOISE" "$BLUR_NOISE"
managed_key kwinrc Effect-blur Saturation "$BLUR_SATURATION" "$BLUR_SATURATION"
managed_key kwinrc org.kde.kdecoration2 BorderSizeAuto false false
for script in "${KWIN_SCRIPTS[@]}"; do
  if package_dir kwin/scripts "$script" >/dev/null || package_dir kwin-wayland/scripts "$script" >/dev/null; then
    managed_key kwinrc Plugins "${script}Enabled" true true
  else
    note "note: KWin script $script is not installed yet; run this again after installing it"
  fi
done
# Modal dialogs slide out of their parent (the attach script places them under its title bar).
managed_key kwinrc Plugins sheetEnabled true true
# Tablet navigation (TABLET2 N1): wait for the login check before enabling the native effect.
NAV_EFFECT=0
if package_dir kwin/effects plasmafusion_navigation >/dev/null; then
  NAV_EFFECT=1
else
  note "note: the tablet navigation effect is not installed (plasma-fusion-navigation); tablet posture keeps KWin's edges"
fi
# Snap-zone preview drawn by plasmafusion-snap's outline (KWin resolves the path in the data
# directories; it loads it the next time it shows an outline after a restart of KWin).
if data_path "$OUTLINE_QML" >/dev/null; then
  managed_key kwinrc Outline QmlPath "$OUTLINE_QML" "$OUTLINE_QML"
else
  note "note: $OUTLINE_QML is not installed yet; KWin keeps its own snap-zone outline"
fi
# On-screen keyboard (TABLET T6): off in laptop posture; from then on quick settings switches it with
# the posture. In tablet posture it stays as it is. Another input method the user chose is kept, and
# so is the keyboard while quick settings' keyboard policy (the settings page's "On-screen
# keyboard") is "On touch": that policy wants it in laptop posture too, and quick settings writes
# the key only when the posture or the policy changes, so a blank key would stay until the next
# login.
if bus get-property org.kde.KWin /org/kde/KWin org.kde.KWin.TabletModeManager tabletMode 2>/dev/null | grep -q true; then
  note "kwinrc [Wayland] InputMethod: tablet posture, left on (quick settings switches it)"
elif keyboard_policy_touch; then
  note "kwinrc [Wayland] InputMethod: quick settings' keyboard policy is On touch (left as it is)"
else
  osk=$(system_data_path applications/org.kde.plasma.keyboard.desktop) || osk=$OSK_DESKTOP
  managed_key kwinrc Wayland InputMethod "" "$osk" "$OSK_DESKTOP"
fi
# plasma-keyboard (6.7 and later) shows an accent pop-up when a physical key is held 600 ms while
# it runs, which turns a held key into a pop-up and broke password entry for users
# (discussion.fedoraproject.org/t/194845). Off (TABLET2 P0); the on-screen keys keep their own
# long-press accents.
managed_key plasmakeyboardrc General diacriticsPopupEnabled false
# Esc, Tab and arrow keys on the on-screen keyboard (research E-phone 4.3 MUST; docs/parts/keyboard.md):
# layouts built from plasma-keyboard's installed ones in ~/.local/share/plasma/keyboard/layouts, built
# again at login when plasma-keyboard changes; "plasma-fusion-keyboard-keys remove" turns them off for
# good (this run then keeps them off).
KEYS_TOOL=$(helper_path plasma-fusion-keyboard-keys) || KEYS_TOOL=${HELPER_DIRS[0]}/plasma-fusion-keyboard-keys
if system_data_path plasma/keyboard/layouts >/dev/null && [ -x "$KEYS_TOOL" ]; then
  if [ "$DRY" = 1 ]; then
    note "$("$KEYS_TOOL" refresh --dry-run 2>&1 || true) $("$KEYS_TOOL" status 2>&1)"
  else
    "$KEYS_TOOL" refresh >/dev/null 2>&1 || note "warning: the on-screen keyboard's terminal keys could not be built"
    note "$("$KEYS_TOOL" status 2>&1)"
  fi
else
  note "on-screen keyboard keys: plasma-keyboard or $KEYS_TOOL not installed"
fi
if [ "$DRY" = 0 ]; then
  bus call org.kde.KWin /KWin org.kde.KWin reconfigure >/dev/null
  # Loads scripts that are enabled but not running yet.
  bus call org.kde.KWin /Scripting org.kde.kwin.Scripting start >/dev/null 2>&1 || true
  for effect in blur overview; do
    bus call org.kde.KWin /Effects org.kde.kwin.Effects reconfigureEffect s "$effect" >/dev/null 2>&1 || true
  done
fi
if [ "$WINDOWS_SET" = 1 ]; then
  apply_dock_entry_keys claim
  apply_snap_cycle_keys claim
elif [ "$SHORTCUTS" != keep ]; then
  apply_dock_entry_keys migrate
  apply_snap_cycle_keys migrate
fi

# Tiling: padding on every screen and workspace, set live through a one-shot KWin script
# (the layouts are stored per workspace and screen UUID, so a static kwinrc cannot seed them).
note "tiling: padding $TILE_PADDING px on every screen and workspace; default 25/50/25 layout gets a split right column"
if [ "$DRY" = 0 ]; then
  tile_js=$(mktemp --suffix=.js)
  cat >"$tile_js" <<JS
const padding = $TILE_PADDING;
const near = (a, b) => Math.abs(a - b) < 0.01;
for (const output of workspace.screens) {
    for (const desktop of workspace.desktops) {
        const root = workspace.rootTile(output, desktop);
        if (!root) {
            continue;
        }
        root.padding = padding;
        const t = root.tiles;
        if (t.length === 3 && t.every(c => c.tiles.length === 0)
                && near(t[0].relativeGeometry.width, 0.25) && near(t[1].relativeGeometry.width, 0.5)) {
            t[2].split(2); // KWin.Tile.Vertical: top and bottom halves
        }
    }
}
JS
  bus call org.kde.KWin /Scripting org.kde.kwin.Scripting unloadScript s plasmafusion-oneshot >/dev/null 2>&1 || true
  sid=$(bus call org.kde.KWin /Scripting org.kde.kwin.Scripting loadScript ss "$tile_js" plasmafusion-oneshot | awk '{print $2}')
  if [ "${sid:--1}" -ge 0 ] 2>/dev/null; then
    bus call org.kde.KWin "/Scripting/Script$sid" org.kde.kwin.Script run >/dev/null 2>&1 ||
      bus call org.kde.KWin /Scripting org.kde.kwin.Scripting start >/dev/null
    sleep 1
    bus call org.kde.KWin /Scripting org.kde.kwin.Scripting unloadScript s plasmafusion-oneshot >/dev/null 2>&1 || true
  else
    note "warning: could not load the tiling script"
  fi
  rm -f "$tile_js"
fi

# ---------- 5. shell ----------

say "Shell"
managed_key plasmarc PlasmaToolTips Delay "$TOOLTIP_DELAY" 600
managed_key plasmarc OSD Enabled true true
managed_key plasmarc OSD kbdLayoutChangedEnabled true true
managed_key plasmanotifyrc Notifications PopupPosition TopRight TopRight
managed_key plasmanotifyrc Notifications PopupTimeout "$NOTIFICATION_TIMEOUT" "$NOTIFICATION_TIMEOUT"
# File-copy and other job pop-ups close after the timeout instead of staying until the job ends
# (research D-desktop, complaint 15); their progress stays in the notification history.
managed_key plasmanotifyrc Jobs PermanentPopups false
managed_key krunnerrc General FreeFloating true true
# Keyboard layout badge (quick settings, lock screen): kxkbrc is left alone on purpose. The
# badge shows the current layout's [Layout] DisplayNames entry when the user set one, else its
# short name in capitals ("US" where the board draws its sample "EN"); writing kxkbrc Use or
# LayoutList would replace the layouts KWin takes from the system (XKB_DEFAULT_LAYOUT).
# Quick settings: Meta+A (the Windows-style set; Meta+N then opens its notification list, Meta+V
# its clipboard sheet and Ctrl+Meta+Alt+V strips clipboard formatting) or Meta+N.
if has_name org.kde.plasmashell; then
  if [ "$WINDOWS_SET" = 1 ]; then
    ensure_widget_shortcut org.plasmafusion.quicksettings "$QS_SHORTCUT" "$QS_SHORTCUT_TEXT" "quick settings" "$QS_OLD_SHORTCUT_TEXT" claim
    ensure_notify_shortcut claim
    ensure_clipboard_shortcut claim
    set_key plasmafusionrc Shortcuts ClipboardKey "$CLIPBOARD_KEY_VERSION"
    if ensure_plain_clipboard_shortcut claim; then
      set_key plasmafusionrc Shortcuts PlainClipboardKey "$PLAIN_CLIPBOARD_KEY_VERSION"
    fi
  elif [ "$SHORTCUTS" = keep ]; then
    ensure_widget_shortcut org.plasmafusion.quicksettings "$QS_OLD_SHORTCUT" "$QS_OLD_SHORTCUT_TEXT" "quick settings" "" free
    apply_plain_clipboard_key_upgrade
  else
    # A widget made by a later layout rebuild gets its key again, when nothing else took it.
    ensure_widget_shortcut org.plasmafusion.quicksettings "$QS_SHORTCUT" "$QS_SHORTCUT_TEXT" "quick settings" "" free
    # The clipboard upgrade first: it reads the Meta+N that ensure_notify_shortcut may give.
    apply_clipboard_key_upgrade
    ensure_notify_shortcut free
    apply_plain_clipboard_key_upgrade
  fi
else
  note "quick settings: plasmashell is not running (no shortcut set)"
fi
ensure_copytext_shortcut

# ---------- 6. lock screen ----------

say "Lock screen"
if wallpaper_meta=$(data_path "wallpapers/$WALLPAPER/metadata.json"); then
  managed_key kscreenlockerrc Greeter WallpaperPlugin org.kde.image org.kde.image
  managed_key kscreenlockerrc Greeter/Wallpaper/org.kde.image/General Image "file://$(dirname "$wallpaper_meta")/" \
    "file://$DATA/wallpapers/$WALLPAPER/" "file:///usr/share/wallpapers/$WALLPAPER/"
else
  note "note: wallpaper $WALLPAPER is not installed; the lock screen keeps its wallpaper"
fi
if [ -x "$HERE/lockscreen-enable.sh" ] && package_dir plasma/shells "$LOCKSHELL" >/dev/null; then
  if [ "$(bash "$HERE/lockscreen-enable.sh" --check 2>/dev/null | sed -n 's/^enabled: *//p' | cut -d' ' -f1)" = yes ]; then
    note "Plasma Fusion lock screen $LOCKSHELL enabled (unchanged)"
  else
    note "enable the Plasma Fusion lock screen $LOCKSHELL (lockscreen-enable.sh; from the next login)"
    CHANGES=$((CHANGES + 1))
    if [ "$DRY" = 0 ]; then
      bash "$HERE/lockscreen-enable.sh" | sed 's/^/  /'
    fi
  fi
else
  note "note: lock screen $LOCKSHELL (or lockscreen-enable.sh) is not installed; Plasma's own lock screen stays"
fi

# ---------- 7. terminal and editor ----------

say "Terminal and editor"
if data_path "konsole/$KONSOLE_PROFILE" >/dev/null; then
  managed_key konsolerc "Desktop Entry" DefaultProfile "$KONSOLE_PROFILE" "$KONSOLE_PROFILE"
else
  note "note: Konsole profile $KONSOLE_PROFILE is not installed"
fi
if data_path "org.kde.syntax-highlighting/themes/$EDITOR_THEME.theme" >/dev/null; then
  for rc in katerc kwriterc; do
    # KTextEditor picks only Breeze Light/Dark on its own, so the theme is set explicitly.
    managed_key "$rc" "KTextEditor Renderer" "Auto Color Theme Selection" false false
    managed_key "$rc" "KTextEditor Renderer" "Color Theme" "$EDITOR_THEME" "$EDITOR_THEME"
  done
else
  note "note: editor colour theme $EDITOR_THEME is not installed"
fi

# ---------- 7b. text rendering ----------

say "Text rendering"
fonts_rc=0
ensure_fonts_conf || fonts_rc=$?
case $fonts_rc in
  0) CHANGES=$((CHANGES + 1)) ;;
  2) ;;
  *) note "warning: ~/.config/$FONTS_CONF_REL was left as it is; Qt and GTK keep their text rendering" ;;
esac
# What the Fonts page writes next to the file (krdb and the Fonts page itself read these).
managed_key kdeglobals General XftAntialias true
managed_key kdeglobals General XftHintStyle hintslight
managed_key kdeglobals General XftSubPixel none
if [ "$DRY" = 0 ] && [ "$fonts_rc" = 0 ]; then
  command -v fc-cache >/dev/null && fc-cache >/dev/null 2>&1 || true
  dbus-send --session --type=signal /KDEPlatformTheme org.kde.KDEPlatformTheme.refreshFonts 2>/dev/null || true
  note "applications started from now on draw greyscale text; running ones after a restart (plasmashell restarts below or at the next login)"
fi

# ---------- 7c. session environment ----------

# Two variables for the whole session, from the next login: startplasma sources this file before
# KWin and plasmashell start and hands the variables to systemd and D-Bus activation.
# - GTK_USE_PORTAL=1: GTK 3 programs (and Firefox) open the KDE file dialog through the desktop
#   portal (GAPS G12; GTK 4 does by itself).
# - QSG_DISTANCEFIELD_ANTIALIASING=gray: Qt Quick draws text of the default type (distance fields,
#   every plain Text item, Plasma Fusion's own among them) with subpixel colours unless told
#   otherwise; fontconfig does not reach that path (qtdeclarative qsgdefaultcontext.cpp). Greyscale,
#   like fonts.conf gives Qt Widgets, Plasma's native text and GTK (GAPS D9, ADAPTIVE fix 20).
say "Session environment"
session_env() { # $1: 1 to include ELECTRON_OZONE_PLATFORM_HINT=auto, 0 (default) to omit
  cat <<'EOF'
# Plasma Fusion session environment. Installed by tools/device/fusion-config.sh, removed by
# tools/device/fusion-restore.sh. startplasma sources it at login; it only sets variables.
# GTK applications open the KDE file dialog (through the desktop portal).
export GTK_USE_PORTAL=1
# Qt Quick text drawn with distance fields uses greyscale antialiasing (no colour fringes).
export QSG_DISTANCEFIELD_ANTIALIASING=gray
EOF
  if [ "${1:-0}" = 1 ]; then
    cat <<'EOF'
# Opt-in Wayland Ozone hint for legacy Electron 28-37 apps (--electron-wayland).
export ELECTRON_OZONE_PLATFORM_HINT=auto
EOF
  fi
}
ensure_session_env() {
  local want=0 cur
  if [ "$ELECTRON_WAYLAND" = 1 ]; then
    set_key plasmafusionrc Compat ElectronWayland true
    want=1
  elif [ "$ELECTRON_WAYLAND" = 0 ]; then
    set_key plasmafusionrc Compat ElectronWayland false
    want=0
  else
    cur=$(kreadconfig6 --file plasmafusionrc --group Compat --key ElectronWayland 2>/dev/null || true)
    [ "$cur" = true ] && want=1
  fi
  local rc=0
  install_text "$CONFIG/$SESSION_ENV_REL" "$(session_env "$want")" || rc=$?
  if [ "$rc" = 0 ]; then
    note "from the next login"
  elif [ "$rc" -ge 2 ]; then
    note "warning: failed to update $CONFIG/$SESSION_ENV_REL (exit $rc)"
    return 1
  fi
}
ensure_session_env || STEP_FAILED=1

# ---------- 7d. power tiers ----------

say "Power tiers"
install_user_service plasma-fusion-powerfx.service powerfx

# ---------- 7d1. familiar app icons ----------

# Every installed app's own icon on a Plasma Fusion tile (docs/parts/app-icons.md), drawn into
# ~/.local/share/icons/PlasmaFusion{,-Dark} and kept up to date by the service as apps change.
# plasmafusionrc [Icons] AppIcons=designs keeps the designed tiles (the service then removes them).
say "App icons"
install_user_service plasma-fusion-app-icons.service appicons

# ---------- 7d2. per-app compatibility (HIDPI-1) ----------

# LibreOffice's scale guard: ~/.local/bin/libreoffice (and ~/.local/bin/soffice when soffice is in
# PATH), first in the session's PATH, link to plasma-fusion-libreoffice, which starts LibreOffice
# through XWayland only while a screen at 100 % sits next to a scaled one (LibreOffice's Qt
# backends draw twice too big there, tdf#141578), and the hidden soffice.desktop names those
# XWayland windows. Only with LibreOffice installed; any existing ~/.local/bin/{libreoffice,soffice}
# that is not Plasma Fusion's is left alone.
is_fusion_lo_link() { # LINK [EXPECTED_GUARD]
  local link=$1 expected=${2:-} raw resolved d exp_res
  [ -L "$link" ] || return 1
  raw=$(readlink "$link" 2>/dev/null || true)
  [ -n "$raw" ] || return 1
  resolved=$(readlink -f "$link" 2>/dev/null || printf '%s' "$raw")
  if [ -n "$expected" ]; then
    exp_res=$(readlink -f "$expected" 2>/dev/null || printf '%s' "$expected")
    if [ "$raw" = "$expected" ] || [ "$resolved" = "$exp_res" ]; then
      return 0
    fi
  fi
  for d in ${HELPER_DIRS[@]+"${HELPER_DIRS[@]}"} "$HOME/.local/libexec/plasma-fusion" \
    /usr/local/libexec/plasma-fusion /usr/libexec/plasma-fusion \
    /usr/lib/plasma-fusion /run/current-system/sw/libexec/plasma-fusion; do
    [ -n "$d" ] || continue
    case $raw in "$d/plasma-fusion-libreoffice" | "$d/.plasma-fusion-libreoffice-wrapped") return 0 ;; esac
    case $resolved in "$d/plasma-fusion-libreoffice" | "$d/.plasma-fusion-libreoffice-wrapped") return 0 ;; esac
  done
  case $resolved in
    /nix/store/*-plasma-fusion-*/libexec/plasma-fusion/plasma-fusion-libreoffice | \
    /nix/store/*-plasma-fusion-*/libexec/plasma-fusion/.plasma-fusion-libreoffice-wrapped) return 0 ;;
  esac
  return 1
}

install_lo_guard_link() { # REL GUARD
  local rel=$1 guard=$2 link=$HOME/$1
  if { [ -e "$link" ] || [ -L "$link" ]; } && ! is_fusion_lo_link "$link" "$guard"; then
    note "note: $link is not Plasma Fusion's; the scale guard is left out"
  elif [ -L "$link" ] && [ "$(readlink "$link" 2>/dev/null)" = "$guard" ]; then
    note "$link -> $guard (unchanged)"
  else
    note "$link -> $guard"
    CHANGES=$((CHANGES + 1))
    [ "$DRY" = 1 ] || { mkdir -p "${link%/*}" && ln -sfn "$guard" "$link"; }
  fi
}

ensure_libreoffice_guard() {
  local lo_guard lo_entry
  libreoffice_installed || return 0
  say "LibreOffice scale guard"
  lo_guard=$(helper_path plasma-fusion-libreoffice) || lo_guard=
  if [ -z "$lo_guard" ]; then
    note "note: plasma-fusion-libreoffice is not installed yet; run this again after installing it"
  else
    ! libreoffice_cmd_installed libreoffice || install_lo_guard_link "$LO_GUARD_REL" "$lo_guard"
    ! libreoffice_cmd_installed soffice || install_lo_guard_link "$LO_SOFFICE_REL" "$lo_guard"
  fi
  if lo_entry=$(data_path plasma-fusion/compat/soffice.desktop); then
    if cmp -s "$lo_entry" "$HOME/$LO_ENTRY_REL"; then
      note "$HOME/$LO_ENTRY_REL (unchanged)"
    else
      note "$HOME/$LO_ENTRY_REL from $lo_entry"
      CHANGES=$((CHANGES + 1))
      [ "$DRY" = 1 ] || install -D -m 0644 "$lo_entry" "$HOME/$LO_ENTRY_REL"
    fi
  fi
}

ensure_libreoffice_guard

# ---------- 7d2b. Flatpak user overrides (--flatpak / --no-flatpak) ----------

# Opt-in read-only filesystem overrides for Flatpak apps so GTK 3/4 CSS, fontconfig and per-user
# icons/cursors reach sandboxed apps. Plain setup/update never mutates Flatpak overrides. Any
# path already covered in [Context] filesystems= (read-write, read-only, or denied with "!") is
# preserved untouched and never recorded as Plasma Fusion-managed.
flatpak_missing_overrides() { # FILE ENTRY...
  python3 - "$@" <<'PY'
import os
import sys

path = sys.argv[1]
want = sys.argv[2:]
existing = []
if os.path.lexists(path):
    in_context = False
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            for raw in fh:
                s = raw.strip()
                if s.startswith("[") and s.endswith("]"):
                    in_context = s == "[Context]"
                    continue
                if in_context and not s.startswith("#") and "=" in raw:
                    key, val = raw.split("=", 1)
                    if key.strip() == "filesystems":
                        existing.extend(t.strip() for t in val.strip().split(";") if t.strip())
    except OSError as exc:
        print(f"flatpak overrides error: {exc}", file=sys.stderr)
        sys.exit(1)


def base_path(entry):
    e = entry[1:] if entry.startswith("!") else entry
    for suffix in (":ro", ":rw", ":create"):
        if e.endswith(suffix):
            e = e[: -len(suffix)]
            break
    return e


covered = {base_path(tok) for tok in existing}
for entry in want:
    if base_path(entry) not in covered:
        print(entry)
PY
}

# Remove specific filesystems= tokens from a Flatpak global override file, dropping an emptied
# [Context] section and deleting the file when no non-blank content remains. Prints "removed-file"
# or "updated" on line 1 followed by the tokens actually removed and exits 0 on change, exits 2
# when unchanged/absent, or exits 1 on I/O error.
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

removed_tokens = []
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
                    kept = []
                    for tok in toks:
                        if tok in remove_set:
                            if tok not in removed_tokens:
                                removed_tokens.append(tok)
                        else:
                            kept.append(tok)
                    if len(kept) != len(toks):
                        if kept:
                            new_body.append("filesystems=" + ";".join(kept) + ";\n")
                        continue
            new_body.append(line)
        if not any(line.strip() for line in new_body):
            continue
        new_sections.append((header, new_body))
    else:
        new_sections.append((header, body))

if not removed_tokens:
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
    for tok in removed_tokens:
        print(tok)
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
for tok in removed_tokens:
    print(tok)
sys.exit(0)
PY
}

flatpak_state_update() { # add|remove ENTRY...
  local op=$1 state_file=$STATE/flatpak-overrides entry tmp
  shift
  local -a cur=() next=()
  if [ -L "$state_file" ] || { [ -e "$state_file" ] && [ ! -f "$state_file" ]; }; then
    return 1
  fi
  if [ -f "$state_file" ]; then
    mapfile -t cur <"$state_file" || return 1
  fi
  if [ "$op" = add ]; then
    for entry in "${cur[@]}" "$@"; do
      [ -n "$entry" ] || continue
      case " ${next[*]} " in *" $entry "*) ;; *) next+=("$entry") ;; esac
    done
  else
    local drop target
    for entry in "${cur[@]}"; do
      [ -n "$entry" ] || continue
      drop=0
      for target in "$@"; do
        [ "$entry" = "$target" ] && { drop=1; break; }
      done
      [ "$drop" = 0 ] && next+=("$entry")
    done
  fi
  if [ ${#next[@]} -eq 0 ]; then
    rm -f "$state_file" && [ ! -e "$state_file" ] && [ ! -L "$state_file" ]
  else
    mkdir -p "$STATE" || return 1
    tmp=$(mktemp "$STATE/.flatpak-overrides.XXXXXXXX") || return 1
    if printf '%s\n' "${next[@]}" >"$tmp" && mv -fT "$tmp" "$state_file"; then
      return 0
    fi
    rm -f "$tmp" 2>/dev/null || true
    return 1
  fi
}

ensure_flatpak_overrides() {
  [ -n "${FLATPAK:-}" ] || return 0
  local global=$DATA/flatpak/overrides/global state_file=$STATE/flatpak-overrides
  local -a missing=() args=() owned=() removed_actual=()
  local entry rc=0 res='' status='' existed=0 missing_out='' fp_lock_fd='' ret=0
  if [ "$DRY" = 0 ] && command -v flock >/dev/null 2>&1; then
    mkdir -p "$STATE" || { note "warning: could not prepare $STATE; Flatpak overrides were not updated"; return 1; }
    if exec {fp_lock_fd}>"$STATE/flatpak-overrides.lock"; then
      if ! flock -x "$fp_lock_fd"; then
        exec {fp_lock_fd}>&-
        note "warning: could not lock $STATE/flatpak-overrides.lock; Flatpak overrides were not updated"
        return 1
      fi
    else
      note "warning: could not open $STATE/flatpak-overrides.lock; Flatpak overrides were not updated"
      return 1
    fi
  fi
  while true; do
    if [ "$FLATPAK" = enable ]; then
      if ! command -v flatpak >/dev/null 2>&1; then
        note "Flatpak is not installed; skipping Flatpak overrides"
        break
      fi
      rc=0
      missing_out=$(flatpak_missing_overrides "$global" "${FLATPAK_FILESYSTEMS[@]}") || rc=$?
      if [ "$rc" != 0 ]; then
        note "warning: could not read $global (exit $rc); Flatpak overrides were not updated"
        ret=1
        break
      fi
      if [ -n "$missing_out" ]; then
        mapfile -t missing <<<"$missing_out"
      fi
      if [ ${#missing[@]} -eq 0 ]; then
        note "Flatpak overrides: $global (unchanged)"
        break
      fi
      for entry in "${missing[@]}"; do
        note "Flatpak override: --filesystem=$entry"
        args+=("--filesystem=$entry")
      done
      CHANGES=$((CHANGES + 1))
      [ "$DRY" = 1 ] && break
      if [ -L "$state_file" ] || { [ -e "$state_file" ] && [ ! -f "$state_file" ]; }; then
        note "warning: $state_file is not a regular file; refusing to leave Flatpak grants untracked"
        ret=1
        break
      fi
      if [ -f "$global" ]; then
        existed=1
        if [ -n "${BACKUP:-}" ] && ! cp -a "$global" "$BACKUP/flatpak-global.before"; then
          rm -f "$BACKUP/flatpak-global.before" 2>/dev/null || true
          note "warning: could not snapshot $global before update; Flatpak overrides were not updated"
          ret=1
          break
        fi
      fi
      if ! XDG_DATA_HOME="$DATA" flatpak override --user "${args[@]}"; then
        [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/flatpak-global.before" 2>/dev/null || true
        note "warning: flatpak override --user failed; Flatpak overrides were not updated"
        ret=1
        break
      fi
      if ! flatpak_state_update add "${missing[@]}"; then
        note "warning: failed to record Flatpak ownership in $state_file; rolling back newly added grants"
        flatpak_remove_entries "$global" 0 "${missing[@]}" >/dev/null 2>&1 ||
          note "warning: rollback of newly added Flatpak grants in $global also failed"
        [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/flatpak-global.before" 2>/dev/null || true
        ret=1
        break
      fi
      if [ -n "${BACKUP:-}" ]; then
        {
          printf 'action=enable\n'
          printf 'existed=%s\n' "$existed"
          for entry in "${missing[@]}"; do
            printf 'added=%s\n' "$entry"
          done
        } >"$BACKUP/flatpak-overrides"
        [ ! -f "$global" ] || cp -a "$global" "$BACKUP/flatpak-global.after"
      fi
    elif [ "$FLATPAK" = disable ]; then
      if [ -L "$state_file" ] || { [ -e "$state_file" ] && [ ! -f "$state_file" ]; }; then
        note "warning: $state_file is not a regular file; Flatpak overrides were not updated"
        ret=1
        break
      fi
      if [ ! -f "$state_file" ]; then
        note "Flatpak overrides: none recorded by Plasma Fusion (unchanged)"
        break
      fi
      if ! mapfile -t owned <"$state_file"; then
        note "warning: could not read $state_file; Flatpak overrides were not updated"
        ret=1
        break
      fi
      if [ ${#owned[@]} -eq 0 ]; then
        if [ "$DRY" = 0 ] && ! rm -f "$state_file"; then
          note "warning: could not clear empty $state_file"
          ret=1
          break
        fi
        note "Flatpak overrides: none recorded by Plasma Fusion (unchanged)"
        break
      fi
      if [ "$DRY" = 1 ]; then
        rc=0
        res=$(flatpak_remove_entries "$global" 1 "${owned[@]}") || rc=$?
        if [ "$rc" = 0 ]; then
          status=${res%%$'\n'*}
          removed_actual=()
          if [[ $res == *$'\n'* ]]; then
            mapfile -t removed_actual <<<"${res#*$'\n'}"
          fi
          note "Flatpak overrides: would remove ${#removed_actual[@]} Plasma Fusion entry/entries from $global ($status)"
          CHANGES=$((CHANGES + 1))
        elif [ "$rc" = 2 ]; then
          note "Flatpak overrides: $global has no remaining Plasma Fusion entries (would clear state)"
        else
          note "warning: could not read $global (exit $rc); Flatpak ownership state retained"
          ret=1
        fi
        break
      fi
      if [ -f "$global" ]; then
        existed=1
        if [ -n "${BACKUP:-}" ] && ! cp -a "$global" "$BACKUP/flatpak-global.before"; then
          rm -f "$BACKUP/flatpak-global.before" 2>/dev/null || true
          note "warning: could not snapshot $global before removal; Flatpak ownership state retained"
          ret=1
          break
        fi
      fi
      rc=0
      res=$(flatpak_remove_entries "$global" 0 "${owned[@]}") || rc=$?
      if [ "$rc" = 0 ]; then
        status=${res%%$'\n'*}
        removed_actual=()
        if [[ $res == *$'\n'* ]]; then
          mapfile -t removed_actual <<<"${res#*$'\n'}"
        fi
        CHANGES=$((CHANGES + 1))
        note "Flatpak overrides: removed ${#removed_actual[@]} Plasma Fusion entry/entries from $global ($status)"
        if [ "$status" = removed-file ]; then
          rmdir --ignore-fail-on-non-empty "$DATA/flatpak/overrides" "$DATA/flatpak" 2>/dev/null || true
        fi
        if [ -n "${BACKUP:-}" ]; then
          {
            printf 'action=disable\n'
            printf 'existed=%s\n' "$existed"
            [ -f "$global" ] || printf 'after_absent=1\n'
            for entry in "${removed_actual[@]}"; do
              printf 'removed=%s\n' "$entry"
            done
          } >"$BACKUP/flatpak-overrides"
          [ ! -f "$global" ] || cp -a "$global" "$BACKUP/flatpak-global.after"
        fi
        if ! flatpak_state_update remove "${owned[@]}"; then
          note "warning: removed Flatpak grants from $global, but failed to update $state_file"
          ret=1
          break
        fi
      elif [ "$rc" = 2 ]; then
        if ! flatpak_state_update remove "${owned[@]}"; then
          note "warning: could not clear $state_file"
          ret=1
          break
        fi
        note "Flatpak overrides: none remaining in $global (cleared state)"
      else
        [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/flatpak-global.before"
        note "warning: failed to update $global (exit $rc); Flatpak ownership state retained so --no-flatpak can be retried"
        ret=1
      fi
    fi
    break
  done
  if [ -n "$fp_lock_fd" ]; then
    exec {fp_lock_fd}>&-
  fi
  return "$ret"
}

if [ -n "$FLATPAK" ]; then
  say "Flatpak overrides"
  ensure_flatpak_overrides || STEP_FAILED=1
fi

# ---------- 7d3. Quick Look in Dolphin ----------

say "Quick Look"
ensure_quicklook_space

# ---------- 7e. pen (--pen) ----------

if [ "$PEN" = 1 ]; then
  say "Pen"
  if pen_tool=$(pen_defaults_tool); then
    pen_args=(--no-install)
    [ "$DRY" = 1 ] && pen_args+=(--dry-run)
    if pen_out=$(bash "$pen_tool" "${pen_args[@]}" 2>&1); then
      printf '%s\n' "$pen_out" | sed 's/^/  /'
      pen_backup=$(printf '%s\n' "$pen_out" | sed -n 's/^backup: //p' | tail -n 1)
      [ "$DRY" = 1 ] || [ -z "$pen_backup" ] || printf '%s\n' "$pen_backup" >"$BACKUP/pen-backup"
      printf '%s\n' "$pen_out" | grep -q -- '->' && CHANGES=$((CHANGES + 1))
    else
      printf '%s\n' "$pen_out" | sed 's/^/  /'
      note "warning: pen-defaults.sh failed; the pen settings are as it left them"
    fi
    command -v xournalpp >/dev/null || note "note: Xournal++ is not installed (the notes and whiteboard tiles need it): sudo dnf install xournalpp"
  else
    note "note: tools/pen/pen-defaults.sh is missing; pen defaults not set"
  fi
  if has_name org.kde.plasmashell; then
    ensure_widget_shortcut "$PEN_WIDGET" "$PEN_SHORTCUT" "$PEN_SHORTCUT_TEXT" "pen menu" "" free
  fi
  if [ "$PEN_GARAGE" = 1 ]; then
    install_user_service plasma-fusion-pen-garage.service pen
    [ -f "$CONFIG/systemd/user/plasma-fusion-pen-garage.service" ] || [ "$DRY" = 1 ] ||
      note "note: the garage service is not installed; the pen menu does not mention the garage"
    if [ -f "$CONFIG/systemd/user/plasma-fusion-pen-garage.service" ] || [ "$DRY" = 1 ]; then
      set_key plasmafusionrc Pen GarageService true
    fi
  fi
fi

# ---------- 7f. screens (--screens) ----------

# Whether ensure-topbars.js (what it printed, $1) made or completed a top bar or made a dock: new
# widgets, which get the power tier's keys only when the power service applies its tier again.
layout_made_widgets() {
  local bars='added ([0-9]+), completed ([0-9]+)' docks='docks: screens [0-9]+, added ([0-9]+)'
  if [[ $1 =~ $bars ]] && [ $((BASH_REMATCH[1] + BASH_REMATCH[2])) -gt 0 ]; then
    return 0
  fi
  [[ $1 =~ $docks ]] && [ "${BASH_REMATCH[1]}" -gt 0 ]
}

if [ "$SCREENS" = 1 ]; then
  say "Screens"
  if topbars_js=$(package_dir plasma/look-and-feel "$LNF")/contents/layouts/ensure-topbars.js && [ -f "$topbars_js" ]; then
    if ! has_name org.kde.plasmashell; then
      note "note: plasmashell is not running; top bars on other screens not checked"
    elif [ "$DRY" = 1 ]; then
      note "would run $topbars_js in plasmashell (a top bar on every screen, and docks when chosen)"
    else
      note "run $topbars_js in plasmashell"
      CHANGES=$((CHANGES + 1))
      topbars_out=$(plasmashell_eval "$(cat "$topbars_js")") || note "warning: ensure-topbars.js failed"
      [ -z "${topbars_out:-}" ] || note "$topbars_out"
      # The power service sets its tier's keys on new widgets only when it applies the tier again.
      if layout_made_widgets "${topbars_out:-}" && session_manager; then
        systemctl --user try-reload-or-restart plasma-fusion-powerfx.service 2>/dev/null || true
      fi
    fi
  else
    note "note: ensure-topbars.js is not installed (Global Theme $LNF); top bars on other screens not checked"
  fi
fi

# ---------- 8. login check ----------

is_packaged_cli() {
  [ -n "${PF_CLI_NAME:-}" ] && return 0
  case ${HERE:-} in /usr/* | /run/current-system/sw/*) return 0 ;; esac
  return 1
}
gate_tool_command() {
  if is_packaged_cli; then
    printf '%s\n' "plasma-fusion update"
  else
    printf '%s/fusion-config.sh\n' "$HERE"
  fi
}
restore_command() { # BACKUP
  if is_packaged_cli; then
    printf 'plasma-fusion restore %s\n' "$1"
  else
    printf '%s/fusion-restore.sh %s\n' "$(dirname "$0")" "$1"
  fi
}

# tools/device/gate/plasma-fusion-gate.sh runs at every login from an env stub (startplasma sources
# ~/.config/plasma-workspace/env/*.sh before KWin starts). It falls back to Plasma's own lock screen
# and the Aurorae title bars after a Plasma update until this script records the new versions, and
# switches the Fusion-only parts off while another Global Theme is chosen. See docs/parts/gate.md.
GATE_SRC=$HERE/gate/plasma-fusion-gate.sh
# The Plasma series this Plasma Fusion version was tested with: next to the tools in a package,
# packaging/ in a checkout. deploy records no other series as tested.
GATE_TESTED=
for f in "$HERE/../../tested-plasma.txt" "$HERE/../../packaging/tested-plasma.txt"; do
  [ -f "$f" ] && { GATE_TESTED=$(cd "$(dirname "$f")" && pwd)/tested-plasma.txt; break; }
done
# This Plasma Fusion version (a package's version file, a checkout's VERSION): recorded per user,
# so that the login check can say when a package update has settings to apply.
PF_VERSION=
for f in "$HERE/../../version" "$HERE/../../VERSION"; do
  [ -f "$f" ] && { PF_VERSION=$(tr -d '[:space:]' <"$f"); break; }
done
GATE_ENGINE=$DATA/plasma-fusion/gate/plasma-fusion-gate.sh
sh_quote() { local q="'\\''"; printf "'%s'" "${1//\'/$q}"; }
# bash for the stub and the unit: /bin/bash, or through /usr/bin/env where there is none (NixOS).
gate_bash() { if [ -x /bin/bash ]; then echo /bin/bash; else echo "/usr/bin/env bash"; fi; }
gate_stub() {
  cat <<EOF
# Plasma Fusion login check. Installed by tools/device/fusion-config.sh, removed by
# tools/device/fusion-restore.sh (docs/parts/gate.md in the Plasma Fusion sources).
# startplasma sources every *.sh here in one /bin/sh and waits for it before KWin and plasmashell
# start: the check runs as its own process with a time limit, its output and exit status are
# dropped, and this file sets no variable or shell option and never exits.
[ -r $(sh_quote "$GATE_ENGINE") ] &&
  timeout -k 1 4 $(gate_bash) $(sh_quote "$GATE_ENGINE") login </dev/null >/dev/null 2>&1 || :
# The on-screen keyboard's terminal keys follow plasma-keyboard updates (docs/parts/keyboard.md); the
# tool runs only when a package database (rpm, pacman, dpkg, the Nix profiles) changed since its
# record (a few ms otherwise).
[ -x $(sh_quote "$KEYS_TOOL") ] &&
  { [ ! -e $(sh_quote "$STATE/keyboard-keys") ] ||
    [ /usr/lib/sysimage/rpm/rpmdb.sqlite -nt $(sh_quote "$STATE/keyboard-keys") ] ||
    [ /var/lib/rpm/rpmdb.sqlite -nt $(sh_quote "$STATE/keyboard-keys") ] ||
    [ /var/lib/pacman/local -nt $(sh_quote "$STATE/keyboard-keys") ] ||
    [ /var/lib/dpkg/status -nt $(sh_quote "$STATE/keyboard-keys") ] ||
    [ /nix/var/nix/profiles -nt $(sh_quote "$STATE/keyboard-keys") ]; } &&
  timeout -k 1 3 $(sh_quote "$KEYS_TOOL") refresh </dev/null >/dev/null 2>&1 || :
EOF
}
gate_unit() {
  cat <<EOF
# Plasma Fusion login check: shows the notification the check queued at login, once the desktop
# is up (ordered like systemd's own XDG autostart units). Installed by tools/device/fusion-config.sh,
# removed by tools/device/fusion-restore.sh.
[Unit]
Description=Plasma Fusion login check notification
After=graphical-session.target plasma-workspace.target
PartOf=graphical-session.target
ConditionPathExists=${STATE//%/%%}/gate/notify

[Service]
Type=exec
ExecStart=$(gate_bash) "${GATE_ENGINE//%/%%}" notify
Slice=app.slice
TimeoutStopSec=5s
NoNewPrivileges=yes
MemoryMax=64M

[Install]
WantedBy=xdg-desktop-autostart.target
EOF
}

navigation_held() {
  local status=0
  [ -e "$STATE/gate/off" ] || return 1
  grep -q '^navigation[[:space:]]' "$STATE/gate/off" || status=$?
  [ "$status" != 1 ] # An unreadable record cannot rule out a hold.
}

# A replacement compositor can take org.kde.KWin between the version check and the load.
kwin_owner() {
  bus_json call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus \
    GetNameOwner s org.kde.KWin 2>/dev/null |
    python3 -c '
import json, re, sys
reply = json.load(sys.stdin)
if reply["type"] != "s" or not isinstance(reply["data"], list):
    sys.exit(1)
owner, = reply["data"]
if len(owner) > 255 or not re.fullmatch(r":[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+", owner):
    sys.exit(1)
print(owner)
' 2>/dev/null
}

# After a package update the executable on disk can be newer than this session's KWin.
running_kwin_matches() {
  bus_json call "$1" /KWin org.kde.KWin supportInformation 2>/dev/null |
    python3 -c '
import json, sys
reply = json.load(sys.stdin)
if reply["type"] != "s" or not isinstance(reply["data"], list):
    sys.exit(1)
info, = reply["data"]
versions = [line for line in info.splitlines() if line.startswith("KWin version:")]
sys.exit(0 if versions == ["KWin version: " + sys.argv[1]] else 1)
' "$2" 2>/dev/null
}

# KWin opens kwinrc with FullConfig. Separate reads can miss an immutable global policy.
read_navigation() {
  kreadconfig6 --file kwinrc --include-globals --group Plugins \
    --key plasmafusion_navigationEnabled "$@"
}

apply_navigation() {
  local version owner result
  if navigation_held; then
    note "tablet navigation: skipping the effect while the login check holds it off"
    return 0
  fi
  if ! version=$(bash "$GATE_ENGINE" navigation-version) ||
    ! [[ $version =~ ^[0-9]+(\.[0-9]+){2,3}$ ]]; then
    note "tablet navigation: no verified build for the installed KWin; skipping the effect"
    return 0
  fi
  # Deploy alone restores a held key. If the user removed it, do not treat it as a new install.
  if [ "$NAV_WAS_HELD" = 0 ]; then
    if ! managed_key kwinrc Plugins plasmafusion_navigationEnabled true true; then
      note "warning: could not read or set the tablet navigation preference; skipping the effect"
      return 0
    fi
  fi
  # Use KConfig's boolean conversion, including for a restored non-literal true value.
  read_navigation --type bool --default false || return 0
  if ! owner=$(kwin_owner) || ! running_kwin_matches "$owner" "$version"; then
    note "tablet navigation: cannot confirm KWin $version in this session; waiting for next login"
    return 0
  fi
  # KWin also returns false for an already loaded effect. Never retry against a new owner.
  if ! result=$(bus call "$owner" /Effects org.kde.kwin.Effects loadEffect s \
      plasmafusion_navigation 2>/dev/null) ||
    [[ $result != "b true" && $result != "b false" ]]; then
    note "tablet navigation: no valid reply to the load request; waiting for next login"
  fi
}

say "Login check"
if [ ! -f "$GATE_SRC" ]; then
  note "note: $GATE_SRC is missing; the login check is not installed"
else
  unit_changed=0
  if [ -f "$GATE_ENGINE" ] && cmp -s "$GATE_SRC" "$GATE_ENGINE"; then
    note "$GATE_ENGINE (unchanged)"
  else
    note "install $GATE_ENGINE"
    CHANGES=$((CHANGES + 1))
    if [ "$DRY" = 0 ]; then
      # An older engine can restore an incompatible effect during deploy itself.
      mkdir -p "${GATE_ENGINE%/*}" || die "cannot create the login check directory"
      gate_tmp=$(mktemp "$GATE_ENGINE.XXXXXXXX") || die "cannot stage $GATE_ENGINE"
      if ! cp "$GATE_SRC" "$gate_tmp" || ! chmod 0755 "$gate_tmp" ||
        ! mv -fT "$gate_tmp" "$GATE_ENGINE"; then
        rm -f "$gate_tmp"
        die "cannot install $GATE_ENGINE"
      fi
    fi
  fi
  # Deploy can restore navigation, so the next login must already have its check.
  gate_stub_text=$(gate_stub) || die "cannot generate $CONFIG/$GATE_STUB_REL"
  install_text "$CONFIG/$GATE_STUB_REL" "$gate_stub_text" || [ "$?" = 1 ] ||
    die "cannot install $CONFIG/$GATE_STUB_REL"
  install_text "$CONFIG/$GATE_UNIT_REL" "$(gate_unit)" && unit_changed=1
  if [ -L "$CONFIG/$GATE_WANTS_REL" ] && [ "$(readlink "$CONFIG/$GATE_WANTS_REL")" = "../$GATE_UNIT_NAME" ]; then
    note "$CONFIG/$GATE_WANTS_REL (unchanged)"
  else
    note "enable $GATE_UNIT_NAME ($CONFIG/$GATE_WANTS_REL)"
    CHANGES=$((CHANGES + 1))
    unit_changed=1
    if [ "$DRY" = 0 ]; then
      mkdir -p "$(dirname "$CONFIG/$GATE_WANTS_REL")"
      ln -sfn "../$GATE_UNIT_NAME" "$CONFIG/$GATE_WANTS_REL"
    fi
  fi
  if [ "$unit_changed" = 1 ] && [ "$DRY" = 0 ]; then
    systemctl --user daemon-reload 2>/dev/null ||
      note "note: systemctl --user daemon-reload failed; the unit is read at the next login"
  fi
  # This run is the test of the installed Plasma: record it, and turn back on what a login switched
  # off (the compiled decoration; the lock screen came back in section 6).
  NAV_WAS_HELD=0
  if [ "$NAV_EFFECT" = 1 ] && navigation_held; then NAV_WAS_HELD=1; fi
  gate_tool=$(gate_tool_command)
  if [ "$DRY" = 1 ]; then
    PF_GATE_TOOL=$gate_tool PF_GATE_TESTED=$GATE_TESTED bash "$GATE_SRC" deploy --dry-run || note "warning: the login check could not read the installed versions"
  else
    if [ "${DEFER_DECO_HOLD:-0}" = 1 ]; then
      # Expose org.plasmafusion.decoration right before gate deploy so deploy sees it, records
      # the hold in gate/off, and writes the real fallback before KWin reconfigures below
      # (kwriteconfig6 --delete would write [$d] and hide kdedefaults).
      kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key library org.plasmafusion.decoration
      kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key theme ""
    fi
    if PF_GATE_TOOL=$gate_tool PF_GATE_TESTED=$GATE_TESTED bash "$GATE_ENGINE" deploy; then
      bus call org.kde.KWin /KWin org.kde.KWin reconfigure >/dev/null 2>&1 || true
      if [ "$NAV_EFFECT" = 1 ]; then apply_navigation; fi
    else
      if [ "${DEFER_DECO_HOLD:-0}" = 1 ]; then
        read_key kwinrc org.kde.kdecoration2 library
        if [ "$REPLY" = org.plasmafusion.decoration ]; then
          kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key library "${DECO_FALLBACK_LIB:-org.kde.breeze}"
          kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key theme "${DECO_FALLBACK_THEME:-Breeze}"
        fi
      fi
      note "warning: setup could not complete the login check"
    fi
  fi
fi

# ---------- 8b. Opt-in Plasma 6.8 Style::Shadow rules (--shadow-csd / --no-shadow-csd) ----------

# Strictly opt-in KWin 6.8 "Only shadow" rules (decorationpolicy=shadow) for Chromium-family
# browsers and Steam. Runs after the login check so org.plasmafusion.decoration is finalized before
# capability validation; plain setup/update never modifies kwinrulesrc.
shadow_csd_kwin_version() {
  local out
  command -v kwin_wayland >/dev/null 2>&1 || return 1
  out=$(kwin_wayland --version 2>/dev/null || true)
  if [[ $out =~ ([0-9]+\.[0-9]+\.[0-9]+) ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
    return 0
  fi
  return 1
}

shadow_csd_version_ok() { # VERSION
  local v=${1:-} maj min patch
  [[ $v =~ ^([0-9]+)\.([0-9]+)\.([0-9]+) ]] || return 1
  maj=$((10#${BASH_REMATCH[1]}))
  min=$((10#${BASH_REMATCH[2]}))
  patch=$((10#${BASH_REMATCH[3]}))
  [ "$maj" -gt 6 ] || { [ "$maj" -eq 6 ] && [ "$min" -gt 7 ]; } ||
    { [ "$maj" -eq 6 ] && [ "$min" -eq 7 ] && [ "$patch" -ge 90 ]; }
}

shadow_csd_plugin_path() {
  local d
  local -a dirs=() sys=()
  IFS=: read -r -a dirs <<<"${QT_PLUGIN_PATH:-}" || true
  IFS=: read -r -a sys <<<"${PF_DECO_SYSTEM_PLUGINS-/usr/lib64/qt6/plugins:/usr/lib/qt6/plugins:/usr/lib/x86_64-linux-gnu/qt6/plugins:/usr/lib/aarch64-linux-gnu/qt6/plugins:/run/current-system/sw/lib/qt-6/plugins}" || true
  for d in "${dirs[@]}" "${sys[@]}"; do
    [ -n "$d" ] && [ -f "$d/org.kde.kdecoration3/org.plasmafusion.decoration.so" ] && {
      printf '%s\n' "$d/org.kde.kdecoration3/org.plasmafusion.decoration.so"
      return 0
    }
  done
  return 1
}

shadow_csd_plugin_has_shadow() { # PLUGIN_SO
  python3 - "$1" <<'PY'
import json
import shutil
import struct
import subprocess
import sys

so_path = sys.argv[1]


def has_shadow_style(meta):
    if not isinstance(meta, dict):
        return False
    deco = meta.get("org.kde.kdecoration3")
    if not isinstance(deco, dict):
        return False
    styles = deco.get("styles")
    return isinstance(styles, list) and "shadow" in styles


qpi = shutil.which("qtplugininfo6") or shutil.which("qtplugininfo")
if qpi:
    try:
        proc = subprocess.run([qpi, "--full-json", so_path], capture_output=True, text=True, timeout=5, check=False)
    except (OSError, subprocess.TimeoutExpired):
        sys.exit(1)
    if proc.returncode != 0:
        sys.exit(1)
    try:
        parsed = json.loads(proc.stdout)
    except ValueError:
        sys.exit(1)
    sys.exit(0 if has_shadow_style(parsed.get("MetaData")) else 1)


def decode_cbor(buf, pos):
    if pos >= len(buf):
        raise ValueError("eof")
    b = buf[pos]
    pos += 1
    major = b >> 5
    ai = b & 0x1F

    def read_arg(a, p):
        if a < 24:
            return a, p
        if a == 24:
            return buf[p], p + 1
        if a == 25:
            return struct.unpack_from(">H", buf, p)[0], p + 2
        if a == 26:
            return struct.unpack_from(">I", buf, p)[0], p + 4
        if a == 27:
            return struct.unpack_from(">Q", buf, p)[0], p + 8
        raise ValueError("bad ai")

    if major == 0:
        return read_arg(ai, pos)
    if major == 1:
        v, pos = read_arg(ai, pos)
        return -1 - v, pos
    if major == 2:
        if ai == 31:
            parts = []
            while buf[pos] != 0xFF:
                c, pos = decode_cbor(buf, pos)
                parts.append(c)
            return b"".join(parts), pos + 1
        n, pos = read_arg(ai, pos)
        return buf[pos : pos + n], pos + n
    if major == 3:
        if ai == 31:
            parts = []
            while buf[pos] != 0xFF:
                c, pos = decode_cbor(buf, pos)
                parts.append(c)
            return "".join(parts), pos + 1
        n, pos = read_arg(ai, pos)
        return buf[pos : pos + n].decode("utf-8", errors="replace"), pos + n
    if major == 4:
        out = []
        if ai == 31:
            while buf[pos] != 0xFF:
                item, pos = decode_cbor(buf, pos)
                out.append(item)
            return out, pos + 1
        n, pos = read_arg(ai, pos)
        for _ in range(n):
            item, pos = decode_cbor(buf, pos)
            out.append(item)
        return out, pos
    if major == 5:
        out = {}
        if ai == 31:
            while buf[pos] != 0xFF:
                k, pos = decode_cbor(buf, pos)
                v, pos = decode_cbor(buf, pos)
                out[k] = v
            return out, pos + 1
        n, pos = read_arg(ai, pos)
        for _ in range(n):
            k, pos = decode_cbor(buf, pos)
            v, pos = decode_cbor(buf, pos)
            out[k] = v
        return out, pos
    if major == 6:
        _, pos = read_arg(ai, pos)
        return decode_cbor(buf, pos)
    if major == 7:
        if ai == 20:
            return False, pos
        if ai == 21:
            return True, pos
        if ai in (22, 23):
            return None, pos
        if ai == 24:
            return buf[pos], pos + 1
        if ai == 25:
            return struct.unpack_from(">e", buf, pos)[0], pos + 2
        if ai == 26:
            return struct.unpack_from(">f", buf, pos)[0], pos + 4
        if ai == 27:
            return struct.unpack_from(">d", buf, pos)[0], pos + 8
        return None, pos
    raise ValueError("bad major")


try:
    with open(so_path, "rb") as fh:
        data = fh.read(16 * 1024 * 1024)
except OSError:
    sys.exit(1)

candidates = []
marker = b"qt-project!\x00"
start = 0
while True:
    idx = data.find(marker, start)
    if idx < 0:
        break
    start = idx + 1
    if idx >= 12:
        for endian in ("<", ">"):
            namesz, descsz, ntype = struct.unpack_from(endian + "III", data, idx - 12)
            if namesz == 12 and ntype == 0x74510001 and descsz >= 6:
                desc = data[idx + 12 : idx + 12 + descsz]
                if len(desc) == descsz and desc[0] == 1:
                    candidates.append(desc[4:])

legacy = b"QTMETADATA !"
start = 0
while True:
    idx = data.find(legacy, start)
    if idx < 0:
        break
    start = idx + 1
    if idx + 16 < len(data):
        candidates.append(data[idx + 16 :])

for payload in candidates:
    try:
        root, _ = decode_cbor(payload, 0)
    except Exception:
        continue
    if isinstance(root, dict) and has_shadow_style(root.get(4)):
        sys.exit(0)
sys.exit(1)
PY
}

shadow_csd_capability_check() {
  local kver='' plugin=''
  SHADOW_CSD_REFUSE_WHY=''
  kver=$(shadow_csd_kwin_version) || kver=''
  if [ -z "$kver" ]; then
    SHADOW_CSD_REFUSE_WHY="KWin version could not be determined (needs Plasma 6.8 / KWin >= 6.7.90)"
    return 1
  fi
  if ! shadow_csd_version_ok "$kver"; then
    SHADOW_CSD_REFUSE_WHY="installed KWin is $kver (needs Plasma 6.8 / KWin >= 6.7.90)"
    return 1
  fi
  if decoration_held; then
    SHADOW_CSD_REFUSE_WHY="org.plasmafusion.decoration is currently held off by the login check"
    return 1
  fi
  read_key kwinrc org.kde.kdecoration2 library
  if [ "$REPLY" != org.plasmafusion.decoration ]; then
    SHADOW_CSD_REFUSE_WHY="org.plasmafusion.decoration is not active (current library: $(show "$REPLY"))"
    return 1
  fi
  read_key kwinrc org.kde.kdecoration2 NoPlugin
  case ${REPLY,,} in
    true | yes | on | 1)
      SHADOW_CSD_REFUSE_WHY="org.plasmafusion.decoration is disabled by [org.kde.kdecoration2] NoPlugin=$REPLY"
      return 1
      ;;
  esac
  if ! plugin=$(shadow_csd_plugin_path); then
    SHADOW_CSD_REFUSE_WHY="org.plasmafusion.decoration.so is not installed"
    return 1
  fi
  if ! shadow_csd_plugin_has_shadow "$plugin"; then
    SHADOW_CSD_REFUSE_WHY="org.plasmafusion.decoration lacks Style::Shadow (\"shadow\") metadata"
    return 1
  fi
  return 0
}

# Write/update the two managed KWin 6.8 Style::Shadow rules in kwinrulesrc while preserving all
# user rules ahead of ours. NEVER writes [General] count= and NEVER creates [General] rules= when
# absent; if a legacy non-empty rules= already exists, appends our UUIDs at the end of both Order=
# and rules=. Exits 0 on change (prints "created" or "updated"), 2 when unchanged, 1 on error.
shadow_csd_apply_rules() { # FILE DRY
  python3 - "$1" "$2" <<'PY'
import os
import sys
import tempfile

path = sys.argv[1]
dry = sys.argv[2] == "1"

RULES = [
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
]
MANAGED_IDS = [u for u, _ in RULES]
MANAGED_SET = set(MANAGED_IDS)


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


def split_csv(val):
    return [t.strip() for t in val.strip().split(",") if t.strip()]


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
    lines = orig_text.splitlines(keepends=True)
else:
    orig_text = ""
    lines = []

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

existing_order = []
has_existing_order = False
existing_rules = []
local_order_deleted = False
existing_managed = set()
other_groups = []
for header, body in sections:
    if header is None:
        continue
    name = section_name(header)
    if name == "General":
        for line in body:
            s = line.strip()
            if s.startswith("#") or not s:
                continue
            key = line.split("=", 1)[0].strip() if "=" in line else s
            if key.startswith("Order[$") and key.endswith("]") and "d" in key[7:-1]:
                local_order_deleted = True
                has_existing_order = False
                existing_order = []
                continue
            if "=" not in line:
                continue
            _, val = line.split("=", 1)
            if key == "Order":
                has_existing_order = True
                local_order_deleted = False
                existing_order.extend(split_csv(val))
            elif key == "rules":
                existing_rules.extend(split_csv(val))
    elif name in MANAGED_SET:
        existing_managed.add(name)
    elif name and not name.startswith("$") and name not in other_groups:
        other_groups.append(name)


def read_inherited_order():
    if local_order_deleted:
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
                if cur_sec and cur_sec != "General" and not cur_sec.startswith("$") and cur_sec not in MANAGED_SET and cur_sec not in fallback_groups:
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


base_order = []
if has_existing_order:
    seed = list(existing_order)
elif existing_rules:
    seed = list(existing_rules)
else:
    inh_explicit, inherited = read_inherited_order()
    seed = inherited if inh_explicit else (inherited + [g for g in other_groups if g not in inherited])
for tok in seed:
    if tok not in MANAGED_SET and tok not in base_order:
        base_order.append(tok)
new_order = base_order + MANAGED_IDS

new_legacy_rules = None
if existing_rules:
    base_rules = []
    for tok in existing_rules:
        if tok not in MANAGED_SET and tok not in base_rules:
            base_rules.append(tok)
    new_legacy_rules = base_rules + MANAGED_IDS

kept_sections = []
general_index = None
for header, body in sections:
    if header is None:
        if body:
            kept_sections.append((header, body))
        continue
    name = section_name(header)
    if name in MANAGED_SET:
        continue
    if name == "General":
        new_body = []
        wrote_order = False
        wrote_rules = False
        for line in body:
            s = line.strip()
            if not s.startswith("#") and "=" in line:
                key, _ = line.split("=", 1)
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
            new_body.append(line)
        if not wrote_order:
            # Insert Order= before trailing blank lines inside [General]
            trail = []
            while new_body and not new_body[-1].strip():
                trail.append(new_body.pop())
            if new_body and not new_body[-1].endswith("\n"):
                new_body[-1] += "\n"
            elif not new_body and not header.endswith("\n"):
                header += "\n"
            new_body.append("Order=" + ",".join(new_order) + "\n")
            new_body.extend(reversed(trail))
        if general_index is None:
            general_index = len(kept_sections)
        kept_sections.append((header, new_body))
    else:
        kept_sections.append((header, body))

managed_blocks = [(f"[{uuid}]\n", list(body)) for uuid, body in RULES]
if general_index is not None:
    final_sections = kept_sections[:general_index] + managed_blocks + kept_sections[general_index:]
else:
    final_sections = kept_sections + managed_blocks + [("[General]\n", ["Order=" + ",".join(new_order) + "\n"])]

out_lines = []
for idx, (header, body) in enumerate(final_sections):
    if idx > 0 and header is not None:
        if out_lines and not out_lines[-1].endswith("\n"):
            out_lines[-1] += "\n"
        if out_lines and out_lines[-1].strip():
            out_lines.append("\n")
    if header is not None:
        out_lines.append(header)
    out_lines.extend(body)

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
for uid in MANAGED_IDS:
    if uid in existing_managed:
        print(f"modified={uid}")
    else:
        print(f"added={uid}")
sys.exit(0)
PY
}

# Surgically remove specified managed UUIDs from kwinrulesrc while preserving all user rules.
# Prints "removed-file" or "updated" on line 1 followed by the UUIDs actually removed.
# Exits 0 on change, 2 when unchanged/absent, 1 on error.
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

shadow_csd_state_update() { # add|remove UUID...
  local op=$1 state_file=$STATE/shadow-csd-rules entry tmp
  shift
  local -a cur=() next=()
  if [ -L "$state_file" ] || { [ -e "$state_file" ] && [ ! -f "$state_file" ]; }; then
    return 1
  fi
  if [ -f "$state_file" ]; then
    mapfile -t cur <"$state_file" || return 1
  fi
  if [ "$op" = add ]; then
    for entry in "${cur[@]}" "$@"; do
      [ -n "$entry" ] || continue
      case " ${next[*]} " in *" $entry "*) ;; *) next+=("$entry") ;; esac
    done
  else
    local drop target
    for entry in "${cur[@]}"; do
      [ -n "$entry" ] || continue
      drop=0
      for target in "$@"; do
        [ "$entry" = "$target" ] && { drop=1; break; }
      done
      [ "$drop" = 0 ] && next+=("$entry")
    done
  fi
  if [ ${#next[@]} -eq 0 ]; then
    rm -f "$state_file" && [ ! -e "$state_file" ] && [ ! -L "$state_file" ]
  else
    mkdir -p "$STATE" || return 1
    tmp=$(mktemp "$STATE/.shadow-csd-rules.XXXXXXXX") || return 1
    if printf '%s\n' "${next[@]}" >"$tmp" && mv -fT "$tmp" "$state_file"; then
      return 0
    fi
    rm -f "$tmp" 2>/dev/null || true
    return 1
  fi
}

ensure_shadow_csd_rules() {
  [ -n "${SHADOW_CSD:-}" ] || return 0
  local kwinrules=$CONFIG/kwinrulesrc state_file=$STATE/shadow-csd-rules
  local -a targets=() owned=() removed_actual=() added_actual=() modified_actual=() apply_lines=()
  local entry rc=0 res='' status='' existed=0 lock_fd='' ret=0 rules_changed=0 snap_ok=1
  local rb_rules='' rb_state='' state_existed=0
  if [ "${SHADOW_CSD:-}" = enable ]; then
    if ! shadow_csd_capability_check; then
      note "Shadow-only CSD rules: refused (${SHADOW_CSD_REFUSE_WHY:-unknown reason})"
      return 1
    fi
  fi
  if [ "$DRY" = 0 ] && command -v flock >/dev/null 2>&1; then
    mkdir -p "$STATE" || { note "warning: could not prepare $STATE; shadow-only CSD rules were not updated"; return 1; }
    if exec {lock_fd}>"$STATE/shadow-csd-rules.lock"; then
      if ! flock -x "$lock_fd"; then
        exec {lock_fd}>&-
        note "warning: could not lock $STATE/shadow-csd-rules.lock; shadow-only CSD rules were not updated"
        return 1
      fi
    else
      note "warning: could not open $STATE/shadow-csd-rules.lock; shadow-only CSD rules were not updated"
      return 1
    fi
  fi
  while true; do
    if [ "${SHADOW_CSD:-}" = enable ]; then
      if [ "$DRY" = 1 ]; then
        rc=0
        res=$(shadow_csd_apply_rules "$kwinrules" 1) || rc=$?
        if [ "$rc" = 0 ]; then
          status=${res%%$'\n'*}
          note "Shadow-only CSD rules: would update $kwinrules ($status)"
          CHANGES=$((CHANGES + 1))
        elif [ "$rc" = 2 ]; then
          note "Shadow-only CSD rules: $kwinrules (unchanged)"
        else
          note "warning: could not prepare shadow-only CSD rules in $kwinrules (exit $rc)"
          ret=1
          break
        fi
        set_key plasmafusionrc Decoration ShadowCsd true || ret=1
        break
      fi
      if [ -L "$state_file" ] || { [ -e "$state_file" ] && [ ! -f "$state_file" ]; }; then
        note "warning: $state_file is not a regular file; refusing to leave shadow-only CSD rules untracked"
        ret=1
        break
      fi
      if [ -f "$kwinrules" ] && [ ! -L "$kwinrules" ]; then
        existed=1
        mkdir -p "$STATE" 2>/dev/null || true
        rb_rules=$(mktemp "$STATE/.kwinrulesrc.rb.XXXXXX" 2>/dev/null) || rb_rules=''
        if [ -z "$rb_rules" ] || ! cp -a "$kwinrules" "$rb_rules"; then
          rm -f "$rb_rules" 2>/dev/null || true
          rb_rules=''
          note "warning: could not snapshot $kwinrules before update; shadow-only CSD rules were not updated"
          ret=1
          break
        fi
        if [ -n "${BACKUP:-}" ] && ! cp -a "$kwinrules" "$BACKUP/kwinrulesrc.before"; then
          rm -f "$BACKUP/kwinrulesrc.before" 2>/dev/null || true
          note "warning: could not snapshot $kwinrules before update; shadow-only CSD rules were not updated"
          ret=1
          break
        fi
      fi
      if [ -f "$state_file" ]; then
        state_existed=1
        mkdir -p "$STATE" 2>/dev/null || true
        rb_state=$(mktemp "$STATE/.shadow-csd-rules.rb.XXXXXX" 2>/dev/null) || rb_state=''
        if [ -z "$rb_state" ] || ! cp -a "$state_file" "$rb_state"; then
          rm -f "$rb_state" 2>/dev/null || true
          rb_state=''
          [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/kwinrulesrc.before" 2>/dev/null || true
          note "warning: could not snapshot $state_file before update; shadow-only CSD rules were not updated"
          ret=1
          break
        fi
      fi
      rc=0
      res=$(shadow_csd_apply_rules "$kwinrules" 0) || rc=$?
      if [ "$rc" = 0 ]; then
        rules_changed=1
        status=${res%%$'\n'*}
        added_actual=()
        modified_actual=()
        if [[ $res == *$'\n'* ]]; then
          mapfile -t apply_lines <<<"${res#*$'\n'}"
          for entry in "${apply_lines[@]}"; do
            case $entry in
              added=*) added_actual+=("${entry#added=}") ;;
              modified=*) modified_actual+=("${entry#modified=}") ;;
            esac
          done
        fi
        CHANGES=$((CHANGES + 1))
        note "Shadow-only CSD rules: $kwinrules ($status)"
      elif [ "$rc" = 2 ]; then
        [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/kwinrulesrc.before" 2>/dev/null || true
        note "Shadow-only CSD rules: $kwinrules (unchanged)"
      else
        [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/kwinrulesrc.before" 2>/dev/null || true
        note "warning: failed to update $kwinrules (exit $rc)"
        ret=1
        break
      fi
      if ! shadow_csd_state_update add "${SHADOW_CSD_UUIDS[@]}"; then
        note "warning: failed to record shadow-only CSD rule ownership in $state_file; rolling back"
        if [ "$rules_changed" = 1 ]; then
          if [ "$existed" = 1 ] && [ -n "$rb_rules" ] && [ -f "$rb_rules" ]; then
            cp -a "$rb_rules" "$kwinrules" 2>/dev/null || true
          elif [ "$existed" = 0 ]; then
            rm -f "$kwinrules" 2>/dev/null || true
          elif [ ${#added_actual[@]} -gt 0 ]; then
            shadow_csd_remove_rules "$kwinrules" 0 "${added_actual[@]}" >/dev/null 2>&1 || true
          fi
        fi
        if [ "$state_existed" = 1 ] && [ -n "$rb_state" ] && [ -f "$rb_state" ]; then
          cp -a "$rb_state" "$state_file" 2>/dev/null || true
        fi
        [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/kwinrulesrc.before" "$BACKUP/kwinrulesrc.after" "$BACKUP/shadow-csd-rules" 2>/dev/null || true
        ret=1
        break
      fi
      if ! set_key plasmafusionrc Decoration ShadowCsd true; then
        note "warning: failed to persist ShadowCsd=true in plasmafusionrc; rolling back shadow-only CSD rules"
        if [ "$rules_changed" = 1 ]; then
          if [ "$existed" = 1 ] && [ -n "$rb_rules" ] && [ -f "$rb_rules" ]; then
            cp -a "$rb_rules" "$kwinrules" 2>/dev/null || true
          elif [ "$existed" = 0 ]; then
            rm -f "$kwinrules" 2>/dev/null || true
          elif [ ${#added_actual[@]} -gt 0 ]; then
            shadow_csd_remove_rules "$kwinrules" 0 "${added_actual[@]}" >/dev/null 2>&1 || true
          fi
        fi
        if [ "$state_existed" = 1 ] && [ -n "$rb_state" ] && [ -f "$rb_state" ]; then
          cp -a "$rb_state" "$state_file" 2>/dev/null || true
        else
          rm -f "$state_file" 2>/dev/null || true
        fi
        [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/kwinrulesrc.before" "$BACKUP/kwinrulesrc.after" "$BACKUP/shadow-csd-rules" 2>/dev/null || true
        ret=1
        break
      fi
      if [ "$rules_changed" = 1 ] && [ -n "${BACKUP:-}" ]; then
        snap_ok=1
        if [ -f "$kwinrules" ] && ! cp -a "$kwinrules" "$BACKUP/kwinrulesrc.after"; then
          rm -f "$BACKUP/kwinrulesrc.after" 2>/dev/null || true
          snap_ok=0
        fi
        if [ "$snap_ok" = 1 ]; then
          if ! {
            printf 'action=enable\n'
            printf 'existed=%s\n' "$existed"
            for entry in "${added_actual[@]}"; do
              printf 'added=%s\n' "$entry"
            done
            for entry in "${modified_actual[@]}"; do
              printf 'modified=%s\n' "$entry"
            done
          } >"$BACKUP/shadow-csd-rules.tmp" || ! mv -f "$BACKUP/shadow-csd-rules.tmp" "$BACKUP/shadow-csd-rules"; then
            rm -f "$BACKUP/shadow-csd-rules.tmp" 2>/dev/null || true
            snap_ok=0
          fi
        fi
        if [ "$snap_ok" = 0 ]; then
          note "warning: could not save shadow-only CSD restore metadata in $BACKUP"
          ret=1
        fi
      fi
      if [ "$rules_changed" = 1 ]; then
        bus call org.kde.KWin /KWin org.kde.KWin reconfigure >/dev/null 2>&1 || true
      fi
    elif [ "${SHADOW_CSD:-}" = disable ]; then
      if [ -L "$state_file" ] || { [ -e "$state_file" ] && [ ! -f "$state_file" ]; }; then
        note "warning: $state_file is not a regular file; shadow-only CSD rules were not updated"
        ret=1
        break
      fi
      targets=("${SHADOW_CSD_UUIDS[@]}")
      if [ -f "$state_file" ]; then
        if ! mapfile -t owned <"$state_file"; then
          note "warning: could not read $state_file; shadow-only CSD rules were not updated"
          ret=1
          break
        fi
        for entry in "${owned[@]}"; do
          [ -n "$entry" ] || continue
          case " ${targets[*]} " in *" $entry "*) ;; *) targets+=("$entry") ;; esac
        done
      fi
      if [ "$DRY" = 1 ]; then
        rc=0
        res=$(shadow_csd_remove_rules "$kwinrules" 1 "${targets[@]}") || rc=$?
        if [ "$rc" = 0 ]; then
          status=${res%%$'\n'*}
          note "Shadow-only CSD rules: would remove managed rules from $kwinrules ($status)"
          CHANGES=$((CHANGES + 1))
        elif [ "$rc" = 2 ]; then
          note "Shadow-only CSD rules: none present in $kwinrules (unchanged)"
        else
          note "warning: could not read $kwinrules (exit $rc)"
          ret=1
          break
        fi
        read_key plasmafusionrc Decoration ShadowCsd
        case ${REPLY,,} in
          true | yes | on | 1) set_key plasmafusionrc Decoration ShadowCsd false || ret=1 ;;
        esac
        break
      fi
      if [ -f "$kwinrules" ] && [ ! -L "$kwinrules" ]; then
        existed=1
        mkdir -p "$STATE" 2>/dev/null || true
        rb_rules=$(mktemp "$STATE/.kwinrulesrc.rb.XXXXXX" 2>/dev/null) || rb_rules=''
        if [ -z "$rb_rules" ] || ! cp -a "$kwinrules" "$rb_rules"; then
          rm -f "$rb_rules" 2>/dev/null || true
          rb_rules=''
          note "warning: could not snapshot $kwinrules before removal; shadow-only CSD rules state retained"
          ret=1
          break
        fi
        if [ -n "${BACKUP:-}" ] && ! cp -a "$kwinrules" "$BACKUP/kwinrulesrc.before"; then
          rm -f "$BACKUP/kwinrulesrc.before" 2>/dev/null || true
          note "warning: could not snapshot $kwinrules before removal; shadow-only CSD rules state retained"
          ret=1
          break
        fi
      fi
      if [ -f "$state_file" ]; then
        state_existed=1
        mkdir -p "$STATE" 2>/dev/null || true
        rb_state=$(mktemp "$STATE/.shadow-csd-rules.rb.XXXXXX" 2>/dev/null) || rb_state=''
        if [ -z "$rb_state" ] || ! cp -a "$state_file" "$rb_state"; then
          rm -f "$rb_state" 2>/dev/null || true
          rb_state=''
          [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/kwinrulesrc.before" 2>/dev/null || true
          note "warning: could not snapshot $state_file before removal; shadow-only CSD rules state retained"
          ret=1
          break
        fi
      fi
      rc=0
      res=$(shadow_csd_remove_rules "$kwinrules" 0 "${targets[@]}") || rc=$?
      if [ "$rc" = 0 ]; then
        rules_changed=1
        status=${res%%$'\n'*}
        removed_actual=()
        if [[ $res == *$'\n'* ]]; then
          mapfile -t removed_actual <<<"${res#*$'\n'}"
        fi
        CHANGES=$((CHANGES + 1))
        note "Shadow-only CSD rules: removed ${#removed_actual[@]} managed rule(s) from $kwinrules ($status)"
        if ! shadow_csd_state_update remove "${targets[@]}"; then
          note "warning: failed to update $state_file; rolling back shadow-only CSD removal"
          if [ "$existed" = 1 ] && [ -n "$rb_rules" ] && [ -f "$rb_rules" ]; then
            cp -a "$rb_rules" "$kwinrules" 2>/dev/null || true
          fi
          if [ "$state_existed" = 1 ] && [ -n "$rb_state" ] && [ -f "$rb_state" ]; then
            cp -a "$rb_state" "$state_file" 2>/dev/null || true
          fi
          [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/kwinrulesrc.before" "$BACKUP/kwinrulesrc.after" "$BACKUP/shadow-csd-rules" 2>/dev/null || true
          ret=1
          break
        fi
      elif [ "$rc" = 2 ]; then
        [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/kwinrulesrc.before" 2>/dev/null || true
        if [ -f "$state_file" ] && ! shadow_csd_state_update remove "${targets[@]}"; then
          if [ "$state_existed" = 1 ] && [ -n "$rb_state" ] && [ -f "$rb_state" ]; then
            cp -a "$rb_state" "$state_file" 2>/dev/null || true
          fi
          note "warning: could not clear $state_file"
          ret=1
          break
        fi
        note "Shadow-only CSD rules: none present in $kwinrules (unchanged)"
      else
        [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/kwinrulesrc.before" 2>/dev/null || true
        note "warning: failed to update $kwinrules (exit $rc); shadow-only CSD state retained so --no-shadow-csd can be retried"
        ret=1
        break
      fi
      read_key plasmafusionrc Decoration ShadowCsd
      case ${REPLY,,} in
        true | yes | on | 1)
          if ! set_key plasmafusionrc Decoration ShadowCsd false; then
            note "warning: failed to persist ShadowCsd=false in plasmafusionrc; rolling back shadow-only CSD removal"
            if [ "$rules_changed" = 1 ] && [ "$existed" = 1 ] && [ -n "$rb_rules" ] && [ -f "$rb_rules" ]; then
              cp -a "$rb_rules" "$kwinrules" 2>/dev/null || true
            fi
            if [ "$state_existed" = 1 ] && [ -n "$rb_state" ] && [ -f "$rb_state" ]; then
              cp -a "$rb_state" "$state_file" 2>/dev/null || true
            fi
            [ -z "${BACKUP:-}" ] || rm -f "$BACKUP/kwinrulesrc.before" "$BACKUP/kwinrulesrc.after" "$BACKUP/shadow-csd-rules" 2>/dev/null || true
            ret=1
            break
          fi
          ;;
      esac
      if [ "$rules_changed" = 1 ] && [ -n "${BACKUP:-}" ]; then
        snap_ok=1
        if [ -f "$kwinrules" ] && ! cp -a "$kwinrules" "$BACKUP/kwinrulesrc.after"; then
          rm -f "$BACKUP/kwinrulesrc.after" 2>/dev/null || true
          snap_ok=0
        fi
        if [ "$snap_ok" = 1 ]; then
          if ! {
            printf 'action=disable\n'
            printf 'existed=%s\n' "$existed"
            [ -f "$kwinrules" ] || printf 'after_absent=1\n'
            for entry in "${removed_actual[@]}"; do
              printf 'removed=%s\n' "$entry"
            done
          } >"$BACKUP/shadow-csd-rules.tmp" || ! mv -f "$BACKUP/shadow-csd-rules.tmp" "$BACKUP/shadow-csd-rules"; then
            rm -f "$BACKUP/shadow-csd-rules.tmp" 2>/dev/null || true
            snap_ok=0
          fi
        fi
        if [ "$snap_ok" = 0 ]; then
          note "warning: could not save shadow-only CSD restore metadata in $BACKUP"
          ret=1
        fi
      fi
      if [ "$rules_changed" = 1 ]; then
        bus call org.kde.KWin /KWin org.kde.KWin reconfigure >/dev/null 2>&1 || true
      fi
    fi
    break
  done
  [ -z "$rb_rules" ] || rm -f "$rb_rules" 2>/dev/null || true
  [ -z "$rb_state" ] || rm -f "$rb_state" 2>/dev/null || true
  if [ -n "$lock_fd" ]; then
    exec {lock_fd}>&-
  fi
  return "$ret"
}

if [ -n "${SHADOW_CSD:-}" ]; then
  say "Shadow-only CSD rules"
  ensure_shadow_csd_rules || STEP_FAILED=1
fi

notifications_unit_arg() {
  local value=$1
  value=${value//\\/\\\\}
  value=${value//\"/\\\"}
  value=${value//%/%%}
  printf '"%s"' "$value"
}

notifications_shell_dropin() {
  local digest=$1 command post
  command='vendor=$1; expected=$2; selector=$3; root=$4; shell=$5; '
  # Do not leak a stale exact entry if the manager has it from an earlier session setting.
  command+='if [[ -v QT_PLUGIN_PATH ]]; then paths=:$QT_PLUGIN_PATH:; '
  command+='while [[ $paths == *":$root:"* ]]; do paths=${paths/":$root:"/:}; done; '
  command+='paths=${paths#:}; export QT_PLUGIN_PATH=${paths%:}; fi; '
  # Admit only the selector's exact output, the path and one newline, from a run that succeeded
  # in time. A command substitution would forgive extra newlines at the end and drop NUL bytes,
  # so the output is read in this shell (lastpipe, which also waits for the selector): read keeps
  # every newline and stops early at a NUL, and pipefail rejects a failed or stopped selector
  # whatever it printed.
  command+='shopt -s lastpipe; set -o pipefail; printf -v exact "%s\n" "$root"; '
  # The vendor unit's digest comes through a command substitution, which waits for sha256sum.
  # From a process substitution it would be left unreaped for plasmashell when the digest differs
  # and the shell execs at once (#231).
  command+='if actual=$(/usr/bin/sha256sum -- "$vendor") && [[ ${actual%% *} == "$expected" ]] '
  command+='&& { /usr/bin/timeout -k .2 4.8 "$selector"; } 2>/dev/null '
  command+='| { IFS= read -r -d "" selected; (( $? == 1 )); } && [[ $selected == "$exact" ]]; '
  command+='then export QT_PLUGIN_PATH=$root${QT_PLUGIN_PATH:+:$QT_PLUGIN_PATH}; fi; '
  command+='exec "$shell" --no-respawn'

  printf '[Service]\nExecStart=\nExecStart=:/bin/bash -c %s -- %s %s %s %s %s\n' \
    "$(notifications_unit_arg "$command")" "$(notifications_unit_arg "$NOTIFICATIONS_VENDOR")" \
    "$(notifications_unit_arg "$digest")" "$(notifications_unit_arg "$NOTIFICATIONS_SELECTOR")" \
    "$(notifications_unit_arg "$NOTIFICATIONS_ROOT")" "$(notifications_unit_arg "$NOTIFICATIONS_SHELL")"

  post='[[ ${INVOCATION_ID:-} =~ ^[a-f0-9]{32}$ ]] || exit 0; '
  post+='state=${XDG_STATE_HOME:-$HOME/.local/state}/plasma-fusion/notifications; '
  post+='read -r admitted <"$state/admitted" && [[ $admitted == "$INVOCATION_ID" ]] || exit 0; '
  post+='exec /usr/bin/timeout -k .1 .5 /usr/bin/systemctl --user start --no-block '
  post+='"plasma-fusion-notifications-watch@${INVOCATION_ID}.service"'
  printf 'ExecStartPost=-:/bin/bash -c %s\n' "$(notifications_unit_arg "$post")"
  # Runs after every end of the process, also one that came before ExecStartPost: an admitted
  # start that ended abnormally before its notification service appeared keeps the copy aside.
  printf 'ExecStopPost=-%s --stopped\n' "$(notifications_unit_arg "$NOTIFICATIONS_WATCH")"
}

notifications_vendor_supported() {
  local effective dropins unit_paths dir entry kind
  local stock_dropin=/usr/lib/systemd/user/service.d/10-timeout-abort.conf
  local managed=$CONFIG/$NOTIFICATIONS_DROPIN_REL
  [[ -f $NOTIFICATIONS_VENDOR ]] || return 1
  [[ $(grep '^ExecStart=' "$NOTIFICATIONS_VENDOR") == 'ExecStart=/usr/bin/plasmashell --no-respawn' &&
     $(grep '^Type=' "$NOTIFICATIONS_VENDOR") == Type=dbus &&
     $(grep '^BusName=' "$NOTIFICATIONS_VENDOR") == BusName=org.kde.plasmashell &&
     $(grep '^Restart=' "$NOTIFICATIONS_VENDOR") == Restart=on-failure &&
     $(grep '^TimeoutSec=' "$NOTIFICATIONS_VENDOR") == TimeoutSec=40sec ]] || return 1
  effective=$(systemctl --user show -p FragmentPath --value plasma-plasmashell.service) || return 1
  [[ $effective == "$NOTIFICATIONS_VENDOR" ]] || return 1
  dropins=$(systemctl --user show -p DropInPaths --value plasma-plasmashell.service) || return 1
  case $dropins in
    '' | "$stock_dropin" | "$managed" | "$stock_dropin $managed" | "$managed $stock_dropin") ;;
    *) return 1 ;;
  esac

  # The manager's loaded FragmentPath/DropInPaths can lag the files until a reload. Check its
  # actual search paths too, including dash-prefix and type-wide drop-ins.
  unit_paths=$(busctl --user --timeout=1s --json=short get-property org.freedesktop.systemd1 \
    /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager UnitPath |
    python3 -c 'import json,sys
paths = json.load(sys.stdin)["data"]
assert paths and all(isinstance(p,str) and p.startswith("/") and "\n" not in p for p in paths)
print(*paths, sep="\n")') || return 1
  while IFS= read -r dir; do
    entry=$dir/plasma-plasmashell.service
    if [[ $entry != "$NOTIFICATIONS_VENDOR" && ( -e $entry || -L $entry ) ]]; then return 1; fi
    for kind in service.d plasma-.service.d plasma-plasmashell.service.d; do
      for entry in "$dir/$kind/"*.conf; do
        [[ -e $entry || -L $entry ]] || continue
        [[ $entry == "$stock_dropin" || $entry == "$managed" ]] || return 1
      done
    done
  done <<<"$unit_paths"
}

notifications_service_unit() {
  case $1 in
    notify)
      cat <<'EOF'
[Unit]
Description=Plasma Fusion notification applet fallback notice
After=graphical-session.target plasma-workspace.target
PartOf=graphical-session.target

[Service]
Type=exec
RuntimeMaxSec=90s
NoNewPrivileges=yes
EOF
      printf 'ExecStart=%s\n' "$(notifications_unit_arg "$NOTIFICATIONS_NOTIFY")"
      ;;
    watch)
      cat <<'EOF'
[Unit]
Description=Plasma Fusion notification applet recovery
After=plasma-plasmashell.service
PartOf=graphical-session.target

[Service]
Type=exec
RuntimeMaxSec=20s
NoNewPrivileges=yes
EOF
      printf 'ExecStart=%s %%i\n' "$(notifications_unit_arg "$NOTIFICATIONS_WATCH")"
      ;;
  esac
}

notifications_setup() {
  local dest=$CONFIG/$NOTIFICATIONS_DROPIN_REL digest changed=0 file rel unit units=ok
  local wants=$CONFIG/$NOTIFICATIONS_WANTS_REL
  # Do not install or remove an override in a session whose effective unit we cannot verify.
  session_manager || return 0
  if [[ -x $NOTIFICATIONS_SELECTOR && -x $NOTIFICATIONS_NOTIFY && -x $NOTIFICATIONS_WATCH ]] &&
      notifications_vendor_supported &&
      read -r digest _ < <(/usr/bin/sha256sum -- "$NOTIFICATIONS_VENDOR") &&
      [[ $digest =~ ^[0-9a-f]{64}$ ]]; then
    for unit in notify watch; do
      rel=$NOTIFICATIONS_NOTIFY_REL
      [[ $unit == notify ]] || rel=$NOTIFICATIONS_WATCH_REL
      if install_text "$CONFIG/$rel" "$(notifications_service_unit "$unit")"; then
        changed=1
      elif (($? == 2)); then
        units=failed
      fi
    done
    if [[ $units == ok ]] &&
        [[ ! -L $wants || $(readlink -- "$wants") != "../$NOTIFICATIONS_NOTIFY_NAME" ]]; then
      note "enable $NOTIFICATIONS_NOTIFY_NAME ($wants)"
      CHANGES=$((CHANGES + 1))
      if [[ $DRY == 0 ]]; then
        if mkdir -p -- "${wants%/*}" && ln -sfnT -- "../$NOTIFICATIONS_NOTIFY_NAME" "$wants"; then
          changed=1
        else
          units=failed
        fi
      fi
    fi
    if [[ $units == ok ]]; then
      if install_text "$dest" "$(notifications_shell_dropin "$digest")"; then
        changed=1
      elif (($? == 2)); then
        units=failed
      fi
    fi
    if [[ $units != ok ]]; then
      # Without its recovery and notice units, or with an override older than them, the copy
      # must not be admitted: keep stock.
      note "warning: the notification gate could not be set up; the stock applet stays in front"
      if [[ -e $dest || -L $dest ]]; then
        note "remove $dest"
        CHANGES=$((CHANGES + 1))
        if [[ $DRY == 0 ]]; then
          if rm -f -- "$dest"; then changed=1; else note "warning: could not remove $dest"; fi
        fi
      fi
    fi
  else
    for rel in "${NOTIFICATIONS_FILES[@]}"; do
      file=$CONFIG/$rel
      [[ -e $file || -L $file ]] || continue
      note "remove $file (notification package missing or unsupported plasmashell unit)"
      CHANGES=$((CHANGES + 1))
      if [[ $DRY == 0 ]]; then
        if rm -f -- "$file"; then changed=1; else note "warning: could not remove $file"; fi
      fi
    done
  fi
  if [[ $DRY == 0 && $changed == 1 ]] && session_manager; then
    systemctl --user daemon-reload 2>/dev/null || note "note: the notification override is read at the next login"
  fi
}

notifications_setup

# ---------- 9. configuration version ----------

# Read the pre-update choices from the backup, after any installed configuration was copied.
previous_lock=$CONFIG/kscreenlockerrc
# A relocated relative symlink may not resolve; its original configuration is preserved.
if [ "$DRY" = 0 ] && [ ! -L "$previous_lock" ] && [ ! -L "$BACKUP/config/kscreenlockerrc" ]; then
  previous_lock=$BACKUP/config/kscreenlockerrc
fi
migrate_lock_notifications "$previous_lock" || die "Could not preserve the previous lock-screen notification choices."

say "Configuration version"
set_key plasmafusionrc Config FusionConfigVersion "$CONFIG_VERSION"
if [ ${#UPGRADE_LOG[@]} -gt 0 ]; then
  note "upgrade $PREV_VERSION -> $CONFIG_VERSION: $(printf '%s\n' "${UPGRADE_LOG[@]}" | grep -c '^changed') setting(s) changed, $(printf '%s\n' "${UPGRADE_LOG[@]}" | grep -c '^kept') user value(s) kept ($STATE/config-changes)"
  if [ "$DRY" = 0 ]; then
    # Upgrade change log: one line per setting, tab separated:
    # status (changed|kept) file group key old new; old "__plasma_fusion_unset__" = not set.
    { printf '# Plasma Fusion configuration upgrade %s -> %s, %s, backup %s\n' "$PREV_VERSION" "$CONFIG_VERSION" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$BACKUP"
      printf '%s\n' "${UPGRADE_LOG[@]}"; } >"$STATE/config-changes.tmp" && mv -f "$STATE/config-changes.tmp" "$STATE/config-changes"
  fi
fi

if [ "$DRY" = 1 ]; then
  if [ "$STEP_FAILED" != 0 ]; then
    die "Dry run finished with errors; check the warnings above."
  fi
  say "Dry run finished: $CHANGES change(s) would be made."
else
  echo "$CHANGES" >"$BACKUP/changes"
  # The version these settings came from (plasma-fusion status; the login check's update notice).
  [ -z "$PF_VERSION" ] || { mkdir -p "$STATE" && printf '%s\n' "$PF_VERSION" >"$STATE/setup-version"; }
  if [ "$STEP_FAILED" != 0 ]; then
    die "One or more configuration steps failed; check the warnings above. Restore with: $(restore_command "$BACKUP")"
  fi
  say "Done: $CHANGES change(s). Restore with: $(restore_command "$BACKUP")"
  say "Log out and back in once so the splash screen, fonts and every application pick up the theme."
fi
