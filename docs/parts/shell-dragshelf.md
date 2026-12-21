# Part: Wayland Drag Shelf (`org.plasmafusion.dragshelf`)

<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

A local-first Wayland drag-and-drop staging shelf in the top bar's right cluster (immediately before
[Live Chips](shell-livechips.md)): drop local files or folders onto the compact 22 px top-bar chip
(or hover a drag to open the floating pocket without stealing focus), stage multiple items across
windows and virtual desktops, drag individual files or the entire batch back out to any Wayland or
XWayland application, reveal staged files in Dolphin, copy their paths, bundle them into a local ZIP
archive, invoke matching Dolphin Service Menu actions, or request a share via KDE Connect or launch
an interactive LocalSend terminal transfer (requires both `localsend-cli` and a supported terminal
emulator; without a terminal, the LocalSend button is omitted, while the helper CLI also accepts an
optional `--to <target>` for non-interactive sends).

Plasma 6 applet (QML/JS) paired with a pure-stdlib Python 3 helper (`plasma-fusion-dragshelf`), both
`GPL-2.0-or-later`. While idle (no drop in progress and the pocket is closed, or open while empty),
it runs zero helper processes, zero D-Bus probes, and zero network traffic.

## Files

| Path | What |
|---|---|
| `packages/dragshelf/plasma-fusion-dragshelf` | Local-first helper CLI (`inspect`, `list-actions`, `run-action`, `builtin zip`, `send-targets`, `send-kdeconnect`, `send-localsend`), installed to `<LIBEXECDIR>/plasma-fusion/` |
| `packages/dragshelf/tests/dragshelf_test.py` | Helper unit and integration suite (URI validation, XDG service menus, shell-free `Exec=` expansion, ZIP hardening, send targets) |
| `packages/plasmoids/org.plasmafusion.dragshelf/metadata.json` | `Plasma/Applet` metadata (`org.plasmafusion.dragshelf`) |
| `.../contents/ui/main.qml` | Top-bar 22 px DropArea chip, `Plasmoid.activated` shortcut toggle, `hoverActivateTimer`, D-Bus `FileManager1.ShowItems` / Klipper calls, and helper orchestration |
| `.../contents/ui/ShelfPocket.qml` | Floating `PlasmaCore.Dialog` pocket (`CriticalNotification`, `Floating`, `NoBackground`, no `visualParent`), `focusWanted` flag switching with `fit()`, and KWin 6.8.4 DnD survival |
| `.../contents/ui/ShelfContent.qml` | File and folder controls, staged file list with thumbnails, outgoing `Drag.Automatic` handles (`text/uri-list`), built-in quick actions, grouped Dolphin service actions, and KDE Connect / LocalSend targets |
| `.../contents/ui/ShelfPicker.qml` | On-demand Qt Quick file and folder dialogs for the pocket and desktop widget |
| `.../contents/ui/Exec.qml` | Serial-tagged `plasma5support` `executable` runner with per-command 12 s watchdog and `org.plasmafusion.dragshelf` `LoggingCategory` |
| `.../contents/ui/ConfigGeneral.qml` | Settings page bound to `contents/config/main.xml` (`maxItems`, `pocketEdge`, `openOnDrop`, `autoClearOnDragOut`) |
| `.../contents/code/shelf.js` | Pure state machine, CWE-78-safe command builders (`shellQuote`), RFC 2483 `text/uri-list` helpers, and KWin DnD state machine (no QML) |
| `.../tests/shelf.test.js` | Node unit tests for `shelf.js` |
| `.../tests/dragshelf_qml_test.py` | Offscreen Qt QML suite on a private session bus (unit harnesses + fake-helper and real-helper end-to-end integration) |
| `tools/build.d/68-dragshelf.sh` | Syntax-compiles helper, runs `dragshelf_test.py`, stages `0755` into `.local/libexec/plasma-fusion/` |
| `tools/build.d/76-dragshelf.sh` | Verifies metadata, `shared-qml.sh`, `config_page_keys_test.py`, category-only logging, and `shelf.test.js`; stages plasmoid |

## Architecture and interaction flow

- **Add files… and Add folder…:** choose multiple files or a single folder. Both the pocket and
  the desktop widget use the same controls. Only acceptance forwards URLs to `stageUris`, which
  checks local paths and merges them under the same item limit as a drop. `extractDropUris`
  encodes whitespace from both sources so a trailing space cannot change the selected path.
  Cancel returns keyboard focus without modifying the list. The chooser cannot start during a
  drag. The dialog module loads on demand so dragging still works if it is missing.
- **Desktop placement:** on a planar desktop the widget shows the shelf directly. Its shortcut
  focuses **Add files…** and, when items are staged, refreshes service actions and sharing targets
  without starting helpers while empty. It accepts the same local drops as the panel icon and keeps
  the actions in the widget. Each widget has its own list. Both views use the same background and
  text palette even if the desktop style differs from the color scheme. Tabbing through a long
  list scrolls each focused action into view.
- **Top-bar chip (`main.qml`):** 22 px scaled pill (`FusionMetrics.px(22)`, matching Live Chips)
  accepting local `file://` `text/uri-list` drops (`Shelf.hasFileUrl(drag.urls)` in `DropArea`
  `onEntered` on both the chip and `ShelfPocket` rejects pure web link, tab, image, `chrome://`, and
  `data:` drags before highlighting the chip or opening the pocket, while allowing local and mixed
  drags that include at least one `file://` URI). Hovering a local file drag over the chip starts
  `hoverActivateTimer` (250 ms) and opens `ShelfPocket` without taking keyboard focus so the active
  Wayland drag is not disrupted. Dropping files directly onto the chip stages them and opens the
  pocket when `openOnDrop` is enabled. Clicking the chip or invoking the widget's global shortcut
  (`Plasmoid.activated`) toggles the pocket with keyboard focus (`Escape` closes).
- **Floating pocket (`ShelfPocket.qml`):** Uses the same Wayland `PlasmaCore.Dialog` pattern as
  Live Chips' `Island.qml` (`CriticalNotification`, `Floating`, `NoBackground`, no `visualParent` /
  `transientParent`, no `WindowStaysOnTopHint`). Anchors near the `right`, `left`, or `center` top
  edge of `availableArea`. Whenever `focusWanted` toggles `Qt.WindowDoesNotAcceptFocus`, `fit()`
  rebinds frame dimensions and coordinates to recover from Qt 6 external resize detachment.
- **Outgoing Wayland drag (`ShelfContent.qml`):** Both per-item rows and the **Drag all (N)** pill
  use `Drag.Automatic` (`Qt.CopyAction | Qt.MoveAction`) carrying RFC 2483 CRLF-terminated
  `text/uri-list` (`file://...\r\n`). While `draggingOut` is true, DropAreas on both the pocket and
  top-bar chip reject self-drops. When `autoClearOnDragOut` is enabled, successfully accepted drops
  (`dropAction !== Qt.IgnoreAction`) remove the dragged items from the shelf.
- **Idle zero-work behavior:** While idle (pocket closed with no drop, or an empty shelf),
  zero helper commands, zero D-Bus queries, and zero network operations execute. Dropping files onto
  a closed top-bar chip starts `inspect` immediately before opening the pocket; `list-actions` and
  `send-targets` run only for an open pocket or desktop shelf with staged items. Closing the pocket
  or mutating the selection advances generation counters so in-flight metadata replies are discarded
  on arrival (without killing already-started helper processes).
- **Built-in local actions:** **Reveal in Dolphin** calls `org.freedesktop.FileManager1.ShowItems`
  on the session bus; **Copy Paths** writes newline-joined paths via
  `org.kde.klipper.klipper.setClipboardContents`; **Create ZIP** runs `builtin zip` and stages the
  resulting archive alongside existing items.

## KWin 6.8.4 `SeatInterface` DnD survival contract

Stock KWin 6.8.4 (prior to upstream/fork `SeatInterface` fix #62) can wedge or crash if a drop
target's `wl_surface` is hidden, destroyed, or recreated by window-flag flips while a drag is active
over it, or deliver a stale `wl_data_device.drop` after `dragLeave`:

1. **Deferred hide during active drag:** `ShelfPocket.visible` binds `actuallyOpen || shown > 0 ||
   containsDrag`, and `requestClose()` delegates to `Shelf.requestHide()`. If a drag is hovering,
   hiding is deferred until `dragLeave` or `drop` completes and `settleHideTimer` (180 ms) expires.
   A drag over the panel icon also defers closing and prevents delayed focus changes.
   Re-entering the pocket before the timer expires cancels the deferred hide.
2. **No flag flips while hovering:** `focusWanted` is never toggled while `containsDrag` is true.
3. **Orphaned-drop guard:** Both the top-bar chip (`chipDragState`) and the pocket (`dragState`)
   track explicit `dragEnter` -> `dragLeave` / `drop` transitions in `shelf.js`. Any `drop` arriving
   without an active `dragEnter` on that surface is rejected cleanly without staging files or
   mutating state.

## Service Menu and helper security boundary

- **Shell-safe invocation (`shelf.js`):** `helperCommand()` uses a constant `sh -c` lookup body over
  the five canonical helper directories (`$HOME/.local/libexec/plasma-fusion`,
  `/usr/local/libexec/plasma-fusion`, `/usr/libexec/plasma-fusion`, `/usr/lib/plasma-fusion`,
  `/run/current-system/sw/libexec/plasma-fusion`). Every dynamic argument is passed as a
  single-quoted positional parameter (`"$@"`) after `--`, never interpolated into shell code.
- **Local URI allowlist:** `normalize_local_path()` accepts only local filesystem paths or
  `file://` URIs (empty/localhost host, no query/fragment, no NUL bytes), capped at
  `MAX_BATCH_ITEMS = 64` per invocation.
- **XDG Service Menu hardening (`list-actions`, `run-action`):** Scans `kio/servicemenus/*.desktop`
  across `XDG_DATA_HOME` and `XDG_DATA_DIRS` (highest-precedence basename shadows lower ones,
  including `Hidden=true`/`NoDisplay=true`), validating filenames (`DESKTOP_FILE_RE`) and action IDs
  (`ACTION_ID_RE`), refusing symlinks (`O_NOFOLLOW`) and files above `256 KiB` (capped at `256`
  files). Raw `Exec=` lines are **never returned** to QML; `run-action` re-resolves `(menuFile,
  actionId)` directly from XDG directories, re-validates MIME and URL-count constraints, expands
  Desktop Entry field codes (`%f`/`%F`/`%u`/`%U`/`%d`/`%D`/`%n`/`%N`/`%i`/`%c`/`%k`) into an
  explicit `argv` list without shell evaluation, and launches via `kstart --` (or detached
  `subprocess.Popen` when `kstart` is unavailable).
- **Local ZIP safety (`builtin zip`):** Writes a private (`0600`) temporary archive next to the first
  staged item and publishes it without clobbering via atomic hard-link + unlink (with Linux
  `renameat2(RENAME_NOREPLACE)` fallback) using collision-safe naming (`name.zip`, `name-2.zip`,
  ...), traverses directories via `dir_fd` + `O_NOFOLLOW` refusing symlinks and non-regular entries,
  and enforces `MAX_ZIP_ENTRIES = 4,096` and `MAX_ZIP_UNCOMPRESSED_BYTES = 512 MiB`.
- **Zero unsolicited daemon activation (`send-targets`, `send-kdeconnect`, `send-localsend`):**
  Queries `busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus
  NameHasOwner s org.kde.kdeconnect` so `kdeconnectd` is never D-Bus-activated when inactive.
  Device IDs are validated against `DEVICE_ID_RE`; `send-kdeconnect` refuses directories and
  unreadable files before invoking `kdeconnect-cli -d <id> --share <path>`; `send-localsend` opens
  `localsend-cli send -- <paths>` inside a visible terminal emulator (or runs directly with an
  explicit `--to <target>`). All transfers require an explicit click in the pocket.
- **Plain-text display safety:** Helper display fields strip C0/C1 control and Unicode BiDi override
  characters (`CONTROL_AND_BIDI_RE`), and QML renders all external filenames, submenus, service
  action names, and KDE Connect device names with `textFormat: Text.PlainText`.

## Helper CLI contract

Every subcommand prints a single ASCII JSON object on stdout (`{"status":"ok",...}` or
`{"status":"error","code":...,"message":...}`):

```text
plasma-fusion-dragshelf inspect -- <path_or_uri>...
plasma-fusion-dragshelf list-actions -- <path_or_uri>...
plasma-fusion-dragshelf run-action [--dry-run] <menu-file> <action-id> -- <path_or_uri>...
plasma-fusion-dragshelf builtin zip -- <path_or_uri>...
plasma-fusion-dragshelf send-targets
plasma-fusion-dragshelf send-kdeconnect [--dry-run] <device-id> -- <path_or_uri>...
plasma-fusion-dragshelf send-localsend [--dry-run] [--to <target>] -- <path_or_uri>...
```

## Configuration (`contents/config/main.xml`)

| Key | Type | Default | Meaning |
|---|---|---|---|
| `maxItems` | `Int` | `32` | Maximum files staged simultaneously (clamped to `1..64`, matching helper `MAX_BATCH_ITEMS`) |
| `autoClearOnDragOut` | `Bool` | `false` | Remove dragged items after a non-`IgnoreAction` outgoing drop |
| `openOnDrop` | `Bool` | `true` | Open the floating pocket automatically when files drop onto the top-bar chip |
| `pocketEdge` | `String` | `"right"` | Screen edge anchor for the floating pocket (`"right"`, `"left"`, or `"center"`) |

## In the top bar and layout migration

- **Fresh layouts:** `org.kde.plasma.desktop-layout.js`, `ensure-topbars.js`, and the "Add Panel >
  Plasma Fusion Top Bar" template (`org.plasmafusion.panel.topbar`) place
  `org.plasmafusion.dragshelf` immediately before `org.plasmafusion.livechips` (or before
  `org.kde.plasma.systemtray` when Live Chips are absent), keeping Live Chips immediately adjacent to
  the system tray.
- **Existing layouts (`fusion-config.sh` Step 8):** Once per user (recorded in
  `plasmafusionrc [Setup] DragShelf=done` only when `org.plasmafusion.dragshelf` is installed and
  migration succeeds), `migrate_layout()` inserts `org.plasmafusion.dragshelf` right before
  `org.plasmafusion.livechips` (falling back to `org.kde.plasma.systemtray` or
  `org.plasmafusion.quicksettings`) in every Plasma Fusion top bar, recovering any stray widget left
  out of `AppletOrder`. Once marked `done`, user removals or reorderings are preserved.

## Debug output

`QT_LOGGING_RULES="org.plasmafusion.dragshelf.debug=true"` enables debug diagnostics in the journal
(hover-open, deferred hide, orphaned drop rejection, outgoing drag completion). By default only
warnings (helper stderr / watchdog timeouts) are logged.

## Tests

- `packages/dragshelf/tests/dragshelf_test.py` (CI `build` Arch + Fedora): unit and integration
  tests covering URI normalization, MIME detection, XDG Service Menu precedence/matching/escaping,
  ZIP bounds and symlink refusal, and `send-targets` / `send-kdeconnect` / `send-localsend`,
  including a file that disappears between selection and sharing.
- `packages/plasmoids/org.plasmafusion.dragshelf/tests/shelf.test.js` (node, `76-dragshelf.sh` & CI
  `build`): 17 checks for command builders, JSON reply parsers, RFC 2483 URI lists, local `file://`
  URL detection (`hasFileUrl`), state merging, pocket positioning, and the KWin DnD state machine.
- `packages/plasmoids/org.plasmafusion.dragshelf/tests/dragshelf_qml_test.py` (offscreen Qt on a
  private D-Bus bus, CI `build`): covers keyboard and touch selection, cancellation and focus,
  desktop placement, mixed picker and drop batches, `Exec.qml` (serial tagging, 12 s watchdog,
  category-only logging), `ShelfPocket.qml` (CriticalNotification/Floating/NoBackground, edge
  placement, `fit()` recovery, deferred hide, orphaned drop, self-drop, and `DropArea` `file://`
  filtering), `ShelfContent.qml` (`Text.PlainText` markup immunity, `Drag.Automatic` CRLF MIME data,
  `autoClearOnDragOut`, action signals), `ConfigGeneral.qml` schema parity, `main.qml` fake-helper
  end-to-end (including `DropArea` rejection of non-`file://` browser drags, `FileManager1.ShowItems`,
  and Klipper mocks), and **real staged `plasma-fusion-dragshelf` integration** (`inspect` with
  spaces and skipped broken symlink, scratch XDG `list-actions` + multi-file MIME intersection, real
  on-disk `builtin zip`, and private-bus `send-targets`).
- `packages/look-and-feel/tests/layout.test.js` (node, `60-lookandfeel.sh`): verifies Drag Shelf
  placement right before Live Chips across fresh single/multi-screen layouts, `ensure-topbars.js`,
  and the Add Panel top-bar template.
- `tools/device/tests/layout-migration-unit.sh` (CI `build`): verifies Step 8 idempotency, anchor
  fallback, stray recovery, `[Setup] DragShelf=done` preservation, and combined multi-step runs.
