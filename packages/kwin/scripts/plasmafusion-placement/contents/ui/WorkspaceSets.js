// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
.pragma library

// Pure logic for Named Workspace Sets (3+ apps) inside plasmafusion-placement: pending-launch
// plan parsing and validation, multi-identity one-to-one window matching, clamped fractional
// slot geometry, and eligible-window capture. No KWin types so packages/kwin/tests/workspace-sets.test.js
// drives every rule in Node.

const MAX_APPS = 12;
const MAX_PENDING_PLANS = 8;
const MIN_DESKTOP = 1;
const MAX_DESKTOP = 25;
const MAX_SCREEN_LEN = 64;
const MAX_WM_CLASS_LEN = 128;
const MAX_NONCE_LEN = 128;
const MIN_FRACTION = 0.05;
const FRACTION_EPS = 0.001;
const DESKTOP_ID_RE = /^[A-Za-z0-9._-]+\.desktop$/;
const CONTROL_AND_BIDI_RE = /[\u0000-\u001f\u007f-\u009f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/g;

function isSafeDesktopId(value) {
    if (typeof value !== "string" || value.length === 0) {
        return false;
    }
    if (value.charAt(0) === "." || value.indexOf("..") >= 0) {
        return false;
    }
    return DESKTOP_ID_RE.test(value);
}

function sanitizeScreen(raw) {
    if (raw === undefined || raw === null) {
        return "";
    }
    if (typeof raw !== "string") {
        return null;
    }
    const cleaned = raw.replace(CONTROL_AND_BIDI_RE, "").trim();
    if (Array.from(cleaned).length > MAX_SCREEN_LEN) {
        return null;
    }
    return cleaned;
}

function normalizeIdentity(raw) {
    if (raw === undefined || raw === null) {
        return "";
    }
    let id = String(raw).trim();
    if (id === "") {
        return "";
    }
    const slash = id.lastIndexOf("/");
    if (slash >= 0) {
        id = id.slice(slash + 1);
    }
    id = id.replace(/\.desktop$/i, "");
    return id.toLowerCase();
}

function dotTail(stem) {
    const idx = stem.lastIndexOf(".");
    return idx >= 0 && idx + 1 < stem.length ? stem.slice(idx + 1) : "";
}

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

function crxResourceName(raw) {
    const rn = normalizeIdentity(raw);
    return rn.startsWith("crx_") && rn.length > 4 ? rn : "";
}

// Builds the deduplicated lowercase identities of a window from its desktopFileName,
// resourceClass, and optional resourceName so Firefox, Chromium, Electron, Flatpak reverse-DNS,
// and XWayland Chromium-family PWAs (crx_<id>) all match without colliding with the main browser.
function windowIdentities(resourceClass, desktopFileName, resourceName) {
    const out = [];
    const seen = Object.create(null);
    const df = normalizeIdentity(desktopFileName);
    const rc = normalizeIdentity(resourceClass);
    const rn = crxResourceName(resourceName);
    if (rn !== "" && (df === "" || CHROMIUM_BROWSER_IDS[df] === true)) {
        return [rn];
    }
    if (df !== "" && !seen[df]) {
        seen[df] = true;
        out.push(df);
    }
    if (rn !== "" && !seen[rn]) {
        seen[rn] = true;
        out.push(rn);
    }
    if (rc !== "" && !seen[rc] && !(rn !== "" && CHROMIUM_BROWSER_IDS[rc] === true)) {
        seen[rc] = true;
        out.push(rc);
    }
    return out;
}

function validFraction(value, lo, hi, inclusiveHi) {
    if (typeof value !== "number" || !Number.isFinite(value)) {
        return false;
    }
    if (value < lo) {
        return false;
    }
    return inclusiveHi ? value <= hi : value < hi;
}

function validateRule(raw, index) {
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
        return null;
    }
    if (!isSafeDesktopId(raw.desktopId)) {
        return null;
    }
    const desk = raw.desktop;
    if (typeof desk !== "number" || !Number.isFinite(desk) || Math.floor(desk) !== desk
            || desk < MIN_DESKTOP || desk > MAX_DESKTOP) {
        return null;
    }
    const screen = sanitizeScreen(raw.screen);
    if (screen === null) {
        return null;
    }
    let wmClass = "";
    if (raw.wmClass !== undefined && raw.wmClass !== null) {
        if (typeof raw.wmClass !== "string") {
            return null;
        }
        wmClass = raw.wmClass.replace(CONTROL_AND_BIDI_RE, "").trim();
        if (Array.from(wmClass).length > MAX_WM_CLASS_LEN) {
            return null;
        }
    }
    if (!validFraction(raw.x, 0, 1, false) || !validFraction(raw.y, 0, 1, false)
            || !validFraction(raw.width, MIN_FRACTION, 1, true)
            || !validFraction(raw.height, MIN_FRACTION, 1, true)) {
        return null;
    }
    if (raw.x + raw.width > 1 + FRACTION_EPS || raw.y + raw.height > 1 + FRACTION_EPS) {
        return null;
    }
    const stem = normalizeIdentity(raw.desktopId);
    const wmClassStem = normalizeIdentity(wmClass);
    return {
        index: index,
        desktopId: raw.desktopId,
        stem: stem,
        tail: dotTail(stem),
        wmClassStem: wmClassStem,
        wmClassTail: dotTail(wmClassStem),
        desktop: desk,
        screen: screen,
        x: raw.x,
        y: raw.y,
        width: raw.width,
        height: raw.height,
        matched: false,
        windowId: "",
    };
}

// Parses and validates a pending Workspace Set apply plan (JSON string or plain object).
function parsePlan(raw) {
    let data = raw;
    if (typeof raw === "string") {
        if (raw.trim() === "") {
            return null;
        }
        try {
            data = JSON.parse(raw);
        } catch (e) {
            return null;
        }
    }
    if (!data || typeof data !== "object" || Array.isArray(data)) {
        return null;
    }
    const nonce = typeof data.nonce === "string" ? data.nonce.trim() : "";
    if (nonce.length === 0 || nonce.length > MAX_NONCE_LEN || CONTROL_AND_BIDI_RE.test(nonce)) {
        return null;
    }
    if (typeof data.expiresAtMs !== "number" || !Number.isFinite(data.expiresAtMs) || data.expiresAtMs <= 0) {
        return null;
    }
    const reuse = data.reuse === undefined ? true : Boolean(data.reuse);
    if (!Array.isArray(data.apps) || data.apps.length === 0 || data.apps.length > MAX_APPS) {
        return null;
    }
    const rules = [];
    for (let i = 0; i < data.apps.length; ++i) {
        const rule = validateRule(data.apps[i], i);
        if (!rule) {
            return null;
        }
        rules.push(rule);
    }
    return {
        nonce: nonce,
        id: typeof data.id === "string" ? data.id : "",
        expiresAtMs: data.expiresAtMs,
        reuse: reuse,
        // Only a strict true: plans from older helpers get the reply they expect.
        reportMissingScreen: data.reportMissingScreen === true,
        rules: rules,
        matchedIds: Object.create(null),
        desktopIds: Object.create(null),
    };
}

function namedScreen(screens, name) {
    for (let i = 0; i < screens.length; ++i) {
        if (screens[i] && String(screens[i].name || "") === name) {
            return screens[i];
        }
    }
    return null;
}

function hasMissingScreen(plan, screens) {
    return plan.rules.some(rule => rule.screen !== "" && !namedScreen(screens, rule.screen));
}

function isExpired(plan, nowMs) {
    if (!plan || typeof plan.expiresAtMs !== "number" || !Number.isFinite(plan.expiresAtMs)) {
        return true;
    }
    const now = typeof nowMs === "number" && Number.isFinite(nowMs) ? nowMs : Date.now();
    return now >= plan.expiresAtMs;
}

function hasRemaining(plan) {
    if (!plan || !Array.isArray(plan.rules)) {
        return false;
    }
    for (let i = 0; i < plan.rules.length; ++i) {
        if (!plan.rules[i].matched) {
            return true;
        }
    }
    return false;
}

// Removes expired or exhausted plans from a pending queue.
function prunePlans(plans, nowMs) {
    if (!Array.isArray(plans) || plans.length === 0) {
        return [];
    }
    const out = [];
    for (let i = 0; i < plans.length; ++i) {
        const p = plans[i];
        if (p && !isExpired(p, nowMs) && hasRemaining(p)) {
            out.push(p);
        }
    }
    return out;
}

// Appends a validated plan to the bounded pending queue without discarding still-active
// plans from overlapping opens (deduplicating by nonce).
function enqueuePlan(plans, plan, nowMs) {
    const active = prunePlans(plans, nowMs);
    if (!plan || isExpired(plan, nowMs) || !hasRemaining(plan)) {
        return active;
    }
    for (let i = 0; i < active.length; ++i) {
        if (active[i].nonce === plan.nonce) {
            return active;
        }
    }
    active.push(plan);
    while (active.length > MAX_PENDING_PLANS) {
        active.shift();
    }
    return active;
}

// Matches a newly mapped window against the oldest active plan that has a compatible
// unconsumed rule, returning { rule, plan, plans }.
function matchAnyPlan(plans, identities, internalId, nowMs) {
    const active = prunePlans(plans, nowMs);
    for (let i = 0; i < active.length; ++i) {
        const plan = active[i];
        const rule = matchRule(plan, identities, internalId);
        if (rule) {
            return {
                rule: rule,
                plan: plan,
                plans: prunePlans(active, nowMs),
            };
        }
    }
    return { rule: null, plan: null, plans: active };
}

// Consumes one unconsumed rule matching `identities` (checking exact desktop stem / resourceClass
// first, then dot-tail fallback for reverse-DNS vs short names like org.mozilla.firefox / firefox).
// Never matches the same window internalId twice.
function matchRule(pending, identities, internalId) {
    if (!pending || !Array.isArray(pending.rules)) {
        return null;
    }
    const winKey = internalId !== undefined && internalId !== null ? String(internalId) : "";
    if (winKey !== "" && pending.matchedIds && pending.matchedIds[winKey]) {
        return null;
    }
    const rawList = Array.isArray(identities) ? identities : (identities ? [identities] : []);
    const norms = [];
    const seen = Object.create(null);
    for (let i = 0; i < rawList.length; ++i) {
        const n = normalizeIdentity(rawList[i]);
        if (n !== "" && !seen[n]) {
            seen[n] = true;
            norms.push(n);
        }
    }
    if (norms.length === 0) {
        return null;
    }

    // Pass 1a: exact desktop stem match across all rules first so a shared StartupWMClass alias
    // (e.g. Default vs Profile_1 for the same Chrome PWA) never steals another profile's exact match.
    for (let i = 0; i < pending.rules.length; ++i) {
        const rule = pending.rules[i];
        if (rule.matched) {
            continue;
        }
        if (seen[rule.stem]) {
            rule.matched = true;
            rule.windowId = winKey;
            if (winKey !== "" && pending.matchedIds) {
                pending.matchedIds[winKey] = true;
            }
            return rule;
        }
    }

    // Pass 1b: StartupWMClass / CRX alias match when no rule had an exact desktop stem match.
    for (let i = 0; i < pending.rules.length; ++i) {
        const rule = pending.rules[i];
        if (rule.matched) {
            continue;
        }
        if (rule.wmClassStem !== "" && seen[rule.wmClassStem]) {
            rule.matched = true;
            rule.windowId = winKey;
            if (winKey !== "" && pending.matchedIds) {
                pending.matchedIds[winKey] = true;
            }
            return rule;
        }
    }

    // Pass 2a: dot-tail match against desktop stems before wmClass aliases.
    for (let i = 0; i < pending.rules.length; ++i) {
        const rule = pending.rules[i];
        if (rule.matched) {
            continue;
        }
        let hit = false;
        for (let j = 0; j < norms.length; ++j) {
            const id = norms[j];
            const idTail = dotTail(id);
            if ((rule.tail !== "" && rule.tail === id) || idTail === rule.stem) {
                hit = true;
                break;
            }
        }
        if (hit) {
            rule.matched = true;
            rule.windowId = winKey;
            if (winKey !== "" && pending.matchedIds) {
                pending.matchedIds[winKey] = true;
            }
            return rule;
        }
    }

    // Pass 2b: dot-tail match against StartupWMClass aliases.
    for (let i = 0; i < pending.rules.length; ++i) {
        const rule = pending.rules[i];
        if (rule.matched) {
            continue;
        }
        let hit = false;
        for (let j = 0; j < norms.length; ++j) {
            const id = norms[j];
            const idTail = dotTail(id);
            if ((rule.wmClassTail !== "" && rule.wmClassTail === id)
                    || (rule.wmClassStem !== "" && idTail === rule.wmClassStem)) {
                hit = true;
                break;
            }
        }
        if (hit) {
            rule.matched = true;
            rule.windowId = winKey;
            if (winKey !== "" && pending.matchedIds) {
                pending.matchedIds[winKey] = true;
            }
            return rule;
        }
    }
    return null;
}

// Converts a validated fractional rule into a pixel rectangle clamped strictly inside `area`.
function slotRect(area, rule) {
    if (!area || typeof area !== "object" || !rule || typeof rule !== "object") {
        return null;
    }
    const ax = Math.round(Number(area.x));
    const ay = Math.round(Number(area.y));
    const aw = Math.round(Number(area.width));
    const ah = Math.round(Number(area.height));
    if (!Number.isFinite(ax) || !Number.isFinite(ay) || !Number.isFinite(aw) || !Number.isFinite(ah)
            || aw <= 0 || ah <= 0) {
        return null;
    }
    let rx = ax + Math.round(Number(rule.x) * aw);
    let ry = ay + Math.round(Number(rule.y) * ah);
    let rw = Math.round(Number(rule.width) * aw);
    let rh = Math.round(Number(rule.height) * ah);
    if (!Number.isFinite(rx) || !Number.isFinite(ry) || !Number.isFinite(rw) || !Number.isFinite(rh)) {
        return null;
    }
    if (rx < ax) {
        rx = ax;
    }
    if (ry < ay) {
        ry = ay;
    }
    if (rx >= ax + aw) {
        rx = ax + aw - 1;
    }
    if (ry >= ay + ah) {
        ry = ay + ah - 1;
    }
    if (rw < 1) {
        rw = 1;
    }
    if (rh < 1) {
        rh = 1;
    }
    if (rx + rw > ax + aw) {
        rw = Math.max(1, (ax + aw) - rx);
    }
    if (ry + rh > ay + ah) {
        rh = Math.max(1, (ay + ah) - ry);
    }
    return { x: rx, y: ry, width: rw, height: rh };
}

function desktopIdForWindow(w) {
    let raw = String(w.desktopFileName || "").trim();
    const df = normalizeIdentity(raw);
    const rn = crxResourceName(w.resourceName);
    if (rn !== "" && (df === "" || CHROMIUM_BROWSER_IDS[df] === true)) {
        raw = rn;
    } else if (raw !== "") {
        const slash = raw.lastIndexOf("/");
        if (slash >= 0) {
            raw = raw.slice(slash + 1);
        }
    } else {
        raw = String(w.resourceClass || "").trim();
    }
    if (raw === "") {
        return "";
    }
    if (!raw.endsWith(".desktop")) {
        raw = raw + ".desktop";
    }
    return isSafeDesktopId(raw) ? raw : "";
}

function clampNumber(value, lo, hi) {
    return Math.max(lo, Math.min(hi, value));
}

function round4(value) {
    return Math.round(value * 10000) / 10000;
}

function alive(w) {
    return !!w && w.deleted === false;
}

// Returns true when a window belongs to `currentActivity` (or spans all activities, i.e. empty list).
// Accepts both plain JS arrays and Qt QStringList-like collections.
function isOnActivity(activities, currentActivity) {
    const cur = currentActivity !== undefined && currentActivity !== null ? String(currentActivity) : "";
    if (cur === "" || !activities || typeof activities.length !== "number" || activities.length === 0) {
        return true;
    }
    for (let i = 0; i < activities.length; ++i) {
        if (String(activities[i]) === cur) {
            return true;
        }
    }
    return false;
}

// Resolves the target KWin VirtualDesktop for `oneBasedIndex` within `plan`, caching each saved
// desktop number's live desktop id so dynamic-workspaces pruning between arriving windows keeps
// apps assigned to the same saved desktop together without colliding across distinct saved desktops.
function resolveDesktopForPlan(plan, oneBasedIndex, getLiveDesktops, ensureDesktopCount) {
    const target = Math.max(MIN_DESKTOP, Math.min(MAX_DESKTOP, Math.floor(Number(oneBasedIndex) || MIN_DESKTOP)));
    const key = String(target);
    const desktopMap = plan && plan.desktopIds ? plan.desktopIds : null;
    const readLive = function() {
        return typeof getLiveDesktops === "function" ? (getLiveDesktops() || []) : (getLiveDesktops || []);
    };
    const initial = readLive();
    if (desktopMap && desktopMap[key]) {
        const pinnedId = desktopMap[key];
        for (let i = 0; i < initial.length; ++i) {
            const d = initial[i];
            if (d && String(d.id || "") === pinnedId) {
                return d;
            }
        }
    }
    if (initial.length < target && typeof ensureDesktopCount === "function") {
        ensureDesktopCount(target);
    }
    let live = readLive();
    if (!live || live.length === 0) {
        return null;
    }
    const claimedByOther = Object.create(null);
    if (desktopMap) {
        for (const k in desktopMap) {
            if (k !== key && desktopMap[k]) {
                claimedByOther[desktopMap[k]] = true;
            }
        }
    }
    const baseIdx = Math.min(target, live.length) - 1;
    let resolved = live[baseIdx] || null;
    if (resolved && desktopMap && claimedByOther[String(resolved.id || "")]) {
        let alt = null;
        for (let i = baseIdx + 1; i < live.length; ++i) {
            const cand = live[i];
            if (cand && !claimedByOther[String(cand.id || "")]) {
                alt = cand;
                break;
            }
        }
        if (!alt && live.length < MAX_DESKTOP && typeof ensureDesktopCount === "function") {
            const prevLen = live.length;
            ensureDesktopCount(prevLen + 1);
            live = readLive();
            if (live.length > prevLen && live[prevLen] && !claimedByOther[String(live[prevLen].id || "")]) {
                alt = live[prevLen];
            }
        }
        if (alt) {
            resolved = alt;
        }
    }
    if (resolved && desktopMap && resolved.id !== undefined && resolved.id !== null) {
        const rid = String(resolved.id);
        if (rid !== "") {
            desktopMap[key] = rid;
        }
    }
    return resolved;
}

const REVIEW_TTL_MS = 120000;
const MAX_REVIEWS = 4;
const MAX_REVIEW_CANDIDATES = 8;
// The settle tolerance the late-configure guard uses (main.qml geometryChanged).
const PLACED_TOLERANCE_PX = 4;

function randomHex(length) {
    let out = "";
    while (out.length < length) {
        out += Math.floor(Math.random() * 0x10000).toString(16).padStart(4, "0");
    }
    return out.slice(0, length);
}

// The saved set a review describes; a later repair must present the same one.
function planSignature(plan) {
    return JSON.stringify([plan.id, plan.rules.map(r => [r.desktopId, r.desktop, r.screen, r.x, r.y, r.width, r.height])]);
}

// Whether a saved desktop layout tiles windows with the engines this KWin offers: Master/Stack
// and Dwindle need the native width control, Columns the per-workspace layouts as well.
function layoutTiles(mode, canResizeWidth, canPlaceWorkspaceLayouts) {
    if (mode === "master-stack" || mode === "dwindle") {
        return canResizeWidth === true;
    }
    return mode === "columns" && canResizeWidth === true && canPlaceWorkspaceLayouts === true;
}

// How closely a window's identities name a rule, ranked as matchRule's passes are: 1 the
// desktop ID, 2 its StartupWMClass, 3 and 4 their dotted tails; 0 not at all. Reads only.
function identityLevel(rule, identities) {
    let best = 0;
    for (let i = 0; i < identities.length; ++i) {
        const id = normalizeIdentity(identities[i]);
        if (id === "") {
            continue;
        }
        const idTail = dotTail(id);
        let level = 0;
        if (id === rule.stem) {
            return 1;
        } else if (rule.wmClassStem !== "" && id === rule.wmClassStem) {
            level = 2;
        } else if ((rule.tail !== "" && rule.tail === id) || idTail === rule.stem) {
            level = 3;
        } else if ((rule.wmClassTail !== "" && rule.wmClassTail === id)
                || (rule.wmClassStem !== "" && idTail === rule.wmClassStem)) {
            level = 4;
        }
        if (level > 0 && (best === 0 || level < best)) {
            best = level;
        }
    }
    return best;
}

// The slots a window belongs to: those its identities name most closely across the whole set,
// so an exact desktop ID wins over a StartupWMClass another app shares. When those slots are of
// more than one app, the window could be either and is ambiguous.
function windowFit(rules, identities) {
    const levels = rules.map(rule => identityLevel(rule, identities));
    const best = levels.reduce((low, level) => (level > 0 && (low === 0 || level < low) ? level : low), 0);
    const fits = levels.map(level => best > 0 && level === best);
    const apps = Object.create(null);
    rules.forEach((rule, i) => {
        if (fits[i]) {
            apps[rule.desktopId] = true;
        }
    });
    return { fits: fits, ambiguous: Object.keys(apps).length > 1 };
}

function percent(offset, size) {
    const value = Math.round(Number(offset) / Number(size) * 100);
    return Number.isFinite(value) && size > 0 ? Math.max(0, Math.min(100, value)) : 0;
}

// On every desktop, or on a few of them: not one place a slot could describe.
function onSeveralDesktops(win) {
    return !!win.allDesktops || !Array.isArray(win.desktops) || win.desktops.length !== 1;
}

// Only movable and tiled windows can be chosen; every other state says why not. `crossing`: the
// slot is on another display, which the window may leave only when KWin says so (acrossScreens).
function windowState(win, ambiguous, crossing) {
    if (ambiguous) {
        return "ambiguous";
    }
    if (win.fullScreen) {
        return "fullscreen";
    }
    if (onSeveralDesktops(win)) {
        return "multi-desktop";
    }
    if (win.keepAbove) {
        return "keep-above";
    }
    if (win.held || (crossing && win.acrossScreens !== true)) {
        return "held";
    }
    if (win.minimized) {
        return "minimized";
    }
    return win.tiled ? "tiled" : "movable";
}

function isPlacedAt(win, rule, display, view) {
    if (win.fullScreen || win.minimized || onSeveralDesktops(win) || win.desktops[0] !== rule.desktop
            || win.display !== display) {
        return false;
    }
    const rect = slotRect(view.areaFor(display, rule.desktop), rule);
    const f = win.frame;
    return !!rect && Math.abs(f.x - rect.x) <= PLACED_TOLERANCE_PX && Math.abs(f.y - rect.y) <= PLACED_TOLERANCE_PX
        && Math.abs(f.width - rect.width) <= PLACED_TOLERANCE_PX
        && Math.abs(f.height - rect.height) <= PLACED_TOLERANCE_PX;
}

function waitsForLaunch(pending, plan, index, nowMs) {
    const rule = plan.rules[index];
    return (pending || []).some(p => p && p.id === plan.id && !isExpired(p, nowMs)
        && Array.isArray(p.rules) && p.rules.length === plan.rules.length && !p.rules[index].matched
        && p.rules[index].desktopId === rule.desktopId);
}

// As many rows as possible matched to one column each where edges[row][column], rows tried in
// order and columns in order, so the same edges give the same answer.
function matchOneToOne(edges, columns) {
    const rowOf = [];
    for (let j = 0; j < columns; ++j) {
        rowOf.push(-1);
    }
    const columnOf = edges.map(() => -1);
    const augment = (r, seen) => {
        for (let j = 0; j < columns; ++j) {
            if (!edges[r][j] || seen[j]) {
                continue;
            }
            seen[j] = true;
            if (rowOf[j] < 0 || augment(rowOf[j], seen)) {
                rowOf[j] = r;
                columnOf[r] = j;
                return true;
            }
        }
        return false;
    };
    edges.forEach((row, r) => augment(r, rowOf.map(() => false)));
    return { rowOf: rowOf, columnOf: columnOf };
}

// One new window ends one wait, and a placed window can only end its own slot's wait.
// Keep completed approvals in the minute's budget. Mark arrivals as known to the other
// pending slots too, so moving a window or expiring its first hold cannot count it twice.
function heldSlots(plan, view, windows, fits, placed, available, nowMs) {
    const activity = String(view.activity || "");
    const rules = plan.rules;
    const launches = keepLaunches(view.launches, nowMs);
    const pending = launches.filter(h => !h.completed && h.id === plan.id && h.activity === activity
        && h.count === rules.length && h.desktopId === rules[h.index].desktopId);
    const holds = rules.map((rule, index) => pending.find(h => h.index === index));
    const edges = holds.map((hold, index) => windows.map((win, j) => !!hold && available[index]
        && (placed.windowOf[index] === j || (placed.windowOf[index] < 0 && placed.slotOf[j] < 0))
        && fits[j].fits[index] && !hold.known[win.key]));
    const ended = matchOneToOne(edges, windows.length);
    const arrivals = windows.filter((win, j) => ended.rowOf[j] >= 0);
    const waiting = holds.map((hold, index) => !!hold && ended.columnOf[index] < 0);
    if (arrivals.length === 0) {
        return { waiting: waiting, launches: launches };
    }
    const updated = launches.map(h => {
        if (!pending.includes(h)) {
            return h;
        }
        const known = Object.assign(Object.create(null), h.known);
        arrivals.forEach(win => { known[win.key] = true; });
        return Object.assign({}, h, { known: known, completed: !waiting[h.index] });
    });
    return { waiting: waiting, launches: updated };
}

// The activities a window is on, to compare: never part of a reply.
function membershipOf(win) {
    return Array.from(win.activities || [], String).sort().join("\n");
}

function describeCandidate(win, ambiguous, crossing) {
    const a = win.area || { x: 0, y: 0, width: 0, height: 0 };
    return {
        handle: null,
        display: win.display,
        desktop: onSeveralDesktops(win) ? null : win.desktops[0],
        x: percent(win.frame.x - a.x, a.width),
        y: percent(win.frame.y - a.y, a.height),
        width: percent(win.frame.width, a.width),
        height: percent(win.frame.height, a.height),
        state: windowState(win, ambiguous, crossing),
    };
}

// Which window places which slot: as many slots as possible, one window each, only where the
// window is observed in the slot and belongs to it (windowFit). Slots are tried in order and
// windows in stacking order, so the answer is the same for the same state.
function assignPlaced(rules, windows, fits, available, view) {
    const edges = rules.map((rule, r) => windows.map((win, j) => available[r] && fits[j].fits[r] && !fits[j].ambiguous
        && isPlacedAt(win, rule, rule.screen !== "" ? rule.screen : win.display, view)));
    const matched = matchOneToOne(edges, windows.length);
    return { slotOf: matched.rowOf, windowOf: matched.columnOf };
}

function selectable(candidate) {
    return candidate.state === "movable" || candidate.state === "tiled";
}

// A window as a person tells it apart: display, desktop, position and size.
function describe(candidate) {
    return [candidate.display, candidate.desktop, candidate.x, candidate.y, candidate.width, candidate.height].join("|");
}

// What a retry compares with the review: the window as described and the activities it is on.
function offerOf(entry) {
    return JSON.stringify([describe(entry.candidate), entry.membership]);
}

// Updated launch records and how each slot stands in the current view. Each slot has
// {status, target, entries}, the entries being the
// slot's windows that no slot holds, {key, membership, candidate} in stacking order. Reads only.
function assessSet(plan, view, nowMs) {
    const windows = view.windows || [];
    const rules = plan.rules;
    const targets = rules.map(rule => ({
        display: rule.screen,
        desktop: rule.desktop,
        displayAvailable: rule.screen === "" || view.displays.indexOf(rule.screen) >= 0,
        desktopAvailable: rule.desktop <= view.desktopCount,
        tiling: typeof view.tilingFor === "function" && view.tilingFor(rule.screen, rule.desktop) === true,
    }));
    const available = targets.map(t => t.displayAvailable && t.desktopAvailable);
    const fits = windows.map(win => windowFit(rules, win.identities));
    const placed = assignPlaced(rules, windows, fits, available, view);
    const held = heldSlots(plan, view, windows, fits, placed, available, nowMs);
    const slots = rules.map((rule, index) => {
        const target = targets[index];
        if (placed.windowOf[index] >= 0) {
            return { status: "placed", target: target, entries: [] };
        }
        // Every window of this slot, placed ones included: one a person cannot tell from
        // another of them is no clear choice.
        const belonging = [];
        windows.forEach((win, j) => {
            if (fits[j].fits[index]) {
                belonging.push(j);
            }
        });
        const seen = Object.create(null);
        const described = belonging.map(j => describeCandidate(windows[j], fits[j].ambiguous,
                                                               rule.screen !== "" && windows[j].display !== rule.screen));
        described.forEach(c => {
            seen[describe(c)] = (seen[describe(c)] || 0) + 1;
        });
        const entries = [];
        belonging.forEach((j, i) => {
            if (placed.slotOf[j] >= 0) {
                return;
            }
            const c = described[i];
            if (selectable(c) && seen[describe(c)] > 1) {
                c.state = "indistinguishable";
            }
            entries.push({ key: windows[j].key, membership: membershipOf(windows[j]), candidate: c });
        });
        let status = "missing";
        if (!available[index]) {
            status = "unavailable";
        } else if (waitsForLaunch(view.pending, plan, index, nowMs) || held.waiting[index]) {
            status = "waiting";
        } else if (entries.length > 0) {
            status = "elsewhere";
        }
        return { status: status, target: target, entries: entries };
    });
    return { slots: slots, launches: held.launches };
}

// A read-only look at `plan` (parsePlan) against `view`, the live state main.qml reads:
// {activity, displays, desktopCount, tilingFor(display, desktop), pending, launches,
// areaFor(display, desktop), windows: [{key, identities, display, desktops, allDesktops,
// activities, fullScreen, keepAbove, held, acrossScreens, tiled, minimized, frame, area}]}.
// Nothing is matched, moved or queued. The reply names windows by display, desktop and position
// only; the session maps its opaque handles to window keys, remembers the activity and what each
// slot offered, and stays in KWin.
function reviewSet(plan, view, nowMs, makeHex) {
    if (!plan || !view) {
        return null;
    }
    const token = makeHex(24);
    const handleFor = Object.create(null);
    const handles = Object.create(null);
    // Per slot, each offered handle and the window as the review described it.
    const offers = plan.rules.map(() => Object.create(null));
    const assessment = assessSet(plan, view, nowMs);
    const slots = assessment.slots.map((slot, index) => {
        const listed = slot.entries.slice(0, MAX_REVIEW_CANDIDATES);
        if (slot.status === "elsewhere") {
            listed.forEach(entry => {
                const c = entry.candidate;
                if (!selectable(c)) {
                    return;
                }
                if (!handleFor[entry.key]) {
                    let handle = makeHex(16);
                    while (handles[handle] !== undefined) {
                        handle = makeHex(16);
                    }
                    handles[handle] = entry.key;
                    handleFor[entry.key] = handle;
                }
                c.handle = handleFor[entry.key];
                offers[index][c.handle] = offerOf(entry);
            });
        }
        return {
            index: index, status: slot.status, target: slot.target, candidates: listed.map(entry => entry.candidate),
            omitted: slot.entries.length - listed.length,
        };
    });
    const expiresAtMs = nowMs + REVIEW_TTL_MS;
    return {
        launches: assessment.launches,
        reply: { token: token, expiresAtMs: expiresAtMs, slots: slots },
        session: {
            token: token, nonce: plan.nonce, setId: plan.id, signature: planSignature(plan),
            activity: String(view.activity || ""), expiresAtMs: expiresAtMs, handles: handles, offers: offers,
            statuses: slots.map(s => s.status),
        },
    };
}

// Whether a review already answered this request: invoking the action again adds nothing.
function reviewAnswered(reviews, nonce) {
    return (reviews || []).some(r => r && r.nonce === nonce);
}

// The live reviews: unexpired ones only, the newest few.
function keepReview(reviews, session, nowMs) {
    const out = (reviews || []).filter(r => r && r.expiresAtMs > nowMs);
    out.push(session);
    return out.slice(-MAX_REVIEWS);
}

// A retry waits this long at most for an approved launch's window: as long as a slow app takes
// to start, and no longer than a lost answer should keep the slot waiting.
const LAUNCH_HOLD_MS = 60000;
const MAX_LAUNCH_HOLDS = 24;
const TOKEN_RE = /^[0-9a-f]{24}$/;
const HANDLE_RE = /^[0-9a-f]{16}$/;

function slotIndex(value, count) {
    return typeof value === "number" && Number.isInteger(value) && value >= 0 && value < count;
}

// A retry request: the reviewed set in parsePlan's format, the review's `token`, the chosen
// `moves` ([{index, handle}]) and `launches` ([index]). Each slot and each handle at most once,
// slots only: a launch never names an app or a command. Null for anything else.
function parseRetry(raw) {
    let data = raw;
    if (typeof raw === "string") {
        try {
            data = JSON.parse(raw);
        } catch (e) {
            return null;
        }
    }
    const plan = parsePlan(data);
    if (!plan || typeof data.token !== "string" || !TOKEN_RE.test(data.token)
            || !Array.isArray(data.moves) || !Array.isArray(data.launches)) {
        return null;
    }
    const count = plan.rules.length;
    const slots = Object.create(null);
    const handles = Object.create(null);
    const moves = [];
    for (const move of data.moves) {
        if (!move || typeof move !== "object" || Array.isArray(move) || Object.keys(move).length !== 2
                || !slotIndex(move.index, count) || typeof move.handle !== "string" || !HANDLE_RE.test(move.handle)
                || slots[move.index] || handles[move.handle]) {
            return null;
        }
        slots[move.index] = true;
        handles[move.handle] = true;
        moves.push({ index: move.index, handle: move.handle });
    }
    for (const index of data.launches) {
        if (!slotIndex(index, count) || slots[index]) {
            return null;
        }
        slots[index] = true;
    }
    if (moves.length + data.launches.length === 0) {
        return null;
    }
    return { plan: plan, token: data.token, moves: moves, launches: data.launches.slice() };
}

// The live review a retry comes from, of the very same set: {session, reason}, with reason
// "expired" when no such review is kept and "set-changed" when the set differs from it.
function retrySession(reviews, request, nowMs) {
    const session = (reviews || []).find(r => r && r.token === request.token && r.expiresAtMs > nowMs) || null;
    if (!session) {
        return { session: null, reason: "expired" };
    }
    if (session.setId !== request.plan.id || session.signature !== planSignature(request.plan)) {
        return { session: null, reason: "set-changed" };
    }
    return { session: session, reason: "" };
}

// What every choice needs at the moment it is carried out: a review that has not expired, made
// in the activity that is current now. "" when both hold.
function sessionRefusal(session, view, nowMs) {
    if (!(session.expiresAtMs > nowMs)) {
        return "expired";
    }
    return String(view.activity || "") === session.activity ? "" : "activity-changed";
}

// Whether the chosen window may move into its slot now: the review is still current, it
// offered that handle for that slot, the window is still there as the review described it, on
// the same activities, and safe to move, and the slot still waits for it on its own display and
// desktop, without tiling. Returns {key, display, desktop, rect, reason: ""} or {reason}. Reads
// only.
function checkMove(session, plan, view, move, nowMs) {
    const refused = sessionRefusal(session, view, nowMs);
    if (refused !== "") {
        return { reason: refused };
    }
    const offered = session.offers[move.index];
    const key = session.handles[move.handle];
    if (!offered || offered[move.handle] === undefined || key === undefined) {
        return { reason: "not-offered" };
    }
    const win = (view.windows || []).find(w => w.key === key);
    if (!win) {
        return { reason: "window-gone" };
    }
    const slot = (view.assessment || assessSet(plan, view, nowMs)).slots[move.index];
    if (slot.status === "placed" || slot.status === "waiting" || slot.status === "unavailable") {
        return { reason: slot.status };
    }
    const entry = slot.entries.find(e => e.key === key);
    if (!entry || offerOf(entry) !== offered[move.handle]) {
        return { reason: "window-changed" };
    }
    // Minimized, or unable to leave its display for the slot's, among the others.
    const state = entry.candidate.state;
    if (state === "tiled" || (state === "movable" && slot.target.tiling)) {
        return { reason: "tiling" };
    }
    if (state !== "movable") {
        return { reason: state };
    }
    const rule = plan.rules[move.index];
    const display = rule.screen !== "" ? rule.screen : win.display;
    const rect = slotRect(view.areaFor(display, rule.desktop), rule);
    if (!rect) {
        return { reason: "unavailable" };
    }
    return { key: key, display: display, desktop: rule.desktop, rect: rect, reason: "" };
}

// Whether the slot's app may start: the review is still current, it showed the slot missing and
// it still is, with no Open or earlier retry in this activity waiting for it. Returns {reason},
// "" when it may. Earlier approvals in the same request also need a hold until the reply is sent.
function checkLaunch(session, plan, view, index, nowMs, reserved = 0) {
    const refused = sessionRefusal(session, view, nowMs);
    if (refused !== "") {
        return { reason: refused };
    }
    if (session.statuses[index] !== "missing") {
        return { reason: "not-offered" };
    }
    const status = (view.assessment || assessSet(plan, view, nowMs)).slots[index].status;
    if (status !== "missing") {
        return { reason: status === "elsewhere" ? "not-missing" : status };
    }
    // Evicting an unexpired hold could let a second retry start the same app twice.
    const full = keepLaunches(view.launches, nowMs).length + reserved >= MAX_LAUNCH_HOLDS;
    return { reason: full ? "launch-limit" : "" };
}

// The launches still held: unexpired ones.
function keepLaunches(launches, nowMs) {
    return (launches || []).filter(h => h && h.expiresAtMs > nowMs);
}

// Holds an approved launch of slot `index` in the current activity, so the slot waits there and
// no second launch is approved. The windows of the slot open now are remembered: only another
// one ends the wait (heldSlots). Nothing is armed to move that window when it arrives.
function holdLaunch(launches, plan, index, view, nowMs) {
    const known = Object.create(null);
    (view.windows || []).forEach(win => {
        if (windowFit(plan.rules, win.identities).fits[index]) {
            known[win.key] = true;
        }
    });
    const out = keepLaunches(launches, nowMs);
    out.push({
        id: plan.id, count: plan.rules.length, index: index, desktopId: plan.rules[index].desktopId,
        activity: String(view.activity || ""), expiresAtMs: nowMs + LAUNCH_HOLD_MS, known: known,
    });
    return out.slice(-MAX_LAUNCH_HOLDS);
}

// Captures eligible normal windows as fractional workspace set entries (max 12), excluding
// skipTaskbar, skipSwitcher, specialWindow, modal, transient, deleted/destroyed, other-activity,
// and non-normal windows.
function captureWindows(windows, areaForWindow, desktopIndexFor, currentActivity) {
    if (!windows || typeof windows.length !== "number") {
        return [];
    }
    const out = [];
    for (let i = 0; i < windows.length && out.length < MAX_APPS; ++i) {
        const w = windows[i];
        if (!alive(w) || !w.normalWindow || w.specialWindow || w.modal
                || w.transient || w.skipTaskbar || w.skipSwitcher
                || !isOnActivity(w.activities, currentActivity)) {
            continue;
        }
        const df = normalizeIdentity(w.desktopFileName);
        const rn = crxResourceName(w.resourceName);
        const isCrxFallback = rn !== "" && (df === "" || CHROMIUM_BROWSER_IDS[df] === true);
        const hasDesktopFile = !isCrxFallback && String(w.desktopFileName || "").trim() !== "";
        const rawClass = isCrxFallback
            ? rn
            : String(w.resourceClass || "").replace(CONTROL_AND_BIDI_RE, "").trim();
        const desktopId = desktopIdForWindow(w);
        if (desktopId === "" && rawClass === "") {
            continue;
        }
        const g = w.frameGeometry;
        const area = typeof areaForWindow === "function" ? areaForWindow(w) : null;
        if (!g || !area || !Number.isFinite(Number(area.width)) || !Number.isFinite(Number(area.height))
                || Number(area.width) <= 0 || Number(area.height) <= 0) {
            continue;
        }
        const ax = Number(area.x);
        const ay = Number(area.y);
        const aw = Number(area.width);
        const ah = Number(area.height);
        const gx = Number(g.x);
        const gy = Number(g.y);
        const gw = Number(g.width);
        const gh = Number(g.height);
        if (!Number.isFinite(ax) || !Number.isFinite(ay) || !Number.isFinite(gx) || !Number.isFinite(gy)
                || !Number.isFinite(gw) || !Number.isFinite(gh) || gw <= 0 || gh <= 0) {
            continue;
        }
        const fx = round4(clampNumber((gx - ax) / aw, 0, 1 - MIN_FRACTION));
        const fy = round4(clampNumber((gy - ay) / ah, 0, 1 - MIN_FRACTION));
        const fw = round4(clampNumber(gw / aw, MIN_FRACTION, Math.max(MIN_FRACTION, 1 - fx)));
        const fh = round4(clampNumber(gh / ah, MIN_FRACTION, Math.max(MIN_FRACTION, 1 - fy)));
        let desk = typeof desktopIndexFor === "function" ? Number(desktopIndexFor(w)) : 1;
        if (!Number.isFinite(desk) || Math.floor(desk) !== desk) {
            desk = 1;
        }
        desk = Math.max(MIN_DESKTOP, Math.min(MAX_DESKTOP, desk));
        const rawScreen = w.screen !== undefined ? String(w.screen)
            : (w.output && w.output.name !== undefined ? String(w.output.name) : "");
        const screen = sanitizeScreen(rawScreen);
        const item = {
            desktopId: desktopId,
            desktop: desk,
            screen: screen === null ? "" : screen,
            x: fx,
            y: fy,
            width: fw,
            height: fh,
        };
        if (!hasDesktopFile && rawClass !== "") {
            item.resourceClass = rawClass;
        }
        out.push(item);
    }
    return out;
}
