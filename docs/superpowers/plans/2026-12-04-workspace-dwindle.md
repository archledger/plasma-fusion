<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Independent workspace layouts implementation plan

**Goal:** Provide reversible Floating, Master/Stack and workspace-wide Dwindle choices.

**Architecture:** Keep the Dwindle tree and geometry calculations independent of KWin windows.
The placement coordinator owns window lifetimes, saved Floating frames, admission and native
dispatch. Only expose the new mode where the required placement contract is available.

**Tech stack:** JavaScript, QML, KWin 6.8.4, Node and offscreen Qt tests.

**Spec:** [Independent workspace layouts](../specs/2026-12-04-workspace-dwindle-design.md).

## Global constraints

- One ordinary window per Dwindle leaf, with no permanent master.
- Only a newly opened window may be moved automatically to an eligible empty Dwindle desktop.
- Keep a single Floating baseline across both tiled modes; leave already-open windows on their
  desktop if entry is infeasible.
- Preserve compatibility, provider authority and accepted-geometry semantics.
- Keep implementation isolated from the existing review branches and live devices.

## Review focus

- Focus on either side of the root: inserting on one side must not always split the newest leaf.
- A mixed-minimum split can need an ancestor's room even when neither axis fits locally.
- Failed admission or a stale request must not change existing membership or Floating memory.
- A newly launched window and a window displaced by output removal require different restores.
- Background overflow must not switch the desktop or take keyboard focus.

### Task 1: Pure workspace split tree

Add `packages/kwin/scripts/plasmafusion-placement/contents/ui/Dwindle.js`, its Node test and
test registration in `tools/build.d/80-kwin.sh`. Nodes are either `{id}` leaves or
`{first, second}` splits; IDs are opaque nonempty strings.

- [x] Write a focused-left insertion test: work area 1000×800, gap 8, windows A then B then C
  focused on A. Expect A `(0,0,496,396)`, C `(0,404,496,396)`, B `(504,0,496,800)`.
- [x] Run the Node test and confirm the workspace split API is absent before implementation.
- [x] Implement `insert(tree, focusedId, newId)`, `remove(tree, id)` and
  `arrange(tree, area, gap)`. Keep old trees reusable; collapse unary paths and recompute
  directions from each container.
- [x] Verify focus on either side, removal, relayout after aspect change, deterministic rounding
  and existing JavaScript/build checks.

### Task 2: Effective minimums and pure admission

Use the split tree from step 1. Extend admission to return a complete feasible layout or a
failure before any visible change.

- [x] Recreate the Zenbook 958×1166 area with 8 px gaps and decorated minimums Firefox
  501×121, Kate 553×307 and System Monitor 612×536. Starting with Firefox above Kate, the
  lower 579-pixel region cannot split either way; a feasible three-window result must use
  the parent divider. Assert all minimums, a nonoverlapping cover with gaps, and old IDs
  in order. Test impossible admission and no mutation of the old tree.
- [x] Implement `planInsertion(tree, currentCells, focusedId, newId, area, gap, minimumFor)`.
  Use the preferred axis at the leaf first, then the other axis, then bounded adjustment
  of the focused ancestor path. Reject a frame snapshot from a different work area.
- [x] Implement `planEntry(ids, focusedId, area, gap, minimumFor)` to return either a complete
  plan or `null`. Use a deterministic insertion order with the focused window first.
- [x] Run the focused and full KWin Node checks.

### Task 3: Placement lifecycle and mode switches

Use the layout planner from step 2 in `plasmafusion-placement`; use the existing top-bar request
path. In the 6.8.4 fork, `placeStackWindow()` refuses to move the anchor and checks its provider,
ownership and generation on every request. It cannot dispatch or restore a complete workspace
tree as one operation. Use a distinct backend capability for a checked placement plan with no
anchor; keep the existing Master/Stack controller for its current callers.

- [ ] In the offscreen lifecycle suite cover Floating → both layouts → Floating, direct
  Dwindle ↔ Master/Stack, focused entry, close, exact fractional restoration, infeasible
  entry, stale commit, no-op retries, and one window opened during tiling.
- [ ] Verify the native geometry path separately: propose a complete plan before dispatch,
  reject an invalid member before visible writes, bind per-window pending configures to the
  same plan revision, and preserve the committed Floating snapshots if a newer intent wins.
- [ ] Implement the coordinator and required native provider path, retaining the current
  fallback on older backends. Do not publish a new mode choice before placement succeeds.
- [ ] Verify staged QML/build, KWin affected tests and fractional VM replays.

### Task 4: Incoming overflow

- [ ] Test an eligible empty destination, no destination, minimum larger than the whole
  output, foreground vs background focus, destination becoming occupied, and late
  minimums. Confirm the source desktop and existing placements stay put on failure.
- [ ] Wire one-hop overflow and explicit recovery into the normal launch path. Recheck
  vacancy, geometry, rule and focus authority at dispatch; document the behavior in the
  KWin and top-bar part pages.
- [ ] Run staged suites, REUSE and affected lint, then repeat admission and exact restoration
  in an isolated 6.8.4 Plasma session with synthetic and mixed-minimum real apps.

### Task 5: Stress qualification

- [x] Run 1,200 seeded tree operations and 1,440 mixed-minimum admission attempts with
  landscape and portrait work areas. Check unique membership, minimum frames, bounds,
  non-overlap and unchanged input on rejection.
- [ ] With the coordinator wired, stress work-area changes and early or late frame updates
  during one persistent tiling session.
- [ ] In a private Plasma session, repeat launch/close bursts and rapid mode changes with
  delayed client commits and mixed minimums. Include rejected admissions, overflow into an
  empty desktop, and returning to Floating while previous geometry is still pending.
- [ ] Verify no lost windows, focus theft, cross-desktop drift or leaked layout ownership;
  compare each surviving original window's saved and restored frame exactly. Collect timing
  and distinguish compositor work from client settlement. Physical deployment is separate.
