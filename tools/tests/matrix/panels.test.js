// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

function script(file, marker) {
    const source = fs.readFileSync(path.join(__dirname, "../../..", file), "utf8");
    const start = source.indexOf(marker);
    assert.notEqual(start, -1, marker);
    const body = source.slice(start);
    return file.endsWith(".py") ? body.split('"""')[1] : body.match(/<<'?JS'?.*?\n([\s\S]*?)\nJS\n/)[1];
}

function read(js, screenCount = 1, type = "org.plasmafusion.appname") {
    const widget = {id: 9, type, geometry: {x: 0, y: 0, width: 40, height: 30}, readConfig: () => "pinned"};
    const top = {id: 10, screen: 0, location: "top", height: 34, length: 800, opacity: "opaque",
        hiding: "normal", widgetIds: [9], widgets: name => !name || name === type ? [widget] : []};
    const second = {...top, id: 11, screen: 1};
    const gone = {...top, id: 12, screen: -1};
    for (const panel of [gone, second]) {
        if (panel.screen >= 0 && panel.screen < screenCount) continue;
        for (const key of ["height", "length", "offset", "floating", "hiding", "lengthMode", "alignment", "opacity"]) {
            Object.defineProperty(panel, key, {get() { throw Error(`detached panel ${panel.id}.${key}`); }});
        }
    }
    let output;
    vm.runInNewContext(js, {screenCount, screenGeometry: () => ({width: 800, height: 600}),
        panels: () => [gone, second, top], desktops: () => [], print: value => { output = value; }});
    return output;
}

test("M10L and M23 keep detached IDs and measure every attached panel after replug", () => {
    const js = script("tools/tests/matrix/mx.py", "LAYOUT_JS =");
    for (const count of [2, 1, 2]) {
        const state = JSON.parse(read(js, count));
        const missing = [{id: 12, screen: -1}];
        if (count === 1) missing.push({id: 11, screen: 1});
        assert.deepEqual(state.disconnected, missing);
        assert.deepEqual(state.panels.map(p => [p.screen, p.height, p.length, p.widgets[0].w]),
            count === 1 ? [[0, 34, 800, 40]] : [[1, 34, 800, 40], [0, 34, 800, 40]]);
    }
});

test("M23 counts only attached bars", () => {
    const js = script("packages/kwin/tests/vsession/scenario-kwin2-b.sh", "bars() {");
    assert.equal(read(js), "screens 1 panels 0:top:34:1");
    assert.equal(read(js, 2), "screens 2 panels 1:top:34:1 0:top:34:1");
});

test("icon upgrade keeps widget inventories even without a panel view", () => {
    const js = script("tools/tests/icons/icons.py", "STATE_JS =");
    const {panels} = JSON.parse(read(js, 1, "org.plasmafusion.dock"));
    assert.deepEqual(panels.map(p => p.height), [null, null, 34]);
    assert(panels.every(p => p.widgets[0] === "org.plasmafusion.dock" && p.pins === "pinned"));
});

for (const [file, marker, expected, type] of [
    ["scenario-docksize", "dock_height() {", "34", "org.plasmafusion.dock"],
    ["scenario-island", "top_hiding() {", "normal"],
    ["session-common", "popacity() {", "opaque"],
    ["session-common", 'echo "widgets: $(evaljs', "panel 10 screen 0 top opacity=opaque"],
]) {
    test(`settings diagnostic: ${marker}`, () => {
        const js = script(`packages/kcm-cpp/tests/${file}.sh`, marker).replace("$1", "top");
        assert.equal(read(js, 1, type), expected);
    });
}
