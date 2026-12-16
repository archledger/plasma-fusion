<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Application style (Stage 2): C++ QStyle plugin "PlasmaFusion"

Status: implemented in `packages/style-cpp/` (`plasmafusionstyle.so`), built out-of-tree under
`/tmp/pf-stage2-build/...` (never inside the repository) with `BUILD_TESTING=ON` and verified with
CTest (`style-plugin`, `controls-render`, `popup-blur-shadow`) and ASan/UBSan sanitizer runs.
Loaded by Qt Widgets applications and Kirigami/Qt Quick Controls 2 apps running under
`org.kde.desktop` (`qqc2-desktop-style`) when `kdeglobals [KDE] widgetStyle=PlasmaFusion`.

## What it is

| Piece | Value |
|---|---|
| Source tree | `packages/style-cpp/` |
| CMake project | `plasma-fusion-style` (version `1.0.0`, C++20, Qt >= 6.8.0, KF6 >= 6.10.0) |
| Style key | `PlasmaFusion` (`src/plugin.json`: `Keys: ["PlasmaFusion"]`) |
| Installed binary | `styles/plasmafusionstyle.so` in Qt 6's `KDE_INSTALL_QTPLUGINDIR` |
| Built-against record | `${KDE_INSTALL_DATADIR}/plasma-fusion/built-against/style` (`kf=<KF6Config_VERSION>`, `qt=<Qt6_VERSION>`): the style is used with exactly that Qt, and with that KDE Frameworks release or a later one of the same major version ("Version rule" below) |
| Static core library | `plasmafusionstylecore` (`animations`, `config`, `paint`, `popup`, `style`) |
| Base style chain | `QProxyStyle` wrapping `"Breeze"`, falling back cleanly to `"Fusion"` when Breeze is absent |
| Reads (never writes) | `plasmafusionrc [Effects] Glass` (`Full`, `Reduced`, `Solid`), `kdeglobals [KDE] AnimationDurationFactor` |

## Files (all in `packages/style-cpp/`)

| Path | What |
|---|---|
| `CMakeLists.txt` | Top-level CMake project (`Qt6::Core/Gui/Widgets`, `KF6::ConfigCore/ColorScheme/WindowSystem`), compiler warnings (`-Wall -Wextra -Wpedantic` + `-fno-exceptions`), `built-against/style` writer, `BUILD_TESTING` wiring |
| `src/CMakeLists.txt` | Builds `plasmafusionstylecore` (STATIC) and Qt style plugin module `plasmafusionstyle` (`PREFIX ""`), installs plugin + `plugin.json` |
| `src/plugin.{h,cpp}`, `src/plugin.json` | `StylePlugin` (`QStylePlugin`) returning `new PlasmaFusion::Style()` for key `"PlasmaFusion"` (case-insensitive) |
| `src/config.{h,cpp}` | `StyleConfig`: `KConfigWatcher` watching `plasmafusionrc` (`KConfig::NoGlobals`) and `kdeglobals`, `GlassTier` (`Full` / `Reduced` / `Solid`), clamped `AnimationDurationFactor` (`[0.0, 10.0]`), WCAG `4.5:1` luminance/contrast clamping for accent gradient stops |
| `src/style.{h,cpp}` | `Style` (`QProxyStyle`): constructs base `"Breeze"` with `"Fusion"` fallback; installs `BaseAppEventFilter` (`src/style.cpp`); overrides `polish`/`unpolish`, `eventFilter`, `pixelMetric`, `styleHint`, `sizeFromContents`, `drawPrimitive`, `drawControl`, `drawComplexControl` (delegating `subControlRect`/`subElementRect` to the base style) |
| `src/paint.{h,cpp}` | Sculpted `10 px` rounded surfaces (buttons, line edits, combo boxes, spin boxes), `7 px` tab hover wash with `3 px` (`1.5 px` radius) active indicator, `20 px` indicators and `6 px` progress/slider capsules, scrollbars, `2 px` focus halo (`PE_FrameFocusRect`, `CE_FocusFrame` at `11 px` compact / `13 px` standard radius), top rim crescent lighting, soft accent row selection (grouped frames delegate to the base style) |
| `src/animations.{h,cpp}` | `TransitionRegistry`: per-widget transitions (`Hover`, `Focus`, `Toggle`, `Scrollbar`) with cubic-Bezier `(0.22, 1.0, 0.36, 1.0)` easing, scaled by `AnimationDurationFactor`, `QPointer<QWidget>` lifetime safety and optional companion `QFocusFrame` updates |
| `src/popup.{h,cpp}` | `PopupHelper`: handles `QMenu` (excluding `QTornOffMenu` / `Qt::Tool`), `QComboBoxPrivateContainer`, and tooltip windows (`QTipLabel` / framed `Qt::ToolTip`); `14 px` floating popups (`8 px` tooltips), dual-layer triple-box Gaussian `KWindowShadow`, live `KWindowEffects::enableBlurBehind`, `BaseAppEventFilter` bypass query + `SavedWidgetState` cleanup on unpolish |
| `tests/` | `style_plugin_test.cpp`, `controls_render_test.cpp`, `popup_blur_shadow_test.cpp`, `session-bus.conf`, `CMakeLists.txt` |

## Architecture and visual behavior

### Base style and metrics (`src/style.cpp`)

`Style` subclasses `QProxyStyle` and delegates unstyled desktop primitives and platform integration to
`"Breeze"`, automatically falling back to `"Fusion"` if Breeze is not available at runtime (e.g.
minimal container or offscreen environments). Key metric and style-hint overrides:

- **Focus frame:** `PM_FocusFrameHMargin = 4`, `PM_FocusFrameVMargin = 4`,
  `SH_FocusFrame_AboveWidget = 1` so `QFocusFrame` renders a `2 px` offset halo above widgets
  without clipping (`13 px` corner radius for standard controls, `11 px` for compact controls).
- **Floating popups and tooltips:** `PM_MenuPanelWidth = 0`, `PM_MenuHMargin = 6`,
  `PM_MenuVMargin = 6`, `PM_ToolTipLabelFrameWidth = 5`, `PM_DefaultFrameWidth = 6` on
  `QComboBoxPrivateContainer`, with `SH_Menu_Mask = 0`, `SH_ToolTip_Mask = 0`,
  `SH_ComboBox_Popup = 0`, `SH_ComboBox_PopupFrameStyle = QFrame::StyledPanel | QFrame::Plain`,
  and `SH_ToolTipLabel_Opacity = 255`.
- **Indicators and sliders:** `PM_IndicatorWidth/Height`, `PM_ExclusiveIndicatorWidth/Height`,
  `PM_SliderThickness/ControlThickness/Length` all return `20` logical px.

### Controls, contrast, and typography (`src/paint.cpp`, `src/config.cpp`)

- Sculpted `10 px` rounded surfaces for push/tool buttons, line edits, combo boxes, and spin
  boxes with directional top rim highlight and subtle inset shadows; tab shapes
  (`CE_TabBarTabShape`) draw a `7 px` hover wash, `1 px` baseline hairline, and `3 px`
  (`1.5 px` radius) active indicator, while `PE_Frame` / `PE_FrameGroupBox` delegate to the base
  style.
- `StyleConfig` resolves palette tokens across `PlasmaFusionDark`, `PlasmaFusionLight`, and
  arbitrary system color schemes (including high contrast). Primary accent gradient stops are
  luminance-clamped against dark or light button ink so foreground contrast stays at or above
  `4.5:1` dynamically.
- Sidebars, view items, and menu rows stay calm and opaque; menu rows render `8 px` rounded
  selection pills and crisp chevrons (`10 px` / `14 px`).

### Motion and animations (`src/animations.{h,cpp}`)

`TransitionRegistry` drives per-widget `QVariantAnimation` channels (`Hover`: `100 ms`, `Focus`:
`100 ms`, `Toggle`: `150 ms`, `Scrollbar`: `150 ms`) with cubic-Bezier `(0.22, 1.0, 0.36, 1.0)`
easing. Base durations scale linearly with `kdeglobals [KDE] AnimationDurationFactor` (clamped to
`[0.0, 10.0]`): values `<= 0` snap immediately to the target state without running timers.
`StyleConfig` reacts live to `KConfigWatcher` updates on `kdeglobals` and updates active animations;
entries track widgets with `QPointer<QWidget>` plus `QObject::destroyed` cleanup and optional
companion `QFocusFrame` repaints.

### Popups, blur, and dual-layer shadows (`src/popup.{h,cpp}`)

`PopupHelper` provides optical depth for popup surfaces:

- **Geometry and translucency:** `QMenu` and `QComboBoxPrivateContainer` use a `14 px` corner
  radius (`0.88` alpha in `Glass=Full`, `0.94` in `Reduced`, `1.0` opaque in `Solid` or high
  contrast). Tooltips use an `8 px` radius (`0.94` / `0.96` / `1.0` alpha).
- **Live Glass blur-behind:** when `Glass != Solid` and not in high-contrast mode, `PopupHelper`
  installs `KWindowEffects::enableBlurBehind(win, true, roundedBlurRegion(...))` on native window
  expose/resize and disables blur cleanly when `Glass` switches to `Solid` via `StyleConfig::glassChanged`.
- **Dual-layer KWindowShadow:** generates cached 9-slice `KWindowShadowTile` edges/corners via
  triple box-blur Gaussian matching `packages/decoration-cpp/src/shadow.cpp`, keyed by dark/light
  polarity and radius (`14 px` vs `8 px`), attached to `win` and cleaned up when hidden/unpolished.
- **Breeze filter cleanup & unpolish:** `PopupHelper` detaches conflicting Breeze shadow/blur filters
  on styled popups, clears any prior widget mask via `clearMask()`, and saves prior
  `WA_TranslucentBackground`, `WA_NoSystemBackground`, `WA_OpaquePaintEvent`, `WA_Hover`,
  `autoFillBackground`, `WA_SetPalette`, `QPalette`, and destroyed connection in `SavedWidgetState`
  so `unpolish()` restores widgets cleanly if styles switch live.

## Build and verification

Keep all CMake build directories out of the repository tree (under `/tmp/`):

```bash
cmake -S packages/style-cpp -B /tmp/pf-stage2-build/style -G Ninja \
  -DBUILD_TESTING=ON -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DKDE_INSTALL_USE_QT_SYS_PATHS=ON
cmake --build /tmp/pf-stage2-build/style -j
ctest --test-dir /tmp/pf-stage2-build/style --output-on-failure
```

CTest targets (`tests/CMakeLists.txt`, run under `dbus-run-session --config-file=.../session-bus.conf`,
`QT_QPA_PLATFORM=offscreen`, `QT_PLUGIN_PATH=${CMAKE_BINARY_DIR}/bin`):

- `style-plugin`: plugin discovery (`QStyleFactory::keys()`, `"PlasmaFusion"`), `StyleConfig` live
  updates (`Glass`, `AnimationDurationFactor`), contrast enforcement, Breeze fallback when missing.
- `controls-render`: QtWidgets and `QT_QUICK_CONTROLS_STYLE=org.kde.desktop` Kirigami/QQC2 offscreen
  rendering across Light, Dark, and High-Contrast schemes, focus halo, and animation transitions.
- `popup-blur-shadow`: `PopupHelper` geometry, blur-region toggling across `Glass` tiers,
  `KWindowShadow` tile creation/reuse, and clean state restoration on `unpolish()`.

Sanitizer verification via `tools/sanitizers/run.sh`:

```bash
tools/sanitizers/run.sh packages/style-cpp /tmp/pf-stage2-build/style-san
```

## Version rule: exact Qt, minimum KDE Frameworks

Every place that decides whether `PlasmaFusion` may be used (the login check, `fusion-config.sh` and
`greeter-apply.sh`) reads `built-against/style` the same way, and the Arch package's pacman hook,
which only gives advice after an upgrade, applies the same rule:

- **Qt:** the installed version must be the recorded one (a Debian repack suffix such as `+dfsg`
  aside; `docs/parts/gate.md`).
- **KDE Frameworks:** the installed KConfig must be the recorded release or a later one of the same
  major version (`kf=6.32.0` runs with 6.32.0, 6.33.0, 6.100.0; not with 6.31.0 or 7.0.0). KDE's
  Frameworks policy: "KDE Frameworks maintain the binary compatibility through their lifetime",
  lifted only "during major version transition" (community.kde.org/Frameworks/Policies, read
  2026-12-10). The style links only the Frameworks' public libraries (`KF6::ConfigCore`,
  `KF6::ColorScheme`, `KF6::WindowSystem`, `src/CMakeLists.txt`) and includes only their public
  headers, so a later release runs a build made against an earlier one; an earlier one may lack a
  symbol the build uses. Only KConfig's version is read: KDE Frameworks are released together under
  one version number (on Arch Linux, 2026-12-10: `kconfig`, `kcolorscheme` and `kwindowsystem` are all
  6.32.0-1), so it stands for the release of all three. Every applicable KConfig version has to
  qualify: Debian binaries of one source mid-upgrade, two instances in the rpm database, two in a
  Nix closure (pacman reports one). The dpkg and Nix probes ignore KF5 and earlier series installed
  alongside KF6. They keep padded and multi-digit majors from 6 onward, so `6.33.0` cannot hide
  `06.31.0` or an out-of-range version. Before #300 the comparison was exact, so every monthly
  Frameworks release switched the style to Breeze until a rebuild.

The bash scripts share one function, `kf_at_least`, kept identical in the three
(`tools/tests/gate_style_test.sh` compares them). For each pair of plain KConfig releases, the
pacman hook's POSIX sh comparison (`kf_usable`) agrees with the login check: compare dotted parts
as decimal numbers, with a missing part counting as 0. Pacman's `vercmp` orders 6.32 before
6.32.0 and accepts versions such as `6.34.0.r12.gabc` that the login check does not.

The login check, setup, greeter and pacman hook reject a KConfig version if any part falls outside
the shell's integer range (0 through 9223372036854775807 on the tested 64-bit shells). Leading
zeros do not count against that limit. Both comparators check the full input before ordering, so even
`6.33.9223372036854775808` fails for a `6.32.0` build. Qt uses string equality, not arithmetic.

The hook gives no style advice unless the record and pacman each report both Qt and KConfig
versions. A missing version does not suppress notices for other parts. Identical strings alone
do not trigger a notice, except for out-of-range KConfig numbers. If the other dependency triggers
a notice, an unchanged Qt or KConfig snapshot still rules out a rebuild. For repeated keys the hook
reads the first value and the login check reads the last. The login check also checks the plugin and
the complete record. On Arch the probes still read `kconfig`. Which package to query if Arch
changes that name at a major transition is open (#303).

## Activation, fallback, and safety

- **LookAndFeel defaults (`packages/look-and-feel/org.plasmafusion.{dark,light}.desktop/contents/defaults`):**
  both variants specify `[kdeglobals][KDE] widgetStyle=PlasmaFusion`.
- **Per-user setup & restore (`tools/device/fusion-config.sh`, `tools/device/fusion-restore.sh`):**
  `fusion-config.sh` snapshots the prior `[KDE] widgetStyle` into backup `info` (`widgetstyle=`)
  alongside `kdeglobals` and `kdedefaults`, and probes `styles/plasmafusionstyle.so` and
  `built-against/style` before leaving `PlasmaFusion` active (falling back to `Breeze` with a
  warning if absent or ABI-stale). `fusion-restore.sh` restores the original `widgetStyle` (or
  clears leftover `PlasmaFusion` back to `Breeze` if originally unset).
- **Login check (`tools/device/gate/plasma-fusion-gate.sh`):** guards `style` independently from
  `decoration`. When `styles/plasmafusionstyle.so` is absent, `built-against/style` names another
  Qt than the installed one or a KF6 the installed one cannot run (the version rule above), or
  Plasma/Qt updates (`UPDATE_OK=0`), `login` and `deploy` fall back
  `kdeglobals [KDE] widgetStyle` to `Breeze`; matching `login` / `deploy` restores `PlasmaFusion`
  once verified while preserving any custom user style chosen during fallback. For such a record,
  the login notification names both versions and what brings the style back: for an older KF6 of
  the same major version, a KDE Frameworks update to the recorded release or later. Another
  major version needs the compatible series: rebuilding the KF6 project cannot port it. For
  a Qt change the advice depends on the channel; with two Qt versions installed at once it
  asks for one version and a build for it (`docs/parts/gate.md`). For a non-plain Qt or KConfig
  version the notice explains the plain release number requirement. On Arch the pacman hook
  checks both dependencies before suggesting a rebuild, so a Qt upgrade cannot hide an
  incompatible KConfig major version or a snapshot that the login check cannot compare.
- **Greeter (`tools/system/greeter-apply.sh`):** probes Qt 6 `styles/plasmafusionstyle.so` and
  `built-against/style` before writing `widgetStyle=PlasmaFusion` for `plasmalogin`, falling back
  to `Breeze` when absent or ABI-mismatched (the version rule above).
