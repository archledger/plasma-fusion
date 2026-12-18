<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Copy text's selection overlay: `plasma-fusion-copytext-overlay`

Status: new in the release after 0.5.0 (the owner's request of 2026-10-17: copy text from the screen
as NormCap does it, one click, a box, done; the research, the CopyText board and the prototype's
measurements approved the same day). Extended for 0.11.0 (2026-12-17) with a unified mode strip
covering OCR Text (with inline language selection), Pin-to-Screen floating screenshots, an OKLCH
freeze-zoom color picker, and in-process QR/barcode decoding. Package `plasma-fusion-copytext` (the
fifth compiled part).
Last edited 2026-12-17.

## What it is

Copy text from the screen (docs/parts/device.md, "Copy text from the screen") takes an area of the
screen and puts its text on the clipboard. Its helper, `plasma-fusion-copytext` (a script in the
main package), used Spectacle's selection: Spectacle starts from scratch for every capture, about
2.5 s on the test laptop and 1 s on the UX5406SA before the selection shows. This program is a
selection of Plasma Fusion's own that stays running, so it shows at once:

1. **Start** (`org.plasmafusion.CopyTextOverlay`, `/`, `Start()` or `StartMode(mode)` on the session
   bus): `Start()` remains 100% backward-compatible and opens in `"ocr"` mode; `StartMode(mode)`
   accepts `"ocr"`, `"pin"`, `"color"`, or `"qr"` (unknown/empty defaults to `"ocr"`). It takes a
   picture of every screen through KWin (`org.kde.KWin.ScreenShot2.CaptureScreen`, at native
   resolution, without the pointer; KWin 6.7.5 writes the raw image into a pipe passed with the call
   and answers with its width, height, stride, format and scale) and shows one window per screen
   over everything (LayerShellQt, the overlay layer, all four edges, the keyboard to itself): the
   screen as it was at the click under the veil (clear with no veil in Color mode), the hint in the
   island's black 46 px from the top, and the pure-`QtQuick` mode strip directly beneath it
   (**Text** `1`, **Pin** `2`, **Color** `3`, **QR** `4`, plus mode-contextual OCR language or color
   format pills, hidden while drawing a box). Nothing moves while a box is drawn.
2. **Modes:**
   - **Text (`1`, default):** the CopyText board box (clear inside, 2 px `#5b9dff` edge, soft accent
     halo). As the drag ends, `nativeArea()` crops native pixels into a `0700` directory in the
     runtime directory, the overlay windows close, and `plasma-fusion-copytext --image FILE` (plus
     `--lang SPEC` when an explicit language selection is active) reads, copies and notifies; the
     directory is removed when the helper ends. Installed Tesseract languages are enumerated
     asynchronously (`tesseract --list-langs`) so `Start()` and Wayland paint never block, and 1–4
     selected languages persist to `spectaclerc [General] ocrLanguages` via `KF6::ConfigCore`.
   - **Pin (`2`):** crops native pixels from the captured screen, closes the overlay immediately
     (freeing full-screen capture buffers so subsequent `Start()`/`StartMode()` works while pins stay
     open), and opens a frameless `QQuickWindow` on `LayerShellQt::Window::LayerTop` anchored
     `Top|Left` at the exact logical selection position on the origin `QScreen`
     (`exclusiveZone(-1)`, `KeyboardInteractivityOnDemand`, `image://pin/<id>` provider). Drag
     repositions via clamped `setMargins()` with delta accumulation; wheel or `+`/`-` zooms
     `0.25x–4.0x` clamped to screen bounds (`0` resets); `Shift+wheel` or the hover toolbar button
     adjusts opacity `0.30–1.00` (step `0.10`); hover toolbar and shortcuts provide Copy (`Ctrl+C`
     + Plasma OSD `"Screenshot copied"`), atomic PNG Save (`Ctrl+S` into
     `Pictures/Screenshots/plasma-fusion-pin-YYYYMMDD-HHMMSS.png` with collision suffixes + Plasma
     OSD `"Screenshot saved"`), Opacity, and Close (`Esc`, double-click, or `×`). `PinManager`
     bounds active pins to at most 8 windows and 96 MiB uncompressed pixels (evicting oldest or
     refusing an oversized single crop with OSD) and calls `malloc_trim(0)` on close.
   - **Color (`3`):** removes the veil and opens a crisp `15×15` native-pixel nearest-neighbor loupe
     (`image://capture-loupe/<screen>/<serial>/<px>/<py>`, `smooth: false`, auto-flipping near
     screen edges) with exact CSS Color 4 / Björn Ottosson sRGB → OKLCH conversion (achromatic
     `C < 1e-4` clamped to `C=0, H=0`), `#rrggbb`, and `rgb(r, g, b)`. Arrow keys nudge `±1` native
     pixel (`Shift+Arrow` `±10 px`), `Tab` cycles `OKLCH → HEX → RGB`, and click or `Enter`/`Return`
     copies the formatted string via Klipper D-Bus (with `QGuiApplication::clipboard()` fallback)
     and shows a Plasma OSD (`color-picker`), then closes the overlay.
   - **QR (`4`):** crops native pixels and decodes off-GUI via `QtConcurrent::run` using `ZXing`
     (`PF_HAVE_ZXING`, compatible with ZXing 2.2.x and 3.2.x `ReadBarcodes`), falling back to
     `zbarimg --quiet --raw` on a `0700` temp PNG (4 s timeout) when built without ZXing. **Never
     auto-opens URLs or URIs**: valid UTF-8 text is copied via Klipper D-Bus and shown in a
     sanitized plain-text Plasma OSD (stripping ANSI/C0/C1/BiDi controls and explicitly noting
     `(URL not opened)` for `http://`/`https://` payloads); binary or non-UTF-8 payloads report
     format and byte length without touching the clipboard.
   Esc, a click without a drag (in box modes), or a box under 4 px end the overlay without a word. A
   second `Start()`/`StartMode()` while the overlay is open, or while the helper or QR decoder is
   still running, does nothing.
3. **Waiting:** the program stays on the bus with no window. It draws with Qt Quick's software
   renderer: one still picture, a veil and a box, as fast as the GPU renderer and without keeping
   the GPU driver's memory (below). After each use it gives the freed memory back (glibc's
   `malloc_trim`).

When KWin refuses the pictures (the desktop file missing, another compositor) it runs the helper
with `PLASMA_FUSION_COPYTEXT_NO_OVERLAY=1`, which then uses Spectacle's selection as without this
package. Each `Start()` has a capture of its own: a picture that KWin still sends after a refusal
ended it is dropped, not kept until the next press. It goes the helper's way too when it has the
pictures but cannot make one window of them (the QML gives no window, a runtime error): it says
"no overlay window" in the journal, and the next `Start()` asks KWin again. "shown in" is said only
once a window is up (the release tests take that line as the overlay seen). 0.6.0 said it either
way, and the overlay then stayed busy with no window: every later `Start()` did nothing until it was
restarted.

Pending capture pipes own their read descriptor until a successful reply transfers it to the
background image reader. Destroying a capture before a delayed reply closes the descriptor;
disconnecting the receiver alone is not sufficient. This also covers a new Start replacing an
earlier capture after a partial refusal, without changing the capture or fallback interfaces.

## Starting it

- **On demand:** the package installs `org.plasmafusion.CopyTextOverlay.service` in the session
  bus's service directory (`share/dbus-1/services`). The helper calls `Start()` first; the bus
  starts the program on that first call and the program stays. Nothing runs before copy text is
  first used, and there is nothing to set up or undo per user. Without the package (or with the
  helper's `PLASMA_FUSION_COPYTEXT_NO_OVERLAY`) the call fails at once and the helper uses
  Spectacle; it hands over only where `tesseract` is installed, as nothing could read the area
  otherwise.
- **KWin's permission:** ScreenShot2 is restricted. KWin allows it to a process whose executable is
  the first word of `Exec=` in a desktop file that lists
  `X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2` (KWin 6.7.5 `utils/serviceutils.h`,
  the canonical path), as plasmashell's and Spectacle's do.
  `org.plasmafusion.copytextoverlay.desktop` is that file (hidden from menus, as plasmashell's); its
  `Exec=` and the D-Bus service's are written by CMake from `PF_HELPER_DIR`, so both name the
  installed program (the spec checks both). A script cannot be given the permission safely (it would
  go to its interpreter, every Python program); hence a compiled part.
- **NixOS:** the program is not wrapped (nixpkgs' KWin patch unwraps `.NAME-wrapped` for its Wayland
  checks only, not for this D-Bus one); the module lists the package in `services.dbus.packages`.
  The bus starts the program from its own store path, where nothing else of Plasma Fusion is, so the
  package links the shared package's helper beside it. Not run on NixOS (docs/parts/nixos.md).

## Files

| File | What |
|---|---|
| `packages/copytext-cpp/CMakeLists.txt`, `src/CMakeLists.txt` | ECM project: `copytextcore` (static library: KWin's picture, box arithmetic, OKLCH color picker, QR/barcode decoder, OCR language store), `copytextoverlay` (static library: the overlay, PinManager and compiled QML module `org.plasmafusion.copytextoverlay`), both shared with tests; executable, desktop and D-Bus service files, `built-against/copytext` |
| `src/capture.h`, `src/capture.cpp` | `ScreenCapture` (CaptureScreen, the pipe read off the main thread) and `readRawImage()` |
| `src/area.h` | `nativeArea()`: maps logical selection rectangles to native pixels using exact `picture / windowSize` ratios (falling back to DPR when no window size is supplied) so fractional HiDPI scales like `2880×1800 @ 1.75×` (`1646×1029` logical) have zero coordinate drift |
| `src/colorpicker.h`, `src/colorpicker.cpp` | Exact CSS Color 4 sRGB → OKLCH conversion, Hex/RGB formatting, exact `nativeWidth / windowWidth` & `nativeHeight / windowHeight` logical↔native pixel mapping (`nativePixelForLogical()`, `logicalPosForNativePixel()`), and `15×15` loupe patch extraction |
| `src/barcode.h`, `src/barcode.cpp` | In-process `ZXing` (2.2.x & 3.2.x compatible) QR/barcode decoding with `zbarimg` fallback, binary payload guard, ANSI/control/BiDi preview sanitization, and non-opening URL OSD messaging |
| `src/ocrlang.h`, `src/ocrlang.cpp` | Async `tesseract --list-langs` enumeration, `--lang` spec validation/formatting, and `spectaclerc [General] ocrLanguages` persistence via `KF6::ConfigCore` |
| `src/pin.h`, `src/pin.cpp` | `PinManager` and `PinImages` (`image://pin/<id>`): `LayerTop` floating screenshots, clamped drag/zoom/opacity, atomic PNG save, 8-pin / 96 MiB bounds, `malloc_trim(0)` |
| `src/overlay.h`, `src/overlay.cpp` | `Overlay`: `Start()` / `StartMode()`, windows (LayerShellQt), loupe provider, mode dispatch, Klipper/OSD D-Bus calls, hand-over to the helper, Spectacle fallback |
| `src/main.cpp` | the bus name, the software renderer, `--now [--mode ocr|pin|color|qr]` |
| `src/qml/Overlay.qml`, `src/qml/PinWindow.qml` | Pure `QtQuick` + `QtQuick.Shapes` + `QtQuick.Window` overlay (mode strip, loupe, OCR language chips, DPR-snapped `hairline` borders) and floating pin window (full-bleed image with overlay `hairline` border and zero 1 px inset resampling blur, rendering at `1:1` physical pixels at `100%` zoom whenever the capture meets or exceeds the `16×16` logical minimum pin size) |
| `data/org.plasmafusion.copytextoverlay.desktop.in`, `data/org.plasmafusion.CopyTextOverlay.service.in` | KWin's permission; the bus's on-demand start |
| `tests/coretest.cpp`, `tests/overlaytest.cpp`, `tests/capturetest.cpp`, `tests/flowtest.cpp`, `tests/featurestest.cpp` | `copytext-core`, `copytext-overlay`, `copytext-capture`, `copytext-flow`, `copytext-features` (QTest) |
| `tests/fakekwin.h`, `tests/fake-helper.sh` | the stand-ins for KWin's ScreenShot2 and for the helper |
| `tests/vsession/scenario-overlay.sh` | the program in a private session (below) |

## Build

```
cmake -S packages/copytext-cpp -B build/copytext -G Ninja -DBUILD_TESTING=ON
cmake --build build/copytext
QT_QPA_PLATFORM=offscreen ctest --test-dir build/copytext --output-on-failure
```

Needs Qt 6.8 (Core, Concurrent, DBus, Gui, Qml, Quick), KDE Frameworks 6.10 (I18n, Config),
LayerShellQt (Plasma's `layer-shell-qt`), and optionally `ZXing` (`zxing-cpp`; without it QR
decoding falls back to `zbarimg` at run time, and positive QR decoding CTest cases require either
`ZXing` at build time or `zbarimg` in `PATH`); at run time only the QtQuick, QtQuick.Shapes and
QtQuick.Window QML modules (zero `QtQuick.Controls`/`Layouts`/`Dialogs` dependencies) and Tesseract.
`-DPF_HELPER_DIR=` sets where the program goes (default `PREFIX/libexec/plasma-fusion`). Packages:
Fedora `plasma-fusion-copytext` (Requires qt6-qtdeclarative, layer-shell-qt, tesseract; BuildRequires
`cmake(ZXing)`; its QML gets a time stamp derived from its sources, as Quick Look's), Debian
`plasma-fusion-copytext` (layer-shell-qt, the qml6-module-qtquick* packages, tesseract-ocr;
Build-Depends `libzxing-dev`), Arch `plasma-fusion-copytext` (the helper directory is
`/usr/lib/plasma-fusion` there; depends on `kconfig` and `zxing-cpp`), Nix `plasma-fusion-copytext`
(`dontWrapQtApps = true` preserved; adds `kdePackages.kconfig` and `pkgs.zxing-cpp`). The main
package recommends it (Arch: optdepends).

## Tests

- `copytext-core` (`tests/coretest.cpp`, ctest; CI `compiled`, `sanitizers` and `coverage`): KWin's
  raw picture through a real pipe (rows with a stride above the row, the scale kept), and every
  doubt refused (a short read, a stride under the row, no format, an unknown one, no width, a type
  other than raw); rows of 20 KiB written slowly in pieces of 1000 bytes arrive whole (a pipe hands
  over what is there; Qt's `QFile::read()` reads on to the full length, Qt 6.11
  `QFSFileEnginePrivate::readFdFh`); no scale (KWin before version 4) reads as 1; the box in native
  pixels at scale 1, 2 and 1.75 (every pixel the box touches) and past the picture's edge.
- `copytext-overlay` (`tests/overlaytest.cpp`, offscreen, the software renderer): the QML against
  the board: the hint 46 px from the top, 32 px high, centred within half a pixel, gone once the
  drag starts; the veil's colour over the picture outside the box, the picture clear inside, the
  accent edge beside it; a drag chooses its box (downwards and upwards), Esc, a click and a box
  under 4 px cancel without choosing; mode switching (`1`/`2`/`3`/`4`, veil cleared in Color mode,
  toolbar hidden while drawing); Color picker loupe visibility, `Tab` format cycling, `Arrow` /
  `Shift+Arrow` nudging and `Return` picking; inline OCR language dropdown toggle and chip
  selection.
- `copytext-features` (`tests/featurestest.cpp`, offscreen, software renderer; registered in
  `tools/tests/ctest-required.sh`): OKLCH/Hex/RGB conversion accuracy (primaries + white/black/gray
  achromatic `C=0, H=0` clamping) and DPR `1×`/`1.75×`/`2×` pixel sampling + `15×15` loupe edge
  clamping; deterministic in-code Version-1 QR decoding for plain text and `https://` URLs (verifying
  `(URL not opened)` OSD wording and never opening URLs), blank image handling, ANSI/C0/C1/BiDi
  preview sanitization, and NUL/invalid-UTF-8 binary payload protection; `PinManager` caps (8-pin
  oldest-first eviction, 96 MiB memory eviction, >96 MiB single-crop refusal with OSD), sub-pixel
  drag accumulation & bounds clamping, `0.25x–4.0x` zoom clamping, `0.30–1.00` opacity clamping, and
  atomic `QSaveFile` PNG collision suffixes; `OcrLanguageStore` parsing, spec validation, 1–4 cap,
  `spectaclerc` round-trip in isolated `XDG_CONFIG_HOME`, and async `QProcess` refresh.
- `copytext-capture` (`tests/capturetest.cpp`, ctest under dbus-run-session): a stand-in for KWin's
  ScreenShot2 on the private bus answers CaptureScreen as KWin 6.7.5 does; the picture arrives with
  its size, scale and pixels, asked for by the screen's name, at native resolution, without the
   pointer; KWin's refusal ends in `failed()`. Twenty delayed replies completed normally and
   twenty captures destroyed before their replies each leave the process's descriptor count
   unchanged. The fake service uses a separate D-Bus connection so deferred replies exercise the
   real asynchronous path rather than Qt's local-call shortcut.
- `copytext-flow` (`tests/flowtest.cpp`, ctest under dbus-run-session): the overlay itself with the
  stand-in for KWin, FakeKlipper, FakeOsd, offscreen on two screens (DP-1 at scale 2, HDMI-1 at
  scale 1), and a stand-in for the helper: `Start()` OCR box hand-over on both screens, cancel,
  concurrent `Start()` guards, refusal/no-window Spectacle fallback, plus `StartMode("pin")`
  (floating pin stays open while subsequent `Start()` works), `StartMode("color")` (OKLCH copy via
  Klipper D-Bus + `color-picker` Plasma OSD), `StartMode("qr")` (synthesized URL QR decoded off-GUI,
  copied via Klipper, `(URL not opened)` OSD), and explicit `--lang` forwarding to the helper.
- All pass with `-Werror` and under AddressSanitizer and UndefinedBehaviorSanitizer with leak
  detection (`tools/sanitizers/run.sh`, Fedora 44 container, 2026-10-18). Line coverage
  (`tools/tests/coverage.sh cpp:copytext-cpp`, docs/parts/coverage.md): 82.2 % (189 of 230),
  `main.cpp` not at all (the program's start runs only in a session, below). The RPMs build with the
  new package and rpmlint reports 0 errors over all 14 packages (its one warning, no-documentation,
  as the decoration's and Quick Look's).
- The helper's side: `packages/copytext/tests/helper-unit.sh` (CI `build`, 32 checks): the overlay
  on the bus gets `Start()` and nothing else runs; its way back
  (`PLASMA_FUSION_COPYTEXT_NO_OVERLAY`) is Spectacle's capture; `--image FILE` reads that picture
  with no capture and leaves it to its owner; `--image` without a picture exits 2.
- `tests/vsession/scenario-overlay.sh`: the program in a private session (the real KWin, Tesseract
  and Klipper; the setup's Meta+Shift+T), installed as the packages install it: its desktop file and
  its D-Bus service file. 2026-10-17, the UX5406SA (Fedora 44, Plasma 6.7.5, Intel GPU), 2880 x 1800
  at scale 1.75: 8 checks pass - the overlay does not run before the first copy text; the first
  starts it and it shows 235 ms after the helper started (its own start included); Meta+Shift+T, a
  drag around a line, released: exactly that line on Klipper's clipboard, "Text copied", the overlay
  gone; Esc: gone, nothing copied or said. Later uses: the overlay 74-96 ms after the helper
  started, Spectacle's selection 888-1063 ms on the same machine, measured the same way; memory
  after a use 72-92 MB, no CPU while it waits. Earlier runs of the same scenario (the program
  started by hand): scale 1 and two screens on the UX5406SA, all copy checks pass; the ThinkPad
  (scale 1): the overlay 43-54 ms after the hand-over. The GPU renderer against the software one
  (2880 x 1800): 90-100 ms against 71-89 ms to the overlay, 120-140 MB against 74-95 MB after a use:
  hence the software renderer. The private session's bus finds the D-Bus service file only with
  `XDG_DATA_HOME` set to the private HOME's (tools/vsession/vsession.sh: dbus-daemon takes the home
  from the account database).
- Red runs (2026-10-17, Fedora 44 container), one change at a time, each failing its test:
  `copytext-overlay` - a 12.5 px `font.pixelSize` (the prototype's first run: the QML did not load
  and the overlay never showed), the hint at 40 px, the hint kept while drawing, the veil over the
  box, a click choosing, no Esc, the edge in another colour; `copytext-core` - the box rounded
  instead of every pixel it touches, the box not kept inside the picture, the stride ignored, the
  scale dropped, the type not checked; `copytext-capture` - a logical-resolution picture, the
  pointer included; `copytext-flow` - the box at scale 1, the first screen's picture for every box,
  a second `Start()` starting again, the way back without its variable or once per screen, the
  private directory kept, another D-Bus interface name, the windows without their geometry, the
  helper run on a cancel, the directory's mode (the stand-in reporting 755), `Start()` not waiting
  for the helper, a picture kept after a refusal (and the overlay before these two, both cases);
  `copytext-core` again - one `read()` per row instead of `QFile::read()`. The window's screen alone
  (`setScreen()` without the geometry change) passes offscreen, where the geometry places the
  window: the layer shell's choice of output shows only on Wayland (the two-screen session run
  below). The helper's unit test against main's helper: three of the four new cases fail (the
  fourth, the way back to Spectacle, is main's behaviour).

Not verified: by a person on a real screen (how the box follows the pointer with the software
renderer: the ThinkPad's live session once it can be charged), NixOS, KDE neon and Arch at run time
(their packages build in CI's package jobs), and a screen added while the program waits (its windows
are made at each `Start()` from the screens there are then).
