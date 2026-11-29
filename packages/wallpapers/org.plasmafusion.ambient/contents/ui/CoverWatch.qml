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
    readonly property bool covered: coveringWindows > 0 && !KWindowSystem.showingDesktop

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
    }
}
