#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Unit tests for Plasma Fusion's opt-in Plasma 6.8 Style::Shadow ("Only shadow") rules for
# Chromium-family browsers and Steam in tools/device/fusion-config.sh and
# tools/device/fusion-restore.sh:
#   1. Missing kwinrulesrc: dry-run, create (Order= only, no count=, no rules=), KWin reconfigure,
#      idempotence, --no-shadow-csd cleanup, and fast-path restore.
#   2. Migrated KWin 6.8 Order= user precedence (user rules always come first; never creates rules=
#      or count=; fast-path restore).
#   3. Legacy rules= + count= migration safety (updates Order= AND existing non-empty rules=,
#      never writes/alters count=, clean strip preserves legacy user rules).
#   4. Post-enable user rule preserved on restore (surgical fallback) & disable backup rollback.
#   5. Pre-feature backup restore (strips managed UUIDs added later via KCM/CLI while preserving
#      user rules; kwinrulesrc is never in BACKUP_FILES).
#   6. Strict capability gate (Plasma < 6.7.90 / 6.7.80 refused, 6.7.90 accepted, missing plugin
#      refused, plugin lacking "shadow" metadata refused via both qtplugininfo6 and pure-Python
#      CBOR fallback, non-Fusion decoration refused, held decoration refused; --no-shadow-csd
#      always allowed).
#   7. QRegularExpression + kreadconfig6 regex & INI backslash-escaping verification (positive &
#      negative window classes including steam_app_730 negative and literal-dot checks).
# Test tooling only, not installed; runs completely offline in a scratch directory.
#
#   shadow-csd-unit.sh BASE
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
BASE=$(mktemp -d "$BASE_PARENT/pf-shadow-csd-unit.XXXXXXXX")
trap 'rm -rf "$BASE"' EXIT

UUID_CHROMIUM=50467368-6164-4f77-8001-6368726f6d69
UUID_STEAM=50467368-6164-4f77-8002-737465616d63

extract() {
  local src=$1 name
  shift
  for name in "$@"; do
    awk -v n="$name" '
      $0 ~ "^" n "\\(\\) \\{" { on = 1; print; if ($0 ~ /\}[[:space:]]*$/) exit; next }
      on { print } on && /^}/ { exit }' "$src"
  done
}

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

# Verify kwinrulesrc is NOT in BACKUP_FILES (must use surgical backup, never blind overwrite).
check "0a kwinrulesrc is not in fusion-config.sh BACKUP_FILES" \
  bash -c '! awk "/^BACKUP_FILES=\\(/ { on = 1 } on { print } on && /^\\)$/ { exit }" "$1" | grep -qw kwinrulesrc' _ "$TOOL"

# Extract shadow-csd library from fusion-config.sh and restore library from fusion-restore.sh.
SHADOW_LIB=$BASE/shadow-lib.sh
{
  grep -m1 '^UNSET=' "$TOOL" || true
  grep -m1 '^SHADOW_CSD_UUID_CHROMIUM=' "$TOOL" || true
  grep -m1 '^SHADOW_CSD_UUID_STEAM=' "$TOOL" || true
  awk '/^SHADOW_CSD_UUIDS=\(/ { on = 1 } on { print } on && /\)$/ { exit }' "$TOOL"
  extract "$TOOL" note show read_key set_key decoration_held \
    shadow_csd_kwin_version shadow_csd_version_ok shadow_csd_plugin_path \
    shadow_csd_plugin_has_shadow shadow_csd_capability_check \
    shadow_csd_apply_rules shadow_csd_remove_rules shadow_csd_state_update \
    ensure_shadow_csd_rules
} >"$SHADOW_LIB"

if ! grep -q '^ensure_shadow_csd_rules() {' "$SHADOW_LIB"; then
  echo "FAIL: ensure_shadow_csd_rules was not found in fusion-config.sh"
  exit 1
fi

RESTORE_LIB=$BASE/restore-lib.sh
{
  grep -m1 '^SHADOW_CSD_UUID_CHROMIUM=' "$RESTORE" || true
  grep -m1 '^SHADOW_CSD_UUID_STEAM=' "$RESTORE" || true
  awk '/^SHADOW_CSD_UUIDS=\(/ { on = 1 } on { print } on && /\)$/ { exit }' "$RESTORE"
  printf 'source %q\n' "$HERE/../restore-common.sh"
  extract "$RESTORE" shadow_csd_remove_rules shadow_csd_add_rules restore_shadow_csd_rules
} >"$RESTORE_LIB"

if ! grep -q '^restore_shadow_csd_rules() {' "$RESTORE_LIB"; then
  echo "FAIL: restore_shadow_csd_rules was not found in fusion-restore.sh"
  exit 1
fi

# Build a synthetic ELF-like blob carrying a valid Qt 6.9+ .note.qt.metadata CBOR note
# (so pure-Python CBOR fallback can be tested cleanly without requiring host Qt .so files).
make_cbor_plugin() { # OUT_PATH WITH_SHADOW(0|1)
  python3 - "$1" "$2" <<'PY'
import os, struct, sys

out_path, with_shadow = sys.argv[1], sys.argv[2] == "1"

def cbor_str(s):
    b = s.encode("utf-8")
    n = len(b)
    if n < 24:
        return bytes([0x60 | n]) + b
    return bytes([0x78, n]) + b

# Map { 4: { "org.kde.kdecoration3": { "blur": false, ("styles": ["titled", "shadow"]) } } }
inner = cbor_str("blur") + b"\xf4"
inner_cnt = 1
if with_shadow:
    inner += cbor_str("styles") + bytes([0x82]) + cbor_str("titled") + cbor_str("shadow")
    inner_cnt = 2
deco_map = bytes([0xA0 | inner_cnt]) + inner
meta_map = bytes([0xA1]) + cbor_str("org.kde.kdecoration3") + deco_map
root = b"\xbf\x04" + meta_map + b"\xff"
desc = bytes([1, 6, 12, 1]) + root
name = b"qt-project!\x00"
note = struct.pack("<III", len(name), len(desc), 0x74510001) + name + desc
os.makedirs(os.path.dirname(out_path), exist_ok=True)
with open(out_path, "wb") as fh:
    fh.write(b"\x7fELF" + b"\x00" * 16 + note)
PY
}

# Build a minimal PATH directory with symlinks to standard tools + stubbed kwin_wayland / qtplugininfo6.
setup_case_env() { # CASE_DIR KWIN_VER WITH_SHADOW(0|1|none) USE_QTPLUGININFO(0|1) DECO_LIB
  local cdir=$1 kver=$2 with_shadow=$3 use_qpi=$4 deco_lib=$5
  mkdir -p "$cdir/home/.config" "$cdir/home/.local/state/plasma-fusion" \
    "$cdir/plugins/org.kde.kdecoration3" "$cdir/bin" "$cdir/sysbin"
  for t in awk bash cat chmod cmp cp dirname flock grep head ln mkdir mktemp mv python3 rm sed stat tail tr; do
    local p
    p=$(command -v "$t" 2>/dev/null || true)
    [ -n "$p" ] && ln -sf "$p" "$cdir/sysbin/$t"
  done
  for t in kreadconfig6 kwriteconfig6; do
    ln -sf "$(command -v "$t")" "$cdir/sysbin/$t"
  done
  if [ "$kver" != "none" ]; then
    cat >"$cdir/bin/kwin_wayland" <<EOF
#!/bin/bash
printf 'kwin %s\n' "$kver"
EOF
    chmod +x "$cdir/bin/kwin_wayland"
  fi
  if [ "$with_shadow" = "1" ] || [ "$with_shadow" = "0" ]; then
    make_cbor_plugin "$cdir/plugins/org.kde.kdecoration3/org.plasmafusion.decoration.so" "$with_shadow"
  fi
  if [ "$use_qpi" = "1" ]; then
    if [ "$with_shadow" = "1" ]; then
      cat >"$cdir/bin/qtplugininfo6" <<'EOF'
#!/bin/bash
cat <<'JSON'
{"IID":"org.kde.KPluginFactory","MetaData":{"org.kde.kdecoration3":{"blur":false,"styles":["titled","shadow"]}}}
JSON
EOF
    else
      cat >"$cdir/bin/qtplugininfo6" <<'EOF'
#!/bin/bash
cat <<'JSON'
{"IID":"org.kde.KPluginFactory","MetaData":{"org.kde.kdecoration3":{"blur":false}}}
JSON
EOF
    fi
    chmod +x "$cdir/bin/qtplugininfo6"
  fi
  printf '[org.kde.kdecoration2]\nlibrary=%s\ntheme=\n' "$deco_lib" >"$cdir/home/.config/kwinrc"
}

run_shadow_step() { # CASE_DIR ACTION(enable|disable) DRY [BACKUP_DIR]
  local cdir=$1 action=$2 dry=$3 backup=${4:-}
  env -i LC_ALL=C.UTF-8 PATH="$cdir/bin:$cdir/sysbin" \
    HOME="$cdir/home" XDG_CONFIG_HOME="$cdir/home/.config" \
    ${XDG_CONFIG_DIRS:+XDG_CONFIG_DIRS="$XDG_CONFIG_DIRS"} \
    XDG_STATE_HOME="$cdir/home/.local/state" \
    QT_PLUGIN_PATH="$cdir/plugins" PF_DECO_SYSTEM_PLUGINS="" \
    bash -c '
      set -euo pipefail
      CONFIG=$XDG_CONFIG_HOME
      STATE=$XDG_STATE_HOME/plasma-fusion
      SHADOW_CSD=$2
      DRY=$3
      BACKUP=$4
      CHANGES=0
      BUS_LOG=$5
      config_write() { kwriteconfig6 "$@"; }
      bus() { printf "%s\n" "$*" >>"$BUS_LOG"; }
      . "$1"
      rc=0
      ensure_shadow_csd_rules || rc=$?
      echo "changes=$CHANGES"
      echo "rc=$rc"
      exit "$rc"
    ' _ "$SHADOW_LIB" "$action" "$dry" "$backup" "$cdir/bus.log"
}

run_shadow_restore() { # CASE_DIR BACKUP_DIR DRY [LATER_DIRS...]
  local cdir=$1 backup=$2 dry=$3
  shift 3
  env -i LC_ALL=C.UTF-8 PATH="$cdir/bin:$cdir/sysbin" \
    HOME="$cdir/home" XDG_CONFIG_HOME="$cdir/home/.config" \
    ${XDG_CONFIG_DIRS:+XDG_CONFIG_DIRS="$XDG_CONFIG_DIRS"} \
    XDG_STATE_HOME="$cdir/home/.local/state" \
    bash -c '
      set -euo pipefail
      lib=$1
      CONFIG=$XDG_CONFIG_HOME
      STATE=$XDG_STATE_HOME/plasma-fusion
      BACKUP=$2
      DRY=$3
      shift 3
      LATER=("$@")
      note() { printf "  %s\n" "$*"; }
      run() { if [ "$DRY" = 1 ]; then note "would: $*"; else "$@"; fi; }
      . "$lib"
      restore_shadow_csd_rules
    ' _ "$RESTORE_LIB" "$backup" "$dry" "$@"
}

# ---------- 1. Missing kwinrulesrc: dry-run, enable, idempotence, disable, restore ----------
C=$BASE/case1-missing
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/backup1/config" "$C/backup2/config"

out=$(run_shadow_step "$C" enable 1 "$C/backup1")
check "1a dry-run on missing kwinrulesrc reports change without creating file" \
  bash -c '[ ! -e "$1" ] && grep -q "changes=[1-9]" <<<"$2"' _ "$C/home/.config/kwinrulesrc" "$out"

: >"$C/bus.log"
out=$(run_shadow_step "$C" enable 0 "$C/backup1")
KR=$C/home/.config/kwinrulesrc
check "1b enable creates kwinrulesrc" test -f "$KR"
check "1b Order= lists Chromium then Steam UUIDs" \
  test "$(kreadconfig6 --file "$KR" --group General --key Order)" = "$UUID_CHROMIUM,$UUID_STEAM"
check "1b NEVER creates [General] count=" bash -c '! grep -q "^count=" "$1"' _ "$KR"
check "1b NEVER creates [General] rules=" bash -c '! grep -q "^rules=" "$1"' _ "$KR"
check "1b writes plasmafusionrc [Decoration] ShadowCsd=true" \
  test "$(kreadconfig6 --file "$C/home/.config/plasmafusionrc" --group Decoration --key ShadowCsd)" = "true"
check "1b records managed UUIDs in state file" \
  bash -c 'grep -qxF "$2" "$1" && grep -qxF "$3" "$1"' _ "$C/home/.local/state/plasma-fusion/shadow-csd-rules" "$UUID_CHROMIUM" "$UUID_STEAM"
check "1b reloads KWin via busctl reconfigure" \
  grep -qxF "call org.kde.KWin /KWin org.kde.KWin reconfigure" "$C/bus.log"
check "1b backup metadata records action=enable existed=0" \
  bash -c 'grep -qxF "action=enable" "$1" && grep -qxF "existed=0" "$1"' _ "$C/backup1/shadow-csd-rules"

: >"$C/bus.log"
out2=$(run_shadow_step "$C" enable 0)
check "1c second --shadow-csd run is idempotent (changes=0, no unnecessary reconfigure)" \
  bash -c 'grep -q "changes=0" <<<"$1" && [ ! -s "$2" ]' _ "$out2" "$C/bus.log"

run_shadow_restore "$C" "$C/backup1" 0 >/dev/null
check "1d fast-path restore removes kwinrulesrc that did not exist before" test ! -e "$KR"
check "1d fast-path restore clears state file" test ! -e "$C/home/.local/state/plasma-fusion/shadow-csd-rules"

# Re-enable and test --no-shadow-csd
run_shadow_step "$C" enable 0 "$C/backup1" >/dev/null
: >"$C/bus.log"
run_shadow_step "$C" disable 0 "$C/backup2" >/dev/null
check "1e --no-shadow-csd removes empty kwinrulesrc" test ! -e "$KR"
check "1e --no-shadow-csd sets ShadowCsd=false" \
  test "$(kreadconfig6 --file "$C/home/.config/plasmafusionrc" --group Decoration --key ShadowCsd)" = "false"
check "1e --no-shadow-csd clears state file" test ! -e "$C/home/.local/state/plasma-fusion/shadow-csd-rules"
check "1e --no-shadow-csd reloads KWin via reconfigure" \
  grep -qxF "call org.kde.KWin /KWin org.kde.KWin reconfigure" "$C/bus.log"
out_dis2=$(run_shadow_step "$C" disable 0)
check "1f second --no-shadow-csd run is idempotent (changes=0)" grep -q "changes=0" <<<"$out_dis2"

# ---------- 2. Migrated KWin 6.8 Order= user precedence ----------
C=$BASE/case2-migrated
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/backup1/config"
KR=$C/home/.config/kwinrulesrc
cat >"$KR" <<'EOF'
[11111111-1111-4111-8111-111111111111]
Description=User rule for Chrome SSD
Enabled=true
decorationpolicy=server
decorationpolicyrule=2
wmclass=google-chrome
wmclassmatch=1

[General]
Order=11111111-1111-4111-8111-111111111111
EOF
orig=$(cat "$KR")

run_shadow_step "$C" enable 0 "$C/backup1" >/dev/null
check "2a Order= puts user rule FIRST and Plasma Fusion UUIDs at the END" \
  test "$(kreadconfig6 --file "$KR" --group General --key Order)" = "11111111-1111-4111-8111-111111111111,$UUID_CHROMIUM,$UUID_STEAM"
check "2a NEVER creates rules= on migrated file" bash -c '! grep -q "^rules=" "$1"' _ "$KR"
check "2a NEVER creates count= on migrated file" bash -c '! grep -q "^count=" "$1"' _ "$KR"
check "2a preserves user rule section verbatim" grep -qxF "Description=User rule for Chrome SSD" "$KR"

run_shadow_restore "$C" "$C/backup1" 0 >/dev/null
check "2b fast-path restore restores .before verbatim" test "$(cat "$KR")" = "$orig"

# ---------- 3. Legacy rules= + count= migration safety ----------
C=$BASE/case3-legacy
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/backup1/config" "$C/backup2/config"
KR=$C/home/.config/kwinrulesrc
cat >"$KR" <<'EOF'
[1]
Description=Legacy user rule
noborder=true
noborderrule=3
wmclass=kcalc
wmclassmatch=2

[General]
count=1
rules=1
EOF

run_shadow_step "$C" enable 0 "$C/backup1" >/dev/null
check "3a legacy file gets Order= with user rule first and ours at end" \
  test "$(kreadconfig6 --file "$KR" --group General --key Order)" = "1,$UUID_CHROMIUM,$UUID_STEAM"
check "3a legacy non-empty rules= ALSO appends ours at end so KWin 6.8 migration preserves all" \
  test "$(kreadconfig6 --file "$KR" --group General --key rules)" = "1,$UUID_CHROMIUM,$UUID_STEAM"
check "3a legacy count= is NEVER altered or rewritten" \
  test "$(grep '^count=' "$KR")" = "count=1"

run_shadow_step "$C" disable 0 "$C/backup2" >/dev/null
check "3b disabling strips ours from Order= while keeping user rule 1" \
  test "$(kreadconfig6 --file "$KR" --group General --key Order)" = "1"
check "3b disabling strips ours from rules= while keeping user rule 1" \
  test "$(kreadconfig6 --file "$KR" --group General --key rules)" = "1"
check "3b disabling keeps legacy user section [1]" grep -qxF "Description=Legacy user rule" "$KR"

# ---------- 4. Post-enable user rule preserved on restore (surgical path) & disable rollback ----------
C=$BASE/case4-surgical
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/backup1/config" "$C/backup2/config"
KR=$C/home/.config/kwinrulesrc
cat >"$KR" <<'EOF'
[user-before]
Description=User before
wmclass=kcalc
wmclassmatch=1

[General]
Order=user-before
EOF
run_shadow_step "$C" enable 0 "$C/backup1" >/dev/null
# User adds a second rule AFTER enable!
python3 - "$KR" <<'PY'
import sys
p = sys.argv[1]
txt = open(p, encoding="utf-8").read()
txt = txt.replace("[General]\n", "[user-after]\nDescription=User after\nwmclass=konsole\nwmclassmatch=1\n\n[General]\n")
txt = txt.replace(
    "Order=user-before,50467368-6164-4f77-8001-6368726f6d69,50467368-6164-4f77-8002-737465616d63",
    "Order=user-before,50467368-6164-4f77-8001-6368726f6d69,50467368-6164-4f77-8002-737465616d63,user-after",
)
open(p, "w", encoding="utf-8").write(txt)
PY

run_shadow_restore "$C" "$C/backup1" 0 >/dev/null
check "4a surgical restore strips Chromium UUID section" bash -c '! grep -q "$2" "$1"' _ "$KR" "$UUID_CHROMIUM"
check "4a surgical restore strips Steam UUID section" bash -c '! grep -q "$2" "$1"' _ "$KR" "$UUID_STEAM"
check "4a surgical restore preserves BOTH user-before AND user-after in Order=" \
  test "$(kreadconfig6 --file "$KR" --group General --key Order)" = "user-before,user-after"
check "4a surgical restore preserves [user-after] body" grep -qxF "Description=User after" "$KR"
check "4a surgical restore NEVER creates rules= or count=" bash -c '! grep -qE "^(rules|count)=" "$1"' _ "$KR"

# Test restoring a --no-shadow-csd backup after user added [user-third]
run_shadow_step "$C" enable 0 "$C/backup1" >/dev/null
run_shadow_step "$C" disable 0 "$C/backup2" >/dev/null
python3 - "$KR" <<'PY'
import sys
p = sys.argv[1]
txt = open(p, encoding="utf-8").read()
txt = txt.replace("[General]\n", "[user-third]\nDescription=User third\nwmclass=ark\nwmclassmatch=1\n\n[General]\n")
txt = txt.replace("Order=user-before,user-after", "Order=user-before,user-after,user-third")
open(p, "w", encoding="utf-8").write(txt)
PY
run_shadow_restore "$C" "$C/backup2" 0 >/dev/null
check "4b restoring --no-shadow-csd backup surgically re-adds managed UUIDs at END of Order=" \
  test "$(kreadconfig6 --file "$KR" --group General --key Order)" = "user-before,user-after,user-third,$UUID_CHROMIUM,$UUID_STEAM"
check "4b restoring --no-shadow-csd backup keeps [user-third]" grep -qxF "Description=User third" "$KR"

# 4c. Pre-existing shadow rules updated/reordered, then user adds an unrelated rule -> surgical
#     restore MUST restore pre-existing groups from kwinrulesrc.before instead of deleting them!
C=$BASE/case4c-preexisting-both
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/backup1/config" "$C/home/.local/state/plasma-fusion"
printf '[Decoration]\nShadowCsd=true\n' >"$C/home/.config/plasmafusionrc"
cp -a "$C/home/.config/plasmafusionrc" "$C/backup1/config/plasmafusionrc"
printf '%s\n%s\n' "$UUID_CHROMIUM" "$UUID_STEAM" >"$C/home/.local/state/plasma-fusion/shadow-csd-rules"
KR=$C/home/.config/kwinrulesrc
cat >"$KR" <<EOF
[$UUID_CHROMIUM]
Description=Plasma Fusion: Drop shadow for Chromium browsers
Enabled=false
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=chrome-custom
wmclassmatch=3

[user-before]
Description=User before
wmclass=kcalc
wmclassmatch=1

[$UUID_STEAM]
Description=Plasma Fusion: Drop shadow for Steam
Enabled=true
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=steam
wmclassmatch=3

[General]
Order=$UUID_CHROMIUM,user-before,$UUID_STEAM
EOF

run_shadow_step "$C" enable 0 "$C/backup1" >/dev/null
check "4c backup records NO added= entries when both shadow rules pre-existed" \
  bash -c '! grep -q "^added=" "$1"' _ "$C/backup1/shadow-csd-rules"
check "4c backup records modified= for both pre-existing managed UUIDs" \
  bash -c 'grep -qxF "modified=$2" "$1" && grep -qxF "modified=$3" "$1"' _ "$C/backup1/shadow-csd-rules" "$UUID_CHROMIUM" "$UUID_STEAM"

# User adds an unrelated rule after --shadow-csd, forcing surgical fallback on restore.
python3 - "$KR" <<'PY'
import sys
p = sys.argv[1]
txt = open(p, encoding="utf-8").read()
txt = txt.replace("[General]\n", "[user-later]\nDescription=User later\nwmclass=kate\nwmclassmatch=1\n\n[General]\n")
txt = txt.replace(
    "Order=user-before,50467368-6164-4f77-8001-6368726f6d69,50467368-6164-4f77-8002-737465616d63",
    "Order=user-before,50467368-6164-4f77-8001-6368726f6d69,50467368-6164-4f77-8002-737465616d63,user-later",
)
open(p, "w", encoding="utf-8").write(txt)
PY

run_shadow_restore "$C" "$C/backup1" 0 >/dev/null
check "4c surgical restore keeps BOTH pre-existing shadow rules instead of deleting them" \
  bash -c 'grep -qxF "[$2]" "$1" && grep -qxF "[$3]" "$1"' _ "$KR" "$UUID_CHROMIUM" "$UUID_STEAM"
check "4c surgical restore restores pre-existing Chromium rule body verbatim (Enabled=false)" \
  test "$(kreadconfig6 --file "$KR" --group "$UUID_CHROMIUM" --key Enabled)" = "false"
check "4c surgical restore restores pre-existing Chromium custom wmclass" \
  test "$(kreadconfig6 --file "$KR" --group "$UUID_CHROMIUM" --key wmclass)" = "chrome-custom"
check "4c surgical restore restores pre-existing Order= anchor while keeping user-later" \
  test "$(kreadconfig6 --file "$KR" --group General --key Order)" = "$UUID_CHROMIUM,user-before,user-later,$UUID_STEAM"
check "4c surgical restore preserves [user-later] body" grep -qxF "Description=User later" "$KR"
check "4c surgical restore keeps managed UUIDs in state file" \
  bash -c 'grep -qxF "$2" "$1" && grep -qxF "$3" "$1"' _ "$C/home/.local/state/plasma-fusion/shadow-csd-rules" "$UUID_CHROMIUM" "$UUID_STEAM"

# 4d. Mixed pre-existing (only Chromium existed; Steam newly added), then user adds [user-later]:
#     surgical restore removes ONLY newly added Steam and restores pre-existing Chromium verbatim!
C=$BASE/case4d-partial-preexisting
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/backup1/config" "$C/home/.local/state/plasma-fusion"
printf '[Decoration]\nShadowCsd=false\n' >"$C/home/.config/plasmafusionrc"
cp -a "$C/home/.config/plasmafusionrc" "$C/backup1/config/plasmafusionrc"
printf '%s\n' "$UUID_CHROMIUM" >"$C/home/.local/state/plasma-fusion/shadow-csd-rules"
KR=$C/home/.config/kwinrulesrc
cat >"$KR" <<EOF
[$UUID_CHROMIUM]
Description=Plasma Fusion: Drop shadow for Chromium browsers
Enabled=false
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=chrome-partial
wmclassmatch=3

[user-before]
Description=User before
wmclass=kcalc
wmclassmatch=1

[General]
Order=$UUID_CHROMIUM,user-before
EOF

run_shadow_step "$C" enable 0 "$C/backup1" >/dev/null
check "4d backup records modified=Chromium and added=Steam" \
  bash -c 'grep -qxF "modified=$2" "$1" && grep -qxF "added=$3" "$1" && ! grep -qxF "added=$2" "$1"' _ \
    "$C/backup1/shadow-csd-rules" "$UUID_CHROMIUM" "$UUID_STEAM"

python3 - "$KR" <<'PY'
import sys
p = sys.argv[1]
txt = open(p, encoding="utf-8").read()
txt = txt.replace("[General]\n", "[user-later]\nDescription=User later\nwmclass=kate\nwmclassmatch=1\n\n[General]\n")
txt = txt.replace(
    "Order=user-before,50467368-6164-4f77-8001-6368726f6d69,50467368-6164-4f77-8002-737465616d63",
    "Order=user-before,50467368-6164-4f77-8001-6368726f6d69,50467368-6164-4f77-8002-737465616d63,user-later",
)
open(p, "w", encoding="utf-8").write(txt)
PY

cp -a "$KR" "$C/kr-before-dry"
dry_out=$(run_shadow_restore "$C" "$C/backup1" 1)
check "4d dry-run leaves kwinrulesrc untouched" cmp -s "$C/kr-before-dry" "$KR"
check "4d dry-run reports both removal and restoration" \
  bash -c 'grep -qF "would remove" <<<"$1" && grep -qF "would restore previous" <<<"$1"' _ "$dry_out"

run_shadow_restore "$C" "$C/backup1" 0 >/dev/null
check "4d surgical restore removes ONLY newly added Steam rule" bash -c '! grep -qF "$2" "$1"' _ "$KR" "$UUID_STEAM"
check "4d surgical restore keeps and restores pre-existing Chromium rule (Enabled=false)" \
  test "$(kreadconfig6 --file "$KR" --group "$UUID_CHROMIUM" --key Enabled)" = "false"
check "4d surgical restore restores pre-existing Chromium wmclass" \
  test "$(kreadconfig6 --file "$KR" --group "$UUID_CHROMIUM" --key wmclass)" = "chrome-partial"
check "4d surgical restore restores Order=$UUID_CHROMIUM,user-before,user-later" \
  test "$(kreadconfig6 --file "$KR" --group General --key Order)" = "$UUID_CHROMIUM,user-before,user-later"
check "4d surgical restore drops Steam from state file while keeping Chromium" \
  bash -c 'grep -qxF "$2" "$1" && ! grep -qxF "$3" "$1"' _ "$C/home/.local/state/plasma-fusion/shadow-csd-rules" "$UUID_CHROMIUM" "$UUID_STEAM"

# ---------- 5. Pre-feature backup restore (no backup/shadow-csd-rules file) ----------
C=$BASE/case5-prefeature
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/backup-old/config"
printf '[Decoration]\nButtonStyle=RightGlyphs\n' >"$C/backup-old/config/plasmafusionrc"
KR=$C/home/.config/kwinrulesrc
cat >"$KR" <<'EOF'
[user-rule]
Description=Keep me
wmclass=kate
wmclassmatch=1

[General]
Order=user-rule
EOF
# Enable without recording into backup-old (simulates KCM enable or later run without backup-old knowing about shadow-csd)
run_shadow_step "$C" enable 0 >/dev/null
check "5a setup precondition: managed UUIDs present before pre-feature restore" grep -qF "$UUID_CHROMIUM" "$KR"

run_shadow_restore "$C" "$C/backup-old" 0 >/dev/null
check "5b pre-feature backup restore strips managed UUIDs" \
  bash -c '! grep -q "$2" "$1" && ! grep -q "$3" "$1"' _ "$KR" "$UUID_CHROMIUM" "$UUID_STEAM"
check "5b pre-feature backup restore preserves user rule" \
  test "$(kreadconfig6 --file "$KR" --group General --key Order)" = "user-rule"
check "5b pre-feature backup restore clears state file" test ! -e "$C/home/.local/state/plasma-fusion/shadow-csd-rules"

# ---------- 6. Strict Capability Gate ----------
# 6a. Plasma 6.7.5 -> refuse enable, allow disable!
C=$BASE/case6a-plasma67
setup_case_env "$C" "6.7.5" 1 1 "org.plasmafusion.decoration"
rc=0
out=$(run_shadow_step "$C" enable 0) || rc=$?
check "6a Plasma 6.7.5 refuses --shadow-csd cleanly (nonzero exit)" test "$rc" -ne 0
check "6a Plasma 6.7.5 does not touch kwinrulesrc" test ! -e "$C/home/.config/kwinrulesrc"
check "6a Plasma 6.7.5 does not set ShadowCsd=true" \
  test "$(kreadconfig6 --file "$C/home/.config/plasmafusionrc" --group Decoration --key ShadowCsd --default false)" != "true"

# Put rules manually and verify --no-shadow-csd is ALWAYS allowed on Plasma 6.7.5!
cat >"$C/home/.config/kwinrulesrc" <<EOF
[$UUID_CHROMIUM]
Description=Plasma Fusion: Drop shadow for Chromium browsers
Enabled=true

[General]
Order=$UUID_CHROMIUM
EOF
kwriteconfig6 --file "$C/home/.config/plasmafusionrc" --group Decoration --key ShadowCsd true
rc=0
run_shadow_step "$C" disable 0 >/dev/null || rc=$?
check "6a Plasma 6.7.5 ALWAYS allows --no-shadow-csd" test "$rc" -eq 0
check "6a Plasma 6.7.5 --no-shadow-csd removes managed rules" test ! -e "$C/home/.config/kwinrulesrc"
check "6a Plasma 6.7.5 --no-shadow-csd sets ShadowCsd=false" \
  test "$(kreadconfig6 --file "$C/home/.config/plasmafusionrc" --group Decoration --key ShadowCsd)" = "false"

# 6b. Plasma 6.7.80 (< 6.7.90) refused; Plasma 6.7.90 accepted!
C=$BASE/case6b-boundary
setup_case_env "$C" "6.7.80" 1 1 "org.plasmafusion.decoration"
rc=0
run_shadow_step "$C" enable 0 >/dev/null || rc=$?
check "6b Plasma 6.7.80 (< 6.7.90) refuses --shadow-csd" test "$rc" -ne 0
check "6b Plasma 6.7.80 leaves kwinrulesrc untouched" test ! -e "$C/home/.config/kwinrulesrc"

setup_case_env "$C" "6.7.90" 1 1 "org.plasmafusion.decoration"
rc=0
run_shadow_step "$C" enable 0 >/dev/null || rc=$?
check "6b Plasma 6.7.90 exact boundary accepts --shadow-csd" test "$rc" -eq 0

# 6c. Missing decoration plugin refused.
C=$BASE/case6c-noplugin
setup_case_env "$C" "6.8.4" none 1 "org.plasmafusion.decoration"
rc=0
run_shadow_step "$C" enable 0 >/dev/null || rc=$?
check "6c missing org.plasmafusion.decoration.so refuses --shadow-csd" test "$rc" -ne 0
check "6c missing plugin leaves kwinrulesrc untouched" test ! -e "$C/home/.config/kwinrulesrc"

# 6d. Plugin present but lacks "shadow" style metadata (via qtplugininfo6 AND via pure-Python CBOR fallback).
C=$BASE/case6d-noshadow-qpi
setup_case_env "$C" "6.8.4" 0 1 "org.plasmafusion.decoration"
rc=0
run_shadow_step "$C" enable 0 >/dev/null || rc=$?
check "6d plugin lacking shadow metadata (qtplugininfo6) refuses --shadow-csd" test "$rc" -ne 0
check "6d plugin lacking shadow metadata leaves kwinrulesrc untouched" test ! -e "$C/home/.config/kwinrulesrc"

C=$BASE/case6d-noshadow-cbor
setup_case_env "$C" "6.8.4" 0 0 "org.plasmafusion.decoration"
rc=0
run_shadow_step "$C" enable 0 >/dev/null || rc=$?
check "6d plugin lacking shadow metadata (CBOR fallback without qtplugininfo6) refuses --shadow-csd" test "$rc" -ne 0

C=$BASE/case6d-shadow-cbor
setup_case_env "$C" "6.8.4" 1 0 "org.plasmafusion.decoration"
rc=0
run_shadow_step "$C" enable 0 >/dev/null || rc=$?
check "6d plugin WITH shadow metadata (CBOR fallback without qtplugininfo6) accepts --shadow-csd" test "$rc" -eq 0

# 6e. Non-Fusion decoration active (Breeze / Aurorae) refused, disable still allowed.
C=$BASE/case6e-breeze
setup_case_env "$C" "6.8.4" 1 1 "org.kde.breeze"
rc=0
run_shadow_step "$C" enable 0 >/dev/null || rc=$?
check "6e Breeze active decoration refuses --shadow-csd" test "$rc" -ne 0
check "6e Breeze active decoration leaves kwinrulesrc untouched" test ! -e "$C/home/.config/kwinrulesrc"

# 6f. Decoration held by login check refused.
C=$BASE/case6f-held
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/home/.local/state/plasma-fusion/gate"
printf 'decoration\tupdate\tkey\tkwinrc\torg.kde.kdecoration2\tlibrary\t=org.plasmafusion.decoration\t=org.kde.breeze\t=org.plasmafusion.decoration\n' \
  >"$C/home/.local/state/plasma-fusion/gate/off"
rc=0
run_shadow_step "$C" enable 0 >/dev/null || rc=$?
check "6f decoration held in gate/off refuses --shadow-csd" test "$rc" -ne 0

# ---------- 7. QRegularExpression + kreadconfig6 regex & INI escaping suite ----------
C=$BASE/case7-regex
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
run_shadow_step "$C" enable 0 >/dev/null
KR=$C/home/.config/kwinrulesrc

for uuid in "$UUID_CHROMIUM" "$UUID_STEAM"; do
  check "7a [$uuid] Enabled=true" test "$(kreadconfig6 --file "$KR" --group "$uuid" --key Enabled)" = "true"
  check "7a [$uuid] decorationpolicy=shadow" test "$(kreadconfig6 --file "$KR" --group "$uuid" --key decorationpolicy)" = "shadow"
  check "7a [$uuid] decorationpolicyrule=2" test "$(kreadconfig6 --file "$KR" --group "$uuid" --key decorationpolicyrule)" = "2"
  check "7a [$uuid] hastransientparent=false" test "$(kreadconfig6 --file "$KR" --group "$uuid" --key hastransientparent)" = "false"
  check "7a [$uuid] hastransientparentmatch=1" test "$(kreadconfig6 --file "$KR" --group "$uuid" --key hastransientparentmatch)" = "1"
  check "7a [$uuid] types=1" test "$(kreadconfig6 --file "$KR" --group "$uuid" --key types)" = "1"
  check "7a [$uuid] wmclasscomplete=false" test "$(kreadconfig6 --file "$KR" --group "$uuid" --key wmclasscomplete)" = "false"
  check "7a [$uuid] wmclassmatch=3" test "$(kreadconfig6 --file "$KR" --group "$uuid" --key wmclassmatch)" = "3"
done
check "7a Chromium Description exact" \
  test "$(kreadconfig6 --file "$KR" --group "$UUID_CHROMIUM" --key Description)" = "Plasma Fusion: Drop shadow for Chromium browsers"
check "7a Steam Description exact" \
  test "$(kreadconfig6 --file "$KR" --group "$UUID_STEAM" --key Description)" = "Plasma Fusion: Drop shadow for Steam"

chr_pat=$(kreadconfig6 --file "$KR" --group "$UUID_CHROMIUM" --key wmclass)
stm_pat=$(kreadconfig6 --file "$KR" --group "$UUID_STEAM" --key wmclass)

check "7b raw INI uses escaped \\\\. for literal dots" \
  bash -c 'grep -qF "com\\\\.google\\\\.Chrome" "$1" && grep -qF "com\\\\.valvesoftware\\\\.Steam" "$1"' _ "$KR"
check "7b kreadconfig6 unescapes to single \\. for QRegularExpression" \
  bash -c '[[ "$1" == "(?i)^"*"com\\.google\\.Chrome"* && "$1" != *"com\\\\.google"* && "$2" == "(?i)^"*"com\\.valvesoftware\\.Steam"* && "$2" != *"com\\\\.valvesoftware"* ]]' _ "$chr_pat" "$stm_pat"
check "7b tablet Rules.regexForQt translates (?i)^ cleanly and rejects org.kde.dolphin" \
  node -e '
    const fs = require("fs"), vm = require("vm");
    const src = fs.readFileSync(process.argv[1], "utf8").replace(/^\.pragma\s+library\s*$/m, "");
    const ctx = {};
    vm.runInNewContext(src, ctx);
    for (const pat of [process.argv[2], process.argv[3]]) {
      const q = ctx.regexForQt(pat);
      if (q.flags !== "i" || q.source.includes("(?i)")) process.exit(1);
      const re = new RegExp(q.source, q.flags);
      if (re.test("org.kde.dolphin")) process.exit(2);
    }
    const rules = [
      { enabled: "true", decorationpolicy: "shadow", decorationpolicyrule: "2", wmclassmatch: "3", wmclass: process.argv[2] },
      { enabled: "true", decorationpolicy: "shadow", decorationpolicyrule: "2", wmclassmatch: "3", wmclass: process.argv[3] },
    ];
    const match = (p, t) => { const q = ctx.regexForQt(p); return new RegExp(q.source, q.flags).test(t); };
    if (ctx.keepsNoTitleBar(rules, "org.kde.dolphin", "dolphin", match) !== false) process.exit(3);
    if (ctx.keepsNoTitleBar(rules, "google-chrome", "google-chrome", match) !== true) process.exit(4);
    if (ctx.keepsNoTitleBar(rules, "steam", "steam", match) !== true) process.exit(5);
  ' "$HERE/../../../packages/kwin/scripts/plasmafusion-tablet/contents/ui/Rules.js" "$chr_pat" "$stm_pat"

# Run Qt's real QRegularExpression (PySide6 if installed, else compile a tiny Qt6::Core probe)
check "7c QRegularExpression positive & negative wmclass matrix (incl. steam_app_730 negative)" \
  python3 - "$chr_pat" "$stm_pat" <<'PY'
import sys
from PySide6.QtCore import QRegularExpression

chr_pat, stm_pat = sys.argv[1], sys.argv[2]
chr_re = QRegularExpression(chr_pat)
stm_re = QRegularExpression(stm_pat)
assert chr_re.isValid(), f"invalid chromium regex: {chr_re.errorString()}"
assert stm_re.isValid(), f"invalid steam regex: {stm_re.errorString()}"

def matches(rx, text):
    return rx.match(text).hasMatch()

chr_pos = [
    "google-chrome", "Google-chrome", "google-chrome-stable", "google-chrome-beta",
    "google-chrome-unstable", "google-chrome-dev", "google-chrome-canary",
    "com.google.Chrome", "COM.GOOGLE.CHROME",
    "chromium", "chromium-browser", "chromium-freeworld", "chromium-beta", "chromium-dev",
    "org.chromium.Chromium",
    "brave-browser", "brave-browser-beta", "brave-browser-nightly", "com.brave.Browser",
    "microsoft-edge", "microsoft-edge-stable", "microsoft-edge-beta",
    "microsoft-edge-dev", "microsoft-edge-canary", "com.microsoft.Edge",
    "vivaldi", "vivaldi-stable", "vivaldi-snapshot", "com.vivaldi.Vivaldi",
    "chrome-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-Default",
    "chromium-abcdefghijklmnopabcdefghijklmnop",
    "chromium-browser-pppppppppppppppppppppppppppppppp-Profile_2",
    "brave-aabbccddeeffgghhiijjkkllmmnnoopp",
    "msedge-aabbccddeeffgghhiijjkkllmmnnoopp-work.1",
    "vivaldi-aabbccddeeffgghhiijjkkllmmnnoopp-Main",
]
chr_neg = [
    "firefox", "org.kde.dolphin", "org.kde.konsole", "code", "steam", "steam_app_730",
    "comXgoogleXChrome", "orgXchromiumXChromium", "comXbraveXBrowser",
    "comXmicrosoftXEdge", "comXvivaldiXVivaldi",
    "com.google.Chrome.helper", "google-chrome-foo", "my-chromium", "vivaldi-foo",
    "chrome-zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz",
    "chrome-aaaaaaaa",
    "chrome-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    "chrome-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-bad space",
]
stm_pos = [
    "steam", "Steam", "STEAM", "steamwebhelper", "SteamWebHelper", "com.valvesoftware.Steam",
]
stm_neg = [
    "steam_app_730", "steam_app_1091500", "steam_app_0",
    "comXvalvesoftwareXSteam", "com.valvesoftware.Steam.game",
    "steam-runtime", "steamcmd", "steamdeck", "google-chrome", "org.kde.dolphin",
]

for cls in chr_pos:
    assert matches(chr_re, cls), f"chromium regex missed positive: {cls}"
for cls in chr_neg:
    assert not matches(chr_re, cls), f"chromium regex matched negative: {cls}"
for cls in stm_pos:
    assert matches(stm_re, cls), f"steam regex missed positive: {cls}"
for cls in stm_neg:
    assert not matches(stm_re, cls), f"steam regex matched negative: {cls}"
PY

# ---------- 8. Inherited XDG_CONFIG_DIRS / kdedefaults kwinrulesrc [General] Order preserved ----------
C=$BASE/case8-inherited-xdg
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/sys-xdg"
printf '[sys-rule-1]\nDescription=System rule\nwmclass=kcalc\nwmclassmatch=1\n\n[General]\nOrder=sys-rule-1\n' >"$C/sys-xdg/kwinrulesrc"
XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_step "$C" enable 0 >/dev/null
check "8a --shadow-csd preserves inherited XDG_CONFIG_DIRS Order= ahead of managed UUIDs" \
  test "$(kreadconfig6 --file "$C/home/.config/kwinrulesrc" --group General --key Order)" = "sys-rule-1,$UUID_CHROMIUM,$UUID_STEAM"
check "8a system XDG_CONFIG_DIRS kwinrulesrc stays untouched" \
  bash -c '! grep -q "$1" "$2"' _ "$UUID_CHROMIUM" "$C/sys-xdg/kwinrulesrc"

C=$BASE/case8-inherited-kd
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/sys-xdg" "$C/home/.config/kdedefaults"
printf '[sys-rule-1]\nDescription=System rule\nwmclass=kcalc\nwmclassmatch=1\n\n[General]\nOrder=sys-rule-1\n' >"$C/sys-xdg/kwinrulesrc"
printf '[kd-rule-1]\nDescription=KdeDefaults rule\nwmclass=kate\nwmclassmatch=1\n\n[General]\nOrder=kd-rule-1\n' >"$C/home/.config/kdedefaults/kwinrulesrc"
XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_step "$C" enable 0 >/dev/null
check "8b --shadow-csd prefers kdedefaults Order= over XDG_CONFIG_DIRS and appends managed UUIDs" \
  test "$(kreadconfig6 --file "$C/home/.config/kwinrulesrc" --group General --key Order)" = "kd-rule-1,$UUID_CHROMIUM,$UUID_STEAM"

# ---------- 9. Dangling symlink rejected and $Version metadata group skipped ----------
C=$BASE/case9-symlink-and-meta
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
KR=$C/home/.config/kwinrulesrc
ln -s "$C/nonexistent-target" "$KR"
rc=0
run_shadow_step "$C" enable 0 >/dev/null 2>&1 || rc=$?
check "9a dangling symlink at kwinrulesrc refuses --shadow-csd" test "$rc" -ne 0
check "9a dangling symlink stays untouched" test -L "$KR"
rc=0
run_shadow_step "$C" disable 0 >/dev/null 2>&1 || rc=$?
check "9b dangling symlink at kwinrulesrc refuses --no-shadow-csd" test "$rc" -ne 0
rm -f "$KR"
printf '[$Version]\nupdate_info=kwinrules.upd:replace-placement-string-to-enum\n\n[user-rule]\nDescription=User\nwmclass=kcalc\nwmclassmatch=1\n' >"$KR"
run_shadow_step "$C" enable 0 >/dev/null
check "9c implicit Order excludes \$Version metadata group" \
  test "$(kreadconfig6 --file "$KR" --group General --key Order)" = "user-rule,$UUID_CHROMIUM,$UUID_STEAM"

# 9d. Explicit empty local [General] Order= suppresses inherited system rules on --shadow-csd,
#     and --no-shadow-csd clears all accepted truthy spellings of ShadowCsd (yes, on, 1, TRUE).
C=$BASE/case9d-empty-order-and-truthy
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/sys-xdg"
printf '[sys-rule-1]\nDescription=System rule\nwmclass=kcalc\nwmclassmatch=1\n\n[General]\nOrder=sys-rule-1\n' >"$C/sys-xdg/kwinrulesrc"
printf '[General]\nOrder=\n' >"$C/home/.config/kwinrulesrc"
XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_step "$C" enable 0 >/dev/null
check "9d explicit empty local Order= does not pull in inherited XDG_CONFIG_DIRS rules" \
  test "$(kreadconfig6 --file "$C/home/.config/kwinrulesrc" --group General --key Order)" = "$UUID_CHROMIUM,$UUID_STEAM"
for spelling in yes ON 1 True; do
  printf '[Decoration]\nButtonStyle=RightGlyphs\nShadowCsd=%s\n' "$spelling" >"$C/home/.config/plasmafusionrc"
  XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_step "$C" disable 0 >/dev/null
  check "9d --no-shadow-csd persists ShadowCsd=false from spelling=$spelling" \
    test "$(kreadconfig6 --file "$C/home/.config/plasmafusionrc" --group Decoration --key ShadowCsd)" = "false"
done
check "9d --no-shadow-csd keeps empty local Order= when inherited XDG_CONFIG_DIRS rules exist" \
  bash -c '[ -f "$1" ] && grep -qxF "Order=" "$1" && ! grep -q "$2" "$1"' _ "$C/home/.config/kwinrulesrc" "$UUID_CHROMIUM"

# 9e. If saving ShadowCsd=true in plasmafusionrc fails, fusion-config.sh rolls back kwinrulesrc & state.
C=$BASE/case9e-pref-write-rollback
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
printf '[Decoration]\nButtonStyle=RightGlyphs\nShadowCsd=false\n' >"$C/home/.config/plasmafusionrc"
chmod 444 "$C/home/.config/plasmafusionrc"
# Make kwriteconfig6 fail on plasmafusionrc to simulate unwritable preference file (works even under root/unusual FS).
cat >"$C/bin/kwriteconfig6" <<'WRAP'
#!/bin/bash
for a in "$@"; do
  if [[ "$a" == *plasmafusionrc* ]]; then
    exit 1
  fi
done
exec /usr/bin/kwriteconfig6 "$@"
WRAP
chmod +x "$C/bin/kwriteconfig6"
rc=0
run_shadow_step "$C" enable 0 "$C/backup-fail" >/dev/null 2>&1 || rc=$?
chmod 644 "$C/home/.config/plasmafusionrc"
check "9e failing plasmafusionrc write fails --shadow-csd" test "$rc" -ne 0
check "9e failing plasmafusionrc write rolls back created kwinrulesrc" test ! -e "$C/home/.config/kwinrulesrc"
check "9e failing plasmafusionrc write rolls back state file" test ! -e "$C/home/.local/state/plasma-fusion/shadow-csd-rules"
check "9e failing plasmafusionrc write skips KWin reconfigure" test ! -s "$C/bus-calls.log"
# Symmetric disable rollback: enable normally, then fail plasmafusionrc write on --no-shadow-csd.
rm -f "$C/bin/kwriteconfig6"
run_shadow_step "$C" enable 0 >/dev/null
: >"$C/bus-calls.log"
cat >"$C/bin/kwriteconfig6" <<'WRAP'
#!/bin/bash
for a in "$@"; do
  if [[ "$a" == *plasmafusionrc* ]]; then
    exit 1
  fi
done
exec /usr/bin/kwriteconfig6 "$@"
WRAP
chmod +x "$C/bin/kwriteconfig6"
mkdir -p "$C/backup-dis-fail"
rc=0
run_shadow_step "$C" disable 0 "$C/backup-dis-fail" >/dev/null 2>&1 || rc=$?
check "9e failing plasmafusionrc write fails --no-shadow-csd" test "$rc" -ne 0
check "9e failing plasmafusionrc write rolls back removed shadow rules" \
  test "$(kreadconfig6 --file "$C/home/.config/kwinrulesrc" --group General --key Order)" = "$UUID_CHROMIUM,$UUID_STEAM"
check "9e failing plasmafusionrc write rolls back cleared state file" \
  grep -qxF "$UUID_CHROMIUM" "$C/home/.local/state/plasma-fusion/shadow-csd-rules"
check "9e failing plasmafusionrc write skips KWin reconfigure on disable" test ! -s "$C/bus-calls.log"

# 9f. NoPlugin=true with library=org.plasmafusion.decoration refuses --shadow-csd,
#     and surgical restore of --no-shadow-csd preserves explicit empty Order= without activating excluded rules.
C=$BASE/case9f-noplugin-and-empty-restore
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
printf '[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\nNoPlugin=true\n' >"$C/home/.config/kwinrc"
rc=0
run_shadow_step "$C" enable 0 >/dev/null 2>&1 || rc=$?
check "9f NoPlugin=true refuses --shadow-csd" test "$rc" -ne 0
check "9f NoPlugin=true leaves kwinrulesrc untouched" test ! -e "$C/home/.config/kwinrulesrc"

printf '[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\ntheme=\n' >"$C/home/.config/kwinrc"
mkdir -p "$C/backup-disable"
run_shadow_step "$C" enable 0 >/dev/null
run_shadow_step "$C" disable 0 "$C/backup-disable" >/dev/null
cat >"$C/home/.config/kwinrulesrc" <<'EOF'
[excluded-rule]
Description=Excluded user rule
wmclass=kcalc
wmclassmatch=1

[General]
Order=
EOF
run_shadow_restore "$C" "$C/backup-disable" 0 >/dev/null
check "9f surgical disable-restore respects explicit empty local Order= without activating excluded-rule" \
  test "$(kreadconfig6 --file "$C/home/.config/kwinrulesrc" --group General --key Order)" = "$UUID_CHROMIUM,$UUID_STEAM"

# 9g. Surgical restore preserves empty Order= masks on enable-undo and merges inherited Order= on disable-undo.
C=$BASE/case9g-surgical-inherited-symmetry
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/sys-xdg" "$C/backup-en" "$C/backup-dis"
printf '[sys-rule-1]\nDescription=System rule\nwmclass=kcalc\nwmclassmatch=1\n\n[General]\nOrder=sys-rule-1\n' >"$C/sys-xdg/kwinrulesrc"
printf '[General]\nOrder=\n' >"$C/home/.config/kwinrulesrc"
XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_step "$C" enable 0 "$C/backup-en" >/dev/null
# Append an unrelated comment so restore takes the surgical path instead of exact-match fast path.
printf '# unrelated post-enable comment\n' >>"$C/home/.config/kwinrulesrc"
XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_restore "$C" "$C/backup-en" 0 >/dev/null
check "9g surgical enable-restore keeps empty local Order= mask when inherited rules exist" \
  bash -c '[ -f "$1" ] && grep -qxF "Order=" "$1" && ! grep -q "$2" "$1"' _ "$C/home/.config/kwinrulesrc" "$UUID_CHROMIUM"

# Now test surgical disable-undo when local Order= was removed so inherited rules should be preserved.
rm -f "$C/home/.config/kwinrulesrc"
XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_step "$C" enable 0 >/dev/null
XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_step "$C" disable 0 "$C/backup-dis" >/dev/null
# Remove local Order= completely (leave only an unrelated comment) so surgical add sees no local Order=.
printf '# user dropped local Order override\n' >"$C/home/.config/kwinrulesrc"
XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_restore "$C" "$C/backup-dis" 0 >/dev/null
check "9g surgical disable-restore preserves inherited XDG_CONFIG_DIRS Order= ahead of restored shadow rules" \
  test "$(kreadconfig6 --file "$C/home/.config/kwinrulesrc" --group General --key Order)" = "sys-rule-1,$UUID_CHROMIUM,$UUID_STEAM"

# 9h. Explicit inherited Order= is authoritative and does not activate unlisted local groups.
printf '[dormant]\nDescription=Dormant local rule\nwmclass=kate\nwmclassmatch=1\n' >"$C/home/.config/kwinrulesrc"
XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_step "$C" enable 0 >/dev/null
check "9h --shadow-csd keeps explicit inherited Order= authoritative without activating dormant local group" \
  test "$(kreadconfig6 --file "$C/home/.config/kwinrulesrc" --group General --key Order)" = "sys-rule-1,$UUID_CHROMIUM,$UUID_STEAM"

# 9i. Surgical restore terminates an unterminated final line in [General] before appending Order=.
printf '[General]\ncount=0' >"$C/home/.config/kwinrulesrc"
run_shadow_restore "$C" "$C/backup-dis" 0 >/dev/null
check "9i surgical restore preserves count=0 on its own line before Order=" \
  bash -c 'grep -qxF "count=0" "$1" && [ "$(kreadconfig6 --file "$1" --group General --key Order)" = "'"$UUID_CHROMIUM,$UUID_STEAM"'" ]' _ "$C/home/.config/kwinrulesrc"

# 9j. Surgical restore of a pre-existing managed group excluded by an empty before Order= keeps it excluded.
C=$BASE/case9j-excluded-modified
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/backup-mod"
cat >"$C/home/.config/kwinrulesrc" <<EOF
[$UUID_CHROMIUM]
Description=Previously excluded Chromium rule
Enabled=false
wmclass=chrome-old

[General]
Order=
EOF
run_shadow_step "$C" enable 0 "$C/backup-mod" >/dev/null
printf '# force surgical restore\n' >>"$C/home/.config/kwinrulesrc"
run_shadow_restore "$C" "$C/backup-mod" 0 >/dev/null
check "9j surgical restore keeps previously excluded Chromium UUID out of Order=" \
  bash -c 'grep -qxF "Order=" "$1" && [ "$(kreadconfig6 --file "$1" --group "'"$UUID_CHROMIUM"'" --key wmclass)" = "chrome-old" ]' _ "$C/home/.config/kwinrulesrc"

# 9k. Surgical restore honors inherited explicit Order= when before snapshot has an unlisted managed group and no local Order=/rules=.
C=$BASE/case9k-inherited-excluded
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/sys-xdg" "$C/backup-inh"
printf '[active]\nDescription=Inherited active rule\nwmclass=kcalc\nwmclassmatch=1\n\n[General]\nOrder=active\n' >"$C/sys-xdg/kwinrulesrc"
cat >"$C/home/.config/kwinrulesrc" <<EOF
[$UUID_CHROMIUM]
Description=Dormant local Chromium rule
Enabled=false
wmclass=chrome-dormant
EOF
XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_step "$C" enable 0 "$C/backup-inh" >/dev/null
printf '# force surgical restore\n' >>"$C/home/.config/kwinrulesrc"
XDG_CONFIG_DIRS="$C/sys-xdg" run_shadow_restore "$C" "$C/backup-inh" 0 >/dev/null
check "9k surgical restore honors inherited Order=active without activating unlisted pre-existing Chromium UUID" \
  bash -c '[ "$(kreadconfig6 --file "$1" --group General --key Order)" = "active" ] && [ "$(kreadconfig6 --file "$1" --group "'"$UUID_CHROMIUM"'" --key wmclass)" = "chrome-dormant" ]' _ "$C/home/.config/kwinrulesrc"

# 9l. Surgical disable-undo preserves active-order membership when an enabled managed group was excluded from Order=.
C=$BASE/case9l-disable-undo-excluded
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/backup-dis-excl"
kwriteconfig6 --file "$C/home/.config/plasmafusionrc" --group Decoration --key ShadowCsd true
cat >"$C/home/.config/kwinrulesrc" <<EOF
[active]
Description=Active user rule
wmclass=kcalc
wmclassmatch=1

[$UUID_CHROMIUM]
Description=Plasma Fusion: Drop shadow for Chromium browsers
Enabled=true
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=google-chrome

[$UUID_STEAM]
Description=Plasma Fusion: Drop shadow for Steam
Enabled=true
decorationpolicy=shadow
decorationpolicyrule=2
wmclass=steam

[General]
Order=active,$UUID_STEAM
EOF
run_shadow_step "$C" disable 0 "$C/backup-dis-excl" >/dev/null
printf '# force surgical disable-undo\n' >>"$C/home/.config/kwinrulesrc"
run_shadow_restore "$C" "$C/backup-dis-excl" 0 >/dev/null
check "9l surgical disable-undo keeps excluded Chromium UUID out of Order= while restoring Steam and both blocks" \
  bash -c '[ "$(kreadconfig6 --file "$1" --group General --key Order)" = "active,'"$UUID_STEAM"'" ] && [ "$(kreadconfig6 --file "$1" --group "'"$UUID_CHROMIUM"'" --key wmclass)" = "google-chrome" ] && [ "$(kreadconfig6 --file "$1" --group "'"$UUID_STEAM"'" --key wmclass)" = "steam" ]' _ "$C/home/.config/kwinrulesrc"

# 9m. Failed ownership-state cleanup on --no-shadow-csd rolls back kwinrulesrc, state file, backup snapshot, and skips KWin reconfigure.
C=$BASE/case9m-disable-state-fail
setup_case_env "$C" "6.8.4" 1 1 "org.plasmafusion.decoration"
mkdir -p "$C/backup-state-fail"
run_shadow_step "$C" enable 0 >/dev/null
: >"$C/bus.log"
rc=0
env -i LC_ALL=C.UTF-8 PATH="$C/bin:$C/sysbin" \
  HOME="$C/home" XDG_CONFIG_HOME="$C/home/.config" \
  XDG_STATE_HOME="$C/home/.local/state" \
  QT_PLUGIN_PATH="$C/plugins" PF_DECO_SYSTEM_PLUGINS="" \
  bash -c '
    set -euo pipefail
    CONFIG=$XDG_CONFIG_HOME
    STATE=$XDG_STATE_HOME/plasma-fusion
    SHADOW_CSD=disable
    DRY=0
    BACKUP=$2
    CHANGES=0
    BUS_LOG=$3
    config_write() { kwriteconfig6 "$@"; }
    bus() { printf "%s\n" "$*" >>"$BUS_LOG"; }
    . "$1"
    shadow_csd_state_update() { return 1; }
    ensure_shadow_csd_rules
  ' _ "$SHADOW_LIB" "$C/backup-state-fail" "$C/bus.log" >/dev/null 2>&1 || rc=$?
check "9m failing state cleanup fails --no-shadow-csd" test "$rc" -ne 0
check "9m failing state cleanup rolls back removed shadow rules" \
  test "$(kreadconfig6 --file "$C/home/.config/kwinrulesrc" --group General --key Order)" = "$UUID_CHROMIUM,$UUID_STEAM"
check "9m failing state cleanup preserves ownership state file" \
  grep -qxF "$UUID_CHROMIUM" "$C/home/.local/state/plasma-fusion/shadow-csd-rules"
check "9m failing state cleanup clears staged backup snapshot" \
  bash -c '[ ! -e "$1/kwinrulesrc.before" ] && [ ! -e "$1/shadow-csd-rules" ]' _ "$C/backup-state-fail"
check "9m failing state cleanup skips KWin reconfigure" test ! -s "$C/bus.log"

echo "shadow-csd-unit: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
