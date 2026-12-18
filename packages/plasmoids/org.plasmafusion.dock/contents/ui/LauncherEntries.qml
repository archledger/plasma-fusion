/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtQuick

import org.plasmafusion.launcherentry 1.0 as LauncherEntry

// Live com.canonical.Unity.LauncherEntry.Update state from the compiled QML module
// (packages/launcherentry-cpp): Chrome/Chromium/Brave/Edge download progress rings and
// Electron/Discord/Slack/PWA unread badges. main.qml loads this file through a Loader so the dock
// still loads cleanly when plasma-fusion-launcherentry is not installed
// (tools/tests/packages/qml-imports.sh).
QtObject {
    id: launcherEntriesSource

    readonly property LauncherEntry.LauncherEntryMonitor monitor: LauncherEntry.LauncherEntryMonitor {}
    readonly property var entries: monitor.entries
    readonly property bool active: monitor.active
}
