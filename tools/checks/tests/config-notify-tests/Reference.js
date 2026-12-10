// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Fixture of config-notify-lint.py --tests (tools/checks/tests/run.sh): the lines with an expect
// comment must be reported, no other line. Not a program to run.
"use strict";

// config-notify-lint: reference begin (the fallback's writer, as command() runs it)
const fallback = ["kwriteconfig6", "--notify"];
// config-notify-lint: reference end
const writer = ["kwriteconfig6", "--notify"]; // expect: notify-writer
const marker = "// config-notify-lint: reference begin";
const again = ["kwriteconfig6", "--notify"]; // expect: notify-writer
module.exports = { fallback, writer, marker, again };
