#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The guest's side of fulltest.sh, copied into the VM and run there as the test user (the
# commands that talk to KWin: in the session's environment).
#
#   full-guest.sh facts [OWNER/NAME]  what the package system holds of the full profile, one
#                                  "KEY VALUE..." line each: pkg NAME EVR|none|error (error:
#                                  rpm could not say), tid NAME TID (the rpm transaction that
#                                  installed it, rpm's INSTALLTID; no line when it is not
#                                  installed), locklist ok|failed (failed: dnf could
#                                  not list the locks), lock NAME EVR,
#                                  record NAME EVR (the restore record), pin EVR and tag TAG (the
#                                  metapackage's record), repo enabled|disabled|no (the full
#                                  profile's repository as dnf sees it: OWNER/NAME's Copr project,
#                                  default archledger/plasma-fusion-full), recordfile yes|no
#   full-guest.sh kwinlog          the journal of the KWin this session runs
#   full-guest.sh navigation       the effective enable key and whether KWin loaded the effect
#   full-guest.sh active           the resource class of the active window (none without one)
#   full-guest.sh windows          opens Konsole, Dolphin and KWrite (or System Settings)
#   full-guest.sh close            closes them
#   full-guest.sh gesturelock      the gesture lock on and off again, as quick settings writes
#                                  it (the package's plasma-fusion-config-write); the navigation
#                                  effect answers in KWin's journal, when it runs
#   full-guest.sh tile             the tiler's shortcut, as the key calls it
set -uo pipefail
EIGHT="plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation"
EIGHT="$EIGHT plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style"
EIGHT="$EIGHT plasma-fusion-launcherentry"
RECORD=/var/lib/plasma-fusion/full-restore.txt
PROFILE=/usr/share/plasma-fusion/full-profile
if command -v kwrite >/dev/null 2>&1; then
  APPS="konsole dolphin kwrite"
else
  APPS="konsole dolphin systemsettings"
fi

case ${1:-} in
  facts)
    # A package rpm cannot answer for is not one that is not installed, and a package
    # installed for two architectures has both versions named.
    for p in kwin kwin-common kwin-libs plasma-fusion-full $EIGHT; do
      if out=$(rpm -q --qf '%{VERSION}-%{RELEASE}\n' "$p" 2>&1); then
        echo "pkg $p $(printf '%s\n' "$out" | sort -u | paste -sd, -)"
      elif printf '%s' "$out" | grep -q 'is not installed'; then
        echo "pkg $p none"
      else
        echo "pkg $p error"
      fi
    done
    # The transaction each package came with: every package of one rpm transaction has its id,
    # so fulltest.sh's update round sees whether one transaction moved the set. rpm exits 1 for a
    # package that is not installed and says so on stdout: no line then.
    for p in kwin kwin-common kwin-libs plasma-fusion-full $EIGHT; do
      if out=$(rpm -q --qf '%{INSTALLTID}\n' "$p" 2>/dev/null); then
        echo "tid $p $(printf '%s\n' "$out" | sort -u | paste -sd, -)"
      fi
    done
    # The repository each of the eight was installed from: both Copr projects can build the same
    # version of them, against different KWins, so the version alone does not say whose build it
    # is (#197). No line for a package dnf cannot answer for.
    # shellcheck disable=SC2086 # one argument per package
    dnf -q repoquery --installed --qf '%{name} %{from_repo}\n' $EIGHT 2>/dev/null |
      awk 'NF == 2 { print "from " $1 " " $2 }'
    # dnf5: "Package name: kwin" and, below it, "evr = 6.8.2-3.fc44.pf3". A list that could not
    # be read is not an empty one.
    if locks=$(sudo dnf versionlock list 2>/dev/null); then
      echo "locklist ok"
      printf '%s\n' "$locks" | awk '/^Package name: / { name = $3 } /^evr = / { print "lock " name " " $3 }'
    else
      echo "locklist failed"
    fi
    # The record's directory can be root's alone (greeter-apply.sh keeps the login screen's
    # backups there and makes it 0700): the record is read, and looked for, as root.
    sudo sed -n 's/^\(kwin[a-z-]*\)=\(.*\)$/record \1 \2/p' "$RECORD" 2>/dev/null
    sed -n 's/^kwin=/pin /p; s/^tag=/tag /p' "$PROFILE" 2>/dev/null
    # The repository as dnf sees it: a file left with enabled=0 is no place updates come from,
    # and no repository that is gone either. The project is the one the installer was stamped
    # with (OWNER/NAME, the argument), matched by its whole Copr repository id: the live project's
    # name is a prefix of a candidates project's.
    repo=${2:-archledger/plasma-fusion-full}
    id="copr:copr.fedorainfracloud.org:${repo%%/*}:${repo#*/}"
    if dnf -q repo list --enabled 2>/dev/null | awk '{print $1}' | grep -qxF "$id"; then
      echo "repo enabled"
    elif dnf -q repo list --all 2>/dev/null | awk '{print $1}' | grep -qxF "$id" || grep -qsF "[$id]" /etc/yum.repos.d/*.repo; then
      echo "repo disabled"
    else
      echo "repo no"
    fi
    if sudo test -e "$RECORD"; then echo "recordfile yes"; else echo "recordfile no"; fi
    ;;
  kwinlog)
    # The newest: a session that is on its way out may still have its own.
    pid=$(pgrep -n -u "$(id -u)" -x kwin_wayland) || pid=
    [ -n "$pid" ] || { echo "no kwin_wayland" >&2; exit 1; }
    journalctl --user -b --no-pager -o cat "_PID=$pid"
    ;;
  navigation)
    # Read the effective key without a default: an absent setting cannot prove a hold.
    enabled=$(kreadconfig6 --file kwinrc --group Plugins \
      --key plasmafusion_navigationEnabled) || exit 1
    loaded=$(busctl --user call org.kde.KWin /Effects org.kde.kwin.Effects \
      isEffectLoaded s plasmafusion_navigation) || exit 1
    case $loaded in
      'b true' | 'b false') printf 'enabled=%s loaded=%s\n' "$enabled" "${loaded#b }" ;;
      *) echo "unexpected isEffectLoaded reply: $loaded" >&2; exit 1 ;;
    esac
    ;;
  active)
    dir=$(mktemp -d) || exit 1
    # This call's own script and answer: both carry the directory's name. A name used twice
    # would have to wait for the first script's removal, which KWin only schedules.
    nonce=$(basename "$dir")
    script=pf-full-active-$nonce
    echo "console.info(\"pf-full-active $nonce \" + (workspace.activeWindow ? workspace.activeWindow.resourceClass : \"none\"));" >"$dir/active.js"
    since=$(($(date +%s) - 1))
    id=$(busctl --user call org.kde.KWin /Scripting org.kde.kwin.Scripting loadScript ss "$dir/active.js" "$script" | awk '{print $2}')
    case $id in '' | *[!0-9]*) rm -rf "$dir"; echo "KWin did not load the script" >&2; exit 1 ;; esac
    busctl --user call org.kde.KWin "/Scripting/Script$id" org.kde.kwin.Script run >/dev/null
    answer=
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      answer=$(journalctl --user --no-pager -o cat --since "@$since" | grep -a -o "pf-full-active $nonce .*" | tail -n 1)
      [ -z "$answer" ] || break
      sleep 0.3
    done
    busctl --user call org.kde.KWin /Scripting org.kde.kwin.Scripting unloadScript s "$script" >/dev/null 2>&1
    rm -rf "$dir"
    [ -n "$answer" ] || { echo "KWin did not answer" >&2; exit 1; }
    echo "${answer#pf-full-active "$nonce" }"
    ;;
  windows)
    for a in $APPS; do
      setsid -f "$a" >/dev/null 2>&1 </dev/null
      sleep 3
    done
    sleep 4
    for a in $APPS; do pgrep -u "$(id -u)" -x "$a" >/dev/null || { echo "$a did not start" >&2; exit 1; }; done
    ;;
  close)
    for a in $APPS; do pkill -u "$(id -u)" -x "$a"; done
    sleep 2
    ;;
  gesturelock)
    # With the settings writer the package installs, as quick settings writes it
    # (docs/parts/config-write.md): kwriteconfig6 --notify can exit before its change notification
    # is sent: the fork's check that the effect follows the lock then fails, and the stock check
    # that nothing follows it passes untested (#295).
    writer=''
    IFS=: read -r -a write_dirs \
      <<<"${PF_CONFIG_WRITE_DIRS:-/usr/libexec/plasma-fusion:/usr/lib/plasma-fusion}"
    for d in "${write_dirs[@]}"; do
      [ -n "$d" ] || continue
      if [ -f "$d/plasma-fusion-config-write" ] && [ -x "$d/plasma-fusion-config-write" ]; then
        writer=$d/plasma-fusion-config-write
        break
      fi
    done
    [ -n "$writer" ] || { echo "plasma-fusion-config-write is not installed" >&2; exit 1; }
    "$writer" --file plasmafusionrc --group Tablet --key GestureLock true || exit
    sleep 2
    "$writer" --file plasmafusionrc --group Tablet --key GestureLock false || exit
    sleep 2
    kwriteconfig6 --file plasmafusionrc --group Tablet --key GestureLock --delete
    ;;
  tile)
    busctl --user call org.kde.kglobalaccel /component/kwin org.kde.kglobalaccel.Component invokeShortcut s \
      "Plasma Fusion: Tile Workspace" >/dev/null
    ;;
  *)
    echo "usage: full-guest.sh facts|kwinlog|navigation|active|windows|close|gesturelock|tile" >&2
    exit 2
    ;;
esac
