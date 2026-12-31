#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Unit tests for plasma-fusion CLI subcommand help/flag guards, gate subcommand, status output
# completeness, wallpaper-video help handling, plasma-fusion-gate.sh --help / packaged advice,
# packaged fusion-config.sh command strings, and KCM restore dialog / keyword metadata.
# Test tooling only; runs completely offline in a scratch directory.
#
#   cli-help-test.sh [WORKDIR]
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(cd "$HERE/../.." && pwd)
CLI=$TOP/tools/plasma-fusion
CONFIG_SH=$TOP/tools/device/fusion-config.sh
RESTORE_SH=$TOP/tools/device/fusion-restore.sh
WALLPAPER_SH=$TOP/tools/device/wallpaper-video.sh
PROFILE_IO_PY=$TOP/tools/device/profile-io.py
WORKSPACE_SET_HELPER=$TOP/packages/workspacesets/plasma-fusion-workspace-set
GATE_SH=$TOP/tools/device/gate/plasma-fusion-gate.sh
KCM_QML=$TOP/packages/kcm-cpp/src/ui/main.qml
KCM_JSON=$TOP/packages/kcm-cpp/src/kcm_plasmafusion.json

if [ -n "${1:-}" ]; then
  WORK=$(realpath -m -- "$1")
  rm -rf "${WORK:?}"
  mkdir -p "$WORK"
  CLEANUP=0
else
  WORK=$(mktemp -d)
  CLEANUP=1
fi
trap '[ "$CLEANUP" = 1 ] && rm -rf "${WORK:?}"' EXIT

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

# Build a fake packaged installation layout next to bin/plasma-fusion (../share/plasma-fusion).
PKG=$WORK/pkg
mkdir -p "$PKG/bin" "$PKG/libexec/plasma-fusion" "$PKG/share/plasma-fusion/tools/device/gate"
ln -s "$CLI" "$PKG/bin/plasma-fusion"
ln -s "$WORKSPACE_SET_HELPER" "$PKG/libexec/plasma-fusion/plasma-fusion-workspace-set"
ln -s "$CONFIG_SH" "$PKG/share/plasma-fusion/tools/device/fusion-config.sh"
ln -s "$RESTORE_SH" "$PKG/share/plasma-fusion/tools/device/fusion-restore.sh"
ln -s "$TOP/tools/device/restore-common.sh" "$PKG/share/plasma-fusion/tools/device/restore-common.sh"
ln -s "$WALLPAPER_SH" "$PKG/share/plasma-fusion/tools/device/wallpaper-video.sh"
ln -s "$PROFILE_IO_PY" "$PKG/share/plasma-fusion/tools/device/profile-io.py"
ln -s "$GATE_SH" "$PKG/share/plasma-fusion/tools/device/gate/plasma-fusion-gate.sh"
echo 0.10.0-test >"$PKG/share/plasma-fusion/version"
echo 6.8 >"$PKG/share/plasma-fusion/tested-plasma.txt"
printf 'plasma/look-and-feel/org.plasmafusion.dark.desktop\n' >"$PKG/share/plasma-fusion/items.txt"

H=$WORK/home
DATA=$H/.local/share
STATE=$H/.local/state/plasma-fusion
mkdir -p "$DATA/plasma/look-and-feel/org.plasmafusion.dark.desktop" \
  "$H/.local/libexec/plasma-fusion" "$WORK/root"
printf 'user-copy-sentinel\n' >"$DATA/plasma/look-and-feel/org.plasmafusion.dark.desktop/metadata.json"
printf 'helper-sentinel\n' >"$H/.local/libexec/plasma-fusion/dummy-helper"

STDOUT=$WORK/stdout
STDERR=$WORK/stderr
RC=0
run_cli() {
  env -u DBUS_SESSION_BUS_ADDRESS -u XDG_RUNTIME_DIR \
    HOME="$H" XDG_DATA_HOME="$DATA" XDG_STATE_HOME="$H/.local/state" \
    XDG_CONFIG_HOME="$H/.config" XDG_DATA_DIRS="$PKG/share" PF_GREETER_ROOT="$WORK/root" \
    bash "$PKG/bin/plasma-fusion" "$@" >"$STDOUT" 2>"$STDERR"
  RC=$?
}

user_copies_intact() {
  [ -f "$DATA/plasma/look-and-feel/org.plasmafusion.dark.desktop/metadata.json" ] &&
    [ -f "$H/.local/libexec/plasma-fusion/dummy-helper" ] &&
    [ -z "$(find "$STATE" -maxdepth 1 -name 'user-copy-*' 2>/dev/null)" ]
}

# 1. Top-level --help includes gate and wallpaper-video and exits 0 on stdout.
run_cli --help
check "top-level --help exits 0" test "$RC" = 0
check "top-level --help writes to stdout with empty stderr" bash -c '[ -s "$0" ] && [ ! -s "$1" ]' "$STDOUT" "$STDERR"
check "top-level --help lists gate subcommand" grep -qF 'plasma-fusion gate' "$STDOUT"
check "top-level --help lists export subcommand" grep -qF 'plasma-fusion export' "$STDOUT"
check "top-level --help lists import subcommand" grep -qF 'plasma-fusion import' "$STDOUT"
check "top-level --help lists tiling-shortcuts subcommand" grep -qF 'plasma-fusion tiling-shortcuts' "$STDOUT"
check "top-level --help lists workspace-sets subcommand" grep -qF 'plasma-fusion workspace-sets' "$STDOUT"
check "top-level --help lists wallpaper-video subcommand" grep -qF 'plasma-fusion wallpaper-video' "$STDOUT"

# 2. CRITICAL: drop-user-copy --help and unknown flags never move user files.
run_cli drop-user-copy --help
check "drop-user-copy --help exits 0" test "$RC" = 0
check "drop-user-copy --help prints help to stdout (empty stderr)" bash -c 'grep -qF "drop-user-copy" "$0" && [ ! -s "$1" ]' "$STDOUT" "$STDERR"
check "drop-user-copy --help leaves user copies untouched" user_copies_intact

run_cli drop-user-copy -h
check "drop-user-copy -h exits 0 and leaves user copies untouched" bash -c '[ "$0" = 0 ] && [ ! -s "$1" ]' "$RC" "$STDERR"
check "drop-user-copy -h files still intact" user_copies_intact

run_cli drop-user-copy --bogus
check "drop-user-copy --bogus exits 2" test "$RC" = 2
check "drop-user-copy --bogus writes error to stderr" test -s "$STDERR"
check "drop-user-copy --bogus leaves user copies untouched" user_copies_intact

run_cli drop-user-copy extra-arg
check "drop-user-copy positional arg exits 2" test "$RC" = 2
check "drop-user-copy positional arg leaves user copies untouched" user_copies_intact

run_cli drop-user-copy --help --bogus
check "drop-user-copy --help --bogus exits 2 and leaves files untouched" bash -c '[ "$0" = 2 ]' "$RC"
check "drop-user-copy --help --bogus files still intact" user_copies_intact

# 3. update --help exits 0 (not 2); unknown flags exit 2.
run_cli update --help
check "update --help exits 0" test "$RC" = 0
check "update --help prints usage to stdout with empty stderr" bash -c 'grep -qF "plasma-fusion update" "$0" && [ ! -s "$1" ]' "$STDOUT" "$STDERR"
run_cli update -h
check "update -h exits 0" test "$RC" = 0
run_cli update --bogus
check "update --bogus exits 2" test "$RC" = 2

# 4. status --help exits 0 without running status; unknown flags exit 2.
run_cli status --help
check "status --help exits 0" test "$RC" = 0
check "status --help prints usage to stdout without running full status" \
  bash -c 'grep -qF "plasma-fusion status" "$0" && ! grep -qF "0.10.0-test" "$0" && [ ! -s "$1" ]' "$STDOUT" "$STDERR"
run_cli status --bogus
check "status --bogus exits 2" test "$RC" = 2

# 5. status does not truncate gate status at 40 lines (last runs tail survives).
mkdir -p "$DATA/plasma-fusion/gate"
cat >"$DATA/plasma-fusion/gate/plasma-fusion-gate.sh" <<'EOF'
#!/bin/bash
if [ "${1:-}" = status ]; then
  echo "Plasma Fusion login check"
  for i in $(seq 1 42); do
    echo "  line $i"
  done
  echo "  last runs:"
  echo "    2026-12-16 sentinel-tail-line"
fi
EOF
chmod +x "$DATA/plasma-fusion/gate/plasma-fusion-gate.sh"
run_cli status
check "status exits 0 with long gate output" test "$RC" = 0
check "status preserves gate last runs past line 40" grep -qF 'sentinel-tail-line' "$STDOUT"
rm -rf "$DATA/plasma-fusion"

# 6. gate subcommand: help, unknown options, status (packaged advice), check.
run_cli gate --help
check "gate --help exits 0" test "$RC" = 0
check "gate --help prints usage to stdout with empty stderr" bash -c 'grep -qF "plasma-fusion gate" "$0" && [ ! -s "$1" ]' "$STDOUT" "$STDERR"
run_cli gate status --help
check "gate status --help exits 0" test "$RC" = 0
run_cli gate check --help
check "gate check --help exits 0" test "$RC" = 0
run_cli gate --bogus
check "gate --bogus exits 2" test "$RC" = 2
run_cli gate bogus
check "gate bogus exits 2" test "$RC" = 2
run_cli gate status --bogus
check "gate status --bogus exits 2" test "$RC" = 2

run_cli gate status
check "gate status exits 0 outside session" test "$RC" = 0
check "gate status advises plasma-fusion update when no record exists" \
  grep -qF 'no record (run plasma-fusion update)' "$STDOUT"
check "gate status does not advise raw tools/device/fusion-config.sh" \
  bash -c '! grep -qF "tools/device/fusion-config.sh" "$0"' "$STDOUT"

run_cli gate
check "gate (default) runs status and exits 0" bash -c '[ "$0" = 0 ] && grep -qF "Plasma Fusion login check" "$1"' "$RC" "$STDOUT"

run_cli gate check
check "gate check exits 0 outside session" test "$RC" = 0

# 7. setup --help prints plasma-fusion setup; setup --bogus exits 2 outside session.
run_cli setup --help
check "setup --help exits 0 outside session" test "$RC" = 0
check "setup --help shows plasma-fusion setup in synopsis" grep -qF 'plasma-fusion setup [options]' "$STDOUT"
check "setup --help documents --flatpak" grep -qF -- '--flatpak' "$STDOUT"
check "setup --help documents --no-flatpak" grep -qF -- '--no-flatpak' "$STDOUT"
check "setup --help documents --electron-wayland" grep -qF -- '--electron-wayland' "$STDOUT"
check "setup --help documents --no-electron-wayland" grep -qF -- '--no-electron-wayland' "$STDOUT"
check "setup --help documents --shadow-csd" grep -qF -- '--shadow-csd' "$STDOUT"
check "setup --help documents --no-shadow-csd" grep -qF -- '--no-shadow-csd' "$STDOUT"
check "setup --help has empty stderr" test ! -s "$STDERR"
run_cli setup --light --help
check "setup --light --help exits 0 outside session" test "$RC" = 0
for opt in --flatpak --no-flatpak --electron-wayland --no-electron-wayland --shadow-csd --no-shadow-csd; do
  run_cli setup "$opt" --help
  check "setup $opt --help exits 0 outside session" test "$RC" = 0
done
run_cli setup --bogus
check "setup --bogus exits 2 outside session" test "$RC" = 2

# 8. restore --help / --bogus / --dry-run outside session.
run_cli restore --help
check "restore --help exits 0 outside session" test "$RC" = 0
check "restore --help has empty stderr" test ! -s "$STDERR"
run_cli restore --list
check "restore --list works through the packaged symlink outside a session" test "$RC" = 0
run_cli restore --latest --help
check "restore --latest --help exits 0 outside session" test "$RC" = 0
run_cli restore --bogus
check "restore --bogus exits 2 outside session" test "$RC" = 2
run_cli restore --dry-run
check "restore --dry-run outside session exits 1 with session note" \
  bash -c '[ "$0" = 1 ] && grep -qF "inside your Plasma session" "$1"' "$RC" "$STDERR"

# 9. version --help / --bogus.
run_cli version --help
check "version --help exits 0" test "$RC" = 0
check "version --help writes usage to stdout" grep -qF 'plasma-fusion version' "$STDOUT"
run_cli version --bogus
check "version --bogus exits 2" test "$RC" = 2

# 10. wallpaper-video --help and fit --help exit 0; unknown options exit 2.
run_cli wallpaper-video --help
check "wallpaper-video --help exits 0" test "$RC" = 0
check "wallpaper-video --help writes to stdout with empty stderr" bash -c 'grep -qF "wallpaper-video fit" "$0" && [ ! -s "$1" ]' "$STDOUT" "$STDERR"
run_cli wallpaper-video -h
check "wallpaper-video -h exits 0" test "$RC" = 0
run_cli wallpaper-video fit --help
check "wallpaper-video fit --help exits 0" test "$RC" = 0
check "wallpaper-video fit --help prints usage, not unreadable file error" \
  bash -c 'grep -qF "wallpaper-video fit" "$0" && [ ! -s "$1" ]' "$STDOUT" "$STDERR"
run_cli wallpaper-video fit -h
check "wallpaper-video fit -h exits 0" test "$RC" = 0
run_cli wallpaper-video --bogus
check "wallpaper-video --bogus exits 2" test "$RC" = 2
run_cli wallpaper-video fit --bogus
check "wallpaper-video fit --bogus exits 2" test "$RC" = 2

# 10b. export, import, and tiling-shortcuts --help / -h and unknown flags outside a session.
for sub in export import tiling-shortcuts; do
  run_cli "$sub" --help
  check "$sub --help exits 0 outside session" test "$RC" = 0
  check "$sub --help writes to stdout with empty stderr" bash -c 'grep -qF "plasma-fusion $2" "$0" && [ ! -s "$1" ]' "$STDOUT" "$STDERR" "$sub"
  run_cli "$sub" -h
  check "$sub -h exits 0 outside session" test "$RC" = 0
  run_cli "$sub" --bogus
  check "$sub --bogus exits 2 outside session" test "$RC" = 2
  run_cli "$sub" --help --bogus
  check "$sub --help --bogus exits 2 outside session" test "$RC" = 2
done
for act in status check apply clear; do
  run_cli tiling-shortcuts "$act" --help
  check "tiling-shortcuts $act --help exits 0 outside session" test "$RC" = 0
  check "tiling-shortcuts $act --help has empty stderr" test ! -s "$STDERR"
  run_cli tiling-shortcuts "$act" --bogus
  check "tiling-shortcuts $act --bogus exits 2 outside session" test "$RC" = 2
done

# 10c. workspace-sets --help / -h, unknown flags, subcommand help, and staged-tree dispatch offline.
run_cli workspace-sets --help
check "workspace-sets --help exits 0 outside session" test "$RC" = 0
check "workspace-sets --help writes to stdout with empty stderr" \
  bash -c 'grep -qF "plasma-fusion workspace-sets" "$0" && [ ! -s "$1" ]' "$STDOUT" "$STDERR"
run_cli workspace-sets -h
check "workspace-sets -h exits 0 outside session" test "$RC" = 0
check "workspace-sets -h has empty stderr" test ! -s "$STDERR"
run_cli workspace-sets --bogus
check "workspace-sets --bogus exits 2 outside session" test "$RC" = 2
check "workspace-sets --bogus writes error to stderr" test -s "$STDERR"
run_cli workspace-sets --help --bogus
check "workspace-sets --help --bogus exits 2 outside session" test "$RC" = 2
check "workspace-sets --help --bogus writes error to stderr" test -s "$STDERR"
for act in list show save open review retry remove; do
  run_cli workspace-sets "$act" --help
  check "workspace-sets $act --help exits 0 outside session" test "$RC" = 0
  check "workspace-sets $act --help has empty stderr" test ! -s "$STDERR"
  run_cli workspace-sets "$act" --bogus
  check "workspace-sets $act --bogus exits 2 outside session" test "$RC" = 2
done
run_cli workspace-sets list --json
check "workspace-sets list --json works from packaged libexec offline" \
  bash -c '[ "$0" = 0 ] && grep -qF "\"sets\"" "$1" && [ ! -s "$2" ]' "$RC" "$STDOUT" "$STDERR"
# Staged-tree helper in $HOME/.local/libexec/plasma-fusion/ takes precedence over packaged libexec.
STAGED_HOME=$WORK/staged-home
mkdir -p "$STAGED_HOME/.local/libexec/plasma-fusion" "$STAGED_HOME/.local/share" "$STAGED_HOME/.local/state" "$STAGED_HOME/.config"
cat >"$STAGED_HOME/.local/libexec/plasma-fusion/plasma-fusion-workspace-set" <<'EOF'
#!/bin/bash
printf 'staged-helper:%s:%s\n' "${PF_CLI_NAME:-}" "$*"
EOF
chmod +x "$STAGED_HOME/.local/libexec/plasma-fusion/plasma-fusion-workspace-set"
env -u DBUS_SESSION_BUS_ADDRESS -u XDG_RUNTIME_DIR \
  HOME="$STAGED_HOME" XDG_DATA_HOME="$STAGED_HOME/.local/share" XDG_STATE_HOME="$STAGED_HOME/.local/state" \
  XDG_CONFIG_HOME="$STAGED_HOME/.config" XDG_DATA_DIRS="$PKG/share" PF_GREETER_ROOT="$WORK/root" \
  bash "$PKG/bin/plasma-fusion" workspace-sets list --json >"$STDOUT" 2>"$STDERR"
RC=$?
check "workspace-sets prefers staged HOME helper when present" \
  bash -c '[ "$0" = 0 ] && grep -qxF "staged-helper:plasma-fusion workspace-sets:list --json" "$1" && [ ! -s "$2" ]' "$RC" "$STDOUT" "$STDERR"

# 11. plasma-fusion-gate.sh direct --help, no set -e, and packaged PF_GATE_TOOL notification.
env -i HOME="" PATH="$PATH" bash "$GATE_SH" --help >"$STDOUT" 2>"$STDERR"
RC=$?
check "plasma-fusion-gate.sh --help exits 0 even with empty HOME" test "$RC" = 0
check "plasma-fusion-gate.sh --help lists subcommands on stdout with empty stderr" \
  bash -c 'grep -qF "status" "$0" && grep -qF "check" "$0" && grep -qF "deploy" "$0" && [ ! -s "$1" ]' "$STDOUT" "$STDERR"
check "plasma-fusion-gate.sh does not enable set -e" \
  bash -c '! grep -Eq "^[[:space:]]*set[[:space:]]+-[a-zA-Z]*e" "$0"' "$GATE_SH"

# Dev checkout gate status (no packaged markers) still advises tools/device/fusion-config.sh.
DEV_H=$WORK/dev-home
mkdir -p "$DEV_H"
env -i HOME="$DEV_H" PATH="$PATH" XDG_DATA_DIRS="$WORK/empty-xdg" bash "$GATE_SH" status >"$STDOUT" 2>"$STDERR"
check "dev gate status without package still advises tools/device/fusion-config.sh" \
  grep -qF 'no record (run tools/device/fusion-config.sh)' "$STDOUT"

# Gate deploy with PF_GATE_TOOL="plasma-fusion update" records tool=plasma-fusion update and
# queues a Safe Mode notification advising plasma-fusion update.
GATE_H=$WORK/gate-home
GATE_BIN=$WORK/gate-bin
GATE_ROOT=$WORK/gate-root
mkdir -p "$GATE_H/.config/systemd/user/plasma-kwin_wayland.service.d" \
  "$GATE_H/.local/share/plasma/shells/org.plasmafusion.lockshell" \
  "$GATE_ROOT/var/lib/rpm" "$GATE_BIN" "$WORK/gate-xdg"
: >"$GATE_ROOT/var/lib/rpm/rpmdb.sqlite"
printf '[Service]\nEnvironment=KWIN_LOCK=1\n' >"$GATE_H/.config/systemd/user/plasma-kwin_wayland.service.d/plasma-fusion-lockscreen.conf"
printf 'lockshell\n' >"$GATE_H/.local/share/plasma/shells/org.plasmafusion.lockshell/main.qml"
printf '[KDE]\nLookAndFeelPackage=org.plasmafusion.dark.desktop\n' >"$GATE_H/.config/kdeglobals"
cat >"$GATE_BIN/rpm" <<'EOF'
#!/bin/bash
cat <<'OUT'
plasma-workspace=6.8.4
plasma-desktop=6.8.4
kwin=6.8.4
kscreenlocker=6.8.4
libplasma=6.8.4
kdecoration=6.8.4
qt6-qtbase=6.11.3
qt6-qtdeclarative=6.11.3
OUT
EOF
chmod +x "$GATE_BIN/rpm"
env -i HOME="$GATE_H" PATH="$GATE_BIN:$PATH" XDG_DATA_DIRS="$WORK/gate-xdg" XDG_CONFIG_DIRS="$WORK/gate-xdg" \
  PF_GATE_RPM="$GATE_BIN/rpm" PF_GATE_ROOT="$GATE_ROOT" PF_GATE_TOOL="plasma-fusion update" \
  bash "$GATE_SH" deploy >"$STDOUT" 2>"$STDERR"
RC=$?
check "gate deploy accepts PF_GATE_TOOL='plasma-fusion update'" \
  bash -c '[ "$0" = 0 ] && grep -qxF "tool=plasma-fusion update" "$1"' "$RC" "$GATE_H/.local/state/plasma-fusion/gate/tested"
env -i HOME="$GATE_H" PATH="$GATE_BIN:$PATH" XDG_DATA_DIRS="$WORK/gate-xdg" XDG_CONFIG_DIRS="$WORK/gate-xdg" \
  PF_GATE_RPM="$GATE_BIN/rpm" PF_GATE_ROOT="$GATE_ROOT" PF_GATE_FAKE_VERSIONS="kwin=6.9.0 kscreenlocker=6.9.0" \
  bash "$GATE_SH" login >"$STDOUT" 2>"$STDERR"
check "gate Safe Mode notification advises plasma-fusion update" \
  grep -qF 'To check and switch back, run plasma-fusion update.' "$GATE_H/.local/state/plasma-fusion/gate/notify"

# 12. fusion-config.sh packaged helpers choose plasma-fusion update / plasma-fusion restore.
LIB=$WORK/config-helpers.sh
awk '
  /^(is_packaged_cli|gate_tool_command|restore_command)\(\) \{/ { on = 1 }
  on { print }
  on && /^}/ { on = 0 }
' "$CONFIG_SH" >"$LIB"
pkg_gate=$(bash -c '. "$1"; PF_CLI_NAME="plasma-fusion setup" HERE=/tmp/dev gate_tool_command' _ "$LIB" 2>/dev/null || true)
usr_gate=$(bash -c '. "$1"; PF_CLI_NAME="" HERE=/usr/share/plasma-fusion/tools/device gate_tool_command' _ "$LIB" 2>/dev/null || true)
nix_gate=$(bash -c '. "$1"; PF_CLI_NAME="" HERE=/run/current-system/sw/share/plasma-fusion/tools/device gate_tool_command' _ "$LIB" 2>/dev/null || true)
dev_gate=$(bash -c '. "$1"; PF_CLI_NAME="" HERE=/home/dev/pf/tools/device gate_tool_command' _ "$LIB" 2>/dev/null || true)
pkg_rest=$(bash -c '. "$1"; PF_CLI_NAME="plasma-fusion setup" HERE=/tmp/dev restore_command /bk/1' _ "$LIB" 2>/dev/null || true)
dev_rest=$(bash -c '. "$1"; PF_CLI_NAME="" HERE=/home/dev/pf/tools/device restore_command /bk/1' /home/dev/pf/tools/device/fusion-config.sh "$LIB" 2>/dev/null || true)
check "fusion-config.sh sets PF_GATE_TOOL='plasma-fusion update' via PF_CLI_NAME" test "$pkg_gate" = "plasma-fusion update"
check "fusion-config.sh sets PF_GATE_TOOL='plasma-fusion update' under /usr/" test "$usr_gate" = "plasma-fusion update"
check "fusion-config.sh sets PF_GATE_TOOL='plasma-fusion update' under /run/current-system/sw/" test "$nix_gate" = "plasma-fusion update"
check "fusion-config.sh keeps source-tree path in dev checkout" test "$dev_gate" = "/home/dev/pf/tools/device/fusion-config.sh"
check "fusion-config.sh prints 'plasma-fusion restore <BACKUP>' when packaged" test "$pkg_rest" = "plasma-fusion restore /bk/1"
check "fusion-config.sh keeps fusion-restore.sh path in dev checkout" test "$dev_rest" = "/home/dev/pf/tools/device/fusion-restore.sh /bk/1"
check "fusion-config.sh removes phantom KCM 'What changed' comment" \
  bash -c '! grep -qF "What changed" "$0"' "$CONFIG_SH"

# 13. KCM restore dialog mentions plasma-fusion restore and metadata keywords are present.
check "KCM restoreDialog.subtitle mentions plasma-fusion restore" \
  python3 -c '
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"id:\s*restoreDialog\b.*?standardButtons:", text, re.S)
assert m and "plasma-fusion restore" in m.group(0)
' "$KCM_QML"
check "KCM metadata includes expanded X-KDE-Keywords" \
  python3 -c '
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
kws = {k.strip() for k in data["X-KDE-Keywords"].split(",")}
want = {
    "touchpad", "gestures", "dock", "auto-hide", "island", "meters",
    "lock screen", "notifications", "launcher", "export", "import",
    "video wallpaper", "app icons", "Plasma Fusion", "restore", "baloo",
    "tiling", "dynamic tiling", "shortcuts", "vim", "presets",
}
missing = sorted(want - kws)
assert not missing, f"missing keywords: {missing}"
' "$KCM_JSON"

# 14. plasma-fusion status Flatpak theme access hint & LibreOffice Qt6/KF6 VCL advisory.
STATUS_SYS=$WORK/status-sys
STATUS_BIN=$WORK/status-bin
STATUS_LO=$WORK/status-lo
STATUS_H=$WORK/status-home
mkdir -p "$STATUS_SYS" "$STATUS_BIN" "$STATUS_LO/program" "$STATUS_H/.local/share" "$STATUS_H/.local/state" "$STATUS_H/.config"
for t in awk bash cat dirname grep head mkdir python3 readlink rm sed timeout tr wc; do
  ln -sf "$(command -v "$t")" "$STATUS_SYS/$t"
done
run_status_isolated() { # EXTRA_ENV...
  env -i PATH="$STATUS_BIN:$STATUS_SYS" HOME="$STATUS_H" \
    XDG_DATA_HOME="$STATUS_H/.local/share" XDG_STATE_HOME="$STATUS_H/.local/state" \
    XDG_CONFIG_HOME="$STATUS_H/.config" XDG_DATA_DIRS="$PKG/share" PF_GREETER_ROOT="$WORK/root" \
    "$@" bash "$PKG/bin/plasma-fusion" status >"$STDOUT" 2>"$STDERR"
  RC=$?
}

# 14a. Neither flatpak nor libreoffice in PATH -> neither line appears.
run_status_isolated PF_LIBREOFFICE_PROGRAM_DIRS="$STATUS_LO/program"
check "status without flatpak omits Flatpak theme access line" bash -c '! grep -qF "Flatpak theme access:" "$0"' "$STDOUT"
check "status without libreoffice omits LibreOffice VCL warning" bash -c '! grep -qF "LibreOffice Qt6/KF6 VCL" "$0"' "$STDOUT"

# 14b. flatpak with zero apps -> quiet; flatpak with an app -> off / partial / on.
cat >"$STATUS_BIN/flatpak" <<'EOF'
#!/bin/bash
[ -f "$FAKE_FP_APPS" ] && cat "$FAKE_FP_APPS"
EOF
chmod +x "$STATUS_BIN/flatpak"
run_status_isolated FAKE_FP_APPS="$WORK/no-apps" PF_LIBREOFFICE_PROGRAM_DIRS="$STATUS_LO/program"
check "status with flatpak but zero apps omits Flatpak theme access line" \
  bash -c '! grep -qF "Flatpak theme access:" "$0"' "$STDOUT"
printf 'org.gnome.Calculator\n' >"$WORK/fp-apps"
run_status_isolated FAKE_FP_APPS="$WORK/fp-apps" PF_LIBREOFFICE_PROGRAM_DIRS="$STATUS_LO/program"
check "status with Flatpak apps and no overrides reports Flatpak theme access: off with setup --flatpak hint" \
  grep -qF "Flatpak theme access: off (run 'plasma-fusion setup --flatpak' to share GTK/font/icon config read-only)" "$STDOUT"
mkdir -p "$STATUS_H/.local/share/flatpak/overrides"
printf '[Context]\nfilesystems=xdg-config/gtk-3.0:ro;\n' >"$STATUS_H/.local/share/flatpak/overrides/global"
run_status_isolated FAKE_FP_APPS="$WORK/fp-apps" PF_LIBREOFFICE_PROGRAM_DIRS="$STATUS_LO/program"
check "status with partial Flatpak overrides reports partial with setup --flatpak hint" \
  grep -qF "Flatpak theme access: partial (run 'plasma-fusion setup --flatpak' to share GTK/font/icon config read-only)" "$STDOUT"
printf '[Context]\nfilesystems=xdg-config/gtk-3.0:ro;xdg-config/gtk-4.0:ro;xdg-config/fontconfig:ro;!xdg-data/icons;\n' \
  >"$STATUS_H/.local/share/flatpak/overrides/global"
run_status_isolated FAKE_FP_APPS="$WORK/fp-apps" PF_LIBREOFFICE_PROGRAM_DIRS="$STATUS_LO/program"
check "status with explicit Flatpak denial reports denial separately without recommending setup --flatpak to fix it" \
  bash -c 'grep -qF "Flatpak theme access: partial (denied by override: xdg-data/icons;" "$0" && grep -qF "preserves explicit denials" "$0"' "$STDOUT"
printf '[Context]\nfilesystems=xdg-config/gtk-3.0:ro;xdg-config/gtk-4.0:ro;xdg-config/fontconfig:ro;xdg-data/icons:ro;\n' \
  >"$STATUS_H/.local/share/flatpak/overrides/global"
run_status_isolated FAKE_FP_APPS="$WORK/fp-apps" PF_LIBREOFFICE_PROGRAM_DIRS="$STATUS_LO/program"
check "status with all four Flatpak overrides reports Flatpak theme access: on" \
  bash -c 'grep -qF "Flatpak theme access: on" "$0" && ! grep -qF "setup --flatpak" "$0"' "$STDOUT"

# 14c. Host libreoffice (and soffice-only hosts) without Qt6/KF6 VCL plugin warn; with kf6 or qt6 stay quiet.
printf '#!/bin/sh\nexit 0\n' >"$STATUS_BIN/soffice"
chmod +x "$STATUS_BIN/soffice"
: >"$STATUS_LO/program/libvclplug_gtk3lo.so"
run_status_isolated FAKE_FP_APPS="$WORK/no-apps" PF_LIBREOFFICE_PROGRAM_DIRS="$STATUS_LO/program"
check "status warns on soffice-only host lacking libvclplug_kf6lo.so and libvclplug_qt6lo.so" \
  bash -c 'grep -qF "LibreOffice Qt6/KF6 VCL plugin is missing" "$0" && grep -qF "libreoffice-kf6" "$0"' "$STDOUT"
rm -f "$STATUS_BIN/soffice"
printf '#!/bin/sh\nexit 0\n' >"$STATUS_BIN/libreoffice"
chmod +x "$STATUS_BIN/libreoffice"
run_status_isolated FAKE_FP_APPS="$WORK/no-apps" PF_LIBREOFFICE_PROGRAM_DIRS="$STATUS_LO/program"
check "status warns when host libreoffice lacks libvclplug_kf6lo.so and libvclplug_qt6lo.so" \
  bash -c 'grep -qF "LibreOffice Qt6/KF6 VCL plugin is missing" "$0" && grep -qF "libreoffice-kf6" "$0" && grep -qF "gtk3" "$0"' "$STDOUT"
: >"$STATUS_LO/program/libvclplug_kf6lo.so"
run_status_isolated FAKE_FP_APPS="$WORK/no-apps" PF_LIBREOFFICE_PROGRAM_DIRS="$STATUS_LO/program"
check "status stays quiet when libvclplug_kf6lo.so is installed" \
  bash -c '! grep -qF "LibreOffice Qt6/KF6 VCL" "$0"' "$STDOUT"
rm -f "$STATUS_LO/program/libvclplug_kf6lo.so"
: >"$STATUS_LO/program/libvclplug_qt6lo.so"
run_status_isolated FAKE_FP_APPS="$WORK/no-apps" PF_LIBREOFFICE_PROGRAM_DIRS="$STATUS_LO/program"
check "status stays quiet when libvclplug_qt6lo.so is installed" \
  bash -c '! grep -qF "LibreOffice Qt6/KF6 VCL" "$0"' "$STDOUT"

echo "cli-help-test: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
