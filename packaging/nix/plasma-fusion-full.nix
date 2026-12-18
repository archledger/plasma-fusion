# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The Plasma Fusion full profile for NixOS: the seven packages with the fork's KWin pinned.
# Used by ./module.nix's full-profile option. The fork replaces the stock kdePackages.kwin
# for this system only (Nix's purity makes the pin natural — the stock packages are untouched).
#
#   pkgs:         a nixpkgs package set
#   plasmaFusion: the plasma-fusion flake's packages (plasma-fusion, -decoration, etc.)
#   kwinFusion:   the fork's KWin derivation (from ./kwin-fusion.nix)
#   kwinTag:      optional fork tag (defaults to "v${kwinFusion.version}")
{ pkgs, plasmaFusion, kwinFusion, kwinTag ? "v${pkgs.lib.removePrefix "v" kwinFusion.version}" }:

let
  inherit (pkgs) lib kdePackages;

  # The profile's packages: the eight Plasma Fusion packages, Breeze, and the fork's KWin.
  packages = [
    plasmaFusion.plasma-fusion
    plasmaFusion.plasma-fusion-decoration
    plasmaFusion.plasma-fusion-settings
    plasmaFusion.plasma-fusion-navigation
    plasmaFusion.plasma-fusion-quicklook
    plasmaFusion.plasma-fusion-copytext
    plasmaFusion.plasma-fusion-style
    plasmaFusion.plasma-fusion-launcherentry
    kdePackages.breeze
    kwinFusion
  ];

  # The metapackage: its output links every package of the profile, so its closure is the
  # profile — installing it installs the set, and the module links this one path.
  plasma-fusion-full = pkgs.symlinkJoin {
    name = "plasma-fusion-full-${plasmaFusion.plasma-fusion.version}";
    paths = packages;
    postBuild = ''
      mkdir -p "$out/share/plasma-fusion"
      cat > "$out/share/plasma-fusion/full-profile" <<EOF
      kwin=${kwinFusion.version}
      tag=${kwinTag}
      EOF
    '';
    meta = {
      description = "The Plasma Fusion full profile: the desktop with the pinned KWin fork";
      homepage = "https://github.com/archledger/plasma-fusion";
      license = lib.licenses.gpl2Plus;
      platforms = lib.platforms.linux;
    };
  };
in
{
  inherit plasma-fusion-full;

  # What the module links into environment.systemPackages when the full profile is enabled:
  # the metapackage alone (its closure carries the whole set).
  systemPackages = [ plasma-fusion-full ];
}
