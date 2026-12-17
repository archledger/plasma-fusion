.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Bluetooth A2DP profile lock and codec inspection logic (quick settings, BluetoothAudio.qml
    and BluetoothPage.qml): MAC normalization, bounded locked-device persistence, codec label
    extraction from PipeWire/WirePlumber/PulseAudio profile names and descriptions, profile
    classification, best A2DP profile selection, BlueZ-to-audio-card matching, and bounded
    snap-back rate limiting. Tests: tests/bluetooth-audio.test.js (not installed).
*/

var MAX_LOCKED_DEVICES = 32;
var MAX_SCAN = 128;
var SNAP_WINDOW_MS = 5000;
var MAX_SNAPS_PER_WINDOW = 3;

var _MAC_COLON_RE = /^[0-9a-fA-F]{2}(?::[0-9a-fA-F]{2}){5}$/;
var _MAC_UNDER_RE = /^[0-9a-fA-F]{2}(?:_[0-9a-fA-F]{2}){5}$/;
var _MAC_HYPHEN_RE = /^[0-9a-fA-F]{2}(?:-[0-9a-fA-F]{2}){5}$/;
var _BLUEZ_UBI_RE = /^\/org\/bluez\/hci\d+\/dev_([0-9a-fA-F]{2}(?:_[0-9a-fA-F]{2}){5})$/;
var _A2DP_PROFILE_RE = /^(?:a2dp[-_]|bap[-_]sink)/i;
var _A2DP_SINK_TIER_RE = /^(?:a2dp[-_]sink|bap[-_]sink)/i;
var _A2DP_SOURCE_RE = /^a2dp[-_]source/i;
var _HFP_PROFILE_RE = /^(?:headset[-_]head[-_]unit|handsfree)/i;
var _A2DP_SUFFIX_RE = /^a2dp[-_](?:sink|duplex|source)[-_](.+)$/i;
var _HFP_SUFFIX_RE = /^(?:headset[-_]head[-_]unit|handsfree[-_]head[-_]unit)[-_](.+)$/i;
var _BAP_PREFIX_RE = /^bap[-_]/i;
var _DESC_CODEC_RE = /,\s*codec\s+([^)]+)\)/i;

// Converts a JS Array or a Qt 6 QVariantList-like object ({ 0: ..., length: N }) into a fresh
// bounded JS Array, rejecting strings, primitives, non-sequences, and spoofed oversized lengths.
function toSequence(value, limit) {
    var cap = (typeof limit === "number" && isFinite(limit) && limit >= 0)
        ? Math.floor(limit)
        : MAX_SCAN;
    if (Array.isArray(value)) {
        return value.length > cap ? value.slice(0, cap) : value.slice();
    }
    if (!value || typeof value !== "object" || value instanceof String) {
        return null;
    }
    var len = value.length;
    if (typeof len !== "number" || !isFinite(len) || len < 0 || Math.floor(len) !== len || len > cap) {
        return null;
    }
    var out = [];
    for (var i = 0; i < len; ++i) {
        out.push(value[i]);
    }
    return out;
}

// Normalizes a Bluetooth MAC address (colon, underscore or hyphen form) or BlueZ device UBI
// ("/org/bluez/hci0/dev_BC_A2_40_6E_1B_04") into canonical uppercase colon form
// ("BC:A2:40:6E:1B:04"). Returns "" for invalid input.
function normalizeAddress(raw) {
    if (typeof raw !== "string") {
        return "";
    }
    var trimmed = raw.trim();
    if (trimmed.length === 0 || trimmed.length > 128) {
        return "";
    }
    if (_MAC_COLON_RE.test(trimmed)) {
        return trimmed.toUpperCase();
    }
    if (_MAC_UNDER_RE.test(trimmed)) {
        return trimmed.replace(/_/g, ":").toUpperCase();
    }
    if (_MAC_HYPHEN_RE.test(trimmed)) {
        return trimmed.replace(/-/g, ":").toUpperCase();
    }
    var ubiMatch = _BLUEZ_UBI_RE.exec(trimmed);
    if (ubiMatch) {
        return ubiMatch[1].replace(/_/g, ":").toUpperCase();
    }
    return "";
}

// Parses stored or in-memory locked Bluetooth device addresses (JSON array string, CSV string,
// JS Array, or Qt 6 QVariantList) into at most MAX_LOCKED_DEVICES unique canonical MACs.
function parseLockedDevices(raw) {
    var source = null;
    if (typeof raw === "string") {
        var trimmed = raw.trim();
        if (trimmed.length === 0) {
            return [];
        }
        var lead = trimmed.charAt(0);
        if (lead === "[" || lead === "{" || lead === "\"") {
            var parsed;
            try {
                parsed = JSON.parse(trimmed);
            } catch (e) {
                return [];
            }
            if (!Array.isArray(parsed)) {
                return [];
            }
            source = toSequence(parsed, MAX_SCAN);
        } else {
            source = toSequence(trimmed.split(","), MAX_SCAN);
        }
    } else {
        source = toSequence(raw, MAX_SCAN);
    }
    if (!source) {
        return [];
    }
    var seen = Object.create(null);
    var out = [];
    for (var i = 0; i < source.length && out.length < MAX_LOCKED_DEVICES; ++i) {
        var mac = normalizeAddress(source[i]);
        if (mac.length === 0 || seen[mac]) {
            continue;
        }
        seen[mac] = true;
        out.push(mac);
    }
    return out;
}

function serializeLockedDevices(list) {
    return JSON.stringify(parseLockedDevices(list));
}

function isDeviceLocked(list, address) {
    var mac = normalizeAddress(address);
    if (mac.length === 0) {
        return false;
    }
    var normalized = parseLockedDevices(list);
    for (var i = 0; i < normalized.length; ++i) {
        if (normalized[i] === mac) {
            return true;
        }
    }
    return false;
}

// Returns a new bounded locked-device array with `address` added or removed, never mutating input.
function toggleLockedDevice(list, address) {
    var current = parseLockedDevices(list);
    var mac = normalizeAddress(address);
    if (mac.length === 0) {
        return current;
    }
    var out = [];
    var removed = false;
    for (var i = 0; i < current.length; ++i) {
        if (current[i] === mac) {
            removed = true;
        } else {
            out.push(current[i]);
        }
    }
    if (removed) {
        return out;
    }
    if (out.length >= MAX_LOCKED_DEVICES) {
        out = out.slice(out.length - MAX_LOCKED_DEVICES + 1);
    }
    out.push(mac);
    return out;
}

function _normalizeCodecToken(raw) {
    if (typeof raw !== "string") {
        return "";
    }
    var token = raw.trim().toLowerCase();
    if (token.length === 0) {
        return "";
    }
    if (token === "ldac") {
        return "LDAC";
    }
    if (/^aptx[-_\s]?hd$/.test(token)) {
        return "aptX HD";
    }
    if (/^aptx[-_\s]?ll(?:[-_\s]?duplex)?$/.test(token)) {
        return "aptX LL";
    }
    if (/^aptx[-_\s]?adaptive$/.test(token)) {
        return "aptX Adaptive";
    }
    if (token === "aptx") {
        return "aptX";
    }
    if (token === "aac") {
        return "AAC";
    }
    if (/^sbc[-_\s]?xq$/.test(token)) {
        return "SBC-XQ";
    }
    if (token === "sbc") {
        return "SBC";
    }
    if (/^opus(?:[-_\s].*)?$/.test(token)) {
        return "Opus";
    }
    if (/^lc3(?:[-_\s_a-z0-9.+]*)?$/.test(token)) {
        return "LC3";
    }
    if (/^faststream(?:[-_\s]?duplex)?$/.test(token)) {
        return "FastStream";
    }
    if (token === "msbc") {
        return "mSBC";
    }
    if (token === "cvsd") {
        return "CVSD";
    }
    return "";
}

function classifyProfile(profileName) {
    if (typeof profileName !== "string") {
        return "other";
    }
    var name = profileName.trim();
    if (name.length === 0) {
        return "other";
    }
    if (name.toLowerCase() === "off") {
        return "off";
    }
    if (_A2DP_PROFILE_RE.test(name)) {
        return "a2dp";
    }
    if (_HFP_PROFILE_RE.test(name)) {
        return "hfp";
    }
    return "other";
}

// Extracts a concise display codec label from a PipeWire/PulseAudio profile name first, then falls
// back to parsing ", codec <name>)" from the human-readable description, then to "A2DP" / "HFP".
function parseCodecLabel(profileName, profileDescription) {
    var name = typeof profileName === "string" ? profileName.trim() : "";
    if (name.length === 0 || name.toLowerCase() === "off") {
        return "";
    }
    var a2dpMatch = _A2DP_SUFFIX_RE.exec(name);
    if (a2dpMatch) {
        var a2dpCodec = _normalizeCodecToken(a2dpMatch[1]);
        if (a2dpCodec.length > 0) {
            return a2dpCodec;
        }
    }
    if (_BAP_PREFIX_RE.test(name)) {
        return "LC3";
    }
    var hfpMatch = _HFP_SUFFIX_RE.exec(name);
    if (hfpMatch) {
        var hfpCodec = _normalizeCodecToken(hfpMatch[1]);
        if (hfpCodec.length > 0) {
            return hfpCodec;
        }
    }
    if (typeof profileDescription === "string" && profileDescription.length > 0) {
        var descMatch = _DESC_CODEC_RE.exec(profileDescription);
        if (descMatch) {
            var rawDesc = descMatch[1].trim();
            var normalizedDesc = _normalizeCodecToken(rawDesc);
            if (normalizedDesc.length > 0) {
                return normalizedDesc;
            }
            if (rawDesc.length > 0) {
                return rawDesc.slice(0, 16);
            }
        }
    }
    var kind = classifyProfile(name);
    if (kind === "a2dp") {
        return "A2DP";
    }
    if (kind === "hfp") {
        return "HFP";
    }
    return "";
}

function _isProfileUnavailable(profile) {
    if (!profile || typeof profile !== "object") {
        return true;
    }
    // PulseAudioQt::Profile::Availability: Unknown = 0, Available = 1, Unavailable = 2.
    if (profile.availability === 2) {
        return true;
    }
    if (typeof profile.availability === "string" && profile.availability.trim().toLowerCase() === "unavailable") {
        return true;
    }
    if (profile.available === false) {
        return true;
    }
    return false;
}

function _isProfileExplicitlyAvailable(profile) {
    if (!profile || typeof profile !== "object") {
        return false;
    }
    if (profile.availability === 1) {
        return true;
    }
    if (typeof profile.availability === "string" && profile.availability.trim().toLowerCase() === "available") {
        return true;
    }
    return profile.available === true;
}

// Selects the highest-priority non-unavailable A2DP output profile index, preferring a2dp-sink* /
// bap-sink* over a2dp-duplex*. Returns -1 when no suitable A2DP profile exists.
function bestA2dpProfileIndex(profiles) {
    var seq = toSequence(profiles, MAX_SCAN);
    if (!seq || seq.length === 0) {
        return -1;
    }
    var bestIndex = -1;
    var bestTier = -1;
    var bestPriority = -1;
    var bestAvailRank = -1;

    for (var i = 0; i < seq.length; ++i) {
        var prof = seq[i];
        if (!prof || typeof prof !== "object" || typeof prof.name !== "string") {
            continue;
        }
        var name = prof.name.trim();
        if (classifyProfile(name) !== "a2dp" || _A2DP_SOURCE_RE.test(name)) {
            continue;
        }
        if (_isProfileUnavailable(prof)) {
            continue;
        }
        var tier = _A2DP_SINK_TIER_RE.test(name) ? 2 : 1;
        var prio = (typeof prof.priority === "number" && isFinite(prof.priority)) ? prof.priority : 0;
        var availRank = _isProfileExplicitlyAvailable(prof) ? 1 : 0;

        if (tier > bestTier
            || (tier === bestTier && prio > bestPriority)
            || (tier === bestTier && prio === bestPriority && availRank > bestAvailRank)) {
            bestIndex = i;
            bestTier = tier;
            bestPriority = prio;
            bestAvailRank = availRank;
        }
    }
    return bestIndex;
}

function _extractCardAddress(card) {
    if (!card || typeof card !== "object") {
        return "";
    }
    var props = (card.properties && typeof card.properties === "object") ? card.properties : null;
    if (props) {
        var fromBluezAddr = normalizeAddress(props["api.bluez5.address"]);
        if (fromBluezAddr.length > 0) {
            return fromBluezAddr;
        }
        var fromDevStr = normalizeAddress(props["device.string"]);
        if (fromDevStr.length > 0) {
            return fromDevStr;
        }
        var fromPath = normalizeAddress(props["api.bluez5.path"]);
        if (fromPath.length > 0) {
            return fromPath;
        }
    }
    if (typeof card.name === "string" && card.name.indexOf("bluez_card.") === 0) {
        return normalizeAddress(card.name.slice("bluez_card.".length));
    }
    return "";
}

// Matches a PulseAudio/PipeWire card against a BlueZ device via (1) api.bluez5.path === ubi,
// (2) normalized api.bluez5.address or device.string, or (3) bluez_card.<MAC> name.
function cardMatchesDevice(card, ubi, address) {
    if (!card || typeof card !== "object") {
        return false;
    }
    var props = (card.properties && typeof card.properties === "object") ? card.properties : null;
    var cleanUbi = typeof ubi === "string" ? ubi.trim() : "";
    if (cleanUbi.length > 0 && props && typeof props["api.bluez5.path"] === "string"
        && props["api.bluez5.path"].trim() === cleanUbi) {
        return true;
    }
    var targetMac = normalizeAddress(address) || normalizeAddress(cleanUbi);
    if (targetMac.length === 0) {
        return false;
    }
    if (props) {
        if (normalizeAddress(props["api.bluez5.address"]) === targetMac) {
            return true;
        }
        if (normalizeAddress(props["device.string"]) === targetMac) {
            return true;
        }
    }
    if (typeof card.name === "string"
        && card.name.toLowerCase() === ("bluez_card." + targetMac.replace(/:/g, "_")).toLowerCase()) {
        return true;
    }
    return false;
}

// Summarizes a Bluetooth audio card's active profile, codec, A2DP capability and lock state.
function inspectCard(card, lockedList) {
    if (!card || typeof card !== "object") {
        return {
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
        };
    }
    var address = _extractCardAddress(card);
    var profiles = toSequence(card.profiles, MAX_SCAN) || [];
    var idx = (typeof card.activeProfileIndex === "number"
        && isFinite(card.activeProfileIndex)
        && Math.floor(card.activeProfileIndex) === card.activeProfileIndex)
        ? card.activeProfileIndex
        : -1;
    var active = (idx >= 0 && idx < profiles.length) ? profiles[idx] : null;
    var activeProfileName = (active && typeof active.name === "string") ? active.name.trim() : "";
    var activeProfileDescription = (active && typeof active.description === "string") ? active.description : "";
    var codecLabel = parseCodecLabel(activeProfileName, activeProfileDescription);
    var profileKind = classifyProfile(activeProfileName);
    var bestA2dpIndex = bestA2dpProfileIndex(profiles);
    var canLockA2dp = bestA2dpIndex >= 0 && address.length > 0;
    var locked = address.length > 0 && isDeviceLocked(lockedList, address);

    return {
        hasCard: true,
        address: address,
        activeProfileName: activeProfileName,
        codecLabel: codecLabel,
        profileKind: profileKind,
        isA2dp: profileKind === "a2dp",
        isHfp: profileKind === "hfp",
        bestA2dpIndex: bestA2dpIndex,
        canLockA2dp: canLockA2dp,
        locked: locked
    };
}

// Bounded sliding-window rate limiter for A2DP snap-back (max 3 snaps per 5 s per card) so a
// stubborn Bluetooth driver or policy loop can never trigger an infinite switch cycle.
function recordSnapBack(timestamps, nowMs) {
    var now = (typeof nowMs === "number" && isFinite(nowMs)) ? nowMs : Date.now();
    var seq = toSequence(timestamps, MAX_SCAN) || [];
    var recent = [];
    for (var i = 0; i < seq.length; ++i) {
        var t = seq[i];
        if (typeof t === "number" && isFinite(t) && t <= now && (now - t) < SNAP_WINDOW_MS) {
            recent.push(t);
        }
    }
    if (recent.length >= MAX_SNAPS_PER_WINDOW) {
        return { allowed: false, timestamps: recent };
    }
    return { allowed: true, timestamps: recent.concat([now]) };
}
