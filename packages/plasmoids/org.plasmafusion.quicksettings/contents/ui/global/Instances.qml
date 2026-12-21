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

    // Presentation and the clipboard views (docs/parts/shell-quicksettings.md, "Presentation
    // Privacy Curtain"). A session belongs to the whole desktop, but the helper answers only the
    // widget that asked, so every bar keeps one answer here.
    // The opt-out is this computer's own, in a file outside the panel layouts and the exports. A
    // missing or unreadable value keeps it on.
    readonly property Core.Settings privacySettings: Core.Settings {
        location: Core.StandardPaths.writableLocation(Core.StandardPaths.GenericConfigLocation)
                  + "/plasmafusion-privacy.ini"
    }
    property bool hideClipboardPreviews:
        privacySettings.value("hideClipboardPreviews", true) !== false
    // The last answer showed Presentation off. It starts false: until the helper has answered, the
    // session is not known to be off.
    property bool presentationOffConfirmed: false
    // The last readable answer showed a session on (also one only partly applied, or not fully
    // ended).
    property bool presentationOn: false
    // Every request of every bar and every change takes the next number. An answer counts only
    // while nothing newer came after it, or it describes a state that is already past.
    property int presentationOrder: 0
    property int presentationApplied: 0
    // True while a session is on, is being started, or is not known to be off.
    readonly property bool clipboardProtected: hideClipboardPreviews && !presentationOffConfirmed
    // The protection periods so far. A view that was revealed belongs to the period of its reveal.
    property int clipboardProtection: 0
    onClipboardProtectedChanged: if (clipboardProtected) ++clipboardProtection

    function setHideClipboardPreviews(on: bool): void {
        privacySettings.setValue("hideClipboardPreviews", on);
        privacySettings.sync();
        hideClipboardPreviews = on;
    }
    // Before a request that may start Presentation: every bar's view covers at once, and a reveal
    // given while the state was uncertain ends with the period it belongs to.
    function clipboardProtectionStarted(): void {
        const wasProtected = clipboardProtected;
        presentationOffConfirmed = false;
        presentationApplied = ++presentationOrder;
        if (wasProtected) {
            ++clipboardProtection;
        }
    }
    // The answer to the request that took `order`. `known` is false when the helper could not read
    // its state: the session then stays uncertain, which is not off.
    function presentationAnswered(order: int, activating: bool, known: bool, active: bool): void {
        if (order <= presentationApplied) {
            return;
        }
        const wasProtected = clipboardProtected;
        presentationApplied = order;
        presentationOffConfirmed = known && !active;
        if (!known) {
            return;
        }
        // A session first seen by a request that did not ask for it was started elsewhere. A view
        // that was already covered because the state was uncertain gets a new period for it.
        if (active && !presentationOn && !activating && wasProtected) {
            ++clipboardProtection;
        }
        presentationOn = active;
    }
}
