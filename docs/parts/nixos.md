# Part: NixOS

The NixOS module in `packaging/nix/` installs the shared `plasma-fusion` package and, by default,
seven compiled packages. They use the system's own `kdePackages`, so `nixos-rebuild` builds
the navigation effect against the KWin it ships. Set `programs.plasma-fusion.compiledParts = false`
to install only the shared part.

## Requirements

Enable `services.desktopManager.plasma6.enable`. The module requires KWin 6.7 or later even
with `compiledParts = false`: several widgets need Plasma 6.7 interfaces. NixOS 26.05's
Plasma 6.6.6 is too old. The [v0.12.0 release tests](release-tests.md) used a NixOS 26.11
image built with the locked nixpkgs revision `c59305ba` (KWin 6.7.5, KDE Frameworks 6.30.0,
Qt 6.11.2).

## Files

| File | What |
|---|---|
| `packaging/nix/plasma-fusion.nix` | `{ pkgs, src, version }` -> `plasma-fusion` (the shared part, including `plasma-fusion-charge-limit` wrapped with immutable Nix store `PATH` entries plus its static `plasma-fusion-charge-limit.service` and `90-plasma-fusion-charge-limit.rules`), `plasma-fusion-decoration`, `plasma-fusion-settings`, `plasma-fusion-navigation`, `plasma-fusion-quicklook` (a program: wrapped with the QML modules of its viewers), `plasma-fusion-copytext` (a program, not wrapped: KWin gives its screenshot permission to the executable its desktop file names; a link to the shared package's `plasma-fusion-copytext` beside it, where it hands the area over; docs/parts/copytext-cpp.md), `plasma-fusion-style` (the Qt 6 `PlasmaFusion` widget style plugin with `kdePackages.breeze` runtime dependency; docs/parts/style-cpp.md), `plasma-fusion-launcherentry` (the [dock's](shell-dock.md) QML module for app badges and download progress, built with `qtbase` and `qtdeclarative`) |
| `packaging/nix/module.nix` | `programs.plasma-fusion = { enable; src; compiledParts; plymouth; sddm; }`; wires charge-limit persistence across reboots and suspend/resume via `systemd.packages`, `services.udev.packages`, and `powerManagement.resumeCommands` (calling `plasma-fusion-charge-limit apply` when `/var/lib/plasma-fusion/charge-limit.conf` exists); with `compiledParts`, copy text's overlay in `services.dbus.packages` too (the session bus starts it on the first copy text); with `sddm`, SDDM's theme `plasmafusion` and `[Theme] CursorTheme=PlasmaFusion-cursors` (needs `services.displayManager.sddm.enable`) |
| `packaging/nix/kwin-fusion.nix` | Full-profile scaffolding: `{ pkgs, src, version }` -> `kwin-fusion` derivation for the pinned KWin fork with SPDX license list and Linux platform metadata |
| `packaging/nix/plasma-fusion-full.nix` | Full-profile scaffolding: `{ pkgs, plasmaFusion, kwinFusion, kwinTag ? "v${pkgs.lib.removePrefix \"v\" kwinFusion.version}" }` -> `plasma-fusion-full` `symlinkJoin` metapackage (all eight core packages, `kdePackages.breeze`, and `kwinFusion`, `license = lib.licenses.gpl2Plus`, `platforms = lib.platforms.linux`) and `systemPackages`. Writes `$out/share/plasma-fusion/full-profile` with `kwin=<kwinFusion.version>` and `tag=<kwinTag>` so `plasma-fusion status` discovers the profile; `kwinTag` defaults to `v` plus `kwinFusion.version` without duplicating a leading `v` and can be overridden explicitly |
| `packaging/nix/test_full_profile.py` | Offline regression suite run by `.github/workflows/build.yml` (`python3 packaging/nix/test_full_profile.py`): checks `plasma-fusion-full.nix`'s default (unprefixed and `v`-prefixed) and overridden `kwinTag`, the generated `$out/share/plasma-fusion/full-profile` record, package closure and metadata, discovery by `tools/plasma-fusion status`, rejection of the legacy `share/doc/plasma-fusion-full/PROFILE` layout, and real `nix-instantiate` evaluation when Nix is on `PATH` |

The released flake and module offer the stock profile only. The full-profile files above
are separate from the module's `compiledParts` option.

The shared package is installed by `packaging/install-tree.sh`, as on every channel
(system.md): the same files under `$out/share`, `$out/libexec/plasma-fusion` and
`$out/bin/plasma-fusion`, with the paths set for NixOS: the charge limit's polkit action and the
quick settings tile name the helper's store path (pkexec matches the action's `exec.path`), the
icon names handed back to Breeze and hicolor and the on-screen keyboard's desktop file point into
`/run/current-system/sw/share`, and the Plymouth theme names its store path. All eight packages take
their version from `VERSION`. The per-user
templates (`share/plasma-fusion/config`) and the setup scripts (`share/plasma-fusion/tools`) come
along; `fusion-config.sh` finds the templates through `XDG_DATA_DIRS`, and the helpers through
`/run/current-system/sw/libexec/plasma-fusion` (`environment.pathsToLink`). The user services'
`ExecSearchPath` already lists that directory, and the login check reads the versions from the
system closure (`nix-store`, [`gate.md`](gate.md)). The helpers get the programs they run in
their PATH (on Fedora all in `/usr/bin`): power tiers gdbus, busctl and kwriteconfig6, the settings
writer (docs/parts/config-write.md) busctl, kwriteconfig6 and coreutils, app icons rsvg-convert and
busctl, and the charge limit coreutils, grep and systemctl, since pkexec starts it
with a PATH of `/usr/bin` and `/bin` only. The package brings its own Python (with Pillow, for the
app icons tool): the Python helpers and tools point to it, and the `plasma-fusion` command,
`fusion-config.sh`, `fusion-restore.sh` and `lockscreen-enable.sh` have it on their PATH, so a
system without a system-wide Python can run setup; the module also installs notify-send and gdbus for the
login check's notification. KDE Connect is optional: without it the quick settings leave the phone
tile out.

## Install

With flakes, add the input and the module (pin a release tag such as `v0.12.0`):

```nix
{
  inputs.plasma-fusion.url = "github:archledger/plasma-fusion/v0.12.0";
  inputs.plasma-fusion.inputs.nixpkgs.follows = "nixpkgs";

  outputs = { nixpkgs, plasma-fusion, ... }: {
    nixosConfigurations.<host> = nixpkgs.lib.nixosSystem {
      modules = [
        ./configuration.nix
        plasma-fusion.nixosModules.default
        { programs.plasma-fusion.enable = true; }
      ];
    };
  };
}
```

`flake.nix` also offers the packages (`packages.<system>.{plasma-fusion, plasma-fusion-decoration,
plasma-fusion-settings, plasma-fusion-navigation, plasma-fusion-quicklook,
plasma-fusion-copytext, plasma-fusion-style, plasma-fusion-launcherentry}`), and `nix flake check` builds them. Its own `nixpkgs` input follows nixos-unstable; with `follows` the system's nixpkgs is used instead.

Without flakes, in the system configuration, for example `/etc/nixos/plasma-fusion.nix` imported from
`configuration.nix`, with the source pinned to a commit:

```nix
{ ... }:
let
  plasma-fusion-src = builtins.fetchGit {
    url = "https://github.com/archledger/plasma-fusion";
    ref = "main";
    rev = "<commit>";
  };
in
{
  imports = [ (plasma-fusion-src + "/packaging/nix/module.nix") ];
  programs.plasma-fusion = { enable = true; src = plasma-fusion-src; };
}
```

Then `sudo nixos-rebuild switch`, and as each user, inside the Plasma session (it takes a backup
first and prints the undo command): `plasma-fusion setup`.

Log out and in once. To update, move `rev` to a newer commit and rebuild; to remove, undo the
per-user step with `plasma-fusion restore`, drop the import and rebuild (or boot the previous
generation).

## Not covered yet

- The boot splash (`plymouth = true`) is built but not tried on a real NixOS boot.
- The login screen: `sddm = true` sets `services.displayManager.sddm.theme = "plasmafusion"` (over
  the plasma6 module's `mkDefault "breeze"`) and the cursors in `settings`; SDDM finds the theme in
  `/run/current-system/sw/share/sddm/themes`, its wallpaper in `/run/current-system/sw/share`.
  Checked by evaluating a system with the flake's nixpkgs (2026-10-21: the generated
  `sddm.conf` has `Current=plasmafusion` and the cursors; without `sddm.enable` the assertion
  stops it), not yet booted. `greeter-apply.sh` refuses to change NixOS (`/etc` is generated); its
  `--check` and `plasma-fusion status` read the module's choice. To undo, drop the option and
  rebuild. plasma-login-manager styling is not covered on NixOS.
