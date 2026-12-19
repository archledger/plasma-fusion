<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Full Profile (optional KWin fork)

Most users should stay on the **Stock** profile—the default on every
distribution. This page explains what already works on Stock, what the opt-in
**Full Profile** adds, its honest trade-offs, and how to switch in either
direction.

## What already works on Stock

Over 95 % of Plasma Fusion runs on your distribution's stock KWin with zero
compositor changes—including **every `v0.12.0` productivity tool**:

- Top Bar, Global Menu, Live Chips 2.0 & Dynamic Island, Wayland Drag Shelf,
  Floating Dock (with Unity LauncherEntry badges and download rings), Desktop
  Cards, Dark/Light/Sunset themes, `KDecoration3` title bars, and
  `PlasmaFusion` Qt widget style.
- Launcher 2.0, Quick Look (Markdown, CSV, streaming archives), Copy Text
  4-mode overlay (OCR, Pin-to-Screen, OKLCH color loupe, offline QR), Clipboard
  & Snippets 2.0, Quick Settings (adjustable width, VPN/Tailscale, A2DP lock,
  Mic & Camera Kill Switch, Presentation Privacy Curtain—with full-screen,
  region, and screenshot capture exclusion on Stock, while redacting a directly
  selected single window from PipeWire screencasting requires Full—Charge Limit),
  Named Workspace Sets, Drop-down Scratchpad, and v2 JSON profile export/import.
- Snap Layouts (`Meta+Z` and `Meta+Arrows`), window placement memory, tablet
  posture, paged Home screen, borderless split screen with center divider, and
  the Pen menu.

## What `--full` adds

Opt into the Full Profile only if you run **Fedora 44** or **Arch Linux
(`x86_64`)** and want compositor-native features that upstream KWin does not
provide yet:

1. **Per-workspace dynamic tiling (`Master/Stack`, `Dwindle` & `Columns`):**
   Auto-tile windows per workspace from the Top Bar tiling pill or guided
   19-action keyboard presets (`plasma-fusion tiling-shortcuts apply vim` or
   `arrows`).

![Full Profile Master/Stack dynamic tiling showing Top Bar Global Menu, Master/Stack pill, and Konsole running plasma-fusion status alongside Kate and Dolphin](../assets/screenshots/tiling-snap.webp)

*Full Profile (`kwin-6.8.4-3.fc44.pf2`) with `Master/Stack` active across
Konsole, Kate, and Dolphin.*

2. **Native tablet swipe gestures, split-pair switcher cards & pen scrolling:**
   Enables `plasma-fusion-navigation` (bottom-edge swipe to Home, dock peek,
   app switcher, side-swipe between apps, combined split-pair switcher cards
   with **Save pair**) and `FusionPenFilter` (pen-as-finger touch scrolling).
3. **Bounded `WindowThumbnail` cleanup:** Cleans up hidden thumbnail sources
   per `(view, client)` cleanly (`plasmaFusionThumbnailSourceLifecycleVersion`).

![Tablet posture split screen showing 44 px touch Top Bar, on-screen keyboard button, borderless Dolphin and Kate, and white center split divider](../assets/screenshots/tablet-split.webp)

*Tablet split screen works on Stock too; the Full Profile adds bottom-edge
swipe navigation, combined split-pair switcher cards, and pen-as-finger
scrolling.*

## Honest trade-offs

> [!WARNING]
> Review these trade-offs before opting into `--full`:
>
> - **Supported platforms only:** Ships on **Fedora 44** and **Arch Linux
>   (`x86_64`)** only. Fedora 45, Ubuntu, Debian, KDE neon, and NixOS remain
>   Stock-only.
> - **KWin security cadence:** Replaces stock KWin with the pinned
>   [`archledger/kwin`](https://github.com/archledger/kwin) fork. KWin security
>   fixes arrive on the fork's build-and-qualification cadence, which can lag
>   your distribution's KWin updates by days.
> - **Arch repository priority:** On Arch Linux, `[plasma-fusion-full]` is
>   placed **above `[core]` and `[extra]`** in `/etc/pacman.conf` (signed with
>   its own repository key; see
>   [`VERIFY.md`](../security/VERIFY.md#4-verify-the-arch-plasma-fusion-full-repository-key)).
>   If `pacman -Syu` asks `Remove plasma-fusion-full? [y/N]`, answer **n** and
>   wait for a matching set.
> - **Arch rollback uses a TTY or SSH:** On Arch, returning to stock KWin
>   (`--full-restore`) or uninstalling must be run after logging out of Plasma
>   from a text console (`Ctrl+Alt+F3`) or over SSH.

## Opt in, update, or return to Stock

First download, GPG-verify, and inspect `install.sh` following
[`docs/security/VERIFY.md`](../security/VERIFY.md). Then preview and run the
action you want:

```sh
# Opt into the Full Profile (Fedora 44 or Arch x86_64)
sh "$WORK/install.sh" --full --dry-run
sh "$WORK/install.sh" --full

# Update the pinned Full Profile set cleanly (one transaction)
sh "$WORK/install.sh" update

# Optional: bind zero-collision dynamic-tiling shortcuts (vim or arrows)
plasma-fusion tiling-shortcuts check vim
plasma-fusion tiling-shortcuts apply vim
```

Log out and sign back in once after opting in or updating so the new KWin build
and scripts load. Verify active compositor capabilities anytime with
`plasma-fusion status`.

### Returning to Stock KWin

You can return to your distribution's stock KWin at any time while keeping all
eight Plasma Fusion packages and your settings intact:

```sh
# Fedora 44 (Plasma terminal, TTY, or SSH)
# Arch Linux (log out of Plasma first; run from Ctrl+Alt+F3 TTY or SSH)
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
