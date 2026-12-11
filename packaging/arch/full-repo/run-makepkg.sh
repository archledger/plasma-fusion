# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck shell=bash
#
# run_makepkg PKGBUILD ARG...: makepkg ARG... on a copy of PKGBUILD, the only way pins.sh and
# stamp.sh call makepkg. makepkg refuses to run as root (E_ROOT, exit 10, before it reads
# --printsrcinfo), and the full repository's build runs both scripts as root in its container. So
# the copy goes into a new directory, and as root that directory is handed to
# ${PF_MAKEPKG_USER:-builder} and makepkg runs there through runuser (util-linux, in base); any
# other user runs makepkg directly. The scripts never create the user (the build runs
# useradd -m builder first): a missing one is an error, exit 2.
run_makepkg() {
  local recipe=$1 user=${PF_MAKEPKG_USER:-builder} dir rc=0
  shift
  if [ "$EUID" = 0 ] && ! id -u -- "$user" >/dev/null 2>&1; then
    echo "${0##*/}: no user $user to run makepkg" >&2
    return 2
  fi
  dir=$(mktemp -d)
  cp -- "$recipe" "$dir/PKGBUILD"
  if [ "$EUID" = 0 ]; then
    chown -R -- "$user" "$dir"
    (cd "$dir" && runuser -u "$user" -- makepkg "$@") || rc=$?
  else
    (cd "$dir" && makepkg "$@") || rc=$?
  fi
  rm -rf -- "$dir"
  return "$rc"
}
