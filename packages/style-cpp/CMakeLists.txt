# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Plasma Fusion Qt 6 widget style plugin (QProxyStyle over Breeze with Fusion fallback).
#
#   cmake -S . -B /tmp/pf-stage2-build/style -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo -DKDE_INSTALL_USE_QT_SYS_PATHS=ON
#   cmake --build /tmp/pf-stage2-build/style
#
# BUILD_TESTING=ON (the default) builds the style CTest suite.
cmake_minimum_required(VERSION 3.22)
project(plasma-fusion-style VERSION 1.0.0 LANGUAGES CXX)

set(QT_MIN_VERSION "6.8.0")
set(KF_MIN_VERSION "6.10.0")

find_package(ECM ${KF_MIN_VERSION} REQUIRED NO_MODULE)
set(CMAKE_MODULE_PATH ${ECM_MODULE_PATH})

include(KDEInstallDirs)
include(KDECMakeSettings)
include(KDECompilerSettings NO_POLICY_SCOPE)
include(FeatureSummary)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 ${QT_MIN_VERSION} REQUIRED COMPONENTS Core Gui Widgets)
find_package(KF6 ${KF_MIN_VERSION} REQUIRED COMPONENTS Config ColorScheme WindowSystem)

add_subdirectory(src)

if(BUILD_TESTING)
    add_subdirectory(tests)
endif()

# The versions this build was made against, for plasma-fusion status and login gate checks.
file(WRITE ${CMAKE_CURRENT_BINARY_DIR}/built-against "kf=${KF6Config_VERSION}\nqt=${Qt6_VERSION}\n")
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/built-against
        DESTINATION ${KDE_INSTALL_DATADIR}/plasma-fusion/built-against RENAME style)

feature_summary(WHAT ALL INCLUDE_QUIET_PACKAGES FATAL_ON_MISSING_REQUIRED_PACKAGES)
