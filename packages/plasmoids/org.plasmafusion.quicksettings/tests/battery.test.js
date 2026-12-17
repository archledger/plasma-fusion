// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/battery.js (not installed). Run: node tests/battery.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "battery.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });

const {
    MAX_DEVICES,
    MIN_WATTS_DISPLAY,
    toSequence,
    unwrapVariant,
    extractDevicePaths,
    isSystemBattery,
    computeHealthPercent,
    aggregateBatteries,
    wattsDisplay,
} = globalThis;

assert.strictEqual(MAX_DEVICES, 32, "MAX_DEVICES exported via var");
assert.strictEqual(MIN_WATTS_DISPLAY, 0.2, "MIN_WATTS_DISPLAY exported via var");

// Helper mimicking a Qt Q_GADGET D-Bus wrapper (e.g. DBus.uint32 / DBus.objectPath)
// whose `value` property lives on the prototype rather than as an own property.
function QtWrapper(v) {
    this._v = v;
}
Object.defineProperty(QtWrapper.prototype, "value", {
    get() {
        return this._v;
    },
    enumerable: true,
});

// ---- unwrapVariant
assert.strictEqual(unwrapVariant(2), 2);
assert.strictEqual(unwrapVariant(0), 0);
assert.strictEqual(unwrapVariant(false), false);
assert.strictEqual(unwrapVariant(true), true);
assert.strictEqual(unwrapVariant(""), "");
assert.strictEqual(unwrapVariant(null), null);
assert.strictEqual(unwrapVariant(undefined), undefined);
const arr = [1, 2];
assert.strictEqual(unwrapVariant(arr), arr, "arrays are not unwrapped");
const plain = { a: 1 };
assert.strictEqual(unwrapVariant(plain), plain, "objects without value pass through");
assert.strictEqual(unwrapVariant({ value: 42 }), 42);
assert.strictEqual(unwrapVariant({ value: false }), false);
assert.strictEqual(unwrapVariant({ value: 0 }), 0);
assert.strictEqual(unwrapVariant({ value: null }), null);
assert.strictEqual(unwrapVariant(new QtWrapper(2)), 2, "unwraps prototype getter wrapper");
assert.strictEqual(unwrapVariant({ value: { value: 94.5 } }), 94.5, "unwraps depth 2");
assert.strictEqual(unwrapVariant({ value: { value: { value: "ok" } } }), "ok", "unwraps depth 3");
assert.deepStrictEqual(
    unwrapVariant({ value: { value: { value: { value: "deep" } } } }),
    { value: "deep" },
    "caps unwrap depth at 3",
);
const cyclic = {};
cyclic.value = cyclic;
assert.strictEqual(unwrapVariant(cyclic), cyclic, "cyclic variant wrapper terminates safely");

// ---- toSequence
assert.deepStrictEqual(toSequence(["a", "b"], 10), ["a", "b"]);
assert.deepStrictEqual(toSequence(["a", "b", "c"], 2), ["a", "b"], "array respects limit");
assert.deepStrictEqual(toSequence({ 0: "x", 1: "y", length: 2 }, 10), ["x", "y"], "QVariantList-like");
const huge = { 0: "first", 1: "second", length: 1000000000 };
const bounded = toSequence(huge, 4);
assert.strictEqual(bounded.length, 4, "huge array-like is bounded to limit");
assert.strictEqual(bounded[0], "first");
assert.strictEqual(bounded[1], "second");
assert.strictEqual(toSequence({ length: -1 }, 10), null);
assert.strictEqual(toSequence({ length: 1.5 }, 10), null);
assert.strictEqual(toSequence({ length: NaN }, 10), null);
assert.strictEqual(toSequence({ length: Infinity }, 10), null);
assert.strictEqual(toSequence("hello", 10), null, "strings are not sequences");
assert.strictEqual(toSequence(null, 10), null);
assert.strictEqual(toSequence(undefined, 10), null);
assert.strictEqual(toSequence({}, 10), null);
const forty = Array.from({ length: 40 }, (_, i) => i);
assert.strictEqual(toSequence(forty).length, MAX_DEVICES, "default limit is MAX_DEVICES");

// ---- extractDevicePaths
// Plasma Workspace's DBus.objectPath wraps a QDBusObjectPath boxed object whose valueOf() is a string.
const qtObjectPath = new QtWrapper({
    valueOf() {
        return "/org/freedesktop/UPower/devices/battery_BAT0";
    },
    toString() {
        return "/org/freedesktop/UPower/devices/battery_BAT0";
    },
});
assert.strictEqual(
    unwrapVariant(qtObjectPath),
    "/org/freedesktop/UPower/devices/battery_BAT0",
    "unwraps Plasma DBus.objectPath (QMLValueTypeWrapper -> QDBusObjectPath valueOf string)",
);
assert.deepStrictEqual(
    extractDevicePaths([
        "/org/freedesktop/UPower/devices/line_power_AC",
        "/org/freedesktop/UPower/devices/DisplayDevice",
        qtObjectPath,
        "/org/freedesktop/UPower/devices/battery_BAT0",
        { value: "/org/freedesktop/UPower/devices/mouse_hidpp" },
        "",
        "relative/path",
        42,
        null,
    ]),
    [
        "/org/freedesktop/UPower/devices/line_power_AC",
        "/org/freedesktop/UPower/devices/battery_BAT0",
        "/org/freedesktop/UPower/devices/mouse_hidpp",
    ],
    "extracts, unwraps, deduplicates and excludes DisplayDevice from valid D-Bus object paths",
);
// Qt 6 QV4::Sequence (QVariantList) is array-like with valueOf() returning a joined string.
const qtVariantList = {
    0: qtObjectPath,
    1: "/org/freedesktop/UPower/devices/line_power_AC",
    length: 2,
    valueOf() {
        return "/org/freedesktop/UPower/devices/battery_BAT0,/org/freedesktop/UPower/devices/line_power_AC";
    },
};
assert.strictEqual(unwrapVariant(qtVariantList), qtVariantList, "unwrapVariant never collapses QVariantList via valueOf");
assert.deepStrictEqual(
    extractDevicePaths(qtVariantList),
    [
        "/org/freedesktop/UPower/devices/battery_BAT0",
        "/org/freedesktop/UPower/devices/line_power_AC",
    ],
    "extractDevicePaths handles Qt 6 QVariantList with string-returning valueOf()",
);
assert.deepStrictEqual(
    extractDevicePaths({
        value: {
            0: new QtWrapper("/org/freedesktop/UPower/devices/battery_BAT0"),
            1: new QtWrapper("/org/freedesktop/UPower/devices/battery_BAT1"),
            length: 2,
        },
    }, 1),
    ["/org/freedesktop/UPower/devices/battery_BAT0"],
    "unwraps outer variant and bounds QVariantList paths",
);
assert.deepStrictEqual(extractDevicePaths(null), []);

// ---- isSystemBattery
assert.strictEqual(
    isSystemBattery({ Type: 2, PowerSupply: true, IsPresent: true }),
    true,
    "real system battery accepted",
);
assert.strictEqual(
    isSystemBattery({
        Type: new QtWrapper(2),
        PowerSupply: new QtWrapper(true),
        IsPresent: new QtWrapper(true),
    }),
    true,
    "wrapped system battery accepted",
);
const nullProtoBat = Object.assign(Object.create(null), { Type: 2, PowerSupply: true, IsPresent: true });
assert.strictEqual(isSystemBattery(nullProtoBat), true, "null-prototype battery object accepted");
const inheritedBat = Object.create({ Type: 2, PowerSupply: true, IsPresent: true });
assert.strictEqual(isSystemBattery(inheritedBat), false, "inherited prototype properties are ignored");
assert.strictEqual(
    isSystemBattery({ Type: 1, PowerSupply: true, IsPresent: true }),
    false,
    "line power rejected",
);
assert.strictEqual(
    isSystemBattery({ Type: 5, PowerSupply: false, IsPresent: true }),
    false,
    "wireless mouse rejected",
);
assert.strictEqual(
    isSystemBattery({ Type: 2, PowerSupply: false, IsPresent: true }),
    false,
    "peripheral battery with PowerSupply=false rejected",
);
assert.strictEqual(
    isSystemBattery({ Type: 2, PowerSupply: true, IsPresent: false }),
    false,
    "absent battery bay rejected",
);
assert.strictEqual(
    isSystemBattery({ Type: 3, PowerSupply: true, IsPresent: true }),
    false,
    "UPS rejected",
);
assert.strictEqual(
    isSystemBattery({ Type: "2", PowerSupply: true, IsPresent: true }),
    false,
    "string Type rejected",
);
assert.strictEqual(isSystemBattery(null), false);
assert.strictEqual(isSystemBattery(undefined), false);

// ---- computeHealthPercent
assert.strictEqual(computeHealthPercent(94.4, 50, 60), 94, "valid Capacity preferred over EnergyFull ratio");
assert.strictEqual(computeHealthPercent(94.6, 0, 0), 95, "Capacity rounded to nearest integer");
assert.strictEqual(computeHealthPercent(new QtWrapper(88.2), 0, 0), 88, "wrapped Capacity unwrapped");
assert.strictEqual(computeHealthPercent(0.4, 0, 0), 1, "tiny positive Capacity clamped to 1");
assert.strictEqual(computeHealthPercent(100, 0, 0), 100);
assert.strictEqual(computeHealthPercent(0, 54, 60), 90, "falls back to EnergyFull / EnergyFullDesign");
assert.strictEqual(computeHealthPercent(-1, 65, 60), 100, "over-design EnergyFull clamped to 100");
assert.strictEqual(computeHealthPercent(105, 57, 60), 95, "out-of-range Capacity falls back to energy ratio");
assert.strictEqual(computeHealthPercent(0, 0.1, 100), 1, "tiny ratio clamped to 1");
assert.strictEqual(computeHealthPercent(0, 0, 60), -1, "zero EnergyFull returns -1");
assert.strictEqual(computeHealthPercent(0, 50, 0), -1, "zero EnergyFullDesign returns -1");
assert.strictEqual(computeHealthPercent(NaN, NaN, NaN), -1);
assert.strictEqual(computeHealthPercent("94", "54", "60"), -1, "non-number strings rejected");
assert.strictEqual(computeHealthPercent(true, true, true), -1, "booleans rejected");

// ---- aggregateBatteries
assert.deepStrictEqual(
    aggregateBatteries([]),
    { count: 0, watts: 0, direction: "", healthPercent: -1, chargeCycles: -1 },
    "empty list returns defaults",
);
assert.deepStrictEqual(
    aggregateBatteries(null),
    { count: 0, watts: 0, direction: "", healthPercent: -1, chargeCycles: -1 },
    "null list returns defaults",
);
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 1, PowerSupply: true, IsPresent: true, Online: true },
        { Type: 5, PowerSupply: false, IsPresent: true, EnergyRate: 1.5, Capacity: 50, ChargeCycles: 99 },
        { Type: 2, PowerSupply: false, IsPresent: true, EnergyRate: 2.0, Capacity: 60, ChargeCycles: 88 },
    ]),
    { count: 0, watts: 0, direction: "", healthPercent: -1, chargeCycles: -1 },
    "line power and peripheral batteries are excluded",
);

// Single discharging battery + peripheral mouse ignored.
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 5, PowerSupply: false, IsPresent: true, State: 1, EnergyRate: 5.0, Capacity: 40, ChargeCycles: 999 },
        {
            Type: 2,
            PowerSupply: true,
            IsPresent: true,
            State: 2,
            EnergyRate: 9.24,
            Capacity: 93.8,
            EnergyFull: 70.35,
            EnergyFullDesign: 75.0,
            ChargeCycles: 142,
        },
    ]),
    { count: 1, watts: 9.2, direction: "discharging", healthPercent: 94, chargeCycles: 142 },
    "single discharging battery aggregated with peripheral ignored",
);

// Single charging battery with signed negative EnergyRate (UPower spec convention).
assert.deepStrictEqual(
    aggregateBatteries([
        {
            Type: new QtWrapper(2),
            PowerSupply: new QtWrapper(true),
            IsPresent: new QtWrapper(true),
            State: new QtWrapper(1),
            EnergyRate: new QtWrapper(-18.46),
            Capacity: new QtWrapper(0),
            EnergyFull: new QtWrapper(68.25),
            EnergyFullDesign: new QtWrapper(75.0),
            ChargeCycles: new QtWrapper(0),
        },
    ]),
    { count: 1, watts: 18.5, direction: "charging", healthPercent: 91, chargeCycles: -1 },
    "charging battery with negative rate, design-ratio fallback, and 0 cycles -> -1",
);

// Sub-threshold noise suppression (< MIN_WATTS_DISPLAY).
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 2, EnergyRate: 0.19, Capacity: 95, ChargeCycles: -1 },
    ]),
    { count: 1, watts: 0, direction: "discharging", healthPercent: 95, chargeCycles: -1 },
    "watts below MIN_WATTS_DISPLAY suppressed to 0",
);
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 2, EnergyRate: 0.2, Capacity: 95, ChargeCycles: -1 },
    ]),
    { count: 1, watts: 0.2, direction: "discharging", healthPercent: 95, chargeCycles: -1 },
    "watts at MIN_WATTS_DISPLAY kept",
);

// PendingCharge (State 5): idle when rate < MIN_WATTS_DISPLAY (e.g. held at charge limit), charging when drawing power.
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 5, EnergyRate: 0.05, Capacity: 96, ChargeCycles: 34 },
    ]),
    { count: 1, watts: 0, direction: "idle", healthPercent: 96, chargeCycles: 34 },
    "PendingCharge with negligible rate reports idle",
);
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 5, EnergyRate: 14.3, Capacity: 96, ChargeCycles: 34 },
    ]),
    { count: 1, watts: 14.3, direction: "charging", healthPercent: 96, chargeCycles: 34 },
    "PendingCharge with active wattage reports charging",
);

// Fully charged (State 4).
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 4, EnergyRate: 0, Capacity: 98, ChargeCycles: 12 },
    ]),
    { count: 1, watts: 0, direction: "full", healthPercent: 98, chargeCycles: 12 },
    "FullyCharged reports full",
);

// Multi-battery weighted health average by EnergyFullDesign, max chargeCycles, and direction priority.
assert.deepStrictEqual(
    aggregateBatteries({
        0: {
            Type: 2,
            PowerSupply: true,
            IsPresent: true,
            State: 4,
            EnergyRate: 0,
            Capacity: 90,
            EnergyFullDesign: 24,
            ChargeCycles: 120,
        },
        1: {
            Type: 2,
            PowerSupply: true,
            IsPresent: true,
            State: 1,
            EnergyRate: 22.34,
            Capacity: 80,
            EnergyFullDesign: 72,
            ChargeCycles: 310,
        },
        length: 2,
    }),
    { count: 2, watts: 22.3, direction: "charging", healthPercent: 83, chargeCycles: 310 },
    "dual-battery weighted health (24 Wh @ 90% + 72 Wh @ 80% -> 83%), max cycles, charging wins",
);

// Multi-battery fallback to simple average when EnergyFullDesign is missing on one battery.
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 2, EnergyRate: 4.1, Capacity: 90, ChargeCycles: -1 },
        {
            Type: 2,
            PowerSupply: true,
            IsPresent: true,
            State: 2,
            EnergyRate: 5.2,
            Capacity: 80,
            EnergyFullDesign: 72,
            ChargeCycles: 85,
        },
    ]),
    { count: 2, watts: 9.3, direction: "discharging", healthPercent: 85, chargeCycles: 85 },
    "dual-battery falls back to simple average when EnergyFullDesign is absent on one",
);

// Mixed-direction batteries sum signed flow (positive = discharging, negative = charging) and apply
// the 0.2 W display threshold to the net magnitude.
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 1, EnergyRate: -4.0, Capacity: 90, EnergyFullDesign: 50, ChargeCycles: 10 },
        { Type: 2, PowerSupply: true, IsPresent: true, State: 2, EnergyRate: 10.0, Capacity: 90, EnergyFullDesign: 50, ChargeCycles: 20 },
    ]),
    { count: 2, watts: 6.0, direction: "discharging", healthPercent: 90, chargeCycles: 20 },
    "mixed-direction packs (charging 4 W + discharging 10 W) yield net 6.0 W discharging",
);
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 1, EnergyRate: 4.0, Capacity: 90, EnergyFullDesign: 50, ChargeCycles: 10 },
        { Type: 2, PowerSupply: true, IsPresent: true, State: 2, EnergyRate: 10.0, Capacity: 90, EnergyFullDesign: 50, ChargeCycles: 20 },
    ]),
    { count: 2, watts: 6.0, direction: "discharging", healthPercent: 90, chargeCycles: 20 },
    "positive-magnitude charging driver still nets against discharging pack (6.0 W discharging)",
);
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 1, EnergyRate: -10.0, Capacity: 90, EnergyFullDesign: 50, ChargeCycles: 10 },
        { Type: 2, PowerSupply: true, IsPresent: true, State: 2, EnergyRate: 4.0, Capacity: 90, EnergyFullDesign: 50, ChargeCycles: 20 },
    ]),
    { count: 2, watts: 6.0, direction: "charging", healthPercent: 90, chargeCycles: 20 },
    "mixed-direction packs (charging 10 W + discharging 4 W) yield net 6.0 W charging",
);
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 1, EnergyRate: -5.0, Capacity: 90, EnergyFullDesign: 50, ChargeCycles: 10 },
        { Type: 2, PowerSupply: true, IsPresent: true, State: 2, EnergyRate: 5.1, Capacity: 90, EnergyFullDesign: 50, ChargeCycles: 20 },
    ]),
    { count: 2, watts: 0, direction: "idle", healthPercent: 90, chargeCycles: 20 },
    "mixed-direction packs cancelling below 0.2 W report 0 W idle",
);

// Unrounded per-battery health precision is preserved until final weighted/unweighted rounding.
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 4, EnergyRate: 0, Capacity: 94.1, EnergyFullDesign: 50, ChargeCycles: 10 },
        { Type: 2, PowerSupply: true, IsPresent: true, State: 4, EnergyRate: 0, Capacity: 94.6, EnergyFullDesign: 50, ChargeCycles: 10 },
    ]),
    { count: 2, watts: 0, direction: "full", healthPercent: 94, chargeCycles: 10 },
    "weighted health of 94.1% and 94.6% (mean 94.35%) rounds once to 94%",
);
assert.deepStrictEqual(
    aggregateBatteries([
        { Type: 2, PowerSupply: true, IsPresent: true, State: 4, EnergyRate: 0, Capacity: 0, EnergyFull: 47.05, EnergyFullDesign: 50, ChargeCycles: 10 },
        { Type: 2, PowerSupply: true, IsPresent: true, State: 4, EnergyRate: 0, Capacity: 0, EnergyFull: 47.3, EnergyFullDesign: 50, ChargeCycles: 10 },
    ]),
    { count: 2, watts: 0, direction: "full", healthPercent: 94, chargeCycles: 10 },
    "energy-ratio fallback preserves fractional health until final weighted rounding (94.35% -> 94%)",
);

// Non-integer or non-number ChargeCycles and non-finite EnergyRate ignored safely.
assert.deepStrictEqual(
    aggregateBatteries([
        {
            Type: 2,
            PowerSupply: true,
            IsPresent: true,
            State: 0,
            EnergyRate: NaN,
            Capacity: 0,
            ChargeCycles: 12.5,
        },
        {
            Type: 2,
            PowerSupply: true,
            IsPresent: true,
            State: 2,
            EnergyRate: Infinity,
            Capacity: 80,
            ChargeCycles: "50",
        },
    ]),
    { count: 2, watts: 0, direction: "discharging", healthPercent: 80, chargeCycles: -1 },
    "non-finite EnergyRate and malformed ChargeCycles do not poison aggregation",
);

// Device scan is bounded to MAX_DEVICES.
const manyBatteries = Array.from({ length: 40 }, () => ({
    Type: 2,
    PowerSupply: true,
    IsPresent: true,
    State: 2,
    EnergyRate: 1.0,
    Capacity: 90,
    ChargeCycles: 10,
}));
assert.strictEqual(aggregateBatteries(manyBatteries).count, MAX_DEVICES, "aggregateBatteries caps scan at MAX_DEVICES");
assert.strictEqual(aggregateBatteries(manyBatteries).watts, 32, "summed watts reflects bounded count");

// ---- wattsDisplay (structured, locale-neutral, no untranslated unit strings)
assert.deepStrictEqual(
    wattsDisplay(18.44, "charging"),
    { show: true, value: 18.4, valueText: "18.4", sign: "+", direction: "charging" },
);
assert.deepStrictEqual(
    wattsDisplay(9.2, "discharging"),
    { show: true, value: 9.2, valueText: "9.2", sign: "\u2212", direction: "discharging" },
);
assert.deepStrictEqual(
    wattsDisplay(12, "charging"),
    { show: true, value: 12, valueText: "12.0", sign: "+", direction: "charging" },
);
assert.deepStrictEqual(
    wattsDisplay(0.19, "discharging"),
    { show: false, value: 0, valueText: "", sign: "", direction: "discharging" },
);
assert.deepStrictEqual(
    wattsDisplay(10.5, "full"),
    { show: false, value: 0, valueText: "", sign: "", direction: "full" },
);
assert.deepStrictEqual(
    wattsDisplay(10.5, "idle"),
    { show: false, value: 0, valueText: "", sign: "", direction: "idle" },
);
assert.deepStrictEqual(
    wattsDisplay(NaN, "charging"),
    { show: false, value: 0, valueText: "", sign: "", direction: "charging" },
);
assert.deepStrictEqual(
    wattsDisplay(5.0, "unknown"),
    { show: false, value: 0, valueText: "", sign: "", direction: "" },
);

console.log("battery: all checks passed");
