// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
// Fixture for tools/checks/qml-compile.sh: a Node test (*.test.js) is not loaded by QML and is
// skipped. Its CommonJS shape and object spread would not compile as a QML JavaScript file.
const assert = require("node:assert");
const merged = { ...{ a: 1 }, b: 2 };
assert.strictEqual(merged.a, 1);
