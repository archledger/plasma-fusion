<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Installation & setup

Plasma Fusion installs system packages cleanly and applies desktop settings per
user account after taking a full backup. You can preview any step with
`--dry-run` and undo account changes anytime with `plasma-fusion restore`.

## Requirements

- **Architecture:** `x86_64` (checked before installation).
- **KDE Plasma:** Plasma `6.7` or `6.8`. Check your installed version first:

```sh
kinfo
plasmashell --version
```

- **Session:** Wayland is tested and recommended. X11 sessions are not the
  primary target; some features (tablet gestures, screen capture overlay, and
  full-profile dynamic tiling) require Plasma Wayland.

### Supported vs refused systems

| System | Channel / behavior |
|---|---|
| Fedora 44, 45 | Copr `archledger/plasma-fusion` (full profile on Fedora 44) |
| Fedora Atomic (Kinoite) | Prints `rpm-ostree` steps (never mutates `/etc`) |
| Arch Linux & derivatives | AUR `plasma-fusion` (`yay`/`paru`; full profile qualified on Arch) |
| Ubuntu / Kubuntu 26.10 | PPA `ppa:archledger/plasma-fusion` |
| KDE neon | Release `.deb` packages (`~neon1`), GPG-verified |
| Debian testing / unstable | Release `.deb` packages (`~testing1`), GPG-verified |
| Other Debian/Ubuntu (Plasma 6.7+) | Shared `.deb` package only (no compiled plugins) |
| NixOS (unstable) | Prints flake / module config ([`nixos.md`](../parts/nixos.md)) |
| RHEL / Rocky / Alma / CentOS | **Refused** (no Copr chroot; nothing changed) |
| SteamOS | **Refused** (read-only image; nothing changed) |
| Plasma < 6.7 or untested series | **Refused** (nothing changed) |

## Recommended: verified installer

Download the release installer and its signed checksum file, verify the GPG
signature against the pinned release key
(`F350 5339 8E3C 80FE 2089 1B82 C10B 8492 BD7F 30C6`, also in
[`.github/release-signing-key.asc`](../../.github/release-signing-key.asc)),
inspect the script, and preview the plan before installing:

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
  less "$work/install.sh"
  sh "$work/install.sh" --dry-run
  sh "$work/install.sh"
)
```

Full offline verification steps (including `.deb` packages, signed git tags,
and the Arch full-profile key) are in
[`docs/security/VERIFY.md`](../security/VERIFY.md).

The installer runs as your normal user, asks for `sudo` only for the package
step, shows its complete plan, and waits for confirmation. For the full option
list, see [`docs/parts/installer.md`](../parts/installer.md).

## Native distribution channels

If you prefer to manage packages directly without `install.sh`, install the
packages for your channel, then run `plasma-fusion setup` inside your Plasma
session.

### Fedora 44 & 45 (Copr)

```sh
sudo dnf copr enable archledger/plasma-fusion
sudo dnf install plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style
plasma-fusion setup
```

### Arch Linux (AUR)

```sh
yay -S --needed plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style
plasma-fusion setup
```

### Ubuntu / Kubuntu 26.10 (PPA)

```sh
sudo add-apt-repository ppa:archledger/plasma-fusion
sudo apt-get update
sudo apt-get install plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style
plasma-fusion setup
```

### Debian testing / unstable & KDE neon (`.deb`)

Download the release `.deb` files (`~testing1` or `~neon1`) alongside
`SHA256SUMS` and `SHA256SUMS.asc`, verify them with `gpg --verify` and
`sha256sum -c`, then install them in one transaction:

```sh
sudo apt-get install ./plasma-fusion*.deb
plasma-fusion setup
```

### NixOS (unstable flake)

Add `github:archledger/plasma-fusion` as a flake input and enable
`programs.plasma-fusion.enable = true;` in your NixOS configuration. Rebuild
with `nixos-rebuild switch`, then run `plasma-fusion setup` in your session.
Full NixOS options (including SDDM and Plymouth) are in
[`docs/parts/nixos.md`](../parts/nixos.md).

## System scope vs Account scope

Installing packages never writes into any user's home directory. Every user on
the computer chooses whether to apply Plasma Fusion to their own account:

- **Packages only (SSH or multi-user):** pass `--package-only` to `install.sh`.
- **Apply for your account:** run `plasma-fusion setup` inside a terminal in
  your Plasma session. It backs up your current desktop first.
- **Common setup flags:** `--dry-run`, `--light`, `--dark`, `--auto` (Follow
  sunset), `--keep-layout`, `--keep-shortcuts`, `--pen`, `--hot-corner`.
- **After later package updates:** run `plasma-fusion update` (keeps your dark/
  light choice and custom settings).

## Stock vs Full profile

Most users should stay on the **Stock** profile (the default). The **Full**
profile is opt-in and ships only on Fedora 44 and Arch Linux.

| Feature | Stock (default, recommended) | Full (opt-in: Fedora 44 & Arch) |
|---|---|---|
| Compositor | Your distribution's stock KWin | Pinned KWin fork (`archledger/kwin`) |
| KWin security updates | Immediate from your distro | Fork cadence (can lag by days) |
| Theme, widgets, Snap Layouts | Yes | Yes |
| Quick Look, Copy Text, Pen | Yes | Yes |
| Dynamic tiling (Master/Stack, Dwindle) | No | Yes (per-workspace) |
| Native tablet swipe gestures | Stock KWin edges | Yes (`plasma-fusion-navigation`) |
| Reversible | `plasma-fusion restore` | `install.sh --full-restore` |

On a fresh Fedora 44 terminal install, `install.sh` asks which profile you want
(Enter keeps Stock). On Fedora 44 or Arch, pass `--full` to opt in explicitly:

```sh
sh install.sh --full
```

Details on pins, updates, and recovery live in
[`docs/full-profile.md`](../full-profile.md) and
[`UNINSTALL-AND-RECOVERY.md`](UNINSTALL-AND-RECOVERY.md).

## Optional: login screen & boot splash

Package installation and `plasma-fusion setup` never touch your login screen or
boot splash. Both are optional root commands and can be undone independently.

### Login screen (`plasma-login-manager` or SDDM)

```sh
sudo /usr/share/plasma-fusion/tools/system/greeter-apply.sh
```

On HiDPI displays running `plasma-login-manager`, pass your session display
configuration so the greeter matches your desktop scale instead of rendering at
100 %:

```sh
sudo /usr/share/plasma-fusion/tools/system/greeter-apply.sh \
  --display-from ~/.config/kwinoutputconfig.json
```

(On SDDM, sync scaling via **System Settings > Login Screen (SDDM) > Apply
Plasma Settings…**.) Undo with `greeter-restore.sh`.

### Boot splash & disk unlock (Plymouth)

```sh
sudo /usr/share/plasma-fusion/tools/system/plymouth-install.sh --select
```

Plymouth displays only when `splash` (or `rhgb` on Fedora) is on the kernel
command line; the script reports if it is missing without editing your
bootloader. Undo with `plymouth-uninstall.sh`.

## Finish: log out and back in once

After `plasma-fusion setup` finishes, log out and sign back in once. That lets
the session environment (grayscale Qt Quick text antialiasing and
`GTK_USE_PORTAL=1`), fonts, lock screen, and KWin scripts start cleanly.

Next: take a quick tour in [`FIRST-5-MINUTES.md`](FIRST-5-MINUTES.md).
