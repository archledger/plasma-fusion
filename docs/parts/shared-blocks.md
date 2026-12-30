# Shared QML blocks and QML checks (BASE-1)

Work package BASE-1 of the one-pass build plan (section 5 of `PLAN.md` in the decisions of
2026-09-30, the maintainer's records). Every lane builds
its QML on the same blocks for text scale, motion, tablet posture, glass, accent colour and foreign
app icons, and the build checks durations and accessible names.

| File | What it is | Spec |
|---|---|---|
| `packages/common/FusionMetrics.qml` | text scale and pixel grid (see `text-scale.md`); gains `tablet`, and `dpr` now comes from the window | ADAPTIVE 3.1, TABLET 4.1 |
| `packages/common/Motion.qml` | motion tokens from `Kirigami.Units` | EFFECTS 6.1, 7 |
| `packages/common/FusionTablet.qml` | tablet posture from KWin's own D-Bus state | TABLET 3.1 |
| `packages/common/FusionAccent.qml` | accent colours from the colour scheme | decision 3 |
| `packages/common/FusionBackdrop.qml` | the "Tinted" glass material: a cached, blurred wallpaper plus a tint | EFFECTS 3.1, TABLET 4.1 |
| `packages/common/FusionIconTile.qml` | an app icon with a neutral Fusion tile behind icons that have no Fusion tile | ADAPTIVE 5.4, fix 27 |
| `packages/common/FusionShadow.qml` (+ `shaders/fusionshadow.frag`) | the soft drop shadow of a rounded box, one small shader; replaces QtQuick.Effects RectangularShadow | STRESS-1, 2026-10-01 |
| `packages/common/FusionSpecularRim.qml` | curved top-edge specular crescent (`Shape.CurveRenderer`) hugging rounded/circular silhouettes | Stage 1 Luxury UI |
| `packages/common/FusionWheelGuard.qml` | scroll safety: a page scroll passing over a wheel control does not change it | survey U8, 0.5.0 |
| `tools/build-lib/shared-qml.sh` | copies the blocks a package uses into it at build time | |
| `tools/checks/motion-lint.sh` | literal durations, endless loops, animations without a duration | EFFECTS 6.2 |
| `tools/checks/a11y-lint.py` | interactive items without an accessible name | GAPS G25 |
| `tools/checks/id-scope-lint.py` | an id used outside the component that declares it (a ReferenceError at run time) | 0.5.0 |
| `tools/checks/qml-compile.sh` | a QML or JavaScript file the machine's Qt does not compile (the whole file fails to load) | #285 |
| `tools/checks/qmlscan.py` | the small QML scanner the checks use | |
| `tools/checks/tests/` | fixtures and `run.sh`, the checks' self-test | |
| `packages/common/tests/` | `Probe.qml` and `offscreen.sh`, the blocks' offscreen test | |

## How a package gets the blocks

A package never carries its own copy of a block. Its `tools/build.d` script calls

```
bash "$ROOT/tools/build-lib/shared-qml.sh" check   SRC LABEL     # fails if SRC has a file named like a block
bash "$ROOT/tools/build-lib/shared-qml.sh" install SRC DEST      # copies the blocks SRC uses into DEST
```

`install` always copies `FusionMetrics.qml` (as the scripts did before) and every other block that a
`.qml` or `.js` file under SRC uses: an object declaration (`Motion {`), a typed property (`property
FusionTablet tabletState`), a cast (`as FusionAccent`) or the file name in a string
(`"FusionBackdrop.qml"`). Comments and other strings do not count. Blocks that blocks use are added
too. With `FusionIconTile.qml` it also writes `FusionIconNames.js` (below); with `FusionShadow.qml` it
adds `shaders/fusionshadow.frag.qsb` (compiled with qsb when installed, else the repository's copy). `shared-qml.sh list SRC`
prints what a package gets. `check` stops the build when a package has its own file named like a
block (a lane that wants a variant names it differently), and a failed scan stops `install`. The destination is one QML folder of the staged package, the same one as
before: `contents/ui` (top bar, launcher, dock, cards, switcher, snap script), `contents/ui/components`
(quick settings), `contents/lockscreen`, `contents/splash`. A folder that needs the blocks but is not
that folder (for example the snap script's `contents/outline/`) needs a second `install` call in the
owning build script.

`tools/build.d/{60,70,71,72,73,74,80,90}-*.sh` call it (the one-time BASE-1 edit); the new `75-pen.sh`
and `81-kwin-tablet.sh` call it from the start. At HEAD no package uses the new blocks yet, so the
staged tree is byte-identical to the one before, except `FusionMetrics.qml` itself.

## Motion

```
Motion { id: motion }
Behavior on color { enabled: motion.animate; ColorAnimation { duration: motion.hover } }
NumberAnimation { duration: motion.popupIn; easing.type: motion.bezierEasing; easing.bezierCurve: motion.emphasizedCurve }
NumberAnimation { duration: motion.popupOut; easing.type: motion.bezierEasing; easing.bezierCurve: motion.exitCurve }
SequentialAnimation { loops: motion.loops(3); NumberAnimation { duration: motion.pulse } ... }
```

| Token | At factor 1 | Definition | Easing |
|---|---|---|---|
| `press` | 0 | state change in the same frame | |
| `pressScale` | 80 | `shortDuration × 0.8` | `standardEasing` (OutCubic) or `tactileCurve` |
| `hover` | 100 | `shortDuration` | `standardEasing` or `tactileCurve` |
| `toggle` | 150 | `shortDuration × 1.5` | `standardEasing` or `standardCurve` |
| `popupIn` | 200 | `longDuration` | `bezierEasing` (`Easing.Bezier`) with `emphasizedCurve` (`decelerate`) = `[0.16, 1.0, 0.30, 1.0, 1, 1]` |
| `popupOut` | 150 | `longDuration × 0.75` | `exitEasing` (InCubic) or `exitCurve` |
| `surface` | 250 | `longDuration × 1.25` (lock prompt: `scaled(surface, 1.2)` = 300) | `standardEasing` or `emphasizedCurve` |
| `pulse` | 500 | `longDuration × 2.5`, one half of the dock's startup pulse | |
| `max` | 400 | `veryLongDuration`, the upper bound for anything user-triggered | |

Cubic-Bezier curve tokens (`easing.type: motion.bezierEasing`, i.e. `Easing.Bezier`):

| Curve token | 6-element spline | Role |
|---|---|---|
| `standardCurve` | `[0.22, 1.0, 0.36, 1.0, 1, 1]` | crisp launch and settle for switches, tabs, pills, dock zoom, active highlights |
| `emphasizedCurve` (`decelerate`) | `[0.16, 1.0, 0.30, 1.0, 1, 1]` | weighted entrance for popups, launcher card, Quick Settings pages, Dynamic Island expansion |
| `exitCurve` | `[0.40, 0.0, 1.0, 1.0, 1, 1]` | brisk accelerated close when dismissing popups and outgoing sheets |
| `tactileCurve` | `[0.25, 0.9, 0.35, 1.0, 1, 1]` | snappy micro-interactions: hover, `pressScale`, thumb pill-stretch, focus halo entry |

`standardEasing` (`Easing.OutCubic`) and `exitEasing` (`Easing.InCubic`) remain preserved for existing callers.
Test: `packages/common/tests/motion_tokens_test.py` (offscreen PySide6).

`unit` is `Kirigami.Units.longDuration` (200 ms × the user's `AnimationDurationFactor`, at least 1);
`reduced` is `unit <= 1` (exactly factor 0, "Instant"), `animate` is its opposite. When `reduced`, every
token is 0 and `loops(n)` is 0 (the animation does not run); otherwise `loops(n)` is at most 3.
`scaled(token, ratio)` never exceeds `max`. The tokens follow a factor written with `--notify` at once.
Qt's animators (`OpacityAnimator` and the like) do not fire reliably at duration 0 (libplasma
`units.cpp`, QTBUG-39766): gate them with `enabled: motion.animate`, or use `NumberAnimation`.
`Motion` is a `QtObject`; one per component is enough.

## FusionTablet

```
FusionTablet { id: tabletState }                         // one per applet root, KWin script or lock screen
FusionMetrics { id: m; tablet: tabletState.tablet }      // m.touch then follows KWin as well
```

`tablet`, `available` and `fromKWin`. At creation it sends one asynchronous
`org.freedesktop.DBus.Properties.GetAll("org.kde.KWin.TabletModeManager")` to `org.kde.KWin
/org/kde/KWin`, then follows `tabletModeChanged` and `tabletModeAvailableChanged` through a
`SignalWatcher`. Until KWin answers, or without KWin on the bus (offscreen tests, the lock-screen
harness), it follows `Kirigami.Settings`, so `KDE_KIRIGAMI_TABLET_MODE=1` still works. No timer, no
polling. Touch behaviour is still decided per event (`eventPoint.device.type`), never from `tablet`.

Measured (private sessions `ldb-final-43`, `ldb-final-1325`, KWin started with `[Input] TabletMode=on`):
in plasmashell the KWin value arrived 77-98 ms after the widget was created; in a KWin script 8 ms,
while `Kirigami.Settings.tabletMode` there stayed `false` until the third flip (TABLET F3 reproduced).
Three flips (`off`, `on`, `off` with `kwriteconfig6 --notify`) reached plasmashell 12-28 ms after each
write (three runs).

## FusionAccent

```
FusionAccent { id: tint }               // or FusionAccent { id: tint; dark: palette.dark }
color: tint.accent
color: tint.soft(0.28)
```

| Member | Dark scheme default | Light scheme default | Source |
|---|---|---|---|
| `accent` | #5b9dff | #2f6fdf | DecorationHover (dark) / DecorationFocus (light), decision 3 |
| `accentText` | #141827 | #ffffff | white if it reaches 4.5:1 on `accent`, else the better of white and #141827 |
| `fill`, `fillText` | #2f6fdf, #ffffff | #2f6fdf, #ffffff | Selection background and text |
| `hoverAccent` | #5b9dff | #5b9dff | DecorationHover |
| `focusRing` | #8ab8ff | #2f6fdf | DecorationFocus |
| `soft(a)` | `accent` at alpha a | | |
| `schemeAccent` | true while no user accent is set | | |
| `dark` | from the colour set's background; bind it for widgets with their own Dark/Light option | | |

Plasma writes a user accent into DecorationFocus and DecorationHover of every colour group (and a
matching Selection fill), so everything follows. The colours are read from the parent's
`Kirigami.Theme` (`colorSource`, default `parent`): an invisible item's own Kirigami theme is never
filled in when it is the first theme in its branch (libplasma `plasmatheme.cpp` and qqc2-desktop-style
`plasmadesktoptheme.cpp` skip items that are not visible). Measured offscreen before this rule: all
colours black.

Measured live in plasmashell (`ldb-final-43`, `ldb-final-1325`, `ldb-accent-1325`): teal, orange,
back to the scheme's blue, and a switch to Plasma Fusion Light all reached the widget (accent, fill,
ring, text). One Plasma caveat: `plasma-apply-colorscheme --accent-color` (6.7.5) sends Plasma's
"palette changed" signal before it writes kdeglobals, so plasmashell reloads the old colours and shows
the new accent only at the next palette signal (`ldb-accent-1325`: no change for 3.5 s, then within
0.6 s of `dbus-send --session --type=signal /KGlobalSettings org.kde.KGlobalSettings.notifyChange
int32:0 int32:0`). System Settings' Colours page saves first and is not affected. The Fusion settings
module runs that tool, so it needs to send the signal again after the tool exits (handed to KCM-1).

## FusionBackdrop

```
FusionBackdrop {                        // the tablet launcher sheet
    anchors.fill: parent
    followWallpaper: true
    screenNumber: Plasmoid.containment.screen
    dark: tint.dark
    glass: Plasmoid.configuration.glass // "full" | "reduced" | "solid"
}
FusionBackdrop { anchors.fill: parent; sourceItem: wallpaper }   // lock screen, KWin's DesktopBackground
```

The wallpaper at 1/8 of the item's size, blurred once by one `MultiEffect` (`blurEnabled: true`,
`blur: 1.0`, `blurMax` 32, `autoPaddingEnabled: false`) inside a small layer (60 x 45 logical px for a
480 x 360 item; 180 x 113 for 1440 x 900), shown scaled up with linear filtering, plus the tint (dark
rgba(12,15,28,.55), light rgba(236,240,248,.60)). With Glass = Solid, or until a picture has loaded,
only the tint is drawn, at 0.94, and nothing is loaded. Per frame: one textured quad and one
rectangle. The small copy's layer follows the glass level, not the picture's loading: Qt reloads an
Image when the window's device pixel ratio changes, from inside its walk over the window's items,
and a layer switched off there deleted its effect item, a sibling the walk still visited
(plasmashell crashed when the tablet launcher sheet or the Notification Centre opened at a
fractional scale, or the scale changed while one was open; 0.5.0,
`packages/common/tests/backdrop_reload_test.py`, CI step "Backdrop layer while its picture
reloads"). The layer is rebuilt only when the picture, the variant or the size changes; never animate
the item's size.

Sources: `sourceItem` (captured once by a `ShaderEffectSource { live: false }`; call `recapture()`
after the picture changes), `followWallpaper` (plasmashell's `org.kde.PlasmaShell.wallpaper(screen)`,
image plugin key `Image`; while that key is empty, as on a desktop whose wallpaper was never chosen,
the Global Theme's default wallpaper that Plasma itself shows then: kdeglobals [KDE]
`LookAndFeelPackage`, that package's `defaults` [Wallpaper] `Image`, a folder under `wallpapers/`,
read through QtCore's `Settings`; until 0.5.0 the empty key gave only the tint, so Full glass looked
like Solid on such desktops; `packages/common/tests/backdrop_wallpaper_test.py`, CI step "Backdrop
wallpaper, also the Global Theme's default"), or `source` (a file, or a wallpaper package folder: `contents/images_dark/`
in the dark variant when present, else `contents/images/`, and the `WIDTHxHEIGHT` file closest to the
item in device pixels, aspect ratio first). The package folder is listed by a `FolderListModel` that
exists only while it lists (a folder model keeps an inotify instance); a folder model given a folder
that does not exist lists the parent folder (Qt 6.11, measured), so only files inside the asked folder
count.

`wallpaperChanged(uint)` is emitted only by `PlasmaShell.setWallpaper` (System Settings' Wallpaper
page); a desktop script (`plasma-apply-wallpaperimage`, `evaluateScript`) changes the wallpaper without
it. The backdrop therefore also asks again each time it is shown; an unchanged answer reloads nothing.
The D-Bus QML module hands numbers over as typed values (`UINT32` with a `value`), not JavaScript
numbers; compare them through `Number(String(x))`.

Measured (`ldb-final-43`, `ldb-final-1325`): the package lookup picked `images_dark/1280x800.png` for a
480 x 360 widget, `images/…` after the switch to the light scheme; a script change of the wallpaper was
taken at the next show, a `setWallpaper` change at once. Screenshots in the evidence folder. Offscreen
(software renderer) the `MultiEffect` is not drawn at all, so the offscreen test checks the logic and
the private sessions check the picture.

## FusionIconTile

```
FusionIconTile { size: 48; source: model.decoration; iconName: model.iconName }
```

A drop-in for `Kirigami.Icon` in the dock and the launcher. `foreign` (default: the icon name is not a
Fusion app tile) draws the neutral tile, and the icon inside at 42 of 64 units, centred on the 60-unit
base; otherwise the icon is drawn as it is (the Fusion tile is the icon). The tile follows the
AppIcon board's anatomy (64-unit tile, radius 15, 4-unit lip, 9 % sheen on the top 28 units, 1-unit
14 % white edge) with the light board neutral in both variants (base #f4f5f9, lip #d5d9e3, like the
Calendar tile), so full-colour icons keep their contrast; DOCK-2's side-by-side check against the
board decides whether the dark variant wants a darker neutral. No shadow (the dock and launcher put
their shared `RectangularShadow` under it), no layer, no effect: four rectangles, drawn only when
`foreign`.

Only a tile that draws the date creates the two labels, their backgrounds and the timer.
Reusing it for a different app releases the overlay. `calendarDate: true` paints today's month
and day over a calendar app's designed tile (the art's
fixed "SEP" / "28"; the app names and colours of the launcher's AppTile and the dock's TaskItem,
which paint their own and leave it off), rechecked at midnight and whenever the tile is shown
again (a resume from suspend). Every other tile of an app turns it on (the tablet launcher sheet,
the tablet home screen and its drag ghost, the window cards and the app name's icon, the launch
zoom; until 0.5.0 those showed "SEP 28"); `tools/checks/calendar-tile.py` (rule
`calendar-missing`) fails the build for a tile that binds `iconName` without it, and
`packages/common/tests/calendar_date_test.py` (offscreen, CI step "Calendar date on app tiles")
checks the overlay.

`FusionIconNames.js` is generated by `shared-qml.sh` from `generators/icons/names.py` (`APPS`, 245
names at HEAD; STYLE-1's coverage work adds more) with the icon loader's dash fallback
(`google-chrome-canary` finds the `google-chrome` tile). Browser PWA and web-app icon IDs
(`crx_*`, `*-Default`, `*-Profile_*`, and browser-prefixed 32-character CRX or URL-slug `*__*` IDs
for Chrome, Chromium, Brave, Edge, Vivaldi, and their Flatpak IDs) are excluded from dash-stripping
so Chromium and Vivaldi PWAs do not falsely resolve to the generic parent browser tile and instead
keep `foreign: true` (neutral tile around the PWA's own `hicolor` icon when no familiar tile is
present), while exact names and legitimate browser channels (`google-chrome-canary`,
`chromium-freeworld`, `vivaldi-stable`, `vivaldi-snapshot`, `brave-browser-beta`,
`microsoft-edge-beta`) keep dash fallback. Bind `foreign: false` while another icon theme
is active. An icon given as a file path or a `QIcon` without `iconName` counts as foreign.

## FusionShadow (STRESS-1, 2026-10-01)

The soft drop shadow under tiles, knobs and dock icons: an Item that fills the shadowed item, with
`offset`, `blur` (falloff width outside the box, px), `spread` (grows the box, px) and `radius`
(corner radius), plus optional dual-layer contact shadow properties (`contactOffset`,
`contactBlur`, `contactSpread`, `contactColor`, defaulting to transparent so single-layer callers
pay no extra draw pass), drawn by `ShaderEffect` (`shaders/fusionshadow.frag`: the rounded-box
signed distance, alpha 1 inside and `(1 - smoothstep(0, blur, d))^2` outside). Used by the
launcher's AppTile and TabletSheet tiles, the tablet home screen's tiles, the dock's TaskItem and
the quick settings' FusionSlider knob, in place of QtQuick.Effects' `RectangularShadow`.

Why: Qt 6.11.2's `RectangularShadow` keeps about 6 KiB for every destroyed instance. A plain Qt
window that creates and destroys 200 of them 300 times grew from 168 to 335 MiB, while Rectangle,
ShaderEffect and MultiEffect stayed flat (evidence and a draft Qt report: the tablet2 STRESS-1
qt-rectangularshadow run of 2026-10-01, the maintainer's records). The tablet home
screen rebuilds its pages on every rotation, so plasmashell grew 0.4 MiB per rotation (300
rotations: 357 -> 494 MiB) and per posture flip. With FusionShadow the same runs stay flat after the
first rotations' warm-up; screenshots of the home screen, launcher, dock and controls match the old
ones (mean difference below 1.2 of 255 per channel).

## FusionSpecularRim

Curved top-edge specular crescent drawn with `QtQuick.Shapes` (`Shape.CurveRenderer`) so rounded
pills, tiles, and circular buttons get an anti-aliased hairline top rim with zero horizontal corner
protrusion. Its default `thickness` follows `FusionMetrics.hairline` (`Math.max(1, Math.floor(dpr +
0.25)) / dpr`, using the window's `devicePixelRatio` so 1.25x–1.5x outputs stay one device pixel
thick and 1.75x+ use two device pixels). Supports `inset` (`anchors.margins`, defaulting to `0`) for
bordered controls, adjusting the crescent radius accordingly. Used across launcher, dock, topbar,
quicksettings, livechips, meters, and pen controls.

## FusionLaunchZoom (TABLET2 M1, 2026-10-01)

The app-open zoom in tablet posture: `play(iconItem, source, iconName)` takes the tapped
`FusionIconTile`'s global rectangle and screen, then a card in the tile's board neutral (#1b2031 dark,
#f4f6fb light) with the app's icon grows from the tile to the whole screen (Motion `surface` x 1.2,
decelerating; the icon grows to 128 px). The card's window is a normal-layer, frameless, non-focus
`PlasmaCore.Dialog` without background, so the panels stay above it and the app's window, which KWin
opens on top, covers it: no "app is ready" signal is needed. It fades out (`popupOut`) and unloads
after 4 s or on a tap; a full-screen window costs about 37 MiB of GPU memory only while it exists.
Reduced motion: nothing is shown. Used by the home screen (tiles), the dock (starting a pinned app in
tablet posture) and the launcher sheet (tiles). Each play logs `launch zoom: <icon> from x,y size`.
An optional fourth argument, a part of the screen in global coordinates (`play(iconItem, source,
iconName, Qt.rect(x, y, w, h))`), makes the card grow into that part instead: the home screen's free
side beside an app, where the app opens in the free half (2026-10-18, docs/parts/desktop.md).

Test (private session, `build/m1/scen-m1z.sh`, m1x/m1y; evidence: the tablet2 M1 zoom run of
2026-10-01, the maintainer's records):
Discover tapped on the home screen: the splash with its icon fills the screen under the top bar, then
Discover's window opens over it; KCalc and Konsole (fast starts) appear at once over it; the splash
window is not in the dock's task list.

## FusionPairTile (saved app pairs, 2026-10-19)

A saved app pair's icon (board `TabletPairs.dc.html`, "two tiles on a plate"): both apps'
`FusionIconTile`s at 40 % of `size`, 5 % apart (at least 2 px), the first app on the left, on a
plate the size of an app tile (radius 19/72 of `size`; white 16 % with a 22 % hairline edge on the
dark scheme, ink 10 % with 12 % on the light one, chosen by `Kirigami.Theme.backgroundColor` as the
free side's picker does; its plate border uses the window-DPR `hairline` formula matching
`FusionMetrics`). `leftMissing` / `rightMissing`: an app that is gone at 35 % opacity and grey
(`MultiEffect`, saturation -1). Used by the home screen's pair tiles and the dock's
([`apppairs.md`](apppairs.md)).

## Shared JavaScript libraries: FusionPairs.js (2026-10-19)

`tools/build-lib/shared-qml.sh` also copies the JavaScript libraries in `packages/common/*.js`
into a package whose QML or JavaScript names the file (`import "FusionPairs.js" as Pairs`), as it
copies a block named by its file; `check` refuses a package that carries its own copy. The first is
`FusionPairs.js`, the saved app pairs' logic the home screen and the dock share (pair ids, the
entries' keys as QtCore `Settings` reads them, the dock's request scripts; tested by
`packages/common/tests/pairs.test.js`). The build steps of both packages check that it was
installed (a missing import fails only when the QML engine loads it).

`FusionConfigWrite.js` (2026-12-10, #291): the shell command with which quick settings, the pen
menu and the dock write a setting the session follows: `plasma-fusion-config-write` from the
setup's helper directories, else `kwriteconfig6 --notify` with the same arguments
([`config-write.md`](config-write.md)). Tested by `packages/common/tests/configwrite.test.js`; the
three packages' build steps check that it was installed.

## FusionMetrics changes

- `property bool tablet: Kirigami.Settings.tabletMode`, and `touch` is now `tablet ||
  hasTransientTouchInput`. Unbound it is exactly the old value; bind it to `FusionTablet.tablet`.
- **`dpr` comes from the window** (`Window.window.devicePixelRatio`, Qt 6.11), falling back to
  `Screen.devicePixelRatio`. In plasmashell on Wayland, `Screen.devicePixelRatio` is the output's whole
  buffer scale, 2 at 4/3, 1.325 and 1.5 (measured, `ldb-dpr-*`), so since 560a7de `snap()` and `px()`
  snapped to half logical pixels, `hairline` was 1 logical px (1.33 device px at 4/3) and `step` was 1.
  With the fix (`ldb-dpr2-*`): 4/3 → dpr 1.3333, hairline 0.75 (one device px), step 3; 1.325 → step 1;
  1.5 → hairline 0.667, step 2; 1 → unchanged. This is what `text-scale.md` describes; sizes that go
  through `px()` move by at most half a logical pixel, and 1 px edges become one device pixel. INT-1's
  side-by-side screenshots cover it. The switcher keeps setting `screenScale` itself.

## FusionWheelGuard (scroll safety)

The bar's wheel controls, the status pill (volume, as on the stock tray icon), its keyboard layout
badge (next or previous layout, as the stock Keyboard Layout widget) and the clock pill (workspaces,
`wheelSwitchesWorkspaces`), changed values when a page scroll was still turning as the pointer
passed over them (KDE Discuss "#uxquirk": "jolted my volume" scrolling over a panel; survey U8).
`FusionWheelGuard` is a `HoverHandler` declared beside the item's `WheelHandler`, which calls
`accept(Date.now())` first and does nothing (and drops its partial notches) when it says no. The
rule follows Firefox's wheel transactions, where a scroll stays with the element it started on,
seen from the control the pointer arrives at:

| Case | Result |
|---|---|
| the first wheel event less than 250 ms after the pointer entered the item, or before any hover | ignored, with the rest of that scroll |
| that scroll goes on (events less than 1.5 s apart) | ignored, also when the pointer stops over the item |
| no wheel for 1.5 s (Firefox `mousewheel.transaction.timeout`) | the next wheel acts |
| the pointer moves again more than 100 ms after a wheel event, and a wheel comes more than 100 ms after that move (Firefox `mousewheel.transaction.ignoremovedelay`) | that wheel acts |
| a scroll that starts 250 ms or more after the pointer arrived | every notch acts, as before |

250 ms is about one simple reaction time (240 ms in Card, Moran and Newell's Model Human Processor):
less than that after arriving, the wheel was already turning. Nothing changes for keyboard, click or
touch input, and nothing is opt-in: the wheel features stay on. Test:
`packages/common/tests/wheel_guard_test.py` (CI, offscreen): the rule with given times; real pointer
and wheel events on an item with a hover-enabled MouseArea inside (as in the clock), where notches
sent while the pointer moves onto it change nothing and a wheel after a pause or a 400 ms rest
steps; and every `WheelHandler` of the clock pill and of quick settings' bar asks a guard first.

## Checks

`tools/build.sh` runs the checks over `packages/` before the parts. `PF_LINTS=fail` (default since
INT-1) stops on a finding (all checks run first), `warn` lists the findings and builds anyway, `off`
skips them. They print `FILE:LINE: RULE message | source line` and a count on stderr, exit 1 on a
finding, 0 with `--warn`.

**motion-lint.sh** (EFFECTS 6.2): `literal-duration` (a number in a `duration:` binding, including
`cond ? 600 : 0` and `anim.duration = 300`; a token times a ratio such as `motion.surface * 1.2` is
fine), `over-max` (a Kirigami unit scaled past 400 ms at factor 1, such as `veryLongDuration * 2`),
`infinite-loop` (`loops: Animation.Infinite` or -1), `no-duration` (a Qt Quick animation or animator
with no `duration`, which runs Qt's 250 ms and ignores the speed setting; `SpringAnimation` always).
Allowed: `packages/look-and-feel/common/contents/splash/Splash.qml` (runs only while logging in).
Not checked: Timer intervals, group animations, `FrameAnimation`, custom animation components at
their uses. At HEAD 1f9f576 it lists 24 findings in 13 files: exactly the rows of EFFECTS 6.3 (line
numbers moved since e55a551; the dock's startup pulse is now `loops: 3` with two 500 ms literals, so it
shows as literals, not as an endless loop).

**a11y-lint.py** (GAPS G25): `control-name` (a Qt Quick Controls, Plasma or Kirigami control with no
`Accessible.name` and no text that Qt Quick Controls turn into the name: `text` on buttons, check
boxes and delegates, `placeholderText` on text fields, or a Kirigami form label), `pointer-name` (a
`MouseArea` or `TapHandler` where neither it nor its parent or grandparent names itself),
`focus-name` (`activeFocusOnTab: true` without a name), `component-name` (a use of a package's own
control, for example `IconButton { }`, that sets neither `Accessible.name` nor the property the
control's file names itself from). Skipped: `Accessible.ignored: true` on the item or an ancestor,
`acceptedButtons: Qt.NoButton` areas, `enabled: false`, read-only text, a file's root (checked at its
uses). A dismiss area (click outside to close) is not a control: mark it `Accessible.ignored: true`.
At HEAD: 16 findings in 12 files (4 control, 10 pointer, 2 focus), for example the battery chip and a
notification's default action in quick settings.

**id-scope-lint.py** (0.5.0): `id-scope`, an id of an inner component read outside that component.
A `Component { }`, the object of a component property (`delegate`, `sourceComponent`,
`fullRepresentation`, `compactRepresentation`, `appletContainerComponent`, `highlight`), a
`property Component` and an inline `component` get their own id scope when they are created: their
ids are not visible outside, and a binding that names one fails with "ReferenceError: name is not
defined" each time it is evaluated (the desktop's `editingCards` read `homeLoader`, an id inside its
full representation, from the containment's root; seen in the parity VM's journal on 0.4.1). The
ids of enclosing scopes stay visible inside a component; a Component's own id belongs to the scope
around it. Names the file also declares as a property, binding, function, signal, parameter or
variable are not reported, nor member reads (`item.name`). On 2026-10-11 it found only that bug in
`packages/` and nothing in the 6.7.5 QML under `/usr/share/plasma` and `/usr/lib/qt6/qml/org/kde`.

**qml-compile.sh** (#285): `qml-compile`, a file Qt's own QML compiler (`qmlcachegen
--only-bytecode`, no imports or types resolved) rejects, with its message. A newer Qt can reject
code an older one accepted, and the engine then refuses the whole file: Qt 6.12.0 stops on a typed
parameter that a default reads ("Type annotations on default parameters are not supported."), which
Qt 6.11 ignored, so the navigation effect's `TaskList.qml` did not load on Arch and KDE neon. It
reads the `.qml`, `.js` and `.mjs` source files, upstream ones included, but not `*.test.js` (Node
tests) or what the build generates (`FusionIconNames.js`). The compiler is `PF_QMLCACHEGEN`, Qt's
`QT_HOST_LIBEXECS` or a distribution's usual place; without one the check is skipped
(`PF_QML_COMPILE=require` makes that a failure). The Fedora jobs have Qt 6.11, so the `build`
workflow runs it in `archlinux:base` with the newest Qt as well. Its fixtures: one file every Qt
rejects, good QML and JavaScript, a skipped Node test, and one file only Qt 6.12 and later reject
(checked only there). On 2026-12-10 it compiled the 424 files of `packages/` in about a second, and
on `main` rejected only `TaskList.qml:129` with Qt 6.12.1 and nothing with 6.11.2.

Self-test: `tools/checks/tests/run.sh` (each fixture marks the lines a check must report).

## Tests

- `packages/common/tests/iconnames.test.js` (Node): generates `FusionIconNames.js` through
  `shared-qml.sh names` and checks exact coverage, browser channel dash-fallback, and non-fallback
  for Chromium/Vivaldi/Chrome/Brave/Edge PWA and web-app icon IDs. `packages/common/tests/icontile.sh`
  also verifies Chromium and Vivaldi `-Default` PWAs stay `foreign=true` in offscreen Qt.
- `packages/common/tests/offscreen.sh OUTDIR`: stages `Probe.qml` with the blocks through
  `shared-qml.sh` and runs it with Qt's offscreen platform on a private D-Bus bus at scales 1, 1.25,
  4/3, 1.325, 1.5 and 1.75 (factor 1 and 0), at factors 0.5 and 2, in both schemes and with teal and
  amber accents, with `KDE_KIRIGAMI_TABLET_MODE=1`. It checks every token, the Kirigami fallback of
  FusionTablet, the accent colours, `FusionSpecularRim` default `thickness` and `FusionPairTile`
  plate border against `FusionMetrics.hairline`, the tile decisions and glyph sizes, the package
  lookup and the tints, and that no block prints a QML message. Needs qml, Kirigami,
  qqc2-desktop-style, plasma-workspace's QML modules and Pillow; about 15 s.
- `packages/common/tests/hidpi_qml_test.py STAGE_HOME`: offscreen fractional-scale suite at scales
  1.0, 1.5 and 1.75 verifying hairline borders/dividers, `FusionSpecularRim` defaults and insets,
  `GestureCard` width scaling and clamping, and window-DPR `Image.sourceSize` across ambient,
  quicksettings, launcher, dock, dragshelf, livechips, pen, lockscreen and KWin snap.
- Private-session scenario (laptop scratch `build/ldb/vs/`, copied to the evidence folder): a test
  widget and a test KWin script built with `shared-qml.sh`, a session with `PFV_TABLET=on`, three
  flips, factor 0 and back, a teal accent and back, a script wallpaper change, a hide and show, a
  `setWallpaper` change and the light scheme.

## Verification (2026-09-30)

- Offscreen: 16 runs, all checks passed (scales 1, 1.25, 4/3, 1.325, 1.5).
- Private sessions at 1920x1200, 4/3 (`ldb-final-43`, `ldb-final2-43`) and 1.325 (`ldb-final-1325`),
  `PFV_TABLET=on`: FusionTablet true from KWin within 100 ms and followed 3 flips; with
  `AnimationDurationFactor=0` every token 0 (plasmashell and KWin), all back at factor 1; FusionAccent
  followed teal, the scheme accent and the light scheme; FusionBackdrop drew the blurred wallpaper and
  followed both kinds of wallpaper change. No core dumps (`coredumpctl` since 2026-09-29 23:15).
- Staged tree from a clean HEAD snapshot with these files over it vs HEAD: identical except the 14
  copies of `FusionMetrics.qml`; qmllint signatures of every staged QML file identical (94 lines both);
  the new blocks lint clean.
- Motion lint = EFFECTS 6.3; both checks' self-tests pass; `bash -n` and `shellcheck -S warning` clean.
- `ldb-final2-43` follow-up run (2026-09-30 04:4xZ): tablet true/false
  from KWin, motion unit 1 at factor 0 and 200 after, teal accent and back, wallpaper B then A, light
  scheme; `Screen.devicePixelRatio` 2 against the window's 4/3, hairline 0.75. The whole working tree
  (all lanes) also builds with `tools/build.sh` (1 min; lints in warn mode: 24 motion, 16 a11y
  findings in existing packages, for their lanes).

Evidence: the BASE-1 build2 run of 2026-09-30 (the maintainer's records).
