#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""fulltest.sh against a stand-in VM: the full profile's lane passes on a system that behaves as
the installer promises (fresh, switch and update), and a system that does not fails the run,
stops the VM and keeps the overlay. The faults, one per run: a dry run that changes something;
a set that is
half the fork, not locked, not the metapackage's build (by version, or by the repository it came
from: #197), or whose restore record is wrong; a repository that is there and switched off; a set
that holds without the lock; a lock list that cannot be read; a status that does not see the fork
or carries a note; no new session after the logout, or no desktop after it; a start-up that does
not end (still activating or deactivating), or whose state cannot be read; an idle navigation
effect; a journal that cannot be read; a switcher that does not switch, or lands on no test
window; a tiler without a session; a restore whose plan names another KWin, that leaves the fork
or the repository, or takes the packages; in switch mode a record directory that is not root's
alone; a status that takes the session after the restore for a fork installed by hand; a note
besides the decoration rebuild (#194) or, on a different stock KWin, the navigation rebuild
(#198); on that KWin a missing navigation note, a wrong or extra hold, navigation enabled or
loaded, missing or failed probes, or activity in the session's journal (#305); a fallback that is
not one; a crash; an uninstall that leaves the lock or a package, or the theme; a VM that does not
come up; a plan that enables another Copr project than the stamped one. In update mode (from the
last release's full profile, the live project's, to a candidate's): a move that leaves the live
project, enables no candidate project or takes the lock; an update plan that keeps the lock or
installs apart, or whose dry run changes something; an update in two transactions, that leaves
the KWin packages or the lock at the old pin, loses the restore record, takes the seven from the
live project or ends at another pin than the stamp's; a lock that does not hold after it; a login
after it in safe mode; and a stamp without a pin. Not every check of the lane has a fault: its
plumbing (the copies into the VM, a collector that cannot count), the plan's wording and update's
check that its transaction is a new one are covered by the passing runs only. Of the stamp, the
tests check the Copr project it is given (the live one by default, a candidate's own when named:
issue #178) and that the lock check leaves out that project's repository by its exact id."""
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
# The VM: what is installed (stock, six, full, restored, gone) and which KWin the session runs
# (the installed one from the next login on), in files below $PF_VM_HOME.
BOUNDARY = r'''#!/bin/bash
set -eu
cmd=$1; name=$2; shift 2
S=$PF_VM_HOME/state
get() { cat "$S/$1" 2>/dev/null || echo "$2"; }
put() { mkdir -p "$S"; echo "$2" >"$S/$1"; }
bump() { local n; n=$(($(get "$1" 0) + 1)); put "$1" "$n"; echo "$n"; }
echo "$cmd" >>"$PF_VM_HOME/calls"
STOCK=${FAKE_STOCK:-6.8.2-3.fc44} PIN=6.8.2-3.fc44.pf3 META=0.8.0-1.fc44 RELEASED=0.7.0-1.fc44
# The last release's full profile, where update starts: its pin (FAKE_OLD_PIN: the same as the
# candidate's, a release without a new fork tag), its fork tag and the live project it came from.
OLD_PIN=${FAKE_OLD_PIN:-6.8.1-1.fc44.pf2} OLD_TAG=v6.8.1-pf2
LIVE_ID=copr:copr.fedorainfracloud.org:archledger:plasma-fusion-full
STOCK_IDLE='plasmafusion-navigation: compositor lacks offscreen opacity capability version 1; the effect stays idle'
STOCK_TILER='plasmafusion-placement: tiling: the native facade is not available; the tiler needs the fork'
updated() { [ "$(get updated no)" = yes ]; }
# The upstream version of an EVR; FAKE_STOCK newer than the pin's is Fedora's KWin past the pin (#198).
up() { local e=${1#*:}; echo "${e%%-*}"; }
SIX="plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext"
SEVEN="$SIX plasma-fusion-style"
EIGHT="$SEVEN plasma-fusion-launcherentry"
facts() {
  local installed p kwin=$STOCK pkgver=none full=no meta=$META pin=$PIN tag=v6.8.2-pf3 rel_pkgs=$SIX
  [ "${FAKE_RELEASE_SEVEN:-}" != 1 ] || rel_pkgs=$SEVEN
  [ "${FAKE_RELEASE_EIGHT:-}" != 1 ] || rel_pkgs=$EIGHT
  local have_pkgs=$EIGHT
  installed=$(get installed stock)
  case $installed in
    six) pkgver=$RELEASED have_pkgs=$rel_pkgs ;;
    full) kwin=$PIN pkgver=$META full=yes ;;
    released-full) kwin=$OLD_PIN pkgver=$RELEASED full=yes meta=$RELEASED pin=$OLD_PIN tag=$OLD_TAG have_pkgs=$rel_pkgs ;;
    restored) pkgver=$META ;;
    *) have_pkgs= ;;
  esac
  [ "$FAULT" = update-old-kwin ] && [ "$installed" = full ] && updated && kwin=$OLD_PIN
  [ "$FAULT" = restore-keeps-fork ] && [ "$installed" = restored ] && kwin=$PIN
  [ "$FAULT" = restore-takes-seven ] && [ "$installed" = restored ] && { pkgver=none; have_pkgs=; }
  [ "$FAULT" = seven-old ] && [ "$installed" = full ] && pkgver=$RELEASED
  for p in kwin kwin-common kwin-libs; do
    if [ "$FAULT" = half-fork ] && [ "$p" = kwin-common ]; then echo "pkg $p $STOCK"; else echo "pkg $p $kwin"; fi
  done
  if [ "$full" = yes ]; then echo "pkg plasma-fusion-full $meta"; else echo "pkg plasma-fusion-full none"; fi
  for p in $EIGHT; do
    if [ "$FAULT" = uninstall-keeps-package ] && [ "$installed" = gone ] && [ "$p" = plasma-fusion-settings ]; then
      echo "pkg $p $META"
    elif [ "$installed" != gone ] && case " $have_pkgs " in *" $p "*) true ;; *) false ;; esac; then
      echo "pkg $p $pkgver"
    else
      echo "pkg $p none"
    fi
  done
  # The repository each installed package came from (the guest's dnf repoquery --installed): the
  # full profile's project, named on the command line as the real guest gets it, or the stock one.
  local repo from stock_id=copr:copr.fedorainfracloud.org:archledger:plasma-fusion
  repo=$(printf '%s\n' "${1:-}" | sed -n 's/.*full-guest\.sh facts \([^ ]*\).*/\1/p')
  case $installed in
    full) from="copr:copr.fedorainfracloud.org:${repo%%/*}:${repo#*/}"
          [ "$FAULT" != seven-from-stock ] || from=$stock_id
          [ "$FAULT" != update-from-live ] || ! updated || from=$LIVE_ID ;;
    released-full) from=$LIVE_ID ;;
    six | restored) from=$stock_id ;;
    *) from= ;;
  esac
  [ -z "$from" ] || [ -z "$have_pkgs" ] || for p in $have_pkgs; do echo "from $p $from"; done
  # rpm's transaction ids: the stock system's, the stock profile's, the release's --full, a --full
  # or an update (the KWin packages stay where the pin does not move), the restore, the uninstall.
  local tk=100 ts=''
  case $installed in
    six) ts=150 ;;
    released-full) tk=200 ts=200 ;;
    full) tk=300 ts=300
      if updated && { [ "$OLD_PIN" = "$PIN" ] || [ "$FAULT" = update-old-kwin ]; }; then tk=200; fi
      ;;
    restored) tk=400 ts=300 ;;
    gone) tk=500 ;;
  esac
  # update-split: the metapackage with the KWin it pulls, the seven packages in a transaction apart.
  local tm=$ts
  [ "$FAULT" != update-split ] || ! updated || ts=301
  for p in kwin kwin-common kwin-libs; do echo "tid $p $tk"; done
  [ "$full" != yes ] || echo "tid plasma-fusion-full $tm"
  [ -z "$ts" ] || [ -z "$have_pkgs" ] || for p in $have_pkgs; do echo "tid $p $ts"; done
  if [ "$FAULT" = locklist-failed ] && [ "$installed" = restored ]; then echo "locklist failed"; else echo "locklist ok"; fi
  if [ "$full" = yes ]; then
    local lockpin=$kwin
    [ "$FAULT" != update-old-lock ] || ! updated || lockpin=$OLD_PIN
    # move-drops-lock: the move takes the lock away, and the update puts it back.
    if [ "$(get lockless no)" = no ] || updated; then
      for p in kwin kwin-common kwin-libs; do
        [ "$FAULT" = no-lock ] && [ "$p" = kwin-libs ] || echo "lock $p $lockpin"
      done
    fi
    for p in kwin kwin-common kwin-libs; do
      if [ "$FAULT" = update-record-lost ] && updated; then :
      elif [ "$FAULT" = record-wrong ] && [ "$p" = kwin ]; then echo "record $p 6.8.1-1.fc44"; else echo "record $p $STOCK"; fi
    done
    echo "pin $pin"; echo "tag $tag"; echo "recordfile yes"
    # The projects the VM has, once update's steps say (the release's --full, the move); before
    # that the stamped project is the one it has.
    if [ "$FAULT" = repo-disabled ]; then echo "repo disabled"
    elif [ -s "$S/enabled" ]; then
      case " $(get enabled '') " in *" $repo "*) echo "repo enabled" ;; *) echo "repo no" ;; esac
    else echo "repo enabled"; fi
  else
    [ "$FAULT" = uninstall-leaves-lock ] && [ "$installed" = gone ] && echo "lock kwin $PIN"
    echo "recordfile no"
    if [ "$FAULT" = restore-leaves-repo ] && [ "$installed" = restored ]; then echo "repo disabled"; else echo "repo no"; fi
  fi
}
status() {
  local installed running deco
  installed=$(get installed stock) running=$(get running stock)
  local fullnow=no
  case $installed in full | released-full) fullnow=yes ;; esac
  echo "Plasma Fusion 0.8.0 (/usr/share/plasma-fusion)"
  if [ "$installed" = full ]; then
    echo "  profile: full (the maintained KWin fork, pinned at $PIN, fork tag v6.8.2-pf3)"
  elif [ "$installed" = released-full ]; then
    echo "  profile: full (the maintained KWin fork, pinned at $OLD_PIN, fork tag $OLD_TAG)"
  else
    echo "  profile: stock (the distribution's KWin)"
  fi
  if [ "$running" = fork ] && [ "$FAULT" != status-blind ]; then
    echo "  the running KWin's capabilities:"
    echo "    thumbnail source lifecycle: version 1"
    echo "    offscreen opacity: version 1"
    echo "    transient tiling (dynamic tiling): yes"
    if [ "$fullnow" != yes ] && [ "$FAULT" = status-by-hand ]; then
      echo "  note: this KWin advertises the fork's capabilities without the full profile (a fork installed by hand)"
    elif [ "$fullnow" != yes ]; then
      echo "  note: the full profile is not installed and the running KWin still advertises the fork's capabilities:"
      echo "        log out and in (the KWin on the disk was put there after this session's KWin started, as after --full-restore)"
    fi
    [ "$FAULT" != status-note ] || [ "$installed" != full ] || echo "  note: run 'plasma-fusion update' to apply this version's settings"
  else
    echo "  the running KWin's capabilities: none of the fork's (every feature uses its stock fallback)"
    if [ "$fullnow" = yes ]; then
      echo "  note: the full profile is installed and the running KWin advertises none of its capabilities:"
      echo "        log out and in (the session still runs the KWin from before the profile)"
    fi
  fi
  # The compiled parts' rebuild notes, as status makes them (#194, #198): the decoration's record
  # holds the KDecoration the build compiled against - FAKE_DECO_BUILT, the pin's version by
  # default (a full build from before Fedora's update) - compared with the installed one, which is
  # Fedora's and moves with stock KWin; the navigation part's holds the KWin it was built for,
  # compared with the installed one even while the session still runs the fork.
  case $(get installed stock) in
    six | full | released-full | restored)
      deco=${FAKE_DECO_BUILT:-$(up "$PIN")}
      [ "$deco" = "$(up "$STOCK")" ] ||
        echo "  note: the decoration part was built against $deco, the installed KDecoration is $(up "$STOCK"): update or rebuild that package" ;;
  esac
  if [ "$installed" = restored ] && [ "$(up "$STOCK")" != "$(up "$PIN")" ]; then
    [ "$FAULT" = stock-newer-no-nav-note ] ||
      echo "  note: the navigation part was built against $(up "$PIN"), KWin is $(up "$STOCK"): update or rebuild that package"
    [ "$FAULT" != stock-newer-other-note ] || echo "  note: run 'plasma-fusion update' to apply this version's settings"
  fi
  # A part built for an older KWin of the same series as stock: a rebuild due, whatever the pin.
  if [ "$FAULT" = restored-stale-build ] && [ "$installed" = restored ]; then
    echo "  note: the navigation part was built against 6.8.1, KWin is $(up "$STOCK"): update or rebuild that package"
  fi
  echo "Plasma Fusion login check"
  # The release (from before #199) recorded no KWin version: on a stock KWin of another version
  # than its pin, its login is in safe mode. After an update the new installer has recorded it.
  if [ "$installed" = released-full ] && [ "$(up "$STOCK")" != "$(up "$OLD_PIN")" ]; then
    echo "  switched off: the navigation part, the decoration part (why: kwin $(up "$STOCK") -> $(up "$OLD_PIN"))"
  elif [ "$FAULT" = update-safe-mode ] && [ "$installed" = full ] && updated; then
    echo "  switched off: the navigation part (why: kwin $(up "$OLD_PIN") -> $(up "$PIN"))"
  elif [ "$installed" = restored ] && [ "$(up "$STOCK")" != "$(up "$PIN")" ] && [ "$FAULT" != stock-no-hold ]; then
    echo "  switched off:"
    local reason=update key=plasmafusion_navigationEnabled
    [ "$FAULT" != stock-wrong-reason ] || reason=theme
    [ "$FAULT" != stock-wrong-key ] || key=plasmafusion-tabletEnabled
    printf '    navigation\t%s\tkey\tkwinrc\tPlugins\t%s\t=true\t=false\t-\n' "$reason" "$key"
    if [ "$FAULT" = stock-extra-hold ]; then
      printf '    style\tupdate\tkey\tkdeglobals\tKDE\twidgetStyle\t=PlasmaFusion\t=Breeze\tPlasmaFusion\n'
    fi
    [ "${FAKE_QUEUED:-}" != 1 ] || echo "  queued notification: Plasma Fusion"
  else
    echo "  switched off: nothing"
  fi
  echo "  last runs:"
  echo "    2026-12-11T02:16:40+0000 login: theme=org.plasmafusion.dark.desktop versions=tested lock=tested; no change (26 ms)"
}
case "$cmd" in
  start) printf overlay >"$PF_VM_HOME/vms/$name/run.qcow2" ;;
  wait) [ "$FAULT" != wait ] ;;
  stop|shot) exit 0 ;;
  ssh)
    case "$*" in
      *'PRETTY_NAME'*'/etc/os-release'*) echo 'VERSION_ID="44"' ;;
      *'full-guest.sh facts'*) facts "$*" ;;
      *'full-guest.sh navigation')
        # Run the guest probe itself, with only these two commands available. Even a command
        # that prints the expected answer can fail.
        kreadconfig6() {
          [ "$*" = '--file kwinrc --group Plugins --key plasmafusion_navigationEnabled' ] || return 2
          case $FAULT in
            stock-nav-enabled) echo true ;;
            stock-nav-unset) echo ;;
            stock-nav-key-failed) echo false; return 1 ;;
            *) echo false ;;
          esac
        }
        busctl() {
          [ "$*" = '--user call org.kde.KWin /Effects org.kde.kwin.Effects isEffectLoaded s plasmafusion_navigation' ] || return 2
          case $FAULT in
            stock-nav-loaded) echo 'b true' ;;
            stock-nav-bad-reply) echo false ;;
            stock-nav-bus-failed) echo 'b false'; return 1 ;;
            *) echo 'b false' ;;
          esac
        }
        export -f kreadconfig6 busctl
        PATH=/nonexistent /bin/bash "${0%/*}/full-guest.sh" navigation ;;
      *'full-guest.sh kwinlog'*)
        [ "$FAULT" != kwinlog-fails ] || { echo "no kwin_wayland" >&2; exit 1; }
        if [ "$(get running stock)" = fork ]; then
          [ "$FAULT" != nav-idle ] || echo "$STOCK_IDLE"
          [ "$FAULT" = nav-idle ] || printf 'plasmafusion-navigation: gesture lock on\nplasmafusion-navigation: gesture lock off\n'
        elif [ "$(up "$STOCK")" != "$(up "$PIN")" ]; then
          echo "plasmafusion-placement: started"
          case $FAULT in
            stock-newer-nav-capability) echo "$STOCK_IDLE" ;;
            stock-nav-version) echo "plasmafusion-navigation: built for KWin $(up "$PIN"), running $(up "$STOCK"): the effect stays idle" ;;
            stock-nav-import) echo 'file:///usr/share/kwin/effects/plasmafusion_navigation/contents/ui/main.qml:13: module not installed' ;;
            stock-nav-runs) echo "plasmafusion-navigation: gesture lock on" ;;
          esac
          if [ "$(get stock_tiled no)" = yes ]; then
            [ "$FAULT" != stock-log-failed ] || exit 1
            # Lose the first capture after the gesture check, before the final journal checks.
            [ "$FAULT" != stock-log-lost ] || mv "$PF_VM_HOME/results/$name-full/42-kwin.log" "$S/"
            [ "$FAULT" = stock-log-incomplete ] || echo "$STOCK_TILER"
            [ "$FAULT" != stock-nav-late ] || echo "plasmafusion-navigation: gesture lock off"
          fi
        else
          [ "$FAULT" = stock-nav-runs ] || echo "$STOCK_IDLE"
          [ "$FAULT" != stock-nav-runs ] || echo "plasmafusion-navigation: gesture lock on"
        fi ;;
      *'full-guest.sh active'*)
        n=$(bump active)
        if [ "$FAULT" = switcher ] || [ $((n % 2)) = 1 ]; then
          echo org.kde.kwrite
        elif [ "$FAULT" = switcher-elsewhere ]; then
          echo org.kde.plasmashell
        else
          echo org.kde.dolphin
        fi ;;
      *'full-guest.sh '*) exit 0 ;;
      *'install -d -m 0700 /var/lib/plasma-fusion'*) put hidden yes ;;
      *'cat /var/lib/plasma-fusion/full-restore.txt'*)
        if [ "$(get hidden no)" = no ] || [ "$FAULT" = record-readable ]; then echo readable; else echo hidden; fi ;;
      *"plasmafusion-placement: tiling"*)
        if [ "$(get running stock)" = fork ]; then
          [ "$FAULT" = tiler ] || echo "plasmafusion-placement: tiling: on (2 stack window(s))"
          echo "plasmafusion-placement: tiling: off"
        else
          put stock_tiled yes
          echo "$STOCK_TILER"
        fi ;;
      *'plasma-fusion status'*) status ;;
      *'install.sh --full --dry-run'*)
        [ "$FAULT" != dry-changes ] || put installed full
        echo "  sudo tee /var/lib/plasma-fusion/full-restore.txt   (records the stock KWin for --full-restore)"
        echo "  sudo dnf -y copr enable ${PLAN_REPO:-archledger/plasma-fusion-full} fedora-44-x86_64"
        echo "  sudo dnf -y install plasma-fusion-full   (the seven packages + the pinned KWin; replaces the stock KWin)"
        echo "  sudo dnf -y versionlock add kwin kwin-common kwin-libs   (the pin)"
        echo "  note: the fork takes KWin security fixes on its weekly cadence, which can lag Fedora by days." ;;
      *'install.sh --full --yes'*) put installed full ;;
      *'install.sh --full-restore --dry-run'*)
        r=$STOCK
        [ "$FAULT" != plan-other-kwin ] || r=$PIN
        echo "  sudo dnf -y distro-sync kwin kwin-common kwin-libs   (back to the stock KWin (recorded: kwin=$r,kwin-common=$r,kwin-libs=$r))" ;;
      *'install.sh --full-restore --yes'*) put installed restored ;;
      *'install.sh uninstall --yes'*) put installed gone ;;
      *'install-stock.sh --yes'*) put installed six ;;
      *'install-release.sh --full --yes'*) put installed released-full; put enabled archledger/plasma-fusion-full ;;
      *'copr remove archledger/plasma-fusion-full '*)
        target=$(printf '%s\n' "$*" | sed -n 's/.*copr enable \([^ ]*\) .*/\1/p')
        case $FAULT in
          move-leaves-live) put enabled "archledger/plasma-fusion-full $target" ;;
          move-no-enable) put enabled - ;;
          move-drops-lock) put enabled "$target"; put lockless yes ;;
          *) put enabled "$target" ;;
        esac ;;
      *'install.sh update --dry-run'*)
        [ "$FAULT" != update-dry-changes ] || { put installed full; put updated yes; }
        [ "$FAULT" = update-plan-no-unlock ] ||
          echo "  sudo dnf -y versionlock delete kwin kwin-common kwin-libs   (the pin goes first: it would hold KWin at the old fork)"
        dry_pkgs=$EIGHT
        if [ "$(get installed stock)" = released-full ]; then
          if [ "${FAKE_RELEASE_EIGHT:-}" = 1 ]; then
            dry_pkgs=$EIGHT
          elif [ "${FAKE_RELEASE_SEVEN:-}" = 1 ]; then
            dry_pkgs=$SEVEN
          else
            dry_pkgs=$SIX
          fi
        fi
        echo "  sudo dnf -y upgrade --refresh $dry_pkgs plasma-fusion-full   (the metapackage pulls the new pin)"
        [ "$FAULT" != update-plan-apart ] || echo "  sudo dnf -y install plasma-fusion-extra   (new in this release)"
        echo "  sudo dnf -y versionlock add kwin kwin-common kwin-libs   (the pin again, at the new fork)"
        echo "  plasma-fusion update   (as you, in this session; it backs up first)" ;;
      *'install.sh update --yes'*) put installed full; put updated yes ;;
      *'org.kde.Shutdown logout'*)
        case $(get installed stock) in full | released-full) put running fork ;; *) put running stock ;; esac ;;
      *tty1_session*)
        if [ "$FAULT" = no-session ]; then echo 1; else bump session; fi ;;
      *'pgrep -u pf -x kwin_wayland >/dev/null'*)
        [ "$FAULT" != no-desktop ] || [ "$(get installed stock)" != gone ] ;;
      *'distro-sync'*)
        echo "distro-sync $*" >>"$PF_VM_HOME/calls"
        if [ "$FAULT" = lock-loose ]; then
          echo "Downgrading: kwin"; echo "Operation aborted by the user."
        elif [ "$FAULT" = held-without-lock ]; then
          echo "Problem: cannot install both kwin-$STOCK.x86_64 from updates and kwin-$PIN.x86_64 from @System"
          echo "Skipping packages with conflicts:"; echo "Nothing to do."
        else
          echo "Nothing to do."
        fi ;;
      'python3 -')
        n=$(bump counts)
        if [ "$FAULT" = crash ] && [ "$n" = 1 ]; then echo 1; else echo 0; fi ;;
      *LookAndFeelPackage*)
        case $(get installed stock) in
          six | full | released-full | restored) echo "LookAndFeelPackage=org.plasmafusion.dark.desktop" ;;
          gone)
            if [ "$FAULT" = theme-kept ]; then
              echo "LookAndFeelPackage=org.plasmafusion.dark.desktop"
            else
              echo "LookAndFeelPackage=org.kde.breeze.desktop"
            fi ;;
          *) echo "LookAndFeelPackage=org.kde.breeze.desktop" ;;
        esac ;;
      *'date +%s'*) echo 100 ;;
      *'is-active plasma-ksplash.service'*)
        n=$(bump splashprobe)
        case $FAULT in
          splash-stuck) echo activating ;;
          splash-deactivating) echo deactivating ;;
          splash-unreadable) exit 1 ;;
          splash-unreadable-once) if [ "$n" = 1 ]; then exit 1; else echo inactive; fi ;;
          *) echo inactive ;;
        esac ;;
      *'grep -m 1 "^PF_VERSION="'*) echo "PF_VERSION='0.7.0'" ;;
      *) exit 0 ;;
    esac ;;
esac
'''
STAMP = r'''#!/bin/sh
echo "stamp $*" >>"$PF_VM_HOME/calls"
repo=archledger/plasma-fusion-full
while [ $# -gt 1 ]; do
  case $1 in --full-repo) repo=$2; shift ;; esac
  shift
done
# FAKE_STAMP_PIN: another pin than the project's builds have (empty: none at all).
printf "PF_VERSION='0.8.0'\nPF_FULL_FEDORA='44'\nPF_FULL_REPO='%s'\nPF_FULL_PIN='%s'\n" "$repo" "${FAKE_STAMP_PIN-6.8.2-3.fc44.pf3}" >"$1"
'''
KEYS = r'''#!/usr/bin/env python3
import sys
for step in sys.argv[2:]:
    if step.startswith("shot:"):
        open(step[5:], "w").write("png")
'''
STANDIN_GH = r'''#!/usr/bin/env python3
import json
import os
import re
import sys
from pathlib import Path

log_path = Path(os.environ["PF_VM_HOME"]) / "gh-calls.jsonl"
args = sys.argv[1:]
with log_path.open("a", encoding="utf-8") as fh:
    fh.write(json.dumps(args) + "\n")

if os.environ.get("GH_FAIL_ALL") == "1":
    sys.stderr.write("gh: simulated failure\n")
    sys.exit(1)

if len(args) >= 2 and args[0] == "api":
    endpoint = next((a for a in args[1:] if a.startswith("repos/")), None)
    if endpoint and "/contents/VERSION" in endpoint:
        sys.stdout.write(os.environ.get("GH_VERSION_TEXT", "0.8.0\n"))
        sys.exit(0)
    if endpoint and "/contents/CMakeLists.txt" in endpoint:
        sys.stdout.write(os.environ.get(
            "GH_CMAKE_TEXT",
            'set(PROJECT_VERSION "6.8.2") # Handled by release scripts\n',
        ))
        sys.exit(0)
    if endpoint and "/statuses" in endpoint:
        method = ""
        if "--method" in args:
            m_idx = args.index("--method")
            method = args[m_idx + 1] if m_idx + 1 < len(args) else ""
        if method != "POST" or not re.fullmatch(
            r"repos/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/statuses/[0-9a-f]{40}",
            endpoint,
        ):
            sys.stderr.write(f"gh: invalid status endpoint {method} {endpoint}\n")
            sys.exit(1)
        fail_sha = os.environ.get("GH_FAIL_STATUS_SHA", "")
        if os.environ.get("GH_FAIL_STATUS") == "1" or (fail_sha and fail_sha in endpoint):
            sys.stderr.write(f"gh: HTTP 422 failed for {endpoint}\n")
            sys.exit(1)
        sys.stdout.write('{"state": "ok"}\n')
        sys.exit(0)

sys.stderr.write(f"unexpected gh args: {args}\n")
sys.exit(1)
'''
KWIN_SHA = "a" * 40
PF_SHA = "b" * 40
_ISOLATED_ENV_KEYS = frozenset({
    "PF_POST_STATUS",
    "PF_PUBLIC",
    "PF_FULL_REPO",
    "PF_VM_HOME",
    "PF_REL",
    "PF_FULL_FEDORA",
    "PF_FULL_PIN",
    "PLAN_REPO",
    "FAULT",
})
_ISOLATED_ENV_PREFIXES = ("PF_STATUS_", "FAKE_", "GH_")


def _clean_lane_env(
    overrides: dict[str, str] | None = None, **kw: str
) -> dict[str, str]:
    env = {
        k: v
        for k, v in os.environ.items()
        if k not in _ISOLATED_ENV_KEYS and not k.startswith(_ISOLATED_ENV_PREFIXES)
    }
    env.update(kw)
    if overrides:
        env.update(overrides)
    return env


class FullLaneTest(unittest.TestCase):
    def run_lane(self, fault, mode="fresh", env_extra=None):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            root = home / "repo/tools/tests/release-vm"
            root.mkdir(parents=True)
            for filename in [
                "fulltest.sh", "full-common.sh", "full-guest.sh",
                "full-lane-tool.py", "lane-env.sh", "crash-count.py",
            ]:
                shutil.copy2(HERE / filename, root / filename)
            (root / "vm.sh").write_text(BOUNDARY)
            (root / "vm-keys.py").write_text(KEYS)
            (home / "repo/packaging").mkdir()
            (home / "repo/packaging/stamp-installer.sh").write_text(STAMP)
            (home / "repo/packaging/stamp-installer.sh").chmod(0o755)
            (home / "vms/test").mkdir(parents=True)
            (root / "bin").mkdir()
            sleep = root / "bin/sleep"
            sleep.write_text("#!/bin/sh\nexit 0\n")
            sleep.chmod(0o755)
            gh = root / "bin/gh"
            gh.write_text(STANDIN_GH)
            gh.chmod(0o755)
            result = subprocess.run(
                ["bash", str(root / "fulltest.sh"), "test", mode],
                capture_output=True,
                text=True,
                env=_clean_lane_env(
                    env_extra,
                    PF_VM_HOME=directory,
                    PF_PUBLIC="",
                    FAULT=fault,
                    PATH=str(root / "bin") + ":" + os.environ["PATH"],
                ),
            )
            calls_file = home / "calls"
            calls = calls_file.read_text().splitlines() if calls_file.is_file() else []
            gh_log = home / "gh-calls.jsonl"
            self.gh_calls = (
                [json.loads(line) for line in gh_log.read_text().splitlines()]
                if gh_log.is_file() else []
            )
            before_login = home / "results/test-full/33-status-before-login.log"
            self.restored_status = before_login.read_text() if before_login.is_file() else ""
            self.locked = (home / "vms/test/run.qcow2").exists()
            self.preserved = list((home / "vms/test").glob("failed-full-run-*.qcow2"))
            return result, calls

    def status_posts(self):
        return [
            call for call in self.gh_calls
            if any(isinstance(arg, str) and "/statuses" in arg for arg in call)
        ]

    def rejected(self, fault, message, mode="fresh", env_extra=None):
        result, calls = self.run_lane(fault, mode, env_extra)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn(message, result.stdout)
        self.assertIn("stop", calls)
        self.assertFalse(self.locked)
        self.assertEqual(len(self.preserved), 1)
        return result

    def test_fresh_passes_and_removes_overlay(self):
        result, calls = self.run_lane("none")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("FAIL", result.stdout)
        self.assertIn("done test (full profile, fresh)", result.stdout)
        self.assertIn("status: the stock profile", result.stdout)
        self.assertNotIn("the navigation part was built against", self.restored_status)
        self.assertIn("ok   navigation: the effect stays idle and says why", result.stdout)
        self.assertIn("ok   navigation: nothing follows the gesture lock", result.stdout)
        self.assertIn("the tiler: refused, it needs the fork", result.stdout)
        self.assertIn("stop", calls)
        self.assertFalse(self.locked)
        self.assertFalse(self.preserved)

    def test_switch_passes_and_uninstalls_from_the_full_profile(self):
        result, calls = self.run_lane("none", "switch")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("FAIL", result.stdout)
        self.assertIn("stock profile: the published installer", result.stdout)
        self.assertIn("plasma-fusion is the metapackage's build: 0.8.0-1.fc44", result.stdout)
        self.assertNotIn("--full-restore", result.stdout)
        self.assertIn("plasma-fusion-full is gone: none", result.stdout)
        self.assertIn("the restore record's directory is root's alone", result.stdout)
        self.assertIn("ok   the record is where the user cannot read it, and read all the same: hidden 6.8.2-3.fc44", result.stdout)
        self.assertFalse(self.preserved)

    def test_switch_whose_record_directory_was_not_made_root_s(self):
        result = self.rejected("record-readable", "FAIL: the full profile's packages", "switch")
        self.assertIn("FAIL the record is where the user cannot read it, and read all the same: 'readable 6.8.2-3.fc44'", result.stdout)

    def test_candidates_project_reaches_the_stamp_and_the_plan(self):
        # A candidate is tested from a Copr project of its own (issue #178): the lane stamps the
        # project it is given, and the plan it checks enables exactly that one.
        cand = "archledger/plasma-fusion-full-candidates"
        result, calls = self.run_lane("none", env_extra={"PF_FULL_REPO": cand, "PLAN_REPO": cand})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("FAIL", result.stdout)
        self.assertTrue([c for c in calls if c.startswith("stamp ") and "--full-repo " + cand in c], calls)

    def test_live_project_is_stamped_by_default(self):
        result, calls = self.run_lane("none")
        self.assertTrue([c for c in calls if c.startswith("stamp ") and "--full-repo archledger/plasma-fusion-full " in c], calls)

    def test_plan_enabling_another_project_than_the_stamped_one_fails(self):
        # The candidates' project stamped, the plan naming the live one: the lane must not pass,
        # although one name is a prefix of the other.
        self.rejected("none", "the plan enables the full profile's repository",
                      env_extra={"PF_FULL_REPO": "archledger/plasma-fusion-full-candidates"})

    def test_lock_check_leaves_out_exactly_the_stamped_project(self):
        # The sync that shows the lock holding leaves the stamped project out by its whole Copr
        # repository id: a pattern that missed it would let dnf find the fork there and pass.
        cand = "archledger/plasma-fusion-full-candidates"
        for project, env in (("archledger/plasma-fusion-full", {}),
                             (cand, {"PF_FULL_REPO": cand, "PLAN_REPO": cand})):
            with self.subTest(project=project):
                result, calls = self.run_lane("none", env_extra=env)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                syncs = [c for c in calls if c.startswith("distro-sync ")]
                self.assertTrue(syncs, calls)
                owner, name = project.split("/")
                for c in syncs:
                    self.assertIn("--disablerepo='copr:copr.fedorainfracloud.org:%s:%s' " % (owner, name), c)

    def test_malformed_project_is_refused_before_a_vm_starts(self):
        for value in ("archledger", "archledger/x y", "archledger/x;reboot", "a/b/c"):
            with self.subTest(value=value), tempfile.TemporaryDirectory() as directory:
                result = subprocess.run(
                    ["bash", str(HERE / "fulltest.sh"), "test", "fresh"],
                    capture_output=True,
                    text=True,
                    env=_clean_lane_env(
                        PF_VM_HOME=directory, PF_PUBLIC="", PF_FULL_REPO=value
                    ),
                )
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertFalse((Path(directory) / "results").exists())

    def test_public_run_with_another_project_is_refused_before_a_vm_starts(self):
        # The published installer names the live project: a public run cannot test another one.
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run(
                ["bash", str(HERE / "fulltest.sh"), "test", "fresh"],
                capture_output=True,
                text=True,
                env=_clean_lane_env(
                    PF_VM_HOME=directory,
                    PF_PUBLIC="1",
                    PF_FULL_REPO="archledger/plasma-fusion-full-candidates",
                ),
            )
            self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
            self.assertFalse((Path(directory) / "results").exists())

    def test_unknown_mode_is_refused_before_a_vm_starts(self):
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run(["bash", str(HERE / "fulltest.sh"), "test", "sideways"], capture_output=True,
                                    text=True, env=_clean_lane_env(PF_VM_HOME=directory))
            self.assertEqual(result.returncode, 2)
            self.assertFalse((Path(directory) / "results").exists())

    # ---- update: from the last release's full profile to a candidate's (ADR 0001's round) ----
    CAND = {"PF_FULL_REPO": "archledger/plasma-fusion-full-candidates"}

    def test_update_passes_and_moves_the_pin_in_one_transaction(self):
        result, calls = self.run_lane("none", "update", env_extra=self.CAND)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("FAIL", result.stdout)
        self.assertIn("done test (full profile, update)", result.stdout)
        # The release, from the live project, at its own pin; its safe mode logged, not checked.
        self.assertIn("ok   kwin is the pinned fork: 6.8.1-1.fc44.pf2", result.stdout)
        self.assertIn("ok   plasma-fusion comes from the full profile's repository: "
                      "copr:copr.fedorainfracloud.org:archledger:plasma-fusion-full", result.stdout)
        self.assertIn("the release's login check: switched off: the navigation part", result.stdout)
        self.assertIn("ok   the release's project is gone: no", result.stdout)
        # The update: the new pin, locked, from the candidate's project, in one transaction.
        self.assertIn("ok   the plan: the lock off, one upgrade, the lock on", result.stdout)
        self.assertNotIn("plasma-fusion-style is the metapackage's build: 0.7.0-1.fc44", result.stdout)
        self.assertIn("ok   one rpm transaction took the update (12 packages); others: (none)", result.stdout)
        self.assertIn("ok   plasma-fusion-style is the metapackage's build: 0.8.0-1.fc44", result.stdout)
        self.assertIn("ok   plasma-fusion-style comes from the full profile's repository: "
                      "copr:copr.fedorainfracloud.org:archledger:plasma-fusion-full-candidates", result.stdout)
        self.assertIn("ok   plasma-fusion-launcherentry is the metapackage's build: 0.8.0-1.fc44", result.stdout)
        self.assertIn("ok   plasma-fusion-launcherentry comes from the full profile's repository: "
                      "copr:copr.fedorainfracloud.org:archledger:plasma-fusion-full-candidates", result.stdout)
        self.assertIn("ok   kwin is locked at the pin: 6.8.2-3.fc44.pf3", result.stdout)
        self.assertIn("ok   plasma-fusion comes from the full profile's repository: "
                      "copr:copr.fedorainfracloud.org:archledger:plasma-fusion-full-candidates", result.stdout)
        self.assertIn("ok   the restore record keeps the stock kwin: 6.8.2-3.fc44", result.stdout)
        self.assertIn("ok   the login check switched nothing off", result.stdout)
        # Back by uninstall on the full system, as in switch.
        self.assertIn("plasma-fusion-full is gone: none", result.stdout)
        self.assertNotIn("--full-restore", result.stdout)
        self.assertFalse(self.preserved)

    def test_update_from_seven_package_release_also_passes(self):
        env = {**self.CAND, "FAKE_RELEASE_SEVEN": "1"}
        result, _ = self.run_lane("none", "update", env_extra=env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("FAIL", result.stdout)
        self.assertIn("ok   plasma-fusion-style is the metapackage's build: 0.7.0-1.fc44", result.stdout)
        self.assertNotIn("plasma-fusion-launcherentry is the metapackage's build: 0.7.0-1.fc44", result.stdout)
        self.assertIn("ok   plasma-fusion-launcherentry is the metapackage's build: 0.8.0-1.fc44", result.stdout)
        self.assertIn("ok   one rpm transaction took the update (12 packages); others: (none)", result.stdout)

    def test_update_from_eight_package_release_also_passes(self):
        env = {**self.CAND, "FAKE_RELEASE_EIGHT": "1"}
        result, _ = self.run_lane("none", "update", env_extra=env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("FAIL", result.stdout)
        self.assertIn("ok   plasma-fusion-launcherentry is the metapackage's build: 0.7.0-1.fc44", result.stdout)
        self.assertIn("ok   one rpm transaction took the update (12 packages); others: (none)", result.stdout)

    def test_update_without_a_new_pin_leaves_the_kwin_packages(self):
        # A release without a new fork tag: the eight and the metapackage move, the KWin packages
        # stay in the transaction they came with.
        env = {**self.CAND, "FAKE_OLD_PIN": "6.8.2-3.fc44.pf3"}
        result, _ = self.run_lane("none", "update", env_extra=env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ok   one rpm transaction took the update (9 packages); others: (none)", result.stdout)
        self.assertIn("ok   kwin-libs stays as it was (the pin did not move): 200", result.stdout)

    def test_update_from_the_live_project_is_refused_before_a_vm_starts(self):
        # The live project holds the release the round starts from, and the published installer
        # would update nothing: update needs a candidate's project and this tree's installer.
        for env in ({}, {"PF_FULL_REPO": "archledger/plasma-fusion-full"},
                    {**self.CAND, "PF_PUBLIC": "1"}):
            with self.subTest(env=env), tempfile.TemporaryDirectory() as directory:
                result = subprocess.run(
                    ["bash", str(HERE / "fulltest.sh"), "test", "update"],
                    capture_output=True,
                    text=True,
                    env=_clean_lane_env(env, PF_VM_HOME=directory, PF_PUBLIC=""),
                )
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertFalse((Path(directory) / "results").exists())

    def test_update_s_dry_run_that_changes_something(self):
        self.rejected("update-dry-changes", "FAIL: the dry run", "update", self.CAND)

    def test_update_plan_that_keeps_the_lock(self):
        result = self.rejected("update-plan-no-unlock", "FAIL: the dry run", "update", self.CAND)
        self.assertIn("FAIL the plan: the lock off, one upgrade, the lock on: 'upgrade --refresh,versionlock add'",
                      result.stdout)

    def test_update_plan_that_installs_apart(self):
        result = self.rejected("update-plan-apart", "FAIL: the dry run", "update", self.CAND)
        self.assertIn("FAIL the plan: the lock off, one upgrade, the lock on", result.stdout)

    def test_update_in_two_transactions(self):
        result = self.rejected("update-split", "FAIL: the full profile's packages after the update", "update", self.CAND)
        self.assertIn("FAIL one rpm transaction took the update (12 packages); others: 'plasma-fusion plasma-fusion-decoration",
                      result.stdout)

    def test_update_that_leaves_kwin_at_the_old_pin(self):
        result = self.rejected("update-old-kwin", "FAIL: the full profile's packages after the update", "update", self.CAND)
        self.assertIn("FAIL kwin is the pinned fork: '6.8.1-1.fc44.pf2', expected '6.8.2-3.fc44.pf3'", result.stdout)
        self.assertIn("FAIL one rpm transaction took the update (12 packages); others: 'kwin kwin-common kwin-libs'",
                      result.stdout)

    def test_update_that_leaves_the_lock_at_the_old_pin(self):
        result = self.rejected("update-old-lock", "FAIL: the full profile's packages after the update", "update", self.CAND)
        self.assertIn("FAIL kwin is locked at the pin: '6.8.1-1.fc44.pf2'", result.stdout)

    def test_update_that_loses_the_restore_record(self):
        result = self.rejected("update-record-lost", "FAIL: the full profile's packages after the update", "update",
                               self.CAND)
        self.assertIn("FAIL the restore record keeps the stock kwin: '', expected '6.8.2-3.fc44'", result.stdout)

    def test_update_from_the_release_s_project(self):
        result = self.rejected("update-from-live", "FAIL: the full profile's packages after the update", "update",
                               self.CAND)
        self.assertIn("FAIL plasma-fusion comes from the full profile's repository: "
                      "'copr:copr.fedorainfracloud.org:archledger:plasma-fusion-full'", result.stdout)

    def test_move_that_leaves_the_release_s_project(self):
        result = self.rejected("move-leaves-live", "FAIL: the move to the candidate's project", "update", self.CAND)
        self.assertIn("FAIL the release's project is gone: 'enabled', expected 'no'", result.stdout)
        self.assertNotIn("installer: update --dry-run", result.stdout)

    def test_first_install_rejects_a_consistent_but_stale_fork(self):
        for mode in ("fresh", "switch"):
            with self.subTest(mode=mode):
                env = {"FAKE_STAMP_PIN": "6.8.2-3.fc44.pf4 6.8.2-3.fc45.pf4"}
                result, _ = self.run_lane("none", mode, env_extra=env)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("FAIL the metapackage's record names this tree's pin", result.stdout)

    def test_update_uses_the_guests_pin_from_a_two_release_installer(self):
        env = {**self.CAND, "FAKE_STAMP_PIN": "6.8.2-3.fc45.pf3 6.8.2-3.fc44.pf3"}
        result, _ = self.run_lane("none", "update", env_extra=env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("the metapackage's record names this tree's pin: 6.8.2-3.fc44.pf3", result.stdout)

    def test_update_to_another_pin_than_this_tree_s(self):
        # The project's builds pin another fork than the tree's spec: the update ends there.
        result = self.rejected("none", "FAIL: the full profile's packages after the update", "update",
                               {**self.CAND, "FAKE_STAMP_PIN": "6.8.3-1.fc44.pf1"})
        self.assertIn("FAIL the metapackage's record names this tree's pin: '6.8.2-3.fc44.pf3', expected '6.8.3-1.fc44.pf1'",
                      result.stdout)

    def test_update_whose_lock_does_not_hold(self):
        result = self.rejected("lock-loose", "FAIL: the full profile's packages after the update", "update", self.CAND)
        self.assertIn("FAIL a sync to the distribution's KWin finds nothing to do", result.stdout)

    def test_update_with_a_stamp_without_a_pin_stops_before_a_vm_starts(self):
        result, calls = self.run_lane("none", "update", env_extra={**self.CAND, "FAKE_STAMP_PIN": ""})
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("FAIL: the stamped installer names no pin to update to", result.stdout)
        self.assertNotIn("start", calls)

    def test_move_that_does_not_enable_the_candidate_s_project(self):
        result = self.rejected("move-no-enable", "FAIL: the move to the candidate's project", "update", self.CAND)
        self.assertIn("FAIL the candidate's project is enabled: 'no', expected 'enabled'", result.stdout)

    def test_move_that_takes_the_lock(self):
        result = self.rejected("move-drops-lock", "FAIL: the move to the candidate's project", "update", self.CAND)
        self.assertIn("FAIL the move changed no package, lock or record (07-packages.txt and 06-packages.txt differ)",
                      result.stdout)

    def test_update_whose_login_is_in_safe_mode(self):
        result = self.rejected("update-safe-mode", "FAIL: status on the full profile", "update", self.CAND)
        self.assertIn("FAIL the login check switched nothing off", result.stdout)

    def test_dry_run_that_changes_something(self):
        self.rejected("dry-changes", "FAIL: the dry run")

    def test_half_a_fork(self):
        result = self.rejected("half-fork", "FAIL: the full profile's packages")
        self.assertIn("FAIL kwin-common is the pinned fork", result.stdout)

    def test_set_not_locked(self):
        result = self.rejected("no-lock", "FAIL: the full profile's packages")
        self.assertIn("FAIL kwin-libs is locked at the pin", result.stdout)

    def test_stock_kwin_newer_than_the_pin_passes(self):
        # Fedora's KWin past the pin (6.8.3 against 6.8.2-pf3, #198): after the restore the parts
        # built for the pin's KWin are due for a rebuild. Navigation must not load at all.
        # A decoration built against the newer KDecoration (a full build made after the update)
        # has no note of its own.
        for mode, deco in (("fresh", None), ("fresh", "6.8.3"), ("switch", None)):
            with self.subTest(mode=mode, decoration_built_against=deco):
                env = {"FAKE_STOCK": "6.8.3-1.fc44"}
                if deco:
                    env["FAKE_DECO_BUILT"] = deco
                result, calls = self.run_lane("none", mode, env_extra=env)
                self.assertEqual(result.returncode, 0, result.stdout)
                if mode == "fresh":  # the switch lane has no restore: it uninstalls from the fork
                    # The restore has replaced KWin on disk. The session still runs the fork.
                    self.assertIn("the running KWin still advertises the fork's capabilities", self.restored_status)
                    self.assertIn("the navigation part was built against 6.8.2, KWin is 6.8.3:", self.restored_status)
                    self.assertIn("ok   status: the navigation part's rebuild note (built for the pin's KWin 6.8.2)", result.stdout)
                    self.assertIn("ok   status: no note but the rebuild notes of the parts built for KWin 6.8.2", result.stdout)
                    self.assertIn("ok   the login check switched off only navigation", result.stdout)
                    self.assertIn("ok   navigation after the restore: enabled=false loaded=false", result.stdout)
                    self.assertIn("ok   navigation: no activity in 45-kwin.log", result.stdout)

    def test_older_stock_kwin_also_keeps_navigation_off(self):
        result, _ = self.run_lane("none", env_extra={"FAKE_STOCK": "6.8.1-1.fc44", "FAKE_QUEUED": "1"})
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("ok   navigation after the restore: enabled=false loaded=false", result.stdout)

    def test_stock_needs_the_navigation_update_record_alone(self):
        for fault in ("stock-no-hold", "stock-wrong-reason", "stock-wrong-key", "stock-extra-hold"):
            with self.subTest(fault=fault):
                self.rejected(fault, "FAIL the login check switched off only navigation",
                              env_extra={"FAKE_STOCK": "6.8.3-1.fc44"})

    def test_stock_needs_both_false_answers(self):
        for fault, answer in (("stock-nav-enabled", "enabled=true loaded=false"),
                              ("stock-nav-loaded", "enabled=false loaded=true"),
                              ("stock-nav-unset", "enabled= loaded=false")):
            with self.subTest(fault=fault):
                self.rejected(fault, f"FAIL navigation after the restore: '{answer}'",
                              env_extra={"FAKE_STOCK": "6.8.3-1.fc44"})

    def test_stock_needs_successful_navigation_probes(self):
        for fault in ("stock-nav-key-failed", "stock-nav-bus-failed", "stock-nav-bad-reply"):
            with self.subTest(fault=fault):
                self.rejected(fault, "FAIL: could not check navigation after the restore",
                              env_extra={"FAKE_STOCK": "6.8.3-1.fc44"})

    def test_a_stale_build_after_the_restore_on_the_pin_s_version(self):
        # Stock KWin at the pin's version: the navigation part's record names that KWin, so a
        # rebuild note for it is wrong - only the decoration's (which compares Fedora's
        # KDecoration, #194) is allowed there.
        result = self.rejected("restored-stale-build", "FAIL: status after the restore")
        self.assertIn("the navigation part was built against 6.8.1, KWin is 6.8.2:", self.restored_status)
        self.assertIn("FAIL status: no note but the decoration part's rebuild note", result.stdout)

    def test_restored_with_a_decoration_built_against_another_kdecoration(self):
        # Fedora's KDecoration moves with Fedora's updates, independently of the pin: on a stock
        # KWin of the pin's version the decoration's rebuild note is right, and the lane passes.
        result, _ = self.run_lane("none", "fresh", env_extra={"FAKE_DECO_BUILT": "6.8.3"})
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("ok   status: no note but the decoration part's rebuild note", result.stdout)

    def test_stock_newer_without_the_navigation_rebuild_note(self):
        # Built against the pin's KWin, the navigation part is due for a rebuild on a newer stock
        # KWin: a status without that note does not see it.
        result = self.rejected("stock-newer-no-nav-note", "FAIL: status after the restore",
                               env_extra={"FAKE_STOCK": "6.8.3-1.fc44"})
        self.assertNotIn("the navigation part was built against", self.restored_status)
        self.assertIn("FAIL status: the navigation part's rebuild note (built for the pin's KWin 6.8.2)", result.stdout)

    def test_stock_newer_with_another_note(self):
        result = self.rejected("stock-newer-other-note", "FAIL: status after the restore",
                               env_extra={"FAKE_STOCK": "6.8.3-1.fc44"})
        self.assertIn("run 'plasma-fusion update' to apply this version's settings", self.restored_status)
        self.assertIn("FAIL status: no note but the rebuild notes of the parts built for KWin 6.8.2", result.stdout)

    def test_stock_newer_navigation_that_gives_the_capability_reason(self):
        result = self.rejected("stock-newer-nav-capability", "FAIL: Plasma Fusion on stock KWin after the restore",
                               env_extra={"FAKE_STOCK": "6.8.3-1.fc44"})
        self.assertIn("FAIL navigation: no activity in 42-kwin.log", result.stdout)
        self.assertIn("compositor lacks offscreen opacity capability", result.stdout)

    def test_stock_with_navigation_activity_despite_a_hold(self):
        for fault in ("stock-nav-version", "stock-nav-import", "stock-nav-runs", "stock-nav-late"):
            with self.subTest(fault=fault):
                journal = "45-kwin.log" if fault == "stock-nav-late" else "42-kwin.log"
                self.rejected(fault, f"FAIL navigation: no activity in {journal}",
                              env_extra={"FAKE_STOCK": "6.8.3-1.fc44"})

    def test_stock_needs_the_current_kwin_journal_through_the_tiler_check(self):
        for fault, message in (("stock-log-failed", "FAIL: the journal of the session's KWin could not be read"),
                               ("stock-log-incomplete", "FAIL the session's KWin journal includes the tiler")):
            with self.subTest(fault=fault):
                self.rejected(fault, message, env_extra={"FAKE_STOCK": "6.8.3-1.fc44"})

    def test_stock_rejects_a_journal_lost_after_capture(self):
        result = self.rejected("stock-log-lost", "FAIL: Plasma Fusion on stock KWin after the restore",
                               env_extra={"FAKE_STOCK": "6.8.3-1.fc44"})
        self.assertIn("ok   navigation: nothing follows the gesture lock", result.stdout)
        self.assertIn("FAIL navigation: no activity in 42-kwin.log (grep failed", result.stdout)
        self.assertNotIn("ok   navigation: no activity in 42-kwin.log", result.stdout)

    def test_seven_packages_that_are_not_the_metapackage_s_build(self):
        result = self.rejected("seven-old", "FAIL: the full profile's packages")
        self.assertIn("FAIL plasma-fusion-quicklook is the metapackage's build: '0.7.0-1.fc44'", result.stdout)

    def test_seven_packages_from_the_stock_project(self):
        # The two projects can build the same version: after a switch from the stock profile
        # the seven must still be the full project's builds, not only its version (#197).
        result = self.rejected("seven-from-stock", "FAIL: the full profile's packages")
        self.assertIn("FAIL plasma-fusion-navigation comes from the full profile's repository: "
                      "'copr:copr.fedorainfracloud.org:archledger:plasma-fusion'", result.stdout)

    def test_restore_record_with_another_kwin(self):
        result = self.rejected("record-wrong", "FAIL: the full profile's packages")
        self.assertIn("FAIL the restore record keeps the stock kwin: '6.8.1-1.fc44'", result.stdout)

    def test_set_that_holds_without_the_lock(self):
        result = self.rejected("held-without-lock", "FAIL: the full profile's packages")
        self.assertIn("FAIL the lock leaves the solver nothing to skip", result.stdout)

    def test_status_with_a_note_on_the_full_profile(self):
        result = self.rejected("status-note", "FAIL: status on the full profile")
        self.assertIn("FAIL status: no note", result.stdout)

    def test_no_new_session_after_the_logout(self):
        result = self.rejected("no-session", "FAIL: no new session on tty1 after the logout")
        self.assertNotIn("the gated features on the fork", result.stdout)

    def test_no_desktop_after_the_uninstall(self):
        result = self.rejected("no-desktop", "FAIL: no Plasma session came up")
        self.assertNotIn("the previous desktop is back", result.stdout)

    def test_journal_that_cannot_be_read(self):
        self.rejected("kwinlog-fails", "FAIL: the journal of the session's KWin could not be read")

    def test_switcher_that_lands_on_no_test_window(self):
        result = self.rejected("switcher-elsewhere", "FAIL: the full profile's session")
        self.assertIn("FAIL the switcher did not switch to a test window", result.stdout)

    def test_restore_plan_that_names_another_kwin(self):
        result = self.rejected("plan-other-kwin", "FAIL: the stock KWin after --full-restore")
        self.assertIn("FAIL the plan names the recorded stock KWin", result.stdout)

    def test_lock_list_that_cannot_be_read(self):
        result = self.rejected("locklist-failed", "FAIL: the stock KWin after --full-restore")
        self.assertIn("FAIL the lock list could be read: 'failed'", result.stdout)

    def test_uninstall_that_leaves_a_package(self):
        result = self.rejected("uninstall-keeps-package", "FAIL: the uninstall")
        self.assertIn("FAIL plasma-fusion-settings: '0.8.0-1.fc44', expected 'none'", result.stdout)

    def test_uninstall_that_leaves_the_theme(self):
        result = self.rejected("theme-kept", "FAIL: the uninstall")
        self.assertIn("FAIL the previous desktop is back", result.stdout)

    def test_repository_that_is_switched_off(self):
        result = self.rejected("repo-disabled", "FAIL: the full profile's packages")
        self.assertIn("FAIL the full profile's repository is enabled: 'disabled'", result.stdout)

    def test_restore_that_leaves_the_repository_behind(self):
        result = self.rejected("restore-leaves-repo", "FAIL: the stock KWin after --full-restore")
        self.assertIn("FAIL the full profile's repository is gone: 'disabled'", result.stdout)

    def test_lock_that_does_not_hold(self):
        result = self.rejected("lock-loose", "FAIL: the full profile's packages")
        self.assertIn("FAIL a sync to the distribution's KWin finds nothing to do", result.stdout)

    def test_status_that_does_not_see_the_fork(self):
        result = self.rejected("status-blind", "FAIL: status on the full profile")
        self.assertIn("FAIL status: offscreen opacity, version 1", result.stdout)
        self.assertIn("FAIL status: no note", result.stdout)

    def test_idle_navigation_on_the_fork(self):
        result = self.rejected("nav-idle", "FAIL: the full profile's session")
        self.assertIn("FAIL navigation: the effect is not idle", result.stdout)

    def test_switcher_that_does_not_switch(self):
        result = self.rejected("switcher", "FAIL: the full profile's session")
        self.assertIn("FAIL the switcher did not switch", result.stdout)

    def test_tiler_without_a_session(self):
        result = self.rejected("tiler", "FAIL: the full profile's session")
        self.assertIn("FAIL the tiler: a session on the fork", result.stdout)

    def test_crash_on_the_full_profile(self):
        result = self.rejected("crash", "FAIL: the full profile's session")
        self.assertIn("FAIL crashes on the full profile", result.stdout)

    def test_restore_that_leaves_the_fork(self):
        result = self.rejected("restore-keeps-fork", "FAIL: the stock KWin after --full-restore")
        self.assertIn("FAIL kwin is the recorded stock one", result.stdout)

    def test_restore_that_takes_the_packages(self):
        result = self.rejected("restore-takes-seven", "FAIL: the stock KWin after --full-restore")
        self.assertIn("FAIL plasma-fusion-navigation", result.stdout)

    def test_status_that_takes_the_restored_session_for_a_fork_by_hand(self):
        result = self.rejected("status-by-hand", "FAIL: the stock KWin after --full-restore")
        self.assertIn("FAIL status: the session still runs the KWin from before", result.stdout)
        self.assertIn("FAIL status: not taken for a fork installed by hand", result.stdout)

    def test_fallback_that_is_not_one(self):
        result = self.rejected("stock-nav-runs", "FAIL: Plasma Fusion on stock KWin after the restore")
        self.assertIn("FAIL navigation: the effect stays idle and says why", result.stdout)
        self.assertIn("FAIL navigation: nothing follows the gesture lock", result.stdout)

    def test_uninstall_that_leaves_the_lock(self):
        result = self.rejected("uninstall-leaves-lock", "FAIL: the uninstall")
        self.assertIn("FAIL kwin is not locked", result.stdout)

    def test_start_up_that_does_not_end(self):
        # The splash still up: the session's start-up has not ended, and no check runs in it.
        result = self.rejected("splash-stuck", "FAIL: the session's start-up did not end (the splash still activating after 90 s)")
        self.assertNotIn("screenshot 01-stock", result.stdout)

    def test_start_up_that_is_still_ending(self):
        # Only inactive or failed is the end: a splash still deactivating is not.
        result = self.rejected("splash-deactivating", "FAIL: the session's start-up did not end (the splash still deactivating after 90 s)")
        self.assertNotIn("screenshot 01-stock", result.stdout)

    def test_start_up_state_that_cannot_be_read(self):
        # No state read is no end of the start-up: the lane does not go on.
        result = self.rejected("splash-unreadable", "FAIL: the session's start-up state could not be read")
        self.assertNotIn("screenshot 01-stock", result.stdout)

    def test_start_up_state_read_again_after_a_failed_probe(self):
        # A probe that failed once (ssh, the user's service manager) is no end: the next one is.
        result, _ = self.run_lane("splash-unreadable-once")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("FAIL", result.stdout)

    def test_vm_that_does_not_come_up(self):
        self.rejected("wait", "FAIL: the VM did not come up")

    def test_default_run_never_calls_gh(self):
        result, _ = self.run_lane("none", "fresh")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.gh_calls, [])

    def test_post_status_requires_valid_commits_before_vm_starts(self):
        valid = {
            "PF_POST_STATUS": "1",
            "PF_STATUS_KWIN_COMMIT": KWIN_SHA,
            "PF_STATUS_PF_COMMIT": PF_SHA,
        }
        bad_envs = [
            ("missing_kwin", {"PF_POST_STATUS": "1", "PF_STATUS_PF_COMMIT": PF_SHA}),
            ("missing_pf", {"PF_POST_STATUS": "1", "PF_STATUS_KWIN_COMMIT": KWIN_SHA}),
            ("short_kwin", {**valid, "PF_STATUS_KWIN_COMMIT": "a" * 39}),
            ("upper_pf", {**valid, "PF_STATUS_PF_COMMIT": "B" * 40}),
            ("non_hex_kwin", {**valid, "PF_STATUS_KWIN_COMMIT": "g" * 40}),
            ("bad_kwin_repo", {**valid, "PF_STATUS_KWIN_REPO": "archledger"}),
            ("bad_kwin_repo_dots", {**valid, "PF_STATUS_KWIN_REPO": "../kwin"}),
            ("bad_pf_repo", {**valid, "PF_STATUS_PF_REPO": "a/b/c"}),
            ("bad_post_status", {**valid, "PF_POST_STATUS": "2"}),
            ("http_url", {**valid, "PF_STATUS_URL": "http://example.org/runs/1"}),
            ("file_url", {**valid, "PF_STATUS_URL": "file:///tmp/run"}),
            ("empty_host_url", {**valid, "PF_STATUS_URL": "https://"}),
            ("userinfo_url", {**valid, "PF_STATUS_URL": "https://user:pass@example.org/runs/1"}),
            ("whitespace_url", {**valid, "PF_STATUS_URL": "https://example.org/runs/1 bad"}),
        ]
        for label, extra in bad_envs:
            with self.subTest(case=label), tempfile.TemporaryDirectory() as directory:
                bin_dir = Path(directory) / "bin"
                bin_dir.mkdir()
                gh = bin_dir / "gh"
                gh.write_text("#!/bin/sh\nexit 0\n")
                gh.chmod(0o755)
                result = subprocess.run(
                    ["bash", str(HERE / "fulltest.sh"), "test", "fresh"],
                    capture_output=True,
                    text=True,
                    env=_clean_lane_env(
                        extra,
                        PF_VM_HOME=directory,
                        PF_PUBLIC="",
                        PATH=f"{bin_dir}:{os.environ['PATH']}",
                    ),
                )
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertFalse((Path(directory) / "results").exists())

        with self.subTest(case="missing_gh"), tempfile.TemporaryDirectory() as directory:
            no_gh_bin = Path(directory) / "nogh"
            no_gh_bin.mkdir()
            dirname_bin = shutil.which("dirname")
            if dirname_bin:
                (no_gh_bin / "dirname").symlink_to(dirname_bin)
            result = subprocess.run(
                ["/bin/bash", str(HERE / "fulltest.sh"), "test", "fresh"],
                capture_output=True,
                text=True,
                env={
                    "HOME": directory,
                    "PF_VM_HOME": directory,
                    "PF_PUBLIC": "",
                    "PATH": str(no_gh_bin),
                    **valid,
                },
            )
            self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
            self.assertFalse((Path(directory) / "results").exists())

    def test_post_status_posts_success_after_version_cross_check(self):
        env = {
            "PF_POST_STATUS": "1",
            "PF_STATUS_KWIN_COMMIT": KWIN_SHA,
            "PF_STATUS_PF_COMMIT": PF_SHA,
            "PF_STATUS_URL": "https://github.com/archledger/plasma-fusion/actions/runs/42?a=1#s",
        }
        result, _ = self.run_lane("none", "fresh", env_extra=env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse(self.locked)
        self.assertFalse(self.preserved)
        posts = self.status_posts()
        self.assertEqual(len(posts), 2, self.gh_calls)
        self.assertEqual(
            posts[0][0:4],
            ["api", "--method", "POST", f"repos/archledger/kwin/statuses/{KWIN_SHA}"],
        )
        self.assertEqual(
            posts[1][0:4],
            ["api", "--method", "POST",
             f"repos/archledger/plasma-fusion/statuses/{PF_SHA}"],
        )
        for post in posts:
            self.assertIn("state=success", post)
            self.assertIn("context=full-profile/fedora", post)
            self.assertIn(f"target_url={env['PF_STATUS_URL']}", post)
            desc_args = [a for a in post if a.startswith("description=")]
            self.assertEqual(len(desc_args), 1)
            desc = desc_args[0].split("=", 1)[1]
            self.assertLessEqual(len(desc), 140)
            self.assertIn("6.8.2-3.fc44.pf3", desc)
            self.assertIn("0.8.0-1.fc44", desc)

        env_update = {
            **self.CAND,
            "PF_POST_STATUS": "1",
            "PF_STATUS_KWIN_REPO": "custom/kwin",
            "PF_STATUS_PF_REPO": "custom/plasma-fusion",
            "PF_STATUS_KWIN_COMMIT": KWIN_SHA,
            "PF_STATUS_PF_COMMIT": PF_SHA,
        }
        res_up, _ = self.run_lane("none", "update", env_extra=env_update)
        self.assertEqual(res_up.returncode, 0, res_up.stdout + res_up.stderr)
        posts_up = self.status_posts()
        self.assertEqual(len(posts_up), 2, self.gh_calls)
        self.assertEqual(posts_up[0][3], f"repos/custom/kwin/statuses/{KWIN_SHA}")
        self.assertEqual(
            posts_up[1][3],
            f"repos/custom/plasma-fusion/statuses/{PF_SHA}",
        )
        for post in posts_up:
            self.assertFalse(any(a.startswith("target_url=") for a in post))

    def test_post_status_version_mismatch_fails_without_posting(self):
        base_env = {
            "PF_POST_STATUS": "1",
            "PF_STATUS_KWIN_COMMIT": KWIN_SHA,
            "PF_STATUS_PF_COMMIT": PF_SHA,
        }
        for label, extra in (
            ("wrong_version", {"GH_VERSION_TEXT": "0.7.0\n"}),
            ("wrong_project_version", {"GH_CMAKE_TEXT": 'set(PROJECT_VERSION "6.8.1")\n'}),
        ):
            with self.subTest(case=label):
                result, calls = self.run_lane("none", "fresh", env_extra={**base_env, **extra})
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("stop", calls)
                self.assertFalse(self.locked)
                self.assertEqual(len(self.preserved), 1)
                self.assertTrue(self.gh_calls)
                self.assertEqual(self.status_posts(), [])

    def test_post_status_pre_arming_failure_posts_nothing(self):
        env = {
            "PF_POST_STATUS": "1",
            "PF_STATUS_KWIN_COMMIT": KWIN_SHA,
            "PF_STATUS_PF_COMMIT": PF_SHA,
        }
        for fault in ("wait", "half-fork"):
            with self.subTest(fault=fault):
                result, calls = self.run_lane(fault, "fresh", env_extra=env)
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("stop", calls)
                self.assertFalse(self.locked)
                self.assertEqual(len(self.preserved), 1)
                self.assertEqual(self.status_posts(), [])

    def test_post_status_post_arming_failure_posts_failure(self):
        env = {
            "PF_POST_STATUS": "1",
            "PF_STATUS_KWIN_COMMIT": KWIN_SHA,
            "PF_STATUS_PF_COMMIT": PF_SHA,
        }
        for fault in ("switcher", "crash"):
            with self.subTest(fault=fault):
                result, calls = self.run_lane(fault, "fresh", env_extra=env)
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("stop", calls)
                self.assertFalse(self.locked)
                self.assertEqual(len(self.preserved), 1)
                posts = self.status_posts()
                self.assertEqual(len(posts), 2, self.gh_calls)
                for post in posts:
                    self.assertIn("state=failure", post)
                    self.assertIn("context=full-profile/fedora", post)

    def test_post_status_api_error_fails_passing_run(self):
        base_env = {
            "PF_POST_STATUS": "1",
            "PF_STATUS_KWIN_COMMIT": KWIN_SHA,
            "PF_STATUS_PF_COMMIT": PF_SHA,
        }
        for label, extra in (
            ("all_fail", {"GH_FAIL_STATUS": "1"}),
            ("partial_fail", {"GH_FAIL_STATUS_SHA": PF_SHA}),
        ):
            with self.subTest(case=label):
                result, calls = self.run_lane("none", "fresh", env_extra={**base_env, **extra})
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("stop", calls)
                self.assertFalse(self.locked)
                self.assertNotIn("done test (full profile, fresh)", result.stdout)
                self.assertIn("FAIL: could not post commit status", result.stdout)

    def test_full_guest_gesturelock_accepts_usr_lib_and_windows_falls_back_to_systemsettings(self):
        guest = HERE / "full-guest.sh"
        with tempfile.TemporaryDirectory() as directory:
            tmp = Path(directory)
            libexec = tmp / "libexec"
            lib = tmp / "lib"
            fake_bin = tmp / "bin"
            libexec.mkdir()
            lib.mkdir()
            fake_bin.mkdir()
            log_file = tmp / "guest.log"

            def make_exe(path, body):
                path.write_text(body)
                path.chmod(0o755)

            make_exe(fake_bin / "sleep", "#!/bin/sh\nexit 0\n")
            make_exe(
                fake_bin / "kwriteconfig6",
                '#!/bin/sh\necho "kwriteconfig6 $*" >>"$GUEST_TEST_LOG"\n',
            )
            make_exe(
                fake_bin / "id",
                '#!/bin/sh\necho 1000\n',
            )
            for cmd in ("setsid", "pgrep", "pkill"):
                make_exe(
                    fake_bin / cmd,
                    f'#!/bin/sh\necho "{cmd} $*" >>"$GUEST_TEST_LOG"\n',
                )
            for app in ("konsole", "dolphin", "systemsettings"):
                make_exe(fake_bin / app, "#!/bin/sh\nexit 0\n")

            lib_writer = lib / "plasma-fusion-config-write"
            make_exe(
                lib_writer,
                '#!/bin/sh\necho "lib-writer $*" >>"$GUEST_TEST_LOG"\n',
            )
            base_env = {
                "PATH": str(fake_bin),
                "PF_CONFIG_WRITE_DIRS": f"{libexec}:{lib}",
                "GUEST_TEST_LOG": str(log_file),
            }

            res_lib = subprocess.run(
                ["/bin/bash", str(guest), "gesturelock"],
                capture_output=True, text=True, env=base_env,
            )
            self.assertEqual(res_lib.returncode, 0, res_lib.stderr)
            self.assertEqual(
                log_file.read_text().splitlines(),
                [
                    "lib-writer --file plasmafusionrc --group Tablet --key GestureLock true",
                    "lib-writer --file plasmafusionrc --group Tablet --key GestureLock false",
                    "kwriteconfig6 --file plasmafusionrc --group Tablet --key GestureLock --delete",
                ],
            )

            # A directory named plasma-fusion-config-write must be skipped rather than executed.
            log_file.unlink()
            dir_writer = libexec / "plasma-fusion-config-write"
            dir_writer.mkdir()
            res_skip_dir = subprocess.run(
                ["/bin/bash", str(guest), "gesturelock"],
                capture_output=True, text=True, env=base_env,
            )
            self.assertEqual(res_skip_dir.returncode, 0, res_skip_dir.stderr)
            self.assertEqual(
                log_file.read_text().splitlines()[0],
                "lib-writer --file plasmafusionrc --group Tablet --key GestureLock true",
            )
            dir_writer.rmdir()

            log_file.unlink()
            libexec_writer = libexec / "plasma-fusion-config-write"
            make_exe(
                libexec_writer,
                '#!/bin/sh\necho "libexec-writer $*" >>"$GUEST_TEST_LOG"\n',
            )
            res_libexec = subprocess.run(
                ["/bin/bash", str(guest), "gesturelock"],
                capture_output=True, text=True, env=base_env,
            )
            self.assertEqual(res_libexec.returncode, 0, res_libexec.stderr)
            self.assertEqual(
                log_file.read_text().splitlines()[0],
                "libexec-writer --file plasmafusionrc --group Tablet --key GestureLock true",
            )

            log_file.unlink()
            empty_dir = tmp / "empty"
            empty_dir.mkdir()
            res_missing = subprocess.run(
                ["/bin/bash", str(guest), "gesturelock"],
                capture_output=True, text=True,
                env={**base_env, "PF_CONFIG_WRITE_DIRS": str(empty_dir)},
            )
            self.assertNotEqual(res_missing.returncode, 0)
            self.assertFalse(log_file.exists())

            res_win = subprocess.run(
                ["/bin/bash", str(guest), "windows"],
                capture_output=True, text=True, env=base_env,
            )
            self.assertEqual(res_win.returncode, 0, res_win.stderr)
            res_close = subprocess.run(
                ["/bin/bash", str(guest), "close"],
                capture_output=True, text=True, env=base_env,
            )
            self.assertEqual(res_close.returncode, 0, res_close.stderr)
            self.assertEqual(
                log_file.read_text().splitlines(),
                [
                    "setsid -f konsole",
                    "setsid -f dolphin",
                    "setsid -f systemsettings",
                    "pgrep -u 1000 -x konsole",
                    "pgrep -u 1000 -x dolphin",
                    "pgrep -u 1000 -x systemsettings",
                    "pkill -u 1000 -x konsole",
                    "pkill -u 1000 -x dolphin",
                    "pkill -u 1000 -x systemsettings",
                ],
            )

            log_file.unlink()
            make_exe(fake_bin / "kwrite", "#!/bin/sh\nexit 0\n")
            res_kw_win = subprocess.run(
                ["/bin/bash", str(guest), "windows"],
                capture_output=True, text=True, env=base_env,
            )
            self.assertEqual(res_kw_win.returncode, 0, res_kw_win.stderr)
            res_kw_close = subprocess.run(
                ["/bin/bash", str(guest), "close"],
                capture_output=True, text=True, env=base_env,
            )
            self.assertEqual(res_kw_close.returncode, 0, res_kw_close.stderr)
            self.assertEqual(
                log_file.read_text().splitlines(),
                [
                    "setsid -f konsole",
                    "setsid -f dolphin",
                    "setsid -f kwrite",
                    "pgrep -u 1000 -x konsole",
                    "pgrep -u 1000 -x dolphin",
                    "pgrep -u 1000 -x kwrite",
                    "pkill -u 1000 -x konsole",
                    "pkill -u 1000 -x dolphin",
                    "pkill -u 1000 -x kwrite",
                ],
            )

    def test_full_common_supports_strict_mode_and_systemsettings_switcher(self):
        common = HERE / "full-common.sh"
        self.assertTrue(common.is_file(), f"missing {common}")
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            vm_dir = home / "vm"
            out_dir = home / "out"
            vm_dir.mkdir()
            out_dir.mkdir()
            (home / "vms/archvm").mkdir(parents=True)
            (home / "vms/archvm/run.qcow2").write_text("overlay")
            (vm_dir / "vm-keys.py").write_text(KEYS)
            (vm_dir / "crash-count.py").write_text("print(0)\n")
            (vm_dir / "vm.sh").write_text(
                r'''#!/bin/bash
set -eu
cmd=$1; name=$2; shift 2
case $cmd in
  stop | shot) exit 0 ;;
  ssh)
    case "$*" in
      *'pgrep -u pf -x plasmashell >/dev/null && pgrep -u pf -x kwin_wayland >/dev/null'*) exit 0 ;;
      *'is-active plasma-ksplash.service'*)
        n=$(cat "$PF_VM_HOME/sp" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" >"$PF_VM_HOME/sp"
        if [ "$n" = 1 ]; then exit 1; fi
        echo inactive
        exit 3 ;;
      *tty1_session*)
        n=$(cat "$PF_VM_HOME/ses" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" >"$PF_VM_HOME/ses"
        echo "$n"
        exit 1 ;;
      *'full-guest.sh active'*)
        n=$(cat "$PF_VM_HOME/act" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" >"$PF_VM_HOME/act"
        if [ "$n" = 1 ]; then echo org.kde.konsole; else echo systemsettings; fi ;;
      *'plasmafusion-placement: tiling'*) exit 1 ;;
      *'sudo -n python3 -'*) echo 0 ;;
      *) exit 0 ;;
    esac ;;
esac
'''
            )
            script = f'''
set -euo pipefail
HERE={vm_dir!s}
H={home!s}
name=archvm
OUT={out_dir!s}
mode=fresh
FAIL_OVERLAY_PREFIX=failed-arch-full-run
LANE_LABEL="Arch full profile"
CRASH_SUDO=1
on_cleanup_status() {{ echo "hook:$1" >>"$OUT/steps.log"; }}
. {common!s}
wait_plasma
relogin
switcher 01-arch
tiler 02-arch
crashes "on Arch"
phase "strict check"
cleanup_vm 1
'''
            bin_dir = home / "bin"
            bin_dir.mkdir()
            sleep = bin_dir / "sleep"
            sleep.write_text("#!/bin/sh\nexit 0\n")
            sleep.chmod(0o755)
            res = subprocess.run(
                ["bash", "-c", script],
                capture_output=True,
                text=True,
                env=_clean_lane_env(
                    PF_VM_HOME=directory,
                    PATH=f"{bin_dir}:{os.environ['PATH']}",
                ),
            )
            self.assertEqual(res.returncode, 1, res.stdout + res.stderr)
            log_text = (out_dir / "steps.log").read_text()
            self.assertIn("ok   the switcher went from org.kde.konsole to systemsettings", log_text)
            self.assertIn("ok   crashes on Arch: 0", log_text)
            self.assertIn("hook:1", log_text)
            self.assertTrue(list((home / "vms/archvm").glob("failed-arch-full-run-*.qcow2")))

    def test_full_common_cleanup_and_relogin_hardening(self):
        common = HERE / "full-common.sh"
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            vm_dir = home / "vm"
            out_dir = home / "out"
            vm_dir.mkdir()
            out_dir.mkdir()
            (home / "vms/archvm").mkdir(parents=True)
            (home / "vms/archvm/run.qcow2").write_text("overlay")
            (vm_dir / "vm.sh").write_text(
                r'''#!/bin/bash
set -eu
cmd=$1; name=$2; shift 2
case $cmd in
  stop)
    [ "${FAKE_STOP_FAIL:-0}" != 1 ]
    ;;
  ssh)
    case "$*" in
      *tty1_session*)
        n=$(cat "$PF_VM_HOME/ses" 2>/dev/null || echo 0)
        n=$((n + 1))
        echo "$n" >"$PF_VM_HOME/ses"
        if [ "${FAKE_EMPTY_BEFORE:-0}" = 1 ]; then
          exit 0
        fi
        if [ "${FAKE_RETRY_BEFORE:-0}" = 1 ] && [ "$n" -le 2 ]; then
          exit 0
        fi
        if [ "${FAKE_RETRY_BEFORE:-0}" = 1 ]; then
          echo $((n - 2))
        else
          echo "$n"
        fi
        ;;
      *'org.kde.Shutdown logout'*)
        echo logout >>"$PF_VM_HOME/ssh-log"
        ;;
      *'pgrep -u pf -x plasmashell >/dev/null && pgrep -u pf -x kwin_wayland >/dev/null'*)
        exit 0
        ;;
      *'is-active plasma-ksplash.service'*)
        echo inactive
        ;;
    esac ;;
esac
'''
            )
            bin_dir = home / "bin"
            bin_dir.mkdir()
            sleep = bin_dir / "sleep"
            sleep.write_text("#!/bin/sh\nexit 0\n")
            sleep.chmod(0o755)
            # Fail mv only when FAKE_MV_FAIL=1 (works even as root UID 0).
            mv_wrap = bin_dir / "mv"
            real_mv = shutil.which("mv") or "/bin/mv"
            mv_wrap.write_text(
                f"#!/bin/sh\n"
                f"if [ \"${{FAKE_MV_FAIL:-0}}\" = 1 ]; then exit 1; fi\n"
                f"exec {real_mv} \"$@\"\n"
            )
            mv_wrap.chmod(0o755)

            def run_common(snippet: str, extra: dict[str, str] | None = None):
                script = f'''
set -euo pipefail
HERE={vm_dir!s}
H={home!s}
name=archvm
OUT={out_dir!s}
mode=fresh
on_cleanup_status() {{ echo "hook:$1" >>"$OUT/steps.log"; }}
. {common!s}
{snippet}
'''
                return subprocess.run(
                    ["bash", "-c", script],
                    capture_output=True,
                    text=True,
                    env=_clean_lane_env(
                        PF_VM_HOME=directory,
                        PATH=f"{bin_dir}:{os.environ['PATH']}",
                        **(extra or {}),
                    ),
                )

            # 1) vm stop failing during cleanup_vm 0 sets status=1 and still invokes hook:1.
            (out_dir / "steps.log").write_text("")
            res_stop = run_common("cleanup_vm 0", {"FAKE_STOP_FAIL": "1"})
            self.assertEqual(res_stop.returncode, 1, res_stop.stdout + res_stop.stderr)
            log_stop = (out_dir / "steps.log").read_text()
            self.assertIn("FAIL: could not stop the VM during cleanup", log_stop)
            self.assertIn("hook:1", log_stop)
            self.assertNotIn("hook:0", log_stop)

            # 2) mv failing during cleanup_vm 1 still invokes hook:1 and exits 1.
            (out_dir / "steps.log").write_text("")
            (home / "vms/archvm/run.qcow2").write_text("overlay")
            res_mv = run_common("cleanup_vm 1", {"FAKE_MV_FAIL": "1"})
            self.assertEqual(res_mv.returncode, 1, res_mv.stdout + res_mv.stderr)
            log_mv = (out_dir / "steps.log").read_text()
            self.assertIn("FAIL: could not preserve failed overlay", log_mv)
            self.assertIn("hook:1", log_mv)

            # 3) relogin retries empty tty1_session baseline and succeeds once readable.
            (out_dir / "steps.log").write_text("")
            (home / "ses").unlink(missing_ok=True)
            res_retry = run_common("relogin", {"FAKE_RETRY_BEFORE": "1"})
            self.assertEqual(res_retry.returncode, 0, res_retry.stdout + res_retry.stderr)
            self.assertIn("relogin: session 1 -> 2", (out_dir / "steps.log").read_text())

            # 4) relogin fails before logout if tty1_session stays empty.
            (out_dir / "steps.log").write_text("")
            (home / "ses").unlink(missing_ok=True)
            (home / "ssh-log").unlink(missing_ok=True)
            res_empty = run_common("relogin", {"FAKE_EMPTY_BEFORE": "1"})
            self.assertEqual(res_empty.returncode, 1, res_empty.stdout + res_empty.stderr)
            self.assertIn(
                "FAIL: could not read current tty1 session before logout",
                (out_dir / "steps.log").read_text(),
            )
            self.assertFalse((home / "ssh-log").exists())

    def test_clean_lane_env_strips_inherited_post_status_and_preserves_overrides(self):
        inherited = {
            "PF_POST_STATUS": "1",
            "PF_STATUS_KWIN_COMMIT": KWIN_SHA,
            "PF_STATUS_PF_COMMIT": PF_SHA,
            "PF_STATUS_URL": "https://example.invalid/run/1",
            "PF_PUBLIC": "1",
            "FAKE_STOCK": "9.9.9-1.fc44",
            "GH_FAIL_STATUS": "1",
            "UNRELATED_ENV": "keep-me",
        }
        with mock.patch.dict(os.environ, inherited, clear=False):
            stripped = _clean_lane_env()
            self.assertNotIn("PF_POST_STATUS", stripped)
            self.assertNotIn("PF_STATUS_KWIN_COMMIT", stripped)
            self.assertNotIn("PF_STATUS_PF_COMMIT", stripped)
            self.assertNotIn("PF_STATUS_URL", stripped)
            self.assertNotIn("PF_PUBLIC", stripped)
            self.assertNotIn("FAKE_STOCK", stripped)
            self.assertNotIn("GH_FAIL_STATUS", stripped)
            self.assertEqual(stripped["UNRELATED_ENV"], "keep-me")

            preserved = _clean_lane_env(
                {
                    "PF_POST_STATUS": "1",
                    "PF_STATUS_KWIN_COMMIT": PF_SHA,
                    "FAKE_STOCK": "6.8.3-1.fc44",
                },
                PF_PUBLIC="",
            )
            self.assertEqual(preserved["PF_POST_STATUS"], "1")
            self.assertEqual(preserved["PF_STATUS_KWIN_COMMIT"], PF_SHA)
            self.assertEqual(preserved["FAKE_STOCK"], "6.8.3-1.fc44")
            self.assertEqual(preserved["PF_PUBLIC"], "")


if __name__ == "__main__":
    unittest.main()
