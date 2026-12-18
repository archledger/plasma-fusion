// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Pure-logic tests for packages/kwin/scripts/plasmafusion-presentation/contents/ui/Presentation.js.
// Run: node packages/kwin/tests/presentation.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "scripts", "plasmafusion-presentation", "contents", "ui", "Presentation.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });

const {
    DEFAULT_EXCLUDED_APPS,
    alive,
    normalizeId,
    identities,
    parseExcludedList,
    matchesExcluded,
    planSync,
    planWindowAdded,
} = globalThis;

// 1. Default excluded list matches specification.
{
    const defaults = parseExcludedList(DEFAULT_EXCLUDED_APPS);
    for (const expected of [
        "keepassxc",
        "1password",
        "bitwarden",
        "thunderbird",
        "signal",
        "element",
        "polychromatic",
        "org.gnome.seahorse.application",
    ]) {
        assert.ok(defaults.includes(expected), "default excluded list includes " + expected);
    }
    assert.strictEqual(defaults.length, 8, "default excluded list has 8 entries");
}

// 2. alive(w): strict `w.deleted === false` guard (never `!w.deleted`).
assert.strictEqual(alive({ deleted: false }), true, "live window has deleted === false");
assert.strictEqual(alive({ deleted: true }), false, "closing window has deleted === true");
assert.strictEqual(alive({}), false, "destroyed KWin window with deleted === undefined must NOT be alive");
assert.strictEqual(alive({ deleted: undefined }), false, "undefined deleted is not alive");
assert.strictEqual(alive({ deleted: 0 }), false, "falsy non-boolean deleted is not alive");
assert.strictEqual(alive({ deleted: "false" }), false, "string 'false' is not alive");
assert.strictEqual(alive(null), false, "null window is not alive");
assert.strictEqual(alive(undefined), false, "undefined window is not alive");

// 3. normalizeId and identities mirror Placement.appId / Placement.identities.
assert.strictEqual(normalizeId("org.keepassxc.KeePassXC"), "org.keepassxc.keepassxc");
assert.strictEqual(normalizeId("/usr/share/applications/org.gnome.seahorse.Application.desktop"), "org.gnome.seahorse.application");
assert.strictEqual(normalizeId("  thunderbird.desktop  "), "thunderbird");
assert.strictEqual(normalizeId(""), "");
assert.strictEqual(normalizeId(null), "");
assert.strictEqual(normalizeId(undefined), "");

assert.deepStrictEqual(
    identities("KeePassXC", "org.keepassxc.KeePassXC.desktop"),
    ["org.keepassxc.keepassxc", "keepassxc"],
    "desktopFileName and differing resourceClass both included",
);
assert.deepStrictEqual(
    identities("org.keepassxc.KeePassXC", "org.keepassxc.KeePassXC"),
    ["org.keepassxc.keepassxc"],
    "identical Wayland class and desktopFileName deduplicated",
);
assert.deepStrictEqual(identities("signal", ""), ["signal"]);
assert.deepStrictEqual(identities("", "org.mozilla.thunderbird.desktop"), ["org.mozilla.thunderbird"]);
assert.deepStrictEqual(identities("", ""), [], "empty window has no identities");

// 4. parseExcludedList and matchesExcluded.
assert.deepStrictEqual(
    parseExcludedList(" KeePassXC, , signal , KEEPASSXC , org.gnome.seahorse.Application "),
    ["keepassxc", "signal", "org.gnome.seahorse.application"],
    "trims, lowercases, drops blanks, deduplicates",
);
assert.deepStrictEqual(parseExcludedList(""), []);
assert.deepStrictEqual(parseExcludedList(null), []);

assert.ok(matchesExcluded(identities("KeePassXC", "org.keepassxc.KeePassXC"), DEFAULT_EXCLUDED_APPS), "exact and last-segment match");
assert.ok(matchesExcluded(identities("thunderbird", "org.mozilla.Thunderbird"), DEFAULT_EXCLUDED_APPS), "last dot-segment match");
assert.ok(matchesExcluded(identities("seahorse", "org.gnome.seahorse.Application"), DEFAULT_EXCLUDED_APPS), "full reverse-DNS match");
assert.ok(matchesExcluded("org.keepassxc.keepassxc", "keepassxc"), "single string id matches last segment");
assert.ok(!matchesExcluded("org.keepassxc.keepassxc", "passxc"), "must NOT match partial suffix without dot");
assert.ok(!matchesExcluded(["firefox", "org.mozilla.firefox"], DEFAULT_EXCLUDED_APPS), "unrelated app does not match");
assert.ok(!matchesExcluded([], DEFAULT_EXCLUDED_APPS), "empty identities never match");
assert.ok(!matchesExcluded(["keepassxc"], ""), "empty exclusion list never matches");

// 5. planSync: activation, manual-exclusion preservation, dynamic list updates, deactivation, dead windows.
{
    const windows = [
        { id: "1", alive: true, resourceClass: "KeePassXC", desktopFileName: "org.keepassxc.KeePassXC", excludeFromCapture: false },
        { id: "2", alive: true, resourceClass: "firefox", desktopFileName: "org.mozilla.firefox", excludeFromCapture: false },
        { id: "3", alive: true, resourceClass: "Signal", desktopFileName: "signal-desktop", excludeFromCapture: true },
        { id: "4", alive: false, resourceClass: "bitwarden", desktopFileName: "bitwarden", excludeFromCapture: false },
        { id: "5", alive: true, resourceClass: "element", desktopFileName: "im.element.Element", excludeFromCapture: undefined },
    ];

    const onPlan = planSync(windows, {}, true, DEFAULT_EXCLUDED_APPS);
    assert.deepStrictEqual(onPlan.exclude, ["1"], "excludes only live matching windows with excludeFromCapture === false");
    assert.deepStrictEqual(onPlan.restore, [], "no restores on initial activation");
    assert.deepStrictEqual(onPlan.nextOwned, { "1": true }, "manually excluded window 3 and dead/unsupported 4,5 NOT recorded as owned");

    // Simulate window 1 now excluded; add window 6 (thunderbird) and remove keepassxc from list.
    const updatedWindows = [
        { id: "1", alive: true, resourceClass: "KeePassXC", desktopFileName: "org.keepassxc.KeePassXC", excludeFromCapture: true },
        { id: "2", alive: true, resourceClass: "firefox", desktopFileName: "org.mozilla.firefox", excludeFromCapture: false },
        { id: "3", alive: true, resourceClass: "Signal", desktopFileName: "signal-desktop", excludeFromCapture: true },
        { id: "6", alive: true, resourceClass: "thunderbird", desktopFileName: "org.mozilla.Thunderbird", excludeFromCapture: false },
    ];
    const reconfigPlan = planSync(updatedWindows, onPlan.nextOwned, true, "thunderbird,signal");
    assert.deepStrictEqual(reconfigPlan.exclude, ["6"], "newly matched thunderbird is excluded");
    assert.deepStrictEqual(reconfigPlan.restore, ["1"], "previously owned keepassxc restored after removal from list");
    assert.deepStrictEqual(reconfigPlan.nextOwned, { "6": true }, "ownership tracks only script-excluded windows");

    // Deactivation restores owned window 6, leaves manually excluded window 3 untouched, ignores dead window 7.
    const afterWindows = [
        { id: "1", alive: true, resourceClass: "KeePassXC", desktopFileName: "org.keepassxc.KeePassXC", excludeFromCapture: false },
        { id: "3", alive: true, resourceClass: "Signal", desktopFileName: "signal-desktop", excludeFromCapture: true },
        { id: "6", alive: true, resourceClass: "thunderbird", desktopFileName: "org.mozilla.Thunderbird", excludeFromCapture: true },
        { id: "7", alive: false, resourceClass: "bitwarden", desktopFileName: "bitwarden", excludeFromCapture: true },
    ];
    const offPlan = planSync(afterWindows, { "6": true, "7": true, "99": true }, false, "thunderbird,signal");
    assert.deepStrictEqual(offPlan.exclude, [], "no exclusions when inactive");
    assert.deepStrictEqual(offPlan.restore, ["6"], "restores only live owned windows; skips dead 7 and missing 99 and manual 3");
    assert.deepStrictEqual(offPlan.nextOwned, {}, "ownership cleared on deactivation");
}

// 6. planWindowAdded: live new window handling.
{
    const liveMatch = { id: "10", alive: true, resourceClass: "Bitwarden", desktopFileName: "bitwarden", excludeFromCapture: false };
    const manualMatch = { id: "11", alive: true, resourceClass: "Bitwarden", desktopFileName: "bitwarden", excludeFromCapture: true };
    const deadMatch = { id: "12", alive: false, resourceClass: "Bitwarden", desktopFileName: "bitwarden", excludeFromCapture: false };
    const nonMatch = { id: "13", alive: true, resourceClass: "kate", desktopFileName: "org.kde.kate", excludeFromCapture: false };

    assert.deepStrictEqual(planWindowAdded(liveMatch, {}, true, DEFAULT_EXCLUDED_APPS), { exclude: true });
    assert.deepStrictEqual(planWindowAdded(liveMatch, { "10": true }, true, DEFAULT_EXCLUDED_APPS), { exclude: false }, "already owned");
    assert.deepStrictEqual(planWindowAdded(liveMatch, {}, false, DEFAULT_EXCLUDED_APPS), { exclude: false }, "inactive");
    assert.deepStrictEqual(planWindowAdded(manualMatch, {}, true, DEFAULT_EXCLUDED_APPS), { exclude: false }, "user already excluded");
    assert.deepStrictEqual(planWindowAdded(deadMatch, {}, true, DEFAULT_EXCLUDED_APPS), { exclude: false }, "dead window");
    assert.deepStrictEqual(planWindowAdded(nonMatch, {}, true, DEFAULT_EXCLUDED_APPS), { exclude: false }, "non-matching window");
}

// 7. planWindowReconcile: identity changes (matched -> unmatched restores script-owned only).
{
    const changedToUnmatched = { id: "20", alive: true, resourceClass: "kate", desktopFileName: "org.kde.kate", excludeFromCapture: true };
    const changedToMatched = { id: "21", alive: true, resourceClass: "keepassxc", desktopFileName: "org.keepassxc.KeePassXC", excludeFromCapture: false };
    assert.deepStrictEqual(
        planWindowReconcile(changedToUnmatched, { "20": true }, true, DEFAULT_EXCLUDED_APPS),
        { exclude: false, restore: true, own: false },
        "owned window changing to unmatched identity restores exclusion"
    );
    assert.deepStrictEqual(
        planWindowReconcile(changedToUnmatched, {}, true, DEFAULT_EXCLUDED_APPS),
        { exclude: false, restore: false, own: false },
        "manually excluded window changing identity is left untouched"
    );
    assert.deepStrictEqual(
        planWindowReconcile(changedToMatched, {}, true, DEFAULT_EXCLUDED_APPS),
        { exclude: true, restore: false, own: true },
        "unowned window changing to matched identity becomes excluded and owned"
    );
}

console.log("presentation.test.js: ok");
