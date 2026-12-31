#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Unit tests for Plasma Fusion's cross-toolkit compatibility setup and restore helpers in
# tools/device/fusion-config.sh and tools/device/fusion-restore.sh:
#   1. Reversible ~/.icons/default/index.theme cursor fallback (backup, creation, idempotence,
#      user-owned preservation, update behavior, restore + empty dir cleanup, no XCURSOR_* env).
#   2. Opt-in reversible Flatpak user overrides (--flatpak / --no-flatpak / restore).
#   3. Opt-in reversible legacy Electron Wayland toggle (--electron-wayland / --no-electron-wayland).
#   4. LibreOffice soffice scale-guard installation and restore cleanup.
# Test tooling only, not installed; runs completely offline in a scratch directory.
#
#   compat-setup-unit.sh BASE
#
# BASE must be a parent directory on disk (not /tmp); a unique scratch subdirectory is created
# inside BASE and removed on exit so the caller's directory is never deleted.
set -euo pipefail
BASE_PARENT=${1:?scratch parent directory}
BASE_PARENT=$(realpath -m -- "$BASE_PARENT")
case $BASE_PARENT in /tmp/* | /tmp) echo "use a directory on disk, not /tmp" >&2; exit 2 ;; esac
HERE=$(cd "$(dirname "$0")" && pwd)
TOOL=$HERE/../fusion-config.sh
RESTORE=$HERE/../fusion-restore.sh
mkdir -p "$BASE_PARENT"
BASE=$(mktemp -d "$BASE_PARENT/pf-compat-setup-unit.XXXXXXXX")
trap 'rm -rf "$BASE"' EXIT

extract() {
  local name
  for name in "$@"; do
    awk -v n="$name" '
      $0 ~ "^" n "\\(\\) \\{" { on = 1; print; if ($0 ~ /\}[[:space:]]*$/) exit; next }
      on { print } on && /^}/ { exit }' "$TOOL"
  done
}

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; }

# ---------- 1. Cursor fallback (~/.icons/default/index.theme) ----------

CURSOR_LIB=$BASE/cursor-lib.sh
{
  grep -m1 '^CURSOR_THEME=' "$TOOL" || true
  grep -m1 '^CURSOR_DEFAULT_REL=' "$TOOL" || true
  grep -m1 '^CURSOR_DEFAULT_MARKER=' "$TOOL" || true
  extract note install_text data_path cursor_default_text ensure_default_cursor_theme session_env
} >"$CURSOR_LIB"
grep -q '^ensure_default_cursor_theme() {' "$CURSOR_LIB" ||
  { echo "FAIL: ensure_default_cursor_theme was not found in fusion-config.sh"; exit 1; }
grep -q 'CURSOR_DEFAULT_REL' "$TOOL" ||
  { echo "FAIL: CURSOR_DEFAULT_REL was not found in fusion-config.sh"; exit 1; }
grep -q 'CURSOR_DEFAULT_REL' < <(awk '/^BACKUP_HOME=\(/ { on = 1 } on { print } on && /\)$/ { exit }' "$TOOL") ||
  { echo "FAIL: CURSOR_DEFAULT_REL is not in BACKUP_HOME"; exit 1; }

CURSOR_UNDO=$BASE/cursor-undo.sh
{
  printf 'source %q\n' "$HERE/../restore-common.sh"
  awk '/^while read -r state path / { on = 1 } on { print } on && /^done <"\$BACKUP\/manifest"/ { exit }' "$RESTORE"
  awk '/^# 3d\. Compatibility fallbacks/ { on = 1 } on && /^# 4\. Reload\./ { exit } on { print }' "$RESTORE"
  awk '/# Directories these runs created and the restore emptied\./ { on = 1 } on { print } on && /^  done$/ { exit }' "$RESTORE"
} >"$CURSOR_UNDO"

run_cursor_step() { # CASE_DIR [DRY]
  local cdir=$1 dry=${2:-0}
  env -i PATH="/usr/bin:/bin" HOME="$cdir/home" XDG_DATA_HOME="$cdir/home/.local/share" \
    XDG_DATA_DIRS="$cdir/share" bash -c '
    set -euo pipefail
    DRY=$2 CHANGES=0 DATA=$HOME/.local/share INSTALL=
    . "$1"
    ensure_default_cursor_theme
    echo "changes=$CHANGES"' _ "$CURSOR_LIB" "$dry"
}

run_cursor_undo() { # CASE_DIR [DRY]
  local cdir=$1 dry=${2:-0}
  env -i PATH="/usr/bin:/bin" HOME="$cdir/home" bash -c '
    set -euo pipefail
    note() { printf "  %s\n" "$*"; }
    run() { if [ "$DRY" = 1 ]; then note "would: $*"; else "$@"; fi; }
    DRY=$2 DATA=$HOME/.local/share CONFIG=$HOME/.config STATE=$HOME/.local/state/plasma-fusion
    BACKUP=$3 LATER=()
    . "$1"' _ "$CURSOR_UNDO" "$dry" "$cdir/backup"
}

backup_cursor_file() { # CASE_DIR
  local cdir=$1 rel=.icons/default/index.theme
  mkdir -p "$cdir/backup"
  : >"$cdir/backup/manifest"
  if [ -e "$cdir/home/$rel" ] || [ -L "$cdir/home/$rel" ]; then
    mkdir -p "$cdir/backup/home/$(dirname "$rel")"
    cp -a "$cdir/home/$rel" "$cdir/backup/home/$rel"
    echo "present-file $rel" >>"$cdir/backup/manifest"
  else
    echo "absent-file $rel" >>"$cdir/backup/manifest"
  fi
}

# 1a. Missing ~/.icons/default/index.theme -> created cleanly, idempotent on second run, removed on restore.
C=$BASE/cursor-fresh
mkdir -p "$C/home/.local/share" "$C/share"
backup_cursor_file "$C"
out=$(run_cursor_step "$C" 1)
if [ ! -e "$C/home/.icons/default/index.theme" ] && grep -q 'changes=1' <<<"$out"; then
  ok "1a cursor fallback dry-run reports change without writing"
else
  bad "1a cursor fallback dry-run: $out"
fi
out=$(run_cursor_step "$C" 0)
if [ -f "$C/home/.icons/default/index.theme" ] &&
  grep -qxF '[Icon Theme]' "$C/home/.icons/default/index.theme" &&
  grep -qxF 'Inherits=PlasmaFusion-cursors' "$C/home/.icons/default/index.theme" &&
  grep -qF 'Managed by Plasma Fusion' "$C/home/.icons/default/index.theme" &&
  grep -q 'changes=1' <<<"$out"; then
  ok "1a cursor fallback writes managed ~/.icons/default/index.theme"
else
  bad "1a cursor fallback write: $out / $(cat "$C/home/.icons/default/index.theme" 2>&1 || true)"
fi
before=$(cat "$C/home/.icons/default/index.theme")
out=$(run_cursor_step "$C" 0)
if [ "$(cat "$C/home/.icons/default/index.theme")" = "$before" ] && grep -q 'changes=0' <<<"$out"; then
  ok "1a cursor fallback second run is idempotent"
else
  bad "1a cursor fallback second run: $out"
fi
run_cursor_undo "$C" 0 >/dev/null
if [ ! -e "$C/home/.icons/default/index.theme" ] && [ ! -d "$C/home/.icons/default" ] && [ ! -d "$C/home/.icons" ]; then
  ok "1a restore removes created ~/.icons/default/index.theme and empty ~/.icons/default"
else
  bad "1a restore left cursor fallback or empty directories behind"
fi

# 1b. Pre-existing user-owned ~/.icons/default/index.theme is never overwritten and restored verbatim.
C=$BASE/cursor-user
mkdir -p "$C/home/.icons/default" "$C/home/.local/share" "$C/share"
printf '[Icon Theme]\nInherits=Bibata-Modern-Ice\n' >"$C/home/.icons/default/index.theme"
orig=$(cat "$C/home/.icons/default/index.theme")
backup_cursor_file "$C"
out=$(run_cursor_step "$C" 0)
if [ "$(cat "$C/home/.icons/default/index.theme")" = "$orig" ] && grep -q 'changes=0' <<<"$out"; then
  ok "1b user-owned ~/.icons/default/index.theme is preserved untouched"
else
  bad "1b user-owned file changed: $out / $(cat "$C/home/.icons/default/index.theme")"
fi
# Even if overwritten later, restore brings back the backed-up user file verbatim.
printf 'corrupted\n' >"$C/home/.icons/default/index.theme"
run_cursor_undo "$C" 0 >/dev/null
if [ "$(cat "$C/home/.icons/default/index.theme")" = "$orig" ]; then
  ok "1b restore puts back pre-existing user ~/.icons/default/index.theme verbatim"
else
  bad "1b restore did not restore original: $(cat "$C/home/.icons/default/index.theme")"
fi

# 1c. Symlinked ~/.icons/default/index.theme (e.g. Home Manager) is preserved untouched.
C=$BASE/cursor-symlink
mkdir -p "$C/home/.icons/default" "$C/home/.local/share" "$C/share"
printf '[Icon Theme]\nInherits=Breeze_Snow\n' >"$C/external-index.theme"
ln -s "$C/external-index.theme" "$C/home/.icons/default/index.theme"
out=$(run_cursor_step "$C" 0)
if [ -L "$C/home/.icons/default/index.theme" ] && grep -q 'changes=0' <<<"$out"; then
  ok "1c symlinked ~/.icons/default/index.theme is preserved untouched"
else
  bad "1c symlinked file changed: $out"
fi

# 1d. Stale Plasma Fusion-managed file is updated cleanly; older backup without manifest row removes managed copy only.
C=$BASE/cursor-stale
mkdir -p "$C/home/.icons/default" "$C/home/.local/share" "$C/share" "$C/backup"
: >"$C/backup/manifest"
printf '[Icon Theme]\n# Managed by Plasma Fusion (fusion-config.sh); removed by fusion-restore.sh.\nInherits=OldTheme\n' \
  >"$C/home/.icons/default/index.theme"
out=$(run_cursor_step "$C" 0)
if grep -qxF 'Inherits=PlasmaFusion-cursors' "$C/home/.icons/default/index.theme" && grep -q 'changes=1' <<<"$out"; then
  ok "1d stale Fusion-managed ~/.icons/default/index.theme is refreshed"
else
  bad "1d stale managed file: $out / $(cat "$C/home/.icons/default/index.theme")"
fi
run_cursor_undo "$C" 0 >/dev/null
if [ ! -e "$C/home/.icons/default/index.theme" ]; then
  ok "1d restore against older backup removes Fusion-managed ~/.icons/default/index.theme"
else
  bad "1d restore against older backup kept Fusion-managed file"
fi
mkdir -p "$C/home/.icons/default"
printf '[Icon Theme]\nInherits=UserTheme\n' >"$C/home/.icons/default/index.theme"
run_cursor_undo "$C" 0 >/dev/null
if [ -f "$C/home/.icons/default/index.theme" ] && grep -qxF 'Inherits=UserTheme' "$C/home/.icons/default/index.theme"; then
  ok "1d restore against older backup keeps user-owned ~/.icons/default/index.theme"
else
  bad "1d restore against older backup deleted user-owned file"
fi

# 1e. plasma-fusion-session.sh never exports XCURSOR_THEME or XCURSOR_SIZE.
env_default=$(bash -c '. "$1"; session_env 0' _ "$CURSOR_LIB")
env_electron=$(bash -c '. "$1"; session_env 1' _ "$CURSOR_LIB")
if ! grep -qE 'XCURSOR_THEME|XCURSOR_SIZE' <<<"$env_default$env_electron"; then
  ok "1e plasma-fusion-session.sh never sets XCURSOR_THEME or XCURSOR_SIZE"
else
  bad "1e plasma-fusion-session.sh leaked XCURSOR_*: $env_default / $env_electron"
fi

# 1f. Section 1b gating: skips cursor fallback when PlasmaFusion-cursors is missing or user switched themes.
FONTS_STEP=$BASE/fonts-step.sh
awk '/^# ---------- 1b\. fonts and cursor ----------/ { on = 1 } on && /^# ---------- 2\. virtual desktops ----------/ { exit } on { print }' "$TOOL" >"$FONTS_STEP"
run_fonts_step() { # CASE_DIR FONTS_FLAG
  local cdir=$1 fonts_flag=$2
  env -i LC_ALL=C.UTF-8 PATH="/usr/bin:/bin" HOME="$cdir/home" XDG_CONFIG_HOME="$cdir/home/.config" \
    XDG_DATA_HOME="$cdir/home/.local/share" XDG_DATA_DIRS="$cdir/share" bash -c '
    set -euo pipefail
    DRY=0 CHANGES=0 FONTS=$3 DATA=$HOME/.local/share CONFIG=$HOME/.config INSTALL=
    UI_FONT=Manrope,9.75 SMALL_FONT=Manrope,9 TITLE_FONT=Manrope,10.5
    say() { :; }
    set_key() { kwriteconfig6 --file "$CONFIG/$1" --group "$2" --key "$3" "$4"; }
    config_write() { kwriteconfig6 "$@"; }
    plasma-apply-cursortheme() { kwriteconfig6 --file "$CONFIG/kcminputrc" --group Mouse --key cursorTheme "$1"; }
    dbus-send() { :; }
    has_name() { return 1; }
    . "$1"
    . "$2"' _ "$CURSOR_LIB" "$FONTS_STEP" "$fonts_flag" >/dev/null
}
C=$BASE/cursor-not-installed
mkdir -p "$C/home/.config" "$C/home/.local/share" "$C/share"
run_fonts_step "$C" 0
if [ ! -e "$C/home/.icons/default/index.theme" ]; then
  ok "1f uninstalled PlasmaFusion-cursors does not write ~/.icons/default/index.theme"
else
  bad "1f uninstalled cursor theme wrote ~/.icons/default/index.theme"
fi
C=$BASE/cursor-update-kept
mkdir -p "$C/home/.config" "$C/home/.local/share/icons/PlasmaFusion-cursors" "$C/share"
: >"$C/home/.local/share/icons/PlasmaFusion-cursors/index.theme"
printf '[Setup]\nFontsAndCursor=done\n' >"$C/home/.config/plasmafusionrc"
printf '[Mouse]\ncursorTheme=PlasmaFusion-cursors\n' >"$C/home/.config/kcminputrc"
run_fonts_step "$C" 0
if [ -f "$C/home/.icons/default/index.theme" ] &&
  grep -qxF 'Inherits=PlasmaFusion-cursors' "$C/home/.icons/default/index.theme"; then
  ok "1f update run backfills ~/.icons/default/index.theme when user kept PlasmaFusion-cursors"
else
  bad "1f update run did not backfill ~/.icons/default/index.theme"
fi
C=$BASE/cursor-update-custom
mkdir -p "$C/home/.config" "$C/home/.local/share/icons/PlasmaFusion-cursors" "$C/share"
: >"$C/home/.local/share/icons/PlasmaFusion-cursors/index.theme"
printf '[Setup]\nFontsAndCursor=done\n' >"$C/home/.config/plasmafusionrc"
printf '[Mouse]\ncursorTheme=Adwaita\n' >"$C/home/.config/kcminputrc"
run_fonts_step "$C" 0
if [ ! -e "$C/home/.icons/default/index.theme" ]; then
  ok "1f update run skips ~/.icons/default/index.theme when user chose another cursor theme"
else
  bad "1f update run wrote ~/.icons/default/index.theme despite custom cursorTheme=Adwaita"
fi

# ---------- 2. Opt-in reversible Flatpak user overrides ----------

FLATPAK_LIB=$BASE/flatpak-lib.sh
{
  awk '/^FLATPAK_FILESYSTEMS=\(/ { on = 1 } on { print } on && /\)$/ { exit }' "$TOOL"
  extract note flatpak_missing_overrides flatpak_remove_entries flatpak_state_update ensure_flatpak_overrides
} >"$FLATPAK_LIB"
grep -q '^ensure_flatpak_overrides() {' "$FLATPAK_LIB" ||
  { echo "FAIL: ensure_flatpak_overrides was not found in fusion-config.sh"; exit 1; }

FLATPAK_RESTORE_LIB=$BASE/flatpak-restore.sh
{
  printf 'source %q\n' "$HERE/../restore-common.sh"
  awk '/^flatpak_remove_entries\(\) \{/ { on = 1 } on { print } on && /^}/ { exit }' "$RESTORE"
  awk '/^flatpak_add_entries\(\) \{/ { on = 1 } on { print } on && /^}/ { exit }' "$RESTORE"
  awk '/^restore_flatpak_overrides\(\) \{/ { on = 1 } on { print } on && /^}/ { exit }' "$RESTORE"
  awk '/# Directories these runs created and the restore emptied\./ { on = 1 } on { print } on && /^  done$/ { exit }' "$RESTORE"
} >"$FLATPAK_RESTORE_LIB"
grep -q '^restore_flatpak_overrides() {' "$FLATPAK_RESTORE_LIB" ||
  { echo "FAIL: restore_flatpak_overrides was not found in fusion-restore.sh"; exit 1; }

# Mock flatpak that records invocations and mirrors `flatpak override --user --filesystem=...`.
make_fake_flatpak() { # BIN_DIR LOG_FILE
  local bindir=$1 log=$2
  mkdir -p "$bindir"
  cat >"$bindir/flatpak" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >>"$log"
if [ "\${1:-}" = override ] && [ "\${2:-}" = --user ]; then
  shift 2
  python3 - "\${XDG_DATA_HOME:-\$HOME/.local/share}/flatpak/overrides/global" "\$@" <<'PY'
import os, sys
path = sys.argv[1]
adds = [a.split("=", 1)[1] for a in sys.argv[2:] if a.startswith("--filesystem=")]
lines = open(path, encoding="utf-8").read().splitlines(True) if os.path.isfile(path) else []
os.makedirs(os.path.dirname(path), exist_ok=True)
in_ctx = False
found_ctx = False
found_fs = False
out = []
for line in lines:
    s = line.strip()
    if s.startswith("[") and s.endswith("]"):
        if in_ctx and not found_fs:
            out.append("filesystems=" + ";".join(adds) + ";\n")
            found_fs = True
        in_ctx = s == "[Context]"
        if in_ctx:
            found_ctx = True
        out.append(line)
        continue
    if in_ctx and not s.startswith("#") and "=" in line:
        k, v = line.split("=", 1)
        if k.strip() == "filesystems":
            toks = [t.strip() for t in v.strip().split(";") if t.strip()]
            for a in adds:
                if a not in toks:
                    toks.append(a)
            out.append("filesystems=" + ";".join(toks) + ";\n")
            found_fs = True
            continue
    out.append(line)
if in_ctx and not found_fs:
    out.append("filesystems=" + ";".join(adds) + ";\n")
elif not found_ctx:
    if out and out[-1].strip():
        out.append("\n")
    out.append("[Context]\n")
    out.append("filesystems=" + ";".join(adds) + ";\n")
with open(path, "w", encoding="utf-8") as fh:
    fh.writelines(out)
PY
fi
EOF
  chmod +x "$bindir/flatpak"
}

SYS_NO_FP=$BASE/sys-no-fp
mkdir -p "$SYS_NO_FP"
for t in bash cat chmod cmp cp date dirname grep head install ln mkdir mktemp mv python3 readlink rm rmdir sed sort stat tail touch wc; do
  ln -sf "$(command -v "$t")" "$SYS_NO_FP/$t"
done

run_flatpak_step() { # CASE_DIR MODE DRY BACKUP_DIR [EXTRA_BIN]
  local cdir=$1 mode=$2 dry=$3 bk=$4 extra=${5:-}
  local p=$SYS_NO_FP
  [ -z "$extra" ] || p=$extra:$p
  mkdir -p "$bk" "$cdir/home/.local/share" "$cdir/home/.local/state/plasma-fusion"
  env -i PATH="$p" HOME="$cdir/home" XDG_DATA_HOME="$cdir/home/.local/share" \
    XDG_STATE_HOME="$cdir/home/.local/state" bash -c '
    set -euo pipefail
    DRY=$2 CHANGES=0 FLATPAK=$3 DATA=$HOME/.local/share STATE=$HOME/.local/state/plasma-fusion
    BACKUP=$4
    . "$1"
    ensure_flatpak_overrides
    echo "changes=$CHANGES"' _ "$FLATPAK_LIB" "$dry" "$mode" "$bk"
}

run_flatpak_restore() { # CASE_DIR DRY BACKUP_DIR [LATER_DIRS...]
  local cdir=$1 dry=$2 bk=$3
  shift 3
  env -i PATH="$SYS_NO_FP" HOME="$cdir/home" XDG_DATA_HOME="$cdir/home/.local/share" \
    XDG_STATE_HOME="$cdir/home/.local/state" bash -c '
    set -euo pipefail
    note() { printf "  %s\n" "$*"; }
    run() { if [ "$DRY" = 1 ]; then note "would: $*"; else "$@"; fi; }
    lib=$1 DRY=$2 DATA=$HOME/.local/share CONFIG=$HOME/.config STATE=$HOME/.local/state/plasma-fusion
    BACKUP=$3
    shift 3
    LATER=("$@")
    . "$lib"
    restore_flatpak_overrides' _ "$FLATPAK_RESTORE_LIB" "$dry" "$bk" "$@"
}

# 2a. Plain setup (FLATPAK="") never mutates flatpak overrides even when flatpak is installed.
C=$BASE/fp-default
make_fake_flatpak "$C/bin" "$C/fp.log"
out=$(run_flatpak_step "$C" "" 0 "$C/bk1" "$C/bin")
if [ ! -e "$C/home/.local/share/flatpak/overrides/global" ] && [ ! -e "$C/fp.log" ] && grep -q 'changes=0' <<<"$out"; then
  ok "2a plain setup leaves Flatpak overrides untouched"
else
  bad "2a plain setup mutated Flatpak: $out"
fi

# 2b. --flatpak without flatpak binary installed skips cleanly.
C=$BASE/fp-missing-bin
out=$(run_flatpak_step "$C" enable 0 "$C/bk1")
if [ ! -e "$C/home/.local/share/flatpak/overrides/global" ] && grep -q 'not installed' <<<"$out" && grep -q 'changes=0' <<<"$out"; then
  ok "2b --flatpak without flatpak binary skips cleanly"
else
  bad "2b --flatpak without flatpak: $out"
fi

# 2c. --flatpak on fresh home: dry-run, apply, idempotence, exact restore + empty dir cleanup.
C=$BASE/fp-fresh
make_fake_flatpak "$C/bin" "$C/fp.log"
out=$(run_flatpak_step "$C" enable 1 "$C/bk-dry" "$C/bin")
if [ ! -e "$C/home/.local/share/flatpak/overrides/global" ] && [ ! -e "$C/fp.log" ] && grep -q 'changes=1' <<<"$out"; then
  ok "2c --flatpak --dry-run reports change without touching files or running flatpak"
else
  bad "2c --flatpak --dry-run: $out"
fi
out=$(run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin")
GLOBAL=$C/home/.local/share/flatpak/overrides/global
if [ -f "$GLOBAL" ] &&
  grep -q 'xdg-config/gtk-3.0:ro' "$GLOBAL" &&
  grep -q 'xdg-config/gtk-4.0:ro' "$GLOBAL" &&
  grep -q 'xdg-config/fontconfig:ro' "$GLOBAL" &&
  grep -q 'xdg-data/icons:ro' "$GLOBAL" &&
  [ -f "$C/home/.local/state/plasma-fusion/flatpak-overrides" ] &&
  grep -q 'changes=1' <<<"$out"; then
  ok "2c --flatpak applies all four read-only overrides and records state"
else
  bad "2c --flatpak apply: $out / $(cat "$GLOBAL" 2>&1 || true)"
fi
calls_before=$(wc -l <"$C/fp.log")
out=$(run_flatpak_step "$C" enable 0 "$C/bk2" "$C/bin")
calls_after=$(wc -l <"$C/fp.log")
if [ "$calls_before" = "$calls_after" ] && grep -q 'changes=0' <<<"$out"; then
  ok "2c --flatpak second run is idempotent (no redundant flatpak call)"
else
  bad "2c --flatpak idempotence: calls $calls_before -> $calls_after, out=$out"
fi
run_flatpak_restore "$C" 1 "$C/bk1" >/dev/null
if [ -f "$GLOBAL" ] && [ -f "$C/home/.local/state/plasma-fusion/flatpak-overrides" ]; then
  ok "2c restore --dry-run leaves Flatpak overrides intact"
else
  bad "2c restore --dry-run mutated files"
fi
run_flatpak_restore "$C" 0 "$C/bk1" >/dev/null
if [ ! -e "$GLOBAL" ] && [ ! -e "$C/home/.local/state/plasma-fusion/flatpak-overrides" ] &&
  [ ! -d "$C/home/.local/share/flatpak" ]; then
  ok "2c restore removes created Flatpak global overrides, state manifest, and empty dirs"
else
  bad "2c restore left Flatpak artifacts behind"
fi

# 2d. Pre-existing global overrides: preserves rw/denied entries, adds only missing ones, byte-exact restore.
C=$BASE/fp-existing
make_fake_flatpak "$C/bin" "$C/fp.log"
GLOBAL=$C/home/.local/share/flatpak/overrides/global
mkdir -p "$(dirname "$GLOBAL")"
cat >"$GLOBAL" <<'EOF'
# User custom overrides
[Context]
filesystems=home;xdg-config/gtk-3.0;!xdg-data/icons;

[Environment]
FOO=bar
EOF
orig=$(cat "$GLOBAL")
out=$(run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin")
if grep -q 'xdg-config/gtk-3.0;' "$GLOBAL" &&
  ! grep -q 'xdg-config/gtk-3.0:ro' "$GLOBAL" &&
  grep -q '!xdg-data/icons;' "$GLOBAL" &&
  ! grep -q 'xdg-data/icons:ro' "$GLOBAL" &&
  grep -q 'xdg-config/gtk-4.0:ro' "$GLOBAL" &&
  grep -q 'xdg-config/fontconfig:ro' "$GLOBAL" &&
  grep -q 'FOO=bar' "$GLOBAL" &&
  [ "$(wc -l <"$C/home/.local/state/plasma-fusion/flatpak-overrides")" -eq 2 ]; then
  ok "2d --flatpak preserves user rw/denied entries and records only newly added ones"
else
  bad "2d --flatpak pre-existing merge: $(cat "$GLOBAL") / state: $(cat "$C/home/.local/state/plasma-fusion/flatpak-overrides" 2>&1 || true)"
fi
run_flatpak_restore "$C" 0 "$C/bk1" >/dev/null
if [ "$(cat "$GLOBAL")" = "$orig" ] && [ ! -e "$C/home/.local/state/plasma-fusion/flatpak-overrides" ]; then
  ok "2d restore puts back pre-existing Flatpak global file byte-for-byte"
else
  bad "2d restore mismatch: $(cat "$GLOBAL")"
fi

# 2e. Pre-existing global + later user Flatseal edit: restore surgically removes only Fusion entries.
C=$BASE/fp-surgical
make_fake_flatpak "$C/bin" "$C/fp.log"
GLOBAL=$C/home/.local/share/flatpak/overrides/global
mkdir -p "$(dirname "$GLOBAL")"
printf '[Context]\nfilesystems=home;xdg-config/gtk-3.0;\n\n[Environment]\nFOO=bar\n' >"$GLOBAL"
run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin" >/dev/null
printf 'BAR=baz\n' >>"$GLOBAL"
run_flatpak_restore "$C" 0 "$C/bk1" >/dev/null
if grep -q 'home;' "$GLOBAL" &&
  grep -q 'xdg-config/gtk-3.0;' "$GLOBAL" &&
  ! grep -q 'xdg-config/gtk-4.0:ro' "$GLOBAL" &&
  ! grep -q 'xdg-config/fontconfig:ro' "$GLOBAL" &&
  ! grep -q 'xdg-data/icons:ro' "$GLOBAL" &&
  grep -q 'FOO=bar' "$GLOBAL" &&
  grep -q 'BAR=baz' "$GLOBAL"; then
  ok "2e restore surgically removes only Fusion entries while keeping later Flatseal edits"
else
  bad "2e surgical restore: $(cat "$GLOBAL")"
fi

# 2f. --no-flatpak removes only Plasma Fusion entries and is idempotent; multi-backup LATER undo works.
C=$BASE/fp-disable
make_fake_flatpak "$C/bin" "$C/fp.log"
GLOBAL=$C/home/.local/share/flatpak/overrides/global
mkdir -p "$(dirname "$GLOBAL")"
printf '[Context]\nfilesystems=home;\n' >"$GLOBAL"
run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin" >/dev/null
out=$(run_flatpak_step "$C" disable 0 "$C/bk2" "$C/bin")
if grep -qxF 'filesystems=home;' "$GLOBAL" &&
  ! grep -q ':ro' "$GLOBAL" &&
  [ ! -e "$C/home/.local/state/plasma-fusion/flatpak-overrides" ] &&
  grep -q 'changes=1' <<<"$out"; then
  ok "2f --no-flatpak removes only Fusion-added entries and preserves user entries"
else
  bad "2f --no-flatpak: $out / $(cat "$GLOBAL" 2>&1 || true)"
fi
out=$(run_flatpak_step "$C" disable 0 "$C/bk3" "$C/bin")
if grep -q 'changes=0' <<<"$out"; then
  ok "2f --no-flatpak second run is idempotent"
else
  bad "2f --no-flatpak idempotence: $out"
fi
# Timeline: B0 (no --flatpak) -> B1 (--flatpak); restoring to B0 with LATER=(B1) removes overrides.
C=$BASE/fp-later
make_fake_flatpak "$C/bin" "$C/fp.log"
GLOBAL=$C/home/.local/share/flatpak/overrides/global
run_flatpak_step "$C" "" 0 "$C/bk0" "$C/bin" >/dev/null
run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin" >/dev/null
run_flatpak_restore "$C" 0 "$C/bk0" "$C/bk1" >/dev/null
if [ ! -e "$GLOBAL" ] && [ ! -e "$C/home/.local/state/plasma-fusion/flatpak-overrides" ]; then
  ok "2f restore to earlier pre-Fusion backup undoes Flatpak overrides from a later run"
else
  bad "2f LATER restore left Flatpak overrides behind"
fi

# 2g. Real flatpak binary round-trip when flatpak is installed on the host.
if real_fp=$(command -v flatpak 2>/dev/null); then
  C=$BASE/fp-real
  mkdir -p "$C/bin"
  ln -s "$real_fp" "$C/bin/flatpak"
  GLOBAL=$C/home/.local/share/flatpak/overrides/global
  run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin" >/dev/null
  if [ -f "$GLOBAL" ] &&
    grep -q 'xdg-config/gtk-3.0:ro' "$GLOBAL" &&
    grep -q 'xdg-config/gtk-4.0:ro' "$GLOBAL" &&
    grep -q 'xdg-config/fontconfig:ro' "$GLOBAL" &&
    grep -q 'xdg-data/icons:ro' "$GLOBAL"; then
    run_flatpak_restore "$C" 0 "$C/bk1" >/dev/null
    if [ ! -e "$GLOBAL" ]; then
      ok "2g real flatpak override --user round-trip and restore"
    else
      bad "2g real flatpak restore did not remove $GLOBAL"
    fi
  else
    bad "2g real flatpak apply failed: $(cat "$GLOBAL" 2>&1 || true)"
  fi
fi

# 2h. Surgical rollback of action=disable when user made unrelated Flatseal edits afterwards.
C=$BASE/fp-disable-surgical
make_fake_flatpak "$C/bin" "$C/fp.log"
GLOBAL=$C/home/.local/share/flatpak/overrides/global
STATE_FILE=$C/home/.local/state/plasma-fusion/flatpak-overrides
run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin" >/dev/null
run_flatpak_step "$C" disable 0 "$C/bk2" "$C/bin" >/dev/null
mkdir -p "$(dirname "$GLOBAL")"
printf '[Environment]\nFLATSEAL_VAR=keep\n' >"$GLOBAL"
run_flatpak_restore "$C" 1 "$C/bk2" >/dev/null
if ! grep -q 'xdg-config/gtk-3.0:ro' "$GLOBAL" && [ ! -e "$STATE_FILE" ]; then
  ok "2h surgical disable restore --dry-run modifies neither global nor ownership state"
else
  bad "2h surgical disable restore --dry-run mutated files"
fi
run_flatpak_restore "$C" 0 "$C/bk2" >/dev/null
if grep -q 'FLATSEAL_VAR=keep' "$GLOBAL" &&
  grep -q 'xdg-config/gtk-3.0:ro' "$GLOBAL" &&
  grep -q 'xdg-config/gtk-4.0:ro' "$GLOBAL" &&
  grep -q 'xdg-config/fontconfig:ro' "$GLOBAL" &&
  grep -q 'xdg-data/icons:ro' "$GLOBAL" &&
  [ -f "$STATE_FILE" ] && [ "$(wc -l <"$STATE_FILE")" -eq 4 ]; then
  ok "2h surgical disable restore re-applies all 4 grants, keeps Flatseal edits, and restores ownership state"
else
  bad "2h surgical disable restore failed: global=$(cat "$GLOBAL" 2>&1 || true) state=$(cat "$STATE_FILE" 2>&1 || true)"
fi

# 2h2. Surgical disable rollback preserves user rw overrides added after --no-flatpak and records only re-added entries.
C=$BASE/fp-disable-surgical-rw
make_fake_flatpak "$C/bin" "$C/fp.log"
GLOBAL=$C/home/.local/share/flatpak/overrides/global
STATE_FILE=$C/home/.local/state/plasma-fusion/flatpak-overrides
run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin" >/dev/null
run_flatpak_step "$C" disable 0 "$C/bk2" "$C/bin" >/dev/null
mkdir -p "$(dirname "$GLOBAL")"
printf '[Context]\nfilesystems=home;xdg-config/gtk-3.0;\n\n[Environment]\nFLATSEAL_VAR=keep\n' >"$GLOBAL"
run_flatpak_restore "$C" 0 "$C/bk2" >/dev/null
if grep -q 'home;' "$GLOBAL" &&
  grep -q 'xdg-config/gtk-3.0;' "$GLOBAL" &&
  ! grep -q 'xdg-config/gtk-3.0:ro' "$GLOBAL" &&
  grep -q 'xdg-config/gtk-4.0:ro' "$GLOBAL" &&
  grep -q 'xdg-config/fontconfig:ro' "$GLOBAL" &&
  grep -q 'xdg-data/icons:ro' "$GLOBAL" &&
  grep -q 'FLATSEAL_VAR=keep' "$GLOBAL" &&
  [ -f "$STATE_FILE" ] && [ "$(wc -l <"$STATE_FILE")" -eq 3 ] &&
  ! grep -qxF 'xdg-config/gtk-3.0:ro' "$STATE_FILE"; then
  ok "2h2 surgical disable restore preserves later user rw rule and records only re-added grants"
else
  bad "2h2 surgical disable rw restore: global=$(cat "$GLOBAL" 2>&1 || true) state=$(cat "$STATE_FILE" 2>&1 || true)"
fi

# 2h3. Surgical disable rollback failure (read-only overrides dir) does not falsely restore ownership state.
C=$BASE/fp-disable-surgical-fail
make_fake_flatpak "$C/bin" "$C/fp.log"
GLOBAL=$C/home/.local/share/flatpak/overrides/global
STATE_FILE=$C/home/.local/state/plasma-fusion/flatpak-overrides
run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin" >/dev/null
run_flatpak_step "$C" disable 0 "$C/bk2" "$C/bin" >/dev/null
mkdir -p "$(dirname "$GLOBAL")"
printf '[Environment]\nFLATSEAL_VAR=keep\n' >"$GLOBAL"
chmod 0555 "$(dirname "$GLOBAL")"
out=$(run_flatpak_restore "$C" 0 "$C/bk2" 2>&1 || true)
chmod 0755 "$(dirname "$GLOBAL")"
if [ ! -e "$STATE_FILE" ] && ! grep -q 'xdg-config/gtk-3.0:ro' "$GLOBAL" && grep -q 'warning:' <<<"$out"; then
  ok "2h3 surgical disable rollback failure warns and does not write stale ownership state"
else
  bad "2h3 surgical disable rollback failure: out=$out state=$(cat "$STATE_FILE" 2>&1 || true)"
fi

# 2i. --no-flatpak retains ownership records on I/O removal failure and succeeds on retry.
C=$BASE/fp-disable-iofail
make_fake_flatpak "$C/bin" "$C/fp.log"
GLOBAL=$C/home/.local/share/flatpak/overrides/global
STATE_FILE=$C/home/.local/state/plasma-fusion/flatpak-overrides
run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin" >/dev/null
chmod 0555 "$(dirname "$GLOBAL")"
rc=0
out=$(run_flatpak_step "$C" disable 0 "$C/bk2" "$C/bin" 2>&1) || rc=$?
chmod 0755 "$(dirname "$GLOBAL")"
if [ "$rc" != 0 ] &&
  [ -f "$GLOBAL" ] &&
  [ -f "$STATE_FILE" ] && [ "$(wc -l <"$STATE_FILE")" -eq 4 ] &&
  [ ! -e "$C/bk2/flatpak-overrides" ] &&
  grep -q 'warning:' <<<"$out"; then
  ok "2i --no-flatpak returns non-zero, warns, and retains ownership state on I/O error"
else
  bad "2i --no-flatpak I/O error: rc=$rc state=$(wc -l <"$STATE_FILE" 2>&1 || echo missing) out=$out"
fi
out=$(run_flatpak_step "$C" disable 0 "$C/bk3" "$C/bin")
if [ ! -e "$GLOBAL" ] && [ ! -e "$STATE_FILE" ] && [ -f "$C/bk3/flatpak-overrides" ] && grep -q 'changes=1' <<<"$out"; then
  ok "2i retrying --no-flatpak after permissions recover cleanly removes overrides and state"
else
  bad "2i retry after I/O error: out=$out"
fi

# 2j. --no-flatpak records only grants actually removed; surgical restore never resurrects a user-deleted grant.
C=$BASE/fp-disable-predeleted
make_fake_flatpak "$C/bin" "$C/fp.log"
GLOBAL=$C/home/.local/share/flatpak/overrides/global
STATE_FILE=$C/home/.local/state/plasma-fusion/flatpak-overrides
run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin" >/dev/null
# User deletes xdg-config/gtk-3.0:ro via Flatseal before running --no-flatpak.
printf '[Context]\nfilesystems=xdg-config/gtk-4.0:ro;xdg-config/fontconfig:ro;xdg-data/icons:ro;\n' >"$GLOBAL"
run_flatpak_step "$C" disable 0 "$C/bk2" "$C/bin" >/dev/null
if [ ! -e "$GLOBAL" ] && [ ! -e "$STATE_FILE" ] && [ -f "$C/bk2/flatpak-overrides" ] &&
  ! grep -qF 'removed=xdg-config/gtk-3.0:ro' "$C/bk2/flatpak-overrides" &&
  grep -qF 'removed=xdg-config/gtk-4.0:ro' "$C/bk2/flatpak-overrides" &&
  grep -qF 'removed=xdg-config/fontconfig:ro' "$C/bk2/flatpak-overrides" &&
  grep -qF 'removed=xdg-data/icons:ro' "$C/bk2/flatpak-overrides"; then
  ok "2j --no-flatpak records only the 3 grants actually removed (omitting user-deleted gtk-3.0:ro)"
else
  bad "2j disable record: $(cat "$C/bk2/flatpak-overrides" 2>&1 || true)"
fi
# User adds an unrelated env var via Flatseal, then restores bk2.
mkdir -p "$(dirname "$GLOBAL")"
printf '[Environment]\nFLATSEAL_VAR=keep\n' >"$GLOBAL"
run_flatpak_restore "$C" 0 "$C/bk2" >/dev/null
if grep -q 'FLATSEAL_VAR=keep' "$GLOBAL" &&
  ! grep -q 'xdg-config/gtk-3.0:ro' "$GLOBAL" &&
  grep -q 'xdg-config/gtk-4.0:ro' "$GLOBAL" &&
  grep -q 'xdg-config/fontconfig:ro' "$GLOBAL" &&
  grep -q 'xdg-data/icons:ro' "$GLOBAL" &&
  [ -f "$STATE_FILE" ] && [ "$(wc -l <"$STATE_FILE")" -eq 3 ] &&
  ! grep -qxF 'xdg-config/gtk-3.0:ro' "$STATE_FILE"; then
  ok "2j surgical restore restores only the 3 actually-removed grants without resurrecting gtk-3.0:ro"
else
  bad "2j surgical restore: global=$(cat "$GLOBAL" 2>&1 || true) state=$(cat "$STATE_FILE" 2>&1 || true)"
fi

# 2k. Surgical disable-backup restore into an unterminated [Context] section without a filesystems
#     key separates filesystems= onto its own line instead of corrupting the previous key.
C=$BASE/fp-disable-unterminated
make_fake_flatpak "$C/bin" "$C/fp.log"
GLOBAL=$C/home/.local/share/flatpak/overrides/global
STATE_FILE=$C/home/.local/state/plasma-fusion/flatpak-overrides
run_flatpak_step "$C" enable 0 "$C/bk1" "$C/bin" >/dev/null
run_flatpak_step "$C" disable 0 "$C/bk2" "$C/bin" >/dev/null
mkdir -p "$(dirname "$GLOBAL")"
printf '[Context]\nshared=network;' >"$GLOBAL"
run_flatpak_restore "$C" 0 "$C/bk2" >/dev/null
if grep -qxF 'shared=network;' "$GLOBAL" &&
  grep -q '^filesystems=.*xdg-config/gtk-3\.0:ro;' "$GLOBAL" &&
  ! grep -q 'shared=network;filesystems=' "$GLOBAL"; then
  ok "2k surgical restore terminates unterminated [Context] line before appending filesystems="
else
  bad "2k unterminated [Context] restore: $(cat "$GLOBAL" 2>&1 || true)"
fi

# 2l. Hardening: directory at ownership state path refuses to leave untracked grants; unreadable
#     global fails enable instead of reporting unchanged; missing flatpak-global.before falls back
#     to selective token rollback on restore.
C=$BASE/fp-hardening
make_fake_flatpak "$C/bin" "$C/fp.log"
GLOBAL=$C/home/.local/share/flatpak/overrides/global
STATE_FILE=$C/home/.local/state/plasma-fusion/flatpak-overrides
mkdir -p "$STATE_FILE"
rc=0
out=$(run_flatpak_step "$C" enable 0 "$C/bk-dir" "$C/bin" 2>&1) || rc=$?
if [ "$rc" != 0 ] && [ ! -e "$GLOBAL" ]; then
  ok "2l directory at ownership state file refuses to leave untracked Flatpak grants"
else
  bad "2l state dir check: rc=$rc global=$(cat "$GLOBAL" 2>&1 || true) out=$out"
fi
rmdir "$STATE_FILE"

mkdir -p "$GLOBAL"
rc=0
out=$(run_flatpak_step "$C" enable 0 "$C/bk-unreadable" "$C/bin" 2>&1) || rc=$?
if [ "$rc" != 0 ] && ! grep -q '(unchanged)' <<<"$out"; then
  ok "2l unreadable global file fails --flatpak instead of reporting unchanged"
else
  bad "2l unreadable global: rc=$rc out=$out"
fi
rmdir "$GLOBAL"

mkdir -p "$(dirname "$GLOBAL")"
printf '[Context]\nfilesystems=xdg-download:rw;\n' >"$GLOBAL"
run_flatpak_step "$C" enable 0 "$C/bk-nobefore" "$C/bin" >/dev/null
rm -f "$C/bk-nobefore/flatpak-global.before"
run_flatpak_restore "$C" 0 "$C/bk-nobefore" >/dev/null
if grep -q 'xdg-download:rw' "$GLOBAL" &&
  ! grep -q 'xdg-config/gtk-3.0:ro' "$GLOBAL" &&
  [ ! -e "$STATE_FILE" ]; then
  ok "2l missing flatpak-global.before falls back to selective token rollback"
else
  bad "2l missing before snapshot: global=$(cat "$GLOBAL" 2>&1 || true) state=$(cat "$STATE_FILE" 2>&1 || true)"
fi

# ---------- 3. Opt-in reversible Electron 28-37 Wayland toggle ----------

ELECTRON_LIB=$BASE/electron-lib.sh
{
  grep -m1 '^UNSET=' "$TOOL"
  grep -m1 '^SESSION_ENV_REL=' "$TOOL"
  echo "HELPER_DIRS=() HERE=$(printf %q "$(cd "$HERE/.." && pwd)")"
  extract note helper_path config_write read_key show set_key install_text session_env ensure_session_env
} >"$ELECTRON_LIB"
grep -q '^ensure_session_env() {' "$ELECTRON_LIB" ||
  { echo "FAIL: ensure_session_env was not found in fusion-config.sh"; exit 1; }

run_session_env_step() { # CASE_DIR FLAG DRY
  local cdir=$1 flag=$2 dry=$3
  mkdir -p "$cdir/home/.config"
  env -i LC_ALL=C.UTF-8 PATH="/usr/bin:/bin" HOME="$cdir/home" XDG_CONFIG_HOME="$cdir/home/.config" bash -c '
    set -euo pipefail
    DRY=$3 CHANGES=0 CONFIG=$HOME/.config ELECTRON_WAYLAND=$2
    . "$1"
    ensure_session_env
    echo "changes=$CHANGES"' _ "$ELECTRON_LIB" "$flag" "$dry"
}

# 3a. Default is off (no ELECTRON_OZONE_PLATFORM_HINT, no XCURSOR_*).
C=$BASE/electron-lifecycle
ENV_FILE=$C/home/.config/plasma-workspace/env/plasma-fusion-session.sh
mkdir -p "$C/backup" "$C/home/.config"
printf 'absent plasma-workspace/env/plasma-fusion-session.sh\nabsent plasmafusionrc\n' >"$C/backup/manifest"
out=$(run_session_env_step "$C" "" 0)
if [ -f "$ENV_FILE" ] &&
  grep -qxF 'export GTK_USE_PORTAL=1' "$ENV_FILE" &&
  grep -qxF 'export QSG_DISTANCEFIELD_ANTIALIASING=gray' "$ENV_FILE" &&
  ! grep -q 'ELECTRON_OZONE_PLATFORM_HINT' "$ENV_FILE" &&
  ! grep -qE 'XCURSOR_THEME|XCURSOR_SIZE' "$ENV_FILE"; then
  ok "3a default session env omits ELECTRON_OZONE_PLATFORM_HINT and XCURSOR_*"
else
  bad "3a default session env: $(cat "$ENV_FILE" 2>&1 || true)"
fi

# 3b. Dry-run --electron-wayland writes neither plasmafusionrc nor the env line.
out=$(run_session_env_step "$C" 1 1)
if ! grep -q 'ELECTRON_OZONE_PLATFORM_HINT' "$ENV_FILE" &&
  [ ! -e "$C/home/.config/plasmafusionrc" ] &&
  grep -q 'changes=2' <<<"$out"; then
  ok "3b --electron-wayland --dry-run changes nothing"
else
  bad "3b --electron-wayland --dry-run: $out"
fi

# 3c. --electron-wayland enables the hint and persists plasmafusionrc [Compat] ElectronWayland=true.
out=$(run_session_env_step "$C" 1 0)
persisted=$(XDG_CONFIG_HOME="$C/home/.config" kreadconfig6 --file plasmafusionrc --group Compat --key ElectronWayland 2>/dev/null || true)
if grep -qxF 'export ELECTRON_OZONE_PLATFORM_HINT=auto' "$ENV_FILE" && [ "$persisted" = true ]; then
  ok "3c --electron-wayland writes ELECTRON_OZONE_PLATFORM_HINT=auto and persists choice"
else
  bad "3c --electron-wayland: persisted=$persisted, file=$(cat "$ENV_FILE")"
fi

# 3d. Subsequent update (ELECTRON_WAYLAND="") preserves the opt-in choice with 0 changes.
out=$(run_session_env_step "$C" "" 0)
if grep -qxF 'export ELECTRON_OZONE_PLATFORM_HINT=auto' "$ENV_FILE" && grep -q 'changes=0' <<<"$out"; then
  ok "3d subsequent update preserves Electron Wayland opt-in idempotently"
else
  bad "3d subsequent update: $out / $(cat "$ENV_FILE")"
fi

# 3e. --no-electron-wayland disables the hint, persists false, and stays off across update.
out=$(run_session_env_step "$C" 0 0)
persisted=$(XDG_CONFIG_HOME="$C/home/.config" kreadconfig6 --file plasmafusionrc --group Compat --key ElectronWayland 2>/dev/null || true)
if ! grep -q 'ELECTRON_OZONE_PLATFORM_HINT' "$ENV_FILE" && [ "$persisted" = false ]; then
  ok "3e --no-electron-wayland removes ELECTRON_OZONE_PLATFORM_HINT and persists false"
else
  bad "3e --no-electron-wayland: persisted=$persisted, file=$(cat "$ENV_FILE")"
fi
out=$(run_session_env_step "$C" "" 0)
if ! grep -q 'ELECTRON_OZONE_PLATFORM_HINT' "$ENV_FILE" && grep -q 'changes=0' <<<"$out"; then
  ok "3e subsequent update after --no-electron-wayland stays off"
else
  bad "3e update after disable: $out"
fi

# 3f. Re-enable then restore: fusion-restore.sh removes plasma-fusion-session.sh and plasmafusionrc.
run_session_env_step "$C" 1 0 >/dev/null
run_cursor_undo "$C" 0 >/dev/null
if [ ! -e "$ENV_FILE" ] && [ ! -e "$C/home/.config/plasmafusionrc" ]; then
  ok "3f restore cleanly removes plasma-fusion-session.sh and plasmafusionrc"
else
  bad "3f restore left session env or plasmafusionrc behind"
fi

# ---------- 4. LibreOffice soffice guard installation & restore ----------

LO_LIB=$BASE/lo-lib.sh
{
  grep -m1 '^LO_GUARD_REL=' "$TOOL" || true
  grep -m1 '^LO_SOFFICE_REL=' "$TOOL" || true
  grep -m1 '^LO_ENTRY_REL=' "$TOOL" || true
  extract say note helper_path data_path libreoffice_cmd_installed libreoffice_installed \
    is_fusion_lo_link install_lo_guard_link ensure_libreoffice_guard
} >"$LO_LIB"
grep -q '^ensure_libreoffice_guard() {' "$LO_LIB" ||
  { echo "FAIL: ensure_libreoffice_guard was not found in fusion-config.sh"; exit 1; }
grep -q 'LO_SOFFICE_REL' < <(awk '/^BACKUP_HOME=\(/ { on = 1 } on { print } on && /\)$/ { exit }' "$TOOL") ||
  { echo "FAIL: LO_SOFFICE_REL is not in BACKUP_HOME"; exit 1; }

run_lo_setup() { # CASE_DIR DRY
  local cdir=$1 dry=$2
  env -i PATH="$cdir/bin:$SYS_NO_FP" HOME="$cdir/home" XDG_DATA_HOME="$cdir/home/.local/share" \
    XDG_DATA_DIRS="$cdir/share" PF_COMPAT_FALLBACK_DIRS="" bash -c '
    set -euo pipefail
    DRY=$2 CHANGES=0 DATA=$HOME/.local/share INSTALL=
    HELPER_DIRS=("$HOME/.local/libexec/plasma-fusion")
    . "$1"
    ensure_libreoffice_guard
    echo "changes=$CHANGES"' _ "$LO_LIB" "$dry"
}

# 4a. Both libreoffice and soffice in PATH -> installs both links + soffice.desktop; idempotent; restore cleans both.
C=$BASE/lo-both
mkdir -p "$C/bin" "$C/home/.local/libexec/plasma-fusion" "$C/home/.local/share/plasma-fusion/compat" "$C/share" "$C/backup"
printf '#!/bin/sh\nexit 0\n' >"$C/bin/libreoffice"
printf '#!/bin/sh\nexit 0\n' >"$C/bin/soffice"
printf '#!/bin/sh\nexit 0\n' >"$C/home/.local/libexec/plasma-fusion/plasma-fusion-libreoffice"
printf '[Desktop Entry]\nType=Application\nName=LibreOffice\n' >"$C/home/.local/share/plasma-fusion/compat/soffice.desktop"
chmod +x "$C/bin/libreoffice" "$C/bin/soffice" "$C/home/.local/libexec/plasma-fusion/plasma-fusion-libreoffice"
printf 'absent-file .local/bin/libreoffice\nabsent-file .local/bin/soffice\nabsent-file .local/share/applications/soffice.desktop\n' >"$C/backup/manifest"
out=$(run_lo_setup "$C" 0)
if [ -L "$C/home/.local/bin/libreoffice" ] &&
  [ -L "$C/home/.local/bin/soffice" ] &&
  [ "$(readlink "$C/home/.local/bin/soffice")" = "$C/home/.local/libexec/plasma-fusion/plasma-fusion-libreoffice" ] &&
  [ -f "$C/home/.local/share/applications/soffice.desktop" ] &&
  grep -q 'changes=3' <<<"$out"; then
  ok "4a installs ~/.local/bin/libreoffice, ~/.local/bin/soffice, and soffice.desktop"
else
  bad "4a lo setup: $out"
fi
out=$(run_lo_setup "$C" 0)
if grep -q 'changes=0' <<<"$out"; then
  ok "4a second run is idempotent"
else
  bad "4a idempotence: $out"
fi
run_cursor_undo "$C" 0 >/dev/null
if [ ! -e "$C/home/.local/bin/libreoffice" ] && [ ! -L "$C/home/.local/bin/libreoffice" ] &&
  [ ! -e "$C/home/.local/bin/soffice" ] && [ ! -L "$C/home/.local/bin/soffice" ] &&
  [ ! -e "$C/home/.local/share/applications/soffice.desktop" ]; then
  ok "4a restore removes libreoffice, soffice, and soffice.desktop"
else
  bad "4a restore left LibreOffice files behind"
fi

# 4b. Pre-existing non-Fusion user ~/.local/bin/soffice is left untouched; older backup cleanup leaves it too.
C=$BASE/lo-user-soffice
mkdir -p "$C/bin" "$C/home/.local/bin" "$C/home/.local/libexec/plasma-fusion" "$C/share" "$C/backup"
printf '#!/bin/sh\nexit 0\n' >"$C/bin/libreoffice"
printf '#!/bin/sh\nexit 0\n' >"$C/bin/soffice"
printf '#!/bin/sh\nexit 0\n' >"$C/home/.local/libexec/plasma-fusion/plasma-fusion-libreoffice"
printf '#!/bin/sh\necho user-soffice\n' >"$C/home/.local/bin/soffice"
chmod +x "$C/bin/libreoffice" "$C/bin/soffice" "$C/home/.local/libexec/plasma-fusion/plasma-fusion-libreoffice" "$C/home/.local/bin/soffice"
: >"$C/backup/manifest"
out=$(run_lo_setup "$C" 0)
if [ -L "$C/home/.local/bin/libreoffice" ] &&
  [ ! -L "$C/home/.local/bin/soffice" ] &&
  grep -q 'user-soffice' "$C/home/.local/bin/soffice" &&
  grep -q 'not Plasma Fusion' <<<"$out"; then
  ok "4b non-Fusion user ~/.local/bin/soffice is preserved while libreoffice guard installs"
else
  bad "4b user soffice: $out"
fi
run_cursor_undo "$C" 0 >/dev/null
if [ -f "$C/home/.local/bin/soffice" ] && grep -q 'user-soffice' "$C/home/.local/bin/soffice"; then
  ok "4b older backup restore keeps non-Fusion user ~/.local/bin/soffice"
else
  bad "4b older backup restore touched user ~/.local/bin/soffice"
fi

# 4c. Older backup without .local/bin/soffice in manifest removes Fusion-owned ~/.local/bin/soffice symlink.
C=$BASE/lo-old-backup
mkdir -p "$C/home/.local/bin" "$C/home/.local/libexec/plasma-fusion" "$C/backup"
printf '#!/bin/sh\nexit 0\n' >"$C/home/.local/libexec/plasma-fusion/plasma-fusion-libreoffice"
ln -s "$C/home/.local/libexec/plasma-fusion/plasma-fusion-libreoffice" "$C/home/.local/bin/soffice"
: >"$C/backup/manifest"
run_cursor_undo "$C" 0 >/dev/null
if [ ! -e "$C/home/.local/bin/soffice" ] && [ ! -L "$C/home/.local/bin/soffice" ]; then
  ok "4c older backup restore removes Fusion-owned ~/.local/bin/soffice symlink"
else
  bad "4c older backup restore kept Fusion-owned ~/.local/bin/soffice"
fi

# 4d. Only libreoffice in PATH (no soffice): installs ~/.local/bin/libreoffice only.
C=$BASE/lo-only-lo
mkdir -p "$C/bin" "$C/home/.local/libexec/plasma-fusion" "$C/share"
printf '#!/bin/sh\nexit 0\n' >"$C/bin/libreoffice"
printf '#!/bin/sh\nexit 0\n' >"$C/home/.local/libexec/plasma-fusion/plasma-fusion-libreoffice"
chmod +x "$C/bin/libreoffice" "$C/home/.local/libexec/plasma-fusion/plasma-fusion-libreoffice"
out=$(run_lo_setup "$C" 0)
if [ -L "$C/home/.local/bin/libreoffice" ] && [ ! -e "$C/home/.local/bin/soffice" ] && [ ! -L "$C/home/.local/bin/soffice" ]; then
  ok "4d without soffice in PATH only ~/.local/bin/libreoffice is installed"
else
  bad "4d only libreoffice: $out"
fi

# 4e. Ownership-aware guards: user symlink to unrelated .../plasma-fusion-libreoffice is preserved
#     by both setup and restore; absent-file manifest entries never delete later user-created files.
C=$BASE/lo-ownership-edge
mkdir -p "$C/bin" "$C/custom" "$C/home/.local/bin" "$C/home/.local/libexec/plasma-fusion" "$C/home/.icons/default" "$C/share" "$C/backup"
printf '#!/bin/sh\nexit 0\n' >"$C/bin/soffice"
printf '#!/bin/sh\nexit 0\n' >"$C/home/.local/libexec/plasma-fusion/plasma-fusion-libreoffice"
printf '#!/bin/sh\necho custom-lo\n' >"$C/custom/plasma-fusion-libreoffice"
chmod +x "$C/bin/soffice" "$C/home/.local/libexec/plasma-fusion/plasma-fusion-libreoffice" "$C/custom/plasma-fusion-libreoffice"
ln -s "$C/custom/plasma-fusion-libreoffice" "$C/home/.local/bin/soffice"
printf '[Icon Theme]\nInherits=UserLaterTheme\n' >"$C/home/.icons/default/index.theme"
printf 'absent-file .icons/default/index.theme\nabsent-file .local/bin/soffice\n' >"$C/backup/manifest"
out=$(run_lo_setup "$C" 0)
if [ "$(readlink "$C/home/.local/bin/soffice")" = "$C/custom/plasma-fusion-libreoffice" ] &&
  grep -q 'not Plasma Fusion' <<<"$out"; then
  ok "4e setup preserves user symlink to unrelated plasma-fusion-libreoffice target"
else
  bad "4e setup replaced unrelated symlink: target=$(readlink "$C/home/.local/bin/soffice" 2>&1 || true) out=$out"
fi
run_cursor_undo "$C" 0 >/dev/null
if [ "$(readlink "$C/home/.local/bin/soffice")" = "$C/custom/plasma-fusion-libreoffice" ] &&
  grep -q 'UserLaterTheme' "$C/home/.icons/default/index.theme"; then
  ok "4e absent-file restore keeps later user-created index.theme and unrelated soffice symlink"
else
  bad "4e absent-file restore deleted user files"
fi

# 4f. Unwritable session env target (directory at target path) fails ensure_session_env with nonzero.
C=$BASE/el-fail
mkdir -p "$C/home/.config/plasma-workspace/env/plasma-fusion-session.sh"
rc=0
run_session_env_step "$C" 0 0 >/dev/null 2>&1 || rc=$?
if [ "$rc" != 0 ]; then
  ok "4f ensure_session_env returns nonzero when session env file cannot be replaced"
else
  bad "4f ensure_session_env masked install_text failure"
fi

echo "compat-setup-unit: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]

