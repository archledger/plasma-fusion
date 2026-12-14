# shellcheck shell=bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Shared VM session, assertion, feature-probe, and cleanup helpers for fulltest.sh and
# fulltest-arch.sh (sourced). Expects HERE, H, name, OUT, and mode; optional
# FAIL_OVERLAY_PREFIX (default failed-full-run), LANE_LABEL (default "full profile"),
# CRASH_SUDO (default 0), and an optional on_cleanup_status STATUS function.
#
# shellcheck disable=SC2154 # HERE, H, name, OUT, mode: set by the sourcing script
HERE=${HERE:?} H=${H:?} name=${name:?} OUT=${OUT:?} mode=${mode:?}

vm() { bash "$HERE/vm.sh" "$@"; }
log() { printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*" | tee -a "$OUT/steps.log"; }

cleanup_vm() {
  local status=$1 disk=$H/vms/$name/run.qcow2
  local prefix=${FAIL_OVERLAY_PREFIX:-failed-full-run}
  local label=${LANE_LABEL:-full profile}
  trap - EXIT
  if ! vm stop "$name" >/dev/null; then
    log "FAIL: could not stop the VM during cleanup"
    status=1
  elif [ -f "$disk" ]; then
    if [ "$status" = 0 ]; then
      rm -f "$disk"
    else
      local saved
      saved=$H/vms/$name/${prefix}-$(date -u +%Y%m%dT%H%M%S)-$$.qcow2
      if mv "$disk" "$saved"; then
        log "failed overlay preserved: $saved"
      else
        log "FAIL: could not preserve failed overlay"
        status=1
      fi
    fi
  fi
  if declare -F on_cleanup_status >/dev/null; then
    if ! on_cleanup_status "$status"; then
      if [ "$status" = 0 ]; then
        status=1
        log "FAIL: could not post commit status"
      fi
    fi
  fi
  [ "$status" != 0 ] || log "done $name ($label, $mode)"
  exit "$status"
}

# insession CMD: run CMD as pf with the environment of pf's plasmashell (the tty1 session).
insession() {
  vm ssh "$name" "pid=\$(pgrep -u pf -x plasmashell | head -n 1)
    [ -n \"\$pid\" ] || { echo 'no plasmashell'; exit 97; }
    while IFS= read -r -d '' kv; do case \${kv%%=*} in
      DBUS_SESSION_BUS_ADDRESS|XDG_RUNTIME_DIR|WAYLAND_DISPLAY|DISPLAY|\
XDG_CURRENT_DESKTOP|XDG_SESSION_TYPE|XDG_SESSION_DESKTOP|KDE_SESSION_VERSION|\
KDE_FULL_SESSION|XDG_DATA_DIRS|XDG_CONFIG_DIRS|QT_QPA_PLATFORM|XAUTHORITY|PATH|LANG)
        export \"\$kv\" ;;
    esac; done < /proc/\$pid/environ
    $1"
}
guest() { insession "bash ~/full-guest.sh $*"; }

# A Plasma session runs for the test user: its shell and its KWin.
session_runs() {
  vm ssh "$name" \
    'pgrep -u pf -x plasmashell >/dev/null && pgrep -u pf -x kwin_wayland >/dev/null'
}

wait_plasma() { # wait for a settled desktop; none within five minutes fails the run
  local _ up=no
  for _ in $(seq 1 60); do
    if session_runs; then
      up=yes
      break
    fi
    sleep 5
  done
  [ "$up" = yes ] || { log "FAIL: no Plasma session came up"; exit 1; }
  # Plasma's start-up ends with the splash (plasma-ksplash.service, activating while it is up).
  # A start-up stage that misses KSplash keeps it up until its own timeout, about 30 s: KSplash's
  # D-Bus activation from the session before can still be pending at a quick new login, and fail
  # just after the new splash starts (2026-11-17, the update round: the splash for 31.9 s, the
  # gesture lock's first change unseen at second 32). Checks wait for the start-up's end.
  # Only an explicit end counts: inactive (the splash's oneshot unit has finished; a session
  # without KSplash reads the same) or failed (it ended with an error). Any other state, or none
  # read (ssh, the user's service manager), is read again.
  local splash=''
  for _ in $(seq 1 30); do
    splash=$(vm ssh "$name" 'systemctl --user is-active plasma-ksplash.service' 2>/dev/null) || true
    case $splash in inactive | failed) break ;; *) sleep 3 ;; esac
  done
  case $splash in
    inactive | failed) ;;
    '')
      log "FAIL: the session's start-up state could not be read (systemctl --user over ssh, 90 s)"
      exit 1 ;;
    *)
      log "FAIL: the session's start-up did not end (the splash still $splash after 90 s)"
      exit 1 ;;
  esac
  sleep 25
  # Plasma's welcome app opens on a first login; it would cover the desktop in the screenshots.
  vm ssh "$name" 'for p in $(pgrep -u pf -x plasma-welcome); do kill "$p"; done' \
    2>/dev/null || true
  sleep 3
}

# The VM's session on tty1 (loginctl list-sessions has no TTY column in every systemd version).
TTY1='tty1_session() {
  for s in $(loginctl list-sessions --no-legend | awk "{print \$1}"); do
    [ "$(loginctl show-session "$s" -p TTY --value)" = tty1 ] &&
      [ "$(loginctl show-session "$s" -p State --value)" != closing ] &&
      echo "$s"
  done
}; '

# Log out the way the logout dialog does, as the installer asks ("Log out and back in once"):
# getty logs pf in on tty1 again, and the new Plasma session starts the KWin now installed.
relogin() {
  local before='' now='' _
  for _ in $(seq 1 5); do
    before=$(vm ssh "$name" "$TTY1 tty1_session" 2>/dev/null) || true
    [ -z "$before" ] || break
    sleep 1
  done
  if [ -z "$before" ]; then
    log "FAIL: could not read current tty1 session before logout"
    exit 1
  fi
  insession "busctl --user call org.kde.Shutdown /Shutdown org.kde.Shutdown logout" \
    >/dev/null 2>&1 || true
  for _ in $(seq 1 40); do
    sleep 3
    now=$(vm ssh "$name" "$TTY1 tty1_session" 2>/dev/null) || true
    if [ -n "$now" ] && [ "$now" != "$before" ]; then
      break
    fi
  done
  if [ -z "$now" ] || [ "$now" = "$before" ]; then
    log "FAIL: no new session on tty1 after the logout (was ${before:-none}, is ${now:-none})"
    exit 1
  fi
  log "relogin: session $before -> $now"
  wait_plasma
}

shot() {
  vm shot "$name" "$OUT/$1.png" >/dev/null || return 1
  log "screenshot $1"
}

# ---------- checks: every one is logged, a phase fails at its end with all of them known ----------
bad=0
want() { # WHAT GOT EXPECTED
  if [ "$2" = "$3" ]; then
    log "  ok   $1: ${2:-(none)}"
  else
    log "  FAIL $1: '$2', expected '$3'"
    bad=1
  fi
}
same() { # WHAT FILE FILE: the two files say the same
  if cmp -s "$OUT/$2" "$OUT/$3"; then
    log "  ok   $1"
  else
    log "  FAIL $1 ($2 and $3 differ)"
    bad=1
  fi
}
has() { # WHAT FILE PATTERN: the file has a line that matches (grep -E)
  if grep -a -q -E -- "$3" "$OUT/$2"; then
    log "  ok   $1"
  else
    log "  FAIL $1 (no such line in $2)"
    bad=1
  fi
}
hasf() { # WHAT FILE TEXT: the file has the text, letter for letter
  if grep -a -q -F -- "$3" "$OUT/$2"; then
    log "  ok   $1"
  else
    log "  FAIL $1 (no '$3' in $2)"
    bad=1
  fi
}
hasline() { # WHAT FILE LINE: the file has the exact line, letter for letter
  if grep -a -q -F -x -- "$3" "$OUT/$2"; then
    log "  ok   $1"
  else
    log "  FAIL $1 (no line '$3' in $2)"
    bad=1
  fi
}
hasnot() { # WHAT FILE PATTERN: no line of the file matches
  local match rc=0
  match=$(grep -a -m 1 -E -- "$3" "$OUT/$2") || rc=$?
  case $rc in
    0) log "  FAIL $1 (in $2: ${match:0:120})"; bad=1 ;;
    1) log "  ok   $1" ;;
    *) log "  FAIL $1 (grep failed on $2, rc=$rc)"; bad=1 ;;
  esac
}
phase() { [ "$bad" = 0 ] || { log "FAIL: $1"; exit 1; }; }

crashes() { # WHEN: this boot's crashes; a collector that cannot say is not zero crashes
  local n cmd='python3 -'
  [ "${CRASH_SUDO:-0}" != 1 ] || cmd='sudo -n python3 -'
  n=$(vm ssh "$name" "$cmd" <"$HERE/crash-count.py") ||
    { log "FAIL: crash collector unavailable or failed"; exit 1; }
  want "crashes $1" "$n" 0
}

# The journal of the session's KWin, with the gesture lock written on and off first.
kwinlog() { # FILE
  guest gesturelock || { log "FAIL: the gesture lock could not be written"; exit 1; }
  guest kwinlog >"$OUT/$1" 2>&1 ||
    { log "FAIL: the journal of the session's KWin could not be read ($1)"; exit 1; }
}

# The switcher, held open by a real Alt (a shortcut called over the bus shows none): three
# windows, a screenshot while it is held (for the eye; nothing reads it), and another of the
# three in front once Alt is released.
switcher() { # PREFIX
  local before after
  guest windows >"$OUT/$1-windows.log" 2>&1 ||
    { log "FAIL: the test windows did not open"; exit 1; }
  before=$(guest active) || { log "FAIL: KWin did not name the active window"; exit 1; }
  python3 "$HERE/vm-keys.py" "$H/vms/$name/qmp.sock" down:alt tap:tab sleep:2 \
    "shot:$OUT/$1-switcher.png" up:alt sleep:2 >"$OUT/$1-keys.log" 2>&1 || {
      log "FAIL: the keys for the switcher ($(tail -n 1 "$OUT/$1-keys.log"))"
      exit 1
    }
  log "screenshot $1-switcher"
  after=$(guest active) || { log "FAIL: KWin did not name the active window"; exit 1; }
  case $after in
    "$before")
      log "  FAIL the switcher did not switch (before: $before, after: $after)"
      bad=1 ;;
    org.kde.konsole | org.kde.dolphin | org.kde.kwrite | systemsettings)
      log "  ok   the switcher went from $before to $after" ;;
    *)
      log "  FAIL the switcher did not switch to a test window (before: $before, after: $after)"
      bad=1 ;;
  esac
}

# The tiler's shortcut twice, with one of the test windows active, and what KWin's journal has
# of it since: on the fork a session and its end, on stock the script's own refusal.
tiler() { # PREFIX
  local since cmd
  since=$(vm ssh "$name" 'date +%s') || { log "FAIL: the VM's clock"; exit 1; }
  guest tile || { log "FAIL: the tiler's shortcut could not be called"; exit 1; }
  sleep 4
  shot "$1-tiler"
  guest tile || { log "FAIL: the tiler's shortcut could not be called"; exit 1; }
  sleep 4
  cmd="journalctl --user --no-pager -o cat --since @$since _COMM=kwin_wayland"
  cmd="$cmd | grep -a 'plasmafusion-placement: tiling'"
  vm ssh "$name" "$cmd" >"$OUT/$1-tiler.log" 2>&1 || true
}

status() { # FILE
  local rc=0
  insession "plasma-fusion status" >"$OUT/$1" 2>&1 || rc=$?
  [ "$rc" = 0 ] || { log "FAIL: plasma-fusion status (rc=$rc, $1)"; exit 1; }
}
