.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    UPower battery telemetry parsing and aggregation (quick settings, services/Battery.qml).
    UPower's composite DisplayDevice omits Capacity, EnergyFullDesign and ChargeCycles, so
    Battery.qml enumerates individual UPower Device objects, filters to real system batteries
    (excluding wireless mice, keyboards and headsets), and aggregates live wattage, charge
    direction, design-weighted health percentage and cycle count here. Returns structured data
    only; localized formatting belongs in QML.
    Tests: tests/battery.test.js (not installed).
*/

// Upper bound on UPower device entries scanned in a single refresh.
var MAX_DEVICES = 32;
// Suppress sub-0.2 W sensor jitter when idle or transitioning between power states.
var MIN_WATTS_DISPLAY = 0.2;

// UPower org.freedesktop.UPower.Device Type and State enums.
var TYPE_BATTERY = 2;
var STATE_CHARGING = 1;
var STATE_DISCHARGING = 2;
var STATE_FULLY_CHARGED = 4;
var STATE_PENDING_CHARGE = 5;
var DISPLAY_DEVICE_PATH = "/org/freedesktop/UPower/devices/DisplayDevice";

// Converts a JS Array or a Qt 6 QVariantList-like sequence ({ 0: ..., length: N }) into a bounded
// plain JS Array, returning null for non-sequences or malformed lengths.
function toSequence(value, limit) {
    var cap = (typeof limit === "number" && isFinite(limit) && limit >= 0)
        ? Math.floor(limit) : MAX_DEVICES;
    if (Array.isArray(value)) {
        return value.length <= cap ? value.slice() : value.slice(0, cap);
    }
    if (value && typeof value === "object" && typeof value.length === "number") {
        if (!isFinite(value.length) || value.length < 0 || Math.floor(value.length) !== value.length) {
            return null;
        }
        var len = Math.min(value.length, cap);
        var out = [];
        for (var i = 0; i < len; ++i) {
            out.push(value[i]);
        }
        return out;
    }
    return null;
}

// Unwraps Plasma Workspace D-Bus typed/variant wrappers ({ value: ... }) and boxed Qt value
// types (such as QDBusObjectPath whose valueOf() yields a primitive string) up to depth 3.
// Reads `.value` directly rather than via hasOwnProperty because Qt Q_GADGET wrappers
// (DBus.uint32, DBus.objectPath) expose `value` on their prototype. Never calls valueOf() on
// sequence-like objects (typeof length === "number") because Qt 6 QVariantList.valueOf() joins
// elements into a comma-separated string.
function unwrapVariant(val) {
    var cur = val;
    for (var depth = 0; depth < 3; ++depth) {
        if (cur === null || cur === undefined || typeof cur !== "object" || Array.isArray(cur)) {
            break;
        }
        if (cur.value !== undefined) {
            cur = cur.value;
            continue;
        }
        if (typeof cur.length !== "number" && !(cur instanceof Date) && typeof cur.valueOf === "function") {
            var prim = cur.valueOf();
            if (prim !== cur && (typeof prim === "string" || typeof prim === "number" || typeof prim === "boolean")) {
                cur = prim;
                continue;
            }
        }
        break;
    }
    return cur;
}

// Prototype-safe own-property read on a D-Bus a{sv} map with variant unwrapping.
function readProp(props, key) {
    if (!props || typeof props !== "object" || Array.isArray(props)) {
        return undefined;
    }
    if (!Object.prototype.hasOwnProperty.call(props, key)) {
        return undefined;
    }
    return unwrapVariant(props[key]);
}

// Extracts unique valid D-Bus object paths ("/...") from an EnumerateDevices reply, bounded to `limit`.
function extractDevicePaths(rawPaths, limit) {
    var seq = toSequence(rawPaths, limit) || toSequence(unwrapVariant(rawPaths), limit);
    if (!seq) {
        return [];
    }
    var seen = Object.create(null);
    var out = [];
    for (var i = 0; i < seq.length; ++i) {
        var entry = unwrapVariant(seq[i]);
        if (typeof entry === "string" && entry.length > 0 && entry.charAt(0) === "/"
                && entry !== DISPLAY_DEVICE_PATH && !seen[entry]) {
            seen[entry] = true;
            out.push(entry);
        }
    }
    return out;
}

// True only for present system batteries (Type == Battery, PowerSupply == true, IsPresent == true).
// Excludes line power, UPS units, empty bays and peripheral batteries (mice, keyboards, headsets).
function isSystemBattery(props) {
    if (!props || typeof props !== "object" || Array.isArray(props)) {
        return false;
    }
    return readProp(props, "Type") === TYPE_BATTERY
        && readProp(props, "PowerSupply") === true
        && readProp(props, "IsPresent") === true;
}

// Unrounded battery health percentage in (0, 100], or -1 when unknown. Prefers UPower's Capacity
// when valid (0 < capacity <= 100), falling back to EnergyFull / EnergyFullDesign.
function computeHealthRaw(capacity, energyFull, energyFullDesign) {
    var cap = unwrapVariant(capacity);
    if (typeof cap === "number" && isFinite(cap) && cap > 0 && cap <= 100) {
        return cap;
    }
    var full = unwrapVariant(energyFull);
    var design = unwrapVariant(energyFullDesign);
    if (typeof full === "number" && typeof design === "number"
            && isFinite(full) && isFinite(design) && full > 0 && design > 0) {
        return Math.min(100, (full / design) * 100);
    }
    return -1;
}

// Battery health percentage (1..100), or -1 when unknown.
function computeHealthPercent(capacity, energyFull, energyFullDesign) {
    var raw = computeHealthRaw(capacity, energyFull, energyFullDesign);
    return raw > 0 ? Math.min(100, Math.max(1, Math.round(raw))) : -1;
}

// Aggregates UPower Device property maps across all present system batteries.
function aggregateBatteries(devicePropsList) {
    var seq = toSequence(devicePropsList, MAX_DEVICES);
    if (!seq || seq.length === 0) {
        return { count: 0, watts: 0, direction: "", healthPercent: -1, chargeCycles: -1 };
    }

    var count = 0;
    // Signed net discharge power in watts: positive = discharging, negative = charging.
    var netSignedWatts = 0;
    var hasCharging = false;
    var hasDischarging = false;
    var allFull = true;

    var healthValidCount = 0;
    var healthSimpleSum = 0;
    var healthWeightedSum = 0;
    var healthWeightTotal = 0;
    var allHealthHaveDesign = true;

    var maxCycles = -1;

    for (var i = 0; i < seq.length; ++i) {
        var props = seq[i];
        if (!isSystemBattery(props)) {
            continue;
        }
        ++count;

        var rawRate = readProp(props, "EnergyRate");
        var finiteRate = (typeof rawRate === "number" && isFinite(rawRate)) ? rawRate : 0;
        var mag = Math.abs(finiteRate);
        var state = readProp(props, "State");

        var signedRate = finiteRate;
        if (state === STATE_CHARGING || state === STATE_PENDING_CHARGE) {
            signedRate = -mag;
        } else if (state === STATE_DISCHARGING) {
            signedRate = mag;
        }
        netSignedWatts += signedRate;

        if (state === STATE_CHARGING || (state === STATE_PENDING_CHARGE && mag >= MIN_WATTS_DISPLAY)) {
            hasCharging = true;
        }
        if (state === STATE_DISCHARGING) {
            hasDischarging = true;
        }
        if (state !== STATE_FULLY_CHARGED) {
            allFull = false;
        }

        var capacity = readProp(props, "Capacity");
        var energyFull = readProp(props, "EnergyFull");
        var energyFullDesign = readProp(props, "EnergyFullDesign");
        var healthRaw = computeHealthRaw(capacity, energyFull, energyFullDesign);
        if (healthRaw > 0) {
            ++healthValidCount;
            healthSimpleSum += healthRaw;
            if (typeof energyFullDesign === "number" && isFinite(energyFullDesign) && energyFullDesign > 0) {
                healthWeightedSum += healthRaw * energyFullDesign;
                healthWeightTotal += energyFullDesign;
            } else {
                allHealthHaveDesign = false;
            }
        }

        var cycles = readProp(props, "ChargeCycles");
        if (typeof cycles === "number" && isFinite(cycles) && Math.floor(cycles) === cycles && cycles > 0) {
            if (cycles > maxCycles) {
                maxCycles = cycles;
            }
        }
    }

    if (count === 0) {
        return { count: 0, watts: 0, direction: "", healthPercent: -1, chargeCycles: -1 };
    }

    var netMag = Math.abs(netSignedWatts);
    var watts = netMag >= MIN_WATTS_DISPLAY ? Math.round(netMag * 10) / 10 : 0;
    var direction;
    if (netMag >= MIN_WATTS_DISPLAY) {
        direction = netSignedWatts < 0 ? "charging" : "discharging";
    } else if (hasCharging && hasDischarging) {
        direction = "idle";
    } else if (hasCharging) {
        direction = "charging";
    } else if (hasDischarging) {
        direction = "discharging";
    } else if (allFull) {
        direction = "full";
    } else {
        direction = "idle";
    }

    var healthPercent = -1;
    if (healthValidCount > 0) {
        if (allHealthHaveDesign && healthWeightTotal > 0) {
            healthPercent = Math.min(100, Math.max(1, Math.round(healthWeightedSum / healthWeightTotal)));
        } else {
            healthPercent = Math.min(100, Math.max(1, Math.round(healthSimpleSum / healthValidCount)));
        }
    }

    return {
        count: count,
        watts: watts,
        direction: direction,
        healthPercent: healthPercent,
        chargeCycles: maxCycles,
    };
}

// Structured display fields for wattage without hardcoding localized unit strings.
// QML uses `sign` / `direction` and `valueText` (or Qt.locale().toString(value, 'f', 1)) with i18nc.
function wattsDisplay(watts, direction) {
    var dir = unwrapVariant(direction);
    var validDir = dir === "charging" || dir === "discharging" || dir === "full" || dir === "idle" ? dir : "";
    var raw = unwrapVariant(watts);
    if (typeof raw !== "number" || !isFinite(raw)) {
        return { show: false, value: 0, valueText: "", sign: "", direction: validDir };
    }
    var mag = Math.abs(raw);
    if ((validDir !== "charging" && validDir !== "discharging") || mag < MIN_WATTS_DISPLAY) {
        return { show: false, value: 0, valueText: "", sign: "", direction: validDir };
    }
    var rounded = Math.round(mag * 10) / 10;
    return {
        show: true,
        value: rounded,
        valueText: rounded.toFixed(1),
        sign: validDir === "charging" ? "+" : "\u2212",
        direction: validDir,
    };
}
