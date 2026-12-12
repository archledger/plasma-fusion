<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# The full profile on Arch, and a KWin fork that keeps pace with KDE

Status: approved by the owner on 2026-12-10, with clarifications from #308. The
[repository plan](../plans/2026-12-10-arch-repository.md) is under way. Sections A to D describe
the intended system. The hosted trial, live publication and Arch installer are still pending.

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

- **Two repositories,** as on Copr (issue #178): a live one for users and a candidates one for
  test builds. The plan uses release assets in `archledger/plasma-fusion-full-arch`, behind
  one stable `Server` URL each. The candidates prerelease has separate regular and beta
  databases. Live signing stays disabled until the publication gates in Task 10.
- **Builds** run in fork CI's Arch image. Direct builds for live use `[extra]`. Candidates
  normally build ahead against Arch's testing repositories (`[extra-testing]`, and
  `kde-unstable` during a beta). They can also build against `[extra]`, for instance when
  Arch has already moved and the candidate needs rebuilding. Discovery distinguishes intended
  tags even at identical commits: a `pf1` manifest does not cover `pf2`.
- **Packages:** `kwin-fusion` from the fork (a candidate from its commit, a Qt rebuild from the
  owner's signed tag; see Tag day); the seven `plasma-fusion` packages built against `kwin-fusion`
  (the compiled parts link the fork, as the Fedora full build does with `--with full`); the
  `plasma-fusion-full` metapackage.
- **Telling full builds from stock ones:** the seven packages have the same names as the stock AUR
  packages, so a stock build of the same `pkgver` would satisfy a plain dependency. The full
  repository's builds therefore carry a `pkgrel` the AUR never uses, and `plasma-fusion-full`
  depends on each of them at that exact `pkgver-pkgrel` (full builds start at 101, AUR builds
  stay at 99 or below). `install.sh --full` replaces any installed stock build.
- **Publishing when Arch moves:** a scheduled job compares Arch's `[extra]` with the Qt and Plasma
  our live packages were built against. Promotion requires every external package the candidate
  links to be available in `[extra]` at the recorded upstream version (`[epoch:]pkgver`).
  A `pkgrel`-only rebuild counts as the same version. Separate soname dependencies still catch
  soname changes. If `[extra]` is only behind (say, Frameworks is still in testing), the
  candidate waits. If `[extra]` has passed any linked version, rebuild the candidate against
  `[extra]` and run the Arch lane again. When Arch moves Qt, the job publishes a matching
  candidate if approved (D), else it rebuilds the live set's own source (the signed tags it was
  built from, never a candidate that has not passed) against the new `[extra]` (a higher `pkgrel`)
  and publishes that without a lane run, always as the complete set (`kwin-fusion`, the seven
  packages and the metapackage pinning their new releases), since a partial set cannot install: this
  exemption covers Qt moves only (owner's decision 2). A Plasma bugfix within the series needs no
  new KWin (the series pin), but parts whose built-against record names a changed Plasma library
  (the decoration's KDecoration) need a rebuild of unchanged source: like any rebuild other than
  Qt's, it goes through the Arch lane first, built ahead against testing if possible or against
  `[extra]` once the change is there. Until it is published, the login check keeps the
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
  - Judge the Plasma series on `pkgver` alone. For 6.8 the range is `>= 6.8.0` and `< 6.8.80`.
    KDE numbers the next series' pre-releases from x.y.80, so 6.9's betas, 6.8.90 and 6.8.91,
    stay out. In pacman's dependency bounds and conflicts, put back each member's own nonzero
    epoch. For epoch 1 the bounds are `>=1:6.8.0` and `<1:6.8.80`. A plain conflict
    `bluedevil>=6.8.80` would already match `1:6.8.4-1`.
    `bluedevil>=1:6.8.80` blocks the next series instead. `print-manager` and `spectacle`
    also carried epoch 1 on 2026-12-11.
  - Each set records Arch's `plasma` group at build time (68 members on 2026-12-11). A member
    Arch adds later is outside that hold until the next set includes it. `kwin-fusion`
    replaces `kwin` and bounds the Plasma packages KWin is built against. `plasma-fusion-full`
    bounds the members the set depends on or the login check watches, including
    `plasma-workspace` (which itself depends on `kwin`). For the remaining members a versioned
    conflict blocks an installed one from advancing without installing an absent one.
  - On such a conflict, pacman 7.1.0 defaults to no. With `--noconfirm` it stops with
    `unresolvable package conflicts detected` and removes nothing. Answering yes interactively
    removes the metapackage and drops its group hold. `kwin-fusion` still bounds its own
    Plasma dependencies. See C for the user message.
  - Arch's bugfix releases install alongside our KWin and only a new series waits for our release
    (owner's decision 1). The pin does not bound the lag within the series: if a fork update is
    late and Arch moves two bugfixes ahead, pacman installs that too. The tag-day pipeline (A)
    keeps the lag at one bugfix; a bound would hold users' updates, and decision 1 chose
    updating over holding.
- **Signing:** a key made only for this repository, stored as an encrypted GitHub Actions secret
  (never the owner's release key; revocable and replaceable). The Copr API token for unattended
  candidate builds is stored the same way (owner's decision 3).
  - The secrets are never available where source is built or package scripts run. A candidate's
    commit is a build input. Both publishers run only on the workflow repository's protected
    `main` through the `repo-signing` environment.
  - Provenance: pin the image by digest and the sources as in A. `build` has only `contents: read`
    and uploads the set. A separate `attest` job builds nothing and records one GitHub provenance
    attestation naming every package. Read-only `verify-set` checks each package's digest,
    workflow, commit and run, the set's metadata against the request and, for a rebuild,
    both owner-signed tags. Tasks 6 and 7 pass the verified immutable artifact ID to the
    publisher in that run. The run URL and artifact name alone do not identify the verified
    upload. For repository-key candidates, only `verify-set` and `publish-repo` may retry,
    using the original artifact ID, digest and upload attempt. Never reupload or overwrite
    `set-<R>`. A rebuild requires a fresh dispatch, a higher set number and new qualification.
  - Before the first promotable repository-key candidate, Task 9 must retain a signed
    `artifact-<R>.json` binding the verified upload ID, digest, original run, upload attempt
    and workflow commit to the exact candidate manifest and database. Keep this record
    separate from schema 1. Promotion verifies the record with the pinned public key,
    downloads only by that ID and compares the unmodified `set.json` byte for byte with
    `set-<R>.json`. Recheck each package's provenance for that exact run and attempt and
    both owner-signed tags against the tested commits. Never substitute a same-name upload
    or the latest attempt. Neither a dispatch nor an attestation authorizes live signing.
    Apply D's checks under the publication lock before accessing the signing key. Provenance
    cannot catch a compromised package inside Arch's own repositories, which would affect
    Arch's own builds the same way.
  - The installer carries the armored public key in the repository (as it does
    `.github/release-signing-key.asc`), checks its fingerprint, adds it with `pacman-key --add`
    and locally signs it (`pacman-key --lsign-key`); a fingerprint alone is not key material.

### C. Installer and status

- **`install.sh --full` on Arch:** check Arch and the Plasma series, record stock KWin for
  restore and add the key. Put the full repository before `[extra]` in `/etc/pacman.conf`.
  Otherwise a pending stock `kwin` upgrade can block its replacement by `kwin-fusion` when
  installing `plasma-fusion-full` and replacing the seven stock packages in one transaction.
- **`install.sh --full-restore` on Arch:** build all seven stock AUR packages in a clean
  chroot against current Arch repositories. The host's fork provides `kwin`, so a host
  build could link against it. A failed build leaves the full profile untouched. If
  stock Plasma is a series ahead, the seven target that series and the stock PKGBUILD
  does not enforce it.
  - Before stopping Plasma, starting a transaction or changing the host, compare each
    stock package's `pkgver` with the installed full build's. If any is older, refuse
    restore, show both versions and leave the full profile and recovery data intact.
    Retry `--full-restore` from a fresh clean build when all seven AUR packages have a
    matching or newer `pkgver`. Repeat the check under the transaction lock before queuing
    changes. Keep Plasma stopped for the swap and verification.
  - Use one libalpm transaction with the clean build's Arch repository order and database
    snapshot. For stock `kwin` and each installed held member, take the first eligible Arch
    repository that carries that name. In testing and beta lanes this can be `[extra-testing]`
    or `[kde-unstable]` ahead of `[extra]`. KWin must match the build's repository and full
    version.
  - Exclude the full repository only from transaction configuration. Queue `plasma-fusion-full` and
    `kwin-fusion` for removal. Add stock `kwin`, upgrades of installed held `plasma` members
    and all seven local files together with a full system upgrade. Allow downgrades only
    for the seven, from a full to an AUR `pkgrel` at the same `pkgver`. Check the prepared
    targets against that selection, commit once and verify the installed versions against it.
  - Keep the installed repository section, key and separate installer restore record until
    the swap succeeds and the installed versions, providers and removals check out. Then
    remove the section and key, verify cleanup and delete the record last. On failure,
    report what remains and how to recover. A failed commit can leave partial changes.
  - Plan C must exercise that path in disposable roots with `[extra]` a series ahead, with
    newer stock KWin in a higher-priority repository and with KWin falling back to `[extra]`.
    Test refusal of older stock, version drift before the lock and successful retries
    with matching and newer stock. Include prepare, commit, verification and cleanup failures.
- **`install.sh update`:** `pacman -Syu`.
- **`plasma-fusion status`:** reports the profile on Arch as it does on Fedora (the `PROFILE`
  marker and the KWin's advertised capabilities).
- Both the installer and `plasma-fusion status` must tell full-profile users: if `pacman -Syu`
  asks `Remove plasma-fusion-full? [y/N]`, answer **no**. Wait for a matching set. Answering
  yes drops the group hold described in B.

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
  On Arch a strictly newer `kwin-fusion` `pkgver` (`vercmp`, ignoring `pkgrel`) is a fork
  update even when all three commits match healthy live. For example, `v6.8.5-pf2` can
  replace `v6.8.5-pf1` after both lanes and owner approval. Match the exact signed tag to
  the tested commit and package version. Recheck against live under the publication lock.
  A higher set number alone never justifies promotion. Keep live's exact fork tag at
  equal `pkgver` and never promote an older fork.
- **Rebuild** (owner's decision 2): skip the lane only for a Qt move. Immediately before
  signing, verify the requested live set is still current, including the fork, Plasma Fusion
  and recipes commits, fork `pkgver` and both signed tags. Confirm that only Qt pins block live
  and the complete rebuild matches the requested and current `[extra]` Qt versions. Refuse
  a missing or superseded live set.
- **Approval evidence:** since 2026-10-01 GitHub's Actions retention setting also covers commit
  statuses and workflow runs (at most 90 days for a public repository). Promotion needs the
  build artifact. Independently compare the candidate with current live: require
  `full-profile/fedora` on each new fork or Plasma Fusion commit and `full-profile/arch`
  with exactly `set=<R>` on each new commit, including recipes. A fork update needs both
  results on the fork commit even if unchanged. With live's commits and tags require only
  that Arch result on the fork commit. Each required context's newest status must still be
  available, successful and less than 90 days old. Copy exactly the verified statuses into
  `approval` in the published `set.json`, so the evidence survives GitHub's cleanup.
  Rerun an expired lane while the verified artifact remains available.
  - If a verified binding's artifact has expired or is confirmed lost, both owner tags
    on the recorded commits suffice to request a fresh eligible candidate even after the
    statuses disappear. Qualify the new set again.
  - A confirmed missing or invalid binding cannot authorize promotion, hold a move, supply
    build inputs or suppress a fresh build. Report it and recover from independently
    verified rebuild or discovery inputs. Otherwise require an explicit maintainer request
    with checked inputs. API errors block decisions and never establish loss or expiry.
- Check each candidate against its own recipes and Arch's current Plasma, even without a live
  set. First publication requires the owner's explicit approval of that set after the lanes
  pass. All three sources count as new.

## Rollout

1. **Repository trial:** build `kwin-fusion` from `v6.8.4-pf1` and Plasma Fusion 0.9.1 in GitHub
   Actions, sign them with a throwaway key, publish a candidates repository, and in an Arch VM
   prove that pacman installs from it with the default `SigLevel` and takes a rebuild with a higher
   `pkgrel` as an update. Keep the redacted `gh attestation verify` output and artifact IDs.
2. **Repository key and secrets:** generate the repository's own signing key, store it and the
   Copr API token as GitHub Actions secrets, then implement the signed artifact record in B.
   Trial a repository-signed candidate separately using the pinned public key and fingerprint.
   The installer step embeds them in `install.sh`.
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
- Returning to stock (`--full-restore`) builds stock Plasma Fusion first, then swaps the seven,
  KWin and the held Plasma packages together.
- The VM lanes run on archhost from a per-user timer or the coordinator; nothing system-wide.

## Left to the builder

The repository plan records the hosting, names, `pkgrel` scheme, detection of Arch moves and
failure reporting. The tracking plan covers detection of KDE's tags.
