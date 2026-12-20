.pragma library
// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

var MAX_FAVORITES = 32;

function sinkName(device) {
    const name = device && device.name;
    // Only a symbolic sink name, never a transient index or a pactl special target.
    return typeof name === "string" && name !== "auto_null" && /^[A-Za-z_][A-Za-z0-9_.:-]{0,254}$/.test(name)
        ? name : "";
}

function outputKey(device) {
    const name = sinkName(device);
    if (!name) {
        return "";
    }
    // BlueZ may assign a different node suffix when the same headset reconnects.
    const bluez = /^bluez_(?:output|sink)\.([a-f0-9]{2}(?:_[a-f0-9]{2}){5})(?:\.|$)/i.exec(name);
    if (bluez) {
        return "bt:" + bluez[1].toUpperCase();
    }
    const serial = device.properties && device.properties["device.serial"];
    if (typeof serial === "string" && (serial.length > 240 || /[\x00-\x1f\x7f]/.test(serial))) {
        return "";
    }
    return "sink:" + name + (typeof serial === "string" && serial ? "/" + serial : "");
}

function readFavorites(raw) {
    if (typeof raw !== "string" || !raw || raw.length > 32768) {
        return [];
    }
    let entries;
    try {
        entries = JSON.parse(raw);
    } catch (_) {
        return [];
    }
    if (!Array.isArray(entries)) {
        return [];
    }
    return [...new Set(entries.filter(k => typeof k === "string" && k.length <= 512
        && /^(?:bt|sink):.+$/.test(k)))].slice(0, MAX_FAVORITES);
}

function toggleFavorite(keys, key) {
    if (!key || key.length > 512) {
        return keys;
    }
    if (keys.includes(key)) {
        return keys.filter(k => k !== key);
    }
    return keys.length < MAX_FAVORITES ? keys.concat([key]) : keys;
}

function uniqueOutput(devices, key) {
    const matches = devices.filter(device => outputKey(device) === key);
    if (matches.length !== 1 || devices.some(device => device !== matches[0] && device.name === matches[0].name)) {
        return null;
    }
    return matches[0];
}

function nextOutput(keys, devices, current) {
    const here = outputKey(current);
    if (!here || uniqueOutput(devices, here) !== current) {
        return null;
    }
    const start = keys.indexOf(here);
    for (let offset = 1; offset <= keys.length; ++offset) {
        const key = keys[(start + offset) % keys.length];
        if (key === here) {
            continue;
        }
        if (devices.some(device => outputKey(device) === key)) {
            return uniqueOutput(devices, key);
        }
    }
    return null;
}

function switchCommand(device) {
    // pulseaudio-qt's default setter also rewrites stored application routes.
    const name = sinkName(device);
    return name ? "timeout 2s pactl set-default-sink " + name : "";
}

function outputLabel(device) {
    const text = device && typeof device.description === "string" ? device.description.trim() : "";
    if (!text || text === device.name || /[<>\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]/.test(text)
            || /[a-f0-9]{2}(?:[:_-][a-f0-9]{2}){5}/i.test(text)) {
        return "";
    }
    return Array.from(text).slice(0, 64).join("");
}
