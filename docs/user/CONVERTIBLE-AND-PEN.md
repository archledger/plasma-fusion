<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Convertible, tablet posture & pen

Plasma Fusion adds a dedicated tablet posture for 2-in-1 laptops and stylus
devices while keeping your laptop layout untouched when folded back open.

## How tablet posture activates

- **Automatic (default):** Follows your convertible's hardware hinge sensor
  (KWin's `TabletModeManager`) with a 300 ms debounce so folding never flickers.
- **Manual override:** Open **System Settings > Appearance & Style > Plasma
  Fusion > Windows & Input > Tablet mode** and choose **Automatic**,
  **Always**, or **Never**, or toggle the **Tablet mode** tile in Quick
  Settings.
- **Built-in sole-screen policy:** Full-screen borderless apps and the split
  divider activate only when a single built-in laptop panel (display outputs
  prefixed `eDP`, `LVDS`, or `DSI`) is connected. Plugging in an external
  monitor temporarily suspends the tablet window policy until you unplug it.
  (You can customize the output prefixes in **KWin Scripts > Plasma Fusion
  Tablet > Configure** via `InternalOutputs`.)
- **Tent posture:** When rotated to inverted landscape in tablet posture, the
  dock automatically stays visible (`none`) because the bottom edge rests on
  the table and cannot be swiped from.

> [!TIP]
> Want to try tablet posture on a regular laptop or desktop? Open Quick
> Settings (`Meta+A`), click the **pencil icon** to add the **Tablet mode**
> tile if hidden, or set **Tablet mode** to **Always** under **Plasma Fusion
> Settings > Windows & Input**.

## Tablet Home screen

In tablet posture, Plasma Fusion switches the top bar and dock to touch-sized
heights (snapped to whole device pixels at fractional scales) and shows a paged
**Home screen** (`org.plasmafusion.desktop`) with large app tiles and saved App
Pairs. Your desktop icons, cards, and wallpaper return untouched when you leave
tablet posture.

## Split screen & saved App Pairs

![Tablet posture split screen showing 44 px touch Top Bar, on-screen keyboard button, borderless Dolphin and Kate, and white center split divider handle](../assets/screenshots/tablet-split.webp)

In full-screen tablet mode, apps fill the screen without title bars (the
top-bar app pill holds the window controls, and the top bar shows a dedicated
on-screen keyboard toggle). Taking an app out of full screen snaps it straight
into a screen half rather than leaving a borderless floating window you cannot
drag.

When two apps sit side by side, a touch **split divider** appears between them:

- **Drag** the white center handle to resize live; releasing snaps to **1/3**,
  **1/2**, or **2/3**.
- **Drag into the outer 12 %** to minimize one app and maximize the other.
- **Double-tap** the divider handle to swap the left and right apps.

### Saving and managing App Pairs

With two apps side by side, open the tablet app switcher
(`plasma-fusion-navigation`, available on the [Full Profile](FULL-PROFILE.md)).
The split appears as a single combined card with a **Save pair** button beside
**Close All**. Tapping **Save pair** pins both apps together (with their 1/3,
1/2, or 2/3 split ratio) onto your Home screen.

Long-press any saved pair tile on the Home screen for its menu:

- **Open** — launches or raises both apps side by side at their saved split.
- **Swap Sides** — flips left and right apps while keeping the split position.
- **Keep in Dock** — pins the pair into the dock for one-tap launching.
- **Remove Pair** — unpins the pair from the Home screen and docks and deletes
  its entry immediately.

## Swipe navigation: Stock vs Full profile

> [!NOTE]
> Tablet posture, the paged Home screen, touch-sized panels, borderless split
> screen with the center touch divider, and the Pen menu all work on the
> **Stock** profile. The **Full** profile adds native bottom-edge swipe
> gestures, combined split-pair switcher cards, and pen-as-finger touch
> scrolling.

| Capability | Stock profile | Full profile (KWin fork) |
|:--|:--|:--|
| Touch Top Bar, Home screen & borderless split divider | Yes | Yes |
| Bottom-edge swipe gestures (Home, dock peek, app switcher, side-swipe apps) | Not active (keeps stock KWin edges) | Active via `plasma-fusion-navigation` |
| Left / right edge swipes (Launcher, Quick Settings) | Optional (`Windows & Input` in Settings) | Optional (`Windows & Input` in Settings) |
| Split-pair cards & **Save pair** in switcher | No | Yes |
| Pen scrolls like a finger in tablet posture | No | Yes (`FusionPenFilter`) |

The tablet swipe effect (`plasma-fusion-navigation`) requires both a matching
KWin build version (`built-against/navigation`) and the fork's native offscreen
window opacity support (`offscreen-opacity`). On stock KWin, it stays safely
idle. See [`FULL-PROFILE.md`](FULL-PROFILE.md) for how to opt in or return to
Stock.

## On-screen keyboard terminal keys

Stock `plasma-keyboard` omits keys needed in terminals and editors. Plasma
Fusion's `plasma-fusion-keyboard-keys` helper patches your local copy of the
second symbols page (`&123`, then `1/2`) to provide **Esc, Tab, ←, ↓, ↑, →**
(moving `™ ® « » “ ”` onto long-press on `§` and `"`), and disables physical
key-hold accent pop-ups (`diacriticsPopupEnabled=false`).

Choose when the keyboard activates (**Tablet mode**, **On touch**, or
**Never**) in **Plasma Fusion Settings > Windows & Input** or Quick Settings.

## Stylus & pen setup

Run `--pen` once inside your Plasma session to apply sensible stylus defaults
(maps the stylus barrel button `BTN_STYLUS` to right-click, shares one pointer
with your mouse via `SyncWithMouse`, binds the pen to your built-in display,
and assigns `Meta+Shift+W` if free):

```sh
plasma-fusion setup --pen
```

The **Pen menu** (`org.plasmafusion.pen`) appears automatically in the top bar
when a stylus is detected in tablet posture. Change `showButton` (**Tablet
mode**, **Always**, or **Never**) via right-click -> Configure or inside the
Pen menu's gear settings page.

Inside the Pen menu you get **New note**, **Snip**, **Mark up**,
**Whiteboard**, and **Pen settings** (barrel button action, pressure curve,
screen mapping, and — on the full profile — pen-as-finger touch scrolling with
press-and-hold right click).

### Optional Xournal++ for notes and whiteboard

**New note** and **Whiteboard** open Plasma Fusion templates (`Note.xopp`,
`Whiteboard.xopp`) in Xournal++. On Fedora, install Xournal++ without pulling
in ~260 MB of optional TeX Live weak dependencies:

```sh
sudo dnf install --setopt=install_weak_deps=False xournalpp
```

On other distributions, install `xournalpp` through your package manager.
Without Xournal++, the tile offers to open Discover instead.
