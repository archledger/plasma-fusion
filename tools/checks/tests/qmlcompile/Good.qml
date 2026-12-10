// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
// Fixture for tools/checks/qml-compile.sh: compiles with every Qt, so nothing is reported.
import QtQuick

Item {
    property int base: 0

    // Typed parameters without defaults, and a default without types: accepted everywhere.
    function offset(value: int, immediately: bool): void {
    }

    function untyped(value, easing = (value != 0) ? 1 : 2) {
        return easing + base;
    }
}
