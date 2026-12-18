#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# arch-repo-trial.sh VM install|update SERVER KEY_URL FPR SET
# For throwaway sets, keep the overlay running between install and update. Pass the candidates
# Server, trial-key-SET.asc URL and the fingerprint from the publish job for each set.
# arch-repo-trial.sh --repo-key VM install SERVER SET
# Use the reviewed checkout's repository key on a fresh overlay. Start both kinds of trial
# with the AUR's stock 0.9.1.
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=packaging/arch/full-repo/recipe-read.sh
source "$here/../../../packaging/arch/full-repo/recipe-read.sh"

usage() { sed -n '5,10s/^# //p' "$0"; }
fail() { echo "arch-repo-trial: $*" >&2; exit 1; }
if [[ ${1-} == --help ]]; then usage; exit 0; fi
if [[ ${1-} == --repo-key ]]; then
  if [[ $# != 5 || $3 != install ]]; then usage >&2; exit 2; fi
  vm=$2 mode=$3 server=$4 target=$5
else
  if (( $# != 6 )); then usage >&2; exit 2; fi
  vm=$1 mode=$2 server=$3 key_url=$4 fpr=$5 target=$6
fi
repo=plasma-fusion-full-candidates
[[ $vm =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] || fail "invalid VM name"
[[ $mode == install || $mode == update ]] || fail "expected install or update"
[[ $target =~ ^[1-9][0-9]{2,}$ && $target != 100 ]] || fail "expected a set above 100"
[[ $server =~ ^https://[a-zA-Z0-9._/-]+/releases/download/candidates$ ]] ||
  fail "expected the candidates Server"
if [[ $1 != --repo-key ]]; then
  [[ $key_url == "$server/trial-key-$target.asc" ]] || fail "wrong key URL for set $target"
  [[ $fpr =~ ^[A-F0-9]{40}$ ]] || fail "expected the full trial key fingerprint"
fi

# Starting another run would replace the install we need to update. A leftover run.qcow2
# alone is not proof that the running VM is using it rather than the provisioned base.
dir=${PF_VM_HOME:-$HOME/pf-vm}/vms/$vm
on_overlay() {
  local pid fd
  pid=$(cat "$dir/qemu.pid") || return 1
  [[ $pid =~ ^[0-9]+$ && -f $dir/run.qcow2 ]] || return 1
  for fd in /proc/"$pid"/fd/*; do
    if [[ $fd -ef $dir/run.qcow2 ]]; then return 0; fi
  done
  return 1
}
on_overlay || fail "$vm is not running on its trial overlay"
guest() { bash "$here/vm.sh" ssh "$vm" "LC_ALL=C $*"; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

if [[ $1 == --repo-key ]]; then
  # shellcheck source=tools/tests/packages/arch-repo-key.sh
  source "$here/../packages/arch-repo-key.sh"
  fpr=$(arch_repo_key "$tmp")
  for asset in "$repo.db" "$repo.db.sig"; do
    curl -q -fsSL --proto '=https' -- "$server/$asset" >"$tmp/$asset"
  done
  # VALIDSIG also accompanies expired and revoked signatures. Require one good binary signature.
  GNUPGHOME="$tmp" gpg --no-options --batch --no-autostart --status-fd 1 \
    --verify "$tmp/$repo.db.sig" "$tmp/$repo.db" |
    awk -v pin="$fpr" '
      $1 == "[GNUPG:]" && $2 == "NEWSIG" { count++ }
      $1 == "[GNUPG:]" && $2 == "GOODSIG" { good++ }
      $1 == "[GNUPG:]" && $2 == "VALIDSIG" && $11 == "00" && $12 == pin { valid++ }
      END { if (count != 1 || good != 1 || valid != 1) exit 1 }
    ' || fail "invalid candidates database signature"
else
  # Inspect and import the same bytes. A subkey fingerprint or one match in a bundle is not
  # the one public key the publish job identified through its log.
  curl -q -fsSL --proto '=https' -- "$key_url" >"$tmp/key"
  actual=$(GNUPGHOME="$tmp" gpg --batch --no-autostart --show-keys --with-colons "$tmp/key" |
    awk -F: '
      $1 == "pub" { count++; primary = 1 }
      $1 == "sec" || $1 == "ssb" { exit 1 }
      $1 == "sub" { primary = 0 }
      $1 == "fpr" && primary { print $10; primary = 0 }
      END { if (count != 1) exit 1 }
    ') || fail "cannot read one public key at $key_url"
  [[ $actual == "$fpr" ]] || fail "the key at $key_url is $actual, not $fpr"
fi

hook=/usr/share/libalpm/hooks/plasma-fusion-rebuild.hook
script=/usr/share/libalpm/scripts/plasma-fusion-rebuild
rebuild_files() { guest find /usr/share/libalpm -path "$hook" -o -path "$script"; }
seven=(plasma-fusion plasma-fusion-{decoration,settings,navigation,quicklook,copytext,style})
eight=("${seven[@]}" plasma-fusion-launcherentry)
check_fusion() {
  local rel=$1 allow_legacy=0 name version
  shift
  if [[ ${1:-} == --allow-legacy ]]; then
    allow_legacy=1
    shift
  fi
  local -a required=("${eight[@]}")
  if (( allow_legacy )); then
    required=("${seven[@]}")
  fi
  for name in "${required[@]}" "$@"; do
    grep -Fxq "$name 0.9.1-$rel" "$tmp/packages" || fail "expected $name 0.9.1-$rel"
  done
  while read -r name version; do
    if [[ $name == plasma-fusion* && $version != *-"$rel" ]]; then
      fail "$name $version is not at release $rel"
    fi
  done <"$tmp/packages"
}
check_full() {
  local rel=$1 allow_legacy='' provider stock fork
  if [[ ${2:-} == --allow-legacy ]]; then allow_legacy=--allow-legacy; fi
  provider=$(guest pacman -Qq kwin)
  [[ $provider == kwin-fusion ]] || fail "pacman -Qq kwin: $provider"
  stock=$(guest "find /var/lib/pacman/local/ -maxdepth 1 -type d -name 'kwin-[0-9]*'")
  [[ -z $stock ]] || fail "stock kwin remains: $stock"
  fork=$(guest pacman -Q kwin-fusion)
  [[ $fork == "kwin-fusion 6.8.4.pf1-$rel" ]] || fail "expected kwin-fusion 6.8.4.pf1-$rel"
  check_fusion "$rel" ${allow_legacy:+"$allow_legacy"} plasma-fusion-full
}

snapshot() {
  local names
  guest pacman -Qq >"$tmp/$1"
  guest pacman -Q >"$tmp/packages"
  names=$(cut -d' ' -f1 "$tmp/packages")
  [[ -n $names && $names == "$(<"$tmp/$1")" ]] || fail "incomplete $1 package snapshot"
}

# A stock kwin upgrade in an earlier repository can win before pacman sees the fork's
# replacement. Locate pacman's first effective repository, not a commented-out header.
install_repo() {
  local repos first
  repos=$(guest pacman-conf --repo-list) || fail "cannot list repositories"
  if grep -Fxq "$repo" <<<"$repos"; then fail "$repo is already configured"; fi
  first=${repos%%$'\n'*}
  [[ $first =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || fail "no repository insertion point"
  guest sudo -n python3 -I - /etc/pacman.conf "$first" "$repo" "$server" <<'PY'
import os
from pathlib import Path
import sys
import tempfile

config, first, repo, server = sys.argv[1:]
path = Path(config).resolve(strict=True)
original = path.stat()
lines = path.read_bytes().splitlines(keepends=True)
for index, line in enumerate(lines):
    if line.strip() == f"[{first}]".encode():
        lines.insert(index, f"[{repo}]\nServer = {server}\n\n".encode())
        break
else:
    raise SystemExit(f"no insertion point for [{first}] in {config}")

with tempfile.TemporaryDirectory(dir=path.parent) as directory:
    replacement = Path(directory) / path.name
    replacement.write_bytes(b"".join(lines))
    os.chown(replacement, original.st_uid, original.st_gid)
    replacement.chmod(original.st_mode)
    replacement.replace(path)
PY
}

check_policy() {
  local repos configured global section
  repos=$(guest pacman-conf --repo-list) || fail "cannot list repositories"
  [[ ${repos%%$'\n'*} == "$repo" ]] || fail "$repo must be the first repository"
  configured=$(guest pacman-conf "--repo=$repo" Server)
  [[ $configured == "$server" ]] || fail "unexpected Server: $configured"
  global=$(guest pacman-conf SigLevel) || fail "cannot read SigLevel"
  section=$(guest pacman-conf "--repo=$repo" SigLevel) || fail "cannot read $repo SigLevel"
  [[ $global == $'PackageRequired\nPackageTrustedOnly\nDatabaseOptional\nDatabaseTrustedOnly' &&
     -z $section ]] || fail "unexpected SigLevel: global '$global', $repo '$section'"
}

snapshot before
old=$(awk '$1 == "plasma-fusion" {print $2}' "$tmp/packages")
rel=${old##*-}
if [[ $mode == install ]]; then
  [[ $rel =~ ^[1-9][0-9]?$ ]] || fail "install needs stock Plasma Fusion"
  grep -Fxq kwin "$tmp/before" || fail "install needs stock kwin"
  check_fusion "$rel" --allow-legacy
  files=$(rebuild_files)
  for file in "$hook" "$script"; do
    grep -Fxq "$file" <<<"$files" || fail "stock build lacks $file"
  done
  install_repo
else
  [[ $rel =~ ^[1-9][0-9]{2,}$ && $rel != 100 &&
     ( ${#rel} -lt ${#target} || ( ${#rel} -eq ${#target} && $rel < $target ) ) ]] ||
    fail "update needs an earlier full set, found $old"
  check_full "$rel" --allow-legacy
fi

check_policy
packages=()
if [[ $mode == install ]]; then
  # The alias can change between downloads. Require rejection of the key we checked.
  status=0
  sync=$(guest sudo pacman -Sy </dev/null 2>&1) || status=$?
  echo "$sync"
  [[ $status == 1 && $sync == *"$repo: key \"$fpr\" is unknown"* ]] ||
    fail "pacman -Sy did not reject the candidates key"
  packages=(plasma-fusion-full)
fi
guest sudo pacman-key --add - <"$tmp/key"
guest sudo pacman-key --lsign-key "$fpr"
guest sudo pacman -Syu --noconfirm "${packages[@]}"
check_policy
snapshot after
check_full "$target"
files=$(rebuild_files)
[[ -z $files ]] || fail "plasma-fusion-rebuild remains: $files"
record=$(guest cat /usr/share/plasma-fusion/full-profile | awk '/^kwin=/')
[[ $record == "kwin=6.8.4.pf1-$target" ]] || fail "wrong kwin in full-profile"

# Read only the named field, including its continuation lines. A pin in Optional Deps
# or in the description does not hold a package.
field() {
  awk -v label="$1" '
    /^[^ ]/ {
      active = sub("^" label " +: +", "")
    }
    active { for (i = 1; i <= NF; i++) printf "%s ", $i }
  ' "$2"
}
guest pacman -Qi kwin-fusion >"$tmp/kwin"
depends=" $(field 'Depends On' "$tmp/kwin")"
qt=$(guest pacman -Q qt6-base)
qt=${qt#qt6-base }
[[ $depends == *" qt6-base=${qt%-*} "* ]] || fail "kwin-fusion does not pin qt6-base $qt"
[[ $depends == *" libplasma<6.8.80 "* ]] || fail "kwin-fusion lacks libplasma<6.8.80"

guest pacman -Qi plasma-fusion-full >"$tmp/full"
depends=" $(field 'Depends On' "$tmp/full")"
conflicts=" $(field 'Conflicts With' "$tmp/full")"
guest cat /usr/share/plasma-fusion/tools/device/gate/plasma-fusion-gate.sh >"$tmp/gate"
gate_names "$tmp/gate" >"$tmp/watched" || fail "cannot read DB_PACKAGES[pacman]"
guest pacman -Sgq plasma >"$tmp/group"
grep -Fxq kwin "$tmp/group" || fail "no kwin in the plasma group"
mapfile -t group <"$tmp/group"
for name in "${group[@]}"; do
  [[ $name =~ ^[a-zA-Z0-9@_+][a-zA-Z0-9@._+-]*$ ]] || fail "invalid group member: $name"
done
while read -r name; do
  case $name in kwin|qt6-*) continue ;; esac
  grep -Fxq "$name" "$tmp/group" || fail "watched $name is not in the plasma group"
done <"$tmp/watched"

# Even absent members can have an epoch. Use the sync database, not the installed versions.
guest pacman -Si "${group[@]}" | awk '
  /^Name +: / { name = $3 }
  /^Version +: / && !seen[name]++ { print name, $3 }
' >"$tmp/versions"
declare -A versions=()
while read -r name version; do versions[$name]=$version; done <"$tmp/versions"
for name in "${group[@]}"; do
  [[ $name != kwin ]] || continue
  if grep -Fxq "$name" "$tmp/after" && ! grep -Fxq "$name" "$tmp/before"; then
    fail "new plasma group member: $name"
  fi
  version=${versions[$name]-}
  [[ -n $version ]] || fail "no version for $name"
  epoch=
  if [[ $version == *:* ]]; then epoch=${version%%:*}:; fi
  if [[ $depends == *" $name>=${epoch}6.8.0 "* && $depends == *" $name<${epoch}6.8.80 "* ]]; then
    continue
  fi
  if grep -Fxq "$name" "$tmp/watched" || [[ $conflicts != *" $name>=${epoch}6.8.80 "* ]]; then
    fail "plasma-fusion-full does not hold $name in Plasma 6.8"
  fi
done
# The guest user may see only its own journal, not systemd-coredump's records.
crashes=$(guest sudo -n python3 - <"$here/crash-count.py") || fail "crash collector failed"
[[ $crashes == 0 ]] || fail "crash count: $crashes"
echo "arch-repo-trial: ok"
