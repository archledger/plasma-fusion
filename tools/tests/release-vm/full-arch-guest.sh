#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Arch guest helper for fulltest-arch.sh, copied into the VM alongside full-guest.sh.
#
#   full-arch-guest.sh configure-repos TARGET [CONF]
#   full-arch-guest.sh switch-repo OLD_SECTION NEW_SECTION NEW_SERVER TARGET [CONF]
#   full-arch-guest.sh snapshot SECTION [DB_ROOT]
#   full-arch-guest.sh pacman-log-lines [LOG]
#   full-arch-guest.sh pacman-log-since N [LOG]
#   full-arch-guest.sh pty-update SCRIPT
#   full-arch-guest.sh stop-plasma
#   full-arch-guest.sh start-plasma
set -euo pipefail
export LC_ALL=C

SNAPSHOT_TMP=''
cleanup_tmp() {
  if [ -n "$SNAPSHOT_TMP" ]; then
    rm -rf -- "$SNAPSHOT_TMP"
  fi
}
trap cleanup_tmp EXIT

die_usage() {
  echo "full-arch-guest.sh: $*" >&2
  exit 2
}

fail() {
  echo "full-arch-guest.sh: $*" >&2
  exit 1
}

is_valid_section() {
  local name=$1
  [[ $name != options && $name =~ ^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$ ]]
}

is_valid_target() {
  case $1 in
    extra | testing | kde-unstable) return 0 ;;
    *) return 1 ;;
  esac
}

is_valid_server_url() {
  local url=$1
  [ -n "$url" ] || return 1
  if [[ $url =~ [[:space:]#] ]] || [[ $url == *$'\n'* ]] || [[ $url == *$'\r'* ]]; then
    return 1
  fi
  case $url in
    https://* | http://* | file://*) return 0 ;;
    *) return 1 ;;
  esac
}

# Atomically rewrite CONF with [options] blocks and header comments preserved.
run_conf_python() {
  local conf=$1
  shift
  local conf_dir parent_dir
  conf_dir=$(dirname -- "$conf")
  parent_dir=$(dirname -- "$conf_dir")
  local -a runner=(python3 -I -)
  if [ "$(id -u)" -ne 0 ] &&
    ! { [ -e "$conf" ] && [ -w "$conf" ] && [ -w "$conf_dir" ]; } &&
    ! { [ ! -e "$conf" ] && [ -d "$conf_dir" ] && [ -r "$conf_dir" ] && [ -x "$conf_dir" ]; } &&
    ! { [ ! -e "$conf" ] && [ ! -e "$conf_dir" ] && [ -d "$parent_dir" ] &&
      [ -x "$parent_dir" ]; }; then
    runner=(sudo -n python3 -I -)
  fi
  "${runner[@]}" "$@" <<'PY'
import os
from pathlib import Path
import re
import stat
import sys
import tempfile
import urllib.parse

TARGET_REPOS = {
    "extra": ("core", "extra"),
    "testing": ("core-testing", "core", "extra-testing", "extra"),
    "kde-unstable": ("kde-unstable", "core-testing", "core", "extra-testing", "extra"),
}
NAME_RE = re.compile(r"^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$")
SEC_RE = re.compile(rb"^[ \t]*\[([^\]]+)\][ \t]*$")
MIRROR_RE = re.compile(rb"^[ \t]*(Include|Server)[ \t]*=[ \t]*\S")


def fail(msg: str) -> None:
    sys.stderr.write(f"full-arch-guest.sh: {msg}\n")
    raise SystemExit(2)


def validate_section(name: str, label: str, target_repos: tuple[str, ...]) -> None:
    if not NAME_RE.fullmatch(name) or name == "options":
        fail(f"invalid {label} section name: {name!r}")
    if label == "new" and name in target_repos:
        fail(f"new section {name!r} conflicts with target Arch repository")


def validate_server(server: str) -> None:
    if not server or any(ord(c) < 32 or ord(c) == 127 or c.isspace() for c in server):
        fail(f"invalid server URL (whitespace or control characters): {server!r}")
    if "#" in server:
        fail(f"invalid server URL (comment character): {server!r}")
    try:
        parsed = urllib.parse.urlsplit(server)
        hostname = parsed.hostname
    except ValueError as exc:
        fail(f"invalid server URL: {server!r} ({exc})")
    if parsed.scheme in ("https", "http"):
        if not parsed.netloc or not hostname:
            fail(f"invalid server URL: {server!r}")
    elif parsed.scheme == "file":
        if parsed.netloc not in ("", "localhost") or not parsed.path:
            fail(f"invalid file:// server URL: {server!r}")
    else:
        fail(f"unsupported server URL scheme: {server!r}")


mode = sys.argv[1]
if mode == "configure":
    target, conf = sys.argv[2], sys.argv[3]
    old_sec = new_sec = new_srv = ""
elif mode == "switch":
    old_sec, new_sec, new_srv, target, conf = sys.argv[2:7]
else:
    fail(f"unknown rewrite mode {mode!r}")

target_repos = TARGET_REPOS.get(target)
if target_repos is None:
    fail(f"unknown target {target!r} (expected extra, testing, or kde-unstable)")

if mode == "switch":
    validate_section(old_sec, "old", target_repos)
    validate_section(new_sec, "new", target_repos)
    validate_server(new_srv)

raw_path = Path(conf)
try:
    path = raw_path.resolve(strict=True)
except OSError as exc:
    fail(f"cannot access {conf}: {exc}")
if not path.is_file():
    fail(f"{conf} is not a regular file")
original = path.stat()
raw = path.read_bytes()
lines = raw.split(b"\n")
if raw.endswith(b"\n"):
    lines.pop()

sec = b""
options_lines: list[bytes] = []
core_mirrors: list[bytes] = []
found_core = False
first_repo: bytes | None = None

for line in lines:
    m = SEC_RE.match(line)
    if m:
        sec = m.group(1)
        if sec == b"core":
            found_core = True
        if sec != b"options" and first_repo is None:
            first_repo = sec
    if sec in (b"", b"options"):
        options_lines.append(line)
    elif sec == b"core" and MIRROR_RE.match(line):
        core_mirrors.append(line)

while options_lines and options_lines[-1] == b"":
    options_lines.pop()

if not found_core:
    fail(f"{conf} has no [core] section to take mirrors from")
if not core_mirrors:
    fail(f"{conf} [core] section has no Include or Server line")

if mode == "switch" and first_repo != old_sec.encode("ascii"):
    got = first_repo.decode("utf-8", errors="replace") if first_repo else "none"
    fail(f"{conf}: expected [{old_sec}] as first repository section, found {got}")

blocks: list[bytes] = []
if options_lines:
    blocks.append(b"\n".join(options_lines))
if mode == "switch":
    blocks.append(f"[{new_sec}]\nServer = {new_srv}".encode("utf-8"))
mirror_body = b"\n".join(core_mirrors)
for repo in target_repos:
    blocks.append(f"[{repo}]\n".encode("ascii") + mirror_body)
new_bytes = b"\n\n".join(blocks) + b"\n"

with tempfile.TemporaryDirectory(dir=path.parent) as tmpdir:
    tmp_file = Path(tmpdir) / path.name
    tmp_file.write_bytes(new_bytes)
    if os.geteuid() == 0:
        os.chown(tmp_file, original.st_uid, original.st_gid)
    tmp_file.chmod(stat.S_IMODE(original.st_mode))
    tmp_file.replace(path)
PY
}

cmd_configure_repos() {
  [ $# -ge 1 ] && [ $# -le 2 ] ||
    die_usage "usage: full-arch-guest.sh configure-repos TARGET [CONF]"
  local target=$1 conf=${2:-/etc/pacman.conf}
  is_valid_target "$target" ||
    die_usage "unknown target '$target' (expected extra, testing, or kde-unstable)"
  run_conf_python "$conf" configure "$target" "$conf"
}

cmd_switch_repo() {
  [ $# -ge 4 ] && [ $# -le 5 ] ||
    die_usage "usage: full-arch-guest.sh switch-repo OLD NEW SERVER TARGET [CONF]"
  local old_sec=$1 new_sec=$2 new_srv=$3 target=$4 conf=${5:-/etc/pacman.conf}
  is_valid_section "$old_sec" || die_usage "invalid old section name: $old_sec"
  is_valid_section "$new_sec" || die_usage "invalid new section name: $new_sec"
  is_valid_server_url "$new_srv" || die_usage "invalid server URL: $new_srv"
  is_valid_target "$target" ||
    die_usage "unknown target '$target' (expected extra, testing, or kde-unstable)"
  run_conf_python "$conf" switch "$old_sec" "$new_sec" "$new_srv" "$target" "$conf"
}

cmd_snapshot() {
  [ $# -ge 1 ] && [ $# -le 2 ] ||
    die_usage "usage: full-arch-guest.sh snapshot SECTION [DB_ROOT]"
  local section=$1
  is_valid_section "$section" || die_usage "invalid section name: $section"
  local guest_root=${PF_GUEST_ROOT:-}
  guest_root=${guest_root%/}
  local db_root=${2:-${guest_root}/var/lib/pacman}
  [ -d "$db_root/local" ] || fail "local pacman database not found: $db_root/local"

  SNAPSHOT_TMP=$(mktemp -d)
  local work=$SNAPSHOT_TMP
  local -a set_names=(
    kwin-fusion
    plasma-fusion
    plasma-fusion-decoration
    plasma-fusion-settings
    plasma-fusion-navigation
    plasma-fusion-quicklook
    plasma-fusion-copytext
    plasma-fusion-style
    plasma-fusion-launcherentry
    plasma-fusion-full
  )

  pacman -Qq kwin 2>/dev/null >"$work/provider.txt" || true
  find "$db_root/local" -maxdepth 1 -type d -name 'kwin-[0-9]*' >"$work/local-kwin.txt" ||
    fail "failed to scan local pacman database: $db_root/local"
  pacman -Q 2>/dev/null >"$work/packages.txt" || true
  pacman -Qq 2>/dev/null >"$work/pkg-names.txt" || true
  grep -E '^qt6-' "$work/packages.txt" >"$work/qt-versions.txt" || true

  local libalpm=$guest_root/usr/share/libalpm
  local hook=$libalpm/hooks/plasma-fusion-rebuild.hook
  local script=$libalpm/scripts/plasma-fusion-rebuild
  local found_libalpm=''
  if [ -d "$libalpm" ]; then
    found_libalpm=$(find "$libalpm" \( -path "$hook" -o -path "$script" \)) ||
      fail "failed to scan libalpm directory: $libalpm"
    if [ -n "$found_libalpm" ]; then
      while IFS= read -r p; do
        [ -n "$p" ] || continue
        if [ -n "$guest_root" ]; then
          printf '%s\n' "${p#"$guest_root"}"
        else
          printf '%s\n' "$p"
        fi
      done <<<"$found_libalpm"
    fi
  fi >"$work/rebuild-files.txt"

  local fp=$guest_root/usr/share/plasma-fusion/full-profile
  if [ -r "$fp" ] && [ -f "$fp" ]; then
    cat -- "$fp" >"$work/full-profile.txt"
  else
    : >"$work/full-profile.txt"
  fi

  local rec=$guest_root/var/lib/plasma-fusion/full-restore.txt
  local rec_dir rec_parent
  rec_dir=$(dirname -- "$rec")
  rec_parent=$(dirname -- "$rec_dir")
  if [ -r "$rec" ] && [ -f "$rec" ]; then
    cat -- "$rec" >"$work/restore-record.txt"
  elif { [ -d "$rec_dir" ] && [ -x "$rec_dir" ] && [ ! -e "$rec" ]; } ||
    { [ ! -e "$rec_dir" ] && [ -d "$rec_parent" ] && [ -x "$rec_parent" ]; }; then
    : >"$work/restore-record.txt"
  elif { sudo -n cat "$rec" 2>/dev/null; } >"$work/restore-record.txt.tmp"; then
    mv -- "$work/restore-record.txt.tmp" "$work/restore-record.txt"
  else
    rm -f -- "$work/restore-record.txt.tmp"
    : >"$work/restore-record.txt"
  fi

  local gate=$guest_root/usr/share/plasma-fusion/tools/device/gate/plasma-fusion-gate.sh
  if [ -r "$gate" ] && [ -f "$gate" ]; then
    cat -- "$gate" >"$work/gate.sh"
  else
    : >"$work/gate.sh"
  fi

  pacman -Qi "${set_names[@]}" 2>/dev/null >"$work/qi-packages.txt" || true
  pacman -Sgq plasma 2>/dev/null >"$work/plasma-group.txt" || true

  local -a group=()
  if [ -s "$work/plasma-group.txt" ]; then
    mapfile -t group < <(
      grep -E '^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$' "$work/plasma-group.txt" || true
    )
  fi
  if [ "${#group[@]}" -gt 0 ]; then
    pacman -Si "${group[@]}" 2>/dev/null >"$work/si-group.txt" || true
  else
    : >"$work/si-group.txt"
  fi

  python3 -I - \
    "$section" "$db_root" "$work/packages.txt" "$work/xdata.json" "$work/policy.json" <<'PY'
import json
import os
from pathlib import Path
import subprocess
import sys

SET_NAMES = (
    "kwin-fusion",
    "plasma-fusion",
    "plasma-fusion-decoration",
    "plasma-fusion-settings",
    "plasma-fusion-navigation",
    "plasma-fusion-quicklook",
    "plasma-fusion-copytext",
    "plasma-fusion-style",
    "plasma-fusion-launcherentry",
    "plasma-fusion-full",
)


def parse_xdata(desc_path: Path) -> list[str] | None:
    try:
        text = desc_path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None
    in_xdata = False
    found = False
    values: list[str] = []
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line:
            if in_xdata:
                break
            continue
        if line.startswith("%") and line.endswith("%"):
            if in_xdata:
                break
            if line == "%XDATA%":
                in_xdata = True
                found = True
            continue
        if in_xdata:
            values.append(line)
    return values if found else None


section, db_root, packages_txt, xdata_out, policy_out = sys.argv[1:6]

pkg_versions: dict[str, str] = {}
pkgs_path = Path(packages_txt)
if pkgs_path.is_file():
    for raw_line in pkgs_path.read_text(encoding="utf-8", errors="replace").splitlines():
        parts = raw_line.strip().split()
        if len(parts) == 2:
            pkg_versions[parts[0]] = parts[1]

local_dir = Path(db_root) / "local"
xdata: dict[str, list[str] | None] = {}
for pkg_name in SET_NAMES:
    ver = pkg_versions.get(pkg_name)
    if not ver or "/" in ver or ".." in ver:
        xdata[pkg_name] = None
        continue
    xdata[pkg_name] = parse_xdata(local_dir / f"{pkg_name}-{ver}" / "desc")
Path(xdata_out).write_text(json.dumps(xdata, indent=2) + "\n", encoding="utf-8")

conf_env = os.environ.get("PF_PACMAN_CONF", "")
conf_args = ["--config", conf_env] if conf_env else []
queries = (
    ("repo_list", [*conf_args, "--repo-list"]),
    ("server", [*conf_args, f"--repo={section}", "Server"]),
    ("section_siglevel", [*conf_args, f"--repo={section}", "SigLevel"]),
    ("global_siglevel", [*conf_args, "SigLevel"]),
)
policy: dict[str, object] = {}
errors: list[str] = []
for key, qargs in queries:
    try:
        res = subprocess.run(
            ["pacman-conf", *qargs],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=15,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        policy[key] = []
        errors.append(f"pacman-conf {' '.join(qargs)}: {exc}")
        continue
    policy[key] = [ln.strip() for ln in res.stdout.splitlines() if ln.strip()]
    if res.returncode != 0:
        detail = res.stderr.strip() or f"exit {res.returncode}"
        errors.append(f"pacman-conf {' '.join(qargs)}: {detail}")
if errors:
    policy["error"] = "; ".join(errors)
Path(policy_out).write_text(json.dumps(policy, indent=2) + "\n", encoding="utf-8")
PY

  local -a out_files=(
    provider.txt
    local-kwin.txt
    packages.txt
    pkg-names.txt
    xdata.json
    rebuild-files.txt
    full-profile.txt
    restore-record.txt
    policy.json
    qi-packages.txt
    qt-versions.txt
    plasma-group.txt
    si-group.txt
    gate.sh
  )
  tar -cf - -C "$work" "${out_files[@]}"
}

log_definitely_absent() {
  local log=$1
  local log_dir log_parent
  log_dir=$(dirname -- "$log")
  log_parent=$(dirname -- "$log_dir")
  { [ -d "$log_dir" ] && [ -x "$log_dir" ] && [ ! -e "$log" ]; } ||
    { [ ! -e "$log_dir" ] && [ -d "$log_parent" ] && [ -x "$log_parent" ]; }
}

cmd_pacman_log_lines() {
  [ $# -le 1 ] || die_usage "usage: full-arch-guest.sh pacman-log-lines [LOG]"
  local log=${1:-/var/log/pacman.log}
  [ ! -d "$log" ] || die_usage "not a file: $log"
  if [ -r "$log" ]; then
    awk 'END { print NR }' "$log"
  elif log_definitely_absent "$log"; then
    echo 0
  else
    sudo -n awk 'END { print NR }' "$log"
  fi
}

cmd_pacman_log_since() {
  [ $# -ge 1 ] && [ $# -le 2 ] ||
    die_usage "usage: full-arch-guest.sh pacman-log-since N [LOG]"
  local n=$1 log=${2:-/var/log/pacman.log}
  [[ $n =~ ^[0-9]+$ ]] || die_usage "line count must be a non-negative integer: $n"
  [ ! -d "$log" ] || die_usage "not a file: $log"
  if [ -r "$log" ]; then
    awk -v n="$n" 'NR > n' "$log"
  elif log_definitely_absent "$log"; then
    return 0
  else
    sudo -n awk -v n="$n" 'NR > n' "$log"
  fi
}

cmd_pty_update() {
  [ $# -eq 1 ] || die_usage "usage: full-arch-guest.sh pty-update SCRIPT"
  local script=$1
  [ -f "$script" ] && [ -r "$script" ] || die_usage "missing or unreadable script: $script"
  python3 -I - "$script" <<'PY'
import errno
import fcntl
import math
import os
import pty
import re
import select
import signal
import subprocess
import sys
import termios
import time

script_path = sys.argv[1]
raw_timeout = os.environ.get("PF_PTY_TIMEOUT", "600")
try:
    timeout = float(raw_timeout)
except ValueError:
    sys.stderr.write(f"full-arch-guest.sh: invalid PF_PTY_TIMEOUT: {raw_timeout!r}\n")
    raise SystemExit(2)
if not (math.isfinite(timeout) and timeout > 0):
    sys.stderr.write(
        f"full-arch-guest.sh: PF_PTY_TIMEOUT must be finite and > 0: {raw_timeout!r}\n"
    )
    raise SystemExit(2)

ANSI_RE = re.compile(
    rb"\x1b(?:"
    rb"\[[0-9;?]*[ -/]*[@-~]"
    rb"|\][^\x07\x1b]*(?:\x07|\x1b\\)"
    rb"|[()][AB012]"
    rb"|[@-Z\\-_]"
    rb")"
)
PROCEED_RE = re.compile(r"^:: Proceed with installation\? \[Y/n\][ \t]*$")
REPLACE_RE = re.compile(r"^:: Replace [^\r\n]+\? \[Y/n\][ \t]*$")
WARNING_PREFIX_RE = re.compile(r"^(?:\[plasma-fusion\]\s+|note:\s+)?If pacman -Syu asks\b")
YN_ABORT_RE = re.compile(r"\[y/N\][ \t]*$")
OTHER_YN_RE = re.compile(r"\[Y/n\][ \t]*$")


def write_all(fd: int, data: bytes) -> None:
    view = memoryview(data)
    while view:
        written = os.write(fd, view)
        view = view[written:]


def inspect_line(raw_line: bytes) -> str | None:
    text = ANSI_RE.sub(b"", raw_line).decode("utf-8", errors="replace")
    stripped = text.lstrip()
    if WARNING_PREFIX_RE.match(stripped):
        return None
    if PROCEED_RE.match(stripped) or REPLACE_RE.match(stripped):
        return "yes"
    if (
        YN_ABORT_RE.search(stripped)
        or "Remove plasma-fusion-full" in stripped
        or OTHER_YN_RE.search(stripped)
    ):
        return "abort"
    return None


def stop_child(proc: subprocess.Popen) -> None:
    if proc.poll() is not None:
        return
    for sig, wait_sec in ((signal.SIGTERM, 0.5), (signal.SIGKILL, 1.0)):
        try:
            os.killpg(proc.pid, sig)
        except ProcessLookupError:
            return
        except PermissionError:
            try:
                proc.send_signal(sig)
            except (ProcessLookupError, PermissionError):
                return
        try:
            proc.wait(timeout=wait_sec)
            return
        except subprocess.TimeoutExpired:
            pass


master_fd, slave_fd = pty.openpty()


def setup_slave() -> None:
    os.close(master_fd)
    os.setsid()
    fcntl.ioctl(slave_fd, termios.TIOCSCTTY, 0)


proc = subprocess.Popen(
    ["sh", script_path, "update", "--yes"],
    stdin=slave_fd,
    stdout=slave_fd,
    stderr=slave_fd,
    close_fds=True,
    preexec_fn=setup_slave,
)
os.close(slave_fd)
os.set_blocking(master_fd, False)

pending = bytearray()
aborted = False
timed_out = False
deadline = time.monotonic() + timeout
abort_deadline: float | None = None

try:
    while True:
        now = time.monotonic()
        if abort_deadline is not None:
            if now >= abort_deadline:
                break
            wait_for = min(0.05, abort_deadline - now)
        else:
            if now >= deadline:
                timed_out = True
                break
            wait_for = min(0.2, deadline - now)

        if proc.poll() is not None:
            wait_for = min(wait_for, 0.05)

        ready, _, _ = select.select([master_fd], [], [], max(0.0, wait_for))
        if ready:
            try:
                chunk = os.read(master_fd, 4096)
            except BlockingIOError:
                chunk = b""
            except OSError as exc:
                if exc.errno == errno.EIO:
                    break
                raise
            if not chunk:
                break
            sys.stdout.buffer.write(chunk)
            sys.stdout.buffer.flush()

            if not aborted:
                pending.extend(chunk)
                parts = re.split(rb"[\r\n]", bytes(pending))
                for seg in parts[:-1]:
                    action = inspect_line(seg)
                    if action == "abort":
                        aborted = True
                        break
                    if action == "yes":
                        try:
                            write_all(master_fd, b"Y\n")
                        except OSError:
                            pass
                if aborted:
                    pending.clear()
                    try:
                        write_all(master_fd, b"n\n")
                    except OSError:
                        pass
                    abort_deadline = min(deadline, time.monotonic() + 2.0)
                else:
                    pending = bytearray(parts[-1])
                    action = inspect_line(bytes(pending))
                    if action == "yes":
                        pending.clear()
                        try:
                            write_all(master_fd, b"Y\n")
                        except OSError:
                            pass
                    elif action == "abort":
                        aborted = True
                        pending.clear()
                        try:
                            write_all(master_fd, b"n\n")
                        except OSError:
                            pass
                        abort_deadline = min(deadline, time.monotonic() + 2.0)
        elif proc.poll() is not None:
            break
finally:
    try:
        os.close(master_fd)
    except OSError:
        pass

if timed_out or aborted:
    stop_child(proc)
    if timed_out:
        sys.stderr.write(f"full-arch-guest.sh: pty-update timed out after {timeout}s\n")
    raise SystemExit(1)

try:
    raise SystemExit(proc.wait(timeout=max(0.1, deadline - time.monotonic())))
except subprocess.TimeoutExpired:
    stop_child(proc)
    sys.stderr.write(f"full-arch-guest.sh: pty-update timed out after {timeout}s\n")
    raise SystemExit(1)
PY
}

run_root() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  else
    sudo -n "$@"
  fi
}

plasma_processes_running() {
  local proc rc
  for proc in kwin_wayland kwin_x11 plasmashell; do
    rc=0
    pgrep -x "$proc" >/dev/null 2>&1 || rc=$?
    case $rc in
      0) return 0 ;;
      1) ;;
      *) fail "pgrep -x $proc failed (exit $rc)" ;;
    esac
  done
  return 1
}

cmd_stop_plasma() {
  [ $# -eq 0 ] || die_usage "usage: full-arch-guest.sh stop-plasma"
  command -v pgrep >/dev/null 2>&1 || fail "pgrep is required to wait for Plasma exit"

  # Stop getty@tty1 before terminating the session so autologin cannot respawn Plasma mid-stop.
  run_root systemctl stop getty@tty1.service >/dev/null

  local sids sid tty st name users='' u unit tries=0
  sids=$(loginctl list-sessions --no-legend 2>/dev/null | awk 'NF { print $1 }') || sids=''
  while IFS= read -r sid; do
    [ -n "$sid" ] || continue
    tty=$(loginctl show-session "$sid" -p TTY --value 2>/dev/null || true)
    [ "$tty" = tty1 ] || continue
    st=$(loginctl show-session "$sid" -p State --value 2>/dev/null || true)
    [ "$st" != closing ] || continue
    name=$(loginctl show-session "$sid" -p Name --value 2>/dev/null || true)
    [ -z "$name" ] || users="$users$name"$'\n'
    run_root loginctl terminate-session "$sid" >/dev/null 2>&1 || true
  done <<<"$sids"

  if command -v ps >/dev/null 2>&1; then
    users="$users$({ ps -eo user:64=,comm= 2>/dev/null || ps -eo user=,comm= 2>/dev/null || true; } |
      awk '$2 == "kwin_wayland" || $2 == "kwin_x11" || $2 == "plasmashell" { print $1 }' || true)"$'\n'
  fi

  # Plasma 6 runs kwin_wayland and plasmashell under user@<uid>.service, which outlives
  # session-N.scope whenever the same user holds an SSH/TTY session. Stop each unit individually
  # because systemctl rejects a batch stop if any listed unit (e.g. plasma-kwin_x11) is not loaded.
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    for unit in graphical-session.target plasma-workspace.target plasma-workspace-wayland.target \
      plasma-workspace-x11.target plasma-core.target plasma-kwin_wayland.service \
      plasma-kwin_x11.service plasma-plasmashell.service; do
      run_root systemctl --machine="${u}@.host" --user stop "$unit" >/dev/null 2>&1 || true
    done
  done < <(printf '%s' "$users" | awk 'NF && !seen[$0]++')

  while plasma_processes_running; do
    if [ "$tries" -ge 60 ]; then
      fail "Plasma did not exit within 30 s"
    fi
    sleep 0.5
    tries=$((tries + 1))
  done
}

cmd_start_plasma() {
  [ $# -eq 0 ] || die_usage "usage: full-arch-guest.sh start-plasma"
  run_root systemctl start getty@tty1.service >/dev/null
}

cmd=${1:-}
if [ -z "$cmd" ]; then
  die_usage "usage: full-arch-guest.sh <configure-repos|switch-repo|snapshot|" \
    "pacman-log-lines|pacman-log-since|pty-update|stop-plasma|start-plasma> ..."
fi
shift
case $cmd in
  configure-repos) cmd_configure_repos "$@" ;;
  switch-repo) cmd_switch_repo "$@" ;;
  snapshot) cmd_snapshot "$@" ;;
  pacman-log-lines) cmd_pacman_log_lines "$@" ;;
  pacman-log-since) cmd_pacman_log_since "$@" ;;
  pty-update) cmd_pty_update "$@" ;;
  stop-plasma) cmd_stop_plasma "$@" ;;
  start-plasma) cmd_start_plasma "$@" ;;
  *) die_usage "unknown subcommand: $cmd" ;;
esac
