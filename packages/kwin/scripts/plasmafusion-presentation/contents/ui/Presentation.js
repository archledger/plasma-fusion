// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
.pragma library

// Pure matching and ownership-tracking logic for the Presentation Privacy Curtain KWin script.
// Tested offline by packages/kwin/tests/presentation.test.js (node); main.qml owns KWin objects
// and signal lifetimes.

var DEFAULT_EXCLUDED_APPS = "keepassxc,1password,bitwarden,thunderbird,signal,element,polychromatic,org.gnome.seahorse.Application";

// A KWin Window reference whose underlying C++ object has been destroyed reads `deleted` as
// undefined, so `!w.deleted` is dangerously true for dead windows. Require strict boolean false.
function alive(w) {
    return !!w && w.deleted === false;
}

// Normalize a desktopFileName or resourceClass the same way Placement.appId does: strip directory
// path and trailing ".desktop", trim whitespace, and lowercase.
function normalizeId(raw) {
    let text = raw === undefined || raw === null ? "" : String(raw).trim();
    if (text === "") {
        return "";
    }
    const slash = text.lastIndexOf("/");
    if (slash >= 0) {
        text = text.slice(slash + 1);
    }
    text = text.replace(/\.desktop$/i, "").trim();
    return text.toLowerCase();
}

// Normalized candidate identities for a window: desktopFileName first, then resourceClass when
// distinct. Empty strings are omitted.
function identities(resourceClass, desktopFileName) {
    const out = [];
    const desktopId = normalizeId(desktopFileName);
    const classId = normalizeId(resourceClass);
    if (desktopId !== "") {
        out.push(desktopId);
    }
    if (classId !== "" && classId !== desktopId) {
        out.push(classId);
    }
    return out;
}

// Parse a comma-separated app exclusion list into lowercase, trimmed, deduplicated entries.
function parseExcludedList(raw) {
    if (Array.isArray(raw)) {
        const seenArr = Object.create(null);
        const resArr = [];
        for (let i = 0; i < raw.length; ++i) {
            const entry = normalizeId(raw[i]);
            if (entry !== "" && !seenArr[entry]) {
                seenArr[entry] = true;
                resArr.push(entry);
            }
        }
        return resArr;
    }
    const entries = String(raw === undefined || raw === null ? "" : raw).split(",");
    const seen = Object.create(null);
    const out = [];
    for (let i = 0; i < entries.length; ++i) {
        const entry = normalizeId(entries[i]);
        if (entry !== "" && !seen[entry]) {
            seen[entry] = true;
            out.push(entry);
        }
    }
    return out;
}

// Case-insensitive exact or last dot-segment match, mirroring Placement.ignored.
function matchesExcluded(ids, excludedList) {
    const names = Array.isArray(ids) ? ids : (normalizeId(ids) !== "" ? [normalizeId(ids)] : []);
    if (names.length === 0) {
        return false;
    }
    const entries = parseExcludedList(excludedList);
    if (entries.length === 0) {
        return false;
    }
    for (let i = 0; i < entries.length; ++i) {
        const entry = entries[i];
        for (let j = 0; j < names.length; ++j) {
            const name = normalizeId(names[j]);
            if (name !== "" && (name === entry || name.endsWith("." + entry))) {
                return true;
            }
        }
    }
    return false;
}

// Plan a single newly added (or identity-updated) window. Only excludes windows whose
// `excludeFromCapture` is strictly boolean `false`, preserving manual user exclusions.
function planWindowAdded(windowView, owned, active, excludedList) {
    if (!active || !windowView || windowView.alive !== true) {
        return { exclude: false };
    }
    const id = String(windowView.id || "");
    if (id === "" || (owned && owned[id] === true)) {
        return { exclude: false };
    }
    if (windowView.excludeFromCapture !== false) {
        return { exclude: false };
    }
    const ids = identities(windowView.resourceClass, windowView.desktopFileName);
    return { exclude: matchesExcluded(ids, excludedList) };
}

// Reconcile a single window after an identity change (desktopFileNameChanged / windowClassChanged).
// Restores script-owned exclusions when a window changes to an unmatched identity while preserving
// manual exclusions untouched.
function planWindowReconcile(windowView, owned, active, excludedList) {
    if (!windowView || windowView.alive !== true) {
        return { exclude: false, restore: false, own: false };
    }
    const id = String(windowView.id || "");
    if (id === "") {
        return { exclude: false, restore: false, own: false };
    }
    const wasOwned = Boolean(owned && owned[id] === true);
    if (!active) {
        return { exclude: false, restore: wasOwned, own: false };
    }
    const matched = matchesExcluded(identities(windowView.resourceClass, windowView.desktopFileName), excludedList);
    if (matched) {
        if (wasOwned) {
            return { exclude: windowView.excludeFromCapture === false, restore: false, own: true };
        }
        if (windowView.excludeFromCapture === false) {
            return { exclude: true, restore: false, own: true };
        }
        return { exclude: false, restore: false, own: false };
    }
    return { exclude: false, restore: wasOwned, own: false };
}

// Plan a full reconciliation pass across all windows.
// Returns { exclude: [id...], restore: [id...], nextOwned: { id: true } }.
// Never touches windows that were already manually excluded (`excludeFromCapture === true` and not
// present in `owned`).
function planSync(windows, owned, active, excludedList) {
    const prevOwned = owned || {};
    const exclude = [];
    const restore = [];
    const nextOwned = {};
    const entries = active ? parseExcludedList(excludedList) : [];
    const list = Array.isArray(windows) ? windows : [];

    for (let i = 0; i < list.length; ++i) {
        const w = list[i];
        if (!w || w.alive !== true) {
            continue;
        }
        const id = String(w.id || "");
        if (id === "") {
            continue;
        }
        const wasOwned = prevOwned[id] === true;
        if (!active) {
            if (wasOwned) {
                restore.push(id);
            }
            continue;
        }
        const matched = matchesExcluded(identities(w.resourceClass, w.desktopFileName), entries);
        if (matched) {
            if (wasOwned) {
                nextOwned[id] = true;
                if (w.excludeFromCapture === false) {
                    exclude.push(id);
                }
            } else if (w.excludeFromCapture === false) {
                exclude.push(id);
                nextOwned[id] = true;
            }
        } else if (wasOwned) {
            restore.push(id);
        }
    }

    return {
        exclude: exclude,
        restore: restore,
        nextOwned: nextOwned,
    };
}
