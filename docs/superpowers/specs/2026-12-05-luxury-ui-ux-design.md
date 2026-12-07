<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Plasma Fusion Luxury UI & UX Staged Design (Approach A)

Status: Approved (visual and motion design reviewed; ready for implementation planning).
Target baseline: `origin/main` (`4bdefb7b4951178a29d8f161ca2b5cb7ba93e972`).

## 1. Intent and the Why

Users gravitate toward macOS desktop interfaces because native apps and system surfaces feel like one coherent instrument: quiet chrome, crisp font hierarchy, subtle directional rim light reacting to overhead illumination, multi-layered ambient plus contact shadows, translucent glass that preserves readability, and tactile control shading. At the same time, desktop power users reject macOS regressions that trade readability and workflow efficiency for mobile padding bloat or low-contrast "ultra-clear" glass.

Plasma Fusion (`design/boards/`, generated themes, shell plasmoids, and `decoration-cpp`) already establishes strong architecture and WCAG AA contrast discipline (`>= 4.5:1` across `PlasmaFusionDark` and `PlasmaFusionLight`), alongside desktop capabilities macOS lacks natively (dynamic KWin tiling, snap layouts, compact Quick Look previews, and integrated copy-text). However, inspecting `main` reveals two concrete gaps holding back a luxury desktop experience:

1. **Flat surface and tile execution on Light and Dark shell chrome:** Floating glass surfaces, Quick Settings tiles (notably inactive Light-mode tiles), buttons, and menus currently rely mostly on flat solid or matte fills, uniform 1 px borders, single-layer drop shadows, and heavy `ExtraBold` (800) window titles (`packages/decoration-cpp`, `tools/device/fusion-config.sh`).
2. **Application controls fall back to stock Breeze:** Both `org.plasmafusion.dark.desktop` and `org.plasmafusion.light.desktop` (`packages/look-and-feel/.../contents/defaults`) currently set `widgetStyle=Breeze`. QtWidgets apps (Dolphin, Kate, Konsole, Okular) and Kirigami apps (`kcm-cpp`, System Settings, Discover, `quicklook-cpp`) render 4 px Breeze corners and flat Breeze controls instead of matching `design/boards/Controls.dc.html`.

This design closes both gaps in two clean, independently shippable stages (Approach A), elevating tactile craft, glass luminosity, and weighted motion choreography without sacrificing contrast, LCD readability, battery life, or desktop density.

## 2. Design Read, Dials, and Visual Guardrails

- **Design Read:** Optical-grade midnight-slate and architectural-light glass over calm, contrast-locked content surfaces, where precision top-edge rim lighting, dual-layer shadows, subtly sculpted controls, and critically-damped cubic-Bezier motion deliver quiet luxury without visual noise.
- **Experience Dials:**
  - `ENERGY: 2/5` (calm, architectural, understated hierarchy).
  - `RHYTHM: 3/5` (clear separation between floating frosted chrome, quiet opaque workspaces, and interactive controls).
  - `MOTION: 3/5` (critically-damped cubic-Bezier curves calibrated for brisk launch and silky settle; never cartoon bounce/overshoot, never `SpringAnimation` which bypasses `AnimationDurationFactor`, zero `FrameAnimation` idle wakeups, zero loops over 3 cycles, `0 ms` instant snap when `AnimationDurationFactor=0` / Reduce Motion, strictly passing `tools/checks/motion-lint.sh`).
- **Surface Dose Caps:**
  - Frosted translucency, directional top specular rims, and dual-layer shadows apply to **floating shell containers and controls** (top bar, dock, quick settings, launcher card, popups, OSD, tooltips, notifications, floating menus, and active window frames).
  - App content canvases and sidebars in Stage 2 stay calm and opaque (`PlasmaFusionDark` / `PlasmaFusionLight` view/window roles) so text, documents, and imagery lead cleanly without busy background bleed.
  - Accent fill (`#2F6FDF` default, or active user accent) stays reserved for primary actions, active tiles/switches, selected rows, and the 2 px offset focus ring.
- **Readability and Accessibility Floor:**
  - Normal text `>= 4.5:1` AA, large text and non-text UI/focus rings `>= 3.0:1` across both dark and light schemes (`packages/color-schemes/check_contrast.py`), even over worst-case Dusk Ridge wallpaper zones (sky `#eef2fa`, ridge `#5a7fd6`, sun `#f2a65a`).
  - All `kcm-cpp` `Effects/Glass` tiers (`Full`, `Reduced`, `Solid`), `PlasmaFusionHighContrast.colors` (which forces `Solid`), and `LighterOnCritical` power fallback (`packages/power`) remain first-class states.

## 3. Goals, Non-Goals, and Anti-Goals

### Goals
- **Stage 1 (Boards, Shell, Decoration, & Motion):** Upgrade core design boards, `packages/common/Motion.qml`, `generators/plasma-style`, QML shell plasmoids, and `packages/decoration-cpp` so the desktop shell achieves optical depth, directional top rim lighting, dual-layer shadows, luminous Light-mode tiles, calmer `SemiBold` window titles, tabular numerals, and calibrated weighted motion choreography.
- **Stage 2 (Real Application Controls & State Transitions):** Ship `packages/style-cpp` (`plasma-fusion-style`, a native Qt 6 `QProxyStyle` plugin over Breeze) with smooth `AnimationDurationFactor`-aware control transitions so QtWidgets and Kirigami apps render Fusion controls natively, paired with matching GTK 3 / GTK 4 CSS and transition polish in `packages/gtk/`.
- **Graceful Degradation (Design Call, `plasma-fusion-gate.sh` + `greeter-apply.sh`):** Stage 1 ships cleanly on its own before Stage 2 merges. Once Stage 2 merges, `LookAndFeel` `contents/defaults` sets `widgetStyle=PlasmaFusion` (required because `plasma-apply-lookandfeel` / "Follow sunset" / the Dark tile overwrite `~/.config/kdedefaults/kdeglobals` from `contents/defaults`). Following the exact precedent of `org.plasmafusion.decoration`: `tools/device/gate/plasma-fusion-gate.sh` verifies that `PlasmaFusion` loads on the installed Plasma/Qt build (and matches the tested package version), falling back to `Breeze` if the optional plugin is absent or unverified; `tools/system/greeter-apply.sh` probes Qt 6 `styles/` plugins before applying `$WIDGET_STYLE` to the greeter (falling back to `Breeze` if missing); and `tools/device/fusion-config.sh` + `fusion-restore.sh` probe availability and preserve/restore the user's prior `widgetStyle`.

### Non-Goals
- Changing desktop panel layout, global shortcuts, Launcher information architecture, dynamic tiling logic, or KWin snap mechanics.
- Replacing or redesigning the 407 per-app icon tiles (`packages/appicons`).
- Building a custom `KStyle`/`QCommonStyle` from scratch or forcing translucent wallpapers behind third-party Qt app sidebars.
- Adopting `qt6-kvantum` as a dependency.
- Modifying SDDM/PAM authentication flows or `plasma-login-manager` greeter architecture.

### Anti-Goals
- Copying macOS wholesale (Plasma Fusion keeps its cool midnight-slate dark / architectural-light palette, right-side default buttons with left option, snap layouts, and dynamic tiling).
- Introducing low-contrast "ultra-clear" glass that causes text ghosting over bright wallpapers or LCD whiteout in Light mode.
- Adding mobile-sized bloat padding or endless attention-seeking glow/pulse animations.
- Weakening `motion-lint.sh`, `a11y-lint.py`, `id-scope-lint.py`, `check_contrast.py`, or `design/render/render.py --check`.

## 4. Constraints and Architecture

- **Boards as Visual Source of Truth:** `design/boards/*.dc.html` define visual truth and must be re-rendered and verified with `design/render/render.py --check` after token changes. Never hand-edit generated files under `$STAGE`.
- **Target Compatibility Matrix:** Fedora 44 (Plasma 6.8.2+, KDE Frameworks 6.31+, Qt 6.11+), Plasma 6.9 forward compatibility, plus Arch Linux, Ubuntu 26.10, Debian testing, KDE neon, and NixOS (`packaging/tested-versions.txt`, `tools/tests/release-vm/`).
- **Color Scheme & Accent Integration:** Shell and C++ controls derive tint, text, and selection colors from KDE `KColorScheme` / `QPalette` rather than locking values in a Plasma style `colors` file, preserving custom user accents and light/dark automation.
- **Hygiene and Quality Gates:** REUSE compliant (`CC-BY-SA-4.0` for docs/art, `GPL-2.0-or-later` for code), deterministic builds (`tools/build.sh`), GPG-signed commits with sole DCO trailer `Signed-off-by: Wisbendji Fimerlus <archledger236@gmail.com>`, zero AI attribution in any commit/PR/code, updated `docs/parts/<part>.md` pages, and automated tests that fail without each behavior change.

## 5. Approaches Considered and Why Approach A Was Selected

Three staged designs were compared side-by-side in an interactive visual prototype across Dark/Light themes and `Full`/`Reduced`/`Solid` glass tiers:

| Approach | Summary | Trade-offs | Decision |
|---|---|---|---|
| **A: Tokenized Luxury Shell + `QProxyStyle` App Style** | Stage 1 upgrades boards, `plasma-style`, QML shell, and `decoration-cpp`; Stage 2 adds `packages/style-cpp` (`QProxyStyle("Breeze")`) + aligned GTK CSS. | High reliability across Qt/KDE upgrades; one plugin styles both QtWidgets and Kirigami (`qqc2-desktop-style`); calm opaque app sidebars; modest new C++ package. | **Selected** |
| **B: Full Standalone `KStyle` + Deep Glass & Squircles** | Approach A plus vibrant translucent app sidebars inside apps and a full custom `QCommonStyle` / `KStyle` engine. | Maximum pixel control in sidebars, but thousands of lines of fragile widget painting across third-party Qt apps and KDE releases. | Rejected (disproportionate maintenance risk) |
| **C: Luxury Shell + Generated Kvantum SVG Bridge** | Stage 1 shell upgrades plus generated Kvantum SVG theme for QtWidgets. | Faster QtWidgets skinning, but introduces `qt6-kvantum` dependency and causes visible visual drift between QtWidgets and Kirigami/QML controls. | Rejected (external dep + Kirigami drift) |

**Why Approach A:** Visual comparison confirmed that Approach A delivers the signature macOS-inspired jump in tactile luxury (directional top rim lighting, dual shadows, sculpted Light tiles, 10 px app controls, 14 px frosted menus, calmer window typography) with complete QtWidgets + Kirigami consistency and safe Breeze inheritance.

## 6. Stage 1: Material Craft, Design Boards, Desktop Shell, and Window Decoration

### 6.1 Luxury Surface Tokens and Boards

Update the visual tokens and board layouts across:
- Primary token & style boards: `design/boards/Colors.dc.html`, `design/boards/Controls.dc.html`, `design/boards/Windows.dc.html`.
- Shell boards: `design/boards/Main.dc.html`, `design/boards/MainLight.dc.html`, `design/boards/Popups.dc.html`, `design/boards/PopupsLight.dc.html`, `design/boards/QuickSettings.dc.html`, `design/boards/QuickSettingsLight.dc.html`, `design/boards/Launcher.dc.html`, `design/boards/LauncherLight.dc.html`, `design/boards/Island.dc.html`, `design/boards/LiveChips.dc.html`.

Concrete visual specifications carried by these boards:

1. **Directional Top-Edge Specular Rim Lighting:**
   - Replace uniform flat borders with an asymmetric glass bezel: an inner 1 px top highlight rim (brighter overhead sheen clipped cleanly to top corners) paired with a crisp outer occlusion hairline.
   - Dark surfaces (`Full` / `Reduced` / `Solid` scales): top rim `rgba(255,255,255,0.22)` (`0.18` Reduced, `0.14` Solid), outer occlusion `rgba(255,255,255,0.12)` (inner contrast edge) with subtle `rgba(0,0,0,0.40)` outer depth separation where shadowed.
   - Light surfaces: top rim `rgba(255,255,255,0.92)` (`0.84` Reduced, `0.75` Solid) over translucent white glass, outer occlusion `rgba(20,24,39,0.13)`.
   - Top bar (`34 px` full-width panel): bottom separation hairline only (`1 px` `rgba(255,255,255,0.08)` Dark / `rgba(20,24,39,0.08)` Light); solid mode retains clean contrast when a window maximizes or touches it.

2. **Dual-Layer Ambient + Contact Shadows:**
   - All floating containers (active windows, dock, quick settings, launcher, popups, tooltips, notifications, context menus) use a two-component shadow profile instead of a single uniform blur:
     - **Ambient layer:** wide, soft vertical diffusion (`dy: 18..22`, `blur: 44..48`, Dark `0.48`, Light `0.15`).
     - **Contact layer:** tight, crisp anchor directly beneath the bezel (`dy: 3..4`, `blur: 10..12`, Dark `0.34`, Light `0.09`).
   - Inactive windows keep a flatter, recessed shadow (`blur: 28`, `dy: 10`, lower alpha) so foreground focus reads immediately without effort.

3. **Tactile Vertical Control Shading (Contrast-Locked):**
   - **Primary action fill (default `#2F6FDF`):** subtle top-to-bottom luminance gradient `#3271DF -> #2864CC` with a 1 px inner top specular rim (`rgba(255,255,255,0.24)`). Both endpoints are contrast-verified against `#FFFFFF` (`#3271DF` = `4.60:1`, `#2864CC` = `5.55:1`, both passing WCAG AA `>= 4.5:1`). When the user picks a custom accent in System Settings, the top/bottom stops derive programmatically (`+3%` lightness capped so white/selected foreground stays `>= 4.5:1`, `-4%` lightness bottom) with fallback to flat fill if contrast headroom is tight.
   - **Destructive fill (`#C93A42`):** `#D3424A -> #BA3038` with top specular rim (`#D3424A` vs `#FFFFFF` = `4.52:1`, `#BA3038` = `5.89:1`).
   - **Secondary buttons and Light-mode Quick Settings tiles:**
     - Dark secondary / resting tile: subtle `rgba(255,255,255,0.11 -> 0.07)` gradient + 1 px top rim `rgba(255,255,255,0.16)` + subtle contact drop shadow (`0 1px 2px rgba(0,0,0,0.28)`).
     - Light secondary / resting tile: elevated luminous white-glass gradient (`#FFFFFF -> #F1F4F9` for opaque buttons, `rgba(255,255,255,0.94) -> rgba(244,246,252,0.88)` for frosted tiles) + `rgba(255,255,255,0.95)` top rim + `rgba(20,24,39,0.09)` border + `0 2px 6px rgba(20,24,39,0.08)` contact lift, replacing flat `#E6E9F1` grey blocks while maintaining `>= 4.5:1` contrast with `#141827` and `#454D63` muted text.
   - **Pressed state:** inner top shadow (`inset 0 1px 3px rgba(0,0,0,0.32)` Dark / `0.14` Light) and suppressed top specular rim so controls feel physically depressed.
   - **Focus ring:** 2 px solid accent ring (`#8AB8FF` Dark / `#2F6FDF` Light, or scheme `FocusColor`) separated by a 2 px gap matching the container background.

4. **Quiet Chrome Typography and Tabular Numerals:**
   - Step window title default (`[WM] activeFont`) from `Manrope,10.5,-1,5,800,...` (ExtraBold) down to `Manrope,10.5,-1,5,600,...` (**SemiBold**, 14 px), preserving existing user overrides guarded by `FontsAndCursor=done`.
   - Enforce tabular numerals (`font.features: {"tnum": 1}` / `font-variant-numeric: tabular-nums`) on clock time (`clockpill`), percentage readouts (`quicksettings`, `livechips`), and resource readouts (`meters`, `systemcard`) so shifting digits never jitter pill widths.

### 6.2 Plasma Style Generator (`generators/plasma-style`)

- **SVG `Effects/Glass` Tier Mapping (Design Call):** Plasma SVG themes provide `translucent/`, root (no-blur fallback), and `solid/` prefixes only (no `reduced/` SVG selector), and `packages/kcm-cpp/src/shell.cpp` handles `GlassReduced` by switching panels to `opaque` while leaving popups and cards `translucent`. Therefore, `svgkit.py` / `gen_plasma_style.py` map `(Full, Reduced) -> translucent/` and `Solid -> solid/` (while `panel-background` resolves to `solid/` / opaque under `GlassReduced`). The `Reduced` intermediate rim alpha (`0.18` Dark / `0.84` Light) applies inside the QML shell cards that track `Plasmoid.configuration.glass` (`s_glassWidgets`), rather than introducing a synthetic SVG prefix.
- **`generators/plasma-style/svgkit.py`:**
  - Add a `TopRim(inset, width, paint, cells=("topleft","top","topright"))` or directional top-highlight layer helper built from `rr_cell_path` / clipped top-edge arc geometry so specular rim highlights paint cleanly along the upper edge and upper corner arcs of nine-slice frames (`Frame`) without bleeding onto left/right bottom strokes.
  - Extend `shadow_tiles(...)` to accept multi-layer shadow specs `(dy, blur, spread, alpha)` composited via Pillow `ImageChops.lighter` or additive premultiplied alpha coverage before cropping `shadow-*` nine-slice tiles, delivering true dual-layer ambient + contact shadows across `dialogs/background`, `widgets/panel-background`, `widgets/tooltip`, and `widgets/background`.
  - Support vertical linear gradients on `Fill` layers (with deterministic `<linearGradient id="...">` emission and deduplication) for sculpted `button`, `tasks`, and toggle tracks.
- **`generators/plasma-style/gen_plasma_style.py`:**
  - Wire the Stage 1 luxury tokens into `translucent/` (full glass + specular rim + dual shadow), root (no-blur fallback), and `solid/` (high-contrast / opaque safe rim and dual shadow) selectors.
  - Keep frame intrinsic sizing, nine-slice hint prefixes, and deterministic byte-identical builds intact; keep `test_intrinsic_size.py`, `validate.py`, and `coverage.py` green.

### 6.3 Window Decoration (`packages/decoration-cpp`)

- **`packages/decoration-cpp/src/shadow.cpp` & `.h`:**
  - Extend `ShadowParams` / `renderShadow` to support a secondary contact shadow pass (`contactBlur`, `contactDy`, `contactOpacity`) composited with the primary ambient shadow Gaussian pass; update `ShadowParams::key()` so `s_cache` distinguishes profiles cleanly and preserves zero-seam destination-out cutout inside the window frame.
  - Apply distinct dual-layer shadow parameters for active vs inactive windows in `decoration.cpp` (`s_shadowActive`, `s_shadowInactive`), keeping maximized and tiled edge shadow suppression intact.
- **`packages/decoration-cpp/src/decoration.cpp` & `colors.cpp`:**
  - Paint the active directional top-edge specular hairline along the top edge and upper rounded corners of floating windows (`m_activeProgress` interpolated, disabled on maximized edges or tiled edges fused to screen/adjacent tiles where rounded outer corners are squared).
  - Honor `settings()->font()` cleanly; update default config strings and preview/vsession fixtures (`tools/device/fusion-config.sh`, `packages/decoration-cpp/tests/preview.cpp`, `packages/decoration-cpp/tests/vsession/*.sh`, `docs/parts/foundation.md`, `docs/parts/decoration-cpp.md`) from weight `800` to `600`.
- **`packages/decoration-cpp/src/button.cpp`:**
  - Refine hover and pressed states on circular title-bar buttons with subtle radial/vertical micro-shading and a crisp inner top glint on active hover (`Close` continues highlighting red only when active or hovered, matching `Windows.dc.html`).

### 6.4 QML Shell Plasmoids and Common Components

Update the QML components to consume the unified luxury rim, Light-mode tile elevation, tactile button/switch states, `Effects/Glass` tier scaling, and tabular numerals:
- **`Glass` Config Wiring vs Native `QMenu` Menus (Design Calls):**
  - Keep `Effects/Glass` QML binding scoped to the four `s_glassWidgets` (`dock`, `quicksettings`, `launcher`, `systemcard`, checked by `packages/common/tests/backdrop_glass_test.py`). The remaining seven plasmoids (`appname`, `clockpill`, `livechips`, `meters`, `weathercard`, `calendarcard`, `pen`) render inside Plasma SVG containers (`panel-background`, `dialogs/background`, `widgets/background`), which automatically switch between `translucent/` and `solid/`, so no new QML C++ watcher plugin is needed.
  - Keep `ActionMenu.qml` (`launcher`), `DockMenu.qml` (`dock`), and Quick Settings `PlasmaExtras.Menu` wrappers backed by native `QMenu` in Stage 1 rather than rewriting them into custom QML popups (avoiding duplicate submenu/grab/mnemonic regressions). Stage 1 delivers `14 px` specular-rimmed QML popups where popups are already QML (`clockpill/LayoutMenu.qml`, `kcm-cpp/DropDown.qml`); Stage 2 (`style-cpp` `PE_PanelMenu`) upgrades all `QMenu` context menus system-wide cleanly.
- **`packages/plasmoids/org.plasmafusion.quicksettings`:** `FusionPalette.qml`, `components/Tile.qml`, `components/NotificationCard.qml`, `components/TextButton.qml`, `components/IconButton.qml`, `components/FusionSlider.qml`, `components/FusionSwitch.qml`, `components/SheetSwitch.qml`, plus percentage/volume numeric labels.
- **`packages/plasmoids/org.plasmafusion.dock` & `org.plasmafusion.launcher`:** `FusionColors.qml`, `SearchBox.qml`, `Chip.qml`, `PillButton.qml`, `AppTile.qml`, `Dock` container/tile hover rim highlights (with `ActionMenu.qml` and `DockMenu.qml` remaining native `QMenu` styled in Stage 2).
- **`packages/plasmoids/org.plasmafusion.appname`, `clockpill`, `livechips`, `meters`, `weathercard`, `calendarcard`, `systemcard`, `pen`:** apply `Font.TabularFigures` on live numbers/clocks/telemetry, top specular rim accents on pills/cards (`CardPalette.qml` + `LayoutMenu.qml`), and clean Light/Dark contrast across `Full`, `Reduced`, and `Solid` glass.
- **`packages/common/FusionShadow.qml` & `shaders/fusionshadow.frag`:** ensure QML-drawn shadows align with the dual-layer ambient + contact depth profile where shell cards render their own shadow layer.

### 6.5 Motion Tokens and Shell Animation Choreography (Stage 1)

Replace abrupt linear cuts and generic `OutCubic` defaults with one shared cubic-Bezier physics vocabulary across QML and `decoration-cpp`, validated with `tools/checks/motion-lint.sh` and synced cleanly by `tools/build-lib/shared-qml.sh`:

1. **Canonical Motion Tokens (`packages/common/Motion.qml`, synced automatically into consumers; never edit copied files directly):**
   - Preserve existing duration properties (`press: 0`, `pressScale`, `hover`, `toggle`, `popupIn`, `popupOut`, `surface`, `pulse`, `max`, scaled by `Kirigami.Units.*`, evaluating to `0` when `motion.reduced`) and backwards-compatible `standardEasing` / `exitEasing`.
   - Add Qt 6 `Easing.Bezier` 6-value spline curve properties:
     - `bezierEasing: Easing.Bezier`
     - `standardCurve: [0.22, 1.0, 0.36, 1.0, 1, 1]` (crisp launch, silky settle for switches, tabs, pills, dock zoom settle, and active highlights).
     - `emphasizedCurve: [0.16, 1.0, 0.30, 1.0, 1, 1]` (weighted entrance for popups, Launcher card, Quick Settings pages, and Dynamic Island expansion; also updates `decelerate` from `[0, 0, 0, 1, 1, 1]` to `[0.16, 1.0, 0.30, 1.0, 1, 1]`).
     - `exitCurve: [0.40, 0.0, 1.0, 1.0, 1, 1]` (brisk accelerated close when dismissing popups and outgoing sheets).
     - `tactileCurve: [0.25, 0.9, 0.35, 1.0, 1, 1]` (snappy micro-interactions: hover, `pressScale`, thumb pill-stretch, focus halo entry).

2. **Quick Settings Choreography (`packages/plasmoids/org.plasmafusion.quicksettings`):**
   - `PopupContent.qml`: upgrade sub-page navigation (`mainPage`, `clipboardPage`, and `subPage` for Wi-Fi, Bluetooth, Audio, Brightness, Power, Profiles) from bare linear opacity swaps to directional horizontal slide (`+-14 px` via `Translate`) plus opacity cross-fade (`emphasizedCurve` over `motion.popupIn` for incoming views, `exitCurve` over `motion.popupOut` for outgoing views, keeping `visible: opacity > 0` during exit while preserving the pre-kept `clipboardPage` Loader optimization and instant `0 px` / `0 ms` snap when `motion.reduced`).
   - `FusionSwitch.qml` (Builder-check call): add tactile circular-thumb pill-stretch (`+4 px` horizontal elongation while pressed, snapping cleanly back to a circular thumb as it slides on `standardCurve`). `SheetSwitch.qml` (which is a two-tab segmented switcher with a `132 x 36` pill rather than a circular toggle) receives segmented hover highlight and `0.97` press compression (`motion.pressScale`, `tactileCurve`) instead of circular-thumb elongation.
   - `FusionSlider.qml`: add hover/press thumb scale feedback (`1.0 -> 1.08` on hover, `0.94` while pressed) and smooth track/thumb settle on discrete keyboard/wheel steps (bypassed during active pointer drags for zero drag latency).
   - `Tile.qml`, `TextButton.qml`, & `IconButton.qml`: subtle press compression (`scale: 0.97` via `motion.pressScale`) and specular rim/fill transitions via `tactileCurve` / `standardCurve`.

3. **Launcher Entrance & View Transitions (`packages/plasmoids/org.plasmafusion.launcher`):**
   - `LauncherWindow.qml` & `LauncherCard.qml` (Builder-check call): keep `PlasmaCore.Dialog.StandardBackground`, `hideOnWindowDeactivate: true`, and synchronous `close()` (`visible = false`, preserving `opening_test.py` and the `300 ms` `launcher_settled_ms` budget in `tools/tests/perf/budget.json`). On desktop open (`visible` `false -> true`), animate `LauncherWindow.opacity` (`0 -> 1`) together with an unclipped interior `LauncherCard` content reveal (`+8 px` vertical settle via `Translate` + `opacity` over `motion.toggle` (`150 ms` at factor 1, so `75-91 ms` first frame + `150 ms` stays comfortably below `300 ms`), using `emphasizedCurve` and `0 ms` instant snap when `motion.reduced`). Inside `LauncherCard.qml`, add subtle `8 px` directional slide + fade across `Home` / `All apps` / `Category` / `Recent` / `Places` / `Search` views (`motion.toggle`, `standardCurve`) and `0.95` tile/chip press compression (`AppTile.qml`, `Chip.qml`).

4. **Dock Wave & Bounded Launch Bounce (`packages/plasmoids/org.plasmafusion.dock`):**
   - Preserve the zero-idle-CPU event-driven hover path (`Qt.callLater`; never introduce `FrameAnimation`).
   - Upgrade dock magnification enter/leave (`main.qml` `Behavior on zoom`) and `TaskItem.qml` press compression (`0.94`, `tactileCurve`).
   - `TaskItem.qml` lift & launch feedback (Builder-check call): keep `demandsAttention` (`GAPS G26` non-color accessibility cue) wired to `bounceAnimation` and replace `Easing.OutBounce` with weighted `emphasizedCurve` upward lift + `standardCurve` gravity settle (1 cycle per attention signal, skipped when `motion.reduced`); drive `isStartup` app-launch feedback with a matching weighted 2-step upward lift/settle capped at `motion.loops(Math.min(2, task.pulseCycles))` (so `2` on AC, `1` on battery tier, `0` on critical battery or `motion.reduced`).

5. **Top Bar & Dynamic Island (`clockpill/WorkspaceDots.qml`, `livechips/Island.qml`):**
   - Upgrade `WorkspaceDots.qml` active workspace pill width and tint morph to `standardCurve`.
   - Upgrade `livechips/Island.qml` compact <-> expanded geometry morph (`width`, `height`, `radius`, `opacity`) to `emphasizedCurve` (expand) and `exitCurve` (collapse) within `motion.surface` (`250 ms`).

6. **Window Decoration Transitions (`packages/decoration-cpp/src/decoration.cpp` & `button.cpp`):**
   - Replace `QEasingCurve::OutCubic` in `makeAnimation()` and `Button::animateTo()` with a matching cubic-Bezier `QEasingCurve` (`addCubicBezierSegment(QPointF(0.22, 1.0), QPointF(0.36, 1.0), QPointF(1.0, 1.0))`) so active/inactive title and specular rim cross-fades, `ShowOnHover` reveals, and button hover/press micro-shading match QML physics and honor `FusionConfig::self().animationFactor` (`0` = instant).

## 7. Stage 2: Native Application Controls (`packages/style-cpp` + GTK Alignment)

### 7.1 `packages/style-cpp` (`plasma-fusion-style`)

Introduce a new compiled C++ package `packages/style-cpp/` built alongside `decoration-cpp` and `kcm-cpp`:

- **Plugin identity and packaging:**
  - CMake project exporting Qt 6 `QStylePlugin` shared library (`plasmafusionstyle.so`) declaring style key `"PlasmaFusion"`, installed into `${KDE_INSTALL_QTPLUGINDIR}/styles` (or distro Qt 6 `styles/` dir matching existing C++ packaging).
  - Subclasses `QProxyStyle`: delegates base layout and exotic widget fallbacks to `QStyleFactory::create(QStringLiteral("Breeze"))` (falling back safely to `"Fusion"` if `Breeze` is absent in a minimal test environment).
- **Color & accent derivation (zero hardcoded lock-in):**
  - Reads all window, view, button, header, highlight, hover, focus, and negative roles dynamically from `QStyleOption::palette` and `KColorScheme` (`KColorScheme::Button`, `Selection`, `View`, `Window`, `Tooltip`), automatically respecting `PlasmaFusionDark`, `PlasmaFusionLight`, `PlasmaFusionHighContrast`, and any user-selected accent color.
  - Detects dark vs light per widget option (`qGray(windowColor.rgb()) < 128`) cleanly, avoiding mixed-palette artifacts inside custom-themed apps.
- **Overridden UI Primitives (1:1 parity with `Controls.dc.html` + Stage 1 luxury polish):**
  - **Push & Tool Buttons (`CE_PushButton`, `PE_PanelButtonCommand`, `PE_PanelButtonTool`):** `10 px` radius, sculpted vertical shading on default/hover states, `1 px` top inner specular rim (suppressed in high-contrast/pressed), inner pressed shadow, primary accent gradient when `State_Default`/default-button or active, destructive/negative tone where `KColorScheme` signals negative role, and disabled surface clarity.
  - **Focus Halo (`PE_FrameFocusRect`):** Suppress Breeze's thin inner focus frame when appropriate and render a `2 px` accent focus ring (`QPalette::Highlight` / `FocusColor`) separated by a `2 px` gap where bounds permit (falling back gracefully inside compact table cells/list items so text is never clipped).
  - **Text Inputs, Combos, & SpinBoxes (`PE_FrameLineEdit`, `CC_ComboBox`, `CC_SpinBox`):** `10 px` radius, clean surface fill, subtle top inner depth shadow, smooth border brightening on hover and crisp `2 px` focus ring when active; clean chevron & up/down affordances.
  - **Checkboxes, Radio Buttons, & Toggles (`PE_IndicatorCheckBox`, `PE_IndicatorRadioButton`):** `6 px` rounded checkboxes and clean circular radios with sculpted hover border and accent fill + crisp checkmark/dot; works cleanly with `qqc2-desktop-style` switch/check delegation.
  - **Sliders & Progress Bars (`CC_Slider`, `CE_ProgressBar`):** `6 px` capsule track, accent filled segment, `18 px` white circular thumb with subtle border and contact drop shadow (`hover`/`pressed` scale feedback).
  - **Tabs (`CE_TabBarTabShape`):** Clean underline indicator tabs (`General / Display`) and pill/segmented control bar integration without heavy legacy tab boxes.
  - **Floating Menus, Combo Popups, Tooltips, & Wayland `KWindowShadow` (`PE_PanelMenu`, `PE_FrameMenu`, `CE_MenuItem`, `PE_PanelTipLabel`, `polish(QWidget*)`) (Design Call):**
    - `14 px` rounded popup containers (`8 px` radius on compact tooltips) with directional top specular rim and crisp occlusion border.
    - Reads `[Effects] Glass` from `plasmafusionrc` (live updates via `KConfigWatcher`): when `Glass != Solid` and running under KWin/Wayland compositor, enables `KWindowEffects::enableBlurBehind` on QtWidgets popup surfaces (`QMenu`, combo popup `QAbstractItemView` containers) with translucent fill matching `Popups.dc.html`; when `Glass == Solid` or high contrast, disables blur behind and renders solid high-contrast popup background.
    - Installs Fusion's own `KWindowShadow` (`KF6::WindowSystem`) on `QMenu` and combo popup windows rather than delegating Wayland popup polish to Breeze's internal `ShadowHelper`, so `14 px` popup corners get Plasma Fusion's dual-layer ambient + contact shadow without Breeze corner-radius mismatch.
    - **QQC2 / Kirigami boundary:** `qqc2-desktop-style` delegates interactive controls (`Button`, `Switch`, `Slider`, `TextField`, `ComboBox`, `TabBar`, `CheckBox`, `RadioButton`, focus halo) to `PlasmaFusion` (`QStyle`) automatically. Kirigami/QtQuick `T.Popup` containers do not go through `QStyle::polish(QWidget*)`: Fusion-owned QML popups (`packages/kcm-cpp/src/ui/DropDown.qml`, `quicklook-cpp`) inherit Stage 1 `FusionPalette` luxury chrome, while third-party Kirigami `T.Popup` containers keep `qqc2-desktop-style` popup defaults without a custom QQC2 style fork.
  - **Lists & Scrollbars (`PE_PanelItemViewItem`, `CC_ScrollBar`):** `8 px` rounded soft-tinted selection rows (20% Dark / 12% Light accent tint matching `Colors.dc.html`), and slender capsule scrollbar thumbs (`4 px` resting -> `6 px` hover).
  - **Control State Transitions (`AnimationDurationFactor`-Aware):** Add lightweight `QVariantAnimation` state interpolation using cubic-Bezier `(0.22, 1.0, 0.36, 1.0)` (`100 ms` hover/focus halo fade, `150 ms` toggle/tab/scrollbar width transitions) scaled by `kdeglobals [KDE] AnimationDurationFactor` via `KConfigWatcher` (`0 ms` instant snap when reduced). Track per-widget transitions inside an internal registry keyed by `QPointer<QWidget>` connected to `QObject::destroyed` so mid-animation widget destruction cleans up safely with zero idle timers and zero memory/UAF leaks under ASan.
- **Safe Activation, Gate, & Split-Package Integration (Design Call):**
  - `packages/look-and-feel/org.plasmafusion.{dark,light}.desktop/contents/defaults`: update `widgetStyle=PlasmaFusion` alongside `library=org.plasmafusion.decoration`.
  - `tools/device/gate/plasma-fusion-gate.sh`, `tools/system/greeter-apply.sh`, `tools/device/fusion-config.sh`, & `fusion-restore.sh`: guard `widgetStyle=PlasmaFusion` with Qt plugin loadability + tested Plasma/Qt version recording in the gate (matching `-decoration` fallback to `Breeze`), probe Qt 6 `styles/` plugins in `greeter-apply.sh` before writing `$WIDGET_STYLE` to the greeter, and preserve/restore the user's original `widgetStyle` on `fusion-restore.sh`.
  - `packages/kcm-cpp`: notify `plasmafusionrc` `[Effects] Glass` changes cleanly (already writes with `KConfig::Notify`), ensuring open Qt apps pick up `Glass` tier transitions (`Full` / `Reduced` / `Solid`) on Apply.
  - **7th Split Package (`plasma-fusion-style`) & Build Pipeline:** Compiled `-cpp` packages in this repository build directly via CMake in packaging specs and `.github/workflows/compiled.yml` (NOT `tools/build.sh` / `tools/build.d/`, which is reserved for shell/staged assets enforced by `packaging/install-tree.sh` and `--without compiled`). Ship `packages/style-cpp` as the 7th standard split package `plasma-fusion-style` (adding `Breeze` style package as runtime dependency: `plasma-breeze` on Fedora, `breeze` on Arch/Debian, `kdePackages.breeze` on Nix; `Recommends: plasma-fusion-style` in base `plasma-fusion`; `Requires:` in `plasma-fusion-full`), updating `packaging/fedora/plasma-fusion.spec`, `packaging/arch/{PKGBUILD,plasma-fusion-full.PKGBUILD}`, `packaging/debian/{control,control-fusion,rules}`, `packaging/nix/{plasma-fusion.nix,plasma-fusion-full.nix}`, `packaging/check-full-profile.sh` (`reqs = 7`), `scripts/install.sh` (`PKGS`), `tools/plasma-fusion`, `packaging/release-assets.sh`, `tools/tests/packages/parts.sh`, `.github/workflows/{compiled,sanitizers}.yml`, and `docs/parts/style-cpp.md`.

### 7.2 GTK 3 & GTK 4 Visual & Motion Alignment (`packages/gtk/`)

- Update `packages/gtk/gtk-4.0/plasma-fusion.css` and `packages/gtk/gtk-3.0/plasma-fusion.css`:
  - Add subtle vertical shading, top inner specular highlight (`box-shadow: inset 0 1px 0 ...`), and contact shadow on buttons, toggle switches, and primary/destructive actions matching Stage 1 & `style-cpp` stops (`#3271DF -> #2864CC` and `#D3424A -> #BA3038`).
  - Refine `popover` / `menu` elevation (`14 px` corner radius, dual ambient + contact shadow, top specular hairline).
  - Add matching `100 ms` / `150 ms` `cubic-bezier(0.22, 1, 0.36, 1)` CSS transitions on buttons, switches, focus rings, and menu items (do NOT use web `@media (prefers-reduced-motion)` queries, which GTK CSS rejects; GTK automatically honors `gtk-enable-animations` synced by `kde-gtk-config`). Verify both files parse cleanly via `packages/gtk/check_css.py 3.0` and `4.0`.

## 8. What Is Left to the Builder

The builder has full autonomy over implementation details within the above visual and API contracts:
- Internal class and source-file decomposition under `packages/style-cpp/src/` and `packages/style-cpp/CMakeLists.txt`.
- Exact Gaussian blur sigma ratios and alpha mixing weights between the ambient and contact layers in `svgkit.py` and `shadow.cpp` to match the updated boards pixel-accurately.
- Internal helper sharing and SVG element packing geometry inside `generators/plasma-style/svgkit.py` and `gen_plasma_style.py`.
- Helper scripts or CTest structure for offscreen widget rendering and pixel assertions inside `packages/style-cpp/tests/`.

## 9. Verification and Acceptance Gates

Each stage must pass automated verification locally and in CI before merge:

### Stage 1 Gates
1. **Design Fidelity & Contrast:**
   - `python3 packages/color-schemes/check_contrast.py` passes all Dark, Light, and HighContrast pairs (`>= 4.5:1` / `>= 3.0:1`).
   - `python3 design/render/render.py --check` passes across all updated and existing design boards, with updated `design/previews/*.webp` committed.
   - `python3 design/render/tests/render_test.py` and `CHROME=chromium python3 design/render/tests/runtime_test.py` pass.
2. **Plasma Style, Motion Sync, & Build/Lints:**
   - `QT_QPA_PLATFORM=offscreen python3 generators/plasma-style/tests/test_intrinsic_size.py`, `validate.py`, and `coverage.py` pass, verifying dual-layer shadows, specular top rims, and `translucent/` vs root vs `solid/` parity.
   - `tools/build-lib/shared-qml.sh` syncs `packages/common/Motion.qml` cleanly with byte-identical copies across consuming packages.
   - `PF_LINTS=fail bash tools/build.sh` runs cleanly with zero findings (`motion-lint.sh`, `a11y-lint.py`, `id-scope-lint.py`, `calendar-tile.py`).
3. **Window Decoration, QML Offscreen, & Motion Perf Suites:**
   - `packages/decoration-cpp` CTests (extended with active top-specular-rim, dual-layer shadow cache key, `SemiBold` title font, cubic-Bezier easing curve, and reduced-motion `factor=0`/maximized-suppression assertions that fail without the change) pass cleanly, plus `packages/decoration-cpp/tools/run-preview.sh` renders cleanly.
   - Shell plasmoid offscreen suites (`packages/plasmoids/*/tests/` and `packages/common/tests/`) pass with regression checks for tabular numerals, Light-mode tile luminosity/contrast, animated (`factor=1`) vs instant reduced-motion (`factor=0`, zero running loops) page/launcher/switch transitions, and dock hover idle-CPU budget (`tools/tests/perf/budget.json`).
4. **Live Visual Review & Hygiene:**
   - Virtual session / disposable VM captures of the full integrated desktop verified visually in **Dark + Light** and **`Full` / `Reduced` / `Solid`** glass tiers with zero readability/contrast regressions.
   - `reuse lint` passes across all added/edited files; docs updated under `docs/parts/`.

### Stage 2 Gates
1. **C++ Plugin Build, Sanitizers, & Offscreen UI Suite:**
   - `packages/style-cpp` builds cleanly with zero compiler warnings and passes CTest + ASan/UBSan checks (`.github/workflows/compiled.yml`, `.github/workflows/sanitizers.yml`).
   - Automated QtWidgets + Kirigami (`qqc2-desktop-style`) offscreen test suite verifies: `"PlasmaFusion"` plugin registration, `10 px` button/input geometry and `2 px` offset focus halo across both QtWidgets and `QStyle`-delegated Kirigami controls, real QtWidgets `QMenu` / combo popup `14 px` `KWindowShadow` + `KWindowEffects::enableBlurBehind` toggling on `Glass=Full` vs opaque `Glass=Solid` via live `KConfigWatcher`, `QPalette`/`KColorScheme` dynamic scheme switching (Dark, Light, HighContrast, custom accent), `AnimationDurationFactor=1` smooth transition vs `0` instant snap + clean mid-animation widget teardown under ASan/UBSan, and safe Breeze delegation/fallback (tests fail when primitives revert).
2. **GTK, Gate, & Installer Packaging Gates:**
   - `python3 packages/gtk/check_css.py` passes cleanly for GTK 3 & GTK 4.
   - Gate, greeter, and installer checks (`tools/tests/installer/run.sh`, gate/greeter unit checks) verify missing/stale plugin fallback to `Breeze` (`plasma-fusion-gate.sh` + `greeter-apply.sh`), safe `widgetStyle` probe, and `fusion-restore.sh` round-trip.
   - Packaging & profile builds (`packaging/check-full-profile.sh` at `reqs = 7`, `tools/tests/packages/{fedora,arch,deb,parts}.sh`, `packaging/build-rpm.sh`, `packaging/build-deb.sh`) and `reuse lint` pass cleanly.
3. **Integrated End-to-End Sign-off:**
   - Integrated Fedora 44 VM / virtual session renders Dolphin, Kate, Konsole, System Settings (`kcm_plasmafusion`), Discover/Kirigami dialogs, and GTK 4 apps side-by-side under Dark, Light, and Solid high-contrast modes with consistent 10 px controls, 14 px menus, and `>= 4.5:1` AA contrast.
