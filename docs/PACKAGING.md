<!-- SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com> -->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# Packaging Plasma Fusion

Single-stop reference for downstream distribution packagers and channel maintainers: binary package
split, bundled helpers, build and runtime dependencies, ABI and login-gate contracts, SPDX
licensing, and local build/verification commands.

All channels share one version (`VERSION`, currently `0.12.0`) and one signed release tag
(`vX.Y.Z`). Debian testing, Ubuntu PPA, and KDE neon builds (plus the GitHub release source asset)
build from `packaging/make-source.sh`'s reproducible tarball; Fedora Copr/RPM builds fetch the
GitHub tag archive (`plasma-fusion.spec`), Arch AUR clones `#tag=v${pkgver}?signed` (`PKGBUILD`),
and NixOS builds directly from the pinned flake or git source (`flake.nix`). Every channel runs
`tools/build.sh` and installs the shared tree through `packaging/install-tree.sh`, so installed
paths stay aligned across distributions.

For channel publishing steps, see [`RELEASING.md`](RELEASING.md). For full-profile policy and
pinned KWin mechanics, see [`full-profile.md`](full-profile.md) and
[`adr/0001-two-profile-distribution.md`](adr/0001-two-profile-distribution.md).

## Binary package matrix across all 6 channels

Plasma Fusion splits into **8 core packages** on every channel — 1 shared package (`plasma-fusion`)
plus 7 compiled C++ packages — plus an optional **9th package** (`plasma-fusion-notifications`) on
Fedora 44+ and an opt-in **full-profile metapackage + KWin fork** on Fedora 44 and Arch Linux.

| Package | Arch | Fedora Copr (`plasma-fusion.spec`) | Arch AUR (`PKGBUILD`) / Full Repo | Ubuntu 26.10 PPA | Debian testing `.deb` | KDE neon `.deb` | NixOS (`flake.nix`) |
|---|---|---|---|---|---|---|---|
| `plasma-fusion` | noarch / `all` / `any` *(arched SRPM on Fedora)* | Yes | Yes | Yes | Yes | Yes | Yes |
| `plasma-fusion-decoration` | `x86_64` *(+ `aarch64` Nix)* | Yes | Yes | Yes | Yes | Yes | Yes |
| `plasma-fusion-settings` | `x86_64` *(+ `aarch64` Nix)* | Yes | Yes | Yes | Yes | Yes | Yes |
| `plasma-fusion-navigation` | `x86_64` *(+ `aarch64` Nix)* | Yes | Yes | Yes | Yes | Yes | Yes |
| `plasma-fusion-quicklook` | `x86_64` *(+ `aarch64` Nix)* | Yes | Yes | Yes | Yes | Yes | Yes |
| `plasma-fusion-copytext` | `x86_64` *(+ `aarch64` Nix)* | Yes | Yes | Yes | Yes | Yes | Yes |
| `plasma-fusion-style` | `x86_64` *(+ `aarch64` Nix)* | Yes | Yes | Yes | Yes | Yes | Yes |
| `plasma-fusion-launcherentry` | `x86_64` *(+ `aarch64` Nix)* | Yes | Yes | Yes | Yes | Yes | Yes |
| `plasma-fusion-notifications` *(optional)* | `x86_64` | **Fedora 44+ only** (`%bcond notifications`) | No | No | No | No | No |
| `plasma-fusion-full` + KWin fork *(opt-in)* | `x86_64` / meta | **Live** (`archledger/plasma-fusion-full`, `--with full`, pins `kwin` `.pfN`) | **Live** (`[plasma-fusion-full]` repo, `kwin-fusion`, not AUR) | Scaffolding (`control-fusion`, not shipped) | Scaffolding (`control-fusion`, not shipped) | Scaffolding (`control-fusion`, not shipped) | Scaffolding (`kwin-fusion.nix`, `plasma-fusion-full.nix`, not shipped) |

- **Helper directory (`--libexecdir`):** `/usr/libexec/plasma-fusion` on Fedora, Debian, Ubuntu,
  and KDE neon; `/usr/lib/plasma-fusion` on Arch Linux; `$out/libexec/plasma-fusion` linked into
  `/run/current-system/sw/libexec/plasma-fusion` on NixOS.
- **No package install scriptlets, no setuid files, no system services:** packages write nothing
  into user home directories. Users run `plasma-fusion setup` in their Plasma session (and optional
  root helpers `greeter-apply.sh` / `plymouth-install.sh`). The AUR `plasma-fusion` package
  installs a read-only `libalpm` post-transaction hook (`packaging/arch/plasma-fusion-rebuild`)
  that only prints rebuild hints (omitted in Arch full-repo builds).
- **QML disk-cache timestamps:** Fedora (`plasma-fusion.spec`) and Debian (`debian/rules`) derive
  each installed `.qml`/`.js`/`.mjs`/`qmldir` timestamp from its SHA-256 digest (and stamp compiled
  QML resources in `-settings`, `-quicklook`, `-copytext` with source-derived `SOURCE_DATE_EPOCH`)
  so Qt's QML cache invalidates reliably across upgrades without breaking build reproducibility.

### The 16 bundled helpers in `plasma-fusion`

`packaging/install-tree.sh` installs all 16 helpers staged by `tools/build.sh` into
`<LIBEXECDIR>/plasma-fusion/`:

| Helper | Source | Role |
|---|---|---|
| `plasma-fusion-app-icons` | `packages/appicons/` | User service (`plasma-fusion-app-icons.service`) rendering familiar app-icon tiles |
| `plasma-fusion-app-pair` | `packages/apppairs/` | Launches saved split-screen app pairs |
| `plasma-fusion-camera-kill` | `packages/privacy-killswitch/` | Zero-root WirePlumber 0.5 / PipeWire software camera kill switch helper |
| `plasma-fusion-charge-limit` | `packages/power/charge-limit/` | Root battery charge-threshold helper invoked via `pkexec` + `org.plasmafusion.charge-limit` |
| `plasma-fusion-clipboard-plain` | `packages/clipboard-plain/` | Live Wayland clipboard plain-text reader (`ext_data_control_v1` / `zwlr_data_control_v1`) for Quick Settings `Ctrl+Meta+Alt+V` |
| `plasma-fusion-config-write` | `packages/config-write/` | Writes KDE config keys via `kwriteconfig6` and sends change notifications via `busctl` |
| `plasma-fusion-copytext` | `packages/copytext/` | Bash helper launching the `copytext-cpp` overlay (`--mode ocr\|pin\|color\|qr`) and running Tesseract OCR (`--image`, `--lang`) or Spectacle fallback |
| `plasma-fusion-dragshelf` | `packages/dragshelf/` | Local-first Wayland Drag Shelf helper for `org.plasmafusion.dragshelf` (local URI inspect, XDG Dolphin Service Menus, bounded ZIP creation, and user-initiated KDE Connect / LocalSend sends) |
| `plasma-fusion-gpu-launch` | `packages/gpu-launch/` | Resolves `.desktop` entries and launches `Exec=` directly on the discrete GPU (bypassing `DBusActivatable` env stripping) |
| `plasma-fusion-keyboard-keys` | `packages/keyboard/` | Adds Esc, Tab, and arrow keys to `plasma-keyboard` layouts |
| `plasma-fusion-libreoffice` | `packages/compat/` | HiDPI scaling launcher wrapper for LibreOffice (`soffice.desktop`) |
| `plasma-fusion-portal-login` | `packages/portal-login/` | Click-initiated captive-portal sign-in resolver for Quick Settings Wi-Fi |
| `plasma-fusion-powerfx` | `packages/powerfx/` | User service (`plasma-fusion-powerfx.service`) adjusting effects on battery tiers |
| `plasma-fusion-presentation` | `packages/presentation/` | Presentation Privacy Curtain orchestrator (DND, desktop icons, screencast exclusion, virtual desktop, spotlight) |
| `plasma-fusion-v4l2-readers` | `packages/livechips-v4l2/` | Pure-Python `/proc/<pid>/fd/*` `readlink`-only V4L2 camera reader detector for Live Chips 2.0 |
| `plasma-fusion-workspace-set` | `packages/workspacesets/` | Manages and launches Named Workspace Sets (1–12 apps across desktops/monitors) with KWin placement IPC |

## Unified build and runtime dependency matrix

Minimum platform requirement across all channels: **KDE Plasma >= 6.7**, **Qt 6**, **Wayland**, and
**`breeze-icon-theme` / `breeze-icons >= 6.30`** (for hand-back symlinks).

### Shared package (`plasma-fusion`) and build-time tools

| Role | Fedora 44 (`plasma-fusion.spec`) | Arch (`PKGBUILD`) | Debian / Ubuntu / neon (`debian/control`) | NixOS (`plasma-fusion.nix`) |
|---|---|---|---|---|
| **Build (shared + generators + i18n)** | `bash`, `coreutils`, `findutils`, `gettext`, `qt6-linguist`, `python3`, `python3-numpy`, `python3-pillow`, `python3-pyside6`, `breeze-icon-theme >= 6.30` | `git`, `python`, `python-pillow`, `python-numpy`, `pyside6`, `qt6-shadertools`, `qt6-tools`, `gettext`, `librsvg`, `libxml2`, `desktop-file-utils` | `debhelper-compat (= 13)`, `gettext`, `qt6-l10n-tools`, `python3`, `python3-pil`, `python3-numpy`, `python3-pyside6.*`, `qml6-module-qt{core,quick}`, `librsvg2-bin`, `libxml2-utils`, `desktop-file-utils`, `qt6-shader-baker`, `breeze-icon-theme` | `python3` (`pillow`, `numpy`, `pyside6`), `gettext`, `librsvg`, `qtshadertools`, `qttools`, `qtdeclarative`, `libxml2`, `desktop-file-utils`, `makeWrapper` |
| **Build (C++ toolchain + KDE/Qt dev)** | `cmake >= 3.22`, `extra-cmake-modules`, `gcc-c++`, `ninja-build`, `kf6-rpm-macros`, `qt6-rpm-macros`, `cmake(KWin) >= 6.7`, `cmake(KDecoration3) >= 6.7`, `cmake(PlasmaActivities)`, `cmake(Qt6*)`, `cmake(KF6*)`, `cmake(LayerShellQt)`, `cmake(ZXing)`, `pkgconfig(epoxy/libarchive/libdrm/vulkan/wayland-client)` *(+ `cmake(Plasma)`, `cmake(PlasmaQuick)`, `cmake(PlasmaWaylandProtocols)`, `cmake(LibNotificationManager)`, `kf6-kitemmodels-devel` for `-notifications`)* | `cmake`, `ninja`, `extra-cmake-modules`, `qt6-base`, `qt6-declarative`, `kwin`, `kdecoration`, `plasma-activities`, `kcoreaddons`, `kconfig`, `kconfigwidgets`, `kglobalaccel`, `ki18n`, `kwindowsystem`, `kpackage`, `kcolorscheme`, `kcmutils`, `kio`, `kdbusaddons`, `kservice`, `libarchive`, `vulkan-headers`, `libepoxy`, `libdrm`, `layer-shell-qt`, `zxing-cpp` | `cmake`, `ninja-build`, `g++`, `extra-cmake-modules`, `pkgconf`, `qt6-base-dev`, `qt6-base-private-dev`, `qt6-declarative-dev`, `qt6-declarative-private-dev`, `kwin-dev (>= 4:6.7)`, `libkdecorations3-dev (>= 4:6.7)`, `libplasmaactivities-dev \| plasma-activities-dev`, `libkf6*-dev`, `liblayershellqtinterface-dev`, `libarchive-dev`, `libepoxy-dev`, `libdrm-dev`, `libvulkan-dev`, `libzxing-dev` | `cmake`, `ninja`, `pkg-config`, `kdePackages.extra-cmake-modules`, `kdePackages.*`, `libarchive`, `libepoxy`, `libdrm`, `vulkan-headers`, `zxing-cpp` |
| **Runtime (Required)** | `plasma-workspace`, `plasma-desktop`, `libplasma`, `kwin`, `aurorae`, `plasma5support` (`>= 6.7`), `breeze-icon-theme >= 6.30`, `fonts-filesystem`, `kde-filesystem`, `qt6-qtdeclarative`, `python3`, `python3-pillow`, `polkit`, `/usr/bin/{kreadconfig6,kwriteconfig6,busctl,gdbus,setpriv}`, `(librsvg2-tools or python3-pyside6)` | `plasma-workspace`, `plasma-desktop`, `libplasma`, `kwin`, `aurorae`, `plasma5support`, `kscreenlocker`, `breeze-icons>=6.30`, `kconfig`, `kdbusaddons`, `systemd`, `polkit`, `util-linux`, `bash`, `python`, `python-pillow`, `fontconfig`, `glib2`, `qt6-declarative` | `plasma-workspace (>= 4:6.7)`, `plasma-desktop (>= 4:6.7)`, `kwin-wayland (>= 4:6.7)`, `${layershell:Depends}`, `breeze-icon-theme`, `libkf6config-bin`, `libglib2.0-bin`, `pkexec`, `python3`, `python3-pil`, `qml6-module-qtcore`, `systemd`, `librsvg2-bin \| python3-pyside6.qtsvg` | Wrapped store `python3` (`pillow`), `glib.bin`, `systemd`, `kconfig`, `coreutils`, `util-linux`, `gnused`, `librsvg`, `gnugrep` (module checks Plasma `>= 6.7`) |
| **Runtime (Recommended / Optional)** | Rec: `-decoration`, `-settings`, `-quicklook`, `-copytext`, `-style`, `-launcherentry`, `tesseract`, `qt6-qtmultimedia`, `/usr/bin/{ffmpeg,ffprobe}`; Sug: `-navigation`, `python3-pyside6`, `kate`, `marknote`, `konsole`, `plasma-login-manager`, `xournalpp` | Opt: all 7 compiled parts, `qt6-multimedia`, `ffmpeg`, `pyside6`, `librsvg`, `plasma-keyboard`, `xournalpp`, `kate`, `marknote`, `konsole`, `libnotify`, `tesseract`, `plasma-nm`, `plasma-pa`, `bluedevil`, `powerdevil`, `kdeconnect` | Rec: `-decoration`, `-settings`, `-quicklook`, `-copytext`, `-style`, `-launcherentry`, `libnotify-bin`, `powerdevil`, `plasma-nm`, `plasma-pa`, `bluedevil`, `tesseract-ocr`, `qml6-module-qtmultimedia`, `ffmpeg`; Sug: `-navigation`, `xournalpp`, `kate`, `konsole`, `python3-pyside6.qtsvg` | `programs.plasma-fusion.compiledParts` (default `true`), `.plymouth`, `.sddm` |

### Compiled subpackage runtime dependencies

Every compiled subpackage depends on `plasma-fusion`: exact version match on Fedora
(`= %{version}-%{release}`) and Arch (`=$pkgver`), and a minimum upstream version bound on Debian
(`>= ${source:Upstream-Version}`, which allows a newer shared package alongside older compiled
parts unless upgraded together).

| Subpackage | Core Runtime Dependencies |
|---|---|
| `plasma-fusion-decoration` | `KDecoration3 >= 6.7`, `KF6CoreAddons`, `KF6Config`, `KF6ColorScheme`, `Qt6Base` |
| `plasma-fusion-settings` | `systemsettings`, `plasma-workspace`, `Kirigami`, `KCMUtils`, `Qt6Declarative` (`QtQuick.Dialogs`, `QtQuick.Shapes`, `QtCore`), `hicolor-icon-theme` |
| `plasma-fusion-navigation` | `KWin >= 6.7` (exact-match ABI gate; Debian emits `${kwin:Depends}` bounded to the KWin series), `PlasmaActivities`, `KF6ConfigWidgets`, `KF6GlobalAccel`, `KF6I18n`, `KF6CoreAddons`, `KF6WindowSystem`, `Qt6Declarative` |
| `plasma-fusion-quicklook` | `Qt6Declarative` (`Controls`, `Layouts`, `Window`), `Qt6Base` (`Concurrent`, `Network`), `libarchive`, `Kirigami`, `qqc2-desktop-style`, `Qt6Multimedia`, `Qt6Pdf` (`qt6-webengine` on Arch/Nix), `KF6SyntaxHighlighting`, `KF6KIO`, `KF6DBusAddons`, `KF6Service`, `KF6WindowSystem` *(Rec: `kio-extras`, `kimageformats`, `qt6-imageformats`, `qt6-svg`, `dolphin`)* |
| `plasma-fusion-copytext` | `LayerShellQt`, `Qt6Declarative` (`QtQuick`, `QtQuick.Shapes`, `QtQuick.Window`), `KF6Config`, `KF6I18n`, `ZXing` (`zxing-cpp`; optional at build time with `zbarimg` runtime fallback), `tesseract` (`tesseract-ocr` on Debian) |
| `plasma-fusion-style` | `Breeze` Qt 6 style (`plasma-breeze-qt6` / `breeze` / `kde-style-breeze` / `kdePackages.breeze`), `KF6Config`, `KF6ColorScheme`, `KF6WindowSystem`, `Qt6Base` |
| `plasma-fusion-launcherentry` | `Qt6Base` (`Core`, `DBus`), `Qt6Declarative` (`Qml`) — zero KF6, Plasma, or KWin private library dependencies |
| `plasma-fusion-notifications` *(Fedora 44+)* | `plasma-workspace` (exact runtime gate), `/usr/bin/flock`, `/usr/bin/gdbus`, `/usr/bin/rpm` |

## ABI and login-gate compatibility contract

Every package installs `/usr/share/plasma-fusion/tested-plasma.txt` (currently `6.7` and `6.8`).
`packaging/tested-versions.txt` records the exact tested Fedora 44 baseline (`plasma-workspace`,
`plasma-desktop`, `kwin`, `kscreenlocker`, `libplasma`, `kdecoration` at `6.8.4`; `qt6-qtbase`,
`qt6-qtdeclarative` at `6.11.3`). Each compiled CMake project writes a `built-against/<part>` file
under `/usr/share/plasma-fusion/built-against/`.

| Component | Record File & Fields | Enforcement Rule | Fallback / Behaviour on Mismatch |
|---|---|---|---|
| **Plasma series gate** (`lockshell`, `desktop`, `decoration`, `navigation`) | `tested-plasma.txt` + live `rpm`/`pacman`/`dpkg`/`nix` query of 8 core packages | Major.minor must appear in `tested-plasma.txt`; unknown/timeout (`> 3 s`) counts as untested | Pre-login `plasma-fusion-gate.sh` disables version-bound parts (returns KDE lock screen, Folder View desktop, Aurorae decoration, disables navigation) and queues a notification (`parts/gate.md`). |
| **`plasma-fusion-style`** (`style-cpp`) | `built-against/style`<br>(`qt=`, `kf=`) | **Exact Qt match** (Debian/Ubuntu `+dfsg`/`+ds`/`+repack` suffixes stripped; `+really` rejected) **AND** `installed_kf >= built_kf` within the same KF major series | `plasma-fusion-gate.sh` switches the widget style back to `Breeze` before any Qt 6 app starts (`parts/style-cpp.md`). |
| **`plasma-fusion-navigation`** (`navigation-cpp`) | `built-against/navigation`<br>(`kwin=`, `qt=`) | **Exact upstream KWin version match** (including patch), read strictly from system data dirs (never `~/.local/share`), plus runtime KWin version & offscreen-opacity check in `fusionnavigation.cpp` | Login gate keeps the effect disabled; even if loaded, the plugin stays idle on version mismatch or stock KWin without offscreen opacity (`parts/navigation-cpp.md`). |
| **`plasma-fusion-notifications`** (`notifications-cpp`, Fedora 44+) | `built-against/notifications`<br>(`source-plasma-workspace=`, `plasma-workspace=`, `qt=`) | **Exact `plasma-workspace` match against BOTH `source-plasma-workspace` and `plasma-workspace`**, plus vendor unit SHA-256 check, `plasma-fusion-notifications-check` load probe, and `pidfd`/`SIGUSR2` watcher | `plasma-fusion-notifications-select` omits the private `QT_PLUGIN_PATH` so `plasmashell` runs KDE's stock notification applet; a QML crash records `qml-blocked` and restarts on stock (`parts/notifications-cpp.md`). |
| **`plasma-fusion-decoration`** (`decoration-cpp`) | `built-against/decoration`<br>(`kdecoration=`, `qt=`) | **Exact upstream KDecoration match AND exact upstream Qt match** (Debian/Ubuntu `+dfsg`/`+ds`/`+repack` suffixes stripped on Qt; `+really` and multi-version lists rejected; read strictly from system `XDG_DATA_DIRS`, never `~/.local/share`; never compared against `kwin`, #194) | `plasma-fusion-gate.sh` falls back to the Plasma Fusion Aurorae theme (or Breeze if Aurorae is missing) across logins and `deploy` (`plasma-fusion update`), queues channel-aware recovery advice, and restores `org.plasmafusion.decoration` once rebuilt (`parts/gate.md`, `parts/decoration-cpp.md`); `plasma-fusion status` also notes KDecoration or Qt mismatches. |
| **`-settings`, `-quicklook`, `-copytext`, `-launcherentry`** | `built-against/{settings,quicklook,copytext,launcherentry}` (`kf=`, `qt=`; `launcherentry` records `qt=` only) | Standard KF6 / Qt6 public binary compatibility (recorded for diagnostics; dock degrades silently if `-launcherentry` is absent) | Reported by `plasma-fusion status`; no hard pre-login block. |

## Canonical SPDX licensing table

The repository is **REUSE 3.3 compliant** (`REUSE.toml`, `LICENSES/`, and top-level verbatim
[`COPYING`](../COPYING) for `GPL-2.0-or-later`). Binary packages must declare and ship every
applicable license text:

| Package / Scope | Canonical SPDX Expression | License Texts Shipped / Notes |
|---|---|---|
| `plasma-fusion` (shared) | `GPL-2.0-or-later AND LGPL-2.0-or-later AND CC-BY-SA-4.0 AND CC0-1.0 AND OFL-1.1` | Project code (`GPL-2.0-or-later`), KDE-derived QML in `lockscreen`/`desktop` (`LGPL-2.0-or-later`), artwork & docs (`CC-BY-SA-4.0`), data/metadata (`CC0-1.0`), Manrope & Space Grotesk fonts (`OFL-1.1`) |
| `plasma-fusion-decoration` | `GPL-2.0-or-later` | `LICENSES/GPL-2.0-or-later.txt` |
| `plasma-fusion-settings` | `GPL-2.0-or-later AND CC-BY-SA-4.0` | Code (`GPL-2.0-or-later`) + KCM icon/art (`CC-BY-SA-4.0`) |
| `plasma-fusion-navigation` | `GPL-2.0-or-later AND LGPL-2.0-or-later` | Code (`GPL-2.0-or-later`) + KDE-derived QML (`LGPL-2.0-or-later`) |
| `plasma-fusion-quicklook` | `GPL-2.0-or-later` | `LICENSES/GPL-2.0-or-later.txt` |
| `plasma-fusion-copytext` | `GPL-2.0-or-later` | `LICENSES/GPL-2.0-or-later.txt` |
| `plasma-fusion-style` | `GPL-2.0-or-later` | `LICENSES/GPL-2.0-or-later.txt` |
| `plasma-fusion-launcherentry` | `GPL-2.0-or-later` | `LICENSES/GPL-2.0-or-later.txt` |
| `plasma-fusion-notifications` *(Fedora 44+)* | `GPL-3.0-only AND GPL-2.0-or-later AND LGPL-2.0-or-later AND LGPL-2.1-or-later AND CC-BY-SA-4.0` | Upstream `plasma-workspace` notification applet sources + Plasma Fusion gate/docs |
| `plasma-fusion-full` *(opt-in)* | `GPL-2.0-or-later` | Metapackage + `share/plasma-fusion/full-profile` |
| Repository-only files | `CC-BY-4.0` (`CODE_OF_CONDUCT.md`), `MIT` (`.clang-format`), `GPL-2.0-only OR GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL` (`packaging/patches/plasma-workspace/*.patch`) | Documented in `REUSE.toml` and `packaging/debian/copyright`; not installed into runtime packages |

## Build, lint, and verification one-liners

```bash
# 1. Create the deterministic source tarball (from HEAD or current worktree)
packaging/make-source.sh --ref HEAD --output build/source
packaging/make-source.sh --worktree --output build/source

# 2. Build Fedora RPMs (shared + all compiled parts; requires Fedora 44 builddeps)
packaging/build-rpm.sh --compiled

# 3. Build Debian / KDE neon / Ubuntu packages from a source tarball (inside target container)
packaging/build-deb.sh --tarball build/source/plasma-fusion-0.12.0.tar.gz --target debian:testing --output build/deb
packaging/build-deb.sh --tarball build/source/plasma-fusion-0.12.0.tar.gz --target neon --output build/neon
packaging/build-deb.sh --tarball build/source/plasma-fusion-0.12.0.tar.gz --target ubuntu:stonking --source --output build/ppa

# 4. Build Arch Linux split packages from the AUR PKGBUILD (on Arch / archlinux:base)
(cd packaging/arch && makepkg -s)

# 5. Evaluate and build all 8 NixOS packages (on a Nix system)
nix flake check

# 6. Metadata, directory-ownership, full-profile spec, and REUSE checks
packaging/check-version.sh
packaging/check-owned-dirs.py
packaging/check-full-profile.sh          # requires rpmspec (run inside Fedora container)
uvx reuse==6.2.0 lint                    # or: podman run --rm -v "$PWD":/data:ro docker.io/fsfe/reuse:latest lint

# 7. Container channel test suites (each script's header shows its exact podman invocation)
ls tools/tests/packages/
# Key harnesses: fedora.sh, arch.sh, deb.sh, arch-full-stamp.sh, arch-full-restore.sh
```
