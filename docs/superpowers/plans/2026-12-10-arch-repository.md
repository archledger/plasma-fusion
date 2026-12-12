<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# The Full Profile's Arch Repository Implementation Plan

> **Execution:** task by task, test first, each task reviewed before the next. Steps use checkbox
> (`- [ ]`) syntax for tracking.

At `archledger/plasma-fusion-full-arch` main `21d0c8e3`, Tasks 6 and 7 pass the verified
artifact ID to the publisher within one run. They do not save it for promotion. Task 9 must
bind that ID and its upload attempt to the candidate snapshot before the first promotable
repository-key candidate. The hosted trial, repository key, live publication and watch are
pending. The steps below describe the work and its checks, not a record of runs.

**Goal:** Build `kwin-fusion`, the seven `plasma-fusion` packages linked against it and the
`plasma-fusion-full` metapackage in GitHub Actions. Publish them to a signed live and a signed
candidates pacman repository, and keep the live one installable as Arch's `[extra]` moves
(design section B, rollout steps 1 and 2).

**Architecture:** The package recipes stay in archledger/plasma-fusion (`packaging/arch/`). Two
helpers live with them: `pins.sh` reads a build root's Qt and Plasma versions, and `stamp.sh`
writes one set's pins, `pkgrel` and source commit into the recipes. Container tests check what
pacman does with those pins. A new public repository, archledger/plasma-fusion-full-arch,
holds the workflows and the only code that handles the repository key:

- **Build:** `build.yml` builds one set in fork CI's Arch image, with no secrets, from pinned
  inputs: the image by digest, and the fork and Plasma Fusion by their commits for a candidate
  or by the owner's signed tags for a Qt rebuild. `build` uploads the set. A separate `attest`
  job attests its packages. Read-only `verify-set` checks provenance and the request, then
  passes on the immutable artifact ID.
- **Publish:** a separate job in a GitHub environment limited to `main` downloads that verified
  ID from the same run, signs the set and publishes it as release assets. Candidates go to the
  fixed prerelease `candidates`; each live publication is a new release served through
  `releases/latest/download`.
- **Watch:** an hourly `watch.yml` asks pacman whether the live set still installs against
  Arch's `[extra]`. Depending on why not, it rebuilds for a Qt move, holds for a new Plasma
  series, or sends any other move through the Arch lane. It also notices when a Plasma library
  a part was built against changes in `[extra-testing]` or `[extra]`, builds that candidate
  ahead, and holds it until its Arch lane passes. It promotes approved candidates.

**Tech Stack:** bash, pacman 7.1 tools (makepkg, repo-add, vercmp, pacman-conf), GnuPG
(ed25519), podman, GitHub Actions with the gh CLI, Python 3 standard library (unittest),
the `archlinux:base` and `archlinux:latest` images.

**Spec:** [Arch full profile](../specs/2026-12-10-arch-full-profile-design.md)
(PR #302, merged as `0a463901`, clarified in #308): section B, A's "Tag day" (what
candidates and live sets are built from), D's "Fork update" and "Rebuild", and rollout steps
1–2. Sections A, C and D are separate plans; this one defines what they consume ("Interfaces
for the other plans").

## Global Constraints

- **Commits:** every commit is signed and carries exactly one trailer: the DCO sign-off in the
  commit author's own name, which `git commit -s` fills in from the git configuration
  (AGENTS.md: never sign off as anyone else). This plan's commits are the maintainer's, so
  their trailer reads `Signed-off-by: Wisbendji Fimerlus <archledger236@gmail.com>`.
- **No AI attribution** anywhere: commits, branch and tag names, PR and issue text, review
  comments, release titles and notes, and the issues and releases that workflows create.
- **Style:** lines within 100 columns (code, docs, workflows). Shell is bash with
  `set -euo pipefail` and an SPDX header; Python passes `ruff check`; every new file is
  REUSE-compliant.
- **Docs and tests travel with the change:** a behaviour change updates its page in the same
  change (`docs/parts/system.md`, `ci.md`, `release-tests.md`, `docs/full-profile.md`), with a
  test that fails without the change (AGENTS.md; coverage.md, "Test policy").
- **Keys:** the owner's release key `F35053398E3C80FE20891B82C10B8492BD7F30C6` never enters CI.
  Only its public half (`.github/release-signing-key.asc`) is used, to verify tags. CI holds
  only the repository's own key, and `sign-set.sh` refuses the release key's fingerprint.
- **Where secrets live** (spec B, "Signing"): secrets are never available where source is built
  or package scripts run.
  - Build jobs have no secrets and hand their packages over as artifacts.
  - Both publishers run in `repo-signing` (deployment branch `main` only). `verify-set` checks
    names, versions and source commits against the request before either publisher runs.
  - No PKGBUILD, `.INSTALL` or project build script is executed in a job with a secret.
  - The Copr token (plan A) follows the same rule.
- **Provenance** (spec B, R21, R22): only `attest` gets the permissions to attest. It runs
  no source. `verify-set` requires the pinned workflow, commit, run and digest for every
  package. Both publishers accept only the artifact ID it verified in their own run. A
  candidate commit is an input, never the branch the publisher runs from.
  - **Promotion** (R16, Task 10) builds nothing. Download only the ID in Task 9's signed
    snapshot. Verify each package against the original build run and attempt, and both
    owner-signed tags against the tested commits.
  - State the limit wherever provenance is documented: it cannot catch a compromised package
    inside Arch's own repositories, which would affect Arch's own builds the same way.
- **The stock channels never get the fork** (ADR 0001): nothing here pushes to the AUR or the
  stock Copr project. The AUR's `packaging/arch/PKGBUILD` never names `kwin-fusion` and never
  uses `replaces`, and its `pkgrel` stays at or below 99 (tested).
- **archhost:** no system-wide installs without approval. Tests run in podman containers and
  the per-user release-VM harness, never with `pacman -S` on the host.
- **Owner-only actions wait for explicit approval:** creating the repository, environments and
  rulesets, the key, secrets, the Copr token, and the first live publication. The plan names
  the exact command; the agent does not run them unapproved.
- **Workflow hygiene** (ci.md): actions pinned by full commit SHA with a version comment; a
  read-only top-level token; each job widens only what it needs; inputs reach `run:` scripts
  through `env:`, never as `${{ }}` inside a script (zizmor).
- **Spec requirements from A, B and D:**
  - **Candidate source** (A, "Tag day"): "Candidates build from the candidate branch's commit,
    which needs no tag. The release itself stays a human step: once the lanes pass, the owner
    signs the release tag on that same commit and approves. Only code under the owner's signed
    tags reaches the live repositories: a promotion publishes the very packages the lanes
    tested, after checking that the signed tags point at the commits they were built from, and
    a build that goes straight to live (a Qt rebuild) builds from the signed tags (the recipe
    checks their signatures)." In this plan:
    - every candidate is built from a commit, even when a tag exists;
    - every build whose output goes straight to live (a Qt rebuild) is built from the owner's
      signed tags, the fork's `v<X.Y.Z>-pf<N>` and Plasma Fusion's `v<A.B.C>`, with makepkg's
      `?signed` check (Task 6), and checked again before signing (Task 7);
    - a promotion builds nothing: it publishes the tested binaries only after checking that both
      of the owner's signed tags, the fork's and Plasma Fusion's, point at the commits they were
      built from (Task 10, Task 11 rule 1).
  - `kwin-fusion` "depends on the exact Qt version it was built with (any Arch `pkgrel`) for
    every Qt module it depends on: those Arch's own `kwin` lists … and any other Qt package
    whose libraries KWin links, which a build check compares with the pins"; "the compiled
    Plasma Fusion packages pin their own Qt modules the same way".
  - **Plasma series:** judge membership on `pkgver` without epoch or `pkgrel`. Stamp the
    bounds and conflicts with each member's own epoch. `kwin-fusion` bounds its own Plasma
    dependencies. The metapackage holds the build-time group except `kwin` as follows:
    - The upper bound is always the series' own `X.Y.80`, never `X.(Y+1)`: stable 6.9 uses
      `>= 6.9.0`, `< 6.9.80`.
    - **The group** is `pacman -Sgq plasma` in the build root, against the target's
      repositories. It is recorded in the manifest (`pins.plasma_group`). `kwin` is a member,
      held by kwin-fusion instead. A later addition is outside the hold until a new set
      includes it.
    - **Depended on:** every member that kwin-fusion or any of the seven depends on, plus every
      name the login check watches (`plasma_watched`). These get `NAME>=E:X.Y.0` and
      `NAME<E:X.Y.80` for a stable set. A beta set starts at the previous series' `X.Y.80`.
    - **Every other member:** `conflicts=('NAME>=E:X.Y.80')`. E is the member's own epoch,
      written only when it is not 0 (see the epoch fact below).
    - **The gate cross-check is a subset check:** every name in `DB_PACKAGES[pacman]` of
      `tools/device/gate/plasma-fusion-gate.sh` (line 82 at `abace0c4`), other than `kwin` and
      the Qt modules, must be a group member and is held by a dependency. The recipe reads that
      file, so the two cannot drift.
    - Stock Plasma Fusion depends on `plasma-desktop` (`packaging/arch/PKGBUILD:56`). Before
      design `cb197c3f`, nothing pinned it.
  - "full repository's builds therefore carry a `pkgrel` the AUR never uses, and
    `plasma-fusion-full` depends on each of them at that exact `pkgver-pkgrel`".
  - A fork update ships "`kwin-fusion`, the seven Plasma Fusion packages rebuilt against it
    (same version, higher `pkgrel`) … and the metapackage".
  - **Promotion waits for what a candidate links** (B, "Publishing when Arch moves"). Compare
    `[epoch:]pkgver` for each external package, ignoring `pkgrel` alone. Soname dependencies
    still apply. Build ahead against testing by default. Wait if `[extra]` is only behind;
    if it has passed a linked version, rebuild against `[extra]` through the lane (rule 2a).
  - The Qt rebuild: "it rebuilds the live set's own source (the signed tags it was built from,
    never a candidate that has not passed) against the new `[extra]` (a higher `pkgrel`) and
    publishes that without a lane run, always as the complete set (`kwin-fusion`, the seven
    packages and the metapackage pinning their new releases), since a partial set cannot
    install: this exemption covers Qt moves only".
  - The lag (B, "Pins"): "The pin does not bound the lag within the series: if a fork update is
    late and Arch moves two bugfixes ahead, pacman installs that too. The tag-day pipeline (A)
    keeps the lag at one bugfix". Nothing in this plan bounds it either: the series pins only
    keep out the next series.
  - A Plasma bugfix needs no new KWin. A change to a recorded Plasma library (the decoration's
    KDecoration) needs an Arch-lane rebuild, ahead against testing or against `[extra]` once
    there (rule 7a). The login check holds the decoration off only until the new versions are
    recorded as tested; it does not read the decoration's build record (#305). A new series
    waits for a release that passed the lanes. A soname change also needs the lane.
- **Facts checked 2026-12-10 on archhost (pacman 7.1.0):**
  - Arch's default is `SigLevel = Required DatabaseOptional` (TrustedOnly).
  - `pkgrel` must be `integer[.integer]`.
  - vercmp(8): "the pkgrel is only compared if it is available on both versions", so
    `qt6-base=6.12.1` matches `6.12.1-2`.
  - makepkg turns a `libfoo.so` dependency into `libfoo.so=N-64` from the binaries' `NEEDED`.
  - makepkg writes a PKGBUILD's `xdata=(key=value)` into `.PKGINFO`.
  - **Arch's `plasma` group, `[extra]` on archhost, 2026-12-10:**
    - `pacman -Sgq plasma` gives 68 members, `kwin` among them; every member is at 6.8.4.
    - Three carry an epoch: `bluedevil`, `print-manager` and `spectacle` are `1:6.8.4-1`.
    - `vercmp 1:6.8.4 6.8.80` is 1, so a plain `bluedevil>=6.8.80` conflict would fire against
      today's bluedevil. Every bound and conflict must carry the member's own epoch:
      `vercmp 1:6.8.4 1:6.8.80` is -1, and `vercmp 1:6.9.0 1:6.8.80` is 1.
    - An epoch bump inside the series (`2:6.8.5`) would then read as outside the bounds and be
      refused. That is a safe hold, not a broken install.
    - Group members among the depends:
      - kwin's ten Plasma depends are all members;
      - plasma-fusion's main package also depends on `plasma-workspace`, `plasma-desktop` and
        `plasma5support`;
      - its split packages on `systemsettings`, `layer-shell-qt`, `breeze`, `kdecoration` and
        `plasma-activities`.
  - **pacman's versioned conflicts** (7.1.0 source, `lib/libalpm/sync.c:579-621`,
    `src/pacman/callback.c:468` (the `ALPM_QUESTION_CONFLICT_PKG` case calls `noyes`) and
    `src/pacman/util.c` `question()`):
    - For an upgrade target that conflicts with an installed package (in either direction,
      `_alpm_outerconflicts`), pacman asks "X and Y are in conflict. Remove Y?". That is
      `noyes`, so the default is no.
    - Under `--noconfirm` the question returns its default, and the transaction aborts with
      `unresolvable package conflicts detected` (`ALPM_ERR_CONFLICTING_DEPS`), removing nothing.
    - So under `--noconfirm` the conflict holds an installed member without removing
      `plasma-fusion-full`, and a conflict never installs an absent package.
    - Task 3 tests the `--noconfirm` behaviour in a fresh root. Plan C covers the interactive
      question below.
  - **`pacman -Q` resolves provides.** `pacman -Q sh` prints `bash 5.3.20-1` with exit 0, and
    `pacman -Qq sh` prints `bash`.
    - So with kwin-fusion installed, `pacman -Q kwin` prints `kwin-fusion …` and succeeds.
    - The true test that stock kwin is gone is that `pacman -Qq kwin` prints `kwin-fusion`
      and `/var/lib/pacman/local/` has no `kwin-[0-9]*/` directory. That glob does not match
      `kwin-fusion-…`.
  - 6.9 Beta 1 is `6.8.90` (2027-01-19) and Beta 2 is `6.8.91` (KDE schedule).
  - The built-against records the six Arch parts install
    (`/usr/share/plasma-fusion/built-against/<part>`, from each part's `CMakeLists.txt`):
    - `decoration`: `kdecoration=` (KDecoration3) and `qt=`;
    - `navigation`: `kwin=` and `qt=`;
    - `style` and `settings`: `kf=` (KF6Config) and `qt=`;
    - `quicklook`: `kf=` (KF6KIO) and `qt=`;
    - `copytext`: `kf=` (KF6I18n) and `qt=`.

    On plasma-fusion `main` (`99d48213`, read with `gh api` on 2026-12-10), since #301
    (`f423699e`), the login check keeps `style` on for the same or a newer KDE Frameworks than
    its `kf` (`kf_at_least`, `plasma-fusion-gate.sh:545`), and off when the installed KF is
    older or the Qt differs. It does not read `built-against/decoration` (issue #305). It holds the
    decoration off only while the installed versions (`kdecoration` among them) are not yet
    recorded as tested, which lasts until `fusion-config.sh` records the new versions
    (docs/parts/gate.md). So once that has run, a decoration built against an older
    KDecoration is on until our rebuild arrives. That is inferred from gate.md and #305, not
    tested here. Status notes a `kdecoration` or `kwin` that differs from the record.
  - **Attestations (GitHub docs and the actions' READMEs, 2026-12-10):**
    - They are available in public repositories on all current plans and use Sigstore's
      public-good instance.
    - Attesting needs `id-token: write` and `attestations: write` (plus `contents: read` to
      check out). `artifact-metadata: write` is only for storage records of pushed images, so
      it is not needed here.
    - Listing attestations needs read access to the repository (`attestations: read` for
      fine-grained tokens).
    - `actions/attest-build-provenance` v4.2.2 is commit
      `4d101475d8b20a2381f78447822ac1eab6504dd8`. Its README says that since v4 it "is simply a
      wrapper on top of `actions/attest`" (v4.2.2, `1e69f48acb82d1966a394da916b4c1698aa569d6`),
      which new work should use.
  - **`gh attestation verify`** (gh 2.103.2 here), run on gh's own attested release asset:
    - Flags: `--repo`, `--signer-workflow`, `--source-ref`, `--source-digest`,
      `--deny-self-hosted-runners` and `--format json`.
    - The certificate in the JSON carries `runInvocationURI`
      (`https://github.com/OWNER/REPO/actions/runs/<id>/attempts/<n>`),
      `sourceRepositoryDigest`, `buildSignerURI` and `runnerEnvironment`.
    - One attestation can name many subjects.
    - The certificate names the run, not the job. `build` supplies the artifact ID to
      `verify-set`, which passes it on only after verification.
  - `podman build --from IMAGE` replaces the first `FROM` (checked on podman 6.2.1; the
    runner's podman version is not checked).

## Review Focus

Five failure modes the spec implies but no task's main tests exercise. Each one's test sits in
the task named in brackets.

1. **A user's mirror lags behind Arch's.** Once a Qt rebuild is published, a user whose mirror
   still has the old Qt sees `pacman -Syu` refuse with `unable to satisfy dependency
   'qt6-base=…'` until the mirror syncs. Expected: that clean refusal, never a KWin built for
   another Qt. [Task 3: `check_set_newer_than_users_qt_waits`]
2. **`pacman -Sy` straddles two live publications.** If the database comes from release N but
   `latest` already points at N+1, the package files N names must still download. [Task 10:
   `check_carries_previous_generation`]
3. **The watch is disabled or silent.** GitHub disables schedules after 60 days without
   activity in a public repository (GitHub docs), which would hold users indefinitely.
   Expected: a red signal in plasma-fusion within a day. [Task 12: `arch-repo-alive-test.sh`]
4. **A Qt rebuild that cannot compile** (old source against a new Qt). Expected: one issue,
   with no re-dispatch every hour. [Task 11:
   `test_failed_build_not_redispatched_within_six_hours`]
5. **An approved candidate built before a later live rebuild.** Its pkgrel is lower than
   live's, so pacman would see the seven packages as a downgrade and the metapackage could not
   be satisfied. Expected: a new candidate of the same sources for the lane, not a promotion.
   [Task 11: `test_approved_set_older_than_live_is_rebuilt_as_candidate`]

**Limits, stated but not testable here:**

- **Provenance cannot see inside Arch's repositories.** It proves which pinned build, in which
  run, from which commit, produced a package. It cannot catch a compromised package inside
  Arch's own repositories that the build root installs, which would affect Arch's own builds
  the same way. The docs say so (Tasks 7 and 12).
- **Attestation does not vet the software.** The build runs in podman without runner tokens.
  Only the separate `attest` job has `id-token: write` (Tasks 4 and 6,
  `test_attesting_jobs_build_nothing` and `test_build_container_gets_no_runner_tokens`).

## Decisions the design left to the builder

| Decision | Choice | Reason |
|---|---|---|
| Hosting | GitHub release assets. Live: a new release `live-<R>` per publication, served through `releases/latest/download`. Candidates: one fixed prerelease, `candidates`, where each database holds one set at a time. Every set also keeps its build run's `set-<R>` artifact for 90 days, and that artifact is what a promotion publishes (see "Where a promotion takes its packages"). | The `latest` redirect switches every file at once and is sent `cache-control: no-cache`; Pages serves `max-age=600` (both checked 2026-12-10), so a database and its signature could disagree for 10 minutes. |
| Where the workflows live | A dedicated public repository, **archledger/plasma-fusion-full-arch**, pinning a plasma-fusion commit for the recipes (`recipes.ref`). | Its own `releases/latest` is free (plasma-fusion's serves `install.sh`, the fork's is its release), and the signing environment sits away from plasma-fusion's many workflows. |
| Where the recipes live | `packaging/arch/` in plasma-fusion (as now), with `pins.sh` and `stamp.sh`; the build, check, sign and publish scripts in the dedicated repository. | The spec keeps the PKGBUILDs in the repository. Plasma Fusion owns what the packages are; the dedicated repository owns building and publishing. |
| Names | pacman sections `[plasma-fusion-full]` (live), `[plasma-fusion-full-candidates]` (target `extra` or `testing`), `[plasma-fusion-full-beta]` (target `kde-unstable`). Workflows `build.yml`, `watch.yml`, `checks.yml`, `commits.yml`. Environment `repo-signing`. Issue label `arch-repo`. | Mirrors the Copr projects. A beta database exists because a 6.9 beta set and a 6.8 set can be under test at once, and a database holds one version per package. |
| `pkgrel` scheme (spec: "a `pkgrel` the AUR never uses") | Every package of a set gets `pkgrel = R = run_number + 100` of `build.yml`, the only workflow that builds, so R ≥ 101. The AUR PKGBUILD's `pkgrel` stays ≤ 99 (tested). | No stored state, and the numbers only grow. vercmp checked 2026-12-10: `0.9.0-101` > `0.9.0-1` (1), `0.9.0-99` < `0.9.0-101` (-1), `0.9.0-1` vs `0.9.0-157` is -1, so a stock build never satisfies `plasma-fusion=0.9.0-157`. Publication refuses any R not above live's. |
| Which Qt modules are pinned | **kwin-fusion:** every `qt6-*` in its depends, which follow Arch's `kwin`. On Arch's `kwin 6.8.4-1` that is qt6-5compat, qt6-base, qt6-declarative, qt6-svg, qt6-tools. **Compiled Plasma Fusion packages:** every `qt6-*` in each one's depends, plus `qt6-base`, which they all link. A build check requires the owner of every linked `libQt6*` to be pinned. | The design (`e2429500`) states both the list and the link check, and names qt6-tools for one configuration plugin's `libQt6UiTools` (`kcm_kwin4_genericscripted.so`, checked 2026-12-10). Following the depends keeps the pin right as Arch changes it. The link check catches a module the depends miss: settings and navigation link qt6-base without depending on it. |
| How the series is held | The group is `pins.plasma_group`: `pacman -Sgq plasma` in the build root against the target's repositories, with each member's version. **kwin-fusion** bounds `plasma_deps`, its depends that are group members; on 6.8.4 that is aurorae, breeze, plasma-activities, kdecoration, kglobalacceld, knighttime, kscreenlocker, kwayland, milou and libplasma. **plasma-fusion-full** bounds `plasma_held_depends`: every member that kwin-fusion or any of the seven depends on, plus `plasma_watched`, the login check's `DB_PACKAGES[pacman]` read statically from the Plasma Fusion source commit's `gate.sh`. It also gives `conflicts=('NAME>=E:X.Y.80')` for every other member (`plasma_held_conflicts`: plasma-nm, plasma-pa, bluedevil, powerdevil, discover, …). `kwin` is excluded from both lists, since kwin-fusion holds it. | The design (`e2429500`): the whole `plasma` group is held, depended-on members by dependencies and the rest by a conflict that holds an installed member without installing an absent one. Group membership replaces the earlier version-in-series guess for `plasma_deps`. Today both give the same ten. The watched list is now a subset check, not the source of the list. `plasma-workspace` stays off kwin-fusion because it depends on `kwin`. **Limit:** a member Arch adds to the group after a set was built is not held until the next set. |
| Series bounds | The upper bound is always the series' own `X.Y.80`, never `X.(Y+1)`. A release built against `a.b.c` (c < 80; series a.b) pins `>= a.b.0` and `< a.b.80`. A pre-release (c >= 80, belonging to series a.(b+1)) pins `>= a.b.80` and `< a.(b+1).80`, so a 6.9 beta set accepts 6.8.90 to 6.9.x. Each name's bounds and conflict carry that name's own epoch (`bluedevil>=1:6.8.0`, `bluedevil<1:6.8.80`, or `bluedevil>=1:6.8.80` as a conflict), and series membership is judged on the version without the epoch. | The owner's decision, in the design at `e2429500`: KDE numbers the next series' pre-releases from x.y.80 (soft freeze), x.y.90 and x.y.91 (betas). vercmp checked 2026-12-10: `6.8.90` and `6.8.91` vs `6.8.80` are 1; `6.8.5` and `6.8.5.1` vs `6.8.80` are -1; `6.8.90 6.9` is -1, which is why `< 6.9` is not used. `1:6.8.4` vs `6.8.80` is 1, which is why the epoch is carried. |
| Soname moves | Each compiled package (kwin-fusion and the six) also depends on `libX.so` for every one of its dependencies whose Arch package provides `libX.so=…` (libinput, libdisplay-info, libei, libxkbcommon, tesseract, …). makepkg versions them. | The spec sends soname moves through the lane, and that needs pacman to refuse them first. Without these, `pacman -Syu` would install the new library under a KWin linked to the old one. |
| Detecting Arch's moves | Hourly (`17 * * * *`), pacman resolves `plasma-fusion-full` from `[core]`, `[extra]` and our repository in a throwaway root, using `fastly.mirror.pkgbuild.com` (the image's first mirror). Unsatisfied dependencies and conflicts are classed: only pinned Qt is a **Qt move**; a bound or conflict on a held Plasma package (`plasma_deps`, `plasma_held_depends` or `plasma_held_conflicts`) is a **new series**; anything else (a soname, a package gone) is an **other move**. | pacman's own answer is what a user's `-Syu` will meet, and it covers every pin at once. The build root uses the same mirror. A next-series group member pulled in by a dependency meets the metapackage's conflict rather than a bound, so `resolve.sh` reports conflicts too, and they classify as a series move like the bounds (pre-flight R13): otherwise rule 6 would build a candidate that `pins.sh` refuses, every hour. |
| Publishing rules | **Qt move:** promote a lane-passed candidate that installs, else rebuild the live sources from their signed tags and publish without a lane, always the complete set (`kwin-fusion`, the seven, and the metapackage pinning their new releases). **Plasma bugfix:** no new KWin. A part whose record names a changed library (see "Record moves") gets a candidate of the live sources built ahead, published after its Arch lane. **New series:** held, reported, until an approved release installs. **Other move:** a candidate of the live sources, published only after its Arch lane. **New source** (fork update, Plasma Fusion release): promoted once approved, installable, and `[extra]` has every package it links at the version it was built against. **Every promotion**, a Qt move's included, waits while `[extra]` is behind what the candidate links, and becomes a candidate built against `[extra]`, through the lane, once `[extra]` has moved past it (see "Linked versions"). | Spec B and D at `e2429500` (record moves; what a candidate links). Goal 1: a fork update is published as soon as Arch's Plasma for that version reaches `[extra]`. |
| Approval record | **Every set that reaches live** needs both of the owner's signed tags: the fork's `v<X.Y.Z>-pf<N>` on its kwin commit and Plasma Fusion's `v<A.B.C>` on its Plasma Fusion commit (the tested, attested commits), checked at promotion and before a Qt rebuild is signed (spec B, `e2429500`). New source also needs `full-profile/fedora` success on each new kwin or Plasma Fusion commit, and `full-profile/arch` success with `set=<R>` for this exact set on each new commit (recipes too). A newer fork `pkgver` needs both lanes on the fork commit even if unchanged. A candidate retaining live's commits and tags needs only the fork's Arch result. | Spec A: "once the lanes pass, the owner signs the release tag on that same commit and approves". The owner's tag cannot be made in CI. Binding the lane to the set id means every published binary of new or relinked source was the one the lane tested. |
| Source commit in each package | The stamp adds `xdata=("source=<owner/repo>@<sha>" "recipes=<sha>" "set=<R>")`. The build checks the checked-out `HEAD` equals the requested commit. | `verify-set` can check each package against the workflow inputs without executing a recipe. |
| Pinned build inputs | **Image:** `image.ref` (dedicated repository) holds `docker.io/library/archlinux@sha256:<digest>`, and `podman build --from "$(cat image.ref)"` builds the fork's own `Containerfile.arch` on it; it is bumped by pull request. **Candidates:** always built from the candidate branch's commit, kwin and Plasma Fusion alike, which needs no tag. **Builds for live** (Qt rebuilds): only from the owner's signed tags, kwin `v<X.Y.Z>-pf<N>` and Plasma Fusion `v<A.B.C>`, checked by makepkg's `?signed` against the release key. The build stops unless each tag points at the requested, already-tested commit. **Promotion** builds nothing, and publishes only under those tags (Task 11, rule 1). | The fork's Containerfile says `FROM …archlinux:latest`; `--from` pins it without editing the fork. An image too old for Arch's current keyring fails the build loudly (reported); the fix is a digest bump. |
| Provenance (R21, R22) | `build` uploads, `attest` attests, `verify-set` verifies the exact upload and the publisher signs that ID's contents (Tasks 6 and 7). | Keep attestation writes away from build code and verification separate from signing credentials. |
| Record moves (same-series rebuilds) | `packaging/arch/full-repo/records.tsv` in plasma-fusion maps each record key of each Arch part to its Arch package, and says whether a change of that library needs a rebuild. `exact` row (rebuild through the lane): `decoration kdecoration kdecoration`. `pinned`: every `qt` (the Qt pins). `set`: `navigation kwin` (rebuilt with the set). `ignore`: the `kf` of `style`, `settings`, `quicklook` and `copytext`. The watch compares each `exact` row of the live set's records with `[extra-testing]` and with `[extra]`. | The design names the decoration's KDecoration as needing a rebuild, so its row is `exact` even though the login check does not read that record (#305). The style's `kf` row is `ignore`. Since plasma-fusion #301 (`f423699e`) the login check keeps the style on for the same or a newer KF, so a KF move needs no style rebuild, and the monthly style rebuild is gone. The opposite case, a style built against a newer KF than `[extra]` has, is what "Linked versions" prevents at promotion. A completeness test keeps the table from missing a record. |
| Linked versions (spec B, R19) | For each `NEEDED` library of every ELF file in the set, record the owning Arch package (`pacman -Qo` in the build root) and its `[epoch:]pkgver` in `linked`. Exclude packages in the set. Promotion requires each version in `[extra]`. | A `pkgrel` change alone does not require another lane run. Pacman still checks the soname dependencies. |
| Recipes for a Qt rebuild | The live set's own recipes commit, not the newest `recipes.ref`. | A Qt rebuild is then truly unchanged source; new recipes reach users only through a candidate and the lanes. |
| Failure reporting | One issue per condition, labelled `arch-repo`, in the dedicated repository. It is updated rather than repeated, and closed when the condition clears. Job summaries too, and plasma-fusion's daily watcher checks that the watch is alive. | The `plasma-watch` pattern. `GITHUB_TOKEN` can only write issues in its own repository. |
| Debug packages | Not published; kept as a 14-day artifact. | The set stays small; no user-facing need. |
| Key | ed25519, signing only, no expiry. The revocation certificate is kept by the owner in private storage. | With no keyring package, an expiry would break unattended `pacman -Syu`. |
| Copr token | archledger/kwin, environment `copr-candidates`, secret `COPR_CONFIG`. | It is used by plan A's tag-day pipeline, which runs there. |
| Trial key | A new throwaway key per trial run, made inside the publish job; the VM trusts each one. Its public half is uploaded to `candidates` as `trial-key-<R>.asc` with the set, and its fingerprint is printed in the publish job's log and summary; the trial checks the downloaded key against that fingerprint (pre-flight R9). | The trial needs no secret, and a throwaway key can never reach live (refused). |
| Candidate target `extra` (R19) | Allowed for Plasma Fusion release candidates, other moves, relinks (rule 2a), record moves already in `[extra]` (rule 7a), relanes (rule 7) and the trial. Qt rebuilds use `extra` only. | Testing is the default for building ahead. These candidates need to install on plain Arch. |
| Approval evidence and retention (R17) | Since 2026-10-01 GitHub's Actions retention setting also covers commit statuses and workflow runs (at most 90 days for public repositories). Promotion requires the build artifact and available approvals younger than 90 days. Copy each approving status (repository, commit, context, state, description, target URL, time) into the published `set.json` as `approval`. | A lane may have run before the build. Its evidence can expire sooner. The copy preserves the decision after GitHub deletes the original statuses. |
| The AUR pacman hook (pre-flight R1) | Full builds do not ship it. `stamp.sh plasma-fusion` deletes the two lines of `package_plasma-fusion()` that install `plasma-fusion-rebuild.hook` and its script (`packaging/arch/PKGBUILD:82-83`). On a full machine the repository rebuilds parts, and plan C's status says so. The stock PKGBUILD keeps the hook. | On a full machine the hook's `pacman -Q kwin` answers `kwin-fusion …` through provides, and its advice (rebuild from the AUR) is refused by the metapackage's exact pins. Cost if wrong: full users lose a rebuild hint they could not act on anyway. |
| Where a promotion takes its packages (pre-flight R7) | From the original build artifact by the verified ID and attempt in `artifact-<R>.json` (Task 9). Keep that signed record, `set-<R>.json` and `set-<R>.db` on `candidates`. Never take packages from the release. Rebuild and requalify after artifact expiry (rule 7). | A later candidate can replace the packages in the database. A rerun keeps the run ID and set number but must never replace the bound upload. |
| Which candidate branches discovery builds (pre-flight R14) | Only `candidate/<X.Y.Z>-pf<N>` branches whose version (`X.Y.Z.pfN`) is newer, by vercmp, than live's kwin-fusion version. With no live set, newer than the newest set's; with no set at all, none (the first set is requested explicitly, Tasks 8 and 9). | archledger/kwin keeps `candidate/6.8.3-pf1` and `candidate/6.8.4-pf1`, which the watch must not build on its first run. vercmp, checked 2026-12-11: `6.8.3.pf1` vs `6.8.4.pf1` is -1, equal versions are 0, and `6.8.4.pf2`, `6.8.4.1.pf1` and `6.8.90.pf1` vs `6.8.4.pf1` are 1. |
| A Qt rebuild that also refreshes a stale record (pre-flight R15) | Kept. Rule 4 publishes it without a lane, built against `[extra]` itself, and opens `record-refreshed-by-qt-rebuild`, naming the set. The Arch lane then runs on the published set (plan D), and the report stays open until `full-profile/arch` success `set=<R>` is on live's kwin commit. | The owner's decision 2 makes a Qt rebuild of unchanged source publish without a lane, and the exact Qt pin would otherwise block every user's `-Syu`. The owner was told on 2026-12-10 and did not overrule. Cost if wrong: a stale-record part runs untested for the lane's duration. |

## Interfaces for the other plans

**Plan A (tracking, archledger/kwin) uses:**

- **Automatic discovery.** Each `candidate/<X.Y.Z>-pf<N>` branch head whose `fork CI` push run
  succeeded gets one Arch candidate set: target `testing`, or `kde-unstable` when Z >= 80.
  - Only a branch whose version is newer than live's fork version (vercmp of `X.Y.Z.pfN`; with
    no live set, the newest set's) is built. An older or equal branch needs the explicit
    request below.
  - It is built from the branch head's commit. The tag `v<X.Y.Z>-pf<N>` it is to get only names
    the version; it need not exist yet. A manifest for a different intended tag at the same
    commits does not cover this branch (Task 11, rule 8).
  - Copy Plasma Fusion's commit and exact `pf_tag` from verified live, else from the
    latest verified Plasma Fusion release.
  - The recipes are `recipes.ref`.
  - The set reaches live only after the owner signs that tag on the same commit (rule 1).
- **Explicit request.** `gh workflow run build.yml -R archledger/plasma-fusion-full-arch -f
  kind=candidate -f target=extra|testing|kde-unstable -f signing=repo -f kwin_tag=… -f
  kwin_commit=<40 hex> -f pf_commit=<40 hex> -f pf_tag=v<pkgver> [-f recipes_commit=<40 hex>]`.
  Plasma Fusion release candidates supply the intended name before tagging. Dispatch
  needs `actions: write` on the dedicated repository.
- **Copr token:** `COPR_CONFIG` in archledger/kwin's environment `copr-candidates`. It may be
  used only in a job that builds no source and runs no spec, which is the same rule as above.

**Plan C (installer, status, login check) uses:**

- **Live section,** before `[extra]` with no SigLevel line:
  `[plasma-fusion-full]` /
  `Server = https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download`.
- **Key** (spec B: "a fingerprint alone is not key material"):
  - The armored public key is committed at `.github/arch-repo-signing-key.asc` in
    plasma-fusion, beside `.github/release-signing-key.asc`. Its fingerprint is stated in
    `docs/RELEASING.md` and in `keys/FINGERPRINT` in the dedicated repository.
  - `install.sh` embeds the key the way it embeds `KEY_ASC` and `KEY_FP`, checks the
    fingerprint, and runs `pacman-key --add` (use `--add -` for stdin) and `--lsign-key`.
    Plan C's test compares the embedded block with the file.
  - Task 9 pins the public key and fingerprint for the repository trial. Plan C owns
    embedding them in `install.sh`.
- **Replacing stock builds:** AUR builds have `pkgrel` ≤ 99 and full builds ≥ 101.
  `plasma-fusion-full` depends on each of the seven at exactly `V-R`, and kwin-fusion has
  `replaces=(kwin)`. Put the full repository before `[extra]` and test
  `pacman -Syu --noconfirm plasma-fusion-full` with a stock `kwin` upgrade pending. With
  `[extra]` first, pacman 7.1 can select that upgrade and abort on a conflict. With the full
  section first, the replacement defaults to yes and the whole swap fits one transaction.
- **Plasma check before install:** `…/latest/download/set.json`, `pins.bounds` `[min, max)`,
  `pins.plasma_group` (members and versions), `pins.plasma_held_depends` (bounded by the
  metapackage's dependencies) and `pins.plasma_held_conflicts` (held by its versioned
  conflicts). Check installed members against the series without their epochs. Enforce each
  stamped dependency and conflict with its recorded epoch. Later additions to the group have
  no such pin in this set.
- **The conflict prompt:** keep pacman's default in `install.sh update`. For a member held by
  a conflict, `--noconfirm` aborts the upgrade without removing anything. Both the installer
  and `plasma-fusion status` must say: answer **no** if an interactive `pacman -Syu` asks
  `Remove plasma-fusion-full? [y/N]`. Answering yes drops the metapackage's group hold.
  `kwin-fusion` still bounds its own Plasma dependencies.
- **Record:** `/usr/share/plasma-fusion/full-profile` holds `kwin=<kwin-fusion's pacman
  version>` and `tag=v<X.Y.Z>-pf<N>`. On Arch, status's `${pin%%-*}` gives `6.8.4.pf1`, so it
  must take the upstream version from `tag=`.
- **No rebuild hook on a full machine** (pre-flight R1): the full `plasma-fusion` package ships
  neither `plasma-fusion-rebuild.hook` nor its script, so the swap removes the stock ones. The
  repository rebuilds parts there. Plan C's status should say so on a full machine, rather than
  name an AUR rebuild, with a test.
- **`--full-restore`** (spec C; Plan C must implement and qualify this path). The fork
  provides `kwin`, so a host build could link navigation against the fork. A clean build
  against a newer `[extra]` has the opposite risk: the stock PKGBUILD does not require that
  series. A separate `pacman -U` could install the seven on the old series. Use one libalpm
  transaction, not a mix of pacman operations.
  1. Build all seven stock AUR files in a clean chroot using the target's current Arch
     repositories in priority order (in a lane, `bin/repos.sh` for the manifest's `target`).
     Record the ordered repository names and sync database digests, plus the repository and
     full version of the stock `kwin` used to build navigation. Stage the checked files
     privately and compare navigation's `kwin=` with KWin's upstream version. Keep the host's
     repository section, trusted key and installer restore record until step 5. That record
     must survive removal of the metapackage and its `/usr/share/plasma-fusion/full-profile`.
     Before stopping Plasma, starting a transaction or changing the host, compare each
     staged file's `pkgver` with its installed counterpart's using `vercmp`, without `pkgrel`.
     If any is older, refuse restore. Show both versions, leave the full profile intact and
     tell the user to retry `--full-restore` with a fresh clean build once the AUR offers
     all seven at matching or newer `pkgver`.
  2. Keep Plasma stopped through the swap and verification. Configure a libalpm handle for
     the target root and its package database. Exclude the full repository (in production
     `[plasma-fusion-full]`, in the lane its candidates section) only from this handle's
     sync repositories. Honour pacman's architecture, mirrors, signature policy, hooks
     and package protections. Refresh with `alpm_db_update` before `alpm_trans_init(handle, 0)`.
     Under the transaction lock, require the build's Arch repository order and database
     digests or stop and rebuild. Reread installed versions and repeat step 1's `pkgver`
     check before queuing any changes. Read the installed set's bounded and conflict-held names
     from the metapackage, not today's group membership.
  3. Queue exactly `plasma-fusion-full` and `kwin-fusion` from the local database with
     `alpm_remove_pkg`. Look up `kwin` and each installed held member by exact name with
     `alpm_db_get_pkg` in the build's repository order. Take the first eligible Arch match
     regardless of version. Require `kwin` to match the build's repository and full version.
     Use `alpm_add_pkg` for that `kwin` and each held upgrade. Do not pull in absent members
     just for being in the group. Load each of the seven files with `alpm_pkg_load` (full
     read, configured local-file signature policy) and add it with `alpm_add_pkg`. Only
     those seven may downgrade, from full `pkgrel` ≥ 101 to stock ≤ 99 at the same `pkgver`.
     Call `alpm_sync_sysupgrade(handle, 0)` for the rest of the full system upgrade. It
     skips queued names and does not enable general downgrades (pacman 7.1, `add.c`,
     `remove.c` and `sync.c` in `lib/libalpm/`).
  4. Run `alpm_trans_prepare`. Inspect `alpm_trans_get_add` and `alpm_trans_get_remove`:
     require the seven exact files and exactly the two removals. Check the source repository
     and full version of stock KWin and each held upgrade against step 3. Held members left
     in place must already match their selected versions. Reject skipped upgrades, extra
     removals, other downgrades and unresolved dependencies or conflicts. Never bypass a
     check or rely on `--noconfirm`. Call `alpm_trans_commit` once. Require both success
     and `ALPM_EVENT_TRANSACTION_DONE` (an interrupted commit can return zero, `trans.c`).
     Check every result and release every initialized transaction with `alpm_trans_release`.
  5. Before cleanup, recheck the build's repository order and database digests. Verify that
     `pacman -Qq kwin` prints `kwin` (a plain `-Q` can match a provider), both removals
     are absent, KWin and the held members match step 3's full versions, and the seven
     match the staged AUR versions (`pkgrel` ≤ 99) without `xdata = set=<R>`. Check `kwin=` in
     `usr/share/plasma-fusion/built-against/navigation` against stock KWin's upstream
     version. Only then remove the installer-managed section and key, verify their removal
     and delete the restore record last.

  On build, resolution, prepare, commit or verification failure, stop with the section,
  key and restore record intact. Report the actual package state and how to recover before
  starting Plasma. A commit can fail after removals (`_alpm_sync_commit` in `sync.c`);
  releasing the transaction does not roll it back. If cleanup fails, keep the record,
  report which steps remain and recheck stock before retrying cleanup.

  Plan C must run the installer's actual libalpm helper in disposable roots with `[extra]`
  one series ahead of the installed full set. In the testing and beta fixtures, give the
  higher-priority repository (`[extra-testing]` for testing, `[kde-unstable]` for beta)
  newer versions of both stock `kwin` and a held member than `[extra]` offers.
  Require those versions at prepare and after commit, with another held member from `[extra]`.
  Check that navigation was built against the selected KWin. Repeat without `kwin` in the
  higher-priority repositories and require the build and swap to use `[extra]`'s version.
  In each case trace one prepare and commit covering both removals, stock KWin, dependency-held
  and conflict-held members, the seven same-version downgrades and an unrelated pending
  upgrade. Check an absent member stays absent and verify step 5 and cleanup order. Exercise
  build failure, reordered repositories with unchanged digests, snapshot drift, a missing
  target, a prepare conflict, a queued lower-priority `kwin`, an unexpected removal or
  downgrade, commit failure after removal, failed post-check and interrupted cleanup.
  Assert no installed package changes before commit. Check retained recovery data and
  diagnostics at each failure, including partial changes. A mock or a pair of pacman
  transactions cannot qualify this path.
  With full `0.9.1-157` installed, reject a successful stock build of `0.9.0-1` before
  stopping Plasma, refreshing host databases or starting a transaction. Check the retry
  message and unchanged host. Advance the installed `pkgver` past the staged one between
  preflight and lock and require refusal before prepare. From the original state, retry with
  `0.9.1-1` and `0.9.2-1` separately and require the single verified swap in both cases.
- **The login check reads KWin through `pacman -Q`, which kwin-fusion breaks** (checked on
  plasma-fusion `main` `99d48213`, read-only):
  - `plasma-fusion-gate.sh` queries `pacman -Q` over its package list (`:82`, queried at
    `:1130`). It parses `name version` at `:1142` and keeps only names in that list at `:1158`.
  - On a full-profile machine `pacman -Q kwin` answers `kwin-fusion 6.8.4.pf1-<R>`. That line is
    dropped, so KWin reads as absent.
  - `fusion-config.sh` records the tested versions by running the same check (`deploy`,
    `fusion-config.sh:3212`), so the record holds the same gap. Whether "absent" then holds parts
    off or hides KWin changes from the check is for plan C to establish; it is not verified here.

  **Plan C must:**
  - read `kwin-fusion` as KWin in the login check's pacman query;
  - decide how the fork's version (`6.8.4.pf1`, after the check strips the pkgrel) is compared
    and recorded;
  - add a unit test with a fake pacman whose `-Q kwin` answers `kwin-fusion 6.8.4.pf1-157`,
    expecting KWin read as `6.8.4.pf1` (or plan C's chosen form) and not as absent.

  `plasma-fusion status` (`tools/plasma-fusion` at `99d48213`) reads the running KWin from
  `kwin_wayland --version`. Its only pacman query is `pacman -Q kdecoration` (`:381`), which
  kwin-fusion does not provide, so status is not affected. Plan C should keep it that way, with
  a test that a `kwin` provided by `kwin-fusion` does not change status's KDecoration note. Plan
  D's lane checks that `kwin` is the fork should use `pacman -Qq kwin` = `kwin-fusion`.

**Plan D (lanes) uses:**

- **Candidates sections:** `[plasma-fusion-full-candidates]` and `[plasma-fusion-full-beta]`,
  both with `Server = https://github.com/archledger/plasma-fusion-full-arch/releases/download/candidates`.
- **Which set:** `…/candidates/current-<db>.json` is the set under test. Every set keeps
  `set-<R>.json` and `set-<R>.db`.
  - A database holds one set at a time, so a newer set replaces the one under test. A lane
    reports `set=<R>` only for the set it installed (the installed packages' `xdata =
    set=<R>`).
  - For a repository-key candidate verify Task 9's signed `artifact-<R>.json` against the
    exact snapshot and installed set before reporting success. A set that has left the
    database remains eligible while its bound artifact and approvals are valid (R7, R17).
- **A Qt rebuild that refreshed a record:** while `record-refreshed-by-qt-rebuild` is open for
  live set R, the lane runs on set R from the live section and reports `full-profile/arch` `set=<R>`
  on live's kwin commit (pre-flight R15).
- **VM repositories:** put the selected candidates section first, then the Arch repositories
  of the manifest's `target` in `bin/repos.sh`'s order.
- **Result:** commit status `full-profile/arch` (`success`/`failure`, description exactly
  `set=<R>`) on each of the set's three source commits. Fedora writes `full-profile/fedora` on
  the kwin and Plasma Fusion commits.
  - For promotion, require each result to be available and younger than 90 days. Rerun a
    lane whose approval expired. If the artifact expired, qualify a fresh build (rule 7).
  - A promotion independently rechecks the complete required set of statuses (Task 11,
    rule 1) and copies exactly those verified entries into the live `set.json` (`approval`).
- **Same-source candidates** (record moves, other moves) are under test like any other. A
  record-move candidate targets `testing` for a change still in testing, or `extra` for one
  already there. It keeps live's commits and tags, so its `set=<R>` status on the kwin commit
  is the only further approval it needs. A newer fork `pkgver` needs both lanes even at
  identical commits.
- **Approval:** the lanes test sets built from commits. After they pass, the owner signs
  `v<X.Y.Z>-pf<N>` (kwin) and `v<A.B.C>` (Plasma Fusion) on those same commits. The watch
  checks each tag's signature and that it points at the tested commit before anything reaches
  live.

**Manifest `set.json`, schema 1** (`bin/write-manifest.py`, `arch_repo/manifest.py`). `pins` is
`pins.sh`'s output. `approval` is empty when a set is built. A promotion fills it with the
statuses that approved the set (pre-flight R17), so a live `set.json` keeps its own evidence. A
Qt rebuild's stays empty: it is published without a lane, under the signed tags in `sources`.

```json
{"schema": 1, "set": 157, "kind": "candidate", "target": "testing", "built_from": "commit",
 "signing": "repo",
 "sources": {"kwin": {"repo": "archledger/kwin", "commit": "<40>", "tag": "v6.8.5-pf1"},
             "plasma_fusion": {"repo": "archledger/plasma-fusion", "commit": "<40>",
                               "tag": "v0.9.1"},
             "recipes": {"repo": "archledger/plasma-fusion", "commit": "<40>", "tag": null}},
 "pins": {"qt": "6.12.1", "qt_modules": ["qt6-5compat", "qt6-base", "qt6-declarative",
                                         "qt6-multimedia", "qt6-svg", "qt6-tools"],
          "plasma": "6.8.5", "bounds": ["6.8.0", "6.8.80"],
          "plasma_deps": ["aurorae", "breeze", "kdecoration", "…", "libplasma"],
          "plasma_watched": ["plasma-workspace", "plasma-desktop", "kscreenlocker",
                             "libplasma", "kdecoration"],
          "plasma_group": {"aurorae": "6.8.5", "bluedevil": "1:6.8.5", "kwin": "6.8.5",
                           "plasma-nm": "6.8.5", "…": "…"},
          "plasma_held_depends": ["aurorae", "breeze", "plasma-desktop", "plasma5support",
                                  "plasma-workspace", "systemsettings", "…"],
          "plasma_held_conflicts": ["bluedevil", "discover", "plasma-nm", "plasma-pa", "…"],
          "epoch": {"bluedevil": "1", "print-manager": "1", "spectacle": "1"},
          "so": {"kwin-fusion": ["libdisplay-info.so", "…"],
                 "plasma-fusion-copytext": ["libtesseract.so"]}},
 "built_against": {"qt6-base": "6.12.1", "libplasma": "6.8.5", "plasma-workspace": "6.8.5"},
 "records": {"decoration": {"kdecoration": "6.8.5", "qt": "6.12.1"},
             "navigation": {"kwin": "6.8.5", "qt": "6.12.1"},
             "style": {"kf": "6.32.0", "qt": "6.12.1"}, "…": {}},
 "linked": {"qt6-base": "6.12.1", "kconfig": "6.33.0", "kdecoration": "6.8.5",
            "libinput": "1.30.1", "glibc": "2.43", "…": "…"},
 "image": "docker.io/library/archlinux@sha256:<64>",
 "packages": [{"name": "kwin-fusion", "version": "6.8.5.pf1-157", "arch": "x86_64",
               "file": "kwin-fusion-6.8.5.pf1-157-x86_64.pkg.tar.zst", "sha256": "<64>"}],
 "run_url": "https://github.com/archledger/plasma-fusion-full-arch/actions/runs/<id>",
 "built_at": "2026-12-11T06:00:00Z",
 "approval": []}
```

A promoted set's `approval` entries look like `{"repo": "archledger/kwin", "commit": "<40>",
"context": "full-profile/arch", "state": "success", "description": "set=157", "target_url":
"https://…", "created_at": "2026-12-12T09:00:00Z"}`.

## File structure

archledger/plasma-fusion:

| Path | Responsibility |
|---|---|
| `packaging/arch/kwin-fusion.PKGBUILD` | the fork's KWin; `replaces` kwin |
| `packaging/arch/plasma-fusion-full.PKGBUILD` | the metapackage: exact set, series pins, record |
| `packaging/arch/plasma-fusion-full.install` | deleted (IgnorePkg guidance) |
| `packaging/arch/full-repo/pins.sh` | a build root's Qt modules, Plasma deps, bounds, sonames |
| `packaging/arch/full-repo/stamp.sh` | writes a set's pins, pkgrel, source and xdata into recipes |
| `packaging/arch/full-repo/records.tsv` | each part's record keys: Arch package, login-check comparison |
| `tools/tests/packages/arch-full-stamp.sh` | container test of pins.sh and the stamped recipes |
| `tools/tests/packages/arch-full-pins.sh` | pacman's behaviour with the pins (stubs or a real set) |
| `tools/tests/packages/fixtures/pins-6.8.4.json`, `gate-6.8.4.sh` | the pins and gate fixtures that Tasks 1–3 share |
| `tools/tests/packages/arch-repo-key.sh` | the repository key file matches its documented fingerprint |
| `tools/tests/release-vm/arch-repo-trial.sh`, `test-arch-repo-trial.py` | the trial's VM proof |
| `tools/checks/arch-repo-alive.sh`, `tools/checks/tests/arch-repo-alive-test.sh` | the watch is alive |
| `.github/arch-repo-signing-key.asc` | the repository key's public half |
| `.github/workflows/packages.yml`, `plasma-watch.yml` | jobs `arch-full` and `arch-repo` |

archledger/plasma-fusion-full-arch (new):

| Path | Responsibility |
|---|---|
| `README.md` | the runbook: URLs, sets, dispatching, reading failures, key rotation |
| `recipes.ref`, `image.ref`, `keys/FINGERPRINT`, `keys/never-sign.fpr`, `keys/plasma-fusion-full-arch.asc` | pins |
| `bin/repos.sh` | a target's Arch repositories in pacman.conf |
| `bin/build-set.sh`, `bin/write-manifest.py` | build one set in the container; its manifest |
| `bin/verify-provenance.sh` | `verify-set`: each package's attestation from this run |
| `bin/check-set.sh` | `verify-set`: request, manifest, metadata, group hold and digests |
| `arch_repo/publish.py`, `arch_repo/github.py` | verification, signing checks, assets and reports |
| `bin/sign-set.sh` | sign packages and the database (repository key or throwaway) |
| `bin/publish-candidates.sh`, `bin/publish-live.sh`, `bin/promote.sh` | release assets |
| `bin/resolve.sh`, `bin/arch-versions.sh` | pacman's resolution and versions against Arch |
| `bin/make-repo-key.sh` | the owner's key generation and secret upload |
| `bin/watch.py`, `bin/report.sh` | gather, decide, report |
| `arch_repo/versions.py`, `manifest.py`, `pkgbuild.py`, `tags.py`, `gather.py`, `decide.py` | logic |
| `bin/verify-tag.py`, `keys/release-signing-key.asc` | each of the owner's signed tags (the fork's and Plasma Fusion's) on its tested commit |
| `tests/` | unittest modules, shell unit tests, fixtures |
| `.github/workflows/checks.yml`, `commits.yml`, `build.yml`, `watch.yml` | CI |

---

### Task 1: Pins and the kwin-fusion recipe

**Files:**
- Modify: `packaging/arch/kwin-fusion.PKGBUILD:5-40`
- Create: `packaging/arch/full-repo/pins.sh`, `packaging/arch/full-repo/stamp.sh`
  (subcommands `pkgver-of-tag`, `bounds`, `kwin-fusion`), `packaging/arch/full-repo/rules.sh`
- Create: `tools/tests/packages/arch-full-stamp.sh`,
  `tools/tests/packages/fixtures/pins-6.8.4.json`, `tools/tests/packages/fixtures/gate-6.8.4.sh`
- Modify: `docs/parts/system.md:38` (rows for the recipe, `pins.sh` and `stamp.sh`),
  `docs/full-profile.md:41`, `REUSE.toml` (the "plain data" CC0-1.0 annotation gains
  `tools/tests/packages/fixtures/*.json`, which cannot carry a header)

**Interfaces:**
- Produces: `rules.sh`, the one copy of the version rules (pre-flight R18). It only defines
  functions: sourcing it prints nothing, runs nothing and reads no file. `stamp.sh` sources
  it, and the dedicated repository's `check-set.sh` sources a byte-identical copy (Task 7):
  - `pf_pkgver_of_tag TAG` and `pf_bounds VERSION`, the two subcommands below;
  - `pf_bound_words NAME EPOCH MIN MAX` prints `NAME>=E:MIN NAME<E:MAX`, and `pf_conflict_word
    NAME EPOCH MAX` prints `NAME>=E:MAX`. `E:` is written only for a non-empty epoch other
    than 0.
- Produces: `stamp.sh pkgver-of-tag TAG` prints `X.Y.Z[.W].pfN`. It exits 2 unless the tag
  matches `^v([0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?)-pf([1-9][0-9]*)$` (build-fork-rpm.sh's form).
- Produces: `stamp.sh bounds VERSION` prints `MIN MAX`. MAX is always the series' own `X.Y.80`
  and is never computed as `X.(Y+1)`.
  - For `a.b.c` with c < 80 (series a.b) it prints `a.b.0 a.b.80`.
  - With c >= 80 (a pre-release of series a.(b+1)) it prints `a.b.80 a.(b+1).80`.
  - It exits 2 when b >= 80 or the version has fewer than three numeric parts (a major
    prerelease is set by hand).
- Produces: `pins.sh --kwin-pkgbuild FILE --pf-pkgbuild FILE --gate FILE` writes `pins` plus
  `built_against` as JSON (shape above) from the sync databases of the configured repositories
  (`pacman -Si`). It needs no installed Plasma. `--gate` is the login check
  (`tools/device/gate/plasma-fusion-gate.sh`) of the Plasma Fusion source being built: the one
  that will run on the machine.
  - `qt`: the upstream version of `qt6-base`.
  - `qt_modules`: every `qt6-*` in kwin-fusion's and the compiled packages' depends, plus
    `qt6-base`.
  - `plasma`: the upstream version of `plasma-workspace`. `bounds` is `stamp.sh bounds
    $plasma`.
  - `plasma_group`: `{name: version}` for every member of `pacman -Sgq plasma` in the target's
    repositories, with the version from `pacman -Si` (upstream: epoch kept, pkgrel dropped).
    - Each member's version without the epoch must be within `bounds`. A member outside them
      exits 2 (`<name> <version> is in the plasma group but not in the <series> series`).
    - An empty group exits 2 too.
  - `plasma_deps`: the kwin-fusion depends that are group members, without `kwin`. This replaces
    the version-in-series guess; today both give the same ten.
  - `plasma_watched`: the names in the gate's `DB_PACKAGES[pacman]="…"` line, read as text and
    never sourced or run, without `kwin` and without names in `qt_modules`. **Subset check:**
    each must be a `plasma_group` member, else exit 2 (`the login check watches <name>, which
    is not in Arch's plasma group: decide how the metapackage covers it`). A gate file without
    exactly one such line of plain words also exits 2.
  - `plasma_held_depends`: the group members (without `kwin`) that kwin-fusion or any of the
    seven depends on (from their `.SRCINFO`), plus `plasma_watched`.
  - `plasma_held_conflicts`: every other group member, without `kwin`.
  - `epoch[name]` for every group member whose version has one. Every bound and conflict for
    that name carries it.
  - `so[pkg]`: for each compiled package, its depends' provides that match `*.so=*`, without
    the version.
  - `built_against`: the upstream version, from the sync database, of every `qt_modules` and
    `plasma_held_depends` name.
- Produces: `stamp.sh kwin-fusion --pins FILE --tag TAG --commit SHA --from tag|commit
  --recipes SHA --pkgrel R IN OUT`.
  - It sets `_upstream`, `_pfnum` and `pkgrel`.
  - It rewrites `depends`: each `qt6-*` becomes `'qt6-*=<qt>'`; each `plasma_deps` name becomes
    `'name>=E:MIN'` and `'name<E:MAX'` (with the name's epoch, if any); `so[kwin-fusion]` names
    are appended. Values are written literally, never as variables.
  - It sets `xdata=("source=archledger/kwin@SHA" "recipes=SHA" "set=R")`.
  - With `--from commit`: `source=("kwin-fusion::git+https://github.com/archledger/kwin.git#commit=SHA")`
    and no `validpgpkeys`. With `--from tag`: `#tag=TAG?signed`, and the release key in
    `validpgpkeys`.
  - Exits 2 on a commit that is not 40 lowercase hex, an R not matching `^[1-9][0-9]*$`, a pins
    file missing a key, or a target line that is missing or appears twice.
- Produces: the recipe keeps `provides=("kwin=$pkgver")` and `conflicts=(kwin)` and adds
  `replaces=(kwin)`. Its plain depends follow Arch's `kwin`.
- **makepkg runs as `builder`** (pre-flight R2). makepkg exits 10 (`E_ROOT`, `makepkg:1240`)
  as root before it reads `--printsrcinfo`, and `build-set.sh` runs as root (Task 6). So
  `pins.sh` and every `stamp.sh` subcommand call makepkg (`.SRCINFO` reads and the stamp's
  self-checks alike) only through one shell function, `run_makepkg`:
  - it copies the PKGBUILD into a new `mktemp -d` directory and runs makepkg there;
  - as root (`EUID` 0), it first `chown -R`s that directory to `${PF_MAKEPKG_USER:-builder}`,
    then runs `runuser -u "$user" -- makepkg …` (`runuser` is util-linux's, part of `base`);
  - as any other user, it runs makepkg directly;
  - a missing user exits 2, `no user <name> to run makepkg`. The scripts never create the
    user: the test and `build-set.sh` (Task 6, step 2) run `useradd -m builder` first.
- **How the stamp edits a recipe** (pre-flight R3; every subcommand, Tasks 1 and 2):
  - One-line top-level variables (`_upstream`, `_pfnum`, `pkgrel`, `source`, `validpgpkeys`,
    `xdata`) are matched at `^name=` and must appear exactly once. `xdata` is added after the
    `pkgrel=` line when absent; `--from commit` deletes the `validpgpkeys=` line.
  - Arrays (`depends`, `conflicts`) are rewritten as whole blocks: from the line whose first
    word starts `depends=(` (or `conflicts=(`) to the line with the closing `)` outside quotes,
    across lines, at top level or inside one `package_<name>()`.
  - The accepted tokens are the forms today's recipes use:
    - a plain name (`kdecoration`, `qt6-base`);
    - a name in single or double quotes (`'kwin'`);
    - `NAME OP VERSION` with OP `=`, `>=`, `<=`, `>` or `<`, in single quotes
      (`'breeze-icons>=6.30'`), or unquoted for `=` alone;
    - exactly `"NAME=$pkgver"` or `"NAME=${pkgver}"` (`"plasma-fusion=$pkgver"`), the only
      expansion allowed.
  - Anything else in a block exits 2, naming the line: another `$`, a backquote, `$(`,
    `"${…[@]}"`, a comment, a backslash continuation, or two blocks of one array in one scope.
  - The block is written back whole, keeping the token order. A replaced token stays in place
    (`libplasma` becomes `'libplasma>=6.8.0' 'libplasma<6.8.80'`), and added tokens go at the
    end, sorted. Every token holding an operator is single-quoted; the `$pkgver` form stays as
    written. Lines wrap at 100 columns, with continuation lines aligned after the `(`.
- Produces: the fixtures that Tasks 1–3 share (pre-flight R11):
  - `fixtures/gate-6.8.4.sh` holds an SPDX header and one `DB_PACKAGES[pacman]="…"` line: the
    real gate's names (line 82) plus `powerdevil`, a group member that no recipe depends on.
  - `fixtures/pins-6.8.4.json`, the one pins fixture:
    - `qt` 6.12.1 with the six `qt_modules` of the manifest example; `plasma` 6.8.4 and
      `bounds` `["6.8.0", "6.8.80"]`;
    - `plasma_group`: `kwin`; the ten `plasma_deps` (aurorae, breeze, kdecoration,
      kglobalacceld, knighttime, kscreenlocker, kwayland, libplasma, milou,
      plasma-activities); `plasma-workspace`, `plasma-desktop`, `plasma5support`,
      `systemsettings`, `layer-shell-qt`, `powerdevil`, `plasma-nm`, `plasma-pa`; all at
      6.8.4, and `bluedevil` at `1:6.8.4`;
    - `plasma_watched`: the gate fixture's names without `kwin` and the Qt modules;
    - `plasma_held_depends`: the ten, the five that the seven add (`plasma-workspace`,
      `plasma-desktop`, `plasma5support`, `systemsettings`, `layer-shell-qt`) and `powerdevil`,
      sixteen names;
    - `plasma_held_conflicts`: `bluedevil`, `plasma-nm` and `plasma-pa`; `epoch`:
      `{"bluedevil": "1"}`;
    - `so`: `{"kwin-fusion": ["libinput.so"], "plasma-fusion-copytext": ["libtesseract.so"]}`;
    - `built_against`: each `qt_modules` and `plasma_held_depends` name at its version above.

- [ ] **Step 1: Write the failing test.** `arch-full-stamp.sh` runs as root in
  `archlinux:base`: it runs `pacman -Sy`, installs `base-devel` and runs `useradd -m builder`.
  It calls `pins.sh` and `stamp.sh` as root; they run makepkg as `builder` themselves, and the
  test reads `.SRCINFO` the same way. Fixture recipes and fixture repositories other than the
  two shared fixture files are generated inside the test. Its checks:
  - `check_pkgver_of_tag`: `v6.8.4-pf1` gives `6.8.4.pf1`; `v6.8.4.1-pf2` gives `6.8.4.1.pf2`;
    `v6.8-pf1` and `v6.8.4-pf0` exit 2.
  - `check_bounds`:
    - `6.8.4` and `6.8.5.1` give `6.8.0 6.8.80`;
    - `6.8.80`, `6.8.90` and `6.8.91` give `6.8.80 6.9.80`;
    - `6.9.0` gives `6.9.0 6.9.80`, not `6.10`;
    - `6.10.2` gives `6.10.0 6.10.80`;
    - `5.90.0` and `6.8` exit 2;
    - `vercmp 6.8.90 6.8.80` is 1 and `vercmp 6.8.5 6.8.80` is -1.
  - `check_kwin_candidate`: stamp with `fixtures/pins-6.8.4.json` (qt 6.12.1, plasma 6.8.4,
    the ten Plasma deps, `libinput.so`), `--tag v6.8.5-pf1 --commit <a> --from commit --recipes <b>
    --pkgrel 157`. The `.SRCINFO` has:
    - `pkgver = 6.8.5.pf1` and `pkgrel = 157`;
    - `depends = qt6-base=6.12.1`, likewise for qt6-5compat, qt6-declarative, qt6-svg and
      qt6-tools, and no unpinned `qt6-*`;
    - `depends = libplasma>=6.8.0` and `depends = libplasma<6.8.80`, likewise for each of the
      ten, and no `plasma-workspace`;
    - `depends = libinput.so`;
    - `provides = kwin=6.8.5.pf1`, `conflicts = kwin`, `replaces = kwin`;
    - `xdata = source=archledger/kwin@<a>`, `xdata = recipes=<b>`, `xdata = set=157`;
    - the commit source, and no `validpgpkeys`.
  - `check_kwin_tag_build`: with `--from tag`, `#tag=v6.8.5-pf1?signed` and `validpgpkeys =
    F35053398E3C80FE20891B82C10B8492BD7F30C6`.
  - `check_kwin_refuses`: commit `abc`, `--pkgrel 1.full1` and a pins file without `qt` each
    exit 2.
  - `check_kwin_depends_cover_arch`: every name in `pacman -Si kwin`'s "Depends On" is a
    kwin-fusion depends name (version suffix stripped). It prints the missing names.
  - `check_makepkg_runs_as_builder_under_root` (pre-flight R2), run as root:
    - the real `makepkg --printsrcinfo`, called as root in the same container, exits 10;
    - with a `makepkg` wrapper first in `PATH` that logs `id -un` and then runs the real one,
      `pins.sh` and `stamp.sh kwin-fusion` exit 0, and every logged user is `builder`;
    - with `PF_MAKEPKG_USER=nosuchuser`, both exit 2 with `no user nosuchuser to run
      makepkg`.
  - `check_stamp_rewrites_multiline_blocks` (pre-flight R3): the recipe's `depends` spans
    several lines. The stamped file has exactly one `depends=(` block, every bound
    single-quoted, no line over 100 columns, and `bash -n` passes. Its `.SRCINFO` depends
    equal the expected list.
  - `check_rules_library_is_pure`: `bash -n` passes; sourcing `rules.sh` in `env -i bash`
    prints nothing and defines only `pf_*` functions; `pf_bound_words bluedevil 1 6.8.0 6.8.80`
    gives `bluedevil>=1:6.8.0 bluedevil<1:6.8.80`, and an epoch of `0` or empty gives no
    `E:`.
  - `check_stamp_refuses_unknown_tokens`: fixture recipes whose `depends` block holds
    `"${_deps[@]}"`, a backquoted command, `$(echo x)`, a `# comment` or `"x=$pkgrel"` each
    exit 2 and name the line.
  - `check_pins_from_current_arch` (sync databases, stable facts only):
    - `qt6-base` is in `qt_modules`, and so is every `qt6-*` of Arch's kwin;
    - `libplasma` and `kdecoration` are in `plasma_deps`, and `kconfig` (Frameworks) and
      `plasma-workspace` are not;
    - `bounds` equals `stamp.sh bounds <plasma-workspace upstream>`;
    - `so["kwin-fusion"]` contains `libinput.so` (libinput provides `libinput.so=10-64`);
    - `plasma_watched`, from the tree's own `tools/device/gate/plasma-fusion-gate.sh`, is
      exactly that file's `DB_PACKAGES[pacman]` names without `kwin` and the `qt6-*` modules.
      The test parses the line itself and compares, so a name added to the gate shows up here;
    - `plasma_group`'s names equal `pacman -Sgq plasma`; `plasma_held_depends` and
      `plasma_held_conflicts` are disjoint, contain no `kwin`, and together are the group
      without `kwin`;
    - `plasma_held_depends` contains `plasma-desktop`, `plasma5support`, `systemsettings`,
      `layer-shell-qt` and every `plasma_watched` name, and `plasma_held_conflicts` contains
      `plasma-nm`;
    - `epoch["bluedevil"] == "1"` (bluedevil is `1:6.8.4-1` in `[extra]` today).
  - `check_pins_gate_refusals`, each exiting 2:
    - a gate fixture whose pacman list adds `kconfig` (Frameworks, not in the `plasma` group);
    - a gate fixture with no `[pacman]=` line;
    - one whose line holds `$(…)`.
  - `check_pins_group_refusals`, each exiting 2: a fixture repository whose `plasma` group has
    a member at `6.9.0` (outside the series), and one with no `plasma` group.
  - `check_pins_epoch_is_not_outside_the_series`: a fixture member at `1:6.8.4` is accepted
    (the series is judged without the epoch), and `epoch` records `1`.
- [ ] **Step 2: Run it and see it fail.**
  `podman run --rm -v "$PWD:/src:ro,z" docker.io/library/archlinux:base bash /src/tools/tests/packages/arch-full-stamp.sh`
  Expected: FAIL, `stamp.sh: No such file or directory`.
- [ ] **Step 3: Implement.** `pins.sh` reads `.SRCINFO` (`makepkg --printsrcinfo`, through
  `run_makepkg`) for the depends of each package and `pacman -Si` for versions and provides.
  `stamp.sh` edits recipes by the rules above: one-line variables at `^name=` (build-fork-rpm.sh's
  approach) and `depends` and `conflicts` as whole blocks. The recipe's depends become Arch's
  kwin `6.8.4-1` list (63 plain names, over several lines). The header comment says it is the full
  repository's recipe, built by archledger/plasma-fusion-full-arch, and that the AUR is not its
  channel.
- [ ] **Step 4: Run it and see it pass.** Expected: `arch-full-stamp: ok`. Then remove
  `replaces=(kwin)` and confirm `check_kwin_candidate` fails, then restore it. Compute MAX as
  `a.(b+1)` and confirm `check_bounds` fails, then restore it. Make `run_makepkg` call makepkg
  directly and confirm `check_makepkg_runs_as_builder_under_root` fails with exit 10, then
  restore it.
- [ ] **Step 5: Docs and commit.** Update system.md and full-profile.md's kwin-fusion row
  (built by the repository, not scaffolding). Commit: `Pin the fork's KWin to its Qt and
  Plasma series on Arch`.

### Task 2: Full builds of the seven packages and the metapackage

**Files:**
- Modify: `packaging/arch/full-repo/stamp.sh` (subcommands `plasma-fusion`, `full`),
  `tools/tests/packages/arch-full-stamp.sh`
- Modify: `packaging/arch/plasma-fusion-full.PKGBUILD` (all)
- Delete: `packaging/arch/plasma-fusion-full.install`
- Create: `packaging/arch/full-repo/records.tsv`
- Modify: `docs/full-profile.md:42`, `docs/parts/system.md`, `docs/RELEASING.md:140-143` (the
  AUR step: `pkgrel` stays ≤ 99), `docs/parts/gate.md` (one line: a change to how the check
  compares a part's built-against record, such as #301's KF minimum for the style, changes its
  `records.tsv` row in the same pull request; the decoration's row follows the design, since
  the check does not read that record, #305)

**Interfaces:**
- Consumes: `pins.sh` and `stamp.sh` (Task 1).
- Produces: `stamp.sh plasma-fusion --pins FILE --commit SHA --from tag|commit --recipes SHA
  --pkgrel R IN OUT`, for Plasma Fusion's own PKGBUILD at the source commit (the layout of
  0.9.0 and later; main is 0.9.1).
  - It sets `pkgrel` and `xdata` (`source=archledger/plasma-fusion@SHA`) and switches the
    source as in Task 1. With `--from commit` the source is `#commit=SHA` and the
    `validpgpkeys=` line is deleted. With `--from tag` it is the stock PKGBUILD's own
    `#tag=v${pkgver}?signed`, with the release key in `validpgpkeys`, so makepkg checks the
    tag's signature.
  - Inside each `package_<name>()` whose body does not set `arch=(any)` (the compiled ones),
    it rewrites the `depends=(…)` block by Task 1's rules: every `qt6-*` token becomes
    `'qt6-*=<qt>'`, `'qt6-base=<qt>'` is added when absent (values written literally), and
    that package's `so[<name>]` names are appended. The block starts with the quoted
    `"plasma-fusion=$pkgver"` and spans lines (`PKGBUILD:91,98,106,114,129,136`); that token
    stays as written.
  - **No AUR hook** (pre-flight R1): in `package_plasma-fusion()` it deletes the two `install`
    lines naming `packaging/arch/plasma-fusion-rebuild.hook` and
    `packaging/arch/plasma-fusion-rebuild` (`PKGBUILD:82-83`), and the comment line just above
    them. Either line missing, or present more than once, exits 2.
  - Afterwards it checks its own work through `.SRCINFO`: every compiled package has
    `qt6-base=$qt` and no unpinned `qt6-*`, and `plasma-fusion` (`any`) has no pinned `qt6-*`.
    Otherwise it exits 2, so a future PKGBUILD layout fails loudly.
- Produces: `stamp.sh full --pins FILE --pf-pkgbuild FILE --gate FILE --kwin VERSION-REL
  --kwin-tag TAG --recipes SHA --pkgrel R IN OUT`. `--gate` is the same login check file
  `pins.sh` read.
  - `pkgver` is FILE's `pkgver`, and `_pf_packages` is FILE's `pkgname` array.
  - `depends` holds each `NAME=${pkgver}-R`, `kwin-fusion=VERSION-REL`, and `NAME>=E:MIN` and
    `NAME<E:MAX` for each name in `plasma_held_depends` (spec B, `e2429500`: every group member
    the set depends on or the login check watches). Today that is the ten, `plasma-workspace`,
    `plasma-desktop`, `plasma5support`, `systemsettings` and `layer-shell-qt`.
  - `conflicts` holds `NAME>=E:MAX` for each name in `plasma_held_conflicts` (every other group
    member). It holds an installed one at the series and never installs an absent one.
  - E is the name's own epoch (`epoch[name]`), written only when it is not 0, for example
    `bluedevil>=1:6.8.80`.
  - **Coverage** (the gate cross-check, now a subset check): before writing, it checks two
    things, and exits 2 otherwise:
    - every `plasma_group` member other than `kwin` is in exactly one of the two lists;
    - every name in the gate's `DB_PACKAGES[pacman]` is in `plasma_held_depends`, or is `kwin`
      (covered by `kwin-fusion=VERSION-REL`, which provides it), or is a pinned Qt module
      (`qt_modules`).
  - `xdata` is `source=archledger/plasma-fusion@<recipes>`, `recipes=…`, `set=R`.
  - `package()` installs `/usr/share/plasma-fusion/full-profile` (0644) with
    `kwin=VERSION-REL` and `tag=TAG`: Fedora's path and keys, which `tools/plasma-fusion`
    already reads.
  - No `install=`, no IgnorePkg text, `arch=(any)`.
- Produces: `packaging/arch/full-repo/records.tsv`, tab-separated with an SPDX header, columns
  `part key package mode`. Mode is one of:
  - `exact`: the part is bound to that exact version, so a change needs a rebuild through the
    lane. Today that is the design's decoration/KDecoration rule;
  - `pinned`: covered by the Qt pins;
  - `set`: rebuilt with every set;
  - `ignore`: recorded only; a change needs no rebuild. Since plasma-fusion #301 (`f423699e`)
    the style's `kf` is one: the login check keeps the style on for the same or a newer KF. A
    style built against a newer KF than `[extra]` has is kept from live by the linked-version
    check at promotion (Tasks 6, 10 and 11).

  Rows today:

  ```
  decoration kdecoration kdecoration exact
  style      kf          kconfig     ignore
  navigation kwin        kwin-fusion set
  settings   kf          kconfig     ignore
  quicklook  kf          kio         ignore
  copytext   kf          ki18n       ignore
  *          qt          qt6-base    pinned
  ```

  `build-set.sh` reads each part's record values from the built packages into the manifest's
  `records` (Task 6, step 10). The watch asks Arch only for the packages of `exact` and
  `ignore` rows; a `set` row names `kwin-fusion`, which no Arch repository has (Task 11).

- [ ] **Step 1: Write the failing tests** (in `arch-full-stamp.sh`; the Plasma Fusion fixture is
  `packaging/arch/PKGBUILD`, the pins and gate fixtures are Task 1's, and the other fixtures,
  such as a variable-depends recipe and a part writing `foo=`, are generated inside the test).
  The tests never write a version literally: they read the fixture's `pkgver` as `PFV`
  (`sed -n 's/^pkgver=//p'`; 0.9.1 on main today), so a release does not break them
  (pre-flight R4).
  - `check_records_table_covers_every_record`: every key written to `built-against` by the
    `CMakeLists.txt` of each part the PKGBUILD builds has exactly one row for its part (or
    `*`). Tested both ways: a fixture part writing `foo=` with no row fails, and a row for a
    key no part writes fails. Each row's package exists in the sync database (`pacman -Si`).
  - `check_pf_qt_pins`:
    - decoration and style have `depends = qt6-base=6.12.1`;
    - settings and navigation have `qt6-base=6.12.1` and `qt6-declarative=6.12.1`;
    - quicklook has `qt6-multimedia=6.12.1`;
    - `plasma-fusion` still has a plain `qt6-declarative`.
  - `check_pf_so_deps`: with a fixture `so` of `{"plasma-fusion-copytext":
    ["libtesseract.so"]}`, copytext has `depends = libtesseract.so`.
  - `check_pf_xdata_and_pkgrel`: every split package has `pkgrel = 157` and `xdata =
    source=archledger/plasma-fusion@<a>`.
  - `check_pf_source_forms`: `--from commit` gives `source =
    plasma-fusion::git+https://github.com/archledger/plasma-fusion.git#commit=<a>` and no
    `validpgpkeys`. `--from tag` gives `#tag=v${PFV}?signed` and `validpgpkeys =
    F35053398E3C80FE20891B82C10B8492BD7F30C6`.
  - `check_pf_rewrites_the_real_depends_blocks` (pre-flight R3): stamping the real PKGBUILD
    exits 0. Each compiled package's `.SRCINFO` depends are its stock depends, in order, with
    `plasma-fusion=${PFV}` first, the Qt modules pinned and the `so` names appended.
    `plasma-fusion` keeps `breeze-icons>=6.30`. The stamped file passes `bash -n` and has no
    line over 100 columns.
  - `check_pf_full_build_drops_the_hook` (pre-flight R1): the stamped PKGBUILD has no line
    naming `plasma-fusion-rebuild`, and `bash -n` passes. A fixture without the two hook lines,
    and one with them twice, each exit 2.
  - `check_stock_pkgbuild_keeps_the_hook`: the stock PKGBUILD still installs both files; the
    AUR keeps the hook and `arch-hook-unit.sh` is unchanged.
  - `check_pf_stamp_refuses_unknown_layout`: a fixture PKGBUILD whose compiled package's
    depends come from a variable (`depends=("${_deps[@]}")`) exits 2.
  - `check_full_depends` (`--kwin 6.8.4.pf1-157 --kwin-tag v6.8.4-pf1 --pkgrel 157`, with
    Task 1's pins and gate fixtures). The test computes every expected name from the fixture,
    with no literal list (pre-flight R11):
    - The sorted depends are exactly the seven `NAME=${PFV}-157`,
      `kwin-fusion=6.8.4.pf1-157`, and `NAME>=E:6.8.0` and `NAME<E:6.8.80` for each name in
      the fixture's `plasma_held_depends`.
    - The conflicts are exactly `NAME>=E:6.8.80` for each name in the fixture's
      `plasma_group`, less `plasma_held_depends` and `kwin`.
    - E is written only for names in the fixture's `epoch`. `arch = any`, and there is no
      `install =`.
  - `check_full_holds_the_whole_group`: with `pins.sh` run on the current sync database, every
    `pacman -Sgq plasma` member other than `kwin` appears in the stamped `.SRCINFO` exactly once.
    Either both bounds are among the depends, or `>=E:6.8.80` is among the conflicts.
  - `check_full_covers_the_login_checks_packages` (the subset check; no drift):
    - The test reads `DB_PACKAGES[pacman]` from the tree's
      `tools/device/gate/plasma-fusion-gate.sh` itself (a `sed` of the `[pacman]="…"` line,
      not a copy).
    - For every name it asserts the stamped `.SRCINFO` has `depends = NAME>=6.8.0` and
      `depends = NAME<6.8.80` (a depends, not a conflict), or `depends = kwin-fusion=…` for
      `kwin`, or that the name is in the pins' `qt_modules`.
    - Mutation: deleting the two `plasma-desktop` bound lines from the stamped `.SRCINFO`
      makes the check fail. Dropping `plasma-desktop` from the pins instead makes `stamp.sh
      full` exit 2 at its own coverage check, before this check's assertions run.
  - `check_full_refuses_an_uncovered_member`, each exiting 2:
    - a pins file whose `plasma_watched` lacks a gate name, used with that gate file;
    - a pins file where a group member is in neither held list;
    - a pins file where a member is in both.
  - `check_full_carries_epochs`: a fixture `bluedevil` with epoch 1 among the depended-on gives
    `bluedevil>=1:6.8.0` and `bluedevil<1:6.8.80`; among the conflicted it gives
    `bluedevil>=1:6.8.80`. Without the epoch it fails (`vercmp 1:6.8.4 6.8.80` is 1).
  - `check_full_record`: `makepkg` the stamped metapackage (no sources). `bsdtar -xOf <pkg>
    usr/share/plasma-fusion/full-profile` equals `kwin=6.8.4.pf1-157` and `tag=v6.8.4-pf1`.
  - `check_stock_pkgbuild_never_names_the_fork`: the `.SRCINFO` of `packaging/arch/PKGBUILD`
    has no `kwin-fusion` and no `replaces` (ADR 0001).
  - `check_aur_pkgrel_below_full_range`: its `pkgrel` is an integer ≤ 99, and `vercmp
    ${PFV}-99 ${PFV}-101` is -1.
  - `check_makepkg_runs_as_builder_under_root` (Task 1's check) also covers `stamp.sh
    plasma-fusion` and `stamp.sh full`.
- [ ] **Step 2: Run it and see it fail.** Use Task 1's command. Expected: FAIL,
  `stamp.sh: unknown command 'plasma-fusion'`.
- [ ] **Step 3: Implement.** The transformer reads the function bodies with awk and rewrites
  each `depends=(…)` block whole, by Task 1's token rules (multi-line blocks, the quoted
  `"plasma-fusion=$pkgver"` and `'breeze-icons>=6.30'` tokens), and deletes the hook lines.
  Rewrite the metapackage, `git rm` the `.install` file, write `records.tsv`, and add the ≤ 99
  rule to RELEASING.md's AUR step (lines 140-143).
- [ ] **Step 4: Run it and see it pass.** Expected: `arch-full-stamp: ok`. Then drop the
  qt6-base addition and confirm `check_pf_qt_pins` fails for settings, then restore it. Keep
  the hook lines and confirm `check_pf_full_build_drops_the_hook` fails, then restore it.
- [ ] **Step 5: Docs and commit.** full-profile.md's metapackage row: the exact set, the series
  pins and the record replace IgnorePkg, and full builds carry no AUR rebuild hook. Commit:
  `Tell full Arch builds from stock ones and pin their Qt`.

### Task 3: Pacman's behaviour with the pins, in CI

**Files:**
- Create: `tools/tests/packages/arch-full-pins.sh`
- Modify: `.github/workflows/packages.yml` (a new job `arch-full` after the `arch` job, lines
  82-98; `tools/device/gate/**` added to both path filters, lines 14-22 and 25-33)
- Modify: `docs/parts/ci.md:13` (the packages row: the new job, and the login check's file
  among its triggers)

**Interfaces:**
- Consumes: `pins.sh` and `stamp.sh` (Tasks 1–2).
- Produces: `arch-full-pins.sh [--stubs WORKDIR] PKGDIR`.
  - PKGDIR holds one set's nine package files. `--stubs` first fills PKGDIR with
    metadata-only packages made from the recipes stamped with Task 1's
    `fixtures/pins-6.8.4.json` and `--gate fixtures/gate-6.8.4.sh`: same names, versions,
    depends (sonames already versioned, as makepkg would write them), provides, conflicts and
    replaces, but no files.
  - **On a real set** (no `--stubs`) the pins come from `PKGDIR/set.json`'s `pins` (pre-flight
    R12), so Task 6 writes the manifest before calling it. It runs 13 checks there:
    `check_set_newer_than_users_qt_waits` needs a second stub set and is stubs-only.
  - Every pacman call uses a temporary root (`-r`, `--dbpath`, `--config`) and `file://`
    repositories: `[fullset]` (the set) and `[arch-next]` (the moved packages a check offers).
  - Task 6 runs it on every real set.
  - **Dummy packages** (pre-flight R10). One generator makes a metadata-only package (a
    `.PKGINFO` and no files) for every name on a `depend` line of the nine `.PKGINFO` files
    that no package of the set is named or provides. Its version:
    - a pinned Qt module (`NAME=V`): `V-1`;
    - a `plasma_group` member: its `plasma_group` version with `-1` (`bluedevil 1:6.8.4-1`);
    - any other name: the version `pacman -Si` gives in the container's sync database, so a
      constraint such as `'breeze-icons>=6.30'` holds.

    A soname dependency (`libinput.so=10-64`) gets no dummy of its own. The plain dependency of
    the same package whose Arch entry (`pacman -Si`) provides that soname gets `provides=` with
    the depend string as written.
  - **The names today** (Arch's `kwin 6.8.4-1` and the 0.9.1 PKGBUILD, read 2026-12-11): 85
    for a real set; the stubs add `powerdevil`, the gate fixture's watched-only member.

    ```
    group (15): aurorae breeze kdecoration kglobalacceld knighttime kscreenlocker kwayland
      layer-shell-qt libplasma milou plasma-activities plasma-desktop plasma-workspace
      plasma5support systemsettings
    Qt (6): qt6-5compat qt6-base qt6-declarative qt6-multimedia qt6-svg qt6-tools
    other (64): bash breeze-icons fontconfig gcc-libs glib2 glibc hicolor-icon-theme
      iio-sensor-proxy kauth kcmutils kcolorscheme kconfig kconfigwidgets kcoreaddons kcrash
      kdbusaddons kdeclarative kglobalaccel kguiaddons ki18n kidletime kio kirigami
      kitemmodels knewstuff knotifications kpackage kquickcharts krunner kservice ksvg
      kwidgetsaddons kwindowsystem kxmlgui lcms2 libcanberra libdisplay-info libdrm libei
      libepoxy libevdev libgcc libinput libpipewire libqaccessibilityclient-qt6 libstdc++
      libxcb libxcvt libxkbcommon mesa pipewire-session-manager polkit python python-pillow
      qqc2-desktop-style syntax-highlighting systemd systemd-libs tesseract util-linux
      vulkan-icd-loader wayland xcb-util-keysyms xcb-util-wm
    ```

    Soname providers: for the stubs, `libinput` (`libinput.so=10-64`) and `tesseract`
    (`libtesseract.so=5-64`); for a real set, the provider of every `so` name (on 2026-12-11:
    lcms2, libcanberra, libdisplay-info, libei, libepoxy, libevdev, libgcc, libinput,
    libpipewire, libstdc++, libxkbcommon, systemd-libs, tesseract, vulkan-icd-loader and
    wayland). The generator, not this list, is what the script uses.
  - **Dummies outside the generator:**
    - stock `kwin` at its `plasma_group` version (`6.8.4-1`) and the seven stock packages at
      `<pkgver>-1` (the AUR builds), with no depends;
    - the conflicted members. Installed: the first two names of `plasma_held_conflicts` in
      sorted order, plus the first with an epoch (stubs: `bluedevil 1:6.8.4-1` and
      `plasma-nm 6.8.4-1`). Absent: the last name (stubs: `plasma-pa`), offered only in
      `[arch-next]`;
    - the moved packages that each check offers in `[arch-next]`.
  - **Starting states.** S0: every generated dummy, stock `kwin`, the stock seven and the
    installed conflicted members, installed with `pacman -U` into the temporary root. S1: S0
    after `check_replaces_kwin_in_one_transaction`'s transaction, saved with `cp -a` and
    restored fresh for every later check.

- [ ] **Step 1: Write the failing test.** The first three checks start from a fresh copy of S0,
  every later one from S1 (above). The names below are the stubs'; on a real set the members
  chosen above stand in for `plasma-nm`, `bluedevil` and `plasma-pa`, and `<pkgver>` and R are
  the set's.
  - `check_dummies_cover_every_dependency`: in S0, `pacman -T` over every `depend` of the nine
    packages prints only the set's own exact pins (the seven `NAME=<pkgver>-R` and
    `kwin-fusion=…`), which no stock build satisfies.
  - `check_replaces_kwin_in_one_transaction`, with no `-dd`: `pacman -Syu --noconfirm
    plasma-fusion-full` exits 0, and pacman.log gains exactly one `transaction started`.
    Afterwards:
    - stock kwin is gone: `pacman -Qq kwin` prints `kwin-fusion` (pacman answers a provided
      name with its provider), and the temporary root's `var/lib/pacman/local/` has no
      `kwin-[0-9]*/` directory;
    - all nine packages are at `-R` (`pacman -Q`): the seven replaced the stock `-1` builds,
      and kwin-fusion and the metapackage are installed;
    - no dummy was removed, and `plasma-pa` is still absent.

    This is the one-transaction promise of the plan C interface.
  - `check_stock_build_cannot_stand_in`: with `[fullset]` lacking `plasma-fusion`, `pacman -S
    --print plasma-fusion-full` exits 1 with exactly one `unable to satisfy dependency` line,
    naming `'plasma-fusion=<pkgver>-R'`. Every other dependency has its dummy, so the stock
    `-1` build is the only `plasma-fusion` there, and it is refused.
  - `check_qt_move_refused`: `[arch-next]` offers `qt6-base` with the pin's last number + 1.
    `pacman -Syu --noconfirm` exits 1; stderr has `breaks dependency 'qt6-base=6.12.1'` with
    `required by kwin-fusion` and `required by plasma-fusion-style`; nothing changes.
  - `check_qt_pkgrel_allowed`: `qt6-base 6.12.1-2` exits 0.
  - `check_series_move_refused`: `libplasma 6.9.0` exits 1 with `breaks dependency
    'libplasma<6.8.80' required by kwin-fusion`. `plasma-workspace 6.9.0` exits 1 with
    `'plasma-workspace<6.8.80' required by plasma-fusion-full`.
  - `check_no_watched_package_moves_alone` (e2429500). For each `plasma_watched` name in turn,
    `[arch-next]` offers only that package at `6.9.0`. `pacman -Syu` exits 1 with `breaks
    dependency '<name><6.8.80' required by plasma-fusion-full`, and nothing changes.
    `plasma-desktop`, which nothing pinned before, is the case that fails without this design
    change. In the stubs, `powerdevil` is held only because the gate fixture watches it.
  - `check_installed_unrelated_member_held_by_its_conflict` (e2429500; the coordinator's case).
    `[arch-next]` offers only `plasma-nm 6.9.0-1`:
    - `pacman -Syu --noconfirm` exits non-zero;
    - stderr has `plasma-nm-6.9.0-1 and plasma-fusion-full-<pkgver>-R are in conflict` and
      `unresolvable package conflicts detected`;
    - afterwards `pacman -Q plasma-fusion-full` still answers, and `plasma-nm` is still
      `6.8.4-1`.

    The same holds for `bluedevil 1:6.9.0-1` against `bluedevil>=1:6.8.80`. This is the runtime
    check of the source reading (the conflict question defaults to no, and `--noconfirm` keeps
    it).
  - `check_conflict_never_installs_an_absent_member`:
    - in S1, after the metapackage's install, `pacman -Q plasma-pa` fails and the local
      database has no `plasma-pa-*` entry;
    - `pacman -S --noconfirm plasma-pa` from `[arch-next]` at `6.8.5-1` installs, because it is
      inside the series;
    - at `6.9.0-1` it exits non-zero with the conflict, and nothing is removed.
  - `check_epoch_member_not_refused_inside_the_series`: `bluedevil 1:6.8.5-1` offered as an
    upgrade installs with exit 0. A conflict written without the epoch would refuse it, so this
    fails with the earlier stamp.
  - `check_bugfix_allowed`: every Plasma dummy at 6.8.5 exits 0, the conflicted members
    included.
  - `check_soname_move_refused`: `libinput` providing only `libinput.so=11-64` exits 1 with
    `breaks dependency 'libinput.so=10-64' required by kwin-fusion`.
  - `check_next_series_prereleases_refused_bugfix_installs` pins the bound `< 6.8.80`, so a
    change of bounds must change this check:
    - with every Plasma dummy at `6.8.90` (6.9 Beta 1), `pacman -Syu --noconfirm` exits 1, with
      `breaks dependency 'libplasma<6.8.80' required by kwin-fusion` and `breaks dependency
      'plasma-workspace<6.8.80' required by plasma-fusion-full`;
    - the same for `6.8.80` (the soft freeze) and `6.8.91`;
    - in the same check, from a fresh copy of S1, every Plasma dummy at `6.8.5` exits 0 and
      installs.
  - `check_set_newer_than_users_qt_waits` (stubs only, Review Focus 1): `[fullset]` offers a
    second stub set pinned one Qt step above the installed one, and no such Qt exists.
    `pacman -Syu` exits 1 with `unable to satisfy dependency 'qt6-base=`, and kwin-fusion keeps
    its version.
- [ ] **Step 2: Run it and see it fail.**
  `podman run --rm -v "$PWD:/src:ro,z" docker.io/library/archlinux:base bash /src/tools/tests/packages/arch-full-pins.sh --stubs /tmp/w /tmp/set`
  Expected: FAIL, `No such file`.
- [ ] **Step 3: Implement the script and the `arch-full` job.** The job is "Arch full-profile
  recipes": `archlinux:base`, timeout 30, `contents: read`. It runs `arch-full-stamp.sh` and
  `arch-full-pins.sh --stubs`. Add `tools/device/gate/**` to the workflow's `pull_request` and
  `push` path filters (pre-flight R18): the stamp reads the gate, so a change to the gate must
  run these checks, or "the two cannot drift" holds only at build time.
- [ ] **Step 4: Run it and see it pass.** Expected: `arch-full-pins: ok (14 checks)` with
  `--stubs`; a real set prints `ok (13 checks)`. Mutations:
  - drop `replaces` and `check_replaces_kwin_in_one_transaction` fails;
  - drop the dummy for `kconfig` and `check_dummies_cover_every_dependency` fails;
  - drop the soname depends and `check_soname_move_refused` fails;
  - stamp bounds `< 6.9` and `check_next_series_prereleases_refused_bugfix_installs` fails;
  - make `stamp.sh full` write bounds only for names that some recipe depends on, skipping a
    held package that no PKGBUILD depends on: `check_no_watched_package_moves_alone` fails for
    `powerdevil` (pre-flight R11). Dropping `plasma-desktop` from `plasma_watched` could not
    fail it, since the stock depends hold `plasma-desktop` anyway;
  - drop the conflicts and `check_installed_unrelated_member_held_by_its_conflict` fails;
  - stamp conflicts without epochs and `check_epoch_member_not_refused_inside_the_series`
    fails.
- [ ] **If the conflict does not behave as the source reading says** (for example, `--noconfirm`
  removes `plasma-fusion-full`, or a conflict installs an absent member), stop. Record the exact
  pacman output in the evidence and report it to the coordinator as a finding against the
  design's conflict rule. Do not invent a workaround in this plan.
- [ ] **Step 5: Run the repository checks and commit.** Run `tools/checks/shellcheck.sh`,
  `reuse lint` and actionlint. Update ci.md. Commit: `Test pacman's behaviour with the Arch full
  profile's pins`. Open the plasma-fusion PR for Tasks 1–3 (the owner merges).

### Task 4: The dedicated repository and its checks

**Files** (archledger/plasma-fusion-full-arch):
- Create: `README.md`, `REUSE.toml`, `LICENSES/GPL-2.0-or-later.txt`, `LICENSES/CC0-1.0.txt`,
  `recipes.ref`, `image.ref`, `keys/never-sign.fpr`, `.github/dependabot.yml`. `REUSE.toml`
  annotates `tests/fixtures/**/*.json` as CC0-1.0 under the owner's copyright (pre-flight R18),
  which covers Task 5's `set-157.json`, Task 7's `attestation-*.json` and Task 11's state
  files: JSON cannot carry a header.
- Create: `.github/workflows/checks.yml`, `.github/workflows/commits.yml` (plasma-fusion's DCO
  and attribution check, same rules)
- Create: `tests/test_workflows.py`, `tests/run-shell-tests.sh`

**Interfaces:**
- Produces: `recipes.ref` holds the merge commit of Tasks 1–3 (40 hex). `image.ref` holds the
  digest of `archlinux:latest` on the day (`podman image inspect --format '{{.Digest}}'`).
  `keys/never-sign.fpr` holds `F35053398E3C80FE20891B82C10B8492BD7F30C6`.
- Produces: the check names `tests`, `lint` and `DCO and attribution`. `tests` runs in
  `archlinux:base` with `python python-yaml github-cli git gnupg shellcheck`; `lint` runs ruff,
  ShellCheck, actionlint, zizmor and `reuse lint`.

- [ ] **Step 1: The owner creates the repository and its settings (approval).**
  - `gh repo create archledger/plasma-fusion-full-arch --public --description "Signed pacman
    repository of the Plasma Fusion full profile"`.
  - `gh api -X PUT repos/archledger/plasma-fusion-full-arch/environments/repo-signing -F
    'deployment_branch_policy[protected_branches]=false' -F
    'deployment_branch_policy[custom_branch_policies]=true'`, then `gh api -X POST
    …/environments/repo-signing/deployment-branch-policies -f name=main -f type=branch`.
    Read it back: `gh api …/environments/repo-signing/deployment-branch-policies --jq
    '.branch_policies[].name'` prints exactly `main`. The workflow tests can check only the
    environment's name, so this readback, kept in the evidence, is the branch policy's check.
  - A `main` ruleset like plasma-fusion's: pull requests, up to date, no force-push or
    deletion, required checks `tests` and `DCO and attribution`, signed commits.
  - Secret scanning and push protection on. Immutable releases stay **off**, because the
    `candidates` prerelease is updated in place.
- [ ] **Step 2: Write the failing tests** (`tests/test_workflows.py`, PyYAML over every
  workflow). The job tests below are not vacuous (pre-flight R18): the module holds
  `EXPECTED_JOBS`, a map from workflow file to the job names that must exist. It is empty
  here; Task 6 adds `build.yml: build, attest`, Task 7 adds `verify-set`, `publish-throwaway`,
  `publish-repo` and `report`, and Task 11 adds `watch.yml: check, dispatch, promote, report`.
  - `test_expected_jobs_exist`: every job in `EXPECTED_JOBS` exists.
  - Each job test below prints the jobs it examined and fails when it examined none while
    `EXPECTED_JOBS` names a job of its kind. Tasks 6, 7 and 11 confirm the printed lists in
    their Step 4, and the reviewer checks them there.
  - `test_actions_pinned_by_full_sha`: every `uses:` matches `@[0-9a-f]{40}`.
  - `test_top_level_permissions_read_only`.
  - `test_signing_secret_only_in_signing_environment`: a job that names
    `secrets.ARCH_REPO_SIGNING_KEY` has `environment: repo-signing`, and no other secret but
    `GITHUB_TOKEN` appears.
  - `test_source_building_jobs_have_no_secret_or_environment`: the job `build` has no
    `secrets.` and no `environment`. Its only permission is `contents: read`.
  - `test_attesting_jobs_build_nothing` (R21): `attest` needs `build` and has exactly
    `contents: read`, `id-token: write` and `attestations: write`. No checkout, build,
    podman, recipes, secrets or environment.
  - `test_signing_jobs_do_not_check_out_or_run_recipes`: a job with `environment:
    repo-signing` has no step running `makepkg`, `podman`, `build-set.sh`, `stamp.sh` or
    `pins.sh`, and checks out only this repository.
  - `test_publishing_jobs_share_concurrency`: every `contents: write` job has `concurrency:
    {group: arch-repo-publish, cancel-in-progress: false}`.
  - `test_publishing_jobs_run_in_the_main_only_environment`: every `contents: write` job has
    `environment: repo-signing`, whose branch policy allows only `main` (spec B).
  - `test_recipes_ref_is_a_full_sha`.
  - `test_image_ref_is_a_digest`: `image.ref` matches
    `^docker\.io/library/archlinux@sha256:[0-9a-f]{64}$`.
- [ ] **Step 3: Run it and see it fail.**
  `podman run --rm -v "$PWD:/r:ro,z" -w /r docker.io/library/archlinux:base sh -c 'pacman -Sy --noconfirm python python-yaml >/dev/null && python -m unittest discover -s tests -v'`
  Expected: FAIL in `test_recipes_ref_is_a_full_sha`. Run `reuse lint` too.
- [ ] **Step 4: Add the files.** README: ADR 0001's separation, URLs, sets, dispatching, the
  `arch-repo` issues; key rotation is a stub until Task 9.
- [ ] **Step 5: Run it and see it pass, then commit.** Commit: `Start the full profile's Arch
  repository`. Open the PR; the owner merges.

### Task 5: Versions, the manifest, a static PKGBUILD reader and the tag check

**Files** (dedicated repository):
- Create: `arch_repo/__init__.py`, `arch_repo/versions.py`, `arch_repo/manifest.py`,
  `arch_repo/pkgbuild.py`, `arch_repo/tags.py`, `bin/write-manifest.py`, `bin/verify-tag.py`
- Create: `keys/release-signing-key.asc` (a copy of plasma-fusion's
  `.github/release-signing-key.asc`, the owner's public release key)
- Create: `tests/test_versions.py`, `tests/test_manifest.py`, `tests/test_pkgbuild.py`,
  `tests/test_tags.py`, `tests/fixtures/set-157.json`, `tests/fixtures/PKGBUILD-0.9.0`

**Interfaces:**
- Produces from `versions.py`:
  - `vercmp(a: str, b: str) -> int` runs pacman's `vercmp`.
  - `upstream(version: str) -> str` drops the pkgrel and keeps any epoch.
  - `within(version: str, bounds: tuple[str, str]) -> bool` is true when min <= v < max.
  - `Dep(name: str, op: str, version: str | None)` and `parse_dep(text: str) -> Dep`.
  - `classify(unsatisfied: list[str], pins: dict) -> Literal["qt", "series", "other"]`:
    `"series"` if any entry is a `<`, `<=`, `>` or `>=` bound on a name in `plasma_deps`,
    `plasma_held_depends` or `plasma_held_conflicts` (pre-flight R13). A conflict that
    `resolve.sh` reports arrives as its `NAME>=E:MAX` string and counts the same. Else `"qt"`
    if all are `=` on `qt_modules`; else `"other"`.
- Produces from `manifest.py`:
  - `Source(repo, commit, tag)`, `Package(name, version, arch, file, sha256)` and `Manifest`
    (schema-1 fields).
  - `Approval(repo, commit, context, state, description, target_url, created_at)` and
    `Manifest.approval: list[Approval]`: empty when built, filled by a promotion (pre-flight
    R17).
  - `expect_text(d: dict[str, str]) -> str` and `parse_expect(text: str) -> dict[str, str]`,
    the one text form of `expect` (pre-flight R18): `NAME=VERSION` pairs sorted by name and
    joined by single spaces, each version upstream (epoch kept, pkgrel dropped), for example
    `qt6-base=6.12.2 qt6-declarative=6.12.2`. No expectation is the empty string, which shows
    as `-` in a run name. `parse_expect` raises `ValueError` on anything else.
  - `load(text: str) -> Manifest` raises `ManifestError`; `dump(m: Manifest) -> str`.
  - `same_sources(a, b) -> bool` compares the three commits.
  - `Manifest.records: dict[str, dict[str, str]]` (part, then key, then value) and
    `Manifest.image: str` (the base image by digest).
  - `Manifest.built_from: Literal["commit", "tag"]`: `commit` for every candidate, `tag` for
    every rebuild.
  - `Manifest.signing: Literal["repo", "throwaway"]`: the build's `signing` input. A promotion
    takes the set from its build artifact, which carries no signature, so this field is what
    keeps a trial set out of live (pre-flight R7; Tasks 7 and 10).
  - `Manifest.linked: dict[str, str]`: each Arch package that owns a library the set links,
    mapped to its upstream version (`upstream()`: epoch kept, pkgrel dropped).
  - `link_gaps(m: Manifest, versions: dict[str, str | None]) -> LinkGaps(behind, past)`, with
    lists of `(package, built, available)`:
    - `behind`: the repository has the package older than the set links, or lacks it
      (`available is None`). The set waits.
    - `past`: the repository has it newer (`vercmp > 0`). The set can never be promoted.
    - Equality is upstream-version equality, so an Arch pkgrel bump is neither.
  - `stale_records(m: Manifest, table: list[RecordRow], versions: dict[str, str | None]) ->
    list[tuple[str, str, str, str]]` lists `(part, key, recorded, available)` for each `exact`
    row whose recorded value differs from the available `pkgver` (R20). CMake records no
    epoch. For this comparison and the reported `available` value, strip any epoch after
    `upstream()` drops `pkgrel`. Keep the epoch for `link_gaps` and `expect_text`.
    - A `None` value (the package is gone from that repository) is skipped: `resolve.sh`
      reports a missing package as an other move.
    - A package absent from `versions` raises `KeyError`, because the watch asks Arch for the
      package of every `exact` and `ignore` row (pre-flight R5).
  - `RecordRow(part, key, package, mode)` and `load_records(text: str) -> list[RecordRow]`, for
    plasma-fusion's `records.tsv`.
  - `DB_LIVE`, `DB_CANDIDATES`, `DB_BETA` and `candidate_db(target: str) -> str`.
- Produces from `pkgbuild.py`: `static_names_and_version(text: str) -> tuple[list[str], str]`
  reads `pkgname=(…)` (plain words, possibly over several lines) and `pkgver=` **without
  executing anything**, and raises `PkgbuildError` on `$`, a backquote, a quote or a
  subshell. `verify-set` uses it.
- Produces from `tags.py` (moved here from Task 11, since Tasks 7, 10 and 11 all use it):
  - `verify_tag(repo_url: str, tag: str, commit: str, keyring: Path, fpr: str) ->
    TagCheck(ok: bool, reason: str)`;
  - the tag must be annotated and resolve to `commit` (the tested commit), and `git
    verify-tag --raw` must give `VALIDSIG` with primary fingerprint `fpr`;
  - it only fetches the tag and runs git and gpg, and never checks out or runs anything from
    the repository;
  - `bin/verify-tag.py REPO_URL TAG COMMIT` is its CLI. It takes the owner's release key from
    `keys/release-signing-key.asc` (committed here, with fingerprint
    `F35053398E3C80FE20891B82C10B8492BD7F30C6` checked on import), and exits 8 with the reason.
- Produces: `bin/write-manifest.py --kind K --target T --signing S --set R --sources FILE
  --pins FILE --records FILE --linked FILE --image REF --run-url URL PKGDIR` writes
  `PKGDIR/set.json`, with `built_from` derived from `--kind`. It moves `pins.sh`'s
  `built_against` out of `pins` to the top level. It hashes each non-debug `*-R-<arch>.pkg.tar.zst`.

- [ ] **Step 1: Write the failing tests:**
  - `test_upstream`: `"1:6.12.1-2"` gives `"1:6.12.1"`; `"6.12.1-1"` gives `"6.12.1"`.
  - `test_vercmp_is_pacmans`: `("6.8.4.pf1", "6.8.4")` is 1, `("6.8.90", "6.8.80")` is 1,
    `("6.12.1", "6.12.1-2")` is 0, `("0.9.0-99", "0.9.0-101")` is -1.
  - `test_within`: `"6.8.5"` is within `("6.8.0", "6.8.80")`; `"6.8.90"` and `"6.9.0"` are
    not; `"6.8.90"` is within `("6.8.80", "6.9.80")`.
  - `test_classify` (with `fixtures/set-157.json`'s pins):
    - `["qt6-base=6.12.1", "qt6-svg=6.12.1"]` gives `"qt"`;
    - `["libplasma<6.8.80"]` gives `"series"`;
    - `["plasma-workspace<6.8.80", "qt6-base=6.12.1"]` gives `"series"`;
    - `["plasma-desktop<6.8.80"]`, `["systemsettings<6.8.80"]` and `["layer-shell-qt>=6.8.0"]`
      (held depends that are not `plasma_deps`) give `"series"`;
    - `["plasma-nm>=6.8.80"]` and `["bluedevil>=1:6.8.80"]` (held conflicts, as `resolve.sh`
      reports them) give `"series"`;
    - `["kconfig>=6.33.0"]` (not a group member) gives `"other"`;
    - `["libinput.so=10-64"]` gives `"other"`;
    - `["qt6-base=6.12.1", "libinput.so=10-64"]` gives `"other"`.
  - `test_load_fixture_roundtrip`.
  - `test_load_rejects`: each of these raises, naming the field:
    - a short commit, `set` 100, a version not ending `-157`, a bad file name, an unknown
      target;
    - `kind="rebuild"` with target `testing`;
    - `kind="candidate"` with `built_from="tag"`;
    - `kind="rebuild"` with `built_from="commit"` or with a `null` kwin or Plasma Fusion tag;
    - a missing `signing`, or one other than `repo` or `throwaway`;
    - a `rebuild` with `signing="throwaway"`.
  - `test_load_rejects_incomplete_set`: the set must hold `kwin-fusion`, `plasma-fusion-full`
    and the seven, all at `-R` (spec D: a fork update rebuilds everything that links KWin).
  - `test_load_rejects_missing_records_or_image`: each of these raises:
    - no `records` entry for `decoration`;
    - an empty or missing `linked`, or an epoch in a CMake record;
    - an `image` that is not `…@sha256:<64 hex>`;
    - an empty `pins.plasma_group`;
    - held lists that overlap, or that together are not the group without `kwin`;
    - an `approval` entry missing a field, or with a `state` other than `success`.
  - `test_expect_text_roundtrip`: `{"qt6-svg": "6.12.2", "qt6-base": "1:6.12.2"}` gives
    `qt6-base=1:6.12.2 qt6-svg=6.12.2` and parses back. `""` gives `{}`. `qt6-base`,
    `a=1  b=2` (two spaces) and `b=1 a=1` (unsorted) raise.
  - `test_link_gaps`, with a set linking `kconfig 6.33.0`:
    - `[extra]` at `6.32.0` gives `behind=[("kconfig", "6.33.0", "6.32.0")]`;
    - `6.33.0-2` (another pkgrel) gives no gaps;
    - `6.34.0` gives `past=[("kconfig", "6.33.0", "6.34.0")]`;
    - no kconfig gives `behind` with `None`;
    - `1:2.0` against `1:2.0-3` gives no gaps, because the epoch is kept.
  - `test_stale_records`:
    - `decoration kdecoration=6.8.4` against `kdecoration 6.8.5-1` gives `[("decoration",
      "kdecoration", "6.8.4", "6.8.5")]`;
    - the same version with another Arch pkgrel gives `[]`;
    - an `ignore` row (`settings kf`, `style kf`) whose package moved gives `[]`, and so do
      `pinned` and `set` rows;
    - `kdecoration: None` gives `[]`, and a `versions` without `kdecoration` raises
      `KeyError`.
  - `test_a_record_never_carries_the_epoch`: against the same record, `1:6.8.4-1` gives
    `[]`; `1:6.8.3-1` reports `6.8.3` as available.
  - `test_static_pkgbuild`: the 0.9.0 fixture gives the seven names and `"0.9.0"`;
    `pkgname=($(echo x))` and `pkgver=$v` raise.
  - `test_tags.py` uses a local repository and a throwaway "owner" key:
    - `test_good_owner_tag`;
    - `test_tag_signed_by_other_key_fails`;
    - `test_tag_on_other_commit_fails`: the tag is signed but points away from the tested
      commit;
    - `test_lightweight_tag_fails`;
    - `test_missing_tag_fails`.
- [ ] **Step 2: Run them and see them fail.** Use the Task 4 command with `git gnupg` added
  to its `pacman -Sy` (pre-flight R18; `test_tags.py` runs `git` and `gpg`, and `vercmp` comes
  with pacman). Expected: FAIL, `ModuleNotFoundError: arch_repo`.
- [ ] **Step 3: Implement.** Use frozen dataclasses and `json`, shell out to `vercmp`, and parse
  PKGBUILDs with regular expressions only.
- [ ] **Step 4: Run them and see them pass,** with the same command.
- [ ] **Step 5: Commit.** `Read sets, versions, PKGBUILD names and tags without running them`.

### Task 6: Building one set in fork CI's Arch image

**Files** (dedicated repository):
- Create: `bin/repos.sh`, `bin/build-set.sh`, `.github/workflows/build.yml` (`build`, `attest`)
- Create: `tests/build-set-unit.sh`, `tests/repos-unit.sh`

**Interfaces:**
- Consumes: `pins.sh`, `stamp.sh` and `arch-full-pins.sh` from the recipes commit (Tasks 1–3),
  and `write-manifest.py` (Task 5).
- Produces: `bin/repos.sh TARGET CONF`. `pacman-conf -c CONF --repo-list` is then `core extra`
  for `extra`; `core-testing core extra-testing extra` for `testing`; and `kde-unstable
  core-testing core extra-testing extra` for `kde-unstable` (the Arch wiki's order).
- Produces: `bin/build-set.sh --kind candidate|rebuild --target T --signing repo|throwaway
  --pkgrel R --kwin-tag TAG --kwin-commit SHA --pf-commit SHA [--pf-tag TAG] --recipes-commit
  SHA --pf-repo DIR [--expect TEXT] --run-url URL --out DIR`, where URL identifies this
  workflow run for the manifest and TEXT is Task 5's `expect` form
  (`qt6-base=6.12.2 qt6-declarative=6.12.2`; empty means none). It runs as root in the
  container. Order:
  1. Validate (exit 2): `rebuild` with a target other than `extra`, without both tags, or with
     `--signing throwaway`; R < 101; a commit that is not 40 hex; a malformed tag or run
     URL; an `--expect` not in that form (`parse_expect`). The source
     form follows from `--kind` alone and cannot be chosen:
     - a **candidate** builds kwin and Plasma Fusion from their commits (`--from commit`), even
       when tags are given; a candidate's `--kwin-tag` only names the version it is to get;
     - a **rebuild** (the only build that goes straight to live) builds both from the owner's
       signed tags (`--from tag`), and makepkg's `?signed` check against the release key must
       pass (exit 5 otherwise).
  2. `repos.sh` and `pacman -Syu`, then `useradd -m builder` unless `id -u builder` succeeds
     (pre-flight R2: makepkg refuses root, and `pins.sh` and `stamp.sh` drop to `builder`).
     With git available, reject a supplied `--pf-tag` other than `v<pkgver>` (exit 2).
  3. Check `--expect` against installed upstream versions, falling back to the sync database
     for uninstalled packages. Exit 3 on a mismatch.
  4. `pins.sh`, called as root, with `--gate` set to a temporary file written by `git -C PF
     show <pf_commit>:tools/device/gate/plasma-fusion-gate.sh`: the login check that ships in
     this set, read as text. It runs after step 2, so `pacman -Sgq plasma` and `pacman -Si`
     read the target's repositories, testing ones included for a candidate. The group and its
     versions go to the manifest (`pins.plasma_group`).
  5. Stamp kwin-fusion and check the source in `.SRCINFO`, including `?signed` and the
     release key for a rebuild. Root installs missing external dependencies. As `builder`,
     fetch, verify and extract with `makepkg --nobuild --noprepare`. Require `HEAD` to equal
     `--kwin-commit` (exit 5 on mismatch) before building that tree with `makepkg --noextract`.
  6. `pacman -Rdd kwin` and `pacman -U` kwin-fusion (container only).
  7. Plasma Fusion's PKGBUILD from `git -C PF show <pf_commit>:packaging/arch/PKGBUILD`, stamped
     and built in the same form: from `--pf-commit` for a candidate, and from Plasma Fusion's
     signed tag `v<A.B.C>` (makepkg's `?signed`) for a rebuild. The same `HEAD` check against
     `--pf-commit` makes sure, for a rebuild, that Plasma Fusion's tag points at the tested
     commit too. Both tags are checked, not only the fork's. Then every `built_against` name
     that is installed in the build root must have that upstream version (exit 3). A name not
     installed by now is linked by no package of the set.
  8. **Link check and linked versions** (exit 6), for every ELF file in every package of the set:
     - each `NEEDED` soname is resolved through the build root's linker cache (`ldconfig -p`),
       and its file's owner found with `pacman -Qo`;
     - omit owners in this set (libkwin, owned by kwin-fusion). A soname missing from the
       cache must resolve to an ELF file in the set, directly or by symlink, else exit 6;
     - every other owner is recorded with its upstream version (`pacman -Q OWNER`, then
       `upstream()`) in the manifest's `linked`. That is what promotion compares with `[extra]`
       (spec B);
     - **Qt pins:** an owner of a `libQt6*` that is not among that package's pinned `qt6-*` is
       exit 6, as before.
  9. **Navigation check** (exit 4): `usr/share/plasma-fusion/built-against/navigation` has
     `kwin=` equal to kwin-fusion's `_upstream`, as Fedora's `%check` does.
  10. **Records:** read every `usr/share/plasma-fusion/built-against/<part>` from the built
      packages. Each key must have a `records.tsv` row (exit 4 otherwise), and the values go to
      the manifest's `records`.
  11. The stamped metapackage (`stamp.sh full --gate` with the same file), built as
      `builder`; then `write-manifest.py` (with `--signing`, `--image` from `image.ref` and
      `--linked` from step 8); then `arch-full-pins.sh OUT`, which reads the pins from
      `OUT/set.json` (pre-flight R12). Refuse changes to the manifest or upload packages
      during the pins check.

  The release public key is imported for makepkg and its fingerprint checked against
  `F350…30C6`. Debug packages go to `OUT/debug/`.
- Produces: `build.yml`, triggered by `workflow_dispatch` with inputs `kind`, `target`,
  `signing` (`repo`/`throwaway`), `kwin_tag`, `kwin_commit`, `pf_commit`, `pf_tag`,
  `recipes_commit` (empty means `recipes.ref`) and `expect` (Task 5's text form). Its
  `run-name`, which may read `inputs` (GitHub's workflow syntax), is `<kind> <target>
  <signing> kwin <kwin_commit> pf <pf_commit> recipes <recipes> expect <expect>`, where:
  - `<recipes>` is `${{ inputs.recipes_commit || 'default' }}`: an empty `recipes_commit`
    shows as `default`, which the watch reads as `recipes.ref` (Task 11, rule 9);
  - `<expect>` is `${{ inputs.expect || '-' }}`.
  - This initial title omits both tag inputs. Task 10 adds the `live_set` input for
    rebuilds. Task 11 includes the tags and rebuild baseline in the workflow title,
    formatter and parser together before using the title for deduplication.

  Job `build`:
  - `ubuntu-24.04`, timeout 240, **no secrets, no environment**. Only `contents: read`.
  - `R = run_number + 100` (`PKGREL_BASE: 100`).
  - It frees disk as fork CI does and checks out archledger/kwin at `kwin_commit` (sparse
    `.github/ci`) and plasma-fusion with `fetch-depth: 0`, neither keeping credentials.
  - `podman build --from "$(cat image.ref)" -f kwin/.github/ci/Containerfile.arch
    kwin/.github/ci` gives the fork CI image for that commit on the digest-pinned base.
  - `build-set.sh` runs in it through `podman run` with an explicit environment only (no
    `--env-host`, no `--env-file`, no `ACTIONS_*`, `GITHUB_TOKEN` or `ACTIONS_ID_TOKEN_*`), so
    the sources' build code cannot reach the runner's token.
  - Before any upload, require `out/` to contain only runner-owned regular files and
    directories. A symlink could otherwise upload a file from the runner.
  - Artifacts: `set-<R>` (packages and set.json) with `retention-days: 90`, the most a public
    repository allows, because a promotion publishes it (pre-flight R7); `debug-<R>`, 14 days.
  - `signing` reaches `build-set.sh --signing`, so the manifest records it.
  - Outputs: decimal `set` and the set upload's `artifact-id` (Task 7).

  Job `attest` (R21):
  - `needs: build`, with only `contents: read`, `id-token: write` and `attestations: write`.
    No checkout, build tools, recipe execution, secrets or environment.
  - Check `needs.build.outputs.set` is digits, download `set-<R>` by name from this run into
    `set/` and repeat the regular-file and ownership checks. One
    `actions/attest-build-provenance@4d101475d8b20a2381f78447822ac1eab6504dd8` (v4.2.2)
    step covers all packages (`subject-path: set/*.pkg.tar.zst`), excluding debug packages.

- [ ] **Step 1: Write the failing tests:**
  - `repos-unit.sh` (in `archlinux:base`): `check_order_extra`, `check_order_testing`,
    `check_order_kde_unstable`.
  - `build-set-unit.sh` (sources `build-set.sh` with `BUILD_SET_LIB=1`; fake `pacman`,
    `readelf`, `git`):
    - `check_rejects_rebuild_against_testing` exits 2, and so does a rebuild with `--signing
      throwaway`.
    - `check_runs_makepkg_as_builder` (pre-flight R2): a fake `runuser` and `makepkg` log
      their calls. Every makepkg call, the stamps' included, runs through `runuser -u
      builder`, and `useradd -m builder` runs once, only when `id -u builder` fails.
    - `check_rejects_low_pkgrel`: 100 exits 2; 101 passes validation.
    - `check_rejects_short_commit` exits 2.
    - `check_rejects_pf_tag_other_than_pkgver` (pre-flight R18): the fake `git show` gives a
      PKGBUILD whose `pkgver` is the fixture's `PFV`. `--pf-tag v${PFV}` passes validation,
      and a tag with the last number raised by one exits 2 with `pf tag … does not name
      pkgver ${PFV}`.
    - `check_expect_rejects_another_text_form`: `--expect "qt6-base"` exits 2.
    - `check_expect_mismatch_exits_3`: fake `qt6-base 6.12.1-1` against `qt6-base=6.12.2`
      exits 3, and the message has `the mirror is behind`.
    - `check_expect_ignores_arch_pkgrel`: `6.12.1-3` against `6.12.1` passes.
    - `check_built_head_mismatch_exits_5`.
    - `check_candidate_builds_from_commits_even_with_tags`: a candidate with `--kwin-tag` and
      `--pf-tag` set calls `stamp.sh kwin-fusion` and `stamp.sh plasma-fusion` with `--from
      commit` (fake `stamp.sh` log).
    - `check_rebuild_builds_from_signed_tags`: a rebuild calls both with `--from tag`.
    - `check_rebuild_refuses_a_tag_on_another_commit`: a fake checkout whose tag resolves to
      another commit exits 5 with `not the tested commit`.
    - `check_rebuild_refuses_an_unsigned_tag`: a fake makepkg failing its `?signed` check
      exits 5.
    - `check_unpinned_qt_link_exits_6`: a fake library links `libQt6Gui.so.6`, owned by
      qt6-base, in a package without a `qt6-base=` depend.
    - `check_linked_versions_reach_the_manifest`: fake `readelf` gives `NEEDED
      libKF6ConfigCore.so.6` and `libkwin.so.6`. Fake `ldconfig -p` and `pacman -Qo` answer
      `kconfig` and `kwin-fusion`, and fake `pacman -Q kconfig` answers `kconfig 6.33.0-1`.
      set.json then has `linked.kconfig == "6.33.0"` and no `kwin-fusion` entry.
    - `check_unresolved_needed_exits_6`: a `NEEDED` that `ldconfig -p` cannot resolve and no
      package of the set provides.
    - `check_navigation_record_mismatch_exits_4`.
    - `check_unlisted_record_key_exits_4`: a fake part records `foo=1`.
    - `check_records_reach_the_manifest`: a fake `decoration` record `kdecoration=6.8.4`
      appears as `records.decoration.kdecoration` in set.json.
    - `check_debug_packages_excluded`.
    - `check_manifest_written_before_the_pins_check` (pre-flight R12): a fake
      `arch-full-pins.sh` finds `OUT/set.json`, with `signing`, when it runs.
  - `test_workflows.py` gains:
    - `test_build_uses_the_pinned_image`: the build step's `podman build` has `--from` reading
      `image.ref`.
    - `test_build_container_gets_no_runner_tokens`: the `podman run` step has no
      `--env-host`, `--env-file`, or `-e`/`--env` naming `ACTIONS_*`, `GITHUB_TOKEN` or
      `ACTIONS_ID_TOKEN_*`.
    - `test_build_guards_out_before_upload_and_attestation`: guards precede both uploads
      in `build` and the attestation in `attest`.
    - `test_build_attests_every_package`: only `attest` runs the pinned action, once, on
      `set/*.pkg.tar.zst` after the download and guard.
    - `test_set_artifact_kept_for_promotion`: the `set-<R>` upload has `retention-days: 90`.
    - `test_run_name_has_defaults`: `run-name` contains `inputs.recipes_commit || 'default'`
      and `inputs.expect || '-'`, and names `signing`.
  - `EXPECTED_JOBS` gains `build.yml: build, attest`.
- [ ] **Step 2: Run them and see them fail.** `bash tests/run-shell-tests.sh` in
  `archlinux:base`. Expected: FAIL, `bin/repos.sh: No such file`.
- [ ] **Step 3: Implement the scripts and the `build` job.** Put attestation in `attest`.
- [ ] **Step 4: Run them and see them pass,** with `test_workflows.py`, actionlint and zizmor.
  Check that Task 4's job tests now examine both `build` and `attest`.
- [ ] **Step 5: Commit.** `Build one full-profile set in fork CI's Arch image`.

### Task 7: The publish gate, signing, and the candidates repository

**Files** (dedicated repository):
- Create: `bin/verify-provenance.sh`, `bin/check-set.sh`, `bin/sign-set.sh`,
  `bin/publish-candidates.sh`, `bin/report.sh`
- Create: `arch_repo/publish.py`, `arch_repo/github.py`
- Modify: `.github/workflows/build.yml` (`verify-set`, `publish-throwaway`, `publish-repo`,
  `report`), `README.md` (provenance: what it proves and its limit)
- Create: `lib/rules.sh`, a byte-identical copy of plasma-fusion's
  `packaging/arch/full-repo/rules.sh` at `recipes.ref` (pre-flight R18)
- Create: `tests/make-fixture-set.sh`, `tests/verify-provenance-unit.sh`,
  `tests/check-set-unit.sh`, `tests/sign-set-unit.sh`, `tests/publish-candidates-unit.sh`,
  `tests/report-unit.sh`, `tests/rules-copy-unit.sh`, `tests/fixtures/attestation-*.json`
  (written by hand in the shape of `gh attestation verify --format json` as checked on
  2026-12-10, with made-up digests and run ids, not copied from real output; covered by Task
  4's `tests/fixtures/**/*.json` REUSE annotation)

**Interfaces:**
- Consumes: the `set-<R>` artifact and its attestation (Task 6), and
  `pkgbuild.static_names_and_version`, `manifest.load` and `bin/verify-tag.py` (Task 5).
- Produces: `bin/verify-provenance.sh --repo OWNER/NAME --run-id ID --run-attempt N --commit
  SHA SETDIR`. For each `*.pkg.tar.zst` it runs `gh attestation verify FILE --repo OWNER/NAME
  --signer-workflow OWNER/NAME/.github/workflows/build.yml --source-ref refs/heads/main
  --source-digest SHA --deny-self-hosted-runners --format json`, then requires an entry whose:
  - `verificationResult.signature.certificate.runInvocationURI` is
    `https://github.com/OWNER/NAME/actions/runs/ID/attempts/<k>` with k ≤ N (a re-run of the
    publish job alone keeps the build's attempt);
  - `sourceRepositoryDigest` is SHA;
  - `statement.subject` names the file's base name with the file's own sha256.

  It exits 7 with one line per package naming the reason: `no attestation for <file>` (gh found
  none for its digest), `<file> was attested by run <other>, this is run <ID>`, or `<file>'s
  digest <x> differs from its attestation's <y>`. Only certificate fields are trusted, never
  the predicate (gh's own guidance). The job sets `GH_TOKEN` to its token with `attestations:
  read`.
- Produces: `bin/check-set.sh --inputs FILE --pf-pkgbuild-text FILE --set R --run-url URL
  SETDIR`. `verify-set` passes the workflow inputs and reads the Plasma Fusion PKGBUILD at
  `pf_commit` as text only. The checker reads each package's `.PKGINFO`. The version
  and epoch rules come from `lib/rules.sh` (`pf_pkgver_of_tag`, `pf_bound_words`,
  `pf_conflict_word`), the same functions the stamp uses, so the two cannot drift. That file is
  this repository's own reviewed code, not a recipe. Exit 2 unless all of these hold:
  - **Request:** the manifest matches R, `kind`, `target`, `signing`, sources and tags,
    the trusted build run URL and `image.ref` at the workflow commit. `approval` is empty.
  - **Names:** exactly `kwin-fusion`, the static `pkgname` list and `plasma-fusion-full`, with
    nothing missing, nothing extra and no `-debug`.
  - **Versions:** `kwin-fusion` is `pkgver-of-tag(kwin_tag)-R`; the seven and the metapackage
    are `<static pkgver>-R`, where R is this run's.
  - **Commits:** `xdata source=` is `archledger/kwin@<kwin_commit>` (kwin-fusion),
    `archledger/plasma-fusion@<pf_commit>` (the seven), or `…@<recipes_commit>` (the
    metapackage). `recipes=` and `set=` match.
  - **Hold:** the series bounds match `pf_bounds`. The metapackage's `.PKGINFO` pins the
    other eight packages at their exact versions. The remaining `depend` lines bound exactly
    `pins.plasma_held_depends` and its `conflict` lines are exactly `NAME>=E:MAX` for
    `pins.plasma_held_conflicts`, each with `pins.epoch`, as recorded in `set.json` (Task 1).
  - **Digests:** every file's sha256 matches `set.json`, and `set.json` agrees with all of the
    above.
  - **Source form:** a `candidate` set's manifest says its sources were built from commits. A
    `rebuild` set's says from tags, and both `kwin_tag` and `pf_tag` are given.
  - **Signing:** the manifest's `signing` equals the run's `signing` input, so the
    `set-<R>.json` it publishes can later tell a trial set from a real one (Task 10).
- Produces: `bin/sign-set.sh --db DB (--throwaway | --key-env VAR) --keys-dir DIR SETDIR
  OUTDIR`. Sign both packages and database. There is no database-only mode (R7).
  - **Candidates only until Task 10 (R24).** Exit 2 before key use for the live database
    `plasma-fusion-full` in either mode. Require a candidate for the selected database and
    signing mode. Recheck the package files, metadata and digests before signing.
  - It uses an ephemeral `GNUPGHOME` (removed by trap).
  - It signs each package (`gpg --detach-sign`) and runs `repo-add --sign --key FPR
    --include-sigs OUTDIR/DB.db.tar.gz OUTDIR/*.pkg.tar.zst`. repo-add reads `.PKGINFO` and
    runs no scriptlet.
  - It writes `DB.db`, `.db.sig`, `DB.files` and `.files.sig` as regular files, never
    symlinks.
  - `--throwaway` also writes `trial-key-<R>.asc` and `.fpr`, and prints `trial key
    fingerprint: <FPR>`.
  - Exit 2 for a key in `never-sign.fpr`. A throwaway key can never sign live.
- Produces: `bin/publish-candidates.sh --repo OWNER/NAME --db DB OUTDIR`.
  - The release is tag `candidates`: a prerelease, created when missing, with
    `--latest=false`.
  - **Order within each database (R23):** verify the bytes of complete manifests against
    their asset digests. Check `current-<DB>.json` when present and complete. Also check
    retained `set-<R>.json` snapshots, including the set number against the filename.
    Refuse a set below the highest current or archived set for this database even if the
    current alias disappeared. Regular and beta databases advance independently.
  - Upload order:
    1. packages and `.sig` files;
    2. `set-<R>.json`;
    3. `set-<R>.db`, a copy of this set's database, so the watch can still resolve the set
       after a newer one replaces it (pre-flight R7);
    4. `trial-key-<R>.asc`, when OUTDIR has one (a throwaway set; pre-flight R9);
    5. database aliases, then `current-<DB>.json`. Only these aliases may be replaced.
  - Before uploading, reject incomplete or different same-name immutable assets (exit 4).
    Skip identical uploads, including aliases. Alias replacement is **not atomic**: a delete
    can leave an alias missing, or a database and signature out of sync. An incomplete alias
    (including a zero-byte `starter`) stops publication for maintainer inspection.
  - After publication, use verified older snapshots of this database to resume pruning.
    For a superseded package, require an unambiguous inventory and an uploaded package
    matching the archived SHA-256. Delete its uploaded signature first, then the package,
    by exact asset ID. Keep replacements, orphan signatures, unknown assets, snapshots,
    trial keys and the other database's files.
  - Retry with identical signed output only. If a hosted retry would sign again after
    reaching upload, dispatch a fresh run for a higher set number. New signature bytes can
    collide with the old ones. Never bypass the collision check.
- Produces: `bin/report.sh open|resolve KEY [TITLE BODY_FILE]` keeps one `arch-repo` issue per
  key (marker `<!-- arch-repo:KEY -->`). It edits the body and adds one comment on change, and
  closes the issue with a comment on resolve.
- Produces in `build.yml` (R22): `verify-set` and both publishers run on `main` in a
  digest-pinned Arch image. Check out only this repository at `github.sha` without retaining
  credentials. Before each download require a decimal set number and one positive decimal
  artifact ID. Download by `artifact-ids` from this run into `/tmp/arch-repo-set`, outside
  the checkout, with `digest-mismatch: error`. No `repository`, `run-id` or `github-token`
  override.
  - `verify-set` needs `[build, attest]`, with only `contents: read` and `attestations: read`,
    no environment or key. Download `needs.build.outputs.artifact-id`, run
    `verify-provenance.sh` with this run ID, attempt and workflow SHA, then `check-set.sh`.
    For a rebuild, also verify both owner-signed tags at `kwin_commit` and `pf_commit`
    with `verify-tag.py`. Only on success output that same `artifact-id`.
  - Both publishers need `[build, attest, verify-set]` and download only
    `needs.verify-set.outputs.artifact-id`. Both use `repo-signing`, `contents: write` only,
    and concurrency group `arch-repo-publish` without cancellation. Pass `GH_TOKEN` only to
    the publication step.
  - `publish-throwaway` runs when `signing == 'throwaway'` and `kind == candidate`. It never
    reads the secret. It prints the trial key's fingerprint to its log and job summary (Task 8).
  - `publish-repo` runs when `signing == 'repo'`. Only the candidate signing step gets
    the key. A rebuild stops after verification and download, before signing (exit 2 until
    Task 10).
  - `report` runs only on failure on `main`, after all five jobs, with `contents: read` and
    `issues: write`. It opens or updates `build-<kind>-<target>` with the run and attempt.
    Task 11 handles recovery.

- [ ] **Step 1: Write the failing tests.** Fixtures come from `make-fixture-set.sh`: nine stub
  packages with xdata and a set.json, R=157.
  - `verify-provenance-unit.sh` (fake `gh` answering from the attestation fixtures; the three
    required rejections first):
    - `check_rejects_package_without_attestation`: gh exits 1 for one package, and the run
      exits 7 with `no attestation for kwin-fusion-…`.
    - `check_rejects_package_from_another_run`: `runInvocationURI` names run 111 while this is
      run 222, giving exit 7.
    - `check_rejects_digest_differing_from_attestation`: one byte of a package flipped after
      attesting. gh finds no attestation for the new digest, and a fixture whose subject
      digest differs from the file's is refused too. Exit 7 both ways.
    - `check_rejects_other_commit`: `sourceRepositoryDigest` differs from `--commit`.
    - `check_accepts_a_later_attempt_of_this_run`: attempts 1 and 2 with `--run-attempt 2`
      give exit 0; attempt 3 gives exit 7.
    - `check_passes_the_identity_flags`: the fake gh's log shows `--signer-workflow`,
      `--source-ref refs/heads/main`, `--source-digest` and `--deny-self-hosted-runners` for
      every package.
    - `check_accepts_the_attested_set` exits 0.
  - `check-set-unit.sh` (spec B: names, versions and commits):
    - `check_rejects_wrong_name`: an extra `plasma-fusion-extra` package, and a renamed
      `kwin-fusion` file.
    - `check_rejects_wrong_version`: kwin-fusion `6.8.4.pf2` for tag `v6.8.4-pf1`, and
      `pkgrel 156` for R 157.
    - `check_rejects_wrong_source_commit`: kwin-fusion's `source=` names another commit, and
      the metapackage's `recipes=` differs.
    - `check_rejects_missing_package`, `check_rejects_debug_package`,
      `check_rejects_digest_mismatch`.
    - `check_rejects_hold_differing_from_manifest`: a metapackage missing the `plasma-nm`
      conflict, and one whose `bluedevil` conflict lacks the epoch, each exit 2.
    - `check_never_executes_the_pkgbuild`: a fixture PKGBUILD text whose `pkgname` line holds
      `$(touch /tmp/ran)` exits 2, and `/tmp/ran` does not exist.
    - `check_rejects_wrong_source_form`: a candidate whose manifest says `built_from: tag`, and
      a rebuild that says `commit` or lacks `pf_tag`, each exit 2.
    - `check_rejects_signing_differing_from_the_input`: a set whose `signing` is `throwaway`
      in a `repo` run, and the reverse, each exit 2.
    - `check_accepts_the_requested_set` exits 0.
    - Reject a different run URL or image, pre-filled approvals and incorrect exact pins.
  - `rules-copy-unit.sh`, run by the `tests` check:
    - `check_rules_copy_matches_recipes_ref`: `lib/rules.sh` equals `gh api
      repos/archledger/plasma-fusion/contents/packaging/arch/full-repo/rules.sh?ref=<recipes.ref>`
      (raw) byte for byte, so a `recipes.ref` bump that changes the rules must update the copy
      in the same pull request;
    - `check_shared_vectors`: `pf_pkgver_of_tag` and `pf_bound_words` give Task 1's
      `check_pkgver_of_tag` and `check_full_carries_epochs` results.
  - `sign-set-unit.sh`:
    - `check_throwaway_signs_db_and_packages`: every `.sig` verifies with the trial key;
      `bsdtar -tf DB.db` lists `kwin-fusion-6.8.4.pf1-157/desc`, whose desc has `%PGPSIG%`;
      the output has `trial key fingerprint:` with the `.asc` file's own fingerprint.
    - `check_db_files_are_regular_files`.
    - `check_throwaway_refuses_live_db`. Also refuse repository-mode live signing before
      key handling, even for an otherwise valid candidate (R24).
    - `check_refuses_never_sign_key`.
  - `publish-candidates-unit.sh` (fake `gh`): `check_uploads_packages_before_db`,
    `check_keeps_other_db_files`, `check_deletes_superseded_set_files`,
    `check_refuses_same_name_other_digest` (exit 4), `check_never_marks_latest`, and:
    - `check_uploads_set_db_and_trial_key`: a throwaway OUTDIR uploads `set-157.db` and
      `trial-key-157.asc` before the database; a repository-signed one uploads no key;
    - `check_keeps_the_files_of_a_replaced_set`: after set 158 replaces 157, `set-157.json`,
      `set-157.db` and `trial-key-157.asc` remain;
    - exercise a missing alias after delete, identical retry, changed signature, fresh-set
      recovery, older-run refusal and a blocked `starter` alias;
    - interrupt pruning, retry with fresh inventory and preserve a same-name replacement
      with a different digest, unknown assets and older beta packages.
  - `report-unit.sh`: one create; edit plus one comment on change; nothing when unchanged;
    close on resolve.
  - `test_workflows.py` gains:
    - `test_publish_gates_run_before_key_import`: `verify-set` gates its ID output on the
      provenance, set and rebuild tag checks. Both publishers need that job to succeed.
    - `test_publish_downloads_only_from_this_run` and
      `test_set_and_artifact_id_are_rejected_before_download`: pin the ID sources, validation,
      isolated path, digest failure and same-run download.
    - `test_verifier_and_publishers_get_only_their_permissions_and_step_credentials`:
      keep the read-only verifier and write-capable publishers separate.
    - `EXPECTED_JOBS` gains `verify-set`, `publish-throwaway`, `publish-repo` and `report`.
    - `test_signing_jobs_can_read_what_they_verify` (pre-flight R8), over every workflow:
      `verify-set` and any job in `repo-signing` that runs `verify-provenance.sh` have
      `attestations: read`. Task 11 must extend the existing run API check to require
      `actions: read` for `promote`'s artifact and attempt lookups through `promote.sh`.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement the scripts and jobs.** README: provenance proves which pinned build,
  in which run, from which commit produced each package. It "cannot catch a compromised package
  inside Arch's own repositories, which would affect Arch's own builds the same way".
- [ ] **Step 4: Run them and see them pass,** with actionlint, zizmor and `reuse lint`. Task 4's
  job tests now examine `verify-set` and both publishers. Check the hosted handoff in Task 8.
- [ ] **Step 5: Commit.** `Verify, check, sign and publish a set to the candidates repository`.

### Task 8: The repository trial (rollout step 1)

**Files:**
- Create (plasma-fusion): `tools/tests/release-vm/arch-repo-trial.sh`,
  `tools/tests/release-vm/test-arch-repo-trial.py`
- Modify (plasma-fusion): `docs/parts/release-tests.md` (the trial's lane line),
  `.github/workflows/build.yml` (the "Release VM tools' unit tests" step, lines 200-212, runs
  `python3 tools/tests/release-vm/test-arch-repo-trial.py` after `test-fulltest.py`, and its
  name lists the Arch repository trial; pre-flight R18)
- Evidence: `/mnt/archledger-gp/artifacts/plasma-fusion/<date>-arch-repo-trial/`

**Interfaces:**
- Consumes: `build.yml` with `signing=throwaway` (Tasks 6–7) and the candidates Server URL.
- Produces: `arch-repo-trial.sh VM MODE SERVER KEY_URL FPR SET`, where MODE is `install` or
  `update`, run on an overlay of the provisioned Arch VM (`vm.sh`).
  - KEY_URL is `…/releases/download/candidates/trial-key-<SET>.asc`, which
    `publish-candidates.sh` uploads with a throwaway set. FPR is the fingerprint the
    `publish-throwaway` job printed (`gh run view <run> --log`), a second channel for the key.
    The script downloads the key and exits 1 with `the key at KEY_URL is <x>, not FPR` unless
    `gpg --show-keys --with-colons` gives FPR (pre-flight R9).
  - In the guest put `[plasma-fusion-full-candidates]` first, before `[extra]`, with
    `Server = SERVER` and no SigLevel line. Verify the effective order with
    `pacman-conf --repo-list` in both modes. An `[extra]` stock `kwin` upgrade must not
    take precedence over the replacement.
  - In `install` mode, `pacman -Sy` must fail on the untrusted key before adding it.
  - Feed the verified key to `pacman-key --add -` on stdin, then run
    `pacman-key --lsign-key FPR`, then `pacman -Syu --noconfirm
    plasma-fusion-full` (install) or `pacman -Syu --noconfirm` (update).
  - Checks:
    - `pacman-conf SigLevel` prints exactly `PackageRequired`, `PackageTrustedOnly`,
      `DatabaseOptional`, `DatabaseTrustedOnly`, and `pacman-conf
      --repo=plasma-fusion-full-candidates SigLevel` prints nothing;
    - stock kwin is gone: `pacman -Qq kwin` prints `kwin-fusion` (not `kwin`), and
      `/var/lib/pacman/local/` has no `kwin-[0-9]*/` directory. `pacman -Q kwin` would succeed
      either way, through kwin-fusion's provides;
    - `pacman -Q kwin-fusion` is `kwin-fusion 6.8.4.pf1-SET`, and every
      `pacman -Q plasma-fusion*` ends `-SET`;
    - `pacman -Qi kwin-fusion` lists `qt6-base=<the VM's Qt>` and
      `libplasma<6.8.80`;
    - `pacman -Qi plasma-fusion-full` lists both 6.8 bounds with each member's epoch for the
      installed login check's `DB_PACKAGES[pacman]` other than `kwin` and the Qt modules. The
      script reads the list from
      `/usr/share/plasma-fusion/tools/device/gate/plasma-fusion-gate.sh` in the guest, the
      copy the machine runs (the path `packaging/install-tree.sh:173-177` installs; 0.9.0's
      package uses it on archhost, `pacman -Ql plasma-fusion`). So `plasma-desktop<6.8.80` must
      be there;
    - Check **every member of the guest's `pacman -Sgq plasma` other than `kwin`**: either
      both bounds are in `pacman -Qi plasma-fusion-full`'s "Depends On", or `NAME>=E:6.8.80`
      is in its "Conflicts With", with the member's own epoch (`bluedevil>=1:6.8.80`).
      The trial checks the guest's current group, so a late addition can fail this check
      until a new set covers it;
    - no group member that was absent before the install is installed after it (the guest's
      `pacman -Qq` before and after, intersected with the group);
    - `/usr/share/plasma-fusion/full-profile` has `kwin=6.8.4.pf1-SET`;
    - the AUR hook is gone (pre-flight R1): neither
      `/usr/share/libalpm/hooks/plasma-fusion-rebuild.hook` nor
      `/usr/share/libalpm/scripts/plasma-fusion-rebuild` exists, though the stock build
      installed both;
    - no coredump (run the guest's system-wide crash collector with `sudo -n`).

- [ ] **Step 1: Write the failing tests** (`test-arch-repo-trial.py`, a stand-in VM in the
  style of `test-fulltest.py`):
  - `test_install_passes_on_a_system_that_behaves`
  - Check candidates precede `[extra]`, including on update. Reject a key import without
    an explicit stdin target and a crash check limited to the guest user's journal.
  - `test_fails_when_pacman_syncs_before_the_key_is_trusted`
  - `test_fails_when_the_section_sets_siglevel`
  - `test_fails_when_kwin_remains`: the stand-in answers `pacman -Qq kwin` with `kwin` and
    keeps a `kwin-6.8.4-1/` local entry, so the run fails.
  - `test_kwin_answering_through_kwin_fusion_is_not_a_failure`: the stand-in answers `pacman -Q
    kwin` with `kwin-fusion 6.8.4.pf1-SET` (as pacman 7.1 does through provides), and the run
    passes.
  - `test_fails_when_a_stock_plasma_fusion_remains`
  - `test_fails_when_the_metapackage_leaves_a_watched_package_unpinned`: the stand-in's
    `pacman -Qi plasma-fusion-full` lacks `plasma-desktop<6.8.80` while its gate file lists
    `plasma-desktop`, so the run fails.
  - `test_fails_when_a_group_member_is_neither_bounded_nor_conflicted`: the stand-in's group
    has `plasma-nm`, which appears in neither list.
  - `test_fails_when_an_absent_group_member_was_installed`.
  - `test_update_fails_when_the_set_did_not_move`
  - `test_fails_when_the_downloaded_key_has_another_fingerprint`: nothing is added to the
    guest's keyring.
  - `test_fails_when_the_aur_hook_remains`.
- [ ] **Step 2: Run them and see them fail.** `python3 tools/tests/release-vm/test-arch-repo-trial.py -v`
  Expected: FAIL, script missing.
- [ ] **Step 3: Implement.** Commit `Prove the Arch repository in a VM` in plasma-fusion's PR.
- [ ] **Step 4: Run the trial.** Obtain owner approval for hosted publication and the VM.
  Inputs: `v6.8.4-pf1` (commit
  `abee39ca6aa15408b5ba1de1924c5cfd2e457e11`), Plasma Fusion `v0.9.1` (an annotated tag on
  `abace0c4493b52a0f9fd4667d9b4058dccc7fe23`, main's latest release), target `extra`.
  1. `gh workflow run build.yml -R archledger/plasma-fusion-full-arch -f kind=candidate -f
     target=extra -f signing=throwaway -f kwin_tag=v6.8.4-pf1 -f kwin_commit=abee39ca… -f
     pf_commit=abace0c4… -f pf_tag=v0.9.1`. Expected: success, with set R1 in the summary and
     the trial key's fingerprint `fpr1` in the `publish-throwaway` log.
     Check `attest` on the real packages and `verify-set` against this run. Record the run,
     verified artifact ID and `publish-throwaway` download of that same ID (R21, R22).
     Retain the actual `gh attestation verify --format json` output for every package in
     both trial sets, with secrets redacted. If the gate logs only a summary, repeat Task 7's
     verification on the same immutable artifact with the original workflow, commit, run
     and attempt checks. Keep the results alongside the IDs, not just the pass message.
  2. `arch-repo-trial.sh arch install <candidates URL> <…/candidates/trial-key-R1.asc> <fpr1>
     R1`. Run it on a VM with the AUR's stock 0.9.1 installed first, so the swap of stock
     builds and the hook's removal are proven too. Expected: `arch-repo-trial: ok`.
  3. Dispatch the same inputs again for set R2 > R1, then run `arch-repo-trial.sh arch update …
     <…/trial-key-R2.asc> <fpr2> R2`. Expected: ok, with all nine packages at `-R2`.
  4. Check recovery on the throwaway channel (R23). Distinguish retrying an unchanged signed
     upload from a hosted retry that would re-sign. For the latter, use a fresh dispatch
     and higher R. Check the snapshots, aliases and resumed cleanup. Stop on an incomplete
     alias for maintainer review. Do not overwrite immutable assets or treat a second clean
     build as proof of recovery from a partial upload.
  5. Save the run URLs, verified artifact IDs, redacted verification output, both `set.json`
     files, recovery evidence and guest logs in the evidence folder. Redact secrets before
     saving. Add a ledger checkpoint. A failure stops the plan here; record the cause and
     amend the design or the plan first.

### Task 9: The repository key and the secrets (rollout step 2)

**Files:**
- Create (dedicated): `bin/make-repo-key.sh`, `keys/FINGERPRINT`,
  `keys/plasma-fusion-full-arch.asc`, `tests/test_keys.py`, `tests/make-repo-key-unit.sh`
- Modify (dedicated): `bin/sign-set.sh` (with `--key-env`, the fingerprint must equal
  `keys/FINGERPRINT`), `tests/sign-set-unit.sh`, `README.md` (key rotation and revocation)
- Extend (dedicated): `.github/workflows/build.yml`, `arch_repo/publish.py`,
  `arch_repo/github.py`, `tests/test_workflows.py`, `tests/verify-provenance-unit.sh`
  and `tests/publish-candidates-unit.sh` for the signed artifact record.
- Create (plasma-fusion): `.github/arch-repo-signing-key.asc`,
  `tools/tests/packages/arch-repo-key.sh`
- Modify (plasma-fusion): `tools/tests/release-vm/arch-repo-trial.sh` and
  `tools/tests/release-vm/test-arch-repo-trial.py` (separate repository-key trial)
- Modify (plasma-fusion): `docs/RELEASING.md:7-9` (the repository key line beside the release
  key), `.github/workflows/packages.yml` (`arch-full` also runs `arch-repo-key.sh`),
  `docs/parts/ci.md:13` (the packages row: `arch-full` also checks the repository key file
  against RELEASING.md; pre-flight R18)

**Interfaces:**
- Produces: `bin/make-repo-key.sh --repo OWNER/NAME --revocation-out PATH`, run by the owner.
  - `GNUPGHOME` is made under `/dev/shm`. The key comes from `gpg --batch --passphrase ''
    --quick-gen-key 'Plasma Fusion full profile, Arch repository' ed25519 sign never`.
  - `gpg --armor --export-secret-keys FPR | gh secret set ARCH_REPO_SIGNING_KEY --env
    repo-signing -R REPO`.
  - It writes the public key and `FINGERPRINT` into `keys/` and the revocation certificate to
    PATH. It refuses a PATH under `/mnt/archledger-gp` or the repository, prints only the
    fingerprint, and removes `GNUPGHOME`.
- Produces for plan C: `.github/arch-repo-signing-key.asc` (armored public key, the same bytes
  as `keys/plasma-fusion-full-arch.asc`) and its fingerprint in RELEASING.md.
- **New prerequisite for repository-key candidates.** Tasks 6 and 7 at `21d0c8e3` leave
  `run_url` in schema 1 and pass `artifact-id` between jobs only. Before the first
  `signing=repo` candidate, extend that workflow as follows:
  - Require an explicit `pf_tag=v<pkgver>` at dispatch, matching the static PKGBUILD at
    `pf_commit`. Reject missing, blank or mismatched inputs before building. In `verify-set`
    require that exact name in `sources.plasma_fusion.tag` before publication. Build from
    commits; the tag need not exist or be signed yet. Keep schema 1 and the throwaway
    path from Tasks 6 and 7 unchanged.
  - A rerun keeps R, so reject a build retry before it can upload `set-<R>` again.
    Keep `overwrite: false`. The pinned `upload-artifact` rejects a duplicate name by
    default and deletes the original if overwrite is enabled. Never delete or replace the
    original to retry. A rebuild requires a fresh dispatch, a higher R and new qualification.
  - Pair the set upload's `artifact-id` and `artifact-digest` with `github.run_attempt`
    from the **build job**. In `attest` replace the name with that single validated ID
    in `artifact-ids`, with `digest-mismatch: error`. Keep its file guards and isolation.
    Require this candidate's attestation in the upload attempt. Add `--exact-attempt`
    to `verify-provenance.sh` for these candidates and promotion: require a matching
    certificate `runInvocationURI` for that exact run and attempt per package, in addition
    to Task 7's workflow, ref, commit, runner and subject checks. Keep Task 7's default
    `k <= N` for other paths.
  - Validate positive decimal IDs and attempt numbers and a full SHA-256 digest.
    Only after all checks pass, have `verify-set` forward the verified ID, archive digest
    and upload attempt to `publish-repo`. Only `verify-set` and `publish-repo` may retry.
    Use the original outputs unchanged, never the retry's attempt. If those outputs are missing
    or only a different attempt attested the packages, require a fresh build.
  - In the candidate signing step, sign `artifact-<R>.json` with the pinned repository
    key (detached `.sig`). Record repository, set, `run_id`, `run_attempt` (upload),
    workflow `head_sha`, original dispatch inputs, `artifact_id`, archive SHA-256 and
    SHA-256 of the exact `set-<R>.json` and `set-<R>.db` bytes. Take identity from the
    workflow context and verified outputs, never from package files or a name lookup.
    Leave the artifact and its schema-1 `set.json` unchanged.
  - Publish and retain both record files alongside the snapshots before updating aliases.
    Apply Task 7's immutable collision checks to both. Never rebind R or backfill an older
    snapshot from a rerun. Retry only identical signed output; otherwise dispatch a new
    run for a higher R and qualify it again. Throwaway sets remain ineligible.
- Extend the trial in this task with `arch-repo-trial.sh --repo-key VM install SERVER SET`.
  A `signing=repo` candidate has no `trial-key-<SET>.asc`. Use only the committed public
  key from the reviewed plasma-fusion checkout and the independently pinned repository
  fingerprint in `docs/RELEASING.md`. Before changing guest trust, require exactly one public
  primary key matching that fingerprint and verify the candidate database signature with
  that key. Reject missing, secret, ambiguous or mismatched material. Use a fresh overlay
  and keep Task 8's priority, pre-trust refusal, package and guest checks. No key URL or
  fallback in this mode. Task 8's throwaway interface still requires its exact per-set URL
  and separately supplied fingerprint.
- Produces: the secrets `ARCH_REPO_SIGNING_KEY` (dedicated repository, environment
  `repo-signing`) and `COPR_CONFIG` (archledger/kwin, environment `copr-candidates`, branch
  policy `plasma-fusion`; plan A widens it).

- [ ] **Step 1: Write the failing tests:**
  - `test_keys.py`:
    - `test_fingerprint_matches_public_key` (`gpg --show-keys --with-colons`);
    - `test_public_key_has_no_secret_material`;
    - `test_repo_key_is_not_the_release_key`;
    - `test_repo_key_is_ed25519_signing_only`;
    - `test_repo_key_does_not_expire`.
  - `make-repo-key-unit.sh` (fake `gh`): the secret reaches only `gh secret set`'s stdin, and
    stdout and stderr have no `PRIVATE KEY BLOCK`. A revocation path inside the repository
    exits 2.
  - `sign-set-unit.sh`: `check_refuses_other_repo_key`.
  - `test_repo_candidate_requires_intended_pf_tag`: reject omitted, blank and wrong-version
    names. Accept the intended name before the tag exists and bind it to the unchanged manifest.
  - `test_candidate_preserves_upload_identity`: pin the ID download in `attest`, the
    build attempt and digest through `verify-set` and the publisher's inputs. Check
    verification-only and publisher-only retries and a missing output. Reject a second
    upload for R, `overwrite: true` or deletion of the original to retry.
    In `verify-provenance-unit.sh` reject a different attempt in exact mode even when
    Task 7's default would accept it.
  - `check_signed_artifact_record`: verify the signature and all bindings, unchanged
    manifest bytes, upload before aliases and retention after pruning. Reject a changed
    ID or attempt for the same R, incomplete uploads and a signature from another key.
  - `arch-repo-key.sh` (plasma-fusion): the file's fingerprint equals RELEASING.md's repository
    key line, differs from the release key, and the file has no secret part.
  - `test-arch-repo-trial.py`: `test_install_with_pinned_repo_key` uses a fixture key,
    fingerprint and signed database with no trial key asset. A wrong pin, substituted key or
    bad database signature fails before trust. `test_trial_key_modes_do_not_fall_back` rejects
    a missing throwaway asset even when the pinned key is present, and the converse.
- [ ] **Step 2: Run them and see them fail.** Expected: FAIL, `keys/FINGERPRINT` missing
  and the trial has no `--repo-key` mode yet.
- [ ] **Step 3: The owner runs (approval for the key, the secrets and the environment).**
  - `bin/make-repo-key.sh --repo archledger/plasma-fusion-full-arch --revocation-out <owner's
    private path>`.
  - Create a Copr API token on Copr's API page. Create the environment with `gh api -X PUT
    repos/archledger/kwin/environments/copr-candidates …` (branch policy `plasma-fusion`), then
    `gh secret set COPR_CONFIG --env copr-candidates -R archledger/kwin < ~/.config/copr`.
  - Record the token's expiry date in the README, read from Copr's page.
- [ ] **Step 4: Implement the signed record and separate trial mode.** Run the tests until
  they pass. Check the public key copies byte for byte and the documented fingerprint
  against `keys/FINGERPRINT`. The two
  `gh api …/environments/<env>/secrets --jq '.secrets[].name'` calls must print
  `ARCH_REPO_SIGNING_KEY` and `COPR_CONFIG`.
- [ ] **Step 5: Commit both repositories and trial the candidate.** `Add the Arch repository's
  signing key` in each. Once the reviewed binding is in place on `main`, with
  approval, dispatch one candidate with `signing=repo` (otherwise Task 8's inputs). Verify
  the record against the verified upload and both snapshots, and the fresh database and
  `.db.sig` with `keys/plasma-fusion-full-arch.asc`, then run
  `arch-repo-trial.sh --repo-key arch install <candidates URL> <SET>` for that set.

### Task 10: Live publication

**Files** (dedicated repository):
- Create: `bin/publish-live.sh`, `bin/promote.sh`, `tests/publish-live-unit.sh`,
  `tests/promote-unit.sh`
- Modify: `.github/workflows/build.yml` (`publish-repo` with `kind=rebuild` calls
  `publish-live.sh`), `bin/sign-set.sh`, `arch_repo/publish.py`, `tests/sign-set-unit.sh`
  and `tests/test_workflows.py` (R24)
- Create the `[extra]` probes `bin/resolve.sh`, `bin/arch-versions.sh` and their unit tests
  here for the signing check. Use the interfaces and fixtures in Task 11, which reuses them.

**Interfaces:**
- Consumes: Task 7's `check-set.sh` and candidate-only `sign-set.sh`,
  `bin/verify-tag.py` and `manifest.link_gaps` (Task 5), and the key (Task 9).
- **Live signing (R24):** Task 7 refuses the live database in both modes. Enable it here
  with the repository key only, for a checked Qt rebuild or an independently verified and
  approved promotion of a candidate. Keep rejecting throwaway sets and keys, and reject
  direct live signing of an unchecked candidate. Promotion must still accept the tested
  `kind=candidate` bytes, without rebuilding or changing their source form.
- **Recheck under `arch-repo-publish`.** Serialize both paths through publication. Immediately
  before signing, before key access, read and verify the current live release, its set number,
  manifest and pins against the repository-signed database and package metadata. Refuse an
  unreadable or inconsistent baseline. Only confirmed absence permits first promotion.
  Neither the dispatcher nor a successful `verify-set` determines eligibility.
  - **No-lane rebuild:** require `kind=rebuild`, `signing=repo`, `target=extra` and the
    requested live set number (`live_set`, a new workflow input required for rebuilds).
    Refuse no live, a different current number or `R <= live.set`. Require the request and
    verified artifact to match live's fork, Plasma Fusion and recipes commits and the exact
    two live tags. Require the same fork `pkgver`. Recheck both owner signatures and tag
    targets. Another signed release is not a rebuild of this one.
  - Resolve live anew against `[extra]`. Require a nonempty failure solely on live's exact Qt
    pins (`classify == "qt"`), with a real upstream Qt change. Reject a successful resolution,
    a series, soname or mixed failure, and probe errors. Require `expect` for all live Qt
    modules to match fresh `[extra]` versions and the rebuilt set's Qt pins. Check the complete
    nine-package set still resolves on that `[extra]` in the held Plasma series. Refuse stale
    or missing pins. An incidental record refresh follows R15; it cannot justify a rebuild.
- Produces: `bin/publish-live.sh --repo OWNER/NAME --keys-dir DIR [--first] OUTDIR`. Exit codes:
  - 2 unless R is greater than the latest `live-<P>` (or `--first` with no live release).
  - If P exists, download P's packages and `.sig` files. Create a **draft** `live-<R>` (title
    `Plasma Fusion full profile, set <R>`; notes list the sources, Qt, Plasma and bounds). The
    draft holds the set's files, P's files if any (Review Focus 2), `plasma-fusion-full.db`,
    `.db.sig`, `.files`, `.files.sig`, `set.json` and `plasma-fusion-full-arch.asc`.
  - 5 when the draft's names and digests differ from the expected list. Otherwise it runs
    `gh release edit live-<R> --draft=false --latest`.
  - 6 unless `curl -fsSL …/releases/latest/download/set.json` reports set R within 5 tries,
    10 s apart.
  - It keeps the newest 10 `live-*` releases and deletes older ones with `--cleanup-tag`.
- Produces: `bin/promote.sh --repo OWNER/NAME --set N --keys-dir DIR --approval AFILE
  [--first-promote N] OUTDIR`. It publishes the tested binaries without rebuilding.
  Under `arch-repo-publish`, repeat all of Task 11 rule 2 on fresh state before any key
  access. The watch's earlier decision and probe results cannot authorize signing.
  - **A trial set never reaches live:** read `set-N.json` from `candidates`. Require
    `signing=repo`, else exit 2 (`set N was built for a throwaway trial`).
  - **Recover the verified upload** (R7, Task 9). Verify `artifact-N.json.sig` over
    `artifact-N.json` with the independently pinned repository public key. Require one
    complete record for this repository and N. Check its hashes of `set-N.json` and
    `set-N.db` and the exact `run_url` for its `run_id`. Reject missing, duplicate,
    malformed, stale or inconsistent bindings (exit 7). A pre-binding candidate needs
    a fresh verified set and lane, never a reconstructed ID.
    - Require `pf_tag` in the signed record's dispatch inputs and `sources.plasma_fusion.tag`
      in the manifest to equal `v<pkgver>` from the static PKGBUILD at `pf_commit`. Reject
      a missing, blank, null or mismatched name before key access (exit 7). Never backfill it.
    - With `gh api` under `repos/OWNER/NAME/actions/`, read `artifacts/<artifact_id>` by
      the signed ID. Exit 10 on confirmed loss or expiry (`expired: true` or gone), even
      if the API reports a same-name substitute. Rule 7 covers rebuilding. API errors
      or unverifiable metadata block promotion but do not establish expiry.
    - For an available artifact, require the ID, workflow run, repository, SHA, name and
      digest to agree. Read `runs/<run_id>/attempts/<run_attempt>` by the signed values.
      Check the original `build.yml` on `main`, run, attempt, `run_number + 100 == N` and
      `head_sha`. The signed record ties the upload to the attempt; the artifact's name
      and run alone do not. Never substitute the latest attempt.
    - Download only `artifacts/<artifact_id>/zip` by that ID. Check the archive SHA-256
      before unpacking only unique regular files with safe basenames in a fresh directory.
      Compare the unmodified schema-1 `set.json` byte for byte with `set-N.json`. Exit 7
      on any mismatch. Never fall back to a name, another ID or release package assets.

  Then run these checks before signing:
  - `verify-tag.py` for the set's kwin tag (`v<X.Y.Z>-pf<N>`, the name its manifest recorded)
    and its Plasma Fusion tag. Each must be signed by the owner and point at the commit the set
    was built and tested from (spec A: "the owner signs the release tag on that same commit"),
    else exit 8. Not even a same-source set skips this.
  - Run `verify-provenance.sh --exact-attempt` independently for the downloaded packages
    with `--run-id`, `--run-attempt` and `--commit` from the authenticated original build
    record checked above. Require Task 7's workflow, source, runner and digest checks
    and the exact recorded attempt for each package (R16).
  - `check-set.sh` on the unmodified build artifact, before adding approvals. Check N,
    the original build run URL (`--run-url`), image pin at the build workflow commit,
    signed original request, static PKGBUILD at the Plasma Fusion commit, metadata, digests and
    empty `approval`. Preserve those checks if the workflow's image pin has since changed.

  - **Refresh eligibility.** Require candidate C for exactly N. Resolve `plasma-fusion-full`
    against fresh `[extra]` using C's archived `set-N.db`, not the current candidates alias.
    Require the database to match C and `resolve.sh` to report `ok`.
    - For C and current live if present, load each set's `records.tsv` at its own recipes
      commit. Query `arch-versions.sh --target extra --allow-missing` for the union of
      `plasma-workspace`, Qt modules, linked packages and `exact` and `ignore` row packages,
      even if unlinked. Require valid tables and records and one well-formed result per
      requested name. Refuse probe errors and missing, duplicate or malformed rows.
      `NAME -` confirms absence. Accept it for a live-only name. Require a version for
      every name queried for C, including shared names, since `stale_records` skips `None`.
    - Require `link_gaps(C, extra_versions)` to have neither `behind` nor `past` (exit 9
      with each mismatched package and both versions). Require `plasma-workspace` at least
      `C.pins.plasma` by `vercmp` and `stale_records(C, table(C), extra_versions) == []`.
    - If live exists, resolve it independently against `[extra]`. A live-only `NAME -`
      neither proves a resolution failure nor blocks recovery. Recompute the fork comparison
      under the lock. For each set, require `kwin-fusion` at `pf_pkgver_of_tag(kwin_tag)-R`
      for its exact owner-signed tag and tested commit (Task 7). Compare those `pkgver`
      values without `pkgrel` using `vercmp`. Reject any fork downgrade. On equality require
      live's exact fork tag. A strictly newer version is a fork update even at identical
      commits. Require `N > live.set` and either a fork update, different source commits,
      confirmed unsatisfied dependencies or conflicts on live, or nonempty
      `stale_records(live, table(live), extra_versions)`. Probe errors do not qualify.
      Only verified absence of live allows the explicit first-set path below; it still
      requires every candidate check.
  - **Approval evidence (R17).** Independently derive Task 11 rule 1's complete requirements
    from C's verified sources and current live.
    `--approval` carries the watch's proposed evidence, never the list of checks to perform.
    - With live, require `N > live.set` and no `--first-promote`. With no live, require the
      owner's explicit `promote_set` passed as `--first-promote N` matching the candidate.
      Count all three source commits as new on that first promotion.
    - For each changed source require `full-profile/arch` with description exactly `set=<N>`
      (substitute the decimal N), including recipes. For each changed fork or Plasma Fusion
      commit also require `full-profile/fedora`. For a fork update require both results on
      the fork commit even if unchanged. With live's commits and tags require only the
      `full-profile/arch` result for N on the fork commit. Count a shared repo/commit/context once.
    - Fetch the newest status for each required `(repo, commit, context)` directly from
      `repos/<repo>/commits/<commit>/statuses`. Never search past a newer failure or another
      set for an older success. Require `success` and `0 <= now - created_at < 90 days`.
      Require AFILE to match exactly, including description, target URL and creation time.
      Reject empty, incomplete, duplicate, extra, stale or wrong-set evidence before key
      access (exit 11 for approval errors). Write exactly the freshly verified entries to
      `approval` in the published `set.json`; leave the original artifact untouched.

  Only then `sign-set.sh --db plasma-fusion-full --key-env ARCH_REPO_SIGNING_KEY` signs the
  packages and the database into OUTDIR, which `publish-live.sh` publishes (Task 11's
  `promote` job).

- [ ] **Step 1: Write the failing tests** (fake `gh` and `curl`):
  - Keep the pre-key live refusals for throwaway and unchecked inputs. Cover both allowed
    paths, including a promoted `kind=candidate` set. A failed verification or approval
    must prevent signing.
  - `sign-set-unit.sh`: `check_rebuild_requires_current_live`
    refuses no live, a different validly signed source, a changed recipes commit, another
    tag at the same commit and a superseded request even when the commits match.
    `check_rebuild_requires_current_qt_move` refuses unchanged Qt, mixed failures, stale
    `expect` or rebuilt pins and an unresolvable set. Exercise a valid Qt-only rebuild.
    `test_workflows.py`: `test_rebuild_rechecks_live_before_signing` checks serialization
    and ordering. Simulate live changing after verification and assert refusal before key use.
  - `check_refuses_not_newer`
  - `check_first_publication_needs_flag`
  - `check_carries_previous_generation`
  - `check_publishes_latest_only_after_full_upload`
  - `check_refuses_when_draft_assets_differ` (exit 5, still a draft)
  - `check_prunes_to_ten`
  - `check_verifies_latest_after_publish` (exit 6)
  - `promote-unit.sh`: `check_promote_refuses_throwaway_set` (manifest `signing:
    throwaway`, exit 2, before any key is imported),
    `check_promote_refuses_digest_mismatch`, `check_promote_verifies_the_sets_own_run` (an
    attestation from a run other than `set-N.json`'s `run_url` exits 7),
    `check_promote_takes_packages_from_the_build_artifact` (adversarial fixture: the fake
    API claims `set-N` has ID 41 in attempt 1 and ID 42 in attempt 2. This is not a
    supported retry. With 41 signed, the only package download in the fake `gh`
    log is `actions/artifacts/41/zip`),
    `check_promote_refuses_an_expired_artifact` (41 expired or gone, 42 available: exit 10),
    `check_promote_refuses_an_artifact_manifest_mismatch` (even whitespace: exit 7),
    `check_promote_passes_the_runs_attempt` (latest attempt 2, signed attempt 1: read
    `attempts/1` and pass `--exact-attempt --run-attempt 1`; an attestation only for 2
    fails, as does one only for 1 when 2 is bound),
    `check_promote_refuses_tag_on_other_commit` and `check_promote_refuses_missing_tag`, each
    run twice, once for the fork's tag and once for Plasma Fusion's (fake `verify-tag.py`
    failing for that tag exits 8, before any key is imported),
    `check_promote_refuses_when_extra_lacks_a_linked_version` (set links `kconfig 6.33.0`;
    the fresh probe gives `6.32.0`, so exit 9 before key access; `6.33.0` passes this check),
    `check_promote_records_the_approving_statuses` (only independently verified entries;
    the rest of `set.json` equals the artifact's),
    `check_promote_refuses_a_status_gone_or_changed` (missing, superseded by failure,
    wrong set, changed URL or timestamp, future or at least 90 days old: exit 11 before
    key access).
  - `check_promote_requires_signed_artifact_identity`: remove or duplicate the record,
    substitute another set's signature, alter a snapshot, return a different ID, run,
    attempt, workflow SHA or digest, or fail the API after a passing watch decision.
    Require refusal without fallback, signing key lookup or `sign-set.sh` in each case.
  - `check_promote_requires_bound_pf_tag`: reject a legacy null even if the tag now exists.
    With the intended name recorded before tagging, refuse until the owner signs that exact
    tag on the tested commit. With all other gates met, promote the same artifact.
  - `promote-unit.sh`: `check_promote_rechecks_unlinked_requirements` starts with an
    eligible set built for Plasma 6.8.5. After the watch decision, change only unlinked
    `plasma-workspace` from 6.8.5 to 6.8.4. Resolution still says `ok` and every link
    matches. Repeat with only an unlinked `exact` package changing under C's own table.
    Also cover a missing probe row, failed resolution from `set-N.db` despite a working
    current alias, and live recovering before promotion with unchanged commits and tags.
    Require each case to fail and assert neither key lookup nor `sign-set.sh` ran.
  - `check_promote_replaces_missing_live_dependency`: Arch drops `old-lib`, required only
    by live. The fresh probe returns `old-lib -` and live resolution reports
    `unsatisfied old-lib`. An approved newer candidate using `new-lib` resolves from its
    archived database and promotes with all other checks passing. Repeat with `new-lib -`,
    a shared requirement reported absent, a missing or malformed `old-lib` row, or a live
    resolver error. Each must fail before key lookup or signing.
  - `check_promote_requires_complete_approval`: use distinct commits on first promotion.
    Require the matching explicit set, three Arch successes for N and two Fedora successes.
    Reject missing or mismatched first-set selection, including when all statuses pass.
    Reject empty evidence, each omission in turn, duplicates and extras, before key access.
    Repeat with changed recipes only (Arch on recipes), changed fork only (both on fork)
    and unchanged commits and tags (Arch on fork for N). Change live after the watch decision and
    ensure a now-incomplete list cannot pass.
  - `check_promote_rechecks_fork_release`: under `arch-repo-publish`, promote verified
    `6.8.5.pf2-160` over healthy `6.8.5.pf1-157` at identical commits with both fork
    results. Reject missing Fedora success, Arch for another set, or a mismatched tag,
    commit or package. After the watch approves, change live to healthy pf2 or newer pf3
    at set 159. Even with otherwise valid evidence for the refreshed baseline, both must
    stop before key lookup or signing despite `160 > 159`. A broken pf3 must also refuse pf2.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement, and wire up the rebuild path.** Replace `publish-repo`'s rebuild
  refusal only after the signing checks above are in place. Require `verify-set` success,
  including `verify-tag.py` on both tags, and download only its verified same-run artifact
  ID. Apply the serialized live and Qt checks before signing the complete set. Keep the
  publication group held through `publish-live.sh`.
- [ ] **Step 4: Run them and see them pass,** with `test_workflows.py`, actionlint and zizmor.
- [ ] **Step 5: Commit.** `Publish a set to the live repository through the latest release`. No
  live publication runs yet; the first one is Task 11's `promote_set`, with the owner's
  approval after plan D's lane.

### Task 11: The watch: resolve against Arch, decide, report

**Files** (dedicated repository):
- Reuse Task 10's `bin/resolve.sh`, `bin/arch-versions.sh`, `tests/resolve-unit.sh` and
  `tests/arch-versions-unit.sh`; cover the watch's testing and candidate inputs below.
- Create: `arch_repo/gather.py`, `arch_repo/decide.py`, `bin/watch.py`,
  `.github/workflows/watch.yml`, `tests/test_decide.py`, `tests/test_gather.py`,
  `tests/fixtures/state/*.json`
- Modify: `.github/workflows/build.yml` (`run-name`) and `tests/test_workflows.py`

**Interfaces:**
- Consumes: `versions`, `manifest` and `tags.verify_tag` (Task 5); `report.sh` (Task 7);
  `promote.sh` and `publish-live.sh` (Task 10).
- Shared probe: `bin/resolve.sh --target T --repo NAME=URL [--server-root URL] PKG`. In a throwaway
  root and dbpath, with the target's Arch repositories (`repos.sh`) plus `[NAME]` (`SigLevel =
  Never`: this only resolves, nothing is installed), it runs `pacman -Sy` then `pacman -Sp
  --print-format '%n %v' PKG`. It prints `ok`, or one `unsatisfied <dep>` line per `unable to
  satisfy dependency` message and one `conflict <reason>` line per `:: A and B are in conflict
  (<reason>)` line, and exits 0 in all these cases; any other failure exits 3 (pre-flight R13).
  pacman 7.1.0 prints the conflict lines from `src/pacman/sync.c:788-810`, which `-Sp` reaches
  through `alpm_trans_prepare`. A `--repo NAME=file://DIR` repository works the same way. The
  default server root is `https://fastly.mirror.pkgbuild.com`.
- Shared probe: `bin/arch-versions.sh --target T [--allow-missing] NAME...` prints `NAME VERSION`
  per name (upstream: epoch kept, pkgrel dropped), and exits 3 when a name is missing. With
  `--allow-missing` it prints `NAME -` and exits 0 instead: a package a candidate links may
  still be only in testing.
- Produces: `gather.state(now: datetime, first_promote: int | None) -> WatchState`, with:
  - `live: Manifest | None`; `live_previous: Manifest | None`, the newest `live-<P>` release
    older than live (rule 4's report); `current: dict[str, int]`;
  - `candidates: dict[int, Manifest]`: inspect every `set-*.json` on `candidates`. Skip
    throwaways. Keep only repository-key candidates with a verified Task 9 binding: check
    `artifact-<R>.json` with the pinned repository key, including the signed request and
    both snapshot hashes. An omitted or blank `pf_tag`, null `sources.plasma_fusion.tag`
    or mismatch under Task 9 invalidates the binding even if the tag now exists. Never
    backfill it. Use rule 7's independently verified inputs to qualify a fresh, higher set.
    If a complete inventory confirms a missing binding or verification
    proves it invalid, keep only the set number and reason in
    `binding_errors: dict[int, str]`. Neither rejected sets nor throwaways may supply build
    inputs, authorize promotion, hold a move or count as a matching candidate in any rule;
  - `acknowledged: set[int]`: exact rule 7 matches only. Keep every abandoned R permanently
    excluded in `binding_errors`, even if its assets change or disappear;
  - `artifact_ok: dict[int, bool]`: for each verified binding query
    `repos/OWNER/NAME/actions/artifacts/<artifact_id>` by the signed ID alone. True requires
    an unexpired artifact and matching metadata and original attempt as in Task 10. Only
    confirmed expiry or loss gives false: retain C and check its owner tags for rule 7,
    even after its run and statuses age out. Never search by name or substitute a rerun.
    API errors and inconclusive results block decisions; they prove neither expiry nor
    a missing or invalid binding. Only consider C in rules 1, 2, 2a and 7a when
    `artifact_ok[C.set]` is true;
  - `live_resolution`: `Resolution(ok, unsatisfied)` against `[extra]` if live exists, else
    `None`; `first_promote` is the explicitly selected first set number or `None`;
  - `candidate_resolution: dict[int, Resolution]` only for candidates with `artifact_ok` true,
    each resolved from its own `set-<R>.db` (saved as `c<R>.db` in a `file://`
    repository), so a set that has left its database still resolves. `unsatisfied` holds the
    `unsatisfied` and `conflict` strings that `resolve.sh` prints;
  - `records_table: dict[str, list[RecordRow]]`, keyed by recipes commit. For live if present
    and each candidate with an available artifact, read `packaging/arch/full-repo/records.tsv`
    at that set's recipes commit with `gh api` and parse it as data. For any such set S,
    `table(S)` means `records_table[S.sources.recipes.commit]`. A missing or invalid table
    blocks the check; never substitute live's table, `recipes.ref` or an empty list.
  - `extra_versions: dict[str, str | None]`: collect the union for those same sets, even
    without live. For each S include `plasma-workspace` for comparison with `S.pins.plasma`,
    `S.pins.qt_modules`, every `S.linked` package and every package of an `exact` or `ignore`
    row in `table(S)`. Do not query a `set` row (`kwin-fusion`); the Qt modules cover
    `pinned` rows (R5). Use `arch-versions.sh --target extra --allow-missing`.
  - `testing_versions: dict[str, str | None]`: for live's record moves, query its `exact`
    and `ignore` packages with `arch-versions.sh --target testing --allow-missing`. Empty
    without live. For both probes, only an explicit `NAME -` means `None`. Require one
    valid row per requested name; reject failed probes, missing, duplicate or malformed rows.
  - `statuses`: newest `Status(state, description, target_url, created_at)` per
    `(repo, commit, context)`;
  - `tags: dict[tuple[str, str, str], TagCheck]`, from `tags.verify_tag` for each set's kwin and
    Plasma Fusion `(repo, tag, commit)`. Tags are read from the manifest, or derived from the
    candidate branch name;
  - `branches: list[Branch(name, commit, fork_ci_ok)]`; `discovery_floor: str | None`:
    live's fork version, else the newest set's independently verified fork version, else
    `None`. Never take it from a rejected manifest or fall back to an older set;
  - `pf_release: Source`, `runs: list[Run]`, `recipes_ref: str`, `open_reports: set[str]`.
    Keep each relevant `build.yml` run's title, status, conclusion, creation time, run
    number and attempt. Recovery needs the latest terminal result by run and attempt, not
    the order in which jobs finished or reports arrived.
- Produces: `decide.decide(state: WatchState) -> list[Action]`, where `Action = Promote(set,
  approval: list[Approval]) | Build(BuildRequest) | Report(key, title, body) | Resolve(key)`,
  and `BuildRequest(kind, target, signing, kwin: Source, pf: Source, recipes: str, expect:
  dict[str, str], live_set: int | None).title()` equals `build.yml`'s `run-name` (R18).
  - The watch's requests always have `signing="repo"` and an explicit `recipes` commit.
  - Extend Task 6's `run-name`, `BuildRequest.title()` and the parser together. Include
    `kwin_tag` and Task 9's required `pf_tag` as well as the commits. Keep blank or omitted
    legacy values distinct even at identical commits. They cannot suppress a tagged request.
    Include Task 10's `live_set` for rebuilds; candidates have no live baseline input.
  - `title()` writes `expect` with `expect_text` (Task 5), or `-` when it is empty.
  - `Promote.approval` contains the complete rule 1 evidence for independent revalidation
    before signing (Task 10, R17).

  The rules, in order:
  1. **Approved.** Every set C first needs an ok owner tag (`TagCheck.ok`) on its kwin commit and
     on its Plasma Fusion commit: the signed release tags, pointing at the commits C was built
     and tested from. Candidates can build before tagging (spec A). Use only the newest
     status per required `(repo, commit, context)`, counting identical keys once. Require
     `success` and `0 <= now - created_at < 90 days`. A newer failure or different Arch set
     invalidates an earlier success. Check artifact availability separately (R17).
     Compare the verified `kwin-fusion` `pkgver` of C and live, when present, with `vercmp`.
     Require the bound request's exact fork tag and commit and Task 7's package version
     `pf_pkgver_of_tag(kwin_tag)-R`. Only a strictly newer `pkgver` is a fork update;
     neither a higher `pkgrel` nor different tag text suffices. On equality require live's
     exact fork tag.
     - **New sources or fork update** (all sources on first publication): each new kwin or
       Plasma Fusion commit also needs `full-profile/fedora` success, and each new commit
       (recipes too) `full-profile/arch` success with description `set=<C.set>`. Count the
       fork commit as new for both lanes on a fork update, even if `same_sources` is true.
     - **Live's commits and tags:** its kwin commit needs `full-profile/arch` success
       `set=<C.set>`.
     - **A status that aged out:** when C's tags are ok, its artifact is still there, and a
       status it needs is at least 90 days old (a Fedora lane run long before the Arch
       set, say), emit `Report(approval-expired-<set>)` naming each lane and commit to rerun.
       C is not promoted until the lane reruns, so it does not wait unnoticed (pre-flight R17).
  2. **Promote C** when all of these hold:
     - require complete probes, recipe tables and records. Every name queried for C needs
       an `[extra]` version, even if shared with live. Confirmed absence of a live-only
       package is valid data, not a veto or proof that live fails to resolve. Task 10
       repeats these checks under `arch-repo-publish` before key access;
     - C is a repository-key candidate (`signing=repo`), approved, with `artifact_ok[C.set]`
       true and `candidate_resolution[C.set]` `ok`. It need not be current in its
       database (R7);
     - with live, resolve it independently. Reject any fork downgrade. Require
       `C.set > live.set` and either a fork update, different source commits, confirmed
       unsatisfied dependencies or conflicts on live, or stale live records against
       `[extra]`. Without live, require `first_promote == C.set` instead and apply all the
       candidate checks;
     - `link_gaps(C, extra_versions)` has no `behind` and no `past` (spec B, e2429500).
       `[extra]` has every package C links at the upstream version C was built against. A Qt
       move's promotion is no exception;
     - `[extra]` has `plasma-workspace` and `vercmp(C.pins.plasma, extra plasma-workspace) <= 0`;
     - `stale_records(C, table(C), extra_versions) == []`: compare `exact` records without
       Arch epochs (R20), unlike the linked versions above.

     Without live, skip rules 3 through 6 and 7a. Rule 7's first-set case never reads live.
  2a. **What a candidate links and `[extra]`** (spec B, upstream versions), for each
      candidate C that can still be promoted: no fork downgrade, its artifact is still there,
      and it is current in its database or approved:
      - **`behind` only:** no Promote, and rule 2a emits no Build. C waits, and the job summary
        names each package and the two versions (for example Frameworks still in testing).
        Rule 7a may still build live's sources against `[extra]` for a record move that C
        cannot hold there.
      - **any `past`:** `[extra]` has moved beyond what C links and will not come back. Emit
        `Build(candidate)` of C's three commits, target `extra`, and `Report(relink-<set>)`
        naming the packages. Suppress both only for a verified repository-key candidate S
        with the same three commits and both tag inputs, `artifact_ok[S.set]` true and no
        link gaps against `[extra]`. S must be current in its own database or approved under
        rule 1. Apply rule 2 to S, including `S.set > live.set` when live exists,
        `candidate_resolution[S.set]` `ok`, complete probes, compatible Plasma and no stale
        records. For suppression only, a current S may await approval. Without live, skip
        the set comparison and require explicit first selection only for promotion. The new
        set reaches live only through rule 1, with a new Arch lane and the owner's tags.
  3. **Live resolves `ok`:** no Qt, series or other-move action. This does not block a
     fork update under rule 2. Record moves are rule 7a.
  4. **Live unsatisfied, `classify == "qt"`, nothing promoted:** `Build(rebuild)` from live's
     signed tags (`live.sources.kwin.tag` and `live.sources.plasma_fusion.tag`, each checked by
     `verify_tag` to point at live's commits; if one does not, `Report(rebuild-tag)` and no
     Build), with `live_set=live.set`, live's recipes commit, target `extra`, and `expect`
     covering `[extra]`'s upstream versions for every live Qt module. Keep live's exact fork
     `pkgver`. Task 10 rechecks this baseline and the Qt-only failure under the publication
     lock before signing.
     - It is always the complete set (spec B): `kwin-fusion`, the seven packages, and the
       metapackage pinning their new releases. A partial set cannot install, and Task 5's
       manifest check (`test_load_rejects_incomplete_set`) and Task 7's `check-set.sh` refuse
       one.
     - Task 6 builds it from the tags with makepkg's `?signed` check. Task 7's `verify-set`
       checks both tags again before releasing the artifact ID to Task 10's publisher.
     - It is published without a lane. If `stale_records(live, table(live),
       extra_versions)` is not empty, the rebuild, built against `[extra]` itself, also
       refreshes those parts without their lane. That is decided, not a question (pre-flight
       R15; Decisions table): the watch emits `Report(record-refreshed-by-qt-rebuild)` naming
       the parts, and the Arch lane runs on the published set right after (plan D).
     - After publication the report stays open while live is a `rebuild` set, some `exact`
       record of live differs from `live_previous`'s, and live's kwin commit lacks
       `full-profile/arch` success `set=<live.set>`. This is checked on every run, whether or
       not live resolves, and rule 10 resolves the report once the lane passes.
  5. **`classify == "series"`:** `Report(held-series-<a.b>)`. Users are held by the pin until
     rule 2 promotes an approved release.
  6. **`classify == "other"`:** `Build(candidate)` from live's sources and recipes, target
     `extra`, and `Report(other-move)` naming the unsatisfied dependencies. Keep live's
     tags and require the Arch lane under rule 1.
  7. **Qualify a fresh candidate** (pre-flight R7). Require a verified binding for C. With
     live, reject fork downgrades and require either a fork update (even at identical commits)
     or both different source commits and a newer Plasma Fusion version (`vercmp`). Compare
     verified snapshots as in rule 1 even when C's upload is gone. Without live skip that
     comparison. In either case:
     - `artifact_ok[C.set]` false: require both owner tags verified on C's commits. Do not
       require lane statuses or read the omitted `candidate_resolution`, records or link
       gaps. The tags suffice to request a build, never to promote it.
     - `artifact_ok[C.set]` true: request a fresh set if C has rule 1 approval and either
       a failed resolution (`candidate_resolution[C.set]` not `ok`) or, with live,
       `C.set <= live.set`. Also request one for a strictly newer fork at live's three
       commits if both exact owner tags verify, `C.set < live.set`, C is confirmed noncurrent
       in its database and the latest fork Arch status no longer approves C. The lane
       cannot retest C. This exception permits only a Build, never promotion.

     First filter for the recovery conditions above. For each combination of three commits
     and both tag inputs, take the highest set number **among those needing recovery**.
     Emit one `Build(candidate)` with those inputs, target `extra`, and `Report(relane-<set>)`
     unless a newer set covers the request or rule 2a already requests that relink.
     Qualify the new set through the lanes again.

     For rules 7 and 8, S **covers** a request only if it matches those commits and both
     tag inputs and meets rule 2a's suppression checks: verified binding, `artifact_ok[S.set]`
     true, `S.set > live.set` when live exists, current in its own database or approved,
     and otherwise eligible under rule 2. A current S may await approval; first selection
     is required only for promotion. In these two rules alone, an otherwise qualifying
     testing or beta set still covers the request while waiting solely for `[extra]`
     (`behind`, no `past`). Such a wait does not itself trigger recovery. An unrelated
     resolution failure or stale record disqualifies S.

     For a fork update at live's three commits, defer both recovery and discovery while
     rule 7a has a record move pending in the same database, including the run that promotes
     it. Recheck against refreshed live.

     Displacement alone never triggers a build. Rule 2 can still promote an
     approved noncurrent set from its artifact. An approved set with `past` link gaps is
     rule 2a's; an otherwise eligible set only `behind` waits.

     Emit `Report(binding-<R>)` for each unacknowledged `binding_errors` entry. Never replay
     its manifest, recipes or run title. Continue independently from verified live for a
     move, another verified binding under rule 2a or 7, or an eligible green head under
     rule 8. The report must explain how to recover a still-needed request when none of
     these supplies it (for example, a first set or a deleted or replaced branch). The
     maintainer must dispatch `build.yml` on `main` (Plan A's **Explicit request**) with
     independently checked commits, recipes, tags and target. Require a higher R,
     `kind=candidate`, `signing=repo`, a verified binding and fresh qualification. First
     publication still needs the owner's explicit `promote_set` for the new R.

     A maintainer may record abandonment by reviewed change to `abandoned-sets.json` on
     protected `main`. Key the acknowledgement by repository and R (from the filenames).
     Record the reason and each asset ID and SHA-256 or confirmed absence for `set-<R>.json`,
     `set-<R>.db`, `artifact-<R>.json` and its `.sig`. At review, independently verify the
     higher published replacement's signed binding and qualification for the intended request.
     Record its number, binding digest and evidence. Never infer recovery from issue text, the
     abandoned contents or a later set alone. Compare those four names against a complete
     inventory each watch, without rechecking expiring statuses for this acknowledgement.
     Only an exact match silences that report and emits `Resolve(binding-<R>)` if open.
     Changed evidence reopens it; inconclusive reads cannot clear it. Never modify the snapshot.
  7a. **Record moves** (spec B: a same-series rebuild of unchanged source, through the lane).
      At most one Build, and `[extra]` comes first (pre-flight R6). A candidate *holds* a
      record move when all of these hold:
      - it has live's three commits and both exact tags;
      - its artifact is still there (`artifact_ok`);
      - it is current in its database (`current`: the lane can test it) or approved (rule 2
        can promote it from its artifact);
      - its set number exceeds live's (`C.set > live.set`), as rule 2 requires. A Qt rebuild
        that rule 4 published after C was built leaves C below live, so C holds nothing from
        then on (PR #310 review).

      The branches:
      - **In `[extra]`:** when `stale_records(live, table(live), extra_versions)` is not
        empty, and no candidate that holds the move both has records matching
        `extra_versions` and has no link gaps against `[extra]` (`link_gaps(C,
        extra_versions)` with no `behind` and no `past`), emit `Build(candidate)` from live's
        sources and recipes, target `extra`.
        - A testing-built candidate that also links a newer package than `[extra]` has (say
          Frameworks still in testing) does not hold the move once the move is in `[extra]`.
          An `[extra]`-target build can use what `[extra]` has, rather than wait on rule 2a
          (PR #310 review).
        - Testing falls through to `[extra]` and shows the same move, but no second Build is
          emitted for it.
      - **In testing only:** when `stale_records(live, table(live), extra_versions)` is
        empty, `stale_records(live, table(live), testing_versions)` is not, and no candidate
        that holds the move has records matching `testing_versions`, emit `Build(candidate)`
        from live's sources and recipes, target `testing` (built ahead). Here link gaps against
        `[extra]` do not end a hold: a candidate built ahead links testing's versions by design,
        and rule 2a keeps it waiting until `[extra]` has them.
      - **Any other matching candidate suppresses nothing.** Its manifest stays on
        `candidates`, but it can reach live by no rule:
        - with its artifact expired, rule 2 cannot promote it;
        - unapproved and replaced in its database, the lane cannot test it (the lane installs
          the current set), rule 2 cannot promote it, and rule 2a leaves it out;
        - with a set number not above live's, rule 2 cannot promote it;
        - in the `[extra]` branch, with link gaps against `[extra]`, rule 2a keeps it waiting
          (`behind`) or rebuilds it (`past`), while the move is already in `[extra]`;
        - rule 7 leaves out sets with live's commits and tags.

        Only a Build replaces it. When rule 2a emits the same request for C's `past` gaps (C's
        three commits and both tags are live's, target `extra`), it is one Build (rule 9).
      - **Report:** in both cases, and while a candidate that holds the move waits for its lane,
        `Report(record-move-<part>)`: "<part> was built against <key> <recorded>; Arch has
        <available>; the rebuild is held until its Arch lane passes". It adds what the login
        check does meanwhile, per part:
        - the decoration: off only while the new versions are not yet recorded as tested,
          because the check does not read this record (#305).
        - The style has no `exact` row since #301, so it never has a record move.
      - **Publication** is rule 2's, with rule 1's evidence for live's commits and tags.
  8. **Discovery:** for each eligible green `candidate/*` branch, derive the intended
     `kwin_tag` from its name before looking for a manifest. Use the current branch head,
     `recipes_ref` and the verified Plasma Fusion commit and tag together. Copy `pf_tag`
     exactly from `live.sources.plasma_fusion.tag`, else `pf_release.tag` without live. Emit
     `Build(candidate)` unless a set covers the request under rule 7, rule 2a already
     requests the relink, or rule 7 requests or defers recovery for those inputs.
     Apply rule 9 to that request without falling back to a discovery build.
     `same_sources` compares commits only and cannot decide this alone.
     - Only a branch whose version `X.Y.Z.pfN` is newer (vercmp) than live's kwin-fusion
       upstream version is considered. With no live set, it must be newer than the newest
       set's (pre-flight R14). With no set or `discovery_floor` `None`, discover nothing;
       use the explicit request.
     - It builds from the branch head's commit. The tag name it is to get is derived from the
       branch name and need not exist.
     - The target is `kde-unstable` when the third version part is 80 or more, else `testing`.
     - Every `Build(candidate)` in these rules is built from commits.
  8a. **One candidate at a time per database.** Treat candidate Builds above as proposals.
      Each watch, choose among eligible inputs **before coverage** and rule 9 filtering.
      Otherwise the branch just displaced becomes the next build and displaces its successor.
      - Prioritize live repairs (6, then 7a, retaining the record-move deferral through
        promotion), then relinks (2a), then recovery and discovery together (7 and 8).
        For the same three commits and both tag inputs use the highest-priority target,
        preferring recovery to discovery. Keep all reports for identical requests.
      - Schedule at most one Build per `candidate_db(target)`: `extra` and `testing` share
        the regular database; `kde-unstable` is independent. Within a priority choose the
        highest fork `pkgver` by `vercmp`, then the lexicographically first complete request
        title. Include eligible green heads and verified recovery inputs even when covered.
      - A queued or running candidate with both tag names reserves its database. Different tags
        are not duplicates. If busy, or if the winner is covered under its own rule (including a
        current set awaiting its lane) or in backoff, do not fall through. Neither a past
        successful run nor an untestable snapshot alone reserves the database.
      - For distinct requests delayed by competition, `Report(deferred-<db>)` lists the
        targets, tags, commits, winner and reason. Reconsider on fresh inputs; drop obsolete
        discoveries and never replay a vanished or no-longer-green head from a report.
        Give Plan A's explicit request for a still-needed set once the lane is free, with
        inputs rechecked. Scheduling grants no approval.
  9. **Deduplicate by the complete request**, including both tag inputs. Drop a Build
     another rule already emitted this time (rules 2a and 7a can agree), or one queued or
     in progress. A matching failure less than 6 h old gives `Report(build-failed-<hash>)`
     instead. Normalize `recipes default` to `recipes <recipes_ref>` before comparing (R18).
     Matching commits alone must never suppress a request with different tag inputs.
     Apply these checks to recovery too. A retained binding error is never a build trigger
     by itself; once a verified replacement covers the request, do not dispatch it again.
  10. **Resolve** only reports the watch owns whose conditions have cleared. Reconcile
      Task 7's `build-<kind>-<target>` separately against the newest relevant terminal
      `build.yml` run and attempt for that kind and target. Close on recovery. A late success
      from an older run must not clear a newer failure. Absence from this decision's reports
      is not recovery. Keep these keys distinct from rule 9's `build-failed-<hash>` and
      leave unrelated issues alone.
- Produces: `watch.yml` (schedule `17 * * * *`; `workflow_dispatch` input `promote_set`), with
  jobs:
  - `check`: `archlinux:base`, `contents: read`, `actions: read`, no environment; writes the
    decision JSON as the job output and to the summary.
  - `dispatch`: `actions: write`; `gh workflow run build.yml` per Build, with inputs through
    `env`.
  - `promote`: `archlinux:base` (pacman for `arch-versions.sh` and `repo-add`), `environment:
    repo-signing`, group `arch-repo-publish`. Permissions `contents: write`, `attestations:
    read` (`verify-provenance.sh`) and `actions: read` (artifact by ID and run attempt
    APIs; R8). Extend the workflow permission test to cover calls through `promote.sh`.
    Write `Promote.approval` to AFILE. In that group run `promote.sh` with
    `--set N --approval AFILE` to refresh and recheck all rule 2 inputs before key access.
    Run `publish-live.sh` only on success, still in that group. Only for the owner's explicit
    first `promote_set=N`, pass `--first-promote N` to the former and `--first` to the latter.
    Require verified absence of live and the same N throughout.
  - `report`: `issues: write`.

- [ ] **Step 1: Write the failing tests.** `test_decide.py` builds its states from the
  fixtures; each test asserts the exact action list:
  - `test_no_live_and_no_first_promote_does_nothing`: the otherwise ready first candidate
    below, no explicit selection, no other pending actions.
  - `test_first_promote_publishes_the_named_approved_set`: no live, `first_promote=157`,
    both owner tags, all three Arch results for 157 and both Fedora results give
    `[Promote(157)]` with exactly that evidence. No promotion for another requested number.
  - `test_live_resolving_ok_does_nothing`: live resolves and no `exact` record is stale in
    testing or `[extra]`, so `[]`.
  - `test_plasma_bugfix_needs_no_new_kwin`: `[extra]` goes from 6.8.4 to 6.8.5, live still
    resolves, and no candidate is ready. `testing_versions`, which falls through to `[extra]`,
    shows 6.8.5 too. Exactly one Build is emitted, a candidate with live's three commits and
    target `extra` (pre-flight R6). There is no rebuild and no Build with another kwin commit,
    and `Report(record-move-decoration)` is emitted.
  - `test_record_move_in_testing_builds_candidate_ahead`: `testing_versions` has kdecoration
    6.8.5 and `[extra]` 6.8.4, so `[Build(candidate, live's commits, target testing),
    Report(record-move-decoration)]`; a second call with that candidate current, above live
    and its artifact available emits no Build. Expire only its artifact (`artifact_ok` false)
    and the same Build returns.
  - `test_expired_record_move_candidate_does_not_suppress_its_rebuild`: `[extra]` has
    kdecoration 6.8.5 and a candidate with live's three commits records it; it is current,
    above live and without link gaps against `[extra]`. With its artifact there, no Build;
    with it expired, `[Build(candidate, live's commits, target extra),
    Report(record-move-decoration)]`.
  - `test_replaced_unapproved_record_move_candidate_does_not_suppress_its_rebuild`: a
    candidate C with live's three commits, above live and without link gaps against
    `[extra]`, records the move and its artifact is there, but C is unapproved and
    `current[db]` names a newer set. In `[extra]` (kdecoration 6.8.5 there)
    this gives `[Build(candidate, live's commits, target extra),
    Report(record-move-decoration)]`. In testing only (6.8.5 in testing, 6.8.4 in `[extra]`)
    it gives the same with target testing. The same states with C current in its database, or
    with C approved, emit no Build in either branch.
  - `test_record_move_candidate_below_live_does_not_hold` (PR #310 review), in sequence:
    1. Live is set 157 (kdecoration 6.8.4, Qt 6.12.1). Candidate C, set 160, with live's three
       commits and current in its database, was built in testing and records kdecoration
       6.8.5 and Qt 6.12.2. `[extra]` receives Qt 6.12.2 first. Live no longer resolves
       (`classify == "qt"`), and C is not promoted, since it links kdecoration 6.8.5 and
       `[extra]` has 6.8.4 (`behind`). So the result is `[Build(rebuild, live's tags)]`, and
       there is no record-move Build: kdecoration 6.8.5 is testing-only, and C, above live,
       holds it.
    2. Live is now that rebuild, set 161 (kdecoration 6.8.4, Qt 6.12.2). kdecoration 6.8.5
       reaches `[extra]`. C still records it, but 160 is below 161: `[Build(candidate,
       live's commits, target extra), Report(record-move-decoration)]`, and no Promote(C).
    3. The same state as step 2, with C at set 162, emits no Build.
  - `test_record_move_candidate_with_link_gaps_does_not_hold_in_extra` (PR #310 review):
    candidate C, with live's three commits, current and above live, was built in testing. It
    records kdecoration 6.8.5 and links `kconfig 6.33.0`.
    - In testing only (kdecoration 6.8.5 in testing, `[extra]` at 6.8.4 and `kconfig
      6.32.0`), C holds the move: no Build.
    - With kdecoration 6.8.5 in `[extra]` and `kconfig 6.32.0`: `[Build(candidate, live's
      commits, target extra), Report(record-move-decoration)]`, and no Promote(C) (rule 2a:
      C waits).
    - With `[extra]` at `kconfig 6.33.0`: C holds, and there is no Build.
    - With `[extra]` at `kconfig 6.34.0` (`past`): exactly one `Build(candidate, live's
      commits, target extra)`, with `Report(relink-<C>)` and
      `Report(record-move-decoration)`. Rule 2a's relink and rule 7a's record move are the
      same request.
  - `test_record_move_candidate_held_until_its_arch_lane`: `[extra]` reaches 6.8.5 and the
    candidate has no `full-profile/arch` status, so there is no Promote and the Report stays.
  - `test_record_move_candidate_not_promoted_before_extra_moves`: the lane passed but `[extra]`
    still has 6.8.4, so there is no Promote.
  - `test_record_move_candidate_promoted_after_lane_once_extra_matches`: lane `set=C` on the
    kwin commit and `[extra]` kdecoration 6.8.5 give `Promote(C)` and `Resolve` of the record
    report.
  - `test_ignored_and_pinned_records_trigger_nothing`: kio and ki18n move (`quicklook` and
    `copytext` are `ignore`), so `[]`.
  - `test_kf_move_needs_no_style_rebuild`: kconfig moves from 6.32.0 to 6.33.0 in testing and
    `[extra]`, with the style row `ignore` (since #301), so `[]`. It replaces the earlier pair
    for an `exact` style row.
  - `test_candidate_linking_newer_kf_waits_while_extra_is_behind`: an approved, lane-passed
    candidate built in testing links `kconfig 6.33.0`, and `[extra]` has `6.32.0`. No Promote
    and no Build. (Promoting it would turn the style off, since the login check needs the same
    or a newer KF than the style was built against.)
  - `test_candidate_promoted_once_extra_has_what_it_links`: the same state with `[extra]` at
    `kconfig 6.33.0` (and at `6.33.0-2`, another pkgrel) gives `[Promote(C)]`.
  - `test_extra_moved_past_the_candidate_builds_against_extra`: `[extra]` at `kconfig 6.34.0`
    gives `[Build(candidate, C's three commits, target extra), Report(relink-<C>)]` and no
    Promote. A second call, with that new candidate present and matching `[extra]`, emits no
    Build.
  - `test_only_a_qualifying_set_suppresses_relink`: live is 157. Current 160 links
    `kconfig 6.33.0`; `[extra]` has 6.34.0. Replaced testing set 150 matches 160's three
    commits and both tags, has a verified available artifact and links 6.34.0. Expect
    `[Build(candidate, 160's inputs, target extra), Report(relink-160)]`. Repeat with
    150 approved, with live's own matching snapshot at 157 and with replaced, unapproved 158.
    For a fork update, approved noncurrent 158 passing rule 2 suppresses both. Separately
    keep 160 approved and make matching 161 current pending approval: no relink, even
    without live or first selection. No first promotion either. With live, break 161's
    resolution or make an exact record stale: both relink actions return.
  - `test_qt_move_promotion_needs_extra_to_have_what_it_links`: a Qt move, with a lane-passed
    candidate whose Qt matches the new `[extra]` but which links `kconfig 6.33.0` while
    `[extra]` has `6.32.0`. It is not promoted, and rule 4's no-lane rebuild of live's tags is
    emitted instead.
  - `test_qt_rebuild_that_also_refreshes_a_record_is_reported`: a Qt move while the decoration
    record is stale against `[extra]` gives the rebuild and
    `Report(record-refreshed-by-qt-rebuild)`.
  - `test_record_refreshed_report_stays_until_the_lane_passes` (pre-flight R15): live is that
    rebuild, its decoration record differs from `live_previous`'s, and live resolves. Without
    a `set=<live.set>` lane status the report is emitted again; with one it is resolved.
  - `test_qt_move_rebuilds_live_without_lane`: kind `rebuild`, live's kwin and Plasma Fusion
    tags with live's commits, live's recipes commit, `live_set` equal to live's number
    and `expect` from `[extra]`'s Qt. The request covers the complete set.
  - `test_qt_rebuild_needs_live_tags_on_live_commits`: a live tag that no longer points at
    live's commit, or fails its signature, gives `Report(rebuild-tag)` and no Build.
  - `test_qt_move_promotes_matching_lane_passed_candidate`
  - `test_series_move_is_held_until_an_approved_release`: key `held-series-6.9` and no Build.
  - `test_held_package_bound_or_conflict_is_a_series_move` (pre-flight R13): live unsatisfied
    with `plasma-desktop<6.8.80`, and separately with the conflict `plasma-nm>=6.8.80`, each
    gives `Report(held-series-6.9)` and no Build.
  - `test_new_series_release_promoted_when_approved_and_installable`
  - `test_soname_move_goes_through_the_lane`: `libinput.so=10-64` unsatisfied gives a
    `Build(candidate)` and `Report(other-move)`, and no rebuild.
  - `test_same_source_set_promoted_after_its_arch_lane`: require exactly the fork commit's
    Arch success for this set in `Promote.approval` when both tags also match live.
  - `test_fork_update_waits_until_extra_reaches_its_plasma`
  - `test_approved_fork_update_promoted`
  - `test_arch_lane_for_another_set_does_not_approve`
  - `test_status_older_than_ninety_days_does_not_approve` (pre-flight R17): the same lane
    status 89 days old approves; at 90 and 91 days it does not.
  - `test_aged_out_status_is_reported`: C's tags are ok, its Arch lane status is a day old,
    and its kwin commit's `full-profile/fedora` is 95 days old. The result is
    `[Report(approval-expired-<C>)]`, naming `full-profile/fedora` on that commit, and no
    Promote.
  - `test_promote_carries_its_approving_statuses`: `Promote(C).approval` is exactly the
    statuses rule 1 used: `full-profile/fedora` on the new kwin and Plasma Fusion commits and
    `full-profile/arch` `set=<C>` on each new commit.
  - `test_missing_fedora_lane_blocks_new_kwin_source`
  - `test_unchanged_pf_needs_no_new_pf_lane`: Plasma Fusion's commit is live's, whose tag is
    already in place, so it needs no `full-profile/*` status.
  - `test_tag_on_other_commit_or_other_key_blocks`
  - `test_lane_passed_candidate_without_owner_tag_is_not_promoted`: both lanes passed, but the
    owner has not tagged yet, so nothing is promoted (spec A: tagging is the human step after
    the lanes).
  - `test_candidates_are_requested_from_commits`: every `Build(candidate)` (discovery, record
    move, other move, relane) carries commits. A discovered branch's tag name is derived even
    though no such tag exists.
  - `test_approved_set_older_than_live_is_rebuilt_as_candidate`
  - `test_approved_set_no_longer_current_is_promoted_from_its_artifact` (pre-flight R7):
    `current[db]` names a newer, unapproved set, and C's artifact is there and C resolves
    from its `set-<R>.db`, so `[Promote(C)]`.
  - `test_approved_set_with_an_expired_artifact_is_rebuilt`: `[Build(candidate, C's commits,
    target extra), Report(relane-<C>)]` and no Promote. A second call, with that new set
    present, emits no Build.
  - `test_expired_set_is_rebuilt_after_its_statuses_aged_out`: C's artifact has expired, its
    lane statuses are 91 days old, and its owner tags are ok, so rule 7 still emits the Build.
  - `test_relane_ignores_an_unbound_successor`: a newer matching snapshot lacks a binding.
    With the branch gone, expect the binding report and rule 7's one `extra` request and
    relane report from the older verified, expired C. Repeat with a green matching branch:
    no second Build. A queued request or a replacement covering it stops redispatch.
  - `test_untestable_replacement_does_not_suppress_relane`: live is 157. Newer fork set
    158 has a verified binding, both owner tags and an expired upload. Matching 160 has
    an available verified upload but is replaced and unapproved. With a green matching
    branch and an older expired match, expect only `[Build(candidate, 158's inputs,
    target extra), Report(relane-158)]`. Repeat at live's three commits with a newer fork
    tag. Without the expired sets, discovery alone requests one build.
    Make 160 current awaiting approval or approved noncurrent: if otherwise eligible,
    no Build or relane report, including while testing is only `behind`. Once links match,
    approved 160 promotes. With 160 current but unapproved, an unrelated resolution failure
    or stale record restores the request for 158. With `past` links instead, expect only
    rule 2a's relink. A queued recovery or current qualifying replacement prevents
    redispatch. Without live, no promotion without explicit selection.
  - `test_bad_binding_needs_trusted_reentry`: with neither live nor a trusted floor, or with
    the branch deleted and no verified request, expect only the binding report with explicit
    dispatch instructions. A changed green head above live builds only its own request.
    Selecting the rejected first set cannot promote its replacement.
  - `test_unbound_record_move_does_not_hold`: drop the current matching set's binding in
    the testing-only record move. Require the binding and record reports and one candidate
    from verified live, then no Build with a verified replacement holding the move.
  - `test_live_and_older_sources_are_never_relaned`: live itself, and an approved set with an
    older fork version than live's, give no Build.
  - `test_discovery_ignores_branches_not_newer_than_live` (pre-flight R14): with live
    `6.8.4.pf1`, `candidate/6.8.3-pf1` and `candidate/6.8.4-pf1` give no Build, and
    `candidate/6.8.5-pf1` gives one.
  - `test_discovery_without_live_uses_the_newest_set`: no live set, the newest set at
    `6.8.4.pf1` (the trial's), and the same two branches: `[]`.
  - `test_discovery_with_no_set_builds_nothing`.
  - `test_candidate_branch_with_green_fork_ci_is_built_once`
  - `test_discovery_requires_intended_pf_tag`: a legacy null tag and a queued run with blank
    `pf_tag` at identical commits cannot promote, supply recovery inputs or suppress discovery.
    Expect a binding report and one fresh request with live's exact tag, or `pf_release.tag`
    without live and above a verified discovery floor. Never infer the name from the legacy set.
  - `test_fork_intents_do_not_alternate`: live is `6.8.4.pf1`. Green A (`6.8.6.pf1`)
    needs rule 7 recovery and green B (`6.8.5.pf1`) needs discovery. In either input order
    expect one regular Build (A, `extra`), the relane report and a deferral naming B,
    A's priority and how to request B explicitly.
    With A queued, running, then current and installed for its lane after a successful
    build, repeat the watch: no more regular Builds even with B displaced and unapproved.
    Add a green beta while A runs: only `kde-unstable` builds. In rule 9's failure
    window for A, report the failure without building B. After A qualifies and promotes, B is
    obsolete, so resolve the deferral. Repeat with B newer and current: no recovery of A.
    With discovery alone, remove A before dispatch: reconsider only a still-green B.
    With a competing rule 2a relink, only the relink builds in that database.
  - `test_discovery_distinguishes_tags_at_identical_commits`: call `decide` with an older
    live version, no queued runs, a `v6.8.5-pf1` candidate manifest and a green
    `candidate/6.8.5-pf2` branch at the same three commits. Expect one candidate Build for
    `v6.8.5-pf2` despite `same_sources` being true. Add the matching pf2 manifest and
    expect none. Also distinguish omitted and supplied `pf_tag` at manifest lookup.
    Repeat with healthy live `6.8.5.pf1-157`, current records and all three commits identical.
    Expect one pf2 Build, then no repeat with repository-key candidate `6.8.5.pf2-160`
    bound and available. With matching links and probes, both exact owner tags and fresh
    fork successes (`full-profile/arch` `set=160` and `full-profile/fedora`), expect only
    `Promote(160)` carrying those two results. After promotion expect `[]`.
    No promotion with an absent or wrong tag, wrong commit or package, invalid binding,
    missing or failed Fedora result, failed Arch lane or Arch success for 157. A higher
    set alone, equal `6.8.05.pf1` or older `6.8.4.pf2` cannot advance healthy pf1.
    Even changed recipes or stale live records cannot justify the older fork.
  - `test_same_commit_fork_update_relanes`: lose pf2's bound upload and statuses with
    both owner tags verified. Even a higher-numbered pf1 at the same commits cannot suppress
    the one pf2 `extra` request and relane report. A verified available pf2 replacement
    that covers the request stops redispatch and needs both lanes. It cannot hold a pf1
    record move.
    Repeat with the verified pf2 upload **still available** and a matching green branch:
    1. Live is pf1-157. Approved pf2-160 at the same commits links testing's newer
       `kdecoration`. While `[extra]` is behind, rule 7a builds pf1-161 in testing.
       It displaces 160 in the regular database. Its fork Arch success `set=161`
       supersedes `set=160`. No pf2 Build while 161 waits or when `[extra]` catches
       up and rule 2 emits `Promote(161)`. As a control, if `[extra]` catches up before
       `set=160` is superseded, require `Promote(160)` from its noncurrent artifact.
    2. With 161 live and both pf2 owner tags verified, require one pf2 `extra` Build
       and `Report(relane-160)`, no `Promote(160)` or discovery Build. Include an older
       expired pf2 snapshot. Repeat with the request queued, running and then pf2-162
       current: no further Build.
    3. Neither `set=160` nor `set=161` approves 162. Require its verified binding, both
       owner tags, fresh fork successes (`full-profile/arch` `set=162` and
       `full-profile/fedora`) and all other gates before `Promote(162)`.
       With 162 live, expect no further Build or Promote.
  - `test_beta_branch_targets_kde_unstable`
  - `test_inflight_build_is_not_dispatched_again`
  - `test_run_with_default_recipes_matches_the_watchs_request` (pre-flight R18): a queued run
    titled `… recipes default …` stops the same request with `recipes_ref`.
  - `test_build_request_title`: round-trip `run-name` through the parser and compare with
    `title()`, including signing, both tags, rebuild `live_set` and `expect` in Task 5's
    form (or `-`). A run for an older live number must not suppress its successor.
    At identical commits, two valid `kwin_tag` values must remain distinct, as must blank
    versus supplied `pf_tag` for a candidate. A queued or recently failed run with different
    tags must not suppress the request.
  - `test_failed_build_not_redispatched_within_six_hours`: failed 2 h ago gives a Report and no
    Build; failed 7 h ago gives a Build.
  - `test_cleared_condition_resolves_its_issue`: restrict closure to the relevant reports.
    For `build-<kind>-<target>`, failure then a newer success closes the issue. A late older
    success leaves a newer failure open. Cover multiple attempts of one run, a different
    target, an unrelated issue and a separate `build-failed-<hash>` report.

  `resolve-unit.sh` uses `file://` fixture repositories: a set pinned to qt 6.12.1 against
  `[extra]` with 6.12.2 prints `unsatisfied qt6-base=6.12.1`; against 6.12.1 it prints `ok`.
  A set whose metapackage conflicts with `plasma-nm>=6.8.80`, against an `[extra]` where a
  dependency of the set pulls in `plasma-nm 6.9.0`, prints `conflict plasma-nm>=6.8.80` and
  exits 0.

  `test_gather.py` (fake `gh`, `curl` and scripts, recording their arguments):
  - `test_versions_asked_only_for_arch_rows` (pre-flight R5): `arch-versions.sh` is asked for
    `kdecoration`, `kconfig`, `kio` and `ki18n`, and never for `kwin-fusion`;
  - `test_gather_first_promotion_without_live`: pass `gather.state(now, 157)` to `decide`
    with no live release, the approved candidate above and distinct source commits. Assert
    the candidate recipes ref, `exact` and `ignore` queries (including names absent from
    `linked`), Qt modules, linked versions and `plasma-workspace`. No live resolution or
    testing probe. Matching versions yield only `Promote(157)` with all five statuses.
    Missing or lagging `plasma-workspace`, a missing table or a stale exact record blocks
    promotion;
  - `test_gather_candidate_uses_its_recipes`: give live and C different recipes commits
    with different record mappings. Check both lookups and the union of requested packages.
    Through `decide`, a stale candidate-only `exact` row blocks promotion even when live's
    table would pass. Correct that version and the otherwise eligible C promotes;
  - `test_gather_missing_live_only_dependency`: in Task 10's fixture, live's `exact` row
    names `old-lib`, absent from `[extra]` and testing. Preserve both explicit `None`
    results and check live resolution separately. `decide` emits `Promote(C)` for the
    approved replacement. A missing candidate version or incomplete probe prevents it;
  - `test_candidate_resolved_from_its_own_db`: a set that is not current is resolved from
    its `set-<R>.db`;
  - `test_expired_artifact_is_read_from_the_api`: the recorded ID is expired or gone,
    while the fake API offers a later attempt's same-name substitute. Expect `artifact_ok`
    false and no resolution or table for C. With both owner tags but no remaining statuses,
    pass the state to `decide`: rule 7's rebuild for eligible sources and no promotion.
    Repeat without live, then with a bad owner tag (no relane);
  - `test_bad_binding_does_not_block_discovery`: omit the binding, then break its signature
    or snapshot hash. A matching manifest cannot hold a move or suppress a green branch
    above live. Expect a report and one fresh repository-key request from rule 8. Substitute
    bogus source and recipes commits: no lookups from them and the same request. Add a
    verified matching set and expect no further Build. An API failure blocks all actions;
  - `test_abandoned_binding_report`: stop after uploading `set-158.json`. A qualified 160
    alone leaves `binding-158` open. With the exact reviewed acknowledgement, resolve only
    that report and keep it quiet after statuses expire. Change an asset ID, digest or
    missing component to reopen it. An API error cannot resolve it. Always exclude 158;
  - `test_gather_uses_bound_artifact_id`: assert the exact ID and attempt queries even
    after a rerun. Missing or stale binding, mismatched metadata and API errors must not
    select another upload, authorize promotion or count as confirmed expiry;
  - gather run and attempt order for recovery, including out-of-order results.

  `arch-versions-unit.sh`: `extra` `6.12.1-1` and `extra-testing` `6.12.2-1` give `6.12.1`
  (`--target extra`) and `6.12.2` (`--target testing`); `1:2.0-1` is printed `1:2.0`; a
  missing name exits 3. A `kdecoration` only in `[extra]` is printed from `[extra]` with
  `--target testing` (testing falls through to the stable repository, as pacman does). With
  `--allow-missing`, a name only in `extra-testing` gives `NAME -` with `--target extra`, and
  exit 0.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.** `gather.py` only reads (gh, curl, the two scripts); `decide.py` is
  pure.
- [ ] **Step 4: Run them and see them pass,** with ruff, ShellCheck, actionlint, zizmor and
  `test_workflows.py` (whose `EXPECTED_JOBS` gains `watch.yml: check, dispatch, promote,
  report`; Task 4's job tests now print `promote` among the jobs they examined). Then dispatch
  `watch.yml` by hand. Expected: `[]` if no report needs reconciliation, no set is approved
  and discovery has the original inputs (R14). With no live set the lower bound is the newest
  set's fork version, `6.8.4.pf1` for the Task 8 and 9 inputs. The branches
  `candidate/6.8.3-pf1` and `candidate/6.8.4-pf1` are at or below it (vercmp -1 and 0).
- [ ] **Step 5: Commit.** `Follow Arch's [extra] and publish, hold or report`.

### Task 12: The watch's own alarm, and the docs

**Files** (plasma-fusion):
- Create: `tools/checks/arch-repo-alive.sh`, `tools/checks/tests/arch-repo-alive-test.sh`
  (registered in `tools/checks/tests/run.sh`)
- Modify: `.github/workflows/plasma-watch.yml` (a new job `arch-repo` after line 116),
  `docs/parts/ci.md:22`
- Modify: `docs/full-profile.md` (the Arch rows and a short "Arch: the full profile's
  repository" section), `docs/parts/system.md`, `docs/RELEASING.md` (step 2: the Arch
  candidate and its lane statuses; step 5: the watch publishes, check `set.json`)

**Interfaces:**
- Produces: `tools/checks/arch-repo-alive.sh REPO [MAX_HOURS]` (default 6). It exits 0 when
  `watch.yml`'s state is `active` and its newest successful run is younger than MAX_HOURS, and
  1 otherwise, with one line naming the reason.

- [ ] **Step 1: Write the failing test** (fake `gh`):
  - `active` and 1 h exits 0;
  - `disabled_inactivity` exits 1 with `the watch is disabled (disabled_inactivity)`;
  - 7 h since the last success exits 1 with `no successful watch run for 7 h`;
  - an API error exits 1.
- [ ] **Step 2: Run it and see it fail.** `bash tools/checks/tests/run.sh`. Expected: FAIL.
- [ ] **Step 3: Implement the script and the `arch-repo` job.** The job has `issues: write` and
  keeps one `arch-repo` issue in plasma-fusion, the plasma-watch pattern. Write the docs:
  - URLs, how sets are identified and approved, the pins, and what each Arch move does: a Qt
    move (the complete set rebuilt from the signed tags), a Plasma bugfix (no new KWin; record
    moves through the lane, built ahead when possible), a new series, and other moves;
  - while a record move waits, the login check holds the decoration off only until the new
    versions are recorded as tested, because it does not read the decoration's record (#305);
  - candidates are built from commits, and live sets only from the owner's signed tags on the
    tested commits;
  - full builds carry no AUR rebuild hook: on a full machine the repository rebuilds parts;
  - a candidate can leave its database and still qualify while its signed record identifies
    the original artifact ID and attempt and the artifact and approvals last. After artifact
    expiry or without a binding it needs a new build and qualification;
  - promotion waits for `[extra]` to match the upstream versions of the candidate's external
    links (for example, while Frameworks is still in testing). If `[extra]` has passed a
    linked version, rebuild against `[extra]` through the lane;
  - within the series the lag is kept by the tag-day pipeline, not by the pins (spec B);
  - provenance: the pinned inputs, the attestations, and the stated limit ("it cannot catch a
    compromised package inside Arch's own repositories, which would affect Arch's own builds
    the same way");
  - a live `set.json` carries the statuses that approved it (`approval`). For promotion a lane
    result must be available and younger than 90 days (R17);
  - a pointer to the dedicated README.

  ADR 0001's channel notes and full-profile.md's fork-update rule stay with plan D (rollout
  step 5).
- [ ] **Step 4: Run it and see it pass,** with `tools/checks/shellcheck.sh`, `reuse lint` and
  actionlint.
- [ ] **Step 5: Commit.** `Watch the Arch repository's watcher and describe the repository`.

---

## Self-review

**Spec coverage** (section B, A's "Tag day", D's "Fork update" and "Rebuild", rollout steps
1 and 2, and the interfaces for the other plans):

| Requirement | Task |
|---|---|
| Two signed repositories, one stable `Server` URL each | 4, 7, 10 |
| Builds in fork CI's Arch image | 6 |
| Live builds against `[extra]` | 6, 11 |
| Candidates against testing, `kde-unstable` or `[extra]` | 6, 11 |
| Candidates from the candidate branch's commit (no tag needed); live built only from signed tags (the recipe checks the signature); both of the owner's tags, the fork's and Plasma Fusion's, on the tested commits | 1, 2 (`--from commit` and `--from tag` forms), 5 (`verify_tag`, `built_from`), 6 (form from `--kind`; `HEAD` against the tested commit), 7 (`verify-tag.py` before signing a rebuild), 10 (promotion checks both tags), 11 (rule 1 for every set; rule 4 from live's tags) |
| The seven built against kwin-fusion | 6 (navigation check) |
| The metapackage | 2 |
| Full builds told from stock ones: a pkgrel the AUR never uses, exact `pkgver-pkgrel` deps; no AUR hook in full builds | 2 (`check_pf_full_build_drops_the_hook`), 3 (`check_stock_build_cannot_stand_in`), 5, 8 (the hook is gone in the guest) |
| Every Qt module pinned, for kwin-fusion and the compiled packages, and a build check against what KWin links | 1, 2, 3, 6 (link check) |
| Series hold over Arch's whole `plasma` group, read at build time and recorded: kwin-fusion bounds the Plasma packages KWin is built against; the metapackage bounds every member the set depends on or the login check watches, and gives a versioned conflict for every other member (holds an installed one, installs no absent one); the gate list is a subset check; pacman's handling of the conflict tested | 1 (`plasma_group`, held lists, epochs, `check_pins_group_refusals`, `check_pins_gate_refusals`), 2 (`stamp.sh full`, `check_full_holds_the_whole_group`, `check_full_covers_the_login_checks_packages`, `check_full_carries_epochs`), 3 (`check_installed_unrelated_member_held_by_its_conflict`, `check_conflict_never_installs_an_absent_member`, `check_epoch_member_not_refused_inside_the_series`, `check_no_watched_package_moves_alone`), 5 (manifest checks), 6 (group read in the build root), 7 (`check-set.sh` hold, `check_rejects_hold_differing_from_manifest`), 8 (the trial checks every member) |
| A fork update rebuilds all nine | 5 (`test_load_rejects_incomplete_set`), 6, 11 |
| No-lane rebuild for Qt moves only, always the complete set; new series held; sonames and other moves through the lane; a stale record that a Qt rebuild refreshes is reported and laned right after (decided, pre-flight R15) | 3, 5 (`test_load_rejects_incomplete_set`), 7 (`check-set.sh`), 11 (rules 3–7, `test_record_refreshed_report_stays_until_the_lane_passes`) |
| Plasma bugfix: no new KWin; a part whose record names a changed library rebuilt through the lane, built ahead against testing; the login check holds the decoration off only until the new versions are recorded (#305) | 2 (`records.tsv`), 5 (`stale_records`), 6 (records in the manifest), 11 (rule 7a and its tests), 12 (docs) |
| Publishing when Arch moves | 10, 11 |
| A candidate is promoted only once `[extra]` has every package it links at the version built against (the build records them); while `[extra]` differs it waits, or a candidate built against `[extra]` goes through the lane | 5 (`Manifest.linked`, `link_gaps`), 6 (step 8 records `linked`), 10 (`promote.sh` exit 9), 11 (rules 2 and 2a and their four tests) |
| The Qt rebuild from the live set's own signed tags, never an unpassed candidate | 6, 7, 11 (rule 4) |
| The lag within the series is not bounded by the pin | stated (Global Constraints, Task 12 docs); nothing to build |
| Repository-only key, never the release key | 7, 9 |
| No secrets where source is built or scripts run; artifact check of names, versions and commits | 4 (workflow tests), 7 (`check-set.sh`) |
| Provenance: pinned inputs, every package attested, verified ID from the same run; promotion checks the bound ID, original attempt and both signed tags | 4, 6 (`attest`), 7 (`verify-set`), 8 (trial), 9 (signed record), 10 (R16), 11 (availability), 12 (limits) |
| `--full-restore`: clean stock build, one libalpm upgrade and swap, verify before cleanup | Plan C (series-ahead and failure cases in disposable roots) |
| Copr token as a secret, handled the same way | 9 (stored), plan A (use) |
| Installer carries the armored key | 9 (file and fingerprint), plan C (embedding) |
| Rollout 1: the trial | 8 |
| Rollout 2: the key and the secrets | 9 |
| Rollout 2: fingerprint into `install.sh` | **moved to plan C** |

**Pre-flight and implementation rulings**, where each is applied:

| Ruling | Where |
|---|---|
| R1 full builds ship no AUR hook | Decisions; plan C interface; 2 (`stamp.sh plasma-fusion`, `check_pf_full_build_drops_the_hook`, `check_stock_pkgbuild_keeps_the_hook`); 8 (guest check, `test_fails_when_the_aur_hook_remains`); 12 (docs) |
| R2 makepkg as `builder` | 1 (`run_makepkg`, `check_makepkg_runs_as_builder_under_root`); 2 (the same check over the new subcommands); 6 (steps 2, 5, 7 and 11, `check_runs_makepkg_as_builder`) |
| R3 whole-block rewriting, named token forms | 1 ("How the stamp edits a recipe", `check_stamp_rewrites_multiline_blocks`, `check_stamp_refuses_unknown_tokens`); 2 (`check_pf_rewrites_the_real_depends_blocks`, Step 3) |
| R4 versions read from the fixture | 2 (`PFV` in every test), 3 (`<pkgver>` from the set) |
| R5 Arch asked only for `exact` and `ignore` rows | 2 (records text); 5 (`stale_records`); 11 (`extra_versions`, `test_versions_asked_only_for_arch_rows`) |
| R6 one record-move Build, `[extra]` first | 11 (rule 7a, `test_plasma_bugfix_needs_no_new_kwin`) |
| R7 one set per database; promotion from the build artifact; rebuild after expiry | Decisions; plan D interface; 5 (`Manifest.signing`); 6 (90-day artifact); 7 (`publish-candidates.sh`, no `--db-only`); 10 (`promote.sh`); 11 (`artifact_ok`, rules 2, 2a, 7 and 7a and their tests) |
| R8 `promote` job permissions | 7 (`test_signing_jobs_can_read_what_they_verify`); 11 (`promote` job) |
| R9 throwaway key published with the set | 7, 8 (KEY_URL, FPR); 9 uses a separate pinned key |
| R10 dummies for every dependency, no `-dd`, one transaction | 3 (generator, the names today, S0 and S1, `check_dummies_cover_every_dependency`, `check_replaces_kwin_in_one_transaction`) |
| R11 conflicts computed from the fixture; a mutation that can fail | 1 (the shared fixtures); 2 (`check_full_depends`); 3 (Step 4 mutation) |
| R12 real-set pins from `set.json` | 3 (real-set mode, 13 checks); 6 (step 11 order, `check_manifest_written_before_the_pins_check`) |
| R13 held bounds and conflicts are a series move | Decisions; 5 (`classify`, `test_classify`); 11 (`resolve.sh` conflicts, `test_held_package_bound_or_conflict_is_a_series_move`) |
| R14 discovery only above live (or the newest set) | Decisions; plan A interface; 11 (rule 8, three tests, Step 4) |
| R15 a Qt rebuild that refreshes a record: kept | Decisions; plan D interface; 11 (rule 4, `test_record_refreshed_report_stays_until_the_lane_passes`) |
| R16 promotion's run is intended | Global Constraints (Provenance); 10 (`promote.sh`) |
| Repository facts | 2 (`RELEASING.md:140-143`, `PFV`); 8 (`v0.9.1` on `abace0c4…`, the AUR's stock 0.9.1); manifest example (`v0.9.1`) |
| R17 time-limited approvals; promotion copies them | Decisions; plan D; `approval`; 5, 10, 11, 12 |
| R18 the ten small items | 1 (`rules.sh`); 3 (gate path filter); 4 (`EXPECTED_JOBS`, per-job permissions, branch-policy readback, REUSE for `tests/fixtures/**/*.json`); 5 (`git gnupg`, `expect_text`); 6 (`run-name` defaults, `--pf-tag` test, per-job permissions); 7 (`lib/rules.sh`, `rules-copy-unit.sh`, hand-written attestation fixtures); 8 (`build.yml` runs the trial's test); 9 (`ci.md`); 11 (`BuildRequest.signing`, rule 9's `default`) |
| R19 target `extra` and the upstream version, accepted | Decisions (two rows; #308) |
| R20 exact records exclude epochs | 5 (`stale_records`), 11 (rules 2 and 7a) |
| R21 isolated `attest` job | 4 (permissions), 6 (guard and attest), 7 (job dependencies) |
| R22 read-only `verify-set` passes the immutable ID | 7, 8, 10 (rebuilds) |
| R23 recoverable candidate uploads and pruning | 7 (snapshots), 8 (throwaway trial) |
| R24 refuse live signing until checked paths exist | 7 (both modes), 10 (live gates) |
| Repository priority for stock replacement | 8 (candidates first), plans C and D |
| Tag-aware discovery, deduplication and build report recovery | 11 (rules 8, 9 and 10) |

**Step scan.** Each code step names its file, signature and pinned values; each test step names
its checks and exact strings. No step says "handle errors" without the exit code and message.

**Type consistency:**
- `upstream`, `within`, `classify`, `Manifest.pins`, `Manifest.records`,
  `Manifest.built_from`, `Manifest.linked`, `link_gaps`, `same_sources`, `RecordRow`,
  `stale_records` and `verify_tag` (Task 5) are the names Tasks 6, 7, 10 and 11 use.
- `arch-versions.sh --allow-missing`'s `NAME -` is the `None` that `link_gaps` reads as
  `behind` (Tasks 5, 10, 11).
- `records.tsv`'s columns (Task 2) are `RecordRow`'s fields. Task 11 selects the table
  by each set's recipes commit, including the first candidate before live exists.
- Task 9 adds `--exact-attempt` to Task 7's `verify-provenance.sh` for repository-key
  candidates and Task 10 promotion. The signed artifact record is separate from schema 1.
- `pins.json` (Task 1) is the manifest's `pins`, with `plasma_watched` among its fields;
  `fixtures/pins-6.8.4.json` has the same shape, and `arch-full-pins.sh` reads either.
- `Manifest.signing` (Task 5) is `build.yml`'s `signing` input (Task 6), checked by
  `check-set.sh` (Task 7) and by `promote.sh` (Task 10).
- `classify` (Task 5) reads `plasma_deps`, `plasma_held_depends` and `plasma_held_conflicts`,
  and the `unsatisfied` and `conflict` strings of `resolve.sh` (Task 11).
- `candidate_resolution` and `artifact_ok` (Task 11) are keyed by set; `set-<R>.db` (Task 7)
  is what the resolution reads.
- `sign-set.sh` has no `--db-only`; Tasks 7, 9 and 10 call it with `--throwaway` or
  `--key-env`.
- `Promote.approval` (Task 11) supplies `promote.sh --approval` (Task 10). The status map
  key and `Status` together supply Task 5's `Approval` fields. `Manifest.approval` records
  exactly the entries independently verified at promotion.
- `expect_text` and `parse_expect` (Task 5) are the form of `build.yml`'s `expect` input and
  `build-set.sh --expect` (Task 6) and of `BuildRequest.title()` (Task 11).
- `rules.sh` (Task 1) and `lib/rules.sh` (Task 7) are the same bytes, tested.
- `plasma_group`, `plasma_held_depends`, `plasma_held_conflicts` and `epoch` (Task 1) are the
  manifest's `pins` fields that Tasks 2, 5 and 8 and the plan C interface read.
- `--gate` names the same file for `pins.sh` and `stamp.sh full`: Task 6 takes it from the
  Plasma Fusion source commit.
- Task 11 updates `BuildRequest.title()`, its parser and Task 6's `run-name` together.
  Tag inputs distinguish requests. `same_sources` still compares the three commits.
- The database names, `set=<R>`, `current-<db>.json`, `set-<R>.json` and the xdata keys
  `source`, `recipes`, `set` are the same in Tasks 1, 2, 5, 7, 10, 11 and the interfaces.

**Review Focus.** Each of its five lines has a named test in the task that owns the code. Of the
two stated limits, the build job's isolation is tested; the reach into Arch's own repositories
is stated in the docs.

**Proportion.** No function bodies: the plan gives signatures, test names and assertions. It is
about four times the spec's length. That comes from twelve tasks for one section, the decisions
table and the other plans' interfaces, which the brief asked for. No code is transcribed.

**Not in this plan:** tracking and Copr use (A); installer, status and the `install.sh` key
(C); lanes, ADR 0001's channel notes and full-profile.md's fork-update rule (D); a keyring
package for key rotation (follow-up); the AUR route (spec non-goal).
