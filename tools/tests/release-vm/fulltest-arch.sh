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
#   --aur-channel public|local  Stock AUR source in fresh/switch mode (default: public)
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

if [ "$aur_channel_given" = 1 ] && [ "$mode" != fresh ] && [ "$mode" != switch ]; then
  die_usage "--aur-channel is valid in fresh and switch modes only"
fi
case $aur_channel in
  public | local) ;;
  *) die_usage "--aur-channel must be public or local: '$aur_channel'" ;;
esac

ARCH_KEY_FPR=$(sed -n 's/^[[:space:]]*Arch repository key: `\([A-F0-9]\{40\}\)`.*/\1/p' \
  "$ROOT/docs/RELEASING.md" | head -n 1)
[[ $ARCH_KEY_FPR =~ ^[A-F0-9]{40}$ ]] ||
  die_usage "could not read Arch repository key fingerprint from $ROOT/docs/RELEASING.md"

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
  [ "$prefix" != START ] || args+=(--allow-legacy)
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
  local repo_spec=$1 out_path=$2 log_path=$3 stamp_root=${4:-$ROOT} rc=0
  "$stamp_root/packaging/stamp-installer.sh" \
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
  # The current installer correctly rejects a full set without launcherentry. Bootstrap an
  # older set with its own template; run only this checkout's stamping tools on the host.
  start_root=$ROOT
  start_commit=$(python3 -I - "$PREFLIGHT_TMP/verified-start/verified.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as fh:
    manifest = json.load(fh)["manifest"]
if "launcherentry" not in manifest["records"]:
    print(manifest["sources"]["plasma_fusion"]["commit"])
PY
  ) || die_usage "could not read the verified starting set"
  if [ -n "$start_commit" ]; then
    history=(env GIT_NO_LAZY_FETCH=1 git -C "$ROOT")
    [[ $start_commit =~ ^[0-9a-f]{40}$ ]] &&
      "${history[@]}" merge-base --is-ancestor "$start_commit" HEAD ||
      die_usage "legacy installer source must be in this checkout's history: $start_commit"
    # Only candidate metadata has a signed binding to the source commit.
    if [ "$start_kind" = live ]; then
      start_tag="refs/tags/v${START_PF_VERSION%-*}"
      tagged=$("${history[@]}" rev-parse --verify "$start_tag^{commit}") &&
        [ "$tagged" = "$start_commit" ] ||
        die_usage "legacy installer source does not match local release tag $start_tag"
    fi
    start_root=$PREFLIGHT_TMP/start
    mkdir -p "$start_root/scripts" "$start_root/packaging/fedora"
    cp "$ROOT"/packaging/{stamp-installer,version}.sh "$start_root/packaging/"
    for path in VERSION scripts/install.sh packaging/tested-plasma.txt packaging/fedora/plasma-fusion.spec; do
      "${history[@]}" show "$start_commit:$path" >"$start_root/$path" ||
        die_usage "could not read $path at $start_commit"
    done
    [ "$(cat "$start_root/VERSION")-$START_SET" = "$START_PF_VERSION" ] ||
      die_usage "legacy installer version does not match $START_PF_VERSION"
  fi
  stamp_arch_installer "$START_DB=$start_server" "$PREFLIGHT_TMP/install-start.sh" \
    "$PREFLIGHT_TMP/00-stamp-start.log" "$start_root"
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

ssh_arch_guest() {
  local subcmd=$1 arg qcmd
  shift
  printf -v qcmd 'bash ~/full-arch-guest.sh %q' "$subcmd"
  for arg in "$@"; do
    printf -v qcmd '%s %q' "$qcmd" "$arg"
  done
  vm ssh "$name" "$qcmd"
}

capture_snapshot() {
  local dir=$1 section=$2
  mkdir -p "$OUT/$dir"
  ssh_arch_guest snapshot "$section" >"$OUT/$dir.tar" || {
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
  shift 5
  local vi_rc=0 line
  python3 "$HERE/full-lane-tool.py" verify-installed \
    --verified "$OUT/$verified_json" \
    --guest-dir "$OUT/$snap_dir" \
    --pacman-log "$OUT/$plog" \
    --before-pkgs "$OUT/$bpkgs" \
    "$@" \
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

arch_upstream_of() {
  local v=${1#*:}
  v=${v%-*}
  if [[ $v =~ ^([0-9]+(\.[0-9]+)*)\.pf[0-9]+$ ]]; then
    v=${BASH_REMATCH[1]}
  fi
  printf '%s\n' "$v"
}

stage_local_aur_restore() {
  local aur_cmd
  aur_cmd='rm -rf ~/aur && mkdir -p ~/aur && cd ~/aur && '
  aur_cmd+='curl -fsS -O http://10.0.2.2:8088/arch/PKGBUILD && '
  aur_cmd+='t=$(curl -fsS http://10.0.2.2:8088/arch/ | '
  aur_cmd+='grep -o "plasma-fusion-[0-9][0-9.A-Za-z_~+-]*\.tar\.gz" | head -n 1) && '
  aur_cmd+='[ -n "$t" ] && curl -fsS -O "http://10.0.2.2:8088/arch/$t" && '
  aur_cmd+='sed -i -e "s|^source=.*|source=(\"$t\")|" -e "/^validpgpkeys=/d" PKGBUILD'
  vm ssh "$name" "$aur_cmd" &&
    vm ssh "$name" 'cat >~/install-dev.sh' <"$ROOT/scripts/install.sh"
}

check_policy_section_removed() {
  local rel=$1 section=$2 target=$3 err='' rc=0
  err=$(python3 -I - "$OUT/$rel" "$section" "$target" <<'PY' 2>&1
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
path, section, target = sys.argv[1:4]
pol = json.loads(open(path, encoding="utf-8").read())
want_list = TARGET_REPOS[target]
if pol.get("repo_list") != want_list:
    raise SystemExit(f"repo_list {pol.get('repo_list')!r} != {want_list!r}")
if section in pol.get("repo_list", []):
    raise SystemExit(f"section [{section}] still in repo_list")
if pol.get("server") != []:
    raise SystemExit(f"server {pol.get('server')!r} != []")
if pol.get("global_siglevel") != GLOBAL_SIGLEVEL:
    raise SystemExit(f"global_siglevel {pol.get('global_siglevel')!r}")
err_text = pol.get("error") or ""
if (
    "pacman-conf --repo-list" in err_text
    or "pacman-conf SigLevel:" in err_text
    or "timed out" in err_text
):
    raise SystemExit(f"unexpected pacman-conf error: {err_text}")
PY
  ) || rc=$?
  if [ "$rc" = 0 ]; then
    log "  ok   guest pacman.conf removed [$section] ($target)"
  else
    log "  FAIL guest pacman.conf section removal ($rel): $err"
    bad=1
  fi
}

check_stock_seven_packages() {
  local snap_dir=$1 err='' rc=0
  err=$(python3 -I - "$OUT/$snap_dir/packages.txt" "$OUT/$snap_dir/xdata.json" <<'PY' 2>&1
import json
import sys

SEVEN = (
    "plasma-fusion",
    "plasma-fusion-decoration",
    "plasma-fusion-settings",
    "plasma-fusion-navigation",
    "plasma-fusion-quicklook",
    "plasma-fusion-copytext",
    "plasma-fusion-style",
    "plasma-fusion-launcherentry",
)
pkgs_path, xdata_path = sys.argv[1:3]
versions = {}
for raw in open(pkgs_path, encoding="utf-8"):
    parts = raw.strip().split()
    if len(parts) == 2:
        versions[parts[0]] = parts[1]
xdata = json.loads(open(xdata_path, encoding="utf-8").read())

missing = [name for name in SEVEN if name not in versions]
if missing:
    raise SystemExit(f"missing stock seven package(s): {', '.join(missing)}")

for name in SEVEN:
    ver = versions[name]
    pkgrel = ver.rsplit("-", 1)[-1] if "-" in ver else ""
    rel_parts = pkgrel.split(".")
    if (
        not pkgrel
        or not all(p.isdigit() for p in rel_parts)
        or int(rel_parts[0]) < 1
        or int(rel_parts[0]) > 99
    ):
        raise SystemExit(f"{name} version {ver!r} has non-stock pkgrel (expected 1..99)")
    entries = xdata.get(name) or []
    if any(isinstance(item, str) and item.startswith("set=") for item in entries):
        raise SystemExit(f"{name} still has set= in %XDATA%: {entries!r}")
PY
  ) || rc=$?
  if [ "$rc" = 0 ]; then
    log "  ok   all 8 plasma-fusion packages are stock (pkgrel <= 99, no set= %XDATA%)"
  else
    log "  FAIL stock seven packages ($snap_dir): $err"
    bad=1
  fi
}

repo_key_state() {
  vm ssh "$name" "sudo -n true >/dev/null 2>&1 || exit 1; \
    gpgdir=\$(pacman-conf GPGDir 2>/dev/null) || exit 1; \
    gpgdir=\$(printf '%s\n' \"\$gpgdir\" | head -n 1); \
    gpgdir=\${gpgdir:-/etc/pacman.d/gnupg}; \
    sudo -n sh -c 'test -d \"\$1\" || exit 1; \
      rc=0; gpg --homedir \"\$1\" --no-permission-warning --no-auto-check-trustdb \
        --batch --list-keys \"\$2\" >/dev/null 2>&1 || rc=\$?; \
      case \$rc in 0) echo present ;; 2) echo absent ;; *) exit \$rc ;; esac' \
      sh \"\$gpgdir\" '$ARCH_KEY_FPR'"
}

check_repo_key_absent() {
  local when=$1 key_state
  key_state=$(repo_key_state) || {
    log "FAIL: could not inspect pacman keyring ($when)"
    exit 1
  }
  want "repository signing key removed $when" "$key_state" absent
}

extract_switched_block() {
  awk '
    /^  switched off:/ { show = 1 }
    /^  (queued notification|last runs):/ { show = 0 }
    show
  ' "$1"
}

check_restored_status_common() {
  local status_log=$1 allow_update_note=${2:-0} others
  has "status after restore: stock profile" "$status_log" \
    'profile: stock \(the distribution.s KWin\)'
  has "status after restore: none of the fork's capabilities" "$status_log" \
    "capabilities: none of the fork's \(every feature uses its stock fallback\)"
  hasnot "status after restore: no FULL_ARCH_WARNING" "$status_log" \
    'Remove plasma-fusion-full\?'
  hasnot "status after restore: no rebuild hint" "$status_log" \
    'update or rebuild that package'
  if [ "$allow_update_note" = 1 ]; then
    others=$(grep -a '^  note:' "$OUT/$status_log" |
      grep -a -v -F -x \
        "  note: run 'plasma-fusion update' to apply this version's settings" || true)
  else
    others=$(grep -a '^  note:' "$OUT/$status_log" || true)
  fi
  want "status after restore: no note lines" "$others" ""
}

verify_stock_cleanup() {
  local snap=$1 conf_rel=$2 when=$3 rec_present
  want "kwin provider $when" "$(cat "$OUT/$snap/provider.txt")" kwin
  has "stock kwin installed $when" "$snap/pkg-names.txt" '^kwin$'
  hasnot "kwin-fusion removed $when" "$snap/pkg-names.txt" '^kwin-fusion$'
  want "full-profile file removed $when" "$(cat "$OUT/$snap/full-profile.txt")" ""
  want "no restore record in snapshot $when" "$(cat "$OUT/$snap/restore-record.txt")" ""
  rec_present=$(vm ssh "$name" \
    'sudo -n true >/dev/null 2>&1 || exit 1; \
    sudo -n sh -c "if test -e /var/lib/plasma-fusion/full-restore.txt; then echo present; else echo absent; fi"') || {
    log "FAIL: could not inspect /var/lib/plasma-fusion/full-restore.txt"
    exit 1
  }
  want "restore record absent $when" "$rec_present" absent
  vm ssh "$name" 'cat /etc/pacman.conf' >"$OUT/$conf_rel" || {
    log "FAIL: could not read /etc/pacman.conf $when"
    exit 1
  }
  check_policy_section_removed "$snap/policy.json" "$TARGET_DB" "$TARGET_GUEST_TARGET"
  hasnot "[$TARGET_DB] section removed from /etc/pacman.conf $when" \
    "$conf_rel" "^[[:space:]]*\\[$TARGET_DB\\][[:space:]]*$"
  check_repo_key_absent "$when"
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
start_theme=$(vm ssh "$name" \
  'kreadconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage') || {
  log "FAIL: could not read starting LookAndFeelPackage"
  exit 1
}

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
    ssh_arch_guest configure-repos "$TARGET_GUEST_TARGET" || {
      log "FAIL: could not configure Arch repositories for $TARGET_GUEST_TARGET"
      exit 1
    }
    ;;
  switch)
    log "stock profile: AUR ($aur_channel)"
    ssh_arch_guest configure-repos extra || {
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
    ssh_arch_guest configure-repos "$TARGET_GUEST_TARGET" || {
      log "FAIL: could not configure Arch repositories for $TARGET_GUEST_TARGET"
      exit 1
    }
    ;;
  update)
    log "starting full profile: set=$START_SET ($START_KIND/$START_TARGET," \
      "pf=$START_PF_VERSION) from [$START_DB]"
    ssh_arch_guest configure-repos "$START_GUEST_TARGET" || {
      log "FAIL: could not configure Arch repositories for starting set ($START_GUEST_TARGET)"
      exit 1
    }
    vm ssh "$name" 'cat >~/install-start.sh' <"$OUT/install-start.sh" || {
      log "FAIL: could not copy starting installer into the VM"
      exit 1
    }
    start_log_off=$(ssh_arch_guest pacman-log-lines) || {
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
    ssh_arch_guest pacman-log-since "$start_log_off" >"$OUT/06-pacman.log" || {
      log "FAIL: could not read starting install pacman.log slice"
      exit 1
    }
    capture_snapshot 06-snap "$START_DB"
    check_policy_repo_order 06-snap/policy.json "$START_DB" "$START_GUEST_TARGET" "$start_server"
    phase "starting repository configuration"
    verify_installed_set verified-start/verified.json 06-snap 06-pacman.log 05-before-pkgs.txt \
      06-verify-installed.log --allow-legacy

    relogin
    shot 06-start-full
    status 06-start-status.log
    check_full_status_post_relogin 06-start-status.log "$START_KWIN_VERSION" "$START_KWIN_TAG"
    crashes "on the starting full profile"
    phase "the starting full profile"

    log "switching repo [$START_DB] -> [$TARGET_DB] ($TARGET_GUEST_TARGET)"
    ssh_arch_guest switch-repo "$START_DB" "$TARGET_DB" "$server" "$TARGET_GUEST_TARGET" || {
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
target_log_off=$(ssh_arch_guest pacman-log-lines) || {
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
ssh_arch_guest pacman-log-since "$target_log_off" >"$OUT/12-pacman.log" || {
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
crashes "on the full profile"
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

# Step 7: Full restore (fresh) and package-only uninstall (all modes), keeping status_armed=1.
if [ "$mode" = fresh ]; then
  key_before_dry=$(repo_key_state) || {
    log "FAIL: could not inspect pacman keyring before --full-restore dry run"
    exit 1
  }
  want "repository signing key present before --full-restore dry run" "$key_before_dry" present
  log "installer: --full-restore --dry-run"
  fr_dr_rc=0
  insession 'sh ~/install.sh --full-restore --dry-run' >"$OUT/30-restore-dry-run.log" 2>&1 ||
    fr_dr_rc=$?
  log "  rc=$fr_dr_rc $(grep -c . "$OUT/30-restore-dry-run.log") lines"
  [ "$fr_dr_rc" = 0 ] || {
    log "FAIL: --full-restore dry run (rc=$fr_dr_rc)"
    tail -n 30 "$OUT/30-restore-dry-run.log"
    exit 1
  }
  hasf "the --full-restore plan names pf-arch-restore --mode restore" 30-restore-dry-run.log \
    "pf-arch-restore --mode restore"
  hasf "the --full-restore plan excludes [$TARGET_DB]" 30-restore-dry-run.log "[$TARGET_DB]"
  hasf "the --full-restore dry run prints nothing was changed" 30-restore-dry-run.log \
    "nothing was changed"
  capture_snapshot 30-dry-snap "$TARGET_DB"
  vm ssh "$name" 'cat /etc/pacman.conf' >"$OUT/30-dry-pacman.conf" || {
    log "FAIL: could not read /etc/pacman.conf after --full-restore dry run"
    exit 1
  }
  key_after_dry=$(repo_key_state) || {
    log "FAIL: could not inspect pacman keyring after --full-restore dry run"
    exit 1
  }
  same "packages unchanged after --full-restore dry run" \
    30-dry-snap/packages.txt 12-snap/packages.txt
  same "kwin provider unchanged after --full-restore dry run" \
    30-dry-snap/provider.txt 12-snap/provider.txt
  same "pacman.conf unchanged after --full-restore dry run" 30-dry-pacman.conf 12-pacman.conf
  same "restore record unchanged after --full-restore dry run" \
    30-dry-snap/restore-record.txt 12-snap/restore-record.txt
  want "repository signing key unchanged after --full-restore dry run" \
    "$key_after_dry" "$key_before_dry"
  phase "the --full-restore dry run"

  log "guest: stop Plasma before --full-restore"
  ssh_arch_guest stop-plasma || { log "FAIL: could not stop Plasma before --full-restore"; exit 1; }

  fr_rc=0
  if [ "$aur_channel" = local ]; then
    log "installer: staging local AUR source for --full-restore --yes"
    stage_local_aur_restore || { log "FAIL: could not stage local AUR restore source"; exit 1; }
    pf_ver=$(tr -d '[:space:]' <"$ROOT/VERSION")
    dev_cmd="env PLASMA_FUSION_DEV=1 PLASMA_FUSION_DEV_VERSION=$pf_ver "
    dev_cmd+='PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur sh ~/install-dev.sh --full-restore --yes'
    log "installer: unstamped install-dev.sh --full-restore --yes (pf=$pf_ver)"
    vm ssh "$name" "$dev_cmd" >"$OUT/31-restore.log" 2>&1 || fr_rc=$?
  else
    log "installer: --full-restore --yes"
    vm ssh "$name" 'sh ~/install.sh --full-restore --yes' >"$OUT/31-restore.log" 2>&1 ||
      fr_rc=$?
  fi
  log "  --full-restore rc=$fr_rc"
  [ "$fr_rc" = 0 ] || {
    log "FAIL: --full-restore failed (rc=$fr_rc)"
    tail -n 30 "$OUT/31-restore.log"
    exit 1
  }

  capture_snapshot 32-snap "$TARGET_DB"
  hasnot "plasma-fusion-full removed after --full-restore" \
    32-snap/pkg-names.txt '^plasma-fusion-full$'
  check_stock_seven_packages 32-snap
  hasf "AUR rebuild hook restored" 32-snap/rebuild-files.txt \
    '/usr/share/libalpm/hooks/plasma-fusion-rebuild.hook'
  hasf "AUR rebuild script restored" 32-snap/rebuild-files.txt \
    '/usr/share/libalpm/scripts/plasma-fusion-rebuild'
  restored_kwin=$(awk '$1 == "kwin" { print $2; exit }' "$OUT/32-snap/packages.txt")
  restored_up=$(arch_upstream_of "$restored_kwin")
  fork_up=$(arch_upstream_of "$TARGET_KWIN_VERSION")
  vm ssh "$name" 'cat /usr/share/plasma-fusion/built-against/navigation 2>/dev/null || true' \
    >"$OUT/32-nav-built.txt" || {
    log "FAIL: could not read built-against/navigation after --full-restore"
    exit 1
  }
  hasline "built-against/navigation matches restored stock kwin ($restored_up)" \
    32-nav-built.txt "kwin=$restored_up"
  verify_stock_cleanup 32-snap 32-pacman.conf "after --full-restore"
  phase "the stock KWin packages after --full-restore"

  log "guest: start Plasma after --full-restore"
  ssh_arch_guest start-plasma || {
    log "FAIL: could not start Plasma after --full-restore"
    exit 1
  }
  wait_plasma
  shot 40-restored-desktop || {
    log "FAIL: could not capture restored desktop screenshot"
    exit 1
  }
  status 41-status.log
  restored_pf=$(awk '$1 == "plasma-fusion" { print $2; exit }' "$OUT/32-snap/packages.txt")
  restored_pf_up=$(arch_upstream_of "$restored_pf")
  setup_ver=$(vm ssh "$name" \
    'f=${XDG_STATE_HOME:-$HOME/.local/state}/plasma-fusion/setup-version
     [ -r "$f" ] && cat "$f"') || {
    log "FAIL: could not read guest setup-version after --full-restore"
    exit 1
  }
  setup_ver=${setup_ver%%$'\n'*}
  allow_update_note=0
  if [ -n "$restored_pf_up" ] && [ "$setup_ver" != "$restored_pf_up" ]; then
    allow_update_note=1
  fi
  check_restored_status_common 41-status.log "$allow_update_note"
  switched=$(extract_switched_block "$OUT/41-status.log") || {
    log "FAIL: could not read the login check's status (41-status.log)"
    exit 1
  }
  if [ "$fork_up" != "$restored_up" ]; then
    if grep -a -q '^  switched off:$' <<<"$switched" &&
      grep -a -q $'^    navigation\t.*\tkey\tkwinrc\tPlugins\tplasmafusion_navigationEnabled\t=true\t=false\t' \
        <<<"$switched"; then
      log "  ok   safe mode active before plasma-fusion update"
    else
      log "  FAIL safe mode active before plasma-fusion update ('$switched')"
      bad=1
    fi
    navigation=$(guest navigation) || {
      log "FAIL: could not check navigation after the restore"
      exit 1
    }
    want "navigation after the restore" "$navigation" "enabled=false loaded=false"
    phase "safe mode on stock KWin before plasma-fusion update"
  else
    want "the login check switched nothing off" "$switched" "  switched off: nothing"
  fi
  if [ "$fork_up" != "$restored_up" ] || [ "$allow_update_note" = 1 ]; then
    log "installer: plasma-fusion update after restore (kwin $fork_up -> $restored_up," \
      "setup $setup_ver -> $restored_pf_up)"
    insession 'plasma-fusion update' >"$OUT/41-user-update.log" 2>&1 || {
      log "FAIL: plasma-fusion update failed after --full-restore"
      tail -n 30 "$OUT/41-user-update.log"
      exit 1
    }
    relogin
    shot 41-restored-updated || {
      log "FAIL: could not capture updated restored desktop screenshot"
      exit 1
    }
    status 41-status-updated.log
    check_restored_status_common 41-status-updated.log 0
    switched=$(extract_switched_block "$OUT/41-status-updated.log") || {
      log "FAIL: could not read the login check's status (41-status-updated.log)"
      exit 1
    }
    want "the login check switched nothing off" "$switched" "  switched off: nothing"
  fi
  vm ssh "$name" 'grep -h LookAndFeelPackage ~/.config/kdeglobals 2>/dev/null || true' \
    >"$OUT/41-theme.txt" || {
    log "FAIL: could not read theme config after --full-restore"
    exit 1
  }
  has "the session is still Plasma Fusion's" 41-theme.txt 'org\.plasmafusion\.'
  phase "status after the restore"

  log "the features' fallbacks on stock KWin"
  kwinlog 42-kwin.log
  idle_msg='plasmafusion-navigation: compositor lacks offscreen opacity capability version 1;'
  idle_msg="$idle_msg the effect stays idle"
  has "navigation: the effect stays idle and says why" 42-kwin.log "$idle_msg"
  hasnot "navigation: nothing follows the gesture lock" 42-kwin.log \
    'plasmafusion-navigation: gesture lock'
  switcher 43-stock
  tiler 44-stock
  refusal='tiling: the native facade is not available; the tiler needs the fork'
  has "the tiler: refused, it needs the fork" 44-stock-tiler.log "$refusal"
  hasnot "the tiler: no session on stock KWin" 44-stock-tiler.log 'tiling: on \('
  guest close
  guest kwinlog >"$OUT/45-kwin.log" 2>&1 || {
    log "FAIL: the journal of the session's KWin could not be read (45-kwin.log)"
    exit 1
  }
  has "the session's KWin journal records idle navigation" 45-kwin.log "$idle_msg"
  hasnot "no script error in KWin's journal" 45-kwin.log 'TypeError|ReferenceError|SyntaxError'
  crashes "after the restore"
  phase "Plasma Fusion on stock KWin after the restore"
fi

log "user settings: plasma-fusion restore"
insession 'plasma-fusion restore' >"$OUT/50-user-restore.log" 2>&1 || {
  log "FAIL: plasma-fusion restore failed"
  tail -n 30 "$OUT/50-user-restore.log"
  exit 1
}

log "guest: stop Plasma before uninstall --package-only --yes"
ssh_arch_guest stop-plasma || {
  log "FAIL: could not stop Plasma before uninstall"
  exit 1
}

log "installer: uninstall --package-only --yes"
un_rc=0
vm ssh "$name" 'sh ~/install.sh uninstall --package-only --yes' >"$OUT/51-uninstall.log" 2>&1 ||
  un_rc=$?
log "  uninstall rc=$un_rc"
[ "$un_rc" = 0 ] || {
  log "FAIL: uninstall --package-only --yes failed (rc=$un_rc)"
  tail -n 30 "$OUT/51-uninstall.log"
  exit 1
}

capture_snapshot 52-snap "$TARGET_DB"
hasnot "no plasma-fusion packages after uninstall" 52-snap/pkg-names.txt '^plasma-fusion'
verify_stock_cleanup 52-snap 52-pacman.conf "after uninstall"

log "guest: start Plasma after uninstall"
ssh_arch_guest start-plasma || {
  log "FAIL: could not start Plasma after uninstall"
  exit 1
}
wait_plasma
shot 53-after-uninstall || {
  log "FAIL: could not capture post-uninstall screenshot"
  exit 1
}
final_theme=$(vm ssh "$name" \
  'kreadconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage') || {
  log "FAIL: could not read LookAndFeelPackage after uninstall"
  exit 1
}
printf 'LookAndFeelPackage=%s\n' "$final_theme" >"$OUT/53-theme.txt"
hasnot "no Plasma Fusion theme left after uninstall" 53-theme.txt 'org\.plasmafusion\.'
want "the previous desktop is back" "$final_theme" "$start_theme"
crashes "after the uninstall"
phase "the uninstall"
