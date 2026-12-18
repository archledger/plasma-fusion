# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Plasma Fusion for NixOS: the shared part (what tools/build.sh stages: themes, widgets, icons,
# fonts, the setup and login-check tools) and the compiled parts, built from the system's own
# kdePackages. Used by ./module.nix; Plasma 6.7 or later (nixos-unstable while NixOS 26.05 has 6.6).
#   pkgs:    a nixpkgs package set
#   src:     a Plasma Fusion source tree (a pinned fetchGit or fetchFromGitHub, or a checkout)
#   version: the packages' version (default: the tree's VERSION)
{ pkgs, src, version ? pkgs.lib.trim (builtins.readFile "${src}/VERSION") }:
let
  inherit (pkgs) lib stdenv stdenvNoCC kdePackages;
  python = pkgs.python3.withPackages (ps: [ ps.pillow ps.numpy ps.pyside6 ]);
  # What the installed helpers and setup tools run: the standard library, and Pillow for the app icons
  # tool (which draws SVG icons with rsvg-convert, on its PATH, when PySide6 is not there). A minimal
  # NixOS has no python3 at all: setup stopped with "python3 is missing" (release-test VM).
  pythonRuntime = pkgs.python3.withPackages (ps: [ ps.pillow ]);
  # NixOS links environment.systemPackages here; /usr/share and /usr/libexec do not exist.
  sw = "/run/current-system/sw";
  compiled = { pname, version, dir, buildInputs, propagatedBuildInputs ? [ ], cmakeFlags ? [ ], app ? false, postInstall ? "", license ? lib.licenses.gpl2Plus }:
    stdenv.mkDerivation {
      inherit pname version buildInputs propagatedBuildInputs cmakeFlags postInstall;
      src = "${src}/packages/${dir}";
      # The settings module compiles in packages/common/FusionMetrics.qml (found as common/).
      postUnpack = ''
        cp -r ${src}/packages/common "$sourceRoot/common"
        chmod -R u+w "$sourceRoot/common"
      '';
      nativeBuildInputs = [ pkgs.cmake pkgs.ninja pkgs.pkg-config kdePackages.extra-cmake-modules ]
        ++ lib.optionals app [ kdePackages.wrapQtAppsHook ];
      # Plugins loaded by KWin and System Settings: nothing to wrap. A program (Quick Look) gets the
      # Qt plugins and QML modules of its buildInputs through the wrapper.
      dontWrapQtApps = !app;
      meta = {
        homepage = "https://github.com/archledger/plasma-fusion";
        inherit license;
        platforms = lib.platforms.linux;
      };
    };
in
rec {
  plasma-fusion = stdenvNoCC.mkDerivation {
    pname = "plasma-fusion";
    inherit version src;
    nativeBuildInputs = [ python pkgs.gettext pkgs.librsvg kdePackages.qtshadertools kdePackages.qttools kdePackages.qtdeclarative pkgs.libxml2 pkgs.desktop-file-utils pkgs.makeWrapper ];
    # patchShebangs gives the Python scripts of $out (#!/usr/bin/python3) this interpreter.
    buildInputs = [ pythonRuntime ];
    dontConfigure = true;
    # qtshadertools (qsb) brings Qt's setup hook; nothing here is a Qt application to wrap.
    dontWrapQtApps = true;
    buildPhase = ''
      runHook preBuild
      export HOME=$TMPDIR QT_QPA_PLATFORM=offscreen
      export QT_PLUGIN_PATH=${kdePackages.qtbase}/${kdePackages.qtbase.qtPluginPrefix}:${kdePackages.qtsvg}/${kdePackages.qtbase.qtPluginPrefix}
      export QML2_IMPORT_PATH=${lib.makeSearchPathOutput "out" "${kdePackages.qtbase.qtQmlPrefix}" [ kdePackages.qtbase kdePackages.qtdeclarative ]}
      export QML_IMPORT_PATH=$QML2_IMPORT_PATH
      export FONTCONFIG_FILE=${pkgs.makeFontsConf { fontDirectories = [ ]; }}
      patchShebangs tools generators packages
      STAGE=$PWD/_stage bash tools/build.sh
      bash generators/plymouth/build.sh "$PWD/_plymouth/plasma-fusion"
      bash packages/sddm-theme/build.sh "$PWD/_sddm" "${sw}/share/plasma-fusion/backgrounds/dusk-ridge-dark-login.png"
      runHook postBuild
    '';
    # packaging/install-tree.sh, as every channel: the files that name another package's data point
    # into the system profile (${sw}/share: the icon names handed back to Breeze and hicolor, the
    # polkit action the charge limit checks, the on-screen keyboard's desktop file), those that name
    # this package's helpers (polkit's exec.path, the quick settings tile) into $out, and the boot
    # splash is a theme for boot.plymouth.themePackages with its own store path.
    installPhase = ''
      runHook preInstall
      bash packaging/install-tree.sh --stage _stage --plymouth _plymouth/plasma-fusion --sddm "$PWD/_sddm/plasmafusion" \
        --prefix $out --libexecdir $out/libexec --system-share ${sw}/share --plymouth-theme
      runHook postInstall
    '';
    # fixupPhase patches the shebangs of $out (bash and python3 from the store). The helpers then get
    # the programs they run in their PATH: on Fedora those are all in /usr/bin, on NixOS gdbus and
    # rsvg-convert are in no profile by default, and pkexec starts the charge-limit helper with a
    # PATH of /usr/bin and /bin only. The system profile stays last, for programs a user installs
    # (tlp).
    postFixup = ''
      # The command and the tools that run python3 by name find it without a system-wide Python.
      for t in bin/plasma-fusion share/plasma-fusion/tools/device/fusion-config.sh \
          share/plasma-fusion/tools/device/fusion-restore.sh share/plasma-fusion/tools/device/lockscreen-enable.sh; do
        wrapProgram $out/$t --prefix PATH : ${pythonRuntime}/bin
      done
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-powerfx \
        --prefix PATH : ${lib.makeBinPath [ pkgs.glib.bin pkgs.systemd kdePackages.kconfig pkgs.coreutils pkgs.util-linux pkgs.gnused ]} \
        --suffix PATH : ${sw}/bin
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-app-icons \
        --prefix PATH : ${lib.makeBinPath [ pkgs.librsvg pkgs.systemd ]} \
        --suffix PATH : ${sw}/bin
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-charge-limit \
        --prefix PATH : ${lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep pkgs.systemd ]} \
        --suffix PATH : ${sw}/bin
      # The settings writer (docs/parts/config-write.md): kwriteconfig6, then busctl for the change
      # notification; stat, cksum and od to see whether the file changed.
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-config-write \
        --prefix PATH : ${lib.makeBinPath [ kdePackages.kconfig pkgs.systemd pkgs.coreutils ]} \
        --suffix PATH : ${sw}/bin
      # Captive-portal sign-in resolver (docs/parts/portal-login.md): busctl for NetworkManager D-Bus.
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-portal-login \
        --prefix PATH : ${lib.makeBinPath [ pkgs.systemd ]} \
        --suffix PATH : ${sw}/bin
      # Discrete-GPU launcher helper (docs/parts/shell-launcher.md): kstart / switcherooctl from profile.
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-gpu-launch \
        --suffix PATH : ${sw}/bin
      # Named Workspace Sets helper (docs/parts/apppairs.md): busctl for KWin IPC, kstart/kbuildsycoca6 from profile.
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-workspace-set \
        --set PF_WORKSPACE_SET_BIN ${sw}/libexec/plasma-fusion/plasma-fusion-workspace-set \
        --prefix PATH : ${lib.makeBinPath [ pkgs.systemd ]} \
        --suffix PATH : ${sw}/bin
      # Wayland Drag Shelf helper (docs/parts/shell-dragshelf.md): busctl for KDE Connect D-Bus, gio for MIME.
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-dragshelf \
        --prefix PATH : ${lib.makeBinPath [ pkgs.systemd pkgs.glib.bin ]} \
        --suffix PATH : ${sw}/bin
      # Direct V4L2 camera reader detector (docs/parts/shell-livechips.md): pure Python /proc + /sys reader.
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-v4l2-readers \
        --suffix PATH : ${sw}/bin
      # Software camera kill switch helper (docs/parts/shell-quicksettings.md): pw-dump, pw-link, systemctl.
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-camera-kill \
        --prefix PATH : ${lib.makeBinPath [ pkgs.pipewire pkgs.systemd ]} \
        --suffix PATH : ${sw}/bin
      # Presentation Privacy Curtain orchestrator (docs/parts/shell-quicksettings.md): busctl and kreadconfig6/kwriteconfig6.
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-presentation \
        --prefix PATH : ${lib.makeBinPath [ pkgs.systemd kdePackages.kconfig ]} \
        --suffix PATH : ${sw}/bin
      # LibreOffice scale guard (docs/parts/compat.md): python3 parses kscreen-doctor -j; coreutils
      # for readlink, timeout, date and log trimming; kscreen-doctor and libreoffice from profile.
      # Preserve the wrapper's $0 across the shebang exec so ~/.local/bin/soffice still dispatches
      # to soffice instead of seeing .plasma-fusion-libreoffice-wrapped as $0.
      wrapProgram $out/libexec/plasma-fusion/plasma-fusion-libreoffice \
        --run 'export PF_COMPAT_ARGV0="$0"' \
        --prefix PATH : ${lib.makeBinPath [ pythonRuntime pkgs.coreutils ]} \
        --suffix PATH : ${sw}/bin
    '';
    meta = {
      description = "Plasma Fusion: a KDE Plasma 6 desktop (themes, widgets, icons, fonts and setup tools)";
      homepage = "https://github.com/archledger/plasma-fusion";
      license = with lib.licenses; [ gpl2Plus lgpl2Plus cc-by-sa-40 cc0 ofl ];
      platforms = lib.platforms.linux;
    };
  };

  plasma-fusion-decoration = compiled {
    pname = "plasma-fusion-decoration"; inherit version; dir = "decoration-cpp";
    buildInputs = with kdePackages; [ qtbase kdecoration kcoreaddons kconfig kcolorscheme ];
    cmakeFlags = [ "-DBUILD_TESTING=OFF" ];
  };

  plasma-fusion-settings = compiled {
    pname = "plasma-fusion-settings"; inherit version; dir = "kcm-cpp";
    buildInputs = with kdePackages; [ qtbase qtdeclarative kconfig kcoreaddons ki18n kcmutils ];
    cmakeFlags = [ "-DBUILD_TESTING=OFF" ];
    license = with lib.licenses; [ gpl2Plus cc-by-sa-40 ];
  };

  # Quick Look: a program, wrapped with the QML modules its viewers import (the window, PDF pages,
  # sound and video, highlighted text) and the picture formats and thumbnailers it shows.
  plasma-fusion-quicklook = compiled {
    pname = "plasma-fusion-quicklook"; inherit version; dir = "quicklook-cpp"; app = true;
    buildInputs = (with kdePackages; [ qtbase qtdeclarative qtmultimedia qtwebengine qtsvg qtimageformats kio kdbusaddons
      kservice kwindowsystem ki18n kcoreaddons kirigami qqc2-desktop-style syntax-highlighting kimageformats kio-extras ])
      ++ [ pkgs.libarchive ];
    cmakeFlags = [ "-DBUILD_TESTING=OFF" ];
  };

  # Copy text's selection overlay: started by the session bus, it gets its screen pictures from KWin
  # by its desktop file, whose Exec= must be the program KWin finds in /proc/PID/exe. Not wrapped:
  # nixpkgs' KWin unwraps .NAME-wrapped for its Wayland checks only, not for this D-Bus one; the
  # session's Qt plugin and QML paths serve it, as they serve the plugins above. The bus starts it
  # from this output, and it hands the area to the helper beside it: a link to the shared package's.
  plasma-fusion-copytext = compiled {
    pname = "plasma-fusion-copytext"; inherit version; dir = "copytext-cpp";
    buildInputs = (with kdePackages; [ qtbase qtdeclarative kconfig ki18n layer-shell-qt ]) ++ [ pkgs.zxing-cpp ];
    cmakeFlags = [ "-DBUILD_TESTING=OFF" ];
    postInstall = ''
      ln -s ${plasma-fusion}/libexec/plasma-fusion/plasma-fusion-copytext $out/libexec/plasma-fusion/plasma-fusion-copytext
    '';
  };

  plasma-fusion-navigation = compiled {
    pname = "plasma-fusion-navigation"; inherit version; dir = "navigation-cpp";
    buildInputs = (with kdePackages; [ qtbase qtdeclarative kwin kconfigwidgets kglobalaccel ki18n kcoreaddons
      kwindowsystem kpackage plasma-activities ]) ++ [ pkgs.libepoxy pkgs.libdrm pkgs.vulkan-headers ];
    license = with lib.licenses; [ gpl2Plus lgpl2Plus ];
  };

  plasma-fusion-style = compiled {
    pname = "plasma-fusion-style"; inherit version; dir = "style-cpp";
    buildInputs = with kdePackages; [ qtbase kconfig kcolorscheme kwindowsystem ];
    propagatedBuildInputs = [ kdePackages.breeze ];
    cmakeFlags = [ "-DBUILD_TESTING=OFF" ];
  };

  plasma-fusion-launcherentry = compiled {
    pname = "plasma-fusion-launcherentry"; inherit version; dir = "launcherentry-cpp";
    buildInputs = with kdePackages; [ qtbase qtdeclarative ];
    cmakeFlags = [ "-DBUILD_TESTING=OFF" ];
  };
}
