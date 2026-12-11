<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# The Full Profile's Arch Repository Implementation Plan

> **Execution:** task by task, test first, each task reviewed before the next. Steps use checkbox
> (`- [ ]`) syntax for tracking.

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
  or by the owner's signed tags for a Qt rebuild. It records a build-provenance attestation for
  each package and hands the set on as an artifact.
- **Publish:** a separate job, in a GitHub environment limited to `main`, takes packages only
  from its own run's build job. It verifies each attestation and checks the artifact against
  the request, then signs it and publishes it as release assets. Candidates go to the fixed
  prerelease `candidates`; each live publication is a new release served through
  `releases/latest/download`.
- **Watch:** an hourly `watch.yml` asks pacman whether the live set still installs against
  Arch's `[extra]`. Depending on why not, it rebuilds for a Qt move, holds for a new Plasma
  series, or sends any other move through the Arch lane. It also notices when a Plasma library
  a part was built against changes in `[extra-testing]` or `[extra]`, builds that candidate
  ahead, and holds it until its Arch lane passes. It promotes approved candidates.

**Tech Stack:** bash, pacman 7.1 tools (makepkg, repo-add, vercmp, pacman-conf), GnuPG
(ed25519), podman, GitHub Actions with the gh CLI, Python 3 standard library (unittest),
the `archlinux:base` and `archlinux:latest` images.

**Spec:** `docs/superpowers/specs/2026-12-10-arch-full-profile-design.md`
at commit `e2429500` (PR #302, merged as `0a463901`): section B, A's "Tag day" (what candidates and live sets are
built from), D's "Fork update" and "Rebuild", and rollout steps 1–2. Sections A, C and D are
separate plans; this one defines what they consume ("Interfaces for the other plans").

## Global Constraints

- **Commits:** every commit is signed and carries exactly one trailer,
  `Signed-off-by: Wisbendji Fimerlus <archledger236@gmail.com>`.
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
  - The publish job runs in environment `repo-signing` (deployment branch `main` only). It
    checks the artifact's names, versions and source commits against the request before it
    signs.
  - No PKGBUILD, `.INSTALL` or project build script is executed in a job with a secret.
  - The Copr token (plan A) follows the same rule.
- **Provenance** (spec B, verbatim): "the build's inputs are pinned (the container image by
  digest, the source by commit, the fork and Plasma Fusion by their commits for a candidate and
  by their signed tags for a Qt rebuild; a candidate reaches live only by promotion, which checks
  the owner's signed tags, the fork's and Plasma Fusion's, against the attested commits), and the
  build job records a GitHub build-provenance attestation for each package. The publish job
  accepts packages only from its own workflow run's build job and verifies each attestation (the
  package's digest, the workflow and the commit) before signing." Its limit, stated wherever
  provenance is documented: "it cannot catch a compromised package inside Arch's own
  repositories, which would affect Arch's own builds the same way".
- **The publish environment** (spec B, verbatim): "limited to the workflow repository's
  protected `main` through a GitHub environment (a fork candidate's commit is an input of that
  run, not the branch it runs from; candidates go only to the candidates repository, and only a
  promotion under the owner's signed tags reaches live)".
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
- **Spec requirements, verbatim from A, B and D:**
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
  - "The Plasma series is pinned (for 6.8: `>= 6.8.0` and `< 6.8.80`; KDE numbers the next
    series' pre-releases from x.y.80, so 6.9's betas, 6.8.90 and 6.8.91, stay out):
    `kwin-fusion` with versioned dependencies on the Plasma packages KWin is built against, and
    `plasma-fusion-full` holding every installed package of Arch's `plasma` group at the series:
    those the set depends on or the login check watches (`plasma-workspace`, which itself
    depends on `kwin`, so `kwin-fusion` cannot; `plasma-desktop`, `aurorae`, `plasma5support`,
    `kdecoration` and the rest) through versioned dependencies, and any other installed one
    through a versioned conflict, which does not install it (the builder tests pacman's
    handling). The group's members are read from Arch at build time, so no part of Plasma moves
    to the next series ahead of the rest".
    - The upper bound is always the series' own `X.Y.80`, never `X.(Y+1)`: 6.9's is
      `>= 6.9.0`, `< 6.9.80`.
    - **The group** is `pacman -Sgq plasma` in the build root, against the target's
      repositories. It is recorded in the manifest (`pins.plasma_group`). `kwin` is a member,
      held by kwin-fusion instead.
    - **Depended on:** every member that kwin-fusion or any of the seven depends on, plus every
      name the login check watches (`plasma_watched`). These get `NAME>=E:X.Y.0` and
      `NAME<E:X.Y.80`.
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
  - **Promotion waits for what a candidate links** (B, "Publishing when Arch moves"): "A
    candidate built ahead is promoted only once `[extra]` has every package it links at the
    version it was built against (the build records them); while `[extra]` differs, say with
    Frameworks still in testing, it waits, and a candidate built against `[extra]` goes through
    the lane instead."
  - The Qt rebuild: "it rebuilds the live set's own source (the signed tags it was built from,
    never a candidate that has not passed) against the new `[extra]` (a higher `pkgrel`) and
    publishes that without a lane run, always as the complete set (`kwin-fusion`, the seven
    packages and the metapackage pinning their new releases), since a partial set cannot
    install: this exemption covers Qt moves only".
  - The lag (B, "Pins"): "The pin does not bound the lag within the series: if a fork update is
    late and Arch moves two bugfixes ahead, pacman installs that too. The tag-day pipeline (A)
    keeps the lag at one bugfix". Nothing in this plan bounds it either: the series pins only
    keep out the next series.
  - "A Plasma bugfix within the series needs no new KWin (the series pin), but parts whose
    built-against record names a changed Plasma library (the decoration's KDecoration) need a
    rebuild of unchanged source: like any rebuild other than Qt's, it goes through the Arch lane
    first, as a candidate built ahead against Arch's testing repositories so it is ready when
    Arch moves. Until it is published, the login check keeps the decoration off only while the
    new versions are not yet recorded as tested; it does not read the decoration's build record
    (#305), the same for stock users." "A new Plasma series waits for a release that passed the
    lanes, and a library's new soname is another rebuild through the lane."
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
    - **Finding for the coordinator:** run interactively, the same `-Syu` asks "Remove
      plasma-fusion-full? [y/N]", and a user who answers y removes the metapackage. kwin-fusion
      then still holds KWin's ten Plasma depends, but the rest of the group can move to the next
      series. The default is safe and `--noconfirm` is safe, so this is a note for plan C's
      docs and installer messages, not a workaround here. Task 3 tests the `--noconfirm`
      behaviour at runtime.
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
    - The certificate names the run, not the job, so the job is bound through the artifact the
      publish job downloads from its own run.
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
- **An attestation is only as trustworthy as the build job's isolation.** The job holds
  `id-token: write`, so the sources' build code must never reach the runner's token. It runs
  inside podman with an explicit environment (tested: Task 6,
  `test_build_container_gets_no_runner_tokens`).

## Decisions the design left to the builder

| Decision | Choice | Reason |
|---|---|---|
| Hosting | GitHub release assets. Live: a new release `live-<R>` per publication, served through `releases/latest/download`. Candidates: one fixed prerelease, `candidates`. | The `latest` redirect switches every file at once and is sent `cache-control: no-cache`; Pages serves `max-age=600` (both checked 2026-12-10), so a database and its signature could disagree for 10 minutes. |
| Where the workflows live | A dedicated public repository, **archledger/plasma-fusion-full-arch**, pinning a plasma-fusion commit for the recipes (`recipes.ref`). | Its own `releases/latest` is free (plasma-fusion's serves `install.sh`, the fork's is its release), and the signing environment sits away from plasma-fusion's many workflows. |
| Where the recipes live | `packaging/arch/` in plasma-fusion (as now), with `pins.sh` and `stamp.sh`; the build, check, sign and publish scripts in the dedicated repository. | The spec keeps the PKGBUILDs in the repository. Plasma Fusion owns what the packages are; the dedicated repository owns building and publishing. |
| Names | pacman sections `[plasma-fusion-full]` (live), `[plasma-fusion-full-candidates]` (target `extra` or `testing`), `[plasma-fusion-full-beta]` (target `kde-unstable`). Workflows `build.yml`, `watch.yml`, `checks.yml`, `commits.yml`. Environment `repo-signing`. Issue label `arch-repo`. | Mirrors the Copr projects. A beta database exists because a 6.9 beta set and a 6.8 set can be under test at once, and a database holds one version per package. |
| `pkgrel` scheme (spec: "a `pkgrel` the AUR never uses") | Every package of a set gets `pkgrel = R = run_number + 100` of `build.yml`, the only workflow that builds, so R ≥ 101. The AUR PKGBUILD's `pkgrel` stays ≤ 99 (tested). | No stored state, and the numbers only grow. vercmp checked 2026-12-10: `0.9.0-101` > `0.9.0-1` (1), `0.9.0-99` < `0.9.0-101` (-1), `0.9.0-1` vs `0.9.0-157` is -1, so a stock build never satisfies `plasma-fusion=0.9.0-157`. Publication refuses any R not above live's. |
| Which Qt modules are pinned | **kwin-fusion:** every `qt6-*` in its depends, which follow Arch's `kwin`. On Arch's `kwin 6.8.4-1` that is qt6-5compat, qt6-base, qt6-declarative, qt6-svg, qt6-tools. **Compiled Plasma Fusion packages:** every `qt6-*` in each one's depends, plus `qt6-base`, which they all link. A build check requires the owner of every linked `libQt6*` to be pinned. | The design (`e2429500`) states both the list and the link check, and names qt6-tools for one configuration plugin's `libQt6UiTools` (`kcm_kwin4_genericscripted.so`, checked 2026-12-10). Following the depends keeps the pin right as Arch changes it. The link check catches a module the depends miss: settings and navigation link qt6-base without depending on it. |
| How the series is held | The group is `pins.plasma_group`: `pacman -Sgq plasma` in the build root against the target's repositories, with each member's version. **kwin-fusion** bounds `plasma_deps`, its depends that are group members; on 6.8.4 that is aurorae, breeze, plasma-activities, kdecoration, kglobalacceld, knighttime, kscreenlocker, kwayland, milou and libplasma. **plasma-fusion-full** bounds `plasma_held_depends`: every member that kwin-fusion or any of the seven depends on, plus `plasma_watched`, the login check's `DB_PACKAGES[pacman]` read statically from the Plasma Fusion source commit's `gate.sh`. It also gives `conflicts=('NAME>=E:X.Y.80')` for every other member (`plasma_held_conflicts`: plasma-nm, plasma-pa, bluedevil, powerdevil, discover, …). `kwin` is excluded from both lists, since kwin-fusion holds it. | The design (`e2429500`): the whole `plasma` group is held, depended-on members by dependencies and the rest by a conflict that holds an installed member without installing an absent one. Group membership replaces the earlier version-in-series guess for `plasma_deps`. Today both give the same ten. The watched list is now a subset check, not the source of the list. `plasma-workspace` stays off kwin-fusion because it depends on `kwin`. **Limit:** a member Arch adds to the group after a set was built is not held until the next set. |
| Series bounds | The upper bound is always the series' own `X.Y.80`, never `X.(Y+1)`. A release built against `a.b.c` (c < 80; series a.b) pins `>= a.b.0` and `< a.b.80`. A pre-release (c >= 80, belonging to series a.(b+1)) pins `>= a.b.80` and `< a.(b+1).80`, so a 6.9 beta set accepts 6.8.90 to 6.9.x. Each name's bounds and conflict carry that name's own epoch (`bluedevil>=1:6.8.0`, `bluedevil<1:6.8.80`, or `bluedevil>=1:6.8.80` as a conflict), and series membership is judged on the version without the epoch. | The owner's decision, in the design at `e2429500`: KDE numbers the next series' pre-releases from x.y.80 (soft freeze), x.y.90 and x.y.91 (betas). vercmp checked 2026-12-10: `6.8.90` and `6.8.91` vs `6.8.80` are 1; `6.8.5` and `6.8.5.1` vs `6.8.80` are -1; `6.8.90 6.9` is -1, which is why `< 6.9` is not used. `1:6.8.4` vs `6.8.80` is 1, which is why the epoch is carried. |
| Soname moves | Each compiled package (kwin-fusion and the six) also depends on `libX.so` for every one of its dependencies whose Arch package provides `libX.so=…` (libinput, libdisplay-info, libei, libxkbcommon, tesseract, …). makepkg versions them. | The spec sends soname moves through the lane, and that needs pacman to refuse them first. Without these, `pacman -Syu` would install the new library under a KWin linked to the old one. |
| Detecting Arch's moves | Hourly (`17 * * * *`), pacman resolves `plasma-fusion-full` from `[core]`, `[extra]` and our repository in a throwaway root, using `fastly.mirror.pkgbuild.com` (the image's first mirror). Unsatisfied dependencies are classed: only pinned Qt is a **Qt move**; a Plasma bound is a **new series**; anything else (a soname, a package gone) is an **other move**. | pacman's own answer is what a user's `-Syu` will meet, and it covers every pin at once. The build root uses the same mirror. |
| Publishing rules | **Qt move:** promote a lane-passed candidate that installs, else rebuild the live sources from their signed tags and publish without a lane, always the complete set (`kwin-fusion`, the seven, and the metapackage pinning their new releases). **Plasma bugfix:** no new KWin. A part whose record names a changed library (see "Record moves") gets a candidate of the live sources built ahead, published after its Arch lane. **New series:** held, reported, until an approved release installs. **Other move:** a candidate of the live sources, published only after its Arch lane. **New source** (fork update, Plasma Fusion release): promoted once approved, installable, and `[extra]` has every package it links at the version it was built against. **Every promotion**, a Qt move's included, waits while `[extra]` is behind what the candidate links, and becomes a candidate built against `[extra]`, through the lane, once `[extra]` has moved past it (see "Linked versions"). | Spec B and D at `e2429500` (record moves; what a candidate links). Goal 1: a fork update is published as soon as Arch's Plasma for that version reaches `[extra]`. |
| Approval record | **Every set that reaches live** needs both of the owner's signed tags: the fork's `v<X.Y.Z>-pf<N>` on its kwin commit and Plasma Fusion's `v<A.B.C>` on its Plasma Fusion commit (the tested, attested commits), checked at promotion and before a Qt rebuild is signed (spec B, `e2429500`). New source also needs `full-profile/fedora` success on each new kwin or Plasma Fusion commit, and `full-profile/arch` success with `set=<R>` for this exact set on each new commit (recipes too). A same-source set (after an other move, or for a record move) needs, beyond the tags, only its Arch lane. | Spec A: "once the lanes pass, the owner signs the release tag on that same commit and approves". The owner's tag cannot be made in CI. Binding the lane to the set id means every published binary of new or relinked source was the one the lane tested. |
| Source commit in each package | The stamp adds `xdata=("source=<owner/repo>@<sha>" "recipes=<sha>" "set=<R>")`. The build checks the checked-out `HEAD` equals the requested commit. | The publish job can check each package's commit against the workflow inputs without trusting the manifest or running any recipe. |
| Pinned build inputs | **Image:** `image.ref` (dedicated repository) holds `docker.io/library/archlinux@sha256:<digest>`, and `podman build --from "$(cat image.ref)"` builds the fork's own `Containerfile.arch` on it; it is bumped by pull request. **Candidates:** always built from the candidate branch's commit, kwin and Plasma Fusion alike, which needs no tag. **Builds for live** (Qt rebuilds): only from the owner's signed tags, kwin `v<X.Y.Z>-pf<N>` and Plasma Fusion `v<A.B.C>`, checked by makepkg's `?signed` against the release key. The build stops unless each tag points at the requested, already-tested commit. **Promotion** builds nothing, and publishes only under those tags (Task 11, rule 1). | The fork's Containerfile says `FROM …archlinux:latest`; `--from` pins it without editing the fork. An image too old for Arch's current keyring fails the build loudly (reported); the fix is a digest bump. |
| Provenance | **Build job:** `actions/attest-build-provenance@4d101475d8b20a2381f78447822ac1eab6504dd8 # v4.2.2`, `subject-path` set to the set's packages, with job permissions `contents: read`, `id-token: write`, `attestations: write`. **Publish job:** downloads `set-<R>` from its own run only, then `bin/verify-provenance.sh` runs before `check-set.sh` and before any key is imported. Each package needs `gh attestation verify FILE --repo <this repo> --signer-workflow <this repo>/.github/workflows/build.yml --source-ref refs/heads/main --source-digest <github.sha> --deny-self-hosted-runners --format json` to pass, plus `runInvocationURI` naming this run's id (any attempt up to this one) and a subject naming the file's name and sha256. Permission `attestations: read`. | The design's requirement, with the command checked (above). The run id is the only run-level identity the certificate carries; the artifact name binds the job. **For the owner:** the action named here is now a wrapper; upstream advises `actions/attest@1e69f48acb82d1966a394da916b4c1698aa569d6 # v4.2.2`, which gives the same SLSA provenance by default and is a one-line swap. |
| Record moves (same-series rebuilds) | `packaging/arch/full-repo/records.tsv` in plasma-fusion maps each record key of each Arch part to its Arch package, and says whether a change of that library needs a rebuild. `exact` row (rebuild through the lane): `decoration kdecoration kdecoration`. `pinned`: every `qt` (the Qt pins). `set`: `navigation kwin` (rebuilt with the set). `ignore`: the `kf` of `style`, `settings`, `quicklook` and `copytext`. The watch compares each `exact` row of the live set's records with `[extra-testing]` and with `[extra]`. | The design names the decoration's KDecoration as needing a rebuild, so its row is `exact` even though the login check does not read that record (#305). The style's `kf` row is `ignore`. Since plasma-fusion #301 (`f423699e`) the login check keeps the style on for the same or a newer KF, so a KF move needs no style rebuild, and the monthly style rebuild is gone. The opposite case, a style built against a newer KF than `[extra]` has, is what "Linked versions" prevents at promotion. A completeness test keeps the table from missing a record. |
| Linked versions (spec B, e2429500) | The build records, for every `NEEDED` library of every ELF file in the set, the Arch package that owns it (`pacman -Qo` in the build root) and that package's version. Libraries owned by a package in the set are left out. The manifest's `linked` holds them as `{arch package: version}`. Promotion requires `[extra]` to have each at that version. "Version" here is the **upstream version** (`epoch:pkgver`), with the pkgrel ignored. | An Arch `pkgrel` bump rebuilds the same upstream version: it carries the same interfaces, and the Qt pins already ignore pkgrel by design. Requiring the exact pkgrel would hold promotions on unrelated Arch rebuilds, which are frequent, and send candidates through the lane again for no interface change. Interface changes in a library are caught by its version, and soname changes also by the soname dependencies. A package moved from testing to `[extra]` normally keeps its pkgrel anyway. |
| Recipes for a Qt rebuild | The live set's own recipes commit, not the newest `recipes.ref`. | A Qt rebuild is then truly unchanged source; new recipes reach users only through a candidate and the lanes. |
| Failure reporting | One issue per condition, labelled `arch-repo`, in the dedicated repository. It is updated rather than repeated, and closed when the condition clears. Job summaries too, and plasma-fusion's daily watcher checks that the watch is alive. | The `plasma-watch` pattern. `GITHUB_TOKEN` can only write issues in its own repository. |
| Debug packages | Not published; kept as a 14-day artifact. | The set stays small; no user-facing need. |
| Key | ed25519, signing only, no expiry. The revocation certificate is kept by the owner in private storage. | With no keyring package, an expiry would break unattended `pacman -Syu`. |
| Copr token | archledger/kwin, environment `copr-candidates`, secret `COPR_CONFIG`. | It is used by plan A's tag-day pipeline, which runs there. |
| Trial key | A new throwaway key per trial run, made inside the publish job; the VM trusts each one. | The trial needs no secret, and a throwaway key can never reach live (refused). |
| Candidate target `extra` | Allowed for candidates (Plasma Fusion release candidates, other-move rebuilds, the trial). Qt rebuilds use `extra` only. | **Addition to the spec:** those candidates must install on plain Arch. |

## Interfaces for the other plans

**Plan A (tracking, archledger/kwin) uses:**

- **Automatic discovery.** Each `candidate/<X.Y.Z>-pf<N>` branch head whose `fork CI` push run
  succeeded gets one Arch candidate set: target `testing`, or `kde-unstable` when Z >= 80.
  - It is built from the branch head's commit. The tag `v<X.Y.Z>-pf<N>` it is to get only names
    the version; it need not exist yet.
  - Plasma Fusion is the live set's commit, else the latest Plasma Fusion release's.
  - The recipes are `recipes.ref`.
  - The set reaches live only after the owner signs that tag on the same commit (rule 1).
- **Explicit request.** `gh workflow run build.yml -R archledger/plasma-fusion-full-arch -f
  kind=candidate -f target=extra|testing|kde-unstable -f signing=repo -f kwin_tag=… -f
  kwin_commit=<40 hex> -f pf_commit=<40 hex> [-f pf_tag=…] [-f recipes_commit=<40 hex>]`. It
  needs `actions: write` on the dedicated repository.
- **Copr token:** `COPR_CONFIG` in archledger/kwin's environment `copr-candidates`. It may be
  used only in a job that builds no source and runs no spec, which is the same rule as above.

**Plan C (installer, status, login check) uses:**

- **Live section,** with no SigLevel line:
  `[plasma-fusion-full]` /
  `Server = https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download`.
- **Key** (spec B: "a fingerprint alone is not key material"):
  - The armored public key is committed at `.github/arch-repo-signing-key.asc` in
    plasma-fusion, beside `.github/release-signing-key.asc`. Its fingerprint is stated in
    `docs/RELEASING.md` and in `keys/FINGERPRINT` in the dedicated repository.
  - `install.sh` embeds the key the way it embeds `KEY_ASC` and `KEY_FP`, checks the
    fingerprint, and runs `pacman-key --add` and `--lsign-key`. Plan C's test compares the
    embedded block with the file.
  - **The rollout step 2 line "write the key's fingerprint into `install.sh`" moves to plan
    C,** which owns install.sh.
- **Replacing stock builds:** AUR builds have `pkgrel` ≤ 99 and full builds ≥ 101.
  `plasma-fusion-full` depends on each of the seven at exactly `V-R`, and kwin-fusion has
  `replaces=(kwin)`. So `pacman -Syu --noconfirm plasma-fusion-full` swaps `kwin` and every
  stock `plasma-fusion*` in one transaction: a replace question defaults to yes and a conflict
  question to no (pacman 7.1.0 source, `callback.c`).
- **Plasma check before install:** `…/latest/download/set.json`, `pins.bounds` `[min, max)`,
  `pins.plasma_group` (members and versions), `pins.plasma_held_depends` (bounded by the
  metapackage's dependencies) and `pins.plasma_held_conflicts` (held by its versioned
  conflicts). Every installed group member must be inside the series, with its own epoch.
- **The conflict prompt** (finding above):
  - An interactive `pacman -Syu` that meets a next-series group member asks "Remove
    plasma-fusion-full? [y/N]".
  - `install.sh update` runs pacman with the default kept (`--noconfirm` keeps it), and plan C's
    docs and messages should say to answer no.
- **Record:** `/usr/share/plasma-fusion/full-profile` holds `kwin=<kwin-fusion's pacman
  version>` and `tag=v<X.Y.Z>-pf<N>`. On Arch, status's `${pin%%-*}` gives `6.8.4.pf1`, so it
  must take the upstream version from `tag=`.
- **The restore** (spec C, `e2429500`; plan C builds and tests it). Its order, verbatim: "first
  builds stock Plasma Fusion from the AUR; only then removes the repository and the key, puts
  stock `kwin` and stock Plasma Fusion back, and removes the record":
  1. Build stock Plasma Fusion from the AUR in a clean chroot from Arch's repositories ("before
     anything on the machine changes; a failed build leaves the full profile as it was").
  2. Only then remove the `[plasma-fusion-full]` section and the repository key.
  3. Swap `kwin-fusion` back to Arch's `kwin`, removing `plasma-fusion-full` (which depends on
     kwin-fusion), and the seven to the AUR builds. Because full builds carry `pkgrel` ≥ 101
     and AUR builds ≤ 99 (this plan's scheme, tested in Task 2), that is an explicit downgrade
     of all seven, installed from the built files (`pacman -U`, which accepts a downgrade with
     a warning).
     - The `kwin`/`kwin-fusion` conflict asks the same default-no question as the finding
       above, so under `--noconfirm` it aborts. Plan C removes kwin-fusion and the metapackage
       by name rather than relying on that prompt.
  4. Remove the restore record.
  5. Check, as below.

  - The clean chroot is a requirement, no longer plan C's choice; the design dropped the "after
    stock `kwin` is back, with the parts held off" alternative. Step 1 changes nothing on the
    machine: not the section, the key, kwin-fusion, the metapackage or the seven.
  - **A machine held on the previous series** (#308, from #302's last review round): the clean
    chroot builds against Arch's current repositories. If Arch has moved to the next Plasma
    series while the full profile still holds the machine on the previous one, the seven are
    built against the new series. So step 3 must bring stock `kwin` and the held `plasma` group
    to Arch's current versions together with the seven, leaving no window in which they run on
    the old series. Plan C chooses the pacman mechanics (no single `pacman` call both upgrades
    from the sync repositories and installs local files, so this needs checking) and tests the
    case with a fixture whose `[extra]` is a series ahead of the installed set.
  - Why this plan makes it necessary: kwin-fusion provides `kwin=<version>`. So a plain
    `makepkg -s` on a full-profile machine satisfies the AUR PKGBUILD's `kwin` makedepend with
    the fork, and the navigation effect would link it.
  - Plan C's check can read the rebuilt navigation package's
    `usr/share/plasma-fusion/built-against/navigation`: its `kwin=` must be Arch's `kwin`
    version (`pacman -Si kwin` from `[extra]`), not the fork's.

  Afterwards it checks:
  - each of the seven is at an AUR `pkgrel` (≤ 99), and none still carries the full builds'
    `xdata = set=<R>`;
  - `plasma-fusion-full` and `kwin-fusion` are gone, and `kwin` is Arch's own: `pacman -Qq kwin`
    prints `kwin`, not `kwin-fusion`. `pacman -Q kwin` alone proves nothing, because it also
    answers through kwin-fusion's provides;
  - the `[plasma-fusion-full]` section and the repository key are removed.

  Otherwise the restore stops and says what is left. This plan offers nothing that moves a
  machine back: once the section is removed, the full builds are foreign packages and
  `pacman -Syu` leaves them.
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
  `set-<R>.json`.
- **VM repositories:** the lane VM enables the Arch repositories of the manifest's `target`, in
  `bin/repos.sh`'s order.
- **Result:** commit status `full-profile/arch` (`success`/`failure`, description exactly
  `set=<R>`) on each of the set's three source commits. Fedora writes `full-profile/fedora` on
  the kwin and Plasma Fusion commits.
- **Same-source candidates** (record moves, other moves) are under test like any other. A
  record-move candidate has target `testing`, so its lane VM enables Arch's testing
  repositories. Its commits are live's, which already carry the owner's tags, so its `set=<R>`
  status on the kwin commit is the only further approval it needs.
- **Approval:** the lanes test sets built from commits. After they pass, the owner signs
  `v<X.Y.Z>-pf<N>` (kwin) and `v<A.B.C>` (Plasma Fusion) on those same commits. The watch
  checks each tag's signature and that it points at the tested commit before anything reaches
  live.

**Manifest `set.json`, schema 1** (`bin/write-manifest.py`, `arch_repo/manifest.py`). `pins` is
`pins.sh`'s output:

```json
{"schema": 1, "set": 157, "kind": "candidate", "target": "testing", "built_from": "commit",
 "sources": {"kwin": {"repo": "archledger/kwin", "commit": "<40>", "tag": "v6.8.5-pf1"},
             "plasma_fusion": {"repo": "archledger/plasma-fusion", "commit": "<40>",
                               "tag": "v0.9.0"},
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
 "built_at": "2026-12-11T06:00:00Z"}
```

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
| `bin/verify-provenance.sh` | the publish job's first gate: each package's attestation, from this run |
| `bin/check-set.sh` | the publish job's second gate: names, versions, commits, the group hold, digests |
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
  (subcommands `pkgver-of-tag`, `bounds`, `kwin-fusion`)
- Create: `tools/tests/packages/arch-full-stamp.sh`,
  `tools/tests/packages/fixtures/pins-6.8.4.json`
- Modify: `docs/parts/system.md:38` (rows for the recipe, `pins.sh` and `stamp.sh`),
  `docs/full-profile.md:41`

**Interfaces:**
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
  - `built_against`: the upstream version of each name above and of `plasma-workspace`.
- Produces: `stamp.sh kwin-fusion --pins FILE --tag TAG --commit SHA --from tag|commit
  --recipes SHA --pkgrel R IN OUT`.
  - It sets `_upstream`, `_pfnum` and `pkgrel`.
  - It rewrites `depends`: each `qt6-*` becomes `qt6-*=$qt`; each `plasma_deps` name becomes
    `name>=E:MIN` and `name<E:MAX` (with the name's epoch, if any); `so[kwin-fusion]` names
    are appended.
  - It sets `xdata=("source=archledger/kwin@SHA" "recipes=SHA" "set=R")`.
  - With `--from commit`: `source=("kwin-fusion::git+https://github.com/archledger/kwin.git#commit=SHA")`
    and no `validpgpkeys`. With `--from tag`: `#tag=TAG?signed`, and the release key in
    `validpgpkeys`.
  - Exits 2 on a commit that is not 40 lowercase hex, an R not matching `^[1-9][0-9]*$`, a pins
    file missing a key, or a target line that is missing or appears twice.
- Produces: the recipe keeps `provides=("kwin=$pkgver")` and `conflicts=(kwin)` and adds
  `replaces=(kwin)`. Its plain depends follow Arch's `kwin`.

- [ ] **Step 1: Write the failing test.** `arch-full-stamp.sh` runs as root in
  `archlinux:base`: it runs `pacman -Sy` and installs `base-devel`, then `makepkg
  --printsrcinfo` as user `builder`. Its checks:
  - `check_pkgver_of_tag`: `v6.8.4-pf1` gives `6.8.4.pf1`; `v6.8.4.1-pf2` gives `6.8.4.1.pf2`;
    `v6.8-pf1` and `v6.8.4-pf0` exit 2.
  - `check_bounds`:
    - `6.8.4` and `6.8.5.1` give `6.8.0 6.8.80`;
    - `6.8.80`, `6.8.90` and `6.8.91` give `6.8.80 6.9.80`;
    - `6.9.0` gives `6.9.0 6.9.80`, not `6.10`;
    - `6.10.2` gives `6.10.0 6.10.80`;
    - `5.90.0` and `6.8` exit 2;
    - `vercmp 6.8.90 6.8.80` is 1 and `vercmp 6.8.5 6.8.80` is -1.
  - `check_kwin_candidate`: stamp with the fixture pins (qt 6.12.1, plasma 6.8.4, the ten
    Plasma deps, `libinput.so`), `--tag v6.8.5-pf1 --commit <a> --from commit --recipes <b>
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
- [ ] **Step 3: Implement.** `pins.sh` reads `.SRCINFO` (`makepkg --printsrcinfo`) for the
  depends of each package and `pacman -Si` for versions and provides. `stamp.sh` rewrites only
  lines anchored at `^name=` (build-fork-rpm.sh's approach) and appends `xdata`. The recipe's
  depends become Arch's kwin `6.8.4-1` list. The header comment says it is the full
  repository's recipe, built by archledger/plasma-fusion-full-arch, and that the AUR is not its
  channel.
- [ ] **Step 4: Run it and see it pass.** Expected: `arch-full-stamp: ok`. Then remove
  `replaces=(kwin)` and confirm `check_kwin_candidate` fails, then restore it. Compute MAX as
  `a.(b+1)` and confirm `check_bounds` fails, then restore it.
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
- Modify: `docs/full-profile.md:42`, `docs/parts/system.md`, `docs/RELEASING.md:137-140` (the
  AUR step: `pkgrel` stays ≤ 99), `docs/parts/gate.md` (one line: a change to how the check
  compares a part's built-against record, such as #301's KF minimum for the style, changes its
  `records.tsv` row in the same pull request; the decoration's row follows the design, since
  the check does not read that record, #305)

**Interfaces:**
- Consumes: `pins.sh` and `stamp.sh` (Task 1).
- Produces: `stamp.sh plasma-fusion --pins FILE --commit SHA --from tag|commit --recipes SHA
  --pkgrel R IN OUT`, for Plasma Fusion's own PKGBUILD at the source commit (0.9.0's layout
  and later).
  - It sets `pkgrel` and `xdata` (`source=archledger/plasma-fusion@SHA`) and switches the
    source as in Task 1. With `--from commit` the source is `#commit=SHA`. With `--from tag`
    it is the stock PKGBUILD's own `#tag=v${pkgver}?signed`, with the release key in
    `validpgpkeys`, so makepkg checks the tag's signature.
  - Inside each `package_<name>()` whose body does not set `arch=(any)` (the compiled ones),
    it turns every `qt6-*` depends word into `qt6-*=$qt`, adds `qt6-base=$qt` when absent, and
    appends that package's `so[<name>]` names.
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

  `pins.sh` passes it on, and the manifest's `records` holds each part's record values.

- [ ] **Step 1: Write the failing tests** (in `arch-full-stamp.sh`; the Plasma Fusion fixture is
  `packaging/arch/PKGBUILD`):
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
    `validpgpkeys`. `--from tag` gives `#tag=v0.9.0?signed` and `validpgpkeys =
    F35053398E3C80FE20891B82C10B8492BD7F30C6`.
  - `check_pf_stamp_refuses_unknown_layout`: a fixture PKGBUILD whose compiled package's
    depends come from a variable (`depends=("${_deps[@]}")`) exits 2.
  - `check_full_depends` (`--kwin 6.8.4.pf1-157 --kwin-tag v6.8.4-pf1 --pkgrel 157`): the
    fixture pins hold the fifteen depended-on members and the conflicted members `plasma-nm`
    and `bluedevil` (epoch 1).
    - The sorted depends are exactly the seven `plasma-fusion*=0.9.0-157`,
      `kwin-fusion=6.8.4.pf1-157`, and `>=6.8.0` and `<6.8.80` for each of the fifteen.
    - The conflicts are exactly `plasma-nm>=6.8.80` and `bluedevil>=1:6.8.80`.
    - `arch = any`, and there is no `install =`.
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
    - Mutation: dropping `plasma-desktop` from `plasma_watched` and from the PKGBUILD depends
      leaves it in `plasma_held_conflicts`, and the check fails.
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
  - `check_aur_pkgrel_below_full_range`: its `pkgrel` is an integer ≤ 99, and `vercmp 0.9.0-99
    0.9.0-101` is -1.
- [ ] **Step 2: Run it and see it fail.** Use Task 1's command. Expected: FAIL,
  `stamp.sh: unknown command 'plasma-fusion'`.
- [ ] **Step 3: Implement.** The transformer reads the function bodies with awk; it touches
  only `depends=(…)` arrays of plain words inside `package_*()`. Rewrite the metapackage, `git
  rm` the `.install` file, write `records.tsv`, and add the ≤ 99 rule to RELEASING.md's AUR
  step.
- [ ] **Step 4: Run it and see it pass.** Expected: `arch-full-stamp: ok`. Then drop the
  qt6-base addition and confirm `check_pf_qt_pins` fails for settings, then restore it.
- [ ] **Step 5: Docs and commit.** full-profile.md's metapackage row: the exact set, the series
  pins and the record replace IgnorePkg. Commit: `Tell full Arch builds from stock ones and pin
  their Qt`.

### Task 3: Pacman's behaviour with the pins, in CI

**Files:**
- Create: `tools/tests/packages/arch-full-pins.sh`
- Modify: `.github/workflows/packages.yml` (a new job `arch-full` after the `arch` job, lines
  82-98)
- Modify: `docs/parts/ci.md:13` (the packages row)

**Interfaces:**
- Consumes: `pins.sh` and `stamp.sh` (Tasks 1–2).
- Produces: `arch-full-pins.sh [--stubs WORKDIR] PKGDIR`.
  - PKGDIR holds one set's nine package files. `--stubs` first fills PKGDIR with
    metadata-only packages made from the recipes stamped with a fixture pins file: same names,
    versions, depends (sonames already versioned, as makepkg would write them), provides,
    conflicts and replaces, but no files.
  - Every pacman call uses a temporary root (`-r`, `--dbpath`, `--config`) and `file://`
    repositories `[fullset]` and `[arch-next]` holding generated dummy packages.
  - Task 6 runs it on every real set.

- [ ] **Step 1: Write the failing test.** Each `check_` starts from a fresh root with dummies
  installed: `kwin 6.8.4-1`, every Qt module at the pin, every `plasma_held_depends` name at the
  built version, and `libinput` providing `libinput.so=10-64`. Two unrelated group members, held
  by conflicts, are installed too: `plasma-nm 6.8.4-1` and `bluedevil 1:6.8.4-1`.
  `plasma-pa` is held by a conflict but not installed (the absent member).
  - `check_replaces_kwin_in_one_transaction`: `pacman -Syu --noconfirm -dd plasma-fusion-full`
    exits 0. Stock kwin is gone: `pacman -Qq kwin` prints `kwin-fusion` (pacman answers a
    provided name with its provider), and the temporary root's `var/lib/pacman/local/` has no
    `kwin-[0-9]*/` directory. `pacman -Q kwin-fusion` shows the set's version, and pacman.log has
    one `transaction started`.
  - `check_stock_build_cannot_stand_in`: with dummy `plasma-fusion 0.9.0-1` installed and
    `[fullset]` lacking it, `pacman -S --print plasma-fusion-full` exits 1 with `unable to
    satisfy dependency 'plasma-fusion=0.9.0-`.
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
    change.
  - `check_installed_unrelated_member_held_by_its_conflict` (e2429500; the coordinator's case).
    `[arch-next]` offers only `plasma-nm 6.9.0-1`:
    - `pacman -Syu --noconfirm` exits non-zero;
    - stderr has `plasma-nm-6.9.0-1 and plasma-fusion-full-0.9.0-157 are in conflict` and
      `unresolvable package conflicts detected`;
    - afterwards `pacman -Q plasma-fusion-full` still answers, and `plasma-nm` is still
      `6.8.4-1`.

    The same holds for `bluedevil 1:6.9.0-1` against `bluedevil>=1:6.8.80`. This is the runtime
    check of the source reading (the conflict question defaults to no, and `--noconfirm` keeps
    it).
  - `check_conflict_never_installs_an_absent_member`:
    - after `pacman -Syu --noconfirm plasma-fusion-full`, `pacman -Q plasma-pa` fails and the
      local database has no `plasma-pa-*` entry;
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
    - in the same check, from a fresh root, every Plasma dummy at `6.8.5` exits 0 and installs.
  - `check_set_newer_than_users_qt_waits` (stubs only, Review Focus 1): `[fullset]` offers a
    second stub set pinned one Qt step above the installed one, and no such Qt exists.
    `pacman -Syu` exits 1 with `unable to satisfy dependency 'qt6-base=`, and kwin-fusion keeps
    its version.
- [ ] **Step 2: Run it and see it fail.**
  `podman run --rm -v "$PWD:/src:ro,z" docker.io/library/archlinux:base bash /src/tools/tests/packages/arch-full-pins.sh --stubs /tmp/w /tmp/set`
  Expected: FAIL, `No such file`.
- [ ] **Step 3: Implement the script and the `arch-full` job.** The job is "Arch full-profile
  recipes": `archlinux:base`, timeout 30, `contents: read`. It runs `arch-full-stamp.sh` and
  `arch-full-pins.sh --stubs`.
- [ ] **Step 4: Run it and see it pass.** Expected: `arch-full-pins: ok (13 checks)`.
  Mutations:
  - drop `replaces` and the first check fails;
  - drop the soname depends and `check_soname_move_refused` fails;
  - stamp bounds `< 6.9` and `check_next_series_prereleases_refused_bugfix_installs` fails;
  - drop `plasma-desktop` from `plasma_watched` and `check_no_watched_package_moves_alone`
    fails;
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
  `recipes.ref`, `image.ref`, `keys/never-sign.fpr`, `.github/dependabot.yml`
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
  - A `main` ruleset like plasma-fusion's: pull requests, up to date, no force-push or
    deletion, required checks `tests` and `DCO and attribution`, signed commits.
  - Secret scanning and push protection on. Immutable releases stay **off**, because the
    `candidates` prerelease is updated in place.
- [ ] **Step 2: Write the failing tests** (`tests/test_workflows.py`, PyYAML over every
  workflow):
  - `test_actions_pinned_by_full_sha`: every `uses:` matches `@[0-9a-f]{40}`.
  - `test_top_level_permissions_read_only`.
  - `test_signing_secret_only_in_signing_environment`: a job that names
    `secrets.ARCH_REPO_SIGNING_KEY` has `environment: repo-signing`, and no other secret but
    `GITHUB_TOKEN` appears.
  - `test_source_building_jobs_have_no_secret_or_environment`: the job `build` has no
    `secrets.` and no `environment`. Its permissions are exactly `{contents: read, id-token:
    write, attestations: write}`, the last two only for the attestation step (Task 6).
  - `test_signing_jobs_do_not_check_out_or_run_recipes`: a job with `environment:
    repo-signing` has no step running `makepkg`, `podman`, `build-set.sh`, `stamp.sh` or
    `pins.sh`, and checks out only this repository.
  - `test_publishing_jobs_share_concurrency`: every `contents: write` job has `concurrency:
    {group: arch-repo-publish, cancel-in-progress: false}`.
  - `test_publishing_jobs_run_in_the_main_only_environment`: every `contents: write` job has
    `environment: repo-signing`, whose branch policy allows only `main` (spec B: the publish
    job is "limited to the workflow repository's protected `main` through a GitHub environment",
    design 7e6d5149).
  - `test_recipes_ref_is_a_full_sha`.
  - `test_image_ref_is_a_digest`: `image.ref` matches
    `^docker\.io/library/archlinux@sha256:[0-9a-f]{64}$`.
- [ ] **Step 3: Run it and see it fail.**
  `podman run --rm -v "$PWD:/r:ro,z" -w /r docker.io/library/archlinux:base sh -c 'pacman -Sy --noconfirm python python-yaml >/dev/null && python -m unittest discover -s tests -v'`
  Expected: FAIL in `test_recipes_ref_is_a_full_sha`.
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
    `"series"` if any dependency is a `<`/`>=` bound on `plasma_deps` or `plasma-workspace`;
    else `"qt"` if all are `=` on `qt_modules`; else `"other"`.
- Produces from `manifest.py`:
  - `Source(repo, commit, tag)`, `Package(name, version, arch, file, sha256)` and `Manifest`
    (schema-1 fields).
  - `load(text: str) -> Manifest` raises `ManifestError`; `dump(m: Manifest) -> str`.
  - `same_sources(a, b) -> bool` compares the three commits.
  - `Manifest.records: dict[str, dict[str, str]]` (part, then key, then value) and
    `Manifest.image: str` (the base image by digest).
  - `Manifest.built_from: Literal["commit", "tag"]`: `commit` for every candidate, `tag` for
    every rebuild.
  - `Manifest.linked: dict[str, str]`: each Arch package that owns a library the set links,
    mapped to its upstream version (`upstream()`: epoch kept, pkgrel dropped).
  - `link_gaps(m: Manifest, versions: dict[str, str | None]) -> LinkGaps(behind, past)`, with
    lists of `(package, built, available)`:
    - `behind`: the repository has the package older than the set links, or lacks it
      (`available is None`). The set waits.
    - `past`: the repository has it newer (`vercmp > 0`). The set can never be promoted.
    - Equality is upstream-version equality, so an Arch pkgrel bump is neither.
  - `stale_records(m: Manifest, table: list[RecordRow], versions: dict[str, str]) ->
    list[tuple[str, str, str, str]]` lists `(part, key, recorded, available)` for each `exact`
    row whose recorded value differs from `upstream()` of its package in `versions`. It raises
    `KeyError` when a package is missing from `versions`.
  - `RecordRow(part, key, package, mode)` and `load_records(text: str) -> list[RecordRow]`, for
    plasma-fusion's `records.tsv`.
  - `DB_LIVE`, `DB_CANDIDATES`, `DB_BETA` and `candidate_db(target: str) -> str`.
- Produces from `pkgbuild.py`: `static_names_and_version(text: str) -> tuple[list[str], str]`
  reads `pkgname=(…)` (plain words, possibly over several lines) and `pkgver=` **without
  executing anything**, and raises `PkgbuildError` on `$`, a backquote, a quote or a
  subshell. The publish job uses it.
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
- Produces: `bin/write-manifest.py --kind K --target T --set R --sources FILE --pins FILE
  --records FILE --linked FILE --image REF --run-url URL PKGDIR` writes `PKGDIR/set.json`, with
  `built_from` derived from `--kind`. It hashes each non-debug `*-R-<arch>.pkg.tar.zst`.

- [ ] **Step 1: Write the failing tests:**
  - `test_upstream`: `"1:6.12.1-2"` gives `"1:6.12.1"`; `"6.12.1-1"` gives `"6.12.1"`.
  - `test_vercmp_is_pacmans`: `("6.8.4.pf1", "6.8.4")` is 1, `("6.8.90", "6.8.80")` is 1,
    `("6.12.1", "6.12.1-2")` is 0, `("0.9.0-99", "0.9.0-101")` is -1.
  - `test_within`: `"6.8.5"` is within `("6.8.0", "6.8.80")`; `"6.8.90"` and `"6.9.0"` are
    not; `"6.8.90"` is within `("6.8.80", "6.9.80")`.
  - `test_classify`:
    - `["qt6-base=6.12.1", "qt6-svg=6.12.1"]` gives `"qt"`;
    - `["libplasma<6.8.80"]` gives `"series"`;
    - `["plasma-workspace<6.8.80", "qt6-base=6.12.1"]` gives `"series"`;
    - `["libinput.so=10-64"]` gives `"other"`;
    - `["qt6-base=6.12.1", "libinput.so=10-64"]` gives `"other"`.
  - `test_load_fixture_roundtrip`.
  - `test_load_rejects`: each of these raises, naming the field:
    - a short commit, `set` 100, a version not ending `-157`, a bad file name, an unknown
      target;
    - `kind="rebuild"` with target `testing`;
    - `kind="candidate"` with `built_from="tag"`;
    - `kind="rebuild"` with `built_from="commit"` or with a `null` kwin or Plasma Fusion tag.
  - `test_load_rejects_incomplete_set`: the set must hold `kwin-fusion`, `plasma-fusion-full`
    and the seven, all at `-R` (spec D: a fork update rebuilds everything that links KWin).
  - `test_load_rejects_missing_records_or_image`: each of these raises:
    - no `records` entry for `decoration`;
    - an empty or missing `linked`;
    - an `image` that is not `…@sha256:<64 hex>`;
    - an empty `pins.plasma_group`;
    - held lists that overlap, or that together are not the group without `kwin`.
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
      `pinned` and `set` rows.
  - `test_static_pkgbuild`: the 0.9.0 fixture gives the seven names and `"0.9.0"`;
    `pkgname=($(echo x))` and `pkgver=$v` raise.
  - `test_tags.py` uses a local repository and a throwaway "owner" key:
    - `test_good_owner_tag`;
    - `test_tag_signed_by_other_key_fails`;
    - `test_tag_on_other_commit_fails`: the tag is signed but points away from the tested
      commit;
    - `test_lightweight_tag_fails`;
    - `test_missing_tag_fails`.
- [ ] **Step 2: Run them and see them fail.** Use the Task 4 command. Expected: FAIL,
  `ModuleNotFoundError: arch_repo`.
- [ ] **Step 3: Implement.** Use frozen dataclasses and `json`, shell out to `vercmp`, and parse
  PKGBUILDs with regular expressions only.
- [ ] **Step 4: Run them and see them pass.**
- [ ] **Step 5: Commit.** `Read sets, versions, PKGBUILD names and tags without running them`.

### Task 6: Building one set in fork CI's Arch image

**Files** (dedicated repository):
- Create: `bin/repos.sh`, `bin/build-set.sh`, `.github/workflows/build.yml` (job `build`)
- Create: `tests/build-set-unit.sh`, `tests/repos-unit.sh`

**Interfaces:**
- Consumes: `pins.sh`, `stamp.sh` and `arch-full-pins.sh` from the recipes commit (Tasks 1–3),
  and `write-manifest.py` (Task 5).
- Produces: `bin/repos.sh TARGET CONF`. `pacman-conf -c CONF --repo-list` is then `core extra`
  for `extra`; `core-testing core extra-testing extra` for `testing`; and `kde-unstable
  core-testing core extra-testing extra` for `kde-unstable` (the Arch wiki's order).
- Produces: `bin/build-set.sh --kind candidate|rebuild --target T --pkgrel R --kwin-tag TAG
  --kwin-commit SHA --pf-commit SHA [--pf-tag TAG] --recipes-commit SHA --pf-repo DIR [--expect
  "name=ver ..."] --out DIR`. It runs as root in the container. Order:
  1. Validate (exit 2): `rebuild` with a target other than `extra` or without both tags;
     R < 101; a commit that is not 40 hex; a `--pf-tag` other than `v<pkgver>`. The source
     form follows from `--kind` alone and cannot be chosen:
     - a **candidate** builds kwin and Plasma Fusion from their commits (`--from commit`), even
       when tags are given; a candidate's `--kwin-tag` only names the version it is to get;
     - a **rebuild** (the only build that goes straight to live) builds both from the owner's
       signed tags (`--from tag`), and makepkg's `?signed` check against the release key must
       pass (exit 5 otherwise).
  2. `repos.sh` and `pacman -Syu`.
  3. `--expect` versions against `upstream(pacman -Q)`: exit 3, `… the mirror is behind; the
     next watch retries`.
  4. `pins.sh`, with `--gate` set to `git -C PF show
     <pf_commit>:tools/device/gate/plasma-fusion-gate.sh`: the login check that ships in this
     set, read as text. It runs after step 2, so `pacman -Sgq plasma` and `pacman -Si` read the
     target's repositories, testing ones included for a candidate. The group and its versions
     go to the manifest (`pins.plasma_group`). Then a check that every pinned name's installed
     upstream version equals `built_against` (exit 3).
  5. Stamp and build kwin-fusion as `builder`. The checked-out `HEAD` must equal
     `--kwin-commit` (exit 5, `tag v… points at <c>, not the tested commit <d>` for a rebuild).
     For a rebuild, that is the check that the fork's signed tag `v<X.Y.Z>-pf<N>` points at the
     commit live was tested and published from.
  6. `pacman -Rdd kwin` and `pacman -U` kwin-fusion (container only).
  7. Plasma Fusion's PKGBUILD from `git -C PF show <pf_commit>:packaging/arch/PKGBUILD`, stamped
     and built in the same form: from `--pf-commit` for a candidate, and from Plasma Fusion's
     signed tag `v<A.B.C>` (makepkg's `?signed`) for a rebuild. The same `HEAD` check against
     `--pf-commit` makes sure, for a rebuild, that Plasma Fusion's tag points at the tested
     commit too. Both tags are checked, not only the fork's.
  8. **Link check and linked versions** (exit 6), for every ELF file in every package of the set:
     - each `NEEDED` soname is resolved through the build root's linker cache (`ldconfig -p`),
       and its file's owner found with `pacman -Qo`;
     - an owner that is a package of this set (libkwin, owned by kwin-fusion) is left out, and
       a soname that resolves to no file is exit 6;
     - every other owner is recorded with its upstream version (`pacman -Q OWNER`, then
       `upstream()`) in the manifest's `linked`. That is what promotion compares with `[extra]`
       (spec B: "the build records them");
     - **Qt pins:** an owner of a `libQt6*` that is not among that package's pinned `qt6-*` is
       exit 6, as before.
  9. **Navigation check** (exit 4): `usr/share/plasma-fusion/built-against/navigation` has
     `kwin=` equal to kwin-fusion's `_upstream`, as Fedora's `%check` does.
  10. **Records:** read every `usr/share/plasma-fusion/built-against/<part>` from the built
      packages. Each key must have a `records.tsv` row (exit 4 otherwise), and the values go to
      the manifest's `records`.
  11. The stamped metapackage (`stamp.sh full --gate` with the same file), then
      `arch-full-pins.sh OUT`, then `write-manifest.py` (with
      `--image` from `image.ref` and `--linked` from step 8).

  The release public key is imported for makepkg and its fingerprint checked against
  `F350…30C6`. Debug packages go to `OUT/debug/`.
- Produces: `build.yml`, triggered by `workflow_dispatch` with inputs `kind`, `target`,
  `signing` (`repo`/`throwaway`), `kwin_tag`, `kwin_commit`, `pf_commit`, `pf_tag`,
  `recipes_commit` (empty means `recipes.ref`) and `expect`. Its `run-name` is `<kind> <target>
  kwin <kwin_commit> pf <pf_commit> recipes <recipes_commit> expect <expect>`. Job `build`:
  - `ubuntu-24.04`, timeout 240, **no secrets, no environment**. Permissions are `contents:
    read`, plus `id-token: write` and `attestations: write`, which only the attestation step
    uses.
  - `R = run_number + 100` (`PKGREL_BASE: 100`).
  - It frees disk as fork CI does and checks out archledger/kwin at `kwin_commit` (sparse
    `.github/ci`) and plasma-fusion with `fetch-depth: 0`, neither keeping credentials.
  - `podman build --from "$(cat image.ref)" -f kwin/.github/ci/Containerfile.arch
    kwin/.github/ci` gives the fork CI image for that commit on the digest-pinned base.
  - `build-set.sh` runs in it through `podman run` with an explicit environment only (no
    `--env-host`, no `--env-file`, no `ACTIONS_*`, `GITHUB_TOKEN` or `ACTIONS_ID_TOKEN_*`), so
    the sources' build code cannot reach the runner's token.
  - **Attestation:** after `build-set.sh`, on the runner, `uses:
    actions/attest-build-provenance@4d101475d8b20a2381f78447822ac1eab6504dd8 # v4.2.2` with
    `subject-path: out/*.pkg.tar.zst`. Debug packages are left out. One attestation names every
    package.
  - Artifacts: `set-<R>` (packages and set.json) and `debug-<R>`, 14 days.

- [ ] **Step 1: Write the failing tests:**
  - `repos-unit.sh` (in `archlinux:base`): `check_order_extra`, `check_order_testing`,
    `check_order_kde_unstable`.
  - `build-set-unit.sh` (sources `build-set.sh` with `BUILD_SET_LIB=1`; fake `pacman`,
    `readelf`, `git`):
    - `check_rejects_rebuild_against_testing` exits 2.
    - `check_rejects_low_pkgrel`: 100 exits 2; 101 passes validation.
    - `check_rejects_short_commit` exits 2.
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
  - `test_workflows.py` gains:
    - `test_build_uses_the_pinned_image`: the build step's `podman build` has `--from` reading
      `image.ref`.
    - `test_build_container_gets_no_runner_tokens`: the `podman run` step has no
      `--env-host`, `--env-file`, or `-e`/`--env` naming `ACTIONS_*`, `GITHUB_TOKEN` or
      `ACTIONS_ID_TOKEN_*`.
    - `test_build_attests_every_package`: the `build` job has exactly one step using
      `actions/attest-build-provenance@4d101475d8b20a2381f78447822ac1eab6504dd8`, after
      `build-set.sh`, with `subject-path` matching `*.pkg.tar.zst` under the output directory.
- [ ] **Step 2: Run them and see them fail.** `bash tests/run-shell-tests.sh` in
  `archlinux:base`. Expected: FAIL, `bin/repos.sh: No such file`.
- [ ] **Step 3: Implement the scripts and the `build` job.**
- [ ] **Step 4: Run them and see them pass,** with `test_workflows.py`, actionlint and zizmor.
- [ ] **Step 5: Commit.** `Build one full-profile set in fork CI's Arch image`.

### Task 7: The publish gate, signing, and the candidates repository

**Files** (dedicated repository):
- Create: `bin/verify-provenance.sh`, `bin/check-set.sh`, `bin/sign-set.sh`,
  `bin/publish-candidates.sh`, `bin/report.sh`
- Modify: `.github/workflows/build.yml` (jobs `publish-throwaway`, `publish-repo`, `report`),
  `README.md` (provenance: what it proves and its limit)
- Create: `tests/make-fixture-set.sh`, `tests/verify-provenance-unit.sh`,
  `tests/check-set-unit.sh`, `tests/sign-set-unit.sh`, `tests/publish-candidates-unit.sh`,
  `tests/report-unit.sh`, `tests/fixtures/attestation-*.json` (the shape of `gh attestation
  verify --format json`, taken from the checked real output)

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
- Produces: `bin/check-set.sh --inputs FILE --pf-pkgbuild-text FILE --set R SETDIR`. FILE holds
  the workflow inputs as the publish job received them. The job reads the Plasma Fusion
  PKGBUILD text with `gh api repos/archledger/plasma-fusion/contents/packaging/arch/PKGBUILD?ref=<pf_commit>`
  and never executes it. It reads each package's `.PKGINFO` with `bsdtar -xOf`. It exits 2 with
  a one-line reason unless all of these hold:
  - **Names:** exactly `kwin-fusion`, the static `pkgname` list and `plasma-fusion-full`, with
    nothing missing, nothing extra and no `-debug`.
  - **Versions:** `kwin-fusion` is `pkgver-of-tag(kwin_tag)-R`; the seven and the metapackage
    are `<static pkgver>-R`, where R is this run's.
  - **Commits:** `xdata source=` is `archledger/kwin@<kwin_commit>` (kwin-fusion),
    `archledger/plasma-fusion@<pf_commit>` (the seven), or `…@<recipes_commit>` (the
    metapackage). `recipes=` and `set=` match.
  - **Hold:** the metapackage's `.PKGINFO` `depend` lines bound exactly
    `pins.plasma_held_depends` and its `conflict` lines are exactly `NAME>=E:MAX` for
    `pins.plasma_held_conflicts`, each with `pins.epoch`, as recorded in `set.json` (Task 1).
  - **Digests:** every file's sha256 matches `set.json`, and `set.json` agrees with all of the
    above.
  - **Source form:** a `candidate` set's manifest says its sources were built from commits. A
    `rebuild` set's says from tags, and both `kwin_tag` and `pf_tag` are given.
- Produces: `bin/sign-set.sh --db DB (--throwaway | --key-env VAR) [--db-only] --keys-dir DIR
  SETDIR OUTDIR`.
  - It uses an ephemeral `GNUPGHOME` (removed by trap).
  - It signs each package (`gpg --detach-sign`) and runs `repo-add --sign --key FPR
    --include-sigs OUTDIR/DB.db.tar.gz OUTDIR/*.pkg.tar.zst`. repo-add reads `.PKGINFO` and
    runs no scriptlet.
  - It writes `DB.db`, `.db.sig`, `DB.files` and `.files.sig` as regular files, never
    symlinks.
  - `--throwaway` also writes `trial-key-<R>.asc` and `.fpr`. `--db-only` checks the existing
    package signatures against `DIR/plasma-fusion-full-arch.asc` and signs only the database.
  - Exit 2: `--throwaway` with `plasma-fusion-full`, or a key in `never-sign.fpr`.
- Produces: `bin/publish-candidates.sh --repo OWNER/NAME --db DB OUTDIR`.
  - The release is tag `candidates`: a prerelease, created when missing, with
    `--latest=false`.
  - Upload order: packages and `.sig` files, `set-<R>.json`, then the database files and
    `current-<DB>.json`. Only those last names are clobbered.
  - Exit 4 when a package asset of the same name exists with another `digest`.
  - Afterwards it deletes the previous `current-<DB>.json` set's package assets that the new
    set lacks. It never deletes `set-*.json` or another database's files.
- Produces: `bin/report.sh open|resolve KEY [TITLE BODY_FILE]` keeps one `arch-repo` issue per
  key (marker `<!-- arch-repo:KEY -->`). It edits the body and adds one comment on change, and
  closes the issue with a comment on resolve.
- Produces in `build.yml`. Both publish jobs run in `archlinux:base`, with permissions
  `contents: write` and `attestations: read`, in group `arch-repo-publish`. Their steps, in
  order:
  1. Check out this repository only.
  2. `actions/download-artifact` of `set-<R>` with no `run-id` or `github-token`, so only this
     run's artifact, which only the `build` job writes.
  3. `verify-provenance.sh` with `github.run_id`, `github.run_attempt` and `github.sha`.
  4. `check-set.sh`.
  5. For `kind == rebuild` only (output goes straight to live): `verify-tag.py` for
     `archledger/kwin` `kwin_tag` → `kwin_commit` and for `archledger/plasma-fusion` `pf_tag` →
     `pf_commit`. The owner's signature is checked, and each tag must point at the commit live
     was tested and published from.
  6. Only then the key import and the signing.

  The jobs:
  - `publish-throwaway` runs when `signing == 'throwaway'` and `kind == candidate`. It also
    uses `environment: repo-signing`, for the environment's `main`-only branch policy, but
    never reads the secret.
  - `publish-repo` runs when `signing == 'repo'`, with `environment: repo-signing`. A
    candidate goes to the candidates repository; a rebuild exits 2 until Task 10.
  - `report` runs `if: failure()` with `issues: write`, key `build-<kind>-<target>`.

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
    - `check_accepts_the_requested_set` exits 0.
  - `sign-set-unit.sh`:
    - `check_throwaway_signs_db_and_packages`: every `.sig` verifies with the trial key;
      `bsdtar -tf DB.db` lists `kwin-fusion-6.8.4.pf1-157/desc`, whose desc has `%PGPSIG%`.
    - `check_db_files_are_regular_files`.
    - `check_throwaway_refuses_live_db`.
    - `check_refuses_never_sign_key`.
  - `publish-candidates-unit.sh` (fake `gh`): `check_uploads_packages_before_db`,
    `check_keeps_other_db_files`, `check_deletes_superseded_set_files`,
    `check_refuses_same_name_other_digest` (exit 4), `check_never_marks_latest`.
  - `report-unit.sh`: one create; edit plus one comment on change; nothing when unchanged;
    close on resolve.
  - `test_workflows.py` gains:
    - `test_publish_gates_run_before_key_import`: in both publish jobs the order is download,
      `verify-provenance.sh`, `check-set.sh`, then the key. In `publish-repo`, a
      `verify-tag.py` step for both tags, conditioned on `kind == 'rebuild'`, also comes before
      the key.
    - `test_publish_downloads_only_from_this_run`: the download step has no `run-id`,
      `github-token` or `repository` input.
    - `test_publish_jobs_can_read_attestations`.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement the scripts and jobs.** README: provenance proves which pinned build,
  in which run, from which commit produced each package. It "cannot catch a compromised package
  inside Arch's own repositories, which would affect Arch's own builds the same way".
- [ ] **Step 4: Run them and see them pass,** with actionlint and zizmor. In the first real run
  (Task 8), confirm `verify-provenance.sh` passed on the real attestation and record the gh
  output in the evidence.
- [ ] **Step 5: Commit.** `Verify, check, sign and publish a set to the candidates repository`.

### Task 8: The repository trial (rollout step 1)

**Files:**
- Create (plasma-fusion): `tools/tests/release-vm/arch-repo-trial.sh`,
  `tools/tests/release-vm/test-arch-repo-trial.py`
- Modify (plasma-fusion): `docs/parts/release-tests.md` (the trial's lane line)
- Evidence: `/mnt/archledger-gp/artifacts/plasma-fusion/<date>-arch-repo-trial/`

**Interfaces:**
- Consumes: `build.yml` with `signing=throwaway` (Tasks 6–7) and the candidates Server URL.
- Produces: `arch-repo-trial.sh VM MODE SERVER KEY_URL FPR SET`, where MODE is `install` or
  `update`, run on an overlay of the provisioned Arch VM (`vm.sh`). In the guest:
  - It adds `[plasma-fusion-full-candidates]` with `Server = SERVER` and no SigLevel line.
  - In `install` mode, `pacman -Sy` must fail before the key is trusted.
  - Then `pacman-key --add` and `--lsign-key FPR`, then `pacman -Syu --noconfirm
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
    - `pacman -Qi plasma-fusion-full` lists `>=6.8.0` and `<6.8.80` for every name in the
      installed login check's `DB_PACKAGES[pacman]` other than `kwin` and the Qt modules. The
      script reads the list from
      `/usr/share/plasma-fusion/tools/device/gate/plasma-fusion-gate.sh` in the guest (the
      path the 0.9.0 package installs, `pacman -Ql plasma-fusion` on archhost), the copy the
      machine runs. So `plasma-desktop<6.8.80` must be there;
    - **every member of the guest's `pacman -Sgq plasma` other than `kwin`** is held: either
      both bounds are in `pacman -Qi plasma-fusion-full`'s "Depends On", or `NAME>=E:6.8.80`
      is in its "Conflicts With", with the member's own epoch (`bluedevil>=1:6.8.80`);
    - no group member that was absent before the install is installed after it (the guest's
      `pacman -Qq` before and after, intersected with the group);
    - `/usr/share/plasma-fusion/full-profile` has `kwin=6.8.4.pf1-SET`;
    - no coredump.

- [ ] **Step 1: Write the failing tests** (`test-arch-repo-trial.py`, a stand-in VM in the
  style of `test-fulltest.py`):
  - `test_install_passes_on_a_system_that_behaves`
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
- [ ] **Step 2: Run them and see them fail.** `python3 tools/tests/release-vm/test-arch-repo-trial.py -v`
  Expected: FAIL, script missing.
- [ ] **Step 3: Implement.** Commit `Prove the Arch repository in a VM` in plasma-fusion's PR.
- [ ] **Step 4: Run the trial.** Inputs: `v6.8.4-pf1` (commit
  `abee39ca6aa15408b5ba1de1924c5cfd2e457e11`), Plasma Fusion `v0.9.0` (commit
  `c681ab0b35eb280a07fd05f5dc9e6b6e97730c9c`), target `extra`.
  1. `gh workflow run build.yml -R archledger/plasma-fusion-full-arch -f kind=candidate -f
     target=extra -f signing=throwaway -f kwin_tag=v6.8.4-pf1 -f kwin_commit=abee39ca… -f
     pf_commit=c681ab0b… -f pf_tag=v0.9.0`. Expected: success, with set R1 in the summary.
  2. `arch-repo-trial.sh arch install <candidates URL> <…/trial-key-R1.asc> <fpr1> R1`. Run it
     on a VM with the AUR's stock 0.9.0 installed first, so the swap of stock builds is
     proven too. Expected: `arch-repo-trial: ok`.
  3. Dispatch the same inputs again for set R2 > R1, then run `arch-repo-trial.sh arch update …
     <trial-key-R2> R2`. Expected: ok, with all nine packages at `-R2`.
  4. Copy the run URLs, both set.json files and the guest logs into the evidence folder, and
     add a ledger checkpoint. A failure stops the plan here; record the cause and amend the
     design or the plan first.

### Task 9: The repository key and the secrets (rollout step 2)

**Files:**
- Create (dedicated): `bin/make-repo-key.sh`, `keys/FINGERPRINT`,
  `keys/plasma-fusion-full-arch.asc`, `tests/test_keys.py`, `tests/make-repo-key-unit.sh`
- Modify (dedicated): `bin/sign-set.sh` (with `--key-env`, the fingerprint must equal
  `keys/FINGERPRINT`), `tests/sign-set-unit.sh`, `README.md` (key rotation and revocation)
- Create (plasma-fusion): `.github/arch-repo-signing-key.asc`,
  `tools/tests/packages/arch-repo-key.sh`
- Modify (plasma-fusion): `docs/RELEASING.md:7-9` (the repository key line beside the release
  key), `.github/workflows/packages.yml` (`arch-full` also runs `arch-repo-key.sh`)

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
  - `arch-repo-key.sh` (plasma-fusion): the file's fingerprint equals RELEASING.md's repository
    key line, differs from the release key, and the file has no secret part.
- [ ] **Step 2: Run them and see them fail.** Expected: FAIL, `keys/FINGERPRINT` missing.
- [ ] **Step 3: The owner runs (approval for the key, the secrets and the environment).**
  - `bin/make-repo-key.sh --repo archledger/plasma-fusion-full-arch --revocation-out <owner's
    private path>`.
  - Create a Copr API token on Copr's API page. Create the environment with `gh api -X PUT
    repos/archledger/kwin/environments/copr-candidates …` (branch policy `plasma-fusion`), then
    `gh secret set COPR_CONFIG --env copr-candidates -R archledger/kwin < ~/.config/copr`.
  - Record the token's expiry date in the README, read from Copr's page.
- [ ] **Step 4: Commit the public files and run the tests until they pass.** Copy the public
  key to plasma-fusion's `.github/`. The two `gh api …/environments/<env>/secrets --jq
  '.secrets[].name'` calls must print `ARCH_REPO_SIGNING_KEY` and `COPR_CONFIG`. Then dispatch
  one candidate with `signing=repo` (Task 8's inputs). A fresh download's `.db.sig` must verify
  with `keys/plasma-fusion-full-arch.asc`, and `arch-repo-trial.sh … install` must pass with the
  real fingerprint.
- [ ] **Step 5: Commit both repositories.** `Add the Arch repository's signing key` in each.

### Task 10: Live publication

**Files** (dedicated repository):
- Create: `bin/publish-live.sh`, `bin/promote.sh`, `tests/publish-live-unit.sh`,
  `tests/promote-unit.sh`
- Modify: `.github/workflows/build.yml` (`publish-repo` with `kind=rebuild` calls
  `publish-live.sh`)

**Interfaces:**
- Consumes: `check-set.sh` and `sign-set.sh --db plasma-fusion-full` (Task 7),
  `bin/verify-tag.py` and `manifest.link_gaps` (Task 5), and the key (Task 9).
- Produces: `bin/publish-live.sh --repo OWNER/NAME --keys-dir DIR [--first] OUTDIR`. Exit codes:
  - 2 unless R is greater than the latest `live-<P>` (or `--first` with no live release).
  - It downloads P's packages and `.sig` files and creates a **draft** `live-<R>` (title
    `Plasma Fusion full profile, set <R>`; notes list the sources, Qt, Plasma and bounds). The
    draft holds the set's files, P's files (Review Focus 2), `plasma-fusion-full.db`,
    `.db.sig`, `.files`, `.files.sig`, `set.json` and `plasma-fusion-full-arch.asc`.
  - 5 when the draft's names and digests differ from the expected list. Otherwise it runs
    `gh release edit live-<R> --draft=false --latest`.
  - 6 unless `curl -fsSL …/releases/latest/download/set.json` reports set R within 5 tries,
    10 s apart.
  - It keeps the newest 10 `live-*` releases and deletes older ones with `--cleanup-tag`.
- Produces: `bin/promote.sh --repo OWNER/NAME --set N --keys-dir DIR --extra-versions FILE
  OUTDIR`. It builds nothing: the binaries the lane tested, built from commits, are what
  reaches live. FILE holds `NAME VERSION` lines (or `NAME -` when absent) for every package in
  the set's `linked`, read from `[extra]` just before. It downloads set N's files from
  `candidates`, then runs five checks before signing:
  - **What the set links is in `[extra]`** (spec B, e2429500): `link_gaps(set-N.json, FILE)`
    must have no `behind` and no `past`. Otherwise it exits 9 with each package, the version
    linked and the version `[extra]` has. This repeats the watch's rule-2 check, because
    `[extra]` can move between the decision and the promotion.
  - `verify-tag.py` for the set's kwin tag (`v<X.Y.Z>-pf<N>`, the name its manifest recorded)
    and its Plasma Fusion tag. Each must be signed by the owner and point at the commit the set
    was built and tested from (spec A: "the owner signs the release tag on that same commit"),
    else exit 8. Not even a same-source set skips this.
  - `verify-provenance.sh` against **the set's own build run**: the run id comes from
    `set-N.json`'s `run_url`, and the commit from that run's `head_sha` (`gh api
    repos/OWNER/NAME/actions/runs/<id>`). A promoted package is still accepted only from the
    build job that made it.
  - `check-set.sh`, with the inputs taken from the manifest's sources.
  - `sign-set.sh --db-only`, where a throwaway-signed set fails with exit 2.

- [ ] **Step 1: Write the failing tests** (fake `gh` and `curl`):
  - `check_refuses_not_newer`
  - `check_first_publication_needs_flag`
  - `check_carries_previous_generation`
  - `check_publishes_latest_only_after_full_upload`
  - `check_refuses_when_draft_assets_differ` (exit 5, still a draft)
  - `check_prunes_to_ten`
  - `check_verifies_latest_after_publish` (exit 6)
  - `promote-unit.sh`: `check_promote_refuses_throwaway_signed_set`,
    `check_promote_refuses_digest_mismatch`, `check_promote_verifies_the_sets_own_run` (an
    attestation from a run other than `set-N.json`'s `run_url` exits 7),
    `check_promote_refuses_tag_on_other_commit` and `check_promote_refuses_missing_tag`, each
    run twice, once for the fork's tag and once for Plasma Fusion's (fake `verify-tag.py`
    failing for that tag exits 8, before any key is imported),
    `check_promote_refuses_when_extra_lacks_a_linked_version` (set links `kconfig 6.33.0`;
    FILE has `kconfig 6.32.0`, giving exit 9 before any key is imported; with `kconfig 6.33.0`
    the run goes on)
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement, and wire up the rebuild path.** A rebuild reaches `publish-live.sh`
  only after Task 7's publish job has run its `verify-tag.py` step for both tags. Its set is
  complete: Task 5's manifest check and `check-set.sh` refuse anything less.
- [ ] **Step 4: Run them and see them pass,** with `test_workflows.py`, actionlint and zizmor.
- [ ] **Step 5: Commit.** `Publish a set to the live repository through the latest release`. No
  live publication runs yet; the first one is Task 11's `promote_set`, with the owner's
  approval after plan D's lane.

### Task 11: The watch: resolve against Arch, decide, report

**Files** (dedicated repository):
- Create: `bin/resolve.sh`, `bin/arch-versions.sh`, `arch_repo/gather.py`,
  `arch_repo/decide.py`, `bin/watch.py`, `.github/workflows/watch.yml`
- Create: `tests/resolve-unit.sh`, `tests/arch-versions-unit.sh`, `tests/test_decide.py`,
  `tests/fixtures/state/*.json`

**Interfaces:**
- Consumes: `versions`, `manifest` and `tags.verify_tag` (Task 5); `report.sh` (Task 7);
  `promote.sh` and `publish-live.sh` (Task 10).
- Produces: `bin/resolve.sh --target T --repo NAME=URL [--server-root URL] PKG`. In a throwaway
  root and dbpath, with the target's Arch repositories (`repos.sh`) plus `[NAME]` (`SigLevel =
  Never`: this only resolves, nothing is installed), it runs `pacman -Sy` then `pacman -Sp
  --print-format '%n %v' PKG`. It prints `ok` or one `unsatisfied <dep>` line per `unable to
  satisfy dependency` message, and exits 0 in both cases; any other failure exits 3. The
  default server root is `https://fastly.mirror.pkgbuild.com`.
- Produces: `bin/arch-versions.sh --target T [--allow-missing] NAME...` prints `NAME VERSION`
  per name (upstream: epoch kept, pkgrel dropped), and exits 3 when a name is missing. With
  `--allow-missing` it prints `NAME -` and exits 0 instead: a package a candidate links may
  still be only in testing.
- Produces: `gather.state(now: datetime, first_promote: int | None) -> WatchState`, with:
  - `live: Manifest | None`, `candidates: dict[int, Manifest]`, `current: dict[str, int]`;
  - `live_resolution` and `candidate_resolution: dict[str, Resolution(ok, unsatisfied)]`
    against `[extra]`;
  - `extra_versions: dict[str, str | None]`, for:
    - the live set's `qt_modules`, `plasma-workspace` and every `records.tsv` package;
    - every package named in the `linked` of live and of each current candidate
      (`arch-versions.sh --target extra --allow-missing`; `None` when `[extra]` lacks it);
  - `testing_versions: dict[str, str]`: the same names as Arch's testing repositories show
    them (`arch-versions.sh --target testing`), for building record moves ahead;
  - `records_table: list[RecordRow]`: `records.tsv` at the live set's recipes commit, read with
    `gh api` and never executed;
  - `statuses: dict[str, dict[str, Status(state, description)]]`, keyed by commit, newest per
    context;
  - `tags: dict[tuple[str, str, str], TagCheck]`, from `tags.verify_tag` for each set's kwin and
    Plasma Fusion `(repo, tag, commit)`. Tags are read from the manifest, or derived from the
    candidate branch name;
  - `branches: list[Branch(name, commit, fork_ci_ok)]`;
  - `pf_release: Source`, `runs: list[Run(title, status, conclusion, created_at)]`,
    `recipes_ref: str`, `open_reports: set[str]`.
- Produces: `decide.decide(state: WatchState) -> list[Action]`, where `Action = Promote(set) |
  Build(BuildRequest) | Report(key, title, body) | Resolve(key)`, and
  `BuildRequest(kind, target, kwin: Source, pf: Source, recipes: str, expect: dict[str,
  str]).title()` equals `build.yml`'s `run-name`. The rules, in order:
  1. **Approved.** Every set C first needs an ok owner tag (`TagCheck.ok`) on its kwin commit and
     on its Plasma Fusion commit: the signed release tags, pointing at the commits C was built
     and tested from. Candidates were built from those commits before any tag existed (spec A).
     Then:
     - **Other sources than live's** (all of them when there is no live set): each new kwin or
       Plasma Fusion commit also needs `full-profile/fedora` success, and each new commit
       (recipes too) `full-profile/arch` success with description `set=<C.set>`.
     - **Live's sources:** its kwin commit needs `full-profile/arch` success `set=<C.set>`;
       live's tags already point at those commits.
  2. **Promote C** when all of these hold:
     - C is approved and its database resolves `ok`;
     - `C.set > live.set` and `current[db] == C.set`;
     - `link_gaps(C, extra_versions)` has no `behind` and no `past` (spec B, e2429500).
       `[extra]` has every package C links at the upstream version C was built against. A Qt
       move's promotion is no exception;
     - `vercmp(C.pins.plasma, extra plasma-workspace) <= 0`;
     - `stale_records(C, records_table, extra_versions) == []`: every part C rebuilt matches
       what `[extra]` now has;
     - C has new sources, or live does not resolve, or live has stale records against `[extra]`.

     With no live set, only when `first_promote == C.set`.
  2a. **What a candidate links and `[extra]`** (spec B: "while `[extra]` differs … it waits,
      and a candidate built against `[extra]` goes through the lane instead"), for each current
      candidate C (`current[db] == C.set`):
      - **`behind` only:** no Promote and no Build. C waits, and the job summary names each
        package and the two versions (for example Frameworks still in testing).
      - **any `past`:** `[extra]` has moved beyond what C links and will not come back. Emit
        `Build(candidate)` of C's three commits, target `extra`, and `Report(relink-<set>)`
        naming the packages. Nothing is emitted when a candidate with the same commits whose
        `link_gaps` against `[extra]` is empty already exists. The new set reaches live only
        through rule 1, with a new Arch lane and the owner's tags.
  3. **Live resolves `ok`:** no new KWin and no Qt, series or other-move action. This is the
     Plasma bugfix case; record moves are rule 7a.
  4. **Live unsatisfied, `classify == "qt"`, nothing promoted:** `Build(rebuild)` from live's
     signed tags (`live.sources.kwin.tag` and `live.sources.plasma_fusion.tag`, each checked by
     `verify_tag` to point at live's commits; if one does not, `Report(rebuild-tag)` and no
     Build), with live's recipes commit, target `extra`, and `expect` = `[extra]`'s Qt
     versions.
     - It is always the complete set (spec B): `kwin-fusion`, the seven packages, and the
       metapackage pinning their new releases. A partial set cannot install, and Task 5's
       manifest check (`test_load_rejects_incomplete_set`) and Task 7's `check-set.sh` refuse
       one.
     - Task 6 builds it from the tags with makepkg's `?signed` check, and Task 7's publish job
       checks both tags again before signing.
     - It is published without a lane. If `stale_records(live, records_table,
       extra_versions)` is not empty, that rebuild also refreshes those parts without their
       lane. The watch then adds `Report(record-refreshed-by-qt-rebuild)` naming them, so the
       Arch lane runs on the published set afterwards (a question for the owner; see the
       report).
  5. **`classify == "series"`:** `Report(held-series-<a.b>)`. Users are held by the pin until
     rule 2 promotes an approved release.
  6. **`classify == "other"`:** `Build(candidate)` from live's sources and recipes, target
     `extra`, and `Report(other-move)` naming the unsatisfied dependencies. Rule 1's
     same-source case then promotes it after its Arch lane.
  7. **Approved sources whose set cannot be promoted** (`C.set <= live.set`, or its database no
     longer resolves): `Build(candidate)` of the same sources, target `extra`, and
     `Report(relane-<set>)`. They need a new Arch lane (Review Focus 5). An approved set with
     `past` link gaps is rule 2a's; a set only `behind` waits and is not rebuilt.
  7a. **Record moves** (spec B: a same-series rebuild of unchanged source, through the lane):
      - **In testing:** when `stale_records(live, records_table, testing_versions)` is not
        empty and no candidate with live's three commits has records matching
        `testing_versions`, emit `Build(candidate)` from live's sources and recipes, target
        `testing` (built ahead).
      - **In `[extra]`:** the same against `extra_versions`, target `extra`, when Arch moved
        without a ready candidate.
      - **Report:** in both cases, and while such a candidate waits for its Arch lane,
        `Report(record-move-<part>)`: "<part> was built against <key> <recorded>; Arch has
        <available>; the rebuild is held until its Arch lane passes". It adds what the login
        check does meanwhile, per part:
        - the decoration: off only while the new versions are not yet recorded as tested,
          because the check does not read this record (#305).
        - The style has no `exact` row since #301, so it never has a record move.
      - **Publication** is rule 2's, through rule 1's same-source approval.
  8. **Discovery:** a `Build(candidate)` for each green `candidate/*` branch without a manifest
     having the same kwin commit, the Plasma Fusion commit (live's, else `pf_release`) and
     `recipes_ref`.
     - It builds from the branch head's commit. The tag name it is to get is derived from the
       branch name and need not exist.
     - The target is `kde-unstable` when the third version part is 80 or more, else `testing`.
     - Every `Build(candidate)` in these rules is built from commits.
  9. **Drop** a Build whose title is queued or in progress, or failed less than 6 h ago; the
     latter becomes `Report(build-failed-<hash>)`.
  10. **Resolve** each open report key not produced this time.
- Produces: `watch.yml` (schedule `17 * * * *`; `workflow_dispatch` input `promote_set`), with
  jobs:
  - `check`: `archlinux:base`, `contents: read`, `actions: read`, no environment; writes the
    decision JSON as the job output and to the summary.
  - `dispatch`: `actions: write`; `gh workflow run build.yml` per Build, with inputs through
    `env`.
  - `promote`: `environment: repo-signing`, `contents: write`, group `arch-repo-publish`. It runs
    `arch-versions.sh --target extra --allow-missing` over the set's `linked` names again into
    `--extra-versions`, then `promote.sh`, then `publish-live.sh`, with `--first` only for
    `promote_set`.
  - `report`: `issues: write`.

- [ ] **Step 1: Write the failing tests.** `test_decide.py` builds its states from the
  fixtures; each test asserts the exact action list:
  - `test_no_live_and_no_first_promote_does_nothing`
  - `test_first_promote_publishes_the_named_approved_set` gives `[Promote(157)]`.
  - `test_live_resolving_ok_does_nothing`: live resolves and no `exact` record is stale in
    testing or `[extra]`, so `[]`.
  - `test_plasma_bugfix_needs_no_new_kwin`: `[extra]` goes from 6.8.4 to 6.8.5, live still
    resolves, and no candidate is ready. The only Build is a candidate with live's three
    commits and target `extra`. There is no rebuild and no Build with another kwin commit, and
    `Report(record-move-decoration)` is emitted.
  - `test_record_move_in_testing_builds_candidate_ahead`: `testing_versions` has kdecoration
    6.8.5 and `[extra]` 6.8.4, so `[Build(candidate, live's commits, target testing),
    Report(record-move-decoration)]`; a second call with that candidate present emits no
    Build.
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
  - `test_qt_move_promotion_needs_extra_to_have_what_it_links`: a Qt move, with a lane-passed
    candidate whose Qt matches the new `[extra]` but which links `kconfig 6.33.0` while
    `[extra]` has `6.32.0`. It is not promoted, and rule 4's no-lane rebuild of live's tags is
    emitted instead.
  - `test_qt_rebuild_that_also_refreshes_a_record_is_reported`: a Qt move while the decoration
    record is stale against `[extra]` gives the rebuild and
    `Report(record-refreshed-by-qt-rebuild)`.
  - `test_qt_move_rebuilds_live_without_lane`: kind `rebuild`, live's kwin and Plasma Fusion
    tags with live's commits, live's recipes commit, and `expect` from `[extra]`'s Qt. The
    request covers the complete set; there is no option to build part of one.
  - `test_qt_rebuild_needs_live_tags_on_live_commits`: a live tag that no longer points at
    live's commit, or fails its signature, gives `Report(rebuild-tag)` and no Build.
  - `test_qt_move_promotes_matching_lane_passed_candidate`
  - `test_series_move_is_held_until_an_approved_release`: key `held-series-6.9` and no Build.
  - `test_new_series_release_promoted_when_approved_and_installable`
  - `test_soname_move_goes_through_the_lane`: `libinput.so=10-64` unsatisfied gives a
    `Build(candidate)` and `Report(other-move)`, and no rebuild.
  - `test_same_source_set_promoted_after_its_arch_lane`
  - `test_fork_update_waits_until_extra_reaches_its_plasma`
  - `test_approved_fork_update_promoted`
  - `test_arch_lane_for_another_set_does_not_approve`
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
  - `test_candidate_branch_with_green_fork_ci_is_built_once`
  - `test_beta_branch_targets_kde_unstable`
  - `test_inflight_build_is_not_dispatched_again`
  - `test_failed_build_not_redispatched_within_six_hours`: failed 2 h ago gives a Report and no
    Build; failed 7 h ago gives a Build.
  - `test_cleared_condition_resolves_its_issue`

  `resolve-unit.sh` uses `file://` fixture repositories: a set pinned to qt 6.12.1 against
  `[extra]` with 6.12.2 prints `unsatisfied qt6-base=6.12.1`; against 6.12.1 it prints `ok`.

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
  `test_workflows.py`. Then dispatch `watch.yml` by hand: with no live set the decision must be
  `[]`.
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
    moves through the lane, built ahead), a new series, and other moves;
  - while a record move waits, the login check holds the decoration off only until the new
    versions are recorded as tested, because it does not read the decoration's record (#305);
  - candidates are built from commits, and live sets only from the owner's signed tags on the
    tested commits;
  - a candidate is promoted only once `[extra]` has every package it links at the version it was
    built against (for example, not while the Frameworks it was built against are still in
    testing), and otherwise waits or is rebuilt against `[extra]` through the lane;
  - within the series the lag is kept by the tag-day pipeline, not by the pins (spec B);
  - provenance: the pinned inputs, the attestations, and the stated limit ("it cannot catch a
    compromised package inside Arch's own repositories, which would affect Arch's own builds
    the same way");
  - a pointer to the dedicated README.

  ADR 0001's channel notes and full-profile.md's fork-update rule stay with plan D (rollout
  step 5).
- [ ] **Step 4: Run it and see it pass,** with `tools/checks/shellcheck.sh`, `reuse lint` and
  actionlint.
- [ ] **Step 5: Commit.** `Watch the Arch repository's watcher and describe the repository`.

---

## Self-review

**Spec coverage** (section B, A's "Tag day", D's "Fork update" and "Rebuild", rollout steps 1–2;
design at `e2429500`):

| Requirement | Task |
|---|---|
| Two signed repositories, one stable `Server` URL each | 4, 7, 10 |
| Builds in fork CI's Arch image | 6 |
| Live builds against `[extra]` | 6, 11 |
| Candidates against `[extra-testing]` and `kde-unstable` | 6, 11 |
| Candidates from the candidate branch's commit (no tag needed); live built only from signed tags (the recipe checks the signature); both of the owner's tags, the fork's and Plasma Fusion's, on the tested commits | 1, 2 (`--from commit` and `--from tag` forms), 5 (`verify_tag`, `built_from`), 6 (form from `--kind`; `HEAD` against the tested commit), 7 (`verify-tag.py` before signing a rebuild), 10 (promotion checks both tags), 11 (rule 1 for every set; rule 4 from live's tags) |
| The seven built against kwin-fusion | 6 (navigation check) |
| The metapackage | 2 |
| Full builds told from stock ones: a pkgrel the AUR never uses, exact `pkgver-pkgrel` deps | 2, 3 (`check_stock_build_cannot_stand_in`), 5 |
| Every Qt module pinned, for kwin-fusion and the compiled packages, and a build check against what KWin links | 1, 2, 3, 6 (link check) |
| Series hold over Arch's whole `plasma` group, read at build time and recorded: kwin-fusion bounds the Plasma packages KWin is built against; the metapackage bounds every member the set depends on or the login check watches, and gives a versioned conflict for every other member (holds an installed one, installs no absent one); the gate list is a subset check; pacman's handling of the conflict tested | 1 (`plasma_group`, held lists, epochs, `check_pins_group_refusals`, `check_pins_gate_refusals`), 2 (`stamp.sh full`, `check_full_holds_the_whole_group`, `check_full_covers_the_login_checks_packages`, `check_full_carries_epochs`), 3 (`check_installed_unrelated_member_held_by_its_conflict`, `check_conflict_never_installs_an_absent_member`, `check_epoch_member_not_refused_inside_the_series`, `check_no_watched_package_moves_alone`), 5 (manifest checks), 6 (group read in the build root), 7 (`check-set.sh` hold, `check_rejects_hold_differing_from_manifest`), 8 (the trial checks every member) |
| A fork update rebuilds all nine | 5 (`test_load_rejects_incomplete_set`), 6, 11 |
| No-lane rebuild for Qt moves only, always the complete set; new series held; sonames and other moves through the lane | 3, 5 (`test_load_rejects_incomplete_set`), 7 (`check-set.sh`), 11 (rules 3–7) |
| Plasma bugfix: no new KWin; a part whose record names a changed library rebuilt through the lane, built ahead against testing; the login check holds the decoration off only until the new versions are recorded (#305) | 2 (`records.tsv`), 5 (`stale_records`), 6 (records in the manifest), 11 (rule 7a and its tests), 12 (docs) |
| Publishing when Arch moves | 10, 11 |
| A candidate is promoted only once `[extra]` has every package it links at the version built against (the build records them); while `[extra]` differs it waits, or a candidate built against `[extra]` goes through the lane | 5 (`Manifest.linked`, `link_gaps`), 6 (step 8 records `linked`), 10 (`promote.sh` exit 9), 11 (rules 2 and 2a and their four tests) |
| The Qt rebuild from the live set's own signed tags, never an unpassed candidate | 6, 7, 11 (rule 4) |
| The lag within the series is not bounded by the pin | stated (Global Constraints, Task 12 docs); nothing to build |
| Repository-only key, never the release key | 7, 9 |
| No secrets where source is built or scripts run; artifact check of names, versions and commits | 4 (workflow tests), 7 (`check-set.sh`) |
| Provenance: pinned inputs (image digest; the fork and Plasma Fusion by commit for a candidate and by the owner's signed tags for a Qt rebuild; promotion checks both tags against the attested commits), an attestation per package, publish only from its own run's build job after verifying each attestation; the limit stated | 4 (`test_image_ref_is_a_digest`), 6 (attestation step, container isolation), 7 (`verify-provenance.sh`, README), 10 (promotion verifies the set's own run), 12 (docs) |
| `--full-restore`: build stock Plasma Fusion first in a clean chroot, only then remove the section and the key, swap kwin and the seven (explicit downgrade), remove the record, and check | plan C (interface above) |
| Copr token as a secret, handled the same way | 9 (stored), plan A (use) |
| Installer carries the armored key | 9 (file and fingerprint), plan C (embedding) |
| Rollout 1: the trial | 8 |
| Rollout 2: the key and the secrets | 9 |
| Rollout 2: fingerprint into `install.sh` | **moved to plan C** |

**Step scan.** Each code step names its file, signature and pinned values; each test step names
its checks and exact strings. No step says "handle errors" without the exit code and message.

**Type consistency:**
- `upstream`, `within`, `classify`, `Manifest.pins`, `Manifest.records`,
  `Manifest.built_from`, `Manifest.linked`, `link_gaps`, `same_sources`, `RecordRow`,
  `stale_records` and `verify_tag` (Task 5) are the names Tasks 6, 7, 10 and 11 use.
- `arch-versions.sh --allow-missing`'s `NAME -` is the `None` that `link_gaps` reads as
  `behind` (Tasks 5, 10, 11).
- `records.tsv`'s columns (Task 2) are `RecordRow`'s fields.
- `verify-provenance.sh` takes the same flags in Tasks 7 and 10.
- `pins.json` (Task 1) is the manifest's `pins`, with `plasma_watched` among its fields.
- `plasma_group`, `plasma_held_depends`, `plasma_held_conflicts` and `epoch` (Task 1) are the
  manifest's `pins` fields that Tasks 2, 5 and 8 and the plan C interface read.
- `--gate` names the same file for `pins.sh` and `stamp.sh full`: Task 6 takes it from the
  Plasma Fusion source commit.
- `BuildRequest.title()` equals `build.yml`'s `run-name` (Task 6).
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
