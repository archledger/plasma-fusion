// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.plasma.private.battery
import org.kde.plasma.workspace.dbus as DBus

import "../../code/chips.js" as Chips

// Paired-phone battery level with ZERO D-Bus activation of kdeconnectd:
// - Primary: Solid/UPower via BatteryControlModel (Type === "Phone" && IsPowerSupply === false),
//   which automatically picks up Solid's KDE Connect backend plus USB/Bluetooth phones.
// - Passive fallback: watches org.kde.kdeconnect via DBusServiceWatcher and ONLY queries
//   /modules/kdeconnect when the service is already registered on the session bus, deduplicating
//   against BatteryControlModel by device name.
// main.qml loads this file with a Loader so systems without plasma-workspace's battery plugin stay
// clean.
Item {
    id: phoneBattery

    // Debug output for tests: QT_LOGGING_RULES="org.plasmafusion.livechips.debug=true".
    LoggingCategory {
        id: log
        name: "org.plasmafusion.livechips"
        defaultLogLevel: LoggingCategory.Warning
    }

    // [{ name, percent, charging, source }]
    property var devices: []
    readonly property bool inUse: devices.length > 0
    readonly property bool kdeConnectRegistered: kdeConnectWatcher.registered
    // Diagnostic counter verifying zero D-Bus calls while kdeconnectd is absent.
    property int kdeConnectCallCount: 0

    property var _solidDevices: []
    property var _kdeConnectDevices: []
    property int _kcSerial: 0

    QtObject {
        id: life
        property bool alive: true
    }

    // Plasma's workspace.dbus wraps typed D-Bus values (int32/uint32/string) in a gadget with .value.
    function unwrap(value): var {
        return value !== null && value !== undefined && typeof value === "object" && value.value !== undefined ? value.value : value;
    }

    function str(value): string {
        const v = unwrap(value);
        return v === undefined || v === null ? "" : String(v);
    }

    function publish(): void {
        const merged = Chips.mergePhoneBatteries(_solidDevices, _kdeConnectDevices);
        if (JSON.stringify(merged) !== JSON.stringify(devices)) {
            devices = merged;
            console.debug(log, "livechips: phone batteries " + JSON.stringify(merged));
        }
    }

    function refreshSolid(): void {
        if (!life.alive) {
            return;
        }
        const found = [];
        const count = batteryModel.rowCount();
        for (let i = 0; i < count; ++i) {
            const idx = batteryModel.index(i, 0);
            const type = str(batteryModel.data(idx, BatteryControlModel.Type));
            const isPowerSupply = batteryModel.data(idx, BatteryControlModel.IsPowerSupply) === true;
            if (type !== "Phone" || isPowerSupply) {
                continue;
            }
            const percent = Number(batteryModel.data(idx, BatteryControlModel.Percent));
            const state = Number(batteryModel.data(idx, BatteryControlModel.ChargeState));
            const name = str(batteryModel.data(idx, BatteryControlModel.PrettyName));
            found.push({
                name: name,
                percent: percent,
                charging: state === BatteryControlModel.Charging,
                source: "solid"
            });
        }
        _solidDevices = found;
        publish();
    }

    function syncKdeConnect(): void {
        if (!life.alive) {
            return;
        }
        if (!kdeConnectWatcher.registered) {
            ++_kcSerial;
            watchedDevices.clear();
            if (_kdeConnectDevices.length > 0) {
                _kdeConnectDevices = [];
                publish();
            }
            return;
        }
        reloadKdeConnect();
    }

    function syncWatchedDevices(ids: var): void {
        const existing = [];
        for (let i = 0; i < watchedDevices.count; ++i) {
            existing.push(watchedDevices.get(i).deviceId);
        }
        if (JSON.stringify(existing) === JSON.stringify(ids)) {
            return;
        }
        watchedDevices.clear();
        for (const id of ids) {
            watchedDevices.append({ "deviceId": id, "batteryPath": "/modules/kdeconnect/devices/" + id + "/battery" });
        }
    }

    function reloadKdeConnect(): void {
        if (!life.alive || !kdeConnectWatcher.registered) {
            return;
        }
        const run = ++_kcSerial;
        const current = life;
        kdeConnectCallCount += 1;
        DBus.SessionBus.asyncCall({
            "service": "org.kde.kdeconnect",
            "path": "/modules/kdeconnect",
            "iface": "org.kde.kdeconnect.daemon",
            "member": "devices",
            "arguments": [new DBus.bool(true), new DBus.bool(true)],
            "signature": "(bb)"
        }, reply => {
            if (!current || !current.alive || run !== phoneBattery._kcSerial || !kdeConnectWatcher.registered) {
                return;
            }
            const rawIds = (reply && reply.value && reply.value.length !== undefined) ? reply.value : [];
            const ids = [];
            for (const raw of rawIds) {
                const id = phoneBattery.str(raw);
                if (Chips.isValidSessionId(id) && ids.indexOf(id) < 0) {
                    ids.push(id);
                }
            }
            phoneBattery.syncWatchedDevices(ids);
            if (ids.length === 0) {
                phoneBattery._kdeConnectDevices = [];
                phoneBattery.publish();
                return;
            }
            const perDevice = {};
            let remaining = ids.length * 2;
            const finish = () => {
                if (!current || !current.alive || run !== phoneBattery._kcSerial || !kdeConnectWatcher.registered) {
                    return;
                }
                if (--remaining > 0) {
                    return;
                }
                const list = [];
                for (const id of ids) {
                    const entry = perDevice[id];
                    if (!entry || !entry.hasBattery) {
                        continue;
                    }
                    const dtype = entry.type.toLowerCase();
                    if (dtype !== "" && dtype !== "phone") {
                        continue;
                    }
                    list.push({
                        name: entry.name || id,
                        percent: entry.charge,
                        charging: entry.isCharging,
                        source: "kdeconnect"
                    });
                }
                phoneBattery._kdeConnectDevices = list;
                phoneBattery.publish();
            };
            for (const id of ids) {
                perDevice[id] = { name: "", type: "", charge: -1, isCharging: false, hasBattery: false };
                const devPath = "/modules/kdeconnect/devices/" + id;
                DBus.SessionBus.asyncCall({
                    "service": "org.kde.kdeconnect",
                    "path": devPath,
                    "iface": "org.freedesktop.DBus.Properties",
                    "member": "GetAll",
                    "arguments": [new DBus.string("org.kde.kdeconnect.device")],
                    "signature": "(s)"
                }, devReply => {
                    if (!current || !current.alive) {
                        return;
                    }
                    const p = (devReply && devReply.value) ? devReply.value : {};
                    perDevice[id].name = phoneBattery.str(p.name);
                    perDevice[id].type = phoneBattery.str(p.type);
                    finish();
                }, () => finish());
                DBus.SessionBus.asyncCall({
                    "service": "org.kde.kdeconnect",
                    "path": devPath + "/battery",
                    "iface": "org.freedesktop.DBus.Properties",
                    "member": "GetAll",
                    "arguments": [new DBus.string("org.kde.kdeconnect.device.battery")],
                    "signature": "(s)"
                }, batReply => {
                    if (!current || !current.alive) {
                        return;
                    }
                    const p = (batReply && batReply.value) ? batReply.value : {};
                    const rawCharge = phoneBattery.unwrap(p.charge);
                    if (rawCharge !== undefined && rawCharge !== null && rawCharge !== "") {
                        perDevice[id].charge = Number(rawCharge);
                        perDevice[id].isCharging = phoneBattery.unwrap(p.isCharging) === true;
                        perDevice[id].hasBattery = true;
                    }
                    finish();
                }, () => finish());
            }
        }, reply => {
            if (!current || !current.alive) {
                return;
            }
            console.debug(log, "livechips: kdeconnect devices query failed (" + phoneBattery.str(reply && reply.error && reply.error.message) + ")");
        });
    }

    BatteryControlModel {
        id: batteryModel
    }
    Connections {
        target: batteryModel
        function onRowsInserted() { Qt.callLater(phoneBattery.refreshSolid); }
        function onRowsRemoved() { Qt.callLater(phoneBattery.refreshSolid); }
        function onModelReset() { Qt.callLater(phoneBattery.refreshSolid); }
        function onDataChanged() { Qt.callLater(phoneBattery.refreshSolid); }
    }

    DBus.DBusServiceWatcher {
        id: kdeConnectWatcher
        busType: DBus.BusType.Session
        watchedService: "org.kde.kdeconnect"
        onRegisteredChanged: phoneBattery.syncKdeConnect()
    }

    Loader {
        active: kdeConnectWatcher.registered
        sourceComponent: DBus.SignalWatcher {
            busType: DBus.BusType.Session
            service: "org.kde.kdeconnect"
            path: "/modules/kdeconnect"
            iface: "org.kde.kdeconnect.daemon"
            function dbusdeviceAdded(id) { phoneBattery.reloadKdeConnect(); }
            function dbusdeviceRemoved(id) { phoneBattery.reloadKdeConnect(); }
            function dbusdeviceVisibilityChanged(id, isVisible) { phoneBattery.reloadKdeConnect(); }
        }
    }

    ListModel {
        id: watchedDevices
    }
    Instantiator {
        model: watchedDevices
        delegate: DBus.SignalWatcher {
            required property string batteryPath
            busType: DBus.BusType.Session
            service: "org.kde.kdeconnect"
            path: batteryPath
            iface: "org.kde.kdeconnect.device.battery"
            function dbusrefreshed(isCharging, charge) { phoneBattery.reloadKdeConnect(); }
        }
    }

    Timer {
        interval: 60000
        repeat: true
        running: kdeConnectWatcher.registered
        onTriggered: phoneBattery.reloadKdeConnect()
    }

    Component.onCompleted: {
        refreshSolid();
        syncKdeConnect();
    }
    Component.onDestruction: {
        life.alive = false;
        ++_kcSerial;
    }
}
