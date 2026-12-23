<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Plasma Fusion feature audit

**Keep every existing feature and its current entry points.** The [release plan][plan]
finishes the nine merged changes and closes gaps in existing tasks. No feature is marked
for removal, relocation or a change of default. No new capability has a release slot.

## Evidence and limits

This review compares [0.12.0](../CHANGELOG.md) with [main through 39a8ba12][diff]. It groups
the [packages](../packages/) by what people use them for. It includes the shell, system
services, generated themes and the installation and recovery paths. The checks below describe
how to verify a decision. This is a source and feedback review, with no new hardware results or
usage measurements.

The [public history][issues] through 22 December contains 55 issues after excluding pull
requests. The owner opened 43 and bots opened seven. The other five reports concerned
[time zones][i158], [login][i258], [German translation][i259], [VPN state][i324] and
[panel width][i331]. The only [Discussion][welcome] was a welcome announcement. These
examples identify tasks people struggled with. They tell us little about usage. A working feature
may attract no reports at all. Silence is no reason to retire it.

For each task, consider what the user can already do with Plasma Fusion, [KDE Plasma][kde]
or a separate application. Look at what remains difficult, how serious it is, what runs at
idle, what can break across updates and how to undo it. A second control can be useful for
touch or keyboard access. A second copy of the same state is a maintenance risk.

## What counts as complete

Start with the task the feature already promises on the user's profile. Follow it from
the familiar entry point to the intended result. Check what happens if a dependency goes
away, how the user can recover or cancel, and what survives an upgrade. Test the supported
input methods and accessibility settings. A missing step in that task is maintenance and
can be fixed proactively.

| Existing task | Finish the task | A separate feature request |
| --- | --- | --- |
| Reopen a Workspace Set | Show missing apps and retry the selection. | A new layout engine |
| Present privately | Show failed protections and let the user retry or exit. | A meeting service |
| Arrange windows | Preserve tiles on reconnect and restore the floating frame. | Window tabs |
| Share settings | Preview and save only the selected sections. | A new profile type |
| Preview a file | Report an unsupported track and let the user open the file. | A media editor |

These are examples of the boundary. Some of the steps already work. For each area below,
record the supported task, profile, tested build and result. Mark it complete when the normal
path and relevant failure and recovery cases pass. For a failure, keep the reproduction and
the test that proves the correction. Leave untested cases visible. Do not keep extending the
task to cover adjacent ideas.

## Existing features

The [profile guide](user/FULL-PROFILE.md) identifies what needs the optional KWin fork.
The decisions below leave defaults, shortcuts, profiles, packages and support unchanged.

### Opening apps and organizing work

- **Keep the [launcher](parts/shell-launcher.md), search, Quick Keys and GPU launch.**
  Plasma already launches apps and finds files. Fusion adds saved workspace actions and
  keyboard access to common tasks. Check missing apps and machines with one GPU. Prefer a
  link to an existing KDE tool over a new search provider for a single setting.
- **Keep the [dock](parts/shell-dock.md), app menus, previews, badges and progress.**
  These show what is running across displays. Check grouped windows and stale progress after
  an app exits. Keep notification history in the notification center.
- **Clarify [App Pairs and Workspace Sets](parts/apppairs.md).** A quick split for two apps
  and a named project across screens serve different needs. Explain the choice in one place.
  Preserve saved pairs, launcher entries and keyboard bindings. Check both after an upgrade.
- **Protect [snapping and placement](parts/kwin.md).** Keep manual Snap Layouts, placement
  memory, attached dialogs, the switcher, scratchpad, pinned windows and optional dynamic
  workspaces. Test moving a window manually, closing it and reopening it with a screen absent.
  An automatic frame must not replace a user's saved position.
- **Stabilize Full tiling.** Keep Floating, Master/Stack, Dwindle, Columns, Tile Zoom, swap,
  auto-float rules, shortcuts and the workspace indicator. Test that the indicator, keyboard
  controls and window positions agree after [display changes](#window-restoration). Keep
  XWayland windows floating. Fix the current layouts before adding another one.

### Controls, communication and privacy

- **Keep [Quick Settings](parts/shell-quicksettings.md).** Keep editable tiles, width,
  Wi-Fi, portal sign-in, VPN, Bluetooth, sound, brightness, airplane mode and accessibility
  controls. The [VPN report][i324] and [width report][i331] justify visible status and
  readable device names. Check a long network name and a failed connection. Hand detailed
  configuration to System Settings instead of duplicating it in the panel.
- **Keep [top bar](parts/shell-topbar.md), [Live Activity](parts/shell-livechips.md),
  [meters](parts/shell-meters.md) and [desktop cards](parts/desktop-cards.md) bounded.**
  The active app, clock, live devices and sessions need brief indicators. Calendar, weather
  and system detail can live in cards. Check that hiding a sensor stops unnecessary work,
  a disconnected phone clears stale state and overlapping readings use consistent units.
- **Keep [notifications](parts/notifications-cpp.md) and Do Not Disturb coordinated.**
  Preserve keyboard triage where the optional Fedora applet is available and the stock
  fallback elsewhere. Test a Quiet Session alongside another application's inhibition.
  Ending one must leave the other intact.
- **Keep [Clipboard and Snippets](parts/shell-quicksettings.md#clipboard-sheet-050).**
  Preserve Klipper history, plain-text copying, starred items and reusable snippets. Avoid a
  second history store. Check keyboard and screen-reader access while previews are hidden.
- **Protect [Presentation, pre-call checks and mic and camera controls][privacy].** Test
  failed and partial activation. Show which protection is active before sharing. Check direct
  window sharing on Full separately from whole-screen capture. A software camera block has
  limits when an app opens a device directly. Keep those limits visible.

### Files, capture and settings

- **Keep [Drag Shelf](parts/shell-dragshelf.md) focused on staging files.** Keep local
  collection, ZIP, Dolphin actions and explicit sends. Check duplicate names, missing files
  and cancellation. Leave file management to Dolphin and transfers to their existing tools.
- **Keep [Quick Look](parts/quicklook-cpp.md) a preview.** Documents, archives, tables and
  media benefit from a fast look without switching apps. Check a missing decoder or damaged
  file and provide an exit to the user's chosen application. Leave editing to that application.
- **Keep [Copy Text](parts/copytext-cpp.md) on demand.** OCR, pinning, color and code reading
  turn a selection into usable content. Check missing recognition support and cancellation.
  Avoid a background capture service or an additional screenshot library.
- **Keep [settings and profiles](parts/kcm-cpp.md) consistent.** Verify that the CLI and
  System Settings use the same profile format. Compare exports, scope and restore
  results. Test old profiles and a filtered export with references to omitted workspaces.
  A preview should expose what will travel to the other machine.

### Appearance, input and hardware

- **Keep the [themes](parts/lookandfeel.md), [icons](parts/app-icons.md), cursors, fonts,
  colors, [style](parts/style-cpp.md), [window borders](parts/decoration-cpp.md) and
  [application integration](parts/compat.md).** Test light and dark modes, fractional scaling,
  large text and fallback styling after a Qt update. Prefer shared design assets to another
  per-app override. Preserve the user's choices in GTK, terminal and editor integrations.
  Keep Flatpak and Electron adjustments opt-in and check that disabling them is reversible.
- **Measure [glass, motion](parts/powerfx.md) and [wallpapers](parts/foundation.md).**
  Keep solid and reduced-motion choices. Check animation stops when requested. Compare idle
  power before changing a default. Keep video wallpaper independent of window management.
- **Maintain [tablet posture and split view](parts/kwin-tablet.md), the [home screen][home],
  [pen](parts/pen.md) and [keyboard](parts/keyboard.md).** Test rotation, split and swap,
  long press, typing and the return to laptop mode. Test Full [swipe navigation][nav],
  split-pair cards and pen scrolling separately. Retain keyboard and pointer alternatives.
- **Keep [charge limits](parts/charge-limit.md) hardware-aware.** Check a supported battery,
  an unsupported controller and resume. Avoid advertising a capability the machine lacks.
  Preserve accessible contrast and [text scaling](parts/text-scale.md) across posture changes.

### Login, updates and recovery

- **Preserve [setup](parts/device.md), backups, status, [login checks](parts/gate.md) and
  [recovery](user/UNINSTALL-AND-RECOVERY.md).** Verify safe fallback after a version mismatch.
  Explain the difference between restoring an account and undoing a system-wide Full install.
- **Maintain [lock](parts/lockscreen.md), [login](parts/sddm.md) and [boot](parts/plymouth.md)
  separately.** Getting back into a working desktop takes priority over appearance. Test a
  real login, keyboard navigation, scale and restoration of the previous greeter and splash.
- **Protect all [distribution channels](PACKAGING.md).** Verify dependency resolution,
  upgrade and rollback. A passing repository workflow alone cannot establish that an
  installed system works. Check a fresh Full install and the upgrade from the previous set.

## Merged work

Nine user-facing changes are in [the comparison][diff] after 0.12.0. Include these in the
proposed 0.13.0 scope. The documentation and packaging correction in [#378][p378] and the
CI changes in [#382][p382] and [#390][p390] account for the other three merges. Use these
checks on the candidate before making a release claim.

| Change | Check before release |
| --- | --- |
| [#379][p379] Workspace results | Disconnect a display. Separate app launch from placement. |
| [#380][p380] Presentation | Refuse one privacy change. Show the failure and retry it. |
| [#381][p381] Favorite outputs | Unplug a favorite. Skip it without losing the saved choice. |
| [#383][p383] Quiet Session | Pause and resume. Preserve time left and other quiet rules. |
| [#384][p384] Drag Shelf | Add files and folders. Cancel the chooser without losing items. |
| [#386][p386] Quick Look | Switch audio tracks. Report a decoder error without false success. |
| [#387][p387] Export preview | Compare chosen sections with the saved copy. Test cancellation. |
| [#388][p388] Workspace review | Retry only selected apps. Leave other windows alone. |
| [#389][p389] Clipboard | Reveal once during Presentation. Reopen and verify it is covered. |

## Window restoration

A development build and the [Full profile's pinned build](full-profile.md) need separate
results. Compare the candidate against 0.12.0 with the same pin, then isolate any difference
between the Plasma Fusion scripts and [the fork][fork]. Use a disposable session first.

1. Start with three Wayland windows at known positions. Use Master/Stack on the primary
   display. Disconnect and reconnect a second display twice. Repeat with scale and resolution
   changes and a pending layout. Check membership and geometry on the unchanged display.
   Tile Workspace toggles the [per-desktop layout](parts/kwin.md#independent-workspace-layouts)
   on the current Full pin. Test the temporary session separately on a backend without
   `applyWorkspaceLayout`. Distinguish a session ending by design from old floating positions
   being replayed over an active layout.
2. Reset the window to a custom tile before each Meta+Arrow direction. Compare Stock and
   Full on the same Plasma series with matching Snap settings. Check the native KWin
   shortcut separately from Fusion's [directional actions](parts/kwin.md). Record the
   client type, entry method and position after each press.
3. From a fresh Master/Stack layout, enter and leave fullscreen. In a separate run change
   title-bar height. Check for overlap, lost membership and lost master role in each case.
   Leave tiling and compare the restored floating position with the last position the user set.

Keep a reproduction, affected revisions and regression test per failure. Recheck the
[existing blocked cases](DEFERRED.md) before attributing a failure to the new work.

## Machine checks

Record the profile, distribution, Plasma, Qt, running KWin, hardware, display arrangement
and before/after result. Repeat with the same configuration and workloads. Keep personal
logs private. Report a skipped check as unverified and limit support claims accordingly.

| Area | What merits a fix |
| --- | --- |
| Displays and GPU | Windows become unreachable, overlap or change scale after docking or wake. |
| Sleep and power | Resume loses the chosen output, charge limit or quiet state. |
| Convertible | Physical touch, stylus, split-pair focus or rotation fails after a posture change. |
| Accessibility | Keyboard focus is lost, text clips or reduced motion is ignored. |
| Updates | A package mismatch breaks login, fallback, settings restore or return to Stock. |

Use the [performance tests](../tools/tests/perf/) and their existing budgets. Before changing
the glass default, compare overnight idle power on battery with blur on and off using the
[power comparison](../tools/device/power-ab.sh). Keep panel brightness, radios, power profile,
thermal conditions and workload comparable. Repeat noisy runs and report the range. A single
machine cannot settle a default for every GPU.

## Remaining proposals

None of these ideas has a release slot. Each entry gives a reason to wait and a way
to reassess the task. The [feature decision](ROADMAP.md#when-to-add-a-feature) still applies.

### Window management

- **Hold Scrolling tiling.** A horizontal strip could help people who need several wide
  windows in reach. It adds focus, movement and display restoration rules to the compositor.
  First document a task that Columns, zoom and workspaces cannot handle. Require existing
  layouts to pass the restoration cases before considering a Full-only prototype.
- **Hold tabs that mix applications.** A group changes what focus, close and restore mean.
  Revisit only if people still need mixed groups after a mature Scrolling layout has been
  evaluated. There is no commitment to build either feature.
- **Hold separate wallpapers per virtual desktop.** Changing the background might distinguish
  workspaces but adds state across outputs. First show where existing workspace cues fail
  and how the association would survive a reconnect.
- **Keep the current adaptive tiling controls.** Consider one additional control only when
  someone can describe a task that fails in a specific mode and a way to undo the change.

In particular, distinguish the [temporary tiling session](parts/kwin.md#deliberately-deferred)
from independent workspace layouts. Full already offers per-desktop layouts, promotion to
master and drag-to-swap in the appropriate modes. For temporary sessions, leave anchor
promotion and swap, a full-width or multiple masters, rejoining, Dwindle ratios, draggable
dividers, simultaneous sessions and persistence outside the release plan. Keep automatic
suggestions, extra rules, a separate settings page or package and broader native ownership
out as well. A stable window must remain reachable through cancel, restore and monitor loss.
The [engineering queue](DEFERRED.md) describes the required design and tests. Full automatic
tiling stays Wayland-only.

### Tablet, desktop and devices

- **Take Ctrl, Alt and space-bar cursor movement upstream first.** The [keyboard][keyboard]
  already adds Esc, Tab and arrows. Reproduce a blocked typing task with a tablet user and
  test it with KDE's keyboard before considering more local input handling.
- **Take three-finger trackpad dragging upstream first.** Revisit a reported dragging barrier
  with KWin and libinput. Check conflicts with existing navigation gestures.
- **Hold the pen hover dot.** A persistent overlay adds rendering work. If someone cannot
  target controls reliably, compare precision and power on the affected hardware.
- **Hold home screen folders.** Another navigation level adds touch and keyboard steps.
  Reconsider when pinned apps outgrow a page and a user finds a common task harder via search.
- **Hold widget stacks.** Hidden cards complicate focus and discovery. First establish that
  users need more cards in one space and can switch them by touch and keyboard.
- **Keep offline dictation and live captions external.** Avoid bundling speech models or
  starting a listener. A reported accessibility gap can justify optional integration. Check
  local processing and consent. Dictation also needs supported Wayland text entry through
  `input-method-v2` or `libei`.
- **Hold DDC/CI contrast and monitor input switching.** Competing for monitor access can
  interfere with PowerDevil. Revisit a reported need when a supported interface works
  across reconnects without competing I²C access.

A blocker disappearing is a reason to reassess the task. It is never a reason to install a
new service or enable a new control by default.

[plan]: ROADMAP.md#planned
[diff]: https://github.com/archledger/plasma-fusion/compare/v0.12.0...39a8ba12ae15
[issues]: https://github.com/archledger/plasma-fusion/issues?q=is%3Aissue+created%3A%3C2026-12-23
[welcome]: https://github.com/archledger/plasma-fusion/discussions/334
[kde]: https://kde.org/plasma-desktop/
[fork]: https://github.com/archledger/kwin/commit/f3fcfcdcd564d09de9ae29efb39fdf152c067add
[privacy]: user/FAQ.md#what-do-the-privacy-tiles-cover
[home]: parts/desktop.md
[nav]: parts/navigation-cpp.md
[keyboard]: parts/keyboard.md
[i158]: https://github.com/archledger/plasma-fusion/issues/158
[i258]: https://github.com/archledger/plasma-fusion/issues/258
[i259]: https://github.com/archledger/plasma-fusion/issues/259
[i324]: https://github.com/archledger/plasma-fusion/issues/324
[i331]: https://github.com/archledger/plasma-fusion/issues/331
[p378]: https://github.com/archledger/plasma-fusion/pull/378
[p379]: https://github.com/archledger/plasma-fusion/pull/379
[p380]: https://github.com/archledger/plasma-fusion/pull/380
[p381]: https://github.com/archledger/plasma-fusion/pull/381
[p382]: https://github.com/archledger/plasma-fusion/pull/382
[p383]: https://github.com/archledger/plasma-fusion/pull/383
[p384]: https://github.com/archledger/plasma-fusion/pull/384
[p386]: https://github.com/archledger/plasma-fusion/pull/386
[p387]: https://github.com/archledger/plasma-fusion/pull/387
[p388]: https://github.com/archledger/plasma-fusion/pull/388
[p389]: https://github.com/archledger/plasma-fusion/pull/389
[p390]: https://github.com/archledger/plasma-fusion/pull/390
