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
APP=${1:?usage: run-viewers.sh APP WORKDIR}
WORK=${2:?usage: run-viewers.sh APP WORKDIR}
rm -rf "$WORK"
mkdir -p "$WORK/samples/folder/sub" "$WORK/home/.cache/thumbnails"
S=$WORK/samples

python3 - "$S" <<'PY'
import math, struct, sys, wave, zipfile, zlib
s = sys.argv[1]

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

FILES=(picture.png moving.gif drawing.svg notes.txt script.py readme.md table.csv page.pdf tone.wav folder archive.zip letter.odt gone.txt)
args=()
for f in "${FILES[@]}"; do args+=("$S/$f"); done

# A HOME of its own (KIO's thumbnail cache, the configuration) and no sound device needed.
env HOME="$WORK/home" XDG_CONFIG_HOME="$WORK/home/.config" XDG_CACHE_HOME="$WORK/home/.cache" \
  XDG_DATA_HOME="$WORK/home/.local/share" QT_QPA_PLATFORM=offscreen LANG=C.UTF-8 QT_FORCE_STDERR_LOGGING=1 \
  dbus-run-session -- timeout 120 "$APP" --test-report "$WORK/report.json" "${args[@]}" >"$WORK/app.log" 2>&1 || {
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
rep, e = entry("tone.wav", "mediaViewer")
check(rep.get("status") == "ready" and 900 <= rep.get("duration", 0) <= 1100 and rep.get("hasAudio") is True,
      "tone.wav: a second of sound (%s ms)" % rep.get("duration"))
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
check(len(r) == 13, "every file had its turn (%d)" % len(r))
print("quicklook-viewers: %d failed" % failed)
sys.exit(1 if failed else 0)
PY

# The text viewer taken as missing (as without its Qt module): the file view shows the text file's
# KIO thumbnail instead (kio-extras' text thumbnailer).
env HOME="$WORK/home" XDG_CONFIG_HOME="$WORK/home/.config" XDG_CACHE_HOME="$WORK/home/.cache" \
  XDG_DATA_HOME="$WORK/home/.local/share" QT_QPA_PLATFORM=offscreen LANG=C.UTF-8 QT_FORCE_STDERR_LOGGING=1 \
  dbus-run-session -- timeout 120 "$APP" --test-report "$WORK/fallback.json" --test-unavailable text "$S/notes.txt" \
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
env HOME="$WORK/home" XDG_CONFIG_HOME="$WORK/home/.config" XDG_CACHE_HOME="$WORK/home/.cache" \
  XDG_DATA_HOME="$WORK/home/.local/share" QT_QPA_PLATFORM=offscreen LANG=C.UTF-8 QT_FORCE_STDERR_LOGGING=1 \
  QT_SCALE_FACTOR=1.3333333333 \
  dbus-run-session -- timeout 120 "$APP" --test-report "$WORK/scaled.json" "$S/picture.png" "$S/large.png" \
  >"$WORK/scaled.log" 2>&1 || { echo "the application failed (scaled):"; cat "$WORK/scaled.log"; exit 1; }

# Pictures and KIO thumbnails at 2.0x HiDPI: small and medium rasters render at crisp 1:1 native
# pixels (never 2x upscaled in Image.Pad), large/wide rasters cap sourceSize at min(imageSize,
# ceil(displaySize * dpr)), SVG rasterizes at 2.0x physical pixels, and KIO thumbnails scale by dpr.
env HOME="$WORK/home-2x" XDG_CONFIG_HOME="$WORK/home-2x/.config" XDG_CACHE_HOME="$WORK/home-2x/.cache" \
  XDG_DATA_HOME="$WORK/home-2x/.local/share" QT_QPA_PLATFORM=offscreen LANG=C.UTF-8 QT_FORCE_STDERR_LOGGING=1 \
  QT_SCALE_FACTOR=2 \
  dbus-run-session -- timeout 120 "$APP" --test-report "$WORK/hidpi2x.json" \
  "$S/picture.png" "$S/medium.png" "$S/wide.png" "$S/large.png" "$S/drawing.svg" "$S/hidpi.odt" \
  >"$WORK/hidpi2x.log" 2>&1 || { echo "the application failed (hidpi2x):"; cat "$WORK/hidpi2x.log"; exit 1; }
# Single-instance D-Bus switching across the Markdown, CSV, archive, and image viewers: replacing
# the session's items tears down each prior viewer cleanly without QML null-dereference TypeErrors.
env HOME="$WORK/home" XDG_CONFIG_HOME="$WORK/home/.config" XDG_CACHE_HOME="$WORK/home/.cache" \
  XDG_DATA_HOME="$WORK/home/.local/share" QT_QPA_PLATFORM=offscreen LANG=C.UTF-8 QT_FORCE_STDERR_LOGGING=1 \
  dbus-run-session -- timeout 60 bash -c '
    set -euo pipefail
    "$1" "$2/readme.md" &
    pid=$!
    trap "kill \"$pid\" 2>/dev/null || true" EXIT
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

python3 - "$WORK/scaled.json" "$WORK/hidpi2x.json" "$WORK/scaled.log" "$WORK/hidpi2x.log" "$WORK/app.log" "$WORK/switch.log" <<'PY' || first=1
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
