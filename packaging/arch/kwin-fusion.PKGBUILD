# Maintainer: Wisbendji Fimerlus <archledger236 at gmail dot com>
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The Plasma Fusion fork of KWin for Arch Linux, the full profile's compositor (ADR 0001 in
# archledger/plasma-fusion). This is the full repository's recipe:
# archledger/plasma-fusion-full-arch builds it, with the seven Plasma Fusion packages and the
# plasma-fusion-full metapackage, into its own signed pacman repository. The AUR is not its
# channel (the AUR's plasma-fusion never names it), and the stock profile never touches it.
#
# Every build stamps it first (packaging/arch/full-repo/stamp.sh kwin-fusion, docs/parts/system.md):
# the fork's commit (a candidate) or its signed tag (a build for live) as the source, the set's
# pkgrel, every qt6-* pinned to the exact Qt it is built with, its Plasma depends held in their
# series, the sonames of the libraries it links, and xdata naming the commits. The values below
# are an unstamped build's. The depends follow Arch's own kwin (6.8.4-1), which it replaces, so
# one transaction swaps Arch's KWin for the fork; tools/tests/packages/arch-full-stamp.sh checks
# them against pacman -Si kwin.
#
# The pf sequence is part of pkgver (6.8.4.pf1, not 6.8.4): a new tag of the same upstream
# version must compare newer, or pacman would keep the old fork and the full profile's pin could
# not tell the releases apart.
_upstream=6.8.4
_pfnum=1
pkgname=kwin-fusion
pkgver=${_upstream}.pf${_pfnum}
pkgrel=1
pkgdesc="KDE Window Manager — the Plasma Fusion fork (the full profile's pinned compositor)"
arch=(x86_64)
url="https://github.com/archledger/kwin"
license=('BSD-2-Clause' 'BSD-3-Clause' 'CC0-1.0' 'GPL-2.0-only' 'GPL-2.0-or-later' 'GPL-3.0-only' 'GPL-3.0-or-later' 'LGPL-2.0-only' 'LGPL-2.0-or-later' 'LGPL-2.1-only' 'LGPL-2.1-or-later' 'LGPL-3.0-only' 'MIT')
depends=(aurorae breeze glibc iio-sensor-proxy plasma-activities kauth kcmutils kcolorscheme
         kconfig kcoreaddons kcrash kdbusaddons kdeclarative kdecoration kglobalaccel kglobalacceld
         kguiaddons ki18n kidletime kirigami kitemmodels knewstuff knighttime knotifications
         kpackage kquickcharts krunner kscreenlocker kservice ksvg kwayland kwidgetsaddons
         kwindowsystem kxmlgui lcms2 libcanberra libdisplay-info libdrm libei libepoxy libevdev
         libgcc libinput libpipewire libqaccessibilityclient-qt6 libstdc++ libxcb libxcvt
         libxkbcommon mesa milou pipewire-session-manager libplasma qt6-5compat qt6-base
         qt6-declarative qt6-svg qt6-tools systemd-libs vulkan-icd-loader wayland xcb-util-keysyms
         xcb-util-wm)
makedepends=(git cmake ninja extra-cmake-modules python
             qt6-base qt6-declarative qt6-tools qt6-wayland qt6-svg qt6-5compat
             qt6-shadertools qt6-virtualkeyboard libqaccessibilityclient-qt6
             kcompletion kconfig kconfigwidgets kcoreaddons kcrash kdeclarative
             kglobalaccel ki18n kidletime kio knewstuff knotifications kpackage
             kservice ktextwidgets kwidgetsaddons kwindowsystem kxmlgui solid sonnet
             libplasma kdecoration plasma-workspace libkscreen plasma-activities
             breeze
             libx11 libxi libxkbcommon-x11 xcb-util xcb-util-cursor xcb-util-keysyms
             libdisplay-info mesa libcap lcms2 glib2 pipewire wayland-protocols
             libinput libevdev systemd)
provides=("kwin=${pkgver}")
conflicts=(kwin)
replaces=(kwin)
source=("kwin-fusion::git+https://github.com/archledger/kwin.git#tag=v${_upstream}-pf${_pfnum}?signed")
sha256sums=('SKIP')
validpgpkeys=('F35053398E3C80FE20891B82C10B8492BD7F30C6') # Wisbendji Fimerlus (release key)

build() {
  cd kwin-fusion
  cmake -B build -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_INSTALL_LIBEXECDIR=lib \
    -DBUILD_TESTING=OFF \
    -DKDE_INSTALL_USE_QT_SYS_PATHS=ON
  cmake --build build
}

package() {
  cd kwin-fusion
  DESTDIR="$pkgdir" cmake --install build
}
