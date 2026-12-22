/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Pure state machine, CWE-78-safe helper command builders, RFC 2483 URI-list helpers, and
    KWin 6.8.4 SeatInterface DnD survival guards for org.plasmafusion.dragshelf.
    Tested offline by tests/shelf.test.js (node).
*/

.pragma library

var HELPER = "plasma-fusion-dragshelf";
var HELPER_DIRS = [
    "$HOME/.local/libexec/plasma-fusion",
    "/usr/local/libexec/plasma-fusion",
    "/usr/libexec/plasma-fusion",
    "/usr/lib/plasma-fusion",
    "/run/current-system/sw/libexec/plasma-fusion",
];

var DEFAULT_MAX_ITEMS = 32;
var MIN_MAX_ITEMS = 1;
// Matches plasma-fusion-dragshelf MAX_BATCH_ITEMS so staged items never exceed helper limits.
var MAX_BATCH_ITEMS = 64;
var MAX_MAX_ITEMS = MAX_BATCH_ITEMS;
var POCKET_EDGES = ["left", "right", "center"];

var IMAGE_MIMES = {
    "image/png": true,
    "image/jpeg": true,
    "image/jpg": true,
    "image/webp": true,
    "image/gif": true,
    "image/bmp": true,
    "image/svg+xml": true,
    "image/avif": true,
    "image/tiff": true,
    "image/x-icon": true,
    "image/vnd.microsoft.icon": true,
};

// Single-quotes one POSIX shell word (' -> '\'').
function shellQuote(text) {
    return "'" + String(text).replace(/'/g, "'\\''") + "'";
}

function hasNul(text) {
    return String(text).indexOf("\0") >= 0;
}

function toArray(values) {
    if (Array.isArray(values)) {
        return values;
    }
    if (values && typeof values === "object" && typeof values.length === "number") {
        const out = [];
        for (let i = 0; i < values.length; ++i) {
            out.push(values[i]);
        }
        return out;
    }
    return null;
}

function cleanArgs(values) {
    const arr = toArray(values);
    if (!arr) {
        return null;
    }
    const out = [];
    for (let i = 0; i < arr.length; ++i) {
        const s = String(arr[i] === undefined || arr[i] === null ? "" : arr[i]);
        if (s.length === 0 || hasNul(s)) {
            return null;
        }
        out.push(s);
    }
    return out;
}

// Constant sh -c lookup body over the 5 canonical HELPER_DIRS; all dynamic arguments are passed
// as single-quoted positional parameters ("$@") and never interpolated into the shell code body.
function helperCommand(args) {
    const clean = cleanArgs(args || []);
    if (clean === null) {
        return "";
    }
    const quoted = clean.map(shellQuote).join(" ");
    return "sh -c 'for d in \"$HOME/.local/libexec/plasma-fusion\" "
        + "/usr/local/libexec/plasma-fusion "
        + "/usr/libexec/plasma-fusion "
        + "/usr/lib/plasma-fusion "
        + "/run/current-system/sw/libexec/plasma-fusion; do "
        + "if [ -x \"$d/" + HELPER + "\" ]; then exec \"$d/" + HELPER + "\" \"$@\"; fi; done; "
        + "printf \"%s\\n\" \"{\\\"status\\\":\\\"error\\\",\\\"code\\\":\\\"missing_helper\\\"}\"' "
        + HELPER + (quoted.length > 0 ? " " + quoted : "");
}

function inspectCommand(pathsOrUris) {
    const clean = cleanArgs(pathsOrUris);
    if (!clean || clean.length === 0) {
        return "";
    }
    const bounded = clean.length > MAX_BATCH_ITEMS ? clean.slice(0, MAX_BATCH_ITEMS) : clean;
    return helperCommand(["inspect", "--"].concat(bounded));
}

function listActionsCommand(paths) {
    const clean = cleanArgs(paths);
    if (!clean || clean.length === 0) {
        return "";
    }
    return helperCommand(["list-actions", "--"].concat(clean));
}

function runActionCommand(menuFile, actionId, paths) {
    const m = String(menuFile || "");
    const a = String(actionId || "");
    const clean = cleanArgs(paths);
    if (!m || !a || hasNul(m) || hasNul(a) || !clean || clean.length === 0) {
        return "";
    }
    return helperCommand(["run-action", m, a, "--"].concat(clean));
}

function zipCommand(paths) {
    const clean = cleanArgs(paths);
    if (!clean || clean.length === 0) {
        return "";
    }
    return helperCommand(["builtin", "zip", "--"].concat(clean));
}

function sendTargetsCommand() {
    return helperCommand(["send-targets"]);
}

function sendKdeConnectCommand(deviceId, paths) {
    const id = String(deviceId || "");
    const clean = cleanArgs(paths);
    if (!id || hasNul(id) || !clean || clean.length === 0) {
        return "";
    }
    return helperCommand(["send-kdeconnect", id, "--"].concat(clean));
}

function sendLocalSendCommand(paths) {
    const clean = cleanArgs(paths);
    if (!clean || clean.length === 0) {
        return "";
    }
    return helperCommand(["send-localsend", "--"].concat(clean));
}

function parseJsonReply(exitCode, stdout) {
    const raw = String(stdout || "").trim();
    let payload = null;
    if (raw.length > 0) {
        try {
            payload = JSON.parse(raw);
        } catch (_e) {
            payload = null;
        }
    }
    if (payload && typeof payload === "object" && payload.status === "error") {
        return {
            ok: false,
            code: typeof payload.code === "string" && payload.code.length > 0 ? payload.code : "failed",
            message: typeof payload.message === "string" ? payload.message : "",
            payload: null,
        };
    }
    if (exitCode !== 0) {
        return { ok: false, code: "failed", message: "", payload: null };
    }
    if (!payload || typeof payload !== "object") {
        return { ok: false, code: "invalid_json", message: "", payload: null };
    }
    if (payload.status !== "ok") {
        return {
            ok: false,
            code: typeof payload.code === "string" && payload.code.length > 0 ? payload.code : "failed",
            message: typeof payload.message === "string" ? payload.message : "",
            payload: null,
        };
    }
    return { ok: true, code: "", message: "", payload: payload };
}

function isFileUrl(url) {
    if (typeof url !== "string" || hasNul(url) || /[\r\n]/.test(url)) {
        return false;
    }
    if (!/^file:\/\//i.test(url)) {
        return false;
    }
    if (url.indexOf("?") >= 0 || url.indexOf("#") >= 0) {
        return false;
    }
    const rest = url.slice(7);
    const slashIdx = rest.indexOf("/");
    if (slashIdx < 0) {
        return false;
    }
    const host = rest.slice(0, slashIdx).toLowerCase();
    if (host !== "" && host !== "localhost") {
        return false;
    }
    const pathPart = rest.slice(slashIdx);
    if (/%00/i.test(pathPart)) {
        return false;
    }
    return pathPart.startsWith("/");
}

function baseName(filePath) {
    const clean = String(filePath || "").replace(/\/+$/, "");
    const idx = clean.lastIndexOf("/");
    return idx >= 0 ? clean.slice(idx + 1) : clean;
}

function normalizeStagedItem(raw) {
    if (!raw || typeof raw !== "object") {
        return null;
    }
    const itemPath = typeof raw.path === "string" ? raw.path : "";
    const itemUrl = typeof raw.url === "string" ? raw.url : "";
    if (!itemPath || hasNul(itemPath) || !isFileUrl(itemUrl)) {
        return null;
    }
    const isDir = Boolean(raw.isDir);
    const sizeNum = Number(raw.size);
    const size = isFinite(sizeNum) && sizeNum >= 0 ? Math.floor(sizeNum) : 0;
    const name = typeof raw.name === "string" && raw.name.length > 0 ? raw.name : baseName(itemPath);
    const mime = typeof raw.mime === "string" && raw.mime.length > 0
        ? raw.mime
        : (isDir ? "inode/directory" : "application/octet-stream");
    const icon = typeof raw.icon === "string" && raw.icon.length > 0
        ? raw.icon
        : (isDir ? "folder" : "unknown");
    return {
        path: itemPath,
        url: itemUrl,
        name: name,
        mime: mime,
        icon: icon,
        size: size,
        isDir: isDir,
    };
}

function parseInspectResult(exitCode, stdout) {
    const parsed = parseJsonReply(exitCode, stdout);
    if (!parsed.ok) {
        return { ok: false, code: parsed.code, message: parsed.message, items: [], skipped: [] };
    }
    const rawItems = Array.isArray(parsed.payload.items) ? parsed.payload.items : [];
    const items = [];
    for (let i = 0; i < rawItems.length; ++i) {
        const norm = normalizeStagedItem(rawItems[i]);
        if (norm) {
            items.push(norm);
        }
    }
    const skipped = Array.isArray(parsed.payload.skipped) ? parsed.payload.skipped : [];
    return { ok: true, code: "", message: "", items: items, skipped: skipped };
}

function parseActionsResult(exitCode, stdout) {
    const parsed = parseJsonReply(exitCode, stdout);
    if (!parsed.ok) {
        return { ok: false, code: parsed.code, message: parsed.message, actions: [] };
    }
    const rawActions = Array.isArray(parsed.payload.actions) ? parsed.payload.actions : [];
    const seen = {};
    const actions = [];
    for (let i = 0; i < rawActions.length; ++i) {
        const a = rawActions[i];
        if (!a || typeof a !== "object") {
            continue;
        }
        const menuFile = typeof a.menuFile === "string" ? a.menuFile : "";
        const actionId = typeof a.actionId === "string" ? a.actionId : "";
        const name = typeof a.name === "string" ? a.name : "";
        if (!menuFile || !actionId || !name || hasNul(menuFile) || hasNul(actionId)) {
            continue;
        }
        const key = menuFile + "\0" + actionId;
        if (seen[key]) {
            continue;
        }
        seen[key] = true;
        actions.push({
            menuFile: menuFile,
            actionId: actionId,
            name: name,
            icon: typeof a.icon === "string" ? a.icon : "",
            submenu: typeof a.submenu === "string" ? a.submenu : "",
        });
    }
    return { ok: true, code: "", message: "", actions: actions };
}

function parseZipResult(exitCode, stdout) {
    const parsed = parseJsonReply(exitCode, stdout);
    if (!parsed.ok) {
        return { ok: false, code: parsed.code, message: parsed.message, archive: null };
    }
    const a = parsed.payload.archive;
    if (!a || typeof a !== "object") {
        return { ok: false, code: "invalid_json", message: "", archive: null };
    }
    const archivePath = typeof a.path === "string" ? a.path : "";
    const archiveUrl = typeof a.url === "string" ? a.url : "";
    if (!archivePath || hasNul(archivePath) || !isFileUrl(archiveUrl)) {
        return { ok: false, code: "invalid_json", message: "", archive: null };
    }
    const sizeNum = Number(a.size);
    const entriesNum = Number(a.entries);
    return {
        ok: true,
        code: "",
        message: "",
        archive: {
            path: archivePath,
            url: archiveUrl,
            name: typeof a.name === "string" && a.name.length > 0 ? a.name : baseName(archivePath),
            size: isFinite(sizeNum) && sizeNum >= 0 ? Math.floor(sizeNum) : 0,
            entries: isFinite(entriesNum) && entriesNum >= 0 ? Math.floor(entriesNum) : 0,
        },
    };
}

function parseSendTargetsResult(exitCode, stdout) {
    const parsed = parseJsonReply(exitCode, stdout);
    if (!parsed.ok) {
        return {
            ok: false,
            code: parsed.code,
            message: parsed.message,
            kdeConnectRunning: false,
            kdeConnectDevices: [],
            localsendAvailable: false,
        };
    }
    const rawDevices = Array.isArray(parsed.payload.kdeConnectDevices) ? parsed.payload.kdeConnectDevices : [];
    const seen = {};
    const devices = [];
    for (let i = 0; i < rawDevices.length; ++i) {
        const d = rawDevices[i];
        if (!d || typeof d !== "object") {
            continue;
        }
        const id = typeof d.id === "string" ? d.id : "";
        const name = typeof d.name === "string" ? d.name : "";
        if (!id || !name || hasNul(id) || seen[id]) {
            continue;
        }
        seen[id] = true;
        devices.push({ id: id, name: name });
    }
    return {
        ok: true,
        code: "",
        message: "",
        kdeConnectRunning: Boolean(parsed.payload.kdeConnectRunning),
        kdeConnectDevices: devices,
        localsendAvailable: Boolean(parsed.payload.localsendAvailable),
    };
}

function parseSimpleResult(exitCode, stdout) {
    const parsed = parseJsonReply(exitCode, stdout);
    return { ok: parsed.ok, code: parsed.code, message: parsed.message };
}

function parseSendKdeConnectResult(exitCode, stdout) {
    const parsed = parseJsonReply(exitCode, stdout);
    let submitted = [];
    let failedPath = "";
    const raw = String(stdout || "").trim();
    if (raw.length > 0) {
        try {
            const obj = JSON.parse(raw);
            if (obj && typeof obj === "object") {
                const list = Array.isArray(obj.submitted) ? obj.submitted : (Array.isArray(obj.sent) ? obj.sent : []);
                submitted = list.filter(p => typeof p === "string" && p.length > 0);
                if (typeof obj.failedPath === "string") {
                    failedPath = obj.failedPath;
                }
            }
        } catch (_e) {
            // Keep defaults from parseJsonReply.
        }
    }
    return {
        ok: parsed.ok,
        code: parsed.code,
        message: parsed.message,
        submitted: submitted,
        failedPath: failedPath,
    };
}

// RFC 2483 text/uri-list formatting: each URI is terminated by CRLF (\r\n).
function formatUriList(urls) {
    const list = toArray(urls);
    if (!list || list.length === 0) {
        return "";
    }
    const valid = [];
    for (let i = 0; i < list.length; ++i) {
        const raw = list[i];
        const value = typeof raw === "string" ? raw : (raw && typeof raw.url === "string" ? raw.url : "");
        if (value.length === 0 || /[\r\n\0]/.test(value)) {
            continue;
        }
        valid.push(value);
    }
    return valid.length > 0 ? valid.join("\r\n") + "\r\n" : "";
}

// Extracts deduplicated non-empty URIs from either drop.urls array/sequence or raw text/uri-list string.
function extractDropUris(urlsOrText) {
    let rawList = null;
    if (typeof urlsOrText === "string") {
        rawList = urlsOrText.split(/\r?\n/);
    } else {
        rawList = toArray(urlsOrText);
    }
    if (!rawList) {
        return [];
    }
    const seen = {};
    const out = [];
    for (let i = 0; i < rawList.length; ++i) {
        const raw = String(rawList[i] || "");
        if (!raw.trim() || raw.startsWith("#") || hasNul(raw) || /[\r\n]/.test(raw)) {
            continue;
        }
        // QUrl can display whitespace literally, including a space at the end of a filename.
        const line = raw.replace(/\s/g, ch => encodeURIComponent(ch));
        if (!seen[line]) {
            seen[line] = true;
            out.push(line);
        }
    }
    return out;
}

// Extracts deduplicated valid local file:// URIs (empty host or localhost, no query/fragment).
function filterFileUris(urlsOrText) {
    const uris = extractDropUris(urlsOrText);
    const out = [];
    for (let i = 0; i < uris.length; ++i) {
        if (isFileUrl(uris[i])) {
            out.push(uris[i]);
        }
    }
    return out;
}

// Returns true when urlsOrText contains at least one valid local file:// URI (rejects pure
// browser web links, tabs, chrome://, data:, and remote file://host/ drags at DropArea.onEntered
// before lighting up the chip or opening the pocket).
function hasFileUrl(urlsOrText) {
    return filterFileUris(urlsOrText).length > 0;
}

function extractPaths(items) {
    const list = toArray(items);
    if (!list || list.length === 0) {
        return [];
    }
    const out = [];
    for (let i = 0; i < list.length; ++i) {
        const entry = list[i];
        if (typeof entry === "string" && entry.length > 0) {
            out.push(entry);
        } else if (entry && typeof entry.path === "string" && entry.path.length > 0) {
            out.push(entry.path);
        }
    }
    return out;
}

function formatPathsForClipboard(items) {
    return extractPaths(items).join("\n");
}

function isImageMime(mime) {
    return Boolean(IMAGE_MIMES[String(mime || "").toLowerCase()]);
}

function formatSize(bytes, isDir) {
    if (isDir) {
        return "";
    }
    const n = Number(bytes);
    if (!isFinite(n) || n < 0) {
        return "";
    }
    if (n < 1024) {
        return Math.floor(n) + " B";
    }
    const units = ["KiB", "MiB", "GiB", "TiB"];
    let value = n / 1024;
    let unitIndex = 0;
    while (value >= 1024 && unitIndex < units.length - 1) {
        value /= 1024;
        unitIndex += 1;
    }
    return value.toFixed(1) + " " + units[unitIndex];
}

function clampMaxItems(value) {
    const n = Number(value);
    if (!isFinite(n)) {
        return DEFAULT_MAX_ITEMS;
    }
    return Math.max(MIN_MAX_ITEMS, Math.min(MAX_MAX_ITEMS, Math.floor(n)));
}

function normalizePocketEdge(edge) {
    const value = String(edge || "").toLowerCase();
    return POCKET_EDGES.indexOf(value) >= 0 ? value : "right";
}

function trimItems(existing, maxItems) {
    const cap = clampMaxItems(maxItems);
    const prev = toArray(existing);
    if (!prev) {
        return [];
    }
    return prev.length > cap ? prev.slice(0, cap) : prev.slice();
}

function mergeItems(existing, incoming, maxItems) {
    const cap = clampMaxItems(maxItems);
    const prev = toArray(existing);
    const base = prev ? prev.slice(0, cap) : [];
    const indexByPath = {};
    for (let i = 0; i < base.length; ++i) {
        if (base[i] && base[i].path) {
            indexByPath[base[i].path] = i;
        }
    }
    let addedCount = 0;
    let duplicateCount = 0;
    let cappedCount = 0;
    const list = toArray(incoming) || [];
    for (let i = 0; i < list.length; ++i) {
        const item = normalizeStagedItem(list[i]);
        if (!item) {
            continue;
        }
        if (indexByPath[item.path] !== undefined) {
            base[indexByPath[item.path]] = item;
            duplicateCount += 1;
        } else if (base.length < cap) {
            indexByPath[item.path] = base.length;
            base.push(item);
            addedCount += 1;
        } else {
            cappedCount += 1;
        }
    }
    return {
        items: base,
        addedCount: addedCount,
        duplicateCount: duplicateCount,
        cappedCount: cappedCount,
    };
}

function removeItem(existing, itemPath) {
    const list = toArray(existing);
    if (!list) {
        return [];
    }
    if (!itemPath) {
        return list.slice();
    }
    return list.filter(item => item && item.path !== itemPath);
}

function removeItems(existing, paths) {
    const list = toArray(existing);
    if (!list) {
        return [];
    }
    const dropList = toArray(paths);
    if (!dropList || dropList.length === 0) {
        return list.slice();
    }
    const dropSet = {};
    for (let i = 0; i < dropList.length; ++i) {
        dropSet[String(dropList[i])] = true;
    }
    return list.filter(item => item && !dropSet[item.path]);
}

function clearItems() {
    return [];
}

function pathsOf(items) {
    const list = toArray(items);
    if (!list) {
        return [];
    }
    const out = [];
    for (let i = 0; i < list.length; ++i) {
        if (list[i] && typeof list[i].path === "string" && list[i].path.length > 0) {
            out.push(list[i].path);
        }
    }
    return out;
}

function urlsOf(items) {
    const list = toArray(items);
    if (!list) {
        return [];
    }
    const out = [];
    for (let i = 0; i < list.length; ++i) {
        if (list[i] && typeof list[i].url === "string" && list[i].url.length > 0) {
            out.push(list[i].url);
        }
    }
    return out;
}

function groupActions(actions) {
    const list = toArray(actions);
    if (!list || list.length === 0) {
        return [];
    }
    const topLevel = [];
    const bySubmenu = Object.create(null);
    const submenuOrder = [];
    for (let i = 0; i < list.length; ++i) {
        const a = list[i];
        if (!a || !a.menuFile || !a.actionId || !a.name) {
            continue;
        }
        const sub = String(a.submenu || "");
        if (sub.length === 0) {
            topLevel.push(a);
        } else {
            if (!bySubmenu[sub]) {
                bySubmenu[sub] = [];
                submenuOrder.push(sub);
            }
            bySubmenu[sub].push(a);
        }
    }
    const groups = [];
    if (topLevel.length > 0) {
        groups.push({ submenu: "", actions: topLevel });
    }
    for (let i = 0; i < submenuOrder.length; ++i) {
        const name = submenuOrder[i];
        groups.push({ submenu: name, actions: bySubmenu[name] });
    }
    return groups;
}

// Calculates floating pocket x/y inside availableArea for left/right/center pocketEdge.
function pocketPosition(availableArea, width, height, pocketEdge, margin) {
    const area = availableArea || { x: 0, y: 0, width: 1440, height: 900 };
    const pad = Math.max(0, Number(margin) || 0);
    const w = Math.max(0, Number(width) || 0);
    const h = Math.max(0, Number(height) || 0);
    const edge = normalizePocketEdge(pocketEdge);
    const minX = area.x + pad;
    const maxX = Math.max(minX, area.x + area.width - w - pad);
    let x = maxX;
    if (edge === "left") {
        x = minX;
    } else if (edge === "center") {
        x = Math.max(minX, Math.min(maxX, area.x + Math.round((area.width - w) / 2)));
    }
    const minY = area.y + pad;
    const maxY = Math.max(minY, area.y + area.height - h - pad);
    const y = Math.max(minY, Math.min(maxY, minY));
    return { x: Math.round(x), y: Math.round(y) };
}

// ---- KWin 6.8.4 SeatInterface DnD survival & orphaned-drop guard state machine ----
// Stock KWin 6.8.4 pre-#62 can deliver a stale wl_data_device.drop after leave or crash/wedge
// SeatInterface if a drop target surface is hidden or destroyed while containsDrag is true.
function cloneDragState(state) {
    const src = state || {};
    const surfaces = {};
    if (src.surfaces && typeof src.surfaces === "object") {
        const keys = Object.keys(src.surfaces);
        for (let i = 0; i < keys.length; ++i) {
            if (src.surfaces[keys[i]]) {
                surfaces[keys[i]] = true;
            }
        }
    }
    const active = Object.keys(surfaces).length > 0;
    return {
        surfaces: surfaces,
        dragEntered: active,
        dragActive: active,
        hideDeferred: Boolean(src.hideDeferred),
    };
}

function createDragState() {
    return {
        surfaces: {},
        dragEntered: false,
        dragActive: false,
        hideDeferred: false,
    };
}

function onDragEnter(state, surface, hasUrls) {
    const next = cloneDragState(state);
    const key = String(surface || "default");
    const allow = hasUrls === undefined ? true : Boolean(hasUrls);
    if (!allow) {
        return { state: next, accept: false };
    }
    next.surfaces[key] = true;
    next.dragEntered = true;
    next.dragActive = true;
    // A new drag entering cancels any previously deferred hide.
    next.hideDeferred = false;
    return { state: next, accept: true };
}

function onDragLeave(state, surface) {
    const next = cloneDragState(state);
    const key = String(surface || "default");
    delete next.surfaces[key];
    const active = Object.keys(next.surfaces).length > 0;
    next.dragEntered = active;
    next.dragActive = active;
    return {
        state: next,
        scheduleSettle: next.hideDeferred && !active,
    };
}

function onDrop(state, surface) {
    const next = cloneDragState(state);
    const key = String(surface || "default");
    if (!next.surfaces[key]) {
        return {
            state: next,
            accept: false,
            orphaned: true,
            scheduleSettle: false,
        };
    }
    delete next.surfaces[key];
    const active = Object.keys(next.surfaces).length > 0;
    next.dragEntered = active;
    next.dragActive = active;
    return {
        state: next,
        accept: true,
        orphaned: false,
        scheduleSettle: next.hideDeferred && !active,
    };
}

function requestHide(state, qtContainsDrag) {
    const next = cloneDragState(state);
    if (next.dragActive || Boolean(qtContainsDrag)) {
        next.hideDeferred = true;
        return { state: next, hideNow: false };
    }
    next.hideDeferred = false;
    return { state: next, hideNow: true };
}

function cancelDeferredHide(state) {
    const next = cloneDragState(state);
    next.hideDeferred = false;
    return next;
}

function onSettleTimer(state, qtContainsDrag) {
    const next = cloneDragState(state);
    if (next.dragActive || Boolean(qtContainsDrag)) {
        next.hideDeferred = false;
        return { state: next, hideNow: false };
    }
    if (!next.hideDeferred) {
        return { state: next, hideNow: false };
    }
    next.hideDeferred = false;
    return { state: next, hideNow: true };
}
