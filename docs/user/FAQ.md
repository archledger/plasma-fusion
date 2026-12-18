<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Frequently asked questions

## Does Plasma Fusion replace KDE Plasma?

No. Plasma Fusion layers on top of standard KDE Plasma 6 using Plasma's own
Global Theme, Plasmoid, KWin script, KDecoration3, KCM, and Qt style plugin
interfaces. Your installed KDE applications, configuration tools, and files
stay standard Plasma 6.

## Can I undo everything?

Yes. Every `plasma-fusion setup` and `plasma-fusion update` takes a full backup
first. You can switch back visually in System Settings, revert your entire
account with `plasma-fusion restore`, return from the KWin fork with
`install.sh --full-restore`, or remove all packages and optional system themes
with `install.sh uninstall`. See
[`UNINSTALL-AND-RECOVERY.md`](UNINSTALL-AND-RECOVERY.md).

## What happens when my distro updates Plasma or Qt?

Before KWin starts at login, Plasma Fusion's login check
(`plasma-fusion-gate.sh`, bounded to 4 seconds) compares your installed Plasma,
KWin, KDecoration, and Qt versions against the tested record.

If a version changed, the check switches version-sensitive parts into **Login
Safe Mode**—using Plasma's own lock screen, Aurorae title bars, Breeze widget
style, Folder View desktop, and disabling `plasma-fusion-navigation`—so you
never hit a broken login or locked screen. A single notification explains what
changed and whether to run `plasma-fusion update` or wait for a rebuilt package.

### Per-distro Plasma / Qt / KWin upgrade survival matrix

| Channel | On Plasma bugfix update (tested series) | On KDecoration / Qt / KWin ABI update | How you return from Safe Mode |
|---|---|---|---|
| **Fedora 44 / 45 (Copr)** | Safe Mode activates once; run `plasma-fusion update` | Held compiled part (`-decoration`, `-style`, or `-navigation`) falls back until Copr rebuild arrives | `sudo dnf upgrade` (when rebuilt), then `plasma-fusion update` |
| **Arch Linux (AUR, stock)** | Safe Mode activates once; pacman hook prints any needed rebuild | Held compiled part falls back; AUR hook names the split package to rebuild | `yay -S --rebuild plasma-fusion-<part>`, then `plasma-fusion update` |
| **Arch Linux (`[plasma-fusion-full]`)** | Pinned series holds Plasma group; `sudo pacman -Syu` moves the whole set | Wait for a matching set in `[plasma-fusion-full]` (answer **no** if `pacman` asks to remove `plasma-fusion-full`) | `sudo pacman -Syu` once published, then `plasma-fusion update` |
| **Ubuntu / Kubuntu 26.10 (PPA)** | Safe Mode activates once; run `plasma-fusion update` | Held compiled part falls back until a matching PPA build is published | `sudo apt-get upgrade` (when rebuilt), then `plasma-fusion update` |
| **Debian testing / KDE neon (`.deb`)** | Safe Mode activates once; run `plasma-fusion update` | Held compiled part falls back until a release `.deb` built for that Qt/KWin/KDecoration ships | Install the verified release `.deb` set, then `plasma-fusion update` |
| **NixOS (unstable flake)** | `nixos-rebuild switch` compiles all parts against your system's `kdePackages` | No ABI drift within a generation (rebuilt together at `nixos-rebuild`); Safe Mode still checks the new Plasma versions | `plasma-fusion update` after `nixos-rebuild switch` |

## Why is there a KWin fork, and do I need it?

Most users do **not** need it and should stay on the **Stock** profile.

The opt-in **Full** profile (Fedora 44 and Arch Linux only) pins a maintained
KWin fork (`archledger/kwin`) in a separate repository solely for three
compositor-side capabilities upstream KWin does not provide yet: per-workspace
Master/Stack and Dwindle dynamic tiling, native offscreen opacity for the
tablet swipe navigation effect, and reliable hidden window thumbnails.

The trade-off is honest: KWin security fixes arrive on the fork's integration
cadence, which can lag distribution updates by days. On Arch Linux, the
`[plasma-fusion-full]` repository is placed **above `[core]` and `[extra]`** in
`/etc/pacman.conf` so `kwin-fusion` wins replacement transactions; review that
trust trade-off in
[`SECURITY-ASSURANCE.md`](../SECURITY-ASSURANCE.md#313-stock-vs-full-profile-trust-comparison-and-archledgerkwin)
and [`docs/full-profile.md`](../full-profile.md).

## What runs as root on the Stock profile?

Almost all of Plasma Fusion runs as your normal user account. Installing the
packages runs no install scriptlets, ships no setuid binaries, and starts no
persistent system daemons. On the **Stock** profile, root privilege is limited
to:

- **Battery Charge Limit (`plasma-fusion-charge-limit`):** a 271-line helper
  invoked via `pkexec` (`org.plasmafusion.charge-limit`) plus a static
  udev-triggered oneshot boot unit and 11-line `system-sleep` hook that persist
  a configured `50–99%` hardware threshold. By design, the **active local
  session** applies thresholds without a password prompt (`allow_active=yes`),
  while inactive and remote sessions are denied (`allow_inactive=no`,
  `allow_any=no`). On shared or hardened machines, add the 3-line polkit rule
  in [`AUDIT-GUIDE.md`](../security/AUDIT-GUIDE.md#requiring-authentication-for-charge-limit)
  to require an admin password prompt.
- **Optional root-only visuals (never run automatically):** `greeter-apply.sh`
  (login screen) and `plymouth-install.sh` (boot splash) run only if you invoke
  them explicitly with `sudo`.

## What network calls does Plasma Fusion make?

Zero telemetry, zero listening sockets, and zero network traffic by default.
Only three user-opted features make network requests:

1. **Installer (`scripts/install.sh`):** only when you explicitly run it to
   fetch verified release assets or configure distribution repositories.
2. **Weather card:** stays silent until you click **Set location** and choose a
   city; after setup, it refreshes automatically in the background on a timer
   (`>= 10 min`, configurable) through Plasma's own weather engine until you
   clear the location or remove the widget.
3. **Captive Portal Sign in:** runs `plasma-fusion-portal-login` only when you
   explicitly click **Sign in** on a portal-flagged Wi-Fi network (never when
   opening or viewing Quick Settings).

For the full threat model and security boundaries, see
[`docs/SECURITY-ASSURANCE.md`](../SECURITY-ASSURANCE.md).

## How do multi-monitor setups and fractional scaling work?

Plasma Fusion uses KWin's native per-screen Wayland scaling and never forces a
global font DPI. In **Plasma Fusion Settings > Desktop**, you can enable a top
bar on every screen (on by default) and a dock on every screen (each showing
its own screen's windows).

Use `Meta+Shift+Arrows` to move snapped windows spatially between monitors. On
mixed setups combining a 100 % display with a scaled display, Plasma Fusion's
automatic LibreOffice guard works around LibreOffice's Wayland scaling bug
(`tdf#141578`).

## Does Plasma Fusion support multi-user computers?

Yes. Installing the packages touches nothing inside any home directory. Each
user opts in separately by running `plasma-fusion setup` in their own Plasma
session. Only the optional root commands (`greeter-apply.sh` and
`plymouth-install.sh`) change machine-wide login or boot visuals.

## How does Dark / Light / Follow sunset work?

Open **System Settings > Appearance & Style > Plasma Fusion > Appearance** (or
pass `--dark`, `--light`, or `--auto` to `plasma-fusion setup`). **Follow
sunset** configures Plasma's built-in `lookandfeelautoswitcher` to switch
between Plasma Fusion Light and Dark automatically at dawn and dusk.

Note that turning on **High contrast colors** overrides the active colour
scheme until the next dawn/dusk theme switch.

## How can I contribute translations?

Plasma Fusion ships standard KDE gettext catalogues under
`po/<lang>/<domain>.po` and Qt Linguist catalogues under
`packages/sddm-theme/translations/<lang>.ts`. Generate fresh `.pot` templates
with:

```sh
python3 tools/i18n/extract.py --out build/pot
```

Follow the step-by-step guide in [`po/README.md`](../../po/README.md).
