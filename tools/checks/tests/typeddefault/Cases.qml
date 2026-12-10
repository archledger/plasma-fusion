// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
// Fixture for tools/checks/typed-default-lint.py: "expect: RULE" marks each line the lint must
// report; every other line must stay silent. Each block below is one case: compiled alone in an
// Item with the two properties, Qt 6.12's QML compiler rejects every reported one with "Type
// annotations on default parameters are not supported." and compiles every silent one.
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

    // Spread is a read, in an array and in a call.
    function spread(items: int, copy = [...items]) { // expect: typed-default
    }

    function spreadCall(items: int, most = Math.max(...items)) { // expect: typed-default
    }

    // A shorthand property is a read.
    function shorthand(value: int, options = ({ value })) { // expect: typed-default
    }

    // A read inside a nested function counts.
    function nested(value: int, later = () => value) { // expect: typed-default
    }

    // Division reads the parameter; a regular expression's `)` does not end the list.
    function divided(value: int, half = value / 2) { // expect: typed-default
    }

    function afterRegex(pattern = /\)/, count: int = 1) { // expect: typed-default
    }

    // After a postfix ++ or --, a `/` divides.
    function postfix(value: int, i = 0, x = i++ / value / 2) { // expect: typed-default
    }

    function postfixDown(value: int, i = 0, x = i-- / value / 2) { // expect: typed-default
    }

    // A nested function that reads the name, through its own parameter or a default of it.
    function arrowRead(value: int, later = (value) => value) { // expect: typed-default
    }

    function arrowDefault(value: int, later = (x = value) => x) { // expect: typed-default
    }

    // Methods written without `function`, in an object literal and in a class.
    property var literal: ({ m(count: int = 1) { return count; } }) // expect: typed-default

    property var kind: class { m(a: int, b = a) { return b; } } // expect: typed-default

    property var typedOnly: ({ m(a: int) { return a; } })

    // An anonymous function in a binding.
    property var handler: function(value: int, fallback = value) { // expect: typed-default
        return fallback;
    }

    // Defaults that read a property, a member or nothing typed: compiled as before.
    function fromProperty(value: int, easing = base) {
    }

    function member(value: int, easing = other.value) {
    }

    function parenMember(value: int, easing = (other).value) {
    }

    function optionalMember(value: int, easing = other?.value) {
    }

    function untyped(value, easing = (value != 0) ? 1 : 2) {
    }

    function inString(value: int, label = "value") {
    }

    // Qt 6.12.1 does not count a name in a template literal's substitution, nor in a regular
    // expression.
    function inTemplate(value: int, label = `${value}`) {
    }

    function inRegex(value: int, pattern = /value/) {
    }

    function returnOnly(value, easing = value): int {
        return easing;
    }

    // An object literal's key is not a read of the parameter.
    function literalKey(value: int, options = ({ value: 1 })) {
    }

    // A name that a nested function only declares is not a read: its parameter, its name, a
    // variable, a destructured parameter, a caught exception.
    function boundParameter(value: int, later = function(value) {}) {
    }

    function boundName(value: int, later = function value() {}) {
    }

    function boundArrow(value: int, later = (value) => 1) {
    }

    function boundBareArrow(value: int, later = value => 1) {
    }

    function boundVariable(value: int, later = function() { var value = 1; }) {
    }

    function boundSecondVariable(value: int, later = function() { let a = 1, value = 2; }) {
    }

    function boundPattern(value: int, later = ({ value }) => 1) {
    }

    function boundCatch(value: int, later = function() { try {} catch (value) {} }) {
    }

    // An object literal's or a class's method name and parameters are not reads either, nor a
    // class's name.
    function methodName(value: int, options = ({ value() { return 1; } })) {
    }

    function getterName(value: int, options = ({ get value() { return 1; } })) {
    }

    function methodParameter(value: int, options = ({ m(value) { return 1; } })) {
    }

    function classMethodParameter(value: int, kind = class { m(value) {} }) {
    }

    function classSecondMethod(value: int, kind = class { a() {} value() {} }) {
    }

    function classSecondParameter(value: int, kind = class { a() {} b(value) {} }) {
    }

    function className(value: int, kind = class value {}) {
    }

    // A method that reads the name, in its body or a default, and a statement that reads it.
    function methodReads(value: int, options = ({ m(x) { return value; } })) { // expect: typed-default
    }

    function methodDefault(value: int, options = ({ m(x = value) { return x; } })) { // expect: typed-default
    }

    function conditionReads(value: int, later = function() { if (value) {} }) { // expect: typed-default
    }

    function loopReads(value: int, later = function() { while (value) {} }) { // expect: typed-default
    }

    // A rest parameter (it cannot be typed) next to a typed one that nothing reads.
    function rest(value: int, ...more) {
    }

    // A rejected signature in a comment or a string is not code:
    // function commented(value: int, easing = value) {}
    property string quoted: "function quoted(value: int, easing = value) {}"

    // The fixed navigation function: the default computed in the body.
    function fixed(value: int, immediately = false, easing = undefined): void {
        if (easing === undefined) {
            easing = (value != 0) ? 1 : 2;
        }
    }
}
