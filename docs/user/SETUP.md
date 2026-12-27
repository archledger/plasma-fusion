<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Installation & setup

Choose one installation method: [native packages](#native-distribution-channels)
or the [verified installer](#verified-installer). Packages apply to the whole
machine. Setup backs up the desktop settings it changes for your account.
Use `plasma-fusion restore` to put them back.

<details>
<summary><strong>Preview: Plasma 6 Breeze and Plasma Fusion</strong></summary>

![Plasma 6 Breeze and Plasma Fusion desktops side by side](../assets/screenshots/before-after.webp)

</details>

## Requirements

- **Architecture:** `x86_64` (`aarch64` builds are available on NixOS).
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
| Fedora 44, 45 | Copr `archledger/plasma-fusion` (Full on Fedora 45 requires v0.14.1 or later) |
| Fedora Atomic (Kinoite) | Prints `rpm-ostree` steps (never mutates `/etc`) |
| Arch Linux & derivatives | Stock via the AUR (`yay`/`paru`). Full is qualified only on Arch Linux `x86_64`, not its derivatives. |
| Ubuntu / Kubuntu 26.10 | PPA `ppa:archledger/plasma-fusion` |
| KDE neon | Release `.deb` packages (`~neon1`), GPG-verified |
| Debian testing / unstable | Release `.deb` packages (`~testing1`), GPG-verified |
| Other Debian/Ubuntu (Plasma 6.7 or 6.8) | Shared `.deb` package only (no compiled plugins) |
| NixOS (unstable) | Prints flake / module config ([`nixos.md`](../parts/nixos.md)) |
| RHEL / Rocky / Alma / CentOS | **Refused** (no Copr chroot; nothing changed) |
| SteamOS | **Refused** (read-only image; nothing changed) |
| Plasma < 6.7 or untested series | **Refused** (nothing changed) |

## Native distribution channels

For a new Stock installation, follow the instructions for your distribution
and run `plasma-fusion setup` inside your Plasma session. The complete
set has eight core packages: one shared package and seven compiled
parts, including `plasma-fusion-launcherentry` for dock badges and progress.
Fedora's `plasma-fusion-notifications` applet is optional.

### Fedora 44 & 45 (Copr)

```sh
sudo dnf copr enable archledger/plasma-fusion
sudo dnf install plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext \
  plasma-fusion-style plasma-fusion-launcherentry
plasma-fusion setup
```

### Arch Linux (AUR)

If you already use **Full**, follow [Updating Full](FULL-PROFILE.md#updating-full)
instead. For Stock, complete a full system upgrade before building the AUR
packages. If the upgrade fails, stop. If KWin changed, log out and back in
before setup.

```sh
sudo pacman -Syu
```

Use `yay` or substitute `paru`:

```sh
yay -S --needed plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext \
  plasma-fusion-style plasma-fusion-launcherentry
plasma-fusion setup
```

### Ubuntu / Kubuntu 26.10 (PPA)

```sh
sudo add-apt-repository ppa:archledger/plasma-fusion
sudo apt-get update
sudo apt-get install plasma-fusion plasma-fusion-decoration \
  plasma-fusion-settings plasma-fusion-navigation \
  plasma-fusion-quicklook plasma-fusion-copytext \
  plasma-fusion-style plasma-fusion-launcherentry
plasma-fusion setup
```

### Debian testing / unstable & KDE neon (`.deb`)

On KDE neon, update the system in Discover first. Log out and back in after
a Plasma upgrade.

GitHub Releases rewrites `~` in `.deb` filenames to `.` on upload (`~testing1`
→ `.testing1`, `~neon1` → `.neon1`), while `SHA256SUMS` keeps the original `~`
names. Follow [`docs/security/VERIFY.md`](../security/VERIFY.md#debian-testing-and-kde-neon-deb-filename-rewrite-on-github-releases)
to verify `SHA256SUMS.asc` and download a single flavor into `$WORK`, then
install only that verified flavor from `$WORK` so `testing1` and `neon1` files
never collide:

```sh
# Debian testing / unstable (using $WORK from VERIFY.md)
sudo apt-get install "$WORK"/plasma-fusion*testing1*.deb
plasma-fusion setup
```

```sh
# KDE neon (using $WORK from VERIFY.md)
sudo apt-get install "$WORK"/plasma-fusion*neon1*.deb
plasma-fusion setup
```

### NixOS (unstable flake)

Add `github:archledger/plasma-fusion` as a flake input and enable
`programs.plasma-fusion.enable = true;` in your NixOS configuration. Rebuild
with `nixos-rebuild switch`, then run `plasma-fusion setup` in your session.
Full NixOS options (including SDDM, Plymouth, and `aarch64` builds) are in
[`docs/parts/nixos.md`](../parts/nixos.md).

## Verified installer

Before installing or updating:

- On Stock Arch, complete `sudo pacman -Syu` and have `yay` or `paru` installed.
  If KWin changed, log out and back in first.
- On Arch Full, the installer runs `sudo pacman -Syu`. If pacman asks to
  remove `plasma-fusion-full`, answer **no** and wait for a matching set.
- On KDE neon, update in Discover first.
- On NixOS and Fedora Atomic, the script prints instructions.

Choose a [published tag](https://github.com/archledger/plasma-fusion/releases).
For Full on Fedora 45, choose `v0.14.1` or later. In a Bash terminal in your Plasma session,
follow [step 1 of VERIFY.md](../security/VERIFY.md#1-verify-and-inspect-installsh-before-running-it)
through `less "$WORK/install.sh"`, setting `VERSION` to your chosen tag. Check the
[release key](../../.github/release-signing-key.asc)
fingerprint `F350 5339 8E3C 80FE 2089 1B82 C10B 8492 BD7F 30C6`, the signed
checksums and the script. Stop if any check fails.

Keep that shell open and leave `$WORK` in place until you finish. Choose **one**
action below. Run the preview first, review the plan, then run the second line
if you agree. Run the installer as your normal user. It requests `sudo` when
needed.

**New Stock installation** (on Fedora 44 and 45 press Enter for Stock when prompted):

```sh
sh "$WORK/install.sh" --dry-run
sh "$WORK/install.sh"
```

**Opt into [Full](FULL-PROFILE.md)** on Fedora 44, Fedora 45 or Arch Linux `x86_64`:

```sh
sh "$WORK/install.sh" --full --dry-run
sh "$WORK/install.sh" --full
```

**Update an existing installation** on either profile:

```sh
sh "$WORK/install.sh" update --dry-run
sh "$WORK/install.sh" update
```

`install.sh update` updates packages and runs `plasma-fusion update` for your
account. Log out and back in after a successful install or update.

When finished, use the cleanup step in [VERIFY.md](../security/VERIFY.md).
In a new shell, repeat verification to create a fresh `$WORK`.

## Account setup

The installer normally runs setup for the current user after a fresh install.
Other users can opt in separately:

- **Packages only (SSH or multi-user):** pass `--package-only` to `install.sh`.
- **Apply for your account:** run `plasma-fusion setup` inside a terminal in
  your Plasma session. It backs up the settings it changes.
- **Common setup flags:** `--dry-run`, `--light`, `--dark`, `--auto` (Follow
  sunset), `--keep-layout`, `--keep-shortcuts`, `--pen`, `--hot-corner`.
- **After updating packages manually:** run `plasma-fusion update` in each
  configured account. It reapplies settings and keeps your theme choice.
  It cannot download, repair or upgrade packages.

### Optional app compatibility

Pass these options to `plasma-fusion setup` in your Plasma session:

- `--flatpak` shares GTK 3/4, font and icon settings read-only with Flatpak
  apps for this user. `--no-flatpak` removes the overrides Plasma Fusion added.
- `--electron-wayland` sets `ELECTRON_OZONE_PLATFORM_HINT=auto` at the next
  login. Try it if legacy Electron 28–37 apps look blurry on scaled displays.
  Use `--no-electron-wayland` to remove the hint.

## Stock vs Full profile

Stock is the default. Full replaces the system's KWin for every user.
Read the [privacy limits](FAQ.md#what-do-the-privacy-tiles-cover) before
relying on the microphone, camera or screen sharing controls.

| Feature | Stock (default, recommended) | Full (opt-in on Fedora 44, Fedora 45 and Arch) |
|---|---|---|
| Compositor | Your distribution's stock KWin | Pinned KWin fork (`archledger/kwin`) |
| KWin security updates | Your distribution's schedule | Fork schedule (can lag by days) |
| Arch repo precedence | Standard `[core]`/`[extra]` + AUR | `[plasma-fusion-full]` placed above `[core]`/`[extra]` in `/etc/pacman.conf` |
| Theme, widgets, Snap Layouts | Yes | Yes |
| Workspace Sets, scratchpad, Drag Shelf, Quick Look, Copy Text and Snippets | Yes | Yes |
| Presentation: exclude listed apps from capture | Full screen, regions and screenshots on KWin 6.8.4 | Also direct single-window PipeWire sharing |
| Dynamic tiling (Master/Stack, Dwindle, Columns) | No | Per workspace, with Tile Zoom and drag-to-swap |
| Tablet navigation | Standard KWin edges and switcher | Swipe gestures, split-pair switcher cards and pen scrolling |
| Hidden window previews | Standard KWin thumbnail cache | Releases unused thumbnail sources |
| Return to the distribution's KWin | Already in use | `install.sh --full-restore` (TTY or SSH outside Plasma on Arch) |

See [`FULL-PROFILE.md`](FULL-PROFILE.md) for the user overview and trade-offs,
[`docs/full-profile.md`](../full-profile.md) for packaging pins, and
[`UNINSTALL-AND-RECOVERY.md`](UNINSTALL-AND-RECOVERY.md) for rollback steps.

## Optional: login screen & boot splash

These optional changes apply to everyone and can be undone independently.
On NixOS, use the [module options](../parts/nixos.md) instead.

### Login screen (`plasma-login-manager` or SDDM)

```sh
sudo /usr/share/plasma-fusion/tools/system/greeter-apply.sh
```

For `plasma-login-manager`, this command automatically copies your
`~/.config/kwinoutputconfig.json` if it contains an enabled display scaled
above or below 100% and the greeter has no scaled display of its own.
Pass `--no-display-sync` to skip this copy. To replace an existing greeter
layout with yours, use `--display-from` instead:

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

After installing or updating, log out and sign back in once. That lets
the session environment (grayscale Qt Quick text antialiasing and
`GTK_USE_PORTAL=1`), fonts, lock screen, and KWin scripts start cleanly.

Next: take a quick tour in [`FIRST-5-MINUTES.md`](FIRST-5-MINUTES.md).
