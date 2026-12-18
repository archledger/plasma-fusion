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
`tools/tests/settings/portal-audit.sh`), the GTK settings (`kde-gtk-config`, set up by
`fusion-config.sh`) and the Qt platform theme. Everything else needs app-side work; this page
holds the map and the values to give app authors.

## Toolkit matrix

| Toolkit | How it gets themed | Follows dark | Follows accent | What Plasma Fusion does |
|---|---|---|---|---|
| Qt 6 / QML (KDE apps) | Qt platform theme, [`PlasmaFusion` style](style-cpp.md) (`widgetStyle=PlasmaFusion`, Breeze fallback), colour schemes, the decoration | yes | yes | native: the Global Themes, colour schemes, fonts, `packages/style-cpp`, and `org.plasmafusion.decoration` |
| GTK 3 | `breeze-gtk` + `kde-gtk-config` (System Settings > Application Style > GTK) | yes, once configured (some builds need the gtk settings service restarted) | yes (via `@theme_selected_bg_color_breeze` from `kde-gtk-config`'s `colors.css`) | `fusion-config.sh` installs `packages/gtk/gtk-3.0/plasma-fusion.css` (`14 px` floating CSD window frame and dual-layer shadow, `10 px` sculpted buttons/entries, dynamic accent primary stops and WCAG AAA `#ac1e26 -> #96171f` destructive stops, `14 px` dual-shadow menus/pop-overs, `2 px` offset focus rings, and `100 ms`/`150 ms` `cubic-bezier(0.22, 1, 0.36, 1)` transitions honoring `gtk-enable-animations`) while `kde-gtk-config` writes `colors.css` |
| GTK 4 / libadwaita | the portal keys; `Adw.StyleManager` (PREFER/FORCE light/dark) | yes, by default | yes (`@theme_selected_bg_color_breeze` + portal `accent-color`) | the Global Theme keeps the portal keys correct and `fusion-config.sh` installs `packages/gtk/gtk-4.0/plasma-fusion.css` (libadwaita `--window-radius: 14px`, structural shade/semantic variables, layered Light-mode surface tiers, subtle circular `windowcontrols` hover/active polish, dynamic accent and WCAG AAA destructive `10 px` sculpted controls, `14 px` floating pop-overs, `2 px solid` focus rings, and `100 ms`/`150 ms` `cubic-bezier(0.22, 1, 0.36, 1)` transitions) |
| Electron | Chromium's native theme: GTK settings and the portal (Chromium 114+); `nativeTheme.themeSource`; app CSS for the rest | yes when the app uses `nativeTheme` (apps reading `prefers-color-scheme` directly misbehave) | no (app CSS) | the values below for app authors |
| Tauri | WebKitGTK webview + app CSS | unreliable: upstream issue 9427 (`tauri://theme-changed` always light on Linux) | no | the values below; track the upstream fix |
| Flutter (GTK embedder) | GTK embedder for the shell, app-rendered Material for the content | only where the app maps `platformBrightness` | no | `flutter_fusion.dart` |
| wxWidgets (wxGTK) | the GTK theme | follows the theme; `wxSystemSettings::GetColour` cannot tell light from dark on GTK (forum, 2026-08); newer wx has `wxApp::SetAppearance` / `GetAppearance().AreAppsDark()` | no | `wx_fusion.md`; with the GTK values installed the apps look right even though their detection API is weak |
| Dear ImGui | nothing: the app sets `ImGuiStyle` and loads its own fonts | never automatic | never automatic | `imgui_fusion.cpp` |
| Java (Swing/JavaFX) | the GTK or system LAF | yes via the GTK LAF | no | covered by the GTK values |
| FLTK | the GTK2/Pango backends | yes | no | covered by the GTK values |
| Avalonia, .NET MAUI, custom Skia UIs | app-level themes | only where the app implements it | no | the CSS/colour values as a reference |
| SDL, Unity, Godot games | their own UIs (usually fullscreen) | n/a | n/a | cursor and colour scheme in windowed modes |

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
python3 packages/color-schemes/export-kits.py      # regenerate
python3 packages/color-schemes/tests/check-kits.py # must print "check-kits: ok"
```
