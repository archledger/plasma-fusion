# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later

ecm_add_qml_module(plasmafusionlauncherentryplugin
    URI org.plasmafusion.launcherentry
    VERSION 1.0
    GENERATE_PLUGIN_SOURCE
    DEPENDENCIES QtCore
)
target_sources(plasmafusionlauncherentryplugin PRIVATE
    launcherentrymonitor.cpp
    launcherentrymonitor.h
)
target_include_directories(plasmafusionlauncherentryplugin PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
target_link_libraries(plasmafusionlauncherentryplugin PRIVATE
    Qt6::Core
    Qt6::DBus
    Qt6::Qml
)
ecm_finalize_qml_module(plasmafusionlauncherentryplugin)

if(BUILD_TESTING)
    add_library(launcherentrycore STATIC
        launcherentrymonitor.cpp
        launcherentrymonitor.h
    )
    target_include_directories(launcherentrycore PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
    target_link_libraries(launcherentrycore PUBLIC
        Qt6::Core
        Qt6::DBus
        Qt6::Qml
    )
endif()
