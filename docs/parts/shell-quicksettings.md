# Part: quick settings (`org.plasmafusion.quicksettings`)

The right side of the top bar and its pop-up, built from the Quick Settings boards
(`QuickSettings.dc.html`, `QuickSettingsLight.dc.html`, renders `desktop-dark-4` / `desktop-light-4`),
the top bar of `Main.dc.html` / `MainLight.dc.html` and the Wi-Fi tray panel of
`Popups.dc.html` / `PopupsLight.dc.html`. QML only, no compiled code.

## What it is

**In the top bar** (one widget, right to left as on the board, 6 px apart):

| Item | Board value | Source | Shown when |
|---|---|---|---|
| Notification bell, amber (#F2A65A) 7 px unread dot | 30 × 26, radius 13 | `org.kde.notificationmanager` history, `unreadNotificationsCount` | always (option); slashed bell while Do Not Disturb is on |
| System status pill: Wi-Fi, VPN shield, volume, battery icon + `NN%` | 26 px, radius 13, padding 12, gap 10, fill 8 % overlay; accent tint `rgba(91,157,255,.35)` + 1 px `rgba(138,184,255,.5)` while the pop-up is open | plasma-nm `ConnectionIcon` and `AppletProxyModel`, plasma-pa `PreferredDevice.sink`, `BatteryControlModel` | each icon only when its service has data (the accent VPN shield sits beside the network glyph while a plugin VPN or WireGuard tunnel is activated, switching to text colour while the pop-up is open); a gear icon when none has |
| Clipboard | 28 × 26, 16 px icon | the clipboard sheet (Plasma's clipboard model, below); Klipper's pop-up (`showKlipperPopupMenu`) without that module | option |
| Copy text from the screen | 28 × 26, 16 px icon (quick settings' copy-text glyph) | `Backend.session.copyText()`: the helper `plasma-fusion-copytext`, as Meta+Shift+T (docs/parts/device.md) | option, on by default; not in a compact bar (tablet posture, the width budget's step 2), where quick settings' header and the clipboard sheet have it |
| Phone | 28 × 26, 16 px icon | `org.kde.kdeconnect` `DevicesModel` (paired + reachable) | a device is connected |
| `EN` keyboard layout badge | 22 px, padding 7, radius 6, 1 px border 18 % | `org.kde.plasma.workspace.keyboardlayout` (KWin) | layout info exists (option: only with 2+ layouts); click = next layout, wheel = next/previous, right-click or press and hold = menu of the layouts (as the stock Keyboard Layout widget) |

The copy-text button (2026-10-17, Main board, the owner's request: one click, as a tray tool's
icon such as NormCap's) sits before the clipboard button: a click selects an area of the screen and
puts its text on the clipboard. Its option is the widget's "Copy text button" (`showCopyText`, one
of the settings the bars of every screen share), and at the width budget's step 2 it leaves the bar
with the phone and the clipboard. Test: `tests/topbar_test.py` (in CI; the bar on the real
backend): shown by default, quick settings' copy-text glyph and name, the clipboard button's size
and 6 px before it, a click and Return ask for copy text, its option off and a compact bar hide it,
the budget's step 2 counts its width; it fails without the button, with the button left out of the
budget, kept in a compact bar or shown with its option off.

The pill also takes the mouse wheel (volume ±5 %) and middle click (mute). The pill's and the layout
badge's wheel ignore a page scroll that is still turning as the pointer passes over them
(`FusionWheelGuard`, docs/parts/shared-blocks.md). Icons are the boards' line icons (24 px grid, 1.8
stroke) drawn with QtQuick Shapes, with the FileIcons board's level states (Wi-Fi bars, volume
waves, battery fill, charging bolt, 30 % / 10 % warning colours). When a plugin VPN or WireGuard
tunnel is activated (`services/Network.qml` `vpnActive`, `contents/code/network.js`), the pill adds
a 16 px (18 px in tablet posture, portrait included) accent shield (`Icons.shield`, tinted with
`pal.focus` at rest and `pal.text` while the pop-up is open) right after `NetworkGlyph`, suppresses
the fallback gear even when no underlying interface is active, exposes `VPN connected[: <names>]` as
its accessible status, and adds `VPN: <names>` (or `VPN: Connected`) to the pill's plain-text
tooltip (`Text.PlainText`) and accessible description. Upstream `plasma-nm`
`ConnectionIcon::setIcons()` compares `device->type() == 29` while KF6 `NetworkManagerQt` places
`Device::WireGuard` at `30` (after `Gre`), so full-tunnel WireGuard as `PrimaryConnection` either
falls into `setDisconnectedIcon()` (clearing `ConnectionIcon`'s own VPN flag and emitting a
disconnected/unavailable icon) or leaves the base icon empty (`"-locked"` at startup); `network.js`
recovers the underlying active non-VPN transport (Ethernet verified via `DeviceType == 1` so dummy
kill-switch profiles are excluded, Wi-Fi excluding an active hotspot, or mobile) and Wi-Fi signal
level from `AppletProxyModel` while `vpnActive` tracks both activated VPN rows and `-locked`.

**The pop-up** (356 px wide by default — configurable from 356 to 560 px in desktop posture via
`popupWidth`, both from the widget's settings dialog and from Plasma Fusion Settings under
**Desktop > Dock and top bar**, 10 px under the bar, 16 px from the screen edge, frame = the Plasma style's
`dialogs/background`, so radius, 88 % fill, edge, shadow and blur come from the Plasma style):

* battery chip (`82%`, 34 px, radius 17) with on-demand UPower live wattage (`+W` / `−W`), battery
  health (`Capacity`, falling back to `EnergyFull / EnergyFullDesign`), and charge-cycle telemetry
  (`contents/code/battery.js`, `services/Battery.qml`; queries individual system batteries over
  UPower only while the pop-up is open — zero background polling while closed — ignores peripheral
  batteries and `DisplayDevice`, shows live wattage inline inside the battery chip when the pop-up
  is widened and underneath the header at default 356 px width, and appends the telemetry line to
  both the battery chip and top-bar pill tooltips), plus five 34 px round buttons: screenshot (Spectacle's
  rectangular-region shortcut), copy text from the screen (after the pop-up closes: the selected
  area's text to the clipboard with `plasma-fusion-copytext`, found in the setup's helper
  directories in their order, else `spectacle --region`, where Extract Text copies it; the same as
  Meta+Shift+T, the top bar's and the clipboard sheet's copy-text buttons, docs/parts/device.md),
  System Settings,
  lock, leave (logout / restart / shut down
  prompt); to their left the pencil that edits the tiles (0.5.0, section "Editable tiles"; in tablet
  posture it is in the tablet row);
* volume slider with mute button and chevron to the output chooser (up to 100 %, or 150 % with
  Plasma's "Raise maximum volume", `plasmaparc` read through plasma-pa's `GlobalConfig`; a volume
  set above the limit elsewhere is kept by a step up, and every wheel or key step counts from the
  real volume, not the slider's clamped value: 140 % steps down to 135 %, ten quick steps to 90 %);
  brightness slider
  (8 px track, 20 px white knob with shadow, `#5B9DFF` fill = colour scheme DecorationHover) of the
  first display (internal panels first), with a chevron when there is more to set: the
  **Brightness** page (`DisplayPage.qml`) has a slider for every display PowerDevil can dim and the
  keyboard backlight (`KeyboardBrightnessControl`, stepping through its levels), as the stock
  Brightness widget; the sliders' wheel, arrow keys and Page Up/Down move at least one step (Left
  and Right follow a mirrored, right-to-left layout), and count as a drag until the input pauses
  (600 ms), so each slider follows its value again after it. With a keyboard
  light and no display to dim (a monitor without DDC/CI), the keyboard backlight's slider takes the
  brightness slider's place;
* microphone/input volume and mute when a recording input exists; its chevron opens the input
  chooser. Sound has Output, Input and Applications tabs. Applications lists active playback and
  recording streams with independent volume, mute and device routing, using the native plasma-pa
  models; it updates when streams start/stop. Virtual microphones such as noise-suppression inputs
  are supported. The existing output controls remain independent;
* 60 px tiles, radius 16, accent fill when on: seven always (the six below and Keep awake), six
  conditional when they apply (**Airplane mode** filling row 4 beside Keep awake whenever a Wi-Fi
  or mobile radio exists, **VPN** when NetworkManager VPN/WireGuard profiles or Tailscale are
  available, Disks & Devices, Wi‑Fi hotspot, Charge limit, Tablet mode on convertibles or when
  overridden), plus opt-in tiles waiting in Edit Mode (**Accessibility**, **On-screen keyboard**,
  and **Tablet mode** on non-convertibles), in this order unless
  the user changed it (section "Editable tiles"):
  Wi-Fi (SSID; body toggles Wi-Fi, chevron opens the network list),
  Bluetooth (`N connected` / device name; body toggles, chevron opens the device list with inline
  PipeWire/PulseAudio codec badges such as `LDAC`, `AAC`, `aptX HD`, `SBC`, `mSBC` and a per-device
  A2DP profile lock that keeps headphones on high-quality audio and snaps back if a voice app forces
  HFP, rate-limited to 3 snaps per 5 s),
  Night light (`From sunset`, `Until sunrise`, `From 19:00`, `Paused`, `Off`; toggles KWin's
  Night Light inhibition, turns Night Light on when it is off),
  Do not disturb (`Off`, `On`, `Until 18:00`, `Until Mon 06:00`; same code path as Plasma's own
  shortcut, with OSD),
  Power mode (`Power saver` / `Balanced` / `Performance`; through PowerDevil, which uses tuned-ppd
  on the ThinkPad; `contents/code/power.js`, tested by `tests/power.test.js`). The chevron opens
  the **Power mode** chooser (`ProfilesPage.qml`): the profiles the daemon offers with the active
  one checked, a click switches straight to one, `Power settings` opens the power management
  settings. The body is on in any profile but Balanced, as GNOME's Power Mode toggle: a click goes
  back to Balanced, and from Balanced to the last other profile chosen in a Quick Settings widget
  in this session (Power saver at first), so Balanced to Power saver no longer passes through
  Performance. A profile the user did not choose there is not learned: one an application holds
  for a while (a game's Performance) or PowerDevil's own for the power source (it was, and a
  click then went to it), nor one the daemon refused: a choice counts once the daemon has switched
  to it (a refused Performance left the body going there instead of back to Power saver; test:
  `tests/tiles_edit_test.py` on a stand-in profiles service). As the stock
  Power and Battery widget: while the daemon inhibits Performance, the chooser lists it as
  `Unavailable` (it cannot be chosen, and the body skips it) and says why under the list (on a
  lap, too hot), as the tile's tooltip does, with when it may be slower and the applications
  holding a profile; a refused switch reads `Couldn't switch to …` on the tile (and `Couldn't
  switch` on the row) for 5 s. tuned-ppd 2.28 refuses `HoldProfile` ("Invalid bus name"), so holds
  come from power-profiles-daemon systems),
  Dark style (switches between the two Plasma Fusion Global Themes, see below),
  **Airplane mode** (toggles all wireless radios through `Backend.net.setAirplaneMode`, preserving
  per-radio restore state across `plasmashell` restarts),
  **VPN** (body disconnects an active NetworkManager VPN/WireGuard or reconnects the last-used
  profile; chevron opens `VpnPage.qml` listing NetworkManager VPN/WireGuard connections plus a
  Tailscale exit-node selector via local `tailscale status --json` when `tailscaled` is running,
  never prompting for root and surfacing an inline `--operator=$USER` hint if operator permission is
  needed),
  **Accessibility** (opt-in in Edit Mode; body toggles KWin's **Bedside grayscale** monochrome
  effect when supported, chevron opens `AccessibilityPage.qml` with Bedside grayscale preserving
  any prior Protanopia/Deuteranopia/Tritanopia filter, High contrast, Reduce motion, and Large text
  `+3 pt`),
  **On-screen keyboard** (opt-in in Edit Mode; toggles `plasma-keyboard` on demand even in laptop
  posture without popping KWin's mode OSD, restoring `InputMethod` once dismissed), and
  **Tablet mode** (always addable in Edit Mode on desktops/laptops too; body cycles Automatic / On /
  Off and chevron opens direct `Automatic` / `Force tablet mode` / `Force desktop mode` choices);
* **Keep awake** (`Off` / `On` / `1 h 5 min left`): manually blocks sleep, display power saving and
  automatic screen locking; a click turns it on until turned off, as before. Its page (the
  chevron, `Keep awake options`; titled **Keep awake**, with a switch) also keeps it awake
  `For 1 hour`, `For 4 hours`, `Until…` a time of day (a quarter-hour chooser in the locale's time
  format, starting at the quarter hour after an hour from now; a time already passed means
  tomorrow) or `Until turned off`, as Caffeine, Amphetamine and PowerToys Awake offer; the page
  says `On until 21:37 (1 h left)` (the hours and the minutes each in their plural form, joined by
  a translatable `%1 %2`, `Backend.qml` `durationText()`; test: `tests/tiles_edit_test.py`). The
  end is a wall-clock time kept for every widget of the
  shell (`Instances`), so the timer runs with the sheet closed and after a suspend still ends it
  (at most a minute late; `contents/code/keepawake.js`, tested by `tests/keepawake.test.js`);
  turning it off, here or in the hidden battery applet, drops the end. Across a plasmashell
  restart nothing is restored: Plasma's own manual inhibition belongs to the plasmashell process
  and ends with it, timed or not (checked in the test VM). The widget's root item has
  `keepAwakeUntil` (the end of a timed Keep awake, else 0) for the live chips in the same bar, which
  show the time left (docs/parts/shell-livechips.md). An accent coffee-cup icon stays in the
  status pill while it is on, including tablet posture; the pill's tooltip explains the active
  inhibition and, when timed, how long is left and until when.
  The tile uses Plasma's native `InhibitionControl`, so the hidden stock battery applet and all
  Fusion controls in the same plasmashell process agree on the manual state. Other applications'
  inhibitors are separate; turning this off leaves those in place. The popup can be closed without
  releasing the inhibition. Manual Lock still works. Normal timeout settings are never rewritten,
  and exiting the session releases the native requests. Missing PowerDevil or ScreenSaver service
  shows `Unavailable` with a disabled tile. Under the durations the page lists the **Sleep blockers**: the applications currently
  requesting to block sleep or idle screen locking, with their reasons, each with an `Allow this
  application's request` box (PowerDevil's `SetInhibitionAllowed`, as in the stock battery applet);
* **Wi‑Fi hotspot** (`Off`, `Starting…`, `On`; otherwise the reason: `Wi‑Fi in use`, `Wi‑Fi is off`,
  `Airplane mode`, `No Wi‑Fi radio`, `Unavailable`, `Failed to start`): plasma-nm's own hotspot
  (`Handler.createHotspot`, the stock Networks applet's code path and its settings in
  `~/.config/plasma-nm`): a WPA2 access point sharing IPv4, as a volatile profile that
  NetworkManager removes when it stops. plasma-nm offers it only on a free radio or while the
  connection runs over something else, so a single radio that carries the connection reads
  `Wi‑Fi in use`; the dimmed tile then opens the Wi‑Fi page, which explains it. A start that
  NetworkManager drops within 20 s reads `Failed to start`. The chevron opens the Wi‑Fi page,
  which also has the **Airplane mode** switch (with a Wi‑Fi radio or a modem): plasma-nm's
  setting and its handler's Wi‑Fi and mobile data switches, as the stock Networks widget, and the
  Bluetooth adapters over BlueZ from the widget itself, not the handler's own airplane step (its
  power-off comes late, after its asynchronous calls, and a quick exit could cross it; a refused
  power-on, BlueZ still busy with the previous change, is asked again, as is an adapter list
  BlueZ did not give at the exit, and such retries, like a restore still waiting for the soft
  block to clear, do nothing once airplane mode is on again, from anywhere) (Wi‑Fi, mobile data and
  Bluetooth off, and back on: the radios that were on are kept for every screen's widget in
  `Instances`, since each plasma-nm handler keeps its own copy (Bluetooth as the BlueZ adapters
  powered on, read and set over the system bus, not through the optional Bluetooth service: every
  adapter when BlueZ gave no answer; a soft rfkill block set meanwhile is cleared first, through
  the Bluetooth service when loaded; the radios are read before BlueZ is asked, and an answer
  arriving after airplane mode started elsewhere records nothing), and in each widget's settings
  (`airplaneRestore`) across a plasmashell restart, taken back only while airplane mode is still
  on, else dropped as stale; with no record, airplane mode having started elsewhere, all come back
  on), and the **VPN** connections (plugin VPNs and WireGuard: type `Vpn`
  or plasma-nm's `network-vpn` icon, as WireGuard has no type of its own in plasma-nm's Enums); a
  click connects one, or disconnects the active one (one shutting down shows `Disconnecting…` and
  waits, so a click cannot connect it again). Without a Wi‑Fi radio the tile's chevron
  (`Show VPN connections`, or `Show network options` with a modem alone) opens the page as
  `Network`: the VPN list and the airplane mode switch;
* **Disks & Devices** (device name, or `N devices`; accent while one is mounted), shown while a
  removable device is connected, with a USB-drive icon in the status pill: the stock Disks &
  Devices, which is not loaded where this widget is in the bar (desktop layout and
  `fusion-config.sh`). The data comes from Plasma's `hotplug`, `soliddevice` and
  `devicenotifications` engines (plasma5support, as Plasma 5's Disks & Devices used them; they push
  every change). Listed like the stock default filter: a device whose drive is removable or
  hot-pluggable, a camera or a media player (`contents/code/devices.js`). The page shows each with
  its state (`Not mounted`, `Mounting…`, `X free of Y` with a usage bar, `Removing…`); the row opens
  it (the file manager for a volume, which Solid mounts first, or the device's own action), the
  trailing button mounts it or safely removes it (Solid teardown; a disc is ejected), and the
  engine's own message shows under it (why removing failed and which applications hold the
  device, or that it can now be safely removed). A device plugged in while the session runs opens
  the sheet on this page (`popupOnNewDevice`, as the stock item does); the footer opens the
  Removable Storage settings. The `devicenotifications` engine logs an upstream deprecation notice
  in Plasma 6.7.5 (it still works there);
* media card (64 px, radius 16): album art or player icon, title, `Paused` / artist, previous,
  play/pause (36 px filled), next; shown only while a player exists. The player icon is the
  application icon; when libkmpris cannot read the player's desktop file (it then reports the
  generic `emblem-music-symbolic`), the desktop entry name is used as the icon name. As the stock
  Media Player widget: a seek slider with the elapsed and total time when the player can seek (the
  position is asked for when the sheet opens, when playback starts or stops, when the player or
  track changes, and every second while it plays with the sheet open; the player seeks when the slider is
  let go or the wheel or keys pause, so always on the track playing then; a drag let go on
  another player, title or length is dropped), and,
  with two or more players, a row of their icons to choose one (the first, a star, chooses
  automatically; `Mpris2Model.currentIndex`); a stopped player chosen there keeps the card while
  it can play, so it can be played or another chosen;
* `Notifications` header with `Clear all`, then the notification cards (app icon + name, time,
  summary, body, the notification's image, a linked file's preview, job progress with Pause and
  Cancel, a finished job's Open and Open Containing Folder,
  action buttons; the first action is the accent button for critical or persistent notifications,
  as the board's calendar reminder). Configure and close buttons on hover. Clicking a card runs
  its default action.

**Drill-down pages** replace the quick settings in the same card (back button, title, switch):
Wi-Fi (Popups board tray panel: connected network card with band, security and live speed,
`OTHER NETWORKS` list with signal levels and locks, inline password field for new WPA/WPA2/WPA3
networks, a `Wi‑Fi hotspot` section with Start/Stop and the reason when the radio can't run one,
the network name and the masked password with Show/Hide while it is on, and `Change name and
password…` (an empty password keeps the saved one, which plasma-nm generates on first use; it is
not read before that), `Hidden network…` and `Network settings`). A separate network-wide captive-portal card appears when
NetworkManager's last cached connectivity check reports `NM_CONNECTIVITY_PORTAL` (2): opening the
page makes zero connectivity probes (`PortalStatus.qml`), while an
explicit **Sign in** click resolves the portal's login URL through `plasma-fusion-portal-login`
(bypassing browser HSTS preload failures on distro probe hosts) and opens the validated URL in the
default browser, alongside an explicit **Recheck** button (`docs/parts/portal-login.md`). Bluetooth (paired devices, connect /
disconnect, `Pair a new device…`, `Bluetooth settings`), Sound output (choose the default sink).
A device row's "⋯" button (or right-click, press and hold, the Menu key) opens plasma-pa's own
device menu (`ListItemMenu` with the cards' `CardModel`, as the stock Audio Volume widget): its
ports (speakers, headphones) and the card's profiles (HDMI, analog, Pro Audio, off), shown only
when there is a choice. The Sound page also selects the default input and exposes per-application playback/recording
controls. Empty inputs or streams have explicit placeholders and a Sound settings link.

**Favorite outputs.** `FavoriteOutputs.qml` uses the same filtered sink model as Sound.
The star on each supported Output row is a separate keyboard and touch target. It never
selects the row. The unbound **Plasma Fusion: Next Favorite Output** shortcut sends
`next-favorite-output` through `openRequest`. The active screen cycles connected favorites
in the order they were added, wrapping after the last. When the default is outside that
list it starts at the first favorite. The default can also be a sink that Sound does not list,
such as a virtual one; it starts at its own saved place or the first favorite. If another listed
output has the default's name or key, the default may be an old object during a reconnect, and
the cycle opens Sound. This holds whether Sound lists the default or not, and for a default
without a key. If selection needs attention, Sound opens on Output.
The shared `Instances` singleton stores up to 32 keys in `plasmafusion-audio.ini` in the
user's configuration directory, outside exported panel layouts. A key uses the sink name and
device serial when available, or the Bluetooth address in a BlueZ sink name. Audio server
indices and display names can change or repeat. USB outputs require a serial on the sink or
its sound card. An ambiguous key or name stops the switch. An unavailable active port skips
that output even when a different port on it is connected.
Plasma can list a sink before its card, whose serial would change the key. A row whose card
index names a card that is not listed shows no star and refuses a toggle until the card is
there. It can still be selected, and its saved favorite stays. A Bluetooth output and an output
without a card (`PA_INVALID_INDEX`) get their star at once.
When all 32 slots are used and some favorites have no output in the list, Sound offers to
remove those. The button and its confirmation show only the count, and Cancel keeps the list.
Cancel returns keyboard focus to the offer, or to the Output tab once the missing outputs are
back. Focus also moves to the Output tab when the focused offer disappears, but not while another
tab is shown. A hidden offer or a closed confirmation ignores Return.
A favorite stays while a listed output has its key. A sink key also stays while an output
with its name is listed, unless that is the only output with the name, its card details have
arrived (or it has no card) and its serial differs from the saved one. So an unavailable port,
a shared name, or missing card details or serial keep a favorite, while an older unit of a
replaced USB device can go. Remove checks the outputs again and drops only offered favorites
that are still missing. Favorites are never removed automatically, and the change leaves the
default output and streams alone.

The optional `pactl set-default-sink` command targets one validated symbolic name. This avoids
the saved stream routing writes in pulseaudio-qt 1.9.0's `Context::setDefaultSink`. The selector
does not move streams, set a port or profile, change the microphone or adjust volume or mute.
The audio server decides which streams follow the default. Only one switch can run across the
bars at a time. If the target disappears, the command retains its reservation until it
returns or the deadline expires. Success requires both command success and Plasma reporting
the same live sink as its default. Plasma's `audioshortcutsservice` handles the notification and honors
the user's preference to hide it. Without that service, Quick Settings shows a single
confirmation if the same output is still current and no bar has confirmed a later switch.
The shared `Instances.outputSwitchSequence` counts confirmed switches, so a confirmation that
waits for the service check cannot announce after another bar's newer switch.
Missing tools, device removal or no confirmation within three seconds send
the user to Sound. Test `tests/favorite_outputs_test.py` with `PF_AUDIO_TEST=1` and an explicit
disposable `PULSE_SERVER` with `pf_test_speakers` as default, `pf_test_headset`, `pf_test_hdmi`
with a pinned playback stream, and a recording stream on the default `pf_test_input`. The
outputs have no card. The test counts confirmations and accepts a withheld label.

Keyboard: every control is reachable with Tab and has the design's focus ring (2 px, 2 px gap);
Space/Return activate, Right/Left moves between a tile and its chevron, Escape goes back a page or
closes the pop-up (in the tiles' edit mode it first ends that; its keys are in "Editable tiles"). The widget's global shortcut (Plasmoid shortcut) opens and closes the pop-up.
A notification card is in the tab chain itself (with the focus ring): Return, Enter or Space run its
default action (or open its one linked file), Delete closes it, and in the tablet Notification
Centre the Menu key or Shift+F10 opens its menu; its Configure and close buttons follow it in the
tab chain (shown while focused or hovered), and the list scrolls to the card that has keyboard
focus. Opening or leaving a drill-down page moves the focus with it; the ring is shown only when
that was done from the keyboard.

Colours: the boards' dark and light values (text `#E8EBF4` / `#141827`, secondary `#A3ABC2` /
`#5B6278`, overlays white / `#141827` at the board's alphas). Dark or light is chosen from the
background of the current colour set (panel for the bar, pop-up window for the card); accent,
slider fill, focus ring and link colours come from the colour scheme, so a user accent still applies.
Text uses the system UI font (Manrope under Plasma Fusion) at the boards' pixel sizes and weights.

## Files

```
packages/plasmoids/org.plasmafusion.quicksettings/
  metadata.json                     Plasma/Applet, id org.plasmafusion.quicksettings, GPL-2.0-or-later
  contents/config/main.xml          widget options (below)
  contents/config/config.qml        settings page list
  contents/ui/main.qml              PlasmoidItem: bar in the panel, own AppletPopup (margin 10)
  contents/ui/Backend.qml           null-safe facade over all services, palette, actions
  contents/ui/TopBar.qml            EN, phone, clipboard, status pill, bell
  contents/ui/PopupContent.qml      page stack + notification list, frame-padding compensation
  contents/ui/QuickSettingsMain.qml header row, sliders, tiles, media card
  contents/ui/WifiPage.qml          Wi-Fi drill-down
  contents/ui/BluetoothPage.qml     Bluetooth drill-down (with inline codec badge and A2DP profile lock)
  contents/ui/VpnPage.qml           VPN, WireGuard and Tailscale exit-node drill-down
  contents/ui/AccessibilityPage.qml Accessibility and Bedside grayscale drill-down
  contents/ui/PreCallPage.qml       Pre-Call Check and Global Mic & Camera Kill Switch drill-down
  contents/ui/PresentationPage.qml  Presentation Privacy Curtain master toggle and subsystem controls
  contents/ui/PresentationController.qml  Shared status, recovery and shortcut feedback
  contents/ui/AudioPage.qml         output and input device chooser, each device's ports and profiles menu
  contents/ui/FavoriteOutputs.qml   favorite output selection and default change confirmation
  contents/ui/DisplayPage.qml       brightness of every display and the keyboard backlight
  contents/ui/NotificationEntry.qml one row of the history: an app's group header or a card,
                                    and "Show N More" (the sheet and the Notification Centre)
  contents/ui/NotificationList.qml  the sheet's history rows as a Column, with their add and move
                                    transitions; first 25 model rows, then up to 25 notifications
                                    per click, excluding group headers from the click count
  contents/ui/ProfilesPage.qml      Power mode chooser (the Power mode tile's chevron)
  contents/ui/PowerPage.qml         Keep awake durations and the sleep blockers (the tile's chevron)
  contents/ui/ClipboardPage.qml     the clipboard sheet: search, All / Starred / Snippets, history and snippet lists, editors, QR code, Alt+1..9 quick-pick, and its cover while Presentation may be on
  contents/ui/ClipboardEntry.qml    one clipboard entry (text, image thumbnail, files), Alt-hold index badge and row actions (including Plain text and Save snippet)
  contents/ui/ClipboardQrView.qml   an entry's QR code (Prison; loaded apart, so the sheet loads without it)
  contents/code/clipboard.js        the sheet's search, previews, arrow-key steps and Alt+1..9 quick-pick (tests/clipboard.test.js)
  contents/code/snippets.js         local snippets JSON storage, tags, search and offline date/time token expansion (tests/snippets.test.js)
  contents/code/network.js          network status classification, -locked/-limited parsing and WireGuard transport recovery (tests/network.test.js)
  contents/code/tiles.js            the tiles' order, hidden/added opt-in tiles and new tiles' places (tests/tiles.test.js)
  contents/code/portal.js           captive-portal URL validation and helper JSON parsing (tests/portal.test.js)
  contents/code/bluetooth-audio.js  Bluetooth audio card matching, codec label extraction and A2DP lock state (tests/bluetooth-audio.test.js)
  contents/code/battery.js          UPower system-battery filtering, live wattage, design-weighted health and charge cycles (tests/battery.test.js)
  contents/code/tailscale.js        Tailscale local status JSON parsing and exit-node validation (tests/tailscale.test.js)
  contents/code/accessibility.js    KWin Bedside grayscale, High contrast, Reduce motion and Large text planners (tests/accessibility.test.js)
  contents/code/precall.js          Pre-Call Check device filtering, peak-meter scaling and kill-switch state (tests/precall.test.js)
  contents/code/presentation.js     Presentation Privacy Curtain helper argv/JSON parsing and subsystem summaries (tests/presentation.test.js)
  contents/ui/NotificationCard.qml  one notification
  contents/ui/NotificationThumbnail.qml, NotificationPreview.qml
                                    a linked file's preview (KIO's, through the stock applet's
                                    Thumbnailer; a plain image where that cannot load)
  contents/code/notifications.js    what a card shows (body images, the side image, ...)
  contents/ui/ConfigGeneral.qml     settings page
  contents/ui/components/           palette, line icons (Icons.js, LineIcon, Network/Volume/BatteryGlyph),
                                    Tile, FusionSlider, FusionSwitch, IconButton, TextButton, ListRow,
                                    PageHeader, FocusRing, FText
  contents/ui/services/             one file per data source, each loaded by a Loader:
                                    Network (plasma-nm), PortalStatus (cached NetworkManager
                                    connectivity through Workspace D-Bus; zero passive probes,
                                    explicit user-triggered recheck only), PortalLogin (explicit
                                    user-triggered sign-in launcher via plasma-fusion-portal-login),
                                    Audio (plasma-pa), Battery, PowerProfiles,
                                    KeepAwake (PowerDevil manual sleep/ScreenSaver inhibition),
                                    Display (brightness, Night Light, light/dark pairing), Media (MPRIS),
                                    Notifications, Keyboard, KdeConnect, Bluetooth (BluezQt),
                                    BluetoothAudio (PipeWire/PulseAudio A2DP lock and codec readout),
                                    Tailscale (local tailscale status --json exit-node selector),
                                    Accessibility (Bedside grayscale, High contrast, Reduce motion, Large text),
                                    PreCallSources (plasma-pa VolumeMonitor, kpipewire camera list, camera kill-switch bridge),
                                    PreCallCameraPreview (explicit opt-in PipeWireSourceItem camera preview, Loader-gated),
                                    Session, Exec,
                                    Clipboard (Plasma's clipboard module: Klipper's history),
                                    TabletPolicy (keyboard policy, on-screen keyboard, rotation lock,
                                    tablet-mode setting, full-screen apps; QS-1; posture
                                    settings: power button, touch edge, TABLET2 P0/N1),
                                    TrayItems (hidden stock tray items shown while active)
tools/build.d/71-quicksettings.sh   copies the package to $STAGE/.local/share/plasma/plasmoids/
```

Settings the running session follows (Night Light, the notification pop-ups and history of an app,
the tablet policy's keyboard, touch edge, gesture lock, tablet-mode setting and full-screen apps)
are written with `plasma-fusion-config-write` through `components/FusionConfigWrite.js` (the shared
library the build copies there, packages/common/): the same file contents as `kwriteconfig6
--notify`, and a change notification that reaches the bus also when the CPU is busy
(docs/parts/config-write.md, issue 291); where the helper is not installed, `kwriteconfig6
--notify` with the same arguments, whose notification can be lost. `tests/tablet_policy_test.py`
runs the policy's writes through Plasma's executable engine and checks each value and its
notification, and one write without the helper.

Each opening reads current settings, including the charge limit. `services/Exec.qml` reuses
retired command names because Plasma keeps the names in a QML property map. Overlapping calls
use separate names. A callback can immediately request another read without receiving the
last cached result. `tests/exec_test.py` checks these cases on Plasma's executable engine.

## Build, install, apply

```
tools/build.sh quicksettings        # -> stage/home/.local/share/plasma/plasmoids/org.plasmafusion.quicksettings
# or for one user without the build tree:
kpackagetool6 -t Plasma/Applet -i packages/plasmoids/org.plasmafusion.quicksettings   # -u to upgrade
```

Placing it (Global Theme layout script or `org.kde.PlasmaShell.evaluateScript`), at the right end
of the 34 px top bar, after the system tray:

```js
var tray = topBar.addWidget("org.kde.plasma.systemtray");
var qs = topBar.addWidget("org.plasmafusion.quicksettings");
tray.currentConfigGroup = ["General"];
tray.writeConfig("hiddenItems", [
    "org.kde.plasma.networkmanagement", "org.kde.plasma.volume", "org.kde.plasma.battery",
    "org.kde.plasma.bluetooth", "org.kde.plasma.brightness", "org.kde.plasma.notifications",
    "org.kde.plasma.keyboardlayout", "org.kde.kdeconnect", "org.kde.plasma.clipboard",
    "org.kde.plasma.mediacontroller"]);
// optional: a key for the pop-up, e.g. qs.globalShortcut = "Meta+Alt+S";
```

This is the minimal placement. The Global Theme's layout script does more: it writes both
`hiddenItems` and `disabledStatusNotifiers` for fifteen ids (`TRAY_ITEMS_REPLACED` and
`TRAY_ITEMS_HIDDEN` in `org.kde.plasma.desktop-layout.js`, also used by `ensure-topbars.js`) and
does not load Disks & Devices where quick settings is in the bar (desktop-cards.md, "Update").

System tray keys (containment config of the tray, group `[General]`):

* `hiddenItems` = the ten ids above. The first six are what the pill, the tiles and the bell
  replace; the next three are drawn by this widget (EN, phone, clipboard), so they must not show
  twice; `org.kde.plasma.mediacontroller` is replaced by the media card.
* Do **not** remove them from the tray (`extraItems`) or disable them: hidden items stay loaded, and
  this widget needs them loaded. The Notifications applet owns the notification pop-ups and the
  Do Not Disturb bookkeeping (the tile triggers its `toggle do not disturb` shortcut); the Clipboard
  applet hosts Klipper, whose history the clipboard sheet shows; Battery/Brightness/Networks keep
  their warnings and password prompts.
* `shownItems` must not list any of them.
* Note: the tray shows its expander arrow while a passive application status icon exists (for
  example the XWayland video bridge, which registers a while after login). The stock items Fusion
  hides are disabled as status notifiers, so they never bring it up, and Disks & Devices is not
  loaded at all. That arrow is the stock tray's and is not on the board.

### Hidden tray items while active (P1)

The layout hides Vaults, Display Configuration, Printers and the input-method item in the tray
(`TRAY_ITEMS_HIDDEN`: `disabledStatusNotifiers` and `hiddenItems`) so that, passive, they do not
bring back the expander arrow, and the tray has no key for "hidden while passive". This widget
supplies it for the tray in its own panel (`services/TrayItems.qml`, `contents/code/tray.js`):
it reads each stock item's own status from the tray (`Plasma::Containment::applets`,
`Plasma::Applet::status`), and while one is active it adds the id to the tray's `shownItems`
(through the tray's configuration, which the tray reloads at once); `shownItems` wins over both
other lists (6.7.5 `calculateEffectiveStatus`), so the stock item shows in the bar, with its own
pop-up (lock or open vaults, the print queue, screen layouts and presentation mode, the keyboard
switch). When it is passive again the id goes out of `shownItems` and the item is hidden, without
the arrow. Shown while:

| Item | Shown while (the item's own state, checked in the 6.7.5 sources) |
|---|---|
| `org.kde.plasma.vault` | a vault is open (`hasOpenVaults`: Active) |
| `org.kde.plasma.printmanager` | a print job is queued (Active; Passive with printers and no job, Hidden without a printer) |
| `org.kde.kscreen` | presentation mode is on (its own switch: Active), or more than one screen is connected (the item stays Passive then, but its layout choices matter) |
| `org.kde.plasma.manage-inputmethod` | it is active (6.7: the on-screen keyboard disabled or set to all input devices, an application with text input in tablet mode; 6.8: the keyboard would show), outside tablet posture, where the tablet row's keyboard button already covers it (TABLET 4.3) |

Disks & Devices stays replaced by its page and is not loaded. An id the user moved out of
`disabledStatusNotifiers` (any visibility chosen in the tray's settings does that) is the user's:
this widget neither adds nor removes it, and it never touches other `shownItems` entries. Each
screen's widget handles its own bar's tray. A stale entry (plasmashell ended while an item was
shown) is taken out when the widget starts. When the widget leaves the tray (it is removed, which
Plasma reports as `Plasma::Applet::destroyedChanged` while its undo notification shows, or it moves
to another bar) it takes the ids it added out of that tray's `shownItems`, since nothing else would
and they would stay in the bar for good; an undone removal shows them again. Nothing is migrated: the layout's lists are unchanged,
so existing layouts get this with the updated widget, at the next login or plasmashell start. A
pop-up left open when its item hides (a vault locked from its own pop-up) stays open until it is
closed. Without quick settings in the bar (a tray on its own) the items stay hidden as before.

Widget options (`[General]` of the widget, `contents/config/main.xml`, also in its settings page):

| Key | Default | Meaning |
|---|---|---|
| `showKeyboardLayout` | true | EN badge |
| `keyboardLayoutAlways` | true | badge also with a single layout (the board shows it) |
| `showKdeConnect` | true | phone button while a device is connected |
| `showClipboard` | true | clipboard button |
| `showBatteryPercent` | true | `NN%` in the pill |
| `showNotifications` | true | bell and notification list |
| `popupOnNewDevice` | true | open the sheet on Disks & Devices when a removable device is plugged in |
| `popupGap` | 10 | px between the bar and the pop-up |
| `popupScreenMargin` | 16 | px between the pop-up and the screen edge |
| `popupWidth` | 356 | desktop pop-up width in px (356–560, scaled with text and capped to the screen width; tablet posture keeps 400 px landscape / `min(W - 32, 560)` portrait; shared across all screens' bars; `contents/code/sheet.js`, `tests/sheet.test.js`) |
| `startPage` | main | page shown on open: `main`, `wifi`, `bluetooth`, `audio` (settings page: "Page shown when opened") |
| `keyboardPolicy` | tablet | on-screen keyboard (kwinrc `[Wayland] InputMethod`): `tablet` (tablet posture only; the process stops on the laptop), `touch` (always, KWin shows it on a touch), `never` (settings page: "On-screen keyboard") |
| `tileOrder` | (empty) | StringList: the tiles in the user's order (ids in `contents/code/tiles.js`: `wifi`, `bluetooth`, `nightlight`, `dnd`, `power`, `darkstyle`, `keepawake`, `airplane`, `vpn`, `devices`, `hotspot`, `chargelimit`, `tabletmode`, `accessibility`, `osk`, `presentation`, `precall`); empty: the default order (section "Editable tiles") |
| `hiddenTiles` | (empty) | StringList: the tiles taken out of the grid; a conditional tile listed here never shows |
| `addedTiles` | (empty) | StringList: default-hidden opt-in tiles (`accessibility`, `osk`, or `tabletmode` on non-convertibles) explicitly added by the user in Edit Mode (shared across every bar) |
| `lockedA2dpDevices` | "" | JSON array of up to 32 normalized Bluetooth MAC addresses locked to high-quality A2DP audio output (`contents/code/bluetooth-audio.js`, shared across every bar) |
| `lastVpnConnection` | "" | NetworkManager connection path of the last VPN or WireGuard profile activated from Quick Settings, used by the VPN tile quick-toggle (shared across every bar) |
| `clipboardSnippets` | "" | local reusable clipboard snippets as bounded JSON (`contents/code/snippets.js`, max 200 items; shared across every screen's bar via `sharedKeys` and preserved by `ConfigGeneral.qml`) |
| `openRequest` | "" | written by other shell parts: `MODE:NONCE[:OUTPUT]` with `sheet`, `notifications`, `toggle`, `close`, `clipboard` (the clipboard sheet, or closed when it is open: Meta+V), `plain` (strip formatting from the active Wayland clipboard via `plasma-fusion-clipboard-plain` and Klipper `setClipboardContents` without opening the sheet), `keepawake` (the Keep awake page, opened on its own: the live chips' Keep awake chip, with this widget's output), `quiet-session` (the Quiet Session page on the chip's screen), `vpn` (the VPN and Tailscale exit-node page), `accessibility` (the Accessibility and Bedside grayscale page), `presentation` (the Presentation Privacy Curtain page), `precall` (the Pre-Call Check and Mic & Camera Kill Switch page), `next-favorite-output` (cycle favorite audio outputs once across all bars, opening Sound if needed), `toggle-nightlight` (`Backend.night.toggle()`), `toggle-dnd` (`Backend.dnd.toggle()`), `toggle-darkstyle` (`Backend.darkStyle.toggle()`), `toggle-keepawake` (`Backend.keepAwake.toggle()`), `toggle-grayscale` (`Backend.accessibility.toggle()`), `toggle-osk` (`Backend.osk.toggle()`), `toggle-presentation` (`Backend.togglePresentation()`), and `toggle-killswitch` (`Backend.toggleKillSwitch()`) (direct OS toggles that act without opening the sheet, usable before the sheet has been opened because `Backend.qml` creates those facades unconditionally); without OUTPUT only the widget on KWin's active screen acts, and only the leader when KWin does not answer or names no output (0.5.0; before, every widget did: the sheet opened on every screen); a widget that does not know its bar's output from the bar's screen geometry yet (its name is then the window's guess, which can name another screen) keeps a request that names an output until it does, 2 s at most, and then decides on the guess, where it decided at once and the request was lost (`MODE NONCE` accepted too; `contents/code/requests.js`, `tests/requests.test.js`, `tests/pages_test.py`) |
| `glass` | `full` | written by the settings module and the power service (`full`, `reduced`, `solid`); `solid` draws only the tint behind the Notification Centre (no wallpaper picture) |
| `debugAction` | "" | testing only: `dump:TAG` logs the sheet geometry and scrolling, every visible target with its centre and size, the history's count and unread count, the output (with "(guess)" while it is not known from the bar's geometry), the tablet policy state, the sheet's window against its content (`frame`: window, padding, the content's place, size and wanted size) and, on the clipboard sheet, its mode, entries shown, stars, current row and search; `keepawake:SECONDS` starts a timed Keep awake that ends after SECONDS (the sheet offers hours) |
| `lightLookAndFeel` / `darkLookAndFeel` | `org.plasmafusion.light.desktop` / `org.plasmafusion.dark.desktop` | Dark style fallback targets |

Dark style: when kdeglobals `[KDE] DefaultLightLookAndFeel` / `DefaultDarkLookAndFeel` pair the two
Plasma Fusion themes (or the user is on a non-Fusion theme), the tile uses Plasma's own
`DarkModeControl` (same as the Brightness applet: sets `LookAndFeelPackage` and runs
`plasma-apply-lookandfeel -a`). When a Plasma Fusion theme is active but not paired, it runs
`plasma-apply-lookandfeel -a <the other Fusion theme>` if that package is installed. Toggling
Dark style also resets `org.gnome.desktop.a11y.interface high-contrast` to `false` (and clears
`accessibility.highContrastActive` when loaded) so the XDG portal `contrast` setting does not stay
stale after leaving High Contrast. The tile state follows the actual colours (dark background = On).

Night light when it is off in KWin: the tile writes `kwinrc [NightColor] Active=true` with
`plasma-fusion-config-write`, which sends KConfig's change notification (docs/parts/config-write.md).
The notification is required: KWin's Night Light reloads its settings only through KConfigWatcher (a
plain write, or KWin's `reconfigure()`, leaves it off). Where the helper is not installed the tile
writes with `kwriteconfig6 --notify`, whose notification can be lost, and Night Light then stays off
until KWin reads kwinrc again; without the command runner (`services/Exec.qml`) the tile opens the
Night Light settings instead.

## Verification

* Manual inhibition regression test (real Qt QML and Plasma's native plugin against private-bus
  endpoints; no live desktop changes):

  ```sh
  QT_QPA_PLATFORM=offscreen dbus-run-session \
    --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/keepawake_test.py
  ```

  Needs PySide6, python3-dbus, python3-gobject and PowerDevil's QML module. Checks default-off,
  both inhibitor endpoints, shared native state, preservation of another application's inhibition,
  service disappearance/return and complete release after repeated use; and the timed Keep awake:
  both widgets know the end, it ends on time with one release, an end left from a Keep awake
  turned off does not end the next one, `Until turned off` keeps a timed one going.

* Drill-down pages in the staged real QML with a stand-in backend (offscreen, in CI):

  ```sh
  STAGE=$PWD/build/stage tools/build.sh quicksettings
  QT_QPA_PLATFORM=offscreen dbus-run-session \
    --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/pages_test.py build/stage
  ```

  Power mode chooser: the offered profiles are listed and the active one checked, an inhibited
  Performance is `Unavailable` and a click on it switches nothing, the reason and the holders show
  under the list, a click on a profile chooses it directly.
  Keep awake page: the four durations, `Until…` folds out the quarter-hour chooser and `Start`
  passes its time, the state line for timed and untimed.
  Direct `openRequest` toggles (`toggle-nightlight`, `toggle-dnd`, `toggle-darkstyle`,
  `toggle-keepawake`): exercises `main.qml`'s `openRequest` / `performRequest` block with real
  `requests.js`, confirms each mode invokes its `Backend.qml` facade toggle without opening the
  sheet (and skips mismatched outputs), verifies the real staged `Backend.qml` exposes callable
  `toggle()` methods on all four facades while `popupOpen` is `false`, and checks `main.xml`.
* Default 356 px layout fit (long/German strings) and configurable `popupWidth` (offscreen, in CI):

  ```sh
  STAGE=$PWD/build/stage tools/build.sh quicksettings
  node packages/plasmoids/org.plasmafusion.quicksettings/tests/sheet.test.js
  QT_QPA_PLATFORM=offscreen dbus-run-session \
    --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/popup_width_test.py build/stage
  ```

  Checks clamping and posture/screen capping in `contents/code/sheet.js`, verifies `WifiPage`,
  `BluetoothPage`, and `QuickSettingsMain` fit strictly inside the 324 px inner column at default
  356 px width with shipped German strings and 100 % battery (stacking wide two-button footers
  cleanly onto two rows and unstacking them back onto one row when widened), and verifies
  `main.xml`, `main.qml` `sharedKeys`, and `ConfigGeneral.qml`'s `Pop-up width` spin box.
* Passive portal status through the real Workspace D-Bus module and a private python-dbus mock
  (offscreen, no real radio, profile, browser or host system bus):

  ```sh
  QT_QPA_PLATFORM=offscreen dbus-run-session \
    --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/portal_status_test.py
  ```

  The reader requires cached `ConnectivityCheckAvailable`, `ConnectivityCheckEnabled` and
  `Connectivity == NM_CONNECTIVITY_PORTAL`. The suite checks initial/reopened state, every connectivity
  value, malformed/incomplete/invalidated properties, delayed snapshots, hidden pages, real owner loss
  and rapid replacement, read errors, destruction and zero `CheckConnectivity` or property writes.
  Gate values must be D-Bus booleans and `Connectivity` a D-Bus `uint32`. Cached reads and change
  signals are scoped to the resolved unique owner; a delayed reply or signal from a retired owner
  cannot restore the note.
  `PortalStatus.qml` never polls and never creates another `PlasmaNM.NetworkStatus`. A partial live
  update that leaves required fields unknown triggers one fresh cached read, and `PrimaryConnection`
  is tracked optionally without adding extra reads. Explicit user-triggered `requestConnectivityCheck()`
  is verified separately from the zero-probe passive lifecycle.
* Captive-portal sign-in launcher (`services/PortalLogin.qml`, `contents/code/portal.js`,
  `packages/portal-login/plasma-fusion-portal-login`; `docs/parts/portal-login.md`):

  ```sh
  python3 packages/portal-login/tests/portal_login_test.py
  node packages/plasmoids/org.plasmafusion.quicksettings/tests/portal.test.js
  QT_QPA_PLATFORM=offscreen dbus-run-session \
    --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/portal_login_qml_test.py
  ```

  Verifies zero probes before click, single-flight busy state, validated browser launch handoff,
  stale-result cancellation on `PORTAL -> FULL`, disconnect/network switch and page close,
  already-online recheck without browser launch, defense-in-depth URL rejection and error recovery.
  The page suite (`pages_test.py`) verifies the separate portal card, **Sign in** and **Recheck**
  buttons, accessible names/roles, focus restoration to Back on clearance and >= 44 x 44 px touch
  targets while keyboard, password and hotspot flows continue to work. An isolated Plasma 6.8.3 session also verified cached
  display and live Full clearance; candidate and unmodified baseline both made the existing network
  stack's three startup `CheckConnectivity` calls, with only cached reads added for this note.
  A separate fresh Fedora 44 VM with real NetworkManager 1.56.1 verified `PORTAL` and `FULL` against a
  controlled IP-based HTTP fixture (the expected Fedora `OK` body), including disabled checks and service
  restart. This is not a physical provider or browser sign-in test.
* New-network Wi-Fi dispatch is also checked with the real plasma-nm module on private system and
  session buses (`python3-dbusmock`; no real radio or saved profile is used):

  ```sh
  STAGE=$PWD/build/stage tools/build.sh quicksettings
  QT_QPA_PLATFORM=offscreen python3 \
    packages/plasmoids/org.plasmafusion.quicksettings/tests/network_ap_test.py build/stage
  ```

  In plasma-nm 6.7.5 and 6.8.1, a long-lived `NetworkModel` can keep an unsaved network's old
  `SpecificPath` when the reference access point changes. NetworkManager refuses an expired AP
  path with “was not in the scan list”; an ordinary new connection can still work on a fresh
  scan. For networks with known security, Fusion now takes a short-lived native model snapshot
  on submission and matches the
  selected device, SSID and security exactly. It rejects missing, changed, saved-elsewhere or
  ambiguous matches. The snapshot is destroyed after the synchronous lookup; no password is
  stored in it. A successful return means the request was handed to the native handler, not that
  it reached NetworkManager or association completed. Later NetworkManager errors still use its
  native notifications.
  The same plasma-nm versions label a new open network with unknown security. That passwordless
  path now validates the exact selected AP in the fresh snapshot too. It keeps the native handler's
  security detection rather than guessing a security type or substituting another AP. If the AP
  changed, the request is refused with the existing explanation and the list is refreshed for an
  explicit new selection. Opening the Wi-Fi page also replaces the native model, so a long-lived
  panel does not keep offering an expired AP. The preceding replacement is destroyed; the proxy
  models remain in place. An AP can still disappear after the final check and before activation.
  Closing the list or activating a saved connection
  clears any previous dispatch error.

  The test covers open networks, WPA2 and WPA3, AP replacement, identical SSIDs on another device, disappearance,
  security changes, unknown security, a profile saved meanwhile and the full backend facade.
  Open/unknown-security replacement also checks rejection, fresh-list reselection, preservation
  of encrypted security and model cleanup across repeated page openings.
  The page tests cover preserving a rejected password entry, clearing it on submission or
  cancellation, and invalidating it when the selected security or saved profile changes.
* Status pill VPN indicator (native `plasma-nm` on private buses via `python3-dbusmock`, plus
  `tests/network.test.js` under `node` and stand-in pill checks in `tests/topbar_test.py`; in CI):

  ```sh
  STAGE=$PWD/build/stage tools/build.sh quicksettings
  QT_QPA_PLATFORM=offscreen python3 \
    packages/plasmoids/org.plasmafusion.quicksettings/tests/vpn_indicator_test.py build/stage
  ```

  Covers plugin VPN activation lifecycle (`Activating` stays hidden, `Activated` shows the accent
  shield and tooltip, deactivation clears both), live WireGuard over Wi-Fi and wired (including
  `refreshNetworkModel()` model swaps), full-tunnel WireGuard already active as `PrimaryConnection`
  at startup over Wi-Fi and wired (recovering transport kind and Wi-Fi signal level), exclusion of
  active dummy kill-switch interfaces from wired recovery (with and without an active Wi-Fi uplink),
  multiple active VPNs joined with `", "`, and solo VPN with no underlying interface (suppressing
  the fallback gear). `tests/topbar_test.py` additionally checks dark/light resting `pal.focus` vs
  open-popup `pal.text` colours, unnamed VPN fallback strings, plain-text tooltip rendering for
  markup-like VPN names, tablet portrait 18 px sizing, and defensive `net.available` and
  fallback-gear guards.
* The on-screen keyboard's replies (offscreen, Plasma's D-Bus module, a stand-in KWin on a private
  bus whose `/VirtualKeyboard` and `/Effects` answer after 400 ms; in CI):

  ```sh
  QT_QPA_PLATFORM=offscreen dbus-run-session \
    --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/tablet_policy_test.py
  ```

  KWin's keyboard state reaches the policy; a reply that comes after the policy was destroyed (the
  state, the keyboard shown, a property set, KWin's Overview asked about in tablet posture) throws
  nothing. Each of the four handlers without its check fails it. The settings-file session
  (`packages/kcm-cpp/tests/scenario-settingsfile.sh`, two screens) logged the two TypeErrors during
  the import without the change and none with it, 22 of 22 checks passing both times.
* Hidden tray items while active (offscreen, Plasma's `org.kde.plasma.core`, a stand-in panel and
  tray with the stock ids and a writable configuration; in CI):

  ```sh
  QT_QPA_PLATFORM=offscreen dbus-run-session \
    --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/trayitems_test.py
  ```

  An active vault or printers needing attention go into `shownItems` and out again when passive,
  the user's own entries and ids stay, the input-method item not in tablet posture; the widget
  removed (and the removal undone), moved to another bar's tray and to a bar without one, the tray
  it left gets its items back; the rules themselves are `tests/tray.test.js`.

* `qmllint` (Qt 6.11.2) over all 37 QML files of the package: no errors; the remaining warnings are static-analysis
  limits (types and singletons that plasma-pa registers from C++, `ListView.currentItem` methods,
  attached `KRoleNames` on a model held in a `var`). `metadata.json` parses, `main.xml` is well formed.
* Offline preview on the laptop (no windows on the user's display): PySide6 6.11 `QQuickView`,
  `QT_QPA_PLATFORM=offscreen`, fonts through a private fontconfig file, a mock backend with the
  boards' data, rendered over the board renders at the board positions, plus keyboard focus
  walks with `QTest.keyClick(Tab)` (focus rings on sliders, tiles, chevrons, buttons) and mouse
  runs with `QTest.mouseClick` / drags: every tile body and chevron, the four header buttons, mute,
  both sliders (dragged: 0.65 → 0.24, 0.83 → 0.33), media buttons, `Clear all`, notification
  actions, and the Wi-Fi page (switch, `Disconnect`, open network row) reach the right backend call.
* Private virtual sessions on the ThinkPad (`tools/vsession/remote.sh qs-1 … qs-4`, prefix `qs-`):
  all parts built into `scratchpad/build-qs/home`, prototype colour schemes and the fonts added to
  the test HOME only, top panel created with `evaluateScript`, pop-up opened through the widget's
  global shortcut (`kglobalaccel invokeShortcut "activate widget <id>"`), notifications sent with
  `notify-send -A …` (during Do Not Disturb, so they stay live with their actions), a small MPRIS
  player for the media card. Run qs-3/qs-4 also started a private PipeWire + pipewire-pulse with two
  null sinks and a stand-in for PowerDevil's brightness and power-profile D-Bus objects (so nothing
  touched the real backlight or the real tuned profile), then stopped them at run time.
  Wi-Fi, Bluetooth, battery and keyboard layout were the real, read-only system services.
  Nothing on the ThinkPad was toggled.
* plasmashell was restarted inside the session with `QT_FORCE_STDERR_LOGGING=1`: no warning or
  error from this widget in any run (other lines come from stock applets and the missing session
  services of the virtual session).
* Screenshots and board side-by-sides: the shell-quicksettings build run of 2026-09-29
  (the maintainer's records)
  (`side-by-side-dark.png`, `side-by-side-light.png`, `side-by-side-wifi-{dark,light}.png`,
  `side-by-side-topbar.png`, `side-by-side-preview-{dark,light}.png`, `session-*.png`,
  `preview-keyboard-focus.png`; nearby Wi-Fi names are pixelated). The scenario, seed script,
  stand-ins and the preview harness are in `test-tooling/` there.
* Clipboard sheet (section "Clipboard sheet" below): `node tests/clipboard.test.js` (also run by
  `tools/build.sh quicksettings`) and, on Plasma's clipboard module in a throw-away HOME:

  ```sh
  STAGE=$PWD/build/stage tools/build.sh quicksettings
  QT_QPA_PLATFORM=offscreen dbus-run-session \
    --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/clipboard_sheet_test.py build/stage
  ```

* Graceful degradation seen in the sessions: no audio server → no volume icon, slider or output
  page entries; no PowerDevil → no brightness row, Power mode `Unavailable` (dimmed); no KDE Connect
  device → no phone; no player → no media card; no notifications → no list (bell opens an empty
  state); services stopping while running → rows disappear without errors.

## Deviations from the boards

* **The tiles' edit mode** (0.5.0) is not on the boards: the pencil uses the header's 34 px round
  button (44 in the tablet row), the remove badge the media card's play-button colours, the tray
  and its buttons the sheet's overlays and the Do Not Disturb choices' 30 px pill buttons, Done the
  accent button.
* **Notifications are inside the quick-settings card**, below the quick settings, as inset cards
  (6 % overlay, 1 px edge, radius 18). The board draws them as separate frosted cards on the
  wallpaper. Separate cards need either several pop-up windows or a transparent window, which has
  no KWin blur; one pop-up keeps the Plasma style's blur and one focus scope. The list scrolls when
  it would not fit on the screen.
* **Own pop-up window instead of the stock applet pop-up.** The stock pop-up of a non-floating
  panel is glued to the bar and the screen edge (square corners there). The widget therefore has
  no `fullRepresentation`; it opens a `PlasmaCore.AppletPopup` with a 10 px margin itself, placed so
  the card ends 16 px from the screen edge. Side effect: `plasmoid.expanded` is not used (the
  global shortcut, clicks and Escape work; scripts cannot expand it).
* **Time labels** are relative to now (`now`, `12 min ago`, `1 h ago`); the board's `in 10 min` is a
  calendar event time that notifications do not carry.
* **Night light semantics**: the tile is on while the screen is warm (night, or constant mode),
  as the board shows it off at 14:49 with `From sunset`. Clicking during the day pauses the coming
  evening (`Paused`), clicking again resumes; Plasma has no "turn on now until sunrise" without
  changing the user's Night Light mode.
* **Power mode** has a chevron and a chooser page (the board shows the tile only).
* **Drill-down pages** also exist for Bluetooth and sound output (the board draws only the Wi-Fi
  panel); they use the same layout.
* Wi-Fi speeds are shown only once NetworkManager reports traffic counters (hidden in the virtual
  session, where the statistics refresh request is not authorised).
* `Hidden network…` opens the network settings module (Plasma has no QML hidden-network dialog).

## Needs from other parts

* **Plasma style** (`plasma-fusion-dark` / `-light`): `dialogs/background` with the 22 px radius,
  88 % fill, 1 px 12 % edge, shadow and blur hint; the widget compensates any frame padding so the
  content keeps its 16 px inset (see "The sheet's window and its content"). Tooltips use
  `widgets/tooltip`.
* **Colour schemes**: Selection background `#2F6FDF` (tile and button accent), DecorationHover
  `#5B9DFF` (slider fill), DecorationFocus `#8AB8FF` / `#2F6FDF` (focus ring), link colours.
* **Global Theme / device setup**: set kdeglobals `[KDE] DefaultLightLookAndFeel=org.plasmafusion.light.desktop`
  and `DefaultDarkLookAndFeel=org.plasmafusion.dark.desktop` (Plasma's own dark-mode switch and
  automatic day/night switching use them; the tile falls back without them). Place the widget after
  the system tray with the tray keys above (the current layout script hides the first six; add
  `org.kde.plasma.keyboardlayout`, `org.kde.kdeconnect`, `org.kde.plasma.clipboard` and
  `org.kde.plasma.mediacontroller` to avoid duplicates). For the `EN` label set kxkbrc
  `[Layout] DisplayNames=en` (otherwise the badge shows the layout short name, `US`).
* **Fonts**: Manrope installed where fontconfig sees it. Qt only gets the separate weights of the
  variable `Manrope[wght].ttf` through fontconfig's named instances (checked on the laptop: with
  `QFontDatabase::addApplicationFont` Qt sees one instance and draws 400–600 alike and 700–800
  alike). Installing it to `~/.local/share/fonts/plasma-fusion/` works in plasmashell.
* **Icon theme**: app icons for the media card and notification cards come from the icon theme
  (the board's tiles need the PlasmaFusion theme).
* **Test tooling (lead)**: `tools/vsession/vsession.sh` starts plasmashell without
  `QT_FORCE_STDERR_LOGGING=1`, so Qt sends its log to the user journal and `plasmashell.log` stays
  empty; restart plasmashell in the scenario as done here, or add the variable to the script.
  In the virtual sessions a 34 px top panel came out 48 px tall (`panel.height = 34` is not kept);
  this is for the layout / Plasma style parts.

## Not verified

* Wi-Fi connect / disconnect, joining a network with a password, Bluetooth connect and turning
  radios off were not triggered on the ThinkPad: they go to the real system NetworkManager and
  BlueZ and would change the device's state.
* Lock and Leave buttons were not pressed in a virtual session: Leave opens the logout prompt,
  whose confirmation would reach the real machine's power management.
* KDE Connect phone button (no paired phone), vertical panels, touch mode.

(Mouse and keyboard interaction in a real session, the pill/bell open-close logic, Dark style,
Night light, Do not disturb and power profile switching were verified in the review, see below.)

## Review (2026-09-29)

An independent review of the part, integrated with every other part that exists today.

### What was checked

* Board values against the source of `QuickSettings.dc.html`, `QuickSettingsLight.dc.html`,
  `Main.dc.html` / `MainLight.dc.html` (top-bar right side) and `Popups.dc.html` (tray panel):
  pop-up 356 px, 16 px padding, 14 px gaps; header chip and 34 px buttons (fill 0.07, 17 px icons);
  sliders (8 px track, 20 px knob, shadow 0 2 6 at .35 / .14); tiles (60 px, radius 16, padding
  14 / 10 with chevron, 20 px icon, 13 px 800 title, 11.5 px subtitle at .85 / .9 white on accent);
  media card (64 px, 44 px icon, 36 px play button #e8ebf4 / #141827); notification cards (padding
  14, radius 18, 22 px icon, 11.5 / 13.5 / 12.5 px, 32 px radius-10 actions, first action accent
  for critical or persistent); top bar (EN 22 px radius 6 border .18 11 px 800, 28x26 icon buttons,
  pill 26 px radius 13 padding 12 gap 10, open tint rgba(91,157,255,.35) + 1 px .5 edge, bell
  30x26 with the 7 px #f2a65a dot at right 6 / top 4). All match; zoomed side-by-sides are in
  the evidence folder. Naming-table id, metadata (Authors, GPL-2.0-or-later) and the build script
  (`STAGE=… tools/build.sh quicksettings`, stage identical to the source) are correct.
* Drill-down pages in the staged real QML with a stand-in backend (offscreen, in CI):

  ```sh
  STAGE=$PWD/build/stage tools/build.sh quicksettings
  QT_QPA_PLATFORM=offscreen dbus-run-session \
    --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/pages_test.py build/stage
  ```

  Power mode chooser: the offered profiles are listed and the active one checked, an inhibited
  Performance is `Unavailable` and a click on it switches nothing, the reason and the holders show
  under the list, a click on a profile chooses it directly.
  Keep awake page: the four durations, `Until…` folds out the quarter-hour chooser and `Start`
  passes its time, the state line for timed and untimed.
* Hidden tray items while active (offscreen, Plasma's `org.kde.plasma.core`, a stand-in panel and
  tray with the stock ids and a writable configuration; in CI):

  ```sh
  QT_QPA_PLATFORM=offscreen dbus-run-session \
    --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/trayitems_test.py
  ```

  An active vault or printers needing attention go into `shownItems` and out again when passive,
  the user's own entries and ids stay, the input-method item not in tablet posture; the widget
  removed (and the removal undone), moved to another bar's tray and to a bar without one, the tray
  it left gets its items back; the rules themselves are `tests/tray.test.js`.

* `qmllint` (Qt 6.11.2) over all 37 QML files: no errors; the warnings are `i18n*` calls
  (injected by Plasma), plasma-pa singletons and `ListView.currentItem` methods (static-analysis
  limits only).
* Integrated test: all parts built into a private stage, the Global Theme applied inside virtual
  sessions `rqs-1` … `rqs-6` on the ThinkPad with `plasma-apply-lookandfeel -a
  org.plasmafusion.dark.desktop --resetLayout` (its layout script places this widget after the
  system tray), plasmashell restarted with `XDG_CONFIG_DIRS=$HOME/.config/kdedefaults:/etc/xdg` (as
  `startplasma` does; without it the Global Theme's Plasma style in `kdedefaults/plasmarc` is not
  read, see "Needs" below) and `QT_FORCE_STDERR_LOGGING=1`. Private PipeWire null sinks, a PowerDevil
  stand-in (brightness and profiles, now answering `setProfile` / `SetBrightness`) and an MPRIS
  stand-in; NetworkManager, BlueZ, UPower and the keyboard layout were the real read-only services.
* Real pointer and keyboard input in the virtual session through KWin's EIS interface
  (`org.kde.KWin.EIS.RemoteDesktop.connectToEIS` + libei, a small ctypes tool): pill and bell
  open / close / reopen, click outside closes, every drill-down page by its chevron, Escape back
  and close, Tab / Shift+Tab / Right focus walks, volume drag (pipewire sink went to 39 %), mute,
  brightness drag (stand-in received 74 … 25), Do not disturb on / off (tile and slashed bell),
  Power mode cycle (stand-in switched to `performance`), Night light enable and pause, Dark style
  off and on again (the whole desktop switched between the two Global Themes through the
  kdeglobals pairing and the tile followed), a notification action (`notify-send -A` printed
  `join`), close by mouse and by keyboard, Clear all, the empty bell state, nine long
  notifications (elided app name, two-line summary, four-line rich body with link, list scrolls
  and stops 16 px above the screen edge), clipboard button (Klipper pop-up), screenshot button
  (Spectacle launched), System Settings button (window opened, pop-up closed).
* Logs: no line from this widget in plasmashell's stderr in any run (the remaining lines are
  stock: kdeconnectd cannot start in a virtual session, PowerDevil keyboard brightness, kpipewire).

### What was fixed

* **Night light could not be turned on** (high): the tile wrote `kwinrc [NightColor] Active=true`
  without `--notify` and then called `org.kde.KWin.reconfigure`, which the Night Light plugin does
  not listen to; KWin stayed `enabled: false` (run rqs-3). Now `kwriteconfig6 --notify …`; KWin
  reports `enabled: true, running: true` after one click (rqs-4).
* **Settings dialog warning** (medium): `ConfigGeneral.qml` had no `cfg_startPage`, so opening the
  widget's settings printed "Setting initial properties failed: … does not have a property called
  cfg_startPage" (reproduced offscreen with the same initial properties Plasma passes). Added the
  property and a "Page shown when opened" combo box.
* **Notification close button not reachable from the keyboard** (medium): it was `visible` only on
  hover, so it never entered the tab chain. It now stays in the chain (transparent until focused or
  hovered, the time label shows otherwise) and the list scrolls to the card that has focus.
* **Media card showed a generic note instead of the player's app icon** (low): libkmpris reports
  `emblem-music-symbolic` when it cannot read the player's desktop file, so the desktop-entry
  fallback never ran. The generic name is now treated as "unknown", and `Kirigami.Icon` falls back
  to it when a theme lacks the app icon. With PlasmaFusion the card shows the board's Music tile.
* **Pop-up could end 12 px (not 16 px) above the screen edge** (low): the height limit was measured
  from the widget, but a non-floating panel's pop-up is placed against the panel window's edge.
  It is now measured from the panel window (checked: bottom edge at 884 on a 900 px screen).
* **Focus ring after a mouse click** (low): opening or leaving a drill-down page always used
  `Qt.TabFocusReason`, so a click on a chevron showed a focus ring on the Back button (and back on
  the chevron). The reason now follows how the page was opened / closed.
* **kdeconnectd activation with the phone button switched off** (low): the KDE Connect model is
  now loaded only when `showKdeConnect` is on (the model D-Bus-activates kdeconnectd).

### What remains (not fixed here)

* Notifications live inside the one frosted pop-up (builder's documented deviation). Separate
  frosted cards would need one window per card (or a transparent window, which gets no KWin blur
  in 6.7.5) and would split keyboard focus; the review agrees with keeping one pop-up.
* In the integrated session the top bar is 48 px, not 34 (known Plasma style issue, see
  `docs/parts/shell-topbar.md`); this widget follows it (pop-up 10 px below the bar either way).
* The stock tray next to this widget shows the expander arrow only for passive application status
  icons (desktop-cards.md, "Update"); the media controller and the stock items are hidden.

### Needs from other parts (added by the review)

* **Look-and-feel layout**: add `org.kde.plasma.mediacontroller`, `org.kde.plasma.keyboardlayout`,
  `org.kde.kdeconnect` and `org.kde.plasma.clipboard` to the tray's `hiddenItems`
  (`TRAY_ITEMS_REPLACED`); in the integrated session the tray showed a second play/pause icon and
  the expander arrow left of `EN`. Optionally set a global shortcut for this widget
  (`quickSettings.globalShortcut = "Meta+Alt+S"`), since the layout gives it none.
* **Lead / vsession tooling**: `vsession.sh` starts KWin and plasmashell without
  `XDG_CONFIG_DIRS=$HOME/.config/kdedefaults:/etc/xdg`. Plasma writes Global Theme values into
  `~/.config/kdedefaults/`, so `plasma-apply-lookandfeel` inside a virtual session does not change
  the Plasma style (no `plasmarc` in HOME) until plasmashell is restarted with that variable.
* **Lead / test tooling**: the EIS input tool (`pfinput.py`: `click X Y`, `drag`, `scroll`,
  `key tab|shift+tab|escape|…`) makes real clicks and key presses possible in the virtual sessions;
  it is in the evidence folder under `review-tooling/`.

### Evidence

The shell-quicksettings build run of 2026-09-29 (the maintainer's records), its `review-*.png`
files (network names pixelated): `review-side-by-side-{dark,light,topbar}.png` (board next to the
session), `review-{dark,light}-{bar,popup,wifi}.png`, `review-dark-{bluetooth,audio}.png`,
`review-{dark,light}-keyboard-tile.png`, `review-dark-keyboard-chevron.png`,
`review-dark-keyboard-close-notification.png`, `review-dark-many-notifications.png`,
`review-dark-many-keyboard-scroll.png`, `review-dark-cleared.png`,
`review-dark-nightlight-{enabled-fix,on,paused}.png`, `review-dark-clipboard-menu.png`,
`review-light-screenshot-button.png`. Scenarios, stand-ins and the input tool:
`review-tooling/`.

## Polish (2026-09-29)

See `docs/parts/polish.md`.

- Keyboard badge (decision): the current layout's `kxkbrc [Layout] DisplayNames` entry if the user
  set one, else its short name in capitals ("US" on the ThinkPad), also with a single layout;
  hidden only when KWin reports no layout. Nothing writes kxkbrc.
- `fusion-config.sh` gives the widget Meta+N (only when it has no shortcut and the key is free;
  undone by `fusion-restore.sh`). Meta+Alt+S is Plasma's screen-reader toggle. A layout rebuilt
  from System Settings (or `--reset-layout`) creates a new widget without the key; the next
  `fusion-config.sh` run gives it Meta+N again after removing the dropped widget's dead entry.
- Text weights (Font.Bold / Font.ExtraBold) resolve to the static font files: tile titles measured
  within 10 % of the board's ink, no synthetic bold.
- Tray items: the media controller and the other replaced items are hidden by the layout script;
  the expander arrow is with the desktop-cards part.

## QS-1 (2026-09-30): tablet sheet, keyboard policy, touch sizes

Work package QS-1 of the one-pass plan (TABLET 4.3 and 4.6, ADAPTIVE 5.3, BACKLOG S2, G18).

### Changes

- **Tablet bar** (TopBar.qml, tablet posture): the status pill 32 px (padding 16, gap 12, icons 18,
  battery % 14 px 800, tabular figures), the bell 44 x 44 (32 drawn, 8 px unread dot), a keyboard
  button (44 x 44, 32 drawn; shown while KWin's on-screen keyboard is available; shows or hides it),
  no EN badge, phone or clipboard (phone and clipboard become 52 px rows in the sheet), Wi-Fi and
  battery only in portrait. Every target covers the bar's whole height (`CanFillArea`); the last
  target keeps the board's 6 px from the screen edge (12 in tablet posture) whatever margin the panel
  has. A 24 px pull-down (TouchScreen) on the pill or the bell opens the sheet.
- **Width budget hooks** (with TOP-2): step 2 moves phone and clipboard into the sheet, step 6 hides
  the battery % (`budgetLevel`, `budgetSaving()`).
- **Sheet** (tablet posture): 400 px wide, 8 px under the bar, 12 px from the edge; in portrait
  min(W − 32, 560), centred (measured: 561 px on the 4/3 grid, centred). Header 44 px (chip radius 22,
  four 44 px buttons 12 apart); a **tablet row** of four 44 px toggles: rotation lock (a lock badge while
  locked), keyboard (show now), full-screen apps (the tablet script's `WindowMode`, applied through its
  shortcut), pen (opens the pen widget's menu; shown while a pen is connected, read from the pen widget
  in the same bar); sliders as 44 px fill bars with relative drag (a tap does not jump); tiles 64 px,
  radius 18, 12 apart; a **Tablet mode** tile (Automatic / On / Off, kwinrc `[Input] TabletMode`) where
  the posture can change by itself or the setting is not automatic; media card 72 px.
- **Touch sizes** (ADAPTIVE 5.3, touch mode = tablet posture or a recent touch): every icon button's
  target at least 44 x 44 (drawn size unchanged), text buttons 44 tall (the drawn pill keeps the
  text height), tile chevrons 44 wide, switch 48 x 28, slider knob 28, notification actions 44 tall
  (radius 12), the notification close button always shown (32 drawn, 44 target) beside the time,
  and a horizontal swipe dismisses a card (40 % of its width or 800 px/s; the card follows the
  finger). A target that owns a tap handler but is no control - the battery chip, the media card's
  album art - is at least 44 x 44 too. A long press on an icon button shows its label.
- **One Flickable** (ADAPTIVE 5.3): the page and the notification list scroll together when they are
  taller than the screen allows; the maximum height comes from the available area (the dock's reserve
  excluded). Before, only the list shrank and the rest was cut off.
- **Keyboard policy** (`services/TabletPolicy.qml`, TABLET 3.3): kwinrc `[Wayland] InputMethod` per
  posture, written with `--notify` only when it differs and only once KWin has reported the posture;
  `VirtualKeyboardMode` is never written. The value is plasma-keyboard's desktop file, looked up once
  at start in the system data directories (`XDG_DATA_DIRS`; `/usr/share/applications` on Fedora, the
  system profile on NixOS; 2026-10-02), with the Fedora path when none has it.
  The on-screen keyboard's state comes from KWin over D-Bus; Plasma's D-Bus module calls a reply
  handler whenever the reply comes (plasma-workspace 6.7.5 `DBusConnection::asyncCall`), also after
  the widget is gone, so the handlers return when its ids are null (2026-10-17: an import that
  changed the keyboard policy and then removed the bars logged two `TypeError: Value is null and
  could not be converted to an object`, one per screen's quick settings).
- **Rotation lock** (F14, T19): lock = one `kscreen-doctor output.<o>.rotation.<current>
  output.<o>.autoRotatePolicy.never`; unlock = `autoRotatePolicy.inTabletMode rotation.normal`; leaving
  tablet mode while locked turns the screen back to normal and keeps the lock (plasmafusionrc
  `[Tablet] RotationLocked`); the lock is read back from `kscreen-doctor -j` when the sheet opens in
  tablet posture (outputs with the auto-rotation capability report it).
- **Do Not Disturb for a while** (G18): the tile's chevron offers the stock applet's choices (see
  "Notification parity (0.5.0)" below; `contents/code/dnd.js`, `tests/dnd.test.js`); the time is
  kept in the notification settings, a timer releases it.
- **Built on demand** (S2): the sheet's content is a `Loader` built 4 s after start, or at once when the
  pointer reaches the bar or anything opens it; the Bluetooth device model exists only while the
  Bluetooth page is shown (the tile keeps using BluezQt's manager).
- **Entry points**: `openRequest` = `MODE:NONCE[:OUTPUT]` (the tablet script's right edge writes
  `sheet:`, Meta+N now writes `notifications:`; fusion-config.sh changed); without an output only the
  widget on KWin's active screen (`activeOutputName`) opens. Meta+A stays the widget's own shortcut.
- **Motion and accessibility**: every animation takes a `Motion` token (the palette carries one; the
  motion lint has no quick-settings findings left); accessible names for the battery chip, album art,
  the Wi-Fi list, notification cards; the settings page's combo boxes take their index from the model.
- **KWin exit crash** (found here, in the KWIN-1 tablet script): the script's destruction handler ran its
  leave step while KWin was quitting, after the workspace was gone (SIGSEGV in
  `WorkspaceWrapper::qt_static_metacall` from `Component.onDestruction`, a private session that ended in
  tablet mode). The script now notes `aboutToQuit` and restores nothing when KWin itself quits; disabling
  the script still restores the windows. Probe `q1p` ended in tablet mode without a core dump.

### Verification

- `qmllint` (Qt 6.11) on the changed files: only the unqualified `i18n*` notes; `a11y-lint` and
  `motion-lint`: no quick-settings findings (five a11y and eleven motion findings fixed).
- Private session `q1a` (1920 x 1200 at 4/3, `build/q1/scen-q1a.sh`), all PASS:
  - T11, three rounds: plasma-keyboard starts 198-206 ms after tablet mode turns on and is gone 41-57 ms
    after it turns off (limits 1 s and 2.5 s); with the default policy the laptop posture empties
    `InputMethod` at start.
  - T6: no target of the bar or the sheet under 44 x 44 in tablet posture (dump of every visible button,
    slider and mouse area).
  - T10: a 16 px pull-down on the status pill does not open the sheet, a 30 px one does.
  - Full-screen apps writes `WindowMode=windowed` and back; Do Not Disturb for 1 hour shows "Until
    <time>" and `plasmanotifyrc [DoNotDisturb] Until`; no Bluetooth device model while its page is hidden,
    one while it is shown, none after closing.
  - T12: portrait sheet 561 px wide (min(W − 32, 560) on the 4/3 pixel grid), centred.
  - T19 (virtual output): the lock runs `rotation.left` + `autoRotatePolicy.never` (exit 0) and the
    rotation stays left; leaving tablet mode turns it normal; unlocking runs `inTabletMode` +
    `rotation.normal`. A virtual output stores neither the rotation nor `autoRotation` in
    `kwinoutputconfig.json` (probe `q1p`), so the stored policy is part of hand check H3.
  - Tablet mode tile: On -> Off -> Automatic -> On with the matching kwinrc values.
- `q1c2` (960 x 600 logical, 12.75 pt, M12): the sheet stays inside the screen (436 px, its maximum) and a
  swipe scrolls page and list together to the end.
- First frame of the sheet (A/B `q1b`, the same timing log in HEAD's package, click on the pill): first
  open 96, 111, 103 ms with QS-1 against 85, 94 ms with HEAD (the pop-up window is created on its first
  show; the settings re-read was moved after the first frame); later opens 5-6 ms in both. The first open
  is about 12 ms slower in these few runs. Since survey 4 (2026-10-12) each open also logs `sheet
  settled, N frames in 500 ms`: the frames swapped in the half second after the first frame (the open
  animation runs 200-250 ms), for smoothness checks the frame count alone cannot show. The ThinkPad
  measures 8-35 ms to the first frame warm; the clipboard sheet's first open was 160-216 ms until its
  page was kept instantiated between opens (survey 4; it was the page construction, and the kept page
  also lets the sheet size itself before its window maps).
- No plasmashell crash; no QML warnings from the widget; the one KWin core dump of a run before the exit
  fix was removed.
- Not in QS-1: a swipe up on the sheet to close it (Esc, a tap outside and the pill close it), the icon
  inside the slider bars (the icons stay beside them), the stretch QS-2.

## Power button in tablet posture (TABLET2 P0, 2026-09-30)

In tablet posture there is no lid, and the X13 Yoga's power button opened Plasma's logout prompt.
Phones and tablets turn the screen off and lock it (research B, item 14: convention, no complaint
data); PowerDevil 6.7.5 ships the same pair as its defaults for touch devices, but picks them only
from the posture at its start (`ProfileDefaults::defaultPowerButtonAction(isMobile)`).
`TabletPolicy.applyPostureSettings()` follows the posture instead:

- Tablet posture: for each PowerDevil profile (AC, Battery, LowBattery) where the user has no value,
  `powerdevilrc [<profile>][SuspendAndShutdown] PowerButtonAction=128` (toggle the screen on and off)
  and `[<profile>][Display] LockBeforeTurnOffDisplay=true`; what was written is recorded in
  `plasmafusionrc [Tablet] PostureWritten`.
- Laptop posture: the recorded keys are removed where they still hold those values (Plasma's
  logout prompt is back); a value the user set meanwhile stays.
- One `bash -c` run per posture change under a `flock`, then PowerDevil's `refreshStatus`.
  fusion-config backs up `powerdevilrc` (rollback).
- The same run sets the bottom touch zone (TABLET2 N1): `kwinrc [ScreenEdges] TouchTarget=20` in
  tablet posture (KWin's 8 px is 1.6 mm on the ThinkPad; iOS about 19, GNOME 20, Android 26 px),
  removed in laptop posture. KWin keeps every touch that starts in a touch edge, and in laptop
  posture an auto-hidden dock reserves the bottom edge too, so laptop taps keep KWin's 8 px.
  KWin applies the value live (`KConfigWatcher`, `recreateEdges()`); only the navigation effect's
  bottom edge takes touch in tablet posture (all `[TouchEdges]` actions are None). Private sessions
  `e8`/`e20` (navigation effect, Konsole, tablet): a swipe up starting 15 px above the bottom does
  nothing with 8 px and goes home with 20 px; `pb3`: the key follows the posture with the power
  button keys. Evidence: the tablet2 N1 touch-zone run of 2026-10-01 (the maintainer's records).

Private session `pb1` (PowerDevil not running there; keys only): tablet writes 5 keys and keeps the
user's `Battery` value 1 (sleep); laptop removes them; fold, unfold, fold 1 s apart ends in the
tablet state; a user's `AC` 8 set in tablet posture survives the return to laptop. The press itself
(screen off and locked, a second press wakes to the lock screen) is a hand check on the ThinkPad.
Evidence: the tablet2 P0 power-button run of 2026-10-01 (the maintainer's records).

## Gesture lock and Overview in tablet posture (TABLET2 G1, 2026-10-01)

- **Gesture lock** tile in the tablet row (`tabletRow-gestures`, swipe-up icon with the lock badge while
  on): `TabletPolicy.setGestureLocked()` writes `plasmafusionrc [Tablet] GestureLock` with `--notify`;
  the navigation effect follows it live and holds back a swipe from the bottom edge unless it follows a
  held-back one within 1.5 s, with Plasma's OSD "Gestures are locked: swipe again to go on". The research
  asked for it (8+ iPad threads: the dock swipe cannot be turned off for games and drawing); the second
  swipe keeps a way out without opening quick settings.
- **Overview**: KWin's Overview has a built-in three-finger touchscreen swipe, a second app switcher next
  to the navigation effect's. `applyOverview()` unloads it in tablet posture when the navigation effect is
  loaded and loads it again on the laptop unless `kwinrc [Plugins] overviewEnabled=false`. The dock's
  Overview button opens the tablet app switcher in tablet posture (the effect's "Plasma Fusion App
  Switcher" action), KWin's Overview otherwise.
- Private session g1b: Overview unloaded in tablet posture and back on the laptop; lock on: first swipe
  held back (app stays, OSD), second swipe within 1.5 s goes home, a lone swipe 2 s later is held back;
  lock off: home; the dock button activates `plasmafusion_navigation`.

## TABLET2 S1 (2026-10-01): Notification Centre in tablet posture

Research round 2 (E-phone 4.2/4.3, A-ipad section 5) and the owner's iPad-style decision: in tablet
posture the notifications get their own sheet, apart from the controls, with a setting to keep them
together (the forced split is itself a known complaint).

- **Routing** (tablet posture, `tabletNotifications` = `apart`, the default): the bell (tap or pull-down),
  a pull-down on the clock pill (the clock pill calls `openNotificationCentre()` on the quick settings
  widget in the same bar; a tap still opens the calendar) and `openRequest notifications:` (Meta+N) open
  the **Notification Centre**; the status pill opens the controls sheet without the notification list
  (`Backend.notificationsApart`). `together`: everything as on the laptop. Setting page: "Notifications
  in tablet mode: Own sheet / With the quick settings". The laptop is unchanged.
- **Window** (`NotificationCentre.qml`): full screen, frameless, normal layer, no style background (the
  launcher sheet's pattern), so the top bar stays above it and works; built on first use, then kept.
  It closes itself when another window becomes active, but not while its own card menu is open (it
  takes the activation back when the menu closes).
- **Content** (`NotificationCentreContent.qml`): the Tinted backdrop; landscape = the clock (64 px
  light), the date (the region's long date without the year, `notifications.js centreDateFormat`:
  "Sunday, October 11" in en_US, "Sunday 11 October" in en_GB; until 0.5.0 always in the British
  order) and a Do Not Disturb chip (tap: off) in a column on the left (28 %, at most 400 px),
  the list on the right (at most 760 px) — never a narrow centred column (A-ipad, MacRumors 2023);
  portrait = one column with the clock above. A **Notifications | Controls** segment (44 px) at the top.
  Cards are the quick settings' `NotificationCard` on a **solid** surface (#1b2031 / #ffffff; E-phone
  4.2 MUST), newest first, with their actions. **Clear all** (44 px pill in the list's corner) hides
  the list for 5 s with **Notifications cleared · Undo**; the clear happens then or when the sheet
  closes. Notifications are grouped by app as in the laptop sheet (0.5.0, "Grouped by app" below;
  until then an app with 4 or more showed as one stack with "N more from App"): a group lists two
  cards with the stack's two edges under them and **Show N More**, which opens it until the sheet
  closes. **Long press** on a card:
  "No Pop-ups from App" (writes Plasma's own `plasmanotifyrc [Applications][<desktop entry>]
  ShowPopups=false --notify`, the key the notification settings page writes) and "Notification
  Settings…". A sideways swipe on a card dismisses it (the card's own handler). On the zones outside
  the list (clock column, the strip above the list, the right margin) a swipe up (96 px or 800 px/s)
  closes and a sideways swipe (96 px, 2:1) switches to the controls; a tap on empty space or Escape
  closes; invoking a notification closes. Buttons are `AbstractButton`s, which take the press, so the
  backdrop's tap-to-close never fires with them (stacked TapHandlers all fire in Qt).
- **Switching to the controls** waits until the centre's window is gone and 200 ms more: opened at
  once, the controls sheet lost its activation as KWin activated the next window and closed, or drew
  its first frame about 5 s late (sessions s1d-s1h).
- **Top bar**: no tooltips in tablet posture (touch synthesises hover; the bell's tooltip covered the
  sheet).
- **NotificationCard**: `surface`/`edge` colours (translucent in the frosted sheet, solid in the
  centre); every model read goes through `entry?.` — a removed row's card read a null model while it
  was torn down (10 TypeErrors per dismissed notification, also in the laptop sheet's hidden list).

Tests (private sessions, 1920x1200 at 4/3, `build/s1/scen-s1b.sh`, `scen-s1h.sh`; the tablet2 S1
run of 2026-10-01, the maintainer's records): bell opens the centre (first frame 68 ms; later
16-50 ms); the Konsole stack of 4 opens on "3 more"; long press shows the menu and the centre stays
when it closes; a sideways swipe dismisses the Dolphin card; Clear all → undo bar → Undo brings the
list back; Clear all → after 5 s "No notifications"; swipe up on the clock column closes; the clock
pill's pull-down opens the centre; the Controls segment, the status pill while the centre is open and a
sideways swipe on the clock column each open the controls (first frame 84 ms, then 5-11 ms); the
status pill's sheet has no notification list; portrait one column; laptop posture: the bell opens the
combined sheet as before; no QML errors.

Not done (queued): pull zones of 56 px at the top corners (the 44 px bar is the pull zone; the bar's
empty spacers have no pull), burst cooldown for repeated pop-ups (Plasma's notification server),
the clipboard tile, the position of Plasma's own notification pop-ups in tablet posture (one appeared
beside the dock in s1j).

## Charge limit tile (2026-10-01)

See `docs/parts/charge-limit.md`: a "Charge limit" tile (limit on/off; chevron: 80 %, 90 %, charge to
100 % once, no limit, Battery settings), `services/ChargeLimit.qml`, set through `pkexec` and the
`org.plasmafusion.charge-limit` polkit action; hidden without the system helper or a battery stop
threshold.

## Notification control and the sheet switch (2026-10-01)

Research E-phone 4.2/4.3. A long press on a card in the Notification Centre reads the app's own
settings (plasmanotifyrc [Applications][<desktop entry>] ShowPopups and ShowInHistory, the keys of
System Settings > Notifications) and offers "No Pop-ups from X" / "Show Pop-ups from X" and "Don't
Keep Notifications from X" / "Keep Notifications from X" (turning one back on removes the key:
Plasma's default), plus "Notification Settings…". `components/SheetSwitch.qml` is the
"Notifications | Controls" switch: on top of the Notification Centre (as before) and now also on top
of the controls sheet in tablet posture while notifications have their own sheet (main page only),
so either sheet reaches the other without closing (backend signal notificationCentreRequested).
Tested in the 6.7.5 container (nc1-nc3): menu read and toggle (key false, label flips), switch both
ways.

## The bell as a corner target (2026-10-01)

Research E-phone 4.2 (edge accuracy 11-12 mm: targets at screen edges at least 56 px). In tablet
posture the bell button also covers the row spacing and the board's end padding after it
(`bellButton.corner`, drawn part `bellButton.core`, `rightPadding: corner`), so its tap and pull-down
target is 60 px wide and runs on to the screen's top right corner (the panel containment keeps its own
last 4 px). Nothing moves on screen. A containmentMask cannot do this: since Qt 6.8, delivery skips an
item whose children stay inside its bounds before asking its mask (`effectivelyClipsEventHandlingChildren`),
so a mask can only shrink a target. Tested in the 6.7.5 and 6.7.91 containers (cor3, cor68): taps at
x 1397/1430/1435 and y 2/22/40 and a pull from the corner open the Notification Centre; the bar is
pixel-identical in both postures. "Clear all" (about 90 x 44) and the home screen's "Done" (96 x 56)
already met the target; a card's close button (44 x 44) is not at a screen edge.

## One quick settings per top bar (owner decision 2026-10-09)

Every screen's top bar has the status icons, the bell and quick settings (the owner chose this over
decision 8's main-screen-only status area: macOS shows its menu bar, with its icons and Control
Center, on every display). Each bar's widget is a separate applet; they know each other through
`ui/global/Instances.qml`, a QML singleton that plasmashell shares between them (it loads all
applets into one QML engine, which the stock notifications applet's Globals relies on too).
- **Leader:** the widget on the lowest screen number (the primary screen is 0), else the first. It
  runs the session-wide jobs: the tablet posture's settings and keyboard (`TabletPolicy.leader`;
  the posture script was already locked and idempotent, so a takeover rewrites the same values) and
  the new-device sheet. When tablet mode ends it reads the rotation lock from KWin's auto-rotate
  policy (another screen's widget may have set it) to turn the built-in display back to normal.
- **The screen in use:** Meta+A belongs to one widget (the main bar's); it asks KWin for its active
  output (`activeOutputName`) and opens the widget on that screen. fusion-config.sh gives the key to the
  main bar's widget only (lowest screen), and the settings module's removal of the other bars moves a
  key held there to it. A widget names its screen from its bar's screen geometry (the window's Screen
  named the first screen for a while in a new bar on another screen). A new device's sheet opens there
  the same way. `openRequest` already acted only on the active screen's widget.
- **One set of settings:** the user settings (`sharedKeys` in main.qml: what the pill shows, the
  pop-up gap, the new-device pop-up, the keyboard policy, the tablet notifications, the light and
  dark themes, the tiles' order and hidden tiles) are copied from a widget whose settings change to
  the others (a list by its entries: each read gives a new array, which `!==` always takes for a
  change). Each widget keeps when they last changed (`sharedRevision`, ms, set on every change and
  copied with them; the settings page stamps it on Apply, as the dialog writes it after the
  settings). A new stamp is the clock's time but always above the revision the widgets hold
  (`nextRevision()`): with the clock set back (a wrong time corrected) while a bar was away, a
  change got a smaller revision than that bar's older settings, which won when it came back. A new widget takes the newest set among the widgets there before it, or gives its own
  on when they are newer (`contents/code/shared.js` `adoptFrom()`, test `tests/shared.test.js`);
  with equal revisions (widgets from before 0.5.0) it takes the leader's, as before (also when it
  leads at once, as the primary screen's bar made again does). Before, the first widget to load
  after a restart won: a bar whose screen was away while the user changed the tiles kept the old
  ones in its config, and loaded first it gave them back to the main bar. A new widget pushes
  nothing before it has joined (while it loads its settings change too, and pushing those defaults
  reset the others: found by the two-screen test). A value equal to the default is not stored, so
  a script reads it as empty.
- Disks & Devices reads the engine's devices once when it is created (`Devices.qml`): a widget made
  after the engine knew its devices (the second bar's) listed none before.
- Notifications pop up once: the stock Notifications applet in every tray shares its Globals (one
  pop-up manager).
- Test (Fedora 44 parity VM with a second virtio GPU, two outputs; `two_screens_test.py`,
  `devices_route.sh`): 20 checks and 4 routing checks: a bar per screen with tray and quick settings, the
  pen only in the main bar, the tray's item lists copied, the shared singleton and the primary
  screen's leader, idempotent re-runs, a removed tray stays removed, a new screen's bar complete,
  the settings page's removal keeps the main bar, `EveryScreen=false` adds nothing, settings synced
  both ways and adopted by a new widget, posture settings written once per change, Meta+A and a USB
  stick open the sheet on the screen with the pointer only (both screens), bars made before the
  change completed at login (two reboots), no QML warnings, no crashes.

## Editable tiles (0.5.0)

The tiles' order and set are the user's (survey 3 F3: macOS Tahoe's Control Center, Windows 11's
quick settings edit, GNOME's Quick Settings Tweaks). Two StringList keys of the widget hold them,
`tileOrder` and `hiddenTiles` (table above), shared by every quick settings widget on every screen
(`sharedKeys`, section "One quick settings per top bar"); the settings page declares them and reads
them again before Apply, so the dialog never writes back an older order.

- **The grid** shows the tiles of `tileOrder` that are not in `hiddenTiles` and whose condition
  holds, two to a row, on one page (no paging: multi-page controls are "Not planned"; a long sheet
  scrolls as before). The conditions are the ones the tiles had: Disks & Devices while a removable
  device is connected, Wi‑Fi hotspot with a Wi‑Fi radio, Charge limit where the battery has a stop
  threshold and the helper is installed, Tablet mode where the posture can change by itself or is
  not automatic (`tileConditions` in QuickSettingsMain.qml). A hidden tile never shows; a shown
  conditional one only while its condition holds, at its place in the order.
- **Edit mode:** the pencil (`Edit the tiles`) opens it: in the header, left of the screenshot
  button (the existing buttons keep their places; on open the focus starts on it), and in tablet
  posture at the end of the tablet row, as the header's 44 px buttons leave no room for a sixth.
  The pencil is drawn on while editing. Every tile shown is then one control with a 1 px edge, a
  remove badge (−, 22 px, 24 in tablet posture, over the top edge and flush with the right side,
  as the sheet clips what passes its side; its target is 28 px, 44 in touch mode) and a drag
  handle where the chevron was; the tiles' own click and chevron rest, and an unavailable tile is
  drawn in full, so it can be moved too. There is no wiggle. Below the grid: a
  hint, the **Hidden tiles** tray (a `+` button per hidden tile that can show now; "Removed tiles
  wait here to be added back." while it is empty), **Reset to defaults** (clears both keys; off while
  nothing differs from the defaults) and **Done**. Every change is written at once, so the other
  screens' widgets follow and closing the sheet keeps it; the mode ends with Done, the pencil,
  Escape, the sheet closing or another page opening. The Do Not Disturb and charge limit choices
  close while editing. The sliders and the header buttons stay as they are.
- **Moving:** a tile is dragged by any part of it (pointer or touch, `DragHandler`, which the sheet's
  scrolling cannot take over once it moves the tile): it follows the finger 4 % larger, the others
  glide to their new cells (`Motion.toggle`; instant with reduced motion) and it lands in the cell
  under its centre (`tiles.js` `slotAt`: below the grid is the last cell) when let go; the order is
  written then, once. From the keyboard, Tab and Shift+Tab go through the tiles in the order shown
  (the tiles are re-stacked among their siblings in that order, so Tab, the arrow keys and screen
  readers follow it, in edit mode and after it); Ctrl+Left / Ctrl+Right move the focused tile one
  place (mirrored in a right-to-left layout), Ctrl+Up / Ctrl+Down a row, Ctrl+Home / Ctrl+End to the
  start or the end, and the focus stays on it; the arrow keys and Home / End without Ctrl move the
  focus; Delete or Backspace removes the tile and the focus goes to the tile now in its place. The
  edit control reads "Place N of M. Drag the tile or press Ctrl with an arrow key to move it, Delete
  to remove it." to screen readers; the badge is the button "Remove <tile>", a tray button "Add
  <tile>".
- **Hiding and adding back:** a removed tile goes to `hiddenTiles` and the stored order is left as it
  is (an empty order stays the default one); added back from the tray it returns to its place in the
  order. A hidden tile whose condition does not hold is in neither the grid nor the tray, and shows
  in the tray once it applies (plug in a USB stick to bring Disks & Devices back). Only the shown
  tiles take part in a move: the hidden ones and those that do not apply now keep their places
  (`tiles.js` `arrange`). A tile that comes or goes during a drag (a USB stick plugged in, the
  Wi‑Fi radio gone) joins the dragged order at its place or leaves it (`rebase`), and only the
  tiles shown both at the start and at the drop move, each once; before, the stored order lost one
  tile and held another twice.
- **New tiles in later releases:** `tiles.js` lists every tile in the default order. An empty
  `tileOrder` (a user who never moved a tile) is the default order of the running release. A
  stored order keeps the user's tiles in the user's order; a tile it lacks goes right after the
  tile before it in the default order, wherever the user put that one (a tile first in the default
  order goes first; two new neighbours stay together), and is shown, as it is not in `hiddenTiles`.
  Ids the release does not know and repeats are ignored. So a new Airplane tile after Wi‑Fi lands
  next to Wi‑Fi for everyone, and a user who hid tiles gets it all the same.
- Tests: `tests/tiles.test.js` (run by `tools/build.sh quicksettings`: the merge rule with new tiles
  first, in the middle and as neighbours, hidden and conditional tiles, the tray, rearranging the
  shown tiles with the hidden ones keeping their places, a tile that comes or goes during a drag,
  the slot under a dragged tile, reset) and `tests/tiles_edit_test.py` (in CI), the main page on
  the real Backend offscreen with the two keys as stand-ins (68 checks: the default grid, the
  stored order, a conditional tile only while it applies, the pencil, the badges and the resting
  tile actions, a mouse drag written once on release, a touch drag, a drag let go below the grid,
  Ctrl+arrows, Ctrl+Home / End, the focus keys, Tab and Shift+Tab in the order shown, the badge and
  Delete with the focus kept in the grid, the tray in order, adding back to the old place, a hidden
  conditional tile neither in the grid nor the tray while it does not apply and still hidden when
  it does, Done, Space on the pencil, Escape, closing the sheet, Reset, a drag during which Disks &
  Devices appears, the Do Not Disturb choices (section "Do Not Disturb for a while"), the Power mode
  tile's body after an application held a profile, Keep awake's time left in plural forms, the
  clipboard sheet's tab back to All, and in tablet posture the pencil in the tablet row, 44 px
  targets and a touch drag at the tablet sizes; the touch-target sweeps (laptop-touch asserts
  outside the header's O1 exception, tablet asserts everything, tap-handler owners included) and
  a bare TextButton's touch height):

  ```sh
  STAGE=$PWD/build/stage tools/build.sh quicksettings
  QT_QPA_PLATFORM=offscreen dbus-run-session \
    --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/tiles_edit_test.py build/stage
  ```

## Notification parity (0.5.0)

The notification history in the laptop sheet and the tablet Notification Centre, and Do Not
Disturb, brought up to Plasma 6.7's Notifications applet (plasma-workspace
`applets/notifications`, branch Plasma/6.7; improvement survey 3, P3). The stock applet stays
loaded and hidden: it still owns the pop-ups and the Do Not Disturb bookkeeping.

### Do Not Disturb for a while

The tile's chevron offers the stock applet's choices (`FullRepresentation.qml`), worked out in
`contents/code/dnd.js` `choices()` when the choices open: **For 1 hour**, **For 4 hours** (both
elapsed time in whole minutes, also across a daylight saving change, as keep awake's durations;
the stock applet adds to the hour of the day, so its "For 4 hours" lasts 5 hours in the night the
clocks go back), **Until this evening** (20:00, offered before 20:00), **Until tomorrow morning**
(06:00), **Until Monday** (06:00, offered on Fridays and Saturdays; on Sundays tomorrow morning is
Monday) and **Until turned off** (a year ahead, as the stock applet keeps it), or **Turn off** while
it is on. One deviation: the stock applet hides "tomorrow morning" until 07:00; here it is always
offered and, chosen after midnight, ends at the coming 06:00 (the behaviour of the earlier "Until
tomorrow"). From the keyboard the chevron moves the focus to the first choice, and a choice gives
it back to the chevron. The choices close with the sheet and when another page opens, so every
opening works them out at its own time (they stayed open with the times of the first opening: an
hour later "Until this evening" could still be offered after 20:00, and chosen, it turned Do Not
Disturb on with an end already passed, which nothing ended). While they stay open they follow the
wall clock's minutes (Plasma's `Clock`), so "this evening" goes at 20:00; a choice's end is worked
out at the click ("For 1 hour" is an hour from then), and the service refuses an end that has
passed. Tests: `tests/dnd.test.js` (node; ids and ends at given times, month ends,
Friday/Saturday/Sunday, both daylight saving changes in Europe/Berlin, the change times of the
"Until" text across them and the visible form's switches at those same calendar
boundaries), `tests/tiles_edit_test.py` (the main page on the real backend: the
choices close with the sheet and on another page, follow their clock, and "For 1 hour" counts from
the click) and `tests/notifications_service_test.py` (an end that has passed leaves Do Not Disturb
off).

### The "Until" text

The tile reads `Until 18:00` within the end's last calendar day, `Until Mon 06:00` within its
last calendar week, the date further ahead, and `On` for "until turned off" (more than 100 days
ahead, the stock applet's limit too). The day is the locale's own short day name (`Qt.locale().dayName()`), before or after the
time as the translation of `%1 %2` puts it, and the time and the date are the locale's short
formats (`toLocaleTimeString`, `toLocaleDateString`): a format string's `ddd` gave English day
names in every language ("Mon 06:00" for a German region, where Plasma says "Mo. 06:00"). It was
read once when Do Not Disturb was turned on (`Date.now()` in a binding is not
reactive), so a Do Not Disturb until Monday kept saying `On`. `dnd.js` `untilLabel()` says which
form applies and when it changes next (a day and a week before the end at the end's own clock
time: calendar days, not elapsed hours — a span with a daylight saving change in it is an hour
longer or shorter, so the hours landed the change an hour off; the visible form changes at that
same clock time too, not an hour after it on the long days and weeks nor an hour before it on
the short ones); while a change is ahead, the service
(`services/Notifications.qml`) moves its clock on the wall clock's minutes with Plasma's `Clock`
(`org.kde.plasma.clock`, a `CLOCK_REALTIME` timer that also fires right after a resume or a clock
change, and the one the stock applet's own minute check runs on). Nothing listens for "until
turned off". A `Timer` set to the next change, as before, counts only the time the machine is
awake, so after a suspend the text kept its old form for hours.

**Who ends it.** The stock applet (`global/Globals.qml`, loaded and hidden) owns the end, as for its
own choices: `checkInhibition()` compares the kept end (`plasmanotifyrc [DoNotDisturb] Until`) with
the time on every wall-clock minute and inhibits or releases the server. The tile's choices only
write the end (`dndUntil()`), and the widget never ends a Do Not Disturb itself, so after a resume
it ends on the first minute past its end, by the stock applet, and a Do Not Disturb Plasma holds for
mirrored screens or a focused full-screen window stays on when a timed end passes (the widget's
own timer lifted the server then, and pop-ups showed over a presentation; checked in the test VM
with a full-screen Konsole). Our choices end on whole minutes;
an end between two minutes (another program's) ends on the next one, as in stock Plasma. Tests:
`tests/dnd.test.js` and `tests/notifications_service_test.py` (Plasma's own notification server on
a private bus with the stock applet's `Globals` beside the service, as in the session, in CI, under
a German region: a Do Not Disturb set a day ahead shows its day in German, then the time alone from
that minute, and one ending
between two minutes is ended by the stock applet on the next minute while the service leaves the
kept end alone; the run waits for two minutes of the clock).

### Who holds Do Not Disturb

**Quiet Sessions.** The Do Not Disturb chevron offers **Start Quiet Session…** below
the existing choices. `QuietSessionPage.qml` offers 30 minutes, 1 hour, 4 hours or
**Until I end it**. A running or paused session stays accessible below the tiles,
including when the Do Not Disturb tile is hidden. `openRequest` mode `quiet-session`
opens the same controls directly. Opening the page never changes notifications.
After Pause or End, the page shows why Do Not Disturb is still on if another rule applies.
After a keyboard Start, Pause, Resume or End, focus returns with its ring to Pause, Resume
or the first duration. A refused request keeps it on the control that was used. Focus stays
where the user moved it while notifications were updating, such as on Back or the page Back
opened. A pointer press, a hidden page or a hidden popup gets no restored ring
(`tests/pages_test.py`, with immediate, delayed and refused replies).

All the top bars share `global/QuietSession.qml` in the shell's QML
engine. It asks Plasma for its own `org.freedesktop.Notifications.Inhibit` request and
keeps the issuing server's unique D-Bus name with the returned cookie. Pause, End and
expiry use `UnInhibit` on that server. They leave the scheduled end, other applications,
display rules, urgent exceptions and screen locking alone.

Pause saves the exact time left. Resume requests that duration again, and the session stays
paused until Plasma confirms the request. A running session checks its deadline on wake and
adjusts it if the clock moves back. Untimed sessions have no deadline. Neither
kind is restored across shell restarts. Plasma's global Off revokes applications' requests
and cancels a running session. A paused session holds no request, so Off keeps
its exact remaining time and never resumes it, also when Off arrives before the reply to Pause
is handled. Only Resume asks again. A failed release of a running session keeps the controls
available for another attempt.

Start and Resume ask for one request at a time. The controls wait until every reply of the
attempt is handled, and D-Bus answers every call, at the latest with a timeout error. While Start
or Resume waits for Plasma, the session cannot tell global Off from a schedule that ends, another
application that releases its request or its own earlier request being returned: each lowers the
same flags. So any of them stops the attempt. The page explains it, a Resume keeps its exact time
and untimed state, and a request granted afterwards goes back to the server that issued it.
Nothing is requested again automatically; Resume or Start can be pressed again. A request that
Plasma lists without applying is returned at once.

A request that cannot be returned is kept with its server and cookie, without a countdown. Start,
Resume, Pause and End return it with the session's own request, and an action stops there if
that fails, so a paused session keeps its exact time. With no session left, **Release Earlier
Request** on the page returns it, and the Quick Settings row shows **Release needed** until then.
End discards a paused break. Off revoking the request, or its server stopping, drops it.
`tests/notifications_service_test.py` uses a private bus and Plasma's own server. It lowers
Plasma's flag as soon as a request is listed, presses every control while a request is pending,
and makes `UnInhibit` fail in a staged copy of the package.

When an application holds Do Not Disturb (`org.freedesktop.Notifications.Inhibit`, for example a
presentation or a video call), or the notification settings keep it on while screens are mirrored
or a full-screen window has the focus, the tile's subtitle says so in the stock applet's words
("While Kdenlive is active (Rendering)", "Screens are mirrored", "Fullscreen app is focused"), the
tile's tooltip and the open choices show the whole state in one line ("Until 18:00 · While …"),
and the Notification Centre shows the reasons under its Do Not Disturb chip. `dnd.js` `reasons()`
pairs the applications with their reasons (`notificationInhibitionApplications` /
`…Reasons`); `services/Notifications.qml` `dndReasons` words them. Tests: `tests/dnd.test.js` and
`tests/notifications_service_test.py` (an inhibition held by `tests/notify_client.py inhibit` is
named with its reason, and gone when released).

### Images in the history

The cards stripped every image (`cleanBody()` removed `<img>`; the image role and linked files were
not used). They now follow the stock applet's sizes: the notification's own image (`image-data`,
`image-path`), or its icon when that is not the app's, beside the text at Plasma's large icon size
(48 px, its aspect kept, as `Icon.qml`); images in the body (`<img src>`, which the server keeps for
local files only) below the text, fitted to the card and no taller than the preview strip (the stock
applet draws them inline at their own size, which can overflow), and decoded at that size in device
pixels (`sourceSize`: the history's cards live while the sheet is closed, so a 4000 × 3000 photo
was held at full size in every screen's widget); and the first linked file
(`x-kde-urls`: Spectacle's screenshot, a received file) as a preview strip of Plasma's "enormous"
icon height (128 px), as `ThumbnailStrip.qml`. The preview is KIO's, made by the stock applet's own
`Thumbnailer` type (`NotificationPreview.qml`, loaded in the same shell, so videos and documents
get theirs too; a file without one shows its type's icon); where that type cannot load, an image is
drawn by itself and any other file shows a generic icon. A click, Return or Space on the preview
opens the file, lets the notification expire (as the stock applet) and closes the sheet; the
preview has an accessible name ("Open screenshot.png"). `contents/code/notifications.js`
`splitBody()` and `sideImage()`, tests `tests/notifications.test.js`; the cards themselves:
`tests/notifications_card_test.py` (the staged package on Plasma's notification server on a private
bus, in CI; applications without a desktop file stay out of the history by Plasma's default, so the
test gives its own one): the image is drawn at 48 px on the right, a 1200 × 300 body image is fitted
to the card at 4:1 and decoded at that size, a 300 × 1200 one at the preview strip's height and a
60 × 40 one at its own, a screenshot is previewed 128 px tall and opens from a click and from
Return.

### Inline reply

A notification that offers an inline reply (`inline-reply` action, `x-kde-reply-*` hints: chat
apps, KDE Connect's SMS) can be answered from the history, as from the stock applet
(`ActionContainer.qml`, `NotificationReplyField.qml`): when replying is all it offers, the field is
shown at once without an action row. Otherwise **Reply** (the app's label) comes first and
opens the field with the focus. The field uses the app's placeholder and button text ("Type a
reply…", **Send**), Send waits for text, Return sends and Escape goes back to the actions. The reply
goes through `Notifications.reply()`; a notification that is not resident closes then.
`notifications.js` `replyMode()`; `tests/notifications_card_test.py` sends both kinds through
`tests/notify_client.py`, which reports the reply the app receives (from Return and from Send).

### File jobs

A job card (a copy, a download) hid its text and offered only a progress bar and Cancel, so a
failed copy did not say why and a finished one had nothing to open. As in the stock applet
(`JobItem.qml`, `Summary.qml`): the summary says "Copying (Finished)", "(Failed)" or "(Paused)";
the job's text is shown (the file and a link to the destination, or the error text); the
progress bar shows while it runs or is paused, with **Pause**/**Resume** when the job can be
suspended and **Cancel** when it can be killed; a finished copy of one file offers **Open** (accent,
as on the Popups board) and **Open Containing Folder**, which shows the file selected in the file
manager (`org.freedesktop.FileManager1.ShowItems`, KIO's highlightInFileManager), and a copy of
several files offers **Open Containing Folder** for the destination folder (the job's
`effectiveDestUrl`, empty after an error or in the trash). Neither is offered when that file or
folder no longer exists (the stock JobItem's FileInfo rule): Dolphin reports a cancelled copy as
finished without an error, so the card said "Copying (Finished)" with Open for a file KIO had
removed (ThinkPad, 0.5.0 round); a finished local job's parent folder is listed with a filter on the
name (`notifications.js existenceProbe()`, a FolderListModel while the card shows), remote URLs are
not checked. Opening lets the notification expire and closes the sheet. A summary that only repeats
the app's name is left out (the stock rule).
`notifications.js` `jobState()`, `fileActions()`, `existenceProbe()`, `summaryShown()`;
`tests/notify_client.py job` reports a copy as KIO does (`org.kde.JobViewServerV2`) and
`tests/notifications_card_test.py` checks the one-file, several-file, gone-file, failed and running
cases (Open, the folder through a stand-in file manager, nothing for a file that is gone, the error
text, Pause/Resume/Cancel reaching the job).

### Grouped by app

The sheet's history was flat (`groupMode: GroupDisabled`) and the tablet Notification Centre
stacked an app's notifications only from 4 on, with its own counting. Both now use the stock
applet's grouping (`services/Notifications.qml`: `GroupApplicationsFlat`, `groupLimit: 2`,
`expandUnread`), drawn by one row component, `NotificationEntry.qml`: an app with two or more
notifications gets a group header (its icon and name, **Close Group**, which closes all of them,
hidden ones too), its cards then carry the summary on their first line (the header names the app),
and under the last listed card **Show N More** opens the group and **Show Fewer** closes it again
(the stock strings). Unread notifications are always listed, so a group collapses to its two newest
once the sheet has been seen (`markRead`). The Centre draws a collapsed group's hidden notifications
as the two card edges of its stack, and closes the groups opened while it is shown when it closes.
Clear all opens every group first, so the notifications a collapsed group hides are cleared too
(they are not rows until then). `notifications.js` `groupFooter()`;
`tests/notifications_card_test.py`: four notifications of one app give one header with all four
while unread, two and **Show 2 More** once read, all four and **Show Fewer** after a click, two
again after another, none after Close Group, and Clear all removes a collapsed group's hidden ones.
Live (VM 2, tablet posture forced with kwinrc `[Input] TabletMode=on`): the Centre's Konsole group
with three new cards, the stack edges and **Show 4 More**, expanded by a tap.

### Rows that never draw over each other (2026-10-15)

Owner report (0.5.0, laptop at 150 %): in the sheet, a group's header was drawn over the bottom of
the card above it, and two cards of one group overlapped. The sheet's list was a ListView with add
and displaced transitions, and ListView ignores a size change of its first row while that row's
transition is scheduled or running: `QQuickListViewPrivate::itemGeometryChanged` returns early
(`transitionScheduledOrRunning()`, qquicklistview.cpp in Qt 6.11.2 and 6.12.0) and lays the rows out
again only at the next change of the model. The newest notification is the first row, and its
height settles just after it is placed (its text wraps at the row's width), so the rows under it
stayed where its first height put them - also after the sheet was closed and opened again. It shows
when notifications arrive while the sheet is open; without the transitions the rows were right.

The sheet's rows are now `NotificationList.qml`: a Column with a Repeater of `NotificationEntry`
rows. A positioner places its rows again after every size change of a child, and its `add` (the
fade-in) and `move` (the slide, also when a row above changes its height) transitions animate as
before; the rows there when the list is made appear without a transition (`populate`). Every row
existed before as well: the sheet's list was as tall as its content, and the sheet's Flickable
scrolls it.

The tablet Notification Centre scrolls a long history itself, so it keeps its ListView, which makes
only the rows it shows, keeps a reader's place as notifications arrive above the view and stays in
its bounds as rows go. It drops its displaced transition instead: with it, the same overlap showed
there when a new card arrived as the first row. Its rows now move without the slide.

`tests/notifications_card_test.py` loads the real component and the Centre's content and sends
notifications in the reported order - a one-line card, two cards of one app with a wrapped body and
an action (the group forms while the list shows), then a card whose summary and body wrap, with an
image, which arrives on top - and checks that no row starts inside the one above it, no card runs
into the next row and no summary or body has more text than its box, in the sheet, in the Centre
(which must list the rows) and after the sheet narrows; the wrapping card comes from an app with no
notification yet, so it is the first row. Red runs: with the old ListView staged in the component
the sheet's check fails (the group header starts 14 px inside the new card); with the Centre as it
was (its displaced transition) the Centre's check fails by 12 px. The Centre's checks also guard its
ListView: with a long history it makes fewer rows than the sheet lists (a Flickable around a Column,
this change's first version, made all 22 of 22), and a notification arriving above the view leaves
the row at the top of the view in place. A private
session (KWin 6.7.5, 2880x1800 at 150 %, the notifications sent while the sheet is open) showed the
overlap with the old list and clean rows with this one, also after closing and opening the sheet
again.

### A long history (2026-12-09)

Field report (Arch Linux, Plasma 6.8.4): with 100+ notifications in the history (Konsole's, from long
builds) the sheet's quick settings answered late or froze. The Column above made a row for every
notification, and every row follows the palette: in an offscreen measurement (Qt 6.12.1) a list of
150 notifications took 1.2 s to make and each palette change (the Dark style tile) 108-134 ms, 300
took 2.9 s and 227-257 ms.

The list now makes the history's first 25 rows (`NotificationList.qml` `rowLimit`). Under them
**Show N More Notifications** makes the rows of up to 25 more notifications at a time (N is what the
click lists; the group headers on the way come with them, uncounted), so a click never makes the
whole history at once; the page reset after the sheet closes limits it again (`main.qml` sets
`notif.moreRows` to 0). The rows made are a DelegateModel group kept as the history's first rows; a
row's index is still its row in the history (the DelegateModel's), which the rows' Close, actions
and group calls use. The rows already made stay when a notification arrives or goes, and a row in
use stays when rows arriving above it push it past the limit: keyboard focus in it, or a nonempty
reply draft, even if the app withdraws Reply. A kept group header comes with its first notification.
When a new notification moves an app's group to the top, the history model remakes every row,
as it did before paging. The list does not end on an app's group header: its notifications
would be after the limit, so it waits with them. With keyboard focus the button asks the sheet to
scroll it into view, as a row does, and after a click from the keyboard focus goes to the first new
row (the button may go). After the change, the same measurement: 215 ms and 22-27 ms with 150
notifications, 251 ms and 23-27 ms with 300. The tablet Notification Centre is unchanged (its
ListView makes only the rows it shows).

When the tablet Centre is created already open, it starts its reveal once the motion settings
are available. The sheet keeps its first page ready while closed. Only group headers create the app heading,
Configure and Close Group controls. The expand or collapse button is built only on a row
that shows it, and only the tablet Centre creates stack edges. Plain messages create no preview strip,
transfer controls, action row or reply editor. If an update withdraws Reply, the card closes
the editor and keeps the draft in case the action returns. On each arrival, the **Show N More
Notifications** count stops at 25 notifications, skipping group headers. Only the last card
of a group tracks the counts for **Show N More** and **Show Fewer**. The long-history test
hides the window for the 61st arrival, checks that a middle card's footer stays unchanged
and the next page counts 25 of the 37 remaining notifications, then reopens the window and
checks the order and card identity. Another test pushes three drafts past the first page, restores
the withdrawn Reply action and reopens the editor with its text intact. Once focus leaves, Escape,
clearing a reply-only field and sending a resident reply each release one row, back to 25.

In a Plasma session (container, Fedora 44, Plasma 6.8.4, 1920x1200), 150 Konsole notifications sent
under Do Not Disturb so that they go to the history without popups, a probe read a property of
plasmashell's `/PlasmaShell` every 50 ms (Qt D-Bus answers that on the main thread). Toggling Dark
style twice with the sheet open held the main thread 468 and 743 ms with the list as it was, 368
and 353 ms with the 25-row limit, about what it takes with 5 notifications (320-420 ms: the
look-and-feel switch itself); opening the sheet 169 ms, then 68 ms. The sheet listed the header and
24 cards and the button under them. (Sent without Do Not Disturb, the notifications wait in the
popups' queue and the history lists none of them for minutes: that measures the popups, not this
list.)

`tests/notifications_card_test.py` (A long history): 60 notifications of one app make 25 rows (the
header and the 24 newest) and **Show 25 More Notifications**; one arriving takes the first row under
the app's header, the 25th goes and a row already made is the same item; Close on the new row closes
that notification, the next one moves up and the rows made stay; with keyboard focus in the 25th
row, a notification arriving above it leaves 26 rows, the focused one still made and focused; the
button with keyboard focus asks the sheet to scroll to it, Return makes 25 more rows and puts focus
on the first of them, then **Show 11 More Notifications** makes the last ones and goes; the limit
comes back with `moreRows` at 0; another app's header on row 24 is not made, and when that app's
group moves to the top with a new notification the first 25 rows are made; a focused group header
pushed to row 24 stays with its first notification (26 rows); with a page that reaches another app's
group, Show More lists 25 notifications and the header between them (51 rows), then **Show 1 More
Notification**. The test counts model lookups for that page: 26 including the header. Reading
the last notification before capping the count would take 27.

Red runs: with the list as it was, 61 of 61 rows are made; without the kept row, the
focused 25th row goes (25 rows); without the scroll request, the sheet is not asked to show the
button; without the focus move, focus stays on the button; without the header's first notification,
the list ends on the header; with Show More counting rows, it makes 50.

### Configure

The app's notification settings were reachable only from the tablet Centre's long-press menu
("Notification Settings…"); `Backend.notif.configure()` was never called from the laptop cards. As
in the stock applet (`HeadingButtons.qml`), a card now has a **Configure** button beside its close
button (the app's own label when it gives one, such as "Notification Settings"), shown with it on
hover, keyboard focus and in touch mode, and an app's group header has one for the group (its cards
do not repeat it). It runs `Notifications.configure()`: the app's own `settings` action when it has
one, else System Settings' Notifications page for that app; the sheet closes. Test:
`tests/notifications_card_test.py` (the label, focus showing the buttons, Return reaching the
app's settings action and closing the sheet, the group header's button).

### Keyboard

The cards' default action was tap-only (a `TapHandler`; the card was not focusable and had no
`Accessible.onPressAction`) and the Centre's card menu needed a long press. A card is now in the
tab chain before its buttons, with the design's focus ring: Return, Enter and Space run its default
action, or open its linked file when it has no default action and one file (the stock applet's
list keys), Delete closes it, and screen readers get the press action. The Centre's card menu also
opens from a right click, the Menu key and Shift+F10. Every new control above (Reply, the reply
field and Send, the preview, Open, Open Containing Folder, Pause/Resume, Configure, Close Group,
Show N More, the Do Not Disturb choices) is a focusable button with an accessible name; the
Do Not Disturb chevron moves the focus to the first choice. Test: `tests/notifications_card_test.py`
(Return reaching the app's default action, Delete, the Menu key, Shift+F10 and a right click asking
for the menu). Not changed: links inside a notification's body are still reached with the pointer
only (`Text.StyledText` has no keyboard navigation for links).

The suite moves the pointer out of its view after each click (issue #280). Left where it clicked,
it hovered the rows that arrived under it later, and an `IconButton` there showed its tooltip: a
window that the offscreen platform makes the focus window (Wayland gives a tooltip no focus) and
keeps as the focus window after it hides, so the keys of the next check reached nothing. Qt 6.12
updates the hover of a still pointer at most every 100 ms (6.11 on every frame that changed items),
and the next group's Close Group, under the pointer that had clicked Close Group, then stayed
hovered for the tooltip's delay in most runs. The suite's `focus()` fails at once when the view is
not the focus window.

## Clipboard sheet (0.5.0)

The clipboard button (and its 52 px row in the sheet when the bar has no room for it, as in tablet
posture) opens the clipboard sheet: a page of the quick-settings pop-up, in its card, sizes and
colours (the Quick Settings and Popups boards' drill-down pages; the Popups board draws the sheet
itself since 2026-10-17). It replaces Klipper's own pop-up,
which the button opened before. Meta+V opens it too, on the screen in use (`openRequest`
`clipboard`; the setup's Windows-style shortcut set takes the key from Klipper's pop-up,
docs/parts/device.md); the button and Meta+V close it again. It shows no notification list, so
closing it leaves the notifications unread (the bell keeps its dot): the sheet marks them read on
closing only once the list was on it (the main page in the laptop layout, with Show notifications
on and notifications to list: `notifications.js` `listOnSheet`, `Backend.notif.listShown`, the one
condition of the list and of the closing), as the stock applet marks them read when its pop-up, the
list, closes. 0.5.0 before this cleared the unread count on every close, and then on every close of
the main page, also with Show notifications off, where the sheet has no list. VM (6.7.5): a Dolphin
notification, the clipboard sheet opened and closed: 1 unread (0 before), then the main sheet opened
and closed: 0. `tests/notifications_card_test.py` checks `listShown` on the real backend (main page,
Show notifications off, the bell's empty list, the clipboard page).

- **Data:** Plasma's clipboard QML module, the one the stock Clipboard widget and Klipper's pop-up
  use (`org.kde.plasma.private.clipboard`, `HistoryModel`; `services/Clipboard.qml`). It is a view
  of the history Klipper keeps inside plasmashell, newest first, so the entries, the stars (Plasma
  6.5) and the storage (`~/.local/share/klipper/history3.sqlite`) are the stock widget's: a star set
  in the sheet shows in the stock widget and survives a restart. Klipper's settings apply as they
  are; images are kept only when "Always ignore images" is off in Klipper's settings (Plasma's
  default keeps none). Without the module the button opens Klipper's pop-up, as before. The service
  loads in the background after the widget starts: the button or Meta+V in those first moments
  waits for it and then opens the sheet (Klipper's pop-up only when the module could not load,
  `clipboard.js` `opening()`); before, they opened Klipper's pop-up.
- **The sheet:** header with the back button (to quick settings), "Clipboard", the copy-text and
  Emoji buttons and "Clear all" on history tabs (or "New" on the Snippets tab); a
  search field; "All / Starred / Snippets" tabs ("Starred" appears whenever something is starred;
  "Snippets" is always shown; every opening resets to All, so Meta+V then Enter always chooses what
  was copied last, where Klipper's own pop-up keeps the last tab: the tab is the long-lived
  service's, and Backend puts it back when the clipboard page goes; test `tests/tiles_edit_test.py`);
  the entries; "Clipboard settings" (Klipper's settings dialog) at the bottom. Text
  shows in up to two lines (white space folded, blank text as ␣ ⇥ ↵ as in the stock widget, always
  as plain text), an image as a thumbnail with its size, copied files with the first one's preview
  (Klipper's `klipperpreview` images, asked for at the tile's width and height: given only a height
  the provider answers an empty picture) and their names.
- **Search** matches every word of the query in any order, ignoring case and accents, as plain text
  (the stock widget takes the query as a regular expression, so `f(1` or `c++` found nothing);
  images are also found by "image" or "picture", copied files by their names and "file"
  (`contents/code/clipboard.js`). On the Snippets tab it filters across title, tags and body with
  the same word-match semantics (`contents/code/snippets.js`).
- **Entry actions:** a tap or click (or Enter) chooses the entry: Klipper puts it on the clipboard
  and moves it to the top, and the sheet closes. The star and the "⋯" button show on the current
  row, on hover and always in touch mode; "⋯" (or press and hold) opens the row's actions, as the
  stock widget's row buttons: Star / Remove star, Plain text (text entries: writes pure `text/plain`
  via Klipper's `setClipboardContents` D-Bus method, stripping any rich MIME payload, closes the
  sheet and shows the plain-text OSD hint), Save snippet (text entries: opens the inline snippet
  editor pre-filled with the entry's text), Edit (text: an editor in the sheet; Enter or Save
  keeps it and puts it on the clipboard, Shift+Enter starts a new line, as the stock editor), QR
  code (text, Prison as in the stock widget, on a white card so it scans in both styles; without
  Prison's QML module a note stands in its place and the page's back button takes the focus), Actions
  (Klipper's own actions menu for the entry at the pointer, `invokeAction`; the sheet closes) and
  Remove. Removing a starred entry and "Clear all" ask first: Klipper's own confirmations ("This
  item is starred...", "Do you really want to clear and delete the entire clipboard history?"), run
  from the service a moment after the click, as their dialogs run an event loop in which the sheet
  closes and its page goes away (called from the page's button, plasmashell aborted); Clear all
  keeps the starred entries, as in stock Plasma.
- **Snippets and plain-text strip (0.11.0):**
  - Local snippets live as bounded JSON in the widget's `clipboardSnippets` key (at most 200 items,
    titles <= 120 chars, <= 12 case-insensitively deduplicated tags <= 32 chars each, bodies
    <= 16,384 chars; corrupt or oversized JSON recovers cleanly to `[]`; synced across multi-monitor
    bars via `sharedKeys` and preserved by `ConfigGeneral.qml` on Apply).
  - The **Snippets** tab lists filtered snippets with title, tag pills, a one-line body preview and
    "⋯" actions (**Edit**, **QR code**, **Remove**). The header's **New** button (or **Save
    snippet** on a text history row) opens the inline editor (`snippetEdit`) with Title (optional;
    falls back to the first non-empty line, <= 48 chars), comma-separated Tags, and Body fields
    (Save stays disabled while the body is blank, exceeds 16,384 characters, or when adding a new
    snippet at the 200-snippet limit, displaying an inline error while retaining the draft; editing
    existing snippets remains allowed at capacity; Ctrl+Enter saves).
  - Choosing a snippet expands only the offline local-time tokens `{{date}}` (`YYYY-MM-DD`),
    `{{time}}` (`HH:MM`) and `{{datetime}}` (`YYYY-MM-DD HH:MM`) with zero expression evaluation,
    writes the result via Klipper's `setClipboardContents` D-Bus call, closes the sheet and shows
    Plasma's OSD ("Snippet copied, press Ctrl+V to paste").
  - `openRequest` mode `plain` (`Backend.clipboard.stripFormatting()`) strips rich formatting from
    the active Wayland clipboard without opening the sheet by querying the live selection's offered
    MIME types through `plasma-fusion-clipboard-plain` (`ext_data_control_manager_v1` with
    `zwlr_data_control_manager_v1` fallback; `packages/clipboard-plain/`) rather than Klipper's
    history-backed `getClipboardContents()`, rewriting pure `text/plain` with `setClipboardContents`
    only when the live selection advertises plain text without `x-kde-passwordManagerHint=secret`,
    and confirming via OSD ("Plain text ready, press Ctrl+V to paste", "Clipboard has no text",
    "Protected clipboard entry left unchanged", or "Could not read the clipboard").
- **Keyboard:** the list has the focus with the newest entry current (no ring until a key is used);
  Up and Down move (Up on the first entry goes to the search field, Down there comes back), Home,
  End, Page Up and Page Down, Enter or Space chooses (as on the notification cards and the stock
  widget's rows; Space went to the search field before), Delete removes, typing goes to the search field (Ctrl+F
  selects it; Enter there chooses the current or first match). Holding `Alt` in list mode displays
  `1`–`9` badges on the first nine rows of the active tab (cleared on key release, page reset, mode
  change, hide or window deactivation) and `Alt+1`–`Alt+9` quick-picks that entry from either the
  list or the search field (`clipboard.js` `quickPickIndex()`); bare digits still type into search.
  Right or Menu opens the entry's
  actions; Left and Right then move between them (the list keeps the focus, the ring marks the
  action) and Enter or Space presses one; Left on the first closes them. Escape closes the editor,
  the snippet editor,
  the QR code or the open actions, then clears the search, then closes the sheet (opened on its own)
  or goes back to quick settings (opened from the sheet's row). Every button and the list have
  accessible names; the rows are list items named by their text. While the sheet is covered (see
  "Covered during Presentation" below) only Back and Reveal once are controls: Tab goes between
  them, and Escape is the sheet's own.
- **Touch and tablet posture:** the sheet's tablet width (400 px; portrait up to 560 px), rows of
  56 px, star and "⋯" always shown (without tooltips, which a tap would leave over the actions),
  every target at least 44 px (the header's buttons, Clear all, the search field, the tabs, the row
  and editor buttons), press and hold for the actions; the sheet takes its own height and its list
  what the rest leaves, so only the list scrolls.
- **Copy text from the screen** (2026-10-17, Popups board): the header's copy-text button, before
  Emoji, with quick settings' own copy-text glyph and tooltip, does what quick settings' header
  button and Meta+Shift+T do (`Backend.session.copyText()`): the sheet closes, the user selects an
  area, and its text goes to the clipboard, so it is the sheet's newest entry the next time it
  opens ("Text copied" or "No text found" says how it went; docs/parts/device.md). The clipboard
  button in the top bar is always there, so copy text is one click from the sheet; quick settings'
  button is two clicks away.
- **Emoji:** the header's Emoji button closes the sheet and opens Plasma's emoji selector
  (plasma-emojier, through its own Meta+. shortcut action, or the program); the sheet draws no emoji
  of its own.
- **After choosing,** Plasma's on-screen display says "Copied, press Ctrl+V to paste". **Paste after
  choosing (KDE wishlist 427214) is not done:** nothing safe can type Ctrl+V into the window under
  the sheet without a new privilege or a new program. KWin's fake input protocol
  (`org_kde_kwin_fake_input`) is restricted, and plasmashell's desktop file does not list it (only
  the portal's does); the RemoteDesktop portal asks the user to allow control of the input devices
  and needs a D-Bus session client of its own, which QML cannot be; KWin's
  `org.kde.KWin.EIS.RemoteDesktop` interface, which the portal uses, needs a libei client (compiled
  code or a helper) and would bypass the portal's consent; KWin 6.7 offers no virtual-keyboard
  protocol (only the configured input method may use `zwp_input_method_v1`), and ydotool needs
  `/dev/uinput`. Klipper's model has no paste either. Revisit when Plasma itself offers paste on
  selection.
- **Covered during Presentation:** the protection is one state for every bar
  (`Backend.clipboardProtected`, see "Presentation Privacy Curtain" below), on by default, with an
  opt-out that belongs to this computer. While covered, the sheet shows its header (the back
  button and "Clipboard"), an explanation and **Reveal once**, and nothing else: no search field,
  tabs, rows, header or footer buttons, editor, snippet editor or QR code. None of the content is
  made then (the lists have no model, the editors and the QR view are not loaded), so nothing of
  it is drawn, read by assistive technology or reached by keys. Hiding it would not be enough: an
  invisible item that keeps the focus still gets key presses and stays in the accessible tree
  (Qt 6.12.1, `qaccessiblequickitem.cpp`), so the cover's button takes the focus at once, the
  hidden controls are disabled and out of the tab chain (the header's and footer's buttons too,
  each on the button itself: a disabled parent does not keep an item from taking the focus), and
  the key handlers of the page and its lists take no key while covered. The search text goes with
  the cover, and the Starred tab and "Clear all" are not there while covered, as their presence
  says something about the history.
  Ordinary copying, pasting and the history itself are not touched: nothing is read, changed or
  cleared, and a paste gets what was copied before.
  - **Reveal once** shows the content to this one sheet, for one opening and for the protection
    period it was given in (`Backend.clipboardProtection`). The reveal ends when a start is asked
    for on any bar, before the helper answers, when a check sees another session, and when a check
    fails after Presentation was known off; a check that fails during the session, or sees the same
    session again, keeps it. It ends with the opening as well. Leaving the page ends it in that
    same turn, before the page fades out (`PopupContent.syncPage()` calls `conceal()`). Closing the
    sheet ends it through `PopupContent.onOpenChanged`, which runs when `popupOpen` turns false: at
    once for the sheet's own closes, and up to 150 ms later for a close by window deactivation,
    which `main.qml` follows with its `closeSync` timer while the window is already hidden. The
    page on its way out shows the cover, takes no reveal (from its button or from `revealOnce()`)
    and keeps no focus: a focus still in it goes to the page that follows, unless the sheet's own
    back or opener gives it (with the keyboard's ring when it was the keyboard's; that focus is
    asked for first, as the change's own pass would reach the same item and leave it without
    the ring). Opened again before its page went back to the quick settings, the sheet is reset
    like a new opening and starts covered: the page does not change then, so `main.qml`'s
    `setPopupOpen` tells the content (`PopupContent.opening()`), which resets the sheet before
    `popupOpen` moves the focus with the pop-up's visibility. Another bar's sheet stays covered,
    and nothing reveals a view by itself: a reply that Presentation is off shows the content
    because nothing is protected then. Uncovered by such a reply, the cover's button goes
    with the cover, and a focus still on it follows to what the sheet shows a turn later, when
    that is enabled again. The history, search field or previously open view takes focus.
    Both the cover and the loaders use `refocusAfterLoad()` so a focused Back button keeps
    focus even when an editor or QR code loads again.
  - An unsaved edit or snippet stays with the page while it is covered, not drawn and not in the
    accessible tree, and comes back with its editor at the next reveal of the same opening.
    Escape and Back then leave the sheet without saving or discarding it. Closing the sheet or
    leaving its page drops it at the next opening, as it always did.
  - The sheet is covered in its first frame when it opens covered: after a plasmashell start the
    state is uncertain until the opening check answers (the first opening shows the cover for that
    round trip), and without the helper it stays so. The cover is then explained and Reveal once
    leads to the content, as the opt-out switch stays locked. When the opening check then says
    Off, the focus that the opening gave to Reveal once goes to the history (or the search field),
    so the first Meta+V and Enter after a start chooses an entry.
  - Limits: only Fusion's clipboard sheet is covered. Klipper's own pop-up (the legacy path when
    Plasma's clipboard module is missing, and its shortcut where the setup kept it), the stock
    tray clipboard applet and the Copy Text OSD are not, and neither are other apps. A session
    started or ended without Fusion is seen at the next request of any bar (below).
- Tests: `tests/clipboard.test.js` (search, previews, file names, arrow-key steps, type to search,
  `Alt+1`–`Alt+9` quick-pick, bare-digit preservation, and `plasma-fusion-clipboard-plain` command
  and JSON parsing), `tests/snippets.test.js` (bounded JSON parsing/recovery, bounded sequence
  conversion, prototype-safe tag/ID deduplication, 64-char duplicate-ID preservation, capacity and
  body-length rejection, CRUD, case/accent-insensitive word search, deterministic offline token
  expansion), `packages/clipboard-plain/tests/clipboard_plain_test.py` (synthetic Wayland
  `ext_data_control_manager_v1` / `zwlr_data_control_manager_v1` protocol suite covering rich text,
  images, file lists, primary selection isolation, password-manager secrets, size caps, and
  timeouts) and `tests/clipboard_sheet_test.py` (205 checks, plus 2 when Klipper prompts: the
  service on Klipper's model, newest first, search, image entries with their pictures, stars shared
  with a second view and kept in Klipper's storage across processes, choose, the on-screen hint,
  Klipper D-Bus `copyText` and live Wayland `stripFormatting` across both `services/Clipboard.qml`
  and `Backend.qml` fallback for rich text, images with/without image history, file lists, secrets,
  and empty clipboard, edit, remove, Clear all keeping the stars; the page: focus, arrows, type to
  search, Enter, Escape, Space, Delete, Tab, the action row by keyboard, QR code, editor typing,
  Enter and Escape, Emoji, the copy-text button (quick settings' copy-text glyph and name, before
  Emoji and 32 px as it, a click copies text with the sheet closing first, 44 px in touch mode), no
  row tooltips in touch mode, a copied file's row with a non-empty preview, the entry's action
  buttons at 44 px with touch input, All/Starred/Snippets tabs, Plain text and Save snippet row
  actions, Snippets CRUD with blank-body, oversized-body and 200-capacity editor guards plus 44 px
  touch targets, offline token expansion, snippet QR/edit/remove, `Alt`-hold index badges,
  `Alt+1`–`Alt+9` quick-pick on both tabs from list and search, and bare-digit search preservation;
  the cover while the state says protected: an open sheet covered in the same turn, with the frame
  grabbed right after the change holding no marker text or picture and no later frame bringing
  any back (the scan maps logical coordinates to the captured frame's pixel dimensions),
  the accessible tree without the marker, the unsaved edit and the unsaved snippet, only
  Back and Reveal once as controls, the explanation and the button drawn and nothing below them,
  no row made, the Starred tab gone, the search text gone, Reveal once focused with its ring and
  reported as a focused button, the hidden list taking no focus, the header's four buttons and
  the footer's button disabled and taking no focus, arrows, Delete, Menu, Ctrl+F, Backspace,
  typing, `Alt+1` and `Alt+2` and Escape changing nothing, Tab between Back and Reveal once,
  Return on Reveal once, a new period covering again at once, Off showing without a reveal and
  the focus then in the history with Enter choosing from it (a Back button that has the focus
  keeping it),
  an unsaved edit in the editor and one in the snippet editor kept to the page across a cover and
  back with their editors and the focus, Escape and Back leaving them as they are, Save after the
  reveal, the QR code of an entry and of a snippet gone and back, open row actions not made, a
  cold open covered in its first frame, the reset of a new opening covered, the history unchanged
  but for the one Save, a paste getting what was saved, Enter picking after a reveal, the QR page
  without its view (Prison's module missing) giving the focus to the back button, also after a
  cover, a cold open whose Off reply moves the focus from Reveal once to the history with Enter
  choosing, leaving with the focus on a header button dropping it in that turn, and the cover at
  240 px in both palettes). Both
  fail without the sheet (the files do not exist on 0.4.1); the file preview check fails on 2a872e3
  (0x0 picture).
  The test confirms the specific "Remove Starred Item" dialog when Klipper shows it despite
  the fixture's remembered answer (Plasma 6.8.2). It still checks the real model's removal;
  no production confirmation setting is changed. Offscreen Qt uses an explicit Breeze icon
  theme so Klipper can display its MIME-icon fallback when a file preview is unavailable.
  The picture-size check covers both preview and fallback; it does not prove thumbnail generation.

## The sheet's window and its content (0.5.0)

The pop-up's content (`PopupContent.qml`) is the card less the Plasma style's frame padding, and
`AppletPopup` sizes its window from the content's size hints plus that padding (the hints' minimum,
maximum and preferred size are equal: the card's 356 px and the page's height, at most the room
below the bar). Two things went wrong in the test VM (1280 x 800, before 0.5.0):

- **The padding.** The window's `leftPadding`, `topPadding`... are 0 until it is first shown and
  become the style's 14 px then without their change signal (`paddingChanged`). The content is
  built in the background after start, before the first show, so a binding to them stayed 0: the
  content asked for the card's outer size as its own (356 x 392 instead of 328 x 364), the window
  took it without the padding, and the page was drawn 14 px too low and right, 28 px narrower, with
  its last 28 px (the Keep awake and Disks & Devices row, a page's footer button) cut off and
  scrolling. `main.qml` now reads the padding whenever the window sets its frame borders (each time
  it is placed) or reports a change, one event loop pass later (a nested update while the window
  resized lost one of the four values), and the content follows.
- **A size set while hidden.** `AppletPopup` resizes the window when the content's hints change,
  but a size set while the sheet was hidden did not reach the Wayland window: after a scale change,
  or a notification that came or went with the sheet closed, it opened at its old height (the hints
  already named the new one; seen 392 for 396 at 1.25). Once shown, the window takes the size its
  own limits name (`fitWindow()`, logged as `sheet window OLD -> NEW`).

Test: `tools/tests/shell-vm/sheet_fit.py` (run inside the session; `--restart` restarts plasmashell
first, `--notifications N` makes the main page scroll, modes such as `1280x800@1 1920x1200@1.5
1280x800@1.25` are set with kscreen-doctor in turn) opens the main page and the Wi-Fi, Bluetooth,
Sound and sleep blockers (`power`) pages and checks with the dump's `frame` line that the content sits at the padding,
fills the window less the padding and asks for exactly that size, that the window is the card's
width and ends at least `popupScreenMargin` above the available area's bottom, and that a page
scrolls only when it is taller than the room. On the previous code it fails 10 checks after a
restart at 1280 x 800 (every page: wanted 356 x 392 in a 328 x 364 item, scrolling) and 10 at 1.25
after a live scale change with only the padding fixed; with the change it passes at 1280 x 800,
1920 x 1200 and 1280 x 800 at scales 1, 1.25 and 1.5, with and without a scrolling notification
list. Screenshots: the shellfixes-shots track of the 0.5.0 release run of 2026-10-11 (the
maintainer's records) (`base-*` before, `fix-*` after).

## Sub-pages' touch targets (0.6.0)

The sub-pages' audit against ADAPTIVE 5.3 (every target at least 44 x 44 in touch mode) found the
page header already correct and one class of gap, the caller's height overriding the component's
touch floor:

- The header's back button (`IconButton`, `hitSize` 44 in touch) and switch (`FusionSwitch`,
  48 x 44) grow on their own; the first audit reading (32 x 32 and 40 x 22) was the harness's,
  whose palette was not bound to the touch flag.
- `TextButton` now takes the caller's height as `targetHeight` and owns `implicitHeight`
  (`Math.max(targetHeight, pal.touch ? 44 : 0)`), so a caller's board value can no longer
  undercut the target: the Bluetooth, Audio, Devices, Profiles and Wi-Fi pages' twelve text
  buttons pass `targetHeight: metrics.px(28...32)` and reach 44 in touch (24-30 px before).
- `ListRow` and the Wi-Fi page's network rows floor their text-scaled height at 44 in touch
  (`Math.max(metrics.px(44), pal.touch ? 44 : 0)`); the Devices page's open button floors its
  `px(48)` the same way (41 px at the minimum 0.85 text scale before); the Audio page's tabs
  take the clipboard sheet's `contentHeight: pal.touch ? 44 : ...`; the Wi-Fi password field
  takes the search field's `Layout.preferredHeight: pal.touch ? Math.max(44, implicitHeight) :
  implicitHeight`; the hotspot's editing fields (name and password) and the applications tab's
  stream row take it too, and `FusionSlider` floors its compact variant at 44 in touch (the
  board's 28 px height stays on the laptop). The field's built-in reveal action is `PlasmaExtras.ActionTextField`'s
  internal (`InlineActionIcon`): a page cannot size it, so the sweep skips it and the field is
  the 44 px target; replacing it with the sheet's own touch-sized button is an open follow-up
  (a board-level change).

Tests: `tests/pages_test.py` sweeps all five sub-pages with the touch flag on and the text scale
pinned to its minimum (0.85, guarded by its own check), each with a minimal service stand-in, and
drives the states a default sweep cannot see (the Applications tab with a playing stream, the
secured Wi-Fi row expanded with a valid password, the hotspot's editing state, the hotspot on):
Profiles 4 controls, Bluetooth 6, Audio 6, Audio Applications 6, Devices 3, Wi-Fi 8, Wi-Fi row
expanded and editing 11, Wi-Fi hotspot on 10, plus the Wi-Fi rows. Without the
changes the sweeps name the gaps (Devices' open button 356 x 41; Wi-Fi's Disconnect 80 x 24,
Start hotspot 98 x 26, Change name and password 165 x 26, Hidden network... 99 x 27, Network
settings 147 x 27; the Bluetooth batch's rows 356 x 41 and buttons 119 x 30 / 163 x 30 on the
first red run); with them 30 checks pass. The runs are in the CI-exact Fedora 44 container
(`localhost/pf-suites-f44`); the tiles, clipboard and notification suites stay green (68, 53 and
64 checks).

## Luxury surfaces, contrast and page choreography

The controls and sheet pages use layered surfaces and shared Stage 1 Bezier tokens while keeping
reduced motion synchronous:

- **Palette and Light mode contrast (`FusionPalette.qml`)**: Light `secondary` (`mutedText`) and
  `tertiary` rise from `#5b6278` / `#6b7288` to `#454d63` so secondary labels hold WCAG AA
  contrast (`7.79:1` on `#f4f6fc`) over Light surfaces (`#ffffff` to `#f4f6fc`, strictly lighter
  than `#e6e9f1`). Primary stops use `#3271df` to `#2864cc` for default Fusion blue, with
  `clampContrastBg()` preserving at least `4.55:1` contrast against `#ffffff` (`accentText`) for
  any custom `Kirigami.Theme.highlightColor` across rest, hover and press stops. `glass` syncs from
  `Plasmoid.configuration.glass` on both `Backend.pal` and `PopupContent.pal`.
- **Specular rims and tactile surfaces (`FusionSpecularRim.qml`)**: `Tile`, `TextButton`, `IconButton`,
  `FusionSwitch`, `SheetSwitch`, `FusionSlider` (tablet bar), `NotificationCard`, `batteryChip`,
  `mediaCard` and `TopBar` pills draw vertical gradients with the shared curved top crescent
  specular rim (`packages/common/FusionSpecularRim.qml`, `QtQuick.Shapes` `Shape.CurveRenderer`,
  inset inside bordered `1 px` controls) that hugs rounded corners without side or bottom bleed.
  On press, `Tile`,
  `TextButton`, `IconButton` and `SheetSwitch` compress to `scale: 0.97` (`Motion.pressScale` /
  `tactileCurve`), swap the top rim for a subtle inner press shadow, and restore cleanly;
  `FusionSwitch` elongates its circular thumb by `+4 px` on press and snaps back on release.
  `FusionSlider` scales the knob (`1.08` hover, `0.94` press) and applies `Motion.hover`
  (`standardCurve`) settle strictly on discrete keyboard/wheel steps (`lastStep !== 0`), keeping
  pointer drags unbuffered.
- **Page choreography (`PopupContent.qml`)**: Pushing or popping between `QuickSettingsMain`,
  `ClipboardPage` and disposable subpages uses `PageTransition` (`Motion.popupIn` +
  `emphasizedCurve` incoming from `+-14 px`, `Motion.popupOut` + `exitCurve` outgoing) with
  `pageArea.clip` active only during transitions (so `FocusRing` is unclipped at rest), while
  preserving `clipboardPage`'s pre-kept loader lifetime and settling synchronously in 0 ms when
  `Kirigami.Units.longDuration === 1` (`AnimationDurationFactor=0`).
- **Tabular numerals (`font.features: { "tnum": 1 }`)**: Enabled on `Tile` subtitles,
  `ListRow` status labels (Bluetooth device battery, counts), `DisplayPage` brightness `%1%`,
  `WifiPage` signal and link rates, `NotificationCard` job `%1%` and relative timestamps, and
  `QuickSettingsMain` media seek clocks (alongside existing `TopBar` and `batteryChip` readouts).

Verification: `tests/luxury_motion_test.py` (120 Factor=1 checks and 115 Factor=0 checks, 0
warnings) and extended `tests/pages_test.py` (57 checks, including `DisplayPage` touch targets and
tabular numerals).

## Global Mic & Camera Kill Switch, Pre-Call Check, and Presentation Privacy Curtain

Two opt-in privacy tiles—**`precall`** (*Mic & Camera*) and **`presentation`** (*Presentation*)—sit
in `DEFAULT_HIDDEN` (`contents/code/tiles.js`, preserving the default `356 px` Quick Settings popup
height) so users can enable them in Edit Mode, open their drill-down pages directly via `openRequest`
(`precall` / `presentation`), or bind the unbound KWin global shortcuts registered in
`plasmafusion-snap` (`Plasma Fusion: Toggle Mic and Camera Kill Switch` and
`Plasma Fusion: Toggle Presentation Mode` -> `toggle-killswitch` / `toggle-presentation`). The kill
switch uses `Backend.execService`. Presentation uses one instance of `services/Exec.qml` shared
by all the bars so its commands can finish after removal of the requesting bar.

### Global Mic & Camera Kill Switch and Pre-Call Check (`PreCallPage.qml`, `plasma-fusion-camera-kill`)

- **Live Pre-Call Check (`services/PreCallSources.qml`, `services/PreCallCameraPreview.qml`):**
  lists non-monitor microphones (with default-source switching and a live peak meter that binds
  `plasma-pa`'s `VolumeMonitor` strictly while `PreCallPage` is visible) and detected PipeWire
  cameras (`kpipewire`). The camera preview **never auto-starts** on page open or hover: it sits
  inside an opt-in `Loader` gated by an explicit **Test camera** button and immediately resets and
  unloads when the page closes or whenever the camera kill switch activates. The main page asks
  for camera status when the Pre-call tile is shown, including when added while the sheet is open.
  A hidden tile adds no status command to ordinary openings. The initial service check, direct
  Pre-call page and refresh before a shortcut toggle remain independent of tile visibility.
- **Zero-root kill switch (`packages/privacy-killswitch/plasma-fusion-camera-kill`):** muting
  microphones remembers which sources were previously unmuted so disabling the switch restores only
  those microphones; disabling cameras writes an atomic `0600` WirePlumber 0.5 user drop-in at
  `${XDG_CONFIG_HOME:-~/.config}/wireplumber/wireplumber.conf.d/99-plasmafusion-camera-kill.conf`
  (`O_NOFOLLOW`, marker-verified before removal) setting `node.disabled = true` on `~v4l2_input.*`
  and `~libcamera_input.*`, disconnects active PipeWire camera links via `pw-link -d`, and restarts
  the user `wireplumber` service.
- **Honest privacy scope:** this is a zero-root software kill switch covering PipeWire/WirePlumber
  and XDG portal camera streams. It does **not** unload kernel UVC modules, block processes that open
  `/dev/video*` directly outside PipeWire, or override a laptop's hardware privacy shutter or LED;
  physical shutters and hardware camera LEDs remain authoritative.

### Presentation Privacy Curtain (`PresentationPage.qml`, `plasma-fusion-presentation`)

- The page and tile use the same `PresentationController.qml` even when the page closes during
  a request. **Partial** means a requested setting failed. **Unverified** covers other warnings,
  unreadable status and an exclusion that cannot be confirmed. **Restore failed** takes priority
  over activation warnings and stays through a failed check until a readable status shows the
  restore finished. The tile uses its full foreground color for the status to maintain
  contrast on an active tile. **Active** describes the mode; always check the receiving view.
- The page lists warnings before virtual-screen tips. **Check again** reads status only.
  **Retry failed settings** and **Retry restore** appear when the helper supports those actions.
  With the sheet closed, a shortcut that needs attention shows **Check Presentation settings**
  once. Only this fixed, translated message goes to Plasma's on-screen display. Passive checks,
  successful toggles and virtual-screen instructions alone stay quiet.
- `status` reports `partial`, `failedEnterSteps` and `canRetry` for pending activation steps.
  `retry` takes the session lock and retries only those steps, using the original snapshot and
  any pending app list. It cannot start a new session. After a failed `exit`, `status` reports
  the remaining `failedSteps` and `canRetryRestore` until `exit` finishes restoration.
  `retry --restore` resumes an unfinished exit only, so a stale retry cannot end a session that
  nobody turned off. Each new snapshot has a random `session` identifier of 16 hex digits, which
  `status` reports. The page passes it to `retry --session`, and under the lock the helper changes
  nothing unless the snapshot has the same identifier; the reply then sets `retrySkipped` and
  describes the current session. A snapshot without an identifier comes from an older helper,
  which did not mark a failed exit, so `status` still lists its failed steps but `retry` does not
  reapply them; turning Presentation off resumes the restore.
  Activation retry also needs an empty, private marker file for the session,
  `plasmafusion-presentation-<session>.retry`, next to the snapshot, so every process that uses
  the snapshot finds it. It does not expire when the user logs out; it lasts until `exit` removes
  it. `enter` creates it after saving its first snapshot and before changing any setting; if it
  cannot, the session offers no activation retry. Without an identifier or marker, `retry` and
  `enter` reapply nothing for the active session, and `enter` with a list saves nothing and
  returns `retry_unavailable` with exit status 1. The page then offers no retry and asks the user
  to turn Presentation off, not to turn it back on. Before changing anything, `exit` removes the
  marker under the lock and records the restore step `exit_interrupted` unless restore steps are
  already recorded, so an exit stopped partway resumes as a restore. If that checkpoint cannot be
  saved, the exit goes on. Removing the marker needs no room for a new file, so when only the
  checkpoint fails, an exit stopped partway is still not offered as a retry. If the marker cannot
  be removed either, it can be; no record helps when every write and removal fails. `status` does
  not take the lock, so it can show this step while another process is still turning Presentation
  off. During an unfinished restore, `enter` with a list saves nothing and returns
  `restore_pending` with exit status 1; `update-apps` still saves it.
  The snapshot records the desktop switch, app exclusion key and both Do Not Disturb keys
  separately. A partial restore leaves completed operations alone on the next attempt. If the
  helper disabled the plugin, it waits for confirmation that the script unloaded. If a later
  attempt finds the script enabled in KWin since then, it leaves that script loaded and ends only
  the wait; an absent, false or unreadable setting keeps the wait. An older helper ignores these
  checkpoints and records no restore marker of its own, so turn Presentation off with the newer
  helper and confirm the snapshot is gone before downgrading.
- `excludedAppsKnown` distinguishes an unreadable list from an unset key with valid defaults.
  The page sends a list on entry only after an edit. If KWin cannot reload a live list change,
  `excludeApps` stays in `failedEnterSteps` for retry. A failed restore takes priority over
  activation failures and hides the earlier switch positions, since some settings may be off.
  The active flag alone does not confirm that all settings took effect. `update-apps` and a list
  passed to `enter` during a session also reload a script the user enabled in KWin without
  Presentation. In that case `excludeApps` stands only for a list that could not be saved or a
  reload KWin may not have done: retry saves the list and reloads the script without enabling it
  or recording it as Presentation's. A script that is not loaded needs no reload, and an unknown
  state counts as a failed one.
- Before each save the helper reads the list it is about to replace. A list that could not be
  saved stays pending with a fixed-size digest of that earlier list, which also tells an absent
  key from any saved list, and keeps it after further failed attempts. A retry reads the saved
  list again and writes only if it still matches. If it has changed, also through the script's own
  settings in KWin, or the earlier list could not be read, the pending list is dropped with a
  warning instead. A failed read at retry keeps it pending without writing, and a list that a
  reported failure saved anyway counts as saved. KWin's settings can still change between that
  read and the write, outside the helper's lock. The newest list from `enter` or `update-apps`
  replaces an older pending one, even if it could not be saved either, and a pending list ends
  with its session.
- **Five reversible privacy controls (`packages/presentation/plasma-fusion-presentation`):**
  persists an atomic `0600` (`O_NOFOLLOW`) restoration snapshot to
  `${XDG_CONFIG_HOME:-~/.config}/plasmafusion-presentation-state.json` before mutating any session
  setting so exit cleanly restores state even after a crash or shell restart:
  1. **Strict Do Not Disturb** (`plasmanotifyrc` `CriticalInDndMode=false` + `DoNotDisturb Until`).
  2. **Zero-position-loss desktop icon hiding** (`org.plasmafusion.desktop`
     `[General] presentationHideIcons`, transient and excluded from layout exports via `SKIP` /
     `LAYOUT_SKIP` / `reservedKeys`): hides icons, disables drop/selection/rename interaction, and
     leaves `folderViewLayer.active` and `Plasmoid.configuration.positions` completely untouched.
  3. **Persistent app-class screencast exclusion** (`plasmafusion-presentation` KWin script):
     enables `kwinrc [Plugins] plasmafusion-presentationEnabled=true` and
     `[Script-plasmafusion-presentation] Active=true`, calls `org.kde.KWin.reconfigure()` (verifying
     `isScriptLoaded` and restoring the prior `[Plugins]` key + `Active` on exit), marks windows
     matching configured app classes with `excludeFromCapture = true`, and restores only
     script-owned windows on exit or unload.
  4. **Temporary `Presentation` virtual desktop** and ScreenCast portal virtual-screen probe
     (`AvailableSourceTypes` bit 4).
  5. **Pointer spotlight & click ripples** (`trackmouse` / `mouseclick`), automatically skipped when
     Reduced Motion (`kdeglobals [KDE] AnimationDurationFactor == 0`) is enabled.
- **Honest capture-exclusion caveat:** on stock KWin 6.8.4, `excludeFromCapture` hides matching
  windows from full-screen, region, and screenshot captures; single-window screencasting of an
  explicitly selected window still depends on the Full profile's KWin fork. The page names
  the profile so the advice stays accurate when the fork pin changes.
- **Hide clipboard previews** (`presentation-hide-clipboard-row`): on by default. It is a
  preference of this computer, not a setting of the session, and it changes only while
  Presentation is known to be off. The widgets keep it with QtCore Settings in
  `plasmafusion-privacy.ini` in the config directory (`$XDG_CONFIG_HOME`, `~/.config` by default;
  `hideClipboardPreviews=false` in group `General` after an opt-out), outside the panel layouts and
  every export, so an opt-out made on one bar holds on all of them. It also holds after a restart,
  which needs care: QtCore Settings gives the process that wrote the value its boolean, but a new
  plasmashell loads the file and gets the text `false`. So `code/clipboard.js`
  (`hidePreviewsFromSetting`, `tests/clipboard.test.js`) takes the boolean false and exactly that
  text as the opt-out, and anything else keeps the protection on: a value that is missing, empty,
  unknown or malformed. The switch is enabled only while the last answer any bar had from the
  helper showed Presentation off (`Instances.presentationOffConfirmed`) and no request of this
  bar is on its way, and `Instances.setHideClipboardPreviews()` changes nothing unless it did. A
  check waiting on another bar does not lock it; a start asked for on any bar does, and so does
  any answer that shows a session or fails. The switch therefore stays disabled after a start,
  while a session is on, is being started or a check failed, and without the helper, which cannot
  establish Off. In these cases only the view's own Reveal once leads to the sheet's content.
- **The protection every bar shares** (`global/Instances.qml`; `Backend.clipboardProtected` and
  `Backend.clipboardProtection` for this bar's view): a session belongs to the whole desktop, but
  each widget has its own `PresentationController`. The controllers share the protection
  state across requests and replies.
  - `clipboardProtected` is true while a session is on, is being started, or is not known to be
    off. It is false only with the preference off or after an answer showed Presentation off, and
    it starts true: until the first answer (the sheet's opening check) a view is covered.
  - A request that may start Presentation (the tile's and the shortcut's `toggle`, the page's
    enter) covers first and asks the helper after. A request to end leaves the state covered until
    the answer confirms off. An unfinished restore (`restore_failed`), a partly applied session and
    a failed check keep it covered, and a missing helper does not count as off. An answer that
    says the session is off but lists settings it could not restore does not count as off either,
    as the page reads it (`Presentation.statusKind`): the bars stay covered until a reply shows a
    restore finished.
  - The helper may carry requests out in another order than the bars made them, so the order of
    the requests proves nothing. Every start asked for, on any bar, is counted while it has not
    answered, and each request remembers whether a start was already on its way when it was made.
    An answer made or arriving in that state cannot show Off, whichever order the answers come
    in: a check cannot uncover a session another bar is starting or has just started, and the
    start's own answer still counts.
  - The shared `Instances` object owns the Presentation command runner and its callbacks.
    Removing a bar or replacing its request disconnects that controller. A start still counts
    until the helper finishes. An Off check made during the start cannot uncover another
    bar's clipboard or unlock its preference, even if the check answers after the start.
    After a detached start finishes, the next opening check or *Check again* can confirm Off.
    No polling is needed.
  - `clipboardProtection` counts the protection periods. It changes whenever the cover starts
    again: a start, an uncertain answer after the state was known off, or a check that sees another
    session. The helper names each session (`session`). A check that sees a name other than the
    one last seen starts a new period with no Off in between, the same name again does not, and an
    active answer without a valid name cannot vouch for the same session, so it starts one as
    well. A reveal belongs to one period, one view and one opening.
  - Every request of every bar and every change takes a number, and an answer counts only while
    nothing newer came after it. A status reply asked for before another bar started Presentation
    cannot uncover that session, and a reply that still sees an ended session cannot cover again.
  - Nothing here reads, changes or clears the clipboard history, and no timer runs: the state
    changes on requests and answers only. A session started or ended without Fusion (the helper run
    by hand) shows at the next request of any bar, and each bar's tile still shows its own last
    answer. `restore-profile.sh` leaves the preference file in place.
- Tests: `tests/clipboard.test.js` (`hidePreviewsFromSetting`: the boolean false and the text
  `false` opt out; true, `False`, padded or empty text, a number, a missing and a malformed value
  keep the protection on). `tests/pages_test.py`, `test_clipboard_protection` (104 checks) runs two
  controllers on the shared `Instances` with scripted helper answers: covered until the first
  answer and the switch locked until then, a start covering before its reply, two bars, a check
  answering Off during another bar's pending start in both answer orders, a failed start, a bar
  leaving with its start pending, a start that cannot be sent, and the later check that reconciles
  each, partial, failed and missing-helper answers, an unfinished restore (also an answer that
  says the session is off but lists settings it could not restore), replies that arrive after
  a newer request or change, a session started elsewhere and sessions with another, the same, no or
  an invalid name, the switch and the shared setter refusing changes before Off is confirmed, while
  unknown, without the helper and while another bar's session is on, the opt-out while off and its
  file, the opt-out read by a new engine, nothing asked while idle, and no call to the clipboard
  service. The suite's backend probe checks both properties and the shared command runner
  before any popup exists. The suite runs in a throw-away HOME, because the preference is a file of the HOME, and
  removes it when the process ends, also after a failed assertion. After the opt-out is written,
  and for a file written by hand with `true`, `false`, `False`, `maybe`, an empty value and no file
  at all, a process of its own loads `Instances` from that directory and reports what it read: the
  writer's cache cannot stand in for the file there.
  - The suite sets the pointer aside at its start, on the offscreen platform only (which has none;
    a real pointer is never moved): where the pointer starts, it hovers the header's back button,
    whose tooltip opens a window of its own about 700 ms later, and the offscreen platform gives
    that window the focus, so a key pressed after it is lost. The clipboard sheet's suite does the
    same.
  - Checks that need what the suite's process cannot give run in a process of its own
    (`run_probe`): another text size (Kirigami's default font, which `FusionMetrics` reads, is
    taken once per process, Qt 6.12.1 and Kirigami 6.33 offscreen, so it is set before the first
    view), reduced motion (`kdeglobals` `[KDE] AnimationDurationFactor=0` with Plasma's controls
    style, as `luxury_motion_test.py` runs it), or Qt's accessibility switched on.
  - `test_clipboard_opt_out_row` (10, 10 and 5 checks in its three processes, and the suite's check
    of each) is the opt-out row in the sheet's narrowest and largest text: at 240 px and 8 pt (text
    scale 0.85) in the dark palette, at 324 px and 15 pt (text scale 1.54) in the light one, and at
    260 px and 15 pt in touch mode. Each process reads back the text size: the page's scale, and
    each text's font against it (`px` × scale × 0.75; the title 8.3 pt and 15.0 pt). Then the row
    is there and unlocked, title and subtitle wrap inside it (55, 145 and 191 px tall), the switch
    stays inside it (40 × 22, 48 × 44 in touch mode), the row and the page stay as wide as the
    sheet, and with a pointer an option before it takes the focus, Tab reaches the switch, it shows
    its focus ring, and Space and Return turn the preference off and on.
  - `test_clipboard_cover_view` (11 checks in each of three processes, and the suite's check of
    each) loads `ClipboardPage.qml` over a stub service with a marker entry and the two properties
    under their `Backend.qml` names, at the same three sizes. The marker is in none of the text
    assistive technology reads, the explanation wraps inside the sheet, Reveal once stays inside it
    with a 44 px target in touch mode, the explanation and the button are drawn with nothing below
    the cover, only Back and Reveal once are controls, the accessible tree names the explanation,
    Reveal once and Back and nothing else, Reveal once is the first focus item, Tab from Back
    reaches it with its ring and the focused state, Space reveals with the Starred tab back, a new
    period covers again with the focus on Reveal once and the Starred tab gone, and Tab from Reveal
    once reaches no covered control.
  - The real sheet (15 checks in each of two processes, one with the animations on and one with
    them off, and the suite's check of each) loads the real `Backend.qml` and `PopupContent.qml`
    with the helper's answers in place of the command runner: the sheet opens covered before the
    helper answered, explains the cover and takes Reveal once as its first focus item, and the
    pop-up's focus pass lands on it; the opening check asks the helper and an Off answer shows the
    content with the focus in the search field, which takes a key; a check that sees a
    session covers; Reveal once gives the period; closing the sheet ends the reveal at once and
    reopening, as `main.qml` does it, starts covered, shown, and takes a reveal again by name;
    leaving the page ends it in the turn of the change, before the page fades (the search text
    cleared, its field disabled and unfocused, the accessible tree without it; the page still
    fading with the animations on, gone at once without them); on the way out the sheet stays
    covered, takes no reveal from its button or from `revealOnce()` and no focus, and is gone after
    the fade, with the focus on the quick settings page's first focus item and its ring (the
    sheet's own back was the keyboard's); a sheet opened from an item of the quick settings page
    gives that item the focus back, with its ring; coming straight back, in one turn with the
    departure, starts covered with Reveal once first; a reveal and the departure in one turn leave
    the focus to the quick settings page's first focus item; a start asked for covers the revealed
    sheet before the helper answers and its Off answer shows the content with the focus in it
    again; the activation's answer keeps it covered and a check of the same
    session keeps a new reveal; a check that sees another session covers it, a failed check in the
    period does not, and a failed check after Off covers until a reply shows Off; with a missing
    helper the sheet stays covered and explained, Reveal once works and Hide clipboard previews
    stays locked.
  - The quick reopen (4 checks and the suite's check of the probe) goes through `main.qml`'s own
    code: `main_block` takes `setPopupOpen`, `showClipboard`, `clipboardLoaded` with its
    `Connections`, `onPopupOpenChanged`, the `resetPage` and `closeSync` timers and the pop-up's
    `onVisibleChanged` from `main.qml` as the file has them, and a stand-in gives
    `PlasmaCore.AppletPopup` its visibility and its content loader, declared after it as in
    `main.qml`. The backend keeps its clipboard service (the history is the probe process's
    clipboard), and an `org.kde.klipper` stand-in on the private bus writes down any plain-text
    copy. With Presentation off and two entries in the history, the sheet is closed on the
    Snippets tab (and once with the editor open) and reopened at once, before `resetPage` puts the
    page back: `backend.page` stays "clipboard". The probe asserts which ran first when
    `popupOpen` flipped, then that the focus is in the history list (the sheet's first focus item,
    visible) and that Enter chooses the newest entry from the history, with nothing copied to
    Klipper as plain text. In main.qml's order the pop-up's visibility moves the focus before the
    content's `open` is set (Qt 6.12.1: recorded "visible", then "open"); the probe runs the other
    order too. Before the fix, in main.qml's order, the focus was on an invisible snippet row and
    Enter copied that snippet to Klipper as plain text.
