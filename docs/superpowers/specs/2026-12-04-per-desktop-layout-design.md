<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Per-desktop workspace layouts

## Behavior

The top bar offers **Floating**, **Master/Stack**, and **Dwindle** for its current virtual
desktop. It names the confirmed choice even when the desktop is empty. A new desktop starts
Floating. Changing one desktop's choice leaves all other choices alone. Renaming, reordering,
switching, closing all windows, or signing in again does not change a saved choice.

On an opted-in desktop, one eligible window fills the usable work area, leaving panels visible.
Two eligible windows use a master column and a stack column. With more windows, Master/Stack
arranges the stack vertically; Fusion Dwindle recursively divides that same stack column. Back
to one window, the remaining window fills the work area again. Floating restores the saved
floating frames. Windows excluded by the existing eligibility and minimum-size rules, and
windows the user has deliberately detached by hand, are not forced into a cell.

Keep the confirmed radio rows, focus indicator, signed-off design tokens and compact width
behavior of the current control. This is a choice in the existing menu. It does not add a new
layout, a shortcut binding, or a hardware rollout.

## Approach

The agreed boundary is to store the desktop's preference separately from any live tiling
session. A preference derived from native ownership disappears with the last window. A
preference owned by a bar instance would differ between bars and could not guide KWin before
the bar appeared. The placement script can own the preference and expose it through the
existing layout provider, which already resolves each bar's desktop, activity and output.

- Store one allowlisted value per stable KWin desktop ID in a dedicated QtCore `Settings` INI
  file under `XDG_CONFIG_HOME`. Do not change window placement memory or put the policy in an
  applet's configuration. KWin writes desktop IDs to `kwinrc`; QtCore `Settings` can open a
  separate per-user file without depending on plasmashell startup. Confirm an actual restart
  with the same and a fresh private configuration home.
- Add an optional `desktopLayout` to the provider's online, capable view frame and a
  `scope: "desktop"` discriminator to the existing prepared set. Omitted scope retains the
  legacy session-local behavior. The choice comes from a verified popup and prepared handle
  and is scoped to the captured desktop. A prepared popup can set a preference with no app
  target. A captured target that subsequently departs still invalidates the preparation.
  Keep old request, revision, focus, output, activity and provider-owner checks.
- Keep the single transient native tree. Preference is desktop-wide; geometry is still
  scoped to the actual desktop, activity and output of the active session. A different view
  only takes the tree when it has an eligible window and would otherwise tile. A background
  view cannot steal ownership, and a switch must not change the user's current view or focus.
- Use the existing owned-width request to switch between a full work area and the currently
  selected split width, keeping the configured starting and alternate split widths separate
  from the single-window fill. Only lay out the stack when the accepted master frame is
  committed and requested. A held configure or Busy shortcut must preserve the divider and
  never overwrite a newer manual move. Keep the existing native admission, token and
  generation checks, and exact explicit Floating restore. Test master-close promotion only
  after the old native tree is gone and the survivor's float can be recovered. Non-close
  native detaches must not trigger immediate readmission.
- Advertise persistent layout only where the placement writer and native owned-width API
  are available. Older compatible forks retain the existing Floating/Tiled session menu;
  stock KWin still reports tiling unavailable. The existing unbound shortcuts keep their
  session-local semantics outside persistent layouts.

## Verification

Use existing provider, tiler and top-bar harnesses for regressions, then a private Wayland
desktop with the exact KWin candidate to exercise full, split, expand, Floating restore,
empty desktop, switching, and login persistence. Check the existing held-client width and
fractional Aurorae cases on that same candidate before publication.
