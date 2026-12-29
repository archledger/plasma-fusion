<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/banner.svg">
  <img src="docs/assets/banner.svg" alt="Plasma Fusion: a KDE Plasma 6 desktop" width="382" height="72">
</picture>

### A KDE Plasma 6 desktop for Wayland

Reopen a workspace from the launcher, collect files on the top bar, and check what
you’re sharing before a call. Plasma Fusion keeps a backup of your previous desktop.

[![Version](https://img.shields.io/github/v/release/archledger/plasma-fusion?label=version&color=2b7de9)](https://github.com/archledger/plasma-fusion/releases)
![Platform](https://img.shields.io/badge/platform-Plasma%206.7%E2%80%936.8%20Wayland-1f2328)
![Packaged](https://img.shields.io/badge/packaged-Fedora%20%C2%B7%20Arch%20%C2%B7%20Ubuntu%20%C2%B7%20Debian%20%C2%B7%20neon%20%C2%B7%20NixOS-2ea44f)
[![License: GPL-2.0-or-later](https://img.shields.io/badge/license-GPL--2.0--or--later-blue.svg)](COPYING)

**[Install](#install)** · **[5-Minute Visual Tour](docs/user/FIRST-5-MINUTES.md)** · **[Shortcuts](docs/user/SHORTCUTS.md)** · **[Full Profile](docs/user/FULL-PROFILE.md)** · **[All Docs & Security](docs/README.md)**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/hero-dark.webp">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/hero-light.webp">
  <img src="docs/assets/screenshots/hero-dark.webp" width="880" height="550" alt="Dolphin and KWrite beside the calendar and system meters, with the workspace switcher above and floating dock below">
</picture>

*Plasma Fusion 0.12.0 on Fedora 44, Plasma 6.8.4 Wayland, Full profile.
[Dark](docs/assets/screenshots/hero-dark.webp) · [Light](docs/assets/screenshots/hero-light.webp)*

<details>
<summary><strong>Compare the Breeze and Plasma Fusion desktops</strong></summary>

<a href="docs/assets/screenshots/before-after.webp"><img src="docs/assets/screenshots/before-after.webp" width="880" height="275" alt="Breeze on the left and Plasma Fusion on the right, both showing the same workshop files and notes"></a>

</details>

</div>

> [!TIP]
> Start with **Stock** to keep your distribution’s KWin. After `plasma-fusion setup`,
> log out and back in, then run `plasma-fusion status` to check what loaded.
> [Login Safe Mode](docs/user/TROUBLESHOOTING.md#login-safe-mode) can disable incompatible
> components after an update. `plasma-fusion restore` restores your account settings.
> [Returning from the Full profile](docs/user/UNINSTALL-AND-RECOVERY.md) is a separate step.

## See it in action

<div align="center">

<table>
<tr>
<td align="center" width="50%"><a href="docs/assets/screenshots/launcher.webp"><img src="docs/assets/screenshots/launcher.webp" width="416" height="260" alt="Launcher search showing the saved Workshop workspace above matching files and windows"></a><br><b>Workspace Sets</b><br><a href="docs/assets/screenshots/workspace-sets-anim.webp">Watch three windows return to their saved positions</a></td>
<td align="center" width="50%"><a href="docs/assets/screenshots/drag-shelf.webp"><img src="docs/assets/screenshots/drag-shelf.webp" width="416" height="260" alt="Dolphin selection collected in the Drag Shelf with Copy Paths and Create ZIP actions"></a><br><b>Drag Shelf</b><br><a href="docs/assets/screenshots/drag-shelf-anim.webp">Watch a selection become a ZIP</a></td>
</tr>
<tr>
<td align="center"><a href="docs/assets/screenshots/scratchpad.webp"><img src="docs/assets/screenshots/scratchpad.webp" width="416" height="260" alt="Konsole drops down over the editor and files without changing their positions"></a><br><b>Scratchpad</b><br><a href="docs/assets/screenshots/scratchpad-anim.webp">Show and hide a terminal</a></td>
<td align="center"><a href="docs/assets/screenshots/tiling-columns.webp"><img src="docs/assets/screenshots/tiling-columns.webp" width="416" height="260" alt="Konsole, Dolphin and KWrite in three full-height columns"></a><br><b>Columns (Full)</b><br><a href="docs/assets/screenshots/tiling-zoom-anim.webp">Swap tiles, zoom in and restore the layout</a></td>
</tr>
<tr>
<td align="center"><a href="docs/assets/screenshots/quicksettings.webp"><img src="docs/assets/screenshots/quicksettings.webp" width="416" height="260" alt="Quick Settings with the optional Presentation and Pre-call check tiles visible"></a><br><b>Quick Settings (<code>Meta+A</code>)</b><br><a href="docs/user/FAQ.md#what-do-the-privacy-tiles-cover">Check privacy controls before sharing</a></td>
<td align="center"><a href="docs/assets/screenshots/quicklook.webp"><img src="docs/assets/screenshots/quicklook.webp" width="416" height="260" alt="Quick Look displaying formatted workshop notes over Dolphin"></a><br><b>Quick Look (<code>Space</code> in Dolphin)</b><br><a href="docs/assets/screenshots/quicklook-anim.webp">Preview Markdown, a CSV and an archive</a></td>
</tr>
</table>

<details>
<summary><strong>Capture, clipboard, tablet and lock screen</strong></summary>

<table>
<tr>
<td align="center"><a href="docs/assets/screenshots/copytext-overlay.webp"><img src="docs/assets/screenshots/copytext-overlay.webp" width="416" height="260" alt="Copy Text color picker magnifying a spreadsheet icon"></a><br><a href="docs/assets/screenshots/copytext-overlay-anim.webp">Copy Text modes</a> (<code>Meta+Shift+T</code>)</td>
<td align="center"><a href="docs/assets/screenshots/clipboard-snippets.webp"><img src="docs/assets/screenshots/clipboard-snippets.webp" width="416" height="260" alt="Clipboard snippets with numbered quick picks"></a><br>Clipboard &amp; Snippets (<code>Meta+V</code>)</td>
</tr>
<tr>
<td align="center"><a href="docs/assets/screenshots/tablet-split.webp"><img src="docs/assets/screenshots/tablet-split.webp" width="416" height="260" alt="Dolphin and KWrite separated by a draggable tablet divider"></a><br>Tablet split screen</td>
<td align="center"><a href="docs/assets/screenshots/lock-dark.webp"><img src="docs/assets/screenshots/lock-dark.webp" width="416" height="260" alt="Dark lock screen with a clock and media controls"></a><br>Lock screen (earlier capture)</td>
</tr>
</table>

<sub>See the <a href="design/README.md">36 reference designs</a> and their <a href="design/boards/">source files</a>.</sub>

</details>

</div>

## Choose a profile

Both profiles include the floating dock, [Live Chips](docs/parts/shell-livechips.md),
light and dark themes, [tablet and pen controls](docs/user/CONVERTIBLE-AND-PEN.md),
and the tools in the [desktop tour](docs/user/FIRST-5-MINUTES.md). Apps that support
LauncherEntry can show unread counts and download progress on the dock.

Choose [Full](docs/user/FULL-PROFILE.md) on Fedora 44, Fedora 45 or Arch Linux
(`x86_64`) for automatic tiling. It replaces KWin with a pinned fork. Security updates
for the fork can arrive days after distribution updates.

**Fedora 45** requires a [published installer](https://github.com/archledger/plasma-fusion/releases)
from v0.14.1 or later for Full. The v0.14.0 installer offers only Stock there.

| Capability | Stock *(default)* | Full *(opt-in)* |
|:--|:--|:--|
| Snap Layouts, Workspace Sets, scratchpad and Drag Shelf | Yes | Yes |
| Compositor & security updates | Stock distro KWin | Pinned [`archledger/kwin`](https://github.com/archledger/kwin) fork |
| Dynamic tiling (`Master/Stack`, `Dwindle`, `Columns`) | No | Yes (per-workspace) |
| Tile Zoom and drag-to-swap | No | Yes |
| Presentation mode: exclude an explicitly shared single window from PipeWire capture | No | Yes |
| Native tablet edge swipes, split-pair cards & pen scroll | Stock KWin edges | Yes (`plasma-fusion-navigation`) |
| Return to Stock | Already Stock | `install.sh --full-restore` |

## Install

Use **KDE Plasma 6.7 or 6.8 on Wayland** on `x86_64` Linux (`aarch64` is also
available on NixOS). Check your version with `kinfo`. The table lists channels
with the complete package set. See [system requirements](docs/user/SETUP.md#requirements)
for Fedora Atomic, shared-package-only Debian and Ubuntu builds, and systems
the installer refuses.

| Distro | Channel | Stock | Full *(opt-in)* |
|:--|:--|:--|:--|
| **Fedora 44** | Copr `archledger/plasma-fusion` | 8 core RPMs | `archledger/plasma-fusion-full` |
| **Fedora 45** | Copr `archledger/plasma-fusion` | 8 core RPMs | `archledger/plasma-fusion-full` (v0.14.1+) |
| **Arch & derivatives** | AUR `plasma-fusion` | 8 core packages | `[plasma-fusion-full]` (tested on Arch itself) |
| **Ubuntu / Kubuntu 26.10** | PPA `ppa:archledger/plasma-fusion` | 8 core `.deb`s | Stock only |
| **Debian testing & KDE neon** | Signed release `.deb`s | 8 core `.deb`s | Stock only |
| **NixOS (unstable)** | Flake / NixOS module | 8 core derivations | Stock only |

**Upgrading?** Follow the [verified installer steps](docs/user/SETUP.md#verified-installer)
to run `sh "$WORK/install.sh" update` and log out and back in. This also
installs new packages such as `plasma-fusion-launcherentry`. If you upgrade
through your package manager, check that all eight core packages are present,
then run `plasma-fusion update` to refresh your account settings. On NixOS,
update your [flake input and rebuild](docs/parts/nixos.md).

For a fresh install, use your native channel, run `plasma-fusion setup` in your
Plasma session, and **log out and back in once**:

**Fedora 44 & 45 (Copr):**

The `plasma-fusion-notifications` applet is optional.
```sh
sudo dnf copr enable archledger/plasma-fusion
sudo dnf install plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext \
  plasma-fusion-style plasma-fusion-launcherentry
plasma-fusion setup
```

**Arch Linux (Stock, AUR):** Complete a [full system upgrade](docs/user/SETUP.md#arch-linux-aur)
before building. For an existing Full installation, use the [Full update procedure](docs/user/FULL-PROFILE.md#updating-full).
```sh
yay -S --needed plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext \
  plasma-fusion-style plasma-fusion-launcherentry
plasma-fusion setup
```

**Ubuntu / Kubuntu 26.10 (PPA):**
```sh
sudo add-apt-repository ppa:archledger/plasma-fusion
sudo apt-get update
sudo apt-get install plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext \
  plasma-fusion-style plasma-fusion-launcherentry
plasma-fusion setup
```

**Debian testing / unstable:** [Download and verify](docs/security/VERIFY.md) the
`~testing1` set in `$WORK` first. GitHub renames `~testing1` to `.testing1`.
```sh
sudo apt-get install "$WORK"/plasma-fusion*testing1*.deb
plasma-fusion setup
```

**KDE neon:** Update in Discover first, then [download and verify](docs/security/VERIFY.md)
only the `~neon1` set in `$WORK`. GitHub renames `~neon1` to `.neon1`.
```sh
sudo apt-get install "$WORK"/plasma-fusion*neon1*.deb
plasma-fusion setup
```

**NixOS (unstable):** enable `programs.plasma-fusion.enable = true;` from
the [flake](docs/parts/nixos.md).

<details>
<summary><strong>Verified one-step installer &amp; opt-in <code>--full</code> (inspect first)</strong></summary>

Choose a [published tag](https://github.com/archledger/plasma-fusion/releases) for `v` below.
Download the pinned script and signed checksums, verify in an isolated GPG keyring against [`.github/release-signing-key.asc`](.github/release-signing-key.asc), inspect, and preview before running:

```bash
(
  set -euo pipefail
  v=v0.14.1  # Choose a published tag. Fedora 45 Full requires v0.14.1 or later.
  fp=F35053398E3C80FE20891B82C10B8492BD7F30C6
  base="https://github.com/archledger/plasma-fusion/releases/download/$v"
  raw="https://raw.githubusercontent.com/archledger/plasma-fusion/$v"
  work=$(mktemp -d)
  gpg_tmp="$work/gnupg"
  mkdir -p -m 700 "$gpg_tmp"
  trap 'rm -rf "$work"' EXIT

  for f in install.sh SHA256SUMS SHA256SUMS.asc; do
    curl -fsSL "$base/$f" -o "$work/$f"
  done
  curl -fsSL "$raw/.github/release-signing-key.asc" -o "$work/key.asc"
  GNUPGHOME="$gpg_tmp" gpg --batch --import "$work/key.asc"
  GNUPGHOME="$gpg_tmp" gpg --batch --status-fd 1 \
    --verify "$work/SHA256SUMS.asc" "$work/SHA256SUMS" \
    | grep -Eq "^\[GNUPG:\] VALIDSIG $fp "
  (
    cd "$work"
    line=$(awk '$2=="install.sh"||$2=="*install.sh"' SHA256SUMS)
    [ "$(printf '%s\n' "$line" | grep -c .)" = 1 ]
    printf '%s\n' "$line" | sha256sum -c -
  )
  less "$work/install.sh"       # press q when done inspecting
  sh "$work/install.sh" --dry-run
  # sh "$work/install.sh"       # uncomment once satisfied
)
```

The preview removes its temporary directory when it exits. To install, uncomment
the last command before running the block. For Full, add `--full` to both the
preview and install commands. For [rollback](docs/user/UNINSTALL-AND-RECOVERY.md)
on Arch, log out of Plasma first and use a TTY or SSH.

</details>

## Day-to-day CLI

```sh
plasma-fusion setup                          # apply to an account (backs up)
plasma-fusion update                         # refresh config after upgrade
plasma-fusion status                         # versions, profile & Safe Mode
plasma-fusion workspace-sets list             # show saved layouts and IDs
plasma-fusion gate check                     # preview next login ABI check
plasma-fusion export profile.json            # export v2 portable profile
plasma-fusion import --dry-run profile.json  # preview profile import
plasma-fusion tiling-shortcuts apply vim     # guided tiling keys (or arrows)
plasma-fusion restore                        # restore pre-install desktop
```

Optional login greeter and Plymouth boot splash steps live in [`docs/user/SETUP.md`](docs/user/SETUP.md); 4-tier rollback (including Arch full-profile TTY recovery) is in [`docs/user/UNINSTALL-AND-RECOVERY.md`](docs/user/UNINSTALL-AND-RECOVERY.md).

## Security, trust & documentation

[![build](https://github.com/archledger/plasma-fusion/actions/workflows/build.yml/badge.svg)](https://github.com/archledger/plasma-fusion/actions/workflows/build.yml)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/archledger/plasma-fusion/badge)](https://scorecard.dev/viewer/?uri=github.com/archledger/plasma-fusion)
[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/15168/badge)](https://www.bestpractices.dev/projects/15168)

- [Verify the signed tag and checksums](docs/security/VERIFY.md) before installing.
- [Check which features use the network](docs/user/FAQ.md#what-network-calls-does-plasma-fusion-make).
  Plasma Fusion sends no telemetry.
- Battery charge limits use a privileged helper. On shared machines you can
  [require an administrator prompt](docs/security/AUDIT-GUIDE.md#requiring-authentication-for-charge-limit).
- Arch Full puts `[plasma-fusion-full]` above `[core]` and `[extra]` in `/etc/pacman.conf`.
  Review the [repository and KWin update policy](docs/user/FULL-PROFILE.md#before-switching).

<details>
<summary><strong>Build from source (Fedora 44 development)</strong></summary>

Builds and stages the shared shell, themes, scripts, and helpers into your account after taking a backup (compiled C++ packages build from [`packaging/`](packaging/); see [`docs/PACKAGING.md`](docs/PACKAGING.md)):

```sh
sudo dnf install git gettext qt6-linguist \
  python3-numpy python3-pillow python3-pyside6
git clone https://github.com/archledger/plasma-fusion
cd plasma-fusion
tools/build.sh
tools/device/fusion-config.sh --install stage/home
```

Log out and back in once. Undo anytime with `tools/device/fusion-restore.sh`.

</details>

| Audience | Guides (complete index in [`docs/README.md`](docs/README.md)) |
|:--|:--|
| **Users** | [`SETUP.md`](docs/user/SETUP.md) · [`FIRST-5-MINUTES.md`](docs/user/FIRST-5-MINUTES.md) · [`SHORTCUTS.md`](docs/user/SHORTCUTS.md) · [`CONVERTIBLE-AND-PEN.md`](docs/user/CONVERTIBLE-AND-PEN.md) · [`FULL-PROFILE.md`](docs/user/FULL-PROFILE.md) · [`TROUBLESHOOTING.md`](docs/user/TROUBLESHOOTING.md) · [`UNINSTALL-AND-RECOVERY.md`](docs/user/UNINSTALL-AND-RECOVERY.md) · [`FAQ.md`](docs/user/FAQ.md) |
| **Security & packaging** | [`VERIFY.md`](docs/security/VERIFY.md) · [`AUDIT-GUIDE.md`](docs/security/AUDIT-GUIDE.md) · [`SECURITY-ASSURANCE.md`](docs/SECURITY-ASSURANCE.md) · [`SECURITY.md`](SECURITY.md) · [`PACKAGING.md`](docs/PACKAGING.md) · [`RELEASING.md`](docs/RELEASING.md) |
| **Contributors & community** | [`ARCHITECTURE.md`](docs/ARCHITECTURE.md) · [`PLAN.md`](docs/PLAN.md) · [`docs/parts/`](docs/parts/) · [`ADRs`](docs/adr/README.md) · [`CONTRIBUTING.md`](CONTRIBUTING.md) · [`po/README.md`](po/README.md) · [`GOVERNANCE.md`](GOVERNANCE.md) · [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md) · [`SUPPORT.md`](.github/SUPPORT.md) · [`CHANGELOG.md`](CHANGELOG.md) · [`ROADMAP.md`](docs/ROADMAP.md) · [Discussions](https://github.com/archledger/plasma-fusion/discussions) |

## Licence

[REUSE 3.3](https://reuse.software) compliant (`reuse lint`; full texts in [`LICENSES/`](LICENSES/) and [`REUSE.toml`](REUSE.toml)):

| Part | Licence |
|:--|:--|
| Project code (widgets, KWin scripts/effects, KCM, decoration, compiled helpers, tools) | [`GPL-2.0-or-later`](COPYING) |
| Files adapted from KDE sources (desktop, lock screen, task switcher, notification applet) | Original upstream licence (`GPL-2.0-or-later`, `LGPL-2.0-or-later`, `LGPL-2.1-or-later`, or KDE-accepted GPL) |
| Artwork, screenshots, and documentation | `CC-BY-SA-4.0` |
| Metadata, schemas, and plain data | `CC0-1.0` |
| Bundled fonts (Manrope, Space Grotesk) | `OFL-1.1` |
