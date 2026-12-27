# shellcheck shell=bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Provisioning, Fedora: updates and the KDE desktop.
set -euo pipefail
dnf -y -q upgrade --refresh
dnf -y -q install @kde-desktop-environment konsole dolphin
# Fedora 45 defaults to kmscon. Reserve tty1 for prov-common.sh's agetty login
# so the VM starts Plasma on /dev/tty1 and can log in again after a switch.
if systemctl is-enabled --quiet kmsconvt@tty1.service 2>/dev/null; then
  systemctl mask kmsconvt@tty1.service
  systemctl enable getty@tty1.service
fi
rpm -q --qf '%{NAME} %{VERSION}\n' plasma-workspace kwin
