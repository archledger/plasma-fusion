#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Unit tests for packages/compat/plasma-fusion-libreoffice:
#   1. Dispatches to the real libreoffice or soffice matching basename "$0" (skipping itself).
#   2. Direct invocation as plasma-fusion-libreoffice defaults to real libreoffice.
#   3. Mixed 1.0 + scaled Wayland outputs export QT_QPA_PLATFORM=xcb and log to compat.log.
#   4. Equal scales, single screen, headless/convert args, preset QT_QPA_PLATFORM, non-Qt
#      SAL_USE_VCLPLUGIN, or non-Wayland sessions leave QT_QPA_PLATFORM untouched.
#   5. compat.log is capped when exceeding 64 KiB, trimmed atomically to the last 200 lines
#      with the newest entry preserved and no temp files left behind.
#   6. Missing target binary exits 127 naming the missing command.
# Test tooling only, not installed; runs completely offline in a scratch directory.
#
#   libreoffice-guard-unit.sh BASE
#
# BASE must be a parent directory on disk (not /tmp); a unique scratch subdirectory is created
# inside BASE and removed on exit so the caller's directory is never deleted.
set -euo pipefail
BASE_PARENT=${1:?scratch parent directory}
BASE_PARENT=$(realpath -m -- "$BASE_PARENT")
case $BASE_PARENT in /tmp/* | /tmp) echo "use a directory on disk, not /tmp" >&2; exit 2 ;; esac
HERE=$(cd "$(dirname "$0")" && pwd)
GUARD=$HERE/../plasma-fusion-libreoffice
[ -x "$GUARD" ] || { echo "FAIL: $GUARD is missing or not executable"; exit 1; }
mkdir -p "$BASE_PARENT"
BASE=$(mktemp -d "$BASE_PARENT/pf-libreoffice-guard-unit.XXXXXXXX")
trap 'rm -rf "$BASE"' EXIT

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; }

# Minimal system tool dir so the host's /usr/bin/libreoffice or /usr/bin/soffice never leak in.
SYS=$BASE/sys
mkdir -p "$SYS"
for t in basename bash cat date head mkdir mktemp mv python3 readlink rm tail timeout wc; do
  ln -sf "$(command -v "$t")" "$SYS/$t"
done

REALBIN=$BASE/realbin
USERBIN=$BASE/userbin
mkdir -p "$REALBIN" "$USERBIN"
ln -s "$GUARD" "$USERBIN/libreoffice"
ln -s "$GUARD" "$USERBIN/soffice"

cat >"$REALBIN/libreoffice" <<'EOF'
#!/bin/bash
printf 'target=libreoffice\nqpa=%s\nargs=%s\n' "${QT_QPA_PLATFORM:-}" "$*"
EOF
cat >"$REALBIN/soffice" <<'EOF'
#!/bin/bash
printf 'target=soffice\nqpa=%s\nargv0_env=%s\nargs=%s\n' "${QT_QPA_PLATFORM:-}" "${PF_COMPAT_ARGV0-<unset>}" "$*"
EOF
cat >"$REALBIN/kscreen-doctor" <<'EOF'
#!/bin/bash
cat "$FAKE_KSCREEN"
EOF
chmod +x "$REALBIN/libreoffice" "$REALBIN/soffice" "$REALBIN/kscreen-doctor"

MIXED=$BASE/mixed.json
EQUAL=$BASE/equal.json
printf '{"outputs":[{"name":"eDP-1","enabled":true,"connected":true,"scale":1.5},{"name":"HDMI-1","enabled":true,"connected":true,"scale":1.0}]}\n' >"$MIXED"
printf '{"outputs":[{"name":"eDP-1","enabled":true,"connected":true,"scale":1.5},{"name":"HDMI-1","enabled":true,"connected":true,"scale":1.5}]}\n' >"$EQUAL"

run_guard() { # HOME CMD KSCREEN WAYLAND [EXTRA_ENV...] -- [ARGS...]
  local h=$1 cmd=$2 ks=$3 wl=$4
  shift 4
  local -a env_args=(PATH="$USERBIN:$REALBIN:$SYS" HOME="$h" XDG_STATE_HOME="$h/.local/state" FAKE_KSCREEN="$ks")
  [ -z "$wl" ] || env_args+=(WAYLAND_DISPLAY="$wl")
  while [ $# -gt 0 ] && [ "$1" != -- ]; do
    env_args+=("$1")
    shift
  done
  [ "${1:-}" != -- ] || shift
  env -i "${env_args[@]}" "$cmd" "$@"
}

# 1. Mixed screens via libreoffice symlink -> real libreoffice with QT_QPA_PLATFORM=xcb + log.
H=$BASE/h1
mkdir -p "$H"
out=$(run_guard "$H" "$USERBIN/libreoffice" "$MIXED" wayland-0 -- --writer doc.odt)
LOG=$H/.local/state/plasma-fusion/compat.log
if grep -qxF 'target=libreoffice' <<<"$out" &&
  grep -qxF 'qpa=xcb' <<<"$out" &&
  grep -qxF 'args=--writer doc.odt' <<<"$out" &&
  [ -f "$LOG" ] && grep -q 'libreoffice through XWayland' "$LOG"; then
  ok "1 libreoffice symlink dispatches to real libreoffice with QT_QPA_PLATFORM=xcb and logs"
else
  bad "1 libreoffice mixed: $out / log=$(cat "$LOG" 2>&1 || true)"
fi

# 2. Mixed screens via soffice symlink -> real soffice with QT_QPA_PLATFORM=xcb + soffice log line.
H=$BASE/h2
mkdir -p "$H"
out=$(run_guard "$H" "$USERBIN/soffice" "$MIXED" wayland-0 -- --calc sheet.ods)
LOG=$H/.local/state/plasma-fusion/compat.log
if grep -qxF 'target=soffice' <<<"$out" &&
  grep -qxF 'qpa=xcb' <<<"$out" &&
  grep -qxF 'args=--calc sheet.ods' <<<"$out" &&
  [ -f "$LOG" ] && grep -q 'soffice through XWayland' "$LOG"; then
  ok "2 soffice symlink dispatches to real soffice with QT_QPA_PLATFORM=xcb and logs"
else
  bad "2 soffice mixed: $out / log=$(cat "$LOG" 2>&1 || true)"
fi

# 3. Direct invocation as plasma-fusion-libreoffice falls back to real libreoffice.
H=$BASE/h3
mkdir -p "$H"
out=$(run_guard "$H" "$GUARD" "$EQUAL" wayland-0 -- --version)
if grep -qxF 'target=libreoffice' <<<"$out" && grep -qxF 'qpa=' <<<"$out"; then
  ok "3 direct plasma-fusion-libreoffice invocation dispatches to real libreoffice"
else
  bad "3 direct invocation: $out"
fi

# 4. Bypass conditions: equal scales, headless, preset QT_QPA_PLATFORM, gtk3 VCL, no Wayland.
H=$BASE/h4
mkdir -p "$H"
out=$(run_guard "$H" "$USERBIN/soffice" "$EQUAL" wayland-0 -- file.odt)
if grep -qxF 'target=soffice' <<<"$out" && grep -qxF 'qpa=' <<<"$out" && [ ! -e "$H/.local/state/plasma-fusion/compat.log" ]; then
  ok "4a equal scales keep native backend without logging"
else
  bad "4a equal scales: $out"
fi
out=$(run_guard "$H" "$USERBIN/soffice" "$MIXED" wayland-0 -- --headless --convert-to pdf file.odt)
if grep -qxF 'qpa=' <<<"$out"; then
  ok "4b --headless bypasses XWayland guard"
else
  bad "4b --headless: $out"
fi
out=$(run_guard "$H" "$USERBIN/soffice" "$MIXED" wayland-0 QT_QPA_PLATFORM=wayland -- file.odt)
if grep -qxF 'qpa=wayland' <<<"$out"; then
  ok "4c preset QT_QPA_PLATFORM is respected"
else
  bad "4c preset QT_QPA_PLATFORM: $out"
fi
out=$(run_guard "$H" "$USERBIN/soffice" "$MIXED" wayland-0 SAL_USE_VCLPLUGIN=gtk3 -- file.odt)
if grep -qxF 'qpa=' <<<"$out"; then
  ok "4d non-Qt SAL_USE_VCLPLUGIN bypasses XWayland guard"
else
  bad "4d gtk3 SAL_USE_VCLPLUGIN: $out"
fi
out=$(run_guard "$H" "$USERBIN/soffice" "$MIXED" "" -- file.odt)
if grep -qxF 'qpa=' <<<"$out"; then
  ok "4e missing WAYLAND_DISPLAY bypasses XWayland guard"
else
  bad "4e missing WAYLAND_DISPLAY: $out"
fi

# 5. compat.log rotation/cap: seeded over 64 KiB -> trimmed to 200 lines preserving newest entry.
H=$BASE/h5
mkdir -p "$H/.local/state/plasma-fusion"
LOG=$H/.local/state/plasma-fusion/compat.log
python3 - "$LOG" <<'PY'
import sys
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    for i in range(1, 1001):
        fh.write(f"2026-01-01T00:00:00+00:00 libreoffice through XWayland (screens: eDP-1=1.5 HDMI-1=1) entry-{i:04d}\n")
PY
before_bytes=$(wc -c <"$LOG")
run_guard "$H" "$USERBIN/soffice" "$MIXED" wayland-0 -- doc.odt >/dev/null
after_bytes=$(wc -c <"$LOG")
after_lines=$(wc -l <"$LOG")
last_line=$(tail -n 1 "$LOG")
leftover=$(find "$H/.local/state/plasma-fusion" -maxdepth 1 -name 'compat.log.*' | wc -l)
if [ "$before_bytes" -gt 65536 ] &&
  [ "$after_bytes" -le 65536 ] &&
  [ "$after_lines" -eq 200 ] &&
  grep -q 'soffice through XWayland' <<<"$last_line" &&
  grep -q 'entry-0802' "$LOG" &&
  ! grep -q 'entry-0801' "$LOG" &&
  [ "$leftover" -eq 0 ]; then
  ok "5 compat.log over 64 KiB is trimmed atomically to last 200 lines with newest entry kept"
else
  bad "5 compat.log cap: before=$before_bytes after=$after_bytes lines=$after_lines leftover=$leftover last='$last_line'"
fi

# 6. Missing target binary in PATH exits 127 and names the missing binary.
H=$BASE/h6
mkdir -p "$H"
rc=0
err=$(env -i PATH="$USERBIN:$SYS" HOME="$H" PF_COMPAT_FALLBACK_DIRS="" "$USERBIN/soffice" 2>&1) || rc=$?
if [ "$rc" = 127 ] && grep -q 'no soffice found in PATH' <<<"$err"; then
  ok "6 missing soffice exits 127 with clear message"
else
  bad "6 missing soffice: rc=$rc err=$err"
fi

# 7. Nix wrapProgram layout (.plasma-fusion-libreoffice-wrapped behind a wrapper exporting
#    PF_COMPAT_ARGV0="$0") preserves soffice dispatch on a host exposing only soffice and does
#    not leak PF_COMPAT_ARGV0 into the launched binary.
H=$BASE/h7
NIXDIR=$BASE/nix-libexec
NIXUSER=$BASE/nix-userbin
SOFFICE_ONLY=$BASE/soffice-only
mkdir -p "$H" "$NIXDIR" "$NIXUSER" "$SOFFICE_ONLY"
cp -p "$GUARD" "$NIXDIR/.plasma-fusion-libreoffice-wrapped"
cat >"$NIXDIR/plasma-fusion-libreoffice" <<EOF
#!/bin/bash
export PF_COMPAT_ARGV0="\$0"
exec -a "\$0" "$NIXDIR/.plasma-fusion-libreoffice-wrapped" "\$@"
EOF
chmod +x "$NIXDIR/plasma-fusion-libreoffice"
ln -s "$NIXDIR/plasma-fusion-libreoffice" "$NIXUSER/soffice"
cp -p "$REALBIN/soffice" "$SOFFICE_ONLY/soffice"
cp -p "$REALBIN/kscreen-doctor" "$SOFFICE_ONLY/kscreen-doctor"
out=$(env -i PATH="$NIXUSER:$SOFFICE_ONLY:$SYS" HOME="$H" XDG_STATE_HOME="$H/.local/state" \
  WAYLAND_DISPLAY=wayland-0 FAKE_KSCREEN="$MIXED" PF_COMPAT_FALLBACK_DIRS="" \
  "$NIXUSER/soffice" --calc nix.ods)
if grep -qxF 'target=soffice' <<<"$out" &&
  grep -qxF 'qpa=xcb' <<<"$out" &&
  grep -qxF 'argv0_env=<unset>' <<<"$out" &&
  grep -qxF 'args=--calc nix.ods' <<<"$out"; then
  ok "7 Nix-wrapped soffice dispatches to real soffice-only host without leaking PF_COMPAT_ARGV0"
else
  bad "7 Nix-wrapped soffice: $out"
fi

# 8. A searchable directory named soffice earlier in PATH is skipped in favor of the real binary.
H=$BASE/h8
DIRBIN=$BASE/dirbin
mkdir -p "$H" "$DIRBIN/soffice"
out=$(env -i PATH="$USERBIN:$DIRBIN:$REALBIN:$SYS" HOME="$H" XDG_STATE_HOME="$H/.local/state" \
  WAYLAND_DISPLAY=wayland-0 FAKE_KSCREEN="$EQUAL" "$USERBIN/soffice" --version)
if grep -qxF 'target=soffice' <<<"$out"; then
  ok "8 directory named soffice in PATH is skipped cleanly"
else
  bad "8 directory named soffice: $out"
fi

# 9. Byte-cap enforcement: 199 x 350-byte lines (~69.6 KiB) + new entry trims strictly <= 64 KiB
#    retaining newest complete lines; single >64 KiB entry trims strictly <= 64 KiB.
H=$BASE/h9
mkdir -p "$H/.local/state/plasma-fusion"
LOG=$H/.local/state/plasma-fusion/compat.log
python3 - "$LOG" <<'PY'
import sys
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    for i in range(1, 200):
        fh.write(f"line-{i:04d}-" + ("x" * 339) + "\n")
PY
run_guard "$H" "$USERBIN/soffice" "$MIXED" wayland-0 -- big.odt >/dev/null
after_bytes=$(wc -c <"$LOG")
if [ "$after_bytes" -le 65536 ] && grep -q 'soffice through XWayland' "$LOG" && grep -q 'line-0199-' "$LOG"; then
  ok "9a long-line log trims strictly <= 65536 bytes while keeping newest complete lines ($after_bytes B)"
else
  bad "9a long-line log trim: bytes=$after_bytes"
fi
python3 - "$LOG" <<'PY'
import sys
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    fh.write("oversized-" + ("y" * 70000))
PY
run_guard "$H" "$USERBIN/soffice" "$MIXED" wayland-0 -- huge.odt >/dev/null
after_bytes=$(wc -c <"$LOG")
if [ "$after_bytes" -eq 65536 ] && grep -q 'soffice through XWayland' "$LOG"; then
  ok "9b single >64 KiB line trims to newest 65536 bytes ($after_bytes B)"
else
  bad "9b huge-line trim: bytes=$after_bytes"
fi

# 10. Concurrent launches under rotation preserve entries without losing concurrent appends.
H=$BASE/h10
mkdir -p "$H/.local/state/plasma-fusion"
LOG=$H/.local/state/plasma-fusion/compat.log
python3 - "$LOG" <<'PY'
import sys
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    for i in range(1, 1001):
        fh.write(f"seed-{i:04d}-" + ("z" * 60) + "\n")
PY
run_guard "$H" "$USERBIN/libreoffice" "$MIXED" wayland-0 -- a.odt >/dev/null &
p1=$!
run_guard "$H" "$USERBIN/soffice" "$MIXED" wayland-0 -- b.ods >/dev/null &
p2=$!
wait "$p1" "$p2"
if grep -q 'libreoffice through XWayland' "$LOG" && grep -q 'soffice through XWayland' "$LOG"; then
  ok "10 concurrent launches under rotation keep both log entries"
else
  bad "10 concurrent rotation lost an entry: $(tail -n 5 "$LOG" 2>&1 || true)"
fi

echo "libreoffice-guard-unit: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
