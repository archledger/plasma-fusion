.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Contextual action helpers for the launcher context menu (ActionMenu.qml): safe local
    file:// URL decoding for Copy Path, desktop application ID extraction, and bounded Kicker
    actionList inspection for hybrid-GPU Launch on Dedicated GPU deduplication.
    Tests: tests/context-actions.test.js (not installed).
*/

var MAX_ACTION_SCAN = 256;
var CONTROL_CHARS_RE = /[\u0000-\u001f\u007f]/;
var DESKTOP_ID_RE = /^[A-Za-z0-9._-]+\.desktop$/;
var GPU_ACTION_ID_RE = /(gpu|switcheroo|discrete|prime)/i;
var GPU_ACTION_TEXT_RE = /\b(dedicated|discrete)\s+(graphics|gpu)\b/i;

function isSafeDesktopId(value) {
    if (typeof value !== "string" || value.length === 0) {
        return false;
    }
    if (value.charAt(0) === "." || value.indexOf("..") >= 0) {
        return false;
    }
    return DESKTOP_ID_RE.test(value);
}

function stripMnemonic(text) {
    return text.replace(/&&/g, "\u0001").replace(/&/g, "").replace(/\u0001/g, "&");
}

// Converts a JS Array or a Qt QVariantList-like sequence ({ 0: ..., length: N }) into a bounded
// plain JS Array, returning [] for non-sequences. Qt 6 QML passes list properties through
// QVariantList, for which Array.isArray() can be false. Always bounds the scan so a malformed
// object such as { length: 1e9 } cannot cause unbounded loops in plasmashell.
function toSequence(value, limit) {
    if (!value || typeof value !== "object"
        || Object.prototype.toString.call(value) === "[object String]") {
        return [];
    }
    if (typeof value.length !== "number" || !isFinite(value.length)
        || value.length < 0 || Math.floor(value.length) !== value.length) {
        return [];
    }
    var maxLen = MAX_ACTION_SCAN;
    if (typeof limit === "number" && isFinite(limit) && limit >= 0) {
        maxLen = Math.min(Math.floor(limit), MAX_ACTION_SCAN);
    }
    var cap = Math.min(value.length, maxLen);
    var out = [];
    for (var i = 0; i < cap; ++i) {
        out.push(value[i]);
    }
    return out;
}

// Decodes a local file:// URL (empty or localhost authority) into a filesystem path. Accepts a
// QUrl or string and returns "" for remote hosts, non-file schemes, empty paths, control bytes
// (raw or percent-encoded), and malformed percent escapes.
function localPathFromUrl(rawUrl) {
    if (rawUrl === null || rawUrl === undefined) {
        return "";
    }
    var text;
    try {
        text = String(rawUrl);
    } catch (e) {
        return "";
    }
    if (text.length === 0 || CONTROL_CHARS_RE.test(text)) {
        return "";
    }
    if (!/^file:\/\//i.test(text)) {
        return "";
    }
    var rest = text.slice(7);
    var slash = rest.indexOf("/");
    if (slash < 0) {
        return "";
    }
    var host = rest.slice(0, slash).toLowerCase();
    if (host !== "" && host !== "localhost") {
        return "";
    }
    var rawPath = rest.slice(slash);
    var cut = rawPath.search(/[?#]/);
    if (cut >= 0) {
        rawPath = rawPath.slice(0, cut);
    }
    if (rawPath.length === 0) {
        return "";
    }
    var decoded;
    try {
        decoded = decodeURIComponent(rawPath);
    } catch (e) {
        return "";
    }
    if (decoded.length === 0 || decoded.charAt(0) !== "/" || CONTROL_CHARS_RE.test(decoded)) {
        return "";
    }
    return decoded;
}

// True when Kicker's actionList already includes a discrete/dedicated GPU launch entry (for
// example via switcheroo-control on Fedora), preventing duplicate menu items.
function hasDedicatedGpuAction(actionList) {
    var items = toSequence(actionList, MAX_ACTION_SCAN);
    for (var i = 0; i < items.length; ++i) {
        var item = items[i];
        if (!item || typeof item !== "object") {
            continue;
        }
        if (item.type === "separator" || item.type === "title") {
            continue;
        }
        if (typeof item.actionId === "string" && GPU_ACTION_ID_RE.test(item.actionId)) {
            return true;
        }
        if (typeof item.text === "string" && GPU_ACTION_TEXT_RE.test(stripMnemonic(item.text))) {
            return true;
        }
    }
    return false;
}

var FILE_ONLY_ACTION_IDS = {
    "openParentFolder": true,
    "_kicker_fileItem_properties": true,
    "_kicker_fileItem_openWith": true,
};
var INSTALLED_APP_PATH_RE = /(?:^|\/)applications\/(.+)$/;

function hasFileItemAction(actionList) {
    var items = toSequence(actionList, MAX_ACTION_SCAN);
    for (var i = 0; i < items.length; ++i) {
        var item = items[i];
        if (!item || typeof item !== "object") {
            continue;
        }
        if (typeof item.actionId === "string"
            && Object.prototype.hasOwnProperty.call(FILE_ONLY_ACTION_IDS, item.actionId)) {
            return true;
        }
    }
    return false;
}

// Extracts a safe .desktop application ID from favoriteId (stripping an optional applications:
// prefix) or, only when favoriteId is empty or preferred:// and the entry is not marked as a
// file/document item, from a local file://.../applications/<id>.desktop URL. Local .desktop
// documents (for example in Recent Files with a file:// favoriteId, or outside /applications/)
// return "" so they keep Copy Path and never receive Launch on Dedicated GPU.
function desktopAppId(favoriteId, url, existingActions) {
    var rawFav = "";
    if (favoriteId !== null && favoriteId !== undefined) {
        try {
            rawFav = String(favoriteId);
        } catch (e) {
            rawFav = "";
        }
    }
    if (rawFav.length > 0) {
        var stripped = rawFav.replace(/^applications:/, "");
        if (isSafeDesktopId(stripped)) {
            return stripped;
        }
        // Any non-empty favoriteId other than preferred:// (such as file://... from Recent Files,
        // kcm_..., or trash:/) identifies a non-app entry and must not fall back to the URL.
        if (rawFav.indexOf("preferred://") !== 0) {
            return "";
        }
    }
    if (hasFileItemAction(existingActions)) {
        return "";
    }
    var path = localPathFromUrl(url);
    if (path !== "") {
        var match = INSTALLED_APP_PATH_RE.exec(path);
        if (match && match[1]) {
            var rel = match[1];
            if (rel.indexOf("/") < 0 && isSafeDesktopId(rel)) {
                return rel;
            }
            if (rel.indexOf("/") >= 0) {
                var segments = rel.split("/");
                var valid = true;
                for (var s = 0; s < segments.length; ++s) {
                    if (segments[s].length === 0 || segments[s] === "." || segments[s] === "..") {
                        valid = false;
                        break;
                    }
                }
                if (valid) {
                    var vendorId = segments.join("-");
                    if (isSafeDesktopId(vendorId)) {
                        return vendorId;
                    }
                }
            }
        }
    }
    return "";
}

// True only on multi-GPU systems for valid desktop applications when Kicker has not already
// added a dedicated/discrete GPU launch action.
function shouldShowDedicatedGpu(hasMultipleGpus, appId, existingActions) {
    return hasMultipleGpus === true && isSafeDesktopId(appId) && !hasDedicatedGpuAction(existingActions);
}

var GPU_LAUNCH_HELPER = "plasma-fusion-gpu-launch";

// Constant zero-interpolation shell lookup for plasma-fusion-gpu-launch (CWE-78). The helper
// resolves the validated .desktop entry and launches its Exec= directly via `kstart --` (never
// `kstart --application`, which uses D-Bus activation and drops GPU offload vars for
// DBusActivatable=true apps) under switcherooctl or NVIDIA/Mesa offload environment variables.
function dedicatedGpuCommand(appId, useSwitcheroo) {
    if (!isSafeDesktopId(appId)) {
        return "";
    }
    var flag = useSwitcheroo === true ? "--switcheroo" : "--no-switcheroo";
    return "sh -c 'for d in \"$HOME/.local/libexec/plasma-fusion\" /usr/local/libexec/plasma-fusion "
        + "/usr/libexec/plasma-fusion /usr/lib/plasma-fusion /run/current-system/sw/libexec/plasma-fusion; do "
        + "if [ -x \"$d/" + GPU_LAUNCH_HELPER + "\" ]; then exec \"$d/" + GPU_LAUNCH_HELPER
        + "\" \"$1\" \"$2\"; fi; done; exit 127' "
        + GPU_LAUNCH_HELPER + " " + flag + " " + appId;
}
