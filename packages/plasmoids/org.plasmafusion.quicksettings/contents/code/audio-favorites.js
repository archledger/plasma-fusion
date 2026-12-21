.pragma library
// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

var MAX_FAVORITES = 32;
// PA_INVALID_INDEX: the output has no card, so no card details will follow.
var NO_CARD = 4294967295;

function sinkName(device) {
    const name = device && device.name;
    // Only a symbolic sink name, never a transient index or a pactl special target.
    return typeof name === "string" && name !== "auto_null" && /^[A-Za-z_][A-Za-z0-9_.:-]{0,254}$/.test(name)
        ? name : "";
}

// The output's card is listed by index but has not arrived, or has left; its details may still
// add the serial that completes the output's key.
function cardPending(device, cards) {
    const index = device ? device.cardIndex : undefined;
    return typeof index === "number" && index !== NO_CARD
        && !(cards || []).some(card => card.index === index);
}

function cardProperties(device, cards) {
    const card = cards && device.cardIndex !== undefined && cards.find(c => c.index === device.cardIndex);
    return (card && card.properties) || {};
}

function normalizedId(value) {
    return typeof value === "string" ? value.toLowerCase().replace(/[\s_.:-]+/g, "") : "";
}

function outputKey(device, cards) {
    const name = sinkName(device);
    if (!name) {
        return "";
    }
    // BlueZ may assign a different node suffix when the same headset reconnects.
    const bluez = /^bluez_(?:output|sink)\.([a-f0-9]{2}(?:_[a-f0-9]{2}){5})(?:\.|$)/i.exec(name);
    if (bluez) {
        return "bt:" + bluez[1].toUpperCase();
    }
    const properties = device.properties || {};
    const card = cardProperties(device, cards);
    const serial = card["device.serial"] || properties["device.serial"];
    // A replacement USB device can reuse the same port, model and symbolic name.
    const usb = [card, properties].some(p => p["device.bus"] === "usb"
        || /usb/i.test(p["device.bus_path"] || p["device.bus-path"] || p["sysfs.path"] || ""))
        || /^alsa_output\.usb[-_.]/i.test(name);
    if (usb) {
        // udev can supply just vendor_model as ID_SERIAL on devices without a unit serial.
        const vendor = card["device.vendor.name"] || properties["device.vendor.name"] || "";
        const product = card["device.product.name"] || properties["device.product.name"] || "";
        const id = normalizedId(serial);
        if (!id || id === normalizedId(vendor + "_" + product)) {
            return "";
        }
    }
    if (typeof serial === "string" && (serial.length > 240 || /[\x00-\x1f\x7f]/.test(serial))) {
        return "";
    }
    return "sink:" + name + (typeof serial === "string" && serial ? "/" + serial : "");
}

// The key a new star saves. Apart from a Bluetooth address, it waits for the card details, so a
// favorite never keeps a key that stops matching its output once they arrive.
function starKey(device, cards) {
    const key = outputKey(device, cards);
    return key.startsWith("bt:") || !cardPending(device, cards) ? key : "";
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

// Whether a listed sink with the saved name may still be the saved unit. Only the sole sink with
// that name, with its card details and a serial different from the saved one, proves otherwise.
function mayBeListed(key, devices, cards) {
    const slash = key.indexOf("/");
    const name = key.slice(5, slash < 0 ? key.length : slash);
    const named = devices.filter(device => sinkName(device) === name);
    if (named.length !== 1) {
        return named.length > 1;
    }
    const device = named[0];
    const listed = outputKey(device, cards);
    const serial = slash < 0 ? "" : normalizedId(key.slice(slash + 1));
    const other = listed.startsWith("sink:" + name + "/") ? normalizedId(listed.slice(name.length + 6)) : "";
    return !serial || !other || other === serial || cardPending(device, cards);
}

function unavailableFavorites(keys, devices, cards) {
    const live = new Set(devices.map(device => outputKey(device, cards)));
    // Removal only offers outputs that are really gone, so incomplete identities keep their keys.
    return keys.filter(key => !live.has(key) && !(key.startsWith("sink:") && mayBeListed(key, devices, cards)));
}

function connected(device, unavailablePort) {
    const port = device && device.ports && device.ports[device.activePortIndex];
    return !port || unavailablePort === undefined || port.availability !== unavailablePort;
}

function uniqueOutput(devices, key, cards) {
    const matches = devices.filter(device => outputKey(device, cards) === key);
    if (matches.length !== 1 || devices.some(device => device !== matches[0] && device.name === matches[0].name)) {
        return null;
    }
    return matches[0];
}

// Whether the default may be a sink that Sound does not list, such as a virtual one. A listed
// output with its name or key means it is an old object while that output reconnects.
function unlistedDefault(devices, current, here, cards) {
    const name = sinkName(current);
    return devices.every(device => sinkName(device) !== name
        && !(here && outputKey(device, cards) === here));
}

function nextOutput(keys, devices, current, cards, unavailablePort) {
    const here = outputKey(current, cards);
    if (!sinkName(current)) {
        return null;
    }
    if (devices.includes(current) ? here && uniqueOutput(devices, here, cards) !== current
                                  : !unlistedDefault(devices, current, here, cards)) {
        return null;
    }
    const start = keys.indexOf(here);
    for (let offset = 1; offset <= keys.length; ++offset) {
        const key = keys[(start + offset) % keys.length];
        if (key === here) {
            continue;
        }
        if (devices.some(device => outputKey(device, cards) === key)) {
            const candidate = uniqueOutput(devices, key, cards);
            if (!candidate || connected(candidate, unavailablePort)) {
                return candidate;
            }
        }
    }
    return null;
}

function switchCommand(device) {
    // pulseaudio-qt's default setter also rewrites stored application routes.
    const name = sinkName(device);
    return name ? "timeout 2s pactl set-default-sink " + name : "";
}

function outputLabel(device, cards) {
    const text = device && typeof device.description === "string" ? device.description.trim() : "";
    if (!text || /[<>\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]/.test(text)
            || /[a-f0-9]{2}(?:[ :_-]*[a-f0-9]{2}){5}/i.test(text)) {
        return "";
    }
    const ids = [device.name, device.properties && device.properties["device.serial"],
                 cardProperties(device, cards)["device.serial"]];
    const normalized = normalizedId(text);
    if (ids.map(normalizedId).some(id => id && normalized.includes(id))) {
        return "";
    }
    return Array.from(text).slice(0, 64).join("");
}
