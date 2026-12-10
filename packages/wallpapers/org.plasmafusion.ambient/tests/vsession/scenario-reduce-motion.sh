# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck shell=bash
#
# Reduce Motion stops the ambient wallpaper's drift, in one fresh private session (issue #275), in
# the order and with the timing of the release check that saw it keep drifting: the ambient
# wallpaper chosen in the running shell, its drift, a lock and an unlock (a stand-in
# org.freedesktop.ScreenSaver: a private session runs KWin with --no-lockscreen and has no greeter),
# then, about 8 s after the unlock (two sleeps and two screenshots), Reduce Motion switched on as
# the first change of the setting in the session: kdeglobals [KDE] AnimationDurationFactor=0 with
# its change notification, written by pfv_anim (or, when ~/pf-ambient/writer says kwriteconfig6,
# by kwriteconfig6 --notify as that release check wrote it).
# The HOME comes from reduce-motion-sessions.sh: an instrumented copy of the wallpaper (PFDBG
# lines, instrument.py), plasmashell started with QDBUS_DEBUG=1 (its D-Bus traffic in
# plasmashell.log), the stand-in in ~/pf-ambient. checks.txt follows the change across each
# boundary: written to kdeglobals, the notification on the bus (monitor.txt), received by
# plasmashell's connection, Kirigami's unit in the shell (every Kirigami animation in the shell
# reads it), the wallpaper's animate and drifting, and the pixels 6 s and 12 s after the switch
# (at rest, as the release check judged).
# Run: reduce-motion-sessions.sh (it seeds each session); 1920x1200, 180 s.
export OUT
# Not errexit: a failed check or tool is recorded and the later boundaries are still looked at,
# which is the evidence a miss needs.
set -uo pipefail
CHK=$OUT/checks.txt
PLOG=$OUT/plasmashell.log
pass() { echo "PASS $*" >>"$CHK"; }
fail() { echo "FAIL $*" >>"$CHK"; }
check() { local what=$1; shift; if "$@"; then pass "$what"; else fail "$what"; fi; }
T() { echo "$(date +%s.%N) $*" >>"$OUT/timeline.log"; }
js() {
  busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s "$1" \
    >>"$OUT/js.log" 2>&1
}
# Only ever the stand-in: saver is called after the stand-in said it owns the name (below).
saver() {
  busctl --user call org.freedesktop.ScreenSaver /ScreenSaver org.freedesktop.ScreenSaver \
    SetActive b "$1" >/dev/null
}
# The wallpaper's PFDBG lines logged at or after epoch time T: "SECONDS-AFTER-T WORDS...".
pfdbg_after() {
  awk -v t="$1" '{
    for (i = 1; i < NF; i++) if ($i == "PFDBG") {
      if ($(i + 1) / 1000 >= t) {
        printf "%.3f", $(i + 1) / 1000 - t
        for (j = i + 2; j <= NF; j++) printf " %s", $j
        print ""
      }
      break
    } }' "$PLOG"
}
# The share of pixels that differ between two screenshots in the middle of the desktop (no bar,
# no dock): the release check's box, 260,160 1400x760 at 1920x1200.
differ() {
  python3 - "$OUT/$1.png" "$OUT/$2.png" <<'EOF'
import sys
from PIL import Image, ImageChops
a, b = (Image.open(p).convert("RGB") for p in sys.argv[1:3])
w, h = a.size
box = (round(w * 260 / 1920), round(h * 160 / 1200), round(w * 1660 / 1920), round(h * 920 / 1200))
d = ImageChops.difference(a.crop(box), b.crop(box)).convert("L")
d = d.point(lambda v: 255 if v > 8 else 0)
print("%.4f" % (d.histogram()[255] / (d.width * d.height)))
EOF
}
moving() {
  shot "$1-a"; sleep 3; shot "$1-b"
  differ "$1-a" "$1-b" 2>>"$OUT/errors.log" || echo na
}
# A share above 0.002 moves; below 0.0005 is at rest. A comparison that could not be made ("na")
# is evidence of neither.
moves() { awk -v d="$1" 'BEGIN { exit !(d ~ /^[0-9.]+$/ && d > 0.002) }'; }
at_rest() { awk -v d="$1" 'BEGIN { exit !(d ~ /^[0-9.]+$/ && d < 0.0005) }'; }

T start
dbus-monitor --session "type='signal',interface='org.kde.kconfig.notify'" \
  "type='signal',interface='org.freedesktop.ScreenSaver'" >"$OUT/monitor.txt" 2>&1 &
monitor=$!
python3 "$HOME/pf-ambient/screensaver.py" >"$OUT/screensaver.log" 2>&1 &
for _ in $(seq 1 60); do
  busctl --user status org.kde.plasmashell >/dev/null 2>&1 && break
  sleep 0.5
done
# The stand-in prints this line once it owns the name; it exits when another process holds it.
up='stand-in screen saver on the bus'
for _ in $(seq 1 20); do grep -qx "$up" "$OUT/screensaver.log" && break; sleep 0.25; done
if ! grep -qx "$up" "$OUT/screensaver.log"; then
  fail "the stand-in screen saver owns org.freedesktop.ScreenSaver (screensaver.log)"
  kill "$monitor" 2>/dev/null
  return 1
fi
pass "the stand-in screen saver owns org.freedesktop.ScreenSaver"
sleep 4
js 'var ds = desktops(); for (var i = 0; i < ds.length; ++i) { var d = ds[i];
  d.wallpaperPlugin = "org.plasmafusion.ambient";
  d.currentConfigGroup = ["Wallpaper", "org.plasmafusion.ambient", "General"];
  d.writeConfig("Motion", "always"); }'
T wallpaper-set
sleep 8
check "the instrumented ambient wallpaper is on the desktop" \
  grep -aq 'PFDBG [0-9]* wallpaper-created' "$PLOG"
d=$(moving drift)
check "it drifts before the switch ($d of the middle changed in 3 s)" moves "$d"
check "the screen locks (the stand-in's SetActive true)" saver true; T locked
sleep 8
check "and unlocks (SetActive false)" saver false; T unlocked
sleep 1; shot unlock-0; sleep 1; shot unlock-1
sleep 6
writer=$(cat "$HOME/pf-ambient/writer" 2>/dev/null || echo helper)
mon_mark=$(wc -l <"$OUT/monitor.txt")
log_mark=$(wc -l <"$PLOG")
t0=$(date +%s.%N); T "switch ($writer)"
if [ "$writer" = kwriteconfig6 ]; then
  # config-notify-lint: reference begin (--writer kwriteconfig6: the writer that lost it, #275)
  kwriteconfig6 --notify --file kdeglobals --group KDE --key AnimationDurationFactor 0
  # config-notify-lint: reference end
else
  pfv_anim 0
fi
T switched
sleep 6
d=$(moving reduce)
T reduce-measured
sleep 3
d12=$(moving reduce-12s)

# Each boundary, in order.
value=$(kreadconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor)
check "Reduce Motion is written (kdeglobals [KDE] AnimationDurationFactor=$value, by $writer)" \
  [ "$value" = 0 ]
on_bus=$(tail -n +"$((mon_mark + 1))" "$OUT/monitor.txt" |
  grep -c 'path=/kdeglobals; interface=org.kde.kconfig.notify; member=ConfigChanged')
check "its change notification is on the bus ($on_bus)" [ "$on_bus" -ge 1 ]
got=$(tail -n +"$((log_mark + 1))" "$PLOG" |
  grep -ac 'got message (signal):.*path="/kdeglobals", interface="org.kde.kconfig.notify"')
check "plasmashell's D-Bus connection received it ($got)" [ "$got" -ge 1 ]
unit=$(pfdbg_after "$t0" | awk '$2 == "unit" { print $1 " s: unit " $3; exit }')
beat=$(pfdbg_after "$t0" | awk '$2 == "beat"' | tail -n 1)
check "Kirigami's unit in the shell follows it (${unit:-no change; last heartbeat ${beat:-none}})" \
  grep -q 'unit 1$' <<<"$unit"
stopped=$(pfdbg_after "$t0" |
  awk '$2 == "drifting" && $3 == "false" { $1 = $1 " s:"; print; exit }')
check "the wallpaper stops its drift (${stopped:-drifting never went false})" [ -n "$stopped" ]
check "6 s after the switch the drift is at rest ($d of the middle changed in 3 s)" at_rest "$d"
check "12 s after the switch it still is ($d12)" at_rest "$d12"
kill "$monitor" 2>/dev/null
T end
