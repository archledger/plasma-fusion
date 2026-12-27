<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Uninstall & recovery

You can restore your desktop or return to the distribution's KWin while
keeping Plasma Fusion installed.

> [!TIP]
> Use **Backup & Reset** for appearance only, or `plasma-fusion restore` in
> your Plasma terminal to restore panels, widgets, shortcuts and fonts too.

## 4-tier rollback decision table

| Tier | Action | What it undoes | What stays | Where to run |
|---|---|---|---|---|
| **1. Look only** | KCM **Backup & Reset > Restore my previous desktop…** | Applies saved `org.plasmafusion.previous.desktop` Global Theme (colors, icons, style, fonts, cursor, decoration); login check disables Fusion scripts & lock screen on next login | Panels, desktop widgets, shortcuts, workspaces, packages | Plasma session |
| **2. Account undo** | `plasma-fusion restore` | Restores pre-Fusion panels, widgets, shortcuts, workspaces, fonts, services, login check, and pen defaults from backup | Installed `plasma-fusion*` packages | Plasma session (`--list` anywhere) |
| **3. Leave KWin fork** | `install.sh --full-restore` | Restores the distribution's KWin and removes the Full profile | Your settings and Plasma Fusion (Fedora keeps installed packages; Arch installs Stock builds) | Fedora: session or TTY/SSH; **Arch: TTY or SSH outside Plasma only** |
| **4. Full removal** | `install.sh uninstall` | Restores your desktop, undoes optional system themes, leaves Full and removes installed core packages | Personal files, saved App Pairs and any Stock Copr or PPA configuration | Stock or Fedora Full: Plasma session; **Arch Full: two steps below** |

## Tier 1: Restore appearance only (KCM)

![Plasma Fusion Settings Backup & Reset tab showing Export my settings, Import settings, Restore my previous desktop, and Reset Fusion layout](../assets/screenshots/kcm-backup-restore.webp)

Open **System Settings > Appearance & Style > Plasma Fusion > Backup & Reset**
and click **Restore…** next to **Restore my previous desktop**. This applies
the snapshot Global Theme saved before your first setup and turns automatic
light/dark switching off. At the next login, the login check switches off
Fusion's lock screen, title bars, and KWin scripts automatically.

## Tier 2: Full account undo (`plasma-fusion restore`)

Before restoring your account or uninstalling, end screen sharing and calls.
Turn off **Presentation Privacy Curtain**. If you used **Pre-call check**,
turn off **Mic & camera kill switch** and **Block cameras** before removing
the controls. The WirePlumber camera override can outlast package removal.
Check the microphone and camera state you want in **Sound settings** and
your calling app.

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

## Before running the installer for tiers 3 and 4

In the Bash shell where you will run the commands, follow
[step 1 of VERIFY.md](../security/VERIFY.md#1-verify-and-inspect-installsh-before-running-it)
through `less "$WORK/install.sh"`. Stop if verification fails. Keep `$WORK`
until you finish. Use the dry run for your chosen action below in place of the
default install preview. Review the plan before running the second command.

Some `0.12.0` installer messages still say “seven packages”. The release has
eight core packages, including `plasma-fusion-launcherentry`. Fedora's optional
notification applet is separate.

## Tier 3: Return from KWin fork to stock KWin (`--full-restore`)

### Fedora 44 and 45 full profile

Run from a Plasma terminal, TTY, or SSH:

```sh
sh "$WORK/install.sh" --full-restore --dry-run
sh "$WORK/install.sh" --full-restore
```

The installer removes the KWin version lock, `plasma-fusion-full` and the Full
Copr repository. It runs `dnf distro-sync` to restore the recorded versions of
`kwin`, `kwin-common` and `kwin-libs`, or the current Fedora builds if those
versions are unavailable. Fedora keeps the core packages you already have.

If KWin's upstream version changed, the installer runs `plasma-fusion update`
in Plasma or asks you to run it in your next Plasma session. Log out and back
in to load stock KWin.

Restoring an older seven-package installation leaves
`plasma-fusion-launcherentry` absent. To add it after signing back in,
enable the [Stock Copr](SETUP.md#fedora-44--45-copr) and
[update the packages](SETUP.md#verified-installer).

### Arch Linux full profile (TTY or SSH outside Plasma)

On Arch, `--full-restore` refuses inside a running graphical Plasma session
because stopping Plasma would terminate the terminal mid-transaction.

1. Log out of Plasma completely.
2. Switch to a text console (`Ctrl+Alt+F3`) or connect over SSH.
3. Verify the installer in that shell as described above, then run:

```sh
sh "$WORK/install.sh" --full-restore --dry-run
sh "$WORK/install.sh" --full-restore
```

The installer checks the release tarball against the signed checksums and
builds the Stock packages in a clean chroot. It stops remaining Plasma user
units and restores stock `kwin` and the core packages as part of a full
system upgrade. After verification, it removes the
`[plasma-fusion-full]` section and key if it added them. Log back into Plasma
and run `plasma-fusion update` if prompted.

## Tier 4: Complete removal (`install.sh uninstall`)

First [turn off any active privacy controls](#tier-2-full-account-undo-plasma-fusion-restore)
in each configured account.

On a shared machine, have other users run `plasma-fusion restore` in their
own Plasma sessions before you remove packages. On NixOS, restore your account,
remove the [module configuration](../parts/nixos.md) and rebuild. On Fedora
Atomic, undo the package layering with `rpm-ostree` after restoring the account.

### Stock packages (Copr, AUR, PPA or `.deb`) and Fedora Full

For the last configured account, run the verified installer inside Plasma.
It restores this account before removing packages. If you already restored
all accounts or only installed packages, add `--package-only` to both lines.

```sh
sh "$WORK/install.sh" uninstall --dry-run
sh "$WORK/install.sh" uninstall
```

The installer reverts the optional login screen and boot splash, returns
Fedora Full to stock KWin and removes the installed core packages. It leaves
the Stock Copr or PPA configured. Log out and back in once.

### Arch Linux full profile (2-step sequence)

On an Arch full-profile machine with `plasma-fusion` installed, `uninstall`
refuses inside a graphical session and requires `--package-only` from outside
Plasma so your desktop settings are restored safely first:

1. **Inside your Plasma session**, restore your desktop settings first:

```sh
plasma-fusion restore
```

2. **Log out of Plasma completely**, switch to a TTY (`Ctrl+Alt+F3`) or
   connect over SSH. Verify the installer in that shell, then run:

```sh
sh "$WORK/install.sh" uninstall --package-only --dry-run
sh "$WORK/install.sh" uninstall --package-only
```

The installer stops remaining Plasma user units and undoes optional system
themes. One system upgrade restores stock `kwin` and removes `kwin-fusion`,
`plasma-fusion-full` and the core packages without rebuilding AUR packages.
It then removes the repository section and key it added. Start your display
manager or log back in after the installer confirms success.

## Manual undo of optional system-wide themes

If you styled the login screen or boot splash and want to revert only those
without uninstalling Plasma Fusion:

```sh
sudo /usr/share/plasma-fusion/tools/system/greeter-restore.sh
sudo /usr/share/plasma-fusion/tools/system/plymouth-uninstall.sh
```
