# Quick Look: `plasma-fusion-quicklook` (Space in Dolphin)

Status: shipped since 0.6.0, extended in 0.11.0 with streaming archive listings, rendered Markdown,
and CSV/TSV tables, and with embedded audio track selection in `MediaViewer.qml`. Package
`plasma-fusion-quicklook` (the fourth compiled part). Last edited 2026-12-21.

## What it is

macOS's Quick Look (spacebar preview; bugs.kde.org 272539, "Instant preview like OSX", 8
duplicates): select files in Dolphin, press Space, and a window shows what is in them without
opening them.

| Kind (`QuickLookItem::kind`) | How it is decided | Viewer |
|---|---|---|
| `image`, `animation` | an `image/*` type (or one a Qt image plugin reads, Krita's for one) that `QImageReader` can read; more than one frame: `animation` | `ImageViewer.qml`: centred on device-pixel boundaries (`Window.window.devicePixelRatio`), comparing physical `imageSize` against physical viewport size (`width * dpr`, `height * dpr`) so small and medium rasters render at crisp `1:1` native pixels (`imageSize / dpr` logical) rather than upscaling in `Image.Pad`; larger non-SVG rasters cap `sourceSize` to `min(imageSize, ceil(displaySize * dpr))` along the constraining axis while SVGs rasterize at full physical viewport resolution; GIF/WebP animations play |
| `pdf` | `application/pdf` | `PdfViewer.qml`: Qt PDF (PDFium), the pages one under the other at the window's width, fitted again when the window is resized until the user zooms (a pinch) |
| `archive` | explicit archive MIME allowlist (`zip`, `tar`, `tar.{gz,bz2,xz,zst}`, `7z`, `cpio`, `ar`, `deb`, `rar`), explicitly excluding ZIP-backed document/app containers (`.odt`, `.ods`, `.odp`, `.docx`, `.xlsx`, `.pptx`, `.epub`, `.jar`, `.apk`) | `ArchiveViewer.qml`: streaming `libarchive` listing off the GUI thread (zero extraction to disk, never follows symlinks), bounded to 2,000 entries / 64 MiB compressed read / 256 MiB decompressed skip, with path/symlink sanitization (traversal, NUL, C0/C1, ANSI, BiDi) and plain-text copy |
| `markdown` | `text/markdown`, `text/x-markdown`, or `.md`/`.markdown`/`.mkd` passing BOM-aware `!looksBinaryFile()` | `MarkdownViewer.qml`: GitHub-flavored Markdown rendered via `QTextDocument` (`MarkdownNoHTML`), first 256 KiB, palette-aware styling, all image formats replaced with plain `[alt]` placeholders, non-`http(s)://` links stripped, process-wide deny-all `OfflineNetworkAccessManager`, **Rendered / Source** toggle (`M` or click) with KSyntaxHighlighting in Source mode |
| `csv` | `text/csv`, `text/tab-separated-values`, or `.csv`/`.tsv` passing BOM-aware `!looksBinaryFile()` | `CsvViewer.qml`: pure C++ RFC 4180 parser (multiline quoted fields, `""` escapes, CRLF/LF/CR, ragged rows, unclosed EOF quotes), fixed `\t` on TSV and quote-aware `,`/`;`/`\t`/`\|` auto-detection on CSV, BOM-aware UTF-8/UTF-16/UTF-32/Latin-1 decoding, bounded to 512 KiB / 2,000 rows / 100 columns / 4,096 chars per cell, frozen horizontally-synchronized header row + virtualized `ListView` |
| `text` | inherits `text/plain` (or text extension with Unicode BOM) and passes BOM-aware `!looksBinaryFile()` | `TextViewer.qml`: fixed-width font, KSyntaxHighlighting colours for the file name's language (dark or light theme by the window's colours), the first 512 KiB (ending at a line break; one longer line ends before the character the limit cut) with a note when cut; BOM-aware UTF-8/UTF-16/UTF-32, else Latin-1 |
| `audio`, `video` | `audio/*`, `video/*` | `MediaViewer.qml`: Qt Multimedia, plays at once; a song shows its cover (KIO's thumbnail) or icon; play/pause, position, and a native **Audio track** selector shown only when several audio tracks are embedded (switching in place without losing position or play/pause state, resetting on file change, rendering sanitized one-based numbers and embedded labels as plain text, and directing to **Open with** when playback or track selection is unavailable) |
| `folder` | a directory | `FolderViewer.qml`: icon and name; the details give the items in it and KIO's size of everything below |
| `file` | anything else (including `.odt`/`.docx`/`.epub`/`.jar`/`.apk`) | `FileViewer.qml`: KIO's thumbnail (the thumbnailers Dolphin uses: documents, fonts, comics...) or the type's icon, the name and type; also in place of a viewer whose Qt module is missing (a PDF without Qt PDF), asking KIO for the thumbnail then |
| `missing` | gone since it was selected | `FileViewer.qml`: "This file is no longer there" |

The window's title is the file's name ("beta.txt (2 of 5) — Quick Look" with several files).
Above the viewer: previous/next (several files), "2 of 5", the name, **Open with <application>**
(the type's preferred application, `KIO::OpenUrlJob`; the window closes once it is started), Close.
Below: the type, the image size, the size, the modified time, and the viewer's own facts (pages,
lines, the length of a song).

Keys: Space or Esc closes, Left/Up and Right/Down go through the files (round), Enter opens the
shown one, Ctrl+C copies the selected text or viewer listing/table, M toggles Rendered/Source in
Markdown view. Most viewers keep no keyboard focus so Space, Esc, and arrow navigation remain with
the window; in `MediaViewer.qml`, whenever a playback control holds active focus (whether reached
by Tab or by pointer/touch click), `Main.qml` yields only the shortcuts that conflict with that
control: Space stays with Play/Pause (toggling playback) or Audio track (opening or confirming its
menu), Left/Right stay with the horizontal position slider (seeking), Up/Down stay with Audio
track, and while the track menu is open (including a pointer-opened menu) Escape, Enter/Return,
Space, and arrows operate the menu so Escape dismisses it before closing the preview and Enter
selects the track without opening the file externally. Non-conflicting keys remain with the window
(for example Escape and arrows on Play/Pause, Space/Escape/Enter/Up/Down on the horizontal slider,
and Escape/Left/Right/Enter on the closed selector), and outside focused transport controls Space,
Esc, Enter, and arrows keep their default window and Dolphin behavior.

The thumbnails KIO made are requested with `KIO::PreviewJob::setDevicePixelRatio(dpr)` (resolved
from the active window or `QGuiApplication::devicePixelRatio()`, clamped `>= 1.0`) so `2.0×`
displays receive crisp up-to-1024-physical-pixel thumbnails; they are kept while their file is in
the preview (`Thumbnails`, the image provider's store) and dropped with it when another selection
replaces it.

One preview at a time (`KDBusService::Unique`): a second start hands its files to the first, and
the same files again close it, so Space on the same selection in Dolphin closes the preview as in
macOS; another selection replaces it and the window comes to the front with the second start's
activation token. Local files only (`X-KDE-Protocols=file`; remote ones are left out, as Dolphin's
own maintainers want for now, see "Upstream").

The window uses Qt Quick Controls in the desktop style (`org.kde.desktop`) with Kirigami.
Every viewer uses Kirigami's window background so text stays readable even when the platform
theme leaves the default background light in a dark colour scheme.

## Starting it

- **Context menus:** `plasma-fusion-quicklook.desktop` in `kio/servicemenus` adds "Quick Look"
  (`document-preview`) for every local file and folder (`MimeType=all/all`) to the context menus of
  Dolphin and the desktop.
- **Space in Dolphin:** Dolphin 26.04 and later (commit db49ac4e, KIO 6.24
  `KFileItemActions::createServiceMenuActions()`) list every service-menu action among Dolphin's
  shortcuts ("Context Menu Actions"), this one as
  `servicemenu_plasma-fusion-quicklook.desktop::quicklook`. Dolphin gives a window shortcut on Space
  the key while its view has focus and no type-ahead search runs (`handleSpaceAsNormalKey`). Its own
  default for Space is "Select Files and Folders" (`toggle_selection_mode`); two actions on Space
  would be ambiguous and neither would run. The setup (`tools/device/fusion-config.sh`,
  `ensure_quicklook_space`, docs/parts/device.md) therefore gives Space to Quick Look and takes it
  from selection mode, which keeps its toolbar button and menu entry. With nothing selected Space
  does nothing (KIO runs a service-menu shortcut only on a selection; Dolphin MR !1470 would toggle
  selection mode there, which a service menu cannot). Dolphin starts with its first file current
  but not selected: a click (or a key that moves the current file) selects one. Fedora 44 (Dolphin 26.08.1,
  KIO 6.31), Arch (26.08.2), Debian testing (26.08.0, KIO 6.30) and Ubuntu 26.10 (26.08.1, KIO 6.29)
  all have it (2026-10-15).
- From a terminal: `plasma-fusion-quicklook FILE...`.

## Upstream

Dolphin MR !1470 (open, "Wait-for-stable-branching") sends Space on a selected file to Kiview, a
preview program over D-Bus; Dolphin's maintainers will merge it only once Kiview is a KDE
application in Gear (2026-10-01/02), and Kiview (GPL-3.0-or-later) is not packaged by the
distributions. Two in-Dolphin previews (!1455, !1209) were closed. When Dolphin has a Space preview
of its own, the setup should stop taking Space from selection mode (not done yet: Dolphin has none
on 2026-10-15).

## Files

| File | What |
|---|---|
| `packages/quicklook-cpp/CMakeLists.txt`, `src/CMakeLists.txt` | ECM project: `quicklookcore` (static library shared with unit and fuzz tests), the program with its QML compiled in (`qt_add_qml_module`, `org.plasmafusion.quicklook`), the two desktop files, `built-against/quicklook` |
| `src/quicklook.h`, `src/quicklook.cpp` | `QuickLookItem` (classification, facts, decoded text/Markdown, async archive scan, CSV/TSV table, folder size, thumbnail, preferred app, cancellation) and `QuickLookSession` (files, current index, second Space, opening, test report) |
| `src/textdecode.h`, `src/textdecode.cpp` | BOM-aware binary probe and stateful UTF-8/UTF-16/UTF-32/Latin-1 text decoder stripping leading BOM and stray NULs |
| `src/archivelist.h`, `src/archivelist.cpp` | `libarchive` streaming reader with custom bounded read/seek/skip callbacks, path/symlink sanitizer, MIME allowlist, and `ArchiveModel` |
| `src/markdown.h`, `src/markdown.cpp` | `QTextDocument` GFM renderer (`MarkdownNoHTML`), post-parse image/link sanitizer, and palette-aware HTML styling |
| `src/csv.h`, `src/csv.cpp` | RFC 4180 CSV/TSV parser, quote-aware delimiter auto-detection, bounded `CsvTableModel`, and width estimation |
| `src/offlinenetwork.h`, `src/offlinenetwork.cpp` | Deny-all `QQmlNetworkAccessManagerFactory` installed on `QQmlApplicationEngine` so QML previews can never issue network requests |
| `src/thumbnails.h`, `src/thumbnails.cpp` | the thumbnails KIO made, `image://quicklook-thumbnail/<id>` |
| `src/main.cpp` | command line, single instance and activation, deny-all network factory, the window |
| `src/qml/*.qml` | `Main.qml` and the nine viewers (`Image`, `Pdf`, `Archive`, `Markdown`, `Csv`, `Text`, `Media`, `Folder`, `File`) |
| `data/org.plasmafusion.quicklook.desktop` | the window's name and icon (its Wayland application id), not in the menus |
| `data/plasma-fusion-quicklook.desktop` | the service menu |
| `tests/quicklooktest.cpp` | `quicklook-model` (QTest) |
| `tests/quicklookfuzztest.cpp` | `quicklook-fuzz` (seeded adversarial parser fuzz test honoring `PF_FUZZ_SEED` / `PF_FUZZ_COUNT`) |
| `tests/quicklookviewertest.cpp` | offscreen QTest run by `quicklook-viewers`: keyboard and shortcut ownership, track switching while playing and paused, track rejection, Unicode, accessibility, reflow, and touch |
| `tests/run-viewers.sh` | `quicklook-viewers`: the program and `quicklookviewertest` offscreen on sample files of every kind |

### Media track selection limits (Qt Multimedia)

`MediaViewer.qml` uses Qt Multimedia's native `MediaPlayer.audioTracks` and `activeAudioTrack`
properties without external probing tools or custom container parsers:

- **Container metadata**: Qt 6.11 and 6.12's FFmpeg backend maps stream `title` and `description`
  (Matroska `.mkv`/`.mka` recordings expose embedded track names directly), but does not map MP4
  `handler_name`/`name` tags; MP4 streams fall back to one-based track numbers. A track without a
  name shows only its number, also when it has a language: Qt Multimedia gives the language's name
  in English only (`QLocale::languageToString()`), which would be untranslated text in the label.
- **Backend signals and rejection**: Neither the FFmpeg nor the GStreamer Linux backend emits
  `activeTracksChanged()` when `activeAudioTrack` changes, so `MediaViewer.qml` reads back
  `player.activeAudioTrack` synchronously after switching and on `tracksChanged`/`mediaStatusChanged`
  (without replacing the `ComboBox` model while the labels are unchanged). When FFmpeg fails codec
  creation for an unsupported track (`FormatError`), it mutates `activeAudioTrack` before raising
  the error; `MediaViewer.qml` re-checks failure state after assignment so no false track selection
  remains, and the whole preview shows the error with **Open with** guidance. The player stays in
  that error: moving to another file and back (or opening the preview again) reloads the file from
  its first track. A backend could instead keep playing the previous track without reporting an
  error; the selector then shows that track and an inline note offers **Open with**. No tested
  Linux backend does this, so only review covers that path.
- **Accessibility**: the selector's accessible name carries its label and the current track
  ("Audio track: 2 · Microphone"). Qt Quick names a `ComboBox` after its current text unless a name
  is set, and Qt 6.8 has no `Accessible.labelledBy` to link the visible label instead.
- **Unavailable backend**: `QMediaPlayer::setSource()` clears the constructor's `ResourceError`
  when no backend plugin is loaded (`QFallbackIntegration`). `MediaViewer.qml` checks availability
  before assigning `source` so missing-backend previews fail immediately with **Open with** guidance
  rather than stalling or reporting track `0`.
- **GStreamer immediate seek and switch**: On Qt 6.11's GStreamer backend, `setActiveTrack()` calls
  `seekToCurrentPosition()` using `gst_play_get_position()`. If a track switch happens on the same
  turn as a slider seek before GstPlay processes that seek, GStreamer snaps back to the pre-seek
  position. `MediaViewer.qml` routes slider seeks through `seekTo()` and re-applies only a
  just-requested user seek within an observed 150 ms short-seek window (`Date.now()`, cleared on
  playback state or item changes; a backward wall-clock step or longer gap falls back to normal
  switching with no extra seek) after a successful track change, and again after a further switch
  inside the window because the restored seek is still pending. Settled playing and paused
  switches get no extra seek and no forced playback. A track change more than 150 ms after a seek
  that is still pending does not go back to it.

## Build

```
cmake -S packages/quicklook-cpp -B build/quicklook -G Ninja -DBUILD_TESTING=ON
cmake --build build/quicklook
QT_QPA_PLATFORM=offscreen ctest --test-dir build/quicklook --output-on-failure
```

Needs Qt 6.8 (Core, Concurrent, Gui, Network, Widgets, Qml, Quick, QuickControls2), KDE Frameworks
6.10 (CoreAddons, DBusAddons, I18n, KIO, Service, WindowSystem), and `libarchive` (`pkg-config`);
at run time the QML modules of Kirigami, the desktop style, Qt PDF, Qt Multimedia and
KSyntaxHighlighting. Packages: Fedora `plasma-fusion-quicklook` (BuildRequires `pkgconfig(libarchive)`
and `cmake(Qt6Network)`, Requires those modules, Recommends kio-extras, kf6-kimageformats,
qt6-qtimageformats, qt6-qtsvg, dolphin; the spec gives its QML a time stamp derived from its
sources, as the settings page's, docs/parts/system.md); Debian `plasma-fusion-quicklook`
(`libarchive-dev`, the qml6-module-* packages; KDE neon has the desktop style's module in
`kf6-qqc2-desktop-style`, the alternative it depends on there); Arch `plasma-fusion-quicklook`
(`libarchive`; Qt PDF comes with qt6-webengine there, so it is optional: without it a PDF shows its
thumbnail, the viewer's loader falling back); Nix `plasma-fusion-quicklook` (`pkgs.libarchive`,
wrapped with its QML modules). The main package recommends it (Arch: optdepends).

## Tests

- `quicklook-model` (`tests/quicklooktest.cpp`, ctest; CI `compiled` and `sanitizers`; 46 QTest
  results): every kind (PNG, SVG, text, UTF-16 text, Python, JSON, NUL in `.txt`/`.md`/`.csv`,
  Markdown, BOM Markdown, CSV, TSV, Excel UTF-16 CSV, PDF, WAV, MP4, ZIP, `.tar.gz`, `.7z`, `.odt`
  excluded from archives, folder), EXIF rotation, BOM-aware UTF-8/UTF-16/UTF-32/Latin-1 decoding and
  stray NUL stripping, streaming archive listing (`.zip`, `.tar.gz`, `.7z`), path/symlink traversal,
  ANSI/BiDi/length sanitization, entry/compressed/decompressed-bomb/cancellation caps, corrupt ZIP
  error handling, office/package container exclusion, GFM Markdown rendering with `MarkdownNoHTML`,
  image placeholder stripping, non-`http(s)://` link scrubbing, 256 KiB truncation, deny-all
  `OfflineNetworkAccessManager`, RFC 4180 CSV/TSV parsing (multiline quotes, `""` escapes, bare CR,
  ragged rows, unclosed EOF quotes, semicolon/pipe/tab auto-detection, fixed TSV tab, caps), folder
  size, thumbnails, missing file, and session navigation.
- `quicklook-fuzz` (`tests/quicklookfuzztest.cpp`, ctest; CI `compiled` and `sanitizers`, weekly
  500-round seeded run): exercises BOM decoding, archive path sanitization, adversarial bytes into
  `libarchive`, Markdown HTML security invariants (zero `<img>`, zero `<script>`, only `http(s)://`
  hrefs), and RFC 4180 CSV/TSV bounds with `PF_FUZZ_SEED` / `PF_FUZZ_COUNT`.
- `quicklook-viewers` (`tests/run-viewers.sh`, ctest with a short private `XDG_RUNTIME_DIR`,
  no-activation private D-Bus session config, isolated PipeWire/PulseAudio/ALSA environment, and
  `LC_ALL=C.UTF-8` with any inherited `LANGUAGE` and `QT_QUICK_CONTROLS_STYLE` removed, as the
  checks read English text and the desktop style's controls): the program offscreen with
  `--test-report` shows sixteen samples in turn, adding synthetic pure-Python Matroska files
  (`recording.mkv` with 3 PCM tracks including a silent unnamed track tagged German, which keeps
  the plain "Track 3" label; `recording-edge.mka` verifying duplicate labels and plain-text
  ANSI/BiDi/HTML sanitization; and `silent-video.mkv` verifying video-only hiding) alongside
  `tone.wav` (single-track selector hidden), `archive.zip`
  (`archiveViewer` with entries and plain-text copy), `readme.md` (`markdownViewer` Rendered +
  Source toggle, remote image stripped, plain-text copy), `table.csv` (`csvViewer` semicolon UTF-8
  headers/rows and CSV copy), `letter.odt` in `fileViewer` with its KIO thumbnail, a
  no-multimedia-backend `qt.conf` fallback run with `QT_PLUGIN_PATH` unset (immediate error, no
  false selection), `--test-unavailable text` fallback, 4/3 and 2x scaled picture checks,
  single-instance D-Bus switching across media and document viewers, `quicklookviewertest` (real
  Qt key, pointer and touch events verifying menu selection with Enter, menu dismissal with Escape
  before closing, pointer focus on Play/Pause and pointer and touch focus on Audio track with
  post-click Space and keyboard menu handling, switching files outside the selector, Dolphin's
  Space and Enter actions, seeking with Left/Right and the 150 ms expiry of a pending seek).
  On `recording.mkv` (video) and `recording-edge.mka` (audio only), the test seeks and
  switches tracks in the same turn. It samples for 500 to 1200 ms, requiring at least 200 ms
  of progress from the position measured just after seeking. No sample may fall more than
  50 ms behind that position, and the last must be below 2900 ms. A separate test forces
  a jump back to 300 ms. It supplies the switch time relative to the slider seek so a slow
  backend cannot consume the test window. A switch at 150 ms must restore the seek, even
  after an earlier switch at 0 ms. A switch at 151 ms must leave playback at the new position.
  The real playback cases still use the system clock. A paused switch to the silent track
  keeps the exact position and state, an out-of-range index keeps the selection, and the
  next file starts on its first track. Other checks cover real
  `bad-track.mka` codec-rejection handling without false selection and its recovery after moving
  away and back, open-menu model stability and in-place item reset, supplementary-Unicode title
  truncation in `recording-unicode.mka`, the selector's accessible name and current track through
  Qt's accessibility interface, the window's theme background behind the text view, Tab order,
  narrow-width reflow and touch targets under `KDE_KIRIGAMI_TABLET_MODE=1`. Binding loops
  and QML runtime errors in the logs fail the test.
- Sanitizers, 2026-10-15: the two suites of that time, `quicklook-model` and the first
  `quicklook-viewers`, passed with `-Werror` and under AddressSanitizer and
  UndefinedBehaviorSanitizer with leak detection (`tools/sanitizers/run.sh`), and
  `packaging/build-rpm.sh --compiled` built the package with rpmlint at 0 errors (Fedora 44
  container). That result predates `quicklook-fuzz`, the later viewers and `quicklookviewertest`.
- Sanitizers, 2026-12-21 (Arch Linux, Qt 6.12.1): the full local run stopped at the 4/3
  fractional-scale picture test. LeakSanitizer reported 898 bytes in Qt Quick image loading
  there and in the same test on `b6d35aa6`. The later desktop and tablet interaction tests
  passed when run separately after the fixture took ownership of its simulated touchscreen.
  CI's `sanitizers` workflow runs the suite on Fedora 44.
- The setup's step: `tools/device/tests/quicklook-keys-unit.sh` (CI `build`, docs/parts/device.md).
- `tests/vsession/scenario-quicklook.sh`: real Dolphin in a private session (KWin's emulated keys),
  Quick Look installed below `~/.local` (a service menu there needs the executable bit, as KIO asks
  of service menus outside the system directories; the packages install below `/usr/share`). It
  quits only its own session's Dolphin (by the session's private `XDG_RUNTIME_DIR`): the test host's
  desktop runs under the same user, and a stand-in Dolphin with another runtime directory is
  checked to survive the cleanup (2026-10-16, 14 checks pass on the test laptop).
  2026-10-15, Fedora 44 VM (Dolphin 26.08.1, KF 6.30, Qt 6.11.2, KWin 6.7.5), 1440x900: 12 checks
  pass - the setup's file of version 0; after Dolphin's start its own interface (version 49, menus
  and toolbars) with the two keys; one selected file: Space opens "alpha.png — Quick Look", Space
  closes it and the program ends; Ctrl+A: "(1 of 3)", Right "(2 of 3)", "(3 of 3)", Esc closes; Space
  again in Dolphin on the same files closes the preview; `fusion-restore.sh` removes the file and
  Space opens nothing after Dolphin starts again. Red runs: no setup (Dolphin's own keys) and Space
  on both actions (ambiguous): Space opens nothing. Screenshots in the evidence folder.
  2026-10-15, review round 1, private sessions on the Fedora 44 test laptop (the same versions),
  1440x900: 13 checks pass, the new one: the text file's two lines selected with a mouse drag in
  the Quick Look window and Ctrl+C put them on the clipboard (`wl-paste`). `~/ql-mode` "removed":
  after Quick Look is removed and the setup runs again, Dolphin's file keeps its own interface
  without the two entries and Space opens selection mode (Dolphin's view changes, its selection
  bars in the screenshot). Red runs: "removed-red" (no second setup: the entries stay, Space does
  nothing) and a program without the Copy shortcut (the text selected, the clipboard empty).
- Red runs of the unit suites: eight single changes (no binary check, no second-Space check, no
  line-end cut, no Latin-1, no animation, remote files kept, no 512 KiB limit, lines counted by the
  text area) each fail their check; five of the setup step's rules undone each fail
  `quicklook-keys-unit.sh`. Review round 1 (2026-10-15): a stateless UTF-8 decoding
  (`QString::fromUtf8`), thumbnails not dropped, a text file asking for a thumbnail, no thumbnail
  for the file view in place of a viewer, the PDF fitted before Qt's page view sets its scale back
  to 1 for a new document (`PdfMultiPageView` does so when the source changes: the page stayed at
  scale 1), no fit on resize, a fit on resize after a zoom, and no copy each fail their check; the
  setup without the undo once Quick Look is gone, and the undo without its mark, each fail
  `quicklook-keys-unit.sh`.
