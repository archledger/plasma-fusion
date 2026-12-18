// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/precall.js (not installed). Run: node tests/precall.test.js
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "precall.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });

const {
    HELPER,
    HELPER_DIRS,
    CAMERA_ICON,
    CAMERA_OFF_ICON,
    helperCommand,
    statusCommand,
    enableCommand,
    disableCommand,
    toggleCommand,
    parseHelperResult,
    isRealInputSource,
    allSourcesMuted,
    planGlobalMicMute,
    killSwitchState,
    nextKillSwitchTarget,
    normalizeMicLevel,
    resolveSelectedCamera,
    shouldLoadCameraPreview,
    nextPreviewWanted,
    getSharedCameraState,
    subscribeCameraState,
    unsubscribeCameraState,
    publishCameraState,
    resetSharedCameraState,
} = globalThis;

// 1. Helper metadata and 5-path HELPER_DIRS lookup order (matching tools/device/fusion-config.sh).
assert.strictEqual(HELPER, "plasma-fusion-camera-kill");
assert.deepStrictEqual(HELPER_DIRS, [
    "$HOME/.local/libexec/plasma-fusion",
    "/usr/local/libexec/plasma-fusion",
    "/usr/libexec/plasma-fusion",
    "/usr/lib/plasma-fusion",
    "/run/current-system/sw/libexec/plasma-fusion",
]);

const statusCmd = statusCommand();
assert.ok(statusCmd.startsWith("sh -c 'for d in "), "uses sh -c loop over HELPER_DIRS");
let lastIdx = -1;
for (const dir of HELPER_DIRS) {
    const idx = statusCmd.indexOf(dir);
    assert.ok(idx > lastIdx, "HELPER_DIRS entry in order: " + dir);
    lastIdx = idx;
}
assert.ok(statusCmd.includes("plasma-fusion-camera-kill\" status"), "runs status subcommand");
assert.ok(statusCmd.includes("missing_helper"), "reports missing_helper JSON when absent");

// 2. Allowlisted commands and CWE-78 rejection of untrusted subcommands.
assert.ok(enableCommand().includes("plasma-fusion-camera-kill\" enable"));
assert.ok(disableCommand().includes("plasma-fusion-camera-kill\" disable"));
assert.ok(toggleCommand().includes("plasma-fusion-camera-kill\" toggle"));
assert.ok(enableCommand({ noRestart: true }).includes("enable --no-restart"));
assert.ok(enableCommand({ dryRun: true }).includes("enable --dry-run"));
assert.ok(disableCommand({ noRestart: true, dryRun: true }).includes("disable --no-restart --dry-run"));
assert.ok(!statusCommand({ noRestart: true }).includes("--no-restart"), "status ignores --no-restart");

for (const bad of ["", null, undefined, "enable; id", "status$(whoami)", "enable`id`", "delete", "status --evil"]) {
    assert.strictEqual(helperCommand(bad), "", "rejected untrusted action: " + String(bad));
}

// 3. Helper JSON result parsing (including structured non-zero error codes).
{
    const ok = parseHelperResult(
        0,
        '{"status":"ok","cameraKilled":true,"configPath":"/tmp/c.conf","activeCameraLinks":0,"disconnectedLinks":2,"restarted":true,"changed":true,"note":"restarted"}\n'
    );
    assert.strictEqual(ok.ok, true);
    assert.strictEqual(ok.cameraKilled, true);
    assert.strictEqual(ok.activeCameraLinks, 0);
    assert.strictEqual(ok.disconnectedLinks, 2);
    assert.strictEqual(ok.restarted, true);
    assert.strictEqual(ok.changed, true);
    assert.strictEqual(ok.note, "restarted");
    assert.strictEqual(ok.code, "");

    const symlinkErr = parseHelperResult(
        1,
        '{"status":"error","code":"symlink_refused","message":"Refusing symlink","configPath":"/tmp/c.conf"}\n'
    );
    assert.strictEqual(symlinkErr.ok, false);
    assert.strictEqual(symlinkErr.code, "symlink_refused");
    assert.strictEqual(symlinkErr.message, "Refusing symlink");

    const missing = parseHelperResult(0, '{"status":"error","code":"missing_helper"}\n');
    assert.strictEqual(missing.ok, false);
    assert.strictEqual(missing.code, "missing_helper");

    const corrupt = parseHelperResult(0, "not-json");
    assert.strictEqual(corrupt.ok, false);
    assert.strictEqual(corrupt.code, "failed");

    const nonZeroEmpty = parseHelperResult(127, "");
    assert.strictEqual(nonZeroEmpty.ok, false);
    assert.strictEqual(nonZeroEmpty.code, "failed");
}

// 4. Input source filtering and selective unmute restoration.
assert.strictEqual(isRealInputSource(null), false);
assert.strictEqual(isRealInputSource({ name: "" }), false);
assert.strictEqual(isRealInputSource({ name: "auto_null.monitor" }), false);
assert.strictEqual(isRealInputSource({ name: "alsa_output.pci.analog-stereo.monitor" }), false);
assert.strictEqual(isRealInputSource({ name: "alsa_input.pci.analog-stereo" }), true);

assert.strictEqual(allSourcesMuted([]), false);
assert.strictEqual(allSourcesMuted([{ name: "auto_null.monitor", muted: true }]), false);
assert.strictEqual(allSourcesMuted([{ name: "mic1", muted: true }, { name: "mic2", muted: false }]), false);
assert.strictEqual(allSourcesMuted([{ name: "mic1", muted: true }, { name: "mic2", muted: true }]), true);

{
    const initialSources = [
        { name: "mic_builtin", muted: false },
        { name: "mic_headset", muted: true },
        { name: "alsa_output.hdmi.monitor", muted: false },
    ];
    // Mute all: remembers only mic_builtin (not mic_headset which was already muted, not monitor).
    const mutePlan = planGlobalMicMute(initialSources, true, [], "mic_builtin");
    assert.deepStrictEqual(mutePlan.remembered, ["mic_builtin"]);
    assert.deepStrictEqual(mutePlan.updates, [
        { name: "mic_builtin", muted: true },
        { name: "mic_headset", muted: true },
    ]);

    // Redundant mute when all already muted must preserve remembered list!
    const allMutedNow = [
        { name: "mic_builtin", muted: true },
        { name: "mic_headset", muted: true },
    ];
    const redundantMute = planGlobalMicMute(allMutedNow, true, mutePlan.remembered, "mic_builtin");
    assert.deepStrictEqual(redundantMute.remembered, ["mic_builtin"]);

    // Unmute restores ONLY mic_builtin, keeping mic_headset muted.
    const unmutePlan = planGlobalMicMute(allMutedNow, false, mutePlan.remembered, "mic_builtin");
    assert.deepStrictEqual(unmutePlan.remembered, []);
    assert.deepStrictEqual(unmutePlan.updates, [{ name: "mic_builtin", muted: false }]);

    // Unmute when remembered mic was unplugged falls back to preferred source.
    const differentMic = [
        { name: "mic_usb", muted: true },
        { name: "mic_webcam", muted: true },
    ];
    const fallbackPreferred = planGlobalMicMute(differentMic, false, ["mic_unplugged"], "mic_usb");
    assert.deepStrictEqual(fallbackPreferred.updates, [{ name: "mic_usb", muted: false }]);

    // Unmute with empty remembered and no preferred unmutes all real sources.
    const fallbackAll = planGlobalMicMute(differentMic, false, [], "");
    assert.deepStrictEqual(fallbackAll.updates, [
        { name: "mic_usb", muted: false },
        { name: "mic_webcam", muted: false },
    ]);
}

// 5. Combined Kill Switch state machine.
assert.deepStrictEqual(killSwitchState(true, true), { mode: "all", active: true, partial: false });
assert.deepStrictEqual(killSwitchState(true, false), { mode: "mic_only", active: false, partial: true });
assert.deepStrictEqual(killSwitchState(false, true), { mode: "camera_only", active: false, partial: true });
assert.deepStrictEqual(killSwitchState(false, false), { mode: "off", active: false, partial: false });

assert.strictEqual(nextKillSwitchTarget(false, false), true, "off -> engage both");
assert.strictEqual(nextKillSwitchTarget(true, false), true, "mic only -> engage both");
assert.strictEqual(nextKillSwitchTarget(false, true), true, "camera only -> engage both");
assert.strictEqual(nextKillSwitchTarget(true, true), false, "both blocked -> release both");

// Absent microphone (Plasma 6.7 with no real input source): cameraKilled alone tracks active & toggles cleanly.
assert.deepStrictEqual(killSwitchState(false, false, false), { mode: "off", active: false, partial: false });
assert.deepStrictEqual(killSwitchState(false, true, false), { mode: "all", active: true, partial: false });
assert.strictEqual(nextKillSwitchTarget(false, false, false), true, "no mic + camera off -> engage camera block");
assert.strictEqual(nextKillSwitchTarget(false, true, false), false, "no mic + camera blocked -> release camera block");

// 6. Live mic level clamping.
assert.strictEqual(normalizeMicLevel(0.65, false), 0.65);
assert.strictEqual(normalizeMicLevel(0.65, true), 0);
assert.strictEqual(normalizeMicLevel(1.8, false), 1);
assert.strictEqual(normalizeMicLevel(-0.2, false), 0);
assert.strictEqual(normalizeMicLevel(NaN, false), 0);
assert.strictEqual(normalizeMicLevel(Infinity, false), 0);

// 7. Camera selection and strict opt-in preview invariants.
const cams = [
    { name: "Integrated Camera", objectSerial: 101, running: false },
    { name: "Logitech BRIO", objectSerial: 202, running: true },
];
assert.strictEqual(resolveSelectedCamera(cams, 0), 101);
assert.strictEqual(resolveSelectedCamera(cams, 202), 202);
assert.strictEqual(resolveSelectedCamera(cams, 999), 101);
assert.strictEqual(resolveSelectedCamera([], 101), 0);

assert.strictEqual(shouldLoadCameraPreview(true, true, false, 101), true);
assert.strictEqual(shouldLoadCameraPreview(false, true, false, 101), false, "closed popover never loads preview");
assert.strictEqual(shouldLoadCameraPreview(true, false, false, 101), false, "opt-in false never loads preview");
assert.strictEqual(shouldLoadCameraPreview(true, true, true, 101), false, "camera kill switch blocks preview");
assert.strictEqual(shouldLoadCameraPreview(true, true, false, 0), false, "invalid serial never loads preview");

assert.strictEqual(nextPreviewWanted(true, true, false), true);
assert.strictEqual(nextPreviewWanted(true, false, false), false, "closing resets preview wanted");
assert.strictEqual(nextPreviewWanted(true, true, true), false, "killing camera resets preview wanted");
assert.strictEqual(nextPreviewWanted(false, true, false), false);

// 8. Board camera icon paths present.
assert.ok(typeof CAMERA_ICON === "string" && CAMERA_ICON.length > 0);
assert.ok(typeof CAMERA_OFF_ICON === "string" && CAMERA_OFF_ICON.includes(CAMERA_ICON));

// 9. Shared multi-bar camera state pub/sub.
{
    resetSharedCameraState();
    assert.strictEqual(getSharedCameraState(), null);
    const seen = [];
    const cb = (st) => seen.push(st);
    subscribeCameraState(cb);
    publishCameraState({ loaded: true, helperAvailable: true, cameraKilled: true, activeCameraLinks: 2, cameraNote: "ok" });
    assert.strictEqual(seen.length, 1);
    assert.strictEqual(seen[0].cameraKilled, true);
    assert.strictEqual(seen[0].activeCameraLinks, 2);
    assert.strictEqual(getSharedCameraState().loaded, true);
    unsubscribeCameraState(cb);
    publishCameraState({ loaded: true, helperAvailable: true, cameraKilled: false, activeCameraLinks: 0, cameraNote: "" });
    assert.strictEqual(seen.length, 1, "unsubscribed listener is not called again");
    assert.strictEqual(getSharedCameraState().cameraKilled, false);
    resetSharedCameraState();
}

console.log("precall.test.js: all checks passed");
