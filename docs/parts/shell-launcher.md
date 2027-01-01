# Part: centred launcher (`org.plasmafusion.launcher`)

The start menu of the Launcher / LauncherLight boards: a 680 x 700 card centred on the screen
above the dock, with a search field, category chips, pinned apps, recently used files and a
user/session footer. A "Recent" chip lists the recently and often used apps, a "Places" chip the
file manager's places, the removable drives and the recent folders. Plasma 6 applet (QML only), GPL-2.0-or-later.

## Files

| Path | What |
|---|---|
| `packages/plasmoids/org.plasmafusion.launcher/metadata.json` | Plasma/Applet metadata, `X-Plasma-Provides: org.kde.plasma.launchermenu` (Meta key) |
| `.../contents/config/main.xml`, `config.qml`, `ui/ConfigGeneral.qml` | settings (see below) and their page |
| `.../contents/ui/main.qml` | applet: Kicker models, default pins, open/close, placement, `expanded` mirroring |
| `.../contents/ui/LauncherButton.qml` | panel button: Fusion logo as 48 px dock tile, 32 x 26 top-bar pill, plain logo, or hidden |
| `.../contents/ui/LauncherWindow.qml` | the card window (`PlasmaCore.Dialog`, applet-popup role, explicit position, style frame with the `launcher` prefix) |
| `.../contents/ui/BackdropWindow.qml` | dim layer behind the card |
| `.../contents/ui/LauncherCard.qml` | card content in board coordinates; views home / history (recent apps) / category / all apps / recent / search; keyboard map |
| `.../contents/ui/UsageModels.qml` | the "Recent" chip's lists (Kicker's `RecentUsageModel` with `OnlyApps`, by last use and by use) and the "Places" chip's (`ComputerModel` without its apps and its "Show KRunner" row, `RecentUsageModel` with `OnlyFolders`) |
| `.../contents/ui/SearchBox.qml`, `Chip.qml`, `PillButton.qml`, `SectionHeader.qml`, `RoundButton.qml`, `FocusRing.qml`, `ThinScrollBar.qml` | controls of the board |
| `.../contents/ui/NavGrid.qml`, `AppGrid.qml`, `AppTile.qml`, `DocGrid.qml`, `DocItem.qml`, `ResultsList.qml` | grids and lists |
| `.../contents/ui/Footer.qml` | avatar or letter, real full name, "Local account" (account menu), Lock / Sleep (Hibernate menu) / Restart / Shut Down |
| `.../contents/ui/ActionMenu.qml` | right-click / Menu-key menu: Pin/Unpin, Keep in Dock (when the Fusion dock is in the panel), Copy Path for local files/folders, hybrid-GPU Launch on Dedicated GPU fallback, plus the model's own actions |
| `.../contents/ui/FusionColors.qml` | dark and light tints of the boards |
| `.../contents/ui/FusionText.qml` | text in CSS px and CSS weight (see "Manrope weights") |
| `.../contents/ui/Glyph.qml`, `FusionLogo.qml`, `code/launcher.js` | the boards' stroke glyphs and logo, category/file-type/design-name tables, and local KRunner groups |
| `.../contents/ui/BuiltinActionText.qml`, `code/commands.js`, `code/context-actions.js` | localized built-in Quick Action titles/descriptions (`i18nc`), search scopes (`All`, `Apps`, `Files`, `Actions`, `Windows`), 14 built-in offline OS Quick Actions, bounded Quick Keys (`quickKeys`), safe `file://` decoding, and multi-GPU action deduplication/launch lookup |
| `.../contents/ui/WorkspaceReview.qml` | Review and Retry of a saved workspace set: its own window (see "Review and Retry" below); the review and retry rules are pure functions in `code/commands.js` |
| `packages/gpu-launch/plasma-fusion-gpu-launch`, `tools/build.d/66-gpu-launch.sh` | resolves validated `.desktop` entries and launches `Exec=` directly under `switcherooctl launch` or NVIDIA/Mesa GPU offload vars via `kstart --` (preserving GPU selection for `DBusActivatable=true` apps) |
| `.../contents/icons/fusion-logo.svg` | the three-circle logo (24 x 24), usable by other parts |
| `tools/build.d/72-launcher.sh` | copies the package to `$STAGE/.local/share/plasma/plasmoids/org.plasmafusion.launcher` |

## Install and use

- Build: `bash tools/build.sh launcher` (or all parts). Per-user install from the repo:
  `kpackagetool6 -t Plasma/Applet -i packages/plasmoids/org.plasmafusion.launcher`
  (`-u` to upgrade), then restart plasmashell (`systemctl --user restart plasma-plasmashell`).
- The applet must sit in a **panel** so that Meta (plasmashell's "Activate Application Launcher",
  D-Bus `org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.activateLauncherMenu`) finds it;
  the first launcher-providing applet in a panel of the active screen is used. Where it sits does
  not change where the card opens.
- Card placement: 680 px wide, centred on the applet's screen; bottom edge at
  `min(screen bottom - bottomOffset, bottom of the available area - 4)`, height 700 (smaller
  screens: down to 420, pinned rows and "Recommended" shrink first). With the Plasma Fusion dock
  this gives the board's 92..792 at 1440 x 900 (verified).
- The dim layer and tablet sheet fill the area panels leave free. KWin can place normal dialogs
  below the top panel, so requesting the entire output height put the bottom edge off screen.
  Both bind their size limits to `freeScreenArea()` as the output or panels change. If a late
  Wayland configure restores the old size, `WorkAreaWindow.qml` brings the window back within
  those limits after Plasma finishes resizing its main item. The sheet uses the applet's
  screen; the dim layer follows the card's selected output. On a different screen the launcher
  matches the output geometry to Plasma's screen ID and uses that screen's own work area. The
  card stays centred between side panels and follows changes to the available area while open.
  On the applet's screen the open card follows panel and screen changes, including after
  the selected output disconnects.
  If Plasma has no matching screen yet, the dim layer reserves only the primary top bar's height.
  The search pill starts 24 px below the sheet's top edge. The grid and search results count
  the bottom panel inset toward the dock's 128 px reserve. Rotation refilters each retained
  page even when the new grid capacity leaves the number of pages unchanged.

### Settings (`[General]` of the applet, e.g. via layout script `writeConfig`)

| Key | Default | Meaning |
|---|---|---|
| `buttonStyle` | `auto` | `auto`: tile when the panel is at least 36 px thick, else pill; `icon`; `hidden` (zero size, used next to the Fusion dock which draws Start itself) |
| `favorites` | design list | default pins, used once (first run). Entries are desktop ids or `preferred://browser`; `a|b|c` = first installed alternative. They are inserted/moved to the front one by one (`addFavorite(id, index)` / `moveRow`), not with `portOldFavorites()`, which Fedora's `kicker-extra-favoritesrc` (`IgnoreDefaults=true`) would replace with its own list |
| `favoritesPortedToKAstats` | false | set after the default pins were written |
| `favoritesClientId` | `org.plasmafusion.launcher.favorites` | KActivities client id (pin order); pins themselves are shared with every launcher, Kickoff included |
| `designLabels` | true | short design names (Files, Browser, Terminal...) on the pinned tiles of the default apps; the real name is the tooltip |
| `dimBackground` | true | dim layer rgba(6,8,18,0.4) dark / rgba(221,230,244,0.35) light |
| `bottomOffset` | 108 | 16 px dock gap + 74 px dock + 18 px |
| `showRecommended` | true | recent files section (also the Plasma Fusion settings page's Launcher group) |
| `showRecentApps` | true | the "Recent" chip (recently and often used apps); off: no such chip (settings page and the launcher's own settings) |
| `showPlaces` | true | the "Places" chip (places, drives and recent folders); off: no such chip |
| `openRequest` | "" | written by other parts through desktop scripting: `<mode>:<nonce>[:<argument>]`, modes `home`, `search` (argument = query), `apps`, `recent` (recent files), `history` (the "Recent" chip: recently and often used apps), `places` (the "Places" chip), `category` (argument = key such as `graphics`); `configure` opens the settings dialog |
| `hiddenApplications` | [] | Kicker's "Hide Application" list (menu ids such as `org.kde.kcalc.desktop`); the settings page lists these apps under "Hidden apps" with a Show button each and Show All |
| `glass` | `full` | written by the settings module and the power service (`full`, `reduced`, `solid`); `solid` draws only the tint behind the tablet sheet (no wallpaper picture) |
| `searchFiles` | true | include local file/folder KRunner providers (`baloosearch`, `krunner_recentdocuments`, `krunner_placesrunner`, `locations`) in `All` search |
| `searchTools` | true | include local utility KRunner providers (calculator, unit converter, date/time, shell, kill, characters, Kate sessions, Konsole profiles) in search |
| `searchWindows` | true | include open windows (`windows`) in `All` search |
| `searchBrowserTabs` | false | opt-in open browser tab search (`browsertabs`, via `plasma-browser-integration`); stays off by default to preserve zero-daemon/zero-network defaults |
| `quickKeys` | "" | JSON array (up to 64 entries) of `{ key, target, label }` Quick Key aliases pinning exact matches (`action:<id>`, `app:<desktop-id>`, `workspace-set:<slug>`, `query:<text>`) to the top of search results |

### API for other parts

- `expanded` of the applet item mirrors the open state. Setting it opens or closes the card
  (this is what the Fusion dock's Start button does). The one automatic `expanded = true` that
  Plasma emits when it first shows an inline applet is ignored.
- Functions on the applet item: `open(mode, argument)` (modes as above; `open("search", "text")`
  pre-fills the search), `close()`, `toggle()`. The dock's Search button can use
  `launcherApplet.open("search")` when it finds the applet, or the D-Bus call above.
- The desktop card (`LauncherWindow.qml`, `LauncherCard.qml`) keeps `PlasmaCore.Dialog.StandardBackground`,
  `hideOnWindowDeactivate: true`, and synchronous `close()` (`launcherWindow.visible = false`).
  Window opacity stays at 1 because Wayland ignores requests to fade the window. Opening animates
  the unclipped `LauncherCard` (`+8 px` `Translate` + `opacity`) over `Motion.toggle` (`150 ms`)
  with `emphasizedCurve`, settling within the
  `300 ms` `launcher_settled_ms` budget (`0 ms` snap when `Motion.reduced`). View switches (`chip`, `All apps`,
  `More`, search) slide `8 px` via `Motion.toggle` and `standardCurve`; `AppTile`, `Chip`, `PillButton`,
  and `RoundButton` compress on press (`0.95` on tiles/chips) via `tactileCurve`. Light mode
  (`FusionColors.qml`) enforces `>= 4.5:1` contrast (`#454d63` muted/placeholder text and contrast-clamped
  custom accent stops) with luminous vertical gradients and top specular rims across chips, buttons, and
  tile hover plates, plus dual-layer ambient + contact `FusionShadow` under app tiles.
- The search field is focused whenever the card opens, so "Start" and "Search" both land in search.
- `AppTile` creates the date labels and midnight timer only for calendar artwork. The overlay
  follows the app even while the card is hidden, so opening the card never has to load it.
  `views_test.py` switches a hidden tile between ordinary and calendar apps and checks the labels.
- Closing cancels pending presentation requests, not the prewarmed card or sheet. A newer open
  request or posture change invalidates old output replies; completing an old load cannot reopen
  the launcher after cancellation or replace the newer request's view.

## Behaviour

- Models: `Kicker.RootModel` (flat, all apps + categories), its `KAStatsFavoritesModel`,
  `Kicker.RunnerModel` (merged KRunner results), `Kicker.RecentUsageModel` (documents, recent
  first) - the models Kickoff uses - and two more `RecentUsageModel`s with `OnlyApps`, `Recent`
  and `Popular` ordering (`UsageModels.qml`, the lists of Kicker's "Recent Applications" and
  "Often Used"), Kicker's `ComputerModel` (Kickoff's Places > Computer) and a `RecentUsageModel`
  with `OnlyFolders`.
- Chips: "All", "Recent" (unless `showRecentApps` is off), "Places" (unless `showPlaces` is off;
  `Launcher.shownFixedChips()`), then every non-empty XDG menu category, identified by its directory icon
  (locale independent), duplicates and "Lost & Found" dropped, ordered Development, Graphics,
  Internet, Multimedia, Office, System, then Games, Education, Science, Utilities, Settings, Help.
  Chips that do not fit go into a round "..." chip with a menu. The chips are rebuilt when the menu
  changes (an app hidden, installed or removed); the card keeps the chosen chip by its key
  (`LauncherCard.chipKey`), so a category stays chosen when one before it comes or goes, and when
  the chosen category itself is gone (its last app hidden) the card goes back to "All". The same
  happens when the Recent or Places chip is turned off while it is shown, and an `openRequest` for
  a chip that is off (`history`, `places`) opens the home view.
- Recent (the `history` view, a chip like the categories: Kickoff has History and Frequently Used,
  Kicker "Recent Applications" and "Often Used"; the boards have no such view, so it reuses the
  board's section header and app tiles): "Recently used", one row of the apps started last (as
  many as there are columns), and "Often used", the most used apps by the activity manager's score,
  below it (scrolls; 15 apps each, the current activity). "Apps you open will show up here" while
  the history is empty, also when System Settings > Activities > Privacy does not keep it. The item
  menu has Kicker's "Forget Application" and "Forget All Applications". With six board chips the
  extra chips move the last categories (Office and System on the board) into the "..." menu.
- Places (the `places` view; Kickoff's Places tab, Computer and History, in the board's recent-file
  rows): "Places", the file manager's places in its order (Home, Desktop, Documents, Downloads,
  Music, Pictures, Videos, Trash, Network, the root folder, "Modified Today" and the other recent
  searches, places the user added) then the removable drives; fixed internal disks are left out,
  as in Kickoff. Each row has a coloured glyph tile like a recent file (home, document, download,
  music, picture, video, trash, network, drive, clock, else folder: ComputerModel gives the icons as
  QIcons, which QML cannot name, so the kind comes from the URL, `Launcher.placeKind`) and the path
  with "~" for the home folder, a drive's mount point, nothing for non-local places
  (`Launcher.placePath`). A drive that is not mounted is mounted and opened. Below, "Recent folders",
  the folders used last (from the activity history, as Kickoff's History); the places take up to
  four rows above them and the whole height while there are none. The item menus are Kicker's
  (Open Containing Folder, Forget Folder...) plus Pin to Launcher.
- Pinned: 6 columns, 3 rows visible (scrolls beyond 18). First run pins, per slot, the first
  installed of: Dolphin, default browser, Konsole, KMail, Kate/KDevelop/Code/KWrite, Elisa,
  Gwenview, System Settings, KOrganizer, Marknote/KNotes, KCalc, Discover, Haruna/Dragon/VLC,
  NeoChat, Marble/GNOME Maps, KWeather/GNOME Weather, System Monitor, Spectacle (GNOME apps as last
  fallbacks). On the ThinkPad: 17 of 18 (no Notes app installed).
- Recommended: 4 most recent files, "More" lists all. Subtitle "Folder · age" ("12 min ago",
  "3 hours ago", "Yesterday", "2 days ago", then the date); the age is the file's modification
  time (see deviations).
- Search: typing anywhere in the card goes to the field (Backspace too); results grouped by
  KRunner category; Enter launches the highlighted (top) result, also when pressed before results
  arrive. Enter in the empty field does nothing. The last row, "Search “query” in KRunner" (Every
  search plugin, web shortcuts included), hands the query to the full KRunner (`org.kde.krunner /App
  query`, D-Bus activated) and closes the launcher: Down past the last result, or Down from the field
  when nothing matches ("No results for “query”" above it), then Enter; or a click. Home, End,
  Page Up and Page Down move through the results as in Kickoff's lists; End, and Page Down on the
  last result, select that row, Home and Page Up leave it, so Enter opens the row that looks
  selected. The same row ends the tablet sheet's results. KRunner's own key is Alt+F2 (device.md); the dock's Search button
  opens this search by default.
- Hover: a tile, file or result is highlighted and selected only after the pointer moves; items
  that appear or scroll under a resting pointer do not take the selection (so Enter still
  launches the top result, and the hover highlight is never shown twice).
- Hidden apps: an app's menu (in a category or All apps) has Kicker's "Hide Application"; the apps
  of that list then offer "Unhide Applications in this Submenu". Kicker reads the list, and offers
  both actions, through `appletInterface.configuration`; a Plasma 6 PlasmoidItem has no such
  property, so main.qml declares it (`Plasmoid.configuration`). Before, neither action appeared and
  the list had no effect (seen in the VM, 2026-10-11). The settings page shows the hidden apps by
  name and icon (Kicker's SimpleFavoritesModel; an app that is no longer installed by its id), each
  with a Show button, and Show All; on Apply an app the launcher hid while the dialog was open stays
  hidden (`Launcher.withoutUnhidden` over the live list). The apps shown again are forgotten once
  saved (`saveHidden`), so an app shown and applied, then hidden again in the launcher while the
  dialog stays open, stays hidden at the next Apply or OK.
- Footer: face image (`~/.face.icon` via KUser) or the first letter on #7b5cd6, full name
  (login name when the full name is empty), "Local account". The account row opens a menu, as the
  Windows account menu and the stock launcher's leave entries: Account Settings… (Users settings),
  Switch User and Log Out (each where the session allows it; Log Out asks as configured).
  Lock, Sleep, Restart (asks), Shut Down (asks); buttons are disabled when logind forbids them.
  Where the system can hibernate, Sleep's menu (right-click, press and hold or the Menu key) offers Hibernate,
  in the footer and in the tablet sheet; where it can hibernate but not suspend, Sleep stays enabled and
  a click opens that menu. Where it cannot hibernate, a long press on Sleep sleeps (a held button sends
  no click of its own).
- Keyboard: Down from search goes to the pinned grid (to results while searching; to the recent
  row in the Recent view, Down again to "Often used" in the same column; in Places from the last
  places row to the recent folders); arrows move
  in grids (the home "Recommended" grid keeps the selection in its four visible files); Up from
  a top row goes back to chips/search; Tab / Shift+Tab walk search, chips,
  header button, grid, "More", recent files, footer (a view with nothing to focus, such as Recent
  with the activity history off or no app used yet, or an empty category: Tab and Down from the
  chips go on to the footer, Shift+Tab and Up from the footer come back to the chips, and Down
  from the search field reaches the chips; 0.5.0 before this kept the keyboard on the chips and
  in the footer); Left/Right switch chips; Enter/Space
  launch; Menu key opens the item menu; Esc clears the search, then returns to Home, then closes
  (from the search field, the chips, a grid or the result list alike).
  Keyboard focus shows the Controls board's 2 px ring.

## Verification

- `tests/opening_test.py` checks the card and dim layer on opening, dismissal by the dim layer,
  a second output with a negative origin and rotation of an open tablet sheet. `tests/views_test.py`
  checks the grid clearance and the card and window opacity with motion enabled and reduced.
  It also moves a simulated panel around all four edges with each real Plasma dialog open,
  replays the previous size after a resize, checks the focus flags and presses the far corner
  of the resized dim layer.
  The opening suite runs the production opening, readiness and posture handlers on controlled
  window, loader and output-reply objects under offscreen Qt. It covers close and request replacement
  during deferred opening, both output-reply paths, posture changes, expanded-state cancellation,
  immediate readiness and retained prewarming. It also dispatches a Workspace Set and checks
  how the launcher combines launch failures and placement warnings using a controlled reply.
  Presentation and Next Favorite Output must wait for the launcher to close and be sent once;
  the test watches for 260 ms after the first request, so a later duplicate would not be seen.
  Rendering and real D-Bus transport require a session.
- `tests/views_test.py` (CI step "Launcher views on Kicker's models"): Kicker's real models on a
  private bus with a throw-away HOME, three test apps (kbuildsycoca6) and kactivitymanagerd fed with
  the events Kicker sends when it starts an app; the "Recent" chip and its two lists in order, and
  Down / Up through them; the Places chip with the places (Home first, no "Show KRunner" row) and a
  folder opened in the file manager, Down from the places into the folders, Home shown as "~".
  The temporary HOME explicitly allows the fixture's activity-history URLs before starting its
  private activity manager: Plasma 6.8 otherwise ignores `/tmp/*`, including the test folder.
  This configuration is confined to the fixture and removed with it.
- `tests/places.test.js` (node, in the build step): the place kinds from the URL and the path line.
- `tests/views_test.py` also searches with Kicker's real RunnerModel: Down past the last result to
  the KRunner row, Up back, Enter hands the query over and closes; with no results Down from the
  field selects the row. End and Page Down reach the row, Home and Page Up leave it, and Enter
  after Home launches the first result, not KRunner.
- `tests/views_test.py` also rebuilds the chips under the card: the chosen category stays chosen
  when a chip is added before it, and when it is gone (or it was the last chip) the card shows
  "All", not the next category or an empty grid titled "Pinned". With an empty Recent view and an empty
  category it checks Tab and Down from the chips (the footer's first button), Shift+Tab and Up from
  the footer (the chips) and Down from the search field (the chips); with apps, Tab still reaches
  the first one. The empty-view checks fail on the previous card (the keyboard stays on the chips).
  With touch input (tablet posture's metrics) every chip reaches 44 x 44: the drawn pill follows the
  text size and the target grows to the touch minimum (`Chip.qml`; before, a short-label chip was
  41 x 28).
- `tests/sections.test.js` (node, in the build step): `shownFixedChips()` keeps "All" and drops the
  Recent and Places chips as `showRecentApps` and `showPlaces` say. `tests/views_test.py` also turns
  them off under the card: the Recent view shown gives way to "All", and the open requests
  `history` and `places` with their chip off open the home view.
- `tests/vsession/scenario-sections.sh` (a private session): the launcher's chips from its frames
  report (`openRequest` `frames`, whose line now ends with the chip keys) as `showRecentApps` and
  `showPlaces` change, and the home view with and without the recent files (screenshots).
- `tests/hidden.test.js` (node, in the build step): the hidden list after Show and Show All, merged
  with the live list on Apply. `tests/views_test.py` also loads the settings page (the hidden apps
  by name, Show, Show All, an app hidden again after an Apply stays hidden at the next one) and
  shows that Kicker's RootModel honours `hiddenApplications` only when
  `appletInterface` has `configuration`, which main.qml must declare.
- `qmllint` on every file: only the usual unqualified-`i18n` notes and three type-inference notes.
- `kpackagetool6 -t Plasma/Applet -i` and `--show` in a sandbox HOME: installs and reads the metadata.
- Offscreen harness (PySide6 + the real QML, mock models, board wallpaper; test files in the
  evidence folder): layout against the board, and keyboard sequences with QTest (Down/Right into
  the grid, grid -> recent files, Tab through chips into a category, Up back to search, Esc closes).
- ThinkPad virtual sessions (prefix `ln-`): Meta via `activateLauncherMenu` toggles the card
  open/closed repeatedly; the window becomes active (keyboard focus); `openRequest` modes search
  ("dolphin" -> Dolphin + System Settings results), all apps, category Graphics; dark and light with
  the Fusion colour schemes and Plasma style; standalone dock (launcher tile) and the Plasma Fusion
  Global Theme layout (Fusion dock + top bar). No QML warnings from the launcher in plasmashell's log.
- Pixel checks against the renders (same 1440 x 900 geometry): card at 380,92 680x700; dim, card fill
  under blur and search field within 1-3 RGB units of the board in both variants.
- Evidence: the shell-launcher build run of 2026-09-29 (the maintainer's records)
  (`board-vs-launcher-{dark,light}.png`, `fusion-layout-*`, `standalone-*`,
  `keyboard-navigation-offscreen.png`, `manrope-qt-synthetic-bold-vs-wght-axis.png`, `test/`).

## Deviations from the board

- Shadow: the card uses the Plasma style's dialog shadow (0 18 44 at 0.45) - Plasma shares one
  shadow set for all dialogs; the board's 0 40 110 at 0.55 would need its own window shadow.
- Blur strength and saturation are KWin-global (not 40 px just for the launcher).
- Tile icons come from the icon theme (Breeze in the tests; the Fusion icon theme supplies the
  rounded tiles).
- "12 min ago" is the file modification time: the activity manager's last-use time is not
  exposed to QML and access times change whenever an indexer or thumbnailer reads a file.
- The board's highlighted Browser tile and first recent file are hover/focus states; they appear
  on hover or keyboard focus only.
- Categories that do not fit in the chip row are behind a "..." chip (the board has no overflow).
- Pins are shared by all Plasma launchers; pins that existed before (for example Kickoff's default
  Kontact on a fresh profile) stay after the design's set.
- "Local account" is a fixed label.
- Not implemented: drag-and-drop from tiles to the desktop/panel, reordering pins by drag,
  right-to-left layout review.
- The frame corner radius comes from the style (`launcher-` elements, 26 px); with another
  Plasma style the card uses that style's dialog frame and radius (Breeze: about 6 px) - checked.

## Needs from other parts

- Plasma style: keep the `launcher-*` frame and `mask-launcher-*` elements in
  `dialogs/background` (radius 26, margins 18). The launcher selects them by setting the
  prefix of the dialog's own frame item; without them it falls back to the plain frame.
- Fonts / Global Theme: Qt puts a synthetic bold on top of the variable Manrope's named Bold and
  ExtraBold instances, so 700/800 text renders much heavier than the design (see
  `manrope-qt-synthetic-bold-vs-wght-axis.png`). The launcher avoids it by setting weights on the
  `wght` axis (`FusionText.qml`). Other parts using Manrope at 700+ (window titles at 800, the top
  bar, quick settings) will look too bold unless static instances are shipped or they use the axis.
- Icons: rounded tiles for the pinned apps' Icon= names (dolphin, konsole, kmail, kwrite/kate,
  elisa, gwenview, preferences-system, korganizer, accessories-calculator, plasmadiscover,
  dragonplayer, org.kde.neochat, org.gnome.Maps, org.gnome.Weather, utilities-system-monitor,
  spectacle, browser).
- Layout (look-and-feel): in the test (`plasma-apply-lookandfeel -a org.plasmafusion.<v>.desktop
  --resetLayout` in a virtual session) the Global Theme did not set `plasmarc [Theme] name`
  (Plasma style stayed Breeze until `plasma-apply-desktoptheme`), and the pinned tiles still
  showed Breeze app icons although the staged `PlasmaFusion-Dark` icon theme was present (not
  investigated further; not a launcher setting). When `org.plasmafusion.appname`
  is missing the layout puts the launcher in the top bar; the dock then cannot see it
  (`findLauncherApplet` only looks in its own panel), so its Start button shows no pressed state.
- Dock: bind the Start button's pressed state to the launcher applet's `expanded` (works when
  both are in the dock panel); use `open("search")` for the Search button if a distinct entry is wanted.

## Review (2026-09-29)

Second pass by a reviewer, with real input: key and pointer events were injected into the
private virtual sessions through KWin's EIS interface (`org.kde.KWin.EIS.RemoteDesktop`,
libei via ctypes; the tool is `review-test/pfv-input.py` in the evidence folder). So Meta is the
real modifier-only shortcut, typing goes through the keyboard, and clicks and right-clicks are
real pointer events. Every part was built into one stage (`tools/build.sh` with no arguments) and
applied with the Plasma Fusion Global Theme, Fusion style, colours and icons, dark and light,
with Fedora's `XDG_CONFIG_DIRS` (it includes `/usr/share/kde-settings/kde-profile/default/xdg`).

### Checked

- Board values against `Launcher.dc.html` / `LauncherLight.dc.html`: card 680 x 700 at 380,92
  (radius 26 from the style's `launcher-` frame), dim layer, search field (50 px, radius 25,
  1.5 px accent border, Meta badge), chips (30 px, 14 px padding, 12 px 800/700), section
  headers and pills, 6 x 84 px tiles with 4 px gaps and 52 px icons, 2-column 52 px recent rows,
  62 px footer with 36 px avatar and 38 px round buttons (red power), in both variants. Pixel
  samples at the same coordinates are within 1-4 RGB units of the renders (dim layer, card
  fill, footer band, tile hover, avatar, power button; the 1 px footer and bottom edges fall on
  fractional rows in the render). Side-by-sides: `review-board-vs-build-{dark,light}.png`.
- Behaviour, live: Meta opens/closes, dock Start opens and shows its pressed state, hover,
  search typing, Down into results, Esc in every focus position, grid keyboard ring, Tab into
  chips and Right into a category, All apps, More (12 files), right-click menus on pins and
  files, the "..." category menu and choosing Games from it, click on the dim layer closes,
  Enter launches the highlighted result, the applet's settings dialog.
- Logs: no warning from the launcher's files in `plasmashell` logs in any run.
- `qmllint` (Qt 6.11.2) on all QML files: only unqualified `i18n` notes and 11 type-inference
  notes on dynamic objects (Instantiator delegates, `Dialog.margins`, delegate `model`).
  `metadata.json` and `main.xml` parse; the logo SVG renders in QtSvg; `tools/build.sh launcher`
  output is identical to the package directory.

### Fixed

1. Esc in the result list or a grid typed the ESC control character into the search field
   (the key handlers forwarded any `event.text`), so Esc neither cleared nor closed; the text
   became a query of an invisible character. Only printable text is forwarded now
   (`Launcher.isPrintable`), so Esc reaches the card; Backspace in a list/grid edits the field.
2. Items under a resting pointer took the selection whenever they appeared or scrolled there
   (`onPositionChanged` fires for those too): with the pointer over the card, typing a query
   selected the result under the pointer, and Enter launched that instead of the top result
   (seen live: "dol" + Enter chose Konsole). Hover now selects only after the pointer really
   moves (`NavGrid.pointerMovedTo`, the same in `ResultsList`); reset when the card opens and
   when the query changes.
3. Default pins used `KAStatsFavoritesModel.portOldFavorites()`, which ignores the given list
   when the distribution's `kicker-extra-favoritesrc` has `IgnoreDefaults=true`. Fedora ships
   one (`Prepend=` 7 apps) in `XDG_CONFIG_DIRS` of the real session, so the design's 18 would
   never have been pinned on the ThinkPad (the earlier test session did not have that
   directory). Pins are now inserted or moved to their place one by one; checked live with
   Fedora's directory: 17 design apps in design order, then the pre-existing Kontact.
4. The home "Recommended" grid shows 4 files of a longer list, but Right/Down moved the
   keyboard selection into the hidden rows (invisible focus). Navigation is limited to the
   visible 4 (`NavGrid.limit`); "More" lists all.
5. The applet settings dialog logged 15 "Setting initial properties failed ... cfg_..." lines
   (the dialog passes every key and its `...Default`). The page now declares them and refreshes
   the non-edited keys from the live configuration in `saveConfig()`, so saving cannot write
   back a stale `favoritesPortedToKAstats`/`openRequest`. Only Plasma's own "not placed in the
   graphics scene" line remains (stock Kickoff logs the same plus 21 property errors).
6. Pinned columns were `floor(width / 6)` wide, so the last column ended 4 px short of the
   board's grid; cells are now fractional like the board (icons snapped to whole pixels).
7. The search glyph and text sat 1.5 px left of the board (the border is inside the board's
   box); fixed.
8. Enter in the empty search field launched a grid item still selected from earlier keyboard
   navigation; it now does nothing there.
9. Smaller: recent-file age "2 days ago" as on the board (was the weekday name); the "..."
   category menu showed checkboxes, now a check mark on the current one; `decodeURIComponent`
   on a malformed file URL threw; a reused recent-file row could keep the previous file's age;
   the pinned grid could not scroll when fewer than 3 rows fit.

### Remains / not changed

- Deviations listed above stand (shared dialog shadow, global blur, recency order,
  modification-time ages, "Local account" label, overflow chip, no drag-and-drop).
- One right-click in one light run did not open the menu; five repeats (pins and files) did.
  Treated as test-input timing, not reproduced.
- Real ThinkPad session (touch, tablet mode, 4/3 scale) not tested; everything above ran in
  1440 x 900 virtual sessions.
- The Global Theme still leaves `plasmarc [Theme]` and `kdeglobals [Icons]` unset after
  `plasma-apply-lookandfeel` in the virtual session (look-and-feel part; see above).

### Review evidence

The shell-launcher build run of 2026-09-29 (the maintainer's records):
`review-{dark,light}-01..13-*.png` (home, hover, search with a resting pointer, keyboard into
results, Esc clears, grid keyboard ring, Esc closes, dock Start + category, All apps, More,
context menu, more-categories menu, dim-layer click closes), `review-board-vs-build-*.png`,
`review-dark-recommended-keyboard-limit.png`, `review-dark-more-twelve-files.png`,
`review-config-dialog.png`, and `review-test/` (EIS input tool, scenarios).

## Polish (2026-09-29)

See `docs/parts/polish.md`. `FusionText.qml` uses the CSS weight as the font weight: the static
per-weight Manrope files ignore the `wght` axis the old workaround used, so every launcher label
was drawn regular. Right-click on a pinned tile opened the context menu 3 of 3 times with real
input (the intermittent miss of the review was not reproduced).

## LAUNCH-1 (2026-09-30): drag to the desktop, pins, search, size, cost

Work package LAUNCH-1 of the one-pass plan (BACKLOG M3, M8, S2, S10; ADAPTIVE 5.6 and fix 27; GAPS C7;
EFFECTS 5).

### Changes

- **Drag an app to the desktop** (M3): a `DragHandler` on every app tile (mouse, touchpad, pen; a finger
  scrolls the grid) starts Kicker's `DragHelper` with the app's desktop file, a 48 px drag image and an
  extra `application/x-xbel` type. KIO's DropJob treats a drop carrying that type as a bookmark and
  links it without the Move/Copy/Link menu, so Folder View gets a symlink to the system desktop file
  (it starts without a trust prompt) at the drop position. The launcher closes when the drag leaves
  its card (and at the latest when the drag ends); the check runs through `Qt.callLater`, because
  QML timers stand still during the drag's own event loop.
- **Reorder the pins** (GAPS C7): the same drag dropped on the pinned grid moves that pin there
  (`favoritesModel.moveRow`); a card-wide drop area below the grid tells a hand-over inside the card
  from leaving it.
- **Tiles** (fix 27, S2): `FusionIconTile` (the neutral tile for icons outside the Fusion theme) over one
  `RectangularShadow` instead of a `MultiEffect` layer per tile.
- **Built on idle** (S2): the card is an asynchronous `Loader` in the launcher window, built 4 s after
  start or at once when the pointer reaches the Start button; an open request before that waits for it.
- **Size and placement** (ADAPTIVE 5.6): height clamp(0.78 H, 420, 700) scaled with the text, 960 with up
  to five pinned rows in portrait; opens on KWin's active screen when there are several (with the dim
  layer there); an on-screen keyboard pushes the card up (Qt's keyboard rectangle, else the lower 40 %
  while it is shown).
- **Search** (S10, decision 6; *superseded by Launcher 2.0 below*): at LAUNCH-1, the runners were
  a fixed list without web or network runners (web shortcuts, bookmarks, browser history and tabs,
  dictionary, software centre, contacts, spelling), and sections came in Kicker's merged relevance
  order. In `v0.11.0`, **Launcher 2.0** (below) adds `Ctrl+1`–`Ctrl+5` category scopes,
  user-toggleable local KRunner sources (including opt-in **Open browser tabs** via Plasma Browser
  Integration), Quick Keys, built-in offline OS actions, and a final row handing any query to full
  KRunner (`Alt+F2`).
- **Caret** (EFFECTS 5): blinks for 10 s after the last input or focus change, then stays on, so an open
  and untouched launcher draws no frames.
- **Recent files** (M8): the menu of a recent file says "Hide from Recent Files" and "Clear Recent Files"
  (Kicker's forget actions).
- Test hook: `openRequest` `frames:NONCE` logs the animation frames since the last request (a frame
  swap of either window while an open is in flight, never an open window's idle cursor-blink
  repaints; survey 4, 2026-10-12), the geometry,
  pinned rows, columns and the pinned tiles' centres; log lines for the first frame of each open and the
  first search results.

### Verification

- `qmllint` (Qt 6.11): only warnings that HEAD already had (Kicker model roles on QObject, the dialog's
  margins); `a11y-lint` and `motion-lint`: no launcher findings (the dim layer's pointer area marked).
- Private sessions (1920 x 1200 at 4/3; `build/l1/scen-l1a.sh`, `scen-l1c.sh`):
  - M3: a pinned tile dragged to (260, 250) became `~/Desktop/org.kde.dolphin.desktop ->
    /usr/share/applications/org.kde.dolphin.desktop`, shown at the drop cell with the link emblem; no
    menu window; the link existed before the input tool returned (the exact delay to the icon was not
    measured). The launcher closed when the drag left the card in two of three runs, and at the drop in
    the third.
  - C7: pin 0 dropped on pin 2 moved there.
  - "Meta, fir, Enter" typed at once launched Firefox; the first results for "fi" came after 82 ms; no
    KRunner process in the session.
  - 0 frames in 5 s with the launcher open and untouched after the caret's 10 s.
  - M09 (portrait): five pinned rows in a 960 px card.
- `l1d` (two 1024 x 768 outputs at 1): M19 the card inside the screen (680 x 599); M18 with the pointer on
  the second screen the launcher opened there.
- Cost (A/B `l1b`, HEAD's package with the same timing log): first open after login 224 ms against HEAD's
  248 ms, later opens 83 / 42 ms against 81 / 42 ms; plasmashell GEM +71 MiB on the first open against
  +72 MiB. The plan's budgets (50 ms, 30 MiB) are not met; the full-screen dim layer is most of it: with
  `dimBackground=false` the first open is 111 ms, later opens 47 / 16 ms and GEM +28 MiB. Whether to keep
  the dim layer is left to the owner.
- Not in LAUNCH-1: the fixed section order of the search, a finger drag (touch scrolls the grids; the
  tablet sheet is LAUNCH-2).

## LAUNCH-2 (2026-09-30): the launcher sheet in tablet posture

Work package LAUNCH-2 of the one-pass plan (TABLET 4.5).

### Changes

- **`SheetWindow.qml`**: a frameless normal-layer dialog filling the work area without the style's
  background (no KWin blur; the top bar and the dock stay above it). It takes the focus (the dim layer's
  `WindowDoesNotAcceptFocus` is not set), does not hide by itself, and the launcher closes it when
  another window becomes active. The sheet inside is an asynchronous `Loader`, built 3 s after tablet
  posture starts or on first use, then kept; the icon delegates exist only while it is shown.
- **`TabletSheet.qml`**: the Tinted backdrop (`FusionBackdrop`, the wallpaper's static blurred copy); a
  search pill (560 x 48, narrower where the session buttons need the room; at the grid's left edge in
  portrait), not focused on open (except for an `openRequest` `search:`, which the home screen's swipe
  down sends: then the field is focused and the keyboard comes up, TABLET2 H2); four 44 px session buttons right-aligned to the grid; the page title;
  pages of 128 x 120 cells with 72 px `FusionIconTile`s and 13 px labels (7 columns, 5 in portrait or on
  a narrow screen, 4 below 700 px; rows from the height above the dock's 128 px reserve, at most 7),
  page 1 the pins, then all apps (one `KSortFilterProxyModel` slice per page); page dots (tappable);
  search results (the card's list, at most 720 wide) that end above the on-screen keyboard (Qt's
  keyboard rectangle, else plasma-keyboard's height rule while KWin shows its keyboard). Typing on a
  keyboard searches without touching the pill.
- **Gestures**: a horizontal swipe changes the page; a swipe down of 96 px or 800 px/s closes (the
  content follows the finger, in a layer above the tiles so taps and flicks still reach them); a tap on
  empty space, Esc, Meta, Start or launching an app closes; a long press on a tile opens its menu.
- **Open and reveal**: `progress` (0 to 1) drives the backdrop's opacity and the content's scale
  (0.96 to 1) and offset (24 px to 0). Opening animates it in `Motion.popupIn` (200 ms; the spec's
  250 ms put open-to-settled over its own 300 ms limit with the window's first frame), closing in
  `Motion.popupOut`. The dock's swipe drives it through `beginReveal()`, `updateReveal(progress)` and
  `endReveal(commit)`.
- `main.qml` routes every open to the sheet in tablet posture (FusionTablet) and to the card otherwise;
  the expanded state now follows both windows (it is read from the windows themselves: inside a
  visibleChanged handler the combined binding was one step behind and every second Meta press did
  nothing).

### Verification

- `qmllint`, `a11y-lint`, `motion-lint`: nothing new.
- Private session `l2a` (1920 x 1200 at 4/3, tablet posture; `build/l1/scen-l2a.sh`), 18 checks PASS:
  - T8: a touch swipe up on the dock opens the sheet (7 x 4 grid, 5 pages); the search field is not
    focused and KWin's keyboard is not shown.
  - T9: a horizontal swipe goes to page 2; a swipe down closes; 0 frames 1 s after closing; a tap on
    empty space closes.
  - Meta opens it (open to settled 272-295 ms, 14 frames; limits 300 ms and 20 frames); the window
    pill ("Desktop") opens it; Esc closes.
  - 0 frames in 5 s while open and untouched.
  - A tap on the pill focuses the field and the keyboard appears; "kons" and Enter start Konsole and
    the sheet closes; the next open has no focus in the field again.
  - Portrait: 5 x 7 grid. Laptop posture: the card.
- plasmashell GPU memory on the first open: +82 to +83 MiB against the 30 MiB budget (BACKLOG S2). A
  full-screen surface at 1920 x 1200 needs about 9 MiB per buffer (swap chain and depth: about 37 MiB)
  before any content; the budget cannot hold for a full-screen sheet. Left to the owner with the
  card's dim-layer question (LAUNCH-1).
- In the private session the backdrop showed only its tint (the wallpaper query gave nothing there);
  the wallpaper copy is part of the INT-1 screenshots in the deployed session.
- Not done: the date on a calendar app's tile (the dock has it), GPU time per animation frame (the INT-1
  perf run measures it).

## Beside a dock on the left or right (2026-10-16)

With the settings page's Dock position on Left or Right (board DockPosition.dc.html) the card opens
beside the dock that holds the launcher in its panel: 8 px from its plate, centred on it, kept under
the top bar, 8 px from the bottom and above an on-screen keyboard (`Launcher.sideArea()`), narrower
when the room beside the dock is less than its width, 8 px from the screen's other edge, and centred
on the screen when that room is under 420 px (`Launcher.besideDock()`). The dock tells the launcher
its edge and plate (`dockEdge`, `dockRect`, global coordinates) when the launcher, the dock's edge
or its size change and before it opens it, so the Meta key finds them too. At the bottom (or with a
launcher in another panel) the card stays centred on the screen, as before. The dock is centred on
the whole screen height (a panel that dodges windows reserves no room, so the compositor ignores the
top bar), hence the clamp. `tests/beside.test.js` (in the build): the board's 96,100 at 1440 x 900
on the left, the right side, the Small plate, null at the bottom or without a plate, the clamps at
both ends, the keyboard's limit, the card narrowed to 664 px on a 768 px screen on either side,
centred when less than 420 px is left, and a second screen's own edges. The session check is
docs/parts/shell-dock.md's.

## Launcher 2.0: search scopes, built-in actions, Quick Keys and contextual actions (2026-12-16)

Stock Plasma ergonomics extension (`code/commands.js`, `code/context-actions.js`) adding zero new
packages or background daemons:

- **Search scope filter chips (`All | Apps | Files | Actions | Windows`):** shown while searching
  in both `LauncherCard.qml` (`objectName: "searchScopeChips"`) and `TabletSheet.qml`
  (`objectName: "tabletSearchScopeChips"`, `>= 44 px` touch targets). Press `Ctrl+1`–`Ctrl+5` (from
  the search field, scope chips, or results list; bare digits keep typing and `Ctrl+Alt`/`Ctrl+Meta`
  chords remain free) or click a chip to narrow `Kicker.RunnerModel.runners` via
  `Commands.runnersForScope()` and filter Fusion Quick Actions. Clearing search or closing resets
  the scope to `All`.
- **14 deterministic offline OS Quick Actions:** matched case- and accent-insensitively across
  `All` and `Actions` scopes (query length >= 2) and shown above KRunner results in
  `ResultsList.qml` so `Enter` executes row 0 immediately even before async KRunner plugins finish:
  *Toggle Night Light*, *Toggle Dark Mode*, *Toggle Do Not Disturb*, *Toggle Keep Awake*,
  *Next Favorite Output*, *Open Clipboard & Snippets*, *Copy as Plain Text*, *Copy Text from Screen*,
  *Take Region Screenshot*, *Open Quick Settings*, *Open Presentation*, *Open Notifications*,
  *Plasma Fusion Settings*, and *Lock Screen*. OS toggles dispatch directly to Quick Settings
  `openRequest` (`toggle-nightlight`, `toggle-darkstyle`, `toggle-dnd`, `toggle-keepawake`)
  without duplicating backend code; popup and screen-capture actions wait briefly after closing the
  launcher so focus and captures stay clean.
  *Open Presentation* sends `presentation` to open the page, even with its tile hidden.
  It leaves the privacy switches and screen sharing unchanged.
  *Next Favorite Output* also waits before sending `next-favorite-output` so Sound can take
  focus if Quick Settings cannot switch to a different favorite.
- **Quick Keys (`quickKeys`) and Named Workspace Sets:** user-defined short aliases (up to 64
  entries, editable under Launcher Settings > **Quick keys**) mapping a key alias to `action:<id>`,
  `app:<desktop-id>`, `workspace-set:<slug>`, or `query:<text>`. Exact matches pin to row 0 of
  search results; `query:` aliases populate the search field in place without closing the launcher.
  Saved Named Workspace Sets ([`apppairs.md`](apppairs.md#named-workspace-sets-3-apps)) also match
  in `All` and `Actions` search scopes and open via the canonical `HELPER_DIRS` lookup for
  `plasma-fusion-workspace-set open <id> --json` through the existing `runExec`. The launcher
  reuses retired command names when refreshing the list on each open. Plasma keeps old names
  in its QML property map. The runner reserves a separate name for each overlapping request
  and waits for Plasma to remove a source before reusing its name (`tests/views_test.py`).
  Before launching a set it checks the helper's `open --help`. An older helper gets one plain
  `open`. Without a result the launcher cannot confirm the layout. A normal
  acknowledgement stays quiet. One on-screen message combines the number of failed
  launch requests with an unconfirmed layout or a missing saved display. It never names
  the apps: Plasma broadcasts on-screen text on the session bus and shared screens show
  it, so app IDs stay in `open --json`. The launcher validates the result and keeps raw
  diagnostics out of the message. It accepts results up to the helper's 1 MiB store
  limit, so long saved IDs still leave the count and layout warning visible. The
  optional `.desktop` entry calls the helper directly and does not use the launcher's
  feedback path.
- **Configurable local KRunner groups:** Launcher Settings > **Search** lets users toggle
  *Files and folders* (`searchFiles`), *Calculators and local tools* (`searchTools`), *Open windows*
  (`searchWindows`), and opt-in *Open browser tabs* (`searchBrowserTabs`, `browsertabs`, default
  `false`). Web/network KRunner plugins stay excluded.
- **Contextual result actions (`ActionMenu.qml`):** local `file://` files and folders gain
  **Copy Path** (safe percent-decoding via `ContextActions.localPathFromUrl()`, written to Klipper
  with a `"Path copied"` OSD); on multi-GPU systems (`net.hadess.SwitcherooControl` `HasDualGpu`
  with `/dev/dri/renderD*` fallback), valid `.desktop` apps gain **Launch on Dedicated GPU** only
  when Kicker did not already supply a discrete-GPU entry (deduplicated via
  `ContextActions.shouldShowDedicatedGpu()`, launching via `plasma-fusion-gpu-launch`, which
  resolves the `.desktop` entry's `Exec=` and `Path=` and runs it via `kstart --` under
  `switcherooctl launch` or NVIDIA/Mesa offload vars so `DBusActivatable=true` apps do not lose GPU
  selection over D-Bus activation).
- **Verification:** `tests/commands.test.js` and `tests/context-actions.test.js` (Node, run in
  `tools/build.d/72-launcher.sh`), `packages/gpu-launch/tests/gpu_launch_test.py`,
  `tests/views_test.py` (offscreen Qt6 checks covering scope chips, `Ctrl+1`–`Ctrl+5`, bare-digit
  typing, opt-in `browsertabs`, built-in Quick Actions + i18n, Quick Keys, unified keyboard
  navigation, and settings), `tests/opening_test.py`, and
  `quicksettings/tests/pages_test.py` (verifying direct OS toggle hooks while closed).

## Review and Retry of a saved workspace set (2026-12-21)

- **Entry:** `matchCommands()` ranks and caps the search's primary rows (at most six: Quick
  Key first, then built-in actions and saved sets by score) exactly as before. After that cap,
  the results list the card and the tablet sheet share (`ResultsList.qml`, `commands.js`
  `withWorkspaceReviews()`) adds *Review and Retry: NAME* directly after each primary row that
  opens a saved set (its *Open Workspace Set* row or a Quick Key), the sixth included; title
  from `BuiltinActionText.qml`. Six matching sets thus show twelve rows, and the list scrolls:
  the keyboard, the pointer, touch and each row's accessible press action reach every row, and
  only activating a row runs it. Without KRunner rows the list has no model, so it scrolls
  itself to the top (Up, Home) and to the hand-off row (Down past the last row, End), which
  ListView's `positionViewAt*()` would not do. Choosing the review row closes the launcher
  and, 120 ms later, opens `WorkspaceReview.qml` centred in the free part of the screen the
  card was on (see *Size*). It is
  its own window (a normal `PlasmaCore.Dialog` that does not hide on deactivation, built the
  first time a review is asked for), so closing the card or the sheet, their deactivation and
  a posture change leave it open. Choosing the row again while that set's window is open brings
  the window to the front as it is: the review or retry in flight, the choices, the last answers
  and the notice stay, nothing is asked again, and only a ready review's confirmation of moves is
  taken back (a retry being sent keeps its ticked box). When that window shows no review (it
  failed, or the activity changed), choosing the row reviews the set again. Choosing another
  set's row starts that set's review in the same window. Escape, Close and minimizing close it
  and drop everything shown. A retry whose answer was dropped (another set chosen, or the window
  closed during it; nothing is sent again) is not confirmed: opening its set again says that
  moves may have been made. Any other set's window names that set and says that some of its
  moves may have been made, until that window's own review arrives: its list then shows where
  its apps are, and KWin checks again at *Retry*.
- **Review:** opening runs only `plasma-fusion-workspace-set review <id> --json` (the helper
  found through `HELPER_DIRS`, the validated ID as a positional argument; formats in
  [`apppairs.md`](apppairs.md)). `parseWorkspaceReview()` accepts exactly the helper's fields
  and values, so no title, window ID or activity ID can be shown. Each slot shows its app (name
  and icon from Kicker's all-apps model), its saved display and desktop, and its status in words
  (in its saved place, open elsewhere, starting, not open, saved display or desktop missing),
  never by colour alone. Each window's visible and accessible descriptions include its
  position from the left and top and its size as percentages of the work area. Slot numbers
  match the command line and distinguish repeated destinations on the same desktop.
  Nothing is chosen at first. Each slot's heading is a stop for Tab
  before its choices, also when nothing can be chosen or the review has expired; it is read as
  the app, its saved place, its status and the last retry's answer, and the list scrolls it into
  view. A click does not focus it. A review that cannot be made says why and what to do, and
  never that nothing changed: KWin did not answer or answered outside the format (after an
  update, log out and back in), KWin could not be reached, the session's private runtime
  directory is missing or unusable (log out and back in), the set could not be read (exit 1
  without output: it may have been removed), or the helper is missing (127; reinstall) or does
  not take reviews (exit 2; update Plasma Fusion). A footer button pressed from the keyboard
  keeps its focus ring once it works again.
- **Choices:** a listed window can be moved into its slot, and an app the review shows missing
  can be started. Each slot takes one choice and each window one slot. A choice KWin would
  refuse is shown but cannot be made, with the reason and the way back beside it, also as its
  accessible description: full screen, tiled (there is no way to untile from here), into a
  desktop that tiles, on all desktops, kept above, kept in place by KWin (`held`: KWin will not
  move or resize it, or not let it leave its display; the way back is to move it yourself or to
  check its window rules), minimized, indistinguishable or ambiguous windows, a saved display or
  desktop that is missing, an app already starting. Moves
  also need *Move the chosen windows* ticked, which says that a moved window shows on its saved
  display, also when that display is shared in a meeting or recorded. Any change of the selection
  or a new review takes that confirmation back. Launches alone need none.
- **Retry:** *Retry* sends `retry <id> --token T --move N=H ... --confirm-moves --launch N ...
  --json`, slots counted from 1 as the CLI counts them (the JSON's `index` counts from 0). The
  answer is read on exit 0 and on exit 1, checked against what was asked, and kept per slot
  (*Last retry: moved, move requested, start requested, could not start* or *not done* with the
  reason) next to the status a fresh review then shows: an answer is never taken for placement,
  and a requested launch shows as starting until its window appears. The review that follows a
  retry keeps an answer only beside the same app with the same saved display and desktop (the
  set may have been saved again in between) and otherwise says that the set has changed since;
  *Review Again* starts without the earlier answers. No answer from KWin, or an unreadable one,
  says that some moves may have been made; so does an answer that names other apps than were
  chosen (the helper's *set-changed* after the set was saved again), which is not shown and
  leaves what was done unconfirmed. Exit 2 or a missing helper says that nothing was sent.
  The warning that moves may have been made stays through *Review Again*, reviews that fail, an
  activity switch and closing and opening the window. A review can retire it only if that
  review began after all retries of the set finished. Replies for a closed or superseded
  window retire only their own request. They never replace the answers in a newer review
  or send another command. If the review that follows a retry fails, the
  reviewed apps stay with the retry's answers, each *Not checked* and without choices, and the
  window says why it could not check where the apps are now (see *Review*): neither that
  nothing changed nor that the list is
  current.
  When KWin reaches its limit of 24 starts in a minute, each excess start gets a message
  asking the user to try again in a minute. Nothing is retried without the user pressing *Retry*.
- **Expiry and activity:** the review stops taking choices 3 s before KWin's 2 minutes end and
  offers *Review Again*. When the current activity changes, the shown review is dropped (its
  windows belong to the other activity) and an answer for it is ignored. The token and handles
  stay in the window's memory and the helper's arguments; nothing is logged. Other local users
  can read a process's arguments unless `/proc` is mounted with `hidepid`: the token and handles
  are opaque, expire with the review, and are of no use without this user's runtime directory
  and session bus, through which the helper reaches KWin.
- **Look:** the launcher's palette, type, focus ring and pills; slots are separated by hairlines,
  not cards. With touch input every target is at least 44 x 44 px; on a narrow screen the
  status moves under the app. When the list scrolls, it leaves the scroll bar (an overlay, 9 px)
  a gutter of its width plus 4 px, so no status, answer, choice or focus ring lies under it.
  The window uses the Plasma style's solid dialog background
  (`SolidBackground`): the standard one is 85 % opaque, and a white desktop behind a dark style
  took the muted text to 4.21:1 (Breeze Dark over white, measured in a guest).
- **Size:** the window is as tall as its content asks (at most the free area's height less 32 px;
  beyond that the list scrolls and the footer stays). When the header, list and actions cannot
  fit together, the whole page scrolls to keep the focused control visible. The free area
  (`main.qml`, `freeScreenArea()`) follows the live position and size of the selected
  output. It uses the part of the screen that panels leave free: the applet's
  `availableScreenRect` on its own screen and the shell's global work area on another.
  If Plasma has no matching rectangle yet, the review keeps the same insets as the applet.
  If that screen is gone, the review returns to the applet's own screen. Screen and panel changes
  move a shown review back into the available area. This
  places the review window only, never a set's apps. The main item's size and the limits the
  Dialog reads (`Layout.minimum*`/`maximum*`) come from `wantedWidth`/`wantedHeight`, which are
  computed from the content and never read back from the size the Dialog writes into the item
  (`QQuickItem::setSize()`, which bypasses bindings). On Wayland, libplasma 6.8.4 writes the
  window's previous size there while the content grows, and limits bound to the item's own height
  kept the window at the loading height on the first open. The real window is also kept within
  the limits the Dialog set from them (`keepWithinLimits()`, after each size or limit change,
  except in full screen): Qt Wayland (6.11.3, 6.12.1) applies a configure's size even below the
  window's minimum, and KWin's activation of a new window carries the size it was mapped with,
  so when Qt applies it after the review arrived, the window went back to the loading height and
  the Dialog, which resizes only when the content's size changes, left it there. KWin tiles and
  maximizes only resizable windows, and this one's limits make it of fixed size.
- **Verification:** `tests/commands.test.js` (crowded searches keep the primary rows and their
  order as before, with built-ins and pinned set, action and unsaved-set Quick Keys; review
  rows after the cap, one per saved set, the sixth included; the commands and their
  argv through a stand-in helper, strict review and retry parsing (an answer about other apps
  is a mismatch; a review without output by exit status), the helper's own lists of statuses,
  window states, retry outcomes and reasons and why KWin could not answer, each read by the
  parsers and each in words in `WorkspaceReview.qml`, the choice rules, the confirmation key);
  `tests/opening_test.py` (the
  deferred start, the window built on first use, no helper call by `main.qml`, the review left
  open after the launcher closes, a posture change, `expanded` and the sheet; the free area with a
  bottom, top, left or right panel, none known yet, another screen, tablet, that screen gone
  before or while the review is shown, and a panel moved while it is shown);
  `tests/views_test.py` (a stand-in `runExec`: read-only open, including a set whose ID is
  `constructor` without a false retry warning, keyboard, explicit choices, the
  confirmation, retry argv, partial and lost answers, the recheck, answers after the set was
  saved again (before the recheck and before *Retry*), *Review Again*, the recheck failing after
  a retry (no answer, unreadable), the warning after no answer or an answer about other apps
  kept through failed reviews, *Review Again* and opening again until a review arrives, why a
  review could not be made (each reason, never that nothing changed), a held window's reason
  and answer, each app's heading in the Tab order with its accessible name and scrolled into
  view (also with nothing to choose and after expiry), Escape or Close during a retry and opening
  again (another set, a review overtaking a move, two replies arriving in reverse order),
  the same set chosen again while its window is open
  (loading, retrying, ready: to the front, nothing asked again, only a ready review's
  confirmation taken back; after a failed review or an activity change: reviewed again), the
  warning about another set's retry (named, gone once this set's own review arrived), Review
  Again pressed from the keyboard keeping its focus ring, another set chosen during a retry,
  each row below the one before and each heading
  around its status and answer, the scroll bar clear of every row and heading (short and narrow
  screens,
  touch, large text), the window inside the free area with a bottom, top or left panel, a delayed
  launch, expiry, Escape and late answers, an activity switch through the private activity
  manager, 44 px touch targets, a narrow screen, large text and a dark colour scheme in their
  own processes with WCAG AA text, also as drawn: the window rendered over a white and a black
  desktop, text, text on a hovered row, boxes and the focus ring on its most common pixel; the
  window's height from a fresh window's first open through loading, the review and
  the confirmation row coming and going, on a short screen and in the cases above, each also after
  the Dialog's write of the previous height, emulated with its own slots; the real window given
  its loading height back after the review arrived (a small set, a list capped by a bottom panel,
  another width too, tablet, large text): back to its size, with its footer and first choice in
  it, in its place, no other command, the focus left on another window; full screen left alone;
  no token or handle in any text, accessible name or log line; six matching sets in the card and
  in a live tablet sheet: twelve rows, the keyboard to the last Open and review row and the
  hand-off row, each scrolled into view, Home, End, a click or tap, each row's
  accessible press action, nothing run by choosing a row). `PF_REVIEW_SHOTS=DIR`
  saves screenshots. On a host whose menu file is only `plasma-applications.menu`, Kicker's
  all-apps model in `views_test.py` needs `XDG_MENU_PREFIX=plasma-`, and a long
  `XDG_RUNTIME_DIR` breaks KIO's worker sockets, which stops the run at a modal error.
  The window's real KWin round trip is a VM scenario.
