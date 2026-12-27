<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Full Profile (optional KWin fork)

**Stock** keeps your distribution's KWin. **Full** replaces it for every
user on the machine. Choose Full if you need automatic tiling by workspace,
tablet swipe navigation or capture exclusion for a directly shared window.

## What already works on Stock

Stock includes:

- The Top Bar, Live Activity pill, Drag Shelf, dock badges and progress rings,
  Desktop Cards, themes, title bars and Qt widget style.
- Launcher, Quick Look, Copy Text, Clipboard & Snippets, Quick Settings,
  Workspace Sets, the drop-down scratchpad and profile export/import.
- Snap Layouts (`Meta+Z` and `Meta+Arrows`), window placement memory, tablet
  posture, split screen with a center divider and the Pen menu.

## What `--full` adds

### Dynamic tiling on Wayland

Open two resizable Wayland windows on the same screen. Use the layout control
beside the clock to change the current workspace:

- **Master/Stack** puts one window beside a vertical stack.
- **Dwindle** splits the available space into smaller tiles.
- **Columns** places windows side by side in full-height columns.
- **Floating** turns off automatic tiling. XWayland windows stay outside
  automatic layouts in every mode.

![Master/Stack with Konsole on the left and Dolphin above KWrite on the right](../assets/screenshots/tiling-snap.webp)

![Columns with the same three apps side by side](../assets/screenshots/tiling-columns.webp)

For **drag-to-swap**, drag a tiled window to the center of another tile on
the same screen and release. Screen edges still trigger snapping. With two or
more tiles, use **Toggle Tile Zoom** to fill the work area with the focused
window. Repeat the shortcut or focus another tile to restore the layout.

[Watch KWrite swap places with Dolphin, zoom in and return to Columns](../assets/screenshots/tiling-zoom-anim.webp).

In **System Settings > Appearance & Style > Plasma Fusion > Windows & Input >
Tiling**, choose the default layout for new workspaces, set gaps and master
width, or list app IDs under **Auto-float apps**. The
[19 tiling actions](SHORTCUTS.md#unbound-dynamic-tiling-actions-full-profile)
start unbound. Choose **Vim-style** (`Meta+Shift+Z` for zoom) or **Arrow-style**
(`Meta+Alt+Z`) under **Dynamic tiling shortcuts**, or assign individual keys.

![Windows & Input with workspace layout, gaps, master width, borders, auto-float apps and shortcut presets](../assets/screenshots/kcm-tiling.webp)

### Tablet navigation and window previews

![Tablet split screen with a center divider](../assets/screenshots/tablet-split.webp)

Both profiles support tablet split screen. Full adds
[swipe navigation](CONVERTIBLE-AND-PEN.md#swipe-navigation-stock-vs-full-profile),
combined split-pair switcher cards with **Save pair**, and pen-as-finger
scrolling. The fork also releases hidden window thumbnail sources.

### Presentation mode

On stock KWin 6.8.4, **Exclude sensitive apps** hides matching windows in
full-screen captures, regions and screenshots. If you select a single window
directly for PipeWire sharing, exclusion requires the Full profile. Check
the [privacy limits](FAQ.md#what-do-the-privacy-tiles-cover) before sharing.

## Before switching

> [!WARNING]
> - **Supported systems:** Fedora 44, Fedora 45 and Arch Linux on `x86_64`.
>   On Fedora 45, use a [published installer](https://github.com/archledger/plasma-fusion/releases)
>   from v0.14.1 or later. The v0.14.0 installer offers only Stock there.
>   The installer warns on untested Arch derivatives. Ubuntu, Debian, KDE neon
>   and NixOS remain Stock-only.
> - **Security updates:** The pinned [`archledger/kwin`](https://github.com/archledger/kwin)
>   fork can receive security fixes days after your distribution.
> - **Arch repository priority:** On Arch Linux, `[plasma-fusion-full]` is
>   placed **above `[core]` and `[extra]`** in `/etc/pacman.conf` (signed with
>   its own repository key; see
>   [`VERIFY.md`](../security/VERIFY.md#4-verify-the-arch-plasma-fusion-full-repository-key)).
>   The initial switch also upgrades the rest of the system.
> - **Arch rollback uses a TTY or SSH:** On Arch, returning to stock KWin
>   (`--full-restore`) or uninstalling must be run after logging out of Plasma
>   from a text console (`Ctrl+Alt+F3`) or over SSH.

## Opt into Full

In your Plasma session, [verify and inspect the release installer](SETUP.md#verified-installer).
Use the same Bash shell and `$WORK` directory for the action you choose.
Review the dry run before running the second command:

```sh
sh "$WORK/install.sh" --full --dry-run
sh "$WORK/install.sh" --full
```

Log out and sign back in. Run `plasma-fusion status` to check the running
KWin capabilities before configuring tiling or tablet gestures.

## Updating Full

On Fedora, the installer moves the KWin version lock with the package set.
On Arch, it runs `sudo pacman -Syu` for the whole system. **Answer no if
pacman asks to remove `plasma-fusion-full`** and wait for a compatible set.
Avoid partial upgrades and AUR rebuilds on Full.

[Verify the installer](SETUP.md#verified-installer) for the new release,
then preview and run the update:

```sh
sh "$WORK/install.sh" update --dry-run
sh "$WORK/install.sh" update
```

After a successful package update, the installer runs `plasma-fusion update`
for your account. That command reapplies settings without upgrading packages.
Log out and back in once.

## Returning to Stock KWin

`--full-restore` keeps your settings. Fedora keeps the installed core
packages without adding missing ones. Arch replaces the core packages with
Stock builds. On Arch, log out of Plasma first and use a text console
(`Ctrl+Alt+F3`) or SSH.
[Verify the installer](UNINSTALL-AND-RECOVERY.md#before-running-the-installer-for-tiers-3-and-4)
in that shell before running:

```sh
sh "$WORK/install.sh" --full-restore --dry-run
sh "$WORK/install.sh" --full-restore
```

Full step-by-step rollback instructions (including complete removal) are in
[`UNINSTALL-AND-RECOVERY.md`](UNINSTALL-AND-RECOVERY.md).

---

For maintainers, packagers, and security reviewers: pin rules, Arch repository
sets, qualification VM lanes, and trust boundaries are documented in
[`docs/full-profile.md`](../full-profile.md) and
[`docs/SECURITY-ASSURANCE.md`](../SECURITY-ASSURANCE.md#313-stock-vs-full-profile-trust-comparison-and-archledgerkwin).
