# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Style plugin discovery, control rendering, focus halo, Kirigami QQC2 integration, and animation tests.

find_package(Qt6 ${QT_MIN_VERSION} REQUIRED COMPONENTS Test Qml Quick QuickControls2)

add_executable(style_plugin_test style_plugin_test.cpp)
target_compile_definitions(style_plugin_test PRIVATE
    PF_BUILD_PLUGIN_DIR="${CMAKE_BINARY_DIR}/bin"
    PF_COLOR_SCHEMES_DIR="${CMAKE_CURRENT_SOURCE_DIR}/../../color-schemes"
)
target_link_libraries(style_plugin_test PRIVATE
    plasmafusionstylecore
    Qt6::Test
    Qt6::Widgets
    KF6::ConfigCore
    KF6::ColorScheme
)
add_dependencies(style_plugin_test plasmafusionstyle)

add_executable(controls_render_test controls_render_test.cpp)
target_compile_definitions(controls_render_test PRIVATE
    PF_BUILD_PLUGIN_DIR="${CMAKE_BINARY_DIR}/bin"
    PF_COLOR_SCHEMES_DIR="${CMAKE_CURRENT_SOURCE_DIR}/../../color-schemes"
)
target_link_libraries(controls_render_test PRIVATE
    plasmafusionstylecore
    Qt6::Test
    Qt6::Widgets
    Qt6::Qml
    Qt6::Quick
    Qt6::QuickControls2
    KF6::ConfigCore
    KF6::ColorScheme
)
add_dependencies(controls_render_test plasmafusionstyle)

add_executable(popup_blur_shadow_test popup_blur_shadow_test.cpp)
target_compile_definitions(popup_blur_shadow_test PRIVATE
    PF_BUILD_PLUGIN_DIR="${CMAKE_BINARY_DIR}/bin"
    PF_COLOR_SCHEMES_DIR="${CMAKE_CURRENT_SOURCE_DIR}/../../color-schemes"
)
target_link_libraries(popup_blur_shadow_test PRIVATE
    plasmafusionstylecore
    Qt6::Test
    Qt6::Widgets
    KF6::ConfigCore
    KF6::ColorScheme
    KF6::WindowSystem
)
add_dependencies(popup_blur_shadow_test plasmafusionstyle)

find_program(DBUS_RUN_SESSION dbus-run-session)
find_program(TIMEOUT_EXECUTABLE timeout)
if(DBUS_RUN_SESSION)
    foreach(test_spec
            "style-plugin|style_plugin_test|"
            "controls-render|controls_render_test|QT_QUICK_CONTROLS_STYLE=org.kde.desktop"
            "popup-blur-shadow|popup_blur_shadow_test|")
        string(REPLACE "|" ";" spec_parts "${test_spec}")
        list(GET spec_parts 0 test_name)
        list(GET spec_parts 1 test_target)
        list(GET spec_parts 2 extra_env)

        if(TIMEOUT_EXECUTABLE)
            add_test(NAME ${test_name}
                     COMMAND ${TIMEOUT_EXECUTABLE} -k 10 120 ${DBUS_RUN_SESSION}
                             --config-file=${CMAKE_CURRENT_SOURCE_DIR}/session-bus.conf
                             -- $<TARGET_FILE:${test_target}>)
        else()
            add_test(NAME ${test_name}
                     COMMAND ${DBUS_RUN_SESSION}
                             --config-file=${CMAKE_CURRENT_SOURCE_DIR}/session-bus.conf
                             -- $<TARGET_FILE:${test_target}>)
        endif()

        set(test_env "QT_QPA_PLATFORM=offscreen;QT_PLUGIN_PATH=${CMAKE_BINARY_DIR}/bin")
        if(NOT extra_env STREQUAL "")
            list(APPEND test_env "${extra_env}")
        endif()
        set_tests_properties(${test_name} PROPERTIES
            ENVIRONMENT "${test_env}"
            TIMEOUT 130
        )
    endforeach()
endif()
