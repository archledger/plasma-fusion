<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Troubleshooting

Start in a terminal inside your Plasma session. Check your installed versions,
profile, plugin mismatches, per-user overrides and Login Safe Mode holds:

```sh
plasma-fusion status
plasma-fusion gate check
```

`plasma-fusion gate check` is read-only and previews exactly what the next
login check would keep or turn off.

## Quick symptom jump list

- [Desktop switched to Breeze / Login Safe Mode](#login-safe-mode)
- [Window management changes did not take effect after an update](#window-management-changes-did-not-take-effect-after-an-update)
- [Package update did not appear (old home copy hides package)](#package-update-did-not-appear-old-per-user-copy-hides-package)
- [Missing dock badges or download progress on Stock Arch](#missing-dock-badges-or-download-progress-on-stock-arch)
- [Login screen is too small on a HiDPI display](#login-screen-is-too-small-on-a-hidpi-display)
- [LibreOffice is twice too big on an external 100 % monitor](#libreoffice-is-twice-too-big-on-an-external-100--monitor)
- [Battery Charge Limit tile is dimmed (TLP)](#battery-charge-limit-tile-is-dimmed-tlp-stops-at-)
- [Captive portal login hits HSTS error](#captive-portal-login-hits-hsts--err_address_unreachable)
- [Copy Text opens Spectacle / missing OCR languages](#copy-text-opens-spectacle-instead-of-copying-or-reports-no-ocr-languages)
- [Arch full profile: `pacman -Syu` asks to remove `plasma-fusion-full`](#arch-full-profile-pacman--syu-asks-to-remove-plasma-fusion-full)
- [Collecting a clean bug report](#collecting-a-clean-bug-report)

## Desktop switched to Breeze / "Safe mode after a Plasma change"

### Login Safe Mode

**Why it happened:** Plasma Fusion's login check detected a new Plasma, KWin,
KDecoration, or Qt version (or modified lock-screen files) and switched
version-sensitive parts to safe fallbacks (Plasma's stock lock screen, Aurorae
title bars, Breeze widget style, Folder View desktop, navigation effect off).

**How to fix:** Run `plasma-fusion status`. For an untested Plasma series, wait
for a release that supports it. On a tested series, run `plasma-fusion update`
in your Plasma session, then log out and back in. This records the new versions
and reapplies settings. It does not download packages.

If a hold remains, check which build you need:

| Component | Requirement | Fallback |
|---|---|---|
| `plasma-fusion-decoration` | Matching KDecoration and Qt | Aurorae or Breeze title bars |
| `plasma-fusion-style` | Matching Qt and compatible KDE Frameworks | Breeze widget style |
| `plasma-fusion-navigation` | Matching KWin and Full's offscreen opacity support | Standard KWin edges |

On **Stock Arch**, complete `sudo pacman -Syu` first. Rebuild the AUR packages
named by the pacman hook. For example, for a decoration mismatch:

```sh
yay -S --rebuild plasma-fusion-decoration
```

On **Full**, follow [Updating Full](FULL-PROFILE.md#updating-full).
Elsewhere, install matching builds from your [distribution channel](SETUP.md#native-distribution-channels)
when available. After manual package changes, run `plasma-fusion update` and
log out and back in.

## Window management changes did not take effect after an update

**Why it happened:** KWin caches declarative scripts such as Snap Layouts,
placement and the scratchpad for the session. Toggling them in **System
Settings > KWin Scripts** may leave the previous version running.

**How to fix:** Log out of Plasma and sign back in once.

## Package update did not appear (old per-user copy hides package)

**Why it happened:** If you previously installed from source into
`~/.local/share`, Plasma loads your home copy ahead of `/usr/share`.

**How to fix:** Check `plasma-fusion status`, then move the stale home copies
aside (they are backed up, not deleted) and log out and back in:

```sh
plasma-fusion drop-user-copy
```

## Missing dock badges or download progress on Stock Arch

Some early `0.12.0` AUR installs missed `plasma-fusion-launcherentry`. If
`plasma-fusion status` shows `launcherentry: not installed` on **Stock Arch**,
complete `sudo pacman -Syu` first. If KWin changed, log out and back in.

With `yay` or `paru` installed, [verify the `v0.12.0` installer](SETUP.md#verified-installer).
In the same Plasma terminal, run:

```sh
sh "$WORK/install.sh" update --dry-run
sh "$WORK/install.sh" update
```

Log out and back in, then check `plasma-fusion status` again. Only apps that
publish LauncherEntry updates show those badges or rings. On **Arch Full**,
use the [Full repository update](FULL-PROFILE.md#updating-full).

## Login screen is too small on a HiDPI display

`greeter-apply.sh` copies your display layout to `plasma-login-manager` when
you have an enabled scaled display and the greeter has none. It skips the
copy with `--no-display-sync` or if the greeter already has a scaled display.

To replace the greeter's layout with your current one, run:

```sh
sudo /usr/share/plasma-fusion/tools/system/greeter-apply.sh \
  --display-from ~/.config/kwinoutputconfig.json
```

For SDDM, open **System Settings > Login Screen (SDDM)** and click
**Apply Plasma Settings…**.

## LibreOffice is twice too big on an external 100 % monitor

**Why it happened:** Upstream LibreOffice Qt/Wayland bug (`tdf#141578`) affects
mixed setups with one 100 % monitor and one scaled monitor.

**How to fix:** Plasma Fusion installs a per-user guard
(`~/.local/bin/libreoffice` -> `plasma-fusion-libreoffice`) that automatically
starts LibreOffice on XWayland (`QT_QPA_PLATFORM=xcb`) only when mixed scales
are active. Because LibreOffice uses a single process, if you plug in the
external monitor while LibreOffice is already open, close and reopen
LibreOffice. Check `~/.local/state/plasma-fusion/compat.log` to confirm it ran.

## Battery Charge Limit tile is dimmed ("TLP: stops at …")

**Why it happened:** When `tlp.service` is enabled and `/etc/tlp.conf` or
`/etc/tlp.d/*.conf` sets `START_CHARGE_THRESH_*` or `STOP_CHARGE_THRESH_*`,
TLP overwrites thresholds at boot and resume, so Plasma Fusion refuses to fight
it.

**How to fix:** Either edit the thresholds in your TLP configuration, or remove
those threshold lines from `/etc/tlp.conf` / `/etc/tlp.d/*.conf` and restart
TLP to manage them from Quick Settings.

## Captive portal login hits HSTS / `ERR_ADDRESS_UNREACHABLE`

**Why it happened:** Fedora, Arch, and GNOME connectivity-check URLs sit on
browser HSTS preload lists, so KDE's stock **Network Management -> Log in**
notification gets upgraded to HTTPS before the Wi-Fi portal can intercept it.

**How to fix:** Use **Quick Settings > Wi-Fi > Sign in**, which resolves the
real sign-in page via `plasma-fusion-portal-login` before opening your browser.

If you also want KDE's stock notification to avoid HSTS-preloaded check hosts,
optionally create `/etc/NetworkManager/conf.d/99-connectivity-non-hsts.conf`:

```ini
[connectivity]
uri=http://networkcheck.kde.org/
response=OK
```

Then reload NetworkManager (remove the file and reload to restore defaults):

```sh
sudo systemctl reload NetworkManager
```

## Copy Text opens Spectacle instead of copying, or reports no OCR languages

**Why it happened:** The normal Copy Text shortcut (`Meta+Shift+T`) requires
`tesseract` (plus at least one language pack) to launch the Copy Text overlay.
Without `tesseract`, `Meta+Shift+T` falls back to Spectacle's region window
(where **Extract Text** still works, though **Pin**, **Color**, and **QR** are
not shown in Spectacle). When the native overlay package
(`plasma-fusion-copytext`) is installed, you can still open **Pin**, **Color**,
or **QR** directly without `tesseract` by passing `--mode pin`, `--mode color`,
or `--mode qr` to the installed helper (not on `PATH`):

- **Fedora / Debian / Ubuntu / KDE neon:**
  `/usr/libexec/plasma-fusion/plasma-fusion-copytext --mode pin`
- **Arch Linux:** `/usr/lib/plasma-fusion/plasma-fusion-copytext --mode pin`
- **NixOS:**
  `/run/current-system/sw/libexec/plasma-fusion/plasma-fusion-copytext --mode pin`

**How to fix:** Install Tesseract and a language pack for your distro so the
normal `Meta+Shift+T` overlay workflow and **Text (`1`)** OCR work, then click
the **language pill** in the overlay toolbar to toggle 1–4 installed OCR
languages live (persisted to `spectaclerc`), or invoke the helper path above
with `--lang` (for example,
`/usr/libexec/plasma-fusion/plasma-fusion-copytext --lang eng+fra` on
Fedora/Debian/Ubuntu/neon, `/usr/lib/plasma-fusion/plasma-fusion-copytext --lang eng+fra`
on Arch, or `/run/current-system/sw/libexec/plasma-fusion/plasma-fusion-copytext --lang eng+fra`
on NixOS):

```sh
# Fedora
sudo dnf install tesseract tesseract-langpack-eng
# Arch
sudo pacman -Syu tesseract tesseract-data-eng
# Debian / Ubuntu / KDE neon
sudo apt-get install tesseract-ocr tesseract-ocr-eng
```

## Arch full profile: `pacman -Syu` asks to remove `plasma-fusion-full`

Answer **n** (no). Wait for `[plasma-fusion-full]` to publish a matching set
and retry the full upgrade. Avoid partial upgrades or AUR replacements.
To leave Full, log out of Plasma and follow the [Arch recovery steps](UNINSTALL-AND-RECOVERY.md#arch-linux-full-profile-tty-or-ssh-outside-plasma)
from a text console or SSH.

## Collecting a clean bug report

Run these commands in your Plasma session. Review the output, especially the
journal, for private paths, account details and secrets. Share only relevant,
redacted lines and the steps to reproduce the issue.

```sh
plasma-fusion status
plasma-fusion gate status
kinfo
echo "session=$XDG_SESSION_TYPE"
journalctl --user -b -p warning --no-pager | tail -n 80
```
