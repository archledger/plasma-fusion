#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fit a video to the screen it will be played on, for the Plasma Fusion wallpaper.
#
#   plasma-fusion wallpaper-video fit FILE [--width W --height H]
#
# A wallpaper never needs more pixels or frames than the output has: the decoder's cost follows the
# file's own size and frame rate, and everything above the screen is work nobody sees. Measured on
# the ThinkPad: 1080p30 costs about 15 % of a core, 4K60 about 52 %, and an 8K60 clip needs 145 %
# and cannot keep up at all.
#
# The fitted copy goes to the user's cache, named after the source, the target and the frame rate,
# and its path is printed. The original is never touched. Set the wallpaper's video to the printed
# path. No codec is installed and nothing is written outside the user's cache.
#
# The frame rate is the source's own (a fractional one such as 30000/1001 kept as it is), capped at
# 60; the size is the first enabled output's, or --width and --height. One fitted copy is made, and
# the settings page sets it on every desktop. Stopped with SIGTERM or SIGINT, it stops the encoder
# and removes the unfinished copy.
set -euo pipefail

die() { echo "wallpaper-video: $*" >&2; exit 1; }
usage() {
  cat <<'EOF'
  plasma-fusion wallpaper-video fit FILE [--width W --height H]

  Fit a video to the screen's device pixels and frame rate (capped at 60 fps) into the user's
  wallpaper cache and print the fitted path. The original file is never modified.
EOF
}

cmd=${1:-}
case $cmd in
  -h|--help|help)
    usage
    exit 0 ;;
  fit)
    shift ;;
  '')
    usage >&2
    exit 2 ;;
  *)
    echo "wallpaper-video: unknown command '$cmd'" >&2
    usage >&2
    exit 2 ;;
esac

src=""
width=""
height=""
while [ $# -gt 0 ]; do
  case $1 in
    -h|--help)
      usage
      exit 0 ;;
    --width)
      [ $# -ge 2 ] && [ -n "$2" ] || { echo "wallpaper-video: --width needs a value" >&2; exit 2; }
      width=$2
      shift 2 ;;
    --height)
      [ $# -ge 2 ] && [ -n "$2" ] || { echo "wallpaper-video: --height needs a value" >&2; exit 2; }
      height=$2
      shift 2 ;;
    --)
      shift
      [ $# -ge 1 ] || break
      [ -z "$src" ] || { echo "wallpaper-video: unexpected extra argument '$1'" >&2; exit 2; }
      src=$1
      shift
      [ $# -eq 0 ] || { echo "wallpaper-video: unexpected extra argument '$1'" >&2; exit 2; }
      ;;
    -*)
      echo "wallpaper-video: unknown option '$1'" >&2
      usage >&2
      exit 2 ;;
    *)
      [ -z "$src" ] || { echo "wallpaper-video: unexpected extra argument '$1'" >&2; exit 2; }
      src=$1
      shift ;;
  esac
done
if [ -z "$src" ]; then
  usage >&2
  exit 2
fi

[ -f "$src" ] && [ -r "$src" ] || die "'$src' is not a readable file"
# The cache key holds the absolute path: two files called clip.mp4 in two directories, with the
# same size and time, are two clips.
src=$(readlink -f -- "$src")
command -v ffmpeg >/dev/null || die "ffmpeg is not installed; nothing was changed"
command -v ffprobe >/dev/null || die "ffprobe is not installed; nothing was changed"

# The screen: the first enabled output's logical geometry times its scale gives the device pixels.
# kscreen-doctor prints that geometry already rotated (libkscreen's KWin backend transposes the mode
# of a rotated output), so its width and height are the screen's as the wallpaper fills it.
if [ -z "$width" ] || [ -z "$height" ]; then
  screen=$( { kscreen-doctor -o 2>/dev/null || true; } | sed 's/\x1b\[[0-9;]*m//g' | python3 -c '
import re, sys
blocks = []
cur = None
for line in sys.stdin.read().splitlines():
    if line.startswith("Output:"):
        if cur:
            blocks.append(cur)
        cur = {"on": False, "w": 0, "h": 0, "scale": 1.0}
        continue
    if cur is None:
        continue
    if line.strip() == "enabled":
        cur["on"] = True
        continue
    m = re.search(r"Geometry:\s*\S+\s+(\d+)x(\d+)", line)
    if m:
        cur["w"], cur["h"] = int(m.group(1)), int(m.group(2))
    m = re.search(r"Scale:\s*([0-9.]+)", line)
    if m:
        cur["scale"] = float(m.group(1))
if cur:
    blocks.append(cur)
for b in blocks:
    if b["on"] and b["w"] and b["h"]:
        px, py = round(b["w"] * b["scale"]), round(b["h"] * b["scale"])
        print("%d %d" % (px, py))
        break
')
  if [ -n "$screen" ]; then
    width=${width:-${screen% *}}
    height=${height:-${screen#* }}
  fi
fi
[ -n "$width" ] && [ -n "$height" ] || die "could not work out the screen size (run this inside your Plasma session, or pass --width and --height)"

# The source's rate as ffprobe gives it (NUM/DEN): a fractional NTSC rate such as 30000/1001 goes
# to ffmpeg's fps filter as it is (cut down to 29 it dropped a frame every 33 s), capped at 60.
rate=$(ffprobe -v error -select_streams v:0 -show_entries stream=avg_frame_rate -of csv=p=0 "$src" 2>/dev/null || true)
num=${rate%%/*}
den=1
case $rate in */*) den=${rate#*/} ;; esac
if ! [[ $num =~ ^[0-9]+$ && $den =~ ^[0-9]+$ ]] || [ "$num" -eq 0 ] || [ "$den" -eq 0 ]; then
  num=30 den=1
fi
if [ "$num" -gt $((60 * den)) ]; then
  num=60 den=1
fi
if [ "$den" -eq 1 ]; then fps=$num; else fps=$num/$den; fi
# For the file name and the messages: 29.97, 30, 60.
fps_label=$(awk -v n="$num" -v d="$den" 'BEGIN { printf "%g", n / d }')

# An H.264 encoder that exists on this distribution; Fedora's ffmpeg-free has openh264, not x264.
# (captured once: `ffmpeg ... | grep -q` dies of SIGPIPE under pipefail, which reads as "not found")
enc=""
encoders=$(ffmpeg -hide_banner -encoders 2>/dev/null || true)
for e in libx264 libopenh264 mpeg4; do
  case " $encoders " in *" $e "*) enc=$e; break ;; esac
done
[ -n "$enc" ] || die "no usable H.264 encoder in ffmpeg"

cache=${XDG_CACHE_HOME:-$HOME/.cache}/plasmafusion/wallpapers
mkdir -p "$cache"
key=$(printf '%s|%s|%s|%s|%s' "$src" "$(stat -c '%s-%Y' "$src")" "$width" "$height" "$fps" | sha256sum | cut -c1-16)
base=$(basename "$src")
# The fitted name keeps the source's name readable but only in letters, digits, '.', '_' and '-':
# the path goes into a desktop script and a configuration file, where a quote or a line break in a
# file someone else named has no business.
stem=$(printf '%s' "${base%.*}" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_' | cut -c1-80)
[ -n "${stem//[._-]/}" ] || stem=video
out="$cache/${stem}-${width}x${height}-${fps_label}fps-${key}.mp4"

source_info=$(ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,width,height -of csv=p=0 "$src" 2>/dev/null || true)
echo "source:  $base (${source_info:-unknown})"
echo "target:  ${width}x${height} at ${fps_label} fps, silent, $enc"
# A cached file is only reused if it really is a video of the size asked for: a failed run's remnant
# (a few hundred bytes) used to be taken for a finished job.
if [ -s "$out" ]; then
  have=$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$out" 2>/dev/null || true)
  have_len=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$out" 2>/dev/null || echo 0)
  case $have_len in ''|N/A) have_len=0 ;; esac
  if [ "$have" = "${width},${height}" ] && awk -v d="$have_len" 'BEGIN { exit !(d > 0.5) }'; then
    echo "already fitted: $out"
    exit 0
  fi
  rm -f "$out"
fi
echo "encoding (this takes a moment)..."
# The encoder writes beside the cache's name and the copy is moved there only once it is verified,
# so an interrupted or failed run never leaves a file under the name the next run would reuse.
part="${out%.mp4}.part-$$.mp4"
log=$(mktemp)
encoder=""
# Stopped (the settings page sends SIGTERM when it gives up or is closed, a terminal sends SIGINT):
# the encoder is a child of this shell, and killing the shell alone would leave it running.
stop() {
  trap - TERM INT HUP
  if [ -n "$encoder" ]; then
    kill -TERM "$encoder" 2>/dev/null || true
    wait "$encoder" 2>/dev/null || true
  fi
  rm -f "$part" "$log"
  echo "wallpaper-video: stopped; the original is untouched and nothing was installed" >&2
  exit 143
}
trap stop TERM INT HUP
# Cover the screen the way the wallpaper does: scale up until both sides fit, then crop the rest.
ffmpeg -v error -max_error_rate 1.0 -y -i "$src" \
    -vf "scale=${width}:${height}:force_original_aspect_ratio=increase,crop=${width}:${height},fps=${fps}" \
    -c:v "$enc" -pix_fmt yuv420p -crf 20 -an -movflags +faststart "$part" 2>"$log" </dev/null &
encoder=$!
status=0
wait "$encoder" || status=$?
encoder=""
if [ "$status" -ne 0 ]; then
  rm -f "$part"
  if grep -qiE "decode|decoder|openh264|not supported|error while decoding" "$log"; then
    echo "wallpaper-video: ffmpeg could not decode this file here. Fedora's ffmpeg-free carries no" >&2
    echo "native H.264 decoder for every profile; a fuller ffmpeg (for example RPM Fusion's) can." >&2
  else
    tail -3 "$log" >&2
  fi
  rm -f "$log"
  die "the original is untouched and nothing was installed"
fi
rm -f "$log"

# ffmpeg exits 0 even when the decoder gave up on every packet and only a header was written, so
# the output is verified rather than trusted: the right size, and a real duration. ffprobe's output
# is read whole first: `ffprobe | grep -q` under pipefail failed a good copy whenever grep closed
# the pipe before ffprobe had finished writing. A probe that fails still fails the check.
if ! probed=$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$part" 2>/dev/null) ||
    ! grep -qx "${width},${height}" <<<"$probed"; then
  rm -f "$part"
  die "the fitted file did not come out at ${width}x${height}; the original is untouched"
fi
duration=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$part" 2>/dev/null || echo 0)
case $duration in ''|N/A) duration=0 ;; esac
if ! awk -v d="$duration" 'BEGIN { exit !(d > 0.5) }'; then
  rm -f "$part"
  echo "wallpaper-video: the encoder produced no playable frames (the decoder could not read this" >&2
  echo "file here; Fedora's ffmpeg-free carries no native H.264 decoder for every profile)." >&2
  die "the original is untouched and nothing was installed"
fi

mv -f "$part" "$out"
trap - TERM INT HUP
echo "fitted:  $out"
echo "Set it as the wallpaper's video: System Settings > Wallpaper > Plasma Fusion Ambient > Choose video…"
