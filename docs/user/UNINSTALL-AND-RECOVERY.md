<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Uninstall & recovery

Choose the level of undo you actually need—you do not have to uninstall
packages just to revert your desktop look or return from the KWin fork.

> [!TIP]
> **Fastest exits (no uninstall needed):**
> - **One-click visual undo (Tier 1):** Open **System Settings > Appearance &
>   Style > Plasma Fusion > Backup & Reset** and click **Restore my previous
>   desktop…**.
> - **One-command full account undo (Tier 2):** Run `plasma-fusion restore` in
>   your Plasma terminal to put back your pre-Fusion panels, widgets,
>   shortcuts, and fonts, then log out and back in.

## 4-tier rollback decision table

| Tier | Action | What it undoes | What stays | Where to run |
|---|---|---|---|---|
| **1. Look only** | KCM **Backup & Reset > Restore my previous desktop…** | Applies saved `org.plasmafusion.previous.desktop` Global Theme (colors, icons, style, fonts, cursor, decoration); login check disables Fusion scripts & lock screen on next login | Panels, desktop widgets, shortcuts, workspaces, packages | Plasma session |
| **2. Account undo** | `plasma-fusion restore` | Restores pre-Fusion panels, widgets, shortcuts, workspaces, fonts, services, login check, and pen defaults from backup | Installed `plasma-fusion*` packages | Plasma session (`--list` anywhere) |
| **3. Leave KWin fork** | `install.sh --full-restore` | Returns from KWin fork to stock distro KWin; removes full-profile pin and repo | All 7 Plasma Fusion packages & settings (running on stock KWin) | Fedora: session or TTY/SSH; **Arch: TTY or SSH outside Plasma only** |
| **4. Full removal** | `install.sh uninstall` | Undoes account setup, login greeter & Plymouth splash, leaves full profile if active, removes all packages & repos | Your personal files and saved App Pairs | Stock & Fedora: Plasma session; **Arch full: 2-step sequence below** |

## Tier 1: Restore appearance only (KCM)

![Plasma Fusion Settings Backup & Reset tab showing Export my settings, Import settings, Restore my previous desktop, and Reset Fusion layout](../assets/screenshots/kcm-backup-restore.webp)

Open **System Settings > Appearance & Style > Plasma Fusion > Backup & Reset**
and click **Restore…** next to **Restore my previous desktop**. This applies
the snapshot Global Theme saved before your first setup and turns automatic
light/dark switching off. At the next login, the login check switches off
Fusion's lock screen, title bars, and KWin scripts automatically.

## Tier 2: Full account undo (`plasma-fusion restore`)

To restore panels, widgets, shortcuts, workspaces, user services, and fonts to
your pre-Fusion state while keeping the packages installed, run from a terminal
in your Plasma session:

```sh
plasma-fusion restore --list      # inspect available backups
plasma-fusion restore --dry-run   # preview changes without writing
plasma-fusion restore             # restore state from before first setup
```

Use `plasma-fusion restore --latest` to undo only the most recent setup or
update, or pass a specific backup directory path. Log out and back in once so
all apps, fonts, and the lock screen match the restored state.

## Tier 3: Return from KWin fork to stock KWin (`--full-restore`)

Download and verify `install.sh` (see [`SETUP.md`](SETUP.md)) or reuse your
verified copy. You can preview with `--dry-run` before changing anything.

### Fedora 44 full profile

Run from a Plasma terminal, TTY, or SSH:

```sh
sh install.sh --full-restore --dry-run
sh install.sh --full-restore
```

This removes the `dnf versionlock`, `plasma-fusion-full`, and the full Copr
repository, then `dnf distro-sync`s `kwin`, `kwin-common`, and `kwin-libs` back
to your recorded stock EVRs (falling back explicitly to current stock if Fedora
no longer serves the older build). All 7 Plasma Fusion packages stay installed.
If KWin's upstream version changed, run `plasma-fusion update` in your Plasma
session and log out and back in.

### Arch Linux full profile (TTY or SSH outside Plasma)

On Arch, `--full-restore` refuses inside a running graphical Plasma session
because stopping Plasma would terminate the terminal mid-transaction.

1. Log out of Plasma completely.
2. Switch to a text console (`Ctrl+Alt+F3`) or connect over SSH.
3. Run:

```sh
sh install.sh --full-restore --dry-run
sh install.sh --full-restore
```

The installer verifies and builds stock `plasma-fusion` packages against stock
`kwin` in a clean chroot from the GPG-signed release tarball, stops any
remaining Plasma user units, swaps back to stock `kwin` and stock packages in
one `libalpm` transaction, and removes `[plasma-fusion-full]` and its signing
key. Log back into Plasma and run `plasma-fusion update` if prompted.

## Tier 4: Complete removal (`install.sh uninstall`)

### Stock profile (all distros) & Fedora full profile

Run from a terminal inside your Plasma session:

```sh
sh install.sh uninstall --dry-run
sh install.sh uninstall
```

This restores your account (`plasma-fusion restore`), reverts the login screen
and Plymouth boot splash if you enabled them, returns Fedora full-profile
machines to stock KWin, removes all Plasma Fusion packages, and disables the
channel repository. Log out and back in once.

### Arch Linux full profile (2-step sequence)

On an Arch full-profile machine with `plasma-fusion` installed, `uninstall`
refuses inside a graphical session and requires `--package-only` from outside
Plasma so your desktop settings are restored safely first:

1. **Inside your Plasma session**, restore your desktop settings first:

```sh
plasma-fusion restore
```

2. **Log out of Plasma completely**, switch to a TTY (`Ctrl+Alt+F3`) or SSH
   into the machine, and remove the full profile and packages in one
   `libalpm` transaction:

```sh
sh install.sh uninstall --package-only --dry-run
sh install.sh uninstall --package-only
```

This stops any lingering Plasma user units, removes `plasma-fusion-full`,
`kwin-fusion`, and all `plasma-fusion*` packages while restoring stock `kwin`
(without rebuilding AUR packages), and cleans up `[plasma-fusion-full]` and its
signing key. Reboot or start your display manager afterward.

## Manual undo of optional system-wide themes

If you styled the login screen or boot splash and want to revert only those
without uninstalling Plasma Fusion:

```sh
sudo /usr/share/plasma-fusion/tools/system/greeter-restore.sh
sudo /usr/share/plasma-fusion/tools/system/plymouth-uninstall.sh
```
