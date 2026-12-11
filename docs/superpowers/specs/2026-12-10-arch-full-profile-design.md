<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# The full profile on Arch, and a KWin fork that keeps pace with KDE

Status: approved by the owner on 2026-12-10, open to revision if a better path is found; with the
owner's answers to its questions. Nothing here is built yet.

## Intent

The full profile (ADR 0001: Plasma Fusion with the pinned KWin fork, `docs/full-profile.md`) runs
on Fedora 44 only. The owner chose Arch as the next system for it, and asked that the fork be ready
when KDE releases, not days after.

On Arch, lateness is not a cosmetic delay. Arch ships each Plasma release within days and does not
support holding one package back (a partial upgrade). KWin is coupled to the rest of Plasma and to
Qt: Arch's `libkwin.so.6` uses 27 `Qt_6_PRIVATE_API` symbols, and Arch rebuilds `kwin` for every Qt
update (its packaging history: `6.7.5-2` and `6.7.5-3` for Qt 6.12 and 6.12.0, `6.8.3-3` for Qt
6.12.1). A fork that lags leaves the user either on a KWin older than the rest of Plasma or unable
to update.

## Goals

1. **Bugfix releases:** a fork candidate for KDE's tag exists and passes fork CI and the Arch and
   Fedora full-profile lanes on the day KDE tags it, and is published as a fork update (D) as soon
   as Arch's Plasma for that version reaches `[extra]`; until then users keep updating with our KWin
   one bugfix behind (owner's decision 1). For 6.8.4 that window was about 3 to 5 days (KDE's
   tag 2026-12-01 08:40Z; Arch's `kwin 6.8.4-1` built 2026-12-04, its `[extra]` entry updated
   2026-12-06); the fork came 2026-12-07.
2. **Feature releases (6.9 first):** the fork is on KDE's `Plasma/6.9` branch from Beta 1, the
   Arch full-profile lane is green against Arch's `kde-unstable` during the beta weeks, and the
   release is ready on KDE's tarball day (6.9.0: Thursday 2027-02-18, public Tuesday 2027-02-23).
3. **Arch users** install with `install.sh --full`, update with `pacman -Syu` from a signed,
   ready-built repository, and return to stock KWin with `install.sh --full-restore`.
4. **A Qt update on Arch never runs a fork KWin built for another Qt:** the matching rebuild is
   published, or pacman refuses the Qt update cleanly until it is. Within a Plasma series our KWin
   trails Arch's Plasma by at most one bugfix while fork updates keep to the tag-day pipeline, as
   on Fedora (the pin itself does not bound the lag); a new series is held until our release for
   it is published.

## Non-goals

- The full profile on Debian, Ubuntu, KDE neon or NixOS (ADR 0001: each a later, separately tested
  decision).
- The AUR as a supported channel for the fork. The PKGBUILDs stay in the repository; the AUR can be
  a secondary, build-it-yourself route later.
- Submitting the fork's patches to KDE (ADR 0001: the project does not submit further upstream
  KWin patches).
- Changing Fedora's channel (Copr), except where the tracking automation is shared.

## Anti-goals (a failure even if it technically works)

- Holding `kwin` alone with `IgnorePkg` (the current scaffolding's plan): that is a partial
  upgrade.
- Publishing new fork source that has not passed the Arch and Fedora full-profile lanes and the
  owner's approval. (Rebuilds of already-published source after a Qt update are exempt, owner's
  decision 2.)
- A stock user receiving the fork: the full repository stays separate from anything stock users
  enable (ADR 0001).
- The owner's release key in CI. Only the repository's own signing key is stored there (owner's
  decision 3).

## Facts this design rests on (checked 2026-12-10)

- **KDE's schedule** (community.kde.org/Schedules/Plasma_6, revision 108424): 6.8.5 on
  2027-01-05; 6.9 soft freeze 2027-01-05; Beta 1 2027-01-19, when `Plasma/6.9` is branched; Beta 2
  2027-02-02; 6.9.0 tarball 2027-02-18, release 2027-02-23; 6.9.1 03-02, 6.9.2 03-09; 6.8.6 on
  03-16 is the last 6.8. Bugfix tags are published on Tuesdays; a feature release is tagged on the
  Thursday 5 days before its public release. Plasma 6.9 needs Qt 6.12 and KDE Frameworks 6.34.
- **Arch:** `kde-unstable` carries KDE's betas and release candidates (Arch wiki, Official
  repositories). Arch's `kwin` gets distribution backports between KDE releases (`6.8.1-2`,
  `6.8.2-2`, `6.8.3-2`); most come from KDE's release branch, which the fork tracks.
- **openSUSE Build Service (OBS), considered and dropped:** its `Arch:Extra` project follows
  Arch's `[extra]` from a mirror, so it can build only after Arch has moved, never ahead. And
  openSUSE's identity service has moved to SUSE ID (id.opensuse.org now redirects there): the
  owner's new SUSE ID account was refused by build.opensuse.org's login, as username and as
  e-mail address.
- **The fork's automation today** (`archledger/kwin`): `fork-ci` (push, pull request, Mondays),
  `port-preview` (Tuesdays: `port/6.9`, the fork rebased onto KDE master), `upstream-preview`
  (daily, advisory: merges KDE master into the fork; failing since 2026-12-07 on a merge conflict
  that the port branch absorbs weekly). The stable branch is merged by hand-made pull requests
  (kwin#55). Fork CI already builds and tests on Arch, Fedora 44 and 45, KDE neon and NixOS.
- **Existing scaffolding in this repository:** `packaging/arch/kwin-fusion.PKGBUILD` (provides and
  conflicts `kwin`, `pkgver` `6.8.2.pf3`), `packaging/arch/plasma-fusion-full.PKGBUILD` (stale:
  0.7.0 and fork `6.8.2.pf3`, `IgnorePkg` guidance). The release VM tests provision Arch for the
  stock AUR lanes (`prov-arch.sh`); `fulltest.sh` and `install.sh --full` are Fedora only.

## Approaches considered

**Keeping pace with KDE**

| Approach | Trade-off | Decision |
|---|---|---|
| Continuous tracking: merge KDE's release branch daily, rebase onto KDE's tag the day it appears, follow the next series from Beta 1 | more automation and CI time; ready before Arch | **chosen by the owner** |
| React at tag time: today's periodic syncs, release run started when KDE tags | cheaper; still 1 to 3 days behind Arch, so Arch users are held back each release | rejected |

**How Arch users get the fork**

| Approach | Trade-off | Decision |
|---|---|---|
| AUR (built on the user's machine) | no hosting; but each Qt update can leave a KWin that does not start until the user rebuilds by hand, about 20+ minutes each time, and AUR helpers do not notice | rejected as the supported channel |
| Ready-built repository on OBS | hosted builds and signing, like Copr; but builds only after Arch moves, and the owner's new account could not sign in | dropped |
| Ready-built repository from GitHub Actions | full control; builds ahead against Arch's testing and `kde-unstable` repositories, so packages are ready when Arch moves; we host it and hold a signing key | **chosen by the owner** |
| Chaotic-AUR or another third-party builder | no work; not under the project's control | rejected |

## Design

### A. Tracking KDE (in `archledger/kwin`)

1. **Daily stable sync.** A scheduled workflow merges KDE's current release branch (`Plasma/6.8`,
   then `Plasma/6.9` once 6.9.0 is out) into a branch `candidate/next` and runs fork CI on it.
   Green: it opens or updates one pull request into `plasma-fusion`. Red or conflicting: it opens or
   updates one issue with the failing job or the conflicting files. This replaces the hand-made
   sync pull requests.
2. **Tag day.** A scheduled check of KDE's tags (`invent.kde.org` API, `plasma/kwin`) starts, for a
   new `v6.X.Y`, the existing candidate pipeline: `candidate/6.X.Y-pf1` is the fork rebased onto the
   exact tag, then fork CI, then candidate builds (Copr candidates project, the Arch candidates
   repository), then the Fedora and Arch full-profile lanes. Candidates build from the candidate
   branch's commit, which needs no tag. The release itself stays a human step: once the lanes pass,
   the owner signs the release tag on that same commit and approves. Only code under the owner's
   signed tags reaches the live repositories: a promotion publishes the very packages the lanes
   tested, after checking that the signed tags point at the commits they were built from, and a
   build that goes straight to live (a Qt rebuild) builds from the signed tags (the recipe checks
   their signatures).
3. **The next series.** Whenever `upstream-preview` turns red, the port branch is refreshed within
   days, not weekly. At Beta 1 the port branch moves onto KDE's new release branch, and its
   candidate builds go to the Arch candidates repository against `kde-unstable` (and Fedora's
   testing equivalent where one exists).

### B. The Arch repository (built by GitHub Actions)

- **Two repositories,** as on Copr (issue #178): a live one for users and a candidates one for test
  builds. Both are signed pacman repositories published from GitHub Actions; where they are hosted
  (release assets or Pages) is left to the builder, behind one stable `Server` URL each.
- **Builds** run in the Arch container image fork CI already uses: against `[extra]` for the live
  repository, and against Arch's testing repositories (`[extra-testing]`, and `kde-unstable`
  during a beta) for candidates, so they exist before Arch moves.
- **Packages:** `kwin-fusion` from the fork (a candidate from its commit, a Qt rebuild from the
  owner's signed tag; see Tag day); the seven `plasma-fusion` packages built against `kwin-fusion`
  (the compiled parts link the fork, as the Fedora full build does with `--with full`); the
  `plasma-fusion-full` metapackage.
- **Telling full builds from stock ones:** the seven packages have the same names as the stock AUR
  packages, so a stock build of the same `pkgver` would satisfy a plain dependency. The full
  repository's builds therefore carry a `pkgrel` the AUR never uses, and `plasma-fusion-full`
  depends on each of them at that exact `pkgver-pkgrel` (the scheme is left to the builder, checked
  with `vercmp`); `install.sh --full` replaces any installed stock build.
- **Publishing when Arch moves:** a scheduled job compares Arch's `[extra]` with the Qt and Plasma
  our live packages were built against. A candidate built ahead is promoted only once `[extra]` has
  every package it links at the version it was built against (the build records them); while
  `[extra]` differs, say with Frameworks still in testing, it waits, and a candidate built against
  `[extra]` goes through the lane instead. When Arch moves Qt, it publishes the matching candidate
  if one passed the Arch lane, else it rebuilds the live set's own source (the signed tags it was
  built from, never a candidate that has not passed) against the new `[extra]` (a higher `pkgrel`)
  and publishes that without a lane run, always as the complete set (`kwin-fusion`, the seven
  packages and the metapackage pinning their new releases), since a partial set cannot install: this
  exemption covers Qt moves only (owner's decision 2). A Plasma bugfix within the series needs no
  new KWin (the series pin), but parts whose built-against record names a changed Plasma library
  (the decoration's KDecoration) need a rebuild of unchanged source: like any rebuild other than
  Qt's, it goes through the Arch lane first, as a candidate built ahead against Arch's testing
  repositories so it is ready when Arch moves. Until it is published, the login check keeps the
  decoration off only while the new versions are not yet recorded as tested; it does not read the
  decoration's build record (#305), the same for stock users.
  A new Plasma series waits for a release that passed the lanes, and a library's new soname is
  another rebuild through the lane.
- **Pins instead of `IgnorePkg`:**
  - `kwin-fusion` depends on the exact Qt version it was built with (any Arch `pkgrel`) for every
    Qt module it depends on: those Arch's own `kwin` lists (for `kwin 6.8.4-1`: `qt6-5compat`,
    `qt6-base`, `qt6-declarative`, `qt6-svg` and `qt6-tools`; Arch moves them together), and any
    other Qt package whose libraries KWin links, which a build check compares with the pins
    (checked 2026-12-10 over every file of Arch's `kwin 6.8.4-1`: its Qt libraries come from
    `qt6-base`, `qt6-declarative`, `qt6-svg` and, for one configuration plugin's
    `libQt6UiTools`, `qt6-tools`; `libQt6WaylandClient` is part of `qt6-base` 6.12), because KWin
    uses Qt's private interfaces. The compiled Plasma Fusion packages pin their own Qt
    modules the same way.
  - The Plasma series is pinned (for 6.8: `>= 6.8.0` and `< 6.8.80`; KDE numbers the next series'
    pre-releases from x.y.80, so 6.9's betas, 6.8.90 and 6.8.91, stay out): `kwin-fusion` with
    versioned dependencies on the Plasma packages KWin is built against, and `plasma-fusion-full`
    holding every installed package of Arch's `plasma` group at the series: those the set
    depends on or the login check watches (`plasma-workspace`, which itself depends on `kwin`, so
    `kwin-fusion` cannot; `plasma-desktop`, `aurorae`, `plasma5support`, `kdecoration` and the
    rest) through versioned dependencies, and any other installed one through a versioned
    conflict, which does not install it (the builder tests pacman's handling). The group's
    members are read from Arch at build time, so no part of Plasma moves to the next series ahead
    of the rest. Arch's
    bugfix releases install alongside our KWin and only a new series waits for our release
    (owner's decision 1). The pin does not bound the lag within the series: if a fork update is
    late and Arch moves two bugfixes ahead, pacman installs that too. The tag-day pipeline (A)
    keeps the lag at one bugfix; a bound would hold users' updates, and decision 1 chose
    updating over holding.
- **Signing:** a key made only for this repository, stored as an encrypted GitHub Actions secret
  (never the owner's release key; revocable and replaceable). The Copr API token for unattended
  candidate builds is stored the same way (owner's decision 3).
  - The secrets are never available where source is built or package scripts run. Build jobs have
    no secrets and hand their packages over as artifacts; a separate publish job, limited to the
    workflow repository's protected `main` through a GitHub environment (a fork candidate's
    commit is an input of that run, not the branch it runs from; candidates go only to the
    candidates repository, and only a promotion under the owner's signed tags reaches live),
    checks the artifacts (names, versions, the
    commit they came from) and only then signs and publishes them.
  - Provenance: the build's inputs are pinned (the container image by digest, the source by commit,
    the fork and Plasma Fusion by their commits for a candidate and by their signed tags for a Qt
    rebuild; a candidate reaches live only by promotion, which checks the owner's signed tags, the
    fork's and Plasma Fusion's, against the attested commits), and the build job records a GitHub
    build-provenance attestation for each package. The publish job accepts packages only from its
    own workflow run's build job and verifies each attestation (the package's digest, the workflow
    and the commit) before signing. This proves which pinned build produced a package; it cannot
    catch a compromised package inside Arch's own repositories, which would affect Arch's own builds
    the same way.
  - The installer carries the armored public key in the repository (as it does
    `.github/release-signing-key.asc`), checks its fingerprint, adds it with `pacman-key --add`
    and locally signs it (`pacman-key --lsign-key`); a fingerprint alone is not key material.

### C. Installer and status

- **`install.sh --full` on Arch:** checks that the system is Arch and that its Plasma matches the
  pinned release; adds the repository section to `/etc/pacman.conf` with the key; installs
  `plasma-fusion-full`, which replaces `kwin` (conflicts and provides) and the stock
  `plasma-fusion` packages; records the stock KWin for the restore.
- **`install.sh --full-restore` on Arch:** first builds stock Plasma Fusion from the AUR; only then
  removes the repository and the key, puts stock `kwin` and stock Plasma Fusion back, and removes
  the record. Because the full builds' `pkgrel` is deliberately higher than any AUR build's, putting
  it back is an explicit downgrade of all seven packages (installed from the built files, which
  pacman accepts with a warning), checked afterwards. The stock packages must be built against stock
  KWin, not against the fork that provides `kwin` on that machine, so they are built in a clean
  chroot from Arch's repositories before anything on the machine changes; a failed build leaves the
  full profile as it was. Then: every one of the seven must be at an AUR `pkgrel` and `kwin` must be
  Arch's own, or the restore stops and says what is left.
- **`install.sh update`:** `pacman -Syu`.
- **`plasma-fusion status`:** reports the profile on Arch as it does on Fedora (the `PROFILE`
  marker and the KWin's advertised capabilities).

### D. Qualification (ADR 0001's gates)

- `fulltest.sh` gains an Arch lane: `--full` from the candidates repository, login check, no crash,
  the gated features and their fallbacks, an update, and `--full-restore` back to stock KWin.
- It runs on every fork candidate (tag day), against `kde-unstable` at each beta, and before every
  Plasma Fusion release. The lanes need archhost (KVM and the provisioned images): they are started
  there by a per-user timer or by the coordinator, never by a system-wide service.
- **Fork update** (owner's decision 2): new fork source ships as `kwin-fusion`, the seven Plasma
  Fusion packages rebuilt against it (same version, higher `pkgrel`, since the compiled parts link
  KWin) and the metapackage, once the Arch and Fedora full-profile lanes pass and the owner
  approves, without a full Plasma Fusion release. This replaces `docs/full-profile.md`'s "the pin
  moves only through a release" for both systems; a new Plasma series that Plasma Fusion itself
  must support still comes with a Plasma Fusion release.
- **Rebuild** (owner's decision 2): unchanged, already-published source rebuilt against a new Qt is
  published without a lane run, as Arch rebuilds its own `kwin`.
- The first public Arch full release ships only after the lane passes and the owner approves.

## Rollout

1. **Repository trial:** build `kwin-fusion` from `v6.8.4-pf1` and Plasma Fusion 0.9.0 in GitHub
   Actions, sign them with a throwaway key, publish a candidates repository, and in an Arch VM
   prove that pacman installs from it with the default `SigLevel` and takes a rebuild with a higher
   `pkgrel` as an update.
2. **Repository key and secrets:** generate the repository's own signing key, store it and the
   Copr API token as GitHub Actions secrets, and write the key's fingerprint into `install.sh`.
3. **Tracking automation** (A).
4. **Installer and status** (C).
5. **Arch full lane** (D), and the docs whose rules change: ADR 0001's channel notes and
   `docs/full-profile.md` (fork updates, the Arch pins).
6. **Dry run on 6.8.5** (2027-01-05): candidate ready and lanes green on tag day.
7. **The 6.9 cycle** from Beta 1 (2027-01-19).
8. **The first public Arch full release**, with the owner's approval.

## Decided by the owner

- Arch is the next system for the full profile.
- Continuous tracking of KDE.
- A ready-built repository, built by the project's own GitHub Actions (OBS dropped on
  2026-12-10).
- **1. Plasma ahead of our fork:** users keep updating; `plasma-fusion-full` pins the Plasma series,
  so our KWin may trail Arch's Plasma (by one bugfix while fork updates keep to the tag-day
  pipeline, as on Fedora; the pin does not bound it), and only a new series waits for our
  release.
- **2. Fork updates and rebuilds:** a fork update ships after the Arch and Fedora full-profile lanes
  and the owner's approval, without a full Plasma Fusion release; a rebuild of unchanged source
  after a Qt update publishes without a lane run. New fork source always needs the lanes and the
  owner's approval.
- **3. Keys:** GitHub Actions holds a signing key made only for this repository and the Copr API
  token, as encrypted secrets; never the owner's release key. The owner signs each fork release
  tag.

## Calls made in this design (for the owner to check)

- The Arch repository carries all seven Plasma Fusion packages, not only KWin, because the compiled
  parts must be built against the fork.
- An exact Qt pin and a Plasma series pin replace `IgnorePkg`.
- A separate candidates repository, as Copr has.
- Returning to stock (`--full-restore`) builds stock Plasma Fusion from the AUR first and swaps
  KWin only if that build succeeded.
- The VM lanes run on archhost from a per-user timer or the coordinator; nothing system-wide.

## Left to the builder

Hosting details, repository and workflow names, the `pkgrel` scheme within what pacman accepts, how
KDE's tags and Arch's moves are detected, and how failures are reported.
