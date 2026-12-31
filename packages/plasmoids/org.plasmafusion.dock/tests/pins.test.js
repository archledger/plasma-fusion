// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/pins.js (not installed). Run: node tests/pins.test.js
// The Ubuntu 2026-10-03 case: with no browser installed, preferred://browser resolves to Kate
// (text/html falls back to its text/plain subclass) and duplicated the explicit Kate pin.
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

// pins.js runs as a script of its own named by its file URL, so V8's coverage (node --test
// --experimental-test-coverage, tools/tests/coverage.sh) maps it to the file. The QML-only
// ".pragma library" line becomes spaces of the same length, which keeps every offset; the
// library's top-level names become globals of this test.
const file = path.join(__dirname, "..", "contents", "code", "pins.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });
const hiddenDuplicates = globalThis.hiddenDuplicates;
const isRolePin = globalThis.isRolePin;
const appLauncherUrl = globalThis.appLauncherUrl;
const pinIndexes = globalThis.pinIndexes;
assert.notStrictEqual(hiddenDuplicates, undefined, "pins.js does not define hiddenDuplicates");
assert.notStrictEqual(isRolePin, undefined, "pins.js does not define isRolePin");

// A preferred:// pin is a role pin, activities prefix or not; an applications: pin is not.
assert.strictEqual(isRolePin("preferred://browser"), true);
assert.strictEqual(isRolePin("preferred://mailer"), true);
assert.strictEqual(isRolePin("applications:org.kde.kate.desktop"), false);
assert.strictEqual(isRolePin("file:///home/pf/bin/thing.desktop"), false);
assert.strictEqual(isRolePin("[00000000-0000-0000-0000-000000000000]\npreferred://browser"), true);
assert.strictEqual(isRolePin("[abc,def]\napplications:org.kde.kate.desktop"), false);
assert.strictEqual(isRolePin(""), false);
assert.strictEqual(isRolePin(undefined), false);

const rows = (spec) => spec.map(([app, rolePin]) => ({ app: app, rolePin: rolePin }));

// The reproduced defect: the same app pinned twice, once as a preferred:// role pin and once
// explicitly. The role pin's row is hidden, whatever the order.
assert.deepStrictEqual(hiddenDuplicates(rows([
    ["org.kde.dolphin", false], ["org.kde.kate", true], ["org.kde.konsole", false],
    ["org.kde.kontact", false], ["org.kde.kate", false], ["org.kde.elisa", false],
    ["org.kde.gwenview", false], ["org.kde.merkuro.calendar", false], ["org.kde.systemsettings", false],
])), [1], "the preferred://browser row duplicating Kate is hidden");
assert.deepStrictEqual(hiddenDuplicates(rows([["org.kde.kate", true], ["org.kde.kate", false]])), [0]);
assert.deepStrictEqual(hiddenDuplicates(rows([["org.kde.kate", false], ["org.kde.kate", true]])), [1]);

// Rows of the same kind keep the first.
assert.deepStrictEqual(hiddenDuplicates(rows([["org.kde.kate", true], ["org.kde.kate", true]])), [1]);
assert.deepStrictEqual(hiddenDuplicates(rows([["org.kde.kate", false], ["org.kde.kate", false]])), [1]);

// Three of one app: the explicit pin survives, the other two rows go.
assert.deepStrictEqual(hiddenDuplicates(rows([
    ["org.kde.kate", true], ["org.kde.kate", false], ["org.kde.kate", false],
])), [0, 2]);

// Two role pins resolving to the same app (browser and mailer both opening Thunderbird).
assert.deepStrictEqual(hiddenDuplicates(rows([
    ["org.mozilla.Thunderbird", true], ["org.mozilla.Thunderbird", true], ["org.kde.kate", false],
])), [1]);

// Distinct apps are all kept, and so are rows without an app (missing launchers are the
// caller's business).
assert.deepStrictEqual(hiddenDuplicates(rows([
    ["org.kde.dolphin", false], ["org.mozilla.firefox", true], ["", true], ["", false],
    ["org.kde.konsole", false], ["", true],
])), []);
assert.deepStrictEqual(hiddenDuplicates(rows([])), []);


// appLauncherUrl(): one applications: scheme whether the launcher's id has it or not
assert.strictEqual(appLauncherUrl("org.kde.dolphin.desktop"), "applications:org.kde.dolphin.desktop", "plain desktop id");
assert.strictEqual(appLauncherUrl("applications:org.kde.dolphin.desktop"), "applications:org.kde.dolphin.desktop", "id with the scheme (pinned entries, Plasma 6.8)");
assert.strictEqual(appLauncherUrl("file:///home/pf/bin/thing.desktop"), "file:///home/pf/bin/thing.desktop", "a file-backed launcher keeps its URL");

// pinIndexes(): the pin each row comes from. Grouped, one row per pin (a running app's window in
// its launcher's place); ungrouped (the dock's "Group an app's windows" off), each window is a
// row and a pinned app's windows share its pin, so the next pin's role-pin test reads its own
// entry (with a row per window it read Konsole's second window as the next pin).
const D = "applications:org.kde.dolphin.desktop", F = "applications:firefox.desktop", K = "applications:org.kde.konsole.desktop";
const win = (url) => ({ pinned: true, launcher: false, url });
const pin = (url) => ({ pinned: true, launcher: true, url });
const other = (url) => ({ pinned: false, launcher: false, url });
assert.deepStrictEqual(pinIndexes([win(D), pin(F), win(K), pin("applications:org.kde.kmail2.desktop"), other("applications:org.kde.kcalc.desktop")]),
    [0, 1, 2, 3, -1], "grouped: one row per pin, the others -1");
assert.deepStrictEqual(pinIndexes([win(D), win(K), win(K), pin(F), other("applications:org.kde.kcalc.desktop"), other("applications:org.kde.kcalc.desktop")]),
    [0, 1, 1, 2, -1, -1], "ungrouped: Konsole's two windows share its pin");
assert.deepStrictEqual(pinIndexes([pin(D), pin(D)]), [0, 1], "two launchers are two pins, even of one app (the duplicate rule hides one)");
assert.deepStrictEqual(pinIndexes([win(""), win("")]), [0, 1], "rows without a URL are not merged");
assert.deepStrictEqual(pinIndexes([]), []);

// Run the dock's scan with a counting task model. A role pin duplicates Kate, one launcher
// is missing, and only the first of two unpinned windows fits the tablet recents limit.
const main = fs.readFileSync(path.join(__dirname, "..", "contents", "ui", "main.qml"), "utf8");
const scan = main.match(/^    function (?:role|isMissingLauncher|rescan|sameList)\(.*?^    }/gms)
    .join("\n").replace(/: (?:int|var|bool|void)\b/g, "");
const apps = ["", "kate", "kate", null, null];
const urls = ["applications:missing.desktop", "applications:kate.desktop", "applications:kate.desktop", D, K];
const launcherList = [urls[0], "preferred://browser", urls[2]];
let reads = 0, visibleWrites = 0, pinnedWrites = 0;
let visible = [], pinned = [];
const context = {
    Pins: { pinIndexes, hiddenDuplicates, isRolePin },
    TaskManager: { AbstractTasksModel: { IsLauncher: 0, LauncherUrlWithoutIcon: 1, AppId: 2 } },
    tasksModel: {
        count: apps.length, launcherList,
        makeModelIndex: i => i, launcherPosition: url => launcherList.indexOf(url),
        data(i, role) {
            ++reads;
            return [apps[i] !== null, urls[i], apps[i]][role];
        },
    },
    tablet: true, Plasmoid: { configuration: { tabletRecents: 1 } },
    get taskVisible() { return visible; },
    set taskVisible(value) { visible = value; ++visibleWrites; },
    get taskPinned() { return pinned; },
    set taskPinned(value) { pinned = value; ++pinnedWrites; },
    fallbacksApplied: true,
    setTaskHover() {}, relayout() {}, publishTimer: { restart() {} },
};
vm.runInNewContext(scan, context);
function checkScan(expectedVisible, expectedPinned, writes) {
    reads = 0;
    context.rescan();
    assert.deepStrictEqual([...visible], expectedVisible);
    assert.deepStrictEqual([...pinned], expectedPinned);
    assert.deepStrictEqual([visibleWrites, pinnedWrites], writes);
    assert.ok(reads <= 13, `two roles per row plus AppId for three launchers, got ${reads} reads`);
}

const launchersOnly = [true, true, true, false, false];
const bothWindows = [false, false, true, true, true];
const withDolphin = [true, true, true, true, false];
checkScan([false, false, true, true, false], launchersOnly, [1, 1]);
context.Plasmoid.configuration.tabletRecents = 2;
checkScan(bothWindows, launchersOnly, [2, 1]);
launcherList.push(D);
checkScan(bothWindows, withDolphin, [2, 2]);
checkScan(bothWindows, withDolphin, [2, 2]);

console.log("pins: all checks passed");
