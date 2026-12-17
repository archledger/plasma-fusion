// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.plasma.private.battery
import org.kde.plasma.workspace.dbus as DBus

import "../../code/battery.js" as BatteryLogic

// Battery charge (Solid / UPower), the same model the Power and Battery applet uses, plus
// on-demand UPower telemetry (live wattage, battery health and charge cycles) read from
// individual system battery devices while `active` is true (never DisplayDevice, which omits
// Capacity, EnergyFullDesign and ChargeCycles, and with zero background polling when inactive).
Item {
    id: battery

    readonly property bool present: control.hasInternalBatteries
    readonly property int percent: control.percent
    readonly property bool pluggedIn: control.pluggedIn
    readonly property bool charging: control.state === BatteryControlModel.Charging
    readonly property bool full: control.pluggedIn && control.state === BatteryControlModel.FullyCharged
    readonly property real remainingMsec: control.smoothedRemainingMsec

    // Bound to popupOpen in Backend; telemetry queries never run in the background while false.
    property bool active: false

    property real watts: 0
    property string wattsDirection: ""
    property int healthPercent: -1
    property int chargeCycles: -1
    property bool telemetryAvailable: false

    property bool _initialized: false
    property int _gen: 0
    // Independent lifetime token so delayed SystemBus callbacks never dereference a destroyed item.
    QtObject {
        id: life
        property bool alive: true
    }

    onPresentChanged: {
        if (!present) {
            resetTelemetry();
        } else if (_initialized && active) {
            refreshTelemetry();
        }
    }
    onActiveChanged: {
        if (!_initialized) {
            return;
        }
        if (active && present) {
            refreshTelemetry();
        } else if (!active) {
            ++_gen;
        }
    }
    Component.onCompleted: {
        _initialized = true;
        if (present && active) {
            refreshTelemetry();
        }
    }
    Component.onDestruction: {
        life.alive = false;
        ++_gen;
    }

    function resetTelemetry(): void {
        ++_gen;
        watts = 0;
        wattsDirection = "";
        healthPercent = -1;
        chargeCycles = -1;
        telemetryAvailable = false;
    }

    function applyAggregate(agg: var): void {
        if (!agg || agg.count <= 0) {
            watts = 0;
            wattsDirection = "";
            healthPercent = -1;
            chargeCycles = -1;
            telemetryAvailable = false;
            return;
        }
        watts = agg.watts;
        wattsDirection = agg.direction;
        healthPercent = agg.healthPercent;
        chargeCycles = agg.chargeCycles;
        telemetryAvailable = true;
    }

    function refreshTelemetry(): void {
        if (!life.alive) {
            return;
        }
        if (!present) {
            resetTelemetry();
            return;
        }
        const gen = ++_gen;
        const current = life;
        DBus.SystemBus.asyncCall({
            "service": "org.freedesktop.UPower",
            "path": "/org/freedesktop/UPower",
            "iface": "org.freedesktop.UPower",
            "member": "EnumerateDevices",
            "arguments": []
        }, reply => {
            if (!current || !current.alive || gen !== battery._gen) {
                return;
            }
            const paths = BatteryLogic.extractDevicePaths(reply ? reply.value : null, BatteryLogic.MAX_DEVICES);
            if (paths.length === 0) {
                battery.applyAggregate(null);
                return;
            }
            const results = [];
            let remaining = paths.length;
            const finishOne = props => {
                if (!current || !current.alive || gen !== battery._gen) {
                    return;
                }
                if (props && typeof props === "object") {
                    results.push(props);
                }
                --remaining;
                if (remaining === 0) {
                    battery.applyAggregate(BatteryLogic.aggregateBatteries(results));
                }
            };
            for (let i = 0; i < paths.length; ++i) {
                DBus.SystemBus.asyncCall({
                    "service": "org.freedesktop.UPower",
                    "path": paths[i],
                    "iface": "org.freedesktop.DBus.Properties",
                    "member": "GetAll",
                    "arguments": [new DBus.string("org.freedesktop.UPower.Device")],
                    "signature": "(s)"
                }, devReply => {
                    finishOne(devReply ? devReply.value : null);
                }, () => {
                    finishOne(null);
                });
            }
        }, () => {
            // UPower may be absent on a private test bus or headless machine; stay silent.
            if (current && current.alive && gen === battery._gen) {
                battery.applyAggregate(null);
            }
        });
    }

    Timer {
        id: refreshTimer
        interval: 5000
        repeat: true
        running: battery.present && battery.active
        onTriggered: battery.refreshTelemetry()
    }

    BatteryControlModel {
        id: control
    }
}
