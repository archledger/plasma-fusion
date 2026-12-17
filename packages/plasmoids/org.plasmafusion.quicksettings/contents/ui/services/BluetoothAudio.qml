// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import "../../code/bluetooth-audio.js" as BtAudio

// Tracks Bluetooth audio cards from plasma-pa's CardModel, exposes each device's active codec and
// A2DP lock state to BluetoothPage.qml, and (on the session leader) snaps locked devices back to
// their best available A2DP profile whenever an app or policy forces them into HSP/HFP.
Item {
    id: service

    // Bound by Backend.qml to audio.cardModel; stays null-safe without plasma-pa installed.
    property var cardModel: null
    // Optional Exec.qml handle for callers; per-device lock runs in-process with zero subprocesses.
    property var exec: null
    // Only the session leader enforces A2DP snap-back so multi-bar widgets never race.
    property bool leader: false
    property string lockedDevicesRaw: ""

    signal lockedDevicesRawChangedByUser(string nextRaw)

    readonly property var lockedDevices: BtAudio.parseLockedDevices(lockedDevicesRaw)
    // Incremented whenever cards, active profiles or lock state change so QML bindings calling
    // infoForDevice() re-evaluate reactively.
    property int revision: 0

    property var _snapHistory: Object.create(null)
    property var _inSnap: Object.create(null)
    property int _snapKeys: 0

    onCardModelChanged: service.revision += 1
    onLockedDevicesRawChanged: {
        service.revision += 1;
        if (service.leader) {
            Qt.callLater(service._enforceAllLocked);
        }
    }
    onLeaderChanged: {
        if (service.leader) {
            Qt.callLater(service._enforceAllLocked);
        }
    }

    function _findCard(ubi: string, address: string): var {
        const limit = Math.min(cardWatcher.count, BtAudio.MAX_SCAN);
        for (let i = 0; i < limit; ++i) {
            const entry = cardWatcher.objectAt(i);
            const card = entry ? entry.pulseObject : null;
            if (card && BtAudio.cardMatchesDevice(card, ubi, address)) {
                return card;
            }
        }
        return null;
    }

    function _resetSnapHistory(addr: string): void {
        if (addr.length > 0 && service._snapHistory[addr] !== undefined) {
            delete service._snapHistory[addr];
            if (service._snapKeys > 0) {
                service._snapKeys -= 1;
            }
        }
    }

    function _maybeEnforceA2dp(card): void {
        if (!service.leader || !card) {
            return;
        }
        const info = BtAudio.inspectCard(card, service.lockedDevices);
        // Only snap back from HFP/HSP; leave A2DP, "off" and non-Bluetooth profiles untouched.
        if (!info.hasCard || !info.locked || !info.isHfp || info.bestA2dpIndex < 0) {
            return;
        }
        if (card.activeProfileIndex === info.bestA2dpIndex) {
            return;
        }
        if (service._inSnap[info.address]) {
            return;
        }
        if (service._snapHistory[info.address] === undefined) {
            if (service._snapKeys >= BtAudio.MAX_SCAN) {
                service._snapHistory = Object.create(null);
                service._snapKeys = 0;
            }
            service._snapKeys += 1;
        }
        const rate = BtAudio.recordSnapBack(service._snapHistory[info.address], Date.now());
        service._snapHistory[info.address] = rate.timestamps;
        if (!rate.allowed) {
            return;
        }
        service._inSnap[info.address] = true;
        try {
            card.activeProfileIndex = info.bestA2dpIndex;
        } finally {
            delete service._inSnap[info.address];
        }
    }

    function _enforceAllLocked(): void {
        if (!service.leader) {
            return;
        }
        const limit = Math.min(cardWatcher.count, BtAudio.MAX_SCAN);
        for (let i = 0; i < limit; ++i) {
            const entry = cardWatcher.objectAt(i);
            if (entry && entry.pulseObject) {
                service._maybeEnforceA2dp(entry.pulseObject);
            }
        }
    }

    function infoForDevice(ubi: string, address: string): var {
        // Read revision and lockedDevices unconditionally so QML registers both dependencies.
        const rev = service.revision;
        const locked = service.lockedDevices;
        void rev;
        const card = service._findCard(ubi, address);
        return BtAudio.inspectCard(card, locked);
    }

    function toggleA2dpLock(ubi: string, address: string): void {
        const card = service._findCard(ubi, address);
        const cardInfo = BtAudio.inspectCard(card, service.lockedDevices);
        const addr = BtAudio.normalizeAddress(address) || BtAudio.normalizeAddress(ubi) || cardInfo.address;
        if (addr.length === 0) {
            return;
        }
        const wasLocked = BtAudio.isDeviceLocked(service.lockedDevices, addr);
        const nextList = BtAudio.toggleLockedDevice(service.lockedDevices, addr);
        const nextRaw = BtAudio.serializeLockedDevices(nextList);
        service._resetSnapHistory(addr);
        service.lockedDevicesRawChangedByUser(nextRaw);
        // When locking a device currently on HFP/off, immediately assert its best A2DP profile.
        if (!wasLocked && card && cardInfo.bestA2dpIndex >= 0 && !cardInfo.isA2dp
            && card.activeProfileIndex !== cardInfo.bestA2dpIndex) {
            service._inSnap[addr] = true;
            try {
                card.activeProfileIndex = cardInfo.bestA2dpIndex;
            } finally {
                delete service._inSnap[addr];
            }
        }
        service.revision += 1;
    }

    Instantiator {
        id: cardWatcher
        active: service.cardModel !== null && service.cardModel !== undefined
        model: service.cardModel

        onObjectAdded: (index, object) => {
            service.revision += 1;
            if (object && object.pulseObject) {
                service._maybeEnforceA2dp(object.pulseObject);
            }
        }
        onObjectRemoved: (index, object) => {
            service.revision += 1;
        }

        delegate: QtObject {
            id: cardEntry
            required property var model
            readonly property var pulseObject: {
                if (!model) {
                    return null;
                }
                if (model.PulseObject !== undefined) {
                    return model.PulseObject;
                }
                if (model.modelData && model.modelData.PulseObject !== undefined) {
                    return model.modelData.PulseObject;
                }
                return model.modelData !== undefined ? model.modelData : null;
            }

            readonly property Connections cardSignals: Connections {
                target: (cardEntry.pulseObject && typeof cardEntry.pulseObject.objectName === "string")
                    ? cardEntry.pulseObject
                    : null
                ignoreUnknownSignals: true
                function onActiveProfileIndexChanged() {
                    service.revision += 1;
                    service._maybeEnforceA2dp(cardEntry.pulseObject);
                }
                function onProfilesChanged() {
                    service.revision += 1;
                    service._maybeEnforceA2dp(cardEntry.pulseObject);
                }
                function onPropertiesChanged() {
                    service.revision += 1;
                }
                function onNameChanged() {
                    service.revision += 1;
                }
            }
        }
    }
}
