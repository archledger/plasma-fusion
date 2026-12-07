<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Luxury UI, UX, and Motion Stage 1 Implementation Plan

**Goal:** Upgrade Plasma Fusion's motion tokens, design boards, `plasma-style` SVGs, `decoration-cpp` window chrome, and shell plasmoids with directional top-edge specular rims, dual-layer ambient plus contact shadows, luminous Light-mode tiles, `SemiBold` window titles, tabular numerals, and calibrated cubic-Bezier choreography.

**Architecture:** All visual tokens live in the design boards (`design/boards/*.dc.html`), which drive deterministic asset generation in `generators/plasma-style/` and matching QML/C++ implementations in `packages/common/`, `packages/decoration-cpp/`, and `packages/plasmoids/`. `packages/common/Motion.qml` defines canonical cubic-Bezier curve tokens distributed automatically by `tools/build-lib/shared-qml.sh`, while `packages/decoration-cpp/` matches the same curves and renders dual-layer shadows and active top-rim lighting in C++. Stage 1 ships cleanly on its own without modifying `widgetStyle` defaults.

**Tech Stack:** Python 3 (Pillow, PySide6 offscreen QML/Test), QML / Qt Quick 6.11+, C++20 / CMake / KDecoration3, KDE Frameworks 6.31+, `design/render/render.py`, `tools/checks/`.

**Spec:** [Plasma Fusion Luxury UI & UX Staged Design](../specs/2026-12-05-luxury-ui-ux-design.md).

## Global Constraints

- Design boards (`design/boards/*.dc.html`) remain visual truth; verify all changes with `design/render/render.py --check` and `packages/color-schemes/check_contrast.py`.
- Minimum WCAG AA contrast `>= 4.5:1` for normal text and `>= 3.0:1` for large text and focus/UI elements across Dark, Light, `HighContrast`, and all `Effects/Glass` tiers (`Full`, `Reduced`, `Solid`), including gradient endpoints `#3271DF -> #2864CC` and `#D3424A -> #BA3038`.
- Strictly honor `AnimationDurationFactor=0` (instant `0 ms` snap, zero running loops) and `tools/checks/motion-lint.sh` (never use `SpringAnimation`, never use literal durations, never add infinite loops, never introduce `FrameAnimation` in dock hover).
- Never edit copied `Motion.qml` files inside plasmoids; edit `packages/common/Motion.qml` and let `tools/build-lib/shared-qml.sh` sync consumers.
- Every behavior change updates its `docs/parts/<part>.md` page and arrives with a test that fails before the fix; every commit is GPG-signed (`git commit -S -s`) with sole trailer `Signed-off-by: Wisbendji Fimerlus <archledger236@gmail.com>` and zero `U+2014` em dashes.

## Review Focus

- **Sunlit Dusk Ridge Light-mode legibility:** Text and secondary labels on Light-mode Quick Settings tiles, popups, and top bar over `#eef2fa`, `#5a7fd6`, and `#f2a65a` under `Glass=Full` must stay `>= 4.5:1` (pinned in Task 2 and Task 5 contrast/offscreen checks).
- **Reduced-motion page switching deadlock:** When `AnimationDurationFactor=0` (`motion.reduced === true`), `PopupContent.qml` slide/opacity transitions must snap cleanly so incoming pages become visible (`opacity === 1`, `visible === true`, `x === 0`) and outgoing pages hide without getting stuck mid-fade (pinned in Task 5 `pages_test.py`).
- **Custom user accent luminance clamping:** Primary vertical shading derived from a user's bright custom accent must keep white/selection text `>= 4.5:1` by clamping lightness or falling back cleanly to a flat fill (pinned in Task 5 & Task 3 palette checks).
- **Flush maximized/tiled decoration rim suppression:** Top-edge specular rim in `packages/decoration-cpp` must fade with `m_activeProgress` when inactive and be suppressed on maximized or tiled edges flush against screen edges or adjacent tiles (pinned in Task 4 CTest cases).
- **Dock hover idle wakeup invariance:** Upgrading dock zoom/bounce curves must keep `Qt.callLater` event-driven hover updates intact with zero `FrameAnimation` wakeups and pass `tools/tests/perf/` `sweep_panel_resizes` and `popup_render_p95_ms` budgets (pinned in Task 6).

---

### Task 1: Canonical Motion Tokens (`packages/common/Motion.qml`) and Shared Sync Check

**Files:**
- Modify: `packages/common/Motion.qml`
- Modify: `docs/parts/shared-blocks.md`
- Test: `packages/common/tests/motion_tokens_test.py` (new offscreen PySide6 QML test)

**Interfaces:**
- Produces on `packages/common/Motion.qml`:
  - `readonly property int bezierEasing` (`Easing.Bezier`)
  - `readonly property var standardCurve` (`[0.22, 1.0, 0.36, 1.0, 1, 1]`)
  - `readonly property var emphasizedCurve` (`[0.16, 1.0, 0.30, 1.0, 1, 1]`)
  - `readonly property var exitCurve` (`[0.40, 0.0, 1.0, 1.0, 1, 1]`)
  - `readonly property var tactileCurve` (`[0.25, 0.9, 0.35, 1.0, 1, 1]`)
  - Updates `decelerate` to `[0.16, 1.0, 0.30, 1.0, 1, 1]` while preserving `standardEasing`, `exitEasing`, and all existing duration properties.

- [ ] **Step 1: Write the failing motion tokens test**
  Create `packages/common/tests/motion_tokens_test.py` loading `packages/common/Motion.qml` offscreen with `PySide6.QtQml` to assert `bezierEasing === Easing.Bezier`, 6-element spline arrays (`standardCurve`, `emphasizedCurve`, `exitCurve`, `tactileCurve`, `decelerate`), preserved `standardEasing`/`exitEasing`, and `0 ms` snap when `Kirigami.Units.longDuration === 1`.
- [ ] **Step 2: Run the test to confirm it fails before the change**
  Run: `QT_QPA_PLATFORM=offscreen python3 packages/common/tests/motion_tokens_test.py`
  Expected: FAIL (`undefined` curve properties / old `decelerate` values).
- [ ] **Step 3: Implement curve tokens in `packages/common/Motion.qml` and document in `docs/parts/shared-blocks.md`**
  Add the four 6-value cubic-Bezier curve tokens and `bezierEasing`, update `decelerate`, update `docs/parts/shared-blocks.md`, and run `tools/build.sh` sync check to verify copies stay identical.
- [ ] **Step 4: Run motion test and lints**
  Run: `QT_QPA_PLATFORM=offscreen python3 packages/common/tests/motion_tokens_test.py && bash tools/checks/motion-lint.sh packages/common`
  Expected: PASS with `0` lint findings.
- [ ] **Step 5: Commit**
  ```bash
  git add packages/common/Motion.qml packages/common/tests/motion_tokens_test.py docs/parts/shared-blocks.md
  git commit -S -s -m "common: add cubic-Bezier motion curve tokens to Motion.qml"
  ```

---

### Task 2: Design Boards and Contrast-Locked Luxury Visual Tokens

**Files:**
- Modify: `design/boards/Colors.dc.html`, `Controls.dc.html`, `Windows.dc.html`, `Main.dc.html`, `MainLight.dc.html`, `Popups.dc.html`, `PopupsLight.dc.html`, `QuickSettings.dc.html`, `QuickSettingsLight.dc.html`, `Launcher.dc.html`, `LauncherLight.dc.html`, `Island.dc.html`, `LiveChips.dc.html`
- Update: regenerated `design/previews/*.webp`
- Modify: `docs/parts/boards.md` (if board token rules are expanded)
- Test: `packages/color-schemes/check_contrast.py`

**Interfaces:**
- Produces pinned visual tokens documented in spec `§6.1`:
  - Directional top specular rims (`0.22 / 0.18 / 0.14` Dark; `0.92 / 0.84 / 0.75` Light).
  - Dual ambient + contact shadows (`dy: 18..22, blur: 44..48` + `dy: 3..4, blur: 10..12`).
  - Contrast-verified vertical button gradients (`#3271DF -> #2864CC` primary, `#D3424A -> #BA3038` destructive) and Light-mode luminous white-glass tile fills (`#FFFFFF -> #F1F4F9` / `rgba(255,255,255,0.94 -> 0.88)`).
  - Window title `600` (`SemiBold`) in `Windows.dc.html`, `Main.dc.html`, `MainLight.dc.html`.

- [ ] **Step 1: Verify contrast compliance of proposed stop tokens in `packages/color-schemes/check_contrast.py`**
  Extend `check_contrast.py` with assertions for `#3271DF`, `#2864CC`, `#D3424A`, `#BA3038`, Light-mode elevated tile `#F4F6FC` vs `#454D63` muted text, and Light-mode frosted text over sunlit wallpaper bands; run before board edits if checks are missing and confirm assertions fail/pass cleanly.
- [ ] **Step 2: Update the 13 core `.dc.html` design boards with Stage 1 luxury tokens**
  Apply top-edge specular rims, dual-layer box shadows, vertical control shading, luminous Light-mode tiles, `SemiBold` 600 window titles, and tabular numeral rules across the listed boards.
- [ ] **Step 3: Re-render previews and verify pixel fidelity + contrast**
  Run:
  ```bash
  python3 design/render/render.py Colors.dc.html Controls.dc.html Windows.dc.html Main.dc.html MainLight.dc.html Popups.dc.html PopupsLight.dc.html QuickSettings.dc.html QuickSettingsLight.dc.html Launcher.dc.html LauncherLight.dc.html Island.dc.html LiveChips.dc.html
  python3 design/render/render.py --check
  python3 packages/color-schemes/check_contrast.py
  python3 design/render/tests/render_test.py
  CHROME=chromium python3 design/render/tests/runtime_test.py
  ```
  Expected: `render.py --check` exits `0` across all boards; `check_contrast.py` passes all AA ratios.
- [ ] **Step 4: Commit updated boards and previews**
  ```bash
  git add design/boards/ design/previews/ packages/color-schemes/check_contrast.py docs/parts/boards.md
  git commit -S -s -m "design: update boards with luxury specular rims, dual shadows, and SemiBold titles"
  ```

---

### Task 3: Plasma Style Generator (`generators/plasma-style/svgkit.py` & `gen_plasma_style.py`)

**Files:**
- Modify: `generators/plasma-style/svgkit.py`
- Modify: `generators/plasma-style/gen_plasma_style.py`
- Modify: `docs/parts/plasma-style.md`
- Test: `generators/plasma-style/tests/test_luxury_surfaces.py` (new unit test) + existing `test_intrinsic_size.py`, `validate.py`, `coverage.py`

**Interfaces:**
- Produces on `svgkit.py`:
  - `TopRim(inset: float, width: float, paint: object)` primitive painting directional top-edge highlight (`topleft`, `top`, `topright` nine-slice cells only, zero bleed into side/bottom edges).
  - `LinearFill(inset: float, top_paint: object, bottom_paint: object)` emitting deterministic `<linearGradient id="...">` definitions in `Doc`.
  - Extended `shadow_tiles(..., layers=...)` compositing ambient + contact Pillow shadow passes cleanly before cropping `shadow-*` tiles.
- Maps `Glass`: `(Full, Reduced) -> translucent/`, root no-blur fallback, `Solid -> solid/` (panels under `Reduced` already resolve to `solid/` via `kcm-cpp`).

- [ ] **Step 1: Write failing generator tests in `generators/plasma-style/tests/test_luxury_surfaces.py`**
  Assert: `TopRim` adds top-cell highlight elements without adding highlight paths to `bottomleft`/`bottom`/`bottomright`; multi-layer `shadow_tiles` outputs measurably stronger contact row luminance directly beneath the frame than single-layer ambient-only shadows; two generator runs produce byte-identical SHA-256 outputs.
- [ ] **Step 2: Run test to verify it fails**
  Run: `python3 generators/plasma-style/tests/test_luxury_surfaces.py`
  Expected: FAIL (`ImportError` / missing `TopRim` & multi-layer `shadow_tiles`).
- [ ] **Step 3: Implement `TopRim`, `LinearFill`, and multi-layer `shadow_tiles` in `svgkit.py` and wire luxury tokens in `gen_plasma_style.py`**
  Ensure high-contrast / `solid/` variants remain sharp (`>= 4.5:1`) and intrinsic sizes remain bounded (`test_intrinsic_size.py`); update `docs/parts/plasma-style.md`.
- [ ] **Step 4: Run all `plasma-style` suites and determinism check**
  Run:
  ```bash
  python3 generators/plasma-style/tests/test_luxury_surfaces.py
  QT_QPA_PLATFORM=offscreen python3 generators/plasma-style/tests/test_intrinsic_size.py
  python3 generators/plasma-style/tests/validate.py
  python3 generators/plasma-style/tests/coverage.py
  ```
  Expected: all pass cleanly.
- [ ] **Step 5: Commit**
  ```bash
  git add generators/plasma-style/ docs/parts/plasma-style.md
  git commit -S -s -m "plasma-style: add directional top rims, dual shadows, and button shading"
  ```

---

### Task 4: Window Decoration (`packages/decoration-cpp`) and `SemiBold` Title Default

**Files:**
- Modify: `packages/decoration-cpp/src/shadow.h`, `packages/decoration-cpp/src/shadow.cpp`
- Modify: `packages/decoration-cpp/src/decoration.h`, `packages/decoration-cpp/src/decoration.cpp`
- Modify: `packages/decoration-cpp/src/button.cpp`, `packages/decoration-cpp/src/colors.cpp`
- Modify: `tools/device/fusion-config.sh` (`TITLE_FONT` weight `800 -> 600` preserving `FontsAndCursor=done`), `docs/parts/foundation.md`, `docs/parts/decoration-cpp.md`
- Modify/Test: `packages/decoration-cpp/tests/preview.cpp`, `packages/decoration-cpp/tests/vsession/*.sh`

**Interfaces:**
- `PlasmaFusion::ShadowParams` in `shadow.h`: adds `int contactBlur`, `int contactDy`, `qreal contactOpacity`, included in `ShadowParams::key()` so active vs inactive and single vs dual cache keys never collide.
- `PlasmaFusion::Decoration`: calibrated cubic-Bezier `QEasingCurve` (`addCubicBezierSegment(QPointF(0.22, 1.0), QPointF(0.36, 1.0), QPointF(1.0, 1.0))`) in `makeAnimation()` and `Button::animateTo()`.

- [ ] **Step 1: Add failing CTest assertions in `packages/decoration-cpp/tests/preview.cpp`**
  Add tests verifying: `ShadowParams::key()` changes when contact shadow params change and `renderShadow` renders distinct dual-layer contact band pixels beneath floating windows; active floating window paints top-edge specular hairline pixels (`rgba` higher at `y == outline`) that fade on inactive and disappear on maximized/flush tiled edges; `makeAnimation` / `Button` curve evaluates faster early progress than `OutCubic` (`t = 0.25` -> `> 0.65`) and snaps at `AnimationDurationFactor=0`.
- [ ] **Step 2: Build and run `ctest` to confirm new tests fail**
  Run: `cmake -B _build/deco-test packages/decoration-cpp && cmake --build _build/deco-test && ctest --test-dir _build/deco-test --output-on-failure`
  Expected: FAIL on new assertions.
- [ ] **Step 3: Implement dual-layer shadows, active top specular rim, cubic-Bezier easing, button micro-shading, and `SemiBold` (600) default `TITLE_FONT`**
  Update `shadow.{h,cpp}`, `decoration.{h,cpp}`, `button.cpp`, `colors.cpp`, `tools/device/fusion-config.sh`, vsession seeds (`800 -> 600`), and `docs/parts/{decoration-cpp,foundation}.md`.
- [ ] **Step 4: Run `decoration-cpp` CTest and preview render verification**
  Run: `cmake --build _build/deco-test && ctest --test-dir _build/deco-test --output-on-failure && bash packages/decoration-cpp/tools/run-preview.sh`
  Expected: all CTests PASS cleanly with zero compiler warnings.
- [ ] **Step 5: Commit**
  ```bash
  git add packages/decoration-cpp/ tools/device/fusion-config.sh docs/parts/decoration-cpp.md docs/parts/foundation.md
  git commit -S -s -m "decoration-cpp: add dual-layer shadows, top specular rim, SemiBold titles, and Bezier transitions"
  ```

---

### Task 5: Quick Settings and Desktop Cards Luxury Surfaces + Choreography

**Files:**
- Modify: `packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/components/{FusionPalette.qml,Tile.qml,TextButton.qml,IconButton.qml,FusionSwitch.qml,SheetSwitch.qml,FusionSlider.qml}`
- Modify: `packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/{PopupContent.qml,NotificationCard.qml,TopBar.qml}`
- Modify: `packages/plasmoids/org.plasmafusion.weathercard/contents/ui/{CardPalette.qml,main.qml}`, `calendarcard/contents/ui/{CardPalette.qml,main.qml}`, `systemcard/contents/ui/{CardPalette.qml,main.qml}` (keep identical shared `CardPalette.qml` across all three cards)
- Modify: `docs/parts/shell-quicksettings.md`, `docs/parts/desktop-cards.md`
- Test: `packages/plasmoids/org.plasmafusion.quicksettings/tests/pages_test.py`, `packages/plasmoids/org.plasmafusion.quicksettings/tests/luxury_motion_test.py` (new offscreen test)

**Interfaces:**
- `FusionPalette.qml`: adds `rimColor(alpha)`, `tileRestBrush` / Light-mode elevated white surface tokens (`>= 4.5:1` contrast with `mutedText`), and safe luminance-clamped primary gradient stops when a user picks a custom accent.
- `PopupContent.qml`: directional horizontal `Translate` (`+-14 px`) + opacity transitions driven by `pal.motion.emphasizedCurve` / `exitCurve`, preserving pre-kept `clipboardPage` `Loader` and snapping cleanly (`x === 0`, `opacity === 1`) when `pal.motion.reduced`.
- `FusionSwitch.qml`: circular thumb stretches `+4 px` horizontally while `control.down || area.pressed`, snapping back to circular width on release via `pal.motion.tactileCurve` / `standardCurve`.
- `SheetSwitch.qml`: subtle segmented hover and `scale: 0.97` press compression (`pal.motion.pressScale`, `tactileCurve`).

- [ ] **Step 1: Write failing QML offscreen tests in `luxury_motion_test.py` and extend `pages_test.py`**
  Verify: Light-mode resting `Tile` luminance exceeds flat `#E6E9F1` while preserving `>= 4.5:1` contrast; `FusionSwitch` thumb expands width when pressed (`> height`) and returns to circle on toggle; `PopupContent` page push applies non-zero horizontal `Translate` during `motion.animate` and settles to `x === 0, opacity === 1, visible === true` immediately when `Kirigami.Units.longDuration === 1` (`reduced`); tabular numerals enabled on percentage/metric labels.
- [ ] **Step 2: Stage Quick Settings & run test to confirm failure**
  Run: `bash tools/build.sh quicksettings && QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/luxury_motion_test.py stage/home`
  Expected: FAIL.
- [ ] **Step 3: Implement Quick Settings and desktop cards luxury surfaces, contrast-clamped accent shading, and choreography**
  Ensure identical shared `CardPalette.qml` across `weathercard`, `calendarcard`, and `systemcard`; update `docs/parts/shell-quicksettings.md` and `docs/parts/desktop-cards.md`.
- [ ] **Step 4: Rebuild stage, run lints and offscreen Quick Settings suites**
  Run:
  ```bash
  PF_LINTS=fail bash tools/build.sh quicksettings weathercard calendarcard systemcard
  QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/pages_test.py stage/home
  QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/luxury_motion_test.py stage/home
  python3 packages/common/tests/backdrop_glass_test.py packages/plasmoids/org.plasmafusion.quicksettings packages/plasmoids/org.plasmafusion.systemcard
  ```
  Expected: PASS with `0` lint findings.
- [ ] **Step 5: Commit**
  ```bash
  git add packages/plasmoids/org.plasmafusion.quicksettings/ packages/plasmoids/org.plasmafusion.{weathercard,calendarcard,systemcard}/ docs/parts/shell-quicksettings.md docs/parts/desktop-cards.md
  git commit -S -s -m "quicksettings,cards: add luminous Light surfaces, switch stretch, and directional page transitions"
  ```

---

### Task 6: Launcher, Dock, Top Bar, Dynamic Island, and Shared Shadow Choreography

**Files:**
- Modify: `packages/plasmoids/org.plasmafusion.launcher/contents/ui/{LauncherWindow.qml,LauncherCard.qml,AppTile.qml,Chip.qml,FusionColors.qml}`
- Modify: `packages/plasmoids/org.plasmafusion.dock/contents/ui/{main.qml,TaskItem.qml,DockButton.qml,DockPalette.qml}`
- Modify: `packages/plasmoids/org.plasmafusion.clockpill/contents/ui/{main.qml,WorkspaceDots.qml,LayoutMenu.qml}`
- Modify: `packages/plasmoids/org.plasmafusion.appname/contents/ui/main.qml`, `packages/plasmoids/org.plasmafusion.livechips/contents/ui/Island.qml`, `packages/plasmoids/org.plasmafusion.meters/contents/ui/main.qml`, `packages/plasmoids/org.plasmafusion.pen/contents/ui/PenTile.qml`
- Modify: `packages/common/FusionShadow.qml`, `docs/parts/shell-{launcher,dock,topbar,livechips,meters}.md`, `docs/parts/shared-blocks.md`
- Test: `packages/plasmoids/org.plasmafusion.launcher/tests/{opening_test.py,views_test.py}`, `packages/plasmoids/org.plasmafusion.livechips/tests/chips_qml_test.py`, `packages/plasmoids/org.plasmafusion.dock/tests/task_motion_test.py` (new offscreen test)

**Interfaces:**
- `LauncherWindow.qml` & `LauncherCard.qml`: retain `StandardBackground`, `hideOnWindowDeactivate: true`, and synchronous `close()`; animate `LauncherWindow.opacity` (`0 -> 1`) + unclipped `LauncherCard` content reveal (`+8 px` vertical `Translate` + opacity over `motion.toggle` `150 ms`, `motion.emphasizedCurve`), staying inside `300 ms` `launcher_settled_ms` budget; view switches slide `8 px` via `standardCurve`; `AppTile` / `Chip` press at `scale: 0.95`.
- `TaskItem.qml`: `demandsAttention` uses weighted `emphasizedCurve` lift + `standardCurve` gravity settle (replacing `Easing.OutBounce`); `isStartup` uses matching weighted lift capped at `motion.loops(Math.min(2, task.pulseCycles))` (`0` on critical battery or `motion.reduced`); dock hover keeps `Qt.callLater` with zero `FrameAnimation`.

- [ ] **Step 1: Write failing tests (`task_motion_test.py` and additions to `views_test.py`, `chips_qml_test.py`)**
  Assert: `TaskItem.qml` contains zero `Easing.OutBounce`, caps `isStartup` launch lift at `Math.min(2, pulseCycles)` and disables at `pulseCycles === 0` or `reduced`, keeps `demandsAttention` lift active when `motion.animate`; `LauncherWindow.qml` preserves synchronous `visible = false` on `close()` and animates open within `motion.toggle`; `WorkspaceDots` / `Island` bind `standardCurve` / `emphasizedCurve` / `exitCurve`.
- [ ] **Step 2: Run tests to confirm failure**
  Run: `bash tools/build.sh dock launcher livechips && QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 packages/plasmoids/org.plasmafusion.dock/tests/task_motion_test.py stage/home`
  Expected: FAIL.
- [ ] **Step 3: Implement Launcher, Dock, Top Bar (`clockpill`, `appname`), `livechips/Island`, `meters`, `pen`, and `FusionShadow` upgrades**
  Ensure all live numbers (`clockpill`, `meters`, `livechips`, `appname`) use `Font.TabularFigures`; update affected `docs/parts/*.md`.
- [ ] **Step 4: Run all affected offscreen tests, `motion-lint.sh`, and `shared-qml` checks**
  Run:
  ```bash
  PF_LINTS=fail bash tools/build.sh
  QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 packages/plasmoids/org.plasmafusion.launcher/tests/opening_test.py
  QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 packages/plasmoids/org.plasmafusion.launcher/tests/views_test.py
  QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 packages/plasmoids/org.plasmafusion.livechips/tests/chips_qml_test.py stage/home
  QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 packages/plasmoids/org.plasmafusion.dock/tests/task_motion_test.py stage/home
  node --test packages/plasmoids/org.plasmafusion.dock/tests/*.test.js
  ```
  Expected: ALL pass cleanly with `0` lint findings.
- [ ] **Step 5: Commit**
  ```bash
  git add packages/common/FusionShadow.qml packages/plasmoids/ docs/parts/
  git commit -S -s -m "shell: add luxury rims, tabular numerals, and Bezier choreography across launcher, dock, bar, and island"
  ```

---

### Task 7: Stage 1 Integrated Build, Virtual-Session Verification, and Hygiene Sign-Off

**Files:**
- Modify only if visual/gate check exposes a gap.

- [ ] **Step 1: Run complete Stage 1 build, lints, contrast, board check, and REUSE audit**
  Run:
  ```bash
  PF_LINTS=fail bash tools/build.sh
  python3 design/render/render.py --check
  python3 packages/color-schemes/check_contrast.py
  reuse lint
  ```
  Expected: exit `0` across all checks.
- [ ] **Step 2: Run full virtual-session / perf / glass integration checks**
  Verify integrated desktop captures visually across **Fusion Dark**, **Fusion Light**, and **Full / Reduced / Solid** glass plus `AnimationDurationFactor=0` (`Reduce Motion`), and verify `launcher_settled_ms <= 300 ms` and dock idle CPU (`tools/tests/perf/`).
- [ ] **Step 3: Fix any finding with clean RED -> GREEN commit if needed, and record verification log in `docs/parts/polish.md` (if applicable) without altering unrelated behavior.**
