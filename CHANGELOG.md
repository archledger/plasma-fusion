<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Changelog

Newest first. Each release lists the Plasma series it was tested with and the systems it supports.

## [Unreleased]

- **Drop-down scratchpad & sticky-floating KWin script (`plasmafusion-scratchpad`):**
  - Added the `plasmafusion-scratchpad` declarative KWin script providing a configurable top
    drop-down or centered overlay scratchpad slot (`WidthPercent`, `HeightPercent`, `Position`,
    `AutoHideOnBlur`) and a paired Always-on-Top sticky-floating toggle, registering three unbound
    KWin shortcuts (`Plasma Fusion: Toggle Scratchpad`, `Plasma Fusion: Assign Window to
    Scratchpad`, and `Plasma Fusion: Toggle Sticky Floating Window`) across build, packaging,
    setup, profile restore, login safe-mode gate, and v2 settings/CLI shortcut portability.
- **Always-on-Top highlight border (`plasma-fusion-decoration` & `kcm_plasmafusion`):**
  - Added a pixel-snapped outer focus highlight border (`plasmafusionrc [Decoration]
    KeepAboveBorder`, default `true`) around non-maximized windows pinned Always on Top using the
    matching `[Colors:Window] DecorationFocus` token with zero geometry shift (for windows using
    Plasma Fusion's server-side or shadow-only decoration).
  - Exposed **Highlight Always-on-Top windows** (`keepAboveBorder`) in `kcm_plasmafusion` (Windows
    & Input > Windows) and v2 profile export/import (`kcm_plasmafusion` and `plasma-fusion export` /
    `import`).
- **Placement & dynamic-tiling ergonomics (`plasmafusion-placement`):**
  - Excluded Always-on-Top windows from dynamic tiling (`eligibleForMaster`, `eligibleForStack`,
    `eligibleDormant`), connected `keepAboveChanged` to detach pinned windows cleanly from tiled
    layouts, excluded `skipTaskbar`/`skipSwitcher` windows from placement memory, and ignored
    sticky-floating, pinned, and scratchpad windows in dwindle overflow vacancy checks.
- **Named Workspace Sets (3+ apps):**
  - Generalized 2-app App Pairs to named multi-app Workspace Sets (1–12 apps across virtual
    desktops and monitors) via `plasma-fusion workspace-sets <list|show|save|open|remove>` and the
    bundled `plasma-fusion-workspace-set` helper (14 named slot presets plus explicit fractional
    coordinates, live KWin window capture, `--reuse` / `--new` modes, optional
    `org.plasmafusion.workspaceset-<id>.desktop` entries, atomic `0600` + `O_NOFOLLOW` storage,
    and shell-free launching) while keeping existing `org.plasmafusion.pair-*` App Pairs unchanged.
  - Wired KWin `plasmafusion-placement` (`WorkspaceSets.js`) capture/apply IPC with late Wayland
    configure protection, Launcher 2.0 `workspace-set:<slug>` Quick Keys and command-palette
    matching, and optional v2 profile `"workspaceSets"` export/import parity across
    `plasma-fusion export`/`import` and System Settings (`kcm_plasmafusion`).
- **Wayland Drag-and-Drop Staging Shelf (`org.plasmafusion.dragshelf` + `plasma-fusion-dragshelf`):**
  - Added a local-first Wayland staging shelf to the top bar's right cluster (immediately before
    Live Chips across fresh layouts, multi-screen `ensure-topbars.js`, Add Panel top-bar templates,
    and idempotent `fusion-config.sh` migration Step 8 recorded in `plasmafusionrc [Setup] DragShelf`).
  - Added a 22 px top-bar `DropArea` chip and floating `PlasmaCore.Dialog` pocket (`ShelfPocket`)
    with KWin 6.8.4 `SeatInterface` DnD survival guards (deferred hide during active drags, no flag
    flips while hovering, orphaned-drop rejection), outgoing `Drag.Automatic` RFC 2483
    `text/uri-list` handles (per-file and **Drag all**), Reveal in Dolphin (`FileManager1.ShowItems`),
    Copy Paths (Klipper), bounded local ZIP creation, XDG `kio/servicemenus/*.desktop` action
    discovery and shell-free execution, and strictly user-initiated KDE Connect / LocalSend sending
    with zero background polling or unsolicited `kdeconnectd` activation.
- **Live Chips 2.0 (`org.plasmafusion.livechips`, `plasma-fusion-v4l2-readers`):**
  - Added an opt-in **Always show the Live Activity pill** toggle (`alwaysShowIsland`) in both
    widget settings, System Settings (`kcm_plasmafusion`), and v2 exported profiles, keeping the
    floating island visible below the top bar whenever privacy indicators, recordings, Keep awake,
    music, or paired-phone battery are active without requiring top-bar auto-hide.
  - Filtered `.monitor` desktop-audio loopback streams out of the microphone indicator to eliminate
    false microphone-in-use alerts during screen recording or audio visualization.
  - Added direct `/dev/video*` camera reader detection via the pure-Python `readlink`-only
    `plasma-fusion-v4l2-readers` helper (never opening device nodes), interactive Camera **Focus** /
    confirmation-gated **Close** actions, expandable **SSH** session details with **Disconnect**,
    and a passive paired-phone battery chip (`Solid`/UPower + `DBusServiceWatcher` on
    `org.kde.kdeconnect` with zero `kdeconnectd` activation).
- **Global Mic & Camera Kill Switch & Pre-Call Check (`org.plasmafusion.quicksettings`, `plasma-fusion-camera-kill`):**
  - Added an opt-in *Mic & Camera* (`precall`) Quick Settings tile, `PreCallPage` popover with live
    microphone peak meter (`VolumeMonitor` bound only while visible) and strictly opt-in
    `Loader`-gated camera preview (never auto-started on open or hover), and a zero-root software
    camera kill switch (`plasma-fusion-camera-kill`) backed by a user WirePlumber 0.5 drop-in plus
    active PipeWire link disconnection.
  - Registered an unbound global KWin shortcut (`Plasma Fusion: Toggle Mic and Camera Kill Switch`,
    carried in v2 exported profiles).
- **One-Click Presentation Privacy Curtain (`plasma-fusion-presentation`, `plasmafusion-presentation`):**
  - Added an opt-in *Presentation* (`presentation`) Quick Settings tile, `PresentationPage` controls,
    an unbound global KWin shortcut (`Plasma Fusion: Toggle Presentation Mode`), and the atomic
    crash-safe `plasma-fusion-presentation` orchestrator coordinating strict Do Not Disturb,
    zero-position-loss desktop icon hiding (`org.plasmafusion.desktop` `presentationHideIcons`),
    app-class screencast exclusion (`plasmafusion-presentation` KWin script), temporary
    *Presentation* virtual desktop + ScreenCast portal probe, and Reduced-Motion-aware pointer
    spotlight/click ripples.

## 0.11.0 (2026-12-17)

Tested with Plasma 6.7 and 6.8: Fedora 44's Plasma 6.8.4 (KDE Frameworks 6.33, Qt 6.11.3) in the
release tests, whose matrix covers Arch (Plasma 6.8.4, KDE Frameworks 6.33, Qt 6.12.1), Ubuntu 26.10
(6.7.5), Debian testing (6.7.4), KDE neon (6.8.4) and NixOS as well. Packaged as before for Fedora
44 and 45 (Copr), Arch (AUR), Ubuntu 26.10 (PPA), Debian testing and KDE neon (.deb) and NixOS
(flake), as seven packages (plus the optional eighth notification applet on Fedora 44 and later);
the supported and refused systems are unchanged. The opt-in full profile on Fedora 44 and Arch
Linux now pins the KWin fork's `v6.8.4-pf2` (`6.8.4-3.fc44.pf2` on Fedora 44, matching Arch's
`kwin-fusion 6.8.4.pf2`). Thanks to @jmber for the configurable Quick Settings pop-up width request
(#331).

- **Clipboard & Snippets 2.0 (#342):**
  - Added a local Snippets tab inside the clipboard sheet with safe offline date/time tokens, a
    one-action *Save as snippet* flow from clipboard history, and a *Plain text* formatting strip
    available both per row and via `Ctrl+Meta+Alt+V` (keeping the zero-privilege Wayland OSD
    boundary without synthetic input injection).
  - Added `Alt+1`–`Alt+9` quick-pick shortcuts with `Alt`-hold row badges.
- **Launcher 2.0 (#343):**
  - Added keyboard-addressable category tabs, user-toggleable local KRunner providers (including
    open browser tabs via `plasma-browser-integration`), user-defined Quick Keys and aliases,
    direct OS setting toggles, and contextual result actions including launching applications on a
    dedicated GPU (`plasma-fusion-gpu-launch`).
- **Quick Settings daily ergonomics, battery telemetry, persistent charge limits & popup width
  (#331, #332, #344, #345):**
  - Made the Quick Settings desktop pop-up width configurable (`356–560 px`) in both the widget
    configuration and System Settings (`kcm_plasmafusion`), fixing 356 px overflow while preserving
    multi-panel sync.
  - Added Bluetooth A2DP profile lock with an inline codec badge; an interactive VPN, WireGuard,
    and Tailscale exit-node tile and drawer; an Airplane Mode tile; a Force Tablet Mode override
    and manual on-demand on-screen keyboard toggle in laptop posture; an Accessibility and Bedside
    Grayscale quick drawer; and `DEFAULT_HIDDEN` + edit-mode persistence for newly added tiles.
  - Added UPower live wattage, battery health, and cycle-count readouts (with zero background
    polling while the sheet is closed) paired with reboot- and resume-persistent battery charge
    limit enforcement across all six packaging channels (`plasma-fusion-charge-limit` static
    systemd service, udev rule, and `system-sleep` hook, TLP-safe).
- **Capture and preview extensions on existing compiled helpers (#346, #347):**
  - **Quick Look (`plasma-fusion-quicklook`):** added off-GUI streaming `libarchive` archive
    listings (explicit format/filter allowlist, zero disk extraction, traversal warning badges,
    ZIP-backed office/package exclusion, FIFO/non-regular file guard), hardened offline
    GitHub-flavored Markdown rendering (`QTextDocument::MarkdownNoHTML`, image placeholders,
    process-wide deny-all `OfflineNetworkAccessManagerFactory`, `Rendered`/`Source` toggle), and
    BOM-aware RFC 4180 CSV/TSV tables with frozen headers and delimiter auto-detection.
  - **CopyText (`plasma-fusion-copytext-overlay` and `plasma-fusion-copytext`):** added a unified
    pure-QtQuick mode strip (`StartMode(ocr|pin|color|qr)` while preserving `Start()`), floating
    `LayerShellQt::LayerTop` Pin-to-Screen screenshot windows (drag, zoom, opacity, copy, atomic
    PNG save, bounded count/memory), a freeze-zoom `15x15` OKLCH/HEX/RGB color picker with arrow
    nudging, in-process `ZXing` (with `zbarimg` fallback) QR/barcode decoding that never auto-opens
    URLs, and an async OCR language selector persisted to `spectaclerc` (`--lang` / `--mode` CLI).
- **Profile portability, decoration safe-mode gate & guided tiling presets (#305, #348, #349):**
  - Extended the login safe-mode gate (`plasma-fusion-gate.sh`, `fusion-config.sh`, `plasma-fusion
    status`, and Arch rebuild hooks) to cover `plasma-fusion-decoration` against its
    `built-against/decoration` (`kdecoration=` and `qt=`) record with zero extra login queries,
    falling back safely to Aurorae or Breeze on mismatch and restoring automatically once a
    matching build is installed (#305).
  - Added `plasma-fusion export` and `import` CLI commands sharing an expanded v2 JSON profile
    schema with `kcm_plasmafusion` (`settings`, optional `layout`, allowlisted `shortcuts`,
    pinned `appPairs`, `quickSettings`, and `snippets`; backward-compatible with v1; 8 MiB,
    symlink/non-regular, and `0600` atomic write hardening).
  - Added guided zero-collision shortcut presets (`off`, `vim`, `arrows`) for the unbound
    dynamic-tiling actions in both `kcm_plasmafusion` and `plasma-fusion tiling-shortcuts`.
- **Full-profile KWin pin advance (`v6.8.4-pf2`):**
  - Advanced Fedora 44's `%global kwin_full_pin` from `6.8.4-1.fc44.pf1` to `6.8.4-3.fc44.pf2`
    (`archledger/kwin` `v6.8.4-pf2`), aligning Fedora 44 with the Arch `[plasma-fusion-full]`
    repository.
- **Documentation, CLI ergonomics, licensing, and security hardening (#335, #336, #337, #338,
  #339, #340, #341):**
  - Added a role-based user handbook (`docs/user/`), `docs-lint.py` width and link checks,
    overhauled README visuals and verified install flows, fixed CLI `--help` and packaged recovery
    commands, tightened licensing metadata and Debian/Nix full-profile packaging, and hardened
    `portal-login` fuzzing, installer C helpers, user units, and helper path checks.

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

## Older releases

Earlier releases (`0.2.0` through `0.8.1`) are preserved verbatim in
[`docs/changelog-archive.md`](docs/changelog-archive.md).
