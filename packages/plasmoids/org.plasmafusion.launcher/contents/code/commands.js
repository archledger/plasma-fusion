.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Launcher 2.0 command palette, search scopes, local KRunner scope filtering, deterministic
    offline OS Quick Actions, and bounded Quick Key aliases. Pure JS (Qt 6 QVariantList-safe and
    prototype-pollution-safe) so offline Node tests pin every invariant. Tests:
    tests/commands.test.js (not installed).
*/

var MAX_QUICK_KEYS = 64;
var MAX_KEY_LENGTH = 24;
var MAX_TARGET_LENGTH = 160;
var MAX_LABEL_LENGTH = 80;
var MAX_QUERY_TARGET_LENGTH = 120;
var MAX_COMMAND_RESULTS = 6;
var MAX_SEQUENCE_SCAN = MAX_QUICK_KEYS * 4;
var MAX_PARSE_SCAN = MAX_QUICK_KEYS * 16;

// Qt::Key_1 .. Qt::Key_5 and Qt::KeyboardModifier bitmasks (kept here so Node tests need no Qt).
var KEY_1 = 0x31;
var KEY_2 = 0x32;
var KEY_3 = 0x33;
var KEY_4 = 0x34;
var KEY_5 = 0x35;
var MOD_CONTROL = 0x04000000;
var MOD_ALT = 0x08000000;
var MOD_META = 0x10000000;

var SEARCH_SCOPES = [
    { id: "all", label: "All" },
    { id: "apps", label: "Apps" },
    { id: "files", label: "Files" },
    { id: "actions", label: "Actions" },
    { id: "windows", label: "Windows" },
];

// Local KRunner groups (S10, decision 6). Kept in sync with launcher.js `runnerGroups` and
// `searchRunners`. `browsertabs` is strictly opt-in; web/network runners stay excluded.
var APPS_RUNNERS = ["krunner_services"];
var SETTINGS_ACTION_RUNNERS = ["krunner_systemsettings", "krunner_sessions", "krunner_powerdevil"];
var FILES_RUNNERS = ["baloosearch", "krunner_recentdocuments", "krunner_placesrunner", "locations"];
var TOOLS_RUNNERS = [
    "calculator", "unitconverter", "org.kde.datetime", "krunner_shell",
    "krunner_kill", "krunner_charrunner", "krunner_katesessions", "krunner_konsoleprofiles",
];
var ACTION_TOOL_RUNNERS = ["calculator", "unitconverter", "org.kde.datetime"];
var WINDOWS_RUNNERS = ["windows"];
var BROWSER_TABS_RUNNER = "browsertabs";

// These Quick Actions work offline without extra privileges.
var BUILTIN_ACTIONS = [
    {
        id: "toggle-nightlight",
        title: "Toggle Night Light",
        description: "Warm or restore screen colour",
        icon: "redshift-status-on",
        keywords: ["night", "light", "warm", "blue", "redshift", "colour", "color", "toggle"],
        dispatch: { kind: "qs", value: "toggle-nightlight" },
    },
    {
        id: "toggle-darkstyle",
        title: "Toggle Dark Mode",
        description: "Switch between Dark and Light theme",
        icon: "weather-clear-night",
        keywords: ["dark", "light", "theme", "appearance", "mode", "toggle"],
        dispatch: { kind: "qs", value: "toggle-darkstyle" },
    },
    {
        id: "toggle-dnd",
        title: "Toggle Do Not Disturb",
        description: "Pause or resume desktop notifications",
        icon: "notifications-disabled",
        keywords: ["dnd", "do", "not", "disturb", "mute", "notifications", "quiet", "focus", "toggle"],
        dispatch: { kind: "qs", value: "toggle-dnd" },
    },
    {
        id: "toggle-keepawake",
        title: "Toggle Keep Awake",
        description: "Prevent screen sleep and locking",
        icon: "preferences-desktop-screensaver",
        keywords: ["keep", "awake", "caffeine", "sleep", "inhibit", "screen", "toggle"],
        dispatch: { kind: "qs", value: "toggle-keepawake" },
    },
    {
        id: "next-favorite-output",
        title: "Next Favorite Output",
        description: "Switch to the next connected audio output you starred",
        icon: "audio-volume-high",
        keywords: ["sound", "speakers", "headphones", "headset", "cycle", "favourite"],
        dispatch: { kind: "qs", value: "next-favorite-output" },
    },
    {
        id: "open-clipboard",
        title: "Open Clipboard & Snippets",
        description: "Search clipboard history and saved snippets",
        icon: "edit-paste",
        keywords: ["clipboard", "snippets", "history", "paste", "copy"],
        dispatch: { kind: "qs", value: "clipboard" },
    },
    {
        id: "plain-clipboard",
        title: "Copy as Plain Text",
        description: "Strip formatting from the current clipboard text",
        icon: "edit-clear",
        keywords: ["plain", "text", "strip", "formatting", "paste", "clipboard", "unformat"],
        dispatch: { kind: "qs", value: "plain" },
    },
    {
        id: "copy-screen-text",
        title: "Copy Text from Screen",
        description: "Select a screen area to copy text with OCR",
        icon: "edit-select-text",
        keywords: ["ocr", "copy", "text", "screen", "extract", "scan"],
        dispatch: { kind: "shortcut", value: "org.plasmafusion.copytext.desktop" },
    },
    {
        id: "region-screenshot",
        title: "Take Region Screenshot",
        description: "Capture a rectangular area of the screen",
        icon: "spectacle",
        keywords: ["screenshot", "capture", "snip", "region", "spectacle"],
        dispatch: { kind: "spectacle-region", value: "" },
    },
    {
        id: "open-quicksettings",
        title: "Open Quick Settings",
        description: "Wi-Fi, Bluetooth, audio, power and display controls",
        icon: "configure",
        keywords: ["quick", "settings", "control", "center", "centre", "panel"],
        dispatch: { kind: "qs", value: "sheet" },
    },
    {
        id: "open-presentation",
        title: "Open Presentation",
        description: "Check privacy settings before sharing your screen",
        icon: "video-display",
        keywords: ["presentation", "privacy", "screen", "sharing", "share", "streaming", "screencast"],
        dispatch: { kind: "qs", value: "presentation" },
    },
    {
        id: "open-notifications",
        title: "Open Notifications",
        description: "Show Notification Centre",
        icon: "notifications",
        keywords: ["notifications", "bell", "alerts", "centre", "center"],
        dispatch: { kind: "qs", value: "notifications" },
    },
    {
        id: "open-fusion-settings",
        title: "Plasma Fusion Settings",
        description: "Appearance, shell, power, tablet and restore",
        icon: "preferences-desktop-theme",
        keywords: ["plasma", "fusion", "settings", "kcm", "preferences", "theme", "restore"],
        dispatch: { kind: "settings", value: "kcm_plasmafusion" },
    },
    {
        id: "lock-screen",
        title: "Lock Screen",
        description: "Lock this session immediately",
        icon: "system-lock-screen",
        keywords: ["lock", "screen", "session", "away"],
        dispatch: { kind: "lock", value: "" },
    },
];

var BUILTIN_ACTIONS_BY_ID = Object.create(null);
for (var _bi = 0; _bi < BUILTIN_ACTIONS.length; ++_bi) {
    BUILTIN_ACTIONS_BY_ID[BUILTIN_ACTIONS[_bi].id] = BUILTIN_ACTIONS[_bi];
}

var QUICK_KEY_RE = /^[a-z0-9][a-z0-9._-]{0,23}$/;
var DESKTOP_ID_RE = /^[A-Za-z0-9._-]+\.desktop$/;
var WORKSPACE_SET_ID_RE = /^[a-z0-9][a-z0-9._-]{0,63}$/;
var CONTROL_AND_BIDI_RE = /[\u0000-\u001f\u007f-\u009f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/g;
var MAX_WORKSPACE_SETS = 32;
// Failed IDs are copied from one set in the helper's 1 MiB store, so its result stays below this.
var MAX_WORKSPACE_SET_RESULT = 1024 * 1024 + 1024;
var WORKSPACE_SET_HELPER = "plasma-fusion-workspace-set";
var HELPER_DIRS_SH = "\"$HOME/.local/libexec/plasma-fusion\" /usr/local/libexec/plasma-fusion "
    + "/usr/libexec/plasma-fusion /usr/lib/plasma-fusion /run/current-system/sw/libexec/plasma-fusion";

// Review and Retry (docs/parts/shell-launcher.md): the helper's `review --json` and
// `retry --json` formats (docs/parts/apppairs.md). Handles and tokens stay in this window's
// memory and in the helper's arguments; nothing here logs them.
var WORKSPACE_REVIEW_TOKEN_RE = /^[0-9a-f]{24}$/;
var WORKSPACE_REVIEW_HANDLE_RE = /^[0-9a-f]{16}$/;
// KWin's reply is at most 64 KiB; the helper adds the saved desktop IDs.
var MAX_WORKSPACE_REVIEW_RESULT = 256 * 1024;
var MAX_WORKSPACE_SLOTS = 12;
var MAX_WORKSPACE_REVIEW_CANDIDATES = 8;
var MAX_WORKSPACE_DESKTOP = 25;
// KWin checks the review's 2 minutes at each choice; a retry sent this close to the end would
// race it, so the window treats the review as expired this much earlier.
var WORKSPACE_REVIEW_MARGIN_MS = 3000;
var WORKSPACE_REVIEW_STATUSES = ["placed", "elsewhere", "waiting", "missing", "unavailable"];
var WORKSPACE_REVIEW_STATES = ["movable", "tiled", "fullscreen", "multi-desktop", "keep-above", "held", "minimized",
    "indistinguishable", "ambiguous"];
var WORKSPACE_REVIEW_UNAVAILABLE = ["transport", "kwin", "timeout", "reply"];
var WORKSPACE_RETRY_COMMON_REASONS = ["expired", "set-changed", "activity-changed", "not-offered", "placed", "waiting",
    "unavailable"];
var WORKSPACE_RETRY_REASONS = {
    move: WORKSPACE_RETRY_COMMON_REASONS.concat(["window-gone", "window-changed", "tiling", "minimized", "fullscreen",
        "multi-desktop", "keep-above", "held", "indistinguishable", "ambiguous"]),
    launch: WORKSPACE_RETRY_COMMON_REASONS.concat(["not-missing", "launch-limit"]),
};
// The outcomes the helper reports: it turns KWin's launch approval into requested or failed.
var WORKSPACE_RETRY_OUTCOMES = {
    move: ["moved", "requested", "declined"],
    launch: ["requested", "declined", "failed"],
};

// Lower case without accents so diacritic queries still match built-in actions.
function fold(text) {
    var s = String(text === undefined || text === null ? "" : text).toLowerCase();
    if (typeof s.normalize === "function") {
        s = s.normalize("NFD").replace(/[\u0300-\u036f]/g, "");
    }
    return s;
}

// Converts a JS Array or a Qt QVariantList-like sequence ({ 0: ..., length: N }) into a bounded
// plain JS Array, returning null for non-sequences. Qt 6 QML passes list properties through
// QVariantList, for which Array.isArray() is false; bounding the scan blocks { length: 1e9 } DoS.
function toSequence(value, limit) {
    if (Array.isArray(value)) {
        if (typeof limit === "number" && limit >= 0 && value.length > limit) {
            return value.slice(0, limit);
        }
        return value;
    }
    if (value && typeof value === "object" && typeof value.length === "number") {
        if (!isFinite(value.length) || value.length < 0 || Math.floor(value.length) !== value.length) {
            return null;
        }
        var cap = (typeof limit === "number" && limit >= 0) ? Math.min(value.length, limit) : value.length;
        var out = [];
        for (var i = 0; i < cap; ++i) {
            out.push(value[i]);
        }
        return out;
    }
    return null;
}

function appendUnique(out, seen, items) {
    for (var i = 0; i < items.length; ++i) {
        var id = items[i];
        if (!seen[id]) {
            seen[id] = true;
            out.push(id);
        }
    }
}

// Maps Ctrl+1..Ctrl+5 to scope index 0..4 when Ctrl is held and Alt/Meta are not held, else -1.
// Bare digits return -1 so typing numbers still searches, and Ctrl+Alt / Ctrl+Meta chords stay free.
function scopeIndexForKey(key, modifiers, ctrlBit, blockedMask) {
    var ctrl = ctrlBit === undefined ? MOD_CONTROL : Number(ctrlBit);
    var blocked = blockedMask === undefined ? (MOD_ALT | MOD_META) : Number(blockedMask);
    var mods = Number(modifiers) || 0;
    if ((mods & ctrl) === 0 || (mods & blocked) !== 0) {
        return -1;
    }
    var code = Number(key);
    if (!isFinite(code) || Math.floor(code) !== code || code < KEY_1 || code > KEY_5) {
        return -1;
    }
    var index = code - KEY_1;
    return index < SEARCH_SCOPES.length ? index : -1;
}

// Returns the deduplicated KRunner allowlist for a search scope and user source preferences.
// Explicit scope chips ("files", "windows") override disabled group toggles for that scope while
// keeping opt-in `browsertabs` strictly gated on `prefs.browserTabs === true`.
function runnersForScope(scope, prefs) {
    var p = (prefs && typeof prefs === "object") ? prefs : {};
    var allowFiles = p.files !== false;
    var allowTools = p.tools !== false;
    var allowWindows = p.windows !== false;
    var allowBrowserTabs = p.browserTabs === true;
    var s = typeof scope === "string" ? scope.trim().toLowerCase() : "all";
    var out = [];
    var seen = Object.create(null);

    if (s === "apps") {
        appendUnique(out, seen, APPS_RUNNERS);
        return out;
    }
    if (s === "files") {
        appendUnique(out, seen, FILES_RUNNERS);
        return out;
    }
    if (s === "actions") {
        appendUnique(out, seen, SETTINGS_ACTION_RUNNERS);
        if (allowTools) {
            appendUnique(out, seen, ACTION_TOOL_RUNNERS);
        }
        return out;
    }
    if (s === "windows") {
        appendUnique(out, seen, WINDOWS_RUNNERS);
        if (allowBrowserTabs) {
            appendUnique(out, seen, [BROWSER_TABS_RUNNER]);
        }
        return out;
    }

    appendUnique(out, seen, APPS_RUNNERS);
    appendUnique(out, seen, SETTINGS_ACTION_RUNNERS);
    if (allowFiles) {
        appendUnique(out, seen, FILES_RUNNERS);
    }
    if (allowTools) {
        appendUnique(out, seen, TOOLS_RUNNERS);
    }
    if (allowWindows) {
        appendUnique(out, seen, WINDOWS_RUNNERS);
    }
    if (allowBrowserTabs) {
        appendUnique(out, seen, [BROWSER_TABS_RUNNER]);
    }
    return out;
}

function builtinActionById(id) {
    if (typeof id !== "string" || id.length === 0) {
        return null;
    }
    return BUILTIN_ACTIONS_BY_ID[id] || null;
}

function validateQuickKeyKey(rawKey) {
    if (typeof rawKey !== "string") {
        return { key: "", error: "empty_key" };
    }
    var trimmed = rawKey.trim().toLowerCase();
    if (trimmed.length === 0) {
        return { key: "", error: "empty_key" };
    }
    if (trimmed.length > MAX_KEY_LENGTH) {
        return { key: "", error: "key_too_long" };
    }
    if (!QUICK_KEY_RE.test(trimmed)) {
        return { key: "", error: "invalid_key" };
    }
    return { key: trimmed, error: "" };
}

function validateQuickKeyTarget(rawTarget) {
    if (typeof rawTarget !== "string") {
        return { target: "", kind: "", value: "", error: "empty_target" };
    }
    var trimmed = rawTarget.trim();
    if (trimmed.length === 0) {
        return { target: "", kind: "", value: "", error: "empty_target" };
    }
    if (trimmed.indexOf("\u0000") >= 0) {
        return { target: "", kind: "", value: "", error: "invalid_target" };
    }
    if (trimmed.indexOf("action:") === 0) {
        var actionId = trimmed.slice(7).trim();
        if (actionId.length === 0) {
            return { target: "", kind: "", value: "", error: "invalid_target" };
        }
        if ((7 + actionId.length) > MAX_TARGET_LENGTH) {
            return { target: "", kind: "", value: "", error: "target_too_long" };
        }
        if (!BUILTIN_ACTIONS_BY_ID[actionId]) {
            return { target: "", kind: "", value: "", error: "invalid_target" };
        }
        return { target: "action:" + actionId, kind: "action", value: actionId, error: "" };
    }
    if (trimmed.indexOf("app:") === 0) {
        var desktopId = trimmed.slice(4).trim();
        if (desktopId.length === 0) {
            return { target: "", kind: "", value: "", error: "invalid_target" };
        }
        if ((4 + desktopId.length) > MAX_TARGET_LENGTH) {
            return { target: "", kind: "", value: "", error: "target_too_long" };
        }
        if (!DESKTOP_ID_RE.test(desktopId) || desktopId.charAt(0) === "." || desktopId.indexOf("..") >= 0) {
            return { target: "", kind: "", value: "", error: "invalid_target" };
        }
        return { target: "app:" + desktopId, kind: "app", value: desktopId, error: "" };
    }
    if (trimmed.indexOf("workspace-set:") === 0) {
        var wsId = trimmed.slice(14).trim();
        if (wsId.length === 0) {
            return { target: "", kind: "", value: "", error: "invalid_target" };
        }
        if ((14 + wsId.length) > MAX_TARGET_LENGTH) {
            return { target: "", kind: "", value: "", error: "target_too_long" };
        }
        if (!WORKSPACE_SET_ID_RE.test(wsId)) {
            return { target: "", kind: "", value: "", error: "invalid_target" };
        }
        return { target: "workspace-set:" + wsId, kind: "workspace-set", value: wsId, error: "" };
    }
    if (trimmed.indexOf("query:") === 0) {
        var queryText = trimmed.slice(6).replace(/\s+/g, " ").trim();
        if (queryText.length === 0 || /[\u0000-\u001f\u007f]/.test(queryText)) {
            return { target: "", kind: "", value: "", error: "invalid_target" };
        }
        if (queryText.length > MAX_QUERY_TARGET_LENGTH || (6 + queryText.length) > MAX_TARGET_LENGTH) {
            return { target: "", kind: "", value: "", error: "target_too_long" };
        }
        return { target: "query:" + queryText, kind: "query", value: queryText, error: "" };
    }
    return { target: "", kind: "", value: "", error: "invalid_target" };
}

function normalizeQuickKeyLabel(rawLabel, parsedTarget) {
    var label = typeof rawLabel === "string" ? rawLabel.replace(/\s+/g, " ").trim() : "";
    if (label.length > MAX_LABEL_LENGTH) {
        label = label.slice(0, MAX_LABEL_LENGTH).trim();
    }
    if (label.length > 0) {
        return label;
    }
    if (parsedTarget.kind === "action") {
        var action = BUILTIN_ACTIONS_BY_ID[parsedTarget.value];
        label = action ? action.title : parsedTarget.value;
    } else if (parsedTarget.kind === "app") {
        label = parsedTarget.value.replace(/\.desktop$/, "");
    } else if (parsedTarget.kind === "workspace-set") {
        label = "Open Workspace Set: " + parsedTarget.value;
    } else {
        label = parsedTarget.value;
    }
    if (label.length > MAX_LABEL_LENGTH) {
        label = label.slice(0, MAX_LABEL_LENGTH).trim();
    }
    return label;
}

function cleanQuickKeySequence(seq, scanCap) {
    if (!seq) {
        return [];
    }
    var out = [];
    var seen = Object.create(null);
    var limit = Math.min(seq.length, scanCap);
    for (var i = 0; i < limit && out.length < MAX_QUICK_KEYS; ++i) {
        var entry = seq[i];
        if (!entry || typeof entry !== "object" || Array.isArray(entry)) {
            continue;
        }
        var keyCheck = validateQuickKeyKey(entry.key);
        if (keyCheck.error !== "" || seen[keyCheck.key]) {
            continue;
        }
        var targetCheck = validateQuickKeyTarget(entry.target);
        if (targetCheck.error !== "") {
            continue;
        }
        seen[keyCheck.key] = true;
        out.push({
            key: keyCheck.key,
            target: targetCheck.target,
            label: normalizeQuickKeyLabel(entry.label, targetCheck),
        });
    }
    return out;
}

// Parses a JSON array of { key, target, label }. Malformed JSON, unknown targets, invalid keys,
// duplicates (case-insensitive) and items beyond MAX_QUICK_KEYS are dropped safely.
function parseQuickKeys(raw) {
    if (typeof raw !== "string" || raw.length === 0) {
        return [];
    }
    var parsed;
    try {
        parsed = JSON.parse(raw);
    } catch (e) {
        return [];
    }
    if (!Array.isArray(parsed)) {
        return [];
    }
    return cleanQuickKeySequence(parsed, MAX_PARSE_SCAN);
}

function serializeQuickKeys(items) {
    var seq = toSequence(items, MAX_SEQUENCE_SCAN);
    if (!seq) {
        return "[]";
    }
    return JSON.stringify(cleanQuickKeySequence(seq, MAX_SEQUENCE_SCAN));
}

// Validates and inserts a new Quick Key or updates an existing key in place (preserving order and
// working at MAX_QUICK_KEYS capacity). Returns { items, error, key } without mutating `items`.
function upsertQuickKey(items, draft) {
    var seq = toSequence(items, MAX_SEQUENCE_SCAN);
    var list = cleanQuickKeySequence(seq, MAX_SEQUENCE_SCAN);
    if (!draft || typeof draft !== "object" || Array.isArray(draft)) {
        return { items: list, error: "invalid_key", key: "" };
    }
    var keyCheck = validateQuickKeyKey(draft.key);
    if (keyCheck.error !== "") {
        return { items: list, error: keyCheck.error, key: "" };
    }
    var targetCheck = validateQuickKeyTarget(draft.target);
    if (targetCheck.error !== "") {
        return { items: list, error: targetCheck.error, key: "" };
    }
    var label = normalizeQuickKeyLabel(draft.label, targetCheck);
    var nextEntry = { key: keyCheck.key, target: targetCheck.target, label: label };

    var origKey = typeof draft.originalKey === "string" ? draft.originalKey.trim().toLowerCase() : "";
    var origIdx = -1;
    var existingIdx = -1;
    for (var i = 0; i < list.length; ++i) {
        if (origKey.length > 0 && list[i].key === origKey) {
            origIdx = i;
        }
        if (list[i].key === keyCheck.key) {
            existingIdx = i;
        }
    }

    if (origIdx >= 0) {
        if (existingIdx >= 0 && existingIdx !== origIdx) {
            return { items: list, error: "duplicate_key", key: "" };
        }
        var renamed = list.slice();
        renamed[origIdx] = nextEntry;
        return { items: renamed, error: "", key: keyCheck.key };
    }

    if (existingIdx >= 0) {
        var updated = list.slice();
        updated[existingIdx] = nextEntry;
        return { items: updated, error: "", key: keyCheck.key };
    }

    if (list.length >= MAX_QUICK_KEYS) {
        return { items: list, error: "capacity", key: "" };
    }

    return { items: list.concat([nextEntry]), error: "", key: keyCheck.key };
}

function removeQuickKey(items, key) {
    var seq = toSequence(items, MAX_SEQUENCE_SCAN);
    var list = cleanQuickKeySequence(seq, MAX_SEQUENCE_SCAN);
    var targetKey = typeof key === "string" ? key.trim().toLowerCase() : "";
    if (targetKey.length === 0) {
        return list;
    }
    return list.filter(function (entry) {
        return entry.key !== targetKey;
    });
}

function quickKeysFromInput(quickKeys) {
    if (typeof quickKeys === "string") {
        return parseQuickKeys(quickKeys);
    }
    var seq = toSequence(quickKeys, MAX_SEQUENCE_SCAN);
    return cleanQuickKeySequence(seq, MAX_SEQUENCE_SCAN);
}

function resolveLocalizedAction(action, localizedActions) {
    if (localizedActions && typeof localizedActions === "object"
        && Object.prototype.hasOwnProperty.call(localizedActions, action.id)) {
        var override = localizedActions[action.id];
        if (override && typeof override === "object") {
            return {
                title: (typeof override.title === "string" && override.title.length > 0)
                    ? override.title : action.title,
                description: (typeof override.description === "string" && override.description.length > 0)
                    ? override.description : action.description,
            };
        }
    }
    return { title: action.title, description: action.description };
}

function buildQuickKeyResult(entry, localizedActions) {
    var targetCheck = validateQuickKeyTarget(entry.target);
    if (targetCheck.error !== "") {
        return null;
    }
    if (targetCheck.kind === "action") {
        var action = BUILTIN_ACTIONS_BY_ID[targetCheck.value];
        if (!action) {
            return null;
        }
        var loc = resolveLocalizedAction(action, localizedActions);
        var hasCustomLabel = typeof entry.label === "string"
            && entry.label.length > 0
            && entry.label !== action.title;
        return {
            id: "qk:" + entry.key,
            quickKey: entry.key,
            title: hasCustomLabel ? entry.label : loc.title,
            description: loc.description,
            icon: action.icon,
            target: entry.target,
            dispatch: { kind: action.dispatch.kind, value: action.dispatch.value },
            isQuickKey: true,
            pinnedTop: true,
        };
    }
    if (targetCheck.kind === "app") {
        return {
            id: "qk:" + entry.key,
            quickKey: entry.key,
            title: entry.label,
            description: targetCheck.value,
            icon: targetCheck.value.replace(/\.desktop$/, ""),
            target: entry.target,
            dispatch: { kind: "app", value: targetCheck.value },
            isQuickKey: true,
            pinnedTop: true,
        };
    }
    if (targetCheck.kind === "workspace-set") {
        return {
            id: "qk:" + entry.key,
            quickKey: entry.key,
            title: entry.label,
            description: "Open Workspace Set: " + targetCheck.value,
            icon: "preferences-desktop-virtualdesktops",
            target: entry.target,
            dispatch: { kind: "workspace-set", value: targetCheck.value },
            isQuickKey: true,
            pinnedTop: true,
        };
    }
    return {
        id: "qk:" + entry.key,
        quickKey: entry.key,
        title: entry.label,
        description: targetCheck.value,
        icon: "system-search",
        target: entry.target,
        dispatch: { kind: "query", value: targetCheck.value },
        isQuickKey: true,
        pinnedTop: true,
    };
}

// Finds an exact trimmed lowercase Quick Key match in `quickKeys` (JSON string, Array, or
// QVariantList), returning the resolved command item or null.
function matchQuickKey(query, quickKeys, localizedActions) {
    var qLower = typeof query === "string" ? query.trim().toLowerCase() : "";
    if (qLower.length === 0) {
        return null;
    }
    var list = quickKeysFromInput(quickKeys);
    var byKey = Object.create(null);
    for (var i = 0; i < list.length; ++i) {
        byKey[list[i].key] = list[i];
    }
    var hit = byKey[qLower];
    return hit ? buildQuickKeyResult(hit, localizedActions) : null;
}

function scoreBuiltinAction(action, qFold, words, loc) {
    var titleFold = fold(action.title);
    var locTitleFold = fold(loc.title);
    var idFold = fold(action.id);
    var descFold = fold(action.description);
    var locDescFold = fold(loc.description);
    var kwFolds = [];
    for (var k = 0; k < action.keywords.length; ++k) {
        kwFolds.push(fold(action.keywords[k]));
    }
    var haystack = locTitleFold + " " + locDescFold + " " + titleFold + " " + idFold + " "
        + descFold + " " + kwFolds.join(" ");
    for (var i = 0; i < words.length; ++i) {
        if (haystack.indexOf(words[i]) === -1) {
            return 0;
        }
    }
    if (locTitleFold === qFold || titleFold === qFold || idFold === qFold) {
        return 400;
    }
    if (locTitleFold.indexOf(qFold) === 0 || titleFold.indexOf(qFold) === 0 || idFold.indexOf(qFold) === 0) {
        return 300;
    }
    if (locTitleFold.indexOf(qFold) >= 0 || titleFold.indexOf(qFold) >= 0) {
        return 220;
    }
    for (var j = 0; j < kwFolds.length; ++j) {
        if (kwFolds[j] === qFold) {
            return 200;
        }
    }
    var titleTokens = locTitleFold.split(/[\s&-]+/).concat(titleFold.split(/[\s&-]+/)).concat(kwFolds);
    var allPrefix = true;
    for (var w = 0; w < words.length; ++w) {
        var foundPrefix = false;
        for (var t = 0; t < titleTokens.length; ++t) {
            if (titleTokens[t].indexOf(words[w]) === 0) {
                foundPrefix = true;
                break;
            }
        }
        if (!foundPrefix) {
            allPrefix = false;
            break;
        }
    }
    return allPrefix ? 150 : 100;
}

// Constant zero-interpolation canonical HELPER_DIRS lookup for `plasma-fusion-workspace-set list --json`.
function workspaceSetListCommand() {
    return "sh -c 'for d in " + HELPER_DIRS_SH + "; do "
        + "if [ -x \"$d/" + WORKSPACE_SET_HELPER + "\" ]; then exec \"$d/" + WORKSPACE_SET_HELPER
        + "\" list --json; fi; done; exit 127'";
}

// Keep the validated slug in a positional argument, separate from the shell program.
function workspaceSetCommand(rawId) {
    if (typeof rawId !== "string") {
        return "";
    }
    var id = rawId.trim();
    if (!WORKSPACE_SET_ID_RE.test(id)) {
        return "";
    }
    // A staged helper may predate open --json. Probe before launching, never retry an open.
    return "sh -c 'for d in " + HELPER_DIRS_SH + "; do "
        + "h=\"$d/" + WORKSPACE_SET_HELPER + "\"; [ -x \"$h\" ] || continue; "
        + "case \"$(\"$h\" open --help 2>/dev/null)\" in *--json*) set -- \"$1\" --json;; esac; "
        + "exec \"$h\" open \"$@\"; done; exit 127' "
        + WORKSPACE_SET_HELPER + " '" + id + "'";
}

function parseWorkspaceSetResult(code, raw) {
    if (typeof raw !== "string" || raw.length > MAX_WORKSPACE_SET_RESULT) {
        return null;
    }
    var result;
    try {
        result = JSON.parse(raw);
    } catch (e) {
        return null;
    }
    if (!result || typeof result.acknowledged !== "boolean"
            || (result.missingScreen !== null && typeof result.missingScreen !== "boolean")
            || !Number.isInteger(result.reused) || result.reused < 0
            || !Number.isInteger(result.requested) || result.requested < 0
            || !Array.isArray(result.failed) || code !== (result.failed.length ? 1 : 0)) {
        return null;
    }
    var total = result.reused + result.requested + result.failed.length;
    if (total < 1 || total > 12 || (!result.acknowledged && (result.reused || result.missingScreen !== null))) {
        return null;
    }
    for (var i = 0; i < result.failed.length; ++i) {
        var id = result.failed[i];
        if (typeof id !== "string" || !DESKTOP_ID_RE.test(id) || id.charAt(0) === "." || id.indexOf("..") >= 0) {
            return null;
        }
    }
    return result;
}

// `plasma-fusion-workspace-set review <id> --json`: read-only, launches and moves nothing.
function workspaceReviewCommand(rawId) {
    if (typeof rawId !== "string" || !WORKSPACE_SET_ID_RE.test(rawId)) {
        return "";
    }
    return workspaceHelperCommand("review", [rawId, "--json"]);
}

// The helper found in HELPER_DIRS, run with `subcommand` and `args` as positional arguments.
// Every argument is validated by the caller to [A-Za-z0-9._=-] and goes in single quotes.
function workspaceHelperCommand(subcommand, args) {
    var quoted = [];
    for (var i = 0; i < args.length; ++i) {
        if (!/^[A-Za-z0-9._=-]+$/.test(args[i])) {
            return "";
        }
        quoted.push("'" + args[i] + "'");
    }
    return "sh -c 'for d in " + HELPER_DIRS_SH + "; do "
        + "h=\"$d/" + WORKSPACE_SET_HELPER + "\"; [ -x \"$h\" ] || continue; "
        + "exec \"$h\" " + subcommand + " \"$@\"; done; exit 127' "
        + WORKSPACE_SET_HELPER + " " + quoted.join(" ");
}

function isPlainObject(value) {
    return value !== null && typeof value === "object" && !Array.isArray(value);
}

function hasExactKeys(value, keys) {
    if (!isPlainObject(value)) {
        return false;
    }
    var own = Object.keys(value);
    if (own.length !== keys.length) {
        return false;
    }
    for (var i = 0; i < keys.length; ++i) {
        if (!Object.prototype.hasOwnProperty.call(value, keys[i])) {
            return false;
        }
    }
    return true;
}

function isIntBetween(value, lo, hi) {
    return typeof value === "number" && Number.isInteger(value) && value >= lo && value <= hi;
}

function isDisplayName(value) {
    // A fresh RegExp: the shared one is global, and test() would keep its lastIndex.
    return typeof value === "string" && value.length <= 64
        && !/[\u0000-\u001f\u007f-\u009f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/.test(value);
}

function cleanReviewCandidate(raw, status, seen) {
    if (!hasExactKeys(raw, ["handle", "display", "desktop", "x", "y", "width", "height", "state"])
            || WORKSPACE_REVIEW_STATES.indexOf(raw.state) < 0 || !isDisplayName(raw.display)
            || (raw.desktop !== null && !isIntBetween(raw.desktop, 1, MAX_WORKSPACE_DESKTOP))
            || !isIntBetween(raw.x, 0, 100) || !isIntBetween(raw.y, 0, 100)
            || !isIntBetween(raw.width, 0, 100) || !isIntBetween(raw.height, 0, 100)) {
        return null;
    }
    if (raw.handle !== null) {
        // KWin gives handles only to movable or tiled windows of a slot shown elsewhere.
        if (typeof raw.handle !== "string" || !WORKSPACE_REVIEW_HANDLE_RE.test(raw.handle) || seen[raw.handle]
                || status !== "elsewhere" || (raw.state !== "movable" && raw.state !== "tiled")) {
            return null;
        }
        seen[raw.handle] = true;
    }
    return {
        handle: raw.handle, display: raw.display, desktop: raw.desktop,
        x: raw.x, y: raw.y, width: raw.width, height: raw.height, state: raw.state,
    };
}

function cleanReviewSlot(raw, index) {
    if (!hasExactKeys(raw, ["index", "app", "status", "target", "candidates", "omitted"]) || raw.index !== index
            || typeof raw.app !== "string" || !DESKTOP_ID_RE.test(raw.app) || raw.app.charAt(0) === "."
            || raw.app.indexOf("..") >= 0 || WORKSPACE_REVIEW_STATUSES.indexOf(raw.status) < 0
            || !isIntBetween(raw.omitted, 0, 10000)) {
        return null;
    }
    var t = raw.target;
    if (!hasExactKeys(t, ["display", "desktop", "displayAvailable", "desktopAvailable", "tiling"])
            || !isDisplayName(t.display) || !isIntBetween(t.desktop, 1, MAX_WORKSPACE_DESKTOP)
            || typeof t.displayAvailable !== "boolean" || typeof t.desktopAvailable !== "boolean"
            || typeof t.tiling !== "boolean"
            || (raw.status === "unavailable") === (t.displayAvailable && t.desktopAvailable)) {
        return null;
    }
    if (!Array.isArray(raw.candidates) || raw.candidates.length > MAX_WORKSPACE_REVIEW_CANDIDATES
            || (raw.status === "placed" && raw.candidates.length > 0)) {
        return null;
    }
    var seen = Object.create(null);
    var candidates = [];
    for (var i = 0; i < raw.candidates.length; ++i) {
        var c = cleanReviewCandidate(raw.candidates[i], raw.status, seen);
        if (!c) {
            return null;
        }
        candidates.push(c);
    }
    return {
        index: index, app: raw.app, status: raw.status,
        target: {
            display: t.display, desktop: t.desktop, displayAvailable: t.displayAvailable,
            desktopAvailable: t.desktopAvailable, tiling: t.tiling,
        },
        candidates: candidates, omitted: raw.omitted,
    };
}

// The helper's review, field by field, or null for anything else: no title, window or activity ID
// can pass. `{ available: false, reason }` when KWin could not answer (exit 1 with the helper's
// reason), or with no output: no-helper (127, none in HELPER_DIRS), no-set (1, the set was not
// found or could not be read) or refused (2, a request the installed helper does not take).
function parseWorkspaceReview(code, raw) {
    if (typeof raw !== "string" || raw.length > MAX_WORKSPACE_REVIEW_RESULT) {
        return null;
    }
    if (raw.trim() === "") {
        return code === 127 ? { available: false, reason: "no-helper" }
            : code === 1 ? { available: false, reason: "no-set" }
            : code === 2 ? { available: false, reason: "refused" } : null;
    }
    var r;
    try {
        r = JSON.parse(raw);
    } catch (e) {
        return null;
    }
    if (isPlainObject(r) && r.available === false) {
        return code === 1 && hasExactKeys(r, ["available", "reason"]) && WORKSPACE_REVIEW_UNAVAILABLE.indexOf(r.reason) >= 0
            ? { available: false, reason: r.reason } : null;
    }
    if (code !== 0 || !hasExactKeys(r, ["available", "set", "token", "expiresAtMs", "slots"]) || r.available !== true
            || typeof r.set !== "string" || !WORKSPACE_SET_ID_RE.test(r.set)
            || typeof r.token !== "string" || !WORKSPACE_REVIEW_TOKEN_RE.test(r.token)
            || !isIntBetween(r.expiresAtMs, 1, Number.MAX_SAFE_INTEGER)
            || !Array.isArray(r.slots) || r.slots.length < 1 || r.slots.length > MAX_WORKSPACE_SLOTS) {
        return null;
    }
    var slots = [];
    for (var i = 0; i < r.slots.length; ++i) {
        var slot = cleanReviewSlot(r.slots[i], i);
        if (!slot) {
            return null;
        }
        slots.push(slot);
    }
    return { available: true, set: r.set, token: r.token, expiresAtMs: r.expiresAtMs, slots: slots };
}

function workspaceReviewExpired(review, nowMs) {
    return !review || !review.available || nowMs >= review.expiresAtMs - WORKSPACE_REVIEW_MARGIN_MS;
}

function chosenFor(selection, slotIndex) {
    var list = toSequence(selection, MAX_WORKSPACE_SLOTS * 2) || [];
    for (var i = 0; i < list.length; ++i) {
        if (list[i] && list[i].index === slotIndex) {
            return list[i];
        }
    }
    return null;
}

function reviewSlot(review, slotIndex) {
    return review && review.available && Number.isInteger(slotIndex) && slotIndex >= 0 && slotIndex < review.slots.length
        ? review.slots[slotIndex] : null;
}

// Why a slot as a whole takes no choice, or "".
function slotRefusal(slot) {
    if (slot.status === "unavailable") {
        return slot.target.displayAvailable ? "desktop-missing" : "display-missing";
    }
    return slot.status === "placed" || slot.status === "waiting" ? slot.status : "";
}

// Starting the saved app of a slot: only one the review shows missing.
function workspaceLaunchChoice(review, selection, slotIndex) {
    var slot = reviewSlot(review, slotIndex);
    if (!slot) {
        return { available: false, reason: "unknown", chosen: false };
    }
    var refusal = slotRefusal(slot) || (slot.status === "missing" ? "" : "not-missing");
    var mine = chosenFor(selection, slotIndex);
    return { available: refusal === "", reason: refusal, chosen: refusal === "" && mine !== null && mine.handle === "" };
}

// Moving a listed window into its slot. Every refusal KWin would give is shown before the
// choice, and tiling never yields: no tiled window, and nothing into a slot that tiles.
function workspaceMoveChoice(review, selection, slotIndex, candidateIndex) {
    var slot = reviewSlot(review, slotIndex);
    var cand = slot && Number.isInteger(candidateIndex) && candidateIndex >= 0 && candidateIndex < slot.candidates.length
        ? slot.candidates[candidateIndex] : null;
    if (!cand) {
        return { available: false, reason: "unknown", chosen: false };
    }
    var refusal = slotRefusal(slot);
    if (!refusal && slot.target.tiling) {
        refusal = "target-tiled";
    } else if (!refusal && cand.state !== "movable") {
        refusal = cand.state;
    } else if (!refusal && (slot.status !== "elsewhere" || cand.handle === null)) {
        refusal = "not-offered";
    }
    var mine = chosenFor(selection, slotIndex);
    if (!refusal) {
        var list = toSequence(selection, MAX_WORKSPACE_SLOTS * 2) || [];
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && list[i].index !== slotIndex && list[i].handle === cand.handle) {
                refusal = "chosen-elsewhere";
            }
        }
    }
    return { available: refusal === "", reason: refusal, chosen: refusal === "" && mine !== null && mine.handle === cand.handle };
}

// The selection after choosing (or unchoosing) one item: candidateIndex -1 is the slot's launch.
// One choice per slot; a choice that is not available leaves the selection as it was.
function toggleWorkspaceChoice(review, selection, slotIndex, candidateIndex) {
    var list = (toSequence(selection, MAX_WORKSPACE_SLOTS * 2) || []).slice();
    var choice = candidateIndex === -1 ? workspaceLaunchChoice(review, list, slotIndex)
        : workspaceMoveChoice(review, list, slotIndex, candidateIndex);
    if (!choice.available) {
        return list;
    }
    var others = list.filter(function (c) { return c && c.index !== slotIndex; });
    if (!choice.chosen) {
        var handle = candidateIndex === -1 ? "" : review.slots[slotIndex].candidates[candidateIndex].handle;
        others.push({ index: slotIndex, handle: handle });
    }
    others.sort(function (a, b) { return a.index - b.index; });
    return others;
}

// The choices in the helper's order (moves, then launches, each by slot), or null when one of
// them is no longer a valid choice of this review.
function checkedWorkspaceChoices(review, selection) {
    var list = toSequence(selection, MAX_WORKSPACE_SLOTS * 2);
    if (!review || !review.available || !list || list.length === 0) {
        return null;
    }
    var moves = [];
    var launches = [];
    var slots = Object.create(null);
    var handles = Object.create(null);
    for (var i = 0; i < list.length; ++i) {
        var c = list[i];
        var slot = c ? reviewSlot(review, c.index) : null;
        if (!slot || slots[c.index] || typeof c.handle !== "string") {
            return null;
        }
        slots[c.index] = true;
        if (c.handle === "") {
            if (!workspaceLaunchChoice(review, [], c.index).available) {
                return null;
            }
            launches.push(c.index);
            continue;
        }
        var at = -1;
        for (var k = 0; k < slot.candidates.length; ++k) {
            if (slot.candidates[k].handle === c.handle) {
                at = k;
            }
        }
        if (at < 0 || handles[c.handle] || !workspaceMoveChoice(review, [], c.index, at).available) {
            return null;
        }
        handles[c.handle] = true;
        moves.push({ index: c.index, handle: c.handle });
    }
    moves.sort(function (a, b) { return a.index - b.index; });
    launches.sort(function (a, b) { return a - b; });
    return { moves: moves, launches: launches };
}

// What a confirmation was given for: this review and everything chosen in it. Any other selection
// or review has another key, so the confirmation no longer counts. "" when no move is chosen.
function workspaceConsentKey(review, selection) {
    var checked = checkedWorkspaceChoices(review, selection);
    if (!checked || checked.moves.length === 0) {
        return "";
    }
    return review.token + ":" + checked.moves.map(function (m) { return m.index + "=" + m.handle; }).join(",")
        + ":" + checked.launches.join(",");
}

// `retry <id> --token T [--move N=H ...] [--confirm-moves] [--launch N ...] --json`, with N the
// slot counted from 1 as the CLI counts it (the JSON counts from 0). "" unless every choice is
// still valid in an unexpired review and moves are confirmed.
function workspaceRetryCommand(review, selection, confirmed, nowMs) {
    var checked = checkedWorkspaceChoices(review, selection);
    if (!checked || workspaceReviewExpired(review, nowMs) || (checked.moves.length > 0 && confirmed !== true)) {
        return "";
    }
    var args = [review.set, "--token", review.token];
    for (var i = 0; i < checked.moves.length; ++i) {
        args.push("--move", (checked.moves[i].index + 1) + "=" + checked.moves[i].handle);
    }
    if (checked.moves.length > 0) {
        args.push("--confirm-moves");
    }
    for (var j = 0; j < checked.launches.length; ++j) {
        args.push("--launch", String(checked.launches[j] + 1));
    }
    args.push("--json");
    return workspaceHelperCommand("retry", args);
}

// The helper's answer to a retry of `selection` from `review`, checked against what was asked:
// { available: true, complete, results } on exit 0 (all moved or requested) or 1 (some not);
// { available: false, reason: "lost" } when KWin did not answer, so moves may stand;
// { available: false, reason: "not-sent" } when the helper refused before asking KWin (exit 2)
// or was not found (127); { available: false, reason: "mismatch" } for a well-formed answer
// that names other apps than were chosen, so what was done is not confirmed; null for anything
// unreadable, which the caller treats as lost.
function parseWorkspaceRetry(code, raw, review, selection) {
    var checked = checkedWorkspaceChoices(review, selection);
    if (!checked || typeof raw !== "string" || raw.length > MAX_WORKSPACE_REVIEW_RESULT) {
        return null;
    }
    if ((code === 2 || code === 127) && raw.trim().length === 0) {
        return { available: false, reason: "not-sent" };
    }
    var r;
    try {
        r = JSON.parse(raw);
    } catch (e) {
        return null;
    }
    if (isPlainObject(r) && r.available === false) {
        return code === 1 && hasExactKeys(r, ["available", "reason"]) && WORKSPACE_REVIEW_UNAVAILABLE.indexOf(r.reason) >= 0
            ? { available: false, reason: "lost" } : null;
    }
    var asked = checked.moves.map(function (m) { return { index: m.index, action: "move" }; })
        .concat(checked.launches.map(function (index) { return { index: index, action: "launch" }; }));
    if (!hasExactKeys(r, ["available", "set", "results"]) || r.available !== true || r.set !== review.set
            || !Array.isArray(r.results) || r.results.length !== asked.length) {
        return null;
    }
    var results = [];
    var complete = true;
    var sameApps = true;
    for (var i = 0; i < asked.length; ++i) {
        var x = r.results[i];
        if (!hasExactKeys(x, ["index", "app", "action", "outcome", "reason"]) || x.index !== asked[i].index
                || x.action !== asked[i].action || typeof x.app !== "string"
                || WORKSPACE_RETRY_OUTCOMES[x.action].indexOf(x.outcome) < 0) {
            return null;
        }
        if (x.outcome === "declined" ? WORKSPACE_RETRY_REASONS[x.action].indexOf(x.reason) < 0 : x.reason !== null) {
            return null;
        }
        sameApps = sameApps && x.app === review.slots[x.index].app;
        complete = complete && (x.outcome === "moved" || x.outcome === "requested");
        results.push({ index: x.index, app: x.app, action: x.action, outcome: x.outcome, reason: x.reason });
    }
    if (code !== (complete ? 0 : 1)) {
        return null;
    }
    // An answer about other apps (the set was saved again before the retry) is not taken for the
    // chosen ones, but it is an answer: what was done is not confirmed.
    return sameApps ? { available: true, complete: complete, results: results } : { available: false, reason: "mismatch" };
}

function cleanWorkspaceSetsSequence(seq) {
    if (!seq) {
        return [];
    }
    var out = [];
    var seen = Object.create(null);
    var limit = Math.min(seq.length, MAX_WORKSPACE_SETS * 4);
    for (var i = 0; i < limit && out.length < MAX_WORKSPACE_SETS; ++i) {
        var item = seq[i];
        if (!item || typeof item !== "object" || Array.isArray(item)) {
            continue;
        }
        var id = typeof item.id === "string" ? item.id.trim() : "";
        if (!WORKSPACE_SET_ID_RE.test(id) || seen[id]) {
            continue;
        }
        var name = typeof item.name === "string" ? item.name.replace(CONTROL_AND_BIDI_RE, "").trim() : "";
        if (name.length === 0) {
            continue;
        }
        if (name.length > MAX_LABEL_LENGTH) {
            name = name.slice(0, MAX_LABEL_LENGTH).trim();
        }
        var appCount = 0;
        if (Array.isArray(item.apps)) {
            appCount = item.apps.length;
        } else if (typeof item.appCount === "number" && isFinite(item.appCount) && item.appCount >= 0) {
            appCount = Math.floor(item.appCount);
        }
        seen[id] = true;
        out.push({ id: id, name: name, appCount: appCount });
    }
    return out;
}

// Parses workspace sets from `plasma-fusion-workspace-set list --json` output (either
// `{ version: 1, sets: [...] }` or a raw array / QVariantList).
function parseWorkspaceSets(raw) {
    if (typeof raw === "string") {
        if (raw.trim().length === 0) {
            return [];
        }
        var parsed;
        try {
            parsed = JSON.parse(raw);
        } catch (e) {
            return [];
        }
        if (Array.isArray(parsed)) {
            return cleanWorkspaceSetsSequence(parsed);
        }
        if (parsed && typeof parsed === "object" && Array.isArray(parsed.sets)) {
            return cleanWorkspaceSetsSequence(parsed.sets);
        }
        return [];
    }
    var seq = toSequence(raw, MAX_WORKSPACE_SETS * 4);
    return cleanWorkspaceSetsSequence(seq);
}

// The Review and Retry row of a saved set. `localizedActions["workspace-review"]` holds the
// translated title, with %1 for the set's name, and description (BuiltinActionText.qml).
function workspaceReviewItem(ws, localizedActions) {
    var loc = localizedActions && typeof localizedActions === "object" ? localizedActions["workspace-review"] : null;
    var title = loc && typeof loc.title === "string" && loc.title.indexOf("%1") >= 0 ? loc.title : "Review and Retry: %1";
    var description = loc && typeof loc.description === "string" && loc.description.length > 0 ? loc.description
        : "See where each app is first; nothing changes until you choose";
    return {
        id: "ws-review:" + ws.id,
        quickKey: "",
        // A function, so that "$&" in a name stays literal.
        title: title.replace("%1", function () { return ws.name; }),
        description: description,
        icon: "view-preview",
        target: "workspace-review:" + ws.id,
        dispatch: { kind: "workspace-review", value: ws.id },
        isQuickKey: false,
        pinnedTop: false,
    };
}

function scoreWorkspaceSet(ws, qFold, words) {
    var nameFold = fold(ws.name);
    var idFold = fold(ws.id);
    var titleFold = "open workspace set: " + nameFold;
    var kwFolds = ["workspace", "set", "layout", "open"];
    var haystack = titleFold + " " + nameFold + " " + idFold + " " + kwFolds.join(" ");
    for (var i = 0; i < words.length; ++i) {
        if (haystack.indexOf(words[i]) === -1) {
            return 0;
        }
    }
    if (nameFold === qFold || idFold === qFold || titleFold === qFold) {
        return 400;
    }
    if (nameFold.indexOf(qFold) === 0 || idFold.indexOf(qFold) === 0 || titleFold.indexOf(qFold) === 0) {
        return 300;
    }
    if (nameFold.indexOf(qFold) >= 0 || idFold.indexOf(qFold) >= 0) {
        return 220;
    }
    for (var j = 0; j < kwFolds.length; ++j) {
        if (kwFolds[j] === qFold) {
            return 200;
        }
    }
    var tokens = nameFold.split(/[\s&-]+/).concat(idFold.split(/[._-]+/)).concat(kwFolds);
    var allPrefix = true;
    for (var w = 0; w < words.length; ++w) {
        var foundPrefix = false;
        for (var t = 0; t < tokens.length; ++t) {
            if (tokens[t].indexOf(words[w]) === 0) {
                foundPrefix = true;
                break;
            }
        }
        if (!foundPrefix) {
            allPrefix = false;
            break;
        }
    }
    return allPrefix ? 150 : 100;
}

// Matches user Quick Keys (exact trimmed lowercase, >= 1 char), built-in OS Quick Actions, and
// saved Named Workspace Sets (multi-word case- & accent-insensitive, >= 2 chars), only in "all"
// and "actions" scopes. Caps returned results at MAX_COMMAND_RESULTS (6), with exact Quick Key
// pinned first. Optional `localizedActions` maps action id -> { title, description } from QML
// i18nc(); optional `workspaceSets` supplies saved workspace sets (Array, QVariantList, or JSON).
function matchCommands(query, scope, quickKeys, localizedActions, workspaceSets) {
    var normScope;
    if (scope === undefined || scope === null) {
        normScope = "all";
    } else if (typeof scope === "string") {
        normScope = scope.trim().toLowerCase();
        if (normScope.length === 0) {
            normScope = "all";
        }
    } else {
        return [];
    }
    if (normScope !== "all" && normScope !== "actions") {
        return [];
    }
    var rawQuery = typeof query === "string" ? query.trim() : "";
    if (rawQuery.length === 0) {
        return [];
    }

    var results = [];
    var pinnedActionId = "";
    var pinnedWorkspaceSetId = "";
    var qkMatch = matchQuickKey(rawQuery, quickKeys, localizedActions);
    if (qkMatch) {
        results.push(qkMatch);
        if (qkMatch.target.indexOf("action:") === 0) {
            pinnedActionId = qkMatch.target.slice(7);
        } else if (qkMatch.target.indexOf("workspace-set:") === 0) {
            pinnedWorkspaceSetId = qkMatch.target.slice(14);
        }
    }

    if (rawQuery.length < 2) {
        return results;
    }

    var qFold = fold(rawQuery);
    var words = qFold.split(/\s+/).filter(function (w) { return w.length > 0; });
    if (words.length === 0) {
        return results;
    }

    var scored = [];
    for (var i = 0; i < BUILTIN_ACTIONS.length; ++i) {
        var action = BUILTIN_ACTIONS[i];
        if (pinnedActionId.length > 0 && action.id === pinnedActionId) {
            continue;
        }
        var loc = resolveLocalizedAction(action, localizedActions);
        var score = scoreBuiltinAction(action, qFold, words, loc);
        if (score > 0) {
            scored.push({
                score: score,
                order: i,
                item: {
                    id: action.id,
                    quickKey: "",
                    title: loc.title,
                    description: loc.description,
                    icon: action.icon,
                    target: "action:" + action.id,
                    dispatch: { kind: action.dispatch.kind, value: action.dispatch.value },
                    isQuickKey: false,
                    pinnedTop: false,
                },
            });
        }
    }

    var wsList = workspaceSets !== undefined && workspaceSets !== null ? parseWorkspaceSets(workspaceSets) : [];
    for (var wi = 0; wi < wsList.length; ++wi) {
        var ws = wsList[wi];
        if (pinnedWorkspaceSetId.length > 0 && ws.id === pinnedWorkspaceSetId) {
            continue;
        }
        var wsScore = scoreWorkspaceSet(ws, qFold, words);
        if (wsScore > 0) {
            var countDesc = ws.appCount > 0
                ? (ws.appCount + (ws.appCount === 1 ? " app" : " apps") + " · " + ws.id)
                : ("Workspace set · " + ws.id);
            scored.push({
                score: wsScore,
                order: BUILTIN_ACTIONS.length + wi,
                item: {
                    id: "ws:" + ws.id,
                    quickKey: "",
                    title: "Open Workspace Set: " + ws.name,
                    description: countDesc,
                    icon: "preferences-desktop-virtualdesktops",
                    target: "workspace-set:" + ws.id,
                    dispatch: { kind: "workspace-set", value: ws.id },
                    isQuickKey: false,
                    pinnedTop: false,
                },
            });
        }
    }

    scored.sort(function (a, b) {
        return (b.score - a.score) || (a.order - b.order);
    });

    for (var s = 0; s < scored.length && results.length < MAX_COMMAND_RESULTS; ++s) {
        results.push(scored[s].item);
    }
    return results;
}

// The command rows the results view shows: `rows` (matchCommands' primary rows, already capped,
// kept as they are and in order), each row that opens a saved set (an Open row or a Quick Key)
// followed by that set's own Review and Retry row. They come after the cap, so a review row
// never takes a primary row's place. One per set; none for a set that is not saved.
function withWorkspaceReviews(rows, workspaceSets, localizedActions) {
    var list = toSequence(rows) || [];
    var sets = workspaceSets !== undefined && workspaceSets !== null ? parseWorkspaceSets(workspaceSets) : [];
    var byId = Object.create(null);
    for (var i = 0; i < sets.length; ++i) {
        byId[sets[i].id] = sets[i];
    }
    var reviewed = Object.create(null);
    for (var r = 0; r < list.length; ++r) {
        var shown = list[r] && list[r].dispatch;
        if (shown && shown.kind === "workspace-review" && typeof shown.value === "string") {
            reviewed[shown.value] = true;
        }
    }
    var out = [];
    for (var j = 0; j < list.length; ++j) {
        out.push(list[j]);
        var d = list[j] && list[j].dispatch;
        if (d && d.kind === "workspace-set" && typeof d.value === "string" && byId[d.value] && !reviewed[d.value]) {
            reviewed[d.value] = true;
            out.push(workspaceReviewItem(byId[d.value], localizedActions));
        }
    }
    return out;
}
