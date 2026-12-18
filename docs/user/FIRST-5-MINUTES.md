<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# First 5 minutes

After logging back in, you are running a standard KDE Plasma 6 desktop arranged
with Plasma Fusion's panels, widgets, and defaults. Here is what sits on screen
and where to tweak it.

## Desktop tour

### Top Bar & Clock Pill

The full-width top bar shows the focused application name (and optional Global
Menu) on the left, a centered **Clock Pill**, and status controls on the right.

- **Workspace dots** inside the Clock Pill show active workspaces; click or
  scroll to switch, or press `Meta+1`..`Meta+4`.
- **Calendar pop-up** opens when you click the date and time.
- **Dynamic tiling switcher** (full profile only) appears beside the workspace
  dots so you can switch a workspace between Floating, Master/Stack, and
  Dwindle.

### Live Chips & Dynamic Island

**Live Chips** sit beside the system tray and appear only while something is
active: microphone, camera, screen sharing, remote desktop / SSH logins, screen
recording, or Keep Awake. Clicking a chip shows which app holds the device and
lets you mute or stop sharing.

When you turn on **Hide the top bar automatically** in **System Settings >
Appearance & Style > Plasma Fusion > Desktop**, Live Chips turn into a centered
**Dynamic Island** whenever the top bar is hidden. The island shows active
privacy indicators, recordings, Keep Awake timers, playing media, and
volume/brightness notices. It stays off when the top bar is visible or in tablet
posture.

### Floating Dock

The bottom dock floats above the screen edge with pinned and running apps,
hover magnification, and circular progress rings during Dolphin file transfers.
You can resize it (Small, Medium, Large), move it to the left or right edge,
toggle window grouping, or place a dock on every screen from Plasma Fusion
Settings.

### Centered Launcher (`Meta+Space`)

Press `Meta+Space` (or `Meta`) to open the centered launcher. It combines your
pinned apps, a **Recent** apps chip, a **Places** chip for folders and drives,
and **Recent files** beneath the grid. Start typing to search apps, files,
windows, and built-in offline OS actions; the last search row hands any query
directly to full KRunner (`Alt+F2`):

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
  **Launch on Dedicated GPU** when Kicker does not already show one.

### Quick Settings (`Meta+A`)

Press `Meta+A` or click the top-right status pill (network, active VPN shield
indicator, audio, and battery) to open Quick Settings.

- **Editable tiles:** Click the pencil icon in the header to drag tiles into a
  new order, hide tiles you rarely use, or add opt-in tiles such as
  **Accessibility**, **On-screen keyboard**, and **Tablet mode** (so you can
  force tablet mode or bring up the on-screen keyboard on demand even on a
  regular laptop or desktop). Keyboard editing works too (`Ctrl+Arrows`,
  `Ctrl+Home`/`End`, `Delete`).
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
  a password prompt; inactive/remote sessions are denied—to require an admin
  password prompt, add the 3-line polkit override in
  [`AUDIT-GUIDE.md`](../security/AUDIT-GUIDE.md#requiring-authentication-for-charge-limit))
  and persists them across reboots and suspend/resume automatically while
  stepping aside whenever TLP manages thresholds.

### Quick Look (`Space` in Dolphin)

Select one or more files in Dolphin and press `Space` to preview them
instantly—images (including animated formats), PDFs, streaming archive listings
(`.zip`, `.tar.*`, `.7z`, `.deb`, `.cpio`, `.rar`—without extracting to disk),
rendered Markdown (press `M` or click **Source** to toggle raw syntax-highlighted
Markdown), CSV and TSV tables (with auto-detected delimiters and frozen headers),
syntax-highlighted text and code, audio, video, folder sizes, or thumbnails for
other files. Use arrow keys to step through selected files, `Ctrl+C` to copy
text, listings, or tables, `Enter` to open in the default app, and `Space` or
`Esc` to close. **Quick Look** is also in the Dolphin and desktop right-click
menus.

### Clipboard & Snippets (`Meta+V`)

Press `Meta+V` to open the Clipboard sheet with **All**, **Starred**, and
**Snippets** tabs, word search (ignoring case and accents), and instant
keyboard navigation:

- **Snippets tab:** Store reusable text templates with optional titles and
  tag pills. Click **New** (or **⋯ > Save snippet** on any text history entry)
  to create or edit a snippet (`Ctrl+Enter` saves). Choosing a snippet expands
  offline local-time tokens (`{{date}}`, `{{time}}`, `{{datetime}}`) and copies
  the result to your clipboard.
- **Plain-text strip (`Ctrl+Meta+Alt+V`):** Strip rich HTML or formatting from
  the current clipboard in place without opening the sheet (also available per
  text row under **⋯ > Plain text**).
- **Quick-pick (`Alt+1`–`Alt+9`):** Hold `Alt` in the sheet to reveal `1`–`9`
  badges on the first nine rows of the active tab, and press `Alt+1`–`Alt+9` to
  pick directly from the list or search box (bare digits still filter search).

### Copy Text & Capture Overlay (`Meta+Shift+T`)

Press `Meta+Shift+T` (or click the Copy Text button in the top bar, Quick
Settings header, or `Meta+V` Clipboard sheet) to freeze the screen in Plasma
Fusion's native capture overlay (`plasma-fusion-copytext`). A top mode strip
lets you switch modes with `1`–`4` or a click:

- **Text (`1`, default):** Drag a rectangle around on-screen text to run
  `tesseract` OCR and copy the result straight to Klipper with a **Text copied**
  notice. Click the language pill in the toolbar to toggle 1–4 installed OCR
  languages live (persisted to Spectacle's `spectaclerc`).
- **Pin (`2`):** Drag a box to float that native-pixel region above windows on
  `LayerTop`. Drag to move, scroll (or `+`/`-`) to zoom (`0.25x`–`4x`),
  `Shift+scroll` (or the hover button) to adjust opacity (`30%`–`100%`),
  `Ctrl+C` to copy, `Ctrl+S` to save to `Pictures/Screenshots`, and `Esc` or
  double-click to close.
- **Color (`3`):** Inspect native pixels through a crisp `15×15` freeze-zoom
  loupe with exact CSS Color 4 **OKLCH**, **HEX**, and **RGB** formatting. Use
  arrow keys to nudge `±1 px` (`Shift+Arrows` `±10 px`), `Tab` to cycle format,
  and click or `Enter` to copy via Klipper.
- **QR (`4`):** Drag a box around any QR code or barcode to decode it offline
  and copy valid UTF-8 text to Klipper. URLs are never auto-opened (the OSD
  explicitly notes `(URL not opened)`), and binary payloads are reported safely
  without corrupting the clipboard.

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

Plasma Fusion uses five clear places for configuration instead of duplicating
native Plasma screens:

| Configuration surface | How to open | What lives here |
|---|---|---|
| **Plasma Fusion KCM (5 tabs)** | System Settings > Appearance & Style > Plasma Fusion (`systemsettings kcm_plasmafusion`) | **Appearance** (Light/Dark/Sunset, accent, glass, high contrast, motion, app icons); **Desktop** (dock, Quick Settings pop-up width, auto-hide bar/island, meters, global menu, launcher, desktop icons/drag); **Windows & Input** (buttons, snap trigger, dynamic tiling shortcut presets, tablet mode, touchpad gestures); **Power & Session** (lock notifications, 10 % battery saver, indexing); **Backup & Reset** (v2 profile export/import, restore previous look, reset layout) |
| **Right-click widget dialogs** | Right-click a widget > Configure… | Launcher search sources (files, tools, windows, opt-in browser tabs) and Quick Keys; Quick Settings `popupWidth` (356–560 px) and start page; Clock Pill date format & menu width policy; Pen `showButton`; Weather location & units; System Meters sensors |
| **KWin Scripts** | System Settings > Window Management > KWin Scripts | Snap Layouts (`Gap`, `FillOtherHalf`, `PairWindows`, `LegacyWidthCycle`), Attached Dialogs, Window Placement Memory (`RememberSize`, `IgnoreApps`), Dynamic Workspaces (opt-in), Tablet `InternalOutputs` |
| **In-surface controls** | Directly inside pop-ups | Quick Settings pencil-icon tile editor, Wi-Fi/Bluetooth/Audio/Keep Awake/Charge Limit pages, Pen menu gear settings, Top-bar tiling menu, Alt+Tab workspace tabs |
| **CLI (`plasma-fusion`)** | Terminal in Plasma session | `setup`, `update`, `status`, `gate`, `restore`, `export`, `import`, `tiling-shortcuts`, `wallpaper-video fit`, `drop-user-copy`; root-only `greeter-apply.sh` & `plymouth-install.sh` |

Next: master keyboard workflows in [`SHORTCUTS.md`](SHORTCUTS.md), or configure
a 2-in-1 / stylus in [`CONVERTIBLE-AND-PEN.md`](CONVERTIBLE-AND-PEN.md).
