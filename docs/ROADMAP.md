# Roadmap, October 2026 to October 2027

Updated 2026-12-23. **Keep every existing feature where people find it today.** Finish the
tasks the desktop already offers, then stop adding features by default. The work continues
on reliability, accessibility, performance and machines where those tasks break.

- [Release plan](#planned) and [what qualifies for a new feature](#when-to-add-a-feature)
- [Feature audit](FEATURE-AUDIT.md) with decisions, evidence and reasons to reconsider
- [Completed milestones](#completed-since-2026-10-02) and [non-goals](#not-planned)

## What we want people to be able to do

Our goal is one KDE desktop people can keep using as their needs change. Someone moving
from macOS or Windows 11 should be able to find familiar ways to organize windows, preview
files and switch between tasks. Someone already using Plasma should be able to keep their
shortcuts, apps and desktop layout.

We judge a feature by the task it helps someone finish. Can you unplug a monitor and find
your project windows again? Switch from speakers to a headset for a game without moving
voice chat? See what a client might see before sharing a screen?

Start with the capabilities Plasma already provides. Make them easy to find, keep everyday
workflows available on Stock where possible, and make changes easy to undo. When only part
of a task succeeds, show what still needs attention. Workspace Sets are the first example:
asking an app to start and confirming its window position are separate steps.

## Where the project stands

- Experimental. Built for and tested on Fedora 44 KDE with Plasma 6.8.4, KDE Frameworks 6.33, and
  Qt 6.11.3, on a convertible (ThinkPad X13 Yoga Gen 4) and a laptop (ASUS Zenbook), and each
  release is verified in virtual machines of Fedora 44, Arch Linux, Ubuntu 26.10, Debian testing,
  KDE neon, and NixOS ([`parts/release-tests.md`](parts/release-tests.md)).
- Released from 0.2.0 (2026-10-03) through **0.12.0** (2026-12-19), shipping the stock profile on
  all six channels (eight core packages plus the optional Fedora 44+ notification applet) and the
  opt-in full profile (pinned `archledger/kwin` fork and dynamic tiling) on **Fedora 44** (since
  0.8.0) and **Arch Linux** (since 0.10.0)
  ([`CHANGELOG.md`](../CHANGELOG.md), [`full-profile.md`](full-profile.md),
  [`RELEASING.md`](RELEASING.md)). This roadmap was originally written on 2026-10-02 before the
  first release; the completed items below retain their history with current status noted.
- One maintainer.

## Planned

These are proposed milestones. Dates and version numbers can move. A fix can ship sooner
in a patch release. Skip an empty milestone. Each release still follows the
[release procedure](RELEASING.md), including testing the exact candidate, signing and
publishing. This plan grants no release or deployment approval.

### 0.13.0 · Finish the merged work

Limit the feature scope to the [nine improvements already on main](FEATURE-AUDIT.md#merged-work).
Someone opening a workspace should see which apps need attention. Someone sharing a screen
should see whether each privacy control took effect. Keep the other changes focused on sound,
Quiet Sessions, Drag Shelf, Quick Look and sharing settings.

Before tagging, check each of the nine tasks against the candidate, including cancellation
and partial failure. Run the [release matrix](parts/release-tests.md) on Fedora, Arch, Ubuntu,
Debian testing, KDE neon and NixOS, including the applicable install, upgrade, login, restore,
greeter and splash checks. Verify the packaged handbook offline. Run the
[depth scenarios](../tools/tests/depth/run.sh) on the test host and Plasma beta container.
Qualify Full separately on Fedora 44 and Arch with the existing `v6.8.4-pf2` pin. Test the
[window restoration cases](FEATURE-AUDIT.md#window-restoration) on that pin. Hold the release
for a failed required check, a new regression or confirmed loss of work, privacy or recovery.
Record other limitations and the affected builds. A change to the pin needs its own review
and qualification.

### 0.14.0 · Reliability on real machines

Fix confirmed faults first. Trace window placement across display changes, custom tiles,
fullscreen and decoration changes. Test the compositor and the scripts separately. Keep
snapping on Stock working when Full is absent. For each fix, retain a failing case on the
affected build and a passing regression test with the fix.

Use [machine checks](FEATURE-AUDIT.md#machine-checks) to prioritize dock and monitor changes,
mixed scaling, suspend and resume, battery use, touch and pen input. Publish the configurations
actually checked, outstanding failures and recovery steps. A VM result cannot establish
physical hotplug, GPU or battery behavior. Unresolved hardware claims stay unverified.

### 0.15.0 · Finish existing features and close the scope

Use the [completion checks](FEATURE-AUDIT.md#what-counts-as-complete) on the existing
features. List any missing steps in a supported task, the affected systems and the result
that will close each gap. Fix the gaps without moving controls, retiring features or breaking
saved settings. If the tasks already work end to end, skip this release.

**Stop adding features once those tasks are complete.** Keep fixing defects as they turn up.
A new layout, a new service or another use for an existing tool is a separate proposal even
if it fits in an existing menu. Scrolling tiling, window tabs and wallpapers per desktop
have no reserved release.

### 0.16.0 · Verify the finished desktop

Check that existing ways to perform the same task agree. For example, compare the profile
exported in System Settings with the command-line export using the same choices. Preserve
both entry points. Verify keyboard access, text scaling, reduced motion, translations,
old profiles and shortcuts across upgrades. Compare startup, idle activity and interaction
times with the previous release under the same conditions. Investigate budget failures and
record any trade-offs.

### 1.0 · Stability decision

Call the supported scope stable only when all of the following hold.

- The completion checks pass for the supported tasks on the profiles that offer them.
- The documented release matrix passes on the proposed revision, including both Full targets.
  A user can upgrade from the previous release, sign in, restore settings and return to Stock
  through the documented paths.
- No known unresolved release blocker remains, including crashes in supported everyday tasks,
  lost user data, false privacy assurances or broken login and recovery. Record any remaining
  limitations by profile and system.
- Regression tests cover the confirmed failures above. The performance checks pass, hardware
  claims have matching evidence and the support and recovery guides match the packages.

Stay on maintenance releases if the evidence is incomplete. Reaching 1.0 does not require
implementing the deferred ideas. After 1.0, continue fixes and compatibility work. Reopen
feature planning only for a documented need from someone using Plasma Fusion.

## When to add a feature

Maintenance comes first from now on. Bugs, accessibility barriers, security fixes, hardware
support, compatibility, performance, translations and documentation can proceed whenever
needed. A reproducible problem affecting one person can be enough. Use the
[private reporting route](../SECURITY.md) for security concerns.

A new feature is an exception. Only reopen that decision for a concrete task someone
using Plasma Fusion has asked for and cannot complete with the existing tools. Use
[Ideas](https://github.com/archledger/plasma-fusion/discussions/categories/ideas). A maintainer
can summarize feedback received elsewhere with permission and without personal details.
Research suggests questions to ask. It does not establish demand on its own.

1. Describe the task, affected profile and system, frequency or impact, and what the user tried.
   Ask for the outcome they need, with an example that can be checked.
2. Try Plasma Fusion, the underlying KDE tools and a clearer explanation first. If a small
   correction solves the problem, prefer it. Take platform-wide changes upstream where possible.
3. Weigh the benefit against another control, dependency, background process, privacy risk and
   the cost of maintaining it across supported versions. Identify who will maintain it, the
   smallest viable change, its fallback, tests and rollback. Keep optional work out of the
   default session where possible.
4. Following [governance](../GOVERNANCE.md), the maintainer records the decision and reasoning
   with the request. Only accepted work with a specific success test enters a release plan.
   For deferred work, record the condition for reconsideration. Recheck the original task
   with the reporter where possible after shipping.

### Ongoing

- Check compiled components against each new Plasma beta after 6.8. Update
  [tested versions](../packaging/tested-versions.txt) and
  [supported series](../packaging/tested-plasma.txt) only after verification.
- Keep the [Stock and Full contract](adr/0001-two-profile-distribution.md). Gate a Full-only
  capability on its integer `plasmaFusion<Capability>Version` and test the Stock fallback.
- Follow distribution changes, package availability and installer recovery. Check Arch's
  actual KF6 and KF7 package names before resuming [the compatibility follow-up][kf7].
- Send generally useful fixes to KDE where they belong, including fractional GTK font sizing
  in `kde-gtk-config`. Keep tablet keyboard and trackpad proposals upstream first.

[kf7]: https://github.com/archledger/plasma-fusion/issues/303

## Completed since 2026-10-02

1. **Plasma 6.8 (shipped, tested through 6.8.4).** Plasma 6.8 support was prepared against KDE's
   beta packages (`compiled` workflow and 6.7.91 container runs,
   [`docs/parts/containers.md`](parts/containers.md)), shipped for 6.8.0 in 0.6.0 (2026-10-18),
   qualified across 6.8.2 and 6.8.3, and is tested on Plasma **6.8.4** (KDE Frameworks 6.33,
   Qt 6.11.3) in 0.9.0 through 0.12.0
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
6. **Stock Plasma daily ergonomics (shipped in 0.11.0, 2026-12-17).** Delivered across five slices
   on all six distributions: Clipboard & Snippets 2.0
   ([`parts/shell-quicksettings.md`](parts/shell-quicksettings.md)), Launcher 2.0
   ([`parts/shell-launcher.md`](parts/shell-launcher.md)), Quick Settings daily ergonomics with
   Bluetooth A2DP lock, VPN/WireGuard/Tailscale, Airplane Mode, Accessibility/Grayscale, Force
   Tablet Mode, UPower battery telemetry, persistent charge limits
   ([`parts/charge-limit.md`](parts/charge-limit.md)), and configurable popup width, Quick Look
   archive/Markdown/CSV previews ([`parts/quicklook-cpp.md`](parts/quicklook-cpp.md)) and CopyText
   Pin-to-Screen/OKLCH/QR/OCR-language capture ([`parts/copytext-cpp.md`](parts/copytext-cpp.md)),
   login safe-mode coverage for `plasma-fusion-decoration`
   ([`parts/decoration-cpp.md`](parts/decoration-cpp.md)), v2 JSON profile export/import CLI and
   KCM support ([`parts/kcm-cpp.md`](parts/kcm-cpp.md)), and guided dynamic-tiling shortcut
   presets.
7. **Wayland shell exclusives, cross-toolkit & HiDPI precision, and dynamic tiling polish (shipped
   in 0.12.0, 2026-12-19).** Shipped across all six channels: Wayland Drag Shelf
   (`org.plasmafusion.dragshelf`), Live Chips 2.0 (`alwaysShowIsland`, `.monitor` loopback filter,
   readlink-only V4L2 camera reader detection, SSH disconnect, passive phone battery), Global Mic &
   Camera Kill Switch with Pre-Call Check, One-Click Presentation Privacy Curtain, drop-down
   scratchpad with Always-on-Top border and sticky floating toggle, Named Workspace Sets (1–12
   apps), `plasma-fusion-launcherentry` Unity LauncherEntry D-Bus monitor for Dock badges and
   progress rings, Chrome Qt 6 shim/GTK 3–4/`LeftCircles` parity, opt-in Flatpak/Electron toggles,
   opt-in Plasma 6.8 `Style::Shadow` rules for Chromium and Steam, fractional Xcursor sizes and
   physical-pixel QML/C++/shader/4K boot & greeter HiDPI precision, plus full-profile dynamic
   tiling polish (`BE-1`–`BE-16`, `ActiveWindowBorder`, KCM Tiling card, 19-action presets, Clock
   Pill 4-mode `LayoutGlyph`, `Columns` layout, Monocle / Tile Zoom, Drag-to-Swap, and
   settlement-gated Layout Switch OSD).

## Not decided yet

The maintainer has not decided these. This file will move them to "Planned" or "Not planned" once
they are decided.

- **A second maintainer:** who it is, and when they get merge, release and admin rights
  ([`GOVERNANCE.md`](../GOVERNANCE.md), "Continuity").

## Deferred

The [remaining proposals](FEATURE-AUDIT.md#remaining-proposals) have individual reasons to
wait and conditions for reconsideration. The [engineering queue](DEFERRED.md) retains the
reproductions and technical blockers. Clearing a blocker allows a review and does not
schedule a feature.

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
