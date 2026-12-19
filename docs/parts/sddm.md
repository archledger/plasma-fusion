<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# The SDDM login screen

Status: built, contract/behavior-tested and rendered under `sddm-greeter-qt6` in a container (the Login
board's look; see "Verification"); chosen and undone by `tools/system/greeter-apply.sh` and
`greeter-restore.sh` (tested on system trees, as root in a Fedora 44 container and on a real boot of
the Debian testing release VM, see "Verification"); the other release VMs are the next slice.
Source: [`packages/sddm-theme/`](../../packages/sddm-theme/).

Plasma Fusion styles plasma-login-manager through
[`tools/system/greeter-apply.sh`](../../tools/system/greeter-apply.sh); this part draws the same
Login board (`design/boards/Login.dc.html`) as an SDDM theme for the systems whose display manager
is SDDM - Ubuntu 26.10 and Debian testing, Arch where SDDM is chosen, and the NixOS module
(docs/parts/nixos.md). KDE neon's current image runs plasma-login-manager (2026-10-21).

## What SDDM gives a theme (verified against the source)

SDDM `docs/THEMING.md` and `src/greeter/` of sddm 0.21.0 (the version Fedora 44, Arch and Debian
ship): the greeter hosts the theme's `Main.qml` in a `QQuickView` sized to the screen
(`GreeterApp.cpp`: `SizeRootObjectToView`, per-screen geometry), so the root is an Item. The
context objects are `sddm`, `userModel`, `sessionModel`, `screenModel`, `keyboard`, `config`,
`primaryScreen` (`GreeterApp.cpp`'s `setContextProperty` block):

| Object | What the theme uses |
|---|---|
| `sddm` | `hostName`; `canPowerOff/canReboot/canSuspend/canHibernate/canHybridSleep`; `powerOff()/reboot()/suspend()/hibernate()`; `login(user, password, sessionIndex)`; `loginFailed()`, `loginSucceeded()`, `informationMessage()` (`GreeterProxy.h`) |
| `keyboard` | `capsLock`, `numLock`, `currentLayout`, `layouts` (`KeyboardModel.h`) - each a `KeyboardLayout` with `shortName`/`longName` (`KeyboardLayout.h`) |
| `userModel` | `name`, `realName`, `homeDir`, `icon`, `lastIndex`, `lastUser` (read in the delegates: the models are `QAbstractItemModel`) |
| `sessionModel` | `name`, `exec`, `comment`, `lastIndex` |
| `config` | this theme's `theme.conf` (`ThemeConfig`; `GreeterApp.cpp`) |
| `metadata.desktop` | `Type=sddm-theme`, `MainScript`, `TranslationsDirectory`, `ConfigFile`, `Theme-Id`; `QtVersion=6` chooses the Qt6 greeter |

The theme imports only `QtQuick 2.15`, `QtCore` and its own files: a login screen must survive
missing optional modules, and the versioned import also loads under a Qt5 greeter, where an
unversioned `import QtQuick` fails (sddm/sddm#1975 is that failure at a real login screen). The
two optional modules each live in one file the theme creates with `Qt.createComponent` and a
status check - `CircularMask.qml` (`QtQuick.Effects`) and `VirtualKeyboard.qml`
(`QtQuick.VirtualKeyboard`): without the module the component reports an error status and the
theme goes on without that piece, where a `Loader`'s URL would print a warning at every start.

### Qt's virtual keyboard

SDDM's default `[General] InputMethod=qtvirtualkeyboard` (`Configuration.h`; Debian keeps the
default, Ubuntu and KDE neon set it, Fedora and Arch ship it empty) starts the greeter with
`QT_IM_MODULE=qtvirtualkeyboard`. With no `InputPanel` in the scene, Qt opens a keyboard window of
its own over the lower half of the screen as soon as a text field has focus - at once, since the
password field starts focused - covering the user row, the session pill and the power buttons (seen
on a real boot, Debian testing, 2026-10-21). On an X11 greeter the theme puts `VirtualKeyboard.qml`
(an `InputPanel`) in its scene, which takes the keyboard over; it shows only after the board's
accessibility button (top right, next to the layout pill: "On-screen keyboard", a checkable button)
and while Qt's input method asks for a keyboard, along the bottom, with the sign-in card moved above
it. KDE's Breeze theme does the same with a footer button. When the keyboard goes (focus left the
text fields, or its own hide key) the button is off again, so a later focus opens nothing by itself.
The button is offered only once Qt's input method has asked for a keyboard: Qt's virtual keyboard
does at once (the password field starts focused), a greeter started with another input method
(`InputMethod=` empty, as Fedora and Arch ship it) never does. Qt allows one `InputPanel` per
application and SDDM gives each screen a view of its own, so only the primary screen's view has the
panel; a view that becomes primary creates it. A Wayland greeter's keyboard is the compositor's
(Fedora runs KWin with `--inputmethod plasma-keyboard`), so there the theme adds none.

### The avatar and HiDPI rendering

A user photo is cut to its disc by `MultiEffect`'s mask (`CircularMask.qml`). Rectangle's radius
rounds nothing of a child, this greeter's Canvas cannot draw an Image, and painting the photo's
square corners in the tile's fill fails because the tile is a disc: those corners lie on the
wallpaper and showed as a purple square on a real greeter (SDDM always provides a face icon, at
least its default face). Effects need the hardware scene graph; under the software one, or without
`QtQuick.Effects`, the photo is not drawn at all and the tile keeps its initial - never a square.

On HiDPI and fractional scales, `CircularImage.qml` binds `Image.sourceSize` to
`ceil(width * dpr) x ceil(height * dpr)` using the window's effective device pixel ratio
(`Palette.effectiveDpr`, preferring `Window.window.devicePixelRatio` over
`Screen.devicePixelRatio`), thin 1 px rings and outlines in `CircularImage.qml`, `PowerBar.qml`,
`LoginCard.qml` and `SessionPill.qml` use the device-pixel-snapped hairline (`Palette.hairline`,
matching `FusionMetrics.hairline`), and the `Canvas` icons in `Main.qml`, `LoginCard.qml` and
`PowerBar.qml` call `requestPaint()` on DPR changes so vector glyphs stay crisp across scales.

## The board, and where it stops

The screen is the Login board at 1440 x 900: the pre-blurred Dusk Ridge treatment
(`dusk-ridge-dark-login.png` - the generator bakes the board's blur 20 px at scale 1.08 with its
50 % veil), the clock and date at 32,28, the sign-in card centred at y 210 (the 112 px avatar, the
340 x 48 pill field with its show-password and sign-in buttons), the user row at y 600 with the
"Other user" tile, the session pill at 32 from the bottom left and the power buttons 32 from the
bottom right. Fonts: Space Grotesk and Manrope (the fonts part installs them system-wide).

Deviations from the board:

- the top right's Wi-Fi/battery pill is not drawn - SDDM exposes no network and no battery to
  themes; the accessibility button is drawn where Qt's virtual keyboard is available and opens it,
  the one accessibility aid a theme can offer (no accessibility service either);
- the row's "Use fingerprint" link is not offered - no biometric API (PAM may still unlock through
  its own stack); the slot carries the login's messages (`sddm.informationMessage`, `loginFailed`)
  and `keyboard.capsLock` draws the board's "Caps Lock is on";
- the power buttons appear only where the daemon allows them (`canSuspend`/`canReboot`/`canPowerOff`),
  so `sddm-greeter-qt6 --test-mode` renders without them (it reports every capability false). Each
  keeps the board's 52 px unless its label is more than 12 px wider: a label may reach 6 px into the
  18 px gap on each side, so a translation's longer labels ("Neu starten", "Herunterfahren") widen
  their buttons instead of running into each other, and English keeps the board's spacing (in
  Manrope, the theme's font, which the packages install for every user: `behavior_test.py` loads
  the repository's static font files first, as a build host has none of them - Debian's and
  Ubuntu's builds measured DejaVu Sans, whose wider "Shut down" made its button 60 px);
- the board's 12.5 px and 11.5 px labels are drawn at 13 px and 12 px (`font.pixelSize` is an int);
- with no users in `userModel` (a container, `--test-mode`) the card asks for a name, which the
  board shows as a user row.

## Install and check

    packages/sddm-theme/build.sh build/sddm        # stage the theme (byte-identical)
    sddm-greeter-qt6 --test-mode --theme build/sddm/plasmafusion

`packaging/install-tree.sh --sddm build/sddm/plasmafusion` (alongside its stage and Plymouth
arguments) installs it as `share/sddm/themes/plasmafusion`. Every channel passes the output root
to the builder and the resulting theme directory to the installer. NixOS sets the wallpaper to
`/run/current-system/sw/share/plasma-fusion/backgrounds/dusk-ridge-dark-login.png`, not `/usr/share`.
Installing the package changes no SDDM setting and neither the active display manager nor its
authentication settings. Choosing the theme is a separate root step (next section), or System
Settings' Login Screen (SDDM) page.

`sddm-greeter-qt6`'s flag is `--test-mode`; SDDM's theming document still says `--test`, which the
Qt6 greeter rejects.

## Choosing it: greeter-apply.sh and greeter-restore.sh

    sudo /usr/share/plasma-fusion/tools/system/greeter-apply.sh [--login-image login|dimmed|blurred]
    /usr/share/plasma-fusion/tools/system/greeter-apply.sh --check    # needs no root for SDDM
    sudo /usr/share/plasma-fusion/tools/system/greeter-restore.sh     # the look from before

The script takes SDDM when `display-manager.service` is `sddm.service` (`--greeter sddm` names it
anyway; without that alias it takes plasma-login-manager while its user exists, as before). SDDM
0.21 reads `/usr/lib/sddm/sddm.conf.d/*`, then `/etc/sddm.conf.d/*` (each directory sorted), then
`/etc/sddm.conf`, and the last value wins (`ConfigReader.cpp`). System Settings' Login Screen
(SDDM) page (sddm-kcm) keeps its choices in `/etc/sddm.conf.d/kde_settings.conf` and removes the
same keys from `/etc/sddm.conf`, which would override them. greeter-apply.sh makes the same choice
in the same places:

| File | Change |
|---|---|
| `/etc/sddm.conf.d/kde_settings.conf` | `[Theme] Current=plasmafusion` and `CursorTheme=PlasmaFusion-cursors` (with kwriteconfig6, as the page writes it; created 0644 when missing) |
| `/etc/sddm.conf.d/plasma-fusion-hidpi.conf` | `[X11] EnableHiDPI=true` and `[Wayland] EnableHiDPI=true` (dedicated HiDPI drop-in; sets no `[Theme]` keys so System Settings stays in charge of theme choice; created 0644, backed up and removed or restored by `greeter-restore.sh`) |
| `/etc/sddm.conf` | the lines SDDM reads as those two `[Theme]` keys removed; every other line, the mode, the owner and the group stay as they are |
| `<ThemeDir>/plasmafusion/theme.conf.user` | `[General] background`, with `--login-image dimmed` or `blurred` or when the file exists (SDDM reads it over `theme.conf`; the page keeps a theme's wallpaper there) |

The planned theme drop-in of its own (`/etc/sddm.conf.d/plasma-fusion.conf`) was dropped for
`[Theme]` keys: it sorts after `kde_settings.conf` and would silently override every theme chosen
on the page later. In the page's own file, the page shows Plasma Fusion as the chosen theme and
can choose another again; `plasma-fusion-hidpi.conf` carries only `[X11]`/`[Wayland] EnableHiDPI`.

Before anything changes, the values SDDM would then read are worked out in its order and with its
parser (everything from the first `#` on a line is a comment, the last assignment wins); a file
read later that would still choose another theme or cursor stops the run with nothing changed. So
does another drop-in that sets them where SDDM's `QDir::LocaleAware` listing could order it against
`kde_settings.conf` differently from byte order: glibc's collations ignore punctuation at first,
ICU's weigh it, and case and letters beyond ASCII differ too, so only names that first differ from
`kde_settings.conf` in a lower-case ASCII letter or digit (or extend it) have a known place. Two
drop-ins that set different themes or cursors stop it too where the one SDDM would read last could
change places with the other (`zA.conf` and `za.conf`: bytes put `za.conf` last, glibc's
collations `zA.conf`). Two drop-ins of one directory that set different `[Theme] ThemeDir` values
in such an order stop it as well: the theme, and its `theme.conf.user`, would be checked in a tree SDDM may not use. So does a
`ThemeDir=` set to nothing, which SDDM does not read as its default directory, or to a relative path,
which SDDM resolves from its own working directory, not the caller's. The
run also stops when the theme cannot be read by SDDM's greeter user (the greeter runs as `sddm`,
not root; as root the check runs as that user with `setpriv`, or without it - a minimal Fedora has
`util-linux-core` only, no `setpriv` or `runuser` - with coreutils' `chroot --userspec` onto `/`,
both with that user's groups, so the kernel decides: the directories above the tree, links inside it
and the way to their targets, ACLs; run from `/`, since `find` returns to its starting directory and
`sudo` keeps the caller's, a 0700 home that user cannot enter), when the theme or SDDM's Qt 6 greeter (`/usr/bin/sddm-greeter-qt6`: the theme says
`QtVersion=6`, and without that greeter SDDM shows its own theme) is missing, when the theme's
directory is writable by anyone but root or one of the three files is a link (root would copy what
it points to, and the rename would replace a link managed elsewhere), on NixOS
(`programs.plasma-fusion.sddm` instead: nixos.md) and with `--output` or `--display-from`
(plasma-login-manager's), and - before anything changes - when a wallpaper variant needs
`theme.conf.user` in a theme tree that cannot be written (a read-only `/usr`); that file is also
written first, so a failure there leaves `/etc` as it was. A run that would change nothing makes no
backup. Configuration directories that are links to directories are read through, as SDDM's `QDir`
lists them.

The backup is `/var/lib/plasma-fusion/greeter-backup-<UTC>/` (0700), as for plasma-login-manager:
the three files present or absent (`manifest`), `info` with `greeter=sddm`, the theme, its directory
(`theme_dir`, and `theme_real` with links resolved), cursors and wallpaper the run wrote and `before=plasma-fusion|other` (`plasma-fusion` when any value the run
writes was in effect already - the theme, the cursors or one of its wallpapers - so restore goes back
past it), and `<file>.applied`, what it wrote, saved before the file is replaced so that a run killed
in between is still undone.
greeter-restore.sh undoes the runs newest first; without a named backup, SDDM's runs and
plasma-login-manager's are separate chains (they change different files), each back to its own
newest backup from before Plasma Fusion. A file goes back byte for byte while it is still what the
run wrote; otherwise key by key, and a key only while `kde_settings.conf` still has the run's value
as SDDM's parser reads it (a comment added after it changes nothing; KConfig would read it as part
of the value):
a theme chosen on the page since is kept, and `/etc/sddm.conf` gets back only the lines of keys that
are still the run's choice in effect - `kde_settings.conf` still the file that decides them across
SDDM's whole chain (its old theme line, read last, would override a choice made since on the page or
in a later drop-in; a drop-in whose order against `kde_settings.conf` depends on the locale counts as
possibly later), all of a key's lines
in their order (the last still wins), into a copy of itself so its mode and owner stay. A file put
back byte for byte gets its saved mode, owner and group (a `theme.conf.user` SDDM's group reads stays
so). A backup without its manifest and info - a run that stopped before it changed anything - is
passed over with a note instead of blocking every later restore. A saved
explicit empty value (`Current=`, which hides a vendor file's theme) comes back as such, not as a
missing key. A link found where the run wrote a file, or a file removed since, is left that way; a
link in `kde_settings.conf`'s place is a newer choice whatever it reads as, so `/etc/sddm.conf`'s
old lines do not come back over it. With `ThemeDir` pointed elsewhere since the run - another path,
or the same path leading elsewhere because a link in it was retargeted (#102) - its
`Current=plasmafusion` names that tree's theme - the administrator's choice - and stays (the
cursors still go back). A theme that is gone while its path still leads where it did names no other
theme: the run is undone.
`--dry-run` makes SDDM's undo on a copy of the three files, so each run's step sees what the newer
ones would leave and the preview is the real restore's. `--greeter sddm` (or `plasmalogin`) undoes
only that greeter's runs; the installer's uninstall uses
it for the greeter that uses Plasma Fusion now (for SDDM: the theme or cursors still chosen in
`kde_settings.conf`, or a `theme.conf.user`, and a backup to undo it with), so a run undone before
and the other greeter's later settings are left alone. Nothing is restarted; SDDM reads the change
the next time its greeter starts.

`plasma-fusion status` prints `login screen (SDDM): Plasma Fusion` or `another theme` from
`greeter-apply.sh --check`, which needs no root here (SDDM's configuration is normally readable by
every user). Without `--login-image` the check counts any of the three wallpapers. It exits 2,
"cannot tell", when a file it cannot read (a root-only `/etc/sddm.conf`, or a theme file such as
`theme.conf.user` readable by SDDM's group only: whether the greeter can read it is then unknown
too), a configuration directory it cannot list or a drop-in of unknown order could decide, and status then names the check to run as root. On NixOS (`/etc/NIXOS`, and
`/etc/sddm.conf.d/00-nixos.conf` while the sddm module is on) the check reads the module's choice
and the system profile's greeter, with the KConfig tools from the system profile too (they are not
in `/usr/bin` there), and status names `programs.plasma-fusion.sddm` instead of the script. The login check (gate.md) gets no SDDM row: it switches per-user parts around Plasma
updates, while the greeter is system-wide, needs root to change and uses only QtQuick, QtCore and
SDDM 0.21's theme API.

What the distributions set (containers, 2026-10-21): Fedora 44 `Current=01-breeze-fedora` and
`CursorTheme=breeze_cursors` in `/usr/lib/sddm/sddm.conf.d/kde_settings.conf`, Arch an empty
`Current=` in `/usr/lib/sddm/sddm.conf.d/default.conf`, Debian testing no file (its
`03_use_debian_theme.diff` makes `debian-theme` the built-in default), Ubuntu 26.10 a file of its
theme package in `/usr/lib/sddm/sddm.conf.d/`. None sets the theme under `/etc`, so
`kde_settings.conf` decides on all of them.

## Tests

- `packages/sddm-theme/tests/contract_test.py` (CI, `tools/build.d/91-sddm.sh`): the metadata and
  `theme.conf` contract, every shipped file, the dependency-free QML (imports checked), a QML
  parse (`qmllint` when present), two builds byte-identical, and the actual builder call from
  every channel produces the installer's expected directory and NixOS wallpaper path.
  The suite also checks the Debian-family build dependencies against the behavior test's
  imported PySide6 modules; these distributions split QtCore/QtGui/QtQml/QtQuick/QtTest into
  separate packages and need `qml6-module-qtquick` for the theme's QML import.
- `QT_QPA_PLATFORM=offscreen python3 packages/sddm-theme/tests/behavior_test.py` (CI through the
  same build part): the staged `Main.qml` in a real `QQuickView`, SDDM-shaped model/proxy stand-ins
  and Qt key events. Tab reaches the layout, session, power and reveal buttons; Left/Right move
  account focus and Return/Space choose; session arrows, activation and Escape return focus to
  the pill. Other user has a visible Username prompt. Account changes and failed logins clear the
  password; undo/redo shortcuts cannot recover deleted input, including while it is revealed
  (the same policy as the lock-screen PasswordField). Power/authentication dispatch is recorded
  only by the stand-ins, never a daemon. QML warnings fail the suite.
  The empty password prompt remains visible on initial focus; explicit clears reset reveal as
  well as input. Twenty-account and long-name fixtures exercise the bounded, clipped horizontal
  account viewport, focus-following scroll, pointer dragging and a narrow screen. Captions elide
  within the avatar width while each account's accessible name stays complete; the card's full
  name is bounded by the card too.
  A sixteen-session fixture on a 480 px-high screen checks the vertically bounded session menu,
  focus-following scroll, pointer dragging and a long selected session name. Account, layout,
  session and daemon-provided text uses `Text.PlainText`, so HTML-like names are displayed
  literally. `loginFailed()` carries no reason: the theme reports "Login failed", not a guessed
  password diagnosis.
  Short-screen card/account positions also keep both groups clear of each other and the footer;
  normal-height layouts keep the board's y positions (210 and 600 at 900 px high).
  Password input requests the lock screen's sensitive/nonpredictive IME hints even while revealed;
  `clear()` resets both committed text and preedit composition. A protected field has a static,
  non-secret accessibility description (Qt 6.11.2 suppresses its attached name).
  Account selection clears the previous account's authentication feedback. Missing or invalid
  photo sources fall back to the account initial until the image reaches `Image.Ready` and the mask
  draws it (see "The avatar").
  Narrow footer layouts reserve a gap for the power buttons, and the open session menu stays
  above the entire footer rather than just above the shorter session pill.
  Model reset invalidates the selected session until delegates are rebuilt; the initial remembered
  session is honored, resets fall back to the first available entry, data changes refresh the label,
  and an empty model blocks login with "No sessions available". The live Repeater count is used
  rather than SDDM 0.21's `CONSTANT` count property.
  Full authentication instructions wrap, including unbroken text, and a bounded `MessageView`
  grows within the remaining card space. Overflow remains reachable by Tab, arrows and Page
  Up/Down (Home/End also work); long instructions, caps lock and Other user are covered together
  at 480 px height without covering account/footer controls. No elision discards the instruction.
  Every custom `Accessible.Button` handles the accessibility Press action as well as keys and
  pointer input; the suite invokes the real `QAccessible` action for layout, reveal, sign-in,
  sessions, accounts, Other user and all power controls.
  The username field disables automatic IME capitalization, the keyboard control announces the
  selected layout as its accessible description, and the reveal toggle exposes its checkable and
  checked state. Submitting an empty Other-user name reports "Enter a username", clears the
  stale password and refocuses the username field instead of appearing to do nothing.
  `theme.conf` sets `needsFullUserModel=false`: SDDM 0.21 otherwise walks the complete passwd
  directory (including large NSS directories). Other user covers accounts beyond the limited
  model, and the remembered account remains available as SDDM adds it explicitly.
  The account tiles and Other user expose `Accessible.selected`. An account whose SDDM
  `needsPassword` role is false hides the password input, shows "No password required" beside
  its sign-in control, and submits an empty password; switching back to a password account
  restores the field. `metadata.desktop` carries CC0 for its own data while its `License` field
  still names the theme code's GPL-2.0-or-later.
  Session choices also expose their selected state. Account tiles whose real names collide add
  the login name to both the accessible name and the card identity; the 56 px tile caption shows
  the short login name itself so the distinguishing text is not elided away. Both credential
  fields are explicit Tab stops, so keyboard traversal returns to them after the layout, session
  and power controls. A failed Other-user login returns focus to the password field rather than
  the still-valid username.
  `theme.conf.in` is CC0 like other project metadata and configuration input; Debian's
  machine-readable copyright groups it with `metadata.desktop` under CC0.
  The staged theme gives every file a content-derived mtime within a bounded epoch. Qt's
  persistent QML cache keys on source time, so a single fixed date could make an upgraded Arch
  or NixOS system keep the previous compiled theme; identical content still yields identical
  bytes and times.
  Submitting captures the credential, clears and re-masks the field immediately, then holds one
  pending request: the card, account strip and session chooser stay blocked, with "Signing in…",
  until `loginFailed` or `loginSucceeded`. A slow PAM response cannot be resubmitted or have its
  displayed account/session changed underneath it. Every way of opening the session chooser,
  including Up/Down, shares the same guard. With no listed accounts, the fallback selects Other
  user through the normal activation path, so its prompt, selection ring and accessible state
  agree.
  SDDM gives each screen its own QQuickView/QML engine (and activates only the primary view), so
  per-view QML state cannot coordinate a login across screens. Only the current primary view
  accepts input; a secondary screen shows the same board but cannot start a competing
  authentication. `primaryScreen` is only a creation-time snapshot, so the theme polls
  `screenModel.primary` (a live getter) once a second; SDDM 0.21 never emits that model's
  `primaryChanged`, and the snapshot remains the fallback. If the primary monitor moves, the new
  view becomes interactive instead of every screen staying locked.
  The pending request itself is shared across those engines through a small `QtCore.Settings` file
  at `StandardPaths.GenericConfigLocation/plasmafusion-auth.ini`. Its category is keyed by the
  greeter's random `--socket` name (`sddm-<display>-<random>`, from `SocketServer.cpp`), so the
  screen engines of one greeter share it while another seat's greeter cannot. The submitting view
  stores its token, every live screen renews a heartbeat once a second, and a newly primary view
  cannot submit until the daemon result clears it. A surviving screen keeps renewing after the
  submitting screen's view is removed; the lock is reclaimed only when every view of that greeter
  is gone, and a restarted greeter starts with a new socket category. `QSettings::sync()` reloads
  changes made by another engine; the daemon still serializes the actual authentication, so a
  read-then-write race cannot start two PAM conversations. `QtCore` is a core Qt module (the Debian
  package declares `qml6-module-qtcore`); the theme imports only QtQuick, QtCore and its own files (and the two optional modules, each
  in its own file). A view that loses primary clears and
  re-masks the password and clears the typed Other-user name. An empty user model initializes
  Other user at load and on promotion, independently of input gating, so a view created secondary
  shows the correct prompt and accessible selection when it becomes primary. The pending lock is
  held until `loginFailed` or `loginSucceeded`; no local timer releases it, because SDDM neither
  answers nor cancels a request that is still running. While a request is pending, a
  `sessionModel` reset (SDDM watches the session directories) does not clear or resync the
  displayed session; the proxy already copied the submitted index into the login message, so the
  submitted label stays until the result and the deferred resync then adopts the rebuilt model.
  The keyboard-layout control follows the same input and pending guards.
  Selecting a listed account clears any previously typed Other-user name (including its IME
  composition); a failed login for that same Other-user identity keeps it. The password input
  fills its 48 px pill, so a click anywhere in the field row focuses it.
- `tests/avatar_test.py` (the same CI build part, software scene graph; and the build workflow
  under Xvfb with Mesa's llvmpipe, `PF_AVATAR_GL=1`): the staged avatar inside a disc on a dark
  wallpaper stand-in, as the card and the tiles show it. Nothing may be drawn outside the disc,
  with or without a photo; on OpenGL the photo shows inside it through the mask, in software it is
  not drawn and `ready` stays false. Against the corner-painting component the outside-the-disc
  check fails on both. The OpenGL run uses Qt's basic render loop: with the threaded one, the render
  thread destroying a removed mask's layer meets PySide6's destruction hook waiting for Python's
  GIL, which the test's thread holds while it waits for that sync - a harness deadlock (gdb), not
  a greeter's (a C++ program).
- `behavior_test.py` with stand-ins for `QtQuick.VirtualKeyboard` first on the import path (one
  with `InputPanel`, one without): a focused field alone does not open the keyboard; the
  "On-screen keyboard" button (accessibility action and Space) opens it along the bottom, moves
  the card above it with a credential field keeping the focus, reports its checked state and
  closes it again; the button waits for the input method's first request, is off again when the
  keyboard goes (a later focus does not reopen it), and a secondary screen's view has no panel
  until it becomes primary; without the module the theme loads with no keyboard, no button and no
  warning. On the offscreen (software) scene graph a loaded card photo keeps the initial.
- The repository's QML checks (motion, a11y, id scope) cover the theme's files like every other
  part; the a11y check found the theme's ten unnamed interactive items before the first commit.
- `tools/system/tests/greeter-sddm-unit.sh` (CI, the build workflow): greeter-apply.sh's SDDM mode
  and greeter-restore.sh on system trees in a temporary directory (`PF_GREETER_ROOT`, which both
  scripts refuse for root; started as root, the suite runs itself as nobody). The vendor file's
  theme, the dry run, the written keys and mode, no backup for a run that changes nothing, the
  wallpaper variants, three runs undone back to the original `/etc`, `/etc/sddm.conf` losing
  exactly its two lines and getting them back, a theme chosen on the page after a run kept by the
  undo, a drop-in read later stopping the run, the refusals (no Qt 6 greeter, no theme, a link as
  `theme.conf.user` or `/etc/sddm.conf`, NixOS, `--output`, `--display-from`), the mode from
  `display-manager.service`, and `plasma-fusion status`'s row. From the first review: the key-wise
  restore keeps a 0600 `/etc/sddm.conf` private, a file removed since the run stays removed, a newer
  plasma-login-manager backup does not hide the SDDM chain, an unreadable file and a drop-in of
  locale-dependent order make `--check` exit 2, the NixOS module's choice is checked and reported,
  and any of the three wallpapers counts without `--login-image`. From the second: a directory it
  cannot list makes `--check` exit 2, several old lines of a key come back in their order, a saved
  `Current=` comes back empty instead of removed, and `--greeter` limits the restore to one greeter.
  From the third: an inline comment after the run's value does not hide it from the undo,
  `--dry-run` previews every step of a chain as the real restore makes it, and drop-ins with
  different `ThemeDir` values in a locale-dependent order stop `apply` and make `--check` exit 2.
  From the fourth: a theme chosen since in a later drop-in stays in effect after restore, an
  unreadable `theme.conf.user` makes `--check` exit 2, an empty `ThemeDir=` stops `apply` and is
  named by `--check`, NixOS's check uses the system profile's KConfig tools, and the installer
  reads `kde_settings.conf` with comments cut off as SDDM does. From the fifth: restore treats a
  drop-in of locale-dependent order as possibly read after `kde_settings.conf`, and uninstall names
  the files that still choose the theme by other means (SDDM then shows its built-in theme). From
  the sixth: when the theme was chosen by hand before the first run, the default restore undoes
  every run back to that hand-made state instead of refusing (which stopped the uninstall). From
  the seventh: a relative `ThemeDir` stops `apply` and is named by `--check`, an incomplete backup
  no longer blocks restore, and a file put back keeps its saved owner and group (checked as root in
  the Fedora 44 container: `root:sddm` 0640 back after apply and restore). From the eighth: a
  wallpaper variant on a read-only theme tree stops before `/etc` changes, a run that finds an
  earlier run's cursors counts as already on Plasma Fusion (restore undoes both), and a linked
  configuration directory is read through. From the ninth: what a run writes is recorded before the
  file is replaced (a run killed in between is still undone), and a theme the greeter's user cannot
  read stops `apply` and shows in a root `--check` (checked as root in the Fedora 44 container).
  Follow-up (#100): two drop-ins read after `kde_settings.conf` with different themes in a
  locale-dependent order make `--check` exit 2 and stop `apply`, an unprivileged check of a theme
  file it cannot read exits 2, restore keeps `Current` when `ThemeDir` points elsewhere since, and a
  linked `kde_settings.conf` keeps its choice over `/etc/sddm.conf`'s old line, a `ThemeDir` link
  retargeted after the run keeps `Current` (#102: the backup's `theme_real`), and a `ThemeDir`
  drop-in whose order against `kde_settings.conf` depends on the locale counts as unchanged when
  `kde_settings.conf` does not set `ThemeDir` (only files that set a key decide it).
- `tools/system/tests/greeter-sddm-root.sh` (CI, the build workflow's `sddm-root` job; it refuses
  to run outside a container or `PF_DISPOSABLE_SYSTEM=1`): the same scripts as root on the
  container's own files with Fedora 44's sddm package, each run from a directory only root may
  enter, as `sudo` from a 0700 home leaves it (the release VMs' SDDM lane found every apply refused
  that way, 2026-10-21) - apply and restore leave the system's files
  as they were, `kde_settings.conf` and `theme.conf.user` are written `root:root` 0644, a
  `root:sddm` 0640 `/etc/sddm.conf` keeps its owner, group and mode through apply and restore, a
  `root:sddm` 0640 `theme.conf.user` gets them back, a theme tree only root can read is refused
  (with `setpriv` and without it), as is one below a directory `sddm` cannot pass (a `ThemeDir`
  under a 0700 `/srv/private`, directly or through a link to it, and a theme file linked to one
  there), while one readable for SDDM's group is taken, an unprivileged
  check of it exits 2, and a theme tree others can write to is refused.
- The release VMs' SDDM lane (`tools/tests/release-vm/sddmtest.sh`, docs/parts/release-tests.md;
  not CI: it needs QEMU with KVM and the provisioned systems), on real boots of Debian testing,
  Ubuntu 26.10, Arch and Fedora 44 with the candidate's packages from the installer: SDDM made the
  display manager, the system's own greeter; `greeter-apply.sh` and a reboot - SDDM loads
  `/usr/share/sddm/themes/plasmafusion`, no greeter message names the theme's files, the screen
  matches the Login board where it shows its background (`greeter-compare.py`, four regions within
  4/255), and the password typed into it starts a Plasma session from SDDM; the installer's
  uninstall and a reboot to the system's own theme again; no crash. Its stand-in run
  (`test-sddmtest.py`, CI) checks every gate fails the run.
- `tools/tests/installer/run.sh`: uninstall runs `greeter-restore.sh --greeter sddm` while
  `kde_settings.conf` still chooses Plasma Fusion and an SDDM backup exists, before the packages go,
  and nothing for a backup of a run undone since; plasma-login-manager is restored with
  `--greeter plasmalogin` where SDDM backups exist; SDDM's Qt 6 greeter gets the login screen step
  offered.

### Live upstream references for the safety and lifecycle rules

- [Qt 6.11.2 TextInput implementation](https://raw.githubusercontent.com/qt/qtdeclarative/v6.11.2/src/quick/items/qquicktextinput.cpp):
  masked modes already add sensitive hints; explicit flags preserve them when reveal selects Normal.
- [TextInput.clear()](https://doc.qt.io/qt-6/qml-qtquick-textinput.html#clear-method): use it instead of
  assigning empty text, because it also resets partial input from the IME.
- [Qt 6.11.2 accessibility implementation](https://raw.githubusercontent.com/qt/qtdeclarative/v6.11.2/src/quick/items/qquickaccessibleattached_p.h):
  `name()` returns empty for `passwordEdit`; the field retains a static description, and tests use
  its stable object name rather than dropping protected semantics to recover a label.
- [SDDM 0.21 SessionModel.cpp](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/greeter/SessionModel.cpp)
  and [header](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/greeter/SessionModel.h): directory
  changes reset the model, while `count` and `lastIndex` are declared `CONSTANT`.
- [Qt model-reset contract](https://doc.qt.io/qt-6/qabstractitemmodel.html#modelReset): previously read
  counts, indexes and role data are invalid after reset.
- [Text wrapping](https://doc.qt.io/qt-6/qml-qtquick-text.html#wrapMode-prop): `Text.Wrap` prefers word
  boundaries but also wraps overlong words, unlike `WordWrap` alone.
- [Image loading status](https://doc.qt.io/qt-6/qml-qtquick-image.html#status-prop): a nonempty URL
  does not imply a loaded photo; the initial remains available during Loading or Error.
- [Accessible press action](https://doc.qt.io/qt-6/qml-qtquick-accessible.html#pressAction-signal):
  `Accessible.Button` alone does not activate a custom item from a screen reader; every such
  control defines `Accessible.onPressAction`, and tests invoke that real Qt action.
- [SDDM GreeterApp partitioning](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/greeter/GreeterApp.cpp):
  `needsFullUserModel` defaults to true and rebuilds the model around the theme's choice; the
  Qt6 parser defines `test-mode`, not `test`.
- [SDDM UserModel enumeration](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/greeter/UserModel.cpp):
  without all users it stops at the avatar threshold and explicitly adds the remembered account.
  The model's `needsPassword` role comes from `UserModel.h`; the reference theme passes it to
  its account presentation, which is why a passwordless account has no password field.
- [SDDM reference theme](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/greeter/theme/Main.qml):
  `showPassword: model.needsPassword` and `sddm.login(model.name, password, sessionIndex)`.
  Our equivalent keeps a visible sign-in control and sends the empty password.
- [SDDM GreeterProxy](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/greeter/GreeterProxy.h):
  `login()` is asynchronous and results arrive as `loginFailed`/`loginSucceeded`; the theme holds
  one pending request until one of those signals and clears the submitted credential meanwhile.
- [SDDM per-screen views](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/greeter/GreeterApp.cpp):
  `addViewForScreen()` creates a separate `QQuickView` (own engine) per screen, shares the proxy
  and models, and activates only the primary view. Its `primaryScreenChanged` handler only
  re-activates; the `primaryScreen` context value is set once at view creation.
- [SDDM ScreenModel](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/greeter/ScreenModel.h):
  `primary` is a live property (0 for this view's screen, -1 otherwise). SDDM 0.21 declares
  `primaryChanged` but never emits it, so the theme polls the getter instead of binding to it.
- [SDDM Display authentication](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/daemon/Display.cpp):
  `startAuth` returns false with only a warning when another authentication is active; there is no
  immediate greeter reply. The theme therefore never unlocks a pending request locally; the shared
  lock and the daemon's serialization bound the handoff case.
- [SDDM Greeter launcher](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/daemon/Greeter.cpp)
  and [SocketServer](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/daemon/SocketServer.cpp):
  the greeter receives `--socket` with a per-greeter name (`sddm-<display>-<random>`), used as the
  shared lock's category so seats stay independent.
- [Qt Settings QML type](https://doc.qt.io/qt-6/qml-qtcore-settings.html) and
  [QSettings::sync()](https://doc.qt.io/qt-6/qsettings.html#sync): `Settings` (QtCore, since 6.5)
  persists the shared lock, and `sync()` reloads settings changed by another engine as well as
  writing changes. [StandardPaths](https://doc.qt.io/qt-6/qml-qtcore-standardpaths.html) supplies
  `GenericConfigLocation` for the theme's own file.
- [SDDM SessionModel](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/greeter/SessionModel.cpp)
  and [GreeterProxy](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/greeter/GreeterProxy.cpp):
  the model resets when the session directories change, while the proxy has already copied the
  submitted indexed session into the login message. The theme keeps the submitted label visible
  across that reset and resyncs after the result.
- [Accessible selection](https://doc.qt.io/qt-6/qml-qtquick-accessible.html#selected-prop): the
  remembered and currently chosen account, Other user and the chosen session expose their
  selected state.
- [Tab focus](https://doc.qt.io/qt-6/qml-qtquick-item.html#activeFocusOnTab-prop): `activeFocusOnTab`
  defaults to false; both raw TextInput credential fields opt in so they remain in the cycle.
- [Qt QML disk cache](https://doc.qt.io/qt-6/qmldiskcache.html): a compiled unit is only reused
  while the original source is unchanged; timestamp-based validation means one constant mtime
  can keep an older theme after an upgrade. The NixOS report
  [nixpkgs#541178](https://github.com/nixos/nixpkgs/issues/541178) describes exactly this stale
  SDDM greeter cache, so the staged files get content-derived times.
- [MultiEffect](https://doc.qt.io/qt-6/qml-qtquick-effects-multieffect.html): `maskEnabled` with a
  layered `maskSource` cuts the photo to the disc; Qt 6.11 has no rounded-clip item, and Breeze's
  own avatar uses a compiled shader the theme's build has no compiler for.
- [Qt Virtual Keyboard's InputPanel](https://doc.qt.io/qt-6/qml-qtquick-virtualkeyboard-inputpanel.html)
  and KDE's Breeze login theme ([VirtualKeyboard.qml](https://invent.kde.org/plasma/plasma-workspace/-/raw/v6.7.5/lookandfeel/components/VirtualKeyboard.qml),
  [VirtualKeyboardLoader.qml](https://invent.kde.org/plasma/plasma-workspace/-/raw/v6.7.5/lookandfeel/components/VirtualKeyboardLoader.qml)):
  an `InputPanel` in the scene takes Qt's keyboard over; Breeze shows it only after its virtual
  keyboard button (`active: activated && InputMethod.visible`) and moves its content above it.
- [SDDM Configuration.h](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/common/Configuration.h)
  and [Greeter.cpp](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/daemon/Greeter.cpp):
  `InputMethod` defaults to `qtvirtualkeyboard` and becomes the greeter's `QT_IM_MODULE`.
- [Flickable](https://doc.qt.io/qt-6/qml-qtquick-flickable.html) and
  [Keys](https://doc.qt.io/qt-6/qml-qtquick-keys.html): the message's measured content height, clipped
  viewport and keyboard paging stay in core QtQuick; no optional controls module is required.

- SDDM 0.21 configuration: [ConfigReader.cpp](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/common/ConfigReader.cpp)
  (the file order and the parser), [Configuration.h](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/common/Configuration.h)
  (`[Theme]` keys), [ThemeConfig.cpp](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/common/ThemeConfig.cpp)
  (`theme.conf.user` over `theme.conf`), [Display.cpp](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/daemon/Display.cpp)
  (a missing theme falls back to the built-in one) and [Greeter.cpp](https://raw.githubusercontent.com/sddm/sddm/v0.21.0/src/daemon/Greeter.cpp)
  (`sddm-greeter-qt6` for `QtVersion=6`).
- System Settings' page, sddm-kcm 6.8.1: [sddmkcm.cpp](https://invent.kde.org/plasma/sddm-kcm/-/raw/v6.8.1/src/sddmkcm.cpp)
  (`kde_settings.conf` and `theme.conf.user`) and [sddmauthhelper.cpp](https://invent.kde.org/plasma/sddm-kcm/-/raw/v6.8.1/sddmauthhelper.cpp)
  (the same keys removed from `/etc/sddm.conf`; a new file made 0644).
- NixOS: nixpkgs' [sddm.nix](https://github.com/NixOS/nixpkgs/blob/nixos-unstable/nixos/modules/services/display-managers/sddm.nix)
  (`theme`, `settings`, the generated `/etc/sddm.conf.d/00-nixos.conf`) and
  [plasma6.nix](https://github.com/NixOS/nixpkgs/blob/nixos-unstable/nixos/modules/services/desktop-managers/plasma6.nix)
  (`theme = mkDefault "breeze"`).

The current generic Qt reference identifies itself as 6.12.0. These longstanding APIs are checked
against the version-pinned 6.11.2 source and the actual 6.11.1/6.11.2 runtimes; no 6.12-only API is
used. IME hints are requests to the input-method implementation, not a claim about a particular
IME's dictionary storage. Tests use synthetic composition, never real credentials or a PAM stack.
Pointer clicks on `UserSwitcher.qml`'s user and "Other user" tiles go through qualified
`userTile.switchTo()` / `otherTile.switchToOther()` calls, `LoginCard.qml`'s password `TextInput`
sets `TextInput.AlignVCenter`, `metadata.desktop` sets `TranslationsDirectory=translations`,
`build.sh` compiles any `translations/*.ts` catalogs into `translations/*.qm` via Qt's `lrelease`,
and `Main.qml`'s clock date uses `Qt.locale().toString()` with `dateFormatWithoutYear(Qt.locale())`
so weekday and month names follow non-English locales.

## Verification

2026-10-20, the theme rendered under `sddm-greeter-qt6 --test-mode` in a throw-away Fedora 44
container with Xvfb at 1440 x 900 (no display manager touched any machine): the Login board's
composition and palette (the avatar, the pill field, the user row, the session pill, the clock),
the greeter's log empty. Mean RGB against `design/previews/Login.webp` (the board render, scaled
2:1): mid-left delta 0.0-0.3, the sun region 0.3-1.1, the far right 1.0 - the same "within 1/255"
band the plasma-login-manager preview reached (system.md); the top and bottom bands differ where
the board has its mock text and the power buttons the test mode does not report.

2026-10-21, greeter-apply.sh's SDDM mode as root in a throw-away Fedora 44 container with
sddm 0.21.0-13.fc44, sddm-kcm 6.7.5 and kf6-kconfig 6.31.0 (no display manager started):
`--check` as nobody named Fedora's `01-breeze-fedora` from `/usr/lib/sddm/sddm.conf.d/kde_settings.conf`;
`--login-image blurred` wrote `/etc/sddm.conf.d/kde_settings.conf` and `theme.conf.user`, root's
and 0644, with a 0700 backup, and `--check` then exited 0; greeter-restore.sh removed both, left
`/etc/sddm.conf` byte for byte as before and Fedora's theme was chosen again; a theme directory
others can write to was refused; the unit suite, started as root as in CI, passed as nobody.

2026-10-21, the theme on a real boot in the release harness's Debian testing VM (sddm
0.21.0+git20260819, Xorg greeter, `InputMethod` at SDDM's default `qtvirtualkeyboard`, Qt 6.11.2 with
`qml6-module-qtquick-effects` and `qml6-module-qtquick-virtualkeyboard`), chosen by greeter-apply.sh:
the first boot showed Qt's keyboard window over the lower half of the screen and the card's photo
as a purple square. With `CircularMask.qml` and `VirtualKeyboard.qml` the whole board shows - round
photos on the card and the tiles, no keyboard until the accessibility button (reached with
Shift+Tab, opened with Space) puts Qt's keyboard along the bottom with the card above it; the
button closes it again. Choosing "Other user" (the photo removed, its mask destroyed, on the
greeter's threaded render loop) shows the prompt and takes typed text.
Before that run, the same VM checked the apply and restore at boot: SDDM loaded
`/usr/share/sddm/themes/plasmafusion/theme.conf` and started `sddm-greeter-qt6 --theme` with it, the
test user's password typed into the theme's field started a Plasma Wayland session, and after
greeter-restore.sh and a reboot SDDM loaded Debian's `debian-theme` again.

2026-10-21, the release VMs' SDDM lane (`sddmtest.sh`) on `548c9ee`, the packages from the installer:
Debian testing (Plasma 6.7.4), Ubuntu 26.10 (6.7.5) and Arch (6.8.0) with SDDM's X11 greeter, Fedora
44 (6.7.5) with its Wayland greeter. On each, SDDM loaded the theme after `greeter-apply.sh`, no
greeter message named the theme's files, the screen matched the Login board within 1.0/255 in every
background region, the typed password started a Wayland session from SDDM, and the uninstall gave the
system's own greeter back (`debian-theme`, `ubuntu-budgie-login`, SDDM's embedded theme on Arch,
`01-breeze-fedora`). Its first run found `sudo greeter-apply.sh` refusing the packaged theme from a
0700 home (fixed in #101).
