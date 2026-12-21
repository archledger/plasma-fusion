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

const wsAllMatches = matchCommands("coding", "all", [], null, parsedWs);
assert.strictEqual(wsAllMatches.length, 1);
assert.strictEqual(wsAllMatches[0].title, "Open Workspace Set: Coding Studio");
assert.deepStrictEqual(wsAllMatches[0].dispatch, { kind: "workspace-set", value: "coding" });
assert.strictEqual(wsAllMatches[0].icon, "preferences-desktop-virtualdesktops");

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

console.log("commands: all checks passed");
