// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
.pragma library

// Plasma Fusion dynamic tiling: the master-and-stack layout's pure rules (the design:
// docs/NATIVE-TILING-SPEC.md; the first slice: Option A, fixed-anchor master).
//
// The master window rides the native transient ownership (the floating-A guarantee,
// the explicit restore, the placement-memory suppression); the stack windows are
// placed by direct frameGeometry writes with their pre-tiling floats saved for the
// untoggle. The tiler lives inside the placement package because the writer takes
// exactly one provider and the tiler IS that provider's policy consumer.

// ---------------------------------------------------------------- the layout

// The master's relative width within the output (0..1), clamped to the configured range.
function masterFraction(config) {
    return clamp(config.masterFraction, 0.25, 0.75);
}

function clamp(v, lo, hi) {
    return Math.max(lo, Math.min(hi, v));
}

// The master tile's relative rect (normalized to the root tile).
function masterTileRect(fraction) {
    return { x: 0, y: 0, width: fraction, height: 1 };
}

function isDesktopLayout(mode) {
    return mode === "floating" || mode === "master-stack" || mode === "dwindle" || mode === "columns";
}

// Effective inner gap: SmartGaps drops gaps to 0 while at most one window is tiled.
function effectiveGap(gap, count, smartGaps) {
    const g = clamp(Number(gap) || 0, 0, 48);
    return smartGaps && count <= 1 ? 0 : g;
}

// The stack column's absolute rects (endpoint-rounded, gap between cells, outer flush).
// area: the work area {x, y, width, height}; dividerX: the absolute divider x;
// gap: the pixel gap between stack cells; count: the number of stack windows.
function stackRects(area, dividerX, gap, count) {
    const out = [];
    if (count <= 0) {
        return out;
    }
    const x = dividerX + Math.ceil(gap / 2);
    const w = Math.max(1, area.x + area.width - x);
    const h = area.height;
    for (let i = 0; i < count; ++i) {
        const y0 = area.y + Math.round((h * i) / count);
        const y1 = (i === count - 1) ? area.y + h : area.y + Math.round((h * (i + 1)) / count);
        const g = (i === 0 ? 0 : Math.ceil(gap / 2)) + (i === count - 1 ? 0 : Math.ceil(gap / 2));
        out.push({ x: x, y: y0 + (i === 0 ? 0 : Math.ceil(gap / 2)), width: w,
                   height: Math.max(1, y1 - y0 - g) });
    }
    return out;
}

// Whether a window can be a stack cell (the eligibility snapshot is the caller's).
function feasibleInCell(minSize, cell) {
    return minSize.width <= cell.width && minSize.height <= cell.height;
}

function planWorkspaceMasterStack(ids, focusedId, area, gap, fraction, minimumFor) {
    if (!area || area.width <= 0 || area.height <= 0) {
        return null;
    }
    const ordered = ids.includes(focusedId) ? [focusedId, ...ids.filter(id => id !== focusedId)] : ids;
    if (ordered.length === 0) {
        return { tree: null, cells: [] };
    }
    let rects;
    if (ordered.length === 1) {
        rects = [{ x: area.x, y: area.y, width: area.width, height: area.height }];
    } else {
        const masterMin = minimumFor(ordered[0]);
        if (!masterMin || !Number.isFinite(masterMin.width) || !Number.isFinite(masterMin.height)) {
            return null;
        }
        let stackMaxMinW = 1;
        const rowMinimums = [];
        let remainingMin = 0;
        for (let i = 1; i < ordered.length; ++i) {
            const m = minimumFor(ordered[i]);
            if (!m || !Number.isFinite(m.width) || !Number.isFinite(m.height)) {
                return null;
            }
            if (m.width > stackMaxMinW) {
                stackMaxMinW = m.width;
            }
            const minHeight = Math.max(1, Math.ceil(m.height));
            rowMinimums.push(minHeight);
            remainingMin += minHeight;
        }
        const halfGap = Math.ceil(gap / 2);
        const colGap = halfGap * 2;
        const masterMinW = Math.max(1, Math.ceil(masterMin.width));
        const stackMinW = Math.max(1, Math.ceil(stackMaxMinW));
        if (masterMinW + colGap + stackMinW > area.width) {
            return null;
        }
        // Flex masterWidth within [masterMinW, area.width - colGap - stackMinW] so wide-minimum
        // windows (such as KDE System Settings on 1440x900) fit whenever both columns can fit.
        const desiredMasterW = Math.round(area.width * fraction) - halfGap;
        const maxMasterW = area.width - colGap - stackMinW;
        const masterWidth = Math.max(masterMinW, Math.min(desiredMasterW, maxMasterW));
        const stackX = area.x + masterWidth + colGap;
        const stackWidth = area.x + area.width - stackX;
        if (masterWidth <= 0 || stackWidth <= 0) {
            return null;
        }
        const stackCount = ordered.length - 1;
        const rowGap = halfGap * 2;
        if (remainingMin + rowGap * (stackCount - 1) > area.height) {
            return null;
        }
        rects = [{ x: area.x, y: area.y, width: masterWidth, height: area.height }];
        let y = 0;
        for (let i = 0; i < stackCount; ++i) {
            // Keep the equal split unless this row or a later one needs more space.
            remainingMin -= rowMinimums[i];
            const below = stackCount - i - 1;
            const desired = below === 0 ? area.height
                : Math.round(area.height * (i + 1) / stackCount) - halfGap;
            const bottom = clamp(desired, y + rowMinimums[i], area.height - remainingMin - below * rowGap);
            rects.push({ x: stackX, y: area.y + y, width: stackWidth, height: bottom - y });
            y = bottom + rowGap;
        }
    }
    const inBounds = rect => rect.width > 0 && rect.height > 0
        && rect.x >= area.x && rect.y >= area.y
        && rect.x + rect.width <= area.x + area.width
        && rect.y + rect.height <= area.y + area.height;
    const cells = ordered.map((id, i) => ({ id: id, rect: rects[i] }));
    return cells.every(cell => {
        const min = minimumFor(cell.id);
        return !!min && inBounds(cell.rect) && feasibleInCell(min, cell.rect);
    }) ? { tree: null, cells: cells } : null;
}

// Vertical Columns workspace layout: N full-height columns separated by `gap`.
// Preserves `ids` left-to-right order. In Equal mode (focusFraction <= 0 or focusedId absent),
// columns distribute width evenly via water-filling against each column's minimum width. In
// Focused-Wide mode (focusFraction > 0), the emphasized column targets `focusFraction` and peers
// split the remainder equally, water-filling any minW clamps with largest-remainder rounding so
// the rightmost column stays flush with `area`.
function planWorkspaceColumns(ids, focusedId, area, gap, focusFraction, minimumFor) {
    if (!area || !Number.isFinite(area.x) || !Number.isFinite(area.y)
            || !Number.isFinite(area.width) || !Number.isFinite(area.height)
            || area.width <= 0 || area.height <= 0 || !ids) {
        return null;
    }
    const count = ids.length;
    if (count === 0) {
        return { tree: null, cells: [] };
    }
    const mins = [];
    for (let i = 0; i < count; ++i) {
        const m = minimumFor(ids[i]);
        if (!m || !Number.isFinite(m.width) || !Number.isFinite(m.height)) {
            return null;
        }
        mins.push(m);
    }
    if (count === 1) {
        const rect = { x: area.x, y: area.y, width: area.width, height: area.height };
        return feasibleInCell(mins[0], rect) ? { tree: null, cells: [{ id: ids[0], rect: rect }] } : null;
    }
    const colGap = Math.max(0, Number(gap) || 0);
    const totalGap = colGap * (count - 1);
    const avail = area.width - totalGap;
    if (avail <= 0) {
        return null;
    }
    const minWidths = [];
    let sumMin = 0;
    for (let i = 0; i < count; ++i) {
        if (mins[i].height > area.height) {
            return null;
        }
        const mw = Math.max(1, Math.ceil(mins[i].width));
        minWidths.push(mw);
        sumMin += mw;
    }
    if (sumMin > avail) {
        return null;
    }
    const focusedIdx = focusedId ? ids.indexOf(focusedId) : -1;
    const useFocusedWide = Number.isFinite(focusFraction) && focusFraction > 0 && focusedIdx >= 0;
    const f = useFocusedWide ? clamp(focusFraction, 0.05, 0.95) : 0;
    const peerWeight = useFocusedWide ? (1 - f) / (count - 1) : 1 / count;
    const weights = [];
    for (let i = 0; i < count; ++i) {
        weights.push(useFocusedWide && i === focusedIdx ? f : peerWeight);
    }
    const widths = new Array(count).fill(0);
    const active = [];
    for (let i = 0; i < count; ++i) {
        active.push(i);
    }
    let remaining = avail;
    while (active.length > 0) {
        let sumW = 0;
        for (let k = 0; k < active.length; ++k) {
            sumW += weights[active[k]];
        }
        const roundBudget = remaining;
        let clampedAny = false;
        const nextActive = [];
        for (let k = 0; k < active.length; ++k) {
            const idx = active[k];
            const share = sumW > 0 ? roundBudget * (weights[idx] / sumW) : roundBudget / active.length;
            if (share < minWidths[idx]) {
                widths[idx] = minWidths[idx];
                remaining -= minWidths[idx];
                clampedAny = true;
            } else {
                nextActive.push(idx);
            }
        }
        if (!clampedAny) {
            let floorSum = 0;
            const fracs = [];
            for (let k = 0; k < active.length; ++k) {
                const idx = active[k];
                const share = sumW > 0 ? remaining * (weights[idx] / sumW) : remaining / active.length;
                const fl = Math.max(minWidths[idx], Math.floor(share));
                widths[idx] = fl;
                floorSum += fl;
                fracs.push({ idx: idx, frac: share - fl, order: k });
            }
            // Distribute only whole pixels that fit within `remaining` so fractional widths
            // never round up and steal space reserved for the last column.
            const leftover = Math.max(0, Math.floor(remaining - floorSum));
            if (leftover > 0) {
                fracs.sort((a, b) => Math.abs(b.frac - a.frac) > 1e-9 ? b.frac - a.frac : a.order - b.order);
                for (let k = 0; k < leftover && k < fracs.length; ++k) {
                    widths[fracs[k].idx] += 1;
                }
            }
            break;
        }
        active.length = 0;
        for (let k = 0; k < nextActive.length; ++k) {
            active.push(nextActive[k]);
        }
    }
    const cells = [];
    let cursorX = area.x;
    for (let i = 0; i < count; ++i) {
        const w = i === count - 1 ? area.x + area.width - cursorX : widths[i];
        const rect = { x: cursorX, y: area.y, width: w, height: area.height };
        if (rect.width <= 0 || rect.height <= 0
                || rect.x < area.x || rect.y < area.y
                || rect.x + rect.width > area.x + area.width
                || rect.y + rect.height > area.y + area.height
                || !feasibleInCell(mins[i], rect)) {
            return null;
        }
        cells.push({ id: ids[i], rect: rect });
        cursorX += w + colGap;
    }
    return { tree: null, cells: cells };
}

// The smallest frame KWin lets a window have: its client minimum (minSize) plus its decoration,
// which KWin adds back when it constrains a frame through its client size. A cell between the
// two would be clamped larger and land off its cell. Without a client geometry the decoration
// is unknown and the client minimum stands.
function minimumFrameSize(w) {
    const min = w.minSize;
    const frame = w.frameGeometry;
    const client = w.clientGeometry;
    if (!frame || !client) {
        return { width: min.width, height: min.height };
    }
    return { width: min.width + Math.max(0, frame.width - client.width),
             height: min.height + Math.max(0, frame.height - client.height) };
}

// ---------------------------------------------------------------- the session

// The tiler's session state (one at a time; the controller holds one tree).
// { active: bool, generation: int, master: Window, masterKey: string,
//   masterFloat: {x,y,width,height} (the master's frame before the admission),
//   masterTile: {x,y,width,height} (the native tile's rectangle at the last layout),
//   stack: [Window], savedFloats: { internalId -> {x,y,width,height} },
//   dividerX: real, output: Output, desktop: VirtualDesktop, activity: string }
function createSession() {
    return { active: false, generation: 0, master: null, masterKey: "",
             masterFloat: null, masterTile: null,
             stack: [], savedFloats: {}, dividerX: 0, output: null, desktop: null,
             activity: "", policy: "master-stack" };
}

// A window that keeps itself out of the taskbar or the window switcher is not one the user
// arranges, and the tiler leaves it alone as the tablet and snap scripts do. The XWayland
// Video Bridge keeps an invisible normal window mapped on the desktop (skip-taskbar,
// skip-switcher, opacity 0): as a stack member it took a cell, and the whole column once the
// others had left.
function userWindow(w) {
    return !w.skipTaskbar && !w.skipSwitcher;
}

// KWin's workspace-layout admission only accepts native Wayland xdg-shell toplevels (X11/XWayland
// clients fail isTransientTileTargetFeasible and would otherwise reject the whole desktop batch).
// KWin 6.8 exposes no Q_PROPERTY for X11 on Window, so we check both an explicit x11Client flag
// and Qt's QObject class string ("KWin::X11Window(0x...)"), matching SnapGeometry.isQuickRoot.
function isX11Window(w) {
    if (!w) {
        return false;
    }
    if (w.x11Client === true) {
        return true;
    }
    try {
        return String(w).indexOf("X11Window") >= 0;
    } catch (_) {
        return false;
    }
}

// Browser Picture-in-Picture overlays map as normal windows without transientFor; matching their
// exact windowRole or exact PiP caption keeps normal browser tabs mentioning PiP unaffected.
function isPictureInPicture(w) {
    if (!w) {
        return false;
    }
    const role = String(w.windowRole || "").trim().toLowerCase();
    if (role === "pictureinpicture" || role === "picture-in-picture") {
        return true;
    }
    const raw = String(w.captionNormal !== undefined && w.captionNormal !== ""
        ? w.captionNormal : (w.caption || "")).trim().toLowerCase();
    return raw === "picture-in-picture" || raw === "picture in picture";
}

// Comma-separated app-id/class matcher (same rule as Placement.ignored).
function matchesAppList(ids, list) {
    const names = Array.isArray(ids) ? ids : [ids];
    const entries = String(list || "").toLowerCase().split(",");
    for (let i = 0; i < entries.length; ++i) {
        const entry = entries[i].trim();
        if (entry === "") {
            continue;
        }
        for (let j = 0; j < names.length; ++j) {
            const name = String(names[j] || "").toLowerCase();
            if (name !== "" && (name === entry || name.endsWith("." + entry))) {
                return true;
            }
        }
    }
    return false;
}

// Toggle on: the eligibility checks, then the layout.
function eligibleForMaster(w) {
    return alive(w) && w.normalWindow && !w.transient && !w.modal
        && w.moveable && w.resizeable && !w.fullScreen && !w.tile
        && !w.minimized && w.maximizeMode === 0 && !w.keepAbove && userWindow(w);
}

function eligibleForStack(w) {
    return eligibleForMaster(w);
}

// The windows on the tiled workspace that are not the master (stacking order, TOP FIRST:
// KWin's stackingOrder lists the bottom-most first, and the stack's first cell and the focus
// cycle are the top-most window's). The workspace is the desktop AND the activity AND the
// session's output: activities are orthogonal to desktops, and a window of another activity
// or another screen is not this session's to place - an empty activity list is a window on
// all of them.
function stackCandidates(windows, master, desktop, activity, output) {
    const out = [];
    for (let i = windows.length - 1; i >= 0; --i) {
        const w = windows[i];
        if (w === master || !eligibleForStack(w)) {
            continue;
        }
        if (!onWorkspace(w, desktop, activity, output)) {
            continue;
        }
        out.push(w);
    }
    return out;
}

// Whether a window is on this session's workspace: its desktop and its activity. Activities
// are orthogonal to desktops, and a window of another activity is not on this workspace's view
// even where the desktop number is shared; an empty activity list is a window on all of them.
// The candidates, the managed windows and the leavers all read the one rule. The output scopes
// it further: the session tiles its own screen, and a same-desktop window on another output is
// not the session's to place.
function onWorkspace(w, desktop, activity, output) {
    if (!w || w.onAllDesktops || !w.desktops || w.desktops.length !== 1
            || !desktopMatches(w.desktops[0], desktop)) {
        return false;
    }
    if (output !== undefined && w.output !== output) {
        return false;
    }
    const activities = w.activities || [];
    return activities.length === 0 || activity === "" || activities.indexOf(activity) >= 0;
}

// Whether two desktop references are the same desktop: KWin hands the scripting API
// VirtualDesktop objects (identity, or their id when the references differ), and tests hand
// plain numbers and strings. Stringifying the wrappers would compare representations, not
// desktops - two wrappers of one desktop would differ, and tiling on one desktop could pull
// another one's windows in.
function desktopMatches(a, b) {
    if (a === b) {
        return true;
    }
    if (!a || !b) {
        return false;
    }
    if (a.id !== undefined && b.id !== undefined) {
        return String(a.id) === String(b.id);
    }
    return String(a) === String(b);
}

// Whether the current view is the session's own: the desktop AND the activity AND the output.
// The toggle reads this to decide untoggle-versus-retile, and it must read the same scoping
// the whole session does (onWorkspace): another screen is another workspace even where the
// desktop and activity are shared, so a toggle there lays out that screen instead of silently
// untoggling the old one and leaving the invoked screen untiled. The output compares by
// identity and the desktop by desktopMatches - the one rule onWorkspace reads for both.
function sameView(session, desktop, activity, output) {
    return desktopMatches(session.desktop, desktop)
            && (session.activity === "" || session.activity === activity)
            && session.output === output;
}

// A dormant window: minimized, but otherwise a stack candidate - a member-to-be. This is the
// one rule both dormant paths read: the toggle-on scan below, and the live add (a window can
// first appear while the session is up, already minimized - for it too, a later restore emits
// no windowAdded). A window that is full-screen or manually tiled keeps that state through a
// restore, and a relayout must never overwrite it, so those are strangers too.
function eligibleDormant(w) {
    return alive(w) && w.normalWindow && !w.transient && !w.modal && w.moveable
        && w.resizeable && w.minimized && !w.fullScreen && !w.tile && !w.keepAbove && userWindow(w);
}

// The workspace's minimized windows at session start: not stack candidates (they are out of
// the view), but each is a member-to-be. Its float is saved and it is watched from the start,
// because restoring it during the session emits no windowAdded - it was there all along.
function dormantCandidates(windows, master, desktop, activity, output) {
    const out = [];
    for (let i = 0; i < windows.length; ++i) {
        const w = windows[i];
        if (w === master || !eligibleDormant(w)) {
            continue;
        }
        if (!onWorkspace(w, desktop, activity, output)) {
            continue;
        }
        out.push(w);
    }
    return out;
}

// What a reflow must restore before it detaches: a member the layout had placed sits at a cell
// no untoggle can undo, so its saved float goes back; one the layout never placed already sits
// at its own float. A member with no float saved (or no cell it was placed at) is left alone.
function floatRestores(floated, savedFloats, cellRects) {
    const out = [];
    for (let i = 0; i < floated.length; ++i) {
        const id = String(floated[i].internalId);
        if (cellRects[id] && savedFloats[id]) {
            out.push({ window: floated[i], rect: savedFloats[id] });
        }
    }
    return out;
}

// How far the frame KWin lands can be from the whole-pixel rectangle the tiler asked for, on
// each of x, y, width and height, for a pixel grid of the given scale. On a scale of 1 it is the
// rectangle. On any other, KWin snaps the frame to device pixels (half a device pixel), gives
// the client a whole logical size under its decoration (half a logical pixel) and snaps what the
// client commits again: a 718 px cell is a 717.75 px frame at 133%, a 280 px one 280.5 px under
// a 50.25 px title bar, a 718 px one 718.67 px at 75%.
function cellSlack(scale) {
    const s = Number(scale);
    return s > 0 && s !== 1 ? 0.5 + 1 / s : 0;
}

// Whether a frame is the tiler's own placement landing on the cell it assigned: the
// synchronous write or the client's late commit of it, within the slack the pixel grids in use
// allow (cellSlack; none by default). Anything else is the user's hand.
function isOwnCell(cell, frame, slack) {
    if (!cell || !frame) {
        return false;
    }
    const allowed = (Number(slack) || 0) + 1e-6;
    return Math.abs(frame.x - cell.x) <= allowed && Math.abs(frame.y - cell.y) <= allowed
        && Math.abs(frame.width - cell.width) <= allowed && Math.abs(frame.height - cell.height) <= allowed;
}

// How far inside its tile the master's frame can be, on width and on height, for a pixel grid
// of the given scale. On a whole scale every whole-pixel rectangle is on the output's pixels
// and the frame is the tile's rectangle. On a fractional one the native layer gives the window
// the tile's corner and the largest size it reaches inside the tile (the fork's
// transientTileFrame): short of the tile by less than a step of the client's own grid (a
// logical pixel at most) and two device pixels.
function tileFitShort(scale) {
    const s = Number(scale);
    return s > 0 && !Number.isInteger(s) ? 1 + 2 / s : 0;
}

// Whether the master still stands where the native layer put it: at its tile's corner, at the
// tile's size or the fit inside it (tileFitShort). The tiler reads it while the release's own
// configure is still unanswered, to return the master at once; once the window's geometry has
// settled the native layer's answer decides (settleAgain).
function onMasterTile(tile, frame, scale) {
    if (!tile || !frame) {
        return false;
    }
    const short = tileFitShort(scale) + 1e-6;
    const fits = function (size, extent) {
        return size <= extent + 1e-6 && extent - size <= short;
    };
    return Math.abs(frame.x - tile.x) <= 1e-6 && Math.abs(frame.y - tile.y) <= 1e-6
        && fits(frame.width, tile.width) && fits(frame.height, tile.height);
}

// What the tiler does with the native layer's answer to settleWindow (the fork's
// Window::TransientSettleResult): 0 settled, 1 nothing to settle (a live restoration completes
// by itself), 2 another provider's and 5 refused end the matter; 3 (the window's geometry is
// not settled, or it is maximized, full screen or tiled) and 4 (it stands neither on its
// floating frame nor where the user's own move left it) are asked again.
function settleAgain(result) {
    return result === 3 || result === 4;
}

// Whether a rectangle shows on a screen the session has: the frame a released master is
// returned to is where it floated, half off an edge included, but never on a display that is
// gone.
function touchesScreen(rect, screens) {
    if (!rect) {
        return false;
    }
    for (let i = 0; i < screens.length; ++i) {
        const s = screens[i];
        if (rect.x < s.x + s.width && rect.x + rect.width > s.x
                && rect.y < s.y + s.height && rect.y + rect.height > s.y) {
            return true;
        }
    }
    return false;
}

// Whether a window reference can still be used. KWin marks a closing window deleted and
// destroys it a moment later; a script's reference to the destroyed window is neither null
// nor falsy, every property of it reads undefined (deleted too, so "not deleted" is true of
// it), and handing it to the compositor throws. A live window's deleted is the boolean false.
function alive(w) {
    return !!w && w.deleted === false;
}

// Whether the frame a window just took is the late answer to a cell the tiler has already
// taken back, with nothing on its way to its float any more. KWin applies a request for the
// size a window already has at once and sends no configure; when the float is given back
// while the cell's configure is still in flight (a second press of the shortcut within a few
// milliseconds, a native teardown right after a window joined), the client's answer to the
// cell lands afterwards, KWin takes it as the window's request, and the window stays on a
// cell no session owns. pending is {float, cell}; requested is KWin's request where the
// window has one to read (null otherwise): while it is still the float the window is on its
// way there and is left alone.
function staleCellLanding(pending, frame, requested, slack) {
    if (!pending || !pending.cell || !pending.float || !isOwnCell(pending.cell, frame, slack)) {
        return false;
    }
    if (!requested) {
        return true;
    }
    const f = pending.float;
    return !(Math.abs(requested.x - f.x) < 1 && Math.abs(requested.y - f.y) < 1
             && Math.abs(requested.width - f.width) < 1 && Math.abs(requested.height - f.height) < 1);
}

// The same rectangle, to the last bits of a frame's arithmetic.
function sameRect(a, b) {
    return !!a && !!b && Math.abs(a.x - b.x) < 1e-3 && Math.abs(a.y - b.y) < 1e-3
        && Math.abs(a.width - b.width) < 1e-3 && Math.abs(a.height - b.height) < 1e-3;
}

// An admission refusal that passes: 3 (busy: the window's released record is being settled)
// and 7 (ineligible: a configure the client has not answered yet, as right after an
// activation or the previous session's restore). Every other refusal is final.
function admitAgain(result) {
    return result === 3 || result === 7;
}

// Layout the stack: feasible windows get cells; infeasible windows float (the safe state).
// Feasibility is against the cells as they would be for the set being placed, so the worst
// fit goes first and the rest are re-tried in the larger cells: a 300 px column with minimum
// heights 100, 100 and 200 has no three-way cells (~95 px each), but removing the 200 px
// window gives the two that fit ~146 px cells - they place, and only the tall one floats,
// where a single pass against the three-way cells would float all three.
function layoutStack(candidates, area, dividerX, gap) {
    const pending = candidates.slice();
    const floated = [];
    while (pending.length > 0) {
        const cells = stackRects(area, dividerX, gap, pending.length);
        // The worst fit leaves first: the tallest minimum frame (the column constrains height; a
        // window too wide for the column is never feasible and leaves as soon as it is the
        // worst - or the only - misfit, which it always eventually is).
        let worst = -1;
        for (let i = 0; i < pending.length; ++i) {
            if (feasibleInCell(minimumFrameSize(pending[i]), cells[i])) {
                continue;
            }
            if (worst < 0 || minimumFrameSize(pending[i]).height > minimumFrameSize(pending[worst]).height) {
                worst = i;
            }
        }
        if (worst < 0) {
            const placed = [];
            for (let i = 0; i < pending.length; ++i) {
                placed.push({ window: pending[i], rect: cells[i] });
            }
            return { placed: placed, floated: floated };
        }
        floated.push(pending.splice(worst, 1)[0]);
    }
    return { placed: [], floated: floated };
}

// ---------------------------------------------------------------- the dwindle layout

// Split the newest remaining leaf. Near-square cells split horizontally so the
// layout does not manufacture narrow columns that ordinary applications cannot use.
function splitDwindle(rect, gap) {
    if (rect.width >= rect.height * 1.2) {
        const first = Math.max(0, Math.floor((rect.width - gap) / 2));
        const secondX = rect.x + first + gap;
        return [
            { x: rect.x, y: rect.y, width: first, height: rect.height },
            { x: secondX, y: rect.y, width: Math.max(0, rect.x + rect.width - secondX), height: rect.height },
        ];
    }
    const first = Math.max(0, Math.floor((rect.height - gap) / 2));
    const secondY = rect.y + first + gap;
    return [
        { x: rect.x, y: rect.y, width: rect.width, height: first },
        { x: rect.x, y: secondY, width: rect.width, height: Math.max(0, rect.y + rect.height - secondY) },
    ];
}

function dwindleCells(area, dividerX, gap, count) {
    const x = dividerX + Math.ceil(gap / 2);
    const cells = [{ x: x, y: area.y, width: Math.max(0, area.x + area.width - x), height: area.height }];
    while (cells.length < count) {
        const latest = cells.pop();
        const halves = splitDwindle(latest, gap);
        cells.push(halves[0], halves[1]);
    }
    return cells;
}

function dwindleFitScore(minSize, cell) {
    if (cell.width <= 0 || cell.height <= 0) {
        return Infinity;
    }
    return Math.max(minSize.width / cell.width, minSize.height / cell.height);
}

// Same result shape as layoutStack: the coordinator can apply either policy
// without learning a second provenance or restoration path.
function layoutDwindle(candidates, area, dividerX, gap) {
    const pending = candidates.slice();
    const floated = [];
    while (pending.length > 0) {
        const cells = dwindleCells(area, dividerX, gap, pending.length);
        let worst = -1;
        let worstScore = 1;
        for (let i = 0; i < pending.length; ++i) {
            // Halving the newest leaf on both axes reaches cells without area; no client takes one,
            // whatever minimum it reports (dwindleFitScore makes it the worst fit).
            const minimum = minimumFrameSize(pending[i]);
            if (cells[i].width > 0 && cells[i].height > 0 && feasibleInCell(minimum, cells[i])) {
                continue;
            }
            const score = dwindleFitScore(minimum, cells[i]);
            if (score > worstScore) {
                worst = i;
                worstScore = score;
            }
        }
        if (worst < 0) {
            const placed = [];
            for (let i = 0; i < pending.length; ++i) {
                placed.push({ window: pending[i], rect: cells[i] });
            }
            return { placed: placed, floated: floated };
        }
        floated.push(pending.splice(worst, 1)[0]);
    }
    return { placed: [], floated: floated };
}

// The session's one dispatch point. Missing policy is the legacy master/stack
// session; an explicit policy never changes the native anchor or membership.
function layoutForSession(session, area, dividerX, gap) {
    if (session.policy === "dwindle") {
        return layoutDwindle(session.stack, area, dividerX, gap);
    }
    return layoutStack(session.stack, area, dividerX, gap);
}

function setSessionPolicy(session, policy) {
    if (!session || !session.active || (policy !== "master-stack" && policy !== "dwindle")) {
        return "refused";
    }
    const current = session.policy === "dwindle" ? "dwindle" : "master-stack";
    if (current === policy) {
        return "unchanged";
    }
    session.policy = policy;
    return "changed";
}

// ---------------------------------------------------------------- the focus order

// The focus cycle: master -> stack top-to-bottom -> master.
function focusOrder(session) {
    const out = [];
    if (session.master) {
        out.push(session.master);
    }
    for (let i = 0; i < session.stack.length; ++i) {
        out.push(session.stack[i]);
    }
    return out;
}

function nextInCycle(session, current) {
    const order = focusOrder(session);
    if (order.length === 0) {
        return null;
    }
    const idx = order.indexOf(current);
    if (idx < 0 || idx === order.length - 1) {
        return order[0];
    }
    return order[idx + 1];
}

function previousInCycle(session, current) {
    const order = focusOrder(session);
    if (order.length === 0) {
        return null;
    }
    const idx = order.indexOf(current);
    if (idx <= 0) {
        return order[order.length - 1];
    }
    return order[idx - 1];
}

function nextInList(list, current) {
    if (!list || list.length === 0) {
        return null;
    }
    const idx = list.indexOf(current);
    if (idx < 0 || idx === list.length - 1) {
        return list[0];
    }
    return list[idx + 1];
}

function previousInList(list, current) {
    if (!list || list.length === 0) {
        return null;
    }
    const idx = list.indexOf(current);
    if (idx <= 0) {
        return list[list.length - 1];
    }
    return list[idx - 1];
}

// Pure 2D spatial neighbor lookup over non-overlapping tiled cells (or floating frames): picks the
// nearest neighbor strictly in `direction` ("left" | "right" | "up" | "down") that overlaps on the
// perpendicular axis, breaking distance ties by perpendicular center distance, then top/left edge.
function findNeighbor(cells, activeId, direction) {
    if (!cells || cells.length < 2) {
        return null;
    }
    if (direction !== "left" && direction !== "right" && direction !== "up" && direction !== "down") {
        return null;
    }
    let source = null;
    for (let i = 0; i < cells.length; ++i) {
        if (cells[i] && cells[i].id === activeId && cells[i].rect) {
            source = cells[i].rect;
            break;
        }
    }
    if (!source) {
        return null;
    }
    const scx = source.x + source.width / 2;
    const scy = source.y + source.height / 2;
    const horiz = direction === "left" || direction === "right";
    let bestId = null;
    let bestPrimary = Infinity;
    let bestPerp = Infinity;
    let bestTie = Infinity;
    for (let i = 0; i < cells.length; ++i) {
        const c = cells[i];
        if (!c || c.id === activeId || !c.rect) {
            continue;
        }
        const r = c.rect;
        let primary = -1;
        if (direction === "left") {
            if (r.x + r.width > source.x + 1) {
                continue;
            }
            primary = Math.max(0, source.x - (r.x + r.width));
        } else if (direction === "right") {
            if (r.x < source.x + source.width - 1) {
                continue;
            }
            primary = Math.max(0, r.x - (source.x + source.width));
        } else if (direction === "up") {
            if (r.y + r.height > source.y + 1) {
                continue;
            }
            primary = Math.max(0, source.y - (r.y + r.height));
        } else {
            if (r.y < source.y + source.height - 1) {
                continue;
            }
            primary = Math.max(0, r.y - (source.y + source.height));
        }
        const overlap = horiz
            ? Math.min(source.y + source.height, r.y + r.height) - Math.max(source.y, r.y)
            : Math.min(source.x + source.width, r.x + r.width) - Math.max(source.x, r.x);
        if (overlap <= 0) {
            continue;
        }
        const perp = horiz ? Math.abs((r.y + r.height / 2) - scy) : Math.abs((r.x + r.width / 2) - scx);
        const tie = horiz ? r.y : r.x;
        const primaryClose = Math.abs(primary - bestPrimary) <= 1;
        const perpClose = Math.abs(perp - bestPerp) <= 1;
        if (primary < bestPrimary - 1
                || (primaryClose && (perp < bestPerp - 1 || (perpClose && tie < bestTie)))) {
            bestId = c.id;
            bestPrimary = primary;
            bestPerp = perp;
            bestTie = tie;
        }
    }
    return bestId;
}

// Drag-to-swap hit test over tiled cells: rejects drops within `edgeMargin` px of any outer edge
// of `area` so KWin edge-snap and top-maximize gestures always win, then returns the peer `c.id`
// whose centered `innerRatio` region (default 60%, 20% inset per side) contains `dropPoint`.
function findDragSwapTarget(cells, draggedId, dropPoint, area, innerRatio = 0.6, edgeMargin = 24) {
    if (!cells || cells.length < 2 || !dropPoint || !area
            || !Number.isFinite(dropPoint.x) || !Number.isFinite(dropPoint.y)
            || !Number.isFinite(area.x) || !Number.isFinite(area.y)
            || !Number.isFinite(area.width) || !Number.isFinite(area.height)
            || area.width <= 0 || area.height <= 0) {
        return null;
    }
    const margin = Number.isFinite(edgeMargin) ? Math.max(0, edgeMargin) : 24;
    if (dropPoint.x < area.x + margin || dropPoint.x > area.x + area.width - margin
            || dropPoint.y < area.y + margin || dropPoint.y > area.y + area.height - margin) {
        return null;
    }
    const ratio = Number.isFinite(innerRatio) ? clamp(innerRatio, 0, 1) : 0.6;
    if (ratio <= 0) {
        return null;
    }
    const insetFrac = (1 - ratio) / 2;
    for (let i = 0; i < cells.length; ++i) {
        const c = cells[i];
        if (!c || c.id === draggedId || !c.rect || c.rect.width <= 0 || c.rect.height <= 0) {
            continue;
        }
        const r = c.rect;
        const insetX = r.width * insetFrac;
        const insetY = r.height * insetFrac;
        if (dropPoint.x >= r.x + insetX && dropPoint.x <= r.x + r.width - insetX
                && dropPoint.y >= r.y + insetY && dropPoint.y <= r.y + r.height - insetY) {
            return c.id;
        }
    }
    return null;
}

// ---------------------------------------------------------------- the untoggle

// The saved floating geometries for the untoggle (the master's A is the native layer's;
// the stack's floats are the tiler's own memory).
function saveFloats(windows) {
    const out = {};
    for (let i = 0; i < windows.length; ++i) {
        const w = windows[i];
        const g = w.frameGeometry;
        out[String(w.internalId)] = { x: g.x, y: g.y, width: g.width, height: g.height };
    }
    return out;
}
