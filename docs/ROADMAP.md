# Roadmap, October 2026 to October 2027

This is the maintainer's plan for the year from October 2026, written on 2026-10-02 and updated on
2026-12-16 after 0.10.0. It is a plan, not a promise: priorities can change, and when they do this
file changes with them. Ideas and requests are welcome in GitHub Discussions; the way decisions are
made is in [`GOVERNANCE.md`](../GOVERNANCE.md).

## Where the project stands

- Experimental. Built for and tested on Fedora 44 KDE with Plasma 6.8.4, KDE Frameworks 6.33, and
  Qt 6.11.3, on a convertible (ThinkPad X13 Yoga Gen 4) and a laptop (ASUS Zenbook), and each
  release is verified in virtual machines of Fedora 44, Arch Linux, Ubuntu 26.10, Debian testing,
  KDE neon, and NixOS ([`parts/release-tests.md`](parts/release-tests.md)).
- Released from 0.2.0 (2026-10-03) through **0.10.0** (2026-12-16), shipping the stock profile on
  all six channels and the opt-in full profile (pinned `archledger/kwin` fork and dynamic tiling)
  on **Fedora 44** (since 0.8.0) and **Arch Linux** (since 0.10.0)
  ([`CHANGELOG.md`](../CHANGELOG.md), [`full-profile.md`](full-profile.md),
  [`RELEASING.md`](RELEASING.md)). This roadmap was originally written on 2026-10-02 before the
  first release; the completed items below retain their history with current status noted.
- One maintainer.

## Planned

### Next (0.11.0 — stock Plasma daily ergonomics)

Stock Plasma across all six distributions, with zero new packages: these additions extend the
existing QML applets, KCM, CLI, and compiled helpers.

1. **Clipboard & Snippets 2.0 (on `main`).** A local Snippets tab in the clipboard sheet
   ([`parts/shell-quicksettings.md`](parts/shell-quicksettings.md)) with safe offline date/time
   tokens, a one-action *"Save as snippet"* flow from clipboard history, a *"Plain text"*
   formatting strip as both a row action and a `Ctrl+Meta+Alt+V` shortcut (keeping the
   zero-privilege Wayland OSD boundary rather than injecting synthetic input), and `Alt+1`–`Alt+9`
   quick-pick with `Alt`-hold row badges.
2. **Launcher 2.0 (on `main`).** Keyboard-addressable category tabs, user-toggleable local KRunner providers
   (including open browser tabs via `plasma-browser-integration`), user-defined Quick Keys and
   aliases, direct OS setting toggles, and contextual result actions including launch on dedicated
   GPU ([`parts/shell-launcher.md`](parts/shell-launcher.md)).
3. **Quick Settings daily ergonomics (on `main`).** Bluetooth A2DP profile lock with an inline codec badge; an
   interactive VPN, WireGuard, and Tailscale exit-node tile; UPower live wattage, battery health,
   and cycle-count readouts paired with reboot-persistent battery charge limit enforcement
   ([`parts/charge-limit.md`](parts/charge-limit.md)); an Airplane Mode tile; a Force Tablet Mode
   override and manual on-demand on-screen keyboard toggle; an Accessibility and Bedside Grayscale
   quick drawer; and a KCM mirror for Quick Settings desktop popup width
   ([`parts/shell-quicksettings.md`](parts/shell-quicksettings.md),
   [`parts/kcm-cpp.md`](parts/kcm-cpp.md)).
4. **Capture and preview extensions on existing compiled helpers (on `main`).** On `copytext-cpp`
   ([`parts/copytext-cpp.md`](parts/copytext-cpp.md)): Pin-to-Screen floating screenshots, an OKLCH
   freeze-zoom color picker, QR/barcode decoding, and an OCR language selector. On `quicklook-cpp`
   ([`parts/quicklook-cpp.md`](parts/quicklook-cpp.md)): archive listing and rendered Markdown and
   CSV tables.
5. **Profile portability and onboarding (on `main`).** `plasma-fusion export` and `import` CLI commands over
   an expanded JSON profile schema covering shortcuts, App Pairs, tile layout, and snippets
   ([`parts/kcm-cpp.md`](parts/kcm-cpp.md)), login safe-mode coverage for
   `plasma-fusion-decoration` ([`parts/decoration-cpp.md`](parts/decoration-cpp.md)), and guided
   shortcut presets for the unbound dynamic-tiling shortcuts.

### Following (0.12.0 — Wayland shell exclusives on stock Plasma)

Stock Plasma features built on Plasma Fusion's own shell surfaces and KWin scripts across all six
distributions.

1. **Wayland-native drag-and-drop staging shelf.** A shell-owned `DropArea` pocket integrated with
   Dolphin Service Menus and one-click KDE Connect or `localsend-cli` send.
2. **Presentation Privacy Curtain and Live Chips 2.0.** A one-click presentation profile combining
   strict Do Not Disturb, desktop icon hiding, persistent app-class screencast exclusion, a virtual
   sharing screen, and presentation cursor spotlight and click ripples; an opt-in always-on Live
   Activity pill ([`parts/shell-livechips.md`](parts/shell-livechips.md)); a single-shortcut global
   Mic and Camera kill switch; a pre-call check popover; V4L2 camera detection and monitor-sink
   filtering so audio visualizers do not trigger microphone indicators; and a paired-phone battery
   chip via Solid's KDE Connect backend.
3. **Stock KWin ergonomics.** A drop-down scratchpad, a colored Always-On-Top highlight border
   paired with a sticky-across-desktops floating toggle, and named Workspace Sets generalizing
   two-app App Pairs ([`parts/apppairs.md`](parts/apppairs.md)) to three or more apps
   ([`parts/kwin.md`](parts/kwin.md)).

### Full-profile `archledger/kwin` flagships (opt-in on Fedora 44 and Arch)

Compositor-owned capabilities on the pinned `archledger/kwin` fork for the opt-in full profile on
Fedora 44 and Arch Linux ([`full-profile.md`](full-profile.md)). Every capability gates on an
integer `plasmaFusion<Capability>Version` property and keeps a tested stock Plasma fallback per
[ADR 0001](adr/0001-two-profile-distribution.md).

1. **Dynamic tiling polish (first).** Finish the documented `0.10.0` dynamic tiling limits
   ([`DEFERRED.md`](DEFERRED.md)) before adding new layouts: persisted and incremental master
   column width, custom dwindle split ratios, tile swap and rejoin actions, and multi-monitor
   disconnect stability.
2. **Compositor-native `Scrolling` tiling layout.** Add a horizontal scrollable strip layout
   (`Scrolling`) alongside `Floating`, `Master/Stack`, and `Dwindle`
   ([`parts/kwin.md`](parts/kwin.md)). Heterogeneous window tabbing stays deferred until
   `Scrolling` is mature.

### Ongoing

- **Each Plasma release** after 6.8: build the compiled parts against KDE's beta packages, test,
  fix, then move the tested versions
  ([`packaging/tested-versions.txt`](../packaging/tested-versions.txt),
  [`packaging/tested-plasma.txt`](../packaging/tested-plasma.txt)).
- **Tablet typing.** Ctrl and Alt keys and cursor movement by dragging on the space bar for the
  on-screen keyboard, to be proposed to KDE's `plasma-keyboard` first. Esc, Tab and the arrow keys
  are already there ([`parts/keyboard.md`](parts/keyboard.md)).
- **Battery.** An overnight idle-power measurement on battery, glass on against solid, to decide
  the glass default on data (`tools/device/power-ab.sh` is ready).
- **Upstream.** Send fixes found here to KDE where they belong, such as GTK font sizes that
  follow fractional Qt font sizes (`kde-gtk-config`).

## Completed since 2026-10-02

1. **Plasma 6.8 (shipped, tested through 6.8.4).** Plasma 6.8 support was prepared against KDE's
   beta packages (`compiled` workflow and 6.7.91 container runs,
   [`docs/parts/containers.md`](parts/containers.md)), shipped for 6.8.0 in 0.6.0 (2026-10-18),
   qualified across 6.8.2 and 6.8.3, and is tested on Plasma **6.8.4** (KDE Frameworks 6.33,
   Qt 6.11.3) in 0.9.0 and 0.10.0
   ([`packaging/tested-versions.txt`](../packaging/tested-versions.txt),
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
5. **Login screen and boot splash elsewhere.** Login screen styling for SDDM next to
   plasma-login-manager, and the boot splash installer for mkinitcpio and initramfs-tools next to
   dracut. Since then: the SDDM theme and its apply and restore (2026-10-21, checked on real boots
   of Debian testing, Ubuntu 26.10, Arch and Fedora 44 in the release VMs), and the boot splash
   installer for dracut beyond Fedora (Debian testing and Ubuntu 26.10 build with it now),
   mkinitcpio and initramfs-tools (2026-10-21, as root in containers of each system), and the
   splash on real boots of all five release VMs (2026-10-21, `splashtest.sh`).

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
- **Offline voice dictation and live captions:** better handled as separate optional tools rather
  than bundling speech models in the core desktop packages; any optional shell integration waits on
  clean Wayland `input-method-v2` or `libei` text commitment rather than privileged input
  workarounds.
- **External monitor DDC/CI contrast and input-source switching:** deferred pending safe PowerDevil
  I2C or D-Bus hooks, because PowerDevil holds `/dev/i2c` handles open and external `ddcutil` calls
  collide with it.
- **Three-finger trackpad drag:** upstream-first in KWin and libinput rather than a local evdev
  proxy daemon or compositor-only patch.
- **Per-virtual-desktop wallpapers:** deferred behind the daily ergonomics work planned for 0.11.0
  and 0.12.0.
- **Heterogeneous window tabbing:** deferred on the full-profile `archledger/kwin` fork until the
  0.10.0 dynamic tiling polish and compositor-native `Scrolling` layout are mature.

## Not planned

These are left out on purpose: the user research behind the tablet and desktop work (the
maintainer's notes, not in this repository) advised against them, they would break something that
works, or the platform does not allow them:

- web or advertising results in the launcher;
- cloud sync, hosted sharing, or user-account backends for clipboard, snippets, captures, or
  profiles (all shell workflows stay local-first; see
  [`SECURITY-ASSURANCE.md`](SECURITY-ASSURANCE.md));
- AI or LLM assistant features in the launcher;
- depending on third-party Global Themes or widgets;
- third-party JavaScript extension stores or embedded plugin runtimes (extensibility stays on
  KRunner, D-Bus, and Dolphin `.desktop` Service Menus);
- privileged fake-input or `uinput` / `input`-group workarounds (such as `ydotool` or global
  keystroke interceptors) to bypass Wayland input isolation;
- intrusive FPS or gaming overlays (any future gaming profile stays limited to power, idle,
  notification, and display toggles);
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
