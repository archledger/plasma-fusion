// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
.pragma library

// Pure logic of the window placement memory: plain objects in, plain objects out, no KWin types,
// so the node suite (packages/kwin/tests/placement.test.js) drives every rule. main.qml owns the
// KWin objects and the memory file.

// Parent Chromium-family browser desktop ids whose XWayland PWAs / --app=URL windows carry
// WM_CLASS=("crx_<id>", "<Browser>") while desktopFileName is empty or falls back to the parent.
const CHROMIUM_BROWSER_IDS = {
    "google-chrome": true,
    "google-chrome-stable": true,
    "google-chrome-beta": true,
    "google-chrome-unstable": true,
    "google-chrome-canary": true,
    "com.google.chrome": true,
    "chromium": true,
    "chromium-browser": true,
    "chromium-freeworld": true,
    "org.chromium.chromium": true,
    "brave-browser": true,
    "brave-browser-beta": true,
    "brave-browser-nightly": true,
    "com.brave.browser": true,
    "microsoft-edge": true,
    "microsoft-edge-stable": true,
    "microsoft-edge-beta": true,
    "microsoft-edge-dev": true,
    "com.microsoft.edge": true,
    "vivaldi": true,
    "vivaldi-stable": true,
    "vivaldi-snapshot": true,
    "com.vivaldi.vivaldi": true,
};

function desktopStem(desktopFileName) {
    let id = String(desktopFileName || "");
    if (id !== "") {
        const slash = id.lastIndexOf("/");
        if (slash >= 0) {
            id = id.slice(slash + 1);
        }
        id = id.replace(/\.desktop$/, "");
    }
    return id.toLowerCase();
}

function crxResourceName(resourceName) {
    const rn = String(resourceName || "").trim().toLowerCase();
    return rn.startsWith("crx_") && rn.length > 4 ? rn : "";
}

// The identity a window is remembered under: the app's desktop file when it has one (its stable
// name), else the window class. Lowercased, so `konsole` and `org.kde.konsole` compare.
// XWayland Chromium-family PWAs / --app=URL windows set resourceName="crx_<id>" with an empty
// or parent-browser desktopFileName; resolve those to normalized resourceName so each PWA keeps
// its own placement slot instead of colliding with the main browser.
function appId(resourceClass, desktopFileName, resourceName) {
    const df = desktopStem(desktopFileName);
    const rn = crxResourceName(resourceName);
    if (rn !== "" && (df === "" || CHROMIUM_BROWSER_IDS[df] === true)) {
        return rn;
    }
    if (df !== "") {
        return df;
    }
    return String(resourceClass || "").toLowerCase();
}

// The names IgnoreApps is matched against: the app id and, when it differs, the window class - the
// setting promises both forms, and an X11 app's class (`LibreOffice`) often differs from its desktop
// file (`libreoffice-writer`).
function identities(resourceClass, desktopFileName, resourceName) {
    const id = appId(resourceClass, desktopFileName, resourceName);
    const df = desktopStem(desktopFileName);
    const windowClass = appId(resourceClass, "");
    const out = [id];
    if (df !== "" && df !== id) {
        out.push(df);
    }
    if (windowClass !== "" && out.indexOf(windowClass) < 0) {
        out.push(windowClass);
    }
    return out;
}

// A rectangle the memory may hold: four finite numbers at a sane size. Returns the rounded copy,
// or null (a record with a broken value is dropped rather than trusted).
function valid(rect) {
    if (!rect || typeof rect !== "object") {
        return null;
    }
    const x = Number(rect.x);
    const y = Number(rect.y);
    const width = Number(rect.width);
    const height = Number(rect.height);
    if (!Number.isFinite(x) || !Number.isFinite(y) || !Number.isFinite(width) || !Number.isFinite(height)) {
        return null;
    }
    if (width < 50 || height < 50 || width > 20000 || height > 20000) {
        return null;
    }
    return { x: Math.round(x), y: Math.round(y), width: Math.round(width), height: Math.round(height) };
}

// The memory file's text -> app id -> rectangle. Anything unreadable is an empty memory.
function parse(text) {
    const apps = {};
    if (typeof text !== "string" || text === "") {
        return apps;
    }
    let data = null;
    try {
        data = JSON.parse(text);
    } catch (e) {
        return apps;
    }
    if (!data || typeof data !== "object" || !data.apps || typeof data.apps !== "object") {
        return apps;
    }
    for (const id in data.apps) {
        const rect = valid(data.apps[id]);
        if (rect) {
            apps[id] = rect;
        }
    }
    return apps;
}

function serialize(apps) {
    return JSON.stringify({ v: 1, apps: apps });
}

// The maximize mode KWin asked a window to take, as the script learns it from the window's
// maximizedAboutToChange signal: the mode when the signal delivers a number (KWin keeps the last
// one as its requested mode), else -1 (a change was requested; its mode is unknown until
// maximizedChanged reports the mode taken).
function requestedMode(mode) {
    return typeof mode === "number" && Number.isFinite(mode) ? mode : -1;
}

// Whether the window is maximized in any way (full, vertical-only or horizontal-only - mode 0
// means restore), or asked to be. maximizeMode is the mode the window has taken; maximizeRequested
// the mode KWin asked for (requestedMode), undefined when the caller does not track it. The two
// differ while a Wayland client answers: the commit that answers a maximize request updates the
// frame before the mode, so the first frame change after the request already has the maximized
// frame while maximizeMode still reads 0 (KWin 6.7.5, xdgshellwindow.cpp handleCommit; issue
// #128), and a window closed then would be remembered at that size.
function maximized(state) {
    if (state.maximizeMode !== 0) {
        return true;
    }
    return state.maximizeRequested !== undefined && state.maximizeRequested !== 0;
}

// Whether the window floats on the desktop (the states in which the memory is recorded): not
// maximized in any way, nor asked to be (maximized), not full screen and not tiled.
// state: {fullScreen, tiled, minimized, maximizeMode, maximizeRequested, ...}.
function floating(state) {
    return !state.fullScreen && !state.tiled && !state.minimized && !maximized(state);
}

// Whether the frame is the geometry KWin asked the window to take. A Wayland client answers a move
// or resize later, so a frame it commits after the window was untiled can still have the tile's
// size (KDE bug 527821), and recording it would remember the tile as the window's floating place.
// requested: the window's requestedGeometry (only the optional backport in packaging/patches/kwin
// has the property; KDE declined it upstream), or null on a KWin without it - every frame counts
// there, as before. Less than 1 px apart in position and size is settled: an X11 frame is
// the request rounded to native pixels. An empty requested size (the client is asked to choose)
// differs from any mapped frame, so it stays pending until the client commits. A request that is
// not four finite numbers is ignored like a missing property.
function settled(requested, frame) {
    if (!requested || typeof requested !== "object") {
        return true;
    }
    const r = [requested.x, requested.y, requested.width, requested.height].map(Number);
    if (!r.every(Number.isFinite)) {
        return true;
    }
    const f = [frame.x, frame.y, frame.width, frame.height].map(Number);
    for (let i = 0; i < 4; ++i) {
        if (!(Math.abs(r[i] - f[i]) < 1)) {
            return false;
        }
    }
    return true;
}

// The windows the memory touches at all: ordinary app windows that float; dialogs, transient and
// modal windows keep their own placement (KWin places them against their parent). A window KWin
// holds in place (`movable` false: a window rule that forces its position, or moving switched off)
// or one hidden from the taskbar or switcher (scratchpad windows, invisible helpers) is left to
// KWin - the script's geometry write would bypass the rule or overwrite normal app memory.
function eligible(state) {
    return state.normal && !state.transient && !state.modal && state.movable !== false
        && !state.skipTaskbar && !state.skipSwitcher && floating(state);
}

// IgnoreApps: exact app id, or the entry as the last dot-separated part (`konsole` matches
// `org.kde.konsole`); case-insensitive. `ids` is one name or a window's identities.
function ignored(ids, list) {
    const names = Array.isArray(ids) ? ids : [ids];
    const entries = String(list || "").toLowerCase().split(",");
    for (let i = 0; i < entries.length; ++i) {
        const entry = entries[i].trim();
        if (entry === "") {
            continue;
        }
        for (let j = 0; j < names.length; ++j) {
            if (names[j] === entry || names[j].endsWith("." + entry)) {
                return true;
            }
        }
    }
    return false;
}

// The remembered rectangle's centre must lie on a screen the session has now; a spot on a monitor
// that is gone is left to KWin's placement.
function onScreen(rect, screens) {
    const cx = rect.x + rect.width / 2;
    const cy = rect.y + rect.height / 2;
    for (let i = 0; i < screens.length; ++i) {
        const s = screens[i];
        if (cx >= s.x && cx < s.x + s.width && cy >= s.y && cy < s.y + s.height) {
            return true;
        }
    }
    return false;
}

// Whether two windows are on a common desktop. The stack guard (and only the guard) is scoped to
// the desktop, so a window of the app that lives on another desktop does not keep a new one from
// the remembered spot. Plain views: {allDesktops, desktops} (desktop identities compared as is).
function sameDesktop(a, b) {
    if (a.allDesktops || b.allDesktops) {
        return true;
    }
    for (let i = 0; i < a.desktops.length; ++i) {
        if (b.desktops.indexOf(a.desktops[i]) >= 0) {
            return true;
        }
    }
    return false;
}

// The same for activities: views {activities}; KWin's list is empty when the window is on all
// activities, so an empty list on either side means "shared".
function sameActivity(a, b) {
    if (a.activities.length === 0 || b.activities.length === 0) {
        return true;
    }
    for (let i = 0; i < a.activities.length; ++i) {
        if (b.activities.indexOf(a.activities[i]) >= 0) {
            return true;
        }
    }
    return false;
}

// A window of the same app already sits (about) on the remembered spot on the same desktop:
// KWin's own placement takes the new window instead, which offsets it, instead of stacking it
// exactly.
function collides(rect, others, tolerance) {
    const t = tolerance === undefined ? 8 : tolerance;
    for (let i = 0; i < others.length; ++i) {
        if (Math.abs(others[i].x - rect.x) <= t && Math.abs(others[i].y - rect.y) <= t) {
            return true;
        }
    }
    return false;
}

// Whether the remembered size is given back: RememberSize on and a window that can be resized (a
// window rule that forces its size, or a fixed-size window, keeps the size it opened with).
function restoreSize(state, rememberSize) {
    return !!rememberSize && state.resizable !== false;
}

// The rectangle to give back: the remembered one, or its position with the size the window opened
// with (RememberSize off).
function restoreRect(saved, current, rememberSize) {
    if (rememberSize) {
        return { x: saved.x, y: saved.y, width: saved.width, height: saved.height };
    }
    return { x: saved.x, y: saved.y, width: current.width, height: current.height };
}

// The whole restore decision: the rectangle to apply, or null when the window keeps KWin's
// placement. `others` are the open windows of the same app on the same desktop and activity; a
// window without an identity (no desktop file, no class) is never restored or remembered.
function restoreFor(id, state, saved, screens, others, list, rememberSize, current) {
    if (id === "" || !eligible(state) || ignored(id, list) || !saved) {
        return null;
    }
    const rect = restoreRect(saved, current, restoreSize(state, rememberSize));
    if (!onScreen(rect, screens) || collides(rect, others)) {
        return null;
    }
    return rect;
}

function same(a, b) {
    return !!a && !!b && a.x === b.x && a.y === b.y && a.width === b.width && a.height === b.height;
}

// Whether the script's teardown must write the memory once more: the newest revision is neither
// written nor on its way. A write in flight carries the revision it started with, so a change made
// while it was sent still needs its own write.
function teardownWrite(loaded, revision, sentRevision, sending, sendingRevision) {
    if (!loaded) {
        return false;
    }
    return sending ? revision !== sendingRevision : revision !== sentRevision;
}

// Remember rect for id; true when the memory changed (the caller then writes the file). A window
// without an identity is not remembered.
function remember(apps, id, rect) {
    if (id === "") {
        return false;
    }
    const clean = valid(rect);
    if (!clean || same(apps[id], clean)) {
        return false;
    }
    apps[id] = clean;
    return true;
}

// Whether the native writer refused the provider registration. The writer grants a provider a
// random UUID, which the facade answers as text with its braces (QUuid::toString()); it answers
// a held provider slot or a busy writer with the null UUID, the facade answers with empty text
// when there is no writer, and a broken call surfaces "undefined". So only a well-formed UUID
// other than the null one is a registration (as providerAccepted in
// tools/tests/layout-control/provider.qml reads it), and anything else disables the memory: a
// native session must not fall back to the legacy transport the contract retires.
function providerRefused(token) {
    const text = token === undefined || token === null ? "" : String(token);
    const bare = text.startsWith("{") && text.endsWith("}") ? text.slice(1, -1) : text;
    return !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(bare)
        || bare === "00000000-0000-0000-0000-000000000000";
}

// What the native path does with a window's identity: "track" binds the window to the writer
// now (not bound yet, and it has a key), "keep" leaves the binding alone (the same key), and
// "refuse" must neither bind nor record. The writer binds a window to one key for its whole
// lifetime (a second trackWindow is refused), so a window with no identity yet waits, and an
// identity that changed after the binding would file every later record under the app the
// window no longer is - those stay in the session cache only.
function trackingDecision(trackedKey, currentKey) {
    if (currentKey === "") {
        return "refuse";
    }
    if (trackedKey === undefined || trackedKey === null) {
        return "track";
    }
    return trackedKey === currentKey ? "keep" : "refuse";
}

// The next event sequence to submit for a key. The writer orders a key's events globally (its
// per-key watermark rejects any sequence it has already seen for the app), so every window of
// one app draws from the same counter: a per-window counter would have the second window of an
// app rejected as outdated from its first record.
function nextEventSequence(sequences, key) {
    return (sequences[key] || 0) + 1;
}

// The next sequence to try after the writer answered OutdatedEvent: the script was reloaded
// while the writer (which outlives provider incarnations) kept the key's watermark, and the
// watermark is not readable through the facade. Sequences only have to be strictly increasing,
// so the catch-up strides exponentially instead of losing one record per number.
function caughtUpSequence(sequence) {
    return sequence + Math.max(1, sequence);
}

// What a refused trackWindow means, once the writer says which key it holds the window under
// (windowBinding; empty when it holds none): the same key is the reload case - the binding an
// earlier incarnation of this script left is exactly the one to keep writing through. Another
// key means the window's identity changed across the reload, the same never-rebound policy as
// an identity that changed after the binding: the record files under the binding's key, not
// under any key the caller passes, so writing on an assumed key would overwrite the earlier
// app's entry where nothing could detect or undo it. Empty means the refusal was the writer
// being busy, so the next record tries the track again (until then the record stays in the
// session cache - never an assumed key).
function refusedBindingDecision(bound, key) {
    if (bound === key) {
        return "confirmed";
    }
    return bound === "" ? "retry" : "changed";
}

// The cache after re-reading the writer's entry for key: the writer's rectangle is the
// authority. A suppressed or deferred submission leaves the entry at the writer's decision, and
// a deferred update only becomes visible in the snapshot after its barrier ended - both later
// than the cache's own write, so the refresh at the read (the restore) is what observes it. A
// key the writer does not carry, or an entry it would not validate, leaves the cache alone.
function reconciled(apps, entries, key) {
    const entry = entries ? entries[key] : undefined;
    if (entry === undefined) {
        return apps;
    }
    const rect = valid(entry);
    if (rect) {
        apps[key] = rect;
    }
    return apps;
}
