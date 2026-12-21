// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma Singleton

import QtQuick
import QtCore as Core

// Every quick settings widget of this plasmashell (one per top bar: each screen's bar has one,
// owner decision 2026-10-09). The widgets share this object (plasmashell loads all applets into one
// QML engine, as the stock notifications applet's Globals relies on), so they can tell which of
// them does a job once for the session: the `leader`, the widget on the lowest screen number (the
// primary screen is 0), else the first to come. When it goes, the next one takes over.
QtObject {
    // The widgets' root items (main.qml), in the order they came.
    property var items: []
    // Device identifiers belong to this computer, outside portable panel layouts.
    readonly property Core.Settings audioSettings: Core.Settings {
        location: Core.StandardPaths.writableLocation(Core.StandardPaths.GenericConfigLocation)
                  + "/plasmafusion-audio.ini"
    }
    property string favoriteOutputs: audioSettings.value("outputs", "[]")
    property QtObject outputSwitchOwner: null
    // Counts confirmed switches in every bar, so an older confirmation cannot announce after a
    // newer one.
    property int outputSwitchSequence: 0
    // A second bar can finish resolving its screen after the first switch has completed.
    // Keep more nonces than the 16 requests a settling bar can queue.
    property var outputRequests: []

    function claimOutputRequest(request: string): bool {
        if (outputRequests.includes(request)) {
            return false;
        }
        outputRequests = outputRequests.slice(-31).concat([request]);
        return true;
    }

    function saveFavoriteOutputs(value: string): void {
        audioSettings.setValue("outputs", value);
        audioSettings.sync();
        favoriteOutputs = value;
    }
    // A keep-awake request is on its way (KeepAwake.qml): the native monitor is shared by every
    // widget and keeps one pair of cookies, so one request at a time across all of them.
    property bool keepAwakePending: false
    // When a timed Keep awake ends (ms since the epoch; 0: until turned off), for every widget.
    property double keepAwakeUntil: 0
    // The hotspot runs (Network.qml): plasma-nm's handler follows only a hotspot it started (one it
    // found running when it was made stays "on" for it), so the widgets keep one state: set by a
    // new handler (it looks the connection up), by the one that starts, stops or sees the end of
    // the hotspot, and off by a widget's stop.
    property bool hotspotActive: false
    // A start request on its way, from any widget (Network.qml): until the hotspot has stayed up for
    // hotspotStartTimer, no widget sends another; and whether the last one failed.
    property bool hotspotStarting: false
    property bool hotspotFailedToStart: false
    readonly property Timer hotspotStartTimer: Timer {
        interval: 20000
        onTriggered: {
            if (!hotspotActive) {
                hotspotFailedToStart = true;
            }
            hotspotStarting = false;
        }
    }
    // The radios to bring back when airplane mode ends ({wifi, wwan, bluetooth}), whichever screen's
    // widget switches it off: plasma-nm's handlers each keep their own copy (Backend.qml).
    property var airplaneRestore: null
    // The last power profile other than Balanced the user chose in a widget (Backend.qml): the
    // Power mode tile's body goes back to it from Balanced, as GNOME's toggle does. For this
    // session only.
    property string lastPowerProfile: ""
    // The keep-awake request's one timeout (a widget's own timer could end another widget's request early).
    readonly property Timer keepAwakeTimeout: Timer {
        interval: 5000
        onTriggered: keepAwakePending = false
    }

    readonly property var leader: {
        let best = null;
        let bestRank = Infinity;
        for (let i = 0; i < items.length; ++i) {
            const screen = items[i].screenIndex;
            const rank = screen >= 0 ? screen : 1000 + i;
            if (rank < bestRank) {
                best = items[i];
                bestRank = rank;
            }
        }
        return best;
    }

    function adopt(item: var): void {
        if (items.indexOf(item) === -1) {
            items = items.concat([item]);
        }
    }
    function forget(item: var): void {
        items = items.filter(i => i !== item);
    }
    // The widget on the screen with this name (KWin's output name), or null.
    function onScreen(name: string): var {
        return name === "" ? null : items.find(i => i.screenName === name) ?? null;
    }
}
