# Architecture

How Plasma Fusion is put together: where each part comes from, how it is built and installed, what
runs where, and where it keeps its state. Each part has its own page in [`parts/`](parts/); this
page links them. The names and install paths of every part are in the naming table of
[`PLAN.md`](PLAN.md).

Plasma Fusion is a set of KDE Plasma 6 add-ons: themes, widgets, KWin scripts, a lock screen,
user services and compiled plugins. Plasma, KWin, System Settings, Qt 6 apps, Dolphin, the screen
locker and Plymouth load them in their usual places. Quick Look and Copy Text's selection overlay
run as separate programs.

## Layers

```
design/boards/*.dc.html          the 36 design boards: every colour, size and drawing
        |
        v
generators/<part>/  (Python)     draw what can be drawn: icons, cursors, wallpapers, Plasma style
packages/<part>/   (hand-written) QML widgets, KWin scripts, lock shell, colour schemes, helpers
packages/common/   (shared QML)  one copy of each shared block, copied into each package at build
        |
        v
tools/build.sh -> tools/build.d/NN-<part>.sh
        |              (QML lints first; each part writes only below the stage)
        v
stage/home/                      a HOME tree: .local/share, .local/libexec, .config
        |
        +--> per user:   tools/device/fusion-config.sh --install stage/home
        |                (backup, copy into ~/.local, configure the session, login check)
        +--> system:     packaging/ -> 8 core packages per channel (1 shared, 7 compiled)
                         plus optional notifications on Fedora 44+; docs/PACKAGING.md
                         scripts/install.sh selects the channel; each user runs plasma-fusion setup

packages/{decoration,style,kcm,navigation,quicklook,copytext,launcherentry,notifications}-cpp/
        -> compiled plugins & programs against KDE/Qt libraries (8 CMake projects)
tools/system/  (run as root)     login greeter styling, boot splash install, Arch full-restore
```

### Design boards

The 36 boards in [`design/`](../design/README.md) are HTML canvases. Generators and hand-written
code take their numbers from them; the board decides when the two disagree.

### Generators

`generators/<part>/` are Python programs (standard library and Pillow; PySide6 where Qt's own SVG
renderer must check the result; NumPy for the boot splash). They write SVG, PNG, Xcursor and font
files: icon themes ([`parts/icons.md`](parts/icons.md)), cursor themes
([`parts/cursors.md`](parts/cursors.md)), wallpapers and fonts
([`parts/foundation.md`](parts/foundation.md)), the Plasma style
([`parts/plasma-style.md`](parts/plasma-style.md)), the Aurorae window decoration
([`parts/decoration.md`](parts/decoration.md)), Global Theme previews and the splash background
([`parts/lookandfeel.md`](parts/lookandfeel.md)), and the boot splash
([`parts/plymouth.md`](parts/plymouth.md)).

### Hand-written packages

| Kind | Where | Loaded by | Page |
|---|---|---|---|
| Colour schemes, Konsole and Kate themes, GTK colours | `packages/color-schemes`, `konsole`, `ktexteditor`, `gtk` | Plasma, the apps | [`foundation.md`](parts/foundation.md) |
| Global Themes (dark, light), desktop layout script, splash, layout templates | `packages/look-and-feel` | Plasma's Global Theme machinery, plasmashell | [`lookandfeel.md`](parts/lookandfeel.md) |
| Shell widgets (plasmoids): top bar, drag shelf, live chips, quick settings, launcher, dock, desktop cards, pen menu, desktop and tablet home screen | `packages/plasmoids/org.plasmafusion.*` | plasmashell | [`shell-topbar.md`](parts/shell-topbar.md), [`shell-dragshelf.md`](parts/shell-dragshelf.md), [`shell-livechips.md`](parts/shell-livechips.md), [`shell-quicksettings.md`](parts/shell-quicksettings.md), [`shell-launcher.md`](parts/shell-launcher.md), [`shell-dock.md`](parts/shell-dock.md), [`desktop-cards.md`](parts/desktop-cards.md), [`pen.md`](parts/pen.md), [`desktop.md`](parts/desktop.md) |
| Shared QML blocks (text scale, motion, tablet posture, glass, accent, icon tile, shadow, app-open zoom) | `packages/common` | copied into each package by `tools/build-lib/shared-qml.sh` | [`shared-blocks.md`](parts/shared-blocks.md), [`text-scale.md`](parts/text-scale.md) |
| KWin window switcher, snap layouts, attached dialogs, placement memory, tiling, opt-in dynamic workspaces, scratchpad, presentation privacy, snap outline, tablet window policy | `packages/kwin` | KWin | [`kwin.md`](parts/kwin.md), [`kwin-tablet.md`](parts/kwin-tablet.md) |
| Lock screen shell | `packages/lockscreen` | kscreenlocker's greeter | [`lockscreen.md`](parts/lockscreen.md) |
| SDDM login theme | `packages/sddm-theme` | SDDM (`sddm` greeter user, opt-in via `greeter-apply.sh`) | [`sddm.md`](parts/sddm.md) |
| Boot splash script | `packages/plymouth` | Plymouth (in the initramfs) | [`plymouth.md`](parts/plymouth.md) |
| Power tiers service | `packages/powerfx` | systemd user manager | [`powerfx.md`](parts/powerfx.md) |
| Familiar app icons service | `packages/appicons` | systemd user manager | [`app-icons.md`](parts/app-icons.md) |
| Charge-limit helper, polkit action & boot/resume persistence | `packages/power/charge-limit` | pkexec (from quick settings), static systemd unit/udev rule, `system-sleep` hook | [`charge-limit.md`](parts/charge-limit.md) |
| On-screen keyboard keys, per-app fixes | `packages/keyboard`, `packages/compat` | fusion-config.sh, the apps | [`keyboard.md`](parts/keyboard.md), [`compat.md`](parts/compat.md) |
| Saved app pairs helper | `packages/apppairs` | the app switcher, the home screen | [`apppairs.md`](parts/apppairs.md) |
| Named Workspace Sets helper | `packages/workspacesets` | launcher, `plasma-fusion workspace-sets` | [`apppairs.md`](parts/apppairs.md) |
| Camera activity detection, software camera control and presentation privacy helpers | `packages/livechips-v4l2`, `privacy-killswitch`, `presentation` | Live Chips, Quick Settings | [`shell-livechips.md`](parts/shell-livechips.md), [`shell-quicksettings.md`](parts/shell-quicksettings.md) |
| Settings writer (a setting the running session follows, and its change notification) | `packages/config-write` | quick settings, the pen menu, the dock, the power tiers, the setup tools | [`config-write.md`](parts/config-write.md) |
| Copy Text OCR Bash helper | `packages/copytext` | `plasma-fusion-copytext-overlay`, top bar, quick settings, clipboard sheet | [`copytext-cpp.md`](parts/copytext-cpp.md) |
| Captive-portal sign-in resolver | `packages/portal-login` | Quick Settings Wi-Fi **Sign in** action (click-initiated only) | [`portal-login.md`](parts/portal-login.md) |
| Discrete-GPU `.desktop` launcher & plain-text clipboard reader | `packages/gpu-launch`, `packages/clipboard-plain` | Launcher context menu; Quick Settings `Ctrl+Meta+Alt+V` | [`shell-launcher.md`](parts/shell-launcher.md), [`shell-quicksettings.md`](parts/shell-quicksettings.md) |
| Wayland Drag Shelf helper (URI inspection, Dolphin Service Menus, local ZIP, send targets) | `packages/dragshelf` | Drag Shelf top-bar widget (`org.plasmafusion.dragshelf`) | [`shell-dragshelf.md`](parts/shell-dragshelf.md) |

### Compiled parts

All six channels ship seven compiled C++ parts: five plugins, including the dock's LauncherEntry
QML module, and two programs. Fedora 44+ also builds the optional `plasma-fusion-notifications`
applet, the eighth compiled part and ninth package. Each part has a CMake project and CTest
suite. The `compiled` and `sanitizers` workflows cover all eight projects
([`parts/ci.md`](parts/ci.md), [`PACKAGING.md`](PACKAGING.md)).

| Part | Loaded by | Bound to | Page |
|---|---|---|---|
| `packages/decoration-cpp`: KDecoration3 window decoration "Plasma Fusion" | KWin | KDecoration3 & Qt 6 exact (`built-against/decoration`, `#305`) | [`decoration-cpp.md`](parts/decoration-cpp.md) |
| `packages/style-cpp`: QProxyStyle Qt Widgets / QQC2 style "PlasmaFusion" | Qt Widgets apps, Kirigami (`qqc2-desktop-style`) | Qt 6 exact, KF6 Config (`built-against/style`) | [`style-cpp.md`](parts/style-cpp.md) |
| `packages/kcm-cpp`: settings module `kcm_plasmafusion` | System Settings | KDE Frameworks | [`kcm-cpp.md`](parts/kcm-cpp.md) |
| `packages/navigation-cpp`: tablet gestures, a KWin effect derived from Plasma Mobile's task switcher | KWin | KWin's internal library, exact version | [`navigation-cpp.md`](parts/navigation-cpp.md) |
| `packages/quicklook-cpp`: Quick Look, `plasma-fusion-quicklook` (a program; its service menu) | Dolphin (Space, context menu), the desktop's context menu | KDE Frameworks, `libarchive` | [`quicklook-cpp.md`](parts/quicklook-cpp.md) |
| `packages/copytext-cpp`: capture overlay, `plasma-fusion-copytext-overlay` (OCR, Pin-to-Screen on `LayerTop`, OKLCH color picker, QR/barcode decoder; KWin's screenshot permission) | the session bus, started on demand (`plasma-fusion-copytext` / `Meta+Shift+T`) | KDE Frameworks, LayerShellQt, ZXing (optional) | [`copytext-cpp.md`](parts/copytext-cpp.md) |
| `packages/launcherentry-cpp`: `org.plasmafusion.launcherentry`, app badges and download progress | dock in `plasmashell` | public Qt 6 Core, D-Bus and QML libraries (`built-against/launcherentry` records Qt) | [`shell-dock.md`](parts/shell-dock.md) |
| `packages/notifications-cpp`: Plasma's notification applet with banner keyboard triage; optional Fedora RPM | an individually admitted `plasma-plasmashell.service` launch; stock otherwise | both recorded Plasma Workspace versions, verified plugin load, and a Fusion theme | [`notifications-cpp.md`](parts/notifications-cpp.md) |

The navigation effect stays idle when the running KWin is not the one it was built against
(`packages/navigation-cpp/src/plugin/fusionnavigation.cpp`, the version check at start).

### Build

`tools/build.sh` runs the QML lints (`tools/checks/motion-lint.sh`, `tools/checks/a11y-lint.py`,
`tools/checks/id-scope-lint.py`),
then every `tools/build.d/NN-<part>.sh` in order. Each part script runs its generator or copies its
package, runs its own checks (contrast, package structure, unit tests, shellcheck where installed)
and writes only below `$STAGE` (default `stage/home`), in the paths the naming table gives it
([`PLAN.md`](PLAN.md), "Repository layout"). Testing is described in
[`parts/testing.md`](parts/testing.md) and [`parts/containers.md`](parts/containers.md); CI in
[`parts/ci.md`](parts/ci.md).

### Install

- **Per user, no root:** `tools/device/fusion-config.sh --install stage/home` copies the stage into
  the HOME, after a backup of every file it may touch, then configures the running session (Global
  Theme, panels, shortcuts, fonts, KWin scripts, user services, the login check). It records a
  configuration version and only changes keys the user has not changed since
  ([`parts/device.md`](parts/device.md)). `tools/device/fusion-restore.sh` puts a backup back.
- **Packages:** one version (`VERSION`) and one source tree; every channel (the Fedora spec, the
  Arch PKGBUILD, the Debian packaging, the Nix packages) runs the same build and installs the stage
  with `packaging/install-tree.sh` under `/usr/share` and the helper directory, with the polkit
  action and the `plasma-fusion` command. The compiled parts (`plasma-fusion-decoration`,
  `plasma-fusion-settings`, `plasma-fusion-navigation`, `plasma-fusion-quicklook`,
  `plasma-fusion-copytext`, `plasma-fusion-style`, `plasma-fusion-launcherentry`) come from the
  same source. The plugins install into Qt's plugin and QML directories. Quick Look ships a
  program and a service menu; Copy Text ships an overlay in the helper directory and a D-Bus
  service. `scripts/install.sh` picks the channel; each user runs
  `plasma-fusion setup` once ([`parts/system.md`](parts/system.md),
  [`parts/installer.md`](parts/installer.md)).
- **As root, optional:** `tools/system/greeter-apply.sh` styles the plasma-login-manager greeter
  ([`parts/system.md`](parts/system.md)); `tools/system/plymouth-install.sh` installs and selects the
  boot splash ([`parts/plymouth.md`](parts/plymouth.md)). Each has an undo script next to it.

## What runs where

| Process | Plasma Fusion code in it | Privileges |
|---|---|---|
| `plasmashell` | the widgets, the dock's LauncherEntry module, the Global Theme's layout script, the optional Fedora notification applet when admitted | the user |
| `kwin_wayland` | KWin scripts, the switcher, the decoration (Aurorae or C++), the navigation effect | the user (the compositor: it sees all input) |
| `systemsettings` | the settings module | the user |
| `kscreenlocker_greet` | the lock screen QML | the user; PAM checks the password, not this code |
| `plasma-fusion-powerfx`, `plasma-fusion-app-icons` | user services | the user, `NoNewPrivileges=yes` |
| the login check | `plasma-fusion-gate.sh`, before KWin starts | the user, 4 s time limit |
| `plasma-fusion-fieldlog` (optional) | the field log: crashes, restarts and Plasma Fusion errors in daily use | the user, `NoNewPrivileges=yes`, 96 MiB, no swap ([`parts/fieldlog.md`](parts/fieldlog.md)) |
| `plasma-fusion-charge-limit` | the charge-limit helper | root, through pkexec and polkit |
| Plymouth | the boot splash script | boot and shutdown, before any user logs in |
| plasma-login-manager's greeter | styling only (colours, fonts, wallpaper); its QML is KDE's | the `plasmalogin` user |

## Data and control flows

- **Settings.** Plasma Fusion's own options live in `~/.config/plasmafusionrc`. The settings
  module writes it; the widgets, KWin scripts and services read it. KDE's own keys (`kdeglobals`,
  `kwinrc`, `plasmashellrc`, the applet configuration) are written with KDE's tools
  (`kwriteconfig6`, KConfig) and the change is announced so running programs reload.
- **Shell to system.** Widgets run short commands through Plasma's executable data engine:
  KDE tools such as `kwriteconfig6`, `kscreen-doctor`, `plasma-apply-lookandfeel`, and `pkexec`
  for the charge-limit helper. Values from outside the widget are quoted or checked against an
  allowlist first ([`SECURITY-ASSURANCE.md`](SECURITY-ASSURANCE.md), section 6).
- **Login check.** At every login startplasma sources
  `~/.config/plasma-workspace/env/plasma-fusion-gate.sh`, which runs the check as its own process
  with a time limit. The check compares the installed Plasma, KWin, kscreenlocker, libplasma,
  KDecoration and Qt versions (read from rpm, pacman, dpkg or Nix) with the ones recorded
  as tested; after an update it switches the version-bound parts off (lock screen, compiled
  decoration, widget style, navigation effect, desktop containment) and queues a notification, which
  `plasma-fusion-gate-notify.service` shows once the desktop is up. `fusion-config.sh` records
  the new versions on a tested series and restores [compatible parts](parts/gate.md).
- **Power tiers.** `plasma-fusion-powerfx` listens to UPower and power-profiles-daemon on D-Bus and
  makes the desktop lighter at low battery; it gives every value back when the battery recovers or
  the service stops ([`parts/powerfx.md`](parts/powerfx.md)).
- **App icons.** `plasma-fusion-app-icons` watches the application directories and draws a tile for
  each installed app's own icon into the user's copy of the icon theme
  ([`parts/app-icons.md`](parts/app-icons.md)).
- **Charge limit.** The quick settings tile reads the battery's thresholds through the helper and
  sets them with `pkexec` ([`parts/charge-limit.md`](parts/charge-limit.md)).
- **Lock screen.** `lockscreen-enable.sh` sets `PLASMA_DEFAULT_SHELL` for KWin only, so
  kscreenlocker's greeter loads the Plasma Fusion lock shell; authentication stays with
  kscreenlocker and PAM ([`parts/lockscreen.md`](parts/lockscreen.md), "Authentication contract").

## Where state lives

| Path | What | Written by |
|---|---|---|
| `~/.config/plasmafusionrc` | Plasma Fusion options | settings module, widgets, `fusion-config.sh` |
| `~/.config/` KDE files (`kdeglobals`, `kwinrc`, `plasmashellrc`, ...) | KDE settings Plasma Fusion sets | `fusion-config.sh`, settings module, widgets, the login check |
| `~/.config/plasma-workspace/env/plasma-fusion-{gate,session}.sh` | login check stub, session variables | `fusion-config.sh` |
| `~/.config/systemd/user/` | the user units and their links, the lock screen drop-in | `fusion-config.sh`, `lockscreen-enable.sh` |
| `~/.local/share/` | the per-user copy of every package | `fusion-config.sh --install`, the app icons service (icon theme) |
| `~/.local/libexec/plasma-fusion/` | per-user copies of the helper programs | `fusion-config.sh --install` |
| `~/.local/state/plasma-fusion/` | backups (`backup-<time>/`), the login check's state and log (`gate/`, `gate.log`), `config-changes`, the app icons record and backup | `fusion-config.sh`, the login check, the app icons service |
| `~/.local/state/plasma-fusion/fieldlog/` | the field log's events, saved crash reports and daily digests (only where it is installed) | `plasma-fusion-fieldlog` |
| `/usr/share/`, `/usr/libexec/plasma-fusion/` (`/usr/lib/plasma-fusion/` on Arch, Nix store on NixOS), `/usr/share/polkit-1/actions/`, `/usr/lib/systemd/{system,system-sleep}/`, `/usr/lib/udev/rules.d/` | the system packages across all six channels (RPM, Arch, Debian/Ubuntu/neon, NixOS) | the distribution package manager / NixOS rebuild |
| `/var/lib/plasma-fusion/charge-limit.conf` | persisted hardware battery charge limit (single-line `END=<50..99>`) | `plasma-fusion-charge-limit` |
| `/usr/share/plymouth/themes/plasma-fusion/`, `/var/lib/plasma-fusion/plymouth/` | installed boot splash, its saved previous theme and settings | `plymouth-install.sh` |
| `/var/lib/plasmalogin/.config/`, `/etc/plasmalogin.conf`, `/var/lib/plasma-fusion/greeter-backup-<time>/` | greeter styling and its backup | `greeter-apply.sh` |
| `/sys/class/power_supply/BAT*/charge_control_*_threshold` | the battery's charge limit (kernel, not a file of Plasma Fusion) | the charge-limit helper |
