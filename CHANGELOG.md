<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Changelog

Newest first. Each release lists the Plasma series it was tested with and the systems it supports.

## 0.10.0 (2026-12-16)

Tested with Plasma 6.7 and 6.8: Fedora 44's Plasma 6.8.4 (KDE Frameworks 6.33, Qt 6.11.3) in the
release tests, whose matrix covers Arch (Plasma 6.8.4, KDE Frameworks 6.33, Qt 6.12.1), Ubuntu 26.10
(6.7.5), Debian testing (6.7.4), KDE neon (6.8.4) and NixOS as well. Packaged as before for Fedora
44 and 45 (Copr), Arch (AUR), Ubuntu 26.10 (PPA), Debian testing and KDE neon (.deb) and NixOS
(flake), as seven packages (plus the optional eighth notification applet on Fedora 44 and later);
the supported and refused systems are unchanged. New: the full profile now ships on Arch Linux as
well as Fedora 44, both pinning the KWin fork's `v6.8.4-pf1`. Thanks to @jmber for the VPN
indicator report.

- **The full profile on Arch Linux (#302, #310, #314, #318, #319, #320, #323, #327, #328):**
  `install.sh --full` installs Plasma Fusion together with the maintained KWin fork (`kwin-fusion`,
  archledger/kwin `v6.8.4-pf1`) from its own signed pacman repository, `[plasma-fusion-full]`
  (`archledger/plasma-fusion-full-arch`), rather than the AUR.
  - The `plasma-fusion-full` metapackage pins `kwin-fusion` and the seven full-profile packages
    (`pkgrel` 101 and above, without the AUR rebuild hook) at one exact set and holds every
    installed member of Arch's `plasma` group within the tested Plasma series without `IgnorePkg`,
    while `kwin-fusion` and the six compiled `plasma-fusion-*` packages pin the exact Qt 6 module
    versions they link against.
  - Before changing `/etc/pacman.conf` or the keyring, `--full` checks the whole transaction in a
    scratch pacman root and stops if the set does not fit; otherwise it records the restore state,
    adds the pinned repository key (`1F324F69214A9DCCCDD8B33857056F29967C6E0E`), places
    `[plasma-fusion-full]` first in `/etc/pacman.conf`, and swaps KWin and any AUR Plasma Fusion
    packages in one `pacman -Syu`. If a completed Arch restore record from an interrupted cleanup
    still remains on disk, `--full` refuses without changing anything until cleanup finishes via
    `--full-restore` or `uninstall`. On Arch derivatives (`ID != arch`), `--full` warns that only
    Arch itself is qualified by the test lanes.
  - `install.sh update` updates full Arch systems with `pacman -Syu` and warns users to decline
    removing `plasma-fusion-full` if Arch moves ahead of the repository.
  - `install.sh --full-restore` and full-Arch `uninstall` run from a TTY or SSH session outside a
    running Plasma session, stop Plasma 6 user units cleanly, and perform the swap in one
    `libalpm` transaction (`tools/system/arch-full-restore.c`, also published as a signed release
    asset). `--full-restore` builds stock Plasma Fusion against stock KWin in a clean chroot on
    disk using `packaging/arch/PKGBUILD` extracted from the GPG-signed release tarball verified
    against `SHA256SUMS.asc` (never fetching an unauthenticated AUR snapshot), scopes snapshot
    drift verification to the ABI build-dependency closure so unrelated `[extra]` updates during
    the build do not abort a restore, and swaps back to stock KWin and stock Plasma Fusion
    packages. Full-Arch `uninstall` requires `--package-only` while `plasma-fusion` is installed
    (after `plasma-fusion restore` in-session) and removes `plasma-fusion-full`, `kwin-fusion`, and
    `plasma-fusion*` while restoring stock KWin without building stock packages.
- **Captive-portal sign-in in Quick Settings (#326):** when NetworkManager reports a captive portal
  on Wi-Fi, the Wi-Fi page now offers explicit `Sign in` and `Recheck` actions backed by
  `plasma-fusion-portal-login` (Python 3 standard library and `busctl`, with no new runtime
  dependencies, packaged on every channel).
  - The resolver queries RFC 8910 / RFC 8908 CAPPORT endpoints from NetworkManager's DHCP options
    over TLS 1.2+ first, then falls back to plain-HTTP probing of NetworkManager's connectivity URI
    and `http://networkcheck.kde.org/`, extracting HTTP 3xx, HTML meta-refresh and static inline
    script redirects through a strict URL allowlist so users reach the network's real sign-in page
    instead of landing on HSTS-preloaded distribution URLs.
  - Opening or viewing Quick Settings still triggers no passive network probes.
- **Active VPN indicator in the Quick Settings status pill (#324, #325):** the top-bar status pill
  now shows a separate accent shield icon beside the network icon whenever a NetworkManager VPN or
  WireGuard tunnel is active (switching to the text colour while the pop-up is open for contrast),
  and lists the active VPN names in the plain-text tooltip. When full-tunnel WireGuard becomes the
  primary connection, the underlying wired, Wi-Fi (with signal level) or mobile transport icon is
  recovered while dummy kill-switch interfaces are ignored.
- **Tablet navigation checked against the installed KWin (#305, #317):** the login check and
  `plasma-fusion setup` now check `plasma-fusion-navigation`'s build record against the installed
  KWin's exact upstream version, and `setup` also checks the running compositor before loading the
  effect live. After a KWin update, tablet navigation stays off until `plasma-fusion-navigation` is
  rebuilt to match rather than turning back on when `plasma-fusion update` records the new version.
  User preferences are preserved across failed writes and retries, and pending fallbacks are
  reported separately from settings that changed.
- **`plasma-fusion status` separates installed KWin from the running compositor (#315, #320,
  #323):** the full-profile pin and navigation build record are compared against KWin on disk,
  while the running compositor's capabilities are reported separately. Arch full-profile builds
  (`kwin-fusion`, `pkgrel >= 101`) match their fork tags, and restore and rebuild notes name the
  command for the current system.
- **KDE Frameworks compatibility ranges and widget style rebuild advice (#304, #316):** setup, the
  login check and the SDDM greeter reject out-of-range KDE Frameworks versions consistently, keep
  complete installed version lists, refresh stale caches and avoid recommending a widget style
  rebuild on incomplete or incompatible version data. Arch's pacman rebuild hook also handles
  64-bit version comparisons cleanly under `dash` (#320).
- **Release verification, repository health checks and installer test isolation (#309, #312, #313,
  #319, #321, #322, #329):** SDDM and boot splash VM tests wait for shutdown inhibitors and require
  a verified guest reboot before comparing screenshots, distinguishing capture failures from visual
  mismatches. The release VM tools gain the Arch full-profile qualification lane (`fulltest-arch.sh`)
  with opt-in commit status posting for both full-profile lanes, `plasma-watch` checks the Arch
  repository's hourly watch daily, and offline installer tests isolate `PATH` behind an allowlisted
  utility directory so host AUR helpers (`yay`, `paru`) and other unlisted host tools cannot be
  resolved or invoked.

Known limits:

- X11 apps (through XWayland) are not tiled: on a tiled desktop they float above the tiles.
- The width chosen with "Toggle Master Column Width" is not kept across logins.
- Master/Stack refuses a window whose minimum width is wider than its column, for example
  Akregator (790 px) on a 1440 px wide screen at 133 %, where a column is 716 px; Dwindle places it.
- After a screen is disconnected and connected again, another window of a Master/Stack desktop may
  be the master: the windows rejoin the layout in the order KWin moves them.
- After a KDecoration update, the login check keeps the compiled window decoration off only until
  `plasma-fusion update` or `setup` records the new versions, not until `plasma-fusion-decoration`
  is rebuilt for it (#305). `plasma-fusion status` names a part that is due for a rebuild. (The
  tablet navigation effect now checks its KWin build record directly and stays off until rebuilt.)
- On Arch's full profile, `install.sh --full-restore` and full-Arch `uninstall` must be run from a
  TTY or SSH session outside a running graphical Plasma session, and the series pin holds out the
  next Plasma series rather than bugfix lag within the same series.

## 0.9.1 (2026-12-11)

Tested with Plasma 6.7 and 6.8: Fedora 44's Plasma 6.8.4 (KDE Frameworks 6.32, Qt 6.11.2) in the
release tests, whose matrix covers Arch (Plasma 6.8.4, Qt 6.12.1), Ubuntu 26.10 (6.7.5), Debian
testing (6.7.4), KDE neon (6.8.4) and NixOS as well, and Fedora 44's Qt 6.11.3 update, still in
testing, in the compiled parts' tests and the depth features (#287). A bug-fix release: the
packages, the channels and the supported and refused systems are 0.9.0's, and the full profile stays
on Fedora 44 with the KWin fork's `v6.8.4-pf1`.

- **The widget style survives KDE Frameworks updates (#300, #301):** the style was switched to
  Breeze whenever the installed KDE Frameworks differed from the version it was built against, so
  every monthly Frameworks release turned it off until Plasma Fusion was rebuilt. It now accepts the
  same or a newer KDE Frameworks 6, whose releases keep binary compatibility within the major
  version; Qt still has to match exactly. An older Frameworks still turns it off, and the notice
  names a Frameworks update. The login check, setup, the login screen and Arch's pacman hook apply
  the same rule, and every installed KConfig version counts.
- **The login notice says how the widget style comes back after a Qt update (#290, #297):** after a
  Qt update the style stays Breeze until Plasma Fusion is built for the new Qt, and the notice told
  users to run `fusion-config.sh`, which cannot bring it back. It now names the Qt the style was
  built for and the installed one, and what brings the style back on each system: a rebuild on Arch,
  an update on Fedora.
  - Arch's pacman hook now also asks for a rebuild after a Qt or KDE Frameworks upgrade, not only
    after KWin or KDecoration.
- **Setting changes reach the running session (#291, #293):** quick settings, the pen menu, the
  dock, the power tiers and the setup tools wrote the settings KWin and Plasma follow live (tablet
  mode, the on-screen keyboard, Night Light, full-screen apps, pen buttons, notification pop-ups,
  the animation speed) with `kwriteconfig6 --notify`. Its change notification can be lost when its
  CPU is busy: the file had the new value, but KWin or Plasma kept the old one until they read it
  again. On a CPU shared with a busy loop it lost between a quarter and four fifths of them in our
  runs, and 20 of 160 and 14 of 100 in the release VMs.
  - They now write with `plasma-fusion-config-write`, which writes the same file and sends the same
    notification with `busctl`, flushed before it exits.
  - Where the helper is missing (a partial build, or a per-user widget over an older package), they
    fall back to `kwriteconfig6 --notify` and say so, instead of not writing at all.
  - A build check fails on any other `kwriteconfig6 --notify` in shipped code.
- **gdbus is a declared dependency (#294, #296):** the power tiers' event stream, the dock's tent
  posture and the login check's notification run `gdbus`, which the Debian, Ubuntu and KDE neon
  packages did not declare: an install without recommends on Debian testing or Ubuntu 26.10 left it
  missing. The main package now depends on `libglib2.0-bin` there, and the Fedora main package
  requires `/usr/bin/gdbus` (only the notifications package did); Arch and NixOS already had it.
- **The navigation effect loads on Qt 6.12 (#285, #286):** KWin could not load the tablet navigation
  effect on Qt 6.12 (Arch, KDE neon), whose QML compiler rejects a function of its app switcher
  ("Type annotations on default parameters are not supported"), and logged the failure at every
  login. On a stock KWin the effect stays idle by design, so no gesture was lost there; the full
  profile's fork would have lost the tablet gestures once its Fedora moved to Qt 6.12. A new check
  compiles every QML and JavaScript source file in `packages/` with Qt's own compiler: in the build,
  with the build machine's Qt, and in a CI job with the newest Qt, so a Qt release that rejects them
  shows there first. Files the build generates, such as the dock's icon name table, are not read.
- **Tested with Qt 6.11.3:** Fedora 44's Qt 6.11.3 update (FEDORA-2026-37e46be440). The compiled
  parts build and pass their tests against it, the depth features pass unchanged, and
  `packaging/tested-versions.txt` lists it (#284, #287).
  - Packages built against Qt 6.11.2 keep the widget style Breeze after that update until they are
    rebuilt: 0.9.0's, and 0.9.1's if Copr builds them before the update reaches Fedora's stable
    updates. Copr rebuilds them once it does (#284); until then the login notice says so.
  - Everything else comes back after `plasma-fusion update`.
- **Reduce Motion and the Ambient wallpaper (#275):** the drift after Reduce Motion that 0.9.0
  listed as a known limit came from the release check's settings writer, not the wallpaper.
  `kwriteconfig6 --notify` can exit before its change notification is sent, more often on a busy
  machine, and the shell is then never told. That was reproduced in test sessions and once in a
  release VM; the two release-round misses had no bus monitor, so their cause is inferred from the
  same signature. The test sessions now send the notification with `busctl`, and a session check
  switches Reduce Motion on in fresh sessions against the drift (#289). The same writer in shipped
  controls is #291.

Known limits:

- X11 apps (through XWayland) are not tiled: on a tiled desktop they float above the tiles.
- The width chosen with "Toggle Master Column Width" is not kept across logins.
- Master/Stack refuses a window whose minimum width is wider than its column, for example
  Akregator (790 px) on a 1440 px wide screen at 133 %, where a column is 716 px; Dwindle places it.
- After a screen is disconnected and connected again, another window of a Master/Stack desktop may
  be the master: the windows rejoin the layout in the order KWin moves them.
- After a KWin or KDecoration update, the login check keeps the tablet navigation effect and the
  compiled decoration off only until `plasma-fusion update` or `setup` records the new versions,
  not until Plasma Fusion is rebuilt for them (#305). `plasma-fusion status` names a part that is
  due for a rebuild.

## 0.9.0 (2026-12-09)

Tested with Plasma 6.7 and 6.8: Fedora 44's Plasma 6.8.4 (KDE Frameworks 6.32, Qt 6.11.2) in the
release tests, whose matrix covers Arch (Plasma 6.8.4, Qt 6.12.1), Ubuntu 26.10 (6.7.5), Debian
testing (6.7.4), KDE neon (6.8.4) and NixOS as well. Packaged for Fedora 44 and 45 (Copr), Arch
(AUR), Ubuntu 26.10 (PPA), Debian testing and KDE neon (.deb) and NixOS (flake), now as seven
packages: the widget style has its own. Fedora 44 and later also get an optional eighth, the
notification applet with keyboard triage. Other Debian and Ubuntu family systems with Plasma 6.7 or
later get the shared part only. The installer refuses other Fedora releases, the RHEL family and
other Fedora-likes, SteamOS and systems it does not recognise, a Plasma older than 6.7 or of a
series newer than 6.8, and machines other than x86-64. The full profile stays Fedora 44 only, and
moves to the KWin fork's 6.8.4. Thanks to @jmber for the SDDM report and the German translation.

- **The PlasmaFusion widget style:** Qt Widgets and Kirigami apps (Dolphin, Kate, System
  Settings) take the Fusion controls, menus and tooltips, and GTK 3 and GTK 4 apps follow through
  the GTK themes. It ships in its own package, `plasma-fusion-style`, which the installer adds on
  every channel; the Global Themes choose it. A style built against another Qt or KDE Frameworks
  than the installed ones is never loaded: the session keeps Breeze until the packages are rebuilt,
  and says so. Uninstalling gives back the widget style the user had (#254, #263).
- **Title bars and shell surfaces brought to the boards:** 12 px corners, a two-layer shadow and
  semi-bold titles on the Plasma Fusion decoration, clearer contrast on the frosted surfaces, and
  motion curves that keep following Plasma's animation speed and Reduce Motion (#254).
- **New optional wallpaper, Plasma Fusion Ambient:** the Dusk Ridge scene settles into place when
  the desktop appears (login, unlock, a picture change) and then drifts slowly. The drift pauses on
  battery power, while the session is locked, while a maximized or full-screen window covers the
  desktop, and with Reduce Motion. Its settings page takes a picture of the user's own or a silent,
  looping video, which pauses on its frame under the same conditions; a file that cannot be decoded
  leaves the picture. `plasma-fusion wallpaper-video fit FILE` (or "Fit a video to this screen" on
  the settings page) fits a clip to the screen's size, rotated screens included, at its own frame
  rate up to 60. The shared package recommends Qt Multimedia and ffmpeg for the video (#237, #238,
  #262, #265, #268). Opt-in; the static wallpapers and the Global Theme default are unchanged.
- **Desktop cards:** the weather, calendar and system cards stay legible over a picture or video of
  the user's own, keep their handles for the whole edit mode, and a layout applied again does not
  duplicate a card the desktop already has (#237, #238).
- **Dynamic workspaces keep your named workspaces:** turning the optional dynamic workspaces on
  removed the setup's empty Media and Chat, because "always keep the first" defaulted to none. It
  now defaults to "Automatic": the workspaces there when the script starts stay, and an explicit 0
  still keeps none (#237).
- **Tiling layouts on the full profile:** the clock's layout menu chooses Floating, Master/Stack or
  Dwindle for each virtual desktop, and the choice is kept across logins. A layout applies to the
  desktop's windows at once, eases into place at Plasma's animation speed (directly at Instant or
  with Reduce Motion), and gives every window back its own frame when Floating is chosen. New
  shortcuts, unbound: "Toggle Master Column Width" and "Promote Window to Master". A window that
  does not fit a Dwindle desktop goes to an empty Dwindle desktop, or the user is told to make room
  (#213, #221, #243, #249-#253, #271). When a screen is connected or disconnected, a tiled
  desktop's windows keep to the work area once the panels are back, without overlapping (#279).
  They need the fork's KWin 6.8.4 (below); on a stock KWin the layout menu does not appear and
  nothing changes.
- **The full profile on KWin 6.8.4:** the pin moves to archledger/kwin `v6.8.4-pf1`, built as
  `kwin-6.8.4-1.fc44.pf1`: KDE's KWin 6.8.4 with the fork's changes, the window layout interface of
  the tiling layouts among them. A machine with 0.8.1's full profile moves to it with
  `install.sh update`, in one dnf transaction, and the version lock ends at the new pin.
- **Optional notification applet (Fedora 44 and later):** `plasma-fusion-notifications` is
  Plasma's notification applet with keyboard triage: a "Focus notification banner" shortcut
  (unbound) takes the newest banner, Escape dismisses it to the history and Enter acts like a click.
  It is used only on the exact Plasma it was taken from (6.8.4 in this release); on any other, or
  with another Global Theme, Plasma's own applet runs. Opt-in: no profile installs it (#223-#236,
  #264).
- **Quick Look** fits large pictures to the window, leaves small ones at their size, keeps an SVG's
  aspect, and turns photos by their EXIF orientation (#242).
- **Quick Settings** shows NetworkManager's captive-portal result on the Wi-Fi page, from its cached
  check; it never asks for a new one (#222). With a long notification history, 100 notifications
  and more, the sheet answered late when a setting changed: it now lists the newest 25 rows, and
  "Show N More Notifications" under them lists 25 more at a time (#278).
- **Top bar:** a hidden app name comes back as soon as a shorter title fits (#220).
- **SDDM login screen:** clicking a user tile works, the password sits in the middle of its field,
  the date follows the system's language (#258, #260), the power buttons' labels no longer run into
  each other in a translation, and the shutdown button shows its whole power symbol (#276).
- **German, translated by @jmber:** every Plasma Fusion part and the SDDM login theme speak German
  on a German system, and his glossary keeps later changes to the same words (#272, #277). The
  translation pipeline behind it extracts, builds and installs catalogs on every channel, and the
  dates in Quick Settings, the clock, the live chips and the power widget follow the locale (#259,
  #261, #270, #273). Four strings added since the translation was made stay English for now.
- **Setup run twice:** two `plasma-fusion setup` runs within a minute (for example the installer's
  and then your own) no longer leave the session without its panels and desktop until the next
  login (#269).
- **Clock popup:** with KOrganizer or Merkuro installed, its three actions no longer run into each
  other or past the popup's edge; when their labels do not fit side by side they go one under
  another (#274).

Known limits:

- X11 apps (through XWayland) are not tiled: on a tiled desktop they float above the tiles.
- The width chosen with "Toggle Master Column Width" is not kept across logins.
- Master/Stack refuses a window whose minimum width is wider than its column, for example
  Akregator (790 px) on a 1440 px wide screen at 133 %, where a column is 716 px; Dwindle places it.
- After a screen is disconnected and connected again, another window of a Master/Stack desktop may
  be the master: the windows rejoin the layout in the order KWin moves them.
- In 2 of about 20 test switches, the Ambient wallpaper kept drifting after Reduce Motion was
  switched on (#275); under investigation.

## 0.8.1 (2026-11-17)

Tested with Plasma 6.7 and 6.8: Fedora 44's Plasma 6.8.3 in the release tests, whose matrix
covers Arch, Ubuntu 26.10, Debian testing, KDE neon and NixOS as well. Packaged as before for
Fedora 44 and 45 (Copr), Arch (AUR), Ubuntu 26.10 (PPA), Debian testing and KDE neon (.deb) and
NixOS (flake), as six packages; other Debian and Ubuntu family systems with Plasma 6.7 or later
get the shared part only. The installer refuses other Fedora releases, the RHEL family and other
Fedora-likes, SteamOS and systems it does not recognise, a Plasma older than 6.7 or of a series
newer than 6.8, and machines other than x86-64. The full profile stays Fedora 44 only, and moves
to the KWin fork's 6.8.3.

- **The full profile on KWin 6.8.3:** the pin moves to archledger/kwin `v6.8.3-pf1`, built as
  `kwin-6.8.3-1.fc44.pf1`: KDE's KWin 6.8.3 with the same fork changes as `v6.8.2-pf5`. Fedora 44
  ships KWin 6.8.3, so `--full` no longer takes KWin back a version. A machine with 0.8.0's
  full profile moves to it with `install.sh update`, in one dnf transaction with the
  metapackage and the six packages, and the version lock ends at the new pin.
- **The stock profile on KWin 6.8.3:** 0.8.1's Copr builds compile against Fedora's current KWin
  (6.8.3 on Fedora 44). 0.8.0's were built against 6.8.2, so on 6.8.3 the login check kept their
  navigation part off and `plasma-fusion status` asked for a rebuild.
- **A profile choice on a fresh Fedora install:** run from a terminal on a Fedora release with a
  full profile, without `--full`, the installer asks which profile to install. Stock is the
  default, and `--yes` alone stays stock (#179).
- **Profile switches:**
  - A switch from the stock profile to the full one replaces the six packages with the full
    project's builds. Their release now sorts above the stock project's (`X.Y.Z-1.fc44.full`),
    and before, the stock builds stayed (#197).
  - When a switch changes KWin's version, the installer runs `plasma-fusion update`, so the next
    login is not in safe mode (#199).
  - While Fedora's KWin is another version than the pin, the `--full` and `--full-restore`
    plans name the KWin version change (#198).
- **`plasma-fusion status` and the decoration:** the decoration part's rebuild note compares its
  record with the installed KDecoration, not with KWin, which on the full profile is the pinned
  fork (#194).
- **The full profile's build** compiles its parts against the pinned KWin. It took the newest
  `kwin-devel`, which would have been Fedora's 6.8.3 next to a 6.8.2 pin (#191).
- **Destroyed windows:** the placement, tablet, attach and workspaces scripts treat a window
  that KWin has destroyed as gone, as snap groups have since 0.8.0 (#182, #184).
- **The global menu's Search setting** (the top bar's clock pill) names KDE bug 526561, which
  crashes the search on Plasma 6.8.3 as well as 6.7.5.

## 0.8.0 (2026-11-14)

Tested with Plasma 6.7 and 6.8. Fedora 44, the ThinkPad X13 Yoga Gen 4 and the ASUS Zenbook run
Plasma 6.8.2; the release test matrix covers Arch, Ubuntu 26.10, Debian testing, KDE neon and
NixOS. Packaged as before for Fedora 44 and 45 (Copr), Arch (AUR), Ubuntu 26.10 (PPA), Debian
testing and KDE neon (.deb) and NixOS (flake), as six packages. New: the full profile, opt-in and
on Fedora 44 only, which adds the maintained KWin fork and dynamic tiling. The stock profile is
unchanged by it. Thanks to @viewv for the Do Not Disturb report.

- **The full profile (Fedora 44):** `install.sh --full` installs Plasma Fusion together with the
  maintained KWin fork (archledger/kwin `v6.8.2-pf5`, built as `kwin-6.8.2-3.fc44.pf5`) from the
  Copr project `archledger/plasma-fusion-full`. The `plasma-fusion-full` metapackage pins `kwin`,
  `kwin-common` and `kwin-libs` at that exact version, and the installer locks them (`dnf
  versionlock`), so a system update never half-upgrades the set. It records the stock KWin first,
  and `install.sh --full-restore` returns to exactly those versions; the record is read through
  sudo where only root can read it, as after the login screen's setup. `install.sh update` moves
  the whole set in one transaction (the lock off, `dnf upgrade` with the metapackage, the lock
  on). `plasma-fusion status` names the profile and its pin, and what the running KWin
  advertises; after a profile switch it says to log out and in. The fork takes KWin's security
  fixes on its own cadence, which can lag Fedora by days; the installer's plan says so (ADR 0001).
  On stock KWin nothing changes. The Arch, Debian-family and NixOS lanes are packaging scaffolding
  and do not ship.

- **Dynamic tiling (full profile):** "Plasma Fusion: Tile Workspace" turns a master-and-stack
  layout on and off for the current workspace (issue #115). The active window becomes the master
  (half the width by default, `MasterFraction` 0.25-0.75), and the workspace's other windows
  stack beside it (`StackGap`, 8 px). Windows that open there join the stack, and closed or
  minimized ones leave it. Turning it off returns every window to its exact floating position and
  size. "Tile Focus Master", "Next" and "Previous" move the focus; the four shortcuts ship
  without keys. KWin's own saved tile layouts and your shortcuts are never changed. One workspace
  is tiled at a time (a press on another one moves the tiling there), and the master must be a
  Wayland window. On stock KWin the shortcut does nothing, and the journal says the tiler needs
  the fork. The compositor side is the fork's transient tile ownership: KWin itself holds the
  master's tile and its exact floating frame, so turning the layout off restores it bit for bit,
  and the tile's rectangle never reaches the window placement memory.
  Known limits: one layout and one master; no swap, no resizing the master and no auto-tiling yet.
  The toggle is refused while the master's app has a second window open, because the placement
  memory works per app. A master moved by hand keeps the tile's size, and a second window of the
  master's app opens at its sibling's size.

- **The placement script going during a tiling session:** disabling, reloading or unloading the
  script while a workspace was tiled crashed KWin. The script's teardown read a setting while
  KWin was tearing its context down. It now reads none and answers nothing while it goes, and
  the session still ends, every window back on its float (#173). The master's restore in that
  teardown completes as the shortcut's does, even though the script is gone by the time the app
  answers (#174), and a record an earlier instance of the script left is ended at the script's
  next start, so the window can be tiled again (#175).

- **Do Not Disturb across the DST change:** the "Until" label switches between the time, the day
  and the date at the right clock time when the period spans a daylight saving change; it was an
  hour off (#158).

- **Snap groups and a window closed during the fill:** when a window that the fill sequence
  (Meta+Z, then a layout) had just placed closed right away, the remaining zones were no longer
  offered. The script read the closed window after KWin had destroyed it (#181).

## 0.7.0 (2026-11-10)

Tested with Plasma 6.7 and 6.8. Fedora 44, the ThinkPad X13 Yoga Gen 4 and the ASUS Zenbook run
Plasma 6.8.2; the release test matrix covers Arch, Ubuntu 26.10, Debian testing, KDE neon and
NixOS. Packaged as before for Fedora 44 and 45 (Copr), Arch (AUR), Ubuntu 26.10 (PPA), Debian
testing and KDE neon (.deb) and NixOS (flake), as six packages: Quick Look and copy text's
selection are packages of their own, which the main package recommends and the installer installs.
On an untested Plasma series the parts that depend on Plasma internals stay off until an update.
Known: on Plasma 6.8.0 with KDE Frameworks 6.31 (Arch, KDE neon), KDE's file indexer can crash over
and over once a file is added to the home folder, with or without Plasma Fusion (KDE bug 524392);
the bug's workaround is a `kde-baloo.service` override with `QT_QPA_PLATFORM=offscreen`.

- **Window placement memory and maximized windows:** a window maximized and then closed keeps its
  floating place. The memory used to record the maximized frame: the commit with which a Wayland
  app answers a maximize request updates the frame before KWin's maximize mode, so the first frame
  change already showed the maximized frame while the mode still read "restored" (issue #128). The
  script now mirrors the mode KWin asked for from `maximizedAboutToChange`, and a restored window's
  floating frame is recorded once KWin reports the restore as taken.

- **Window placement memory and tiling:** with the `requestedGeometry` property of the optional
  KWin backport, the memory no longer records a frame the app has not caught up with. A window
  that was untiled and closed before its app answered keeps its floating place instead of the
  tile's size (KDE bug 527821). Fedora 44 users can build KWin 6.7.5 with the property from
  `packaging/patches/kwin`. It is a downstream patch (KDE declined the property upstream), optional
  and not published, and stock KWin behaves as before.

- **Privacy indicator hover:** the hover card now has the same content width as the clicked
  panel, so application names and resource details are readable without clicking. Long names
  and descriptions wrap, and their rows grow instead of truncating the text.

- **Directional window keys:** Meta+arrows snap to the corresponding half and combine into
  quarter-screen corners. Opposite arrows move along one axis; repeats stay put. Meta+Shift+arrows
  move between spatially adjacent monitors, Meta+PageUp maximizes and Meta+Backspace restores.
  The old Left/Right width cycle remains an opt-in KWin script setting. Updates preserve custom
  shortcuts and wait for the new script before migrating the old bindings.

- **Joining secured Wi-Fi networks:** resolve a new network's current access point before connecting,
  rather than reuse an entry that can expire while the password is entered. A changed or ambiguous
  network is refused with an explanation instead of switching devices or security types. A refused
  handoff keeps the password form; a successful handoff or cancellation clears the password.
  Passwordless networks whose security is not classified keep the native connection path.

- **Boot splash uninstall:** the installer's `uninstall` now also removes the packages the splash
  installer added (Fedora's `plymouth-plugin-script`, Arch's Plymouth, Ubuntu's
  `plymouth-label-ft`), so Arch no longer shows Plymouth's own splash after Plasma Fusion is gone.
  `plymouth-uninstall.sh --remove-plugin` removes only those no other installed package needs:
  it used to remove a theme installed since along with them on Fedora, Debian and Ubuntu, and to
  stop on Arch; such a package now stays, with a note.
- **Boot splash on Ubuntu 26.10:** `plymouth-install.sh --select` now also installs Plymouth's text
  plugin (`plymouth-label-ft`; Debian: `plymouth-label`) where the system's Plymouth needs it:
  without it, Plymouth's script plugin crashed as the splash started and the boot showed a
  backtrace instead (Plymouth after 24.004.60; found on a real boot in the release VMs).
- **Installer on Debian, Ubuntu and KDE neon:** the package steps wait (up to 10 minutes, as apt
  says) while another package manager holds dpkg's lock, instead of failing at once; unattended
  upgrades, which catch up at a random time in the first hour after a boot, made an install fail
  that way in the release tests. `apt-get update` is tried three times, 15 s apart.
- **Boot splash beyond Fedora:** `sudo /usr/share/plasma-fusion/tools/system/plymouth-install.sh
  --select` now also works on Arch, Debian testing, Ubuntu 26.10 and KDE neon: it finds the
  system's initramfs builder (dracut, mkinitcpio or initramfs-tools) and how it selects a theme
  (`plymouth-set-default-theme`, or the `default.plymouth` alternative on Ubuntu and KDE neon),
  installs Plymouth's script plugin with the system's package manager where it is missing, adds
  the `plymouth` hook on Arch through a drop-in of its own, and keeps a copy of each image it
  rebuilds. When the kernel command line lacks `splash`, it says so and how to add it, and leaves
  the boot loader alone. `plymouth-uninstall.sh` puts the previous theme back. The installer offers
  the step on those systems too.
- **Login screen for SDDM:** the Login board's screen as an SDDM theme for the systems whose
  display manager is SDDM (Ubuntu 26.10, Debian testing, Arch or NixOS with SDDM): the clock and
  date, the sign-in card, the user row with "Other user", the session pill and the power buttons,
  on the pre-blurred Dusk Ridge treatment. `sudo
  /usr/share/plasma-fusion/tools/system/greeter-apply.sh` chooses it where SDDM is the display
  manager, the way System Settings' Login Screen (SDDM) page does, so the page can choose another
  theme again; `greeter-restore.sh` undoes it and keeps a theme chosen since. On NixOS:
  `programs.plasma-fusion.sddm = true`. `plasma-fusion status` says whether SDDM uses it. Keyboard
  users can choose accounts, sessions and layouts, reveal a password and activate power actions;
  the username prompt is labelled and password undo is blocked. Where SDDM uses Qt's virtual
  keyboard (its default; Debian, Ubuntu, KDE neon) it no longer covers half the screen at once: the
  accessibility button at the top right opens it. User photos are round.
- **Saved app pairs:** two apps side by side can be saved as one icon on the home screen: "Save
  pair" under their card in the app switcher. A tap on the pair opens both apps side by side, in
  the split they were saved with; holding it offers Swap Sides, Keep in Dock and Remove Pair. A
  pair kept in the dock opens the same way.
- **Title bars back after tablet posture:** an app opened in tablet posture, then taken out of
  full screen or put in a half, had no title bar after folding back into a laptop; it has its
  title bar again, unless one of your window rules (or a system-wide one) removes it.
- **Full screen off takes a half:** in tablet posture, switching Full screen off in the app's card
  puts it in the free half instead of leaving it floating out of reach; the other half then offers
  your apps or open windows.
- **Drag an app to a side:** in tablet posture, hold the app's name in the top bar for a moment
  and drag it down: drop it on the left or right third and it takes that half, in the middle and it
  is full screen, at the bottom and it goes home; a quick sideways flick of the name puts it in that
  half at once.
- **An app for the other side:** in tablet posture, with one app in a half and nothing beside it,
  the rest of the screen offers your apps (home apps first, then all apps A to Z) instead of a home
  page cut off under the app; tap one and it opens beside the first.
- **Copy text no longer stuck:** when copy text's own selection could not open a window on any
  screen, copy text did nothing from then on until the next login. It now uses Spectacle's
  selection that time, as when KWin refuses the pictures, and tries its own again the next time.

## 0.6.0 (2026-10-18)

Tested with Plasma 6.7 (6.7.5 on Fedora 44, Ubuntu 26.10 and NixOS; 6.7.4 on Debian testing) and
Plasma 6.8 (6.8.0 on Arch and KDE neon; the 6.8 beta, 6.7.91, on Fedora 44).
Packaged as before for Fedora 44 and 45 (Copr), Arch (AUR), Ubuntu 26.10 (PPA), Debian testing and
KDE neon (.deb) and NixOS (flake), now as six packages: Quick Look and copy text's selection are
packages of their own, which the main package recommends and the installer installs. On an
untested Plasma series the parts that depend on Plasma internals stay off until an update.
Known: on Plasma 6.8.0 with KDE Frameworks 6.31 (Arch, KDE neon), KDE's file indexer can crash over
and over once a file is added to the home folder, with or without Plasma Fusion (KDE bug 524392);
the bug's workaround is a `kde-baloo.service` override with `QT_QPA_PLATFORM=offscreen`.

- **The installer brings Quick Look and copy text's selection too:** `install.sh` installs all six
  packages, and `install.sh update` from an earlier release adds the two new ones.
- **No half-updated Plasma from the installer:** on KDE neon, Debian and Ubuntu, when installing
  Plasma Fusion would also upgrade part of Plasma (the system is behind the release's packages),
  the installer now stops and says to update the system first. Before, on a KDE neon still at
  Plasma 6.7.5, it left Plasma half on 6.8.0 and the desktop shell did not start.
- **`plasma-fusion status` names every compiled part:** Quick Look and copy text's selection now
  show with what they were built against, as the decoration, the settings page and the tablet
  gestures did.
- **Copy text's selection shows at once:** with the new `plasma-fusion-copytext` package (the main
  package recommends it), Meta+Shift+T and the copy-text buttons show Plasma Fusion's own selection
  in about a tenth of a second instead of Spectacle's in one to two and a half seconds: the screen
  stays still under a light veil, the box drawn around the text copies it as the drag ends, and Esc
  or a click ends it. It starts on the first copy text and then waits with no window and no CPU.
  Without the package, or where KWin does not allow it the screen's picture, copy text uses
  Spectacle's selection as before.
- **A copy-text button in the top bar:** one click on the button before the clipboard, then a box
  drawn around text on the screen, and the text is on the clipboard, as with Meta+Shift+T; it can be
  turned off in the widget's settings ("Copy text button").
- **Copy text in one movement:** drawing the box around the text now copies it and closes the
  selection as the drag ends, without Enter or a double-click, as copy-text tools such as NormCap
  do; Spectacle's own setting for its screenshots stays as it is.
- **Copy text from the clipboard:** the clipboard pop-up (the top bar's clipboard button, Meta+V)
  has a copy-text button next to Emoji: select an area of the screen and its text is on the
  clipboard, as with Meta+Shift+T, one click from the top bar.
- **The island's own glyphs for Plasma's notices:** the keyboard layout, the touchpad, the power
  mode, Do Not Disturb, Night Light, the on-screen keyboard, sleep blocked and the time zone now
  show in the island with its own line glyphs (the keyboard, the touchpad, the gauge, the bell,
  the moon, the on-screen keyboard, Keep awake's cup, the clock), crossed out when off, instead of
  Plasma's icons; a newly chosen output device that is muted shows the crossed-out speaker.
- **Volume, brightness and Plasma's notices in the island:** while the top bar is hidden, what
  Plasma's own pop-up would show (the volume, the microphone, the brightness, the keyboard layout,
  the touchpad, the power mode and the rest) shows in the island at the top instead, and Plasma's
  box two thirds down the screen does not. With the bar shown, Plasma's box as before.
- **The island's icon:** a login over SSH or an app without an icon now shows its kind's glyph in
  the island, not a blank page.
- **No errors when bars are removed:** removing the top bars while quick settings was still asking
  KWin about the on-screen keyboard (as an import does) logged errors; it no longer does.
- **Snap sizes after an update:** updating in a running session now moves Meta+Left/Right to the
  snap sizes at once. Before, the setup started the snap script again, KWin ran the older one, and
  the keys stayed KWin's quick tile.
- **Gestures and the snap script:** the Touchpad gestures group on the Plasma Fusion settings
  page says when the Plasma Fusion Snap Layouts script, which does the gestures, is turned off,
  and where to turn it on.
- **Hide the top bar, and the island:** the Plasma Fusion settings page has "Hide the top bar
  automatically" (off by default). The bar slides away so a maximized window has the whole screen,
  and comes back when the pointer touches the top. While it is hidden, a black island at the top
  centre, after Apple's Dynamic Island, shows what uses the camera, the microphone or the screen,
  a screen recording, a Keep awake timer or the music playing; a click opens it in place. In a
  full-screen window only the privacy dots show; in tablet mode the bar always shows.
- **Dock on the left or right:** the Plasma Fusion settings page has Dock position (Bottom, Left,
  Right). On a side the dock stands upright, 16 px from the screen's edge, magnifies along it and
  opens its name pill, previews, menus and the launcher beside it. In tablet mode it is at the
  bottom and goes back to its side after.
- **Window count in the dock:** while an app's windows are grouped, the marks under its icon count
  them, up to three: dots for a running app, the accent pill first for the active one.
- **Dock size and window grouping:** the Plasma Fusion settings page has Dock size (Small, Medium
  as before, Large) and "Group an app's windows": off, each window has its own icon, side by
  side where the app is pinned. The magnified icon size is now a step (+8 or +14 px) that follows
  the dock's size.
- **Touchpad gestures you set:** the Plasma Fusion settings page has a Touchpad gestures group:
  three fingers up, down, left and right and four fingers pinched in and spread out can each
  open Overview, show the desktop, open the grid of desktops, All windows, the launcher, quick
  settings, notifications or snap layouts, or do nothing. By default three fingers up open
  Overview and down show the desktop, as before, four fingers pinched in open the launcher and
  spread out show the desktop. Where KWin also uses a gesture (three fingers sideways with
  several desktops in a row), the row says so and both happen. "Keep desktops in one row" (on,
  as the setup arranges them) leaves three fingers up and down to the group.
- **Export and import your settings:** the Plasma Fusion settings page has "Export my settings…"
  and "Import settings…". The file holds the page's settings and your panels: the top bar and dock
  with their widgets, the widgets' settings and keyboard shortcuts. Importing asks first, then puts
  them in place of yours; panels of screens the computer does not have go to the first screen when
  there is room, and widgets that are not installed are left out (the page says which).
- **Dock on every screen:** a new switch in the Plasma Fusion settings, under "Top bar on every
  screen", gives each screen a dock of its own that shows that screen's windows. It is off by
  default (one dock, as before).
- **Snap sizes from the keyboard:** pressed again, Meta+Left and Meta+Right step a window through
  half, a third and two thirds of that side of the screen, then back to half; with a screen on that
  side, the step after two thirds moves the window there, as before. `plasma-fusion setup` moves
  Meta+Left/Right to the new actions (on an update, only while KWin's quick tile still holds them).
- The dock's menu has **End Task…** for an app that does not answer: after a confirmation the app
  is asked to quit and, if it is still running 3 seconds later, ended. The desktop's own windows
  have none.
- The Plasma Fusion settings page has a **Launcher** group: recent files under the pinned apps, the
  Recent chip (recently and often used apps) and the Places chip can each be turned off. The
  launcher's own settings have the same switches.
- New **live chips** at the start of the top bar's right cluster: a chip shows while an app uses
  the microphone or the camera, shares the screen or controls the computer, while someone is signed
  in over SSH, while Spectacle records the screen (with the time and a stop button) and while a
  timed Keep awake runs (the time left). A click on the chips opens a panel that names the apps,
  with Mute, Stop sharing and End. Nothing in use: the bar is as before. `plasma-fusion setup`
  adds them to existing top bars once.
- Snapped windows now meet with no gap between them: two halves side by side, or four quarters,
  fill the screen edge to edge. A gap can still be set in the snap script's settings (System
  Settings, Window Management, KWin Scripts, Plasma Fusion Snap Layouts), from 0 to 48 px.
- New **Quick Look**: select files in Dolphin and press Space to see what is in them without
  opening them - pictures (moving ones play), PDF documents, text and code with its colours, songs
  and videos, and a folder's size; any other file shows its thumbnail. The arrow keys go through the
  selected files, Enter opens the shown one, and Space or Esc closes the preview. "Quick Look" is in
  the context menus of Dolphin and the desktop too. It is the new `plasma-fusion-quicklook` package,
  which the main package recommends; with it, `plasma-fusion setup` gives Space in Dolphin to Quick
  Look ("Select Files and Folders" keeps its toolbar button), and `plasma-fusion restore` gives it back,
  as does the next `plasma-fusion setup` once the package is removed. Ctrl+C copies the selected text.
- **Copy text from the screen** (Meta+Shift+T, and the button next to the screenshot button in Quick
  Settings) now takes one step: select an area and its text is on the clipboard, with a
  notification - no Spectacle window, no Extract Text click, no screenshot left behind. The text is
  read with Tesseract in the languages chosen in Spectacle's settings. It needs the `tesseract`
  command (Fedora `tesseract`, Debian and Ubuntu `tesseract-ocr`, Arch `tesseract`; the packages
  recommend it); without it, or while Spectacle is open, the key opens Spectacle's area selection
  as before. `plasma-fusion update` switches the key over.
- **Notifications**: in the quick-settings sheet and the tablet Notification Centre, a new
  notification whose text wraps no longer has the row under it drawn over its bottom (a group's
  header over a card, or one card of a group over another), also after the sheet is opened again.
  In the Notification Centre, rows now move without the slide animation.
- New KWin script **dynamic workspaces** (`plasmafusion-workspaces`), off until you turn it on in
  System Settings > Window Management > KWin Scripts: workspaces come and go as you need them, the
  way GNOME does it. There is always one empty workspace at the end - move a window there, or open
  one on it, and the next one appears - and an empty workspace goes once nothing shows it, without
  cutting the switch animation short. Workspaces it adds are called "Workspace N" and keep their
  numbers in order; names you or the Fusion setup gave are never changed, and "Always keep the
  first workspaces" keeps as many as you like (for example the setup's Work, Design, Media and
  Chat). The top bar's workspace dots follow along. While it is on, the Fusion setup creates no
  workspaces of its own.
- **Snap groups**: after you choose a zone in the snap layouts flyout (Meta+Z, or holding the
  maximize button), every other empty zone of that layout offers your other windows in turn - the
  quarters, the 2:1 split and the thirds now fill like the halves did. The windows you snap
  together form a group: they minimize and restore together, and activating one (from the dock or
  Alt+Tab) brings the whole arrangement back. A window that leaves its zone leaves the group.
- New KWin script **window placement memory** (`plasmafusion-placement`, on with the Fusion
  setup): each app's window is remembered where and as big as you left it, and opens there
  again - the desktop's most-duplicated open wish (bug 15329). A spot on a screen that is gone
  is left to KWin's placement, a second window of an app is not stacked exactly on the spot the
  first one holds, a KWin window rule that forces a window's position still wins, and System
  Settings > Window Management > KWin Scripts offers "Remember size" and a list of apps to leave
  alone (app ids or window classes). The memory lives in `~/.config/plasmafusion-placementrc`.

## 0.5.0 (2026-10-12)

Tested with Plasma 6.7 (6.7.5) and the Plasma 6.8 beta (6.7.91 on Fedora 44 and Arch).
Plasma 6.8 support comes from that beta testing; anything Plasma 6.8.0 final needs will come in a
follow-up release.
Packaged as before for Fedora 44 and 45 (Copr), Arch (AUR), Ubuntu 26.10 (PPA), Debian testing and
KDE neon (.deb) and NixOS (flake); on an untested Plasma series the parts that depend on Plasma
internals stay off until an update.

- A **clipboard sheet** in Quick Settings, opened by the clipboard button and **Meta+V**, replaces
  Klipper's pop-up: Klipper's history, newest first, with search (every word, as plain text),
  images and copied files, the stock Clipboard widget's stars (shared with it), Edit, QR code,
  Klipper's actions, Remove and Clear all (with Klipper's confirmation; starred entries stay).
  Choosing an entry puts it on the clipboard and the on-screen display says to press Ctrl+V
  (pasting by itself would need a new privilege on Wayland). An Emoji button opens Plasma's emoji
  selector. Meta+V comes with the Windows-style shortcut set, which takes only that key from
  Klipper's "Show Clipboard Items at Mouse Position"; setups an earlier release made with that set
  get it once at the update, while Klipper still has it. `--keep-shortcuts` leaves it with Klipper
  and `plasma-fusion restore` gives it back.
- **Quick Settings can be edited**: the pencil in the sheet's header (in the tablet row in tablet
  posture) shows a remove badge on every tile and a tray of hidden tiles below. Drag a tile by mouse
  or touch to move it, or press Ctrl with the arrow keys; remove it with its badge or Delete, add it
  back from the tray, or Reset to defaults. The order is the same in every Quick Settings widget on
  every screen, and the sheet stays one page. Tiles that appear only when they apply (Disks &
  Devices, Wi‑Fi hotspot, Charge limit, Tablet mode) still do; a hidden one never shows. A tile
  added in a later release appears after the tile it follows by default, wherever that tile now is.
- The notification history in Quick Settings and in the tablet Notification Centre is **grouped by
  app**, as in Plasma's own applet: an app's header with Configure and Close Group, its two newest
  notifications and "Show N More". Notifications show their **images** (beside the text, in the
  body, and a preview of a linked file such as a screenshot, which opens it), can be **answered in
  place** when the app offers an inline reply, and have a **Configure** button for the app's
  notification settings. A finished file copy offers **Open** and **Open Containing Folder**, a
  failed one says why, and a running one can be paused and resumed where the app allows it. Cards
  work from the keyboard: Return runs a card's action, Delete closes it, and the Notification
  Centre's card menu also opens with a right click or the Menu key.
- **Do Not Disturb** offers Plasma's durations: for 1 or 4 hours, until this evening, until tomorrow
  morning, until Monday (on Fridays and Saturdays) or until turned off. Its "Until" time follows
  the clock (a Do Not Disturb until Monday showed just "On"), and it names the application that
  turned it on ("While Kdenlive is active").
- The **Power mode** tile has a chooser behind its chevron, as Plasma's Power and Battery widget:
  the daemon's profiles with the active one checked, Performance listed as unavailable with the
  reason while the computer is on a lap or too hot, and the applications holding a profile. A click
  on the tile now switches between Balanced and the last other profile instead of cycling, so going
  from Balanced to Power saver no longer passes through Performance.
- **Keep awake** can run for 1 hour, 4 hours or until a chosen time, besides until turned off; the
  tile and the status pill's tooltip show the time left. The timer runs with the sheet closed; like
  Plasma's own Keep awake, it ends when plasmashell restarts.
- An open vault, queued print jobs, presentation mode or a second screen, and the input-method
  switch show their stock items in the top bar while they are active, and hide again when passive,
  still without the tray's expander arrow. Before, they were hidden even while active. Existing
  layouts get this without a reset.
- Optional **system meters** for the top bar: the processor load, the memory in use, the download
  and upload rates and the processor temperature, in a pill drawn like the status pill, with a
  pop-up for a few more values and System Monitor. They are off: turn them on with "System meters
  in the top bar" in the Plasma Fusion settings, or add "Plasma Fusion System Meters" from Add
  Widgets, and choose the meters in its settings. They read Plasma's own sensors, read nothing
  while an active full-screen window covers the bar, the screen is locked or the bar has no room
  for them, and update half as often in power saver and a quarter as often on a nearly empty
  battery.
- The launcher has a **Recent** chip with the apps used last and the most used ones ("Recently
  used", "Often used"), from the same history as Kicker's, and a **Places** chip with the file
  manager's places, the removable drives (a click mounts and opens one) and the recent folders, as
  in Kickoff's Places tab. Both work with the keyboard like the categories.
- Hiding an app in the launcher works: its menu offers Kicker's Hide Application and, for the apps
  of that list, Unhide Applications in this Submenu. Before, neither appeared and the hidden list
  had no effect. The launcher's settings list the hidden apps with a Show button each and Show All.
- **Alt+F2** opens KRunner again, with all of its search plugins; Meta+S, Meta+Space and Alt+Space
  still open the launcher. The update gives the key back once, while the launcher still has it and
  KRunner has no key; `plasma-fusion restore` undoes it. The launcher's search ends with "Search …
  in KRunner", which opens KRunner with the same query. The dock's Search button now opens the
  launcher's search, like the search keys (before, KRunner, with other plugins); KRunner can still
  be chosen in the dock's settings.
- The dock shows the **progress of file transfers** on the app's icon: a copy in Dolphin, a download
  or any other job Plasma's notifications track, as the stock task manager does.
- The lock screen offers **Restart** and **Shut Down** next to Sleep, Hibernate and Switch User,
  wherever the session may restart or shut down (the log-out screen's rule). Both ask first and
  stay off while a program holds logind's block on shutdown; the question names no program or user,
  since anyone at the locked screen can open it (KDE wishlist 336369).
- On Plasma 6.8 the lock screen offers the other ways to unlock the system has (**smartcard,
  fingerprint, face, security key**) as links under the password field; the way used last time is
  kept, and one that stops working falls back to the password with a message. Before, the password
  was forced. It also asks the greeter to authenticate again while the prompt is shown, so a quick
  key press after locking no longer leaves the password field unanswered, and Restart and Shut Down
  are translated there.
- With two or more screens on Plasma 6.8, the first correct password unlocks: the screen locker
  crashed while closing and locked once more, and one screen showed no wallpaper.
- On Plasma 6.8 the log-out screen shows its buttons on the screen with the pointer only and moves
  them with it, as Plasma 6.8 does, without its errors about the screen size.
- Snapping recognises KWin's quick tiles without relying on their number or order (ready for
  Plasma 6.8's tiles), and the snap preview no longer starts processes inside KWin each time it
  appears.
- **Meta+Shift+T**, and a button next to the screenshot button in Quick Settings, copy text from the
  screen: Spectacle's area selection opens, and Extract Text copies the text. The key is set only
  when nothing else uses it; restoring removes it.
- Scrolling a page no longer changes the volume, the keyboard layout or the workspace when the wheel
  is still turning as the pointer passes over the top bar's status or clock pill; turning the wheel
  after resting on a pill works as before.
- The Quick Settings sheet fits its content again. On the first opening after login the page was
  drawn 14 px too low and its last row of tiles, or a page's button, was cut off; after a scale
  change, or a notification that came or went while the sheet was closed, it opened at its old
  height.
- Meta+N (the notification list) works right after the setup; before, it did nothing until the
  next login.
- The tablet home screen's edit mode is seen by the desktop again, which keeps the widgets' tap area
  up to date while they move, and plasmashell no longer logs "ReferenceError: homeLoader is not
  defined" at every start in tablet posture.
- The clock's settings open without warnings in the log, and Apply on one of its pages no longer
  writes back a value that another page, or the widget itself, changed while the page was open.
- On Plasma 6.8, Plasma no longer crashes again and again at login after a monitor with a top bar
  was unplugged: the tablet-mode script, the Plasma Fusion settings page and `plasma-fusion setup`
  leave panels whose screen is gone alone (reading their size crashed plasmashell 6.8), and
  `plasma-fusion setup` no longer takes such a layout for a foreign one and resets it. Plasma Fusion
  0.4.x has the same crash on Plasma 6.8. The tablet panel sizes are applied again when plasmashell
  answers late at login.
- The Plasma Fusion settings page waits up to 25 s for the Plasma shell instead of 5 s: right after
  the shell restarts, "Top bar on every screen" and the system meters switch no longer report "Did
  not receive a reply" for a change that is made, and the page keeps drawing and shows it is busy
  while it waits.
- A timed Do Not Disturb no longer ends while Plasma itself holds it for a full-screen window or
  mirrored screens: Plasma's own Notifications applet ends a timed one, and Quick Settings only sets
  the time (it also refuses a time already past).
- After a restart, Quick Settings on several screens take the shared settings changed last, not
  those of whichever widget loaded first.
- `plasma-fusion update` no longer undoes what you changed in the layout: a top bar you made
  translucent ("Solid top bar next to windows" off), a tray item you set to "Always shown", a pen
  menu you removed and a desktop you switched stay as they are, and an update that has nothing to
  migrate no longer restarts the Plasma shell (which also ended Keep awake). Disks & Devices turned
  back on in the tray stays on after the update that first hid it.
- A Glass level or dock magnification chosen in the Plasma Fusion settings while the battery is
  nearly empty is now what the widgets and blur get when the battery recovers; before, they got
  the level from before and blur could stay off.
- Top bars added for a newly connected screen, by "Top bar on every screen", by `plasma-fusion setup
  --screens` and by Add Panel follow the Glass level and "Solid top bar next to windows" (with Glass
  Solid or High contrast their Notification Centre was blurred), and a layout rebuilt by the setup
  or by System Settings' Global Theme follows them and "Top bar on every screen" too. Top bars
  added in power saver or on a nearly empty battery get the lighter tier at once.
- The on-screen keyboard stays available after an update when its policy is "On touch".
- "Reset Fusion layout" gives the pen menu Meta+Shift+W only when it had it, and `plasma-fusion
  restore` frees the keys of widgets the restored layout does not have.
- A swipe from the right edge in tablet posture opens Quick Settings on the touch screen, and no
  request opens it on every screen at once any more.
- The desktop's CPU and memory card shows memory in binary units as System Monitor does ("6.1 /
  15.3 GiB"), like the new system meters; before, it showed GiB labelled "GB" with the total
  rounded up, so a full memory read "15.3 / 16 GB" next to 100 %.
- Uninstalling restores the login screen also when Plasma Fusion's look was written without its
  mark (into a file that had a [Greeter] group, or rewritten since by the Login Screen settings),
  and `plasma-fusion restore --help` shows its usage instead of the whole script.
- Glass set to Solid in the Plasma Fusion settings (also chosen by High contrast, and by the power
  service on a nearly empty battery) now reaches the tablet launcher sheet and the Notification
  Centre: they show a plain tint instead of the blurred wallpaper. Before, the setting was written
  to the widgets but neither of them read it.
- The Overview hot corner turned on in the Plasma Fusion settings (or under System Settings >
  Screen Edges) stays on when the setup runs again; before, every run without `--hot-corner`
  turned it off.
- Do Not Disturb "Until tomorrow" chosen after midnight ends at 06:00 that morning, not at 06:00 the
  day after (29 hours from 01:00).
- The dock's window previews no longer flicker and restart their live thumbnails whenever a
  window title or the active window changes while they are shown (a terminal printing, a browser
  loading a page): only the card that changed is updated.
- Uninstalling with the installer also puts back the login screen and removes the boot splash when
  Plasma Fusion's root tools applied them, before the packages go; before, the login screen was
  left pointing at the removed theme and wallpaper. The installer offers the login screen step only
  where plasma-login-manager is installed (not on SDDM systems, where the tool stops).
- Quick settings, its tablet policy and the pen menu run a command again when the same one is still
  running, and every caller gets its answer: before, the second run was dropped, and at start-up in
  tablet posture one of the two reads of the window mode and the tablet mode never answered.
- The settings dialogs of quick settings and the dock open without warnings in the log again, and
  Apply in quick settings' dialog no longer writes back a value another part changed while it was
  open (the airplane-mode radios, the glass level).

## 0.4.0 (2026-10-09)

Tested with Plasma 6.7 (6.7.5) and the Plasma 6.8 beta (6.7.91 on Fedora 44 and Arch), like 0.3.1.
Packaged as before for Fedora 44 and 45 (Copr), Arch (AUR), Ubuntu 26.10 (PPA), Debian testing and
KDE neon (.deb) and NixOS (flake); on an untested Plasma series the parts that depend on Plasma
internals stay off until an update.

- Updating now replaces the desktop's QML at the next login. The Fedora packages of 0.3.0 and
  0.3.1 gave their files the same time stamps, and Qt reuses its compiled copy of a QML file while
  the file's time stamp is unchanged: after updating from 0.3.0, KWin and Plasma kept running
  0.3.0's snap script and dock, so 0.3.1's snap-edge and Calendar tile fixes did not take effect.
  Every QML and JavaScript file now carries a time stamp derived from its content, in the Fedora
  and Debian packages; the next update also replaces the compiled 0.3.0 copies 0.3.1 users still
  run.
- `plasma-fusion restore` (the uninstaller's first step) returns once the restarted shell is up, as
  the setup does: logging out right after it no longer brings kded and the portals back during the
  teardown, where a portal crashed (seen on Arch with Qt 6.12).
- The clock calendar gains selected-day events, event dots, calendar-provider/resource settings,
  Open calendar and a native KOrganizer Add event action. Calendar apps continue to own sync,
  recurrence and reminders; the date grid remains usable without them.
- Quick Settings adds microphone/input volume and mute, input-device selection, and independent
  application playback/recording volume, mute and device routing in the Sound page.
- The clock offers optional seconds and searchable world-clock time zones, shown with their local
  dates in the calendar popup; the panel's system time zone remains unchanged.
- Quick Settings gains a **Keep awake** switch to manually block sleep and automatic screen
  locking until turned off. A coffee-cup indicator stays visible in the status pill while active;
  configured timeouts and other applications' inhibitors are preserved.
  Its chevron opens **Sleep blockers**: the applications blocking sleep or screen locking, their
  reasons, and a box to block or allow each request.
- **Disks & Devices** is back in the bar: while a USB drive, memory card, camera or phone is
  connected, a drive icon shows in the status pill and Quick Settings has a Disks & Devices tile and
  page to open, mount or safely remove it, with free space and the reason when removing fails. A
  new device opens the page, as Plasma's own Disks & Devices does (an option in the widget's
  settings). Before, the stock item was hidden and removable drives were not reachable from the bar.
- Quick Settings adds a **Wi‑Fi hotspot** tile on Plasma's own hotspot (the Networks applet's
  settings). It says why when the radio can't host one, for example when the only Wi‑Fi radio
  carries the connection; the Wi‑Fi page starts and stops it and shows its name and password.
- The dock shows **window previews**: resting on a running app shows its windows with live
  thumbnails; click a preview to switch to that window, or close it from there. An option in the
  dock's settings turns them off.
- A dock app that plays sound shows a small speaker on its icon; click it to mute or unmute the app
  (also **Mute** in its menu).
- The dock's app menu adds what Plasma's task manager offers: the app's own actions (such as
  Firefox's New Private Window), its **Recent Files**, **Move to Desktop**, **Show in Activities**
  and **More** window actions (Keep Above Others, Fullscreen, No Titlebar and Frame...). The
  launcher's item menu can **Keep in Dock** an app.
- Choosing an entry in the launcher's right-click menu (Pin, Unpin, an app's actions) did nothing;
  it now runs.
- With more than one screen, every screen's top bar now has the status icons, the bell and Quick
  Settings, not only the main one. Meta+A and a newly connected drive open Quick Settings on the
  screen you are using, and its settings are the same on every screen. Existing top bars on other
  screens get them at the next login; a status icon you remove from them stays removed.
- Switching off "Top bar on every screen" in the Plasma Fusion settings now lasts: before, the bars
  came back at the next screen change.
- The touch-gestures card closes when tablet mode ends before it was dismissed (it shows again the
  next time) instead of staying over the laptop desktop.
- On the tablet home screen, files on the desktop no longer show among the apps: the desktop's
  file layer stayed loaded after the first start. A file dropped there now offers widgets, as on a
  desktop without icons.
- Quick Settings keeps a volume set above 100 %: one scroll step on the status pill no longer
  lowers it to 100 %. With Plasma's "Raise maximum volume" the volume sliders now reach 150 %.
- Quick Settings' Wi‑Fi page has an **Airplane mode** switch, as Plasma's Networks widget: it turns
  Wi‑Fi, mobile data and Bluetooth off and back on.
- The keyboard layout badge in the top bar lists the layouts on right-click (or press and hold) to
  choose one, and the mouse wheel switches through them, as Plasma's Keyboard Layout widget.
- The launcher's account row opens a menu with Account Settings, **Switch User** and **Log Out**;
  where the computer can hibernate, the Sleep button's menu offers **Hibernate**.
- The Power mode tile explains itself as Plasma's Power and Battery widget: it skips Performance
  while the system holds it back (on a lap, too hot) and says why, names applications that requested
  a mode, and shows when a switch was refused.
- Quick Settings has a **Brightness** page (the chevron next to the brightness slider) with a
  slider for every display that can be dimmed and the **keyboard backlight**, as Plasma's Brightness
  widget.
- Quick Settings' Sound page has a menu on each device (the "⋯" button or right-click) to choose its
  **port** (speakers, headphones) and the sound card's **profile** (HDMI, analog, Pro Audio), as
  Plasma's Audio Volume widget.
- The media card in Quick Settings has a **seek bar** with the track's time and, when several
  players run, a row of the players to **choose one**, as Plasma's Media Player widget.
- Quick Settings lists **VPN** connections (including WireGuard) on the network page: a click
  connects or disconnects. On a computer without Wi‑Fi the Wi‑Fi tile opens the VPN list.

## 0.3.1 (2026-10-06)

Tested with Plasma 6.7 (6.7.5) and the Plasma 6.8 beta (6.7.91 on Fedora 44 and Arch), like 0.3.0.

- Snapped windows fill the work-area edges instead of leaving desktop strips around them. The
  configured gap remains between neighbouring windows, including the Meta+Z thirds and rows.
- The Calendar tiles' live date no longer stays on yesterday's date after the computer wakes from
  suspend: the midnight timer re-arms in short steps instead of one long interval (Qt timers pause
  across suspend). The launcher tile now also only keeps a timer while a Calendar tile needs one.

## 0.3.0 (2026-10-06)

Tested with Plasma 6.7 (6.7.5) and the Plasma 6.8 beta (6.7.91 on Fedora 44 and Arch).
Plasma 6.8 support comes from that beta testing; anything Plasma 6.8.0 final needs will
come in a follow-up release.

- The greeter's wallpaper can match the lock screen's treatment (`greeter-apply.sh --login-image
  dimmed`); the other choices are the Login board's blur with its veil (the default) and the same
  blur without it. The greeter's clock and layout stay compiled into plasma-login-greeter.
- The Plasma Fusion settings module gains an Icons section (Designed tiles / Real app icons) and a
  Lock & Login section (notification cards and titles on the lock screen). High contrast now reaches
  applications that follow the XDG settings portal, and the generated reference palette kits
  (`docs/parts/consistency.md`) let apps built on other toolkits match the theme.
- The live date patch on the Calendar tiles no longer shows as a seam: it paints the tile art's
  own colours. The launcher shows Merkuro Calendar's live date again (its app list had a typo),
  and GNOME Calendar keeps its own tile art: the patch only covers tiles that carry the art's
  fixed SEP 28.
- The dock shows one tile per app: on a system without a web browser, the Browser pin
  (`preferred://browser`) resolves to whatever handles HTML's `text/plain` parent type (Kate on a
  minimal install) and the dock showed two identical Kate tiles. A `preferred://` pin that
  resolves to an app pinned explicitly is hidden while the explicit pin stays; it reappears once
  the system has a real app for the role.
- Setup waits until plasmashell has finished redrawing before it restarts it: a shell stopped
  right after a live theme change could crash on exit while it still compiled the new theme's
  shaders (seen with Mesa's software renderer in virtual machines).
- On Arch, `install.sh uninstall` also removes the `plasma-fusion-debug` package that an AUR
  helper installs.
- Ready for Plasma 6.8 (tested with the 6.8 beta): menus and drop-down lists are readable in
  Plasma Fusion Light; the lock screen asks for the password even when the stock lock screen last
  unlocked another way; split screen from the home screen and the launcher works again; the dock's
  Meta+Alt+1..9 keys go through Plasma Fusion's own shortcuts; the tablet navigation starts from a
  defined state.
- The window decoration supports the shadow-only style of Plasma 6.8 when built against
  KDecoration 6.8: windows with the "Only shadow" window rule get the Plasma Fusion shadow and
  outline without a title bar, instead of falling back to the app's own decoration. Builds against
  Plasma 6.7 are unchanged.
- The log-out screen is Plasma Fusion's again on Plasma 6.8: 6.8's log-out greeter reads the
  log-out QML from the shell package, so the screen ships in the org.plasmafusion.lockshell shell
  package and the Plasma Fusion lock screen setup starts the greeter with that package through a
  per-user D-Bus service override. Plasma 6.7 is unchanged (its greeter reads the Global Theme).
- The launcher's Calendar tile shows today's month and day over the tile art (as the dock
  already did) instead of the art's fixed SEP 28.

## 0.2.0 (2026-10-03)

The first release. Tested with Plasma 6.7 (6.7.5 on Fedora 44, Arch, Ubuntu 26.10 and KDE neon,
6.7.4 on Debian testing).

- Packages for every system from one source and one version: `plasma-fusion` (themes, widgets,
  icons, fonts, KWin scripts, the setup tools) and the compiled window decoration, settings page and
  tablet navigation. Fedora 44 and 45: Copr `archledger/plasma-fusion`. Arch and derivatives: AUR
  `plasma-fusion`. Kubuntu / Ubuntu 26.10: `ppa:archledger/plasma-fusion`. KDE neon and Debian
  testing: the release's `.deb` packages. NixOS (unstable): the flake or the module.
- An installer for all of them: `curl -fsSL
  https://github.com/archledger/plasma-fusion/releases/latest/download/install.sh | sh`
  (docs/parts/installer.md). Release files are checked against the signed `SHA256SUMS`.
- The `plasma-fusion` command: `setup`, `update`, `status`, `restore`, `drop-user-copy`.
- The login check records only the tested Plasma series as tested: on a newer Plasma the parts
  that depend on Plasma internals stay off until a Plasma Fusion update, and a package update with
  new settings brings a notice to run `plasma-fusion update`.
- Running setup again keeps your light, dark or automatic choice.

Not covered: the boot splash and the login screen styling are for Fedora only; the tablet
navigation needs a rebuild after every KWin update (Copr and the PPA rebuild it, AUR users rebuild
the package; the login check keeps it off until then).
