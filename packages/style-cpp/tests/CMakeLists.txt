# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Style plugin discovery, base-style fallback, config watcher, palette polarity, and contrast tests.

find_package(Qt6 ${QT_MIN_VERSION} REQUIRED COMPONENTS Test)

add_executable(style_plugin_test style_plugin_test.cpp)
target_compile_definitions(style_plugin_test PRIVATE
    PF_BUILD_PLUGIN_DIR="${CMAKE_BINARY_DIR}/bin"
)
target_link_libraries(style_plugin_test PRIVATE
    plasmafusionstylecore
    Qt6::Test
    Qt6::Widgets
    KF6::ConfigCore
)
add_dependencies(style_plugin_test plasmafusionstyle)

find_program(DBUS_RUN_SESSION dbus-run-session)
find_program(TIMEOUT_EXECUTABLE timeout)
if(DBUS_RUN_SESSION)
    if(TIMEOUT_EXECUTABLE)
        add_test(NAME style-plugin
                 COMMAND ${TIMEOUT_EXECUTABLE} -k 10 120 ${DBUS_RUN_SESSION}
                         --config-file=${CMAKE_CURRENT_SOURCE_DIR}/session-bus.conf
                         -- $<TARGET_FILE:style_plugin_test>)
    else()
        add_test(NAME style-plugin
                 COMMAND ${DBUS_RUN_SESSION}
                         --config-file=${CMAKE_CURRENT_SOURCE_DIR}/session-bus.conf
                         -- $<TARGET_FILE:style_plugin_test>)
    endif()
    set_tests_properties(style-plugin PROPERTIES
        ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_PLUGIN_PATH=${CMAKE_BINARY_DIR}/bin"
        TIMEOUT 130
    )
endif()
