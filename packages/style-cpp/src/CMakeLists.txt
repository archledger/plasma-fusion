# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later

add_library(plasmafusionstylecore STATIC
    animations.cpp
    animations.h
    config.cpp
    config.h
    paint.cpp
    paint.h
    popup.cpp
    popup.h
    style.cpp
    style.h
)
set_target_properties(plasmafusionstylecore PROPERTIES
    POSITION_INDEPENDENT_CODE ON
)
target_include_directories(plasmafusionstylecore PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
target_link_libraries(plasmafusionstylecore PUBLIC
    Qt6::Core
    Qt6::Gui
    Qt6::Widgets
    KF6::ConfigCore
    KF6::ColorScheme
    KF6::WindowSystem
)

add_library(plasmafusionstyle MODULE
    plugin.cpp
    plugin.h
    plugin.json
)
set_target_properties(plasmafusionstyle PROPERTIES
    PREFIX ""
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin/styles"
)
target_link_libraries(plasmafusionstyle PRIVATE
    plasmafusionstylecore
)

install(TARGETS plasmafusionstyle DESTINATION ${KDE_INSTALL_QTPLUGINDIR}/styles)
