// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/chips.js (not installed). Run: node tests/chips.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "chips.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });
const { capsule, argument, portalKind, remoteLogins, remoteLoginDetail, isValidSessionId, cameraApps, cameraReaders, v4l2Readers,
        mergeCameraReaders, matchCameraWindow, PA_INVALID_INDEX, isRealMicStream, mergePhoneBatteries, screenTopInset, timeLeft, tint,
        GLYPHS, PRIVACY_ORDER, newReads, readStarted, readForgotten, readCurrent, layoutKey, island, islandRows, iconGuess,
        ISLAND_COLOURS, fullScreenOf, notice, noticeGlyph, NOTICE_COLOURS, NOTICE_GLYPHS } = globalThis;

let checks = 0;
function check(fn) {
    fn();
    checks += 1;
}

// The capsule: one kind takes its tint, several share a neutral capsule, in the board's order.
check(() => assert.deepStrictEqual(capsule({}), { kinds: [], tintKind: "" }, "nothing in use: no capsule"));
check(() => assert.deepStrictEqual(capsule({ microphone: true }), { kinds: ["microphone"], tintKind: "microphone" }, "one kind: its tint"));
check(() => assert.deepStrictEqual(capsule({ microphone: true, camera: true }), { kinds: ["camera", "microphone"], tintKind: "" },
    "camera and microphone: camera first, neutral (the board's order)"));
check(() => assert.deepStrictEqual(capsule({ ssh: true, remote: true, screen: true }).kinds, ["remote", "screen", "ssh"],
    "the most serious first"));
check(() => assert.deepStrictEqual(capsule({ microphone: false, ssh: true }).kinds, ["ssh"], "a false kind is not in use"));
for (const kind of PRIVACY_ORDER) {
    check(() => assert.ok(GLYPHS[kind] && /^M/.test(GLYPHS[kind]), "a glyph for " + kind));
    check(() => assert.ok(tint(kind, true) && tint(kind, false), "a dark and a light tint for " + kind));
}
check(() => assert.deepStrictEqual(tint("microphone", true), { r: 242 / 255, g: 166 / 255, b: 90 / 255, a: 0.2 }, "the Colors board's badge"));
check(() => assert.strictEqual(tint("nothing", true), null, "no tint for an unknown kind"));

// %1 from a translated message, with the pattern from the sender's own catalogue.
const M = "\u0001";
check(() => assert.strictEqual(argument("Sharing contents to Firefox", "Sharing contents to " + M, M), "Firefox", "the app's name"));
check(() => assert.strictEqual(argument("Inhalte werden für Zoom freigegeben", "Inhalte werden für " + M + " freigegeben", M), "Zoom",
    "a pattern with text after the argument"));
check(() => assert.strictEqual(argument("Time recorded: 0:42\nClick to finish recording",
    "Time recorded: " + M + "\nClick to finish recording", M), "0:42", "Spectacle's time, over two lines"));
check(() => assert.strictEqual(argument("Time recorded: 1:02:03\nClick to stop rendering early (this will lose data)",
    "Time recorded: " + M + "\nClick to finish recording", M), "", "rendering: not the recording message"));
check(() => assert.strictEqual(argument("Sharing contents to Firefox", "Sharing contents to %1", M), "", "a pattern without the marker"));
check(() => assert.strictEqual(argument("", "Sharing contents to " + M, M), "", "no text"));
check(() => assert.strictEqual(argument("Sharing", "Sharing contents to " + M, M), "", "shorter than the pattern"));

check(() => assert.strictEqual(portalKind("media-record"), "screen", "screen casting"));
check(() => assert.strictEqual(portalKind("krfb"), "remote", "remote control"));
check(() => assert.strictEqual(portalKind("dialog-information"), "", "another portal item"));

// systemd-logind: remote sessions that are not closing, oldest first.
const sessions = [
    { id: "2", uid: 1000, user: "test", remote: false, remoteHost: "", service: "sddm", state: "active", tty: "tty2", type: "wayland", leader: 900, since: 1000 },
    { id: "41", uid: 1001, user: "alice", remote: true, remoteHost: "192.0.2.54", service: "sshd", state: "active", tty: "pts/2", type: "tty", leader: 4123, since: 2000000 },
    { id: "40", uid: 1000, user: "test", remote: true, remoteHost: "100.64.0.1", service: "tailscaled", state: "online", tty: "", type: "tty", leader: 3100, since: 1000000 },
    { id: "42", uid: 1000, user: "test", remote: true, remoteHost: "192.0.2.9", service: "sshd", state: "closing", tty: "pts/5", type: "tty", leader: 4200, since: 3000000 },
    { id: "43", uid: 1002, user: "guest", remote: true, remoteHost: "192.0.2.7", service: "xrdp-sesman", state: "active", tty: "", type: "x11", leader: 4300, since: 4000000 }
];
const logins = remoteLogins(sessions);
check(() => assert.deepStrictEqual(logins.map((l) => l.id), ["40", "41", "43"], "remote, not closing, oldest first"));
check(() => assert.deepStrictEqual(logins[1], {
    id: "41", user: "alice", host: "192.0.2.54", service: "sshd", tty: "pts/2", type: "tty", leader: 4123, uid: 1001, ssh: true, since: 2000, canDisconnect: true
}, "user, host, details, ssh, disconnectable and the start in milliseconds"));
check(() => assert.strictEqual(remoteLoginDetail(logins[1]), "sshd · pts/2 · PID 4123", "rich SSH detail with service, tty and PID"));
check(() => assert.strictEqual(remoteLoginDetail(logins[0]), "tailscaled · tty · PID 3100", "fallback to session type when tty is empty"));
check(() => assert.strictEqual(remoteLoginDetail({ service: "sshd", tty: "", type: "unspecified", leader: 0 }), "sshd", "omits unspecified type and zero PID"));
check(() => assert.strictEqual(logins[0].ssh, true, "Tailscale SSH is SSH"));
check(() => assert.strictEqual(logins[2].ssh, false, "another remote login is not SSH"));
check(() => assert.deepStrictEqual(remoteLogins([]), [], "no sessions"));
check(() => assert.deepStrictEqual(remoteLogins(["opening", "", "closing", "unknown"].map(
    state => ({ ...sessions[1], state }))), [], "only confirmed active or online sessions count"));
// Session ID validation before passing to loginctl terminate-session -- <id>.
check(() => assert.deepStrictEqual(
    ["41", "c2", "session_1-a", "", "41;rm -rf /", "../41", "41\n42", "41 42", null, 41].map(isValidSessionId),
    [true, true, true, false, false, false, false, false, false, false],
    "strict session ID validation accepts only [A-Za-z0-9_-]+"
));

// pw-dump: the apps whose video streams are linked from a camera.
const dump = [
    { id: 30, type: "PipeWire:Interface:Node", info: { props: { "media.class": "Video/Source", "media.role": "Camera", "node.nick": "Integrated Camera" } } },
    { id: 31, type: "PipeWire:Interface:Node", info: { props: { "media.class": "Video/Source", "device.api": "v4l2" } } },
    { id: 32, type: "PipeWire:Interface:Node", info: { props: { "media.class": "Video/Source", "node.name": "xdg-desktop-portal-kde" } } },
    { id: 50, type: "PipeWire:Interface:Node", info: { props: { "media.class": "Stream/Input/Video", "application.name": "Zoom" } } },
    { id: 51, type: "PipeWire:Interface:Node", info: { props: { "media.class": "Stream/Input/Video", "application.name": "Firefox" } } },
    { id: 52, type: "PipeWire:Interface:Node", info: { props: { "media.class": "Stream/Input/Video", "application.name": "OBS" } } },
    { id: 53, type: "PipeWire:Interface:Node", info: { props: { "media.class": "Stream/Input/Audio", "application.name": "Audacity" } } },
    { id: 60, type: "PipeWire:Interface:Link", info: { "output-node-id": 30, "input-node-id": 50 } },
    { id: 61, type: "PipeWire:Interface:Link", info: { "output-node-id": 31, "input-node-id": 51 } },
    { id: 62, type: "PipeWire:Interface:Link", info: { "output-node-id": 30, "input-node-id": 50 } },
    { id: 63, type: "PipeWire:Interface:Link", info: { "output-node-id": 32, "input-node-id": 52 } },
    { id: 64, type: "PipeWire:Interface:Link", info: { "output-node-id": 30, "input-node-id": 53 } },
    { id: 65, type: "PipeWire:Interface:Link", info: null }
];
check(() => assert.deepStrictEqual(cameraApps(dump), ["Zoom", "Firefox"],
    "camera readers once each; a screen-cast source and an audio stream are not the camera"));
check(() => assert.deepStrictEqual(cameraApps(null), [], "no dump"));
check(() => assert.deepStrictEqual(cameraApps([]), [], "an empty graph"));

// Keep awake: whole minutes left, rounded up.
check(() => assert.deepStrictEqual(timeLeft(24 * 60000, 0), { hours: 0, minutes: 24, total: 24 }, "24 min"));
check(() => assert.deepStrictEqual(timeLeft(30000, 0), { hours: 0, minutes: 1, total: 1 }, "30 s left: 1 min"));
check(() => assert.deepStrictEqual(timeLeft(65 * 60000, 0), { hours: 1, minutes: 5, total: 65 }, "1 h 5 min"));
check(() => assert.deepStrictEqual(timeLeft(0, 5000), { hours: 0, minutes: 0, total: 0 }, "ended: nothing left"));

// Status item reads: a reply after the item unregistered is dropped.
const reads = newReads();
const first = readStarted(reads, "a/StatusNotifierItem");
check(() => assert.ok(readCurrent(reads, "a/StatusNotifierItem", first), "a reply to a read of a registered item is taken"));
const again = readStarted(reads, "a/StatusNotifierItem");
check(() => assert.ok(readCurrent(reads, "a/StatusNotifierItem", first) && readCurrent(reads, "a/StatusNotifierItem", again),
    "two reads of the item: both replies are taken (a slow reply is not lost to a newer read)"));
readForgotten(reads, "a/StatusNotifierItem");
check(() => assert.ok(!readCurrent(reads, "a/StatusNotifierItem", first), "the item unregistered while it was read: its reply is dropped"));
const reborn = readStarted(reads, "a/StatusNotifierItem");
check(() => assert.ok(!readCurrent(reads, "a/StatusNotifierItem", first) && readCurrent(reads, "a/StatusNotifierItem", reborn),
    "the name registers again: the old read's reply is still dropped, the new one taken"));

// The chips' places change with the set of chips, not with the running time.
check(() => assert.strictEqual(layoutKey(["ssh"], { time: "0:41" }, false), layoutKey(["ssh"], { time: "0:42" }, false),
    "the recording's time does not change the layout"));
check(() => assert.notStrictEqual(layoutKey(["ssh"], null, false), layoutKey(["ssh"], { time: "0:01" }, false),
    "a recording that starts does"));
check(() => assert.notStrictEqual(layoutKey(["ssh"], null, false), layoutKey(["microphone", "ssh"], null, false), "a new kind does"));

// The island (board Island.dc.html): privacy first, then a recording, Keep awake and the music; the
// first two show; in a full-screen window only the privacy kinds, as dots.
check(() => assert.deepStrictEqual(island({ quiet: true, keepAwake: true, music: true }).items,
    ["quiet", "keepawake"], "a quiet session and Keep awake have separate controls"));
check(() => assert.deepStrictEqual(island({ quiet: true, privacy: ["camera"], recording: true }).items,
    ["privacy", "recording"], "quiet sessions never hide privacy or recording"));
check(() => assert.deepStrictEqual(island({ quiet: true, fullScreen: true, privacy: ["camera"] }),
    { mode: "dots", items: [], dots: ["camera"] }, "no countdown over a full-screen app"));
check(() => assert.notStrictEqual(layoutKey([], null, false, false, true), layoutKey([], null, false, false, false)));
check(() => assert.deepStrictEqual(island({ privacy: [], recording: false, keepAwake: false, music: false }), { mode: "none", items: [], dots: [] },
    "nothing going on: no island"));
check(() => assert.deepStrictEqual(island({ privacy: ["camera", "microphone"] }), { mode: "compact", items: ["privacy"], dots: ["camera", "microphone"] },
    "a call: the privacy kinds"));
check(() => assert.deepStrictEqual(island({ privacy: ["camera", "microphone"], music: true }).items, ["privacy", "music"],
    "a call and music: the music in the bubble"));
check(() => assert.deepStrictEqual(island({ privacy: ["microphone"], recording: true, keepAwake: true, music: true }).items, ["privacy", "recording"],
    "four things: the privacy kinds and the recording; the rest waits in the bar"));
check(() => assert.deepStrictEqual(island({ privacy: [], recording: false, keepAwake: true, music: true }).items, ["keepawake", "music"],
    "no privacy kind: Keep awake first, then the music"));
check(() => assert.deepStrictEqual(island({ privacy: [], music: true }).items, ["music"], "music alone"));
check(() => assert.deepStrictEqual(island({ privacy: [], music: false, musicOpened: true, musicPlayer: true }).items, ["music"],
    "paused in its opened view: the music stays (Play is there)"));
check(() => assert.deepStrictEqual(island({ privacy: [], music: false, musicOpened: true, musicPlayer: false }).mode, "none",
    "  its player quit: gone"));
check(() => assert.deepStrictEqual(island({ privacy: [], music: false, musicOpened: false }).mode, "none", "paused, closed: gone"));
check(() => assert.deepStrictEqual(island({ privacy: ["camera", "microphone"], recording: true, music: true, fullScreen: true }),
    { mode: "dots", items: [], dots: ["camera", "microphone"] }, "full screen: only the privacy dots"));
check(() => assert.deepStrictEqual(island({ privacy: [], recording: true, music: true, fullScreen: true }).mode, "none",
    "full screen without a privacy kind: no island"));
check(() => assert.deepStrictEqual(Object.keys(ISLAND_COLOURS).sort(), ["camera", "microphone", "recording", "remote", "screen", "ssh"],
    "a colour for every kind"));
check(() => assert.strictEqual(ISLAND_COLOURS.camera, "#7fd99c", "the dark scheme's ForegroundPositive"));

// The opened island's rows: one per app, its kinds in order, the action of the most serious one.
{
    const mics = [{ name: "Firefox", muted: false }, { name: "Zoom", muted: true }];
    const portal = [{ key: "s1", kind: "screen", app: "OBS Studio" }, { key: "r1", kind: "remote", app: "Krfb" }, { key: "s2", kind: "screen", app: "firefox" }];
    const rows = islandRows(mics, ["Firefox"], true, [], portal, [{ id: "7", user: "ana", host: "10.0.0.2" }]);
    check(() => assert.deepStrictEqual(rows.map((r) => r.app), ["Krfb", "Firefox", "OBS Studio", "Zoom", "ana@10.0.0.2"],
        "remote control first, then the screen, the camera and microphone, SSH last"));
    const ff = rows.find((r) => r.app === "Firefox");
    check(() => assert.deepStrictEqual([ff.kinds, ff.action, ff.session, ff.microphones], [["screen", "camera", "microphone"], "stop", "s2", [0]],
        "Firefox: one row (its name in any case), Stop sharing before Mute"));
    check(() => assert.deepStrictEqual([rows[0].action, rows[0].session], ["end", "r1"], "remote control: End"));
    const zoom = rows.find((r) => r.app === "Zoom");
    check(() => assert.deepStrictEqual([zoom.kinds, zoom.action, zoom.microphones], [["microphone"], "unmute", [1]], "a muted app: Unmute"));
    check(() => assert.deepStrictEqual([rows[4].kinds, rows[4].action, rows[4].login], [["ssh"], "disconnect", "7"],
        "a login with valid session ID offers Disconnect"));
}
// An app with two streams, one muted and one recording: Mute, for both (the unmuted one is the one
// that matters), whichever comes first; both muted: Unmute.
check(() => assert.deepStrictEqual(["mute", "mute", "unmute"].map((_, n) => {
    const streams = [[{ name: "Zoom", muted: true }, { name: "Zoom", muted: false }], [{ name: "Zoom", muted: false }, { name: "Zoom", muted: true }],
                     [{ name: "Zoom", muted: true }, { name: "zoom", muted: true }]][n];
    const r = islandRows(streams, [], false, [], [], [])[0];
    return r.action + " " + r.microphones.join(",");
}), ["mute 0,1", "mute 0,1", "unmute 0,1"], "an app's streams together: Mute while any records"));
check(() => assert.deepStrictEqual(islandRows([], [], true, ["Integrated Camera"], [], []).map((r) => [r.app, r.kinds]), [["Integrated Camera", ["camera"]]],
    "a camera whose app is not known: the camera's name"));
check(() => assert.deepStrictEqual(islandRows([], [], false, ["Integrated Camera"], [], []), [], "a camera not in use: no row"));
check(() => assert.deepStrictEqual([iconGuess("Firefox"), iconGuess(" Google  Chrome "), iconGuess("")], ["firefox", "google-chrome", ""],
    "an icon name from an app's name"));

// A screen taken by a full-screen window: its last activated window not minimized is full screen
// (focus on another screen's window does not change that).
check(() => assert.deepStrictEqual([
    fullScreenOf([{ fullScreen: true, minimized: false }, { fullScreen: false, minimized: false }]),
    fullScreenOf([{ fullScreen: false, minimized: false }, { fullScreen: true, minimized: false }]),
    fullScreenOf([{ fullScreen: true, minimized: true }, { fullScreen: false, minimized: false }]),
    fullScreenOf([{ fullScreen: false, minimized: true }, { fullScreen: true, minimized: false }]),
    fullScreenOf([])], [true, false, false, true, false], "the last activated window on the screen decides; minimized ones do not count"));

// Plasma's notices (plasmashell 6.7.5 osd.cpp): its icon names to the board's glyphs; any other
// icon is shown as it is.
check(() => assert.deepStrictEqual(["audio-volume-low", "audio-volume-medium", "audio-volume-high", "audio-volume-high-warning",
    "audio-volume-high-danger", "audio-volume-muted"].map(noticeGlyph), ["speaker", "speaker", "speaker", "speaker", "speaker", "speakerOff"],
    "the volume's icons: the speaker, crossed out when muted"));
check(() => assert.deepStrictEqual(["microphone-sensitivity-low", "microphone-sensitivity-high", "microphone-sensitivity-muted"].map(noticeGlyph),
    ["microphone", "microphone", "microphoneOff"], "the microphone's"));
check(() => assert.deepStrictEqual(["video-display-brightness", "input-keyboard-brightness", "elisa", "", undefined].map(noticeGlyph),
    ["sun", "keyboardLight", "", "", ""], "the brightness and keyboard light; a player's own icon, and none, have no glyph"));
// The other notices (the board's "other notices"; KWin's Night Light, Do Not Disturb and the time
// zone send theirs through showText): each its glyph, crossed out when off.
check(() => assert.deepStrictEqual(["keyboard-layout", "input-touchpad-on", "input-touchpad-off", "battery-profile-powersave",
    "speedometer", "battery-profile-performance"].map(noticeGlyph), ["keyboard", "touchpad", "touchpadOff", "gauge", "gauge", "gauge"],
    "the keyboard layout, the touchpad (crossed out when off) and the gauge for the three power modes"));
check(() => assert.deepStrictEqual(["notifications", "notifications-disabled", "redshift-status-on", "redshift-status-day",
    "redshift-status-off"].map(noticeGlyph), ["bell", "bellOff", "moon", "moon", "moonOff"],
    "Do Not Disturb's bell and Night Light's moon (resumed by day too), crossed out when off"));
check(() => assert.deepStrictEqual(["input-keyboard-virtual-on", "input-keyboard-virtual-off", "system-suspend-inhibited",
    "system-suspend-uninhibited", "clock"].map(noticeGlyph), ["onScreenKeyboard", "onScreenKeyboardOff", "keepawake", "keepawakeOff", "clock"],
    "the on-screen keyboard, sleep blocked with Keep awake's cup, and the time zone's clock"));
// plasma-pa names the output device's notice with -symbolic, and -rtl right to left: the same glyph.
check(() => assert.deepStrictEqual(["audio-volume-muted-symbolic", "audio-volume-muted-symbolic-rtl", "audio-volume-muted-rtl",
    "audio-volume-high-symbolic-rtl", "microphone-sensitivity-muted-symbolic"].map(noticeGlyph),
    ["speakerOff", "speakerOff", "speakerOff", "speaker", "microphoneOff"], "a muted device is crossed out in each form of the name"));
check(() => assert.deepStrictEqual(["edit-clear-history", "irc-voice", "audio-headphones-symbolic", "network-wireless-on", "toString",
    "constructor", "clock-rtl-x"].map(noticeGlyph), ["", "", "", "", "", "", ""],
    "a notice the board has no glyph for, and a name an object has of its own, show Plasma's icon"));
// Every glyph a notice can take is drawn as the Island board draws it: the board shows one state of
// each ("crossed out when off"), so the other is that glyph with its crossing line or without it.
check(() => {
    const board = fs.readFileSync(path.join(__dirname, "..", "..", "..", "..", "design", "boards", "Island.dc.html"), "utf8");
    const drawn = d => board.includes('d="' + d + '"');
    const crossing = rest => /^M(\d+) \1l(\d+) \2$/.test(rest);
    const paired = d => Object.values(GLYPHS).some(other => drawn(other)
        && ((d.startsWith(other) && crossing(d.slice(other.length))) || (other.startsWith(d) && crossing(other.slice(d.length)))));
    const names = new Set(Object.values(NOTICE_GLYPHS).concat(["speaker", "microphone"]));
    assert.ok(names.size >= 17, "the notices' glyphs: " + [...names]);
    names.forEach(g => {
        assert.ok(typeof GLYPHS[g] === "string" && /^M/.test(GLYPHS[g]), "the glyph " + g + " is drawn");
        assert.ok(drawn(GLYPHS[g]) || paired(GLYPHS[g]), "the glyph " + g + " is the board's");
    });
    assert.ok(!paired("M4 5h16v14H4z") && crossing("M3 3l18 18") && !crossing("M3 3l18 17"), "only a crossing line pairs them");
});
// A level: the bar's fill and the number; to the maximum Plasma gives (150 % for the volume
// beyond 100), the tick at 100 %; white to 100, warning to 125, danger past it.
check(() => assert.deepStrictEqual(notice("audio-volume-high", 60, 100, ""),
    { glyph: "speaker", icon: "audio-volume-high", level: true, value: "60", fill: 0.6, tick: -1, tone: "plain", text: "" },
    "60 %: the speaker, the bar 60 % full, no tick"));
check(() => {
    const n = notice("audio-volume-high-warning", 115, 150, "");
    assert.deepStrictEqual([n.value, n.fill, n.tick, n.tone], ["115", 115 / 150, 100 / 150, "warning"], "115 of 150: the tick at 100, warning");
});
check(() => assert.deepStrictEqual([100, 101, 125, 126, 150].map(p => notice("audio-volume-high", p, 150, "").tone),
    ["plain", "warning", "warning", "danger", "danger"], "Plasma's steps: warning past 100, danger past 125"));
check(() => assert.deepStrictEqual([notice("x", 140, 100, "").fill, notice("x", -5, 100, "").fill, notice("x", 0, 0, "").fill],
    [1, 0, 0], "the bar is never more than full, nor less than empty, and a maximum of 0 does not break it"));
check(() => assert.deepStrictEqual(Object.values(NOTICE_COLOURS), ["#ffffff", "#f5c08c", "#ff8a8f"],
    "the board's white, warning and danger"));
// A text: Plasma's words, its lines in one.
check(() => assert.deepStrictEqual(notice("audio-volume-muted", null, null, "Audio Muted"),
    { glyph: "speakerOff", icon: "audio-volume-muted", level: false, value: "", fill: 0, tick: -1, tone: "plain", text: "Audio Muted" },
    "Audio Muted: the crossed-out speaker and its text"));
check(() => assert.deepStrictEqual([notice("video-display-brightness", 75, 100, "DELL U2723").text, notice("elisa", 40, 100, "Elisa").text],
    ["DELL U2723", "Elisa"], "a level keeps Plasma's label (one screen of several, a player)"));
check(() => assert.strictEqual(notice("video-display-brightness", null, null, "Built-in: 80%\nDELL U2723: 60%\n").text,
    "Built-in: 80% · DELL U2723: 60%", "several screens' brightness: one line"));
// The notice takes the island while it shows, over whatever is there, also in full screen.
check(() => {
    const n = notice("audio-volume-high", 40, 100, "");
    assert.deepStrictEqual(island({ privacy: ["camera"], music: true, notice: n }),
        { mode: "compact", items: ["notice"], dots: ["camera"], notice: n }, "during a call: the notice, then the call again");
    assert.deepStrictEqual(island({ privacy: [], fullScreen: true, notice: n }).items, ["notice"], "over a full-screen window");
    assert.strictEqual(island({ privacy: [], notice: n }).mode, "compact", "nothing else in use: the island shows for the notice");
    assert.strictEqual(island({ privacy: [], notice: null }).mode, "none", "and goes after it");
});

// ---- Live Chips 2.0: monitor-sink mic filter, V4L2 camera readers, window matching, phone battery, top bar inset

// Monitor-sink / visualizer microphone false-positive filter (isRealMicStream).
check(() => assert.strictEqual(isRealMicStream({ virtualStream: false, deviceIndex: 53, properties: { "media.role": "Communication" } }, [53, 55]), true,
    "real mic stream on a real SourceModel index passes"));
check(() => assert.strictEqual(isRealMicStream({ virtualStream: true, deviceIndex: 53, properties: {} }, [53]), false,
    "virtualStream (e.g. peak meter) is filtered out"));
check(() => assert.strictEqual(isRealMicStream({ virtualStream: false, deviceIndex: 52, properties: {} }, [53]), false,
    "deviceIndex absent from SourceModel (cava / OBS desktop audio / EasyEffects output monitor / pw-loopback) is filtered out"));
check(() => assert.strictEqual(isRealMicStream({ virtualStream: false, deviceIndex: 53, properties: {} }, []), false,
    "no real sources in SourceModel: filtered out"));
check(() => assert.strictEqual(isRealMicStream({ virtualStream: false, deviceIndex: -1, properties: {} }, [53]), false,
    "invalid deviceIndex is filtered out"));
check(() => assert.strictEqual(isRealMicStream({ virtualStream: false, deviceIndex: 53, properties: { "stream.capture.sink": "true" } }, [53]), false,
    "defense-in-depth: stream.capture.sink=true is filtered out even if deviceIndex matched"));
check(() => assert.strictEqual(isRealMicStream({ virtualStream: false, deviceIndex: 53, properties: { "media.role": "DSP" } }, [53]), false,
    "defense-in-depth: media.role=DSP is filtered out"));
check(() => assert.strictEqual(isRealMicStream({ virtualStream: false, deviceIndex: 53, properties: { "media.role": "Test" } }, [53]), false,
    "defense-in-depth: media.role=Test is filtered out"));
check(() => assert.strictEqual(isRealMicStream({ virtualStream: false, deviceIndex: 53, properties: { "node.name": "alsa_output.pci.monitor" } }, [53]), false,
    "defense-in-depth: node.name ending in .monitor is filtered out"));
check(() => assert.strictEqual(isRealMicStream({ virtualStream: false, deviceIndex: 53, properties: { "target.object": "sink.monitor" } }, [53]), false,
    "defense-in-depth: target.object ending in .monitor is filtered out"));
// PipeWire unbound streams (PA_INVALID_INDEX = 4294967295) targeting real vs monitor sources.
check(() => assert.strictEqual(PA_INVALID_INDEX, 4294967295, "PA_INVALID_INDEX matches UINT32_MAX"));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "fakemic" } }, [36], ["fakemic"], []),
    true,
    "PA_INVALID_INDEX with target.object matching a real source passes"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "node.target": "FakeMic" } }, [36], ["fakemic"], []),
    true,
    "PA_INVALID_INDEX with node.target matching a real source (case-insensitive) passes"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.node": "fakemic" } },
        new Set([36]), new Set(["fakemic"]), new Set()),
    true,
    "PA_INVALID_INDEX with target.node and Set collections passes"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "36" } },
        [36], ["fakemic"], [], { realNodeIds: [158] }),
    true,
    "PA_INVALID_INDEX with numeric target.object matching a real source index/serial passes"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "158" } },
        [36], ["fakemic"], [], { realNodeIds: [158] }),
    false,
    "PA_INVALID_INDEX with numeric target.object matching only a source object.id (not serial/index) is filtered out"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "node.target": "158" } },
        [36], ["fakemic"], [], { realNodeIds: [158] }),
    true,
    "PA_INVALID_INDEX with numeric node.target matching a real source object.id passes"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "node.target": "36" } },
        [36], ["fakemic"], [], { realNodeIds: [158] }),
    false,
    "PA_INVALID_INDEX with numeric node.target matching only a real source serial/index (not object.id) is filtered out"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.node": "36" } },
        [36], ["fakemic"], [], { realNodeIds: [36] }),
    false,
    "PA_INVALID_INDEX with numeric target.node (name-only property) is filtered out"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "node.target": "128" } },
        [36], ["fakemic"], ["fakesink.monitor"], { realNodeIds: [158], monitorNodeIds: [128] }),
    false,
    "PA_INVALID_INDEX with numeric node.target matching a monitor object.id is filtered out"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "39" } },
        [36], ["fakemic"], ["fakesink.monitor"], { realNodeIds: [158], monitorIndices: [39] }),
    false,
    "PA_INVALID_INDEX with numeric target.object matching a monitor serial/index is filtered out"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "@DEFAULT_SOURCE@" } },
        [36], ["fakemic"], ["fakesink.monitor"], { defaultSource: "fakemic" }),
    true,
    "PA_INVALID_INDEX targeting @DEFAULT_SOURCE@ passes when default source resolves to a real microphone"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "@DEFAULT_AUDIO_SOURCE@" } },
        [36], ["fakemic"], ["fakesink.monitor"], { defaultSource: "fakemic" }),
    true,
    "PA_INVALID_INDEX targeting @DEFAULT_AUDIO_SOURCE@ passes when default source resolves to a real microphone"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "@DEFAULT_SOURCE@" } },
        [36], ["fakemic"], ["fakesink.monitor"], { defaultSource: "fakesink.monitor" }),
    false,
    "PA_INVALID_INDEX targeting @DEFAULT_SOURCE@ is filtered out when default source is a .monitor sink monitor"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "@DEFAULT_SOURCE@" } },
        [36], ["fakemic"], ["loopback_mon"], { defaultSource: "loopback_mon" }),
    false,
    "PA_INVALID_INDEX targeting @DEFAULT_SOURCE@ is filtered out when default source is a monitor source by name"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "@DEFAULT_SOURCE@" } },
        [36], ["fakemic"], []),
    false,
    "PA_INVALID_INDEX targeting @DEFAULT_SOURCE@ is filtered out when default source is unresolved"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "fakemic.monitor" } }, [36], ["fakemic"], []),
    false,
    "PA_INVALID_INDEX with .monitor target is filtered out"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "@DEFAULT_MONITOR@" } }, [36], ["fakemic"], []),
    false,
    "PA_INVALID_INDEX targeting @DEFAULT_MONITOR@ is filtered out"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "fakesink" } }, [36], ["fakemic"], []),
    false,
    "PA_INVALID_INDEX targeting a sink name absent from real sources is filtered out"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "loopback_mon" } },
        [36], ["fakemic"], ["loopback_mon"]),
    false,
    "PA_INVALID_INDEX matching a monitor source name is filtered out"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "fakemic", "stream.capture.sink": "true" } },
        [36], ["fakemic"], []),
    false,
    "PA_INVALID_INDEX with stream.capture.sink=true is filtered out even when target matches"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: {} }, [36], ["fakemic"], []),
    false,
    "PA_INVALID_INDEX without any target property is filtered out"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: PA_INVALID_INDEX, properties: { "target.object": "fakemic" } }, [], ["fakemic"], []),
    false,
    "PA_INVALID_INDEX with no real source indices is filtered out"
));
check(() => assert.strictEqual(
    isRealMicStream({ virtualStream: false, deviceIndex: 36, properties: { "target.object": "loopback_mon" } },
        [36], ["fakemic"], ["loopback_mon"]),
    false,
    "bound deviceIndex whose target matches a monitor source name is filtered out"
));

// Enriched PipeWire camera readers + V4L2 readers + mergeCameraReaders deduplication.
{
    const richDump = [
        { id: 30, type: "PipeWire:Interface:Node", info: { props: { "media.class": "Video/Source", "media.role": "Camera", "node.nick": "Integrated Camera" } } },
        { id: 50, type: "PipeWire:Interface:Node", info: { props: { "media.class": "Stream/Input/Video", "application.name": "Firefox",
            "application.process.id": "2048", "pipewire.access.portal.app_id": "org.mozilla.firefox" } } },
        { id: 60, type: "PipeWire:Interface:Link", info: { "output-node-id": 30, "input-node-id": 50 } }
    ];
    const pw = cameraReaders(richDump);
    check(() => assert.deepStrictEqual(pw, [{
        name: "Firefox", pid: 2048, appId: "org.mozilla.firefox", camera: "Integrated Camera", device: "", source: "pipewire"
    }], "cameraReaders extracts pid, appId, camera label and source from pw-dump"));

    const v4l2 = v4l2Readers([
        { pid: 2048, app: "firefox", appId: "org.mozilla.firefox", device: "/dev/video0", camera: "Integrated Camera" },
        { pid: 3333, app: "ffmpeg", appId: "", device: "/dev/video4", camera: "USB Camera" },
        { pid: 3333, app: "ffmpeg", appId: "", device: "/dev/video5", camera: "USB Camera" },
        { pid: 0, app: "bad", device: "/dev/null", camera: "" }
    ]);
    check(() => assert.strictEqual(v4l2.length, 3, "v4l2Readers filters invalid non-/dev/video* entries"));

    const merged = mergeCameraReaders(pw, v4l2);
    check(() => assert.deepStrictEqual(merged.map((r) => [r.name, r.pid, r.source, r.camera]), [
        ["Firefox", 2048, "pipewire", "Integrated Camera"],
        ["ffmpeg", 3333, "v4l2", "USB Camera"]
    ], "mergeCameraReaders deduplicates same-PID across PipeWire/V4L2 and multi-node V4L2 readers"));

    // Deduplication by name when PipeWire lacks PID.
    const mergedByName = mergeCameraReaders(
        [{ name: "OBS", pid: 0, appId: "", camera: "", device: "", source: "pipewire" }],
        [{ name: "obs", pid: 777, appId: "com.obsproject.Studio", camera: "USB Camera", device: "/dev/video4", source: "v4l2" }]
    );
    check(() => assert.deepStrictEqual(mergedByName, [{
        name: "OBS", pid: 777, appId: "com.obsproject.Studio", camera: "USB Camera", device: "/dev/video4", source: "pipewire"
    }], "mergeCameraReaders enriches PipeWire reader with V4L2 pid/appId/camera on name match"));
}

// Camera window matching (AppPid -> AppId -> AppName; never matches non-window items).
{
    const windows = [
        { row: 0, appId: "org.kde.konsole.desktop", appName: "Konsole", pid: 1000, closable: true, isWindow: true },
        { row: 1, appId: "org.mozilla.firefox.desktop", appName: "Firefox", pid: 2048, closable: true, isWindow: true },
        { row: 2, appId: "com.obsproject.Studio", appName: "OBS Studio", pid: 3000, closable: false, isWindow: true },
        { row: 3, appId: "org.kde.kamoso", appName: "Kamoso", pid: 4000, closable: true, isWindow: false }
    ];
    check(() => assert.strictEqual(matchCameraWindow({ name: "Other", pid: 2048, appId: "" }, windows).row, 1, "matches by exact AppPid first"));
    check(() => assert.strictEqual(matchCameraWindow({ name: "obs", pid: 9999, appId: "com.obsproject.Studio" }, windows).row, 2, "matches by normalized AppId"));
    check(() => assert.strictEqual(matchCameraWindow({ name: "Firefox", pid: 0, appId: "" }, windows).row, 1, "matches by case-insensitive AppName"));
    check(() => assert.strictEqual(matchCameraWindow({ name: "ffmpeg", pid: 8888, appId: "" }, windows), null, "CLI tool without a window returns null"));
    check(() => assert.strictEqual(matchCameraWindow({ name: "Kamoso", pid: 4000, appId: "org.kde.kamoso" }, windows), null, "non-window items are never matched"));
}

// Enriched islandRows with camera reader objects and SSH session detail/validation.
{
    const camReaders = [{ name: "Firefox", pid: 2048, appId: "org.mozilla.firefox", camera: "USB Camera", canFocus: true, canClose: true }];
    const rows = islandRows([], camReaders, true, [], [], [
        { id: "41", user: "alice", host: "10.0.0.2", service: "sshd", tty: "pts/2", type: "tty", leader: 4123 },
        { id: "bad;id", user: "mallory", host: "10.0.0.9", service: "sshd", tty: "", type: "", leader: 0 }
    ]);
    check(() => assert.strictEqual(rows[0].canFocus, true, "camera row preserves canFocus"));
    check(() => assert.strictEqual(rows[0].canClose, true, "camera row preserves canClose"));
    check(() => assert.strictEqual(rows[0].camera, "USB Camera", "camera row preserves camera label"));
    check(() => assert.strictEqual(rows[1].action, "disconnect", "valid SSH login gets disconnect action"));
    check(() => assert.strictEqual(rows[1].detail, "sshd · pts/2 · PID 4123", "SSH login carries rich detail"));
    check(() => assert.strictEqual(rows[2].action, "", "invalid SSH session id never gets disconnect action"));
}

// Paired-phone battery merging, deduplication, chip layoutKey and island slot.
{
    const merged = mergePhoneBatteries(
        [{ name: "Pixel 8", percent: 84, charging: true, source: "solid" }, { name: "Bad", percent: -1, charging: false, source: "solid" }],
        [{ name: " pixel 8 ", percent: 83, charging: false, source: "kdeconnect" }, { name: "Work Phone", percent: 42, charging: false, source: "kdeconnect" },
         { name: "Unknown", percent: -1, charging: false, source: "kdeconnect" }]
    );
    check(() => assert.deepStrictEqual(merged, [
        { name: "Pixel 8", percent: 84, charging: true, source: "solid" },
        { name: "Work Phone", percent: 42, charging: false, source: "kdeconnect" }
    ], "mergePhoneBatteries filters invalid charges and deduplicates by name preferring Solid"));
    const protoNames = mergePhoneBatteries(
        [{ name: "constructor", percent: 75, charging: false, source: "solid" }],
        [{ name: "__proto__", percent: 50, charging: true, source: "kdeconnect" },
         { name: "toString", percent: 60, charging: false, source: "kdeconnect" }]
    );
    check(() => assert.strictEqual(protoNames.length, 3, "mergePhoneBatteries handles Object.prototype key names cleanly"));
    check(() => assert.strictEqual(
        matchCameraWindow({ pid: 111, appId: "org.mozilla.firefox", name: "Firefox" },
                          [{ pid: 222, appId: "org.mozilla.firefox", name: "Firefox" }], true),
        null,
        "strictPid camera match refuses conflicting positive PIDs for destructive close"
    ));
    check(() => assert.strictEqual(
        matchCameraWindow({ pid: 111, appId: "org.mozilla.firefox", name: "Firefox" },
                          [{ pid: 222, appId: "org.mozilla.firefox", name: "Firefox" }], false).pid,
        222,
        "non-strict camera match allows appId fallback for focus"
    ));
    check(() => assert.strictEqual(
        matchCameraWindow({ pid: 111, appId: "org.mozilla.firefox", name: "Firefox" },
                          [{ pid: 0, appId: "org.mozilla.firefox", name: "Firefox" }], true).appId,
        "org.mozilla.firefox",
        "strictPid camera match allows appId fallback when window PID is unavailable"
    ));
    check(() => assert.ok(GLYPHS.phone && /^M/.test(GLYPHS.phone) && GLYPHS.bolt && /^M/.test(GLYPHS.bolt), "phone and bolt glyphs defined"));
    check(() => assert.ok(tint("phoneCharging", true) && tint("phoneCharging", false), "phoneCharging dark and light tints defined"));
    check(() => assert.strictEqual(layoutKey([], null, false, false), layoutKey([], null, false), "layoutKey backward-compatible without phone"));
    check(() => assert.notStrictEqual(layoutKey([], null, false, false), layoutKey([], null, false, true), "phone battery changes layoutKey"));
    check(() => assert.deepStrictEqual(island({ privacy: [], phoneBattery: true }), { mode: "compact", items: ["phone"], dots: [] }, "phone battery shows in island when idle"));
    check(() => assert.deepStrictEqual(island({ privacy: ["camera"], phoneBattery: true }).items, ["privacy", "phone"], "phone battery sits in bubble beside privacy"));
    check(() => assert.deepStrictEqual(island({ privacy: [], phoneBattery: true, fullScreen: true }).mode, "none", "phone battery hidden in full screen"));
}

// Screen top inset calculation for alwaysShowIsland top-bar clearance (screen-local coords).
check(() => assert.strictEqual(screenTopInset({ y: 34, height: 866 }, { y: 0, height: 900 }), 34, "standard screen-local availableScreenRect"));
check(() => assert.strictEqual(screenTopInset({ y: 0, height: 900 }, { y: 0, height: 900 }), 0, "no top bar inset"));
check(() => assert.strictEqual(screenTopInset({ y: 34, height: 1046 }, { y: 1080, height: 1080 }), 34, "stacked lower monitor with screen-local availableScreenRect"));
check(() => assert.strictEqual(screenTopInset({ y: 34, height: 866 }, { y: 20, height: 900 }), 34, "offset screen geometry does not get subtracted from screen-local y"));
check(() => assert.strictEqual(screenTopInset(null, { y: 0, height: 900 }), 0, "null availableScreenRect returns 0"));

console.log("chips.test.js: " + checks + " checks passed");
