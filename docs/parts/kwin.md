# KWin packages: window switcher, snap layouts, attached dialogs, window placement memory, dynamic workspaces, drop-down scratchpad, snap-zone outline

Status: built, checked offline and in private virtual sessions on the ThinkPad (dark and light,
1440x900); reviewed and fixed (see "Review" at the end). KWIN-2 (2026-09-30) changed the switcher's
windows and previews, the flyout's side and layouts, the picker's backdrop, and added the
screen-change and touchpad handling: see "KWIN-2" at the end, which replaces the older text where
they differ. Last edited 2026-12-18.

## What it is

| Id | Type | What |
|---|---|---|
| `org.plasmafusion.switcher` | KWin/WindowSwitcher | Alt+Tab switcher of the AltTab / AltTabLight boards: frosted 1100 px card (radius 26), "This workspace" / "All workspaces" tabs, window count, live previews in a 5-column grid, key-hint bar, dimmed work area behind |
| `plasmafusion-snap` | KWin/Script (declarative) | Meta+Z snap-layouts flyout (QuickSettings board), "Pick a window for this side" after snapping a half (TabsSnap board), snapped halves and quarters that meet with no gap (a gap can be set), pairs that minimise and restore together; "Plasma Fusion: Activate Dock Entry 1..9" (Meta+Alt+1..9 from setup), passed to the dock as its `activateRequest` key, since Plasma 6.8 gives plasmashell's task manager entries to the stock task manager only |
| (in `plasmafusion-snap`) `contents/outline/outline.qml` | KWin outline QML | blue snap-zone preview of the TabsSnap board (drag to an edge, Shift+drag custom zones, Meta+Z zone preview) |
| `plasmafusion-attach` | KWin/Script (JavaScript) | modal dialogs placed centred on their window, just under its title bar, and moving with it (Windows board, "Dialogs · Attached to the parent window") |
| `plasmafusion-placement` | KWin/Script (declarative) | window placement memory: each app's window is remembered where and as big as it was left and given back on the next open (bug 15329, the most-duplicated open Plasma wish); a spot on a screen that is gone is left to KWin's placement; also coordinates Named Workspace Sets (3+ apps) capture and apply placement ([`apppairs.md`](apppairs.md#named-workspace-sets-3-apps)) |
| `plasmafusion-workspaces` | KWin/Script (declarative) | dynamic workspaces, **off until the user turns them on** (System Settings > Window Management > KWin Scripts): workspaces come and go as windows need them, as in GNOME - always one empty workspace at the end, an empty one removed once nothing shows it (bug 446448) |
| `plasmafusion-scratchpad` | KWin/Script (declarative) | drop-down or centered overlay scratchpad slot (one assigned window toggled on demand over any desktop) plus a paired Always-on-Top sticky-floating toggle for any normal window, with three unbound KWin shortcuts |
| `plasmafusion-presentation` | KWin/Script (declarative) | Presentation Privacy Curtain screencast exclusion, **off until activated by `plasma-fusion-presentation`**: marks windows matching `[Script-plasmafusion-presentation] ExcludedApps` with `excludeFromCapture = true` and restores only script-owned exclusions on deactivation or unload |

No compiled code. Everything uses the KWin 6.7.5 QML/JS script API (verified against the v6.7.5
sources) plus `org.kde.plasma.core` (Dialog), Kirigami (theme colours, icons) and QtQuick.Effects.

## Files

| Path | Purpose |
|---|---|
| `packages/kwin/switcher/org.plasmafusion.switcher/metadata.json` | KPackage metadata (KWin/WindowSwitcher) |
| `.../contents/ui/main.qml` | `KWin.TabBoxSwitcher`: filter state (tabs), selection handling, card window, dim window |
| `.../contents/ui/WindowCard.qml` | one window: preview (cover-fit, rounded, DPR-snapped `metrics.hairline` border), icon, app name, title, ring, close button (`Canvas` glyph repaints on DPR changes; hover, and in touch mode on the selected card) |
| `.../contents/ui/shaders/thumbnail.frag` (+ compiled `thumbnail.frag.qsb`) | rounds the corners of a preview's layer with `fwidth(d)` derivative anti-aliasing (`1.0 - smoothstep(-0.5 * aa, 0.5 * aa, d)`) for a crisp 1 device-px ramp at any DPR |
| `.../contents/ui/Hint.qml`, `Kbd.qml` | hint bar items and key caps |
| `.../contents/ui/FusionPalette.qml` | board colours, dark/light |
| `packages/kwin/scripts/plasmafusion-snap/metadata.json` | KPackage metadata (KWin/Script, declarativescript, config KCM) |
| `.../contents/ui/main.qml` | shortcut, quick-tile logic, gaps, picker trigger, filling a layout's zones, snap groups |
| `.../contents/ui/Groups.js` | snap groups' pure rules (join, leave, partners, the zones' fill order, the thirds' zone test); node-tested |
| `.../contents/ui/Gestures.js` | the touchpad gestures you can set: their kwinrc keys and defaults, the actions and how each is run ("Touchpad gestures" below); node-tested |
| `.../contents/ui/SnapFlyout.qml` | Meta+Z flyout |
| `.../contents/ui/DecorationSide.qml` | which side the maximize button is on (reads the decoration settings with `kreadconfig6`) |
| `.../contents/ui/ensureTopBars.js` | generated at build from `packages/look-and-feel/common/contents/layouts/ensure-topbars.js`: the script text the hot-plug handler sends to plasmashell (not in the source tree) |
| `.../contents/ui/FillPicker.qml`, `PickerCard.qml` | "Pick a window for this side" |
| `.../contents/ui/FusionPalette.qml` | colours (created inside each popup, where Kirigami's theme is reliable) |
| `.../contents/config/main.xml`, `contents/ui/config.ui` | settings shown in System Settings > Window Management > KWin Scripts |
| `.../contents/outline/outline.qml` | snap-zone outline |
| `packages/kwin/scripts/plasmafusion-attach/metadata.json` | KPackage metadata (KWin/Script, javascript, config KCM) |
| `.../contents/code/main.js`, `contents/config/main.xml`, `contents/ui/config.ui` | script and settings; the script is node-tested whole against a model of KWin's scripting |
| `packages/kwin/scripts/plasmafusion-placement/metadata.json` | KPackage metadata (KWin/Script, declarativescript, config KCM) |
| `.../contents/ui/main.qml` | the script: window watch, restore and record, the memory file through plasmashell or the fork's native writer facade |
| `.../contents/ui/Placement.js` | the pure rules (identity, file format, on-screen and stack guard, record, the native-writer registration/binding/sequence/reconciliation rules); node-tested |
| `.../contents/ui/WorkspaceSets.js` | Named Workspace Sets pure rules (pending plan parsing/expiry, multi-identity 1-to-1 matching, clamped slot rectangles, eligible window capture, read-only reviews, checked retries and launch holds); node-tested by `packages/kwin/tests/workspace-sets.test.js` ([`apppairs.md`](apppairs.md#named-workspace-sets-3-apps)) |
| `.../contents/config/main.xml`, `contents/ui/config.ui` | `RememberSize`, `IgnoreApps`, `MasterFraction`, `StackGap`, `SmartGaps`, `DefaultWorkspaceLayout`, `AutoFloatApps`, and `LayoutSwitchOsd` (System Settings > Window Management > KWin Scripts) |
| `packages/kwin/scripts/plasmafusion-workspaces/metadata.json` | KPackage metadata (KWin/Script, declarativescript, config KCM, `EnabledByDefault: false`) |
| `.../contents/ui/main.qml` | the script: reads the desktops and windows, carries out a pass, watches the windows' desktop moves |
| `.../contents/ui/Workspaces.js` | the pure rules (which windows hold a workspace and whether a closed one held it, the plan, the timing, the numbered names); node-tested |
| `.../contents/config/main.xml`, `contents/ui/config.ui` | `KeepFirst` (System Settings > Window Management > KWin Scripts) |
| `packages/kwin/scripts/plasmafusion-scratchpad/metadata.json` | KPackage metadata (KWin/Script, declarativescript, config KCM) |
| `.../contents/ui/main.qml` | the script: three unbound `ShortcutHandler` actions, scratchpad slot lifecycle, sticky-floating toggle, live config reload on `Options.configChanged`, safe unload restoration |
| `.../contents/ui/Scratchpad.js` | the pure rules (`alive()`, eligibility, target geometry for top drop-down or centered overlay, state transitions); node-tested |
| `.../contents/config/main.xml`, `contents/ui/config.ui` | `WidthPercent`, `HeightPercent`, `Position`, `AutoHideOnBlur` (flat keys in `kwinrc [Script-plasmafusion-scratchpad]`) |
| `packages/kwin/scripts/plasmafusion-presentation/metadata.json` | KPackage metadata (KWin/Script, declarativescript, `EnabledByDefault: false`) |
| `.../contents/ui/main.qml` | the script: watches `Workspace.windowAdded` / `desktopFileNameChanged` and `Options.configChanged`, applies `excludeFromCapture = true` to matching apps while `Active=true`, and restores only script-owned windows on exit or unload without reading `KWin.readConfig` during teardown |
| `.../contents/ui/Presentation.js` | pure app-class matching and window-ownership tracking (`tests/presentation.test.js`) |
| `.../contents/config/main.xml` | `Active` (bool, default `false`) and `ExcludedApps` (default password managers, mail, and chat clients) |
| `tools/build.d/80-kwin.sh` | checks metadata ids/structures and XML, copies the seven packages into the stage, runs the placement rules', workspace sets', tiling, dwindle, snap groups', snap cycle's, `Panels.js`'s, touchpad gestures', dynamic workspaces', scratchpad's, attached dialogs' and presentation exclusion node suites when node is installed, generates `ensureTopBars.js`, compiles the preview shader with `qsb` when it is installed (else the committed `.qsb` file is used) |
| `packages/kwin/tests/` | test tooling only, not installed (see Verification) |

## Build and install

```
tools/build.sh kwin     # -> $STAGE/.local/share/kwin/tabbox/org.plasmafusion.switcher
                        #    $STAGE/.local/share/kwin/scripts/plasmafusion-snap   (incl. contents/outline/outline.qml)
                        #    $STAGE/.local/share/kwin/scripts/plasmafusion-attach
```

Per user, from a checkout (equivalent to copying the stage folders into `~/.local/share/kwin/`):

```
kpackagetool6 -t KWin/WindowSwitcher -i packages/kwin/switcher/org.plasmafusion.switcher   # -u to upgrade
kpackagetool6 -t KWin/Script -i packages/kwin/scripts/plasmafusion-snap
kpackagetool6 -t KWin/Script -i packages/kwin/scripts/plasmafusion-attach
```

## Apply (config keys)

All in `~/.config/kwinrc`, then `qdbus6 org.kde.KWin /KWin reconfigure` (or `busctl --user call
org.kde.KWin /KWin org.kde.KWin reconfigure`). Everything else below is optional.

```
[TabBox]
LayoutName=org.plasmafusion.switcher
DesktopMode=0              # every workspace in the list: both tabs work (see "Workspace tabs")
HighlightWindows=false     # the board dims the work area instead of highlighting one window

[TabBoxAlternative]        # Meta+Tab, if it stays bound
LayoutName=org.plasmafusion.switcher
DesktopMode=0
HighlightWindows=false

[Plugins]
plasmafusion-snapEnabled=true
plasmafusion-attachEnabled=true
plasmafusion-placementEnabled=true  # window placement memory
plasmafusion-scratchpadEnabled=true # drop-down scratchpad and sticky-floating toggle
plasmafusion-workspacesEnabled=true # dynamic workspaces: off by default, the setup never sets it
sheetEnabled=true          # stock "sheet" effect: modal dialogs unfold from the parent's top edge
                           # (dialogparent, on by default, dims the parent: keep it)

[Outline]
QmlPath=kwin/scripts/plasmafusion-snap/contents/outline/outline.qml
```

The Global Themes already carry `[kwinrc][WindowSwitcher] LayoutName=org.plasmafusion.switcher`
(libklookandfeel writes it to `[TabBox] LayoutName` through `~/.config/kdedefaults/kwinrc`). The
other keys cannot come from a Global Theme and belong in `tools/device/fusion-config.sh`.
To undo: delete the keys (or set `plasmafusion-*Enabled=false`, `sheetEnabled=false`, remove
`[Outline] QmlPath`) and reconfigure. Loaded scripts can be stopped at once with
`qdbus6 org.kde.KWin /Scripting org.kde.kwin.Scripting.unloadScript plasmafusion-snap` (same for
`plasmafusion-attach`, `plasmafusion-placement`, `plasmafusion-workspaces` and `plasmafusion-scratchpad`); `isScriptLoaded <id>` checks them.

An upgraded **declarative** script (`plasmafusion-snap`, `plasmafusion-placement`,
`plasmafusion-workspaces`, `plasmafusion-scratchpad`, and `plasmafusion-tablet` of [kwin-tablet.md](kwin-tablet.md)) is **not**
picked up by a KWin that already loaded it: KWin runs every declarative script in one shared QML
engine, whose component cache keeps the version compiled at load, so a package update or a config-default change (for example `plasmafusion-workspaces`'
`KeepFirst`) only takes effect at the next login, even after `reconfigure` or after unloading and
re-enabling the script in System Settings > KWin Scripts (seen on the ThinkPad on 2026-11-29: the
re-enabled script still ran the old `KeepFirst` code). The JavaScript script `plasmafusion-attach` is
different: each load gets a new script engine that reads the file again (KWin 6.8.3,
`src/scripting/scripting.cpp`: `Script` owns its own `QJSEngine`, `DeclarativeScript` uses the shared
`QQmlEngine`), so unloading it and enabling it again loads the update without a new login. On the
ThinkPad (KWin 6.8.3-pf1, 2026-11-30) a throw-away JavaScript script loaded through `/Scripting`,
unloaded, changed on disk and loaded again ran its new code (a version-tagged D-Bus call it makes,
seen with `dbus-monitor`); the toggle on the KWin Scripts page itself was not tried. The
declarative scripts log no version, and their `metadata.json` says `1.0` in every release, so
neither the log nor the installed files show which code KWin is running: after a re-login, check
the changed behaviour itself.

The Meta+Z shortcut is registered by the script under the KWin component with the action name
`Plasma Fusion: Snap Layouts` (visible text the same). It can be invoked from anywhere, e.g. a
decoration's maximize button: `qdbus6 org.kde.kglobalaccel /component/kwin
org.kde.kglobalaccel.Component.invokeShortcut "Plasma Fusion: Snap Layouts"`.

Script settings (System Settings > KWin Scripts > configure, or kwinrc):

| Group / key | Default | Meaning |
|---|---|---|
| `[Script-plasmafusion-snap] Gap` | 0 | logical px between snapped windows (0-48; none by default, Windows board); no gap at work-area edges |
| `[Script-plasmafusion-snap] QuickTileGaps` | true | apply the gap to KWin's quick tiles (edge snapping, Meta+arrow, Meta+Z halves/quarters) |
| `[Script-plasmafusion-snap] FillOtherHalf` | true | offer the other windows after a window is snapped to a half, and for every empty zone of a layout chosen in the flyout |
| `[Script-plasmafusion-snap] PairWindows` | true | snap groups: windows snapped together through the picker minimise/restore/raise together |
| `[Script-plasmafusion-snap] LegacyWidthCycle` | false | opt in to the former Left/Right half, third, two-thirds cycle instead of directional snapping |
| `[Script-plasmafusion-snap] GestureSwipeUp3`, `GestureSwipeDown3`, `GestureSwipeLeft3`, `GestureSwipeRight3`, `GesturePinchIn4`, `GesturePinchOut4` | `overview`, `desktop`, `none`, `none`, `launcher`, `desktop` | what three fingers up, down, left and right and four fingers pinched in and spread out do: `none`, `overview`, `desktop`, `grid`, `windows`, `launcher`, `quicksettings`, `notifications` or `snaplayouts` (an unknown name is the default). Set on the Plasma Fusion settings page, not in the script's own settings; read at the next reconfigure ("Touchpad gestures") |
| `[Script-plasmafusion-attach] FollowParent` | true | dialogs move with their window |
| `[Script-plasmafusion-attach] DetachOnMove` | true | dragging a dialog yourself detaches it (false: it snaps back) |
| `[Script-plasmafusion-attach] TitleBarGap` | 0 | px between the parent's title bar and the dialog |
| `[Script-plasmafusion-attach] HideDialogTitleBar` | false | board "sheet" look without a dialog title bar (also drops its shadow, see deviations) |
| `[Script-plasmafusion-placement] RememberSize` | true | give the remembered size back too (false: only the position, with the size the window opens with) |
| `[Script-plasmafusion-placement] IgnoreApps` | (empty) | app ids or window classes the memory leaves alone (comma-separated; `konsole` matches `org.kde.konsole`; a window matches by its app id or its class) |
| `[Script-plasmafusion-placement] MasterFraction` | 0.5 | Master/Stack master column fraction (`0.3`–`0.7`); reloaded live on `Options.configChanged` and flexed automatically within feasible bounds when a wide-minimum window still fits alongside its stack |
| `[Script-plasmafusion-placement] StackGap` | 8 | logical px between tiled windows (`0`–`32`), reloaded live on `Options.configChanged` |
| `[Script-plasmafusion-placement] SmartGaps` | false | collapse the effective tiling gap to `0` when only one window is tiled on a desktop/output and restore `StackGap` at two or more windows; reloaded live on `Options.configChanged` |
| `[Script-plasmafusion-placement] DefaultWorkspaceLayout` | `floating` | layout automatically assigned to newly created virtual desktops (`floating`, `master-stack`, `dwindle`, or `columns`) |
| `[Script-plasmafusion-placement] AutoFloatApps` | (empty) | comma-separated app ids or window classes kept floating on tiled desktops (browser Picture-in-Picture overlays also auto-float automatically; users can opt any single window in or out with `Plasma Fusion: Toggle Window Floating`) |
| `[Script-plasmafusion-placement] LayoutSwitchOsd` | `true` | show a brief Plasma OSD (`/org/kde/osdService`) when explicit keyboard shortcuts change the workspace layout or toggle Tile Zoom; reloaded live on `Options.configChanged` |
| `[Script-plasmafusion-workspaces] KeepFirst` | -1 | the first N workspaces always stay, even when empty (0-24; 0 keeps none, as GNOME). The default -1, "Automatic", keeps the workspaces there when the script starts, up to the last one not named by the script, so turning it on keeps the setup's empty Media and Chat; applied at the next reconfigure |
| `[Script-plasmafusion-scratchpad] WidthPercent` | 72 | scratchpad width as a percentage of the current screen's work area (`30`–`95`), reloaded live via `Options.configChanged` |
| `[Script-plasmafusion-scratchpad] HeightPercent` | 62 | scratchpad height as a percentage of the current screen's work area (`25`–`95`), reloaded live via `Options.configChanged` |
| `[Script-plasmafusion-scratchpad] Position` | `top` | overlay placement: `top` (drop down from the work area's top edge) or `center` (centered on the work area) |
| `[Script-plasmafusion-scratchpad] AutoHideOnBlur` | `false` | automatically hide the shown scratchpad when focus moves to another window |
| `[Plugins] plasmafusion-presentationEnabled` | false (unset) | enables or disables loading of the `plasmafusion-presentation` script on `org.kde.KWin.reconfigure()` (saved and restored by `plasma-fusion-presentation`) |
| `[Script-plasmafusion-presentation] Active` | false | toggles app-class screencast exclusion on or off (managed by `plasma-fusion-presentation`) |
| `[Script-plasmafusion-presentation] ExcludedApps` | `keepassxc,1password,bitwarden,thunderbird,signal,element,polychromatic,org.gnome.seahorse.Application` | comma-separated app IDs / window classes excluded from screen capture while Presentation Privacy Curtain is active |

`plasmafusion-snap` also registers three unbound (`sequence: ""`) KWin global shortcuts:
**Plasma Fusion: Toggle Mic and Camera Kill Switch**, **Plasma Fusion: Toggle Presentation Mode**
and **Plasma Fusion: Next Favorite Output**. They dispatch `toggle-killswitch:<nonce>`,
`toggle-presentation:<nonce>` and `next-favorite-output:<nonce>` respectively via Quick Settings'
`openRequest` over `org.kde.PlasmaShell.evaluateScript`. Bind them in System Settings > Keyboard >
Shortcuts. The bindings travel in v2 exported profiles; favorite audio devices stay local.

## Behaviour

### Window switcher

- Card: `PlasmaCore.Dialog` (so KWin blurs behind it) whose frame is switched to the Plasma
  style's `launcher` prefix: radius 26, fill rgba(22,27,46,.86) / white .86, 1 px edge .12, exactly
  the board card. With another Plasma style the regular dialog frame is used. Content is laid out
  against the window edges with the board's padding (23/28/21 including the 1 px edge), so it does not depend
  on the frame margins.
- Size and place: 196 px cells, 16 px gaps, up to 5 columns (fewer on narrow screens); the card
  shrinks to the needed columns but never below the hint bar's width; centred horizontally, 24 px
  above the vertical centre (the board's 268 px on a 900 px screen). More windows than fit in
  86 % of the screen height: the grid scrolls and keeps the selected row in view.
- Dim: a separate input-transparent window over the work area (below the top bar, as on the board)
  in rgba(6,8,18,.55) / rgba(221,230,244,.5). The window is transparent and a Rectangle carries the
  tint (KWin composites internal windows as premultiplied; a translucent window clear colour is
  not premultiplied and turned the light tint into opaque white). The card window is created after
  the dim window has drawn a frame, so it is always above it; KWin sends keys to the card (first
  window it finds). Clicking outside the card closes the switcher (KWin's own behaviour).
- Card contents: live `KWin.WindowThumbnail` filling the 118 px box like CSS "cover" (top aligned,
  clipped to radius 10), app icon 24, app name 13/800, window title 11.5 muted. The app name is the
  caption suffix when it matches the window's app ids ("Wallpapers — Dolphin" -> Dolphin /
  Wallpapers), else the desktop-file name. Selected: accent fill .16 + 2 px ring (#5b9dff; derived
  from the accent colour when it is not the Fusion accent). Hover: .05 tint and a close button.
- Keys: Tab / Shift+Tab (KWin), ` for the same app (KWin's mode switch), Q closes the selected
  window, Left/Right/Up/Down move in the grid, Home/End, Enter switches, **A toggles
  This workspace / All workspaces**, Esc cancels (KWin). Mouse: click a card to switch, click a tab,
  middle-click closes, wheel moves the selection (KWin).
- Workspace tabs: KWin has no API to change the list's desktop filter while it is open, so the
  switcher filters itself. With `[TabBox] DesktopMode=0` KWin lists all workspaces; the switcher
  opens on "This workspace" (the board), skips hidden rows while KWin walks the list, and "All
  workspaces" shows everything, with the workspace name added to the title of windows elsewhere.
  If the current workspace has no windows it opens on "All workspaces". With `DesktopMode=1` the
  list only has this workspace and the "All workspaces" tab is shown disabled (45 % opacity).
- Header count: "N windows · <workspace name>" (current workspace of the switcher's screen) or
  "· All workspaces". Zero windows: "No open windows" (KWin's own translated string) or "No windows
  on this workspace".

### Snap layouts (Meta+Z)

- Flyout: `PlasmaCore.Dialog`, 280 px, the Plasma style's `notification` frame (radius 18, fill
  .90, edge .12); a `snaplayouts` prefix is used automatically if the style ever adds one with the
  board's radius 16. Board layout: "Snap layouts" 12/800 + "Meta+Z", 2x2 cards 58 px (radius 9,
  padding 5, fill .06), zones radius 4 / fill .20 / 4 px gaps, the active zone #5b9dff, footer.
- Placement: centred on the maximize button (the decoration's button slot 58 px from the right
  edge), top edge on the title bar's bottom (from the window's client geometry), clamped to the
  work area; for windows without a KWin title bar it hangs 8 px below the top.
- Zones: halves 50/50, 2:1 (2/3 + 1/3), quarters, thirds. Halves, 2:1 and quarters use KWin's quick
  tiles (the 2:1 split is the quick-tile split, so the partner half resizes with it; KWin resets it
  to 50 % when both halves are empty); thirds are plain geometry with the same gap.
- Keys: the first zone is highlighted when it opens (board); arrows/Tab move, 1-4 pick a layout,
  Enter/Space places, Esc closes. Moving with keys or hovering shows the target in the snap-zone
  outline. It is a Qt popup: a click anywhere else or any focus change closes it (KWin's popup
  handling), and it closes itself after 30 s. Meta+Z again closes it.

### Fill the other half

- After a window is snapped to the left or right half (edge drag, Meta+Left/Right, Meta+Z) and the
  other half is empty, a picker covers the other half (220 ms later, when KWin has settled):
  the blurred wallpaper (`KWin.DesktopBackground` + MultiEffect blur) under the board tint
  rgba(8,11,24,.55) (light: rgba(250,251,255,.62)), "Pick a window for this side", and the other
  windows of the workspace (most recent first) as cards: radius 12, padding 8, live preview, icon
  + name + title, selected = accent .22 + 2 px ring. 2 columns up to 4 windows, else 3 if they fit.
- Pick with a click or Enter (arrows/Tab move, hover selects; with more windows than fit, the list
  scrolls to the selection). The window goes into the other quick tile (so both share the split)
  and becomes active. Esc, a click on the tint or anywhere else, any focus change, the snapped
  window changing its tile (leaving its half, or Meta+Left/Right to the other half: the picker then
  comes back for the new empty half) or closing, a workspace switch, or 60 s without input closes
  it. Nothing appears when there are no other windows. Choosing a half in the Meta+Z flyout for a
  window that already sits in that quick tile (e.g. 2:1 then halves) also offers the picker.
- Every layout (Windows' Snap Assist after a layout choice): a zone chosen in the Meta+Z flyout
  (or the maximize button's hold/hover) starts a sequence - the picker covers each other zone of
  that layout in turn, in zone order after the chosen one and wrapping (`Groups.fillOrder`), with
  the windows not placed yet. A zone already holding a window is skipped: a quick tile with
  windows, or for thirds (plain geometry, not KWin tiles) a zone any window of the desktop already
  sits in - also one the switcher skips, a minimised one, which comes back there, or one in a
  matching custom tile, but not one of another activity (`Groups.zoneOccupied`/`inZone`: top-left
  within 4 px, no larger than the zone and smaller by at most 32 px - a terminal rounds its size to
  whole cells - so a window merely starting at a zone's corner does not fill it). The picker offers
  the windows of this desktop and the current activity, and a zone that filled while it was open
  (an app or a script put a window there) gets no pick placed over it - the next empty zone is
  offered instead. The empty zones are worked out again before
  every offer: a window picked out of another zone of the layout leaves that zone empty, and it is
  offered in its turn (a zone this sequence filled counts as held while the window placed there is
  still in it - not closed, re-tiled, maximized or moved to another desktop - whatever its geometry
  says while it answers its resize - asked again once 1.5 s have passed since that placement; a
  zone it left is offered again). Esc, a click elsewhere, a workspace switch, the first window
  leaving its zone (another tile, out of its rectangle, maximized or full screen, another desktop,
  screen or activity - with a picker open or in the settle before the next one) or closing, the
  current desktop or activity changing, a screen change (a rotation turns columns into rows), or a pick that cannot be placed (the window closed while the
  picker was open, or KWin refused the tile) end the sequence; what was placed stays. Halves from
  an edge drag or Meta+Left/Right keep the single offer above.
- Snap groups (Windows' snap groups; GNOME Tiling Assistant's tile groups raise together too):
  the first window and every window picked for its layout form one group (two for the halves).
  Minimising one minimises the others, restoring one restores the others, activating one raises
  the others under it - so a member chosen from the dock or Alt+Tab brings its whole arrangement
  back. A window is in one group at most; picking it for another arrangement moves it there (it
  leaves its old group before it is restored, so a minimised group is not brought back with it), and a
  zone chosen for it in the flyout is a new arrangement (it leaves its old group first). A
  member leaves when it leaves its zone (a quick-tile member's tile changes; a thirds member is
  no longer in its rectangle - asked when a move ends, and on any other geometry change once 1.5 s
  have passed since its placement, so an app or a script moving it counts too), goes to another
  desktop, screen or activity, is
  maximized or made full screen, or closes; a
  group left with one window ends. `PairWindows=false` forms no groups. A placement KWin refuses
  puts the picked window's old group back as it was.
- Asked at use: handlers end a sequence early and close its picker, but every decision reads the
  windows as they are then - before each offer and each placement the sequence is checked
  (`Groups.fillValid`: the first window holds its zone, same desktop, activity, work area and
  layout family), and before a group minimises, restores or raises, every member is checked
  (`Groups.holds`). So a change no handler sees (an app or a script moving a window within its
  placement's settle, a switch in the 220 ms between two offers) still counts.
- Gaps: none by default: snapped windows meet (Windows board; the owner's decision of 2026-10-16, up
  to 0.5.0 the default was 6 px). A gap set with `Gap` goes between halves and quarters, with the
  outer edges flush to the work area (panels remain reserved). KWin's scalar tile padding also
  insets screen edges, so the script leaves native quick-tile padding at the configured gap and
  fills only each window's outer edges after KWin settles. Native padding keeps the inner gap and
  pointer compensation during split resizing; the outer-edge correction runs during resizing too.
  Work-area endpoints clamp odd trailing tiles that KWin rounds one pixel too wide or tall. Tile
  membership, shared splits and restoration on drag remain native. The picker uses the same
  inner-gap geometry. Meta+T custom zones retain their own padding.
- Quick tiles (0.5.0, survey B12): KWin keeps one quick-tile root per screen and desktop
  (`QuickRootTile`, `src/tiles/quicktile.cpp`, the same in Plasma 6.7 and 6.8) beside the custom
  root that `Workspace.rootTile()` returns. Scripts reach it only as a tiled window's
  `tile.parent`; Plasma 6.8 registers `Tile` and `CustomTile` as QML types but still not
  `QuickRootTile`, and nothing documents its children. The script used to recognise it by
  exactly eight children and address them by their place. `SnapGeometry.js` now recognises it by
  the class name Qt puts in the object's string (`KWin::QuickRootTile(0x…)`, checked in Plasma
  6.7.91; the custom roots read `KWin::RootTile`, their tiles `KWin::CustomTile`), and, should that
  name change, by its shape: the left and right halves at full height, top and bottom at full
  width and the four quarters, which a custom layout cannot have (its tiles never overlap). Each
  quick tile's role (left, right, top, bottom, the quarters) comes from its shape, not its place
  among the children; the outline uses the same test.

### Directional snapping from the keyboard

The four arrows have one spatial meaning (approved 2026-10-22): Meta+Left/Right/Up/Down places
the active window in the corresponding half. A perpendicular direction combines with the current
side into a quarter, in either order: Left then Up and Up then Left both give top-left. An opposite
direction replaces that axis only: top-left then Right gives top-right; then Down gives bottom-right.
Repeating a direction does nothing: no width cycle, restore, minimize, or monitor jump.

`Directional.js` maps the eight quick-tile roles. `main.qml` reads native requested tile membership,
not the last rendered frame, so rapid key sequences do not wait for a Wayland client to draw. A
direction change uses 50/50 splits; a repeat keeps a manually resized split and snap group intact.
Custom tiles and floating thirds start a new half. A tile refused by KWin is not emulated by changing
frame geometry: native tiling keeps window rules and the floating restore rectangle intact.
For the first quick tile from a custom layout, a native corner request discovers the quick-tile
root without combining a direction with KWin's `Custom` flag; the same action then manages the
requested half. The floating restore rectangle stays native throughout.

Meta+Shift+Arrow moves to an adjacent monitor in that direction, never by connector order. An
adjacent output lies wholly on that side and overlaps on the perpendicular axis; the nearest facing
edge wins, then the closest perpendicular center. No neighbor means no change. KWin transfers the
native tile role and restore rectangle, and the script retains resized proportions by adjusting
the destination's shared split (other windows on that split follow it). Floating windows move
normally. The gap correction uses the requested tile's output even before the client commits the
move; clipping to its old output could otherwise send it back. Meta+PageUp maximizes,
Meta+Backspace restores and Meta+Z keeps the advanced layouts.
Moving does not require a resizable window: normal movable fixed-size windows are supported too.
The existing Left/Right action identities stay; Up/Down and four `Plasma Fusion: Move to Screen ...`
actions are added. Setup waits for all eight actions before assigning keys; upgrade ownership rules
are in `docs/parts/device.md`.

#### Optional legacy width cycle

Enable **Legacy Left/Right width cycling** in System Settings > KWin Scripts > Plasma Fusion Snap
Layouts > Configure (`[Script-plasmafusion-snap] LegacyWidthCycle=true`). This retains the former
keyboard cycle (approved 2026-10-16), rather than making repeated directional keys resize windows.
"Plasma Fusion: Snap Left" and "Snap Right" (`ShortcutHandler`s of the snap script, no key of their
own: the setup moves Meta+Left/Right to them from KWin's `Window Quick Tile Left` / `Right`, as two
actions cannot share a key; docs/parts/device.md) step the active window through 1/2, 1/3 and 2/3 of
that side of the work area, then back to 1/2 (`Cycle.js`):

- where the window is comes from its size: its edge on that side and its top within 8 px of the
  area's, nearly the area's height (90 %), and a width within 3 % of the area's width of a step's
  width as the script places it, gap included (`Cycle.stepWidths()`: so the largest gap, 48 px, on
  a small area still gives known steps); a terminal sizes itself in character cells, hence the
  tolerances; anything else starts at 1/2;
- a client that has not drawn the new size yet still shows the rectangle it had: for a second after
  a request on the same side, while the window still has that rectangle, the step asked counts
  (`Cycle.currentStep()`, `cyclePending` per window with the rectangle it was asked from), so quick
  presses and key repeat go on through the steps; any other rectangle (the step drawn, or a drag or
  resize since) is measured, and a move to another screen drops it;
- 1/2 is KWin's quick tile (`quickTile()`, as the key gave before, so the other half is still
  offered by the picker), 1/3 and 2/3 plain geometry with the gap (`thirdRect()`, `zoneRect()`, as
  the flyout's thirds and 2:1 zone); a step leaves the window's snap group, as a layout choice;
- after 2/3, when a screen lies on that side (`Cycle.neighbourOf()`: the nearest one wholly on that
  side that shares some height), the window goes there, to that screen's facing half
  (`sendClientToScreen`, then the quick tile), as KWin's quick tile did on a second press; on one
  screen it goes back to 1/2. Meta+Shift+Arrow still uses the spatial monitor actions.

An update in a running session (2026-10-17, found on the ThinkPad's live session): the snap script
running then is the older one, without the two actions, and the setup cannot move the keys until
the new one runs. KWin 6.7.5 does not load a script that is loaded already, and a script unloaded
and started again is the older one once more: KWin's QML engine keeps every file it compiled by its
path and does not read it again (Qt 6.11.2 `QQmlTypeLoader::getType` returns the cached type for a
path; the cache is trimmed only from 64 types on, and KWin never clears it). So the setup unloads
it and loads it from a path the engine has not seen: a link to the installed package in
`$XDG_RUNTIME_DIR/plasma-fusion/kwin-scripts/` (a new one each time, gone with the session), with
`Scripting.loadDeclarativeScript` and `start`. At the next login KWin loads it from where it is
installed. KGlobalAccel retains inactive action names after unload, so the pending version upgrade
always reloads the script rather than treating names alone as evidence that the new code runs.
KWin's load/start D-Bus success also does not prove the QML component instantiated. Setup supplies
a fresh `StartupProbe` identifier and waits for a keyless probe action created after root completion;
it then unregisters that temporary action and deletes the config key. Preparation or acknowledgement
failure leaves the shortcut keys and migration marker unchanged.
Without a runtime directory the older script stays, the setup says the new one comes
with the next login, and the run is not marked, so the next update moves the keys. The other
Plasma Fusion KWin scripts run their older code until the next login.

Tests: `tests/snap-directional.test.js` (node, in the build step) checks every role/direction,
repeat and order invariants, and four-direction monitor selection. `tests/offscreen/snaptest.py`
also exercises the real shortcut handlers, rapid chaining before frame commits, opposite directions,
refused tiles, monitor transfer, no-neighbor behavior, fullscreen exclusion and legacy opt-in.
`tests/vsession/scenario-directional.sh` runs actual keys in a private three-output session:
all halves, opposite and repeated directions, both corner orders, original geometry restoration,
spatial monitor moves with resized splits, cold custom-tile bootstrap, a visible picker with two
real windows, and a fixed-size Qt window moving between outputs. It uses the staged build and
`tools/` as the session HOME's `pf-stage` and `pf-tools`; set `PFV_OUTPUTS=3` when running it.
`tests/snap-cycle.test.js` (node, in the build step): the steps from a window's size on
both sides and a second screen, the order, and the neighbouring screen;
`tests/offscreen/snaptest.py` (CI `build`, the real script with stand-in KWin objects): from the left
half, Snap Left gives the third, the two thirds and the half again with the 6 px gap, Snap Right the
right half, third and two thirds, and with a screen to the right the window is sent there; a press
before the client drew the third goes on to the two thirds; with a 48 px gap on a 1024 px area the
half, third and two thirds follow;
`tools/device/tests/shortcut-keys-unit.sh` (CI `build`): the setup's key move (with the
Windows-style set, once on an update while KWin's quick tile holds the key, never after the mark or
from another action the user chose; an update while an older snap script runs unloads it and
loads it from a link in the runtime directory to the installed package, then moves the keys; its
stand-in KWin runs the older code when the script is started again from its own path, so the
reload of 0.5.0's setup, a load from the installed path or a missing link fail it; without a
runtime directory the keys stay and the run is not marked); `tests/vsession/scenario-snapcycle.sh`
(a private session, real keys): Meta+Left four times and Meta+Right twice after the setup;
`tests/vsession/scenario-snapreload.sh` (a private session, the 0.5.0 package's snap script running
from login, the setup installing the new one over it): the setup loads it again, Snap Left has
Meta+Left, and Meta+Left twice gives the left third; with 0.5.0's setup the three checks fail; a
failed check fails the scenario (its status).

### Snap-zone outline

`outline.qml` replaces KWin's outline: rounded rectangle radius 14, fill rgba(91,157,255,.28) with a
2 px #5b9dff edge (light scheme: rgba(47,111,223,.20) / #2f6fdf; other accents follow the accent).
It fades in after 150 ms (TabsSnap "after the pointer rests at the edge for 150 ms") and glides
from the window to the zone. It draws the supplied geometry without an extra edge inset:
Meta+Z supplies its gap-aware target; a native padded quick-tile preview is expanded to the same
filled outer edges. The outline window's bounds include that expanded target. Matching custom
tiles keep their native preview: the outline API exposes geometry, not the tiling mode, so a
custom zone with exactly the same shape as a quick tile is kept native rather than guessed.

The outline needs the snap script's gap settings (`QuickTileGaps`, `Gap`) but runs in KWin's
outline context, which has no `KWin.readConfig`, so it reads them with `kreadconfig6` through
Plasma's executable data engine. It did so each time it showed, starting a shell and two
`kreadconfig6` processes inside KWin on every edge drag (survey B12). It now reads them when it
is created and again when KWin reloads its configuration (`Options.configChanged`, the moment
the snap script's own `KWin.readConfig` sees new values too, so preview and snap agree). Each read
is a new source of the data engine, which otherwise hands a source read moments before its old
result.

### Attached dialogs

A modal dialog whose parent has a KWin title bar is placed horizontally centred on the parent
and with its top on the parent's title-bar bottom (clamped to the work area). It is re-placed when
the parent moves or resizes and when the dialog changes its own size. Dragging the dialog detaches
it. Client-side-decorated parents (GTK/libadwaita) keep KWin's placement. The script uses a dialog
or parent it keeps only while `alive()` says it is still a window - its `deleted` is the boolean
false, the snap, placement and tablet scripts' rule: KWin marks a closing window deleted and
destroys it a moment later, after which every property of a kept reference reads undefined and a
write to it throws. A dialog whose parent or itself is gone is let go: it is never placed from a
gone parent, and nothing is written to a gone dialog (a live one gets its title bar back, as when
it is dragged away; #184). With `sheetEnabled` the stock sheet effect animates the dialog out of the
parent's top edge and the stock dialogparent effect dims the parent (Windows board's dimmed
parent).

### Window placement memory

Each ordinary window is remembered where and as big as it floated last and, when its app opens it
again, set back to that rectangle: KWin's `windowAdded` fires after its own placement (Wayland and
X11), so the assignment wins. The record is per app - its desktop file when it has one (the stable
name across Wayland and X11), else the window class; a window with neither is left alone. For
XWayland Chromium-family PWAs and `--app=URL` windows, which set `resourceName` to `crx_<id>` with
`resourceClass` set to the parent browser and an empty or parent-browser `desktopFileName`
(`google-chrome*`, `chromium*`, `brave-browser*`, `microsoft-edge*`, `vivaldi*`, and their Flatpak
IDs), `Placement.appId()` resolves to the normalized `crx_<id>` resource name so each PWA keeps its
own placement slot instead of colliding with the main browser; Wayland PWAs, normal browser windows,
and XWayland PWAs matched to their own `.desktop` entry keep their existing keys, while
`Placement.identities()` keeps the browser class and parent desktop ID alongside `crx_<id>` so
`IgnoreApps` matches either form. A window
is only touched while it floats (not maximized in any way, not full screen or tiled, not a dialog,
transient or modal, not minimized); a window opened maximized keeps its last floating record. A
maximize KWin has asked for counts as maximized until the window has taken it: the commit with which
a Wayland client answers the request updates the frame before the maximize mode (KWin 6.7.5,
`xdgshellwindow.cpp`, `XdgSurfaceWindow::handleCommit`: the window geometry, then the acknowledged
states), so the first frame change after the request already has the maximized frame while
`maximizeMode` still reads 0, and a window maximized and then closed was remembered at its maximized
size (issue #128). The script mirrors the mode KWin asked for from `maximizedAboutToChange` (emitted
with the request, before any geometry change, on Wayland and X11; the same signal in 6.8 and
`master`; its last emission is exactly what KWin keeps as the requested mode, so the mirror is not
reset from the mode taken: with a restore and a maximize both in flight, a client that answers them
one by one takes the restore first, and the maximized frame that follows must still count as
maximized). At `maximizedChanged` a restore that has been taken records the floating frame the
window went back to (on X11 KWin sets the mode before it moves the frame, so the frame change itself
records it there) - also for a window that was mapped maximized and has no restore geometry, where
KWin asks the app for its own size at the work area's corner and that frame becomes the record,
as a close there would have made it. Known limit on a KWin without `requestedGeometry`: a maximize
and a restore in flight together, answered one by one, show the maximized frame while both KWin's
and the script's requested mode already say restored, so that frame is recorded until the restore's
commit records the floating one again; a close in between keeps it. A
window KWin holds in place - a window rule that forces its position (KWin's `moveable` is false
then), or moving switched off - or one hidden from the taskbar or switcher (`skipTaskbar` or
`skipSwitcher`, such as a tucked scratchpad or invisible helper window) is left to KWin entirely:
assigning `frameGeometry` goes straight to `Window::moveResize` and would bypass the rule or
overwrite normal app placement memory. A forced or fixed size keeps the window's own size
on a restore. One second after an open the geometry the window settled at is recorded (the restored
spot unless the app moved itself again), every later floating change updates it, and so does the
close: KWin marks a closing window deleted before `windowRemoved`, and the script reads its frame
geometry and state as they were (a deleted window's tile request is a no-op, so the tile stays). The
quiet second keeps the restore itself and an app's late repositioning out of the record. On a KWin
with `Window.requestedGeometry` (only the optional backport, `packaging/patches/kwin`, has it: KDE
declined the property upstream), a frame that does not yet match the geometry KWin requested is not
recorded: a Wayland client answers a move or resize later, and a frame it commits after an untile
can still have the tile's size (KDE [bug 527821](https://bugs.kde.org/show_bug.cgi?id=527821)). The
record waits for the change that brings the two together, and a window that closes before that keeps
its earlier record. Positions and sizes less than 1 px apart count as equal, as an X11 frame is the
request rounded to native pixels. On a KWin without the property every frame counts, as before.
Windows already open when the script is enabled or reloaded (the Fusion setup enables it in a
running session; a reconfigure can reload it) are watched - their moves and closes are remembered -
but neither moved nor recorded on loading: recording every open window then would replace the
records the user left. A remembered spot is given back only while the centre of the rectangle to
apply still lies on a screen the session has (with `RememberSize` off that is the saved position
with the size the window opens with); when a window of the same app already sits (within 8 px) on
the spot on the same desktop and activity, KWin's own placement takes the new window instead (it
offsets it) and the held record stays - the new window's own geometry changes in its first second
are not recorded either, while the user's later moves are.

The memory file is `~/.config/plasmafusion-placementrc`, one JSON text under `[Windows] windows`
(`{"v":1,"apps":{"<app id>":{"x":…,"y":…,"width":…,"height":…}}}`). On a KWin with the native
placement writer (the fork's `Workspace.transientTiling()` facade, fork PRs #17-#20 — the
writer's own C++ methods are not callable from QML), the script registers as the provider,
binds each watched window to the writer under its app id and submits every record as a typed
native call: the provider incarnation token first, then the revision, the window, an already
rounded rectangle (the writer rejects fractional frames outright), the key's next event
sequence (the writer orders a key's events globally, so all windows of one app share the
counter) and the origin. The writer keeps a key's event watermark across provider incarnations:
a reloaded script (a reconfigure) that answers OutdatedEvent resubmits the same rectangle with
exponentially increasing sequences until it passes the watermark, so the first move after a
reload is not lost. The writer owns the file and its flush discipline, and the script's
in-memory cache is a read-through from the writer's `snapshot()`, re-read for a key before each
restore: a deferred same-key update (an active reservation held the key) only becomes visible
in the snapshot after its barrier ended, later than the cache's own write. A submission the
writer suppresses (a restore watermark) or defers reconciles the cache from the writer's own
entry. An orderly compositor teardown keeps the pending map: the writer persists an accepted
record no flush attempt has covered yet once, best effort, at its own destruction (fork PR #21)
— a flush that already failed is not retried there, and an interrupted compositor (or a file
the teardown write cannot reach) leaves the last flushed state, which the restarted writer
serves while accepting new records normally. Owner state never crosses a restart: the automatic
rectangle never entered the file, and the reservations, watermarks and window bindings die with
the writer, so a newly mapped client starts from the ordinary record alone. The writer binds a window to one key for its whole lifetime: a window that opens before
its identity is usable (no desktop file and no class yet) is bound at its first record, and an
identity that changes after the binding is neither rebound nor recorded natively — those
records live in the session cache only, until the writer grows a re-binding path. A window an
earlier incarnation of the script already bound (a reload) keeps that binding, and the script
asks the writer which key that is (`windowBinding`, fork PR #20): the record files under the
binding's key, never under a key the caller passes, so a refused track settled by assuming the
key would overwrite another app's saved entry when the identity changed across the reload,
where no comparison could detect or undo it. The same key confirms the binding (the reload's
binding is the one to keep writing through); another key retires it — the same
never-rebound policy as an identity that changed after the binding — and an empty answer (the
writer was busy and holds nothing) retries the track on the next record, the session cache
holding the record until then. A facade without the question (an older fork) never assumes
either: those windows keep their records in the session cache. When the
writer refuses the provider registration — or the facade exists but answers nothing — the
memory stays disabled for the session — a native
session must not bypass the sole native writer. The writer grants a random UUID, which the
facade answers as text with its braces; it refuses with the null UUID while another provider
holds its slot or it is busy, and the facade answers with empty text when there is no writer at
all. Only a well-formed UUID other than the null one counts as a registration
(`Placement.providerRefused`, the rule `providerAccepted` in
`tools/tests/layout-control/provider.qml` applies). The dynamic tiler is off with the memory:
its shortcut starts no session while the memory has not loaded.
The native lane runs only on the fork's KWin;
the session scenarios in CI exercise the stock and backport lanes, which take the legacy
transport, and the node suite drives the registration, identity-binding, refused-binding,
event-sequence and reconciliation rules (`packages/kwin/tests/placement.test.js`). On stock KWin or older forks
without the facade, both directions run through plasmashell's desktop scripting (`ConfigFile`,
the same bridge the tablet script's panel policy uses): the KWin scripting API has `readConfig`
and no file write at all, and plasmashell's `evaluateScript` answers with what the script
printed, which carries the file's text back. Writes are coalesced
(two seconds after the last change, one retry when a change races the write); the file is read
once at start with a few retries while plasmashell comes up - windows opened before that answer
keep KWin's placement - and written once more when the script is disabled or KWin quits (also
when a write is still in flight then: it carries an older snapshot). On that teardown the
script disconnects the geometry handlers it put on the windows: KWin keeps one QML engine for
its scripts and the windows outlive the script, so a handler left connected would call into a
destroyed context, and each disable/enable cycle would add another. A profile snapshot carries
the memory file (`tools/device/backup-profile.sh`, see device.md).
No timer runs while the desktop is idle.

`plasmafusion-placement` also handles **Named Workspace Sets** (`WorkspaceSets.js`, tested by
`packages/kwin/tests/workspace-sets.test.js`), registering sequence-less `Plasma Fusion: Apply
Workspace Set` and `Plasma Fusion: Capture Workspace Set` actions and reading/writing
`${XDG_CONFIG_HOME:-~/.config}/plasmafusion-workspacesets-apply.ini` and
`plasmafusion-workspacesets-capture.ini` via `QtCore.Settings` to
capture live windows or position 1–12 apps across virtual desktops and monitors with `wsPlaced` /
`settleSkip` / `quietUntil`, automatic-tiling exclusion, and one-shot late Wayland configure guards
([`apppairs.md`](apppairs.md#named-workspace-sets-3-apps)). KWin returns `MatchedIndices`
with the plan's `AckNonce`, and adds `MissingScreen` only when the plan sets
`reportMissingScreen: true`, as the current helper does. Plans from older helpers get the
older reply, which keeps its size. The flag checks exact output names when
KWin accepts the plan, including for windows that have yet to open. Slots without a screen
preference do not trigger it. The actual placement still resolves the output when each
window arrives, so a later hotplug can change the result.

A third sequence-less action, `Plasma Fusion: Review Workspace Set`, answers read-only reviews
(`WorkspaceSets.reviewSet`) through `$XDG_RUNTIME_DIR/plasmafusion-workspacesets-review.ini`,
never through the apply file. It reports each slot's status, whether windows placed there
would be tiled with the engines this KWin offers, and the matching windows by display, desktop
and position, and keeps the opaque handles it hands out, with the windows they stand for, in
memory for 2 minutes. It answers each request once, and only while the request is unexpired
when it starts and when it writes. It creates no desktop and moves, tiles or queues nothing
([`apppairs.md`](apppairs.md#kwin-coordination-and-non-qt-wayland-app-behavior)).

A fourth sequence-less action, `Plasma Fusion: Retry Workspace Set`, carries out the moves and
launches chosen from such a review, through
`$XDG_RUNTIME_DIR/plasmafusion-workspacesets-retry.ini`. `WorkspaceSets.checkMove` and
`checkLaunch` check each choice against a fresh reading of the windows just before it: the
review's token, expiry, activity and set, the slot the handle was offered for, the window as the
review described it and its activities, and the slot's current status and tiling. A move puts
that one window on the saved display and desktop as they are, with Open's placement guards and
none of its tiling changes, and is declined before anything changes when the window must leave
its display and its `moveableAcrossScreens` is not true. A launch is only approved, for the
helper to start, and held in the current activity (`WorkspaceSets.holdLaunch`) so the slot shows
`waiting` there and gets no second launch. Once a review or retry sees a new window, that
wait stays over even if the window closes or leaves the activity. The same arrival cannot end
another slot's wait. KWin retains up to 24 launch records for 60 seconds each across all sets
and activities. It counts approvals in the current request against that limit before sending
the reply. It answers each request once and only while it is unexpired
([`apppairs.md`](apppairs.md#kwin-coordination-and-non-qt-wayland-app-behavior)).

For XWayland Chromium-family PWAs
(`resourceName = crx_<id>` with an empty or parent-browser `desktopFileName`), `WorkspaceSets.js`
omits the parent browser identity in `windowIdentities()` so PWAs match their own `StartupWMClass`
rule without stealing the main browser's slot, and `captureWindows()` records `crx_<id>.desktop` /
`resourceClass = crx_<id>` for `.desktop` resolution. Tablet-mode window policy lives in
[`kwin-tablet.md`](kwin-tablet.md) (including preserving CSD `noBorder` on maximized browser and
Electron windows while restoring policy-hidden SSD frames on `leave()`).

### Dynamic workspaces

Off until the user turns it on (`EnabledByDefault: false`; the setup's `KWIN_SCRIPTS` does not list
it): System Settings > Window Management > KWin Scripts > "Plasma Fusion Dynamic Workspaces". The
reference behaviour is GNOME's (`WorkspaceTracker._checkWorkspaces`, gnome-shell 51.1); the KDE
Store script "KWin dynamic workspaces" (24,284 downloads, BSD-3-Clause) shows the demand and its
issues the traps - nothing is taken from it. The rules are in `Workspaces.js`:

- A workspace holds a window when a window of the user's lists it in `desktops`: a managed window,
  not a special one (panel, notification, OSD, applet popup, tooltip, desktop), not a popup menu,
  alive (`Workspaces.alive`: its `deleted` is the boolean false, so neither closing nor a
  reference to a window KWin has destroyed, whose every property reads undefined - the other
  scripts' rule, #184), not on every desktop (KWin's own internal windows, such as the snap
  flyout, are) and not kept out of the pager. Minimized windows count. Windows of every activity
  count: KWin's desktops are shared by the activities, and removing one would move another
  activity's windows.
- When the last workspace holds a window, an empty one is added at the end (up to KWin's 25),
  named "Workspace N" for its position (Fusion's word, the `plasmafusion` catalogue).
- Every other empty workspace is removed, except the one right after the last occupied workspace
  (the empty one to move windows to), the one each screen shows (KWin 6.7's per-screen desktops
  give every screen its own; `currentDesktopForScreen`), an opted-in Master/Stack, Dwindle, or
  Columns desktop, and the first `KeepFirst`. KWin moves a
  window off a removed desktop rather than losing it, but the script only removes empty ones.
- `KeepFirst` defaults to "Automatic" (-1): when the script starts it keeps every workspace up to
  the last one whose name is not one of its own "Workspace N" names (`Workspaces.automaticKeep`).
  A default of 0 deleted the setup's empty Media and Chat the moment the script was turned on (seen
  on the ThinkPad). A KWin script cannot write its settings, so the count is taken again at each
  start instead of being stored at the first; numbered workspaces an earlier run left at the end do
  not count, so the kept set does not grow from start to start. An explicit 0-24 is used as set.
- After removals the script's own "Workspace N" names follow their positions. Ownership is kept by
  desktop id: only a workspace this instance of the script added, and that still carries the name
  it gave, is renamed. Every other name - the setup's Work, Design, Media and Chat, a name the user
  gave (also one like "Workspace 3"), KWin's "Desktop N" - is never touched. KWin scripts cannot
  write a file, so the ownership does not outlive the script: after a KWin restart or a
  disable/enable, the names from before stay as they are, even when a later removal puts them out
  of order.
- Timing: KWin's slide effect ends a desktop switch animation at once when a desktop is added or
  removed (`desktopAdded`/`desktopRemoved` -> `finishedSwitching`; its spring settles in about
  0.7 s at the default speed), so nothing changes until a second after the last switch. Removals
  also wait a second after a window that held its workspace closes (a dialog handing over to its
  app's next window, GNOME's 1000 ms grace) and ten seconds after the script starts: KWin 6.7's
  Wayland session restore puts windows back on their desktops by id, and a desktop removed before
  they come back would scatter them. Moving a window past the end within that second finds no next
  workspace yet. A burst of changes is one pass; the script's own adds and removes only schedule
  another pass, which finds nothing to do (the rules are a fixed point - the node suite checks it).
- A reconfigure (the KWin Scripts page applying `KeepFirst`) runs a pass with the new value
  (`Options.configChanged`).
- The top bar's workspace dots (`org.plasmafusion.clockpill`, `WorkspaceDots.qml`) and the stock
  pager read KWin's desktops through `TaskManager.VirtualDesktopInfo`, so they show the workspaces
  as they come and go without a change of their own.

Around it: the setup (`tools/device/fusion-config.sh`, "Workspaces") names the existing workspaces
but creates none while the script is on - it would remove them again and every run would count
changes; the login check switches the script off with the other Fusion KWin scripts when the
Global Theme is not Plasma Fusion (`docs/parts/gate.md`); a profile restore unloads it before it
puts files back and keeps it from loading again until the next login, because KWin writes its whole
`[Desktops]` group at every change (`docs/parts/device.md`). On teardown the script disconnects the handlers it put on the windows.

Known limits: a workspace that holds another activity's window stays; a window whose session data
names a workspace that was removed (empty) comes back on the shown one, as in GNOME; with several
rows the workspaces are added and removed in KWin's linear order and the grid reflows.

### Drop-down scratchpad and sticky floating (`plasmafusion-scratchpad`)

A declarative KWin script providing a drop-down (or centered) scratchpad overlay slot and a paired
Always-on-Top sticky-floating toggle without forcing any default keybindings:

- **Three unbound KWin shortcuts** (assigned in System Settings > Keyboard > Shortcuts, and included
  in the managed shortcut allowlist of `kcm_plasmafusion` and `plasma-fusion export` / `import`):
  - `Plasma Fusion: Toggle Scratchpad` — shows or hides the assigned scratchpad window on the active
    screen's current work area (with `keepAbove`, `onAllDesktops`, `skipTaskbar`, `skipSwitcher`
    managed cleanly while assigned).
  - `Plasma Fusion: Assign Window to Scratchpad` — assigns the active eligible normal window as the
    scratchpad (or unassigns it if it is already the scratchpad, restoring its saved window flags and
    desktops).
  - `Plasma Fusion: Toggle Sticky Floating Window` — toggles `keepAbove` + `onAllDesktops` together
    on any other eligible normal window (untiling it first if tiled and restoring its saved desktop
    list when toggled off).
- **Flat configuration & live reload**: reads `WidthPercent` (default `72`), `HeightPercent`
  (default `62`), `Position` (`top` or `center`, default `top`), and `AutoHideOnBlur` (default
  `false`) from flat keys in `kwinrc [Script-plasmafusion-scratchpad]` (`contents/config/main.xml` +
  `contents/ui/config.ui`), reloaded live on `Options.configChanged`.
- **Lifecycle safety**: stores only desktop UUID and output-name strings (never raw KWin handles)
  across events, routes every liveness check through `Scratchpad.alive()`, cleans up closed windows
  from both scratchpad and sticky-floating state, and restores any assigned scratchpad safely during
  `Component.onDestruction` without touching `KWin.readConfig`.
- **Integration with `plasmafusion-placement`**:
  - `Tiling.eligibleForMaster(w)` (and `eligibleForStack(w)`) and `Tiling.eligibleDormant(w)` require
    `!w.keepAbove`, so Always-on-Top, sticky-floating, and scratchpad windows stay floating and are
    never pulled into tiled layouts.
  - Watched windows and active tiler members connect `keepAboveChanged`, `skipTaskbarChanged`, and
    `skipSwitcherChanged` to the workspace context and member-leave rechecks
    (`workspaceWindowContextChanged` and `workspaceLeft`), detaching a tiled window cleanly when
    pinned or assigned to the scratchpad and re-enrolling it cleanly when unassigned. On unassign,
    `plasmafusion-scratchpad` clears `skipTaskbar`, `skipSwitcher`, and `skipPager` and restores
    desktops before clearing `keepAbove` so placement never observes an excluded half-state.
  - `Placement.eligible(state)` excludes `skipTaskbar` and `skipSwitcher` windows (passed from
    `stateOf(w, entry)` in `main.qml`) so scratchpad windows never overwrite normal app placement
    memory.
  - Dwindle overflow vacancy checks (`overflowWorkspaceWindow`) require
    `Tiling.userWindow(other) && !other.onAllDesktops && !other.keepAbove`, so sticky-floating,
    pinned, and scratchpad windows never make an empty virtual desktop look occupied.
- **Verification**: `node packages/kwin/tests/scratchpad.test.js` (run by `tools/build.d/80-kwin.sh`),
  `QT_QPA_PLATFORM=offscreen python3 packages/kwin/tests/offscreen/scratchpad_test.py` (CI `build`),
  plus the placement/tiling unit and offscreen lifecycle suites (`placement.test.js`,
  `tiling.test.js`, `dwindle.test.js`, `tiling_lifecycle_test.py`).

## Independent workspace layouts

On a backend with `applyWorkspaceLayout`, the placement provider plans all eligible frames
before applying a desktop layout. Dwindle splits the focused leaf and uses decorated minimums
to try an unequal split, the alternate axis, and then space from an ancestor. Closing or
detaching a window scales the surviving subtree proportionally into the vacated parent
(`Dwindle.planRemoval(..., scaleCut = true)`) while clamping to decorated minimums, preserving
balanced inner splits instead of skewing them toward one side. When it does not fit, the
survivor keeps its cell until a later refit succeeds.
Master/Stack keeps one configurable master and uses equal stack rows when they fit. Each row
boundary stays as close as possible to the equal split while respecting the window's minimum
height and reserving the remaining rows' minimum heights and gaps. If the combined minimums
and gaps exceed the work area, the layout is refused. A lone window fills the work area.
When the master window's minimum width exceeds the nominal `MasterFraction` column but
both columns still fit within the work area (`masterMinW + colGap + stackMinW <= area.width`),
`Tiling.planWorkspaceMasterStack` flexes the master column width inside
`[masterMinW, area.width - colGap - stackMinW]` so wide-minimum windows such as KDE System
Settings (`907x634`) still tile cleanly on `1440x900`.
Columns (`"columns"`, `Tiling.planWorkspaceColumns`) places `N` full-height vertical columns
separated by `gap` (`totalGap = gap * (N - 1)`), preserving left-to-right order and inserting
newcomers immediately to the right of the active column. Default Equal mode distributes width
evenly with water-filling against each column's `Math.ceil(minW)` and largest-remainder rounding
so the rightmost column stays flush with the work area; `Plasma Fusion: Toggle Master Column Width`
toggles Focused-Wide mode (`MasterFraction > 0.5 ? MasterFraction : 0.60`), anchored on the active
column at toggle time so pointer hover or focus changes never trigger reflows.

### Shortcuts, ergonomics, and live configuration

All tiling shortcuts are sequence-less (`sequence: ""`, assigned in System Settings > Keyboard >
Shortcuts) and route through the unified per-workspace layout engine on `applyWorkspaceLayout`
backends. On older backends without `applyWorkspaceLayout`, only the transient-session shortcuts
(`Tile Workspace`, `Use Master/Stack Layout`, `Use Dwindle Layout`, `Toggle Master Column Width`,
`Tile Focus Master`, `Tile Focus Next`, `Tile Focus Previous`, and spatial `Tile Focus
Left/Right/Up/Down`) fall back to the legacy transient tiling session; `Use Columns Layout`,
`Toggle Tile Zoom`, `Promote Window to Master`, `Toggle Window Floating`, and `Tile Swap
Left/Right/Up/Down` require `applyWorkspaceLayout`:

- **Layout selection, toggle & OSD:** `Plasma Fusion: Use Master/Stack Layout`, `Plasma Fusion: Use
  Dwindle Layout`, and `Plasma Fusion: Use Columns Layout` (`applyWorkspaceLayout` only) persist the
  active desktop's layout in
  `plasmafusion-layouts.ini` and publish via `LayoutProvider`. `Plasma Fusion: Tile Workspace`
  toggles the active desktop between its active tiled mode and `floating`, remembering the desktop's
  last tiled mode (`master-stack`, `dwindle`, or `columns`) for re-toggle instead of starting a
  conflicting legacy transient tree. If a legacy transient session is active on that desktop when a
  per-workspace layout transition runs, it is torn down cleanly while preserving its pre-tiling
  floating baselines. Refusal notifications use the symbolic `view-grid` icon name. When
  `LayoutSwitchOsd` is enabled (default `true`), explicit keyboard-shortcut transitions that settle
  and change state (`toggle()`, `selectPolicy()`, and `toggleTileZoom()`, including retried
  transient admission on older backends) show a brief Plasma OSD
  via `DBus.SessionBus.asyncCall` to `/org/kde/osdService` (`showText`); Clock Pill menu clicks,
  desktop switches, window opens, Workspace Set applies, refusals, deferred mismatches or
  supersessions, no-ops, auto-exits, and recovery
  never trigger the OSD.
  The Fedora and Arch full-profile tests read `tiling: on (<mode>)` and `tiling: off` from
  KWin's journal. `Tile Workspace` reports these events once the affected outputs have settled,
  even with the OSD disabled. Changing the preference on an empty desktop emits neither event.
  A newer layout on the same desktop cancels a pending announcement, including when a screen
  has no windows left to tile.
- **Monocle / Tile Zoom:** `Plasma Fusion: Toggle Tile Zoom` (`applyWorkspaceLayout` only)
  temporarily expands the active tiled
  window to `MaximizeArea` (keeping the Top Bar and Clock Pill visible) with a 1-window
  `applyWorkspaceLayoutDetailed` batch and raises/activates it without altering `view.tree` /
  `view.cells`, minimizing peers, or setting `keepAbove` (single-window views are a no-op, and
  KWin `maxSize` refusals abort cleanly). `expectedCellRect` feeds `view.zoomedRect` for the zoomed
  member and each background peer's last submitted rect (`view.submittedRects`) into both
  `detachManualWorkspaceWindow` and `maybeDetachExternalWorkspaceMove` so zoomed windows and
  in-place peer updates are never falsely detached while genuine external snaps on settled
  background peers still detach cleanly. Zoom stays active across non-member overlays (Launcher,
  Clock Pill, Scratchpad,
  auto-floated windows) and refits both the underlying cells and zoomed frame on work-area changes
  (`refitWorkspaceLayouts`), while auto-exiting cleanly on re-toggle, tiled peer activation,
  closing the zoomed window or shrinking to one window (closing a peer with `>= 2` windows left
  updates `view.tree`/`view.cells` in place without submitting over the zoomed window; if unzoom
  refit later fails, zoom state is preserved until refit succeeds or another layout takes
  ownership), newcomer
  admission, layout switch, context exclusion, drag/resize/float toggle, or layout mutations.
- **Drag-to-Swap tiled windows:** Releasing an interactive move drag (`onDragFinished`, before
  baseline deletion and manual detach) checks `tryDragSwapWorkspaceWindow` against
  `Tiling.findDragSwapTarget`: drops within `24 px` of any outer work-area edge are rejected so
  KWin edge-snapping always wins, while drops inside the center `60%` (`20%` inset per side) of a
  peer tile swap the two windows via shared `swapWorkspaceViewMembers` across Dwindle,
  Master/Stack, and Columns while preserving floating baselines. No-op clicks (`<= 2 px`), resize
  drags (`|dw| > 2 || |dh| > 2`), zoomed views, snapped/maximized/fullscreen/minimized/`keepAbove`
  windows, single-window views, cross-desktop/output drags, outer-border drops, and `minSize`
  refusals fall through to normal drag-to-float.
- **Master/column & floating control:** `Plasma Fusion: Promote Window to Master` swaps the
  focused stack window with the master in Master/Stack or moves the focused column to slot 0 in
  Columns; `Plasma Fusion: Toggle Master Column Width` toggles the master column between the
  configured `MasterFraction` and the alternate (60%, or 40% when configured above 50%) in
  Master/Stack, or toggles Equal vs anchored Focused-Wide in Columns. Both refresh `view.area` and
  `view.gap` on commit. `Plasma Fusion: Toggle Window Floating` floats the active tiled window
  (restoring its saved floating baseline and reflowing peers) or re-admits a floating window
  (including an `AutoFloatApps` window) into the active desktop's tile tree.
- **Cycle, spatial focus, spatial swap, and focus-on-close:** `Plasma Fusion: Tile Focus Master`,
  `Tile Focus Next`, and `Tile Focus Previous` cycle live non-minimized cells of the active
  per-workspace view. `Plasma Fusion: Tile Focus Left/Right/Up/Down` and `Plasma Fusion: Tile Swap
  Left/Right/Up/Down` use 2D spatial neighbor lookup (`Tiling.findNeighbor`) and slot swaps
  (`swapWorkspaceViewMembers`: `Dwindle.swapIds`, Master/Stack, or Columns order exchange) while
  keeping focus on the moved window. Closing the active tiled window prefers activating its
  immediate Dwindle sibling (`Dwindle.siblingIds`) or adjacent Master/Stack / Columns cell.
- **Live settings & desktop defaults:** `Options.configChanged` reloads `StackGap`,
  `MasterFraction`, `SmartGaps`, `DefaultWorkspaceLayout`, `AutoFloatApps`, `LayoutSwitchOsd`, and
  `IgnoreApps` in place, detaching newly auto-floated windows and refitting active workspace views.
  `SmartGaps` collapses the effective gap to `0` for single-window views and restores `StackGap` at
  `>= 2` windows. `DefaultWorkspaceLayout` (`floating`, `master-stack`, `dwindle`, or `columns`)
  applies automatically to newly added virtual desktops. `AutoFloatApps` and exact browser
  Picture-in-Picture overlays (`Tiling.isPictureInPicture`) remain floating by default.

### Stabilization invariants

- **Native quick tiles:** Switching the workspace to Floating leaves a manually snapped
  window on its native tile. KWin refuses a whole restore batch if any target is still
  tiled. Exclude the snapped window from the batch, including from saved floating frames.
  Keep its old position available if it rejoins before the switch. After the switch succeeds,
  KWin owns the snapped window's restore and a later layout starts from its new position.
- **Minimize & exclude reflow:** Minimizing a tiled window (`minimizedChanged`) immediately detaches
  it from the active workspace view while preserving its original floating baseline in
  `workspaceFloatingBaselines`, reflowing peers to 100% coverage and keeping minimized windows out
  of subsequent admission batches. Unminimizing clears any stale decline and cleanly re-inserts the
  window with its preserved baseline.
- **Fractional-scale click tolerance:** `detachManualWorkspaceWindow` compares against the
  frame captured at `interactiveMoveResizeStarted` (displacements `<= 2 px` on all axes are
  treated as no-op clicks) and uses `Tiling.isOwnCell(cell.rect, frame, landingSlack())` instead
  of strict equality, preventing titlebar clicks at fractional scale factors (e.g. `1.25x`) from
  falsely detaching tiled windows.
- **X11/XWayland pre-filtering:** `Tiling.isX11Window(w)` filters X11/XWayland clients out of
  per-workspace admission batches so Wayland windows tile normally while X11 clients float cleanly
  without poisoning the batch.
- **Named Workspace Sets & third-snap interoperability:** Applying a Named Workspace Set rule
  (`wsApplyRuleToWindow`) onto a tiled desktop transitions that desktop cleanly to `floating` (and
  ends any legacy transient session on that desktop) so subsequent launches do not tile over the
  set. External geometry writes on settled views (such as `plasmafusion-snap` placing a 1/3 snap)
  detach the moved window and reflow its peers while preserving terminal cell-size rounding and
  work-area-move refits.
- **Maximize and fullscreen in Master/Stack.** When you maximize a window or enter fullscreen,
  the other windows fill the available space. Restoring the window on the same desktop,
  activity and output puts it back in its original master or stack position.
  On Wayland, KWin can commit the fullscreen frame before announcing fullscreen (#394).
  It has already disabled moving and resizing at that point.
  Two windows can be fullscreen at once and return in either order without trading slots.
  If a maximized or fullscreen window closes, the remaining windows keep their relative order.
  Switching to Floating restores the saved positions and respects subsequent manual moves.
- **Reconnecting a secondary output (#395).** On an unchanged work area, the placement script
  resubmits the existing cells when KWin requests the saved floating positions or the
  positions restored on fullscreen exit during a display change. A temporary master cell
  stays separate from the user's floating position. A move back to a saved frame without
  resizing waits one event-loop turn
  for the display signal. Without it, the move still detaches the window. A panel appearing
  or disappearing can cause KWin to reissue geometry requests even on another output.
  The script refreshes cells that are still in place or awaiting a client commit so KWin
  can restore them on the next switch to Floating. Tile Zoom submits separate batches for
  the peers and the enlarged window in the same event-loop turn and waits for both to settle.
  If the enlarged window no longer fits, the script tries the underlying layout. Active
  drags, resizes and unrelated requests prevent a refresh.
  The temporary tiling session retains its separate output-change behavior.
- **Transient `Busy(3)` retries:** A `Busy(3)` answer from KWin during newcomer admission schedules
  a bounded retry (`workspaceAddRetry`) without marking the window declined or emitting a
  "does not fit" notification.
- **Layout INI hygiene & reload baselines:** `setDesktopLayout(..., "floating")` avoids writing
  explicit `=floating` defaults and cleans up entries through plasmashell `ConfigFile`, and
  `Workspace.desktopsChanged` debounces dead desktop UUID pruning. `tiler.teardown()` saves active
  workspace floating baselines to `$XDG_RUNTIME_DIR/plasmafusion-workspace-baselines.ini` and
  `restoreRuntimeBaselines()` reloads them once on startup so script reloads never capture tiled
  cells as floating baselines.
- **Explicit settlement & multi-monitor provider state:** Each workspace view tracks an explicit
  `isSettled` flag set only when KWin confirms settlement (`st === 1`, or synchronous non-detailed
  accept), preventing superseded (`st === 3`) batches from polluting `view.settled`. `LayoutProvider`
  tracks per-output tiled workspace views (`tiledViewFor` / `setSessionWithViews`) so secondary
  monitors' top bars report `tiled: true` even when focus rests on another output.

Both layouts share the Floating frames captured on entry. A rejected switch leaves the saved
policy and existing placements in place. For a new Dwindle window that cannot fit, the provider
looks once through the existing desktops for an empty Dwindle desktop on the same output
that can fit the window alone. KWin's activation decision determines whether the view follows
it; background launches announce the destination with a switch action. The provider never
creates a desktop for overflow. Without a feasible destination, it tells the user to make room
or choose a desktop.

KWin checks every submitted member before dispatch and fences later Wayland commits by geometry
request generation. An accepted workspace batch has a settlement revision; it is not settled until
every member commits its assigned frame. A client acknowledging the current configure but
committing a different frame makes recovery return to the last settled layout, or to the original
Floating frames when the tiling attempt never settled. Commits from older requests and newer user
moves do not trigger that recovery. Dispatch and client settlement are separate results.

A desktop layout follows its output's work area, which can change with no workspace signal. After an
output is added or removed, plasmashell gives its panels back after KWin's `screensChanged`, and
their struts move the area later; KWin then keeps the windows on the area's edges
(`Window::checkWorkspacePosition`). In the 0.9.0 release round (two outputs, the second disabled and
enabled again) the layout had been made on the area without panels, KWin moved the tiles to the
panels' area, and the two stack windows overlapped by 26 px; 15 s later they still did. A window's
geometry change (its frame, its requested frame or its maximize mode) now queues a check of the
desktop layouts' areas (`workAreaMayHaveMoved`), and a layout whose area moved is laid out again on
it (`refitWorkspaceLayouts`). Nothing is laid out while every area is the one its layout used, nor
while a member is being moved or resized by the user (the end of the drag asks again). The check
refits only the layouts whose area moved, and leaves a layout already waiting for a refit
(`needsRefit`) to the triggers that retry it. A layout that does not fit the new area, or that KWin
refuses, is tried once from this check while the area stays the same (`areaTried` holds the last
area tried), not again on a later geometry change or when another layout's area moves; once the area
changes, even back to one tried before, it is tried again, and the other refit triggers still try
it. With no desktop layout, no check is queued. `tiling_lifecycle_test.py`
(`desktop-layout-workspace-dwindle`, step 10q): after the settling pass has run, the area shrinks by
46 px and the bottom stack window moves up as KWin's edge-keeping moves a window, and the three
tiles must fit the new area (without the check the step waits five seconds and fails); a refused
layout on a moved area is tried once and not on the next geometry change, nor when another desktop's
area moves (that desktop alone is refitted); no layout is submitted while a member is being moved,
and after the drag ends the three tiles are laid out on the new area. In a container session (Fedora
44, KWin 6.8.4-pf1, two 1440x900 outputs, a Master/Stack desktop with three windows), disabling and
enabling either output leaves the tiles inside one output's work area without overlap; before, they
overlapped after each output came back. Another window of the layout may become the master after an
output goes and comes back (the windows rejoin in the order KWin moves them).

The `dwindle.test.js` and `tiling.test.js` planner tests cover proportional removal scaling,
Master/Stack minimum flexing, Columns water-filling and flush right-edge rounding
(`planWorkspaceColumns`), Drag-to-Swap center-60% and 24 px edge-margin hit-testing
(`findDragSwapTarget`), X11/PiP/auto-float filtering, `SmartGaps`, and 2D spatial neighbor lookup.
The offscreen lifecycle suite (`tiling_lifecycle_test.py`, including
`workspace-layout-regressions-harness.qml`) covers desktop policy persistence and INI pruning,
unified shortcuts, minimize reflow, fractional-scale click tolerance, X11 filtering, `WorkspaceSets`
and scratchpad interop, `Busy(3)` retry, live config reload, reload baseline preservation, explicit
settlement, multi-monitor provider state, third-snap detach, all P1 tiling ergonomics, and P2/P3
Monocle/Tile Zoom (including the full auto-exit matrix), Drag-to-Swap, Layout Switch OSD gating,
and Columns mode.

## Dynamic-tiling feasibility (2026-10-23)

The following paragraphs retain development checkpoints on their identified source baselines.
The maintained fork, shipped tiling behaviour and remaining qualification limits are documented
above and in [docs/DEFERRED.md](../DEFERRED.md).

### Native ownership development checkpoints

#### Guarded assignment, membership, and X11 transitions

- **Compatibility setter and guarded pointers:** The isolated native-ownership lane also tests the
  deprecated `Window.tile` compatibility setter. A refused manual destination must leave the
  previous manual assignment and geometry unchanged. Direct and Qt-property calls are covered with
  Wayland and X11 clients, alongside successful cross-desktop and explicit-null controls. The
  cancellation continuation retains the Window and guards the destination against destruction, newer
  cancellation/geometry intent, and committed-only changes; pending/committed owner tests cover
  these checks, and cancellation does not mean restoration has completed. Post-management cleanup
  and broader owned-state validation were tracked as separate NT02.5 leaves, and the public
  state/completion API as NT04 work. The previous manual Tile is tracked with a guarded pointer
  across destination management so its destruction prevents a later cleanup call on the freed
  object (lifetime protection only; private native-operation receipts and newer-intent-safe cleanup
  followed separately).
- **Window-bound assignment fence and membership revision:** An immutable Window-bound assignment
  fence observes versioned Window state and retains its lifetime without granting mutation authority
  or exposing a scripting entry point. The fence also observes a per-window membership revision:
  every actual tile membership change of a window (ordinary or transient) advances it before the
  corresponding notification, and otherwise-valid public membership no-ops (managing an existing
  member, unmanaging or forgetting a non-member of an ordinary tile) record the same intent under a
  conservative same-window rule; refusals and internal misses of an evacuation record nothing, and
  saturation counts as exhausted. Transient admission snapshots the revision after its membership
  add and treats a change across its publication as supersession; public membership paths kept their
  bodies until the guarded ingress.
- **Guarded maximize normalization and qualified cancellation:** Guarded maximize normalization
  serves ordinary assignment by making recorded writes and guarded child calls instead of public
  unmaximize, refusing without effect where the backend would refuse (an owner or active request,
  unresizable window, rule-forced maximize, interactive or electric-border operation, recursion
  guard, missing headroom, backend without guarded requests), capturing restore with the exact
  legacy formula, and returning a receipt carrying operation provenance (requested-mode revision and
  frozen size limits); after its mode write every stop is a supersession (X11 kept its legacy path
  here). The public cancellation boundary has a qualified variant for guarded ingress whose
  checkpoint is taken after callback-free writes (placement stamp, plus transient membership removal
  and association detachment for an owner) and validated once after release notifications and
  finalization, threaded through the controller's release and the window's own revoke path without
  counting increments; pre-stamp exhaustion is refused, foreign changes or window deletion make the
  continuation stale, and a current continuation is reported even when release cannot finalize,
  leaving the owner for entry refusal.
- **Guarded requested-association and Tile membership ingress:** A read-only preflight refuses
  before any mutation a transient tile, a backend without guarded requests, an owner or active
  request, an unconsumable transient marker, an interactive operation, normalization refusals for a
  maximized window, and insufficient conservative headroom. An equal association is an
  operation-owned no-op; otherwise the step takes its snapshot, runs guarded normalization when
  needed, captures restore through the guarded writer, writes the association under its own
  checkpoint, requests geometry through the guarded request, and discharges the association write's
  obligation (quick-tile protocol state and notification behind live-window, association-revision,
  destination-identity, and marker rechecks) before finalizing; invalidating callbacks supersede the
  operation while the write stands. Tile membership ingress follows the same shape (refusals before
  mutation for backend, transient tile, unresizable/applet window, desktop mismatch, non-live
  destination, follow-up preflight, headroom; callback-free worklist evacuation with retained Window
  and frozen destination context validated after every notification; checkpoint-sealed writes and
  chained association step; destroyed destinations never read as explicit null). Public `manage`,
  `unmanage`, and `forget` establish their operation after mutation-free rejections (qualified
  cancellation first; refusal without effect falls back to legacy; supersession stops with `false`),
  while misses and deleted members keep legacy membership-only paths, and the outer quick-tile
  boundary verifies preparation currentness before public management runs. The deprecated
  `window.tile` compatibility setter consumes this guarded ingress with its own preflighted
  continuation (reserving original cleanup headroom and null-association preflight, consuming
  ingress and original cleanup on currentness without retry or refreshed checkpoints, falling back
  to legacy only for unsupported backends, exhaustion edges, or effect-free refusals).
- **X11 guarded paths and decoration transitions:** X11 takes guarded paths for windows needing no
  unmaximize (synchronous geometry publication sealed before callbacks, immediate tile commit via
  carrier so a superseded request still publishes a still-current association, both budgeted before
  mutation; unmanaged windows and blocked geometry updates keep the legacy remainder) and normalizes
  maximized undecorated windows as a recorded operation (one saturating mode writer, receipt pinning
  revision and full geometry constraints including rule limits, resize increments, base size/aspect,
  strict-geometry rule, decoration state/policy, client frame extents, and Xwayland scale; guarded
  restore and geometry request; live-window/revision-gated mode publication; decorated windows,
  borderless-maximized policy, fullscreen windows, and invalid restore rectangles initially stayed
  on legacy). Decoration transitions were then brought into the operation via an explicit recorder
  bound to the decoration incarnation before initial state application (recording border-hook
  workspace checks via read-only `checkWorkspacePosition`, gravitated frames, update checks, and
  frame-extents updates), avoiding geometry-update blocks, revalidating incarnation generation and
  policy revision after every callback-producing step, bounding reaction sequences, establishing
  post-transition constraint receipts, committing client/buffer rectangles in one guarded request
  without announcing legacy intermediates, and refusing decorated windows with a requested quick
  tile before mutation. Supporting prerequisites included making `checkWorkspacePosition`'s
  computation a read-only decision while keeping legacy wrapper behaviour, adding a saturating
  decoration generation advanced before observers run while holding the displaced decoration, and
  routing the X11 decoration policy through one saturating versioned writer.

#### Wayland publication, transient requests, and admission

- **Private native commit and restore-field writers:** A private native commit step validates the
  checkpoint and current requested association, capturing its result before notifications and
  discarding superseded callbacks without rollback (covering committed association state only).
  Saved restore-geometry and fullscreen-restore field changes advance the private continuation
  revision before notification through guarded writers that keep equal writes as no-ops and preserve
  empty/invalid sentinels without cancelling ownership or requesting geometry.
- **Wayland synchronous publication and requested-state synchronizer:** The private Wayland
  publication step handles synchronous committed client/frame/buffer/output updates, advances the
  continuation revision before callbacks, leaves interrupted notifications pending for an explicit
  guarded drain (taking a new publication generation without moving placement), and rejects stale
  callbacks without refreshing checkpoints. The requested-state synchronizer freezes target output
  properties, versions requested rectangle/output, property, and pending-synchronization changes
  before callbacks, can finish an interrupted same-output synchronization without allocating a
  geometry-request generation or emitting `requestedGeometryChanged`, and refuses existing transient
  ownership without release.
- **Backend geometry request and transient request orchestration:** Building on the synchronizer,
  the private backend geometry request reserves generation, synchronization writes, committed
  geometry change, and publication generation before mutating anything, validates checkpoints at
  every callback boundary, handles immediate publication vs queued client configures (`Move`,
  `Resize`, `MoveResize`, promoting `Move` during an unsubmitted resize), and restricts access to
  `xdg` toplevels. The private transient request runs on those guarded steps (guarded restore
  writer, fenced association install, owned geometry request deriving the target and dispatching a
  full move-resize), carrying the borrowed request across restore, synchronized output-property
  writes, Xdg dispatcher, and Wayland publication (moving progress to `Requested` at allocation,
  validating quick-tile and final requested-tile notifications, rejecting headroom/backend issues in
  preflight, rolling back only this attempt's association on later child refusal, and gating
  transient commit on client completion by ownership record).
- **Qualified continuation and controller admission:** Applying ownership exports a qualified
  continuation translated while the request still exists (preserving the checkpoint with ownership
  provenance bound to generation, native sequence, progress, request generation, target, and caller
  admission constraint) and validated after request destruction so nothing is ever refreshed.
  Controller admission consumes that continuation: it preflights eligibility and headroom for the
  complete synchronous path (including failure cleanup) before reserving or publishing membership
  (ordinary membership anywhere remains ineligible, X11 is refused before reservation), seals a
  checkpoint with controller, tree, window, generation, writer/provider, and context validity after
  callback-free membership writes, validates both membership notifications, requires the native
  receipt and current continuation after request destruction, releases only this generation on later
  failure, retains restoration barriers for `Requested` attempts, and keeps unavailable records on
  writer loss rather than permitting reuse.
- **Controller-owned release and placement-writer reservation query:** Release tests verify every
  notification across pending and committed admission (generation and floating frame retained,
  transient membership and matching associations detached, writer barrier intact; checkpoints can
  retain logically closed Windows keeping reservations and deferred manual updates blocked until
  destruction; selective Qt-property rows exercise the same supersession checks). The internal
  placement writer can inspect an exact `Restoring` reservation by owner UUID and generation without
  mutating it, distinct from its `Owned`-phase query.

#### Explicit restoration, configure serials, and decoration bridge safety

- **Explicit-restore claim and untile-or-restore routing (fork PR #10):** A private explicit-restore
  precursor claims one Window-local sequence before release callbacks (carrying Window identity,
  ownership generation, and release checkpoint without storing a self-retaining fence on the Window
  record; failed post-allocation claims stay consumed; manual cancellation/commit intent and
  effective membership/output changes invalidate it while native configure commits keep origin
  distinction). Fork PR #10 routes the explicit untile-or-restore action through this machinery with
  a five-value consumption (started, stopped, in-flight, no-start, not-owned), keeping the ordinary
  ladder for unowned windows and consuming duplicate/no-start arms without legacy fallthrough.
- **Restore request and configure completion (fork PR #11):** The private restore request consumes
  the original claim checkpoint once under restoration provenance, requires ordinary mode and exact
  feasible `A` on the recorded output, records the allocated native geometry generation before
  synchronization callbacks, checks active wrapper, unused generation, exact target, and `MoveResize`
  mode, refuses duplicates without cancelling the original, and distinguishes `Queued` vs
  `Published` requests. Fork PR #11 completes dispatched restorations on their own boundary: an
  acknowledged client-committed configure clears the restoring record and reservation and installs
  the writer's restore watermark; a configure-less published restoration settles on the next client
  commit; cancelled, superseded, or stale configures never complete anything.
- **Configure ACK selection, geometry origins, and pending snapshots:** Configure acknowledgements
  select one exact `uint32` serial in queue order across serial wrap (ignoring unknown/ambiguous
  matches), detach the selected prefix before destroying old configure objects (guarding against
  decoration-release reentry and tail disposal with per-dispatch generation and consumed-ACK
  tracking). Each geometry allocation records a value-only origin copied into native configures so
  obsolete/unknown content during restoration stays at the committed position without overwriting
  `A`, current restoration cannot let client dimensions replace `A`, and no-ACK content retains its
  origin. A separate pending snapshot carries unfinished decoration, scale, and committed-mode work
  across nested dispatch, blocking new admission and supplying fullscreen interpretation while
  guarded synchronization and association commits preserve newer claims and manual placement.
- **Maximize-capable claim and decoration bridge safety:** A separate maximize-capable claim
  normalizes horizontal, vertical, or full maximize (including pending committed modes) before
  requesting the floating frame for CSD and surviving same-identity SSD (refusing fullscreen,
  borderless-maximized policy, and returning/replacement decorations), using explicit stages and
  revision-bound backend state without legacy fallback. Returning-decoration guards snapshot one
  decoration settings instance before notifications, stop after nested reads or destruction, and
  emit stable local payloads so older reads cannot re-enable app-menu services or announce stale
  completion. Decoration recreation visits a snapshot of guarded windows in workspace order, skips
  deleted members, retains the visited window across its callback, and defers newly mapped windows.
  Nested bridge reconfiguration requests are coalesced into one queued pass once the outermost
  operation unwinds (preserving the previous plugin until then). The bridge borrows rather than owns
  the decoration plugin's shared Qt root factory, dropping only its reference on switch/disable and
  reloading on next reconfiguration if destroyed externally.

#### Owned maximize/fullscreen toggles and Memcheck profile

- **Owned maximize toggle:** Before the first callback, the toplevel decides whether to act as owner
  from a live ownership-validity predicate (same generation, `Owned` phase, nothing executing or
  releasing, valid writer/provider/reservation, live tile in a current context, matching single
  desktop and move-resize output, unchanged association) and a mode-aware plan ensuring every
  released axis can return to the managed extent under client size limits (interactive/electric-border
  operations, caller-supplied restore rects, unusable records, or infeasible extents fall back to
  legacy release; an owner is never silently enlarged or recentred). The owned path emits
  about-to-change, revalidates fence, ownership, feasibility, and requested-mode revision, writes
  mode, treats each decoration signal as a guarded callback boundary, requests maximized axes from
  maximize area and released axes from the frozen managed rectangle via the owned geometry entry
  without touching restore fields or tile, treats mode publication as a guarded obligation with no
  post-supersession legacy fallthrough, and commits kept associations on configure acknowledgement
  (X11 remains separate).
- **Owned fullscreen toggle:** Uses the same ownership-validity predicate before the first callback
  (interactive ops, different client-requested output, or lapsed records fall back to legacy), writes
  requested state, configures decoration as a callback boundary, revalidates fence, ownership,
  separately versioned state/output intent (nested output-only requests do not suppress state
  publication), frozen requested-output identity, and maximize revision. Entering stores the owned
  exit rectangle through the guarded fullscreen-restore writer and requests fullscreen area through
  the owned geometry entry. Exiting checks feasibility for every non-maximized axis (exact for
  undecorated, enforced minimum then exact once restored decoration is configured; infeasible exits
  with unchanged hints hand off to legacy while changed hints stop and superseded operations never
  reach legacy) and returns to the frozen rectangle. Explicit untile-or-restore routes an owned
  fullscreen window to the owning layer, leaving requested/pending fullscreen as owner and releasing
  only if the exit completed as the current intent.
- **Memcheck labelled profile and startup fixes:** The lane's Memcheck runs use `QT_HASH_SEED=0` in
  Valgrind only so Qt 6.11.2's AES short-string 16-byte load does not trigger address-dependent
  reports outside KWin code (`QT_NO_CPU_FEATURE` cannot be used because Qt 6.8–6.11's feature-name
  table has leading spaces its parser does not skip); ordinary randomized functional runs stay
  unchanged, and clean Memcheck runs under this profile do not qualify the AES path. Two startup
  initializer defects found by the lane (an `Options` boolean and the test fixture's relative-tablet
  flag) were fixed on `fix/startup-initialization` (`136c04f435704ce5d9d1593ea35913862f2572bb`) and
  landed in the maintained fork as `9c6fb381`.

### Historical Gate A probe (2026-10-23, resolved by the full-profile KWin fork)

> **Status:** Resolved. Dynamic tiling now ships via native ownership in the opt-in full profile on
> Fedora 44 (since 0.8.0) and Arch Linux (since 0.10.0) using the `archledger/kwin` fork
> ([`docs/full-profile.md`](../full-profile.md), [`docs/DEFERRED.md`](../DEFERRED.md)). The
> original 2026-10-23 Gate A probe below is retained to document why the temporary-tree stock-KWin
> workaround was rejected.

The test-only `tests/vsession/auto_tiling_probe.py` and `scenario-auto-tiling.sh` originally
characterized a temporary-tree candidate on stock KWin: replace the custom tree and rebuild the
saved layout when finished.

On KWin 6.7.5 and 6.7.91 (both with Qt 6.11.2), four native master-stack leaves were accepted
without stealing focus and unmanaging them restored their original floating frames. However,
replacing the tree also altered an existing manual window's tile and wrote the replacement to
`kwinrc`. After a deliberate `SIGKILL` of the private compositor and reopening the same disposable
HOME, both versions loaded the replacement rather than the original layout. That failure rejected
the temporary-tree approach on stock KWin and motivated the native-ownership design in
`archledger/kwin` (issue #115, completed 2026-11-14).

To reproduce the historical stock-KWin probe in an existing local test image, use fresh names and
disposable paths:

```sh
name="tiling-gate-$(date +%Y%m%dT%H%M%S)"
seed="$PWD/build/$name-seed"
persist="$PWD/build/$name-home"
test ! -e "$seed" && test ! -e "$persist"
mkdir -p "$seed/pf-tools" "$persist"
cp -a tools/. "$seed/pf-tools/"
cp packages/kwin/tests/vsession/auto_tiling_probe.py "$seed/auto_tiling_probe.py"
touch "$seed/tiling-gate-crash"
PFV_IMAGE=localhost/plasma-fusion-test:f44-6.7.5 PFV_OUTPUTS=2 PFV_HOME_DIR="$persist" \
  tools/vsession/cvsession.sh "$name-crash" \
  packages/kwin/tests/vsession/scenario-auto-tiling.sh "$seed" 1440x900 150
PFV_IMAGE=localhost/plasma-fusion-test:f44-6.7.5 PFV_OUTPUTS=2 PFV_HOME_DIR="$persist" \
  tools/vsession/cvsession.sh "$name-reopen" \
  packages/kwin/tests/vsession/scenario-auto-tiling.sh "$seed" 1440x900 120
```

Use `localhost/plasma-fusion-test:f44-6.8beta` for the second lane and verify its actual package
versions. Read `vsession-out/NAME/result.json`: `characterizationChecks` tests whether the experiment
ran as intended; `acceptance` and `gatePassed` report preservation separately. The first session
must produce `interruption-sent.json`, confirming the kernel accepted SIGKILL through a pidfd for
the verified private compositor. A missing receipt makes that interruption trial inconclusive;
the wrapper's status line alone is insufficient. The reopen phase records the observed failure
before rebuilding the disposable fixture. The wrapper's final exit code alone is not a verdict.
The probe refuses to run outside a matching private container HOME/runtime and targets only its
same-UID ancestor compositor with the exact private socket. It never signals the logged-in KWin.

## Verification

Offline (laptop):
- `qmllint` on every QML file (only the expected "org.kde.kwin not found" import notes: KWin
  registers that module at runtime); `node --check` on main.js; XML parse of main.xml/config.ui;
  the build script checks ids and structures. Build is deterministic (plain copies).
- `node packages/kwin/tests/placement.test.js` (the build runs it when node is installed): the
  placement rules - identity (desktop file over class, lowered), the file's round trip and broken
  records, the centre test (a between-screens gap, a screen left of the origin), the 8 px stack
  guard, size-only mode, the ignore list (app id and window class), windows held by a rule (forced
  position, forced or fixed size), the teardown write (a change made while a write was in flight),
  the record's rounding, the settled test against `requestedGeometry` (missing property, a
  pending move or resize, an empty requested size, X11 rounding under 1 px, malformed values), and
  the maximize asked for but not yet taken (`maximized`, `requestedMode`: a full or partial
  maximize pending, a restore pending while the frame is still maximized, a signal without a usable
  mode, no tracking at all), and the native-writer rules (a refused registration disables the
  memory, the one-key-per-window identity binding, the per-app event sequence the writer orders
  globally, the cache reconciling from the writer's entry - a deferred update that became visible
  after its barrier ended wins, and the restore reads the refreshed entry - and the rounded,
  representable submission rectangle).
- `node packages/kwin/tests/workspaces.test.js` (the build runs it when node is installed): the
  dynamic workspaces' rules - which windows hold a workspace (every exclusion), the plan (GNOME's
  cases, an empty one in the middle, the shown one, each screen's shown one, `KeepFirst` and its
  bounds, its automatic default (named workspaces at the start kept, the script's own numbered ones
  not, an explicit value winning), KWin's ceiling with removals making room), 5000 random states (never an occupied, shown,
  kept or the trailing empty workspace removed, one always left, a second pass a no-op), the
  timing gates, the numbered names and their ownership (a user's "Workspace 3", a name changed
  since, another desktop's id); `alive()` with an open, a closing and a destroyed window and
  `null`, the view of a destroyed window (neither counted nor watched), `heldBefore()` (whether a
  window that closed held its desktops, which starts the grace after a close), and that no file of
  the script reads a window's `deleted` outside `alive()` (#184).
- `node packages/kwin/tests/attach.test.js` (the build runs it when node is installed): the attached
  dialogs' `main.js` run whole against a model of KWin's scripting (`readConfig`, `workspace`, and
  windows whose reference, once destroyed, reads every property as undefined, fails every write
  and has signals that refuse connect and disconnect, as Qt 6.11's QObject wrapper does in strict
  code): a modal dialog placed centred under its parent's title bar; a parent destroyed while its
  dialog is attached (the dialog is let go, not placed from undefined geometry); a dialog with its
  title bar hidden that is destroyed before its parent closes (its disconnects fail and are caught,
  nothing is written to it, the parent's entry and handler are still removed); a closing dialog and
  one dragged away; `eligible()` with a destroyed dialog or parent; `alive()`; and that no file of
  the script reads `deleted` outside `alive()` (#184). Each of the five guards put back to a bare
  `deleted`, and `detach()` without its catch, fails it (2026-11-15).
- `node packages/kwin/tests/snap-groups.test.js` (the build runs it when node is installed): snap
  groups - forming a group from the picks, a window in one group at most (joining another
  arrangement moves it), membership and zones changing together (a window left alone by a transfer
  is forgotten with its zone), leaving and a group of one ending, the checks asked at use
  (`holds`: tile, settled rectangle, place, maximized; `fillValid`: desktop, activity, work area,
  layout family; `sharedActivity`), the zones' fill order (wrapping,
  skipping held zones) and the thirds' zone test (a terminal a few px smaller still counts).
- Offscreen renders with a stand-in `org.kde.kwin` module (`packages/kwin/tests/offscreen/`,
  PySide6 + private Xvfb display, private HOME): `run.sh STAGE_HOME switcher-harness.qml OUT.png
  [dark=false count=N otherDesktop=N current=N]`, `snap-harness.qml mode=flyout|picker`. Measured
  against the board render: card 170,268 1100x316 (board 170,268 1100x316), tabs, rows, key caps
  within 1-2 px (`tests/compare.py` for side-by-sides). Edge cases rendered: 30 windows (scrolls to
  the selection), 0 windows, 2 windows, all windows on another workspace.
- `QT_QPA_PLATFORM=offscreen dbus-run-session
  --config-file=packages/kwin/tests/offscreen/session-bus.conf -- python3
  packages/kwin/tests/offscreen/snaptest.py STAGE_HOME` loads the built snap script and outline
  in Qt. It checks flush outer edges, inner gaps, thirds/portrait rows, offset/odd work areas,
  picker geometry, existing tiled windows, native geometry updates, shared-split resize and
  leaving an interactive move or tile, and the quick-tile root: found by class name and by shape,
  roles from the shape with the children in another order, a ninth child, another desktop's
  custom root with quick-tile-shaped children never taken for it (script and outline; the 0.4
  test of eight children fails 4 of these), and the outline's settings: not read again when it
  shows, read again when KWin reloads its configuration and then back to the default (`Options`
  stub; with the 0.4 outline 6 checks fail: it read the new gap on show, then kept it from the
  data engine's cached result, which the later geometry checks inherit). The geometry checks set a
  6 px gap; the default, none, has its own: the script's, the outline's before and after it reads
  its settings and for a gap that is not a number, and the settings dialog's (`main.xml`,
  `config.ui`); each fails with its old default of 6 (2026-10-16, 65 checks). Build the stage
  with `STAGE=STAGE_HOME tools/build.sh kwin`.
 - `QT_QPA_PLATFORM=offscreen python3
   packages/kwin/tests/offscreen/tiling_lifecycle_test.py [PACKAGES_KWIN_DIR]` (CI `build`, on
   the snap geometry step's stage) loads the real placement `main.qml` in Qt with the stand-in
   `org.kde.kwin` module and a mock of the fork's `TransientTilingApi` facade, then drives the
   tiler's whole native lifecycle through the Tile Workspace shortcut: the tree created and the
   master admitted before any stack geometry write (invariant 8; the mock snapshots the stack at
   `createTile`), the configured `MasterFraction` reaching the native tile, the endpoint-rounded
   column the script writes, a window joining live, the untoggle (floats back, the master's
   `restoreWindow`, `releaseTile` with the admitted generation, and no second teardown when
   the release reports the tree's end), a refused admission (its tree released), a cell
   landing a fraction of a pixel off on a 133% output (still the tiler's own), a facade
   without `restoreWindow` (the tiler off, the memory's transport intact), a facade with it
   but without `floatingFrame` and `settleWindow` (no record for the toggle; a session where
   the memory has the window's own place), the native
   `treeChanged`
   teardown (floats back, no release of an ended tree, the next toggle lays out again) and a
   refused tree (no admission, no geometry write); a run (`scenario: "refused-provider"`) has the
   writer refuse the provider registration with the fork's null UUID (the memory never loads;
   2.5 s after a toggle, past the script's 2 s timers, the writer has had no other call, read-only
   ones included, and no shell script call went out); two runs (`scenario: "unload"`) make the
   script as KWin makes a declarative script - its own context with the `KWin` property,
   owned with the component and the root object by one object (`KWinScript`) - and unload it
   the same way, the context first, past the memory's quiet second: once in a live session,
   once with the master released by the native layer in between. The session's end is all
   the facade is asked for (`restoreWindow` and `releaseTile`, or the released master's
   `settleWindow` and `releaseTile`), the stack is back on its float, nothing of the script
   answers afterwards, and no TypeError or ReferenceError is printed at all (before the
   teardown's fix the process died with KWin's segmentation fault); a further run (`scenario: "released"`)
   drives the master a native teardown released without restoring it, against a mock of
   `settleWindow` and `floatingFrame` that answers as the fork does: a master the native
   layer is restoring (left to it), one returned from its fit and settled, one in the user's
   hand (left there, settled when the drag ends, recorded where it was put), one released
   onto another automatic rectangle (returned), one the user was resizing (not moved until
   let go), one held while maximized and settled when it is back, a held record settled by
   the next toggle, the admission's retries (accepted on a later attempt, bounded, dropped
   by a newer press), an unsettled master left out of another session's stack, a second
   window of the master's app (the mock's writer reports the key's second window as the
   fork's does: the master released at once, the tree's end queued; the new window is given
   no cell, keeps its place and records nothing; the same for a window that opens after
   the master closed, before the tree's end), a press in that gap (no explicit restore, the
   tree released, the master returned and settled), a float given back while the cell's
   configure is in flight (asked for once more when KWin takes the cell as its request, not
   a second time, not while KWin still asks for the float, not out of the user's hand, not
   after the bound; the cell never recorded, by a change, a toggle or the close; a member of
   a new session left on its cell), the float a window brings into the next session (the
   last session's while it stands on that session's cell, KWin's request while the frame is
   in flight), the app's remembered place being another window's (the mock's writer admits
   a window only from the app's entry, refuses a key two tracked windows share and a window
   of another output: the toggle records the master's own place first; nothing is recorded
   beside another window of the app - one the writer holds under the key included -, of a
   window the native layer keeps a record of (by the first attempt or a retry), or in the
   quiet second; a window the user put on the tile's rectangle is recorded there and
   admitted), a window the native layer keeps a record of left out of the stack (awake, and
   restored from minimized during the session), a late cell after the user's move (back to
   where the window was moved, not to a frame in flight), a new window of the app not
   restored onto the float a returning window is going back to, a press with the active
   window
   on a screen other than KWin's active one (that window's screen is tiled), a master sent
   to another output
   (returned to the float the record carried there), a float on a display that is gone
   (never applied, then applied when the display is back), a released master and a tiled
   master that close and are destroyed (the mock refuses a destroyed window as the
   compositor does) and the script destroyed while a record is held (nothing stays
   connected). Each step waits for the condition it checks, not for a fixed time; after the settling second, the joined
   windows' saved floats - never a cell - are what the memory recorded (invariant 7), and
   the shortcut invoked on another desktop while a session lives tiles the invoked view even
   though the untoggle's activation carried the current desktop back (the stub emulates that
   in its restore hook), an ignored app's live join records nothing, and a reflow-starved
   member's late cell commit is quieted by the float restore. Mutation-checked: skipping
   `admitTile`, skipping the untoggle's `releaseTile` and ignoring the teardown each fail it.
   Every run also follows the script's layout provider (see "The layout provider's state"):
   its revisions run 1, 2, ..., one per change and each a real one, and no two runs share its
   lifetime label. The default run checks it at every toggle, untoggle and native teardown (a
   live join, a refused tree and a refused admission move nothing; the press on another
   desktop ends one session and reports the new one on the invoked desktop), the facade
   without `restoreWindow` and the refused registration stay incapable (the latter keeping no
   token), the unload runs see it go offline once, before the teardown, a run
   (`scenario: "late-memory"`) has the writer answer the memory's first read with nothing
   (incapable until the read retry finds the memory) and one (`scenario: "provider-rules"`)
   checks the provider's own rules without the script. Its identity name is checked against a
   stand-in `org.kde.plasma.workspace.dbus` (`tests/offscreen/lifecycle-stubs/`, on this suite's
   import path alone and found before the system module, so nothing reaches a bus; any other
   offscreen suite gets the system module): every run asks for it once, without queueing; the
   default run grants it and sees the owner read only then; the unload runs see the
   retirement release it once; and the provider-rules run refuses it, answers a bus error, an
   owner that cannot be read or is no unique name, and retires before the answer and before
   the owner's - none makes an identity, and the driver reads each refusal from the journal once.
   A run (`scenario: "read-pipeline"`) drives the read side on the real script: the wake
   shortcut, named and with no key, toggles nothing; no read before the identity is ready, one
   when it is, for the shell's owner, and none more for the wakes before it; three wakes during a
   read make one later read; the read goes to the shell's unique connection only. The harness
   runs the reader script itself against fake panels as the shell would - 16 of 17 widgets, a
   request of 2048 characters kept and one of 2049 dropped, malformed JSON, out-of-range
   consumers and requests and other applets' widgets skipped, only the intents' fields copied (the
   epoch and the view's two ids, a set's mode and handle, nothing else), a hostile consumer label
   intact, and an inventory of the clock's widgets with the empty fields, incomplete past 16 - and
   the provider's own checks keep the version-1 queries and refuse the rest with their reasons, a
   prepare without its frozen context as `malformed`.
   An owner that is no unique connection, a failed lookup, a failed read and eight malformed
   answers - not JSON, a bare list of rows, rows without the script's start or with a start that
   is no number, 17 rows, an inventory with no rows or with rows that are no list, and a
   well-formed answer with a new request one character longer than `answerLimit` - each end the
   read and keep the requests and refusals, while an answer exactly that long is read as any
   other, and the reader's longest answer found (16 requests of 2048 characters, each a list of
   `1e20`s, which it prints as 21 digits each: about 142,400 characters) fits the limit; after a
   retirement nothing is read, they stay, and the shell's late answers reach neither them nor the
   journal. The driver counts the journal's lines.
   A run (`scenario: "publication"`) drives the publication side on the real script, with a
   second output on the session's desktop and activity. The first read's five rows - two
   requests on the session's output, one on the second output, one for an output KWin does not
   have, one refused - get one call on the read's connection, whose script, run against fake
   panels as the shell would, writes each clock widget's response field (General group) with
   exactly the frame wanted, a hostile consumer label intact and no raw line separator in the
   code. A wake and a state change during that publication wait for it; its answer that the
   shell wrote four of the five confirms none, so the toggle then goes to all five, tiling only
   the two on the session's view; a read with nothing new writes nothing; an untoggle during a
   read goes out at the read's end; a widget no longer read is forgotten and, read again, told
   again alone; a new request is answered alone, at the same revision; a failed publication
   lets the wake during it read and writes its frame again; another shell is told everything,
   and a toggle then goes to the two widgets on the session's view and never to the one on the
   second output. With the session on, each view change - as KWin
   signals it, with no read - goes out at once, at a newer revision, to the bars it changes: the
   session's output on another desktop (no bar there tiled; a request after it is answered
   alone), the desktop back while a read is out (the read, back in the same turn, answers with
   the stored view at its revision, and the change follows at a newer one), the activity
   switched with the second output on a desktop of its own in one turn (one step; no bar on the
   other activity tiled; `currentDesktopForScreen`), the activity back, the second output
   unplugged (no view) and plugged back; a signal that changes no bar's view moves nothing, nor
   does a change of an output whose only bar has left the read, which is told the view as it is
   when it comes back; a request that names another output is resolved for it. Off and on in
   one turn tell nothing, and two changes in one turn go out once. The retirement, with that
   publication still outstanding and a state change and a view change queued before it, moves
   the revision, sends the offline frame to all five, then releases the name; neither queued
   change nor a view change after it moves or publishes anything, and the late answers - the
   outstanding publication's among them - reach nothing.
   The refused-provider run reads one request and gets an online answer that is not capable,
   and the unload rows check that the name goes last, after the offline state's revision, with
   no frame when no request was read. The driver counts each publication's line with its frames,
   what the shell wrote and its length, the failed one's and the offline frames' once each, and
   finds no call there over the time limit.
   A run (`scenario: "unconfirmed"`) has two bars on the session's view: the session's start goes
   out to both and fails, and the session's end, which brings each bar's frame back to what the
   shell confirmed last, goes out to both, as the failed publication confirmed neither.
   A run (`scenario: "prepare"`) drives P5's prepared target on a provider of its own, the shell's
   popups, panel, desktop and a dialog of its own, a foreign popup and one of PID 0 as fake
   windows with the fork's kinds and PIDs. Before the shell's PID is known a PID-0 popup is not
   the shell's, a prepare is refused `unavailable`, a query's frame beside it as it was, and the
   PID is asked of the bus beside the read; a prepare without its frozen context - a view missing
   among them - is `malformed` at each bound, one on the bounds is taken, and an incapable
   provider refuses. A popup opened from the app then prepares the app as its target, decided
   once: read again, nothing new; the popup activated again, no change; another payload,
   `conflicting-request`; a lower number, `stale-request`, which frees the slot and ends the
   preparation. Another widget's prepare is `busy` and stays so once the slot is free, and a new
   consumer on a widget is handled afresh; another lifetime's epoch, a desktop or activity that is
   not current and an unknown output are `stale-context`; an app, a foreign popup, the shell's
   popup on another output, the panel and a popup whose activation went unseen confirm no focus.
   With no app remembered (a dialog of the shell's clears it), from another popup or with the app
   on another output there is no target, nor when the app was minimized or left the view after
   its popup opened; from the panel or the desktop while the app is remembered there is; another
   widget's `set` naming the holder's handle is `stale-context`, a set without its mode and handle
   is `malformed` at each bound, and an unknown intent is refused `intent`; `unavailable` comes
   before `busy`, and `busy` before an unconfirmed focus. The completion rides a newer state frame.
   A focus change, the popup closing, the target leaving the view or turning into no eligible app
   (eleven ways, closing among them), a desktop or activity switch, the output replaced by one of
   the same name and a new shell connection (which forgets the app) each end the preparation, told
   at a newer revision. The shared-popup trade-off is pinned: a prepare while another popup from the
   same app holds focus is prepared, and the next focus change frees the slot. A failed, incomplete
   or inconsistent read (an empty widget it does not list, a row's widget missing or empty, a row
   twice) keeps the slot; the holder's next request (a refused `set`, a malformed one, one older
   than the preparation, a query reusing its number) and a withdrawal free it and end its
   preparation's frames, with no revision step, and so does a widget gone. A PID answered for a
   connection no longer read from is not kept; both serials refuse when exhausted; a later lifetime
   refuses the saved prepare and a saved set `stale-context` before it knows the shell's PID,
   prepares under its own epoch and, retired holding the slot, keeps nothing prepared; a lifetime
   started while the app holds focus prepares it from a popup opened from it, and one started
   while a popup holds focus takes nothing of it (`popup-focus-unconfirmed`); a tiler that throws
   refuses the set `unavailable` and the read finishes; the offline frames carry nothing of an
   intent. The driver counts each fresh decision's line and each end's reason.
   A run (`scenario: "set"`) drives P5's desired mode on the real script, its provider and tiler
   together: Tiled from floating, decided at once with the prepared app admitted as the master and
   focused, a re-read starting nothing and the same request with another handle refused
   `conflicting-request`; Tiled again with no target, a no-op; a set whose popup lost focus unseen,
   refused `focus-changed`; one naming another lifetime's handle, and the holder's for another
   output, `stale-context`; an incapable provider, `unavailable`, the slot freed; another widget's
   set under the holder's consumer label, `stale-context`, the holder's slot kept; Floating on the
   tiled view, which ends the session, and with none, which changes nothing; Tiled with no target on
   an untiled view, `no-target`; a refused tree; a completion that a failed publication did not
   deliver, carried by the next. Then Floating on the other output, which leaves this output's
   session alone, and the transfer there whose first admission is refused 7 while the old master's
   restore takes focus: it starts on its retry, the prepared app focused after the first attempt and
   nothing moving focus after it; inside the retry window a re-read starts nothing and another
   widget's set is `busy`, freeing its slot; the decided set read again keeps its completion, and a
   newer state frame (the activity switched) carries it. A desktop switch of the user's inside a
   retry window, after which the start takes the captured desktop and the switch stands; the
   shortcut cancelling a set's retry (`cancelled`) and then tiling as it always does; retries whose
   target was minimized (`target-departed`, told with a frame of its own, as no state changed),
   whose desktop or activity was removed or whose output was unplugged (`view-changed`) and that
   came after a new shell connection (`shell-replaced`); and an admission refused after its retries
   (`admission-refused`). A retried set's outcome reaches that set read again as it was and nothing
   else under its identity: another handle read meanwhile stays `conflicting-request`, a query
   reusing its number gets no completion, and a set of its identity handled afresh, once another
   consumer replaced the record, keeps its `stale-context`. Tiled between the master's release and
   the tree's end (`vacated`) is handled as on an untiled view: refused `no-target` with no target,
   and with one the vacated teardown taken and the session started with the prepared app. The
   driver checks that each retried set is said under way once and decided once later.
   A run (`scenario: "time-limit"`) drives a controlled clock against decision 1's limit: a read and a
   publication answered at once, and a read whose owner lookup took 70 ms, measured from its own
   call; a read and a publication whose script ran from the call's start for 70 ms, each said over
   the 50 ms limit with its length from that start; two that waited 70 ms but whose script started
   1 ms before the answer, not over, so substituting the full call duration cannot pass; two whose
   start lies outside the call, over with their 70 ms
   from call to answer, and a short one of those, not over; then a read answered with its rows alone
   and publications answered with a bare count (a wake during it reads after it), a count above
   their frames, below zero or no number, and no start - each malformed, said once and confirming
   nothing, so the next read sends the frame again - and one the shell wrote none of (0 written),
   sent again too, until one is confirmed, after which a read sends nothing; then a session
   started and ended twice, its start's publication failed once and answered malformed once:
   each end goes out, though its frame says what the shell confirmed last; then an answer longer
   than `answerLimit` - a count and its start, padded - malformed too, after which the next read
   sends the frame again. The driver reads the lines and their order from the journal. Every run's
   setup returns the engine's one stand-in Workspace to its declared outputs and desktops,
   whatever an earlier run left (a second display, a desktop of an output's own).

Virtual sessions on the ThinkPad (`tools/vsession/remote.sh kw-N SCENARIO SEED`, private HOME and
bus, 1440x900). Seeds: `packages/kwin/tests/vsession/make-seed.sh STAGE_HOME SEED dark|light`
(Fusion data from the stage plus the kwinrc keys above and a desktop file that lets
`tests/vsession/fakeinput.py` drive KWin's fake-input protocol, i.e. real Alt+Tab, Meta+Z, keys
and pointer drags inside the private session only).
- `scenario-switcher.sh`: Alt+Tab (4 windows), a window moved to workspace 2, Alt+Tab then A
  (All workspaces, title "Welcome · Design"), Tab Tab Shift+Tab, Q closes the selected window.
- `scenario-snap.sh`: Meta+Z, Right (outline preview of the right half), Enter (window tiled right),
  picker on the left, Right + Enter (filled pair with 6 px gaps), Meta+Z + Esc, a pointer drag of a
  third window to the left edge (outline), a modal Open dialog of KWrite attached under the title
  bar and following its window when it moves.
- `scenario-evidence.sh`: the same on the Plasma Fusion desktop (Global Theme layout script and
  wallpaper), 5 windows, dark and light, plus pair minimise/restore.
- `scenario-snapgroups.sh` (strict mode, verdict at the end, real keys through `pfinput`): Meta+Z
  -> quarters -> Enter, then Enter for each of the other three quarters fills all four; minimising
  one minimises the group, restoring one restores it; activating a member raises the group above a
  covering window; a member moved out of its quarter leaves (the group minimises without it);
  Meta+Z -> thirds fills all three thirds and that group minimises together; a window placed anew
  through the flyout (another third) leaves that group; a window that already holds a quarter can
  be picked for another, and the quarter it leaves is offered in its turn (all four filled); a pick
  of a window that closed while the picker was open ends the sequence (the halves picker still
  works for that window afterwards); the first window moved out of its quarter right after its
  placement ends the sequence (no picker); a window the switcher skips keeps its third (nothing is
  placed over it), and neither does a minimised one; the first window sent to another desktop while
  the picker is open ends the sequence; thirds members sent to another desktop or activity leave
  their group; a window the sequence placed that closes before the layout is full leaves its zone
  to be offered again; a minimised member of another group picked for a new layout is restored
  alone; a thirds member moved by a script leaves its group, also when the move comes within its
  placement's settle (asked at the group's next use); the first window moved by a script while the
  picker is open ends the sequence; a window of another activity does not hold a third; a placed
  window moved out of its third by a script while a later picker is open leaves the third to be
  offered again; a window of another activity is not offered; a window moved into the offered third
  while the picker is open is not covered by the pick; the halves picker
  after Meta+Left still pairs its two windows.
- `scenario-placement.sh` (strict mode; a step that fails is written to the checks; every check
  runs and the scenario's status - "scenario rc" in the session log - is non-zero when any check
  failed, after a verdict line): windows
  opened before the script is enabled are adopted - not moved, nothing recorded on loading (an
  earlier record stays), a move remembered, a close without a move recorded where the window was
  left; a window moved to a distinctive spot and closed comes
  back there on its next open (the memory file carries the entry); a spot moved off every screen
  is not restored (the window lands on-screen by KWin's placement); a second window of the same
  app is not stacked exactly on the held spot, and when it moves itself while it opens the held
  record stays; `IgnoreApps` leaves that app's window alone; a
  window rule that forces the position wins (the window opens at the rule's spot, the record
  stays); a disable/enable cycle with a window open leaves no errors from the unloaded instance and
  the new instance remembers the next move; a window maximized by a script (`setMaximize`) and
  closed keeps its floating place, and the step records what `maximizedAboutToChange` delivers;
  the same for a vertical-only maximize; the same through KWin's own operation
  (`slotWindowMaximize`, the shortcut's and the title bar's path) with a restore in between: the
  restored window floats where it was and that place is recorded again (a second window of the app
  had taken the record meanwhile), a move after the restore is remembered, a close while maximized
  keeps it; an X11 window maximized and closed keeps its place (in a session with Xwayland,
  `PFV_XWAYLAND=1`, which the backport lane sets; a session asked for Xwayland that has none fails
  the step, any other is skipped as INFO). The disable/enable step also maximizes and restores the
  window that lived through the cycle, so a maximize handler the unloaded instance left behind
  would show up as an error.
- `scenario-placement-pending.sh` (strict mode, verdict and "scenario rc" as above): KDE bug
  527821's order with `tools/tests/lib/heldclient.py`, an xdg-shell window whose answers to
  configure events the scenario sends (it needs pywayland: `python3-pywayland` on Fedora, in the
  test image; it refuses to run outside a private session). The window floats at A and is
  remembered there; it is tiled, acknowledges the tile's configure without committing, is untiled,
  then commits the tile-sized frame and closes before answering the untile's configure. On a KWin
  with `requestedGeometry` the memory must keep A; on one without it the outcome is reported as
  INFO (the tile size is recorded). Then a tile and untile with prompt answers: the window floats
  at A again, A is kept, a later move and the close are remembered. Then a maximize and a restore
  requested while the client holds its answers, and the restore answered alone (acknowledging a
  configure supersedes the earlier ones, so KWin never reports a maximize mode change): the window
  floats at A, A is kept and a later move is remembered (the requested mode the script mirrors is
  not left pending). Then the client asks to be maximized itself (`maximize`:
  `xdg_toplevel.set_maximized`), answers at once, asks to be restored (`unmaximize`: back where it
  was, the record kept), asks to be maximized again and closes maximized: the floating place is
  kept. Then, on a maximized window, a restore and a maximize requested before the client answers
  either, answered one by one: the restore is taken first, the maximize's commit then shows the
  maximized frame while the mode still reads restored, and the memory keeps A through it and
  through the close. For the backport's lane,
  `tools/tests/kwin-backport/run.sh --rpms DIR` builds the image with the backport's packages,
  installed with the command in `packaging/patches/kwin/README.md` (the test image has
  `kwin-devel`, so it takes that subpackage too), and runs this scenario and
  `scenario-placement.sh` in both images; the `kwin-backport` workflow runs it nightly without a
  GPU (docs/parts/ci.md). On 2026-10-26 (ThinkPad, `cvsession.sh`), the scripts as they were before
  the maximize steps: 12 of 12 checks with the backport and 11 of 11 in the stock test image (the
  tile size recorded, as INFO, as with the previous script); the previous script with the backport
  failed the check that the memory keeps A; and `scenario-placement.sh` passed 25 of 25 in both
  images. With the maximize steps (issue #128, 2026-10-26, ThinkPad, `cvsession.sh`, images
  `f44-6.7.5-pw` and `-pw-pf1`): `scenario-placement.sh` 51 of 51 on stock and on the backport (with
  Xwayland; 44 of 44 in an earlier form of the steps without the render node too),
  `scenario-placement-pending.sh` 33 of 33 on stock and 34 of 34 on the backport; the same scenarios
  with the previous script failed 9 (placement) and 6 (pending) checks, every one a maximize check
  with the record `0 34 1440 866` (the vertical maximize's `217 34 590 866`); in the Plasma 6.8 beta
  image (KWin 6.7.91, laptop) 51 of 51 and 33 of 33. `maximizedAboutToChange` delivered
  `{"type":"number","mode":3}` to the script on both KWins. On the ThinkPad's logged-in session (4/3
  scale) the fixed script kept the floating place of a KWrite maximized by script, by KWin's
  operation and through Xwayland.
- `scenario-workspaces.sh` (strict mode, verdict and "scenario rc" as above): the setup's four named
  workspaces and a window on Work; the script on with `KeepFirst` unset ("Automatic"): all four stay
  past the start grace, the empty Media and Chat too; off again, then on with `KeepFirst` 0: nothing
  removed in the first seconds, then down to Work and Design; a window moved to the last workspace
  adds "Workspace 3" at once; following it, the empty Work goes a second after the switch and
  "Workspace 3" becomes "Workspace 2"; a move together with a switch adds the next one only after
  the switch settled; an empty workspace stays while shown and goes when left; a window on every
  desktop, or kept out of the pager, holds nothing; a close removes the extra empty one a second
  later; the setup run again creates no workspace; a workspace the user adds empty goes again unless
  `KeepFirst` keeps it; a name the user gives in the script's own form ("Workspace 7" in second
  place) stays after a pass and after a restart; a disable/enable cycle leaves no errors and the new
  instance works. The times come from the script's own log lines.
- Journal (`journalctl --user`, the private sessions log there): no messages from these packages.
  Libplasma prints "Member visible of the object PlasmaQuick::Dialog overrides a member of the
  base object" once per process that uses PlasmaCore.Dialog (plasmashell, the stock thumbnail_grid
  switcher, and these packages); it is not caused by the QML here.
- Evidence: the kwin build run of 2026-09-29 (the maintainer's records): `screenshots/dark`,
  `screenshots/light` (evidence runs), `screenshots/switcher-keys/{dark,light}`,
  `screenshots/snap-sequence-dark`, `side-by-side/` (board vs build: switcher full frame and card
  crop, flyout crop, dark and light), `offscreen/` (harness renders incl. edge cases), `logs/`.

Re-run: `STAGE=$S tools/build.sh && packages/kwin/tests/vsession/make-seed.sh $S/home $SEED dark &&
tools/vsession/remote.sh kw-3 packages/kwin/tests/vsession/scenario-evidence.sh $SEED 1440x900 240`.

## Known deviations from the boards

- Card shadow: the Plasma style's dialog shadow (0 18 44 .45), not the board's 0 40 110 .55
  (KWin draws one shadow set for all Plasma dialogs).
- Flyout radius 18 (the style's `notification` frame), board 16; edge .12 instead of .14. A
  `snaplayouts` prefix in the Plasma style would make it exact (requested below).
- Switcher tabs need `DesktopMode=0`; with the current `fusion-config.sh` default (`DesktopMode=1`
  for Alt+Tab, Meta+Tab = all workspaces) Alt+Tab shows "All workspaces" disabled and Meta+Tab opens
  on "This workspace" (the switcher cannot tell which shortcut opened it). Recommended: DesktopMode=0
  for both, or drop the Meta+Tab alternative.
- A key for the tabs is not on the board; A toggles them (the board's hint bar is kept unchanged).
- Close button on hover and middle-click close are additions (not on the static board).
- The blur behind the switcher card is KWin's; behind the picker it is the wallpaper only (the
  picker is a plain window: libplasma's blurred windows either print "This plugin does not support
  setting window masks" on every resize or add a shadow). Windows under the empty half are hidden
  behind the frosted wallpaper, which suits "the empty half".
- Dim layer with `HighlightWindows=true` (KWin default): KWin fades every other window, including
  the dim layer, so the board's even dim needs `HighlightWindows=false`.
- Snapped halves: corners stay as the decoration draws them (Aurorae: square client corners); the
  board's "square inner, rounded outer" corners need the compiled decoration.
- With a gap set, the first snap on each workspace/screen shows it one step late (the script can
  only reach KWin's quick-tile root through a tiled window, so it sets the padding right after the
  first snap). The padding stays until KWin restarts if the script is disabled.
- 2:1 and quarters are real quick tiles; thirds are plain geometry (KWin's quick tiles have only two
  columns), so thirds do not resize together and do not restore on drag.
- 150 ms zone delay is visual: KWin still snaps a window dropped before the zone has appeared.
- Attached dialogs keep their own title bar and shadow (board: no title bar, radius 0 0 16 16).
  `HideDialogTitleBar` removes it but also the shadow; the board look needs a decoration variant
  for modal windows. Client-side-decorated parents keep KWin's placement.
- Fonts: Manrope is requested by name; without it installed Qt falls back to the default sans.

## Needed from other parts

- `tools/device/fusion-config.sh` (lead): set `[TabBox] DesktopMode=0` (and `[TabBoxAlternative]`
  the same, or unbind Meta+Tab), `HighlightWindows=false` in both groups, `[Outline] QmlPath=
  kwin/scripts/plasmafusion-snap/contents/outline/outline.qml`, `[Plugins] sheetEnabled=true`
  (dialogparent stays on), keep `plasmafusion-snapEnabled` / `plasmafusion-attachEnabled`; the
  restore script should also delete `[Outline] QmlPath` and `sheetEnabled`. (Review: the current
  `fusion-config.sh` sets all of these, DesktopMode 0 for both groups; `fusion-restore.sh` puts
  the backed-up kwinrc back as a whole, which covers the two keys.)
- Plasma style: an optional `snaplayouts` prefix in `dialogs/background` (radius 16, fill .90, edge
  .14, margins 12, with `mask-snaplayouts-*`) for the exact flyout; the `launcher` prefix already
  matches the switcher card exactly, keep it.
- Window decoration (phase 3, compiled): hold-on-maximize calls the shortcut above; a modal-window
  variant without title bar (board sheet) and rounded outer / square inner corners for tiled windows.
- Fonts part: Manrope installed per user (the packages ask for the family by name).

## Test tooling (not installed)

When KWin advertises integer `plasmaFusionThumbnailSourceLifecycleVersion` 1 or later on
`WindowThumbnail`, the switcher clears its client assignment while the card is filtered out
or the switcher is closed. Missing, zero, negative, non-integer and non-numeric values keep
the baseline client assignment, including while hidden. The switcher remains usable.
The dialog and dim window stay available across opens. If the list is unchanged, the switcher
also reuses the cards and thumbnails. Before the first reset, insertion, removal or move while
hidden, it detaches both the row data and the grid from KWin's model. Closing a group of windows
therefore drops the old cards once. The next `aboutToShow` reconnects the current list before
workspace filtering and selection, and reopening restores the visible assignments.
Version 1 promises bounded cache-cleanup connections per live view/client pair, removal of
the pair's entry and remaining callback when either endpoint is destroyed, and weak ownership
that does not extend either endpoint's lifetime.
It binds the native `client` property, not `wId`: on KWin 6.7.5,
`setClient(null)` disconnects the previous client's geometry signal, whereas clearing `wId`
does not. The client comes from the switcher's existing window lookup. Clearing the assignment
does not establish GPU texture reclamation:
KWin may retain its texture provider and previous paint node.
`packages/kwin/tests/offscreen/thumbnail_lifetime_test.py` checks assignment and object identity
with the staged switcher on a private bus. It runs in the build workflow after the KWin stage
is created; eleven capability cases cover supported/future versions and malformed or absent
values. It also checks visible and hidden model resets, hidden removals and insertion, and
selection and preview clients on reopen. The stub checks object lifecycle, not real compositor
GPU memory usage. No memory saving is claimed without a native measurement.

The native lifecycle regression lives in `packages/kwin/tests/native-thumbnail`. Build its
test-only QML probe with Qt Core/QML development files, then run it in each existing test image:

```sh
cmake -S packages/kwin/tests/native-thumbnail -B build/thumbnail-probe -G Ninja
cmake --build build/thumbnail-probe
STAGE="$PWD/build/thumbnail-stage" tools/build.sh kwin
python3 packages/kwin/tests/native-thumbnail/run.py \
  build/thumbnail-stage build/thumbnail-probe build/thumbnail-native \
  thumbnail-case "$IMAGE" --runtime-manifest runtime.json
```

The runtime manifest contains the resolved image id in `image`, and a `files` mapping from
`kwin_wayland` and the versioned `libkwin.so` filename to their SHA256 hashes. It must describe
the actual provider build. Use `--retain-hidden` to check the baseline assignment policy on a
compositor without the capability. The runner records seed hashes, checks loaded binary
provenance, and rejects compositor, shell or bus-service crashes. It requires the separate
`dbus.log` alongside the compositor log and quits the private shell before bus teardown.
Use `--filter-target` to place the target on another private workspace and toggle All workspaces
and This workspace during each cycle. Its 48 snapshots must show the target assigned only in
All workspaces when release is supported, or assigned throughout for `--retain-hidden`.
The other fixture window is explicitly focused before measurement: KWin's input method otherwise
adds two unrelated geometry listeners when the measured target regains focus after closing.
After the filtering measurements, the target returns to the current workspace for the resize
check; an off-workspace Qt client can suspend rendering instead of committing a resized buffer.
The runner requires exactly one successful scenario status and actual compositor-session status
in `scenario.log`, plus a successful wrapper status. It rejects inherited `PFV_HOME_DIR` and
`PFV_PRE` overrides so the recorded seed cannot be replaced or modified before startup.

Use a new run name and the matching image for each case. The probe adds instrumentation
only to its copied seed, dumps the test window's native geometry connections through public Qt
APIs, and checks 12 open/close cycles followed by resizing. Connection totals must remain stable
within each state and decrease on close in the release-enabled profile. It counts all geometry
connections, not GPU resources or individual callback invocations. Assignment checks follow the
selected profile: one assigned preview for a shown target, none for a hidden or closed target
when release is supported, and one throughout the retained fallback. Do not run the scenario
against a logged-in compositor.
The parser's offline checks run with `python3 packages/kwin/tests/native-thumbnail/test_check_connections.py`.
The session-status and fresh-seed guards run with
`python3 packages/kwin/tests/native-thumbnail/test_runner.py`.

On unpatched KWin builds, recreating a `WindowThumbnailSource` registers cache-cleanup
callbacks whose connections can outlive that source. Geometry-connection stability alone does
not establish bounded lifetime, which is why the switcher releases its client assignment only
when the compositor advertises the lifecycle capability; every other build keeps the baseline
assignment while hidden.

The maintained provider (`archledger/kwin#5`, runtime `3a4a942`) supplies version 1 and bounds
cleanup connections per live view/client pair, removes the pair and its remaining callback when
either endpoint is destroyed, and keeps weak ownership. Its native suite covers twenty
recreations, independent views and clients, and both destruction orders; restoring the old
cleanup while keeping the capability fails four of its eight results. The switcher's enabled
and fallback native matrix passes enabled release and retained-client behavior over 144
observations. Neither result claims GPU texture or memory reclamation.

| Path | Use |
|---|---|
| `packages/kwin/tests/offscreen/run.sh`, `render.py`, `switcher-harness.qml`, `snap-harness.qml`, `stubs/org/kde/kwin/`, `session-bus.conf` | offscreen renders with a stand-in KWin module, on a private session bus that activates nothing; `PFK_PACKAGES=DIR` renders the built packages (`DIR/switcher/<id>`, `DIR/scripts/<id>`) |
| `packages/kwin/tests/vsession/scenario-kwin2-a.sh`, `-b.sh`, `-c.sh` | KWIN-2 sessions for `tools/vsession/remote.sh` with a `fusion-config.sh` seed: flyout side, switcher, snap and picker, portrait, tablet (a); hot-plug top bar with two outputs (b); Light (c) |
| `packages/kwin/tests/compare.py` | board-vs-build side-by-sides and crops |
| `packages/kwin/tests/vsession/make-seed.sh`, `fakeinput.py`, `scenario-*.sh` | ThinkPad virtual-session tests |
| `packages/kwin/tests/vsession/manywindows.py` | one PySide6 process with N plain windows (switcher and picker with many windows, long titles) |
| `packages/kwin/tests/vsession/scenario-review.sh` | edge cases: no windows, 16 windows + long workspace name, picker scrolling, 2:1 / quarters / thirds, Meta+Right with the picker open, click outside the flyout; writes KWin's PID to `$OUT/kwin.pid` and geometry lines (`PFKGEOM`) to the journal |

Notes for later test runs: a vsession does not read `~/.config/kdedefaults`, so
`plasma-apply-lookandfeel` inside one appears to reset KWin settings (the evidence scenario runs
only the Global Theme's layout script and sets the wallpaper instead). The laptop's `/tmp` quota
was repeatedly full during this work; test output lived in the git-ignored `build/kw/`.

## Review

Second pass over the part, 2026-09-29: board values re-read (AltTab/AltTabLight,
QuickSettings/QuickSettingsLight, TabsSnap, Windows), the 6.7.5 sources re-checked for every API
the packages use, and every part built together (`STAGE=build/rkw/home tools/build.sh`, all parts
of the tree at that time) and run in private sessions `rkw-1`..`rkw-6` (dark and light).

What was checked:
- Contracts: `TabBoxSwitcher` (model roles, `close`/`activate`, key forwarding: KWin sends keys
  without modifiers to the first `QQuickWindow` under the switcher), KWin's lookup of
  `kwin/tabbox/<id>` after `kwin-wayland/tabbox/`, `ShortcutHandler`, `Tile` (`manage`, `padding`,
  writable `relativeGeometry`), `QuickRootTile` (8 children; its padding is not saved to kwinrc),
  `Workspace` slots (`showOutline`, `slotWindowQuickTile*`, `clientArea`), `WindowThumbnail.client`,
  `DesktopBackground`, the outline loader (`[Outline] QmlPath` resolved in the data dirs, context
  property `outline`, outline windows stacked in the normal layer). Input filter order: global
  shortcuts run before internal windows, so the flyout and picker cannot swallow Alt+Tab, Meta+...
- Metadata ids and structures, `kcm_kwin4_genericscripted` present, `kcfg_` widget names match
  the kcfg entries, `qmllint -I packages/kwin/tests/offscreen/stubs` (no warnings besides
  `WindowModel` missing from the stub and `Dialog.margins` typed as QObject), `node --check`,
  no attribution text.
- Measured against the renders: switcher card 268..583 in both (board 268..584), tab pill rows
  294..319 in both, key caps 541..562 (board 542..563), flyout 769,110 280 wide (board 769,112;
  the 2 px come from the Aurorae title bar height). Snapped geometry from the private KWin:
  2:1 left 6,40 951x854 (split at 960), halves 723,40 711x854, top-right quarter 723,40 711x424,
  right third 962,40 472x854 (6 px gaps).
- Edge cases in `scenario-review.sh`: Alt+Tab with no windows ("No open windows"), 16 windows (the
  grid scrolls, the selection stays in view), a long workspace name, 15 picker candidates with
  keyboard navigation, 2:1 then halves, Meta+Right while the picker is open, quarters and thirds,
  a click outside the flyout (closes it, the click is not passed on).
- Logs: the private KWin's journal lines (`journalctl --user _PID=<kwin pid>`) hold nothing from
  these packages; the only QML line is libplasma's "Member visible of the object
  PlasmaQuick::Dialog overrides..." (printed once by any process that loads PlasmaCore.Dialog).

Fixed:
- **Light switcher washed the screen out to white.** The dim window used a translucent window
  colour; QtQuick clears with it unpremultiplied while KWin composites internal windows as
  premultiplied, so rgba(221,230,244,.5) came out opaque white (the builder's light evidence
  shows it) and the dark dim came out a little too light. The window is now transparent and a
  Rectangle draws the tint: light (100,850) is 156,178,229 (board 155,177,227), dark 44,61,107
  (expected 43,61,105).
- **Picker missing after 2:1 -> halves.** Choosing a half in the Meta+Z flyout for a window that
  was already in that quick tile only moved the split (no `tileChanged`), so the freed side was
  not offered. `placeInZone` now asks for the picker itself.
- **Picker stuck over the window after Meta+Left/Right.** With the picker open, moving the snapped
  window to the other half kept the picker where it was (now on top of the window) and blocked a
  new one. Any tile change of the snapped window closes it; the picker then comes back for the new
  empty half.
- Picker with more windows than fit: keyboard selection now scrolls the list.
- Switcher header: the "N windows · workspace" text is elided before it reaches the tabs and is
  plain text (workspace names are user input).

Remains (not fixed):
- Keys pressed in the first frame of the switcher, before the card window exists (at most 150 ms),
  go to the dim window and are dropped (KWin handles Tab/Shift+Tab/` itself, so only Q, A, arrows
  and Enter are affected).
- Some text widths differ from the board render by 4-5 % (flyout footer at 11.5 px narrower, the
  switcher's 12.5 px count wider) while others match to the pixel ("Snap layouts" 12 px/800,
  "Meta+Z" 11 px, tab labels). Font engine difference (Qt/FreeType vs the browser render), left as is.
- dialogparent dims the whole parent window, the Windows board dims only below its title bar.
- The deviations listed above stay; not tested at the ThinkPad's 4/3 scale, with several screens,
  with Xwayland dialogs or with touch.

Evidence: the `review-*.png` files of the kwin build run of 2026-09-29 (the maintainer's records;
dark and light evidence runs after the fixes, the edge cases, board side-by-sides). The builder's
evidence files `screenshots/light/10-switcher.png` and `11-switcher-all-workspaces.png` show the
white-out that is fixed now.

Re-run (set `export PFV_HOST=<your-test-host>` first so the seed, session and journal commands
target the same host): `STAGE=$PWD/build/rkw/home tools/build.sh &&
packages/kwin/tests/vsession/make-seed.sh build/rkw/home build/rkw/seed-dark dark &&
tools/vsession/remote.sh rkw-3 packages/kwin/tests/vsession/scenario-review.sh
build/rkw/seed-dark 1440x900 230`, then
`ssh "${PFV_HOST:?set PFV_HOST}" journalctl --user _PID=$(cat vsession-out/rkw-3/kwin.pid) -o cat`.

## Polish (2026-09-29)

See `docs/parts/polish.md`.

- Switcher: keys typed before the card's first frame are no longer lost. KWin sends them to the
  dim layer then; its focus item now takes active focus itself and calls the same `handleKey()` as
  the card. The Fedora build job runs `keytest.py` on the staged switcher using the private-bus
  command below. The test fails if either key is lost. Keys in KWin's own 90 ms show delay still
  go nowhere.
- Snap flyout: the Plasma style now has the `snaplayouts` prefix, so the flyout is the board's
  (radius 16, edge .14); the deviation "Flyout radius 18" no longer applies.
- Font weights (Font.Bold / Font.ExtraBold) resolve to the static font files; no synthetic bold.

## KWIN-2 (2026-09-30)

PLAN.md "KWIN-2"; BACKLOG S3, S15, E14; ADAPTIVE 5.7, 5.8, fix 24, M09/M13/M14/M23; TABLET 4.10;
owner decisions 4 (snap layouts on hold: no hover flyout, so no spike) and 8 (a top bar on every
screen).

### Window switcher

- Two windows, made once. The dim layer and the card are created the first time the switcher
  opens and then only shown and hidden; the dim is shown first and the card right after it in the
  same turn, so the card is above it and both appear in the same frame. The old gate (card after
  the dim's first frame) and its timer are gone. Keys typed before the card's first frame reach
  it: its focus scope takes active focus when the window is created and each time it is shown
  (`tests/offscreen/keytest.py`: both cases "handled").
- The dim layer is a tooltip-type window. As a normal window it got KWin's scale animation
  (200 ms, full screen), which ended after the card's fade and set the time to a settled
  picture; as a tooltip type KWin fades it like the card.
- Previews: KWin paints the thumbnail (cover size, top aligned) into one layer per card, and one
  small shader (`shaders/thumbnail.frag`) rounds the layer's corners. This replaces the layer +
  MultiEffect + mask layer of before. The plan's single pass (the thumbnail's texture fed
  straight to a shader, no layer) was built and measured and then dropped:
  - KWin's texture holds everything the window draws, the shadow around the frame included, and
    the script API does not tell where the frame is in it (`Window::visibleGeometry` is no
    property). The single pass had to search the texture for the frame's opaque edge; that
    works for the Fusion and Aurorae title bars but not for a translucent window.
  - It was not faster: Alt+Tab settled 408 ms (400..458, 3 runs) against 404 ms (402..405,
    2 runs) with the layer; KWin's render time per frame is the same (about 6 ms) in both.
  The previews stay live (the terminal's clock changes between two screenshots 0.8 s apart).
- Cells `clamp(round(W / 7.35), 160, 260)` wide (196 at 1440), previews 0.6 x the cell, up to 5
  columns (6 on a wide screen); the hint row is a `Flow` that wraps when the card is narrower
  than the hints.
- Pointer: moving it over a card selects that card (a pointer that only rests where a card
  appears does not); a click switches to it. KWin keeps the list's order while the switcher is
  open.
- Touch (tablet posture or a touch-sized screen): the selected card carries the close button
  (28 px, 44 px target).
- Light: the dim is a neutral dark rgba(20,24,39,.22) instead of a light wash.
- Motion tokens for the grid's scroll; `[TabBox] DelayTime` is 120 ms (`fusion-config.sh`).

### Snap layouts

- The flyout hangs under the real maximize button: 59 px from the window's right edge, or 58.5 px
  from the left when the buttons are on the left; a right-to-left layout mirrors the side. The
  side comes from `DecorationSide.qml`, which reads with `kreadconfig6` (through Plasma's
  `executable` data source, so the values are the ones on disk with KDE's defaults):
  `plasmafusionrc [Decoration] ButtonStyle` (LeftCircles) when `kwinrc [org.kde.kdecoration2]
  library` is the Fusion decoration, else a theme name ending in `-Left`, else an "A" in
  `ButtonsOnLeft`. Read when the script starts and at every Meta+Z. The file is loaded on its
  own: without `org.kde.plasma.plasma5support` the script still works, with the flyout on the
  right. (Asking plasmashell for the values did not work: its view of kwinrc is not read again
  after the decoration changes.)
- A work area taller than it is wide gets row layouts: top/bottom halves, 2/3 over 1/3,
  quarters, three rows; the layout cards are 104 px tall and drawn in the area's aspect ratio.
  Top and bottom halves are KWin's quick tiles, so the other half is offered for them too.
- "Pick a window for this side": the backdrop is `FusionBackdrop` (one blurred capture of the
  wallpaper, taken again after the second frame) instead of a live blur. In tablet posture the
  cards are `clamp(W / 5, 220, 300)` wide with 0.6 x previews and 14 px titles.
- After a screen or geometry change (800 ms later) every normal window that is not tiled,
  maximized, full screen or minimized is moved, and if needed shrunk, into its screen's maximize
  area. KWin 6.7.5 already does this for a rotation in both directions (the log line says
  "0 window(s) moved"); the script is the net for what KWin leaves outside.
- Hot-plug: the same handler sends the Global Theme's `ensure-topbars.js` to plasmashell
  (`evaluateScript`), so a screen that appears after login gets its top bar. Since 2026-10-09 it is
  also sent once 5 s after the script starts (screens attached at login, and bars made before that
  date get their status area), and a "skipped" answer (layout not loaded, panels not on their
  screens yet) or a failed call is retried with a growing delay: every 3 s for the first ten
  tries, then every 6 s, 40 tries in all (about three minutes; a slow start, the parity VM,
  needed more than 15 s). Only the first skip of a burst and the give-up are logged (until
  2026-10-12 every try logged a line: a laptop logged about 20 at every session start). The text
  comes from
  `ensureTopBars.js`, which the build generates from the Global Theme's file. (A layout template
  with `loadTemplate()` did not work: plasmashell loads only templates of the panel category,
  which would also put it into "Add Panel".) When the answer says a bar was added or completed, or
  a dock was made ("Dock on every screen", a screen plugged in; `contents/ui/Panels.js`
  `addedWidgets()`, tested by `packages/kwin/tests/panels.test.js` in the build; a "skipped" of either
  part, the top bars' or the docks', or a dock reported not made, is asked again, `needsRetry()`;
  both can hold at once, a dock
  made while the top bars' part was skipped, and then the tier is asked for before the retry,
  `afterAnswer()`, also checked in the offscreen snap harness), the script asks
  systemd (`ReloadOrTryRestartUnit plasma-fusion-powerfx.service`) to have the power service apply
  its tier to the new widgets; nothing happens when the service is not running
  (docs/parts/powerfx.md).
- Touchpad, three fingers: up opens Overview, down closes it or shows the desktop
  (`SwipeGestureHandler`, device type touchpad). KWin's own three-finger vertical swipe switches
  between rows of virtual desktops; the Fusion layout has one row. Hand check on the device.
  Since 2026-10-16 these are two of the gestures the settings page sets ("Touchpad gestures" at
  the end).
- The outline's durations follow Plasma's animation speed.

### Verification

Offline (laptop), against the built packages (the source tree lacks the shared QML blocks and
`ensureTopBars.js`):

```
S=build/k2/stage; P=build/k2/pkgroot
ROOT=$PWD STAGE=$PWD/$S bash tools/build.d/80-kwin.sh
mkdir -p $P/switcher $P/scripts
ln -sfn $PWD/$S/.local/share/kwin/tabbox/org.plasmafusion.switcher $P/switcher/
ln -sfn $PWD/$S/.local/share/kwin/scripts/plasmafusion-snap $P/scripts/
env -u DISPLAY -u WAYLAND_DISPLAY -u XAUTHORITY QT_QPA_PLATFORM=offscreen \
  dbus-run-session --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
  python3 packages/kwin/tests/offscreen/keytest.py $PWD/$P        # both lines: "handled"
PFK_PACKAGES=$PWD/$P PFK_TMP=$PWD/build/k2 packages/kwin/tests/offscreen/run.sh \
  STAGE_HOME packages/kwin/tests/offscreen/switcher-harness.qml out.png [dark=false]
```

Private sessions on the ThinkPad (seed from `fusion-config.sh --install`):

- `scenario-kwin2-a.sh` (1920x1200 at 4/3), 19 checks PASS on 2026-10-02, 30 since the T19
  checks (2026-10-13), 31 since a window out of full screen takes a half (2026-10-18,
  docs/parts/kwin-tablet.md):
  - flyout centre against the maximize button: compiled decoration right 1061.5 / 1061.25 and
    left 378.5 / 378.5, Aurorae `-Left` 378.5 / 378.5, Aurorae right 1061.5 / 1061.25;
  - switcher: hover selects, a resting pointer does not, click activates;
  - halves with the 6 px gap and the picker; M09 rows (top half, bottom half offered, bottom
    third 461 px of a 1406 px area); M14 every window inside the work area after rotating and
    back; T18 split in tablet posture (picker, two tiles without title bars, title bars back
    after leaving); T19 a window un-maximized in tablet posture takes a half without a title bar,
    and taken out of it floats without one (and gets it back on leave);
  - no QML warnings from the scripts, no KWin or plasmashell crash.
- `scenario-kwin2-b.sh` (two outputs, the second disabled before the install and enabled after):
  M23 PASS: "top bars: screens 2, added 1", one top bar per screen, none added on a second
  hot-plug.
- `scenario-kwin2-c.sh` (1920x1080 at 1, Light): M13: white under the dim is (203,204,208), the
  top bar is not dimmed; previews, flyout and picker in Light.
- Perf gate (`tools/tests/perf/run.sh`, 1920x1200 at 4/3, 2 quiet runs of this code): Alt+Tab
  Alt to first frame 221 ms (219..222; budget 233, baseline 255), Alt to a settled picture
  404 ms (402..405; budget 420, baseline 489). The first Alt+Tab of a session, which creates
  the two windows, settles at 533-641 ms. No regression against the baseline, no core dumps.
- NOT met: KWin render p95 of 3.5 ms. The 73 frames of six openings take 6.0 ms in the median
  (p95 7.5, at most 9.2) against about 3 ms just before Alt. The full-screen dim layer is most
  of the difference: the same build without it (2 runs, a comparison only) gives 3.7 ms in the
  median (p95 6.0, at most 7.2) and settles as fast. The previews are not the cost (see above).
  Keeping the board's dim or dropping it is the owner's choice.
- Evidence: the KWIN-2 build run of 2026-09-30 (the maintainer's records).

### Not done

- The split divider handle (TABLET 4.10, P2): T18's "drag the divider" step has no handle; the
  two tiles still share their edge when one is resized by its border.
- Touchpad swipes cannot be produced in a private session: hand check at DEPLOY-1 (also that
  KWin's own three-finger vertical gesture does nothing visible with one desktop row). Since
  2026-10-16 a virtual touchpad on the test laptop's own session plays them ("Touchpad gestures",
  Verification).
- The 6 px strip between a snapped half and the picker shows the windows under it (as before).

## Touchpad gestures (2026-10-16)

The next queue's item 8 (the owner's list and defaults, 2026-10-16; board
`design/boards/Gestures.dc.html`): the snap script listens to six touchpad gestures, and the
Plasma Fusion settings page sets what each does (docs/parts/kcm-cpp.md, "Touchpad gestures").
Before, three fingers up opened Overview and down closed it or showed the desktop, fixed.

What KWin 6.7.5 leaves free (read in its v6.7.5 sources): it takes every touchpad swipe and pinch
with three or more fingers, whether or not a handler matches (`src/input.cpp` 1090-1131), and all
the handlers of a gesture's direction and finger count fire together (`src/gestures.cpp` 117-147).
Its own are four fingers up (Overview) and down (Overview's grid,
`plugins/overview/overvieweffect.cpp` 35-46), three and four fingers left and right (desktops,
`src/virtualdesktops.cpp` 806-809, which move only with more than one column of desktops), three
fingers up and down (the desktop row above or below, 810-821, only with more than one row) and a
three-finger pinch (Zoom, `plugins/zoom/zoom.cpp` 70-75, on by default). No setting turns them off.
So the script takes three fingers up, down, left and right and four fingers pinched in and spread
out; four-finger swipes and the three-finger pinch stay KWin's. Where KWin also uses one of the
six (three fingers sideways with several columns of desktops, up and down with several rows),
both happen: the settings page says so on the row, and its "Keep desktops in one row" leaves up
and down to the script.

- `contents/ui/Gestures.js` (pure, `packages/kwin/tests/gestures.test.js` in the build): each
  gesture's kwinrc key in `[Script-plasmafusion-snap]` (`GestureSwipeUp3`, `GestureSwipeDown3`,
  `GestureSwipeLeft3`, `GestureSwipeRight3`, `GesturePinchIn4`, `GesturePinchOut4`), handler type,
  direction, finger count and default; the nine actions in the settings page's order (`none`,
  `overview`, `desktop`, `grid`, `windows`, `launcher`, `quicksettings`, `notifications`,
  `snaplayouts`); a name it does not know (empty, a later version's, a typo) is the gesture's
  default, as on the page.
- `main.qml`: four `SwipeGestureHandler`s (three fingers, touchpad) and two
  `PinchGestureHandler`s (four fingers, contracting and expanding). A gesture reads its key with
  `KWin.readConfig` when it comes, from KWin's copy of kwinrc (KWin 6.7.5
  `src/scripting/scripting.cpp` 119-122), which a KWin reconfigure reads again
  (`src/workspace.cpp` 1014); the settings page asks for one after it writes the keys. It logs
  `plasmafusion-snap: gesture <key>: <action>` and runs the action:
  - Overview, Grid of desktops, All windows: KWin's shortcuts `Overview`, `Grid View` and
    `Expose` (kglobalaccel `invokeShortcut` on `/component/kwin`), each opening or closing it;
  - Show desktop: closes Overview when it is open, else shows or hides the desktop (as three
    fingers down did);
  - Launcher: plasmashell's `activateLauncherMenu`, as the Meta key;
  - Quick settings, Notifications: quick settings' `openRequest` (`toggle:<nonce>`,
    `notifications:<nonce>`), as its own keys hand it (docs/parts/shell-quicksettings.md); the
    widget on KWin's active screen acts on it;
  - Snap layouts: the Meta+Z flyout for the active window (or closes it).

  Overview, its grid and All windows do not start while another full-screen effect runs (KWin
  6.7.5 `effect/quickeffect.cpp` `QuickSceneEffect::startInternal`), and KWin's desktop switch is
  one (its slide, `plugins/slide/slide.cpp` 460 and 500, or fade). So when KWin also switches
  desktops with the gesture, the shortcut waits until the switch ends: the script asks KWin's
  active effects (`org.kde.kwin.Effects` `activeEffects`) every 100 ms while `slide` or
  `fadedesktop` is among them, 3 s at most (`Gestures.js` `desktopSwitching`). Without it, three
  fingers sideways set to All windows only switched the desktop on the test laptop (four desktops
  in a row, as the setup makes them). There is one wait at a time: a gesture that comes during it
  joins it, and when the switch ends each shortcut is invoked once, in the order the gestures
  came (review of #59: with a wait each, the first answer invoked the second gesture's shortcut,
  and the second answer did it again, toggling it back off, while the first was lost).

### Verification (2026-10-16)

- `packages/kwin/tests/gestures.test.js` (8 tests, in the build): the keys and defaults, the
  actions in the page's order, unknown and empty names, the shortcuts and quick settings' modes,
  the `openRequest` script, the desktop switch seen in a list or its text, main.qml's handlers
  (direction, finger count, key) and its shortcuts going to the wait. Each of six mutations
  (a shortcut, the case of a name, the request's key, a finger count, a handler's key, a default)
  fails it.
- The offscreen snap harness (`tests/offscreen/snap-geometry-harness.qml`, CI `build`; its
  stand-in `org.kde.kwin` has `PinchGestureHandler` and KWin 6.7.5's gesture enums, and its
  `DBusCall` logs each call's arguments): the built script's six handlers; three fingers left
  (All windows) asks KWin's effects and invokes nothing yet; three fingers right (the grid) during
  the wait joins it; while KWin slides nothing is invoked, it asks again 100 ms later, and after
  the switch All windows and then the grid are invoked, each once; a late answer invokes nothing;
  three fingers up (Overview) with no switch is invoked at once. With a wait each (the first
  head of #59) three of the checks fail.
- On the test laptop's own session (Fedora 44, KWin 6.7.5, four desktops in one row), with a
  virtual touchpad made through `/dev/uinput` that libinput 1.31.3 takes as a touchpad (three-
  and four-finger swipes and pinches, as `libinput debug-events` showed): the installed 0.5.0 snap
  script with this change's gesture code (`Gestures.js` and the gesture part of `main.qml`, the
  same text) put in `~/.local/share/kwin-wayland/scripts`, which KWin 6.7.5 reads before
  `kwin/scripts` (`src/scripting/scripting.cpp` 757-760). A changed script needs a path KWin has
  not loaded before: its QML engine keeps a file it compiled (the second and third runs, from the
  same path, ran the first one's code). With the defaults three fingers up opened Overview (no
  wait), down closed it, then showed the desktop and gave it back; four fingers pinched in opened
  and closed the launcher (`activateLauncherMenu`), spread out showed the desktop and gave it
  back. With the keys set as the page writes them: three fingers left (All windows) went to the
  next desktop and then opened All windows, the script having waited one check for KWin's slide;
  right (Grid of desktops) came back and opened the grid, the same; four fingers pinched in sent
  quick settings `toggle:<nonce>` twice, spread out `notifications:<nonce>`; up (Nothing) did
  nothing; down (Snap layouts) found no window to place. The machine was left as found (the
  script's keys deleted, the installed script loaded again, the first desktop current).

## Dynamic tiling (2026-11-12)

The per-workspace master-and-stack tiler (issue #115) lives inside `plasmafusion-placement`:
the writer takes exactly one provider, and the tiler IS that provider's policy consumer —
a separate package would need a fork-side per-window suppression seam the first slice
deliberately defers.

### How it works (Option A, the anchor approach)

- **Toggle on** ("Plasma Fusion: Tile Workspace"): the active window becomes the master, and
  the screen that is tiled is that window's own (`viewOutput`), not KWin's active screen:
  the active screen is where the window stood when it was activated, a window moved to
  another screen since (a script's move, a rule's) leaves it behind, and a tile made there
  admits no window of another screen (on hardware the press did nothing, 7). The master is
  admitted into the transient tile through `Workspace.transientTiling().createTile()` +
  `admitTile()` with the provider token; the workspace's other eligible windows become the
  stack, their pre-tiling floats saved, placed by direct `frameGeometry` writes in the
  endpoint-rounded column (the snap script's discipline: `Tiling.stackRects`). The window
  inside the admission call is already managed for the memory (`tiler.admitting`): the native
  admission can land it on the tile before `admitTile` returns, and a record there would put
  the tile into the memory and move the provider's revision under the admission. An
  admission refused as busy (3) or ineligible (7) may pass: the first is a released master
  whose record is being settled, the second a configure the client has not answered yet
  (an activation right before the shortcut, or the previous session's restore when the
  shortcut moves the tiling to another output). The tiler releases the tree and tries the
  same view again every 50 ms, at most 8 times; every other refusal, and the last attempt's,
  stands. Pressing the shortcut again drops a start that is still being retried. The native
  interface itself retries nothing. A bar's set (P5, the layout provider's state below) reaches
  the same start through `tiler.applyMode`, with the view the bar's menu was prepared for, the
  app the menu was opened from and an outcome that every end of the start calls once - started,
  or refused `not-eligible`, `tree-refused`, `admission-refused` (its code in the journal) or
  `unavailable` - a retried start's once its retry ends; each retry first checks again what the
  set's start needs (its target, its view's existence, the provider's lifetime and shell), and
  a press of the shortcut during the retry tells the set it was cancelled.
  The native layer admits a window only from the place the memory has for its app
  (`NATIVE-TILING-CONTRACT.md`, the admission's steps 2 and 3), and the two differ whenever
  the app's last record was another window's: on hardware the master's app had opened a
  second window, that window was closed where it stood, and every later toggle on the master
  was refused (8) until the master moved. So the toggle first records the window's own
  floating frame as its app's place (`recordForAdmission`), by the memory's ordinary record
  and under its rules - nothing in the window's quiet second, nothing of a held, ignored or
  unsettled window. Not while another window of the app is open: the native layer refuses a
  key two windows share (8) and the memory stays as it is - a window counts as the app's by
  the key the writer holds it under as well as by what it calls itself now. And not a window
  the native layer still has a record for (`floatingFrame(window)` answers): a release left
  it where it stands and nobody has returned it, its admission answers busy, and where it
  stands is nobody's choice. A rectangle is no such evidence: a window the user put on the
  tile's own rectangle floats there, and is recorded and admitted like any other. On a fork
  build that cannot say what it keeps of a window (no `floatingFrame`) the toggle records
  nothing.
  Such a window is no stack member either (`nativeKeeps`), awake or minimized at the toggle:
  a cell would be one more automatic rectangle for it, and the frame it stands on would be
  saved as its float. This is the script loaded again while a released master's record was
  held: the earlier instance went before it ended the record (its teardown's restore never
  started, the user moved the window while the restore was in flight, it stopped without
  its teardown). The script's start ends such records (`tiler.adoptStranded`, #175): every
  window `nativeKeeps` finds becomes a released master of the new tiler - back to the
  floating frame the record holds unless the user put it where it stands, then settled, as
  after a native teardown - and can be tiled again. The fork's change for #175 lets the
  current provider settle a record once the provider that admitted the window has retired;
  on a fork without it the settle answers 2 (another provider's), the entry goes, and the
  window is left exactly as it is until it closes.
  A window whose place the memory does not take is refused (8), as before: an ignored app's
  window that moved since its last record, a window with a sibling open, a window that
  stands on a cell the tiler took back (below).
  The master's frame is the tile's rectangle where the window reaches it. On a
  fractional-scale output most whole-pixel rectangles are off the pixels a frame can have,
  and the fork gives the window the tile's corner and the largest size it reaches inside the
  tile (`Window::transientTileFrame`); `masterWindowRect()` stays the tile's rectangle, so
  the stack column does not move.
- **Stack placement history** (#214): on a fork that exposes `placeStackWindow`, the script
  passes each cell, the admitted tree generation and its provider to that call. KWin does
  not save those temporary cells as ordinary output-layout geometry. A refused call does
  not fall back to an unmarked cell write. Older forks without the method still use the
  existing geometry setter. Restoring a floating frame remains an ordinary geometry
  request; the new call does not change master ownership or ordinary layout history. If a
  window minimizes during a placement notification, the newer layout takes over and the
  minimized member stays eligible to rejoin. A refusal during that reentry can return a cell the
  tiler still owns, but a superseded request leaves the newer geometry alone, including when a
  newly opened window has a remembered frame. Other refusals still allow the usual open restore.
- **Toggle off**: the stack windows return to their saved floats (see "A float given back
  too early" below); the master restores through
  the native explicit restore (the facade's `restoreWindow(master)` — Meta+Backspace's action
  for that window; the scripting `Workspace` has no slot for it, and a first version that
  called one threw on hardware and left the session stuck); the tree releases
  (`releaseTile`, whatever the restore did). The restore comes first because it restores an
  owned window only. The session is ended before the native layer is told, because the
  release reports the tree's end before it returns. The completion is asynchronous: the
  `transientRestorationCompleted` signal marks the boundary.
- **Native teardown**: the facade forwards `treeChanged`; a change with no live tree is
  session-end — the stack floats restore, the session clears. This covers master close,
  output removal, desktop removal, provider retirement, key conflict, a manual quick-tile or
  move of the master, and output transfer — every native path at once, for free. Adding,
  removing or rescaling an output ends the session, whichever output it is on: KWin then
  re-checks the position of every window (`Workspace::rearrange()`, whenever any output's
  area changes), and that releases the master (#211; the order seen in a native run, the path
  read in the fork's code). The
  controller keeps a tree whose window has left it; the facade ends that tree, which is what
  turns a release of the master into this signal. A release that is not the explicit restore
  (a removed desktop or output, a second window of the master's app, a move of the master,
  a re-check of the work area) is detach-only (`NT03-RESTORATION-SPEC.md`): the native layer
  leaves the master where the release left it, at the tile's size, and keeps its record, and
  while that record lasts Window Restore is consumed without a restoration and an admission
  of the window answers busy. The tiler ends it (`releaseMaster`, 2026-11-13; on hardware a
  removed desktop had left the master at the tile's size, refused by every later toggle
  until it closed). It asks the native layer to settle the record (`settleWindow(master,
  token)`) and acts on the answer:
  - nothing to settle (1): the explicit restore is returning the master and completes its
    record by itself, or the master closed. The tiler touches nothing.
  - neither on its floating frame nor placed by the user (4): the master goes back to its
    floating frame, as the stack does, by an ordinary request under the `placing` guard and
    the restore's quiet second. The frame is the native record's own
    (`floatingFrame(master)`, which follows the window to another output and off an
    unplugged one, and on an output of another scale has its size on that output's
    pixels), or the frame saved before the admission on a fork build without it;
    never one on a display that is gone (`Tiling.touchesScreen`).
  - not settled (3): the client has not answered a configure, the user is still moving or
    resizing the window, or it is maximized, full screen or quick-tiled. A master that still
    stands on its tile (`Tiling.onMasterTile`: the tile's corner, at the tile's size or the
    fit inside it) is returned at once, unless it is in the user's hand or in one of those
    modes.
  - settled (0): the frame the master stands on is recorded as its floating placement. The
    native layer settles only on the floating frame or where the user's own interactive move
    or resize left the window, so no automatic rectangle can be recorded.
  The question is asked again every 100 ms, at most 30 times. A record that has not settled
  by then is held (a maximized or full-screen master, a client that does not answer): the
  window's next geometry change asks again, and so do the end of a drag and a toggle on the
  window once it is in an ordinary state. Until its record is settled nothing of a released
  master is recorded, and a new session leaves it out of its stack. A released master that
  closes takes its entry along and records nothing (its native record ends with the
  window); the tiler never hands the facade a window that is closing or destroyed
  (`Tiling.alive`: a script's reference to a destroyed window is neither null nor falsy, and
  reads "not deleted"). The placement memory
  counts a window the tiler holds where it floats, not on its tile or cell (`siblings`), so
  a second window of the master's app is not restored onto the spot the master returns to.
  On a fork build without `settleWindow` the tiler leaves the master as before. When the
  script goes (disabled, reloaded) the tiler disconnects from the facade and from every
  released master it still holds: both outlive it.
- **The script going mid-session** (disabled in KWin Scripts, reloaded by an update, KWin
  quitting): KWin unloads a declarative script by deleting the object that owns it, and the
  first thing that goes is the script's own context, which carries the `KWin` object;
  `Component.onDestruction` runs while that context is being torn down. A lookup of the
  `KWin` object from there crashed the compositor (2026-11-14, found by NT08's session check:
  the tiler's teardown moved a stack window back to its float, the window's
  `frameGeometryChanged` reached the placement memory's handler, and the handler read a
  setting). So the script is `going` from the first line of its teardown: `setting()`
  answers its fallback and reads nothing; the memory's window handlers go first, then the
  tiler's own connections (the members' watches, a released master's drag, the facade's
  `treeChanged`), and only then does the session end as the shortcut ends it - the stack on
  its saved floats, the master's `restoreWindow`, `releaseTile` (`tiler.teardown`). A
  released master's record settled in that teardown is not recorded: recording reads the
  settings. On the fork's `v6.8.2-pf3` the master then came back at its floating size but
  at the tile's corner, and a new instance's admission of it answered busy until it closed:
  the fork's restore did not complete once its provider was gone (#174). From `v6.8.2-pf4`
  on it completes, and the master lands on its float as after the shortcut's untoggle (the
  VM's NT08 pass: the re-toggle after the script came back is accepted). Other ways a record
  can be left after its provider is gone still last until the window closes (#175).
  The window whose arrival ends the session is no member of it. The native layer has
  released the master by the time the script sees the app's second window, the tree's end
  follows in a queued call, and in between the session still reads active (`vacated`: the
  master has no tile; an owned master keeps its tile through full screen and back). On
  hardware that window was given a stack cell, lost it an instant later, stayed on the cell
  (next item) and was recorded there a second later, which also made every later toggle on
  the master fail. It keeps the place KWin gave it and records nothing when it opens: the
  app's place is the master's.
- **A float given back too early**: KWin applies a request for the size a window already has
  at once and sends no configure. A stack window that gets its float back while its cell's
  configure is still in flight (a second press of the shortcut a few milliseconds after the
  first, a native teardown right after a window joined) therefore has nothing on its way to
  the float: the client's answer to the cell lands afterwards, KWin takes it as the
  window's request, and the window stands on a cell no session owns - on hardware three
  times out of three, 15 ms between the presses. For five seconds after a float restore the
  tiler remembers the cell the window had last been given, and when that cell lands and
  KWin is not still asking for the float it asks for the float once more
  (`returnFromStaleCell`, `Tiling.staleCellLanding`): the sizes differ now, so the client is
  told. Once per window and restore (`staleCellMillis`); a window in the user's hand or in a
  mode of its own is asked when it is out of it, and a new session's members are that
  session's (their entries go when it takes them).
  A cell the tiler took back is no placement for as long as the window stands on it
  (`onStaleCell`): not in the quiet second and not after it, not by a geometry change, the
  settle pass, a toggle's record or the window's close. That holds for the answer that comes
  after the five seconds too, and for one the float did not follow; the entry goes when the
  window stands somewhere else, once the float has been asked again or the five seconds are
  over and the window has settled where it is.
  A window that has settled somewhere else since its float came back - the user moved it,
  the app moved itself - is taken back to that place when the cell's answer still lands (a
  slow client's can, after the move), not to the float the session saved. A frame KWin's
  request has not reached yet is no such place.
  While the entry lasts the window counts where it is going (`floatOf`): a new window of
  its app is not restored onto the float it is returning to, though it still stands on the
  cell.
  The other way round, an off and an on in quick succession: the window still stands on its
  cell while the float's configure is in flight, and the new session would save the cell as
  its float - where every later untoggle would put it. A member's float is where the window
  is going (`floatEntering`): the float the last session saved while it stands on that
  session's cell, KWin's request while the frame is not there yet, its frame otherwise.
- **A press between the master's release and the tree's end** (`vacated`, above): the
  native layer has released the master and nothing of it is the session's any more. The
  untoggle's explicit restore would find no record it owns, and nobody would settle the one
  the release left. The press is that native teardown, taken now: the stack goes back, the
  master is returned and its record settled as after any native release, and the vacated
  tree is released. The same when the script goes in that moment, and when a bar's Tiled set
  with a prepared app comes then: the view is tiled no more, so the set is handled as on an
  untiled view, and one with no app is refused `no-target` (see "The layout provider's state").
- **Live**: new eligible windows on the tiled workspace join the stack (a window with a
  remembered placement keeps it as its saved float: the untoggle returns the app to its
  remembered spot, as the memory would have placed it); a window the stack
  cannot manage - not resizable, or a minimum size above the cell it would get - is handed
  back untouched (its remembered placement applies, and its own moves reach the placement
  memory); closed or minimized windows leave the layout and the column refills, a minimized
  one rejoining on restore with its pre-tiling float kept; a window that joins live keeps
  the settle pass: one second after it opens, the memory records its saved float (never the
  cell it sits at - invariant 7 keeps automatic rectangles out), so its next open has a
  placement even if the user never moves it. The timer can run before the client commits
  an accepted placement, when the frame still shows its old float. A record carrying that
  saved float skips manual-move detection; geometry changes still check for a move. The
  memory's ignore policy still decides whether anything is recorded (an ignored app's
  joined window records nothing, settle pass included); the provider's `record()` skips
  managed windows and the close of a managed window records nothing (invariant 7: automatic
  rectangles never enter placement memory), and the tiler's own float restores quiet the
  window for the restore's settling second, so a client's late commit of a cell cannot
  record as the float. The workspace is the desktop *and* the activity *and* the session's
  output: windows of another activity are not candidates even on a shared desktop, and a
  same-desktop window on another screen is not the session's to place (stacking order top
  first: KWin lists the bottom-most first, and the stack's first cell is the top-most
  window's).
- **Minimized-before members**: the workspace's minimized windows at toggle-on are
  members-to-be, not strangers: their floats are saved and they are watched from the start
  (restoring one during the session emits no `windowAdded` - it was there all along), so a
  restore rejoins the layout instead of floating over it (`Tiling.dormantCandidates`) - but
  a minimized window that is full-screen or manually tiled keeps that state through the
  restore, and a relayout never overwrites it, so those are strangers; the rejoin rechecks
  the eligibility for the same reason. A window that *arrives* already minimized while the
  session is live is the same member-to-be (`Tiling.eligibleDormant`, the one rule both
  paths read): it is watched on arrival - for it too, a later restore emits no
  `windowAdded` - with the remembered placement as its saved float, as for every new member.
- **Leavers stop being managed**: a member that moves to another desktop, activity or output
  during the session is detached (its `desktopsChanged`/`activitiesChanged`/`outputChanged`
  ends it): the session is per-workspace and per-screen, its cell belongs to the view it
  left, and the float is dropped so the untoggle cannot drag it back - the geometry it
  carries over is the user's own. A dormant member-to-be that moves away while minimized
  loses its saved float the same way: it never joined the layout, but the float described a
  view it left, and the untoggle must not drag it back there either.
- **A manual move of a stack window floats it**: the tiler never fights the user for a cell,
  for the memory's ignored apps as much as recorded ones (the tiler's membership decision
  runs before the memory's `IgnoreApps` guard - an ignored member's move by hand leaves the
  session too, or a later relayout would put it back in its cell over the move).
  The tiler's own writes are excluded twice - they run under a `placing` guard, and they land
  on the cell the layout assigned, to the output's pixel (`Tiling.isOwnCell`: the synchronous
  write and the client's late commit of it alike; off a scale of 1 KWin snaps the frame to
  device pixels and gives the client a whole logical size, so a 718 px cell lands as
  717.75 px at 133%; `Tiling.cellSlack` is how far a landed frame may be from its cell, and
  the largest over the outputs applies, since an X11 window lands on Xwayland's scale) -
  so anything else is the user's hand: the member is
  detached, the move is recorded as its floating placement, and the untoggle cannot write the
  saved float over it. The master is exempt (its manual teardown is native, and its maximize
  or full-screen frames are mode changes, not hands - reading them as moves collapsed the
  stack once; `cellRects` holds stack cells only, and the check is stack-members only).
- **One session at a time, on the workspace it was invoked on**: the controller holds one
  tree, the TileManager allows one transient root per desktop - this is the contract, not a
  limitation to hide. A toggle on another workspace ends the session there (its floats
  restore on that workspace) and lays out the current one, so the action never untoggles a
  desktop the user left behind. The workspace is the desktop *and* the activity *and* the
  output (`Tiling.sameView`, the session's one scoping rule): a toggle invoked while another
  screen is the active one tiles that screen - the same desktop on another output is not
  this session's view. The invocation's view is captured before the untoggle: the master's
  native restore raises and focuses the old master, which carries the active window and
  screen over to the old session's view, so `start()` lays out the captured view, not
  whatever the teardown left current, and the focus goes back to the window the shortcut was
  invoked on.
- **The divider follows the master**: the stack column starts at the master's native cell
  edge, read from the facade at each relayout. The tile is relative to the output's root,
  so the native layer rescales it when the geometry changes; a screens change also forces a
  relayout. A strut change without a screens change heals at the next membership event.
  After a shortcut width request the divider stays put until that request settles.
- **Infeasible windows float**: a window whose minimum size exceeds its cell is left
  floating (the defined safe state), not squeezed or dropped - and it stops being managed:
  the tiler never wrote its geometry, its moves are placement memory again, and the untoggle
  does not drag it back to where it floated before the session. Feasibility is judged against
  the cells as they would be for the set being placed: the worst fit leaves first and the rest
  are re-tried in the larger cells (a 300 px column with minimum heights 100, 100 and 200 has
  no three-way cells, but the two that fit place once the tall window floats), and a window
  too wide for the column is never feasible at any count. The same holds when a later
  addition shrinks the column below a placed member's minimum: the member's saved float goes
  back before the detach (`Tiling.floatRestores` - it sat at a cell no untoggle could undo),
  where a window the layout never placed already sits at its own float. That reflow restore
  quiets the window for the restore's settling second, like the untoggle's: a late commit of
  the starved cell arriving after the member left the session must not record the cell as
  its floating placement.
- **Restored floats stay on a live screen**: an output that goes away takes its coordinates
  with it, and KWin has already evacuated such windows - the untoggle and the teardown
  restore a saved float only while it still lands on a screen the session has, so a stale
  absolute rectangle cannot drag a window offscreen over the evacuation.

### Layout policies (2026-12-01)

A session lays out its members other than the anchor with one of two policies:

- **Master/stack**, the default and the only layout before 2026-12-01: the column of
  `Tiling.stackRects`, top to bottom in session order.
- **Dwindle**: the same column area, split once more for each further member. The newest leaf
  is halved, side by side when it is at least 1.2 times as wide as it is tall and one above the
  other otherwise (`Tiling.layoutDwindle`). A member whose cell is too small floats, the worst
  fit first (the largest ratio of minimum frame to cell, the earliest on a tie), and the rest
  are laid out again in the larger cells. A cell without area, which deep halving reaches, fits
  no member.

Under both policies a cell fits a member when it holds the member's smallest frame: its client
minimum (`minSize`) plus its decoration (`Tiling.minimumFrameSize`, from the frame and client
geometry), because KWin constrains a frame through its client size. In a cell between the client
minimum and that frame KWin clamps the frame larger: a Wayland client's later commit lands off
the cell, reads as the user's hand and is recorded as the app's place, and an X11 frame, clamped
at once while the tiler places it, overflows its cell (2026-12-01; until then both layouts
compared the client minimum alone).

"Plasma Fusion: Use Master/Stack Layout" and "Plasma Fusion: Use Dwindle Layout" select the
policy of the session on the view they are invoked on: the desktop, the activity and the active
window's output, read as the toggle reads them. From another view they change nothing. A
selection keeps the anchor, its current native tile, the members and their order. Selecting a
layout does not resize the master; dwindle splits only the area to the anchor's right.
Only a real change lays the members out again and moves the layout provider's revision. The
policy shortcuts also update the saved choice when the current session comes from an opted-in
desktop. Within the same view, focus moves no frame under either policy. A member the user
moves, quick tiles or minimizes leaves the stack as before. In a shortcut-only session closing
the anchor or a manual action on it ends the session through the native path.

The shortcut-only session starts on master/stack and its selection ends with the session.
There is also a desktop preference, chosen in the top bar on a fork with the placement writer
and owned-width API. The script stores it in `$XDG_CONFIG_HOME/plasmafusion-layouts.ini`,
under `DesktopLayouts`, keyed by the stable virtual desktop ID. An unset desktop is Floating.
The desktop choice is independent of the native tree and stays through an empty desktop,
switching views and a compositor restart.

An opted-in session gives a lone master the full width of KWin's usable work area, with the
native tile's padding and fractional pixel fit. It splits when an eligible stack member fits,
and grows back when the stack empties. Closing the master can admit a surviving window after
the native teardown and float restoration. Manual detach leaves that window floating. The
unbound width shortcut changes the split while the stack has members. Automatic full/split
changes use the same native receipt as the shortcut; pending configures leave the stack in place.
If KWin refuses the last window's full-width target, it returns to its saved float. Selecting
Floating restores the owned windows. On a fork with layout transitions, the provider opts the
persistent native generation in before admission and uses scoped restoration calls for an explicit
Floating choice. A fork without those methods, or one that declines a call before dispatch, uses
the same geometry paths as the legacy untoggle. Teardown and late-stack recovery keep their
ordinary restoration paths.

KWin starts the transition after accepting the new frame. At normal Plasma animation speed,
windows ease from their last displayed pose over 250 ms. While a transition is running, pointer
and touch coordinates follow the presented frame. Manual window moves and resizes stay direct,
as do layout changes at Instant speed. With multiple outputs, KWin uses direct placement if
either end of the transition extends outside the owning output.

The provider still reports the live policy internally. An online, capable view may also report
`desktopLayout` (`floating`, `master-stack`, or `dwindle`) even when `tiled` is false. A version-1
set with `scope: "desktop"` chooses the desktop preference through the same prepared popup and
handle checks, with or without an app target. The legacy unscoped Floating/Tiled sets remain
session-local. A caller of `setSession` that names no policy still has a master/stack session.

Tests: the pure rules in `tiling.test.js` (`layoutDwindle` with exact cells for one to four
windows, the aspect rule, cells without area, feasibility and order; `minimumFrameSize`;
`layoutForSession`, `setSessionPolicy`); the real script offscreen in `tiling_lifecycle_test.py`
(the `dwindle` run: the view a selection acts on, launch and reflow, focus, manual detach, the
switch back, untoggle, closing and manually releasing the anchor, a selection between the
anchor's release and the tree's end; the native stack matrix with dwindle selected after each
enable, whose reentry hooks fire in the enable pass; the `dwindle-reentry` run, a member
minimized and the anchor released inside the selection's own pass; the `frame-minimum` run, a
member whose title bar makes it too tall for its cell; `stack-open-settlement`, two feasible
stack placements still pending when the open timer records their floats, followed by snapped
commits and exact untile; an unload with dwindle selected); and a
private Wayland session, `packages/kwin/tests/vsession/scenario-adaptive-tiling.sh`. On the
ThinkPad with kwin 6.8.3-1.fc44.pf1 at scale 1 (2026-12-01) the scenario failed 8 of its 87
checks against the earlier script (the two actions and the dwindle cells) and passed all 87 with
the policies; with the dragged window's record added (88 checks) it passed all 88 against the
script as described here.
That KWin build has no `placeStackWindow`, so the hardware run placed the stack through the
script's direct frame writes; native stack placement is covered offscreen only. The scenario
sets the Plasma Fusion decoration, which snaps its title bar to the output's pixels; at scale
1.333333 (1920x1200, the ThinkPad panel's own) it passed all 89 checks with the decoration check,
every frame within one logical pixel of the scale 1 run. With the seed's Aurorae theme, whose
50 px title bar is off the output's pixels at 133%, the native admission refuses every test
window (`docs/DEFERRED.md`).

### Shortcuts (sequence-less; the user assigns them)

| Name | Action |
|---|---|
| Plasma Fusion: Tile Workspace | toggle on/off |
| Plasma Fusion: Use Master/Stack Layout | the session on this view lays out its stack as master/stack (the default) |
| Plasma Fusion: Use Dwindle Layout | the session on this view lays out its stack as dwindle |
| Plasma Fusion: Use Columns Layout | switch the active desktop workspace layout to Columns (requires KWin `applyWorkspaceLayout`; refused on transient-only backends) |
| Plasma Fusion: Toggle Tile Zoom | temporarily expand the active tiled window to `MaximizeArea` without mutating the underlying tile tree (requires KWin `applyWorkspaceLayout`; no-op on transient-only backends) |
| Plasma Fusion: Toggle Master Column Width | toggle the admitted master between its starting width and the alternate on this view, or Equal vs anchored Focused-Wide in Columns |
| Plasma Fusion: Promote Window to Master | swap the focused window with the master in Master/Stack or move the focused column to slot 0 in Columns (registered when KWin provides `applyWorkspaceLayout`; no-op in a transient Master/Stack session without an independent workspace view) |
| Plasma Fusion: Tile Focus Master | focus the master |
| Plasma Fusion: Tile Focus Next | next in the cycle (master → stack → master) |
| Plasma Fusion: Tile Focus Previous | previous in the cycle |
| Plasma Fusion: Refresh Layout Controls | the bars ask for a read of their requests; it needs no key ("The layout provider's state") |

Assign **Toggle the width of the tiling master column** in **System Settings → Keyboard →
Shortcuts**, under KWin, or pick a guided zero-collision preset (**Off (manual)**, **Vim-style**,
or **Arrow-style**) in **System Settings → Appearance & Style → Plasma Fusion → Windows & Input →
Windows** (`plasma-fusion tiling-shortcuts apply vim|arrows`; `docs/parts/kcm-cpp.md`,
`docs/user/SHORTCUTS.md`). Both the KCM and CLI skip unregistered actions gracefully, never steal
keys held by another action, and leave custom user bindings untouched. It is unbound by default and appears only when KWin provides the
native `resizeMasterWidth` API or the workspace layout API (`applyWorkspaceLayout`), and the
placement script registers as the native writer. Stock KWin and older forks do not register the
action. On a desktop with a layout of its own (layout menu, "Independent workspace layouts") it
acts on that layout and the session below is not involved.

The starting width is the session's `MasterFraction` when the master was admitted. The
alternate is 60% if the starting width is at most 50%, otherwise 40%. Each press switches
from the last width KWin accepted, even if the client committed a different size. The
divider moves only when the master's committed and requested frames both match the accepted
target in ordinary window mode. The action preserves focus, applies to either layout, and
does not change the configured fraction or the floats restored when the session ends.

### Config (`kwinrc [Script-plasmafusion-placement]`)

The keys are flat (no nested group): `KWin.readConfig` reads the script's own kwinrc group
and nothing below it, so the KConfigXT group in `main.xml` stays empty and the KCM writes
where the script reads.

| Key | Type | Range | Default |
|---|---|---|---|
| `MasterFraction` | Double | 0.25–0.75 | 0.5 |
| `StackGap` | Int | 0–48 | 8 |

### The pure rules (`Tiling.js`)

The layout math lives in a `.pragma library` with node tests (`tiling.test.js`): the fraction
clamp, the endpoint-rounded stack column, the per-window feasibility check, the layout
separation (feasible placed, infeasible floated, the column re-filled between just the
feasible), the dwindle layout (`layoutDwindle`), the session's layout dispatch and selection
(`layoutForSession`, `setSessionPolicy`), the session structure, the focus cycle, the float
save, the one workspace rule (`onWorkspace` - the candidates, the managed windows and the
leavers read it), the
minimized-before members (`dormantCandidates`, and `eligibleDormant` - the one rule the
toggle-on scan and the live add of an already-minimized window read), the reflow float
restores (`floatRestores`), the toggle's view comparison (`sameView`), the own-cell test
(`isOwnCell`), the late answer to a cell that was taken back (`staleCellLanding`), the
released master's tile test (`onMasterTile`, with `tileFitShort` for how
far inside its tile a fit can be), the native answers the tiler asks again about
(`settleAgain`, `admitAgain`), the screens a returned master may show on
(`touchesScreen`), a rectangle's equality to the last bits (`sameRect`) and whether a window
reference is still a window (`alive`). Every guard of the script on a window reference uses
`alive`, in `main.qml` as here, and the suite checks that no file of the script reads a window's
`deleted` outside it: a reference to a destroyed window reads "not deleted" (#182). The eligibility predicates (`eligibleForMaster`, `eligibleForStack`) mirror
the snap script's `usable()` guards and leave out a window that keeps itself off the taskbar
or the window switcher (`userWindow`: the XWayland Video Bridge's invisible window took a
stack cell on hardware). The layout provider leans on `eligibleForMaster` too: a window that is
not normal (a shell's popup, dock or desktop), a closing window or none is never the app a bar's
menu acts on. The QML path is covered too:
`tests/offscreen/tiling_lifecycle_test.py` loads this `main.qml` under the stand-in KWin
module with a mock `TransientTilingApi` and drives the native admission, the stack geometry
writes, the untoggle, the native teardown and a refused tree (see the Tests list). The mock
and the stand-in `Workspace` answer only what the compositor answers: a call the mock takes
and KWin does not is a failure only hardware shows.

### The layout provider's state

The bars' layout controls (the workspace layout control)
are to learn from this script whether supported tiling is available and whether a session is
on for their view; the script stays the only authority. `contents/ui/LayoutProvider.qml` keeps
that state for it, the lifetime's identity name on the session bus, the requests the bars send
and the answers it publishes to them.

- `capable` is the native verdict while online, and false while offline. The script binds the
  verdict (`nativeCapable`): the writer accepted the registration (`nativeWriter`), the memory
  loaded from it (`loaded`, late if the read retry finds it) and the tiler's facade is complete
  (`tiler.apiAvailable`). The legacy lane, a refused registration and a facade without
  `restoreWindow` never report ready.
- `active` and the session's view as a bar names one - `desktopId`, `activityId`,
  `outputName` - come from the tiler (`tiler.reportSession`) at the end of a start and right
  after each reset, the untoggle's and the native teardown's. The view is the session's own:
  the one the shortcut was invoked on.
- `revision` is 1 once the script has started (`start()`, at the end of
  `Component.onCompleted`), then moves once per change of the above, of `online`, of a bar's
  own view (`views`, below), at the end of a holder's preparation or with a set's completion
  decided after its read (below), and never otherwise: a relayout, a live join, a refused tree
  or a refused admission move nothing.
- `online` lasts from `start()` until `retire()`, which `Component.onDestruction` calls right
  after it sets `going`: the provider goes offline once, with no capability or session left,
  before the teardown's untoggle, which moves it no more and reads nothing of KWin for it.
- `label` is drawn fresh for each instance (the MD5 of a timestamp and four random numbers, as
  the layout probe draws its own). It owes nothing to the native token, which the provider is
  never given; a refused registration keeps no token either (`providerToken` is cleared).
- The identity name, `org.plasmafusion.LayoutProvider.p` and the label, is the layout probe's
  transport from P0: a fence between provider lifetimes, not authentication, with no object
  exported. `start()` asks for it whatever the capability, without queueing (`RequestName`
  with flag 4, through `org.kde.plasma.workspace.dbus` with an explicit `(su)` signature, so
  the plugin sends the flags as a uint32: its source is the same at plasma-workspace 6.7.5 and
  6.8.3, and a 6.8.3 session granted the name); once it is granted, its owner - this
  connection, KWin's - is read (`GetNameOwner`), and only a unique connection name makes the
  identity ready and is kept as its owner (`selfOwner`, set before `identityReady`, so whatever
  reacts to the flag finds the owner). `retire()` releases it (`ReleaseName`) with the name it
  stored, last - after the offline frame (below) - dropping a request still pending, so nothing
  of a torn-down context is looked up and a late answer reaches nothing. A name not granted, or
  an owner that cannot be read, is said once and leaves the lifetime without an identity; none
  of it moves the revision.
- The requests come the probe's way too. A bar's clock (`org.plasmafusion.clockpill`) saves its
  request in its `layoutRequest` field (General group) and wakes the provider with "Plasma Fusion:
  Refresh Layout Controls", a shortcut with no key; the clock's pill sends queries (P4), and the
  intents (below) are for P6's menu. The provider reads once its identity is ready - the requests
  saved before this lifetime are read too - and once per wake, one read at a time (the wakes during
  a read make one more read after it): it looks up the shell's owner (`GetNameOwner` of
  `org.kde.plasmashell`) and reads every clock's request from that unique connection with one shell
  script call (`evaluateScript`). The script reads at most 16 widgets and requests of at most 2048
  characters, keeps only a consumer label of 1 to 128 characters and a request number of 1 to
  2147483646, copies only `consumer`, `request`, `version`, `intent`, `outputName`, `epoch`, the
  view's `desktopId` and `activityId` (which a prepare names), `mode` and `handle` (which a set
  names), and carries widget data as JSON, never as code; with the rows it says when it started and
  which clock widgets it saw (`widgets`), those whose request field is empty (`empty`, a withdrawn
  request) and whether there were more than it reads (`truncated`). The provider checks every row
  again: a version-1 `query`, `prepare` or `set` for a named output is a request (`requests`), a
  prepare only with its frozen context, an `epoch` of 1 to 64 characters and a view whose desktop id
  has 1 to 128 and whose activity id at most 128, a set only with a `mode`, tiled or floating, and a
  `handle` of 1 to 128 characters; any other row with a well-formed identity is refused before any
  action, with its reason - `version`, `intent`, `output`, or `malformed` for a prepare or set
  without those fields (`refusals`); a row without one is dropped. A read that finds no shell - no
  owner, or one that is no unique connection - ends quietly; one the shell fails or answers
  malformed (the start missing, or an inventory that is no list of at most 16 widgets naming only
  those as empty, or rows that name a widget twice, one it does not list or one it lists as empty,
  among them) is said once; either keeps the last requests and refusals. An answer longer than
  any the scripts print (`answerLimit`, 262144 UTF-16 code units) is malformed too, and is not
  parsed at all: the reader's longest is under 200,000 - at most 16 rows copied from requests of
  at most 2048 characters, which JSON.stringify prints again at most six times as long - and the
  writer's is two numbers. A successful read says what it found and how long it took (below).
  Failed calls and malformed receipts are timed from call to answer (round trip), for both reads
  and publications. A retirement ends a read in flight: the answers that come after it reach nothing.
- The answers go back the same way. Each request and refusal of the last read gets a frame in
  its clock's `layoutResponse` field (General group), and a publication writes all its frames
  with one `evaluateScript` call on the connection the requests came from. A frame says
  `version` 1, the `consumer` and `request` it answers, the provider's lifetime - `epoch` (the
  label), `identityName` and `backendOwner` (the identity's owner, KWin's connection, which a
  bar checks against the bus) - and the state's `revision` and `status` (`online`); then
  `capable`, `view` - the bar's view as the provider resolves it from the bar's output: that
  output's current desktop (`currentDesktopForScreen`), the current activity and the output's
  name, or null for an output KWin does not have - and `tiled`, whether a session tiles that
  view. A refused request's frame carries `refused` and its reason instead of the state. No
  window, title or token travels; the frames go as JSON data, the two line separators an older
  engine does not take raw in a string escaped. A provider that is not capable answers all the
  same, with `capable` false: the bars learn it from the authority rather than from a deadline,
  for one frame per new request. A widget is written again only when what its frame says
  changes - a new request, a state change, its view, another shell connection - when it comes
  back to the read after leaving it (the record keeps only the widgets read) or when the shell
  did not confirm its last frame (below), so a read that finds nothing new publishes only those
  (decision 1). One publication at a time, never during a read: a state change waits for the
  end of its turn and for the pipeline - the changes of one turn go out once, and ones that end
  where they began tell nothing - and the wakes during a publication make one read after it.
  The writer script prints how many frames it wrote and when it started. A publication that
  comes back is said once, with its frames, how many the shell wrote and how long it took
  (below), and confirms its frames only with a count of all it carried: fewer - a widget not
  found, and the answer does not say which - confirms none. Neither does a failed one, said
  once, nor one answered malformed - without the start, with a count it cannot have, or longer
  than `answerLimit` - said once too: the shell may have written their frames all the same (a
  script that failed after its writes, a call answered past the bus's timeout), so each widget a
  publication did not confirm is written again with the next one, whatever its frame says then,
  and a state that came back to what was last confirmed is told too. The retirement moves the
  revision, sends the offline frame (`status` offline, nothing capable or tiled) to every request
  and refusal it kept, then releases the name; nothing that answers after it reaches anything.
- Each request's view is resolved when the request is read - a widget's first request, or one
  that names another output; a request renewed for the same output keeps its view - and kept
  (`views`, only for the widgets read): a frame carries the kept view, never a newer one than
  its revision. A change of a desktop, the activity or the outputs - `currentDesktopChanged`,
  which KWin sends for every output whose desktop changed (with or without desktops per output,
  the same at 6.7.5 and 6.8.3), `currentActivityChanged`, `screensChanged` - resolves them all
  again, once per turn, and when one differs moves the revision: the bars whose view changed
  are told at once, at the newer revision, with no read. A change no bar's view sees moves
  nothing, and nothing is watched offline.
- The prepared target (P5): a bar's menu prepares its action, and what it acts on stays inside
  KWin, in the provider's one slot. The provider follows focus (`windowActivated`): it remembers
  the last eligible app (`Tiling.eligibleForMaster`), which a shell surface keeps and any other
  window clears, and a shell applet popup activated straight from that app, or from a shell dock
  or desktop surface on its output while the app is remembered, hands the app off; each focus
  change replaces the handoff. It starts from the app that holds focus when the provider starts
  (the script enabled or reloaded in a running session), as if that activation had been seen; a
  popup or any other window holding focus then is not taken, and its activation stays unseen.
  A surface is the shell's only with the shell's PID, which the bus
  gives for the connection read from (`GetConnectionUnixProcessID`, looked up beside the read
  once per connection; each connection with a PID takes the next shell serial), on the output
  meant, as an applet popup, dock or desktop window that is not a normal window: a class or app
  id proves nothing, and with no PID known nothing is the shell's (the layout probe's rule,
  `testing.md`). A `prepare` names the frozen context of the answer its bar holds, `epoch` and
  `view` (`desktopId`, `activityId`), and is decided once, refused in this order:
  `stale-context` when the epoch is not this lifetime's or the view not the output's now, so a
  prepare saved under another lifetime is stale whatever else holds; `unavailable` while the
  provider is not capable or knows no PID for that connection; `busy` while another widget holds
  the slot; `popup-focus-unconfirmed` unless a verified shell applet popup on the bar's output
  holds focus and its activation was seen. Otherwise the slot is taken for the bar's view with a
  handle, `<epoch>:<shell serial>:<slot serial>` (both serials monotonic for the lifetime,
  refusing on exhaustion), and with the handoff's app as its target when that app is eligible
  and on the view; never another window: with none the completion says `target` false and why,
  `no-target` or `focus-changed`. Any shell applet popup on the bar's output opened straight from
  the app passes, not only the bar's own, because the frames carry no focus state - carrying it
  would write every bar at each focus change: nothing wrong follows, but with two clocks on one
  output a slow prepare can leave the other's `busy` until the next focus change. Per widget one
  record decides each request identity once: the same identity and payload read again gets the
  recorded completion and nothing is done again, another payload is refused
  `conflicting-request`, a lower number `stale-request`, and a new consumer replaces the record.
  A request's frames add its `completion` (`intent`, `result` done or refused, `reason`,
  `handle`, `target`), carried by every later frame for that request, and the holder's frames
  `prepared` (`handle`, `ready`, `reason`); a query's frames stay as they were, the offline
  frames carry neither, and nothing prepared outlives the lifetime. A later focus change or the
  popup's close, the target leaving the view (its desktop, activity or output), turning into no
  eligible app as KWin notifies it (minimized, fullscreen, maximized, tiled, out of the taskbar
  or the window switcher, modal) or closing, the view's change (an output replaced by one of
  the same name too) and a new shell connection end the preparation. On shell replacement the
  old handoff is discarded and only a currently focused eligible app can seed the next.
  The holder is told `ready` false with the reason (`focus-changed`, `target-departed`,
  `view-changed`, `shell-replaced`),
  at a newer revision, until its next request.
  KWin notifies no change of moveable or resizeable, and a window turning transient is not
  watched; the slot's next check finds those. The holder's next request, however it is
  answered, or a withdrawal frees the slot and ends the preparation's frames; a widget gone from
  a complete inventory frees it as `consumer-retired`, told to no bar and with no revision step,
  and drops its record; a failed, malformed or incomplete read keeps both. A `set` acts on a
  preparation (below).
- Desired mode (P5): a `set` - `mode` `tiled` or `floating` and the `handle` its prepare's
  completion gave - acts only through the slot that handle names, its widget's for the output the
  set names, under this lifetime and shell, and as its holder's next request ends that preparation
  whatever follows; a set with an older request number than the preparation's frees it as any other
  request does. It is decided once per request identity and refused, in this order: `stale-context`
  when the handle names no such slot (another lifetime's or shell's, an ended or consumed one,
  another widget's) or the set names another output; `unavailable` when the provider cannot act and
  `busy` while the tiler retries a start, the shortcut's or another set's - both free the slot, and
  the menu prepares again on its next input; or the reason the preparation no longer holds, its
  popup's focus included, checked again as the set is handled (so a change KWin does not notify is
  found here). Otherwise the set consumes the slot and the script's tiler applies it
  (`tiler.applyMode`, which the provider is given as `applier`; it is never given the tiler or its
  token): Floating ends the session on the prepared view, or changes nothing, done either way; Tiled
  leaves a view already tiled as it is - re-selecting is no toggle, and needs no target - and
  otherwise moves the one session there as the shortcut's transfer does, the session elsewhere
  ending first, reported, then the start with the prepared app as the master, refused `no-target`
  with no app; focus goes to the app right after the first attempt, and a refusal leaves the old
  session ended. A view whose master has left its tile, its session's end still queued (`vacated`),
  is tiled no more: Tiled is handled there as on an untiled view, the vacated teardown taken now as
  a press takes it. A tiler that throws refuses the set `unavailable`, unless it had already
  answered it, and the read goes on. The completion is the tiler's outcome - `done`, or refused
  `not-eligible`, `tree-refused`, `admission-refused` or `unavailable` - decided at once or, when
  the admission is retried, once the retry ends: until then the frames carry none and a re-read does
  nothing. The decision is recorded only if the original record is still current. It comes, at a
  newer revision, to the frames of that exact set read again, and every later frame for it carries
  it. A set handled afresh after the original record was replaced keeps its own answer even when
  its payload is identical. A conflicting payload keeps `conflicting-request`, and a query reusing
  the set's number carries no completion.
  Each retry checks again only what its start needs - the target, the captured view's existence
  (its output, desktop and activity), the lifetime and the shell connection the set came from, as
  the reads know it: another one read since refuses it `shell-replaced`, while a shell gone with
  none read yet does not, as the start uses nothing of the shell and the next shell's bars ask
  afresh. It does not check the focus, which the transfer moves itself (the old master's restore
  activates the old master on the way, then the prepared app is focused), or which view is
  current: the set lays out the view it captured, as the shortcut does, and a switch the user
  makes during the retries stands. A retry that fails its checks refuses the set with what failed,
  an exception clears the pending retry and refuses it `unavailable`, and a press of the shortcut
  meanwhile refuses it `cancelled`. A tree created for an unaccepted admission is released even
  if the admission throws. A completion a failed publication
  did not deliver goes out with the next one, and the retirement ends the lifetime before any
  later outcome, so none follows it.
- In a real session (P5 slice 3, 2026-11-22): fresh containers of the test image
  `localhost/pf-layout-probe:f44-pf1-20261121` (KWin 6.8.3-1.fc44.pf1, plasma-workspace 6.8.3,
  Qt 6.11.2), the desktop installed from slice 2's stage, and a scenario in the place of P6's menu.
  It hid the clock's control, so the clock withdrew its request and stayed idle; saved `query`,
  `prepare` and `set` requests in the clock's `layoutRequest` field through the shell's scripting;
  woke the provider with its shortcut; and judged the frames in `layoutResponse` against KWin's own
  state. The clock's calendar is the surface a prepare needs: in KWin's window list an applet popup
  of the shell's process (the PID the bus gives for the shell's connection), not a normal window, on
  the bar's output, opened with the pointer or, with the clock alone in the only bar and its
  workspace dots hidden, with Space once Meta+Alt+P had given the bar focus. A prepare from it took
  the app it was opened from, straight or through the bar's dock surface, and the popup kept focus
  and the preparation held through the request's save and the publication, each a reload of the
  clock's configuration. A set Tiled made the app the master and gave it focus, which closed the
  calendar. From the tiled master, which is no eligible app, a prepare had no target, re-selecting
  Tiled changed nothing and Floating ended the session; the set read again was not applied again;
  with no app a set Tiled was refused `no-target`. A set's transfer, from a session on another
  desktop of the same output and from one on the other output, was decided at once - its start took
  the first admission - and left focus on the prepared app. On the way the old master's restore
  activated the old master, and under KWin's default activation policy (`SwitchToOtherDesktop`) the
  current desktop did not change: a KWin script recording activations and desktop changes, and
  KWin's `currentChanged` signal on the bus, recorded no change of it, each having recorded the
  user's own desktop switch first in the runs between two desktops. After the transfer away from a
  desktop not shown, the old stack window kept the stack cell's size at its old position, as after
  the shortcut's own transfer, which ends the session through the same `untoggle()` (#212). On
  slice 1's provider and tiler, which refuse a set `intent`, the main variant failed each of its
  four sets and each check that needed one to have acted, and passed the rest, the set read again
  among them. Not shown here: a retried start (its checks, `busy` during it, `cancelled`), as every
  set here was decided at once; the real menu's focus order (P6); two controls on one output; `busy`
  between two bars; hardware timing; and XWayland apps.
- In a real session (P6 slice 4, 2026-11-22): the same image and a top bar with the clock pill as
  the only panel, the placement script enabled as the Fusion setup leaves it, and P6's menu in
  place of the scenario. The provider answered the bar's query (mode floating, actions available);
  a click on the control opened the menu, and the menu's first input prepared. With the calendar
  open first, the press on the control hid it, and the prepare was done with no target
  (`no-target`, the menu's "No app window to tile") and the preparation then ended `focus-changed`,
  as section 6 of P6's design expected; Tiled was blocked. One publication took 69 ms from its
  script's start to its answer, over the 50 ms limit, on the first prepare after the calendar
  closed; the others stayed under it. The menu's first frame came 22 ms after the request. Not
  shown: a set from the menu (the session had no app window to tile), and the retried start.
- Decision 1's time limit: the shell serves a script call on its main thread and takes no input
  until the call answers - in the G0 click reproduction a click sent meanwhile arrived when the call
  ended - so a read or a publication should keep the shell at most 50 ms (`shellLimit`), which
  leaves a click that comes at the worst moment well within the tenth of a second in which a
  response still feels immediate. Each script says when it started, and each call that comes back is
  said with two lengths: from the call to its answer, an upper bound of the shell's time on it, and
  from the script's start to the answer. The second leaves out the time the call waited and the
  script engine's setup before the script - together 1 to 7 ms over the 303 calls of the one-output
  diagnostic sessions, but up to 46 ms in the two-output sessions and once 125 ms - and still counts
  any delay before KWin handled the answer: it is the closer of the two, not a bound. A call over
  the limit by the second, or by the first when there is no second, is also said, on a line of its
  own, with the length it was judged by. A start outside the call means the clock moved between
  KWin's reading and the shell's, both of the same system clock, and leaves only the first length. A
  call the shell never answers fails at the bus's own timeout (KWin's `DBusCall`, 25 s), and the
  pipeline goes on.
- What a call costs the shell, and why the limit is watched rather than guaranteed: the scripts' own
  statements are small and bounded - one script, at most 16 widgets read or written, widget data as
  JSON; 0 to 1 ms in a test session - and a read, which writes nothing, took 0 to 3 ms from its
  script's start. A publication also has the shell save its widget configuration to disk. The shell
  reloads each widget written once the script is done, before it answers (plasma-workspace 6.8.3,
  `Widget::~Widget`), and a reload reparses the configuration, syncing it first when it has pending
  changes (libplasma 6.8.3's `Applet::configChanged`, KConfig 6.32's `reparseConfiguration`, through
  `QSaveFile`, whose `commit` syncs to disk in Qt 6.11): one save per publication while the clock's
  schema does not declare the response field. Once it declares it - as P3 must, for
  `Plasmoid.configuration` to carry the frames - the shell's `writeConfig` saves the schema at every
  write (`Applet::writeConfig`, KConfig's `KCoreConfigSkeleton::save`): one save per frame. In P1's
  test sessions - containers whose storage is podman's overlay on ext4 on an NVMe SSD (as read on
  2026-11-22; that it was the same during P1's runs is an inference), with pills not yet wired to
  the provider - publications of 16 frames took a median of 5 to 8 ms from the script's start
  undeclared and 21 to 26 ms declared, of one frame 2 and 3 ms. Undeclared, most runs also had a few
  calls of 52 to 332 ms, with one frame as with sixteen; declared, six runs had none over 50 ms. On
  real hardware (P7, 2026-11-22: a ThinkPad X13 Yoga Gen 4, Core i5-1335U, WD SN740 NVMe under btrfs
  with zstd compression; KWin 6.8.3-1.fc44.pf1, plasma-workspace 6.8.3, Qt 6.11.2), in private
  sessions of the provider and clock as committed at 56f7359, 20 desktop switches a run, an idle
  machine met the reading accepted for decision 1 - every one-frame publication and the median of
  sixteen frames under the limit: the 180 timed publications of 16 frames took a median of 34 ms
  from the script's start (p95 43 ms, the longest 60 ms, 3 over 50 ms), and the 120 timed of one
  frame a median of 5 ms (the longest 16 ms; with the 6 at start-up, all 126 under the limit), about
  2 ms a frame, where a save of the 14 KB configuration file on its own - written, synced and
  renamed - took a median of 0.5 ms. Load takes that margin away: with one busy loop per logical CPU
  every publication of 16 frames was over the limit, at a median of 240 ms, and those of one frame
  took at most 40 ms; the four publications of 16 frames that met a 256 MiB copy synced to the same
  disk took 162 to 187 ms. With a probe in the shell - a QML `Timer`, which follows the animation
  timer - a stall of its main thread covered each of the containers' 20 long undeclared calls from
  its script's start to its answer; declared, with sixteen bars, the probe's ticks were 41 to 55 ms
  apart around about half the publications, from just before the call; and on the device they were
  42 to 67 ms apart around nearly every idle publication of 16 frames, from its script's start to
  its answer. In the declared runs and on the device the gaps mostly ended some 16 ms after the
  answer, so whether the shell was still busy then or the probe ticked late was not isolated. With
  no publication the same desktop switches gave no gap over 40 ms, nor did one frame on the device,
  and KWin's own probe there saw none over 40 ms. What in the shell's handling takes that long was
  not isolated: the test image has no tracer, and none ran in the device's sessions. The provider
  keeps the saves to what the schema asks - a writer that reloaded each widget itself would save
  once per widget, which doubled a publication's median cost - publishes only for a new request, a
  changed state or a frame the shell did not confirm, and says each call over the limit; it cannot
  make the shell's saves shorter, and does not time the retirement's offline frames, whose answer
  reaches nothing.

### What it rides

Every native contract: the transient ownership (the master's floating-A guarantee), the
placement-memory suppression (invariant 7), the explicit restore (NT03.6), the completion
boundary (NT04), the command-intent matrix (NT05), the capture/replay filter (NT06A), the
context-release and transfer rebase (NT06). The tiler is the policy consumer the contract
names — it creates no geometry loops, writes no tree into kwinrc, and defers to native
quick-tile/manual precedence.

### Deliberately deferred

For the transient session ("Tile Workspace"): full-width-master (the re-admission dance); swap
(release → settle → re-admit); multiple masters; simultaneous per-workspace sessions;
divider dragging; session memory across toggle/restart; X11 (the native layer refuses
admission); settings UI; auto-tiling rules; a separate tiler package. The layout menu's
per-desktop layouts ("Independent workspace layouts") keep a layout per desktop across logins and
promote a window to master; X11 windows are not tiled there either, and a toggled master width is
not kept across logins.
