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

// Extracts a safe .desktop application ID from favoriteId (stripping an optional applications:
// prefix) or from a local file://.../*.desktop URL basename. Returns "" for non-app entries.
function desktopAppId(favoriteId, url) {
    if (favoriteId !== null && favoriteId !== undefined) {
        var rawFav;
        try {
            rawFav = String(favoriteId);
        } catch (e) {
            rawFav = "";
        }
        var stripped = rawFav.replace(/^applications:/, "");
        if (isSafeDesktopId(stripped)) {
            return stripped;
        }
    }
    var path = localPathFromUrl(url);
    if (path !== "") {
        var slash = path.lastIndexOf("/");
        var base = slash >= 0 ? path.slice(slash + 1) : path;
        if (isSafeDesktopId(base)) {
            return base;
        }
    }
    return "";
}

// True only on multi-GPU systems for valid desktop applications when Kicker has not already
// added a dedicated/discrete GPU launch action.
function shouldShowDedicatedGpu(hasMultipleGpus, appId, existingActions) {
    return hasMultipleGpus === true && isSafeDesktopId(appId) && !hasDedicatedGpuAction(existingActions);
}

// Builds a safe sh -c command that launches a validated .desktop application on the discrete GPU.
// Uses switcherooctl when available on the system bus, otherwise NVIDIA PRIME offload when
// /dev/nvidiactl is present or Mesa DRI_PRIME=1 on AMD/Intel dual-GPU laptops.
function dedicatedGpuCommand(appId, useSwitcheroo) {
    if (!isSafeDesktopId(appId)) {
        return "";
    }
    var service = appId.slice(0, -8);
    var fallback = "if [ -e /dev/nvidiactl ]; then "
        + "DRI_PRIME=1 __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia __VK_LAYER_NV_optimus=NVIDIA_only "
        + "kstart --application " + service + "; "
        + "else DRI_PRIME=1 kstart --application " + service + "; fi";
    if (useSwitcheroo === true) {
        return "if command -v switcherooctl >/dev/null 2>&1 && switcherooctl launch kstart --application " + service + "; then "
            + "exit 0; fi; " + fallback;
    }
    return fallback;
}
