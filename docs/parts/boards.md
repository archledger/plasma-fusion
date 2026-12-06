# Part: design boards and previews

The boards in `design/boards/` decide every colour, size and drawing of the theme
([`design/README.md`](../../design/README.md) shows them and routes each surface to its part page).
`design/previews/` holds one picture per board, rendered from the sources in this repository;
`design/boards/canvas.json` is the canvas index (`w`/`h` per board, `order` for rendering).

## Rendering

| Path | Purpose |
|---|---|
| `design/render/render.py` | renders the boards to `design/previews/` (headless Chrome at 2x, WebP out); `--check` renders to a scratch directory and diffs against the committed previews |
| `design/render/runtime.js` | the board template language in a plain browser (`x-dc`, `helmet`, `sc-for`, `sc-if`, `{{...}}`, `dc-import`, `DCLogic`) — the authoring canvas's runtime is not in this repository |
| `design/render/tests/render_test.py` | check mode's comparison contract (identical, close, stale, size-mismatched and missing previews), and its renders again (a board that differs once passes on the next render, one that differs every time fails after three, a missing preview at once) |
| `design/render/tests/runtime_test.py` | the board runtime in a browser: loops, conditions, imports, SVG namespaces and the failure propagation (needs Chrome, like rendering) |

    design/render/render.py                   # every board, in canvas order
    design/render/render.py NAME.dc.html ...  # only the named boards
    design/render/render.py --check           # diff fresh renders against the committed previews

Requires `google-chrome` (or `CHROME=...`) and Pillow, and no network: each board is served with
the fonts this repository bundles (`fonts/`) in place of its Google Fonts stylesheet. One browser
process owns the whole render over Chrome's remote-debugging pipe: it navigates, waits for the
runtime's `data-board-rendered` marker through `Runtime.evaluate` (a board that does not finish, or
one whose template expressions fail, or one whose picture does not match canvas.json's dimensions,
fails the run) and captures that same page, so the picture
cannot come from a page that was not validated. `--check` exits nonzero for a missing committed
preview, a size mismatch, a mean per-channel difference over 12, or a worst window mean over
20 (32 x 32 pixel windows, sliding in 16 px steps, so a small change cannot straddle every
window) - the window test catches a stale preview whose change is confined to a small area, down
to a 14 px icon. A board that does not match is rendered again, up to three times, and fails only
when no render matches; the output names the render that did (2026-10-17: the Popups board's
frosted tooltip drew its title one device pixel off in about one load in twenty, a worst window
of 25.4, with the same layout, every font face loaded, a settled frame and the same result after
a fresh raster; a stale preview differs in every render). A board change re-renders the affected
previews with this tool; `--check` over all 36 boards is the fidelity gate ([`docs/parts/icons.md`](icons.md) lists what the drawings mean).

## Luxury visual tokens (Stage 1)

The core palette (`Colors.dc.html`), control states (`Controls.dc.html`), window chrome
(`Windows.dc.html`), desktop shells (`Main*.dc.html`, `Popups*.dc.html`, `QuickSettings*.dc.html`,
`Launcher*.dc.html`), live status chips (`LiveChips.dc.html`), and hidden-bar island
(`Island.dc.html`) carry Stage 1 luxury tokens audited by `packages/color-schemes/check_contrast.py`:

- **Specular top rims and dual shadows:** dark frosted surfaces add `inset 0 1px 0 rgba(255,255,255,0.22)` with outer separation (`rgba(0,0,0,0.40)`) and dual ambient + contact shadows (`0 18px 44px rgba(0,0,0,0.48), 0 3px 10px rgba(0,0,0,0.34)`, `20px/46px` on dialogs, `22px/48px` on main cards); Light glass surfaces use `inset 0 1px 0 rgba(255,255,255,0.92)`, hairline border `rgba(20,24,39,0.13)`, and `rgba(20,24,39,0.15)` / `0.09` dual shadows.
- **Contrast-locked gradients:** primary controls use `linear-gradient(180deg, #3271DF 0%, #2864CC 100%)` (4.60:1 top, 5.55:1 bottom with `#FFFFFF`); destructive controls use `#D3424A -> #BA3038` (4.52:1 top, 5.89:1 bottom); Light elevated tiles and secondary buttons use `#FFFFFF -> #F4F6FC` / `#F1F4F9` with `#141827` primary and `#454D63` muted text (>= 4.5:1 across all Light frosted panels over Dusk Ridge sunlit bands `#eef2fa`, `#5a7fd6`, `#f2a65a`).
- **Typography and framing:** window titles use `SemiBold` (`600`), active numeric readouts enable `tabular-nums`, top bars use `1 px` `0.08` border-bottom hairlines, and Light docks lift fill opacity to `0.72`.

## Per-app tiles

`generators/icons/emit_board_tiles.py` writes the AppIcon component's table
(`design/boards/AppIcon.dc.html`) from `generators/icons/apptiles` (the 2026-10-02 per-app redesign,
[`docs/parts/icons.md`](icons.md), "Per-app tiles") and refreshes the two tablet boards, which are
plain HTML with the tile drawings embedded (they render without the component runtime):

    generators/icons/emit_board_tiles.py           # print the table, for review
    generators/icons/emit_board_tiles.py --write   # update the component and the tablet boards

The seam rule is `apptiles/kit.py`'s: a layer drawn in the tile's own base colour keeps that colour
and gains a second pass with the sheen gradient, so the sheen band continues over it without a
seam. The component draws that pass from each entry's `seams` list; the tablet boards embed the
drawings as `tile_svg()` produces them (through `art_tiles` for the board tiles, so the
calendar's month and date labels come along, and through the kit for the app tiles). `generators/icons/tests/emit_board_tiles_test.py` fails
when either falls out of sync or the seam rule regresses.

## Tests and CI

The suites run in the `build` workflow's Fedora 44 job (it installs Pillow and chromium):

    python3 design/render/tests/render_test.py             # Pillow only, no browser
    python3 generators/icons/tests/emit_board_tiles_test.py
    python3 design/render/tests/runtime_test.py            # browser-backed, CHROME=chromium

Rendering itself needs Chrome, so it runs on a developer machine rather than in CI; the two suites
above are what CI checks, and they fail when the component table or the tablet boards no longer
match the drawings they come from. A change to a board, to `design/render/` or to the emitter
arrives with re-rendered previews and a note in the pull request that
`design/render/render.py --check` passed for every board.
