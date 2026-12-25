<!-- SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com> -->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# The full profile

> **User TL;DR — Do you need the Full profile?**
>
> - **Most users should stay on Stock** (the default on every distribution). Every `v0.12.0`
>   productivity tool (Clipboard & Snippets, Launcher 2.0, Quick Settings ergonomics, Quick Look,
>   CopyText Pin/Color/QR/OCR, Snap Layouts, Drag Shelf, Workspace Sets, Scratchpad, Live Chips 2.0,
>   Presentation Privacy Curtain—full-screen, region, and screenshot capture exclusion on Stock;
>   direct single-window PipeWire capture redaction requires Full—v2 profile export/import, and
>   persistent Charge Limits) works on Stock KWin with zero compositor lag.
> - **Opt into Full only if you are on Fedora 44 or Arch Linux and specifically want** compositor-
>   native dynamic tiling (`Master/Stack`, `Dwindle`, `Columns`), native tablet swipe gestures
>   (`plasma-fusion-navigation`, split-pair switcher cards, and `FusionPenFilter`), or bounded
>   `WindowThumbnail` source lifecycle cleanup.
> - **Honest trade-offs:** Full replaces your distribution's stock KWin with the pinned
>   `archledger/kwin` fork whose security updates can lag distro packages by days; on Arch,
>   `[plasma-fusion-full]` sits above `[core]`/`[extra]` in `/etc/pacman.conf` and requires
>   answering **no** if `pacman -Syu` asks to remove `plasma-fusion-full`.
> - **Reversible anytime:** Run `install.sh --full-restore` (from a TTY/SSH on Arch; see
>   [`user/UNINSTALL-AND-RECOVERY.md`](user/UNINSTALL-AND-RECOVERY.md)).

Status: shipped on Fedora 44 (since 0.8.0) and Arch Linux (since 0.10.0), per
[ADR 0001](adr/0001-two-profile-distribution.md), after the verification below. The Debian-family
and NixOS lanes remain packaging scaffolding and do not ship. The stock profile is unchanged by
any of it.

## What the profile is

The `plasma-fusion-full` metapackage pins the eight Plasma Fusion packages together with the
maintained KWin fork (`kwin`, `kwin-common`, `kwin-libs` on Fedora; `kwin-fusion` on Arch) at one
exact set, so a distribution update can never half-upgrade the set. The fork ships in its own
Copr project on Fedora and its own signed pacman repository on Arch; enabling the stock channels
never offers a KWin replacement.

## The pin

The pin lives in the Fedora spec (`%global kwin_full_pin`): unset means the metapackage is not
built; a release pair sets it to the fork tag's exact EVR (for example `6.8.2-3.fc44.pf2`) in
the same release PR that bumps the version, and `packaging/check-version.sh` validates its
shape. Per the 2026-12-14 amendment to [ADR 0001](adr/0001-two-profile-distribution.md), a fork
update moves the pin on both Fedora and Arch once both full-profile lanes (`fulltest.sh` and
`fulltest-arch.sh`) pass and the owner approves (signing the fork tag on the tested commit),
without requiring a full Plasma Fusion release; the pin still never moves silently in place for
users (`install.sh update` upgrades the pinned set in one transaction), and a new Plasma series
still ships with a Plasma Fusion release (`packaging/tested-plasma.txt`). 0.8.0 pinned
`6.8.2-3.fc44.pf5` (fork tag `v6.8.2-pf5`); 0.8.1 pinned `6.8.3-1.fc44.pf1` (fork tag `v6.8.3-pf1`,
the fork's candidate pipeline: KDE's tag plus the fork's commits, archledger/kwin#34); 0.9.0 and
0.10.0 pinned `6.8.4-1.fc44.pf1` (fork tag `v6.8.4-pf1`: KDE's `v6.8.4` and the fork's commits,
the window layout API of archledger/kwin#40-#52 included). Versions 0.11.0, 0.12.0 and 0.13.0
shipped with `6.8.4-3.fc44.pf2` (fork tag `v6.8.4-pf2`). The 0.14.0 pin is
`6.8.4-3.fc44.pf4` (fork tag `v6.8.4-pf4`). The metapackage builds only when three
conditions meet: the full profile's own project builds the spec `--with full`, the target is the
Fedora release the pin carries, and the pin is set — so the stock repository's builds never emit it,
even with the pin present in the spec.

## What is built and what is not

| Piece | State |
|---|---|
| `plasma-fusion-full` subpackage (spec) | built only `--with full`, on the pin's Fedora release, with the pin set; never in the stock repository's builds. A full build compiles the parts against the pinned fork (`kwin-devel = <pin>`, not the newest `kwin-devel`: Fedora's 6.8.3 would win over `6.8.2-3.fc44.pf5`, #191); the decoration's KDecoration3 headers stay Fedora's (`cmake(KDecoration3) >= 6.7`), so its record can name a KDecoration newer than the pin, and `plasma-fusion status` compares it with the installed KDecoration (#194); its `%check` refuses a navigation effect built against another KWin. Its packages' dist tag is `.fc44.full` (`X.Y.Z-1.fc44.full`): they sort above the stock project's builds of the same version, so a switch from the stock profile replaces the eight (#197) |
| The fork's RPMs (from `archledger/kwin` tags, distag `.pfN`) | `packaging/fedora/kwin-fusion.spec` and `build-fork-rpm.sh` on the fork's main branch (archledger/kwin#29, #31: the source package carries the tag's number, as Copr rebuilds it from its spec alone); built in the full Copr project from the signed tags `v6.8.2-pf3`, `pf4` and `pf5`, `v6.8.3-pf1`, `v6.8.4-pf1`, and `v6.8.4-pf2` (each candidate's source package built in the candidates project first) |
| The full Copr project (`archledger/plasma-fusion-full`) | live: the fork's KWin builds and Plasma Fusion's packages built `--with full`; unlisted while the candidates were tested |
| The candidates project (`archledger/plasma-fusion-full-candidates`) | a fork of the full project, unlisted, for test builds only: a new fork tag and each candidate of a full-profile release are built there and tested from there (`fulltest.sh` with `PF_FULL_REPO`, the installer stamped `--full-repo`), so the live project, which has users, never carries a candidate (issue #178; [RELEASING.md](RELEASING.md), steps 1 and 2) |
| `plasma-fusion status`'s profile reporting | implemented (`tools/plasma-fusion`, [`parts/system.md`](parts/system.md)): the profile and the pin from the record the metapackage installs (`share/plasma-fusion/full-profile`), and what the running KWin advertises of the three capabilities; verified on stock, on full and after a restore with the lanes below |
| Installer `--full` / `--full-restore` / `update` | live on Fedora 44 from 0.8.0 and on Arch Linux from 0.10.0 (`scripts/install.sh`): `packaging/release-assets.sh` stamps the pin's Fedora release (`--full-fedora 44`; `PF_FULL_FEDORA` overrides it), the pin (`--full-pin`), which lets `--full`'s plan name the KWin version change against Fedora's (a downgrade while Fedora's KWin is newer, #198), and `--full-arch` by default (`PF_FULL_ARCH`, default `1`; empty or `0` omits it) against the live Arch repository; without `--full`, a fresh install on Fedora 44 from a terminal asks which profile, stock by default (#179) |
| Arch: `kwin-fusion` PKGBUILD | the full repository's recipe, `packaging/arch/kwin-fusion.PKGBUILD`, built by archledger/plasma-fusion-full-arch, not the AUR; shipped since 0.10.0 ("Arch: the full profile's repository", below). Each build stamps it (`packaging/arch/full-repo/stamp.sh`, [`parts/system.md`](parts/system.md)): the fork's commit for a candidate or its signed tag for live, the set's `pkgrel`, every `qt6-*` dependency pinned to the exact Qt it is built with, and its Plasma depends held in the series (`>= X.Y.0`, `< X.Y.80`, read from Arch's sync databases by `pins.sh`). Its depends follow Arch's own `kwin`; it provides, conflicts with and replaces `kwin`; the pf sequence is part of `pkgver` (`6.8.4.pf1`), so a new tag of the same upstream version compares newer (verified with `vercmp`). Checked in a container by `tools/tests/packages/arch-full-stamp.sh` |
| Arch: `plasma-fusion-full` PKGBUILD | the full repository's metapackage, `packaging/arch/plasma-fusion-full.PKGBUILD`, which each build stamps for its set (`stamp.sh full`, [`parts/system.md`](parts/system.md)); shipped since 0.10.0. The exact set, the series pins and the record replace `IgnorePkg` and the install scriptlet that advised it: it depends on the eight Plasma Fusion packages at exactly `pkgver-R` (a full build's `pkgrel` is above 100 and the AUR's stays at or below 99, so no stock build stands in) and on `kwin-fusion` at its exact version; it holds every member of Arch's `plasma` group in the series, by a dependency within `>= X.Y.0` and `< X.Y.80` on those the set depends on or the login check watches, and by a conflict with `>= X.Y.80` for the rest, each with the member's epoch; and it installs the record `share/plasma-fusion/full-profile` (`kwin=`, `tag=`, Fedora's path and keys). Full builds of the eight carry no AUR rebuild hook (`stamp.sh plasma-fusion` drops it): the repository rebuilds the parts. Checked in a container by `tools/tests/packages/arch-full-stamp.sh` |
| Debian-family: `kwin-fusion` control | scaffolded in `packaging/debian/control-fusion` — kwin-fusion/kwin-common-fusion/kwin-libs-fusion (each provides/conflicts/replaces its stock counterpart, kwin included) + plasma-fusion-full (pinning the eight Plasma Fusion packages to a uniform `VERSION-<debian-revision>`, validated by `packaging/check-version.sh`); every Build-Depends name verified to exist in Debian testing |
| NixOS: `kwin-fusion.nix` | scaffolded in `packaging/nix/kwin-fusion.nix` — the fork's KWin derivation from the nixpkgs dependency set; evaluates against the repository's pinned nixpkgs |
| NixOS: `plasma-fusion-full.nix` | scaffolded in `packaging/nix/plasma-fusion-full.nix`: a `symlinkJoin` metapackage whose closure carries the eight Plasma Fusion packages, Breeze (`kdePackages.breeze`), and the pinned KWin, alongside the `systemPackages` list; writes `share/plasma-fusion/full-profile` (`kwin=`, `tag=` from default or overridden `kwinTag`), checked offline by `packaging/nix/test_full_profile.py` |

Each lane's scaffolding is packaging-only: it builds and installs, but the qualification lanes
(install, restore, login check, no crash) per ADR 0001 must pass per lane before it ships.

## Arch: the full profile's repository

On Arch the full profile is a signed pacman repository of its own, built, signed and published by
archledger/plasma-fusion-full-arch from the recipes in `packaging/arch/`; nothing of it goes to the
AUR. Its [README](https://github.com/archledger/plasma-fusion-full-arch#readme) is the reference
for the details; this is the summary. Installer Stage 1 (`install.sh --full`, `install.sh update`,
`plasma-fusion status`), Stage 2 (`install.sh --full-restore` and full-Arch `uninstall` via
`tools/system/arch-full-restore.c`, qualified against real `libalpm` in
`tools/tests/packages/arch-full-restore.sh`), and the on-demand Arch qualification lane
(`fulltest-arch.sh` with `full-lane-tool.py`, [`parts/release-tests.md`](parts/release-tests.md))
are shipped since 0.10.0 (`--full-arch` is stamped by default in `packaging/release-assets.sh`).
For each release, the release candidate passes live Arch VM qualification (`fulltest-arch.sh`) and
the owner promotes the candidate set to live (`gh workflow run watch.yml -R
archledger/plasma-fusion-full-arch -f promote_set=<N>`, [RELEASING.md](RELEASING.md), step 5)
before publishing the GitHub release.

- **Where.** The live repository is `[plasma-fusion-full]` with
  `Server = https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download`,
  listed in `/etc/pacman.conf` as its first repository, above `[core]` and `[extra]`: pacman takes
  a package from the first repository that has its name. Arch's default `SigLevel` requires signed
  packages; the repository's key is in [RELEASING.md](RELEASING.md). `install.sh --full` does all
  of this for the user, where a release offers the full profile on Arch: it first checks the
  system in a scratch pacman root and changes nothing if the set does not fit, then records the
  state for the way back, adds the key (its fingerprint checked) and the section first, and
  installs `plasma-fusion-full` in one `pacman -Syu --noconfirm` that also replaces stock `kwin`
  and the eight ([parts/installer.md](parts/installer.md)). The test lanes use
  `[plasma-fusion-full-candidates]` (sets built against `[extra]` or Arch's testing repositories)
  and `[plasma-fusion-full-beta]` (against `kde-unstable` during a Plasma beta), both at
  `https://github.com/archledger/plasma-fusion-full-arch/releases/download/candidates`.
- **Sets.** A set is one build of the ten packages: `kwin-fusion`, the eight and the
  metapackage, all with the same `pkgrel` R, the build run's number plus 100 (the AUR's stays at
  or below 99). Its manifest `set.json` names the sources, the pins, the built-against records and
  what the set links. A candidates database holds one set at a time, named by
  `current-<database>.json`; every set leaves `set-<R>.json` and `set-<R>.db` there. A live set is
  the release `live-<R>`, and `releases/latest/download/set.json` is live's manifest.
- **Pins.** Each Qt module at exactly the version the set was built with (`kwin-fusion` and the
  compiled packages), the Plasma series over Arch's whole `plasma` group, and the set's own
  packages at exactly `pkgver-R` (the two rows above). The repository pins its own inputs as well,
  the recipes commit and the base image by digest (the README's "Pins").
- **From commits to signed tags.** A candidate is built from commits (the fork's
  `candidate/<X.Y.Z>-pf<N>` branch, a Plasma Fusion commit and the recipes; no tag needed) and
  goes to the candidates repository. It reaches live only by promotion, once the lanes have passed
  and the owner has signed both release tags, the fork's `v<X.Y.Z>-pf<N>` and Plasma Fusion's
  `v<A.B.C>`, on the commits it was built from; a promotion publishes the very packages the lanes
  tested.
- **Approval.** A promotion needs the lanes' `full-profile/arch` (`set=<N>`) and
  `full-profile/fedora` statuses on the set's source commits (the README's "Promoting a candidate"
  says which), each successful and younger than 90 days. Both `fulltest-arch.sh --post-status` and
  `fulltest.sh` (`PF_POST_STATUS=1` with `PF_STATUS_KWIN_COMMIT` and `PF_STATUS_PF_COMMIT`) keep
  GitHub status posting opt-in. On Arch, `full-lane-tool.py` verifies GPG signatures on the
  repository metadata pre-flight, `pacman` enforces package signature policy (`PackageRequired`)
  at install time, and `full-lane-tool.py verify-installed` compares the installed packages'
  recorded `%XDATA%` against the verified manifest before arming `full-profile/arch`; on Fedora,
  `full-lane-tool.py check-fedora-commits` cross-checks installed
  RPM versions (`VERSION`, `PROJECT_VERSION`, and any snapshot `.git<short>` suffix) against GitHub
  before arming `full-profile/fedora`, with full commit provenance relying on operator Copr
  confirmation because Copr RPM headers do not embed full git commit SHAs. The live `set.json`
  carries the statuses that approved it, `approval`. A candidate that has left its
  database still qualifies while its signed record (`artifact-<R>.json`) binds the original artifact
  ID and run attempt, the build's artifact (kept 90 days) is still there and its approvals still
  hold. After the artifact expires, or without a valid binding, it needs a new build and
  qualification.
- **Waiting for `[extra]`.** A candidate built ahead is promoted only once `[extra]` has every
  package it links at the upstream version it was built against, so it waits while, say,
  Frameworks is still in testing. When `[extra]` has passed a linked version, a candidate of the
  same sources is built against `[extra]` and goes through the lane.
- **When Arch moves.**
  - Qt: the complete set is rebuilt from live's own signed tags against the new `[extra]` and
    published without a lane run, the only build that goes straight to live. When a Qt rebuild
    also refreshes a stale built-against record (`record-refreshed-by-qt-rebuild`),
    `fulltest-arch.sh NAME live-check --post-status` verifies the published rebuild on `[extra]`
    and posts `full-profile/arch` (`set=<R>`) on live's `kwin` commit.
  - A Plasma bugfix needs no new KWin (the series pin). A part whose built-against record names a
    changed library (the decoration's KDecoration, `records.tsv`'s `exact` rows) is rebuilt from
    unchanged source through the lane, built ahead against Arch's testing repositories when
    possible. While that rebuild waits, the login check holds the decoration on Aurorae (or
    Breeze) across `plasma-fusion update` as well as login until the full profile's repository
    publishes the rebuilt `plasma-fusion-decoration` and `sudo pacman -Syu` installs it (#305).
  - A new Plasma series is held until a release that passed the lanes supports it.
  - Any other move, a library's new soname among them, is a rebuild through the lane.
- **The lag.** The pins keep out the next series, not the lag within one. The tag-day pipeline
  keeps the lag at one bugfix only while fork updates keep pace with it: when a fork update is
  late, Arch's other Plasma packages can move two or more bugfixes ahead of the fork's KWin within
  the series, and pacman installs them.
- **No AUR hook.** Full builds of the eight carry no AUR rebuild hook: on a full machine the
  repository rebuilds the parts.
- **Provenance.** The inputs are pinned: the base image by digest, the sources by commit for a
  candidate and by the owner's signed tags for a Qt rebuild, and a promotion checks both signed
  tags against the attested commits. The build records a build-provenance attestation for every
  package, and each is verified before the set is signed. It cannot catch a compromised package
  inside Arch's own repositories, which would affect Arch's own builds the same way.
- **Watching.** The watch runs every hour and reports the conditions it finds (failed builds,
  refusals) as `arch-repo` issues in its repository, but not its own failed or missing runs.
  `plasma-watch`'s `arch-repo` job checks it here once a day ([`parts/ci.md`](parts/ci.md)): it
  opens an `arch-repo` issue when the newest successful watch run on `main` is older than 6
  hours, the watch is not active (GitHub disabled it, say) without a maintainer's pause, or its
  state cannot be read. A failed run alone opens nothing while a recent success exists; the
  failed run's log says why it failed.

## Verification before anything ships (ADR 0001)

1. Copr builds the fork tag and the metapackage; their tests and the stock package tests pass in
   the full project. Done for `v6.8.2-pf3`, `pf4` and `pf5` and the candidates of 0.8.0: the
   fork's 27 suites on each tag's line before the tag, and Plasma Fusion's own `%check` in each
   of its Copr builds (the KWin spec has none). The same for `v6.8.3-pf1` and the candidates of
   0.8.1, the fork's CI on the candidate commit before the tag.
2. On Fedora, a virtual-machine lane installs the full profile (plan, packages, lock, setup, login
   check, no crash), exercises both gated features and their fallbacks, then `--full-restore`
   returns the machine to stock KWin with Plasma Fusion still working
   (`tools/tests/release-vm/fulltest.sh`: `fresh`, and `switch` from the stock profile with the
   record's directory root's alone; opt-in `PF_POST_STATUS=1` runs
   `full-lane-tool.py check-fedora-commits` against GitHub `VERSION`, `CMakeLists.txt`, and any
   snapshot `.git<short>` suffix before arming `full-profile/fedora`, relying on the operator's
   Copr commit inputs because Fedora RPM headers lack full `%XDATA%` SHAs). Run on the 0.8.0
   candidates. On Arch,
   `tools/tests/release-vm/fulltest-arch.sh` (`fresh`, `switch`, `update`, and `live-check`) runs
   `full-lane-tool.py verify-candidate` or `verify-live` before VM boot (pinning
   `.github/arch-repo-signing-key.asc` against `docs/RELEASING.md` and verifying signed
   `artifact-<R>.json` or `.db` signatures via `gpgv`), then runs `--full` (or `pty-update`),
   `full-lane-tool.py verify-installed` (all ten packages' signed `%XDATA%`, single transaction,
   `pacman.conf` policy, whole-set Qt pins, `plasma` group bounds/conflicts) before arming opt-in
   `--post-status` (`full-profile/arch`, `description="set=<R>"`), post-relogin `plasma-fusion
   status` and login check, gated features, `update`, and zero crashes. Stage 2 implements
   `--full-restore` and full-Arch `uninstall` via `tools/system/arch-full-restore.c` (qualified
   against real `libalpm` in `tools/tests/packages/arch-full-restore.sh` and wired into
   `fulltest-arch.sh` Step 7; live Arch VM `fresh` and `switch` runs passed end to end on Set 105,
   [`parts/release-tests.md`](parts/release-tests.md)). Each release candidate qualifies in
   `fulltest-arch.sh` (`fresh --set <N> --post-status`, `switch --set <N>`, `update --set <N>`)
   before promotion.
3. The same on the physical test convertible, including a reboot between the profile switches.
   Done on the ThinkPad X13 Yoga with the pf3 candidates: `--full`, a reboot, the checks (37),
   the tiler's matrix, `--full-restore` to the recorded versions, a reboot, the stock checks
   (28), `--full` again, a reboot, the checks (37).
4. `plasma-fusion status` is correct on stock, on full, and after restore (including
   `FULL_ARCH_WARNING` and zero unexpected `note:` lines on Arch). Verified on Fedora and in live
   Arch VM `fresh` and `switch` runs (`parts/release-tests.md`).
5. A security-cadence round: publisher integration → new tag → package rebuild → single-transaction
   update on a full-profile machine. Done on Fedora with the real `v6.8.2-pf4`: a Fedora 44 VM on
   the pf3 candidate ran `install.sh update`, which was one dnf transaction (the KWin packages to
   `pf4`, the metapackage and the six stock-released packages at the time to the pf4 candidate) and
   left the version lock at `pf4`. `tools/tests/release-vm/fulltest.sh NAME update` runs this
   round from the last release's full profile to a candidate's (RELEASING.md, step 2). On Arch,
   `tools/tests/release-vm/fulltest-arch.sh NAME update` covers the same round from live
   `[plasma-fusion-full]` (or `--from-repo` / `--from-set P` before live exists) through
   `full-arch-guest.sh switch-repo` and `pty-update`, and `fulltest-arch.sh NAME live-check`
   verifies published live sets and Qt-rebuild refreshes.
