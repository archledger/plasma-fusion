<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# First 5 minutes

After signing back in, open a folder in Dolphin and a document in your
editor. You can save their positions, collect files for a meeting and check
your sharing settings without leaving this workspace.

![Dolphin and KWrite with the top bar, Keep Awake timer, desktop cards and dock](../assets/screenshots/hero-dark.webp)

*Plasma Fusion 0.12.0 on Fedora 44, Plasma 6.8.4 Wayland. The Full profile
adds the layout control beside the clock. These exercises also work on Stock.*

## Save this workspace

Arrange the windows where you want them. In a terminal inside Plasma, run:

```sh
plasma-fusion workspace-sets save "Review desk" --id reviewdesk
plasma-fusion workspace-sets show reviewdesk
```

Check the list for the apps you want. A set records the positions of up to
12 eligible apps, including their desktops and monitors. Save your documents
separately. A workspace set stores the layout only.

Move a window, press `Meta+Space`, type `review desk` and select **Open
Workspace Set: Review desk**. Plasma Fusion repositions matching windows
and launches missing apps. You can also run
`plasma-fusion workspace-sets open reviewdesk` or append `--new` to launch
fresh instances. [Watch the three-window example](../assets/screenshots/workspace-sets-anim.webp).

If the launcher reports **Layout unconfirmed**, check the open
windows before trying again. The apps may already be starting. If a saved
display is unavailable, look on the active screen or reconnect the display.
An app that fails to start does not stop the other requests. The message
shows how many apps failed, not which ones. Use
`plasma-fusion workspace-sets show reviewdesk` to check the saved app IDs
without opening another copy.

## Keep a terminal within reach

In **System Settings > Keyboard > Shortcuts > KWin**, assign different
keys to **Assign Window to Scratchpad** and **Toggle Scratchpad**. Both
start unbound. Focus a terminal, press the first shortcut, then use the
second to hide it or bring it back. To release the terminal, focus it and
press the assignment shortcut again.

![A drop-down Konsole window above Dolphin and KWrite](../assets/screenshots/scratchpad.webp)

[Watch the scratchpad](../assets/screenshots/scratchpad-anim.webp).
To keep a different window above other apps on every desktop, bind
**Toggle Sticky Floating Window** in the same [shortcut list](SHORTCUTS.md#scratchpad-sticky-windows-privacy-and-sound).

## Collect files on the Drag Shelf

Open the folder icon near the right end of the top bar. Choose **Add files…**
to select several local files or **Add folder…** to add a folder as one item.
Repeat from another location to build your list. You can also drop items
from Dolphin onto the icon or the desktop widget.

Use **Drag all** to take the batch to another app, **Copy Paths** for a text
list, or **Create ZIP** to put an archive beside the first item and add it
to the shelf. Adding items keeps them local. To share files, choose an
available KDE Connect device or open LocalSend and select a destination.

![Five items on the Drag Shelf with Drag all, Copy Paths and Create ZIP](../assets/screenshots/drag-shelf.webp)

[Watch the selection and ZIP creation](../assets/screenshots/drag-shelf-anim.webp).

## Desktop tour

### Top Bar & Clock Pill

The full-width top bar shows the focused application name (and optional Global
Menu) on the left, a centered **Clock Pill**, and status controls on the right.

- **Workspace dots** inside the Clock Pill show active workspaces; click or
  scroll to switch, or press `Meta+1`..`Meta+4`.
- **Calendar pop-up** opens when you click the date and time.
- **Dynamic tiling switcher** ([Full Profile](FULL-PROFILE.md) only) appears
  beside the workspace dots so you can switch a workspace between Floating,
  Master/Stack, Dwindle and Columns. [Try Tile Zoom and drag-to-swap](FULL-PROFILE.md#dynamic-tiling-on-wayland).

### Live Chips & Dynamic Island

**Live Chips** sit beside the system tray and appear only while something is
active: microphone, camera, screen sharing, remote desktop / SSH logins, screen
recording, or Keep Awake. Clicking a chip shows which app holds the device and
lets you mute or stop sharing.

With **Hide the top bar automatically**, the floating **Dynamic Island**
shows activity while the bar is hidden. For a persistent pill, open **System
Settings > Appearance & Style > Plasma Fusion > Desktop** and enable **Always
show the Live Activity pill**. It can show privacy indicators, Keep Awake
timers, playing media and volume or brightness changes.

### Floating Dock

The bottom dock floats above the screen edge with pinned and running apps,
hover magnification and progress rings during Dolphin file transfers.
Apps that publish LauncherEntry updates can also show download progress,
unread counts and urgency hints. [Check missing badges on Arch](TROUBLESHOOTING.md#missing-dock-badges-or-download-progress-on-stock-arch).
You can resize it (Small, Medium, Large), move it to the left or right edge,
toggle window grouping, or place a dock on every screen from Plasma Fusion
Settings.

![Dock with an example download ring on the browser and a count of four on Mail](../assets/screenshots/dock-badges.webp)

*The dock’s test controls supplied the example count and progress.*

### Centered Launcher (`Meta+Space`)

![Launcher search for Workshop showing the saved workspace, open window and matching files](../assets/screenshots/launcher.webp)

[Watch the launcher search](../assets/screenshots/launcher-anim.webp).

Press `Meta+Space` (or `Meta`) to open the centered launcher. It combines your
pinned apps, a **Recent** apps chip, a **Places** chip for folders and drives,
and **Recent files** beneath the grid. Start typing to search apps, files,
windows, and built-in offline OS actions; the last search row hands any query
directly to KDE's full command runner (**KRunner**, `Alt+F2`):

- **Search scopes (`Ctrl+1`–`Ctrl+5`):** Filter live search results across
  **All**, **Apps**, **Files**, **Actions**, and **Windows** using the scope
  chips or `Ctrl+1`–`Ctrl+5` (bare digits still type into search).
- **Instant OS Quick Actions:** Type commands like *"Toggle Dark Mode"*,
  *"Toggle Night Light"*, *"Toggle Do Not Disturb"*, *"Toggle Keep Awake"*,
  *"Copy as Plain Text"*, *"Open Clipboard & Snippets"*, or *"Lock Screen"* and
  press `Enter` immediately.
- **Quick Keys & Search sources:** Right-click the launcher icon (or open its
  configure dialog) to toggle local search sources (including opt-in **Open
  browser tabs** via Plasma Browser Integration) or add short **Quick Keys**
  (for example, `cc` -> Clipboard & Snippets) pinned to the top of results.
- **Contextual result actions:** Right-click any local file or folder to **Copy
  Path** to your clipboard, or right-click an app on hybrid-GPU laptops for
  **Launch on Dedicated GPU** when the app menu does not already offer one.

### Quick Settings (`Meta+A`)

![Quick Settings with Presentation and Pre-call check added on the bottom row](../assets/screenshots/quicksettings.webp)

Press `Meta+A` or click the top-right status pill (network, active VPN shield
indicator, audio, and battery) to open Quick Settings.

> [!TIP]
> Click the **pencil icon** in the Quick Settings header to drag tiles into a
> new order, hide tiles you rarely use, or add opt-in tiles such as
> **Accessibility**, **On-screen keyboard**, and **Tablet mode** (useful for
> testing tablet mode on a regular laptop or desktop). Keyboard editing works
> too (`Ctrl+Arrows`, `Ctrl+Home`/`End`, `Delete`).

### Before a call

Add **Pre-call check** and **Presentation** from **Hidden tiles**. Use the
arrow on each tile to inspect its options. The tile face toggles the feature.

![Pre-call check with the microphone meter and Test camera button, alongside Presentation options for notifications, desktop icons and excluded apps](../assets/screenshots/privacy-controls.webp)

In **Pre-call check**, speak and watch the microphone level. To change
inputs, open **Sound settings**. **Test camera** starts a preview. The
software camera switch covers PipeWire and portal streams. A program that
opens a video device directly can still use it.

In **Presentation**, choose which notifications, icons and apps to hide.
Turn on **Presentation Privacy Curtain** on that page to apply your choices.
The tile face and shortcut use the default switches and the saved app
list. They skip unsaved edits.
On Stock KWin 6.8.4, exclusions apply to screenshots, regions and full
screens. Excluding a window you share directly over PipeWire requires Full.
Check the [privacy limits](FAQ.md#what-do-the-privacy-tiles-cover) and the
actual shared view before presenting.

### Other Quick Settings

- **Daily quick tiles & drawers:** Toggle **Airplane mode** directly from the
  grid; quick-toggle your last **VPN / WireGuard** profile or open the VPN
  drawer to pick a **Tailscale** exit node; inspect active **Bluetooth** audio
  codecs (`LDAC`, `AAC`, `aptX HD`, `SBC`) and lock headphones to **A2DP** so
  voice apps cannot silently degrade them to hands-free audio; or open
  **Accessibility** for **Bedside grayscale**, **High contrast**, **Reduce
  motion**, and **Large text** (`+3 pt`).
- **Configurable width:** Adjust the desktop pop-up width (`356`–`560 px`,
  default `356 px`; applied across every screen's bar) either from **System
  Settings > Appearance & Style > Plasma Fusion > Desktop > Dock and top bar**
  or by right-clicking the Quick Settings pill and choosing **Configure Plasma
  Fusion Quick Settings…**.
- **Captive Portal sign-in:** When Wi-Fi is behind a hotel or cafe sign-in
  page, the Wi-Fi drill-down displays a **Sign in** card (plus **Recheck**).
  Clicking **Sign in** discovers the network's portal URL safely without
  hitting browser HSTS errors; opening Quick Settings never probes the network
  passively.
- **Battery Telemetry & Persistent Charge Limit:** On laptops, Quick Settings
  reads live charge/discharge wattage (`W`), battery health (`%`), and cycle
  count from UPower only while the pop-up is open (zero background polling) and
  displays them in the header and tooltips. **Charge Limit** sets hardware
  start/stop charge thresholds (active local sessions apply via polkit without
  a password prompt; inactive/remote sessions are denied. To require an admin
  password prompt, add the 3-line polkit override in
  [`AUDIT-GUIDE.md`](../security/AUDIT-GUIDE.md#requiring-authentication-for-charge-limit))
  and persists them across reboots and suspend/resume automatically while
  stepping aside whenever TLP manages thresholds.

### Quick Look (`Space` in Dolphin)

![Quick Look showing formatted Workshop.md and the Source button](../assets/screenshots/quicklook.webp)

[Watch the Markdown, CSV and archive previews](../assets/screenshots/quicklook-anim.webp).

> [!TIP]
> Select one or more files in Dolphin and press `Space` for an instant offline
> preview. You can also right-click a file in Dolphin or on the desktop and choose
> **Quick Look**.

- **Supported formats:**
  - **Rendered Markdown:** GitHub-Flavored Markdown with zero outbound network
    requests; press `M` or click **Source** to toggle raw syntax-highlighted
    text.
  - **CSV & TSV tables:** Auto-detected delimiters with frozen column headers.
  - **Streaming archive trees:** Browse `.zip`, `.tar.*`, `.7z`, `.deb`,
    `.cpio`, and `.rar` contents directly without extracting to disk.
  - **Documents, code & media:** Images (including animated formats), PDFs,
    syntax-highlighted text and source code, audio, video, folder sizes, and
    thumbnails for other file types.
- **Keyboard controls:**
  - `Left` / `Right`: step through multiple selected files.
  - `M`: switch between **Rendered** and **Source** on Markdown files.
  - `Ctrl+C`: copy visible text, archive listings, or table cells.
  - `Enter`: open the file in its default application.
  - `Space` or `Esc`: close Quick Look.

### Clipboard & Snippets (`Meta+V`)

![Snippets for a review agenda, meeting notes and reproduction steps with Alt number badges](../assets/screenshots/clipboard-snippets.webp)

Press `Meta+V` to open the Clipboard sheet. Switch between **All** and
**Snippets** or type a search. The search ignores case and accents.
The **Starred** tab appears when you star an entry.

> [!TIP]
> Hold `Alt` anywhere inside the Clipboard sheet to reveal `1`–`9` badges on
> the first nine entries of the active tab, then press `Alt+1`–`Alt+9` to copy
> immediately (bare digits still filter search).

- **Snippets tab:** Store reusable text templates with optional titles and tag
  pills. Click **+ New** (or **⋯ > Save snippet** on any text history entry) to
  create or edit a snippet (`Ctrl+Enter` saves). Choosing a snippet expands
  offline local-time tokens (`{{date}}`, `{{time}}`, `{{datetime}}`) and copies
  the result to your clipboard.
- **Plain-text strip (`Ctrl+Meta+Alt+V`):** Strip rich HTML or formatting from
  your current clipboard in place without opening the sheet (also available per
  text row under **⋯ > Plain text**).

### Copy Text & Capture Overlay (`Meta+Shift+T`)

![Color mode magnifying pixels from the spreadsheet icon in Dolphin](../assets/screenshots/copytext-overlay.webp)

[Watch the switch from Text to Color and QR](../assets/screenshots/copytext-overlay-anim.webp).

Press `Meta+Shift+T` (or click the Copy Text button in the top bar, Quick
Settings header, or `Meta+V` Clipboard sheet) to freeze the screen in Plasma
Fusion's native capture overlay (`plasma-fusion-copytext`). Switch modes with
`1`–`4` or a click on the top mode strip:

- **Text (`1`, default):** Drag a rectangle around on-screen text to run
  `tesseract` OCR and copy the result straight to your desktop clipboard
  (Klipper) with a **Text copied** notice. Click the language pill in the
  toolbar to toggle 1–4 installed OCR languages live (saved to Spectacle's
  `spectaclerc`).
- **Pin (`2`):** Drag a box to float that native-pixel region above regular
  windows (Wayland top layer / `LayerTop`). Drag to move, scroll (or `+`/`-`)
  to zoom (`0.25x`–`4x`), `Shift+scroll` (or the hover button) to adjust
  opacity (`30%`–`100%`), `Ctrl+C` to copy, `Ctrl+S` to save to
  `Pictures/Screenshots`, and `Esc` or double-click to close.
- **Color (`3`):** Inspect native pixels through a crisp `15×15` freeze-zoom
  loupe with exact CSS Color 4 **OKLCH**, **HEX**, and **RGB** formatting. Use
  arrow keys to nudge `±1 px` (`Shift+Arrows` `±10 px`), `Tab` to cycle format,
  and click or `Enter` to copy to your clipboard.
- **QR (`4`):** Drag a box around any QR code or barcode to decode it offline
  and copy valid UTF-8 text to your clipboard. URLs are never auto-opened (the
  notice explicitly shows `(URL not opened)`), and binary payloads are reported
  safely without corrupting the clipboard.

If `tesseract` is not installed and the native overlay is unavailable,
`Meta+Shift+T` opens Spectacle's region capture so you can click **Extract
Text** manually.

### Desktop Cards

Three compact cards sit along the right edge of the desktop: **Local weather**,
**Calendar**, and **CPU / Memory**. The weather card stays silent until you
click **Set location** and choose a city. Over custom non-Fusion wallpapers,
Plasma Fusion automatically adds a subtle backing behind each card so text
keeps WCAG contrast.

## Where is setting X?

![Plasma Fusion Settings window on the Backup & Reset tab showing Appearance, Desktop, Windows & Input, Power & Session, and Backup & Reset tabs with Export, Import, Restore my previous desktop, and Reset Fusion layout](../assets/screenshots/kcm-backup-restore.webp)

Plasma Fusion organizes configuration cleanly instead of duplicating native
Plasma screens. Open the main settings module via **System Settings >
Appearance & Style > Plasma Fusion** (or run `systemsettings kcm_plasmafusion`):

| Settings tab / surface | How to open | What lives here |
|:--|:--|:--|
| **Plasma Fusion > Appearance** | System Settings > Appearance & Style > Plasma Fusion | Light/Dark/Sunset mode, accent color, glass transparency, high contrast, motion, app icons |
| **Plasma Fusion > Desktop** | System Settings > Appearance & Style > Plasma Fusion | Dock size/edge/multi-screen, Quick Settings width, auto-hide bar & Dynamic Island, meters, global menu, launcher, desktop icons/drag |
| **Plasma Fusion > Windows & Input** | System Settings > Appearance & Style > Plasma Fusion | Window buttons, Snap Layouts, [Tiling settings](FULL-PROFILE.md#dynamic-tiling-on-wayland), tablet mode, touchpad gestures |
| **Plasma Fusion > Power & Session** | System Settings > Appearance & Style > Plasma Fusion | Lock-screen notifications, 10 % battery saver, file indexing |
| **Plasma Fusion > Backup & Reset** | System Settings > Appearance & Style > Plasma Fusion | v2 profile export/import, **Restore my previous desktop**, **Reset Fusion layout** |
| **Right-click widget dialogs** | Right-click a widget > Configure… | Launcher search sources & Quick Keys; Quick Settings `popupWidth` (`356–560 px`) & start page; Clock Pill date format; Pen `showButton`; Weather city & units; System Meters sensors |
| **Window scripts (KWin Scripts)** | System Settings > Window Management > KWin Scripts | Snap Layouts (`Gap`, `FillOtherHalf`, `PairWindows`, `LegacyWidthCycle`), Attached Dialogs, Placement Memory (`RememberSize`, `IgnoreApps`), Dynamic Workspaces (opt-in), Tablet `InternalOutputs` |
| **In-surface controls** | Directly inside pop-ups | Quick Settings pencil-icon tile editor, Wi-Fi/Bluetooth/Audio/Keep Awake/Charge Limit pages, Pen menu gear settings, Top-bar tiling menu, `Alt+Tab` workspace tabs |
| **CLI (`plasma-fusion`)** | Terminal inside Plasma session | `setup`, `update`, `status`, `gate`, `restore`, `export`, `import`, `workspace-sets`, `tiling-shortcuts`, `wallpaper-video fit`, `drop-user-copy` |

### Power CLI examples

Export or transfer your setup (settings, layout, shortcuts, App Pairs, Quick
Settings tiles, and Snippets), apply guided dynamic-tiling keys, or launch
Quick Look directly from a terminal:

```sh
plasma-fusion export ~/Documents/fusion-profile.json
plasma-fusion import --dry-run ~/Documents/fusion-profile.json
plasma-fusion tiling-shortcuts check vim
plasma-fusion tiling-shortcuts apply vim
plasma-fusion-quicklook notes.md metrics.csv archive.tar.gz
```

Next: master keyboard workflows in [`SHORTCUTS.md`](SHORTCUTS.md), compare
Stock vs. Full in [`FULL-PROFILE.md`](FULL-PROFILE.md), or configure a 2-in-1 /
stylus in [`CONVERTIBLE-AND-PEN.md`](CONVERTIBLE-AND-PEN.md).
