#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Performance gate (BACKLOG M6), run from the laptop: measures a built Plasma Fusion HOME tree in
# private virtual sessions on the test host (PFV_HOST, default thinkpad-fedora) with the BACKLOG
# section 8 method, compares the result with the section 7 budget and the stored baseline, prints
# the table and exits non-zero on a regression beyond noise.
#
#   run.sh [--stage DIR] [--runs N] [--name NAME] [--work DIR] [--size WxH] [--scale S]
#          [--baseline FILE] [--save-baseline] [--label TEXT] [--strict-budget] [--quiet-wait SEC]
#          [--dock-magnify on|off] [--kwin-gpu]
#
#   --stage DIR       built HOME tree (tools/build.sh output; default <repo>/stage/home)
#   --runs N          sessions to measure (default 3; about 3 minutes each)
#   --name NAME       session name prefix (default perf; sessions NAME-1..N in /var/tmp on the host)
#   --work DIR        seed, raw data and results (default <repo>/build/tests/perf)
#   --size, --scale   virtual output (default 1920x1200 at 1.333333, the ThinkPad panel at 4/3)
#   --baseline FILE   baseline to compare with (default tools/tests/perf/baseline.json)
#   --save-baseline   write this result as the baseline file (after a clean measurement)
#   --label TEXT      what was measured (for example the commit), stored with the result
#   --strict-budget   also fail when a budget row fails (today most rows do; see docs/parts/testing.md)
#   --quiet-wait SEC  without vslot.sh: before each run, wait up to SEC seconds (default 600) until
#                     no other virtual session runs on the host; a run that saw another session is
#                     marked noisy (with vslot.sh the exclusive slot lock does this)
#   --dock-magnify off  turn the dock's magnification off after the install: the reference for the
#                     E12 sweep budget (budget.json); judged against the budget only unless
#                     --baseline is given
#   --kwin-gpu        read KWin's GPU counters with sudo -n (read-only; KWin's /proc entries are
#                     private) for the E13 row "KWin GPU per frame" of the launcher
#   --app-icons familiar  draw the familiar app icons after the install (default designs: the
#                     designed tiles the baseline was measured with)
#   --arm stock       measure Fedora's stock Plasma in the same sessions (no install, empty HOME;
#                     scen-perf.sh PF_ARM): no gate, the runs are kept for analyze_ab.py, which
#                     prints the stock/Fusion table of runs of both arms
#
# Each run ends with KWrite maximized over the desktop cards and 30 s more idle (EFFECTS.md X3:
# the covered row); the dock windows' geometry changes during the sweep are counted (winmon.js).
# Exit status: 0 no regression, 1 regression (or budget failure with --strict-budget), 2 setup
# or publication error, 3 failed or incomplete session or no usable run, 4 geometry mismatch,
# 5 worse than the baseline only in noisy runs (re-run when quiet),
# 6 incompatible launcher timing in the baseline (record a separate card-aware baseline).
# Each run holds every session slot and the container-build lock of build/lead/vslot.sh (a quiet
# host; tools/tests/lib/common.sh, slot_prefix exclusive). Started under 'vslot.sh --exclusive',
# the driver uses those locks; started under a single slot it refuses (exit 2).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
# shellcheck source=tools/tests/lib/common.sh
source "$HERE/../lib/common.sh"
STAGE=$ROOT/stage/home; RUNS=3; NAME=perf; WORK=$ROOT/build/tests/perf; SIZE=1920x1200; SCALE=1.333333
BASELINE=$HERE/baseline.json; SAVE=0; LABEL=; STRICT=(); QUIET=600; MAGNIFY=on; KWIN_GPU=0; BASE_SET=0; ARM=fusion; APPICONS=designs
while [ $# -gt 0 ]; do
  case "$1" in
    --stage) STAGE=$2; shift 2 ;;
    --runs) RUNS=$2; shift 2 ;;
    --name) NAME=$2; shift 2 ;;
    --work) WORK=$2; shift 2 ;;
    --size) SIZE=$2; shift 2 ;;
    --scale) SCALE=$2; shift 2 ;;
    --baseline) BASELINE=$2; BASE_SET=1; shift 2 ;;
    --dock-magnify) MAGNIFY=$2; shift 2 ;;
    --kwin-gpu) KWIN_GPU=1; shift ;;
    --arm) ARM=$2; shift 2 ;;
    --app-icons) APPICONS=$2; shift 2 ;;
    --save-baseline) SAVE=1; shift ;;
    --label) LABEL=$2; shift 2 ;;
    --strict-budget) STRICT=(--strict-budget); shift ;;
    --quiet-wait) QUIET=$2; shift 2 ;;
    -h|--help) sed -n '2,/^set -u/p' "$0" | sed '$d'; exit 0 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done
[ -d "$STAGE/.local/share/plasma" ] || { echo "no built HOME tree at $STAGE (run tools/build.sh)" >&2; exit 2; }
[[ "$NAME" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { echo "bad session name $NAME" >&2; exit 2; }
[[ "$RUNS" =~ ^[1-9][0-9]*$ ]] || { echo "bad --runs $RUNS" >&2; exit 2; }
case "$ARM" in fusion|stock) ;; *) echo "bad --arm $ARM" >&2; exit 2 ;; esac
case "$APPICONS" in designs|familiar) ;; *) echo "bad --app-icons $APPICONS" >&2; exit 2 ;; esac
case "$MAGNIFY" in on) ;; off) [ "$BASE_SET" = 1 ] || BASELINE= ;; *) echo "bad --dock-magnify $MAGNIFY" >&2; exit 2 ;; esac
slot_prefix exclusive || exit 2
[ -n "$LABEL" ] || LABEL=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)
mkdir -p "$WORK" || exit 2
WORK=$(cd "$WORK" && pwd -P) || exit 2
RES=$WORK/results
# Cleanup can remove a link in the middle of the path even when both ends are outside.
resolve_baseline() {
  python3 - "$WORK" "$BASELINE" <<'PY'
from collections import deque
from pathlib import Path
import os, stat, sys

work = Path(sys.argv[1])
disposable = {work / name for name in ("results", "vsession-out", "seed")}
pending = deque(os.path.join(os.getcwd(), sys.argv[2]).split("/"))
directory = Path("/")
links = 0
while pending:
    part = pending.popleft()
    path = directory.parent if part == ".." else directory / part
    if path in disposable:
        sys.exit(f"keep the baseline outside the disposable work trees: {path}")
    try:
        # The kernel must check search permission even for "." and "..".
        mode = os.lstat(os.path.join(directory, part)).st_mode
    except PermissionError as error:
        sys.exit(str(error))
    except FileNotFoundError:
        if pending:
            sys.exit(f"missing baseline directory: {path}")
        break
    if stat.S_ISLNK(mode):
        links += 1
        if links > 40:
            sys.exit(f"too many baseline symlinks: {path}")
        dest = os.readlink(path)
        if dest.startswith("/"):
            directory = Path("/")
        pending.extendleft(reversed(dest.split("/")))
    elif pending and stat.S_ISDIR(mode):
        directory = path
    elif pending or not stat.S_ISREG(mode):
        sys.exit(f"invalid baseline path: {path}")
print(path, end="\0")
PY
}
if [[ -n $BASELINE ]]; then
  IFS= read -r -d '' BASELINE < <(resolve_baseline) || exit 2
elif [[ $SAVE = 1 && $ARM = fusion ]]; then
  echo "--save-baseline requires a baseline path" >&2
  exit 2
fi
rm -rf "$RES" "$WORK/vsession-out" || exit 2
mkdir -p "$RES/runs" || exit 2
make_seed "$STAGE" "$ROOT/tools" "$WORK/seed" || { echo "seed failed" >&2; exit 2; }
# Two ksystemstats instances can keep writing NetworkManager's global refresh rate.
# Let only the test daemon use its Linux network fallback, on both benchmark arms.
services=$WORK/seed/.local/share/dbus-1/services
mkdir -p "$services" || exit 2
cat >"$services/org.kde.ksystemstats1.service" <<'SERVICE' || exit 2
[D-BUS Service]
Name=org.kde.ksystemstats1
Exec=/usr/bin/env DBUS_SYSTEM_BUS_ADDRESS=unix:path=/dev/null /usr/bin/ksystemstats
SERVICE
# KWin's per-frame CSV (render start/end, presentation) and the window log of winmon.js.
mkdir -p "$WORK/seed/.config"
printf 'KWIN_LOG_PERFORMANCE_DATA=1\nQT_LOGGING_RULES=kwin_scripting.debug=true\n' >"$WORK/seed/.config/pfv-env"
# Scenario options (scen-perf.sh reads ~/pf-perf.env).
rm -f "$WORK/seed/pf-perf.env"
[ "$MAGNIFY" = off ] && echo "PF_DOCK_MAGNIFY=off" >>"$WORK/seed/pf-perf.env"
[ "$KWIN_GPU" = 1 ] && echo "PFSTAT_SUDO=1" >>"$WORK/seed/pf-perf.env"
[ "$ARM" = stock ] && echo "PF_ARM=stock" >>"$WORK/seed/pf-perf.env"
[ "$APPICONS" = familiar ] && echo "PF_APP_ICONS=familiar" >>"$WORK/seed/pf-perf.env"
T0=$(hssh 'date +%s') || { echo "host $HOST not reachable" >&2; exit 2; }
# shellcheck disable=SC2046  # one name per run
if session_in_use $(for i in $(seq 1 "$RUNS"); do echo "$NAME-$i"; done); then
  echo "a session named $NAME-N is running on $HOST (or the host did not answer); choose another --name" >&2
  exit 2
fi
cd "$WORK" || exit 2

# wait_quiet: until no other virtual session is on the host (at most QUIET seconds).
wait_quiet() {
  local end=$((SECONDS + QUIET)) s
  while :; do
    s=$(host_state) || return 0
    case "$s" in *"sessions=" | *"sessions= ") return 0 ;; esac
    [ "$SECONDS" -ge "$end" ] && { echo "   host still busy after ${QUIET}s: $s"; return 0; }
    sleep 20
  done
}
: >"$RES/host.jsonl"
slot_note | tee "$RES/slot.txt"
host_packages >"$RES/packages.txt"
cur=
failed=0
runs=()
trap 'echo "interrupted; cleaning up $cur on $HOST"; [ -n "$cur" ] && host_cleanup "$cur"; exit 130' INT TERM
for i in $(seq 1 "$RUNS"); do
  # the exclusive slot lock keeps the laptop's other sessions away; without vslot.sh, wait
  pf_vslot >/dev/null || wait_quiet
  before=$(host_state)
  echo "== run $i/$RUNS ($(date +%T)) $before"
  cur=$NAME-$i
  run_remote "$RES/remote-$i.log" "$NAME-$i" "${SLOT[@]}" env PFV_SCALE="$SCALE" PFV_CWD=out \
    bash "$ROOT/tools/vsession/remote.sh" "$NAME-$i" "$HERE/scen-perf.sh" "$WORK/seed" "$SIZE" 420 \
    || { echo "   run $i: remote.sh failed (see $RES/remote-$i.log)" >&2; failed=1; }
  after=$(host_state)
  echo "   done $(date +%T) $after"
  printf '{"run": "%s-%s", "before": "%s", "after": "%s"}\n' "$NAME" "$i" "$before" "$after" >>"$RES/host.jsonl"
  run=$RES/runs/$cur
  runs+=("$run")
  # A successful fetch can still contain a failed scenario or a timed-out session.
  if [[ ! -d vsession-out/$cur ]] || ! mv -T "vsession-out/$cur" "$run"; then
    echo "$cur: missing or uncollected output (see $RES/remote-$i.log)" >&2
    failed=1
  elif ! status=$(grep -E '^(scenario|session) rc=' "$run/scenario.log") ||
       [[ $status != $'scenario rc=0\nsession rc=0' ]]; then
    echo "$cur: incomplete or failed session (see $run/scenario.log)" >&2
    failed=1
  elif ! read -r recorded _ <"$run/arm.txt" || [[ $recorded != "arm=$ARM" ]]; then
    echo "$cur: expected arm=$ARM (see $run/arm.txt)" >&2
    failed=1
  elif [[ $ARM == fusion ]] && { ! status=$(grep '^fusion-config rc=' "$run/fusion-config.log") ||
       [[ $status != 'fusion-config rc=0' ]]; }; then
    echo "$cur: missing or failed Fusion setup (see $run/fusion-config.log)" >&2
    failed=1
  fi
  # remote.sh removes the host directory; also after a failed run
  host_cleanup "$NAME-$i"; cur=
done
trap - INT TERM
for i in $(seq 1 "$RUNS"); do
  host_coredumps "$T0" "/var/tmp/pfv-$NAME-$i/run"
done | python3 -c 'import json,sys; print(json.dumps([d for l in sys.stdin for d in json.loads(l)]))' >"$RES/coredumps.json"
echo "core dumps of these sessions: $(cat "$RES/coredumps.json")"
echo
[[ $failed = 0 && ${#runs[@]} = "$RUNS" ]] || exit 3
if [ "$ARM" = stock ]; then
  # The A/B analyzer checks the inputs and all launcher openings without applying Fusion budgets.
  (cd "$RES" && python3 "$HERE/analyze_ab.py" "${runs[@]}" >stock.md) || {
    echo "unusable stock measurements; see $RES/stock.md and $RES/runs" >&2
    exit 3
  }
  echo "stock arm: no gate; runs in $RES/runs (tools/tests/perf/analyze_ab.py RUN_DIR... compares the arms)"
  exit 0
fi
# A new baseline is not compared with the old one (it may be for another geometry).
CMP=$BASELINE; [ "$SAVE" = 1 ] && CMP=
[ "$MAGNIFY" = off ] && LABEL="$LABEL (dock magnification off)"
python3 "$HERE/gate.py" --geometry "$SIZE@$SCALE" --baseline "$CMP" --label "$LABEL" --host "$RES/host.jsonl" \
  --packages "$RES/packages.txt" --save "$RES/result.json" "${STRICT[@]}" "${runs[@]}" | tee "$RES/table.md"
rc=("${PIPESTATUS[@]}")
echo "results: $RES (table.md, result.json, runs/*)"
[[ ${rc[0]} = 0 ]] || exit "${rc[0]}"
[[ ${rc[1]} = 0 ]] || exit 2
if [[ $SAVE = 1 ]]; then
  tmp=$(mktemp -- "$BASELINE.XXXXXX") || exit 2
  trap 'rm -f -- "$tmp"' EXIT
  cp "$RES/result.json" "$tmp" || exit 2
  # Gate comparisons can use a quiet subset. A new reference needs every requested run.
  python3 - "$tmp" "$KWIN_GPU" "$BASELINE" "${runs[@]}" <<'PY' || exit 2
import json, math, os, sys
with open(sys.argv[1]) as source:
    result = json.load(source)
expected = [os.path.basename(path) for path in sys.argv[4:]]
if (result["runs"] != len(expected) or result["clean_runs"] != len(expected)
        or [r["run"] for r in result["per_run"]] != expected
        or not any(result["metrics"].values())):
    sys.exit("incomplete or noisy result; baseline unchanged")
for run in result["per_run"]:
    for name, value in run["metrics"].items():
        if value is not None and not math.isfinite(value):
            sys.exit(f"nonfinite {name} in {run['run']}; baseline unchanged")
for name, row in result["metrics"].items():
    # Some drivers expose no memory or engine counters. Keep these unavailable on every run.
    if row is None and (name.startswith("gem_") or name.endswith("_gpu_plasmashell")
                        or (name == "kwin_gpu_launcher_ms_per_frame" and sys.argv[2] == "0")):
        continue
    if not row or row["produced"] != len(expected) or not all(
            math.isfinite(row[key]) for key in ("min", "median", "max")):
        sys.exit(f"incomplete metric {name}; baseline unchanged")
# Keep the temporary copy private until validation finishes.
try:
    mode = os.stat(sys.argv[3]).st_mode & 0o777
except FileNotFoundError:
    mode = 0o666 & ~os.umask(0o777)
os.chmod(sys.argv[1], mode)
PY
  mv -fT -- "$tmp" "$BASELINE" || exit 2
  trap - EXIT
  echo "baseline written: $BASELINE"
fi
