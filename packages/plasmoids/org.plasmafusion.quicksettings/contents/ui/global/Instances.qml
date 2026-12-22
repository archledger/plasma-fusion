// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma Singleton

import QtQuick
import QtCore as Core

import "../../code/clipboard.js" as Clip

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
    // The opt-out is this computer's own, in a file outside the panel layouts and the exports. It
    // is the boolean in the process that wrote it and the text "false" in one that loads the file,
    // so clipboard.js reads it; anything else keeps it on.
    readonly property Core.Settings privacySettings: Core.Settings {
        location: Core.StandardPaths.writableLocation(Core.StandardPaths.GenericConfigLocation)
                  + "/plasmafusion-privacy.ini"
    }
    property bool hideClipboardPreviews:
        Clip.hidePreviewsFromSetting(privacySettings.value("hideClipboardPreviews", true))
    // A helper that can start Presentation must keep its source and its callback when
    // the requesting bar goes away. Load the runner once, when the first backend starts.
    readonly property Loader presentationExec: Loader {
        active: false
        asynchronous: true
        source: "../services/Exec.qml"
    }
    // The last answer showed Presentation off. It starts false: until the helper has answered, the
    // session is not known to be off.
    property bool presentationOffConfirmed: false
    // The helper's name for the session last seen, empty for none and when it gives none.
    property string presentationSession: ""
    // Every request of every bar and every change takes the next number. An answer counts only
    // while nothing newer came after it, or it describes a state that is already past.
    property int presentationOrder: 0
    property int presentationApplied: 0
    // Starts asked for on any bar that have not answered. The helper may carry a request out in
    // another order than the bars made them, so while one is on its way no check can show Off.
    property int presentationStarting: 0
    // The requests on their way, by number: whether a start was already on its way when the
    // request was made, and whether the request may start Presentation itself.
    property var presentationPending: ({})
    // True while a session is on, is being started, or is not known to be off.
    readonly property bool clipboardProtected: hideClipboardPreviews && !presentationOffConfirmed
    // The protection periods so far. A view that was revealed belongs to the period of its reveal.
    property int clipboardProtection: 0
    onClipboardProtectedChanged: if (clipboardProtected) ++clipboardProtection

    // Changes the preference only while Presentation is known to be off. Says whether it did.
    function setHideClipboardPreviews(on: bool): bool {
        if (!presentationOffConfirmed) {
            return false;
        }
        privacySettings.setValue("hideClipboardPreviews", on);
        privacySettings.sync();
        hideClipboardPreviews = on;
        return true;
    }
    // A widget asks the helper. One that may start Presentation covers every bar first, and a
    // reveal given while the state was uncertain ends with the period it belongs to. The result
    // is the request's number, for its answer.
    function presentationRequested(activating: bool, receiver: QtObject): int {
        const afterStart = presentationStarting > 0;
        const wasProtected = clipboardProtected;
        if (activating) {
            ++presentationStarting;
            presentationOffConfirmed = false;
            // What was asked before may describe the state before this start.
            presentationApplied = ++presentationOrder;
            if (wasProtected) {
                ++clipboardProtection;
            }
        }
        const order = ++presentationOrder;
        presentationPending[order] = { activating: activating, afterStart: afterStart, receiver: receiver };
        return order;
    }

    // The callback belongs to this singleton too. After the bar leaves, completion ends
    // the wait but a fresh check must still confirm Off before previews can appear.
    function dispatchPresentation(order: int, runner: var, command: string, shortcut: bool): void {
        runner.run(command, (code, output) => {
            const request = presentationPending[order];
            if (request && request.receiver) {
                request.receiver.finish(code, output, shortcut);
            } else {
                presentationAnswered(order, false, false, "");
            }
        });
    }

    // The answer to the request that took `order`. `known` is false when the helper could not read
    // its state: the session then stays uncertain, which is not off. `session` is the helper's
    // name for the session, empty when it gives none.
    function presentationAnswered(order: int, known: bool, active: bool, session: string): void {
        const request = presentationPending[order];
        if (!request) {
            return;
        }
        delete presentationPending[order];
        if (request.activating) {
            --presentationStarting;
        }
        // Made or answered while a start was on its way, the answer may describe the state before
        // that start, so it cannot show Off.
        if (request.afterStart || presentationStarting > 0) {
            return;
        }
        if (order <= presentationApplied) {
            return;
        }
        presentationApplied = order;
        const wasProtected = clipboardProtected;
        presentationOffConfirmed = known && !active;
        if (!known) {
            return;
        }
        if (!active) {
            presentationSession = "";
            return;
        }
        // A session other than the one last seen is a new period, also when no Off was seen in
        // between. Without a name it cannot vouch for the same session. A request that may have
        // started Presentation opened a period already.
        const same = session !== "" && session === presentationSession;
        presentationSession = session;
        if (!request.activating && !same && wasProtected) {
            ++clipboardProtection;
        }
    }
    // Disconnect a superseded or destroyed controller without losing track of its start.
    function presentationAbandoned(order: int): void {
        const request = presentationPending[order];
        if (request && request.activating) {
            request.receiver = null;
        } else {
            delete presentationPending[order];
        }
    }
}
