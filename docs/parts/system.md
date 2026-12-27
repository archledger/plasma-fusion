# Part: system-wide packages and login greeter

Three pieces:

1. **The eight core packages** share one source tree and version. `plasma-fusion` contains the
   themes, widgets, icons, fonts, KWin scripts, helpers, setup tools and the `plasma-fusion`
   command. The seven compiled packages are
   `plasma-fusion-decoration`, `plasma-fusion-settings`, `plasma-fusion-navigation`,
   `plasma-fusion-quicklook`, `plasma-fusion-copytext`, `plasma-fusion-style` and
   `plasma-fusion-launcherentry` (dock badges and download progress). The [installer](installer.md)
   selects Fedora Copr, Arch AUR, Ubuntu PPA, KDE neon or Debian testing release `.deb`s, or
   the NixOS flake or module. Fedora 44+ builds an optional ninth package,
   `plasma-fusion-notifications`. The [full profile](../full-profile.md) adds a separate
   `plasma-fusion-full` metapackage and pins the KWin fork on Fedora 44, Fedora 45 and Arch Linux.
2. **Login greeter styling** (`tools/system/greeter-apply.sh`, `greeter-restore.sh`): Plasma Fusion
   Dark for the plasma-login-manager 6.7.5 greeter, the way System Settings' "Apply Plasma
   Settings…" would do it, plus the greeter wallpaper. On SDDM they choose the
   [SDDM theme](sddm.md) the shared package installs, the way the Login Screen (SDDM) page would;
   neither restarts a display manager.
3. **Kate and Marknote** installed with dnf for the design's Code and Notes slots.

Owned files: `packaging/` (version, source tarball, the shared install script, the Fedora spec,
the PKGBUILD, the Debian packaging, the Nix packages, rpmlint filters, licence texts),
`.packit.yaml`, `tools/plasma-fusion`, `tools/system/arch-full-restore.c`,
`tools/system/tests/arch-full-restore-unit.c`, `tools/system/greeter-apply.sh`,
`tools/system/greeter-restore.sh`, `tools/system/tests/greeter-sddm-unit.sh`,
`tools/system/tests/greeter-sddm-root.sh`, this file. The
per-user step is `plasma-fusion setup` (`tools/device/fusion-config.sh`; not owned here).

## 0. One version, one source, one install script

| File | What |
|---|---|
| `VERSION` | the only version; `packaging/check-version.sh` checks that the spec, the PKGBUILD, the Debian changelog and `packaging/debian/control-fusion`'s uniform `VERSION-<debian-revision>` pins across all eight core packages agree (build workflow, Packit) |
| `packaging/version.sh [--rpm\|--deb\|--plain]` | the version of a commit: `X.Y.Z` at the tag `vX.Y.Z`; before it `X.Y.Z~N.gitHASH` (N commits in all), after it `X.Y.Z^N.gitHASH` (rpm) or `X.Y.Z+N.gitHASH` (dpkg) with N commits since the tag. A snapshot sorts above the release before it and below the one it leads to |
| `packaging/make-source.sh [--ref REF\|--worktree]` | `plasma-fusion-X.Y.Z.tar.gz`: `git archive` of a tag (the release asset used for Debian, Ubuntu, KDE neon and the Arch restore recipe) or the working tree (test builds); sorted, owners 0, the commit's time, `gzip -n`: the same commit gives the same bytes |
| `packaging/install-tree.sh` | requires `--stage DIR` (the HOME stage), `--plymouth DIR` (the built Plymouth theme) and `--sddm DIR` (the built `plasmafusion` theme directory, not its parent). Installs the shared part into a package root for every channel: what `tools/build.sh` staged (including compiled `.mo` locale catalogs when present), the Plymouth theme (as the source `plymouth-install.sh` installs, or on NixOS as a theme), the SDDM theme (with compiled `translations/*.qm` when present), the per-user templates, setup tools (including `tools/system/arch-full-restore.c` at mode `0644` in `share/plasma-fusion/tools/system/`), `plasma-fusion` in `bin/`, version records and documentation. Build requirements include `gettext` and Qt Linguist (`lrelease`) for translation compilation (`docs/parts/i18n.md`). `--libexecdir` (Arch: `/usr/lib`) and `--system-share` (NixOS: the system profile) set the helper, polkit, keyboard and icon paths; every replacement must find its text. It fails when the build staged anything it does not install. Installing the theme never selects or restarts a display manager |
| `tools/system/arch-full-restore.c` | self-contained C11 `libalpm` transaction helper for Arch `--full-restore` and full-Arch `uninstall` (installer.md): installed at `/usr/share/plasma-fusion/tools/system/arch-full-restore.c` (mode `0644`, keeping `plasma-fusion` and `plasma-fusion-full` `arch=(any)`) and shipped as a signed release asset verified by `SHA256SUMS.asc`, compiled on demand against host `/usr/include` and `/usr/lib` (`-lalpm`). Unit tests: `tools/system/tests/arch-full-restore-unit.c` (8 suites, ASan/UBSan); container suite: `tools/tests/packages/arch-full-restore.sh` (19 scenarios) |
| `packaging/tested-plasma.txt` | the Plasma series this version was tested with (`6.7` and `6.8`); the login check records no other series as tested (gate.md) |
| `packaging/fedora/plasma-fusion.spec` | the Fedora spec Copr builds (`.packit.yaml`) |
| `packaging/arch/PKGBUILD` | the AUR package (split: `plasma-fusion` any, the compiled parts x86_64), from the signed tag. A pacman hook checks build records after `kwin`, `kdecoration`, `qt6-base` or `kconfig` updates. When it recommends a rebuild, use the split package it names (`yay -S --rebuild plasma-fusion-navigation`, for example). The widget style needs plain Qt and KConfig release numbers and a compatible KDE Frameworks series. Rebuilding the style cannot change the installed libraries' version strings or port it to another major series ([widget style](style-cpp.md), "Version rule"; tests: `tools/tests/packages/arch-hook-unit.sh`, `arch.sh`). The AUR `pkgrel` stays at or below 99, below the full repository's builds of the same packages (101 and above). The AUR recipe never names the fork package or uses `replaces` (`arch-full-stamp.sh` checks both). The full repository builds the same file stamped (`stamp.sh plasma-fusion`, below), without the hook |
| `.github/arch-repo-signing-key.asc` | the full profile's Arch repository public key. `tools/tests/packages/arch-repo-key.sh` requires one armored public export matching the fingerprint in `docs/RELEASING.md`, distinct from the release key, and the installer's copy (`ARCH_KEY_ASC` and `ARCH_KEY_FP` in `scripts/install.sh`) to match it byte for byte. The [repository trial](release-tests.md#arch-repository-trial) checks the candidate database signature with it before trusting it in the guest |
| `packaging/arch/kwin-fusion.PKGBUILD` | the fork's KWin for the full profile's Arch repository: archledger/plasma-fusion-full-arch builds it as a set with Plasma Fusion, separate from the AUR. The fork's dependencies follow Arch's own `kwin` (`arch-full-stamp.sh` compares them with `pacman -Si kwin`); it provides, conflicts with and replaces `kwin`, so one transaction swaps Arch's KWin for the fork; the pf sequence is part of `pkgver` (`6.8.4.pf1`), so a new tag of the same upstream version compares newer. Every build stamps it first (`stamp.sh kwin-fusion`, below) |
| `packaging/arch/plasma-fusion-full.PKGBUILD` | the full profile's metapackage for that repository, never the AUR (`arch=(any)`, no install scriptlet): stamped for each set (`stamp.sh full`, below), it depends on the eight core packages at exactly `pkgver-R` and on `kwin-fusion` at its exact version, holds Arch's `plasma` group in the series (versioned dependencies and conflicts) and installs the record `share/plasma-fusion/full-profile` (`kwin=`, `tag=`), as Fedora's metapackage does. Those pins replace `IgnorePkg`: pacman refuses an update that would break the set |
| `packaging/arch/full-repo/pins.sh --kwin-pkgbuild FILE --pf-pkgbuild FILE --gate FILE` | a set's pins, printed as the manifest's `{"pins": …, "built_against": …}`, from the recipes' `.SRCINFO` and the build root's sync databases (`pacman -Si`, `pacman -Sgq plasma`; nothing installed): Qt's version and the `qt6-*` modules kwin-fusion and the compiled packages depend on; plasma-workspace's version and its series bounds; Arch's `plasma` group, each member with its version and epoch; the members kwin-fusion bounds (`plasma_deps`), those the metapackage bounds (`plasma_held_depends`: what the set depends on, plus `plasma_watched`, the login check's `DB_PACKAGES[pacman]` names read as text from `--gate`) and those it holds by a conflict (`plasma_held_conflicts`: the rest but `kwin`); each compiled package's sonames (`so`); the versions built against. Exits 2 without a `plasma` group, with a member outside plasma-workspace's series (judged without its epoch), with a Qt module at another version than `qt6-base` (each is pinned at exactly `qt`), or when the login check watches a package outside the group |
| `packaging/arch/full-repo/stamp.sh` | writes a set into a recipe. `pkgver-of-tag TAG`: `v6.8.4-pf1` gives `6.8.4.pf1`. `bounds VERSION`: `MIN MAX`, `6.8.4` gives `6.8.0 6.8.80` and a pre-release such as `6.8.90` gives `6.8.80 6.9.80`; the upper bound is always a series' own `X.Y.80`, since KDE numbers the next series' pre-releases from there. `kwin-fusion --pins FILE --tag TAG --commit SHA --from tag\|commit --recipes SHA --pkgrel R IN OUT`: `_upstream`, `_pfnum` and `pkgrel`; the source (the fork's commit for a candidate, its signed tag checked against the release key for a build that goes to live); `xdata` (`source=archledger/kwin@SHA`, `recipes=SHA`, `set=R`, which makepkg writes into `.PKGINFO`, not `.SRCINFO`); every `qt6-*` dependency pinned to the exact Qt (`'qt6-base=6.12.1'`, any Arch `pkgrel`), each `plasma_deps` name held in the series with its own epoch (`'libplasma>=6.8.0' 'libplasma<6.8.80'`), and the sonames added (`libinput.so`, which makepkg versions). `plasma-fusion --pins FILE --commit SHA --from tag\|commit --recipes SHA --pkgrel R IN OUT`: the same for Plasma Fusion's own PKGBUILD (`pkgrel`, `xdata` naming `archledger/plasma-fusion@SHA`, the source at the commit or at the PKGBUILD's own signed tag `v${pkgver}`); in each compiled package (a `package_NAME()` that does not set `arch=(any)`) every `qt6-*` is pinned to the exact Qt, `qt6-base` is added when absent and its sonames (`so`) are added, while the `any` package keeps its plain `qt6-declarative`; and the AUR's pacman hook is deleted, the two lines of `package_plasma-fusion()` that install it and its script and the comment above them (a layout without exactly those lines exits 2), since on a full machine the repository rebuilds the parts and the hook's advice, a rebuild from the AUR, is refused by the exact pins. Read back, every compiled package must have `qt6-base=QT` and no unpinned `qt6-*`, and the `any` one no pinned `qt6-*`. `full --pins FILE --pf-pkgbuild FILE --gate FILE --kwin VERSION-REL --kwin-tag TAG --recipes SHA --pkgrel R IN OUT`: the metapackage, with Plasma Fusion's `pkgver` and packages (`_pf_packages`) from `--pf-pkgbuild`; `depends` holds each of them at exactly `pkgver-R`, `kwin-fusion=VERSION-REL` (`REL` must be `R`, else exit 2: every package of a set shares it), and both series bounds of each `plasma_held_depends` name; `conflicts` holds `NAME>=MAX` for each `plasma_held_conflicts` name, which keeps an installed member in the series and never installs an absent one; every bound carries the member's epoch (`bluedevil>=1:6.8.80`: `vercmp 1:6.8.4 6.8.80` is 1); the record is `kwin=VERSION-REL` and `tag=TAG`. Before it writes anything it checks the coverage and exits 2 otherwise: every `plasma` group member but `kwin` is in exactly one of the two lists, and every package the login check (`--gate`, the file `pins.sh` read, read the same way) watches is held by a dependency (`kwin` by `kwin-fusion`'s, a Qt module by the Qt pins, any other name by its bounds), so the two cannot drift. It edits only one-line variables and whole `depends`/`conflicts` blocks of the forms the recipes use (`full` writes its blocks from the set), refuses anything else naming the line, and reads its result's `.SRCINFO` back. Each of the three refuses (exit 2) a pkgrel `R` below 101: the full repository's range, disjoint from the AUR's (99 and below). The version rules are `rules.sh`, of which the repository's publish gate (`check-set.sh`) sources a byte-identical copy (`lib/rules.sh` there, which its tests compare with this file at its `recipes.ref`); makepkg always runs as an unprivileged user (`run-makepkg.sh`: `builder`, or `PF_MAKEPKG_USER`), because the build runs both scripts as root. `pins.sh` and `stamp.sh` read the login check's `DB_PACKAGES[pacman]` line and the recipes' `.SRCINFO` through one sourced reader, `recipe-read.sh` (`gate_names`, `srcinfo_packages`, `read_packages`; it only defines them), so the pins and the stamped metapackage cannot read them differently. Test: `tools/tests/packages/arch-full-stamp.sh` (as root in an `archlinux:base` container; its usage line has the command) |
| `packaging/arch/full-repo/records.tsv` | for each key of each compiled part's built-against record, the Arch package whose version it records and what a new version of it needs: `exact` (the decoration's `kdecoration`: a rebuild through the lane), `pinned` (every part's `qt`: the Qt pins), `set` (the navigation's `kwin`: rebuilt with every set) or `ignore` (the `kf` of the style, settings, quick look and copy text: recorded only; since #301 the login check keeps the style on for the same or a newer KDE Frameworks). The full repository's build reads each part's record values into its manifest, and its watch asks Arch only for the packages of `exact` and `ignore` rows ([full-profile.md](../full-profile.md), "Arch: the full profile's repository"). A change to how the login check compares a record changes its row in the same pull request (gate.md). `arch-full-stamp.sh` checks that each key the parts' `CMakeLists.txt` write has exactly one row, that no row names a key no part writes, and that each row's package is Arch's (or, for `set`, the set's own) |
| `packaging/debian/`, `packaging/build-deb.sh` | one source package, eight binaries; `--target ubuntu:SERIES` (PPA, `X.Y.Z-0ppa1~SERIES1`), `neon`, `debian:testing` (`X.Y.Z-1~TARGET1`) or `plain` (`X.Y.Z-1`, only the shared `.deb` is published for other Debian-family systems); `--source` makes the unsigned source package for Launchpad. Each build writes its own changelog entry (the target's version) above the release entries, dated from the source (`SOURCE_DATE_EPOCH`, else the commit's time), or a second after the newest release entry when that one is as late or later: the newest entry must be the newest (lintian's `latest-changelog-entry-without-new-date`, #180). The navigation package depends on the KWin series it was built against (`kwin-wayland (>= built, << next minor~)`). The main package depends on the programs its scripts run: `libkf6config-bin` (kreadconfig6, kwriteconfig6), `systemd` (busctl) and `libglib2.0-bin` (gdbus: the power tiers' event stream, the dock's tent posture, the login check's notification; #294); `tools/tests/packages/deb.sh` checks those Depends |
| `packaging/nix/`, `flake.nix` | the Nix packages and the NixOS module (nixos.md) |
| `packaging/stamp-installer.sh` | the release's installer (installer.md) |

Each compiled part installs `share/plasma-fusion/built-against/<part>`. `plasma-fusion status`
compares the navigation build with the installed KWin (`kwin_wayland --version`) and the
decoration build with the installed KDecoration. These upstream versions can move independently
on the full profile (#194). Rebuild notes here and in the AUR pacman hook describe the packages
on disk; on an Arch full-profile machine (a `full-profile` record whose `kwin=` pin has a full-set
`pkgrel` of 101 or higher), decoration and navigation mismatch notes point to the full profile's
repository (`sudo pacman -Syu` once a matching set is published) instead of advising a local package
rebuild. The [login check](gate.md) reports what it switched off separately in `status`.

* **Decoration:** setup and login require a tested system and a system
  `built-against/decoration` record matching both the installed KDecoration and Qt upstream
  versions exactly (#305; never compared against `kwin`, #194). Without a verified match, the
  login check holds the title bars on the Plasma Fusion Aurorae theme (or Breeze if Aurorae is
  missing) across logins and `plasma-fusion update` until a rebuilt `plasma-fusion-decoration` is
  installed (`gate.md`, "A window decoration built for another KDecoration or Qt").
* **Tablet navigation:** setup and login require a tested system and exactly one `kwin=` line
  in the system `built-against/navigation` record. Its plain version number must match the
  installed KWin's upstream version exactly. Without a verified match, KWin handles the edges.
  A matching build lets the check restore navigation unless the user changed the setting.
  Setup requests a live load only if the running KWin also reports that version. Otherwise it
  defers the load to the next login. These checks cannot unload code already in use or prevent
  a manual load. The [effect](navigation-cpp.md) itself stays idle if the running version
  differs or the compositor lacks the required offscreen opacity capability.

For KDecoration, `status` asks only the first package database whose files are present (rpm,
pacman, dpkg or Nix). Pacman needs a package directory, not just `ALPM_DB_VERSION`.
If the database reports two KDecoration versions (Debian binaries mid-upgrade or two Nix store
paths), the version is ambiguous and `status` gives no decoration note. On NixOS the system
profile's own `nix-store` answers when it is not on the PATH. Each database query has a time
limit (`timeout 3`), so a locked database leaves the version unknown instead of hanging `status`.
`plasma-fusion status` also prints a read-only `Display / HiDPI:` section reporting active output
scales and mixed-DPI detection (from `kscreen-doctor -j` in a graphical session or
`kwinoutputconfig.json`, testable offline via `PF_CONFIG_HOME`), `kwinrc [Xwayland] Scale` when
present, greeter HiDPI status (SDDM `EnableHiDPI` or `plasma-login-manager` display scale,
degrading cleanly when `/var/lib/plasmalogin` requires root), and a one-line
`--electron-wayland` hint only when a display is scaled (`scale != 1`) and `ElectronWayland` is
off (`tools/tests/status-unit.sh` case 30).
The CI workflow `packages` checks Fedora, Arch, Debian testing, Ubuntu and KDE neon builds in
containers (`tools/tests/packages/`). The [NixOS](nixos.md) package builds run separately.

The seven compiled Arch packages depend on `gcc-libs`. The split PKGBUILD also lists it in
`makedepends` because makepkg resolves build dependencies before it runs the individual package
functions. The Arch job checks the recipe and built packages with namcap before installation.

## The profile and the compositor's capabilities

`plasma-fusion status` says which profile this is and what the running KWin can do
([ADR 0001](../adr/0001-two-profile-distribution.md)):

```
  installed KWin: 6.8.4
  profile: full (the maintained KWin fork, pinned at 6.8.4-3.fc44.pf4, fork tag v6.8.4-pf4)
  the running KWin's capabilities:
    thumbnail source lifecycle: version 1
    offscreen opacity: version 1
    transient tiling (dynamic tiling): yes
```

* **The profile** is read from `share/plasma-fusion/full-profile`, which only the
  `plasma-fusion-full` metapackage installs (`kwin=` the pinned KWin's exact package version,
  `tag=` the fork tag it is built from; the Fedora spec writes both from `kwin_full_pin`, and
  `packaging/check-full-profile.sh` checks what it writes). Without the file the profile is
  `stock (the distribution's KWin)`. The display keeps the exact pin and tag. For comparison
  with the installed KWin, Fedora's `6.8.4-3.fc44.pf4` and Arch's `6.8.4.pf4-119` both pin
  `6.8.4`. The Arch suffix is removed only for a full set's release (101 or higher) and a
  matching tag (`v6.8.4-pf4` here). A fourth upstream component counts. If the versions differ,
  a note names both. On Arch, check that KWin and Plasma Fusion come from the same full profile
  set, or log out of Plasma and run `install.sh --full-restore` from a TTY or SSH (confirmed Arch
  sets advise checking the set or `--full-restore`; case 6a). A pin
  in Arch's form with a full set's `pkgrel` (101 or higher), which only Arch's metapackage writes,
  adds `note: If pacman -Syu asks "Remove plasma-fusion-full? [y/N]", answer no and wait for a
  matching set.`: the installer's `FULL_ARCH_WARNING` in the same words (installer.md, "On Arch";
  `status-unit.sh` case 6c compares the two texts, and case 6d checks that `status`'s only pacman
  query is `pacman -Q kdecoration`, unaffected by `kwin-fusion` providing `kwin`, and that
  decoration and navigation mismatch notes point to the full repository).
* **The capabilities** are asked of the running compositor, because a version string does
  not tell the fork from stock KWin (both say 6.8.4 here). After an update, the session can still
  run the previous KWin until the next login:
  * offscreen opacity (`plasmaFusionOffscreenOpacityVersion`) is a property of every scene
    effect, and KWin's support information (`org.kde.KWin /KWin supportInformation`) lists
    the properties of the effects it has loaded;
  * the thumbnail source lifecycle (`plasmaFusionThumbnailSourceLifecycleVersion`, a property
    of the `WindowThumbnail` item) and the tiling facade (`Workspace.transientTiling`) are
    visible only from inside KWin's scripting. A probe script is loaded for a moment
    (`loadDeclarativeScript`, run, unloaded; its file removed), says what it sees in one
    line, and the command reads that line from the session's journal. The file has a
    directory of its own under `$XDG_RUNTIME_DIR`, made for the call: KWin's QML loader
    reads a directory once and keeps what it found for as long as KWin runs, so a file made
    later in a directory it has read fails to load ("File name case mismatch") - with the
    probes side by side, only the first call of a session got an answer.
    Where KWin does not log to the journal the two lines say that they could not be asked.
  Stock KWin answers `none of the fork's (every feature uses its stock fallback)`. Outside a
  Plasma session nothing is asked.
* Three notes name a mismatch. The full profile installed while the running KWin advertises
  nothing: the session still runs the KWin from before; log out and in. Capabilities without
  the full profile, the KWin on the disk put there after the session's KWin started: the
  state between `--full-restore` and the next login, where the packages are the
  distribution's again and the session keeps the fork until it ends; log out and in.
  Capabilities without the full profile otherwise: a fork installed by hand.
  The second is told from the third by times, not by the program's link in `/proc`, which
  cannot be read (`kwin_wayland` carries a file capability): the boot time plus the process's
  start in clock ticks against the installed program's change time (`kwin_replaced`). The
  start read this way is up to two seconds early, since the boot time and the ticks are both
  rounded down; the program counts as replaced only from two whole seconds after it on, so a
  KWin started right after its program was written is never taken for an older one, and a
  program replaced within two seconds of KWin's start may be missed. The change time also
  moves with the file's attributes and links and with the clock, so the note says what the
  times say (the KWin on the disk was put there after this session's KWin started) and names
  `--full-restore` as the usual way there. Without `getconf` the clock ticks are taken as a
  hundred a second. Without an answer the note is the third.

`tools/tests/status-unit.sh` (CI `build`) runs the command against stand-ins for
`kwin_wayland`, `busctl`, `journalctl` and the package databases (`rpm`, `pacman`,
`dpkg-query`, `nix-store`) through those cases, and checks the probe KWin is given.

## 1. The RPMs

### Build

```
packaging/build-rpm.sh [--topdir DIR] [--compiled] [--no-lint]   # default DIR: build/rpmbuild (git-ignored)
```

* `packaging/fedora/plasma-fusion.spec` with this tree's version (`packaging/version.sh --rpm`) and
  Release `1`, plus `.dirty<UTC yyyymmddHHMM>` when the working tree differs from the revision
  (each dirty test build sorts newer than the one before). Example:
  `0.2.0~281.gitcde5bb0-1.fc44`. A snapshot gets its own changelog entry on top, dated from the
  commit. An entry dated after the commit (a release pull request dates its entry on the planned
  release day) takes the commit's day in the snapshot's spec: rpm wants the `%changelog` newest
  first, and rpmlint fails an entry dated after the build (`changelog-time-in-future`).
* Without `--compiled` it builds the shared part only (`rpmbuild --without compiled`; the build
  workflow does this). With `--compiled` it builds all eight core packages. This needs KWin,
  KDecoration and KDE Frameworks headers (`dnf builddep packaging/fedora/plasma-fusion.spec`).
  Fedora 44+ also builds `plasma-fusion-notifications`, which neither profile pulls in (the
  `notifications` build option, off on Fedora 43: [notifications-cpp.md](notifications-cpp.md)).
* The Fedora 44 and 45 Full builds use one KWin tag. The spec selects the exact EVR for
  the build target, including the Fedora release in the dist tag. The release check rejects
  mismatched versions or fork revisions. The `plasma-fusion-full` metapackage brings each
  Full build to ten non-debug RPMs,
  including the optional notification applet. Only the full profile's Copr project builds
  the metapackage. It needs `--with full` and
  `%global kwin_full_pin <the fork tag's exact EVR>` (for example `6.8.4-3.fc44.pf4`; the pin's
  pf suffix carries any number of digits, so `pf10` is as valid as `pf2`). A full build with the
  pin unset, or with a pin carrying another Fedora release, is a hard error rather than a silent
  skip; `packaging/check-full-profile.sh` exercises those gates
  ([full-profile.md](../full-profile.md)).
* A full build compiles against the KWin it pins: it requires `kwin-devel = <pin>` (the fork's,
  from its own Copr project) instead of `cmake(KWin)`, which takes the newest `kwin-devel` in the
  build root, Fedora's once that is newer than the pin. If the upstream versions differ, the
  login check disables that navigation build (#191). Not both requirements: next to a newer
  `kwin-devel` they cannot both get their best candidate, and mock's dnf runs with `best=1`. Its
  `%check` also refuses a navigation effect whose `built-against` record names another KWin than
  the pin's upstream version. `packaging/check-full-profile.sh` checks both.
* A full build's packages sort above the stock project's builds of the same version: its dist tag
  is `.fc44.full` (`%global dist %{?dist}.full`), so they are `X.Y.Z-1.fc44.full`, and a machine
  that switches from the stock profile takes the full project's eight core builds (#197).
  The suffix is in the dist tag rather than after it on the Release line, which keeps
  `%{?dist}` at its end: `build-rpm.sh` rewrites the line to `RELEASE%{?dist}`, and Packit's
  source packages find the dist tag only there. `packaging/check-full-profile.sh` checks the
  releases, the Release line and the spec `build-rpm.sh` writes.
* The source tarball is the working tree as it is (tracked plus untracked, not git-ignored files;
  `git ls-files --cached --others --exclude-standard`), stable order, owners 0, the revision's
  commit time as mtime. git is only read (`--no-optional-locks`: no index refresh).
* Repeatable: `SOURCE_DATE_EPOCH` is the revision's commit time, rpm takes it as the package's
  build time (`use_source_date_epoch_as_buildtime`) and clamps the files' times to it, and the
  build host is recorded as `reproducible`.
* `%build` runs `tools/build.sh` into `_stage/` (no display, `QT_QPA_PLATFORM=offscreen`, session
  variables removed), the Plymouth generator and `packages/sddm-theme/build.sh` into `_sddm/`;
  the installer takes its `_sddm/plasmafusion` child. With `--compiled` it runs seven CMake builds,
  or eight with the notification applet on Fedora 44+. The settings page, Quick Look, Copy Text
  overlay and notification applet derive their QML timestamps from their sources (kcm-cpp.md).
* `%install` runs `packaging/install-tree.sh` and `cmake --install` for each compiled part; every
  QML/JS file of all packages gets a time derived from its content, before the clamp date.
  Qt's QML disk caches (`~/.cache/kwin/qmlcache`, `~/.cache/plasmashell/qmlcache`, ...) reuse a
  compiled file while its source's time is unchanged, and the clamp to the `%changelog` day gave
  0.3.0 and 0.3.1 equal times: after updating from 0.3.0, KWin and plasmashell kept running 0.3.0's
  snap script and dock. Content-derived times stay reproducible, change with every edit, and make
  an update replace the compiled copies at the next login. The Debian rules do the same.
* `%check`: every naming-table package has its `metadata.json` (the pen menu, the desktop cards,
  the two layout templates, the tablet, scratchpad, and presentation scripts included), all four icon/cursor themes their
  `index.theme`, the login background exists, and what the per-user step takes from the package
  is there (power-tiers unit and the sixteen helpers, pen templates, login check, pen defaults, the
  Global Themes' `ensure-topbars.js`, the font fallback, the switcher's shader, the snap script's
  `ensureTopBars.js`, the command and its version files, each compiled part's record); every
  QML/JS file has its content-derived time; no absolute links; no link is dangling (Breeze's two
  themes are linked into the buildroot for the moment of the check).
* The shared part holds no compiled code but is built per architecture with the compiled parts:
  rpm builds noarch subpackages of an arched package, not the other way round.

### Contents (`rpm -qpl`, 12 000+ entries, 10 MB)

| Installed at | From the build | Notes |
|---|---|---|
| `/usr/share/color-schemes/PlasmaFusion{Dark,Light,HighContrast}.colors` | foundation | directory has no owner in Fedora 44: co-owned |
| `/usr/share/plasma/look-and-feel/org.plasmafusion.{dark,light}.desktop/` | lookandfeel | |
| `/usr/share/plasma/desktoptheme/plasma-fusion-{dark,light}/` | plasma-style | |
| `/usr/share/plasma/plasmoids/org.plasmafusion.*/` | top bar, quick settings, launcher, dock, desktop cards | glob, so new Plasma Fusion widgets are packaged without a spec change |
| `/usr/share/plasma/shells/org.plasmafusion.lockshell/` | lockscreen | |
| `/usr/share/sddm/themes/plasmafusion/` | `packages/sddm-theme/build.sh` | QtQuick login theme, metadata and `theme.conf`; installing it changes no SDDM setting, `greeter-apply.sh` chooses it (sddm.md) |
| `/usr/share/plasma/layout-templates/org.plasmafusion.panel.{topbar,dock}/` | lookandfeel | the "Add Panel" entries; the directory belongs to plasma-desktop |
| `/usr/share/icons/{PlasmaFusion,PlasmaFusion-Dark,PlasmaFusion-cursors,PlasmaFusion-Light-cursors}/` | icons, cursors | all 8 816 links kept (see below) |
| `/usr/share/aurorae/themes/PlasmaFusion{Dark,Light}{,-Left}/` | decoration | `aurorae/` and `aurorae/themes/` co-owned (no owner in Fedora) |
| `/usr/share/wallpapers/PlasmaFusion{,-*}/` | foundation | |
| `/usr/share/kwin/tabbox/org.plasmafusion.switcher/`, `/usr/share/kwin/scripts/plasmafusion-{snap,attach,placement,workspaces,scratchpad,presentation,tablet}/` | kwin, kwin-tablet | see "KWin paths"; the switcher's compiled shader (`shaders/thumbnail.frag.qsb`) is the repository's file unless `qsb` is installed at build time |
| `/usr/share/konsole/PlasmaFusion{Dark,Light}.colorscheme`, `Plasma Fusion.profile` | foundation | `konsole/` co-owned (Konsole 26.08 installs nothing there) |
| `/usr/share/org.kde.syntax-highlighting/themes/Plasma Fusion {Dark,Light}.theme` | foundation | `themes/` co-owned |
| `/usr/share/fonts/plasma-fusion/*.ttf` + `OFL-Manrope.txt`, `OFL-SpaceGrotesk.txt` | foundation (static per-weight files) | the OFL texts are marked `%license`; `font(manrope)` etc. provides generated automatically |
| `/usr/share/plasma-fusion/backgrounds/` | foundation | `dusk-ridge-dark-{dimmed,blurred,login,splash}.png` |
| `/usr/share/plasma-fusion/pen/templates/{Note,Whiteboard}.xopp` | pen | the pen menu finds them with StandardPaths |
| `/usr/share/plasma-fusion/powerfx/plasma-fusion-powerfx.service` | powerfx | where `fusion-config.sh` looks for the unit to enable it per user |
| `/usr/libexec/plasma-fusion/` (16 helpers: `plasma-fusion-app-icons`, `plasma-fusion-app-pair`, `plasma-fusion-camera-kill`, `plasma-fusion-charge-limit`, `plasma-fusion-clipboard-plain`, `plasma-fusion-config-write`, `plasma-fusion-copytext`, `plasma-fusion-dragshelf`, `plasma-fusion-gpu-launch`, `plasma-fusion-keyboard-keys`, `plasma-fusion-libreoffice`, `plasma-fusion-portal-login`, `plasma-fusion-powerfx`, `plasma-fusion-presentation`, `plasma-fusion-v4l2-readers`, `plasma-fusion-workspace-set`) | `.local/libexec/plasma-fusion/` of the build (`appicons`, `apppairs`, `privacy-killswitch`, `power/charge-limit`, `clipboard-plain`, `config-write`, `copytext`, `dragshelf`, `gpu-launch`, `keyboard`, `compat`, `portal-login`, `powerfx`, `presentation`, `livechips-v4l2`, `workspacesets`) | in each user unit's `ExecSearchPath` (installed under `/usr/lib/plasma-fusion/` on Arch and `$out/libexec/plasma-fusion/` on NixOS); nothing is enabled by the package ([`PACKAGING.md`](../PACKAGING.md)) |
| `/usr/share/plasma-fusion/config/` | the build's `.config`: `gtk-{3,4}.0/{gtk.css,plasma-fusion.css}`, `fontconfig/conf.d/60-plasma-fusion-fallback.conf`, `systemd/user/plasma-fusion-powerfx.service` | templates for the per-user step only (the user unit is installed from `plasma-fusion/powerfx/` instead); the package writes nothing into a home directory |
| `/usr/share/plasma-fusion/tools/{device,system,pen}/*.sh`, `tools/device/gate/plasma-fusion-gate.sh`, `tools/device/previous-theme.py`, `tools/system/arch-full-restore.c` | `tools/device`, `tools/system`, `tools/pen` | shebangs become `/usr/bin/bash` (Fedora's brp-mangle-shebangs); `arch-full-restore.c` is mode `0644`; the login check and "My previous desktop" generator sit where `fusion-config.sh` expects them |
| `/usr/share/plasma-fusion/docs/` | `README.md`, `INDEX.md` (the documentation index), guides, policy pages, `assets/` and `security/*.asc`. The installer rewrites links to bundled files for offline use. Source-only files and design previews link to the matching release tag online. | `%doc` |
| `/usr/bin/plasma-fusion` | `tools/plasma-fusion` | `setup`, `update`, `status`, `gate`, `restore`, `export`, `import`, `tiling-shortcuts`, `workspace-sets`, `wallpaper-video`, `drop-user-copy`, `version` (device.md) |
| `/usr/share/plasma-fusion/{version,tested-plasma.txt,items.txt}` | `VERSION`, `packaging/tested-plasma.txt`, install-tree.sh | the version, the tested Plasma series (login check), the package's top-level entries (`drop-user-copy`) |
| `/usr/share/plasma-fusion/built-against/{decoration,style,settings,navigation,quicklook,copytext,launcherentry,notifications}` | the compiled parts' CMake | one per installed compiled part; `notifications` only with the optional applet |
| `/usr/lib64/qt6/qml/org/plasmafusion/launcherentry/` | `packages/launcherentry-cpp` | `plasma-fusion-launcherentry` supplies the [dock](shell-dock.md) with app badge counts and progress |
| `/usr/share/licenses/plasma-fusion/{GPL-2.0-or-later,LGPL-2.0-or-later,CC-BY-SA-4.0,CC0-1.0,OFL-1.1}.txt` | `LICENSES/` | `%license` |

Not in the RPM: per-user files (`~/.config/gtk-*`, the lock-screen systemd drop-in, kdeglobals and
every other setting). `fusion-config.sh` stays the per-user step.

License tag: `GPL-2.0-or-later AND LGPL-2.0-or-later AND CC-BY-SA-4.0 AND CC0-1.0 AND OFL-1.1`
(code and KDE-derived QML; artwork and documentation; metadata and plain data; fonts).

**KWin paths (checked in 6.7.5).** KWin looks up window switchers in `kwin-wayland/tabbox/` then
`kwin/tabbox/` (`tabboxhandler.cpp`), scripts in `kwin-wayland/scripts/` and `kwin/scripts/`
(`scripting.cpp`, the scripts KCM, screen-edge KCM), and the outline QML by the relative
`[Outline] QmlPath` in all data directories. The KPackage structures install to `kwin/tabbox/` and
`kwin/scripts/` (`plugins/kpackage/*`), which is also where the build puts them per user; the
package uses the same `kwin/` paths. `/usr/share/kwin/tabbox` belongs to kdeplasma-addons,
`/usr/share/kwin` and `kwin/scripts` to nobody: all three are co-owned.

**Icon links.** The per-user themes hand 1 658 names back to Breeze with absolute links into
`/usr/share/icons/breeze{,-dark}` (right for `~/.local/share`). In the package they become
relative links (`../../../../breeze/actions/16/x.svg`, computed lexically with `realpath -m -s`, so
the link still names the Breeze file, not what that file points to today). They resolve in any
root the package is installed to, and rpmbuild no longer prints 3 316 "absolute symlink"
warnings. Relative links inside the themes (into `art/`, `glyphs/`, the `@2x` directories) are
unchanged. Requires `breeze-icon-theme >= 6.30` (the version the links were made against).

**Scriptlets: none.** Fontconfig's file trigger (`fc-cache -s` on `/usr/share/fonts`) refreshes the
font cache. The only icon-cache triggers on Fedora 44 are per theme (hicolor, Adwaita, Breeze
each carry their own); following the icons part ("No icon cache is shipped") the Plasma Fusion
themes get no `icon-theme.cache`, so there is no cache that could go stale after an update. KPackage
reads `metadata.json` directly (no sycoca step).

**Requires** (`plasma-fusion`): `plasma-workspace`, `plasma-desktop`, `libplasma`, `kwin`,
`aurorae`, `plasma5support` (all >= 6.7), `breeze-icon-theme >= 6.30`, `fonts-filesystem`,
`kde-filesystem`, `qt6-qtdeclarative`, `python3`, `polkit`,
`/usr/bin/{kreadconfig6,kwriteconfig6,busctl,gdbus,setpriv}` (the scripts; `busctl` also sends the
change notifications of `plasma-fusion-config-write`, docs/parts/config-write.md; `gdbus` runs the
power tiers' event stream, the dock's tent posture, and the login check's notification, #294;
`tools/tests/packages/fedora.sh` checks these Requires), `python3-pillow`, and
`(librsvg2-tools or python3-pyside6)` (app icons). **Recommends**: the six compiled desktop parts
of the same build (`plasma-fusion-decoration`, `plasma-fusion-settings`, `plasma-fusion-quicklook`,
`plasma-fusion-copytext`, `plasma-fusion-style`, `plasma-fusion-launcherentry`), plus `tesseract`,
`qt6-qtmultimedia`, `/usr/bin/ffmpeg`, `/usr/bin/ffprobe`, `kde-gtk-config`, `breeze-gtk-gtk3`,
`breeze-gtk-gtk4` and `xdg-desktop-portal-gtk`.
**Suggests**: `plasma-fusion-navigation`, `xournalpp`
(the pen menu's tiles; as a weak dependency it would bring TeX Live, about 300 MB, so `setup --pen`
installs it without its own weak dependencies), `python3-pyside6`, `kate`, `marknote`, `konsole`,
`plasma-login-manager`, `plasma-integration-qt5`, `plasma-breeze-qt5`.
Each compiled part requires `plasma-fusion` of the same version and release,
and its KDE/Qt runtime libraries (see [`PACKAGING.md`](../PACKAGING.md)).

**rpmlint**: no errors with the justified filters of `packaging/plasma-fusion.rpmlintrc`:
`dangling-relative-symlink` for the Breeze and hicolor hand-back links (targets in a required
package or an app's own; `%check` proves the Breeze ones resolve), `dangling-symlink` for the Flatpak
ones, `no-binary` for the shared part (arched only because of the compiled subpackages) and the
full profile's metapackage, `incorrect-fsf-address` (the GPL text as published, in each package),
`spelling-error 'usr'` (paths in `%description`). CI builds no full profile, so
`packaging/check-full-profile.sh` checks the metapackage's filters, with its licence texts read
from the spec's file list and from the texts themselves. The warnings a stock build
leaves (rpmlint 2.8.0, Fedora 44, 2026-11-29): no manual page for `plasma-fusion` and
`plasma-fusion-quicklook`, no documentation in the copytext, decoration, quicklook, settings and style
packages, a font and its OFL text that the Plymouth theme carries again, and a desktop file without
its own binary (System Settings runs the module). A full build also reports no documentation in
the metapackage, and `incoherent-version-in-changelog`: its release ends in `.full`, its changelog
entry does not.

### Install, upgrade, remove (root)

```
dnf install $(ls ./plasma-fusion*-0.2.0*.rpm | grep -v -- -notifications-)
                                                            # also upgrades an older build
dnf install ./plasma-fusion-notifications-0.2.0*.rpm        # optional (Fedora 44 and later)
rpm -V plasma-fusion                                        # verify (no output = clean)
dnf remove plasma-fusion                                    # rollback (run greeter-restore.sh first
                                                            # when the greeter uses Plasma Fusion)
```

Per-user copies in `~/.local/share` win over `/usr/share` (XDG data order), so installing the
package does not change a session that already has the per-user build: `plasma-fusion status` warns
about them and `plasma-fusion drop-user-copy` moves them aside (device.md).

Each user then runs, inside their Plasma session, `plasma-fusion setup` (after later updates
`plasma-fusion update`; a login notice says when). Most people use the installer instead
(installer.md), which picks the channel and runs that step.

### Rebuilt Fedora packages

`packaging/patches/` holds patches to Fedora packages that Plasma Fusion needs before upstream ships
them, each directory with a build script and a README (what, why, rebuild, when to drop). They are
not part of the plasma-fusion RPM; a machine installs them separately.

| Package | Release | Why | Test (private sessions, plasmashell under gdb) |
|---|---|---|---|
| plasma-workspace | `6.8.3-1.fc44.pf1`, `6.8.3-1.fc45.pf1` (for Fedora's 6.8.3; Fedora now ships 6.8.4, for which no rebuild has been made or tested, and the KDE bug is still open on 2026-12-09) | the global menu's Search crashes plasmashell after the active app rebuilt a submenu (KDE [bug 526561](https://bugs.kde.org/show_bug.cgi?id=526561), open; no fix on master or Plasma/6.8 on 2026-11-16); with `menuSearch` off (the default) the top bar shows Search only with this build (docs/parts/shell-topbar.md) | 6.8.3, Fedora 44 test container, 2026-11-16: stock applet: the bug report's reproducer, a window switch with stale results and the typing sequence crash (3 of 3), the same keys without a menu change do not (0 of 2); rebuilt applet: 0 crashes in 9 sequences that listed results, 8 with the menu changing under them (in 7 the screen showed the held results deleted before the key) and one activating a result with Return; with Plasma Fusion's top bar and `menuSearch` off, Search is shown only with the rebuilt applet. Fedora 45: built, not run. 6.7.5, ThinkPad, 2026-10-02: in each of two runs, 3 of 3 crashes and 0 in 9 |

The optional [KWin backport](../../packaging/patches/kwin/README.md) adds the
`Window.requestedGeometry` property and change notification to Fedora 44 KWin 6.7.5, as a
downstream patch: KDE closed the merge request without merging it on 2026-10-26. It gives
scripts the requested rectangle separately from the committed frame. It does not alter window
placement or enable automatic tiling. Stock KWin remains supported; any consumer must detect the
property at runtime. The directory contains the patch, guarded source-RPM rebuild scripts and
offline packaging tests. Plasma Fusion does not publish the packages, and its installer never
installs a patched compositor. Tested on 2026-10-26 (ThinkPad):

- eight native KWin test suites on the patched source, 532 QtTest results;
- a full RPM build whose packages match Fedora's in files and dependencies, with the six checked
  window-class layouts unchanged;
- in a Fedora 44 VM: installation, a new login whose compositor reports the property through a
  Konsole resize until it settles, and rollback to Fedora's build with `dnf distro-sync`.

A placement-script consumer and a patched CI lane are separate steps.

## 2. The login greeter (plasma-login-manager 6.7.5)

Sources read: `plasma-login-manager` v6.7.5 from invent.kde.org (`build/sy/src/`), KConfig v6.30.0
(`src/core/kconfig.cpp`, `kconfigdata.cpp`), plasma-workspace 6.7.5 (`kcms/colors`,
`wallpapers/image`).

### What "Apply Plasma Settings…" does

* `kcm.cpp` `PlasmaLoginKcm::synchronizeSettings()` reads the user's `kdeglobals`, `plasmarc`,
  `plasma-localerc`, `kcminputrc`, `kwinoutputconfig.json`, `fontconfig/fonts.conf` and `kxkbrc`
  (each `QStandardPaths::locate(GenericConfigLocation, …)`, i.e. `~/.config` first) and passes their
  text to the KAuth action `org.kde.kcontrol.kcmplasmalogin.sync`.
* `plasmaloginauthhelper.cpp` `sync()`: repairs ownership of the greeter home (6.6 upgrade), then
  **as the `plasmalogin` user** (fork + setgid/setuid) removes `~/.cache` (the Plasma style cache,
  see `ThemePrivate::useCache`) and writes each file to `/var/lib/plasmalogin/.config/<name>` with
  mode 0644. Files it was not given are left alone. `reset()` removes `.config` and `.cache`.
* The greeter session start, `startplasma-login-wayland` (`startplasma.cpp`
  `setupPlasmaEnvironment()`): puts `~/.config/kdedefaults` first in `XDG_CONFIG_DIRS`; when
  `kdeglobals [KDE] LookAndFeelPackage` (default `org.kde.breeze.desktop`) differs from
  `kdedefaults/package`, writes that Global Theme's defaults there (`KLookAndFeelManager`, mode
  Defaults); applies the colour scheme when `[General] ColorSchemeHash` differs from the scheme
  file's SHA-1. So a synced Fusion user's kdeglobals (`LookAndFeelPackage=org.plasmafusion.dark.desktop`)
  needs the Global Theme **installed system-wide**, which is what the RPM provides.
* The wallpaper: the KCM's `save()` (action `…save`) writes the non-default settings, including
  `[Greeter] WallpaperPlugin` and `[Greeter][Wallpaper][<plugin>][General]`, to
  **`/etc/plasmalogin.conf`** (whole file, comments dropped) and copies a user image to
  `/var/lib/plasmalogin/wallpapers/` (images outside the greeter's reach only).
  `plasma-login-wallpaper` reads the same configuration through `PlasmaLoginSettings`.

**Configuration precedence (a finding that differs from the research).** `PlasmaLoginSettings::getInstance()`
opens `/etc/plasmalogin.conf` and calls `addConfigSources` with `/etc/plasmalogin.conf.d/*`, then
`/usr/lib/plasmalogin/defaults.conf`, then `/usr/lib/plasmalogin/plasmalogin.conf.d/*`. KConfig
6.30 parses the added sources in the order they were added and a later file overwrites an earlier
one (`parseUserConfigFiles`, `KEntryMap::setEntry`), the main file last. Effective order, lowest to
highest: `/etc/plasmalogin.conf.d/*` < `/usr/lib/plasmalogin/defaults.conf` <
`/usr/lib/plasmalogin/plasmalogin.conf.d/*` < `/etc/plasmalogin.conf`. Fedora's
`kde-settings-plasmalogin` ships `defaults.conf` with `Image` **and** `PreviewImage` =
`/usr/share/wallpapers/Fedora/`, so a `[Greeter]` drop-in in `/etc/plasmalogin.conf.d/` has no effect
on Fedora. Confirmed in a virtual session: with the drop-in in place the greeter wallpaper stayed
Fedora's (first test run, `sy-greeter` 00-wallpaper, superseded). The image wallpaper also shows
`PreviewImage` instead of `Image` whenever it is not `"null"` (`imagepackage/contents/ui/main.qml`),
so both keys must be set.

### `tools/system/greeter-apply.sh` (root)

```
greeter-apply.sh [--greeter auto|plasmalogin|sddm] [--display-from FILE | --no-display-sync] [--dry-run] [--check]
greeter-apply.sh --output DIR [--data-dir DIR] [--display-from FILE | --no-display-sync]   # no root: write into DIR (tests)
```

`--greeter` (default `auto`): the display manager `display-manager.service` names
(`sddm.service` or `plasmalogin.service`); without either alias plasma-login-manager while its user
exists, else SDDM; `--output` always writes plasma-login-manager's files. The SDDM mode is described
in [sddm.md](sddm.md), "Choosing it"; the rest of this section is plasma-login-manager's.

Recommended call (in the user's Plasma session):
`sudo /usr/share/plasma-fusion/tools/system/greeter-apply.sh` (or with explicit
`--display-from ~/.config/kwinoutputconfig.json`). When neither `--display-from` nor
`--no-display-sync` is passed and the greeter does not already have an enabled scaled output
(resolving KWin's setup-level `enabled` state in `setups` via `outputIndex`),
`greeter-apply.sh` inspects the invoking user's (`$SUDO_USER` / `$HOME`)
`~/.config/kwinoutputconfig.json` with the same owner-read (`setpriv`), symlink-refusal, 1 MiB,
and JSON validation guards and auto-syncs it if it contains an enabled scaled output (`scale != 1`);
pass `--no-display-sync` to opt out. `--display-from` copies an explicit display configuration to the
greeter, as "Apply Plasma Settings…" does with `kwinoutputconfig.json`. Without a scaled display
configuration the greeter keeps its own scale (often 1, making HiDPI panels draw smaller than the
session).

Values come from the installed Global Theme's `contents/defaults` (one source of truth):
colour scheme `PlasmaFusionDark`, Plasma style `plasma-fusion-dark`, icons `PlasmaFusion-Dark`,
cursors `PlasmaFusion-cursors`, widget style `PlasmaFusion` when Qt 6 `styles/plasmafusionstyle.so`
is installed and `built-against/style` names the installed Qt and a KF6 release the installed
one runs (the same release or an earlier one of the same major version; docs/parts/style-cpp.md,
"Version rule"), falling back to `Breeze` when absent or ABI-stale, fonts `font`, `menuFont`,
`toolBarFont`
(Manrope 9.75 pt = 13 px) and `smallestReadableFont` (Manrope 9 pt).

As the greeter user (`setpriv --reuid=plasmalogin --regid=… --init-groups --no-new-privs`, like the
helper; nothing in the greeter home is touched as root), in a clean environment (offscreen, no bus,
a temporary HOME):
1. copies the greeter's current `kdeglobals`, `plasmarc`, `kcminputrc` to a temporary directory
   (keys it does not set are kept: a previous sync's keyboard, touchpad, locale settings);
2. applies the colour scheme with `plasma-apply-colorscheme` (the same applicator as System
   Settings: every `[Colors:*]`, `[ColorEffects:*]`, `[WM]` group, `ColorSchemeHash`), after
   removing `[General] ColorScheme` so it always applies;
   `[General] AccentColor` and `accentColorFromWallpaper` are removed first: `applyScheme()` tints
   every colour with an accent it finds in kdeglobals (one could come from an earlier "Apply
   Plasma Settings…"), and the greeter shows the scheme's own colours as designed;
3. sets `[KDE] LookAndFeelPackage=org.plasmafusion.dark.desktop`, `widgetStyle`, the four fonts,
   `[Icons] Theme`; `plasmarc [Theme] name`; `kcminputrc [Mouse] cursorTheme`; with
   `--display-from`, `kwinoutputconfig.json`;
4. after the backup, puts the three files in place (write next to the target, then rename; 0644 as
   the helper does) and removes `~/.cache`.

As root: `/etc/plasmalogin.conf` gets `[Greeter] WallpaperPlugin=org.kde.image` and
`[Greeter][Wallpaper][org.kde.image][General] Image` and `PreviewImage` =
`file:///usr/share/plasma-fusion/backgrounds/dusk-ridge-dark-login.png` (the Login board's background:
Dusk Ridge dark, blurred, zoomed, under a 50 % veil; rendered by the foundation part). While the file
has no `[Greeter]` group the block is appended as text, so its comments stay; otherwise the keys are
written with `kwriteconfig6` (which drops comments, as the KCM's save does). Then `restorecon`, and a
check that the effective values (all four configuration layers in plasma-login's order) are ours.

`kdedefaults/` is left to the greeter: its next start rewrites it from the Fusion Global Theme
(`LookAndFeelPackage` changed). The explicit keys in `~/.config` win over `kdedefaults` either way.

Backup before any change: `/var/lib/plasma-fusion/greeter-backup-<UTC>/` (root, 0700, a new
directory per run): the greeter's whole `~/.config` (streamed out by the greeter user),
`/etc/plasmalogin.conf`, a `manifest` (present/absent per file the run writes), `info` (with
`before=plasma-fusion` or `before=other`: whether the greeter's `LookAndFeelPackage` already was
Plasma Fusion Dark, and `display_from=` when used), and `etc/plasmalogin.conf.applied` (what was
written, only when the file changed).

`--check` compares the greeter's files and the effective wallpaper keys with the wanted values
(exit 0 = Plasma Fusion) and prints the greeter's display scale. `--dry-run` prints unified diffs
of every file. The configuration directories are listed as plasma-login lists them (`QDir::Files`:
no hidden files, links to files included).

Nothing is restarted: the greeter shows the change the next time it starts (next logout or reboot).

### `tools/system/greeter-restore.sh [BACKUP_DIR | --greeter sddm|plasmalogin] [--dry-run]` (root)

Goes back to the state saved in BACKUP_DIR by undoing every run of greeter-apply.sh, newest
first, down to and including that one. A run on SDDM (`info` says `greeter=sddm`) is undone as
[sddm.md](sddm.md) describes; the greeter user below is looked up only for plasma-login-manager's
runs; `--greeter` undoes only one greeter's. Default BACKUP_DIR, for each of the two greeters'
runs separately: the newest backup whose `info` does not say `before=plasma-fusion`, i.e. the look
from before Plasma Fusion; when every one says it (Plasma Fusion chosen by hand before the first
run), the oldest: all runs are undone, the hand-made choice stays. (A second run of greeter-apply.sh, for example after a package update,
makes a backup of the Plasma Fusion state; restoring only the newest backup would undo nothing.) Backups of the first version of the script
have no `before=` line and count as taken before Plasma Fusion.

For each backup: as the greeter user, puts back the files that run wrote (`kdeglobals`, `plasmarc`,
`kcminputrc`, `kwinoutputconfig.json`; with their old modes) or removes them when there were none,
and replaces `kdedefaults/` with the saved copy (the greeter's session start rewrote it). Root only
reads regular files from the backup; a link that was in the greeter's `~/.config` is made again by
the greeter user and never followed by root. `/etc/plasmalogin.conf`: the saved copy goes back byte
for byte while the file is still what that run wrote; otherwise only the three wallpaper keys get
their old values (keys that already have them are left alone, because kwriteconfig6 drops the
file's comments). A drop-in `/etc/plasmalogin.conf.d/plasma-fusion.conf` from the first version
of the script is removed. At the end `~/.cache` is removed. `--dry-run` evaluates every step
against the current files (a later step does not see what an earlier one would change).
Tested on the ThinkPad: after restoring the first backup, `diff -r` of the greeter `.config` against
the backup was empty (`kwinoutputconfig.json` and `kglobalshortcutsrc` left out of the comparison;
neither script touches them), `kdeglobals` had the backup's checksum and mode 0600 again.

Manual rollback without the script (root): `cp -a /var/lib/plasma-fusion/greeter-backup-<t>/etc/plasmalogin.conf /etc/`;
as `plasmalogin`: copy back `config/kdeglobals`, delete `.config/plasmarc`, `.config/kcminputrc`,
replace `.config/kdedefaults/`, delete `.cache`. Or System Settings > Login Screen > "Reset…"
(the helper's `reset()`) and pick a wallpaper there.

### Preview without logging out

`plasma-login-greeter --test` exists (`main.cpp`: `MockGreeterProxy` instead of the daemon socket),
but paints its window dark grey. The preview therefore starts, inside a private virtual session
(tools/vsession, name `sy-greeter`), `plasma-login-wallpaper` and `plasma-login-greeter` **without**
`--test` and without `SDDM_SOCKET` (the proxy's connect to an empty socket name fails; no daemon is
contacted), `QT_QPA_PLATFORMTHEME=kde` as `startplasma-login` sets it, and HOME holding a copy of
the real `/var/lib/plasmalogin/.config` after greeter-apply.sh (its `kdedefaults` still Breeze: the
worst case). Scenario: `build/sy/scen-greeter.sh`. The daemon configuration is the real one in `/etc`.

Result (evidence `greeter-*.png`):
* idle: the Login board's background, measured equal to the render (mean RGB in three regions
  within 1/255), Manrope clock and date;
* prompt: Plasma Fusion text field (dark fill, radius, blue focus ring), Manrope, PlasmaFusion-Dark
  action icons, battery indicator; KWin's cursor theme `PlasmaFusion-cursors` (supportInformation).
  plasma-login-wallpaper blurs and adjusts the background for the prompt (contrast 0.8, saturation
  1.5, intensity 0.7), so dark areas come out up to 8/255 lighter than the board;
* the same greeter with the old (Breeze) settings for comparison: `greeter-stock-settings-prompt.png`.

The real greeter could not be checked: that waits for the user's next logout (or reboot).

### Deviations from the Login board (startup-4)

The greeter's QML is compiled into `plasma-login-greeter` (qrc), so only styling changes (accepted
deviation in PLAN.md). Stock layout: large centred clock and date (Manrope; the board: 28 px Space
Grotesk clock top left), user list with the account picture or a generic face (board: 112 px letter
avatar), Plasma text field with a separate login button (board: 340 × 48 pill with inline arrow and
reveal button and halo), power actions as a centred row of icons (board: glass circles bottom
right), session name bottom left and battery bottom right (board: session pill; EN / accessibility /
Wi-Fi / battery chips top right). No "Use fingerprint" hint (the greeter has none).

## 3. Kate and Marknote

`dnf install kate marknote` (with the weak dependencies `kate-plugins`, `kate-krunner-plugin`).
In a fresh session with only the system-wide copies (`sy-system`, `sy-systemp`, `sy-final`) and in
the per-user session (`sy-peruser2`):
* the launcher pinned `applications:org.kde.kate.desktop` (Code) and
  `applications:org.kde.marknote.desktop` (Notes) (KActivities store, agent
  `org.kde.plasma.favorites.applications`, `pins-systemwide.txt`); the Notes tile appears after
  Calendar; clicking Code opens Kate, clicking Notes opens Marknote (real clicks with pfinput);
* the dock's Code item is Kate: with Kate running the Code item shows the running mark and no extra
  task appears; Marknote (not a dock pin) appears as a task with the Notes tile icon
  (`dock-kate-marknote.png`).

The real session will not pick them up by itself: the launcher pins its defaults only when its pin
list is empty, and the dock replaced the missing Kate with KWrite once and saved that
(`applyLauncherFallbacks`). Both happened when the real session was set up without Kate (see Needs).

## Verification (ThinkPad, 2026-09-29)

Evidence: the system build run of 2026-09-30, the maintainer's records (screenshots, settings
dumps, `thinkpad-verification.txt`, `rpm-build-summary.txt`, the RPM and SRPM, the fusion-config patch).
Scenarios and seeds: `build/sy/scen-*.sh`, `build/sy/seed-common/pf-sy/` (git-ignored).


* `rpm -V plasma-fusion`: clean. 8 816 links in the four themes, none dangling, none absolute.
  12 font files in `fc-list`. `greeter-apply.sh --check`: all ok (`thinkpad-verification.txt`).
* Per-user vs system-wide (same package content; the per-user seed is the RPM payload mapped back to
  `~/.local/share` with the absolute Breeze links restored):
  `sy-peruser2` (`fusion-config.sh --install`) vs `sy-systemp` (empty HOME, RPM only, patched
  `fusion-config.sh`): settings identical except the lock-screen wallpaper path (now the system one);
  screenshots of desktop, launcher, quick settings, dock hover, Konsole, Kate, Marknote differ in
  0.05–0.19 % of the pixels, all in the clock, CPU/memory and battery text (`system-vs-peruser.png`).
  With `fusion-config.sh` as packaged (`sy-system`): no `[Outline] QmlPath`, no Konsole profile, no
  Kate/KWrite colour theme, no GTK stylesheets, lock-screen wallpaper pointing at a missing
  `~/.local/share/wallpapers/PlasmaFusion/` (Konsole 13 % of the pixels different).
* Greeter: see above. Restore tested for real, apply run again after it.
* Core dumps since the start (`coredumpctl list --since "2026-09-29 17:11:38"`): 18 `kdialog`
  (uid plasmalogin) at 17:36–17:46 from the first version of `greeter-apply.sh --check`: it ran
  `kreadconfig6` as the greeter user with root's HOME, KConfig found no writable config directory
  and tried a message box without a display. Fixed (every KDE tool now runs with a private HOME,
  offscreen; three runs since, no new dumps). 2 aborts at 17:37:51 of `plasma-login-greeter --help`
  and `plasma-login-wallpaper --help`, started by hand over SSH without a display (Qt has no
  platform). None came from the virtual sessions. The 18 kdialog entries have no core file
  (`Storage: none`); the two `--help` aborts (uid 1000) do have core files (1.1 MB each,
  `coredumpctl list` shows `present`; corrected in the review).

## ThinkPad system changes (all reversible)

| Change | Rollback |
|---|---|
| `dnf install` of `plasma-fusion` (builder: `0.1.0-6.git913b0c8.dirty202609292204.fc44` over three earlier test builds; review, 18:25: upgraded to `0.1.0-7.git380cc97.dirty202609292222.fc44`, built from the tree with the review fixes) | `sudo dnf remove plasma-fusion` (after `greeter-restore.sh`) |
| `dnf install kate marknote` (+ `kate-plugins`, `kate-krunner-plugin`) | `sudo dnf remove kate marknote kate-plugins kate-krunner-plugin` |
| Each dnf transaction invalidated a pending dnf5daemon offline update (the Sep 25 one was already stale: its rpmdb cookie predates later installs; the review's upgrade at 18:25 printed "Pending offline transaction has been invalidated" once more) | Discover prepares it again |
| `/var/lib/plasmalogin/.config/{kdeglobals,plasmarc,kcminputrc}` written, `/var/lib/plasmalogin/.cache` removed (twice: first version, restore, current version) | `sudo /usr/share/plasma-fusion/tools/system/greeter-restore.sh /var/lib/plasma-fusion/greeter-backup-20260929T214643Z` |
| `/etc/plasmalogin.conf`: `[Greeter]` wallpaper block appended | same command (puts the original back byte for byte) |
| `/etc/plasmalogin.conf.d/plasma-fusion.conf` (first version) | already removed by the restore of backup `…213719Z` |
| Review, 18:29–18:30: greeter `~/.config/kwinoutputconfig.json` scale 1 -> 4/3 (`greeter-apply.sh --display-from` with the greeter's own file, eDP-1 scale set to 4/3); applied, restored for real (whole `.config` identical to the backup afterwards), applied again. Backups `…222950Z`, `…223003Z` (`before=plasma-fusion`) | this run only: `sudo /usr/share/plasma-fusion/tools/system/greeter-restore.sh /var/lib/plasma-fusion/greeter-backup-20260929T223003Z`; everything, back to Breeze: `sudo /usr/share/plasma-fusion/tools/system/greeter-restore.sh` (undoes `…223003Z`, `…222950Z`, `…214643Z` in that order) |
| `/var/lib/plasma-fusion/` (root 0700): backups `greeter-backup-20260929T213719Z` (first version), `…214643Z`, `…222950Z`, `…223003Z`. The directory also holds `plymouth/` of the Plymouth part | `sudo rm -r /var/lib/plasma-fusion/greeter-backup-*` once no longer needed (not the whole directory: `plymouth-uninstall.sh` needs `plymouth/`) |
| `/tmp/pfv-sy-*` (virtual sessions), `/tmp/pfv-sy-rpm/` (RPM copies) | removed at the end |
| Review: `/var/tmp/pfv-rsy-gr1`, `rsy-gr43`, `rsy2-*` (virtual sessions), `/tmp/pfv-rsy-rpm/`, `/var/tmp/pfv-rsy-display/` | removed at the end |

Not touched: the real session (no input, settings, panels or processes), plasmalogin.service,
PAM, irlume, fprintd.

## Review (2026-09-29, 18:08–18:45 EDT)

An adversarial review of the RPM, the greeter scripts and the Kate/Marknote step, with fixes in this
part's files. Scratch: `build/rsy/`, `build/rsy2/` (git-ignored). Evidence: `review-*.png` in the
evidence folder.

### Findings and fixes

| # | Severity | Finding | Fix |
|---|---|---|---|
| 1 | medium | The greeter ran at display scale 1 on the ThinkPad's 1920x1200 panel (its own `kwinoutputconfig.json`), so it was drawn at 3/4 of the board's sizes, while the session and Plymouth use 4/3. The builder's preview ran at 1440x900 and did not show this. "Apply Plasma Settings…" copies `kwinoutputconfig.json`; greeter-apply.sh did not. | `greeter-apply.sh --display-from FILE` copies a display configuration as the KCM does. The file is read by its owner, never by root, links are refused, and it must parse as KWin output configuration of at most 1 MiB. `--check` prints the greeter's scale. Applied on the ThinkPad (eDP-1 at 4/3). Previews at 1920x1200 in both states: `review-greeter-scale.png`. |
| 2 | medium | After a second run of greeter-apply.sh (for example after a package update), `greeter-restore.sh` with no argument restored the newest backup, which holds the Plasma Fusion state: "undo" silently did nothing. A backup also covered only the files its own run wrote. | The backup `info` records `before=plasma-fusion` or `before=other`. Restore undoes the runs newest first, down to and including the target. The default target is the newest backup from before Plasma Fusion. Tested for real on the ThinkPad (see Verification below). |
| 3 | medium | greeter-restore.sh read backup files as root with `<"$BACKUP/config/$f"`. A symlink that the greeter user had in its `~/.config` is kept as a link in the backup, because tar stores links. Root would then follow it and copy the target (for example `/etc/shadow`) into a greeter-readable file. The report said everything in the greeter home is handled as the greeter user; the restore path was the exception. | Restore reads only regular files. A link in the backup is made again by the greeter user with `ln -sfn` and is never followed by root. The manifest records links as present. |
| 4 | medium | The documented rollback `sudo rm -r /var/lib/plasma-fusion` would also delete `/var/lib/plasma-fusion/plymouth/`, the Plymouth part's saved theme and `plymouthd.conf`, which `plymouth-uninstall.sh` needs. | Docs, table and report now say `sudo rm -r /var/lib/plasma-fusion/greeter-backup-*`. |
| 5 | low | `%install` copies a fixed list of directories. A part that stages a new directory would be left out of the RPM without any error. | `%install` compares the staged file list with the copied one and fails, naming the files, when anything is missing or when the stage has anything outside `.local/share` and `.config`. Tested with a simulated stage: it fails on the extras and passes without them. |
| 6 | low | `applyScheme()` tints the colours with an `AccentColor` it finds in kdeglobals. An accent left by an earlier "Apply Plasma Settings…" would recolour the Fusion greeter. | `[General] AccentColor` and `accentColorFromWallpaper` are removed before the scheme is applied. |
| 7 | low | The restore's "file changed since" path ran `kwriteconfig6 --delete` or a write even for keys that already had their old value. kwriteconfig6 rewrites the whole file and drops the comments of `/etc/plasmalogin.conf`. | Keys that already have their old value are skipped. |
| 8 | low | `effective()` listed the conf.d directories with `find -type f` and word splitting. plasma-login lists them with `QDir::Files`: hidden files are skipped and links to files are included. | A QDir-like listing, read line by line. |
| 9 | low | Two runs of greeter-apply.sh in the same second would share one backup directory (`install -d`). | One new directory per run (`mkdir`, fails if it exists). |
| 10 | low (report) | "No core files were stored" was wrong. The two `--help` aborts of plasma-login-greeter and plasma-login-wallpaper at 17:37:51 have core files (1.1 MB each). | Corrected in Verification. |
| 11 | observation | The dock keeps a stale hover name pill ("KMail", "Search") in later shots. This is the dock part's item, already listed below. | — |

Not changed, checked:
* Configuration precedence: `plasmaloginsettings.cpp` adds `/etc/plasmalogin.conf.d/*`, then
  `defaults.conf`, then `/usr/lib/plasmalogin/plasmalogin.conf.d/*`. KConfig 6.30 (`parseUserConfigFiles`)
  parses the extra sources in that order and the main file last. The builder's finding holds.
* `startplasma-login-wayland` (`startplasma.cpp`) rewrites `kdedefaults` from `LookAndFeelPackage`
  and re-applies the colour scheme when `ColorSchemeHash` differs. The greeter's kdeglobals carries
  the hash of the installed `PlasmaFusionDark.colors` (`bbd104eb…`), so a package update that
  changes the scheme is picked up at the next greeter start.
* `rpm -V plasma-login-manager` reports `/var/lib/plasmalogin` mode `.M`. This is not from this
  part: Fedora's tmpfiles.d sets 0750, while the RPM says 1770.

### Verification

* **RPM.** Built twice from the current tree (revision 380cc97 plus the working tree). Both times
  rpmlint reported 0 errors and 0 warnings; the unfiltered findings are the same five justified
  ones. The RPM payload against a fresh `tools/build.sh` stage: every staged file is packaged and
  has the same content. The 8 816 links match the stage's targets once made relative, and none is
  absolute.
* **ThinkPad.** Upgraded to `plasma-fusion-0.1.0-7.git380cc97.dirty202609292222`. `rpm -V` is
  clean. PlasmaFusion and PlasmaFusion-Dark have 4 184 links each, the cursor themes 224 each; none
  is dangling or absolute. 12 font files in `fc-list`. The 8 plasmoids include the three desktop
  cards.
* **Greeter.**
  * `--check`: all ok, display `eDP-1 x1.3333`. Before the change, `--dry-run` showed that only
    the scale line (and the JSON formatting) would change: the other files were already identical.
  * Real restore of the display run: afterwards, `diff -r` of the whole greeter `.config` against
    the backup was empty, and `/etc/plasmalogin.conf` was untouched (byte-identical).
  * Default restore `--dry-run` now chains `…223003Z`, `…222950Z` and `…214643Z` back to Breeze.
    Explicit `…213719Z` chains all four.
  * Previews (rsy-gr1, rsy-gr43): 1920x1200 at scale 1 and at 4/3.
* **Integrated test (current stage plus current RPM).** Three sessions:
  * `rsy2-user`: `--install` from the stage;
  * `rsy2-sysp`: empty HOME, RPM only, patched fusion-config.sh;
  * `rsy2-sys`: empty HOME, RPM only, fusion-config.sh as packaged.

  `rsy2-user` and `rsy2-sysp` have identical settings apart from the lock wallpaper path, and
  identical launcher pins, Kate and Marknote included. Their screenshots differ in 0.10–0.27 % of
  the pixels, in these shots: desktop, launcher, quick settings, dock hover, Konsole, switcher,
  launcher pins, dock with Kate, and the Light desktop, launcher and quick settings. The differing
  pixels are the clock, the CPU/memory card, the battery and the phase of the dock's hover
  animation (`review-systemwide-vs-peruser.png`). `rsy2-sys` still misses the Outline QmlPath, the
  Konsole profile, the Kate/KWrite theme and the GTK stylesheets, and points the lock wallpaper at
  `~/.local`, so the fusion-config.sh patch is still needed.
* **Kate and Marknote.** With Kate running, the dock's Code item shows the running mark
  (`review-systemwide-dock-kate.png`). The launcher pins `org.kde.kate.desktop` and
  `org.kde.marknote.desktop` (`review-systemwide-launcher-pins.png`).
* **Core dumps since 18:08.**
  * From unrelated concurrent sessions: kscreen-doctor, kstart and spectacle aborts from sub-second SSH probes
    (`--help`, or `-o` without a display), and kwin_wayland and spectacle from `perf-pilot-*`.
  * From this review's sessions and scripts: none. The greeter runs as the greeter user left no
    kdialog aborts.
* **ThinkPad `/tmp`.** During the review it ran out of inodes (1 048 576 used) because of leftover
  `/tmp/pfv-*` sessions from other parts; cleaned up afterwards (11 % at 18:40).
  The vsession tools now default to `/var/tmp`.
* **Not touched:** the real session, plasmalogin.service, the display manager's running state,
  PAM, irlume, fprintd.
