#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The viewers of Quick Look in the real application, offscreen on a private session bus: sample
# files of every kind (written here, no tools beyond Python's standard library) are shown in turn
# with --test-report, which writes what each viewer showed; the checks read that report.
#
#   run-viewers.sh APP WORKDIR
set -euo pipefail
APP=${1:?usage: run-viewers.sh APP WORKDIR [VIEWER_TEST]}
WORK=${2:?usage: run-viewers.sh APP WORKDIR [VIEWER_TEST]}
VIEWER_TEST=${3:-}
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

# Keep XDG_RUNTIME_DIR short so KIO's QLocalServer sockets stay well under Linux's 108-byte limit,
# and isolate every run from the host's PipeWire, PulseAudio, ALSA, Wayland, and X11 sockets.
RT_BASE=${TMPDIR:-/tmp}
if [ ! -d "$RT_BASE" ] || [ "${#RT_BASE}" -gt 40 ]; then
  RT_BASE=/tmp
fi
RUNTIME_DIR=$(mktemp -d "$RT_BASE/pf-ql-XXXXXX")
chmod 700 "$RUNTIME_DIR"

cleanup() {
  rm -rf "$RUNTIME_DIR"
}
trap cleanup EXIT

# Private session bus with no service activation so portals/ksecretd are never spawned in test HOME.
cat >"$RUNTIME_DIR/session-bus.conf" <<EOF
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <keep_umask/>
  <listen>unix:tmpdir=$RUNTIME_DIR</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
EOF

# Route any ALSA fallback (e.g. builds without PulseAudio) to the null PCM instead of host hardware.
cat >"$RUNTIME_DIR/alsa-null.conf" <<'EOF'
pcm.!default { type null }
ctl.!default { type null }
EOF

run_isolated() {
  local home_dir=$1
  shift
  env -u DISPLAY -u WAYLAND_DISPLAY -u WAYLAND_SOCKET -u QT_MEDIA_BACKEND \
    HOME="$home_dir" \
    XDG_CONFIG_HOME="$home_dir/.config" \
    XDG_CACHE_HOME="$home_dir/.cache" \
    XDG_DATA_HOME="$home_dir/.local/share" \
    XDG_RUNTIME_DIR="$RUNTIME_DIR" \
    PIPEWIRE_RUNTIME_DIR="$RUNTIME_DIR" \
    PIPEWIRE_REMOTE="pf-quicklook-disabled" \
    PULSE_RUNTIME_PATH="$RUNTIME_DIR" \
    PULSE_SERVER="unix:$RUNTIME_DIR/no-pulse" \
    PULSE_COOKIE="$RUNTIME_DIR/no-pulse-cookie" \
    QT_AUDIO_BACKEND=pulseaudio \
    ALSA_CONFIG_PATH="$RUNTIME_DIR/alsa-null.conf" \
    QT_QPA_PLATFORM=offscreen \
    LANG=C.UTF-8 \
    QT_FORCE_STDERR_LOGGING=1 \
    "$@"
}

rm -rf "$WORK"
mkdir -p "$WORK/samples/folder/sub" "$WORK/home/.cache/thumbnails" "$WORK/home-2x/.cache/thumbnails"
S=$WORK/samples

python3 - "$S" "$SCRIPT_DIR/fixtures/exif-rotate90.jpg" <<'PY'
import math, struct, sys, wave, zipfile, zlib
s, jpg_path = sys.argv[1], sys.argv[2]

def png(path, w, h):
    raw = b"".join(b"\x00" + bytes((40, 120, 200)) * w for _ in range(h))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
png(s + "/picture.png", 64, 48)
# Fits in a 2.0x physical viewport (688 x 376) while larger than its 1.0x logical box (344 x 188).
png(s + "/medium.png", 500, 300)
# Wider than the 2.0x physical viewport, shorter than it: tests per-axis sourceSize capping.
png(s + "/wide.png", 2000, 300)
# Larger than the window: for the scaled run below.
png(s + "/large.png", 1600, 1000)

# Two frames of one pixel (black, then white), looping.
frame = lambda data: bytes.fromhex("21f904000a000000" "2c00000000010001" "0000") + bytes.fromhex(data)
gif = (b"GIF89a" + bytes.fromhex("01000100800000" "000000ffffff")
       + bytes.fromhex("21ff0b") + b"NETSCAPE2.0" + bytes.fromhex("0301000000")
       + frame("0202440100") + frame("02024c0100") + b";")
open(s + "/moving.gif", "wb").write(gif)

open(s + "/drawing.svg", "w").write('<svg xmlns="http://www.w3.org/2000/svg" width="32" height="24">'
                                    '<rect width="32" height="24" fill="#3daee9"/></svg>\n')
open(s + "/notes.txt", "w", encoding="utf-8").write("Hello Plasma Fusion\nsecond line €\n")
open(s + "/script.py", "w").write("def hello():\n    print('hello')\n")
open(s + "/readme.md", "w", encoding="utf-8").write(
    "# Quick Look Markdown\n\n"
    "![Remote badge](https://example.invalid/badge.png)\n\n"
    "| Key | Value |\n| --- | --- |\n| Mode | Rendered |\n"
)
open(s + "/table.csv", "w", encoding="utf-8").write(
    "City;Temp;Note\n"
    "Montréal;12,5;\"Clear, sunny\"\n"
    "Zürich;9,0;Cloudy\n"
)

# A one-page PDF with a line of text, its cross-reference table at the right offsets.
objs = [b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Contents 4 0 R "
        b"/Resources << /Font << /F1 5 0 R >> >> >>",
        None,
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
text = b"BT /F1 18 Tf 30 100 Td (Plasma Fusion Quick Look) Tj ET"
objs[3] = b"<< /Length %d >>\nstream\n" % len(text) + text + b"\nendstream"
out, offsets = b"%PDF-1.4\n", []
for i, o in enumerate(objs, 1):
    offsets.append(len(out))
    out += b"%d 0 obj\n" % i + o + b"\nendobj\n"
xref = len(out)
out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1)
out += b"".join(b"%010d 00000 n \n" % off for off in offsets)
out += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, xref)
open(s + "/page.pdf", "wb").write(out)

# One second of a 440 Hz tone.
with wave.open(s + "/tone.wav", "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(8000)
    w.writeframes(b"".join(struct.pack("<h", int(8000 * math.sin(2 * math.pi * 440 * i / 8000))) for i in range(8000)))

# Pure-stdlib Matroska writer for synthetic multi-track audio/video recordings (no external ffmpeg).
def ebml_vint(n):
    if n < 0x7F:
        return bytes([0x80 | n])
    if n < 0x3FFF:
        return struct.pack(">H", 0x4000 | n)
    if n < 0x1FFFFF:
        v = 0x200000 | n
        return bytes([(v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF])
    return struct.pack(">I", 0x10000000 | n)

def ebml_elem(eid, payload):
    return eid + ebml_vint(len(payload)) + payload

def ebml_uint(val):
    if val == 0:
        return b"\x00"
    out = []
    while val > 0:
        out.append(val & 0xFF)
        val >>= 8
    return bytes(reversed(out))

def write_matroska(path, audio_tracks, video_jpeg=None, sample_rate=8000, duration_ms=2000):
    ebml = ebml_elem(b"\x1A\x45\xDF\xA3",
        ebml_elem(b"\x42\x86", b"\x01") + ebml_elem(b"\x42\xF7", b"\x01") +
        ebml_elem(b"\x42\xF2", b"\x04") + ebml_elem(b"\x42\xF3", b"\x08") +
        ebml_elem(b"\x42\x82", b"matroska") + ebml_elem(b"\x42\x87", b"\x04") + ebml_elem(b"\x42\x85", b"\x02")
    )
    info = ebml_elem(b"\x15\x49\xA9\x66",
        ebml_elem(b"\x2A\xD7\xB1", ebml_uint(1000000)) +
        ebml_elem(b"\x44\x89", struct.pack(">f", float(duration_ms)))
    )
    track_entries = b""
    next_id = 1
    video_id = None
    if video_jpeg is not None:
        video_id = next_id
        next_id += 1
        video = ebml_elem(b"\xB0", ebml_uint(40)) + ebml_elem(b"\xBA", ebml_uint(20))
        track_entries += ebml_elem(b"\xAE",
            ebml_elem(b"\xD7", ebml_uint(video_id)) + ebml_elem(b"\x73\xC5", ebml_uint(video_id)) +
            ebml_elem(b"\x83", b"\x01") + ebml_elem(b"\x86", b"V_MJPEG") + ebml_elem(b"\xE0", video)
        )
    audio_ids = []
    for idx, spec in enumerate(audio_tracks):
        if len(spec) == 4:
            name, lang, _freq, codec = spec
        else:
            name, lang, _freq = spec
            codec = b"A_PCM/INT/LIT"
        tid = next_id
        next_id += 1
        audio_ids.append(tid)
        audio = (
            ebml_elem(b"\xB5", struct.pack(">f", float(sample_rate))) +
            ebml_elem(b"\x9F", b"\x01") + ebml_elem(b"\x62\x64", b"\x10")
        )
        te = (
            ebml_elem(b"\xD7", ebml_uint(tid)) + ebml_elem(b"\x73\xC5", ebml_uint(tid)) +
            ebml_elem(b"\x83", b"\x02") + ebml_elem(b"\x88", b"\x01" if idx == 0 else b"\x00") +
            ebml_elem(b"\x86", codec) + ebml_elem(b"\xE1", audio)
        )
        if name is not None:
            te += ebml_elem(b"\x53\x6E", name.encode("utf-8"))
        if lang is not None:
            te += ebml_elem(b"\x22\xB5\x9C", lang.encode("ascii"))
        track_entries += ebml_elem(b"\xAE", te)
    tracks_el = ebml_elem(b"\x16\x54\xAE\x6B", track_entries)

    clusters = b""
    chunk_ms = 250
    chunk_samples = sample_rate * chunk_ms // 1000
    for t_ms in range(0, duration_ms, chunk_ms):
        blocks = b""
        if video_id is not None:
            blocks += ebml_elem(b"\xA3", bytes([0x80 | video_id]) + struct.pack(">hB", 0, 0x80) + video_jpeg)
        for tid, spec in zip(audio_ids, audio_tracks):
            freq = spec[2]
            if freq:
                base = t_ms * sample_rate // 1000
                pcm = b"".join(
                    struct.pack("<h", int(10000 * math.sin(2 * math.pi * freq * (base + i) / sample_rate)))
                    for i in range(chunk_samples)
                )
            else:
                pcm = b"\x00\x00" * chunk_samples
            blocks += ebml_elem(b"\xA3", bytes([0x80 | tid]) + struct.pack(">hB", 0, 0x80) + pcm)
        clusters += ebml_elem(b"\x1F\x43\xB6\x75", ebml_elem(b"\xE7", ebml_uint(t_ms)) + blocks)

    with open(path, "wb") as f:
        f.write(ebml + ebml_elem(b"\x18\x53\x80\x67", info + tracks_el + clusters))

jpeg_frame = open(jpg_path, "rb").read()
# Three-track video recording (3 s): two distinct tones with embedded names plus an unnamed silent track.
write_matroska(s + "/recording.mkv", [
    ("Game Audio", "eng", 440),
    ("Microphone", "und", 880),
    (None, "und", None),
], video_jpeg=jpeg_frame, duration_ms=3000)
# Edge-case metadata (3 s): duplicate names plus ANSI, BiDi, newline, and HTML-like text.
write_matroska(s + "/recording-edge.mka", [
    ("Mic", "und", 440),
    ("Mic", "und", 880),
    ("\x1b[31m<b>Voice\u202e</b>\nLine2", "und", None),
], duration_ms=3000)
# Track-switch rejection fixture: Track 0 is playable PCM, Track 1 advertises an unsupported codec.
write_matroska(s + "/bad-track.mka", [
    ("Playable", "eng", 440, b"A_PCM/INT/LIT"),
    ("Unsupported", "eng", None, b"A_UNSUPPORTED_TEST"),
], duration_ms=2000)
# Supplementary-Unicode truncation and control-only fallback fixture.
write_matroska(s + "/recording-unicode.mka", [
    ("A" * 78 + "\U0001F3B5" + "YZ", "und", 440),
    (" \x1b[31m\u202e\n ", "und", 880),
], duration_ms=2000)
# Video-only recording with no audio tracks.
write_matroska(s + "/silent-video.mkv", [], video_jpeg=jpeg_frame)

for name, data in (("folder/a.txt", "a\n"), ("folder/b.txt", "bb\n"), ("folder/sub/c.txt", "ccc\n")):
    open(s + "/" + name, "w").write(data)
with zipfile.ZipFile(s + "/archive.zip", "w") as z:
    z.writestr("docs/", "")
    z.writestr("docs/inside.txt", "inside\n")

# A text document with the picture of its first page inside (what an office suite saves): KIO's
# OpenDocument thumbnailer (kio-extras) shows it.
def png_bytes(w, h):
    raw = b"".join(b"\x00" + bytes((200, 60, 60)) * w for _ in range(h))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
with zipfile.ZipFile(s + "/letter.odt", "w") as z:
    z.writestr(zipfile.ZipInfo("mimetype"), "application/vnd.oasis.opendocument.text")
    z.writestr("Thumbnails/thumbnail.png", png_bytes(96, 128))
    z.writestr("content.xml", '<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"/>')
    z.writestr("META-INF/manifest.xml", '<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0"/>')
with zipfile.ZipFile(s + "/hidpi.odt", "w") as z:
    z.writestr(zipfile.ZipInfo("mimetype"), "application/vnd.oasis.opendocument.text")
    z.writestr("Thumbnails/thumbnail.png", png_bytes(768, 1024))
    z.writestr("content.xml", '<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"/>')
    z.writestr("META-INF/manifest.xml", '<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0"/>')
PY

FILES=(picture.png moving.gif drawing.svg notes.txt script.py readme.md table.csv page.pdf recording.mkv recording-edge.mka tone.wav silent-video.mkv folder archive.zip letter.odt gone.txt)
args=()
for f in "${FILES[@]}"; do args+=("$S/$f"); done

# A HOME and runtime directory of its own (KIO thumbnails, config) and isolated audio/bus.
run_isolated "$WORK/home" \
  dbus-run-session --config-file="$RUNTIME_DIR/session-bus.conf" -- \
  timeout 120 "$APP" --test-report "$WORK/report.json" "${args[@]}" >"$WORK/app.log" 2>&1 || {
  echo "the application failed:"; cat "$WORK/app.log"; exit 1; }

first=0
python3 - "$WORK/report.json" <<'PY' || first=1
import json, sys
r = {e["name"]: e for e in json.load(open(sys.argv[1]))}
failed = 0
def check(ok, what):
    global failed
    print(("PASS " if ok else "FAIL ") + what)
    failed += not ok

def entry(name, viewer):
    e = r.get(name)
    check(e is not None and e["viewer"] == viewer and e["ready"],
          "%s: %s, ready (%s)" % (name, viewer, json.dumps(e)[:400] if e else "no entry"))
    return (e or {}).get("report", {}), e or {}

rep, _ = entry("picture.png", "imageViewer")
check(rep.get("status") == "ready" and rep.get("width") == 64 and rep.get("height") == 48, "picture.png: decoded at 64 x 48")
rep, _ = entry("moving.gif", "imageViewer")
check(rep.get("status") == "ready" and rep.get("animated") is True, "moving.gif: plays as an animation")
rep, _ = entry("drawing.svg", "imageViewer")
check(rep.get("status") == "ready" and rep.get("paintedWidth", 0) > 0, "drawing.svg: drawn")
check(abs(rep.get("paintedWidth", 0) / max(1, rep.get("paintedHeight", 0)) - 32 / 24) < 0.02
      and rep.get("paintedWidth", 0) <= rep.get("boxWidth", 0) + 1 and rep.get("paintedHeight", 0) <= rep.get("boxHeight", 0) + 1,
      "drawing.svg: fitted to the viewer with its 4:3 kept (%s)" % json.dumps(rep))
rep, e = entry("notes.txt", "textViewer")
check(e.get("copied") == "Hello Plasma Fusion\nsecond line \u20ac\n", "notes.txt: Copy puts the selected text on the clipboard (%r)" % e.get("copied"))
check(rep.get("length") == len("Hello Plasma Fusion\nsecond line €\n") and rep.get("truncated") is False, "notes.txt: all of its text")
check(rep.get("lines") == 2 and e.get("extra") == "2 lines", "notes.txt: 2 lines (%s, %s)" % (rep.get("lines"), e.get("extra")))
rep, _ = entry("script.py", "textViewer")
check(rep.get("definition") == "Python", "script.py: highlighted as Python (%s)" % rep.get("definition"))
rep, e = entry("readme.md", "markdownViewer")
check(e.get("kind") == "markdown" and rep.get("mode") == "rendered" and rep.get("toggledSource") is True,
      "readme.md: rendered + source toggle verified (%s)" % json.dumps(rep))
check(rep.get("hasImgTag") is False and rep.get("renderedLength", 0) > 0,
      "readme.md: rendered with remote image stripped (%s)" % json.dumps(rep))
check("# Quick Look Markdown" in e.get("copied", ""),
      "readme.md: Copy puts plain text on clipboard (%r)" % e.get("copied"))
rep, e = entry("table.csv", "csvViewer")
check(e.get("kind") == "csv" and rep.get("rows") == 2 and rep.get("columns") == 3
      and rep.get("delimiter") == "Semicolon" and rep.get("headers") == ["City", "Temp", "Note"],
      "table.csv: semicolon UTF-8 table parsed (%s)" % json.dumps(rep))
check("Montr\u00e9al" in e.get("copied", ""),
      "table.csv: Copy puts CSV text on clipboard (%r)" % e.get("copied"))
rep, e = entry("page.pdf", "pdfViewer")
check(rep.get("status") == "ready" and rep.get("pages") == 1 and e.get("extra") == "1 page", "page.pdf: one page")
for phase, r2 in (("shown", rep), ("wider", e.get("resized", {}))):
    check(r2.get("width", 0) > 0 and abs(r2.get("pageWidth", 0) - r2.get("width", 0)) < 1,
          "page.pdf %s: the page as wide as the window (%s of %s, scale %s)" % (phase, r2.get("pageWidth"), r2.get("width"), r2.get("scale")))
z = e.get("zoomed", {})
check(abs(z.get("scale", 0) - 1.5 * e.get("resized", {}).get("scale", 0)) < 1e-6 and z.get("width", 0) < e.get("resized", {}).get("width", 0),
      "page.pdf zoomed: the zoom kept when the window is narrower again (scale %s)" % z.get("scale"))

rep, e = entry("recording.mkv", "mediaViewer")
track_count = rep.get("audioTrackCount", 0)
tc0 = rep.get("trackCheck", {})
resized_rec = e.get("resized", {})
follow_rec = e.get("followUp", {})
tc2 = follow_rec.get("trackCheck", {})
playing_pos_before = tc0.get("playingPositionBefore", -1)
playing_pos_async = resized_rec.get("position", -1)
paused_position_before = tc2.get("pausedPositionBefore", -1)
paused_position_after = follow_rec.get("position", -2)
check(rep.get("status") == "ready" and rep.get("hasVideo") is True and rep.get("hasAudio") is True
      and 2800 <= rep.get("duration", 0) <= 3200,
      "recording.mkv: 3s video with audio ready (%s)" % json.dumps(rep))
check(track_count == 3 and rep.get("trackSelectorVisible") is True
      and rep.get("trackSelectionUnavailable") is False,
      "recording.mkv: exposes 3 audio tracks and shows selector (%s)" % json.dumps(rep))
check(rep.get("audioTrackLabels") == ["1 · Game Audio", "2 · Microphone", "Track 3"],
      "recording.mkv: one-based labels with embedded names and empty-title fallback (%s)" % rep.get("audioTrackLabels"))
# Async observation (500..1200 ms): playing switch 0->1 kept playing without backward snap-back
# and advanced from >= 1600 ms (cannot be satisfied by playback catching up from 0 ms).
playing_min_after = resized_rec.get("playingMinPositionAfter", -1)
check(tc0.get("initialTrack") == 0 and tc0.get("playingStateBefore") == "playing"
      and playing_pos_before >= 1600
      and playing_min_after >= playing_pos_before - 50
      and resized_rec.get("playbackState") == "playing"
      and resized_rec.get("selectedAudioTrack") == 1
      and resized_rec.get("actualAudioTrack") == 1
      and resized_rec.get("comboIndex") == 1
      and playing_pos_before + 200 <= playing_pos_async < 2900,
      "recording.mkv: async playing track switch preserves state and advances passage (%s -> %s)"
      % (json.dumps(tc0), json.dumps(resized_rec)))
# Async observation (500 ms later): paused switch 1->2 (silent track) kept exact position and paused state.
check(paused_position_before >= 1000 and paused_position_after == paused_position_before
      and tc2.get("pausedStateBefore") == "paused"
      and follow_rec.get("playbackState") == "paused"
      and follow_rec.get("selectedAudioTrack") == 2
      and follow_rec.get("actualAudioTrack") == 2
      and follow_rec.get("comboIndex") == 2
      and tc2.get("invalidTrackKept") == 2,
      "recording.mkv: async paused switch to silent track keeps exact position and rejects out-of-range (%s)"
      % json.dumps(follow_rec))
if not (track_count == 3 and paused_position_after == paused_position_before):
    check(False, "recording.mkv invariant: track_count == 3 and paused_position_after == paused_position_before")

rep, e = entry("recording-edge.mka", "mediaViewer")
edge_tc = rep.get("trackCheck", {})
edge_resized = e.get("resized", {})
edge_follow = e.get("followUp", {})
edge_labels = rep.get("audioTrackLabels", [])
check(rep.get("audioTrackCount") == 3 and rep.get("trackSelectorVisible") is True
      and edge_tc.get("initialTrack") == 0,
      "recording-edge.mka: new file resets stale selection to track 0 (%s)" % json.dumps(rep))
check(len(edge_labels) == 3 and len(set(edge_labels)) == 3
      and edge_labels[0] == "1 · Mic" and edge_labels[1] == "2 · Mic"
      and edge_labels[2] == "3 · <b>Voice</b> Line2"
      and all("\x1b" not in lbl and "\u202e" not in lbl and "\n" not in lbl for lbl in edge_labels),
      "recording-edge.mka: duplicate and control-filled metadata sanitized as plain text (%s)" % edge_labels)
edge_before = edge_tc.get("playingPositionBefore", -1)
check(edge_before >= 1600
      and edge_resized.get("playingMinPositionAfter", -1) >= edge_before - 50
      and edge_resized.get("playbackState") == "playing" and edge_resized.get("selectedAudioTrack") == 1
      and edge_before + 200 <= edge_resized.get("position", 0) < 2900
      and edge_follow.get("playbackState") == "paused" and edge_follow.get("selectedAudioTrack") == 2
      and edge_follow.get("position") == edge_follow.get("trackCheck", {}).get("pausedPositionBefore"),
      "recording-edge.mka: audio-only async playing and paused switches preserve passage (%s / %s)"
      % (json.dumps(edge_resized), json.dumps(edge_follow)))

rep, e = entry("tone.wav", "mediaViewer")
check(rep.get("status") == "ready" and 900 <= rep.get("duration", 0) <= 1100 and rep.get("hasAudio") is True,
      "tone.wav: a second of sound (%s ms)" % rep.get("duration"))
check(rep.get("audioTrackCount") == 1 and rep.get("selectedAudioTrack") == 0
      and rep.get("trackSelectorVisible") is False and rep.get("trackSelectionUnavailable") is False,
      "tone.wav: single-track hides selector and resets selection (%s)" % json.dumps(rep))

rep, e = entry("silent-video.mkv", "mediaViewer")
check(rep.get("status") == "ready" and rep.get("hasVideo") is True and rep.get("hasAudio") is False
      and rep.get("audioTrackCount") == 0 and rep.get("selectedAudioTrack") == -1
      and rep.get("trackSelectorVisible") is False and rep.get("trackSelectionUnavailable") is False,
      "silent-video.mkv: video-only hides selector without false unsupported state (%s)" % json.dumps(rep))

rep, e = entry("folder", "folderViewer")
check("3 items" in e.get("details", ""), "folder: 3 items (%s)" % e.get("details"))
rep, e = entry("archive.zip", "archiveViewer")
check(e.get("kind") == "archive" and rep.get("files") == 1 and rep.get("dirs") == 1
      and rep.get("entries") == 2 and rep.get("error") == "",
      "archive.zip: archive viewer lists entries (%s)" % json.dumps(rep))
check("docs/inside.txt" in e.get("copied", ""),
      "archive.zip: Copy puts plain-text listing on clipboard (%r)" % e.get("copied"))
rep, e = entry("letter.odt", "fileViewer")
check(e.get("kind") == "file" and rep.get("thumbnail") is True, "letter.odt: KIO's thumbnail of its first page (%s)" % rep.get("thumbnail"))
rep, e = entry("gone.txt", "fileViewer")
check(e.get("kind") == "missing" and "no longer there" in e.get("details", ""), "gone.txt: said to be gone")
check(len(r) == 16, "every file had its turn (%d)" % len(r))
print("quicklook-viewers: %d failed" % failed)
sys.exit(1 if failed else 0)
PY

# Unavailable Qt Multimedia backend (no multimedia plugin): fails cleanly right away instead of
# hanging or reporting a bogus activeAudioTrack == 0, while retaining Open With guidance.
qt_plugins=""
qt_qml=""
for tool in qtpaths6 qtpaths-qt6 /usr/lib/qt6/bin/qtpaths /usr/lib64/qt6/bin/qtpaths qmake6; do
  command -v "$tool" >/dev/null 2>&1 || continue
  if [ "$tool" = qmake6 ]; then
    qt_plugins=$("$tool" -query QT_INSTALL_PLUGINS 2>/dev/null) || true
    qt_qml=$("$tool" -query QT_INSTALL_QML 2>/dev/null) || true
  else
    qt_plugins=$("$tool" --query QT_INSTALL_PLUGINS 2>/dev/null) || true
    qt_qml=$("$tool" --query QT_INSTALL_QML 2>/dev/null) || true
  fi
  [ -d "$qt_plugins" ] && [ -d "$qt_qml" ] && break
done
if [ -z "$qt_plugins" ] || [ ! -d "$qt_plugins" ]; then
  for d in /usr/lib64/qt6/plugins /usr/lib/qt6/plugins /usr/lib/x86_64-linux-gnu/qt6/plugins; do
    [ -d "$d" ] && { qt_plugins=$d; break; }
  done
fi
if [ -z "$qt_plugins" ] && [ -n "${QT_PLUGIN_PATH:-}" ]; then
  IFS=: read -r -a plugin_candidates <<<"$QT_PLUGIN_PATH"
  for d in "${plugin_candidates[@]}"; do
    [ -d "$d/platforms" ] && { qt_plugins=$d; break; }
  done
fi
if [ -z "$qt_qml" ] || [ ! -d "$qt_qml" ]; then
  for d in /usr/lib64/qt6/qml /usr/lib/qt6/qml /usr/lib/x86_64-linux-gnu/qt6/qml; do
    [ -d "$d" ] && { qt_qml=$d; break; }
  done
fi
if [ -z "$qt_qml" ] && [ -n "${QML_IMPORT_PATH:-${QML2_IMPORT_PATH:-}}" ]; then
  IFS=: read -r -a qml_candidates <<<"${QML_IMPORT_PATH:-${QML2_IMPORT_PATH:-}}"
  for d in "${qml_candidates[@]}"; do
    [ -d "$d/QtMultimedia" ] && { qt_qml=$d; break; }
  done
fi
[ -d "$qt_plugins" ] && [ -d "$qt_qml" ] || { echo "could not locate Qt6 plugins/qml directories"; exit 1; }
mkdir -p "$WORK/nobackend/plugins"
for entry_dir in "$qt_plugins"/*; do
  base=$(basename "$entry_dir")
  [ "$base" = multimedia ] && continue
  ln -s "$entry_dir" "$WORK/nobackend/plugins/$base"
done
printf '[Paths]\nPlugins = %s\nQmlImports = %s\n' "$WORK/nobackend/plugins" "$qt_qml" >"$WORK/nobackend/qt.conf"
cp "$APP" "$WORK/nobackend/plasma-fusion-quicklook"
# Unset QT_PLUGIN_PATH so an inherited plugin search path cannot re-add the multimedia backend.
run_isolated "$WORK/home" \
  env -u QT_PLUGIN_PATH -u QT_QPA_PLATFORM_PLUGIN_PATH -u QML2_IMPORT_PATH -u QML_IMPORT_PATH \
  dbus-run-session --config-file="$RUNTIME_DIR/session-bus.conf" -- \
  timeout 30 "$WORK/nobackend/plasma-fusion-quicklook" \
    --test-report "$WORK/nobackend.json" "$S/recording.mkv" >"$WORK/nobackend.log" 2>&1 || {
  echo "the application failed (nobackend):"; cat "$WORK/nobackend.log"; exit 1; }
python3 - "$WORK/nobackend.json" <<'PY' || first=1
import json, sys
e = json.load(open(sys.argv[1]))[0]
rep = e.get("report", {})
ok = (e["viewer"] == "mediaViewer" and e["ready"] is True and rep.get("status") == "error"
      and rep.get("backendUnavailable") is True and rep.get("audioTrackCount") == 0
      and rep.get("selectedAudioTrack") == -1 and rep.get("trackSelectorVisible") is False)
print(("PASS " if ok else "FAIL ") + "recording.mkv without multimedia backend: immediate error, no false selection (%s)" % json.dumps(e)[:360])
sys.exit(0 if ok else 1)
PY

# The text viewer taken as missing (as without its Qt module): the file view shows the text file's
# KIO thumbnail instead (kio-extras' text thumbnailer).
run_isolated "$WORK/home" \
  dbus-run-session --config-file="$RUNTIME_DIR/session-bus.conf" -- \
  timeout 120 "$APP" --test-report "$WORK/fallback.json" --test-unavailable text "$S/notes.txt" \
  >"$WORK/fallback.log" 2>&1 || { echo "the application failed (fallback):"; cat "$WORK/fallback.log"; exit 1; }
python3 - "$WORK/fallback.json" <<'PY' || first=1
import json, sys
e = json.load(open(sys.argv[1]))[0]
ok = e["viewer"] == "fileViewer" and e["ready"] and e["report"].get("thumbnail") is True
print(("PASS " if ok else "FAIL ") + "notes.txt without its viewer: the file view with KIO's thumbnail (%s)" % json.dumps(e)[:300])
PY

# Pictures at a fractional scale (4/3, the ThinkPad's 1920 x 1200 at 1440 x 900): one larger than
# the physical viewport is scaled down into the viewer's area, the small one renders at crisp 1:1
# native pixels (imageSize / dpr logical), and the choice between the two settles once.
run_isolated "$WORK/home" \
  env QT_SCALE_FACTOR=1.3333333333 \
  dbus-run-session --config-file="$RUNTIME_DIR/session-bus.conf" -- \
  timeout 120 "$APP" --test-report "$WORK/scaled.json" "$S/picture.png" "$S/large.png" \
  >"$WORK/scaled.log" 2>&1 || { echo "the application failed (scaled):"; cat "$WORK/scaled.log"; exit 1; }

# Pictures and KIO thumbnails at 2.0x HiDPI: small and medium rasters render at crisp 1:1 native
# pixels (never 2x upscaled in Image.Pad), large/wide rasters cap sourceSize at min(imageSize,
# ceil(displaySize * dpr)), SVG rasterizes at 2.0x physical pixels, and KIO thumbnails scale by dpr.
run_isolated "$WORK/home-2x" \
  env QT_SCALE_FACTOR=2 \
  dbus-run-session --config-file="$RUNTIME_DIR/session-bus.conf" -- \
  timeout 120 "$APP" --test-report "$WORK/hidpi2x.json" \
  "$S/picture.png" "$S/medium.png" "$S/wide.png" "$S/large.png" "$S/drawing.svg" "$S/hidpi.odt" \
  >"$WORK/hidpi2x.log" 2>&1 || { echo "the application failed (hidpi2x):"; cat "$WORK/hidpi2x.log"; exit 1; }
# Single-instance D-Bus switching across the Markdown, media, CSV, archive, and image viewers:
# replacing the session's items tears down each prior viewer cleanly without QML TypeErrors.
run_isolated "$WORK/home" \
  dbus-run-session --config-file="$RUNTIME_DIR/session-bus.conf" -- \
  timeout 60 bash -c '
    set -euo pipefail
    "$1" "$2/readme.md" &
    pid=$!
    trap "kill \"$pid\" 2>/dev/null || true; wait \"$pid\" 2>/dev/null || true" EXIT
    ready=0
    if command -v dbus-send >/dev/null 2>&1; then
      for _ in $(seq 1 150); do
        if dbus-send --session --dest=org.freedesktop.DBus --type=method_call --print-reply \
            /org/freedesktop/DBus org.freedesktop.DBus.ListNames 2>/dev/null | grep -q "quicklook"; then
          ready=1; break
        fi
        sleep 0.1
      done
    elif command -v gdbus >/dev/null 2>&1; then
      for _ in $(seq 1 150); do
        if gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
            --method org.freedesktop.DBus.ListNames 2>/dev/null | grep -q "quicklook"; then
          ready=1; break
        fi
        sleep 0.1
      done
    else
      sleep 2
      ready=1
    fi
    [ "$ready" -eq 1 ]
    sleep 0.4
    "$1" "$2/recording.mkv"
    sleep 0.4
    "$1" "$2/tone.wav"
    sleep 0.4
    "$1" "$2/table.csv"
    sleep 0.4
    "$1" "$2/archive.zip"
    sleep 0.4
    "$1" "$2/picture.png"
    sleep 0.4
    "$1" "$2/picture.png"
    wait "$pid"
    trap - EXIT
  ' _ "$APP" "$S" >"$WORK/switch.log" 2>&1 || { echo "the application failed (switch):"; cat "$WORK/switch.log"; exit 1; }

# Keyboard shortcut ownership, track rejection, Unicode truncation, narrow reflow, and touch checks.
log_files=("$WORK/scaled.log" "$WORK/hidpi2x.log" "$WORK/app.log" "$WORK/nobackend.log" "$WORK/switch.log")
if [ -n "$VIEWER_TEST" ]; then
  run_isolated "$WORK/home" \
    env PF_QUICKLOOK_SAMPLES_DIR="$S" QT_QUICK_BACKEND=software \
    dbus-run-session --config-file="$RUNTIME_DIR/session-bus.conf" -- \
    timeout 120 "$VIEWER_TEST" >"$WORK/viewertest.log" 2>&1 || {
    echo "the viewer interaction test failed:"; cat "$WORK/viewertest.log"; first=1; }
  run_isolated "$WORK/home" \
    env PF_QUICKLOOK_SAMPLES_DIR="$S" QT_QUICK_BACKEND=software KDE_KIRIGAMI_TABLET_MODE=1 \
    dbus-run-session --config-file="$RUNTIME_DIR/session-bus.conf" -- \
    timeout 60 "$VIEWER_TEST" narrowReflowLabelTabAndTouch >"$WORK/viewertest-touch.log" 2>&1 || {
    echo "the viewer touch test failed:"; cat "$WORK/viewertest-touch.log"; first=1; }
  log_files+=("$WORK/viewertest.log" "$WORK/viewertest-touch.log")
fi

python3 - "$WORK/scaled.json" "$WORK/hidpi2x.json" "${log_files[@]}" <<'PY' || first=1
import json, math, sys
r = {e["name"]: e for e in json.load(open(sys.argv[1]))}
r2 = {e["name"]: e for e in json.load(open(sys.argv[2]))}
failed = 0
def check(ok, what):
    global failed
    print(("PASS " if ok else "FAIL ") + what)
    failed += not ok
small = r.get("picture.png", {}).get("report", {})
# At 4/3 DPR, 64 x 48 physical pixels = 48 x 36 logical pixels (1:1 native pixels, never upscaled).
check(small.get("paintedWidth") == 48 and small.get("paintedHeight") == 36,
      "scaled 4/3: picture.png drawn at 1:1 native pixels (48 x 36 logical = 64 x 48 physical, got %s)" % json.dumps(small))
big = r.get("large.png", {}).get("report", {})
fits = (0 < big.get("paintedWidth", 0) <= big.get("boxWidth", 0) + 1
        and 0 < big.get("paintedHeight", 0) <= big.get("boxHeight", 0) + 1)
aspect = big.get("paintedWidth", 0) / max(1, big.get("paintedHeight", 0))
check(fits and abs(aspect - 1.6) < 0.02, "scaled 4/3: large.png scaled down into the viewer, 16:10 kept (%s)" % json.dumps(big))

# 2.0x HiDPI checks.
small2 = r2.get("picture.png", {}).get("report", {})
check(small2.get("paintedWidth") == 32 and small2.get("paintedHeight") == 24,
      "hidpi 2x: picture.png drawn at 1:1 native pixels (32 x 24 logical = 64 x 48 physical, got %s)" % json.dumps(small2))
med2 = r2.get("medium.png", {}).get("report", {})
check(med2.get("paintedWidth") == 250 and med2.get("paintedHeight") == 150,
      "hidpi 2x: medium.png (500x300) fits in 2x physical box at 1:1 native pixels (250 x 150 logical, got %s)" % json.dumps(med2))
wide2 = r2.get("wide.png", {}).get("report", {})
wide_box_w = wide2.get("boxWidth", 0)
check(wide2.get("status") == "ready"
      and 0 < wide2.get("width", 0) <= min(2000, math.ceil(wide_box_w * 2))
      and 0 < wide2.get("height", 0) <= 300
      and abs(wide2.get("paintedHeight", 0) - wide2.get("paintedWidth", 0) * 300 / 2000) <= 1.0,
      "hidpi 2x: wide.png (2000x300) caps sourceSize per-axis at min(imageSize, ceil(box*dpr)) (%s)" % json.dumps(wide2))
large2 = r2.get("large.png", {}).get("report", {})
check(large2.get("status") == "ready"
      and 0 < large2.get("paintedWidth", 0) <= large2.get("boxWidth", 0) + 1
      and 0 < large2.get("paintedHeight", 0) <= large2.get("boxHeight", 0) + 1
      and 0 < large2.get("width", 0) <= 1600 and 0 < large2.get("height", 0) <= 1000
      and abs(large2.get("paintedWidth", 0) / max(1, large2.get("paintedHeight", 0)) - 1.6) < 0.02,
      "hidpi 2x: large.png fitted and sourceSize capped <= imageSize (%s)" % json.dumps(large2))
svg2 = r2.get("drawing.svg", {}).get("report", {})
check(svg2.get("status") == "ready"
      and svg2.get("width", 0) > svg2.get("boxWidth", 0)
      and abs(svg2.get("paintedWidth", 0) / max(1, svg2.get("paintedHeight", 0)) - 32 / 24) < 0.02,
      "hidpi 2x: drawing.svg rasterized at 2x physical pixels with 4:3 kept (%s)" % json.dumps(svg2))
odt2 = r2.get("hidpi.odt", {}).get("report", {})
check(odt2.get("thumbnail") is True and odt2.get("thumbnailPixelHeight", 0) > 512,
      "hidpi 2x: hidpi.odt KIO thumbnail requested at 2x (>512 physical px, got %s)" % json.dumps(odt2))

for path in sys.argv[3:]:
    lines = open(path, errors="replace").readlines()
    loops = [line.strip() for line in lines if "Binding loop" in line]
    check(not loops, "%s: no binding loop (%s)" % (path.rsplit("/", 1)[-1], loops[:2]))
    qml_errs = [
        line.strip() for line in lines
        if "TypeError:" in line or "ReferenceError:" in line or "Unable to assign [undefined]" in line
    ]
    check(not qml_errs, "%s: no QML runtime errors (%s)" % (path.rsplit("/", 1)[-1], qml_errs[:3]))
sys.exit(1 if failed else 0)
PY
exit "$first"
