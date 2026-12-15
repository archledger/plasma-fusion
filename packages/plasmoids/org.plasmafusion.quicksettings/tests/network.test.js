// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/network.js (not installed). Run: node tests/network.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "network.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });
const { isLocked, isLimited, baseIcon, signalLevel, fallbackActive, classify, vpnNames } = globalThis;

// -locked and -limited detection and baseIcon stripping.
assert.strictEqual(isLocked("network-wireless-80-locked"), true, "Wi-Fi -locked");
assert.strictEqual(isLocked("network-wired-activated-locked"), true, "wired -locked");
assert.strictEqual(isLocked("network-wireless-80-limited-locked"), true, "limited + -locked");
assert.strictEqual(isLocked("-locked"), true, "bare -locked from WireGuard startup");
assert.strictEqual(isLocked("network-wireless-80"), false, "plain Wi-Fi is not locked");
assert.strictEqual(isLocked("network-vpn"), false, "network-vpn without -locked suffix");
assert.strictEqual(isLocked(""), false, "empty icon is not locked");
assert.strictEqual(isLocked(undefined), false, "undefined icon is not locked");

assert.strictEqual(isLimited("network-wireless-80-limited"), true, "Wi-Fi -limited");
assert.strictEqual(isLimited("network-wired-activated-limited"), true, "wired -limited");
assert.strictEqual(isLimited("network-wireless-80-limited-locked"), true, "-limited-locked");
assert.strictEqual(isLimited("network-wireless-80-locked"), false, "-locked alone is not limited");
assert.strictEqual(isLimited(""), false, "empty icon is not limited");
assert.strictEqual(isLimited(undefined), false, "undefined icon is not limited");

assert.strictEqual(baseIcon("network-wireless-80-locked"), "network-wireless-80", "strip -locked");
assert.strictEqual(baseIcon("network-wireless-80-limited"), "network-wireless-80", "strip -limited");
assert.strictEqual(baseIcon("network-wireless-80-limited-locked"), "network-wireless-80", "strip -limited-locked");
assert.strictEqual(baseIcon("-locked"), "", "bare -locked leaves empty base");
assert.strictEqual(baseIcon(""), "", "empty stays empty");

// Signal strength to 1..4 bars.
assert.strictEqual(signalLevel(100), 4, "100% -> 4 bars");
assert.strictEqual(signalLevel(80), 4, "80% -> 4 bars");
assert.strictEqual(signalLevel(79), 3, "79% -> 3 bars");
assert.strictEqual(signalLevel(60), 3, "60% -> 3 bars");
assert.strictEqual(signalLevel(59), 2, "59% -> 2 bars");
assert.strictEqual(signalLevel(40), 2, "40% -> 2 bars");
assert.strictEqual(signalLevel(39), 1, "39% -> 1 bar");
assert.strictEqual(signalLevel(0), 1, "0% -> 1 bar");
assert.strictEqual(signalLevel(-5), 0, "negative signal -> 0");
assert.strictEqual(signalLevel(NaN), 0, "NaN signal -> 0");

// Normal classification from ConnectionIcon.
assert.deepStrictEqual(classify("network-wireless-100", false, true, true, [], false, ""),
                       { kind: "wifi", level: 4, limited: false }, "Wi-Fi 100");
assert.deepStrictEqual(classify("network-wireless-80-locked", false, true, true, [], false, ""),
                       { kind: "wifi", level: 4, limited: false }, "Wi-Fi 80 with VPN");
assert.deepStrictEqual(classify("network-wireless-60-limited", false, true, true, [], false, ""),
                       { kind: "wifi", level: 3, limited: true }, "Wi-Fi 60 limited");
assert.deepStrictEqual(classify("network-wireless-40-limited-locked", false, true, true, [], false, ""),
                       { kind: "wifi", level: 2, limited: true }, "Wi-Fi 40 limited + VPN");
assert.deepStrictEqual(classify("network-wireless-20-locked", false, true, true, [], false, ""),
                       { kind: "wifi", level: 1, limited: false }, "Wi-Fi 20 with VPN");
assert.deepStrictEqual(classify("network-wireless-00", false, true, true, [], false, ""),
                       { kind: "wifi", level: 1, limited: false }, "Wi-Fi 00");
assert.deepStrictEqual(classify("network-wired-activated-locked", false, true, true, [], false, ""),
                       { kind: "wired", level: 0, limited: false }, "wired with VPN");
assert.deepStrictEqual(classify("network-wired-activated-limited", false, false, false, [], false, ""),
                       { kind: "wired", level: 0, limited: true }, "wired limited");
assert.deepStrictEqual(classify("network-vpn", false, false, false, [], false, ""),
                       { kind: "wired", level: 0, limited: false }, "network-vpn preserves wired fallback");
assert.deepStrictEqual(classify("network-mobile-80-lte-locked", false, false, false, [], false, ""),
                       { kind: "mobile", level: 0, limited: false }, "mobile with VPN");
assert.deepStrictEqual(classify("network-mobile-available-locked", false, false, false, [], false, ""),
                       { kind: "none", level: 0, limited: false }, "mobile-available is not active mobile");
assert.deepStrictEqual(classify("network-flightmode-on", false, true, false, [{ kind: "wired", signal: 0 }], false, ""),
                       { kind: "airplane", level: 0, limited: false }, "flightmode icon");
assert.deepStrictEqual(classify("network-wireless-80-locked", true, true, true, [{ kind: "wifi", signal: 80 }], false, ""),
                       { kind: "airplane", level: 0, limited: false }, "airplane flag overrides active rows");

// Full-tunnel WireGuard recovery: bare "-locked", empty "", and plasma-nm 6.8.4 disconnected icons.
const wifiRow = { kind: "wifi", signal: 82, name: "HomeWiFi", ssid: "HomeWiFi" };
const weakWifiRow = { kind: "wifi", signal: 25, name: "Cafe", ssid: "Cafe" };
const wiredRow = { kind: "wired", signal: 0 };
const mobileRow = { kind: "mobile", signal: 0 };
const hotspotRow = { kind: "wifi", signal: 100, name: "FusionHotspot", ssid: "FusionHotspot" };

for (const icon of ["", "-locked", "network-wireless-disconnected", "network-wired-disconnected", "network-unavailable"]) {
    assert.deepStrictEqual(classify(icon, false, true, true, [wifiRow], false, ""),
                           { kind: "wifi", level: 4, limited: false }, "recover Wi-Fi from " + JSON.stringify(icon));
    assert.deepStrictEqual(classify(icon, false, true, true, [weakWifiRow], false, ""),
                           { kind: "wifi", level: 1, limited: false }, "recover weak Wi-Fi from " + JSON.stringify(icon));
    assert.deepStrictEqual(classify(icon, false, false, false, [wiredRow], false, ""),
                           { kind: "wired", level: 0, limited: false }, "recover wired from " + JSON.stringify(icon));
    assert.deepStrictEqual(classify(icon, false, true, true, [wifiRow, wiredRow], false, ""),
                           { kind: "wired", level: 0, limited: false }, "wired beats Wi-Fi for " + JSON.stringify(icon));
    assert.deepStrictEqual(classify(icon, false, false, false, [mobileRow], false, ""),
                           { kind: "mobile", level: 0, limited: false }, "recover mobile from " + JSON.stringify(icon));
    assert.deepStrictEqual(classify(icon, false, true, true, [mobileRow, wifiRow], false, ""),
                           { kind: "wifi", level: 4, limited: false }, "Wi-Fi beats mobile for " + JSON.stringify(icon));
}

// Hotspot exclusion and wifi-off / wifi-idle / none fallbacks.
assert.strictEqual(fallbackActive([hotspotRow], true, true, "FusionHotspot"), null,
                   "active hotspot is excluded from Wi-Fi recovery");
assert.deepStrictEqual(classify("-locked", false, true, true, [hotspotRow], true, "FusionHotspot"),
                       { kind: "wifi-idle", level: 0, limited: false }, "hotspot alone falls back to wifi-idle");
assert.deepStrictEqual(classify("-locked", false, true, true, [hotspotRow, wiredRow], true, "FusionHotspot"),
                       { kind: "wired", level: 0, limited: false }, "hotspot excluded, wired still recovered");
assert.deepStrictEqual(classify("-locked", false, true, false, [wifiRow], false, ""),
                       { kind: "wifi-off", level: 0, limited: false }, "Wi-Fi disabled does not recover Wi-Fi");
assert.deepStrictEqual(classify("", false, true, false, [], false, ""),
                       { kind: "wifi-off", level: 0, limited: false }, "Wi-Fi radio off");
assert.deepStrictEqual(classify("", false, true, true, [], false, ""),
                       { kind: "wifi-idle", level: 0, limited: false }, "Wi-Fi radio idle");
assert.deepStrictEqual(classify("-locked", false, false, false, [], false, ""),
                       { kind: "none", level: 0, limited: false }, "solo VPN with no underlying interface");

// Active VPN names formatting.
assert.strictEqual(vpnNames([]), "", "no VPNs");
assert.strictEqual(vpnNames(undefined), "", "undefined VPN list");
assert.strictEqual(vpnNames(["", "   "]), "", "unnamed VPNs");
assert.strictEqual(vpnNames(["Office VPN"]), "Office VPN", "single VPN");
assert.strictEqual(vpnNames(["Office VPN", "Work WG"]), "Office VPN, Work WG", "multiple VPNs");
assert.strictEqual(vpnNames(["Work WG", "Work WG", "  Office VPN  "]), "Work WG, Office VPN",
                   "deduplicates and trims VPN names");

console.log("network: all checks passed");
