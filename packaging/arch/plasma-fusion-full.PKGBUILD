# Maintainer: Wisbendji Fimerlus <archledger236 at gmail dot com>
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The Plasma Fusion full profile for Arch Linux (ADR 0001): the metapackage of one full-profile
# set. archledger/plasma-fusion-full-arch builds it, with kwin-fusion and the seven Plasma Fusion
# packages, into its own signed pacman repository; the AUR is not its channel. Installing it holds
# the set together with pins that pacman itself enforces, so nothing is held back by hand:
# - the seven Plasma Fusion packages at their exact version and pkgrel, and kwin-fusion at its
#   own. The full repository's pkgrel is above 100 and the AUR's stays at or below 99, so no stock
#   build stands in for a full one;
# - every member of Arch's plasma group in the set's Plasma series: a versioned dependency on those
#   the set depends on or the login check watches, and a versioned conflict with every other one,
#   which holds an installed member and never installs an absent one (kwin-fusion holds kwin);
# - the record /usr/share/plasma-fusion/full-profile (kwin=, tag=), which plasma-fusion status
#   reads, as it reads Fedora's.
#
# Every build stamps it (packaging/arch/full-repo/stamp.sh full, docs/parts/system.md), which
# writes each value below from the set. Unstamped, they are empty: this file is not built as it is.
pkgname=plasma-fusion-full
pkgver=0
pkgrel=1
_pf_packages=()
_kwin=
_kwin_tag=
pkgdesc="The Plasma Fusion full profile: the desktop with the pinned KWin fork"
arch=(any)
url="https://github.com/archledger/plasma-fusion"
license=('GPL-2.0-or-later')
depends=()
conflicts=()

package() {
  # The profile's record: kwin-fusion's exact pacman version and the fork tag it is built from.
  install -Dm0644 /dev/stdin "$pkgdir/usr/share/plasma-fusion/full-profile" <<EOF
kwin=${_kwin}
tag=${_kwin_tag}
EOF
}
