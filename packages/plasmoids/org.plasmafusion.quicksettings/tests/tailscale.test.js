// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/tailscale.js (not installed). Run: node tests/tailscale.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "tailscale.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });
const {
    MAX_EXIT_NODES,
    TARGET_RE,
    isSafeTarget,
    parseStatus,
    setExitNodeCommand,
    isOperatorPermissionError,
    statusCommand,
    summarizeError,
} = globalThis;

// Exported constants.
assert.strictEqual(MAX_EXIT_NODES, 64, "MAX_EXIT_NODES must be 64");
assert.ok(TARGET_RE instanceof RegExp, "TARGET_RE must be a RegExp");

// Valid Tailscale exit-node targets.
for (const target of [
    "100.64.0.1",
    "100.100.100.100",
    "fd7a:115c:a1e0::1",
    "us-nyc-wg-001.mullvad.ts.net",
    "home_exit-01.tail1234.ts.net",
    "home-router",
    "n12345CNTRL",
    "a".repeat(128),
]) {
    assert.strictEqual(isSafeTarget(target), true, "expected valid target: " + target);
}

// Rejected targets: empty, non-string, leading dash (flag injection), traversal, metacharacters, length.
for (const target of [
    "",
    "   ",
    null,
    undefined,
    123,
    {},
    "-",
    "-h",
    "--exit-node=100.64.0.1",
    "--advertise-routes=0.0.0.0/0",
    ".",
    "..",
    ".hidden",
    "foo..bar",
    "../etc/passwd",
    "100.64.0.1; id",
    "100.64.0.1 && whoami",
    "100.64.0.1 | cat /etc/passwd",
    "$(whoami)",
    "`id`",
    "node'test",
    'node"test',
    "node with space",
    "node\n100.64.0.1",
    "node\t100.64.0.1",
    "node\x00",
    "a/b",
    "a\\b",
    "node$USER",
    "node*",
    "node?",
    "a".repeat(129),
]) {
    assert.strictEqual(isSafeTarget(target), false, "expected rejected target: " + String(target).slice(0, 40));
}

// Command construction for clearing, selecting, and rejecting targets.
assert.strictEqual(setExitNodeCommand(""), "tailscale set --exit-node= 2>&1");
assert.strictEqual(setExitNodeCommand("100.64.0.10"), "tailscale set --exit-node=100.64.0.10 2>&1");
assert.strictEqual(
    setExitNodeCommand("us-nyc.tail1234.ts.net"),
    "tailscale set --exit-node=us-nyc.tail1234.ts.net 2>&1",
);
assert.strictEqual(
    setExitNodeCommand("fd7a:115c:a1e0::10"),
    "tailscale set --exit-node=fd7a:115c:a1e0::10 2>&1",
);
for (const bad of [null, undefined, 42, " ", "--flag", "100.64.0.1; rm -rf /", "a..b", "a".repeat(129)]) {
    assert.strictEqual(setExitNodeCommand(bad), "", "invalid target must yield empty command: " + String(bad));
}

// Operator permission error detection.
for (const msg of [
    "Access denied: prefs write access denied",
    "tailscale set requires --operator=$USER",
    "Permission denied",
    "must be root to change preferences",
    "Run sudo tailscale set --operator=alice once",
    "ACCESS DENIED: check operator",
]) {
    assert.strictEqual(isOperatorPermissionError(msg), true, "expected operator error: " + msg);
}
for (const msg of ["", null, undefined, 0, "exit node not found", "backend unreachable", "timeout"]) {
    assert.strictEqual(isOperatorPermissionError(msg), false, "expected non-operator output: " + String(msg));
}

// parseStatus on invalid/empty/malformed inputs.
const emptyExpected = {
    available: false,
    running: false,
    backendState: "",
    activeExitNodeId: "",
    activeExitNodeName: "",
    exitNodes: [],
};
for (const bad of ["", "   ", null, undefined, "not json", "null", "[]", "42", "{}", '{"BackendState":123}']) {
    assert.deepStrictEqual(parseStatus(bad), emptyExpected, "malformed input must return empty status");
}

// parseStatus when Tailscale is installed but stopped / needs login.
const stopped = parseStatus(JSON.stringify({ BackendState: "Stopped", Peer: null }));
assert.deepStrictEqual(stopped, {
    available: true,
    running: false,
    backendState: "Stopped",
    activeExitNodeId: "",
    activeExitNodeName: "",
    exitNodes: [],
});

// parseStatus full payload: filtering, name/target fallbacks, location formatting, sorting, active resolution.
const fullPayload = JSON.stringify({
    BackendState: "Running",
    ExitNodeStatus: {
        ID: "n-active",
        Online: true,
        TailscaleIPs: ["100.64.0.99/32"],
    },
    Peer: {
        "k-regular": {
            ID: "n-regular",
            HostName: "laptop-peer",
            DNSName: "laptop-peer.tail.ts.net.",
            TailscaleIPs: ["100.64.0.2"],
            Online: true,
            ExitNode: false,
            ExitNodeOption: false,
        },
        "k-offline": {
            ID: "n-offline",
            HostName: "alpha-offline",
            DNSName: "alpha-offline.tail.ts.net.",
            TailscaleIPs: ["100.64.0.3"],
            Online: false,
            ExitNode: false,
            ExitNodeOption: true,
            Location: { Country: "Sweden" },
        },
        "k-dns-fallback": {
            ID: "n-dns",
            HostName: "",
            DNSName: "bravo-dns.tail.ts.net.",
            TailscaleIPs: ["bad;cmd", "100.64.0.4"],
            Online: true,
            ExitNode: false,
            ExitNodeOption: true,
            Location: { City: "Frankfurt", Country: "Germany" },
        },
        "k-ip-fallback": {
            ID: "n-ip",
            HostName: "",
            DNSName: "",
            TailscaleIPs: ["100.64.0.5"],
            Online: true,
            ExitNode: false,
            ExitNodeOption: true,
            Location: { City: "Singapore", Country: "Singapore" },
        },
        "k-case-sort": {
            ID: "n-case",
            HostName: "Alpha-Online\nInjected",
            DNSName: "alpha-online.tail.ts.net.",
            TailscaleIPs: [],
            Online: true,
            ExitNode: false,
            ExitNodeOption: true,
            Location: { City: "Tokyo" },
        },
        "k-active": {
            ID: "n-active",
            HostName: "zeta-active",
            DNSName: "zeta-active.tail.ts.net.",
            TailscaleIPs: ["100.64.0.99"],
            Online: true,
            ExitNode: true,
            ExitNodeOption: true,
            Location: { City: "New York", Country: "United States" },
        },
        "k-unsafe": {
            ID: "n-unsafe",
            HostName: "--evil",
            DNSName: "evil$(id)",
            TailscaleIPs: ["100.64.0.1; id", "--flag"],
            Online: true,
            ExitNode: false,
            ExitNodeOption: true,
        },
        "k-bad-entry": null,
        "k-bad-bool": {
            ID: "n-str-bool",
            HostName: "fake-opt",
            TailscaleIPs: ["100.64.0.7"],
            Online: true,
            ExitNodeOption: "true",
        },
    },
});

const parsedFull = parseStatus(fullPayload);
assert.strictEqual(parsedFull.available, true);
assert.strictEqual(parsedFull.running, true);
assert.strictEqual(parsedFull.backendState, "Running");
assert.strictEqual(parsedFull.activeExitNodeId, "n-active");
assert.strictEqual(parsedFull.activeExitNodeName, "zeta-active");
assert.deepStrictEqual(
    parsedFull.exitNodes.map((n) => ({
        id: n.id,
        name: n.name,
        target: n.target,
        online: n.online,
        active: n.active,
        location: n.location,
    })),
    [
        {
            id: "n-active",
            name: "zeta-active",
            target: "100.64.0.99",
            online: true,
            active: true,
            location: "New York, United States",
        },
        {
            id: "n-ip",
            name: "100.64.0.5",
            target: "100.64.0.5",
            online: true,
            active: false,
            location: "Singapore",
        },
        {
            id: "n-case",
            name: "Alpha-Online Injected",
            target: "alpha-online.tail.ts.net",
            online: true,
            active: false,
            location: "Tokyo",
        },
        {
            id: "n-dns",
            name: "bravo-dns.tail.ts.net",
            target: "100.64.0.4",
            online: true,
            active: false,
            location: "Frankfurt, Germany",
        },
        {
            id: "n-offline",
            name: "alpha-offline",
            target: "100.64.0.3",
            online: false,
            active: false,
            location: "Sweden",
        },
    ],
);

// Active node resolved from peer.ExitNode === true when ExitNodeStatus is absent.
const peerActiveOnly = parseStatus(JSON.stringify({
    BackendState: "Running",
    Peer: {
        p1: {
            ID: "n-p1",
            HostName: "home-exit",
            TailscaleIPs: ["100.64.1.1"],
            Online: true,
            ExitNode: true,
            ExitNodeOption: true,
        },
    },
}));
assert.strictEqual(peerActiveOnly.activeExitNodeId, "n-p1");
assert.strictEqual(peerActiveOnly.activeExitNodeName, "home-exit");
assert.strictEqual(peerActiveOnly.exitNodes[0].active, true);

// Active node resolved from ExitNodeStatus even if peer.ExitNode was omitted.
const statusOnlyActive = parseStatus(JSON.stringify({
    BackendState: "Running",
    ExitNodeStatus: { ID: "n-p2", Online: true, TailscaleIPs: ["100.64.1.2/32"] },
    Peer: {
        p2: {
            ID: "n-p2",
            HostName: "office-exit",
            TailscaleIPs: ["100.64.1.2"],
            Online: true,
            ExitNodeOption: true,
        },
    },
}));
assert.strictEqual(statusOnlyActive.activeExitNodeId, "n-p2");
assert.strictEqual(statusOnlyActive.activeExitNodeName, "office-exit");
assert.strictEqual(statusOnlyActive.exitNodes[0].active, true);

// Active node in ExitNodeStatus whose peer is not in exitNodes falls back cleanly.
const orphanStatus = parseStatus(JSON.stringify({
    BackendState: "Running",
    ExitNodeStatus: { ID: "n-ext", Online: true, TailscaleIPs: ["100.64.9.9/32"] },
    Peer: {},
}));
assert.strictEqual(orphanStatus.activeExitNodeId, "n-ext");
assert.strictEqual(orphanStatus.activeExitNodeName, "100.64.9.9");

// MAX_EXIT_NODES bounding keeps the active node at index 0 even past peer #64.
const manyPeers = {};
for (let i = 0; i < 80; ++i) {
    const idx = String(i).padStart(3, "0");
    manyPeers["peer-" + idx] = {
        ID: "n-" + idx,
        HostName: "exit-" + idx,
        TailscaleIPs: ["100.64.2." + (i + 1)],
        Online: true,
        ExitNode: i === 75,
        ExitNodeOption: true,
    };
}
const bounded = parseStatus(JSON.stringify({ BackendState: "Running", Peer: manyPeers }));
assert.strictEqual(bounded.exitNodes.length, MAX_EXIT_NODES, "exitNodes must be bounded to MAX_EXIT_NODES");
assert.strictEqual(bounded.exitNodes[0].id, "n-075", "active node must survive bounding at index 0");
assert.strictEqual(bounded.activeExitNodeId, "n-075");
assert.strictEqual(bounded.activeExitNodeName, "exit-075");

// Prototype safety against __proto__ / constructor keys and array Peer values.
const protoPayload = '{"BackendState":"Running","Peer":{"__proto__":{"ID":"n-proto","HostName":"proto-exit","TailscaleIPs":["100.64.8.1"],"Online":true,"ExitNodeOption":true},"constructor":{"ID":"n-ctor","HostName":"ctor-exit","TailscaleIPs":["100.64.8.2"],"Online":true,"ExitNodeOption":true}}}';
const parsedProto = parseStatus(protoPayload);
assert.strictEqual(parsedProto.running, true);
assert.strictEqual(({}).polluted, undefined);
assert.strictEqual(parseStatus('{"BackendState":"Running","Peer":["not","an","object"]}').exitNodes.length, 0);

// Active offline node still sorts ahead of online inactive nodes, and control-only HostName falls back to DNSName.
const activeOffline = parseStatus(JSON.stringify({
    BackendState: "Running",
    Peer: {
        a: {
            ID: "n-online",
            HostName: "\x00\x01",
            DNSName: "aaa-online.tail.ts.net.",
            TailscaleIPs: ["100.64.5.1"],
            Online: true,
            ExitNode: false,
            ExitNodeOption: true,
        },
        b: {
            ID: "n-act-off",
            HostName: "zzz-active-offline",
            TailscaleIPs: ["100.64.5.2"],
            Online: false,
            ExitNode: true,
            ExitNodeOption: true,
        },
    },
}));
assert.strictEqual(activeOffline.exitNodes[0].id, "n-act-off");
assert.strictEqual(activeOffline.exitNodes[0].active, true);
assert.strictEqual(activeOffline.exitNodes[0].online, false);
assert.strictEqual(activeOffline.exitNodes[1].name, "aaa-online.tail.ts.net");

// Running with no Peer object at all.
assert.deepStrictEqual(parseStatus('{"BackendState":"Running"}'), {
    available: true,
    running: true,
    backendState: "Running",
    activeExitNodeId: "",
    activeExitNodeName: "",
    exitNodes: [],
});

// statusCommand and summarizeError helpers.
const probeCmd = statusCommand();
assert.ok(probeCmd.includes("command -v tailscale"), "statusCommand checks binary existence");
assert.ok(probeCmd.includes("tailscale status --json"), "statusCommand invokes tailscale status --json");
assert.strictEqual(summarizeError("\n  Exit node offline  \nsecond line"), "Exit node offline");
assert.strictEqual(summarizeError(""), "");
assert.strictEqual(summarizeError(null), "");

console.log("tailscale.test.js: ok");
