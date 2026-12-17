.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Pure parsing and command-validation logic for Tailscale exit nodes in Quick Settings.
    All external metadata from `tailscale status --json` is sanitized and strictly validated
    before any shell invocation (CWE-78 / argument injection). Tested by tests/tailscale.test.js.
*/

// Upper bound on exit-node rows rendered in the drawer (applied after sorting so the active
// node and online candidates are never truncated on large tailnets).
var MAX_EXIT_NODES = 64;

// Strict character allowlist for `--exit-node=<target>`: IPv4, IPv6, MagicDNS names, hostnames
// and Tailscale node IDs only; no whitespace, quotes, path separators or shell metacharacters.
var TARGET_RE = /^[A-Za-z0-9._:-]{1,128}$/;

// Hard cap on peer entries inspected from a single status payload.
var MAX_SCANNED_PEERS = 4096;

function own(obj, key) {
    return obj !== null && typeof obj === "object"
        && Object.prototype.hasOwnProperty.call(obj, key)
        ? obj[key]
        : undefined;
}

function cleanLabel(value) {
    if (typeof value !== "string") {
        return "";
    }
    const cleaned = value.replace(/[\x00-\x1f\x7f-\x9f\u2028\u2029]/g, " ")
        .replace(/\s+/g, " ")
        .trim();
    return cleaned.length > 128 ? cleaned.slice(0, 128) : cleaned;
}

function stripTrailingDot(value) {
    if (typeof value !== "string") {
        return "";
    }
    return value.trim().replace(/\.+$/, "");
}

function stripCidrSuffix(value) {
    if (typeof value !== "string") {
        return "";
    }
    return value.trim().replace(/\/\d{1,3}$/, "");
}

// Strict target check: forbids leading '-' (CLI flag injection), '..' traversal, leading '.'
// and any character outside TARGET_RE.
function isSafeTarget(value) {
    if (typeof value !== "string" || value.length === 0) {
        return false;
    }
    if (value[0] === "-" || value[0] === ".") {
        return false;
    }
    if (value.indexOf("..") >= 0) {
        return false;
    }
    return TARGET_RE.test(value);
}

function firstValidIp(peer) {
    const ips = own(peer, "TailscaleIPs");
    if (!Array.isArray(ips)) {
        return "";
    }
    for (let i = 0; i < ips.length; ++i) {
        const raw = ips[i];
        if (typeof raw !== "string") {
            continue;
        }
        const candidate = raw.trim();
        if (isSafeTarget(candidate)) {
            return candidate;
        }
    }
    return "";
}

function firstValidIpOrDns(peer) {
    const ip = firstValidIp(peer);
    if (ip.length > 0) {
        return ip;
    }
    const dns = stripTrailingDot(own(peer, "DNSName"));
    if (isSafeTarget(dns)) {
        return dns;
    }
    return "";
}

function formatLocation(loc) {
    if (!loc || typeof loc !== "object" || Array.isArray(loc)) {
        return "";
    }
    const city = cleanLabel(own(loc, "City"));
    const country = cleanLabel(own(loc, "Country"));
    if (city.length > 0 && country.length > 0) {
        if (city.toLowerCase() === country.toLowerCase()) {
            return city;
        }
        return city + ", " + country;
    }
    return city.length > 0 ? city : country;
}

function emptyStatus() {
    return {
        available: false,
        running: false,
        backendState: "",
        activeExitNodeId: "",
        activeExitNodeName: "",
        exitNodes: [],
    };
}

function parseStatus(stdout) {
    if (typeof stdout !== "string" || stdout.trim().length === 0) {
        return emptyStatus();
    }
    let data = null;
    try {
        data = JSON.parse(stdout);
    } catch (_e) {
        return emptyStatus();
    }
    if (!data || typeof data !== "object" || Array.isArray(data)) {
        return emptyStatus();
    }
    const rawState = own(data, "BackendState");
    if (typeof rawState !== "string" || rawState.trim().length === 0) {
        return emptyStatus();
    }
    const backendState = cleanLabel(rawState);
    const running = backendState === "Running";

    const exitStatus = own(data, "ExitNodeStatus");
    let activeExitNodeId = "";
    let activeExitNodeName = "";
    let exitStatusFallbackIp = "";
    if (exitStatus && typeof exitStatus === "object" && !Array.isArray(exitStatus)) {
        const rawStatusId = own(exitStatus, "ID");
        if (typeof rawStatusId === "string" || typeof rawStatusId === "number") {
            activeExitNodeId = cleanLabel(String(rawStatusId));
        }
        const statusIps = own(exitStatus, "TailscaleIPs");
        if (Array.isArray(statusIps)) {
            for (let i = 0; i < statusIps.length; ++i) {
                const candidate = stripCidrSuffix(statusIps[i]);
                if (isSafeTarget(candidate)) {
                    exitStatusFallbackIp = candidate;
                    break;
                }
            }
        }
    }

    const peerNamesById = Object.create(null);
    const nodes = [];
    const peers = own(data, "Peer");
    if (peers && typeof peers === "object" && !Array.isArray(peers)) {
        const keys = Object.keys(peers);
        const limit = Math.min(keys.length, MAX_SCANNED_PEERS);
        for (let i = 0; i < limit; ++i) {
            const peer = own(peers, keys[i]);
            if (!peer || typeof peer !== "object" || Array.isArray(peer)) {
                continue;
            }
            const rawId = own(peer, "ID");
            const id = (typeof rawId === "string" || typeof rawId === "number")
                ? cleanLabel(String(rawId))
                : "";
            const ip = firstValidIp(peer);
            const dns = stripTrailingDot(own(peer, "DNSName"));
            const name = cleanLabel(own(peer, "HostName")) || cleanLabel(dns) || ip;
            if (id.length > 0 && name.length > 0) {
                peerNamesById[id] = name;
            }

            const peerIsActive = own(peer, "ExitNode") === true
                || (activeExitNodeId.length > 0 && id === activeExitNodeId);

            if (own(peer, "ExitNodeOption") !== true) {
                if (peerIsActive && activeExitNodeId.length === 0) {
                    activeExitNodeId = id;
                }
                if (peerIsActive && activeExitNodeName.length === 0 && name.length > 0) {
                    activeExitNodeName = name;
                }
                continue;
            }

            const target = firstValidIpOrDns(peer);
            if (target.length === 0) {
                continue;
            }
            const displayName = name.length > 0 ? name : target;
            const node = {
                id: id,
                name: displayName,
                target: target,
                online: own(peer, "Online") === true,
                active: peerIsActive,
                location: formatLocation(own(peer, "Location")),
            };
            if (node.active) {
                if (activeExitNodeId.length === 0) {
                    activeExitNodeId = id.length > 0 ? id : target;
                }
                if (activeExitNodeName.length === 0) {
                    activeExitNodeName = displayName;
                }
            }
            nodes.push(node);
        }
    }

    if (activeExitNodeId.length === 0 && exitStatusFallbackIp.length > 0) {
        activeExitNodeId = exitStatusFallbackIp;
    }
    if (activeExitNodeId.length > 0 && activeExitNodeName.length === 0) {
        activeExitNodeName = peerNamesById[activeExitNodeId]
            || exitStatusFallbackIp
            || activeExitNodeId;
    }

    nodes.sort(function (a, b) {
        if (a.active !== b.active) {
            return a.active ? -1 : 1;
        }
        if (a.online !== b.online) {
            return a.online ? -1 : 1;
        }
        const an = a.name.toLowerCase();
        const bn = b.name.toLowerCase();
        if (an !== bn) {
            return an < bn ? -1 : 1;
        }
        if (a.id !== b.id) {
            return a.id < b.id ? -1 : 1;
        }
        return a.target < b.target ? -1 : (a.target > b.target ? 1 : 0);
    });

    const bounded = nodes.length > MAX_EXIT_NODES ? nodes.slice(0, MAX_EXIT_NODES) : nodes;

    return {
        available: true,
        running: running,
        backendState: backendState,
        activeExitNodeId: activeExitNodeId,
        activeExitNodeName: activeExitNodeName,
        exitNodes: bounded,
    };
}

// Constant shell check that stays completely silent when tailscale is not installed or stopped.
function statusCommand() {
    return "sh -c 'command -v tailscale >/dev/null 2>&1 && tailscale status --json 2>/dev/null || exit 1'";
}

// Build `tailscale set --exit-node=...` command. Empty string clears the exit node; any non-empty
// value must satisfy isSafeTarget() (strictly [A-Za-z0-9._:-], no leading '-').
function setExitNodeCommand(target) {
    if (typeof target !== "string") {
        return "";
    }
    if (target === "") {
        return "tailscale set --exit-node= 2>&1";
    }
    if (!isSafeTarget(target)) {
        return "";
    }
    return "tailscale set --exit-node=" + target + " 2>&1";
}

function isOperatorPermissionError(output) {
    if (typeof output !== "string" || output.length === 0) {
        return false;
    }
    const lower = output.toLowerCase();
    return lower.indexOf("access denied") >= 0
        || lower.indexOf("requires --operator") >= 0
        || lower.indexOf("permission denied") >= 0
        || lower.indexOf("must be root") >= 0
        || lower.indexOf("--operator") >= 0;
}

function summarizeError(output) {
    if (typeof output !== "string" || output.length === 0) {
        return "";
    }
    const lines = output.split(/\r?\n/);
    for (let i = 0; i < lines.length; ++i) {
        const line = cleanLabel(lines[i]);
        if (line.length > 0) {
            return line;
        }
    }
    return "";
}
