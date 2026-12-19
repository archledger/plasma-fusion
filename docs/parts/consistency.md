<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: GPL-2.0-or-later
-->

# App consistency: keeping foreign toolkits in the Plasma Fusion look

Status: written 2026-10-05 from the settings survey
(the de-ux-survey report of 2026-10-05, § 5, the maintainer's records). The reference kits are
generated from the shipped colour schemes; the app table grows one row per app as it is checked.

Plasma Fusion feeds the standard appearance channels, so anything that follows the desktop is
already in the look: the XDG settings portal (`org.freedesktop.appearance` `color-scheme`,
`accent-color`, `contrast`, `reduced-motion`; verified end to end by
`tools/tests/settings/portal-audit.sh`), GTK settings (`kde-gtk-config` writes `colors.css` and
`settings.ini`, while `fusion-config.sh` installs `plasma-fusion.css` and exports
`GTK_USE_PORTAL=1`), the Qt 6 platform theme and `PlasmaFusion` widget style, fontconfig, and
cursors (including `~/.icons/default/index.theme` for XWayland/libXcursor). Everything else needs
app-side work; this page holds the map, honest boundaries, and the values to give app authors.

## Toolkit matrix

| Toolkit | How it gets themed | Follows dark | Follows accent | What Plasma Fusion does |
|---|---|---|---|---|
| Qt 6 / QML (KDE apps, distro PyQt6 / PySide6) | Qt platform theme, [`PlasmaFusion` style](style-cpp.md) (`widgetStyle=PlasmaFusion`, Breeze fallback), colour schemes, the decoration | yes | yes | native: the Global Themes, colour schemes, fonts, `packages/style-cpp`, and `org.plasmafusion.decoration` |
| Qt 5 & bundled-Qt / AppImages (FreeCAD, Picard, Anki, Calibre) | `kdeglobals` colours/icons/dialogs via Qt 5 integration (`plasma-integration-qt5` / `plasma5-integration`); bundled-Qt apps and AppImages skip host `plasmafusionstyle.so` (exact Qt 6 ABI gate) and fall back to Fusion/Breeze | yes (via `kdeglobals` and portals) | yes (scheme accent) | weak/optional Qt 5 integration + Breeze fallback packages (`plasma-fusion.spec`, `PKGBUILD`, `debian/control`); `kdeglobals`, icons, fonts, and portals |
| GTK 3 (and Eclipse/SWT, Lazarus/LCL GTK 3, Emacs PGTK) | `breeze-gtk` + `kde-gtk-config` (System Settings > Application Style > GTK) | yes, once configured (some builds need the gtk settings service restarted) | yes (via `@theme_selected_bg_color_breeze` from `kde-gtk-config`'s `colors.css`) | `kde-gtk-config` writes `colors.css` and `settings.ini`; `fusion-config.sh` installs `packages/gtk/gtk-3.0/plasma-fusion.css` (`14 px` floating CSD window frame and dual-layer shadow, `10 px` sculpted buttons/entries, dynamic accent primary stops and WCAG AAA `#ac1e26 -> #96171f` destructive stops, `14 px` dual-shadow menus/pop-overs, `2 px` offset focus rings, and `100 ms`/`150 ms` `cubic-bezier(0.22, 1, 0.36, 1)` transitions honouring `gtk-enable-animations`) and exports `GTK_USE_PORTAL=1` |
| GTK 4 / libadwaita (and Ghostty) | the portal keys (`Adw.StyleManager`), `kde-gtk-config`, and user CSS | yes, by default | yes (`@theme_selected_bg_color_breeze` + portal `accent-color`) | the Global Theme keeps the portal keys current and `fusion-config.sh` installs `packages/gtk/gtk-4.0/plasma-fusion.css` (libadwaita `--window-radius: 14px`, structural shade/semantic variables, layered Light-mode surface tiers, subtle circular `windowcontrols` hover/active polish, dynamic accent and WCAG AAA destructive `10 px` sculpted controls, `14 px` floating pop-overs, `2 px solid` focus rings, `LeftCircles` button order, and `100 ms`/`150 ms` `cubic-bezier(0.22, 1, 0.36, 1)` transitions) |
| GTK 2 (GIMP 2.10, Ardour, HexChat, Claws Mail, Lazarus/LCL GTK 2) | `~/.gtkrc-2.0` (`Breeze` / `Breeze-Dark`, font, cursor) synced by `kde-gtk-config` | yes when a GTK 2 Breeze theme is installed | no | `kde-gtk-config` syncs `~/.gtkrc-2.0` and `fusion-config.sh` backs it up; GTK 2 does not read GTK 3 CSS (`plasma-fusion.css`), and distro GTK 2 theme packages are increasingly optional or retired (Fedora 44 still ships `breeze-gtk-gtk2` optionally while stock KDE installs `breeze-gtk-gtk3`/`breeze-gtk-gtk4`) |
| Google Chrome / Chromium / Brave / Edge / Vivaldi | native Wayland default (Chromium 140+); **Use Qt** loads `plasmafusionstyle.so` in-process (`[Colors:Header]` via `CC_TitleBar`) when the compiled `plasma-fusion-style` package is installed (NixOS `compiledParts = true`, default; else Breeze), **Use GTK** uses `breeze-gtk` + `plasma-fusion.css`, or Classic | yes (Use Qt, Use GTK, and Follow Sunset) | yes in Use Qt; yes via `colors.css` in Use GTK | native `PlasmaFusion` Qt 6 style (`CC_TitleBar`, with compiled parts installed), `plasma-fusion.css`, `LeftCircles` button-side sync (`gtk-decoration-layout`), `GTK_USE_PORTAL=1` KDE file picker; see section below |
| Electron | Chromium native theme (GTK settings + portal); native Wayland default in Electron 38.2+; `nativeTheme.themeSource`; app CSS for the rest | yes when the app uses `nativeTheme` (apps reading `prefers-color-scheme` directly misbehave) | no (app CSS) | `LeftCircles` button-side sync, `GTK_USE_PORTAL=1` file picker, optional legacy Electron 28–38.1 `--electron-wayland` toggle, and the reference kits below |
| Tauri, Wails, Neutralinojs (WebKitGTK) | WebKitGTK webview + GTK 3/4 shell + app CSS | unreliable in Tauri (upstream issue 9427: `tauri://theme-changed` always light on Linux); shell follows GTK | no (app CSS) | GTK CSS, `GTK_USE_PORTAL=1`, fontconfig, cursors, and `fusion-{dark,light}.css` for webviews |
| Flutter (GTK embedder) | GTK 3 embedder for the shell, app-rendered Material for the content | only where the app maps `platformBrightness` | no | GTK 3 shell + `GTK_USE_PORTAL=1`, and WCAG-checked `flutter_fusion.dart` |
| Rust native GPU / Wayland (GPUI/Zed, Iced/libcosmic, Slint, egui/eframe, Floem/Lapce, Xilem/Vello/Blitz) | KWin SSD (`xdg-decoration-v1`), `wp_cursor_shape_v1`, `fontconfig`, XDG Settings Portal; CSD apps reading GSettings `button-layout` (Zed, libcosmic); Slint Qt backend | yes where the toolkit reads portal `color-scheme` | yes where the toolkit reads portal `accent-color` | `org.plasmafusion.decoration` SSD, portal `color-scheme`/`accent-color`/`contrast`/file dialogs, `LeftCircles` GSettings sync (`kde-gtk-config`), and `plasmafusionstyle.so` for Slint's Qt backend |
| GPU terminals & Emacs (Ghostty, Kitty, WezTerm, Alacritty, Foot, Rio, GNU Emacs) | Ghostty: GTK 4/libadwaita; Kitty/WezTerm/Alacritty/Foot/Rio: KWin SSD + portal `color-scheme` + `fontconfig`/`wp_cursor_shape_v1`; Emacs PGTK: GTK 3 Wayland; Emacs Lucid/X11: XWayland | yes (Ghostty via GTK 4, terminals via portal/config, Emacs PGTK via GTK 3) | Ghostty via GTK 4; terminal palettes are app config | Ghostty gets `plasma-fusion.css` (`--window-radius: 14px`, Light surfaces, `LeftCircles`); GPU terminals get KWin SSD, portal `color-scheme`, fontconfig, and cursors; Emacs Lucid/X11 gets `~/.icons/default` cursors |
| wxWidgets (wxGTK) | the GTK 3 theme | follows the theme; `wxSystemSettings::GetColour` cannot tell light from dark on GTK (forum, 2026-08); newer wx has `wxApp::SetAppearance` / `GetAppearance().AreAppsDark()` | no | `wx_fusion.md`; with the GTK values and `GTK_USE_PORTAL=1` installed, apps look right even though their detection API is weak |
| Dear ImGui | nothing: the app sets `ImGuiStyle` and loads its own fonts | never automatic | never automatic | `imgui_fusion.cpp` |
| Java (Swing/JavaFX) & Compose Multiplatform / Skiko | Swing/JavaFX: GTK LAF when opted in (Swing defaults to Metal); Compose/Skiko: JBR/AWT | yes via the GTK LAF; app-dependent otherwise | no | KWin SSD, `fontconfig`, cursors, and GTK values when GTK LAF is active |
| FLTK | built-in schemes (`gtk+`, `plastic`, `gleam`, `oxy`); does not load GTK 3 CSS or `colors.css` | only where the app reads Xresources or sets its own palette | no | KWin SSD, `fontconfig`, and cursors; match colours from the reference kits when authoring an FLTK app |
| Tk / Tkinter | X11/XWayland raw Xft and built-in classic/ttk themes (no GTK, Qt, or XDG portal integration) | no (classic appearance unless app-themed via ttk or Xresources) | no | KWin SSD, `fontconfig`, and `~/.icons/default` cursors; match colours from the reference kits in app ttk styles |
| Avalonia, .NET MAUI, Uno Platform, Fyne, custom Skia UIs | app-level themes (Avalonia 11+ reads portal `color-scheme`/`accent-color`; Uno uses Skia/GTK 3; Fyne uses Go/GLFW) | only where the app/toolkit reads the portal | Avalonia 11+ via portal; otherwise no | KWin SSD, `fontconfig`, cursors, XDG portals, and the CSS/colour reference kits |
| Godot Engine Editor, SDL / Unity / Godot games & `libdecor` | Godot Editor: native Wayland/XWayland + XDG Portal (`color-scheme`, `accent-color`, native file dialogs); games: own fullscreen UIs; `libdecor` stays inactive under KWin (`xdg-decoration-v1` SSD) | Godot Editor yes (portal); games n/a | Godot Editor yes (portal); games n/a | KWin SSD and cursors in windowed modes; XDG portals for Godot Editor |
| JUCE / DAWs & audio plugins | XWayland or custom OpenGL/Cairo rendering | no (own skin) | no | KWin SSD and `~/.icons/default` cursors; fixed-DPI plugin scaling is an upstream/XWayland limit |
| EFL / Enlightenment & legacy X11 (Motif, Lesstif, Xaw/Xt, GNUstep) | own widget toolkits over XWayland/X11 without GTK 3/4, Qt, or portal theming (Lazarus/LCL Qt 5/Qt 6 builds follow the Qt rows above) | no (toolkit/Xresources config) | no | KWin SSD, `fontconfig`/Xft, and `~/.icons/default` cursors |
| Sandboxed runtimes (Flatpak, Snap, Waydroid) | XDG portals for Flatpak/Snap; Android Wayland surfaces for Waydroid | yes via portal `color-scheme` (Flatpak/Snap) | yes via portal `accent-color` | Flatpak GTK apps see `plasma-fusion.css` with the read-only override in [foundation.md](foundation.md); Snap confinement blocks `~/.config/gtk-{3,4}.0/plasma-fusion.css` without a dedicated theme snap while portals still work; Waydroid uses KWin SSD in multi-window mode |

## App table

Fill one row per app after checking it against Plasma Fusion Dark and Light. "Dark follows" means
the app switches with the system `color-scheme` portal key without an in-app setting. The first
four rows were checked 2026-10-05 in the ubuntu2610 VM (Fusion Dark and Light applied per app;
the app-consistency screenshots of 2026-10-05 are the maintainer's records): the verdict
for dark follows compares the app window's pixels across the two themes, and the title bar and
file dialog columns are what the toolkit draws.

| App | Toolkit | Dark follows | Accent follows | Title bars | File dialog | Notes |
|---|---|---|---|---|---|---|
| LibreOffice | Qt 6 (`libreoffice-qt6` VCL) | yes (chrome changes with the theme) | yes (scheme colours) | SSD | KDE dialog (KIO) | VM-checked 2026-10-05 |
| GIMP 3 | GTK 3 | no (its own theme: the window is identical under Fusion Dark and Light) | no | CSD | own (GtkFileChooser) | VM-checked 2026-10-05 |
| Inkscape | GTK 3 | no (identical under both) | no | CSD | own (GtkFileChooser) | VM-checked 2026-10-05 |
| VS Code | Electron | no (its own dark theme; "auto detect color scheme" is opt-in) | no | CSD | own | VM-checked 2026-10-05 |
| Google Chrome / Chromium | Chromium (Use Qt / Use GTK) | yes (Use Qt, Use GTK, and Follow Sunset) | yes in Use Qt; partial in Use GTK | CSD (optional SSD) | KDE dialog (portal) | native Wayland on Chromium 140+; see section below |
| Discord | Electron | app setting | no | CSD | app dialog | not yet checked on Plasma Fusion |
| Spotify | Electron | app setting | no | CSD | app dialog | not yet checked on Plasma Fusion |
| Obsidian | Electron | broken unless the app uses `nativeTheme` | no | CSD | app dialog | the "adapt to system" case from the survey |
| Steam | custom Chromium | no (own skin) | no | CSD | own dialog | games themselves are out of scope |
| Blender | custom OpenGL | no (own theme) | no | SSD | own dialog | match with `imgui_fusion`-style values if it matters |

## Reference kits

Generated by `packages/color-schemes/export-kits.py` from `PlasmaFusionDark.colors` and
`PlasmaFusionLight.colors`; checked by `packages/color-schemes/tests/check-kits.py`. Regenerate
after any scheme change and commit the output.

- `reference-kits/fusion-{dark,light}.css`: CSS custom properties for webviews and web content.

  ```css
  :root {
    --fusion-accent: #2f6fdf;
    --fusion-bg: #1f2540;
    /* ... */
  }
  ```

- `reference-kits/imgui_fusion.cpp`: Dear ImGui colour assignments.

  ```cpp
  #include "imgui_fusion.cpp"  // or copy the functions
  ApplyFusionDark(ImGui::GetStyle());
  ```

- `reference-kits/flutter_fusion.dart`: Flutter `ColorScheme` constants.

  ```dart
  MaterialApp(theme: ThemeData(colorScheme: fusionDark))
  ```

- `reference-kits/wx_fusion.md`: wxWidgets `wxSystemColour` roles per scheme.

A scheme's accent is its `Colors:Selection` BackgroundNormal (what the portal reports as
`accent-color`); the schemes carry no separate `AccentColor` key.

## Title bars

The Plasma Fusion title bars (`org.plasmafusion.decoration`, the shadow-only "Only shadow" rule)
apply to windows that let the system draw the frame. GTK 3/4 and most Electron apps draw their
own header bars (CSD); the supported lever is `gtk-decoration-layout` (ArchWiki: "Add Title bar
and frame to GTK3 applications under KDE Plasma"), and some Electron apps offer a custom title
bar toggle. Expect CSD apps to keep their own header bars and match them with the palette above
rather than forcing a frame.

## Google Chrome, Chromium browsers and Electron

Chromium-based browsers (Google Chrome, Chromium, Brave, Edge, Vivaldi) and Electron applications
integrate through standard Wayland, Qt, GTK, and XDG portal channels without modifying browser
profiles or binaries:

- **Native Wayland default:** Chromium 140+ and Electron 38.2+ (after the 38.2.0
  `XDG_SESSION_TYPE` fix) default to native Wayland (with fractional scaling via
  `wp_fractional_scale_v1` and scalable cursors via `wp_cursor_shape_manager_v1`), so no browser
  flags are required. For older pinned Electron 28–38.1 apps that still fall back to XWayland,
  `fusion-config.sh --electron-wayland` offers an opt-in, reversible session toggle
  (`ELECTRON_OZONE_PLATFORM_HINT=auto`), kept off by default because some Electron 28–32 builds
  regress on Wayland.
- **"Use Qt" vs "Use GTK" theme modes:** In **"Use Qt"** mode (recommended on Plasma), Chromium's
  Qt 6 shim loads `plasmafusionstyle.so` in-process when the compiled `plasma-fusion-style` package
  is installed (on NixOS, `compiledParts = true`, the default; otherwise setup falls back to Breeze)
  and inherits the active Plasma Fusion palette, fonts, and `[Colors:Header]` title-bar colours
  through `QStyle::CC_TitleBar` ([`style-cpp.md`](style-cpp.md)); on Fedora, distro Chromium splits
  its Qt 6 integration shim into `chromium-qt6-ui`, whereas Google's official Chrome RPM bundles
  `libqt6_shim.so`. In **"Use GTK"** mode, Chromium draws chrome through GTK 3 (`breeze-gtk` +
  `~/.config/gtk-3.0/plasma-fusion.css` + `kde-gtk-config`'s `colors.css`); note that
  `kde-gtk-config` rounds `Manrope 9.75 pt` to integer `10 pt` in `settings.ini`, so GTK chrome
  renders slightly larger than Qt chrome.
- **Window buttons, file picker, and Follow Sunset:** Switching Plasma Fusion Settings to
  `LeftCircles` syncs `kwinrc [org.kde.kdecoration2] ButtonsOnLeft`/`ButtonsOnRight`, so
  `kde-gtk-config` updates `gtk-decoration-layout` and aligns CSD window buttons on the left across
  Chrome (both Qt and GTK modes, because Chromium's `QtUi` delegates button order to GTK),
  Chromium forks, Electron, Firefox, and GTK 3/4 apps. `GTK_USE_PORTAL=1` routes file dialogs
  through `xdg-desktop-portal-kde`, and Follow Sunset propagates live via portal `color-scheme`,
  `KDEPlasmaPlatformTheme6` (Use Qt), and `kde-gtk-config` (Use GTK); Electron apps follow live
  only when configured to use `nativeTheme.themeSource = 'system'`.
- **Honest boundaries:** Plasma Fusion never edits browser profile databases (`Preferences`,
  `Local State`, SQLite), never installs browser extensions, never injects `LD_PRELOAD` or
  `GTK-NoCSD`, and never writes distro-specific `*-flags.conf` files. By default, CSD Chrome and
  Electron windows have no KWin `KDecoration3` frame, so they do not show the Plasma Fusion `14 px`
  frame clip, the Always-on-Top highlight border (`KeepAboveBorder`), or maximize-button hover/hold
  Snap Layouts (`Meta+Z` and screen-edge snapping still work). Enabling "Use system title bar and
  borders" (SSD) restores the full `org.plasmafusion.decoration` frame (including `KeepAboveBorder`
  and hover/hold Snap) at the cost of a system title bar above the tab strip.
- **Opt-in Plasma 6.8 `Style::Shadow` rules for Chromium and Steam:** On Plasma 6.8 (`>= 6.7.90`)
  with `org.plasmafusion.decoration` active (advertising `"shadow"` in `org.kde.kdecoration3`
  `styles`), users can opt in via `plasma-fusion setup --shadow-csd` (`--no-shadow-csd` to undo) or
  System Settings > Plasma Fusion > Windows > **Drop shadows for Chromium and Steam**. This writes
  two deterministic `kwinrulesrc` rule groups (`decorationpolicy=shadow`, `Force`, guarding
  transient Wayland child dialogs with `hastransientparent=false`) appended to the end of
  `[General] Order=` so user rules take precedence: one for Chromium-family browsers and PWAs
  (Google Chrome, Chromium, Brave, Edge, Vivaldi) and one for Steam (`steam`, `steamwebhelper`,
  `com.valvesoftware.Steam`; game windows such as `steam_app_*` are excluded). Two caveats apply:
  forcing `decorationpolicy=shadow` overrides Chrome's "Use system title bar and borders" (SSD)
  while enabled, and turning the option off drops the shadow after reopening affected windows
  because KWin creates a new decoration when the style changes. Switching to another Global Theme
  or decoration automatically holds the managed rules aside at login ([`gate.md`](gate.md)).

## GTK 3 and GTK 4 visual and motion alignment

`packages/gtk/gtk-3.0/plasma-fusion.css` and `packages/gtk/gtk-4.0/plasma-fusion.css` (documented in
[foundation.md](foundation.md)) align GTK 3 (`breeze-gtk`) and GTK 4 / libadwaita controls with
[`packages/style-cpp/`](style-cpp.md):

- **Sculpted controls and dynamic accents:** `10 px` corners on buttons, entries, dropdowns, and spin
  buttons (keeping `.circular`, `.pill`, `.flat`, `.osd`, `.linked` inner seams and Breeze
  `border-style` rules, flat `headerbar` buttons, `windowcontrols button`, `menubutton` variants,
  `spinbutton` step buttons, and `button:link`/`.link` intact), vertical gradient shading on
  secondary and WCAG AAA destructive (`#ac1e26 -> #96171f` on `#ffffff`) buttons, contrast-preserving
  dynamic accent fills (`@theme_selected_bg_color_breeze` with `@theme_selected_fg_color_breeze`,
  foreground-aware `mix(...)` borders, and top/bottom inset bevel rims so both light-text and
  near-threshold dark-text custom accents keep full WCAG AA/AAA contrast across rest, hover, active,
  and checked states) on `suggested-action` buttons and checked switch tracks, and `inset 0 1px 3px`
  depression when pressed.
- **CSD window frames and Light surface tiers:** GTK 3 floating `window.csd > decoration` (excluding
  `.maximized`, `.tiled*`, `.fullscreen`, `.solid-csd`, `.popup`, `.tooltip`) and top `headerbar.titlebar`
  corners use `14 px` radius with Fusion's dual ambient+contact shadow (also picked up by Chrome's
  `"Use GTK"` `WindowFrameProviderGtk`). GTK 4 / libadwaita sets `--window-radius: 14px`, structural
  shade and semantic status custom properties, subtle circular hover/active washes on
  `windowcontrols > button.{close,maximize,minimize}`, and `mix(@theme_bg_color_breeze, @theme_header_background_breeze, ...)`
  surface tiers so Light mode separates window, sidebar, card, and pop-over layers cleanly instead of
  flattening `#ffffff` on `#ffffff`.
- **Pop-overs and menus:** `14 px` rounded containers (`8 px` menu items and tooltips) with top
  specular rims and dual ambient (`0 18px 44px`) plus contact (`0 3px 10px`) shadow elevation.
- **Focus rings and transitions:** `2 px solid` focus rings with `outline-offset: 2px`, plus
  `100 ms` (buttons, entries, focus rings, menu items) and `150 ms` (switches, check/radio
  indicators, scrollbar sliders) `cubic-bezier(0.22, 1, 0.36, 1)` transitions. No web `@media`
  queries are used because GTK CSS rejects them; GTK honors `gtk-enable-animations` synced from
  `AnimationDurationFactor` by `kde-gtk-config`.

Verified with `packages/gtk/check_css.py` (`3.0` and `4.0`) and
`packages/gtk/tests/check_luxury_css.py`.

## Checking the kits

```sh
python3 packages/color-schemes/export-kits.py         # regenerate
python3 packages/color-schemes/export-kits.py --check # verify up to date
python3 packages/color-schemes/tests/check-kits.py    # freshness + WCAG AA
```
