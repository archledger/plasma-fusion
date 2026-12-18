# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# NixOS module for Plasma Fusion (docs/parts/nixos.md).
#
#   imports = [ "${plasma-fusion-src}/packaging/nix/module.nix" ];
#   programs.plasma-fusion = { enable = true; src = plasma-fusion-src; };
#
# It installs the shared part and, on Plasma 6.7 or later, the compiled parts, all built from
# the system's own kdePackages, so every nixos-rebuild builds them against the KWin it ships (a
# failed build stops the rebuild before anything changes). Each user then runs the per-user step
# inside the Plasma session: /run/current-system/sw/share/plasma-fusion/tools/device/fusion-config.sh
{ config, lib, pkgs, ... }:
let
  cfg = config.programs.plasma-fusion;
  pf = import ./plasma-fusion.nix { inherit pkgs; inherit (cfg) src; };
  plasma67 = lib.versionAtLeast pkgs.kdePackages.kwin.version "6.7";
in
{
  options.programs.plasma-fusion = {
    enable = lib.mkEnableOption "Plasma Fusion (themes, widgets, icons, fonts and setup tools)";
    src = lib.mkOption {
      type = lib.types.path;
      description = "Plasma Fusion source tree: a pinned fetchGit or fetchFromGitHub, or a local checkout.";
    };
    compiledParts = lib.mkOption {
      type = lib.types.bool;
      default = plasma67;
      defaultText = lib.literalExpression ''lib.versionAtLeast pkgs.kdePackages.kwin.version "6.7"'';
      description = "Window decoration, settings module and tablet navigation effect (need Plasma 6.7 or later).";
    };
    plymouth = lib.mkEnableOption "the Plasma Fusion boot splash (replaces tools/system/plymouth-install.sh)";
    sddm = lib.mkEnableOption "the Plasma Fusion SDDM login screen (greeter-apply.sh on other systems)";
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      assertions = [
        {
          assertion = config.services.desktopManager.plasma6.enable;
          message = "programs.plasma-fusion needs services.desktopManager.plasma6.enable";
        }
        {
          assertion = plasma67;
          message = "Plasma Fusion needs Plasma 6.7 or later; this nixpkgs has ${pkgs.kdePackages.kwin.version} (use nixos-unstable until a NixOS release has 6.7)";
        }
      ];
      # share/ and libexec/ are linked into /run/current-system/sw (the plasma6 module links them);
      # the Qt plugin and QML directories are on the session's plugin and import paths.
      # The login check's notification and fusion-config.sh run in the user's session with its PATH:
      # notify-send and gdbus as on Fedora, where they are part of every Plasma install.
      # GTK 3/4 sync (kde-gtk-config) and the Breeze GTK base for plasma-fusion.css (breeze-gtk) are
      # also kept present here alongside plasma6's own package set; Qt 5 fallback follows NixOS's
      # services.desktopManager.plasma6.enableQt5Integration option (enabled by default).
      environment.systemPackages = [
        pf.plasma-fusion
        pkgs.libnotify
        pkgs.glib.bin
        pkgs.kdePackages.kde-gtk-config
        pkgs.kdePackages.breeze-gtk
      ]
        ++ lib.optionals cfg.compiledParts [ pf.plasma-fusion-decoration pf.plasma-fusion-settings pf.plasma-fusion-navigation
          pf.plasma-fusion-quicklook pf.plasma-fusion-copytext pf.plasma-fusion-style pf.plasma-fusion-launcherentry ];
      # Ensure the GTK portal backend is registered alongside xdg-desktop-portal-kde so
      # org.freedesktop.appearance contrast (High Contrast) resolves for GTK and browsers.
      xdg.portal.extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      # Copy text's overlay is started by the session bus: its D-Bus service file.
      services.dbus.packages = lib.optionals cfg.compiledParts [ pf.plasma-fusion-copytext ];
      # Restore the persisted battery charge limit at boot (udev -> static unit) and on resume.
      systemd.packages = [ pf.plasma-fusion ];
      services.udev.packages = [ pf.plasma-fusion ];
      powerManagement.resumeCommands = ''
        if [ -f /var/lib/plasma-fusion/charge-limit.conf ]; then
          ${pf.plasma-fusion}/libexec/plasma-fusion/plasma-fusion-charge-limit apply
        fi
      '';
      environment.pathsToLink = [ "/libexec/plasma-fusion" ];
      # Manrope and Space Grotesk for every user (fontconfig reads fonts.packages).
      fonts.packages = [ pf.plasma-fusion ];
    }
    (lib.mkIf cfg.plymouth {
      boot.plymouth = {
        enable = true;
        theme = "plasma-fusion";
        themePackages = [ pf.plasma-fusion ];
      };
    })
    # SDDM reads the theme from /run/current-system/sw/share/sddm/themes (the sddm module links
    # share/sddm; the package is in systemPackages above). The plasma6 module's theme is a mkDefault,
    # so this definition wins; the cursors are the ones greeter-apply.sh chooses elsewhere.
    (lib.mkIf cfg.sddm {
      assertions = [
        {
          assertion = config.services.displayManager.sddm.enable;
          message = "programs.plasma-fusion.sddm needs services.displayManager.sddm.enable";
        }
      ];
      services.displayManager.sddm = {
        theme = "plasmafusion";
        settings.Theme.CursorTheme = "PlasmaFusion-cursors";
      };
    })
  ]);
}
