# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Plasma Fusion for Fedora, from one source tarball: the shared part (plasma-fusion: themes,
# widgets, icons, fonts, KWin scripts, setup tools) and the seven compiled parts (-decoration,
# -settings, -navigation, -quicklook, -copytext, -style, -launcherentry) and an optional
# -notifications RPM outside
# the profiles. Copr builds releases through Packit (.packit.yaml); packaging/build-rpm.sh
# builds snapshots of a working tree (rpmbuild --without compiled: the shared part only). Every
# package records nothing in a home directory: each user runs "plasma-fusion setup" in their Plasma
# session (docs/parts/system.md).
#
# The shared part holds no compiled code but is built for each architecture with the compiled parts
# (rpm builds noarch subpackages of an arched package, not the other way round).

%bcond compiled 1
# Without the compiled parts there is nothing to put in debug packages.
%if %{without compiled}
%global debug_package %{nil}
%endif
# The notification applet copy is Plasma 6.8.4's applet, and its build needs that source's floors,
# Qt 6.11 and Plasma 6.8 (packages/notifications-cpp/CMakeLists.txt): Fedora 44 and later have
# them. Fedora 43 (Qt 6.10, Plasma 6.7) builds every other part without the optional package.
%bcond notifications %[0%{?fedora} >= 44]

# The full profile (ADR 0001, docs/adr/0001, docs/full-profile.md). The metapackage builds only
# in the full profile's own Copr project - which passes "--with full" - for the Fedora release
# the pin targets, and only when a release pair has set the pin to the fork tag's exact EVR
# (%%global kwin_full_pin 6.8.2-3.fc44.pf2, for example). The stock repository's builds never
# pass the bcond, so enabling the stock repository never offers a KWin replacement (the stock
# Copr project and the full project are separate). The pin moves only through a release.
%bcond full 0
# Keep the fork tag the same for both releases. Never infer support for a new Fedora.
%if 0%{?fedora} == 44
%global kwin_full_pin 6.8.4-3.fc44.pf4
%elif 0%{?fedora} == 45
%global kwin_full_pin 6.8.4-3.fc45.pf4
%elif %{with full}
%{error:the full profile build supports only Fedora 44 and 45}
%endif
%global build_full 0
# The full profile's own project builds --with full; anything else never emits the metapackage.
# Inside a full build the pin must be set and must target this Fedora release - a wrong-series
# pin is a build error, not a silent skip, because its exact requires could never resolve here.
%if %{with full}
%if "%{?kwin_full_pin}" == ""
%{error:the full profile build needs the kwin pin set (%%global kwin_full_pin <exact fork EVR>)}
%endif
%if "%(echo '%{kwin_full_pin}' | grep -oE "\.fc%{?fedora}\.pf[0-9]+$" || echo mismatch)" == "mismatch"
%{error:the kwin pin '%{kwin_full_pin}' targets another Fedora release; this build is fc%{?fedora}}
%endif
%global build_full 1
# The full project's packages sort above the stock project's builds of the same version (1.fc44.full
# above 1.fc44): both projects build this source package, against different KWins, so a machine
# that switches from the stock profile has its seven moved to the full project's builds, and keeps
# them with both projects enabled (#197). The suffix goes into the dist tag, not after it on the
# Release line: packaging/build-rpm.sh rewrites that line to RELEASE%%{?dist}, and Packit's source
# packages find the dist tag only at its end (the specfile library), so anything after it would be
# dropped by the one and take the dist tag along in the other. %%global expands its body at once,
# so the stock dist tag goes in once (a spec rpm parses a second time, as it does a noarch main
# package, would get it twice: check-full-profile.sh compares the releases). The metapackage's
# exact requires carry the suffix through %%{release}.
%global dist %{?dist}.full
%endif

Name:           plasma-fusion
Version:        0.14.2
Release:        1%{?dist}
Summary:        Plasma Fusion desktop for KDE Plasma 6 (themes, widgets, icons, fonts)

# Code (QML, JavaScript, shell scripts, KWin scripts, C++): GPL-2.0-or-later, with five
# KDE-derived QML files in the lock shell and desktop widget under LGPL-2.0-or-later.
# Artwork and documentation: CC-BY-SA-4.0. Metadata and plain data: CC0-1.0.
# Fonts (Manrope, Space Grotesk): OFL-1.1.
License:        GPL-2.0-or-later AND LGPL-2.0-or-later AND CC-BY-SA-4.0 AND CC0-1.0 AND OFL-1.1
URL:            https://github.com/archledger/plasma-fusion
Source0:        %{url}/archive/v%{version}/%{name}-%{version}.tar.gz

# tools/build.sh renders the artwork: Pillow for the wallpapers and the decoration,
# PySide6 (QtSvg, offscreen) for the wallpaper check and the cursors, NumPy for the boot splash.
BuildRequires:  bash
BuildRequires:  coreutils
BuildRequires:  findutils
BuildRequires:  gettext
BuildRequires:  python3
BuildRequires:  python3-numpy
BuildRequires:  python3-pillow
BuildRequires:  python3-pyside6
BuildRequires:  qt6-linguist
# %%check resolves the icon themes' links into Breeze against the installed Breeze.
BuildRequires:  breeze-icon-theme >= 6.30
%if %{with compiled}
BuildRequires:  cmake >= 3.22
BuildRequires:  extra-cmake-modules
BuildRequires:  gcc-c++
BuildRequires:  ninja-build
BuildRequires:  kf6-rpm-macros
BuildRequires:  qt6-rpm-macros
%if %{build_full}
# The full profile's parts run on the KWin it pins: build them against that KWin (the fork's
# kwin-devel in the full Copr project). cmake(KWin) takes the newest kwin-devel in the build root,
# the distribution's once that is newer than the pin, and a navigation effect built for it would
# stay idle on every full-profile machine (#191). Instead of cmake(KWin), not with it: next to a
# newer kwin-devel the two cannot both have their best candidate, and mock's dnf (best=1) fails.
BuildRequires:  kwin-devel = %{kwin_full_pin}
%else
BuildRequires:  cmake(KWin) >= 6.7
%endif
BuildRequires:  cmake(KDecoration3) >= 6.7
BuildRequires:  cmake(PlasmaActivities)
# The optional notification applet builds against Plasma's own applet libraries. Their CMake
# packages also look for the item models development package.
BuildRequires:  cmake(Plasma)
BuildRequires:  cmake(PlasmaQuick)
BuildRequires:  cmake(PlasmaWaylandProtocols)
BuildRequires:  cmake(LibNotificationManager)
BuildRequires:  kf6-kitemmodels-devel
BuildRequires:  pkgconfig(epoxy)
BuildRequires:  pkgconfig(libarchive)
BuildRequires:  pkgconfig(libdrm)
BuildRequires:  pkgconfig(vulkan)
BuildRequires:  pkgconfig(wayland-client)
BuildRequires:  cmake(Qt6Core)
BuildRequires:  cmake(Qt6Concurrent)
BuildRequires:  cmake(Qt6DBus)
BuildRequires:  cmake(Qt6Gui)
BuildRequires:  cmake(Qt6Network)
BuildRequires:  cmake(Qt6Qml)
BuildRequires:  cmake(Qt6Quick)
BuildRequires:  cmake(Qt6QuickControls2)
BuildRequires:  cmake(Qt6Test)
BuildRequires:  cmake(Qt6Widgets)
BuildRequires:  cmake(KF6ColorScheme)
BuildRequires:  cmake(KF6Config)
BuildRequires:  cmake(KF6ConfigWidgets)
BuildRequires:  cmake(KF6CoreAddons)
BuildRequires:  cmake(KF6DBusAddons)
BuildRequires:  cmake(KF6GlobalAccel)
BuildRequires:  cmake(KF6I18n)
BuildRequires:  cmake(KF6KCMUtils)
BuildRequires:  cmake(KF6KIO)
BuildRequires:  cmake(KF6Notifications)
BuildRequires:  cmake(KF6Package)
BuildRequires:  cmake(KF6Service)
BuildRequires:  cmake(KF6WindowSystem)
BuildRequires:  cmake(LayerShellQt)
BuildRequires:  cmake(ZXing)
%endif

# Plasma 6.7 packages the themes plug into (Global Theme, Plasma style, shells, KWin
# switcher/scripts, Aurorae v2 decoration).
Requires:       plasma-workspace >= 6.7
Requires:       plasma-desktop >= 6.7
Requires:       libplasma >= 6.7
Requires:       kwin >= 6.7
Requires:       aurorae >= 6.7
# The quick settings and the snap script run small commands through Plasma's "executable" source.
Requires:       plasma5support >= 6.7
# The icon themes inherit breeze/breeze-dark and link part of their names to Breeze's files.
Requires:       breeze-icon-theme >= 6.30
Requires:       fonts-filesystem
Requires:       kde-filesystem
Requires:       qt6-qtdeclarative
# tools/device/*.sh and tools/system/*.sh
Requires:       python3
# pkexec for the charge-limit helper
Requires:       polkit
Requires:       /usr/bin/kreadconfig6
Requires:       /usr/bin/kwriteconfig6
Requires:       /usr/bin/busctl
# gdbus: the power tiers' event stream, the dock's tent posture and the login check's notification
Requires:       /usr/bin/gdbus
Requires:       /usr/bin/setpriv
# plasma-fusion-app-icons draws each app's own icon on a Fusion tile: Pillow, and QtSvg (what Plasma
# draws icons with) through PySide6 when installed, else rsvg-convert.
Requires:       python3-pillow
Requires:       (librsvg2-tools or python3-pyside6)
Suggests:       python3-pyside6
# Copy text from the screen in one step (plasma-fusion-copytext): the tesseract command reads the
# area Spectacle captures; without it the key opens Spectacle's own Extract Text.
Recommends:     tesseract
# The ambient wallpaper plays the user's own video through Qt Multimedia's QML module (without it
# the wallpaper keeps the picture), and plasma-fusion wallpaper-video fit encodes with ffmpeg and
# ffprobe: the commands, which Fedora's ffmpeg-free and RPM Fusion's ffmpeg both provide.
Recommends:     qt6-qtmultimedia
Recommends:     /usr/bin/ffmpeg
Recommends:     /usr/bin/ffprobe
# GTK 3/4 colour, font and window-button sync (kde-gtk-config), the Breeze GTK 3/4 base themes
# that plasma-fusion.css layers over (not the breeze-gtk metapackage, which pulls EOL GTK 2),
# and the GTK portal backend serving org.freedesktop.appearance contrast (High Contrast).
Recommends:     kde-gtk-config
Recommends:     breeze-gtk-gtk3
Recommends:     breeze-gtk-gtk4
Recommends:     xdg-desktop-portal-gtk
# The compiled parts of the same build: the window decoration, the settings page, Quick Look,
# copy text's selection overlay, the widget style and dock LauncherEntry support by default, the
# tablet gestures for convertibles.
%if %{with compiled}
Recommends:     %{name}-decoration%{?_isa} = %{version}-%{release}
Recommends:     %{name}-settings%{?_isa} = %{version}-%{release}
Recommends:     %{name}-quicklook%{?_isa} = %{version}-%{release}
Recommends:     %{name}-copytext%{?_isa} = %{version}-%{release}
Recommends:     %{name}-style%{?_isa} = %{version}-%{release}
Recommends:     %{name}-launcherentry%{?_isa} = %{version}-%{release}
Suggests:       %{name}-navigation%{?_isa} = %{version}-%{release}
%endif
# Qt 5 fallback for applications still built against Qt 5 (plasma-fusion-style is Qt 6 only):
# Plasma colour schemes, icons, file dialogs and the Qt 5 Breeze style without pulling Qt 5/KF5
# into pure Qt 6 installs by default.
Suggests:       plasma-integration-qt5
Suggests:       plasma-breeze-qt5
# The design's Code and Notes apps, the terminal whose theme is included, the login screen
# styled by tools/system/greeter-apply.sh (plasma-login-manager or SDDM).
Suggests:       kate
Suggests:       marknote
Suggests:       konsole
Suggests:       plasma-login-manager
# The pen menu's note, whiteboard and mark-up tiles open Xournal++. Suggested only: as a weak
# dependency it brings its own (TeX Live, about 300 MB); plasma-fusion setup --pen installs it
# without them.
Suggests:       xournalpp

%description
Plasma Fusion is a desktop for KDE Plasma 6 built from the Plasma Fusion
design concept, in a dark and a light variant: Global Themes with the desktop
layout and splash screen, color schemes, Plasma styles, icon and cursor
themes, Aurorae window decorations, wallpapers, a top bar, launcher, dock and
quick-settings widgets, a window switcher and KWin scripts, a lock-screen
shell, Konsole and Kate/KWrite color themes and the Manrope and Space Grotesk
fonts.

The package installs these for every user. Each user then runs
"plasma-fusion setup" inside their Plasma session to apply the Global Theme
and the settings a Global Theme cannot carry, and "plasma-fusion update" after
later updates. As root, /usr/share/plasma-fusion/tools/system/greeter-apply.sh
styles the login screen (plasma-login-manager or SDDM).

%if %{build_full}
%package full
Summary:        The Plasma Fusion full profile: the eight packages with the pinned KWin fork
License:        GPL-2.0-or-later
# The exact-EVR requires are the pin (ADR 0001): KWin, the fork packages and Plasma Fusion
# move together in one transaction or not at all. The fork ships in its own Copr project;
# enabling this repository never offers a KWin replacement on its own.
Requires:       plasma-fusion = %{version}-%{release}
Requires:       plasma-fusion-decoration = %{version}-%{release}
Requires:       plasma-fusion-settings = %{version}-%{release}
Requires:       plasma-fusion-navigation = %{version}-%{release}
Requires:       plasma-fusion-quicklook = %{version}-%{release}
Requires:       plasma-fusion-copytext = %{version}-%{release}
Requires:       plasma-fusion-style = %{version}-%{release}
Requires:       plasma-fusion-launcherentry = %{version}-%{release}
Requires:       kwin = %{kwin_full_pin}
Requires:       kwin-common = %{kwin_full_pin}
Requires:       kwin-libs = %{kwin_full_pin}

%description full
The full profile of Plasma Fusion (ADR 0001): the complete desktop with the
maintained KWin fork pinned at one exact version, unlocking the compositor-side
guarantees the stock profile degrades gracefully without. The fork lags
distribution security updates by its weekly integration cadence; users who
cannot accept that use the stock profile.
%endif

%if %{with compiled}
%package decoration
Summary:        Plasma Fusion window decoration for KWin
License:        GPL-2.0-or-later
Requires:       %{name}%{?_isa} = %{version}-%{release}
# Built and tested against KDecoration 6.7. The plugin links only the public libkdecorations3.so.6
# (the soname dependency is generated), not the private library.
Requires:       kdecoration%{?_isa} >= 6.7
Enhances:       kwin

%description decoration
The Plasma Fusion window decoration: a tall title bar with the app icon and
a left-aligned title, round buttons, rounded corners with the window content
clipped, a thin light edge and soft shadows. Square corners and no shadow when
maximized, square inner corners when tiled. In tablet mode the title bar and
its buttons grow to touch size. Button layouts and the snap-layouts trigger on
the maximize button are set on the Plasma Fusion page of System Settings.

%package settings
Summary:        Plasma Fusion settings page for System Settings
License:        GPL-2.0-or-later AND CC-BY-SA-4.0
Requires:       %{name}%{?_isa} = %{version}-%{release}
Requires:       plasma-systemsettings
Requires:       plasma-workspace
Requires:       kf6-kirigami
Requires:       kf6-kcmutils
Requires:       qt6-qtdeclarative
# Owns the hicolor icon directories the logo is installed into.
Requires:       hicolor-icon-theme

%description settings
The Appearance page of the Plasma Fusion desktop as a System Settings module
(Appearance & Style > Plasma Fusion): Light, Dark or Follow sunset style, the
accent color, the window-button layout of the Plasma Fusion window decoration,
dock magnification, the global menu in the top bar and the Overview hot corner;
snap layouts on hold or hover, the glass level, high contrast, reduced motion,
the top bar next to windows and on every screen, desktop icons, what dragging
files does, the battery saving at 10 %, tablet mode, a settings file to export
and import (the page's settings and the panels), and two ways to start over (the
previous desktop look, a fresh Plasma Fusion layout).

%package navigation
Summary:        Plasma Fusion tablet navigation gestures (KWin effect)
License:        GPL-2.0-or-later AND LGPL-2.0-or-later
Requires:       %{name}%{?_isa} = %{version}-%{release}
# Built against KWin's own (not stable) library API. The Plasma Fusion login check turns the
# effect off when the installed KWin differs from the tested version; Copr rebuilds it after every
# KWin update. No exact version pin, so Fedora updates are never blocked.
Requires:       kwin%{?_isa} >= 6.7
Enhances:       kwin

%description navigation
Plasma Fusion's tablet navigation: in tablet posture, swipe up from the bottom
edge to go home, swipe up a little to show the dock, swipe up and hold for the
app switcher (one card per app or split pair, swipe a card up to close it),
or swipe along the bottom edge for the previous app. The app follows the
finger. A key press on a hardware keyboard hides the on-screen keyboard.
Laptop posture keeps KWin's own edges. Derived from Plasma Mobile's task
switcher.

%package quicklook
Summary:        Plasma Fusion Quick Look: preview files without opening them
License:        GPL-2.0-or-later
# The setup gives Quick Look Space in Dolphin; the package works without it (the context menu).
Requires:       %{name}%{?_isa} = %{version}-%{release}
# The viewers' QML modules: the window, PDF pages, sound and video, highlighted text.
Requires:       qt6-qtdeclarative
Requires:       kf6-kirigami
Requires:       kf6-qqc2-desktop-style
Requires:       qt6-qtpdf
Requires:       qt6-qtmultimedia
Requires:       kf6-syntax-highlighting
# Thumbnails of other files (documents, fonts, archives...) and more picture formats.
Recommends:     kio-extras
Recommends:     kf6-kimageformats
Recommends:     qt6-qtimageformats
Recommends:     qt6-qtsvg
Recommends:     dolphin

%description quicklook
Quick Look for the Plasma Fusion desktop: select files in Dolphin and press
Space to see what is in them without opening them - pictures (moving ones
play), PDF documents, streaming archive listings, rendered Markdown (with a
Source toggle), CSV/TSV tables, text and code with its colors, songs and
videos, the size of a folder; any other file shows its thumbnail. The arrow
keys go through the selected files, Enter opens the shown one in its
application, Space or Esc closes the preview. "Quick Look" is in the context
menus of Dolphin and the desktop as well.

%package copytext
Summary:        Plasma Fusion copy text: its own selection overlay
License:        GPL-2.0-or-later
# The helper (plasma-fusion-copytext, in the main package) reads, copies and notifies; this package
# shows the selection at once where Spectacle starts for each capture.
Requires:       %{name}%{?_isa} = %{version}-%{release}
Requires:       qt6-qtdeclarative
Requires:       layer-shell-qt
Requires:       tesseract

%description copytext
The selection overlay of Plasma Fusion's copy text from the screen: the
copy-text button in the top bar, Meta+Shift+T, quick settings or the clipboard
sheet freeze the screen at once with modes for OCR text (with an inline
language selector), Pin-to-Screen floating screenshots, an OKLCH/HEX/RGB
freeze-zoom color picker, and QR/barcode decoding. The session bus starts the
overlay the first time it is used; it then waits for the next capture.
Without this package copy text uses Spectacle's selection.

%package style
Summary:        Plasma Fusion widget style plugin for Qt 6 applications
License:        GPL-2.0-or-later
Requires:       %{name}%{?_isa} = %{version}-%{release}
# QProxyStyle wraps the Qt 6 Breeze style plugin (breeze6.so) at runtime, falling back to Fusion
# when absent.
Requires:       plasma-breeze-qt6%{?_isa}

%description style
The Plasma Fusion Qt 6 widget style plugin (PlasmaFusion): sculpted controls,
contrast-clamped accent shading, smooth transitions, translucent rounded
floating menus and popups with Gaussian shadows, live Glass blur, and tool
tips for Qt Widgets and Kirigami/Qt Quick Controls 2 applications.

%package launcherentry
Summary:        Plasma Fusion Unity LauncherEntry QML module for the dock
License:        GPL-2.0-or-later
Requires:       %{name}%{?_isa} = %{version}-%{release}
Requires:       qt6-qtdeclarative

%description launcherentry
A minimal Qt 6 QML module (org.plasmafusion.launcherentry) that listens on the
session D-Bus for com.canonical.Unity.LauncherEntry.Update signals from any
sender and object path, providing live download progress rings for Chromium
browsers and unread badge counts for Electron apps and PWAs on the Plasma
Fusion dock. Without this package the dock loads without errors and keeps KIO
transfer progress.

%if %{with notifications}
%package notifications
Summary:        Plasma Fusion keyboard shortcuts for notification banners
# Every applet source offering KDE-Accepted-GPL as an alternative also offers GPL-3.0-only.
License:        GPL-3.0-only AND GPL-2.0-or-later AND LGPL-2.0-or-later AND LGPL-2.1-or-later AND CC-BY-SA-4.0
Requires:       %{name}%{?_isa} = %{version}-%{release}
Requires:       /usr/bin/flock
Requires:       /usr/bin/gdbus
Requires:       /usr/bin/rpm

%description notifications
An optional copy of Plasma's notification applet that adds the Focus
notification banner shortcut. It ships unassigned. Plasma Fusion setup
enables the startup check; the normal Plasma applet is used when the
version or load check fails. This package does not replace the stock
plugin or pin Plasma Workspace.
%endif
%endif

%prep
%autosetup -n %{name}-%{version}

%build
# No display: the generators render offscreen and must not start anything in a session.
unset DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS
export QT_QPA_PLATFORM=offscreen
export STAGE="$PWD/_stage"
rm -rf "$STAGE"
bash tools/build.sh
# The Plymouth theme (boot splash and disk unlock) is system-wide only, so it is not in the HOME
# stage. It is shipped as a source for tools/system/plymouth-install.sh, not installed into
# /usr/share/plymouth/themes: installing this package never changes the boot splash.
bash generators/plymouth/build.sh "$PWD/_plymouth/plasma-fusion"
# The SDDM login theme is system-wide only, like the Plymouth theme: it is installed as
# share/sddm/themes/plasmafusion (SDDM reads its themes from there); greeter-apply.sh chooses it.
bash packages/sddm-theme/build.sh "$PWD/_sddm"

%if %{with compiled}
for part in decoration navigation style launcherentry; do
  %cmake -S packages/$part-cpp -B _build/$part -G Ninja -DBUILD_TESTING=OFF -DKDE_INSTALL_USE_QT_SYS_PATHS=ON
  %__cmake --build _build/$part %{?_smp_mflags} --verbose
done
%if %{with notifications}
# The copied applet embeds its QML. Scope the resource time stamp to its source contents so a
# same-day snapshot does not reuse an older QML disk-cache entry.
(
  cd packages/notifications-cpp
  digest=$(find src -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum | sha256sum)
  SOURCE_DATE_EPOCH=$(( 1700000000 + 0x${digest:0:6} ))
  export SOURCE_DATE_EPOCH QT_RCC_SOURCE_DATE_OVERRIDE=$SOURCE_DATE_EPOCH
  %cmake_kf6 -S . -B ../../_build/notifications -G Ninja -DBUILD_TESTING=OFF \
    -DPF_NOTIFICATIONS_PLUGIN_DIR=%{_libdir}/libexec/plasma-fusion/qt6/plugins
  %__cmake --build ../../_build/notifications %{?_smp_mflags} --verbose
)
%endif
# Quick Look's QML is compiled into its program, as the settings page's (below): a stamp derived
# from its sources too.
(
  cd packages/quicklook-cpp
  SOURCE_DATE_EPOCH=$(( 1700000000 + 0x$(cat CMakeLists.txt src/CMakeLists.txt src/*.h src/*.cpp src/qml/*.qml | sha256sum | cut -c1-6) ))
  export SOURCE_DATE_EPOCH QT_RCC_SOURCE_DATE_OVERRIDE=$SOURCE_DATE_EPOCH
  echo "Quick Look QML time stamp: $SOURCE_DATE_EPOCH"
  %cmake_kf6 -S . -B ../../_build/quicklook -G Ninja -DBUILD_TESTING=OFF
  %__cmake --build ../../_build/quicklook %{?_smp_mflags} --verbose
)
# The copy-text overlay's QML is compiled into its program too: the same content-derived stamp. Its
# program goes next to plasma-fusion-copytext, in the helper directory.
(
  cd packages/copytext-cpp
  SOURCE_DATE_EPOCH=$(( 1700000000 + 0x$(cat CMakeLists.txt src/CMakeLists.txt src/*.h src/*.cpp src/qml/*.qml | sha256sum | cut -c1-6) ))
  export SOURCE_DATE_EPOCH QT_RCC_SOURCE_DATE_OVERRIDE=$SOURCE_DATE_EPOCH
  echo "copy text overlay QML time stamp: $SOURCE_DATE_EPOCH"
  %cmake_kf6 -S . -B ../../_build/copytext -G Ninja -DBUILD_TESTING=OFF -DPF_HELPER_DIR=%{_libexecdir}/plasma-fusion
  %__cmake --build ../../_build/copytext %{?_smp_mflags} --verbose
)
# rcc stamps every QML file of the settings page with SOURCE_DATE_EPOCH, and Qt's QML disk cache
# (~/.cache/systemsettings/qmlcache, ~/.cache/kcmshell6/qmlcache) reuses a compiled file whose
# source time stamp is unchanged: two builds from the same day would share the stamp, and an update
# would keep showing the previous page. The stamp is derived from the sources instead: the same
# sources give the same stamp (the build stays reproducible), any change gives a new one.
(
  cd packages/kcm-cpp
  SOURCE_DATE_EPOCH=$(( 1700000000 + 0x$(cat CMakeLists.txt src/CMakeLists.txt src/*.h src/*.cpp src/*.json src/ui/*.qml ../common/*.qml | sha256sum | cut -c1-6) ))
  export SOURCE_DATE_EPOCH QT_RCC_SOURCE_DATE_OVERRIDE=$SOURCE_DATE_EPOCH
  echo "settings page QML time stamp: $SOURCE_DATE_EPOCH"
  %cmake_kf6 -S . -B ../../_build/settings -G Ninja -DBUILD_TESTING=OFF
  %__cmake --build ../../_build/settings %{?_smp_mflags} --verbose
)
%endif

%install
bash packaging/install-tree.sh --stage _stage --plymouth _plymouth/plasma-fusion --sddm _sddm/plasmafusion \
  --destdir %{buildroot} --prefix %{_prefix} --libexecdir %{_libexecdir}
mkdir -p %{buildroot}%{_datadir}/plasma-fusion/built-against
%if %{build_full}
# The full profile's record, read by "plasma-fusion status": the pinned KWin's exact version and
# the fork tag it is built from (6.8.2-3.fc44.pf3 is built from v6.8.2-pf3).
pin='%{kwin_full_pin}'
printf 'kwin=%%s\ntag=v%%s-%%s\n' "$pin" "${pin%%%%-*}" "${pin##*.}" \
  >%{buildroot}%{_datadir}/plasma-fusion/full-profile
%endif
%if %{with compiled}
for part in decoration settings navigation quicklook copytext style launcherentry; do
  DESTDIR=%{buildroot} %__cmake --install _build/$part
done
%if %{with notifications}
DESTDIR=%{buildroot} %__cmake --install _build/notifications
%endif
%endif
# Catalogue .mo files per language for %%files (version seeds the list so -f is never empty even
# if no catalogues are built; po/de/ ships 18 catalogues).
printf '%%s\n' '%{_datadir}/plasma-fusion/version' > locale.files
if [ -d "%{buildroot}%{_datadir}/locale" ]; then
  find "%{buildroot}%{_datadir}/locale" -type f -name '*.mo' | LC_ALL=C sort |
    while IFS= read -r mo; do
      rel=${mo#"%{buildroot}"}
      lang=$(basename "$(dirname "$(dirname "$mo")")")
      printf '%%s\n' "%%lang($lang) $rel" >> locale.files
    done
fi
# Qt's QML disk cache (~/.cache/kwin/qmlcache, ~/.cache/plasmashell/qmlcache, ...) reuses a compiled
# file while the source's time stamp is unchanged, and rpm clamps every time stamp to the
# %%changelog date: two releases built on one day ship equal times. 0.3.0 and 0.3.1 did, and after
# updating, KWin and plasmashell kept running 0.3.0's snap script and dock. Every QML/JS file of every
# package gets a time derived from its content instead, before the clamp date so rpm keeps it: the
# same file gives the same time (reproducible), any change a new one, and an update replaces the
# compiled copies at the next login.
find %{buildroot} -type f \( -name '*.qml' -o -name '*.js' -o -name '*.mjs' -o -name qmldir \) -print0 |
  while IFS= read -r -d '' f; do
    touch -h -d "@$(( ${SOURCE_DATE_EPOCH:-1700000000} - 1 - 0x$(sha256sum "$f" | cut -c1-6) ))" "$f"
  done

%check
# Every symbolic link must resolve, inside the package or (the Breeze hand-back links) in
# breeze-icon-theme, a requirement that is installed on the build host too: look at the
# buildroot with Breeze's two themes linked in for the moment. The links into hicolor and into
# Flatpak's exported icons name the icons of apps that need not be installed (they resolve once the
# app is); the Flatpak ones stay absolute (/var/lib/flatpak is outside the package's tree).
ln -s /usr/share/icons/breeze %{buildroot}%{_datadir}/icons/breeze
ln -s /usr/share/icons/breeze-dark %{buildroot}%{_datadir}/icons/breeze-dark
find %{buildroot} -xtype l -not -path '%{buildroot}%{_datadir}/icons/PlasmaFusion*/hicolor/*' \
  -not -path '%{buildroot}%{_datadir}/icons/PlasmaFusion*/flatpak/*' >broken-links.txt
rm %{buildroot}%{_datadir}/icons/breeze %{buildroot}%{_datadir}/icons/breeze-dark
find %{buildroot} -type l -lname '/*' -not -lname '/var/lib/flatpak/exports/share/icons/hicolor/*' >absolute-links.txt
if [ -s absolute-links.txt ] || [ -s broken-links.txt ]; then
  cat absolute-links.txt broken-links.txt >&2
  exit 1
fi
# The naming table's packages are all there.
for p in plasma/look-and-feel/org.plasmafusion.dark.desktop plasma/look-and-feel/org.plasmafusion.light.desktop \
         plasma/desktoptheme/plasma-fusion-dark plasma/desktoptheme/plasma-fusion-light \
         plasma/plasmoids/org.plasmafusion.appname plasma/plasmoids/org.plasmafusion.clockpill \
         plasma/plasmoids/org.plasmafusion.quicksettings plasma/plasmoids/org.plasmafusion.launcher \
         plasma/plasmoids/org.plasmafusion.dock plasma/plasmoids/org.plasmafusion.pen \
         plasma/plasmoids/org.plasmafusion.dragshelf \
         plasma/plasmoids/org.plasmafusion.livechips \
         plasma/plasmoids/org.plasmafusion.desktop \
         plasma/plasmoids/org.plasmafusion.calendarcard plasma/plasmoids/org.plasmafusion.weathercard \
         plasma/plasmoids/org.plasmafusion.systemcard plasma/plasmoids/org.plasmafusion.meters \
         plasma/shells/org.plasmafusion.lockshell \
         plasma/wallpapers/org.plasmafusion.ambient \
         plasma/layout-templates/org.plasmafusion.panel.topbar plasma/layout-templates/org.plasmafusion.panel.dock \
         kwin/tabbox/org.plasmafusion.switcher kwin/scripts/plasmafusion-snap kwin/scripts/plasmafusion-attach \
         kwin/scripts/plasmafusion-tablet kwin/scripts/plasmafusion-placement \
         kwin/scripts/plasmafusion-workspaces kwin/scripts/plasmafusion-scratchpad \
         kwin/scripts/plasmafusion-presentation; do
  test -s "%{buildroot}%{_datadir}/$p/metadata.json"
done
for t in PlasmaFusion PlasmaFusion-Dark PlasmaFusion-cursors PlasmaFusion-Light-cursors; do
  test -s "%{buildroot}%{_datadir}/icons/$t/index.theme"
done
test -s %{buildroot}%{_datadir}/plasma-fusion/backgrounds/dusk-ridge-dark-login.png
test -s %{buildroot}%{_datadir}/sddm/themes/plasmafusion/metadata.desktop
# What the per-user step takes from the package: the power-tiers unit and program, the pen
# templates, the login check, the top-bar script of the Global Themes, the font fallback.
test -s %{buildroot}%{_datadir}/plasma-fusion/powerfx/plasma-fusion-powerfx.service
test -s %{buildroot}%{_datadir}/plasma-fusion/appicons/plasma-fusion-app-icons.service
for h in powerfx libreoffice charge-limit keyboard-keys app-icons copytext app-pair workspace-set config-write portal-login clipboard-plain gpu-launch dragshelf v4l2-readers camera-kill presentation; do
  test -x %{buildroot}%{_libexecdir}/plasma-fusion/plasma-fusion-$h
done
grep -qF '%{_libexecdir}/plasma-fusion/plasma-fusion-charge-limit</annotate>' \
  %{buildroot}%{_datadir}/polkit-1/actions/org.plasmafusion.charge-limit.policy
test -s %{buildroot}%{_prefix}/lib/systemd/system/plasma-fusion-charge-limit.service
grep -qxF 'ExecStart=%{_libexecdir}/plasma-fusion/plasma-fusion-charge-limit apply' \
  %{buildroot}%{_prefix}/lib/systemd/system/plasma-fusion-charge-limit.service
test -s %{buildroot}%{_prefix}/lib/udev/rules.d/90-plasma-fusion-charge-limit.rules
test -x %{buildroot}%{_prefix}/lib/systemd/system-sleep/plasma-fusion-charge-limit
grep -qF 'exec "%{_libexecdir}/plasma-fusion/plasma-fusion-charge-limit" apply' \
  %{buildroot}%{_prefix}/lib/systemd/system-sleep/plasma-fusion-charge-limit
test -s %{buildroot}%{_datadir}/plasma-fusion/pen/templates/Note.xopp
test -x %{buildroot}%{_datadir}/plasma-fusion/tools/device/gate/plasma-fusion-gate.sh
test -x %{buildroot}%{_datadir}/plasma-fusion/tools/pen/pen-defaults.sh
test -s %{buildroot}%{_datadir}/plasma-fusion/tools/device/previous-theme.py
test -x %{buildroot}%{_datadir}/plasma-fusion/tools/device/profile-io.py
for t in dark light; do
  test -s %{buildroot}%{_datadir}/plasma/look-and-feel/org.plasmafusion.$t.desktop/contents/layouts/ensure-topbars.js
done
test -s %{buildroot}%{_datadir}/plasma-fusion/config/fontconfig/conf.d/60-plasma-fusion-fallback.conf
test -s %{buildroot}%{_datadir}/plasma-fusion/config/systemd/user/plasma-fusion-powerfx.service
test -s %{buildroot}%{_datadir}/kwin/tabbox/org.plasmafusion.switcher/contents/ui/shaders/thumbnail.frag.qsb
test -s %{buildroot}%{_datadir}/kwin/scripts/plasmafusion-snap/contents/ui/ensureTopBars.js
# The command and the version files it reads.
test "$(%{buildroot}%{_bindir}/plasma-fusion version)" = "$(cat VERSION)"
test -s %{buildroot}%{_datadir}/plasma-fusion/tested-plasma.txt
test -s %{buildroot}%{_datadir}/plasma-fusion/items.txt
# Every QML/JS file carries its content-derived time (%%install): a missed one would let Qt keep the
# previous release's compiled copy after an update.
find %{buildroot} -type f \( -name '*.qml' -o -name '*.js' -o -name '*.mjs' -o -name qmldir \) -print0 |
  while IFS= read -r -d '' f; do
    if [ "$(stat -c %Y "$f")" != "$(( ${SOURCE_DATE_EPOCH:-1700000000} - 1 - 0x$(sha256sum "$f" | cut -c1-6) ))" ]; then
      echo "QML/JS time stamp not derived from the content: $f" >&2
      exit 1
    fi
  done
%if %{with compiled}
for part in decoration settings navigation quicklook copytext style launcherentry; do
  test -s %{buildroot}%{_datadir}/plasma-fusion/built-against/$part
done
test -s %{buildroot}%{_qt6_plugindir}/styles/plasmafusionstyle.so
test -s %{buildroot}%{_qt6_qmldir}/org/plasmafusion/launcherentry/qmldir
%if %{with notifications}
test -s %{buildroot}%{_datadir}/plasma-fusion/built-against/notifications
notif_plugin=plasma/applets/org.kde.plasma.notifications.so
test ! -e "%{buildroot}%{_qt6_plugindir}/$notif_plugin"
%{buildroot}%{_libexecdir}/plasma-fusion/plasma-fusion-notifications-check \
  "%{buildroot}%{_libdir}/libexec/plasma-fusion/qt6/plugins/$notif_plugin"
%endif
%if %{build_full}
# The navigation effect is built against the pinned KWin (its BuildRequires): built against
# another, it would stay idle on every full-profile machine.
pinned='%{kwin_full_pin}'
built=$(sed -n 's/^kwin=//p' %{buildroot}%{_datadir}/plasma-fusion/built-against/navigation)
if [ "$built" != "${pinned%%%%-*}" ]; then
  echo "the navigation effect is built against KWin ${built:-?}; the full profile pins ${pinned%%%%-*}" >&2
  exit 1
fi
%endif
# KWin gives the overlay its screen pictures by the desktop file whose Exec= is its program, and the
# session bus starts that program: both point at the installed path.
grep -qx 'Exec=%{_libexecdir}/plasma-fusion/plasma-fusion-copytext-overlay' \
  %{buildroot}%{_kf6_datadir}/applications/org.plasmafusion.copytextoverlay.desktop
grep -qx 'Exec=%{_libexecdir}/plasma-fusion/plasma-fusion-copytext-overlay' \
  %{buildroot}%{_datadir}/dbus-1/services/org.plasmafusion.CopyTextOverlay.service
%endif

%files -f locale.files
%license LICENSES/GPL-2.0-or-later.txt LICENSES/LGPL-2.0-or-later.txt LICENSES/CC-BY-SA-4.0.txt
%license LICENSES/CC0-1.0.txt LICENSES/OFL-1.1.txt
%{_bindir}/plasma-fusion
# Colour schemes (the directory has no owner in Fedora 44)
%dir %{_datadir}/color-schemes
%{_datadir}/color-schemes/PlasmaFusionDark.colors
%{_datadir}/color-schemes/PlasmaFusionLight.colors
%{_datadir}/color-schemes/PlasmaFusionHighContrast.colors
# Global Themes, Plasma styles, widgets, lock-screen shell
%{_datadir}/plasma/look-and-feel/org.plasmafusion.dark.desktop/
%{_datadir}/plasma/look-and-feel/org.plasmafusion.light.desktop/
%{_datadir}/plasma/desktoptheme/plasma-fusion-dark/
%{_datadir}/plasma/desktoptheme/plasma-fusion-light/
# every Plasma Fusion widget (top bar, launcher, dock, quick settings, desktop cards...); the
# check section makes sure the naming table's ones are there
%{_datadir}/plasma/plasmoids/org.plasmafusion.*/
%{_datadir}/plasma/shells/org.plasmafusion.lockshell/
# "Add Panel" entries for the top bar and the dock (the directory belongs to plasma-desktop)
%{_datadir}/plasma/layout-templates/org.plasmafusion.panel.topbar/
%{_datadir}/plasma/layout-templates/org.plasmafusion.panel.dock/
# Icon and cursor themes
%{_datadir}/icons/PlasmaFusion/
%{_datadir}/icons/PlasmaFusion-Dark/
%{_datadir}/icons/PlasmaFusion-cursors/
%{_datadir}/icons/PlasmaFusion-Light-cursors/
# Window decorations (Aurorae v2 reads aurorae/themes in the data directories)
%dir %{_datadir}/aurorae
%dir %{_datadir}/aurorae/themes
%{_datadir}/aurorae/themes/PlasmaFusionDark/
%{_datadir}/aurorae/themes/PlasmaFusionDark-Left/
%{_datadir}/aurorae/themes/PlasmaFusionLight/
%{_datadir}/aurorae/themes/PlasmaFusionLight-Left/
# Wallpapers
%{_datadir}/wallpapers/PlasmaFusion/
%{_datadir}/wallpapers/PlasmaFusion-*/
# The opt-in ambient wallpaper (the scene that settles when the desktop appears): a KPackage
# Plasma/Wallpaper, so it lives under plasma/wallpapers/ rather than wallpapers/ (image packages)
%{_datadir}/plasma/wallpapers/org.plasmafusion.ambient/
# KWin window switcher and scripts (KWin 6.7 reads kwin-wayland/ and kwin/; kpackagetool6
# installs into kwin/)
%dir %{_datadir}/kwin
%dir %{_datadir}/kwin/tabbox
%dir %{_datadir}/kwin/scripts
%{_datadir}/kwin/tabbox/org.plasmafusion.switcher/
%{_datadir}/kwin/scripts/plasmafusion-attach/
%{_datadir}/kwin/scripts/plasmafusion-snap/
%{_datadir}/kwin/scripts/plasmafusion-tablet/
%{_datadir}/kwin/scripts/plasmafusion-placement/
%{_datadir}/kwin/scripts/plasmafusion-workspaces/
%{_datadir}/kwin/scripts/plasmafusion-scratchpad/
%{_datadir}/kwin/scripts/plasmafusion-presentation/
# Konsole colour schemes and profile, Kate/KWrite colour themes
%dir %{_datadir}/konsole
%{_datadir}/konsole/PlasmaFusionDark.colorscheme
%{_datadir}/konsole/PlasmaFusionLight.colorscheme
"%{_datadir}/konsole/Plasma Fusion.profile"
%dir %{_datadir}/org.kde.syntax-highlighting
%dir %{_datadir}/org.kde.syntax-highlighting/themes
"%{_datadir}/org.kde.syntax-highlighting/themes/Plasma Fusion Dark.theme"
"%{_datadir}/org.kde.syntax-highlighting/themes/Plasma Fusion Light.theme"
# Fonts: one static file per weight (fontconfig's file trigger refreshes its cache)
%dir %{_datadir}/fonts/plasma-fusion
%{_datadir}/fonts/plasma-fusion/*.ttf
%license %{_datadir}/fonts/plasma-fusion/OFL-Manrope.txt
%license %{_datadir}/fonts/plasma-fusion/OFL-SpaceGrotesk.txt
# Backgrounds, per-user templates, scripts, version files and documentation
%dir %{_datadir}/plasma-fusion
%dir %{_datadir}/plasma-fusion/built-against
%{_datadir}/plasma-fusion/backgrounds/
%{_datadir}/plasma-fusion/pen/
%{_datadir}/plasma-fusion/powerfx/
%{_datadir}/plasma-fusion/appicons/
%{_datadir}/plasma-fusion/compat/
%{_datadir}/plasma-fusion/config/
%{_datadir}/plasma-fusion/plymouth/
%{_datadir}/sddm/themes/plasmafusion/
%{_datadir}/plasma-fusion/tools/
# %%{_datadir}/plasma-fusion/version is listed via -f locale.files above.
%{_datadir}/plasma-fusion/tested-plasma.txt
%{_datadir}/plasma-fusion/items.txt
%doc %{_datadir}/plasma-fusion/docs/
# The helpers: power tiers (started per user by plasma-fusion setup; nothing is enabled by the
# package), the battery charge limit of the quick settings (pkexec, polkit action
# org.plasmafusion.charge-limit), Esc/Tab/arrows on the on-screen keyboard, the familiar app icons,
# the LibreOffice scale guard, copy text from the screen, the settings writer whose change
# notifications reach the session bus (busctl, required above)
%dir %{_libexecdir}/plasma-fusion
%{_libexecdir}/plasma-fusion/plasma-fusion-powerfx
%{_libexecdir}/plasma-fusion/plasma-fusion-libreoffice
%{_libexecdir}/plasma-fusion/plasma-fusion-charge-limit
%{_libexecdir}/plasma-fusion/plasma-fusion-keyboard-keys
%{_libexecdir}/plasma-fusion/plasma-fusion-app-icons
%{_libexecdir}/plasma-fusion/plasma-fusion-copytext
%{_libexecdir}/plasma-fusion/plasma-fusion-app-pair
%{_libexecdir}/plasma-fusion/plasma-fusion-workspace-set
%{_libexecdir}/plasma-fusion/plasma-fusion-config-write
%{_libexecdir}/plasma-fusion/plasma-fusion-portal-login
%{_libexecdir}/plasma-fusion/plasma-fusion-clipboard-plain
%{_libexecdir}/plasma-fusion/plasma-fusion-gpu-launch
%{_libexecdir}/plasma-fusion/plasma-fusion-dragshelf
%{_libexecdir}/plasma-fusion/plasma-fusion-v4l2-readers
%{_libexecdir}/plasma-fusion/plasma-fusion-camera-kill
%{_libexecdir}/plasma-fusion/plasma-fusion-presentation
%{_datadir}/polkit-1/actions/org.plasmafusion.charge-limit.policy
%{_prefix}/lib/systemd/system/plasma-fusion-charge-limit.service
%{_prefix}/lib/udev/rules.d/90-plasma-fusion-charge-limit.rules
%{_prefix}/lib/systemd/system-sleep/plasma-fusion-charge-limit

%if %{with compiled}
%files decoration
%license LICENSES/GPL-2.0-or-later.txt
%{_qt6_plugindir}/org.kde.kdecoration3/org.plasmafusion.decoration.so
%{_datadir}/plasma-fusion/built-against/decoration

%files settings
%license LICENSES/GPL-2.0-or-later.txt LICENSES/CC-BY-SA-4.0.txt
%{_kf6_qtplugindir}/plasma/kcms/systemsettings/kcm_plasmafusion.so
%{_kf6_datadir}/applications/kcm_plasmafusion.desktop
%{_kf6_datadir}/icons/hicolor/scalable/apps/plasmafusion-logo.svg
%{_datadir}/plasma-fusion/built-against/settings

%files navigation
%license LICENSES/GPL-2.0-or-later.txt LICENSES/LGPL-2.0-or-later.txt
%doc packages/navigation-cpp/README.md
%{_datadir}/kwin/effects/plasmafusion_navigation/
# The module's parent, so that removing the package does not leave it behind
# (packaging/check-owned-dirs.py).
%dir %{_qt6_qmldir}/org/plasmafusion
%{_qt6_qmldir}/org/plasmafusion/navigation/
%{_datadir}/plasma-fusion/built-against/navigation

%files quicklook
%license LICENSES/GPL-2.0-or-later.txt
%{_bindir}/plasma-fusion-quicklook
%{_kf6_datadir}/applications/org.plasmafusion.quicklook.desktop
%{_kf6_datadir}/kio/servicemenus/plasma-fusion-quicklook.desktop
%{_datadir}/plasma-fusion/built-against/quicklook

%files copytext
%license LICENSES/GPL-2.0-or-later.txt
%{_libexecdir}/plasma-fusion/plasma-fusion-copytext-overlay
%{_kf6_datadir}/applications/org.plasmafusion.copytextoverlay.desktop
%{_datadir}/dbus-1/services/org.plasmafusion.CopyTextOverlay.service
%{_datadir}/plasma-fusion/built-against/copytext

%files style
%license LICENSES/GPL-2.0-or-later.txt
%{_qt6_plugindir}/styles/plasmafusionstyle.so
%{_datadir}/plasma-fusion/built-against/style

%files launcherentry
%license LICENSES/GPL-2.0-or-later.txt
%dir %{_qt6_qmldir}/org/plasmafusion
%{_qt6_qmldir}/org/plasmafusion/launcherentry/
%{_datadir}/plasma-fusion/built-against/launcherentry

%if %{with notifications}
%files notifications
%license packages/notifications-cpp/LICENSES/GPL-2.0-or-later.txt packages/notifications-cpp/LICENSES/GPL-3.0-only.txt
%license packages/notifications-cpp/LICENSES/LGPL-2.0-or-later.txt packages/notifications-cpp/LICENSES/LGPL-2.1-or-later.txt
%license LICENSES/CC-BY-SA-4.0.txt
%doc packages/notifications-cpp/README.md
%dir %{_libdir}/libexec
%dir %{_libdir}/libexec/plasma-fusion
%{_libdir}/libexec/plasma-fusion/qt6/
%{_datadir}/plasma-fusion/built-against/notifications
%{_libexecdir}/plasma-fusion/plasma-fusion-notifications-check
%{_libexecdir}/plasma-fusion/plasma-fusion-notifications-select
%{_libexecdir}/plasma-fusion/plasma-fusion-notifications-notify
%{_libexecdir}/plasma-fusion/plasma-fusion-notifications-watch
%{_libexecdir}/plasma-fusion/plasma-fusion-notifications-common.sh
%endif

# A metapackage: the license and the profile's record; the exact-EVR requires are its content.
%if %{build_full}
%files full
%license LICENSES/GPL-2.0-or-later.txt
%{_datadir}/plasma-fusion/full-profile
%endif
%endif

%changelog
* Mon Dec 28 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.14.2-1
- Keep Live Chips in sync with remote logins and capture streams.
- Reuse command names for camera checks and repeated openings of the
  launcher and Quick Settings to limit memory and CPU use in long sessions.

* Sun Dec 27 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.14.1-1
- Offer Full on Fedora 45 with the matching KWin 6.8.4-3.fc45.pf4 build.
- Keep the Fedora 44 pin at 6.8.4-3.fc44.pf4.

* Fri Dec 25 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.14.0-1
- Pin Full to KWin 6.8.4-3.fc44.pf4 for display, custom tile and title bar fixes.
- Restore Master/Stack windows to their slots after maximizing.
- Use the laptop work area when restoring windows opened in tablet mode.

* Tue Dec 22 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.13.0-1
- Report partial Workspace Set opens and retry selected apps.
- Retry incomplete Presentation changes and cover clipboard previews.
- Switch between favorite outputs and pause or resume a Quiet Session.
- Choose files and folders in Drag Shelf and audio tracks in Quick Look.
- Preview settings exports and omit private sections when sharing.
- Fix links in the installed handbook.

* Sat Dec 19 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.12.0-1
- Stock Plasma Wayland shell exclusives: drop-down scratchpad, Always-on-Top
  border and sticky floating toggle, Named Workspace Sets (3+ apps), Wayland
  Drag Shelf, Live Chips 2.0, Global Mic/Camera Kill Switch with Pre-Call
  Check, and One-Click Presentation Privacy Curtain
- Cross-toolkit and Chromium/Steam native integration: Chrome Qt 6 shim/QQC2/
  QSS fidelity, plasma-fusion-launcherentry Unity LauncherEntry D-Bus monitor,
  GTK 3/4 styling parity with LeftCircles CSD sync and portal high-contrast,
  tablet CSD preservation, opt-in --flatpak/--electron-wayland, weak toolkit
  deps, and opt-in Plasma 6.8 Style::Shadow rules for Chromium and Steam
- Per-workspace dynamic tiling polish and P2 layouts: 16 backend fixes,
  SmartGaps, DefaultWorkspaceLayout, AutoFloatApps, ActiveWindowBorder, KCM
  Tiling card, 19-action vim/arrows presets, Clock Pill LayoutGlyph/menu,
  Columns layout, Tile Zoom, Drag-to-Swap, and settlement-gated Layout OSD
- HiDPI and fractional-scale precision: fractional Xcursor sizes, window-DPR
  hairlines and C++ physical-pixel snapping, fwidth thumbnail shaders, 4K
  OLED-dithered boot/startup assets, SDDM/plasmalogin HiDPI sync, and Display
  / HiDPI status diagnostics

* Thu Dec 17 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.11.0-1
- Clipboard & Snippets 2.0 (Snippets tab, offline date/time tokens, plain-text
  strip shortcut Ctrl+Meta+Alt+V, Alt+1..9 quick-pick) and Launcher 2.0
  (category tabs, local KRunner providers, Quick Keys, OS toggles, GPU launch)
- Quick Settings daily ergonomics: configurable popup width (356-560 px) with
  KCM mirror, Bluetooth A2DP lock and codec badge, VPN/WireGuard and Tailscale
  drawer, Airplane Mode, Accessibility/Bedside Grayscale drawer, Force Tablet
  Mode and manual OSK, UPower battery telemetry, and persistent charge limits
- Quick Look archive listing (libarchive), offline Markdown, and CSV/TSV tables;
  CopyText overlay mode strip with Pin-to-Screen, OKLCH color picker, in-process
  ZXing QR/barcode decoding, and persistent OCR language selection
- Login safe-mode ABI gating for plasma-fusion-decoration, v2 JSON profile
  export/import CLI and KCM support, guided dynamic-tiling shortcut presets, and
  Fedora 44 full-profile KWin pin advance to 6.8.4-3.fc44.pf2 (v6.8.4-pf2)

* Tue Dec 15 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.10.0-1
- Full profile on Arch Linux from its signed pacman repository, with
  install.sh --full, update, --full-restore and full-Arch uninstall
- Captive-portal sign-in in Quick Settings Wi-Fi (plasma-fusion-portal-login)
  and active VPN shield indicator in the top-bar status pill
- Tablet navigation KWin build-record check, separate installed vs running
  compositor reporting in status, and KDE Frameworks range checks

* Fri Dec 11 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.9.1-1
- The widget style survives KDE Frameworks updates, and the login notice
  says how it comes back after a Qt update
- Setting changes reach the running session reliably
  (plasma-fusion-config-write); the main package requires gdbus
- The tablet navigation effect loads on Qt 6.12

* Wed Dec 09 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.9.0-1
- The PlasmaFusion widget style in its own package, the decoration, GTK and
  shell surfaces brought to the boards
- The Plasma Fusion Ambient wallpaper, with a video of the user's own
- Master/Stack and Dwindle layouts per desktop on the full profile, which
  moves to the fork's KWin 6.8.4 (v6.8.4-pf1)
- The optional notification applet with keyboard triage (Fedora 44 and
  later), the captive portal note and the translation pipeline

* Tue Nov 17 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.8.1-1
- The full profile on the fork's KWin 6.8.3 (v6.8.3-pf1), which
  install.sh update reaches in one transaction
- A profile choice on a fresh Fedora install; a switch from the stock
  profile replaces the six packages and records the new KWin version
- The full build compiles against the pinned KWin; the window scripts
  treat a destroyed window as gone

* Sat Nov 14 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.8.0-1
- The full profile on Fedora 44: Plasma Fusion with the pinned KWin fork,
  installed with install.sh --full and undone with --full-restore, and
  plasma-fusion status naming the profile
- Dynamic tiling on the full profile: a master-and-stack layout per
  workspace (Plasma Fusion: Tile Workspace)
- No KWin crash when the placement script goes during a tiling session,
  and the Do Not Disturb week label right across the DST change

* Tue Nov 10 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.7.0-1
- Saved app pairs, the free-half app picker and drag-to-side in tablet posture
- Directional window keys, secured Wi-Fi joining and the SDDM login screen
- Boot splash on Arch, Debian, Ubuntu and KDE neon, with a working uninstall
- Window placement fixes, the privacy hover width and copy text no longer stuck

* Sun Oct 18 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.6.0-1
- Copy text from the screen in one step with its own instant selection,
  Quick Look in Dolphin, live chips, snap groups, snap sizes from the
  keyboard and gap-free snapping, window placement memory, dynamic
  workspaces, dock position, size, window count and every screen,
  touchpad gestures, settings export and import, Plasma's notices in the
  island, and Plasma 6.8.0

* Mon Oct 12 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.5.0-1
- Clipboard sheet with Meta+V, editable Quick Settings, notifications
  grouped by app, Do not disturb durations, Power mode chooser, timed
  Keep awake, system meters, launcher Recent and Places, dock transfer
  progress, and Plasma 6.8 lock screen, log-out and snap support; the
  bug-hunt fixes and a faster clipboard sheet

* Fri Oct 09 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.4.0-1
- Stock Plasma parity: Disks & Devices, keep awake and sleep blockers,
  Wi-Fi hotspot, airplane mode and VPN, input and app volume, calendar
  events and world clocks, dock previews, menus and audio, status area
  on every screen, brightness and sound pages; updates replace the
  previous release's QML

* Tue Oct 06 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.3.1-1
- Calendar tiles keep the live date correct after suspend

* Tue Oct 06 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.3.0-1
- Settings module sections for icons and lock/login, greeter wallpaper
  treatment, Calendar tile and dock fixes, Plasma 6.8 support

* Fri Oct 02 2026 Wisbendji Fimerlus <archledger236@gmail.com> - 0.2.0-1
- First release: one package set for Fedora from one source (the shared part
  and the window decoration, settings page and tablet navigation)
