.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Local clipboard snippets logic (quick settings, ClipboardPage.qml): bounded JSON parsing and
    serialization, tag normalization, create/update/remove operations, case- and accent-insensitive
    multi-word search, and deterministic offline date/time token expansion. Tests:
    tests/snippets.test.js (not installed).
*/

var MAX_ITEMS = 200;
var MAX_TITLE = 120;
var MAX_TAGS = 12;
var MAX_TAG_LENGTH = 32;
var MAX_BODY = 16384;
var FALLBACK_TITLE_LENGTH = 48;

// Lower case without accents, matching clipboard.js's fold() semantics.
function fold(text) {
    var s = String(text === undefined || text === null ? "" : text).toLowerCase();
    if (typeof s.normalize === "function") {
        s = s.normalize("NFD").replace(/[\u0300-\u036f]/g, "");
    }
    return s;
}

// Deterministic 32-bit FNV-1a hex digest for stable auto-generated ids when stored JSON omits id.
function stableHash(text) {
    var h = 2166136261;
    for (var i = 0; i < text.length; ++i) {
        h ^= text.charCodeAt(i);
        h = (h + ((h << 1) + (h << 4) + (h << 7) + (h << 8) + (h << 24))) >>> 0;
    }
    var hex = h.toString(16);
    while (hex.length < 8) {
        hex = "0" + hex;
    }
    return hex;
}

// First non-empty line of body folded to one line and bounded to FALLBACK_TITLE_LENGTH chars.
function fallbackTitle(body) {
    var lines = String(body === undefined || body === null ? "" : body).split(/\r?\n/);
    var flat = "";
    for (var i = 0; i < lines.length; ++i) {
        flat = lines[i].replace(/\s+/g, " ").trim();
        if (flat.length > 0) {
            break;
        }
    }
    if (flat.length > FALLBACK_TITLE_LENGTH) {
        flat = flat.slice(0, FALLBACK_TITLE_LENGTH - 1).replace(/\s+$/, "") + "…";
    }
    return flat;
}

// Converts a JS Array or a Qt QVariantList-like sequence ({ 0: ..., length: N }) into a plain JS
// Array, returning null for non-sequences. Qt 6 QML passes list properties through QVariantList,
// for which Array.isArray() is false.
function toSequence(value) {
    if (Array.isArray(value)) {
        return value;
    }
    if (value && typeof value === "object" && typeof value.length === "number") {
        return Array.prototype.slice.call(value);
    }
    return null;
}

function normalizeTags(rawTags) {
    var source = toSequence(rawTags);
    if (!source) {
        if (typeof rawTags === "string") {
            source = rawTags.split(",");
        } else {
            return [];
        }
    }
    var seen = {};
    var out = [];
    for (var i = 0; i < source.length && out.length < MAX_TAGS; ++i) {
        if (typeof source[i] !== "string") {
            continue;
        }
        var tag = source[i].replace(/\s+/g, " ").trim();
        if (tag.length === 0) {
            continue;
        }
        if (tag.length > MAX_TAG_LENGTH) {
            tag = tag.slice(0, MAX_TAG_LENGTH).trim();
        }
        if (tag.length === 0) {
            continue;
        }
        var key = tag.toLowerCase();
        if (seen[key]) {
            continue;
        }
        seen[key] = true;
        out.push(tag);
    }
    return out;
}

function parseTags(text) {
    var seq = toSequence(text);
    if (seq) {
        return normalizeTags(seq);
    }
    if (typeof text !== "string") {
        return [];
    }
    return normalizeTags(text);
}

function tagsText(tags) {
    return normalizeTags(tags).join(", ");
}

function uniqueId(base, used) {
    var candidate = base;
    var suffix = 2;
    while (used[candidate]) {
        candidate = base + "-" + suffix;
        suffix += 1;
    }
    used[candidate] = true;
    return candidate;
}

function normalizeTitle(rawTitle, body) {
    var title = typeof rawTitle === "string" ? rawTitle.replace(/\s+/g, " ").trim() : "";
    if (title.length > MAX_TITLE) {
        title = title.slice(0, MAX_TITLE).trim();
    }
    return title.length > 0 ? title : fallbackTitle(body);
}

// Parses a JSON array of { id, title, tags, body }. Corrupt, non-array or invalid entries are
// dropped cleanly; limits prevent runaway KConfig payloads.
function parse(raw) {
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
    var out = [];
    var used = {};
    for (var i = 0; i < parsed.length && out.length < MAX_ITEMS; ++i) {
        var entry = parsed[i];
        if (!entry || typeof entry !== "object" || Array.isArray(entry)) {
            continue;
        }
        if (typeof entry.body !== "string") {
            continue;
        }
        var body = entry.body.slice(0, MAX_BODY);
        if (body.trim().length === 0) {
            continue;
        }
        var title = normalizeTitle(entry.title, body);
        var tags = normalizeTags(entry.tags);
        var rawId = typeof entry.id === "string" ? entry.id.trim().slice(0, 64) : "";
        var baseId = rawId.length > 0 ? rawId : "s-" + stableHash(title + "\0" + body);
        var id = uniqueId(baseId, used);
        out.push({ id: id, title: title, tags: tags, body: body });
    }
    return out;
}

function serialize(items) {
    var seq = toSequence(items);
    if (!seq) {
        return "[]";
    }
    var clean = [];
    var used = {};
    for (var i = 0; i < seq.length && clean.length < MAX_ITEMS; ++i) {
        var entry = seq[i];
        if (!entry || typeof entry !== "object" || typeof entry.body !== "string") {
            continue;
        }
        var body = entry.body.slice(0, MAX_BODY);
        if (body.trim().length === 0) {
            continue;
        }
        var title = normalizeTitle(entry.title, body);
        var tags = normalizeTags(entry.tags);
        var rawId = typeof entry.id === "string" ? entry.id.trim().slice(0, 64) : "";
        var baseId = rawId.length > 0 ? rawId : "s-" + stableHash(title + "\0" + body);
        clean.push({ id: uniqueId(baseId, used), title: title, tags: tags, body: body });
    }
    return JSON.stringify(clean);
}

// Creates a new snippet (prepended to the top) when draft.id is empty, or updates the matching id
// in place. Rejects blank bodies without changing the list.
function upsert(items, draft, nowMs) {
    var seq = toSequence(items);
    var list = seq ? seq.slice(0, MAX_ITEMS) : [];
    if (!draft || typeof draft !== "object" || typeof draft.body !== "string") {
        return { items: list, id: "" };
    }
    var body = draft.body.slice(0, MAX_BODY);
    if (body.trim().length === 0) {
        return { items: list, id: "" };
    }
    var title = normalizeTitle(draft.title, body);
    var tags = normalizeTags(draft.tags);
    var draftId = typeof draft.id === "string" ? draft.id.trim().slice(0, 64) : "";

    if (draftId.length > 0) {
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && list[i].id === draftId) {
                var edited = list.slice();
                edited[i] = { id: draftId, title: title, tags: tags, body: body };
                return { items: edited, id: draftId };
            }
        }
        var inserted = [{ id: draftId, title: title, tags: tags, body: body }].concat(list).slice(0, MAX_ITEMS);
        return { items: inserted, id: draftId };
    }

    var used = {};
    for (var j = 0; j < list.length; ++j) {
        if (list[j] && typeof list[j].id === "string") {
            used[list[j].id] = true;
        }
    }
    var stamp = (typeof nowMs === "number" && isFinite(nowMs)) ? Math.floor(nowMs) : Date.now();
    var id = uniqueId("s-" + stamp, used);
    var next = [{ id: id, title: title, tags: tags, body: body }].concat(list).slice(0, MAX_ITEMS);
    return { items: next, id: id };
}

function remove(items, id) {
    var seq = toSequence(items);
    if (!seq) {
        return [];
    }
    if (typeof id !== "string" || id.length === 0) {
        return seq.slice();
    }
    return seq.filter(function (entry) {
        return entry && entry.id !== id;
    });
}

// Case- and accent-insensitive plain-text word match across title, tags and body.
function filter(items, query) {
    var seq = toSequence(items);
    if (!seq) {
        return [];
    }
    var words = fold(query).split(/\s+/).filter(function (w) { return w.length > 0; });
    if (words.length === 0) {
        return seq.slice();
    }
    return seq.filter(function (entry) {
        if (!entry || typeof entry !== "object") {
            return false;
        }
        var joinedTags = normalizeTags(entry.tags).join(" ");
        var haystack = fold((entry.title || "") + " " + joinedTags + " " + (entry.body || ""));
        for (var i = 0; i < words.length; ++i) {
            if (haystack.indexOf(words[i]) === -1) {
                return false;
            }
        }
        return true;
    });
}

function pad2(n) {
    return (n < 10 ? "0" : "") + n;
}

// Pure offline replacement of {{date}}, {{time}} and {{datetime}} in local time; never evaluates
// arbitrary expressions.
function expand(body, date) {
    var text = String(body === undefined || body === null ? "" : body);
    var d = (date instanceof Date && !isNaN(date.getTime())) ? date : new Date();
    var year = String(d.getFullYear());
    while (year.length < 4) {
        year = "0" + year;
    }
    var dateStr = year + "-" + pad2(d.getMonth() + 1) + "-" + pad2(d.getDate());
    var timeStr = pad2(d.getHours()) + ":" + pad2(d.getMinutes());
    var datetimeStr = dateStr + " " + timeStr;
    return text.replace(/\{\{(date|time|datetime)\}\}/g, function (match, token) {
        if (token === "date") {
            return dateStr;
        }
        if (token === "time") {
            return timeStr;
        }
        return datetimeStr;
    });
}
