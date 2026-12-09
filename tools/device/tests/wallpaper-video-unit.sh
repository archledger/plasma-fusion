#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Unit tests of `plasma-fusion wallpaper-video fit` (tools/device/wallpaper-video.sh), the command
# as it is, against stand-ins for ffmpeg, ffprobe and kscreen-doctor in a scratch HOME. The stand-in
# ffmpeg writes a small text file in place of a video ("fake video W,H"), which the stand-in ffprobe
# reads back, and logs its arguments; nothing is decoded or encoded. Test tooling only.
#   1. a fit prints the fitted path, at the size of the first enabled output, and a second fit of
#      the same file reuses it;
#   2. two different files with the same name, size and modification time, fitted from two
#      directories by a relative name, get two fitted copies (the cache key is the absolute path);
#   3. a fractional frame rate (30000/1001) is kept, not cut down to a whole number of frames;
#      rates above 60 are capped at 60 and lower ones kept;
#   4. the fitted file's name holds only letters, digits, '.', '_' and '-', whatever the source is
#      called (a quote in the name reached the settings page's desktop script);
#   5. stopped while encoding (SIGTERM, as the settings page stops it), the encoder is stopped too
#      and no unfinished file is left in the cache;
#   6. an encoder that fails leaves no file behind and the command fails;
#   7. a rotated output is fitted to its geometry as kscreen-doctor prints it: that geometry is
#      already rotated (libkscreen's KWin backend transposes a rotated mode), so nothing is swapped;
#   8. an ffprobe that goes on writing after the size line (a reader that stops at the first match
#      would close the pipe under it) does not fail a good fit, and one that prints the size but
#      fails is still a failed check.
#
#   wallpaper-video-unit.sh [WORKDIR]
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TOOL=$HERE/../wallpaper-video.sh
work=${1:-$(mktemp -d)}
rm -rf "$work"
mkdir -p "$work" && work=$(cd "$work" && pwd)   # absolute: the checks cd into subdirectories
mkdir -p "$work/bin" "$work/home"
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
# check WHAT COMMAND...: PASS when COMMAND succeeds.
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
is() { [ "$1" = "$2" ]; }
yes() { [ "$1" = yes ]; }

cat >"$work/bin/kscreen-doctor" <<'EOF'
#!/bin/bash
# $STUB_SCREENS, when set, is a file with the whole output to print (check 7).
if [ -n "${STUB_SCREENS:-}" ]; then
  cat "$STUB_SCREENS"
  exit 0
fi
# Two outputs, the first one disabled: the fit takes the first enabled one (1440x900 at 4/3).
cat <<'OUT'
Output: 1 HDMI-A-1
	disabled
	Geometry: 0,0 1920x1080
	Scale: 1
Output: 2 eDP-1
	enabled
	connected
	Geometry: 0,0 1440x900
	Scale: 1.33333
	Rotation: 1
OUT
EOF
cat >"$work/bin/ffprobe" <<'EOF'
#!/bin/bash
# ffprobe -v error [-select_streams v:0] -show_entries ENTRIES -of csv=p=0 FILE
entries="" file=""
while [ $# -gt 0 ]; do
  case $1 in
    -show_entries) entries=$2; shift 2 ;;
    -v|-select_streams|-of) shift 2 ;;
    *) file=$1; shift ;;
  esac
done
case $entries in
  stream=avg_frame_rate) echo "${STUB_FPS:-30/1}" ;;
  stream=codec_name,width,height) echo "h264,3840,2160" ;;
  stream=width,height)
    sed -n 's/^fake video //p' "$file"
    # $STUB_PROBE_MORE: more output after the size, a moment later (check 8).
    if [ -n "${STUB_PROBE_MORE:-}" ]; then
      sleep 0.3
      for _ in $(seq 1 200); do echo "side data"; done
    fi
    # $STUB_PROBE_FAIL: the size, then an error status (check 8).
    [ -z "${STUB_PROBE_FAIL:-}" ] || exit 1 ;;
  format=duration) grep -q '^fake video ' "$file" && echo "12.5" || echo "N/A" ;;
esac
EOF
cat >"$work/bin/ffmpeg" <<'EOF'
#!/bin/bash
# The arguments go to $STUB_LOG, one call per line; the last argument is the output.
if [ "${1:-}" = -hide_banner ] && [ "${2:-}" = -encoders ]; then
  echo " V....D libx264              libx264 H.264 / AVC"
  exit 0
fi
printf '%s\n' "$*" >>"$STUB_LOG"
out=${!#}
size=$(printf '%s\n' "$*" | sed -n 's/.*scale=\([0-9]*\):\([0-9]*\):.*/\1,\2/p')
if [ -n "${STUB_FAIL:-}" ]; then
  echo "partial" >"$out"
  echo "Error while decoding stream #0:0" >&2
  exit 1
fi
if [ -n "${STUB_SLEEP:-}" ]; then
  echo "$$" >"$STUB_PIDFILE"
  echo "partial" >"$out"
  sleep "$STUB_SLEEP" &
  wait
fi
echo "fake video $size" >"$out"
EOF
chmod +x "$work/bin/"*

run() {
  # run DIR ARGS...: the command in DIR, output to $work/out, status to $work/rc
  local dir=$1; shift
  (cd "$dir" && HOME=$work/home XDG_CACHE_HOME=$work/home/.cache PATH=$work/bin:$PATH \
     STUB_LOG=$work/ffmpeg.log bash "$TOOL" fit "$@") >"$work/out" 2>&1
  echo $? >"$work/rc"
}
fitted() { sed -n 's/^\(already \)\{0,1\}fitted: *//p' "$work/out" | tail -1; }
cache=$work/home/.cache/plasmafusion/wallpapers
calls() { [ -f "$work/ffmpeg.log" ] && wc -l <"$work/ffmpeg.log" || echo 0; }

# 1. a fit, then the cache
mkdir -p "$work/a" "$work/b"
printf 'clip A' >"$work/a/clip.mp4"
printf 'clip B' >"$work/b/clip.mp4"
touch -d '2026-11-01 12:00:00' "$work/a/clip.mp4" "$work/b/clip.mp4"
run "$work/a" clip.mp4
first=$(fitted)
check "a fit succeeds" is "$(cat "$work/rc")" 0
in_cache=no
[ -f "$first" ] && [[ $first == "$cache/"* ]] && in_cache=yes
check "the fitted file is in the cache ($first)" yes "$in_cache"
check "it is fitted to the first enabled output's device pixels, 1920x1200" grep -qx "fake video 1920,1200" "$first"
before=$(calls)
run "$work/a" clip.mp4
check "a second fit of the same file reuses it" grep -qxF "already fitted: $first" "$work/out"
check "and encodes nothing" is "$(calls)" "$before"

# 2. same name, size and time, another directory, another file
run "$work/b" clip.mp4
second=$(fitted)
distinct=no
[ -n "$second" ] && [ "$second" != "$first" ] && distinct=yes
check "a different file of the same name, size and time is not taken for the first" yes "$distinct"
check "it is encoded" test "$(calls)" -gt "$before"

# 3. frame rates
rate() { STUB_FPS=$1 run "$work/a" clip.mp4; tail -1 "$work/ffmpeg.log" | sed -n 's/.*,fps=\([0-9/]*\) .*/\1/p'; }
rm -rf "$cache"
for pair in 30000/1001=30000/1001 24000/1001=24000/1001 120/1=60 25/1=25 0/0=30; do
  rm -rf "$cache"
  got=$(rate "${pair%=*}")
  check "a source at ${pair%=*} fps is fitted at ${pair#*=} (got $got)" is "$got" "${pair#*=}"
done

# 4. names
for name in "John's clip.mp4" "x');d.writeConfig('Marker','yes');('.mp4" 'a "b" \c.mp4' $'line\nbreak.mp4'; do
  printf 'odd' >"$work/a/$name"
  run "$work/a" "$name"
  got=$(fitted)
  done_ok=no
  [ "$(cat "$work/rc")" = 0 ] && [ -f "$got" ] && done_ok=yes
  check "fitting $(printf '%q' "$name") succeeds" yes "$done_ok"
  base=$(basename "$got")
  plain=no
  [[ $base =~ ^[A-Za-z0-9._-]+$ ]] && plain=yes
  check "its fitted name is plain ($(printf '%q' "$base"))" yes "$plain"
done

# 5. stopped while encoding
rm -rf "$cache" "$work/ffmpeg.pid"
(cd "$work/a" && HOME=$work/home XDG_CACHE_HOME=$work/home/.cache PATH=$work/bin:$PATH STUB_LOG=$work/ffmpeg.log \
   STUB_SLEEP=30 STUB_PIDFILE=$work/ffmpeg.pid exec bash "$TOOL" fit clip.mp4) >"$work/out" 2>&1 &
tool=$!
for _ in $(seq 1 100); do [ -s "$work/ffmpeg.pid" ] && break; sleep 0.05; done
enc=$(cat "$work/ffmpeg.pid" 2>/dev/null)
kill -TERM "$tool"
for _ in $(seq 1 60); do kill -0 "$tool" 2>/dev/null || break; sleep 0.05; done
wait "$tool" 2>/dev/null
stopped=yes
kill -0 "$tool" 2>/dev/null && stopped=no
check "the command stops on SIGTERM" yes "$stopped"
alive=no
[ -n "$enc" ] && kill -0 "$enc" 2>/dev/null && alive=yes
check "the encoder (pid ${enc:-?}) is stopped with it" is "$alive" no
[ "$alive" = yes ] && kill -KILL "$enc" 2>/dev/null
left=$(find "$cache" -type f 2>/dev/null | wc -l)
check "no unfinished file is left in the cache ($left)" is "$left" 0

# 6. an encoder that fails
rm -rf "$cache"
STUB_FAIL=1 run "$work/a" clip.mp4
check "a failing encoder fails the command" test "$(cat "$work/rc")" != 0
left=$(find "$cache" -type f 2>/dev/null | wc -l)
check "and leaves no file in the cache ($left)" is "$left" 0

# 7. rotated outputs. The geometries are those kscreen-doctor printed in a Plasma 6.8.4 session
# for a 1920x1200 output turned with `kscreen-doctor output.N.rotation.R` (Rotation is libkscreen's
# enum: 1 none, 2 left, 4 inverted, 8 right), here at 4/3 as on the ThinkPad's panel.
for case in "2 left 900x1440 1200,1920" "4 inverted 1440x900 1920,1200" "8 right 900x1440 1200,1920" \
            "1 none 1440x900 1920,1200"; do
  read -r rot name geometry want <<<"$case"
  printf 'Output: 1 eDP-1\n\tenabled\n\tconnected\n\tGeometry: 0,0 %s\n\tScale: 1.33333\n\tRotation: %s\n' \
    "$geometry" "$rot" >"$work/screens"
  rm -rf "$cache"
  STUB_SCREENS=$work/screens run "$work/a" clip.mp4
  got=$(sed -n 's/^fake video //p' "$(fitted)" 2>/dev/null)
  check "an output rotated $name (geometry $geometry) is fitted at $want (got ${got:-nothing})" is "$got" "$want"
done

# 8. the check of the fitted copy reads all of ffprobe's output
rm -rf "$cache"
STUB_PROBE_MORE=1 run "$work/a" clip.mp4
check "a fit whose check reads more ffprobe output than the size line succeeds ($(tail -1 "$work/out"))" \
  is "$(cat "$work/rc")" 0
rm -rf "$cache"
STUB_PROBE_FAIL=1 run "$work/a" clip.mp4
check "a check whose ffprobe prints the size and then fails rejects the copy" test "$(cat "$work/rc")" != 0
left=$(find "$cache" -type f 2>/dev/null | wc -l)
check "and leaves no file in the cache ($left)" is "$left" 0

echo "wallpaper-video-unit: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
