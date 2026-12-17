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

## Why is there a KWin fork, and do I need it?

Most users do **not** need it and should stay on the **Stock** profile.

The opt-in **Full** profile (Fedora 44 and Arch Linux only) pins a maintained
KWin fork (`archledger/kwin`) in a separate repository solely for three
compositor-side capabilities upstream KWin does not provide yet: per-workspace
Master/Stack and Dwindle dynamic tiling, native offscreen opacity for the
tablet swipe navigation effect, and reliable hidden window thumbnails.

The trade-off is honest: KWin security fixes arrive on the fork's integration
cadence, which can lag distribution updates by days. See
[`docs/full-profile.md`](../full-profile.md).

## What network calls does Plasma Fusion make?

Zero background traffic and zero telemetry. Plasma Fusion opens no background
connections and binds no listening sockets. Only two explicit user actions make
network requests:

1. **Weather card:** stays silent until you click **Set location** and choose a
   city, then uses Plasma's own weather engine.
2. **Captive Portal Sign in:** runs `plasma-fusion-portal-login` only when you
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
