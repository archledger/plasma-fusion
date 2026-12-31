# Foundation: colour schemes, fonts, wallpapers, Konsole, Kate/KWrite, GTK

Status 2026-09-29: built, parse-checked, contrast-checked and tested in virtual sessions on the
ThinkPad (dark and light, on its own and inside the whole Plasma Fusion desktop), then reviewed
and fixed in a second pass (see "Review" at the end). Evidence:
the foundation build run of 2026-09-29 (the maintainer's records; review: `review-*.png`).

## What this part builds

`tools/build.d/10-foundation.sh` (about 95 s with every wallpaper size; `PF_WALLPAPER_SIZES=quick`
renders only three sizes for test builds, about 15 s). Output is byte-identical between runs (checked: two builds, 122 files,
same SHA-256).

| Source | Installed at (in the HOME tree) |
|---|---|
| `packages/color-schemes/PlasmaFusionDark.colors`, `PlasmaFusionLight.colors`, `PlasmaFusionHighContrast.colors` | `.local/share/color-schemes/` |
| `generators/fonts/60-plasma-fusion-fallback.conf` (Noto fallbacks, GAPS G28) | `.config/fontconfig/conf.d/` |
| `fonts/manrope/static/*.ttf`, `fonts/spacegrotesk/static/*.ttf` (built from the variable sources by `generators/fonts/make_static.py`) + both `OFL.txt` | `.local/share/fonts/plasma-fusion/` (`OFL-Manrope.txt`, `OFL-SpaceGrotesk.txt`) |
| `generators/wallpapers/gen_wallpapers.py wallpapers` | `.local/share/wallpapers/PlasmaFusion/` (Dusk Ridge: `contents/images/` light, `contents/images_dark/` dark) and `.local/share/wallpapers/PlasmaFusion-<Name>/` for Aurora, CoralBay, DesertNoon, Ember, Glacier, Lagoon, Meadow, NightGrid, PineFog, PlumHills, SlateRain |
| `generators/wallpapers/gen_wallpapers.py backgrounds` | `.local/share/plasma-fusion/backgrounds/dusk-ridge-dark-{dimmed,blurred,login,splash}.png` |
| `packages/konsole/PlasmaFusionDark.colorscheme`, `PlasmaFusionLight.colorscheme`, `Plasma Fusion.profile` | `.local/share/konsole/` |
| `packages/ktexteditor/Plasma Fusion Dark.theme`, `Plasma Fusion Light.theme` | `.local/share/org.kde.syntax-highlighting/themes/` |
| `packages/gtk/gtk.css`, `packages/gtk/gtk-3.0/plasma-fusion.css`, `packages/gtk/gtk-4.0/plasma-fusion.css` | `.config/gtk-3.0/{gtk.css,plasma-fusion.css}`, `.config/gtk-4.0/{gtk.css,plasma-fusion.css}` |

Other files: `packages/color-schemes/check_contrast.py` (contrast checker, run by the build),
`packages/gtk/check_css.py` (GTK's own CSS parser, run by the build when PyGObject is installed;
it unsets `DISPLAY`/`WAYLAND_DISPLAY` and opens no window), `packages/gtk/tests/check_luxury_css.py`
(verifies GTK 3 and GTK 4 shading stops, sculpted corners, dual-shadow elevation, focus rings,
cubic-Bezier transitions without `@media` blocks, and WCAG contrast), `generators/wallpapers/svg/` (the 39 SVG
sources: every scene at 16:10, 16:9 and portrait; the build fails when they differ from what the
generator writes, `gen_wallpapers.py svg generators/wallpapers/svg` rewrites them) and
`generators/wallpapers/tests/` (virtual-session test tooling, not installed).

Build dependencies: Python 3 with Pillow and PySide6 (QtSvg renders the wallpapers with full
anti-aliasing, offscreen). No network, no absolute paths.

## Applying it

Everything is per user and needs no root. The Global Theme part names these ids in its
`contents/defaults`; the commands below apply them one by one (all verified in virtual sessions).

### Colour schemes

```
plasma-apply-colorscheme PlasmaFusionDark        # or PlasmaFusionLight
```
Global Theme: `[kdeglobals][General] ColorScheme=PlasmaFusionDark` / `PlasmaFusionLight`.
Leave kdeglobals `[General] AccentColor` unset (and `accentColorFromWallpaper=false`): with an
accent Plasma replaces the Selection fill by the accent at 70 % over the view colour and may switch
light-mode selected text to black. The wallpaper package still carries
`X-KDE-PlasmaImageWallpaper-AccentColor {"Light":"#2F6FDF","Dark":"#2F6FDF"}` for people who pick
"From wallpaper".

### Fonts

Install (done by the build into the HOME tree) and refresh fontconfig: `fc-cache -f
~/.local/share/fonts`. `tools/build.d/10-foundation.sh` ships one static TTF per weight (Manrope
ExtraLight 200 to ExtraBold 800, Space Grotesk Light 300 to Bold 700 including a static SemiBold
600, generated from the variable sources by `generators/fonts/make_static.py`), so fontconfig and
Qt resolve every weight directly from its own static face. kdeglobals, Qt 6.11 `QFont::toString`
form (checked with PySide6 6.11.2 `QFont.fromString`/`toString` round trip, and in the Fonts page
of System Settings in the virtual session):

| Group / key | Value | Size |
|---|---|---|
| `[General] font` | `Manrope,9.75,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0` | 13 px |
| `[General] menuFont` | `Manrope,9.75,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0` | 13 px |
| `[General] toolBarFont` | `Manrope,9.75,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0` | 13 px |
| `[General] smallestReadableFont` | `Manrope,9,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0` | 12 px |
| `[General] fixed` | `Noto Sans Mono,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0` | Fedora default |
| `[WM] activeFont` | `Manrope,10.5,-1,5,600,0,0,0,0,0,0,0,0,0,0,1,,0,0` | 14 px SemiBold |

Write them with `kwriteconfig6 --notify --file kdeglobals --group General --key font '…'`; with
`--notify` kde-gtk-config also moves GTK to Manrope (`gtk-font-name=Manrope, 10`). The Global Themes
intentionally omit fonts (and cursors) from `contents/defaults` so automatic dark/light switching
never overwrites a user's font choices; `tools/device/fusion-config.sh` writes these Manrope keys
once instead. Space Grotesk is not a KDE font role: QML sets it where the boards use it (clock,
splash greeting, lock clock, big headings).

Weights and synthetic bold. Because `tools/build.d/10-foundation.sh` installs static per-weight
files (`fonts/manrope/static/*.ttf` covering weights 200–800, `Font.ExtraLight` through
`Font.ExtraBold`, and `fonts/spacegrotesk/static/*.ttf` covering weights 300–700, `Font.Light`
through `Font.Bold`, including a static `SpaceGrotesk-SemiBold.ttf` for weight 600), standard
`font.weight` values within each family's shipped range resolve directly to the exact static face
(Space Grotesk ships up to 700 Bold and has no 800 ExtraBold face). Do not use `font.variableAxes`
on the shipped static files (static fonts ignore variation axes and fall back to Regular; see
[polish.md](polish.md), "Heavy or light bold text").

Historically, when the variable `*[wght].ttf` files were installed directly, Space Grotesk 2.000
lacked a 600 SemiBold instance and Qt 6.11.2 applied synthetic emboldening on top of named
Bold/ExtraBold instances below 64 px (+38 % ink for 700, +33 % for 800;
`review-bold-synthetic.png`). Switching to static per-weight files resolved both issues because
each file carries its real OS/2 weight, so Qt no longer synthesises bold for them. `QT_NO_SYNTHESIZED_BOLD=1` is therefore **not**
needed and **not** exported by `fusion-config.sh` (exporting it would also disable synthetic bold
for fallback fonts that lack a bold face, such as some CJK fonts; see [polish.md](polish.md),
item 61). If KWin started before the static fonts were installed (on a first live install), one
log-out and log-in clears the stale font cache.

### Wallpapers

```
plasma-apply-wallpaperimage ~/.local/share/wallpapers/PlasmaFusion
```
Global Theme: `[Wallpaper] Image=PlasmaFusion`. With the image unset or set to the package without a
URL fragment the picture follows the Plasma style's darkness (verified: Breeze following Fusion Dark
shows `images_dark/`, Fusion Light shows `images/`). Sizes in every package: 1920x1200, 2560x1600,
3840x2400 (16:10), 1920x1080, 2560x1440, 3840x2160 (16:9), 2560x1080, 3440x1440 (21:9), 5120x1440
(32:9), 3000x2000, 2256x1504 (3:2), 2048x1536 (4:3), 1280x1024 (5:4), 1200x1920 (10:16, the X13 Yoga
in tablet mode) and 1080x1920, 1440x2560, 2160x3840 (9:16); Plasma picks the image closest in aspect
ratio, then width (`packagefinder.cpp distance()`), so no screen shape gets a cropped picture. The ThinkPad panel (1920x1200 physical) gets the exact
board scene.

#### Ambient wallpaper

`org.plasmafusion.ambient` is an optional wallpaper package: it draws the same Dusk Ridge scene, plays
one settle when the desktop appears — at login, when the session unlocks, and when the picture changes
— and then keeps the scene slowly alive, unless asked not to.

Its Motion setting has three values. **Always** (the default) drifts the scene continuously: a pan of
up to 2 % of the width and 1.2 % of the height over about sixteen seconds and a breath of 2 % over
about fourteen, stepped once per composited frame (`FrameAnimation`), with no decoder and no shader.
**Only when the desktop appears** plays the settle and then stays still. **Still** does neither.

The drift pauses while nobody can see it or the machine should save power: on battery power (UPower's
system state), while the session is locked, and while a maximized or full-screen window covers the
desktop of that screen (on the current virtual desktop and activity, not minimized; "Show desktop"
counts as uncovered). KWin keeps repainting a covered desktop. Measured on the ThinkPad (plasmashell
CPU over 6 s, three runs, 1920x1200 at 60 Hz, mains power): before the pause the drift cost
11.0-12.7 % of a core visible and 9.8-11.0 % under a maximized Kate, a 1080p30 video 17.8-19.2 % and
16.7-17.8 %; with it both cost 0.0-0.2 % under the window, the static wallpaper's floor, and resume
when it goes. A wallpaper has no
containment API, so `CoverWatch.qml` reads the task manager's window list for the screen Qt reports
for the wallpaper's own view, with the system card's rule; it is loaded through a Loader, so without
the task manager module the wallpaper only loses the pause. Everything stops with Reduce Motion.

While drifting, the canvas is 5 % larger than the screen so the pan never uncovers an edge. A pause
eases the drift out (pan, breath and margin together, the surface token x 8 with the standard easing)
and ends on exactly the static wallpaper's size, so the at-rest pixels are unchanged; a resume ramps
it back in from rest (x 12) instead of jumping to the margin. A resume during the ease continues
from where it is. With Reduce Motion there is no easing: the drift is at rest at once.

Reduce Motion reaches the drift through Kirigami's units in plasmashell (`Motion.qml`), which
libplasma updates when kdeglobals `[KDE] AnimationDurationFactor` changes and its change
notification (`org.kde.kconfig.notify` `ConfigChanged`) arrives; a write without that notification
reaches the shell only at its next start. `kwriteconfig6 --notify` can lose it: it queues the signal
for Qt D-Bus's own thread and exits, and on a busy machine the process can end before that thread
sends it (docs/parts/testing.md, "Settings switches"). The 0.9.0 release check wrote Reduce Motion
that way while the drift kept the VM's four CPUs busy, and twice the drift went on (#275). Those two
runs had no bus monitor, so for them the cause is inferred from what was reproduced since. In the
Fedora 44 and Debian testing release VMs, such writes made while the drift ran lost 34 of 260
notifications, and one of 13 switches in fresh sessions (8 on Fedora, 5 on Debian) missed, on
Debian. A private session with the VMs' load missed in 5 of 6 sessions. Each of those misses had
kdeglobals written, no notification on the bus and Kirigami's unit in the shell unchanged, and the
drift went on as in the release check; the wallpaper and the shell followed every notification that
arrived. Plasma Fusion's settings module writes Reduce Motion in System Settings' own process
(`PlasmaFusionKcm::applyReduceMotion`, `KConfig::Notify`). That process keeps running, so its queued
signal has time to be sent: an inference from the mechanism, not measured. The session check
`tests/vsession/reduce-motion-sessions.sh` switches Reduce Motion on in fresh private sessions,
about 8 s after an unlock, with the VMs' load, and on a miss records what reached kdeglobals, the
bus, plasmashell's connection, Kirigami's unit and the wallpaper ("Test tooling" below).

A **video** can replace the scene through "Choose video…" (WebM, MP4, MKV, MOV, AVI). It plays
silently — no audio output exists and the audio track is disabled — loops, draws over the scene and
under a picture of your own. It pauses on battery power, while the session is locked, while a window covers the
desktop, and with Reduce Motion; a paused video keeps its frame on screen (the first frame if it never
played), so the wallpaper stays your video, still. A file that cannot be decoded leaves the scene on screen with no error dialog. Qt
Multimedia is optional: without the module the wallpaper still loads and simply never plays the video.
The shared package recommends it (Fedora `qt6-qtmultimedia`, Debian and Ubuntu
`qml6-module-qtmultimedia`, Arch's optional `qt6-multimedia`), and ffmpeg for the fit command below
(on Fedora the `ffmpeg` and `ffprobe` commands, which `ffmpeg-free` provides; Debian and Ubuntu
`ffmpeg`; Arch's optional `ffmpeg`), so a default install on Fedora, Debian and Ubuntu plays and
fits a video; `tools/tests/packages/` checks those relations. Arch installs optional dependencies
only when asked (`pacman -S --asdeps qt6-multimedia ffmpeg`), and NixOS has no weak dependencies
and the module adds neither, so there the fit command needs `ffmpeg` in the system's packages.

When two or more window frames exactly tile the work area, the wallpaper asks Qt Multimedia
for quarter-speed playback. This slows the clip itself on backends that support rate changes.
The task manager reports geometry but no opacity, so video keeps moving through transparent
windows and gaps. The check accepts flush tiles and the default 8 logical pixel spacing, with
one logical pixel of tolerance for integer frame reporting. If tiles extend behind a
dodging dock, the check includes that extra space so a shorter tile cannot hide a gap.
Overlaps, incomplete layouts, other gaps and Show Desktop leave playback at normal speed.
The existing pause conditions still take precedence.

The wallpaper reads its parent containment's `availableScreenRect` relative to the output
and translates it to the task model's global coordinates. Without that rectangle it skips
the optimization. Moving a window restores normal speed immediately. After 150 ms without
geometry changes, `CoverWatch.qml` divides the area at window edges and rejects overlapping
frames. It checks gaps across rows first and then down columns, and repeats in reverse order.
Each region can match either order, so staggered splits can meet at the same seam and a tall
tile can face two neighbors with different rounded gaps. When both splits are offset at one
crossing, the check uses the four facing frame gaps and requires the seams to intersect.
This includes the short ends of a crossing where the splits shift in opposite directions.
It only tracks geometry while video is allowed. `ambient_test.py` exercises
the layout changes and playback policy offscreen; decoder cost needs a session measurement.

A wallpaper never needs more pixels or frames than the screen has, and the decoder's cost follows the
file, not the screen. Measured on the ThinkPad: 1080p30 costs about 15 % of a core, 4K60 about 52 %,
and the owner's 8K60 clip needs 145 % and cannot keep up. Use

```
plasma-fusion wallpaper-video fit FILE
```

to fit a clip to the current screen before choosing it: it writes a silent copy at the output's device
size (1920x1200 here) and at the clip's own frame rate, capped at 60 fps (a fractional NTSC rate such as
29.97 is kept; the output's refresh rate is not read, so a clip is never raised to it), into
`~/.cache/plasmafusion/wallpapers/`, prints its path, and never touches the original. The size is the
first enabled output's (or `--width` and `--height`), as `kscreen-doctor -o` prints its geometry
times its scale: a rotated screen is already portrait there (1200x1920 for this panel turned left or
right), so the copy is portrait too; with several screens the settings action below
sets that one fitted copy on every desktop, so a second screen of another size gets it scaled and
cropped by the wallpaper. The same action is in System Settings > Plasma Fusion > "Fit a video to
this screen": it opens the file dialog, runs the fit and points the wallpaper at the result. The fit
runs in the background with the page busy (System Settings stays usable; a fit is stopped after 30
minutes), and leaving the page stops it: the tool stops its encoder and removes the unfinished copy. It refuses when the file cannot be decoded locally, and it verifies
what it wrote — an encoder can exit successfully having produced nothing: ffprobe must succeed on
the copy and name the screen's size among its lines (its whole answer is read before the size is
looked for), and the copy must last longer than half a second; otherwise the copy is removed and the
command fails.

Codec support is the distribution's, not Fusion's. On Fedora 44 with stock packages, H.264 decodes in
software through openh264, so it works but costs CPU; HEVC does not decode at all, and ffmpeg-free
cannot decode every H.264 profile, which is what the fit command reports rather than hides. Fusion
never installs codecs or changes the session's media backend. It follows the Plasma style's light or dark variant, so at rest
it is the same picture as the static wallpaper on 16:10, 16:9 and portrait screens; the package
carries those three variants only, so 21:9, 32:9, 3:2, 4:3 and 5:4 screens get the nearest variant
cropped, not the static package's dedicated art for that shape.

Its settings page offers the Plasma Fusion scene or an image file of the user's own. Stills of any
size are cropped to fill the screen (a portrait photo on a landscape panel loses its top and bottom,
never stretched); an animated GIF shows its first frame only, and a video file is not accepted — it
falls back to the scene, because moving pictures are the settle's job, not a player's. The choice is the
wallpaper's `Image` key, which `FusionBackdrop` already reads through `org.kde.PlasmaShell.wallpaper`,
so the launcher sheet and the Notification Centre show the same picture. A picture that cannot be
loaded falls back to the packaged scene rather than an empty desktop. The page's choices (picture, video,
motion) take effect on Apply, like every wallpaper's: they are the page's `cfg_Image`, `cfg_Video` and
`cfg_Motion`, which Plasma's dialog writes to the wallpaper chosen in it. A page that wrote the running
wallpaper's configuration lost them when the desktop was switched to this wallpaper in the same
dialog, because the running one was still the previous plugin.

The settle takes its duration and easing from `Motion.qml`, so Plasma's animation speed reaches it and
it does not run when animations are off, nor with **Still** (choosing Still during a settle ends it at
rest). The unlock trigger is `org.freedesktop.ScreenSaver`'s `ActiveChanged`; if a session never
delivers it, the wallpaper still settles on load and on a picture change. The signal only reports
changes, so the wallpaper also asks `GetActive` when it starts and whenever the screen saver appears
on the bus: a shell restarted while the session is locked used to keep playing the video behind the
lock screen (6.3-7.6 % of a core on the ThinkPad, against 0.0 % for a shell locked after it started).
An answer that arrives after a newer `ActiveChanged`, or after the name changed owner, is dropped: a
screen saver that gives up the name can still answer late, and its state is no longer the session's
(`ambient_test.py` 6c plays that old owner in a second process).
Applying the Fusion layout still sets the desktop to `org.kde.image`, so the ambient wallpaper
is chosen deliberately and a layout reset returns to the static image. Removing Plasma Fusion (or a
per-user copy of the package) while the ambient wallpaper is selected leaves the desktop black until
another wallpaper is chosen: Plasma keeps pointing at a package that is no longer there.

How the scene is made: `scene_svg()` writes the Main.dc.html SVG (sky #141a2e, bands at y 180/340,
sun r150 at 1010,360 with the r212 orbit ring at 18 %, four ridges) and MainLight.dc.html for the
light variant. Other aspect ratios extend or crop the scene instead of stretching it: 16:9 shows 80
board units more on each side (ridges continue along their outer slopes, the lower sky band is carried
down behind them); 21:9 and 32:9 continue the ridges mirrored at the board edges (a straight
continuation ran them off the bottom on one side and into the sky on the other); 3:2, 4:3 and 5:4
show the full scene height with the sides cropped around the centre, so the sun keeps its size
relative to the screen height and the lightest ridge stays under the dock; portrait is a 1000-unit crop with the sun at 55 % width and 58 % height, more
sky above and the front ridge filling the lowest 8 %. The palette packages use the thumbnail
palettes of Main.dc.html (background, sun, near ridge, front ridge); the missing sky, bands and
ridges are mixed from them with weights that reproduce the board's own Dusk Ridge scenes from their
palettes to within a few units per channel.

Pixel check against the board renders (1440x900 render vs `desktop-dark-1`/`desktop-light-1`, areas
without windows): mean absolute difference 1.1 to 4.7 per channel (the rest is window shadow in the
render).

Startup backgrounds (3840x2400, `.local/share/plasma-fusion/backgrounds/`), each the board's CSS
reproduced (blur in premultiplied float32 alpha over a transparent surround, `scale(1.08)` about
the centre, with deterministic ±0.5 LSB TPDF dithering before 8-bit quantization on blurred
backgrounds to eliminate dark-blue gradient banding on 10-bit OLED panels; verified by
`generators/wallpapers/tests/backgrounds_test.py`):

| File | Board | Recipe | Mean diff vs render |
|---|---|---|---|
| `dusk-ridge-dark-dimmed.png` | Lock.dc.html | wallpaper under rgba(8,10,22,.22) | ≤ 2.5 |
| `dusk-ridge-dark-blurred.png` | Login.dc.html without its veil | blur 20 px, scale 1.08, over #0f1428 (no top band, no ring) | — |
| `dusk-ridge-dark-login.png` | Login.dc.html | the blurred one under rgba(8,11,24,.5) | ≤ 0.8 |
| `dusk-ridge-dark-splash.png` | Splash.dc.html | blur 26 px, scale 1.08, 28 % over #0b0e1b (no bands, no ring) | ≤ 1.6 |

### Konsole

```
kwriteconfig6 --file konsolerc --group "Desktop Entry" --key DefaultProfile "Plasma Fusion.profile"
```
The profile uses `PlasmaFusionDark` in both Global Themes, as the Light boards also draw the terminal
dark (OverviewLight, TabsSnap). `PlasmaFusionLight` is there for people who want a light terminal
(`konsole --profile "Plasma Fusion" -p ColorScheme=PlasmaFusionLight` to try it). Font: Noto Sans
Mono 11 pt (Fedora's `fc-match monospace`; Space Grotesk is not monospaced), block cursor, 14 px
margin, 2 px extra line spacing, bold text uses the bright colours.

The board's teal prompt appears with any prompt that uses cyan (ANSI 6 = #3cc4b0); Fedora's default
bash prompt has no colour and this part does not change shell files. A prompt like the board's:
`PS1='\[\e[36m\]\w $\[\e[0m\] '` in `~/.bashrc`.

### Kate and KWrite

```
kwriteconfig6 --file kwriterc --group "KTextEditor Renderer" --key "Auto Color Theme Selection" false
kwriteconfig6 --file kwriterc --group "KTextEditor Renderer" --key "Color Theme" "Plasma Fusion Dark"
# the same two keys in katerc for Kate
```
KTextEditor's automatic choice only knows Breeze Light/Dark, so the theme must be set explicitly.
Recommended: "Plasma Fusion Dark" under both Global Themes, like the dark code window on the Light
boards; "Plasma Fusion Light" is the light alternative.

### GTK

`~/.config/gtk-3.0/gtk.css` and `~/.config/gtk-4.0/gtk.css` contain only

```
@import 'colors.css';
@import 'plasma-fusion.css';
```

How this switches with the colour scheme: kde-gtk-config (kded module `gtkconfig`) rewrites
`colors.css` (named colours such as `@theme_selected_bg_color_breeze`) on every colour-scheme
change, and its `addImportStatementsToGtkCssUserFile()` keeps the existing `gtk.css` untouched as
long as it contains `@import 'colors.css';` (otherwise it appends that line). `plasma-fusion.css`
takes every colour from those named colours (`alpha()`, `mix()`, `shade()` of them), so one file
serves Fusion Dark and Fusion Light and follows a later scheme change. Verified in the virtual
sessions: after `plasma-apply-colorscheme` the file kept both imports and `colors.css` held the
Fusion values.

What the CSS does (`design/boards/Controls.dc.html` and [`packages/style-cpp/`](style-cpp.md)):
- GTK 3 (Breeze GTK theme): `10 px` corners on text/image/toggle buttons, combo boxes, entries
  and spin buttons (preserving `spinbutton` step buttons, `button:link`/`.link`, `.titlebutton`,
  and squaring the joined edges of linked groups); `6 px` check boxes; `8 px` tooltips; sculpted
  vertical gradient shading with `1 px` inner top specular highlight (`inset 0 1px 0`) and contact
  drop shadow on secondary buttons, primary (`suggested-action`, `#3271DF` to `#2864CC`) and
  destructive (`destructive-action`, `#D3424A` to `#BA3038`) buttons, and active switch tracks (with
  depressed `inset 0 1px 3px` shadow on `:active`, flat rest/hover/active preservation inside
  `headerbar`, and inline `spinbutton`/link buttons left unsculpted); menus and pop-overs `14 px`
  with `6 px` padding, top specular rims, dual ambient (`0 18px 44px`) plus contact (`0 3px 10px`)
  shadow elevation, `32 px` items (`menuitem` and `modelbutton`) with `8 px` corners, transparent
  hover borders, and a soft accent hover (`#5b9dff` at `16 %`, accent-tinted text), separators
  inset `8 px`; white switch and slider knobs; switch "on" track, slider fill and progress fill in
  the accent (disabled controls keep Breeze's look); keyboard focus ring `2 px solid` in the focus
  colour with a `2 px` gap (`outline-offset: 2px`); subtle inner depth shadow on entries, plus focus
  colour border and `3 px` soft ring on focus; and `cubic-bezier(0.22, 1, 0.36, 1)` CSS
  transitions (`100 ms` on buttons, entries, focus rings, and menu items; `150 ms` on switches,
  check/radio indicators, and scrollbar sliders) honoring GTK's native `gtk-enable-animations`
  without web `@media` rules.
- GTK 4 / libadwaita: the libadwaita palette (`accent_bg_color`, `accent_fg_color`,
  `accent_color`, `window_bg_color`, `window_fg_color`, `view_bg_color`, `view_fg_color`,
  `headerbar_*`, `sidebar_*`, `secondary_sidebar_*`, `card_*`, `dialog_*`, `popover_*`,
  `thumbnail_*`, `destructive_*`, `error_*`, `success_color`, `warning_color`) as named colours and
  as the matching `--*-color` variables at user priority, so GNOME apps get the exact `#2F6FDF`
  accent (not the nearest of libadwaita's nine accents) and the Fusion surfaces; `10 px` sculpted
  corners on buttons, entries, dropdowns, and spin buttons (preserving `.circular`, `.pill`,
  `.flat`, `.osd`, `.linked` inner seams and Breeze `border-style` rules without `border`
  shorthands, flat `headerbar` buttons, `windowcontrols button`, `menubutton` variants, `spinbutton`
  step buttons, and `button:link`/`.link`); matching vertical shading, top specular highlights,
  contact shadows, and `:active` depression on secondary, primary, and destructive buttons (plus
  `menubutton.suggested-action`/`.destructive-action`) and checked switches; white `switch slider`
  and `scale slider` knobs; `14 px` `popover > contents` floating elevation (top specular hairline
  plus dual ambient + contact shadows) with `8 px` `modelbutton` items and soft accent hover;
  `2 px solid` `:focus-visible` focus rings (`outline-offset: 2px`); and matching `100 ms` /
  `150 ms` `cubic-bezier(0.22, 1, 0.36, 1)` CSS transitions honoring `gtk-enable-animations`. Plain
  GTK 4 applications drawn with Breeze get the same sculpted controls and accent fills as GTK 3.

Rules for applying it to an existing HOME: if `gtk.css` exists and has other lines, append
`@import 'plasma-fusion.css';` after its `@import 'colors.css';` instead of replacing the file, and
back the file up first. To switch it off, delete that import line. Flatpak GTK apps only see it with
`flatpak override --user --filesystem=xdg-config/gtk-3.0:ro --filesystem=xdg-config/gtk-4.0:ro`.

## Colour scheme mapping

Sources: Colors.dc.html (every text/background pair) and Controls.dc.html; derived values are
marked (d). Accent fill #2F6FDF in both.

| Set | Dark: background / alternate / text / secondary | Light: background / alternate / text / secondary |
|---|---|---|
| Window | #1b2031 / #181c2b / #e8ebf4 / #a3abc2 | #ffffff / #f5f6fa / #141827 / #4d546a |
| View | #1f2540 / #232a47 (d, Controls menu) / #e8ebf4 / #a3abc2 | #ffffff / #f5f6fa (d) / #141827 / #4d546a |
| Button | #262d4c / #28395a (d) / #e8ebf4 / #a3abc2 | #eef0f5 / #e6eefb (d) / #141827 / #4d546a |
| Selection | #2f6fdf / #28395a (soft row) / #ffffff / #dbe7ff (d) | #2f6fdf / #e6eefb (soft row) / #ffffff / #dbe7ff (d) |
| Tooltip | #0c0f1c / #141827 (d) / #e8ebf4 / #a3abc2 | #1b2031 / #222840 (d) / #ffffff / #a3abc2 |
| Complementary | #1a1f33 / #141a2e (d) / #e8ebf4 / #a3abc2 | #f7f8fb / #eef0f5 (d) / #141827 / #5b6278 |
| Header (title bar) | #222840 / #1b2031 (d) / #e8ebf4 / #a3abc2 | #eceff6 / #f5f6fa (d) / #141827 / #4d546a |
| Header, inactive | #1f2536 / #1b2031 (d) / #8891aa / #6f7892 (d) | #f1f3f8 / #f5f6fa (d) / #646b80 / #7c8396 (d) |

Shared roles, dark / light: link and active #8ab8ff / #2359c4, visited #c3a6ff / #6b3fb5, negative
#ff8a8f / #b3262e, neutral #f5c08c / #8f4f12, positive #7fd99c / #23703b, DecorationFocus (focus
ring) #8ab8ff / #2f6fdf, DecorationHover #5b9dff in both (the base of every soft accent tint on the
shell boards, and the quick-settings slider fill). The Tooltip set in Light uses the dark palette's
accents (it is a dark surface). Selection keeps white text and pale status tints.

Other keys:
- `[WM]` copies the Header colours (blend = foreground), dark #222840/#e8ebf4 and #1f2536/#8891aa,
  light #eceff6/#141827 and #f1f3f8/#646b80. KWin's decoration palette reads the Header groups.
- `[General] TintFactor=0`: since Plasma 6.7.0 applying a scheme without a TintFactor key writes the
  Window colours into `[Colors:Header][Inactive]`; with the key the scheme's own inactive title-bar
  colours pass through a tint of factor 0. Verified in kdeglobals after `plasma-apply-colorscheme`:
  exactly 31,37,54 / 136,145,170 (dark) and 241,243,248 / 100,107,128 (light).
- `[ColorEffects:Disabled]`: fade the text towards the background (`ContrastAmount` 0.53 dark, 0.59
  light) plus a 10 % darkening in dark, chosen so the disabled text hits the board's contrast
  (3.7:1 dark, 2.6:1 light; estimated `#757986` and `#9fa0a6` with KColorScheme's algorithm).
  `[ColorEffects:Inactive]` as Breeze (disabled). The applicator copies nine keys per group and
  writes an empty value for a missing one; `[ColorEffects:Disabled]` has eight of them plus
  `Enable=true` and, like Breeze, no `ChangeSelectionColor`, which KColorScheme reads only for the
  Inactive group, so the empty value it leaves in kdeglobals has no effect.
- `[KDE] contrast=4`, `frameContrast` 0.13 (dark: mix(window, text) ≈ the board's white 12 % edge) and
  0.14 (light: exactly the board's rgba(20,24,39,.14) border).

## Contrast (WCAG 2), `packages/color-schemes/check_contrast.py --markdown`

The build runs the checker and stops if a board colour is missing from the scheme, a ratio differs
from the board's figure by more than 0.1, or a pair falls below its minimum.

#### PlasmaFusionDark: board pairs

| Role | KDE section | Scheme fg / bg | Ratio | Board | Minimum | Result |
|---|---|---|---:|---:|---:|---|
| Text | Window · ForegroundNormal | `#e8ebf4` / `#1b2031` | 13.6:1 | 13.6:1 | 4.5 | pass |
| Secondary text | Window · ForegroundInactive | `#a3abc2` / `#1b2031` | 7.1:1 | 7.1:1 | 4.5 | pass |
| Disabled text | Window · disabled effect | `#757986` / `#1b2031` | 3.7:1 | 3.7:1 | - | exempt (estimate; board #6f7892 3.7:1) |
| Alternate background | Window · BackgroundAlternate | `#e8ebf4` / `#181c2b` | 14.2:1 | 14.2:1 | 4.5 | pass |
| Fields and lists | View · BackgroundNormal | `#e8ebf4` / `#1f2540` | 12.6:1 | 12.6:1 | 4.5 | pass |
| Link | View · ForegroundLink | `#8ab8ff` / `#1f2540` | 7.4:1 | 7.4:1 | 4.5 | pass |
| Visited link | View · ForegroundVisited | `#c3a6ff` / `#1f2540` | 7.3:1 | 7.3:1 | 4.5 | pass |
| Button | Button · BackgroundNormal | `#e8ebf4` / `#262d4c` | 11.3:1 | 11.3:1 | 4.5 | pass |
| Button, hover | Button · hover fill (style) | `#e8ebf4` / `#2d355a` | 10.0:1 | 10.0:1 | 4.5 | pass |
| Selected, focused | Selection · BackgroundNormal | `#ffffff` / `#2f6fdf` | 4.7:1 | 4.7:1 | 4.5 | pass |
| Selected row, soft | Selection · BackgroundAlternate | `#cfe0ff` / `#28395a` | 8.6:1 | 8.6:1 | 4.5 | pass |
| Focus ring | Button · DecorationFocus | `#8ab8ff` / `#1b2031` | 8.0:1 | 8.0:1 | 3.0 | pass |
| Positive | Window · ForegroundPositive | `#7fd99c` / `#1b2031` | 9.5:1 | 9.5:1 | 4.5 | pass |
| Neutral / warning | Window · ForegroundNeutral | `#f5c08c` / `#1b2031` | 9.9:1 | 9.9:1 | 4.5 | pass |
| Negative | Window · ForegroundNegative | `#ff8a8f` / `#1b2031` | 7.2:1 | 7.2:1 | 4.5 | pass |
| Destructive fill | Button · negative fill (style) | `#ffffff` / `#c93a42` | 5.0:1 | 5.0:1 | 4.5 | pass |
| Title bar, active | Header · BackgroundNormal | `#e8ebf4` / `#222840` | 12.2:1 | 12.2:1 | 4.5 | pass |
| Title bar, inactive | Header · Inactive | `#8891aa` / `#1f2536` | 4.9:1 | 4.9:1 | 4.5 | pass |
| Shell panels | Complementary · BackgroundNormal | `#e8ebf4` / `#1a1f33` | 13.7:1 | 13.7:1 | 4.5 | pass |
| Shell secondary | Complementary · ForegroundInactive | `#a3abc2` / `#1a1f33` | 7.1:1 | 7.1:1 | 4.5 | pass |
| Tooltip | Tooltip · BackgroundNormal | `#e8ebf4` / `#0c0f1c` | 16.0:1 | 16.0:1 | 4.5 | pass |

#### PlasmaFusionDark: every role on its own background

| Set | Background | Fg Normal | Fg Inactive | Fg Active | Fg Link | Fg Visited | Fg Negative | Fg Neutral | Fg Positive | Deco Focus | Deco Hover |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Window | `#1b2031` | 13.6 | 7.1 | 8.0 | 8.0 | 7.9 | 7.2 | 9.9 | 9.5 | 8.0 | 5.9 |
| View | `#1f2540` | 12.6 | 6.6 | 7.4 | 7.4 | 7.3 | 6.6 | 9.2 | 8.8 | 7.4 | 5.5 |
| Button | `#262d4c` | 11.3 | 5.9 | 6.6 | 6.6 | 6.5 | 5.9 | 8.2 | 7.9 | 6.6 | 4.9 |
| Selection | `#2f6fdf` | 4.7 | 3.8 | 4.7 | 4.7 | 4.0 | 3.6 | 4.0 | 4.1 | 2.3 | 1.7 |
| Tooltip | `#0c0f1c` | 16.0 | 8.3 | 9.4 | 9.4 | 9.3 | 8.4 | 11.6 | 11.2 | 9.4 | 7.0 |
| Complementary | `#1a1f33` | 13.7 | 7.1 | 8.1 | 8.1 | 7.9 | 7.2 | 9.9 | 9.6 | 8.1 | 6.0 |
| Header | `#222840` | 12.2 | 6.3 | 7.2 | 7.2 | 7.1 | 6.4 | 8.9 | 8.5 | 7.2 | 5.3 |
| Header Inactive | `#1f2536` | 4.9 | 3.5 | 7.5 | 7.5 | 7.4 | 6.7 | 9.3 | 8.9 | 7.5 | 5.6 |

Soft selection row (board: 20 % #5b9dff accent over the window colour) = `#28395a`; `#cfe0ff` text on it 8.6:1; Window text on it 9.7:1.

#### PlasmaFusionLight: board pairs

| Role | KDE section | Scheme fg / bg | Ratio | Board | Minimum | Result |
|---|---|---|---:|---:|---:|---|
| Text | Window · ForegroundNormal | `#141827` / `#ffffff` | 17.7:1 | 17.7:1 | 4.5 | pass |
| Secondary text | Window · ForegroundInactive | `#4d546a` / `#ffffff` | 7.5:1 | 7.5:1 | 4.5 | pass |
| Disabled text | Window · disabled effect | `#9fa0a6` / `#ffffff` | 2.6:1 | 2.6:1 | - | exempt (estimate; board #9aa0b2 2.6:1) |
| Alternate background | Window · BackgroundAlternate | `#141827` / `#f5f6fa` | 16.3:1 | 16.3:1 | 4.5 | pass |
| Fields and lists | View · BackgroundNormal | `#141827` / `#ffffff` | 17.7:1 | 17.7:1 | 4.5 | pass |
| Link | View · ForegroundLink | `#2359c4` / `#ffffff` | 6.4:1 | 6.4:1 | 4.5 | pass |
| Visited link | View · ForegroundVisited | `#6b3fb5` / `#ffffff` | 7.0:1 | 7.0:1 | 4.5 | pass |
| Button | Button · BackgroundNormal | `#141827` / `#eef0f5` | 15.5:1 | 15.5:1 | 4.5 | pass |
| Button, hover | Button · hover fill (style) | `#141827` / `#e4e7ef` | 14.3:1 | 14.3:1 | 4.5 | pass |
| Selected, focused | Selection · BackgroundNormal | `#ffffff` / `#2f6fdf` | 4.7:1 | 4.7:1 | 4.5 | pass |
| Selected row, soft | Selection · BackgroundAlternate | `#1d4fb0` / `#e6eefb` | 6.4:1 | 6.4:1 | 4.5 | pass |
| Focus ring | Button · DecorationFocus | `#2f6fdf` / `#ffffff` | 4.7:1 | 4.7:1 | 3.0 | pass |
| Positive | Window · ForegroundPositive | `#23703b` / `#ffffff` | 6.1:1 | 6.1:1 | 4.5 | pass |
| Neutral / warning | Window · ForegroundNeutral | `#8f4f12` / `#ffffff` | 6.4:1 | 6.4:1 | 4.5 | pass |
| Negative | Window · ForegroundNegative | `#b3262e` / `#ffffff` | 6.5:1 | 6.5:1 | 4.5 | pass |
| Destructive fill | Button · negative fill (style) | `#ffffff` / `#c93a42` | 5.0:1 | 5.0:1 | 4.5 | pass |
| Title bar, active | Header · BackgroundNormal | `#141827` / `#eceff6` | 15.3:1 | 15.3:1 | 4.5 | pass |
| Title bar, inactive | Header · Inactive | `#646b80` / `#f1f3f8` | 4.8:1 | 4.8:1 | 4.5 | pass |
| Shell panels | Complementary · BackgroundNormal | `#141827` / `#f7f8fb` | 16.6:1 | 16.6:1 | 4.5 | pass |
| Shell secondary | Complementary · ForegroundInactive | `#5b6278` / `#f7f8fb` | 5.7:1 | 5.7:1 | 4.5 | pass |
| Tooltip | Tooltip · BackgroundNormal | `#ffffff` / `#1b2031` | 16.2:1 | 16.2:1 | 4.5 | pass |

#### PlasmaFusionLight: every role on its own background

| Set | Background | Fg Normal | Fg Inactive | Fg Active | Fg Link | Fg Visited | Fg Negative | Fg Neutral | Fg Positive | Deco Focus | Deco Hover |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Window | `#ffffff` | 17.7 | 7.5 | 6.4 | 6.4 | 7.0 | 6.5 | 6.4 | 6.1 | 4.7 | 2.7 |
| View | `#ffffff` | 17.7 | 7.5 | 6.4 | 6.4 | 7.0 | 6.5 | 6.4 | 6.1 | 4.7 | 2.7 |
| Button | `#eef0f5` | 15.5 | 6.6 | 5.6 | 5.6 | 6.1 | 5.7 | 5.6 | 5.3 | 4.1 | 2.4 |
| Selection | `#2f6fdf` | 4.7 | 3.8 | 4.7 | 4.7 | 4.0 | 3.6 | 4.0 | 4.1 | 1.0 | 1.7 |
| Tooltip | `#1b2031` | 16.2 | 7.1 | 8.0 | 8.0 | 7.9 | 7.2 | 9.9 | 9.5 | 8.0 | 5.9 |
| Complementary | `#f7f8fb` | 16.6 | 5.7 | 6.0 | 6.0 | 6.6 | 6.1 | 6.0 | 5.7 | 4.4 | 2.6 |
| Header | `#eceff6` | 15.3 | 6.5 | 5.5 | 5.5 | 6.1 | 5.6 | 5.5 | 5.3 | 4.1 | 2.4 |
| Header Inactive | `#f1f3f8` | 4.8 | 3.4 | 5.7 | 5.7 | 6.3 | 5.9 | 5.7 | 5.5 | 4.2 | 2.5 |

Soft selection row (board: 12 % #2f6fdf accent over the window colour) = `#e6eefb`; `#1d4fb0` text on it 6.4:1; Window text on it 15.1:1.

Minimums used: text roles 4.5:1; the focus colour 3:1; no minimum for the hover colour (a hover cue,
the control is identifiable without it) and for the secondary roles on the accent fill (3.6 to 4.1:1,
pale status tints on #2F6FDF); the inactive title bar's secondary text 3:1 (3.5 dark, 3.4 light).

### Terminal and editor colours

| Konsole Dark on `#0f1320` | normal | ratio | bright | ratio |
|---|---|---:|---|---:|
| foreground | `#cdd3e4` | 12.4 | `#f2f4f8` | 16.8 |
| 0 black | `#262d4c` | 1.4 | `#5d6680` | 3.2 |
| 1 red | `#ec5f67` | 5.6 | `#ff8a8f` | 8.2 |
| 2 green | `#3aa65b` | 6.0 | `#7fd99c` | 10.9 |
| 3 yellow | `#f2a65a` | 9.1 | `#f2c38a` | 11.4 |
| 4 blue | `#5b9dff` | 6.8 | `#8ab8ff` | 9.2 |
| 5 magenta | `#9b7bf0` | 5.7 | `#c3a6ff` | 9.0 |
| 6 cyan | `#3cc4b0` | 8.6 | `#72dcca` | 11.3 |
| 7 white | `#cdd3e4` | 12.4 | `#ffffff` | 18.5 |

Faint text (`\e[2m`, the board's grey progress lines) is `#8f98b3` (6.4:1); faint colours are each
colour 40 % towards the background. Black is the card colour and meant for backgrounds.

| Konsole Light on `#ffffff` | normal | ratio | bright | ratio |
|---|---|---:|---|---:|
| foreground | `#141827` | 17.7 | `#0b0e1b` | 19.2 |
| 0 black | `#141827` | 17.7 | `#4d546a` | 7.5 |
| 1 red | `#b3262e` | 6.5 | `#c93a42` | 5.0 |
| 2 green | `#23703b` | 6.1 | `#27803f` | 4.9 |
| 3 yellow | `#8f4f12` | 6.4 | `#a65e17` | 5.0 |
| 4 blue | `#2359c4` | 6.4 | `#2f6fdf` | 4.7 |
| 5 magenta | `#6b3fb5` | 7.0 | `#7b5cd6` | 4.8 |
| 6 cyan | `#0e7c6f` | 5.1 | `#0f8274` | 4.7 |
| 7 white | `#6f7892` | 4.4 | `#9aa0b2` | 2.6 |

KTextEditor Dark (background `#161a26`, gutter `#121520`, the Overview board's code window):
Normal `#cdd3e4` 11.6; Keyword and ControlFlow (bold) `#9b7bf0` 5.4; Function, DataType, Import,
QML types (Others) `#8ab8ff` 8.6; Attribute and Variable `#3cc4b0` 8.0; String `#f2a65a` 8.6;
numbers and constants `#f07fa8` 6.9; Comment (italic) `#7a84a0` 4.7; Preprocessor `#c3a6ff` 8.4;
Error `#ff8a8f` 7.7; selection #28395a (the soft row), current line #1b2031.

KTextEditor Light (background `#ffffff`): Normal `#141827` 17.7; Keyword `#6b3fb5` 7.0; Function,
DataType, Others `#2359c4` 6.4; Attribute `#0e7c6f` 5.1; String `#a4550a` 5.4; numbers
`#b8336a` 5.6; Comment `#656d85` 5.1; Preprocessor `#7b5cd6` 4.8; Error `#b3262e` 6.5; selection
#d6e3f8, current line #f5f6fa.

## Verification

Offline:
- `python3 packages/color-schemes/check_contrast.py` (every board pair and role, see above);
  `kreadconfig6 --file …/PlasmaFusionDark.colors --group Colors:Header --group Inactive --key
  BackgroundNormal` parses the files.
- `QFont.fromString`/`toString` round trip of every font string (PySide6 6.11.2 = system Qt).
- `XDG_DATA_HOME=… ksyntaxhighlighter6 --list-themes` lists both themes; `-f html --theme …`
  renders with their colours.
- `packages/gtk/check_css.py 3.0|4.0 …` (GTK 3.24.52 and 4.22.5 parsers; a deliberate error is
  reported, the shipped files parse clean) and `python3 packages/gtk/tests/check_luxury_css.py`
  (CSS specificity cascade resolution for header bars, window controls, menu buttons, spin buttons,
  link buttons, and `.linked` groups; GTK 3 live `GtkStyleContext` check; Stage 2 visual stops,
  sculpted corners, dual-shadow elevation, focus rings, cubic-Bezier transitions without `@media`,
  and WCAG >= 4.5:1 contrast across Dark, Light, and High Contrast).
- Wallpapers: pixel comparison with the board renders (see above); `gen_wallpapers.py check-svg`;
  reproducible build (two runs, identical SHA-256).

Virtual sessions on the ThinkPad (`tools/vsession/remote.sh`, names `fd-1` to `fd-9`; final evidence from `fd-6`/`fd-8` (dark), `fd-7` (light) and `fd-9` (integrated); seed from
`generators/wallpapers/tests/make-seed.sh`):
- `scenario-dark.sh` / `scenario-light.sh`: fonts written with `kwriteconfig6`, each followed by
  `pfv_notify` (docs/parts/testing.md; these runs used `kwriteconfig6 --notify`, replaced in #295
  because it can lose the notification),
  `plasma-apply-colorscheme`, `plasma-apply-wallpaperimage`, plasmashell restarted with
  `QT_FORCE_STDERR_LOGGING=1`, then System Settings (Colours and Fonts pages), Dolphin on a folder
  of the 12 wallpapers, Konsole with the profile, KWrite with the theme, a GTK 3 and a libadwaita
  test window (buttons, fields, checks, switches, slider, progress, menus, keyboard focus), the
  logout greeter (`--windowed`) and the stock lock screen (`kscreenlocker_greet --testing`).
  Results: header-inactive values as above; `colors.css` written with the Fusion values and
  `gtk.css` kept; `gtk-font-name=Manrope, 10`; fontconfig lists Manrope and Space Grotesk with all
  named instances; no GTK CSS parser warnings; no QML/plasmashell messages from this part (it
  ships no QML; the logs only show the virtual session's missing kdeconnect/PipeWire/a11y bus).
- `scenario-integrated.sh` (seed `make-seed.sh --all`): every part built, applied with
  `tools/device/fusion-config.sh` (dark, then `--light`); the scheme, fonts and wallpaper come in
  through the Global Theme; Konsole opens with the default profile set in konsolerc.

Screenshots (`…/2026-09-29-build/foundation/`): `sbs-desktop-{dark,light}.png` (board Main vs
System Settings on the wallpaper), `sbs-controls-gtk-{dark,light}.png` (Controls board vs GTK 3 and
libadwaita), `sbs-konsole.png`, `sbs-kwrite.png`, `wallpapers-contact-sheet.png` (all packages,
aspect ratios and startup backgrounds), `session-dark/`, `session-light/` (every scenario shot),
`integrated/` (whole desktop), `logs/` (kdeglobals inactive header values, GTK state, fc-list).

## Deviations from the boards

- Board values that are not colour-scheme roles are drawn by the application style, not by this
  part: the button hover/pressed fills (#2d355a/#212846, #e4e7ef/#d9dde8), the soft selected-row
  text (#cfe0ff/#1d4fb0) and the destructive fill #C93A42 (KDE has no role; the GTK CSS hard-codes
  it, Breeze has no destructive button).
- Fusion Light Window is #ffffff (Colors board). The boards draw sidebars in the Window alternate
  colour (#f5f6fa, dark #181c2b); Breeze/Kirigami draw sidebars in the Window or View colour, so they
  are white in Light and #1b2031/#1f2540 in Dark. The Controls board's page colour #f6f7fa is a
  board background, not the scheme's.
- DecorationHover is #5b9dff in both schemes. The Colors board labels its "Button, hover" row
  (#2d355a dark, #e4e7ef light) "Button · DecorationHover", but in KDE that role is not a fill: Breeze
  draws it as the hover outline of buttons, fields, check boxes and tabs, Kirigami as the list hover
  tint, Breeze GTK as the pressed/hover tint, and the quick-settings slider reads it. With #2d355a
  (1.1:1 against the #262d4c button) every hover cue would vanish, so the row's fill is recorded as a
  style value (`check_contrast.py` lists it as "hover fill (style)") and the role keeps the accent
  tint that every shell board uses for hover and soft selection. In Light (research draft: #2f6fdf)
  it is 2.7:1 on white, acceptable for a hover cue. The same holds for the "Selected row, soft" row
  (board label "Selection · tinted"), kept as Selection BackgroundAlternate.
- Complementary follows the board in Light (#f7f8fb, text #141827, secondary #5b6278). Consequences
  (verified): background-less desktop applets get dark text on the wallpaper (right on the light
  Dusk Ridge; custom desktop cards must use `StandardBackground` anyway); the stock lock screen
  (`LockScreenUi.qml`) shows dark text on its wallpaper; the Breeze logout screen, which a Global
  Theme without its own `contents/logout/` falls back to, draws Complementary text on black at 85 %
  and becomes unreadable in Fusion Light (`session-light/light-10-logout.png`). Kicker's dashboard
  and the plasma-login greeter (after "Apply Plasma Settings") also use Complementary. The Global
  Theme part now ships its own `contents/logout/` whose veil takes the Complementary background, so
  the Light log-out screen is readable (review run, `review-light-logout.png`); the lock-screen shell
  sets its own colours.
- Switch/slider/progress geometry in GTK 3 stays Breeze's (16 px slider knob, 4 px trough) where
  the board has a 20 px knob and a 6 px track; only their colours follow the board.
- GTK font size: kde-gtk-config writes whole points, `Manrope, 10` (13.3 px) for the 9.75 pt font.
- GTK geometry stays the toolkit's where overriding is fragile: Breeze GTK 3 keeps its box tabs
  and switch track shape, libadwaita keeps its filled entries, `.pill`/`.circular` overrides, and
  flat header bars, and both toolkits keep their native switch/slider/progress dimensions. Corners
  of menus/pop-overs (`14 px`), fields and raised buttons (`10 px`), focus rings (`2 px solid`,
  `2 px` offset), sculpted vertical shading and specular rims on buttons and checked switch tracks,
  menu elevation, knobs, CSS transitions (`100 ms`/`150 ms` `cubic-bezier(0.22, 1, 0.36, 1)`), and
  the palette are aligned with `Controls.dc.html` and `style-cpp`.
- Konsole's teal prompt needs a coloured shell prompt (not set by this part); the ANSI palette maps
  cyan to #3cc4b0 and bold yellow to the board's #f2c38a warning colour.
- KTextEditor has no automatic Fusion theme selection (it only switches between Breeze Light and
  Dark); the theme is set explicitly (see Applying).
- Palette packages other than Dusk Ridge exist in one variant each (the board gives one palette per
  picture); their sky bands and middle ridges are derived colours.

## Needs from other parts

- **Device setup (lead, `tools/device/fusion-config.sh` and `fusion-restore.sh`)** — **closed:**
  shipping static per-weight font files in `tools/build.d/10-foundation.sh` eliminated Qt
  synthetic bold on Manrope and Space Grotesk, so `QT_NO_SYNTHESIZED_BOLD=1` is not needed and is
  not exported (see Fonts above and [polish.md](polish.md), item 61).
- **Global Theme / device setup (lookandfeel, `tools/device/fusion-config.sh`)** — all done by
  that part as of the review (checked in the integrated review runs `rfd-1`/`rfd-2`):
  - own `contents/logout/` readable in Light (done);
  - `konsolerc [Desktop Entry] DefaultProfile=Plasma Fusion.profile` and `katerc`/`kwriterc`
    `[KTextEditor Renderer] Auto Color Theme Selection=false`, `Color Theme=Plasma Fusion Dark`
    (done; kreadconfig6 in the session);
  - `gtk.css` backed up and merged (the seed's own rule was kept and `@import 'plasma-fusion.css';`
    added; done);
  - kdeglobals `[General] AccentColor` left unset (done);
  - optional: `dusk-ridge-dark-splash.png` is the Splash board background at 1920x1200 if the splash
    wants a ready-made file (not used yet).
- **Lock screen shell (`org.plasmafusion.lockshell`)**: use explicit dark colours from the Lock board
  rather than Kirigami's Complementary set (it is light in Fusion Light; the shell does this);
  `~/.local/share/plasma-fusion/backgrounds/dusk-ridge-dark-dimmed.png` is the Lock board background.
  **Closed:** shipping the static `SpaceGrotesk-SemiBold.ttf` file resolved `Font.DemiBold` on
  `BigClock.qml`, `SmallClock.qml`, and `UserHeader.qml` without `font.variableAxes` (see
  [polish.md](polish.md), item 62).
- **Login screen (phase 2, root)**: install the fonts system-wide (`/usr/local/share/fonts/plasma-fusion`
  or an RPM) and use `dusk-ridge-dark-login.png` as the greeter wallpaper (blur and veil included).
- **Plasma style, quick settings**: the values they asked for hold: Tooltip 12,15,28 / 27,32,49 with
  light text, Selection 47,111,223, DecorationFocus 138,184,255 / 47,111,223, DecorationHover
  91,157,255 (now in both schemes).

## Test tooling (not installed)

`generators/wallpapers/tests/`: `make-seed.sh [--all] SEED`, `scenario-dark.sh`,
`scenario-light.sh`, `scenario-common.sh`, `scenario-integrated.sh`, the GTK 3 and libadwaita test
windows (`gtk3-controls.py`, `adw-controls.py`, PyGObject on the ThinkPad), `demo.sh` and
`sample.qml` (Konsole and KWrite content), `sbs.py DARK_OUT LIGHT_OUT EVIDENCE_DIR` and
`sheet.py STAGE OUT.png` for the comparison images.

`packages/wallpapers/org.plasmafusion.ambient/tests/vsession/`: Reduce Motion against the ambient
drift in fresh private sessions (#275).

```sh
packages/wallpapers/org.plasmafusion.ambient/tests/vsession/reduce-motion-sessions.sh \
    [--sessions N] [--package DIR] [--load vm|host] [--cpus LIST] [--writer helper|kwriteconfig6]
```

Each session (`tools/vsession/vsession.sh`, 1920x1200, in one session slot of `build/lead/vslot.sh`
where there is one) gets an empty HOME with an instrumented copy of the built package
(`instrument.py SRC DEST` copies the package into a new directory and changes only the copy: PFDBG
lines for Kirigami's unit, `animate`, `drifting` and a heartbeat; default the stage's package, else
the installed one), plasmashell with `QDBUS_DEBUG=1`, and a stand-in screen saver (`screensaver.py`;
a private session has no greeter). `scenario-reduce-motion.sh` then does what the release check did:
the ambient wallpaper chosen in the running shell, its drift, a lock and an unlock, and about 8 s
later (two sleeps and two screenshots) Reduce Motion switched on by `pfv_anim`, the first change of
the setting in the session. Its checks follow the change through kdeglobals, the bus, plasmashell's
connection, Kirigami's unit (every Kirigami animation in the shell reads it), the wallpaper's state
and the pixels 6 s and 12 s later. `--load vm` (the default) runs each session on four CPUs with
Mesa's software renderer, as the release VMs have it; `--writer kwriteconfig6` writes as the 0.9.0
check did, to see a miss. Results in `build/tests/ambient-reduce-motion/` (`summary.txt`,
`session-N/`); the exit status is 0 when every session passed. A session that dies is reported and
the others still run; a session directory of the same name that the driver did not make is left
alone. `reduce-motion-sessions-test.sh` checks that reporting without a session (a stand-in
`--runner`), and `ambient_test.py` 7 that the instrumentation still applies to the package. Measured
on the test host (Arch, Plasma 6.8.4, Qt 6.12.1, KConfig 6.32, the 0.9.0 package, `--load vm`): with
`--writer kwriteconfig6` 5 of 6 sessions failed, each with no notification on the bus; with the
default writer 15 of 15 passed, the unit following within 0.04 s of the switch.

## Review (2026-09-29, second pass)

An independent review re-read the boards (Colors, Controls, Main/MainLight, Overview, TabsSnap,
Lock/Login/Splash) and the upstream sources the part depends on, rebuilt everything into its own
stage and tested the part inside the whole Plasma Fusion desktop on the ThinkPad (virtual sessions
`rfd-1` dark, `rfd-2` dark then switched to light with `fusion-config.sh --light`). Evidence:
the foundation build run of 2026-09-29 (the maintainer's records): `review-*.png`.

What was checked and held:
- Colour schemes: every group and key of `/usr/share/color-schemes/BreezeDark.colors` is present
  (only the translated `Name[..]` keys are absent); every Colors-board pair matches
  (`check_contrast.py`, 21 pairs per scheme). `colorsapplicator.cpp` (plasma-workspace 6.7.5) was
  read to confirm the `TintFactor=0` behaviour (without the key the inactive title-bar colours are
  replaced by the Window colours; with it and no accent they pass through unchanged, and with a user
  accent the factor 0 still keeps them), the `[WM]` fallback and how `[ColorEffects:*]` keys are
  copied. After the Global Theme applied the scheme, kdeglobals held the Fusion values and
  kde-gtk-config's `colors.css` switched from the dark to the light values on `--light`.
- Fonts: both variable fonts install and resolve; the kdeglobals strings parse in Qt 6.11.2; see
  the two font findings below.
- Wallpapers: the 16:10 images are the board SVG itself (the generator's SVG and the board's own
  SVG rendered by QtSvg at 1920x1200 differ by at most 2 per channel), ridge and sun edges are
  anti-aliased, `metadata.json` matches the stock packages and the accent key matches the parser in
  `mediaproxy.cpp`; Plasma's `packagefinder.cpp` distance picks 1920x1200 for the ThinkPad panel and
  1200x1920 in portrait. The integrated desktops match `desktop-{dark,light}-1` within 2-6 per
  channel in window-free areas.
- Build: `tools/build.sh` with every part into the review stage, rc 0; the foundation output is
  byte-identical between two builds (122 files) and the fixes below changed only the two GTK CSS
  files. KTextEditor themes load (`ksyntaxhighlighter6 --list-themes`), the GTK CSS parses with
  GTK 3.24.52 and 4.22.5, the Konsole profile opens as the default profile, KWrite shows the theme,
  the user's own `gtk.css` rule was kept by the merge, and plasmashell/KWin logs show nothing from
  this part.

Fixed in this pass:
- GTK 3 and Breeze-drawn GTK 4: the switch "on" track, slider fill and progress fill were a pale
  33-50 % tint of DecorationHover (Breeze GTK's recipe) instead of the board's solid #2F6FDF (which
  Breeze for Qt also uses); now solid accent, disabled controls keep Breeze's look
  (`review-gtk-accent-fills.png`, `review-sbs-controls-gtk-{dark,light}.png`).
- GTK slider knob: dark #262d4c in Fusion Dark and light grey in libadwaita dark; now white with a
  soft shadow (and a 1 px edge in GTK 4), as in both columns of the Controls board.
- Documentation: the Space Grotesk weight guidance was wrong (`Font.DemiBold` gives Bold, see
  Fonts); the DecorationHover deviation now says that the board maps its hover fill to that role
  and why the role keeps #5b9dff; the ColorEffects note no longer claims nine keys in both groups;
  "Needs from other parts" reflects what the Global Theme part and the device script now do.

Open (outside this part's files):
- *(Closed after the review: `QT_NO_SYNTHESIZED_BOLD=1` and the lock-screen Space Grotesk 600
  variation-axis workaround were superseded when `tools/build.d/10-foundation.sh` switched to
  static per-weight font files; see [polish.md](polish.md), must-fix 5 and items 61–62.)*
- The virtual session starts kded6 before the Global Theme exists, so kde-gtk-config there does not
  read `~/.config/kdedefaults` and GTK's `settings.ini` keeps Noto Sans and Breeze icons; a real
  login (startplasma sets `XDG_CONFIG_DIRS`) does not have this limit. The first pass verified the
  Manrope GTK font with direct `kwriteconfig6 --notify` writes.
- Unchanged deviations listed above (GTK geometry partial, soft selection is a style matter, one
  variant per palette wallpaper).

Review scratch work ran under `build/rfd/` (git-ignored) because the /tmp quota was full; the
ThinkPad's `/tmp/pfv-rfd-*` were removed afterwards.

## STYLE-1 (2026-09-30)

### Plasma Fusion High Contrast (GAPS G10)

`packages/color-schemes/PlasmaFusionHighContrast.colors` ("Plasma Fusion High Contrast"): black
surfaces (Window, View, Tooltip, Complementary #000000; Button #12141e; title bar #0c0e16), white
text, secondary text #d6dae6, the Fusion blue #8ab8ff for selections (black text on it, 10.4:1) and
links, yellow #ffd23f for keyboard focus so focus never looks like a selection, state colours
#ff9aa0 / #ffd08a / #8fe6a8 (dark variants on the selection fill), disabled text faded 35 % towards
the background (#a6a6a6, 8.6:1), `[KDE] contrast=10` and `frameContrast=0.5` for stronger Breeze
frames, `TintFactor=0` so the inactive title bar keeps its own colours. Every text colour of every
colour set is 7:1 or more on its background (WCAG AAA), focus and hover colours 4.5:1 or more
(`check_contrast.py` checks it; table in the evidence `reports/contrast-report.md`). It is meant
with the Plasma Fusion Dark style and Glass = Solid; the settings module applies both when the
scheme is chosen (KCM-1).

### Fallback fonts (GAPS G28)

`generators/fonts/60-plasma-fusion-fallback.conf`, installed as
`~/.config/fontconfig/conf.d/60-plasma-fusion-fallback.conf` (fusion-config copies every staged
`.config` file and backs it up first). Manrope covers Latin, Cyrillic and Greek; Space Grotesk Latin
and Vietnamese. The file gives both families a weak fallback list (weak, so fontconfig still ranks
fonts that cover the text's language first): Noto Sans, then the Noto family of each script
(Arabic, Hebrew, Devanagari, Bengali, Tamil, Thai, Armenian, Georgian, Ethiopic), then Noto Sans CJK
SC for Han text without a language hint, then the system's sans-serif chain; Space Grotesk falls
back to Manrope first. Chinese, Japanese and Korean pick the regional Noto Sans CJK font by language
(SC for zh-cn/zh-sg, TC for zh-tw, HK for zh-hk, JP, KR). No rendering settings (antialiasing,
hinting) are set here; DEVICE-1 writes those the way the Fonts page does.

Checked on the ThinkPad with the fonts and the file in a sandbox (`fc-match -s FAMILY:lang=L`, first
font that covers the language): Manrope ru/el → Manrope itself; vi → Noto Sans; ar → Noto Sans
Arabic; he → Noto Sans Hebrew; hi → Noto Sans Devanagari; zh-cn → Noto Sans CJK SC; zh-tw → TC; ja →
JP; ko → KR. Space Grotesk ru/el → Manrope, vi → itself, the rest as Manrope. Without the file the
ThinkPad already fell back to Noto (Fedora's defaults), but through the generic chain; the file
makes it explicit and keeps it when other fonts (DejaVu, Vazirmatn, Droid Sans Fallback) are
installed. Qt check on the laptop (`generators/fonts/tests/check_fallback.py`, QTextLayout glyph
runs offscreen, English locale): every sample is drawn by the Fusion family or a Noto family; before
the Noto Sans CJK SC entry, Chinese in an English session came out in Droid Sans Fallback.
`--render` writes the samples in Manrope and Space Grotesk (evidence `offscreen/fonts-fallback-laptop.png`).

### Wallpapers for more screen shapes (ADAPTIVE 5.13, fix 15)

Ten more sizes per package (list in "Wallpapers" above): 21:9, 32:9, 3:2, 4:3, 5:4 and 9:16. The
scene is anchored to the bottom and the horizontal centre: 3:2, 4:3 and 5:4 show the full height
(sun and ridges keep their size relative to the screen height; a nearly square screen shifts the
crop so the sun stays 40 board units from the edge), 21:9 and 32:9 continue the ridges mirrored at
the board edges (up to 90 units past an edge, as for 16:9, they still continue straight, so the
16:10, 16:9 and portrait pictures and the checked-in SVG sources are unchanged). The wallpaper PNGs
grow from 6.5 MB to 14.9 MB in all; a full foundation build takes about 95 s. Checked in private
sessions: 3440x1440 at scale 1 (M08) and 2256x1504 at 1.5 (3:2), dark and light: the lightest ridge
lies under the dock and the whole sun is on screen (evidence `screens/wallpaper-*`).

### Translucent surfaces over the wallpapers (EFFECTS rule 6, BACKLOG S4)

`check_contrast.py --surfaces WALLPAPER_DIR` (run by the build after the wallpapers) composites
every translucent Plasma-style fill (read from the style generator) over the brightest and darkest
KWin-blurred pixel of the surface's screen region in every shipped wallpaper (1920x1200 images;
blur as a Gaussian of 24 device px), and the surfaces that can sit over windows (pop-ups,
launcher, OSD, notifications, tooltips) also over white and black; every surface's no-blur and
opaque fallbacks over white and black. Text and secondary text need 4.5:1, the focus ring 3:1.
Required: each style over the wallpapers of its own polarity (Plasma shows `images_dark/` with a dark
scheme; the palette scenes are either dark or light) and every transient surface over everything.
Result: all required checks pass after one change: the light dock's fill alpha is 0.72 instead of
the board's 0.70, so the accent-coloured active-app pill keeps 3:1 over Pine Fog's front ridge
(2.95:1 at 0.70). Reported, not required: the bars and the desktop cards over a wallpaper of the
other polarity (for example Fusion Dark over Meadow or Glacier) fall to 1.7-4.0:1 for secondary text
and focus; that combination needs the Reduced or Solid glass level (the settings module's Glass
switch). The table is in the evidence (`reports/contrast-report.md`).
