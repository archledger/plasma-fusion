.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Network status classification (quick settings): derive the status pill's network kind, Wi-Fi
    signal level, limited connectivity and VPN state from plasma-nm's ConnectionIcon name and active
    AppletProxyModel rows.

    Upstream plasma-nm ConnectionIcon::setIcons() checks `device->type() == 29` for WireGuard, while
    KF6 NetworkManagerQt places Device::WireGuard at 30 (after Gre). When full-tunnel WireGuard is
    PrimaryConnection, ConnectionIcon therefore either falls into setDisconnectedIcon() (clearing
    its own VPN flag and reporting a disconnected/unavailable icon) or, where the WireGuard branch
    matches at startup, leaves the base icon empty and emits bare "-locked". In both cases the
    underlying active non-VPN connection in AppletProxyModel still identifies the real transport
    (wired, Wi-Fi or mobile) and signal strength. Tests: tests/network.test.js (not installed).
*/

// Whether plasma-nm's ConnectionIcon carries the active-VPN "-locked" suffix.
function isLocked(iconName) {
    return String(iconName || "").endsWith("-locked");
}

// Whether plasma-nm's ConnectionIcon reports limited connectivity ("-limited" or
// "-limited-locked").
function isLimited(iconName) {
    const name = String(iconName || "");
    return name.endsWith("-limited") || name.indexOf("-limited-") !== -1;
}

// ConnectionIcon without its trailing VPN/connectivity modifiers.
function baseIcon(iconName) {
    let name = String(iconName || "");
    if (name.endsWith("-locked")) {
        name = name.slice(0, -"-locked".length);
    }
    if (name.endsWith("-limited")) {
        name = name.slice(0, -"-limited".length);
    }
    return name;
}

// Map a Wi-Fi percentage (0..100) to the 1..4 signal bars NetworkGlyph draws.
function signalLevel(signal) {
    const s = Number(signal);
    if (!isFinite(s) || s < 0) {
        return 0;
    }
    if (s >= 80) {
        return 4;
    }
    if (s >= 60) {
        return 3;
    }
    if (s >= 40) {
        return 2;
    }
    return 1;
}

// Pick the best active non-VPN fallback transport from AppletProxyModel rows
// ([{ kind: "wired"|"wifi"|"mobile", signal: number, name?: string, ssid?: string }]).
// Priority matches plasma-nm ConnectionIcon: wired, then wireless (excluding an active hotspot
// when wifiEnabled is true), then mobile.
function fallbackActive(rows, wifiEnabled, hotspotActive, hotspotName) {
    let best = null;
    for (const row of rows || []) {
        if (!row) {
            continue;
        }
        if (row.kind === "wired") {
            return { kind: "wired", level: 0 };
        }
        if (row.kind === "wifi") {
            if (!wifiEnabled) {
                continue;
            }
            if (hotspotActive && hotspotName
                && (row.name === hotspotName || row.ssid === hotspotName)) {
                continue;
            }
            if (!best || best.kind !== "wifi") {
                best = { kind: "wifi", level: signalLevel(row.signal) };
            }
        } else if (row.kind === "mobile" && !best) {
            best = { kind: "mobile", level: 0 };
        }
    }
    return best;
}

// Classify the status pill's network state as { kind, level, limited }:
// - kind: "wifi", "wired", "mobile", "airplane", "wifi-off", "wifi-idle" or "none"
// - level: 1..4 for Wi-Fi, 0 otherwise
// - limited: true when ConnectionIcon reports "-limited"
function classify(iconName, airplane, wifiDevice, wifiEnabled, activeNonVpn, hotspotActive, hotspotName) {
    const base = baseIcon(iconName);
    const limited = isLimited(iconName);

    if (airplane || base.startsWith("network-flightmode")) {
        return { kind: "airplane", level: 0, limited: limited };
    }
    if (base.startsWith("network-wired-activated") || base.startsWith("network-vpn")) {
        return { kind: "wired", level: 0, limited: limited };
    }
    if (base.startsWith("network-mobile") && base !== "network-mobile-available") {
        return { kind: "mobile", level: 0, limited: limited };
    }
    const wifiMatch = /^network-wireless-(\d+)/.exec(base);
    if (wifiMatch) {
        return { kind: "wifi", level: signalLevel(Number(wifiMatch[1])), limited: limited };
    }

    // ConnectionIcon did not report an active transport (e.g. "", "-locked", or a
    // disconnected/unavailable icon produced while full-tunnel WireGuard is PrimaryConnection).
    // Recover the underlying active non-VPN transport from AppletProxyModel before falling back.
    const recovered = fallbackActive(activeNonVpn, wifiEnabled, hotspotActive, hotspotName);
    if (recovered) {
        return { kind: recovered.kind, level: recovered.level, limited: limited };
    }

    if (wifiDevice && !wifiEnabled) {
        return { kind: "wifi-off", level: 0, limited: limited };
    }
    if (wifiDevice) {
        return { kind: "wifi-idle", level: 0, limited: limited };
    }
    return { kind: "none", level: 0, limited: limited };
}

// Active VPN names joined with ", ", deduplicated in order, or "" when none are named.
function vpnNames(names) {
    const out = [];
    for (const raw of names || []) {
        const name = String(raw || "").trim();
        if (name !== "" && out.indexOf(name) === -1) {
            out.push(name);
        }
    }
    return out.join(", ");
}
