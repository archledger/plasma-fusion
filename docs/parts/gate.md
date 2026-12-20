# Login check (update safety) and switching back

The `v0.12.0` [release tests](release-tests.md) checked login on six stock systems: Fedora 44,
Arch Linux, Ubuntu 26.10, Debian testing, KDE neon and NixOS 26.11. All six reported
`launcherentry: installed` and `switched off: nothing`. The [dock](shell-dock.md) loads
LauncherEntry when available; it has no separate login check.

The check covers the lock screen, `decoration-cpp` (`#305`, exact `kdecoration` + `qt`),
`style-cpp` (exact `qt` + minimum `kf`), `navigation-cpp` (exact `kwin`), desktop containment, and
tested Plasma series (`packaging/tested-plasma.txt`). Historical initial build and review notes
from 2026-09-30 are preserved in the log below.

## What it is

| Piece | What it does |
|---|---|
| Login check (`tools/device/gate/plasma-fusion-gate.sh`) | Runs at every login before KWin starts. After a Plasma, KWin, kscreenlocker, libplasma, KDecoration or Qt update, or when the lock-screen files changed, it uses Plasma's own lock screen, the Aurorae title bars, and the Breeze widget style until the new versions are checked, and queues one notification. While another Global Theme is chosen, it switches the Fusion-only parts off. |
| "My previous desktop" (`org.plasmafusion.previous.desktop`) | A normal Global Theme with the look the computer had before Plasma Fusion, saved before the first `fusion-config.sh` apply. |
| `fusion-config.sh` | Installs the check, records the installed versions as tested, turns back on what the check switched off, saves "My previous desktop". |
| `fusion-restore.sh` | The full undo, now also of the check. |

## Files

| Path (repository) | Installed as | What |
|---|---|---|
| `tools/device/gate/plasma-fusion-gate.sh` | `~/.local/share/plasma-fusion/gate/plasma-fusion-gate.sh` | the check: `login`, `check`, `deploy [--dry-run]`, `navigation-version`, `decoration-ok`, `notify`, `status`, `theme`, `-h`/`--help` (prints subcommands to stdout and exits 0 without enabling `set -e`) |
| (written by `fusion-config.sh`, section 8) | `~/.config/plasma-workspace/env/plasma-fusion-gate.sh` | env stub startplasma sources at login |
| (same) | `~/.config/systemd/user/plasma-fusion-gate-notify.service` + `xdg-desktop-autostart.target.wants/` link | shows the queued notification once the desktop is up |
| `tools/device/previous-theme.py` | `~/.local/share/plasma/look-and-feel/org.plasmafusion.previous.desktop/` | "My previous desktop" generator |
| `tools/device/tests/gate-unit.sh`, `gate-stub.sh`, `vsession/*` | not installed | tests (see Verification) |

State, all under `~/.local/state/plasma-fusion/`: `gate.log` (one line per run plus details),
`gate/tested` (the record `fusion-config.sh` writes: package versions, lock-screen hash and the
path of the `fusion-config.sh` that wrote it), `gate/cache` (installed versions keyed by the
package database's stamp: the rpm database's inode, size and time on Fedora), `gate/off` (original
settings saved before switching parts off), `gate/saved/` (the
lock-screen drop-in while it is aside), `gate/notify` (queued notification), `gate/notified`
(the change already reported), `gate/status` (for other parts, see below).

## When a login runs it (plasma-workspace 6.7.5, verified in the source)

`startplasma-wayland.cpp` main: `runEnvironmentScripts()` first, then `setupPlasmaEnvironment()`
(adds `~/.config/kdedefaults` to `XDG_CONFIG_DIRS`), `runStartupConfig()`, `syncDBusEnvironment()`,
`importSystemdEnvrionment()`, then `startPlasmaSession()`, which calls systemd `Manager.Reload`
(`reloadSystemd()`) and only then `StartUnit plasma-workspace-wayland.target` (KWin's
`plasma-kwin_wayland.service`; `plasma-core.target` with plasmashell comes after KWin).

`runEnvironmentScripts()` (`startplasma.cpp`) collects `plasma-workspace/env/*.sh` from every config
directory, system ones first and `~/.config` last, each in name order, and runs ONE process:
`/bin/sh /usr/libexec/plasma-sourceenv.sh FILE...`, which does `. $i >/dev/null` for each file and
then `env -0`; startplasma imports that environment (minus `_`, `SHELL`, `SHLVL*`). It waits with
`waitForFinished(-1)` and never looks at the exit status. So:

- a slow or hanging script holds the whole login (black screen, no time limit);
- `exit`, or an error under a `set -e` an earlier script left on, ends the shell before `env -0`,
  and every variable all env scripts set is lost (SSH agent, Fedora's `XDG_*`), without an error;
- output to stdout is discarded, stderr is captured and dropped;
- variables a script sets stay in the environment of the whole session.

The stub therefore only runs the check as its own process and never exits:

```sh
[ -r '/home/USER/.local/share/plasma-fusion/gate/plasma-fusion-gate.sh' ] &&
  timeout -k 1 4 /bin/bash '/home/USER/.local/share/plasma-fusion/gate/plasma-fusion-gate.sh' login </dev/null >/dev/null 2>&1 || :
```

The stub and the notify unit (`ExecStart=/bin/bash ... notify`) start `/bin/bash` where
fusion-config.sh finds one, and `/usr/bin/env bash` (bash from PATH) only where there is none:
NixOS has no `/bin/bash` (2026-10-02; before, the check never ran there). On Fedora, Arch and
Debian the stub and the unit therefore keep `/bin/bash`, so a bash a user puts earlier in PATH
(Nix, a personal `~/bin`) never runs the check.

Worst case (a hung check) the login waits 5 s. The check itself runs no GUI or Qt program, makes
no D-Bus or systemd call at login and normally reads the configuration with one `awk` run.
It edits files in place (one `awk` run per file, written next to the file and renamed over it,
permissions kept) and always exits 0. A drop-in it moves aside counts for this login because
startplasma reloads systemd before it starts KWin; `kwinrc` is read by KWin when it starts.

At login the package queries, including the style's KConfig query, share a deadline 3.3 s
after the check starts. Each query gets at most 3 s. When no time remains, the check treats
the version as unknown without starting the query. A tool ignoring termination gets another
0.1 s before a forced kill. This reserves time for saving holds and switching off incompatible
parts before the stub's 4 s timeout (`tests/gate-unit.sh`, `r9`).

## What the check decides

| Part | "On" when | Needs |
|---|---|---|
| lock screen | `~/.config/systemd/user/plasma-kwin_wayland.service.d/plasma-fusion-lockscreen.conf` exists | Fusion theme, tested versions, tested lock-screen files |
| decoration | effective `kwinrc [org.kde.kdecoration2] library=org.plasmafusion.decoration` (user file or kdedefaults) | tested versions, `org.plasmafusion.decoration.so` installed, one `built-against/decoration` in system `XDG_DATA_DIRS` matching installed `kdecoration` and `qt` exactly (never `kwin`, #194) |
| shadowcsd | either Plasma Fusion shadow-only CSD UUID (`50467368-6164-4f77-8001-6368726f6d69`, `50467368-6164-4f77-8002-737465616d63`) is present in `~/.config/kwinrulesrc` (group header, `[General] Order=`, or legacy `rules=`) | Fusion theme, tested versions, Plasma `>= 6.8` (`>= 6.7.90`), and `org.plasmafusion.decoration` active (not held off) |
| style | effective `kdeglobals [KDE] widgetStyle=PlasmaFusion` (user file or kdedefaults) | tested versions, `styles/plasmafusionstyle.so` installed, `built-against/style` usable: exactly its `qt`, and its `kf` release or a later one of the same major version (`docs/parts/style-cpp.md`, "Version rule") |
| navigation (TABLET2 N1) | installed effect and `kwinrc [Plugins] plasmafusion_navigationEnabled` enabled according to KConfig (see "Navigation effect") | Fusion theme, tested versions, one `kwin` in `built-against/navigation` matching installed KWin exactly |
| desktop (TABLET2 H1) | a top-level `[Containments][N]` group of the user's `plasma-org.kde.plasma.desktop-appletsrc` has `plugin=org.plasmafusion.desktop` (the Folder View fork, `docs/parts/desktop.md`) | Fusion theme, tested versions, the package installed |
| snap, attach, placement, workspaces, scratchpad, presentation | the corresponding `kwinrc [Plugins] plasmafusion-<name>Enabled` key is `true` (dynamic workspaces only where the user turned them on) | Fusion theme |
| outline | `kwinrc [Outline] QmlPath` contains `plasmafusion` | Fusion theme |
| switcher | effective `kwinrc [TabBox]` or `[TabBoxAlternative] LayoutName=org.plasmafusion.switcher` | Fusion theme |
| tablet (DEVICE-1) | effective `kwinrc [Plugins] plasmafusion-tabletEnabled=true` | Fusion theme |
| inputmethod (DEVICE-1) | user `kwinrc [Wayland] InputMethod` empty or plasma-keyboard (the Fusion keyboard policy's values: `org.kde.plasma.keyboard.desktop` in the `applications/` directory of `/usr/share` or another system data directory in `XDG_DATA_DIRS`, where the policy looks, such as the NixOS system profile; test `t4b`. A copy in the user's own data directory is the user's: `t4c`) | Fusion theme |
| powerfx, pengarage (DEVICE-1) | `~/.config/systemd/user/graphical-session.target.wants/plasma-fusion-{powerfx,pen-garage}.service` exists | Fusion theme |
| gtkcss | `~/.config/gtk-3.0/gtk.css` or `~/.config/gtk-4.0/gtk.css` imports `plasma-fusion.css` | Fusion theme |

"Fusion theme": `kdeglobals [KDE] LookAndFeelPackage` is `org.plasmafusion.dark.desktop` or
`org.plasmafusion.light.desktop` ("My previous desktop" is not), or automatic light/dark switching
(`AutomaticLookAndFeel=true`) names one of them as `DefaultLightLookAndFeel` or
`DefaultDarkLookAndFeel`: startplasma picks the light or dark theme only after the env scripts ran
(`setupPlasmaEnvironment` → `determineLookAndFeel`), so `LookAndFeelPackage` can still name the
other one when the check runs. "Tested versions": the upstream
version (`%{VERSION}`, not the release: a distribution rebuild keeps the interfaces) of
`plasma-workspace plasma-desktop kwin kscreenlocker libplasma kdecoration qt6-qtbase qt6-qtdeclarative` equals the
record (on other distributions the same packages under their names there, see "Other
distributions" below); a missing or unreadable record, or no package database reporting the
versions (rpm failing or taking over 3 s on Fedora), counts as untested.
"Tested lock-screen files": sha256 over the files and relative names of the installed
`org.plasmafusion.lockshell` (user copy first, as kscreenlocker finds it) equals the record, and the
package exists. Login checks versions only for active or held version-dependent parts and the
lock-screen hash only for the active or held lock screen. It reuses cached package versions while
the database stamp matches.

Switching off (recorded first in `gate/off`, then written):

| Part | Change |
|---|---|
| lock screen | drop-in moved to `gate/saved/` (as `lockscreen-disable.sh` removes it), empty directory removed |
| decoration | when `~/.config/kdedefaults` (the Global Theme) names `org.kde.kwin.aurorae.v2` with `__aurorae__svg__PlasmaFusion{Dark,Light}`: the user's `library` and `theme` keys are removed, so the title bars follow a light/dark switch startplasma makes after the check (with Follow sunset it writes only kdedefaults). Otherwise user `kwinrc` `library=org.kde.kwin.aurorae.v2`, `theme=__aurorae__svg__PlasmaFusion{Dark,Light}` (variant from the Global Theme, else the colour scheme's name or window colour); with `plasmafusionrc [Decoration] ButtonStyle=LeftCircles` the `-Left` theme and `ButtonsOnLeft=XIA`, `ButtonsOnRight=_` as the settings module does; Breeze if the Aurorae themes are missing. A missing `.so` falls back quietly without a notification; an unusable `built-against/decoration` or a KDecoration/Qt mismatch holds it across logins and `deploy` and queues channel-aware recovery advice naming "the Aurorae title bars" (or "the Breeze title bars" when Aurorae is missing; see "A window decoration built for another KDecoration or Qt" below) |
| shadowcsd | pure-awk edit under bounded `flock -x -w 1` on `~/.local/state/plasma-fusion/shadow-csd-rules.lock` (zero Python at login): saves each managed `[<uuid>]` block verbatim to `gate/saved/shadowcsd-<uuid>.ini`, strips the two managed groups and removes their UUIDs from `[General] Order=` (and legacy `rules=` if present, never touching `count=` or creating `rules=`), removing an emptied `kwinrulesrc` (record kind `shadowcsd`, allowlisted strictly to the two UUIDs). On return to Plasma Fusion with Plasma `>= 6.8` and `org.plasmafusion.decoration` active (including restoring in the same login as `decoration`), appends the saved blocks back at the end of `Order=` (and legacy non-empty `rules=`) so any user rules added during the hold stay ahead, unless `plasmafusionrc [Decoration] ShadowCsd=false` (which clears the hold and saved copies without restoring). Unit tests: `tests/gate-unit.sh` cases `sc1`–`sc6` |
| style | writes `kdeglobals [KDE] widgetStyle=Breeze` (or drops the user override when kdedefaults already sets `Breeze` under another theme). A missing `styles/plasmafusionstyle.so` falls back quietly without a notification; an unusable `built-against/style` or a Plasma/Qt update queues one notification naming "the Breeze widget style". The notice explains which Qt build or compatible KDE Frameworks release the style needs ("A widget style built for another Qt" below) |
| snap, attach, placement, workspaces, scratchpad, presentation | the corresponding `[Plugins]` key removed (the scripts are `EnabledByDefault: false`) |
| outline | `[Outline] QmlPath` removed (KWin's own outline) |
| switcher | `LayoutName` removed, or set to KWin's default `thumbnail_grid` where kdedefaults still names the Fusion switcher (a Global Theme without a switcher of its own, such as Breeze, leaves it there); `DesktopMode=0` and `HighlightWindows=false` (fusion-config.sh's values for the Fusion switcher) removed |
| tablet | `plasmafusion-tabletEnabled=false` written (not removed: the script's EnabledByDefault is not the check's to know) |
| navigation | `plasmafusion_navigationEnabled=false` written; the notification says the session uses "KWin's own edges instead of the tablet gestures". A build mismatch needs a matching package, even after setup (see "Navigation effect"). |
| desktop | each such containment's `plugin` becomes `org.kde.plasma.folder` (stock Folder View reads the same keys: icons, cards, wallpaper stay); the notification says "Folder View instead of the tablet home screen". A missing package does the same without a notification, and the record stays while it is missing |
| inputmethod | the user key removed, so Fedora's default keyboard (`/usr/share/kde-settings/kde-profile/default/xdg/kwinrc`) returns; another input method the user chose is never touched |
| powerfx, pengarage | the wants link moved to `gate/saved/` (record kind `link`, checked against the one allowed path); the service does not start at this login because startplasma reloads the systemd user manager after the check. It comes back only while the unit file is still installed |
| gtkcss | active `@import 'plasma-fusion.css';` lines (single-quoted, double-quoted, or `url(...)`, ignoring imports inside existing multiline `/* ... */` comments) in `~/.config/gtk-3.0/gtk.css` and `~/.config/gtk-4.0/gtk.css` commented out in place as `/* plasma-fusion-gate: … */` (record kind `gtkcss`, allowlisted to those two paths), leaving `colors.css` and custom user CSS rules untouched; uncommented byte-for-byte on return to a Plasma Fusion Global Theme unless the user manually re-enabled or removed the line (`tests/gate-unit.sh` cases `g1`–`g6`) |

Added by DEVICE-1 (2026-09-30); see `device.md`. Tests: `tests/gate-unit.sh` cases `t`, `t3`, `t4`, `t5`.

Turning back on happens when a part's needs hold again at a login, or when `fusion-config.sh` runs
(`deploy`; `plasma-fusion update` runs it, and so does the installer after a profile switch that
changes KWin's upstream version, installer.md). A key is put back only while it still holds what the
check wrote; anything changed since is left alone. The decoration is the exception: every Global
Theme apply (also the automatic light/dark switch and the quick-settings Dark tile) removes the
user's decoration keys, so the compiled decoration comes back whenever the title bars are still a
Plasma Fusion Aurorae theme (and the plugin is installed), written to the user file unless
kdedefaults already names it. The drop-in comes back only when it is not there already and the
lock-screen package is installed. If an edited override reappears during an update hold,
the check moves it to a separate `gate/saved/<name>.reintroduced.*` file and logs its path.
Recovery restores the first original and leaves each edited copy available.
If cleanup left a saved copy from a completed hold, the next hold moves it to
`gate/saved/<name>.previous.*` before saving the current override. The check refuses
non-regular overrides, such as a FIFO, and retries instead of waiting for a writer.

A missing plugin (added 2026-09-30 with LAYOUT-1, whose Global Themes name the compiled decoration
in their defaults): while `org.plasmafusion.decoration` is named, by the user or by kdedefaults, and
its plugin is not installed, KWin would fall back to its built-in default, so the check chooses the
matching Plasma Fusion Aurorae theme at login (as for an update, the `-Left` pair with left circles),
records it with the reason `missing` and queues no notification. The record stays while the plugin
is missing; at the first login after it is installed again the compiled decoration comes back (the
user's keys are removed when kdedefaults names it). Unit test `p` in `tests/gate-unit.sh`.

The compiled widget style (`style`, `PlasmaFusion`, `docs/parts/style-cpp.md`) and compiled
window decoration (`decoration`, `org.plasmafusion.decoration`, `docs/parts/decoration-cpp.md`)
each have their own independent ABI guard: missing `styles/plasmafusionstyle.so` or an unusable
`built-against/style` (another `qt`; a `kf` newer than the installed KDE Frameworks, or of another
major version) switches only `style` to `Breeze` without turning off `decoration`, and a missing
`org.plasmafusion.decoration.so` or unusable `built-against/decoration` (another `kdecoration` or
`qt`, or a missing/unreadable/conflicting system record) switches only `decoration` to Aurorae
(or Breeze when Aurorae is missing) without turning off `style`. Both `login` and `deploy` restore
each verified component independently when its plugin and ABI match, while keeping any custom
`widgetStyle` (such as `Fusion`) or custom decoration (such as `Breeze`) the user chose during
safe mode (`tests/gate-unit.sh` cases `s1`..`s5` and `d1`..`d10`, plus `tools/tests/gate_style_test.sh`,
which CI runs in the Fedora RPM job). The records hold upstream versions (CMake's `6.11.2`); on
Debian and Ubuntu dpkg's upstream version of a repacked tarball is `6.11.2+dfsg`, so the check
drops a repack suffix (`+dfsg`, `+ds` or `+repack`, with a number or not) from the installed Qt
version and nothing else: `6.11.2+really6.11.1` (a downgrade) and a list of two installed Qt
versions still never match (cases `s9` and `d5`). KDE Frameworks are a minimum, not an exact match
(#300): KDE keeps their binary compatibility within a major version, and the style links only
their public libraries, so a later release runs it (`kf_at_least`; cases `s10` and `s15`; the
reasons in `docs/parts/style-cpp.md`, "Version rule"). Before comparing, the login check verifies
that every decimal part of the recorded and installed KDE Frameworks versions fits the shell's
integer range. An out-of-range number keeps Breeze and the notice says why. `fusion-config.sh`
(`config-keys-unit.sh`, `gate_style_test.sh`) and `greeter-apply.sh` use the same style release
comparison for setup and plasma-login-manager, and `fusion-config.sh` calls `decoration-ok` before
section 4's KWin reconfigure so KWin never transiently loads an incompatible decoration. Their
dpkg probes also keep every installed version, so Qt's binaries at two versions mid-upgrade keep
the fallback there too.

A part switched off because of the Global Theme is switched off once: if the user turns it on
again under that theme (for example snap layouts under Breeze), it stays on. Parts held off because
of an update are enforced at every login.

Notification: when the check holds the lock screen, decoration, widget style, navigation effect
or desktop off because of an update,
it writes `gate/notify` (summary "Safe mode after a Plasma change", body with the changed versions
and what the session uses, and the command recorded by `deploy` as the way back — `plasma-fusion
update` for packaged installs, or the calling `fusion-config.sh` path for source-tree checkouts,
falling back to `plasma-fusion update` when packaged or `tools/device/fusion-config.sh` otherwise;
for an untested Plasma series and for a widget style built for another Qt it names a Plasma Fusion
update instead, below). At login it only
writes the file; `plasma-fusion-gate-notify.service` (`Type=exec`, `After=graphical-session.target
plasma-workspace.target`, wanted by `xdg-desktop-autostart.target`, `ConditionPathExists` on that
file: the same ordering systemd gives XDG autostart units) runs `plasma-fusion-gate.sh notify`,
which waits for `org.freedesktop.Notifications` (plasmashell), sends it with `notify-send` (gdbus
as fallback) and removes the file. The same change is reported once (`gate/notified`); a switch
back to the tested versions clears both.

`gate/status` (written only when it changes) tells other parts what is held off:

```
format=1
lookandfeel=org.plasmafusion.dark.desktop
versions=changed        # or tested
held=lockscreen decoration
```

When a fallback fails, `pending=` lists the affected parts separately. The `status` command
shows them before `switched off:`. The original nine-field records stay in `gate/off` for
retry. Comments there mark pending attempts independently of the display status, so even
if publishing `gate/status` fails the command can distinguish them from applied holds.
Deploy reports a publication failure and returns an error.

### An untested Plasma series

A package ships `tested-plasma.txt` (the Plasma series this Plasma Fusion version was tested with,
`packaging/tested-plasma.txt`); `fusion-config.sh` passes it to `deploy` as `PF_GATE_TESTED`. When
the installed KWin belongs to another series (6.8.0; a 6.7.80 or 6.7.90 beta counts as 6.8),
`deploy` records the versions with `untested-series=6.8` and says so; every login then treats them as
changed: the parts of rule 1 stay off, the log says "Plasma 6.8 is not among the series this
Plasma Fusion version was tested with", and the notification reads "This Plasma Fusion version was
not tested with Plasma 6.8. This session uses ... until a Plasma Fusion update that supports Plasma
6.8." (no "run fusion-config.sh", which would not help). A version tested with 6.8 lists it, and its
`deploy` records the same versions without the marker. Without a list (a checkout without
`packaging/`) every series is recorded as tested, as before. Unit tests: cases `u1` to `u5`.

### A widget style built for another Qt

The compiled widget style is used only with the Qt in its `built-against/style` record, and with its
KDE Frameworks release or a later one of the same major version (`docs/parts/style-cpp.md`,
"Version rule"). After a Qt update, running `fusion-config.sh` does not bring it back: it runs the
same check and keeps Breeze. Only a Plasma Fusion build for the installed Qt brings it back; with
an older KDE Frameworks than the build, a KDE Frameworks update does. On Fedora 44's Qt 6.11.3,
#284's sessions showed the earlier notice advising `fusion-config.sh` at the login after
`plasma-fusion update` (#290). So when the record names a version the installed one cannot run,
the notification gives the style a sentence of its own: why, and what brings it back.

What brings it back depends on the channel, which the check knows from the package database it
read the versions from, and on pacman from whether `kwin-fusion` answered for `kwin` (the full
profile, whose repository builds the parts; the cache keeps that answer). With an untested Plasma
series (above) the style stays held after any build for the installed Qt, so it waits for "a
Plasma Fusion update that supports Plasma 6.8" like the other parts (case `s14`). An older KDE
Frameworks of the style's major version names "KDE Frameworks 6.32.0 or later is installed", on
every channel (case `s10`); with two versions installed at once, "every installed KDE Frameworks
version is 6.32.0 or later" (case `s15`). If any reported major version differs, the notice
specifies the series too: "6.32.0 or a later 6.x release". Rebuilding the KF6 style cannot port it
to a different major. Fedora's `kf6-kconfig` probe specifically asks for KF6; Arch's probe still
asks for `kconfig`. Detection across a future Arch package rename remains open (#303).

For a single different Qt release:

| Database | The notice says the style stays Breeze until | Because |
|---|---|---|
| pacman (Arch) | "a compatible KDE Frameworks 6.x release with a plain version number is installed and plasma-fusion-style is rebuilt for Qt 6.11.3 (for example yay -S --rebuild plasma-fusion-style)" | A Qt mismatch stops the check before the KConfig query, even after `deploy`. The notice names the AUR split package and the required series from the build record, omitting the series if its major number is out of range |
| pacman, full profile (`kwin-fusion` answers for `kwin`) | "a compatible KDE Frameworks 6.x release with a plain version number is installed and the full profile's repository has plasma-fusion-style built for Qt 6.11.3 (update with sudo pacman -Syu)" | The full repository builds the parts and its builds carry no AUR rebuild hook (docs/full-profile.md), so a rebuild on the machine is not the way; the series rule is the same |
| rpm | "a Plasma Fusion update built for Qt 6.11.3" | Copr rebuilds the packages after a Fedora Qt update (`ci.md`, "A `plasma-update` issue") |
| dpkg; Nix | "Plasma Fusion is built for Qt 6.11.3" | `RELEASING.md` promises PPA and `.deb` builds only after a KWin update. On NixOS the module builds the packages from the system's own `pkgs` at every `nixos-rebuild` (`nixos.md`), so a mismatch should not arise there |

- Only the style held (once `fusion-config.sh` has recorded the new versions), on Fedora: "The
  Plasma Fusion widget style was built for Qt 6.11.2, and Qt 6.11.3 is installed. This session uses
  the Breeze widget style until a Plasma Fusion update built for Qt 6.11.3." While the versions
  still have to be recorded (no usable record or changed versions), it ends with "To check, run
  …/fusion-config.sh.": even a matching build is used only after that. Changed lock-screen files
  add the same sentence (fusion-config.sh records them too) but do not hold the style.
- With other parts held for the update (the first login after a Qt update): the changed versions,
  the style's sentence, the other parts with the `fusion-config.sh` advice, then "The Breeze widget
  style stays until …". While the installed versions differ from the tested ones, only Qt is
  compared, with the version the check has already read, so the login runs no extra package query
  (the stub allows 4 s). A KDE Frameworks mismatch is named once the versions are recorded
  as tested and Qt matches. The Arch pacman hook checks both `qt6-base` and `kconfig` before
  recommending a rebuild. For an older release of the same major it also names the system
  update that would satisfy the KDE Frameworks minimum.
- Two versions installed at once (Debian binaries of one source mid-upgrade, or two Qt 6 versions
  in a Nix closure, `query_versions`): "... and Qt 6.11.2 and 6.11.3 are installed at once", and
  the style stays "until one Qt version is installed and Plasma Fusion is built for it" (on Arch,
  "plasma-fusion-style is rebuilt for it"; on Arch's full profile, "the full profile's repository
  has plasma-fusion-style built for it"): finishing the upgrade alone leaves a Qt the style was
  not built for.
- A non-plain installed version of Qt or KDE Frameworks, such as `6.34.0.r12.gabc` or Debian's
  `6.11.2+really6.11.1`: the notice explains that the login check accepts only plain release
  numbers. Rebuilding the style does not change the package version the check reads.
- No readable record or no reported Qt or KDE Frameworks version: the notification keeps
  "To check and switch back, run ...fusion-config.sh", whose output gives the reason.

The style comes back at the first login where its record is usable with the installed versions and
those are recorded as tested. Unit tests: cases `s10` (the #284 flow on rpm: Qt update, deploy, next
login, then a newer KDE Frameworks that keeps the style and an older one that does not, an
unreadable record and a matching rebuild), `s11` (a Plasma-only update asks no package database for
KDE Frameworks), `s12` (only the style held while the versions still have to be recorded), `s13`
(pacman), `s13b` (pacman on the full profile: the repository's build, also at a login that reads
the cache, a cache from before the provider was kept read again, and a non-full-repository
`kwin-fusion` with `pkgrel` below 101 keeping AUR rebuild advice), `s14` (an untested series)
and the last checks of `s9` (dpkg: two Qt versions, `+really`), `s15` (different or mixed KDE
Frameworks majors, decimal padding and integer limits), `s16` (mixed KConfig versions through rpm,
dpkg and Nix, including cached lists), `s17` (older KConfig on pacman and dpkg, other major and
snapshot on pacman). `tools/tests/packages/arch-hook-unit.sh` tests the pacman hook, and `arch.sh`
runs the installed hook against Arch's own database.

The dpkg and Nix KConfig caches from the earlier single-digit major filter can omit versions.
The check refreshes those lists once, then reuses them until the database stamp changes.

### A window decoration built for another KDecoration or Qt

The compiled window decoration (`plasma-fusion-decoration`, `docs/parts/decoration-cpp.md`) links
KDecoration3 and Qt 6 directly, so the login check runs it only when its system
`built-against/decoration` record matches both the installed KDecoration and the installed Qt
upstream versions exactly (#305). The record is read strictly from absolute system data
directories in `XDG_DATA_DIRS`: `$XDG_DATA_HOME` (`~/.local/share`), symlink aliases of it,
relative entries, conflicting system records, NUL bytes, duplicate or unknown keys, missing keys,
and non-plain version strings are rejected. The check never compares the decoration against `kwin`
because on the full profile pinned `kwin-fusion` and distro `kdecoration` intentionally diverge
(#194). Both `kdecoration` and `qt` are already read by the existing package query and cache, so
this guard adds zero extra package-manager queries at login.

On Debian and Ubuntu, `+(dfsg|ds|repack)[0-9]*` repack suffixes are stripped from each installed
Qt version before comparing; `+really` downgrades and multi-version lists (for either KDecoration
or Qt) never match. After a KDecoration or Qt update, running `fusion-config.sh` (`plasma-fusion
update`) records the new tested set and restores other eligible parts, while keeping the
decoration held on Aurorae (or Breeze if the Aurorae themes are missing) until a matching
`plasma-fusion-decoration` build is installed. Repeating `deploy` does not repeat a delivered
notice for the same mismatch.

What brings it back depends on the channel (matching the widget style's channel detection, with
an untested Plasma series overriding standalone rebuild advice):

| Database | The notice says the title bars stay Aurorae (or Breeze) until | Because |
|---|---|---|
| pacman (Arch) | "plasma-fusion-decoration is rebuilt for KDecoration 6.8.0 (for example yay -S --rebuild plasma-fusion-decoration)" | The AUR builds on this machine; names the split package because an AUR helper may install only the packages it is given |
| pacman, full profile (`kwin-fusion` with `pkgrel >= 101`) | "the full profile's repository has plasma-fusion-decoration built for KDecoration 6.8.0 (update with sudo pacman -Syu)" | The full profile's repository builds the parts and carries no AUR rebuild hook (`docs/full-profile.md`) |
| rpm | "a Plasma Fusion update built for KDecoration 6.8.0" | Copr rebuilds the packages after KDecoration or Qt updates (`ci.md`) |
| dpkg; Nix | "Plasma Fusion is built for KDecoration 6.8.0" | PPA/Debian builds follow releases; NixOS builds from the system's `pkgs` on `nixos-rebuild` |

- When both KDecoration and Qt mismatch, the notice names both (`KDecoration 6.8.0 and Qt 6.11.3`).
- With two installed versions at once (for example mid-upgrade `dpkg` binaries), the notice names
  both and waits until one version is installed and Plasma Fusion is built for it.
- For a non-plain installed release (such as Debian's `6.11.2+really6.11.1`), the notice explains
  that the login check accepts only plain release numbers and waits until a compatible release can
  be verified.
- With a missing, unreadable or conflicting system record, the notice gives the reason and keeps
  the recovery tool command.
- When the Plasma Fusion Aurorae themes are missing and the check fell back to `org.kde.breeze`,
  the notice names "the Breeze title bars" rather than Aurorae.

The read-only `decoration-ok` subcommand exits 0 only when `org.plasmafusion.decoration.so` is
installed, package versions are readable, the Plasma series is tested, and
`built-against/decoration` matches live KDecoration and Qt. `fusion-config.sh` calls it before
section 4's KWin reconfigure so KWin never transiently loads an incompatible decoration during
setup, while letting section 8's `deploy` record the hold in `gate/off`. Once a matching build is
installed, the next login or `deploy` restores `org.plasmafusion.decoration` automatically unless
the user explicitly chose another decoration (such as Breeze) while held. Unit tests:
`tools/device/tests/gate-unit.sh` cases `d1`..`d10` and `tools/device/tests/config-keys-unit.sh`.

A change to how the check compares a part's built-against record, such as #301's KDE Frameworks
minimum for the style or #305's exact KDecoration and Qt check for the decoration, changes that
part's row of `packaging/arch/full-repo/records.tsv` (the full profile's Arch repository rebuilds
from it, system.md) in the same pull request.

### Package updates with new settings

`fusion-config.sh` records the version it applied in `~/.local/state/plasma-fusion/setup-version`.
At login the check compares it with the package's `plasma-fusion/version` (the first in
`XDG_DATA_DIRS`); when they differ and nothing else is queued, it queues one notification per
version, "Plasma Fusion X is installed: run plasma-fusion update in a terminal to apply its settings
(your own choices are kept)" (`gate/update-notified`). A safe-mode notification comes first; the
update notice follows at the next login. Unit tests: case `v`.

## fusion-config.sh and fusion-restore.sh

`fusion-config.sh` (dry run prints all of it):

- section 0, "Previous look": when `org.plasmafusion.previous.desktop` does not exist yet, runs
  `previous-theme.py` on the newest backup taken while the Global Theme was not a Plasma Fusion one
  (on a first run: the backup it just took);
- section 8, "Login check": copies the check to `~/.local/share/plasma-fusion/gate/`, writes the
  stub and the unit (absolute paths), links the unit into `xdg-desktop-autostart.target.wants`,
  `systemctl --user daemon-reload` when the unit changed, then `plasma-fusion-gate.sh deploy`:
  records the installed versions and lock-screen hash, restores eligible parts, checks decoration,
  style and navigation even before the first login after an upgrade, clears a queued notification,
  and KWin reconfigures (section 1 also calls `decoration-ok` so section 4's KWin reconfigure
  never transiently loads an incompatible decoration);
- the stub, the unit and the link are in the backup list, so a restore of a later backup puts them
  back as they were. A second run reports them unchanged (0 changes from this section).

`fusion-restore.sh`: when the restored backup does not have the stub (every backup from before the
check existed, and the pre-Fusion one), it removes the stub, the unit and its link, the check
itself and `gate/` (records, cache, saved drop-in), keeps `gate.log`, and reloads systemd.
"My previous desktop" stays installed.

## My previous desktop

`previous-theme.py --backup BACKUP` (or `--config-dir DIR --lookandfeel ID`) writes a
`Plasma/LookAndFeel` package, Name "My previous desktop", with the values that were in effect:
the user's file, else the backup's `kdedefaults` (what the previous Global Theme wrote), else the
previous Global Theme's own defaults, else the system config directories (on Fedora
`/usr/share/kde-settings/kde-profile/default/xdg`, which is in the session's `XDG_CONFIG_DIRS`),
else Plasma 6.7.5's built-in default. A `kdedefaults` directory is never used as a system
directory: a Plasma session's `XDG_CONFIG_DIRS` starts with the live `~/.config/kdedefaults`
(Plasma Fusion's values once it was applied), and `fusion-config.sh` takes that variable from
plasmashell.

| Package file | Keys |
|---|---|
| `contents/defaults` | kdeglobals `[KDE] widgetStyle`, `[General] ColorScheme`, `[Icons] Theme`, `[General] font fixed smallestReadableFont toolBarFont menuFont`, `[WM] activeFont`; plasmarc `[Theme] name`; kcminputrc `[Mouse] cursorTheme`; kwinrc `[org.kde.kdecoration2] library theme NoPlugin BorderSize`, `[WindowSwitcher] LayoutName` (from `[TabBox] LayoutName`); ksplashrc `[KSplash] Theme`; `[Wallpaper] Image` when the previous theme names one |
| `contents/layouts/defaults` | kwinrc `ButtonsOnLeft`, `ButtonsOnRight`, `[Windows] BorderlessMaximizedWindows` |
| `contents/previews/` | the previous theme's `preview.png` and `fullscreenpreview.jpg` |

The comment at the top of both defaults files names the previous theme (its `metadata.json`
`KPlugin` `Name`, on one line, so a name with line breaks cannot add keys) and the backup; a
`metadata.json` that is not an object, or has no usable name, gives the theme's id instead
(2026-10-02: such a file stopped the generator before). `tests/previous_theme_test.py`, run by
`tests/gate-unit.sh` (case `g`), covers this and the KConfig parsing.

Upstream details this relies on (libklookandfeel 6.7.5 `klookandfeelmanager.cpp`):

- The fonts are applied only when the package "provides" them, and `packageContents()` looks for
  `font..menuFont` in `[kdeglobals][WM]` and `activeFont` in `[kdeglobals][General]` (the groups are
  swapped against where `save()` reads them). The package therefore also carries
  `[kdeglobals][WM] font=` as a marker; nothing ever writes it.
- The border size: `fusion-config.sh` sets `BorderSizeAuto=false`, so the package names the size
  the previous decoration asks for (Breeze: `None`, `breeze.json recommendedBorderSize`) unless the
  user had set one.
- Title-bar buttons are read from `layouts/defaults` and applied only with "Desktop and window
  layout".
- Every Global Theme other than Breeze falls back to `org.kde.breeze.desktop` for missing files
  (`lookandfeel.cpp pathChanged`): the package has no layout script, so "Desktop and window layout"
  rebuilds Plasma's default Breeze panel (as for any theme without one), and its splash entry is
  Breeze's. It cannot give back the old panels; `fusion-restore.sh` can.

Not restored by the package (a Global Theme cannot carry them): the panels and desktop widgets, the
desktop wallpaper of the existing desktop (the package names the previous theme's wallpaper, the
running desktop keeps its own), `BorderSizeAuto`, an accent colour, a "None" splash, colour edits
not saved as a scheme, workspaces and shortcuts. `fusion-restore.sh` is the full undo.

## Commands

The notification applet has a separate startup selector. It calls this engine's read-only
`theme` mode to share the existing effective-theme rule. This reads only the `kdeglobals`
layers. An unreadable layer prevents admission, but an unreadable desktop layout does not.
The selector checks the installed Plasma version against both
versions in the applet's build record and verifies a load before returning the private plugin
path. Its own cached pass is tied to the RPM database, including its WAL if present, and the
payload. An unsuccessful check returns no path and is not cached. A managed start whose
admission cannot be recorded, or recorded against the RPM database's stamp, gets no path either:
recovery acts only on a recorded admission.

When the optional selector is installed and the Fedora vendor unit is supported, setup writes
`20-plasma-fusion-notifications.conf` for `plasma-plasmashell.service`. The drop-in leaves the
vendor file alone. It runs the selector within five seconds and prepends the private path only
for an admitted shell launch, never for the user manager or for a direct launch. The selector
must succeed and print exactly the path and one newline; any other output, including a blank
line after the path, a missing newline or a NUL byte, starts the shell stock. The launch waits
for the processes of its checks, the unit file's digest and the selector, before it starts the
shell, so plasmashell inherits none of them. If the on-disk unit changes, admission stops; run
setup again to remove or reconcile the override. Package
delivery and restore are qualified separately. If the recovery or notice unit cannot be
written or enabled, or the drop-in itself cannot be rewritten, setup leaves the drop-in out, and
removes an installed one, so the shell starts stock.

Setup checks both the session manager's loaded unit and the files in its unit search path.
Without a matching manager, it leaves the notification override alone rather than guessing
which launch command to replace.

The selector keeps a separate `notifications/notify` queue under the Plasma Fusion state
directory. It queues one notice when an admitted copy is followed by a version or load failure.
The notifier waits for the desktop notification service and removes the record only after a
successful reply, without clearing a newer notice queued during delivery. A missing package
or different theme is silent. The login check's queue is independent.

Device and profile backups keep the managed unit configuration, including the notifier's
relative wants link, but not the running shell's admission or recovery verdict. Profile archives
store those files at the same member names when `XDG_CONFIG_HOME` is customized; a directory
of the default tree that such an archive restores keeps that tree's own notification entries
as they were, or is left as it is when they cannot be kept. Restoring an older backup removes
the managed units and resets the selector's own state before starting the shell. Unrelated unit
files and shortcut bindings are left alone.

The post-start watcher checks that the selected process mapped the private applet and waits
up to twelve seconds for its notification service. An absent applet or another service owner
does not trigger recovery. When the mapped copy leaves the name unowned, the watcher records
the failed payload after signaling the original shell and selects stock on the next start.
The watcher signals only the original managed
process via a pidfd and relies on the vendor unit's restart-on-failure policy. This is an
early, abnormal exit of the broken shell, not a normal logout. The selector tries the copy
again after the RPM database or payload changes.

An admitted shell can also end on its own before its notification service appears, possibly
before the watcher starts. The unit's stop step (`ExecStopPost`, the watcher's `--stopped`
mode) then records the same verdict whenever systemd reports anything but a clean end in
`SERVICE_RESULT`, so the automatic restart starts stock. The watcher records a start as
settled once the service has an owner or the layout has no mapped applet; a crash after that,
or a normal stop, records nothing. It looks for the service four times a second, so a crash
in the first quarter second after the service appears can still count as early and keep the
copy aside.

```
plasma-fusion gate status                                        # record, switched-off parts, last runs
plasma-fusion gate check                                         # what the next login would do
plasma-fusion update                                             # after checking a Plasma update: record and turn back on
~/.local/share/plasma-fusion/gate/plasma-fusion-gate.sh status   # direct script invocation (also supports --help)
~/.local/share/plasma-fusion/gate/plasma-fusion-gate.sh check    # direct read-only preview
tools/device/fusion-config.sh                                    # source-tree checkout equivalent of plasma-fusion update
plasma-apply-lookandfeel -a org.plasmafusion.previous.desktop    # My previous desktop
```

Test hooks (never set in a real session): `PF_GATE_FAKE_VERSIONS="kwin=6.8.0 kscreenlocker=6.8.0"`
replaces installed versions in memory (never cached); `PF_GATE_RPM` names the rpm program;
`PF_GATE_ROOT` is put in front of the package databases' paths and the Nix system profile;
`PF_GATE_DECORATION_RECORD` overrides the `built-against/decoration` path in unit tests.
`fusion-config.sh` passes `PF_GATE_TOOL` (`plasma-fusion update` when run from a package or via
`plasma-fusion`, else its own absolute path) to `deploy`, which stores it in the record for the
notification. When no record exists yet, `status` advises `plasma-fusion update` on packaged
installs (or the active `PF_GATE_TOOL`) and `tools/device/fusion-config.sh` in dev checkouts.

## Rollback

`tools/device/fusion-restore.sh` (full undo, removes the check). To remove only the check: delete
`~/.config/plasma-workspace/env/plasma-fusion-gate.sh`, `~/.config/systemd/user/plasma-fusion-gate-notify.service`
and its link in `xdg-desktop-autostart.target.wants/`, `~/.local/share/plasma-fusion/gate/`, then
`systemctl --user daemon-reload`; if `gate/off` lists parts, run `fusion-config.sh` first (it turns
them back on). Removing "My previous desktop": delete
`~/.local/share/plasma/look-and-feel/org.plasmafusion.previous.desktop` while another theme is active.

On Fedora 44 and later, going back to a release without the notification gate (0.8.1 or earlier)
takes this order. First `sudo dnf remove plasma-fusion-notifications`, then `plasma-fusion update`
in the session while the newer packages are still installed: their setup removes the drop-in, both
units and the notifier's wants link ("notification package missing or unsupported plasmashell
unit"). Then downgrade all the other Plasma Fusion packages to that release in one
`sudo dnf downgrade` that names each with the release's version (each part requires the shared
package at the same version and release, and without a version dnf takes the highest lower one,
which may still have the gate), then run that release's `plasma-fusion update` and log in again.
A `dnf history undo` of the update is not enough. The older setup predates the gate and leaves its
files in place. The shell still starts stock, since the selector is gone, but the drop-in keeps
replacing the unit's launch command until it is removed. To remove what is left by hand, delete
these files under `$XDG_CONFIG_HOME` (`~/.config` when it is unset or empty), where setup
wrote them: `systemd/user/plasma-plasmashell.service.d/20-plasma-fusion-notifications.conf`,
`systemd/user/plasma-fusion-notifications-notify.service` and its link in
`systemd/user/xdg-desktop-autostart.target.wants/`, and
`systemd/user/plasma-fusion-notifications-watch@.service`. Then run
`systemctl --user daemon-reload`. Both orders were run in a Fedora 44 VM on 2026-11-28.

## Historical build and review log (2026-09-30)

The subsections below preserve the original pre-deployment build verification, adversarial review,
and follow-up checklist from 2026-09-30 (covering ADAPTIVE.md fixes 9–10, GAPS.md G14–G15, and
test matrix M27). All packaging and deployment items listed under "Needs from other parts" have
since shipped; see the current status and multi-distro sections above and below.

### Verification (2026-09-30)

All on the ThinkPad unless noted; evidence in the gate build run of 2026-09-30 (the maintainer's
records).

- `bash -n` and `shellcheck -S warning` clean for every script; `previous-theme.py` compiles.
- `tests/gate-unit.sh BASE [--real-rpm]` (throw-away HOMEs, fake rpm, KConfig's `kreadconfig6` as
  the reader for hand-edited files): 69 pass, 1 skipped on the ThinkPad (the "plugin not installed"
  case, the plugin is installed system-wide there), 71 pass on the laptop. Cases: (a) matching
  versions change no config value and log "no change"; (b) faked KWin/kscreenlocker, Qt
  (light, left circles), lock-screen files only: parts off, a second login changes nothing and
  queues no second notification, the matching login gives every value back; deploy brings the
  compiled decoration back after fusion-config.sh's theme apply removed its keys; a decoration the
  user picked meanwhile is kept; (c) Breeze: parts off, a part the user turns on again stays on,
  Fusion Dark again gives every value back; (i) comments, repeated groups, localised keys,
  `key[$e]`, spaces around `=` and file permissions survive; (e) corrupt, binary or hostile record
  (no command from it runs), missing record, corrupt records and cache, rpm hanging (3.1 s, falls
  back), unreadable kwinrc, empty HOME, no HOME: always exit 0.
- `tests/gate-stub.sh BASE`: the stub sourced through `/usr/libexec/plasma-sourceenv.sh` after
  Fedora's own env scripts: exit 0, captured environment identical with and without the stub, the
  check logged; a hanging check ends after 4.1 s with the environment captured and no process left;
  a failing, noisy check and `set -e` left on by an earlier script do not lose the environment
  (13/13).
- Private sessions (tools/vsession, stage from a clean HEAD aaf13da snapshot plus these tools):
  - gt-a phase 1: Breeze Dark with a user font, `fusion-config.sh --install` (dry run changes
    nothing), "My previous desktop" written from the backup, check installed and deployed; a second
    run reports the check unchanged; (a) matching login: config unchanged; (c) Breeze applied,
    login: snap, attach, outline, switcher and lock screen off and KWin unloads snap after a
    reconfigure; Fusion Dark again, login: all back, KWin loads snap; (d) listed by
    `plasma-apply-lookandfeel --list`, applying it gives back colour scheme, icons, widget style,
    the user's font, default menu and title fonts, cursor, Plasma style, Breeze decoration (KWin
    loads `org.kde.breeze`) and splash; a login under it switches the Fusion-only parts off.
  - login simulated between sessions with `tools/device/tests/vsession/login-sim.sh` (the system
    env scripts and the stub through `plasma-sourceenv.sh`, private runtime directory) with
    `kwin=6.8.0 kscreenlocker=6.8.0`: phase 2's new KWin starts with
    `org.kde.kwin.aurorae.v2 / __aurorae__svg__PlasmaFusionDark`, the drop-in is aside, snap still
    loads, the notification shows over the desktop (`05b-notification.png`) and is dequeued, a
    second mismatching login changes nothing; after a matching login, phase 3's KWin loads
    `org.plasmafusion.decoration` again with the drop-in back and no records; another login changes
    nothing; `fusion-restore.sh` gives back exactly the seed's values (Breeze Dark, user font) and
    removes the check, keeping its log and "My previous desktop".
  - gt-ld: the reference `scen-ld1.sh` unchanged with HEAD's tools as old and these as new: effective
    fonts, cursor and theme identical to the reference ld1 at all 8 steps; the check installed at the
    upgrade, unchanged on reruns, kept by `restore --latest`, next login "no change".
  - `systemd-analyze --user verify` of the generated unit (offline): clean. `coredumpctl`: none.
- Timing (M27 / fix 9), ThinkPad, 21 runs each. With one concurrent test session running (load
  0.6): a login with the lock screen and the compiled decoration on, versions cached, median 15 ms
  wall (bash start included) and 13 ms inside the check; first login after an rpm transaction
  (runs `rpm -q`) 40 ms; a login that switches off 32 ms, one that turns back on 30 ms. With
  a concurrent performance test session running: 23 / 20 ms, 59 ms, 50 ms, 41 ms. The stub adds
  6-13 ms to startplasma's env-script step when nothing is on (11 interleaved runs with and
  without it; Fedora's own env scripts take 55-80 ms). Always exits 0; a hung check is cut at 4-5 s.

Not tested: the lock screen itself (the virtual sessions run KWin with `--no-lockscreen`; the
drop-in's effect on `plasma-kwin_wayland.service` and startplasma's reload are verified from the
source, not in a real login), the notify unit under a real systemd login (its command was run by
hand in the session), a real Plasma update.

### Review (2026-09-30)

An adversarial review re-ran every test, read the code line by line and checked the claims
against the 6.7.5 sources. Evidence: the `review-*` files of the gate build run of 2026-09-30 (the
maintainer's records).
The builder's Verification section above is kept as it was; the numbers below are the review's.

Found and fixed:

| Severity | Finding | Fix |
|---|---|---|
| high | In some locales bash's `[A-Za-z]` misses ASCII letters (tr_TR: `i`). The record and cache names `kwin`, `libplasma`... failed the name check, so in a Turkish session every login read the record as unreadable: safe mode (Plasma's lock screen, Aurorae title bars) at every login, and `rpm -q` every time. | POSIX classes (`[[:alnum:]]`, `[[:digit:]]`); tests `l` (tr_TR, et_EE, de_DE). |
| high | `previous-theme.py` used every `XDG_CONFIG_DIRS` entry as a "system" layer. `fusion-config.sh` takes that variable from plasmashell, and it starts with the live `~/.config/kdedefaults`, which holds Plasma Fusion's values once it was applied. On the real device (Plasma Fusion applied long before, package made later from the pre-Fusion backup) "My previous desktop" would have named Manrope for five fonts, the Fusion window switcher and Fusion's title-bar buttons (`review-previous-theme-real-backup.txt`). The builder's dry run was made without that variable, so it did not show. | `kdedefaults` directories are never a system layer; scenario check `(d0)` and the upgrade scenario count Plasma Fusion values in the package (0). |
| medium | The RPM (`packaging/plasma-fusion.spec.in`) installs only `tools/device/*.sh`: a system-wide install gets neither the check nor "My previous desktop". | Not in this lane: see Needs (exact lines). |
| low | The awk writer got its operations through `awk -v`, which turns backslashes into escape sequences: a restored value with a KConfig escape (`\s`, `\\`) lost its backslash, against "byte for byte". | Operations through `ENVIRON`; test `w`. |
| low | Replacing a key that is the last line of its group dropped the new value into a second `[group]` at the end of the file (KConfig still read it). | Appended at the group's last line also when that line is the replaced key; test `w2`. |
| low | Follow sunset: safe mode wrote the current variant's Aurorae theme into the user file; startplasma switches light/dark after the env scripts and writes only kdedefaults (`Mode::Defaults`), so a login that switched got the other variant's title bars. | When kdedefaults names the Fusion Aurorae theme the user's keys are removed instead (the -Left case still writes them); tests `b`, `b7`, `b8`. The first version of this fix would have put the compiled decoration back over a Breeze theme chosen during safe mode; the added test `b9` caught it and the relaxed restore now ignores removal records in its "still ours" test. |
| low | Automatic light/dark: `LookAndFeelPackage` can name the other theme when the check runs (startplasma picks later). With a Plasma Fusion theme as one of the two, a login could switch the Fusion parts off for a session that then came up as Plasma Fusion. | Automatic switching with a Plasma Fusion default counts as Plasma Fusion; test `m`. |
| low | The notification said "run tools/device/fusion-config.sh", which is no path on the device. | `deploy` records the calling `fusion-config.sh` (`PF_GATE_TOOL`), the notification names it (`~/...`), falling back to the old text when it is gone; test `b`. |
| low | "shellcheck clean" was not true for the four vsession scenarios (SC2148, error: no shell). | `# shellcheck shell=bash` directives. |

Re-verified with the fixed code (ThinkPad unless noted):

- `bash -n`, `shellcheck -S warning` clean for every file in `tools/device` (scenarios included);
  `previous-theme.py` compiles.
- `tests/gate-unit.sh`: 96/96 on the laptop, 94/94 on the ThinkPad with `--real-rpm` (case b6, two
  checks, skipped: the plugin is installed system-wide there). The new cases fail on the builder's engine (b, b8, l tr_TR, m, w, w2)
  and b9 on the first fix. `tests/gate-stub.sh`: 13/13.
- Private sessions from a clean snapshot of HEAD 31affe9 (stage built from it, these tools copied
  over): rgt-a phase 1 (install, dry run, rerun, (a), (c), (d0), (d)), login with faked
  kwin/kscreenlocker 6.8.0, phase 2 (Aurorae from kdedefaults, drop-in aside, notification shown
  with the recorded path, second login no change), matching login, phase 3 (compiled decoration and
  drop-in back, no records, fusion-restore.sh: every seed value back, cfg-0 = cfg-7): 43 PASS,
  0 FAIL. The reference `scen-ld1.sh` A/B: HEAD's tools as new (rgt-ld0) and these tools (rgt-ld) give
  identical `state.txt` at all 8 steps; "My previous desktop" made at the upgrade has no Plasma
  Fusion value; the check survives `restore --latest` and the next login reports no change.
- Timing, ThinkPad, real rpm, with a concurrent test session running (load 0.9-1.3): match path
  median 24 ms wall (max 29, n=31); first login after an rpm transaction 52 ms; switching off
  46 ms; turning back on 45 ms (n=11 each). Builder's and reviewed engine interleaved: 24 vs 25 ms.
  The stub costs about 8 ms in startplasma's env-script step (11 interleaved runs, 61 vs 53 ms). A
  hung check ends after 4.1 s.

Still open (not fixed):

- As before: no real login (the drop-in's effect through startplasma's reload and the notify unit
  under systemd are verified from the source), no real Plasma update.
- With `ButtonStyle=LeftCircles`, safe mode still writes the variant's `-Left` theme into the user
  file, so a login-time light/dark switch under Follow sunset keeps the other variant's title bars
  for that session.
- `deploy` (fusion-config.sh, live session) edits `kwinrc` without KConfig's lock file; a KWin
  write in the same few milliseconds could be lost. It only writes when a record must be undone.
- KDE Frameworks (Kirigami, KSvg) are not in the version list, by design of the task: their QML API
  is kept stable within 6.x and they update monthly.
- The dry run with `--install` shows the lock-screen hash of the package installed before the
  copy, not of the build.

### Needs from other parts (2026-09-30, historical)

- Lock screen (packages/lockscreen): `LockScreenUi.qml` imports `org.kde.plasma.private.sessions`,
  `org.kde.plasma.private.keyboardindicator`, `org.kde.plasma.workspace.keyboardlayout`,
  `org.kde.plasma.clock` and `org.kde.breeze.components` at the top; `MainBlock.qml`
  `org.kde.breeze.components`, `org.kde.kscreenlocker`, `org.kde.config`; `MediaControls.qml`
  `org.kde.plasma.private.mpris`; `StatusChip.qml` `org.kde.plasma.private.battery` and
  `org.kde.plasma.workspace.components`; `NetworkIndicator.qml` `org.kde.plasma.networkmanagement`;
  `LockNotifications.qml` `org.kde.notificationmanager`; `LockOsd.qml`
  `org.kde.plasma.workspace.osd`; `Backdrop.qml` `Qt5Compat.GraphicalEffects`. A missing or changed
  module fails the whole file that imports it. Move each private import into a leaf file loaded
  through a `Loader { source: ... }` with a plain fallback, so only that piece disappears; keep the
  core (`LockScreen.qml`, the password field, `org.kde.kscreenlocker`) on stable imports.
- Settings module (packages/kcm-cpp): read `~/.local/state/plasma-fusion/gate/status`; while
  `versions=changed` and `held` lists `decoration`, do not write
  `library=org.plasmafusion.decoration` (use the Aurorae fallback the page already has, and say why);
  the page re-applies the decoration when it opens today, which would undo the safe mode for this
  session.
- Look and feel (Global Themes): if the themes' `contents/defaults` name
  `library=org.plasmafusion.decoration` (as kcm-cpp.md asks), an in-session theme apply (Follow
  sunset, the Dark tile) during a safe-mode session removes the check's user keys and brings the
  compiled decoration back until the next login. Either keep Aurorae in the themes, or have the
  settings module / quick settings respect `gate/status` as above.
- Packaging (`packaging/plasma-fusion.spec.in`, %install): the scripts loop installs only
  `tools/device/*.sh`, so a system-wide install has neither the check nor "My previous desktop"
  (`fusion-config.sh` then prints that `gate/plasma-fusion-gate.sh` and `previous-theme.py` are
  missing). After the loop add
  `install -D -m 0755 tools/device/gate/plasma-fusion-gate.sh "$dest/plasma-fusion/tools/device/gate/plasma-fusion-gate.sh"`
  and `install -m 0644 tools/device/previous-theme.py "$dest/plasma-fusion/tools/device/"`
  (`fusion-config.sh` runs it with `python3`; `tools/device/tests/` stays out). `%files` already
  covers `%{_datadir}/plasma-fusion/tools/`.
- Maintainer: after a Plasma or Qt update, check the session (lock screen, decoration) and run
  `plasma-fusion update` (or `fusion-config.sh`) to record the new versions; until then the device
  stays in safe mode (decision D17).

## Navigation effect

The tablet effect imports a native QML module linked to KWin internals before its own version
check runs. Even a patch update can change those interfaces. Login and `deploy` therefore check
an enabled or held effect against the installed KWin from the existing package query. They find
`kwin/effects/plasmafusion_navigation/metadata.json` in the user's or system data directories.
An absent optional effect or an intentionally disabled one needs no rebuild notice.

KWin's effect loader checks whether the key exists before reading it as a boolean. A missing
key leaves this effect disabled. For a present key, KConfig treats `false`, `no`, `off` and
`0` as false regardless of case. All other values, including `1`, `yes`, `on`, `True` and an
empty value, enable the effect. The check saves the original spelling and restores it, or
removes its own override if the setting came from a lower layer.

The system data directories (`XDG_DATA_DIRS`) must supply one
`plasma-fusion/built-against/navigation` record with exactly one `kwin=X.Y.Z` or `kwin=X.Y.Z.W`
line. The check ignores relative data directories. The user's data directory and its aliases
can supply the effect but not its build record. The recorded version must equal the single
installed upstream version. A missing or malformed record, mixed versions, an unavailable
database or an untested series keeps navigation off. The `qt` line does not add a second
version rule. The decoration enforces its own `built-against/decoration` record independently
(see "A window decoration built for another KDecoration or Qt").

Before writing `false`, the check saves the previous key in `gate/off`. A stale build alone
gives `versions=changed` and `held=navigation`. Setup records the new versions but cannot rebuild
the module. Install or rebuild `plasma-fusion-navigation` for the installed KWin (use the
matching set on the full profile). Repeating setup does not repeat a delivered notice for the
same mismatch. A failed notification write is retried at login. Once the versions are tested
and the build matches, login or `deploy` restores the saved value unless the user changed
the key. Each disable attempt starts with `# pending=navigation` in `gate/off`. If the
check stops after writing `false`, the next run can still restore the original. Only a
confirmed write failure records `# unwritten=navigation`, so a later `false` chosen by
the user stays in place. A failed or untested deploy cannot lift the other update holds either.

KWin opens `kwinrc` with global settings. For navigation the check reads system globals,
system `kwinrc` defaults, user globals and user `kwinrc`, in that order. At each level
`kdeglobals` follows `system.kdeglobals`. An explicit user key overrides a mutable global
preference. For an inherited enable the check writes only a temporary user `kwinrc`
override, then removes it on recovery. An inherited opt-out needs no override.

The check respects immutable policy on the file (`[$i]`), group (`[Plugins][$i]`)
or key (`plasmafusion_navigationEnabled[$i]`). If policy forces an incompatible effect on,
the check reports navigation as pending and names the policy in the log and deploy output.
It cannot prevent KWin from loading that effect. Ask the administrator to disable the
effect or install a compatible build. Setup skips explicit loading under immutable policy.
The check leaves the user's preference and any earlier saved original intact.

An incomplete configuration read never restores a setting or clears an existing hold.
The check discards a failed reader's output and retries the files separately. For each
file it trusts only layers above the first unreadable one. An explicit enable in the user's
`kwinrc` still counts if a lower layer fails. An unreadable desktop layout cannot prevent
the stock lock screen, Aurorae, Breeze or KWin's own edges from taking over on an update.
An unreadable `gate/off` prevents changes to settings. An incomplete `deploy` returns failure,
so setup skips the live load. Login still queues advice for verified fallbacks and retries
a failed notification write even when a previous run already switched navigation off.
An earlier lock-screen hold still counts for the same notice when only its files changed.

If only some restores succeed, the check clears their holds and keeps the failed ones for
retry, including the lock-screen drop-in and service links. During deploy, a restored drop-in
or link triggers a user manager reload even if another restore fails. Before restoring
either, deploy verifies a regular `gate/reload-pending` file. If it cannot record the
request, it keeps the saved original and defers the restore. If the manager rejects the
reload, the next deploy retries without reinstalling the drop-in. Login and dry runs
make no such call.

After a successful deploy, setup runs `bash plasma-fusion-gate.sh navigation-version`. This
read-only command prints just the matching upstream version for a tested installation, even
before setup sets the key. Otherwise it fails without printing a version. Setup checks the
running compositor separately before a live load. The native version and capability checks
still apply: a matching build alone does not give stock KWin the fork's gestures. The login
check cannot unload an already mapped library or prevent a manual load.

Offline coverage: `tools/device/tests/gate-unit.sh` cases `b`, `b10`, `c`, `n1` through `n5`,
`u2` through `u4`, `v1b`, `v2b`, `v4` and `r1` through `r13`.

## Desktop containment (TABLET2 H1, 2026-10-01)

The Plasma Fusion desktop (`org.plasmafusion.desktop`) is a copy of plasma-desktop 6.7.5's Folder
View QML; it imports plasma-desktop's private `org.kde.private.desktopcontainment.folder` plugin and
plasma-workspace's containment layout manager, so it is version-checked too: `plasma-desktop` joins
`PACKAGES`, and `desktop` joins `PARTS`. The containment groups of the layout file are found with one
`grep` and their `plugin` keys read in the same `awk` run as the other keys (user file only); the
records are ordinary key records with the group `Containments][N`, so the generic restore puts the
plugin back while it is still `org.kde.plasma.folder`, and leaves a containment the user changed
since (for example to Desktop in Desktop and Wallpaper). The check runs before plasmashell starts, so
the edit is not overwritten by plasmashell's own layout save. A missing package switches the desktop
to Folder View without a notification (like a missing decoration plugin), and back once it is
installed. The notification now joins any number of parts ("A, B, C and D").

Tests (`gate-unit.sh` `b11`): a plasma-desktop 6.8.0 update switches the desktop to Folder View
(its `[General]` keys and the panel untouched, KConfig reads the new value, notification text), a
matching login restores the file exactly; a removed package switches without a notification and
keeps the record while missing, a reinstalled one restores the file exactly; a containment the
user changed while held off is left as it is and the record cleared. `c` also checks the desktop
under another Global Theme. The cases no longer depend on the machine: `PF_GATE_SYSTEM_PLUGINS`
(tests only) replaces the system plugin directories, so the `p` cases pass on a machine with
plasma-fusion-decoration installed. Run 2026-10-01: 144 passed, 0 failed.

## Other distributions (2026-10-02)

Plan: the other-distros install plan of 2026-10-02 (the maintainer's records)
section 5, P2. Before this the check read versions only with rpm; without rpm it recorded every
version as `no-rpm`, so on Arch, Debian or NixOS it always "matched" and never switched anything
off.

The versions now come from the first package database that knows one of the packages (a foreign
package manager installed next to the system's, such as pacman or dpkg on Fedora, knows none of
them and is skipped). pacman and dpkg are asked only when their database has packages: Fedora's own
pacman and dpkg packages leave `/var/lib/pacman/local` without package directories and
`/var/lib/dpkg/status` empty, so on Fedora they are not run and a reason names rpm alone.

| Database | Query | Package names | Version kept | Cache stamp |
|---|---|---|---|---|
| rpm (Fedora) | `rpm -q --qf '%{NAME}=%{VERSION}\n'` | `qt6-qtbase`, `qt6-qtdeclarative` | `%{VERSION}` | inode, size and time of `rpmdb.sqlite` (+ `-wal`), as before |
| pacman (Arch) | `pacman -Q` | `qt6-base`, `qt6-declarative` | without epoch and pkgrel | `/var/lib/pacman/local` (a directory per package, replaced at every upgrade) |
| dpkg (Debian) | `dpkg-query -W -f '${db:Status-Status} ${source:Package}=${source:Version}\n'` over all packages | source packages `qt6-base`, `qt6-declarative` (the binary names change between releases: `kwin-wayland`, `libkscreenlocker6`...) | without epoch and Debian revision (`6.11.2+dfsg`); removed packages that kept their configuration files do not count | `/var/lib/dpkg/status` (rewritten and renamed over by every dpkg run) |
| Nix (NixOS) | `nix-store --query --requisites /run/current-system/sw` (`nix-store` from PATH, else from the system profile) | store names `qtbase`, `qtdeclarative`, Qt 6 only (a Plasma 6 system's closure also holds Qt 5 5.15, for Plasma's Qt 5 integration); the name ends before the first `-digit`, so `kwin-x11-6.6.6` is not `kwin` | the store name's version (`kwin-6.6.6-dev` gives 6.6.6) | `readlink /run/current-system/sw` |

On Arch, `pacman -Q kwin` can return `kwin-fusion 6.8.4.pf1-157`. For that provider only, with
a positive `pf` sequence and a full repository set number (101 or higher), the check records
`kwin=6.8.4` for upstream comparisons and keeps a `provider=kwin-fusion` line in the cache so the
widget style's advice names the full repository (above, "A widget style built for another Qt"). A
`kwin-fusion` build outside that form (for example a `pkgrel` below 101) is not recorded as the
full repository. The full set's package pin stays intact. The cache key changed so the first login
refreshes old pacman results that missed the provider, and changed again (the pacman list now ends
in `kwin-fusion provider`) so a pacman cache from before that line is read again once (case `s13b`).

The other six names (`plasma-workspace plasma-desktop kwin kscreenlocker libplasma kdecoration`)
are the same everywhere. A package listed more than once (Debian binaries of one source package,
Nix outputs) keeps each version once, in version order, whatever order the database lists them in
(`kwin=6.3.6,6.7.4` while `kwin-common` is held back). A timeout or forced kill ends the search.
A package tool that cannot run (a missing library: exit 127) or crashes is passed
over, so a broken foreign rpm on Arch does not hide pacman.

The named rpm and pacman queries can report missing packages alongside installed versions.
The dpkg and Nix queries scan the entire database or closure. If either scan fails, its output
cannot establish the installed versions, even if it already named KWin. The cache key for
each of these scans changed so an older partial result cannot be reused.

When no database answers, the versions are unknown: `deploy` records nothing (exit 1, "could not
read the installed versions: no package database (rpm, pacman, dpkg or Nix) was found" or "... with
rpm"), and a login switches the version-bound parts off with the notification ("Plasma Fusion cannot
tell which Plasma it was checked with (...)"), once per change as before.

Records and caches stay readable both ways. A record or cache written from rpm is byte for byte
what the earlier check wrote (no `db=` line; the cache key `list=` unchanged), so a Fedora machine
that recorded with the earlier check sees "no change" at its first login with this one and keeps
its cache (test `v7`). The other databases add `db=pacman|dpkg|nix` (the earlier check ignores the
line). A record from one database is not compared with versions from another ("it was recorded with
rpm, the versions now come from pacman"), and a record of the earlier check on a system without rpm
(`no-rpm` values) counts as untested ("it was recorded without a package database"); in both cases
the next `fusion-config.sh` run records the versions again.

The other places that read the rpm database read the same ones: the keyboard keys' line in the stub
and `plasma-fusion-keyboard-keys` (`docs/parts/keyboard.md`), the Plasma version
`backup-profile.sh` records, and the package `greeter-apply.sh` writes into its backup.

Tests (`tools/device/tests/gate-unit.sh`) no longer depend on the machine: PATH holds the machine's
programs without `rpm`, `pacman`, `dpkg-query` and `nix-store` (fakes go in front per case), the
package databases are below `PF_GATE_ROOT`, and `XDG_DATA_DIRS` and `XDG_CONFIG_DIRS` contain
only fixtures (an installed plasma-fusion package's `org.plasmafusion.desktop` failed `b11`; `b6` no
longer needs to be skipped where the compiled decoration is installed). New cases:

- `v1` pacman: record `db=pacman`, `kwin=6.7.5` from `1:6.7.5-2`, `qt6-base`; a matching login
  changes nothing and a second one does not run pacman (cache); an upgrade (new directory in
  `local/`) switches off and names `kwin 6.7.5 → 6.8.0`; `deploy` records it and turns back on; a
  hanging pacman is cut at 3 s and falls back.
- `v2` dpkg: source names and versions (`plasma-desktop` from a binNMU, `qt6-base=6.11.2+dfsg`, a
  `config-files` kwin 6.3.6 ignored); cached until the status file is replaced; upgrade and
  downgrade; `v2b` kwin binaries at 6.7.4 and 6.3.6 give `kwin=6.3.6,6.7.4` in either order.
- `v3` Nix: a system profile in a store below `PF_GATE_ROOT`, `nix-store` only in the profile;
  `kwin-x11` and the `-dev` output do not count; cached per profile; a switch to 6.7.5 switches off,
  a rollback turns back on. `v3b` a closure with Qt 5 next to Qt 6 and their other outputs, as on a
  real NixOS system: Qt 6.11.2 recorded; the same versions listed in another order (the closure's
  order changes between generations) and a Qt 5 update alone change nothing; a Qt 6 update
  switches off.
- `v4` no database: `deploy` fails and records nothing; logins switch off with the reason, one
  notification; `v4b` a record made with rpm and no database later; `v4c` the earlier check's
  `no-rpm` record; `v4d` Fedora with empty pacman and dpkg databases and an rpm that reports
  nothing: pacman and dpkg are not run, the notification says "(rpm could not report the installed
  versions)" as before these backends.
- `v5` an rpm that knows none of the packages (next to pacman) does not answer; `v5b` neither does
  one that exits 127 or crashes; `v6` a record from rpm against versions from pacman.
- `v7` the engine of a95f707 records and logs in (fake rpm, the machine's rpm database stamp), then
  this one: "no change", record and cache unchanged, rpm not run.

Run 2026-10-02 on the laptop (plasma-fusion and plasma-fusion-decoration installed, pacman,
dpkg and nix-store present): 201 passed, 0 failed, nothing skipped (with `t4b`, the keyboard
policy's value from the NixOS profile). The same file against a95f707's engine: the `v` cases fail
(33), the rest pass.

In containers (`archlinux:latest` and `debian:sid`, 2026-10-02; the engine with a throw-away HOME
with the lock screen, the compiled decoration and the Plasma Fusion desktop on): Arch with the eight
packages in pacman's database (`pacman -S --dbonly -dd`, real `pacman -Q`: Plasma 6.7.5, Qt 6.11.2),
Debian sid with one binary package of each source package (`dpkg -i --force-depends`, real
`dpkg-query`, Debian's `mawk`: Plasma 6.7.4, `qt6-base=6.11.2+dfsg`, `libplasma` 6.7.4 from its
binary `libplasma7`; sid's binaries of the libplasma source are `libplasma7` and
`libplasmaquick7`, the first run looked for `libplasma6` and `libplasma-data`, found neither and
recorded `absent`). Each: `deploy` records the versions with `db=`, a matching login changes
nothing, a second one answers from the cache with the package tool out of PATH, kwin edited to
6.99.0 in the database switches the lock screen, the title bars and the desktop off with the
notification `kwin 6.7.5 → 6.99.0` (`6.7.4` on sid), the tested version again turns them back on
(files as before), and without the package tool in PATH a login switches off with "no package
database (rpm, pacman, dpkg or Nix) was found" and `deploy` fails and keeps the record: 17 of 17
checks on each (run again after the review fixes, with `libplasma7`: 17 of 17 on each). A second
sid run with several binaries per source package (`kwin-common`, `kwin-data`, `kwin-wayland`,
`libplasma7`, `libplasmaquick7`, five Qt libraries): binNMU binaries (`4:6.7.4-2+b1`) give the
source version 6.7.4, and `kwin-common` or `kwin-wayland` left at 6.3.6 both record
`kwin 6.3.6,6.7.4`. Containers removed.

NixOS, from a real NixOS system closure (`nix-store --query --requisites
/run/current-system/sw`, read-only: 1,355 store paths, Plasma 6.6.6, Qt 6.11.2 and Qt 5.15.19 with
their `-bin` and `-only-plugins-qml` outputs) printed by a fake `nix-store`, 2026-10-02: `deploy`
records `qtbase=6.11.2` and `qtdeclarative=6.11.2`; the same closure with the Qt 5 paths first and
one with Qt 5 at 5.15.20 give "no change"; Qt 6 at 6.12.0 switches off with `qtbase 6.11.2 →
6.12.0`. Before this fix the first record was Qt 5's 5.15.19, a Qt 6 update went unnoticed, and
the reordered closure or a Qt 5 update switched the parts off.
