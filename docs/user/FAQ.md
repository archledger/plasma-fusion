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

## How do I undo setup?

Setup and update back up the desktop settings they change. Use **Plasma Fusion >
Backup & Reset** to restore the previous look, or `plasma-fusion restore` to
restore your panels, shortcuts and other saved settings. Packages and the
system-wide KWin choice stay in place. For switching back to Stock or removing
packages, follow the [recovery guide](UNINSTALL-AND-RECOVERY.md).

## How do I update Plasma Fusion?

On Arch, complete a full system upgrade before building Stock packages from
the AUR. On Arch Full, use the matching repository set. If pacman asks to
remove `plasma-fusion-full`, answer **no** and wait for a compatible set.

In your Plasma session, run `sh "$WORK/install.sh" update` with the
[verified release installer](SETUP.md#verified-installer). This updates the
packages, including new ones, then reapplies your account settings. On NixOS
and Fedora Atomic the installer prints instructions instead.

If you updated packages yourself, run `plasma-fusion update` to reapply
settings. That command cannot install missing packages. Log out and back in.

## What happens when my distro updates Plasma or Qt?

Before KWin starts, the login check compares the installed versions and lock
screen files with the last tested setup. If they differ, **Login Safe Mode**
can switch to Plasma's lock screen, Folder View and Breeze style, use fallback
title bars and turn off tablet navigation.

Run `plasma-fusion status` to see what changed. On a supported Plasma series,
`plasma-fusion update` records the new versions. Incompatible plugins stay off
until you install matching builds. See [Login Safe Mode](TROUBLESHOOTING.md#login-safe-mode).

## Why is there a KWin fork, and do I need it?

Stay on **Stock** for Snap Layouts (`Meta+Z`), Workspace Sets, the scratchpad,
Drag Shelf and dock badges. The [Full profile](FULL-PROFILE.md) adds dynamic
tiling, tablet swipe navigation, cleanup of hidden window thumbnails and
capture exclusion for directly shared windows.

Full replaces KWin system-wide. Security fixes can lag your distribution by
days. On Arch it places `[plasma-fusion-full]` above `[core]` and `[extra]`.
Full is tested on Fedora 44, Fedora 45 and Arch Linux `x86_64`. Fedora 45
requires the [v0.14.1 installer or later](SETUP.md#verified-installer) for Full.
Arch derivatives may ship different builds and are untested for Full.

## How do I arrange windows on Full?

Use the layout control beside the clock to choose **Master/Stack**, **Dwindle**
or **Columns** for this workspace. Choose **Floating** to stop tiling. XWayland
windows stay floating. For drag-to-swap, drop a tiled window in the center of
another tile on the same screen. **Toggle Tile Zoom** expands the focused tile
without losing the layout. Repeat to restore it.

Under **System Settings > Appearance & Style > Plasma Fusion > Windows & Input >
Tiling**, set the default for new workspaces, adjust gaps and master width, or
choose a [shortcut preset](SHORTCUTS.md#unbound-dynamic-tiling-actions-full-profile).

## What do the privacy tiles cover?

Open Quick Settings (`Meta+A`), click the pencil and add **Pre-call check** and
**Presentation** from **Hidden tiles**. Click **Done**. The tile face toggles
the feature. The arrow opens its options.

- **Pre-call check:** select **Test camera** to start a preview. The **Mic &
  camera kill switch** mutes microphones and blocks PipeWire cameras through
  WirePlumber, including portal streams. Apps can still open `/dev/video*`
  directly. Use a physical shutter when you need to block the lens.
- **Presentation:** configure **Exclude sensitive apps** and turn on
  **Presentation Privacy Curtain** on that page. The tile face and keyboard
  shortcut use the default switches and the saved app list, ignoring unsaved
  changes. If the shortcut shows **Check Presentation settings**, open the
  page before sharing. **Partial** means a setting failed. Choose **Retry
  failed settings** when offered. **Unverified** means Fusion could not
  confirm the status or has a warning for you. Review the warnings and
  choose **Check again** to refresh the status. If turning Presentation
  off leaves **Restore failed**, some protections may already be off.
  Choose **Retry restore** to finish. With an older helper, turn Presentation
  off again to retry the restore.
  On stock KWin 6.8.4, matching windows are
  hidden in full-screen and region captures and screenshots.
  **Directly sharing a single window over PipeWire
  requires Full for exclusion.** Check the shared view before showing private
  content.

## What runs as root on the Stock profile?

The installer uses `sudo` for package and repository changes. The desktop
runs as your normal user. These system features also use root privileges:

- **Battery Charge Limit (`plasma-fusion-charge-limit`):** a helper
  invoked via `pkexec` (`org.plasmafusion.charge-limit`) plus a static
  udev-triggered oneshot boot unit and `system-sleep` hook that persist
  a configured `50–99%` hardware threshold. By design, the **active local
  session** applies thresholds without a password prompt (`allow_active=yes`),
  while inactive and remote sessions are denied (`allow_inactive=no`,
  `allow_any=no`). On shared or hardened machines, add the polkit rule
  in [`AUDIT-GUIDE.md`](../security/AUDIT-GUIDE.md#requiring-authentication-for-charge-limit)
  to require an admin password prompt.
- **Optional root-only visuals (never run automatically):** `greeter-apply.sh`
  (login screen) and `plymouth-install.sh` (boot splash) run only if you invoke
  them explicitly with `sudo`.

## What network calls does Plasma Fusion make?

Plasma Fusion sends no telemetry. These features use the network:

1. **Installer (`scripts/install.sh`):** only when you explicitly run it to
   fetch verified release assets or configure distribution repositories.
2. **Weather card:** stays silent until you click **Set location** and choose a
   city; after setup, it refreshes automatically in the background on a timer
   (`>= 10 min`, configurable) through Plasma's own weather engine until you
   clear the location or remove the widget.
3. **Captive Portal Sign in:** runs `plasma-fusion-portal-login` only when you
   explicitly click **Sign in** on a portal-flagged Wi-Fi network (never when
   opening or viewing Quick Settings).
4. **Drag Shelf:** sends files over the local network when you choose a KDE
   Connect or LocalSend target. Collecting files on the shelf stays local.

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

Yes. Install packages once. Each user runs `plasma-fusion setup` in their own
Plasma session. The KWin profile, optional login screen and boot splash apply
to everyone on the machine.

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
