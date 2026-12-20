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

console.log("workspace-sets.test.js: all checks passed");
