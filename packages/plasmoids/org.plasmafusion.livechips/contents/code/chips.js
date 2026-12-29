// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Live chips (LiveChips board): what the chips show, from what the sources report. No QML here,
// so tests/chips.test.js runs it in node.
.pragma library

// The privacy kinds in the capsule, left to right: the most serious first.
var PRIVACY_ORDER = ["remote", "screen", "camera", "microphone", "ssh"];

// The board's glyphs (24-unit line paths, stroke 1.8).
var GLYPHS = {
    microphone: "M12 3a3 3 0 0 1 3 3v6a3 3 0 0 1-6 0V6a3 3 0 0 1 3-3zM5.5 11a6.5 6.5 0 0 0 13 0M12 17.5V21",
    camera: "M3 7h11a1 1 0 0 1 1 1v8a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1V8a1 1 0 0 1 1-1zM15 10.5l6-3.5v10l-6-3.5",
    screen: "M3 4h18a1 1 0 0 1 1 1v11a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1zM8 21h8M12 17v4M9 10.5l3-3 3 3M12 7.5v6",
    remote: "M5 3l12 6.5-5.5 1.5L9 16.5zM12 11l5 5",
    ssh: "M3 5h18a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1zM6.5 10l3 2.5-3 2.5M12 15.5h5",
    keepawake: "M4 9h12v5a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5zM16 10h1.5a2.5 2.5 0 0 1 0 5H16M8 3c0 1.5 1 1.5 1 3M12 3c0 1.5 1 1.5 1 3",
    // Plasma's notices in the island (the Island board's "volume, brightness and Plasma's notices")
    speaker: "M4 9.5h3.5L12 5.5v13l-4.5-4H4zM15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11",
    speakerOff: "M4 9.5h3.5L12 5.5v13l-4.5-4H4zM16 9.5l5 5M21 9.5l-5 5",
    microphoneOff: "M12 3a3 3 0 0 1 3 3v6a3 3 0 0 1-6 0V6a3 3 0 0 1 3-3zM5.5 11a6.5 6.5 0 0 0 13 0M12 17.5V21M4 4l16 16",
    sun: "M12 8.4a3.6 3.6 0 1 0 0 7.2a3.6 3.6 0 1 0 0-7.2zM12 3v2M12 19v2M3 12h2M19 12h2M5.6 5.6l1.4 1.4M17 17l1.4 1.4M5.6 18.4L7 17M17 7l1.4-1.4",
    keyboardLight: "M3 12h18v7H3zM7 15.5h10M12 3v3M6 5l1.5 2M18 5l-1.5 2",
    // and the board's "other notices": each its glyph, crossed out when off
    keyboard: "M3 6.5h18v11H3zM7 10h.01M10 10h.01M13 10h.01M16 10h.01M8 14h8",
    touchpad: "M4 5h16v14H4zM4 15h16M12 15v4",
    touchpadOff: "M4 5h16v14H4zM4 15h16M12 15v4M3 3l18 18",
    gauge: "M4.5 16a8 8 0 1 1 15 0M12 16l4-6",
    bell: "M6 16v-5a6 6 0 0 1 12 0v5l1.5 2h-15zM10 20.5a2 2 0 0 0 4 0",
    bellOff: "M6 16v-5a6 6 0 0 1 12 0v5l1.5 2h-15zM10 20.5a2 2 0 0 0 4 0M3 3l18 18",
    moon: "M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z",
    moonOff: "M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5zM3 3l18 18",
    clock: "M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18zM12 7.5v4.5l3 2",
    onScreenKeyboard: "M3 4h18v12H3zM7 8h.01M10 8h.01M13 8h.01M16 8h.01M8 12h8M9 20h6M12 16v4",
    onScreenKeyboardOff: "M3 4h18v12H3zM7 8h.01M10 8h.01M13 8h.01M16 8h.01M8 12h8M9 20h6M12 16v4M2 2l20 20",
    keepawakeOff: "M4 9h12v5a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5zM16 10h1.5a2.5 2.5 0 0 1 0 5H16M8 3c0 1.5 1 1.5 1 3M12 3c0 1.5 1 1.5 1 3M3 3l18 18",
    // Paired phone battery chip (Live Chips 2.0)
    phone: "M7 3h10a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2zM10.5 18h3",
    bolt: "M13 3L5.5 13h5.5L10 21l8.5-10H13z"
};

// The badge tints of the Colors board, behind a capsule of one kind and behind each panel row's
// glyph (the glyphs themselves take the colour scheme's ForegroundNeutral, -Positive, -Visited,
// -Negative and -Link).
var TINTS = {
    dark: {
        microphone: [242, 166, 90, 0.20], camera: [58, 166, 91, 0.22], screen: [155, 123, 240, 0.22],
        remote: [217, 67, 75, 0.24], recording: [217, 67, 75, 0.24], ssh: [91, 157, 255, 0.20],
        phoneCharging: [58, 166, 91, 0.22]
    },
    light: {
        microphone: [242, 166, 90, 0.24], camera: [58, 166, 91, 0.20], screen: [155, 123, 240, 0.20],
        remote: [217, 67, 75, 0.16], recording: [217, 67, 75, 0.16], ssh: [91, 157, 255, 0.18],
        phoneCharging: [58, 166, 91, 0.20]
    }
};

function tint(kind, dark) {
    var t = TINTS[dark ? "dark" : "light"][kind];
    return t ? { r: t[0] / 255, g: t[1] / 255, b: t[2] / 255, a: t[3] } : null;
}

// The privacy capsule for the kinds in use (an object of kind -> true): its glyphs in order, and
// the kind whose tint it takes (one kind only; several share a neutral capsule).
function capsule(active) {
    var kinds = [];
    for (var i = 0; i < PRIVACY_ORDER.length; ++i) {
        if (active[PRIVACY_ORDER[i]]) {
            kinds.push(PRIVACY_ORDER[i]);
        }
    }
    return { kinds: kinds, tintKind: kinds.length === 1 ? kinds[0] : "" };
}

// The %1 of a translated message whose pattern is known: the pattern is the same message with a
// marker in place of %1 (from the sending app's own catalogue, so any language works). Empty
// when the text does not have the pattern's shape.
function argument(text, pattern, marker) {
    text = String(text || "");
    pattern = String(pattern || "");
    var at = pattern.indexOf(marker);
    if (at < 0) {
        return "";
    }
    var prefix = pattern.slice(0, at);
    var suffix = pattern.slice(at + marker.length);
    if (text.length < prefix.length + suffix.length || text.slice(0, prefix.length) !== prefix
            || text.slice(text.length - suffix.length) !== suffix) {
        return "";
    }
    return text.slice(prefix.length, text.length - suffix.length);
}

// xdg-desktop-portal-kde's two status items share their id; the icon tells them apart
// (screencast.cpp media-record, remotedesktop.cpp krfb).
function portalKind(iconName) {
    if (iconName === "krfb") {
        return "remote";
    }
    if (iconName === "media-record") {
        return "screen";
    }
    return "";
}

// Strict validation of a systemd-logind session ID before passing to loginctl.
function isValidSessionId(id) {
    return typeof id === "string" && /^[A-Za-z0-9_-]+$/.test(id);
}

// systemd-logind sessions (Manager.ListSessions and each Session's properties) to the ones the
// chip shows: established remote sessions, including background logins (online), oldest first.
// { id, uid, user, remote, remoteHost, service, state, tty, type, leader, since (microseconds) }.
function remoteLogins(sessions) {
    var out = [];
    for (var i = 0; i < sessions.length; ++i) {
        var s = sessions[i];
        if (!s || !s.remote || (s.state !== "active" && s.state !== "online")) {
            continue;
        }
        var id = String(s.id || "");
        var leaderNum = Number(s.leader || 0);
        var uidNum = (s.uid !== undefined && s.uid !== null) ? Number(s.uid) : -1;
        out.push({
            id: id,
            user: String(s.user || ""),
            host: String(s.remoteHost || ""),
            service: String(s.service || ""),
            tty: String(s.tty || ""),
            type: String(s.type || ""),
            leader: isFinite(leaderNum) && leaderNum > 0 ? Math.floor(leaderNum) : 0,
            uid: isFinite(uidNum) && uidNum >= 0 ? Math.floor(uidNum) : -1,
            ssh: s.service === "sshd" || s.service === "tailscaled",
            since: Number(s.since || 0) / 1000,
            canDisconnect: isValidSessionId(id)
        });
    }
    out.sort(function (a, b) { return a.since - b.since || (a.id < b.id ? -1 : 1); });
    return out;
}

// Rich technical subtitle for a remote login (e.g. "sshd · pts/2 · PID 4123").
function remoteLoginDetail(login) {
    if (!login) {
        return "";
    }
    var parts = [];
    var svc = String(login.service || "").trim();
    var tty = String(login.tty || "").trim();
    var type = String(login.type || "").trim();
    var leader = Number(login.leader || 0);
    if (svc.length > 0) {
        parts.push(svc);
    }
    if (tty.length > 0) {
        parts.push(tty);
    } else if (type.length > 0 && type !== "unspecified") {
        parts.push(type);
    }
    if (isFinite(leader) && leader > 0) {
        parts.push("PID " + Math.floor(leader));
    }
    return parts.join(" · ");
}

// PulseAudio/PipeWire PA_INVALID_INDEX (UINT32_MAX), reported by pipewire-pulse for recording
// streams whose source link is not bound yet (virtual sources, early streams, no session manager).
var PA_INVALID_INDEX = 4294967295;

// Whether a PulseAudio/PipeWire SourceOutput is a real microphone capture rather than a virtual
// stream or a sink-monitor capture (cava, OBS desktop audio, EasyEffects monitor, pw-loopback).
// STREAM: { virtualStream, deviceIndex, properties }; REAL_SOURCE_INDICES: real source indices
// from SourceModel; REAL_SOURCE_NAMES / MONITOR_SOURCE_NAMES (optional): source names from
// SourceModel for validating PipeWire streams whose deviceIndex is PA_INVALID_INDEX.
// Optional fifth argument `options` supplies { realNodeIds, monitorIndices, monitorNodeIds,
// defaultSource, defaultSourceIndex } so numeric node.target (object.id) vs target.object
// (object.serial/index) stay in separate identifier namespaces and @DEFAULT_SOURCE@ aliases
// resolve against the actual default source before classification.
function isRealMicStream(stream, realSourceIndices, realSourceNames, monitorSourceNames, options) {
    if (!stream || stream.virtualStream === true) {
        return false;
    }
    var opts = (options && typeof options === "object") ? options : null;
    var realNodeIds = opts ? opts.realNodeIds : null;
    var monitorIndices = opts ? opts.monitorIndices : null;
    var monitorNodeIds = opts ? opts.monitorNodeIds : null;
    function hasAny(collection) {
        if (Array.isArray(collection)) {
            return collection.length > 0;
        }
        return !!(collection && typeof collection.size === "number" && collection.size > 0);
    }
    function hasIndex(collection, value) {
        if (Array.isArray(collection)) {
            for (var i = 0; i < collection.length; ++i) {
                if (Number(collection[i]) === value) {
                    return true;
                }
            }
            return false;
        }
        if (collection && typeof collection.has === "function") {
            return collection.has(value);
        }
        return false;
    }
    function hasName(collection, lowerName) {
        if (!lowerName) {
            return false;
        }
        if (Array.isArray(collection)) {
            for (var i = 0; i < collection.length; ++i) {
                if (String(collection[i] || "").trim().toLowerCase() === lowerName) {
                    return true;
                }
            }
            return false;
        }
        if (collection && typeof collection.forEach === "function") {
            var found = false;
            collection.forEach(function (entry) {
                if (!found && String(entry || "").trim().toLowerCase() === lowerName) {
                    found = true;
                }
            });
            return found;
        }
        return false;
    }
    function isMonitorName(value) {
        return value.length >= 8 && value.slice(-8) === ".monitor";
    }
    if (!hasAny(realSourceIndices)) {
        return false;
    }
    var props = (stream.properties && typeof stream.properties === "object") ? stream.properties : null;
    var targetKey = "";
    var target = "";
    if (props) {
        if (String(props["stream.capture.sink"] || "").trim().toLowerCase() === "true") {
            return false;
        }
        var role = String(props["media.role"] || "").trim().toLowerCase();
        if (role === "dsp" || role === "test") {
            return false;
        }
        var nodeName = String(props["node.name"] || "").trim().toLowerCase();
        if (isMonitorName(nodeName)) {
            return false;
        }
        var targetKeys = ["target.object", "node.target", "target.node"];
        for (var k = 0; k < targetKeys.length; ++k) {
            var tk = targetKeys[k];
            var tv = String(props[tk] || "").trim().toLowerCase();
            if (tv.length === 0) {
                continue;
            }
            if (isMonitorName(tv)
                    || tv === "@default_monitor@"
                    || tv === "@default_sink@"
                    || tv === "@default_audio_sink@"
                    || hasName(monitorSourceNames, tv)) {
                return false;
            }
            if (/^[0-9]+$/.test(tv)) {
                var tvNum = Number(tv);
                if (tk === "target.object" && hasIndex(monitorIndices, tvNum)) {
                    return false;
                }
                if (tk === "node.target" && hasIndex(monitorNodeIds, tvNum)) {
                    return false;
                }
            }
            if (target.length === 0) {
                targetKey = tk;
                target = tv;
            }
        }
    }
    var dev = Number(stream.deviceIndex);
    if (isFinite(dev) && dev >= 0 && dev !== PA_INVALID_INDEX) {
        return hasIndex(realSourceIndices, dev);
    }
    if (target.length === 0) {
        return false;
    }
    if (target === "@default_source@" || target === "@default_audio_source@") {
        if (!opts) {
            return false;
        }
        var defName = typeof opts.defaultSource === "string"
            ? opts.defaultSource.trim().toLowerCase() : "";
        if (defName.length > 0) {
            if (isMonitorName(defName)
                    || defName === "@default_monitor@"
                    || hasName(monitorSourceNames, defName)) {
                return false;
            }
            return hasName(realSourceNames, defName);
        }
        var defIdx = opts.defaultSourceIndex !== undefined && opts.defaultSourceIndex !== null
            ? Number(opts.defaultSourceIndex) : -1;
        return isFinite(defIdx) && defIdx >= 0 && defIdx !== PA_INVALID_INDEX
            && hasIndex(realSourceIndices, defIdx) && !hasIndex(monitorIndices, defIdx);
    }
    if (hasName(realSourceNames, target)) {
        return true;
    }
    if (/^[0-9]+$/.test(target)) {
        var numTarget = Number(target);
        if (targetKey === "target.object") {
            return hasIndex(realSourceIndices, numTarget) && !hasIndex(monitorIndices, numTarget);
        }
        if (targetKey === "node.target") {
            return hasIndex(realNodeIds, numTarget) && !hasIndex(monitorNodeIds, numTarget);
        }
        return false;
    }
    return false;
}

// Normalize a desktop/application ID for comparison (lowercase, without trailing .desktop).
function normalizeAppId(value) {
    var s = String(value || "").trim().toLowerCase();
    if (s.length > 8 && s.slice(-8) === ".desktop") {
        s = s.slice(0, -8);
    }
    return s;
}

// The apps reading a camera, from `pw-dump` (an array of PipeWire objects): enriched reader
// records { name, pid, appId, camera, device, source } for every video stream linked from a
// camera node (a Video/Source with media.role Camera, or a libcamera/v4l2 device node).
function cameraReaders(objects) {
    if (!Array.isArray(objects)) {
        return [];
    }
    var nodes = {};
    var links = [];
    for (var i = 0; i < objects.length; ++i) {
        var o = objects[i];
        if (!o || !o.info) {
            continue;
        }
        if (o.type === "PipeWire:Interface:Node") {
            nodes[o.id] = o.info.props || {};
        } else if (o.type === "PipeWire:Interface:Link") {
            links.push(o.info);
        }
    }
    function isCamera(props) {
        if (!props || props["media.class"] !== "Video/Source") {
            return false;
        }
        var api = String(props["device.api"] || "");
        return props["media.role"] === "Camera" || api === "libcamera" || api === "v4l2";
    }
    var out = [];
    for (var l = 0; l < links.length; ++l) {
        var from = nodes[links[l]["output-node-id"]];
        var to = nodes[links[l]["input-node-id"]];
        if (!isCamera(from) || !to || String(to["media.class"] || "").indexOf("Stream/Input/Video") !== 0) {
            continue;
        }
        var name = String(to["application.name"] || to["node.description"] || to["node.name"] || "").trim();
        if (name.length === 0) {
            continue;
        }
        var pidNum = Number(to["application.process.id"] || 0);
        var pid = isFinite(pidNum) && pidNum > 0 ? Math.floor(pidNum) : 0;
        var appId = String(to["pipewire.access.portal.app_id"] || to["application.id"] || "").trim();
        var camName = String(from["node.nick"] || from["node.description"] || from["node.name"] || "").trim();
        var existing = null;
        for (var j = 0; j < out.length; ++j) {
            if ((pid > 0 && out[j].pid === pid) || out[j].name.toLowerCase() === name.toLowerCase()) {
                existing = out[j];
                break;
            }
        }
        if (existing) {
            if (existing.pid === 0 && pid > 0) {
                existing.pid = pid;
            }
            if (existing.appId === "" && appId !== "") {
                existing.appId = appId;
            }
            if (existing.camera === "" && camName !== "") {
                existing.camera = camName;
            }
        } else {
            out.push({ name: name, pid: pid, appId: appId, camera: camName, device: "", source: "pipewire" });
        }
    }
    return out;
}

// App names reading a camera from `pw-dump` (unique, in order).
function cameraApps(objects) {
    return cameraReaders(objects).map(function (r) { return r.name; });
}

// Normalize entries emitted by plasma-fusion-v4l2-readers into camera reader records.
function v4l2Readers(entries) {
    if (!Array.isArray(entries)) {
        return [];
    }
    var out = [];
    for (var i = 0; i < entries.length; ++i) {
        var e = entries[i];
        if (!e || typeof e !== "object") {
            continue;
        }
        var device = String(e.device || "");
        var pid = Number(e.pid || 0);
        if (!/^\/dev\/video[0-9]+$/.test(device) || !isFinite(pid) || pid <= 0) {
            continue;
        }
        out.push({
            name: String(e.app || "").trim(),
            pid: Math.floor(pid),
            appId: String(e.appId || "").trim(),
            camera: String(e.camera || "").trim(),
            device: device,
            source: "v4l2"
        });
    }
    return out;
}

// Merge PipeWire and V4L2 camera readers, deduplicating by PID, normalized appId, or app name
// while keeping the richest metadata (pid, appId, camera label, device).
function mergeCameraReaders(pipewireReaders, v4l2List) {
    var out = [];
    function findMatch(cand) {
        var candId = normalizeAppId(cand.appId);
        var candName = String(cand.name || "").trim().toLowerCase();
        for (var i = 0; i < out.length; ++i) {
            var cur = out[i];
            if (cand.pid > 0 && cur.pid === cand.pid) {
                return cur;
            }
            if (candId !== "" && normalizeAppId(cur.appId) === candId) {
                return cur;
            }
            if (candName !== "" && cur.name.trim().toLowerCase() === candName) {
                return cur;
            }
        }
        return null;
    }
    function absorb(list) {
        if (!Array.isArray(list)) {
            return;
        }
        for (var i = 0; i < list.length; ++i) {
            var r = list[i];
            if (!r) {
                continue;
            }
            var item = {
                name: String(r.name || "").trim(),
                pid: Number(r.pid || 0) > 0 ? Math.floor(Number(r.pid)) : 0,
                appId: String(r.appId || "").trim(),
                camera: String(r.camera || "").trim(),
                device: String(r.device || "").trim(),
                source: String(r.source || "")
            };
            var hit = findMatch(item);
            if (hit) {
                if (hit.name === "" && item.name !== "") {
                    hit.name = item.name;
                }
                if (hit.pid === 0 && item.pid > 0) {
                    hit.pid = item.pid;
                }
                if (hit.appId === "" && item.appId !== "") {
                    hit.appId = item.appId;
                }
                if (hit.camera === "" && item.camera !== "") {
                    hit.camera = item.camera;
                }
                if (hit.device === "" && item.device !== "") {
                    hit.device = item.device;
                }
            } else {
                out.push(item);
            }
        }
    }
    absorb(pipewireReaders);
    absorb(v4l2List);
    return out;
}

// Match a camera reader against open task-manager windows [{ row, appId, appName, pid, closable, isWindow }]
// by exact AppPid, then normalized AppId, then case-insensitive AppName / iconGuess.
function matchCameraWindow(reader, windows, strictPid) {
    if (!reader || !Array.isArray(windows) || windows.length === 0) {
        return null;
    }
    var r = typeof reader === "string" ? { name: reader, pid: 0, appId: "" } : reader;
    var real = [];
    for (var i = 0; i < windows.length; ++i) {
        if (windows[i] && windows[i].isWindow !== false) {
            real.push(windows[i]);
        }
    }
    var pid = Number(r.pid || 0);
    var hasReaderPid = isFinite(pid) && pid > 0;
    if (hasReaderPid) {
        for (var p = 0; p < real.length; ++p) {
            if (Number(real[p].pid || 0) === pid) {
                return real[p];
            }
        }
    }
    function pidCompatible(win) {
        if (strictPid !== true || !hasReaderPid) {
            return true;
        }
        var wPid = Number(win.pid || 0);
        // Never allow destructive close fallback to target a different known process.
        return !(isFinite(wPid) && wPid > 0 && wPid !== pid);
    }
    var rId = normalizeAppId(r.appId);
    if (rId !== "") {
        var rTail = rId.indexOf(".") >= 0 ? rId.split(".").pop() : "";
        for (var a = 0; a < real.length; ++a) {
            if (!pidCompatible(real[a])) {
                continue;
            }
            var wId = normalizeAppId(real[a].appId);
            if (wId === "") {
                continue;
            }
            if (wId === rId || (rTail !== "" && wId === rTail) || (wId.indexOf(".") >= 0 && wId.split(".").pop() === rId)) {
                return real[a];
            }
        }
    }
    var rName = String(r.name || "").trim().toLowerCase();
    if (rName !== "") {
        var guessed = iconGuess(rName);
        for (var n = 0; n < real.length; ++n) {
            if (!pidCompatible(real[n])) {
                continue;
            }
            var wName = String(real[n].appName || "").trim().toLowerCase();
            var wAppId = normalizeAppId(real[n].appId);
            var wTail = wAppId.indexOf(".") >= 0 ? wAppId.split(".").pop() : "";
            if (wName === rName || wAppId === rName || (guessed !== "" && wAppId === guessed) || (wTail !== "" && wTail === rName)) {
                return real[n];
            }
        }
    }
    return null;
}

// Merge paired-phone batteries from BatteryControlModel (Solid, primary) and passive KDE Connect
// D-Bus fallback, filtering invalid charges and deduplicating by device name (Solid wins).
function mergePhoneBatteries(solidPhones, kdeConnectPhones) {
    var out = [];
    var seen = Object.create(null);
    function take(list, fallbackSource) {
        if (!Array.isArray(list)) {
            return;
        }
        for (var i = 0; i < list.length; ++i) {
            var item = list[i];
            if (!item) {
                continue;
            }
            var pct = Number(item.percent);
            if (!isFinite(pct) || pct < 0 || pct > 100) {
                continue;
            }
            var name = String(item.name || "").trim();
            var key = name.toLowerCase();
            if (key !== "" && seen[key]) {
                continue;
            }
            if (key !== "") {
                seen[key] = true;
            }
            out.push({
                name: name,
                percent: Math.round(pct),
                charging: item.charging === true,
                source: String(item.source || fallbackSource)
            });
        }
    }
    take(solidPhones, "solid");
    take(kdeConnectPhones, "kdeconnect");
    return out;
}

// Top bar inset in screen-local pixels from Plasma's ContainmentItem.availableScreenRect
// (always relative to the containment/screen, 0..screenGeometry.height).
function screenTopInset(availRect, screenGeom) {
    if (!availRect || !screenGeom || availRect.height <= 0 || screenGeom.height <= 0) {
        return 0;
    }
    var ay = Number(availRect.y) || 0;
    var sh = Number(screenGeom.height) || 0;
    if (ay > 0 && ay < sh) {
        return ay;
    }
    return 0;
}

// The status items being read (StatusItems.qml): a read gets the token of the item's registration,
// and its reply is taken only while that token is current, so a reply that comes after the item
// unregistered (readForgotten) is dropped, also when the same name registers again. Replies to
// reads of one registration all count (D-Bus keeps their order).
function newReads() {
    return { serial: 0, live: {} };
}
function readStarted(reads, key) {
    if (!(key in reads.live)) {
        reads.serial += 1;
        reads.live[key] = reads.serial;
    }
    return reads.live[key];
}
function readForgotten(reads, key) {
    delete reads.live[key];
}
function readCurrent(reads, key, token) {
    return reads.live[key] === token;
}

// What the chips are, without the running time: the chips' places change only with it.
function layoutKey(capsuleKinds, recording, keepAwake, phoneBattery, quiet) {
    return capsuleKinds.join(",") + "|" + (recording ? "recording" : "") + "|" + (keepAwake ? "keepawake" : "")
        + (phoneBattery ? "|phone" : "") + (quiet ? "|quiet" : "");
}

// Keep awake's time left as whole hours and minutes, the minutes rounded up (a timer with 30 s
// left says 1 min, not 0).
function timeLeft(endMs, nowMs) {
    var minutes = Math.max(0, Math.ceil((endMs - nowMs) / 60000));
    return { hours: Math.floor(minutes / 60), minutes: minutes % 60, total: minutes };
}

// ---- The island (board Island.dc.html): while the top bar is hidden, after Apple's Dynamic Island.

// The colours on the island: it is black in light and dark, so its glyphs and dots take the dark
// colour scheme's semantic colours (PlasmaFusionDark.colors [Colors:Window]: ForegroundPositive,
// -Neutral, -Visited, -Negative, -Link), the LiveChips board's dark ones.
var ISLAND_COLOURS = {
    camera: "#7fd99c", microphone: "#f5c08c", screen: "#c3a6ff", remote: "#ff8a8f", recording: "#ff8a8f", ssh: "#8ab8ff"
};

// Plasma's notices (plasmashell 6.7.5 shell/osd.cpp, its osdProgress and osdText signals): the
// glyph the board draws for Plasma's icon name, or "" (the island then shows Plasma's icon itself:
// a player's, or another notice's). The names are osd.cpp's and those the other parts of Plasma
// 6.7.5 send through its showText: KWin's Night Light (redshift-status-day when it resumes by
// day), the notifications' Do Not Disturb, the time zone (geotimezoned). plasma-pa names the
// output device's notice with -symbolic, and -rtl right to left (audioicon.cpp): the same icon.
var NOTICE_GLYPHS = {
    "audio-volume-muted": "speakerOff",
    "microphone-sensitivity-muted": "microphoneOff",
    "video-display-brightness": "sun",
    "input-keyboard-brightness": "keyboardLight",
    "keyboard-layout": "keyboard",
    "input-touchpad-on": "touchpad",
    "input-touchpad-off": "touchpadOff",
    "battery-profile-powersave": "gauge",
    "speedometer": "gauge",
    "battery-profile-performance": "gauge",
    "notifications": "bell",
    "notifications-disabled": "bellOff",
    "redshift-status-on": "moon",
    "redshift-status-day": "moon",
    "redshift-status-off": "moonOff",
    "input-keyboard-virtual-on": "onScreenKeyboard",
    "input-keyboard-virtual-off": "onScreenKeyboardOff",
    "system-suspend-inhibited": "keepawake",
    "system-suspend-uninhibited": "keepawakeOff",
    "clock": "clock"
};
function noticeGlyph(icon) {
    var name = String(icon || "").replace(/-rtl$/, "").replace(/-symbolic$/, "");
    if (Object.prototype.hasOwnProperty.call(NOTICE_GLYPHS, name)) {
        return NOTICE_GLYPHS[name];
    }
    if (name.indexOf("audio-volume-") === 0) {
        return "speaker";
    }
    if (name.indexOf("microphone-sensitivity-") === 0) {
        return "microphone";
    }
    return "";
}

// The level's colours on the island: white to 100 %, then Plasma's own steps (osd.cpp: warning to
// 125 %, danger past it), in the island's microphone and recording colours.
var NOTICE_COLOURS = { plain: "#ffffff", warning: "#f5c08c", danger: "#ff8a8f" };

// A notice as the island shows it: from osdProgress(ICON, PERCENT, MAXIMUM, TEXT) a level, from
// osdText(ICON, TEXT) (PERCENT null) a text. { glyph, icon, level: bool, value: "60", fill: 0..1
// of the bar, tick: where 100 % is on the bar when the maximum is above it (else -1), tone: "plain" |
// "warning" | "danger", text: one line (Plasma's lines joined with " · ") }.
function notice(icon, percent, maximum, text) {
    var level = percent !== null && percent !== undefined;
    var p = level ? Math.max(0, Number(percent) || 0) : 0;
    var max = level ? Math.max(1, Number(maximum) || 100) : 100;
    return {
        glyph: noticeGlyph(icon),
        icon: String(icon || ""),
        level: level,
        value: level ? String(Math.round(p)) : "",
        fill: level ? Math.min(p, max) / max : 0,
        tick: level && max > 100 ? 100 / max : -1,
        tone: !level || p <= 100 ? "plain" : p <= 125 ? "warning" : "danger",
        text: String(text || "").split("\n").map(function (line) { return line.trim(); })
            .filter(function (line) { return line.length > 0; }).join(" · ")
    };
}

// What the island shows, from what is going on: S { privacy: [kinds] (capsule().kinds),
// recording, keepAwake, music (playing): bools, musicOpened: the music's view is open, musicPlayer:
// a player is still there (paused in its open view the music stays, so Play is there; a player
// that quit takes it along), fullScreen: the active window of the screen is full screen }.
// The privacy kinds always come first, then a screen recording, a Keep awake timer and the music
// playing: the first two of them show (the first in the island, the second in a bubble beside
// it). In a full-screen window only the privacy kinds show, as dots. { mode: "none" | "compact" |
// "dots", items: [names], dots: [privacy kinds] }. A notice of Plasma's (S.notice, notice())
// takes the island while it shows, also over a full-screen window: { mode: "compact", items:
// ["notice"], dots, notice }.
function island(s) {
    var privacy = s.privacy || [];
    if (s.notice) {
        return { mode: "compact", items: ["notice"], dots: privacy.slice(), notice: s.notice };
    }
    if (s.fullScreen) {
        return privacy.length > 0 ? { mode: "dots", items: [], dots: privacy.slice() } : { mode: "none", items: [], dots: [] };
    }
    var items = [];
    if (privacy.length > 0) {
        items.push("privacy");
    }
    if (s.recording) {
        items.push("recording");
    }
    if (s.quiet) {
        items.push("quiet");
    }
    if (s.keepAwake) {
        items.push("keepawake");
    }
    if (s.music || (s.musicOpened && s.musicPlayer)) {
        items.push("music");
    }
    if (s.phoneBattery) {
        items.push("phone");
    }
    items = items.slice(0, 2);
    return { mode: items.length > 0 ? "compact" : "none", items: items, dots: privacy.slice() };
}

// The opened island's rows: one for each app (by name, whatever it uses) and each remote login,
// the most serious first, each with its kinds in the capsule's order and the action that ends
// the most serious of them: End (remote control), Stop sharing (the screen), Mute or Unmute (the
// microphone: an app's streams together, Mute while any of them records), Disconnect (SSH with a
// validated logind session id). MICROPHONE_APPS [{ name, muted }], CAMERA_APPS [names or reader
// objects { name, pid, appId, camera, canFocus, canClose }] (else CAMERA_NAMES while a camera is
// in use), PORTAL [{ key, kind, app }], LOGINS [{ id, user, host, service, tty, type, leader }].
// [{ app, kinds, action: "end" | "stop" | "mute" | "unmute" | "disconnect" | "",
//    microphones: [indexes], session: key, login, detail, pid, appId, camera, canFocus, canClose }]
function islandRows(microphoneApps, cameraApps, cameraInUse, cameraNames, portal, logins) {
    var rows = [];
    function row(name) {
        var key = String(name || "").toLowerCase();
        for (var i = 0; i < rows.length; ++i) {
            if (rows[i].login === "" && rows[i].app.toLowerCase() === key) {
                return rows[i];
            }
        }
        var r = {
            app: String(name || ""), kinds: [], action: "", microphones: [], session: "", login: "",
            detail: "", pid: 0, appId: "", camera: "", canFocus: false, canClose: false
        };
        rows.push(r);
        return r;
    }
    function add(r, kind) {
        if (r.kinds.indexOf(kind) < 0) {
            r.kinds.push(kind);
            r.kinds.sort(function (a, b) { return PRIVACY_ORDER.indexOf(a) - PRIVACY_ORDER.indexOf(b); });
        }
    }
    for (var m = 0; m < microphoneApps.length; ++m) {
        var mic = row(microphoneApps[m].name);
        add(mic, "microphone");
        mic.microphones.push(m);
        if (mic.action === "" || mic.action === "unmute") {
            mic.action = microphoneApps[m].muted ? "unmute" : "mute";
        }
    }
    if (cameraInUse) {
        var named = cameraApps.length > 0 ? cameraApps : cameraNames;
        for (var c = 0; c < named.length; ++c) {
            var entry = named[c];
            var camObj = (entry && typeof entry === "object") ? entry : { name: String(entry || "") };
            var cr = row(camObj.name || camObj.camera || "");
            add(cr, "camera");
            if (camObj.pid && cr.pid === 0) {
                cr.pid = Number(camObj.pid) || 0;
            }
            if (camObj.appId && cr.appId === "") {
                cr.appId = String(camObj.appId);
            }
            if (camObj.camera && cr.camera === "") {
                cr.camera = String(camObj.camera);
            }
            if (camObj.canFocus === true) {
                cr.canFocus = true;
            }
            if (camObj.canClose === true) {
                cr.canClose = true;
            }
        }
        if (named.length === 0) {
            add(row(""), "camera");
        }
    }
    for (var p = 0; p < portal.length; ++p) {
        var s = portal[p];
        if (s.kind !== "screen" && s.kind !== "remote") {
            continue;
        }
        var r = row(s.app);
        add(r, s.kind);
        if (s.kind === "remote" || r.action !== "end") {
            r.action = s.kind === "remote" ? "end" : "stop";
            r.session = String(s.key);
        }
    }
    for (var l = 0; l < logins.length; ++l) {
        var loginId = String(logins[l].id || "");
        rows.push({
            app: logins[l].host !== "" ? logins[l].user + "@" + logins[l].host : logins[l].user,
            kinds: ["ssh"],
            action: isValidSessionId(loginId) ? "disconnect" : "",
            microphones: [],
            session: "",
            login: loginId,
            detail: remoteLoginDetail(logins[l]),
            pid: 0,
            appId: "",
            camera: "",
            canFocus: false,
            canClose: false
        });
    }
    rows.sort(function (a, b) { return PRIVACY_ORDER.indexOf(a.kinds[0]) - PRIVACY_ORDER.indexOf(b.kinds[0]); });
    return rows;
}

// An icon name to try for an app known by its name ("Firefox" -> "firefox", "Google Chrome" ->
// "google-chrome"); the island shows the kind's glyph when the theme has no such icon.
function iconGuess(name) {
    return String(name || "").trim().toLowerCase().replace(/\s+/g, "-");
}

// Whether a screen is taken by a full-screen window, from its WINDOWS [{ fullScreen, minimized }],
// the last activated first: the first one not minimized is full screen. Not the globally active
// window: with another screen's window focused, the full-screen one still covers its screen.
function fullScreenOf(windows) {
    for (var i = 0; i < windows.length; ++i) {
        if (!windows[i].minimized) {
            return windows[i].fullScreen === true;
        }
    }
    return false;
}
