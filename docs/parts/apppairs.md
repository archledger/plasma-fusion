<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Saved app pairs

Status: new in 0.7.0 (ROADMAP item 2's last part, SPLIT.md item 5; owner decision
2026-10-19: saved from the app switcher, the icon "two tiles on a plate", the details below). Board
`design/boards/TabletPairs.dc.html` (34). Keep in Dock came a pull request later (2026-10-19).
Last edited 2026-11-10.

## What it is

Two apps used together, saved as one icon: a tap opens both side by side, each in its half, as
Android's app pairs (Pixel Tablet, Android 15: two apps in split screen, Overview, "Save app pair";
the pair goes on the Home screen and can be added to the taskbar).

- **Saving:** with two apps side by side, the app switcher (the navigation effect) shows them as one
  card. "Save pair" under that card, beside the switcher's Close All (a button of the same kind:
  Close All sits centred under the cards), saves them, the app on the left first, with the split as
  it is (1/3, 1/2 or 2/3, the divider's snaps). The pair goes on the home screen after its apps. The
  same two apps in the same order are saved once (the split is updated); the button then says
  "Saved". An app whose desktop entry is not installed (KWin's desktop file name finds none in the
  applications directories) cannot be part of a pair: the button is not shown. The switcher works
  on the laptop too, where the home screen's layer is not loaded: the pin request waits in the
  containment's configuration and is taken when tablet posture loads the home screen; a request is
  cleared once taken, so a pair removed since is not pinned again.
- **Opening:** a tap on the pair's tile has this screen's dock open both: the first app to the
  left half, then the second to the right one, each the split request's way (activated if it runs,
  else started, then quick-tiled once it is the active window); the app in use stays where it is,
  behind the pair. An app already open on another screen comes to this one first: with a dock on
  every screen each dock lists only its own screen's windows, so the dock looks among every
  screen's windows, activates that one and moves it with KWin's "Window to Next Screen" (a screen
  at a time) instead of starting a second one. Then the split is set as saved. On the laptop the
  same, as the left and right snap halves.
- **Changing:** held, the pair's menu: Open, Swap Sides, Keep in Dock, Remove Pair (and Edit Home
  Screen).
  Swap Sides keeps the split's place: the app now on the left takes the left part's size. Remove
  Pair unpins the pair, from the docks too, and deletes it at once (no undo: the entry is gone
  with it); in edit mode the tile's remove button does the same. Keep in Dock pins the pair in
  this screen's dock, where it is drawn the same way, named the same, and a tap (or a middle click)
  opens it as on the home screen; held there, its menu has Open and Keep in Dock (unchecking it
  unpins). Its name is both apps' names, "Dolphin · Firefox", in the apps' own language.
- **An app gone:** when one of the two apps is uninstalled, its tile shows faded and grey, a second
  line says which ("Firefox is not installed"), and a tap opens the menu (Remove Pair only) instead
  of opening half of the pair.

## How a pair is kept

A pair is an application entry of its own, so the home screen holds it as it holds an app (its
pinned list is KDE's activity-statistics favourites, which take application entries):

    ~/.local/share/applications/org.plasmafusion.pair-ID.desktop

    [Desktop Entry]
    Type=Application
    Name=Dolphin · Firefox
    Comment=App pair: opens both apps side by side
    Icon=view-split-left-right
    Exec="…/plasma-fusion-app-pair" open %k
    NoDisplay=true
    StartupNotify=false
    X-PlasmaFusion-PairLeft=org.kde.dolphin.desktop
    X-PlasmaFusion-PairRight=firefox.desktop
    X-PlasmaFusion-PairShare=0.3333

`NoDisplay` keeps it out of the app lists (Kicker's all-apps model leaves those out; a favourite is
an application entry whatever `NoDisplay` says: plasma-workspace 6.7.5 `AppEntry` validates the
service only). `Exec` opens it from anywhere else that starts applications; it names the helper as
it was called, with its links kept (on NixOS `/run/current-system/sw/libexec/...`, which outlives
the store generation behind it).

The dock's `pairRequest` and `keepRequest` and the home screen's `pinRequest` are one-time requests:
a dock copied for another screen (`ensure-topbars.js`), an exported layout (`export-layout.js`) and
the settings file's layout (`settingsfile.cpp`) leave them out, as they leave out `splitRequest`.
The home screen clears `pinRequest` once it has taken it, through `Qt.callLater` and so once the
request's script has returned: when a desktop script ends Plasma reads the applet's settings back
from disk (plasma-workspace 6.7 `Widget::~Widget` → `reloadConfig` → `Applet::configChanged` →
`KConfigLoader::load`), and a clear made while the script ran is dropped, leaving the request
stored to be taken again at the next shell start — the same reload the dock's kept-pair pin waits
out ([`shell-dock.md`](shell-dock.md)). Each request is kept as it arrives (`queuePinRequest`) and
taken in order: the slot holds the newest only, so two saves in a row would lose the first to a
take that read the slot later.

A pair is the user's data, like a pinned app: `fusion-restore.sh` keeps it (it restores the setup's
configuration). Without Plasma Fusion's home screen nothing shows it, as it is hidden from the app
lists.

## Parts

| Part | Where | What it does |
|---|---|---|
| The helper | `packages/apppairs/plasma-fusion-app-pair` (libexec, `tools/build.d/83-apppairs.sh`) | `save LEFT RIGHT SHARE`: writes the entry (the apps' desktop file ids, the split snapped to 1/3, 1/2 or 2/3; both apps' names from their entries, the user's first), rebuilds KDE's application cache (`kbuildsycoca6`), then asks the home screen to pin it (desktop scripting: the `org.plasmafusion.desktop` containments' `pinRequest`, "nonce:applications:ID"); prints the pair's id. `swap PAIR`, `remove PAIR` (the user's entries only; first out of every dock's pins, desktop scripting), `open PAIR` (the first screen's dock's `pairRequest`). |
| Save pair | `packages/navigation-cpp` (`TaskSwitcher.qml`, `FusionNavigationState::appEntryId()` and `saveAppPair()`) | The button beside Close All while the current card is a pair (`taskList.getTaskAt(currentTaskIndex)`); starts the helper's `save` from the helper directories in the setup's order (`HELPER_DIRS`). Logs "plasmafusion-navigation: Save pair for LEFT \| RIGHT at X,Y" when shown and "save app pair LEFT \| RIGHT, split S". |
| The pair's tile and menu | `org.plasmafusion.desktop` (`HomeLayer.qml`, `HomeActionMenu.qml`, `FusionPairs.js`) | A favourite `applications:org.plasmafusion.pair-ID.desktop` is a pair: its entry and each app's are read with QtCore `Settings` (read only, no declared properties); the apps' names and icons come from the all-apps model, else their desktop files in the data directories (an app the menus hide), else the app is gone. A tap writes this screen's dock's `pairRequest`; Swap Sides and Remove Pair run the helper (Plasma 5 Support's executable engine). `pinRequest` pins a pair's entry only. Keep in Dock writes this screen's dock's `keepRequest`. Logs "home: pair tile: ID at X,Y", "home: pair: …". |
| Kept in the dock | `org.plasmafusion.dock` (`main.qml`: `keepRequest`, `pairFor()`; `TaskItem.qml`) | `keepRequest` "nonce:applications:ID" pins a pair's entry (`setAppPinned`, a pair's only) once the request's script has returned, so that the pin is saved ([`shell-dock.md`](shell-dock.md)). A row whose app id is a pair's entry is drawn with `FusionPairTile` (the entry and the apps' desktop files read with property-less `Settings`; no magnified tile) and named after its apps (the label, not the entry's `Name`). Every way the dock starts a launcher (a tap, a middle click, Shift, Meta+Alt+N, the menu's Open) opens the pair here (`openPair()` → `startPair()`), never the entry's `Exec`; its menu is Open and Keep in Dock only, and no file drop, split drag or desktop drag takes it. With an app gone, a tap opens that menu without Open. An app installed or removed meanwhile is seen at once (libtaskmanager re-sends every launcher's `AppId` on KSycoca's `databaseChanged`). Logs "dock: pair tile: ID at X,Y", "dock: pair menu ID "NAME": ENTRIES". |
| The pair logic | `packages/common/FusionPairs.js` | A shared library (`tools/build-lib/shared-qml.sh` copies a `packages/common/*.js` into the packages that name it, as it copies the QML blocks): pair ids, the entry's and the apps' keys as `Settings` reads them, the label, the dock's `pairRequest` and `keepRequest` scripts, the helper's command. |
| The icon | `packages/common/FusionPairTile.qml` | Two `FusionIconTile`s at 40 % of the size, 5 % apart, on a plate (radius 19/72, white 16 % with a 22 % edge on the dark scheme, ink 10 % with 12 % on the light one); an app gone at 35 % opacity and grey. |
| Opening | `org.plasmafusion.dock` (`main.qml`: `startPair()`, `bringToSide()`, `pairTasks`) | `pairRequest` "nonce:LEFT:RIGHT:SHARE": each app the split request's way (`splitPlan` with a `then`), without moving the app in use, looked up among every screen's windows (`pairTasks`, the dock's filters but the screen's) and moved to this screen when it is on another; 300 ms after the last tile, KWin's "Plasma Fusion: Split One Third / Half / Two Thirds". Logs "dock: pair: …". |
| The split | `plasmafusion-tablet` (`main.qml`: `splitAt()`) | Three KWin actions without a key: the active window's quick-tile split where the left part is that share of the work area (`centreSplit()` is `splitAt(w, 0.5)`). Also in System Settings' shortcuts. |

## Tests

- `packages/apppairs/tests/helper-unit.sh` (CI `build`): the helper against stand-ins for busctl and
  kbuildsycoca6, 39 checks: the entry, the split snapped, both names, the cache rebuilt before the
  pin request, the same pair saved twice, a reversed one, the `Exec` of a helper called through a
  link, swap, open, remove (its script run against a model of desktop scripting: out of every dock
  that keeps it, the other pins kept), and what it refuses.
- `packages/look-and-feel/tests/layout.test.js`: a dock copied for another screen gets no
  `pairRequest` or `keepRequest`.
- `tools/build.d/73-dock.sh` and `76-desktop.sh`: both packages hold `FusionPairs.js` (an import a
  QML engine only fails on at run time).
- `packages/common/tests/pairs.test.js` (node, in `76-desktop.sh`): a
  favourite's pair id, the pair and its apps as QtCore Settings reads their desktop files (localised
  names, commas), the label, the dock's `pairRequest` and `keepRequest` against a model of desktop
  scripting, the helper's command.
- `packages/apppairs/tests/vsession/scenario-apppairs.sh` with `make-seed.sh` (private session on
  the ThinkPad, the navigation effect built against its KWin) and `scenario-apppairs-screens.sh`
  (two screens, a dock on each): see "Verification".
- `packages/apppairs/tests/vsession/scenario-pinreq.sh` (the same seed): a taken `pinRequest`
  leaves nothing behind — not in any home screen's settings once taken, not on disk once the shell
  has quit (the request's script would otherwise drop the home screen's clear) — and two requests
  in one script keep both pairs (the slot holds the newest only).

## Verification

2026-10-19, the ThinkPad (KWin 6.7.5, Qt 6.11.2), private session at 1440 x 900 in tablet posture,
the navigation effect built against the same packages (`make-seed.sh`):

- **ap-4, all 14 checks pass, scenario rc 0** (ap-3 the same without step 0, 13):
  - A pair saved on the laptop (the helper's `save` before tablet posture, the home screen's layer
    not loaded) was pinned once tablet posture loaded it.
  - Dolphin quick-tiled left and KWrite right, "Plasma Fusion: Split One Third" put the split at
    477 of 1440 px.
  - The switcher logged "Save pair for org.kde.dolphin.desktop | org.kde.kwrite.desktop" under the
    pair's card, beside Close All; a tap saved the entry (Dolphin left, KWrite right, 0.3333) and
    the home screen pinned it.
  - With the split moved to half (717 px) and both apps minimized, a tap on the pair's tile opened
    Dolphin on the left and KWrite on the right at a third again (the dock's "dock: pair: …").
  - Swapped (the helper's `swap`) and the split at half again, the tile opened KWrite on the left
    and Dolphin on the right at a third.
  - A pair with an app that is not installed showed its tile (that app faded and grey, "… is not
    installed"), and a tap opened nothing; no QML errors from the switcher, the home screen, its
    pairs or the dock.
- **aps-1** (`scenario-apppairs-screens.sh`, two screens, a dock on each listing only its own
  screen's windows; all 5 checks pass): KWrite open on the second screen and Dolphin not running,
  the first screen's dock's `pairRequest` started Dolphin on the left half of the first screen and
  brought KWrite over from the second screen to its right half.
- **dk-5, Keep in Dock, all 27 checks pass, scenario rc 0** (the scenario above with steps 6 and 7;
  dk-3 the same with step 6 only, 20):
  - the dock's `keepRequest`, written through desktop scripting as the menu writes it, pinned the
    pair ("dock: pin applications:…") and the pin was in the saved configuration three seconds
    later;
  - with the split moved to half and both apps minimized, the dock drew the pair's tile at 992,844
    and a tap on it opened KWrite on the left and Dolphin on the right, at a third;
  - the pair with an app that is not installed, kept too, was drawn (that app grey) and a tap
    opened its menu, not the pair;
  - the dock's menus (its test hook): "KWrite · Dolphin": Open, Keep in Dock; the pair with an app
    gone: Keep in Dock only;
  - with the split at half again, a middle click (the hook's `new`, the same function) opened KWrite
    and Dolphin at a third from this dock: the stored `pairRequest` stayed as it was, so the entry's
    `Exec` did not run;
  - with the entry's `Name` rewritten (as if saved in another language) and the cache rebuilt, the
    dock still named the pair "KWrite · Dolphin";
  - the missing app's entry installed while plasmashell ran (a stand-in): that pair's menu had Open
    again, "Stand-in · Dolphin";
  - the helper's `remove` took the pair out of the dock's saved `launchers`; no QML errors from the
    dock or `FusionPairs.js`.
- **Red for Keep in Dock:** on main (1d736c0, dk-r1) nothing was pinned, no tile, nothing opened.
  dk-2, with the pin made while the request's script still ran, pinned and drew the pair but
  never saved it: the stored `launchers` stayed as before, also after plasmashell quit. Logging in
  the dock (dg-3) showed the new list assigned to `Plasmoid.configuration.launchers`; the scripting
  wrapper's reload at the script's end (`KConfigLoader::load`) dropped it before Plasma saved. On
  the first version of this change (72cae63, dk-r2, with dk-4's scenario) every check added after
  it failed: no pair menu (the generic one, in steps 6 and 7), a middle click ran the entry's
  `Exec` (a new `pairRequest` was stored), and the pin stayed after Remove Pair. (dk-4, on the
  fixed code, failed only on its own step 7 setup, both apps still minimized; fixed for dk-5.)
- **Red, on the first pull request's first version (eab4d41):** the pair saved on the laptop was
  never pinned (ap-r2); with two screens Dolphin and KWrite stayed on the second screen, untiled
  (aps-r1).
- **ap-1** (an earlier version) found two faults, both fixed before ap-2 and ap-3:
  - the pinned apps model gives a favourite's storage id without "applications:", so a pair showed
    as a plain tile named after its entry;
  - "Save pair" under the card sat on the switcher's Close All, so it moved beside it.

- **The taken pin request is cleared for good, and every request is taken** (`scenario-pinreq.sh`,
  5 checks; pr-g5 on this tree 5/5): the helper's `save` pinned the pair ("home: pair: pin …"), the
  taken request left nothing behind in any home screen's settings, two requests in one script kept
  both pairs, there were no QML errors from the home screen or its pairs, and nothing of the
  request was stored once the shell had quit. Red runs: pr-r3 on main 02bae22 without the deferral
  (the request still in the settings, still stored after the shell quit) and pr-r5 on the deferral
  alone (the first of two requests in one script lost its pair).

Not verified: Remove Pair, Swap Sides and Keep in Dock from the menu by touch (the test sessions'
menus take no synthetic input; the helper's `swap` and `remove` and the request Keep in Dock writes
are tested); a real middle click, Shift or Meta+Alt+N on a kept pair (they reach the same functions
as the hook's `new` and a tap); a real second
monitor (two virtual outputs are tested); Plasma 6.8 (the dock and the home screen use nothing that
changed; the navigation effect is built per KWin version).

## Named Workspace Sets (3+ apps)

Named Workspace Sets generalize 2-app split pairs to multi-app layouts of **1 to 12 applications**
across virtual desktops (`1..25`) and monitors without changing existing App Pairs. Existing
`~/.local/share/applications/org.plasmafusion.pair-*.desktop` entries, home-screen pair tiles, and
dock-pinned pairs stay completely untouched and continue to run through `plasma-fusion-app-pair`.

### Storage, CLI, and optional desktop entries

- **Helper (`packages/workspacesets/plasma-fusion-workspace-set`, `tools/build.d/83-workspacesets.sh`):**
  stdlib-only Python helper installed into `<LIBEXECDIR>/plasma-fusion/plasma-fusion-workspace-set`
  and dispatched through `plasma-fusion workspace-sets` (resolving staged `~/.local/libexec` first,
  then package/system `HELPER_DIRS`).
- **Store:** `${XDG_CONFIG_HOME:-~/.config}/plasmafusion-workspacesets.json` (version `1`, atomic
  mode-`0600` temp-file rename, `O_NOFOLLOW` symlink/FIFO refusal, `1 MiB` read cap, up to `32` sets
  of `1..12` apps each). Every `id` slug matches `^[a-z0-9][a-z0-9._-]{0,63}$`, every `desktopId`
  matches `^[A-Za-z0-9._-]+\.desktop$` (rejecting path separators, leading dots, and `..`), and
  display/screen strings strip control and BiDi characters.
- **CLI subcommands:**
  - `plasma-fusion workspace-sets list [--json]` — list saved sets.
  - `plasma-fusion workspace-sets show <id> [--json]` — inspect a set's app slots, virtual desktops,
    and screens.
  - `plasma-fusion workspace-sets save <name> [--id <slug>] [--app <spec>]... [--desktop-entry]` —
    save either from repeatable `--app <desktopId>@<slot|x,y,w,h>[:<desktop>[:<screen>]]` specs
    (14 named slot presets: `left`, `right`, `top`, `bottom`, `top-left`, `top-right`, `bottom-left`,
    `bottom-right`, `left-third`, `center-third`, `right-third`, `left-two-thirds`,
    `right-two-thirds`, `full`, or explicit fractional coordinates `x,y,w,h`) or by capturing live
    eligible KWin windows when `--app` is omitted. With `--desktop-entry`, writes an opt-in
    `${XDG_DATA_HOME:-~/.local/share}/applications/org.plasmafusion.workspaceset-<id>.desktop` entry
    (`NoDisplay=false`, never colliding with `org.plasmafusion.pair-*`). Saving the same name
    updates its inferred ID. If another name already uses that ID, choose a new `--id` or pass
    the existing ID explicitly to replace that set.
  - `plasma-fusion workspace-sets open <id> [--reuse | --new] [--json]`: arm the KWin placement plan
    (`--reuse` default repositions matching running windows 1-to-1 and only launches unmatched apps;
    `--new` requests fresh instances for all slots). Before each launch the helper looks up the
    desktop ID in the XDG application directories and Flatpak exports. If the ID is absent,
    a bounded scan checks for a matching filename in a subdirectory. A match or an
    exhausted search budget leaves name resolution to `kstart --application`. A confirmed
    miss skips its timeout. Only a resolved desktop ID allows the local `Exec=` fallback.
    The fallback looks the ID up again, so an entry that moved while `kstart` ran still opens.
    An ID longer than the filesystem allows counts as missing on every Python version, and
    the vendor-folder lookup skips prefixes beyond the 255-byte name limit.
    `--json` writes one result to stdout after launch attempts. `reused` counts matched
    windows, `requested` counts successful launch requests, and `failed` lists the desktop
    IDs of failed requests in order, including repeated IDs. A request can succeed before
    a window appears. `acknowledged` says whether KWin answered this plan. `missingScreen`
    says whether a named display was unavailable at that point, or is `null` without a
    screen report. Neither field confirms the final window geometry. Diagnostics stay on
    stderr. Launch failures still return 1; placement warnings alone return 0. An error
    before opening, such as an unknown set ID, has no result object. A set whose encoded
    plan exceeds 255 KiB is refused the same way, even when KWin is not running: `open`
    returns 1 with a diagnostic, launches nothing and prints no result.
  - `plasma-fusion workspace-sets review <id> [--json]`: report how each slot of a saved set
    stands now in the current activity, without launching, moving or queueing anything. A slot
    is `placed` (a matching window, not minimized, is on its display and desktop at its
    position, within 4 px), `elsewhere`, `waiting` (an Open of the same set, or a launch a retry
    approved in this activity, still waits for that app), `missing`, or `unavailable` when its
    display or desktop is gone; no desktop is created for it. A window places one slot at most,
    and a slot that names a display takes only a window there; as many slots as possible are
    placed. A window matches the slots its identities name most closely across the set, so an
    exact desktop ID wins over a StartupWMClass another app of the set shares. Each slot also
    says whether windows placed there would be tiled now: its desktop's saved layout counts
    only when this KWin can tile it (Master/Stack and Dwindle need Plasma Fusion's KWin,
    Columns its per-workspace layouts as well), and a tiling session or layout counts on its
    own display in the current activity; a slot without a display counts every display.
    Matching windows are described only by display, desktop, position and size in percent of
    that display's work area, and a state: `movable`, `tiled`, `fullscreen`, `multi-desktop`,
    `keep-above` (always on top), `held` (KWin will not move or resize it, or, for a slot on
    another display, does not say it may leave its own), `minimized`, `indistinguishable`
    (another window of the slot, placed or not, has the same display, desktop and position) or
    `ambiguous` (it matches another app's slots as closely). No title, window ID or activity
    leaves KWin, and a slot lists at most 8 windows with a count of the rest.
    Movable and tiled windows in an `elsewhere` slot get an opaque 16-hex-digit handle, one per
    window per review, that KWin resolves for 2 minutes. The text review prints the matching
    `--token` beside the expiry. Keep it and the handles private. `--json` prints `available: true`
    with `set`, `token`, `expiresAtMs` and `slots`, and returns 0. When KWin cannot answer, it
    prints `available: false` with a `reason` (`timeout`, `kwin`, `transport` or `reply`) and
    returns 1. A placement script from before reviews has no review action, so the request
    times out and nothing moves. An unknown set ID returns 1 with no result.
  - `plasma-fusion workspace-sets retry <id> --token <token> [--move <slot>=<handle> ...]
    [--confirm-moves] [--launch <slot> ...] [--json]`: carry out only the choices made from a
    review of the set: move a window the review offered (by its handle) into a slot, or start
    the saved app of a slot the review showed `missing`. Slots are numbered from 1, as the review
    lists them; `--json` counts them from 0 in `index`. Each slot and handle may be chosen once,
    at least one choice is needed, and moves need `--confirm-moves`, because KWin cannot tell
    which window a meeting is sharing. Usage errors return 2 without asking KWin and repeat no
    handle or window ID given, and an unknown set ID returns 1. KWin checks each choice against
    the windows as they are just before acting on it and declines it with a reason: the review
    is gone or has passed its 2
    minutes, checked again at each choice (`expired`), it was made in another activity than the
    current one (`activity-changed`), the set was saved again since (`set-changed`), the review
    did not offer that handle for that slot or did not show the slot missing (`not-offered`),
    the window has closed (`window-gone`) or is no longer where and how the review described it,
    or on other activities (`window-changed`), the slot is now `placed`, `waiting` or
    `unavailable`, the window or the slot tiles (`tiling`; Retry never detaches a window or
    changes a layout), or the window is `minimized`, `fullscreen`, `multi-desktop`,
    `keep-above`, `held` (including a move to another display KWin does not say it may make,
    refused before anything changes), `indistinguishable` or `ambiguous`. A move goes only to
    the saved display and desktop as they are (a slot without a display stays on the window's
    display): no other display stands in, and no desktop is created. It reports `moved` once
    the window is seen in its slot (within 4 px), otherwise `move requested, not yet seen in its
    slot`. A launch is approved only while the slot is still missing (`not-missing` once a
    window of its app appears, minimized or not) and no Open or earlier retry waits for it;
    KWin then keeps the slot `waiting` in that activity for 60 s or until a new window of the
    app appears, so a repeated retry does not start it twice. One new window ends one such wait
    only, and a window already in another slot of the set ends none, so two slots of one app
    each wait for a window of their own. KWin records at most 24 approved starts per minute
    across all sets and activities. It declines excess starts with `launch-limit` to preserve
    earlier records. Closing an observed window does not restart its wait. The helper asks
    for the moves and first start together, then asks for each further start when its turn
    comes. If the saved slots change or the set is removed between starts, it declines the
    remaining starts with `set-changed`. It checks the approval deadline before starting each
    app and again before running a desktop entry as a fallback. The helper locks only that
    set and slot from the approval request through the start attempt. If another window
    appears and closes in between, a concurrent retry still gets `waiting` for that slot.
    Other slots and moves remain available.
    Nothing is armed to move that window when it arrives;
    review the set again and move it. The helper starts the saved desktop ID
    of an approved slot itself and never a command it is given. `--json` prints
    `available: true` with `set` and `results`, one `{index, app, action, outcome, reason}` per
    choice, moves first, where `outcome` is `moved`, `requested`, `declined` or `failed` (an
    app the helper could not start) and `reason` is set only for `declined`. If a later
    start gets no answer, it is reported as `failed` and earlier results stand. It returns 0
    only when every choice was moved or requested, else 1. If the first request fails, it prints
    `available: false` with a `reason` as `review` does and returns 1. For `timeout` and
    `reply` it asks to review the set again, since moves made before the request expired may
    stand; for `transport` and `kwin` it says, as `review` does, that there is no private runtime
    directory for KWin's reply or that KWin could not be reached. A placement script from
    before retries has no retry action, so the request times out and nothing moves.
  - `plasma-fusion workspace-sets remove <id>` — remove the set from the JSON store and delete any
    generated `org.plasmafusion.workspaceset-<id>.desktop` entry.

  Both `save` and `remove` keep a temporary hard link to an existing launcher until the store
  write succeeds. If the write fails, the helper restores the old launcher and permissions or
  removes a newly created launcher. It reports any rollback failure. If an interruption leaves
  the store write uncertain, the helper keeps the original launcher and prints its backup path.
  Check the saved set before restoring that file: the new store may already be in place.
  After a successful launcher change it releases the store lock before refreshing KSycoca.

### KWin coordination and non-Qt Wayland app behavior

- **KWin script (`packages/kwin/scripts/plasmafusion-placement`):** `WorkspaceSets.js` (pure JS,
  Node-tested) and `main.qml` register two sequence-less KWin actions (`Plasma Fusion: Apply
  Workspace Set` and `Plasma Fusion: Capture Workspace Set`) and exchange plans and captures through
  separate `${XDG_CONFIG_HOME:-~/.config}/plasmafusion-workspacesets-apply.ini` and
  `plasmafusion-workspacesets-capture.ini` files via `QtCore.Settings`.
  KWin writes its reply into the same apply file, and the helper reads the whole file back up
  to 256 KiB. The helper reserves 1 KiB of it for the INI fields and KWin's reply, and rejects
  encoded plans over 255 KiB before writing the file or requesting placement, so no window
  moves. Its plans set `reportMissingScreen: true`; KWin adds `MissingScreen` to the reply
  only for such plans, so a reply to an older helper keeps its size.
- **Reviews** go through a third sequence-less action, `Plasma Fusion: Review Workspace Set`,
  never through Apply: a placement script from before reviews would place every window a
  request sent to Apply names. The helper writes the request to
  `$XDG_RUNTIME_DIR/plasmafusion-workspacesets-review.ini` and refuses a runtime directory that
  is unset, relative, owned by someone else or open to group or others. The request is made
  under the review lock and expires 1 s after it is written; the helper waits that long and
  0.25 s more for KWin's answer in the same file, then deletes the file. KWin answers only an
  unexpired request whose payload repeats its nonce, checks the expiry again just before it
  writes, so no answer lands after the helper stopped waiting, and answers a request once:
  invoking the action again for it adds no review. It reads windows, displays, desktops,
  desktop layouts, the tiler's state and pending Opens, and changes none of them. The
  handles and the windows they stand for stay in KWin's memory: the newest 4 reviews, for
  2 minutes each. The helper checks every field of the reply before printing it.
- **Retries** go through a fourth sequence-less action, `Plasma Fusion: Retry Workspace Set`,
  and their own file and lock, `$XDG_RUNTIME_DIR/plasmafusion-workspacesets-retry.ini`, with the
  same runtime-directory checks, nonce, 1 s expiry and 0.25 s wait as reviews. A script with
  reviews but without retries never sees a retry. The request is the review request plus the
  review's token, the chosen moves (slot index and handle) and launches (slot index). KWin
  remembers the request before acting on it, so invoking the action again for it changes
  nothing more; it reads the live state afresh before each choice and checks the request and
  the review are still unexpired and the activity is the review's, and once the request has
  expired KWin neither answers nor holds a launch. Reviews and launch holds keep the activity
  they were made in, and a review the activities of each window it offered, in KWin's memory
  only. Before it changes anything for a move to another display, KWin reads the window's
  `moveableAcrossScreens` and declines unless it is true. A moved
  window gets Open's guards against placement memory, automatic tiling and one late resize,
  but none of Open's tiling changes (detaching, switching the desktop to Floating, marking it
  floating) or desktop creation. KWin keeps the newest 4 answered requests and at most 24
  launch holds, which never queue a plan. The helper checks that the reply answers each choice
  in order with a known outcome and reason, and launches only what that reply approved.
- On apply, `plasmafusion-placement` ensures target virtual desktops (`1..25`), resolves target
  outputs by monitor name (falling back to the active screen when a saved monitor is unavailable),
  repositions matching running windows in `--reuse` mode, and queues unmatched rules within each
  plan's TTL (`20 s`) so overlapping opens do not discard earlier pending plans. Matched windows
  receive `wsPlaced` / `settleSkip` / `quietUntil` guards (keeping workspace-set slots out of normal
  per-app placement memory until manually moved or resized), automatic-tiling exclusion on the target
  desktop, and a one-shot late Wayland configure guard.
- **Scope limit for non-Qt Wayland apps:** KWin positions windows (such as Firefox, Chromium,
  Electron, or Flatpak applications) onto their saved virtual desktops, monitors, and fractional
  slot rectangles via KWin window placement rules as they map. Wayland does not provide universal
  cross-toolkit internal session restore (open browser tabs, editor cursor state, or per-document
  history); each application restores its own internal session only if that application itself is
  configured to do so.

### Launcher 2.0 and v2 profile portability

- **Launcher 2.0 (`org.plasmafusion.launcher`):** `commands.js` adds `workspace-set:<slug>` Quick
  Key targets and matches saved workspace sets in `All` and `Actions` search scopes, launching
  `plasma-fusion-workspace-set open <id> --json` through the canonical `HELPER_DIRS` lookup and existing
  `runExec` (zero new QML `executable` DataSource files; [`shell-launcher.md`](shell-launcher.md)).
- **Profile export/import (`profile-io.py`, `settingsfile.cpp`):** Schema v2 gains an optional
  `"workspaceSets"` section (`id`, `name`, `desktopEntry`, `apps[]`) with full validation, export,
  and import parity between CLI `plasma-fusion export`/`import` and System Settings
  ([`kcm-cpp.md`](kcm-cpp.md)). Internal `Apply Workspace Set` / `Capture Workspace Set` IPC actions
  are excluded from exported/managed shortcut lists, as are `Review Workspace Set` and
  `Retry Workspace Set`.

### Workspace Sets tests

- `packages/workspacesets/tests/workspace_sets_test.py` (build `83-workspacesets.sh` & CI `build`):
  Tests cover slug/name/`desktopId` validation, inferred ID collisions, explicit updates,
  launcher rollback on failed store replacement, interruptions before and after replacement,
  cache refresh after unlocking,
  all 14 slot presets + explicit fractions,
  QSettings INI roundtrip, `save`/`list`/`show`/`remove` + optional `.desktop` entry while leaving
  `org.plasmafusion.pair-*` untouched, symlink/size/count limits, KWin capture IPC, `--reuse` vs
  `--new` launch + shell-free `.desktop` `Exec=` fallback (including an entry moved during
  `kstart`), mixed launch outcomes, twelve over-long IDs, missing displays, stale and legacy
  replies, reviews (the review action alone, no apply file, launch or leftover request, a
  private runtime directory, a KWin without reviews, replies outside the format, a request
  that expires with the wait from when it is written, late replies and replies to another
  request), retries (slot numbers, handles, duplicates and `--confirm-moves` checked before
  KWin is asked, only approved launches started, a failed launch, a KWin without retries,
  replies outside the format, late and foreign replies, a private runtime directory and an
  unknown set), and `--help` / unknown-flag guards.
- `packages/kwin/tests/workspace-sets.test.js` (build `80-kwin.sh` & CI `build`): pure JS tests for
  plan parsing/expiry, multi-identity 1-to-1 window matching, clamped slot geometry, eligible
  window capture, and reviews (slot statuses, window states, bounded lists, unique handles,
  the set signature, the bounded review store, windows kept on top, which saved layouts tile
  on which engine, one window per slot with display constraints, exact IDs over shared
  StartupWMClass aliases, and answering a request once), and retries (request parsing, the
  live review of the same set, each reason a move or launch is declined, a slot without a
  display, and bounded launch holds that end when a new window of the app appears), and the
  activity a review and a hold belong to, one arrival per held slot, minimized windows, windows
  that may or may not leave their display, and the review's expiry at each choice.
- `packages/kwin/tests/offscreen/tiling_lifecycle_test.py` scenarios `workspace-set-review`,
  `workspace-set-review-transient` and `workspace-set-review-full`
  (`workspace-sets-review-harness.qml`): the real helper and the real script on a stock KWin,
  on one with the transient tiling facade alone and on a simulated Full one, with displays at
  scales 1 and 1.5. They check statuses, states and handles, a slot on any display beside one
  on DP-1, saved Dwindle and Columns layouts per engine, a tiling session's display and
  activity, that windows, desktops, tiling, pending Opens and files stay as they were, that no
  title or window ID leaves KWin, and that a script without the review action leaves the
  review unavailable. On the stock lane they also run the action three times for one request,
  too late, after the helper gave up, while the request expires, and on a request file with
  the size and modification time of KWin's last answer (Qt 6.12's `QtCore.Settings` keeps its
  earlier reading of such a file). None of these adds a second review for a request or writes
  an answer the helper is no longer waiting for.
- The same driver's scenarios `workspace-set-retry`, `workspace-set-retry-transient` and
  `workspace-set-retry-full` run real retries on the same three lanes. A window moved,
  made full screen, minimized, kept above, held, put on every desktop or on another activity
  too, tiled, or no longer known (or not) to be allowed to leave its display since the
  review, maximized or not, a tiled window, a handle for another slot, a display that left,
  a slot that tiles, a set saved again, an unknown review, a switch to another activity, a
  pending Open and a request KWin reaches too late each move and start nothing. A launch is
  approved once, then held in its own activity only, and its late window stays where it
  opened and is offered for a move instead. Two slots of one app both launched wait each for
  a window of their own, and no third launch is approved. Two editors move into their own
  slots with nothing else changed, a window that may not leave its display still moves on it
  (stock lane), a minimized window in its slot is listed without a handle and places nothing,
  the same request again moves nothing more, a closed window's handle passes to no other
  window, and a script without the retry action leaves the retry unavailable. Every retry
  leaves the other windows, tiling, files and runtime directory as they were, and no title,
  window ID or activity leaves KWin.
- `packages/plasmoids/org.plasmafusion.launcher/tests/commands.test.js` (build `72-launcher.sh`):
  `workspace-set:<slug>` Quick Keys, search-scope matching, and CWE-78-safe `HELPER_DIRS` dispatch.
- `tools/device/tests/profile_io_test.py` and `packages/kcm-cpp/tests/run-settings-file.sh`: v2
  `"workspaceSets"` roundtrip, validation, and IPC shortcut exclusion.
- `tools/tests/cli-help-test.sh`: offline `plasma-fusion workspace-sets` help, unknown-flag exit 2,
  and staged-tree vs packaged-libexec helper resolution.
