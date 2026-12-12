<!-- SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com> -->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# Check the tablet navigation build before loading it

After a KWin package update, applying Plasma Fusion settings can enable an old navigation
effect. Its QML imports the native library before that library can check the running KWin.
On a system with the wrong build, keep KWin's own edges. Restore the effect when a matching
build is installed and the system is tested, unless the user changed their choice.

## Approaches

Rebuild advice alone arrives too late to protect the import. Requiring patch equality for
the decoration too would turn off a working plugin: it uses the public KDecoration interface
and drew windows across the observed 6.8.2 to 6.8.3 update. Keep its rebuild advice and
the full repository's rebuild policy. Check navigation separately because it links KWin
internals. Keep the native version and capability checks as well.

## Behaviour

- Login and setup use one gate decision. For an installed effect require a single plain
  `kwin=` value in the system navigation build record equal to the installed upstream KWin
  version. Unknown, mixed or malformed evidence cannot permit a load. Do not add a Qt
  equality rule or another package query at login.
- Recognize Arch's `kwin-fusion` provider, strip its valid fork suffix for the upstream
  comparison and refresh old pacman caches. Preserve the package pin and the series checks.
- Save a hold before switching off a managed key. Explain what needs rebuilding without
  disturbing other holds, an intentionally disabled effect or a system without the package.
- Setup must wait for the gate before enabling the effect. Explicitly load it only when
  the running compositor also reports that version. A different or unknown running version
  defers the load to a fresh login. A login check cannot unload code already mapped or
  prevent a manual load.
- Exercise upgrade and restoration offline. After a restore to a different KWin, require
  navigation alone held and the effect unloaded. With the same version retain the stock
  capability fallback and the existing fork gesture checks.
