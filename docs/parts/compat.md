# Per-app compatibility (HIDPI-1)

Plasma Fusion works with Plasma's and KWin's own scaling: KScreen's per-screen scale, KWin's
"apply scaling themselves" mode for X11 apps (kwinrc `[Xwayland] Scale`, `Xft.dpi` 128 at 4/3) and
the normal launch paths. It never forces a global font DPI or scale factor (that is what makes apps
twice too big). Where one app has a known upstream bug, a narrow rule fixes that app only; each
rule names its bug, its test and when to remove it.

## Backend audit (2026-10-01)

Private Wayland sessions on the ThinkPad with the real session's X11 setup (1920 x 1200 at 4/3,
`[Xwayland] Scale=4/3`, `Xft.dpi: 128`), one app per toolkit, maximized, screenshots in the hidpi
run of 2026-10-01 (the maintainer's records):

| Backend | App | At 4/3 | Scale change 4/3 -> 1 -> 2 -> 4/3 |
|---|---|---|---|
| Qt 6, Wayland | KWrite | right (reference) | right |
| Qt 6, XWayland (`QT_QPA_PLATFORM=xcb`) | KWrite | same size as Wayland | right (KWin scales X11 windows) |
| LibreOffice 26.2.6, kf6 (default), Wayland | Writer, Calc, Impress | right; also in tablet posture and at 1.325 | **twice too big at exactly 1.0** after 4/3; 1.25, 1.5, 1.05 right; started at 1.0 right |
| LibreOffice, kf6 through XWayland | Writer | right | right; global menu works; window class `soffice.bin` |
| LibreOffice, gtk3, Wayland | Writer | right, sharp | right at every step, but **no menu at all**: it hides its menu bar once `com.canonical.AppMenu.Registrar` is on the bus, and Plasma cannot show GTK menus on Wayland |
| LibreOffice, gtk4, Wayland | Writer | right | white glitch strips in the toolbars after 4/3 -> 1 |
| GTK 4 / libadwaita | GNOME Text Editor | right | not run |
| GTK 3 | Xournal++ | window did not come up in time in the scripted run | not run |

The owner's "LibreOffice far too big" came from the UX5406SA: its panel runs at 1.5 and the
external TCL HDMI monitor (1920 x 1080) at exactly 1.0 (`~/.config/kwinoutputconfig.json`), the one
case LibreOffice's Qt backends get wrong. The ThinkPad has only ever had its own panel. Upstream:
tdf#141578 and reports on Reddit, EndeavourOS, Ask LibreOffice and KDE Discuss (September 2026),
all "huge on the 100 % screen next to a scaled one"; the known workaround is XWayland.

## LibreOffice scale guard

- `packages/compat/plasma-fusion-libreoffice`, staged to `.local/libexec/plasma-fusion/` (RPM:
  `/usr/libexec/plasma-fusion/`; fusion-config.sh takes the first of `~/.local/libexec`,
  `/usr/local/libexec`, `/usr/libexec`, `/usr/lib` and NixOS's `/run/current-system/sw/libexec`,
  each `/plasma-fusion`). On NixOS (`packaging/nix/plasma-fusion.nix`), `postFixup` wraps
  `plasma-fusion-libreoffice` with `pythonRuntime` and `coreutils` so scale detection still works
  when no system-wide `python3` is on `PATH`.
- `fusion-config.sh` links `~/.local/bin/libreoffice` and (when `soffice` is in `PATH`)
  `~/.local/bin/soffice` to `plasma-fusion-libreoffice` (first in the session's `PATH`, so menus,
  the dock, opening files and direct `soffice` invocations all pass through it) and copies
  `soffice.desktop` (hidden) to `~/.local/share/applications/`, only when LibreOffice itself is in
  `PATH` (excluding this guard). `plasma-fusion-libreoffice` dispatches to the matching real
  `libreoffice` or `soffice` binary from `basename "$0"` (defaulting to `libreoffice` if invoked
  directly). Any pre-existing `~/.local/bin/libreoffice` or `~/.local/bin/soffice` that is not
  Plasma Fusion's is left alone; all three paths are in the backup (`fusion-restore.sh` removes
  them, including Fusion-owned `~/.local/bin/soffice` links when restoring an older backup).
- At each start it asks KScreen (`kscreen-doctor -j`, about 30 ms) for the enabled screens. Only
  while one is at exactly 100 % and another is scaled, it starts LibreOffice through XWayland
  (`QT_QPA_PLATFORM=xcb`) and logs one line to `~/.local/state/plasma-fusion/compat.log`. Once
  `compat.log` exceeds 64 KiB it is atomically trimmed to its last 200 lines so repeated launches
  never grow the file unboundedly.
  Untouched: one screen or equal scales, `QT_QPA_PLATFORM` set, `SAL_USE_VCLPLUGIN` set to a
  non-Qt backend, `--headless`/`--convert-to`/`--cat`/`--print-to-file`, no Wayland display.
- `plasma-fusion status` checks whether `libvclplug_kf6lo.so` or `libvclplug_qt6lo.so` is present
  when host `libreoffice` is installed; if missing (meaning LibreOffice would fall back to `gtk3`
  and hide its menu bar under Plasma's Wayland global menu), it prints an advisory note
  recommending `libreoffice-kf6` or `libreoffice-qt6`.
- `soffice.desktop` gives the XWayland windows (`WM_CLASS soffice.bin`, desktop file `soffice`) the
  name "LibreOffice" and its icon in the top bar, the dock and the switcher.
- Limits: LibreOffice is one process, so the choice holds until it exits; a screen plugged in while
  it runs natively still shows the bug there until LibreOffice restarts. Through XWayland it is
  sharp on the screens at KWin's X11 scale and scaled by KWin on the others, and the on-screen
  keyboard does not come up by itself (only relevant with an external screen, at a desk).
- Tests: offline unit suites `packages/compat/tests/libreoffice-guard-unit.sh` (`libreoffice` and
  `soffice` dispatch, bypasses, 64 KiB -> 200-line log cap, missing-binary exit 127),
  `tools/device/tests/compat-setup-unit.sh` (`soffice` symlink setup/restore), and
  `tools/tests/cli-help-test.sh` (`plasma-fusion status` VCL advisory). Private session `hd7b` (two
  screens): equal scales native (`libreoffice-writer`); Virtual-1 at 1.0: XWayland (`soffice.bin`),
  right size on both screens, top bar "LibreOffice" with the global menu; headless conversion
  untouched; native control twice too big on the 100 % screen.
- Remove when LibreOffice fixes tdf#141578: run `build/hidpi/scen-hd5.sh` (kf6 native through
  4/3 -> 1.0) and drop the rule when the 1.0 step is right.

## Default cursor fallback (`~/.icons/default/index.theme`)

- Applications that read libXcursor's `default` theme rather than `kcminputrc` (XWayland clients,
  Wine, Java, Steam, Flutter and Flatpak apps) fall back to `/usr/share/icons/default/index.theme`
  (usually `Adwaita`) when `~/.icons/default/index.theme` is absent.
- When `fusion-config.sh` applies `PlasmaFusion-cursors` (and on `plasma-fusion update` while
  `kcminputrc [Mouse] cursorTheme` remains `PlasmaFusion-cursors`), it backs up any pre-existing
  `~/.icons/default/index.theme` and writes a Plasma Fusion-managed copy setting
  `Inherits=PlasmaFusion-cursors`. Pre-existing user-owned files and symlinks are left untouched.
- `plasma-fusion-session.sh` never sets `XCURSOR_THEME` or `XCURSOR_SIZE` (setting both breaks live
  KWin cursor switching; see `docs/parts/cursors.md`).
- `fusion-restore.sh` restores any pre-existing `~/.icons/default/index.theme` or removes the
  Fusion-managed copy (and emptied `~/.icons/default` and `~/.icons` directories). Covered offline
  by `tools/device/tests/compat-setup-unit.sh`.

## Opt-in Flatpak user overrides (`--flatpak` / `--no-flatpak`)

- Plain `plasma-fusion setup` and `plasma-fusion update` never modify
  `$XDG_DATA_HOME/flatpak/overrides/global`.
- `plasma-fusion setup --flatpak` (or `fusion-config.sh --flatpak`) applies four read-only
  filesystem overrides via `flatpak override --user`:
  `xdg-config/gtk-3.0:ro`, `xdg-config/gtk-4.0:ro`, `xdg-config/fontconfig:ro`, and
  `xdg-data/icons:ro`. Any path already present in `[Context] filesystems=` (including read-write
  or negated `!` entries) is preserved untouched and not claimed as Plasma Fusion-managed. Only the
  entries Plasma Fusion actually adds are recorded in `~/.local/state/plasma-fusion/flatpak-overrides`
  and in the backup directory.
- Reversible via `plasma-fusion setup --no-flatpak` or `plasma-fusion restore`:
  - `plasma-fusion setup --no-flatpak` surgically removes only Plasma Fusion's recorded entries
    from the current `global` file while preserving unrelated later edits (such as Flatseal
    changes), deleting `global` and emptied `flatpak/overrides` directories if no content remains.
  - `plasma-fusion restore` restores the prior `global` file byte-for-byte when the current file
    still matches the after-snapshot and a before-snapshot exists, and falls back to surgical token
    rollback otherwise.
- When `flatpak` and at least one Flatpak app are installed, `plasma-fusion status` reports
  `Flatpak theme access: on|partial|off` (recommending `plasma-fusion setup --flatpak` for paths
  without rules, while separately identifying explicit `!` denials that setup preserves). Covered
  offline by `tools/device/tests/compat-setup-unit.sh` and `tools/tests/cli-help-test.sh`.

## Opt-in legacy Electron Wayland toggle (`--electron-wayland` / `--no-electron-wayland`)

- Off by default: Chromium 140+ and Electron 38+ already default to native Wayland.
- For older Electron 28–37 apps that still default to XWayland, `plasma-fusion setup
  --electron-wayland` persists `plasmafusionrc [Compat] ElectronWayland=true` and adds
  `export ELECTRON_OZONE_PLATFORM_HINT=auto` to
  `~/.config/plasma-workspace/env/plasma-fusion-session.sh` (from the next login). Subsequent
  `plasma-fusion update` runs preserve that choice.
- Reversible via `plasma-fusion setup --no-electron-wayland` (persists `false` and removes the
  export) or `plasma-fusion restore` (restores `plasmafusionrc` and removes
  `plasma-fusion-session.sh`). Covered offline by `tools/device/tests/compat-setup-unit.sh` and
  `tools/tests/cli-help-test.sh`.
