# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck shell=bash
#
# The login check's pacman package list, as pins.sh reads it (as text, never sourced or run), for
# the tests of packaging/arch/full-repo/: the names on line 82 of
# tools/device/gate/plasma-fusion-gate.sh, plus powerdevil, a member of Arch's plasma group that no
# recipe depends on, so only the watched list holds it. pins-6.8.4.json is pins.sh's answer for it.
# shellcheck disable=SC2034 # read as text by pins.sh
declare -A DB_PACKAGES=(
  [pacman]="plasma-workspace plasma-desktop kwin kscreenlocker libplasma kdecoration qt6-base qt6-declarative powerdevil"
)
