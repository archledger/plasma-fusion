<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Plasma Fusion documentation

Everything in this repository is documented by audience: end-user guides under
[`user/`](user/), security and verification references under [`security/`](security/AUDIT-GUIDE.md),
packaging and architecture overviews at the top level, and one implementation page per
subsystem under [`parts/`](parts/system.md).

## Start by role

| Who you are | Read these first |
|---|---|
| **New Linux / KDE user** | [`user/SETUP.md`](user/SETUP.md), [`user/FIRST-5-MINUTES.md`](user/FIRST-5-MINUTES.md), [`user/FAQ.md`](user/FAQ.md) |
| **Power user / convertible owner** | [`user/SHORTCUTS.md`](user/SHORTCUTS.md), [`user/CONVERTIBLE-AND-PEN.md`](user/CONVERTIBLE-AND-PEN.md), [`user/FULL-PROFILE.md`](user/FULL-PROFILE.md), [`user/TROUBLESHOOTING.md`](user/TROUBLESHOOTING.md) |
| **Security auditor or skeptical engineer** | [`security/AUDIT-GUIDE.md`](security/AUDIT-GUIDE.md), [`SECURITY-ASSURANCE.md`](SECURITY-ASSURANCE.md), [`security/VERIFY.md`](security/VERIFY.md), [`../SECURITY.md`](../SECURITY.md) |
| **Distro packager** | [`PACKAGING.md`](PACKAGING.md), [`parts/system.md`](parts/system.md), [`parts/nixos.md`](parts/nixos.md), [`RELEASING.md`](RELEASING.md) |
| **Contributor or translator** | [`../CONTRIBUTING.md`](../CONTRIBUTING.md), [`ARCHITECTURE.md`](ARCHITECTURE.md), [`../po/README.md`](../po/README.md), [`parts/ci.md`](parts/ci.md), [`parts/testing.md`](parts/testing.md) |

## Start here

- [Project overview (`README.md`)](../README.md) — live `v0.11.0` desktop showcase ([`assets/screenshots/`](assets/screenshots/)), install commands, and licence summary.
- [Installation & setup](user/SETUP.md) — system requirements, supported distributions, Stock vs Full profile, and optional greeter/Plymouth setup.
- [First 5 minutes](user/FIRST-5-MINUTES.md) — visual tour of the desktop surfaces, built-in `v0.11.0` tools, and where each setting lives.
- [Design boards (`design/README.md`)](../design/README.md) — the visual reference for every colour, size, and drawing.
- [Build plan (`PLAN.md`)](PLAN.md) & [Roadmap (`ROADMAP.md`)](ROADMAP.md) — design decisions, milestones, and explicit non-goals.

## User guides

| Guide | What it covers |
|---|---|
| [`user/SETUP.md`](user/SETUP.md) | Requirements, native distro channels, verified `install.sh`, Stock vs Full profile, login greeter and Plymouth |
| [`user/FIRST-5-MINUTES.md`](user/FIRST-5-MINUTES.md) | Visual tour of Top Bar, Live Chips & Dynamic Island, Dock, Launcher 2.0, Quick Settings, Quick Look, Clipboard & Snippets, Copy Text, Desktop Cards, and settings map |
| [`user/SHORTCUTS.md`](user/SHORTCUTS.md) | Default shortcuts, `--keep-shortcuts`, Quick Settings edit keys, 8 unbound tiling actions, and 3 split-screen presets |
| [`user/CONVERTIBLE-AND-PEN.md`](user/CONVERTIBLE-AND-PEN.md) | Tablet posture rules, Home screen, split screen & App Pairs, swipe gestures, keyboard keys, and stylus/pen setup |
| [`user/FULL-PROFILE.md`](user/FULL-PROFILE.md) | User guide to the optional KWin fork on Fedora 44 & Arch: what Stock already includes, what `--full` adds, trade-offs, and switching back |
| [`user/FAQ.md`](user/FAQ.md) | Honest answers on Plasma compatibility, undo safety, updates, the KWin fork, network calls, multi-monitor, and translations |
| [`full-profile.md`](full-profile.md) | Maintainer & packaging reference for `plasma-fusion-full`, KWin pins, Arch repository sets, and qualification gates |

## Troubleshooting & recovery

- [Troubleshooting](user/TROUBLESHOOTING.md) — symptom-first fixes for Login Safe Mode, KWin script reloads, HiDPI greeters, LibreOffice mixed-DPI, TLP charge limits, captive portals, OCR, and bug reports.
- [Uninstall & recovery](user/UNINSTALL-AND-RECOVERY.md) — 4-tier rollback guide from appearance-only restore to complete removal (including Fedora and Arch full-profile sequences).
- [Login check (`parts/gate.md`)](parts/gate.md) — how Login Safe Mode protects Plasma and Qt upgrades.
- [Device scripts (`parts/device.md`)](parts/device.md) — `plasma-fusion` CLI, configuration migration, and backups.
- [Field log (`parts/fieldlog.md`)](parts/fieldlog.md) — crash and diagnostic log inspection helper.

## Security & verification

- [Security audit guide (`security/AUDIT-GUIDE.md`)](security/AUDIT-GUIDE.md) — architecture boundaries, trust surfaces, and code entry points for auditors.
- [Security assurance (`SECURITY-ASSURANCE.md`)](SECURITY-ASSURANCE.md) — threat model, privilege boundaries, input validation, and honest security limits.
- [Release & installer verification (`security/VERIFY.md`)](security/VERIFY.md) — verifying GPG signatures, `SHA256SUMS.asc`, pinned keys, and package provenance.
- [Vulnerability reporting (`SECURITY.md`)](../SECURITY.md) — private disclosure policy and response process.

## Packaging & architecture

- [Packaging overview (`PACKAGING.md`)](PACKAGING.md) — distribution channels, split packages, and maintainer guidance.
- [Architecture (`ARCHITECTURE.md`)](ARCHITECTURE.md) — components, build pipeline, and on-disk state layout.
- [Architecture Decision Records (`adr/`)](adr/README.md) — long-lived design choices, including [ADR 0001: Two-profile distribution](adr/0001-two-profile-distribution.md).
- [Releasing (`RELEASING.md`)](RELEASING.md) — version bumps, VM qualification matrix, signed tags, and channel publishing.
- [Deferred work (`DEFERRED.md`)](DEFERRED.md) — tracked deferrals and concrete re-entry criteria.
- [Native tiling specifications](NATIVE-TILING-CONTRACT.md) — [contract](NATIVE-TILING-CONTRACT.md), [spec](NATIVE-TILING-SPEC.md), [restoration spec](NT03-RESTORATION-SPEC.md), and [re-entry tests](issue115-reentry-tests.md).
- [Changelog (`CHANGELOG.md`)](../CHANGELOG.md) & [historical archive (`changelog-archive.md`)](changelog-archive.md) — release notes from `0.2.0` to current.

## Part reference (`parts/`)

Each subsystem carries its own architecture, config-key, and verification page:

### Shell & widgets

- [`shell-topbar.md`](parts/shell-topbar.md) — Top Bar, app menu width budget, Clock Pill, calendar, and tiling switcher
- [`shell-dragshelf.md`](parts/shell-dragshelf.md) — Wayland Drag-and-Drop Staging Shelf (`org.plasmafusion.dragshelf` & `plasma-fusion-dragshelf`)
- [`shell-livechips.md`](parts/shell-livechips.md) — Live Chips privacy/activity indicators and Dynamic Island
- [`shell-dock.md`](parts/shell-dock.md) — Floating Dock, magnification, window grouping, and transfer rings
- [`shell-launcher.md`](parts/shell-launcher.md) — Centered Launcher, pinned/recent apps, Places, and search
- [`shell-quicksettings.md`](parts/shell-quicksettings.md) — Quick Settings, Notification Centre, Clipboard sheet, and editable tiles
- [`shell-meters.md`](parts/shell-meters.md) — Optional Top-Bar CPU/RAM/network system meters
- [`desktop.md`](parts/desktop.md) & [`desktop-cards.md`](parts/desktop-cards.md) — Desktop containment, tablet Home screen, and Weather/Calendar/System cards
- [`lockscreen.md`](parts/lockscreen.md) — Lock-screen shell (`org.plasmafusion.lockshell`)
- [`notifications-cpp.md`](parts/notifications-cpp.md) — Optional Fedora 44+ notification banner keyboard triage applet
- [`quicklook-cpp.md`](parts/quicklook-cpp.md) — Quick Look file previewer
- [`copytext-cpp.md`](parts/copytext-cpp.md) — Instant Copy Text selection overlay and OCR pipeline
- [`portal-login.md`](parts/portal-login.md) — Captive-portal sign-in resolver (`plasma-fusion-portal-login`)
- [`shared-blocks.md`](parts/shared-blocks.md) — Shared QML/JS building blocks (`packages/common/`)

### Window management, settings & tablet

- [`kwin.md`](parts/kwin.md) — Alt+Tab switcher, Snap Layouts, attached dialogs, placement memory, and dynamic workspaces
- [`kwin-tablet.md`](parts/kwin-tablet.md) — Tablet posture window policy, split divider, and tent posture
- [`navigation-cpp.md`](parts/navigation-cpp.md) — Native KWin tablet swipe navigation effect
- [`apppairs.md`](parts/apppairs.md) — Saved App Pairs (`plasma-fusion-app-pair`)
- [`decoration.md`](parts/decoration.md) & [`decoration-cpp.md`](parts/decoration-cpp.md) — Aurorae and compiled KDecoration3 title bars
- [`kcm-cpp.md`](parts/kcm-cpp.md) — System Settings module (`kcm_plasmafusion`)
- [`pen.md`](parts/pen.md) — Stylus defaults, Pen menu widget, and pen-as-finger touch filter
- [`keyboard.md`](parts/keyboard.md) — On-screen keyboard terminal keys (`Esc`, `Tab`, arrows)

### Themes, artwork & visual consistency

- [`lookandfeel.md`](parts/lookandfeel.md) — Global Themes (dark & light) and panel layout scripts
- [`plasma-style.md`](parts/plasma-style.md) — Plasma style SVG generator
- [`style-cpp.md`](parts/style-cpp.md) — Compiled Qt 6 `PlasmaFusion` widget style plugin
- [`foundation.md`](parts/foundation.md) — Colour schemes, wallpapers, Ambient video wallpaper, Konsole/Kate themes, and fonts
- [`icons.md`](parts/icons.md), [`app-icons.md`](parts/app-icons.md) & [`cursors.md`](parts/cursors.md) — Icon themes, familiar app-tile service, and cursors
- [`boards.md`](parts/boards.md) — Design board rendering pipeline and parity checks
- [`consistency.md`](parts/consistency.md), [`polish.md`](parts/polish.md) & [`text-scale.md`](parts/text-scale.md) — Visual parity, polish passes, and text scaling rules

### System integration & packaging

- [`installer.md`](parts/installer.md) — One-line installer (`scripts/install.sh`), channels, and full-profile flows
- [`system.md`](parts/system.md) — Split packages, `install-tree.sh`, and per-distro packaging
- [`nixos.md`](parts/nixos.md) — NixOS flake and module (`programs.plasma-fusion`)
- [`device.md`](parts/device.md) & [`gate.md`](parts/gate.md) — Account setup/restore CLI and login update safety gate
- [`config-write.md`](parts/config-write.md) — Settings change-notification helper (`plasma-fusion-config-write`)
- [`sddm.md`](parts/sddm.md) & [`plymouth.md`](parts/plymouth.md) — Optional login screen and Plymouth boot splash themes
- [`charge-limit.md`](parts/charge-limit.md), [`powerfx.md`](parts/powerfx.md) & [`compat.md`](parts/compat.md) — Battery charge limit, power tiers, and LibreOffice mixed-DPI guard
- [`i18n.md`](parts/i18n.md) — Translation extraction and catalogue build pipeline

### Testing, CI & quality

- [`ci.md`](parts/ci.md) — GitHub Actions workflows, lints, and sanitizers
- [`testing.md`](parts/testing.md) — Offline suites, offscreen QML checks, and performance/adaptive harnesses
- [`containers.md`](parts/containers.md) — Headless Plasma test containers (`vsession` / `cvsession`)
- [`release-tests.md`](parts/release-tests.md) — Release VM qualification matrix and full-profile lanes
- [`coverage.md`](parts/coverage.md) — Test policy and regression coverage ledger
- [`integration.md`](parts/integration.md) — Cross-part integration contracts
- [`fieldlog.md`](parts/fieldlog.md) — Diagnostic log collector

## Project policies

- [Contributing (`CONTRIBUTING.md`)](../CONTRIBUTING.md) — reporting bugs, submitting patches, DCO, and coding standards.
- [Code of Conduct (`CODE_OF_CONDUCT.md`)](../CODE_OF_CONDUCT.md) — Contributor Covenant 2.1.
- [Governance (`GOVERNANCE.md`)](../GOVERNANCE.md) — decision making, roles, and project continuity.
- [Security (`SECURITY.md`)](../SECURITY.md) — private vulnerability reporting.
- [Translations (`po/README.md`)](../po/README.md) — creating and checking language catalogues.
- [Repository rules (`AGENTS.md`)](../AGENTS.md) — build commands, hard checks, and contributor workflow rules.
