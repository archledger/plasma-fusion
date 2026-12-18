// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of the placement script's contents/ui/Placement.js (the remembering and restoring rules).
// Run: node packages/kwin/tests/placement.test.js (80-kwin.sh runs it).
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "scripts", "plasmafusion-placement", "contents", "ui", "Placement.js");
vm.runInThisContext(fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (l) => " ".repeat(l.length)), { filename: pathToFileURL(file).href });
const { appId, identities, valid, parse, serialize, floating, maximized, requestedMode, settled, eligible, ignored, onScreen, collides, sameDesktop, sameActivity, restoreSize, restoreRect, restoreFor, remember, teardownWrite, providerRefused, trackingDecision, refusedBindingDecision, nextEventSequence, caughtUpSequence, reconciled } = globalThis;

const rect = (x, y, width, height) => ({ x, y, width, height });
const desktop = () => ({ normal: true, transient: false, modal: false, fullScreen: false, tiled: false, minimized: false, maximizeMode: 0 });
const screens = [rect(0, 0, 1440, 900)];

// ---- app id: the desktop file when there is one, else the window class, lowercased
assert.strictEqual(appId("konsole", ""), "konsole");
assert.strictEqual(appId("Org.KDE.Kate", ""), "org.kde.kate");
assert.strictEqual(appId("konsole", "org.kde.konsole"), "org.kde.konsole", "the desktop file wins");
assert.strictEqual(appId("konsole", "/usr/share/applications/org.kde.konsole.desktop"), "org.kde.konsole", "path and .desktop suffix stripped");
assert.strictEqual(appId("", ""), "");
assert.strictEqual(appId(null, undefined), "");

// ---- XWayland Chrome / Chromium / Brave / Edge / Vivaldi PWAs and --app=URL windows (crx_<id>)
assert.strictEqual(
    appId("Google-chrome", "", "crx_agimnkijcaahngcdmfeangaknmldooml"),
    "crx_agimnkijcaahngcdmfeangaknmldooml",
    "XWayland Chrome PWA with empty desktopFileName uses normalized crx_ resourceName"
);
assert.strictEqual(
    appId("Google-chrome", "/usr/share/applications/google-chrome.desktop", "CRX_Agimnkij"),
    "crx_agimnkij",
    "XWayland Chrome PWA carrying parent browser desktopFileName uses normalized crx_ resourceName"
);
for (const [cls, df, rn] of [
    ["Chromium", "chromium", "crx_cinhimbnkkaeohfgghhklpknlkffjgod"],
    ["Chromium-browser", "chromium-browser", "crx_cinhimbnkkaeohfgghhklpknlkffjgod"],
    ["Chromium", "org.chromium.Chromium", "crx_cinhimbnkkaeohfgghhklpknlkffjgod"],
    ["Brave-browser", "brave-browser", "crx_fmgjjmmmlfnkbppncabfkddbjimcfncm"],
    ["Brave-browser", "com.brave.Browser", "crx_fmgjjmmmlfnkbppncabfkddbjimcfncm"],
    ["Microsoft-edge", "microsoft-edge", "crx_kjbdgfilnfhdoflbpgamdcdgpehopbep"],
    ["Vivaldi-stable", "vivaldi-stable", "crx_mpnpojknpmmopombnjdcgaaiekajbnjb"],
    ["Google-chrome", "com.google.Chrome", "crx_agimnkijcaahngcdmfeangaknmldooml"],
]) {
    assert.strictEqual(appId(cls, df, rn), rn, `XWayland PWA under ${df} resolves to ${rn}`);
}
// Normal browser windows, Wayland PWAs, and PWAs with their own .desktop keep exact existing keys.
assert.strictEqual(appId("Google-chrome", "google-chrome", "google-chrome"), "google-chrome");
assert.strictEqual(
    appId("chrome-agimnkijcaahngcdmfeangaknmldooml-Default", "chrome-agimnkijcaahngcdmfeangaknmldooml-Default", "chrome-agimnkijcaahngcdmfeangaknmldooml-Default"),
    "chrome-agimnkijcaahngcdmfeangaknmldooml-default"
);
assert.strictEqual(
    appId("Google-chrome", "chrome-agimnkijcaahngcdmfeangaknmldooml-Default", "crx_agimnkijcaahngcdmfeangaknmldooml"),
    "chrome-agimnkijcaahngcdmfeangaknmldooml-default",
    "XWayland PWA that matched its own .desktop keeps its desktop id"
);
assert.strictEqual(appId("Google-chrome", "google-chrome", "crx_"), "google-chrome", "bare crx_ without id is ignored");
assert.strictEqual(appId("konsole", "org.kde.konsole", "crx_other"), "org.kde.konsole", "non-browser desktopFileName is never overridden");

// ---- the names IgnoreApps matches: the app id, plus the window class when it differs
assert.deepStrictEqual(identities("LibreOffice", "libreoffice-writer"), ["libreoffice-writer", "libreoffice"]);
assert.deepStrictEqual(identities("org.kde.konsole", "org.kde.konsole"), ["org.kde.konsole"], "a Wayland app's class is its id");
assert.deepStrictEqual(identities("kcalc", ""), ["kcalc"]);
assert.deepStrictEqual(identities("", ""), [""]);
assert.deepStrictEqual(
    identities("Google-chrome", "", "crx_agimnkijcaahngcdmfeangaknmldooml"),
    ["crx_agimnkijcaahngcdmfeangaknmldooml", "google-chrome"]
);
assert.deepStrictEqual(
    identities("Chromium", "chromium-browser", "crx_cinhimbnkkaeohfgghhklpknlkffjgod"),
    ["crx_cinhimbnkkaeohfgghhklpknlkffjgod", "chromium-browser", "chromium"]
);
assert.ok(ignored(identities("Google-chrome", "google-chrome", "crx_agimnkijcaahngcdmfeangaknmldooml"), "crx_agimnkijcaahngcdmfeangaknmldooml"));
assert.ok(ignored(identities("Google-chrome", "google-chrome", "crx_agimnkijcaahngcdmfeangaknmldooml"), "google-chrome"));

// Distinct XWayland PWAs and the main Chrome browser hold independent placement memory slots.
{
    const pwaMem = {};
    const mainKey = appId("Google-chrome", "google-chrome", "google-chrome");
    const pwaA = appId("Google-chrome", "", "crx_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");
    const pwaB = appId("Google-chrome", "google-chrome", "crx_bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb");
    assert.strictEqual(remember(pwaMem, mainKey, rect(10, 40, 900, 700)), true);
    assert.strictEqual(remember(pwaMem, pwaA, rect(100, 80, 600, 500)), true);
    assert.strictEqual(remember(pwaMem, pwaB, rect(720, 80, 600, 500)), true);
    assert.deepStrictEqual(restoreFor(mainKey, desktop(), pwaMem[mainKey], screens, [], "", true, rect(0, 0, 800, 600)), rect(10, 40, 900, 700));
    assert.deepStrictEqual(restoreFor(pwaA, desktop(), pwaMem[pwaA], screens, [], "", true, rect(0, 0, 800, 600)), rect(100, 80, 600, 500));
    assert.deepStrictEqual(restoreFor(pwaB, desktop(), pwaMem[pwaB], screens, [], "", true, rect(0, 0, 800, 600)), rect(720, 80, 600, 500));
}

// ---- a held rectangle: four finite numbers at a sane size, rounded
assert.deepStrictEqual(valid(rect(1.4, 2.6, 640, 480)), rect(1, 3, 640, 480));
assert.strictEqual(valid(null), null);
assert.strictEqual(valid("640x480"), null);
assert.strictEqual(valid(rect(0, 0, 10, 10)), null, "too small to be a window");
assert.strictEqual(valid(rect(0, 0, 30000, 480)), null, "absurdly large");
assert.strictEqual(valid(rect(NaN, 0, 640, 480)), null);
assert.deepStrictEqual(valid({ x: "12", y: "8", width: "640", height: "480" }), rect(12, 8, 640, 480), "numeric strings are numbers");

// ---- the file: parse -> serialize -> parse is stable; anything broken is dropped
const memory = { "org.kde.konsole": rect(100, 120, 800, 500), kate: rect(10, 20, 300, 400) };
assert.deepStrictEqual(parse(serialize(memory)), memory, "round trip");
assert.strictEqual(JSON.parse(serialize({})).v, 1, "the format carries its version");
assert.deepStrictEqual(parse(""), {});
assert.deepStrictEqual(parse("not json"), {});
assert.deepStrictEqual(parse('{"v":1}'), {});
assert.deepStrictEqual(parse('{"v":1,"apps":{"a":{"x":1,"y":2,"width":10,"height":600}}}'), {}, "a broken record is dropped");
assert.deepStrictEqual(parse('{"v":1,"apps":{"a":{"x":1,"y":2,"width":640,"height":480},"b":null}}'), { a: rect(1, 2, 640, 480) }, "the rest is kept");

// ---- floating and eligible
assert.ok(floating(desktop()));
assert.ok(!floating({ ...desktop(), maximizeMode: 3 }), "fully maximized");
assert.ok(!floating({ ...desktop(), maximizeMode: 1 }), "vertically maximized");
assert.ok(!floating({ ...desktop(), maximizeMode: 2 }), "horizontally maximized");
assert.ok(!floating({ ...desktop(), tiled: true }));
assert.ok(!floating({ ...desktop(), fullScreen: true }));
assert.ok(!floating({ ...desktop(), minimized: true }));
assert.ok(eligible(desktop()));
assert.ok(!eligible({ ...desktop(), normal: false }));
assert.ok(!eligible({ ...desktop(), transient: true }));
assert.ok(!eligible({ ...desktop(), modal: true }));
assert.ok(!eligible({ ...desktop(), maximizeMode: 3 }));
assert.ok(!eligible({ ...desktop(), skipTaskbar: true }), "a window hidden from the taskbar (scratchpad/helper) is not remembered");
assert.ok(!eligible({ ...desktop(), skipSwitcher: true }), "a window hidden from the switcher is not remembered");
assert.ok(eligible({ ...desktop(), skipTaskbar: false, skipSwitcher: false }), "explicit false skip flags stay eligible");

// ---- a maximize KWin asked for counts until the window has taken it (issue #128: the commit that
// answers the request moves the frame before the mode)
assert.ok(!maximized(desktop()), "no request tracked: the mode taken alone counts");
assert.ok(maximized({ ...desktop(), maximizeMode: 3 }));
assert.ok(maximized({ ...desktop(), maximizeMode: 0, maximizeRequested: 3 }), "full maximize asked for, not answered yet");
assert.ok(maximized({ ...desktop(), maximizeMode: 0, maximizeRequested: 1 }), "vertical maximize asked for");
assert.ok(maximized({ ...desktop(), maximizeMode: 0, maximizeRequested: -1 }), "a change asked for, its mode unknown");
assert.ok(maximized({ ...desktop(), maximizeMode: 3, maximizeRequested: 0 }), "restore asked for, the frame still maximized");
assert.ok(!maximized({ ...desktop(), maximizeMode: 0, maximizeRequested: 0 }), "restored and answered");
assert.ok(!floating({ ...desktop(), maximizeRequested: 3 }), "the maximized frame the client commits first is not a floating one");
assert.ok(floating({ ...desktop(), maximizeRequested: 0 }));
assert.ok(!eligible({ ...desktop(), maximizeRequested: 3 }), "neither recorded nor restored while the maximize is pending");
assert.ok(!eligible({ ...desktop(), maximizeRequested: -1 }));
assert.strictEqual(requestedMode(3), 3, "the signal's mode");
assert.strictEqual(requestedMode(0), 0, "a restore");
assert.strictEqual(requestedMode(undefined), -1, "a signal without a usable mode: pending until maximizedChanged");
assert.strictEqual(requestedMode(null), -1);
assert.strictEqual(requestedMode(NaN), -1);
assert.strictEqual(requestedMode("3"), -1, "not a number");

// ---- IgnoreApps
assert.ok(ignored("org.kde.konsole", "konsole"), "the last dot-separated part matches");
assert.ok(ignored("konsole", "konsole"));
assert.ok(ignored("org.kde.konsole", " kate , KONSOLE "), "spaces and case");
assert.ok(!ignored("org.kde.konsole", "sole"), "not a partial word");
assert.ok(!ignored("org.kde.konsole", ""));
assert.ok(!ignored("org.kde.konsole", "kate,code"));

// ---- the remembered spot must have its centre on a screen that exists now
const two = [rect(0, 0, 1440, 900), rect(1440, 0, 1920, 1080)];
assert.ok(onScreen(rect(200, 100, 800, 500), screens));
assert.ok(onScreen(rect(2800, 100, 800, 500), two), "the second screen");
assert.ok(!onScreen(rect(4000, 100, 800, 500), two), "beyond every screen");
assert.ok(!onScreen(rect(1050, 100, 800, 500), [rect(0, 0, 1400, 900), rect(1500, 0, 800, 900)]), "in the gap between screens");
assert.ok(onScreen(rect(-900, 100, 800, 500), [rect(-1920, 0, 1920, 1080), rect(0, 0, 1440, 900)]), "a screen left of the origin");

// ---- the stack guard
assert.ok(collides(rect(100, 100, 640, 480), [rect(104, 103, 700, 500)]));
assert.ok(!collides(rect(100, 100, 640, 480), [rect(110, 100, 700, 500)]));
assert.ok(!collides(rect(100, 100, 640, 480), []));
assert.ok(collides(rect(100, 100, 640, 480), [rect(92, 92, 640, 480)], 8), "exactly the tolerance");
assert.ok(!collides(rect(100, 100, 640, 480), [rect(91, 100, 640, 480)], 8), "one past the tolerance");

// ---- the guard's desktop scope
assert.ok(sameDesktop({ allDesktops: false, desktops: [1, 2] }, { allDesktops: false, desktops: [2] }), "a shared desktop");
assert.ok(!sameDesktop({ allDesktops: false, desktops: [1] }, { allDesktops: false, desktops: [2, 3] }), "other desktops only");
assert.ok(sameDesktop({ allDesktops: true, desktops: [] }, { allDesktops: false, desktops: [3] }), "an all-desktops window");
assert.ok(!sameDesktop({ allDesktops: false, desktops: [] }, { allDesktops: false, desktops: [] }), "no desktop known");

// ---- the guard's activity scope (KWin's list: empty means all activities)
assert.ok(sameActivity({ activities: ["a", "b"] }, { activities: ["b"] }), "a shared activity");
assert.ok(!sameActivity({ activities: ["a"] }, { activities: ["b", "c"] }), "other activities only");
assert.ok(sameActivity({ activities: [] }, { activities: ["b"] }), "an all-activities window");

// ---- IgnoreApps against a window's identities: the class form works when a desktop file exists
assert.ok(ignored(identities("LibreOffice", "libreoffice-writer"), "LibreOffice"), "the window class form");
assert.ok(ignored(identities("LibreOffice", "libreoffice-writer"), "libreoffice-writer"), "the app id form");
assert.ok(!ignored(identities("LibreOffice", "libreoffice-writer"), "kate, konsole"), "other apps");
assert.ok(ignored(identities("org.kde.konsole", "org.kde.konsole"), "konsole"), "the last part of an id, as before");

// ---- a window KWin holds in place (a forced-position rule) is left alone
assert.ok(!eligible({ ...desktop(), movable: false }), "a forced position");
assert.ok(eligible({ ...desktop(), movable: true }));
assert.ok(restoreSize(desktop(), true), "RememberSize on");
assert.ok(!restoreSize(desktop(), false), "RememberSize off");
assert.ok(!restoreSize({ ...desktop(), resizable: false }, true), "a forced or fixed size keeps the window's own");

// ---- the rectangle given back
assert.deepStrictEqual(restoreRect(rect(5, 6, 640, 480), rect(0, 0, 800, 600), true), rect(5, 6, 640, 480));
assert.deepStrictEqual(restoreRect(rect(5, 6, 640, 480), rect(0, 0, 800, 600), false), rect(5, 6, 800, 600), "the size the window opened with");

// ---- the whole decision
const saved = rect(100, 100, 640, 480);
const current = rect(400, 300, 800, 600);
assert.deepStrictEqual(restoreFor("konsole", desktop(), saved, screens, [], "", true, current), saved);
assert.deepStrictEqual(restoreFor("konsole", desktop(), saved, screens, [], "", false, current), rect(100, 100, 800, 600));
assert.strictEqual(restoreFor("konsole", desktop(), saved, screens, [], "konsole", true, current), null, "the app is ignored");
assert.strictEqual(restoreFor("konsole", desktop(), undefined, screens, [], "", true, current), null, "nothing remembered yet");
assert.strictEqual(restoreFor("konsole", desktop(), rect(4000, 100, 640, 480), screens, [], "", true, current), null, "the spot is off-screen");
assert.strictEqual(restoreFor("konsole", desktop(), saved, screens, [rect(103, 97, 800, 500)], "", true, current), null, "an instance already holds the spot");
assert.strictEqual(restoreFor("konsole", { ...desktop(), maximizeMode: 3 }, saved, screens, [], "", true, current), null, "opened maximized keeps KWin's placement");
assert.strictEqual(restoreFor("konsole", { ...desktop(), transient: true }, saved, screens, [], "", true, current), null, "a dialog keeps its parent placement");
assert.strictEqual(restoreFor("", desktop(), saved, screens, [], "", true, current), null, "no identity, no memory");
assert.strictEqual(restoreFor("konsole", { ...desktop(), movable: false }, saved, screens, [], "", true, current), null, "a window rule holds the position");
assert.strictEqual(restoreFor("konsole", { ...desktop(), skipTaskbar: true }, saved, screens, [], "", true, current), null, "a scratchpad/skip-taskbar window is not restored onto normal app memory");
assert.strictEqual(restoreFor("konsole", { ...desktop(), skipSwitcher: true }, saved, screens, [], "", true, current), null, "a skip-switcher window is not restored onto normal app memory");
assert.deepStrictEqual(restoreFor("konsole", { ...desktop(), resizable: false }, saved, screens, [], "", true, current), rect(100, 100, 800, 600), "a fixed size: the spot, the window's own size");
// RememberSize off: the rectangle handed back is position + current size, and THAT rectangle must
// still be usable: a wide saved window whose centre was on-screen can leave a narrow new one off
// the edge.
const wideSaved = rect(-1200, 100, 3000, 500);
assert.deepStrictEqual(restoreFor("kate", desktop(), wideSaved, screens, [], "", true, current), wideSaved, "the saved centre is on-screen");
assert.strictEqual(restoreFor("kate", desktop(), wideSaved, screens, [], "", false, rect(0, 0, 400, 500)), null, "the size-only rectangle would be off-screen");

// ---- settled: the frame is the geometry KWin requested (KDE bug 527821)
const frame = rect(100, 120, 640, 480);
assert.ok(settled(null, frame), "a KWin without requestedGeometry: every frame counts");
assert.ok(settled(undefined, frame), "the property read on a KWin without it");
assert.ok(settled(rect(100, 120, 640, 480), frame), "the client has caught up");
assert.ok(!settled(rect(300, 200, 520, 380), frame), "untiled, the tile-sized frame still shown");
assert.ok(!settled(rect(100, 120, 700, 480), frame), "a pending resize");
assert.ok(!settled(rect(110, 120, 640, 480), frame), "a pending move");
assert.ok(!settled(rect(100, 120, 0, 0), frame), "the client is asked to choose its size");
assert.ok(!settled(rect(100, 120, 640, -1), frame), "a negative size is never settled");
assert.ok(settled(rect(100.4, 119.6, 640.9, 479.2), frame), "an X11 frame: the request rounded to native pixels");
assert.ok(!settled(rect(101, 120, 640, 480), frame), "1 px apart is a different geometry");
assert.ok(settled(rect(NaN, 120, 640, 480), frame), "a request that is not numbers is ignored");
assert.ok(settled("100,120,640,480", frame), "not an object: ignored");
assert.ok(settled({ x: "100", y: "120", width: "640", height: "480" }, frame), "numeric strings compare as numbers");
assert.ok(!settled({ x: "300", y: "200", width: "520", height: "380" }, frame), "numeric strings that differ are pending");

// ---- remembering
const apps = {};
assert.strictEqual(remember(apps, "konsole", rect(100, 100, 640, 480)), true);
assert.deepStrictEqual(apps.konsole, rect(100, 100, 640, 480));
assert.strictEqual(remember(apps, "konsole", rect(100, 100, 640, 480)), false, "no change, no write");
assert.strictEqual(remember(apps, "konsole", rect(100.2, 100.3, 640, 480)), false, "equal after rounding");
assert.strictEqual(remember(apps, "konsole", rect(101, 100, 640, 480)), true);
assert.strictEqual(remember(apps, "konsole", rect(0, 0, 1, 1)), false, "never an invalid record");
assert.strictEqual(apps.konsole.x, 101, "the invalid write left the record alone");
assert.strictEqual(remember(apps, "", rect(100, 100, 640, 480)), false, "no identity, no record");
assert.deepStrictEqual(Object.keys(apps), ["konsole"], "nothing was stored for the anonymous window");

// ---- the teardown write: the newest revision goes out unless it is written or on its way
assert.ok(teardownWrite(true, 3, 2, true, 2), "a change made while a write was in flight");
assert.ok(!teardownWrite(true, 2, 1, true, 2), "the write in flight carries the newest revision");
assert.ok(teardownWrite(true, 3, 2, false, 2), "an unsent change");
assert.ok(!teardownWrite(true, 2, 2, false, 2), "everything written");
assert.ok(!teardownWrite(false, 3, 0, false, -1), "the memory was never read: nothing to write");

// ---------------------------------------------------------------------------
// Native writer path (NT07): the registration, identity-binding, event-sequence
// and cache-reconciliation rules Placement.js owns. The QML wiring around them
// (the transientTiling() facade calls) runs only on the fork's KWin - the
// session scenarios cover the stock and backport lanes, which take the legacy
// transport - so these drive the decisions the wiring follows.
// ---------------------------------------------------------------------------

// ---- a refused registration: only a well-formed UUID other than the null one registers; empty,
// broken, malformed or null token text disables the memory, no legacy bypass. The fork's writer
// answers a held provider slot or a busy writer with a null QUuid, and its script API returns
// the token's text, braces included (TransientTilingApi::registerProvider returns
// token.toString()).
assert.ok(providerRefused(""));
assert.ok(providerRefused(undefined));
assert.ok(providerRefused(null));
assert.ok(providerRefused("undefined"), "a broken call surfaces undefined as text");
assert.ok(providerRefused("{00000000-0000-0000-0000-000000000000}"), "the fork's refusal: a null UUID");
assert.ok(providerRefused("00000000-0000-0000-0000-000000000000"), "a null UUID without its braces");
assert.ok(providerRefused("harness-token"), "text that is no UUID is no registration");
assert.ok(providerRefused("{7c9e6679-7425-40de-944b-e07fc1f90ae7"), "braces are stripped only as a pair");
assert.ok(providerRefused("x7c9e6679-7425-40de-944b-e07fc1f90ae7"), "nothing before the UUID");
assert.ok(providerRefused("7c9e6679-7425-40de-944b-e07fc1f90ae7x"), "nothing after the UUID");
assert.ok(!providerRefused("7c9e6679-7425-40de-944b-e07fc1f90ae7"));
assert.ok(!providerRefused("{7c9e6679-7425-40de-944b-e07fc1f90ae7}"), "an accepted token keeps its braces");
assert.ok(!providerRefused("{7C9E6679-7425-40DE-944B-E07FC1F90AE7}"), "either case, as QUuid parses it");

// ---- the identity binding: the writer holds one key per window for its whole lifetime
assert.strictEqual(trackingDecision(undefined, "org.kde.kate"), "track", "the first binding");
assert.strictEqual(trackingDecision(null, "kate"), "track");
assert.strictEqual(trackingDecision(undefined, ""), "refuse", "no identity yet: nothing to bind");
assert.strictEqual(trackingDecision("org.kde.kate", "org.kde.kate"), "keep");
assert.strictEqual(trackingDecision("kate", "org.kde.kate"), "refuse",
    "an identity that changed after the binding is never rebound nor recorded");

// ---- event sequences are per app, not per window: the writer orders a key's events globally
const sequences = {};
assert.strictEqual(nextEventSequence(sequences, "konsole"), 1);
sequences.konsole = 1; // the first window's first record
assert.strictEqual(nextEventSequence(sequences, "konsole"), 2);
sequences.konsole = 2; // the first window records again
assert.strictEqual(nextEventSequence(sequences, "konsole"), 3,
    "a second window of the app draws from the same counter");
assert.strictEqual(nextEventSequence({}, "kate"), 1, "each key has its own counter");
// a reload behind the writer's watermark: the catch-up strides exponentially (the writer keeps
// its per-key watermarks across provider incarnations, and they are not readable)
assert.strictEqual(caughtUpSequence(1), 2);
assert.strictEqual(caughtUpSequence(2), 4);
assert.strictEqual(caughtUpSequence(5), 10);

// ---- a refused trackWindow is settled by the key the writer says it holds the window under
// (windowBinding; empty when it holds none), never by assuming the key: the record files under
// the binding's key, so an assumed key after an identity changed across a script reload would
// overwrite that app's saved entry where no comparison could detect or undo it
assert.strictEqual(refusedBindingDecision("konsole", "konsole"), "confirmed",
    "the reload case: the binding an earlier incarnation left is the one to keep");
assert.strictEqual(refusedBindingDecision("kate", "konsole"), "changed",
    "the identity changed across the reload: never rebound, never recorded natively");
assert.strictEqual(refusedBindingDecision("", "konsole"), "retry",
    "a busy writer holds nothing: the next record tries the track again");
// the false mark a changed binding leaves: never tracked, never recorded natively again
assert.strictEqual(trackingDecision(false, "konsole"), "refuse");

// ---- the cache after a submission: the writer's entry is the authority
const cache = { konsole: rect(100, 100, 640, 480) };
// suppressed or deferred: the writer kept the entry at its own decision
assert.deepStrictEqual(reconciled(cache, { konsole: rect(100, 100, 640, 480) }, "konsole"), cache);
// a deferred update became visible after its barrier ended: the writer's rectangle wins ...
assert.deepStrictEqual(reconciled(cache, { konsole: rect(40, 40, 800, 500) }, "konsole"),
    { konsole: rect(40, 40, 800, 500) });
// ... and the restore reads the refreshed entry, not the stale mirror it replaced
assert.deepStrictEqual(restoreFor("konsole", desktop(), cache.konsole, screens, [], "", true, current),
    rect(40, 40, 800, 500), "the deferred-then-released rectangle is the one given back");
// a key the writer carries and the cache does not is adopted as it is
assert.deepStrictEqual(reconciled(cache, { kate: rect(0, 0, 640, 480) }, "kate"),
    { konsole: rect(40, 40, 800, 500), kate: rect(0, 0, 640, 480) });
// an entry the memory would not validate is never adopted
assert.deepStrictEqual(reconciled({ konsole: rect(10, 10, 640, 480) }, { konsole: rect(0, 0, 1, 1) }, "konsole"),
    { konsole: rect(10, 10, 640, 480) }, "never an invalid record");
// nothing to read: no snapshot entries, no change
assert.deepStrictEqual(reconciled({ konsole: rect(10, 10, 640, 480) }, null, "konsole"),
    { konsole: rect(10, 10, 640, 480) });

// ---- the submitted rectangle: already rounded and representable, as the writer's contract
// requires (its own validation rejects fractional frames outright)
assert.deepStrictEqual(valid(rect(10.5, 20.5, 640.5, 480.5)), rect(11, 21, 641, 481),
    "a fractional frame is submitted rounded");
assert.strictEqual(valid(rect(0, 0, 40000, 480)), null, "an absurd frame is not submitted at all");

console.log("placement.test.js: ok");
