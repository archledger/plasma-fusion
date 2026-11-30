// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/ui/code/handle.js (not installed): when a desktop card puts its edit handle
// back. It does so while the desktop is being edited, but not while the card is leaving for another
// containment: the move closes the handle (cancelEdit) so the drag image is taken without it, and a
// handle put back before the grab would show in that image.
// Run: node tests/handle.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");
const file = path.join(__dirname, "..", "contents", "ui", "code", "handle.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });
const { keepHandle } = globalThis;

// (card's own edit mode, layout's, corona's, leaving)
assert.strictEqual(keepHandle(false, true, true, false), true, "closed while editing: put back");
assert.strictEqual(keepHandle(true, true, true, false), false, "already open: nothing to do");
assert.strictEqual(keepHandle(false, false, true, false), false, "layout not editing");
assert.strictEqual(keepHandle(false, true, false, false), false, "desktop left edit mode");
assert.strictEqual(keepHandle(false, true, true, true), false, "leaving for another containment: stays closed");
assert.strictEqual(keepHandle(false, false, false, true), false, "leaving, not editing");

// The containment asks with the card's leaving state, and the move sets it before cancelEdit().
const qml = fs.readFileSync(path.join(__dirname, "..", "contents", "ui", "main.qml"), "utf8");
assert.match(qml, /Handle\.keepHandle\(appletContainer\.editMode, appletsLayout\.editMode,\s*Plasmoid\.containment\.corona\.editMode, appletContainer\.leaving\)/,
             "keepHandleWhileEditing uses keepHandle with the leaving state");
const drag = qml.slice(qml.indexOf("onUserDrag:"));
assert.ok(drag.indexOf("leaving = true") >= 0 && drag.indexOf("leaving = true") < drag.indexOf("cancelEdit()"),
          "the move marks the card as leaving before it closes the handle");
const finished = qml.slice(qml.indexOf("Drag.onDragFinished:"), qml.indexOf("onUserDrag:"));
assert.ok(finished.includes("leaving = false"), "a finished or cancelled drag clears it");

console.log("handle.test.js: all passed");
