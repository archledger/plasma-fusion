<!-- SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com> -->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->
# Native tablet navigation

`packages/navigation-cpp` is the KWin effect behind the bottom-edge home, app-switcher and
previous/next-app gestures. Its upstream origin, gesture thresholds and split-pair behavior are
documented in `packages/navigation-cpp/README.md`. It uses KWin's internal APIs and only starts
when its compiled KWin version matches the running compositor and the compositor advertises
the required offscreen-opacity capability.

## Loading the effect

KWin loads the QML package before `FusionNavigationState::init()` runs. Its import can load
the native library even when initialization would leave the effect idle. For this reason the
[login check](gate.md) and [setup](device.md) require a tested installation and a single
`kwin=` in the system `built-against/navigation` record matching the installed upstream KWin
version, including the patch. Applying settings does not rebuild the library.

Setup saves the enabled setting without a change notification: KWin's
`EffectsHandler::configChanged` can load an effect on receipt of that signal. Setup asks
KWin to load it only if the session also reports the matching version. Otherwise the next
login checks the build again before KWin starts. These checks cannot unload code already
mapped or prevent a manual load. Even a matching build leaves KWin's normal edges in place
when the compositor lacks the capability below.

## Output ownership

KWin creates a `QuickSceneView` for every output, but the navigation state describes one gesture
and one task list. `FusionTouchBorder` reports the originating output before signalling that a
gesture is in progress. `FusionNavigationState.activeOutputName` keeps that output for the
gesture and the resulting open switcher. A shortcut activation chooses KWin's active output.

The effect's per-output root is a Loader. Only the owning output constructs a TaskSwitcher;
other outputs cannot initialize its shared indices, minimize their windows or close the effect
because their own task lists are empty. A new gesture on another output first ends the previous
view. Removing the owning output schedules deactivation, releasing input grabs without deleting
the scene reentrantly during KWin's screen-removal signal. The owning view receives keyboard focus
after it finishes loading.

This fixes the two-output case where a held swipe opened the switcher on one output and an empty
second output immediately closed it. It also prevents populated outputs from competing over the
same indices or minimizing unrelated windows.

### Keyboard dismissal after non-owner input

Focus is initially assigned to the owning view when its Loader completes. KWin can later activate
an empty non-owning view after a click or touch on that output. Every Loader remains a keyboard
focus scope with an Escape handler that calls the shared state's existing animated close path.
Only the owner loads a TaskSwitcher; the other outputs can dismiss it without constructing task
models or taking ownership. The loaded switcher's own Escape handler still handles owner input.

### Native view opacity

Every Loader updates its native view's opacity on completion and ownership changes.
The owner remains opaque; other views remain visible and focusable with zero compositor opacity.
This is separate from QML item opacity because the empty native view has an opaque buffer.
The existing queued owner-focus assignment and non-owner Escape handler are unchanged.

This path requires the KWin `OffscreenQuickView::setOpacity()` correction that propagates
opacity to the compositor item, plus correct opaque-region handling for non-unit opacity.
Stock 6.7.5, 6.7.91 and 6.8.2 do not provide both semantics. Matching the version string alone
does not establish this capability.

Before creating touch borders, input spies or task state, initialization reads the constant
`plasmaFusionOffscreenOpacityVersion` property on `QuickSceneEffect`. An integer value of 1 or
later promises both behaviors. Missing, non-integer, zero or negative values leave the effect
idle with a diagnostic; KWin's ordinary edges remain available. The existing version-match
guard still applies. This is compatibility negotiation, not a substitute for matching builds
and native qualification.

## HiDPI card previews and hairlines

Each task card (`src/package/contents/ui/Task.qml`) rounds its `WindowThumbnail` layer through
`shaders/thumbnail.frag` (`thumbnail.frag.qsb`, kept identical to the window switcher's shader),
using derivative anti-aliasing (`float aa = max(fwidth(d), 0.001); 1.0 - smoothstep(-0.5 * aa, 0.5 * aa, d)`)
for a crisp 1-device-pixel corner ramp at any scale factor. The card's outer hairline border scales
with `Window.window.devicePixelRatio` via `Math.max(1, Math.floor(dpr + 0.25)) / dpr`.

## Qt 6.12's QML compiler

Qt 6.12.0 rejects a typed function parameter that its compiler initializes as a binding: one with
a default value, or one that a default in the same parameter list reads. The message is "Type
annotations on default parameters are not supported."; Qt 6.11 ignored the type there. Plasma
Mobile's `TaskList.setTaskOffsetValue(value: int, immediately = false, taskEasing = ...)`, whose
easing default reads `value`, was such a function, so KWin could not load the effect on Qt 6.12
("Type TaskList unavailable"). The easing's default is now worked out in the body, first, with the
`value: int` conversion unchanged. `tools/checks/qml-compile.sh` compiles every QML source file
with Qt's own compiler, in `tools/build.sh` and in CI's job on the newest Qt (Arch), where this
function is rejected.

Checked on 2026-12-10 with KWin 6.8.4 and Qt 6.12.1 (Arch), in two private sessions
(`tools/vsession/vsession.sh`) with the effect enabled and its package in the session's own data
directory: with 0.9.0's `TaskList.qml` KWin logged the load failure and `isEffectLoaded
plasmafusion_navigation` answered false; with this one, no failure and true. On that stock KWin
the effect then stays idle (no offscreen-opacity capability), so the gestures themselves were not
run on Qt 6.12.

## Verification

Build with the matching existing build image, or the dependencies in the package's CMake file:

```
cmake -S packages/navigation-cpp -B build/navigation -G Ninja \
    -DCMAKE_BUILD_TYPE=RelWithDebInfo -DBUILD_TESTING=ON
cmake --build build/navigation
DESTDIR="$PWD/build/navigation-install" cmake --install build/navigation
ctest --test-dir build/navigation --output-on-failure
```

The `navigation-capability` test checks the accepted property values and types without starting
a compositor. It can also be built independently with `cmake -S packages/navigation-cpp/tests
-B build/navigation-capability`, then built and run with CTest. The compiled CI lane requires
this test to be registered. Real startup and missing-capability fallback need the native lane.

`packages/navigation-cpp/tests/vsession/scenario-outputs.sh` is an automated real-KWin regression.
It requires a private `tools/vsession` session, 1280x800 at scale 1, tablet mode on and a matching
navigation install in the seed. Copy the repository's tools to `~/pf-tools`. Put two integers in
`~/navigation-case`: target output index, and count of control windows on the other output.
An optional third field selects `none` (default), `click` or `touch` on the non-owning output.
As with `packages/apppairs/tests/vsession/make-seed.sh`, put the effect under
`~/.local/share/kwin/effects` and its native QML module under `~/pf-qml`, with `QML_IMPORT_PATH`
in the seed's `.config/pfv-env` naming that session's absolute `~/pf-qml` path.

Run one output with `0 0`; then two outputs with `0 0`, `1 0`, `0 2` and `1 2`. The regression
asserts that a slow swipe stays open, control windows remain unminimized, Escape closes the
switcher, and disabling the owning output closes the effect. Repeat on both supported KWin
build/test images. This is an integration test, not an offline CTest: it needs a compositor,
virtual outputs and emulated native input. Do not run it against a logged-in desktop.

For each two-output case, also run with the third field set to `click` and `touch`. The scenario
requires the switcher to remain open after that input, then close on Escape. This covers both
empty and populated non-owning outputs without relying on which scene has keyboard focus.

The scenario requires successful D-Bus queries for dismissal, a confirmed second opening before
output removal, and an output snapshot confirming that the owner was removed. Its offline
failure-injection checks need no compositor:

```
python3 packages/navigation-cpp/tests/test_scenario_outputs.py
```

The first-frame, state and runtime-log oracles have separate offline regressions:

```
python3 packages/navigation-cpp/tests/test_first_frame.py
python3 packages/navigation-cpp/tests/native-input/test_wait_state.py
python3 packages/navigation-cpp/tests/test_runtime.py
```

The runtime checker inspects a separate `dbus.log` when present and rejects unreadable bus logs.
Callers using the split-log session runner can require it with `require_bus_log=True`; older
evidence with bus diagnostics in `kwin.log` remains readable by default.

`tests/native-input` is an optional private-session probe, not part of the installed module.
It requires the matching KWin source tree for test-only rendering headers. It checks native
view initialization, the first matching framebuffer and the actual Qt focus object. A separate
synthetic TextInput fixture exercises preedit, commit and key routing; it is not a production
navigation field or a physical input-method qualification. Its README describes the boundary.
The Fedora RPM workflow runs the offline regression oracles. Native rendering and input
qualification still require a private compositor with the corrected KWin dependency.

## Remaining visual blocker

The window-state and dismissal checks do not establish visual passthrough on other outputs.
Private corrected-KWin integration must also check before/after captures, initial composition,
input and output lifecycle. Keep this change in draft until that qualification is complete
and the KWin prerequisite has a supported delivery path; no fixed release is assumed here.
