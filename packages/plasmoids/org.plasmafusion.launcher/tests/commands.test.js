// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/commands.js and runner-group parity with contents/code/launcher.js
// (not installed). Run: node tests/commands.test.js
"use strict";
const fs = require("fs");
const os = require("os");
const { spawnSync } = require("child_process");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const codeDir = path.join(__dirname, "..", "contents", "code");
const commandsFile = path.join(codeDir, "commands.js");
const commandsCode = fs.readFileSync(commandsFile, "utf8")
    .replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(commandsCode, { filename: pathToFileURL(commandsFile).href });

const launcherFile = path.join(codeDir, "launcher.js");
const launcherCode = fs.readFileSync(launcherFile, "utf8")
    .replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
const launcherExports = vm.runInThisContext(
    "(function () {\n" + launcherCode + "\nreturn { searchRunners, runnerGroups };\n})();",
    { filename: pathToFileURL(launcherFile).href }
);

const {
    MAX_QUICK_KEYS,
    MAX_KEY_LENGTH,
    MAX_TARGET_LENGTH,
    MAX_LABEL_LENGTH,
    MAX_QUERY_TARGET_LENGTH,
    MAX_COMMAND_RESULTS,
    KEY_1, KEY_2, KEY_3, KEY_4, KEY_5,
    MOD_CONTROL, MOD_ALT, MOD_META,
    SEARCH_SCOPES,
    APPS_RUNNERS,
    SETTINGS_ACTION_RUNNERS,
    FILES_RUNNERS,
    TOOLS_RUNNERS,
    WINDOWS_RUNNERS,
    BROWSER_TABS_RUNNER,
    BUILTIN_ACTIONS,
    scopeIndexForKey,
    runnersForScope,
    builtinActionById,
    validateQuickKeyTarget,
    parseQuickKeys,
    serializeQuickKeys,
    upsertQuickKey,
    removeQuickKey,
    matchQuickKey,
    parseWorkspaceSets,
    parseWorkspaceSetResult,
    MAX_WORKSPACE_SET_RESULT,
    workspaceSetListCommand,
    workspaceSetCommand,
    matchCommands,
    withWorkspaceReviews,
    workspaceReviewCommand,
    parseWorkspaceReview,
    MAX_WORKSPACE_REVIEW_RESULT,
    workspaceReviewExpired,
    workspaceLaunchChoice,
    workspaceMoveChoice,
    toggleWorkspaceChoice,
    workspaceConsentKey,
    workspaceRetryCommand,
    parseWorkspaceRetry,
} = globalThis;

// 1. Constants and bounded limits.
assert.deepStrictEqual(
    [MAX_QUICK_KEYS, MAX_KEY_LENGTH, MAX_TARGET_LENGTH, MAX_LABEL_LENGTH, MAX_QUERY_TARGET_LENGTH, MAX_COMMAND_RESULTS],
    [64, 24, 160, 80, 120, 6],
    "bounded limits match specification"
);
assert.deepStrictEqual([KEY_1, KEY_2, KEY_3, KEY_4, KEY_5], [0x31, 0x32, 0x33, 0x34, 0x35], "Qt digit key constants");
assert.deepStrictEqual([MOD_CONTROL, MOD_ALT, MOD_META], [0x04000000, 0x08000000, 0x10000000], "Qt modifier constants");

// 2. SEARCH_SCOPES and scopeIndexForKey().
assert.deepStrictEqual(
    SEARCH_SCOPES,
    [
        { id: "all", label: "All" },
        { id: "apps", label: "Apps" },
        { id: "files", label: "Files" },
        { id: "actions", label: "Actions" },
        { id: "windows", label: "Windows" },
    ],
    "SEARCH_SCOPES order and labels"
);
assert.strictEqual(scopeIndexForKey(KEY_1, MOD_CONTROL), 0, "Ctrl+1 -> All (0)");
assert.strictEqual(scopeIndexForKey(KEY_2, MOD_CONTROL), 1, "Ctrl+2 -> Apps (1)");
assert.strictEqual(scopeIndexForKey(KEY_3, MOD_CONTROL), 2, "Ctrl+3 -> Files (2)");
assert.strictEqual(scopeIndexForKey(KEY_4, MOD_CONTROL), 3, "Ctrl+4 -> Actions (3)");
assert.strictEqual(scopeIndexForKey(KEY_5, MOD_CONTROL), 4, "Ctrl+5 -> Windows (4)");
assert.strictEqual(scopeIndexForKey(KEY_1, 0), -1, "bare digit 1 does not switch scope");
assert.strictEqual(scopeIndexForKey(KEY_3, MOD_ALT), -1, "Alt+3 does not switch scope");
assert.strictEqual(scopeIndexForKey(KEY_3, MOD_META), -1, "Meta+3 does not switch scope");
assert.strictEqual(scopeIndexForKey(KEY_2, MOD_CONTROL | MOD_ALT), -1, "Ctrl+Alt+2 ignored");
assert.strictEqual(scopeIndexForKey(KEY_2, MOD_CONTROL | MOD_META), -1, "Ctrl+Meta+2 ignored");
assert.strictEqual(scopeIndexForKey(KEY_2, MOD_CONTROL | MOD_ALT | MOD_META), -1, "Ctrl+Alt+Meta+2 ignored");
assert.strictEqual(scopeIndexForKey(0x30, MOD_CONTROL), -1, "Ctrl+0 out of range");
assert.strictEqual(scopeIndexForKey(0x36, MOD_CONTROL), -1, "Ctrl+6 out of range");
assert.strictEqual(scopeIndexForKey(NaN, MOD_CONTROL), -1, "NaN key rejected");
assert.strictEqual(scopeIndexForKey(KEY_1 + 0.5, MOD_CONTROL), -1, "fractional key rejected");
assert.strictEqual(scopeIndexForKey(KEY_4, 0x10, 0x10, 0x20), 3, "custom ctrlBit and blockedMask respected");
assert.strictEqual(scopeIndexForKey(KEY_4, 0x30, 0x10, 0x20), -1, "custom blockedMask blocks chord");

// 3. Runner groups, runnersForScope(), and exact parity with launcher.js.
assert.deepStrictEqual(APPS_RUNNERS, ["krunner_services"]);
assert.deepStrictEqual(SETTINGS_ACTION_RUNNERS, ["krunner_systemsettings", "krunner_sessions", "krunner_powerdevil"]);
assert.deepStrictEqual(FILES_RUNNERS, ["baloosearch", "krunner_recentdocuments", "krunner_placesrunner", "locations"]);
assert.deepStrictEqual(TOOLS_RUNNERS, [
    "calculator", "unitconverter", "org.kde.datetime", "krunner_shell",
    "krunner_kill", "krunner_charrunner", "krunner_katesessions", "krunner_konsoleprofiles",
]);
assert.deepStrictEqual(WINDOWS_RUNNERS, ["windows"]);
assert.strictEqual(BROWSER_TABS_RUNNER, "browsertabs");

const defaultAll = runnersForScope("all");
assert.strictEqual(defaultAll.length, 17, "default all scope has exactly 17 local runners");
assert.strictEqual(new Set(defaultAll).size, 17, "default all scope has zero duplicate runners");
assert.deepStrictEqual(
    defaultAll,
    runnersForScope("all", { files: true, tools: true, windows: true, browserTabs: false }),
    "explicit default prefs match omitted prefs"
);
assert.deepStrictEqual(
    defaultAll,
    launcherExports.searchRunners,
    "default all scope matches Launcher.searchRunners exactly"
);
assert.deepStrictEqual(
    [...defaultAll].sort(),
    [...launcherExports.searchRunners].sort(),
    "default all scope matches Launcher.searchRunners set"
);
assert.ok(launcherExports.runnerGroups && typeof launcherExports.runnerGroups === "object", "launcher.js exports runnerGroups");
assert.deepStrictEqual(launcherExports.runnerGroups.apps, APPS_RUNNERS);
assert.deepStrictEqual(launcherExports.runnerGroups.settingsActions, SETTINGS_ACTION_RUNNERS);
assert.deepStrictEqual(launcherExports.runnerGroups.files, FILES_RUNNERS);
assert.deepStrictEqual(launcherExports.runnerGroups.tools, TOOLS_RUNNERS);
assert.deepStrictEqual(launcherExports.runnerGroups.windows, WINDOWS_RUNNERS);
assert.deepStrictEqual(launcherExports.runnerGroups.browserTabs, [BROWSER_TABS_RUNNER]);

// Zero web/network runners by default.
for (const excluded of ["browsertabs", "webshortcuts", "bookmarks", "dictionary", "plasma_runner_appstream", "spellchecker"]) {
    assert.ok(!defaultAll.includes(excluded), "default all scope excludes " + excluded);
}

// Unknown or empty scope falls back to "all".
assert.deepStrictEqual(runnersForScope(""), defaultAll, "empty scope falls back to all");
assert.deepStrictEqual(runnersForScope("unknown-scope"), defaultAll, "unknown scope falls back to all");
assert.deepStrictEqual(runnersForScope(null), defaultAll, "null scope falls back to all");

// Individual scopes and explicit scope override semantics.
assert.deepStrictEqual(
    runnersForScope("apps", { files: true, tools: true, windows: true, browserTabs: true }),
    ["krunner_services"],
    "apps scope returns only krunner_services"
);
assert.deepStrictEqual(
    runnersForScope("files", { files: false, tools: false, windows: false, browserTabs: true }),
    FILES_RUNNERS,
    "explicit files scope returns file runners even when files pref is disabled"
);
assert.deepStrictEqual(
    runnersForScope("actions", { tools: true }),
    ["krunner_systemsettings", "krunner_sessions", "krunner_powerdevil", "calculator", "unitconverter", "org.kde.datetime"],
    "actions scope includes settings/session actions plus calculator/unitconverter/datetime when tools enabled"
);
assert.deepStrictEqual(
    runnersForScope("actions", { tools: false }),
    ["krunner_systemsettings", "krunner_sessions", "krunner_powerdevil"],
    "actions scope omits calculator/unitconverter/datetime when tools disabled"
);
assert.deepStrictEqual(
    runnersForScope("windows", { windows: false, browserTabs: false }),
    ["windows"],
    "explicit windows scope returns windows even when windows pref is disabled"
);
assert.deepStrictEqual(
    runnersForScope("windows", { windows: false, browserTabs: true }),
    ["windows", "browsertabs"],
    "windows scope appends browsertabs when opt-in browserTabs is true"
);
assert.deepStrictEqual(
    runnersForScope("windows", { browserTabs: "true" }),
    ["windows"],
    "browserTabs requires strict boolean true"
);

// Toggling groups in "all" scope.
assert.deepStrictEqual(
    runnersForScope("all", { files: false, tools: true, windows: true, browserTabs: false }),
    [...APPS_RUNNERS, ...SETTINGS_ACTION_RUNNERS, ...TOOLS_RUNNERS, ...WINDOWS_RUNNERS],
    "all scope respects files:false"
);
assert.deepStrictEqual(
    runnersForScope("all", { files: true, tools: false, windows: false, browserTabs: false }),
    [...APPS_RUNNERS, ...SETTINGS_ACTION_RUNNERS, ...FILES_RUNNERS],
    "all scope respects tools:false and windows:false"
);
assert.deepStrictEqual(
    runnersForScope("all", { files: true, tools: true, windows: true, browserTabs: true }),
    [...defaultAll, "browsertabs"],
    "all scope appends browsertabs when opt-in browserTabs is true"
);

// Caller mutating returned array cannot corrupt exported constants.
const mutated = runnersForScope("apps");
mutated.push("evil");
assert.deepStrictEqual(runnersForScope("apps"), ["krunner_services"], "returned runner list is a fresh copy");

// 4. Built-in actions.
for (const query of ["next favorite output", "favorite audio", "headphones", "switch speakers"]) {
    for (const scope of ["actions", "all"]) {
        const first = matchCommands(query, scope, [])[0];
        assert.strictEqual(first?.id, "next-favorite-output", query);
        assert.deepStrictEqual(first.dispatch, { kind: "qs", value: "next-favorite-output" });
    }
}
assert.deepStrictEqual(matchCommands("next favorite output", "apps", []), []);
assert.strictEqual(matchCommands("bluetooth", "all", [])[0].id, "open-quicksettings",
    "searching for Bluetooth should open settings without switching audio");
assert.strictEqual(BUILTIN_ACTIONS.length, 14, "exactly 14 built-in actions");
const expectedActions = [
    ["toggle-nightlight", "qs", "toggle-nightlight"],
    ["toggle-darkstyle", "qs", "toggle-darkstyle"],
    ["toggle-dnd", "qs", "toggle-dnd"],
    ["toggle-keepawake", "qs", "toggle-keepawake"],
    ["next-favorite-output", "qs", "next-favorite-output"],
    ["open-clipboard", "qs", "clipboard"],
    ["plain-clipboard", "qs", "plain"],
    ["copy-screen-text", "shortcut", "org.plasmafusion.copytext.desktop"],
    ["region-screenshot", "spectacle-region", ""],
    ["open-quicksettings", "qs", "sheet"],
    ["open-presentation", "qs", "presentation"],
    ["open-notifications", "qs", "notifications"],
    ["open-fusion-settings", "settings", "kcm_plasmafusion"],
    ["lock-screen", "lock", ""],
];
assert.deepStrictEqual(
    BUILTIN_ACTIONS.map((a) => [a.id, a.dispatch.kind, a.dispatch.value]),
    expectedActions,
    "all built-in actions match exact id and dispatch contract"
);
for (const action of BUILTIN_ACTIONS) {
    assert.ok(typeof action.title === "string" && action.title.length > 0, action.id + " has title");
    assert.ok(typeof action.description === "string" && action.description.length > 0, action.id + " has description");
    assert.ok(typeof action.icon === "string" && action.icon.length > 0, action.id + " has icon");
    assert.ok(Array.isArray(action.keywords) && action.keywords.length > 0, action.id + " has keywords");
    assert.strictEqual(builtinActionById(action.id).id, action.id, "builtinActionById finds " + action.id);
}
assert.strictEqual(builtinActionById("unknown"), null, "unknown action id returns null");
assert.strictEqual(builtinActionById("__proto__"), null, "__proto__ is not a built-in action");
assert.strictEqual(builtinActionById("constructor"), null, "constructor is not a built-in action");
assert.strictEqual(builtinActionById("toString"), null, "toString is not a built-in action");

// 5. Quick Keys: parseQuickKeys, serializeQuickKeys, upsertQuickKey, removeQuickKey, matchQuickKey.
assert.deepStrictEqual(parseQuickKeys(""), [], "empty string parses to []");
assert.deepStrictEqual(parseQuickKeys(null), [], "null parses to []");
assert.deepStrictEqual(parseQuickKeys(undefined), [], "undefined parses to []");
assert.deepStrictEqual(parseQuickKeys("{bad json"), [], "corrupt JSON recovers cleanly");
assert.deepStrictEqual(parseQuickKeys("{}"), [], "non-array JSON recovers cleanly");
assert.deepStrictEqual(parseQuickKeys("42"), [], "number JSON recovers cleanly");

const parsedQuick = parseQuickKeys(JSON.stringify([
    null,
    123,
    {},
    { key: "", target: "action:open-clipboard" },
    { key: "bad space", target: "action:open-clipboard" },
    { key: "-leadingdash", target: "action:open-clipboard" },
    { key: "__proto__", target: "action:open-clipboard" },
    { key: "a".repeat(25), target: "action:open-clipboard" },
    { key: "badact", target: "action:nonexistent" },
    { key: "protoact", target: "action:__proto__" },
    { key: "ctoract", target: "action:constructor" },
    { key: "badapp1", target: "app:../etc/passwd.desktop" },
    { key: "badapp2", target: "app:sub/dolphin.desktop" },
    { key: "badapp3", target: "app:firefox" },
    { key: "badapp4", target: "app:.desktop" },
    { key: "badapp5", target: "app:..desktop" },
    { key: "badquery1", target: "query:   " },
    { key: "badquery2", target: "query:" + "q".repeat(121) },
    { key: "badscheme", target: "sh:echo hi" },
    { key: "toolongtarget", target: "app:" + "a".repeat(150) + ".desktop" },
    { key: "  CC  ", target: "action:open-clipboard", label: "" },
    { key: "cc", target: "action:lock-screen", label: "Duplicate dropped" },
    { key: "files", target: "app:org.kde.dolphin.desktop", label: "  " + "L".repeat(100) + "  " },
    { key: "calc", target: "query:  2 + 2  " },
    { key: "Constructor", target: "action:toggle-dnd", label: "" },
    { key: "toString", target: "action:toggle-nightlight", label: "Night" },
    { key: "constructor", target: "action:lock-screen", label: "Dup proto key" },
]));
assert.deepStrictEqual(
    parsedQuick,
    [
        { key: "cc", target: "action:open-clipboard", label: "Open Clipboard & Snippets" },
        { key: "files", target: "app:org.kde.dolphin.desktop", label: "L".repeat(80) },
        { key: "calc", target: "query:2 + 2", label: "2 + 2" },
        { key: "constructor", target: "action:toggle-dnd", label: "Toggle Do Not Disturb" },
        { key: "tostring", target: "action:toggle-nightlight", label: "Night" },
    ],
    "parseQuickKeys validates, normalizes, auto-derives labels, deduplicates case-insensitively, and handles prototype keys safely"
);

// App label auto-derivation strips .desktop suffix.
assert.deepStrictEqual(
    parseQuickKeys(JSON.stringify([{ key: "fm", target: "app:org.kde.dolphin.desktop" }])),
    [{ key: "fm", target: "app:org.kde.dolphin.desktop", label: "org.kde.dolphin" }],
    "app target auto-derives label without .desktop"
);

// 64-entry cap in parseQuickKeys.
const manyQuick = [];
for (let i = 0; i < 100; ++i) {
    manyQuick.push({ key: "k" + i, target: "query:item " + i });
}
const parsedCap = parseQuickKeys(JSON.stringify(manyQuick));
assert.strictEqual(parsedCap.length, 64, "parseQuickKeys caps at 64 entries");
assert.strictEqual(parsedCap[0].key, "k0");
assert.strictEqual(parsedCap[63].key, "k63");

// serializeQuickKeys compact JSON round-trip and QVariantList support.
const serialized = serializeQuickKeys(parsedQuick);
assert.ok(!serialized.includes("\n"), "serializeQuickKeys outputs compact JSON");
assert.deepStrictEqual(parseQuickKeys(serialized), parsedQuick, "serializeQuickKeys/parseQuickKeys round-trip");

const qvariantQuick = {
    0: { key: "CC", target: "action:open-clipboard", label: "Clipboard" },
    1: { key: "fm", target: "app:org.kde.dolphin.desktop", label: "" },
    length: 2,
};
assert.deepStrictEqual(
    parseQuickKeys(serializeQuickKeys(qvariantQuick)),
    [
        { key: "cc", target: "action:open-clipboard", label: "Clipboard" },
        { key: "fm", target: "app:org.kde.dolphin.desktop", label: "org.kde.dolphin" },
    ],
    "serializeQuickKeys accepts Qt QVariantList-like sequences"
);

// Malformed huge-length sequence must stay bounded and never hang.
const hugeSeq = { length: 1000000000 };
assert.strictEqual(serializeQuickKeys(hugeSeq), "[]", "huge spoofed length serializes promptly to []");
assert.deepStrictEqual(removeQuickKey(hugeSeq, "cc"), [], "removeQuickKey handles huge spoofed length promptly");
assert.strictEqual(matchQuickKey("cc", hugeSeq), null, "matchQuickKey handles huge spoofed length promptly");
assert.deepStrictEqual(matchCommands("cc", "all", hugeSeq), [], "matchCommands handles huge spoofed length promptly");
assert.strictEqual(serializeQuickKeys({ length: -5 }), "[]", "negative length ignored");
assert.strictEqual(serializeQuickKeys({ length: NaN }), "[]", "NaN length ignored");
assert.strictEqual(serializeQuickKeys({ length: 1.5 }), "[]", "fractional length ignored");

// upsertQuickKey: create, validation errors, in-place update, case-conflict rejection, cap enforcement & edit-at-cap.
let qkList = [];
const emptyKeyRes = upsertQuickKey(qkList, { key: "   ", target: "action:open-clipboard" });
assert.strictEqual(emptyKeyRes.key, "");
assert.ok(emptyKeyRes.error.length > 0, "blank key reports error");
assert.deepStrictEqual(emptyKeyRes.items, []);

const longKeyRes = upsertQuickKey(qkList, { key: "k".repeat(25), target: "action:open-clipboard" });
assert.strictEqual(longKeyRes.key, "");
assert.ok(longKeyRes.error.length > 0, "overlong key rejected without silent truncation");

const badKeyRes = upsertQuickKey(qkList, { key: "__proto__", target: "action:open-clipboard" });
assert.strictEqual(badKeyRes.key, "");
assert.ok(badKeyRes.error.length > 0, "invalid key rejected");

const badTargetRes = upsertQuickKey(qkList, { key: "cc", target: "action:unknown" });
assert.strictEqual(badTargetRes.key, "");
assert.ok(badTargetRes.error.length > 0, "unknown action target rejected");

const badAppRes = upsertQuickKey(qkList, { key: "fm", target: "app:../evil.desktop" });
assert.strictEqual(badAppRes.key, "");
assert.ok(badAppRes.error.length > 0, "path traversal app target rejected");

const longQueryRes = upsertQuickKey(qkList, { key: "q1", target: "query:" + "x".repeat(121) });
assert.strictEqual(longQueryRes.key, "");
assert.ok(longQueryRes.error.length > 0, "query target > 120 chars rejected");

const ins1 = upsertQuickKey(qkList, { key: "  CC ", target: "action:open-clipboard", label: "" });
assert.strictEqual(ins1.error, "");
assert.strictEqual(ins1.key, "cc");
assert.deepStrictEqual(ins1.items, [
    { key: "cc", target: "action:open-clipboard", label: "Open Clipboard & Snippets" },
]);
assert.deepStrictEqual(qkList, [], "upsertQuickKey does not mutate input array");

const ins2 = upsertQuickKey(ins1.items, { key: "nl", target: "action:toggle-nightlight", label: "Warm screen" });
assert.strictEqual(ins2.error, "");
assert.strictEqual(ins2.items.length, 2);

// Same-key update (case-insensitive) updates in place preserving order.
const updSame = upsertQuickKey(ins2.items, { key: "CC", target: "action:plain-clipboard", label: "Plain clip" });
assert.strictEqual(updSame.error, "");
assert.strictEqual(updSame.key, "cc");
assert.strictEqual(updSame.items.length, 2, "updating existing key does not duplicate");
assert.deepStrictEqual(updSame.items[0], { key: "cc", target: "action:plain-clipboard", label: "Plain clip" });
assert.strictEqual(updSame.items[1].key, "nl", "other entries keep order");

// Renaming an entry onto another existing key (case-variant) rejects as duplicate conflict.
const conflictRes = upsertQuickKey(updSame.items, {
    originalKey: "nl",
    key: "CC",
    target: "action:toggle-nightlight",
    label: "Conflict",
});
assert.strictEqual(conflictRes.key, "");
assert.strictEqual(conflictRes.error, "duplicate_key", "renaming onto existing key (different case) reports duplicate_key");
assert.deepStrictEqual(conflictRes.items, updSame.items, "list unchanged on duplicate conflict");

// Prototype-named keys work in upsert and remove.
const protoUpsert = upsertQuickKey(updSame.items, { key: "constructor", target: "action:lock-screen", label: "Lock" });
assert.strictEqual(protoUpsert.error, "");
assert.strictEqual(protoUpsert.key, "constructor");
assert.strictEqual(protoUpsert.items.length, 3);

// 64-entry capacity limit: reject new insert, allow in-place edit and rename.
const capInsert = upsertQuickKey(parsedCap, { key: "extra", target: "action:lock-screen" });
assert.strictEqual(capInsert.key, "");
assert.strictEqual(capInsert.error, "capacity", "65th quick key rejected with capacity error");
assert.strictEqual(capInsert.items.length, 64, "existing 64 quick keys preserved");
assert.strictEqual(capInsert.items[63].key, "k63", "last quick key not evicted");

const capEdit = upsertQuickKey(parsedCap, { key: "K63", target: "action:lock-screen", label: "Lock now" });
assert.strictEqual(capEdit.error, "", "editing existing quick key at 64-entry cap succeeds");
assert.strictEqual(capEdit.key, "k63");
assert.strictEqual(capEdit.items.length, 64);
assert.deepStrictEqual(capEdit.items[63], { key: "k63", target: "action:lock-screen", label: "Lock now" });

const capRename = upsertQuickKey(parsedCap, { originalKey: "k0", key: "k0-new", target: "action:lock-screen" });
assert.strictEqual(capRename.error, "", "renaming existing quick key to unused key at 64-entry cap succeeds");
assert.strictEqual(capRename.items.length, 64);
assert.strictEqual(capRename.items[0].key, "k0-new");

// removeQuickKey: immutable, case-insensitive, QVariantList-safe.
const beforeRem = protoUpsert.items.slice();
const afterRem = removeQuickKey(protoUpsert.items, "CONSTRUCTOR");
assert.deepStrictEqual(protoUpsert.items, beforeRem, "removeQuickKey does not mutate input");
assert.deepStrictEqual(afterRem.map((e) => e.key), ["cc", "nl"], "removeQuickKey removes case-insensitively");
assert.deepStrictEqual(removeQuickKey(qvariantQuick, "cc").map((e) => e.key), ["fm"], "removeQuickKey handles QVariantList");

// 6. matchCommands(query, scope, quickKeys).
const sampleQuickKeys = [
    { key: "c", target: "action:open-clipboard", label: "Clip 1-char" },
    { key: "cc", target: "action:open-clipboard", label: "Clipboard" },
    { key: "dnd", target: "action:toggle-dnd", label: "Quiet Mode" },
    { key: "fm", target: "app:org.kde.dolphin.desktop", label: "Files" },
    { key: "conv", target: "query:10 km in miles", label: "KM to Miles" },
    { key: "constructor", target: "action:lock-screen", label: "Lock Now" },
];

// Scope gating: only "all" and "actions" return commands or quick keys.
assert.deepStrictEqual(matchCommands("cc", "apps", sampleQuickKeys), [], "apps scope returns []");
assert.deepStrictEqual(matchCommands("dark mode", "apps", sampleQuickKeys), [], "apps scope suppresses built-in actions");
assert.deepStrictEqual(matchCommands("cc", "files", sampleQuickKeys), [], "files scope returns []");
assert.deepStrictEqual(matchCommands("night light", "files", sampleQuickKeys), [], "files scope suppresses built-in actions");
assert.deepStrictEqual(matchCommands("cc", "windows", sampleQuickKeys), [], "windows scope returns []");
assert.deepStrictEqual(matchCommands("lock screen", "windows", sampleQuickKeys), [], "windows scope suppresses built-in actions");
assert.deepStrictEqual(matchCommands("dark mode", "bogus", sampleQuickKeys), [], "unknown scope returns []");

// Empty and single-char queries.
assert.deepStrictEqual(matchCommands("", "all", sampleQuickKeys), [], "empty query returns []");
assert.deepStrictEqual(matchCommands("   ", "actions", sampleQuickKeys), [], "whitespace query returns []");
assert.deepStrictEqual(matchCommands("f", "all", sampleQuickKeys), [], "single letter without quick key does not flood results");
assert.deepStrictEqual(matchCommands("d", "actions", sampleQuickKeys), [], "single letter without quick key returns [] in actions scope too");

// 1-char exact Quick Key still matches and pins at top!
const oneChar = matchCommands("C", "all", sampleQuickKeys);
assert.strictEqual(oneChar.length, 1, "1-char exact quick key returns exact match only");
assert.strictEqual(oneChar[0].isQuickKey, true);
assert.strictEqual(oneChar[0].pinnedTop, true);
assert.strictEqual(oneChar[0].quickKey, "c");
assert.deepStrictEqual(oneChar[0].dispatch, { kind: "qs", value: "clipboard" });

// Multi-char exact Quick Key pinned first, works with action/app/query and JSON string or QVariantList input.
const ccAll = matchCommands("  cc  ", "all", JSON.stringify(sampleQuickKeys));
assert.strictEqual(ccAll[0].isQuickKey, true, "exact quick key pinned at index 0");
assert.strictEqual(ccAll[0].pinnedTop, true);
assert.strictEqual(ccAll[0].title, "Clipboard");
assert.deepStrictEqual(ccAll[0].dispatch, { kind: "qs", value: "clipboard" });

const fmActions = matchCommands("FM", "actions", sampleQuickKeys);
assert.strictEqual(fmActions[0].isQuickKey, true, "exact quick key works in actions scope");
assert.strictEqual(fmActions[0].pinnedTop, true);
assert.deepStrictEqual(fmActions[0].dispatch, { kind: "app", value: "org.kde.dolphin.desktop" });

const convAll = matchCommands("conv", "all", sampleQuickKeys);
assert.strictEqual(convAll[0].isQuickKey, true);
assert.deepStrictEqual(convAll[0].dispatch, { kind: "query", value: "10 km in miles" });

const qvMatch = matchCommands("cc", "all", qvariantQuick);
assert.strictEqual(qvMatch[0].isQuickKey, true, "matchCommands accepts Qt QVariantList quickKeys");
assert.strictEqual(qvMatch[0].quickKey, "cc");

// Prototype key exact match works safely.
const protoMatch = matchCommands("constructor", "all", sampleQuickKeys);
assert.strictEqual(protoMatch[0].isQuickKey, true);
assert.strictEqual(protoMatch[0].quickKey, "constructor");
assert.deepStrictEqual(protoMatch[0].dispatch, { kind: "lock", value: "" });
assert.deepStrictEqual(matchCommands("__proto__", "all", sampleQuickKeys), [], "__proto__ never matches");
assert.deepStrictEqual(matchCommands("toString", "all", sampleQuickKeys), [], "toString never matches unless configured");

// Quick Key targeting a built-in action suppresses duplicating that same built-in action right below it.
const dndMatch = matchCommands("dnd", "all", sampleQuickKeys);
assert.strictEqual(dndMatch[0].isQuickKey, true, "exact quick key dnd pinned first");
assert.strictEqual(dndMatch.filter((m) => m.target === "action:toggle-dnd").length, 1,
    "built-in action already targeted by exact quick key is not duplicated");

// Built-in action multi-word case- & accent-insensitive search, regex safety, ranking, and 6-item cap.
const darkMatches = matchCommands("DARK mode", "all", []);
assert.strictEqual(darkMatches[0].id, "toggle-darkstyle");
assert.strictEqual(darkMatches[0].isQuickKey, false);
assert.strictEqual(darkMatches[0].pinnedTop, false);

for (const query of ["presentation", "screen sharing", "privacy", "streaming"]) {
    for (const scope of ["all", "actions"]) {
        const hit = matchCommands(query, scope, [])[0];
        assert.strictEqual(hit.id, "open-presentation");
        assert.deepStrictEqual(hit.dispatch, { kind: "qs", value: "presentation" });
    }
}

const accentMatches = matchCommands("clípboard snìppets", "all", []);
assert.strictEqual(accentMatches.length, 1);
assert.strictEqual(accentMatches[0].id, "open-clipboard");

const ocrMatches = matchCommands("ocr", "actions", []);
assert.strictEqual(ocrMatches.length, 1);
assert.strictEqual(ocrMatches[0].id, "copy-screen-text");
assert.deepStrictEqual(ocrMatches[0].dispatch, { kind: "shortcut", value: "org.plasmafusion.copytext.desktop" });

assert.deepStrictEqual(matchCommands("c++ (1) [a", "all", []), [], "regex metacharacters treated as plain text");

// Exact title match ranks strictly above partial keyword/description matches.
const lockMatches = matchCommands("lock screen", "all", []);
assert.ok(lockMatches.length >= 2, "lock screen matches both lock-screen and toggle-keepawake");
assert.strictEqual(lockMatches[0].id, "lock-screen", "exact title match ranks first");

// Exact id match ranks first.
const idMatch = matchCommands("toggle-dnd", "all", []);
assert.strictEqual(idMatch[0].id, "toggle-dnd", "exact id match ranks first");

// Broad 2-char query capped at 6 results (including pinned Quick Key when present).
const broad = matchCommands("en", "all", [{ key: "en", target: "query:english", label: "English" }]);
assert.strictEqual(broad.length, 6, "matchCommands caps total results at 6");
assert.strictEqual(broad[0].isQuickKey, true, "exact quick key stays index 0 even at 6-item cap");

const broadNoQk = matchCommands("en", "all", []);
assert.strictEqual(broadNoQk.length, 6, "matchCommands caps built-in matches at 6");

// 7. Localized built-in action titles/descriptions and user-defined Quick Key label preservation.
const deActions = {
    "toggle-darkstyle": {
        title: "Dunkelmodus umschalten",
        description: "Zwischen dunklem und hellem Design wechseln",
    },
    "open-clipboard": {
        title: "Zwischenablage & Snippets öffnen",
        description: "Zwischenablage-Verlauf und gespeicherte Snippets durchsuchen",
    },
};

const deQuery = matchCommands("dunkelmodus", "all", [], deActions);
assert.strictEqual(deQuery.length, 1, "localized query matches translated built-in action");
assert.strictEqual(deQuery[0].id, "toggle-darkstyle");
assert.strictEqual(deQuery[0].title, "Dunkelmodus umschalten", "returns translated built-in action title");
assert.strictEqual(deQuery[0].description, "Zwischen dunklem und hellem Design wechseln",
    "returns translated built-in action description");

const enFallbackWithLocale = matchCommands("dark mode", "all", [], deActions);
assert.strictEqual(enFallbackWithLocale[0].id, "toggle-darkstyle",
    "English fallback keywords still match when locale overrides are supplied");
assert.strictEqual(enFallbackWithLocale[0].title, "Dunkelmodus umschalten",
    "English query still returns translated title for display");

// Quick Key with default auto-derived label translates both title and description.
const defaultActionQk = parseQuickKeys(JSON.stringify([
    { key: "cc", target: "action:open-clipboard", label: "" },
    { key: "myclip", target: "action:open-clipboard", label: "Meine Ablage" },
]));
const locDefaultQk = matchCommands("cc", "all", defaultActionQk, deActions);
assert.strictEqual(locDefaultQk[0].isQuickKey, true);
assert.strictEqual(locDefaultQk[0].title, "Zwischenablage & Snippets öffnen",
    "auto-derived built-in action Quick Key label is translated");
assert.strictEqual(locDefaultQk[0].description,
    "Zwischenablage-Verlauf und gespeicherte Snippets durchsuchen",
    "Quick Key targeting built-in action translates its description");

// Quick Key with explicit user-defined label preserves that label verbatim.
const locCustomQk = matchCommands("myclip", "all", defaultActionQk, deActions);
assert.strictEqual(locCustomQk[0].isQuickKey, true);
assert.strictEqual(locCustomQk[0].title, "Meine Ablage",
    "user-defined Quick Key label is preserved verbatim");
assert.strictEqual(locCustomQk[0].description,
    "Zwischenablage-Verlauf und gespeicherte Snippets durchsuchen",
    "user-defined Quick Key still gets translated action description");

// matchQuickKey() also honors localizedActions while ignoring prototype-polluted lookup objects.
const mqDefault = matchQuickKey("cc", defaultActionQk, deActions);
assert.strictEqual(mqDefault.title, "Zwischenablage & Snippets öffnen");
const mqCustom = matchQuickKey("myclip", defaultActionQk, deActions);
assert.strictEqual(mqCustom.title, "Meine Ablage");

// 8. Named Workspace Sets: Quick Key targets, store parsing, command matching, and CWE-78-safe exec.
assert.deepStrictEqual(
    validateQuickKeyTarget("workspace-set:coding"),
    { target: "workspace-set:coding", kind: "workspace-set", value: "coding", error: "" }
);
assert.deepStrictEqual(
    validateQuickKeyTarget("workspace-set:dev.work_2-main"),
    { target: "workspace-set:dev.work_2-main", kind: "workspace-set", value: "dev.work_2-main", error: "" }
);
for (const badWsTarget of [
    "workspace-set:",
    "workspace-set:Coding",
    "workspace-set:-bad",
    "workspace-set:.bad",
    "workspace-set:../evil",
    "workspace-set:a;id",
    "workspace-set:" + "a".repeat(65),
]) {
    assert.strictEqual(validateQuickKeyTarget(badWsTarget).error, "invalid_target", `must reject ${badWsTarget}`);
}

const wsQkRes = upsertQuickKey([], { key: "ws", target: "workspace-set:coding", label: "" });
assert.strictEqual(wsQkRes.error, "");
const wsQkHit = matchQuickKey("ws", wsQkRes.items);
assert.ok(wsQkHit);
assert.deepStrictEqual(wsQkHit.dispatch, { kind: "workspace-set", value: "coding" });
assert.strictEqual(wsQkHit.icon, "preferences-desktop-virtualdesktops");
assert.strictEqual(wsQkHit.isQuickKey, true);
assert.strictEqual(wsQkHit.pinnedTop, true);

const sampleWsJson = JSON.stringify({
    version: 1,
    sets: [
        {
            id: "coding",
            name: "Coding\u202e Studio",
            desktopEntry: false,
            apps: [
                { desktopId: "org.kde.konsole.desktop", desktop: 1, screen: "", x: 0, y: 0, width: 0.5, height: 1 },
                { desktopId: "org.kde.kate.desktop", desktop: 1, screen: "", x: 0.5, y: 0, width: 0.5, height: 0.5 },
                { desktopId: "org.mozilla.firefox.desktop", desktop: 1, screen: "", x: 0.5, y: 0.5, width: 0.5, height: 0.5 },
            ],
        },
        {
            id: "writing",
            name: "Café Notes",
            desktopEntry: true,
            apps: [
                { desktopId: "org.kde.kate.desktop", desktop: 1, screen: "", x: 0, y: 0, width: 1, height: 1 },
            ],
        },
        { id: "../bad", name: "Bad", apps: [] },
    ],
});
const parsedWs = parseWorkspaceSets(sampleWsJson);
assert.strictEqual(parsedWs.length, 2, "invalid workspace sets dropped during parse");
assert.strictEqual(parsedWs[0].name, "Coding Studio", "BiDi stripped from workspace set name");
assert.strictEqual(parsedWs[0].appCount, 3);

// Crowded results: the primary rows (at most six), their order and Quick Key priority are
// exactly those of 053f4c69, before Review and Retry existed. matchCommands returns no review
// rows; the results view adds them after this cap (withWorkspaceReviews below).
const sixSets = Array.from({ length: 6 }, (_, i) => ({ id: "studio" + i, name: "Studio " + i, appCount: 2 }));
const setTargets = (ids) => ids.map((i) => "workspace-set:studio" + i);
const openActions = ["action:open-clipboard", "action:open-quicksettings", "action:open-presentation",
    "action:open-notifications", "action:open-fusion-settings"];
const crowdedPrimary = [
    ["six sets", "studio", "all", [], setTargets([0, 1, 2, 3, 4, 5])],
    ["built-ins, then a set sixth", "open", "all", [], openActions.concat(setTargets([0]))],
    ["the same in Actions", "open", "actions", [], openActions.concat(setTargets([0]))],
    ["a pinned set Quick Key", "open", "all", [{ key: "open", target: "workspace-set:studio3", label: "Third" }],
        setTargets([3]).concat(openActions)],
    ["a pinned action Quick Key", "open", "all", [{ key: "open", target: "action:open-clipboard", label: "Clip" }],
        openActions.concat(setTargets([0]))],
    ["a Quick Key to a set that is not saved", "set", "all", [{ key: "set", target: "workspace-set:gone", label: "Gone" }],
        ["workspace-set:gone", "action:open-quicksettings", "action:open-fusion-settings"].concat(setTargets([0, 1, 2]))],
];
for (const [what, query, scope, quickKeys, expected] of crowdedPrimary) {
    const rows = matchCommands(query, scope, quickKeys, {}, sixSets);
    assert.deepStrictEqual(rows.map((r) => r.target), expected, `${what}: the primary rows of 053f4c69, in order`);
    assert.ok(rows.every((r) => r.dispatch.kind !== "workspace-review"), `${what}: no review row among the primary rows`);
}
assert.strictEqual(matchCommands("open", "all", [{ key: "open", target: "action:open-clipboard", label: "Clip" }], {},
    sixSets)[0].id, "qk:open", "a pinned Quick Key stays first");

const wsAllMatches = matchCommands("coding", "all", [], null, parsedWs);
assert.strictEqual(wsAllMatches.length, 1);
assert.deepStrictEqual(wsAllMatches[0], {
    id: "ws:coding", quickKey: "", title: "Open Workspace Set: Coding Studio", description: "3 apps · coding",
    icon: "preferences-desktop-virtualdesktops", target: "workspace-set:coding",
    dispatch: { kind: "workspace-set", value: "coding" }, isQuickKey: false, pinnedTop: false,
});

const wsActionMatches = matchCommands("cafe notes", "actions", [], null, parsedWs);
assert.strictEqual(wsActionMatches.length, 1);
assert.strictEqual(wsActionMatches[0].title, "Open Workspace Set: Café Notes");
assert.deepStrictEqual(wsActionMatches[0].dispatch, { kind: "workspace-set", value: "writing" });

assert.deepStrictEqual(matchCommands("coding", "apps", [], null, parsedWs), [], "workspace sets hidden in apps scope");
assert.deepStrictEqual(matchCommands("coding", "files", [], null, parsedWs), [], "workspace sets hidden in files scope");
assert.deepStrictEqual(matchCommands("coding", "windows", [], null, parsedWs), [], "workspace sets hidden in windows scope");

// Exact Quick Key targeting workspace-set:coding suppresses duplicate row below it.
const wsDedup = matchCommands("coding", "all", [{ key: "coding", target: "workspace-set:coding", label: "Coding" }], null, parsedWs);
assert.strictEqual(wsDedup.filter((m) => m.target === "workspace-set:coding").length, 1);

// Helper commands use canonical 5-path HELPER_DIRS and single-quoted positional arg.
const listCmd = workspaceSetListCommand();
const openCmd = workspaceSetCommand("coding");
for (const dir of [
    '"$HOME/.local/libexec/plasma-fusion"',
    "/usr/local/libexec/plasma-fusion",
    "/usr/libexec/plasma-fusion",
    "/usr/lib/plasma-fusion",
    "/run/current-system/sw/libexec/plasma-fusion",
]) {
    assert.ok(listCmd.includes(dir), `list command includes ${dir}`);
    assert.ok(openCmd.includes(dir), `open command includes ${dir}`);
}
assert.ok(openCmd.includes("'coding'"), "open command single-quotes validated slug");
assert.strictEqual(workspaceSetCommand("../evil"), "", "open command rejects invalid slug");
assert.strictEqual(workspaceSetCommand("a;id"), "", "open command rejects shell metacharacters");

const okResult = { acknowledged: true, missingScreen: null, reused: 1, requested: 2, failed: [] };
assert.deepStrictEqual(parseWorkspaceSetResult(0, JSON.stringify(okResult)), okResult);
for (const change of [{ acknowledged: false, reused: 0 }, { missingScreen: true }]) {
    const issue = { ...okResult, ...change };
    assert.deepStrictEqual(parseWorkspaceSetResult(0, JSON.stringify(issue)), issue);
    const partial = { ...issue, failed: ["org.example.Missing.desktop"] };
    assert.deepStrictEqual(parseWorkspaceSetResult(1, JSON.stringify(partial)), partial);
    assert.strictEqual(parseWorkspaceSetResult(0, JSON.stringify(partial)), null);
}
assert.strictEqual(parseWorkspaceSetResult(1, JSON.stringify(okResult)), null);
for (const bad of ["", "{", "null", "[]", "x".repeat(8193)]) {
    assert.strictEqual(parseWorkspaceSetResult(0, bad), null);
}
for (const change of [{ acknowledged: "false" }, { missingScreen: 1 }, { reused: 12 },
    { requested: -1 }, { requested: 1.5 }, { failed: "failed" }]) {
    assert.strictEqual(parseWorkspaceSetResult(0, JSON.stringify({ ...okResult, ...change })), null);
}
for (const app of ["<b>x</b>.desktop", "../bad.desktop", "hidden\u202e.desktop", ".hidden.desktop"]) {
    assert.strictEqual(parseWorkspaceSetResult(1, JSON.stringify({ ...okResult, failed: [app] })), null);
}
// Saved desktop IDs have no length limit. Long IDs must not hide the count or the display warning.
const longIds = Array.from({ length: 12 }, (_, i) => "a".repeat(700) + i + ".desktop");
const longResult = { acknowledged: true, missingScreen: true, reused: 0, requested: 0, failed: longIds };
assert.ok(JSON.stringify(longResult).length > 8192);
assert.deepStrictEqual(parseWorkspaceSetResult(1, JSON.stringify(longResult)), longResult);
// Valid or malformed, output above the helper's store limit is rejected before parsing.
assert.strictEqual(MAX_WORKSPACE_SET_RESULT, 1024 * 1024 + 1024);
const hugeId = "a".repeat(MAX_WORKSPACE_SET_RESULT) + ".desktop";
const realParse = JSON.parse;
let parses = 0;
JSON.parse = (...args) => { parses += 1; return realParse(...args); };
try {
    for (const huge of [JSON.stringify({ ...longResult, failed: [hugeId] }), "[".repeat(MAX_WORKSPACE_SET_RESULT + 1)]) {
        assert.strictEqual(parseWorkspaceSetResult(1, huge), null);
    }
} finally {
    JSON.parse = realParse;
}
assert.strictEqual(parses, 0, "oversized output is not parsed");
assert.ok(openCmd.includes("--json"), "launcher requests structured open results");

// An older helper in the user's home can shadow a newer package. Never retry a launch.
const home = fs.mkdtempSync(path.join(os.tmpdir(), "pf-workspace-launcher-"));
try {
    const dir = path.join(home, ".local/libexec/plasma-fusion");
    fs.mkdirSync(dir, { recursive: true });
    const helper = path.join(dir, "plasma-fusion-workspace-set");
    for (const modern of [false, true]) {
        fs.writeFileSync(helper, `#!/bin/sh
if [ "$*" = "open --help" ]; then echo 'open id ${modern ? "[--json]" : ""}'; exit 0; fi
echo "$*" >> "$HOME/calls"
exit 1
`, { mode: 0o755 });
        const result = spawnSync("sh", ["-c", openCmd], { env: { ...process.env, HOME: home } });
        assert.strictEqual(result.status, 1);
        assert.strictEqual(fs.readFileSync(path.join(home, "calls"), "utf8"), modern ? "open coding --json\n" : "open coding\n");
        fs.unlinkSync(path.join(home, "calls"));
    }
} finally {
    fs.rmSync(home, { recursive: true, force: true });
}

// 9. Workspace Set Review and Retry: a separate row after each set's primary row (added after
// the six-row cap), a read-only review, explicit choices and a retry that carries only them.
{
    const sets = parseWorkspaceSets(sampleWsJson);
    for (const [query, scope, id] of [["coding", "all", "coding"], ["cafe notes", "actions", "writing"]]) {
        const primary = matchCommands(query, scope, [], null, sets);
        const rows = withWorkspaceReviews(primary, sets, null);
        assert.strictEqual(rows.length, 2);
        assert.strictEqual(rows[0], primary[0], "the Open row itself is kept");
        const review = rows[1];
        assert.deepStrictEqual(review, {
            id: "ws-review:" + id, quickKey: "", title: "Review and Retry: " + sets.find((s) => s.id === id).name,
            description: "See where each app is first; nothing changes until you choose",
            icon: "view-preview", target: "workspace-review:" + id,
            dispatch: { kind: "workspace-review", value: id }, isQuickKey: false, pinnedTop: false,
        });
        assert.strictEqual(rows[0].dispatch.kind, "workspace-set", "Open stays the first row of the set");
    }
    for (const scope of ["apps", "files", "windows"]) {
        assert.deepStrictEqual(withWorkspaceReviews(matchCommands("coding", scope, [], null, sets), sets, null), [],
            `no review row in ${scope}`);
    }
    // Localized through BuiltinActionText: the template's %1 takes the name once, literally.
    const localized = { "workspace-review": { title: "Prüfen: %1", description: "Erst ansehen" } };
    const odd = [{ id: "odd", name: "Dollar $& %1 set", appCount: 1 }];
    const loc = withWorkspaceReviews(matchCommands("dollar", "all", [], localized, odd), odd, localized);
    assert.strictEqual(loc[1].title, "Prüfen: Dollar $& %1 set");
    assert.strictEqual(loc[1].description, "Erst ansehen");
    // A Quick Key that opens a set is a set result too: its review row follows it.
    const pinned = withWorkspaceReviews(
        matchCommands("cs", "all", [{ key: "cs", target: "workspace-set:coding", label: "Code" }], null, sets), sets, null);
    assert.deepStrictEqual(pinned.slice(0, 2).map((r) => r.dispatch),
        [{ kind: "workspace-set", value: "coding" }, { kind: "workspace-review", value: "coding" }]);

    // Crowded results: every primary row stays, in its place and order, and each saved set among
    // them, the sixth included, gets its own review row directly after it.
    const reviewTargets = (ids) => ids.map((i) => "workspace-review:studio" + i);
    const expanded = {
        "six sets": [0, 1, 2, 3, 4, 5].flatMap((i) => [setTargets([i])[0], reviewTargets([i])[0]]),
        "built-ins, then a set sixth": openActions.concat(setTargets([0]), reviewTargets([0])),
        "the same in Actions": openActions.concat(setTargets([0]), reviewTargets([0])),
        "a pinned set Quick Key": setTargets([3]).concat(reviewTargets([3]), openActions),
        "a pinned action Quick Key": openActions.concat(setTargets([0]), reviewTargets([0])),
        "a Quick Key to a set that is not saved": ["workspace-set:gone", "action:open-quicksettings",
            "action:open-fusion-settings", "workspace-set:studio0", "workspace-review:studio0", "workspace-set:studio1",
            "workspace-review:studio1", "workspace-set:studio2", "workspace-review:studio2"],
    };
    for (const [what, query, scope, quickKeys] of crowdedPrimary) {
        const primary = matchCommands(query, scope, quickKeys, {}, sixSets);
        const before = JSON.stringify(primary);
        const rows = withWorkspaceReviews(primary, sixSets, {});
        assert.deepStrictEqual(rows.map((r) => r.target), expanded[what], `${what}: a review row after each set`);
        assert.deepStrictEqual(rows.filter((r) => r.dispatch.kind !== "workspace-review"), primary,
            `${what}: the primary rows themselves, unchanged and in order`);
        assert.strictEqual(JSON.stringify(primary), before, `${what}: the primary rows are not modified`);
        assert.deepStrictEqual(withWorkspaceReviews(rows, sixSets, {}), rows, `${what}: expanding twice adds nothing`);
    }
    const sixth = withWorkspaceReviews(matchCommands("studio", "all", [], {}, sixSets), sixSets, {})[11];
    assert.deepStrictEqual([sixth.title, sixth.dispatch], ["Review and Retry: Studio 5",
        { kind: "workspace-review", value: "studio5" }], "the sixth set's own review row");
    // One review row per set, even if its row came twice, and none for a set that is not saved.
    const twice = [{ target: "workspace-set:studio1", dispatch: { kind: "workspace-set", value: "studio1" } },
        { target: "workspace-set:studio1", dispatch: { kind: "workspace-set", value: "studio1" } },
        { target: "workspace-set:nope", dispatch: { kind: "workspace-set", value: "nope" } }];
    assert.deepStrictEqual(withWorkspaceReviews(twice, sixSets, {}).map((r) => r.target),
        ["workspace-set:studio1", "workspace-review:studio1", "workspace-set:studio1", "workspace-set:nope"]);
    // Saved sets as the launcher keeps them (a parsed list) or as the helper prints them (JSON).
    assert.strictEqual(withWorkspaceReviews(matchCommands("coding", "all", [], null, parsedWs), sampleWsJson, null).length, 2);
    for (const bad of [null, undefined, "", "x", 3, {}]) {
        assert.deepStrictEqual(withWorkspaceReviews(bad, sixSets, {}), [], `rows ${String(bad)}: nothing`);
        assert.deepStrictEqual(withWorkspaceReviews(matchCommands("studio", "all", [], {}, sixSets), bad, {}).length, 6,
            `sets ${String(bad)}: the primary rows alone`);
    }

    // The review command: the validated slug as a positional argument, nothing else from outside.
    const reviewCmd = workspaceReviewCommand("coding");
    assert.ok(reviewCmd.includes("'coding'") && reviewCmd.includes("--json"));
    for (const bad of ["../evil", "a;id", "Coding", "", 3, null]) {
        assert.strictEqual(workspaceReviewCommand(bad), "", `review command rejects ${bad}`);
    }

    const NOW = 1_800_000_000_000;
    const H1 = "1111111111111111";
    const H2 = "2222222222222222";
    const H3 = "3333333333333333";
    const H4 = "4444444444444444";
    const target = (over) => ({ display: "DP-1", desktop: 1, displayAvailable: true, desktopAvailable: true, tiling: false, ...over });
    const cand = (over) => ({ handle: null, display: "eDP-1", desktop: 2, x: 0, y: 0, width: 50, height: 100, state: "movable", ...over });
    const fixture = {
        available: true, set: "coding", token: "a".repeat(24), expiresAtMs: NOW + 120000,
        slots: [
            { index: 0, app: "org.kde.kate.desktop", status: "elsewhere", target: target(), omitted: 0, candidates: [
                cand({ handle: H1 }),
                cand({ state: "fullscreen", x: 10 }),
                cand({ handle: H2, state: "tiled", x: 50 }),
            ] },
            // The same window can be listed for both editor slots: one window, one slot.
            { index: 1, app: "org.kde.kate.desktop", status: "elsewhere", target: target({ desktop: 2 }), omitted: 3, candidates: [
                cand({ handle: H1 }),
                cand({ handle: H3, desktop: null, state: "movable", x: 20 }),
            ] },
            { index: 2, app: "org.kde.dolphin.desktop", status: "missing", target: target({ display: "" }), omitted: 0, candidates: [] },
            { index: 3, app: "org.kde.konsole.desktop", status: "unavailable",
              target: target({ display: "HDMI-A-1", displayAvailable: false }), omitted: 0, candidates: [] },
            { index: 4, app: "org.kde.okular.desktop", status: "waiting", target: target(), omitted: 0, candidates: [] },
            { index: 5, app: "org.kde.gwenview.desktop", status: "placed", target: target(), omitted: 0, candidates: [] },
            // A slot whose desktop tiles: never a move into it, even for a movable window with a handle.
            { index: 6, app: "org.kde.kcalc.desktop", status: "elsewhere", target: target({ tiling: true }), omitted: 0, candidates: [
                cand({ handle: H4 }),
            ] },
            { index: 7, app: "org.kde.ark.desktop", status: "unavailable",
              target: target({ desktop: 9, desktopAvailable: false }), omitted: 0, candidates: [] },
        ],
    };
    const raw = JSON.stringify(fixture);
    const review = parseWorkspaceReview(0, raw);
    assert.deepStrictEqual(review, fixture, "a valid review is read whole");
    assert.deepStrictEqual(parseWorkspaceReview(1, JSON.stringify({ available: false, reason: "timeout" })),
        { available: false, reason: "timeout" });
    assert.strictEqual(parseWorkspaceReview(1, raw), null, "exit status must match the reply");
    assert.strictEqual(parseWorkspaceReview(0, JSON.stringify({ available: false, reason: "timeout" })), null);
    assert.strictEqual(parseWorkspaceReview(1, JSON.stringify({ available: false, reason: "busy" })), null);
    // No output: why the helper could not review, for a reason the window can act on (fix round:
    // M1). 127 is the launcher's own "no helper in HELPER_DIRS"; 1 is a set the helper could not
    // find or read; 2 is a request the installed helper does not take.
    assert.deepStrictEqual(parseWorkspaceReview(127, ""), { available: false, reason: "no-helper" });
    assert.deepStrictEqual(parseWorkspaceReview(1, ""), { available: false, reason: "no-set" });
    assert.deepStrictEqual(parseWorkspaceReview(2, "\n"), { available: false, reason: "refused" });
    assert.strictEqual(parseWorkspaceReview(0, ""), null);
    assert.strictEqual(parseWorkspaceReview(1, "Traceback (most recent call last)"), null, "unreadable stays unreadable");
    const mutate = (fn) => {
        const copy = JSON.parse(raw);
        fn(copy);
        return parseWorkspaceReview(0, JSON.stringify(copy));
    };
    for (const [why, fn] of [
        ["a window title", (r) => { r.slots[0].candidates[0].title = "Secret plan"; }],
        ["a native window id as handle", (r) => { r.slots[0].candidates[0].handle = "{0c5b8f2e-5c7d}"; }],
        ["a handle on an unselectable window", (r) => { r.slots[0].candidates[1].handle = H2.replace(/2/g, "5"); }],
        ["a handle outside an elsewhere slot", (r) => { r.slots[2].candidates = [cand({ handle: H1 })]; }],
        ["a placed slot listing windows", (r) => { r.slots[5].candidates = [cand({})]; }],
        ["a repeated handle in one slot", (r) => { r.slots[1].candidates[1].handle = H1; }],
        ["an unknown status", (r) => { r.slots[0].status = "lost"; }],
        ["an unknown state", (r) => { r.slots[0].candidates[0].state = "shaded"; }],
        ["availability against the status", (r) => { r.slots[3].status = "missing"; }],
        ["slots out of order", (r) => { r.slots[1].index = 5; }],
        ["more than 8 windows", (r) => { r.slots[0].candidates = Array.from({ length: 9 }, () => cand({})); }],
        ["a position outside 0..100", (r) => { r.slots[0].candidates[0].width = 101; }],
        ["a desktop outside 1..25", (r) => { r.slots[0].target.desktop = 26; }],
        ["a display name with BiDi controls", (r) => { r.slots[0].candidates[0].display = "DP-1\u202e"; }],
        ["an unsafe app id", (r) => { r.slots[0].app = "../kate.desktop"; }],
        ["a malformed token", (r) => { r.token = "A".repeat(24); }],
        ["another set", (r) => { r.set = "../x"; }],
        ["no slots", (r) => { r.slots = []; }],
        ["an extra field", (r) => { r.activity = "1f2e"; }],
    ]) {
        assert.strictEqual(mutate(fn), null, `review rejects ${why}`);
    }
    assert.strictEqual(MAX_WORKSPACE_REVIEW_RESULT, 256 * 1024);
    assert.strictEqual(parseWorkspaceReview(0, "{".repeat(MAX_WORKSPACE_REVIEW_RESULT + 1)), null);

    // A review is used only well before KWin's 2 minute expiry.
    assert.strictEqual(workspaceReviewExpired(review, NOW), false);
    assert.strictEqual(workspaceReviewExpired(review, NOW + 116999), false);
    assert.strictEqual(workspaceReviewExpired(review, NOW + 117000), true);
    assert.strictEqual(workspaceReviewExpired(null, NOW), true);

    // Nothing is selected at first, and each unsafe or impossible choice says why.
    let selection = [];
    assert.strictEqual(selection.length, 0);
    const move = (slot, candidate) => workspaceMoveChoice(review, selection, slot, candidate);
    const launch = (slot) => workspaceLaunchChoice(review, selection, slot);
    assert.deepStrictEqual(move(0, 0), { available: true, reason: "", chosen: false });
    assert.deepStrictEqual(move(0, 1), { available: false, reason: "fullscreen", chosen: false });
    assert.deepStrictEqual(move(0, 2), { available: false, reason: "tiled", chosen: false }, "a tiled window, even with a handle");
    assert.deepStrictEqual(move(6, 0), { available: false, reason: "target-tiled", chosen: false }, "into a tiling slot, even with a handle");
    assert.deepStrictEqual(launch(2), { available: true, reason: "", chosen: false });
    assert.deepStrictEqual(launch(0), { available: false, reason: "not-missing", chosen: false });
    assert.deepStrictEqual(launch(3), { available: false, reason: "display-missing", chosen: false });
    assert.deepStrictEqual(launch(7), { available: false, reason: "desktop-missing", chosen: false });
    assert.deepStrictEqual(launch(4), { available: false, reason: "waiting", chosen: false });
    assert.deepStrictEqual(launch(5), { available: false, reason: "placed", chosen: false });
    for (const state of ["multi-desktop", "keep-above", "held", "minimized", "indistinguishable", "ambiguous"]) {
        const r = parseWorkspaceReview(0, JSON.stringify({ ...fixture, slots: [{ ...fixture.slots[0], candidates: [cand({ state })] }] }));
        assert.deepStrictEqual(workspaceMoveChoice(r, [], 0, 0), { available: false, reason: state, chosen: false });
    }
    assert.deepStrictEqual(move(9, 0), { available: false, reason: "unknown", chosen: false });
    assert.deepStrictEqual(move(0, 7), { available: false, reason: "unknown", chosen: false });

    // Choosing: one choice per slot, one slot per window, and unavailable choices change nothing.
    selection = toggleWorkspaceChoice(review, selection, 0, 0);
    assert.deepStrictEqual(selection, [{ index: 0, handle: H1 }]);
    assert.deepStrictEqual(move(0, 0), { available: true, reason: "", chosen: true });
    assert.deepStrictEqual(move(1, 0), { available: false, reason: "chosen-elsewhere", chosen: false });
    assert.deepStrictEqual(toggleWorkspaceChoice(review, selection, 1, 0), selection, "no duplicate handle");
    assert.deepStrictEqual(toggleWorkspaceChoice(review, selection, 0, 2), selection, "a tiled window stays unchosen");
    assert.deepStrictEqual(toggleWorkspaceChoice(review, selection, 6, 0), selection, "no move into a tiling slot");
    assert.deepStrictEqual(toggleWorkspaceChoice(review, selection, 3, -1), selection, "no launch on a missing display");
    selection = toggleWorkspaceChoice(review, selection, 1, 1);
    selection = toggleWorkspaceChoice(review, selection, 2, -1);
    assert.deepStrictEqual(selection, [{ index: 0, handle: H1 }, { index: 1, handle: H3 }, { index: 2, handle: "" }]);
    // Another window for slot 1 replaces its choice; choosing a chosen one again clears it.
    let changed = toggleWorkspaceChoice(review, selection, 0, 0);
    assert.deepStrictEqual(changed, [{ index: 1, handle: H3 }, { index: 2, handle: "" }]);
    changed = toggleWorkspaceChoice(review, changed, 1, 0);
    assert.deepStrictEqual(changed, [{ index: 1, handle: H1 }, { index: 2, handle: "" }]);

    // Consent belongs to one set of moves from one review; launches alone need none.
    assert.strictEqual(workspaceConsentKey(review, []), "");
    assert.strictEqual(workspaceConsentKey(review, [{ index: 2, handle: "" }]), "");
    const consent = workspaceConsentKey(review, selection);
    assert.ok(consent.length > 0);
    assert.notStrictEqual(workspaceConsentKey(review, changed), consent, "another selection, another consent");
    assert.notStrictEqual(workspaceConsentKey(review, selection.slice(0, 2)), consent, "a launch less is another selection");
    assert.strictEqual(workspaceConsentKey(review, selection.slice().reverse()), consent, "the same choices in any order");
    assert.notStrictEqual(workspaceConsentKey({ ...review, token: "b".repeat(24) }, selection), consent, "another review");

    // The retry carries the chosen slots counted from 1, as the helper's CLI numbers them.
    assert.strictEqual(workspaceRetryCommand(review, selection, false, NOW), "", "moves need explicit confirmation");
    assert.strictEqual(workspaceRetryCommand(review, [], true, NOW), "", "nothing chosen, nothing sent");
    assert.strictEqual(workspaceRetryCommand(review, selection, true, NOW + 117000), "", "an expired review sends nothing");
    for (const forged of [
        [{ index: 0, handle: H1 }, { index: 1, handle: H1 }],
        [{ index: 0, handle: H2 }],
        [{ index: 6, handle: H4 }],
        [{ index: 0, handle: "" }],
        [{ index: 3, handle: "" }],
        [{ index: 0, handle: H1 }, { index: 0, handle: H1 }],
        [{ index: 12, handle: "" }],
        [{ index: 0, handle: "1111;id" }],
    ]) {
        assert.strictEqual(workspaceRetryCommand(review, forged, true, NOW), "", `retry refuses ${JSON.stringify(forged)}`);
    }
    const launchOnly = workspaceRetryCommand(review, [{ index: 2, handle: "" }], false, NOW);
    const both = workspaceRetryCommand(review, selection, true, NOW);
    assert.ok(launchOnly.length > 0 && both.length > 0);
    const retryHome = fs.mkdtempSync(path.join(os.tmpdir(), "pf-workspace-retry-"));
    try {
        const dir = path.join(retryHome, ".local/libexec/plasma-fusion");
        fs.mkdirSync(dir, { recursive: true });
        fs.writeFileSync(path.join(dir, "plasma-fusion-workspace-set"),
            "#!/bin/sh\nfor a in \"$@\"; do printf '%s\\n' \"$a\"; done > \"$HOME/argv\"\nexit 0\n", { mode: 0o755 });
        const argv = (cmd) => {
            const run = spawnSync("sh", ["-c", cmd], { env: { ...process.env, HOME: retryHome } });
            assert.strictEqual(run.status, 0, String(run.stderr));
            return fs.readFileSync(path.join(retryHome, "argv"), "utf8").trim().split("\n");
        };
        assert.deepStrictEqual(argv(reviewCmd), ["review", "coding", "--json"]);
        assert.deepStrictEqual(argv(launchOnly), ["retry", "coding", "--token", "a".repeat(24), "--launch", "3", "--json"]);
        assert.deepStrictEqual(argv(both), ["retry", "coding", "--token", "a".repeat(24), "--move", "1=" + H1,
            "--move", "2=" + H3, "--confirm-moves", "--launch", "3", "--json"]);
    } finally {
        fs.rmSync(retryHome, { recursive: true, force: true });
    }

    // Results: read whole on exit 0 or 1, checked against what was asked.
    const result = (index, action, outcome, reason = null) =>
        ({ index, app: fixture.slots[index].app, action, outcome, reason });
    const reply = (results) => JSON.stringify({ available: true, set: "coding", results });
    const done = [result(0, "move", "moved"), result(1, "move", "requested"), result(2, "launch", "requested")];
    assert.deepStrictEqual(parseWorkspaceRetry(0, reply(done), review, selection), { available: true, complete: true, results: done });
    const partial = [result(0, "move", "moved"), result(1, "move", "declined", "window-changed"),
        result(2, "launch", "failed")];
    assert.deepStrictEqual(parseWorkspaceRetry(1, reply(partial), review, selection),
        { available: true, complete: false, results: partial }, "a partial result on exit 1 is read");
    assert.strictEqual(parseWorkspaceRetry(0, reply(partial), review, selection), null);
    assert.strictEqual(parseWorkspaceRetry(1, reply(done), review, selection), null);
    const limited = [done[0], done[1], result(2, "launch", "declined", "launch-limit")];
    assert.deepStrictEqual(parseWorkspaceRetry(1, reply(limited), review, selection),
        { available: true, complete: false, results: limited });
    // No answer from KWin: moves may stand. Refused before KWin, or no helper: nothing was sent.
    assert.deepStrictEqual(parseWorkspaceRetry(1, JSON.stringify({ available: false, reason: "timeout" }), review, selection),
        { available: false, reason: "lost" });
    assert.deepStrictEqual(parseWorkspaceRetry(2, "", review, selection), { available: false, reason: "not-sent" });
    assert.deepStrictEqual(parseWorkspaceRetry(127, "", review, selection), { available: false, reason: "not-sent" });
    assert.strictEqual(parseWorkspaceRetry(1, "Traceback", review, selection), null, "unreadable: treated as lost by the caller");
    for (const [why, results] of [
        ["another order", [done[1], done[0], done[2]]],
        ["a missing result", done.slice(0, 2)],
        ["a launch outcome for a move", [result(0, "move", "failed"), done[1], done[2]]],
        ["a reason without a decline", [result(0, "move", "moved", "placed"), done[1], done[2]]],
        ["an unknown reason", [result(0, "move", "declined", "busy"), done[1], done[2]]],
        ["a launch reason for a move", [result(0, "move", "declined", "not-missing"), done[1], done[2]]],
        ["another app", [{ ...done[0], app: "org.kde.dolphin.desktop" }, done[1], done[2]]],
        ["an approval", [done[0], done[1], result(2, "launch", "approved")]],
    ]) {
        assert.strictEqual(parseWorkspaceRetry(1, reply(results), review, selection), null, `retry result rejects ${why}`);
    }
    assert.strictEqual(parseWorkspaceRetry(0, JSON.stringify({ available: true, set: "writing", results: done }), review, selection), null);
    // The set saved again between the review and Retry: the helper declines every choice and names
    // the apps now in those places. Its answers are not taken for the apps that were chosen, and
    // the caller is told that an answer came back, not that none did.
    const declined = done.map((x) => ({ ...x, outcome: "declined", reason: "set-changed" }));
    const renamed = [{ ...declined[0], app: "org.kde.gwenview.desktop" }, declined[1],
        { ...declined[2], app: "org.kde.kcalc.desktop" }];
    assert.deepStrictEqual(parseWorkspaceRetry(1, reply(renamed), review, selection), { available: false, reason: "mismatch" },
        "an answer for other apps is a mismatch");
    assert.strictEqual(parseWorkspaceRetry(0, reply(renamed), review, selection), null, "with a wrong exit status it is unreadable");
    assert.strictEqual(parseWorkspaceRetry(1, reply([renamed[0], renamed[1], { ...renamed[2], reason: "busy" }]), review, selection),
        null, "with an unknown reason it is unreadable");
    assert.deepStrictEqual(parseWorkspaceRetry(1, reply(declined), review, selection),
        { available: true, complete: false, results: declined }, "the same apps declined: read as usual");

    // The helper's own lists (statuses, window states, retry outcomes and reasons, why KWin could
    // not answer), fed through the parsers as the helper prints them, and each with its words in
    // the review window: the three lists cannot drift apart unnoticed.
    const helperFile = path.join(__dirname, "..", "..", "..", "workspacesets", "plasma-fusion-workspace-set");
    const dump = spawnSync("python3", ["-I", "-B", "-c", [
        "import importlib.machinery, importlib.util, json, sys",
        "loader = importlib.machinery.SourceFileLoader('pf_workspace_set', sys.argv[1])",
        "m = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))",
        "sys.modules[loader.name] = m",
        "loader.exec_module(m)",
        "print(json.dumps({'statuses': sorted(m.REVIEW_STATUSES), 'states': sorted(m.CANDIDATE_STATES),",
        "    'selectable': sorted(m.SELECTABLE_STATES), 'unavailable': sorted(m.REVIEW_UNAVAILABLE),",
        "    'retryUnavailable': sorted(m.RETRY_UNAVAILABLE),",
        "    'outcomes': {k: sorted(v) for k, v in m.RETRY_OUTCOMES.items()},",
        "    'reasons': {k: sorted(v) for k, v in m.RETRY_REASONS.items()}}))",
    ].join("\n"), helperFile], { encoding: "utf8" });
    assert.strictEqual(dump.status, 0, String(dump.stderr));
    const helper = JSON.parse(dump.stdout);
    const sorted = (list) => list.slice().sort();
    assert.deepStrictEqual(sorted(WORKSPACE_REVIEW_STATUSES), helper.statuses, "review statuses as the helper's");
    assert.deepStrictEqual(sorted(WORKSPACE_REVIEW_STATES), helper.states, "window states as the helper's");
    assert.deepStrictEqual(sorted(WORKSPACE_REVIEW_UNAVAILABLE), helper.unavailable, "why KWin could not answer");
    assert.deepStrictEqual(helper.retryUnavailable, helper.unavailable, "a retry fails for the same reasons");
    assert.deepStrictEqual(sorted(WORKSPACE_RETRY_OUTCOMES.move), helper.outcomes.move, "move outcomes");
    // The helper turns KWin's launch approval into requested or failed.
    assert.deepStrictEqual(sorted(WORKSPACE_RETRY_OUTCOMES.launch),
        sorted(helper.outcomes.launch.filter((o) => o !== "approved").concat(["requested", "failed"])), "launch outcomes");
    for (const action of ["move", "launch"]) {
        assert.deepStrictEqual(sorted(WORKSPACE_RETRY_REASONS[action]), helper.reasons[action], `${action} reasons`);
    }
    const slotFor = {
        placed: { ...fixture.slots[5] },
        elsewhere: { ...fixture.slots[0] },
        waiting: { ...fixture.slots[4] },
        missing: { ...fixture.slots[2] },
        unavailable: { ...fixture.slots[3] },
    };
    for (const status of helper.statuses) {
        assert.ok(slotFor[status], `an example slot for the helper's status ${status}`);
        const r = parseWorkspaceReview(0, JSON.stringify({ ...fixture, slots: [{ ...slotFor[status], index: 0 }] }));
        assert.ok(r && r.slots[0].status === status, `the helper's status ${status} is read`);
    }
    for (const state of helper.states) {
        const handle = helper.selectable.includes(state) ? H1 : null;
        const r = parseWorkspaceReview(0, JSON.stringify({ ...fixture, slots: [{ ...fixture.slots[0], candidates: [cand({ state, handle })] }] }));
        assert.ok(r && r.slots[0].candidates[0].state === state, `the helper's window state ${state} is read`);
    }
    for (const reason of helper.unavailable) {
        assert.deepStrictEqual(parseWorkspaceReview(1, JSON.stringify({ available: false, reason })), { available: false, reason },
            `the helper's ${reason} is read`);
    }
    for (const action of ["move", "launch"]) {
        const index = action === "move" ? 0 : 2;
        const asked = [{ index, handle: action === "move" ? H1 : "" }];
        for (const reason of helper.reasons[action]) {
            const out = JSON.stringify({ available: true, set: "coding", results: [result(index, action, "declined", reason)] });
            const r = parseWorkspaceRetry(1, out, review, asked);
            assert.ok(r && r.available && r.results[0].reason === reason, `the helper's ${action} reason ${reason} is read`);
        }
    }
    // Each of them in words in the window (WorkspaceReview.qml): why a window cannot be chosen,
    // why a retry was not done, why the review could not be made.
    const qml = fs.readFileSync(path.join(__dirname, "..", "contents", "ui", "WorkspaceReview.qml"), "utf8");
    const body = (name) => {
        const m = qml.match(new RegExp("function " + name + "\\([^)]*\\)[^{]*\\{([\\s\\S]*?)\\n    \\}\\n"));
        assert.ok(m, `WorkspaceReview.qml has ${name}()`);
        return m[1];
    };
    const cases = (name) => new Set(Array.from(body(name).matchAll(/case "([a-z-]+)":/g), (m) => m[1]));
    const reasonWords = cases("reasonText");
    for (const state of helper.states.filter((st) => !helper.selectable.includes(st))) {
        assert.ok(reasonWords.has(state), `reasonText() says why a ${state} window cannot be chosen`);
    }
    const declinedWords = cases("declinedText");
    for (const reason of new Set(helper.reasons.move.concat(helper.reasons.launch))) {
        assert.ok(declinedWords.has(reason), `declinedText() says why a retry was not done: ${reason}`);
    }
    const failureWords = cases("failureText");
    for (const reason of helper.unavailable.concat(["no-helper", "no-set", "refused"])) {
        assert.ok(failureWords.has(reason), `failureText() says why the review could not be made: ${reason}`);
    }
}

console.log("commands: all checks passed");
