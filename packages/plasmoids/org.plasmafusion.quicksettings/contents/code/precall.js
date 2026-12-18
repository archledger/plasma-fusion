.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Pre-Call Check and Global Mic & Camera Kill Switch pure state logic and CWE-78-safe
    helper command builders (packages/privacy-killswitch/plasma-fusion-camera-kill).
    Tested by tests/precall.test.js (node).
*/

var HELPER = "plasma-fusion-camera-kill";

// Exact lookup order matching tools/device/fusion-config.sh HELPER_DIRS.
var HELPER_DIRS = [
    "$HOME/.local/libexec/plasma-fusion",
    "/usr/local/libexec/plasma-fusion",
    "/usr/libexec/plasma-fusion",
    "/usr/lib/plasma-fusion",
    "/run/current-system/sw/libexec/plasma-fusion"
];

var ALLOWED_ACTIONS = ["status", "enable", "disable", "toggle"];

// 24 x 24 board camera glyphs (stroke 1.8, matching org.plasmafusion.livechips/contents/code/chips.js).
var CAMERA_ICON = "M3 7h11a1 1 0 0 1 1 1v8a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1V8a1 1 0 0 1 1-1zM15 10.5l6-3.5v10l-6-3.5";
var CAMERA_OFF_ICON = CAMERA_ICON + "M4 4l16 16";

// Build a constant allowlisted shell command over the 5 HELPER_DIRS with zero untrusted interpolation (CWE-78).
function helperCommand(action, options) {
    if (typeof action !== "string" || ALLOWED_ACTIONS.indexOf(action) < 0) {
        return "";
    }
    var opts = options && typeof options === "object" ? options : {};
    var args = [action];
    if (action !== "status" && opts.noRestart === true) {
        args.push("--no-restart");
    }
    if (opts.dryRun === true) {
        args.push("--dry-run");
    }
    var dirExpr = "\"$HOME/.local/libexec/plasma-fusion\" /usr/local/libexec/plasma-fusion "
        + "/usr/libexec/plasma-fusion /usr/lib/plasma-fusion /run/current-system/sw/libexec/plasma-fusion";
    return "sh -c 'for d in " + dirExpr + "; do "
        + "if [ -x \"$d/" + HELPER + "\" ]; then exec \"$d/" + HELPER + "\" " + args.join(" ") + "; fi; done; "
        + "printf \"%s\\n\" \"{\\\"status\\\":\\\"error\\\",\\\"code\\\":\\\"missing_helper\\\"}\"' " + HELPER;
}

function statusCommand(options) {
    return helperCommand("status", options);
}

function enableCommand(options) {
    return helperCommand("enable", options);
}

function disableCommand(options) {
    return helperCommand("disable", options);
}

function toggleCommand(options) {
    return helperCommand("toggle", options);
}

// Parse ASCII JSON stdout from plasma-fusion-camera-kill, preserving structured error codes even
// when exitCode is non-zero (e.g. symlink_refused, unmanaged_file).
function parseHelperResult(exitCode, stdout) {
    var raw = String(stdout || "").trim();
    var payload = null;
    if (raw.length > 0) {
        try {
            payload = JSON.parse(raw);
        } catch (_e) {
            payload = null;
        }
    }
    if (!payload || typeof payload !== "object") {
        return {
            ok: false,
            cameraKilled: false,
            configPath: "",
            activeCameraLinks: 0,
            disconnectedLinks: 0,
            restarted: false,
            changed: false,
            dryRun: false,
            note: "",
            code: "failed",
            message: ""
        };
    }
    if (payload.status === "ok" && exitCode === 0) {
        return {
            ok: true,
            cameraKilled: Boolean(payload.cameraKilled),
            configPath: typeof payload.configPath === "string" ? payload.configPath : "",
            activeCameraLinks: Number.isFinite(Number(payload.activeCameraLinks))
                ? Math.max(0, Math.floor(Number(payload.activeCameraLinks))) : 0,
            disconnectedLinks: Number.isFinite(Number(payload.disconnectedLinks))
                ? Math.max(0, Math.floor(Number(payload.disconnectedLinks))) : 0,
            restarted: Boolean(payload.restarted),
            changed: Boolean(payload.changed),
            dryRun: Boolean(payload.dryRun),
            note: typeof payload.note === "string" ? payload.note : "",
            code: "",
            message: ""
        };
    }
    var code = typeof payload.code === "string" && payload.code.length > 0 ? payload.code : "failed";
    var message = typeof payload.message === "string" ? payload.message : "";
    return {
        ok: false,
        cameraKilled: false,
        configPath: typeof payload.configPath === "string" ? payload.configPath : "",
        activeCameraLinks: 0,
        disconnectedLinks: 0,
        restarted: false,
        changed: false,
        dryRun: false,
        note: "",
        code: code,
        message: message
    };
}

// True when a PipeWire/PulseAudio source object is a real microphone input (never a sink monitor).
function isRealInputSource(source) {
    if (!source || typeof source !== "object") {
        return false;
    }
    var name = String(source.name || "");
    if (name.length === 0 || name === "auto_null.monitor") {
        return false;
    }
    if (name.length > 8 && name.slice(-8) === ".monitor") {
        return false;
    }
    return true;
}

// True when at least one real microphone exists and every real microphone is muted.
function allSourcesMuted(sources) {
    if (!Array.isArray(sources)) {
        return false;
    }
    var count = 0;
    for (var i = 0; i < sources.length; ++i) {
        var s = sources[i];
        if (!isRealInputSource(s)) {
            continue;
        }
        count += 1;
        if (!s.muted) {
            return false;
        }
    }
    return count > 0;
}

// Plan deterministic global mic mute/unmute updates across real SourceModel devices.
// On mute: remembers previously unmuted source names (preserving prior memory on redundant mutes).
// On unmute: restores only remembered sources when still present, falling back to preferredName
// or all real sources so the user cannot be stranded muted after hotplugging a different mic.
function planGlobalMicMute(sources, muted, rememberedNames, preferredName) {
    var real = [];
    if (Array.isArray(sources)) {
        for (var i = 0; i < sources.length; ++i) {
            if (isRealInputSource(sources[i])) {
                real.push(sources[i]);
            }
        }
    }
    var prev = Array.isArray(rememberedNames) ? rememberedNames.slice() : [];
    var updates = [];
    if (muted) {
        var unmutedNow = [];
        for (var j = 0; j < real.length; ++j) {
            var name = String(real[j].name);
            if (!real[j].muted && unmutedNow.indexOf(name) < 0) {
                unmutedNow.push(name);
            }
            updates.push({ name: name, muted: true });
        }
        return {
            updates: updates,
            remembered: unmutedNow.length > 0 ? unmutedNow : prev
        };
    }

    var matched = [];
    for (var k = 0; k < real.length; ++k) {
        var candidate = String(real[k].name);
        if (prev.indexOf(candidate) >= 0) {
            matched.push({ name: candidate, muted: false });
        }
    }
    if (matched.length > 0) {
        return { updates: matched, remembered: [] };
    }
    var pref = String(preferredName || "");
    if (pref.length > 0) {
        for (var p = 0; p < real.length; ++p) {
            if (String(real[p].name) === pref) {
                return { updates: [{ name: pref, muted: false }], remembered: [] };
            }
        }
    }
    for (var m = 0; m < real.length; ++m) {
        updates.push({ name: String(real[m].name), muted: false });
    }
    return { updates: updates, remembered: [] };
}

// Combined Global Mic & Camera Kill Switch status.
// When micControllable is false (no real microphone connected and no Plasma 6.8 global mute API),
// cameraKilled alone represents the engaged state so users without a mic can still toggle off.
function killSwitchState(micMuted, cameraKilled, micControllable) {
    var hasMic = micControllable === undefined ? true : Boolean(micControllable);
    var mic = Boolean(micMuted);
    var cam = Boolean(cameraKilled);
    if (!hasMic) {
        return cam
            ? { mode: "all", active: true, partial: false }
            : { mode: "off", active: false, partial: false };
    }
    if (mic && cam) {
        return { mode: "all", active: true, partial: false };
    }
    if (mic && !cam) {
        return { mode: "mic_only", active: false, partial: true };
    }
    if (!mic && cam) {
        return { mode: "camera_only", active: false, partial: true };
    }
    return { mode: "off", active: false, partial: false };
}

// Privacy-first toggle target: disengage only when every controllable sensor is already blocked;
// from off or any partial state, engage the full kill switch.
function nextKillSwitchTarget(micMuted, cameraKilled, micControllable) {
    var hasMic = micControllable === undefined ? true : Boolean(micControllable);
    return !((hasMic ? Boolean(micMuted) : true) && Boolean(cameraKilled));
}

// Clamp live VolumeMonitor peak level into [0, 1], forcing 0 whenever muted or non-finite.
function normalizeMicLevel(volume, muted) {
    if (muted) {
        return 0;
    }
    var v = Number(volume);
    if (!Number.isFinite(v) || v <= 0) {
        return 0;
    }
    return v > 1 ? 1 : v;
}

// Session-wide shared camera kill-switch state across Quick Settings instances in plasmashell
// (.pragma library singleton) so multi-bar setups never diverge after a toggle on another output.
var _sharedCameraState = null;
var _sharedCameraListeners = [];

function getSharedCameraState() {
    return _sharedCameraState;
}

function subscribeCameraState(listener) {
    if (typeof listener !== "function") {
        return;
    }
    if (_sharedCameraListeners.indexOf(listener) < 0) {
        _sharedCameraListeners.push(listener);
    }
}

function unsubscribeCameraState(listener) {
    var idx = _sharedCameraListeners.indexOf(listener);
    if (idx >= 0) {
        _sharedCameraListeners.splice(idx, 1);
    }
}

function publishCameraState(state) {
    if (!state || typeof state !== "object") {
        return;
    }
    _sharedCameraState = {
        loaded: Boolean(state.loaded),
        helperAvailable: state.helperAvailable !== false,
        cameraKilled: Boolean(state.cameraKilled),
        activeCameraLinks: Number.isFinite(Number(state.activeCameraLinks))
            ? Math.max(0, Math.floor(Number(state.activeCameraLinks))) : 0,
        cameraNote: typeof state.cameraNote === "string" ? state.cameraNote : ""
    };
    var snap = _sharedCameraListeners.slice();
    for (var i = 0; i < snap.length; ++i) {
        try {
            snap[i](_sharedCameraState);
        } catch (_e) {
        }
    }
}

function resetSharedCameraState() {
    _sharedCameraState = null;
    _sharedCameraListeners = [];
}

// Keep the currently selected camera serial when still present; otherwise pick the first valid one.
function resolveSelectedCamera(cameras, currentSerial) {
    if (!Array.isArray(cameras) || cameras.length === 0) {
        return 0;
    }
    var cur = Number(currentSerial || 0);
    var firstValid = 0;
    for (var i = 0; i < cameras.length; ++i) {
        var cam = cameras[i];
        var serial = cam ? Number(cam.objectSerial || 0) : 0;
        if (serial <= 0 || !Number.isFinite(serial)) {
            continue;
        }
        if (firstValid === 0) {
            firstValid = serial;
        }
        if (cur > 0 && serial === cur) {
            return cur;
        }
    }
    return firstValid;
}

// Strict opt-in privacy invariant for loading PipeWireSourceItem.
function shouldLoadCameraPreview(pageVisible, previewWanted, cameraKilled, selectedSerial) {
    return Boolean(pageVisible)
        && Boolean(previewWanted)
        && !Boolean(cameraKilled)
        && Number.isFinite(Number(selectedSerial))
        && Number(selectedSerial) > 0;
}

// Reset cameraPreviewWanted whenever the popover closes or the camera kill switch activates.
function nextPreviewWanted(currentWanted, pageVisible, cameraKilled) {
    if (!pageVisible || cameraKilled) {
        return false;
    }
    return Boolean(currentWanted);
}
