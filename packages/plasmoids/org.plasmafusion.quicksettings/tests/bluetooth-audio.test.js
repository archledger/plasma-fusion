// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/bluetooth-audio.js (not installed).
// Run: node tests/bluetooth-audio.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "bluetooth-audio.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });

const {
    MAX_LOCKED_DEVICES,
    MAX_SCAN,
    SNAP_WINDOW_MS,
    MAX_SNAPS_PER_WINDOW,
    toSequence,
    normalizeAddress,
    parseLockedDevices,
    serializeLockedDevices,
    toggleLockedDevice,
    isDeviceLocked,
    parseCodecLabel,
    classifyProfile,
    bestA2dpProfileIndex,
    cardMatchesDevice,
    inspectCard,
    recordSnapBack
} = globalThis;

// ------------------------------------------------------------------ constants
assert.strictEqual(MAX_LOCKED_DEVICES, 32, "MAX_LOCKED_DEVICES is 32");
assert.strictEqual(MAX_SCAN, 128, "MAX_SCAN is 128");
assert.strictEqual(SNAP_WINDOW_MS, 5000, "SNAP_WINDOW_MS is 5000");
assert.strictEqual(MAX_SNAPS_PER_WINDOW, 3, "MAX_SNAPS_PER_WINDOW is 3");

// ------------------------------------------------------------------ toSequence()
assert.deepStrictEqual(toSequence(["a", "b"]), ["a", "b"], "plain JS array converts cleanly");
assert.deepStrictEqual(toSequence(["a", "b", "c"], 2), ["a", "b"], "JS array bounded by limit");
assert.deepStrictEqual(toSequence({ 0: "x", 1: "y", length: 2 }), ["x", "y"],
    "Qt 6 QVariantList-like object converts to JS array");
assert.deepStrictEqual(toSequence({ length: 0 }), [], "empty QVariantList-like object converts to []");
assert.strictEqual(toSequence("hello"), null, "string primitive is rejected");
assert.strictEqual(toSequence(new String("hello")), null, "boxed String object is rejected");
assert.strictEqual(toSequence(null), null, "null is rejected");
assert.strictEqual(toSequence(undefined), null, "undefined is rejected");
assert.strictEqual(toSequence(42), null, "number is rejected");
assert.strictEqual(toSequence({}), null, "plain object without length is rejected");
assert.strictEqual(toSequence(() => {}), null, "function is rejected");
assert.strictEqual(toSequence({ length: -1 }), null, "negative length is rejected");
assert.strictEqual(toSequence({ length: 1.5 }), null, "fractional length is rejected");
assert.strictEqual(toSequence({ length: NaN }), null, "NaN length is rejected");
assert.strictEqual(toSequence({ length: Infinity }), null, "Infinity length is rejected");
assert.strictEqual(toSequence({ length: "2", 0: "a", 1: "b" }), null, "non-number length is rejected");
assert.strictEqual(toSequence({ length: 1000000000 }), null, "oversized spoofed QVariantList length is rejected");
assert.strictEqual(toSequence({ 0: "a", 1: "b", 2: "c", length: 3 }, 2), null,
    "QVariantList-like object exceeding explicit limit is rejected");
{
    const src = ["a", "b"];
    const copy = toSequence(src);
    copy.push("c");
    assert.deepStrictEqual(src, ["a", "b"], "toSequence returns a copy and never aliases caller array");
}

// ------------------------------------------------------------------ normalizeAddress()
assert.strictEqual(normalizeAddress("bc:a2:40:6e:1b:04"), "BC:A2:40:6E:1B:04",
    "lowercase colon MAC normalizes to uppercase colon form");
assert.strictEqual(normalizeAddress("  BC:A2:40:6E:1B:04  "), "BC:A2:40:6E:1B:04",
    "surrounding whitespace trimmed");
assert.strictEqual(normalizeAddress("BC_A2_40_6E_1B_04"), "BC:A2:40:6E:1B:04",
    "underscore MAC normalizes to uppercase colon form");
assert.strictEqual(normalizeAddress("bc-a2-40-6e-1b-04"), "BC:A2:40:6E:1B:04",
    "hyphen MAC normalizes to uppercase colon form");
assert.strictEqual(normalizeAddress("/org/bluez/hci0/dev_BC_A2_40_6E_1B_04"), "BC:A2:40:6E:1B:04",
    "BlueZ UBI path normalizes to uppercase colon MAC");
assert.strictEqual(normalizeAddress("/org/bluez/hci12/dev_bc_a2_40_6e_1b_04"), "BC:A2:40:6E:1B:04",
    "BlueZ multi-digit adapter UBI with lowercase hex normalizes");
assert.strictEqual(normalizeAddress(""), "", "empty string returns empty");
assert.strictEqual(normalizeAddress(null), "", "null returns empty");
assert.strictEqual(normalizeAddress(undefined), "", "undefined returns empty");
assert.strictEqual(normalizeAddress(12345), "", "number returns empty");
assert.strictEqual(normalizeAddress("bc:a2:40:6e:1b"), "", "5-octet MAC rejected");
assert.strictEqual(normalizeAddress("bc:a2:40:6e:1b:04:ff"), "", "7-octet MAC rejected");
assert.strictEqual(normalizeAddress("gg:a2:40:6e:1b:04"), "", "non-hex MAC rejected");
assert.strictEqual(normalizeAddress("bc:a2_40:6e:1b:04"), "", "mixed separator MAC rejected");
assert.strictEqual(normalizeAddress("/org/bluez/hci0/dev_1"), "", "short mock UBI rejected");
assert.strictEqual(normalizeAddress("/org/bluez/hci0/dev_BC_A2_40_6E_1B_04/sep1"), "",
    "BlueZ child path after device UBI rejected");
assert.strictEqual(normalizeAddress("constructor"), "", "prototype key rejected");
assert.strictEqual(normalizeAddress("__proto__"), "", "__proto__ rejected");

// ------------------------------------------------------------------ locked device helpers
assert.deepStrictEqual(parseLockedDevices(""), [], "empty string parses to []");
assert.deepStrictEqual(parseLockedDevices("   "), [], "blank string parses to []");
assert.deepStrictEqual(parseLockedDevices(null), [], "null parses to []");
assert.deepStrictEqual(parseLockedDevices(undefined), [], "undefined parses to []");
assert.deepStrictEqual(parseLockedDevices("[bad json"), [], "malformed JSON recovers to []");
assert.deepStrictEqual(parseLockedDevices("{}"), [], "JSON object recovers to []");
assert.deepStrictEqual(parseLockedDevices("42"), [], "JSON number recovers to []");

assert.deepStrictEqual(
    parseLockedDevices('["bc:a2:40:6e:1b:04", "BC_A2_40_6E_1B_04", "invalid", "/org/bluez/hci0/dev_11_22_33_44_55_66"]'),
    ["BC:A2:40:6E:1B:04", "11:22:33:44:55:66"],
    "JSON array string parses, normalizes, deduplicates and drops invalid entries"
);
assert.deepStrictEqual(
    parseLockedDevices("bc:a2:40:6e:1b:04, 11_22_33_44_55_66, BC:A2:40:6E:1B:04, garbage"),
    ["BC:A2:40:6E:1B:04", "11:22:33:44:55:66"],
    "comma-separated string parses and deduplicates"
);
assert.deepStrictEqual(
    parseLockedDevices(["constructor", "__proto__", "toString", "aa:bb:cc:dd:ee:ff", "AA_BB_CC_DD_EE_FF"]),
    ["AA:BB:CC:DD:EE:FF"],
    "array input handles prototype keys safely and deduplicates"
);
assert.deepStrictEqual(
    parseLockedDevices({ 0: "aa:bb:cc:dd:ee:ff", 1: "11:22:33:44:55:66", 2: "AA:BB:CC:DD:EE:FF", length: 3 }),
    ["AA:BB:CC:DD:EE:FF", "11:22:33:44:55:66"],
    "Qt 6 QVariantList input parses and deduplicates"
);
assert.deepStrictEqual(parseLockedDevices({ length: 1000000000 }), [],
    "oversized QVariantList-like object recovers cleanly to []");

// Bound to MAX_LOCKED_DEVICES (32)
{
    const many = [];
    for (let i = 0; i < 45; ++i) {
        const hex = i.toString(16).padStart(2, "0");
        many.push(`aa:bb:cc:dd:ee:${hex}`);
    }
    const parsedMany = parseLockedDevices(many);
    assert.strictEqual(parsedMany.length, 32, "parseLockedDevices caps at 32 unique MACs");
    assert.strictEqual(parsedMany[0], "AA:BB:CC:DD:EE:00");
    assert.strictEqual(parsedMany[31], "AA:BB:CC:DD:EE:1F");
}

// serializeLockedDevices()
assert.strictEqual(serializeLockedDevices([]), "[]", "empty serializes to []");
assert.strictEqual(
    serializeLockedDevices({ 0: "bc:a2:40:6e:1b:04", 1: "BC_A2_40_6E_1B_04", length: 2 }),
    '["BC:A2:40:6E:1B:04"]',
    "serializeLockedDevices normalizes QVariantList and returns compact JSON"
);

// isDeviceLocked() & toggleLockedDevice() immutability and cap
{
    const initial = ["BC:A2:40:6E:1B:04"];
    assert.strictEqual(isDeviceLocked(initial, "bc:a2:40:6e:1b:04"), true, "matches lowercase colon MAC");
    assert.strictEqual(isDeviceLocked(initial, "/org/bluez/hci0/dev_BC_A2_40_6E_1B_04"), true, "matches UBI");
    assert.strictEqual(isDeviceLocked(initial, "11:22:33:44:55:66"), false, "non-member returns false");
    assert.strictEqual(isDeviceLocked(initial, "invalid"), false, "invalid address returns false");
    assert.strictEqual(isDeviceLocked({ 0: "bc:a2:40:6e:1b:04", length: 1 }, "BC_A2_40_6E_1B_04"), true,
        "isDeviceLocked works with QVariantList input");

    const added = toggleLockedDevice(initial, "11:22:33:44:55:66");
    assert.deepStrictEqual(initial, ["BC:A2:40:6E:1B:04"], "toggleLockedDevice does not mutate input array");
    assert.deepStrictEqual(added, ["BC:A2:40:6E:1B:04", "11:22:33:44:55:66"], "adds unlocked MAC");

    const removed = toggleLockedDevice(added, "bc_a2_40_6e_1b_04");
    assert.deepStrictEqual(added, ["BC:A2:40:6E:1B:04", "11:22:33:44:55:66"], "removal does not mutate input");
    assert.deepStrictEqual(removed, ["11:22:33:44:55:66"], "removes locked MAC regardless of input format");

    const unchanged = toggleLockedDevice(removed, "not-a-mac");
    assert.deepStrictEqual(unchanged, ["11:22:33:44:55:66"], "invalid address leaves list unchanged");
    assert.notStrictEqual(unchanged, removed, "invalid toggle still returns fresh array copy");

    const full = [];
    for (let i = 0; i < 32; ++i) {
        full.push(`00:11:22:33:44:${i.toString(16).padStart(2, "0")}`);
    }
    const over = toggleLockedDevice(full, "ff:ee:dd:cc:bb:aa");
    assert.strictEqual(over.length, 32, "toggleLockedDevice stays bounded at MAX_LOCKED_DEVICES");
    assert.strictEqual(isDeviceLocked(over, "FF:EE:DD:CC:BB:AA"), true, "newly locked device is included at cap");
}

// ------------------------------------------------------------------ parseCodecLabel()
const codecCases = [
    ["a2dp-sink-ldac", "", "LDAC"],
    ["a2dp-sink-aptx_hd", "", "aptX HD"],
    ["a2dp-sink-aptx_ll", "", "aptX LL"],
    ["a2dp-sink-aptx_ll_duplex", "", "aptX LL"],
    ["a2dp-sink-aptx", "", "aptX"],
    ["a2dp-duplex-aptx", "", "aptX"],
    ["a2dp-sink-aac", "", "AAC"],
    ["a2dp-duplex-aac", "", "AAC"],
    ["a2dp-sink-sbc_xq", "", "SBC-XQ"],
    ["a2dp-duplex-sbc_xq", "", "SBC-XQ"],
    ["a2dp-sink-sbc", "", "SBC"],
    ["a2dp-duplex-sbc", "", "SBC"],
    ["a2dp-sink-opus_05", "", "Opus"],
    ["a2dp-sink-opus_05_duplex", "", "Opus"],
    ["a2dp-sink-opus_g", "", "Opus"],
    ["a2dp-sink-lc3", "", "LC3"],
    ["a2dp-sink-lc3plus_hr", "", "LC3"],
    ["bap-sink", "", "LC3"],
    ["bap-duplex", "", "LC3"],
    ["a2dp-sink-faststream", "", "FastStream"],
    ["a2dp-sink-faststream_duplex", "", "FastStream"],
    ["headset-head-unit-lc3_swb", "", "LC3"],
    ["headset-head-unit-msbc", "", "mSBC"],
    ["headset-head-unit-cvsd", "", "CVSD"],
    // Generic profileName with description codec fallback
    ["a2dp-sink", "High Fidelity Playback (A2DP Sink, codec LDAC)", "LDAC"],
    ["a2dp-sink", "High Fidelity Playback (A2DP Sink, codec SBC-XQ)", "SBC-XQ"],
    ["a2dp-sink", "High Fidelity Playback (A2DP Sink, codec APTX-HD)", "aptX HD"],
    ["a2dp-sink", "High Fidelity Playback (A2DP Sink, codec aptX-HD)", "aptX HD"],
    ["a2dp-sink", "High Fidelity Playback (A2DP Sink, codec AAC)", "AAC"],
    ["a2dp-sink", "Wiedergabe hoher Qualität (A2DP-Ziel, Codec LDAC)", "LDAC"],
    ["headset-head-unit", "Headset Head Unit (HSP/HFP, codec MSBC)", "mSBC"],
    ["headset-head-unit", "Headset Head Unit (HSP/HFP, codec CVSD)", "CVSD"],
    ["headset-head-unit", "Headset Head Unit (HSP/HFP, codec LC3-SWB)", "LC3"],
    // Generic profileName without codec in description -> profile family fallback
    ["a2dp-sink", "High Fidelity Playback (A2DP Sink)", "A2DP"],
    ["a2dp-duplex", "High Fidelity Duplex", "A2DP"],
    ["headset-head-unit", "Headset Head Unit (HSP/HFP)", "HFP"],
    ["handsfree-head-unit", "Handsfree", "HFP"],
    // Off and non-Bluetooth profiles
    ["off", "Off", ""],
    ["output:analog-stereo", "Analog Stereo Output", ""],
    ["", "", ""],
    [null, null, ""]
];
for (const [name, desc, expected] of codecCases) {
    assert.strictEqual(
        parseCodecLabel(name, desc),
        expected,
        `parseCodecLabel(${JSON.stringify(name)}, ${JSON.stringify(desc)}) === ${JSON.stringify(expected)}`
    );
}
// profileName takes precedence over description
assert.strictEqual(
    parseCodecLabel("a2dp-sink-ldac", "High Fidelity Playback (A2DP Sink, codec SBC)"),
    "LDAC",
    "profileName codec takes precedence over description"
);

// ------------------------------------------------------------------ classifyProfile()
assert.strictEqual(classifyProfile("a2dp-sink-ldac"), "a2dp");
assert.strictEqual(classifyProfile("a2dp-sink"), "a2dp");
assert.strictEqual(classifyProfile("a2dp-duplex-aac"), "a2dp");
assert.strictEqual(classifyProfile("bap-sink"), "a2dp");
assert.strictEqual(classifyProfile("A2DP-SINK-SBC"), "a2dp");
assert.strictEqual(classifyProfile("headset-head-unit"), "hfp");
assert.strictEqual(classifyProfile("headset-head-unit-msbc"), "hfp");
assert.strictEqual(classifyProfile("handsfree-head-unit"), "hfp");
assert.strictEqual(classifyProfile("off"), "off");
assert.strictEqual(classifyProfile("OFF"), "off");
assert.strictEqual(classifyProfile("bap-duplex"), "other");
assert.strictEqual(classifyProfile("output:analog-stereo"), "other");
assert.strictEqual(classifyProfile(""), "other");
assert.strictEqual(classifyProfile(null), "other");

// ------------------------------------------------------------------ bestA2dpProfileIndex()
{
    const profiles = [
        { name: "off", priority: 0, availability: 1 },
        { name: "headset-head-unit-msbc", priority: 2000, availability: 1 },
        { name: "a2dp-sink-sbc", priority: 512, availability: 1 },
        { name: "a2dp-sink-ldac", priority: 1024, availability: 0 }, // Unknown availability allowed
        { name: "a2dp-duplex-aac", priority: 4096, availability: 1 }, // duplex loses to pure sink
        { name: "a2dp-sink-aptx_hd", priority: 9999, availability: 2 } // Unavailable rejected
    ];
    assert.strictEqual(bestA2dpProfileIndex(profiles), 3,
        "picks highest-priority available/unknown a2dp-sink over duplex and skips unavailable");

    // QVariantList-like profiles object
    const qvProfiles = {
        0: { name: "off", priority: 0, availability: 1 },
        1: { name: "a2dp-duplex-aac", priority: 900, availability: 1 },
        2: { name: "headset-head-unit", priority: 500, availability: 1 },
        length: 3
    };
    assert.strictEqual(bestA2dpProfileIndex(qvProfiles), 1,
        "falls back to a2dp-duplex when no a2dp-sink exists (QVariantList)");

    // No A2DP profile at all (HFP-only mono headset)
    assert.strictEqual(
        bestA2dpProfileIndex([
            { name: "off", priority: 0, availability: 1 },
            { name: "headset-head-unit-cvsd", priority: 100, availability: 1 }
        ]),
        -1,
        "returns -1 when no A2DP profile exists"
    );

    // String/boolean availability rejection
    assert.strictEqual(
        bestA2dpProfileIndex([
            { name: "a2dp-sink-ldac", priority: 1000, availability: "unavailable" },
            { name: "a2dp-sink-aac", priority: 900, available: false },
            { name: "a2dp-sink-sbc", priority: 500, availability: "available" }
        ]),
        2,
        "rejects string unavailable and boolean available:false"
    );

    // bap-sink is preferred as sink tier too
    assert.strictEqual(
        bestA2dpProfileIndex([
            { name: "a2dp-duplex-sbc", priority: 1000, availability: 1 },
            { name: "bap-sink", priority: 500, availability: 1 }
        ]),
        1,
        "bap-sink ranks in sink tier above a2dp-duplex"
    );

    // Oversized spoofed profile list rejected cleanly
    assert.strictEqual(bestA2dpProfileIndex({ length: 1000000000 }), -1,
        "oversized spoofed profiles object returns -1");
    assert.strictEqual(bestA2dpProfileIndex(null), -1, "null profiles returns -1");
}

// ------------------------------------------------------------------ cardMatchesDevice()
{
    const ubi = "/org/bluez/hci0/dev_BC_A2_40_6E_1B_04";
    const addr = "bc:a2:40:6e:1b:04";

    assert.strictEqual(
        cardMatchesDevice({ name: "some_card", properties: { "api.bluez5.path": ubi } }, ubi, ""),
        true,
        "matches by api.bluez5.path === ubi"
    );
    assert.strictEqual(
        cardMatchesDevice({ name: "some_card", properties: { "api.bluez5.address": "BC:A2:40:6E:1B:04" } }, "", addr),
        true,
        "matches by api.bluez5.address"
    );
    assert.strictEqual(
        cardMatchesDevice({ name: "some_card", properties: { "device.string": "bc:a2:40:6e:1b:04" } }, "", "BC_A2_40_6E_1B_04"),
        true,
        "matches by device.string normalized"
    );
    assert.strictEqual(
        cardMatchesDevice({ name: "bluez_card.BC_A2_40_6E_1B_04", properties: {} }, "", addr),
        true,
        "matches by bluez_card.<MAC> name"
    );
    assert.strictEqual(
        cardMatchesDevice({ name: "bluez_card.bc_a2_40_6e_1b_04", properties: {} }, "", addr),
        true,
        "matches by lowercase bluez_card.<mac> name"
    );
    assert.strictEqual(
        cardMatchesDevice({ name: "bluez_card.BC_A2_40_6E_1B_04", properties: {} }, ubi, ""),
        true,
        "matches by bluez_card name using MAC derived from UBI when address is omitted"
    );
    assert.strictEqual(
        cardMatchesDevice({ name: "alsa_card.pci-0000_00_1f.3", properties: { "device.string": "0" } }, ubi, addr),
        false,
        "non-Bluetooth ALSA card never matches"
    );
    assert.strictEqual(
        cardMatchesDevice({ name: "bluez_card.11_22_33_44_55_66", properties: {} }, ubi, addr),
        false,
        "different Bluetooth MAC does not match"
    );
    assert.strictEqual(cardMatchesDevice(null, ubi, addr), false, "null card returns false");
}

// ------------------------------------------------------------------ inspectCard()
{
    const empty = inspectCard(null, []);
    assert.deepStrictEqual(empty, {
        hasCard: false,
        address: "",
        activeProfileName: "",
        codecLabel: "",
        profileKind: "other",
        isA2dp: false,
        isHfp: false,
        bestA2dpIndex: -1,
        canLockA2dp: false,
        locked: false
    }, "inspectCard(null) returns safe empty shape");

    const card = {
        name: "bluez_card.BC_A2_40_6E_1B_04",
        properties: {
            "api.bluez5.path": "/org/bluez/hci0/dev_BC_A2_40_6E_1B_04",
            "api.bluez5.address": "bc:a2:40:6e:1b:04"
        },
        activeProfileIndex: 1,
        profiles: [
            { name: "off", description: "Off", priority: 0, availability: 1 },
            { name: "a2dp-sink-ldac", description: "High Fidelity Playback (A2DP Sink, codec LDAC)", priority: 1024, availability: 1 },
            { name: "headset-head-unit-msbc", description: "Headset Head Unit (HSP/HFP, codec mSBC)", priority: 512, availability: 1 }
        ]
    };

    const infoA2dp = inspectCard(card, ["BC:A2:40:6E:1B:04"]);
    assert.deepStrictEqual(infoA2dp, {
        hasCard: true,
        address: "BC:A2:40:6E:1B:04",
        activeProfileName: "a2dp-sink-ldac",
        codecLabel: "LDAC",
        profileKind: "a2dp",
        isA2dp: true,
        isHfp: false,
        bestA2dpIndex: 1,
        canLockA2dp: true,
        locked: true
    }, "inspectCard returns complete locked A2DP state");

    const hfpCard = Object.assign({}, card, { activeProfileIndex: 2 });
    const infoHfp = inspectCard(hfpCard, []);
    assert.deepStrictEqual(infoHfp, {
        hasCard: true,
        address: "BC:A2:40:6E:1B:04",
        activeProfileName: "headset-head-unit-msbc",
        codecLabel: "mSBC",
        profileKind: "hfp",
        isA2dp: false,
        isHfp: true,
        bestA2dpIndex: 1,
        canLockA2dp: true,
        locked: false
    }, "inspectCard reports unlocked HFP state with bestA2dpIndex");

    const hfpOnlyCard = {
        name: "bluez_card.AA_BB_CC_DD_EE_FF",
        properties: {},
        activeProfileIndex: 1,
        profiles: [
            { name: "off", description: "Off", priority: 0, availability: 1 },
            { name: "headset-head-unit", description: "Headset Head Unit (HSP/HFP)", priority: 100, availability: 1 }
        ]
    };
    const infoMono = inspectCard(hfpOnlyCard, []);
    assert.strictEqual(infoMono.canLockA2dp, false, "HFP-only headset cannot lock A2DP");
    assert.strictEqual(infoMono.codecLabel, "HFP", "HFP-only headset shows HFP label");
}

// ------------------------------------------------------------------ recordSnapBack() cooldown
{
    let h = [];
    let r = recordSnapBack(h, 1000);
    assert.strictEqual(r.allowed, true, "snap 1 allowed");
    h = r.timestamps;
    r = recordSnapBack(h, 2000);
    assert.strictEqual(r.allowed, true, "snap 2 allowed");
    h = r.timestamps;
    r = recordSnapBack(h, 3000);
    assert.strictEqual(r.allowed, true, "snap 3 allowed");
    h = r.timestamps;
    r = recordSnapBack(h, 4000);
    assert.strictEqual(r.allowed, false, "snap 4 within 5 s blocked to prevent infinite loop");
    assert.strictEqual(r.timestamps.length, 3, "blocked attempt does not grow history");

    // Once earliest timestamp falls outside the 5 s window, snapping is allowed again
    r = recordSnapBack(r.timestamps, 6001);
    assert.strictEqual(r.allowed, true, "snap allowed again after 5 s window rolls past oldest attempt");
    assert.deepStrictEqual(r.timestamps, [2000, 3000, 6001]);
}

console.log("bluetooth-audio: all checks passed");
