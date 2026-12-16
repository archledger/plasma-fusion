.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Defense-in-depth validation and helper command construction for captive-portal sign-in
    (docs/parts/portal-login.md). Tested by tests/portal.test.js (node).
*/

const HELPER = "plasma-fusion-portal-login";
// Maximum URL size in UTF-8 bytes (mirrored in packages/portal-login/plasma-fusion-portal-login).
const MAX_URL_LENGTH = 2048;

const HSTS_PRELOADED_PROBE_DOMAINS = [
    "fedoraproject.org",
    "archlinux.org",
    "gnome.org",
];

const KNOWN_PROBE_HOSTS = [
    "fedoraproject.org",
    "ping.archlinux.org",
    "nmcheck.gnome.org",
    "networkcheck.kde.org",
    "connectivity-check.ubuntu.com",
    "captive.apple.com",
    "connectivitycheck.gstatic.com",
    "clients3.google.com",
    "detectportal.firefox.com",
];

const LABEL_RE = /^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$/;
const NUMERIC_OR_HEX_RE = /^(?:[0-9]+|0[xX][0-9A-Fa-f]+)$/;
const IPV4_RE = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/;
const BAD_CHARS_RE = /[\x00-\x20\x7f-\x9f<>\"\\`\u2028\u2029]/;

function normalizeHost(host) {
    return host.replace(/\.+$/, "").toLowerCase();
}

function isHstsProbeHost(host) {
    const clean = normalizeHost(host);
    for (let i = 0; i < HSTS_PRELOADED_PROBE_DOMAINS.length; ++i) {
        const domain = HSTS_PRELOADED_PROBE_DOMAINS[i];
        if (clean === domain || clean.endsWith("." + domain)) {
            return true;
        }
    }
    return false;
}

function isKnownProbeHost(host) {
    const clean = normalizeHost(host);
    if (isHstsProbeHost(clean)) {
        return true;
    }
    return KNOWN_PROBE_HOSTS.indexOf(clean) >= 0;
}

function parseIpv4Octets(host) {
    const match = IPV4_RE.exec(host);
    if (!match) {
        return null;
    }
    const octets = [];
    for (let i = 1; i <= 4; ++i) {
        const part = match[i];
        if (part.length > 1 && part[0] === "0") {
            return null;
        }
        const n = Number(part);
        if (n < 0 || n > 255) {
            return null;
        }
        octets.push(n);
    }
    return octets;
}

function isAllowedIpv4(octets, allowLoopback) {
    const a = octets[0];
    const b = octets[1];
    const c = octets[2];
    const d = octets[3];
    // Reject unspecified (0.0.0.0) and multicast (224.0.0.0/4).
    if (a === 0 && b === 0 && c === 0 && d === 0) {
        return false;
    }
    if (a >= 224 && a <= 239) {
        return false;
    }
    if (!allowLoopback && a === 127) {
        return false;
    }
    return true;
}

function expandIpv6Groups(raw) {
    let text = raw.toLowerCase();
    // Convert trailing dotted-quad IPv4-embedded IPv6 (e.g. ::ffff:127.0.0.1) to two hex groups.
    const lastColon = text.lastIndexOf(":");
    if (lastColon >= 0 && text.indexOf(".", lastColon) >= 0) {
        const octets = parseIpv4Octets(text.slice(lastColon + 1));
        if (!octets) {
            return null;
        }
        const hi = ((octets[0] << 8) | octets[1]).toString(16);
        const lo = ((octets[2] << 8) | octets[3]).toString(16);
        text = text.slice(0, lastColon + 1) + hi + ":" + lo;
    }
    const halves = text.split("::");
    if (halves.length > 2) {
        return null;
    }
    const left = halves[0] === "" ? [] : halves[0].split(":");
    const right = halves.length === 2 && halves[1] !== "" ? halves[1].split(":") : [];
    const total = left.length + right.length;
    if ((halves.length === 1 && total !== 8) || (halves.length === 2 && total >= 8)) {
        return null;
    }
    const fill = halves.length === 2 ? 8 - total : 0;
    const groups = [];
    const parseGroup = g => {
        if (!/^[0-9a-f]{1,4}$/.test(g)) {
            return -1;
        }
        return parseInt(g, 16);
    };
    for (let i = 0; i < left.length; ++i) {
        const v = parseGroup(left[i]);
        if (v < 0) return null;
        groups.push(v);
    }
    for (let i = 0; i < fill; ++i) {
        groups.push(0);
    }
    for (let i = 0; i < right.length; ++i) {
        const v = parseGroup(right[i]);
        if (v < 0) return null;
        groups.push(v);
    }
    return groups.length === 8 ? groups : null;
}

function isAllowedIpv6(raw, allowLoopback) {
    const g = expandIpv6Groups(raw);
    if (!g) {
        return false;
    }
    const allZero = g[0] === 0 && g[1] === 0 && g[2] === 0 && g[3] === 0
        && g[4] === 0 && g[5] === 0 && g[6] === 0 && g[7] === 0;
    if (allZero) {
        return false;
    }
    // Multicast ff00::/8
    if ((g[0] & 0xff00) === 0xff00) {
        return false;
    }
    const isLoopback = g[0] === 0 && g[1] === 0 && g[2] === 0 && g[3] === 0
        && g[4] === 0 && g[5] === 0 && g[6] === 0 && g[7] === 1;
    if (!allowLoopback && isLoopback) {
        return false;
    }
    // IPv4-mapped ::ffff:a.b.c.d
    const isMapped = g[0] === 0 && g[1] === 0 && g[2] === 0 && g[3] === 0
        && g[4] === 0 && g[5] === 0xffff;
    if (isMapped) {
        const octets = [(g[6] >> 8) & 0xff, g[6] & 0xff, (g[7] >> 8) & 0xff, g[7] & 0xff];
        return isAllowedIpv4(octets, allowLoopback);
    }
    return true;
}

function isValidHostname(host, allowLoopback) {
    if (!host || host.length > 253) {
        return false;
    }
    for (let i = 0; i < host.length; ++i) {
        if (host.charCodeAt(i) > 127) {
            return false;
        }
    }
    const ipv4 = parseIpv4Octets(host);
    if (ipv4) {
        return isAllowedIpv4(ipv4, allowLoopback);
    }
    const clean = host.endsWith(".") ? host.slice(0, -1) : host;
    if (!clean) {
        return false;
    }
    const labels = clean.split(".");
    for (let i = 0; i < labels.length; ++i) {
        if (!LABEL_RE.test(labels[i])) {
            return false;
        }
    }
    const lower = clean.toLowerCase();
    if (!allowLoopback && (lower === "localhost" || lower.endsWith(".localhost"))) {
        return false;
    }
    if (NUMERIC_OR_HEX_RE.test(labels[labels.length - 1])) {
        return false;
    }
    return true;
}

// UTF-8 byte length matching Python's len(url.encode("utf-8")); returns -1 on lone surrogates.
function utf8ByteLength(text) {
    let bytes = 0;
    for (let i = 0; i < text.length; ++i) {
        const code = text.charCodeAt(i);
        if (code < 0x80) {
            bytes += 1;
        } else if (code < 0x800) {
            bytes += 2;
        } else if (code >= 0xd800 && code <= 0xdbff) {
            if (i + 1 >= text.length) {
                return -1;
            }
            const low = text.charCodeAt(i + 1);
            if (low < 0xdc00 || low > 0xdfff) {
                return -1;
            }
            bytes += 4;
            ++i;
        } else if (code >= 0xdc00 && code <= 0xdfff) {
            return -1;
        } else {
            bytes += 3;
        }
    }
    return bytes;
}

// Strict allowlist check mirroring packages/portal-login/plasma-fusion-portal-login.
function isSafePortalUrl(rawUrl, allowLoopback) {
    if (typeof rawUrl !== "string" || rawUrl.length === 0) {
        return false;
    }
    const byteLength = utf8ByteLength(rawUrl);
    if (byteLength <= 0 || byteLength > MAX_URL_LENGTH) {
        return false;
    }
    if (BAD_CHARS_RE.test(rawUrl)) {
        return false;
    }
    const schemeMatch = /^(https?):\/\//i.exec(rawUrl);
    if (!schemeMatch) {
        return false;
    }
    const scheme = schemeMatch[1].toLowerCase();
    const rest = rawUrl.slice(schemeMatch[0].length);
    let authorityEnd = rest.length;
    for (const sep of ["/", "?", "#"]) {
        const idx = rest.indexOf(sep);
        if (idx >= 0 && idx < authorityEnd) {
            authorityEnd = idx;
        }
    }
    const authority = rest.slice(0, authorityEnd);
    if (!authority || authority.indexOf("@") >= 0) {
        return false;
    }

    let host = "";
    let portText = "";
    if (authority[0] === "[") {
        const close = authority.indexOf("]");
        if (close < 2) {
            return false;
        }
        host = authority.slice(1, close);
        const tail = authority.slice(close + 1);
        if (tail.length > 0) {
            if (tail[0] !== ":") {
                return false;
            }
            portText = tail.slice(1);
            if (portText.length === 0) {
                return false;
            }
        }
        if (!isAllowedIpv6(host, Boolean(allowLoopback))) {
            return false;
        }
    } else {
        const colon = authority.indexOf(":");
        if (colon >= 0) {
            if (authority.indexOf(":", colon + 1) >= 0) {
                return false;
            }
            host = authority.slice(0, colon);
            portText = authority.slice(colon + 1);
            if (portText.length === 0) {
                return false;
            }
        } else {
            host = authority;
        }
        if (!isValidHostname(host, Boolean(allowLoopback))) {
            return false;
        }
    }

    if (portText.length > 0) {
        if (!/^\d{1,5}$/.test(portText)) {
            return false;
        }
        const port = Number(portText);
        if (port < 1 || port > 65535) {
            return false;
        }
    }

    if (scheme === "http" && isHstsProbeHost(host)) {
        return false;
    }
    if (scheme === "https" && isKnownProbeHost(host)) {
        return false;
    }
    return true;
}

// Parse JSON from plasma-fusion-portal-login resolve and re-validate any returned URL.
function parseHelperResult(exitCode, stdout, allowLoopback) {
    if (exitCode !== 0) {
        return { action: "error", code: "failed" };
    }
    let payload = null;
    try {
        payload = JSON.parse(String(stdout || "").trim());
    } catch (_e) {
        return { action: "error", code: "failed" };
    }
    if (!payload || typeof payload !== "object") {
        return { action: "error", code: "failed" };
    }
    if (payload.status === "open") {
        if (!isSafePortalUrl(payload.url, allowLoopback)) {
            return { action: "error", code: "unsafe_url" };
        }
        return {
            action: "open",
            url: payload.url,
            source: typeof payload.source === "string" ? payload.source : "",
        };
    }
    if (payload.status === "online") {
        return {
            action: "online",
            source: typeof payload.source === "string" ? payload.source : "",
        };
    }
    const code = typeof payload.code === "string" && payload.code.length > 0 ? payload.code : "failed";
    return { action: "error", code: code };
}

// Constant shell lookup command with zero interpolated network values (CWE-78).
function helperCommand() {
    return "sh -c 'for d in \"$HOME/.local/libexec/plasma-fusion\" /usr/local/libexec/plasma-fusion "
        + "/usr/libexec/plasma-fusion /usr/lib/plasma-fusion /run/current-system/sw/libexec/plasma-fusion; do "
        + "if [ -x \"$d/" + HELPER + "\" ]; then exec \"$d/" + HELPER + "\" resolve; fi; done; "
        + "printf \"%s\\n\" \"{\\\"status\\\":\\\"error\\\",\\\"code\\\":\\\"missing_helper\\\"}\"' " + HELPER;
}
