#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

unset CDPATH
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
    QT_QPA_PLATFORM=offscreen LC_ALL=C CDPATH="${CDPATH:-}" timeout 10 bash "$@"
}
run "$base/setup" --dry-run
[[ ! -e $state ]]
echo first >"$config/kdedefaults/kdeglobals"
run "$base/setup"
first=("$state"/backup-*/)
grep -qx 'lookandfeel=' "${first[0]}info"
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

profile=$device/backup-profile.sh
run "$profile" "$base/race" >"$base/a" &
pid=$!
run "$profile" "$base/race" >"$base/b"
wait "$pid"
[[ $(<"$base/a") != "$(<"$base/b")" ]]
for result in a b; do tar -tzf "$(<"$base/$result")" >/dev/null; done

mkdir -p "$base/other/relative"
(
  cd "$base"
  export CDPATH="$base/other"
  path=$(run "$profile" relative)
  [[ $path == "$(pwd -P)/relative/profile-20261230T123456Z.tar.gz" && -f $path ]]
  [[ ! -e $base/other/relative/${path##*/} ]]
)

cat >"$base/bin/mv" <<'EOF'
#!/bin/bash
case ${!#} in
  */error/*) exit 73 ;;
  */collision*/profile-20261230T123456Z.tar.gz)
    echo competing >"${!#}"
    [[ ${!#} == */collision0/* ]]
    exit $? ;;
esac
exec /usr/bin/mv "$@"
EOF
chmod +x "$base/bin/mv"
for dir in collision0 collision1; do
  path=$(run "$profile" "$base/$dir")
  [[ $(<"$base/$dir/profile-20261230T123456Z.tar.gz") == competing ]]
  tar -tzf "$path" >/dev/null
done
status=0
run "$profile" "$base/error" || status=$?
[[ $status == 73 ]]
rm "$base/bin/mv"

rm "$base/bin/kreadconfig6"
cat >"$base/bin/kreadconfig6" <<'EOF'
#!/bin/bash
[[ ${!#} != "$(<"$HOME/fail-key")" ]]
EOF
chmod +x "$base/bin/kreadconfig6"
for key in LookAndFeelPackage AutomaticLookAndFeel widgetStyle; do
  echo "$key" >"$base/fail-key"
  if run "$base/setup" 2>"$base/read-error"; then exit 1; fi
  grep -Fq "cannot read $key for backup" "$base/read-error"
done
echo none >"$base/fail-key"

(
  flock -xn 8
  if run "$base/setup" 2>"$base/lock-error"; then exit 1; fi
  grep -q 'lock' "$base/lock-error"
  run "$base/setup" --dry-run
) 8>>"$state/setup-restore.lock"
ln -s /usr/bin/false "$base/bin/cp"
if run "$base/setup"; then exit 1; fi
if run "$profile" "$base/profiles"; then exit 1; fi
rm "$base/bin/cp"
printf '#!/bin/bash\necho partial >"$2"\nexit 1\n' >"$base/bin/tar"
chmod +x "$base/bin/tar"
if run "$device/backup-profile.sh" "$base/profiles"; then exit 1; fi
remaining=("$state"/backup-*/ "$base"/profiles/profile-*.tar.gz)
[[ ${#remaining[@]} == 6 ]]
tar -tzf "$archive" >/dev/null
tar -tzf "$next" >/dev/null
echo "PASS: backup collisions, lock, dry run and failed snapshots"
