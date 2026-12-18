# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Unit tests (URI normalization, clamping, partial updates, multi-sender lifecycle, caps) and
# live private D-Bus + QML module end-to-end tests.

find_package(Qt6 ${QT_MIN_VERSION} REQUIRED COMPONENTS Test Qml)

add_executable(launcherentry_unit_test launcherentry_unit_test.cpp)
target_link_libraries(launcherentry_unit_test PRIVATE
    launcherentrycore
    Qt6::Test
    Qt6::DBus
)
add_test(NAME launcherentry-unit COMMAND launcherentry_unit_test)
set_tests_properties(launcherentry-unit PROPERTIES
    ENVIRONMENT "QT_QPA_PLATFORM=offscreen"
    TIMEOUT 60
)

find_program(DBUS_RUN_SESSION dbus-run-session)
find_program(TIMEOUT_EXECUTABLE timeout)
if(DBUS_RUN_SESSION)
    # Intentionally does NOT link launcherentrycore: loads the compiled QML plugin directly via
    # QQmlEngine so the test verifies plugin self-containment and avoids ASan ODR collisions.
    add_executable(launcherentry_dbus_test launcherentry_dbus_test.cpp)
    target_compile_definitions(launcherentry_dbus_test PRIVATE
        PF_QML_IMPORT_DIR="${CMAKE_BINARY_DIR}/bin"
    )
    target_link_libraries(launcherentry_dbus_test PRIVATE
        Qt6::Test
        Qt6::DBus
        Qt6::Qml
    )
    add_dependencies(launcherentry_dbus_test plasmafusionlauncherentryplugin)

    if(TIMEOUT_EXECUTABLE)
        add_test(NAME launcherentry-dbus
                 COMMAND ${TIMEOUT_EXECUTABLE} -k 10 60 ${DBUS_RUN_SESSION}
                         --config-file=${CMAKE_CURRENT_SOURCE_DIR}/session-bus.conf
                         -- $<TARGET_FILE:launcherentry_dbus_test>)
    else()
        add_test(NAME launcherentry-dbus
                 COMMAND ${DBUS_RUN_SESSION}
                         --config-file=${CMAKE_CURRENT_SOURCE_DIR}/session-bus.conf
                         -- $<TARGET_FILE:launcherentry_dbus_test>)
    endif()
    set_tests_properties(launcherentry-dbus PROPERTIES
        ENVIRONMENT "QT_QPA_PLATFORM=offscreen"
        TIMEOUT 70
    )
endif()
