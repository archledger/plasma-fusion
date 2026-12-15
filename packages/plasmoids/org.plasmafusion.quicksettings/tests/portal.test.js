// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/portal.js (not installed). Run: node tests/portal.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "portal.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });
const { isSafePortalUrl, parseHelperResult, helperCommand } = globalThis;

// Valid portal URLs (HTTPS cloud splash, private HTTP gateways, verified non-HSTS fallback).
for (const url of [
    "https://na.network-auth.com/splash/login?base_grant_url=https%3A%2F%2Fn1.meraki.com",
    "https://portal.hotel.example:8443/auth?session=abc-123#top",
    "http://192.168.180.1/login.html",
    "http://10.0.0.1:8080/portal",
    "http://172.16.0.1/splash",
    "http://networkcheck.kde.org/",
    "http://[fd00::1]/login",
]) {
    assert.strictEqual(isSafePortalUrl(url), true, "expected valid: " + url);
}

// Rejected schemes, control characters, credentials, length, malformed ports.
for (const url of [
    "",
    "   ",
    null,
    undefined,
    "javascript:alert(1)",
    "JAVASCRIPT:alert(1)",
    "file:///etc/passwd",
    "data:text/html,hi",
    "blob:https://example.com/uuid",
    "ftp://portal.example/login",
    "chrome://settings",
    "about:blank",
    "https://portal.example/login\r\nX: 1",
    "https://portal.example/login\n",
    "https://portal.example/login\x00",
    "https://portal.example/login with spaces",
    "https://portal.example/a\\b",
    "https://user:pass@portal.example/login",
    "https://trusted.example@evil.example/login",
    "https://portal.example/" + "a".repeat(2048),
    "https://portal.example:0/",
    "https://portal.example:70000/",
    "https://portal.example:000443/login",
    "https://portal.example:/login",
    "http://[fd00::1]:/login",
    "http://[fd00::1]:000080/login",
    "https://",
]) {
    assert.strictEqual(isSafePortalUrl(url), false, "expected rejected: " + String(url).slice(0, 60));
}

// Exact UTF-8 byte boundary (2048 bytes accepted, 2049 rejected) matching Python validate_url().
const prefix = "https://portal.example/";
assert.strictEqual(isSafePortalUrl(prefix + "a".repeat(2048 - prefix.length)), true, "exact 2048 ASCII bytes");
assert.strictEqual(isSafePortalUrl(prefix + "a".repeat(2049 - prefix.length)), false, "2049 ASCII bytes rejected");
// Supplementary-plane U+1F600 is 4 UTF-8 bytes (2 UTF-16 code units, 1 Python code point).
const exactEmoji = prefix + "a" + "\u{1F600}".repeat(506);
const overEmoji = prefix + "aa" + "\u{1F600}".repeat(506);
assert.strictEqual(Buffer.byteLength(exactEmoji, "utf8"), 2048);
assert.strictEqual(Buffer.byteLength(overEmoji, "utf8"), 2049);
assert.strictEqual(isSafePortalUrl(exactEmoji), true, "exact 2048 UTF-8 bytes with supplementary chars");
assert.strictEqual(isSafePortalUrl(overEmoji), false, "2049 UTF-8 bytes with supplementary chars rejected");
// 2-byte and 3-byte UTF-8 characters plus lone surrogates.
const exactTwoByte = prefix + "a" + "\u00E9".repeat(1012);
assert.strictEqual(Buffer.byteLength(exactTwoByte, "utf8"), 2048);
assert.strictEqual(isSafePortalUrl(exactTwoByte), true, "exact 2048 UTF-8 bytes with 2-byte chars");
assert.strictEqual(isSafePortalUrl(exactTwoByte + "x"), false, "2049 UTF-8 bytes with 2-byte chars rejected");
const exactThreeByte = prefix + "aa" + "\u20AC".repeat(674) + "x";
assert.strictEqual(Buffer.byteLength(exactThreeByte, "utf8"), 2048);
assert.strictEqual(isSafePortalUrl(exactThreeByte), true, "exact 2048 UTF-8 bytes with 3-byte chars");
assert.strictEqual(isSafePortalUrl(exactThreeByte + "x"), false, "2049 UTF-8 bytes with 3-byte chars rejected");
assert.strictEqual(isSafePortalUrl(prefix + "\uD800"), false, "lone high surrogate rejected");
assert.strictEqual(isSafePortalUrl(prefix + "\uDC00"), false, "lone low surrogate rejected");

// Rejected loopback, unspecified, multicast, IPv4-mapped loopback, numeric/hex IP bypasses.
for (const url of [
    "http://127.0.0.1/admin",
    "http://127.0.0.2:631/",
    "https://localhost/login",
    "https://sub.localhost/login",
    "http://[::1]/admin",
    "http://[::ffff:127.0.0.1]/admin",
    "http://[::ffff:7f00:1]/admin",
    "http://0.0.0.0/",
    "http://[::]/",
    "http://2130706433/",
    "http://0x7f000001/",
    "http://127.1/",
    "http://0177.0.0.1/",
    "http://224.0.0.1/",
]) {
    assert.strictEqual(isSafePortalUrl(url), false, "expected loopback/local rejected: " + url);
}
assert.strictEqual(isSafePortalUrl("http://127.0.0.1:8080/login", true), true, "allowLoopback for tests");

// Rejected HSTS-preloaded probe hosts on HTTP and probe hosts on HTTPS.
for (const url of [
    "http://fedoraproject.org/static/hotspot.txt",
    "http://sub.fedoraproject.org/login",
    "http://ping.archlinux.org/nm-check.txt",
    "http://archlinux.org/",
    "http://nmcheck.gnome.org/check_network_status.txt",
    "http://gnome.org/",
    "https://fedoraproject.org/static/hotspot.txt",
    "https://ping.archlinux.org/nm-check.txt",
    "https://nmcheck.gnome.org/check_network_status.txt",
    "https://networkcheck.kde.org/",
]) {
    assert.strictEqual(isSafePortalUrl(url), false, "expected HSTS/probe rejected: " + url);
}

// Helper JSON parsing and defense-in-depth re-validation.
assert.deepStrictEqual(
    parseHelperResult(0, '{"status":"open","url":"https://na.network-auth.com/splash","source":"http-redirect"}\n'),
    { action: "open", url: "https://na.network-auth.com/splash", source: "http-redirect" },
);
assert.deepStrictEqual(
    parseHelperResult(0, '{"status":"online","source":"http-probe"}\n'),
    { action: "online", source: "http-probe" },
);
assert.deepStrictEqual(
    parseHelperResult(0, '{"status":"open","url":"javascript:alert(1)","source":"http-redirect"}\n'),
    { action: "error", code: "unsafe_url" },
    "malicious URL from helper is rejected in QML too",
);
assert.deepStrictEqual(
    parseHelperResult(0, '{"status":"open","url":"http://fedoraproject.org/static/hotspot.txt"}\n'),
    { action: "error", code: "unsafe_url" },
    "HSTS HTTP probe URL is rejected in QML too",
);
assert.deepStrictEqual(
    parseHelperResult(0, '{"status":"error","code":"timeout"}\n'),
    { action: "error", code: "timeout" },
);
assert.deepStrictEqual(
    parseHelperResult(0, '{"status":"error","code":"missing_helper"}\n'),
    { action: "error", code: "missing_helper" },
);
assert.deepStrictEqual(
    parseHelperResult(1, '{"status":"open","url":"https://portal.example/login"}\n'),
    { action: "error", code: "failed" },
    "non-zero exit code never opens a URL",
);
assert.deepStrictEqual(
    parseHelperResult(0, "not json"),
    { action: "error", code: "failed" },
);

const cmd = helperCommand();
assert.ok(cmd.includes("plasma-fusion-portal-login") && cmd.includes("resolve"), "constant lookup command");
assert.ok(cmd.includes("missing_helper"), "missing helper fallback JSON");

console.log("portal.test.js: ok");
