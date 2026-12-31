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
        // At a T junction each neighbor can round the same seam differently.
        // Between consecutive frame edges the set of neighbors is constant.
        function seam(gap) {
            return gap <= 1 || (gap >= 7 && gap <= 9);
        }
        xs.add(x1);
        xs.add(x2);
        const columns = Array.from(xs).sort((a, b) => a - b);
        const rows = Array.from(ys).sort((a, b) => a - b);
        const bottoms = new Array(columns.length - 1).fill(y1);
        frames.sort((a, b) => a.left - b.left);
        for (let i = 0; i + 1 < rows.length; ++i) {
            const top = rows[i];
            let column = 0;
            let previous = x1;
            for (const r of frames) {
                if (r.top > top || r.bottom <= top) {
                    continue;
                }
                if (r.left < previous) {
                    return false;
                }
                // Leave wider breaks for the vertical check: a row may cross
                // the gap between two stacked windows beside a full-height tile.
                const gap = r.left - previous;
                if (previous === x1 ? gap > 1 : !seam(gap)) {
                    while (columns[column] < r.left) {
                        ++column;
                    }
                }
                const end = x2 - r.right <= 1 ? x2 : r.right;
                while (columns[column] < end) {
                    const bottom = bottoms[column];
                    if (bottom === y1 ? top - bottom > 1 : !seam(top - bottom)) {
                        return false;
                    }
                    bottoms[column++] = rows[i + 1];
                }
                previous = r.right;
            }
        }
        return bottoms.every(bottom => y2 - bottom <= 1);
    }
}
