#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Run from notifications-restore-unit.sh with its disposable session stand-ins.
set -euo pipefail
base=${1:?fixture root}
for tool in systemctl busctl kquitapp6 setsid sleep dbus-send fc-cache kreadconfig6; do
  [[ -x $base/bin/$tool ]] || { echo "Missing stand-in: $tool" >&2; exit 1; }
done
device=$(cd "$(dirname "$0")/.." && pwd)
home=$base/safety
state=$home/state/plasma-fusion
backup=$state/backup-1
mkdir -p "$backup/config" "$home/.config" "$home/bin" "$home/plasma-fusion/tools" "$home/tmp"
ln -s "$device" "$home/plasma-fusion/tools/device"
echo fixture >"$home/plasma-fusion/version"
ln -s /usr/bin/true "$home/bin/qdbus-qt6"
for tool in busctl systemctl tar; do
  cat >"$home/bin/$tool" <<'EOF'
#!/bin/bash
PATH=${PATH#*:}
echo "${0##*/} $*" >>"$HOME/queries"
if [[ ${0##*/} == systemctl && $* == '--user -q is-active plasma-plasmashell.service' ]]; then exit 0; fi
exec "${0##*/}" "$@"
EOF
done
printf '#!/bin/bash\nexit 37\n' >"$home/bin/cp"
chmod +x "$home/bin/"{busctl,systemctl,tar,cp}
echo 'lookandfeel=old' >"$backup/info"
echo '{"data":[]}' >"$backup/desktops.json"
echo 'present kdeglobals' >"$backup/manifest"
echo current >"$home/.config/kdeglobals"
echo saved >"$backup/config/kdeglobals"
restore=$device/fusion-restore.sh
profile=$device/restore-profile.sh
failures=0
bad() { echo "FAIL $*"; failures=$((failures + 1)); }
invoke() {
  : >"$home/queries"
  : >"$home/trace"
  rc=0
  env -i HOME="$home" XDG_STATE_HOME="$home/state" TMPDIR="$home/tmp" XDG_DATA_DIRS="$home" \
    PATH="$home/bin:$base/bin:/usr/bin:/bin" TEST_MANAGER="${manager:-owned}" TRACE="$home/trace" \
    bash "$@" >"$home/out" 2>&1 || rc=$?
}
invalid() {
  invoke "$@"
  [[ $rc == 2 && ! -s $home/queries ]] || bad "accepted or queried session/archive: $*"
}
for entry in direct packaged; do
  cmd=("$restore")
  if [[ $entry == packaged ]]; then cmd=("$device/../plasma-fusion" restore); fi
  for arg in --latest "$backup"; do
    invalid "${cmd[@]}" --list "$arg"
    invalid "${cmd[@]}" "$arg" --list
    invalid "${cmd[@]}" "$backup" "$arg"
  done
  invalid "${cmd[@]}" --latest "$backup"
done
invalid "$profile" missing --dryrun
invalid "$profile" missing --dry-run extra
invalid "$profile" --dry-run
invalid "$profile"
invoke "$restore" --list
[[ $rc == 0 && ! -e $state/setup-restore.lock ]] || bad list
invoke "$restore" --latest --dry-run
[[ $rc == 0 && ! -e $state/setup-restore.lock ]] || bad dry-run
(
  exec 8>>"$state/setup-restore.lock"
  flock -n 8
  invoke "$restore" --latest
  [[ $rc != 0 && ! -s $home/queries ]] || exit 1
  invoke "$profile" missing
  [[ $rc != 0 && ! -s $home/queries ]] || exit 1
) || bad contention
for row in 'present missing' 'absent ../dummy' 'unknown file' 'absent kdeglobals'; do
  printf 'present kdeglobals\n%s\n' "$row" >"$backup/manifest"
  invoke "$restore" "$backup"
  [[ $rc != 0 && ! -s $home/queries && $(cat "$home/.config/kdeglobals") == current ]] ||
    bad "preflight $row"
done
echo 'present kdeglobals' >"$backup/manifest"
echo 'config-version=0' >>"$backup/info"
printf 'plasmashell\tshow-on-mouse-pos\t%s\n' "$((0x10000000 + 0x56))" >"$backup/shortcuts"
touch "$backup/created-desktops" "$backup/services"
echo 1 >"$backup/rows"
later=$state/backup-2
cp -a "$backup" "$later"
invoke "$restore" "$backup" --dry-run
[[ $rc == 0 && $(grep -Fc 'plasmashell / show-on-mouse-pos -> 268435542' "$home/out") == 2 ]] ||
  bad "complete journals did not replay both Meta+V records"
for b in "$backup" "$later"; do
  for journal in shortcuts created-desktops services rows; do
    mv "$b/$journal" "$home/saved"
    invoke "$restore" "$backup"
    if [[ $rc == 0 || -s $home/queries || -s $home/trace ]] ||
      ! grep -Fq "$b/$journal" "$home/out"; then
      bad "missing $b/$journal before Meta+V restore"
    fi
    mv "$home/saved" "$b/$journal"
  done
done
rm -r "$later"
rm "$backup/"{shortcuts,created-desktops,services,rows}
echo 'lookandfeel=old' >"$backup/info"
echo 'invalid' >"$backup/desktops.json"
invoke "$restore" "$backup"
[[ $rc != 0 && ! -s $home/queries ]] || bad "workspace preflight"
echo '{"data":[]}' >"$backup/desktops.json"
echo .config/missing >"$backup/paths.txt"
tar -czf "$home/incomplete.tar.gz" -C "$backup" paths.txt
invoke "$profile" "$home/incomplete.tar.gz"
[[ $rc != 0 && ! -s $home/trace ]] || bad "profile preflight"
mkdir -p "$backup/config/kdedefaults" "$home/.config/kdedefaults"
echo current >"$home/.config/kdedefaults/key"
echo saved >"$backup/config/kdedefaults/key"
echo .config/kdedefaults >"$backup/paths.txt"
ln -s config "$backup/.config"
tar -czf "$home/profile.tar.gz" -C "$backup" paths.txt .config/kdedefaults
for item in kdeglobals kdedefaults/key profile; do
  if [[ $item == profile ]]; then
    invoke "$profile" "$home/profile.tar.gz"
    item=kdedefaults/key
  else
    echo "present ${item%/key}" >"$backup/manifest"
    invoke "$restore" "$backup"
  fi
  [[ $rc == 37 && $(cat "$home/.config/$item") == current &&
     $(cat "$home/trace") == $'stop shell\nstart' ]] || bad "copy failure: $item ($rc)"
done
snapshot=$home/snapshot
mkdir -p "$snapshot/.config/kdedefaults"
echo .config/kdedefaults >"$snapshot/paths.txt"
child=$'.config/kdedefaults/name\\with\nescapes'
for variant in empty complete altered missing; do
  case $variant in
    empty) : >"$snapshot/sha256sums.txt" ;;
    complete)
      echo saved >"$snapshot/$child"
      (cd "$snapshot" && sha256sum "$child" >sha256sums.txt) ;;
    altered) echo changed >"$snapshot/$child" ;;
    missing) rm -- "$snapshot/$child" ;;
  esac
  tar -czf "$home/check.tar.gz" -C "$snapshot" paths.txt sha256sums.txt .config
  if [[ $variant == empty || $variant == complete ]]; then
    invoke "$profile" "$home/check.tar.gz" --dry-run
    [[ $rc == 0 ]] || bad "valid inventory: $variant"
  else
    invoke "$profile" "$home/check.tar.gz"
    [[ $rc != 0 && ! -s $home/trace && $(cat "$home/.config/kdedefaults/key") == current ]] ||
      bad "profile inventory: $variant"
  fi
done

helper=$home/.local/libexec/plasma-fusion/plasma-fusion-config-write
mkdir -p "${helper%/*}"
cat >"$home/bin/kreadconfig6" <<'EOF'
#!/bin/bash
if [[ $* == *InputMethod* ]]; then
  if [[ $2 == "$HOME/.config/kwinrc" ]]; then
    [[ ! -e $HOME/fail-live ]] || exit 44
  else
    [[ ! -e $HOME/fail-source ]] || exit 43
  fi
  if grep -q '^InputMethod=' "$2" 2>/dev/null; then
    sed -n 's/^InputMethod=//p' "$2"
  else
    [[ $7 == --default ]] || exit 45
    echo "$8"
  fi
fi
EOF
cat >"$helper" <<'EOF'
#!/bin/bash
file=$HOME/.config/kwinrc
if [[ ${!#} == saved ]] && grep -qx 'InputMethod=saved' "$file"; then exit 42; fi
echo "$*" >>"$TRACE"
if [[ -e $HOME/fail-write ]]; then exit 46; fi
if [[ -e $HOME/fail-rollback && ${!#} == current ]]; then exit 42; fi
sed -i '/^InputMethod=/d' "$file"
if [[ ${!#} != --delete ]]; then echo "InputMethod=${!#}" >>"$file"; fi
EOF
printf '#!/bin/bash\necho "quit $*" >>"$TRACE"\n' >"$home/bin/kquitapp6"
printf '#!/bin/bash\necho "start $*" >>"$TRACE"\n' >"$home/bin/setsid"
chmod +x "$helper" "$home/bin/"{kreadconfig6,kquitapp6,setsid}
echo 'present kwinrc' >"$backup/manifest"
printf '[Wayland]\nInputMethod=saved\n' >"$backup/config/kwinrc"
printf '[Wayland]\nInputMethod=current\n' >"$home/.config/kwinrc"
manager=foreign invoke "$restore" "$backup"
[[ $rc == 37 && $(cat "$home/.config/kwinrc") == $'[Wayland]\nInputMethod=current' &&
   $(cat "$home/trace") == $'quit plasmashell\nstart -f plasmashell' ]] ||
  bad "failed kwinrc copy changed the keyboard or left the detached shell down"
rm "$home/bin/cp"
cat >"$home/bin/mv" <<'EOF'
#!/bin/bash
if [[ ${!#} == "$HOME/.config/kwinrc" ]]; then exit 39; fi
exec /usr/bin/mv "$@"
EOF
chmod +x "$home/bin/mv"
check_read_errors() {
  local reader expected
  for reader in source live; do
    expected=43
    if [[ $reader == live ]]; then expected=44; fi
    printf '[Wayland]\nInputMethod=current\n' >"$home/original"
    cp "$home/original" "$home/.config/kwinrc"
    touch "$home/fail-$reader"
    invoke "$restore" "$backup" --dry-run
    [[ $rc == "$expected" && ! -s $home/trace ]] || bad "$reader read error during dry run"
    invoke "$restore" "$backup"
    [[ $rc == "$expected" && $(cat "$home/trace") == $'stop shell\nstart' ]] &&
      cmp -s "$home/original" "$home/.config/kwinrc" ||
      bad "$reader read error before $(cat "$backup/manifest")"
    rm "$home/fail-$reader"
  done
}
check_read_errors
touch "$home/fail-write"
invoke "$restore" "$backup"
[[ $rc == 46 && $(tail -1 "$home/trace") == start ]] &&
  cmp -s "$home/original" "$home/.config/kwinrc" || bad "failed keyboard write allowed publication"
rm "$home/fail-write"
cp "$backup/config/kwinrc" "$home/.config/kwinrc"
invoke "$restore" "$backup"
[[ $rc == 39 && $(cat "$home/trace") == $'stop shell\nstart' ]] ||
  bad "unchanged keyboard masked a failed rename"
rm "$home/.config/kwinrc"
mkdir "$home/.config/kwinrc"
invoke "$restore" "$backup"
[[ $rc != 0 && $(cat "$home/trace") == $'stop shell\nstart' && -d $home/.config/kwinrc ]] ||
  bad "invalid live kwinrc treated as an absent key"
rmdir "$home/.config/kwinrc"
for prior in current empty missing; do
  printf '[Wayland]\nOther=keep\n' >"$home/original"
  undo=--delete
  if [[ $prior == current ]]; then
    echo InputMethod=current >>"$home/original"
    undo='-- current'
  elif [[ $prior == empty ]]; then
    echo InputMethod= >>"$home/original"
    undo='-- '
  fi
  cp "$home/original" "$home/.config/kwinrc"
  invoke "$restore" "$backup" --dry-run
  [[ $rc == 0 && ! -s $home/trace ]] && cmp -s "$home/original" "$home/.config/kwinrc" ||
    bad "keyboard dry run changed $prior"
  invoke "$restore" "$backup"
  [[ $rc == 39 && $(tail -1 "$home/trace") == start ]] &&
    cmp -s "$home/original" "$home/.config/kwinrc" &&
    grep -Fxq -- "--file kwinrc --group Wayland --key InputMethod $undo" "$home/trace" ||
    bad "failed rename did not restore $prior and restart the shell"
done
echo InputMethod=current >"$home/.config/kwinrc"
touch "$home/fail-rollback"
invoke "$restore" "$backup"
[[ $rc == 39 && $(tail -1 "$home/trace") == start ]] &&
  grep -Fq 'InputMethod rollback failed' "$home/out" || bad "failed rollback was not reported"
rm "$home/bin/mv" "$home/fail-rollback"
printf '[Wayland]\nInputMethod=current\n' >"$home/.config/kwinrc"
invoke "$restore" "$backup"
[[ $rc == 0 ]] && cmp -s "$home/.config/kwinrc" "$backup/config/kwinrc" &&
  grep -Fxq -- '--file kwinrc --group Wayland --key InputMethod -- saved' "$home/trace" ||
  bad "successful kwinrc restore did not notify the live keyboard change"
invoke "$restore" "$backup"
[[ $rc == 0 && $(cat "$home/trace") == $'stop shell\nstart' ]] ||
  bad "unchanged keyboard setting triggered a write"
rm "$backup/config/kwinrc"
echo 'absent kwinrc' >"$backup/manifest"
check_read_errors
echo 'InputMethod=current' >"$home/.config/kwinrc"
cat >"$home/bin/rm" <<'EOF'
#!/bin/bash
if [[ ${!#} == "$HOME/.config/kwinrc" ]]; then exit 41; fi
exec /usr/bin/rm "$@"
EOF
chmod +x "$home/bin/rm"
invoke "$restore" "$backup"
[[ $rc == 41 && $(cat "$home/.config/kwinrc") == InputMethod=current &&
   $(tail -1 "$home/trace") == start ]] || bad "failed removal lost the current keyboard setting"
rm "$home/bin/rm"
echo 'InputMethod=current' >"$home/.config/kwinrc"
invoke "$restore" "$backup"
[[ $rc == 0 && ! -e $home/.config/kwinrc ]] &&
  grep -Fxq -- '--file kwinrc --group Wayland --key InputMethod --delete' "$home/trace" ||
  bad "absent kwinrc did not notify the keyboard reset"
icons=${helper%/*}/plasma-fusion-app-icons
cat >"$icons" <<'EOF'
#!/bin/bash
echo "icons $*" >>"$TRACE"
[[ ! -e $HOME/fail-icons ]] || exit 47
EOF
chmod +x "$icons"
echo tracked >"$state/app-icons.json"
touch "$home/fail-icons"
invoke "$restore" "$backup"
if [[ $rc == 0 ]] || ! grep -qx tracked "$state/app-icons.json" ||
  ! grep -qx 'icons remove' "$home/trace" || ! grep -qi 'app icons.*failed' "$home/out"; then
  bad "failed icon removal lost tracking or went unreported"
fi
rm "$home/fail-icons"
invoke "$restore" "$backup"
if [[ $rc != 0 || -e $state/app-icons.json ]] || ! grep -qx 'icons remove' "$home/trace"; then
  bad "icon removal retry"
fi

# Nix wraps the managed restore command. Sourcing that wrapper would replace the profile
# restore process, even if the managed command itself checked whether it was sourced.
pkg="$base/package tree"
installed=$pkg/share/plasma-fusion/tools/device
mkdir -p "$installed" "$pkg/bin"
cp "$device"/*.sh "$installed/"
cp "$device/../plasma-fusion" "$pkg/bin/"
echo fixture >"$pkg/share/plasma-fusion/version"
mv "$installed/fusion-restore.sh" "$installed/.fusion-restore.sh-wrapped"
cat >"$installed/fusion-restore.sh" <<'EOF'
#!/bin/bash
echo wrapped >>"$TRACE"
exec bash "$(dirname "${BASH_SOURCE[0]}")/.fusion-restore.sh-wrapped" "$@"
EOF
chmod +x "$installed/fusion-restore.sh"
invoke "$pkg/bin/plasma-fusion" restore --help
[[ $rc == 0 && $(cat "$home/trace") == wrapped ]] &&
  grep -Fq 'plasma-fusion restore [BACKUP_DIR' "$home/out" || bad "wrapped restore help"
invoke "$installed/restore-profile.sh" "$home/profile.tar.gz" --dry-run
[[ $rc == 0 && ! -s $home/trace && $(cat "$home/.config/kdedefaults/key") == current ]] &&
  grep -Fq '.config/kdedefaults' "$home/out" || bad "wrapped layout profile preview"
invoke "$installed/restore-profile.sh" "$home/profile.tar.gz"
[[ $rc == 0 && $(cat "$home/.config/kdedefaults/key") == saved ]] &&
  ! grep -qx wrapped "$home/trace" || bad "profile restore entered the managed wrapper"
echo 'present kdeglobals' >"$backup/manifest"
invoke -c 'export DBUS_SESSION_BUS_ADDRESS=unix:path=/fixture-session XDG_RUNTIME_DIR=$HOME/tmp
  exec bash "$1" restore' _ "$pkg/bin/plasma-fusion"
[[ $rc == 0 && $(cat "$home/.config/kdeglobals") == saved ]] &&
  grep -qx wrapped "$home/trace" || bad "default managed restore bypassed the wrapper"
[[ $failures == 0 ]]
echo "PASS restore selection, preflight, lock and copy failures"
