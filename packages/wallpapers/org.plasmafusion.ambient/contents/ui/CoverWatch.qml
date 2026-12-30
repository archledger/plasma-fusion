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
        const lefts = new Map();
        const tops = new Map();
        function indexEdge(edges, at, start, end) {
            if (!edges.has(at)) {
                edges.set(at, []);
            }
            edges.get(at).push({ start, end });
        }
        for (let i = 0; i < windowStates.count; ++i) {
            const w = windowStates.objectAt(i) as WindowState;
            const r = w?.frame;
            if (!r || !(r.width > 0 && r.height > 0)) {
                return false;
            }
            frames.push(r);
            x1 = Math.min(x1, r.x);
            y1 = Math.min(y1, r.y);
            x2 = Math.max(x2, r.x + r.width);
            y2 = Math.max(y2, r.y + r.height);
            indexEdge(lefts, r.x, r.y, r.y + r.height);
            indexEdge(tops, r.y, r.x, r.x + r.width);
        }
        function end(edge, limit, starts, low, high) {
            if (edge >= limit - 1) {
                return limit;
            }
            // Only bridge to a neighbor along this edge. The task model rounds
            // fractional coordinates, so a flush seam or an 8 px gap can vary by 1.
            for (const gap of [0, 1, 8, 7, 9]) {
                const spans = starts.get(edge + gap);
                if (spans?.some(span => span.start < high && span.end > low)) {
                    return edge + gap;
                }
            }
            return edge;
        }
        // Signed corners cancel at shared boundaries. A hole or overlap leaves
        // a nonzero count, even if the total area happens to match.
        const corners = {};
        function add(x, y, amount) {
            const key = x + "," + y;
            corners[key] = (corners[key] || 0) + amount;
        }
        function mark(left, top, right, bottom, sign) {
            add(left, top, sign);
            add(right, top, -sign);
            add(left, bottom, -sign);
            add(right, bottom, sign);
        }
        mark(x1, y1, x2, y2, -1);
        for (const r of frames) {
            const left = r.x <= x1 + 1 ? x1 : r.x;
            const top = r.y <= y1 + 1 ? y1 : r.y;
            const right = end(r.x + r.width, x2, lefts, r.y, r.y + r.height);
            const bottom = end(r.y + r.height, y2, tops, r.x, r.x + r.width);
            if (right <= left || bottom <= top) {
                return false;
            }
            mark(left, top, right, bottom, 1);
        }
        return Object.values(corners).every(value => value === 0);
    }
}
