# Roadmap, October 2026 to October 2027

This is the maintainer's plan for the next year, written on 2026-10-02. It is a plan, not a
promise: priorities can change, and when they do this file changes with them. Ideas and requests
are welcome in GitHub Discussions; the way decisions are made is in
[`GOVERNANCE.md`](../GOVERNANCE.md).

## Where the project stands

- Experimental. Built for and tested on Fedora 44 KDE with Plasma 6.8.4, KDE Frameworks 6.33, and
  Qt 6.11.3, on a convertible (ThinkPad X13 Yoga Gen 4) and a laptop (ASUS Zenbook), and each
  release is verified in virtual machines of Fedora 44, Arch Linux, Ubuntu 26.10, Debian testing,
  KDE neon, and NixOS ([`parts/release-tests.md`](parts/release-tests.md)).
- Released from 0.2.0 (2026-10-03) through **0.10.0** (2026-12-15), shipping the stock profile on
  all six channels and the opt-in full profile (pinned `archledger/kwin` fork and dynamic tiling)
  on **Fedora 44** (since 0.8.0) and **Arch Linux** (since 0.10.0)
  ([`CHANGELOG.md`](../CHANGELOG.md), [`full-profile.md`](full-profile.md),
  [`RELEASING.md`](RELEASING.md)). This roadmap was originally written on 2026-10-02 before the
  first release; the completed items below retain their history with current status noted.
- One maintainer.

## Planned

### Completed since 2026-10-02

1. **Plasma 6.8 (shipped, tested through 6.8.4).** Plasma 6.8 support was prepared against KDE's
   beta packages (`compiled` workflow and 6.7.91 container runs,
   [`docs/parts/containers.md`](parts/containers.md)), shipped for 6.8.0 in 0.6.0 (2026-10-18),
   qualified across 6.8.2 and 6.8.3, and is tested on Plasma **6.8.4** (KDE Frameworks 6.33,
   Qt 6.11.3) in 0.9.0 and 0.10.0 ([`packaging/tested-versions.txt`](../packaging/tested-versions.txt),
   [`packaging/tested-plasma.txt`](../packaging/tested-plasma.txt)).
2. **Split screen in tablet posture.** A split pair shown as one card in the app switcher (in
   navigation 0.1-7 since 2026-10-02; a touch check on the tablet is next) and an app picker in the
   free half after one app is tiled (2026-10-18, board TabletSplit). Saved app pairs (one icon that
   opens both apps side by side) are in 0.7.0; the touch check on the tablet remains next.
3. **Other distributions.** The login check and the installer read pacman, dpkg and Nix next to rpm
   and find helpers and data outside Fedora's paths (done 2026-10-02, tested in Arch and Debian
   containers and with a NixOS package list; not yet on a real Arch, Debian or NixOS desktop). Then
   packaging for Arch Linux (a PKGBUILD) and NixOS (a package and a module), and container builds
   for Arch and Debian unstable in CI. The aim is distributions with Plasma 6.7 or later: Arch
   Linux, Debian testing and unstable, NixOS unstable. Since 0.2.0 the releases are packaged for
   Arch (AUR), NixOS (the flake's package and module), Ubuntu 26.10 (PPA), KDE neon and Debian
   testing (.deb) besides Fedora (Copr), each tested in a virtual machine before the release.
4. **OpenSSF Best Practices silver.** Style checks in CI, test coverage measurement (fuzzing of the
   Python tools' parsers runs since 2026-10-02), and the project documents: governance, code of
   conduct, architecture, this roadmap, the security assurance case
   ([`SECURITY-ASSURANCE.md`](SECURITY-ASSURANCE.md)). Also a known documentation defect:
   [`PLAN.md`](PLAN.md) and 27 of the part pages in [`docs/parts/`](parts/) cited paths on the
   maintainer's private share, which other readers could not open. Those references were replaced
   with public text on 2026-10-19 (each names its record in words instead of a path).

### In the year

5. **Each Plasma release** after 6.8: build the compiled parts against KDE's beta packages, test,
   fix, then move the tested versions.
6. **Tablet typing.** Ctrl and Alt keys and cursor movement by dragging on the space bar for the
   on-screen keyboard, to be proposed to KDE's plasma-keyboard first. Esc, Tab and the arrow keys
   are already there ([`docs/parts/keyboard.md`](parts/keyboard.md)).
7. **Battery.** An overnight idle-power measurement on battery, glass on against solid, to decide
   the glass default on data (`tools/device/power-ab.sh` is ready).
8. **Login screen and boot splash elsewhere.** Login screen styling for SDDM next to
   plasma-login-manager, and the boot splash installer for mkinitcpio and initramfs-tools next to
   dracut. Since then: the SDDM theme and its apply and restore (2026-10-21, checked on real boots
   of Debian testing, Ubuntu 26.10, Arch and Fedora 44 in the release VMs), and the boot splash
   installer for dracut beyond Fedora (Debian testing and Ubuntu 26.10 build with it now),
   mkinitcpio and initramfs-tools (2026-10-21, as root in containers of each system), and the
   splash on real boots of all five release VMs (2026-10-21, `splashtest.sh`).
9. **Upstream.** Send fixes found here to KDE where they belong, such as GTK font sizes that
   follow fractional Qt font sizes (kde-gtk-config).

## Not decided yet

The maintainer has not decided these. This file will move them to "Planned" or "Not planned" once
they are decided.

- **A second maintainer:** who it is, and when they get merge, release and admin rights
  ([`GOVERNANCE.md`](../GOVERNANCE.md), "Continuity").

## Deferred

Wanted, but put off for the reason given. They may come back later.

- **Pen:** a hover dot while the pen is near the screen in tablet posture. It needs a permanent
  KWin overlay effect, which costs GPU time.
- **Home screen:** folders and widget stacks. Of the home screen items, they have the least
  evidence that users need them; worth another look if pinned apps outgrow one page.

## Not planned

These are left out on purpose: the user research behind the tablet and desktop work (the
maintainer's notes, not in this repository) advised against them, they would break something that
works, or the platform does not allow them:

- web or advertising results in the launcher;
- depending on third-party Global Themes or widgets;
- GTK-NoCSD, touchegg, or TLP together with tuned-ppd;
- automatic reboots;
- removing options Plasma users already have;
- a new window-management model in laptop posture (in the style of Stage Manager): assisted
  snapping keeps improving instead;
- always-on display, one-handed mode, haptics, swipe-back from any edge, multi-page controls and
  handwriting-to-text, for now;
- a port to Plasma 6.6 or older (Debian 13, NixOS 26.05), unless the maintainer decides
  otherwise: the compiled parts and several widgets need Plasma 6.7 interfaces, so NixOS 26.05
  would need a backport of those widgets' QML and would run without the compiled parts;
- changes to the PAM stack, or switching Fedora's login manager to apply the look;
- a different layout for the login screen: the greeter's layout is compiled into
  plasma-login-manager, so Plasma Fusion styles it only.
