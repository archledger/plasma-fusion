<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/banner.svg">
  <img src="docs/assets/banner.svg" alt="Plasma Fusion: a KDE Plasma 6 desktop" width="382">
</picture>

### A focused KDE Plasma 6 desktop — dark, light, and tablet posture

Ideas from macOS, GNOME, and Windows 11 built on Plasma's Global Theme and
Wayland stack, with automatic pre-install backups, one-command rollback, and a
pre-login Safe Mode check across Plasma and Qt upgrades.

[![build](https://github.com/archledger/plasma-fusion/actions/workflows/build.yml/badge.svg)](https://github.com/archledger/plasma-fusion/actions/workflows/build.yml)
[![Version](https://img.shields.io/github/v/release/archledger/plasma-fusion?label=version&color=2b7de9)](https://github.com/archledger/plasma-fusion/releases)
[![License: GPL-2.0-or-later](https://img.shields.io/badge/license-GPL--2.0--or--later-blue.svg)](COPYING)
![Platform](https://img.shields.io/badge/platform-Plasma%206.7%E2%80%936.8%20Wayland-1f2328)
![Packaged](https://img.shields.io/badge/packaged-Fedora%20%C2%B7%20Arch%20%C2%B7%20Ubuntu%20%C2%B7%20Debian%20%C2%B7%20neon%20%C2%B7%20NixOS-2ea44f)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/archledger/plasma-fusion/badge)](https://scorecard.dev/viewer/?uri=github.com/archledger/plasma-fusion)
[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/15168/badge)](https://www.bestpractices.dev/projects/15168)

**[Setup](docs/user/SETUP.md)** · **[First 5 Minutes](docs/user/FIRST-5-MINUTES.md)** · **[Shortcuts](docs/user/SHORTCUTS.md)** · **[Full Profile](docs/full-profile.md)** · **[Verify](docs/security/VERIFY.md)** · **[Audit](docs/security/AUDIT-GUIDE.md)** · **[Packaging](docs/PACKAGING.md)** · **[FAQ](docs/user/FAQ.md)** · **[Discussions](https://github.com/archledger/plasma-fusion/discussions)** · **[All docs](docs/README.md)**

<br>

<table>
<tr>
<td align="center" width="50%">
<a href="docs/assets/screenshots/desktop-dark.webp"><img src="docs/assets/screenshots/desktop-dark.webp" width="410" alt="Plasma Fusion dark desktop on Fedora 44 Plasma 6.8 Wayland"></a><br>
<sub><b>Dark desktop</b> — Top Bar, Live Chips, Dock &amp; Desktop Cards</sub>
</td>
<td align="center" width="50%">
<a href="docs/assets/screenshots/desktop-light.webp"><img src="docs/assets/screenshots/desktop-light.webp" width="410" alt="Plasma Fusion light desktop on Fedora 44 Plasma 6.8 Wayland"></a><br>
<sub><b>Light desktop</b> — adaptive light scheme &amp; wallpaper</sub>
</td>
</tr>
<tr>
<td align="center" width="50%">
<a href="docs/assets/screenshots/launcher-dark.webp"><img src="docs/assets/screenshots/launcher-dark.webp" width="410" alt="Plasma Fusion centred Launcher with search and pinned apps"></a><br>
<sub><b>Launcher</b> — centred search, pinned apps &amp; Places</sub>
</td>
<td align="center" width="50%">
<a href="docs/assets/screenshots/quicksettings-dark.webp"><img src="docs/assets/screenshots/quicksettings-dark.webp" width="410" alt="Plasma Fusion Quick Settings and Notification Centre"></a><br>
<sub><b>Quick Settings &amp; Notification Centre</b> — editable tiles &amp; adjustable width</sub>
</td>
</tr>
<tr>
<td align="center" width="50%">
<a href="docs/assets/screenshots/settings-dark.webp"><img src="docs/assets/screenshots/settings-dark.webp" width="410" alt="Plasma Fusion settings module inside KDE System Settings"></a><br>
<sub><b>Plasma Fusion Settings</b> — appearance, shell, power &amp; restore</sub>
</td>
<td align="center" width="50%">
<a href="docs/assets/screenshots/lock-dark.webp"><img src="docs/assets/screenshots/lock-dark.webp" width="410" alt="Plasma Fusion lock screen on Fedora 44 Plasma 6.8"></a><br>
<sub><b>Lock screen</b> — clean clock, media controls &amp; unlock pill</sub>
</td>
</tr>
</table>

<sub>Unedited screenshots captured on a live Fedora 44 KDE Plasma 6.8 Wayland
session. Every colour, metric, and surface follows the 36 reference design
boards pictured in <a href="design/README.md"><code>design/README.md</code></a>
(canvas sources in <a href="design/boards/"><code>design/boards/</code></a>).</sub>

</div>

---

> [!IMPORTANT]
> - **Safe to try and undo:** Installing the packages never touches any user's
>   home directory. Running `plasma-fusion setup` takes a backup first, and
>   `plasma-fusion restore` puts your previous desktop back. Before login after
>   a Plasma or Qt update, [Login Safe Mode](docs/parts/gate.md) catches ABI
>   drift so you are never locked out of your session.
> - **Log out once after installing or updating:** KWin loads window scripts
>   (Snap Layouts, placement, dynamic workspaces, tablet posture) at login, so
>   changes take effect after signing out and back in
>   ([`docs/parts/kwin.md`](docs/parts/kwin.md)).
> - **Opt-in Full profile (Fedora 44 & Arch):** Replaces your distro's stock
>   KWin with a pinned KWin fork ([`archledger/kwin`](https://github.com/archledger/kwin))
>   whose KWin security updates can lag upstream distro packages by days. On
>   Arch, switching back or uninstalling the full profile requires a TTY
>   (`Ctrl+Alt+F3`); see [Uninstall & recovery](docs/user/UNINSTALL-AND-RECOVERY.md).

<br>

## What it includes

| Area | Highlights |
|:--|:--|
| **Shell & widgets** | Top Bar with Clock Pill & app menu, [Live Chips & Dynamic Island](docs/parts/shell-livechips.md) (mic, camera, screen share, SSH, recording, Keep Awake), floating Dock, centred Launcher, Quick Settings & Notification Centre, Desktop Cards, and optional system meters |
| **Theme & window chrome** | Dark & light Global Themes, Plasma style, colour schemes, compiled KDecoration3 window chrome (`plasma-fusion-decoration`), Qt widget style (`plasma-fusion-style`), Manrope & Space Grotesk fonts, optional login greeter and Plymouth boot splash |
| **App icons** | 407 KDE, GNOME, and common Linux apps across 397 custom-drawn Plasma Fusion tiles; every other installed app gets its own icon framed on a matching tile automatically (`plasma-fusion-app-icons`) |
| **Everyday tools** | Spacebar file preview (`plasma-fusion-quicklook`), instant screen-region OCR (`plasma-fusion-copytext`), HSTS-safe captive-portal helper (`plasma-fusion-portal-login`), power tiers & battery charge limits, and a dedicated System Settings page (`plasma-fusion-settings`) |
| **Convertible & tablet** | Full-screen tablet posture, paged tablet Home screen, split screen & App Pairs, on-screen keyboard keys, and stylus/pen setup ([`CONVERTIBLE-AND-PEN.md`](docs/user/CONVERTIBLE-AND-PEN.md)) |
| **Full profile *(opt-in)*** | Pinned KWin fork on Fedora 44 and Arch adding per-workspace dynamic tiling (`Master/Stack`, `Dwindle`) and native bottom-edge tablet swipe gestures (`plasma-fusion-navigation`; inactive on stock KWin) |

## Before you install

**Requirements:** `x86_64` Linux (`aarch64` builds are available on NixOS) running
**KDE Plasma 6.7 or 6.8** on **Wayland**. Check your current version first with
`kinfo` or `plasmashell --version`.

- **Refused without changing anything:** Plasma < 6.7, Fedora <= 43,
  Ubuntu <= 26.04, Debian 13, RHEL/Rocky/Alma/CentOS, and SteamOS.
- **X11 sessions** are not the primary target; tablet gestures, Copy Text
  overlay capture, and full-profile dynamic tiling require Plasma Wayland.
- **Tested on real hardware & VMs:** developed on Fedora 44 KDE on a ThinkPad
  X13 Yoga Gen 4 convertible and an ASUS Zenbook laptop, tested against Plasma
  6.8.4 (KDE Frameworks 6.33, Qt 6.11.3), and VM-verified across all six
  packaged channels before each release.

| System | Channel | Stock profile | Full profile *(opt-in)* | Optional extras |
|:--|:--|:--|:--|:--|
| **Fedora 44** | Copr `archledger/plasma-fusion` | 7 core RPMs | `archledger/plasma-fusion-full` | `plasma-fusion-notifications` *(Fedora 44+ only)* |
| **Fedora 45** | Copr `archledger/plasma-fusion` | 7 core RPMs | Stock only | `plasma-fusion-notifications` *(Fedora 44+ only)* |
| **Arch & derivatives** | AUR `plasma-fusion` | 7 core packages | `[plasma-fusion-full]` repo | — |
| **Ubuntu / Kubuntu 26.10** | PPA `ppa:archledger/plasma-fusion` | 7 core `.deb`s | Stock only | — |
| **Debian testing & KDE neon** | Signed release `.deb`s | 7 core `.deb`s | Stock only | — |
| **NixOS (unstable)** | Flake / NixOS module | 7 core derivations | Stock only | [`docs/parts/nixos.md`](docs/parts/nixos.md) |

## Install

Install from your distribution's native channel, then apply Plasma Fusion to
your account inside your Plasma session and **log out and back in once**:

**Fedora 44 & 45 (Copr):**

```sh
sudo dnf copr enable archledger/plasma-fusion
sudo dnf install plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style
plasma-fusion setup
```

**Arch Linux (AUR; use `yay`, `paru`, or `makepkg`):**

```sh
yay -S --needed plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style
plasma-fusion setup
```

**Ubuntu / Kubuntu 26.10 (PPA):**

```sh
sudo add-apt-repository ppa:archledger/plasma-fusion
sudo apt-get update
sudo apt-get install plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style
plasma-fusion setup
```

**Debian testing / unstable** *(verify `SHA256SUMS.asc` and download into
`$WORK` first — GitHub rewrites `~testing1` to `.testing1`; see
[`VERIFY.md`](docs/security/VERIFY.md)):*

```sh
sudo apt-get install "$WORK"/plasma-fusion*testing1*.deb
plasma-fusion setup
```

**KDE neon** *(verify `SHA256SUMS.asc` and download into `$WORK` first — GitHub
rewrites `~neon1` to `.neon1`; see [`VERIFY.md`](docs/security/VERIFY.md)):*

```sh
sudo apt-get install "$WORK"/plasma-fusion*neon1*.deb
plasma-fusion setup
```

- **NixOS (unstable):** enable `programs.plasma-fusion.enable = true;` from the
  flake; see [`docs/parts/nixos.md`](docs/parts/nixos.md).
- **Direct downloads & verification:** release tarballs, `.deb` packages,
  `install.sh`, `SHA256SUMS`, and `SHA256SUMS.asc` live on the
  [Releases](https://github.com/archledger/plasma-fusion/releases) page. Follow
  [`docs/security/VERIFY.md`](docs/security/VERIFY.md) to verify signatures
  against the pinned key in
  [`.github/release-signing-key.asc`](.github/release-signing-key.asc).

<details>
<summary>Or use the verified one-step installer script (inspect first)</summary>

<br>

Download the version-pinned script and signed checksums, verify them in an
isolated GPG keyring, inspect the script, and preview the plan before running:

```bash
(
  set -euo pipefail
  v=v0.11.0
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

On Fedora 44 and Arch, pass `--full` to the final `sh "$work/install.sh"` call
inside the verified subshell above to opt into the Full profile (or verify
`install.sh` again and run `sh "$work/install.sh" --full-restore` to return to
stock KWin). Full installer flags (`update`, `uninstall`, `status`,
`--package-only`, `--yes`) are in
[`docs/parts/installer.md`](docs/parts/installer.md).

</details>

### Day-to-day commands

```sh
plasma-fusion setup       # apply to another user account (backs up first)
plasma-fusion update      # refresh user config after a package update
plasma-fusion status      # show profile, versions, and Login Safe Mode
plasma-fusion gate        # show Login Safe Mode status
plasma-fusion gate check  # preview the next login compatibility check
plasma-fusion restore     # restore your account to its pre-install state
```

Optional login greeter (`plasma-login-manager` / SDDM) and Plymouth boot splash
steps are documented in [`docs/user/SETUP.md`](docs/user/SETUP.md). For full
removal and Arch full-profile TTY recovery, see
[`docs/user/UNINSTALL-AND-RECOVERY.md`](docs/user/UNINSTALL-AND-RECOVERY.md).

## From source

For development on Fedora 44 KDE (builds and stages the shared shell, theme,
scripts, and helpers into your account after taking a backup; compiled C++
packages are built from [`packaging/`](packaging/) — see
[`docs/PACKAGING.md`](docs/PACKAGING.md)):

```sh
sudo dnf install git gettext qt6-linguist \
  python3-numpy python3-pillow python3-pyside6
git clone https://github.com/archledger/plasma-fusion
cd plasma-fusion
tools/build.sh
tools/device/fusion-config.sh --install stage/home
```

Log out and back in once. Preview changes with `--dry-run`, update later with
`git pull && tools/build.sh && tools/device/fusion-config.sh --install stage/home`,
or undo everything with:

```sh
tools/device/fusion-restore.sh
```

## Documentation & community

Browse everything by role in [`docs/README.md`](docs/README.md):

| Document | Purpose |
|:--|:--|
| [`docs/user/SETUP.md`](docs/user/SETUP.md) & [`FIRST-5-MINUTES.md`](docs/user/FIRST-5-MINUTES.md) | Requirements, channels, visual tour, and where every setting lives |
| [`docs/user/SHORTCUTS.md`](docs/user/SHORTCUTS.md) & [`CONVERTIBLE-AND-PEN.md`](docs/user/CONVERTIBLE-AND-PEN.md) | Keyboard shortcuts (incl. 8 tiling actions), tablet posture, and stylus setup |
| [`docs/user/TROUBLESHOOTING.md`](docs/user/TROUBLESHOOTING.md) & [`UNINSTALL-AND-RECOVERY.md`](docs/user/UNINSTALL-AND-RECOVERY.md) | Login Safe Mode fixes, common issues, and 4-tier rollback sequences |
| [`docs/security/VERIFY.md`](docs/security/VERIFY.md) & [`AUDIT-GUIDE.md`](docs/security/AUDIT-GUIDE.md) | Offline GPG/SHA-256 verification and a 30-minute critical-path audit tour |
| [`docs/SECURITY-ASSURANCE.md`](docs/SECURITY-ASSURANCE.md) & [`SECURITY.md`](SECURITY.md) | Threat model, Stock vs Full trust boundaries, and private disclosure |
| [`docs/PACKAGING.md`](docs/PACKAGING.md) & [`docs/RELEASING.md`](docs/RELEASING.md) | Six-channel binary split, ABI gates, dependencies, and release process |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md), [`docs/PLAN.md`](docs/PLAN.md), [`docs/parts/`](docs/parts/) | System layout, build plan, [ADRs](docs/adr/README.md), and one reference page per subsystem |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) & [`po/README.md`](po/README.md) | Coding standards, local tests, and contributing translations |
| [`GOVERNANCE.md`](GOVERNANCE.md), [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md), [`.github/SUPPORT.md`](.github/SUPPORT.md) | Decision model, community guidelines, and where to ask for help |
| [`CHANGELOG.md`](CHANGELOG.md) & [`docs/ROADMAP.md`](docs/ROADMAP.md) | Release notes per version and upcoming milestones |

## Licence

Plasma Fusion follows KDE's licensing policy and is
[REUSE 3.3](https://reuse.software) compliant (`reuse lint`):

| Part | Licence |
|:--|:--|
| Code (widgets, KWin scripts & effects, settings module, decoration, compiled helpers, tools) | [`GPL-2.0-or-later`](COPYING) |
| Files adapted from KDE sources (parts of desktop, lock screen, task switcher, notification applet) | Original upstream licence (`GPL-2.0-or-later`, `LGPL-2.0-or-later`, `LGPL-2.1-or-later`, `GPL-2.0-only OR GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL`, or `GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL`) |
| Artwork, screenshots, and documentation | `CC-BY-SA-4.0` |
| Metadata, schemas, and plain data | `CC0-1.0` |
| Bundled fonts (Manrope, Space Grotesk) | `OFL-1.1` (by their respective authors) |

Every file declares its licence in an SPDX header or in [`REUSE.toml`](REUSE.toml);
full licence texts are in [`LICENSES/`](LICENSES/).
