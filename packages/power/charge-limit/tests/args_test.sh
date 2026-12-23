#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Charge-limit helper and suspend-resume hook test suite:
#   - argument and subcommand validation (exit 64) before the root check (exit 77)
#   - PATH pinning against poisoned caller PATH entries
#   - refusal of PF_CHARGE_LIMIT_ROOT when run as root
#   - set (50..99 atomic persistence, 100 clears conf, no-battery exit 2 without persisting)
#   - clear (removes conf without touching hardware, absent conf no-op, symlink refusal)
#   - apply (absent conf no-op, valid conf applies, TLP precedence, no-battery clean no-op,
#     symlink/non-regular/malformed/injection/out-of-range conf refusal)
#   - system-sleep hook (pre no-op, post missing conf no-op, post applies, post respects TLP)
#
#   args_test.sh HELPER [SLEEP_HOOK]
set -euo pipefail
helper=${1:?helper}
sleep_hook=${2:-$(dirname "$helper")/plasma-fusion-charge-limit-sleep}
root=0
[ "$(id -u)" != 0 ] || root=1
fail=0

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

expect() {  # RC ARG...
  local want=$1 rc=0
  shift
  bash "$helper" "$@" >/dev/null 2>&1 || rc=$?
  if [ "$rc" != "$want" ]; then
    echo "args_test: '$*' exited $rc, expected $want" >&2
    fail=1
  fi
}

# 1. Argument validation (must exit 64 before checking root).
for bad in 050 080 060 0100 49 101 1000 5 '' ' 80' '80 ' 8O +80 -80 80.0 1e2; do
  expect 64 set "$bad"
done
expect 64 set
expect 64 set 80 extra
expect 64 get extra
expect 64 clear extra
expect 64 apply extra
expect 64 bogus
expect 64

if [ "$root" = 0 ]; then
  for good in 50 55 79 80 95 99 100; do expect 77 set "$good"; done
  expect 77 clear
  expect 77 apply
else
  # As root, PF_CHARGE_LIMIT_ROOT must always be refused (never redirect root to a fake tree).
  mkdir -p "$tmp/root-refuse"
  for cmd in "get" "set 80" "clear" "apply"; do
    rc=0
    # shellcheck disable=SC2086
    PF_CHARGE_LIMIT_ROOT="$tmp/root-refuse" bash "$helper" $cmd >/dev/null 2>&1 || rc=$?
    if [ "$rc" != 77 ]; then
      echo "args_test: as root, PF_CHARGE_LIMIT_ROOT '$cmd' exited $rc, expected 77" >&2
      fail=1
    fi
  done
fi

# 2. Poisoned PATH: helper must pin PATH to trusted system directories before external commands.
mkdir -p "$tmp/bin"
cat >"$tmp/bin/id" <<'EOF'
#!/bin/sh
printf 'id\n' >>"$POISON_MARK"
echo 1000
EOF
cat >"$tmp/bin/head" <<'EOF'
#!/bin/sh
printf 'head\n' >>"$POISON_MARK"
exit 0
EOF
chmod +x "$tmp/bin/id" "$tmp/bin/head"
mark=$tmp/poison.log
poison_path="$tmp/bin:/nix/store/fake/../../..$tmp/bin:$PATH"
PATH="$poison_path" POISON_MARK="$mark" bash "$helper" get >/dev/null 2>&1 || true
if [ "$root" = 0 ]; then
  for cmd in "set 80" "clear" "apply"; do
    rc=0
    # shellcheck disable=SC2086
    PATH="$poison_path" POISON_MARK="$mark" bash "$helper" $cmd >/dev/null 2>&1 || rc=$?
    if [ "$rc" != 77 ]; then
      echo "args_test: poisoned PATH '$cmd' exited $rc, expected 77" >&2
      fail=1
    fi
  done
fi
if [ -e "$mark" ]; then
  echo "args_test: helper invoked poisoned PATH command(s): $(tr '\n' ' ' <"$mark")" >&2
  fail=1
fi

# 2b. Nix store & non-FHS Nix sandbox PATH guard regression coverage:
# Execute the helper's exact PATH-pinning block under simulated invocation paths and FHS/non-FHS
# filesystem predicates so regressions in Nix sandbox preservation or nested-store rejection fail.
path_guard=$(awk '/^if \[\[ \$\{BASH_SOURCE\[0\]/{p=1} p{print} /^fi$/ && p{exit}' "$helper")
if [ -z "$path_guard" ]; then
  echo "args_test: could not locate PATH guard block in $helper" >&2
  fail=1
else
  nix_probe_path="/tmp/evil:/nix/store/abc123-coreutils-9.5/bin:/nix/store/abc123/nested/bin:/nix/store/abc123/../evil/bin:/run/current-system/sw/bin:/home/user/bin"
  want_nix_path="/nix/store/abc123-coreutils-9.5/bin:/run/current-system/sw/bin:/usr/sbin:/usr/bin:/sbin:/bin"
  want_fhs_path="/usr/sbin:/usr/bin:/sbin:/bin"

  # bash -c has no source file. Before enabling nounset, give kcov's trace prompt the
  # same fallback as the helper. Keep the simulated invocation in $0 and tracing active.
  probe_setup=$(cat <<'EOF'
if [[ $PS4 == 'kcov@${BASH_SOURCE}@${LINENO}@' ]]; then
  PS4='kcov@${BASH_SOURCE:-$0}@${LINENO}@'
fi
set -euo pipefail
EOF
  )

  # (a) Invoked from /nix/store/*: keep top-level /nix/store/<drv>/bin + /run/current-system/sw/bin;
  #     reject nested /nix/store/a/b/bin, traversal paths, and untrusted caller directories.
  store_helper=/nix/store/fake-plasma-fusion/libexec/plasma-fusion-charge-limit
  probe_store() {
    PATH="$nix_probe_path" "$BASH" -c "$probe_setup"'
      eval "$1"
      printf "%s\n" "$PATH"
    ' "$store_helper" "$path_guard"
  }
  got_store=$(probe_store) || got_store=""
  if [ "$got_store" != "$want_nix_path" ]; then
    echo "args_test: /nix/store invocation PATH mismatch: got '$got_store', expected '$want_nix_path'" >&2
    fail=1
  fi

  # Reproduce kcov 43's trace prompt even in builds without kcov (#396).
  cat >"$tmp/trace-env" <<'EOF'
BASH_XTRACEFD=9
PS4='kcov@${BASH_SOURCE}@${LINENO}@'
set -x
EOF
  traced=$(BASH_ENV="$tmp/trace-env" probe_store 9>"$tmp/trace") || traced=""
  if [ "$traced" != "$want_nix_path" ] ||
     ! grep -Eq "kcov@$store_helper@[0-9]+@export PATH=" "$tmp/trace"; then
    echo "args_test: traced store invocation lost the pinned PATH or trace source" >&2
    fail=1
  fi

  # (b) Invoked outside /nix/store/* in a non-FHS Nix build sandbox (! -x /usr/bin/id && ! -x /bin/id && -d /nix/store).
  got_sandbox=$(PATH="$nix_probe_path" "$BASH" -c "$probe_setup"'
    [() {
      case "$*" in
        "! -x /usr/bin/id ]"|"! -x /bin/id ]"|"-d /nix/store ]") return 0 ;;
      esac
      builtin [ "$@"
    }
    eval "$1"
    printf "%s\n" "$PATH"
  ' /build/source/packages/power/charge-limit/plasma-fusion-charge-limit "$path_guard") || got_sandbox=""
  if [ "$got_sandbox" != "$want_nix_path" ]; then
    echo "args_test: Nix sandbox PATH mismatch: got '$got_sandbox', expected '$want_nix_path'" >&2
    fail=1
  fi

  # (c) Invoked outside /nix/store/* on a standard FHS host (-x /usr/bin/id): strip all Nix PATH entries.
  got_fhs=$(PATH="$nix_probe_path" "$BASH" -c "$probe_setup"'
    [() {
      case "$*" in
        "! -x /usr/bin/id ]") return 1 ;;
      esac
      builtin [ "$@"
    }
    eval "$1"
    printf "%s\n" "$PATH"
  ' /usr/libexec/plasma-fusion/plasma-fusion-charge-limit "$path_guard") || got_fhs=""
  if [ "$got_fhs" != "$want_fhs_path" ]; then
    echo "args_test: FHS PATH mismatch: got '$got_fhs', expected '$want_fhs_path'" >&2
    fail=1
  fi
fi

# 3. Functional & security persistence suite using PF_CHARGE_LIMIT_ROOT (must run non-root).
run_persistence_suite() {
  local h=$1 sh_hook=$2 work=$3 sfail=0

  fail_msg() {
    echo "args_test: $*" >&2
    sfail=1
  }

  # Create an isolated sysroot with a built-in battery (end + start) and a peripheral Device battery.
  make_root() {
    local r=$work/$1
    rm -rf "$r"
    mkdir -p "$r/sys/class/power_supply/BAT0" "$r/sys/class/power_supply/hidpp_battery_0" "$r/etc/tlp.d"
    printf 'Battery\n' >"$r/sys/class/power_supply/BAT0/type"
    printf '100\n' >"$r/sys/class/power_supply/BAT0/charge_control_end_threshold"
    printf '0\n' >"$r/sys/class/power_supply/BAT0/charge_control_start_threshold"
    printf 'Battery\n' >"$r/sys/class/power_supply/hidpp_battery_0/type"
    printf 'Device\n' >"$r/sys/class/power_supply/hidpp_battery_0/scope"
    printf '100\n' >"$r/sys/class/power_supply/hidpp_battery_0/charge_control_end_threshold"
    printf '%s\n' "$r"
  }

  assert_eq() {
    local label=$1 got=$2 want=$3
    if [ "$got" != "$want" ]; then
      fail_msg "$label: got '$got', expected '$want'"
    fi
  }

  # 3a. set 80 writes hardware, ignores Device battery, creates 0755 state dir and 0644 conf.
  local r out rc
  r=$(make_root set80)
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 80 || fail_msg "set 80 failed"
  assert_eq "set 80 BAT0 end" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "80"
  assert_eq "set 80 BAT0 start" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_start_threshold")" "75"
  assert_eq "set 80 Device untouched" "$(cat "$r/sys/class/power_supply/hidpp_battery_0/charge_control_end_threshold")" "100"
  assert_eq "state dir mode" "$(stat -c '%a' "$r/var/lib/plasma-fusion")" "755"
  assert_eq "conf file mode" "$(stat -c '%a' "$r/var/lib/plasma-fusion/charge-limit.conf")" "644"
  assert_eq "conf file content" "$(cat "$r/var/lib/plasma-fusion/charge-limit.conf")" "END=80"
  out=$(PF_CHARGE_LIMIT_ROOT="$r" bash "$h" get)
  assert_eq "get after set 80" "$out" "80 75"

  # 3b. Boundary values 50 and 99 persist properly.
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 50 || fail_msg "set 50 failed"
  assert_eq "set 50 end" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "50"
  assert_eq "set 50 start" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_start_threshold")" "45"
  assert_eq "set 50 conf" "$(cat "$r/var/lib/plasma-fusion/charge-limit.conf")" "END=50"
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 99 || fail_msg "set 99 failed"
  assert_eq "set 99 end" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "99"
  assert_eq "set 99 start" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_start_threshold")" "94"
  assert_eq "set 99 conf" "$(cat "$r/var/lib/plasma-fusion/charge-limit.conf")" "END=99"

  # 3c. set 100 writes 100/0 to hardware and removes charge-limit.conf.
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 100 || fail_msg "set 100 failed"
  assert_eq "set 100 end" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "100"
  assert_eq "set 100 start" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_start_threshold")" "0"
  [ ! -e "$r/var/lib/plasma-fusion/charge-limit.conf" ] || fail_msg "set 100 did not remove conf"
  # Second set 100 with absent conf still succeeds.
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 100 || fail_msg "second set 100 failed"

  # 3d. Pre-existing 0700 /var/lib/plasma-fusion (e.g. from greeter-apply.sh) keeps 0700 mode.
  r=$(make_root mode0700)
  install -d -m 0700 "$r/var/lib/plasma-fusion"
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 80 || fail_msg "set 80 under 0700 state dir failed"
  assert_eq "0700 state dir preserved" "$(stat -c '%a' "$r/var/lib/plasma-fusion")" "700"
  assert_eq "conf under 0700 dir" "$(cat "$r/var/lib/plasma-fusion/charge-limit.conf")" "END=80"

  # 3e. set on a machine without any threshold-capable battery exits 2 and does not create conf.
  r=$work/nobat-set
  mkdir -p "$r/sys/class/power_supply/AC"
  printf 'Mains\n' >"$r/sys/class/power_supply/AC/type"
  rc=0
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 80 >/dev/null 2>&1 || rc=$?
  assert_eq "set with no battery rc" "$rc" "2"
  [ ! -e "$r/var/lib/plasma-fusion/charge-limit.conf" ] || fail_msg "set with no battery created conf"

  # 3e2. Unwritable sysfs threshold must fail non-zero without persisting or deleting conf.
  r=$(make_root unwritable-end)
  chmod 0444 "$r/sys/class/power_supply/BAT0/charge_control_end_threshold"
  rc=0
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 80 >/dev/null 2>&1 || rc=$?
  [ "$rc" != 0 ] || fail_msg "set 80 on unwritable end threshold exited 0 unexpectedly"
  [ ! -e "$r/var/lib/plasma-fusion/charge-limit.conf" ] || fail_msg "set 80 on unwritable end threshold persisted conf"
  mkdir -p "$r/var/lib/plasma-fusion"
  printf 'END=80\n' >"$r/var/lib/plasma-fusion/charge-limit.conf"
  rc=0
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 100 >/dev/null 2>&1 || rc=$?
  [ "$rc" != 0 ] || fail_msg "set 100 on unwritable end threshold exited 0 unexpectedly"
  assert_eq "set 100 failure preserved conf" "$(cat "$r/var/lib/plasma-fusion/charge-limit.conf")" "END=80"
  rc=0
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" apply >/dev/null 2>&1 || rc=$?
  [ "$rc" != 0 ] || fail_msg "apply on unwritable end threshold exited 0 unexpectedly"
  chmod 0644 "$r/sys/class/power_supply/BAT0/charge_control_end_threshold"

  r=$(make_root unwritable-start)
  chmod 0444 "$r/sys/class/power_supply/BAT0/charge_control_start_threshold"
  rc=0
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 80 >/dev/null 2>&1 || rc=$?
  [ "$rc" != 0 ] || fail_msg "set 80 on unwritable start threshold exited 0 unexpectedly"
  [ ! -e "$r/var/lib/plasma-fusion/charge-limit.conf" ] || fail_msg "set 80 on unwritable start threshold persisted conf"
  chmod 0644 "$r/sys/class/power_supply/BAT0/charge_control_start_threshold"

  # 3f. clear removes conf without touching hardware, and is a no-op when absent.
  r=$(make_root clear)
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 80 || fail_msg "clear setup failed"
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" clear || fail_msg "clear failed"
  [ ! -e "$r/var/lib/plasma-fusion/charge-limit.conf" ] || fail_msg "clear did not remove conf"
  assert_eq "clear left BAT0 end" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "80"
  assert_eq "clear left BAT0 start" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_start_threshold")" "75"
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" clear || fail_msg "clear on absent conf failed"

  # 3g. apply: missing conf is a silent exit 0 no-op.
  r=$(make_root apply-missing)
  out=$(PF_CHARGE_LIMIT_ROOT="$r" bash "$h" apply 2>&1) || fail_msg "apply missing conf failed"
  assert_eq "apply missing conf output" "$out" ""
  assert_eq "apply missing conf BAT0" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "100"

  # 3h. apply: valid conf restores threshold across multiple batteries (with and without start threshold).
  r=$(make_root apply-valid)
  mkdir -p "$r/sys/class/power_supply/BAT1"
  printf 'Battery\n' >"$r/sys/class/power_supply/BAT1/type"
  printf '100\n' >"$r/sys/class/power_supply/BAT1/charge_control_end_threshold"
  mkdir -p "$r/var/lib/plasma-fusion"
  printf 'END=85\n' >"$r/var/lib/plasma-fusion/charge-limit.conf"
  out=$(PF_CHARGE_LIMIT_ROOT="$r" bash "$h" apply 2>&1) || fail_msg "apply valid conf failed"
  assert_eq "apply valid output" "$out" ""
  assert_eq "apply BAT0 end" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "85"
  assert_eq "apply BAT0 start" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_start_threshold")" "80"
  assert_eq "apply BAT1 end (no start)" "$(cat "$r/sys/class/power_supply/BAT1/charge_control_end_threshold")" "85"
  assert_eq "apply Device untouched" "$(cat "$r/sys/class/power_supply/hidpp_battery_0/charge_control_end_threshold")" "100"

  # 3i. apply: no threshold battery is a silent exit 0 no-op (desktops / unsupported laptops).
  r=$work/apply-nobat
  mkdir -p "$r/sys/class/power_supply" "$r/var/lib/plasma-fusion"
  printf 'END=80\n' >"$r/var/lib/plasma-fusion/charge-limit.conf"
  out=$(PF_CHARGE_LIMIT_ROOT="$r" bash "$h" apply 2>&1) || fail_msg "apply no-battery failed"
  assert_eq "apply no-battery output" "$out" ""

  # 3j. TLP precedence: when TLP manages thresholds, get reports managed=tlp, set exits 69,
  #     and apply exits 0 silently without overriding hardware.
  r=$(make_root tlp)
  mkdir -p "$r/usr/bin" "$r/usr/lib/systemd/system" "$r/etc/systemd/system/multi-user.target.wants" \
    "$r/var/lib/plasma-fusion"
  printf '#!/bin/sh\nexit 0\n' >"$r/usr/bin/tlp"
  chmod +x "$r/usr/bin/tlp"
  printf '[Unit]\nDescription=TLP\n[Install]\nWantedBy=multi-user.target\n' \
    >"$r/usr/lib/systemd/system/tlp.service"
  ln -s /usr/lib/systemd/system/tlp.service \
    "$r/etc/systemd/system/multi-user.target.wants/tlp.service"
  printf 'STOP_CHARGE_THRESH_BAT0=85\n' >"$r/etc/tlp.d/01-charge-limit.conf"
  printf 'END=70\n' >"$r/var/lib/plasma-fusion/charge-limit.conf"
  out=$(PF_CHARGE_LIMIT_ROOT="$r" bash "$h" get)
  assert_eq "get with TLP" "$out" "$(printf '100 0\nmanaged=tlp')"
  rc=0
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" set 80 >/dev/null 2>&1 || rc=$?
  assert_eq "set with TLP rc" "$rc" "69"
  assert_eq "set with TLP BAT0 untouched" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "100"
  out=$(PF_CHARGE_LIMIT_ROOT="$r" bash "$h" apply 2>&1) || fail_msg "apply with TLP failed"
  assert_eq "apply with TLP output" "$out" ""
  assert_eq "apply with TLP BAT0 untouched" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "100"

  # 3k. Symlink refusal on conf file and state directory (apply, set, clear).
  r=$(make_root sym-conf)
  mkdir -p "$r/var/lib/plasma-fusion" "$r/outside"
  printf 'END=80\n' >"$r/outside/real.conf"
  ln -s "$r/outside/real.conf" "$r/var/lib/plasma-fusion/charge-limit.conf"
  for cmd in "apply" "set 85" "set 100" "clear"; do
    rc=0
    # shellcheck disable=SC2086
    PF_CHARGE_LIMIT_ROOT="$r" bash "$h" $cmd >/dev/null 2>&1 || rc=$?
    [ "$rc" != 0 ] || fail_msg "symlink conf '$cmd' succeeded unexpectedly"
  done
  assert_eq "symlink conf target intact" "$(cat "$r/outside/real.conf")" "END=80"
  assert_eq "symlink conf BAT0 untouched" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "100"

  r=$(make_root sym-dir)
  mkdir -p "$r/var/lib" "$r/outside"
  printf 'END=80\n' >"$r/outside/charge-limit.conf"
  ln -s "$r/outside" "$r/var/lib/plasma-fusion"
  for cmd in "apply" "set 85" "set 100" "clear"; do
    rc=0
    # shellcheck disable=SC2086
    PF_CHARGE_LIMIT_ROOT="$r" bash "$h" $cmd >/dev/null 2>&1 || rc=$?
    [ "$rc" != 0 ] || fail_msg "symlink state dir '$cmd' succeeded unexpectedly"
  done
  assert_eq "symlink state dir target intact" "$(cat "$r/outside/charge-limit.conf")" "END=80"
  assert_eq "symlink state dir BAT0 untouched" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "100"

  # Dangling symlink on conf must also be refused by clear, set, and apply.
  r=$(make_root sym-dangling)
  mkdir -p "$r/var/lib/plasma-fusion"
  ln -s "$r/does-not-exist" "$r/var/lib/plasma-fusion/charge-limit.conf"
  for cmd in "apply" "set 80" "clear"; do
    rc=0
    # shellcheck disable=SC2086
    PF_CHARGE_LIMIT_ROOT="$r" bash "$h" $cmd >/dev/null 2>&1 || rc=$?
    [ "$rc" != 0 ] || fail_msg "dangling symlink conf '$cmd' succeeded unexpectedly"
  done

  # Non-regular conf (directory and FIFO) must be refused without blocking.
  r=$(make_root nonregular)
  mkdir -p "$r/var/lib/plasma-fusion/charge-limit.conf"
  rc=0
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" apply >/dev/null 2>&1 || rc=$?
  [ "$rc" != 0 ] || fail_msg "directory conf apply succeeded unexpectedly"
  rmdir "$r/var/lib/plasma-fusion/charge-limit.conf"
  mkfifo "$r/var/lib/plasma-fusion/charge-limit.conf"
  rc=0
  PF_CHARGE_LIMIT_ROOT="$r" bash "$h" apply >/dev/null 2>&1 || rc=$?
  [ "$rc" != 0 ] || fail_msg "FIFO conf apply succeeded unexpectedly"

  # 3l. Malformed, injection, multi-line, empty, oversized, and out-of-range conf values refused.
  local pwn="$work/pwned"
  rm -f "$pwn"
  r=$(make_root badconf)
  mkdir -p "$r/var/lib/plasma-fusion"
  local -a bad_confs=(
    ""
    $'\n'
    $'END=100\n'
    $'END=49\n'
    $'END=080\n'
    $'END=80 \n'
    $' END=80\n'
    $'END=80\r\n'
    $'END=80\nEND=90\n'
    $'END=80\n\n'
    "END=80; touch $pwn"$'\n'
    "END=\$(touch $pwn)"$'\n'
    $'END=80\n'"touch $pwn"$'\n'
    "$(printf 'END=80 #%080d\n' 0)"
  )
  local idx=0 payload
  for payload in "${bad_confs[@]}"; do
    idx=$((idx + 1))
    printf '%s' "$payload" >"$r/var/lib/plasma-fusion/charge-limit.conf"
    rc=0
    PF_CHARGE_LIMIT_ROOT="$r" bash "$h" apply >/dev/null 2>&1 || rc=$?
    if [ "$rc" = 0 ]; then
      fail_msg "malformed conf #$idx accepted unexpectedly"
    fi
    assert_eq "malformed conf #$idx BAT0 untouched" \
      "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "100"
  done
  [ ! -e "$pwn" ] || fail_msg "conf parsing executed shell command!"

  # 3m. system-sleep hook tests (pre no-op, post missing conf no-op, post applies, post respects TLP).
  if [ ! -f "$sh_hook" ]; then
    fail_msg "sleep hook missing: $sh_hook"
  else
    grep -qF '@LIBEXECDIR@/plasma-fusion-charge-limit' "$sh_hook" ||
      fail_msg "sleep hook lacks @LIBEXECDIR@/plasma-fusion-charge-limit placeholder"
    grep -qF '/var/lib/plasma-fusion/charge-limit.conf' "$sh_hook" ||
      fail_msg "sleep hook lacks /var/lib/plasma-fusion/charge-limit.conf check"
    r=$(make_root sleep)
    mkdir -p "$work/sleep-libexec"
    cp "$h" "$work/sleep-libexec/plasma-fusion-charge-limit"
    chmod 0755 "$work/sleep-libexec/plasma-fusion-charge-limit"
    local rendered=$work/sleep-hook
    sed -e "s|@LIBEXECDIR@|$work/sleep-libexec|g" \
      -e "s|/var/lib/plasma-fusion/charge-limit.conf|$r/var/lib/plasma-fusion/charge-limit.conf|g" \
      "$sh_hook" >"$rendered"
    chmod 0755 "$rendered"
    bash -n "$rendered" || fail_msg "rendered sleep hook failed bash -n"

    # post with missing conf -> clean no-op
    out=$(PF_CHARGE_LIMIT_ROOT="$r" "$rendered" post suspend 2>&1) || fail_msg "sleep post missing conf failed"
    assert_eq "sleep post missing conf output" "$out" ""
    assert_eq "sleep post missing conf BAT0" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "100"

    # pre with present conf -> clean no-op
    mkdir -p "$r/var/lib/plasma-fusion"
    printf 'END=80\n' >"$r/var/lib/plasma-fusion/charge-limit.conf"
    out=$(PF_CHARGE_LIMIT_ROOT="$r" "$rendered" pre suspend 2>&1) || fail_msg "sleep pre failed"
    assert_eq "sleep pre output" "$out" ""
    assert_eq "sleep pre BAT0 untouched" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "100"

    # post with present conf -> applies threshold
    out=$(PF_CHARGE_LIMIT_ROOT="$r" "$rendered" post suspend 2>&1) || fail_msg "sleep post failed"
    assert_eq "sleep post output" "$out" ""
    assert_eq "sleep post BAT0 end" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "80"
    assert_eq "sleep post BAT0 start" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_start_threshold")" "75"

    # post with TLP active -> clean no-op (does not override hardware)
    printf '100\n' >"$r/sys/class/power_supply/BAT0/charge_control_end_threshold"
    printf '0\n' >"$r/sys/class/power_supply/BAT0/charge_control_start_threshold"
    mkdir -p "$r/usr/bin" "$r/usr/lib/systemd/system" "$r/etc/systemd/system/multi-user.target.wants"
    printf '#!/bin/sh\nexit 0\n' >"$r/usr/bin/tlp"
    chmod +x "$r/usr/bin/tlp"
    printf '[Unit]\nDescription=TLP\n[Install]\nWantedBy=multi-user.target\n' \
      >"$r/usr/lib/systemd/system/tlp.service"
    ln -s /usr/lib/systemd/system/tlp.service \
      "$r/etc/systemd/system/multi-user.target.wants/tlp.service"
    printf 'STOP_CHARGE_THRESH_BAT0=85\n' >"$r/etc/tlp.d/01-charge-limit.conf"
    out=$(PF_CHARGE_LIMIT_ROOT="$r" "$rendered" post hibernate 2>&1) || fail_msg "sleep post TLP failed"
    assert_eq "sleep post TLP output" "$out" ""
    assert_eq "sleep post TLP BAT0 untouched" "$(cat "$r/sys/class/power_supply/BAT0/charge_control_end_threshold")" "100"
  fi

  return "$sfail"
}

if [ "$root" = 0 ]; then
  run_persistence_suite "$helper" "$sleep_hook" "$tmp/persist" || fail=1
elif command -v setpriv >/dev/null 2>&1; then
  # Container builds run as root; drop to nobody (65534) so PF_CHARGE_LIMIT_ROOT works safely.
  sub=$tmp/nobody
  mkdir -p "$sub/work"
  cp "$helper" "$sub/plasma-fusion-charge-limit"
  chmod 0755 "$sub/plasma-fusion-charge-limit"
  if [ -f "$sleep_hook" ]; then
    cp "$sleep_hook" "$sub/plasma-fusion-charge-limit-sleep"
    chmod 0755 "$sub/plasma-fusion-charge-limit-sleep"
  fi
  cp "${BASH_SOURCE[0]}" "$sub/args_test.sh"
  chmod 0755 "$tmp" "$sub" "$sub/args_test.sh"
  chown -R 65534:65534 "$sub/work"
  setpriv --reuid=65534 --regid=65534 --clear-groups -- \
    env HOME="$sub/work" bash "$sub/args_test.sh" \
    "$sub/plasma-fusion-charge-limit" "$sub/plasma-fusion-charge-limit-sleep" || fail=1
fi

[ "$fail" = 0 ] && echo "charge-limit tests: ok$([ "$root" = 0 ] || echo ' (root refusal + unprivileged suite)')"
exit "$fail"
