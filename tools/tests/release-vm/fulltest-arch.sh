#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# fulltest-arch.sh NAME [fresh|switch|update|live-check] [OPTIONS]: Arch full-profile VM lane.
#
#   --db plasma-fusion-full-candidates|plasma-fusion-full-beta
#   --set R                   Explicit set number (default: current-<db>.json or live set.json)
#   --server URL              Repository base URL (default: candidates or latest/download)
#   --from-repo SECTION=URL   Starting repository for update mode (default: live plasma-fusion-full)
#   --from-set P              Pin expected starting set P (< R) in update mode
#   --post-status             Opt-in GitHub commit-status posting (full-profile/arch set=<R>)
#   --status-url URL          Optional https:// target_url attached to posted commit statuses
#   --aur-channel public|local  Stock AUR source in switch mode (default: public)
#
# Results: $PF_VM_HOME/results/NAME-arch-full[-MODE]/
# Exit codes: 0 pass, 1 lane/post fail, 2 usage/pre-flight.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
H=${PF_VM_HOME:-$HOME/pf-vm}

DEFAULT_CAND_SERVER='https://github.com/archledger/plasma-fusion-full-arch/releases/download'
DEFAULT_CAND_SERVER="$DEFAULT_CAND_SERVER/candidates"
DEFAULT_LIVE_SERVER='https://github.com/archledger/plasma-fusion-full-arch/releases/latest'
DEFAULT_LIVE_SERVER="$DEFAULT_LIVE_SERVER/download"
FULL_ARCH_WARNING='If pacman -Syu asks "Remove plasma-fusion-full? [y/N]",'
FULL_ARCH_WARNING="$FULL_ARCH_WARNING answer no and wait for a matching set."

usage() {
  local rc=${1:-2}
  sed -n '5,17p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit "$rc"
}

die_usage() {
  echo "fulltest-arch.sh: $*" >&2
  exit 2
}

validate_repo_slug() {
  local label=$1 repo=$2 owner repo_name
  [[ $repo =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] ||
    die_usage "$label must be OWNER/NAME: '$repo'"
  owner=${repo%%/*}
  repo_name=${repo#*/}
  if [ "$owner" = . ] || [ "$owner" = .. ] || [ "$repo_name" = . ] || [ "$repo_name" = .. ]; then
    die_usage "$label has invalid path segment: '$repo'"
  fi
}

validate_set_num() {
  local label=$1 val=$2
  [[ $val =~ ^[1-9][0-9]*$ ]] && [ "$val" -ge 101 ] ||
    die_usage "$label must be an integer >= 101: '$val'"
}

validate_https_url() {
  local label=$1 url=$2 url_re
  url_re='^https://[^[:space:][:cntrl:]/@?#:]+(:[0-9]+)?([/?#][^[:space:][:cntrl:]]*)?$'
  [[ $url =~ $url_re ]] || die_usage "$label must be an https:// URL: '$url'"
}

# ---------- Pre-flight argument parsing and validation (before creating $OUT or VM) ----------

[ $# -ge 1 ] || usage 2
case $1 in -h | --help) usage 0 ;; esac

name=$1
shift
[[ $name =~ ^[A-Za-z0-9._-]+$ ]] && [ "$name" != . ] && [ "$name" != .. ] ||
  die_usage "invalid VM name: '$name'"

mode=fresh
if [ $# -gt 0 ] && [[ $1 != -* ]]; then
  mode=$1
  shift
fi
case $mode in
  fresh) OUT=$H/results/$name-arch-full ;;
  switch) OUT=$H/results/$name-arch-full-switch ;;
  update) OUT=$H/results/$name-arch-full-update ;;
  live-check) OUT=$H/results/$name-arch-full-live-check ;;
  *) die_usage "unknown mode '$mode' (expected fresh, switch, update, or live-check)" ;;
esac

db=''
db_given=0
target_set=''
set_given=0
server=''
server_given=0
from_repo=''
from_repo_given=0
from_set=''
from_set_given=0
POST_STATUS=0
status_url=''
status_url_given=0
aur_channel=public
aur_channel_given=0

while [ $# -gt 0 ]; do
  case $1 in
    --db)
      [ $# -ge 2 ] || die_usage "--db requires an argument"
      db=$2; db_given=1; shift 2 ;;
    --set)
      [ $# -ge 2 ] || die_usage "--set requires an argument"
      target_set=$2; set_given=1; shift 2 ;;
    --server)
      [ $# -ge 2 ] || die_usage "--server requires an argument"
      server=$2; server_given=1; shift 2 ;;
    --from-repo)
      [ $# -ge 2 ] || die_usage "--from-repo requires an argument"
      from_repo=$2; from_repo_given=1; shift 2 ;;
    --from-set)
      [ $# -ge 2 ] || die_usage "--from-set requires an argument"
      from_set=$2; from_set_given=1; shift 2 ;;
    --post-status)
      POST_STATUS=1; shift ;;
    --status-url)
      [ $# -ge 2 ] || die_usage "--status-url requires an argument"
      status_url=$2; status_url_given=1; shift 2 ;;
    --aur-channel)
      [ $# -ge 2 ] || die_usage "--aur-channel requires an argument"
      aur_channel=$2; aur_channel_given=1; shift 2 ;;
    -h | --help)
      usage 0 ;;
    *)
      die_usage "unknown option or argument: '$1'" ;;
  esac
done

case ${PF_ALLOW_LOCAL_URL:-0} in
  0 | 1) ;;
  *) die_usage "PF_ALLOW_LOCAL_URL must be 0 or 1: '${PF_ALLOW_LOCAL_URL:-}'" ;;
esac

FULL_ARCH_REPO=${PF_FULL_ARCH_REPO:-archledger/plasma-fusion-full-arch}
validate_repo_slug PF_FULL_ARCH_REPO "$FULL_ARCH_REPO"

if [ "$mode" = live-check ]; then
  if [ "$db_given" = 1 ] && [ "$db" != plasma-fusion-full ]; then
    die_usage "live-check uses fixed db plasma-fusion-full, not '$db'"
  fi
  db=plasma-fusion-full
  [ "$server_given" = 1 ] || server=$DEFAULT_LIVE_SERVER
else
  [ "$db_given" = 1 ] || db=plasma-fusion-full-candidates
  case $db in
    plasma-fusion-full-candidates | plasma-fusion-full-beta) ;;
    *) die_usage "--db must be plasma-fusion-full-candidates or plasma-fusion-full-beta" ;;
  esac
  [ "$server_given" = 1 ] || server=$DEFAULT_CAND_SERVER
fi
[ -n "$server" ] || die_usage "--server must not be empty"

if [ "$set_given" = 1 ]; then
  validate_set_num --set "$target_set"
fi

start_db=''
start_server=''
if [ "$from_repo_given" = 1 ] || [ "$from_set_given" = 1 ]; then
  [ "$mode" = update ] || die_usage "--from-repo and --from-set are valid in update mode only"
fi
if [ "$mode" = update ]; then
  if [ "$from_repo_given" = 1 ]; then
    case $from_repo in
      *=*)
        start_db=${from_repo%%=*}
        start_server=${from_repo#*=}
        ;;
      *) die_usage "--from-repo must be SECTION=URL: '$from_repo'" ;;
    esac
    [[ $start_db =~ ^[a-z0-9][a-z0-9-]*$ ]] ||
      die_usage "invalid --from-repo section name: '$start_db'"
    case $start_db in
      options | core | extra | core-testing | extra-testing | kde-unstable)
        die_usage "--from-repo section conflicts with system repository: '$start_db'" ;;
    esac
    [ -n "$start_server" ] || die_usage "--from-repo server URL must not be empty"
  else
    start_db=plasma-fusion-full
    start_server=$DEFAULT_LIVE_SERVER
  fi
  if [ "$from_set_given" = 1 ]; then
    validate_set_num --from-set "$from_set"
  fi
fi

if [ "$aur_channel_given" = 1 ] && [ "$mode" != switch ]; then
  die_usage "--aur-channel is valid in switch mode only"
fi
case $aur_channel in
  public | local) ;;
  *) die_usage "--aur-channel must be public or local: '$aur_channel'" ;;
esac

if [ "$status_url_given" = 1 ]; then
  validate_https_url --status-url "$status_url"
fi
if [ "$POST_STATUS" = 1 ]; then
  command -v gh >/dev/null 2>&1 || die_usage "--post-status requires gh on PATH"
fi

# ---------- Pre-flight metadata verification and installer stamping ----------

PREFLIGHT_TMP=$(mktemp -d)
cleanup_preflight() {
  [ -z "${PREFLIGHT_TMP:-}" ] || rm -rf -- "$PREFLIGHT_TMP"
}
trap cleanup_preflight EXIT

# Parse full-lane-tool.py KEY=VALUE stdout safely with shlex without using eval.
parse_verify_kv() {
  local kv_file=$1 nul_file=$2
  python3 -I - "$kv_file" "$nul_file" <<'PY'
import shlex
import sys

ALLOWED = (
    "SET",
    "DB",
    "KIND",
    "TARGET",
    "GUEST_TARGET",
    "KWIN_VERSION",
    "KWIN_TAG",
    "PF_VERSION",
    "STATUS_TARGETS",
)
seen = {}
with open(sys.argv[1], encoding="utf-8") as fh:
    for raw in fh:
        line = raw.rstrip("\r\n")
        if not line:
            continue
        key, sep, val = line.partition("=")
        if not sep or key not in ALLOWED or key in seen:
            raise SystemExit(f"unexpected metadata line: {line!r}")
        parts = shlex.split(val)
        parsed = parts[0] if len(parts) == 1 else " ".join(parts)
        if "\0" in parsed or "\n" in parsed:
            raise SystemExit(f"invalid control character in {key}")
        seen[key] = parsed

missing = [k for k in ALLOWED if k not in seen]
if missing:
    raise SystemExit(f"missing metadata keys: {missing}")

with open(sys.argv[2], "wb") as out:
    for key in ALLOWED:
        out.write(seen[key].encode("utf-8") + b"\0")
PY
}

run_verify_meta() {
  local prefix=$1 kind=$2 v_db=$3 v_server=$4 v_set=$5 req_reb=$6 v_dir=$7
  local -a args=()
  local rc=0
  mkdir -p "$v_dir"
  if [ "$kind" = candidate ]; then
    args=(
      verify-candidate
      --server "$v_server"
      --db "$v_db"
      --repo "$FULL_ARCH_REPO"
      --repo-root "$ROOT"
      --out "$v_dir"
    )
  else
    args=(
      verify-live
      --server "$v_server"
      --db "$v_db"
      --repo-root "$ROOT"
      --out "$v_dir"
    )
    [ "$req_reb" != 1 ] || args+=(--require-rebuild)
  fi
  [ -z "$v_set" ] || args+=(--set "$v_set")
  [ "${PF_ALLOW_LOCAL_URL:-0}" != 1 ] || args+=(--allow-local-url)

  python3 "$HERE/full-lane-tool.py" "${args[@]}" \
    >"$v_dir/kv.txt" 2>"$v_dir/verify.err" || rc=$?
  if [ "$rc" != 0 ]; then
    cat "$v_dir/verify.err" >&2
    exit 2
  fi
  parse_verify_kv "$v_dir/kv.txt" "$v_dir/parsed.nul" || exit 2

  local -a vals=()
  local item
  while IFS= read -r -d '' item; do
    vals+=("$item")
  done <"$v_dir/parsed.nul"
  [ "${#vals[@]}" -eq 9 ] || die_usage "metadata parser returned ${#vals[@]} values"

  printf -v "${prefix}_SET" '%s' "${vals[0]}"
  printf -v "${prefix}_DB" '%s' "${vals[1]}"
  printf -v "${prefix}_KIND" '%s' "${vals[2]}"
  printf -v "${prefix}_TARGET" '%s' "${vals[3]}"
  printf -v "${prefix}_GUEST_TARGET" '%s' "${vals[4]}"
  printf -v "${prefix}_KWIN_VERSION" '%s' "${vals[5]}"
  printf -v "${prefix}_KWIN_TAG" '%s' "${vals[6]}"
  printf -v "${prefix}_PF_VERSION" '%s' "${vals[7]}"
  if [ "$prefix" = TARGET ]; then
    printf -v "${prefix}_STATUS_TARGETS" '%s' "${vals[8]}"
  fi
}

stamp_arch_installer() {
  local repo_spec=$1 out_path=$2 log_path=$3 rc=0
  "$ROOT/packaging/stamp-installer.sh" \
    --copr "${PF_COPR_FEDORA:-44 45}" \
    --ppa "${PF_PPA_SERIES:-stonking}" \
    --deb "${PF_DEB_TARGETS:-neon testing}" \
    --full-fedora "${PF_FULL_FEDORA:-44}" \
    --full-arch \
    --full-arch-repo "$repo_spec" \
    "$out_path" >"$log_path" 2>&1 || rc=$?
  if [ "$rc" != 0 ]; then
    cat "$log_path" >&2
    exit 2
  fi
}

TARGET_SET='' TARGET_DB='' TARGET_KIND='' TARGET_TARGET='' TARGET_GUEST_TARGET=''
TARGET_KWIN_VERSION='' TARGET_KWIN_TAG='' TARGET_PF_VERSION='' TARGET_STATUS_TARGETS=''
if [ "$mode" = live-check ]; then
  run_verify_meta TARGET live "$db" "$server" "$target_set" "$POST_STATUS" \
    "$PREFLIGHT_TMP/verified"
else
  run_verify_meta TARGET candidate "$db" "$server" "$target_set" 0 "$PREFLIGHT_TMP/verified"
fi

declare -a STATUS_TARGET_LIST=()
if [ -n "$TARGET_STATUS_TARGETS" ]; then
  read -r -a STATUS_TARGET_LIST <<<"$TARGET_STATUS_TARGETS"
fi

START_SET='' START_DB='' START_KIND='' START_TARGET='' START_GUEST_TARGET=''
START_KWIN_VERSION='' START_KWIN_TAG='' START_PF_VERSION=''
if [ "$mode" = update ]; then
  start_kind=live
  case $start_db in
    plasma-fusion-full-candidates | plasma-fusion-full-beta) start_kind=candidate ;;
  esac
  run_verify_meta START "$start_kind" "$start_db" "$start_server" "$from_set" 0 \
    "$PREFLIGHT_TMP/verified-start"
  if [ "$START_SET" -ge "$TARGET_SET" ]; then
    die_usage "starting set ($START_SET) must be strictly less than target set ($TARGET_SET)"
  fi
fi

stamp_arch_installer "$TARGET_DB=$server" "$PREFLIGHT_TMP/install.sh" \
  "$PREFLIGHT_TMP/00-stamp.log"
if [ "$mode" = update ]; then
  stamp_arch_installer "$START_DB=$start_server" "$PREFLIGHT_TMP/install-start.sh" \
    "$PREFLIGHT_TMP/00-stamp-start.log"
fi

rm -rf "$OUT" && mkdir -p "$OUT"
mv "$PREFLIGHT_TMP/verified" "$OUT/verified"
mv "$PREFLIGHT_TMP/install.sh" "$OUT/install.sh"
mv "$PREFLIGHT_TMP/00-stamp.log" "$OUT/00-stamp.log"
if [ "$mode" = update ]; then
  mv "$PREFLIGHT_TMP/verified-start" "$OUT/verified-start"
  mv "$PREFLIGHT_TMP/install-start.sh" "$OUT/install-start.sh"
  mv "$PREFLIGHT_TMP/00-stamp-start.log" "$OUT/00-stamp-start.log"
fi
rm -rf "$PREFLIGHT_TMP"
PREFLIGHT_TMP=''
trap - EXIT

# ---------- Shared VM session helpers and strict status-posting guard ----------

# shellcheck disable=SC2034 # consumed by full-common.sh
FAIL_OVERLAY_PREFIX=failed-arch-full-run
# shellcheck disable=SC2034 # consumed by full-common.sh
LANE_LABEL="Arch full profile"
# shellcheck disable=SC2034 # consumed by full-common.sh
CRASH_SUDO=1
# shellcheck source=tools/tests/release-vm/full-common.sh
. "$HERE/full-common.sh"

# Armed ONLY after full-lane-tool.py verify-installed confirms target set <R> is installed.
status_armed=0

on_cleanup_status() {
  local exit_status=$1 state out rc=0 t
  [ "$POST_STATUS" = 1 ] || return 0
  [ "${status_armed:-0}" = 1 ] || return 0
  if [ "${#STATUS_TARGET_LIST[@]}" -eq 0 ]; then
    log "FAIL: no verified status targets"
    return 1
  fi
  if [ "$exit_status" = 0 ]; then
    state=success
  else
    state=failure
  fi
  local -a args=(
    post-status
    --context full-profile/arch
    --state "$state"
    --description "set=$TARGET_SET"
  )
  if [ -n "$status_url" ]; then
    args+=(--target-url "$status_url")
  fi
  for t in "${STATUS_TARGET_LIST[@]}"; do
    args+=(--target "$t")
  done
  out=$(python3 "$HERE/full-lane-tool.py" "${args[@]}" 2>&1) || rc=$?
  [ -z "$out" ] || log "$out"
  return "$rc"
}

capture_snapshot() {
  local dir=$1 section=$2
  mkdir -p "$OUT/$dir"
  vm ssh "$name" "bash ~/full-arch-guest.sh snapshot $section" >"$OUT/$dir.tar" || {
    log "FAIL: could not capture guest snapshot ($dir)"
    exit 1
  }
  tar -xf "$OUT/$dir.tar" -C "$OUT/$dir" || {
    log "FAIL: could not unpack guest snapshot ($dir)"
    exit 1
  }
  rm -f "$OUT/$dir.tar"
}

check_policy_repo_order() {
  local rel=$1 section=$2 target=$3 exp_server=$4 err='' rc=0
  err=$(python3 -I - "$OUT/$rel" "$section" "$target" "$exp_server" <<'PY' 2>&1
import json
import sys

TARGET_REPOS = {
    "extra": ["core", "extra"],
    "testing": ["core-testing", "core", "extra-testing", "extra"],
    "kde-unstable": ["kde-unstable", "core-testing", "core", "extra-testing", "extra"],
}
GLOBAL_SIGLEVEL = [
    "PackageRequired",
    "PackageTrustedOnly",
    "DatabaseOptional",
    "DatabaseTrustedOnly",
]
path, section, target, exp_server = sys.argv[1:5]
pol = json.loads(open(path, encoding="utf-8").read())
want_list = [section, *TARGET_REPOS[target]]
if pol.get("error"):
    raise SystemExit(f"pacman-conf error: {pol['error']}")
if pol.get("repo_list") != want_list:
    raise SystemExit(f"repo_list {pol.get('repo_list')!r} != {want_list!r}")
servers = pol.get("server")
if not (isinstance(servers, list) and len(servers) == 1
        and servers[0].rstrip("/") == exp_server.rstrip("/")):
    raise SystemExit(f"server {servers!r} != [{exp_server!r}]")
if pol.get("section_siglevel") != []:
    raise SystemExit(f"section_siglevel {pol.get('section_siglevel')!r} != []")
if pol.get("global_siglevel") != GLOBAL_SIGLEVEL:
    raise SystemExit(f"global_siglevel {pol.get('global_siglevel')!r}")
PY
  ) || rc=$?
  if [ "$rc" = 0 ]; then
    log "  ok   guest pacman.conf order [$section] + $target"
  else
    log "  FAIL guest pacman.conf order ($rel): $err"
    bad=1
  fi
}

verify_installed_set() {
  local verified_json=$1 snap_dir=$2 plog=$3 bpkgs=$4 out_log=$5
  local vi_rc=0 line
  python3 "$HERE/full-lane-tool.py" verify-installed \
    --verified "$OUT/$verified_json" \
    --guest-dir "$OUT/$snap_dir" \
    --pacman-log "$OUT/$plog" \
    --before-pkgs "$OUT/$bpkgs" \
    >"$OUT/$out_log" 2>&1 || vi_rc=$?
  while IFS= read -r line; do
    log "$line"
  done <"$OUT/$out_log"
  if [ "$vi_rc" = 4 ]; then
    log "FAIL: installed %XDATA% set mismatch (exit 4); set was replaced mid-run"
    exit 1
  elif [ "$vi_rc" != 0 ]; then
    log "FAIL: installed-set verification failed (rc=$vi_rc)"
    exit 1
  fi
}

check_full_status_post_relogin() {
  local status_log=$1 kwin_ver=$2 kwin_tag=$3 others
  hasf "status: the full profile, pin and tag" "$status_log" \
    "profile: full (the maintained KWin fork, pinned at $kwin_ver, fork tag $kwin_tag)"
  has "status: thumbnail source lifecycle, version 1" "$status_log" \
    'thumbnail source lifecycle: version 1'
  has "status: offscreen opacity, version 1" "$status_log" \
    'offscreen opacity: version 1'
  has "status: transient tiling" "$status_log" \
    'transient tiling \(dynamic tiling\): yes'
  hasf "status: FULL_ARCH_WARNING" "$status_log" "$FULL_ARCH_WARNING"
  hasnot "status: no AUR rebuild hint" "$status_log" 'update or rebuild that package'
  others=$(grep -a '^  note:' "$OUT/$status_log" |
    grep -a -v -F -x "  note: $FULL_ARCH_WARNING" || true)
  want "status: no unexpected note lines" "$others" ""
  has "the login check switched nothing off" "$status_log" 'switched off: nothing'
}

install_aur_stock() {
  local aur_env='' rc=0
  # shellcheck disable=SC2034 # C and lane are consumed by lane-env.sh
  local C=${PF_REL:-$HOME/pf-rel}/channels lane=aur env=''
  # shellcheck source=tools/tests/release-vm/lane-env.sh
  . "$HERE/lane-env.sh"
  vm ssh "$name" 'rm -f ~/install.sh' || return 1
  if [ "$aur_channel" = public ]; then
    PF_PUBLIC=1 lane_installer || return 1
    aur_env=''
  else
    PF_PUBLIC='' lane_installer || return 1
    aur_env=$env
  fi
  vm ssh "$name" 'test -s ~/install.sh && mv ~/install.sh ~/install-stock.sh' || return 1
  if [ -n "$aur_env" ]; then
    insession "env $aur_env sh ~/install-stock.sh --yes" >"$OUT/05-stock-install.log" 2>&1 ||
      rc=$?
  else
    insession "sh ~/install-stock.sh --yes" >"$OUT/05-stock-install.log" 2>&1 || rc=$?
  fi
  log "  stock AUR install rc=$rc"
  [ "$rc" = 0 ] || { tail -n 30 "$OUT/05-stock-install.log"; return 1; }
}

# ---------- VM boot and clean stock base preparation ----------

log "start $name ($LANE_LABEL, $mode, set=$TARGET_SET, $TARGET_KIND/$TARGET_TARGET," \
  "pf=$TARGET_PF_VERSION)"
vm start "$name" run >/dev/null || { log "FAIL: the VM did not start"; exit 1; }
trap 'cleanup_vm $?' EXIT
vm wait "$name" >/dev/null || { log "FAIL: the VM did not come up"; exit 1; }

# Apply KDE bug 524392 workaround (kde-baloo.service) before copying files into ~.
wa_rc=0
vm ssh "$name" 'state=$(systemctl --user show -p LoadState --value kde-baloo.service) || exit 1
  case $state in
    not-found) echo "not needed (no kde-baloo.service)" ;;
    loaded) mkdir -p ~/.config/systemd/user/kde-baloo.service.d &&
      printf "[Service]\nEnvironment=QT_QPA_PLATFORM=offscreen\n" \
        >~/.config/systemd/user/kde-baloo.service.d/kde-bug-524392.conf &&
      systemctl --user daemon-reload && systemctl --user try-restart kde-baloo.service &&
      echo "applied (kde-baloo.service)" ;;
    *) echo "kde-baloo.service: LoadState=$state"; exit 1 ;;
  esac' >"$OUT/02-workarounds.log" 2>&1 || wa_rc=$?
log "test system: KDE bug 524392 workaround $(tail -n 1 "$OUT/02-workarounds.log")"
[ "$wa_rc" = 0 ] || {
  log "FAIL: the KDE bug 524392 workaround could not be applied (rc=$wa_rc)"
  exit 1
}

vm ssh "$name" 'mkdir -p ~/.config && printf "[AC][Display]\nDimDisplayWhenIdle=false\n'\
'TurnOffDisplayWhenIdle=false\n\n[AC][SuspendAndShutdown]\nAutoSuspendAction=0\n" '\
'>~/.config/powerdevilrc' || {
  log "FAIL: could not write powerdevilrc"
  exit 1
}

vm ssh "$name" 'cat >~/full-guest.sh' <"$HERE/full-guest.sh" || {
  log "FAIL: could not copy full-guest.sh into the VM"
  exit 1
}
vm ssh "$name" 'cat >~/full-arch-guest.sh' <"$HERE/full-arch-guest.sh" || {
  log "FAIL: could not copy full-arch-guest.sh into the VM"
  exit 1
}

wait_plasma
shot 01-stock
capture_snapshot 01-snap "$TARGET_DB"
vm ssh "$name" 'grep -E "^(PRETTY_NAME|ID)=" /etc/os-release; '\
'pacman -Q plasma-workspace kwin 2>/dev/null || true; '\
'grep -h LookAndFeelPackage ~/.config/kdeglobals 2>/dev/null || true' \
  >"$OUT/01-system.txt" 2>&1 || true
log "system: $(tr '\n' ' ' <"$OUT/01-system.txt")"

want "kwin provider at start" "$(cat "$OUT/01-snap/provider.txt")" kwin
STOCK_KWIN=$(awk '$1 == "kwin" { print $2; exit }' "$OUT/01-snap/packages.txt")
[ -n "$STOCK_KWIN" ] || {
  log "  FAIL stock kwin package missing in 01-snap/packages.txt"
  bad=1
}
[ -z "$STOCK_KWIN" ] || log "  ok   stock kwin at start: $STOCK_KWIN"
hasnot "no plasma-fusion packages at start" 01-snap/packages.txt '^plasma-fusion'
want "no full-profile at start" "$(cat "$OUT/01-snap/full-profile.txt")" ""
want "no restore record at start" "$(cat "$OUT/01-snap/restore-record.txt")" ""
phase "the VM's base is not a stock system without Plasma Fusion"

# ---------- Mode-specific setup & Arch repository timing ----------

case $mode in
  fresh | live-check)
    vm ssh "$name" "bash ~/full-arch-guest.sh configure-repos $TARGET_GUEST_TARGET" || {
      log "FAIL: could not configure Arch repositories for $TARGET_GUEST_TARGET"
      exit 1
    }
    ;;
  switch)
    log "stock profile: AUR ($aur_channel)"
    vm ssh "$name" 'bash ~/full-arch-guest.sh configure-repos extra' || {
      log "FAIL: could not configure [extra] for stock AUR install"
      exit 1
    }
    install_aur_stock || { log "FAIL: stock AUR install"; exit 1; }
    relogin
    shot 06-stock-profile
    status 06-stock-status.log
    has "status: stock profile" 06-stock-status.log 'profile: stock \(the distribution.s KWin\)'
    has "stock login check switched nothing off" 06-stock-status.log 'switched off: nothing'
    capture_snapshot 06-snap "$TARGET_DB"
    want "stock kwin provider preserved" "$(cat "$OUT/06-snap/provider.txt")" kwin
    want "stock kwin version untouched" \
      "$(awk '$1 == "kwin" { print $2; exit }' "$OUT/06-snap/packages.txt")" "$STOCK_KWIN"
    has "plasma-fusion installed from AUR" 06-snap/packages.txt '^plasma-fusion '
    hasnot "plasma-fusion-full absent on stock" 06-snap/packages.txt '^plasma-fusion-full '
    want "no full-profile on stock" "$(cat "$OUT/06-snap/full-profile.txt")" ""
    want "no restore record on stock" "$(cat "$OUT/06-snap/restore-record.txt")" ""
    hasf "AUR rebuild hook present" 06-snap/rebuild-files.txt \
      '/usr/share/libalpm/hooks/plasma-fusion-rebuild.hook'
    hasf "AUR rebuild script present" 06-snap/rebuild-files.txt \
      '/usr/share/libalpm/scripts/plasma-fusion-rebuild'
    crashes "on the stock profile"
    phase "the stock profile before the switch"

    vm ssh "$name" 'sudo install -d -m 0700 /var/lib/plasma-fusion' || {
      log "FAIL: could not set /var/lib/plasma-fusion to 0700"
      exit 1
    }
    log "restore record directory set to root-only 0700"
    vm ssh "$name" "bash ~/full-arch-guest.sh configure-repos $TARGET_GUEST_TARGET" || {
      log "FAIL: could not configure Arch repositories for $TARGET_GUEST_TARGET"
      exit 1
    }
    ;;
  update)
    log "starting full profile: set=$START_SET ($START_KIND/$START_TARGET," \
      "pf=$START_PF_VERSION) from [$START_DB]"
    vm ssh "$name" "bash ~/full-arch-guest.sh configure-repos $START_GUEST_TARGET" || {
      log "FAIL: could not configure Arch repositories for starting set ($START_GUEST_TARGET)"
      exit 1
    }
    vm ssh "$name" 'cat >~/install-start.sh' <"$OUT/install-start.sh" || {
      log "FAIL: could not copy starting installer into the VM"
      exit 1
    }
    start_log_off=$(vm ssh "$name" 'bash ~/full-arch-guest.sh pacman-log-lines') || {
      log "FAIL: could not read starting pacman.log line offset"
      exit 1
    }
    vm ssh "$name" 'pacman -Q' >"$OUT/05-before-pkgs.txt" || {
      log "FAIL: could not read packages before starting install"
      exit 1
    }
    start_rc=0
    insession 'sh ~/install-start.sh --full --yes' >"$OUT/05-start-install.log" 2>&1 ||
      start_rc=$?
    log "  starting --full rc=$start_rc"
    [ "$start_rc" = 0 ] || {
      log "FAIL: starting full-profile install"
      tail -n 30 "$OUT/05-start-install.log"
      exit 1
    }
    vm ssh "$name" "bash ~/full-arch-guest.sh pacman-log-since $start_log_off" \
      >"$OUT/06-pacman.log" || {
      log "FAIL: could not read starting install pacman.log slice"
      exit 1
    }
    capture_snapshot 06-snap "$START_DB"
    check_policy_repo_order 06-snap/policy.json "$START_DB" "$START_GUEST_TARGET" "$start_server"
    phase "starting repository configuration"
    verify_installed_set verified-start/verified.json 06-snap 06-pacman.log 05-before-pkgs.txt \
      06-verify-installed.log

    relogin
    shot 06-start-full
    status 06-start-status.log
    check_full_status_post_relogin 06-start-status.log "$START_KWIN_VERSION" "$START_KWIN_TAG"
    crashes "on the starting full profile"
    phase "the starting full profile"

    log "switching repo [$START_DB] -> [$TARGET_DB] ($TARGET_GUEST_TARGET)"
    vm ssh "$name" \
      "bash ~/full-arch-guest.sh switch-repo $START_DB $TARGET_DB $server $TARGET_GUEST_TARGET" || {
      log "FAIL: switch-repo to [$TARGET_DB] failed"
      exit 1
    }
    capture_snapshot 07-snap "$TARGET_DB"
    same "switch-repo changed no packages" 07-snap/packages.txt 06-snap/packages.txt
    same "switch-repo changed no restore record" \
      07-snap/restore-record.txt 06-snap/restore-record.txt
    same "switch-repo changed no full-profile" 07-snap/full-profile.txt 06-snap/full-profile.txt
    same "switch-repo changed no %XDATA%" 07-snap/xdata.json 06-snap/xdata.json
    check_policy_repo_order 07-snap/policy.json "$TARGET_DB" "$TARGET_GUEST_TARGET" "$server"
    phase "the switch to $TARGET_DB"
    ;;
esac

# ---------- Target set install & verification (status_armed=0 through Step 3) ----------

vm ssh "$name" 'cat >~/install.sh' <"$OUT/install.sh" || {
  log "FAIL: could not copy target installer into the VM"
  exit 1
}
log "installer: $(grep -m 1 '^PF_FULL_ARCH_REPO=' "$OUT/install.sh")"

vm ssh "$name" 'pacman -Q' >"$OUT/10-before-pkgs.txt" || {
  log "FAIL: could not capture package list before dry run"
  exit 1
}
vm ssh "$name" 'cat /etc/pacman.conf' >"$OUT/10-before-pacman.conf" || {
  log "FAIL: could not read pacman.conf before dry run"
  exit 1
}

# Step 1: Dry run (status_armed=0)
if [ "$mode" != update ]; then
  log "installer: --full --dry-run"
  dr_rc=0
  insession 'sh ~/install.sh --full --dry-run' >"$OUT/10-dry-run.log" 2>&1 || dr_rc=$?
  log "  rc=$dr_rc $(grep -c . "$OUT/10-dry-run.log") lines"
  [ "$dr_rc" = 0 ] || { log "FAIL: dry run"; exit 1; }
  has "the plan records the stock KWin" 10-dry-run.log 'full-restore\.txt'
  hasf "the plan names the target section" 10-dry-run.log "[$TARGET_DB]"
  hasf "the plan names the target server" 10-dry-run.log "Server = $server"
  hasf "the plan runs pacman -Syu --noconfirm plasma-fusion-full" 10-dry-run.log \
    'pacman -Syu --noconfirm plasma-fusion-full'
  hasf "the plan prints FULL_ARCH_WARNING" 10-dry-run.log "$FULL_ARCH_WARNING"
  vm ssh "$name" 'sudo -n test ! -e /var/lib/plasma-fusion/full-restore.txt' || {
    log "  FAIL dry run created restore record"
    bad=1
  }
else
  log "installer: update --dry-run"
  dr_rc=0
  insession 'sh ~/install.sh update --dry-run' >"$OUT/10-dry-run.log" 2>&1 || dr_rc=$?
  log "  rc=$dr_rc $(grep -c . "$OUT/10-dry-run.log") lines"
  [ "$dr_rc" = 0 ] || { log "FAIL: update dry run"; exit 1; }
  hasf "the plan names sudo pacman -Syu" 10-dry-run.log 'sudo pacman -Syu'
  hasf "the plan prints FULL_ARCH_WARNING" 10-dry-run.log "$FULL_ARCH_WARNING"
  hasf "the plan names plasma-fusion update" 10-dry-run.log 'plasma-fusion update'
fi

vm ssh "$name" 'pacman -Q' >"$OUT/10-after-dry-pkgs.txt" || {
  log "FAIL: could not capture package list after dry run"
  exit 1
}
vm ssh "$name" 'cat /etc/pacman.conf' >"$OUT/10-after-dry-pacman.conf" || {
  log "FAIL: could not read pacman.conf after dry run"
  exit 1
}
same "dry run changed no packages" 10-after-dry-pkgs.txt 10-before-pkgs.txt
same "dry run changed no pacman.conf" 10-after-dry-pacman.conf 10-before-pacman.conf
phase "the dry run"

# Step 2: Target install / pty-update (status_armed=0)
target_log_off=$(vm ssh "$name" 'bash ~/full-arch-guest.sh pacman-log-lines') || {
  log "FAIL: could not read pacman.log line offset"
  exit 1
}
vm ssh "$name" 'pacman -Q' >"$OUT/11-before-pkgs.txt" || {
  log "FAIL: could not capture pre-install package list"
  exit 1
}

inst_rc=0
if [ "$mode" != update ]; then
  log "installer: --full --yes"
  insession 'sh ~/install.sh --full --yes' >"$OUT/11-install.log" 2>&1 || inst_rc=$?
else
  log "installer: pty-update ~/install.sh"
  insession 'bash ~/full-arch-guest.sh pty-update ~/install.sh' >"$OUT/11-install.log" 2>&1 ||
    inst_rc=$?
fi
log "  rc=$inst_rc"
[ "$inst_rc" = 0 ] || {
  log "FAIL: target install/update failed (rc=$inst_rc)"
  tail -n 30 "$OUT/11-install.log"
  exit 1
}
hasf "install output prints FULL_ARCH_WARNING" 11-install.log "$FULL_ARCH_WARNING"
phase "the target package transaction"

# Step 3: Cryptographic installed-set verification (ONLY gate setting status_armed=1)
vm ssh "$name" "bash ~/full-arch-guest.sh pacman-log-since $target_log_off" \
  >"$OUT/12-pacman.log" || {
  log "FAIL: could not read target pacman.log slice"
  exit 1
}
capture_snapshot 12-snap "$TARGET_DB"
check_policy_repo_order 12-snap/policy.json "$TARGET_DB" "$TARGET_GUEST_TARGET" "$server"
phase "guest repository configuration"

verify_installed_set verified/verified.json 12-snap 12-pacman.log 11-before-pkgs.txt \
  12-verify-installed.log

# Verification passed for set <R>; arm commit-status posting now.
status_armed=1
log "verified installed set=$TARGET_SET (status posting armed=$POST_STATUS)"

hasline "restore record marks system=arch" 12-snap/restore-record.txt 'system=arch'
hasline "restore record keeps stock kwin" 12-snap/restore-record.txt "kwin=$STOCK_KWIN"
hasline "restore record marks complete=1" 12-snap/restore-record.txt 'complete=1'
if [ "$mode" = switch ]; then
  rec_access=$(vm ssh "$name" \
    'cat /var/lib/plasma-fusion/full-restore.txt >/dev/null 2>&1 && echo readable || echo hidden')
  want "restore record is hidden from user" "$rec_access" hidden
fi

vm ssh "$name" 'cat /etc/pacman.conf' >"$OUT/12-pacman.conf" || {
  log "FAIL: could not save /etc/pacman.conf"
  exit 1
}

status 13-status-before-login.log
expected_profile="profile: full (the maintained KWin fork,"
expected_profile="$expected_profile pinned at $TARGET_KWIN_VERSION, fork tag $TARGET_KWIN_TAG)"
hasf "status before login: full profile, pin and tag" 13-status-before-login.log \
  "$expected_profile"
hasf "status before login: FULL_ARCH_WARNING" 13-status-before-login.log "$FULL_ARCH_WARNING"
if [ "$mode" != update ]; then
  hasf "status before login: session runs prior KWin" 13-status-before-login.log \
    'log out and in (the session still runs the KWin from before the profile)'
fi
shot 13-after-setup
phase "the full profile's packages"

# Step 4: Relogin, status, and login check (status_armed=1)
relogin
shot 20-full-desktop
status 21-status.log
check_full_status_post_relogin 21-status.log "$TARGET_KWIN_VERSION" "$TARGET_KWIN_TAG"
vm ssh "$name" 'grep -h LookAndFeelPackage ~/.config/kdeglobals' >"$OUT/21-theme.txt" 2>&1 || true
has "the session is Plasma Fusion's" 21-theme.txt 'org\.plasmafusion\.'
phase "status on the full profile"

# Step 5: Gated features on the fork (status_armed=1)
log "the gated features on the fork"
kwinlog 22-kwin.log
hasnot "navigation: the effect is not idle" 22-kwin.log \
  'plasmafusion-navigation: .*the effect stays idle'
has "navigation: the effect follows the gesture lock (on)" 22-kwin.log \
  'plasmafusion-navigation: gesture lock on'
has "navigation: the effect follows the gesture lock (off)" 22-kwin.log \
  'plasmafusion-navigation: gesture lock off'
switcher 23-full
tiler 24-full
has "the tiler: a session on the fork" 24-full-tiler.log 'tiling: on \('
has "the tiler: and its end" 24-full-tiler.log 'tiling: off'
guest close
guest kwinlog >"$OUT/25-kwin.log" 2>&1 || {
  log "FAIL: the journal of the session's KWin could not be read (25-kwin.log)"
  exit 1
}
hasnot "no script error in KWin's journal" 25-kwin.log 'TypeError|ReferenceError|SyntaxError'
vm ssh "$name" 'tail -n 5 ~/.local/state/plasma-fusion/gate.log' >"$OUT/26-gate.log" 2>&1 || true
phase "the full profile's session"

# Step 6: Update check on current set (fresh, switch, live-check; status_armed=1)
if [ "$mode" != update ]; then
  log "installer: update --dry-run (already current)"
  udr_rc=0
  insession 'sh ~/install.sh update --dry-run' >"$OUT/27-update-dry-run.log" 2>&1 || udr_rc=$?
  want "update --dry-run exits 0" "$udr_rc" 0
  hasf "update dry-run names sudo pacman -Syu" 27-update-dry-run.log 'sudo pacman -Syu'
  hasf "update dry-run prints FULL_ARCH_WARNING" 27-update-dry-run.log "$FULL_ARCH_WARNING"
  hasf "update dry-run names plasma-fusion update" 27-update-dry-run.log 'plasma-fusion update'
  vm ssh "$name" 'pacman -Q' >"$OUT/27-pkgs.txt" || {
    log "FAIL: could not read packages after update --dry-run"
    exit 1
  }
  same "update --dry-run changed no packages" 27-pkgs.txt 12-snap/packages.txt

  log "installer: update --yes (already current)"
  up_rc=0
  insession 'sh ~/install.sh update --yes' >"$OUT/28-update-run.log" 2>&1 || up_rc=$?
  want "update --yes on current set exits 0" "$up_rc" 0
  hasf "update --yes prints there is nothing to do" 28-update-run.log 'there is nothing to do'
  hasf "update --yes prints FULL_ARCH_WARNING" 28-update-run.log "$FULL_ARCH_WARNING"
  hasf "update --yes finished plasma-fusion update" 28-update-run.log \
    'Done. Log out and back in once.'
  vm ssh "$name" 'pacman -Q' >"$OUT/28-pkgs.txt" || {
    log "FAIL: could not read packages after update --yes"
    exit 1
  }
  same "update --yes on current set changed no packages" 28-pkgs.txt 12-snap/packages.txt
  phase "the update check"
fi

# Step 7: C2 SEAM — Stage 1 restore/uninstall exit-3 refusal checks.
# Plan C stage 2 replaces this block with --full-restore, relogin, stock-KWin fallback checks,
# and uninstall verification once the clean stock Arch seven-package build ships.
log "Stage 1 C2 seam: checking --full-restore and uninstall exit-3 refusals"
fr_rc=0
insession 'sh ~/install.sh --full-restore --yes' >"$OUT/30-full-restore-refusal.log" 2>&1 ||
  fr_rc=$?
want "--full-restore --yes exits 3 (Stage 1 refusal)" "$fr_rc" 3
hasf "--full-restore refusal prints Nothing was changed" 30-full-restore-refusal.log \
  'Nothing was changed.'
capture_snapshot 30-snap "$TARGET_DB"
vm ssh "$name" 'cat /etc/pacman.conf' >"$OUT/30-pacman.conf" || {
  log "FAIL: could not read /etc/pacman.conf after --full-restore refusal"
  exit 1
}
same "packages unchanged after --full-restore refusal" 30-snap/packages.txt 12-snap/packages.txt
same "kwin provider unchanged after --full-restore refusal" \
  30-snap/provider.txt 12-snap/provider.txt
same "full-profile unchanged after --full-restore refusal" \
  30-snap/full-profile.txt 12-snap/full-profile.txt
same "pacman.conf unchanged after --full-restore refusal" 30-pacman.conf 12-pacman.conf
same "restore record unchanged after --full-restore refusal" \
  30-snap/restore-record.txt 12-snap/restore-record.txt

un_rc=0
insession 'sh ~/install.sh uninstall --yes' >"$OUT/31-uninstall-refusal.log" 2>&1 || un_rc=$?
want "uninstall --yes exits 3 (Stage 1 refusal)" "$un_rc" 3
hasf "uninstall refusal prints Nothing was changed" 31-uninstall-refusal.log \
  'Nothing was changed.'
capture_snapshot 31-snap "$TARGET_DB"
vm ssh "$name" 'cat /etc/pacman.conf' >"$OUT/31-pacman.conf" || {
  log "FAIL: could not read /etc/pacman.conf after uninstall refusal"
  exit 1
}
same "packages unchanged after uninstall refusal" 31-snap/packages.txt 12-snap/packages.txt
same "kwin provider unchanged after uninstall refusal" 31-snap/provider.txt 12-snap/provider.txt
same "full-profile unchanged after uninstall refusal" \
  31-snap/full-profile.txt 12-snap/full-profile.txt
same "pacman.conf unchanged after uninstall refusal" 31-pacman.conf 12-pacman.conf
same "restore record unchanged after uninstall refusal" \
  31-snap/restore-record.txt 12-snap/restore-record.txt
phase "the Stage 1 restore and uninstall refusals"

# Step 8: Crash gate (status_armed=1)
crashes "on the full profile"
phase "the final crash gate"
