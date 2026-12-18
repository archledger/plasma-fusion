# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Plasma Fusion Unity LauncherEntry QML module (org.plasmafusion.launcherentry): listens on the
# session D-Bus for com.canonical.Unity.LauncherEntry.Update signals from any sender and object
# path (Chrome/Chromium/Brave/Edge download progress, Electron/Discord/Slack/PWA unread badges)
# and exposes sanitized per-desktop-id state to org.plasmafusion.dock. Links only public Qt 6
# modules (Core, DBus, Qml) with zero private Plasma or KWin headers.
#
#   cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo -DKDE_INSTALL_USE_QT_SYS_PATHS=ON
#   cmake --build build
cmake_minimum_required(VERSION 3.22)
project(plasma-fusion-launcherentry VERSION 1.0.0 LANGUAGES CXX)

set(QT_MIN_VERSION "6.8.0")
set(KF_MIN_VERSION "6.10.0")

find_package(ECM ${KF_MIN_VERSION} REQUIRED NO_MODULE)
set(CMAKE_MODULE_PATH ${ECM_MODULE_PATH})

include(KDEInstallDirs)
include(KDECMakeSettings)
include(KDECompilerSettings NO_POLICY_SCOPE)
include(ECMQmlModule)
include(FeatureSummary)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 ${QT_MIN_VERSION} REQUIRED COMPONENTS Core DBus Qml)

add_subdirectory(src)

if(BUILD_TESTING)
    add_subdirectory(tests)
endif()

# The Qt version this build was made against, for plasma-fusion status.
file(WRITE ${CMAKE_CURRENT_BINARY_DIR}/built-against "qt=${Qt6_VERSION}\n")
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/built-against
        DESTINATION ${KDE_INSTALL_DATADIR}/plasma-fusion/built-against RENAME launcherentry)

feature_summary(WHAT ALL INCLUDE_QUIET_PACKAGES FATAL_ON_MISSING_REQUIRED_PACKAGES)
