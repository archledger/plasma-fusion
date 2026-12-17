#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Battery charge limit (docs/parts/charge-limit.md), staged into the HOME tree:
#   $STAGE/.local/libexec/plasma-fusion/plasma-fusion-charge-limit   the helper (0755); the system
#                                                                   package installs it as
#                                                                   /usr/libexec/plasma-fusion/...
#   $STAGE/.local/share/polkit-1/actions/org.plasmafusion.charge-limit.policy
#                                                                   its polkit action (0644; only
#                                                                   effective in /usr/share/polkit-1)
#   $STAGE/.local/lib/systemd/system/plasma-fusion-charge-limit.service
#                                                                   static boot restore unit (0644)
#   $STAGE/.local/lib/udev/rules.d/90-plasma-fusion-charge-limit.rules
#                                                                   boot udev trigger rule (0644)
#   $STAGE/.local/lib/systemd/system-sleep/plasma-fusion-charge-limit
#                                                                   suspend/resume restore hook (0755)
# The quick settings' charge-limit tile shows only where the helper and policy are installed
# system-wide and a battery has a stop threshold. Checks: bash -n, shellcheck -x -S warning
# (when installed), xmllint, unit/rule/hook invariants, and tests/args_test.sh.
set -euo pipefail
: "${ROOT:?}" "${STAGE:?}"

SRC=$ROOT/packages/power/charge-limit
HELPER=$SRC/plasma-fusion-charge-limit
POLICY=$SRC/org.plasmafusion.charge-limit.policy
UNIT=$SRC/plasma-fusion-charge-limit.service
UDEV=$SRC/90-plasma-fusion-charge-limit.rules
SLEEP=$SRC/plasma-fusion-charge-limit-sleep

bash -n "$HELPER"
bash -n "$SLEEP"
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -x -S warning "$HELPER" "$SLEEP" "$SRC/tests/args_test.sh"
fi
if command -v xmllint >/dev/null 2>&1; then
  xmllint --noout "$POLICY"
fi
grep -q '<annotate key="org.freedesktop.policykit.exec.path">/usr/libexec/plasma-fusion/plasma-fusion-charge-limit</annotate>' \
  "$POLICY" || { echo "charge-limit: exec.path annotation missing" >&2; exit 1; }

for line in \
  'ConditionPathExists=/var/lib/plasma-fusion/charge-limit.conf' \
  'DefaultDependencies=no' \
  'After=local-fs.target' \
  'Before=shutdown.target' \
  'Conflicts=shutdown.target' \
  'Type=oneshot' \
  'ExecStart=@LIBEXECDIR@/plasma-fusion-charge-limit apply' \
  'ProtectSystem=strict' \
  'ProtectHome=yes' \
  'PrivateTmp=yes' \
  'PrivateNetwork=yes' \
  'NoNewPrivileges=yes' \
  'ProtectKernelTunables=no' \
  'ReadWritePaths=/sys/class/power_supply' \
  'ReadOnlyPaths=/var/lib/plasma-fusion' \
  'RestrictAddressFamilies=none' \
  'LockPersonality=yes' \
  'MemoryDenyWriteExecute=yes' \
  'SystemCallFilter=@system-service' \
  'CapabilityBoundingSet='; do
  grep -qxF "$line" "$UNIT" || { echo "charge-limit: $UNIT lacks '$line'" >&2; exit 1; }
done
if grep -qxF '[Install]' "$UNIT"; then
  echo "charge-limit: $UNIT must remain static (no [Install] section)" >&2
  exit 1
fi
for token in \
  'SUBSYSTEM=="power_supply"' \
  'ATTR{type}=="Battery"' \
  'ATTR{charge_control_end_threshold}=="*"' \
  'TAG+="systemd"' \
  'ENV{SYSTEMD_WANTS}+="plasma-fusion-charge-limit.service"'; do
  grep -qF "$token" "$UDEV" || { echo "charge-limit: $UDEV lacks '$token'" >&2; exit 1; }
done
if grep -qE '^[[:space:]]*[^#].*TEST==' "$UDEV"; then
  echo "charge-limit: $UDEV must not gate on TEST== before local-fs.target mounts /var" >&2
  exit 1
fi
[ -x "$SLEEP" ] || { echo "charge-limit: $SLEEP must be executable" >&2; exit 1; }
grep -qF '@LIBEXECDIR@/plasma-fusion-charge-limit' "$SLEEP" || {
  echo "charge-limit: $SLEEP lacks @LIBEXECDIR@ placeholder" >&2
  exit 1
}

bash "$SRC/tests/args_test.sh" "$HELPER" "$SLEEP"

install -D -m 0755 "$HELPER" "$STAGE/.local/libexec/plasma-fusion/plasma-fusion-charge-limit"
install -D -m 0644 "$POLICY" "$STAGE/.local/share/polkit-1/actions/org.plasmafusion.charge-limit.policy"
install -D -m 0644 "$UNIT" "$STAGE/.local/lib/systemd/system/plasma-fusion-charge-limit.service"
install -D -m 0644 "$UDEV" "$STAGE/.local/lib/udev/rules.d/90-plasma-fusion-charge-limit.rules"
install -D -m 0755 "$SLEEP" "$STAGE/.local/lib/systemd/system-sleep/plasma-fusion-charge-limit"
echo "  charge-limit -> .local/libexec/plasma-fusion/plasma-fusion-charge-limit, .local/share/polkit-1/actions/org.plasmafusion.charge-limit.policy, .local/lib/{systemd/system,udev/rules.d,systemd/system-sleep}"
