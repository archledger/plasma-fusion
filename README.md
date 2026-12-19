<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/banner.svg">
  <img src="docs/assets/banner.svg" alt="Plasma Fusion: a KDE Plasma 6 desktop" width="382">
</picture>

### Turn KDE Plasma 6 into a calm, fast Wayland desktop — with built-in productivity tools and one-command rollback.

Floating Dock, Top Bar & Live Chips, Launcher 2.0, Quick Look, 4-mode OCR/Pin/Color/QR capture,
Clipboard & Snippets, Dynamic Tiling, and Tablet Posture — shipped as native packages across 6 distros.

[![Version](https://img.shields.io/github/v/release/archledger/plasma-fusion?label=version&color=2b7de9)](https://github.com/archledger/plasma-fusion/releases)
![Platform](https://img.shields.io/badge/platform-Plasma%206.7%E2%80%936.8%20Wayland-1f2328)
![Packaged](https://img.shields.io/badge/packaged-Fedora%20%C2%B7%20Arch%20%C2%B7%20Ubuntu%20%C2%B7%20Debian%20%C2%B7%20neon%20%C2%B7%20NixOS-2ea44f)
[![License: GPL-2.0-or-later](https://img.shields.io/badge/license-GPL--2.0--or--later-blue.svg)](COPYING)

**[Install](#install)** · **[5-Minute Visual Tour](docs/user/FIRST-5-MINUTES.md)** · **[Shortcuts](docs/user/SHORTCUTS.md)** · **[Full Profile](docs/user/FULL-PROFILE.md)** · **[All Docs & Security](docs/README.md)**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/hero-dark.webp">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/hero-light.webp">
  <img src="docs/assets/screenshots/hero-dark.webp" width="880" alt="Plasma Fusion 0.11.0 desktop on Fedora 44 KDE Plasma 6.8.4 Wayland showing Dolphin and Kate with custom KDecoration3 chrome, Top Bar Keep Awake Live Chip, Desktop Cards, and Floating Dock">
</picture>

*Unedited Fedora 44 · KDE Plasma 6.8.4 Wayland (v0.11.0) — Dolphin & Kate with custom KDecoration3 chrome, PlasmaFusion Qt style, Top Bar Keep Awake Live Chip, Desktop Cards, and Floating Dock. Adapts to your GitHub theme ([dark](docs/assets/screenshots/hero-dark.webp) · [light](docs/assets/screenshots/hero-light.webp)).*

<details>
<summary><strong>Compare: Stock Plasma 6 Breeze vs. Plasma Fusion 0.11.0</strong></summary>

<a href="docs/assets/screenshots/before-after.webp"><img src="docs/assets/screenshots/before-after.webp" width="880" alt="50/50 split comparing Stock Plasma 6 Breeze on the left with Plasma Fusion 0.11.0 on the right"></a>

</details>

</div>

> [!TIP]
> - **Safe to try, one click to undo:** Installing packages never touches your home folder. `plasma-fusion setup` takes an automatic pre-install backup first; restore your previous KDE setup anytime from System Settings or `plasma-fusion restore`.
> - **Survives Plasma & Qt updates:** Pre-login [Login Safe Mode](docs/user/TROUBLESHOOTING.md#login-safe-mode) verifies compiled ABI records (`style`, `decoration`, `navigation`) before `plasmashell` starts and falls back cleanly on mismatch.
> - **One logout after setup:** Log out and back in once after `plasma-fusion setup` so window chrome and scripts activate.

## See it in action

<div align="center">

<table>
<tr>
<td align="center" width="50%"><a href="docs/assets/screenshots/launcher-v011.webp"><img src="docs/assets/screenshots/launcher-v011-anim.webp" width="420" alt="Launcher 2.0 cycling across All, Apps, Files, Actions, and Windows scopes with Toggle Dark Mode action"></a><br><sub><b>Launcher 2.0</b> — <code>All / Apps / Files / Actions / Windows</code> scopes &amp; OS Quick Actions</sub></td>
<td align="center" width="50%"><a href="docs/assets/screenshots/quicklook-v011.webp"><img src="docs/assets/screenshots/quicklook-v011-anim.webp" width="420" alt="Quick Look previewing rendered Markdown, Markdown source, CSV table, and streaming tar.gz archive over Dolphin"></a><br><sub><b>Quick Look (<code>Space</code>)</b> — offline Markdown, CSV tables &amp; streaming archives</sub></td>
</tr>
<tr>
<td align="center" width="50%"><a href="docs/assets/screenshots/copytext-overlay.webp"><img src="docs/assets/screenshots/copytext-overlay-anim.webp" width="420" alt="Copy Text 4-mode Wayland overlay demonstrating Text OCR, 15x15 OKLCH color loupe, and floating Pin-to-Screen"></a><br><sub><b>Copy Text &amp; Capture (<code>Meta+Shift+T</code>)</b> — OCR, Pin-to-Screen, <code>15×15</code> OKLCH loupe &amp; QR</sub></td>
<td align="center" width="50%"><a href="docs/assets/screenshots/clipboard-snippets.webp"><img src="docs/assets/screenshots/clipboard-snippets.webp" width="420" alt="Clipboard and Snippets sheet showing All, Starred, and Snippets tabs, tagged templates, and Alt-hold 1-3 badges"></a><br><sub><b>Clipboard &amp; Snippets (<code>Meta+V</code>)</b> — <code>{{date}}</code> snippets, plain-text strip &amp; <code>Alt+1–9</code></sub></td>
</tr>
<tr>
<td align="center" width="50%"><a href="docs/assets/screenshots/quicksettings-v011.webp"><img src="docs/assets/screenshots/quicksettings-v011.webp" width="420" alt="Wide Quick Settings glass sheet with Volume and Brightness sliders and 8 full-label tiles including Dark style, Keep awake, Tablet mode, and Accessibility"></a><br><sub><b>Quick Settings (<code>Meta+A</code>)</b> — adjustable width, editable tiles, VPN/Tailscale &amp; power tools</sub></td>
<td align="center" width="50%"><a href="docs/assets/screenshots/tablet-split.webp"><img src="docs/assets/screenshots/tablet-split.webp" width="420" alt="Tablet posture split screen showing touch Top Bar, on-screen keyboard button, borderless Dolphin and Kate, and white center split divider"></a><br><sub><b>Tablet Posture &amp; Split Screen</b> — touch Top Bar, OSK &amp; center split divider</sub></td>
</tr>
</table>

<details>
<summary><strong>More screenshots: Dynamic Tiling, Lock Screen &amp; Settings</strong></summary>

<table>
<tr>
<td align="center" width="33%"><a href="docs/assets/screenshots/tiling-snap.webp"><img src="docs/assets/screenshots/tiling-snap.webp" width="280" alt="Full Profile Master/Stack dynamic tiling with Top Bar Global Menu and Konsole, Kate, and Dolphin tiled"></a><br><sub><b>Dynamic Tiling (Full)</b> — Global Menu, <code>Master/Stack</code> &amp; 3 tiled apps</sub></td>
<td align="center" width="33%"><a href="docs/assets/screenshots/lock-dark.webp"><img src="docs/assets/screenshots/lock-dark.webp" width="280" alt="Dark Lock Screen showing date, clock, glass unlock pill, and bottom-left frosted MPRIS2 media control card"></a><br><sub><b>Lock Screen</b> — clock, unlock pill &amp; frosted media controls</sub></td>
<td align="center" width="33%"><a href="docs/assets/screenshots/kcm-backup-restore.webp"><img src="docs/assets/screenshots/kcm-backup-restore.webp" width="280" alt="Plasma Fusion Settings Backup and Reset tab showing Export, Import, Restore my previous desktop, and Reset Fusion layout"></a><br><sub><b>Settings &amp; Restore</b> — v2 profile export/import &amp; one-click restore</sub></td>
</tr>
</table>

<sub>Every colour, metric, and surface follows the 36 reference design boards in <a href="design/README.md"><code>design/README.md</code></a> (<a href="design/boards/"><code>design/boards/</code></a>).</sub>

</details>

</div>

## More than a theme

- **Desktop shell & posture:** Top Bar with Clock Pill & Global Menu, [Live Chips & Dynamic Island](docs/parts/shell-livechips.md), Floating Dock with transfer rings, Desktop Cards, Dark/Light/Sunset themes, compiled `KDecoration3` titlebars + `PlasmaFusion` Qt style, 407 custom app icon tiles (plus automatic tile framing for other installed apps), Lock Screen with media controls, optional SDDM/login greeter & Plymouth boot splash, and Tablet Posture with Pen support ([`CONVERTIBLE-AND-PEN.md`](docs/user/CONVERTIBLE-AND-PEN.md)).
- **Built-in compiled C++ tools & daily utilities:** Quick Look (`libarchive` streaming archives, offline GFM Markdown, CSV/TSV tables, PDF, media), CopyText 4-mode Wayland overlay (OCR + Pin-to-Screen + `15×15` OKLCH color loupe + offline `ZXing` QR), Launcher 2.0 (5 category scopes, Quick Keys, 12 offline OS Quick Actions, dedicated-GPU launch), Clipboard & Snippets 2.0 (`{{date}}`, plain-text strip, `Alt+1–9`), Quick Settings (adjustable width, Bluetooth A2DP lock, VPN/Tailscale, live UPower battery wattage/health & persistent Charge Limit, HSTS-safe captive portal, Bedside grayscale), v2 JSON profile export/import, and guided dynamic-tiling shortcut presets.

**Everything above works on Stock KWin (the default across all 6 distros).** The opt-in **Full Profile** (Fedora 44 & Arch `x86_64` only) swaps KWin for a pinned fork solely for compositor-native extras — see [`docs/user/FULL-PROFILE.md`](docs/user/FULL-PROFILE.md):

| Capability | Stock *(default)* | Full *(opt-in: Fedora 44 & Arch)* |
|:--|:--|:--|
| Shell, themes, Snap Layouts & all `v0.12.0` C++ tools | Yes | Yes |
| Compositor & security updates | Stock distro KWin | Pinned [`archledger/kwin`](https://github.com/archledger/kwin) fork |
| Dynamic tiling (`Master/Stack`, `Dwindle`, `Columns`) | No | Yes (per-workspace) |
| Native tablet edge swipes, split-pair cards & pen scroll | Stock KWin edges | Yes (`plasma-fusion-navigation`) |
| Return to Stock | Already Stock | `install.sh --full-restore` |

## Install

**Requirements:** `x86_64` Linux (`aarch64` on NixOS) running **KDE Plasma 6.7–6.8 on Wayland** (`kinfo` checks your version). Unsupported systems (Plasma < 6.7, Fedora <= 43, Ubuntu <= 26.04, Debian 13, RHEL-family, SteamOS) are refused without changing anything.

| Distro | Channel | Stock | Full *(opt-in)* |
|:--|:--|:--|:--|
| **Fedora 44** | Copr `archledger/plasma-fusion` | 8 core RPMs | `archledger/plasma-fusion-full` |
| **Fedora 45** | Copr `archledger/plasma-fusion` | 8 core RPMs | Stock only |
| **Arch & derivatives** | AUR `plasma-fusion` | 8 core packages | `[plasma-fusion-full]` repo |
| **Ubuntu / Kubuntu 26.10** | PPA `ppa:archledger/plasma-fusion` | 8 core `.deb`s | Stock only |
| **Debian testing & KDE neon** | Signed release `.deb`s | 8 core `.deb`s | Stock only |
| **NixOS (unstable)** | Flake / NixOS module | 8 core derivations | Stock only |

Install from your native channel, run `plasma-fusion setup` in your Plasma session, and **log out and back in once**:

**Fedora 44 & 45 (Copr):**
```sh
sudo dnf copr enable archledger/plasma-fusion
sudo dnf install plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext \
  plasma-fusion-style plasma-fusion-launcherentry
plasma-fusion setup
```

**Arch Linux (AUR; `yay`, `paru`, or `makepkg`):**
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

**Debian testing / unstable** *(verify `SHA256SUMS.asc` into `$WORK` first — GitHub rewrites `~testing1` to `.testing1`; see [`VERIFY.md`](docs/security/VERIFY.md)):*
```sh
sudo apt-get install "$WORK"/plasma-fusion*testing1*.deb
plasma-fusion setup
```

**KDE neon** *(verify `SHA256SUMS.asc` into `$WORK` first — GitHub rewrites `~neon1` to `.neon1`; see [`VERIFY.md`](docs/security/VERIFY.md)):*
```sh
sudo apt-get install "$WORK"/plasma-fusion*neon1*.deb
plasma-fusion setup
```

- **NixOS (unstable):** enable `programs.plasma-fusion.enable = true;` from the flake ([`docs/parts/nixos.md`](docs/parts/nixos.md)). Optional Fedora 44+ extra: `plasma-fusion-notifications`.

<details>
<summary><strong>Verified one-step installer &amp; opt-in <code>--full</code> (inspect first)</strong></summary>

Download the pinned script and signed checksums, verify in an isolated GPG keyring against [`.github/release-signing-key.asc`](.github/release-signing-key.asc), inspect, and preview before running:

```bash
(
  set -euo pipefail
  v=v0.12.0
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

Pass `--full` to the final `sh "$work/install.sh"` call on Fedora 44 or Arch for the Full Profile (or `--full-restore` to return to stock KWin). Full flags: [`docs/parts/installer.md`](docs/parts/installer.md).

</details>

## Day-to-day CLI

```sh
plasma-fusion setup                          # apply to an account (backs up)
plasma-fusion update                         # refresh config after upgrade
plasma-fusion status                         # versions, profile & Safe Mode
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

- **Zero hidden footprint:** No setuid binaries, no package install scriptlets, no persistent system daemons, and zero telemetry or background network calls by default.
- **Scoped Stock root surface:** Limited to `plasma-fusion-charge-limit` (active local session via polkit + boot/resume persistence; add the 3-line admin-prompt rule in [`AUDIT-GUIDE.md`](docs/security/AUDIT-GUIDE.md#requiring-authentication-for-charge-limit) on shared machines) plus optional manual greeter and Plymouth scripts.
- **Honest Full Profile trade-offs:** Opt-in `--full` pins a KWin fork whose security updates can lag distro KWin by days, and on Arch places `[plasma-fusion-full]` above `[core]`/`[extra]` in `/etc/pacman.conf` ([`FULL-PROFILE.md`](docs/user/FULL-PROFILE.md), [`SECURITY-ASSURANCE.md`](docs/SECURITY-ASSURANCE.md)).
- **Signed & hardened:** Single-maintainer project with GPG-signed tags and `SHA256SUMS.asc` ([`VERIFY.md`](docs/security/VERIFY.md)), plus ASan/UBSan and ClusterFuzzLite suites across C++ parsers.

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
