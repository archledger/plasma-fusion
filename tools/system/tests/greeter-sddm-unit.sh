#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The SDDM mode of tools/system/greeter-apply.sh and its undo in greeter-restore.sh, on a system
# tree in a temporary directory (PF_GREETER_ROOT; never as root, nothing outside the tree is
# touched): which file chooses SDDM's theme, what a later file overrides, backups, and that a theme
# chosen on System Settings' Login Screen (SDDM) page after a run is kept by the undo. The theme is
# the real one (packages/sddm-theme/build.sh); the greeter binary is a stand-in. Needs kreadconfig6
# and kwriteconfig6 (kf6-kconfig), as the scripts do. Test tooling only.
#
#   tools/system/tests/greeter-sddm-unit.sh [WORKDIR]
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(cd "$HERE/../../.." && pwd)
APPLY=$TOP/tools/system/greeter-apply.sh
RESTORE=$TOP/tools/system/greeter-restore.sh
WORK=${1:-$(mktemp -d "${TMPDIR:-/tmp}/greeter-sddm-unit.XXXXXX")}
mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd)
if [ "$(id -u)" = 0 ]; then
  # CI containers run as root, and the scripts refuse PF_GREETER_ROOT for root: the suite runs as
  # nobody (the checkout must be readable for it, the work directory becomes nobody's).
  chown -R 65534:65534 "$WORK"
  exec setpriv --reuid=65534 --regid=65534 --clear-groups -- env HOME="$WORK" bash "$0" "$WORK"
fi
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | sed 's/^/    /'; }
expect() { # NAME COMMAND...: the command succeeds
  local name=$1; shift
  if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name" "$OUT"; fi
}
LOGIN=/usr/share/plasma-fusion/backgrounds/dusk-ridge-dark-login.png
DIMMED=/usr/share/plasma-fusion/backgrounds/dusk-ridge-dark-dimmed.png
THEME=usr/share/sddm/themes/plasmafusion

# A system with SDDM as Fedora 44 ships it: the theme and cursor choice in the vendor directory,
# /etc/sddm.conf with comments only, sddm.service enabled.
fresh() { # NAME: a new tree in $R
  R=$WORK/$1
  rm -rf "$R"
  mkdir -p "$R/usr/share/sddm/themes" "$R/usr/bin" "$R/usr/share/icons/PlasmaFusion-cursors" \
    "$R/usr/share/plasma-fusion/backgrounds" "$R/usr/lib/sddm/sddm.conf.d" "$R/etc/systemd/system" \
    "$R/etc/sddm.conf.d"
  cp -a "$WORK/theme" "$R/$THEME"
  printf '#!/bin/sh\n' >"$R/usr/bin/sddm-greeter-qt6"
  chmod +x "$R/usr/bin/sddm-greeter-qt6"
  : >"$R/usr/share/icons/PlasmaFusion-cursors/index.theme"
  for v in login dimmed blurred; do : >"$R/usr/share/plasma-fusion/backgrounds/dusk-ridge-dark-$v.png"; done
  printf '[Theme]\nCurrent=01-breeze-fedora\nCursorTheme=breeze_cursors\nCursorSize=24\n' \
    >"$R/usr/lib/sddm/sddm.conf.d/kde_settings.conf"
  printf '[Autologin]\n# Whether sddm should automatically log back into sessions when they exit\n#Relogin=false\n\n[Theme]\n# Current theme name\n#Current=\n' \
    >"$R/etc/sddm.conf"
  ln -s /usr/lib/systemd/system/sddm.service "$R/etc/systemd/system/display-manager.service"
  cp -a "$R/etc" "$WORK/$1.etc-before"
}
apply() { OUT=$(PF_GREETER_ROOT=$R bash "$APPLY" "$@" 2>&1); RC=$?; }
restore() { OUT=$(PF_GREETER_ROOT=$R bash "$RESTORE" "$@" 2>&1); RC=$?; }
check() { OUT=$(PF_GREETER_ROOT=$R bash "$APPLY" --check "$@" 2>&1); RC=$?; }
has() { grep -qF -- "$1" <<<"$OUT"; }
val() { kreadconfig6 --file "$1" --group "$2" --key "$3" 2>/dev/null; } # FILE GROUP KEY
backups() { find "$R/var/lib/plasma-fusion" -mindepth 1 -maxdepth 1 -name 'greeter-backup-*' 2>/dev/null | wc -l; }
# Backup names carry the second: two runs in the same second must not collide.
tick() { sleep 1.1; }
KDE=etc/sddm.conf.d/kde_settings.conf

bash "$TOP/packages/sddm-theme/build.sh" "$WORK/build" >/dev/null
rm -rf "$WORK/theme"
cp -a "$WORK/build/plasmafusion" "$WORK/theme"
# The plasma-fusion command finds a package by its version file; status runs its greeter-apply.sh.
P=$WORK/pkg
rm -rf "$P"
mkdir -p "$P/share/plasma-fusion/tools/system" "$WORK/home"
echo 0.0.0 >"$P/share/plasma-fusion/version"
echo 6.7 >"$P/share/plasma-fusion/tested-plasma.txt"
cp "$APPLY" "$P/share/plasma-fusion/tools/system/"
status() { OUT=$(HOME=$WORK/home XDG_DATA_DIRS=$P/share XDG_DATA_HOME=$WORK/home/data XDG_STATE_HOME=$WORK/home/state \
  PF_GREETER_ROOT=$R bash "$TOP/tools/plasma-fusion" status 2>&1); RC=$?; }

# --- choosing the theme
fresh a
set +e
check
[ "$RC" = 1 ] && has "01-breeze-fedora (/usr/lib/sddm/sddm.conf.d/kde_settings.conf) differs" &&
  ok "check: Fedora's vendor file chooses its theme (not Plasma Fusion, exit 1)" || bad "check before" "$OUT"
apply --dry-run
[ "$RC" = 0 ] && has "+Current=plasmafusion" && [ ! -e "$R/$KDE" ] && [ "$(backups)" = 0 ] &&
  ok "dry run shows the change and changes nothing" || bad "dry run" "$OUT"
apply
[ "$RC" = 0 ] && [ "$(val "$R/$KDE" Theme Current)" = plasmafusion ] &&
  [ "$(val "$R/$KDE" Theme CursorTheme)" = PlasmaFusion-cursors ] &&
  ok "auto (sddm.service enabled): kde_settings.conf chooses the theme and the cursors" || bad "apply" "$OUT"
[ "$(stat -c %a "$R/$KDE")" = 644 ] && ok "  kde_settings.conf is 0644, as the page makes it" || bad "  mode $(stat -c %a "$R/$KDE")"
cmp -s "$R/etc/sddm.conf" "$WORK/a.etc-before/sddm.conf" && ok "  /etc/sddm.conf without the keys is left as it was" || bad "  sddm.conf changed"
[ ! -e "$R/$THEME/theme.conf.user" ] && ok "  the theme's own wallpaper needs no theme.conf.user" || bad "  theme.conf.user written"
b=$(find "$R/var/lib/plasma-fusion" -mindepth 1 -maxdepth 1 -name 'greeter-backup-*')
grep -qx greeter=sddm "$b/info" && grep -qx before=other "$b/info" && grep -qx "absent $KDE" "$b/manifest" &&
  [ "$(stat -c %a "$b")" = 700 ] && ok "  backup: greeter=sddm, before=other, kde_settings.conf absent, 0700" || bad "  backup" "$(cat "$b/info" "$b/manifest")"
check
[ "$RC" = 0 ] && has "Plasma Fusion greeter: yes" && ok "check: Plasma Fusion (exit 0)" || bad "check after" "$OUT"
apply
[ "$RC" = 0 ] && has "uses Plasma Fusion already" && [ "$(backups)" = 1 ] &&
  ok "a second run changes nothing and leaves no backup" || bad "second run" "$OUT"

# --- the wallpaper variants
tick
apply --login-image dimmed
[ "$RC" = 0 ] && [ "$(val "$R/$THEME/theme.conf.user" General background)" = "$DIMMED" ] &&
  ok "--login-image dimmed: theme.conf.user carries the background" || bad "dimmed" "$OUT"
check --login-image dimmed
[ "$RC" = 0 ] && has "(theme.conf.user) ok" && ok "  check reads theme.conf.user over theme.conf" || bad "  check dimmed" "$OUT"
grep -qx before=plasma-fusion "$(find "$R/var/lib/plasma-fusion" -mindepth 1 -maxdepth 1 -name 'greeter-backup-*' | sort | tail -1)/info" &&
  ok "  its backup says the greeter used Plasma Fusion already" || bad "  before=plasma-fusion"
check
[ "$RC" = 0 ] && ok "  check without --login-image counts any of the three wallpapers" || bad "  check any variant" "$OUT"
check --login-image login
[ "$RC" = 1 ] && ok "  check --login-image login wants that one" || bad "  check exact variant" "$OUT"
status
[ "$RC" = 0 ] && has "login screen (SDDM): Plasma Fusion" && ok "  status: Plasma Fusion with the dimmed wallpaper" || bad "  status dimmed" "$OUT"
tick
apply
[ "$RC" = 0 ] && [ "$(val "$R/$THEME/theme.conf.user" General background)" = "$LOGIN" ] &&
  ok "the default run sets the Login board's wallpaper again" || bad "back to login" "$OUT"

# --- back to before Plasma Fusion: three runs undone, newest first
restore --dry-run
[ "$RC" = 0 ] && has "dry run: nothing is changed" && [ -e "$R/$KDE" ] && [ -e "$R/$THEME/theme.conf.user" ] &&
  ok "restore --dry-run changes nothing" || bad "restore dry run" "$OUT"
# Each run's undo sees what the newer ones would leave: the dimmed run's theme.conf.user is back
# when the run that made it is undone, so the preview shows its removal as the real restore does.
has "remove /usr/share/sddm/themes/plasmafusion/theme.conf.user (there was none)" &&
  has "remove /etc/sddm.conf.d/kde_settings.conf (there was none)" &&
  ok "  and previews every step of the chain as the real restore makes it" || bad "  dry-run preview" "$OUT"
restore
[ "$RC" = 0 ] && has "(3 runs of greeter-apply.sh to undo" && [ ! -e "$R/$KDE" ] && [ ! -e "$R/$THEME/theme.conf.user" ] &&
  diff -r --no-dereference "$R/etc" "$WORK/a.etc-before" >/dev/null &&
  ok "restore: every run undone, /etc as before, no theme.conf.user" || bad "restore" "$OUT"
check
[ "$RC" = 1 ] && has "01-breeze-fedora" && ok "  SDDM chooses Fedora's theme again" || bad "  check after restore" "$OUT"

# --- /etc/sddm.conf sets the theme: it is read last, so those lines go (and come back)
fresh b
printf '[Autologin]\n# keep me\nUser=\n\n[Theme]\n# the old one\nCurrent=breeze # chosen by hand\nCursorTheme=breeze_cursors\n\n[Users]\nMinimumUid=1000\n' >"$R/etc/sddm.conf"
chmod 0600 "$R/etc/sddm.conf"
cp -p "$R/etc/sddm.conf" "$WORK/b.sddm.conf"
check
has "breeze (/etc/sddm.conf)" && ok "check: SDDM's parser (comment after the value, last file wins)" || bad "parser" "$OUT"
apply
[ "$RC" = 0 ] && ! grep -q '^Current=\|^CursorTheme=' "$R/etc/sddm.conf" && grep -qx '# the old one' "$R/etc/sddm.conf" &&
  grep -qx 'MinimumUid=1000' "$R/etc/sddm.conf" && [ "$(wc -l <"$R/etc/sddm.conf")" = 9 ] &&
  [ "$(stat -c %a "$R/etc/sddm.conf")" = 600 ] &&
  ok "/etc/sddm.conf loses exactly the two lines, comments and mode stay" || bad "sddm.conf lines" "$OUT
$(cat "$R/etc/sddm.conf")"
check
[ "$RC" = 0 ] && ok "  and kde_settings.conf decides" || bad "  check" "$OUT"
restore
[ "$RC" = 0 ] && cmp -s "$R/etc/sddm.conf" "$WORK/b.sddm.conf" && [ "$(stat -c %a "$R/etc/sddm.conf")" = 600 ] &&
  ok "restore puts /etc/sddm.conf back byte for byte, with its mode" || bad "restore sddm.conf" "$OUT"

# --- a theme chosen on System Settings' page after the run is kept
fresh c
cp -p "$WORK/b.sddm.conf" "$R/etc/sddm.conf"
apply
# What the page's save does: kde_settings.conf gets the new theme (KConfig), and the key is
# removed from /etc/sddm.conf (not there any more, so that file stays as it is).
kwriteconfig6 --file "$R/$KDE" --group Theme --key Current breeze-dark
kwriteconfig6 --file "$R/$KDE" --group Autologin --key User alice
restore
[ "$RC" = 0 ] && [ "$(val "$R/$KDE" Theme Current)" = breeze-dark ] && [ "$(val "$R/$KDE" Autologin User)" = alice ] &&
  [ -z "$(val "$R/$KDE" Theme CursorTheme)" ] &&
  ok "restore keeps a theme chosen since, removes the run's cursor, keeps the page's other keys" || bad "chosen since" "$OUT"
! grep -q '^Current=' "$R/etc/sddm.conf" && grep -q '^CursorTheme=breeze_cursors' "$R/etc/sddm.conf" &&
  [ "$(stat -c %a "$R/etc/sddm.conf")" = 600 ] &&
  ok "  /etc/sddm.conf gets back the cursor line only (its old theme would override the new choice), mode 0600 kept" ||
  bad "  sddm.conf after chosen-since" "$OUT
$(cat "$R/etc/sddm.conf")"
check
has "breeze-dark (/etc/sddm.conf.d/kde_settings.conf)" && ok "  SDDM reads the theme chosen on the page" ||
  bad "  effective after chosen-since" "$OUT"

# --- a drop-in read after kde_settings.conf chose a theme since: /etc/sddm.conf's old line,
# read last, must not come back over it
fresh c2
cp -p "$WORK/b.sddm.conf" "$R/etc/sddm.conf"
apply
printf '[Theme]\nCurrent=local-choice\n' >"$R/etc/sddm.conf.d/zz-local.conf"
restore
check
[ "$RC" = 1 ] && ! grep -q '^Current=' "$R/etc/sddm.conf" && has "local-choice (/etc/sddm.conf.d/zz-local.conf)" &&
  ok "restore leaves a theme a later drop-in chose since in effect (no old line over it)" || bad "later drop-in choice" "$OUT
$(cat "$R/etc/sddm.conf")"

# --- the same with a drop-in whose order against kde_settings.conf depends on the locale ("Kz"
# sorts before it by bytes, after it in many locales): restore must not assume it is read first
fresh c3
cp -p "$WORK/b.sddm.conf" "$R/etc/sddm.conf"
apply
printf '[Theme]\nCurrent=local-choice\n' >"$R/etc/sddm.conf.d/Kz.conf"
restore
[ "$RC" = 0 ] && ! grep -q '^Current=' "$R/etc/sddm.conf" && grep -q '^CursorTheme=breeze_cursors' "$R/etc/sddm.conf" &&
  ok "restore does not put the old theme line back over a drop-in of locale-dependent order" ||
  bad "locale-order drop-in at restore" "$OUT
$(cat "$R/etc/sddm.conf")"

# --- only other keys changed on the page: the run's theme still goes back
fresh d
apply
kwriteconfig6 --file "$R/$KDE" --group Autologin --key User alice
restore
[ "$RC" = 0 ] && [ -z "$(val "$R/$KDE" Theme Current)" ] && [ -z "$(val "$R/$KDE" Theme CursorTheme)" ] &&
  [ "$(val "$R/$KDE" Autologin User)" = alice ] &&
  ok "restore removes the run's keys from a file the page changed since, its keys stay" || bad "other keys" "$OUT"

# --- /etc/sddm.conf removed after the run: left removed, the rest undone
fresh d2
cp -p "$WORK/b.sddm.conf" "$R/etc/sddm.conf"
apply
rm "$R/etc/sddm.conf"
restore
[ "$RC" = 0 ] && has "/etc/sddm.conf was removed after that run" && [ ! -e "$R/etc/sddm.conf" ] && [ ! -e "$R/$KDE" ] &&
  ok "restore leaves a removed /etc/sddm.conf removed and undoes the rest" || bad "removed sddm.conf" "$OUT"

# --- each greeter's backups are a chain of their own
fresh d3
apply
B=$R/var/lib/plasma-fusion/greeter-backup-29991231T000000Z
mkdir -p "$B"
printf 'created=29991231T000000Z\nbefore=other\n' >"$B/info"
: >"$B/manifest"
restore
# The plasma-login-manager run needs its greeter user, which the test tree cannot have.
has "Restore the login greeter (SDDM) to" && has "Restore the login greeter (plasma-login-manager) to $B" &&
  [ ! -e "$R/$KDE" ] && has "PF_GREETER_ROOT is only for SDDM backups" &&
  ok "a newer plasma-login-manager run does not hide the SDDM run from the default restore" || bad "chains" "$OUT"
fresh d3b
apply
B=$R/var/lib/plasma-fusion/greeter-backup-29991231T000000Z
mkdir -p "$B"
printf 'created=29991231T000000Z\nbefore=other\n' >"$B/info"
: >"$B/manifest"
restore --greeter sddm
[ "$RC" = 0 ] && [ ! -e "$R/$KDE" ] && ! has "plasma-login-manager) to" &&
  ok "restore --greeter sddm undoes SDDM's runs only" || bad "--greeter sddm" "$OUT"
rm -r "$B"
restore --greeter plasmalogin
[ "$RC" = 1 ] && has "no plasma-login-manager backup" && ok "  --greeter plasmalogin without its backups: refused" || bad "  --greeter plasmalogin" "$OUT"

# --- an unprivileged check that cannot read a file
fresh d4
apply
chmod 000 "$R/etc/sddm.conf"
check
[ "$RC" = 2 ] && has "cannot read /etc/sddm.conf" && has "Plasma Fusion greeter: unknown" &&
  ok "check: an unreadable file leaves the answer open (exit 2)" || bad "unreadable" "$OUT"
status
[ "$RC" = 0 ] && has "login screen (SDDM): cannot tell without root" && ok "  status says so" || bad "  status unreadable" "$OUT"
chmod 0644 "$R/etc/sddm.conf"
chmod 0311 "$R/etc/sddm.conf.d"
check
[ "$RC" = 2 ] && has "cannot read /etc/sddm.conf.d" && ok "  a directory it cannot list: exit 2 too" || bad "  unlistable" "$OUT"
chmod 0755 "$R/etc/sddm.conf.d"

# --- the theme's own options, unreadable for the user who checks (0640 for SDDM's group)
fresh d4b
apply --login-image dimmed
chmod 000 "$R/$THEME/theme.conf.user"
check --login-image dimmed
[ "$RC" = 2 ] && has "cannot read /$THEME/theme.conf.user" && ok "check: an unreadable theme.conf.user leaves the answer open" ||
  bad "unreadable theme.conf.user" "$OUT"
chmod 0644 "$R/$THEME/theme.conf.user"

# --- an explicitly empty ThemeDir= is not the default directory
fresh d4c
printf '[Theme]\nThemeDir=\n' >"$R/etc/sddm.conf"
apply
[ "$RC" = 1 ] && has "ThemeDir is empty in /etc/sddm.conf: SDDM would not find the theme there" && [ ! -e "$R/$KDE" ] &&
  ok "an empty ThemeDir= stops the run" || bad "empty themedir" "$OUT"
check
[ "$RC" = 1 ] && has "ThemeDir is empty in /etc/sddm.conf" && ok "  and the check names it" || bad "  check empty themedir" "$OUT"
# A relative ThemeDir is resolved from SDDM's working directory, not the caller's: a matching tree
# where the script runs must not pass for the theme SDDM would look for.
printf '[Theme]\nThemeDir=usr/share/sddm/themes\n' >"$R/etc/sddm.conf"
OUT=$(cd "$R" && PF_GREETER_ROOT=$R bash "$APPLY" 2>&1); RC=$?
[ "$RC" = 1 ] && has "is relative" && [ ! -e "$R/$KDE" ] && ok "a relative ThemeDir stops the run" || bad "relative themedir" "$OUT"
check
[ "$RC" = 1 ] && has "is relative" && ok "  and the check names it" || bad "  check relative themedir" "$OUT"

# --- a backup a run left without its manifest (stopped before it changed anything) is passed over
fresh d4d
apply
mkdir -p "$R/var/lib/plasma-fusion/greeter-backup-29991231T000000Z"
restore --greeter sddm
[ "$RC" = 0 ] && has "incomplete (a run that stopped before it changed anything)" && [ ! -e "$R/$KDE" ] &&
  ok "an incomplete backup does not block the restore" || bad "incomplete backup" "$OUT"

# --- the undo puts back what was there: several lines of a key in order, an explicit empty value
fresh d5
printf '[Theme]\nCurrent=first\nCurrent=second\n' >"$R/etc/sddm.conf"
apply
echo '# edited since' >>"$R/etc/sddm.conf"
restore
check
[ "$RC" = 1 ] && has "second (/etc/sddm.conf)" && [ "$(grep -c '^Current=' "$R/etc/sddm.conf")" = 2 ] &&
  ok "key-wise restore puts several lines of a key back in their order (the last wins again)" || bad "line order" "$OUT
$(cat "$R/etc/sddm.conf")"
fresh d6
printf '[Theme]\nCurrent=\n' >"$R/$KDE"
apply
kwriteconfig6 --file "$R/$KDE" --group Autologin --key User alice
restore
check
grep -qx 'Current=' "$R/$KDE" && has "<unset> (/etc/sddm.conf.d/kde_settings.conf)" &&
  ok "an explicit empty Current= comes back (it hides the vendor file's theme), not removed" || bad "empty value" "$OUT
$(cat "$R/$KDE")"

# --- NixOS: the module chose the theme; the read-only check and status follow the system profile
fresh n
SW=$R/run/current-system/sw
mkdir -p "$SW/share/sddm/themes" "$SW/bin" "$SW/share/plasma-fusion/backgrounds"
bash "$TOP/packages/sddm-theme/build.sh" "$SW/share/sddm/themes" /run/current-system/sw/share/plasma-fusion/backgrounds/dusk-ridge-dark-login.png >/dev/null
: >"$SW/share/plasma-fusion/backgrounds/dusk-ridge-dark-login.png"
cp -p "$R/usr/bin/sddm-greeter-qt6" "$SW/bin/"
rm -r "${R:?}/usr/bin/sddm-greeter-qt6" "$R/etc/systemd/system/display-manager.service" "$R/usr/lib/sddm/sddm.conf.d/kde_settings.conf"
: >"$R/etc/NIXOS"
printf '[Unit]\nDescription=Display Manager\n' >"$R/etc/systemd/system/display-manager.service"
printf '[Theme]\nCurrent=plasmafusion\nCursorTheme=PlasmaFusion-cursors\nThemeDir=/run/current-system/sw/share/sddm/themes\n' \
  >"$R/etc/sddm.conf.d/00-nixos.conf"
# NixOS keeps KConfig's tools in the system profile, not /usr/bin: a recording stand-in there
printf '#!/bin/sh\n: >"%s/profile-tool-used"\nexec /usr/bin/kreadconfig6 "$@"\n' "$R" >"$SW/bin/kreadconfig6"
chmod +x "$SW/bin/kreadconfig6"
check
[ "$RC" = 0 ] && has "(/run/current-system/sw/bin/sddm-greeter-qt6)" && ok "NixOS: check reads the module's choice" || bad "nixos check" "$OUT"
[ -e "$R/profile-tool-used" ] && ok "  with the system profile's KConfig tools" || bad "  profile tools not used"
status
[ "$RC" = 0 ] && has "login screen (SDDM): Plasma Fusion" && ok "  status: Plasma Fusion" || bad "  nixos status" "$OUT"
printf '[Theme]\nCurrent=breeze\nThemeDir=/run/current-system/sw/share/sddm/themes\n' >"$R/etc/sddm.conf.d/00-nixos.conf"
status
has "programs.plasma-fusion.sddm = true chooses Plasma Fusion" && ok "  status names the module option" || bad "  nixos hint" "$OUT"

# --- a comment added after the value: SDDM still reads the run's theme, so it goes back
fresh d7
apply
sed -i 's/^Current=plasmafusion$/Current=plasmafusion # chosen by greeter-apply.sh/' "$R/$KDE"
restore
check
[ "$RC" = 1 ] && ! grep -q '^Current=' "$R/$KDE" && has "01-breeze-fedora" &&
  ok "an inline comment does not hide the run's theme from the undo (SDDM's parser, not KConfig's)" ||
  bad "inline comment" "$OUT
$(cat "$R/$KDE")"

# --- the theme chosen by hand (the page) before the first run: every backup says the greeter
# already used Plasma Fusion, and the default restore goes back to the oldest
fresh d8
printf '[Theme]\nCurrent=plasmafusion\n' >"$R/$KDE"
cp -p "$R/$KDE" "$WORK/d8.kde"
apply
grep -qx before=plasma-fusion "$R"/var/lib/plasma-fusion/greeter-backup-*/info &&
  ok "a run on a theme chosen by hand records before=plasma-fusion" || bad "before marker" "$OUT"
restore --greeter sddm
[ "$RC" = 0 ] && cmp -s "$R/$KDE" "$WORK/d8.kde" &&
  ok "  restore --greeter sddm undoes it back to the hand-made state (the uninstall's call)" || bad "  oldest fallback" "$OUT"

# --- a theme the greeter's user cannot read (as root the check runs as user sddm; here, unprivileged,
# a file nobody may read stands in for that)
fresh d9b
chmod 000 "$R/$THEME/LoginCard.qml"
apply
[ "$RC" = 1 ] && has "LoginCard.qml cannot be read by SDDM's greeter user" && [ ! -e "$R/$KDE" ] &&
  ok "a theme file the greeter cannot read stops the run" || bad "unreadable theme file" "$OUT"
chmod 644 "$R/$THEME/LoginCard.qml"

# --- killed right after a file is replaced (a stand-in mv renames, then kills the script): the
# backup already says what was written, so the restore undoes it
fresh d12
mkdir -p "$WORK/killmv"
printf '#!/bin/bash\n%s "$@" || exit\ncase "${@: -1}" in */kde_settings.conf) kill -9 "$PPID" ;; esac\n' \
  "$(command -v mv)" >"$WORK/killmv/mv"
chmod +x "$WORK/killmv/mv"
OUT=$(PATH="$WORK/killmv:$PATH" PF_GREETER_ROOT=$R bash "$APPLY" 2>&1); RC=$?
[ "$RC" = 137 ] && [ "$(val "$R/$KDE" Theme Current)" = plasmafusion ] && ok "  (the run was killed after replacing kde_settings.conf)" ||
  bad "  kill injection" "rc=$RC $OUT"
restore
[ "$RC" = 0 ] && [ ! -e "$R/$KDE" ] && ok "a run killed after replacing a file is still undone" || bad "interrupted run" "$OUT"

# --- a read-only theme tree (an immutable /usr): a wallpaper variant is refused before /etc changes
fresh d9
chmod 0555 "$R/$THEME"
apply --login-image dimmed
[ "$RC" = 1 ] && has "cannot be written" && [ ! -e "$R/$KDE" ] && [ "$(backups)" = 0 ] &&
  ok "a wallpaper variant on a read-only theme tree stops the run with /etc untouched" || bad "read-only theme" "$OUT"
apply
[ "$RC" = 0 ] && [ ! -e "$R/$THEME/theme.conf.user" ] && ok "  the theme's own wallpaper needs no write there" ||
  bad "  read-only default" "$OUT"
chmod 0755 "$R/$THEME"

# --- an earlier run's cursors kept when the theme was changed by hand, then a second run: that
# run counts as on Plasma Fusion already, so the default restore also undoes the first
fresh d10
apply
kwriteconfig6 --file "$R/$KDE" --group Theme --key Current breeze
tick
apply
grep -qx before=plasma-fusion "$(find "$R/var/lib/plasma-fusion" -mindepth 1 -maxdepth 1 -name 'greeter-backup-*' | sort | tail -1)/info" &&
  ok "a run that finds the earlier run's cursors records before=plasma-fusion" || bad "cursor before marker"
restore
check
[ "$RC" = 1 ] && [ "$(val "$R/$KDE" Theme Current)" = breeze ] && [ -z "$(val "$R/$KDE" Theme CursorTheme)" ] &&
  has "breeze_cursors (/usr/lib/sddm/sddm.conf.d/kde_settings.conf)" &&
  ok "  restore undoes both runs: the theme chosen by hand stays, the Plasma Fusion cursors go" ||
  bad "  cursor left behind" "$OUT
$(cat "$R/$KDE")"

# --- /etc/sddm.conf.d as a link to a directory: its drop-ins count, as SDDM lists them
fresh d11
mv "$R/etc/sddm.conf.d" "$R/etc/sddm.conf.d.real"
ln -s sddm.conf.d.real "$R/etc/sddm.conf.d"
printf '[Theme]\nCurrent=local\n' >"$R/etc/sddm.conf.d.real/zz-local.conf"
apply
[ "$RC" = 1 ] && has "zz-local.conf would still set [Theme] Current=local" && ok "a linked configuration directory is read through" ||
  bad "linked conf dir" "$OUT"

# --- two drop-ins read after kde_settings.conf, with different themes, in an order between them
# that depends on the locale ("zA" and "za": bytes put za last, glibc's collations zA)
fresh d13
apply
printf '[Theme]\nCurrent=other\n' >"$R/etc/sddm.conf.d/zA.conf"
printf '[Theme]\nCurrent=plasmafusion\n' >"$R/etc/sddm.conf.d/za.conf"
check
[ "$RC" = 2 ] && has "/etc/sddm.conf.d/zA.conf and /etc/sddm.conf.d/za.conf set different [Theme] Current values" &&
  ok "check: two later drop-ins in a locale-dependent order leave the answer open" || bad "contested check" "$OUT"
tick
apply --login-image dimmed
[ "$RC" = 1 ] && has "zA.conf and /etc/sddm.conf.d/za.conf set different [Theme] Current values" &&
  [ ! -e "$R/$THEME/theme.conf.user" ] && ok "  and stop a run" || bad "  contested apply" "$OUT"
printf '[Theme]\nCurrent=plasmafusion\n' >"$R/etc/sddm.conf.d/zA.conf"
check
[ "$RC" = 0 ] && ok "  the same theme in both: no question" || bad "  same value" "$OUT"

# --- an unprivileged check and a theme file it cannot read: whether the greeter can is open
fresh d14
apply
chmod 000 "$R/$THEME/LoginCard.qml"
check
[ "$RC" = 2 ] && has "cannot read /$THEME/LoginCard.qml: whether SDDM's greeter user can" &&
  has "Plasma Fusion greeter: unknown" && ok "check: a theme file this user cannot read leaves the answer open" ||
  bad "unreadable theme file check" "$OUT"
chmod 644 "$R/$THEME/LoginCard.qml"

# --- ThemeDir pointed elsewhere after the run: the run's Current names that tree's theme now, the
# administrator's choice; restore keeps it (and does not bring /etc/sddm.conf's old theme back)
fresh d15
printf '[Theme]\nCurrent=breeze\n' >"$R/etc/sddm.conf"
apply
printf '[Theme]\nThemeDir=/srv/themes\n' >"$R/etc/sddm.conf.d/zz-dir.conf"
restore
[ "$RC" = 0 ] && has "ThemeDir is /srv/themes now" && [ "$(val "$R/$KDE" Theme Current)" = plasmafusion ] &&
  [ -z "$(val "$R/$KDE" Theme CursorTheme)" ] && ! grep -q '^Current' "$R/etc/sddm.conf" &&
  ok "restore keeps Current when ThemeDir points elsewhere since (the cursors still go)" ||
  bad "themedir moved" "$OUT
$(cat "$R/$KDE" "$R/etc/sddm.conf")"

# --- one drop-in sets ThemeDir and orders against kde_settings.conf by the locale ("K-theme.conf"):
# kde_settings.conf does not set ThemeDir, so that order does not matter; ThemeDir is unchanged and
# the run is undone in full
fresh d15b
printf '[Theme]\nCurrent=breeze\n' >"$R/etc/sddm.conf"
printf '[Theme]\nThemeDir=/usr/share/sddm/themes\n' >"$R/etc/sddm.conf.d/K-theme.conf"
apply
restore
[ "$RC" = 0 ] && ! has "ThemeDir is" && [ ! -e "$R/$KDE" ] && grep -qx 'Current=breeze' "$R/etc/sddm.conf" &&
  ok "restore: a ThemeDir drop-in of locale-dependent order against kde_settings.conf counts as unchanged" ||
  bad "themedir drop-in vs kde_settings.conf" "$OUT"

# --- ThemeDir naming a link that is retargeted after the run (#102): the same path names another
# tree's theme, the administrator's choice; restore keeps Current. While the link still leads where it
# did, the run is undone in full, even with the theme gone from there.
fresh d15c
mkdir -p "$R/srv/a" "$R/srv/b"
mv "$R/$THEME" "$R/srv/a/"
cp -a "$R/srv/a/plasmafusion" "$R/srv/b/"
ln -s a "$R/srv/themes"
printf '[Theme]\nCurrent=breeze\nThemeDir=/srv/themes\n' >"$R/etc/sddm.conf"
apply
b=$(find "$R/var/lib/plasma-fusion" -mindepth 1 -maxdepth 1 -name 'greeter-backup-*')
grep -qx "theme_real=/srv/a/plasmafusion" "$b/info" && ok "the backup records the theme directory with links resolved" ||
  bad "theme_real" "$(cat "$b/info")"
ln -sfn b "$R/srv/themes"
restore
[ "$RC" = 0 ] && has "ThemeDir /srv/themes leads to /srv/b/plasmafusion now" && [ "$(val "$R/$KDE" Theme Current)" = plasmafusion ] &&
  ! grep -q '^Current' "$R/etc/sddm.conf" && ok "  restore keeps Current after the ThemeDir link was retargeted" ||
  bad "  retargeted ThemeDir link" "$OUT
$(cat "$R/etc/sddm.conf")"
fresh d15d
mkdir -p "$R/srv/a"
mv "$R/$THEME" "$R/srv/a/"
ln -s a "$R/srv/themes"
printf '[Theme]\nCurrent=breeze\nThemeDir=/srv/themes\n' >"$R/etc/sddm.conf"
apply
rm -r "${R:?}/srv/a/plasmafusion"
restore
[ "$RC" = 0 ] && ! has "leads to" && [ ! -e "$R/$KDE" ] && grep -qx 'Current=breeze' "$R/etc/sddm.conf" &&
  ok "  a theme gone with its ThemeDir unchanged: the run is undone" || bad "  theme gone" "$OUT"

# --- kde_settings.conf replaced by a link since, with the run's theme: left alone, and
# /etc/sddm.conf's old theme line does not come back over it
fresh d16
printf '[Theme]\nCurrent=breeze\n' >"$R/etc/sddm.conf"
apply
mkdir -p "$R/etc/managed"
printf '[Theme]\nCurrent=plasmafusion\n' >"$R/etc/managed/kde_settings.conf"
rm "$R/$KDE"
ln -s ../managed/kde_settings.conf "$R/$KDE"
restore
[ "$RC" = 0 ] && has "is a link now: its keys count as chosen since" && [ -L "$R/$KDE" ] &&
  ! grep -q '^Current' "$R/etc/sddm.conf" && ok "a linked kde_settings.conf keeps its choice over /etc/sddm.conf's old one" ||
  bad "linked kde_settings.conf" "$OUT
$(cat "$R/etc/sddm.conf")"

# --- what stops a run before anything changes
fresh e2
printf '[Theme]\nThemeDir=/usr/share/sddm/themes\n' >"$R/etc/sddm.conf.d/Local-a.conf"
printf '[Theme]\nThemeDir=/srv/themes\n' >"$R/etc/sddm.conf.d/local-b.conf"
apply
[ "$RC" = 1 ] && has "set different [Theme] ThemeDir values" && [ ! -e "$R/$KDE" ] &&
  ok "drop-ins with different theme directories in a locale-dependent order stop the run" || bad "themedir order" "$OUT"
check
[ "$RC" = 2 ] && has "set different theme directories" && ok "  and leave the check's answer open" || bad "  check themedir" "$OUT"
printf '[Theme]\nThemeDir=/usr/share/sddm/themes\n' >"$R/etc/sddm.conf.d/local-b.conf"
apply
[ "$RC" = 0 ] && ok "  the same directory in both: no question" || bad "  same themedir" "$OUT"
fresh e
mkdir -p "$R/etc/sddm.conf.d"
printf '[Theme]\nCurrent=local\n' >"$R/etc/sddm.conf.d/kde-local.conf"
apply
[ "$RC" = 1 ] && has "depends on its locale" && [ ! -e "$R/$KDE" ] && [ "$(backups)" = 0 ] &&
  ok "a drop-in whose order against kde_settings.conf depends on the locale stops the run" || bad "locale order" "$OUT"
check
[ "$RC" = 2 ] && has "depends on its locale" && ok "  check leaves the answer open" || bad "  check locale" "$OUT"
rm "$R/etc/sddm.conf.d/kde-local.conf"
mkdir -p "$R/etc/sddm.conf.d"
printf '[Theme]\nCurrent=local\n' >"$R/etc/sddm.conf.d/zz-local.conf"
apply
[ "$RC" = 1 ] && has "/etc/sddm.conf.d/zz-local.conf would still set [Theme] Current=local" && [ ! -e "$R/$KDE" ] &&
  [ "$(backups)" = 0 ] && ok "a drop-in read after kde_settings.conf stops the run, nothing changed" || bad "later drop-in" "$OUT"
rm "$R/etc/sddm.conf.d/zz-local.conf"
printf '[Theme]\nCurrent=vendor\n' >"$R/etc/sddm.conf.d/00-vendor.conf"
apply
[ "$RC" = 0 ] && ok "one read before it does not" || bad "earlier drop-in" "$OUT"
fresh f
rm "$R/usr/bin/sddm-greeter-qt6"
apply
[ "$RC" = 1 ] && has "sddm-greeter-qt6 is missing" && [ ! -e "$R/$KDE" ] && ok "no Qt 6 greeter: refused" || bad "no greeter" "$OUT"
check
[ "$RC" = 1 ] && has "Qt 6 greeter   missing" && ok "  check names it" || bad "  check no greeter" "$OUT"
fresh g
rm -r "${R:?}/$THEME"
apply
[ "$RC" = 1 ] && has "theme is not in /usr/share/sddm/themes" && ok "no theme installed: refused" || bad "no theme" "$OUT"
fresh g2
ln -s ../../../../../etc/sddm.conf "$R/$THEME/theme.conf.user"
apply --login-image dimmed
[ "$RC" = 1 ] && has "theme.conf.user is a link" && [ ! -e "$R/$KDE" ] &&
  ok "a link as theme.conf.user: refused (root would copy what it points to)" || bad "link" "$OUT"
mv "$R/etc/sddm.conf" "$R/etc/sddm.conf.real"
ln -s sddm.conf.real "$R/etc/sddm.conf"
apply
[ "$RC" = 1 ] && has "/etc/sddm.conf is a link" && [ -L "$R/etc/sddm.conf" ] && [ ! -e "$R/$KDE" ] &&
  ok "a link as /etc/sddm.conf: refused (the run would replace it)" || bad "sddm.conf link" "$OUT"
rm "$R/etc/sddm.conf"
mv "$R/etc/sddm.conf.real" "$R/etc/sddm.conf"
rm "$R/$THEME/theme.conf.user"
apply --login-image dimmed
ln -sf /nonexistent "$R/$THEME/theme.conf.user"
restore
[ "$RC" = 0 ] && has "theme.conf.user is a link now: left alone" && [ -L "$R/$THEME/theme.conf.user" ] &&
  ok "  restore leaves a link put there since alone" || bad "  restore link" "$OUT"
fresh h
: >"$R/etc/NIXOS"
apply
[ "$RC" = 1 ] && has "programs.plasma-fusion.sddm" && ok "NixOS: refused, the module option named" || bad "nixos" "$OUT"
fresh i
apply --greeter sddm --output "$WORK/out"
[ "$RC" = 1 ] && has "--output writes plasma-login-manager's files" && ok "--output with --greeter sddm: refused" || bad "output" "$OUT"
apply --display-from "$R/etc/sddm.conf"
[ "$RC" = 1 ] && has "--display-from is for plasma-login-manager" && ok "--display-from on SDDM: refused" || bad "display-from" "$OUT"
rm "$R/etc/systemd/system/display-manager.service"
ln -s /usr/lib/systemd/system/plasmalogin.service "$R/etc/systemd/system/display-manager.service"
apply
[ "$RC" = 1 ] && has "PF_GREETER_ROOT is only for the SDDM mode" && ok "auto with plasmalogin.service enabled takes plasma-login-manager" || bad "auto plasmalogin" "$OUT"
apply --greeter sddm
[ "$RC" = 0 ] && has "plasmalogin.service is enabled; SDDM shows this once" && ok "--greeter sddm still prepares SDDM, with a note" || bad "explicit sddm" "$OUT"

# --- SDDM HiDPI drop-in (plasma-fusion-hidpi.conf): apply, check, dry-run, restore & edits
HIDPI=etc/sddm.conf.d/plasma-fusion-hidpi.conf
fresh k
apply --dry-run
[ "$RC" = 0 ] && has "EnableHiDPI=true" && [ ! -e "$R/$HIDPI" ] &&
  ok "HiDPI: dry run previews plasma-fusion-hidpi.conf without writing it" || bad "hidpi dry run" "$OUT"
apply
[ "$RC" = 0 ] && [ "$(val "$R/$HIDPI" X11 EnableHiDPI)" = true ] &&
  [ "$(val "$R/$HIDPI" Wayland EnableHiDPI)" = true ] && [ "$(stat -c %a "$R/$HIDPI")" = 644 ] &&
  ok "HiDPI: apply writes [X11] and [Wayland] EnableHiDPI=true (0644)" || bad "hidpi apply" "$OUT"
check
[ "$RC" = 0 ] && has "X11=true (/etc/sddm.conf.d/plasma-fusion-hidpi.conf)" &&
  has "Wayland=true (/etc/sddm.conf.d/plasma-fusion-hidpi.conf)" &&
  ok "HiDPI: check reports effective EnableHiDPI=true for X11 and Wayland" || bad "hidpi check" "$OUT"
restore --dry-run
[ "$RC" = 0 ] && has "remove /etc/sddm.conf.d/plasma-fusion-hidpi.conf (there was none)" &&
  [ -e "$R/$HIDPI" ] && ok "HiDPI: restore --dry-run previews removal" || bad "hidpi restore dry-run" "$OUT"
restore
[ "$RC" = 0 ] && [ ! -e "$R/$HIDPI" ] && diff -r --no-dereference "$R/etc" "$WORK/k.etc-before" >/dev/null &&
  ok "HiDPI: restore removes plasma-fusion-hidpi.conf when absent before" || bad "hidpi restore" "$OUT"

# Pre-existing plasma-fusion-hidpi.conf and post-apply admin edit
fresh k2
printf '[X11]\nEnableHiDPI=false\n' >"$R/$HIDPI"
cp -p "$R/$HIDPI" "$WORK/k2.hidpi"
apply
[ "$RC" = 0 ] && [ "$(val "$R/$HIDPI" X11 EnableHiDPI)" = true ] && [ "$(val "$R/$HIDPI" Wayland EnableHiDPI)" = true ] &&
  ok "HiDPI: apply updates pre-existing plasma-fusion-hidpi.conf" || bad "hidpi pre-existing" "$OUT"
restore
[ "$RC" = 0 ] && cmp -s "$R/$HIDPI" "$WORK/k2.hidpi" &&
  ok "HiDPI: restore puts pre-existing plasma-fusion-hidpi.conf back byte for byte" || bad "hidpi restore pre-existing" "$OUT"
rm -f "$R/$HIDPI"
rm -rf "$R/var/lib/plasma-fusion"
apply
kwriteconfig6 --file "$R/$HIDPI" --group X11 --key EnableHiDPI false
restore
[ "$RC" = 0 ] && [ "$(val "$R/$HIDPI" X11 EnableHiDPI)" = false ] && [ -z "$(val "$R/$HIDPI" Wayland EnableHiDPI)" ] &&
  ok "HiDPI: key-wise restore keeps later X11=false edit while removing untouched Wayland=true" || bad "hidpi keywise" "$OUT"
ln -sf /etc/sddm.conf "$R/$HIDPI"
rm -rf "$R/var/lib/plasma-fusion"
apply
[ "$RC" = 1 ] && has "plasma-fusion-hidpi.conf is a link" &&
  ok "HiDPI: symlink at plasma-fusion-hidpi.conf is refused" || bad "hidpi link" "$OUT"
fresh k3
apply --no-display-sync
[ "$RC" = 1 ] && has "--no-display-sync is for plasma-login-manager" &&
  ok "--no-display-sync on SDDM: refused" || bad "no-display-sync on sddm" "$OUT"

# --- plasma-login-manager auto-display-sync and --no-display-sync (--output mode, offline)
PL_DATA=$WORK/pl-data
PL_BIN=$WORK/pl-bin
PL_HOME=$WORK/pl-home
rm -rf "$PL_DATA" "$PL_BIN" "$PL_HOME"
mkdir -p "$PL_DATA/plasma/look-and-feel" "$PL_DATA/plasma-fusion/backgrounds" \
  "$PL_DATA/icons/PlasmaFusion-Dark" "$PL_DATA/icons/PlasmaFusion-cursors" "$PL_DATA/fonts/plasma-fusion" \
  "$PL_DATA/plasma/desktoptheme/plasma-fusion-dark" "$PL_DATA/color-schemes" \
  "$PL_BIN" "$PL_HOME/.config"
cp -a "$TOP/packages/look-and-feel/org.plasmafusion.dark.desktop" "$PL_DATA/plasma/look-and-feel/"
: >"$PL_DATA/icons/PlasmaFusion-Dark/index.theme"
: >"$PL_DATA/icons/PlasmaFusion-cursors/index.theme"
: >"$PL_DATA/plasma-fusion/backgrounds/dusk-ridge-dark-login.png"
: >"$PL_DATA/fonts/plasma-fusion/Manrope-Regular.ttf"
printf '{"KPlugin":{"Id":"plasma-fusion-dark"}}\n' >"$PL_DATA/plasma/desktoptheme/plasma-fusion-dark/metadata.json"
printf '[General]\nColorScheme=PlasmaFusionDark\n\n[Colors:Window]\nBackgroundNormal=26,28,34\n' \
  >"$PL_DATA/color-schemes/PlasmaFusionDark.colors"
cat >"$PL_BIN/plasma-apply-colorscheme" <<'EOF'
#!/bin/bash
kwriteconfig6 --file kdeglobals --group Colors:Window --key BackgroundNormal 26,28,34
EOF
chmod +x "$PL_BIN/plasma-apply-colorscheme"

pl_apply() {
  local out_dir=$1; shift
  OUT=$(env -i PATH="$PL_BIN:/usr/bin:/bin" HOME="$PL_HOME" XDG_CONFIG_HOME="$PL_HOME/.config" \
    XDG_DATA_DIRS="$PL_DATA" QT_QPA_PLATFORM=offscreen LC_ALL=C.UTF-8 PF_GREETER_SYSTEM_PLUGINS="" \
    bash "$APPLY" --greeter plasmalogin --output "$out_dir" --data-dir "$PL_DATA" "$@" 2>&1)
  RC=$?
}

# Scaled user display (1.5x) auto-syncs kwinoutputconfig.json
printf '[{"name":"outputs","data":[{"connectorName":"eDP-1","scale":1.5}]}]\n' >"$PL_HOME/.config/kwinoutputconfig.json"
pl_apply "$WORK/pl-out-scaled"
[ "$RC" = 0 ] && [ -f "$WORK/pl-out-scaled/config/kwinoutputconfig.json" ] &&
  has "display configuration auto-synced" && has "eDP-1 x1.5" &&
  cmp -s "$PL_HOME/.config/kwinoutputconfig.json" "$WORK/pl-out-scaled/config/kwinoutputconfig.json" &&
  ok "plasmalogin: auto-syncs scaled (1.5x) kwinoutputconfig.json" || bad "pl auto-sync" "$OUT"

# --no-display-sync opts out even when user has scaled output
pl_apply "$WORK/pl-out-nosync" --no-display-sync
[ "$RC" = 0 ] && [ ! -e "$WORK/pl-out-nosync/config/kwinoutputconfig.json" ] &&
  ! has "auto-synced" && ok "plasmalogin: --no-display-sync skips auto-sync" || bad "pl no-display-sync" "$OUT"

# --display-from + --no-display-sync together rejected with exit 2
pl_apply "$WORK/pl-out-both" --display-from "$PL_HOME/.config/kwinoutputconfig.json" --no-display-sync
[ "$RC" = 2 ] && has "cannot be combined" &&
  ok "plasmalogin: --display-from and --no-display-sync cannot be combined (exit 2)" || bad "pl both" "$OUT"

# Unscaled (1.0x) user display does NOT auto-sync
printf '[{"name":"outputs","data":[{"connectorName":"eDP-1","scale":1.0}]}]\n' >"$PL_HOME/.config/kwinoutputconfig.json"
pl_apply "$WORK/pl-out-1x"
[ "$RC" = 0 ] && [ ! -e "$WORK/pl-out-1x/config/kwinoutputconfig.json" ] &&
  ok "plasmalogin: unscaled (1.0x) kwinoutputconfig.json is not auto-synced" || bad "pl 1x" "$OUT"

# Symlink at ~/.config/kwinoutputconfig.json is ignored by auto-sync
printf '[{"name":"outputs","data":[{"connectorName":"eDP-1","scale":1.5}]}]\n' >"$WORK/pl-real.json"
ln -sf "$WORK/pl-real.json" "$PL_HOME/.config/kwinoutputconfig.json"
pl_apply "$WORK/pl-out-link"
[ "$RC" = 0 ] && [ ! -e "$WORK/pl-out-link/config/kwinoutputconfig.json" ] &&
  ok "plasmalogin: symlink kwinoutputconfig.json is never followed by auto-sync" || bad "pl symlink" "$OUT"
rm -f "$PL_HOME/.config/kwinoutputconfig.json"

# Existing scaled greeter config in output dir is preserved (not overwritten by auto-sync)
printf '[{"name":"outputs","data":[{"connectorName":"eDP-1","scale":2.0}]}]\n' >"$PL_HOME/.config/kwinoutputconfig.json"
mkdir -p "$WORK/pl-out-existing/config"
printf '[{"name":"outputs","data":[{"connectorName":"eDP-1","scale":1.5}]}]\n' >"$WORK/pl-out-existing/config/kwinoutputconfig.json"
pl_apply "$WORK/pl-out-existing"
[ "$RC" = 0 ] && grep -q '"scale":1.5' "$WORK/pl-out-existing/config/kwinoutputconfig.json" &&
  ! has "auto-synced" && ok "plasmalogin: existing scaled greeter display config is kept" || bad "pl existing" "$OUT"

# Setup-level enabled state: existing greeter config with enabled 1.0x panel + disabled 1.5x monitor
# is NOT considered scaled, so user's enabled 2.0x config auto-syncs instead of being skipped.
mkdir -p "$WORK/pl-out-disabled-scaled/config"
printf '[{"name":"outputs","data":[{"connectorName":"eDP-1","scale":1.0},{"connectorName":"HDMI-A-1","scale":1.5}]},{"name":"setups","data":[{"lidClosed":false,"outputs":[{"outputIndex":0,"enabled":true},{"outputIndex":1,"enabled":false}]}]}]\n' \
  >"$WORK/pl-out-disabled-scaled/config/kwinoutputconfig.json"
pl_apply "$WORK/pl-out-disabled-scaled"
[ "$RC" = 0 ] && has "display configuration auto-synced" &&
  cmp -s "$PL_HOME/.config/kwinoutputconfig.json" "$WORK/pl-out-disabled-scaled/config/kwinoutputconfig.json" &&
  ok "plasmalogin: greeter with enabled 1.0x + disabled 1.5x in setups is auto-synced" || bad "pl disabled scaled greeter" "$OUT"

# Setup-level enabled state: user config with enabled 1.0x panel + disabled 1.5x monitor does NOT trigger auto-sync.
printf '[{"name":"outputs","data":[{"connectorName":"eDP-1","scale":1.0},{"connectorName":"HDMI-A-1","scale":1.5}]},{"name":"setups","data":[{"lidClosed":false,"outputs":[{"outputIndex":0,"enabled":true},{"outputIndex":1,"enabled":false}]}]}]\n' \
  >"$PL_HOME/.config/kwinoutputconfig.json"
pl_apply "$WORK/pl-out-user-disabled-scaled"
[ "$RC" = 0 ] && [ ! -e "$WORK/pl-out-user-disabled-scaled/config/kwinoutputconfig.json" ] &&
  ! has "auto-synced" && ok "plasmalogin: user config with only disabled 1.5x in setups is not auto-synced" || bad "pl disabled scaled user" "$OUT"

# Setup-level enabled state: greeter config with enabled 1.5x + disabled 1.0x in setups IS kept.
printf '[{"name":"outputs","data":[{"connectorName":"eDP-1","scale":2.0}]}]\n' >"$PL_HOME/.config/kwinoutputconfig.json"
mkdir -p "$WORK/pl-out-enabled-scaled/config"
printf '[{"name":"outputs","data":[{"connectorName":"eDP-1","scale":1.5},{"connectorName":"HDMI-A-1","scale":1.0}]},{"name":"setups","data":[{"lidClosed":false,"outputs":[{"outputIndex":0,"enabled":true},{"outputIndex":1,"enabled":false}]}]}]\n' \
  >"$WORK/pl-out-enabled-scaled/config/kwinoutputconfig.json"
pl_apply "$WORK/pl-out-enabled-scaled"
[ "$RC" = 0 ] && grep -q '"scale":1.5' "$WORK/pl-out-enabled-scaled/config/kwinoutputconfig.json" &&
  ! has "auto-synced" && ok "plasmalogin: greeter with enabled 1.5x + disabled 1.0x in setups is kept" || bad "pl enabled scaled greeter" "$OUT"

# --- plasma-fusion status: the login screen row (readable without root)
fresh j
status
[ "$RC" = 0 ] && has "login screen (SDDM): another theme" && ok "status: SDDM with another theme" || bad "status other" "$OUT"
apply
status
[ "$RC" = 0 ] && has "login screen (SDDM): Plasma Fusion" && ok "status: SDDM with Plasma Fusion" || bad "status fusion" "$OUT"
rm "$R/etc/systemd/system/display-manager.service"
ln -s /usr/lib/systemd/system/plasmalogin.service "$R/etc/systemd/system/display-manager.service"
status
[ "$RC" = 0 ] && has "login screen (plasma-login-manager): sudo" && ok "status: plasma-login-manager names the check" || bad "status plasmalogin" "$OUT"
set -e

echo "greeter-sddm-unit: $PASS passed, $FAIL failed (work: $WORK)"
[ "$FAIL" = 0 ]
