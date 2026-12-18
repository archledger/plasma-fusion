// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
.pragma library

function contains(tree, id) {
    if (!tree) {
        return false;
    }
    return tree.id === undefined ? contains(tree.first, id) || contains(tree.second, id) : tree.id === id;
}

function replaceLeaf(tree, id, replacement) {
    if (tree.id !== undefined) {
        return tree.id === id ? replacement : tree;
    }
    const first = replaceLeaf(tree.first, id, replacement);
    const second = replaceLeaf(tree.second, id, replacement);
    if (!first || !second) {
        return first || second;
    }
    if (first === tree.first && second === tree.second) {
        return tree;
    }
    const next = { first: first, second: second };
    if (typeof tree.ratio === "number" && Number.isFinite(tree.ratio) && tree.ratio > 0 && tree.ratio < 1) {
        next.ratio = tree.ratio;
    }
    return next;
}

function insert(tree, focusedId, newId) {
    if (!tree) {
        return { id: newId };
    }
    if (!contains(tree, focusedId) || contains(tree, newId)) {
        return null;
    }
    return replaceLeaf(tree, focusedId, { first: { id: focusedId }, second: { id: newId }, ratio: 0.5 });
}

function remove(tree, id) {
    return tree ? replaceLeaf(tree, id, null) : null;
}

function splitRects(rect, wide, first, gap) {
    if (wide) {
        return [
            { x: rect.x, y: rect.y, width: first, height: rect.height },
            { x: rect.x + first + gap, y: rect.y, width: rect.width - first - gap, height: rect.height },
        ];
    }
    return [
        { x: rect.x, y: rect.y, width: rect.width, height: first },
        { x: rect.x, y: rect.y + first + gap, width: rect.width, height: rect.height - first - gap },
    ];
}

function halfCut(rect, wide, gap) {
    return Math.floor(((wide ? rect.width : rect.height) - gap) / 2);
}

function arrange(tree, area, gap) {
    const cells = [];
    function place(node, rect) {
        if (rect.width <= 0 || rect.height <= 0) {
            return false;
        }
        if (node.id !== undefined) {
            cells.push({ id: node.id, rect: rect });
            return true;
        }
        const wide = rect.width > rect.height;
        const [first, second] = splitRects(rect, wide, halfCut(rect, wide, gap), gap);
        return place(node.first, first) && place(node.second, second);
    }
    return !tree || place(tree, area) ? cells : null;
}

function fits(rect, minimum) {
    return (rect.width >= minimum.width || sameCoordinate(rect.width, minimum.width))
        && (rect.height >= minimum.height || sameCoordinate(rect.height, minimum.height));
}

function sameCoordinate(a, b) {
    return Number.isFinite(a) && Number.isFinite(b)
        && Math.abs(a - b) <= 1e-9 * Math.max(1, Math.abs(a), Math.abs(b));
}

function sameRect(a, b) {
    return sameCoordinate(a.x, b.x) && sameCoordinate(a.y, b.y)
        && sameCoordinate(a.width, b.width) && sameCoordinate(a.height, b.height);
}

function span(rect, wide) {
    return wide ? rect.width : rect.height;
}

function plannedSplit(first, second, wide, preferred, gap) {
    const a = first.minimum;
    const b = second.minimum;
    return {
        first: first, second: second, wide: wide, preferred: preferred,
        minimum: {
            width: wide ? a.width + b.width + gap : Math.max(a.width, b.width),
            height: wide ? Math.max(a.height, b.height) : a.height + b.height + gap,
        },
    };
}

function placeFitted(node, rect, gap, cells, scaleCut = false) {
    if (node.id !== undefined) {
        cells.push({ id: node.id, rect: rect });
        return;
    }
    const avail = span(rect, node.wide) - gap;
    const low = span(node.first.minimum, node.wide);
    const high = avail - span(node.second.minimum, node.wide);
    let preferred = node.preferred;
    if (scaleCut) {
        if (typeof node.ratio === "number" && Number.isFinite(node.ratio) && node.ratio > 0 && node.ratio < 1) {
            preferred = Math.floor(avail * node.ratio);
        } else {
            const oldAvail = node.rect ? span(node.rect, node.wide) - gap : 0;
            if (oldAvail > 0) {
                preferred = Math.floor(node.preferred * avail / oldAvail);
            }
        }
    }
    const cut = Math.max(low, Math.min(preferred, high));
    const [first, second] = splitRects(rect, node.wide, cut, gap);
    placeFitted(node.first, first, gap, cells, scaleCut);
    placeFitted(node.second, second, gap, cells, scaleCut);
}

function describeRoute(tree, currentCells, focusedId, area, gap, minimumFor) {
    const route = [];
    let index = 0;
    // Preserve the geometry of siblings outside the first ancestor that can absorb the split.
    function describe(node) {
        const start = index;
        if (node.id !== undefined) {
            const cell = currentCells[index++];
            if (!cell || cell.id !== node.id) {
                return null;
            }
            const { id, rect } = cell;
            const minimum = minimumFor(id);
            if (!minimum || !Number.isFinite(minimum.width) || !Number.isFinite(minimum.height)) {
                return null;
            }
            const leaf = { id: id, rect: rect, minimum: minimum, start: start, end: index };
            if (id === focusedId) {
                route.push({ node: leaf });
            }
            return leaf;
        }
        const before = route.length;
        const first = describe(node.first);
        const focusInFirst = route.length !== before;
        const second = describe(node.second);
        if (!first || !second) {
            return null;
        }
        const a = first.rect;
        const b = second.rect;
        const wide = b.x > a.x;
        const split = plannedSplit(first, second, wide, span(a, wide), gap);
        if (typeof node.ratio === "number" && Number.isFinite(node.ratio) && node.ratio > 0 && node.ratio < 1) {
            split.ratio = node.ratio;
        }
        split.rect = wide
            ? { x: a.x, y: a.y, width: a.width + gap + b.width, height: a.height }
            : { x: a.x, y: a.y, width: a.width, height: a.height + gap + b.height };
        const [expectedFirst, expectedSecond] = splitRects(split.rect, wide, split.preferred, gap);
        if (!sameRect(a, expectedFirst) || !sameRect(b, expectedSecond)) {
            return null;
        }
        split.start = start;
        split.end = index;
        if (route.length !== before) {
            route.push({ node: split, focusInFirst: focusInFirst });
        }
        return split;
    }
    const root = describe(tree);
    return root && index === currentCells.length && sameRect(root.rect, area) && route.length
        ? route : null;
}

function planInsertion(tree, currentCells, focusedId, newId, area, gap, minimumFor) {
    const nextTree = insert(tree, focusedId, newId);
    if (!nextTree) {
        return null;
    }
    const minima = new Map();
    for (const { id } of currentCells.concat({ id: newId })) {
        const minimum = minimumFor(id);
        if (!minimum || !Number.isFinite(minimum.width) || !Number.isFinite(minimum.height)) {
            return null;
        }
        minima.set(id, {
            width: Math.max(1, minimum.width),
            height: Math.max(1, minimum.height),
        });
    }
    const incoming = { id: newId, minimum: minima.get(newId) };
    if (!tree) {
        return currentCells.length === 0 && fits(area, incoming.minimum)
            ? { tree: nextTree, cells: [{ id: newId, rect: area }] } : null;
    }
    const route = describeRoute(tree, currentCells, focusedId, area, gap, id => minima.get(id));
    if (!route) {
        return null;
    }
    const focus = route[0].node;
    const wide = focus.rect.width > focus.rect.height;
    let candidates = [wide, !wide].map(axis =>
        plannedSplit(focus, incoming, axis, halfCut(focus.rect, axis, gap), gap));

    for (let i = 0; i < route.length; i++) {
        const { node, focusInFirst } = route[i];
        if (i > 0) {
            candidates = candidates.map(candidate => plannedSplit(
                focusInFirst ? candidate : node.first,
                focusInFirst ? node.second : candidate, node.wide, node.preferred, gap));
        }
        for (const candidate of candidates) {
            if (!fits(node.rect, candidate.minimum)) {
                continue;
            }
            const replacement = [];
            placeFitted(candidate, node.rect, gap, replacement);
            const cells = currentCells.slice(0, node.start).concat(replacement, currentCells.slice(node.end));
            if (cells.every(({ id, rect }) => fits(rect, minima.get(id)))) {
                return { tree: nextTree, cells: cells };
            }
        }
    }
    return null;
}

function planRemoval(tree, currentCells, id, area, gap, minimumFor) {
    if (!tree) {
        return null;
    }
    const route = describeRoute(tree, currentCells, id, area, gap, minimumFor);
    if (!route) {
        return null;
    }
    if (route.length === 1) {
        return { tree: null, cells: [] };
    }
    const { node, focusInFirst } = route[1];
    const sibling = focusInFirst ? node.second : node.first;
    if (!fits(node.rect, sibling.minimum)) {
        return null;
    }
    const replacement = [];
    // Scale nested split cuts proportionally as the surviving subtree expands into node.rect
    // so removing an outer window does not pin inner tiles at stale half-screen pixel offsets.
    placeFitted(sibling, node.rect, gap, replacement, true);
    const cells = currentCells.slice(0, node.start).concat(replacement, currentCells.slice(node.end));
    if (!cells.every(cell => fits(cell.rect, minimumFor(cell.id) ?? { width: Infinity, height: Infinity }))) {
        return null;
    }
    return { tree: remove(tree, id), cells: cells };
}

function resizeCells(tree, currentCells, oldArea, area, gap, minimumFor) {
    if (!tree) {
        return [];
    }
    const route = describeRoute(tree, currentCells, currentCells[0]?.id, oldArea, gap, minimumFor);
    const root = route?.[route.length - 1].node;
    if (!root) {
        return null;
    }
    function refitNode(node, rect) {
        if (node.id !== undefined) {
            return fits(rect, node.minimum) ? [{ id: node.id, rect: rect }] : null;
        }
        const preferredAxis = rect.width > rect.height;
        for (const wide of [preferredAxis, !preferredAxis]) {
            const avail = span(rect, wide) - gap;
            if (avail < 2) {
                continue;
            }
            const oldAvail = span(node.rect, wide) - gap;
            const hasRatio = typeof node.ratio === "number" && Number.isFinite(node.ratio)
                && node.ratio > 0 && node.ratio < 1;
            const baseCut = wide === node.wide && hasRatio
                ? Math.floor(avail * node.ratio)
                : wide === node.wide && oldAvail > 0
                    ? Math.floor(node.preferred * avail / oldAvail)
                    : halfCut(rect, wide, gap);
            const low = span(node.first.minimum, wide);
            const high = avail - span(node.second.minimum, wide);
            const cuts = [];
            if (low <= high) {
                cuts.push(Math.max(low, Math.min(baseCut, high)));
            }
            cuts.push(baseCut, low, high);
            const tried = [];
            for (const raw of cuts) {
                if (!Number.isFinite(raw) || raw < 1 || raw >= avail || tried.includes(raw)) {
                    continue;
                }
                tried.push(raw);
                const [firstRect, secondRect] = splitRects(rect, wide, raw, gap);
                const left = refitNode(node.first, firstRect);
                if (!left) {
                    continue;
                }
                const right = refitNode(node.second, secondRect);
                if (right) {
                    return left.concat(right);
                }
            }
        }
        return null;
    }
    return refitNode(root, area);
}

function planEntry(ids, focusedId, area, gap, minimumFor) {
    const ordered = ids.includes(focusedId)
        ? [focusedId, ...ids.filter(id => id !== focusedId)] : ids;
    let plan = { tree: null, cells: [] };
    let previous = null;
    for (const id of ordered) {
        plan = planInsertion(plan.tree, plan.cells, previous, id, area, gap, minimumFor);
        if (!plan) {
            return null;
        }
        previous = id;
    }
    return plan;
}

function overflowDesktop(desktops, sourceId, output, minimum) {
    const source = desktops.findIndex(desktop => desktop.id === sourceId);
    if (source < 0) {
        return null;
    }
    for (let offset = 1; offset < desktops.length; offset++) {
        const desktop = desktops[(source + offset) % desktops.length];
        if (desktop.mode === "dwindle" && desktop.output === output && desktop.empty
                && fits(desktop.area, minimum)) {
            return desktop.id;
        }
    }
    return null;
}

// Return a new tree with leaves idA and idB swapped, preserving split structure.
function swapIds(tree, idA, idB) {
    if (!tree || idA === idB || !contains(tree, idA) || !contains(tree, idB)) {
        return null;
    }
    function swap(node) {
        if (node.id !== undefined) {
            if (node.id === idA) {
                return { id: idB };
            }
            if (node.id === idB) {
                return { id: idA };
            }
            return node;
        }
        const next = { first: swap(node.first), second: swap(node.second) };
        if (typeof node.ratio === "number" && Number.isFinite(node.ratio) && node.ratio > 0 && node.ratio < 1) {
            next.ratio = node.ratio;
        }
        return next;
    }
    return swap(tree);
}

// Leaf ids in the immediate sibling subtree of `id`, in tree order (used for focus-on-close).
function siblingIds(tree, id) {
    if (!tree || tree.id !== undefined) {
        return [];
    }
    function collect(node, out) {
        if (!node) {
            return out;
        }
        if (node.id !== undefined) {
            out.push(node.id);
            return out;
        }
        collect(node.first, out);
        collect(node.second, out);
        return out;
    }
    function find(node) {
        if (!node || node.id !== undefined) {
            return null;
        }
        if (node.first && node.first.id === id) {
            return collect(node.second, []);
        }
        if (node.second && node.second.id === id) {
            return collect(node.first, []);
        }
        return find(node.first) || find(node.second);
    }
    return find(tree) || [];
}
