<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Keyboard shortcuts

By default, `plasma-fusion setup` applies a consistent shortcut set inspired by
Windows, macOS, and KDE conventions while keeping every original binding backed
up for `plasma-fusion restore`.

## Default shortcuts

### Shell & productivity

| Shortcut | Action |
|---|---|
| `Meta+Space` (also `Meta+S`, `Alt+Space`) | Open centered Launcher |
| `Alt+F2` | Open full KRunner (commands, calculator, web shortcuts) |
| `Meta+A` | Open Quick Settings |
| `Meta+N` | Open Notification Centre |
| `Meta+V` | Open Clipboard & Snippets sheet (press again to close; `Alt+1`–`Alt+9` quick-picks entries 1–9) |
| `Ctrl+Meta+Alt+V` | Copy as Plain Text (strip rich formatting from the active clipboard without opening the sheet) |
| `Meta+Shift+T` | Copy Text & Capture overlay (OCR text, Pin-to-Screen, OKLCH color picker, QR/barcode) |
| `Meta+Shift+W` | Open Pen menu (set when running `plasma-fusion setup --pen`) |
| `Space` (in Dolphin) | Quick Look preview of selected files (`Arrows` browse, `Enter` open, `Space`/`Esc` close) |

### Windows, snapping & workspaces

| Shortcut | Action |
|---|---|
| `Meta+Z` | Open Snap Layouts flyout (`Arrows`/`Tab` or `1`–`4` pick, `Enter` place, `Esc` close) |
| `Meta+Left` / `Right` / `Up` / `Down` | Directional snap to half; press a perpendicular arrow to form a quarter |
| `Meta+Shift+Left` / `Right` / `Up` / `Down` | Move active window to the spatially adjacent monitor (keeping its tile) |
| `Meta+Alt+Up` / `Meta+Alt+Down` | Quick Tile Top / Bottom |
| `Meta+PageUp` / `Meta+Backspace` | Maximize / Restore active window |
| `Meta+1` .. `Meta+4` | Switch to Workspace 1..4 |
| `Meta+Tab` (and `Meta+W`) | Open Overview |
| `Meta+Alt+1` .. `Meta+Alt+9` | Activate Dock entry 1..9 |
| `Alt+Tab` | Plasma Fusion window switcher (`A` toggles This/All workspaces, `Q` closes window, `` ` `` same app) |

Directional `Meta+Arrow` snapping does not cycle widths when you repeat the
same arrow. If you prefer cycling through 1/2, 1/3, and 2/3 widths on
`Meta+Left`/`Right`, turn on **Legacy Left/Right width cycling** under
**System Settings > Window Management > KWin Scripts > Plasma Fusion Snap
Layouts > Configure**.

## Launcher search & scope keys

Inside the centered Launcher (`Meta+Space` or `Meta`), typing anywhere searches
immediately across apps, local files, open windows, and 12 built-in offline OS
Quick Actions (plus any custom **Quick Keys** configured in Launcher Settings):

| Shortcut | Action |
|---|---|
| `Ctrl+1` .. `Ctrl+5` | Switch search scope while searching: **All** (`1`), **Apps** (`2`), **Files** (`3`), **Actions** (`4`), **Windows** (`5`) |
| `Enter` | Run the top Quick Key / Quick Action immediately, or launch the highlighted result |
| `Down` / `Up` / `Home` / `End` / `PageUp` / `PageDown` | Navigate across Quick Actions, KRunner results, and the full-KRunner hand-off row |
| `Menu` (or right-click) | Open item context menu (`Pin`, `Keep in Dock`, `Copy Path` for local files/folders, `Launch on Dedicated GPU` on multi-GPU systems) |
| `Esc` | Clear search and reset scope to **All**, return to Home, then close |

## Quick Settings edit-mode keys

Open Quick Settings (`Meta+A`) and click the **pencil icon** in the header to
rearrange or hide tiles using the keyboard:

| Shortcut | Action |
|---|---|
| `Left` / `Right` / `Up` / `Down` | Move focus across tiles |
| `Home` / `End` | Jump focus to first or last tile |
| `Ctrl+Left` / `Ctrl+Right` | Move focused tile one slot left or right |
| `Ctrl+Up` / `Ctrl+Down` | Move focused tile up or down one row |
| `Ctrl+Home` / `Ctrl+End` | Move focused tile to the first or last slot |
| `Delete` or `Backspace` | Hide focused tile |

## Clipboard & Snippets sheet keys

Inside the Clipboard sheet (`Meta+V`), typing searches immediately across
history or snippets (title, tags, and body):

| Shortcut | Action |
|---|---|
| Hold `Alt` | Display `1`–`9` index badges on the first nine rows of the active tab |
| `Alt+1` .. `Alt+9` | Quick-pick entry 1–9 on History or Snippets (from list or search; bare digits still search) |
| `Enter` or `Space` | Copy the focused entry or expand and copy the focused snippet |
| `Right` / `Menu` | Open row actions (`Star`, `Plain text`, `Save snippet`, `Edit`, `QR code`, `Remove`) |
| `Ctrl+Enter` | Save inside the inline Snippet editor |
| `Esc` | Close open editor/actions/QR, clear search, then close the sheet |

## Copy Text & Capture overlay keys (`Meta+Shift+T`)

Inside the native capture overlay (`plasma-fusion-copytext`):

| Shortcut | Action |
|---|---|
| `1` / `2` / `3` / `4` | Switch mode: **Text** (`1`), **Pin** (`2`), **Color** (`3`), **QR** (`4`) |
| `Tab` (in Color mode) | Cycle color format: `OKLCH` → `HEX` → `RGB` |
| `Arrows` / `Shift+Arrows` (in Color mode) | Nudge freeze-zoom loupe by `±1` / `±10` native pixels |
| `Click` or `Enter` (in Color mode) | Copy formatted color string to clipboard and close overlay |
| `Esc` | Cancel capture overlay without side effects |

On a floating **Pin-to-Screen** window:

| Shortcut / Gesture | Action |
|---|---|
| Drag anywhere | Move pinned screenshot within screen bounds |
| Mouse wheel or `+` / `-` (`0` resets) | Zoom pinned screenshot (`0.25x`–`4.0x`) |
| `Shift+wheel` (or Opacity button) | Adjust opacity (`30%`–`100%` in `10%` steps) |
| `Ctrl+C` / `Ctrl+S` | Copy pinned image to clipboard / save PNG to `Pictures/Screenshots` |
| `Esc` or double-click | Close pinned screenshot |

## Preserving KDE's default shortcuts

To keep KDE's stock shortcuts (Quick Settings stays on `Meta+N`, Klipper keeps
`Meta+V`, and KWin keeps its stock tiling keys), pass `--keep-shortcuts`:

```sh
sh install.sh --keep-shortcuts
# or for an existing install:
plasma-fusion setup --keep-shortcuts
```

To adopt the Plasma Fusion shortcut set later, run:

```sh
plasma-fusion setup --shortcuts
```

## Unbound dynamic tiling actions (full profile)

On the full profile (KWin fork), Plasma Fusion registers **19 dynamic tiling
actions** with no default keys so they never collide with your bindings. You can
bind them individually under **System Settings > Keyboard > Shortcuts > KWin**,
or apply one of two guided zero-collision presets from **System Settings >
Appearance & Style > Plasma Fusion > Windows & Input > Dynamic tiling
shortcuts** or via the CLI (`plasma-fusion tiling-shortcuts`):

| KWin action name | What it does | `vim` preset | `arrows` preset |
|---|---|---|---|
| `Plasma Fusion: Tile Workspace` | Toggle dynamic tiling on the current workspace | `Meta+Shift+Space` | `Meta+Alt+T` |
| `Plasma Fusion: Use Master/Stack Layout` | Switch the tiling session to Master/Stack | `Meta+Shift+M` | `Meta+Alt+M` |
| `Plasma Fusion: Use Dwindle Layout` | Switch the tiling session to Dwindle | `Meta+Shift+D` | `Meta+Alt+D` |
| `Plasma Fusion: Use Columns Layout` | Switch the tiling session to Columns | `Meta+Shift+C` | `Meta+Alt+C` |
| `Plasma Fusion: Toggle Master Column Width` | Toggle the width of the tiling master column | `Meta+Shift+L` | `Ctrl+Meta+Alt+Right` |
| `Plasma Fusion: Promote Window to Master` | Swap the focused window with the Master/Stack master | `Meta+Shift+Return` | `Meta+Alt+Return` |
| `Plasma Fusion: Tile Focus Master` | Focus the tiling master window | `Meta+Shift+H` | `Ctrl+Meta+Alt+Left` |
| `Plasma Fusion: Tile Focus Next` | Focus the next window in the tiling cycle | `Meta+Shift+J` | `Ctrl+Meta+Alt+Down` |
| `Plasma Fusion: Tile Focus Previous` | Focus the previous window in the tiling cycle | `Meta+Shift+K` | `Ctrl+Meta+Alt+Up` |
| `Plasma Fusion: Toggle Window Floating` | Float or re-tile the focused window on a tiled workspace | `Meta+Shift+F` | `Meta+Alt+F` |
| `Plasma Fusion: Toggle Tile Zoom` | Temporarily zoom or restore the focused tiled window | `Meta+Shift+Z` | `Meta+Alt+Z` |
| `Plasma Fusion: Tile Focus Left` | Move focus to the tile to the left | `Ctrl+Meta+H` | `Meta+Alt+Shift+Left` |
| `Plasma Fusion: Tile Focus Down` | Move focus to the tile below | `Ctrl+Meta+J` | `Meta+Alt+Shift+Down` |
| `Plasma Fusion: Tile Focus Up` | Move focus to the tile above | `Ctrl+Meta+K` | `Meta+Alt+Shift+Up` |
| `Plasma Fusion: Tile Focus Right` | Move focus to the tile to the right | `Ctrl+Meta+L` | `Meta+Alt+Shift+Right` |
| `Plasma Fusion: Tile Swap Left` | Swap the focused tile with the tile to the left | `Ctrl+Meta+Shift+H` | `Ctrl+Meta+Alt+Shift+Left` |
| `Plasma Fusion: Tile Swap Down` | Swap the focused tile with the tile below | `Ctrl+Meta+Shift+J` | `Ctrl+Meta+Alt+Shift+Down` |
| `Plasma Fusion: Tile Swap Up` | Swap the focused tile with the tile above | `Ctrl+Meta+Shift+K` | `Ctrl+Meta+Alt+Shift+Up` |
| `Plasma Fusion: Tile Swap Right` | Swap the focused tile with the tile to the right | `Ctrl+Meta+Shift+L` | `Ctrl+Meta+Alt+Shift+Right` |

Both presets never overwrite existing custom bindings (unless `--force` is passed
to the CLI), never steal keys held by another application or action, and skip
actions not registered by your KWin build:

```sh
plasma-fusion tiling-shortcuts status     # inspect current bindings
plasma-fusion tiling-shortcuts check vim  # preview conflicts (no writes)
plasma-fusion tiling-shortcuts apply vim  # or: arrows (--dry-run, --force)
plasma-fusion tiling-shortcuts clear      # clear preset keys (--all for 19)
```

## Unbound split-screen presets

Plasma Fusion also registers **3 split-ratio presets** that resize two
side-by-side quick-tiled windows (in both tablet and laptop posture). They ship
unbound under **System Settings > Keyboard > Shortcuts > KWin**:

| KWin action name | What it does |
|---|---|
| `Plasma Fusion: Split One Third` | Set the left tile to 1/3 of the work area |
| `Plasma Fusion: Split Half` | Set the split to 1/2 (50/50) |
| `Plasma Fusion: Split Two Thirds` | Set the left tile to 2/3 of the work area |

If you install the optional `plasma-fusion-notifications` package on Fedora 44+,
an additional unbound **Focus notification banner** shortcut becomes available
in System Settings > Keyboard > Shortcuts.
