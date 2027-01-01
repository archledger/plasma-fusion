# Part: shell dock (`org.plasmafusion.dock`)

The whole content of the Plasma Fusion dock as one QML plasmoid, built from the dock on the Main,
MainLight, Launcher, Overview and QuickSettings boards (`<nav aria-label="Dock">`, renders
desktop-dark-1..4 and desktop-light-1..4).

Left to right: **Start** (Fusion logo) · **Search** · **Overview** · separator · pinned apps ·
separator · running apps that are not pinned · **Downloads** stack · **Trash**.

## Files

| File | Purpose |
|---|---|
| `packages/plasmoids/org.plasmafusion.dock/metadata.json` | Plasma/Applet package, provides `org.kde.plasma.multitasking` (Meta+1..9 reach it) |
| `.../contents/config/main.xml` | settings (below) |
| `.../contents/config/config.qml`, `ui/ConfigGeneral.qml` | settings page: "Magnify icons on hover", magnified size, name pill, colours, Search action, filters, click-to-minimize |
| `.../contents/ui/main.qml` | task model, layout and magnification engine, actions, menus, Downloads and Trash logic |
| `.../contents/code/metrics.js` | the three sizes' metrics, tablet posture's, and the magnified size for a size (`tests/metrics.test.js`) |
| `.../contents/code/placement.js` | the dock's edge from Plasma's location, and where the name pill and previews go for it (`tests/placement.test.js`) |
| `.../contents/ui/TaskItem.qml` | one app: theme icon with the board's drop shadow, running dot or active pill, pointer/keyboard handling |
| `.../contents/ui/DockButton.qml` | the 48 px fixed buttons (fill, hover, pressed, "aria-pressed" accent state, indicator, focus ring) |
| `.../contents/ui/NamePill.qml` | the name pill above the hovered item (a separate tooltip window) |
| `.../contents/ui/WindowPreview.qml` | window previews above a hovered running app (live thumbnails, close, activate) |
| `.../contents/ui/AudioStreams.qml` | the apps' audio streams (plasma-pa) for the audio indicator and mute |
| `.../contents/ui/TransferJobs.qml`, `code/jobs.js` | file-transfer progress per app from Plasma's job server |
| `.../contents/ui/DockMenu.qml` | script-filled context menu (PlasmaExtras.Menu) |
| `.../contents/ui/DockPalette.qml` | every colour of the dark and light boards |
| `.../contents/ui/Glyph.qml`, `FusionLogo.qml`, `DownloadsStack.qml` | board line icons (1.8 stroke), the three-circle mark, the fanned download cards |
| `tools/build.d/73-dock.sh` | copies the package to `$STAGE/.local/share/plasma/plasmoids/org.plasmafusion.dock/` after checking metadata.json and main.xml |

No compiled code: it uses `org.kde.taskmanager` (TasksModel, ScreencastingRequest), `org.kde.pipewire`
(window thumbnails), `org.kde.plasma.core/extras/plasmoid`, `org.kde.plasma.workspace.dbus`,
`org.kde.plasma.plasma5support` (executable engine), `org.kde.plasma.private.kicker` (the app's own actions
and recent files, as Kickoff and the launcher use them), `org.kde.kitemmodels`, `QtQuick.Effects`,
`QtQuick.Shapes`, `Qt.labs.folderlistmodel` and `QtCore` — all verified installed on the ThinkPad.
`org.kde.plasma.private.volume` (plasma-pa) is optional: AudioStreams.qml is loaded through a Loader, so
without plasma-pa the dock works and has no audio indicator.

## Install and apply

```
STAGE=... bash tools/build.sh dock          # -> $STAGE/.local/share/plasma/plasmoids/org.plasmafusion.dock
# or on a machine directly:
kpackagetool6 -t Plasma/Applet -i packages/plasmoids/org.plasmafusion.dock   # -u to upgrade
```

The dock panel (what the Global Theme layout script already creates):

```js
var dock = new Panel;
dock.location = "bottom"; dock.height = 72; dock.floating = true; dock.lengthMode = "fit";   // 88 with the headroom frame
dock.alignment = "center"; dock.hiding = "dodgewindows"; dock.opacity = "translucent";
var l = dock.addWidget("org.plasmafusion.launcher");            // optional, see "Launcher" below
l.currentConfigGroup = ["General"]; l.writeConfig("buttonStyle", "hidden");
dock.addWidget("org.plasmafusion.dock");
```

### Settings (`[Containments][N][Applets][M][Configuration][General]`)

| Key | Default | Meaning |
|---|---|---|
| `launchers` | `applications:org.kde.dolphin.desktop, preferred://browser, applications:org.kde.konsole.desktop, applications:org.kde.kmail2.desktop, applications:org.kde.kate.desktop, applications:org.kde.elisa.desktop, applications:org.kde.gwenview.desktop, applications:org.kde.korganizer.desktop, applications:systemsettings.desktop` | pinned apps = the board's Files, Browser, Terminal, Mail, Code, Music, Photos, Calendar, Settings. `preferred://browser` resolves to the default browser (Google Chrome on the ThinkPad's real account, Firefox in a fresh HOME). A layout script may write its own list. |
| `launcherFallbacks` | `kate=kwrite`, `kmail2=kontact`, `korganizer=merkuro.calendar` (full `applications:` URLs) | once per start, a pinned app that is not installed is replaced by its fallback (Kate is missing on the ThinkPad, so Code becomes KWrite; verified). Pinned apps that are still missing are hidden. |
| `dockSize` | `1` | 0 Small, 1 Medium, 2 Large (board DockSize.dc.html, "Dock size and window grouping" below); set on the Plasma Fusion settings page with the panel's height |
| `groupWindows` | `true` | an app's windows share one icon; off: one icon for each window |
| `magnify` | `true` | "Magnify icons on hover" |
| `magnifiedSize` | `62` | size of a 48 px icon under the pointer (48–72; neighbours follow the falloff); its step over 48 is added at every size, smaller below 48 px (the settings page's +8 / +14 px are 56 / 62) |
| `showTooltips` | `true` | name pill above the hovered item |
| `showPreviews` | `true` | window previews above a hovered running app (replace the name pill there) |
| `colorVariant` | `0` | 0 follow the Plasma style (brightness of the theme background), 1 dark, 2 light |
| `searchAction` | `1` | 0 KRunner, 1 the application launcher (since 0.5.0; before, 0) |
| `showOnlyCurrentDesktop` / `showOnlyCurrentActivity` / `showOnlyCurrentScreen` | true / true / false | task filters, as in the stock task manager |
| `minimizeActiveTaskOnClick` | `true` | clicking the active app minimizes it |
| `downloadsFolder` | empty (XDG download dir) | folder of the Downloads stack |
| `debugHoverIndex`, `debugPointerX`, `debugAction` | off | testing only (not in the settings page): force the hovered task, pretend the pointer rests at a screen x (a screen y on a dock on the left or right), or run one action (`start`, `search`, `overview`, `downloads-menu`, `trash-menu`, `close-menu`, `configure` (opens the settings dialog), `menu:ROW`, `activate:ROW`, `new:ROW`, `pick:TEXT` (the last menu's action added with that text, run as a click on it would, whether or not the menu could open; the next menu's entries are logged)). Used by the virtual-session scenarios because no pointer can be injected there. |

## Behaviour

- **Geometry (board values, Medium; Small and Large in "Dock size and window grouping"):** 48 px
  tiles 8 px apart, 1×36 separators with 4 px margins, 12 px from the dock
  edge to the first/last button, icons 14 px above the dock's bottom edge, running dot 5×4 (60 % ink), active
  pill 16×4 (#8ab8ff / #2f6fdf) 5 px under the icon; for a group of an app's windows one mark a
  window, three at most, 3 px apart, the active app's first one the pill ("Window count" below). The applet asks for the full panel thickness
  (`Plasmoid.CanFillArea`), measures the containment's own side margins and compensates, so the row starts
  exactly 12 px from the visible edge on both sides (measured: dock 305–1135 px vs board 305–1136 px).
- **Magnification:** parabolic falloff `size = 48 + 14·zoom·max(0, 1 − (d/74)²)`, d = pointer distance
  from the icon centre in rest coordinates; gives exactly 62/54/48 at icon centres, ~60/60 between two
  icons. `zoom` animates 0→1 (Kirigami longDuration, OutCubic) when the pointer enters the task list and back
  when it leaves. Only app icons magnify. The dock widens with the icons (fit-content panel); the pointer is
  tracked in screen coordinates and the row is centred on the dock centre, which does not move when the
  panel grows, so the icon under the pointer stays under it (verified in the session with `debugPointerX`).
  Magnified icons grow into the 16 px transparent headroom. Setting `magnify=false` keeps 48 px icons.
- **Many apps:** when the resting dock would be wider than the screen (minus the 8 px floating margins
  and room for the magnified icons), the app icons shrink evenly (down to 24 px) so Start, Search,
  Overview, Downloads and Trash always stay on screen; magnification then adds the same 14 px to the
  smaller icons. The fixed buttons stay 48 px.
- **Name pill:** separate tooltip window (PlasmaCore.Dialog, type Tooltip, no focus, no input), 12 px bold
  Manrope, padding 5/10, radius 8, rgba(12,15,28,.92), 1 px edge; its bottom edge sits 12 px above the hovered
  icon (measured: bottom row 795, icon top 808, board 795/808). Shown for app icons and the fixed buttons
  (Start, Search, Overview, Downloads, Trash). The 1 px edge is drawn over the fill, as CSS draws a
  border over its background; names longer than 320 px are elided.
- **Icons:** the icon theme's app icons (`decoration` of TasksModel) with the board's
  `drop-shadow(0 3px 6px rgba(0,0,0,.35))` (light: rgba(20,24,39,.14)) as a MultiEffect. The blur was
  calibrated against the rendered board: darkening below a tile matches the board within 1–2 % row by row.
- **Tasks:** TasksModel with GroupApplications (GroupDisabled with `groupWindows` off), SortManual, separateLaunchers, launchInPlace,
  hideActivatedLaunchers (as the stock Icons-only Task Manager). A running pinned app takes its launcher's
  slot; running apps that are not pinned follow the second separator (QuickSettings board). Click:
  launch / activate / minimize the active one / cycle a group's windows (stock rules); Shift+click and
  middle-click: new instance; right-click: menu with window list, New Window or Open, Minimize/Restore,
  **Keep in Dock** (pin/unpin), Close / Close All, End Task… (a running app that is not the shell's
  own; see "End Task" below); drag sideways to reorder within pinned or running; drop
  `.desktop` files to pin, other files on an app to open them with it; Meta+Alt+1..9 through
  `activateTaskAtIndex` (fusion-config.sh binds the snap script's "Activate Dock Entry N" actions;
  Meta+1..4 switch workspaces); startup feedback pulses the icon; an app demanding attention gets an orange dot;
  minimize animation targets are published.
- **App menu (stock parity, 2026-10-09):** besides the above, as the stock task manager's menu: the app's
  own actions from its desktop entry (jump list, e.g. Firefox's New Private Window) and a **Recent Files**
  submenu with **Forget Recent Files** (Kicker's action list, the same Kickoff shows); **Mute** while the
  app has audio streams; for windows **Move to Desktop** (All Desktops, each desktop, New Desktop), **Show
  in Activities** (with more than one activity) and **More** (Move, Resize, Maximize, Keep Above Others,
  Keep Below Others, Fullscreen, Shade, No Titlebar and Frame); **Add to Desktop** for pinnable apps.
- **Window previews (`showPreviews`):** after the pointer rests 500 ms on a running app, its windows'
  previews replace the name pill: one card per window (at most six; on a narrow screen the cards shrink to 140 px thumbnails and the
  windows that still do not fit are left out, the active one kept) with the app icon, the title, a close
  button and a live thumbnail (KWin's screencast through `ScreencastingRequest` and `PipeWireSourceItem`,
  as the stock tooltips; the app icon while a window is minimized or before the first frame). The active
  window's card has the accent ring. Clicking a card activates that window. Moving to another running
  app switches at once; the preview stays while the pointer is on it and hides 300 ms after the pointer
  leaves both. The thumbnails stream only while the preview is shown. The cards are a ListModel kept
  in step with the windows (`contents/code/previews.js`, `tests/previews.test.js`): a title or
  active-window change sets that card's roles, and every card keeps its stream.
- **Audio indicator:** a 20 px disc with a speaker glyph inside the icon's top-left corner (the count and
  progress use the right ones; inside the icon, because a magnified icon rises past the 10 px above the
  resting icons where the dock tracks the pointer, so a disc over the edge would move away under it) while the app plays sound (after 2 s, so short sounds do not flash it)
  or is muted (crossed speaker, at once). Clicking it mutes or unmutes all of the app's streams without
  activating the app. Streams are matched as in the stock task manager: the portal app id, the process
  id (every window's process for a grouped task), else the application name (not for an app matched by process id while that process still has
  streams, so that of two instances only the playing one shows it; once that process's streams are
  gone, a helper's stream of the same name is matched by name again).
- **Start:** if a launcher applet (org.plasmafusion.launcher, Kickoff, Kicker) sits in the dock's own
  panel, Start opens/closes it (the Fusion launcher's `open()`/`close()`/`recentlyOpen()`, else
  `expanded`) and shows the board's pressed state (accent fill, inner ring, 16×4 pill) while its menu is
  open (`menuOpen`, else `expanded`). Otherwise it calls `org.kde.PlasmaShell.activateLauncherMenu` over D-Bus.
- **Search:** opens and closes the launcher (`searchAction=1`, the default since 0.5.0), so the button
  and every search key (Meta+S, Meta+Space, Alt+Space) open the same search, with the same runners;
  the full KRunner is Alt+F2 and the launcher's last search row. `searchAction=0`:
  `org.kde.krunner /App toggleDisplay`.
- **Overview:** kglobalaccel `invokeShortcut("Overview")` on component `kwin` (verified toggles Overview).
- **Downloads:** click opens the folder; right-click lists the 10 newest files (FolderListModel sorted by time)
  plus "Open Downloads Folder". Art: three 22×28 cards (#f2a65a −10°, #5b9dff +6°, front card with a
  download arrow), as on the board.
- **Trash:** click opens `trash:/`; right-click: Open Trash, Empty Trash… (asks in a second menu, then
  `ktrash6 --empty`); drop files to move them to the trash (`kioclient move … trash:/`). The trash
  folder is watched; when it holds items a 7 px #f2a65a dot appears (the board's badge dot).
- **Keyboard:** every item takes Tab focus (2 px #2f6fdf ring with a 2 px gap), Enter/Space activate, Menu
  key opens the context menu; accessible names and roles are set.
- **Colours:** follow the Plasma style automatically; all values from the boards' dark and light variants.

## Verification

- `qmllint` on every file: clean except i18n unqualified-access notes and two linter false positives
  (`onDataChanged` with the `roles` argument; `Qt.styleHints.startDragDistance`), no runtime warnings.
- `qmltestrunner` (offscreen, Qt 6.11.2): a HoverHandler on the dock item still tracks the pointer while
  hover-enabled child MouseAreas get hover — the assumption the magnification relies on.
- Virtual sessions on the ThinkPad (`tools/vsession/remote.sh dk-1 … dk-8`, stage built with all parts;
  plasmashell restarted with `QT_FORCE_STDERR_LOGGING=1` because the stock log went to the journal):
  dark and light, the board's wallpaper, the design's app tiles as a test-only icon theme (the icon part was
  not built yet), Dolphin/Konsole/System Settings/Ark running. Checked: rest layout, magnification by task
  index and by screen x (pointer mapping across the panel resize), name pill, running dot / active pill,
  unpinned app after the second separator, Kate→KWrite fallback and hiding of missing apps, trash dot
  after `kioclient move`, click on the active app minimizes and restores, KRunner opens, Overview toggles,
  Start opens the Fusion launcher placed in the same panel and shows the pressed state only while it is
  open, magnification off, dodge-windows hides the dock, stock Breeze Plasma style fallback (dock background
  then fills all 88 px, content still correct). No QML errors or binding loops from the dock in
  plasmashell's log.
- Measured against the renders: horizontal extent within 1 px, icon row and indicators at the board's
  positions relative to the frame, pill within 1 px, shadow profile within 1–2 %.

- A last run with the real `PlasmaFusion-Dark` / `PlasmaFusion` icon themes from `tools/build.d/30-icons.sh`
  (instead of the test-only theme) gave the same layout in both variants (`screens-real-icons/`).

Evidence: the shell-dock build run of 2026-09-29 (the maintainer's records)
(`cmp-*.png` board vs session side by side; `screens/*.png` full 1440×900 screenshots with the test icon
theme; `screens-real-icons/*.png` and `real-icons-dock-strip.png` with the built Plasma Fusion icon themes;
`pointer-mapping-sequence.png`).

## Deviations from the board, with reasons

1. **The dock does not grow taller while magnifying.** In the board's CSS the hovered 62 px icon makes the
   nav 88 px tall; by the shared contract the Plasma style draws a fixed 72 px dock (including its 1 px edge,
   so the resting frame is 812–884 px instead of the board's 810–884 px) and the magnified icon rises into
   the transparent headroom, 4 px above the frame. The pill position relative to the icon matches.
2. **Overview button highlight:** not implemented. KWin draws panels only as fading thumbnails during
   Overview (accepted platform deviation), so the dock is not visible then; KWin also exposes no
   "Overview active" state to QML.
3. **Start highlight** works only when the launcher applet is in the dock's own panel (the Global Theme
   layout puts it there). Applets in other panels cannot be observed from QML.
4. **Audio streams from an app's helper process** are matched by application name only: the stock task
   manager also tries the stream's parent process, but its helper for that is private to the stock applet.
   Like stock, the indicator follows the stream's paused ("corked") state, so it stays while an app keeps
   an idle stream open when paused (Elisa on Qt Multimedia does).
5. **Context menus** are PlasmaExtras.Menu (QMenu), so they keep Breeze's radius (accepted deviation).
   They could not be screenshotted in the virtual session: Wayland refuses grabbing popups before the panel
   has received real input. The menus are built without errors (log checked).
6. **Drag-to-reorder with a real pointer** was not exercised live; hover was (window previews and the
   audio indicator, 2026-10-09, injected pointer input on the ThinkPad and in a Fedora 44 test VM).
7. **Names in the pill** are the real app names (e.g. "Firefox", "KWrite"), not the board's generic
   "Browser"/"Code".
8. The dock is laid out for a horizontal bottom panel only (its only intended use).

## Needs from other parts

- **Global Theme layout (`common/contents/layouts/org.kde.plasma.desktop-layout.js`):** when it adds
  `org.plasmafusion.launcher` to the dock panel next to `org.plasmafusion.dock`, it must set the launcher's
  `[General] buttonStyle=hidden`; with the default `auto` the launcher draws its own 48 px Start tile and
  the dock shows two Start buttons. Suggested: `krunnerrc [General] FreeFloating=true` so Search opens
  KRunner centred instead of at the top edge. Optionally write the dock's `launchers` with
  `applicationExists()` checks (e.g. Chrome else Firefox; the default `preferred://browser` already follows
  the default browser).
- **Launcher (`org.plasmafusion.launcher`):** keep `open(mode, argument)`, `close()`, `recentlyOpen()` and
  `menuOpen` on its PlasmoidItem; the dock drives it through them. Its hidden button currently takes no
  space in the dock panel (verified). Its `PFDEBUG` console traces were still printing during these tests.
- **Plasma style:** keep the south panel contract as built now (verified): 16 px transparent, unblurred
  headroom, the frosted dock in the lower 72 px, the mask excluding the headroom (the input region then
  starts at the dock's top edge, so the headroom does not swallow clicks), south left/right margin hints 8.
- **Icon theme:** app icons under the Icon= names of the pinned apps: `org.kde.dolphin`, `google-chrome`,
  `firefox`, `utilities-terminal`, `kmail`, `kwrite` (and `kate`), `elisa`, `gwenview`, `korganizer`,
  `preferences-system` — all present in the current build. On the ThinkPad KWrite fills the board's Code
  slot, but the theme draws `kwrite` with the yellow Notes tile; the board's Code slot is the purple `</>`
  tile (the icon part decides). `ark` has no Fusion tile yet (Breeze fallback).
- **tools/vsession/vsession.sh (lead):** add `QT_FORCE_STDERR_LOGGING=1` to the session environment; without
  it plasmashell.log stays empty and QML warnings go to the ThinkPad's journal.

## Review (2026-09-29, second pass)

What was checked:

- Board values against the source (`Main`, `MainLight`, `Launcher`, `LauncherLight`, `Overview`,
  `OverviewLight`, `QuickSettings` `<nav aria-label="Dock">`) and the renders desktop-dark/light-1, -2, -4:
  tile, gap, separator, paddings, radii, fills, pressed state, indicators, pill, drop shadow, glyph
  strokes (1.8, round caps), Downloads cards, logo. Pixel scans of the session screenshots against the
  renders: button and icon columns within 1 px, button rows 822-870 and dock bottom 884 as on the board,
  running dot / active pill rows 875-879, pill 769-794.
- Integrated build: `STAGE=<scratch>/home bash tools/build.sh` (all parts, no errors), then virtual sessions
  rdk-1 … rdk-4 on the ThinkPad that apply the real Global Theme with `tools/device/fusion-config.sh
  --reset-layout` (dark) and `--light --keep-layout`, so the dock runs in the layout's own panel next to
  the hidden Fusion launcher, with the Fusion Plasma style, colours and icon themes. Dolphin, Konsole,
  System Settings and Ark running; rest, pointer (`debugPointerX`), Start pressed, unpinned app, nothing
  pinned, no apps running, 25 pinned apps, settings dialog, in dark and light.
- `qmllint` (Qt 6.11.2): only i18n notes and the two known false positives remain. metadata.json and
  main.xml parse; the build script copies only the package.
- plasmashell logs (QT_FORCE_STDERR_LOGGING=1): nothing from the dock during normal use.

Fixed:

1. **Too many apps pushed Downloads and Trash off the screen** (25 pinned apps: panel length 1674 px on a
   1440 px screen, the end of the dock cut off). App icons now shrink evenly to fit (see "Many apps"),
   keeping room for the magnified icons; checked rest and magnified at both ends (`review-many-apps.png`).
2. **The settings dialog logged 21 warnings** ("Setting initial properties failed: ConfigGeneral does not
   have a property called cfg_launchers", `cfg_…Default`, …) because the dialog passes every key and its
   default to the page. The page now declares them; `saveConfig()` refreshes the keys it has no control for
   right before Apply writes them back, so pinning an app while the dialog is open is not undone. Only the
   generic Kirigami notice "Created graphical object was not placed in the graphics scene" remains; it is
   printed for any page pushed on a Kirigami PageRow (reproduced offscreen with a plain Kirigami.Page).
   Since 0.4.1 `packages/common/tests/config_page_keys_test.py` (build step) checks it for the dock,
   quick settings, the launcher and the one-page cards: keys added later (`splitRequest`,
   `activateRequest`) had brought four warnings back. Since 0.5.0 it checks every page of a widget
   with several (the clock pill's three, docs/parts/shell-topbar.md).
3. **Name pill edge** was drawn beside the fill (QML border) and showed the wallpaper lightened by 12 %; the
   board's CSS border lies over the background, giving a dark grey edge. The edge is now a separate
   rectangle over the fill (`review-pill-and-ring-fix.png`).
4. **Start pressed ring**: drawn beside the fill instead of over it (CSS inset box-shadow), and in light it
   used OverviewLight's darker rgba(47,111,223,.5) instead of LauncherLight's rgba(138,184,255,.5). Both
   fixed; the ring now matches the Launcher boards in both variants.
5. Very long names are elided at 320 px so the pill cannot run off the screen.
6. metadata.json licence `GPL-2.0+` changed to `GPL-2.0-or-later` like every other package.
7. Test hook `debugAction=configure` (opens the settings dialog) for the virtual sessions.

Still open / not changed:

- The pill text is rendered with the session's subpixel antialiasing (colour fringes, slightly heavier
  than the board's greyscale browser text). That follows the system font settings, like all Plasma text.
- Hover, drag-to-reorder, right-click menus and file drops still need a check with a real pointer on the
  ThinkPad (no input injection in the virtual session). Magnification makes the fit-content panel resize
  on every animation frame; smoothness can only be judged on the real session.
- With nothing pinned, running apps follow the first separator and Downloads follows them without a
  separator (as on the QuickSettings board, where Downloads follows the unpinned app directly).
- Status of the builder's "Needs from other parts": the Global Theme layout writes the launcher's
  `buttonStyle=hidden` and fusion-config.sh writes `krunnerrc FreeFloating=true` (both seen in rdk-1 …
  rdk-4); the launcher's PFDEBUG traces are gone; the Plasma style contract holds. Still open:
  `QT_FORCE_STDERR_LOGGING=1` in tools/vsession/vsession.sh (the scenarios export it themselves) and the
  Breeze fallback icon for Ark (icon part).

Evidence: the shell-dock build run of 2026-09-29 (the maintainer's records), `review-*.png`
(board above, session below: `review-dark-hover`, `review-light-hover`, `review-dark-launcher`,
`review-light-launcher`, `review-dark-unpinned`, `review-light-unpinned`; `review-many-apps` before and
after; `review-nothing-pinned`; `review-pill-and-ring-fix`; `review-dark-config`, `review-light-config`;
full screenshots `review-*-full.png`).

## Magnification rework (2026-09-30)

Spec: EFFECTS.md section 4 (the tablet run of 2026-09-30, the maintainer's records), ADAPTIVE fix 7,
BACKLOG M4.

- **The panel never changes size while the pointer moves.** `relayout()` computes only the rest layout (slots,
  rest x, widths, centres) and runs only when the tasks, pins, screen, insets or tile size change. The
  applet's width follows the rest width.
- **Magnification is arithmetic plus transforms.** For the pointer x in row coordinates, each task grows by
  `(Z - T) * zoom * max(0, 1 - ((c - x) / R)^2)` (62 / 54 / 48 at T 48, gap 8). Every slot is shifted by the
  growth to its left minus a share of the total growth proportional to its distance from Start, so Start and
  Trash stay where they are and every gap gives up the same share, never below 3 px. Task items scale around
  the icon's bottom centre and translate; buttons and separators only translate. Once growth is
  known, the dock computes each offset during hit testing and applies it to the same slot.
  `tests/magnification.test.js` checks the gap floor, hover target and two passes over the slots.
- **Icons stay crisp and are rasterised once.** A task shows a plain icon at rest size, and while magnified a
  second icon rendered at the magnified size. Each task starts loading its own large tile when it
  first grows and keeps it for later sweeps. Tasks outside the falloff stay at rest without loading
  a second tile (`tests/transfers_test.py`). Only saved pairs build the two smaller app tiles.
  Reusing that row for a single app releases both. The drop shadow keeps its logical size and
  follows the icon's transform.
- **One hover source.** The dock's HoverHandler knows the pointer position; the item under it (task or
  button, in the magnified geometry, from 10 px above the icon) is computed with the magnification. Items no
  longer track hover themselves: their state could stay behind when the pointer jumped off the panel, and
  per-item hover gaps between magnified neighbours unmapped and remapped the name pill window many times a
  second.
- **Task changes:** each rescan reads the launcher flag and URL once per row and the app ID once
  per launcher. Missing-launcher and duplicate checks share that ID. `tests/pins.test.js` counts
  role reads while checking duplicate pins, missing launchers and the tablet recents limit.
- **The name pill** is placed when the hovered item changes (at its magnified position at that moment) and
  stays mapped for 150 ms when the pointer moves between two items.
- **Nothing runs at rest.** One update per event-loop pass while the pointer moves (Qt.callLater); a
  FrameAnimation made the window render every frame while it ran, even with nothing changed.
- **Touch and pen.** A touchscreen press turns magnification and the pill off until a mouse, touchpad or pen
  hovers again; a pen that stops reporting for 600 ms counts as gone (Qt keeps a stylus hover after the pen
  leaves range). The launcher or a menu opening clears the hover.
- The start-up pulse runs at most three times and not at all with animations off.

Measured in private sessions at 1920x1200, scale 4/3, a 10 s pointer sweep over the dock at 125 Hz, same
stage apart from the dock (laptop `build/lead/dk/out/perf-dk-*`, script `dock-analyze.py`):

| | old dock (n=4) | new dock |
|---|---|---|
| dock window resizes during the sweep | 288-313 | 0 |
| plasmashell CPU, magnification on | 41.5 % (34.5-46.2) | 32.7-36.3 % |
| plasmashell CPU, magnification off | (research: about 10-15 %) | 22.9 % |
| KWin CPU | 19.0 % | 15.6-16.1 % |
| plasmashell GPU | 4.7 % | 3.3-3.7 % |
| frames after the pointer left | only the zoom-out and the system card's own bars | same |

A perf profile of plasmashell during the sweep guided the fixes (name-pill window churn, then the
FrameAnimation). The remaining cost is spread over Qt's per-event and per-frame work; the target in
EFFECTS.md 4.6 (about 10 %) is not reached. Next candidates: the per-event cost with magnification off
(22.9 %), and moving the per-frame work off the pointer-event path.

Functional check (`build/lead/dk/scen-func.sh`, real EIS input): hover pill and magnification, the launcher
and running-app menus, drag to reorder (the launcher order is saved), hover and pill on the fixed buttons,
pill cleared on a slow exit and on a jump off the panel, magnification off, and a click launching the app.

## DOCK-2 (2026-09-30)

Work package DOCK-2 of the one-pass plan (TABLET 4.4 and 5, BACKLOG M3, GAPS G17/G26, ADAPTIVE 27).

### Changes

- **Tablet posture** (`FusionTablet`, KWin's own state): 56 px tiles (`tabletTile`), 12 px gaps, 40 px
  separators with 6 px margins, a 6 x 4 dot / 18 x 4 pill 4 px under the icon, 12 px bottom padding;
  magnification by mouse and pen only, 56 to 70; Search leaves the dock (it is in the launcher
  sheet), and in portrait only Start and Overview stay (`tabletShowDownloadsTrash` for landscape);
  never below 44 px when crowded. A tap on the active app does not minimize it (apps are full
  screen there). The panel's thickness (96) comes from KWIN-1's panel script.
- **Touch**: a top layer above the icons sees a touch first (an item's own handlers come after its
  children's, so handlers on the dock root never saw touches over the icons): it turns
  magnification off (`touchSuppress`) and holds the swipe. A swipe up of 24 px on the dock opens
  the launcher at once; a launcher with `beginReveal` / `updateReveal(progress)` / `endReveal(open)`
  (LAUNCH-2's sheet) follows the finger (progress = dy / 240; opens at 0.3 or 800 px/s). A long
  press of 500 ms opens the icon's menu (`pressAndHoldInterval`); press feedback 0.94 and 80 %.
  Reorder by touch stays the sideways drag (the menu cannot hand a moving finger back to the icon).
- **Bottom strip and home indicator** (`BottomStrip.qml`, TABLET2 N1; replaces TABLET P2's floating
  `HomeIndicator.qml`): in tablet posture a 20 px layer-shell band along the bottom edge of the dock's
  screen (scope `dock`, bottom layer, exclusive zone 20, no input or focus). KWin ends maximized apps
  above it (work area 1440 x 836 instead of 856 at 1440 x 900 with the 44 px top bar), so no app control
  sits in the 20 px touch zone of the navigation gestures, where KWin keeps every touch (before, the
  pill crossed LibreOffice's status bar and its taps there were lost, private session hd2t). Over a
  maximized app (not full screen) it takes the top bar's solid fill (#090c18 dark, #fafbff light)
  with the 120 x 5 pill 8 px above the bottom; otherwise it is transparent (the dock covers it). It
  exists for the whole tablet posture, so the work area does not change while apps open and close.
  The settings module's home indicator switch (dock config `homeIndicator`, now declared and read; it
  had no effect before) hides the pill; the strip stays. Private sessions st2/st3: tablet 836 px,
  laptop back to 866, strip a `Dock` window, pill on/off.
- **First tablet use** (`GestureCard.qml`, TABLET 5): a centred card (`FusionMetrics.px(420)` wide,
  clamped to the screen bounds) with the three gestures and a 44 px
  "Got it"; dismissing it writes `plasmafusionrc [Tablet] GestureCardShown=true` (read once at start).
  TABLET2 (2026-10-01): five rows for today's gestures (swipe up = home, pause halfway = app
  switcher; a short swipe shows the dock over an app; along the bottom edge = previous app; pull down
  at the clock = notifications, at the battery = controls; swipe down on the home screen = search),
  without the three-finger Overview (off in tablet posture since G1). The card has a version
  (`gestureCardVersion` 2): it shows while `GestureCardVersion` is lower, so everyone who dismissed
  the first card sees the new gestures once; dismissing writes both keys. Tests suppress it with
  `GestureCardVersion 99`.
- **Desktop shortcuts** (BACKLOG M3): "Add to Desktop" in the icon's menu makes a symlink in
  `~/Desktop` (trusted: no "untrusted program" prompt); a pinned icon dragged 48 px upwards (mouse,
  touchpad or pen; a vertical `DragHandler` inside the icon's mouse area) starts a real drag of its
  launcher through Kicker's drag helper. Over the desktop, KIO's drop menu then offers "Link Here"
  (its only action). A QML `Drag` offering only a link, Kickoff's way, was tried and did not drop
  (action 0) in private sessions; the menu item links without asking.
- **Tiles** (ADAPTIVE 27): every icon is a `FusionIconTile` (the neutral Fusion tile behind icons the
  Plasma Fusion theme does not draw) over one `RectangularShadow` of the tile shape (0 3 6, .35):
  no per-icon `layer` + `MultiEffect` any more. Calendar apps (KOrganizer, Merkuro, GNOME Calendar)
  show today's month and day over the tile's fixed "SEP 28"; one timer to the next midnight.
  `TaskItem` creates the two date patches and labels only when the icon needs a date.
  A hidden row reassigned to a calendar gets both labels immediately, and reusing it for
  another app releases them (`tests/task_motion_test.py`).
  `AppId`s that carry ".desktop" are stripped before they are used as icon names.
- **Attention** (G26): one short bounce when an app asks for attention (besides the orange dot).
- **Unread counts and progress** (G17): `TaskItem` draws the Controls board's badge (20 px, accent,
  11 px 800, tabular) and a 3 px progress ring on a 20 px disc at the top-right corner. Both show
  together, as in the stock task manager (its progress overlay and count badge are independent):
  with a count in that corner the ring moves inside the icon to its bottom-right corner (2 px in),
  which nothing else uses. Before 0.5.0 the count hid the ring. Both file transfers (`TransferJobs.qml`,
  below) and apps' own counts and progress (Unity `LauncherEntry`, via the compiled QML module
  `org.plasmafusion.launcherentry`) now have live sources, and the test hook
  `debugAction badge:ROW:COUNT[:PROGRESS]` overlays them per desktop entry when exercised.
- **Unity LauncherEntry backend (`packages/launcherentry-cpp/`, `org.plasmafusion.launcherentry`)**:
  Apps broadcast `com.canonical.Unity.LauncherEntry.Update(s uri, a{sv} properties)` from their own
  D-Bus connection and arbitrary object path (for example Chromium's and libunity's
  `/com/canonical/unity/launcherentry/<number>`; a dock cannot know either in advance). Checked
  against plasma-workspace 6.7's `components/dbus/dbussignalwatcher.cpp` and an offscreen probe
  (VM-4 evidence, `unity-probe/`): QML's `org.kde.plasma.workspace.dbus` `SignalWatcher` only
  connects when service, path and interface are all set (`isValid()`), and Qt then delivers signals
  only from that exact path and name owner, while the stock `SmartLauncherItem` is private to the
  stock task manager's applet plugin. `packages/launcherentry-cpp/` provides a minimal compiled Qt 6
  QML module (`org.plasmafusion.launcherentry 1.0`, linking only public `Qt6::Core`, `Qt6::DBus` and
  `Qt6::Qml` with zero private Plasma or KWin headers) packaged as `plasma-fusion-launcherentry`.
  Its `LauncherEntryMonitor` registers `/Unity` and queues/claims `com.canonical.Unity` via a
  ref-counted per-connection guard (so Chromium/libunity detect Unity availability even without the
  stock task manager, multiple dock instances on multi-monitor setups coexist until the last closes,
  pre-existing external or in-process owners stay undisturbed, and `active` reflects actual bus
  ownership), connects on the session bus with empty service and path just as stock SmartLauncher
  does (`QDBusConnection::connect({}, {}, "com.canonical.Unity.LauncherEntry", "Update", ...)`),
  normalizes `application://...desktop` and bare desktop IDs while preserving
  case (`chrome-<id>-Default`, `com.slack.Slack`, stripping a single trailing `.desktop`), merges
  partial updates per `(sender, appId)` so progress updates never wipe unread counts, clamps untrusted
  counts (`0..999999`) and progress (`0.0..1.0`, ignoring `NaN`/infinity/wrong types), bounds tracked
  senders (`256`) and apps per sender (`64`), watches sender unregistration via `QDBusServiceWatcher`
  (plus an async `NameHasOwner` check on first sight) so closing or crashing Chrome/Electron clears
  stale badges/rings automatically, and ignores `/org/kde/notificationmanager/jobs` so Plasma's KIO
  job bridge does not overwrite unread notification badges (`TransferJobs.qml` owns KIO progress).
  `main.qml` loads `LauncherEntries.qml` optionally through an asynchronous `Loader` and merges it
  with `launcherEntries` overrides and `TransferJobs` via `code/jobs.js` (`Jobs.mergeEntries` +
  `Jobs.withJobs`): when `plasma-fusion-launcherentry` is absent the dock loads cleanly without
  errors and keeps KIO transfer progress. Verified offline by CTest (`launcherentry-unit` and
  `launcherentry-dbus` on a private `dbus-run-session` loading the QML plugin directly), `jobs.test.js`,
  and `transfers_test.py` (both missing-plugin fallback and live D-Bus signal precedence).
- **File-transfer progress** (stock parity, 0.5.0): the jobs of Plasma's notification server (a copy
  or move in Dolphin, a download, an archive being packed: every KIO job and every app that reports
  to the job server) show as the progress ring on their app's tile while they run.
  `TransferJobs.qml` reads them with a `NotificationManager.Notifications` model (`showJobs`, no
  notifications; expired and dismissed jobs too, since the job's pop-up closes after its timeout)
  and `code/jobs.js` folds them per desktop entry as libnotificationmanager does for the stock task
  manager (`JobsModelPrivate::updateApplicationPercentage`: the mean percentage of the app's jobs
  that have not stopped, in whole percent; a paused job counts). An app's own Unity progress, when
  there is one, wins; its count stays. The stock task manager also shows the number of jobs as a
  badge; the dock keeps its badge for unread notifications and adds the ring next to it (above).
- **Motion and accent**: every duration from `Motion` (zoom `popupIn` via `standardCurve`, press
  `pressScale` `0.94` via `tactileCurve`, hover colours `hover`, indicator `toggle` via `standardCurve`,
  still driven by `Qt.callLater` with zero `FrameAnimation`). Both `demandsAttention` (`G26` non-colour cue)
  and `isStartup` launch feedback use weighted upward lift + gravity settle (`emphasizedCurve` lift over
  `popupIn`, `standardCurve` settle over `surface`; zero `Easing.OutBounce`), with `isStartup` capped at
  `motion.loops(Math.min(2, task.pulseCycles))` (`2` on AC, `1` on battery, `0` on critical battery or
  `Motion.reduced`). `DockPalette`, `DockButton`, and `NamePill` pair top specular rims, Light elevated
  button gradients, and dual-layer ambient + contact `FusionShadow` under task tiles, with tabular figures
  (`tnum`) on unread count badges. The pen watchdog is
  1000 ms and also restarted by `Airbrush` events (PEN.md 3.8).
- **Plain south frame** (STYLE-1): the dock reads its headroom from its height (72 px plate: 16 px
  above it; 88 px: inside), so magnification keeps its full size with either frame.
- Test hooks: `debugAction` `dump-targets` (one log line with every target's rectangle, badges and
  the calendar day; TABLET T6), `add-desktop:ROW`, `badge:ROW:COUNT:PROGRESS`. Log lines use
  `console.info` (Fedora's Qt logging rules drop `console.log`).

### Verification

Private session `dk-1` (1920 x 1200 at 4/3, `build/dk/scen-dk1.sh`, EIS pointer, keyboard and touch;
the tablet script's window policy switched on for the virtual output): 20/20.

- Laptop: 48 px tiles, Search and Downloads shown, the calendar tile shows today's day (30), panel
  88.
- Tablet: 56 px tiles, no Search, Trash kept in landscape, every target at least 44 px (smallest 56;
  T6), panel 96; the gesture card appears the first time and "Got it" records it.
- T7: a touch held 2 s on an icon leaves the dock's geometry unchanged (no magnification) and opens
  the menu; a tap launches Konsole.
- Home indicator over the maximized Konsole (pill 150 against 22 above it).
- T8 (partly): a touch swipe up on the dock opens the launcher (the laptop card until LAUNCH-2).
- Portrait tablet: Start and Overview only.
- Badge 3 and progress 0.4 drawn (test hook).
- File-transfer progress (0.5.0): `tests/jobs.test.js` (node, in the build step) folds jobs per app
  and merges them with the apps' own state; `tests/transfers_test.py` (CI step "Dock file-transfer
  progress") starts Plasma's job server on a private bus through TransferJobs.qml and reports jobs
  the way KIO does (one copy, a second one, paused, another app, finished), and on a staged Dolphin
  tile (TaskItem.qml) the ring shows alone, then with two unread notifications next to the count,
  inside the icon and clear of it. VM 4 (2026-10-11): a
  2 GiB file copied in Dolphin onto a USB disk showed the ring on Dolphin's tile (50 % and 83 % in
  the screenshots, `dump-targets` `%0.83`) and none once the copy ended.
- M3: "Add to Desktop" makes `~/Desktop/org.kde.konsole.desktop` → `/usr/share/applications/…`; a drag
  from the dock to the desktop gets KIO's "Link Here", which makes the Dolphin link.
- No QML warnings from the dock, no core dumps.

Touch in private sessions: a touch tap shorter than about 0.3 s, or sent right after the EIS client
connects, was often lost (the long presses arrived); the scenario waits 0.8 s and taps for 0.3 s.

Not covered here: M16/M17 (INT-1 matrix), the side-by-side against the dock board and light
screenshots (INT-1), pen hover (hand check V7).

- **Bottom strip height** (2026-10-01): config `tabletStripHeight` (default 20), written by the
  plasmafusion-tablet KWin script with the strip snapped to whole device pixels (21 at 4/3;
  docs/parts/kwin-tablet.md "Pixel grid").

## Dodging over apps in tablet posture (fixed 2026-10-01)

Owner report: the dock stayed over every app in tablet posture. Plasma keeps a dodging or
auto-hiding panel shown while a transient window of it is visible (`PanelView::restoreAutoHide`),
and Qt makes a `Window` declared inside an item a transient of that item's window: the always-shown
bottom strip (`BottomStrip.qml`, a layer-shell `Window` loaded inside the dock) was such a transient,
so the dock never dodged. The strip now sets `transientParent: null` (a top-level surface).

A dock the navigation effect reveals over an app (short swipe up, pen tap on the home handle) is
never entered by the pointer, so Plasma's re-hide on pointer leave never came. The effect now hides
it again (`FusionDockRehide`, navigation-cpp): on the next touch or click outside the dock, or once an
app activated from it is active, if an app window still overlaps the dock (hidden and its bottom
screen edge reserved, as Plasma's own hide request does in KWin; log "revealed dock hidden again").
On the home screen nothing overlaps, so the dock stays. Tested in the 6.7.5 and 6.7.91 containers
(dodge5, dodge68): app opened -> hidden; tap in the app -> hidden; short swipe -> shown; tap in the
app -> hidden; reveal + tap a dock app -> that app active, hidden; home gesture -> shown.

## Split from the dock (SPLIT.md item 1, 2026-10-01)

Android's taskbar drag and iPadOS's dock drag. In tablet posture: hold an app's icon for 300 ms (it
lifts to 1.12; the dock's swipe-up to the launcher steps aside), then drag it up out of the dock. The
direction is decided after 24 px: upwards (up to about 63 degrees off vertical) a split drag, mostly
sideways a reorder; the menu waits for 650 ms (500 on the laptop). During the drag a full-screen
overlay (`SplitDropOverlay.qml`: layer-shell, scope "on-screen-display", input-transparent, so the
dock keeps the touch) shows both halves of the work area (accent 8 %, the target 28 % with a full
edge, radius 14) and the icon above the finger. Released over the left or right third: the app in
use (unless it is the dragged app or nothing is open) takes the other half first (KWin's "Window
Quick Tile Left/Right" through kglobalaccel), then the dragged app is activated or started
(`activateTask`) and, once it is the active window (up to 10 s), quick-tiled to the drop side. The
middle third does nothing. Quick tiles, so the split divider, its snaps and the "fill the other half"
picker work as for any split. Log "dock: split: <app> to the <side>". A quick swipe up on the dock
still opens the launcher; on the laptop an upward mouse drag is still Kickoff's launcher drag.
Test (6.7.5 container, 1920x1200 at 4/3, split6/split7): KWrite maximized, dock revealed, Dolphin's
icon held 0.45 s and dragged to the left third: Dolphin 6,51 711x823 (left, active), KWrite 723,51
711x822 (right); the revealed dock hid again (navigation 0.1-3).

## "Split Left / Split Right" in the app menus (SPLIT.md item 2, 2026-10-01)

Android's long press > Split. In tablet posture the dock's menu, the home screen's app menu and the
launcher sheet's app menu offer "Split Left" and "Split Right":
- dock: `startSplit(row, side)`, the same as the split drag;
- home screen: `HomeLayer.requestSplit` writes the dock's `splitRequest` ("left|right:nonce:app.desktop")
  through desktop scripting; the dock answers with `startSplitForApp`;
- launcher sheet: closes the sheet (the app under it is active again), then calls the dock in the
  same panel directly (`startSplitForApp`).
`startSplitForApp`: an app the dock has (running or pinned) goes `startSplit`'s way; any other app is
started by the launcher applet (`launchApp(appId)`: its all-apps model, as a tap in the sheet; no
session manager needed), else by `kstart --application`. The app in use takes the other half first.
With nothing open (the home screen), only the app is tiled and the "fill the other half" picker offers
the other half. Tests (6.7.5 container, sreq4): request from the home screen for Dolphin (pinned) ->
Dolphin left; request over KWrite for KCalc (not in the dock) -> KWrite left, KCalc right (started by
the launcher). The menus themselves were checked by screenshots; menu popups take no synthetic input in
the test sessions (also for existing items), so the touch path is checked on the ThinkPad.

## Notification badges and the app's notifications in its menu (owner request, 2026-10-01)

Owner: "an application that has notifications in the dock can list the number of notifications that
app has, or/and can expand to each app in tablet mode". Android's notification dots (with the number)
and its long-press list of the app's notifications:
- **Badge**: per app, the notifications in the history (`NotificationManager.Notifications`, the
  model the Notification Centre shares: expired and dismissed ones included, jobs not, critical and
  normal urgency) from its desktop entry that are newer than both the Notification Centre's last read
  time (`lastRead`, reset when it opens) and the last time the app was in use (the dock notes the time
  an app becomes and stops being the active task); the app in use shows none. The badge is the larger
  of this and the app's own Unity count (`TaskItem.notificationCount`, `unityCount`, `badgeCount`).
  Opening the app or the Notification Centre clears it. (A plasmashell restart forgets "last in use";
  the read time still holds.)
- **Menu (tablet posture)**: the newest three of them at the top of the app's long-press menu (summary
  and body as plain text, 64 characters; a tap runs the default action, or opens the app when there is
  none or it expired), then "Clear N Notifications" (closes them, closable ones, from the last row up).
- Test (6.7.5 container, badge2): two notifications from KWrite while Konsole is active: "2" on the
  KWrite icons; the menu lists both (newest first) and "Clear 2 Notifications"; after it, no badge.

## The gaps between icons (2026-10-01)

Each icon's touch area reached 4 px into the gap on each side (half the laptop's 8 px gap); the tablet
gap is 12 px, so a long press in the middle of a gap reached the panel, which went into its edit mode.
The area now takes half the dock's gap on each side (`TaskItem.gap`). Test (gap1): a long press in a
tablet gap opens the neighbouring app's menu.

## Stock parity: app menu, window previews, audio (2026-10-09)

The stock task manager's menu entries, window previews and audio indicator that the dock lacked (the
stock parity audit of 2026-10-09, the maintainer's records). Tests, all with injected pointer input:
- Menu (Fedora 44 parity VM, Plasma 6.7.5): Firefox's menu lists its three actions and New
  Private Window opens one; KWrite's Recent Files lists the file it opened (Forget Recent Files is offered,
  not exercised); New Desktop adds a desktop and Move to Desktop moves the KWrite window there; More's Keep
  Above Others toggles. The launcher's Keep in Dock pins and unpins.
- Previews (ThinkPad, real GPU; 17 checks): two Konsole windows show two cards with live thumbnails on
  forced and real hover; the preview stays while the pointer is on it; a card click activates the other
  window (KWin's active window) and hides the preview; the active card is marked; a card's close button
  closes that window; leaving hides it; no QML warnings, no crashes. In the VM (llvmpipe) the same
  checks pass with app-icon cards (KWin produces no screencast frames there).
- Audio (ThinkPad and VM, 16 and 14 checks; Elisa playing a silent file): the indicator appears 2.4 s after
  the stream starts; a click on it mutes the stream (pactl `Mute: yes`) without restoring the minimized
  app, and a second click unmutes it; the menu shows Mute checked and unchecked accordingly; stopping
  playback hides it.

## End Task (2026-10-16)

The next queue's item 6 (approved 2026-10-16): Windows 11's taskbar has End Task, and "End Task from
the panel" is a runner-up in all three desktops' loved lists. A running app's menu has **End Task…**
after Close, unless its windows are the shell's own (`EndTask.sessionApp()`: plasmashell, KWin). It
asks first in the menu's place, as Empty Trash… does: "End APP? Anything not saved in it is lost."
with End Task and Cancel. Before it opens, the app's processes (every window's `AppPid`,
`taskPids()`) are read with their start times (field 22 of `/proc/PID/stat`;
`EndTask.identityCommand()`, a moment), so End Task always has them; the question closes when the
app's tasks change (it is a task menu). It comes a moment after the click on End Task… (the menu's own click is done first); if the
row is another app's by then, because a task came, went or moved meanwhile, nothing is asked. At the click End Task runs `EndTask.endTaskCommand()` (`contents/code/endtask.js`) with
those of the processes the app's windows still have (`EndTask.stillOurs()`, by its app id,
`appPids()`), each with the start time read, so a process that quit meanwhile, or another one that
got its number since, is never ended:

- SIGTERM to each whose start time is still the one read, which an app that still works answers
  by quitting;
- after up to 3 s by the clock (`/proc/uptime`, so a busy machine does not stretch it; those still
  running are looked for at least once, also when the machine paused past the wait), SIGKILL to
  those still running (a process that is gone, or a zombie waiting to be reaped, counts as ended),
  which no app can refuse, again only while the start time is the same;
  between that check and the signal a few shell steps remain (only a pidfd would close them, which
  the executable engine has no helper for);
- a process named like one of the session's own (`/proc/PID/comm`: plasmashell, kwin_wayland,
  Xwayland, ksmserver, kded6, systemd and the like) is never ended, whatever window it came with.

KWin's own "not responding" dialog sends SIGABRT first so that a crash report is written (KWin
6.7.5 `src/helpers/killer/killer.cpp`); a chosen End Task is not a crash, so it does not.

- `tests/endtask.test.js` (node, in the dock's build step): the process ids taken (whole numbers above
  1, once each), the shell's windows without End Task, the processes still the app's at the click
  (one that quit and a new one: neither; the app gone: nothing), the start time read for a process
  whose name holds spaces and parentheses (field 22), the identities read for stand-in processes
  (theirs with their start times, none for one named `plasmashell`) and parsed (a PID above 1, each
  once), and the command run with `sh` against stand-in processes: one whose start time is not the
  one given gets no signal at all, nor one named `plasmashell` with its true one; one that quits on
  SIGTERM at once (the command returns at once, its zombie counted as ended) and one that ignores
  SIGTERM (SIGKILL after the wait, also when the wait is over before the first look). Without the
  start-time check before SIGTERM, the name guard when reading, or the first look, it fails.
- `tests/menu_test.py` (CI step "Dock menu test hook"; offscreen Qt): the actions the dock keeps for
  `pick:TEXT` (DockMenu.actions, `contents/code/menu-pick.js`) on Plasma's own menu. In a private
  session no input has reached, Qt cannot open a grabbing popup and closes the menu at once (qtbase
  6.11 `qwaylandxdgshellintegration.cpp`), and the menu's KAcceleratorManager puts an `&` into each
  entry's text when it opens; so the open menu's texts are checked to differ, and once the menu is
  destroyed its kept actions still give the entry added with a text, whose action runs (one with no
  action too), and no disabled entry and no text the menu lacks.
- `tests/vsession/scenario-endtask.sh` (a private session; the test hook `pick:TEXT` chooses menu
  entries): a stand-in app that ignores SIGTERM (kdialog) has End Task… in its menu and a pinned app
  that is not running has none; End Task… asks first and Cancel leaves the app running; an End Task…
  that runs after the task before the stand-in's went (kcalc, started first, then quit) asks
  nothing; End Task ends
  it.

## A dock on every screen (2026-10-16)

With the settings page's "Dock on every screen" (plasmafusionrc `[Dock] EveryScreen`, off by
default) every screen gets a dock: `ensure-topbars.js` copies the main dock's settings and pins
to it, with a hidden launcher of its own in its panel (Start opens the launcher of the dock's own
panel, `findLauncherApplet()`, so on its screen), and every dock lists only its own screen's
windows (`showOnlyCurrentScreen`). docs/parts/lookandfeel.md and kcm-cpp.md have the details and
the tests.

## Dock size and window grouping (2026-10-16)

The next queue's item 2 (the owner approved the proposal on 2026-10-16; board
`design/boards/DockSize.dc.html`): three sizes and a switch that gives each window its own icon,
both on the Plasma Fusion settings page (docs/parts/kcm-cpp.md).

| Size | Tile | Gap | Separator (slot) | Sides / bottom | Plate | Indicators | Magnified (+14 / +8) |
|---|---|---|---|---|---|---|---|
| Small (`dockSize` 0) | 40 | 7 | 30 (7) | 10 / 12 | 60 | 5 x 4 dot, 16 x 4 pill, 5 px under | 52 / 47 |
| Medium (1, the Main board) | 48 | 8 | 36 (9) | 12 / 14 | 72 | as Small | 62 / 56 |
| Large (2, the Tablet board's dock) | 56 | 12 | 40 (13) | 12 / 12 | 78 | 6 x 4 dot, 18 x 4 pill, 4 px under | 70 / 64 |

- `contents/code/metrics.js` holds the table (`metrics()`) and `zoomTarget()`: the magnified size is
  the icon plus the setting's step over 48 (`magnifiedSize` keeps its meaning, a 48 px icon's
  magnified size), and below 48 px the step shrinks with the icon (Small: 52 or 47 px), so a small
  dock's icon does not swell past its neighbours. Tablet posture keeps its own metrics at
  `tabletTile` whatever the size, and adds 14. The fixed buttons' radius and glyphs, the separators
  and the headroom rule already follow the tile; the dock lays out again when the metrics change
  (the settings page writes the size and the panel's height apart, in either order).
- The plate is the panel: the settings page sets its height to 60, 72 or 78 px (16 px more with the
  headroom frame). Its corners are the Plasma style's one dock frame (24 px) at every size, as the
  board notes.
- `groupWindows` off: TasksModel GroupDisabled, so each window is a row of its own; a pinned
  app's windows sit at its pin, side by side (launchInPlace). The rows' pins
  (`Pins.pinIndexes`, `tests/pins.test.js`) count the windows of one launcher as one pin, so the
  role-pin test of the next pin reads its own entry. A click goes straight to that window; its
  menu, preview and audio button are that window's. No title on hover (the name pill keeps the
  app's name).
- The dock's own settings dialog has the grouping switch; the size is the settings page's only,
  as it sets the panel's height too.
- `tests/metrics.test.js` (in the build, 73-dock.sh): the three sizes, tablet posture at its tile,
  an unknown or empty size as Medium, the magnified sizes; `tests/pins.test.js`: `pinIndexes`
  grouped and ungrouped. Each of four mutations of metrics.js and one of `pinIndexes` fails them.
- Session (`packages/kcm-cpp/tests/scenario-docksize.sh`, a private session on the Fedora 44 test
  laptop, Plasma 6.7.5, the stage of this change, the module and kcmctl from it; the dock's
  `dump-targets` hook, which now also logs its magnified size): **15 checks pass** (18 since
  the window count, below). After the
  setup Medium, its panel 72 px, 48 px tiles 56 px apart, magnified 62; Small: the panel 60 px,
  40 px tiles 47 px apart, magnified 52; Large: 78 px, 56 px tiles 68 px apart, magnified 70; two
  Konsole windows: one icon grouped, two side by side at Konsole's pin with grouping off, one again
  when it is back on; Medium's 72 px panel again. With the dock's tile fixed at 48 and its
  grouping fixed on (a red run), four of the checks fail. The screenshots match the board (the
  sizes, the magnified third app, the grouping pair).

### Window count (2026-10-16)

With an app's windows grouped, nothing showed how many windows were behind an icon (the dock size
proposal drew a wider bar for two windows, which no dock state showed; the owner asked for the
count on 2026-10-16). The board (DockSize.dc.html, "Window count while grouped") draws one mark a
window, three at most, 3 px apart: the running dots, and for the active app the pill first, then a
dot for each other window. The marks keep their sizes and colours (6 x 4 and 18 x 4 on the Large
dock and in tablet posture; the attention colour for an app that asks for attention). Grouping off,
each icon is one window with one mark, as before.

- `TaskItem.qml`: `windowCount` is a group's `ChildCount` (one for a single window); the marks are a
  Repeater of `Metrics.markCount()` with `Metrics.markWidth()` (`contents/code/metrics.js`); the
  first mark still grows into the pill when the app becomes active. The dock's targets hook reports
  each running app's marks (`|N` after its name).
- `tests/metrics.test.js`: the count and widths; `tests/transfers_test.py` (CI step "Dock
  file-transfer progress"): a staged Konsole tile with one window, two, three and five grouped,
  active with one and two, the wide marks, and a group that lists no window yet (one dot). Each of
  the six mutations (one mark always, the group count not read, no cap at three, every mark the
  pill, the last two in metrics.js and on the tile) fails them.
- Session (`packages/kcm-cpp/tests/scenario-docksize.sh`, private session on the test laptop):
  **18 checks pass**, among them Konsole's two grouped windows with two marks, one mark each with
  grouping off and two again when it is back on; the screenshots match the board.

## The dock on the left or right (2026-10-16)

The next queue's item 4 (the owner's go on 2026-10-16; board `design/boards/DockPosition.dc.html`):
the settings page's Dock position (Bottom, Left, Right; docs/parts/kcm-cpp.md) moves the dock's
panel, and the dock lays itself out for the edge: the bottom dock turned upright, at every size.

- The edge comes from the panel's location (`Placement.edgeOf`); the row's positions stay one number
  along it (x at the bottom, y on a side) and only placing them turns. Every item knows the edge:
  `DockButton` and `TaskItem` take their place along the row (`along`, `alongShift`) and the panel's
  thickness across; the icon sits `bottomPad` from the edge side, centred along the row, scales from
  the middle of its edge side and shifts along the row; the running marks stand upright beside it on
  the edge side (4 x 5 dots, the 4 x 16 pill, the window count stacked); the attention bounce lifts
  it away from the edge; the click area reaches 10 px past the icon. The separators lie across,
  centred on the tiles. The hover keeps the position along the row and the distance from the edge
  (the magnification's reach: 10 px past the icon). A drag along the row reorders, a drag away from
  the edge takes the launcher (48 px towards the edge, which the icon's far end leaves room for,
  does not; at the bottom too). A file dropped on an app opens with the app under the drop's place
  along the row.
- On a side the panel is the plate's width (72 px at Medium) and as long as the row. The Plasma
  style's floating hints are 16 px on the left and right too (docs/parts/plasma-style.md), so the
  plate stands 16 px from the screen's edge with 16 px of headroom inside, where magnified icons
  grow. A panel that dodges windows reserves no room (plasmashell 6.7.5 `PanelView`: exclusive zone
  -1), so KWin centres it on the whole screen height, top bar or not: the row gets the height
  around the middle that the top bar leaves on both halves (`screenLength`; 832 px at 1440 x 900,
  800 with the 16 px ends), and with more apps than that its icons shrink as at the bottom.
- The name pill and the previews open beside the icon, away from the edge, centred on it
  (`Placement.popupPosition`; the anchor 12 px beside the grown icon), 8 px inside the screen both
  ways. The previews' cards fit the room beside the dock (`Placement.room()`), not the screen's
  width, so a group of six windows shrinks or leaves windows out as on a narrow screen. Plasma's
  Dialog places itself again from its visual parent and location when it is shown or resized
  (libplasma 6.7.5 `Dialog::popupPosition`: above for Floating, to the right of the parent for
  LeftEdge, to the left for RightEdge, centred on it), so both take the dock's edge as their
  location. The anchor counts the growth the hovered icon gets whenever the dock magnifies (before,
  only once the pointer was marked over the tasks, which a forced hover reached a moment later).
  Menus open beside the item (`RightPosedTopAlignedPopup` / `LeftPosedTopAlignedPopup`).
- Start opens the launcher beside the dock: the dock tells it its edge and plate
  (docs/parts/shell-launcher.md).
- In tablet posture the dock is at the bottom (the tablet script, docs/parts/kwin-tablet.md) and
  goes back to its side after; the docks "Dock on every screen" makes take the main dock's edge
  (docs/parts/lookandfeel.md).
- `debugPointerX` is a screen y on a side; the targets hook logs `edge=` and the name pill's place.
- `tests/placement.test.js` (in the build): the edge from Plasma's location, the pop-ups above and
  beside, kept on the screen along the dock and across it, the room beside a side dock, a point's
  place along the row and the task under it, the launcher drag's direction.
  `tests/transfers_test.py`: an upright tile on the left and on the right (the tile across the panel
  at its place, the icon 14 px from the edge, the pill and a dot upright 5 px from the icon), and a
  pinned tile dragged 60 px away from and towards each edge with real pointer events (a launcher
  drag only away; 30 checks). Mutations of each fail them: pop-ups above on a side, no clamp along
  or across a side, the room the whole screen, a drop placed by x, the drag both ways, the icon not
  on the edge side, the marks across.
- Session (`packages/kcm-cpp/tests/scenario-dockedge.sh`, a private session on the Fedora 44 test
  laptop at 1440 x 900, Plasma 6.7.5, the stage, module and kcmctl of this change): **26 checks
  pass**. After the setup at the bottom; Left: the panel on the left, laid out for it, magnified 62,
  Search 56 px below Start in the same column, the plate 16 px from the edge, centred on the screen
  (63 px above and below), clear of the top bar, the name pill 12 px beside the magnified icon and
  centred on it, the launcher's card at 96,100 (8 px beside the plate, centred on the dock); Right:
  the same mirrored (the card's right edge at 1344); Bottom again: the row where the setup had it.
  With the pill at the Floating location and the earlier length (the height under the top bar), a
  red run fails six of them. The screenshots match the board.

## Opening a saved app pair (2026-10-19)

The home screen's `pairRequest` ("nonce:LEFT:RIGHT:SHARE", desktop file ids and the left part of
the split) opens a saved pair ([`apppairs.md`](apppairs.md)): `startPair()` brings the first app to
the left half and then the second to the right one with `bringToSide()`, the split request's steps
(`splitPlan` now carries a `then`, called after the tile shortcut's reply) without moving the app in
use, and 300 ms after the last tile invokes the plasmafusion-tablet script's "Plasma Fusion: Split
One Third", "Split Half" or "Split Two Thirds". Log "dock: pair: LEFT on the left, RIGHT on the
right, split SHARE". A pair's apps are looked up in `pairTasks`, a second task model with the
dock's filters but the screen's: with a dock on every screen (`showOnlyCurrentScreen`) an app open
on another screen is found there and activated, then moved to this screen with KWin's "Window to
Next Screen" (a screen at a time, at most once round) before it is tiled, instead of being started
a second time.

## A saved app pair kept in the dock (2026-10-19)

The home screen's Keep in Dock writes this screen's dock's `keepRequest` ("nonce:applications:ID", a
pair's entry only), and the dock pins the entry (`setAppPinned`) as the launcher's Keep in Dock pins
an app, once the request's script has returned (`takeKeepRequest` through `Qt.callLater`). When a
desktop script that wrote an applet's settings ends, Plasma reads them back from disk
(plasma-workspace 6.7 `Widget::~Widget` → `reloadConfig` → `Applet::configChanged` →
`KConfigLoader::load`), and a value the applet set meanwhile is dropped from what it saves: a pin
made while the script ran showed but was never saved (dk-2). A row whose app id is a pair's entry
(`pairFor()`, with or without the `.desktop` that the task model drops from Plasma 6.8 on) is drawn
with `FusionPairTile` from the entry and the apps' desktop files (read with property-less QtCore
`Settings`; no magnified tile for it) and named with the pair's label, both apps' names in the
user's language (the entry's `Name` is in the language it was saved in). The entry's `Exec` (the
helper's `open`) asks the first screen's dock, so the dock never starts a pair as a launcher: a tap,
a middle click, Shift, Meta+Alt+N and the menu's Open go through `openPair()` (`activateTask()`,
`newInstance()`), which opens it here with `startPair()`, or with one of its apps gone opens its
menu. That menu has Open (both apps there) and Keep in Dock (unchecking unpins) only; a file drop, a
split drag (tablet posture) or a desktop drag does not take a pair. The rows' pairs are read again
when apps are installed or removed: libtaskmanager then re-sends every launcher's `AppId` (KSycoca's
`databaseChanged`, plasma-workspace 6.7 `launchertasksmodel.cpp`), and Qt's delegate model notifies
the role for each row whatever its value (Qt 6.11 `qqmldmabstractitemmodeldata_p.h`). Remove Pair
takes the pair out of every dock's pins first (the helper's `remove`). Logs
"dock: pair tile: ID at X,Y" and "dock: pair menu ID "NAME": ENTRIES"
([`apppairs.md`](apppairs.md)).
