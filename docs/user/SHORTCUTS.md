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

Open the Launcher with `Meta+Space` or `Meta`. Type to search apps, local files,
open windows, 14 built-in Quick Actions and your **Quick Keys**. To open a saved
Workspace Set, type at least two characters of its name in **All** or **Actions**
and select the set.

Search for **Presentation** or **screen sharing** and select **Open Presentation**
to review privacy warnings. This works with the tile hidden and leaves sharing
and Presentation mode unchanged.

| Shortcut | Action |
|---|---|
| `Ctrl+1` .. `Ctrl+5` | Switch search scope while searching: **All** (`1`), **Apps** (`2`), **Files** (`3`), **Actions** (`4`), **Windows** (`5`) |
| `Enter` | Run the top Quick Key / Quick Action immediately, or launch the highlighted result |
| `Down` / `Up` / `Home` / `End` / `PageUp` / `PageDown` | Navigate across Quick Actions, KRunner results, and the full-KRunner hand-off row |
| `Menu` (or right-click) | Open item context menu (`Pin`, `Keep in Dock`, `Copy Path` for local files/folders, `Launch on Dedicated GPU` on multi-GPU systems) |
| `Esc` | Clear search and reset scope to **All**, return to Home, then close |

## Quiet Sessions

Open Quick Settings (`Meta+A`), choose the arrow beside **Do not disturb**
and select **Start Quiet Session…**. Choose 30 minutes, 1 hour, 4 hours or
**Until I end it**. You can do this in a windowed game, too.

Select the crossed-out bell in the top bar or the **Quiet Session** row in
Quick Settings. **Pause** saves the time left. **Resume** continues from there.
**End** discards the remaining time. Running timers count time asleep.

Another app, a schedule, a fullscreen window or mirrored displays can still
silence notifications. The session page shows the reason. Your urgent alert
and automatic locking settings stay the same.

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

On first setup, `--keep-shortcuts` leaves Klipper on `Meta+V` and preserves
KWin's tiling keys. Quick Settings uses `Meta+N` if available. Pass the flag
to the [verified installer](SETUP.md#verified-installer) or, after installing packages manually,
run:

```sh
plasma-fusion setup --keep-shortcuts
```

To adopt the Plasma Fusion shortcut set later, run:

```sh
plasma-fusion setup --shortcuts
```

## Scratchpad, sticky windows, privacy and sound

These six actions have no default keys on either profile. In **System Settings >
Keyboard > Shortcuts > KWin**, search for `scratchpad`, `sticky`, `camera`,
`presentation` or `favorite output`. Assign separate keys to the first two actions.

| KWin action name | What it does |
|---|---|
| `Plasma Fusion: Assign Window to Scratchpad` | Use the active, resizable window as the scratchpad. Repeat on that window to release it. |
| `Plasma Fusion: Toggle Scratchpad` | Show or hide the window you assigned. |
| `Plasma Fusion: Toggle Sticky Floating Window` | Keep the active window above others on all workspaces. Repeat to return it to the current workspace. |
| `Plasma Fusion: Toggle Mic and Camera Kill Switch` | Mute microphones and block PipeWire cameras, or turn the switch off. |
| `Plasma Fusion: Toggle Presentation Mode` | Start Presentation with the default switches and saved app list, or end it. To apply current edits, activate **Presentation Privacy Curtain** on the Presentation page. |
| `Plasma Fusion: Next Favorite Output` | Switch the default audio output to the next connected favorite. |

Open Quick Settings (`Meta+A`), choose the arrow beside the volume slider and
star devices in **Sound > Output**. You can also run **Next Favorite Output**
from launcher search (`Meta+Space`) by typing `headphones` or `speakers`.
Both methods follow the order you starred the devices. Remove a star and
add it again to move that device to the end. A USB device without a serial
number has no star. You can still select it manually. Use the device menu
to change ports and Bluetooth profiles. A disconnected favorite
keeps its place. Sound holds up to 32 favorites. When they are all used
and some are disconnected, Sound offers to remove the disconnected ones
after you confirm. If Fusion cannot confirm a switch, it opens **Sound**.
Automatic switching needs `pactl`. Your app-specific audio routes and
microphone settings remain under your control.

Check the [camera and capture limits](FAQ.md#what-do-the-privacy-tiles-cover)
before a call. The camera switch cannot block direct access to `/dev/video*`.

## Unbound dynamic tiling actions (full profile)

The [Full profile](FULL-PROFILE.md) has 19 dynamic tiling actions. Bind them
individually under **System Settings > Keyboard > Shortcuts > KWin**, or choose
**Vim-style** or **Arrow-style** under **System Settings > Appearance & Style >
Plasma Fusion > Windows & Input > Tiling > Dynamic tiling shortcuts**. The
default is **Off (manual)**.

| KWin action name | What it does | `vim` preset | `arrows` preset |
|---|---|---|---|
| `Plasma Fusion: Tile Workspace` | Toggle dynamic tiling on the current workspace | `Meta+Shift+Space` | `Meta+Alt+T` |
| `Plasma Fusion: Use Master/Stack Layout` | Switch the tiling session to Master/Stack | `Meta+Shift+M` | `Meta+Alt+M` |
| `Plasma Fusion: Use Dwindle Layout` | Switch the tiling session to Dwindle | `Meta+Shift+D` | `Meta+Alt+D` |
| `Plasma Fusion: Use Columns Layout` | Switch the tiling session to Columns | `Meta+Shift+C` | `Meta+Alt+C` |
| `Plasma Fusion: Toggle Master Column Width` | Change the master width or switch between equal columns and a wider focused column | `Meta+Shift+L` | `Ctrl+Meta+Alt+Right` |
| `Plasma Fusion: Promote Window to Master` | Swap with the master in Master/Stack or move the focused column to the first position | `Meta+Shift+Return` | `Meta+Alt+Return` |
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

Both presets skip unavailable actions and keys held by other actions. They keep
your custom bindings unless you pass `--force` to `apply`. Preview conflicts
before applying a preset:

```sh
plasma-fusion tiling-shortcuts status     # inspect current bindings
plasma-fusion tiling-shortcuts check vim  # preview conflicts (no writes)
plasma-fusion tiling-shortcuts apply vim  # or: arrows
```

To remove preset keys later, run `plasma-fusion tiling-shortcuts clear`.
Adding `--all` also clears custom bindings for these 19 actions.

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
