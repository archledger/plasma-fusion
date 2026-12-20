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
    readonly property var keys: Favorites.readFavorites(Instances.favoriteOutputs)
    property string message: ""
    signal confirmed(string label)
    signal showSound()

    property var target: null
    property bool accepted: false
    property int generation: 0
    readonly property QtObject life: QtObject { property bool alive: true }
    Component.onDestruction: life.alive = false

    Instantiator {
        id: rows
        model: selector.outputs
        delegate: QtObject {
            required property var model
            readonly property var device: model.PulseObject ?? model.modelData
        }
        onObjectRemoved: Qt.callLater(selector.check)
        onObjectAdded: Qt.callLater(selector.check)
    }

    function devices(): var {
        const live = [];
        for (let i = 0; i < rows.count; ++i) {
            const row = rows.objectAt(i);
            if (row && row.device) {
                live.push(row.device);
            }
        }
        return live;
    }

    function toggle(device: var): void {
        const updated = Favorites.toggleFavorite(keys, Favorites.outputKey(device));
        if (updated === keys) {
            message = i18nc("@info:status", "Remove a favorite before adding another output.");
            return;
        }
        Instances.saveFavoriteOutputs(JSON.stringify(updated));
        message = "";
    }

    function finish(success: bool): void {
        deadline.stop();
        ++generation;
        target = null;
        Instances.outputSwitchOwner = null;
        if (success) {
            confirmed(Favorites.outputLabel(current));
        } else {
            message = i18nc("@info:status", "Could not confirm the switch. Choose an output below.");
            showSound();
        }
    }

    function check(): void {
        if (Instances.outputSwitchOwner !== selector) {
            return;
        }
        const live = Favorites.uniqueOutput(devices(), target.key);
        if (!live || live !== target.device || live.name !== target.name) {
            finish(false);
        } else if (accepted && current === target.device) {
            finish(true);
        }
    }

    onCurrentChanged: Qt.callLater(check)
    Timer {
        id: deadline
        interval: 3000
        onTriggered: selector.finish(false)
    }

    function cycle(): void {
        if (Instances.outputSwitchOwner) {
            return;
        }
        const next = Favorites.nextOutput(keys, devices(), current);
        if (!next || !execService) {
            message = !keys.length ? i18nc("@info:status", "Star outputs to cycle between them.")
                : i18nc("@info:status", "No other favorite could be selected. Check the connected outputs.");
            showSound();
            return;
        }
        message = "";
        target = { device: next, key: Favorites.outputKey(next), name: next.name };
        accepted = false;
        Instances.outputSwitchOwner = selector;
        const token = life;
        const request = ++generation;
        deadline.restart();
        execService.run(Favorites.switchCommand(next), code => {
            if (!token || !token.alive || selector.generation !== request) {
                return;
            }
            if (code !== 0) {
                selector.finish(false);
            } else {
                selector.accepted = true;
                selector.check();
            }
        });
    }
}
