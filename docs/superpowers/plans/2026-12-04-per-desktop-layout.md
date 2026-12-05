<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Per-desktop Workspace Layout Implementation Plan

> **Execution:** Use test-first development in the isolated feature worktree. Obtain
> independent review of the finished diff before publication.

**Goal:** Make Floating, Master/Stack and Dwindle a persistent choice per virtual desktop.

**Architecture:** The KWin placement script owns the saved choice and derives one live
native session from it. The prepared layout protocol carries that choice to and from the
bar; the session retains responsibility for native geometry and saved floating frames.

**Tech stack:** Qt 6 QML and JavaScript, KWin's transient tiling API, Node and PySide6 tests.

**Spec:** [Per-desktop workspace layouts](../specs/2026-12-04-per-desktop-layout-design.md).

## Global constraints

- Start from `feat/per-desktop-layout` at `8f9e0f041942a0ae8cf9cbd61f34fd1dea98f671`.
  Qualify with KWin `f35f78ccfaf54eef1361b907da74ba1dee96bc92` (`pf9003`).
- Preserve current stock and older-fork compatibility, window eligibility and float
  memory, width-shortcut settlement and fractional restoration.
- No publication against a base that lacks the required changes. No merge, release,
  or ThinkPad deployment.

## Review focus

- A stale preparation after switching desktop or losing popup focus cannot write another
  choice; request replay cannot repeat a write or admission. Task 1.
- A new compositor instance reads the same desktop ID from disk; a new ID and an invalid
  stored value default to Floating. Task 1.
- A held master configure cannot move the stack onto an unaccepted divider or turn an
  automatic rectangle into a saved float. Task 2.
- Closing the master can promote the survivor; moving the master by hand must not
  immediately tile it again. Task 2.
- An absent `desktopLayout` field retains the old action and states. A pending or stale
  named choice must never be marked confirmed. Task 3.

## Task 1: Store and report the desktop choice

**Files:** `packages/kwin/scripts/plasmafusion-placement/contents/ui/{main,LayoutProvider}.qml`,
`packages/kwin/tests/offscreen/{tiling-harness.qml,tiling_lifecycle_test.py}`.

**Interfaces:** `desktopLayout(desktopId: string): string` resolves `floating`, `master-stack`
or `dwindle`. The version-1 provider advertises `desktopLayout` only when the named desktop
mode is supported for the frame's view. `set` accepts `scope: "desktop"` with a named mode
and the existing handle. An unscoped set keeps its old schema and behavior.

- [ ] Add a provider harness case that prepares a focused popup on an empty desktop A and
  submits `dwindle`. Check `completion.result === "done"`, `desktopLayout === "dwindle"`,
  `tiled === false`, and zero native create calls. Check that switching to B returns
  `floating`, a stale A handle cannot set B, and switching back returns `dwindle`.
- [ ] Set `XDG_CONFIG_HOME` to a private home before constructing the Qt test application.
  Run a second provider process against that home: check A `dwindle`, B `floating`, and
  invalid settings defaulting to Floating. Check a fresh home returns A `floating`.
  Verify the written file, not just the value held in the first Qt process.
- [ ] Run `QT_QPA_PLATFORM=offscreen python3 packages/kwin/tests/offscreen/tiling_lifecycle_test.py`.
  Expect the new case to fail for the missing scoped set or frame field.
- [ ] Use one KWin-owned `QtCore.Settings`, `plasmafusion-layouts.ini`, category
  `DesktopLayouts`, keyed by desktop ID. Read and write only the three values, and sync
  on a changed selection. Invalidate/republish the provider's revision for a real stored
  change even when no session exists. Route the scoped set through the existing slot and
  completion checks, and include scope in its replay identity.
- [ ] Repeat the offscreen suite, including existing legacy and native capability cases.
  Expect all cases to pass.

## Task 2: Reconcile the preferred layout with native ownership

**Files:** `packages/kwin/scripts/plasmafusion-placement/contents/ui/{main.qml,Tiling.js}`,
`packages/kwin/tests/{tiling.test.js,offscreen/tiling-harness.qml,offscreen/tiling_lifecycle_test.py}`,
`docs/parts/kwin.md`.

**Interfaces:** The scoped set commits a desktop preference. Automatic admission uses
the existing tiler's `start`, adding a persistent-layout option and its chosen policy to
the still-fenced invocation. Use the existing receipt-bearing
`resizeMasterWidth(generation, window, relativeWidth, providerToken)` for live reflow.

- [ ] Add a harness run that sets a policy on an empty desktop and drives real script
  open/removal events. On the 1440-wide fixture with `MasterFraction=0.4`, assert native
  width 1440 with one eligible window and 576 with two, and assert 1440 with only one
  remaining whether the master or stack window closed. Check each excludes the panel,
  closing all keeps the choice, and selecting Floating restores captured floats exactly.
- [ ] Extend the run for a master whose configure is held while a second window opens;
  assert the stack gets no new cell before the receipt settles. Check a manual detach
  does not readmit the same window. Check a prepared set during a desktop/output switch
  leaves the user's new focus and the other desktop's choice alone.
- [ ] Run the offscreen tiler suite and confirm the new run fails for the missing native
  open/reflow behavior.
- [ ] Admit the pending eligible master using its settled ordinary floating frame and the
  writer's existing admission rules; use the configured split when an eligible stack can
  fit and a full-width tile otherwise. Reconcile on load, entering a view, eligible
  window arrival and actual master closure. Keep retries bound to the captured live
  view, preference and window; reuse the existing settle/admission events and budgets.
  A background view cannot take the one tree. When transferring it, fence the old view's
  restore against changing the new view's focus.
- [ ] Reuse native receipt and post-call settlement for full/split changes. Track the chosen
  split fraction separately so an accepted shortcut choice survives contraction to one
  window and later expansion to a split. Leave blocked or minimum-size windows floating;
  use only the existing `Tiling.layoutForSession` policies. Preserve the unbound shortcut
  guard, early notification pin and no queued Busy shortcut.
- [ ] If a master closes, wait for native teardown before selecting a survivor and use
  its saved float (or wait for that restore to settle) for new admission. Check both
  `windowRemoved` / `treeChanged` orderings. Use the existing explicit native restoration
  for user-selected Floating. Verify old manual-only session tests still pass and document
  the persistent behavior in `docs/parts/kwin.md`.
- [ ] Run the Node tiling and placement tests and the offscreen tiler suite; all must pass.

## Task 3: Display and choose the confirmed mode

**Files:** `packages/plasmoids/org.plasmafusion.clockpill/contents/ui/{LayoutState,LayoutControl,LayoutMenu,main}.qml`,
`packages/plasmoids/org.plasmafusion.clockpill/tests/{calendar_backend_test,calendar_view_test}.py`,
`docs/parts/shell-topbar.md`.

**Interfaces:** `LayoutState.mode` reflects the allowlisted `desktopLayout` when present,
and falls back to the old `tiled` flag otherwise. `LayoutState.choose(mode: string)` adds
`scope: "desktop"` only for a provider that advertised the field.

- [ ] Add backend fixtures for `desktopLayout: "dwindle"` and `tiled: false`,
  an older unscoped frame, a malformed choice, and a newer desktop revision while a
  named set is pending. Assert the displayed mode follows confirmed frames, both named
  choices can be submitted after `target: false`, and an old request cannot set a new view.
- [ ] Add view checks that Floating, Master/Stack and Dwindle have one confirmed row,
  keyboard and pointer activation submit their exact mode, and arrows, Home, End,
  Enter and Escape preserve existing menu behavior. Check translated width budgeting
  across all three labels, compact accessible name and mirroring.
- [ ] Run the staged top-bar tests against the old code. Look for failures on the
  missing named choices and confirmation.
- [ ] Use the current radio-row styling and accessibility roles. Bind the checked state
  and pill text to the confirmed mode, with a reserved width for the widest translated
  label. Preserve the legacy two-row menu and target gating on legacy frames; update
  `docs/parts/shell-topbar.md`.
- [ ] Stage and rerun the named suites and existing clock width-budget test. Expect
  all cases and the build's QML lints to pass.

## Task 4: Qualify the combined feature

- [ ] Stage via `STAGE=<private-path> tools/build.sh kwin topbar`. Run
  `tools/checks/tests/run.sh`, `reuse lint`, `git diff --check`, the Node suites and
  staged offscreen suites using the commands in the two part pages. Run `ruff check`
  on modified Python tests.
- [ ] In a disposable Fedora 44 Wayland session using KWin `pf9003`, select each named
  mode in the real bar. Exercise empty desktop, distinct desktop choices, window open and
  close, restart with the same preferences, and switching while a configure is held.
  Capture exact work-area and floating-frame evidence and verify focus stays on the
  user's view. Repeat the width and Aurorae restore replays and the stock/older-fork
  compatibility controls.
- [ ] Obtain independent review of the full diff and the actual test results. Fix
  confirmed findings and rerun the affected tests. Record exact revision, evidence and
  outstanding validation in the project handoff before signing or publishing.
