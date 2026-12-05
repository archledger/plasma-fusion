<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Independent workspace layouts

Floating, Master/Stack and Dwindle are desktop choices. The choice applies to existing ordinary
app windows on that desktop as well as new ones. Shell surfaces and transient dialogs keep their
normal handling. Existing user rules, desktop assignments and special window states still apply.

## Tiling and overflow

Dwindle has one binary split tree in each tiled work area, with one window per leaf and no
permanent master. The first window fills the area. A new window splits the focused tiled leaf,
preferably in half, side by side when the leaf is wider than tall and top/bottom otherwise.
Closing a window collapses its parent onto the surviving sibling. Ordinary layout changes can
recalculate split directions from the current aspect ratios.

Use the preferred split if it fits. Adjust its ratio, try the other axis, then try giving the
focused subtree room from its nearest feasible ancestor. Check each affected frame against its
effective minimum including decoration and gaps. Bound the attempt to the focused branch; keep
the existing membership and order. A failed attempt must leave the source tree intact.

Only an incoming window may overflow to a different desktop automatically. Choose one existing,
empty Dwindle desktop on the same output where it fits alone, respecting explicit placement
rules. Follow it only if the launch is entitled to foreground focus; otherwise announce its
destination with an action to switch. A new desktop requires an explicit choice. An app that
does not fit alone must not be sent repeatedly to other desktops. Do not silently float an
ordinary app, evict a tiled window, overlap tiles or change modes.

Master/Stack keeps one primary pane with a configurable width and equal rows in the secondary
column. One window fills the work area. The focused window starts as master when entering from
Floating; an explicit promotion swaps a selected peer into that position. Multiple masters and
column orientations are independent extensions.

## Switching modes

Before entering a tiled mode, plan placements for all eligible windows already on the desktop.
If they cannot all fit, keep Floating and offer a user-directed arrangement. Do not automatically
send these existing windows to other desktops. An infeasible direct tiled-mode switch likewise
keeps the current mode and geometry.

Capture each window's actual Floating frame before committing a successful entry. Preserve that
baseline across Dwindle and Master/Stack switches. Returning to Floating restores each surviving
window's exact frame, including fractional positions. Use remembered or normal placement for
windows opened while tiled, and keep restored windows visible if the original output is gone.
The accepted-geometry motion path remains optional and must not alter these rectangles, input
semantics, or the Instant setting.

## Scope

Reuse the placement provider's geometry, saved-placement protections and existing compatibility
fallbacks. The KWin 6.8.4 transient API currently owns one master; strict Dwindle must not
pretend a stack with a fixed anchor is a workspace tree. Prove the pure layout separately,
then test entry, restoration, overflow and native placement together before offering the new
mode on a backend. No live deployment or publication is part of implementation qualification.
