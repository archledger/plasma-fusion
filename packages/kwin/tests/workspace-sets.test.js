// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of the placement script's contents/ui/WorkspaceSets.js (Named Workspace Sets pending plan
// parsing, multi-identity 1-to-1 rule matching, clamped fractional slot geometry, and window capture).
// Run: node packages/kwin/tests/workspace-sets.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "scripts", "plasmafusion-placement", "contents", "ui", "WorkspaceSets.js");
vm.runInThisContext(
    fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (l) => " ".repeat(l.length)),
    { filename: pathToFileURL(file).href }
);

const {
    parsePlan,
    hasMissingScreen,
    isExpired,
    hasRemaining,
    prunePlans,
    enqueuePlan,
    matchAnyPlan,
    windowIdentities,
    matchRule,
    slotRect,
    isOnActivity,
    resolveDesktopForPlan,
    captureWindows,
    reviewSet,
    keepReview,
    planSignature,
    randomHex,
    layoutTiles,
    reviewAnswered,
    parseRetry,
    retrySession,
    checkMove,
    checkLaunch,
    holdLaunch,
    keepLaunches,
} = globalThis;

// ---- 1. parsePlan & isExpired
const basePlanObj = {
    nonce: "nonce-1234",
    id: "coding",
    expiresAtMs: 2000000,
    reuse: true,
    apps: [
        { desktopId: "org.kde.konsole.desktop", desktop: 1, screen: "DP-1", x: 0, y: 0, width: 0.333333, height: 1 },
        { desktopId: "org.kde.konsole.desktop", desktop: 1, screen: "DP-1", x: 0.333333, y: 0, width: 0.333333, height: 1 },
        { desktopId: "org.mozilla.firefox.desktop", desktop: 2, screen: "", x: 0.666667, y: 0, width: 0.333333, height: 1 },
    ],
};
const parsedFromJson = parsePlan(JSON.stringify(basePlanObj));
assert.ok(parsedFromJson, "parses valid JSON plan");
assert.strictEqual(parsedFromJson.nonce, "nonce-1234");
assert.strictEqual(parsedFromJson.reuse, true);
assert.strictEqual(parsedFromJson.rules.length, 3);
assert.strictEqual(isExpired(parsedFromJson, 1999999), false);
assert.strictEqual(isExpired(parsedFromJson, 2000000), true);
assert.strictEqual(isExpired(parsedFromJson, 2000001), true);
assert.strictEqual(isExpired(null, 1000), true);
assert.strictEqual(hasRemaining(parsedFromJson), true);
const outputs = [{ name: "eDP-1" }, { name: "DP-1" }];
assert.strictEqual(hasMissingScreen(parsedFromJson, outputs), false, "unnamed targets accept any output");
assert.strictEqual(hasMissingScreen(parsedFromJson, [outputs[0]]), true, "unplugged DP-1");
assert.strictEqual(hasMissingScreen(parsedFromJson, [{ name: "DP-10" }]), true, "screen names must match exactly");
assert.strictEqual(hasMissingScreen(parsedFromJson, outputs), false, "a reconnect clears the warning");
// Only plans that ask get the display report; an older helper's reply has no room for it.
assert.strictEqual(parsedFromJson.reportMissingScreen, false, "a plan from an older helper does not ask");
assert.strictEqual(parsePlan({ ...basePlanObj, reportMissingScreen: true }).reportMissingScreen, true);
for (const notTrue of [false, "true", 1, {}, null]) {
    const loose = parsePlan(JSON.stringify({ ...basePlanObj, reportMissingScreen: notTrue }));
    assert.ok(loose, `a plan with reportMissingScreen ${JSON.stringify(notTrue)} still parses`);
    assert.strictEqual(loose.reportMissingScreen, false, `only true asks, not ${JSON.stringify(notTrue)}`);
}

// Invalid plans rejected cleanly.
for (const bad of [
    "",
    "{broken",
    null,
    {},
    { ...basePlanObj, nonce: "" },
    { ...basePlanObj, nonce: "bad\nnonce" },
    { ...basePlanObj, expiresAtMs: NaN },
    { ...basePlanObj, apps: [] },
    { ...basePlanObj, apps: Array.from({ length: 13 }, (_, i) => ({ desktopId: `app${i}.desktop`, desktop: 1, screen: "", x: 0, y: 0, width: 0.5, height: 0.5 })) },
    { ...basePlanObj, apps: [{ desktopId: "../evil.desktop", desktop: 1, screen: "", x: 0, y: 0, width: 0.5, height: 0.5 }] },
    { ...basePlanObj, apps: [{ desktopId: "no-suffix", desktop: 1, screen: "", x: 0, y: 0, width: 0.5, height: 0.5 }] },
    { ...basePlanObj, apps: [{ desktopId: "org.kde.konsole.desktop", desktop: 0, screen: "", x: 0, y: 0, width: 0.5, height: 0.5 }] },
    { ...basePlanObj, apps: [{ desktopId: "org.kde.konsole.desktop", desktop: 26, screen: "", x: 0, y: 0, width: 0.5, height: 0.5 }] },
    { ...basePlanObj, apps: [{ desktopId: "org.kde.konsole.desktop", desktop: 1, screen: "x".repeat(65), x: 0, y: 0, width: 0.5, height: 0.5 }] },
    { ...basePlanObj, apps: [{ desktopId: "org.kde.konsole.desktop", desktop: 1, screen: "", x: 0.6, y: 0, width: 0.5, height: 1 }] },
    { ...basePlanObj, apps: [{ desktopId: "org.kde.konsole.desktop", desktop: 1, screen: "", x: 0, y: 0, width: 0.04, height: 1 }] },
]) {
    assert.strictEqual(parsePlan(bad), null, `must reject invalid plan: ${JSON.stringify(bad)}`);
}

// Screen control/BiDi characters stripped during parsePlan.
const bidiPlan = parsePlan({
    ...basePlanObj,
    apps: [{ desktopId: "org.kde.konsole.desktop", desktop: 1, screen: "DP-1\u202e\x07", x: 0, y: 0, width: 0.5, height: 1 }],
});
assert.ok(bidiPlan);
assert.strictEqual(bidiPlan.rules[0].screen, "DP-1");

// Screen length counts Unicode codepoints (matching Python writers), not UTF-16 code units.
const emojiScreen64 = "🖥".repeat(64);
const emojiPlanOk = parsePlan({
    ...basePlanObj,
    apps: [{ desktopId: "org.kde.konsole.desktop", desktop: 1, screen: emojiScreen64, x: 0, y: 0, width: 0.5, height: 1 }],
});
assert.ok(emojiPlanOk, "64-codepoint astral-plane screen selector must be accepted");
assert.strictEqual(emojiPlanOk.rules[0].screen, emojiScreen64);
assert.strictEqual(
    parsePlan({
        ...basePlanObj,
        apps: [{ desktopId: "org.kde.konsole.desktop", desktop: 1, screen: "🖥".repeat(65), x: 0, y: 0, width: 0.5, height: 1 }],
    }),
    null,
    "65-codepoint astral-plane screen selector must be rejected"
);

// ---- 2. windowIdentities & multi-identity 1-to-1 matchRule
assert.deepStrictEqual(
    windowIdentities("firefox", "/usr/share/applications/org.mozilla.firefox.desktop"),
    ["org.mozilla.firefox", "firefox"]
);
assert.deepStrictEqual(windowIdentities("Code", "code"), ["code"]);
assert.deepStrictEqual(windowIdentities("", ""), []);

// Duplicate app instances (2x Konsole) consume distinct slots one-to-one, and the same internalId
// cannot consume two rules.
const planDup = parsePlan(basePlanObj);
const konsoleIds = windowIdentities("konsole", "org.kde.konsole");
const r0 = matchRule(planDup, konsoleIds, "win-1");
assert.ok(r0 && r0.index === 0, "first Konsole gets slot 0");
assert.strictEqual(matchRule(planDup, konsoleIds, "win-1"), null, "same internalId is never matched twice");
const r1 = matchRule(planDup, ["konsole"], "win-2");
assert.ok(r1 && r1.index === 1, "second Konsole (by resourceClass) gets slot 1");
assert.strictEqual(matchRule(planDup, konsoleIds, "win-3"), null, "third Konsole has no remaining slot");

// Firefox / Chromium / Electron resourceClass + reverse-DNS matching.
const r2 = matchRule(planDup, windowIdentities("Navigator", "firefox"), "win-ff");
assert.ok(r2 && r2.index === 2, "firefox desktopFileName matches org.mozilla.firefox.desktop");
assert.strictEqual(hasRemaining(planDup), false, "all rules consumed");

const electronPlan = parsePlan({
    nonce: "elec",
    expiresAtMs: 5000000,
    reuse: true,
    apps: [
        { desktopId: "chromium-browser.desktop", desktop: 1, screen: "", x: 0, y: 0, width: 0.5, height: 1 },
        { desktopId: "code.desktop", desktop: 1, screen: "", x: 0.5, y: 0, width: 0.5, height: 1 },
    ],
});
const mChrome = matchRule(electronPlan, windowIdentities("Chromium-browser", ""), "w-chrome");
assert.ok(mChrome && mChrome.index === 0, "Chromium matches via resourceClass");
const mCode = matchRule(electronPlan, windowIdentities("Code", ""), "w-code");
assert.ok(mCode && mCode.index === 1, "VSCode/Electron matches via resourceClass");

// StartupWMClass alias (emitted by plasma-fusion-workspace-set in IPC apply payload) matches
// windows whose resourceClass differs from the .desktop filename stem (e.g. Visual Studio Code).
const wmClassPlan = parsePlan({
    nonce: "wm-alias",
    expiresAtMs: 5000000,
    reuse: true,
    apps: [
        { desktopId: "code.desktop", wmClass: "Visual Studio Code", desktop: 1, screen: "", x: 0, y: 0, width: 0.5, height: 1 },
    ],
});
assert.ok(wmClassPlan, "parses valid wmClass alias");
const mAlias = matchRule(wmClassPlan, windowIdentities("Visual Studio Code", ""), "w-vscode-alias");
assert.ok(mAlias && mAlias.index === 0, "StartupWMClass alias matches Visual Studio Code window");
assert.strictEqual(
    parsePlan({
        nonce: "bad-wm",
        expiresAtMs: 5000000,
        reuse: true,
        apps: [{ desktopId: "code.desktop", wmClass: 123, desktop: 1, screen: "", x: 0, y: 0, width: 0.5, height: 1 }],
    }),
    null,
    "rejects non-string wmClass"
);

// XWayland Chrome/Vivaldi PWAs (resourceName="crx_<id>", resourceClass="Google-chrome") must
// match their own PWA rule rather than colliding into the parent browser's slot.
assert.deepStrictEqual(
    windowIdentities("Google-chrome", "", "crx_agimnkijcaahngcdmfeangaknmldooml"),
    ["crx_agimnkijcaahngcdmfeangaknmldooml"]
);
assert.deepStrictEqual(
    windowIdentities("Google-chrome", "/usr/share/applications/google-chrome.desktop", "crx_agimnkijcaahngcdmfeangaknmldooml"),
    ["crx_agimnkijcaahngcdmfeangaknmldooml"]
);
assert.deepStrictEqual(
    windowIdentities("Vivaldi-stable", "vivaldi-stable", "crx_mpnpojknpmmopombnjdcgaaiekajbnjb"),
    ["crx_mpnpojknpmmopombnjdcgaaiekajbnjb"]
);
assert.deepStrictEqual(
    windowIdentities("Google-chrome", "chrome-agimnkijcaahngcdmfeangaknmldooml-Default", "crx_agimnkijcaahngcdmfeangaknmldooml"),
    ["chrome-agimnkijcaahngcdmfeangaknmldooml-default", "crx_agimnkijcaahngcdmfeangaknmldooml"]
);
assert.deepStrictEqual(
    windowIdentities("Google-chrome", "google-chrome", "google-chrome"),
    ["google-chrome"]
);
{
    const pwaPlan = parsePlan({
        nonce: "xwayland-pwa",
        expiresAtMs: 5000000,
        reuse: true,
        apps: [
            { desktopId: "google-chrome.desktop", desktop: 1, screen: "", x: 0, y: 0, width: 0.5, height: 1 },
            {
                desktopId: "chrome-agimnkijcaahngcdmfeangaknmldooml-Default.desktop",
                wmClass: "crx_agimnkijcaahngcdmfeangaknmldooml",
                desktop: 1, screen: "", x: 0.5, y: 0, width: 0.5, height: 1,
            },
        ],
    });
    assert.ok(pwaPlan);
    const hitPwa = matchRule(
        pwaPlan,
        windowIdentities("Google-chrome", "google-chrome", "crx_agimnkijcaahngcdmfeangaknmldooml"),
        "w-pwa"
    );
    assert.ok(hitPwa && hitPwa.index === 1, "XWayland Chrome PWA matches its own PWA rule instead of stealing google-chrome");
    const hitBrowser = matchRule(
        pwaPlan,
        windowIdentities("Google-chrome", "google-chrome", "google-chrome"),
        "w-browser"
    );
    assert.ok(hitBrowser && hitBrowser.index === 0, "main Chrome browser matches slot 0");
}

// ---- 2b. Overlapping plan queue preserves earlier active plans until consumed or expired
{
    const planA = parsePlan({
        nonce: "nonce-a",
        expiresAtMs: 5000,
        reuse: true,
        apps: [{ desktopId: "org.kde.konsole.desktop", desktop: 1, screen: "", x: 0, y: 0, width: 0.5, height: 1 }],
    });
    const planB = parsePlan({
        nonce: "nonce-b",
        expiresAtMs: 6000,
        reuse: true,
        apps: [{ desktopId: "org.kde.kate.desktop", desktop: 2, screen: "", x: 0.5, y: 0, width: 0.5, height: 1 }],
    });
    let queue = [];
    queue = enqueuePlan(queue, planA, 1000);
    queue = enqueuePlan(queue, planB, 1100);
    assert.strictEqual(queue.length, 2, "overlapping plan B preserves pending plan A");
    assert.strictEqual(enqueuePlan(queue, planB, 1100).length, 2, "duplicate nonce ignored");

    const hitA = matchAnyPlan(queue, windowIdentities("konsole", "org.kde.konsole"), "w-a", 2000);
    assert.ok(hitA.rule && hitA.plan.nonce === "nonce-a", "plan A still matches after plan B queued");
    assert.strictEqual(hitA.plans.length, 1, "exhausted plan A pruned while plan B stays queued");
    assert.strictEqual(hitA.plans[0].nonce, "nonce-b");

    const hitB = matchAnyPlan(hitA.plans, windowIdentities("kate", "org.kde.kate"), "w-b", 2100);
    assert.ok(hitB.rule && hitB.plan.nonce === "nonce-b", "plan B matches its own window");
    assert.strictEqual(hitB.plans.length, 0, "queue empty once all rules consumed");

    assert.strictEqual(prunePlans([parsePlan({
        nonce: "expired",
        expiresAtMs: 1000,
        reuse: true,
        apps: [{ desktopId: "org.kde.kate.desktop", desktop: 1, screen: "", x: 0, y: 0, width: 1, height: 1 }],
    })], 1500).length, 0, "expired plans pruned cleanly");
}

// ---- 3. slotRect clamped strictly inside area
const area = { x: 1920, y: 34, width: 1440, height: 866 };
assert.deepStrictEqual(
    slotRect(area, { x: 0, y: 0, width: 0.5, height: 1 }),
    { x: 1920, y: 34, width: 720, height: 866 }
);
assert.deepStrictEqual(
    slotRect(area, { x: 0.5, y: 0.5, width: 0.5, height: 0.5 }),
    { x: 2640, y: 467, width: 720, height: 433 }
);
const clamped = slotRect(area, { x: 0.6667, y: 0, width: 0.334, height: 1.0 });
assert.ok(clamped.x >= area.x && clamped.x + clamped.width <= area.x + area.width, "width clamped inside area");
assert.ok(clamped.y >= area.y && clamped.y + clamped.height <= area.y + area.height, "height clamped inside area");
assert.strictEqual(slotRect({ x: 0, y: 0, width: 0, height: 800 }, { x: 0, y: 0, width: 0.5, height: 1 }), null);

// ---- 4. captureWindows filters non-normal / special / modal / skipTaskbar / skipSwitcher / destroyed
const workArea = { x: 0, y: 34, width: 1440, height: 866 };
const mockWindows = [
    { deleted: false, normalWindow: false, specialWindow: true, modal: false, skipTaskbar: false, skipSwitcher: false, desktopFileName: "plasmashell", resourceClass: "plasmashell", frameGeometry: { x: 0, y: 0, width: 1440, height: 34 } },
    { deleted: false, normalWindow: true, specialWindow: false, modal: true, skipTaskbar: false, skipSwitcher: false, desktopFileName: "org.kde.kdialog", resourceClass: "kdialog", frameGeometry: { x: 100, y: 100, width: 400, height: 300 } },
    { deleted: false, normalWindow: true, specialWindow: false, modal: false, skipTaskbar: true, skipSwitcher: false, desktopFileName: "org.kde.yakuake", resourceClass: "yakuake", frameGeometry: { x: 0, y: 34, width: 1440, height: 400 } },
    { deleted: false, normalWindow: true, specialWindow: false, modal: false, skipTaskbar: false, skipSwitcher: true, desktopFileName: "org.kde.klipper", resourceClass: "klipper", frameGeometry: { x: 0, y: 34, width: 300, height: 300 } },
    { deleted: true, normalWindow: true, specialWindow: false, modal: false, skipTaskbar: false, skipSwitcher: false, desktopFileName: "org.kde.dolphin", resourceClass: "dolphin", frameGeometry: { x: 0, y: 34, width: 720, height: 866 } },
    { normalWindow: true, desktopFileName: "org.kde.destroyed", frameGeometry: { x: 0, y: 34, width: 720, height: 866 } },
    { deleted: false, normalWindow: true, specialWindow: false, modal: false, skipTaskbar: false, skipSwitcher: false, desktopFileName: "org.kde.konsole", resourceClass: "konsole", output: { name: "DP-1\u202e" }, desk: 1, frameGeometry: { x: 0, y: 34, width: 720, height: 866 } },
    { deleted: false, normalWindow: true, specialWindow: false, modal: false, skipTaskbar: false, skipSwitcher: false, desktopFileName: "/usr/share/applications/org.kde.kate.desktop", resourceClass: "kate", output: { name: "DP-1" }, desk: 1, frameGeometry: { x: 720, y: 34, width: 720, height: 433 } },
    { deleted: false, normalWindow: true, specialWindow: false, modal: false, skipTaskbar: false, skipSwitcher: false, desktopFileName: "", resourceClass: "firefox", output: { name: "HDMI-A-1" }, desk: 2, frameGeometry: { x: 720, y: 467, width: 720, height: 433 } },
];
const captured = captureWindows(mockWindows, () => workArea, (w) => w.desk);
assert.strictEqual(captured.length, 3, "only the 3 eligible normal windows captured");
assert.deepStrictEqual(captured[0], {
    desktopId: "org.kde.konsole.desktop",
    desktop: 1,
    screen: "DP-1",
    x: 0,
    y: 0,
    width: 0.5,
    height: 1,
});
assert.deepStrictEqual(captured[1], {
    desktopId: "org.kde.kate.desktop",
    desktop: 1,
    screen: "DP-1",
    x: 0.5,
    y: 0,
    width: 0.5,
    height: 0.5,
});
assert.deepStrictEqual(captured[2], {
    desktopId: "firefox.desktop",
    resourceClass: "firefox",
    desktop: 2,
    screen: "HDMI-A-1",
    x: 0.5,
    y: 0.5,
    width: 0.5,
    height: 0.5,
});

// Window without desktopFileName preserves raw resourceClass for installed .desktop resolution.
const classOnly = captureWindows(
    [{
        deleted: false,
        normalWindow: true,
        specialWindow: false,
        modal: false,
        skipTaskbar: false,
        skipSwitcher: false,
        desktopFileName: "",
        resourceClass: "Code",
        output: { name: "DP-1" },
        frameGeometry: { x: 0, y: 34, width: 720, height: 866 },
    }, {
        deleted: false,
        normalWindow: true,
        specialWindow: false,
        modal: false,
        skipTaskbar: false,
        skipSwitcher: false,
        desktopFileName: "",
        resourceClass: "Visual Studio Code",
        output: { name: "DP-1" },
        frameGeometry: { x: 720, y: 34, width: 720, height: 866 },
    }],
    () => workArea,
    () => 1
);
assert.strictEqual(classOnly.length, 2);
assert.strictEqual(classOnly[0].desktopId, "Code.desktop");
assert.strictEqual(classOnly[0].resourceClass, "Code");
assert.strictEqual(classOnly[1].desktopId, "");
assert.strictEqual(classOnly[1].resourceClass, "Visual Studio Code");

// XWayland Chrome PWA capture keeps its distinct crx_<id> identity instead of collapsing to google-chrome.
const pwaCaptured = captureWindows(
    [{
        deleted: false,
        normalWindow: true,
        specialWindow: false,
        modal: false,
        skipTaskbar: false,
        skipSwitcher: false,
        desktopFileName: "google-chrome",
        resourceClass: "Google-chrome",
        resourceName: "crx_agimnkijcaahngcdmfeangaknmldooml",
        output: { name: "DP-1" },
        frameGeometry: { x: 0, y: 34, width: 720, height: 866 },
    }, {
        deleted: false,
        normalWindow: true,
        specialWindow: false,
        modal: false,
        skipTaskbar: false,
        skipSwitcher: false,
        desktopFileName: "google-chrome",
        resourceClass: "Google-chrome",
        resourceName: "google-chrome",
        output: { name: "DP-1" },
        frameGeometry: { x: 720, y: 34, width: 720, height: 866 },
    }],
    () => workArea,
    () => 1
);
assert.strictEqual(pwaCaptured.length, 2);
assert.strictEqual(pwaCaptured[0].desktopId, "crx_agimnkijcaahngcdmfeangaknmldooml.desktop");
assert.strictEqual(pwaCaptured[0].resourceClass, "crx_agimnkijcaahngcdmfeangaknmldooml");
assert.strictEqual(pwaCaptured[1].desktopId, "google-chrome.desktop");
assert.strictEqual(pwaCaptured[1].resourceClass, undefined);

// Capped at 12 captured windows.
const manyWindows = Array.from({ length: 16 }, (_, i) => ({
    deleted: false,
    normalWindow: true,
    specialWindow: false,
    modal: false,
    skipTaskbar: false,
    skipSwitcher: false,
    desktopFileName: `org.example.app${i}`,
    resourceClass: `app${i}`,
    output: { name: "DP-1" },
    frameGeometry: { x: 0, y: 34, width: 720, height: 866 },
}));
assert.strictEqual(captureWindows(manyWindows, () => workArea, () => 1).length, 12, "capture capped at 12 apps");

// Activity filtering: all-activity ([]), matching activity, and QStringList-like collections.
assert.strictEqual(isOnActivity([], "act-work"), true, "empty activities means all activities");
assert.strictEqual(isOnActivity(["act-work"], "act-work"), true, "matching activity included");
assert.strictEqual(isOnActivity(["act-other"], "act-work"), false, "other activity excluded");
assert.strictEqual(isOnActivity({ length: 1, 0: "act-other" }, "act-work"), false, "QStringList-like other activity excluded");
assert.strictEqual(isOnActivity({ length: 2, 0: "act-other", 1: "act-work" }, "act-work"), true, "QStringList-like multi-activity matched");

const actFiltered = captureWindows(
    [
        {
            deleted: false, normalWindow: true, specialWindow: false, modal: false,
            skipTaskbar: false, skipSwitcher: false, desktopFileName: "org.kde.konsole",
            activities: [], output: { name: "DP-1" },
            frameGeometry: { x: 0, y: 34, width: 720, height: 866 },
        },
        {
            deleted: false, normalWindow: true, specialWindow: false, modal: false,
            skipTaskbar: false, skipSwitcher: false, desktopFileName: "org.kde.kate",
            activities: ["act-other"], output: { name: "DP-1" },
            frameGeometry: { x: 720, y: 34, width: 720, height: 866 },
        },
        {
            deleted: false, normalWindow: true, specialWindow: false, modal: false,
            skipTaskbar: false, skipSwitcher: false, desktopFileName: "org.kde.dolphin",
            activities: ["act-work"], output: { name: "DP-1" },
            frameGeometry: { x: 720, y: 34, width: 720, height: 866 },
        },
    ],
    () => workArea,
    () => 1,
    "act-work"
);
assert.deepStrictEqual(actFiltered.map((x) => x.desktopId), ["org.kde.konsole.desktop", "org.kde.dolphin.desktop"], "captureWindows excludes windows restricted to other activities");

// ---- 5. resolveDesktopForPlan retains stable desktop ids across dynamic-workspaces pruning
{
    const plan = parsePlan({
        nonce: "nonce-dyn-prune",
        id: "dyn",
        expiresAtMs: 9000000,
        apps: [
            { desktopId: "org.kde.konsole.desktop", desktop: 6, screen: "", x: 0, y: 0, width: 0.5, height: 1 },
            { desktopId: "org.kde.kate.desktop", desktop: 6, screen: "", x: 0.5, y: 0, width: 0.5, height: 1 },
            { desktopId: "org.kde.dolphin.desktop", desktop: 5, screen: "", x: 0, y: 0, width: 1, height: 1 },
        ],
    });
    assert.ok(plan);
    let nextId = 6;
    let liveDesktops = [
        { id: "d1" },
        { id: "d2" },
        { id: "d3" },
        { id: "d4" },
        { id: "d5" },
    ];
    const ensureCount = (target) => {
        while (liveDesktops.length < target && liveDesktops.length < 25) {
            liveDesktops.push({ id: "d" + nextId });
            nextId += 1;
        }
    };
    const first = resolveDesktopForPlan(plan, 6, () => liveDesktops, ensureCount);
    assert.strictEqual(first.id, "d6", "first app targeting desktop 6 creates and pins d6");
    assert.strictEqual(liveDesktops.length, 6);

    // Dynamic workspaces prunes empty desktop 5 (d5) and appends a trailing empty desktop (d7).
    liveDesktops = [
        { id: "d1" },
        { id: "d2" },
        { id: "d3" },
        { id: "d4" },
        { id: "d6" },
        { id: "d7" },
    ];
    const second = resolveDesktopForPlan(plan, 6, () => liveDesktops, ensureCount);
    assert.strictEqual(second.id, "d6", "second app targeting desktop 6 still lands on d6 despite pruning");

    // An app targeting saved desktop 5 must not collide onto d6 (already pinned to desktop 6).
    const third = resolveDesktopForPlan(plan, 5, () => liveDesktops, ensureCount);
    assert.strictEqual(third.id, "d7", "distinct saved desktop avoids desktop already pinned to another saved desktop");
    const thirdAgain = resolveDesktopForPlan(plan, 5, () => liveDesktops, ensureCount);
    assert.strictEqual(thirdAgain.id, "d7", "subsequent app targeting desktop 5 reuses pinned d7");
}

// Multi-profile PWA rule matching: exact desktopFileName match must beat an earlier rule's shared CRX alias.
{
    const plan = parsePlan(JSON.stringify({
        nonce: "pwa-multi-profile",
        setId: "profiles",
        createdAtMs: 1000,
        expiresAtMs: 60000,
        apps: [
            {
                desktopId: "chrome-agimnkijcaahngcdmfeangaknmldooml-Default.desktop",
                wmClass: "crx_agimnkijcaahngcdmfeangaknmldooml",
                desktop: 1,
                screen: "",
                x: 0.0,
                y: 0.0,
                width: 0.5,
                height: 1.0,
            },
            {
                desktopId: "chrome-agimnkijcaahngcdmfeangaknmldooml-Profile_1.desktop",
                wmClass: "crx_agimnkijcaahngcdmfeangaknmldooml",
                desktop: 2,
                screen: "",
                x: 0.5,
                y: 0.0,
                width: 0.5,
                height: 1.0,
            },
        ],
    }), 2000);
    const pending = plan;
    const profile1Ids = windowIdentities(
        "Google-chrome",
        "chrome-agimnkijcaahngcdmfeangaknmldooml-Profile_1",
        "crx_agimnkijcaahngcdmfeangaknmldooml"
    );
    const mProfile1 = matchRule(pending, profile1Ids, "win-profile-1");
    assert.ok(mProfile1, "Profile_1 PWA window matched");
    assert.strictEqual(
        mProfile1.desktopId,
        "chrome-agimnkijcaahngcdmfeangaknmldooml-Profile_1.desktop",
        "exact desktopFileName match wins over earlier Default rule sharing crx_* StartupWMClass"
    );
    assert.strictEqual(mProfile1.desktop, 2);

    // XWayland fallback with only crx_* resourceName still matches the remaining Default rule via alias.
    const defaultAliasIds = windowIdentities(
        "Google-chrome",
        "google-chrome",
        "crx_agimnkijcaahngcdmfeangaknmldooml"
    );
    const mDefault = matchRule(pending, defaultAliasIds, "win-default");
    assert.ok(mDefault, "Default XWayland PWA window matched via crx_* alias fallback");
    assert.strictEqual(mDefault.desktopId, "chrome-agimnkijcaahngcdmfeangaknmldooml-Default.desktop");
    assert.strictEqual(mDefault.desktop, 1);
}

// ---- 6. reviewSet: a read-only look at a saved set, with expiring opaque handles
{
    const NOW = 1000000;
    const kateLeft = { desktopId: "org.kde.kate.desktop", desktop: 1, screen: "DP-1", x: 0, y: 0, width: 0.5, height: 1 };
    const kateRight = { ...kateLeft, x: 0.5 };
    const reviewPlan = apps => parsePlan({ nonce: "review-1", id: "desk", expiresAtMs: NOW + 5000, apps: apps });
    // DP-1 and eDP-1 have different logical areas, as displays at different scales do.
    const areas = {
        "DP-1": { x: 0, y: 0, width: 1000, height: 800 },
        "eDP-1": { x: 1000, y: 0, width: 1280, height: 720 },
    };
    const makeView = (windows, extra) => Object.assign({
        displays: ["DP-1", "eDP-1"],
        desktopCount: 2,
        tilingFor: () => false,
        pending: [],
        areaFor: (display, desktop) => (desktop >= 1 && desktop <= 2 ? areas[display] || null : null),
        windows: windows,
    }, extra || {});
    const kate = (key, display, frame, extra) => Object.assign({
        key: key,
        identities: windowIdentities("kate", "org.kde.kate"),
        display: display,
        desktops: [1],
        allDesktops: false,
        fullScreen: false,
        held: false,
        tiled: false,
        acrossScreens: true,
        frame: frame,
        area: areas[display],
    }, extra || {});
    let counter = 0;
    const hex = n => (++counter).toString(16).padStart(n, "0");
    const clone = value => JSON.parse(JSON.stringify(value));
    const leftOfLaptop = { x: 1000, y: 0, width: 640, height: 720 };
    const rightOfLaptop = { x: 1640, y: 0, width: 640, height: 720 };

    // Two editors: each slot offers both, told apart by display, desktop and position.
    {
        const plan = reviewPlan([kateLeft, kateRight]);
        const windows = [kate("{win-a}", "eDP-1", leftOfLaptop), kate("{win-b}", "eDP-1", rightOfLaptop)];
        const planBefore = clone(plan);
        const windowsBefore = clone(windows);
        const { reply, session } = reviewSet(plan, makeView(windows), NOW, hex);
        assert.deepStrictEqual(clone(plan), planBefore, "a review consumes no rule of the plan");
        assert.deepStrictEqual(clone(windows), windowsBefore, "a review changes no window");
        assert.strictEqual(reply.slots.length, 2);
        for (const slot of reply.slots) {
            assert.strictEqual(slot.status, "elsewhere");
            assert.deepStrictEqual(slot.target, {
                display: "DP-1", desktop: 1, displayAvailable: true, desktopAvailable: true, tiling: false,
            });
            assert.deepStrictEqual(slot.candidates.map(c => [c.display, c.desktop, c.x, c.y, c.width, c.height, c.state]), [
                ["eDP-1", 1, 0, 0, 50, 100, "movable"],
                ["eDP-1", 1, 50, 0, 50, 100, "movable"],
            ]);
            assert.strictEqual(slot.omitted, 0);
        }
        const [first, second] = reply.slots[0].candidates.map(c => c.handle);
        assert.notStrictEqual(first, second, "two windows get two handles");
        assert.deepStrictEqual(reply.slots[1].candidates.map(c => c.handle), [first, second],
            "a window keeps one handle across the slots it could fill");
        assert.deepStrictEqual({ ...session.handles }, { [first]: "{win-a}", [second]: "{win-b}" });
        assert.strictEqual(session.handles.constructor, undefined, "a handle lookup never reaches Object.prototype");
        assert.strictEqual(session.setId, "desk");
        assert.strictEqual(session.token, reply.token);
        assert.strictEqual(session.signature, planSignature(plan));
        const text = JSON.stringify(reply);
        assert.ok(!text.includes("win-") && !text.includes("kate"), "the reply holds no window id or identity");
        assert.ok(reply.expiresAtMs > NOW && reply.expiresAtMs <= NOW + 300000, "handles expire soon");
        assert.strictEqual(session.expiresAtMs, reply.expiresAtMs);
    }

    // Placed only where the window is observed: target display, desktop and position.
    {
        const plan = reviewPlan([kateLeft, kateRight]);
        const placedNear = kate("{win-a}", "DP-1", { x: 2, y: 1, width: 497, height: 799 });
        const slot = review => review.reply.slots;
        let slots = slot(reviewSet(plan, makeView([placedNear]), NOW, hex));
        assert.strictEqual(slots[0].status, "placed", "a few pixels off still counts as placed");
        assert.deepStrictEqual(slots[0].candidates, []);
        assert.strictEqual(slots[1].status, "missing", "a placed window is not offered to another slot");
        slots = slot(reviewSet(plan, makeView([kate("{win-a}", "DP-1", { x: 12, y: 0, width: 500, height: 800 })]), NOW, hex));
        assert.strictEqual(slots[0].status, "elsewhere", "12 px away is not placed");
        slots = slot(reviewSet(plan, makeView([kate("{win-a}", "DP-1", { x: 0, y: 0, width: 500, height: 800 }, { desktops: [2] })]), NOW, hex));
        assert.strictEqual(slots[0].status, "elsewhere", "the right spot on another desktop is not placed");
        slots = slot(reviewSet(plan, makeView([kate("{win-a}", "DP-1", { x: 0, y: 0, width: 500, height: 800 }, { fullScreen: true })]), NOW, hex));
        assert.strictEqual(slots[0].status, "elsewhere", "a full-screen window is not placed");
        // Each display's own logical area decides, as with mixed scaling.
        const laptopLeft = { ...kateLeft, screen: "eDP-1" };
        slots = slot(reviewSet(reviewPlan([laptopLeft, kateLeft, { ...kateLeft, screen: "" }]),
            makeView([kate("{win-a}", "eDP-1", leftOfLaptop), kate("{win-b}", "eDP-1", leftOfLaptop)]), NOW, hex));
        assert.deepStrictEqual(slots.map(s => s.status), ["placed", "missing", "placed"]);
        assert.strictEqual(slots[2].target.display, "", "a slot without a display accepts the window's own");
    }

    // Matches that cannot be told apart are offered without a handle; unsafe windows never get one.
    {
        const plan = reviewPlan([kateLeft]);
        const windows = [
            kate("{a}", "eDP-1", leftOfLaptop),
            kate("{b}", "eDP-1", leftOfLaptop),
            kate("{c}", "eDP-1", rightOfLaptop),
            kate("{d}", "DP-1", { x: 0, y: 400, width: 500, height: 400 }, { fullScreen: true, held: true }),
            kate("{e}", "DP-1", { x: 500, y: 400, width: 500, height: 400 }, { allDesktops: true, desktops: [] }),
            kate("{e2}", "DP-1", { x: 750, y: 400, width: 250, height: 400 }, { desktops: [1, 2] }),
            kate("{f}", "DP-1", { x: 0, y: 0, width: 250, height: 400 }, { held: true }),
            kate("{g}", "DP-1", { x: 250, y: 0, width: 250, height: 400 }, { tiled: true }),
            Object.assign(kate("{h}", "DP-1", leftOfLaptop), { identities: windowIdentities("firefox", "firefox") }),
        ];
        const { reply, session } = reviewSet(plan, makeView(windows), NOW, hex);
        const candidates = reply.slots[0].candidates;
        assert.deepStrictEqual(candidates.map(c => c.state),
            ["indistinguishable", "indistinguishable", "movable", "fullscreen", "multi-desktop", "multi-desktop", "held", "tiled"]);
        assert.deepStrictEqual(candidates.map(c => c.handle !== null),
            [false, false, true, false, false, false, false, true]);
        assert.strictEqual(candidates[4].desktop, null, "a window on all desktops has no single desktop");
        assert.strictEqual(candidates[5].desktop, null, "nor has a window on two of them");
        assert.deepStrictEqual(Object.values(session.handles).sort(), ["{c}", "{g}"]);
    }

    // Missing displays and desktops are unavailable targets: nothing to choose there.
    {
        const plan = reviewPlan([{ ...kateLeft, screen: "HDMI-1" }, { ...kateLeft, desktop: 3 }, { ...kateRight, screen: "" }]);
        const view = makeView([kate("{a}", "eDP-1", leftOfLaptop)]);
        const { reply, session } = reviewSet(plan, view, NOW, hex);
        assert.deepStrictEqual(reply.slots.map(s => s.status), ["unavailable", "unavailable", "elsewhere"]);
        assert.deepStrictEqual(reply.slots.map(s => [s.target.displayAvailable, s.target.desktopAvailable]),
            [[false, true], [true, false], [true, true]]);
        assert.ok(reply.slots[0].candidates.length === 1 && reply.slots[0].candidates[0].handle === null);
        assert.ok(reply.slots[1].candidates.length === 1 && reply.slots[1].candidates[0].handle === null);
        assert.strictEqual(Object.keys(session.handles).length, 1, "only the available slot hands out a handle");
        assert.strictEqual(view.desktopCount, 2, "no desktop is added");
    }

    // A target desktop with automatic tiling is reported, never changed.
    {
        const asked = [];
        const tilingFor = (display, desktop) => {
            asked.push([display, desktop]);
            return display === "DP-1" && desktop === 1;
        };
        const tiled = reviewSet(reviewPlan([kateLeft, { ...kateLeft, screen: "eDP-1" }]), makeView([], { tilingFor }), NOW, hex);
        assert.deepStrictEqual(tiled.reply.slots.map(s => s.target.tiling), [true, false]);
        assert.deepStrictEqual(asked, [["DP-1", 1], ["eDP-1", 1]], "each slot asks about its own display and desktop");
        assert.strictEqual(tiled.reply.slots[0].status, "missing");
    }

    // A slot an Open of the same set still waits for is Waiting, with nothing to choose.
    {
        const plan = reviewPlan([kateLeft, kateRight]);
        const open = parsePlan({ nonce: "open-1", id: "desk", expiresAtMs: NOW + 2000, apps: [kateLeft, kateRight] });
        open.rules[0].matched = true;
        const windows = [kate("{a}", "eDP-1", leftOfLaptop)];
        const pendingBefore = clone([open]);
        let slots = reviewSet(plan, makeView(windows, { pending: [open] }), NOW, hex).reply.slots;
        assert.deepStrictEqual(slots.map(s => s.status), ["elsewhere", "waiting"]);
        assert.ok(slots[1].candidates.every(c => c.handle === null), "no handle while a launch is pending");
        assert.deepStrictEqual(clone([open]), pendingBefore, "the pending Open is left alone");
        const expired = { ...open, expiresAtMs: NOW };
        const otherSet = { ...open, id: "other" };
        const otherApp = parsePlan({ nonce: "open-2", id: "desk", expiresAtMs: NOW + 2000,
            apps: [kateLeft, { ...kateRight, desktopId: "org.kde.dolphin.desktop" }] });
        // An Open of the set before it was saved again with another slot.
        const resaved = parsePlan({ nonce: "open-3", id: "desk", expiresAtMs: NOW + 2000,
            apps: [kateLeft, kateRight, { ...kateLeft, desktop: 2 }] });
        for (const pending of [expired, otherSet, otherApp, resaved]) {
            slots = reviewSet(plan, makeView(windows, { pending: [pending] }), NOW, hex).reply.slots;
            assert.strictEqual(slots[1].status, "elsewhere", `not waiting for ${pending.nonce}/${pending.id}`);
        }
    }

    // Bounded: at most eight windows per slot, the rest counted.
    {
        const many = Array.from({ length: 10 }, (_, i) => kate(`{m${i}}`, "DP-1", { x: i * 40, y: 0, width: 300, height: 300 }));
        const { reply, session } = reviewSet(reviewPlan([kateLeft]), makeView(many), NOW, hex);
        assert.strictEqual(reply.slots[0].candidates.length, 8);
        assert.strictEqual(reply.slots[0].omitted, 2);
        assert.strictEqual(Object.keys(session.handles).length, 8);
    }

    // Handles stay unique even when the random source repeats itself.
    {
        let calls = 0;
        const stuck = n => (calls++ < 3 ? "a" : calls.toString(16)).repeat(n).slice(0, n);
        const windows = [kate("{a}", "eDP-1", leftOfLaptop), kate("{b}", "eDP-1", rightOfLaptop)];
        const { reply, session } = reviewSet(reviewPlan([kateLeft]), makeView(windows), NOW, stuck);
        const handles = reply.slots[0].candidates.map(c => c.handle);
        assert.strictEqual(new Set(handles).size, 2);
        assert.strictEqual(Object.keys(session.handles).length, 2);
    }

    // A window whose display reports no area still gets whole-number positions.
    {
        const odd = [kate("{z}", "eDP-1", leftOfLaptop, { area: { x: 0, y: 0, width: 0, height: 0 } }),
            kate("{n}", "DP-1", leftOfLaptop, { area: null })];
        const c = reviewSet(reviewPlan([kateLeft]), makeView(odd), NOW, hex).reply.slots[0].candidates;
        assert.deepStrictEqual(c.map(x => [x.x, x.y, x.width, x.height]), [[0, 0, 0, 0], [0, 0, 0, 0]]);
    }

    assert.strictEqual(reviewSet(null, makeView([]), NOW, hex), null, "no plan, no review");
    assert.match(randomHex(16), /^[0-9a-f]{16}$/);
    assert.match(randomHex(24), /^[0-9a-f]{24}$/);
    assert.match(reviewSet(reviewPlan([kateLeft]), makeView([]), NOW, randomHex).reply.token, /^[0-9a-f]{24}$/);

    // The signature binds handles to the reviewed set.
    const signed = planSignature(reviewPlan([kateLeft, kateRight]));
    assert.strictEqual(planSignature(reviewPlan([kateLeft, kateRight])), signed);
    for (const changed of [[kateRight, kateLeft], [kateLeft, { ...kateRight, desktop: 2 }], [kateLeft]]) {
        assert.notStrictEqual(planSignature(reviewPlan(changed)), signed);
    }
    assert.notStrictEqual(planSignature(parsePlan({ nonce: "x", id: "other", expiresAtMs: NOW + 1, apps: [kateLeft, kateRight] })), signed);

    // Reviews live in memory for a short while, a few at a time.
    let kept = [];
    for (let i = 0; i < 20; ++i) {
        kept = keepReview(kept, { token: `t${i}`, expiresAtMs: NOW + 1000 }, NOW);
    }
    assert.ok(kept.length > 0 && kept.length <= 4, "bounded");
    assert.strictEqual(kept[kept.length - 1].token, "t19", "the newest review is kept");
    assert.deepStrictEqual(keepReview(kept, { token: "late", expiresAtMs: NOW + 5000 }, NOW + 1000).map(r => r.token), ["late"],
        "expired reviews are dropped");
}

// ---- 7. Review fix round 1: pinned windows, tiling capability, one-to-one identity, repeated requests
{
    const NOW = 2000000;
    const areas = { "DP-1": { x: 0, y: 0, width: 1000, height: 800 }, "eDP-1": { x: 1000, y: 0, width: 1280, height: 720 } };
    const plan = (apps, nonce) => parsePlan({ nonce: nonce || "r1", id: "desk", expiresAtMs: NOW + 1000, apps: apps });
    const view = (windows, extra) => Object.assign({
        displays: ["DP-1", "eDP-1"], desktopCount: 2, tilingFor: () => false, pending: [],
        areaFor: (display, desktop) => (desktop >= 1 && desktop <= 2 ? areas[display] || null : null),
        windows: windows,
    }, extra || {});
    const win = (key, ids, display, frame, extra) => Object.assign({
        key: key, identities: ids, display: display, desktops: [1], allDesktops: false, fullScreen: false,
        keepAbove: false, held: false, tiled: false, acrossScreens: true, frame: frame, area: areas[display],
    }, extra || {});
    let n = 0;
    const hex = len => (++n).toString(16).padStart(len, "0");
    const kateIds = windowIdentities("kate", "org.kde.kate");
    const left = { desktopId: "org.kde.kate.desktop", desktop: 1, screen: "DP-1", x: 0, y: 0, width: 0.5, height: 1 };
    const dpLeft = { x: 0, y: 0, width: 500, height: 800 };
    const edpLeft = { x: 1000, y: 0, width: 640, height: 720 };
    const edpRight = { x: 1640, y: 0, width: 640, height: 720 };
    const slots = (p, windows, extra) => reviewSet(p, view(windows, extra), NOW, hex).reply.slots;

    // Always on top: listed, never selectable, whatever else holds.
    {
        const s = slots(plan([left]), [
            win("{top}", kateIds, "eDP-1", edpLeft, { keepAbove: true }),
            win("{top-tiled}", kateIds, "eDP-1", edpRight, { keepAbove: true, tiled: true }),
            win("{plain}", kateIds, "DP-1", { x: 500, y: 0, width: 500, height: 800 }),
        ]);
        assert.deepStrictEqual(s[0].candidates.map(c => [c.state, c.handle !== null]),
            [["keep-above", false], ["keep-above", false], ["movable", true]]);
        const full = slots(plan([left]), [win("{fs}", kateIds, "eDP-1", edpLeft, { keepAbove: true, fullScreen: true })]);
        assert.strictEqual(full[0].candidates[0].state, "fullscreen", "full screen is named first");
    }

    // Tiling needs an engine that tiles the saved layout: width control for Master/Stack and
    // Dwindle, per-workspace layouts as well for Columns.
    for (const mode of ["master-stack", "dwindle"]) {
        assert.deepStrictEqual([[false, false], [false, true], [true, false], [true, true]].map(([w, l]) => layoutTiles(mode, w, l)),
            [false, false, true, true], mode);
    }
    assert.deepStrictEqual([[false, false], [false, true], [true, false], [true, true]].map(([w, l]) => layoutTiles("columns", w, l)),
        [false, false, false, true], "columns");
    for (const other of ["floating", "", "bogus", undefined, null]) {
        assert.strictEqual(layoutTiles(other, true, true), false, String(other));
    }

    // One window per slot, and a slot naming a display keeps the window there: either stacking
    // order places both slots.
    {
        const p = plan([{ ...left, screen: "" }, left]);
        const onDp = win("{dp}", kateIds, "DP-1", dpLeft);
        const onEdp = win("{edp}", kateIds, "eDP-1", edpLeft);
        assert.deepStrictEqual(slots(p, [onDp, onEdp]).map(s => s.status), ["placed", "placed"]);
        assert.deepStrictEqual(slots(p, [onEdp, onDp]).map(s => s.status), ["placed", "placed"]);
        // Two windows cannot fill three slots; the window on DP-1 stays with the slot that names it.
        const three = plan([{ ...left, screen: "" }, left, { ...left, screen: "" }]);
        assert.deepStrictEqual(slots(three, [onDp, onEdp]).map(s => s.status), ["placed", "placed", "missing"]);
    }

    // An exact desktop ID beats a StartupWMClass shared by two apps, for placing and for choosing.
    {
        const appA = { desktopId: "app-a.desktop", wmClass: "shared", desktop: 1, screen: "DP-1", x: 0, y: 0, width: 0.5, height: 1 };
        const appB = { ...appA, desktopId: "app-b.desktop" };
        const p = plan([appA, appB]);
        const both = windowIdentities("shared", "app-b");
        assert.deepStrictEqual(both, ["app-b", "shared"]);
        let s = slots(p, [win("{b}", both, "DP-1", dpLeft)]);
        assert.deepStrictEqual(s.map(x => x.status), ["missing", "placed"], "app-b's own window fills app-b's slot");
        s = slots(p, [win("{b}", both, "eDP-1", edpLeft)]);
        assert.deepStrictEqual(s.map(x => [x.status, x.candidates.length]), [["missing", 0], ["elsewhere", 1]]);
        assert.ok(s[1].candidates[0].handle !== null && s[1].candidates[0].state === "movable");
        // Known only by the shared class: it could be either app, so it is listed for both,
        // places neither and gets no handle.
        const aliasOnly = windowIdentities("shared", "");
        for (const frame of [dpLeft, { x: 500, y: 0, width: 500, height: 800 }]) {
            s = slots(p, [win("{x}", aliasOnly, "DP-1", frame)]);
            assert.deepStrictEqual(s.map(x => [x.status, x.candidates.map(c => [c.state, c.handle])]),
                [["elsewhere", [["ambiguous", null]]], ["elsewhere", [["ambiguous", null]]]]);
        }
        // The same class on two slots of one app is no doubt at all.
        s = slots(plan([appA, { ...appA, x: 0.5 }]), [win("{a}", aliasOnly, "eDP-1", edpLeft)]);
        assert.deepStrictEqual(s.map(x => x.candidates.map(c => c.state)), [["movable"], ["movable"]]);
    }

    // A window that looks like a placed one is no clear choice either.
    {
        const s = slots(plan([left, { ...left, x: 0.5 }]), [
            win("{one}", kateIds, "DP-1", dpLeft), win("{two}", kateIds, "DP-1", dpLeft),
            win("{three}", kateIds, "eDP-1", edpLeft),
        ]);
        assert.deepStrictEqual(s.map(x => x.status), ["placed", "elsewhere"]);
        assert.deepStrictEqual(s[1].candidates.map(c => [c.display, c.state, c.handle !== null]),
            [["DP-1", "indistinguishable", false], ["eDP-1", "movable", true]]);
    }

    // A review remembers its request, so asking again adds nothing.
    {
        const { session } = reviewSet(plan([left], "nonce-a"), view([]), NOW, hex);
        assert.strictEqual(session.nonce, "nonce-a");
        assert.strictEqual(reviewAnswered([session], "nonce-a"), true);
        assert.strictEqual(reviewAnswered([session], "nonce-b"), false);
        assert.strictEqual(reviewAnswered([], "nonce-a"), false);
        assert.strictEqual(reviewAnswered(null, "nonce-a"), false);
    }
}

// ---- 8. Retry: only the chosen moves and launches of a review, each checked against the live state
{
    const NOW = 3000000;
    const areas = { "DP-1": { x: 0, y: 0, width: 1000, height: 800 }, "eDP-1": { x: 1000, y: 0, width: 1280, height: 720 } };
    const view = (windows, extra) => Object.assign({
        displays: ["DP-1", "eDP-1"], desktopCount: 2, tilingFor: () => false, pending: [], launches: [],
        areaFor: (display, desktop) => (desktop >= 1 && desktop <= 2 ? areas[display] || null : null),
        windows: windows,
    }, extra || {});
    const kateIds = windowIdentities("kate", "org.kde.kate");
    const konsoleIds = windowIdentities("konsole", "org.kde.konsole");
    const win = (key, display, frame, extra) => Object.assign({
        key: key, identities: kateIds, display: display, desktops: [1], allDesktops: false, fullScreen: false,
        keepAbove: false, held: false, tiled: false, minimized: false, acrossScreens: true, frame: frame,
        area: areas[display],
    }, extra || {});
    let n = 0;
    const hex = len => (++n).toString(16).padStart(len, "0");
    const clone = value => JSON.parse(JSON.stringify(value));
    const left = { desktopId: "org.kde.kate.desktop", desktop: 1, screen: "DP-1", x: 0, y: 0, width: 0.5, height: 1 };
    const right = { ...left, x: 0.5 };
    const konsole = { ...left, desktopId: "org.kde.konsole.desktop", desktop: 2 };
    const apps = [left, right, konsole];
    const edpLeft = { x: 1000, y: 0, width: 640, height: 720 };
    const edpRight = { x: 1640, y: 0, width: 640, height: 720 };
    const a = win("{a}", "eDP-1", edpLeft);
    const b = win("{b}", "eDP-1", edpRight);
    const reviewed = reviewSet(parsePlan({ nonce: "rv", id: "desk", expiresAtMs: NOW + 1000, apps: apps }),
        view([a, b]), NOW, hex);
    const session = reviewed.session;
    const [hA, hB] = reviewed.reply.slots[0].candidates.map(c => c.handle);
    const raw = fields => JSON.stringify(Object.assign({
        nonce: "rt", id: "desk", expiresAtMs: NOW + 1000, apps: apps, token: reviewed.reply.token, moves: [], launches: [],
    }, fields));
    const request = fields => parseRetry(raw(fields));
    const move = (index, handle) => ({ index: index, handle: handle });

    // The review remembers, per slot, what it showed: the handles it offered and the status.
    assert.deepStrictEqual(reviewed.reply.slots.map(s => s.status), ["elsewhere", "elsewhere", "missing"]);
    assert.deepStrictEqual(session.statuses, ["elsewhere", "elsewhere", "missing"]);
    assert.deepStrictEqual(session.offers.map(o => Object.keys(o).sort()), [[hA, hB].sort(), [hA, hB].sort(), []]);
    assert.strictEqual(session.offers[0].constructor, undefined, "an offer lookup never reaches Object.prototype");
    assert.ok(!JSON.stringify(reviewed.reply).includes("offers"), "the reply itself is unchanged");

    // A request names the review, the set as saved, and each slot and handle at most once.
    {
        const ok = request({ moves: [move(0, hA), move(1, hB)], launches: [2] });
        assert.strictEqual(ok.token, reviewed.reply.token);
        assert.strictEqual(ok.plan.nonce, "rt");
        assert.deepStrictEqual(clone(ok.moves), [move(0, hA), move(1, hB)]);
        assert.deepStrictEqual(ok.launches, [2]);
        for (const [label, fields] of [
            ["nothing chosen", {}],
            ["a slot moved and launched", { moves: [move(0, hA)], launches: [0] }],
            ["a slot moved twice", { moves: [move(0, hA), move(0, hB)] }],
            ["one window for two slots", { moves: [move(0, hA), move(1, hA)] }],
            ["a slot launched twice", { launches: [2, 2] }],
            ["no such slot", { launches: [3] }],
            ["a negative slot", { launches: [-1] }],
            ["a fractional slot", { launches: [1.5] }],
            ["a slot as text", { launches: ["2"] }],
            ["an app to launch", { launches: ["org.kde.konsole.desktop"] }],
            ["a command to launch", { launches: ["konsole -e sh"] }],
            ["a launch as an object", { launches: [{ index: 2, exec: "sh" }] }],
            ["a native id as handle", { moves: [move(0, "{a}")] }],
            ["an upper-case handle", { moves: [move(0, hA.toUpperCase().replace(/^0/, "A"))] }],
            ["a move with more", { moves: [{ index: 0, handle: hA, desktopId: "org.kde.kate.desktop" }] }],
            ["moves not a list", { moves: { 0: hA } }],
            ["a short token", { token: "abc", launches: [2] }],
            ["no token", { token: undefined, launches: [2] }],
            ["no apps", { apps: [], launches: [2] }],
        ]) {
            assert.strictEqual(parseRetry(raw(fields)), null, label);
        }
        assert.strictEqual(parseRetry("not json"), null);
        assert.strictEqual(parseRetry(""), null);
    }

    // The request belongs to a live review of the very same set.
    {
        const req = request({ launches: [2] });
        const found = retrySession([session], req, NOW);
        assert.ok(found.session === session && found.reason === "");
        assert.strictEqual(retrySession([session], request({ token: "f".repeat(24), launches: [2] }), NOW).reason, "expired");
        assert.strictEqual(retrySession([session], req, session.expiresAtMs).reason, "expired");
        assert.strictEqual(retrySession([], req, NOW).reason, "expired");
        assert.strictEqual(retrySession(null, req, NOW).reason, "expired");
        for (const changed of [
            { apps: [left, { ...right, desktop: 2 }, konsole] },
            { apps: [right, left, konsole] },
            { apps: [left, right] },
            { id: "other" },
        ]) {
            const found2 = retrySession([session], request(Object.assign({ launches: [1] }, changed)), NOW);
            assert.ok(found2.session === null && found2.reason === "set-changed", JSON.stringify(changed));
        }
    }

    // A move happens only for the window the review offered for that slot, as it was then.
    {
        const plan = request({ moves: [move(0, hA)] }).plan;
        const check = (windows, chosen, extra) => checkMove(session, plan, view(windows, extra), chosen, NOW);
        const windows = [a, b];
        const before = clone([plan, windows, { ...session, handles: { ...session.handles } }]);
        const ok = check(windows, move(0, hA));
        assert.deepStrictEqual(clone(ok), {
            key: "{a}", display: "DP-1", desktop: 1, rect: { x: 0, y: 0, width: 500, height: 800 }, reason: "",
        });
        assert.deepStrictEqual(clone([plan, windows, { ...session, handles: { ...session.handles } }]), before,
            "checking changes nothing");
        assert.strictEqual(check(windows, move(1, hB)).key, "{b}", "the other editor for the other slot");
        assert.strictEqual(check(windows, move(2, hA)).reason, "not-offered", "a handle is good only for its slots");
        assert.strictEqual(check(windows, move(0, "f".repeat(16))).reason, "not-offered");

        const reason = (windows2, extra) => check(windows2, move(0, hA), extra).reason;
        assert.strictEqual(reason([b]), "window-gone");
        // A new window in the old one's place is another window: the handle does not pass to it.
        assert.strictEqual(reason([win("{new}", "eDP-1", edpLeft), b]), "window-gone");
        assert.strictEqual(check([a, b, win("{late}", "DP-1", { x: 500, y: 0, width: 500, height: 800 })], move(0, hA)).key, "{a}",
            "a window that arrived later changes nothing about the chosen one");
        assert.strictEqual(reason([win("{a}", "eDP-1", { ...edpLeft, x: 1100 }), b]), "window-changed", "moved since");
        assert.strictEqual(reason([win("{a}", "eDP-1", edpLeft, { desktops: [2] }), b]), "window-changed");
        assert.strictEqual(reason([win("{a}", "eDP-1", edpLeft, { allDesktops: true, desktops: [] }), b]), "window-changed");
        assert.strictEqual(reason([win("{a}", "eDP-1", edpLeft, { identities: konsoleIds }), b]), "window-changed",
            "now another app's window");
        assert.strictEqual(reason([win("{a}", "eDP-1", edpLeft, { fullScreen: true }), b]), "fullscreen");
        assert.strictEqual(reason([win("{a}", "eDP-1", edpLeft, { keepAbove: true }), b]), "keep-above");
        assert.strictEqual(reason([win("{a}", "eDP-1", edpLeft, { held: true }), b]), "held");
        assert.strictEqual(reason([win("{a}", "eDP-1", edpLeft, { tiled: true }), b]), "tiling");
        assert.strictEqual(reason([win("{a}", "eDP-1", edpLeft, { minimized: true }), b]), "minimized");
        assert.strictEqual(reason([a, b, win("{twin}", "eDP-1", edpLeft)]), "indistinguishable");
        assert.strictEqual(reason([a, b], { tilingFor: () => true }), "tiling", "never a slot that tiles");
        assert.strictEqual(reason([a, b], { displays: ["eDP-1"] }), "unavailable", "never another display");
        assert.strictEqual(reason([a, b], { desktopCount: 0 }), "unavailable", "never a new desktop");
        assert.strictEqual(reason([a, b], { areaFor: () => null }), "unavailable");
        assert.strictEqual(reason([a, b, win("{c}", "DP-1", { x: 0, y: 0, width: 500, height: 800 })]), "placed",
            "another window filled the slot meanwhile");
        const open = parsePlan({ nonce: "open", id: "desk", expiresAtMs: NOW + 2000, apps: apps });
        assert.strictEqual(reason([a, b], { pending: [open] }), "waiting", "an Open still waits for that slot");

        // A slot without a display takes the window's own.
        const anyApps = [{ ...left, screen: "" }, right, konsole];
        const anyReview = reviewSet(parsePlan({ nonce: "rv2", id: "desk", expiresAtMs: NOW + 1000, apps: anyApps }),
            view([b]), NOW, hex);
        const anyPlan = parseRetry(raw({ apps: anyApps, token: anyReview.reply.token, launches: [2] })).plan;
        const handle = anyReview.reply.slots[0].candidates[0].handle;
        assert.deepStrictEqual(clone(checkMove(anyReview.session, anyPlan, view([b]), move(0, handle), NOW)), {
            key: "{b}", display: "eDP-1", desktop: 1, rect: { x: 1000, y: 0, width: 640, height: 720 }, reason: "",
        });
    }

    // A launch only for a slot the review showed missing and that is missing still.
    {
        const plan = request({ launches: [2] }).plan;
        const reason = (windows, index, extra) => checkLaunch(session, plan, view(windows, extra), index, NOW).reason;
        assert.strictEqual(reason([a, b], 2), "");
        assert.strictEqual(reason([a, b], 0), "not-offered", "a slot that was not missing");
        const late = { key: "{k}", identities: konsoleIds, display: "eDP-1", desktops: [2], allDesktops: false,
            fullScreen: false, keepAbove: false, held: false, tiled: false, minimized: false, acrossScreens: true,
            frame: edpLeft, area: areas["eDP-1"] };
        assert.strictEqual(reason([a, b, late], 2), "not-missing", "the app started meanwhile");
        assert.strictEqual(reason([a, b, { ...late, frame: { x: 0, y: 0, width: 500, height: 800 }, display: "DP-1" }], 2), "placed");
        assert.strictEqual(reason([a, b], 2, { desktopCount: 1 }), "unavailable");
        const open = parsePlan({ nonce: "open", id: "desk", expiresAtMs: NOW + 2000, apps: apps });
        assert.strictEqual(reason([a, b], 2, { pending: [open] }), "waiting");

        // An approved launch is held: the slot waits and a second launch is refused, until the
        // app's window appears or the hold expires. Nothing is armed to move that window.
        const held = holdLaunch([], plan, 2, view([a, b]), NOW);
        assert.strictEqual(held.length, 1);
        assert.strictEqual(reason([a, b], 2, { launches: held }), "waiting", "no second launch while one is pending");
        const statuses = (windows, extra, at) => reviewSet(plan, view(windows, extra), at || NOW, hex).reply.slots.map(s => s.status);
        assert.deepStrictEqual(statuses([a, b], { launches: held }), ["elsewhere", "elsewhere", "waiting"]);
        assert.deepStrictEqual(statuses([a, b, late], { launches: held }), ["elsewhere", "elsewhere", "elsewhere"],
            "the app's window appeared: it is shown, not moved");
        assert.strictEqual(reason([a, b, late], 2, { launches: held }), "not-missing");
        assert.deepStrictEqual(statuses([a, b], { launches: held }, NOW + 60000), ["elsewhere", "elsewhere", "missing"],
            "a hold ends after a minute");
        assert.deepStrictEqual(keepLaunches(held, NOW + 60000), []);
        const other = holdLaunch([], parsePlan({ nonce: "o", id: "other", expiresAtMs: NOW + 1000, apps: apps }), 2, view([]), NOW);
        assert.deepStrictEqual(statuses([a, b], { launches: other }), ["elsewhere", "elsewhere", "missing"], "another set's hold");
        // A window of the app already open elsewhere when the launch was approved is not the new one.
        const knownKonsole = { ...late, key: "{old}", frame: { x: 0, y: 0, width: 500, height: 800 }, display: "DP-1" };
        const heldWithOld = holdLaunch([], plan, 2, view([a, b, { ...knownKonsole, desktops: [1] }]), NOW);
        assert.deepStrictEqual(statuses([a, b, { ...knownKonsole, desktops: [1] }], { launches: heldWithOld }),
            ["elsewhere", "elsewhere", "waiting"]);
        let many = [];
        for (let i = 0; i < 40; ++i) {
            many = holdLaunch(many, parsePlan({ nonce: `m${i}`, id: `set-${i}`, expiresAtMs: NOW + 1000, apps: apps }), 2, view([]), NOW);
        }
        assert.ok(many.length > 0 && many.length <= 24 && many[many.length - 1].id === "set-39", "holds are bounded");
        assert.strictEqual(reason([a, b], 2, { launches: many }), "launch-limit",
            "a new approval cannot evict an unexpired hold from another set");
        const almostFull = view([a, b], { launches: many.slice(1) });
        assert.strictEqual(checkLaunch(session, plan, almostFull, 2, NOW, 0).reason, "");
        assert.strictEqual(checkLaunch(session, plan, almostFull, 2, NOW, 1).reason, "launch-limit",
            "earlier approvals in this request also need space");
        assert.strictEqual(checkLaunch(session, plan, view([a, b], { launches: many }), 2, NOW + 60000, 0).reason, "",
            "expired holds leave room for another approval");
        const windowsBefore = clone([a, b]);
        reviewSet(plan, view([a, b], { launches: held }), NOW, hex);
        assert.deepStrictEqual(clone([a, b]), windowsBefore);
    }
}

// ---- 9. Retry fix round 1: the activity, one arrival per held slot, minimized windows, windows
// that cannot leave their display, and the review's expiry at each choice
{
    const NOW = 4000000;
    const areas = { "DP-1": { x: 0, y: 0, width: 1000, height: 800 }, "eDP-1": { x: 1000, y: 0, width: 1280, height: 720 } };
    const view = (windows, extra) => Object.assign({
        activity: "act-1", displays: ["DP-1", "eDP-1"], desktopCount: 2, tilingFor: () => false, pending: [], launches: [],
        areaFor: (display, desktop) => (desktop >= 1 && desktop <= 2 ? areas[display] || null : null),
        windows: windows,
    }, extra || {});
    const kateIds = windowIdentities("kate", "org.kde.kate");
    const konsoleIds = windowIdentities("konsole", "org.kde.konsole");
    const win = (key, display, frame, extra) => Object.assign({
        key: key, identities: kateIds, display: display, desktops: [1], allDesktops: false, activities: [],
        fullScreen: false, keepAbove: false, held: false, tiled: false, minimized: false, acrossScreens: true,
        frame: frame, area: areas[display],
    }, extra || {});
    let n = 0;
    const hex = len => (++n).toString(16).padStart(len, "0");
    const left = { desktopId: "org.kde.kate.desktop", desktop: 1, screen: "DP-1", x: 0, y: 0, width: 0.5, height: 1 };
    const right = { ...left, x: 0.5 };
    const konsole = { ...left, desktopId: "org.kde.konsole.desktop", desktop: 2 };
    const apps = [left, right, konsole];
    const plan = parsePlan({ nonce: "rt", id: "desk", expiresAtMs: NOW + 1000, apps: apps });
    const dpLeft = { x: 0, y: 0, width: 500, height: 800 };
    const edpLeft = { x: 1000, y: 0, width: 640, height: 720 };
    const edpRight = { x: 1640, y: 0, width: 640, height: 720 };
    const a = win("{a}", "eDP-1", edpLeft);
    const b = win("{b}", "eDP-1", edpRight);
    const review = (windows, extra) => reviewSet(plan, view(windows, extra), NOW, hex);
    const move = (index, handle) => ({ index: index, handle: handle });

    // A review belongs to the activity it was made in: in another one neither a move nor a launch
    // happens, though windows on every activity are still there. No activity leaves KWin.
    {
        const r = review([a, b]);
        const hA = r.reply.slots[0].candidates[0].handle;
        assert.ok(!JSON.stringify(r.reply).includes("act-"), "the reply names no activity");
        assert.strictEqual(checkMove(r.session, plan, view([a, b]), move(0, hA), NOW).reason, "");
        assert.strictEqual(checkLaunch(r.session, plan, view([a, b]), 2, NOW).reason, "");
        const elsewhere = { activity: "act-2" };
        assert.strictEqual(checkMove(r.session, plan, view([a, b], elsewhere), move(0, hA), NOW).reason, "activity-changed");
        assert.strictEqual(checkLaunch(r.session, plan, view([a, b], elsewhere), 2, NOW).reason, "activity-changed");
        // The chosen window joined or left an activity since: it is not the window as reviewed.
        for (const activities of [["act-1"], ["act-1", "act-2"]]) {
            assert.strictEqual(checkMove(r.session, plan, view([win("{a}", "eDP-1", edpLeft, { activities: activities }), b]),
                move(0, hA), NOW).reason, "window-changed", JSON.stringify(activities));
        }
        const both = review([win("{a}", "eDP-1", edpLeft, { activities: ["act-2", "act-1"] }), b]);
        assert.strictEqual(checkMove(both.session, plan, view([win("{a}", "eDP-1", edpLeft, { activities: ["act-1", "act-2"] }), b]),
            move(0, both.reply.slots[0].candidates[0].handle), NOW).reason, "", "the same activities in another order");
        // A launch is held on its own activity only.
        const held = holdLaunch([], plan, 2, view([a, b]), NOW);
        assert.deepStrictEqual(review([a, b], { launches: held }).reply.slots.map(s => s.status), ["elsewhere", "elsewhere", "waiting"]);
        assert.deepStrictEqual(review([a, b], { launches: held, activity: "act-2" }).reply.slots.map(s => s.status),
            ["elsewhere", "elsewhere", "missing"], "another activity's hold is not this one's");
        assert.strictEqual(checkLaunch(r.session, plan, view([a, b], { launches: held }), 2, NOW).reason, "waiting");
    }

    // Two slots of one app, each with a launch held: one arrival ends one wait, and a window
    // placed in one slot ends none, so no third launch is approved.
    {
        const pairApps = [{ ...konsole, desktop: 1, screen: "eDP-1" }, { ...konsole, desktop: 1, screen: "eDP-1", x: 0.5 }];
        const pair = parsePlan({ nonce: "pair", id: "pair", expiresAtMs: NOW + 1000, apps: pairApps });
        const before = reviewSet(pair, view([]), NOW, hex);
        assert.deepStrictEqual(before.reply.slots.map(s => s.status), ["missing", "missing"]);
        assert.deepStrictEqual([0, 1].map(i => checkLaunch(before.session, pair, view([]), i, NOW).reason), ["", ""]);
        const holds = holdLaunch(holdLaunch([], pair, 0, view([]), NOW), pair, 1, view([]), NOW);
        const k = (key, frame) => win(key, "eDP-1", frame, { identities: konsoleIds });
        const aside = { x: 1200, y: 100, width: 400, height: 300 };
        const statuses = windows => reviewSet(pair, view(windows, { launches: holds }), NOW, hex).reply.slots.map(s => s.status);
        const launch = (windows, index) => checkLaunch(before.session, pair, view(windows, { launches: holds }), index, NOW).reason;
        assert.deepStrictEqual(statuses([]), ["waiting", "waiting"]);
        assert.deepStrictEqual(statuses([k("{k1}", edpLeft)]), ["placed", "waiting"], "placed on the left, the right still waits");
        assert.deepStrictEqual(statuses([k("{k1}", edpRight)]), ["waiting", "placed"]);
        assert.deepStrictEqual(statuses([k("{k1}", aside)]), ["elsewhere", "waiting"], "one arrival ends one wait");
        assert.deepStrictEqual(statuses([k("{k1}", edpLeft), k("{k2}", aside)]), ["placed", "elsewhere"]);
        assert.deepStrictEqual(statuses([k("{k1}", aside), k("{k2}", { ...aside, x: 1300 })]), ["elsewhere", "elsewhere"]);
        assert.deepStrictEqual([launch([k("{k1}", edpLeft)], 0), launch([k("{k1}", edpLeft)], 1)], ["placed", "waiting"]);
        assert.deepStrictEqual([launch([k("{k1}", aside)], 0), launch([k("{k1}", aside)], 1)], ["not-missing", "waiting"],
            "no third launch");
        for (const frame of [aside, edpLeft]) {
            const arrived = reviewSet(pair, view([k("{k1}", frame)], { launches: holds }), NOW, hex);
            const next = windows => reviewSet(pair, view(windows, { launches: arrived.launches }), NOW + 1, hex)
                .reply.slots.map(s => s.status);
            assert.deepStrictEqual(next([]), ["missing", "waiting"], "closing the arrival cannot revive its wait");
            assert.deepStrictEqual(next([k("{k1}", aside)]), ["elsewhere", "waiting"], "one window cannot end both waits");
            assert.deepStrictEqual(next([k("{k2}", aside)]), ["elsewhere", "elsewhere"], "a second arrival ends the remaining wait");
            assert.strictEqual(arrived.launches.length, 2, "both approvals still count towards the limit");
            assert.deepStrictEqual(statuses([]), ["waiting", "waiting"], "the input holds are unchanged");
        }
        // A window open before both launches were approved ends neither.
        const old = k("{old}", { ...aside, y: 300 });
        const oldHolds = holdLaunch(holdLaunch([], pair, 0, view([old]), NOW), pair, 1, view([old]), NOW);
        assert.deepStrictEqual(reviewSet(pair, view([old], { launches: oldHolds }), NOW, hex).reply.slots.map(s => s.status),
            ["waiting", "waiting"]);
    }

    // A minimized window is listed, never placed and never offered: its slot is no longer missing.
    {
        const hidden = win("{m}", "DP-1", dpLeft, { minimized: true });
        let r = review([hidden]);
        assert.deepStrictEqual(r.reply.slots.map(s => s.status), ["elsewhere", "elsewhere", "missing"]);
        assert.deepStrictEqual(r.reply.slots.map(s => s.candidates.map(c => [c.state, c.handle])),
            [[["minimized", null]], [["minimized", null]], []]);
        assert.deepStrictEqual(Object.keys(r.session.handles), []);
        r = review([win("{m}", "eDP-1", edpLeft, { minimized: true }), b]);
        assert.deepStrictEqual(r.reply.slots[0].candidates.map(c => [c.state, c.handle !== null]),
            [["minimized", false], ["movable", true]]);
        assert.strictEqual(review([win("{m}", "DP-1", dpLeft, { minimized: true, fullScreen: true })]).reply.slots[0].candidates[0].state,
            "fullscreen", "full screen is named first");
        // Nor does a minimized window of a missing app allow a launch.
        const missingKonsole = review([]);
        const hiddenKonsole = win("{mk}", "DP-1", dpLeft, { identities: konsoleIds, desktops: [2], minimized: true });
        assert.strictEqual(checkLaunch(missingKonsole.session, plan, view([hiddenKonsole]), 2, NOW).reason, "not-missing");
        assert.strictEqual(checkLaunch(missingKonsole.session, plan, view([{ ...hiddenKonsole, minimized: false }]), 2, NOW).reason,
            "placed");
    }

    // A move to another display only for a window KWin says may leave its own; unknown is no.
    {
        for (const across of [false, undefined, null, "yes", 1]) {
            const stuck = win("{s}", "eDP-1", edpLeft, { acrossScreens: across });
            const r = review([stuck]);
            assert.deepStrictEqual(r.reply.slots[0].candidates.map(c => [c.state, c.handle]), [["held", null]], String(across));
            assert.deepStrictEqual(Object.keys(r.session.handles), [], String(across));
        }
        // On its own display it may still move.
        const stuck = win("{s}", "DP-1", { x: 100, y: 100, width: 400, height: 300 }, { acrossScreens: false });
        const own = review([stuck]);
        const handle = own.reply.slots[0].candidates[0].handle;
        assert.strictEqual(own.reply.slots[0].candidates[0].state, "movable");
        assert.deepStrictEqual(JSON.parse(JSON.stringify(checkMove(own.session, plan, view([stuck]), move(0, handle), NOW))),
            { key: "{s}", display: "DP-1", desktop: 1, rect: { x: 0, y: 0, width: 500, height: 800 }, reason: "" });
        // A slot without a display keeps the window on its own.
        const anyPlan = parsePlan({ nonce: "any", id: "desk", expiresAtMs: NOW + 1000, apps: [{ ...left, screen: "" }, right, konsole] });
        const onLaptop = win("{s}", "eDP-1", { x: 1100, y: 100, width: 400, height: 300 }, { acrossScreens: false });
        const any = reviewSet(anyPlan, view([onLaptop]), NOW, hex);
        assert.deepStrictEqual(any.reply.slots.map(s => s.candidates.map(c => c.state)), [["movable"], ["held"], []]);
        assert.strictEqual(checkMove(any.session, anyPlan, view([onLaptop]), move(0, any.reply.slots[0].candidates[0].handle), NOW).reason, "");
        // Reviewed as free to leave, then no longer: declined before anything changes.
        const r = review([a, b]);
        assert.strictEqual(checkMove(r.session, plan, view([win("{a}", "eDP-1", edpLeft, { acrossScreens: false }), b]),
            move(0, r.reply.slots[0].candidates[0].handle), NOW).reason, "held");
    }

    // The review's expiry holds at every choice, not only when the request arrives.
    {
        const r = review([a, b]);
        const hA = r.reply.slots[0].candidates[0].handle;
        const at = r.session.expiresAtMs;
        assert.strictEqual(checkMove(r.session, plan, view([a, b]), move(0, hA), at - 1).reason, "");
        assert.strictEqual(checkMove(r.session, plan, view([a, b]), move(0, hA), at).reason, "expired");
        assert.strictEqual(checkLaunch(r.session, plan, view([a, b]), 2, at - 1).reason, "");
        assert.strictEqual(checkLaunch(r.session, plan, view([a, b]), 2, at).reason, "expired");
    }
}

console.log("workspace-sets.test.js: all checks passed");
