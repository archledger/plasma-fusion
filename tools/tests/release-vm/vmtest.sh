#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# vmtest.sh NAME LANE: the release test in one VM (a fresh overlay of its provisioned base):
# the installer (dry run, install, status) in the user's Plasma session, a new login with Plasma
# Fusion (screenshots: desktop, launcher, lock screen; the installer's packages; the PlasmaFusion
# widget style where its package is installed), crashes and logs, then uninstall and a new login
# with the previous desktop, the user's own widget style (Qt's Fusion, set before the install) and
# no package left. LANE: copr, aur, ppa, deb. Results: ~/pf-vm/results/NAME/.
# PF_PUBLIC=1: after a release, the published installer and the public channels (Copr, the AUR,
# the PPA, the release on GitHub) instead of the test channels of channels.sh.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
H=${PF_VM_HOME:-$HOME/pf-vm} C=${PF_REL:-$HOME/pf-rel}/channels
name=$1 lane=$2
OUT=$H/results/$name
rm -rf "$OUT" && mkdir -p "$OUT"
vm() { bash "$HERE/vm.sh" "$@"; }
log() { printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*" | tee -a "$OUT/steps.log"; }
cleanup_vm() {
  local status=$1 disk=$H/vms/$name/run.qcow2
  trap - EXIT
  if ! vm stop "$name" >/dev/null; then
    log "FAIL: could not stop the VM during cleanup"
    exit 1
  fi
  if [ -f "$disk" ]; then
    if [ "$status" = 0 ]; then
      rm -f "$disk"
    else
      local saved
      saved=$H/vms/$name/failed-run-$(date -u +%Y%m%dT%H%M%S)-$$.qcow2
      mv "$disk" "$saved" || { log "FAIL: could not preserve failed overlay"; exit 1; }
      log "failed overlay preserved: $saved"
    fi
  fi
  [ "$status" != 0 ] || log "done $name"
  exit "$status"
}
# insession CMD: run CMD as pf with the environment of pf's plasmashell (the tty1 session).
insession() {
  vm ssh "$name" "pid=\$(pgrep -u pf -x 'plasmashell|\.plasmashell-wr' | head -n 1); [ -n \"\$pid\" ] || { echo 'no plasmashell'; exit 97; }
    while IFS= read -r -d '' kv; do case \${kv%%=*} in
      DBUS_SESSION_BUS_ADDRESS|XDG_RUNTIME_DIR|WAYLAND_DISPLAY|DISPLAY|XDG_CURRENT_DESKTOP|XDG_SESSION_TYPE|XDG_SESSION_DESKTOP|KDE_SESSION_VERSION|KDE_FULL_SESSION|XDG_DATA_DIRS|XDG_CONFIG_DIRS|QT_QPA_PLATFORM|XAUTHORITY|PATH|LANG) export \"\$kv\" ;;
    esac; done < /proc/\$pid/environ
    $1"
}
wait_plasma() { # wait for a settled desktop
  for _ in $(seq 1 60); do
    vm ssh "$name" 'pgrep -u pf -x "plasmashell|\.plasmashell-wr" >/dev/null' && break
    sleep 5
  done
  sleep 25
  # Plasma's welcome app opens on a first login; it would cover the desktop in the screenshots.
  vm ssh "$name" 'for p in $(pgrep -u pf -x "plasma-welcome|\.plasma-welcome"); do kill "$p"; done' 2>/dev/null || true
  sleep 3
}
# The VM's session on tty1 (loginctl list-sessions has no TTY column in every systemd version).
TTY1='tty1_session() { for s in $(loginctl list-sessions --no-legend | awk "{print \$1}"); do [ "$(loginctl show-session "$s" -p TTY --value)" = tty1 ] && [ "$(loginctl show-session "$s" -p State --value)" != closing ] && echo "$s"; done; }; '
# Log out the way the logout dialog does (Plasma stops its user units; terminating the logind session
# would leave them running under the user manager the ssh logins keep alive), then getty logs pf in
# on tty1 again and a new Plasma session starts.
relogin() {
  local before now=''
  before=$(vm ssh "$name" "$TTY1 tty1_session")
  insession "busctl --user call org.kde.Shutdown /Shutdown org.kde.Shutdown logout" >/dev/null 2>&1 || true
  for _ in $(seq 1 40); do
    sleep 3
    now=$(vm ssh "$name" "$TTY1 tty1_session" 2>/dev/null)
    [ -n "$now" ] && [ "$now" != "$before" ] && break
  done
  log "relogin: session $before -> ${now:-none}"
  wait_plasma
}
shot() { vm shot "$name" "$OUT/$1.png" >/dev/null && log "screenshot $1"; }
# The installed plasma-fusion packages, one name a line, from the lane's package database: an
# empty list when there is none, a failure when the database cannot be read (pf's shell is bash).
# NixOS's module brings the parts, so there is nothing to list there.
case $lane in
  copr) PF_PACKAGES='rpm -qa --qf "%{NAME}\n"' ;;
  aur) PF_PACKAGES='pacman -Qq' ;;
  ppa | deb) PF_PACKAGES='dpkg-query -W -f "\${db:Status-Abbrev} \${Package}\n" | awk "\$1 == \"ii\" {print \$2}"' ;;
  *) PF_PACKAGES='' ;;
esac
[ -z "$PF_PACKAGES" ] || PF_PACKAGES="set -o pipefail; $PF_PACKAGES | { grep \"^plasma-fusion\" || true; }"

log "start $name ($lane)"
vm start "$name" run >/dev/null || { log "FAIL: the VM did not start"; exit 1; }
trap 'cleanup_vm $?' EXIT
vm wait "$name" >/dev/null || { log "FAIL: the VM did not come up"; exit 1; }
# Crash reports everywhere (Debian and Ubuntu do not install systemd-coredump by default).
case $lane in
  ppa | deb)
    vm ssh "$name" 'command -v coredumpctl >/dev/null || {
      sudo DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l apt-get update -q &&
      sudo DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l apt-get install -y -q systemd-coredump;
    }' || { log "FAIL: could not prepare crash collector"; exit 1; }
    ;;
esac
# KDE bug 524392 (KDE Frameworks 6.31 with Qt 6.12: Arch and KDE neon on Plasma 6.8.0, 2026-10-18):
# baloo_file_extractor aborts in a loop, thousands of core dumps in minutes, once a file appears in
# ~ (the installer's copy below does that), with or without Plasma Fusion (a stock Arch VM did it
# too). The bug's own workaround for the test user, before any file lands there, so that the crash
# gate keeps meaning every other crash. Drop it once the tested frameworks have the fix. Not needed
# only where the user manager answers that there is no such unit; any other answer, or none, fails.
wa_rc=0
vm ssh "$name" 'state=$(systemctl --user show -p LoadState --value kde-baloo.service) || exit 1
  case $state in
    not-found) echo "not needed (no kde-baloo.service)" ;;
    loaded) mkdir -p ~/.config/systemd/user/kde-baloo.service.d &&
      printf "[Service]\nEnvironment=QT_QPA_PLATFORM=offscreen\n" >~/.config/systemd/user/kde-baloo.service.d/kde-bug-524392.conf &&
      systemctl --user daemon-reload && systemctl --user try-restart kde-baloo.service &&
      echo "applied (kde-baloo.service)" ;;
    *) echo "kde-baloo.service: LoadState=$state"; exit 1 ;;
  esac' >"$OUT/02-workarounds.log" 2>&1 || wa_rc=$?
log "test system: KDE bug 524392 workaround $(tail -n 1 "$OUT/02-workarounds.log")"
[ "$wa_rc" = 0 ] || { log "FAIL: the KDE bug 524392 workaround could not be applied (rc=$wa_rc)"; exit 1; }
# A widget style of the user's own (Qt's Fusion, always there), so that the uninstall has one to
# give back and the run sees it does.
vm ssh "$name" 'kwriteconfig6 --file kdeglobals --group KDE --key widgetStyle Fusion' ||
  { log "FAIL: could not set the user's widget style"; exit 1; }
log "test system: the user's widget style is Fusion"
# No dimming, screen off or suspend in the test sessions (from the next login on).
vm ssh "$name" 'mkdir -p ~/.config && printf "[AC][Display]\nDimDisplayWhenIdle=false\nTurnOffDisplayWhenIdle=false\n\n[AC][SuspendAndShutdown]\nAutoSuspendAction=0\n" >~/.config/powerdevilrc'

wait_plasma
shot 01-stock
vm ssh "$name" 'cat /etc/os-release | grep -E "^(PRETTY_NAME|ID)="; (rpm -q kwin 2>/dev/null || pacman -Q kwin 2>/dev/null || dpkg-query -W kwin-wayland 2>/dev/null)' >"$OUT/system.txt" 2>&1
log "system: $(tr '\n' ' ' <"$OUT/system.txt")"

# shellcheck source=tools/tests/release-vm/lane-env.sh
. "$HERE/lane-env.sh"
lane_installer || { log "FAIL: could not prepare AUR build prerequisites"; exit 1; }
log "installer: dry run"
insession "env $env sh ~/install.sh --dry-run" >"$OUT/10-dry-run.log" 2>&1
rc=$?
log "  rc=$rc $(grep -c . "$OUT/10-dry-run.log") lines"
[ "$rc" = 0 ] || { log "FAIL: dry run"; exit "$rc"; }
log "installer: install"
if [ "$lane" = nix ]; then
  # NixOS: the installer prints the configuration lines (the image has the module already); the
  # per-user step is the packaged command.
  insession "env $env sh ~/install.sh --yes && plasma-fusion setup" >"$OUT/11-install.log" 2>&1
else
  insession "env $env sh ~/install.sh --yes" >"$OUT/11-install.log" 2>&1
fi
rc=$?
log "  rc=$rc"
[ "$rc" = 0 ] || { log "FAIL: install"; tail -30 "$OUT/11-install.log"; exit "$rc"; }
insession "plasma-fusion status" >"$OUT/12-status.log" 2>&1
log "status: $(head -n 1 "$OUT/12-status.log")"
shot 13-after-setup

relogin
shot 20-fusion-desktop
insession "busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell activateLauncherMenu" >/dev/null 2>&1
sleep 4
shot 21-launcher
insession "busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell activateLauncherMenu" >/dev/null 2>&1
sleep 2
vm ssh "$name" "$TTY1"' sudo loginctl lock-session $(tty1_session)'
sleep 8
shot 22-lock
vm ssh "$name" "$TTY1"' sudo loginctl unlock-session $(tty1_session)'
sleep 4
st_rc=0
insession "plasma-fusion status" >"$OUT/23-status-after-login.log" 2>&1 || st_rc=$?
# Copy text's own selection on this system's KWin, where the copytext part is installed (0.6.0 and
# later): check-copytext.sh, output in 26-copytext.log. Before the crash count, so that a crash it
# causes (KWin's screenshot code, the overlay) is counted. A status that failed tells nothing about
# the part: that fails the run rather than skip the check.
[ "$st_rc" = 0 ] || { log "FAIL: plasma-fusion status after the login (rc=$st_rc)"; exit 1; }
if grep -q '^  copytext: installed' "$OUT/23-status-after-login.log"; then
  ct_rc=0
  insession "$(cat "$HERE/check-copytext.sh")" >"$OUT/26-copytext.log" 2>&1 || ct_rc=$?
  log "copy text's selection rc=$ct_rc: $(tail -n 1 "$OUT/26-copytext.log")"
  [ "$ct_rc" = 0 ] || { log "FAIL: copy text's selection"; exit "$ct_rc"; }
else
  log "copy text's selection: plasma-fusion-copytext not installed (skipped)"
fi
# The installer's packages (scripts/install.sh, PKGS), and not the optional notification applet;
# NixOS's module brings the parts itself.
if [ "$lane" != nix ]; then
  installed=$(vm ssh "$name" "$PF_PACKAGES") || { log "FAIL: could not list the installed packages"; exit 1; }
  missing=''
  for p in plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation \
           plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style \
           plasma-fusion-launcherentry; do
    grep -qx "$p" <<<"$installed" || missing+=" $p"
  done
  [ -z "$missing" ] || { log "FAIL: not installed:$missing"; exit 1; }
  ! grep -qx plasma-fusion-notifications <<<"$installed" ||
    { log "FAIL: the optional plasma-fusion-notifications was installed"; exit 1; }
  log "packages: the installer's eight"
fi
# The PlasmaFusion widget style is in force after the login where its package is installed
# (a mismatched Qt record keeps Breeze, docs/parts/gate.md).
if grep -q '^  style: installed' "$OUT/23-status-after-login.log"; then
  style=$(insession "kreadconfig6 --file kdeglobals --group KDE --key widgetStyle")
  log "widget style after the login: ${style:-unset}"
  [ "$style" = PlasmaFusion ] ||
    { log "FAIL: the widget style after the login is ${style:-unset}, not PlasmaFusion"; exit 1; }
else
  log "widget style: plasma-fusion-style not installed (skipped)"
fi
vm ssh "$name" 'tail -n 5 ~/.local/state/plasma-fusion/gate.log; echo; coredumpctl list --no-pager --since="@$(awk "/^btime/ {print \$2}" /proc/stat)" 2>&1 | tail -n 5; echo; journalctl --user -b --no-pager -p err 2>/dev/null | grep -iE "plasma-?fusion|plasmafusion" | tail -n 20' >"$OUT/24-logs.log" 2>&1
# Crashes of this boot only (the provisioned base keeps the journal of its own boots).
# A missing/failed collector is not zero crashes: abort the gate instead of hiding its status
# behind wc (Ubuntu's failed collector installation previously produced a false zero).
crashes=$(vm ssh "$name" 'python3 -' <"$HERE/crash-count.py") \
  || { log "FAIL: crash collector unavailable or failed"; exit 1; }
log "crashes: $crashes"
[ "$crashes" = 0 ] || { log "FAIL: crashes found"; exit 1; }

# PF_AFTER_LOGIN: a check of the change under test, run in the session; output in 25-after-login.log.
if [ -n "${PF_AFTER_LOGIN:-}" ]; then
  hook_rc=0
  insession "$PF_AFTER_LOGIN" >"$OUT/25-after-login.log" 2>&1 || hook_rc=$?
  log "after-login check rc=$hook_rc: $(tail -n 1 "$OUT/25-after-login.log")"
  [ "$hook_rc" = 0 ] || { log "FAIL: after-login check"; exit "$hook_rc"; }
fi

log "installer: uninstall"
if [ "$lane" = nix ]; then
  insession "plasma-fusion restore" >"$OUT/30-uninstall.log" 2>&1
else
  insession "env $env sh ~/install.sh uninstall --yes" >"$OUT/30-uninstall.log" 2>&1
fi
rc=$?
log "  rc=$rc"
[ "$rc" = 0 ] || { log "FAIL: uninstall"; exit "$rc"; }
relogin
shot 31-restored
vm ssh "$name" 'grep -h LookAndFeelPackage ~/.config/kdeglobals' >"$OUT/32-after-uninstall.txt" 2>&1
if [ -n "$PF_PACKAGES" ]; then
  left=$(vm ssh "$name" "$PF_PACKAGES") || { log "FAIL: could not list the packages after the uninstall"; exit 1; }
  printf '%s\n' "${left:-no plasma-fusion package}" >>"$OUT/32-after-uninstall.txt"
  [ -z "$left" ] || { log "FAIL: plasma-fusion packages are left after the uninstall: $(tr '\n' ' ' <<<"$left")"; exit 1; }
fi
log "after uninstall: $(tr '\n' ' ' <"$OUT/32-after-uninstall.txt")"
style=$(insession "kreadconfig6 --file kdeglobals --group KDE --key widgetStyle")
log "widget style after the uninstall: ${style:-unset}"
[ "$style" = Fusion ] ||
  { log "FAIL: the uninstall did not give back the user's widget style (Fusion): ${style:-unset}"; exit 1; }
final_crashes=$(vm ssh "$name" 'python3 -' <"$HERE/crash-count.py") \
  || { log "FAIL: final crash collector unavailable or failed"; exit 1; }
log "final crashes: $final_crashes"
[ "$final_crashes" = 0 ] || { log "FAIL: crashes found after restore"; exit 1; }
