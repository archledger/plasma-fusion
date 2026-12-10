// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
// Fixture for tools/checks/qml-compile.sh with Qt 6.12 or later: "expect: RULE" marks the line the
// check must report. Qt 6.12.0's compiler rejects a typed parameter that a default reads ("Type
// annotations on default parameters are not supported."); Qt 6.11 accepted it. The navigation
// effect's TaskList.setTaskOffsetValue had this shape (#285). Not a working component.
import QtQuick

Item {
    function offset(value: int, immediately = false, easing = (value != 0) ? 1 : 2): void { // expect: qml-compile
    }
}
