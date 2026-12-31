/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Whether a window covers this screen's desktop: a maximized or full-screen window on the current
    virtual desktop and activity of this screen, not minimized, and not hidden by "Show desktop".
    The same rule as the system card's sensor pause (org.plasmafusion.systemcard main.qml), with the
    windows the stock panel's touchingWindow model counts (plasma-desktop Panel.qml).

    A wallpaper has no containment API of its own (libplasma WallpaperItem: pluginName,
    configuration, contextualActions, loading, accentColor), so the screen comes from Qt's Screen
    attached property: the wallpaper lives in the desktop view of exactly one screen, and
    Screen.virtualX/virtualY/width/height is that QScreen's geometry, the same rectangle
    Containment.screenGeometry reports.

    Loaded through a Loader from main.qml: if org.kde.taskmanager or org.kde.kwindowsystem is
    missing, the Loader fails and the wallpaper simply never counts as covered. `windows` can be
    replaced by any model with IsMaximized / IsFullScreen roles, which is how the test drives it.
*/
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import org.kde.kwindowsystem
import org.kde.taskmanager as TaskManager

Item {
    id: watch

    property var windows: screenWindows
    property int coveringWindows: 0
    // "Show desktop" hides every window without minimizing it.
    property bool showingDesktop: KWindowSystem.showingDesktop
    readonly property bool covered: coveringWindows > 0 && !showingDesktop

    // TasksModel has no opacity role. Keep motion through translucent tiles and narrow gaps.
    property bool trackTiles: false
    property rect workArea
    property bool tiled: false
    readonly property real videoRate: tiled && !showingDesktop ? 0.25 : 1
    onWorkAreaChanged: scheduleTiles()
    onTrackTilesChanged: scheduleTiles()

    TaskManager.ActivityInfo {
        id: activityInfo
    }
    TaskManager.TasksModel {
        id: screenWindows
        filterByCurrentVirtualDesktop: true
        filterByActivity: true
        filterByScreen: true
        filterMinimized: true
        filterHidden: true
        groupMode: TaskManager.TasksModel.GroupDisabled
        sortMode: TaskManager.TasksModel.SortDisabled
        screenGeometry: Qt.rect(watch.Screen.virtualX, watch.Screen.virtualY,
                                watch.Screen.width, watch.Screen.height)
        activity: activityInfo.currentActivity
    }

    component WindowState: QtObject {
        required property var model
        readonly property bool covers: model.IsMaximized === true || model.IsFullScreen === true
        readonly property var frame: watch.trackTiles ? model.Geometry : null
        onFrameChanged: watch.scheduleTiles()
        onCoversChanged: Qt.callLater(watch.countCovering)
    }
    Instantiator {
        id: windowStates
        model: watch.windows
        delegate: WindowState {}
        onObjectAdded: Qt.callLater(watch.countCovering)
        onObjectRemoved: Qt.callLater(watch.countCovering)
    }
    function countCovering(): void {
        let n = 0;
        for (let i = 0; i < windowStates.count; ++i) {
            const w = windowStates.objectAt(i) as WindowState;
            if (w && w.covers) {
                ++n;
            }
        }
        coveringWindows = n;
        scheduleTiles();
    }

    // Resume immediately during a drag. Only inspect the layout once geometry settles.
    function scheduleTiles(): void {
        tiled = false;
        if (trackTiles && !coveringWindows && windowStates.count >= 2) {
            settle.restart();
        } else {
            settle.stop();
        }
    }
    Timer {
        id: settle
        interval: 150
        onTriggered: watch.tiled = watch.fillsArea()
    }

    // Include any area tiled behind a dodging panel. A shorter neighbor can
    // leave that part of the desktop visible when the panel gets out of the way.
    function fillsArea(): bool {
        const area = workArea;
        if (!(area.width > 0 && area.height > 0)) {
            return false;
        }
        const frames = [];
        let x1 = area.x, y1 = area.y;
        let x2 = area.x + area.width, y2 = area.y + area.height;
        const xs = new Set();
        const ys = new Set();
        for (let i = 0; i < windowStates.count; ++i) {
            const w = windowStates.objectAt(i) as WindowState;
            const r = w?.frame;
            if (!r || !(r.width > 0 && r.height > 0)) {
                return false;
            }
            const right = r.x + r.width, bottom = r.y + r.height;
            frames.push({ left: r.x, top: r.y, right, bottom });
            x1 = Math.min(x1, r.x);
            y1 = Math.min(y1, r.y);
            x2 = Math.max(x2, right);
            y2 = Math.max(y2, bottom);
            xs.add(r.x);
            xs.add(right);
            ys.add(r.y);
            ys.add(bottom);
        }
        // Coverage is constant between frame edges, regardless of screen resolution.
        xs.add(x1);
        xs.add(x2);
        ys.add(y1);
        ys.add(y2);
        const columns = Array.from(xs).sort((a, b) => a - b);
        const rows = Array.from(ys).sort((a, b) => a - b);
        const width = columns.length - 1, height = rows.length - 1;
        const cells = new Array(width * height).fill(null);
        for (const r of frames) {
            const left = columns.indexOf(r.left);
            for (let y = rows.indexOf(r.top); rows[y] < r.bottom; ++y) {
                for (let x = left; columns[x] < r.right; ++x) {
                    const index = y * width + x;
                    if (cells[index]) {
                        return false;
                    }
                    cells[index] = r;
                }
            }
        }
        function seam(gap) {
            return (gap >= 0 && gap <= 1) || (gap >= 7 && gap <= 9);
        }
        function faces(above, below) {
            return above.left < below.right && below.left < above.right
                && seam(below.top - above.bottom);
        }
        function bridge(grid, horizontal, pairs) {
            const edges = horizontal ? columns : rows;
            const lines = horizontal ? height : width;
            const step = horizontal ? 1 : width;
            const end = edges.length - 1;
            for (let line = 0; line < lines; ++line) {
                const base = horizontal ? line * width : line;
                let start = 0;
                for (let i = 0; i <= end; ++i) {
                    if (i < end && !grid[base + i * step]) {
                        continue;
                    }
                    const gap = edges[i] - edges[start];
                    const internal = start > 0 && i < end;
                    if (internal ? seam(gap) : gap <= 1) {
                        // Record each facing pair once, including flush edges that
                        // have no empty cell to mark.
                        if (pairs && internal) {
                            const west = grid[base + start - 1];
                            const east = grid[base + i];
                            if (west !== east && rows[line] === Math.max(west.top, east.top)) {
                                pairs.push({ west, east, start, end: i });
                            }
                        }
                        for (let j = start; j < i; ++j) {
                            grid[base + j * step] = true;
                        }
                    }
                    start = i + 1;
                }
            }
        }
        // Staggered splits can make a crossing look wider than either seam.
        // Separate groups on the same screen can need opposite orders.
        const horizontalFirst = cells.slice();
        const pairs = [];
        bridge(horizontalFirst, true, pairs);
        bridge(horizontalFirst, false);
        if (horizontalFirst.indexOf(null) < 0) {
            return true;
        }
        bridge(cells, false);
        bridge(cells, true);
        if (cells.indexOf(null) < 0) {
            return true;
        }
        // The four original gaps must share a point, possibly just an endpoint.
        // Include the ends of both seams without using them as new neighbors.
        for (const a of pairs) {
            for (const b of pairs) {
                if (Math.max(a.start, b.start) > Math.min(a.end, b.end)
                        || Math.max(a.west.bottom, a.east.bottom) > Math.min(b.west.top, b.east.top)
                        || !faces(a.west, b.west) || !faces(a.east, b.east)) {
                    continue;
                }
                const top = Math.min(a.west.bottom, a.east.bottom);
                const bottom = Math.max(b.west.top, b.east.top);
                const left = Math.min(a.start, b.start), right = Math.max(a.end, b.end);
                for (let y = rows.indexOf(top); rows[y] < bottom; ++y) {
                    cells.fill(true, y * width + left, y * width + right);
                }
            }
        }
        return cells.every((filled, i) => filled || horizontalFirst[i]);
    }
}
