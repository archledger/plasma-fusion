// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

"use strict";
const assert = require("assert");
const fs = require("fs");
const vm = require("vm");
const path = require("path");
const file = path.join(__dirname, "../contents/code/audio-favorites.js");
vm.runInThisContext(fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, ""), { filename: file });
const { outputKey, nextOutput, readFavorites, toggleFavorite, switchCommand, outputLabel } = globalThis;

const speakers = { name: "alsa_output.pci-1.analog-stereo", description: "Speakers", index: 1 };
const hdmi = { name: "alsa_output.pci-2.hdmi-stereo", description: "HDMI", index: 2 };
const cans = { name: "bluez_output.12_34_56_78_9A_BC.1", description: "Headphones", index: 3 };
const a = outputKey(speakers);
const b = outputKey(cans);
assert.ok(a && b && a !== b);
const devices = [hdmi, cans, speakers];
assert.deepStrictEqual(toggleFavorite([a], b), [a, b]);
assert.deepStrictEqual(toggleFavorite([a, b], a), [b]);
assert.deepStrictEqual(toggleFavorite([b], a), [b, a]);
assert.deepStrictEqual(readFavorites(JSON.stringify([b, a, b])), [b, a]);
for (const bad of ["not json", "{}", "null", "[null, 1, {}, \"\"]", "x".repeat(65536)]) {
    assert.deepStrictEqual(readFavorites(bad), []);
}
assert.strictEqual(nextOutput([a, b], devices, speakers), cans);
assert.strictEqual(nextOutput([a, b], devices, cans), speakers);
assert.strictEqual(nextOutput([a, b], devices, hdmi), speakers);
assert.strictEqual(nextOutput([a, b], [hdmi, cans], hdmi), cans);
assert.strictEqual(nextOutput([a, b], [hdmi, speakers], speakers), null);
assert.strictEqual(nextOutput([], devices, hdmi), null);
assert.strictEqual(nextOutput([a, b], devices, null), null);
assert.strictEqual(nextOutput([a, b], [...devices, { ...speakers, properties: { "device.serial": "other" } }], cans),
    null, "the named switch cannot distinguish two endpoints with the same symbolic name");
assert.notStrictEqual(outputKey({ ...speakers, properties: { "device.serial": "other" } }), a);
assert.strictEqual(outputKey({ ...speakers, properties: { "device.serial": "x".repeat(1024) } }), "");
assert.strictEqual(outputKey({ ...speakers, properties: { "device.serial": "a\nb" } }), "");
assert.strictEqual(nextOutput([a, b], [speakers, cans, { ...cans, index: 14 }], speakers), null);
const reconnected = { ...cans, index: 12, name: "bluez_output.12_34_56_78_9A_BC.7" };
assert.strictEqual(outputKey(reconnected), b);
assert.strictEqual(nextOutput([a, b], [speakers, reconnected], speakers), reconnected);
const impostor = { ...cans, name: "bluez_output.98_76_54_32_10_FF.1" };
assert.strictEqual(nextOutput([a, b], [speakers, impostor], speakers), null);
assert.strictEqual(nextOutput([a, b], [speakers, reconnected, cans], speakers), null);
for (const name of ["", "auto_null", "123", "-n", "@DEFAULT_SINK@", "a;echo", "x y", "a\n", "b".repeat(512)]) {
    assert.strictEqual(outputKey({ name }), "");
    assert.strictEqual(switchCommand({ name }), "");
}
assert.ok(switchCommand(reconnected).endsWith("pactl set-default-sink " + reconnected.name));
assert.strictEqual(outputLabel(cans), "Headphones");
assert.strictEqual(outputLabel({ name: cans.name, description: cans.name }), "");
assert.strictEqual(outputLabel({ description: "Device 12:34:56:78:9A:BC" }), "");
assert.strictEqual(outputLabel({ description: "<b>Device</b>" }), "");
console.log("Favorite outputs: selection, identity, commands and labels passed");
