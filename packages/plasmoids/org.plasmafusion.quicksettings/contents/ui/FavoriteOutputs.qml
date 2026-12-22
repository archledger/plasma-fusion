// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import "global"
import "../code/audio-favorites.js" as Favorites

Item {
    id: selector
    visible: false
    required property var current
    required property var outputs
    required property var execService
    property var cardModel: null
    property int unavailablePort: -1
    readonly property var keys: Favorites.readFavorites(Instances.favoriteOutputs)
    readonly property bool full: keys.length >= Favorites.MAX_FAVORITES
    // Saved favorites without an output in the list, which Sound cannot show as rows. An empty
    // list can mean the audio server is not ready, so it offers none.
    property var unavailable: []
    onKeysChanged: Qt.callLater(refreshUnavailable)
    property string message: ""
    signal confirmed(string label)
    signal showSound()

    property var target: null
    property bool accepted: false
    property int generation: 0
    readonly property QtObject life: QtObject { property bool alive: true }
    Component.onDestruction: life.alive = false

    component AudioObject: QtObject {
        required property var model
        readonly property var device: model.PulseObject ?? model.modelData
    }
    Instantiator {
        id: rows
        model: selector.outputs
        delegate: AudioObject {}
        onObjectRemoved: Qt.callLater(selector.refresh)
        onObjectAdded: Qt.callLater(selector.refresh)
    }
    Instantiator {
        id: cardRows
        model: selector.cardModel
        delegate: AudioObject {}
        onObjectRemoved: Qt.callLater(selector.refresh)
        onObjectAdded: Qt.callLater(selector.refresh)
    }

    function objects(source): var {
        const live = [];
        for (let i = 0; i < source.count; ++i) {
            const row = source.objectAt(i);
            if (row && row.device) {
                live.push(row.device);
            }
        }
        return live;
    }

    function devices(): var { return objects(rows); }

    function keyFor(device: var): string {
        return Favorites.outputKey(device, objects(cardRows));
    }

    // The key a star saves, or "" while the output's card is loading.
    function starKeyFor(device: var): string {
        return Favorites.starKey(device, objects(cardRows));
    }

    function refreshUnavailable(): void {
        const live = devices();
        unavailable = live.length ? Favorites.unavailableFavorites(keys, live, objects(cardRows)) : [];
    }

    function refresh(): void {
        check();
        refreshUnavailable();
    }

    // Removes offered favorites that are still missing; outputs that came back keep their place.
    function removeUnavailable(offered: var): void {
        refreshUnavailable();
        const removed = unavailable.filter(key => offered.includes(key));
        if (removed.length) {
            Instances.saveFavoriteOutputs(JSON.stringify(keys.filter(key => !removed.includes(key))));
        }
        message = removed.length
            ? i18ncp("@info:status", "Removed %1 unavailable favorite.",
                     "Removed %1 unavailable favorites.", removed.length)
            : i18nc("@info:status", "The outputs changed, so no favorites were removed.");
    }

    function toggle(device: var): void {
        const key = starKeyFor(device);
        if (!key) {
            return;
        }
        const updated = Favorites.toggleFavorite(keys, key);
        if (updated === keys) {
            message = i18nc("@info:status", "Remove a favorite before adding another output.");
            return;
        }
        Instances.saveFavoriteOutputs(JSON.stringify(updated));
        message = "";
    }

    function finish(success: bool, commandPending: bool): void {
        // A lost route cancels confirmation immediately, but pactl can still change the default.
        if (!commandPending) {
            deadline.stop();
            ++generation;
            Instances.outputSwitchOwner = null;
        }
        if (!target) {
            return;
        }
        target = null;
        if (success) {
            ++Instances.outputSwitchSequence;
            confirmed(Favorites.outputLabel(current, objects(cardRows)));
        } else {
            message = i18nc("@info:status", "Could not confirm the switch. Choose an output below.");
            showSound();
        }
    }

    function check(): void {
        if (!target || Instances.outputSwitchOwner !== selector) {
            return;
        }
        const live = Favorites.uniqueOutput(devices(), target.key, objects(cardRows));
        if (!live || live !== target.device || live.name !== target.name || !targetConnected) {
            finish(false, !accepted);
        } else if (accepted && current === target.device) {
            finish(true, false);
        }
    }

    onCurrentChanged: Qt.callLater(check)
    readonly property bool targetConnected: !!target && Favorites.connected(target.device, unavailablePort)
    onTargetConnectedChanged: Qt.callLater(check)
    Timer {
        id: deadline
        interval: 3000
        onTriggered: selector.finish(false, false)
    }

    function cycle(): void {
        if (Instances.outputSwitchOwner) {
            return;
        }
        const next = Favorites.nextOutput(keys, devices(), current, objects(cardRows), unavailablePort);
        if (!next || !execService) {
            message = !keys.length ? i18nc("@info:status", "Star outputs to cycle between them.")
                : i18nc("@info:status", "No other favorite could be selected. Check the connected outputs.");
            showSound();
            return;
        }
        message = "";
        target = { device: next, key: keyFor(next), name: next.name };
        accepted = false;
        Instances.outputSwitchOwner = selector;
        const token = life;
        const request = ++generation;
        deadline.restart();
        execService.run(Favorites.switchCommand(next), code => {
            if (!token || !token.alive || selector.generation !== request) {
                return;
            }
            if (code !== 0 || !selector.target) {
                selector.finish(false, false);
            } else {
                selector.accepted = true;
                selector.check();
            }
        });
    }
}
