// SPDX-FileCopyrightText: 2027 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

"use strict";
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const vm = require("vm");

// Exercise the dock's arithmetic with mock delegates. Count slot reads independently of CPU speed.
const qml = fs.readFileSync(path.join(__dirname, "../contents/ui/main.qml"), "utf8");
const update = qml.match(/function updateMagnification\(\): void \{([\s\S]*?)\n    \}/)[1]
    .replace(" as TaskItem", "");
let reads = 0;
const slots = ["start", "task", "task", "task", "trash"].map((kind, i) =>
    ({ kind, row: i - 1, c: 24 + 56 * i }));
const tasks = [{}, {}, {}];
let hovered;
const dock = vm.createContext({
    rest: {
        slots: new Proxy(slots, { get(target, key) {
            if (key !== "length") ++reads;
            return target[key];
        } }),
        taskTile: 48, taskW: [48, 48, 48], radius: 56 / Math.sqrt(4 / 7),
        firstTask: 56, lastTask: 216, cFirst: 24, cLast: 248, maxDc: 56,
    },
    Plasmoid: { configuration: { debugHoverIndex: -1 } },
    debugPointer: false, hoverHandler: { hovered: true }, pointerOverTasks: false,
    pendingX: 136, pendingY: 38, tile: 48, bottomPad: 14, gap: 8, zoomSize: 62, zoom: 1,
    taskRepeater: { itemAt: i => tasks[i] }, mag: {}, sameOffsets: () => false,
    setFixedHover: () => {}, setTaskHover: row => { hovered = row; },
});
vm.runInContext(`(function() {${update}})()`, dock);
assert.strictEqual(hovered, 1);
// The 3 px gap floor caps 6 + 14 + 6 px of growth at 20 across four gaps.
for (const [i, task] of tasks.entries()) {
    assert(Math.abs(task.grow - [6, 14, 6][i] * 20 / 26) < 1e-10);
    assert(Math.abs(task.shift - (i - 1) * (5 - 60 / 26)) < 1e-10);
}
assert.strictEqual(dock.mag.fixed.start, 0);
assert(Math.abs(dock.mag.fixed.trash) < 1e-10);
assert(reads <= 2 * slots.length, `expected at most two slot passes, got ${reads} reads`);
