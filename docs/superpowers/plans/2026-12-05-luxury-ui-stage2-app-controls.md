<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Luxury UI, UX, and Motion Stage 2 Implementation Plan

**Goal:** Build and integrate `packages/style-cpp` (`plasma-fusion-style`, a native Qt 6 `QProxyStyle` plugin over Breeze with smooth control transitions and Wayland popup glass/shadows) alongside matching GTK 3 / GTK 4 CSS alignment, full-profile 7-package packaging, and login gate protection.

**Architecture:** `packages/style-cpp` compiles independently via CMake into Qt 6's `styles/` plugin directory (`plasmafusionstyle.so`, key `"PlasmaFusion"`), inheriting Breeze for base layout while overriding controls, `14 px` floating menus (`KWindowShadow` + `KWindowEffects::enableBlurBehind`), and `AnimationDurationFactor`-scaled `QVariantAnimation` transitions. `LookAndFeel` `defaults` switch `widgetStyle=PlasmaFusion` with safe missing/stale fallback to `Breeze` in `plasma-fusion-gate.sh` and `greeter-apply.sh`, while `packages/gtk/` aligns GTK 3 / GTK 4 styling and transitions.

**Tech Stack:** C++20, CMake / ECM, Qt 6.11+ (`Core`, `Gui`, `Widgets`, `DBus`, `Qml`, `Quick`, `Test`), KDE Frameworks 6 (`Config`, `ColorScheme`, `WindowSystem`), Python 3 / PyGObject CSS checks, RPM / Arch / Debian / Nix packaging, ASan/UBSan.

**Spec:** [Plasma Fusion Luxury UI & UX Staged Design](../specs/2026-12-05-luxury-ui-ux-design.md).

## Global Constraints

- Stage 2 builds directly via CMake in packaging specs and `.github/workflows/compiled.yml`; do NOT add a `tools/build.d/*.sh` step (prohibited by `packaging/install-tree.sh` and `--without compiled`).
- Colors derive dynamically from `QStyleOption::palette` and `KColorScheme` (Dark, Light, `HighContrast`, custom user accent) with `>= 4.5:1` text and `>= 3.0:1` UI/focus contrast; never hardcode dark-only or light-only widget colors.
- Control state transitions use cubic-Bezier `(0.22, 1.0, 0.36, 1.0)` scaled by `kdeglobals [KDE] AnimationDurationFactor` (`0 ms` instant at `factor=0`), tracked per widget via `QPointer<QWidget>` disconnected cleanly on `destroyed`.
- Ship `plasma-fusion-style` as the 7th split package (`Recommends:` in `plasma-fusion`, `Requires:` in `plasma-fusion-full` with `reqs = 7` in `packaging/check-full-profile.sh`, plus Breeze runtime dependency per distro).
- Maintain REUSE headers (`GPL-2.0-or-later` code, `CC-BY-SA-4.0` docs), GPG-signed DCO commits (`Signed-off-by: Wisbendji Fimerlus <archledger236@gmail.com>`), zero AI attribution, and zero `U+2014` em dashes.

## Review Focus

- **Missing/stale style plugin during updates:** Removing `plasma-fusion-style` or upgrading Qt/Plasma ABI must fall back automatically to `Breeze` in `tools/device/gate/plasma-fusion-gate.sh` and `tools/system/greeter-apply.sh` without breaking logins (pinned in Task 4).
- **Widget destroyed mid-animation UAF:** Destroying a hovered or toggled `QWidget` mid-`QVariantAnimation` must tear down cleanly with zero dangling pointers or leaks under ASan/UBSan (pinned in Task 2).
- **`HighContrast` and `Glass=Solid` popup legibility:** When `HighContrast` or `[Effects] Glass=Solid` is active, menus and combo popups must disable `enableBlurBehind`, switch to opaque high-contrast backgrounds, and suppress decorative rim glass cleanly (pinned in Task 3).
- **Wayland `QMenu` dual-layer shadow parity:** Custom `KWindowShadow` on `QMenu` and `QComboBox` popups must bypass Breeze's `ShadowHelper` so `14 px` popup corners get Fusion dual-layer shadows without clipped square artifacts (pinned in Task 3).
- **GTK CSS parser strictness:** GTK 3/4 CSS rejects web `@media` rules; transitions must parse cleanly under both `check_css.py 3.0` and `4.0` (pinned in Task 5).

---

### Task 1: `packages/style-cpp` Scaffold, Breeze Proxy, and Config/Palette Watcher

**Files:**
- Create: `packages/style-cpp/CMakeLists.txt`, `packages/style-cpp/src/CMakeLists.txt`, `packages/style-cpp/src/{plugin.h,plugin.cpp,plugin.json}`, `packages/style-cpp/src/{style.h,style.cpp,config.h,config.cpp}`, `packages/style-cpp/LICENSES/GPL-2.0-or-later.txt`
- Create/Test: `packages/style-cpp/tests/{CMakeLists.txt,style_plugin_test.cpp}`

**Interfaces:**
- `PlasmaFusion::StylePlugin` (`QStylePlugin`, `Q_PLUGIN_METADATA` key `"PlasmaFusion"`).
- `PlasmaFusion::Style : public QProxyStyle` constructing base `"Breeze"` with automatic fallback to `"Fusion"`.
- `PlasmaFusion::StyleConfig` watching `plasmafusionrc` `[Effects] Glass` and `kdeglobals` `[KDE] AnimationDurationFactor` via `KConfigWatcher`, plus helpers `isDarkOption(const QStyleOption *)` and luminance-safe accent gradient stops (`>= 4.5:1`).

- [ ] **Step 1: Write failing plugin discovery and fallback test in `packages/style-cpp/tests/style_plugin_test.cpp`**
  Test that `QStyleFactory::create(QStringLiteral("PlasmaFusion"))` returns non-null, exposes base style fallback (`"Breeze"` or `"Fusion"`), reflects `plasmafusionrc [Effects] Glass` changes via `StyleConfig`, and switches dark/light polarity from widget `QPalette`.
- [ ] **Step 2: Configure CMake build and confirm test compiles/fails before implementation**
  Run: `cmake -B _build/style-test packages/style-cpp && cmake --build _build/style-test && ctest --test-dir _build/style-test --output-on-failure`
  Expected: initial target/test fails before `StylePlugin`/`StyleConfig` implementation.
- [ ] **Step 3: Implement `plugin.{h,cpp,json}`, `style.{h,cpp}`, `config.{h,cpp}`, and `built-against` marker install**
  Install `built-against` record to `${KDE_INSTALL_DATADIR}/plasma-fusion/built-against` renamed `style` (matching `settings`, `decoration`, etc.).
- [ ] **Step 4: Run plugin discovery and config CTest suite**
  Run: `cmake --build _build/style-test && QT_QPA_PLATFORM=offscreen ctest --test-dir _build/style-test --output-on-failure`
  Expected: PASS with `-Werror` clean build.
- [ ] **Step 5: Commit**
  ```bash
  git add packages/style-cpp/
  git commit -S -s -m "style-cpp: scaffold PlasmaFusion QProxyStyle plugin and live config watcher"
  ```

---

### Task 2: Sculpted Control Primitives, Focus Halo, and `AnimationDurationFactor` Transitions

**Files:**
- Create/Modify: `packages/style-cpp/src/{paint.h,paint.cpp,animations.h,animations.cpp}`, wire into `packages/style-cpp/src/style.cpp`
- Modify/Test: `packages/style-cpp/tests/{CMakeLists.txt,controls_render_test.cpp}` (QtWidgets + `qqc2-desktop-style` Kirigami offscreen QTest)

**Interfaces:**
- `PlasmaFusion::TransitionRegistry`: tracks per-widget state transitions (`Hover`, `Toggle`, `Focus`) via `QPointer<QWidget>`, cleaned up immediately on `QObject::destroyed`, driven by cubic-Bezier `(0.22, 1.0, 0.36, 1.0)` scaled by `StyleConfig::animationFactor()` (`100 ms` hover/focus, `150 ms` toggle/scrollbar; `0 ms` instant at `factor=0`).
- Primitives in `paint.cpp`:
  - `10 px` buttons (`CE_PushButton`, `PE_PanelButtonCommand`, `PE_PanelButtonTool`) with top specular rim, contrast-locked vertical shading, and pressed inset shadow.
  - `2 px` offset accent focus halo (`PE_FrameFocusRect`) cleanly bounded in list/table cells.
  - `10 px` `PE_FrameLineEdit`, `CC_ComboBox`, `CC_SpinBox`.
  - `6 px` checkboxes, circular radios, `6 px` capsule sliders (`CC_Slider`) + progress bars (`CE_ProgressBar`), hairline tabs (`CE_TabBarTabShape`), `8 px` soft tinted list rows (`PE_PanelItemViewItem`), and `4 -> 6 px` capsule scrollbars (`CC_ScrollBar`).

- [ ] **Step 1: Write failing QtWidgets + `qqc2-desktop-style` Kirigami offscreen tests in `controls_render_test.cpp`**
  Assert: `QPushButton` and `QLineEdit` render `10 px` corner metrics cleanly in Dark & Light palettes; focused widget renders accent halo outside `2 px` gap; `TransitionRegistry` animates progress `0 < p < 1` mid-way at `AnimationDurationFactor=1`, jumps straight to `1.0` at `AnimationDurationFactor=0`, and triggers zero ASan/UBSan errors when a mid-animation `QPushButton` is deleted (`delete btn`); Kirigami `Controls.Button` / `Controls.TextField` with `QQC2_DESKTOP_STYLE` render through `PlasmaFusion`.
- [ ] **Step 2: Run test to verify failure**
  Run: `cmake --build _build/style-test && QT_QPA_PLATFORM=offscreen ctest --test-dir _build/style-test -R controls_render_test --output-on-failure`
  Expected: FAIL.
- [ ] **Step 3: Implement `paint.{h,cpp}`, `animations.{h,cpp}`, and `style.cpp` hooks**
  Keep fallback delegation to base Breeze style intact for unhandled `QStyle::ComplexControl`/`PrimitiveElement` paths.
- [ ] **Step 4: Run CTest + ASan/UBSan check**
  Run ASan/UBSan build on `packages/style-cpp` using `tools/sanitizers/` flags and execute `ctest --output-on-failure`.
  Expected: PASS with zero warnings and zero sanitizer errors.
- [ ] **Step 5: Commit**
  ```bash
  git add packages/style-cpp/
  git commit -S -s -m "style-cpp: implement 10 px sculpted controls, focus halo, and cubic-Bezier transitions"
  ```

---

### Task 3: Floating `14 px` Popups, `KWindowShadow`, and Live `Glass` BlurBehind

**Files:**
- Create/Modify: `packages/style-cpp/src/{popup.h,popup.cpp}`, wire into `packages/style-cpp/src/style.cpp`
- Modify/Test: `packages/style-cpp/tests/popup_blur_shadow_test.cpp`

**Interfaces:**
- `PlasmaFusion::PopupHelper`: handles `QMenu`, combo popup `QAbstractItemView` containers, and `QToolTip` in `polish(QWidget*)` / `unpolish(QWidget*)` without triggering Breeze's internal `ShadowHelper` on popup windows.
- Attaches `KWindowShadow` (`KF6::WindowSystem`) with dual-layer ambient + contact corner tiles sized for `14 px` menus, and updates `KWindowEffects::enableBlurBehind(win, Glass != Solid && !highContrast)` dynamically when `StyleConfig::glassChanged` fires via `KConfigWatcher`.

- [ ] **Step 1: Write failing popup test in `popup_blur_shadow_test.cpp`**
  Test `QMenu` and `QComboBox` popup windows receive `14 px` rounded mask/paint, dual-layer `KWindowShadow` attachment, and update blur state dynamically when `plasmafusionrc [Effects] Glass` switches from `Full` -> `Solid` -> `Full` (plus opaque high-contrast fallback when `PlasmaFusionHighContrast` palette is active).
- [ ] **Step 2: Run test to verify failure**
  Run: `cmake --build _build/style-test && QT_QPA_PLATFORM=offscreen ctest --test-dir _build/style-test -R popup_blur_shadow_test --output-on-failure`
  Expected: FAIL.
- [ ] **Step 3: Implement `popup.{h,cpp}` and integrate `PE_PanelMenu`, `PE_FrameMenu`, `CE_MenuItem`, and `PE_PanelTipLabel`**
  Ensure clean shadow tile caching and cleanup on `unpolish(QWidget*)`.
- [ ] **Step 4: Run popup test + full `style-cpp` CTest suite**
  Run: `cmake --build _build/style-test && QT_QPA_PLATFORM=offscreen ctest --test-dir _build/style-test --output-on-failure`
  Expected: PASS.
- [ ] **Step 5: Commit**
  ```bash
  git add packages/style-cpp/
  git commit -S -s -m "style-cpp: add 14 px frosted popups, KWindowShadow, and live Glass watcher"
  ```

---

### Task 4: LookAndFeel Defaults, Login Gate Fallback, Greeter Probe, and Docs

**Files:**
- Modify: `packages/look-and-feel/org.plasmafusion.{dark,light}.desktop/contents/defaults` (`widgetStyle=PlasmaFusion`)
- Modify: `tools/device/gate/plasma-fusion-gate.sh`, `tools/system/greeter-apply.sh`, `tools/device/fusion-config.sh`, `tools/device/fusion-restore.sh`
- Create: `docs/parts/style-cpp.md`
- Modify: `docs/parts/{lookandfeel,gate,system}.md`
- Test: `tools/tests/installer/run.sh` + gate/greeter fallback unit checks (`tools/tests/gate_style_test.sh` or extension inside existing gate/installer tests)

**Interfaces:**
- `plasma-fusion-gate.sh`: checks `"PlasmaFusion"` plugin availability (via Qt 6 `styles/plasmafusionstyle.so` + built-against record in `PACKAGES`), reverting `[KDE] widgetStyle` fallback to `Breeze` on missing/mismatched ABI and restoring on `deploy`.
- `greeter-apply.sh`: checks Qt 6 `styles/plasmafusionstyle.so` before setting `WIDGET_STYLE=PlasmaFusion` on the greeter, falling back cleanly to `Breeze` when absent.
- `fusion-config.sh` & `fusion-restore.sh`: probe style plugin availability on apply and preserve/restore the user's prior `widgetStyle`.

- [ ] **Step 1: Write failing gate/greeter/installer fallback tests**
  Assert: when `plasmafusionstyle.so` is absent or built-against record mismatches, `plasma-fusion-gate.sh login` switches `widgetStyle` to `Breeze` cleanly and `greeter-apply.sh` avoids writing a non-existent `PlasmaFusion` `widgetStyle`; when present and verified, `LookAndFeel` defaults + `deploy` restore `PlasmaFusion`; `fusion-restore.sh` restores original `widgetStyle`.
- [ ] **Step 2: Run installer/gate tests to confirm failure**
  Run: `bash tools/tests/installer/run.sh` (plus the new gate/greeter test command).
  Expected: FAIL on missing `widgetStyle` gate/greeter guards.
- [ ] **Step 3: Implement LookAndFeel `defaults`, `plasma-fusion-gate.sh`, `greeter-apply.sh`, `fusion-config.sh`, `fusion-restore.sh`, and write `docs/parts/style-cpp.md`**
  Update `docs/parts/{lookandfeel,gate,system}.md` accurately.
- [ ] **Step 4: Run gate, greeter, installer, and `tools/build.sh` lint checks**
  Run: `bash tools/tests/installer/run.sh && PF_LINTS=fail bash tools/build.sh lookandfeel` (plus new gate/greeter test).
  Expected: PASS.
- [ ] **Step 5: Commit**
  ```bash
  git add packages/look-and-feel/ tools/device/ tools/system/ tools/tests/ docs/parts/
  git commit -S -s -m "lookandfeel,gate: activate PlasmaFusion widgetStyle with Breeze fallback guard"
  ```

---

### Task 5: GTK 3 and GTK 4 Visual and Transition Alignment (`packages/gtk/`)

**Files:**
- Modify: `packages/gtk/gtk-4.0/plasma-fusion.css`, `packages/gtk/gtk-3.0/plasma-fusion.css`
- Modify: `docs/parts/foundation.md`, `docs/parts/consistency.md`
- Test: `packages/gtk/check_css.py`, plus `packages/gtk/tests/check_luxury_css.py` (new test verifying stops & transition rules without invalid `@media` queries)

- [ ] **Step 1: Write failing test `packages/gtk/tests/check_luxury_css.py`**
  Assert GTK 3 & GTK 4 CSS contain matching vertical shading stops (`#3271df`, `#2864cc`, `#d3424a`, `#ba3038`), `cubic-bezier(0.22, 1, 0.36, 1)` transitions, `14px` popover elevation, and zero forbidden `@media` blocks, and pass `check_css.py 3.0` & `4.0`.
- [ ] **Step 2: Run test to verify failure**
  Run: `python3 packages/gtk/tests/check_luxury_css.py`
  Expected: FAIL.
- [ ] **Step 3: Update `packages/gtk/gtk-{3.0,4.0}/plasma-fusion.css` and `docs/parts/{foundation,consistency}.md`**
  Ensure buttons, switches, focus rings, popovers, and menus align visually and motion-wise with Stage 1 + `style-cpp` while relying cleanly on GTK's native `gtk-enable-animations`.
- [ ] **Step 4: Verify GTK parser & test**
  Run:
  ```bash
  python3 packages/gtk/check_css.py 3.0 packages/gtk/gtk-3.0/plasma-fusion.css
  python3 packages/gtk/check_css.py 4.0 packages/gtk/gtk-4.0/plasma-fusion.css
  python3 packages/gtk/tests/check_luxury_css.py
  ```
  Expected: exit `0`.
- [ ] **Step 5: Commit**
  ```bash
  git add packages/gtk/ docs/parts/foundation.md docs/parts/consistency.md
  git commit -S -s -m "gtk: align button shading, popover rims, and CSS transitions with PlasmaFusion style"
  ```

---

### Task 6: 7th Split Package (`plasma-fusion-style`), CI Workflows, and Integrated VM Sign-Off

**Files:**
- Modify: `packaging/fedora/plasma-fusion.spec`, `packaging/arch/{PKGBUILD,plasma-fusion-full.PKGBUILD}`, `packaging/debian/{control,control-fusion,rules}`, `packaging/nix/{plasma-fusion.nix,plasma-fusion-full.nix}`
- Modify: `packaging/check-full-profile.sh` (`reqs = 7`), `scripts/install.sh` (`PKGS`), `tools/plasma-fusion`, `packaging/release-assets.sh`, `tools/tests/packages/parts.sh`, `.github/workflows/{compiled,sanitizers}.yml`

- [ ] **Step 1: Add failing check in `tools/tests/packages/parts.sh` & update expected `reqs = 7` assertion**
  Verify missing `plasma-fusion-style` triggers clear failure in `check-full-profile.sh` / `parts.sh` before updating packaging definitions.
- [ ] **Step 2: Wire `plasma-fusion-style` across Fedora, Arch, Debian, Nix, installer/status tools, and CI**
  Add each distro's verified Qt 6 Breeze style runtime dependency (`plasma-breeze` on Fedora, `breeze` on Arch, `kde-style-breeze` on Debian/Ubuntu/neon, `kdePackages.breeze` on Nix, verifying exact `breeze6.so` provider in each VM/container lane) on `plasma-fusion-style`, `Recommends: plasma-fusion-style` on `plasma-fusion`, and `Requires:` on `plasma-fusion-full`; add `packages/style-cpp/**` to `.github/workflows/{compiled,sanitizers}.yml`.
- [ ] **Step 3: Run packaging, sanitizer, lint, and REUSE gates**
  Run:
  ```bash
  bash packaging/check-full-profile.sh packaging/fedora/plasma-fusion.spec
  bash tools/tests/packages/parts.sh
  bash tools/tests/packages/fedora.sh
  PF_LINTS=fail bash tools/build.sh
  reuse lint
  ```
  Expected: ALL pass cleanly.
- [ ] **Step 4: Run integrated end-to-end Fedora 44 VM / virtual-session verification**
  Inspect Dolphin, Kate, Konsole, System Settings (`kcm_plasmafusion`), Discover/Kirigami dialogs, and GTK 4 apps under **Dark**, **Light**, **`Full`/`Reduced`/`Solid`** glass, and **`AnimationDurationFactor=0`**, verifying consistent `10 px` controls, `14 px` menus, transitions, and `>= 4.5:1` contrast.
- [ ] **Step 5: Commit packaging and CI integration**
  ```bash
  git add packaging/ scripts/install.sh tools/plasma-fusion tools/tests/packages/ .github/workflows/
  git commit -S -s -m "packaging,ci: add plasma-fusion-style as 7th split package across distros and sanitizers"
  ```
