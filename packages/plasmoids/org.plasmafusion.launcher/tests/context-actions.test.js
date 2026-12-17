// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/context-actions.js (not installed).
// Run: node tests/context-actions.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "context-actions.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });

const {
    MAX_ACTION_SCAN,
    isSafeDesktopId,
    toSequence,
    localPathFromUrl,
    hasDedicatedGpuAction,
    desktopAppId,
    shouldShowDedicatedGpu,
    dedicatedGpuCommand,
} = globalThis;

assert.strictEqual(MAX_ACTION_SCAN, 256, "MAX_ACTION_SCAN is 256");
assert.strictEqual(typeof isSafeDesktopId, "function", "defines isSafeDesktopId");
assert.strictEqual(typeof toSequence, "function", "defines toSequence");
assert.strictEqual(typeof localPathFromUrl, "function", "defines localPathFromUrl");
assert.strictEqual(typeof hasDedicatedGpuAction, "function", "defines hasDedicatedGpuAction");
assert.strictEqual(typeof desktopAppId, "function", "defines desktopAppId");
assert.strictEqual(typeof shouldShowDedicatedGpu, "function", "defines shouldShowDedicatedGpu");
assert.strictEqual(typeof dedicatedGpuCommand, "function", "defines dedicatedGpuCommand");

// toSequence(): JS Arrays, Qt 6 QVariantList-like objects, bounds, and invalid inputs.
const srcArr = [{ actionId: "a" }, { actionId: "b" }];
const seqFromArr = toSequence(srcArr);
assert.deepStrictEqual(seqFromArr, srcArr, "plain array copied cleanly");
assert.notStrictEqual(seqFromArr, srcArr, "returns a fresh array without aliasing caller");

const qVariantList = { 0: { actionId: "open" }, 1: { actionId: "forget" }, length: 2 };
assert.strictEqual(Array.isArray(qVariantList), false, "fixture is QVariantList-like, not an Array");
assert.deepStrictEqual(toSequence(qVariantList), [{ actionId: "open" }, { actionId: "forget" }],
    "converts QVariantList-like object");

const hugeArray = new Array(300);
for (let i = 0; i < hugeArray.length; ++i) {
    hugeArray[i] = i;
}
assert.strictEqual(toSequence(hugeArray).length, 256, "bounds large JS Array to MAX_ACTION_SCAN");
assert.deepStrictEqual(toSequence([1, 2, 3, 4], 2), [1, 2], "respects smaller explicit limit");
assert.deepStrictEqual(toSequence([1, 2, 3], 0), [], "limit 0 returns empty array");
assert.strictEqual(toSequence(hugeArray, 9999).length, 256, "clamps oversized explicit limit to MAX_ACTION_SCAN");

const maliciousLength = { 0: { actionId: "x" }, length: 1e9 };
const boundedMalicious = toSequence(maliciousLength);
assert.strictEqual(boundedMalicious.length, 256, "bounds malformed { length: 1e9 } object");
assert.deepStrictEqual(boundedMalicious[0], { actionId: "x" }, "preserves leading elements when bounded");

for (const bad of [
    null, undefined, "", "abc", new String("abc"), 42, true, {},
    { length: -1 }, { length: NaN }, { length: Infinity }, { length: 1.5 }, { length: "2" },
    function sample(a, b) { return [a, b]; },
]) {
    assert.deepStrictEqual(toSequence(bad), [], `non-sequence ${String(bad)} yields []`);
}

// localPathFromUrl(): local file:// URLs with empty or localhost host.
assert.strictEqual(localPathFromUrl("file:///home/user/My%20File.txt"), "/home/user/My File.txt",
    "decodes percent-encoded spaces");
assert.strictEqual(localPathFromUrl("file://localhost/tmp/a%23b"), "/tmp/a#b",
    "accepts localhost host and decodes %23");
assert.strictEqual(localPathFromUrl("FILE://LOCALHOST/tmp/Report%201.pdf"), "/tmp/Report 1.pdf",
    "accepts case-insensitive file scheme and localhost host");
assert.strictEqual(localPathFromUrl("file:///home/user/caf%C3%A9.txt"), "/home/user/café.txt",
    "decodes UTF-8 percent escapes");
assert.strictEqual(localPathFromUrl("file:///"), "/", "accepts root directory");
assert.strictEqual(localPathFromUrl("file://localhost/"), "/", "accepts localhost root directory");
assert.strictEqual(localPathFromUrl("file:///home/user/Documents/"), "/home/user/Documents/",
    "preserves directory path");
assert.strictEqual(localPathFromUrl("file:///tmp/a%3Fb%23c%25d.txt"), "/tmp/a?b#c%d.txt",
    "decodes encoded ?, # and %");
assert.strictEqual(localPathFromUrl("file:///home/user/doc.pdf#page=2"), "/home/user/doc.pdf",
    "strips unencoded fragment");
assert.strictEqual(localPathFromUrl("file:///home/user/doc.txt?rev=1"), "/home/user/doc.txt",
    "strips unencoded query");
assert.strictEqual(localPathFromUrl("file:///?foo=bar"), "/",
    "strips query on root path");

// QUrl-like value objects (as QML passes) and Node URL objects.
assert.strictEqual(
    localPathFromUrl({ toString() { return "file:///home/user/My%20Notes.md"; } }),
    "/home/user/My Notes.md",
    "accepts QUrl-like object via toString()"
);
assert.strictEqual(
    localPathFromUrl(new URL("file:///tmp/from%20url.txt")),
    "/tmp/from url.txt",
    "accepts URL instance"
);

// localPathFromUrl(): rejected hosts, schemes, empty paths, control bytes, malformed escapes.
for (const rejected of [
    "", null, undefined, 123, {}, Object.create(null),
    "file://", "file://localhost", "file://localhost?x=/etc/passwd", "file://localhost#a/b",
    "file://otherhost/home/user/a.txt",
    "file://localhost.evil/etc/hosts",
    "file://127.0.0.1/tmp/a.txt",
    "file://user@localhost/tmp/a.txt",
    "file://localhost:8080/tmp/a.txt",
    "file:/home/user/a.txt",
    "https://example.com/file.txt",
    "http://localhost/file.txt",
    "applications:org.kde.dolphin.desktop",
    "trash:/",
    "trash:///file.txt",
    "remote:/share/doc.txt",
    "smb://server/share/doc.txt",
    "recentlyused:/files",
    "/home/user/plain.txt",
    " file:///home/user/leading-space.txt",
    "file:///tmp/a\u0000b",
    "file:///tmp/a%00b",
    "file:///tmp/a\nb",
    "file:///tmp/a%0Ab",
    "file:///tmp/a%0Db",
    "file:///tmp/a%1Fb",
    "file:///tmp/a%7Fb",
    "file:///tmp/a.txt?x=\n",
    "file:///tmp/%ZZ",
    "file:///tmp/100%",
    "file:///tmp/%E0%A4",
    "file:///tmp/%2",
]) {
    assert.strictEqual(localPathFromUrl(rejected), "", `rejects ${JSON.stringify(rejected)}`);
}

// hasDedicatedGpuAction(): detects Kicker / switcheroo / prime GPU actions without duplicates.
assert.strictEqual(hasDedicatedGpuAction(null), false, "null actionList -> false");
assert.strictEqual(hasDedicatedGpuAction(undefined), false, "undefined actionList -> false");
assert.strictEqual(hasDedicatedGpuAction([]), false, "empty actionList -> false");
assert.strictEqual(hasDedicatedGpuAction("gpu"), false, "string is not an actionList");
assert.strictEqual(hasDedicatedGpuAction([
    { actionId: "editApplication", text: "Edit Application…" },
    { type: "separator" },
    { actionId: "hideApplication", text: "Hide Application" },
    { actionId: "openParentFolder", text: "Open Containing Folder" },
    { actionId: "graphicsSettings", text: "Graphics Settings" },
    { actionId: "math", text: "Discrete Math" },
    { type: "title", text: "Dedicated Graphics" },
    { type: "separator", actionId: "gpu" },
]), false, "non-GPU actions, titles and separators -> false");

for (const matchingEntry of [
    { actionId: "runOnDiscreteGpu", text: "Run" },
    { actionId: "_fusion_dgpu", text: "Launch" },
    { actionId: "switcheroo-launch", text: "Launch" },
    { actionId: "LAUNCH_DISCRETE", text: "Launch" },
    { actionId: "prime-run", text: "Launch" },
    { actionId: "DRI_PRIME", text: "Launch" },
    { actionId: "custom1", text: "Run Using Dedicated Graphics Card" },
    { actionId: "custom2", text: "Run Using &Dedicated Graphics Card" },
    { actionId: "custom3", text: "Launch on Discrete Graphics" },
    { actionId: "custom4", text: "Launch on Discrete GPU" },
    { actionId: "custom5", text: "Launch on &Dedicated GPU" },
    { actionId: "custom6", text: "Run with dedicated   gpu" },
]) {
    assert.strictEqual(
        hasDedicatedGpuAction([{ actionId: "editApplication", text: "Edit" }, matchingEntry]),
        true,
        `detects GPU action ${JSON.stringify(matchingEntry)}`
    );
}

// QVariantList-like actionList, null-prototype entries, invalid elements, and bounded scan.
assert.strictEqual(
    hasDedicatedGpuAction({
        0: { actionId: "editApplication", text: "Edit Application…" },
        1: { actionId: "runOnDiscreteGpu", text: "Run Using Dedicated Graphics Card" },
        length: 2,
    }),
    true,
    "detects GPU action inside QVariantList-like object"
);

const nullProtoEntry = Object.create(null);
nullProtoEntry.actionId = "switcheroo";
assert.strictEqual(hasDedicatedGpuAction([null, undefined, 42, "gpu", { actionId: 7 }, nullProtoEntry]),
    true, "tolerates invalid elements and null-prototype entries");

assert.strictEqual(
    hasDedicatedGpuAction({ 0: { actionId: "editApplication", text: "Edit" }, length: 1e9 }),
    false,
    "malformed { length: 1e9 } terminates cleanly within scan bound"
);

const atLimit = new Array(260).fill({ actionId: "editApplication", text: "Edit" });
atLimit[255] = { actionId: "runOnDiscreteGpu", text: "Run Using Dedicated Graphics Card" };
assert.strictEqual(hasDedicatedGpuAction(atLimit), true, "scans up to index 255");

const beyondLimit = new Array(265).fill({ actionId: "editApplication", text: "Edit" });
beyondLimit[260] = { actionId: "runOnDiscreteGpu", text: "Run Using Dedicated Graphics Card" };
assert.strictEqual(hasDedicatedGpuAction(beyondLimit), false, "stops scanning after 256 items");

// desktopAppId(): safe desktop ID extraction from favoriteId or local file:// URL basename.
assert.strictEqual(desktopAppId("org.kde.dolphin.desktop", ""), "org.kde.dolphin.desktop",
    "plain favoriteId desktop ID");
assert.strictEqual(desktopAppId("applications:org.kde.konsole.desktop", ""), "org.kde.konsole.desktop",
    "strips applications: prefix");
assert.strictEqual(desktopAppId("org.kde.kate.desktop", "file:///usr/share/applications/other.desktop"),
    "org.kde.kate.desktop", "favoriteId takes precedence when valid");
assert.strictEqual(desktopAppId("", "file:///usr/share/applications/firefox.desktop"),
    "firefox.desktop", "falls back to local file:// desktop URL basename");
assert.strictEqual(desktopAppId("preferred://browser", "file:///usr/share/applications/org.mozilla.firefox.desktop"),
    "org.mozilla.firefox.desktop", "falls back to URL when favoriteId is preferred://");
assert.strictEqual(desktopAppId("", "file://localhost/home/user/.local/share/applications/my_app-1.0.desktop"),
    "my_app-1.0.desktop", "accepts localhost desktop file URL");
assert.strictEqual(
    desktopAppId("", { toString() { return "file:///usr/share/applications/org.kde.kcalc.desktop"; } }),
    "org.kde.kcalc.desktop",
    "accepts QUrl-like object for desktop file URL"
);

for (const [fav, url] of [
    ["", ""],
    [null, undefined],
    [Object.create(null), Object.create(null)],
    ["", "file:///home/user/notes.txt"],
    ["file:///home/user/notes.txt", "file:///home/user/notes.txt"],
    ["file:///home/user/Downloads/example.desktop", "file:///home/user/Downloads/example.desktop"],
    ["file:///usr/share/applications/org.kde.dolphin.desktop", "file:///usr/share/applications/org.kde.dolphin.desktop"],
    ["", "file:///home/user/Downloads/example.desktop"],
    ["", "file:///home/user/Desktop/custom.desktop"],
    ["", "file:///home/user/Documents"],
    ["kcm_displayconfiguration", "systemsettings://kcm_displayconfiguration"],
    ["", "trash:/"],
    ["", "https://example.com/org.kde.dolphin.desktop"],
    ["", "file://otherhost/usr/share/applications/org.kde.dolphin.desktop"],
    ["../evil.desktop", ""],
    ["applications:sub/app.desktop", ""],
    ["applications:applications:app.desktop", ""],
    [".desktop", ""],
    ["..desktop", ""],
    [".hidden.desktop", ""],
    ["a..b.desktop", ""],
    ["app name.desktop", ""],
    ["org.kde.dolphin.desktop\n", ""],
    ["", "file:///tmp/bad%20name.desktop"],
    ["", "file:///tmp/dir.desktop/"],
]) {
    assert.strictEqual(desktopAppId(fav, url), "", `rejects (${JSON.stringify(fav)}, ${JSON.stringify(url)})`);
}
// Document action list (e.g. Baloo file match under /applications/) is never classified as an app.
assert.strictEqual(
    desktopAppId("", "file:///usr/share/applications/org.kde.dolphin.desktop", [
        { actionId: "openParentFolder", text: "Open Containing Folder" },
    ]),
    "",
    "rejects .desktop URL when actionList marks it as a file/document item"
);

// shouldShowDedicatedGpu(): strict boolean multi-GPU + valid appId + no existing GPU action.
assert.strictEqual(shouldShowDedicatedGpu(true, "org.kde.dolphin.desktop", []), true,
    "shows on multi-GPU for app without existing GPU action");
assert.strictEqual(shouldShowDedicatedGpu(true, "org.kde.dolphin.desktop", null), true,
    "shows when existingActions is null");
assert.strictEqual(shouldShowDedicatedGpu(true, "org.kde.dolphin.desktop", [
    { actionId: "editApplication", text: "Edit Application…" },
]), true, "shows when existing actions have no GPU option");

assert.strictEqual(shouldShowDedicatedGpu(false, "org.kde.dolphin.desktop", []), false,
    "hidden on single-GPU system");
assert.strictEqual(shouldShowDedicatedGpu(1, "org.kde.dolphin.desktop", []), false,
    "requires strict boolean true for hasMultipleGpus");
assert.strictEqual(shouldShowDedicatedGpu("true", "org.kde.dolphin.desktop", []), false,
    "rejects truthy string for hasMultipleGpus");
assert.strictEqual(shouldShowDedicatedGpu(true, "", []), false, "hidden for empty appId");
assert.strictEqual(shouldShowDedicatedGpu(true, null, []), false, "hidden for null appId");
assert.strictEqual(shouldShowDedicatedGpu(true, "../evil.desktop", []), false, "hidden for unsafe appId");
assert.strictEqual(shouldShowDedicatedGpu(true, "org.kde.dolphin.desktop", [
    { actionId: "runOnDiscreteGpu", text: "Run Using Dedicated Graphics Card" },
]), false, "suppressed when Kicker already provides GPU action");
assert.strictEqual(shouldShowDedicatedGpu(true, "org.kde.dolphin.desktop", {
    0: { actionId: "custom", text: "Launch on Dedicated GPU" },
    length: 1,
}), false, "suppressed when QVariantList-like actionList already provides GPU action");

// dedicatedGpuCommand(): constant zero-interpolation helper lookup (bypasses kstart --application
// D-Bus activation via plasma-fusion-gpu-launch).
const { execFileSync } = require("child_process");
const os = require("os");

const cmdWithSwitcheroo = dedicatedGpuCommand("org.kde.dolphin.desktop", true);
assert.ok(cmdWithSwitcheroo.includes("plasma-fusion-gpu-launch"),
    "invokes plasma-fusion-gpu-launch helper");
assert.ok(!cmdWithSwitcheroo.includes("kstart --application"),
    "does not use kstart --application which drops GPU env vars for DBusActivatable apps");
assert.ok(cmdWithSwitcheroo.includes("--switcheroo") && cmdWithSwitcheroo.includes("org.kde.dolphin.desktop"),
    "passes --switcheroo and full validated .desktop id");
assert.ok(cmdWithSwitcheroo.includes("/run/current-system/sw/libexec/plasma-fusion"),
    "searches all standard plasma-fusion libexec directories including NixOS");

const cmdWithoutSwitcheroo = dedicatedGpuCommand("com.valvesoftware.Steam.desktop", false);
assert.ok(cmdWithoutSwitcheroo.includes("plasma-fusion-gpu-launch"),
    "invokes plasma-fusion-gpu-launch helper without switcheroo");
assert.ok(cmdWithoutSwitcheroo.includes("--no-switcheroo")
    && cmdWithoutSwitcheroo.includes("com.valvesoftware.Steam.desktop"),
    "passes --no-switcheroo and full validated .desktop id");
assert.ok(!cmdWithoutSwitcheroo.includes(" --switcheroo "),
    "does not pass --switcheroo when disabled");

// Execute the generated command under sh -c with a fake helper to verify exact argument forwarding.
const tmpHome = fs.mkdtempSync(path.join(os.tmpdir(), "pf-ctx-gpu-"));
try {
    const helperDir = path.join(tmpHome, ".local", "libexec", "plasma-fusion");
    fs.mkdirSync(helperDir, { recursive: true });
    const helperPath = path.join(helperDir, "plasma-fusion-gpu-launch");
    fs.writeFileSync(helperPath, "#!/bin/sh\nprintf '%s|%s\\n' \"$1\" \"$2\"\n", { mode: 0o755 });
    const out1 = execFileSync("sh", ["-c", cmdWithSwitcheroo], {
        env: { PATH: process.env.PATH, HOME: tmpHome },
        encoding: "utf8",
    }).trim();
    assert.strictEqual(out1, "--switcheroo|org.kde.dolphin.desktop",
        "sh -c forwards --switcheroo and appId cleanly");
    const out2 = execFileSync("sh", ["-c", cmdWithoutSwitcheroo], {
        env: { PATH: process.env.PATH, HOME: tmpHome },
        encoding: "utf8",
    }).trim();
    assert.strictEqual(out2, "--no-switcheroo|com.valvesoftware.Steam.desktop",
        "sh -c forwards --no-switcheroo and appId cleanly");
} finally {
    fs.rmSync(tmpHome, { recursive: true, force: true });
}

for (const badId of [
    "", null, undefined, "org.kde.dolphin", "../evil.desktop", "a;id.desktop",
    "a$(id).desktop", "a`id`.desktop", ".hidden.desktop", "a..b.desktop", "a b.desktop",
]) {
    assert.strictEqual(dedicatedGpuCommand(badId, true), "", `rejects unsafe appId ${JSON.stringify(badId)}`);
    assert.strictEqual(dedicatedGpuCommand(badId, false), "", `rejects unsafe appId without switcheroo ${JSON.stringify(badId)}`);
}

console.log("context-actions: ok");
