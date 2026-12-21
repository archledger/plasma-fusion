// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

"use strict";
const assert = require("assert");
const fs = require("fs");
const vm = require("vm");
const path = require("path");
const file = path.join(__dirname, "../contents/code/audio-favorites.js");
vm.runInThisContext(fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, ""), { filename: file });
const { outputKey, nextOutput, readFavorites, toggleFavorite, switchCommand, outputLabel,
    unavailableFavorites, starKey, NO_CARD } = globalThis;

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
for (const description of ["Device 12 34 56 78 9A BC", "Headphones 123456789ABC", "USB Unit_4819"]) {
    assert.strictEqual(outputLabel({ description, properties: { "device.serial": "Unit_4819" } }), "", description);
}
const usb = { name: "alsa_output.usb-Audio.stereo", cardIndex: 4, properties: { "device.bus": "usb" } };
const card = { index: 4, properties: { "device.serial": "Unit_4819" } };
const usbKey = outputKey(usb, [card]);
assert.ok(usbKey);
assert.strictEqual(outputKey(usb), "", "a reusable USB name alone cannot identify a favorite");
assert.strictEqual(outputKey({ name: "usb_adapter", properties: { "device.bus": "usb" } }), "");
assert.strictEqual(outputLabel({ ...usb, description: "DAC unit_4819" }, [card]), "");
assert.strictEqual(outputLabel({ ...usb, description: "DAC Unit 4819" }, [card]), "");
assert.strictEqual(outputKey(usb, [{ index: 4, properties: {
    "device.vendor.name": "Example", "device.product.name": "USB Audio", "device.serial": "Example_USB_Audio",
} }]), "", "a vendor and model without a unit serial can repeat");
const replacement = { ...usb, index: 5, cardIndex: 7 };
assert.strictEqual(nextOutput([a, usbKey], [speakers, replacement], speakers,
    [{ index: 7, properties: { "device.serial": "Unit_4820" } }]), null, "same name, different card");
assert.strictEqual(nextOutput([a, usbKey], [speakers, replacement], speakers, [{ ...card, index: 7 }]), replacement);
assert.strictEqual(nextOutput([a], [speakers, usb], usb), speakers, "can switch away from an unidentifiable USB sink");
const unplugged = { ...speakers, ports: [{ availability: 1 }, { availability: 2 }], activePortIndex: 1 };
assert.strictEqual(nextOutput([a, b], [hdmi, unplugged, cans], hdmi, [], 2), cans,
    "skip an unavailable active route even when another port is available");
unplugged.ports[1].availability = 0;
assert.strictEqual(nextOutput([a, b], [hdmi, unplugged, cans], hdmi, [], 2), unplugged);

// Sound lists no virtual or inactive sink, but Plasma's default can be one.
const effects = { name: "easyeffects_sink", description: "Easy Effects Sink", index: 30 };
assert.strictEqual(nextOutput([a, b], devices, effects), speakers,
    "an unlisted default starts at the first favorite");
assert.strictEqual(nextOutput([b, a], devices, effects), cans);
const away = outputKey({ name: "alsa_output.pci-8.analog-stereo" });
assert.strictEqual(nextOutput([away, a, b], devices, effects), speakers,
    "the first favorite that is connected");
const hidden = { name: "alsa_output.pci-4.analog-stereo", description: "Dock", index: 31 };
assert.strictEqual(nextOutput([a, outputKey(hidden), b], devices, hidden), cans,
    "a saved unlisted default keeps its place");
assert.strictEqual(nextOutput([a, b], devices, { ...effects, name: "auto_null" }), null);
// While an output reconnects, the default can be its old object beside the listed new one.
assert.strictEqual(nextOutput([a, b], devices, { ...speakers }), null,
    "an old object with a listed name");
const oldCans = { ...cans, name: "bluez_output.12_34_56_78_9A_BC.2" };
assert.strictEqual(nextOutput([a, b], devices, oldCans), null, "an old object with a listed key");
assert.strictEqual(nextOutput([a, b], [speakers, { ...speakers, index: 15 }, cans], speakers), null,
    "a listed default whose name another listed output shares");
// A USB output reconnects: its old object lost the card, so it has no key; the new one has.
const replacedName = "alsa_output.usb-Desk_Audio-00.analog-stereo";
const deskCard = { index: 8, properties: { "device.bus": "usb", "device.serial": "Desk_1" } };
const replacedCards = [deskCard];
const oldDesk = { name: replacedName, description: "Desk", index: 20, cardIndex: 7 };
const newDesk = { name: replacedName, description: "Desk", index: 21, cardIndex: 8 };
const desk = outputKey(newDesk, replacedCards);
assert.ok(desk && outputKey(oldDesk, replacedCards) === "");
const desks = [speakers, oldDesk, newDesk, cans];
assert.strictEqual(nextOutput([a, desk, b], desks, oldDesk, replacedCards), null,
    "a listed default without a key whose name another listed output shares");
assert.strictEqual(nextOutput([a, desk, b], [speakers, newDesk, cans], oldDesk, replacedCards),
    null, "the same old object while only the new one is listed");
assert.strictEqual(nextOutput([a, b], [speakers, oldDesk, cans], oldDesk, replacedCards), speakers,
    "a listed default without a key and with its own name starts at the first favorite");
const otherUsb = { name: "alsa_output.usb-Other-00.analog-stereo", cardIndex: 9 };
assert.strictEqual(nextOutput([a, b], [speakers, oldDesk, otherUsb, cans], oldDesk, replacedCards),
    speakers, "another output without a key does not block one");
assert.strictEqual(nextOutput([a, b], [speakers, speakers, cans], speakers), null,
    "a default listed twice");
// The destination still has to be unique and connected.
assert.strictEqual(nextOutput([a, b], [speakers, { ...speakers, index: 14 }, cans], effects), null);
const portLost = { ...speakers, ports: [{ availability: 2 }], activePortIndex: 0 };
assert.strictEqual(nextOutput([a, b], [hdmi, portLost, cans], effects, [], 2), cans);
const gone = outputKey({ name: "alsa_output.pci-9.analog-stereo" });
const goneHeadset = outputKey({ name: "bluez_output.AA_BB_CC_DD_EE_FF.1" });
assert.deepStrictEqual(unavailableFavorites([a, gone, b, goneHeadset, usbKey],
    [hdmi, unplugged, reconnected, usb], []), [gone, goneHeadset],
    "only keys without a live output; an unavailable port, a reconnected headset and a USB output "
    + "whose card details have not arrived yet keep theirs");
const twin = { ...speakers, properties: { "device.serial": "other" } };
assert.deepStrictEqual(unavailableFavorites([outputKey(twin), a], [speakers, twin], []), [],
    "outputs sharing a name keep both keys");
assert.deepStrictEqual(unavailableFavorites([a, gone], [], []), [a, gone]);
const dock = n => ({ name: "alsa_output.usb-dock.stereo", properties: { "device.bus": "usb", "device.serial": "unit" + n } });
const retired = Array.from({ length: 32 }, (_, n) => outputKey(dock(n)));
assert.strictEqual(new Set(retired).size, 32);
assert.deepStrictEqual(unavailableFavorites(retired, [dock(32)], []), retired,
    "a sink name that now belongs to one other identified unit leaves the saved units removable");
assert.deepStrictEqual(unavailableFavorites(retired, [dock(5)], []), retired.filter((_, n) => n !== 5));
assert.deepStrictEqual(unavailableFavorites(retired, [dock(32), dock(33)], []), [], "a shared name keeps them");
const unidentified = { name: "alsa_output.usb-dock.stereo", cardIndex: 9, properties: { "device.bus": "usb" } };
assert.deepStrictEqual(unavailableFavorites(retired, [unidentified], []), [], "missing card details keep them");
assert.deepStrictEqual(unavailableFavorites(retired, [unidentified], [{ index: 9, properties: { "device.serial": "unit5" } }]),
    retired.filter((_, n) => n !== 5), "card details that arrive identify the unit");
const waiting = { ...dock(32), cardIndex: 9 };
assert.deepStrictEqual(unavailableFavorites(retired, [waiting], []), [], "a sink serial alone waits for the card details");
assert.deepStrictEqual(unavailableFavorites(retired, [waiting], [{ index: 9, properties: {} }]), retired);
assert.deepStrictEqual(unavailableFavorites(retired, [{ ...dock(32), cardIndex: NO_CARD }], []),
    retired,
    "an output without a card has no card details to wait for");

// A star waits for the card details that complete the output's key.
assert.strictEqual(NO_CARD, 4294967295, "PA_INVALID_INDEX, uint32_t(-1)");
const pci = { name: "alsa_output.pci-1.analog-stereo", cardIndex: 8,
    properties: { "device.bus": "pci" } };
const pciCard = { index: 8, properties: { "device.serial": "unit-test" } };
assert.notStrictEqual(outputKey(pci, []), outputKey(pci, [pciCard]));
assert.strictEqual(starKey(pci, []), "", "no star before the card arrives");
assert.strictEqual(starKey(pci, [{ index: 2, properties: {} }]), "", "nor after it leaves");
assert.strictEqual(starKey(pci, [pciCard]), "sink:alsa_output.pci-1.analog-stereo/unit-test");
assert.strictEqual(starKey({ ...pci, cardIndex: NO_CARD }, []),
    "sink:alsa_output.pci-1.analog-stereo",
    "an output without a card gets its star at once");
assert.strictEqual(starKey(speakers, []), a);
assert.strictEqual(starKey({ name: "bluez_output.12_34_56_78_9A_BC.1", cardIndex: 3 }, []),
    "bt:12_34_56_78_9A_BC", "a Bluetooth key needs only the address");
assert.strictEqual(starKey(usb, [{ index: 4, properties: {} }]), "",
    "a USB output still needs a serial");
// A key saved before the card arrived is neither removed nor rewritten.
assert.deepStrictEqual(unavailableFavorites([outputKey(pci, [])], [pci], [pciCard]), []);
assert.deepStrictEqual(unavailableFavorites([a], [{ ...speakers, properties: { "device.serial": "x" } }], []), [],
    "a saved key without a serial cannot prove that the listed unit differs");
assert.deepStrictEqual(unavailableFavorites([outputKey(twin)], [speakers], []), [], "nor can a listed unit without one");
console.log("Favorite outputs: selection, identity, commands, labels and unavailable favorites passed");
