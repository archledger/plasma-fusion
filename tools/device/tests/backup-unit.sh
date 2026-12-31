#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

device=$(cd "$(dirname "$0")/.." && pwd)
base=$(mktemp -d)
trap 'rm -rf "$base"' EXIT
state=$base/state/plasma-fusion
config=$base/.config
theme=$base/.local/share/plasma/look-and-feel/org.plasmafusion.dark.desktop
mkdir -p "$base/bin" "$config/kdedefaults" "$theme"
touch "$theme/metadata.json"
printf '#!/bin/bash\necho 20261230T123456Z\n' >"$base/bin/date"
printf '#!/bin/bash\necho true\n' >"$base/bin/busctl"
chmod +x "$base/bin/"*
for tool in kreadconfig6 kwriteconfig6 plasma-apply-lookandfeel hostname; do
  ln -s /usr/bin/true "$base/bin/$tool"
done

# Stop after the snapshot, before any desktop changes.
awk '/^save_previous_look$/ { found = 1; exit } { print } END { exit !found }' \
  "$device/fusion-config.sh" >"$base/setup"
run() {
  env -i HOME="$base" PATH="$base/bin:$PATH" XDG_STATE_HOME="$base/state" \
    XDG_DATA_DIRS="$base/data" DBUS_SESSION_BUS_ADDRESS="unix:path=$base/bus" \
    QT_QPA_PLATFORM=offscreen LC_ALL=C timeout 10 bash "$@"
}
run "$base/setup" --dry-run
[[ ! -e $state ]]
echo first >"$config/kdedefaults/kdeglobals"
run "$base/setup"
first=("$state"/backup-*/)
echo saved >"${first[0]}shortcuts"
archive=$(run "$device/backup-profile.sh" "$base/profiles")
echo second >"$config/kdedefaults/kdeglobals"
run "$base/setup"
next=$(run "$device/backup-profile.sh" "$base/profiles")
backups=("$state"/backup-*/)
[[ ${#backups[@]} == 2 && ${backups[0]} == "${first[0]}" ]]
[[ $(<"${backups[0]}shortcuts") == saved && ! -s ${backups[1]}shortcuts ]]
[[ $(<"${backups[0]}config/kdedefaults/kdeglobals") == first ]]
[[ ! -e ${backups[0]}config/kdedefaults/kdedefaults ]]
cmp "$config/kdedefaults/kdeglobals" "${backups[1]}config/kdedefaults/kdeglobals"
[[ $archive < $next ]]
[[ $(tar -xOf "$archive" .config/kdedefaults/kdeglobals) == first ]]
[[ $(tar -xOf "$next" .config/kdedefaults/kdeglobals) == second ]]
run "$base/setup"
third=$(run "$device/backup-profile.sh" "$base/profiles")
all=("$state"/backup-*/)
[[ ${#all[@]} == 3 && ${all[1]} == "${backups[1]}" && $next < $third ]]

(
  flock -xn 8
  if run "$base/setup" 2>"$base/error"; then exit 1; fi
  grep -q 'lock' "$base/error"
  run "$base/setup" --dry-run
) 8>>"$state/setup-restore.lock"
ln -s /usr/bin/false "$base/bin/cp"
if run "$base/setup"; then exit 1; fi
printf '#!/bin/bash\necho partial >"$2"\nexit 1\n' >"$base/bin/tar"
chmod +x "$base/bin/tar"
if run "$device/backup-profile.sh" "$base/profiles"; then exit 1; fi
remaining=("$state"/backup-*/ "$base"/profiles/profile-*.tar.gz)
[[ ${#remaining[@]} == 6 ]]
tar -tzf "$archive" >/dev/null
tar -tzf "$next" >/dev/null
echo "PASS: backup collisions, lock, dry run and failed snapshots"
