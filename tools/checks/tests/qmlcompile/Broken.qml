// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
// Fixture for tools/checks/qml-compile.sh: "expect: RULE" marks the line the check must report.
// A syntax error every Qt rejects. Not a working component.
import QtQuick

Item {
    function sum(a) {
        return a +; // expect: qml-compile
    }
}
