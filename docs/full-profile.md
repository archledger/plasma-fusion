<!-- SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com> -->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# The full profile

Status: ships with 0.8.0 on Fedora 44, per [ADR 0001](adr/0001-two-profile-distribution.md),
after the verification below. The other lanes are packaging scaffolding and do not ship. The
stock profile is unchanged by any of it.

## What the profile is

The `plasma-fusion-full` metapackage pins the seven Plasma Fusion packages together with the
maintained KWin fork (`kwin`, `kwin-common`, `kwin-libs`) at one exact EVR (the pin), so a
distribution update can never half-upgrade the set. The fork ships in its own Copr project;
enabling the stock repository never offers a KWin replacement.

## The pin

The pin lives in the Fedora spec (`%global kwin_full_pin`): unset means the metapackage is not
built; a release pair sets it to the fork tag's exact EVR (for example `6.8.2-3.fc44.pf2`) in
the same release PR that bumps the version, and `packaging/check-version.sh` validates its
shape. The pin moves only through a release, never in place. 0.8.0 pinned `6.8.2-3.fc44.pf5`
(fork tag `v6.8.2-pf5`); 0.8.1 pinned `6.8.3-1.fc44.pf1` (fork tag `v6.8.3-pf1`, the fork's
candidate pipeline: KDE's tag plus the fork's commits, archledger/kwin#34); 0.9.0 pins
`6.8.4-1.fc44.pf1` (fork tag `v6.8.4-pf1`: KDE's `v6.8.4` and the fork's commits, the window
layout API of archledger/kwin#40-#52 included). The metapackage
builds only when three conditions meet: the full profile's own project builds the spec `--with
full`, the target is the Fedora release the pin carries, and the pin is set — so the stock
repository's builds never emit it, even with the pin present in the spec.

## What is built and what is not

| Piece | State |
|---|---|
| `plasma-fusion-full` subpackage (spec) | built only `--with full`, on the pin's Fedora release, with the pin set; never in the stock repository's builds. A full build compiles the parts against the pinned fork (`kwin-devel = <pin>`, not the newest `kwin-devel`: Fedora's 6.8.3 would win over `6.8.2-3.fc44.pf5`, #191); the decoration's KDecoration3 headers stay Fedora's (`cmake(KDecoration3) >= 6.7`), so its record can name a KDecoration newer than the pin, and `plasma-fusion status` compares it with the installed KDecoration (#194); its `%check` refuses a navigation effect built against another KWin. Its packages' dist tag is `.fc44.full` (`X.Y.Z-1.fc44.full`): they sort above the stock project's builds of the same version, so a switch from the stock profile replaces the seven (#197) |
| The fork's RPMs (from `archledger/kwin` tags, distag `.pfN`) | `packaging/fedora/kwin-fusion.spec` and `build-fork-rpm.sh` on the fork's main branch (archledger/kwin#29, #31: the source package carries the tag's number, as Copr rebuilds it from its spec alone); built in the full Copr project from the signed tags `v6.8.2-pf3`, `pf4` and `pf5`, and `v6.8.3-pf1` (its candidate's own source package, built in the candidates project first) |
| The full Copr project (`archledger/plasma-fusion-full`) | live: the fork's KWin builds and Plasma Fusion's packages built `--with full`; unlisted while the candidates were tested |
| The candidates project (`archledger/plasma-fusion-full-candidates`) | a fork of the full project, unlisted, for test builds only: a new fork tag and each candidate of a full-profile release are built there and tested from there (`fulltest.sh` with `PF_FULL_REPO`, the installer stamped `--full-repo`), so the live project, which has users, never carries a candidate (issue #178; [RELEASING.md](RELEASING.md), steps 1 and 2) |
| `plasma-fusion status`'s profile reporting | implemented (`tools/plasma-fusion`, [`parts/system.md`](parts/system.md)): the profile and the pin from the record the metapackage installs (`share/plasma-fusion/full-profile`), and what the running KWin advertises of the three capabilities; verified on stock, on full and after a restore with the lanes below |
| Installer `--full` / `--full-restore` / `update` | live from 0.8.0 (`scripts/install.sh`): `packaging/release-assets.sh` stamps the pin's Fedora release (`--full-fedora 44`; `PF_FULL_FEDORA` overrides it) and the pin (`--full-pin`), which lets `--full`'s plan name the KWin version change against Fedora's (a downgrade while Fedora's KWin is newer, #198); without `--full`, a fresh install there from a terminal asks which profile, stock by default (#179) |
| Arch: `kwin-fusion` PKGBUILD | the full repository's recipe, `packaging/arch/kwin-fusion.PKGBUILD`, built by archledger/plasma-fusion-full-arch, not the AUR; that repository is being set up and no set is built or published yet. Each build stamps it (`packaging/arch/full-repo/stamp.sh`, [`parts/system.md`](parts/system.md)): the fork's commit for a candidate or its signed tag for live, the set's `pkgrel`, every `qt6-*` dependency pinned to the exact Qt it is built with, and its Plasma depends held in the series (`>= X.Y.0`, `< X.Y.80`, read from Arch's sync databases by `pins.sh`). Its depends follow Arch's own `kwin`; it provides, conflicts with and replaces `kwin`; the pf sequence is part of `pkgver` (`6.8.4.pf1`), so a new tag of the same upstream version compares newer (verified with `vercmp`). Checked in a container by `tools/tests/packages/arch-full-stamp.sh` |
| Arch: `plasma-fusion-full` PKGBUILD | the full repository's metapackage, `packaging/arch/plasma-fusion-full.PKGBUILD`, which each build stamps for its set (`stamp.sh full`, [`parts/system.md`](parts/system.md)); no set is built or published yet. The exact set, the series pins and the record replace `IgnorePkg` and the install scriptlet that advised it: it depends on the seven Plasma Fusion packages at exactly `pkgver-R` (a full build's `pkgrel` is above 100 and the AUR's stays at or below 99, so no stock build stands in) and on `kwin-fusion` at its exact version; it holds every member of Arch's `plasma` group in the series, by a dependency within `>= X.Y.0` and `< X.Y.80` on those the set depends on or the login check watches, and by a conflict with `>= X.Y.80` for the rest, each with the member's epoch; and it installs the record `share/plasma-fusion/full-profile` (`kwin=`, `tag=`, Fedora's path and keys). Full builds of the seven carry no AUR rebuild hook (`stamp.sh plasma-fusion` drops it): the repository rebuilds the parts. Checked in a container by `tools/tests/packages/arch-full-stamp.sh` |
| Debian-family: `kwin-fusion` control | scaffolded in `packaging/debian/control-fusion` — kwin-fusion/kwin-common-fusion/kwin-libs-fusion (each provides/conflicts/replaces its stock counterpart, kwin included) + plasma-fusion-full; every Build-Depends name verified to exist in Debian testing |
| NixOS: `kwin-fusion.nix` | scaffolded in `packaging/nix/kwin-fusion.nix` — the fork's KWin derivation from the nixpkgs dependency set; evaluates against the repository's pinned nixpkgs |
| NixOS: `plasma-fusion-full.nix` | scaffolded in `packaging/nix/plasma-fusion-full.nix`: a `symlinkJoin` metapackage whose closure carries the seven Plasma Fusion packages, Breeze (`kdePackages.breeze`), and the pinned KWin, alongside the `systemPackages` list |

Each lane's scaffolding is packaging-only: it builds and installs, but the qualification lanes
(install, restore, login check, no crash) per ADR 0001 must pass per lane before it ships.

## Verification before anything ships (ADR 0001)

1. Copr builds the fork tag and the metapackage; their tests and the stock package tests pass in
   the full project. Done for `v6.8.2-pf3`, `pf4` and `pf5` and the candidates of 0.8.0: the
   fork's 27 suites on each tag's line before the tag, and Plasma Fusion's own `%check` in each
   of its Copr builds (the KWin spec has none). The same for `v6.8.3-pf1` and the candidates of
   0.8.1, the fork's CI on the candidate commit before the tag.
2. A Fedora virtual-machine lane installs the full profile (plan, packages, lock, setup, login
   check, no crash), exercises both gated features and their fallbacks, then `--full-restore`
   returns the machine to stock KWin with Plasma Fusion still working
   (`tools/tests/release-vm/fulltest.sh`: `fresh`, and `switch` from the stock profile with the
   record's directory root's alone). Run on the 0.8.0 candidates.
3. The same on the physical test convertible, including a reboot between the profile switches.
   Done on the ThinkPad X13 Yoga with the pf3 candidates: `--full`, a reboot, the checks (37),
   the tiler's matrix, `--full-restore` to the recorded versions, a reboot, the stock checks
   (28), `--full` again, a reboot, the checks (37).
4. `plasma-fusion status` is correct on stock, on full, and after restore. Done in both lanes.
5. A security-cadence round: publisher integration → new tag → Copr rebuild → one `dnf update`
   transaction on a full-profile machine. Done with the real `v6.8.2-pf4`: a Fedora 44 VM on the
   pf3 candidate ran `install.sh update`, which was one dnf transaction (the KWin packages to
   `pf4`, the metapackage and the six stock-released packages at the time to the pf4 candidate) and left the version lock at
   `pf4`. `tools/tests/release-vm/fulltest.sh NAME update` runs this round from the last
   release's full profile to a candidate's (RELEASING.md, step 2).
