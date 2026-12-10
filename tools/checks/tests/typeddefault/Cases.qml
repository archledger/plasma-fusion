// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
// Fixture for tools/checks/typed-default-lint.py: "expect: RULE" marks each line the lint must
// report; every other line must stay silent. Each reported function is one Qt 6.12's QML
// compiler rejects with "Type annotations on default parameters are not supported."; each silent
// one compiles there.
import QtQuick

Item {
    id: root

    property int base: 0
    property QtObject other: null

    // The navigation effect's TaskList.setTaskOffsetValue (2026-12-10): a typed parameter that a
    // later default reads.
    function offset(value: int, immediately = false, easing = (value != 0) ? 1 : 2): void { // expect: typed-default
    }
    // A typed parameter with a default of its own.
    function ownDefault(count: int = 1) { // expect: typed-default
    }
    // Read by an earlier parameter's default: the reference does not have to come after it.
    function forward(first = second, second: int) { // expect: typed-default
    }
    // Over several lines: the finding is on the typed parameter's line.
    function multiline(flag = false,
                       amount: real, // expect: typed-default
                       scaled = amount * 2) {
    }

    // Defaults that read a property, a member or nothing typed: compiled as before.
    function fromProperty(value: int, easing = base) {
    }
    function member(value: int, easing = other.value) {
    }
    function untyped(value, easing = (value != 0) ? 1 : 2) {
    }
    function constants(value: int, immediately = false, easing = undefined): void {
    }
    function inString(value: int, label = "value") {
    }
    function returnOnly(value, easing = value): int {
        return easing;
    }
    // An object literal's key is not a read of the parameter.
    function literalKey(value: int, options = ({ value: 1 })) {
    }
    // The fixed navigation function: the default computed in the body.
    function fixed(value: int, immediately = false, easing = undefined): void {
        if (easing === undefined) {
            easing = (value != 0) ? 1 : 2;
        }
    }
}
