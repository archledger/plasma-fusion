// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
.pragma library

// Pure logic of the drop-down scratchpad and sticky-across-desktops floating toggle: plain objects
// in, plain objects out, no KWin globals, so packages/kwin/tests/scratchpad.test.js drives every
// rule directly under Node. main.qml adapts KWin objects into these helpers and carries out their
// decisions.

var DEFAULT_WIDTH_PERCENT = 72;
var DEFAULT_HEIGHT_PERCENT = 62;
var MIN_WIDTH_PERCENT = 30;
var MAX_WIDTH_PERCENT = 95;
var MIN_HEIGHT_PERCENT = 25;
var MAX_HEIGHT_PERCENT = 95;
var TOP_MARGIN_PX = 12;

// Whether a KWin Window reference is still live. KWin marks a closing window deleted and destroys
// it shortly afterward; a retained reference to a destroyed window reads undefined for every
// property, so a bare "!w.deleted" evaluates true on a dead window. This is the single place in
// the script permitted to read .deleted.
function alive(w) {
    return !!w && w.deleted === false;
}

// Parse an integer percentage from KWin.readConfig (which may deliver numbers or strings) and clamp
// it to [minVal, maxVal]. Empty strings, booleans, null, undefined and non-finite inputs fall back
// to the default rather than silently coercing to 0.
function clampPercent(value, fallback, minVal, maxVal) {
    if (value === null || value === undefined || value === "" || typeof value === "boolean") {
        return fallback;
    }
    const n = Number(value);
    if (!Number.isFinite(n)) {
        return fallback;
    }
    const rounded = Math.round(n);
    if (rounded < minVal) {
        return minVal;
    }
    if (rounded > maxVal) {
        return maxVal;
    }
    return rounded;
}

function widthPercent(value) {
    return clampPercent(value, DEFAULT_WIDTH_PERCENT, MIN_WIDTH_PERCENT, MAX_WIDTH_PERCENT);
}

function heightPercent(value) {
    return clampPercent(value, DEFAULT_HEIGHT_PERCENT, MIN_HEIGHT_PERCENT, MAX_HEIGHT_PERCENT);
}

// Placement mode: "top" (drop-down with TOP_MARGIN_PX gap) or "center". Accepts both KConfigXT
// choice strings ("top"/"center") and numeric enum indices (0/1).
function normalizePosition(value) {
    if (value === 1 || value === "1") {
        return "center";
    }
    if (typeof value === "string" && value.trim().toLowerCase() === "center") {
        return "center";
    }
    return "top";
}

function normalizeBool(value, fallback) {
    if (value === true) {
        return true;
    }
    if (value === false) {
        return false;
    }
    if (typeof value === "string") {
        const lower = value.trim().toLowerCase();
        if (lower === "true") {
            return true;
        }
        if (lower === "false") {
            return false;
        }
    }
    return Boolean(fallback);
}

function normalizeConfig(raw) {
    const src = raw && typeof raw === "object" ? raw : {};
    return {
        widthPercent: widthPercent(src.widthPercent),
        heightPercent: heightPercent(src.heightPercent),
        position: normalizePosition(src.position),
        autoHideOnBlur: normalizeBool(src.autoHideOnBlur, false)
    };
}

// Scratchpad assignment requires an ordinary user window that KWin permits us to move and resize;
// panels, popups, modals and rule-pinned windows are left untouched.
function eligibleForScratchpad(w) {
    return alive(w)
        && w.normalWindow === true
        && w.specialWindow !== true
        && w.popupWindow !== true
        && w.modal !== true
        && w.moveable === true
        && w.resizeable === true;
}

// Sticky floating toggle operates on ordinary windows except the currently assigned scratchpad,
// whose overlay flags and restore snapshot are owned by the scratchpad slot.
function eligibleForSticky(w, scratchpadId) {
    if (!alive(w)
            || w.normalWindow !== true
            || w.specialWindow === true
            || w.popupWindow === true
            || w.modal === true) {
        return false;
    }
    if (scratchpadId && String(w.internalId) === String(scratchpadId)) {
        return false;
    }
    return true;
}

function isValidRect(r) {
    return !!r
        && typeof r === "object"
        && typeof r.x === "number"
        && typeof r.y === "number"
        && typeof r.width === "number"
        && typeof r.height === "number"
        && Number.isFinite(r.x)
        && Number.isFinite(r.y)
        && Number.isFinite(r.width)
        && Number.isFinite(r.height)
        && r.width > 0
        && r.height > 0;
}

function cloneRect(r) {
    if (!isValidRect(r)) {
        return null;
    }
    return { x: r.x, y: r.y, width: r.width, height: r.height };
}

// Compute the scratchpad overlay rectangle strictly inside the output's MaximizeArea. Rejects
// non-finite or non-positive work areas by returning null so the caller never writes invalid
// geometry to KWin.
function computeScratchpadRect(area, config) {
    if (!isValidRect(area)) {
        return null;
    }
    const left = Math.ceil(area.x);
    const top = Math.ceil(area.y);
    const right = Math.floor(area.x + area.width);
    const bottom = Math.floor(area.y + area.height);
    const availW = right - left;
    const availH = bottom - top;
    if (availW <= 0 || availH <= 0) {
        return null;
    }

    const cfg = normalizeConfig(config);
    const width = Math.max(1, Math.min(availW, Math.round(availW * cfg.widthPercent / 100)));
    const height = Math.max(1, Math.min(availH, Math.round(availH * cfg.heightPercent / 100)));

    let x = left + Math.round((availW - width) / 2);
    x = Math.max(left, Math.min(x, right - width));

    let y = cfg.position === "center"
        ? top + Math.round((availH - height) / 2)
        : top + TOP_MARGIN_PX;
    y = Math.max(top, Math.min(y, bottom - height));

    const result = { x: x, y: y, width: width, height: height };
    return isValidRect(result) ? result : null;
}

// Whether a saved pre-scratchpad rectangle is valid and lies completely within the target work
// area, preventing unassign from teleporting a window off-screen after monitor changes.
function fitsInArea(rect, area) {
    if (!isValidRect(rect) || !isValidRect(area)) {
        return false;
    }
    return rect.width <= area.width
        && rect.height <= area.height
        && rect.x >= area.x
        && rect.y >= area.y
        && rect.x + rect.width <= area.x + area.width
        && rect.y + rect.height <= area.y + area.height;
}

// Resolve a desktop UUID string against a fresh Workspace.desktops array so we never pass a
// destroyed VirtualDesktop handle into Workspace.clientArea() or Window.desktops.
function resolveLiveDesktop(desktops, desktopId, fallbackDesktop) {
    const list = desktops || [];
    if (list.length === 0) {
        return null;
    }
    if (desktopId !== null && desktopId !== undefined && String(desktopId) !== "") {
        const wanted = String(desktopId);
        for (let i = 0; i < list.length; ++i) {
            if (list[i] && String(list[i].id) === wanted) {
                return list[i];
            }
        }
    }
    if (fallbackDesktop && fallbackDesktop.id !== undefined && fallbackDesktop.id !== null) {
        const fallbackId = String(fallbackDesktop.id);
        for (let i = 0; i < list.length; ++i) {
            if (list[i] && String(list[i].id) === fallbackId) {
                return list[i];
            }
        }
    }
    return list[0] || null;
}

// Resolve an array of saved desktop UUID strings into live VirtualDesktop objects from the fresh
// Workspace.desktops array, deduplicating and falling back to the live current desktop if none of
// the saved desktops still exist.
function resolveLiveDesktops(desktops, desktopIds, fallbackDesktop) {
    const list = desktops || [];
    if (list.length === 0) {
        return [];
    }
    const resolved = [];
    const seen = {};
    const ids = desktopIds || [];
    for (let i = 0; i < ids.length; ++i) {
        const wanted = String(ids[i]);
        if (seen[wanted]) {
            continue;
        }
        for (let j = 0; j < list.length; ++j) {
            if (list[j] && String(list[j].id) === wanted) {
                seen[wanted] = true;
                resolved.push(list[j]);
                break;
            }
        }
    }
    if (resolved.length > 0) {
        return resolved;
    }
    const fallback = resolveLiveDesktop(list, null, fallbackDesktop);
    return fallback ? [fallback] : [];
}

// Resolve a LogicalOutput by name against a fresh Workspace.screens array so we never retain
// stale output handles across hot-plug or teardown.
function resolveLiveOutput(screens, outputName, fallbackOutput) {
    const list = screens || [];
    if (list.length === 0) {
        return null;
    }
    if (outputName !== null && outputName !== undefined && String(outputName) !== "") {
        const wanted = String(outputName);
        for (let i = 0; i < list.length; ++i) {
            if (list[i] && String(list[i].name) === wanted) {
                return list[i];
            }
        }
    }
    if (fallbackOutput && fallbackOutput.name !== undefined && fallbackOutput.name !== null) {
        const fallbackName = String(fallbackOutput.name);
        for (let i = 0; i < list.length; ++i) {
            if (list[i] && String(list[i].name) === fallbackName) {
                return list[i];
            }
        }
    }
    return list[0] || null;
}

function desktopIdsOf(w) {
    const ids = [];
    const ds = (w && w.desktops) || [];
    for (let i = 0; i < ds.length; ++i) {
        if (ds[i] && ds[i].id !== undefined && ds[i].id !== null) {
            ids.push(String(ds[i].id));
        }
    }
    return ids;
}

// Snapshot only plain primitives, desktop UUID strings and a cloned geometry rect so no raw KWin
// object handles (VirtualDesktop, LogicalOutput) are retained across events.
function captureWindowState(w) {
    if (!alive(w)) {
        return null;
    }
    return {
        id: String(w.internalId),
        keepAbove: w.keepAbove === true,
        onAllDesktops: w.onAllDesktops === true,
        skipTaskbar: w.skipTaskbar === true,
        skipSwitcher: w.skipSwitcher === true,
        skipPager: w.skipPager === true,
        desktopIds: desktopIdsOf(w),
        frameGeometry: cloneRect(w.frameGeometry)
    };
}

function captureStickyState(w) {
    if (!alive(w)) {
        return null;
    }
    return {
        keepAbove: w.keepAbove === true,
        onAllDesktops: w.onAllDesktops === true,
        desktopIds: desktopIdsOf(w)
    };
}

// Decide what "Toggle Scratchpad" does given the live scratchpad window, current active window,
// and target output name:
// - Hidden or on a different output -> "show" (move/resize/show/activate on target output).
// - Visible on target output but unfocused -> "focus" (raise & activate without hiding).
// - Visible and active on target output -> "hide" (minimize and restore previous focus).
function toggleScratchpadAction(scratchpadWin, activeWin, targetOutputName) {
    if (!alive(scratchpadWin)) {
        return { action: "noop" };
    }
    const spId = String(scratchpadWin.internalId);
    const activeAlive = alive(activeWin);
    const activeId = activeAlive ? String(activeWin.internalId) : "";
    const isActive = activeAlive && activeId === spId;
    const rememberPreviousId = activeAlive && !isActive ? activeId : "";
    const spOutputName = scratchpadWin.output && scratchpadWin.output.name !== undefined
        ? String(scratchpadWin.output.name)
        : "";
    const onTargetScreen = !!targetOutputName && spOutputName === String(targetOutputName);

    if (scratchpadWin.minimized === true || !onTargetScreen) {
        return { action: "show", rememberPreviousId: rememberPreviousId };
    }
    if (!isActive) {
        return { action: "focus", rememberPreviousId: rememberPreviousId };
    }
    return { action: "hide" };
}

// Decide what "Assign Window to Scratchpad" does on the active window. Unassigning an already
// assigned scratchpad always succeeds even if the client transiently toggled resizeable.
function assignScratchpadAction(activeWin, currentScratchpadId) {
    if (!alive(activeWin)) {
        return { action: "noop" };
    }
    const activeId = String(activeWin.internalId);
    if (currentScratchpadId && activeId === String(currentScratchpadId)) {
        return { action: "unassign" };
    }
    if (!eligibleForScratchpad(activeWin)) {
        return { action: "noop" };
    }
    if (currentScratchpadId) {
        return { action: "replace", releaseId: String(currentScratchpadId) };
    }
    return { action: "assign" };
}

function stickyToggleAction(activeWin, scratchpadId) {
    if (!eligibleForSticky(activeWin, scratchpadId)) {
        return { action: "noop" };
    }
    if (activeWin.keepAbove === true && activeWin.onAllDesktops === true) {
        return { action: "off" };
    }
    return { action: "on" };
}

// Returns true when `win` is `targetId` itself or a transient child/descendant (e.g., a
// settings, confirmation, or file dialog) whose `transientFor` ancestry reaches `targetId`.
function belongsToWindow(win, targetId) {
    if (!alive(win) || !targetId) {
        return false;
    }
    const needle = String(targetId);
    const seen = {};
    let cur = win;
    for (let depth = 0; depth < 16 && alive(cur); ++depth) {
        const id = String(cur.internalId);
        if (id === needle) {
            return true;
        }
        if (seen[id]) {
            break;
        }
        seen[id] = true;
        try {
            cur = cur.transientFor || null;
        } catch (_) {
            break;
        }
    }
    return false;
}

function shouldAutoHideOnBlur(autoHideOnBlur, scratchpadWin, activatedWin) {
    if (autoHideOnBlur !== true) {
        return false;
    }
    if (!alive(scratchpadWin) || scratchpadWin.minimized === true) {
        return false;
    }
    if (!alive(activatedWin)) {
        return false;
    }
    return !belongsToWindow(activatedWin, scratchpadWin.internalId);
}
